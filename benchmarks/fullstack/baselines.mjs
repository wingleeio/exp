// Optimized hand-written ES2022 JS baselines for the 4 full-stack workloads.
// Each baseline performs the exact same semantic work & validation as the compiled EXP workload
// and returns the exact same checksum so V8 cannot dead-code-eliminate any step.

// ============================================================================
// Workload 1: Schema Decode + Validate + Encode (ProjectCreate & ProjectJson)
// ============================================================================

const SLUG_RE = /^[a-z0-9-]{3,40}$/;
const UUID_V4_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const ISO_INSTANT_RE = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?Z$/;

function decodeProjectCreateJs(raw) {
  const obj = JSON.parse(raw);
  if (obj === null || typeof obj !== "object" || Array.isArray(obj)) {
    throw new Error("expected object");
  }
  const name = obj.name !== undefined ? obj.name : obj.project_name;
  if (typeof name !== "string" || name.length < 1 || name.length > 40) {
    throw new Error("invalid name");
  }
  const slug = obj.slug;
  if (typeof slug !== "string" || !SLUG_RE.test(slug)) {
    throw new Error("invalid slug");
  }
  const description = obj.description !== undefined ? obj.description : null;
  if (description !== null && (typeof description !== "string" || description.length > 200)) {
    throw new Error("invalid description");
  }
  const region = obj.region !== undefined ? obj.region : "iad";
  if (typeof region !== "string") {
    throw new Error("invalid region");
  }
  const autoDeploy = obj.autoDeploy !== undefined ? obj.autoDeploy : true;
  if (typeof autoDeploy !== "boolean") {
    throw new Error("invalid autoDeploy");
  }
  const maxInstances = obj.maxInstances !== undefined ? obj.maxInstances : 1;
  if (typeof maxInstances !== "number" || !Number.isInteger(maxInstances) || maxInstances < 1 || maxInstances > 100) {
    throw new Error("invalid maxInstances");
  }
  const webhookSecret = obj.webhookSecret;
  if (typeof webhookSecret !== "string" || webhookSecret.length < 8) {
    throw new Error("invalid webhookSecret");
  }
  return { name, slug, description, region, autoDeploy, maxInstances, webhookSecret };
}

function decodeProjectJsonJs(raw) {
  const obj = JSON.parse(raw);
  if (obj === null || typeof obj !== "object" || Array.isArray(obj)) {
    throw new Error("expected object");
  }
  const id = obj.id;
  if (typeof id !== "string" || !UUID_V4_RE.test(id)) {
    throw new Error("invalid id");
  }
  const name = obj.name !== undefined ? obj.name : obj.project_name;
  if (typeof name !== "string" || name.length < 1 || name.length > 40) {
    throw new Error("invalid name");
  }
  const slug = obj.slug;
  if (typeof slug !== "string" || !SLUG_RE.test(slug)) {
    throw new Error("invalid slug");
  }
  const description = obj.description !== undefined ? obj.description : null;
  if (description !== null && (typeof description !== "string" || description.length > 200)) {
    throw new Error("invalid description");
  }
  const region = obj.region !== undefined ? obj.region : "iad";
  if (typeof region !== "string") {
    throw new Error("invalid region");
  }
  const autoDeploy = obj.autoDeploy !== undefined ? obj.autoDeploy : true;
  if (typeof autoDeploy !== "boolean") {
    throw new Error("invalid autoDeploy");
  }
  const maxInstances = obj.maxInstances !== undefined ? obj.maxInstances : 1;
  if (typeof maxInstances !== "number" || !Number.isInteger(maxInstances) || maxInstances < 1 || maxInstances > 100) {
    throw new Error("invalid maxInstances");
  }
  const createdAt = obj.createdAt;
  if (typeof createdAt !== "string") {
    throw new Error("invalid createdAt");
  }
  const updatedAt = obj.updatedAt !== undefined ? obj.updatedAt : null;
  if (updatedAt !== null && (typeof updatedAt !== "string" || !ISO_INSTANT_RE.test(updatedAt))) {
    throw new Error("invalid updatedAt");
  }
  return { id, name, slug, description, region, autoDeploy, maxInstances, createdAt, updatedAt };
}

export function benchSchemaBaselineJs(iters) {
  const rawCreate = '{"name":"Edge Billing","slug":"edge-billing","description":"Primary gateway","region":"fra","autoDeploy":true,"maxInstances":8,"webhookSecret":"whsec_live_benchmark_001"}';
  const pid = "550e8400-e29b-41d4-a716-446655440000";
  const ts = "2023-11-14T22:13:20Z";
  let acc = 0;
  for (let i = 0; i < iters; i++) {
    const c = decodeProjectCreateJs(rawCreate);
    const pj = {
      id: pid,
      name: c.name,
      slug: c.slug,
      description: c.description,
      region: c.region,
      autoDeploy: c.autoDeploy,
      maxInstances: c.maxInstances,
      createdAt: "2026-12-03T00:00:00Z",
      updatedAt: ts,
    };
    const encoded = JSON.stringify(pj);
    const dec = decodeProjectJsonJs(encoded);
    acc += encoded.length + dec.name.length;
  }
  return acc;
}

// ============================================================================
// Workload 2: Static `#http.api` Router Dispatch (`GET /projects/:id` + `POST /projects` + Auth)
// ============================================================================

function verifySessionAuthJs(req) {
  const auth = req.headers.get("authorization");
  if (auth !== "Bearer tok-projects-writer") {
    return { ok: false, status: 401 };
  }
  return { ok: true, user: { id: "user-ada", role: "admin" } };
}

function createStaticApiRouterJs() {
  const sampleId = "550e8400-e29b-41d4-a716-446655440000";
  const sampleSlug = "edge-app";
  const ts = "2023-11-14T22:13:20Z";

  return async function handleRequest(req) {
    const p = req.path;
    if (p === "/projects" || p === "/projects/") {
      if (req.method === "POST") {
        const auth = verifySessionAuthJs(req);
        if (!auth.ok) return { status: auth.status, body: '{"tag":"Unauthenticated"}' };
        if (auth.user.role !== "admin") return { status: 403, body: '{"tag":"Forbidden"}' };
        const body = decodeProjectCreateJs(req.body);
        const pub = {
          id: sampleId,
          name: body.name,
          slug: body.slug,
          description: body.description,
          region: body.region,
          autoDeploy: body.autoDeploy,
          maxInstances: body.maxInstances,
          createdAt: "2026-12-03T00:00:00Z",
          updatedAt: ts,
        };
        return { status: 201, body: JSON.stringify(pub) };
      }
      return { status: 405, body: '{"error":"method_not_allowed"}' };
    }
    if (p.startsWith("/projects/")) {
      const id = p.slice(10);
      if (req.method === "GET" && id.indexOf("/") === -1) {
        if (!UUID_V4_RE.test(id)) return { status: 400, body: '{"error":"validation_failed"}' };
        const pub = {
          id,
          name: "Edge",
          slug: sampleSlug,
          description: null,
          region: "iad",
          autoDeploy: true,
          maxInstances: 1,
          createdAt: "2026-12-03T00:00:00Z",
          updatedAt: ts,
        };
        return { status: 200, body: JSON.stringify(pub) };
      }
      return { status: 405, body: '{"error":"method_not_allowed"}' };
    }
    return { status: 404, body: '{"error":"not_found"}' };
  };
}

export async function benchHttpRouterBaselineJs(iters) {
  const dispatch = createStaticApiRouterJs();
  const getReq = {
    method: "GET",
    path: "/projects/550e8400-e29b-41d4-a716-446655440000",
    headers: new Map(),
    body: "",
  };
  const postHeaders = new Map([["authorization", "Bearer tok-projects-writer"]]);
  const postReq = {
    method: "POST",
    path: "/projects",
    headers: postHeaders,
    body: '{"name":"Edge","slug":"edge-app","region":"iad","autoDeploy":true,"webhookSecret":"whsec_bench_0001"}',
  };
  let acc = 0;
  for (let i = 0; i < iters; i++) {
    const r1 = await dispatch(getReq);
    const r2 = await dispatch(postReq);
    acc += r1.status + r1.body.length + r2.status + r2.body.length;
  }
  return acc;
}

// ============================================================================
// Workload 3: Unified `#rpc.service` Frame Encode/Decode + `IdempotencyStore` Hit
// ============================================================================

export function benchDurableBaselineJs(iters) {
  const kv = new Map();
  const key = "idem-bench-001";
  const prefix = "__exp_idem:";
  const nowMs = 1_700_000_000_000;
  const payloadJson = '{"id":"550e8400-e29b-41d4-a716-446655440000","slug":"edge-billing"}';
  kv.set(
    prefix + key,
    `{"k":${JSON.stringify(key)},"st":"committed","r":${payloadJson},"c":${nowMs},"e":${nowMs + 300000}}`,
  );

  let acc = 0;
  for (let i = 0; i < iters; i++) {
    // Encode + decode unified `#rpc.service` RpcFrame.Data
    const encoded = `{"k":"d","p":${payloadJson}}`;
    const frame = JSON.parse(encoded);
    const valStr = frame.k === "d" ? JSON.stringify(frame.p) : "";

    // IdempotencyStore lookup + decode + TTL check
    const rawRec = kv.get(prefix + key);
    let hitLen = 0;
    if (rawRec !== undefined) {
      const rec = JSON.parse(rawRec);
      if (rec.e > nowMs + 1000) {
        hitLen = JSON.stringify(rec.r).length;
      }
    }
    acc += valStr.length + hitLen;
  }
  return acc;
}

// ============================================================================
// Workload 4: UI Kit Headless Dialog + Select Update Cycle
// ============================================================================

export function benchUiKitBaselineJs(cycles) {
  const options = ["iad", "fra", "sin", "lhr", "nrt"];
  const dlg = { open: false, payload: null, phase: "closed", presented: false, focused: null };
  const sel = {
    open: false,
    phase: "closed",
    presented: false,
    selected: "iad",
    highlightedIdx: 0,
    placement: null,
  };

  let acc = 0;
  for (let i = 0; i < cycles; i++) {
    // Open dialog
    dlg.payload = "create";
    dlg.open = true;
    dlg.phase = "entering";
    dlg.presented = true;
    dlg.focused = "bench-dlg-content";

    // Open select & compute placement
    sel.open = true;
    sel.phase = "entering";
    sel.presented = true;
    sel.placement = { x: 20, y: 80, side: "bottom" };
    sel.highlightedIdx = options.indexOf(sel.selected);
    if (sel.highlightedIdx < 0) sel.highlightedIdx = 0;

    // Highlight next x2
    sel.highlightedIdx = (sel.highlightedIdx + 1) % options.length;
    sel.highlightedIdx = (sel.highlightedIdx + 1) % options.length;

    // Commit highlighted value & close select
    const val = options[sel.highlightedIdx];
    sel.selected = val;
    sel.open = false;
    sel.phase = "closed";
    sel.presented = false;
    dlg.focused = "bench-sel-trigger";
    acc += val.length;

    // Close dialog
    dlg.open = false;
    dlg.phase = "closed";
    dlg.presented = false;
    dlg.focused = "bench-dlg-trigger";
    if (!dlg.open) acc += 1;
  }
  return acc;
}
