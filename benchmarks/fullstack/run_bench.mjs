#!/usr/bin/env node
// Reproducible Node.js/V8 Physical Performance Floor Benchmark Suite:
// Compares compiled EXP vs optimized hand-written ES2022 JS baselines across 4 full-stack workloads:
//   1. Schema Decode + Validate + Encode (`ProjectCreate` & `ProjectJson` with `#schema.length`, `#schema.range`, `Instant`)
//   2. Static `#http.api` Generated Router (`projects.httpHandler`: `GET /projects/:id` + `POST /projects` + Auth)
//   3. Unified `#rpc.service` Frame Encode/Decode + `MemDoStorage` `IdempotencyStore` Hit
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

async function benchmarkFn(fn, batchOps, isAsync = false, warmupRuns = 3, measuredRuns = 9) {
  let checksum = 0;
  for (let w = 0; w < warmupRuns; w++) {
    checksum = Number(isAsync ? await fn(batchOps) : fn(batchOps));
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
    checksum = Number(isAsync ? await fn(batchOps) : fn(batchOps));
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
    isAsync: false,
  },
  {
    id: "W2_http_router",
    title: "Static #http.api Router (projects.httpHandler: GET /projects/:id + POST /projects + Auth)",
    expFile: path.join(__dirname, "bench_http_router.exp"),
    expExport: "benchHttpRouterWorkload",
    jsExport: "benchHttpRouterBaselineJs",
    jsFn: baselines.benchHttpRouterBaselineJs,
    batchOps: 5000,
    expArg: (n) => BigInt(n),
    isAsync: true,
  },
  {
    id: "W3_durable",
    title: "Unified #rpc.service Frame Encode/Decode + MemDoStorage IdempotencyStore Hit",
    expFile: path.join(__dirname, "bench_durable.exp"),
    expExport: "benchDurableWorkload",
    jsExport: "benchDurableBaselineJs",
    jsFn: baselines.benchDurableBaselineJs,
    batchOps: 5000,
    expArg: (n) => BigInt(n),
    isAsync: false,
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
    isAsync: false,
  },
  {
    id: "W4b_ui_kit_headless_env",
    title: "UI Kit Dialog + Select Update Cycle — HeadlessBehaviorEnv (10,000 transitions)",
    expFile: path.join(__dirname, "bench_ui_kit.exp"),
    expExport: "benchUiKitHeadlessEnv",
    jsExport: "benchUiKitBaselineJs",
    jsFn: baselines.benchUiKitBaselineJs,
    batchOps: 10000,
    expArg: (n) => BigInt(n),
    isAsync: false,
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

  const expStats = await benchmarkFn(expFn, w.batchOps, w.isAsync);
  const jsStats = await benchmarkFn(w.jsFn, w.batchOps, w.isAsync);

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

## Architecture Notes (Post-FS1–FS4 Redesign)

- **W1 (\`exp/schema\` — FS1):** Exercises \`ProjectCreate\` & \`ProjectJson\` with \`#schema.length(1, 40)\`, \`#schema.range(1, 100)\`, \`#schema.pattern\`, \`#schema.uuidV4\`, \`#schema.secret\`, \`#schema.alias\`, and \`schema.Instant\` using FS1's JS fast-path codec (**${fmtInt(results[0].exp.opsPerSec)} ops/s**, **${fmtNum(results[0].ratioVsJsFloor, 2)}x** vs hand-written \`JSON.parse\` + \`RegExp\` + \`JSON.stringify\`, **${fmtInt(results[0].exp.gzBytes)} B** gzipped).
- **W2 (\`#http.api\` — FS2):** Benchmarks the AOT static generated router \`projects.httpHandler\` directly (replacing legacy dynamic \`http.Router\` + \`http.AuthGuard\`), including full \`GET /projects/:id\` UUIDv4 path validation, \`POST /projects\` bearer \`Auth\` handler + \`ProjectCreate\` body validation, and \`ProjectPublic\` serialization (**${fmtInt(results[1].exp.opsPerSec)} ops/s**, **${fmtNum(results[1].ratioVsJsFloor, 2)}x** vs hand-written async ES2022 static router, **${fmtInt(results[1].exp.gzBytes)} B** gzipped).
- **W3 (\`#rpc.service\` + \`exp/durable\` — FS3):** Benchmarks unified \`rpc.encodeRpcFrame\` / \`rpc.decodeRpcFrame\` (\`RpcFrame.Data\`) + \`durable.MemDoStorage\` + \`durable.IdempotencyStore\` lookup hit with TTL verification (**${fmtInt(results[2].exp.opsPerSec)} ops/s**, **${fmtNum(results[2].ratioVsJsFloor, 2)}x** vs hand-written ES2022 JS, **${fmtInt(results[2].exp.gzBytes)} B** gzipped).
- **W4 & W4b (\`exp/ui/kit/{dialog,select}\`):** Benchmarks 10,000 full 6-step headless Dialog + Select open/position/highlight/commit/close cycles under both \`AetherBehaviorHost\` (**${fmtInt(results[3].exp.opsPerSec)} ops/s**, **${fmtNum(results[3].exp.medianNsPerOp)} ns/op**) and \`HeadlessBehaviorEnv\` (**${fmtInt(results[4].exp.opsPerSec)} ops/s**, **${fmtNum(results[4].exp.medianNsPerOp)} ns/op**).
`;

fs.writeFileSync(path.join(__dirname, "RESULTS.md"), resultsMd);
console.log("Wrote benchmarks/fullstack/results.json and benchmarks/fullstack/RESULTS.md");
