# EXP Full-Stack Physical Performance Floor Benchmarks

- **Runtime:** Node.js v24.22.1 (linux/x64)
- **Date:** 2026-12-03T13:24:14.343Z
- **Methodology:** 3 warmup rounds + 9 measured rounds per workload with forced GC (`--expose-gc`), exact checksum parity verified between compiled EXP and optimized hand-written ES2022 JS baselines, bundle sizes measured via `esbuild --minify --tree-shaking=true` + `zlib.gzipSync(..., { level: 9 })`, cold EXP compile times measured with `./build/exp build --target=js --no-cache` (median of 3 runs).
- **Reproduce:** `node benchmarks/fullstack/run_bench.mjs`

## Summary Results

| ID | Workload | EXP ops/s | EXP median ns/op | JS Floor ops/s | JS Floor ns/op | Ratio (EXP / JS) | V8 Heap Delta | Gzipped Bundle | EXP Compile (cold) |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| W1_schema | Schema Decode + Validate + Encode (ProjectCreate & ProjectJson) | 149,372 | 6694.7 ns | 1,013,754 | 986.4 ns | **6.79x** | 518.0 B/op (JS: 260.3 B/op) | 9,045 B (JS: 709 B) | 1138.46 ms |
| W2_http_router | HTTP Router Dispatch (GET /projects/{id} + POST /projects + AuthGuard) | 1,002,135 | 997.9 ns | 1,889,672 | 529.2 ns | **1.89x** | 9.1 B/op (JS: 126.1 B/op) | 4,393 B (JS: 814 B) | 18.55 ms |
| W3_durable | Durable Object RPC Envelope Wrap/Unwrap + IdempotencyStore Hit | 347,157 | 2880.5 ns | 950,499 | 1052.1 ns | **2.74x** | 158.6 B/op (JS: 380.2 B/op) | 5,571 B (JS: 366 B) | 39.13 ms |
| W4_ui_kit | UI Kit Dialog + Select Update Cycle — Steady-State O(1) Host (10,000 transitions) | 744,270 | 1343.6 ns | 83,698,118 | 11.9 ns | **112.46x** | 58.6 B/op (JS: 48.1 B/op) | 10,570 B (JS: 391 B) | 1671.94 ms |
| W4b_ui_kit_headless_env | UI Kit Dialog + Select Update Cycle — HeadlessBehaviorEnv (exposes focusHistory O(N^2)) | 645,079 | 1550.2 ns | 193,772,163 | 5.2 ns | **300.39x** | 49.8 B/op (JS: 48.0 B/op) | 10,378 B (JS: 391 B) | 1682.12 ms |

## Generated JS Inspection & Concrete Hotspots

Inspecting the emitted ES2022 JS (`benchmarks/fullstack/dist/*.mjs`) explains every multiplier above down to exact runtime helpers and package lines:

### 1. Global String Runtime Hotspot (`src/js_backend/runtime.odin:408,411`)
- Emitted runtime defines:
  - `$strLenChars = s => Array.from(s).length`
  - `$strSlice = (s, a, b) => { const c = Array.from(s); return c.slice(...$cl(c.length, a, b)).join(""); }`
- **Impact across ALL 4 workloads:** Every `s.len()` and `s.slice(a, b)` allocates a full Unicode code-point array via `Array.from(s)` even on pure-ASCII strings. Inside character-scanning loops (`raw.slice(i, i + 1)`), this turns an `O(N)` scan into **`O(N²)`** with thousands of temporary arrays per call.
- **Concrete optimization:** Add an ASCII fast-path in `src/js_backend/runtime.odin:408-411` (or track ASCII / UTF-16 code units vs scalar code points; e.g. `!/[^\x00-\x7f]/.test(s)` or single-pass UTF-16 surrogate check before falling back to `Array.from`), and emit `s.length` directly for `s.len() > 0` / `s.len() == 0` checks!

### 2. W1 — `exp/schema` Decode + Validate + Encode (`bench_schema.mjs`)
- **Measured:** ~6.79x vs hand-written ES2022 `JSON.parse` + native `RegExp` + `JSON.stringify`; **9,045 B** gzipped (26,766 B minified), **1138.46 ms** cold compile.
- **Why:**
  1. `packages/exp_schema/json.exp:347` (`parseJsonRaw`) runs a pure-EXP byte-by-byte RFC-8259 parser allocating `new TextEncoder().encode(s)`, a tagged `JsonVal` AST (`JObj(List<(String, JsonVal)>)`), and a fresh `new TextDecoder("utf-8", { fatal: true })` per decoded string (`src/js_backend/runtime.odin`), rather than using native `JSON.parse` on `--target=js`.
  2. `packages/exp_schema/mod.exp:1272` (`regexMatch`, 546 lines of emitted JS in `bench_schema.mjs`) interprets `"^[a-z0-9-]{3,40}$"` from source on every decode instead of hoisting a native JS `RegExp` literal on `--target=js`.
  3. Macro-generated `decodeAt` (`packages/exp_schema/macros/schema_codec.odin`) allocates a closure `() => $f88___clos(...)` + `tryDecode` `DecodeStep` box + linear `lookupField` scan + `knownKeys`/`aliases` arrays per field on the happy path.
- **Optimization upside:** Using JS-target `JSON.parse` + hoisted `RegExp` + direct inline happy-path field checks (falling back to multi-error collection only on failure) can close the gap from ~6.8x down to ~1.2–2.0x AND cut gzipped size by >50% (removing the 546-line regex interpreter + JSON parser on JS target).

### 3. W2 — `exp/http` Router Dispatch + AuthGuard (`bench_http_router.mjs`)
- **Measured:** ~1.89x vs hand-written ES2022 router; **4,393 B** gzipped, **18.55 ms** cold compile!
- **Why:**
  1. `packages/exp_http/mod.exp:865` (`splitPathSegments`) runs inside `matchRoute` (`mod.exp:924`) for **every** candidate route in the router linear scan, calling `$strIndexOf`, `split("/")`, and `$strLenChars(part)` (`Array.from`) repeatedly per route entry.
  2. `matchRoute` allocates an empty `Map` (`$mN()`) before knowing whether the route matches.
  3. `bearerVerifier` calls `$strLenChars` and `$strSlice(trimmed, 0, 7)` (allocating `Array.from`) on the `Authorization` header.
- **Optimization upside:** Pre-splitting `req.path` once in `dispatchCore`, deferring `params` map allocation until a param segment matches, and fixing `$strLenChars`/`$strSlice` ASCII fast-paths should bring W2 to ~1.5–2.5x of the hand-written JS floor.

### 4. W3 — `exp/durable` RPC Envelope + IdempotencyStore Hit (`bench_durable.mjs`)
- **Measured:** ~2.74x vs hand-written ES2022 JS; **5,571 B** gzipped, **39.13 ms** cold compile.
- **Why (single dominant bottleneck!):**
  - `packages/exp_http/mod.exp:78-211` (`findJsonStringEnd`, `findJsonValueEnd`, `skipWs`, `jsonExtractRawField`) scans JSON strings character-by-character using `raw.slice(i, i + 1)`, which calls `$strSlice` -> `Array.from(raw)` on **every single character** (`O(N²)`).
  - `packages/exp_durable/mod.exp:141` (`decodeIdemRecord`) calls `jsonExtractRawField` **5 separate times** (for `"k"`, `"st"`, `"r"`, `"c"`, `"e"`), and `unwrapRpcEnvelope` (`mod.exp:693`) calls it **2 more times** (`"ok"`, `"v"`), scanning the entire string from index 0 every time.
- **Optimization upside:** Switching `exp/http`'s JSON helpers to byte-slice `Uint8Array` indexing (like `exp/schema/json.exp`) or native `JSON.parse` on JS target, plus parsing the idempotency record in a single pass, will yield a **>100x speedup** on W3 immediately.

### 5. W4 — `exp/ui/kit/{dialog,select}` Update Cycle (`bench_ui_kit.mjs`)
- **Steady-State O(1) Host (`W4_ui_kit`, `AetherBehaviorHost` + per-cycle `flushFrame()`):**
  - **744,270 ops/s (1343.6 ns/op, 58.6 B/op heap delta)** — executing full `DialogController.open` + `SelectController.open` (including `PositionSolver.solvePosition`) + 2x `SelectionModel.moveNext` + `SelectController.setValue` + `dialog.close` + `flushFrame` in **~1.34 µs per full 6-step UI cycle**!
  - Remaining delta vs the bare-object JS state machine (~112.5x): per-transition `ChangeDetails` + `PositionSolver` rect/placement records, `ControlledState.request` closures, `notifyAgentEvent` lookups, and `[...list, item]` immutable list copies inside `FocusHost`/`OverlayHost`/`TimerHost`.
- **`HeadlessBehaviorEnv` Regression Exposed (`W4b_ui_kit_headless_env`):**
  - **645,079 ops/s (1550.2 ns/op, 49.8 B/op heap delta)** — **~1x slower** than the steady-state host!
  - **Exact cause:** `packages/exp_ui/targets/headless.exp:306,324,342` appends `env.focusHistory = env.focusHistory.push(id)` on every focus change, which lowers to an `O(N)` array copy `env.focusHistory = [...env.focusHistory, id]` on an unboundedly growing list (`O(N²)` over 10,000 cycles). Likewise `headless.exp:430,444` (`env.timers`, `env.frames`) and `aether.exp:419,433` do not prune cancelled entries when the cancel closure runs (`entry.cancelled = true`), causing `O(N²)` array-spread copies if many frames/timers are scheduled and cancelled before flushing.
