# Design Note 05: Zero-Overhead Web Platform Integration

**Status:** Authoritative Tier-2 Design Contract (`EXP_STYLE.md` §1.12)
**Scope:** Foreign Function Interface (`#extern`), Opaque Host Types & Nominal Subtyping, Zero-Overhead Mutable Framework Primitives, Compiler Optimizations, Structured Concurrency `AbortSignal` Integration, Web IDL & `.d.ts` Binding Generation, ESM / Bundler Ecosystem, Reactive Framework Architecture, and 3-Browser Verification & Benchmarks.

---

## 1. Architectural Audit & Problem Statement

An end-to-end audit of Exp at commit `ff0a52a` (parser, AST, Sema, Core IR, optimizer, JS backend, T0 evaluator, driver, and incremental workspace) established that Exp's core effect, error, and structured concurrency semantics already beat Effect-TS by ~30× (`0.031×–0.033×`) while compiling at `636k+ LOC/s` with a `2,948 B` gzipped full runtime. However, eight concrete architectural gaps prevented Exp from directly targeting the browser platform at the vanilla-JS / SolidJS / Svelte 5 performance floor:

1. **Incomplete `#extern(js, ...)` binding surface** (`src/sema/extern_check.odin`, `src/core_ir/types.odin`, `src/js_backend/stmt.odin`): Only `module:`/`name:` call, `global:` call, and `method:` call existed. Direct property reads (`el.textContent`), property writes (`el.textContent = s`), constructors (`new AbortController()`), singleton values (`document`, `window`), bracket indexing (`arr[i]`, `arr[i] = v`), `instanceof`, default/namespace/side-effect/dynamic ESM imports, variadic arguments, optional trailing arguments, and import deduplication were absent.
2. **Dead `Opaque_Extern` plumbing** (`src/sema/resolve.odin`, `src/sema/infer_call.odin`, `src/sema/unify.odin`, `src/sema/affine.odin`, `src/js_backend/emit.odin`, `src/js_backend/dts.odin`): No parser syntax existed to declare opaque host types; method lookup, field/property lookup, traits, affine `close` destructors, generic type arguments, nominal inheritance (`HTMLDivElement <: HTMLElement <: Element <: Node <: EventTarget`), and identity equality (`===`) all omitted `.Opaque_Extern`. Worse, `option_needs_box` boxed every `Option<Opaque_Extern>` in `$Opt`, `dts.odin` emitted `unknown`, and `roots_carry_foreign_callable` poisoned whole-module `sync_fail_elided` whenever any DOM handle appeared.
3. **FFI runtime overhead & representation mismatches** (`src/js_backend/stmt.odin`, `src/js_backend/marshal.odin`, `src/js_backend/emit.odin`): Every `#extern` call unconditionally forced `node_simple = false`, hoisted string/float/negative-int literals into temps, dragged in `.Extern_Validate` helpers, cloned arrays via `v.map(...)` (`$eA`), and reconstructed host objects via `Object.getOwnPropertyDescriptors` (`$eR`). Outgoing `Option<T>` passed `undefined` where DOM APIs expect `null` (or leaked `$Opt`), Web IDL dictionary defaults materialized explicit `undefined` keys, and `Int` export wrappers forced `BigInt` where Web APIs expect IEEE-754 JS `number`.
4. **Missing shared mutable framework primitives** (`src/sema/`, `src/js_backend/`): Exp's `struct` updates and `List`/`Vector`/`Map` collections preserve value semantics. A SolidJS-class fine-grained reactive dependency graph (`Signal` ↔ `Computation` doubly-linked observer arrays, keyed reconciliation maps, DOM weak caches) requires in-place shared-reference mutation without cloning whole structs or allocating per-field `{ v }` `Ref` boxes, plus native JS `MutArray`, `MutMap`, `MutSet`, `WeakMap`, `WeakSet`, `WeakRef`, and TypedArrays (`ArrayBuffer`, `DataView`, `Int32Array`, `Float64Array`, etc.), plus reference-identity equality (`refEq` / `===`). Also, lowered `List.map`/`List.filter` loops had an O(N²) `[...$acc, x]` copy bug.
5. **Missing compiler optimizations for framework abstractions** (`src/core_ir/`, `src/js_backend/`): No function inlining for thin `#extern` wrappers or signal `.get()`/`.set()`, no higher-order callback elimination for `batch`/`untrack`/`createEffect`, over-capturing `use` continuations, unhoisted `Dict_Make` allocations, `Const_String`/`Const_Float`/negative-int temp hoisting, and `$add64` BigInt overflow guards on everyday `Int` loop/epoch counters.
6. **No `AbortSignal` bridge on structured concurrency scopes** (`src/js_backend/runtime.odin`, `src/sema/async_infer.odin`, `src/t0/async_eval.odin`): `#extern(..., async: true)` only checked `$cF($fiber)` *after* Promise settlement, never aborting in-flight `fetch()` or `ReadableStream.read()` operations when an `Async.scope` cancels or times out.
7. **Incomplete frontend ESM / bundler ecosystem** (`src/driver/`, `src/js_backend/sourcemap.odin`, `src/js_backend/dts.odin`): No `/*#__PURE__*/` tree-shaking annotations, single-source-only Source Map v3 on linked builds, no CSS/asset/dynamic `import()`, no `.d.ts` → `.exp` binding generator, and no Vite/esbuild plugin.
8. **No authoritative Web IDL binding pipeline or real browser verification**: No automated `@webref/idl` + MDN BCD binding generator, no coverage manifest, no framework-scale Exp web workloads, no real Chromium/Firefox/WebKit Playwright conformance suite, and no head-to-head Vanilla JS / SolidJS / Svelte 5 benchmarks.

---

## 2. Survey of Prior Art & Performance Floor Analysis

| System | Interop & Web Model | Reactivity / DOM Floor | Lessons Adopted / Avoided in Exp |
|---|---|---|---|
| **ReScript / Melange** | `@get`, `@set`, `@send`, `@new`, `@val`, `@module`, `@variadic`, zero-cost external bindings compiling 1:1 to native JS syntax | Zero wrapper objects, zero runtime validation on trusted bindings | **Adopt** 1:1 direct JS syntax emission (`get:`, `set:`, `new:`, `val:`, `method:`, `index_get:`, `index_set:`, `variadic:`) and unboxed host handles. Avoid opaque stringly-typed escape hatches where nominal Web IDL inheritance can be checked statically. |
| **Gleam** | `@external(javascript, ...)` into hand-written `.mjs` FFI shims | Extra indirection function per DOM call; persistent collections only | **Avoid** per-call FFI wrapper shims and persistent-only internals for DOM frameworks; compile bindings directly inline at call sites. |
| **MoonBit** | Extern JS refs + inline JS stubs | Zero-cost JS calls on JS backend | **Adopt** zero-overhead JS backend lowering while keeping `T0` reference semantics sound via extern hooks. |
| **SolidJS** | Compiled static `<template>` + `cloneNode(true)` + `firstChild`/`nextSibling` walking + fine-grained push-pull signals (`Signal` / `Memo` / `Effect`) + keyed reconciliation | Practically matches vanilla JS (~1.02×–1.06× in js-framework-benchmark), ~7 KB min+gz | **Target floor**: Exp's `mut` structs + `MutArray` + direct `#extern` DOM ops + function inlining let a framework written 100% in Exp emit the exact same `cloneNode(true)`, `firstChild`/`nextSibling`, `node.data = ...`, and monomorphic observer arrays as SolidJS. |
| **Svelte 5** | Runes (`$state`/`$derived`/`$effect`) with push-pull signal graph, fine-grained DOM templates, compact runtime | Low memory, fast mount & update, small bundle | **Target floor**: Benchmark directly against real compiled Svelte 5 (`svelte/compiler` with `runes: true`) and SolidJS (`babel-preset-solid`) on identical workloads. |
| **TypeScript + WebRef (`@webref/idl`)** | W3C WebRef authoritative Web IDL corpus + `@mdn/browser-compat-data` | Complete spec coverage across DOM, HTML, SVG, MathML, CSSOM, Fetch, Streams, WebGPU, WebAudio, WASM, etc. | **Adopt** W3C `@webref/idl` parsed by `webidl2` + MDN BCD as the deterministic single source of truth for generated Exp web bindings and machine-readable coverage manifest. |

**Estimated Performance Floor:**
- **DOM property get/set (`el.textContent = v`, `el.firstChild`)**: `1.00×` vanilla JS — **identical emitted JS token sequence** (`el.textContent = v;`, `el.firstChild`), 0 runtime bytes, 0 allocations.
- **DOM method / constructor (`document.createElement("div")`, `el.appendChild(n)`, `new AbortController()`)**: `1.00×` vanilla JS — zero temp hoisting for literal arguments, zero validation calls on trusted Web IDL bindings.
- **Fine-grained signal update (`count.set(count.get() + 1)`)**: Monomorphic JS object field write + inline observer loop, 0 allocations per update, ≤ 1.05× vanilla JS, competitive with or faster than SolidJS & Svelte 5.
- **AbortSignal-aware async cancellation**: 0 bytes / 0 `AbortController` allocations until `Async.signal()` is called; O(1) lazy controller linked to `$fiber.scope.h` so `Async.timeout` / `Async.race` / `Async.scope` aborts the underlying browser `fetch()` immediately.

---

## 3. Language, Type System & FFI Design

### 3.1 First-Class Opaque Host Types with Nominal Subtyping (Zero New Keywords)

Reuse `#extern(...)` on `type` declarations without introducing any new keyword:

```exp
#extern(js, type: "EventTarget")
type EventTarget

#extern(js, type: "Node", extends: EventTarget)
type Node

#extern(js, type: "Element", extends: Node)
type Element

#extern(js, type: "HTMLElement", extends: Element)
type HTMLElement

#extern(js, type: "HTMLDivElement", extends: HTMLElement)
type HTMLDivElement

#extern(js, type: "ReadableStream")
type ReadableStream<a>
```

**Semantics & Soundness Invariants:**
1. **Representation**: Zero-cost native JS host object (`Core_Type_Kind.Opaque_Extern`, `is_host_handle = true`). Never copied, wrapped, or reconstructed.
2. **Nominal Subtyping (`extends: SuperType`)**:
   - Stored as `super_type: Type_Def_Id` on `Type_Def` (checked acyclic in `resolve.odin` with max inheritance depth 32).
   - **Coercion / Upcasting**: `unify_types` remains exact for invariance in mutable positions (`Ref<T>`, `MutArray<T>`), while covariant argument/return/assignment positions check `is_opaque_subtype(s, actual, expected)` walking `super_type` up to 32 hops! Thus an `HTMLDivElement` passes directly to any function expecting `HTMLElement`, `Element`, `Node`, or `EventTarget` with **0 runtime instructions**.
   - **Inherited Method & Property Resolution**: `find_method_on_type` and `infer_field_access` walk `super_type` when looking up methods or `#extern` properties on an `Opaque_Extern`, so `div.appendChild(child)`, `div.addEventListener(...)`, and `div.textContent` resolve cleanly without duplicating methods on every subclass.
   - **Checked Downcast**: `Js.asInstanceOf` / `#extern(js, instanceof: "HTMLInputElement")` enables safe narrowing to `Option<HTMLInputElement>` (`v instanceof HTMLInputElement ? v : undefined`).
3. **Generic Host Types**: `ReadableStream<a>`, `Promise<a>`, `EventListener<e>` preserve type arguments in Sema and lower to parameterized `.d.mts` (`ReadableStream<T0>`) using `generic_base` / `generic_args_start/len`.
4. **Unboxed `Option<Opaque_Extern>`**: `option_needs_box` returns `false` for `.Opaque_Extern` (a host object handle is never `undefined` and never an `$Opt` wrapper). `None` is `undefined`; DOM `null` returns normalize via `v ?? undefined` (or `v == null ? undefined : v`), eliminating `$Opt` allocations and `$some`/`$val` runtime helpers completely.
5. **Identity Equality**: `Opaque_Extern` satisfies `Eq` via JS `===` (`is_primitive_eq_type = true`), and `refEq(a, b)` provides `===` reference identity for any reference type (`Opaque_Extern`, `Ref`, `mut` structs, `MutArray`, `MutMap`, `MutSet`, `WeakMap`, `Fn`).
6. **Affine Resource Ownership**: `Opaque_Extern` types (and `struct`s wrapping them) support `fn Handle.close(self)` affine destructors (`type_is_affine` checks `td.is_affine` for `.Opaque_Extern` too!), enabling deterministic lexical disposal of listeners, observers, and controllers compiling directly to native `try { ... } finally { obs.disconnect(); }`.
7. **Accurate `.d.mts` Output**: `dts.odin` emits the declared JS/DOM interface name (`td.extern_ts_name`, e.g., `HTMLElement`, `AbortSignal`, `ReadableStream<Uint8Array>`) instead of `unknown`.
8. **Sync-Fail Elision Preservation**: `roots_carry_foreign_callable` no longer treats `.Opaque_Extern` as a foreign callback (only `.Fn` / `.Handler` / `.Poly_Var` can invoke arbitrary Exp-ABI callbacks), keeping `sync_fail_elided = true` in DOM modules with no `Fail` effect!

### 3.2 Complete Zero-Overhead `#extern(js, ...)` Binding Surface

Extend `Js_Binding_Kind` (`src/core_ir/types.odin`) and `Js_Extern_Meta` cleanly:

| `#extern(js, ...)` Attribute | Emitted JS (Exact Native Syntax) | Notes |
|---|---|---|
| `global: "document.createElement"` | `document.createElement(a, b)` | Direct global call (no redundant `globalThis.` prefix for standard globals/dotted paths) |
| `val: "document"` | `document` | Direct singleton/constant value read (zero parens, `node_simple = true`) |
| `module: "m", name: "fn"` | `import { fn as $ext_N } from "m";` → `$ext_N(a)` | Deduplicated per `(module, kind, name)` |
| `module: "m", default: true` | `import $ext_N from "m";` | Default ESM import (callable or value via `val: true`) |
| `module: "m", namespace: true` | `import * as $ext_N from "m";` | Namespace ESM import |
| `side_effect: "./app.css"` | `import "./app.css";` | CSS / asset / side-effect ESM import |
| `dynamic_import: true` | `import(spec)` | Native async dynamic `import()` for code splitting |
| `method: "appendChild"` | `a.appendChild(b)` | Receiver is param 0 |
| `get: "textContent"` | `a.textContent` | Direct property read (`node_simple = true` when `raw: true`) |
| `set: "textContent"` | `a.textContent = b` | Direct property assignment (returns `Unit`) |
| `new: "AbortController"` | `new AbortController()` | Direct `new` constructor |
| `index_get: true` | `a[b]` | Direct bracket indexing (`node_simple = true` when `raw: true`) |
| `index_set: true` | `a[b] = c` | Direct bracket assignment |
| `instanceof: "HTMLElement"` | `(a instanceof HTMLElement)` | Native prototype check (`node_simple = true`) |
| `raw: true` | Omits `$eB`/`$eI`/`$eS`/`$eF`/`$eA`/`$eR` validation | Trusted Web IDL / standard JS fast path; normalizes `Option` returns with `?? undefined` only |
| `null_none: true` | Maps `Option` `None` (`undefined`) → `null` on args | Exact Web IDL nullable parameter semantics (`insertBefore(n, ref ?? null)`) |
| `variadic: true` | Spreads final `List`/`MutArray` param as `...xs` (or inlines literal `[a, b]` → `a, b`) | Zero intermediate array for literal variadic calls |
| `omit_undefined: true` | Drops trailing `None`/`undefined` args at call site | `el.addEventListener("click", h)` instead of passing trailing `undefined` |
| `async: true` | `await <expr>` + `$cF($fiber)` check | Works with `Async.signal()` for true browser-operation abort |
| `throws: ErrType` | `try { ... } catch ($ex) { ... }` | Supports `DOMException.name` dispatch across multi-variant error enums |

**Direct Property Syntax on `Opaque_Extern`**:
Extern methods bound via `fn Element.textContent(self) -> String` (`get: "textContent"`) and `fn Element.setTextContent(self, v: String)` (`set: "textContent"`), plus direct `el.textContent` / `el.textContent = v` property syntax when `#extern(js, get: ...)` / `#extern(js, set: ...)` property accessors are declared on the opaque type, compile straight to `el.textContent` and `el.textContent = v;`!

**Number vs BigInt Discipline**:
- Inside Exp JS, `Int` is already represented as a plain JS IEEE-754 `number` for all values in `[-2^53+1, 2^53-1]` (only widening to `BigInt` outside safe-int53).
- At the `#extern(js, ..., raw: true)` Web IDL boundary, `Int` and `Float` pass directly as native JS numbers (no `BigInt(...)` wrapping, no `$inInt` rejection). For explicit JS 64-bit BigInt Web IDL types (`bigint` / `BigInt64Array`), `BigInt` conversion is explicit.
- Web IDL dictionary records omit `undefined` `Option` fields when constructed for `#extern` calls (`omit_none_fields`) so `{ passive: true }` emits `{ passive: true }`, never `{ capture: undefined, once: undefined, passive: true, signal: undefined }`.

### 3.3 Framework Primitives (Zero-Overhead Mutable Structures, Preserving Value Semantics)

Exp's existing value semantics for `struct`, `List`, `Vector`, and `Map` remain **100% untouched**. Framework authors get explicit, opt-in mutable primitives backed directly by native V8/JSC/SpiderMonkey objects:

1. **Mutable `struct` Fields (`mut` modifier)**:
   ```exp
   struct SignalNode<a>
       mut value: a
       mut observers: MutArray<Computation>
       mut version: Int
   end
   ```
   - A `struct` declaring one or more `mut` fields has **reference identity** (not structural value copy on field write): `node.value = next` lowers to `.Struct_Field_Set` → direct JS `node.value = next;` with **zero object cloning** and **one monomorphic V8 hidden class**!
   - `T0` models mutable structs as heap-allocated reference cells (preserving exact 3-way T0 ↔ JS parity!).
   - `struct`s with zero `mut` fields remain 100% immutable value types (zero breakage to existing semantics or tests).
   - Single-constructor `struct`s (both mutable and immutable) omit unnecessary `$tag: 0` when never used polymorphically as a multi-variant sum, saving a hidden-class property slot on every reactive node!
2. **Native Mutable Collections & Weak References (Prelude Builtins — Zero Runtime Bytes!)**:
   - `MutArray<a>`: Native JS `[]`. Ops: `MutArray.new()`, `MutArray.withCapacity(n)`, `.push(x)`, `.pop() -> Option<a>`, `.get(i) -> a`, `.getOpt(i) -> Option<a>`, `.set(i, x)`, `.len() -> Int`, `.clear()`, `.truncate(n)`, `.swapRemove(i)`, `.indexOf(x) -> Int`, `.splice(start, del)`, `.slice(a, b)`, `for x in arr` (native `for (let i = 0; i < arr.length; i++)`!).
   - `MutMap<k, v>`: Native JS `new Map()`. Keys ANY type (including DOM nodes, `mut` structs, `Ref`, `String`, `Int`) by JS SameValueZero (no `Ord` constraint!). Ops: `MutMap.new()`, `.get(k) -> Option<v>`, `.set(k, v)`, `.has(k) -> Bool`, `.delete(k) -> Bool`, `.clear()`, `.len() -> Int`, `.keys()`, `.values()`.
   - `MutSet<a>`: Native JS `new Set()`. Ops: `MutSet.new()`, `.add(x)`, `.has(x) -> Bool`, `.delete(x) -> Bool`, `.clear()`, `.len() -> Int`.
   - `WeakMap<k, v>`, `WeakSet<a>`, `WeakRef<a>`: Native JS `new WeakMap()`, `new WeakSet()`, `new WeakRef(x)` (`.deref() -> Option<a>`), preserving native browser GC of detached DOM nodes!
   - **Typed Arrays & Binary Buffers**: `ArrayBuffer`, `DataView`, `Int8Array`, `Uint8Array` (`Bytes`), `Uint8ClampedArray`, `Int16Array`, `Uint16Array`, `Int32Array`, `Uint32Array`, `Float32Array`, `Float64Array`, `BigInt64Array`, `BigUint64Array` — zero-copy native JS views with direct `arr[i]` / `arr[i] = v` indexing!
3. **Untagged JS Union Type (`JsUnion` / `OneOf` / Web IDL Union Support)**:
   - Support zero-overhead untagged union types for Web IDL (`Union2<a, b>`, `Union3<a, b, c>`, `Union4<a, b, c, d>` or `A | B` with implicit zero-cost widening from member types at extern boundaries and `raw` pass-through in JS).
4. **Reference Identity Intrinsic**: `refEq(a, b) -> Bool` compiles directly to `(a === b)` (works across DOM nodes, `mut` structs, `Ref`, callbacks, `MutArray`, `MutMap`, and T0 heap pointers).
5. **Fix O(N²) `List.map` / `List.filter` Lowering**: Lowered loop accumulators are strictly private freshly-allocated arrays; emit `$acc.push(step)` inside the loop instead of `[...$acc, step]`, dropping `List.map`/`filter` from O(N²) to O(N) while preserving external immutability!

### 3.4 Zero-Overhead Compiler Optimizations

1. **Function Inlining (`src/core_ir/inline.odin` or `src/js_backend/`)**:
   - Inline small pure/extern-wrapper functions (single-expression or `#inline`-annotated functions, e.g., `Element.setText`, `Signal.get`, `Signal.set`, `batch`, `untrack`) directly into callers, eliminating JS wrapper frames and intermediate variables.
   - Higher-order callback beta-reduction: when an `#inline` function accepts a callback parameter and the call site passes an inline lambda/block (`batch do ... end`, `untrack do ... end`), beta-reduce the lambda body inline with **zero closure allocation**!
2. **Exact Free-Variable Capture Trimming for `use` (`src/sema/lower_call.odin`)**:
   - Compute actual referenced locals in the `use`-continuation body before constructing the closure instead of capturing every active local in `lc.local_map`.
3. **Zero-Temp Atomic Literal Inlining (`src/js_backend/stmt.odin`)**:
   - Extend `is_inlineable_atomic_leaf` to include `Const_String`, `Const_Float`, negative safe-int53 `Const_Int`, `Global_Ref` (immutable), and pure `raw` `#extern` `val:`/`get:`/`index_get:` expressions!
   - Result: `el.setAttribute("class", "danger")` compiles to literally `el.setAttribute("class", "danger");` — zero `$t0 = "class"` temps!
4. **Hoist Pure `Dict_Make` Literals**: Hoist constant trait dictionaries to module top-level (`const $D1 = { m0: ... };`), eliminating per-call object allocations.
5. **Safe-Int53 Fast Arithmetic**:
   - Propagate safe-int53 bounds through `MutArray.len()`, `List.len()`, `String.len()`, and `Int` arithmetic where proven safe, plus explicit wrapping/fast int32 arithmetic helpers (`Int.add32` / bitwise ops) for hot index loops so DOM index loops emit plain `i + 1` / `i++` with zero `$add64` helper calls!
6. **Bundler Tree-Shaking & Multi-Source Maps**:
   - Emit `/*#__PURE__*/` before top-level pure initializers and hoisted singletons (`$T`, `$H`, `$D`).
   - Fix `Source_Map_Writer` to emit multi-file `"sources"` arrays keyed by `Core_Module.origins[i].module_id` so stack traces and DevTools map cleanly to imported `.exp` modules.

### 3.5 Structured Concurrency, `AbortSignal`, and Scoped Resource Ownership

1. **Lazy `AbortSignal` on `$fiber.scope` (`src/js_backend/runtime.odin`)**:
   ```js
   $sig = f => {
     const s = f.scope;
     if (s.ac) return s.ac.signal;
     const ac = s.ac = new AbortController();
     s.x ? ac.abort() : onC(s, () => ac.abort());
     return ac.signal;
   };
   ```
   - **Zero overhead** unless called (0 bytes emitted when `Async.signal()` is unused, 0 `AbortController` allocations on scopes that never invoke it).
   - **Explicit Semantic Distinction**:
     - Cancelling an Exp fiber/scope (`Async.timeout`, `Async.race`, sibling failure, `f.cancel()`) ALWAYS interrupts the Exp continuation at the continuation boundary (`$cF($fiber)`).
     - Passing `Async.signal()` (or using an AbortSignal-aware helper like `Web.fetch(url)` / `Web.onEvent(el, "click", cb)`) ALSO aborts the underlying browser operation synchronously when the Exp scope cancels!
2. **`Async.onCancel(cb: () -> Unit) -> (() -> Unit) ! {Async}`**:
   - Directly exposes `onC($fiber.scope, cb)` for deterministic cancellation of non-AbortSignal host operations (WebSockets, `requestAnimationFrame`, custom observers, timers).
3. **Scoped Host Resources**:
   - Event listeners, `MutationObserver`, `ResizeObserver`, `IntersectionObserver`, `AbortController`, and reactive roots implement `close(self)` (or `defer`), compiling directly to `try { ... } finally { el.removeEventListener(...); }` / `obs.disconnect()` with zero runtime container.

---

## 4. Authoritative Web IDL & `.d.ts` Binding Pipeline

### 4.1 Reproducible WebRef Web IDL Generator (`tools/gen_web_bindings.mjs`)
- **Authoritative Sources**:
  1. `@webref/idl` (pinned in `web/toolchain/package.json`) — official W3C/WHATWG Web IDL snapshots parsed via `webidl2`.
  2. `@mdn/browser-compat-data` — official Chrome/Firefox/Safari compatibility status per interface & member.
  3. TypeScript `lib.dom.d.ts` — supplemental narrowings (e.g., `createElement("div") -> HTMLDivElement` tag map, event-name-to-Event-type map).
- **Deterministic Outputs**:
  - `stdlib/web/*.exp`: Modular, tree-shakeable bindings partitioned by domain (`dom`, `html`, `svg`, `mathml`, `cssom`, `css_typed_om`, `events`, `input`, `components`, `observers`, `scheduling`, `network`, `storage`, `workers`, `graphics`, `binary`, `platform`, plus `web.exp` convenience entrypoint).
  - `stdlib/web/coverage-manifest.json`: Machine-generated manifest recording WebRef package version, spec count, total interfaces, dictionaries, enums, callbacks, typedefs, members (properties/methods/constructors/constants), browser compatibility summary (Baseline / Chrome / Firefox / Safari), and an explicit `unsupported` array documenting every skipped Web IDL feature with exact spec, name, and reason (e.g., deprecated legacy getters, unstandardized experimental mixins, non-JS-representable exotic legacy callers).
  - `docs/web-api-coverage.md`: Auto-generated coverage & compatibility report with regeneration instructions for incorporating future `@webref/idl` releases.
- **Verification**: Every generated `stdlib/web/*.exp` file must pass `./build/exp check`, and generated JS for representative DOM/Events/Fetch/Canvas/WASM snippets is diffed against optimally hand-written vanilla JS to guarantee 0 runtime wrapper overhead.

### 4.2 TypeScript `.d.ts` → `.exp` Binding Generator (`tools/dts_to_exp.mjs`)
- Uses the real `typescript` compiler API (`ts.createProgram`) to parse any npm package's `.d.ts` files and emit idiomatic, strongly typed `#extern(js, module: ...)` Exp declarations (`opaque` interfaces with `extends`, structural dictionary types, functions, methods, getters/setters, constructors, async Promises).
- Verified in conformance tests against real `.d.ts` modules.

---

## 5. Production Reactive Web Framework Built 100% in Exp (`web/framework/`)

Built **entirely in Exp** with zero hand-written JS shims:
1. **`reactive.exp`**: Push-pull diamond-glitch-free fine-grained reactive core (`createRoot`, `createSignal`, `createMemo`, `createEffect`, `createRenderEffect`, `batch`, `untrack`, `onCleanup`, `createContext`/`useContext`, `createResource` with `Async.scope` + `Async.signal()` automatic abort on refetch/dispose). Uses `mut` structs + `MutArray` observer/source slots for O(1) monomorphic updates and zero allocations on steady-state writes.
2. **`dom.exp`**: Static `<template>` cloning (`createTemplate(html)` → lazy `<template>.content.cloneNode(true)`), direct `firstChild`/`nextSibling` node navigation, fine-grained text/attribute/class/style bindings, delegated root event listeners (`delegateEvent`), keyed list reconciliation (`reconcileKeyed` with head/tail fast paths + LIS minimal DOM moves), conditional `<Show>`, and ARIA accessibility primitives (`rovingTabindex`, `focusTrap`, `ariaDialog`, `ariaTabs`, `ariaCombobox`, `liveAnnounce`).
3. **`ssr.exp` & `hydrate.exp`**: Fast HTML string/array-buffer SSR, `ReadableStream` streaming SSR with async boundaries, and zero-recreation client hydration claiming existing server-rendered DOM nodes.
4. **`web/vite-plugin-exp/`**: Lightweight Vite/esbuild plugin compiling `.exp` files on the fly with source maps, CSS/asset passthrough, and tree-shaking.

---

## 6. Real-World Verification & Benchmark Architecture

1. **Real-World Exp Workloads (`tests/browser/apps/`)**:
   - **Keyed Table (js-framework-benchmark parity)**: 1k/10k row create, replace, partial update (every 10th), select, swap rows 1 & 998, remove, append 1k, clear.
   - **Reactive Telemetry Dashboard**: Diamond dependency graph, live streaming updates, filters, Canvas 2D / SVG sparkline + `requestAnimationFrame` animation loop.
   - **Interactive Text/Code Editor**: `Selection`/`Range`, keyboard shortcuts, undo/redo stack, clipboard, input responsiveness.
   - **Accessible Custom Controls**: WAI-ARIA Tabs, Modal Dialog (focus trap + Escape + restore), Combobox/Listbox (roving tabindex + `aria-activedescendant` + live region), Drag & Drop.
   - **Full Platform Integration App**: Streaming `fetch` + `ReadableStream` + `Async.scope`/`AbortSignal` abort, Shadow DOM + Constructable Stylesheets + Custom Element, `MutationObserver`/`ResizeObserver`/`IntersectionObserver`, IndexedDB + `localStorage` + OPFS persistence, WebAssembly module instantiation + shared `Int32Array` linear memory, and SSR + Streaming SSR + Hydration round-trip.
2. **3-Browser Conformance Suite (`tests/browser/run_browser_tests.mjs`)**:
   - Executes every workload and independent correctness oracle in real **Chromium, Firefox, and WebKit** via Playwright — verifying DOM structure, exact text/attributes, ARIA states, focus movement, observer callbacks, stream abort, storage persistence, WASM execution, hydration node identity (`===`), and zero uncaught console/page errors.
3. **Head-to-Head Benchmark Suite (`benchmarks/web/run_web_bench.mjs`)**:
   - Identical keyed-table & reactive-dashboard workloads + identical correctness oracles compiled with production builds for:
     - **Exp (our framework, 100% Exp)**
     - **Optimized Vanilla JS** (template cloning + keyed reconciliation)
     - **SolidJS** (compiled with real `babel-preset-solid` + `esbuild --minify`)
     - **Svelte 5** (compiled with real `svelte/compiler` runes mode + `esbuild --minify`)
   - Measures in real Chromium (CDP metrics + `PerformanceObserver` + `MutationObserver` + `performance.memory` / CDP `HeapProfiler`): startup, mount, 1k create, 1k replace, partial update, select, swap, remove, clear, input-to-paint latency, exact DOM mutation count, heap usage & GC delta, idle CPU, and minified + gzipped bundle size.
   - Generated JS for hot paths is diffed directly against Vanilla JS to verify zero avoidable overhead.

---

## 7. Implementation Milestones & Verification Gates

| Milestone | Deliverables | Gate |
|---|---|---|
| **M1** | Design doc (`05-web-platform-integration.md`) + `web/toolchain` setup + Playwright 3-browser install | All 3 Playwright browsers launch cleanly |
| **M2** | Opaque host types (`#extern(js, type:, extends:)`), full `#extern` binding kinds (`get`/`set`/`new`/`val`/`index_*`/`raw`/`null_none`/`variadic`/`omit_undefined`/`instanceof`/imports), unboxed `Option<Opaque>`, identity `===`/`refEq`, affine opaque `close`, lazy `Async.signal()`/`Async.onCancel()` | `tools/lint.py`, 14/14 `odin test`, 207+ conformance tests, new FFI & AbortSignal tests PASS |
| **M3** | `mut` struct fields, `MutArray`/`MutMap`/`MutSet`/`WeakMap`/`WeakSet`/`WeakRef`/TypedArrays, `JsUnion`, O(N) `List.map`/`filter`, function & HOF inlining, atomic literal inlining, `use` capture trimming, `Dict_Make` hoisting, `/*#__PURE__*/`, multi-source Source Map v3 | `tools/run_tests.py` PASS + `tools/bench.py` **19/19 PASS** (zero regression on B1–B14!) |
| **M4** | Reproducible `@webref/idl` + MDN BCD binding generator (`tools/gen_web_bindings.mjs`), full `stdlib/web/*.exp` suite, `coverage-manifest.json`, `docs/web-api-coverage.md`, `tools/dts_to_exp.mjs` | Every `stdlib/web/*.exp` passes `exp check`; generated JS matches vanilla JS 1:1 |
| **M5** | Exp reactive web framework (`web/framework/`: `reactive.exp`, `dom.exp`, `ssr.exp`, `hydrate.exp`) + `web/vite-plugin-exp/` | Unit + T0 + Node + Bun + browser checks PASS |
| **M6** | Real-world Exp web apps + 3-browser Playwright suite (Chromium, Firefox, WebKit) + Vanilla/SolidJS/Svelte 5 benchmarks + profiling hillclimb | 3/3 browsers PASS; competitive/beating SolidJS & Svelte 5; close to vanilla JS floor |
| **M7** | World-class Astro site redesign (`site/`, zero AI-isms, live Exp web demos, SVG charts, rebuilt `exp.wasm`) via dedicated subagent | `astro check` 0 errors, `tsc` 0 errors, `EXP_FORCE_WASM=1 pnpm run build` PASS |
| **M8** | Fresh adversarial audit, fix every verified bug, run all test/fuzz/bench/browser gates, commit & push | 100% green across all native, JS, TS, C99, fuzz, bench, browser, and site gates |
