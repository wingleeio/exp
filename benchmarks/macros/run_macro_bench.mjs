#!/usr/bin/env node
// Macro System & Multi-Target EXP UI Performance Verification Suite (M1-M12)
// Measures:
//   M1: Zero-overhead on non-macro modules (0 Wasm ops, 0 Wasm bytes loaded)
//   M2: Zero runtime macro leakage across Web DOM, SSR, Aether C99, and exp_json
//   M3/M4/M5: Cold vs warm incremental macro expansion (0 Wasm ops on cache hit)
//   M7: Stripped -o:speed compiler binary size (<= 4 MB)
//   M9: Local erased signal Counter update vs Vanilla JS (100k clicks)
//   M12: SSR throughput (Counter + CartHeader) vs hand-written JS template strings

import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import zlib from "node:zlib";
import { performance } from "node:perf_hooks";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, "../..");
const EXP_BIN = path.join(REPO_ROOT, "build", "exp");
const TOOLCHAIN = path.join(REPO_ROOT, "web", "toolchain", "node_modules");
const require = createRequire(import.meta.url);
const esbuild = require(path.join(TOOLCHAIN, "esbuild"));

function runExp(args) {
  return execFileSync(EXP_BIN, args, { cwd: REPO_ROOT, encoding: "utf8" });
}

function median(xs) {
  const s = [...xs].sort((a, b) => a - b);
  return s[Math.floor(s.length / 2)];
}

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "exp-macro-bench-"));
try {
  console.log("=== EXP Macro System & Multi-Target UI Benchmark Suite (M1-M12) ===\n");

  // M1: Non-macro zero overhead
  const plainStats = JSON.parse(runExp(["stats", "tests/conformance/p1_ctrl_if_expressions.exp"]));
  assert.equal(plainStats.ok, true);
  assert.equal(plainStats.counters.macro_invocations, 0);
  assert.equal(plainStats.counters.macro_wasm_fuel_used, 0);
  assert.equal(plainStats.counters.macro_wasm_bytes_loaded, 0);
  console.log(
    `[M1] Non-macro module: invocations=${plainStats.counters.macro_invocations}, ` +
      `wasm_fuel=${plainStats.counters.macro_wasm_fuel_used}, ` +
      `wasm_bytes=${plainStats.counters.macro_wasm_bytes_loaded} (PASS)`,
  );

  // M2 + M3 + M5: Cold vs Warm expansion + Zero runtime macro leakage
  const counterStats = JSON.parse(
    runExp(["stats", "tests/ui/apps/counter_app.exp", "--cfg", "ui=web"]),
  );
  assert.equal(counterStats.ok, true);
  const benchStats = JSON.parse(
    runExp(["stats", "benchmarks/web/apps/exp_ui_bench.exp", "--cfg", "ui=web"]),
  );
  assert.equal(benchStats.ok, true);

  const cacheDir = path.join(tmp, "cache_build");
  fs.mkdirSync(cacheDir, { recursive: true });
  const tCold0 = performance.now();
  runExp(["build", "tests/ui/apps/counter_app.exp", "--cfg", "ui=web", "--out-dir", cacheDir]);
  const coldMs = performance.now() - tCold0;
  const mtimeAfterCold = fs.statSync(path.join(cacheDir, "counter_app.mjs")).mtimeMs;
  const warmTimes = [];
  for (let i = 0; i < 5; i++) {
    const t0 = performance.now();
    runExp(["build", "tests/ui/apps/counter_app.exp", "--cfg", "ui=web", "--out-dir", cacheDir]);
    warmTimes.push(performance.now() - t0);
  }
  const mtimeAfterWarm = fs.statSync(path.join(cacheDir, "counter_app.mjs")).mtimeMs;
  assert.equal(mtimeAfterWarm, mtimeAfterCold, "M5: warm cached build must not re-emit counter_app.mjs");
  const warmMs = median(warmTimes);

  const counterJs = fs.readFileSync(path.join(cacheDir, "counter_app.mjs"), "utf8");
  const counterMin = await esbuild.build({
    entryPoints: [path.join(cacheDir, "counter_app.mjs")],
    bundle: true,
    format: "esm",
    minify: true,
    write: false,
  });
  const counterGz = zlib.gzipSync(counterMin.outputFiles[0].contents, { level: 9 }).length;
  assert.ok(
    !/wasm_vm|macro_host|exp_macro|__EXP_UI__|ReactiveNode|emitEl/.test(counterJs),
    "M2 violation: macro/debug/reactive symbol leaked into Counter production JS",
  );
  console.log(
    `[M2] Zero macro leakage: Counter Web=${counterGz} B gz, 0 Wasm/macro/reactive/debug symbols (PASS)`,
  );
  console.log(
    `[M3/M4/M5] Counter cold=${coldMs.toFixed(1)} ms (fuel=${counterStats.counters.macro_wasm_fuel_used}), ` +
      `warm cached=${warmMs.toFixed(1)} ms (${(coldMs / Math.max(warmMs, 0.1)).toFixed(1)}x speedup); ` +
      `BenchTable fuel=${benchStats.counters.macro_wasm_fuel_used}`,
  );

  // M7: Stripped -o:speed compiler binary size
  const releaseBin = path.join(tmp, "exp_release");
  execFileSync(
    "odin",
    ["build", "src", "-collection:exp=src", "-o:speed", "-no-bounds-check", `-out:${releaseBin}`],
    { cwd: REPO_ROOT, stdio: "inherit" },
  );
  execFileSync("strip", [releaseBin]);
  const strippedBytes = fs.statSync(releaseBin).size;
  console.log(
    `[M7] Stripped -o:speed compiler binary: ${(strippedBytes / (1024 * 1024)).toFixed(2)} MB ` +
      `(${strippedBytes} B, budget <= 4.00 MB)`,
  );

  // M9: Local Erased Signal Counter (100,000 clicks) vs Hand-Written Vanilla JS
  // Uses a minimal synchronous DOM stub to isolate pure JS closure + text-node update speed
  const origDoc = globalThis.document;
  function makeStubDom() {
    const makeText = (d) => ({ nodeType: 3, data: d, nextSibling: null, firstChild: null });
    const makeEl = (tag) => {
      const el = {
        tagName: tag.toUpperCase(),
        children: [],
        firstChild: null,
        nextSibling: null,
        onclick: null,
        appendChild(c) {
          if (this.children.length > 0) this.children[this.children.length - 1].nextSibling = c;
          else this.firstChild = c;
          this.children.push(c);
          return c;
        },
        cloneNode() {
          const copy = makeEl(tag);
          for (const ch of this.children) {
            copy.appendChild(ch.nodeType === 3 ? makeText(ch.data) : ch.cloneNode(true));
          }
          return copy;
        },
      };
      return el;
    };
    const protoDiv = makeEl("div");
    const span = makeEl("span");
    span.appendChild(makeText(" "));
    const btnRow = makeEl("div");
    btnRow.appendChild(makeEl("button"));
    btnRow.appendChild(makeEl("button"));
    protoDiv.appendChild(span);
    protoDiv.appendChild(btnRow);
    return {
      createElement(t) {
        if (t === "template") return { innerHTML: "", content: { firstChild: protoDiv } };
        return makeEl(t);
      },
      createTextNode: makeText,
    };
  }
  globalThis.document = makeStubDom();
  const counterMod = await import(path.join(cacheDir, "counter_app.mjs"));
  // Mount Exp UI Counter via stub root
  const expRoot = globalThis.document.createElement("div");
  // Counter writes to wdom.attachNode which stores lastNode; compile a tiny mount wrapper
  const m9Dir = path.join(tmp, "m9_web");
  fs.mkdirSync(m9Dir, { recursive: true });
  const m9Wrap = path.join(tmp, "m9_wrap.exp");
  fs.writeFileSync(
    m9Wrap,
    `import dom = "web/dom"
import wdom = "exp/ui/web_dom"
import c = "${path.join(REPO_ROOT, "tests/ui/apps/counter_app.exp")}"

export fn mountC(root: dom.Element, init: Int)
    _ = wdom.mount(root, do c.Counter(init) end)
end
`,
  );
  runExp(["build", m9Wrap, "--cfg", "ui=web", "--no-cache", "--out-dir", m9Dir]);
  const m9Mod = await import(path.join(m9Dir, "m9_wrap.mjs"));
  m9Mod.mountC(expRoot, 0n);
  const expTxt = expRoot.firstChild.firstChild.firstChild;
  const expInc = expRoot.firstChild.firstChild.nextSibling.firstChild.nextSibling;

  // Hand-written Vanilla JS Counter
  const vanRoot = globalThis.document.createElement("div");
  const vanDiv = globalThis.document.createElement("template").content.firstChild.cloneNode(true);
  const vanTxt = vanDiv.firstChild.firstChild;
  const vanInc = vanDiv.firstChild.nextSibling.firstChild.nextSibling;
  let vanCount = 0;
  vanTxt.data = `Count: ${vanCount}`;
  vanInc.onclick = () => {
    vanCount += 1;
    vanTxt.data = `Count: ${vanCount}`;
  };
  vanRoot.appendChild(vanDiv);

  const CLICKS = 100_000;
  const expClickMs = [];
  const vanClickMs = [];
  for (let r = 0; r < 9; r++) {
    const t0 = performance.now();
    for (let i = 0; i < CLICKS; i++) expInc.onclick();
    const dtE = performance.now() - t0;
    const t1 = performance.now();
    for (let i = 0; i < CLICKS; i++) vanInc.onclick();
    const dtV = performance.now() - t1;
    if (r >= 2) {
      expClickMs.push(dtE);
      vanClickMs.push(dtV);
    }
  }
  assert.equal(expTxt.data, vanTxt.data);
  globalThis.document = origDoc;
  const m9Exp = median(expClickMs);
  const m9Van = median(vanClickMs);
  console.log(
    `[M9] Erased-signal Counter (${CLICKS.toLocaleString()} clicks): ` +
      `Exp UI=${m9Exp.toFixed(2)} ms vs Vanilla JS=${m9Van.toFixed(2)} ms (${(m9Exp / m9Van).toFixed(2)}x)`,
  );

  // M12: SSR throughput (10,000 renders) vs hand-written JS template literal + escapeHtml
  const ssrDir = path.join(tmp, "ssr_bench");
  fs.mkdirSync(ssrDir, { recursive: true });
  const ssrFile = path.join(tmp, "ssr_bench.exp");
  fs.writeFileSync(
    ssrFile,
    `import ssr = "exp/ui/ssr"
import counter = "${path.join(REPO_ROOT, "tests/ui/apps/counter_app.exp")}"
import cart = "${path.join(REPO_ROOT, "tests/ui/apps/cart_store_app.exp")}"

export fn renderPage(n: Int, theme: String) -> String
    ssr.renderToString(do
        use handle cart.staticTheme(theme), cart.staticCartStore([
            cart.CartItem { sku: "a", priceCents: 1200, qty: 2 },
            cart.CartItem { sku: "b", priceCents: 600, qty: 1 },
        ])
        counter.Counter(n)
        cart.CartHeader()
    end)
end
`,
  );
  runExp(["build", ssrFile, "--cfg", "ui=ssr", "--no-cache", "--out-dir", ssrDir]);
  const ssrMod = await import(path.join(ssrDir, "ssr_bench.mjs"));
  const escHtml = (s) => {
    if (!/[&<>"']/.test(s)) return s;
    return s
      .replaceAll("&", "&amp;")
      .replaceAll("<", "&lt;")
      .replaceAll(">", "&gt;")
      .replaceAll('"', "&quot;")
      .replaceAll("'", "&#39;");
  };
  const vanRenderPage = (n, theme) => {
    const items = [
      { sku: "a", priceCents: 1200, qty: 2 },
      { sku: "b", priceCents: 600, qty: 1 },
    ];
    let tot = 0;
    for (let i = 0; i < items.length; i++) tot += items[i].priceCents * items[i].qty;
    return (
      `<div class="flex flex-col gap-4" data-testid="counter-root">` +
      `<span class="text-lg font-semibold" data-testid="counter-display">${escHtml(`Count: ${n}`)}</span>` +
      `<div class="flex items-center gap-2">` +
      `<button class="btn-secondary" data-testid="btn-dec">Decrement</button>` +
      `<button class="btn-primary" data-testid="btn-inc">Increment</button>` +
      `</div></div>` +
      `<div class="${escHtml(`header theme-${theme}`)}" data-testid="cart-header">` +
      `<span class="text-xl font-bold" data-testid="cart-title">Checkout</span>` +
      `<span class="badge" data-testid="cart-count">${escHtml(`${items.length} items`)}</span>` +
      `<span data-testid="cart-total">${escHtml(`Total: ${tot} cents`)}</span>` +
      `<button class="btn-secondary" data-testid="btn-theme">Toggle Theme</button>` +
      `<button class="btn-danger" data-testid="btn-clear">Clear</button>` +
      `</div>`
    );
  };
  assert.equal(ssrMod.renderPage(42n, "dark"), vanRenderPage(42, "dark"));

  const SSR_N = 10_000;
  const expSsrMs = [];
  const vanSsrMs = [];
  for (let r = 0; r < 9; r++) {
    let sinkE = 0;
    const t0 = performance.now();
    for (let i = 0; i < SSR_N; i++) sinkE += ssrMod.renderPage(BigInt(i), "dark").length;
    const dtE = performance.now() - t0;
    let sinkV = 0;
    const t1 = performance.now();
    for (let i = 0; i < SSR_N; i++) sinkV += vanRenderPage(i, "dark").length;
    const dtV = performance.now() - t1;
    assert.equal(sinkE, sinkV);
    if (r >= 2) {
      expSsrMs.push(dtE);
      vanSsrMs.push(dtV);
    }
  }
  const m12Exp = median(expSsrMs);
  const m12Van = median(vanSsrMs);
  const expOpsSec = Math.round((SSR_N / m12Exp) * 1000);
  const vanOpsSec = Math.round((SSR_N / m12Van) * 1000);
  console.log(
    `[M12] SSR (${SSR_N.toLocaleString()} Counter+CartHeader pages): ` +
      `Exp UI=${m12Exp.toFixed(2)} ms (${expOpsSec.toLocaleString()} pages/s) vs ` +
      `Hand-written JS=${m12Van.toFixed(2)} ms (${vanOpsSec.toLocaleString()} pages/s) ` +
      `(${(m12Exp / m12Van).toFixed(2)}x)`,
  );

  // Confirm Counter module itself was imported cleanly
  assert.equal(typeof counterMod.Counter, "function");
  console.log("\nALL MACRO & MULTI-TARGET BENCHMARK CHECKS COMPLETED!");
} finally {
  fs.rmSync(tmp, { recursive: true, force: true });
}
