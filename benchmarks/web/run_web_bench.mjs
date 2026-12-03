#!/usr/bin/env node
// Head-to-Head Web Framework Benchmarks:
//   Exp (100% Exp) vs Optimized Vanilla JS vs SolidJS (babel-preset-solid) vs Svelte 5 (svelte/compiler runes) vs Effect UI (effect@4.x effect/ui/html)
// Real browser execution in Chromium via Playwright:
//   - COOP/COEP cross-origin isolation (5us high-resolution performance.now())
//   - CDP HeapProfiler.collectGarbage before every measured operation
//   - Full JS + microtask + Blink style/layout/paint measurement (rAF -> MessageChannel)
//   - Interleaved rotated multi-round execution across all 5 frameworks
//   - Strict DOM identity & state correctness oracles on every operation

import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import http from "node:http";
import os from "node:os";
import path from "node:path";
import zlib from "node:zlib";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, "../..");
const APPS_DIR = path.join(__dirname, "apps");
const TOOLCHAIN = path.join(REPO_ROOT, "web", "toolchain", "node_modules");
const EXP_BIN = path.join(REPO_ROOT, "build", "exp");
const RESULTS_PATH = path.join(__dirname, "results.json");

const require = createRequire(import.meta.url);
const esbuild = require(path.join(TOOLCHAIN, "esbuild"));
const babel = require(path.join(TOOLCHAIN, "@babel", "core"));
const solidPreset = require(path.join(TOOLCHAIN, "babel-preset-solid"));
const playwright = require(path.join(TOOLCHAIN, "playwright"));
const svelteCompiler = await import(path.join(TOOLCHAIN, "svelte", "src", "compiler", "index.js"));

function readVersion(pkg) {
  return JSON.parse(fs.readFileSync(path.join(TOOLCHAIN, ...pkg.split("/"), "package.json"), "utf8")).version;
}

const FRAMEWORKS = ["vanilla", "exp", "exp_ui", "solid", "svelte", "effect_ui"];
// Perfectly balanced 12-round Latin square (forward + reverse):
// every framework appears exactly twice in each slot (0..5) and in both relative orders.
const ROUND_ORDERS = [
  ["vanilla", "exp", "exp_ui", "solid", "svelte", "effect_ui"],
  ["exp", "exp_ui", "solid", "svelte", "effect_ui", "vanilla"],
  ["exp_ui", "solid", "svelte", "effect_ui", "vanilla", "exp"],
  ["solid", "svelte", "effect_ui", "vanilla", "exp", "exp_ui"],
  ["svelte", "effect_ui", "vanilla", "exp", "exp_ui", "solid"],
  ["effect_ui", "vanilla", "exp", "exp_ui", "solid", "svelte"],
  ["effect_ui", "svelte", "solid", "exp_ui", "exp", "vanilla"],
  ["svelte", "solid", "exp_ui", "exp", "vanilla", "effect_ui"],
  ["solid", "exp_ui", "exp", "vanilla", "effect_ui", "svelte"],
  ["exp_ui", "exp", "vanilla", "effect_ui", "svelte", "solid"],
  ["exp", "vanilla", "effect_ui", "svelte", "solid", "exp_ui"],
  ["vanilla", "effect_ui", "svelte", "solid", "exp_ui", "exp"],
];
const ROUNDS = ROUND_ORDERS.length;
const WARMUPS_PER_ROUND = 1;
const SAMPLES_PER_ROUND = 1; // 10 interleaved samples total per fast DOM op
const CREATE10K_WARMUPS_PER_ROUND = 1;
const CREATE10K_SAMPLES_PER_ROUND = 1; // 10 interleaved samples total for create10k (>= 5)
const DIAMOND_WARMUPS_PER_ROUND = 2;
const DIAMOND_SAMPLES_PER_ROUND = 2; // 20 interleaved samples total for diamond10k

const buildDir = fs.mkdtempSync(path.join(os.tmpdir(), "exp-web-bench-"));
const nodePaths = [TOOLCHAIN];

// 1. Build all 5 bundles with production minification & real framework compilers
async function buildBundles() {
  const bundles = {};

  // A. Exp (compiled by ./build/exp build + minified by esbuild)
  const expTmp = path.join(buildDir, "exp_raw");
  fs.mkdirSync(expTmp, { recursive: true });
  execFileSync(
    EXP_BIN,
    ["build", path.join(APPS_DIR, "exp_bench.exp"), "--no-cache", "--out-dir", expTmp],
    { stdio: "inherit" },
  );
  const expMjs = path.join(expTmp, "exp_bench.mjs");
  const expRes = await esbuild.build({
    entryPoints: [expMjs],
    bundle: true,
    format: "esm",
    minify: true,
    write: false,
  });
  bundles.exp = expRes.outputFiles[0].contents;

  // A2. Exp UI (declarative #ui.component macro package compiled with --cfg ui=web + esbuild)
  const expUiTmp = path.join(buildDir, "exp_ui_raw");
  fs.mkdirSync(expUiTmp, { recursive: true });
  execFileSync(
    EXP_BIN,
    [
      "build",
      path.join(APPS_DIR, "exp_ui_bench.exp"),
      "--cfg",
      "ui=web",
      "--no-cache",
      "--out-dir",
      expUiTmp,
    ],
    { stdio: "inherit" },
  );
  const expUiMjs = path.join(expUiTmp, "exp_ui_bench.mjs");
  const expUiRes = await esbuild.build({
    entryPoints: [expUiMjs],
    bundle: true,
    format: "esm",
    minify: true,
    write: false,
  });
  bundles.exp_ui = expUiRes.outputFiles[0].contents;

  // B. Optimized Vanilla JS
  const vanRes = await esbuild.build({
    entryPoints: [path.join(APPS_DIR, "vanilla_bench.mjs")],
    bundle: true,
    format: "esm",
    minify: true,
    write: false,
  });
  bundles.vanilla = vanRes.outputFiles[0].contents;

  // C. SolidJS (babel-preset-solid + esbuild)
  const solidSrc = fs.readFileSync(path.join(APPS_DIR, "solid_bench.jsx"), "utf8");
  const solidTransformed = babel.transformSync(solidSrc, {
    filename: "solid_bench.jsx",
    presets: [[solidPreset, { generate: "dom", hydratable: false }]],
  });
  const solidRes = await esbuild.build({
    stdin: {
      contents: solidTransformed.code,
      resolveDir: APPS_DIR,
      loader: "js",
    },
    bundle: true,
    format: "esm",
    minify: true,
    nodePaths,
    conditions: ["browser", "import"],
    write: false,
  });
  bundles.solid = solidRes.outputFiles[0].contents;

  // D. Svelte 5 (svelte/compiler runes + esbuild)
  const sveltePlugin = {
    name: "svelte5-compiler",
    setup(build) {
      build.onLoad({ filter: /\.svelte$/ }, (args) => {
        const src = fs.readFileSync(args.path, "utf8");
        const out = svelteCompiler.compile(src, {
          filename: args.path,
          generate: "client",
          runes: true,
          dev: false,
        });
        return { contents: out.js.code, loader: "js", resolveDir: path.dirname(args.path) };
      });
      build.onLoad({ filter: /\.svelte\.js$/ }, (args) => {
        const src = fs.readFileSync(args.path, "utf8");
        const out = svelteCompiler.compileModule(src, {
          filename: args.path,
          generate: "client",
          dev: false,
        });
        return { contents: out.js.code, loader: "js", resolveDir: path.dirname(args.path) };
      });
    },
  };
  const svelteRes = await esbuild.build({
    entryPoints: [path.join(APPS_DIR, "svelte_entry.mjs")],
    bundle: true,
    format: "esm",
    minify: true,
    nodePaths,
    conditions: ["browser", "import"],
    plugins: [sveltePlugin],
    write: false,
  });
  bundles.svelte = svelteRes.outputFiles[0].contents;

  // E. Effect UI (effect/ui + effect/ui/html + effect/reactivity, production conditions + esbuild)
  const effectUiRes = await esbuild.build({
    entryPoints: [path.join(APPS_DIR, "effect_ui_bench.mjs")],
    bundle: true,
    format: "esm",
    minify: true,
    nodePaths,
    conditions: ["browser", "production", "import"],
    write: false,
  });
  bundles.effect_ui = effectUiRes.outputFiles[0].contents;

  const sizes = {};
  for (const [name, buf] of Object.entries(bundles)) {
    fs.writeFileSync(path.join(buildDir, `${name}.mjs`), buf);
    sizes[name] = {
      minifiedBytes: buf.length,
      gzipBytes: zlib.gzipSync(buf, { level: 9 }).length,
    };
  }
  return { bundles, sizes };
}

function median(arr) {
  const s = [...arr].sort((a, b) => a - b);
  const mid = Math.floor(s.length / 2);
  return s.length % 2 === 1 ? s[mid] : (s[mid - 1] + s[mid]) / 2;
}

function roundMs(v) {
  return Number(v.toFixed(v < 1 ? 3 : 2));
}

function formatMsDisplay(v) {
  if (v < 1) return v.toFixed(3);
  return v.toFixed(2);
}

const { sizes } = await buildBundles();

// Serve bundles on local HTTP server with COOP/COEP headers for 5us high-res performance.now()
const ISOLATION_HEADERS = {
  "Cross-Origin-Opener-Policy": "same-origin",
  "Cross-Origin-Embedder-Policy": "require-corp",
  "Cross-Origin-Resource-Policy": "same-origin",
};

const server = http.createServer((req, res) => {
  const url = new URL(req.url, "http://127.0.0.1");
  if (url.pathname.startsWith("/bundle/") && url.pathname.endsWith(".mjs")) {
    const file = path.join(buildDir, path.basename(url.pathname));
    if (fs.existsSync(file)) {
      res.writeHead(200, {
        "Content-Type": "application/javascript; charset=utf-8",
        ...ISOLATION_HEADERS,
      });
      res.end(fs.readFileSync(file));
      return;
    }
  }
  const fw = url.searchParams.get("fw");
  if (url.pathname === "/" && fw && FRAMEWORKS.includes(fw)) {
    res.writeHead(200, {
      "Content-Type": "text/html; charset=utf-8",
      ...ISOLATION_HEADERS,
    });
    res.end(`<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <title>${fw} bench</title>
  <style>.danger { background: #f2dede; }</style>
</head>
<body>
  <div id="root"></div>
  <script type="module">
    import { mountBench, runDiamondBench } from "/bundle/${fw}.mjs";
    mountBench(document.getElementById("root"));
    window.__runDiamond = runDiamondBench;
    const __mc = new MessageChannel();
    // Measure inside requestAnimationFrame so Blink runs JS + microtask drain (Svelte 5)
    // + UpdateLayoutTree + Layout + PrePaint + Paint in the same frame, then delivers
    // the MessageChannel macrotask immediately after Paint commit (zero VSync idle wait).
    window.__measureAction = (selector) =>
      new Promise((resolve, reject) => {
        const el = document.querySelector(selector);
        if (!el) {
          reject(new Error("Selector not found: " + selector));
          return;
        }
        requestAnimationFrame(() => {
          const t0 = performance.now();
          try {
            el.click();
          } catch (err) {
            reject(err);
            return;
          }
          __mc.port1.onmessage = () => resolve(performance.now() - t0);
          __mc.port2.postMessage(null);
        });
      });
    window.__ready = true;
  </script>
</body>
</html>`);
    return;
  }
  res.writeHead(404);
  res.end("Not Found");
});

await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
const { port } = server.address();
const baseUrl = `http://127.0.0.1:${port}`;

async function runFrameworkRound(browser, fw) {
  const context = await browser.newContext();
  const page = await context.newPage();
  const cdp = await context.newCDPSession(page);
  const errors = [];
  page.on("pageerror", (e) => errors.push(e.message));

  await page.goto(`${baseUrl}/?fw=${fw}`);
  await page.waitForFunction(() => window.__ready === true);

  // Verify COOP/COEP cross-origin isolation (required for 5us performance.now())
  const isolated = await page.evaluate(() => window.crossOriginIsolated === true);
  assert.equal(isolated, true, `${fw}: window.crossOriginIsolated must be true`);

  async function gc() {
    await cdp.send("HeapProfiler.collectGarbage");
  }

  async function gcAndHeapMB() {
    await gc();
    const bytes = await page.evaluate(() => performance.memory?.usedJSHeapSize || 0);
    return bytes / (1024 * 1024);
  }

  async function measureSamples(setupFn, actionSelector, verifyFn, warmups, samplesPerRound) {
    const out = [];
    for (let r = 0; r < warmups + samplesPerRound; r++) {
      let ctxData;
      if (setupFn) ctxData = await setupFn();
      await gc();
      const dt = await page.evaluate((sel) => window.__measureAction(sel), actionSelector);
      if (verifyFn) await verifyFn(ctxData);
      if (r >= warmups) out.push(dt);
    }
    return out;
  }

  const samples = {};

  // 1. Create 1,000 rows
  samples.create1k_ms = await measureSamples(
    async () => {
      await page.evaluate(() => window.__measureAction("#clear"));
    },
    "#run",
    async () => {
      assert.equal(await page.locator("#tbody tr").count(), 1000, `${fw}: create1k row count`);
    },
    WARMUPS_PER_ROUND,
    SAMPLES_PER_ROUND,
  );

  // 2. Replace 1,000 rows (strict oracle: count == 1000 AND first/last IDs > previous max ID)
  samples.replace1k_ms = await measureSamples(
    async () => {
      await page.evaluate(() => window.__measureAction("#run"));
      return await page.evaluate(() => {
        const trs = document.querySelectorAll("#tbody tr");
        let maxId = -1;
        for (const tr of trs) {
          const id = parseInt(tr.getAttribute("data-id"), 10);
          if (id > maxId) maxId = id;
        }
        return { prevCount: trs.length, prevMaxId: maxId };
      });
    },
    "#run",
    async ({ prevCount, prevMaxId }) => {
      assert.equal(prevCount, 1000, `${fw}: replace1k pre-condition count`);
      const after = await page.evaluate(() => {
        const trs = document.querySelectorAll("#tbody tr");
        const firstTr = trs[0];
        const lastTr = trs[trs.length - 1];
        return {
          count: trs.length,
          firstId: firstTr ? parseInt(firstTr.getAttribute("data-id"), 10) : NaN,
          lastId: lastTr ? parseInt(lastTr.getAttribute("data-id"), 10) : NaN,
          firstCellId: firstTr ? parseInt(firstTr.firstElementChild.textContent, 10) : NaN,
          lastCellId: lastTr ? parseInt(lastTr.firstElementChild.textContent, 10) : NaN,
        };
      });
      assert.equal(after.count, 1000, `${fw}: replace1k row count`);
      assert.ok(
        Number.isInteger(after.firstId) && after.firstId > prevMaxId,
        `${fw}: replace1k first row ID (${after.firstId}) must be > previous max ID (${prevMaxId})`,
      );
      assert.ok(
        Number.isInteger(after.lastId) && after.lastId > prevMaxId && after.lastId > after.firstId,
        `${fw}: replace1k last row ID (${after.lastId}) must be > previous max ID (${prevMaxId}) and > firstId (${after.firstId})`,
      );
      assert.equal(after.firstCellId, after.firstId, `${fw}: replace1k first cell matches data-id`);
      assert.equal(after.lastCellId, after.lastId, `${fw}: replace1k last cell matches data-id`);
    },
    WARMUPS_PER_ROUND,
    SAMPLES_PER_ROUND,
  );

  // 3. Partial update (every 10th row)
  await page.evaluate(() => window.__measureAction("#run"));
  samples.partialUpdate_ms = await measureSamples(
    async () => {
      return await page.evaluate(() => {
        const trs = document.querySelectorAll("#tbody tr");
        return {
          prev0: trs[0].querySelector(".lbl").textContent,
          prev1: trs[1].querySelector(".lbl").textContent,
          prev10: trs[10].querySelector(".lbl").textContent,
        };
      });
    },
    "#update",
    async ({ prev0, prev1, prev10 }) => {
      const after = await page.evaluate(() => {
        const trs = document.querySelectorAll("#tbody tr");
        return {
          cur0: trs[0].querySelector(".lbl").textContent,
          cur1: trs[1].querySelector(".lbl").textContent,
          cur10: trs[10].querySelector(".lbl").textContent,
        };
      });
      assert.equal(after.cur0, prev0 + " !!!", `${fw}: partialUpdate row 0 updated`);
      assert.equal(after.cur10, prev10 + " !!!", `${fw}: partialUpdate row 10 updated`);
      assert.equal(after.cur1, prev1, `${fw}: partialUpdate row 1 untouched`);
    },
    WARMUPS_PER_ROUND,
    SAMPLES_PER_ROUND,
  );

  // 4. Select row
  await page.evaluate(() => window.__measureAction("#run"));
  samples.selectRow_ms = await measureSamples(
    async () => {
      await page.evaluate(() => window.__measureAction("#tbody tr:nth-child(2) .lbl"));
    },
    "#tbody tr:nth-child(500) .lbl",
    async () => {
      const state = await page.evaluate(() => {
        const tr2 = document.querySelector("#tbody tr:nth-child(2)");
        const tr500 = document.querySelector("#tbody tr:nth-child(500)");
        return {
          cls2: tr2?.getAttribute("class") || "",
          cls500: tr500?.getAttribute("class") || "",
          dangerCount: document.querySelectorAll("#tbody tr.danger").length,
        };
      });
      assert.equal(state.cls500, "danger", `${fw}: selected row 500 class`);
      assert.notEqual(state.cls2, "danger", `${fw}: deselected previous row 2`);
      assert.equal(state.dangerCount, 1, `${fw}: exactly one selected row`);
    },
    WARMUPS_PER_ROUND,
    SAMPLES_PER_ROUND,
  );

  // 5. Swap rows (1 <-> 998) + strict DOM node identity (===) oracle on every run
  await page.evaluate(() => window.__measureAction("#run"));
  samples.swapRows_ms = await measureSamples(
    async () => {
      await page.evaluate(() => {
        const trs = document.querySelectorAll("#tbody tr");
        window.__swapA = trs[1];
        window.__swapB = trs[998];
      });
    },
    "#swaprows",
    async () => {
      const ok = await page.evaluate(() => {
        const trs = document.querySelectorAll("#tbody tr");
        return trs.length === 1000 && trs[1] === window.__swapB && trs[998] === window.__swapA;
      });
      assert.equal(ok, true, `${fw}: swapRows must swap exact DOM <tr> identity (===) at indices 1 and 998`);
    },
    WARMUPS_PER_ROUND,
    SAMPLES_PER_ROUND,
  );

  // 6. Remove single row (strict oracle: count == 999 AND captured target row ID gone from DOM)
  samples.removeRow_ms = await measureSamples(
    async () => {
      await page.evaluate(() => window.__measureAction("#run"));
      return await page.evaluate(() => {
        const tr = document.querySelector("#tbody tr:nth-child(500)");
        return { targetId: tr ? tr.getAttribute("data-id") : null };
      });
    },
    "#tbody tr:nth-child(500) .remove",
    async ({ targetId }) => {
      assert.ok(targetId !== null && targetId !== "", `${fw}: captured target row ID before remove`);
      const after = await page.evaluate((id) => {
        const trs = document.querySelectorAll("#tbody tr");
        const byAttr = document.querySelector(`#tbody tr[data-id="${id}"]`);
        let byCell = false;
        for (const tr of trs) {
          if (tr.firstElementChild.textContent === id) {
            byCell = true;
            break;
          }
        }
        return { count: trs.length, stillPresentByAttr: byAttr !== null, stillPresentByCell: byCell };
      }, targetId);
      assert.equal(after.count, 999, `${fw}: removeRow count`);
      assert.equal(after.stillPresentByAttr, false, `${fw}: removed row data-id=${targetId} must be gone`);
      assert.equal(after.stillPresentByCell, false, `${fw}: removed row cell id=${targetId} must be gone`);
    },
    WARMUPS_PER_ROUND,
    SAMPLES_PER_ROUND,
  );

  // 7. Append 1,000 rows to 1,000 rows (strict oracle: count == 2000 AND existing row 0 & 999 DOM ===)
  samples.append1k_ms = await measureSamples(
    async () => {
      await page.evaluate(() => window.__measureAction("#run"));
      await page.evaluate(() => {
        const trs = document.querySelectorAll("#tbody tr");
        window.__appendFirst = trs[0];
        window.__appendLast = trs[999];
      });
    },
    "#add",
    async () => {
      const check = await page.evaluate(() => {
        const trs = document.querySelectorAll("#tbody tr");
        return {
          count: trs.length,
          sameFirst: trs[0] === window.__appendFirst,
          sameLast: trs[999] === window.__appendLast,
        };
      });
      assert.equal(check.count, 2000, `${fw}: append1k count`);
      assert.equal(check.sameFirst, true, `${fw}: append1k must preserve exact DOM <tr> identity at index 0`);
      assert.equal(check.sameLast, true, `${fw}: append1k must preserve exact DOM <tr> identity at index 999`);
    },
    WARMUPS_PER_ROUND,
    SAMPLES_PER_ROUND,
  );

  // 8. Clear 1,000 rows
  samples.clear1k_ms = await measureSamples(
    async () => {
      await page.evaluate(() => window.__measureAction("#run"));
    },
    "#clear",
    async () => {
      assert.equal(await page.locator("#tbody tr").count(), 0, `${fw}: clear count`);
    },
    WARMUPS_PER_ROUND,
    SAMPLES_PER_ROUND,
  );

  // 9. Create 10,000 rows (interleaved across all 5 rounds -> >= 5 measured runs)
  samples.create10k_ms = await measureSamples(
    async () => {
      await page.evaluate(() => window.__measureAction("#clear"));
    },
    "#runlots",
    async () => {
      assert.equal(await page.locator("#tbody tr").count(), 10000, `${fw}: create10k count`);
    },
    CREATE10K_WARMUPS_PER_ROUND,
    CREATE10K_SAMPLES_PER_ROUND,
  );

  // 10. Memory footprint (after 1,000 rows & after clear)
  await page.evaluate(() => window.__measureAction("#clear"));
  const heapEmptyBefore = await gcAndHeapMB();
  await page.evaluate(() => window.__measureAction("#run"));
  const heap1k = await gcAndHeapMB();
  await page.evaluate(() => window.__measureAction("#clear"));
  const heapAfterClear = await gcAndHeapMB();
  samples.heap_1k_mb = [heap1k];
  samples.heap_delta_1k_mb = [Math.max(0, heap1k - heapEmptyBefore)];
  samples.heap_after_clear_mb = [heapAfterClear];

  // 11. Reactive Diamond Fan-Out (10,000 glitch-free updates, GC before each measured run)
  const expectedSum = 3 + (10000 * (5 * 1 + 3 + 5 * 10000 + 3)) / 2; // 250055003
  samples.diamond10k_ms = [];
  for (let r = 0; r < DIAMOND_WARMUPS_PER_ROUND + DIAMOND_SAMPLES_PER_ROUND; r++) {
    await gc();
    const dt = await page.evaluate(
      ({ expSum, isExp }) => {
        const arg = isExp ? 10000n : 10000;
        const t0 = performance.now();
        const got = Number(window.__runDiamond(arg));
        const elapsed = performance.now() - t0;
        if (got !== expSum) {
          throw new Error(`diamond sum mismatch: got ${got}, expected ${expSum}`);
        }
        return elapsed;
      },
      { expSum: expectedSum, isExp: fw === "exp" || fw === "exp_ui" },
    );
    if (r >= DIAMOND_WARMUPS_PER_ROUND) samples.diamond10k_ms.push(dt);
  }

  assert.equal(errors.length, 0, `${fw} page errors: ${errors.join("; ")}`);
  await context.close();
  return samples;
}

const browser = await playwright.chromium.launch({
  headless: true,
  args: ["--enable-precise-memory-info", "--js-flags=--expose-gc"],
});

const allMetricKeys = [
  "create1k_ms",
  "replace1k_ms",
  "partialUpdate_ms",
  "selectRow_ms",
  "swapRows_ms",
  "removeRow_ms",
  "append1k_ms",
  "clear1k_ms",
  "create10k_ms",
  "heap_1k_mb",
  "heap_delta_1k_mb",
  "heap_after_clear_mb",
  "diamond10k_ms",
];

const pooled = {};
for (const fw of FRAMEWORKS) {
  pooled[fw] = {};
  for (const k of allMetricKeys) pooled[fw][k] = [];
}

try {
  // Throwaway browser warmup pass so cold Chromium process/Blink startup does not penalize Round 1
  console.log("Warming up Chromium...");
  await runFrameworkRound(browser, "vanilla");

  // Run interleaved rotated rounds across all 5 frameworks
  for (let roundIdx = 0; roundIdx < ROUNDS; roundIdx++) {
    const order = ROUND_ORDERS[roundIdx];
    console.log(`Round ${roundIdx + 1}/${ROUNDS} order: [${order.join(", ")}]`);
    for (const fw of order) {
      const roundSamples = await runFrameworkRound(browser, fw);
      for (const k of allMetricKeys) {
        pooled[fw][k].push(...roundSamples[k]);
      }
    }
  }
} finally {
  await browser.close();
  server.close();
  fs.rmSync(buildDir, { recursive: true, force: true });
}

const results = {};
for (const fw of FRAMEWORKS) {
  const metrics = {};
  for (const k of allMetricKeys) {
    const med = median(pooled[fw][k]);
    if (k === "diamond10k_ms") {
      metrics[k] = Number(med.toFixed(3));
    } else if (k.startsWith("heap_")) {
      metrics[k] = Number(med.toFixed(2));
    } else {
      metrics[k] = roundMs(med);
    }
  }
  results[fw] = {
    bundle: sizes[fw],
    metrics,
  };
}

// Compute geometric mean DOM slowdown relative to Optimized Vanilla JS (no clamping!)
const domKeys = [
  "create1k_ms",
  "replace1k_ms",
  "partialUpdate_ms",
  "selectRow_ms",
  "swapRows_ms",
  "removeRow_ms",
  "append1k_ms",
  "clear1k_ms",
  "create10k_ms",
];

for (const fw of FRAMEWORKS) {
  let prod = 1;
  for (const k of domKeys) {
    const base = results.vanilla.metrics[k];
    const val = results[fw].metrics[k];
    assert.ok(base > 0 && val > 0, `Expected positive timing for ${fw}.${k} (val=${val}, base=${base})`);
    prod *= val / base;
  }
  results[fw].geoMeanVsVanilla = Number(Math.pow(prod, 1 / domKeys.length).toFixed(3));
}

const report = {
  generatedAt: new Date().toISOString(),
  environment: {
    node: process.version,
    chromium: browser.version(),
    solidJs: readVersion("solid-js"),
    babelPresetSolid: readVersion("babel-preset-solid"),
    svelte: readVersion("svelte"),
    effectUi: readVersion("effect"),
    esbuild: readVersion("esbuild"),
    crossOriginIsolated: true,
    timerResolution: "5us (COOP same-origin + COEP require-corp)",
    gcBeforeEachOp: "CDP HeapProfiler.collectGarbage",
    measurementBoundary:
      "Action dispatched inside requestAnimationFrame(); end timestamp captured in MessageChannel macrotask after Blink microtask drain, UpdateLayoutTree, Layout, PrePaint, and Paint commit (zero VSync idle wait).",
    interleavedRounds: ROUNDS,
    roundOrders: ROUND_ORDERS,
    warmupsPerRound: WARMUPS_PER_ROUND,
    samplesPerRound: SAMPLES_PER_ROUND,
    fastOpSamplesTotal: ROUNDS * SAMPLES_PER_ROUND,
    create10kSamplesTotal: ROUNDS * CREATE10K_SAMPLES_PER_ROUND,
    diamondSamplesTotal: ROUNDS * DIAMOND_SAMPLES_PER_ROUND,
  },
  frameworks: results,
};

fs.writeFileSync(RESULTS_PATH, JSON.stringify(report, null, 2) + "\n", "utf8");

// Print clear head-to-head table
console.log(
  `\n=== Head-to-Head Web Framework Benchmarks (Real Chromium, COOP/COEP 5us, ${ROUNDS} interleaved rounds) ===`,
);
const rows = [
  ["Create 1,000 rows (ms)", "create1k_ms", "ms"],
  ["Replace 1,000 rows (ms)", "replace1k_ms", "ms"],
  ["Partial update 10th (ms)", "partialUpdate_ms", "ms"],
  ["Select row (ms)", "selectRow_ms", "ms"],
  ["Swap rows 1<->998 (ms)", "swapRows_ms", "ms"],
  ["Remove single row (ms)", "removeRow_ms", "ms"],
  ["Append 1,000 rows (ms)", "append1k_ms", "ms"],
  ["Clear 1,000 rows (ms)", "clear1k_ms", "ms"],
  ["Create 10,000 rows (ms)", "create10k_ms", "ms"],
  ["Reactive diamond 10k (ms)", "diamond10k_ms", "diamond"],
  ["Heap @ 1k rows (MB)", "heap_1k_mb", "mb"],
  ["Heap delta 1k (MB)", "heap_delta_1k_mb", "mb"],
];
console.log(
  "Metric".padEnd(28) +
    "Vanilla JS".padStart(12) +
    "Exp".padStart(12) +
    "Exp UI".padStart(12) +
    "SolidJS".padStart(12) +
    "Svelte 5".padStart(12) +
    "Effect UI".padStart(12),
);
console.log("-".repeat(100));
for (const [label, key, fmt] of rows) {
  const cell = (v) =>
    fmt === "diamond" ? v.toFixed(3) : fmt === "mb" ? v.toFixed(2) : formatMsDisplay(v);
  console.log(
    label.padEnd(28) +
      cell(results.vanilla.metrics[key]).padStart(12) +
      cell(results.exp.metrics[key]).padStart(12) +
      cell(results.exp_ui.metrics[key]).padStart(12) +
      cell(results.solid.metrics[key]).padStart(12) +
      cell(results.svelte.metrics[key]).padStart(12) +
      cell(results.effect_ui.metrics[key]).padStart(12),
  );
}
console.log("-".repeat(100));
console.log(
  "Bundle min (bytes)".padEnd(28) +
    String(results.vanilla.bundle.minifiedBytes).padStart(12) +
    String(results.exp.bundle.minifiedBytes).padStart(12) +
    String(results.exp_ui.bundle.minifiedBytes).padStart(12) +
    String(results.solid.bundle.minifiedBytes).padStart(12) +
    String(results.svelte.bundle.minifiedBytes).padStart(12) +
    String(results.effect_ui.bundle.minifiedBytes).padStart(12),
);
console.log(
  "Bundle gzip (bytes)".padEnd(28) +
    String(results.vanilla.bundle.gzipBytes).padStart(12) +
    String(results.exp.bundle.gzipBytes).padStart(12) +
    String(results.exp_ui.bundle.gzipBytes).padStart(12) +
    String(results.solid.bundle.gzipBytes).padStart(12) +
    String(results.svelte.bundle.gzipBytes).padStart(12) +
    String(results.effect_ui.bundle.gzipBytes).padStart(12),
);
console.log(
  "DOM GeoMean vs Vanilla".padEnd(28) +
    `${results.vanilla.geoMeanVsVanilla}x`.padStart(12) +
    `${results.exp.geoMeanVsVanilla}x`.padStart(12) +
    `${results.exp_ui.geoMeanVsVanilla}x`.padStart(12) +
    `${results.solid.geoMeanVsVanilla}x`.padStart(12) +
    `${results.svelte.geoMeanVsVanilla}x`.padStart(12) +
    `${results.effect_ui.geoMeanVsVanilla}x`.padStart(12),
);
console.log(`\nSaved detailed results to ${RESULTS_PATH}`);
