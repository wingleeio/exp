#!/usr/bin/env node
// Real 3-Browser Playwright Conformance Suite for Exp Web Platform Integration
// Compiles all 5 real-world Exp apps via ./build/exp build and runs them in real
// Chromium, Firefox, and WebKit against a live HTTP server with strict independent oracles.

import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import http from "node:http";
import os from "node:os";
import path from "node:path";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, "../..");
const APPS_DIR = path.join(__dirname, "apps");
const EXP_BIN = path.join(REPO_ROOT, "build", "exp");
const require = createRequire(import.meta.url);
const playwright = require(path.join(REPO_ROOT, "web", "toolchain", "node_modules", "playwright"));

const APPS = [
  "01_keyed_table",
  "02_telemetry_dashboard",
  "03_code_editor",
  "04_accessible_aria",
  "05_full_platform",
];

// 1. Compile all 5 Exp browser apps into a temp dist folder
const buildDir = fs.mkdtempSync(path.join(os.tmpdir(), "exp-browser-tests-"));
console.log(`Compiling ${APPS.length} Exp browser apps into ${buildDir}...`);
const compiledStats = {};
for (const app of APPS) {
  const src = path.join(APPS_DIR, `${app}.exp`);
  execFileSync(EXP_BIN, ["build", src, "--no-cache", "--out-dir", buildDir], {
    stdio: "inherit",
  });
  const mjsPath = path.join(buildDir, `${app}.mjs`);
  assert.ok(fs.existsSync(mjsPath), `missing compiled ${mjsPath}`);
  compiledStats[app] = fs.statSync(mjsPath).size;
}
console.log("Compiled sizes (unminified bytes):", compiledStats);

// 2. Start real local HTTP server serving HTML harness, compiled .mjs modules,
//    streaming chunked /api/stream, and slow /api/slow for AbortSignal cancellation.
let slowAbortedCount = 0;

const server = http.createServer((req, res) => {
  const url = new URL(req.url, "http://127.0.0.1");
  if (url.pathname === "/api/stream") {
    res.writeHead(200, {
      "Content-Type": "text/plain; charset=utf-8",
      "Cache-Control": "no-store",
    });
    res.write("chunk1");
    setTimeout(() => {
      res.write("chunk2");
      setTimeout(() => {
        res.end("chunk3");
      }, 15);
    }, 15);
    return;
  }
  if (url.pathname === "/api/slow") {
    res.writeHead(200, { "Content-Type": "text/plain; charset=utf-8" });
    let settled = false;
    const timer = setTimeout(() => {
      settled = true;
      if (!res.writableEnded) res.end("too-late");
    }, 5000);
    const onDisconnect = () => {
      clearTimeout(timer);
      if (!settled && !res.writableEnded) {
        settled = true;
        slowAbortedCount += 1;
      }
    };
    req.on("close", onDisconnect);
    res.on("close", onDisconnect);
    return;
  }
  if (url.pathname === "/api/slow-aborts") {
    res.writeHead(200, { "Content-Type": "application/json; charset=utf-8" });
    res.end(JSON.stringify({ aborted: slowAbortedCount }));
    return;
  }
  if (url.pathname.startsWith("/dist/") && url.pathname.endsWith(".mjs")) {
    const file = path.join(buildDir, path.basename(url.pathname));
    if (fs.existsSync(file)) {
      res.writeHead(200, { "Content-Type": "application/javascript; charset=utf-8" });
      res.end(fs.readFileSync(file));
      return;
    }
  }
  const appParam = url.searchParams.get("app");
  if (url.pathname === "/" && appParam && APPS.includes(appParam)) {
    res.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
    res.end(`<!doctype html>
<html lang="en">
<head><meta charset="utf-8"><title>${appParam}</title></head>
<body>
  <div id="root"></div>
  <script type="module">
    import { mountApp } from "/dist/${appParam}.mjs";
    window.__expReady = Promise.resolve(mountApp(document.getElementById("root")));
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

async function verifyApp01(page) {
  await page.goto(`${baseUrl}/?app=01_keyed_table`);
  await page.evaluate(() => window.__expReady);

  // Create 1,000 keyed rows
  await page.click("#run-1k");
  assert.equal(await page.locator("#tbody tr").count(), 1000);
  assert.equal(await page.locator("#status").textContent(), "rows=1000:selected=-1");

  // Tag existing DOM nodes for rows 1, 998, and 10 to prove ZERO DOM node recreation on swap/update/select!
  await page.evaluate(() => {
    const trs = document.querySelectorAll("#tbody tr");
    window.__row1 = trs[1];
    window.__row998 = trs[998];
    window.__row10 = trs[10];
  });

  // Update every 10th row
  await page.click("#update-10th");
  const txt0 = await page.locator("#tbody tr").nth(0).locator(".lbl").textContent();
  const txt1 = await page.locator("#tbody tr").nth(1).locator(".lbl").textContent();
  const txt10 = await page.locator("#tbody tr").nth(10).locator(".lbl").textContent();
  assert.equal(txt0, "Item 1 !!!");
  assert.equal(txt1, "Item 2");
  assert.equal(txt10, "Item 11 !!!");

  // Swap rows 1 and 998 and verify EXACT DOM node identity preserved!
  await page.click("#swap-rows");
  const swapCheck = await page.evaluate(() => {
    const trs = document.querySelectorAll("#tbody tr");
    return {
      at1IsOld998: trs[1] === window.__row998,
      at998IsOld1: trs[998] === window.__row1,
      at10Unchanged: trs[10] === window.__row10,
      idAt1: trs[1].getAttribute("data-id"),
      idAt998: trs[998].getAttribute("data-id"),
    };
  });
  assert.deepEqual(swapCheck, {
    at1IsOld998: true,
    at998IsOld1: true,
    at10Unchanged: true,
    idAt1: "999",
    idAt998: "2",
  });

  // Select row 1 (data-id=999)
  await page.locator("#tbody tr").nth(1).locator(".lbl").click();
  assert.equal(await page.locator("#tbody tr").nth(1).getAttribute("class"), "danger");
  assert.equal(await page.locator("#status").textContent(), "rows=1000:selected=999");

  // Delete row 0
  await page.locator("#tbody tr").nth(0).locator(".del").click();
  assert.equal(await page.locator("#tbody tr").count(), 999);

  // Append 1,000 more rows -> 1,999
  await page.click("#append-1k");
  assert.equal(await page.locator("#tbody tr").count(), 1999);

  // Live filter
  await page.fill("#filter-input", "Item 1500");
  assert.equal(await page.locator("#tbody tr").count(), 1);
  await page.fill("#filter-input", "");
  assert.equal(await page.locator("#tbody tr").count(), 1999);

  // Clear all
  await page.click("#clear-rows");
  assert.equal(await page.locator("#tbody tr").count(), 0);
}

async function verifyApp02(page) {
  await page.goto(`${baseUrl}/?app=02_telemetry_dashboard`);
  await page.evaluate(() => window.__expReady);

  // Wait for 5 rAF frames + Web Worker response + PerformanceObserver marks
  await page.waitForFunction(() => {
    const txt = document.getElementById("telemetry-metrics")?.textContent || "";
    const m = txt.match(/frames=(\d+):worker=(\d+):marks=(\d+)/);
    return m && Number(m[1]) >= 5 && Number(m[2]) === 5050 && Number(m[3]) >= 5;
  }, { timeout: 10000 });

  // Verify Canvas 2D actually rendered non-transparent pixels AND SVG path has valid coordinates
  const renderCheck = await page.evaluate(() => {
    const c = document.getElementById("telemetry-canvas");
    const ctx = c.getContext("2d");
    const data = ctx.getImageData(0, 0, c.width, c.height).data;
    let nonZeroAlpha = 0;
    for (let i = 3; i < data.length; i += 4) {
      if (data[i] > 0) nonZeroAlpha++;
    }
    const dAttr = document.getElementById("spark-path").getAttribute("d") || "";
    return { nonZeroAlpha, dStartsM: dAttr.startsWith("M0,"), segCount: dAttr.split(" ").length };
  });
  assert.ok(renderCheck.nonZeroAlpha > 50, `canvas pixels drawn: ${renderCheck.nonZeroAlpha}`);
  assert.equal(renderCheck.dStartsM, true);
  assert.equal(renderCheck.segCount, 24);
}

async function verifyApp03(page) {
  await page.goto(`${baseUrl}/?app=03_code_editor`);
  await page.evaluate(() => window.__expReady);

  const initialStats = await page.locator("#editor-stats").textContent();
  assert.ok(initialStats.includes("lines=3"), `initialStats=${initialStats}`);

  // Range + Selection API selects first 9 chars ("fn main()")
  await page.click("#btn-select-first");
  const selStats = await page.locator("#editor-stats").textContent();
  assert.ok(selStats.includes("sel=fn main()"), `selStats=${selStats}`);

  // Focus editor and press Tab to indent, then Undo and Redo
  await page.focus("#editor");
  await page.keyboard.press("Tab");
  const afterTab = await page.locator("#editor").textContent();
  assert.ok(afterTab.startsWith("    fn main()"), `afterTab=${afterTab}`);

  await page.click("#btn-undo");
  const afterUndo = await page.locator("#editor").textContent();
  assert.ok(afterUndo.startsWith("fn main()"), `afterUndo=${afterUndo}`);

  await page.click("#btn-redo");
  const afterRedo = await page.locator("#editor").textContent();
  assert.ok(afterRedo.startsWith("    fn main()"), `afterRedo=${afterRedo}`);
}

async function verifyApp04(page) {
  await page.goto(`${baseUrl}/?app=04_accessible_aria`);
  await page.evaluate(() => window.__expReady);

  // 1. ARIA Dialog + Focus Trap + Esc + Return Focus
  await page.click("#open-dialog");
  assert.equal(await page.locator("#aria-dialog").getAttribute("role"), "dialog");
  assert.equal(await page.locator("#aria-dialog").getAttribute("aria-modal"), "true");
  await page.focus("#dlg-last");
  await page.keyboard.press("Tab");
  assert.equal(await page.evaluate(() => document.activeElement?.id), "dlg-first");
  await page.keyboard.press("Shift+Tab");
  assert.equal(await page.evaluate(() => document.activeElement?.id), "dlg-last");
  await page.keyboard.press("Escape");
  assert.equal(await page.locator("#aria-dialog").count(), 0);
  assert.equal(await page.evaluate(() => document.activeElement?.id), "open-dialog");

  // 2. Roving Tabindex Tabs
  await page.focus("#tab-0");
  await page.keyboard.press("ArrowRight");
  assert.equal(await page.locator("#active-tabpanel").textContent(), "panel:Metrics");
  assert.equal(await page.locator("#tab-1").getAttribute("aria-selected"), "true");
  assert.equal(await page.locator("#tab-1").getAttribute("tabindex"), "0");
  assert.equal(await page.locator("#tab-0").getAttribute("tabindex"), "-1");
  await page.keyboard.press("End");
  assert.equal(await page.locator("#active-tabpanel").textContent(), "panel:Logs");

  // 3. ARIA Combobox keyboard filter + ArrowDown + Enter + aria-activedescendant
  await page.fill("#combo-input", "ap");
  assert.equal(await page.locator("#combo-input").getAttribute("aria-expanded"), "true");
  assert.equal(await page.locator("#combo-list li").count(), 2);
  await page.keyboard.press("ArrowDown");
  assert.equal(await page.locator("#combo-input").getAttribute("aria-activedescendant"), "opt-apricot");
  await page.keyboard.press("Enter");
  assert.equal(await page.locator("#combo-result").textContent(), "chosen:Apricot");
  assert.equal(await page.locator("#combo-input").getAttribute("aria-expanded"), "false");

  // 4. Drag & Drop list reordering (move Alpha to Gamma's slot)
  await page.evaluate(() => {
    const items = document.querySelectorAll("#dnd-list li");
    const dt = new DataTransfer();
    items[0].dispatchEvent(new DragEvent("dragstart", { bubbles: true, dataTransfer: dt }));
    items[2].dispatchEvent(new DragEvent("dragover", { bubbles: true, cancelable: true, dataTransfer: dt }));
    items[2].dispatchEvent(new DragEvent("drop", { bubbles: true, cancelable: true, dataTransfer: dt }));
  });
  assert.equal(await page.locator("#dnd-status").textContent(), "Beta,Gamma,Alpha");
}

async function verifyApp05(page) {
  const abortsBefore = slowAbortedCount;
  await page.goto(`${baseUrl}/?app=05_full_platform`);
  await page.evaluate(() => window.__expReady);

  await page.waitForSelector("#platform-report", { timeout: 10000 });
  // Wait for IndexedDB + observers to settle
  await page.waitForFunction(() => {
    const txt = document.getElementById("platform-report")?.textContent || "";
    return txt.includes("idb=idb-ok-99");
  }, { timeout: 10000 });

  // Click hydrated SSR button twice and verify reactive update + preserved DOM identity
  await page.click("#hyd-btn");
  await page.click("#hyd-btn");

  const report = await page.locator("#platform-report").textContent();
  const kv = Object.fromEntries(report.split("|").map((p) => p.split("=")));
  assert.equal(kv.shadow, "rgb(12, 34, 56)", `shadow CSSStyleSheet failed: ${report}`);
  assert.ok(Number(kv.mut) >= 2, `MutationObserver failed: ${report}`);
  assert.ok(Number(kv.resize) >= 1, `ResizeObserver failed: ${report}`);
  assert.ok(Number(kv.intersect) >= 1, `IntersectionObserver failed: ${report}`);
  assert.equal(kv.ls, "exp_val_42", `localStorage failed: ${report}`);
  assert.equal(kv.idb, "idb-ok-99", `IndexedDB failed: ${report}`);
  assert.equal(kv.hydSame, "true", `hydration DOM identity failed: ${report}`);
  assert.equal(kv.hydCnt, "2", `hydration click binding failed: ${report}`);
  assert.equal(await page.locator("#hyd-btn").textContent(), "Count: 2");
  const emptyHydCheck = await page.evaluate(() => {
    const el = document.getElementById("hyd-empty");
    return {
      text: el?.textContent || "",
      childCount: el?.childNodes.length || 0,
      closingComment: el?.childNodes[2]?.nodeType === Node.COMMENT_NODE ? el.childNodes[2].data : null,
    };
  });
  assert.deepEqual(emptyHydCheck, {
    text: "ok-2",
    childCount: 3,
    closingComment: "/exp:h:12",
  }, `empty SSR text slot hydration failed: ${JSON.stringify(emptyHydCheck)}`);
  assert.equal(kv.stream.replace(/\+/g, ""), "chunk1chunk2chunk3", `streaming fetch failed: ${report}`);
  assert.equal(kv.timedOut, "true", `Async.timeout(40) did not return None: ${report}`);
  assert.equal(kv.aborted, "true", `AbortSignal cancellation failed: ${report}`);
  const deadline = Date.now() + 1000;
  while (slowAbortedCount <= abortsBefore && Date.now() < deadline) {
    await new Promise((r) => setTimeout(r, 10));
  }
  assert.ok(
    slowAbortedCount > abortsBefore,
    `server did not observe client abort disconnect on /api/slow (before=${abortsBefore}, after=${slowAbortedCount})`,
  );
  assert.equal(kv.wasm, "42", `WebAssembly.instantiate failed: ${report}`);
}

const VERIFIERS = [
  ["01_keyed_table", verifyApp01],
  ["02_telemetry_dashboard", verifyApp02],
  ["03_code_editor", verifyApp03],
  ["04_accessible_aria", verifyApp04],
  ["05_full_platform", verifyApp05],
];

const BROWSERS = [
  ["chromium", playwright.chromium],
  ["firefox", playwright.firefox],
  ["webkit", playwright.webkit],
];

let passed = 0;
let failed = 0;

try {
  for (const [bName, bType] of BROWSERS) {
    console.log(`\n=== Browser: ${bName} ===`);
    const browser = await bType.launch({ headless: true });
    try {
      for (const [appName, verify] of VERIFIERS) {
        const context = await browser.newContext();
        const page = await context.newPage();
        const errors = [];
        page.on("pageerror", (err) => errors.push(`pageerror: ${err.message}`));
        page.on("console", (msg) => {
          if (msg.type() === "error") errors.push(`console.error: ${msg.text()}`);
        });
        const t0 = performance.now();
        try {
          await verify(page);
          assert.equal(errors.length, 0, `Unexpected browser errors: ${errors.join("; ")}`);
          const dt = (performance.now() - t0).toFixed(0);
          console.log(`  [PASS] ${bName} :: ${appName} (${dt} ms)`);
          passed += 1;
        } catch (err) {
          console.error(`  [FAIL] ${bName} :: ${appName}: ${err.message}`);
          if (errors.length) console.error(`         browser errors: ${errors.join("; ")}`);
          failed += 1;
        } finally {
          await context.close();
        }
      }
    } finally {
      await browser.close();
    }
  }
} finally {
  server.close();
  fs.rmSync(buildDir, { recursive: true, force: true });
}

console.log(`\n3-Browser Conformance Summary: ${passed}/${passed + failed} passed, ${failed} failed.`);
if (failed > 0) process.exit(1);
