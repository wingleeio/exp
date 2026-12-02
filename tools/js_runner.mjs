#!/usr/bin/env node
/**
 * Single-process ESM batch test runner for Exp JS outputs.
 * Runs under both Node (V8) and Bun (JavaScriptCore).
 */

import fs from "node:fs";
import path from "node:path";
import { performance } from "node:perf_hooks";
import { pathToFileURL } from "node:url";
import util from "node:util";

const IS_BUN = typeof globalThis.Bun !== "undefined";
const RUNTIME_NAME = IS_BUN ? "bun" : "node";
const RUNTIME_VERSION = IS_BUN ? globalThis.Bun.version : process.version;

const ORIG_STDOUT_WRITE = process.stdout.write.bind(process.stdout);
const ORIG_CONSOLE_LOG = console.log;
const ORIG_CONSOLE_INFO = console.info;

function writeStdoutFlush(text) {
  return new Promise((resolve, reject) => {
    ORIG_STDOUT_WRITE(text, "utf8", (err) => {
      if (err) reject(err);
      else resolve();
    });
  });
}

function stripJsCommentsAndStrings(src) {
  const out = [];
  const n = src.length;
  let i = 0;

  while (i < n) {
    const ch = src[i];
    const next = i + 1 < n ? src[i + 1] : "";

    if (ch === "/" && next === "/") {
      i += 2;
      while (i < n && src[i] !== "\n") {
        out.push(" ");
        i += 1;
      }
      continue;
    }

    if (ch === "/" && next === "*") {
      out.push(" ", " ");
      i += 2;
      while (i < n) {
        if (src[i] === "*" && i + 1 < n && src[i + 1] === "/") {
          out.push(" ", " ");
          i += 2;
          break;
        }
        out.push(src[i] === "\n" ? "\n" : " ");
        i += 1;
      }
      continue;
    }

    if (ch === '"' || ch === "'") {
      const quote = ch;
      out.push(" ");
      i += 1;
      while (i < n) {
        const c = src[i];
        if (c === "\\") {
          out.push(" ");
          i += 1;
          if (i < n) {
            out.push(src[i] === "\n" ? "\n" : " ");
            i += 1;
          }
          continue;
        }
        out.push(c === "\n" ? "\n" : " ");
        i += 1;
        if (c === quote) {
          break;
        }
      }
      continue;
    }

    if (ch === "`") {
      out.push(" ");
      i += 1;
      let exprDepth = 0;
      while (i < n) {
        const c = src[i];
        if (exprDepth === 0) {
          if (c === "\\") {
            out.push(" ");
            i += 1;
            if (i < n) {
              out.push(src[i] === "\n" ? "\n" : " ");
              i += 1;
            }
            continue;
          }
          if (c === "$" && i + 1 < n && src[i + 1] === "{") {
            out.push(" ", "(");
            i += 2;
            exprDepth = 1;
            continue;
          }
          out.push(c === "\n" ? "\n" : " ");
          i += 1;
          if (c === "`") {
            break;
          }
        } else {
          if (c === "{") {
            exprDepth += 1;
            out.push(c);
            i += 1;
          } else if (c === "}") {
            exprDepth -= 1;
            out.push(exprDepth === 0 ? ")" : c);
            i += 1;
          } else {
            out.push(c);
            i += 1;
          }
        }
      }
      continue;
    }

    out.push(ch);
    i += 1;
  }

  return out.join("");
}

function checkMonomorphicObjectLiterals(code) {
  const failures = [];
  const seenOrders = new Map();
  const n = code.length;
  const exprPredecessors = new Set(["=", "(", ",", ":", "[", "?", "!", "&", "|", "+", "-"]);

  function prevNonSpaceChar(idx) {
    let j = idx - 1;
    while (j >= 0 && /\s/.test(code[j])) j -= 1;
    return j;
  }

  function isObjectLiteralStart(idx) {
    const j = prevNonSpaceChar(idx);
    if (j < 0) return false;
    const c = code[j];
    if (exprPredecessors.has(c)) return true;
    if (c === ">" && j > 0 && code[j - 1] === "=") return true;
    const prefix = code.slice(Math.max(0, j - 10), j + 1);
    return /\b(return|throw|yield|await|case)\s*$/.test(prefix);
  }

  for (let i = 0; i < n; i += 1) {
    if (code[i] !== "{" || !isObjectLiteralStart(i)) continue;

    let depth = 1;
    let j = i + 1;
    const keys = [];
    let hasSpread = false;
    let expectingKey = true;

    while (j < n && depth > 0) {
      const ch = code[j];
      if (depth === 1) {
        if (ch === "}") {
          depth = 0;
          break;
        }
        if (/\s/.test(ch)) {
          j += 1;
          continue;
        }
        if (expectingKey) {
          if (code.slice(j, j + 3) === "...") {
            hasSpread = true;
            expectingKey = false;
            j += 3;
            continue;
          }
          const km = /^[A-Za-z_$][A-Za-z0-9_$]*/.exec(code.slice(j));
          if (km) {
            let after = j + km[0].length;
            while (after < n && /\s/.test(code[after])) after += 1;
            if (code[after] === ":" || code[after] === "," || code[after] === "}") {
              keys.push(km[0]);
              expectingKey = false;
              j = after + (code[after] === ":" ? 1 : 0);
              continue;
            }
          }
          expectingKey = false;
        }
        if (ch === ",") {
          expectingKey = true;
          j += 1;
          continue;
        }
      }

      if (ch === "{" || ch === "(" || ch === "[") {
        depth += 1;
      } else if (ch === "}" || ch === ")" || ch === "]") {
        depth -= 1;
      }
      j += 1;
    }

    if (!hasSpread && keys.length >= 2) {
      const canonical = [...keys].sort().join(",");
      const order = keys.join(",");
      const prev = seenOrders.get(canonical);
      if (prev && prev !== order) {
        failures.push(
          `monomorphic_fields: inconsistent field initialization order for shape {${canonical}}: '${prev}' vs '${order}'`
        );
      } else if (!prev) {
        seenOrders.set(canonical, order);
      }
    }
  }

  return failures;
}

function checkJsAssertions(rawSrc, testSpec, returnedPromise) {
  const failures = [];
  const stripped = stripJsCommentsAndStrings(rawSrc);
  const checks = Array.isArray(testSpec.assert_js) ? testSpec.assert_js : [];

  for (const rawCheck of checks) {
    const check = String(rawCheck).trim().toLowerCase().replaceAll("-", "_");
    if (check === "zero_runtime_bytes" || check === "zero_runtime") {
      const importRe = /\bimport\s+(?:[\s\S]*?\s+from\s+)?["']([^"']+)["']/g;
      let m;
      while ((m = importRe.exec(rawSrc)) !== null) {
        const spec = m[1];
        if (/runtime|__exp_rt|exp[-_]rt/i.test(spec)) {
          failures.push(`zero_runtime_bytes: found runtime import '${spec}'`);
        }
      }
      const inlineRt = /\b(?:function|const|let|var)\s+(__exp_(?:rt|effect|handle|resume|fail|async|scope|defer|clone|fiber|channel|sem)\w*)\b/;
      const rm = inlineRt.exec(stripped);
      if (rm) {
        failures.push(`zero_runtime_bytes: found inlined runtime helper '${rm[1]}'`);
      }
    } else if (check === "no_async_promise" || check === "sync_only") {
      if (/\basync\b/.test(stripped)) {
        failures.push("no_async_promise: emitted JS contains 'async'");
      }
      if (/\bawait\b/.test(stripped)) {
        failures.push("no_async_promise: emitted JS contains 'await'");
      }
      if (/\bnew\s+Promise\b|\bPromise\s*\./.test(stripped)) {
        failures.push("no_async_promise: emitted JS references Promise");
      }
      if (returnedPromise) {
        failures.push("no_async_promise: entrypoint returned a Promise at runtime");
      }
    } else if (check === "no_new_error") {
      const em = /\bnew\s+([A-Za-z0-9_$]*Error)\b/.exec(stripped);
      if (em) {
        failures.push(`no_new_error: emitted JS allocates '${em[0]}'`);
      }
    } else if (check === "monomorphic_fields" || check === "monomorphic") {
      const forbidden = [
        [/\beval\s*\(/, "eval()"],
        [/\bwith\s*\(/, "with()"],
        [/\bnew\s+Proxy\b/, "new Proxy"],
        [/\barguments\b/, "arguments"],
        [/\bdelete\s+[A-Za-z_$][\w$]*\s*(?:\.|\[)/, "delete property"],
        [/\bObject\.setPrototypeOf\b/, "Object.setPrototypeOf"],
        [/\b__proto__\b/, "__proto__"],
      ];
      for (const [re, label] of forbidden) {
        if (re.test(stripped)) {
          failures.push(`monomorphic_fields: forbidden dynamic construct '${label}'`);
        }
      }
      failures.push(...checkMonomorphicObjectLiterals(stripped));
    } else if (check === "native_loop") {
      if (!/\b(?:for|while)\s*\(/.test(stripped)) {
        failures.push("native_loop: expected native JS 'for' or 'while' loop");
      }
    } else if (check === "try_finally") {
      if (!/\bfinally\s*\{/.test(stripped)) {
        failures.push("try_finally: expected lexical 'finally' cleanup block");
      }
    } else if (check === "no_closure_alloc") {
      const cm = /\.(forEach|map|filter|reduce)\s*\(/.exec(stripped);
      if (cm) {
        failures.push(`no_closure_alloc: found uninlined array combinator '.${cm[1]}('`);
      }
    } else {
      failures.push(`unknown assert_js check '${rawCheck}'`);
    }
  }

  for (const pat of testSpec.assert_js_contains || []) {
    if (!matchesPattern(rawSrc, pat)) {
      failures.push(`assert_js_contains: source missing '${pat}'`);
    }
  }
  for (const pat of testSpec.assert_js_not_contains || []) {
    if (matchesPattern(rawSrc, pat)) {
      failures.push(`assert_js_not_contains: source unexpectedly matched '${pat}'`);
    }
  }

  return failures;
}

function matchesPattern(text, pattern) {
  if (typeof pattern === "string" && pattern.length >= 2 && pattern.startsWith("/") && pattern.endsWith("/")) {
    return new RegExp(pattern.slice(1, -1)).test(text);
  }
  return text.includes(String(pattern));
}

function deepEqual(actual, expected) {
  if (typeof actual === "bigint") {
    if (typeof expected === "string" && /^-?\d+n$/.test(expected)) {
      return actual === BigInt(expected.slice(0, -1));
    }
    if (typeof expected === "number" && Number.isSafeInteger(expected)) {
      return actual === BigInt(expected);
    }
    return actual === expected;
  }
  if (Object.is(actual, expected)) return true;
  if (actual === null || expected === null || typeof actual !== "object" || typeof expected !== "object") {
    return false;
  }
  if (Array.isArray(actual) !== Array.isArray(expected)) return false;
  if (Array.isArray(actual)) {
    if (actual.length !== expected.length) return false;
    for (let i = 0; i < actual.length; i += 1) {
      if (!deepEqual(actual[i], expected[i])) return false;
    }
    return true;
  }
  const ak = Object.keys(actual);
  const ek = Object.keys(expected);
  if (ak.length !== ek.length) return false;
  for (const k of ek) {
    if (!Object.prototype.hasOwnProperty.call(actual, k)) return false;
    if (!deepEqual(actual[k], expected[k])) return false;
  }
  return true;
}

function serializeValue(val) {
  return JSON.stringify(val, (_k, v) => (typeof v === "bigint" ? `${v}n` : v));
}

function formatThrown(err) {
  if (err instanceof Error) {
    return `${err.name}: ${err.message}`;
  }
  if (typeof err === "object" && err !== null) {
    try {
      return serializeValue(err);
    } catch {
      return String(err);
    }
  }
  return String(err);
}

async function runOneTest(testSpec, index) {
  const start = performance.now();
  const id = testSpec.id || path.basename(testSpec.js_path || `test_${index}`);
  const jsPath = path.resolve(testSpec.js_path);
  const failures = [];
  let rawSrc = "";
  let stdout = "";
  let actualReturn;
  let returnedPromise = false;
  let thrown = null;
  let hasThrown = false;

  try {
    rawSrc = fs.readFileSync(jsPath, "utf8");
  } catch (err) {
    return {
      id,
      js_path: jsPath,
      status: "fail",
      duration_ms: Number((performance.now() - start).toFixed(3)),
      js_bytes: 0,
      stdout: "",
      failures: [`failed to read module: ${formatThrown(err)}`],
    };
  }

  const stdoutChunks = [];
  const prevExpPrint = globalThis.__exp_print;

  console.log = (...args) => {
    stdoutChunks.push(`${util.format(...args)}\n`);
  };
  console.info = (...args) => {
    stdoutChunks.push(`${util.format(...args)}\n`);
  };
  process.stdout.write = (chunk, encoding, cb) => {
    const str =
      typeof chunk === "string"
        ? chunk
        : Buffer.from(chunk).toString(typeof encoding === "string" ? encoding : "utf8");
    stdoutChunks.push(str);
    if (typeof encoding === "function") encoding();
    else if (typeof cb === "function") cb();
    return true;
  };
  globalThis.__exp_print = (val) => {
    stdoutChunks.push(String(val));
  };

  try {
    const modUrl = `${pathToFileURL(jsPath).href}?exp_run=${index}`;
    const mod = await import(modUrl);

    const entrySetting = testSpec.entry;
    if (entrySetting !== false && entrySetting !== "none") {
      let entryFn = null;
      if (typeof entrySetting === "string" && entrySetting.length > 0) {
        entryFn = mod[entrySetting];
        if (typeof entryFn !== "function") {
          failures.push(`requested entry '${entrySetting}' is not an exported function`);
        }
      } else if (typeof mod.__exp_main === "function") {
        entryFn = mod.__exp_main;
      } else if (typeof mod.main === "function") {
        entryFn = mod.main;
      } else if (typeof mod.default === "function") {
        entryFn = mod.default;
      }

      if (entryFn) {
        const res = entryFn();
        if (res !== null && (typeof res === "object" || typeof res === "function") && typeof res.then === "function") {
          returnedPromise = true;
          actualReturn = await res;
        } else {
          actualReturn = res;
        }
      }
    }
  } catch (err) {
    hasThrown = true;
    thrown = err;
  } finally {
    console.log = ORIG_CONSOLE_LOG;
    console.info = ORIG_CONSOLE_INFO;
    process.stdout.write = ORIG_STDOUT_WRITE;
    if (prevExpPrint === undefined) {
      delete globalThis.__exp_print;
    } else {
      globalThis.__exp_print = prevExpPrint;
    }
  }

  stdout = stdoutChunks.join("");

  const expectDefect = testSpec.expected_defect !== undefined && testSpec.expected_defect !== null;
  const expectError = testSpec.expected_error !== undefined && testSpec.expected_error !== null;

  if (expectDefect) {
    if (!hasThrown) {
      failures.push(`expected defect (${JSON.stringify(testSpec.expected_defect)}), but module exited normally`);
    } else if (typeof testSpec.expected_defect === "string" && testSpec.expected_defect.length > 0) {
      const msg = formatThrown(thrown);
      if (!msg.includes(testSpec.expected_defect)) {
        failures.push(`defect mismatch: expected substring '${testSpec.expected_defect}', got '${msg}'`);
      }
    }
  } else if (expectError) {
    if (hasThrown) {
      const msg = formatThrown(thrown);
      if (typeof testSpec.expected_error === "string" && !msg.includes(testSpec.expected_error)) {
        failures.push(`error mismatch: expected '${testSpec.expected_error}', got '${msg}'`);
      }
    } else if (
      actualReturn &&
      typeof actualReturn === "object" &&
      (actualReturn.ok === false || "$err" in actualReturn || "error" in actualReturn)
    ) {
      const payload = "error" in actualReturn ? actualReturn.error : actualReturn.$err ?? actualReturn;
      if (typeof testSpec.expected_error === "string") {
        const serialized = formatThrown(payload);
        if (!serialized.includes(testSpec.expected_error)) {
          failures.push(`tagged error mismatch: expected '${testSpec.expected_error}', got '${serialized}'`);
        }
      } else if (!deepEqual(payload, testSpec.expected_error)) {
        failures.push(
          `tagged error mismatch: expected ${serializeValue(testSpec.expected_error)}, got ${serializeValue(payload)}`
        );
      }
    } else {
      failures.push(
        `expected error (${serializeValue(testSpec.expected_error)}), but module succeeded with ${serializeValue(actualReturn)}`
      );
    }
  } else if (hasThrown) {
    failures.push(`unexpected runtime exception: ${formatThrown(thrown)}`);
  }

  if (testSpec.expected_stdout !== undefined && testSpec.expected_stdout !== null) {
    if (stdout !== testSpec.expected_stdout) {
      failures.push(
        `stdout mismatch: expected ${JSON.stringify(testSpec.expected_stdout)}, got ${JSON.stringify(stdout)}`
      );
    }
  }

  if (Object.prototype.hasOwnProperty.call(testSpec, "expected_return") && testSpec.expected_return !== undefined) {
    if (!hasThrown && !deepEqual(actualReturn, testSpec.expected_return)) {
      failures.push(
        `return value mismatch: expected ${serializeValue(testSpec.expected_return)}, got ${serializeValue(actualReturn)}`
      );
    }
  }

  failures.push(...checkJsAssertions(rawSrc, testSpec, returnedPromise));

  return {
    id,
    js_path: jsPath,
    status: failures.length === 0 ? "pass" : "fail",
    duration_ms: Number((performance.now() - start).toFixed(3)),
    js_bytes: Buffer.byteLength(rawSrc, "utf8"),
    stdout,
    return_value: actualReturn === undefined ? null : actualReturn,
    thrown: hasThrown ? formatThrown(thrown) : null,
    failures,
  };
}

async function main() {
  const manifestArg = process.argv[2];
  if (!manifestArg) {
    process.stderr.write("Usage: js_runner.mjs <manifest.json | ->\n");
    process.exit(2);
  }

  let manifestText;
  try {
    manifestText = manifestArg === "-" ? fs.readFileSync(0, "utf8") : fs.readFileSync(manifestArg, "utf8");
  } catch (err) {
    process.stderr.write(`Failed to read manifest '${manifestArg}': ${formatThrown(err)}\n`);
    process.exit(2);
  }

  let manifest;
  try {
    manifest = JSON.parse(manifestText);
  } catch (err) {
    process.stderr.write(`Invalid manifest JSON: ${formatThrown(err)}\n`);
    process.exit(2);
  }

  const tests = Array.isArray(manifest) ? manifest : manifest.tests;
  if (!Array.isArray(tests)) {
    process.stderr.write("Manifest must be a JSON array or an object with a 'tests' array\n");
    process.exit(2);
  }

  const batchStart = performance.now();
  const results = [];
  for (let i = 0; i < tests.length; i += 1) {
    results.push(await runOneTest(tests[i], i));
  }

  const passed = results.filter((r) => r.status === "pass").length;
  const failed = results.length - passed;
  const report = {
    runtime: RUNTIME_NAME,
    runtime_version: RUNTIME_VERSION,
    total: results.length,
    passed,
    failed,
    duration_ms: Number((performance.now() - batchStart).toFixed(3)),
    results,
  };

  await writeStdoutFlush(`${serializeValue(report)}\n`);
  process.exitCode = failed === 0 ? 0 : 1;
}

await main();
