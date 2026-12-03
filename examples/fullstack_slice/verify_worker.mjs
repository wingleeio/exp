#!/usr/bin/env node
// Real Node.js ESM execution harness for compiled Cloudflare Worker (`dist/worker.mjs`)
// and Durable Object class (`export class ProjectStoreDO extends DurableObject`).
// Exercises the unified `#http.api` + `#rpc.service` + `CfDoStorage`/`CfDoSql`/`CfDoAlarms` stack!

import assert from "node:assert/strict";
import { registerHooks } from "node:module";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));

// Provide a real `"cloudflare:workers"` module with `class DurableObject`
const cfWorkersSource = `
export class DurableObject {
  constructor(ctx, env) {
    this.ctx = ctx;
    this.env = env;
  }
}
`;

registerHooks({
  resolve(specifier, context, nextResolve) {
    if (specifier === "cloudflare:workers") {
      return {
        shortCircuit: true,
        url: "data:text/javascript;base64," + Buffer.from(cfWorkersSource).toString("base64"),
      };
    }
    return nextResolve(specifier, context);
  },
});

const { DurableObject } = await import("cloudflare:workers");
const workerUrl = pathToFileURL(path.join(__dirname, "dist", "worker.mjs")).href;
const workerMod = await import(workerUrl);

const worker = workerMod.default;
const { ProjectStoreDO } = workerMod;

assert.equal(typeof worker.fetch, "function", "default export must have fetch()");
assert.equal(typeof ProjectStoreDO, "function", "must export class ProjectStoreDO");

// Build realistic in-memory Cloudflare KV, D1, and Durable Object Namespace mocks
class MockKv {
  constructor() {
    this.map = new Map();
  }
  async get(k) {
    return this.map.has(k) ? this.map.get(k) : null;
  }
  async put(k, v) {
    this.map.set(k, v);
  }
  async delete(k) {
    this.map.delete(k);
  }
}

class MockDoSql {
  constructor() {
    this.rows = [];
  }
  exec(query, ...bindings) {
    const up = String(query).trim().toUpperCase();
    if (up.startsWith("INSERT")) {
      this.rows.push({
        event_kind: bindings[0] ?? "",
        project_id: bindings[1] ?? "",
        slug: bindings[2] ?? "",
      });
      return { rowsWritten: 1, columnNames: [], toArray: () => [] };
    }
    if (up.startsWith("SELECT")) {
      return {
        rowsWritten: 0,
        columnNames: ["event_kind", "project_id", "slug"],
        toArray: () => [...this.rows],
      };
    }
    return { rowsWritten: 0, columnNames: [], toArray: () => [] };
  }
}

class MockDoStorage {
  constructor() {
    this.kv = new Map();
    this.sql = new MockDoSql();
    this.alarmAt = null;
  }
  async get(k) {
    return this.kv.has(k) ? this.kv.get(k) : undefined;
  }
  async put(k, v) {
    this.kv.set(k, v);
  }
  async delete(k) {
    return this.kv.delete(k);
  }
  async list(opts = {}) {
    const prefix = opts?.prefix ?? "";
    const out = new Map();
    for (const [k, v] of this.kv.entries()) {
      if (k.startsWith(prefix)) out.set(k, v);
    }
    return out;
  }
  async setAlarm(ms) {
    this.alarmAt = ms;
  }
  async getAlarm() {
    return this.alarmAt;
  }
  async deleteAlarm() {
    this.alarmAt = null;
  }
}

class MockDoNamespace {
  constructor(DoClass, envRef) {
    this.DoClass = DoClass;
    this.envRef = envRef;
    this.instances = new Map();
    this.storages = new Map();
  }
  idFromName(name) {
    return { name, toString: () => `do-id:${name}` };
  }
  get(id) {
    const key = id.toString();
    if (!this.instances.has(key)) {
      const storage = this.storages.get(key) || new MockDoStorage();
      this.storages.set(key, storage);
      const ctx = {
        id,
        storage,
        getWebSockets: () => [],
        getWebSocketsByTag: () => [],
      };
      const inst = new this.DoClass(ctx, this.envRef.current);
      assert(inst instanceof DurableObject, "ProjectStoreDO must inherit from cloudflare:workers DurableObject");
      this.instances.set(key, inst);
    }
    return this.instances.get(key);
  }
  evict(name) {
    this.instances.delete(`do-id:${name}`);
  }
}

const envRef = { current: null };
const mockKv = new MockKv();
const mockDoNs = new MockDoNamespace(ProjectStoreDO, envRef);
const mockEnv = {
  db: {},
  cache: mockKv,
  projects: mockDoNs,
  appEnv: "production",
};
envRef.current = mockEnv;
const mockExecCtx = { waitUntil() {}, passThroughOnException() {} };

// 1. Health & Real OpenAPI 3.1.0 checks
{
  const healthRes = await worker.fetch(new Request("https://api.exp.dev/health"), mockEnv, mockExecCtx);
  assert.equal(healthRes.status, 200);
  assert.deepEqual(await healthRes.json(), { ok: true, appEnv: "production" });

  const oaRes = await worker.fetch(new Request("https://api.exp.dev/openapi.json"), mockEnv, mockExecCtx);
  assert.equal(oaRes.status, 200);
  const oaText = await oaRes.text();
  const oa = JSON.parse(oaText);
  assert.equal(oa.openapi, "3.1.0");
  assert(oa.paths["/projects"] && oa.paths["/projects/{id}"], "OpenAPI paths missing");
  assert(oaText.includes('"Idempotency-Key"'), "OpenAPI missing Idempotency-Key header");
  assert(oaText.includes('"minLength":1') && oaText.includes('"maxLength":40'), "OpenAPI missing #schema.length constraints");
  assert(oaText.includes('"minimum":1') && oaText.includes('"maximum":100'), "OpenAPI missing #schema.range constraints");
  assert(oaText.includes('"format":"date-time"'), "OpenAPI missing schema.Instant date-time format");
}

// 2. SessionAuth rejects unauthenticated (401) and reader-only (403) writes
{
  const payload = JSON.stringify({
    name: "Alpha Cloud",
    slug: "alpha-cloud",
    region: "iad",
    autoDeploy: true,
    webhookSecret: "whsec_live_super_secret_01",
  });

  const unauthRes = await worker.fetch(
    new Request("https://api.exp.dev/projects", { method: "POST", body: payload }),
    mockEnv,
    mockExecCtx,
  );
  assert.equal(unauthRes.status, 401, "Expected 401 for unauthenticated POST");

  const readerRes = await worker.fetch(
    new Request("https://api.exp.dev/projects", {
      method: "POST",
      headers: { Authorization: "Bearer tok-projects-reader" },
      body: payload,
    }),
    mockEnv,
    mockExecCtx,
  );
  assert.equal(readerRes.status, 403, "Expected 403 for viewer without admin role");
}

// 3. Schema validation rejects bad inputs with HTTP 400 validation_failed
{
  const badRes = await worker.fetch(
    new Request("https://api.exp.dev/projects", {
      method: "POST",
      headers: { Authorization: "Bearer tok-projects-writer" },
      body: JSON.stringify({
        name: "",
        slug: "BAD SLUG!",
        webhookSecret: "short",
      }),
    }),
    mockEnv,
    mockExecCtx,
  );
  assert.equal(badRes.status, 400);
  const body = await badRes.json();
  assert.equal(body.error, "validation_failed");
  assert(body.message.includes("name") && body.message.includes("slug") && body.message.includes("webhookSecret"), JSON.stringify(body));
}

// 4. Authorized POST creates project in unified DO, preserves secret in DB policy, omits secret from Public/KV,
//    deduplicates idempotent retry, and rejects duplicate slug with HTTP 409!
let createdId = "";
{
  const secretVal = "whsec_live_super_secret_01";
  const createBody = JSON.stringify({
    project_name: "Alpha Cloud", // tests #schema.alias("project_name")!
    slug: "alpha-cloud",
    description: "Primary edge project",
    region: "fra",
    autoDeploy: true,
    maxInstances: 8,
    webhookSecret: secretVal,
  });

  const res1 = await worker.fetch(
    new Request("https://api.exp.dev/projects", {
      method: "POST",
      headers: {
        Authorization: "Bearer tok-projects-writer",
        "Idempotency-Key": "idem-create-001",
      },
      body: createBody,
    }),
    mockEnv,
    mockExecCtx,
  );
  assert.equal(res1.status, 201);
  const text1 = await res1.text();
  assert(!text1.includes(secretVal), "Public HTTP response MUST NOT leak webhookSecret!");
  assert(!text1.includes("webhookSecret"), "Public HTTP response MUST NOT include webhookSecret key!");
  const proj1 = JSON.parse(text1);
  assert.equal(proj1.name, "Alpha Cloud");
  assert.equal(proj1.slug, "alpha-cloud");
  assert.equal(proj1.description, "Primary edge project");
  assert.equal(proj1.region, "fra");
  assert.equal(proj1.maxInstances, 8);
  assert(typeof proj1.updatedAt === "string" && proj1.updatedAt.endsWith("Z"), "updatedAt Instant missing");
  createdId = proj1.id;

  // Verify KV cache omits secret while DO durable storage preserves real secret (never "[REDACTED]")
  const kvCached = await mockKv.get(`proj:${createdId}`);
  assert(kvCached && !kvCached.includes(secretVal), "KV cache must hold Public view without secret");
  const doStorage = mockDoNs.storages.get("do-id:workspace-default");
  const dbStored = await doStorage.get(`proj:item:${createdId}`);
  assert(dbStored && dbStored.includes(secretVal) && !dbStored.includes("[REDACTED]"),
    "DO Database storage must persist real secret intact");
  assert(doStorage.alarmAt !== null, "TransactionalOutbox must schedule DO alarm");
  assert.equal(doStorage.sql.rows.length, 1, "CfDoSql must record audit row");

  // Retry with SAME Idempotency-Key replays exact project without duplicate
  const resReplay = await worker.fetch(
    new Request("https://api.exp.dev/projects", {
      method: "POST",
      headers: {
        Authorization: "Bearer tok-projects-writer",
        "Idempotency-Key": "idem-create-001",
      },
      body: createBody,
    }),
    mockEnv,
    mockExecCtx,
  );
  assert.equal(resReplay.status, 201);
  const projReplay = await resReplay.json();
  assert.equal(projReplay.id, createdId, "Idempotent replay must return identical project id");

  // Duplicate slug with DIFFERENT Idempotency-Key -> HTTP 409 ProjectError.SlugTaken
  const resDup = await worker.fetch(
    new Request("https://api.exp.dev/projects", {
      method: "POST",
      headers: {
        Authorization: "Bearer tok-projects-writer",
        "Idempotency-Key": "idem-create-002",
      },
      body: createBody,
    }),
    mockEnv,
    mockExecCtx,
  );
  assert.equal(resDup.status, 409);
  const dupErr = await resDup.json();
  assert.equal(dupErr.tag, "SlugTaken");
  assert.equal(dupErr.slug, "alpha-cloud");
}

// 5. Evict DO ephemeral memory + clear KV, verify durable persistence, 3-state Patch<T>, CAS 409,
//    filtered GET list, alarm() outbox flush, and DELETE 204 -> 404!
{
  mockDoNs.evict("workspace-default");
  await mockKv.delete(`proj:${createdId}`);

  const getRes = await worker.fetch(
    new Request(`https://api.exp.dev/projects/${createdId}`),
    mockEnv,
    mockExecCtx,
  );
  assert.equal(getRes.status, 200);
  const fetched = await getRes.json();
  assert.equal(fetched.id, createdId);
  assert.equal(fetched.name, "Alpha Cloud");
  assert.equal(fetched.description, "Primary edge project");

  // PATCH with 3-state Patch.Clear (`description: null`) + CAS v1 -> v2 succeeds!
  const patchOk = await worker.fetch(
    new Request(`https://api.exp.dev/projects/${createdId}`, {
      method: "PATCH",
      headers: {
        Authorization: "Bearer tok-projects-writer",
        "X-Expected-Version": "1",
      },
      body: JSON.stringify({ name: "Alpha Cloud v2", description: null }),
    }),
    mockEnv,
    mockExecCtx,
  );
  assert.equal(patchOk.status, 200);
  const patched1 = await patchOk.json();
  assert.equal(patched1.name, "Alpha Cloud v2");
  assert.equal(patched1.description, null, "Patch.Clear must clear description to null");

  // Stale CAS v1 -> HTTP 409 VersionConflict!
  const patchStale = await worker.fetch(
    new Request(`https://api.exp.dev/projects/${createdId}`, {
      method: "PATCH",
      headers: {
        Authorization: "Bearer tok-projects-writer",
        "X-Expected-Version": "1",
      },
      body: JSON.stringify({ name: "Stale Overwrite" }),
    }),
    mockEnv,
    mockExecCtx,
  );
  assert.equal(patchStale.status, 409);
  const conflictErr = await patchStale.json();
  assert.equal(conflictErr.tag, "VersionConflict");

  // PATCH with Patch.Set (`description: "Updated note"`) then Patch.Unchanged (`{}`) preserves it!
  const patchSet = await worker.fetch(
    new Request(`https://api.exp.dev/projects/${createdId}`, {
      method: "PATCH",
      headers: { Authorization: "Bearer tok-projects-writer" },
      body: JSON.stringify({ description: "Updated note" }),
    }),
    mockEnv,
    mockExecCtx,
  );
  assert.equal(patchSet.status, 200);
  assert.equal((await patchSet.json()).description, "Updated note");

  const patchUnchanged = await worker.fetch(
    new Request(`https://api.exp.dev/projects/${createdId}`, {
      method: "PATCH",
      headers: { Authorization: "Bearer tok-projects-writer" },
      body: JSON.stringify({}),
    }),
    mockEnv,
    mockExecCtx,
  );
  assert.equal(patchUnchanged.status, 200);
  assert.equal((await patchUnchanged.json()).description, "Updated note");

  // Filtered List returns exactly 1 updated project in fra, 0 in iad
  const listFra = await worker.fetch(new Request("https://api.exp.dev/projects?region=fra"), mockEnv, mockExecCtx);
  assert.equal(listFra.status, 200);
  const listData = await listFra.json();
  assert.equal(listData.length, 1);
  assert.equal(listData[0].name, "Alpha Cloud v2");

  const listIad = await worker.fetch(new Request("https://api.exp.dev/projects?region=iad"), mockEnv, mockExecCtx);
  assert.equal(listIad.status, 200);
  assert.equal((await listIad.json()).length, 0);

  // Execute ProjectStoreDO.alarm() to flush TransactionalOutbox!
  const doInst = mockDoNs.get(mockDoNs.idFromName("workspace-default"));
  await doInst.alarm();
  const doStorage = mockDoNs.storages.get("do-id:workspace-default");
  assert.equal(await doStorage.get("outbox:delivered"), `project.created:evt-create-${createdId}`);

  // DELETE -> 204, followed by GET -> 404!
  const delRes = await worker.fetch(
    new Request(`https://api.exp.dev/projects/${createdId}`, {
      method: "DELETE",
      headers: { Authorization: "Bearer tok-projects-writer" },
    }),
    mockEnv,
    mockExecCtx,
  );
  assert.equal(delRes.status, 204);

  const afterDel = await worker.fetch(
    new Request(`https://api.exp.dev/projects/${createdId}`),
    mockEnv,
    mockExecCtx,
  );
  assert.equal(afterDel.status, 404);
}

console.log("WORKER_NODE_E2E_OK: Worker.fetch (#http.api) + ProjectStoreDO (#rpc.service + CfDoStorage/CfDoSql/CfDoAlarms) + 3-state Patch<T> + CAS + Idempotency + Alarm Outbox + DELETE ALL PASSED!");
