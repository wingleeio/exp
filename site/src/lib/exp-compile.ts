import crypto from "node:crypto";
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import type { ExpDiagnostic, ExpInspectResult, ExpT0Result } from "./exp-types";
import {
  cleanEmittedJs,
  estimateRuntimeBytes,
  formatC99Preview,
  normalizeExpDiagnostics,
  normalizeInspectPayload,
} from "./exp-normalize";
import { analyzeExpFallback } from "./highlight-targets";

const SITE_ROOT = process.cwd();
const REPO_ROOT = path.resolve(SITE_ROOT, "..");
const CACHE_VERSION = "v3";
const CACHE_DIR = path.join(SITE_ROOT, ".exp-cache", "site-inspect");
const WORK_DIR = path.join(SITE_ROOT, ".exp-cache", "site-work");

const memCache = new Map<string, ExpInspectResult>();
let resolvedBinaryPath: string | null | undefined = undefined;
let inspectSupported: boolean | undefined = undefined;
let binaryStamp = "none";

interface NodeWasmExports {
  memory: WebAssembly.Memory;
  _start?: () => void;
  exp_alloc: (size: number) => number;
  exp_free: (ptr: number, size: number) => void;
  exp_inspect: (ptr: number, len: number, flags: number) => number;
  exp_result_ptr: () => number;
}

let cachedWasmExports: NodeWasmExports | null | undefined = undefined;
let wasmStamp = "none";

function loadNodeWasmCompiler(): NodeWasmExports | null {
  if (cachedWasmExports !== undefined) return cachedWasmExports;
  const wasmPath = path.join(SITE_ROOT, "public", "exp.wasm");
  if (!fs.existsSync(wasmPath)) {
    cachedWasmExports = null;
    return null;
  }
  try {
    const st = fs.statSync(wasmPath);
    wasmStamp = `wasm:${st.size}:${Math.floor(st.mtimeMs)}`;
    const bytes = fs.readFileSync(wasmPath);
    let memRef: WebAssembly.Memory | null = null;
    const decoder = new TextDecoder("utf-8");
    const imports: WebAssembly.Imports = {
      env: {
        exp_log: () => {},
        abort: () => {
          throw new Error("exp.wasm aborted");
        },
      },
      odin_env: {
        write: (_fd: number, _ptr: number, _len: number) => {},
        trap: () => {
          throw new Error("exp.wasm trap");
        },
        alert: (ptr: number, len: number) => {
          if (memRef && len > 0) {
            console.warn("[exp.wasm]", decoder.decode(new Uint8Array(memRef.buffer, ptr, len)));
          }
        },
        abort: () => {
          throw new Error("exp.wasm aborted");
        },
        evaluate: () => {},
        open: () => {},
        time_now: () => BigInt(Date.now()),
        tick_now: () => performance.now(),
        time_sleep: () => {},
        sqrt: Math.sqrt,
        sin: Math.sin,
        cos: Math.cos,
        pow: Math.pow,
        fmuladd: (x: number, y: number, z: number) => x * y + z,
        ln: Math.log,
        exp: Math.exp,
        ldexp: (x: number, e: number) => x * Math.pow(2, e),
        rand_bytes: (ptr: number, len: number) => {
          if (!memRef || len <= 0) return;
          crypto.randomFillSync(new Uint8Array(memRef.buffer, ptr, len));
        },
      },
    };
    const mod = new WebAssembly.Module(bytes);
    const inst = new WebAssembly.Instance(mod, imports);
    const exp = inst.exports as unknown as NodeWasmExports;
    memRef = exp.memory;
    if (typeof exp._start === "function") {
      try {
        exp._start();
      } catch {
        // -no-entry-point reactor module
      }
    }
    if (typeof exp.exp_inspect === "function" && typeof exp.exp_alloc === "function") {
      cachedWasmExports = exp;
      return exp;
    }
  } catch (err) {
    console.warn("[exp-compile] failed to load public/exp.wasm:", err);
  }
  cachedWasmExports = null;
  return null;
}

function runNodeWasmInspect(exp: NodeWasmExports, source: string): ExpInspectResult | null {
  const t0Start = performance.now();
  const encoded = new TextEncoder().encode(source);
  const ptr = exp.exp_alloc(encoded.length);
  if (!ptr && encoded.length > 0) return null;
  try {
    if (encoded.length > 0) {
      new Uint8Array(exp.memory.buffer, ptr, encoded.length).set(encoded);
    }
    // flags: 1=virtual_clock, 2=run_t0, 4=emit_c, 8=emit_core_ir => 15
    const outLen = exp.exp_inspect(ptr, encoded.length, 15);
    if (outLen <= 0) return null;
    const outPtr = exp.exp_result_ptr();
    const raw = new TextDecoder("utf-8").decode(new Uint8Array(exp.memory.buffer, outPtr, outLen));
    const parsed = JSON.parse(raw) as Record<string, unknown>;
    return normalizeInspectPayload(
      parsed,
      source,
      "wasm",
      Number((performance.now() - t0Start).toFixed(2))
    );
  } finally {
    if (ptr) exp.exp_free(ptr, encoded.length);
  }
}

function findExpBinary(): string | null {
  if (resolvedBinaryPath !== undefined) return resolvedBinaryPath;
  const candidates = [
    path.join(REPO_ROOT, "build", "exp-release"),
    path.join(REPO_ROOT, "build", "exp"),
  ];
  for (const bin of candidates) {
    if (fs.existsSync(bin)) {
      resolvedBinaryPath = bin;
      const st = fs.statSync(bin);
      binaryStamp = `${path.basename(bin)}:${st.size}:${Math.floor(st.mtimeMs)}`;
      return bin;
    }
  }
  resolvedBinaryPath = null;
  binaryStamp = "fallback";
  return null;
}

function probeInspectCommand(bin: string): boolean {
  if (inspectSupported !== undefined) return inspectSupported;
  try {
    const out = execFileSync(bin, ["--help"], {
      encoding: "utf8",
      timeout: 3000,
      stdio: ["ignore", "pipe", "pipe"],
    });
    inspectSupported = /\binspect\b/.test(out);
  } catch {
    inspectSupported = false;
  }
  return inspectSupported;
}

function synthesizeCoreIrPreview(sig: string, runtimeBytes: number): string {
  const lines = sig
    .split("\n")
    .map((l) => l.trim())
    .filter(Boolean);
  const tier =
    runtimeBytes === 0 ? "tier 0 (pure, 0 B runtime)" : "stratified capability-passed";
  const body = lines.map((l) => `  ${l}`).join("\n");
  return `-- Exp Verified Core IR (${tier})\nmodule main\n${body || "  -- (expression module)"}\nend`;
}

function parseJsonDiagnostics(rawText: string): ExpDiagnostic[] {
  if (!rawText) return [];
  try {
    const parsed = JSON.parse(rawText);
    if (Array.isArray(parsed?.diagnostics)) return normalizeExpDiagnostics(parsed.diagnostics);
    if (Array.isArray(parsed)) return normalizeExpDiagnostics(parsed);
  } catch {
    // Ignore non-JSON error output
  }
  return [];
}

function runNativeCliFallback(bin: string, source: string, hash: string): ExpInspectResult {
  const t0Start = performance.now();
  fs.mkdirSync(WORK_DIR, { recursive: true });
  const stem = `s_${hash.slice(0, 16)}`;
  const expFile = path.join(WORK_DIR, `${stem}.exp`);
  const outDir = path.join(WORK_DIR, `out_${hash.slice(0, 16)}`);
  fs.mkdirSync(outDir, { recursive: true });
  fs.writeFileSync(expFile, source, "utf8");

  let diagnostics: ExpDiagnostic[] = [];
  let js = "";
  let dts = "";
  let fullC = "";
  let sig = "";
  let t0: ExpT0Result | null = null;

  // 1. exp check --json
  try {
    const checkOut = execFileSync(bin, ["check", "--json", expFile], {
      encoding: "utf8",
      timeout: 5000,
      stdio: ["ignore", "pipe", "pipe"],
    });
    diagnostics = parseJsonDiagnostics(checkOut);
  } catch (err: unknown) {
    const stdout = (err as { stdout?: string })?.stdout ?? "";
    diagnostics = parseJsonDiagnostics(stdout);
  }

  // 2. exp sig
  try {
    sig = execFileSync(bin, ["sig", expFile], {
      encoding: "utf8",
      timeout: 5000,
      stdio: ["ignore", "pipe", "pipe"],
    }).trim();
  } catch {
    sig = "";
  }

  const hasErrors = diagnostics.some((d) => d.severity === "error");

  // 3. exp build --target=js --virtual-clock
  if (!hasErrors) {
    try {
      execFileSync(
        bin,
        ["build", expFile, "--target=js", "--virtual-clock", "--no-cache", "--out-dir", outDir],
        {
          encoding: "utf8",
          timeout: 6000,
          stdio: ["ignore", "pipe", "pipe"],
        }
      );
      const mjsPath = path.join(outDir, `${stem}.mjs`);
      const jsPath = path.join(outDir, `${stem}.js`);
      const dmtsPath = path.join(outDir, `${stem}.d.mts`);
      const dtsPath = path.join(outDir, `${stem}.d.ts`);

      if (fs.existsSync(mjsPath)) js = cleanEmittedJs(fs.readFileSync(mjsPath, "utf8"));
      else if (fs.existsSync(jsPath)) js = cleanEmittedJs(fs.readFileSync(jsPath, "utf8"));

      if (fs.existsSync(dmtsPath)) dts = fs.readFileSync(dmtsPath, "utf8").trim();
      else if (fs.existsSync(dtsPath)) dts = fs.readFileSync(dtsPath, "utf8").trim();
    } catch {
      // Diagnostics already captured
    }

    // 4. exp build --target=c
    try {
      execFileSync(bin, ["build", expFile, "--target=c", "--no-cache", "--out-dir", outDir], {
        encoding: "utf8",
        timeout: 6000,
        stdio: ["ignore", "pipe", "pipe"],
      });
      const cPath = path.join(outDir, `${stem}.c`);
      if (fs.existsSync(cPath)) fullC = fs.readFileSync(cPath, "utf8").trim();
    } catch {
      fullC = "";
    }

    // 5. exp eval (T0 reference oracle) if snippet defines `fn main()`
    if (/\bfn\s+main\s*\(/.test(source)) {
      const evalStart = performance.now();
      try {
        const evalOut = execFileSync(bin, ["eval", expFile], {
          encoding: "utf8",
          timeout: 5000,
          stdio: ["ignore", "pipe", "pipe"],
        });
        t0 = {
          ok: true,
          stdout: evalOut,
          value: "",
          duration_ms: Number((performance.now() - evalStart).toFixed(2)),
        };
      } catch (err: unknown) {
        const stderr = (err as { stderr?: string })?.stderr ?? "";
        t0 = {
          ok: false,
          stdout: (err as { stdout?: string })?.stdout ?? "",
          value: "",
          error: stderr.trim() || "T0 evaluation error",
          duration_ms: Number((performance.now() - evalStart).toFixed(2)),
        };
      }
    }
  }

  // Clean temp work files
  try {
    fs.rmSync(expFile, { force: true });
    fs.rmSync(outDir, { recursive: true, force: true });
  } catch {
    // non-fatal
  }

  const { tokens, hovers } = analyzeExpFallback(source, sig);
  const runtimeBytes = estimateRuntimeBytes(js);
  const compileMs = Number((performance.now() - t0Start).toFixed(2));
  const cPreview = formatC99Preview(fullC);

  return {
    source,
    sourceEngine: "native-cli",
    tokens,
    hovers,
    diagnostics,
    sig,
    js,
    dts,
    c: cPreview,
    core_ir: synthesizeCoreIrPreview(sig, runtimeBytes),
    t0,
    stats: {
      compile_ms: compileMs,
      js_bytes: Buffer.byteLength(js, "utf8"),
      dts_bytes: Buffer.byteLength(dts, "utf8"),
      c_bytes: Buffer.byteLength(fullC, "utf8"),
      runtime_bytes: runtimeBytes,
      tier: runtimeBytes === 0 ? 0 : undefined,
      error_count: diagnostics.filter((d) => d.severity === "error").length,
      warning_count: diagnostics.filter((d) => d.severity === "warning").length,
    },
  };
}

/**
 * Compile and inspect an Exp snippet at Astro build time.
 * Uses native `exp-release inspect --run-t0 --virtual-clock` when present,
 * falling back cleanly to `exp-release build/sig/eval` + pure-TS hover/token enrichment.
 * Results are cached by SHA-256 of source + compiler binary stamp, and intentional compile
 * error snippets never fail the site build.
 */
export function compileExpBuildTime(rawCode: string): ExpInspectResult {
  const source = rawCode.replace(/\r\n/g, "\n").trim();
  const forceWasm = process.env.EXP_FORCE_WASM === "1";
  const bin = forceWasm ? null : findExpBinary();
  const hasInspect = bin ? probeInspectCommand(bin) : false;
  const wasmExp = !bin ? loadNodeWasmCompiler() : null;
  const engineStamp = bin
    ? `${binaryStamp}:${hasInspect ? "inspect" : "cli"}`
    : wasmExp
      ? wasmStamp
      : "fallback";
  const cacheKey = crypto
    .createHash("sha256")
    .update(`${CACHE_VERSION}:${engineStamp}:${source}`)
    .digest("hex");

  const fromMem = memCache.get(cacheKey);
  if (fromMem) return fromMem;

  const cacheFile = path.join(CACHE_DIR, `${cacheKey}.json`);
  if (fs.existsSync(cacheFile)) {
    try {
      const cached = JSON.parse(fs.readFileSync(cacheFile, "utf8")) as ExpInspectResult;
      memCache.set(cacheKey, cached);
      return cached;
    } catch {
      // ignore corrupted cache entry
    }
  }

  let result: ExpInspectResult | null = null;

  if (bin && hasInspect) {
    fs.mkdirSync(WORK_DIR, { recursive: true });
    const tmpFile = path.join(WORK_DIR, `inspect_${cacheKey.slice(0, 16)}.exp`);
    fs.writeFileSync(tmpFile, source, "utf8");
    const t0Start = performance.now();
    try {
      const out = execFileSync(
        bin,
        ["inspect", "--run-t0", "--virtual-clock", "--core-ir", tmpFile],
        {
          encoding: "utf8",
          timeout: 8000,
          stdio: ["ignore", "pipe", "pipe"],
        }
      );
      const parsed = JSON.parse(out) as Record<string, unknown>;
      result = normalizeInspectPayload(
        parsed,
        source,
        "native-inspect",
        Number((performance.now() - t0Start).toFixed(2))
      );
    } catch (err: unknown) {
      // `exp inspect` may exit non-zero when diagnostics are present while still returning valid JSON
      const stdout = (err as { stdout?: string })?.stdout;
      if (stdout) {
        try {
          const parsed = JSON.parse(stdout) as Record<string, unknown>;
          if (parsed && (Array.isArray(parsed.tokens) || Array.isArray(parsed.diagnostics))) {
            result = normalizeInspectPayload(
              parsed,
              source,
              "native-inspect",
              Number((performance.now() - t0Start).toFixed(2))
            );
          }
        } catch {
          // fall back to CLI below
        }
      }
      if (!result) {
        result = runNativeCliFallback(bin, source, cacheKey);
      }
    } finally {
      try {
        fs.rmSync(tmpFile, { force: true });
      } catch {
        // non-fatal
      }
    }
  } else if (bin) {
    result = runNativeCliFallback(bin, source, cacheKey);
  } else if (wasmExp) {
    result = runNodeWasmInspect(wasmExp, source);
  }

  if (!result) {
    const { tokens, hovers } = analyzeExpFallback(source, "");
    result = {
      source,
      sourceEngine: "fallback",
      tokens,
      hovers,
      diagnostics: [],
      sig: "",
      js: "// Build `exp-release` to see compiled ES2022+ JavaScript output.",
      dts: "// Build `exp-release` to see generated strict TypeScript declarations.",
      c: "// Build `exp-release` to see generated C99 output.",
      core_ir: "",
      t0: null,
      stats: {
        compile_ms: 0,
        js_bytes: 0,
        dts_bytes: 0,
        c_bytes: 0,
        runtime_bytes: 0,
        tier: 0,
        error_count: 0,
        warning_count: 0,
      },
    };
  }

  memCache.set(cacheKey, result);
  try {
    fs.mkdirSync(CACHE_DIR, { recursive: true });
    fs.writeFileSync(cacheFile, JSON.stringify(result), "utf8");
  } catch {
    // non-fatal
  }

  return result;
}
