# Exp Macro Performance Budgets and Benchmark Methodology

**Status:** Draft for Project Owner Review  
**Companion Documents:** `MACROS.md`, `MACRO_ARCHITECTURE.md`, `MACRO_EXAMPLES.md`, `SCOPE_PROPOSAL.md`, `MACRO_IMPLEMENTATION_PLAN.md`

Exp's performance philosophy (`EXP_STYLE.md §§1, 2, 14`) applies equally to the macro compiler infrastructure and to macro-generated application code: **beating existing frameworks is not evidence of optimality**. Every gated metric states an estimated floor set by hand-written platform code and hardware, and progress is measured by `actual / floor` alongside direct inspection of emitted code.

---

## 1. Performance Budgets (`M1`–`M12`)

The budgets below extend `EXP_STYLE.md §2` (`B1`–`B20`) and `benchmarks/floors.json` without relaxing any existing budget.

### 1.1 Compiler and Macro-Host Budgets

| ID | Metric | Estimated Floor | Budget | Enforcement Tier |
|---|---|---:|---:|---|
| **M1** | Overhead on modules that invoke zero macros (time, AST bytes, compiler heap allocs) | `0` | `0 B` AST side table, `0` Wasm ops, `B1`–`B10` unchanged | Local / PR / Merge Queue (counters) |
| **M2** | Macro infrastructure or Odin runtime bytes emitted into compiled app output | `0 B` | `0 B` | Every change (emitted-code check) |
| **M3** | Cold Wasm32 macro decode/validate (80 KB module) + per-call instance reset | `0.15 ms` / `1 µs` | `≤ 1.0 ms` decode, `≤ 20 µs` reset | Continuous & Perf PRs |
| **M4** | Single cold macro invocation latency (Syntax `#derive` / Semantic `#ui.component`) | `0.03 ms` / `0.15 ms` | `≤ 0.30 ms` derive, `≤ 1.50 ms` UI component | Continuous & Perf PRs |
| **M5** | Incremental cache-hit check on unchanged macro invocation (including comment/whitespace edits elsewhere in file) | `< 1 µs`, `0` Wasm ops | `≤ 5 µs`, `0` Wasm ops (`B9 ≤ 5 ms`, `B10 ≤ 2 ms` preserved) | Merge Queue (counters) & Continuous |
| **M6** | Long-lived `exp lsp` memory with loaded Wasm macro modules after 200 edits + 10 s idle | `1.00×` steady | `≤ 1.25×` pre-peak steady state (`B12` preserved, pages decommitted) | Merge Queue (`200-edit` test) |
| **M7** | Stripped release `exp` binary delta from `src/wasm_vm/` + `src/macro_host/` | `~120 KB` | `≤ 250 KB` delta; total stripped `exp` stays `≤ 4 MB` (`B14`) | Merge Queue & Release |

### 1.2 Emitted Application Budgets (Primary Validation Target: Macro-Compiled EXP UI on Web)

Measured against the repository's existing pinned Chromium harness (`benchmarks/web/run_web_bench.mjs`, 10-round balanced Latin square) where current baselines are:
- Optimized Vanilla JS: `1.000×` DOM GeoMean, `2,653 B` min / `1,327 B` gz, `2.16 MB (+0.18)` heap @ 1k rows
- Hand-written Exp (`benchmarks/web/apps/exp_bench.exp`): `0.973×` DOM GeoMean, `15,910 B` min / `6,288 B` gz, `3.01 MB (+0.82)` heap @ 1k rows
- Svelte 5.60.0 (runes): `0.993×` DOM GeoMean, `70,516 B` min / `26,486 B` gz, `3.87 MB (+1.26)` heap @ 1k rows
- SolidJS 1.9.20: `1.013×` DOM GeoMean, `17,222 B` min / `7,076 B` gz, `3.44 MB (+1.24)` heap @ 1k rows
- Effect UI 4.2.0 (`h.lazy` + production conditions): `1.043×` DOM GeoMean, `247,015 B` min / `86,543 B` gz, `4.84 MB (+1.56)` heap @ 1k rows

| ID | Metric (Macro-Compiled EXP UI vs Baselines) | Estimated Floor | Budget | Why Floor Is Reachable |
|---|---|---:|---:|---|
| **M8** | Keyed 1k/10k Table DOM GeoMean vs Optimized Vanilla JS | `0.95×` | `≤ 1.00×` (must match or beat hand-written `exp_bench.exp`, Svelte 5, SolidJS, Effect UI) | Macro emits hoisted `<template>`, `cloneNode(true)`, direct child pointer walks, O(1) selector, O(1) delegated click listener, O(N log N) LIS reconciler |
| **M9** | Local non-escaping signal update (`Counter` / 10k fine-grained text updates) vs Vanilla JS | `1.00×`, `0` allocs | `≤ 1.03×` wall time, `0` Signal/Effect heap allocs | Escape analysis (`Esc_Node_Id`) erases non-escaping local `ui.signal` to raw local variables + direct `txt.data = ...` writes |
| **M10** | Service-signal cross-component update (`CartStore` / `ThemeService` via `handle ... with`) vs global-variable Vanilla JS | `1.00×`, `0` context lookups | `≤ 1.05×` wall time, `0` runtime context lookups, `0` WeakMap/tree walks | Compile-time `handle` capability passing + Phase 2A subscription hoisting wires service signals directly to DOM leaf slots |
| **M11** | Emitted production gzipped bundle & heap delta @ 1k rows | `~550 B` gz (Counter) / `~5.8 KB` gz (Table) | `≤ 1.0 KB` gz (Counter), `≤ 6.5 KB` gz (Keyed Table), heap delta `≤ 0.85 MB` @ 1k rows | Zero reactive runtime imported for erased local signals; compact tree-shaken LIS reconciler for keyed tables |
| **M12** | Macro-specialized SSR (`handle ... with SsrRenderer, StaticStore`) vs hand-written JS template-literal string builder | `1.00×` | `≤ 1.05×` wall time, `0` DOM calls, `0` Signal/Effect allocations | Phase 3 handler specialization lowers directly to linear string-buffer concatenation |

---

## 2. Benchmark Suite Design

A single benchmark (such as the classic 1,000-row table) can hide weaknesses in component startup, nested trees, conditional toggling, service propagation, or GC churn. The EXP UI web proof of concept must be benchmarked across **eight orthogonal workload categories** against **Optimized Vanilla JS**, **SolidJS 1.9.20**, **Svelte 5.60.0**, and **Effect UI 4.2.0** (plus hand-written `exp_bench.exp` to measure the exact **portability tax = macro-compiled / hand-written**, targeting `≤ 1.02×`!).

| Suite | Workload | What It Stresses | Primary Metrics |
|---|---|---|---|
| **W1: Static Tree** | Mount & unmount 500 static nested cards (headers, icons, text, links, ARIA attrs) | `<template>` hoisting, `cloneNode(true)`, zero reactive overhead when no signals exist | Mount ms, unmount ms, heap delta, emitted bytes |
| **W2: Local Fine-Grained Updates** | 10,000 updates to independent local signals inside mounted components | Escape-analysis signal erasure (`M9`), zero wrapper allocation, direct `Text.data` mutation | Update ms, JS heap allocs, GC pause count |
| **W3: Signals in Services** | 20-level deep component tree consuming 3 services (`AuthStore`, `CartStore`, `ThemeService`) via `handle ... with`; mutate 1 service signal 1,000× | Zero context tree walk (`M10`), hoisted direct service subscriptions, fine-grained leaf updates across deep trees | Update ms, mount ms, heap allocs, zero ancestor re-renders |
| **W4: Keyed Data Table (js-framework-benchmark parity)** | Create 1k, replace 1k, partial update 1/10th, select row, swap 1↔998, remove row, create 10k, append 1k, clear | Template cloning, O(1) selector compilation, O(1) auto-delegated click handler, O(N log N) LIS keyed reconciliation (`M8`) | GeoMean vs Vanilla, per-op median ms, DOM mutation count |
| **W5: Conditional & Dynamic Switching** | Toggle `if`/`match` branches 1,000× (including nested components with affine `defer`/listener cleanup) | Branch mount/dispose cost, leak-free listener teardown, zero detached DOM node retention | Toggle ms, post-unmount retained heap (DevTools heap snapshot) |
| **W6: Reactive Diamond (10k)** | 10,000 glitch-free diamond updates (`s -> a, b -> c -> sink`) both local and across service boundaries | Glitch freedom, push-pull scheduling, batching, zero intermediate allocations | Wall time ms, recomputation count (must equal exact 10,000) |
| **W7: Mount/Unmount Churn & GC Pressure** | Mount and destroy 200 dynamic component subtrees × 50 cycles | Closure/object allocation rate, V8 minor/major GC time, deterministic `dispose` cleanup, memory return to baseline | Total ms, V8 GC ms (`--trace-gc` / CDP metrics), retained MB |
| **W8: Concurrent SSR Throughput** | Render 1,000 isolated requests concurrently with distinct `StaticCartStore(req)` data (Node V8 + Bun JSC) | Phase 3 static-handler SSR specialization (`M12`), zero cross-request state leaks, zero Signal/DOM allocs | Req/s, wall ms vs hand-written JS template strings, alloc bytes/req |
| **W9: Compiler & Edit-Loop Overhead** | Cold compile + incremental body edit + no-op rebuild on 100-component (20k LOC) & 50k-LOC workspaces | Wasm decode, macro execution fuel, span-insensitive cache hits, early cutoff (`M3`–`M6`, `B8`–`B10`) | Cold ms, p99 edit ms, no-op ms, Wasm ops counter, peak RSS |

---

## 3. Direct Code-Inspection Audit Protocol

> "Inspect generated code directly. A passing benchmark does not establish optimality."

Every milestone in `MACRO_IMPLEMENTATION_PLAN.md` runs automated **emitted-code structural assertions** (`EXP_STYLE.md §18`) PLUS human review of the raw emitted JS/C99 for canonical workloads:

### 3.1 Zero-Abstraction-Tax Elimination Checklist

Where statically provable, EXP UI macros MUST eliminate every category below before target emission (verified directly on emitted JS and C99, not assumed from benchmark scores):
- **0 temporary property records** (`DivProps`, `ButtonProps`, `TextProps`, `Style` objects never allocated on static/specialized paths).
- **0 component wrapper objects** (components lower directly to mount/render functions or inlined subtrees).
- **0 children arrays or `children` closure allocations** (nested `children: do ... end` subtrees flatten statically into target operations / `<template>` strings).
- **0 callback allocations** where inlined or statically folded (e.g. static `children: => "Decrement"` baked into template text; delegated list clicks hoisted to ONE listener).
- **0 generic runtime dispatch / `UiContent` trait dictionaries / `Ui` effect handler hops** on macro-compiled components.
- **0 redundant reactive subscriptions** (escape-proven local signals erased; per-region `if`/`for`/text dependency partitioning).
- **0 intermediate VNode/VDOM/CSS representations** in hot paths on Web, SSR, Aether C99, iOS, or Android.

1. **Counter (`W2`) emitted-JS checklist:**
   - Exactly ONE module-level `/*#__PURE__*/` `<template>` string; zero `document.createElement` calls during mount.
   - ZERO imports from `reactive.exp` (`createSignal`, `createRenderEffect`, `ReactiveNode` absent from bundle).
   - ZERO `$add64` / `BigInt` calls in button click updates where range analysis proves safe integers (or explicit wrapping).
   - ZERO per-click object allocations (`{}` / `[]` / closures inside click handler).
2. **Signals-in-Services (`W3`) emitted-JS checklist:**
   - ZERO context maps (`new Map`, `WeakMap`, `getContext`, owner-parent loops).
   - Service capabilities passed directly as plain JS function parameters (`CartHeader(themeSvc, cartStore)`).
   - Service signal references hoisted ONCE above leaf update bindings (never re-invoking `cartStore.items()` inside updates).
3. **Keyed Table (`W4`) emitted-JS checklist:**
   - ONE delegated click listener on `<tbody>` (zero `addEventListener` calls per `<tr>`).
   - Exact O(1) selection swap touching only `prevRow` and `nextRow` (verified by a Chromium `MutationObserver` DOM-mutation counter oracle!).
   - Monomorphic JS object shapes (zero `$tag` on single-constructor `mut` structs, identical property insertion order everywhere).
4. **SSR (`W8`) emitted-JS checklist:**
   - ZERO references to `document`, `createTemplate`, `ReactiveNode`, `Signal`, or `addEventListener` in the SSR bundle.
5. **Aether (`ui=aether`, C99 backend) emitted-C checklist:**
   - ZERO HTML strings, ZERO heap `malloc` inside frame update callbacks, direct C struct/arena calls.

---

## 4. Measurement Discipline and Anti-Gaming Rules

All macro and UI benchmarks strictly follow `EXP_STYLE.md §§14, 18` and the existing `benchmarks/web/run_web_bench.mjs` discipline:

1. **Pinned runtimes and balanced ordering:** Pinned Chromium (Playwright), Node `v24.22.1` (V8), and Bun `1.3.14` (JSC). Web benchmarks execute a **10-round balanced Latin square** (every framework runs in every slot order equally to eliminate thermal/CPU drift) with explicit warmup before timing.
2. **Fair production configuration for every competitor:** Every framework compiles in its optimal production mode (`conditions: ["browser", "production", "import"]`, SolidJS `babel-preset-solid`, Svelte 5 `runes: true`, Effect UI `h.lazy` + `devOff`/`hotOff`, esbuild minification).
3. **Strict DOM & state oracles:** Every benchmark round asserts exact DOM structure, exact text content, exact row identity (`tr_1 === tr_998` after swap — catching fake non-keyed tricks), exact selection classes, and exact DOM mutation counts via `MutationObserver`.
4. **No benchmark-specific overfitting:** The `#ui.component` macro must optimize **general language patterns** (escape-proven local signals, static template extraction, `sig.get() == key` O(1) selector recognition, delegated standard bubbling events inside keyed loops, static-handler SSR specialization) — never pattern-matching benchmark identifiers (`BenchRow`, `tbody`, `runlots`) or hardcoded HTML templates.
5. **Deterministic counters gate CI; statistical runs gate Continuous/Release:** Local, PR, and Merge Queue suites assert on exact zero-jitter counters (`macro_invocations`, `macro_cache_hits`, `macro_wasm_fuel_used`, `emitted_js_bytes`, `emitted_runtime_helpers`, DOM mutation counts, allocation counts). Statistical wall-time runs gate under `B16` (`> 3%` regression with non-overlapping 10-run ranges fails).
6. **Performance debt ledger:** Any gap between `actual` and `floor` is logged with its root cause (e.g., V8 IC polymorphism, Wasm interpreter dispatch overhead, text-node allocation) so optimization effort always targets the largest real bottleneck.
