// Optimized hand-written ES2022 JS baselines for the 4 full-stack workloads.
// Each baseline performs the exact same semantic work & validation as the compiled EXP workload
// and returns the exact same checksum so V8 cannot dead-code-eliminate any step.

// ============================================================================
// Workload 1: Schema Decode + Validate + Encode (ProjectCreate & ProjectJson)
// ============================================================================

const SLUG_RE = /^[a-z0-9-]{3,40}$/;
const UUID_V4_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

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
  const region = obj.region !== undefined ? obj.region : "iad";
  if (typeof region !== "string") {
    throw new Error("invalid region");
  }
  const autoDeploy = obj.autoDeploy !== undefined ? obj.autoDeploy : true;
  if (typeof autoDeploy !== "boolean") {
    throw new Error("invalid autoDeploy");
  }
  const webhookSecret = obj.webhookSecret;
  if (typeof webhookSecret !== "string" || webhookSecret.length < 8) {
    throw new Error("invalid webhookSecret");
  }
  return { name, slug, region, autoDeploy, webhookSecret };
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
  const region = obj.region !== undefined ? obj.region : "iad";
  if (typeof region !== "string") {
    throw new Error("invalid region");
  }
  const autoDeploy = obj.autoDeploy !== undefined ? obj.autoDeploy : true;
  if (typeof autoDeploy !== "boolean") {
    throw new Error("invalid autoDeploy");
  }
  const createdAt = obj.createdAt;
  if (typeof createdAt !== "string") {
    throw new Error("invalid createdAt");
  }
  return { id, name, slug, region, autoDeploy, createdAt };
}

export function benchSchemaBaselineJs(iters) {
  const rawCreate = '{"name":"Edge Billing","slug":"edge-billing","region":"fra","autoDeploy":true,"webhookSecret":"whsec_live_benchmark_001"}';
  const pid = "550e8400-e29b-41d4-a716-446655440000";
  let acc = 0;
  for (let i = 0; i < iters; i++) {
    const c = decodeProjectCreateJs(rawCreate);
    const pj = {
      id: pid,
      name: c.name,
      slug: c.slug,
      region: c.region,
      autoDeploy: c.autoDeploy,
      createdAt: "2026-12-03T00:00:00Z",
    };
    const encoded = JSON.stringify(pj);
    const dec = decodeProjectJsonJs(encoded);
    acc += encoded.length + dec.name.length;
  }
  return acc;
}

// ============================================================================
// Workload 2: HTTP Router Dispatch (GET /projects/{id} + POST /projects + AuthGuard)
// ============================================================================

function verifyBearerJs(req, requiredScopes) {
  const auth = req.headers.get("authorization");
  if (!auth || auth.length < 7 || auth.slice(0, 7).toLowerCase() !== "bearer ") {
    return { ok: false, status: 401 };
  }
  const tok = auth.slice(7).trim();
  if (tok !== "tok-projects-writer") {
    return { ok: false, status: 401 };
  }
  const principal = {
    subject: "user-ada",
    roles: ["admin"],
    scopes: ["projects:read", "projects:write"],
  };
  for (let i = 0; i < requiredScopes.length; i++) {
    if (!principal.scopes.includes(requiredScopes[i])) {
      return { ok: false, status: 403 };
    }
  }
  return { ok: true, principal };
}

function createRouterBaselineJs() {
  const routes = [
    {
      method: "GET",
      segments: ["projects", "{id}"],
      handler(req, params) {
        return {
          status: 200,
          body: `{"id":${JSON.stringify(params.id)},"ok":true}`,
        };
      },
    },
    {
      method: "POST",
      segments: ["projects"],
      handler(req) {
        const auth = verifyBearerJs(req, ["projects:write"]);
        if (!auth.ok) {
          return { status: auth.status, body: '{"error":"unauthorized"}' };
        }
        return {
          status: 201,
          body: `{"by":${JSON.stringify(auth.principal.subject)},"bytes":${req.body.length}}`,
        };
      },
    },
  ];

  return function handleRequest(req) {
    const path = req.path;
    const parts = path.split("/").filter(Boolean);
    for (let i = 0; i < routes.length; i++) {
      const r = routes[i];
      if (r.method !== req.method || r.segments.length !== parts.length) continue;
      let matched = true;
      const params = {};
      for (let j = 0; j < parts.length; j++) {
        const seg = r.segments[j];
        if (seg.charCodeAt(0) === 123 && seg.charCodeAt(seg.length - 1) === 125) {
          params[seg.slice(1, -1)] = parts[j];
        } else if (seg !== parts[j]) {
          matched = false;
          break;
        }
      }
      if (matched) return r.handler(req, params);
    }
    return { status: 404, body: '{"error":"not_found"}' };
  };
}

export function benchHttpRouterBaselineJs(iters) {
  const dispatch = createRouterBaselineJs();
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
    body: '{"name":"Edge","slug":"edge-app"}',
  };
  let acc = 0;
  for (let i = 0; i < iters; i++) {
    const r1 = dispatch(getReq);
    const r2 = dispatch(postReq);
    acc += r1.status + r1.body.length + r2.status + r2.body.length;
  }
  return acc;
}

// ============================================================================
// Workload 3: Durable Object RPC Envelope Wrap/Unwrap + IdempotencyStore Hit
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
    // Wrap + unwrap RPC envelope
    const wrapped = `{"ok":true,"v":${payloadJson}}`;
    const env = JSON.parse(wrapped);
    const valStr = env.ok ? JSON.stringify(env.v) : "";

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
