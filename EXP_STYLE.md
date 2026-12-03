# Exp Style

Rules for writing and reviewing Exp, a statically typed, effect-inferred language compiler written in Odin with interchangeable backends, targeting JavaScript first. Adapted from [TigerStyle](https://github.com/tigerbeetle/tigerbeetle/blob/main/docs/TIGER_STYLE.md) and [Aether Style](https://github.com/wing-anara/aether/blob/main/AETHER_STYLE.md).

Exp compiles `.exp` programs with exact type, error and effect inference, preserving algebraic effect semantics while emitting target code that pays zero cost for unused abstractions and approaches hand-written target code, using the least compiler CPU time, memory and latency that the budgets in §2 allow.

## How to use this document

- **Numbered rules are requirements.** A change that breaks one does not merge without a waiver.
- **Rules that begin with "Prefer" are defaults.** Deviate with a waiver giving the reason.
- **Unnumbered text is rationale.** It explains a rule and cannot be cited to block a change.
- **Cite rules by number** in review, for example "5.1".
- **Waivers** are a comment at the site: `// WAIVER(5.1): <reason>, <measurement or issue link>`. Waiving a requirement needs the measurement or issue link. Deviating from a "Prefer" rule needs only the reason. Waivers, along with structured `// INVARIANT:` and `// SAFETY:` annotations, are the only comments in the compiler codebase (17.5).
- **Every number lives in §2.** Other sections refer to budgets by ID (B1, B2, ...). Change a budget by pull request to §2, with the measurement that justifies it.
- **§18 lists the check that enforces each rule.** A rule with no check is a rule nobody is keeping; add the check or delete the rule.
- **Build a check when the first code it covers lands.** The rules apply from the first commit. Enforcement is not built ahead of the code it checks, with three exceptions that exist from the start: the counting allocator, the compiler work counters (14.2) and the benchmark runner.

## 1. Priorities

When two rules or two goals conflict, the higher one wins.

1. Soundness and semantic correctness. Well-typed programs never perform an unhandled effect, never leak a scoped capability, never duplicate an affine resource across a multi-shot resumption, and every backend produces the same observable result as the reference evaluator `T0`.
2. Emitted-code cost: runtime CPU time, allocations, bundle bytes and engine friendliness (monomorphic shapes, zero unnecessary wrappers or `Promise` machinery) on the target backend.
3. Bounded resources: every compiler pass, unification loop, cache, arena and emitted scheduler queue has a stated limit and a defined behavior at that limit.
4. Edit-loop latency: incremental check, re-emit, LSP and MCP response time, plus idle residency of long-lived compiler processes.
5. Cold compiler throughput and memory residency.

Budgets are minimum acceptance criteria, not optimization targets. Meeting a budget shows that an implementation is acceptable. It does not show that it is efficient.

6. Work to bring a metric inside its budget is required, and comes before new features in that subsystem.
7. Inside the budget, keep reducing avoidable work, compiler allocations, emitted bytes and target runtime overhead. Progress is measured as distance to the estimated floor (14.10), not distance to the budget.
8. Prefer a change that removes a whole category of cost (for example, static handler specialization eliminating closure allocation, or sync/async specialization eliminating `Promise` wrappers) over one that trims an existing cost.
9. Complexity is justified by measured benefit (B15). Benefit is judged cumulatively and system-wide: a series of small improvements counts as its sum, and no single change has to clear a fixed percentage.
10. An improvement that cannot be measured is not an improvement. Where timing is too noisy to show a small gain, measure it with a deterministic counter: compiler allocations, AST/IR nodes, unification steps, emitted bytes, runtime helper calls, JS heap allocations or engine deopts.

Simplicity is the price every optimization pays. The price is worth paying whenever the benefit is real, and never when it is inside the noise.

11. Every design decision chooses an architecture that avoids known performance ceilings on every metric the budgets cover. Simplicity breaks ties only between options whose ceilings are equal. Review depth follows the risk-based tiers (Tier 0, Tier 1, Tier 2) in `DEVELOPMENT.md`.
12. Foundational, difficult-to-reverse decisions (Tier 2 in `DEVELOPMENT.md`: type/effect/linearity soundness, Core IR and ABI contracts, capability/continuation semantics, allocator architecture, `T0` oracle semantics, and `#extern` trust boundaries) maintain reusable design notes in `docs/design/`. Each Tier-2 note surveys how the fastest existing compilers and effect systems solve the problem (Koka, Effekt, Flix, OCaml 5, Gleam, ReScript, esbuild, oxc, Effect-TS), estimates the floor (14.10) each option can reach, and states why the chosen option's ceiling is highest. Routine (Tier 0) and within-contract subsystem (Tier 1) changes rely on existing `docs/design/` contracts and automated verification rather than conducting a fresh survey.
13. Tier-2 design notes pass independent review before merging contract changes, asking whether a faster known approach exists, whether any choice caps the ceiling, and whether soundness invariants hold. Tier-1 changes proceed concurrently with implementation and automated/benchmark checks without blocking pre-implementation approval; Tier-0 changes require no design note (`DEVELOPMENT.md`).
14. Rule 9, B15 and 16.5 govern adding complexity inside a chosen design. They never justify choosing a design with a lower ceiling. When the surveyed systems establish that a structure has a higher ceiling (for example, flat index-addressed trees and lexical capability passing), that is the evidence needed until Exp's own benchmark exists.

Correcting course later costs more than choosing the higher ceiling now. When a choice turns out to cap performance, it is replaced, and the design note records why it was missed.

## 2. Budgets

These are starting values. Replace them with measured targets for the reference machines and pinned JavaScript engines.

| ID | Metric | Budget |
|---|---|---|
| B1 | Pure `.exp` compute benchmarks vs equivalent hand-written JavaScript (same engine) | ≤ 1.05× wall time |
| B2 | Emitted JS runtime code imported or inlined by a pure module (no control effects, no `Async`) | 0 bytes |
| B3 | Statically known service handler operation vs direct JS function call | ≤ 1.05× wall time, 0 per-call heap allocations |
| B4 | Synchronous `Fail<E>` raise-and-handle vs hand-written tagged-result check in JS | ≤ 1.15× wall time, 0 `Error` objects allocated |
| B5 | Effect-TS parity workloads (DI layers, typed errors, structured concurrency, resource scopes, retry/timeout) vs idiomatic Effect-TS on the same JS engine | ≤ 0.25× wall time, ≤ 0.25× heap allocations, ≤ 0.15× gzipped bundle bytes |
| B6 | Synchronous instantiation of an effect-polymorphic helper (no concrete `Async` in the row) | 0 `Promise` allocations, 0 microtask ticks |
| B7 | Full JS runtime footprint when every feature (supervision, cancellation, resource scopes, multi-shot continuations) is used | ≤ 8 KB minified, ≤ 3 KB gzipped |
| B8 | Cold full pipeline (lex, parse, type/effect/linearity inference, Core IR, JS emit), single core | ≥ 500,000 LOC/s |
| B9 | Incremental body-only edit (check + re-emit single module, unchanged interface hash) on a 50,000-LOC workspace, p99 | ≤ 5 ms |
| B10 | No-op rebuild (no file changed), regardless of project size | ≤ 2 ms, 0 files re-parsed or re-emitted |
| B11 | Compiler peak resident memory during a cold build | ≤ 1.5 KB per source line |
| B12 | Long-lived compiler process (LSP, watch, MCP) committed memory 10 s after a peak workload or across 200 edits | ≤ 1.25× pre-peak steady state |
| B13 | Idle LSP / watch / MCP process | 0 compilations, ≤ 1 wakeup/s averaged over 60 s, ≤ 0.1% of one core |
| B14 | Stripped release compiler binary (`exp`) | ≤ 4 MB |
| B15 | Evidence needed to justify added complexity | a measured improvement outside noise: non-overlapping ranges across 10 runs, or a change in a deterministic counter. A series of changes may be measured together |
| B16 | Regression that fails the build | a gated metric worsens by > 3% with non-overlapping ranges across 10 runs, or exceeds its budget |
| B17 | Procedure length (compiler Odin code) | ≤ 70 lines |
| B18 | Line length (compiler Odin code) | ≤ 100 columns |
| B19 | Merge/CI check suite, wall time on a development machine (target 1–10 s local feedback loop; see `DEVELOPMENT.md`) | ≤ 3 minutes |
| B20 | Incremental debug rebuild of `exp` after a one-file Odin change | ≤ 10 seconds |

**Reference engines and machines:** to be pinned by the project owner before benchmark gating activates. Every JS budget (B1 to B7) is measured on pinned V8 (Node) and pinned JavaScriptCore (Bun).

**Idle** means no file changes, no pending LSP/MCP requests and no active watch work for one second.

**Warmed-up** (for JS benchmarks) means after engine tier-up iterations complete so steady-state JIT execution is measured separately from cold parse/compile time.

## 3. Work avoidance

The cheapest operation is one that never executes, both in the compiler and in emitted code.

1. An idle compiler server (LSP, watch, MCP) meets B13.
2. An unchanged workspace runs no lexing, parsing, inference, Core lowering or codegen (B10).
3. Incremental compilation work is proportional to the changed declarations and their invalidated dependents, not to workspace size. A body-only edit whose interface hash is unchanged has the same compiler work counters (14.2) in a project of N modules and a project of 10N modules (B9).
4. Interface hashes cover every externally observable fact of a declaration: parameter types, return type, effect row, restrictable error constructor sets, escape modes, linearity qualifiers, sink parameters and abilities. Early cutoff fires whenever the interface hash is unchanged.
5. Unused standard library and prelude declarations are neither inferred nor emitted into target output. Reachability decides speed and output size, never program meaning.
6. Every cached compiler artifact (tokens, syntax trees, interface hashes, resolved module graphs, lowered Core IR, emitted outputs) declares its inputs and its invalidation condition in code, as a key or a procedure a test can exercise.
7. No polling loop or timer exists where OS file-watch or I/O readiness notification is available. Every recurring timer needs a waiver.
8. No compiler stage produces an intermediate representation without a consumer.
9. In emitted code, dead handlers, unreached error branches, erased `distinct` wrappers, unused capability parameters and unused runtime helpers are never emitted (B2).

## 4. Memory ownership and reclamation

Every retained byte in the compiler has an owner, a purpose, a lifetime and a budget.

1. Every compiler allocation belongs to exactly one of four lifetime classes: `persistent`, `workspace`, `compilation` or `pass_scratch`. Each class has its own allocator. Short-lived data never goes into a longer-lived allocator.
   - `persistent`: string/identifier interning tables, static keyword/builtin tables, target descriptors.
   - `workspace`: module graph, file hashes, declaration interface hashes, exported signatures.
   - `compilation`: one check/build/emit run — source buffers, tokens, flat syntax tree, type/row pools, Core IR, backend output buffers.
   - `pass_scratch`: temporary unification trails, SCC stacks, Maranget decision-tree matrices, optimization worklists.
2. Release memory when its useful lifetime ends. A closed workspace, completed CLI command or superseded LSP/MCP edit frees its `compilation` arena whole.
3. After a transient peak (for example, checking a large generated file), committed memory returns to B12. A historical high-water mark is never kept because the allocator makes it convenient.
4. Clearing a dynamic array, resetting an arena and freeing to a freelist are not releases. A release is complete when pages are decommitted or returned to the operating system. Arenas, pools and caches support this on every target platform.
5. Every cache has a size budget, an eviction policy and a floor.
6. Retained capacity above the working set needs a measurement showing the allocation churn or page-fault latency it prevents. Use hysteresis so blocks are not released and reacquired on alternating edits.
7. Compiler memory accounting reports these quantities separately per subsystem: live data, reserved address space, committed memory, resident memory, unused retained capacity and reclaimable cache.
8. Prefer releasing whole arena blocks or decommitting pages over copying live data to shrink an allocation.
9. Prefer reserving address space separately from committing it for large growable compiler tables.

## 5. Allocation discipline

Allocations are architectural decisions.

1. Hot compiler passes (lexing, parsing, unification, Core lowering, JS emission) perform zero general-purpose heap allocations outside their explicit arena or scratch allocator.
2. Pre-size token arrays, AST node pools, type tables and emitted output buffers from source byte length or input node count before traversal begins.
3. Procedures take caller-owned slices, arenas or byte builders. They do not allocate a fresh buffer to return an intermediate result.
4. Subsystem boundaries take explicit allocator parameters (`arena`, `scratch`). Nothing on a compiler path allocates through the implicit `context.allocator`.
5. Every allocation failure is checked and has a defined recovery or exhaustion path.
6. Every growable table, stack and worklist has a maximum capacity or a named budget.
7. Non-zeroed allocations are used only where the code that follows writes every byte before any read. A poison-fill test verifies it.
8. Prefer flat contiguous arrays and compact handles over individually allocated AST or type objects.
9. Prefer single ownership over reference counting inside the compiler.

## 6. Data layout

Design compiler data around how passes traverse it, not how syntax trees are drawn on paper.

1. Cold metadata — source spans, diagnostic strings, doc comments, formatting trivia — stays out of hot AST, type, row and Core IR records, stored in parallel side tables indexed by handle.
2. Data written by different worker threads during parallel module compilation does not share a cache line.
3. A layout change made for performance comes with a benchmark. A smaller record, a structure of arrays or a SIMD lexer path is not assumed to be faster.
4. Prefer dense arrays and compact `u32` handles over pointer graphs.
5. Prefer structures of arrays when a pass reads a subset of fields across many nodes (for example, node kinds during traversal or type tags during unification), and arrays of structures when records are consumed whole.
6. Prefer laying out hot nodes in post-order or traversal order so passes stream linearly through cache.
7. Prefer the narrowest integer width that covers the stated maximum capacity.

## 7. Algorithms and bounded execution

Choose the algorithm before optimizing instructions.

1. Every compiler loop has a bound derived from validated input size or a named limit (maximum nesting depth, maximum unification steps, maximum SCC re-inference iterations, maximum specialization depth, maximum row length).
2. Traversal of user-authored syntax, types and IR uses an explicit stack with a capacity and an exhaustion diagnostic. No unbounded recursion over untrusted input depth.
3. No compiler pass is quadratic in source bytes, AST nodes, declarations, record fields, error constructors or module count. Unification uses union-find with path compression; row merging uses sorted interned arrays; codegen writes into a linear byte buffer.
4. At a limit, take an explicit exhaustion path and report a structured diagnostic. Never stack-overflow, hang, silently drop a check or emit unsound code.
5. Each pass with input-dependent cost has a worst-case test or benchmark (deeply nested expressions, wide records, deep effect chains, large error unions, cyclic handlers).
6. Prefer incremental, per-declaration algorithms where a small edit would otherwise trigger whole-program recomputation.

## 8. Control flow, cost and errors

A reviewer can tell the cost and side effects of a compiler procedure from its name, its arguments and its body.

1. Name prefixes are contracts:
   - `find_` looks up in a table or scope and may report a miss. It never allocates, parses, unifies or touches the filesystem.
   - `get_` is constant-time with no side effects.
   - `intern_` / `push_` / `emit_` writes into an explicit pool or output buffer and checks capacity.
   - `parse_` / `infer_` / `lower_` / `codegen_` runs a compiler stage and may record diagnostics.
   - `read_` / `write_` performs filesystem or I/O work and appears at the driver boundary, never buried inside analysis or codegen helpers.
2. Filesystem I/O, process spawning and clock reads appear in the driver, never inside lexing, parsing, inference, Core lowering or backend emission. Compiler passes are pure functions of their inputs.
3. Resolve backend selection and target capability flags once at compilation start, never inside per-node emission loops.
4. Switches over mutually exclusive compiler states (token kinds, AST node kinds, type kinds, capability classes, Core IR ops, diagnostic severities, backend targets) are exhaustive. No default branch on an enum or union that could hide a newly added state.
5. Malformed source, type errors, exhaustion limits and I/O failures are diagnostics or errors returned to the caller. No error is discarded. Invalid `.exp` input never triggers an assertion.
6. Untrusted input (`.exp` source, CLI arguments, manifests, `extern` declarations, LSP/MCP JSON) is validated once at the boundary where it enters. Assertions check internal compiler invariants only.
7. State is committed after the last fallible operation. A failed incremental check or failed build leaves the previous valid workspace snapshot and on-disk outputs unchanged.

## 9. Types and arithmetic

Use Odin's type system to prevent mixing handles, spans and capacities.

1. Unrelated handles have distinct types, even when the representation is identical (`Node_Id`, `Type_Id`, `Row_Id`, `Sym_Id`, `Module_Id`, `Core_Id`, `Span_Id`).
2. Scalars carry their unit in the name where the type cannot: `offset_bytes`, `len_bytes`, `utf16_col`, `node_count`, `depth_limit`, `fuel_steps`.
3. Ranges (source spans, token slices, pool ranges) are half-open: `[start, end)`.
4. Every addition, multiplication and narrowing that computes a byte offset, table index, buffer capacity or constant-folded value is checked before it happens.
5. Signed values are validated before conversion to unsigned.
6. Constant folding obeys exact Exp semantics (`Int` signed 64-bit trapping overflow, explicit wrapping ops `+% -% *%`, IEEE-754 `Float` with no fast-math contraction and canonical NaNs at observation points).
7. No compiler code relies on integer wraparound, undefined behavior or unchecked conversion.

```odin
Node_Id :: distinct u32
Type_Id :: distinct u32
Row_Id  :: distinct u32
Sym_Id  :: distinct u32

Byte_Span :: struct {
    start_bytes: u32,
    end_bytes:   u32,
}

Pool_Cursor :: struct {
    used_count:     u32,
    capacity_count: u32,
}

reserve_nodes :: proc(
    cursor: ^Pool_Cursor,
    add_count: u32,
) -> (Node_Id, bool) {
    assert(cursor.used_count <= cursor.capacity_count)

    if add_count > cursor.capacity_count - cursor.used_count {
        return Node_Id(0), false
    }

    first := Node_Id(cursor.used_count)
    cursor.used_count += add_count

    return first, true
}
```

The subtraction `cursor.capacity_count - cursor.used_count` cannot underflow because the invariant `used_count <= capacity_count` is asserted on entry. The addition cannot wrap because `add_count` is checked against remaining capacity first. Every failure returns before the cursor is written (8.7).

## 10. Type, effect and linearity inference

Exact inference is the foundation that lets emitted code drop runtime checks and wrappers.

1. Surface syntax and static semantics follow `LANGUAGE.md`: Hindley–Milner with level-based generalization (`fn` declarations generalized, local bindings monomorphic), row polymorphism with scoped labels for records and effects, restrictable variant sets `Fail<T[A | B]>` with set subtraction on handling, lexical capability passing with tunneling, dependency-wired `handle ... with`, inferred escape modes (second-class blocks vs first-class closures), inferred affine ownership and control-flow linearity qualifiers (`E¹` vs `E`), single-parameter coherent abilities and Rose-style row mapping.
2. Inference order is deterministic: declarations are ordered by sorted dependency graph and strongly connected components, never by hash-map iteration order. Identical source produces byte-identical signatures, interface hashes and emitted output.
3. Capability classes are decided statically at handler definition:
   - **Service** (all clauses tail-resumptive): first-class, may escape.
   - **Root control** (`Async` and host root effects): first-class within a fiber/async runtime.
   - **Scoped control** (non-tail `resume`, abortive `Never` operations, multi-shot): second-class; capturing one in an escaping closure is a compile-time error.
4. Expected errors (`Fail<...>`) and defects (`panic`, `assert`, integer overflow, out-of-bounds `xs[i]`) are strictly separated. Defects never pollute effect rows and are observed only at supervisor boundaries.
5. Every inferred signature printed by `exp sig` parses back as valid `.exp` annotation syntax.
6. Every soundness invariant (no unhandled effect, no escaped scoped capability, no duplicated affine resource across multi-shot resumption, exhaustive pattern matching relative to restricted constructor sets) is proved at compile time and verified by negative tests. An optimization or backend shortcut never relaxes a static check.

## 11. Core IR and backend boundaries

One typed Core IR is the sole semantic contract between frontend and backends.

1. All frontend semantics — name resolution, type and effect inference, capability elaboration, handler dependency wiring, Maranget match compilation, default-field insertion, `use` desugaring, affine resource drop elaboration (`defer`) and escape/uniqueness annotations — complete before Core IR leaves the frontend. No backend re-implements any of these.
2. Core IR is explicitly typed, explicitly capability-passed, and carries purity, capability class, escape mode, linearity, uniqueness, tail-call and handler-shape metadata (tail-resumptive, abortive, one-shot control, multi-shot control) so every backend can select its fastest legal lowering without guessing.
3. Every backend consumes verified Core IR through one explicit backend interface and emits target artifacts without mutating Core IR.
4. Core IR passes an internal verifier in debug and test builds: every symbol bound, every type and capability slot matched, every tail-call and linearity invariant intact, before any backend runs.
5. No target-specific quirk (JavaScript's IEEE-754-only `number`, `undefined` vs `null`, prototype chains, `this` binding, Promise microtask rules) leaks into surface syntax or Core IR semantics. Target interop is represented explicitly through typed `extern` nodes.
6. Every backend produces the exact same observable result — values, stdout/host-effect traces, error payloads, LIFO cleanup order and defect trapping — as the reference evaluator `T0`.

## 12. Zero-overhead effect lowering and JavaScript codegen

Algebraic effects and Effect-TS-grade guarantees are paid for at compile time, not at JavaScript runtime.

1. Emitted JavaScript follows strict pay-for-what-you-use stratification:
   - **Tier 0 (pure code):** empty effect row lowers to plain, idiomatic ES2022+ functions and expressions with zero capability parameters, zero runtime imports and zero wrapper objects (B1, B2).
   - **Tier 1 (known service handlers):** tail-resumptive handlers whose implementation is statically known inline or devirtualize to direct calls; polymorphic service capabilities pass as explicit function arguments or flat monomorphic handler records with fixed property order (B3).
   - **Tier 2 (native structured loops and lexical blocks):** `for`, `while`, `loop`, `break`, `continue` and `return` lower directly to native JS loops and control flow (including direct `await` inside `Async` loops); higher-order combinators (`each`, `map`, `filter`, `fold`) and lexical `escape` with literal blocks specialize inline with zero closure allocation.
   - **Tier 3 (synchronous `Fail<E>`):** expected typed errors lower to a monomorphic tagged-result protocol or structured local control flow with zero `new Error()` allocations and zero stack-trace capture (B4). JS `throw` is reserved for defects or explicitly bounded non-local abort where measured faster without `Error` allocation.
   - **Tier 4 (`Async` and structured concurrency):** functions whose concrete instantiation performs `Async` lower to native JS `async`/`await` carrying an explicit scope/cancellation token. Pure or synchronous instantiations of effect-polymorphic helpers specialize to synchronous JS functions with zero `Promise` allocations and zero microtask ticks (B6).
   - **Tier 5 (general control handlers with `resume`):** one-shot and multi-shot continuation machinery is emitted only for functions reachable inside a non-tail-resumptive handler; all other code pays zero cost for its existence (B7).
2. Dependency-wired `handle ... with H1, H2, ...` lists lower at compile time to topologically ordered local declarations and direct capability arguments. No runtime service container, tag registry or dynamic lookup table is emitted.
3. Affine resource closes and `defer` statements lower to lexical `try { ... } finally { ... }` (sync or async) in strict LIFO order across normal exit, `return`, `break`, `continue`, `Fail`, `escape` and scope cancellation. Cleanup never relies on JS `FinalizationRegistry` or GC timing.
4. Mutable value semantics lower to in-place updates when Core IR uniqueness analysis proves a local record or list is uniquely owned; aliased values copy with fixed-shape object literals or slice/copy helpers.
5. Engine-friendly shapes are mandatory:
   - Records of a given canonical row type always initialize their fields in identical canonical order so V8 hidden classes and JSC structures stay monomorphic.
   - Variants use compact integer tags (`0, 1, ...`) with consistent object shapes; `distinct` types erase completely to their underlying representation with zero wrapper allocation.
   - Emitted JS never uses `eval`, `with`, `Proxy`, `arguments`, `delete` on record properties, or prototype mutation.
6. Emitted JavaScript is valid ES2022+ ESM, tree-shakeable (pure top-level annotations where sound), accompanied by accurate Source Map v3 and strict TypeScript `.d.ts` declarations for every exported symbol.
7. Exact `Int` (64-bit signed, overflow trapping) semantics are preserved: the JS backend uses proven-safe JS `number` / 32-bit fast paths when static range analysis proves no overflow or precision loss, and `BigInt` with explicit range checks otherwise. No silent 53-bit precision corruption or silent wraparound.
8. Every JS `extern` boundary validates or declares its contract explicitly: JS exceptions crossing into `.exp` are caught at the boundary and mapped to typed `Fail` or defects according to the `extern` declaration; untyped JS values never enter typed `.exp` code unchecked.

## 13. Diagnostics, tooling and agent ergonomics

The compiler is built for both human engineers and AI agents as first-class authors.

1. Every diagnostic has a stable, never-reused code (`E0001`, ...), exact byte and UTF-16 spans, a concise message and, wherever semantically sound, structured machine-applicable text edits.
2. Every machine-applicable fix preserves program semantics; the test suite verifies that `exp fix` never changes the output of a passing program.
3. CLI commands (`exp check`, `exp build`, `exp sig`, `exp diff`, `exp fmt`, `exp fix`, `exp test`, `exp explain`), `exp lsp` and `exp mcp` all run on the same compiler session and Core IR. There is never a second parser or a second typechecker.
4. `exp fmt` has one canonical layout and zero style options. Formatting is idempotent and never rewrites syntactically invalid source. For brace calls (`callee { ... }`), named fields always emit explicit `key: value` form (never collapsing to bare `key`, which denotes an unnamed body expression); mixed-entry brace calls stay single-line when short and expression-only (`dialog.Trigger { "Open" }`, `ui.text { class: "lead", user.name }`), and otherwise format multi-line with comma-terminated named entries followed by indented body statements.
5. `exp diff` reports signature and effect/authority changes between revisions so reviewers can audit new capabilities without reading every body.

## 14. Measurement

Performance claims require evidence, both for the compiler and for emitted code.

1. A change that claims an improvement measures the resource it claims to improve, on a reference machine and pinned JS engine, against the parent commit, with the same workload, build configuration and method.
2. The compiler exposes deterministic work counters in test builds: tokens lexed, AST nodes allocated, type variables created, unification steps, SCC passes, Core IR nodes, modules checked, compiler heap allocations, emitted JS bytes, emitted runtime helpers and specialized vs unspecialized handler calls. Where a rule is about work done, tests assert on counters, not on wall-clock time.
3. Emitted-JS benchmarks record both wall time (cold and warmed-up separately) and deterministic proxies: raw and gzipped bundle bytes, JS runtime helper count, JS heap allocations and engine deopt / megamorphic IC counts.
4. A change that improves one metric and regresses another states the tradeoff in its description.
5. An optimization states what limited performance before the change and what limits it now: compiler algorithm, compiler allocation/cache behavior, JS allocation, IC polymorphism, Promise/microtask overhead, closure capture or BigInt boxing.
6. No implementation is called optimal because it beats an existing one (including Effect-TS). Estimate the lower bound set by hand-written target code and hardware, and report actual divided by floor.
7. A known inefficiency left in place is tracked either by an open issue or by an auto-generated performance debt ledger produced from benchmark and floor data (14.10), stating its cause, measured gap, and why it stays.
8. Every subsystem with a budget in §2 has a benchmark that runs standalone.
9. A change that claims no performance improvement needs no local benchmark run before submitting. The merge gate catches regressions under B16.
10. Every gated metric has an estimated floor stored as data with its benchmark, and the benchmark reports `actual / floor`. A gap is either being worked on, tracked by an open issue or the auto-generated performance debt ledger (14.7), or recorded with the reason the remaining cost is unavoidable.

## 15. Backends

Expose common semantics without forcing common costs.

1. Every backend produces the exact same observable result for the same `.exp` program (11.6).
2. Every optional target capability (for example, native `async`/`await`, 32-bit/53-bit integer narrowing, or future Wasm GC / native tail calls) has a correct general lowering fallback.
3. Target capabilities and optimization options are resolved at compilation initialization, never inside inner emission loops.
4. A backend-specific optimization pass is added with a measurement that meets B15, not on speculation.
5. No Core IR abstraction limits future native or WebAssembly backends to what JavaScript can do, and no JavaScript lowering is slowed down to resemble a bytecode VM.

## 16. Dependencies and abstractions

1. The `exp` compiler is written in pure Odin with zero external native compiler dependencies (no LLVM, no C++ toolchain, no Node/npm required to compile `.exp` to `.js`). Pinned JS engines are test/runtime dependencies only.
2. A new dependency comes with an account of its runtime cost, resident memory, startup cost, background threads, binary size (B14), compile time and maintenance burden.
3. An existing implementation that meets the budgets is kept. An efficient implementation is not rewritten because it is external.
4. An implementation is replaced when it is shown to prevent a budget from being met and a better one is practical.
5. No abstraction, pass or backend hook is added without a consumer that exists today.

## 17. Code style

Rules for all Odin code in the compiler and reference evaluator.

1. Naming follows Odin convention: `snake_case` procedures and variables, `Ada_Case` types, `SCREAMING_SNAKE_CASE` constants. No abbreviations other than the unit suffixes in 9.2.
2. Procedures meet B17. Split by pushing branches up into the caller and loops down into helpers.
3. Every procedure asserts the preconditions its types cannot express. Invariants that matter are asserted at both the write and the read.
4. Assertions stay enabled in release builds. One is compiled out only when a measurement shows its cost is outside noise (B15) and its invariant is established elsewhere.
5. The only comments in the Odin codebase are structured annotations: waivers (`// WAIVER(<rule>): <reason>`), non-obvious invariants and algorithmic proofs (`// INVARIANT: <statement>`), and unsafe/boundary/security assumptions (`// SAFETY: <statement>`). No explanatory narration, documentation comments, TODOs, block comments, or commented-out code. What the code does goes into a name, a type or an assertion. Why a change was made goes into the commit message or design note.
6. Code that is more complicated than the obvious alternative has a test or benchmark in the repository that the obvious alternative fails.
7. Formatting is whatever the formatter produces, within B18. It is not discussed in review.
8. A change ships with a correctness test for the behavior it changes. It adds a performance test when it touches a hot compiler pass or a gated emitted-JS metric.

## 18. Verification and enforcement

Correctness tests do not share the assumptions of the code they verify. Optimized lowering is compared against the simple, independent `T0` reference evaluator. Every failing input is kept as a regression case.

### Iteration speed

Checks exist so that changes can land quickly and safely. A check that makes every change slow is a defect.

1. The merge/CI check suite meets B19, and the local edit-test loop targets 1–10 s (`DEVELOPMENT.md`). When a check pushes a tier over budget, it moves to a slower verification tier. The budget does not move.
2. Every-change checks are deterministic. They assert on outputs, emitted artifacts and work counters (14.2), never on wall-clock time.
3. Verification is separated into deterministic fast gates and continuous exhaustive runs (`DEVELOPMENT.md`): the 1–10 s local feedback loop runs incremental build (`B20`), touched unit tests, lint, Core IR verifier, and targeted differential tests; PR (30–90 s) and merge-queue (≤ 3 min, `B19`) suites run deterministic regression gates — full `T0`-vs-JS differential tests, negative tests, zero-overhead emitted-code assertions, counting allocator checks, batched `tsc --strict`, deterministic counters, and bounded seeded fuzzing; continuous 24/7 pipelines run unbounded differential/malformed fuzzing with sanitizers, 60 s idle checks (`B13`), cross-engine V8+JSC statistical benchmarks (`B1`–`B11`, `B16`), and the performance debt ledger (`14.7`).
4. A merge-gate failure is fixed, or its cause reverted, before other work continues in that subsystem.
5. A flaky check is taken out of the suite the day it is found and tracked by an open issue until it is fixed.
6. Incremental Odin rebuilds meet B20. Generated tables (diagnostic code catalogs, prelude reachability graphs) are regenerated only when their inputs change.

### Boundary tests

**Pool cursor and source spans:** zero-count reservation; exact capacity; one past capacity; addition overflow; empty source file; UTF-8 multibyte boundaries; cursor unchanged after each failure.

**Effect and error boundaries:** empty effect row; deeply nested handlers; duplicate scoped labels; refutable `Fail` clause subtracting every constructor vs leaving one; unhandled effect rejected; scoped capability captured by escaping closure rejected; affine resource live across multi-shot operation rejected; `defer` and affine LIFO cleanup order across normal exit, `return`, `break`, `continue`, `Fail`, `escape` and cancellation.

**JavaScript lowering boundaries:** pure module emits zero runtime bytes; synchronous instantiation of effect-polymorphic helper emits zero `async`/`Promise`; `Int` boundaries (`-2^63`, `2^63 - 1`, `2^53 - 1`, `2^53`, overflow traps, wrapping `+% -% *%`); `Float` NaN canonicalization and `-0.0`; record field order stability across structural rows; `.d.ts` strict typechecking under `tsc --strict`.

**Incremental and memory boundaries:** no-op rebuild asserts zero work counters; body-only edit asserts identical work counters at N and 10N modules; 200 sequential LSP edits verify B12.

### Checks

| Rules | Check | Runs |
|---|---|---|
| 1.11 to 1.14 | Tier-2 design note (`docs/design/`) with prior-art survey, floor estimates, and independent review (`DEVELOPMENT.md` defines Tier 0/1/2 scope) | Before merging Tier-2 foundational contract changes |
| 11.4 | Core IR verifier runs after every lowering/optimization pass in debug and test builds | Every change |
| 1.1, 11.6, 15.1 | Differential test suite: every golden `.exp` program produces identical stdout, traces, error values and defect codes on `T0` and JS backend (pinned V8) | Every change |
| 12.1, 12.2, 12.5 (B2, B4, B6) | Emitted-JS structural assertions: zero runtime bytes for pure modules, zero `Promise`/`async` for sync instantiations, zero `new Error` on expected `Fail`, canonical monomorphic property order | Every change |
| 12.6 | Emitted `.d.ts` declarations pass `tsc --noEmit --strict` | Every change |
| 10.5 | Round-trip check: every signature printed by `exp sig` parses and checks as an explicit annotation | Every change |
| 13.2, 13.4 | `exp fmt` idempotence and `exp fix` output-preservation tests | Every change |
| 5.1, 5.4 | Compiler hot-path tests run under counting allocator asserting zero implicit `context.allocator` allocations and zero leaks | Every change |
| 3.2, 3.3 (B10) | Compiler work-counter tests: no-op rebuild = 0 work; body-only edit at N and 10N modules | Every change |
| 9.4, 8.7 | Boundary tests for pool cursors, spans, integer overflow/folding and recovery | Every change |
| 8.4 | Compiler check for exhaustive switches; no default branch on compiler state enums | Every change |
| B17, B18, 17.7 | Formatter and lint on Odin source | Every change |
| 17.5 | Lint rejects any comment in Odin code that is not a well-formed `// WAIVER(<rule>): ...`, `// INVARIANT: ...`, or `// SAFETY: ...` annotation | Every change |
| 5.7 | Poison-fill tests for every non-zeroed allocation site | Every change |
| 8.1, 7.4, 18.2 | Lint: `find_` and `get_` call nothing that allocates or performs I/O; capacity-checked appends are checked; every-change tests read no wall clock and do not sleep | Every change |
| 5.5, 8.5, 8.7 | Failure injection: each allocation fails in turn, error is reported and state recovers | Every change |
| 4.3 (B12) | 200-edit LSP/watch memory retention test | Every change |
| 18.1, 18.6 (B19, B20) | Suite and rebuild times recorded by the test runner | Every change |
| 1.1, 15.1 | Type-directed random well-typed effectful program fuzzer: differential `T0` vs JS (pinned V8 and JSC) | Merge queue (bounded seeded); Continuous (unbounded) |
| 7.1, 7.2, 8.6 | Fuzzing of lexer, parser, checker, formatter and JS emitter on malformed and adversarial inputs, with sanitizers and bounds checks on | Merge queue (bounded seeded); Continuous (unbounded, sanitizers) |
| B1, B3, B4, B5, B7 | Emitted-JS performance, heap-allocation, deopt/IC and bundle-size benchmarks against hand-written JS and Effect-TS on pinned V8 and JSC, gated by B16 | Continuous (cross-engine V8+JSC) & Release |
| B8, B9, B11 | Compiler throughput, incremental latency and peak-memory benchmarks, gated by B16 | Continuous & Release |
| 3.1 (B13) | Idle LSP/watch test: open workspace, stop edits, sample counters for 60 s | Continuous & Release |
| B14 | Stripped release compiler binary size check | Merge queue & Release |

A check that is expensive in release builds (for example, full Core IR re-verification after every micro-pass) is disabled there only when its invariant is established by another check in this table.

---

Soundness shows that an implementation is correct. Zero-overhead lowering shows that it is usable in production JavaScript. Both are required.
