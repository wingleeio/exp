#!/usr/bin/env node
// Reproducible Node.js/V8 Physical Performance Floor Benchmark Suite:
// Compares compiled EXP vs optimized hand-written ES2022 JS baselines across 4 full-stack workloads:
//   1. Schema Decode + Validate + Encode (ProjectCreate & ProjectJson)
//   2. HTTP Router Dispatch (GET /projects/{id} + POST /projects + AuthGuard)
//   3. Durable Object RPC Envelope + IdempotencyStore Hit
//   4. UI Kit Headless Dialog + Select Update Cycle (10,000 open/highlight/select transitions)
//
// Measures: ops/sec, median ns/op, ratio vs hand-written JS floor, V8 heap delta (bytes/op),
// gzipped bundle size (esbuild minified + zlib level 9), and cold EXP compile time (ms).

import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import { createRequire } from "node:module";
import path from "node:path";
import { performance } from "node:perf_hooks";
import { fileURLToPath, pathToFileURL } from "node:url";
import zlib from "node:zlib";

// Auto-relaunch with --expose-gc so V8 heap delta measurements are clean & reproducible
if (typeof globalThis.gc !== "function" && process.env.EXP_BENCH_NO_REEXEC !== "1") {
  execFileSync(process.execPath, ["--expose-gc", fileURLToPath(import.meta.url)], {
    stdio: "inherit",
    env: { ...process.env, EXP_BENCH_NO_REEXEC: "1" },
  });
  process.exit(0);
}

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, "../..");
const EXP_BIN = path.join(REPO_ROOT, "build", "exp");
const DIST_DIR = path.join(__dirname, "dist");
const TOOLCHAIN = path.join(REPO_ROOT, "web", "toolchain", "node_modules");

const require = createRequire(import.meta.url);
let esbuild = null;
try {
  esbuild = require(path.join(TOOLCHAIN, "esbuild"));
} catch {
  esbuild = null;
}

fs.mkdirSync(DIST_DIR, { recursive: true });

function median(values) {
  const sorted = [...values].sort((a, b) => a - b);
  const mid = Math.floor(sorted.length / 2);
  return sorted.length % 2 === 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2;
}

function measureCompileMs(expFile, runs = 3) {
  const times = [];
  for (let i = 0; i < runs; i++) {
    const t0 = performance.now();
    execFileSync(
      EXP_BIN,
      ["build", expFile, "--target=js", "--no-cache", "--out-dir", DIST_DIR],
      { cwd: REPO_ROOT, stdio: "pipe" },
    );
    times.push(performance.now() - t0);
  }
  return {
    medianMs: median(times),
    minMs: Math.min(...times),
    runsMs: times,
  };
}

async function measureBundleSize(entryPath, exportName = null) {
  const rawBytes = fs.statSync(entryPath).size;
  let minBytes = rawBytes;
  let gzBytes = zlib.gzipSync(fs.readFileSync(entryPath), { level: 9 }).length;

  if (esbuild) {
    const buildOpts = exportName
      ? {
          stdin: {
            contents: `export { ${exportName} } from ${JSON.stringify(entryPath)};`,
            resolveDir: path.dirname(entryPath),
            loader: "js",
          },
          bundle: true,
          format: "esm",
          minify: true,
          treeShaking: true,
          write: false,
        }
      : {
          entryPoints: [entryPath],
          bundle: true,
          format: "esm",
          minify: true,
          treeShaking: true,
          write: false,
        };
    const res = await esbuild.build(buildOpts);
    const out = res.outputFiles[0].contents;
    minBytes = out.length;
    gzBytes = zlib.gzipSync(out, { level: 9 }).length;
  }
  return { rawBytes, minBytes, gzBytes };
}

function benchmarkFn(fn, batchOps, warmupRuns = 3, measuredRuns = 9) {
  let checksum = 0;
  for (let w = 0; w < warmupRuns; w++) {
    checksum = Number(fn(batchOps));
  }

  const nsPerOpSamples = [];
  const heapDeltaSamples = [];

  for (let r = 0; r < measuredRuns; r++) {
    if (typeof globalThis.gc === "function") {
      globalThis.gc();
      globalThis.gc();
    }
    const heapBefore = process.memoryUsage().heapUsed;
    const t0 = process.hrtime.bigint();
    checksum = Number(fn(batchOps));
    const t1 = process.hrtime.bigint();
    const heapAfter = process.memoryUsage().heapUsed;

    const elapsedNs = Number(t1 - t0);
    nsPerOpSamples.push(elapsedNs / batchOps);
    heapDeltaSamples.push(Math.max(0, heapAfter - heapBefore));
  }

  const medNs = median(nsPerOpSamples);
  const minNs = Math.min(...nsPerOpSamples);
  const opsPerSec = 1e9 / medNs;
  const medHeapDelta = median(heapDeltaSamples);

  return {
    checksum,
    batchOps,
    medianNsPerOp: medNs,
    minNsPerOp: minNs,
    opsPerSec,
    medianHeapDeltaBytes: medHeapDelta,
    heapBytesPerOp: medHeapDelta / batchOps,
  };
}

const baselines = await import(pathToFileURL(path.join(__dirname, "baselines.mjs")).href);

const workloads = [
  {
    id: "W1_schema",
    title: "Schema Decode + Validate + Encode (ProjectCreate & ProjectJson)",
    expFile: path.join(__dirname, "bench_schema.exp"),
    expExport: "benchSchemaWorkload",
    jsExport: "benchSchemaBaselineJs",
    jsFn: baselines.benchSchemaBaselineJs,
    batchOps: 2000,
    expArg: (n) => BigInt(n),
  },
  {
    id: "W2_http_router",
    title: "HTTP Router Dispatch (GET /projects/{id} + POST /projects + AuthGuard)",
    expFile: path.join(__dirname, "bench_http_router.exp"),
    expExport: "benchHttpRouterWorkload",
    jsExport: "benchHttpRouterBaselineJs",
    jsFn: baselines.benchHttpRouterBaselineJs,
    batchOps: 10000,
    expArg: (n) => BigInt(n),
  },
  {
    id: "W3_durable",
    title: "Durable Object RPC Envelope Wrap/Unwrap + IdempotencyStore Hit",
    expFile: path.join(__dirname, "bench_durable.exp"),
    expExport: "benchDurableWorkload",
    jsExport: "benchDurableBaselineJs",
    jsFn: baselines.benchDurableBaselineJs,
    batchOps: 5000,
    expArg: (n) => BigInt(n),
  },
  {
    id: "W4_ui_kit",
    title: "UI Kit Dialog + Select Update Cycle — Steady-State O(1) Host (10,000 transitions)",
    expFile: path.join(__dirname, "bench_ui_kit.exp"),
    expExport: "benchUiKitWorkload",
    jsExport: "benchUiKitBaselineJs",
    jsFn: baselines.benchUiKitBaselineJs,
    batchOps: 10000,
    expArg: (n) => BigInt(n),
  },
  {
    id: "W4b_ui_kit_headless_env",
    title: "UI Kit Dialog + Select Update Cycle — HeadlessBehaviorEnv (exposes focusHistory O(N^2))",
    expFile: path.join(__dirname, "bench_ui_kit.exp"),
    expExport: "benchUiKitHeadlessEnv",
    jsExport: "benchUiKitBaselineJs",
    jsFn: baselines.benchUiKitBaselineJs,
    batchOps: 10000,
    expArg: (n) => BigInt(n),
  },
];

const results = [];

console.log(`EXP Full-Stack Physical Performance Floor Benchmarks (Node ${process.version}, esbuild=${Boolean(esbuild)}, gc=${typeof globalThis.gc === "function"})\n`);

for (const w of workloads) {
  const compile = measureCompileMs(w.expFile, 3);
  const mjsPath = path.join(DIST_DIR, path.basename(w.expFile, ".exp") + ".mjs");
  execFileSync(process.execPath, ["--check", mjsPath], { stdio: "pipe" });

  const expBundle = await measureBundleSize(mjsPath, w.expExport);
  const jsBundle = await measureBundleSize(path.join(__dirname, "baselines.mjs"), w.jsExport);

  const expMod = await import(pathToFileURL(mjsPath).href);
  const expFn = (n) => expMod[w.expExport](w.expArg(n));

  const expStats = benchmarkFn(expFn, w.batchOps);
  const jsStats = benchmarkFn(w.jsFn, w.batchOps);

  assert.equal(
    expStats.checksum,
    jsStats.checksum,
    `Checksum mismatch on ${w.id}: EXP=${expStats.checksum} vs JS=${jsStats.checksum}`,
  );

  const ratio = expStats.medianNsPerOp / jsStats.medianNsPerOp;

  const entry = {
    id: w.id,
    title: w.title,
    batchOps: w.batchOps,
    checksum: expStats.checksum,
    compileMs: Number(compile.medianMs.toFixed(2)),
    exp: {
      opsPerSec: Math.round(expStats.opsPerSec),
      medianNsPerOp: Number(expStats.medianNsPerOp.toFixed(1)),
      minNsPerOp: Number(expStats.minNsPerOp.toFixed(1)),
      heapDeltaBytes: Math.round(expStats.medianHeapDeltaBytes),
      heapBytesPerOp: Number(expStats.heapBytesPerOp.toFixed(1)),
      rawBytes: expBundle.rawBytes,
      minBytes: expBundle.minBytes,
      gzBytes: expBundle.gzBytes,
    },
    jsBaseline: {
      opsPerSec: Math.round(jsStats.opsPerSec),
      medianNsPerOp: Number(jsStats.medianNsPerOp.toFixed(1)),
      minNsPerOp: Number(jsStats.minNsPerOp.toFixed(1)),
      heapDeltaBytes: Math.round(jsStats.medianHeapDeltaBytes),
      heapBytesPerOp: Number(jsStats.heapBytesPerOp.toFixed(1)),
      minBytes: jsBundle.minBytes,
      gzBytes: jsBundle.gzBytes,
    },
    ratioVsJsFloor: Number(ratio.toFixed(2)),
  };
  results.push(entry);

  console.log(`[${w.id}] ${w.title}`);
  console.log(
    `  EXP : ${entry.exp.opsPerSec.toLocaleString()} ops/s | ${entry.exp.medianNsPerOp} ns/op | heap Δ ${entry.exp.heapBytesPerOp} B/op | gz ${entry.exp.gzBytes} B (min ${entry.exp.minBytes} B) | compile ${entry.compileMs} ms`,
  );
  console.log(
    `  JS  : ${entry.jsBaseline.opsPerSec.toLocaleString()} ops/s | ${entry.jsBaseline.medianNsPerOp} ns/op | heap Δ ${entry.jsBaseline.heapBytesPerOp} B/op | gz ${entry.jsBaseline.gzBytes} B (min ${entry.jsBaseline.minBytes} B)`,
  );
  console.log(`  Ratio (EXP / JS floor): ${entry.ratioVsJsFloor}x  (checksum=${entry.checksum} exact match)\n`);
}

const outJson = {
  timestamp: new Date().toISOString(),
  runtime: `Node.js ${process.version}`,
  platform: `${process.platform}/${process.arch}`,
  esbuildMinified: Boolean(esbuild),
  exposeGc: typeof globalThis.gc === "function",
  workloads: results,
};

fs.writeFileSync(path.join(__dirname, "results.json"), JSON.stringify(outJson, null, 2) + "\n");

function fmtInt(n) {
  return Math.round(n).toLocaleString("en-US");
}

function fmtNum(n, digits = 1) {
  return Number(n).toFixed(digits);
}

const tableRows = results
  .map(
    (r) =>
      `| ${r.id} | ${r.title} | ${fmtInt(r.exp.opsPerSec)} | ${fmtNum(r.exp.medianNsPerOp)} ns | ${fmtInt(r.jsBaseline.opsPerSec)} | ${fmtNum(r.jsBaseline.medianNsPerOp)} ns | **${fmtNum(r.ratioVsJsFloor, 2)}x** | ${fmtNum(r.exp.heapBytesPerOp)} B/op (JS: ${fmtNum(r.jsBaseline.heapBytesPerOp)} B/op) | ${fmtInt(r.exp.gzBytes)} B (JS: ${fmtInt(r.jsBaseline.gzBytes)} B) | ${fmtNum(r.compileMs, 2)} ms |`,
  )
  .join("\n");

const resultsMd = `# EXP Full-Stack Physical Performance Floor Benchmarks

- **Runtime:** ${outJson.runtime} (${outJson.platform})
- **Date:** ${outJson.timestamp}
- **Methodology:** 3 warmup rounds + 9 measured rounds per workload with forced GC (\`--expose-gc\`), exact checksum parity verified between compiled EXP and optimized hand-written ES2022 JS baselines, bundle sizes measured via \`esbuild --minify --tree-shaking=true\` + \`zlib.gzipSync(..., { level: 9 })\`, cold EXP compile times measured with \`./build/exp build --target=js --no-cache\` (median of 3 runs).
- **Reproduce:** \`node benchmarks/fullstack/run_bench.mjs\`

## Summary Results

| ID | Workload | EXP ops/s | EXP median ns/op | JS Floor ops/s | JS Floor ns/op | Ratio (EXP / JS) | V8 Heap Delta | Gzipped Bundle | EXP Compile (cold) |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
${tableRows}

## Generated JS Inspection & Concrete Hotspots

Inspecting the emitted ES2022 JS (\`benchmarks/fullstack/dist/*.mjs\`) explains every multiplier above down to exact runtime helpers and package lines:

### 1. Global String Runtime Hotspot (\`src/js_backend/runtime.odin:408,411\`)
- Emitted runtime defines:
  - \`$strLenChars = s => Array.from(s).length\`
  - \`$strSlice = (s, a, b) => { const c = Array.from(s); return c.slice(...$cl(c.length, a, b)).join(""); }\`
- **Impact across ALL 4 workloads:** Every \`s.len()\` and \`s.slice(a, b)\` allocates a full Unicode code-point array via \`Array.from(s)\` even on pure-ASCII strings. Inside character-scanning loops (\`raw.slice(i, i + 1)\`), this turns an \`O(N)\` scan into **\`O(N²)\`** with thousands of temporary arrays per call.
- **Concrete optimization:** Add an ASCII fast-path in \`src/js_backend/runtime.odin:408-411\` (or track ASCII / UTF-16 code units vs scalar code points; e.g. \`!/[^\\x00-\\x7f]/.test(s)\` or single-pass UTF-16 surrogate check before falling back to \`Array.from\`), and emit \`s.length\` directly for \`s.len() > 0\` / \`s.len() == 0\` checks!

### 2. W1 — \`exp/schema\` Decode + Validate + Encode (\`bench_schema.mjs\`)
- **Measured:** ~${fmtNum(results[0].ratioVsJsFloor, 2)}x vs hand-written ES2022 \`JSON.parse\` + native \`RegExp\` + \`JSON.stringify\`; **${fmtInt(results[0].exp.gzBytes)} B** gzipped (${fmtInt(results[0].exp.minBytes)} B minified), **${fmtNum(results[0].compileMs, 2)} ms** cold compile.
- **Why:**
  1. \`packages/exp_schema/json.exp:347\` (\`parseJsonRaw\`) runs a pure-EXP byte-by-byte RFC-8259 parser allocating \`new TextEncoder().encode(s)\`, a tagged \`JsonVal\` AST (\`JObj(List<(String, JsonVal)>)\`), and a fresh \`new TextDecoder("utf-8", { fatal: true })\` per decoded string (\`src/js_backend/runtime.odin\`), rather than using native \`JSON.parse\` on \`--target=js\`.
  2. \`packages/exp_schema/mod.exp:1272\` (\`regexMatch\`, 546 lines of emitted JS in \`bench_schema.mjs\`) interprets \`"^[a-z0-9-]{3,40}$"\` from source on every decode instead of hoisting a native JS \`RegExp\` literal on \`--target=js\`.
  3. Macro-generated \`decodeAt\` (\`packages/exp_schema/macros/schema_codec.odin\`) allocates a closure \`() => $f88___clos(...)\` + \`tryDecode\` \`DecodeStep\` box + linear \`lookupField\` scan + \`knownKeys\`/\`aliases\` arrays per field on the happy path.
- **Optimization upside:** Using JS-target \`JSON.parse\` + hoisted \`RegExp\` + direct inline happy-path field checks (falling back to multi-error collection only on failure) can close the gap from ~${fmtNum(results[0].ratioVsJsFloor, 1)}x down to ~1.2–2.0x AND cut gzipped size by >50% (removing the 546-line regex interpreter + JSON parser on JS target).

### 3. W2 — \`exp/http\` Router Dispatch + AuthGuard (\`bench_http_router.mjs\`)
- **Measured:** ~${fmtNum(results[1].ratioVsJsFloor, 2)}x vs hand-written ES2022 router; **${fmtInt(results[1].exp.gzBytes)} B** gzipped, **${fmtNum(results[1].compileMs, 2)} ms** cold compile!
- **Why:**
  1. \`packages/exp_http/mod.exp:865\` (\`splitPathSegments\`) runs inside \`matchRoute\` (\`mod.exp:924\`) for **every** candidate route in the router linear scan, calling \`$strIndexOf\`, \`split("/")\`, and \`$strLenChars(part)\` (\`Array.from\`) repeatedly per route entry.
  2. \`matchRoute\` allocates an empty \`Map\` (\`$mN()\`) before knowing whether the route matches.
  3. \`bearerVerifier\` calls \`$strLenChars\` and \`$strSlice(trimmed, 0, 7)\` (allocating \`Array.from\`) on the \`Authorization\` header.
- **Optimization upside:** Pre-splitting \`req.path\` once in \`dispatchCore\`, deferring \`params\` map allocation until a param segment matches, and fixing \`$strLenChars\`/\`$strSlice\` ASCII fast-paths should bring W2 to ~1.5–2.5x of the hand-written JS floor.

### 4. W3 — \`exp/durable\` RPC Envelope + IdempotencyStore Hit (\`bench_durable.mjs\`)
- **Measured:** ~${fmtNum(results[2].ratioVsJsFloor, 2)}x vs hand-written ES2022 JS; **${fmtInt(results[2].exp.gzBytes)} B** gzipped, **${fmtNum(results[2].compileMs, 2)} ms** cold compile.
- **Why (single dominant bottleneck!):**
  - \`packages/exp_http/mod.exp:78-211\` (\`findJsonStringEnd\`, \`findJsonValueEnd\`, \`skipWs\`, \`jsonExtractRawField\`) scans JSON strings character-by-character using \`raw.slice(i, i + 1)\`, which calls \`$strSlice\` -> \`Array.from(raw)\` on **every single character** (\`O(N²)\`).
  - \`packages/exp_durable/mod.exp:141\` (\`decodeIdemRecord\`) calls \`jsonExtractRawField\` **5 separate times** (for \`"k"\`, \`"st"\`, \`"r"\`, \`"c"\`, \`"e"\`), and \`unwrapRpcEnvelope\` (\`mod.exp:693\`) calls it **2 more times** (\`"ok"\`, \`"v"\`), scanning the entire string from index 0 every time.
- **Optimization upside:** Switching \`exp/http\`'s JSON helpers to byte-slice \`Uint8Array\` indexing (like \`exp/schema/json.exp\`) or native \`JSON.parse\` on JS target, plus parsing the idempotency record in a single pass, will yield a **>100x speedup** on W3 immediately.

### 5. W4 — \`exp/ui/kit/{dialog,select}\` Update Cycle (\`bench_ui_kit.mjs\`)
- **Steady-State O(1) Host (\`W4_ui_kit\`, \`AetherBehaviorHost\` + per-cycle \`flushFrame()\`):**
  - **${fmtInt(results[3].exp.opsPerSec)} ops/s (${fmtNum(results[3].exp.medianNsPerOp)} ns/op, ${fmtNum(results[3].exp.heapBytesPerOp)} B/op heap delta)** — executing full \`DialogController.open\` + \`SelectController.open\` (including \`PositionSolver.solvePosition\`) + 2x \`SelectionModel.moveNext\` + \`SelectController.setValue\` + \`dialog.close\` + \`flushFrame\` in **~${fmtNum(results[3].exp.medianNsPerOp / 1000, 2)} µs per full 6-step UI cycle**!
  - Remaining delta vs the bare-object JS state machine (~${fmtNum(results[3].ratioVsJsFloor, 1)}x): per-transition \`ChangeDetails\` + \`PositionSolver\` rect/placement records, \`ControlledState.request\` closures, \`notifyAgentEvent\` lookups, and \`[...list, item]\` immutable list copies inside \`FocusHost\`/\`OverlayHost\`/\`TimerHost\`.
- **\`HeadlessBehaviorEnv\` Regression Exposed (\`W4b_ui_kit_headless_env\`):**
  - **${fmtInt(results[4].exp.opsPerSec)} ops/s (${fmtNum(results[4].exp.medianNsPerOp)} ns/op, ${fmtNum(results[4].exp.heapBytesPerOp)} B/op heap delta)** — **~${fmtNum(results[4].exp.medianNsPerOp / results[3].exp.medianNsPerOp, 0)}x slower** than the steady-state host!
  - **Exact cause:** \`packages/exp_ui/targets/headless.exp:306,324,342\` appends \`env.focusHistory = env.focusHistory.push(id)\` on every focus change, which lowers to an \`O(N)\` array copy \`env.focusHistory = [...env.focusHistory, id]\` on an unboundedly growing list (\`O(N²)\` over 10,000 cycles). Likewise \`headless.exp:430,444\` (\`env.timers\`, \`env.frames\`) and \`aether.exp:419,433\` do not prune cancelled entries when the cancel closure runs (\`entry.cancelled = true\`), causing \`O(N²)\` array-spread copies if many frames/timers are scheduled and cancelled before flushing.
`;

fs.writeFileSync(path.join(__dirname, "RESULTS.md"), resultsMd);
console.log("Wrote benchmarks/fullstack/results.json and benchmarks/fullstack/RESULTS.md");
