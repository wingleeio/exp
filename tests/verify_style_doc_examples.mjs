#!/usr/bin/env node
/**
 * Compiled Styling Documentation Example Verifier (ST4)
 *
 * Verifies that:
 *   1. EVERY `lang="exp"` `<CodeBlock code={...} />` snippet on
 *      `site/src/pages/docs/styling.astro` is discovered automatically (0 missed snippets).
 *   2. Every positive EXP snippet compiles cleanly with 0 errors through
 *      `./build/exp check --cfg ui=web`.
 *   3. The negative `#style.strict` snippet (`strictBadSnippet`) fails compilation with
 *      exact `E0078` diagnostics for `gap-[13px]` (`gap-3`), `text-[17px]` (`text-base`),
 *      and `bg-[#aabbcc]` (`bg-primary`).
 */

import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawn } from "node:child_process";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, "..");
const EXP_BIN = path.join(REPO_ROOT, "build", "exp");
const STYLING_PAGE_PATH = path.join(REPO_ROOT, "site", "src", "pages", "docs", "styling.astro");

const CONCURRENCY = Math.min(8, Math.max(2, os.cpus().length));

const NEGATIVE_SPECS = {
  strictBadSnippet: {
    expectErrorCode: "E0078",
    expectedSnippets: [
      "gap-[13px]",
      "gap-3",
      "text-[17px]",
      "text-base",
      "bg-[#aabbcc]",
      "bg-primary",
    ],
  },
};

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

function extractConstTemplateLiteral(source, constName) {
  const re = new RegExp(
    `const\\s+${constName}\\s*=\\s*(?:String\\.raw)?\\\`([\\s\\S]*?)\\\`;`
  );
  const m = re.exec(source);
  if (!m) return null;
  const raw = m[1];
  const isRaw = m[0].includes("String.raw`");
  return isRaw ? raw : raw.replace(/\\`/g, "`").replace(/\\\\/g, "\\");
}

function discoverExpCodeBlockNames(astroSource) {
  const names = [];
  const seen = new Set();
  const re = /<CodeBlock\s+[^>]*code=\{([A-Za-z0-9_]+)\}[^>]*lang="exp"[^>]*\/>/g;
  let m;
  while ((m = re.exec(astroSource)) !== null) {
    if (!seen.has(m[1])) {
      seen.add(m[1]);
      names.push(m[1]);
    }
  }
  const reAlt = /<CodeBlock\s+[^>]*lang="exp"[^>]*code=\{([A-Za-z0-9_]+)\}[^>]*\/>/g;
  while ((m = reAlt.exec(astroSource)) !== null) {
    if (!seen.has(m[1])) {
      seen.add(m[1]);
      names.push(m[1]);
    }
  }
  return names;
}

async function main() {
  if (!fs.existsSync(EXP_BIN)) {
    console.error(`ERROR: EXP compiler binary not found at ${EXP_BIN}`);
    process.exit(1);
  }
  if (!fs.existsSync(STYLING_PAGE_PATH)) {
    console.error(`ERROR: Styling docs page not found at ${STYLING_PAGE_PATH}`);
    process.exit(1);
  }

  const astroSource = fs.readFileSync(STYLING_PAGE_PATH, "utf8");
  const snippetNames = discoverExpCodeBlockNames(astroSource);

  if (snippetNames.length === 0) {
    console.error("ERROR: No lang=\"exp\" CodeBlock snippets found in styling.astro");
    process.exit(1);
  }

  const tasks = snippetNames.map((name) => {
    const code = extractConstTemplateLiteral(astroSource, name);
    if (!code) {
      throw new Error(`Could not extract const \`${name}\` from styling.astro`);
    }
    return {
      name,
      code,
      negative: NEGATIVE_SPECS[name] ?? null,
    };
  });

  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "exp-style-docs-"));

  try {
    const results = await runPool(tasks, async (task, idx) => {
      const filePath = path.join(tmpDir, `${idx}_${task.name}.exp`);
      fs.writeFileSync(filePath, task.code + "\n", "utf8");
      const res = await checkExpFile(filePath);
      const output = [res.stdout, res.stderr].filter(Boolean).join("\n");

      if (task.negative) {
        const missing = [];
        if (res.code === 0) {
          missing.push("expected non-zero exit code for #style.strict negative example");
        }
        if (!output.includes(task.negative.expectErrorCode)) {
          missing.push(`expected diagnostic code ${task.negative.expectErrorCode}`);
        }
        for (const token of task.negative.expectedSnippets) {
          if (!output.includes(token)) {
            missing.push(`missing expected diagnostic substring '${token}'`);
          }
        }
        return {
          name: task.name,
          kind: "negative",
          ok: missing.length === 0,
          missing,
          output,
        };
      }

      return {
        name: task.name,
        kind: "positive",
        ok: res.code === 0,
        missing: [],
        output,
      };
    });

    const pos = results.filter((r) => r.kind === "positive");
    const neg = results.filter((r) => r.kind === "negative");
    const posPass = pos.filter((r) => r.ok).length;
    const negPass = neg.filter((r) => r.ok).length;
    const totalPass = posPass + negPass;

    console.log("=== EXP Styling Compiled Doc-Example Verification ===");
    console.log(`positive snippets : ${posPass}/${pos.length} passed`);
    console.log(`negative (#strict): ${negPass}/${neg.length} passed`);

    let failed = 0;
    for (const r of results) {
      if (!r.ok) {
        failed++;
        console.error(`\n[FAIL ${r.kind}] styling.astro::${r.name}`);
        for (const m of r.missing) console.error(`  - ${m}`);
        if (r.output) console.error(r.output);
      }
    }

    if (failed > 0) {
      console.error(`\nFAILED: ${failed} styling doc example(s) failed verification.`);
      process.exit(1);
    }

    console.log(
      `\nALL CHECKS PASSED (${totalPass}/${results.length} total: ${posPass}/${pos.length} positive, ${negPass}/${neg.length} negative #style.strict E0078).`
    );
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
