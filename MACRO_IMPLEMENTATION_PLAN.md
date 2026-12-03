# Phased Implementation Plan: Odin-Powered Compile-Time Macros & EXP UI

**Status:** Revised Draft for Project Owner Review — **Further implementation is paused until owner reviews and approves `DESIGN_REVISION_PROPOSAL.md` (and decisions D1–D4).**

Each phase below has concrete file targets, deterministic correctness gates, negative/adversarial tests, and quantitative performance acceptance criteria aligned with `DEVELOPMENT.md` and `EXP_STYLE.md`. A phase does not start until the previous phase passes all acceptance criteria cleanly.

---

## Phase Overview

| Phase | Milestone | Risk Tier (`DEVELOPMENT.md`) | Core Outcome |
|---|---|---|---|
| **P0** | Macro Surface Syntax, Hygiene Cold Tables & `#macro(...)` Declarations *(done)* | Tier 1 | Full macro syntax parses, formats, and typechecks macro args; `0` overhead on non-macro code |
| **P0.5** | First-Class Record Invocation (`callee { ... }`), Standalone `do ... end` & Field-Sensitive Record Escape *(new)* | Tier 2 | `Button { ... }`, `onClick: do ... end`, generic named-record fix (**F4**), field-sensitive escape (**F3**), `exp fmt`, general-purpose tests |
| **P1** | Pure-Odin Wasm32 Sandbox VM (`src/wasm_vm/`) & `exp_macro_abi_v1` *(done)* | Tier 2 | Verified, fuel-metered, memory-capped Wasm32 executor in pure Odin (`≤ 250 KB` stripped) |
| **P2** | Versioned Odin Macro SDK (`sdk/odin/exp_macro/`) + Native Test Harness *(done)* | Tier 1 | External Odin macros build to `.wasm`, run unit tests natively via `odin test`, and pass `exp expand` |
| **P3** | Phase 1 Syntax Expansion Engine (`#derive`, `#attr`, `#item!`, `#expr!`) | Tier 2 | Deterministic pre-sema expansion, hygiene, span provenance, recursion limits, Source Maps |
| **P4** | Phase 2 Semantic Expansion & Validation (`2A` Rechecking + `2B` Lint/Fixes) | Tier 2 | Full read-only Sema query bridge, SCC signature-aware rechecking, cycle detection, `exp fix` edits |
| **P5** | Phase 3 Specialization, Security Manifest & Incremental Caching | Tier 2 | Call-site & `Handle_Plan` specialization, `exp.toml`/`exp.macros.lock`, `Workspace`/LSP/MCP/`.d.mts` |
| **P6** | External EXP UI Package (`packages/exp_ui/` — Web DOM, SSR, Aether C99, AI Debug) | Tier 1 | Record-based UI (`ui.div { ... }`, `effect Ui` + `UiContent`, Signals in Services, compile-time styles, AI `Locator`/`TestHost`) |
| **P7** | Adversarial Audit, Differential Fuzzing & Head-to-Head Benchmarks | Tier 1 | Full `W1`–`W9` benchmarks vs Vanilla JS / SolidJS / Svelte 5 / Effect UI, emitted-code audit, `M1`–`M12` gate |

---

## Detailed Milestones & Acceptance Criteria

### P0 — Surface Syntax, Cold Provenance Tables & `#macro(...)` Declarations
**Files touched:** `src/base/{ids,diag,counters}.odin`, `src/ast/{kinds,pool}.odin`, `src/parser/{decl,expr}.odin`, `src/fmt/`, `src/sema/{sema,resolve}.odin`, `LANGUAGE.md`
- **Deliverables:**
  - Parse qualified `#mod.attr(args)`, `#derive(mod.A, mod.B(opt: val))`, member attributes on fields/ctors/effect ops/trait sigs, and freestanding `#mod.macro!(args) do ... end`.
  - Parse and register `#macro(...)` bodyless `fn` declarations (`Macro_Def`) with typed argument validation and `E0070` runtime-call rejection.
  - Add optional cold side tables (`macro_origins`, `syntax_ctxs`) to `Ast_Module` (allocated only when `expansion_count > 0`).
  - Support canonical `exp fmt` formatting for all new syntax forms without running macros.
- **Correctness Acceptance:**
  - All existing `T0`-vs-JS differential, C99, LSP, and browser tests pass 100% unchanged.
  - Parser boundary & malformed-input tests for dotted attrs, member attrs, `#path!(...)` top-level vs expression disambiguation, and `exp fmt` idempotence.
  - Negative tests: `E0070` (calling macro as value), `E0079` (invalid target), `E0038` (wrong macro argument type), unconsumed member attributes (`E0019`).
- **Performance Acceptance:**
  - `M1`: Counting-allocator test confirms `0` extra bytes allocated on non-macro modules; `B8`, `B9`, `B10` unchanged within noise.

---

### P1 — Pure-Odin Wasm32 Sandbox VM & `exp_macro_abi_v1`
*(Note: If owner selects Option 2 in `SCOPE_PROPOSAL.md`, P1 builds the isolated native subprocess host over the identical `exp_macro_abi_v1` codec instead.)*
**Files created:** `src/wasm_vm/{module,vm,memory,wasm_vm_test}.odin`, `src/macro_host/{abi,policy,host}.odin`
- **Deliverables:**
  - Pure-Odin Wasm32 binary decoder, structural/type validator, explicit-stack interpreter (zero host recursion, `EXP_STYLE.md §7.2`), supporting Wasm 1.0 + `sign-ext` + `bulk-memory` + `nontrapping-fptoint` + `mutable-globals`.
  - Deterministic instruction fuel metering (`E0071`), `Virtual_Arena`-backed linear memory with strict cap and OS page decommit (`EXP_STYLE.md §4.4`, `B12`), and zero ambient host imports.
  - Versioned `exp_macro_abi_v1` binary encoder/decoder and host-import dispatcher.
- **Correctness Acceptance:**
  - Passes official Wasm32 MVP + bulk-memory/sign-ext core test vectors (arithmetic, control flow, tables, indirect calls, memory bounds, NaN canonicalization).
  - Real Odin `-target:freestanding_wasm32` smoke module compiles and executes end-to-end inside `src/wasm_vm/`.
  - Adversarial VM tests: infinite loop traps cleanly on `E0071`, OOB load/store traps on `E0077`, `memory.grow` past cap traps cleanly, malformed/truncated `.wasm` rejected cleanly with zero panics or leaks (verified under counting allocator + failure injection).
- **Performance Acceptance:**
  - `M3`: 80 KB `.wasm` decode+validate `≤ 1.0 ms`; pooled linear-memory reset `≤ 20 µs`.
  - `M7`: Stripped release binary delta `≤ 250 KB`; total `exp` binary `≤ 4 MB` (`B14`).

---

### P2 — Versioned Odin Macro SDK (`sdk/odin/exp_macro/`) & CLI Ergonomics
**Files created:** `sdk/odin/exp_macro/{abi,ast,sema,target,diag,caps,entry}.odin`, `sdk/odin/exp_macro/testing/harness.odin`  
**Files touched:** `src/driver/cli.odin`
- **Deliverables:**
  - Stable Odin Macro SDK targeting both `-target:freestanding_wasm32` and native `odin test` over `exp_macro_abi_v1`.
  - Typed read-only AST views, hygienic AST constructors (`ident_hygienic`, `ident_call_site`, `ref_self_module`), checked quasiquotation (`quote_expr`, `quote_decls` via `host_parse_exp_fragment`), diagnostic + `Text_Edit` builder.
  - CLI commands: `exp macro build <dir>` (builds `.wasm` + updates SHA-256 in `exp.macros.lock`) and `exp expand <file.exp>` (prints canonical `exp fmt` output of expanded code).
- **Correctness Acceptance:**
  - Sample external macro package compiles cleanly outside the `exp` repo using only `sdk/odin/exp_macro/` (zero imports from `src/`).
  - Native `odin test` harness tests macro AST transforms and diagnostics without spawning `exp`.
  - ABI version mismatch rejected cleanly (`E0077`).
- **Performance Acceptance:**
  - `exp macro build` builds a typical 500-LOC Odin macro package to `< 100 KB` `.wasm` in `< 1 s`.

---

### P3 — Phase 1 Syntax Expansion Engine & Hygiene
**Files created:** `src/macro_host/expand_syntax.odin`  
**Files touched:** `src/sema/resolve.odin`, `src/driver/session.odin`, `src/js_backend/sourcemap.odin`
- **Deliverables:**
  - Deterministic source-order Phase 1 worklist for `#derive`, syntax `#attr`, `#item!`, and `#expr!`.
  - Mixed-site hygiene (`Def_Site` vs `Call_Site` + automatic hygienic defining-module imports) wired into `src/sema/resolve.odin` with zero overhead when `ctx == 0`.
  - Hard bounds (`MAX_MACRO_EXPANSION_DEPTH = 32`, `MAX_MACRO_TOTAL_EXPANSIONS_PER_MODULE = 4096`, `MAX_MACRO_EMITTED_NODES = 65_536`).
  - Provenance span propagation into `Core_Origin` and Source Map v3.
- **Correctness Acceptance:**
  - End-to-end `#derive(json.Encode, json.Decode)` test suite passing differentially on `T0`, JS (Node V8 + Bun JSC), and C99, with emitted `.d.mts` passing `tsc --strict`.
  - Hygiene test suite: macro locals never collide with user locals (`E0034` absent), user shadowing of `List`/`Option`/module aliases cannot hijack macro output, spliced user expressions resolve in user scope.
  - Determinism test: byte-identical AST, JS, C99, Source Map, and `.d.mts` across repeated runs.
  - Negative/adversarial tests: recursive macro depth limit (`E0072`), node bomb (`E0074`), derive attempting to mutate target struct rejected.
- **Performance Acceptance:**
  - `M2`: `0 B` macro/Odin runtime in emitted JS/C99.
  - `M4`: Cold `#derive` invocation `≤ 0.30 ms`.

---

### P4 — Phase 2 Semantic Expansion & Validation (Rechecking + Machine Fixes)
**Files created:** `src/macro_host/expand_sema.odin`, `src/sema/macro_query.odin`  
**Files touched:** `src/sema/{sema,infer,sig_hash}.odin`, `src/fmt/fix.odin`
- **Deliverables:**
  - Lazy `host_query_sema` bridge exposing immutable `Type_View`, `Effect_Row_View`, `Fail<E[...]>` constructor masks, `Cap_Class`, `Escape_Mode`, `Local_View` (`is_affine`, `is_mutated`), `implements_trait`, `is_subtype`, and cross-module exported metadata.
  - Phase 2A SCC-ordered semantic transformation with full `sema` re-inference, `sig_hash` comparison, targeted reverse-dependency invalidation, bounded cascading rounds (`MAX_SEMANTIC_ROUNDS = 4`), and cycle rejection (`E0075`).
  - Phase 2B read-only semantic validation emitting structured diagnostics (`E0078` / `W0011`) and validated `Text_Edit` fixes applied by `exp fix`.
- **Correctness Acceptance:**
  - Realistic test suites for Examples 2, 3, and 4 from `MACRO_EXAMPLES.md`: `#rpc.endpoint` (restrictable error inspection + signature-change caller rechecking), `#trace.span` (pure sync vs `Async` + affine `lent` preservation, `B6` = `0` Promises on pure), and `#arch.layer` / `#a11y.checked` (transitive effect rejection + `exp fix` idempotent application).
  - Negative soundness tests proving macros CANNOT bypass: unhandled effects (`E0046`), escaped scoped capabilities (`E0047`), double-moved affine resources (`E0050`), multi-shot `E¹` violations (`E0049`), or semantic signature cycles (`E0075`).
  - Work-counter test proving body-only Phase 2A transform (`sig_hash` unchanged) triggers `0` caller re-inferences.
- **Performance Acceptance:**
  - `M4`: Cold semantic macro invocation `≤ 1.50 ms`.

---

### P5 — Phase 3 Specialization, Security Policy & Incremental Workspace Integration
**Files created:** `src/macro_host/{expand_spec,cache}.odin`  
**Files touched:** `src/incremental/workspace.odin`, `src/driver/{session,cache,cli}.odin`, `src/server/{lsp,mcp}.odin`, `src/wasm/main.odin`
- **Deliverables:**
  - Phase 3 call-site specialization inspecting concrete instantiated types, constant arguments, `Handle_Plan` static handlers, and `Target_Config` (`--cfg key=value`), with specialization deduplication and local Sema verification.
  - Full `exp.toml` capability policy (`PURE` default, `read_files` glob + symlink escape protection, `read_env` allowlist), `exp.macros.lock` SHA-256 verification (`E0080`), `--no-macros` / `exp lsp --safe` mode, and `exp diff` capability/digest auditing.
  - Content-addressed span-insensitive `Macro_Cache_Key` (recording AST hash, Sema query digest, read files/env hashes, and `Target_Config` hash) integrated into `Workspace`, `.exp-build-cache`, `exp lsp`, and `exp mcp`.
  - Browser `exp.wasm` bridge enabling macro `.wasm` execution in the playground.
- **Correctness Acceptance:**
  - Security adversarial suite: path traversal (`../../etc/passwd`), symlink escape outside workspace, undeclared env var read, modified `.wasm` byte (SHA-256 mismatch), and network/clock attempts all fail with exact `E0076`/`E0080`/`E0077` codes.
  - Incremental cache tests: editing comments/whitespace or an unrelated function yields `macro_cache_hits > 0` and `macro_wasm_fuel_used == 0`; modifying a read `.proto` file or `Target_Config` invalidates only affected invocations.
  - LSP 200-edit test: hovers, diagnostics, quick fixes, and `"Expand macro"` code actions work accurately while meeting `B12` (`≤ 1.25×` memory after decommit).
- **Performance Acceptance:**
  - `M5`: Cache hit `≤ 5 µs` (`0` Wasm ops); `B9 ≤ 5 ms` on 50k-LOC workspace; `B10 ≤ 2 ms` no-op rebuild.
  - `M6`: `B12 ≤ 1.25×` steady-state RSS; `B13` idle `0` wakeups/compilations.

---

### P6 — External EXP UI Validation Package (`packages/exp_ui/`)
**Location:** External package `packages/exp_ui/` (ZERO changes to compiler core!)
- **Deliverables:**
  - Public Exp API (`packages/exp_ui/mod.exp`): `#ui.component`, `#ui.store`, `#ui.reactive`, declarative builders (`ui.column`, `ui.row`, `ui.text`, `ui.button`, `ui.each`, `ui.when`, etc.), signal primitives (`ui.signal`, `ui.memo`, `ui.batch`), and renderer/store effect interfaces.
  - Odin macro compiler (`packages/exp_ui/macros/`) compiling to `ui_macros.wasm`:
    - **Web DOM target (`--cfg ui=web`):** static `<template>` extraction + hoisting, escape-analysis erasure of non-escaping local signals, compile-time hoisted direct service-signal subscriptions, O(1) `sig.get() == key` selector specialization, automatic O(1) delegated events on keyed loops, O(N log N) LIS keyed reconciliation, deterministic lexical cleanup, and Phase 2B a11y + design-token diagnostics with `exp fix` edits.
    - **SSR target (`--cfg ui=ssr` / Phase 3 `SsrRenderer` + `Static*Store`):** zero-DOM, zero-subscription linear string-builder specialization with per-request isolation via `handle ... with`.
    - **Aether native prototype target (`--cfg ui=aether`, `--target=c`):** compiles the identical `Counter` and `CartHeader` `.exp` sources into direct C99 native retained-scene / layout calls with zero HTML/CSS/DOM.
- **Correctness Acceptance:**
  - Identical `Counter`, `CartHeader` (Signals in Services), and `BenchTable` components pass differentially on `T0` (headless mock handler), Chromium, Firefox, and WebKit (3-browser Playwright suite), plus C99 native build test for `ui=aether`.
  - Concurrent SSR isolation test: 100 interleaved async requests with distinct `StaticCartStore` data verify zero cross-request leakage.
  - Zero-leak unmount test: DevTools heap check confirms detached DOM nodes and service signal subscribers drop to `0` on component unmount.

---

### P7 — Adversarial Review, Differential Fuzzing & Head-to-Head Benchmarking
- **Deliverables:**
  - Full `W1`–`W9` benchmark suite (`MACRO_PERFORMANCE.md §2`) comparing macro-compiled `exp/ui` against Optimized Vanilla JS, SolidJS 1.9.20, Svelte 5.60.0, Effect UI 4.2.0, and hand-written `benchmarks/web/apps/exp_bench.exp`.
  - Direct emitted-JS and emitted-C99 inspection audit (`MACRO_PERFORMANCE.md §3`).
  - Seeded adversarial macro fuzzer (fuzzing Wasm binaries, ABI payloads, recursive expansions, and hygiene stress cases).
  - Updated `benchmarks/floors.json` (`M1`–`M12`) and conformance matrix generation (`tools/gen_features.py`).
- **Performance Acceptance:**
  - All `B1`–`B20` and `M1`–`M12` budgets met with zero regressions under `B16`.
  - Macro-compiled `BenchTable` matches or beats hand-written `exp_bench.exp` (`≤ 1.00×` Vanilla JS DOM GeoMean, `≤ 6.5 KB` gz), local-signal `Counter` hits `≤ 1.03×` Vanilla JS with `0` Signal/Effect allocs (`≤ 1.0 KB` gz), and Signals-in-Services `W3` hits `≤ 1.05×` Vanilla JS with `0` runtime context lookups.

---

## Stop Gate

Per project instructions, **implementation will not begin until the project owner reviews and approves**:
1. `MACROS.md`
2. `MACRO_ARCHITECTURE.md` (specifically Option 4 Wasm32 sandbox VM vs Option 2 native subprocess worker)
3. `MACRO_EXAMPLES.md` (surface syntax & EXP UI / Signals-in-Services ergonomics)
4. `MACRO_PERFORMANCE.md` (`M1`–`M12` budgets & benchmark methodology)
5. `SCOPE_PROPOSAL.md` (proposed updates to `SCOPE.md`)
6. `MACRO_IMPLEMENTATION_PLAN.md` (this phased plan)
