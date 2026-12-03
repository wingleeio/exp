#!/usr/bin/env node
/**
 * Compiled Full-Stack & Custom-Primitive Documentation Example Verifier (FS5)
 *
 * Verifies that:
 *   1. None of the 5 Full-Stack documentation pages (`fullstack.astro`, `schema.astro`,
 *      `http-and-rpc.astro`, `durable-objects.astro`, `runtimes.astro`) contain any
 *      Effect-TS / legacy residue (`ApiServer`, `TypedEndpoint`, `JsonCodec`, `AuthGuard`,
 *      `Principal`, `RpcCall`, `StreamChunk`, `InProcessRpcTransport`, `#api.group`,
 *      `#api.error_status`, `#api.auth`, `TransportError`, `RpcEnvelope`).
 *   2. Representative EXP code snippets across all 5 Full-Stack guides AND
 *      `custom-primitives.astro` compile cleanly with 0 errors through `./build/exp check`
 *      (and negative LSP/effect-safety examples emit their exact documented diagnostics!).
 */

import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawn } from "node:child_process";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, "..");
const EXP_BIN = path.join(REPO_ROOT, "build", "exp");
const DOCS_DIR = path.join(REPO_ROOT, "site", "src", "pages", "docs");

const CONCURRENCY = Math.min(8, Math.max(2, os.cpus().length));

const FULLSTACK_PAGES = [
  "fullstack.astro",
  "schema.astro",
  "http-and-rpc.astro",
  "durable-objects.astro",
  "runtimes.astro",
];

const FORBIDDEN_RESIDUE = [
  /\bApiServer\b/,
  /\bTypedEndpoint\b/,
  /\bJsonCodec\b/,
  /\bAuthGuard\b/,
  /\bPrincipal\b/,
  /\bRpcCall\b/,
  /\bStreamChunk\b/,
  /\bInProcessRpcTransport\b/,
  /#api\.group\b/,
  /#api\.error_status\b/,
  /#api\.auth\b/,
  /\bTransportError\b/,
  /\bRpcEnvelope\b/,
];

function checkExpFile(filePath, extraArgs = []) {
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

function stripDuplicateImports(code) {
  const seen = new Set();
  const lines = code.split("\n");
  const imports = [];
  const body = [];
  for (const line of lines) {
    const trimmed = line.trim();
    if (trimmed.startsWith("import ")) {
      if (!seen.has(trimmed)) {
        seen.add(trimmed);
        imports.push(trimmed);
      }
    } else {
      body.push(line);
    }
  }
  return [...imports, "", ...body].join("\n");
}

function mustExtract(fileText, fileLabel, constName) {
  const code = extractConstTemplateLiteral(fileText, constName);
  if (!code) {
    throw new Error(`Could not extract \`${constName}\` from ${fileLabel}`);
  }
  return code;
}

async function main() {
  if (!fs.existsSync(EXP_BIN)) {
    console.error(`ERROR: EXP compiler binary not found at ${EXP_BIN}`);
    process.exit(1);
  }

  // 1. Check zero Effect-TS / legacy residue across all 5 Full-Stack guides
  const residueFailures = [];
  const pageTexts = {};
  for (const file of FULLSTACK_PAGES) {
    const fullPath = path.join(DOCS_DIR, file);
    const text = fs.readFileSync(fullPath, "utf8");
    pageTexts[file] = text;
    for (const pat of FORBIDDEN_RESIDUE) {
      if (pat.test(text)) {
        residueFailures.push(`${file}: matched forbidden legacy pattern ${pat}`);
      }
    }
  }
  pageTexts["custom-primitives.astro"] = fs.readFileSync(
    path.join(DOCS_DIR, "custom-primitives.astro"),
    "utf8"
  );

  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "exp-fullstack-docs-"));

  try {
    // Supporting exp.toml + wrangler.jsonc for workerd `#cf.env(wrangler: "wrangler.jsonc")` check
    fs.writeFileSync(
      path.join(tmpDir, "exp.toml"),
      [
        `[package]`,
        `name = "exp-docs-check"`,
        `version = "0.1.0"`,
        ``,
        `[macros.permissions."exp/runtime/workerd"]`,
        `capabilities = ["read_files"]`,
        `read_files = ["wrangler.jsonc"]`,
        ``,
      ].join("\n"),
      "utf8"
    );
    fs.writeFileSync(
      path.join(tmpDir, "wrangler.jsonc"),
      JSON.stringify(
        {
          name: "exp-docs-worker",
          compatibility_date: "2026-01-01",
          d1_databases: [{ binding: "db", database_name: "projects" }],
          kv_namespaces: [{ binding: "cache", id: "kv_docs_01" }],
          durable_objects: {
            bindings: [{ name: "projects", class_name: "ProjectStoreDO" }],
          },
          vars: { appEnv: "production" },
        },
        null,
        2
      ) + "\n",
      "utf8"
    );

    // Supporting shared module for schema.astro LSP diagnostic verification
    fs.writeFileSync(
      path.join(tmpDir, "shared_slug.exp"),
      [
        `import schema = "exp/schema"`,
        ``,
        `#derive(schema.Codec)`,
        `#schema.pattern("^[a-z0-9-]{3,40}$")`,
        `export type ProjectSlug = distinct String`,
        ``,
      ].join("\n"),
      "utf8"
    );

    const fullstackText = pageTexts["fullstack.astro"];
    const schemaText = pageTexts["schema.astro"];
    const httpRpcText = pageTexts["http-and-rpc.astro"];
    const durableText = pageTexts["durable-objects.astro"];
    const runtimesText = pageTexts["runtimes.astro"];
    const customPrimText = pageTexts["custom-primitives.astro"];

    const fullstackContract = mustExtract(fullstackText, "fullstack.astro", "unifiedContractSnippet");
    const fullstackServe = mustExtract(fullstackText, "fullstack.astro", "serveCompositionSnippet");

    const schemaConstraints = mustExtract(schemaText, "schema.astro", "constraintsRefineSnippet");
    const schemaInstant = mustExtract(schemaText, "schema.astro", "instantUsageSnippet");
    const schemaModelPatch = mustExtract(schemaText, "schema.astro", "modelPatchSnippet");
    const schemaSecrets = mustExtract(schemaText, "schema.astro", "secretPoliciesSnippet");
    const schemaMigrateDefs = mustExtract(schemaText, "schema.astro", "migrateDefsSnippet");
    const schemaLspBad = mustExtract(schemaText, "schema.astro", "lspBeforeSnippet");

    const httpLowLevel = mustExtract(httpRpcText, "http-and-rpc.astro", "lowLevelServeSnippet");
    const httpContract = mustExtract(httpRpcText, "http-and-rpc.astro", "httpApiContractSnippet");
    const httpAuthMount = mustExtract(httpRpcText, "http-and-rpc.astro", "authHandlersMountSnippet");
    const httpClientSub = mustExtract(httpRpcText, "http-and-rpc.astro", "clientAndSubtractionSnippet");
    const rpcService = mustExtract(httpRpcText, "http-and-rpc.astro", "rpcServiceSnippet");
    const rpcConsumers = mustExtract(httpRpcText, "http-and-rpc.astro", "rpcStreamConsumersSnippet");

    const durableActor = mustExtract(durableText, "durable-objects.astro", "portableActorSnippet");
    const durableCfExport = mustExtract(durableText, "durable-objects.astro", "exportClassCfSnippet");
    const durableMigrations = mustExtract(durableText, "durable-objects.astro", "migrationsSnippet");
    const durableOutbox = mustExtract(durableText, "durable-objects.astro", "outboxSocketsSnippet");
    const durableTestNs = mustExtract(durableText, "durable-objects.astro", "rpcTestNamespaceSnippet");

    const platformTest = mustExtract(runtimesText, "runtimes.astro", "platformTestSnippet");
    const workerdSnippet = mustExtract(runtimesText, "runtimes.astro", "workerdSnippet");
    const bunSnippet = mustExtract(runtimesText, "runtimes.astro", "bunSnippet");
    const nodeSnippet = mustExtract(runtimesText, "runtimes.astro", "nodeSnippet");

    const primStepper = mustExtract(customPrimText, "custom-primitives.astro", "stepperFullSnippet");
    const primSecret = mustExtract(customPrimText, "custom-primitives.astro", "secretRevealSnippet");
    const primUsage = mustExtract(customPrimText, "custom-primitives.astro", "usageAndTestSnippet");
    const primOrphan = mustExtract(customPrimText, "custom-primitives.astro", "orphanErrorSnippet");

    const checks = [
      // fullstack.astro
      {
        label: "fullstack.astro::unifiedContractSnippet + serveCompositionSnippet",
        file: "fullstack_overview.exp",
        code: stripDuplicateImports(`${fullstackContract}\n\n${fullstackServe}`),
      },

      // schema.astro
      {
        label: "schema.astro::constraintsRefineSnippet",
        file: "schema_constraints.exp",
        code: schemaConstraints,
      },
      {
        label: "schema.astro::instantUsageSnippet",
        file: "schema_instant.exp",
        code: schemaInstant,
      },
      {
        label: "schema.astro::modelPatchSnippet + secretPoliciesSnippet",
        file: "schema_model_patch_secrets.exp",
        code: stripDuplicateImports(`${schemaModelPatch}\n\n${schemaSecrets}`),
      },
      {
        label: "schema.astro::migrateDefsSnippet",
        file: "schema_migrate_defs.exp",
        code: schemaMigrateDefs,
      },
      {
        label: "schema.astro::lspBeforeSnippet (expects LSP diagnostics)",
        file: "schema_lsp_bad.exp",
        code: `import schema = "exp/schema"\nimport shared = "./shared_slug"\n\n${schemaLspBad}\n`,
        expectDiagnostics: [
          "direct access to .secretPayload is forbidden",
          "calling refined distinct constructor",
          "Config.name length 61 exceeds #schema.maxLen(40)",
          "Config.perSecond value 0 is less than #schema.min(1)",
          "ProjectSlug does not match #schema.pattern",
        ],
      },

      // http-and-rpc.astro
      {
        label: "http-and-rpc.astro::lowLevelServeSnippet",
        file: "http_low_level.exp",
        code: httpLowLevel,
      },
      {
        label: "http-and-rpc.astro::httpApiContract + authHandlersMount + clientAndSubtraction",
        file: "http_api_full.exp",
        code: stripDuplicateImports(`${httpContract}\n\n${httpAuthMount}\n\n${httpClientSub}`),
      },
      {
        label: "http-and-rpc.astro::rpcServiceSnippet (deployments.exp)",
        file: "deployments.exp",
        code: rpcService,
      },
      {
        label: "http-and-rpc.astro::rpcStreamConsumersSnippet (cross-module client)",
        file: "rpc_stream_consumers.exp",
        code: rpcConsumers,
      },

      // durable-objects.astro
      {
        label: "durable-objects.astro::portableActor + exportClassCf + rpcTestNamespace",
        file: "durable_portable_full.exp",
        code: stripDuplicateImports(`${durableActor}\n\n${durableCfExport}\n\n${durableTestNs}`),
      },
      {
        label: "durable-objects.astro::migrationsSnippet",
        file: "durable_migrations.exp",
        code: durableMigrations,
      },
      {
        label: "durable-objects.astro::outboxSocketsSnippet",
        file: "durable_outbox_sockets.exp",
        code: durableOutbox,
      },

      // runtimes.astro
      {
        label: "runtimes.astro::platformTestSnippet",
        file: "runtime_platform.exp",
        code: platformTest,
      },
      {
        label: "runtimes.astro::workerdSnippet (with #cf.env wrangler.jsonc check)",
        file: "runtime_workerd.exp",
        code: workerdSnippet,
      },
      {
        label: "runtimes.astro::bunSnippet",
        file: "runtime_bun.exp",
        code: bunSnippet,
      },
      {
        label: "runtimes.astro::nodeSnippet",
        file: "runtime_node.exp",
        code: nodeSnippet,
      },

      // custom-primitives.astro
      {
        label: "custom-primitives.astro::stepperFullSnippet",
        file: "prim_stepper.exp",
        code: primStepper,
        extraArgs: ["--cfg", "ui=web"],
      },
      {
        label: "custom-primitives.astro::secretRevealSnippet",
        file: "prim_secret_reveal.exp",
        code: primSecret,
        extraArgs: ["--cfg", "ui=web"],
      },
      {
        label: "custom-primitives.astro::stepper + secretReveal + usageAndTestSnippet",
        file: "prim_usage.exp",
        code: stripDuplicateImports(`${primStepper}\n\n${primSecret}\n\n${primUsage}`),
        extraArgs: ["--cfg", "ui=web"],
      },
      {
        label: "custom-primitives.astro::orphanErrorSnippet (expects E0046)",
        file: "prim_orphan.exp",
        code: stripDuplicateImports(`${primStepper}\n\n${primOrphan}`),
        extraArgs: ["--cfg", "ui=web"],
        expectDiagnostics: ["E0046"],
      },
    ];

    // Write all generated check files first so cross-module imports (e.g. ./deployments) are race-free
    for (const spec of checks) {
      fs.writeFileSync(path.join(tmpDir, spec.file), spec.code + "\n", "utf8");
    }

    const results = await runPool(checks, async (spec) => {
      const filePath = path.join(tmpDir, spec.file);
      const res = await checkExpFile(filePath, spec.extraArgs ?? []);
      const output = [res.stdout, res.stderr].filter(Boolean).join("\n");
      let ok = false;
      let missingDiags = [];
      if (spec.expectDiagnostics) {
        missingDiags = spec.expectDiagnostics.filter((d) => !output.includes(d));
        ok = res.code !== 0 && missingDiags.length === 0;
      } else {
        ok = res.code === 0;
      }
      return {
        label: spec.label,
        ok,
        missingDiags,
        output,
      };
    });

    const passed = results.filter((r) => r.ok).length;
    console.log(`=== EXP Full-Stack & Custom-Primitive Compiled Doc-Example Verification ===`);
    console.log(`Legacy residue check : ${residueFailures.length === 0 ? "PASS (0 matches across 5 Full-Stack pages)" : `FAIL (${residueFailures.length} matches)`}`);
    console.log(`Compiled doc checks  : ${passed}/${results.length} passed`);

    let failed = residueFailures.length;
    for (const rf of residueFailures) {
      console.error(`\n[FAIL residue] ${rf}`);
    }
    for (const r of results) {
      if (!r.ok) {
        failed++;
        console.error(`\n[FAIL compile] ${r.label}`);
        if (r.missingDiags.length > 0) {
          console.error(`  missing expected diagnostics: ${r.missingDiags.join(", ")}`);
        }
        if (r.output) console.error(r.output);
      }
    }

    if (failed > 0) {
      console.error(`\nFAILED: ${failed} verification check(s) failed.`);
      process.exit(1);
    }

    console.log(`\nALL FULL-STACK & CUSTOM-PRIMITIVE DOC CHECKS PASSED (${passed}/${results.length} compiled checks, 0 legacy residue).`);
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
