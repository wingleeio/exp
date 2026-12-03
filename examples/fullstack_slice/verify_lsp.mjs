#!/usr/bin/env node
// Live `exp lsp` stdio JSON-RPC verifier for examples/fullstack_slice/lsp_fixture.exp.
// Proves live LSP catches `schema/max-len`, `schema/pattern`, AND `workerd/unknown-binding`!

import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, "../..");
const EXP_BIN = path.join(REPO_ROOT, "build", "exp");
const FIXTURE_PATH = path.join(__dirname, "lsp_fixture.exp");
const FIXTURE_URI = pathToFileURL(FIXTURE_PATH).href;
const FIXTURE_TEXT = fs.readFileSync(FIXTURE_PATH, "utf8");

function encodeLspMessage(obj) {
  const json = JSON.stringify(obj);
  const len = Buffer.byteLength(json, "utf8");
  return `Content-Length: ${len}\r\n\r\n${json}`;
}

class LspClient {
  constructor(proc) {
    this.proc = proc;
    this.buf = Buffer.alloc(0);
    this.messages = [];
    this.waiters = [];
    proc.stdout.on("data", (chunk) => {
      this.buf = Buffer.concat([this.buf, chunk]);
      this.drain();
    });
  }
  drain() {
    while (true) {
      const sep = this.buf.indexOf("\r\n\r\n");
      if (sep < 0) return;
      const hdr = this.buf.slice(0, sep).toString("utf8");
      const m = hdr.match(/Content-Length:\s*(\d+)/i);
      if (!m) throw new Error("Invalid LSP header: " + hdr);
      const len = Number(m[1]);
      const bodyStart = sep + 4;
      if (this.buf.length < bodyStart + len) return;
      const body = this.buf.slice(bodyStart, bodyStart + len).toString("utf8");
      this.buf = this.buf.slice(bodyStart + len);
      const msg = JSON.parse(body);
      this.messages.push(msg);
      const remaining = [];
      for (const w of this.waiters) {
        if (w.pred(msg)) w.resolve(msg);
        else remaining.push(w);
      }
      this.waiters = remaining;
    }
  }
  send(obj) {
    this.proc.stdin.write(encodeLspMessage(obj));
  }
  waitFor(pred, timeoutMs = 8000) {
    for (const msg of this.messages) {
      if (pred(msg)) return Promise.resolve(msg);
    }
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error("Timed out waiting for LSP message")), timeoutMs);
      this.waiters.push({
        pred,
        resolve: (m) => {
          clearTimeout(timer);
          resolve(m);
        },
      });
    });
  }
}

const lspProc = spawn(EXP_BIN, ["lsp"], {
  cwd: REPO_ROOT,
  stdio: ["pipe", "pipe", "pipe"],
});

let stderrBuf = "";
lspProc.stderr.on("data", (d) => { stderrBuf += d.toString("utf8"); });

try {
  const client = new LspClient(lspProc);

  client.send({
    jsonrpc: "2.0",
    id: 1,
    method: "initialize",
    params: {
      processId: process.pid,
      rootUri: pathToFileURL(__dirname).href,
      capabilities: {},
    },
  });
  const initRes = await client.waitFor((m) => m.id === 1);
  assert(initRes.result && initRes.result.capabilities, "LSP initialize failed");

  client.send({ jsonrpc: "2.0", method: "initialized", params: {} });

  client.send({
    jsonrpc: "2.0",
    method: "textDocument/didOpen",
    params: {
      textDocument: {
        uri: FIXTURE_URI,
        languageId: "exp",
        version: 1,
        text: FIXTURE_TEXT,
      },
    },
  });

  const diagNotif = await client.waitFor(
    (m) => m.method === "textDocument/publishDiagnostics" && m.params?.uri === FIXTURE_URI,
  );
  const diags = diagNotif.params.diagnostics || [];
  const rawDiagDump = JSON.stringify(diags, null, 2);

  const hasMaxLen = diags.some((d) =>
    String(d.code || "").includes("schema/max-len") || String(d.message || "").includes("#schema.maxLen"),
  );
  const hasPattern = diags.some((d) =>
    String(d.code || "").includes("schema/pattern") || String(d.message || "").includes("#schema.pattern"),
  );
  const hasUnknownBinding = diags.some((d) =>
    String(d.code || "").includes("workerd/unknown-binding") || String(d.message || "").includes("is not declared in 'wrangler.jsonc'"),
  );

  assert(hasMaxLen, "Expected live LSP diagnostic schema/max-len! Got:\n" + rawDiagDump);
  assert(hasPattern, "Expected live LSP diagnostic schema/pattern! Got:\n" + rawDiagDump);
  assert(hasUnknownBinding, "Expected live LSP diagnostic workerd/unknown-binding! Got:\n" + rawDiagDump);

  // Also request codeAction to verify quick-fix edit is surfaced by live LSP
  client.send({
    jsonrpc: "2.0",
    id: 2,
    method: "textDocument/codeAction",
    params: {
      textDocument: { uri: FIXTURE_URI },
      range: { start: { line: 0, character: 0 }, end: { line: 30, character: 0 } },
      context: { diagnostics: diags },
    },
  });
  const caRes = await client.waitFor((m) => m.id === 2);

  client.send({ jsonrpc: "2.0", id: 3, method: "shutdown", params: null });
  await client.waitFor((m) => m.id === 3);
  client.send({ jsonrpc: "2.0", method: "exit", params: null });

  console.log(
    `LSP_LIVE_CHECK_OK: ${diags.length} live diagnostics verified (schema/max-len, schema/pattern, workerd/unknown-binding), ${(caRes.result || []).length} code actions`,
  );
  for (const d of diags) {
    console.log(`  - line ${d.range.start.line + 1}: [${d.code}] ${d.message}`);
  }
} finally {
  lspProc.kill();
  if (stderrBuf.trim()) {
    console.error("LSP stderr:", stderrBuf.trim());
  }
}
