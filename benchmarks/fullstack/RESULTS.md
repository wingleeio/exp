# EXP Full-Stack Physical Performance Floor Benchmarks

- **Runtime:** Node.js v24.22.1 (linux/x64)
- **Date:** 2026-12-03T19:07:39.208Z
- **Methodology:** 3 warmup rounds + 9 measured rounds per workload with forced GC (`--expose-gc`), exact checksum parity verified between compiled EXP and optimized hand-written ES2022 JS baselines, bundle sizes measured via `esbuild --minify --tree-shaking=true` + `zlib.gzipSync(..., { level: 9 })`, cold EXP compile times measured with `./build/exp build --target=js --no-cache` (median of 3 runs).
- **Reproduce:** `node benchmarks/fullstack/run_bench.mjs`

## Summary Results

| ID | Workload | EXP ops/s | EXP median ns/op | JS Floor ops/s | JS Floor ns/op | Ratio (EXP / JS) | V8 Heap Delta | Gzipped Bundle | EXP Compile (cold) |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| W1_schema | Schema Decode + Validate + Encode (ProjectCreate & ProjectJson) | 309,562 | 3230.4 ns | 727,230 | 1375.1 ns | **2.35x** | 168.6 B/op (JS: 32.6 B/op) | 9,261 B (JS: 971 B) | 968.31 ms |
| W2_http_router | Static #http.api Router (projects.httpHandler: GET /projects/:id + POST /projects + Auth) | 264,613 | 3779.1 ns | 724,162 | 1380.9 ns | **2.74x** | 143.0 B/op (JS: 278.7 B/op) | 12,949 B (JS: 1,185 B) | 1216.37 ms |
| W3_durable | Unified #rpc.service Frame Encode/Decode + MemDoStorage IdempotencyStore Hit | 386,980 | 2584.1 ns | 1,125,892 | 888.2 ns | **2.91x** | 164.2 B/op (JS: 383.6 B/op) | 5,089 B (JS: 363 B) | 1703.69 ms |
| W4_ui_kit | UI Kit Dialog + Select Update Cycle — Steady-State O(1) Host (10,000 transitions) | 798,788 | 1251.9 ns | 53,493,099 | 18.7 ns | **66.97x** | 65.1 B/op (JS: 48.1 B/op) | 10,570 B (JS: 391 B) | 923.66 ms |
| W4b_ui_kit_headless_env | UI Kit Dialog + Select Update Cycle — HeadlessBehaviorEnv (10,000 transitions) | 714,925 | 1398.7 ns | 221,263,414 | 4.5 ns | **309.49x** | 47.8 B/op (JS: 48.0 B/op) | 10,378 B (JS: 391 B) | 954.61 ms |

## Architecture Notes (Post-FS1–FS4 Redesign)

- **W1 (`exp/schema` — FS1):** Exercises `ProjectCreate` & `ProjectJson` with `#schema.length(1, 40)`, `#schema.range(1, 100)`, `#schema.pattern`, `#schema.uuidV4`, `#schema.secret`, `#schema.alias`, and `schema.Instant` using FS1's JS fast-path codec (**309,562 ops/s**, **2.35x** vs hand-written `JSON.parse` + `RegExp` + `JSON.stringify`, **9,261 B** gzipped).
- **W2 (`#http.api` — FS2):** Benchmarks the AOT static generated router `projects.httpHandler` directly (replacing legacy dynamic `http.Router` + `http.AuthGuard`), including full `GET /projects/:id` UUIDv4 path validation, `POST /projects` bearer `Auth` handler + `ProjectCreate` body validation, and `ProjectPublic` serialization (**264,613 ops/s**, **2.74x** vs hand-written async ES2022 static router, **12,949 B** gzipped).
- **W3 (`#rpc.service` + `exp/durable` — FS3):** Benchmarks unified `rpc.encodeRpcFrame` / `rpc.decodeRpcFrame` (`RpcFrame.Data`) + `durable.MemDoStorage` + `durable.IdempotencyStore` lookup hit with TTL verification (**386,980 ops/s**, **2.91x** vs hand-written ES2022 JS, **5,089 B** gzipped).
- **W4 & W4b (`exp/ui/kit/{dialog,select}`):** Benchmarks 10,000 full 6-step headless Dialog + Select open/position/highlight/commit/close cycles under both `AetherBehaviorHost` (**798,788 ops/s**, **1251.9 ns/op**) and `HeadlessBehaviorEnv` (**714,925 ops/s**, **1398.7 ns/op**).
