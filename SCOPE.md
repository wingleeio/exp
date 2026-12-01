# Exp Scope

Draft for project owner review (2026-12-01). Once confirmed, the scope, exclusions and build order below are in force.

## What is in scope

This file defines the boundaries of Exp, not an exhaustive feature checklist. The in-scope conformance set is generated, not hand-maintained:

1. **1-to-1 Zlang surface language and static semantics.** Every syntax construct, lexical rule, type-system rule, algebraic effect rule, restrictable error-set rule, escape-mode rule, affine resource/linearity rule, ability rule, row-mapping rule and prelude semantics specified in `zeronsh/zscript` (`spec/zlang-design.md`) is required, using `.exp` source files and the `exp` CLI. Any deliberate divergence for JavaScript interop or interchangeable backends is listed explicitly in this document; nothing diverges silently.
2. **Interchangeable backend architecture.** A single typed, capability-passed, ownership-elaborated Core IR and backend interface, validated against the `T0` definitional reference evaluator, so backends can be added or swapped without changing the frontend or Core IR semantics.
3. **First backend: zero/near-zero-overhead JavaScript.** Full compilation of every in-scope `.exp` feature to ES2022+ ESM JavaScript, with Source Map v3, strict TypeScript `.d.ts` declaration emission, and explicit typed JavaScript/TypeScript interop (`#extern` declarations for JS values, functions, Promises and host APIs).
4. **Effect-TS capability parity at compile time.** Every core capability that motivates Effect-TS in JavaScript/TypeScript applications is in scope, delivered through static inference and zero-overhead lowering rather than a heavy runtime monad:
   - Exact typed error channels (`Fail<E>` with constructor-level tracking and subtraction) separated from untyped defects (`panic`, `assert`, overflow, bounds).
   - Dependency injection and automatic dependency-graph wiring (`handle ... with H1, H2, ...`), corresponding to Effect-TS `Context` and `Layer`, resolved entirely at compile time.
   - Deterministic scoped resource management (affine resources + `ensure`), corresponding to Effect-TS `Scope` and `acquireRelease`, lowered to LIFO `try`/`finally`.
   - Structured concurrency (`Async.scope`, fail-fast sibling cancellation, `Async.all` including record row mapping, `Async.race`, `Async.timeout`, `Async.retry`, `Async.parallel`, `Semaphore`, `Channel`), without viral `async`/`await` coloring in synchronous code.
   - Swappable handlers and deterministic virtual-clock testing (`exp test`), corresponding to Effect-TS `TestClock` and test layers.
   - Flat composition (`use`, `do` blocks, method chaining) without generator/pipe boilerplate.
5. **Conformance matrix (`features.json`).** A script generates `features.json` from the Zlang specification sections, the Effect-TS parity scenarios, the JS interop contract and the zero-overhead lowering invariants. Each entry lists its required differential tests (`T0` vs JS), negative type/effect tests, `.d.ts` strict-check tests and emitted-code assertions, with status: passing, failing, not started or excluded. Agents do not edit `features.json` by hand.

**Exp is done when every entry in `features.json` that is not excluded is passing differentially on `T0` and the JavaScript backend (pinned V8 and JSC), every emitted `.d.ts` passes `tsc --strict`, and every budget in `EXP_STYLE.md §2` is met.** Finishing the build order below is not the definition of done. A language feature or parity scenario in `features.json` is still required even if no prose document names it.

## Assumption

Exp is a statically typed, effect-inferred application language that compiles to host runtimes through interchangeable backends, with JavaScript (browsers, Node, Bun, Deno, edge runtimes) as the first target. The host JS engine provides garbage collection, JIT compilation and the event loop; Exp provides exact type/error/effect inference and compiles algebraic effects down to near-zero or zero runtime overhead. The exclusions follow from that.

## Excluded

This is the only hand-written list that decides scope, and it is closed: nothing is excluded unless it is written here.

- **JavaScript or TypeScript source syntax compatibility.** `.exp` follows Zlang syntax 1-to-1; it is not a superset of JS or TS. Existing JS/TS libraries are consumed through typed `#extern` interop boundaries, not parsed as `.exp`.
- **Legacy JavaScript targets.** Emitted JavaScript targets ES2022+ ESM only. No ES5 downleveling, no CommonJS output, no legacy browser polyfills and no `var`/IIFE wrappers.
- **JavaScript bundling, minification and npm package management.** Exp emits clean, tree-shakeable ESM `.js`, `.js.map` and `.d.ts` files. Users use existing JS ecosystem tools (Vite, esbuild, Rolldown, Bun, pnpm) for bundling, minifying and npm dependencies.
- **Zlang's embedded native VM and hot-reload runtime.** ZVM bytecode, native JIT tiers (T1–T3), Perceus runtime reference counting, C embedding ABI (`libzl.so`) and live-fiber hot reload belong to `zeronsh/zscript`, not Exp's JS backend. Exp's `T0` evaluator exists strictly as the semantic oracle for differential testing.
- **Built-in UI framework or DOM renderer.** Exp provides typed JS interop to target DOM, React, Solid or any host UI library without shipping its own renderer.
- **Shared-memory multi-threaded parallelism in the JavaScript backend.** `Parallel.map` is outside single-realm JS semantics; in the JS backend it does not require `SharedArrayBuffer` worker pools or cross-thread object sharing.
- **LLVM and non-Odin compiler dependencies.** The `exp` compiler is pure Odin with no LLVM or C++ toolchain dependency.

## Build order

This is an order, not a list of what to build. The areas named are where each phase starts. They are deliberately coarse and deliberately incomplete; the complete list for each area lives in `features.json`.

Every entry in `features.json` is assigned to a phase by its area. An entry whose area is not named below belongs to phase 4.

1. **Core language, inference, oracle and zero-overhead pure JavaScript.** Lexer, flat parser (full Zlang surface syntax), HM + row polymorphism (records, effects, restrictable `Fail<T[...]>` error sets), abilities, escape modes, `T0` reference evaluator, verified Core IR, and JS backend for pure code, records, variants, Maranget pattern matching, guaranteed loop specialization, Source Map v3 and `.d.ts` emission. Pure modules emit zero runtime bytes (B2).
2. **Algebraic effects, compile-time wiring, typed errors and deterministic cleanup.** Lexical capability passing with tunneling, service handlers (static specialization/inlining), compile-time dependency-wired `handle ... with`, handler initialization and first-class handler values, zero-`Error`-allocation `Fail<E>` lowering with constructor subtraction, defects vs errors, affine resource ownership + `ensure` LIFO `try`/`finally` lowering, and isolated one-shot/multi-shot `with resume` continuation lowering.
3. **Colorless async, structured concurrency and JS/TS interop.** `Async` root effect with sync/async specialization (zero `Promise` overhead when synchronous, B6), `Async.scope` with fail-fast sibling cancellation, `Async.all` (including row-mapped records), `race`, `timeout`, `retry`, `parallel`, `Semaphore`, `Channel`, deterministic virtual clock for `exp test`, and `#extern` JS/TS interop (Promise bridging, JS exception-to-`Fail` mapping, browser/Node/Bun/Deno host modules).
4. **Toolchain, agent workflow, incremental compiler and full Effect-TS parity.** `exp check --json` with stable codes and semantics-preserving machine fixes (including JS/TS/Effect-TS foreign-idiom rewrites), `exp sig`, `exp diff`, `exp fmt`, `exp fix`, `exp test`, `exp lsp`, `exp mcp`, per-declaration incremental checking with interface-hash early cutoff (B9, B10), differential fuzzing against `T0`, and full Effect-TS benchmark and bundle-size parity (B5).
5. **Interchangeable backend proof.** A second backend (target confirmed by the project owner, such as WebAssembly or native C/machine code) built over the unchanged Core IR, verifying zero JavaScript-specific leakage in the frontend or Core IR.

A phase is finished when every entry assigned to it is passing. Do not start a later phase to avoid a hard problem in the current one. Move on only when every remaining entry in the phase is recorded in `BLOCKED.md`.

## Changing this file

Only the project owner changes this file. An agent that believes an entry cannot be built, conflicts with JavaScript engine semantics, or belongs in a different phase records it in `BLOCKED.md` and continues with the next item.
