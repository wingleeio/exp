#!/usr/bin/env node
/**
 * Compiled Documentation Example Verifier (Section 25)
 *
 * Verifies that:
 *   1. Every single `basicCode` snippet across all 58 primitives in `site/src/data/ui-kit.ts`
 *      adheres to the declarative API invariants (no `use handle`, no `Ui.emitText`,
 *      no `children: do`, no `controlled*`, no `controller: Some(...)`) AND compiles
 *      cleanly with 0 errors through `./build/exp check --cfg ui=web`.
 *   2. Every single `advancedCode` snippet across all 58 primitives compiles cleanly
 *      through `./build/exp check --cfg ui=web`.
 *   3. Showcase EXP code blocks on `site/src/pages/docs/ui-kit.astro` and
 *      `site/src/pages/docs/exp-ui.astro` compile cleanly (with optional stub wrappers
 *      only for omitted top-level mock helpers — never altering snippet UI kit code).
 */

import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawn } from "node:child_process";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, "..");
const EXP_BIN = path.join(REPO_ROOT, "build", "exp");
const UI_KIT_DATA_PATH = path.join(REPO_ROOT, "site", "src", "data", "ui-kit.ts");
const UI_KIT_PAGE_PATH = path.join(REPO_ROOT, "site", "src", "pages", "docs", "ui-kit.astro");
const EXP_UI_PAGE_PATH = path.join(REPO_ROOT, "site", "src", "pages", "docs", "exp-ui.astro");

const CONCURRENCY = Math.min(8, Math.max(2, os.cpus().length));

function checkExpFile(filePath, extraArgs = ["--cfg", "ui=web"]) {
  return new Promise((resolve) => {
    const proc = spawn(EXP_BIN, ["check", filePath, ...extraArgs], {
      cwd: REPO_ROOT,
      stdio: ["ignore", "pipe", "pipe"],
    });
    let stdout = "";
    let stderr = "";
    proc.stdout.on("data", (d) => {
      stdout += d.toString();
    });
    proc.stderr.on("data", (d) => {
      stderr += d.toString();
    });
    proc.on("close", (code) => {
      resolve({ code, stdout: stdout.trim(), stderr: stderr.trim() });
    });
  });
}

async function runPool(items, worker) {
  const results = new Array(items.length);
  let nextIdx = 0;
  async function runner() {
    while (true) {
      const idx = nextIdx++;
      if (idx >= items.length) return;
      results[idx] = await worker(items[idx], idx);
    }
  }
  await Promise.all(Array.from({ length: Math.min(CONCURRENCY, items.length) }, runner));
  return results;
}

function checkForbiddenPatterns(slug, kind, code) {
  const violations = [];
  if (/\bUi\.emitText\b/.test(code)) {
    violations.push("contains forbidden legacy `Ui.emitText`");
  }
  if (/\bchildren\s*:\s*do\b/.test(code)) {
    violations.push("contains forbidden legacy `children: do`");
  }
  if (/\bcontrolled(?:Value|Open|State|Checked|Selected)\b/.test(code)) {
    violations.push("contains forbidden legacy `controlled*` prop");
  }
  if (kind === "basic") {
    if (/\buse\s+handle\b/.test(code)) {
      violations.push("contains forbidden `use handle` in basicCode");
    }
    if (/\bcontroller\s*:\s*Some\b/.test(code)) {
      violations.push("contains forbidden `controller: Some(...)` in basicCode");
    }
    if (/on[A-Z][a-zA-Z0-9]*\s*:\s*Some\(/.test(code)) {
      violations.push("contains forbidden `Some(...)` event callback in basicCode");
    }
  }
  return violations;
}

function extractConstTemplateLiteral(source, constName) {
  // Matches `const <name> = String.raw`...`;` or `const <name> = `...`;`
  const re = new RegExp(
    `const\\s+${constName}\\s*=\\s*(?:String\\.raw)?\\\`([\\s\\S]*?)\\\`;`
  );
  const m = re.exec(source);
  if (!m) return null;
  // Unescape \` if present in regular template literals
  const raw = m[1];
  const isRaw = m[0].includes("String.raw`");
  return isRaw ? raw : raw.replace(/\\`/g, "`").replace(/\\\\/g, "\\");
}

async function main() {
  if (!fs.existsSync(EXP_BIN)) {
    console.error(`ERROR: EXP compiler binary not found at ${EXP_BIN}`);
    process.exit(1);
  }

  const { UI_KIT_PRIMITIVES } = await import(UI_KIT_DATA_PATH);
  if (!Array.isArray(UI_KIT_PRIMITIVES) || UI_KIT_PRIMITIVES.length !== 58) {
    console.error(
      `ERROR: Expected 58 primitives in ui-kit.ts, got ${UI_KIT_PRIMITIVES?.length ?? 0}`
    );
    process.exit(1);
  }

  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "exp-uikit-docs-"));

  try {
    // 1. Verify all 58 basicCode snippets
    const basicTasks = UI_KIT_PRIMITIVES.map((prim) => ({ prim, kind: "basic" }));
    const basicResults = await runPool(basicTasks, async ({ prim }) => {
      const violations = checkForbiddenPatterns(prim.slug, "basic", prim.basicCode);
      const filePath = path.join(tmpDir, `basic_${prim.id}.exp`);
      fs.writeFileSync(filePath, prim.basicCode + "\n", "utf8");
      const res = await checkExpFile(filePath);
      const ok = violations.length === 0 && res.code === 0;
      return {
        slug: prim.slug,
        ok,
        violations,
        output: [res.stdout, res.stderr].filter(Boolean).join("\n"),
      };
    });

    // 2. Verify all 58 advancedCode snippets
    const advTasks = UI_KIT_PRIMITIVES.map((prim) => ({ prim, kind: "advanced" }));
    const advResults = await runPool(advTasks, async ({ prim }) => {
      const violations = checkForbiddenPatterns(prim.slug, "advanced", prim.advancedCode);
      const filePath = path.join(tmpDir, `adv_${prim.id}.exp`);
      fs.writeFileSync(filePath, prim.advancedCode + "\n", "utf8");
      const res = await checkExpFile(filePath);
      const ok = violations.length === 0 && res.code === 0;
      return {
        slug: prim.slug,
        ok,
        violations,
        output: [res.stdout, res.stderr].filter(Boolean).join("\n"),
      };
    });

    // 3. Verify showcase blocks from ui-kit.astro & exp-ui.astro (if present)
    const showcaseChecks = [];
    const uiKitAstro = fs.readFileSync(UI_KIT_PAGE_PATH, "utf8");
    const expUiAstro = fs.readFileSync(EXP_UI_PAGE_PATH, "utf8");

    const astroSpecs = [
      {
        label: "ui-kit.astro::agentBridgeSnippet",
        source: extractConstTemplateLiteral(uiKitAstro, "agentBridgeSnippet"),
        wrap: (code) => {
          const lines = code.split("\n");
          const imports = lines.filter((l) => l.trim().startsWith("import "));
          const body = lines.filter((l) => !l.trim().startsWith("import "));
          return `${imports.join("\n")}\n\nexport fn checkAgentBridgeDoc()\n${body
            .map((l) => (l.length ? "    " + l : ""))
            .join("\n")}\nend\n`;
        },
      },
      {
        label: "ui-kit.astro::headlessTestingSnippet",
        source: extractConstTemplateLiteral(uiKitAstro, "headlessTestingSnippet"),
        wrap: (code) => `import ui = "exp/ui"\nfn renderWorkspaceApp() ! {Ui}\n    ()\nend\n\n${code}\n`,
      },
      {
        label: "exp-ui.astro::counterSnippet",
        source: extractConstTemplateLiteral(expUiAstro, "counterSnippet"),
      },
      {
        label: "exp-ui.astro::profileCardSnippet",
        source: extractConstTemplateLiteral(expUiAstro, "profileCardSnippet"),
      },
      {
        label: "exp-ui.astro::dynamicStyleSnippet",
        source: extractConstTemplateLiteral(expUiAstro, "dynamicStyleSnippet"),
      },
      {
        label: "exp-ui.astro::cartStoreSnippet",
        source: extractConstTemplateLiteral(expUiAstro, "cartStoreSnippet"),
      },
      {
        label: "exp-ui.astro::kitShowcaseSnippet",
        source: extractConstTemplateLiteral(expUiAstro, "kitShowcaseSnippet"),
      },
      {
        label: "exp-ui.astro::headlessTestSnippet",
        source: extractConstTemplateLiteral(expUiAstro, "headlessTestSnippet"),
        wrap: (code) => {
          // Provide a local mock for `./counter_app` without altering the snippet's body
          const counterStub = path.join(tmpDir, "counter_app.exp");
          fs.writeFileSync(
            counterStub,
            `import ui = "exp/ui"\n#ui.component\nexport fn Counter(initial: Int)\n    ui.div { "Count: {initial}" }\nend\n`,
            "utf8"
          );
          return code + "\n";
        },
      },
      {
        label: "exp-ui.astro::a11yBadSnippet (expects E0078)",
        source: extractConstTemplateLiteral(expUiAstro, "a11yBadSnippet"),
        expectError: "E0078",
      },
    ];

    for (const spec of astroSpecs) {
      if (!spec.source) continue;
      showcaseChecks.push(spec);
    }

    const showcaseResults = await runPool(showcaseChecks, async (spec, idx) => {
      const filePath = path.join(tmpDir, `showcase_${idx}.exp`);
      const content = spec.wrap ? spec.wrap(spec.source) : spec.source + "\n";
      fs.writeFileSync(filePath, content, "utf8");
      const res = await checkExpFile(filePath);
      const output = [res.stdout, res.stderr].filter(Boolean).join("\n");
      const ok = spec.expectError
        ? res.code !== 0 && output.includes(spec.expectError)
        : res.code === 0;
      return { label: spec.label, ok, output };
    });

    // Print report
    const basicPass = basicResults.filter((r) => r.ok).length;
    const advPass = advResults.filter((r) => r.ok).length;
    const showcasePass = showcaseResults.filter((r) => r.ok).length;

    console.log(`=== EXP UI Kit Compiled Doc-Example Verification ===`);
    console.log(`basicCode    : ${basicPass}/${basicResults.length} passed`);
    console.log(`advancedCode : ${advPass}/${advResults.length} passed`);
    if (showcaseResults.length > 0) {
      console.log(`showcase docs: ${showcasePass}/${showcaseResults.length} passed`);
    }

    let failed = 0;
    for (const r of basicResults) {
      if (!r.ok) {
        failed++;
        console.error(`\n[FAIL basicCode] ${r.slug}`);
        for (const v of r.violations) console.error(`  - invariant: ${v}`);
        if (r.output) console.error(r.output);
      }
    }
    for (const r of advResults) {
      if (!r.ok) {
        failed++;
        console.error(`\n[FAIL advancedCode] ${r.slug}`);
        for (const v of r.violations) console.error(`  - invariant: ${v}`);
        if (r.output) console.error(r.output);
      }
    }
    for (const r of showcaseResults) {
      if (!r.ok) {
        failed++;
        console.error(`\n[FAIL showcase] ${r.label}`);
        if (r.output) console.error(r.output);
      }
    }

    if (failed > 0) {
      console.error(`\nFAILED: ${failed} doc example(s) failed verification.`);
      process.exit(1);
    }

    console.log(`\nALL CHECKS PASSED (${basicPass}/${basicResults.length} basicCode, ${advPass}/${advResults.length} advancedCode, ${showcasePass}/${showcaseResults.length} showcase).`);
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
