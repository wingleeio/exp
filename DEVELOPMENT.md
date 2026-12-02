# Exp Development Workflow

High-throughput engineering process for the Exp compiler. This document defines **how changes move from implementation to merge** rapidly and safely without weakening any soundness, memory, zero-overhead, or performance budget in `EXP_STYLE.md`.

## 1. Separation of Concerns

Three documents govern Exp, each with a distinct role:

| Document | Governs | Changes when |
|---|---|---|
| `EXP_STYLE.md` | **Engineering rigor:** soundness invariants, memory/allocator discipline, zero-overhead JS lowering, budgets `B1`–`B20`, code style, and mechanical lint. | A budget or engineering invariant changes (with measured justification). |
| `SCOPE.md` + `features.json` | **Completion criteria:** language/runtime boundaries, explicit exclusions, phase build order, and the generated conformance matrix (`tools/gen_features.py`). | Project owner adjusts scope or build order (`SCOPE.md`); `features.json` is regenerated, never hand-edited. |
| `DEVELOPMENT.md` | **Development process:** risk-based design review tiers, five-tier verification pipeline, authority boundaries, and deterministic-vs-statistical performance gating. | Workflow or CI/verification ergonomics improve while keeping all `EXP_STYLE.md` budgets intact. |

Engineering rigor is never traded for velocity; velocity comes from matching review depth to risk, running deterministic checks in fast inner loops, and pushing heavy statistical/fuzz workloads to continuous tiers.

## 2. Risk-Based Design Review Tiers

Review depth is proportional to blast radius and reversibility (`EXP_STYLE.md §§1.11–1.14`):

| Tier | Scope | Examples | Design Doc | Review Gate |
|---|---|---|---|---|
| **Tier 0 (Routine)** | Local changes inside established contracts | Bug fixes, diagnostics & machine fixes, `exp fmt`, tests, local refactors, lint cleanup | None | Automated verification (Local → PR → Merge Queue) |
| **Tier 1 (Subsystem)** | New capabilities or optimizations within existing contracts | New parser constructs, optimization passes, backend lowering features, CLI/LSP/MCP commands | Brief rationale in PR/commit if non-obvious (or short addendum to existing `docs/design/` note) | Concurrent implementation + automated tests & benchmark/counter checks; **no blocking pre-implementation approval** |
| **Tier 2 (Foundational)** | Difficult-to-reverse architectural or soundness contracts | Type/effect/linearity soundness, Core IR contracts & ABI, capability/continuation semantics, allocator architecture, `T0` oracle semantics, `#extern` trust boundaries | Full reusable design note in `docs/design/` with prior-art survey and floor estimates (`EXP_STYLE.md §§1.12, 14.10`) | Independent review required **before merging** contract changes |

### Established Phase 1–5 Foundational Contracts

The following foundational design notes have **already passed Tier 2 review** and serve as standing architectural contracts for Phases 1–5:

- `docs/design/01-frontend-lexer-parser.md` — streaming lexer, three-tier interner, reserved-VA flat post-order AST, explicit-stack parser.
- `docs/design/02-type-effect-inference.md` — HM + scoped-label row polymorphism, polarized error sets, lexical capabilities, escape/linearity inference, Maranget trees, interface hashing.
- `docs/design/03-core-ir-t0-js-backend.md` — verified typed Core IR, `T0` definitional oracle, zero-overhead ES2022+ JS/SourceMap/`.d.ts` backend, interchangeable backend contract.

Implementation work that adheres to contracts `01`–`03` runs at **Tier 0** or **Tier 1**. A fresh Tier 2 design note (or revision to `01`–`03`) is required only when changing a foundational contract or introducing a new Tier 2 boundary (for example, a new Phase 5 backend ABI).

## 3. Five-Tier Verification Pipeline

Fast tiers run deterministic checks so every edit gets immediate signal; heavier statistical and unbounded fuzz checks run asynchronously without stalling local iteration (`EXP_STYLE.md §18`, `B19`, `B20`).

| Tier | Target Wall Time | Scope & Commands | Gate |
|---|---|---|---|
| **1. Local** | **1–10 s** | Incremental debug rebuild (`B20`), touched Odin package unit tests, `python3 tools/lint.py`, Core IR verifier (enabled in debug/test builds), targeted differential tests (`python3 tools/run_tests.py --filter <pat> --skip-tsc --skip-bun`) | Developer inner loop |
| **2. Pull Request (PR)** | **30–90 s** | Full `T0`-vs-JS differential conformance suite, negative type/effect/linearity/exhaustiveness tests, emitted-JS structural assertions (`B2`, `B4`, `B6`), counting allocator & zero-leak checks (`5.1`, `5.4`), batched `tsc --noEmit --strict` (`12.6`), `exp sig` round-trip (`10.5`), `exp fmt`/`exp fix` checks (`13.2`, `13.4`) | Required to approve PR |
| **3. Merge Queue** | **1–3 min (`B19`)** | Full PR suite across combined queue + bounded seeded differential and malformed-input fuzzer + deterministic compiler work-counter & emitted-code counter assertions (`14.2`, `B10`) + failure-injection / poison-fill / 200-edit retention (`4.3`, `5.5`, `5.7`, `B12`) + stripped release binary size check (`B14`) | Required to land on `main` |
| **4. Continuous (24/7)** | **Unbounded** | Unbounded type-directed differential fuzzing (`T0` vs pinned V8 & JSC), malformed/adversarial fuzzing with sanitizers and bounds checks, cross-engine V8 (Node) + JSC (Bun) statistical benchmarks (`python3 tools/bench.py`, `B1`–`B11`, `B16`), 60 s idle LSP/watch checks (`B13`), automated performance debt ledger (`14.7`, `14.10`) | Auto-files regressions; `18.4` fix-or-revert on regression |
| **5. Release** | **Full matrix** | Complete `features.json` conformance matrix passing on `T0`, pinned V8, and pinned JSC (zero non-excluded failures), full `tsc --strict`, all `B1`–`B20` budgets verified (`python3 tools/bench.py --strict-versions --require-all`), clean reproducible release build | Required to cut a release |

When any check pushes Local beyond 10 s or Merge Queue beyond `B19` (3 min), move the expensive portion to the next slower tier or parallelize/batch it — never raise `B19` or disable the check (`EXP_STYLE.md §18.1`).

## 4. Separation of Authority & Regression Discipline

To keep velocity high without silent semantic drift:

1. **Protected specifications and oracles.** Implementation PRs cannot silently weaken or alter:
   - `LANGUAGE.md` (surface language & static semantics),
   - `SCOPE.md` (scope, exclusions, phase order — project owner only),
   - `EXP_STYLE.md §2` budgets (requires dedicated PR with measured justification),
   - `tools/gen_features.py` or `features.json` (never hand-edit `features.json`),
   - `T0` reference evaluator semantics (Tier 2 contract),
   - existing golden differential or negative test expectations.
2. **Explicit contract changes.** When a specification bug or oracle defect is genuinely discovered, fix it in a dedicated, explicitly labeled change (Tier 2 review for `T0`/Core IR/soundness; project owner approval for `SCOPE.md`), never bundled silently inside an optimization or feature PR.
3. **Blocked items.** If an in-scope requirement conflicts with target engine semantics or cannot be implemented cleanly, record it in `BLOCKED.md` rather than weakening a test or spec (`SCOPE.md`).
4. **Mandatory bug-fix regression tests.** Every bug fix lands with a regression test that **fails before** the fix and **passes after** it (differential `T0`-vs-JS test for runtime/codegen bugs, negative `.exp` test for type/effect/linearity bugs, or Odin unit/boundary test for compiler-internal bugs). Every fuzzer crash or mismatch is minimized and checked in permanently (`EXP_STYLE.md §18`).

## 5. Deterministic Counters vs. Statistical Benchmarks

Fast loops and continuous tracking use complementary signals so noise never blocks routine work and regressions never slip through (`EXP_STYLE.md §14`):

### Deterministic Counters (Gate Local, PR, and Merge Queue)

Every fast-loop performance and zero-overhead invariant is gated by exact, zero-jitter counters (`EXP_STYLE.md §§14.2, 18.2`):

- **Emitted-code counters:** emitted JS bytes (raw and per-module), runtime helper count (`0` for pure modules, `B2`), `Promise`/`async` wrapper count (`0` on sync instantiations, `B6`), `new Error` count (`0` on expected `Fail`, `B4`), specialized vs. unspecialized handler call counts (`B3`).
- **Compiler counters:** tokens lexed, AST/Core IR nodes allocated, type variables created, unification steps, SCC passes, modules checked (`0` on no-op `B10`, `O(1)` at `N` vs `10N` modules for body-only edits `B9`), and counting-allocator allocations/bytes (`5.1`, `5.4`).

Changes that do not claim a wall-clock speedup need no local benchmark run (`14.9`); deterministic counters verify immediately that they introduced no hidden allocations, runtime imports, or algorithmic blowup.

### Statistical Benchmarks & Performance Debt Ledger (Continuous & Perf PRs)

Wall-clock time (cold and warmed-up separately), JS heap allocations, V8/JSC deopt/IC behavior, and compiler peak/steady-state RSS are measured statistically (`python3 tools/bench.py`, 10 runs, pinned V8 & JSC) and tracked continuously against three reference points:

1. **Parent commit (`B16`):** flags any gated metric worsening by `> 3%` with non-overlapping ranges across 10 runs, or exceeding its §2 budget.
2. **External baseline:** hand-written JS (`B1`, `B3`, `B4`) and idiomatic Effect-TS (`B5`) on the same pinned JS engines.
3. **Estimated floor (`14.10`):** stored in `benchmarks/floors.json`, reporting `actual / floor` so optimization targets distance to the hardware/engine floor rather than merely clearing a budget.

Benchmark runs feed an **auto-generated performance debt ledger** (`EXP_STYLE.md §14.7`) recording every budget or floor gap, its measured ratio, root cause, and owning subsystem without requiring manual issue churn for every counter shift.
