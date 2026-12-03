#!/usr/bin/env node
// Comprehensive End-to-End EXP UI Verification Suite:
//   1. Single-source Counter across 5 targets: Web DOM, Web + AI Debug, SSR, Native C99 Aether, Headless T0/Node
//   2. Signals in Services (#ui.store CartStore + ThemeService + CartHeader) across Web DOM, Web Debug, Request-Isolated SSR
//   3. Phase 2B Accessibility & Unkeyed Loop Diagnostics + `exp fix --write`
//   4. Keyed 1k Table (`exp_ui_bench.exp`) with Chromium MutationObserver O(1) selector & row-identity oracles
//   5. Direct Emitted-Code Zero-Abstraction-Tax Audit (MACRO_PERFORMANCE.md §3)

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

const require = createRequire(import.meta.url);
const esbuild = require(path.join(TOOLCHAIN, "esbuild"));
const playwright = require(path.join(TOOLCHAIN, "playwright"));

const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "exp-ui-e2e-"));

function runExp(args, opts = {}) {
  return execFileSync(EXP_BIN, args, { cwd: REPO_ROOT, encoding: "utf8", ...opts });
}

async function bundleJs(entryMjs) {
  const res = await esbuild.build({
    entryPoints: [entryMjs],
    bundle: true,
    format: "esm",
    minify: true,
    write: false,
  });
  return res.outputFiles[0].contents;
}

try {
  console.log("[1/5] Testing Phase 2B accessibility & unkeyed-loop diagnostics + exp fix...");
  let a11yOut = "";
  try {
    runExp(["check", path.join(APPS_DIR, "a11y_bad.exp")], { stdio: "pipe" });
    assert.fail("Expected a11y_bad.exp to fail validation");
  } catch (err) {
    a11yOut = (err.stdout || "") + (err.stderr || "");
  }
  assert(a11yOut.includes("E0078") && a11yOut.includes("alt"), "Missing image alt E0078: " + a11yOut);
  assert(a11yOut.includes("ariaLabel"), "Missing icon-button ariaLabel E0078: " + a11yOut);
  assert(a11yOut.includes("W0011") && a11yOut.includes("key:"), "Missing unkeyed loop W0011: " + a11yOut);

  const fixCopy = path.join(tmpDir, "a11y_fix.exp");
  fs.copyFileSync(path.join(APPS_DIR, "a11y_bad.exp"), fixCopy);
  runExp(["fix", "--write", fixCopy]);
  const fixedSrc = fs.readFileSync(fixCopy, "utf8");
  assert(fixedSrc.includes('alt: ""'), "exp fix did not insert alt fix");
  assert(fixedSrc.includes('ariaLabel: "action"'), "exp fix did not insert ariaLabel fix");
  console.log("  PASS Phase 2B a11y diagnostics + exp fix");

  console.log("[2/5] Testing Native C99 Aether compilation & native ELF execution...");
  const aetherDriver = path.join(tmpDir, "counter_aether_main.exp");
  fs.writeFileSync(
    aetherDriver,
    `import ae = "exp/ui/aether"
import app = "${path.join(APPS_DIR, "counter_app.exp")}"

fn main()
    sc = ae.mountAether(do app.Counter(10) end)
    assertEq(ae.firstText(sc), "Count: 10")
    assert(ae.nodeCount(sc) == 5)
    assert(ae.pressByLabel(sc, "Increment"))
    assert(ae.pressByLabel(sc, "Increment"))
    assertEq(ae.firstText(sc), "Count: 12")
    assert(ae.pressByLabel(sc, "Decrement"))
    assertEq(ae.firstText(sc), "Count: 11")
    summary = ae.dumpScene(sc)
    assert(summary.contains("dir=col,gap=16"))
    assert(summary.contains("fs=18"))
    print("aether-c99-ok")
end
`,
  );
  const aetherOutDir = path.join(tmpDir, "aether_out");
  fs.mkdirSync(aetherOutDir, { recursive: true });
  runExp(["build", aetherDriver, "--target=c", "--cfg", "ui=aether", "--no-cache", "--out-dir", aetherOutDir]);
  const aetherC = path.join(aetherOutDir, "counter_aether_main.c");
  const aetherCSrc = fs.readFileSync(aetherC, "utf8");
  assert(!/<div|<span|<button|class=|createTemplate|document\.createElement/.test(aetherCSrc),
    "Aether C99 must contain 0 HTML/CSS/DOM strings");
  const aetherBin = path.join(aetherOutDir, "counter_aether_bin");
  execFileSync("cc", ["-std=c99", "-O2", aetherC, "-o", aetherBin, "-lm"]);
  const aetherRun = execFileSync(aetherBin, { encoding: "utf8" }).trim();
  assert.equal(aetherRun, "aether-c99-ok");
  console.log("  PASS Aether native C99 compiled & executed (0 HTML/CSS/DOM/JS)");

  console.log("[3/5] Testing Headless AI TestHost on T0 (exp eval) and Node + Request-Isolated SSR...");
  const headlessDriver = path.join(tmpDir, "counter_headless_main.exp");
  fs.writeFileSync(
    headlessDriver,
    `import dbg = "exp/ui/debug"
import app = "${path.join(APPS_DIR, "counter_app.exp")}"

fn main()
    host = dbg.mountHeadless(do app.Counter(5) end)
    assertEq(host.byTestId("counter-display").text(), "Count: 5")
    assertEq(host.byRole("button").count(), 2)
    assert(host.byTestId("btn-inc").inside(host.byTestId("counter-root")).exists())
    assert(host.byRole("button").and(host.byText("Increment")).exists())
    seq0 = host.log().len()
    assert(host.click(host.byTestId("btn-inc")))
    assert(host.click(host.byTestId("btn-inc")))
    assertEq(host.byTestId("counter-display").text(), "Count: 7")
    assert(host.click(host.byRole("button").and(host.byText("Decrement"))))
    assertEq(host.byTestId("counter-display").text(), "Count: 6")
    delta = host.since(seq0)
    assert(delta.len() >= 6)
    assert(host.tree().contains("button[role=button][testId=btn-inc]"))
    assert(host.snapshotJson().contains("\\"Count: 6\\""))
    print("headless-ok")
end
`,
  );
  const t0Out = runExp(["eval", headlessDriver, "--cfg", "ui=headless"]).trim();
  assert.equal(t0Out, "headless-ok");

  const ssrDriver = path.join(tmpDir, "ssr_main.exp");
  fs.writeFileSync(
    ssrDriver,
    `import ssr = "exp/ui/ssr"
import counter = "${path.join(APPS_DIR, "counter_app.exp")}"
import cart = "${path.join(APPS_DIR, "cart_store_app.exp")}"

export fn renderCounter(n: Int) -> String
    ssr.renderToString(do counter.Counter(n) end)
end

export fn renderCartReq(theme: String, count: Int, price: Int) -> String
    items: List<cart.CartItem> = []
    for i in 0..count do
        items = items.push(cart.CartItem { sku: "sku-{i}", priceCents: price, qty: 1 })
    end
    use handle cart.staticTheme(theme), cart.staticCartStore(items)
    ssr.renderToString(do cart.CartHeader() end)
end
`,
  );
  const ssrOutDir = path.join(tmpDir, "ssr_out");
  fs.mkdirSync(ssrOutDir, { recursive: true });
  runExp(["build", ssrDriver, "--cfg", "ui=ssr", "--no-cache", "--out-dir", ssrOutDir]);
  const ssrMjs = path.join(ssrOutDir, "ssr_main.mjs");
  const ssrCode = fs.readFileSync(ssrMjs, "utf8");
  assert(!/document|createTemplate|addEventListener/.test(ssrCode),
    "SSR output must contain 0 DOM/template/event code");
  const ssrMod = await import(ssrMjs);
  const cHtml = ssrMod.renderCounter(42n);
  assert(cHtml.includes("Count: 42") && cHtml.includes("Decrement") && cHtml.includes("Increment"), cHtml);
  const req1 = ssrMod.renderCartReq("dark", 2n, 1500n);
  const req2 = ssrMod.renderCartReq("light", 1n, 900n);
  assert(req1.includes("theme-dark") && req1.includes("2 items") && req1.includes("Total: 3000 cents"), req1);
  assert(req2.includes("theme-light") && req2.includes("1 items") && req2.includes("Total: 900 cents"), req2);
  console.log("  PASS Headless AI TestHost (T0) & Request-Isolated SSR (Node)");

  console.log("[4/5] Building & auditing Web DOM + Web Debug + BenchTable bundles...");
  const webHarness = path.join(tmpDir, "web_harness.exp");
  fs.writeFileSync(
    webHarness,
    `import dom = "web/dom"
import wdom = "exp/ui/web_dom"
import counter = "${path.join(APPS_DIR, "counter_app.exp")}"

export fn mountCounter(root: dom.Element, init: Int)
    _ = wdom.mount(root, do counter.Counter(init) end)
end
`,
  );
  const cartHarness = path.join(tmpDir, "cart_harness.exp");
  fs.writeFileSync(
    cartHarness,
    `import dom = "web/dom"
import ui = "exp/ui"
import wdom = "exp/ui/web_dom"
import cart = "${path.join(APPS_DIR, "cart_store_app.exp")}"

export fn mountCart(root: dom.Element)
    initItems = [
        cart.CartItem { sku: "a", priceCents: 1200, qty: 2 },
        cart.CartItem { sku: "b", priceCents: 600, qty: 1 },
    ]
    _ = ui.createRoot(do |_disp: () -> Unit|
        use handle cart.liveTheme("light"), cart.liveCartStore(initItems)
        _ = wdom.mount(root, do cart.CartHeader() end)
    end)
end
`,
  );

  const dirs = {
    counterWeb: path.join(tmpDir, "b_counter_web"),
    counterDbg: path.join(tmpDir, "b_counter_dbg"),
    cartWeb: path.join(tmpDir, "b_cart_web"),
    cartDbg: path.join(tmpDir, "b_cart_dbg"),
    benchWeb: path.join(tmpDir, "b_bench_web"),
  };
  for (const d of Object.values(dirs)) fs.mkdirSync(d, { recursive: true });

  runExp(["build", webHarness, "--cfg", "ui=web", "--no-cache", "--out-dir", dirs.counterWeb]);
  runExp(["build", webHarness, "--cfg", "ui=web", "--cfg", "ui_debug=true", "--no-cache", "--out-dir", dirs.counterDbg]);
  runExp(["build", cartHarness, "--cfg", "ui=web", "--no-cache", "--out-dir", dirs.cartWeb]);
  runExp(["build", cartHarness, "--cfg", "ui=web", "--cfg", "ui_debug=true", "--no-cache", "--out-dir", dirs.cartDbg]);
  runExp(["build", path.join(REPO_ROOT, "benchmarks/web/apps/exp_ui_bench.exp"), "--cfg", "ui=web", "--no-cache", "--out-dir", dirs.benchWeb]);

  const bundles = {
    counterWeb: await bundleJs(path.join(dirs.counterWeb, "web_harness.mjs")),
    counterDbg: await bundleJs(path.join(dirs.counterDbg, "web_harness.mjs")),
    cartWeb: await bundleJs(path.join(dirs.cartWeb, "cart_harness.mjs")),
    cartDbg: await bundleJs(path.join(dirs.cartDbg, "cart_harness.mjs")),
    benchWeb: await bundleJs(path.join(dirs.benchWeb, "exp_ui_bench.mjs")),
  };

  // Direct Emitted-Code Structural Audit (MACRO_PERFORMANCE.md §3 & M11)
  const cwStr = bundles.counterWeb.toString("utf8");
  const cwGz = zlib.gzipSync(bundles.counterWeb, { level: 9 }).length;
  assert(!/ReactiveNode|createRenderEffect|__EXP_UI__|data-exp-path|emitEl/.test(cwStr),
    "Counter production Web bundle must have 0 reactive & 0 debug bytes");
  assert(cwGz <= 1024, `Counter Web gzipped ${cwGz} B exceeds M11 budget 1024 B`);

  const cartStr = bundles.cartWeb.toString("utf8");
  assert(!/WeakMap|getContext|__EXP_UI__|data-exp-path/.test(cartStr),
    "CartHeader production Web bundle must have 0 context lookups & 0 debug bytes");

  const benchGz = zlib.gzipSync(bundles.benchWeb, { level: 9 }).length;
  assert(benchGz <= 6656, `BenchTable gzipped ${benchGz} B exceeds M11 budget 6.5 KB`);
  console.log(`  PASS Emitted-code audit: Counter=${cwGz} B gz (<=1024 B), BenchTable=${benchGz} B gz (<=6656 B), 0 debug/reactive leaks`);

  console.log("[5/5] Running real Chromium Playwright E2E + AI window.__EXP_UI__ + MutationObserver oracles...");
  const server = http.createServer((req, res) => {
    const url = new URL(req.url, "http://127.0.0.1");
    if (url.pathname.startsWith("/b/")) {
      const name = url.pathname.slice(3).replace(/\.mjs$/, "");
      if (bundles[name]) {
        res.writeHead(200, { "Content-Type": "application/javascript; charset=utf-8" });
        res.end(bundles[name]);
        return;
      }
    }
    res.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
    res.end("<!doctype html><html><body><div id='root'></div></body></html>");
  });
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const baseUrl = `http://127.0.0.1:${server.address().port}`;
  const browser = await playwright.chromium.launch({ headless: true });

  try {
    // A. Counter Production Web
    const p1 = await browser.newPage();
    await p1.goto(baseUrl);
    await p1.evaluate(async (u) => {
      const m = await import(u);
      m.mountCounter(document.getElementById("root"), 10n);
    }, `${baseUrl}/b/counterWeb.mjs`);
    assert.equal(await p1.locator("[data-testid=counter-display]").textContent(), "Count: 10");
    assert.equal(await p1.evaluate(() => window.__EXP_UI__ === undefined), true);
    await p1.click("[data-testid=btn-inc]");
    await p1.click("[data-testid=btn-inc]");
    assert.equal(await p1.locator("[data-testid=counter-display]").textContent(), "Count: 12");
    await p1.click("[data-testid=btn-dec]");
    assert.equal(await p1.locator("[data-testid=counter-display]").textContent(), "Count: 11");
    await p1.close();

    // B. Counter Web + AI Debug (`window.__EXP_UI__`)
    const p2 = await browser.newPage();
    await p2.goto(baseUrl);
    await p2.evaluate(async (u) => {
      const m = await import(u);
      m.mountCounter(document.getElementById("root"), 1n);
    }, `${baseUrl}/b/counterDbg.mjs`);
    const dbgRes = await p2.evaluate(() => {
      const api = window.__EXP_UI__;
      const hasPaths = document.querySelectorAll("[data-exp-path]").length >= 4;
      const hasSrc = document.querySelectorAll("[data-exp-src]").length >= 4;
      const t0 = api.tree();
      const btns = api.countRole("button");
      api.clickTestId("btn-inc");
      api.clickTestId("btn-inc");
      const domTxt = document.querySelector("[data-testid=counter-display]").textContent;
      const snap = JSON.parse(api.snapshot());
      const log = api.log();
      return { hasPaths, hasSrc, t0, btns, domTxt, snap, log };
    });
    assert(dbgRes.hasPaths && dbgRes.hasSrc, "Missing data-exp-path / data-exp-src attributes");
    assert.equal(dbgRes.btns, 2);
    assert.equal(dbgRes.domTxt, "Count: 3");
    assert(dbgRes.t0.includes("button[role=button][testId=btn-inc]"), dbgRes.t0);
    assert(dbgRes.log.includes("event:click") && dbgRes.log.includes("dom:text"), dbgRes.log);
    assert(dbgRes.snap.signals.length >= 1 && dbgRes.snap.signals[0].value === "3");
    await p2.close();

    // C. CartHeader Signals-in-Services + AI Debug
    const p3 = await browser.newPage();
    await p3.goto(baseUrl);
    await p3.evaluate(async (u) => {
      const m = await import(u);
      m.mountCart(document.getElementById("root"));
    }, `${baseUrl}/b/cartDbg.mjs`);
    assert.equal(await p3.locator("[data-testid=cart-count]").textContent(), "2 items");
    assert.equal(await p3.locator("[data-testid=cart-total]").textContent(), "Total: 3000 cents");
    assert.equal(await p3.locator("[data-testid=cart-header]").getAttribute("class"), "header theme-light");
    await p3.evaluate(() => window.__EXP_UI__.clickTestId("btn-theme"));
    assert.equal(await p3.locator("[data-testid=cart-header]").getAttribute("class"), "header theme-dark");
    await p3.evaluate(() => window.__EXP_UI__.clickTestId("btn-clear"));
    assert.equal(await p3.locator("[data-testid=cart-count]").textContent(), "0 items");
    assert.equal(await p3.locator("[data-testid=cart-total]").textContent(), "Total: 0 cents");
    await p3.close();

    // D. BenchTable Keyed 1k + MutationObserver O(1) Selector & Row Identity Oracle
    const p4 = await browser.newPage();
    await p4.goto(baseUrl);
    const benchCheck = await p4.evaluate(async (u) => {
      const m = await import(u);
      m.mountBench(document.getElementById("root"));
      const diamond = Number(m.runDiamondBench(10000n));
      document.getElementById("run").click();
      const tbody = document.getElementById("tbody");
      const count1 = tbody.children.length;
      const row1Before = tbody.children[1];
      const row998Before = tbody.children[998];
      document.getElementById("swaprows").click();
      const swapIdentityOk = tbody.children[1] === row998Before && tbody.children[998] === row1Before;

      // Measure EXACT DOM mutations on O(1) selection swap via MutationObserver
      tbody.children[0].querySelector(".lbl").click();
      let mutations = 0;
      const mo = new MutationObserver((list) => { mutations += list.length; });
      mo.observe(tbody, { attributes: true, subtree: true, childList: true, characterData: true });
      tbody.children[5].querySelector(".lbl").click();
      const records = mo.takeRecords();
      mutations += records.length;
      mo.disconnect();
      const selOk = tbody.children[0].className === "" && tbody.children[5].className === "danger";

      // Partial update every 10th
      const lbl0Before = tbody.children[0].querySelector(".lbl").textContent;
      document.getElementById("update").click();
      const updOk = tbody.children[0].querySelector(".lbl").textContent === lbl0Before + " !!!";

      // Remove row via delegated click
      tbody.children[2].querySelector(".remove").click();
      const countAfterRemove = tbody.children.length;

      // Clear
      document.getElementById("clear").click();
      const countAfterClear = tbody.children.length;
      return { diamond, count1, swapIdentityOk, mutations, selOk, updOk, countAfterRemove, countAfterClear };
    }, `${baseUrl}/b/benchWeb.mjs`);
    assert.equal(benchCheck.diamond, 250055003);
    assert.equal(benchCheck.count1, 1000);
    assert.equal(benchCheck.swapIdentityOk, true, "Swap rows must preserve exact DOM <tr> identity!");
    assert.equal(benchCheck.selOk, true, "O(1) selection swap failed");
    assert.equal(benchCheck.mutations, 2, `Expected EXACT 2 DOM mutations on O(1) row selection swap, got ${benchCheck.mutations}`);
    assert.equal(benchCheck.updOk, true);
    assert.equal(benchCheck.countAfterRemove, 999);
    assert.equal(benchCheck.countAfterClear, 0);
    await p4.close();

    console.log("  PASS Chromium Playwright E2E (Counter, AI __EXP_UI__, CartHeader, Keyed 1k BenchTable O(1) 2-mutation selector!)");
  } finally {
    await browser.close();
    server.close();
  }
  console.log("\nALL EXP UI E2E & AI DEBUG/NAVIGATION TESTS PASSED!");
} finally {
  fs.rmSync(tmpDir, { recursive: true, force: true });
}
