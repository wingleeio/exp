# Design Note 03: Verified Core IR, `T0` Reference Evaluator, and Zero-Overhead JavaScript Backend

**Status:** Phase 1 Design Review — Revision 2 (`EXP_STYLE.md` Rules 1.11–1.14)  
**Scope:** Target-agnostic Verified Typed Capability-Passed Core IR (`§11`), independent `T0` Definitional Reference Evaluator (`§11.6, §18`), Zero-Overhead ES2022+ JavaScript Backend (`§12`), fused Source Map v3 & strict `.d.ts` emission, and Interchangeable Backend Contract (`§15`).  
**Budgets governed:** `B1` (≤ 1.05× hand-written JS), `B2` (0 runtime bytes for pure modules), `B3` (≤ 1.05× service call, 0 allocs), `B4` (≤ 1.15× sync `Fail<E>`, 0 `Error` allocs), `B5` (≤ 0.25× Effect-TS time/allocs, ≤ 0.15× gzip bundle), `B6` (0 `Promise`/microtask on sync instantiation), `B7` (≤ 8 KB min / ≤ 3 KB gzip full runtime), `B8` (≥ 500k LOC/s), `B11` (≤ 1.5 KB/LOC RSS).

---

## 1. Problem Statement and Performance Target

Exp must simultaneously achieve two goals that existing effect languages treat as opposing:
1. **Semantic parity across interchangeable backends (`§11, §15`):** One clean, typed, capability-passed Core IR validated against an independent definitional interpreter (`T0`) with **zero JavaScript semantics leaking into Core IR**, ready for a Phase 5 WebAssembly or native backend without touching the frontend.
2. **Hand-written JavaScript speed (`B1–B7`):** Algebraic effects, dependency injection (`handle ... with`), exact typed errors (`Fail<E>`), affine cleanup (`defer`/`close`), exact 64-bit `Int` arithmetic, and colorless `Async` must compile away into idiomatic, monomorphic ES2022+ JavaScript paying **zero runtime cost** for unused abstractions.

On the compiler side, Core IR lowering, optimization, verification, and JS + Source Map + `.d.ts` emission target a floor of **850–1,250 cycles/LOC** (**2.8–4.1 M LOC/s**) and **~300 B/LOC** live in `compilation` arena (+ ~60 B/LOC peak transient `pass_scratch`). Combined with Note 01 (~400 cyc/LOC, 130 B/LOC) and Note 02 (~1,900–2,750 cyc/LOC, 340 B/LOC, ~100 B/LOC peak transient `pass_scratch`), the **full cold single-core pipeline floor is 3,150–4,400 cycles/LOC (795k–1.11M LOC/s vs `B8` 500k LOC/s)** at **~870 B/LOC peak RSS (vs `B11` 1,536 B/LOC)**.

---

## 2. Survey of Fastest Existing Backends and Effect Runtimes (Rule 1.12)

| System | IR & Lowering Strategy | Target Data Layout & Control Flow | Effect / Error Cost on JS | Ceiling / Limitations vs Exp Budgets |
|---|---|---|---|---|
| **ReScript** | Typed AST → Lambda IR → JS IR → ESM | Monomorphic records, integer-tag variants, niche-unboxed `option` (`undefined` + nested wrapper), Maranget `switch`, zero-cost abstract types | None (no algebraic effects); 32-bit `\| 0` silent wraparound ints | Best-in-class pure JS (~1.00–1.05×), **whose niche-unboxed `Option` and monomorphic layout Exp adopts/refines**, but lacks effects/affine cleanup and breaks 64-bit exact `Int` semantics. |
| **Gleam** | Typed AST → ESM JS + `gleam.mjs` | Linked-list `List`, class-boxed `CustomType` (`new Ok(...)`), always-imported runtime | `Result` allocates wrapper objects on every fallible step | Clean JS, but mandatory runtime import violates `B2`, cons lists and class boxing hurt `B1`/`B4`. |
| **Koka** | Core IR + Perceus RC + evidence-passing / yield-bubbling | Evidence vectors (`$evv`), direct-style calls with `$yield` checks bubbling continuation frames | Per-effect evidence lookup, `$yield` check on every effectful call, multi-alloc yield frames | High JS runtime footprint and yield/evidence overhead compared to direct JS calls, `$FAIL` sentinels, and native `async`/`await` (`B3`, `B4`, `B6`, `B7`). |
| **Effekt** | Typed capability-passing Core IR → multi-backend (JS, Chez, LLVM) | Capabilities passed as explicit parameters; JS uses monadic/CPS `$effekt` trampoline | Direct capability passing, but control effects route through CPS runtime | Strongest multi-backend Core IR foundation, **which Exp builds upon**—adding orthogonal `Effect_Flags` + O(1) `Abi_Mode` cloning so pure/service/loop/`Fail` emit zero CPS and `Async` lowers to native `async`/`await` (`B6`). |
| **Flix** | Monomorphized Core IR → JVM bytecode with tail-call & effect frames | JVM primitive specialization + boxed generic ADTs; effect handlers via frame unwinding on JVM | Targets JVM bytecode (no zero-overhead JS backend); handler frame overhead on non-tail effects | Validates restrictable variant bitsets and explicit effect compilation, but JVM-only target and heavy handler frames cannot satisfy JS `B2`/`B7`. |
| **OCaml 5 (`js_of_ocaml`)** | Native: segmented heap fibers (one-shot untyped effects). JS (`js_of_ocaml`): bytecode → JS with `--effects=cps` or `--effects=double-translation` | Boxed OCaml blocks/arrays on JS; double-translation emits direct + CPS copies | Untyped effects prevent static `Async`/service specialization; double-translation roughly doubles code size; strictly one-shot | Double-translation validates isolating CPS from direct code, **which Exp sharpens via static `Effect_Flags` reachability** (converting only the tiny Tier-5 closure, supporting both one-shot and multi-shot, and emitting 0 B for pure modules). |
| **esbuild** | Flat index-addressed JS AST → single-pass byte builder | Inline Base64-VLQ Source Map v3 during printing; zero intermediate strings | N/A (JS bundler) | Fast pre-sized byte-builder emitter; **Exp adopts its single-pass buffer + fused VLQ approach directly over Core IR**. |
| **oxc (`oxc_codegen`)** | Rust arena JS AST → pre-sized byte buffer + fused Source Map v3 with fast ASCII/UTF-16 column tracking | Zero intermediate strings, fast line-table lookup, ~3–5 M LOC/s emit throughput | N/A (JS/TS compiler) | Confirms single-pass byte-buffer + fast line-table Source Map v3 ceiling (~200–350 cyc/LOC), which Exp exceeds in Odin by emitting directly from flat `u32` Core IR with no JS AST pass. |
| **Effect-TS** | Pure TS runtime monad (`Effect`, `FiberRuntime`, `Layer`, `Context`, `Exit`, `Cause`, `Scope`) | Heap-allocated AST nodes per combinator, runtime `Context` map lookup, fiber loop | Heavy per-op allocations, 30–60 KB+ gzipped runtime bundle | Establishes the `B5` parity bar that Exp beats by **≥ 4× speed/allocs and ≥ 6.7× smaller bundle** via compile-time elaboration. |

### Rejected Architectural Alternatives

- **Flat CFG / SSA as the single shared Core IR:** Rejected — reconstructing structured JS `if`/`switch`/`for`/`try-finally`/`async-await` (and Wasm structured control flow) from arbitrary CFG blocks requires Relooper/Stackifier state machines (`while (1) switch ($s)`), destroying V8/JSC optimization (`B1`) and bloating output (`B7`). **Structured ANF Core IR** maps 1:1 to JS, Wasm, and `T0`, and lowers cleanly to SSA/CFG for native targets in one linear pass.
- **Linear `Effect_Tier` enum instead of orthogonal `Effect_Flags`:** Rejected — cannot represent compositions like `{Async, One_Shot}`, `{Service, Fail}`, or `{Abortive}` cleanly without losing specialization or forcing unnecessary `async`/CPS machinery.
- **JS `function*` generators for Tier 5 `with resume`:** Rejected — strictly one-shot (cannot support multi-shot `Choose.pick()` per `LANGUAGE.md §6`) and allocates `{ value, done }` iterator results per yield.

### 2.1 Quantitative Per-Option Floor Comparisons (Rule 1.12, 14.10)

All JS runtime estimates assume warmed-up V8 (TurboFan) / JSC (FTL) on a 3.5 GHz x86-64/ARM64 core:

#### (a) Synchronous `Fail<E>` Lowering (`B4`)

| Option | Happy-Path Cost / Call | Raise+Handle Cost | Heap Allocs (Happy / Fail) | Runtime Bytes | Verdict |
|---|---|---|---|---|---|
| **1. Intra-proc labeled `break`** (`$fail0: { ... break $fail0; }`) | **0 ns (0 checks)** | **~0.5–1.0 ns** | **0 / 0** | **0 B** | **Chosen for intra-procedural `Fail<E>`** (0 overhead, preserves `B2`) |
| **2. Unboxed `$FAIL` Symbol sentinel + `$err` slot** | **~0.6–1.0 ns** (1 pointer-eq branch) | **~2–4 ns** | **0 / 0** | **~120 B min** | **Chosen for inter-procedural `Fail<E>`** (beats tagged-result JS on `B4`!) |
| **3. Tagged-result `{ $ok, $v }` object** | **~3–5 ns** (non-inlined alloc) | **~4–6 ns** | **1 / 1** (~24 B) | **0 B** | Rejected — young-gen GC pressure on every non-inlined happy-path return |
| **4. Pre-allocated sentinel `throw $obj`** (no `Error`) | **~0.3 ns** (0 checks) | **~45–90 ns** (engine unwind) | **0 / 0** | **~40 B min** | Rejected for `Fail<E>` (slow fail path violates `B4` raise-and-handle), **chosen for inter-proc `Abortive` (`escape`)** where abort is rare & non-local |
| **5. `throw new Error(...)`** | ~0.3 ns | **~1,500–4,000 ns** | 0 / 1 (+ stack) | 0 B | Rejected — ~200× over `B4` budget, violates zero-`Error` rule |

#### (b) Exact 64-Bit `Int` Lowering (`B1`, Rule 12.7)

| Option | Proven-Safe Loop (`+`/`*`) | Unproven Dynamic Loop (`+`/`*`) | Tight 64-bit Bitwise/Wrapping Loop | Allocs / Op | Verdict |
|---|---|---|---|---|---|
| **1. Static `Int_Range` + Speculative `int32`/safe-`number` + exact `BigInt` bailout** | **~0.3–0.6 ns** (native `int32`/f64) | **~0.8–1.5 ns** (1 range/i32 check, 0 `BigInt`) | ~12–28 ns (slow `BigInt` unless Option 3) | **0** (safe), 1 (`BigInt` slow) | **Chosen primary strategy** — exact 64-bit semantics on all inputs + `B1` ≤ 1.03× JS speed |
| **2. Static `Int_Range` only + `BigInt` fallback** | ~0.3–0.6 ns | **~12–28 ns** (~15–30× slower!) | ~12–28 ns | 0 (proven), **1** (unproven) | Rejected — fails `B1` on any function taking unbounded `Int` params (e.g., `fib(n)`, `sum(xs)`) |
| **3. Unboxed `(lo, hi)` 32-bit `int32` pair** (loop-local scalar replacement) | ~1.5–4 ns (overkill vs `int32`) | ~2–5 ns (carry overhead) | **~1.5–5 ns** (`^`/`&`/`\|`/`+%`/`>>>` = 2–6 cyc; `*%` = 12–16 cyc) | **0 allocs** | **Chosen loop-local specialization** exclusively for tight 64-bit wrapping/bitwise loops (`B15`-gated; `BigInt` fallback per Rule 15.2) |

#### (c) Tier 5 (`with resume`) Continuation Lowering (`B7`)

| Option | Non-Yielding Call (inside Tier 5) | Yield / Multi-Shot Step | Heap Allocs / Call | Runtime Size | Verdict |
|---|---|---|---|---|---|
| **1. Bounce-every-call trampoline** | ~18–30 ns | ~18–30 ns | 1 thunk (32–48 B) / call | ~280 B min | Rejected — unnecessary thunk allocation on shallow CPS calls |
| **2. Bounded-depth direct CPS + trampoline ($D = 64$)** | **~3–6 ns** (direct call up to depth 64) | **~5–10 ns** | **~0.016 bounce/call** (64× fewer) | **~340 B min** (+ ~140 B `Async_Cps`) | **Chosen** — O(1) bounded JS stack, fast multi-shot, minimal `B7` footprint |
| **3. Koka-style direct-style yield-bubbling** | ~2–4 ns (1 yield-flag branch) | **~25–45 ns** (lazy frame reification) | 0 (non-yield), **2–3/frame** (yield) | ~1,300–1,800 B min (+ 2–3× codegen bloat) | Rejected — Exp Tiers 0–4 already keep 99% of code direct-style; inside Tier 5, Option 2 is 4–5× faster on yields and ~4× smaller (`B7`) |

#### (d) `Option<T>` Representation (`B1`, `B3`, `B5`)

| Option | Monomorphic `Some(v)` / `None` | Polymorphic / Nested `Option` | Heap Allocs (`Some(v)`) | `.d.ts` Ergonomics | Verdict |
|---|---|---|---|---|---|
| **1. Uniform boxed `{ $tag: 0 }` singleton / `{ $tag: 1, _0: v }`** | ~3–5 ns (non-inlined), ~0.5 ns (inlined) | ~3–5 ns | **1 alloc** (~24 B) on every non-inlined `Some(v)` | Tagged union | Rejected — allocates on every non-inlined `Cache.get`/`Map.get` hit (hurts `B3`, `B5`) |
| **2. Niche-unboxed (`undefined` / raw `v` + `$opt` nesting sentinel)** | **~0.5 ns** (`o === undefined`) | ~2–4 ns (`$some`/`$val`) | **0 allocs** for all non-nested `T`, **0 allocs** for `None`/`Some(())`/`Some(None)` | **`T \| undefined`** for non-nested `T` | **Chosen** — 0 allocs on 99.99% of `Option` uses, 0 coercion across polymorphic boundaries, 0 B runtime for non-nested `Option` (`B2`) |

---

## 3. Execution Floor Estimates (`B1–B8`, `B11`, Rule 14.10)

| Budget | Metric | Budget Limit | Estimated Floor (Chosen Design) | Ratio (`floor / budget`) | Primary Limiting Factor |
|---|---|---|---|---|---|
| **B1** | Pure `.exp` compute vs hand-written JS (V8 & JSC) | ≤ 1.05× wall time | **1.00–1.03×** | 0.95–0.98× | Monomorphic shapes + speculative `int32`/safe-`number` + native `for`/`switch` |
| **B2** | Emitted JS runtime bytes for pure module | 0 bytes | **0 bytes** | Exact (0) | Export-rooted reachability + Tier-0 zero-import lowering |
| **B3** | Statically known service handler op vs direct JS call | ≤ 1.05×, 0 allocs | **1.00–1.02×, 0 allocs** | 0.95–0.97× | Compile-time wiring + devirtualization + niche-unboxed `Option` |
| **B4** | Sync `Fail<E>` raise-and-handle vs tagged-result JS | ≤ 1.15×, 0 `Error` allocs | **0.25–0.35× (intra-proc) / 0.70–0.90× (inter-proc), 0 allocs** | **Beats** tagged-result JS | Intra-proc labeled `break`; inter-proc unboxed `$FAIL` sentinel |
| **B5** | Effect-TS parity workloads vs idiomatic Effect-TS | ≤ 0.25× time/allocs, ≤ 0.15× gzip | **~0.08–0.16× time, ~0.05–0.11× allocs, ~0.06–0.11× gzip** | 2–3× headroom | Zero runtime `Effect` AST, zero `Context` map, native `async`/`try-finally` |
| **B6** | Sync instantiation of effect-polymorphic helper | 0 `Promise`, 0 microtasks | **0 `Promise`, 0 microtasks** | Exact (0) | Mandatory $O(1)$ `Abi_Mode` cloning strips `Async` completely |
| **B7** | Full production JS runtime (every feature enabled) | ≤ 8 KB min / ≤ 3 KB gzip | **~6.64 KB min / ~2.55 KB gzip** | 0.81–0.85× | Granular tree-shakeable ES2022 helpers (incl. `Map`, `Vector`, `#extern` validators) |
| **B8 (Stage 3)** | Core IR lower + opt + verify + JS/map/`.d.ts` emit | Share of ≥ 500k LOC/s | **850–1,250 cyc/LOC (2.8–4.1 M LOC/s)** | ~16% of total `B8` | Flat 16 B/node SoA Core IR + single-pass virtual-reserved byte builder |
| **B11 (Full)** | Peak compiler RSS (Notes 01 + 02 + 03 + scratch) | ≤ 1,536 B/LOC | **~870 B/LOC** (`130 + 340 + 300 + 100`) | 0.57× | Cold `Core_Origin` split + `Int_Range` in `pass_scratch` |

---

## 4. Verified Typed Capability-Passed Core IR (`EXP_STYLE.md §11`)

### 4.1 Exact Flat SoA Representation, Orthogonal `Effect_Flags`, and Target-Agnostic Meta (`compilation` arena)

All handles are `distinct u32`; all slices are half-open `[start, end)`. **Exp language-wide invariant:** collection lengths (`List`, `Vector`, `Map`, `String`, `Bytes`) are bounded by `MAX_COLLECTION_LEN = 2^32 - 1` (`u32`), enforced identically by `T0`, the JS backend, and all Phase 5 backends (`Defect.Capacity_Exceeded` on overflow).

```odin
Core_Id       :: distinct u32
Core_Fn_Id    :: distinct u32
Core_Local_Id :: distinct u32
Core_Cap_Id   :: distinct u32

Effect_Flag :: enum u8 {
    Service,    // At least one tail-resumptive Service capability
    Fail,       // Performs or propagates typed Fail<E>
    Async,      // Performs or propagates root Async
    Abortive,   // Reachable under an inter-procedural zero-shot Abortive handler
    One_Shot,   // Reachable under a One_Shot_Control (with resume) handler
    Multi_Shot, // Reachable under a Multi_Shot_Control (with resume) handler
}
Effect_Flags :: bit_set[Effect_Flag; u8]

Abi_Mode :: enum u8 {
    Pure,       // direct synchronous call (pure or Service/Abortive only)
    Fail,       // synchronous fallible call (.Fail, no .Async, no resumable control)
    Async,      // infallible suspending call (.Async, no .Fail, no resumable control)
    Async_Fail, // fallible suspending call (.Async + .Fail, no resumable control)
    Cps,        // synchronous resumable-control call (.One_Shot / .Multi_Shot, no .Async)
    Async_Cps,  // suspending resumable-control call (.One_Shot / .Multi_Shot + .Async)
}

Handler_Shape :: enum u8 {
    Tail_Resumptive,
    Abortive,
    One_Shot_Control,
    Multi_Shot_Control,
}

Js_Binding_Kind :: enum u8 { Module, Global, Method }

Js_Extern_Meta :: struct {
    binding_kind:    Js_Binding_Kind,
    is_async_bridge: bool,
    module_sym:      Sym_Id,
    name_sym:        Sym_Id,
    throws_fail_ty:  Type_Id, // INVALID_TYPE => uncaught JS exception traps as Defect
}

Wasm_Extern_Meta :: struct {
    import_mod_sym:  Sym_Id,
    import_name_sym: Sym_Id,
}

Native_Extern_Meta :: struct {
    library_sym:     Sym_Id,
    symbol_sym:      Sym_Id,
    abi_kind:        u8,
}

Extern_Target_Meta :: union {
    Js_Extern_Meta,
    Wasm_Extern_Meta,
    Native_Extern_Meta,
}

Extern_Desc :: struct {
    fn_sym:      Sym_Id,
    param_types: Extra_Range,
    ret_type:    Type_Id,
    eff_row:     Row_Id,
    target_meta: Extern_Target_Meta,
}

Core_Data :: struct { a: u32, b: u32 }

Core_Origin :: struct {
    module_id: Module_Id, // preserved across cross-module inlining for Source Map v3
    span:      Byte_Span, // 8 B
} // 12 B cold

Core_Module :: struct {
    // Hot SoA node arrays (indexed by Core_Id; 0 = INVALID_CORE) -> exact 16 B/node (4 nodes/cache line)
    ops:        []Core_Op,         // 1 B/node (u8, <= 75 ops)
    flags:      []Core_Flags,      // 1 B/node (Unique_In_Place, Linear_One, Tail_Pos, May_Touch_Sync_Fail, ...)
    eff_flags:  []Effect_Flags,    // 1 B/node
    abi_modes:  []Abi_Mode,        // 1 B/node
    types:      []Type_Id,         // 4 B/node
    data:       []Core_Data,       // 8 B/node

    // Variable & descriptor tables
    extra:      []u32,             // args, cap_args, switch arms, fields (~2.0 u32/node = 8 B/node)
    const_pool: []u64,             // deduplicated i64/f64 bit payloads
    fns:        []Core_Fn_Desc,    // 32 B/fn (body, params, caps, eff_flags, abi_mode, fn_flags)
    locals:     []Core_Local_Desc, // 16 B/local (sym, type, provenance, ownership)
    externs:    []Extern_Desc,     // target-tagged foreign descriptors

    // Cold parallel source-origin table (untouched by opt/verify; read by diagnostics & Source Map v3)
    origins:    []Core_Origin,     // 12 B/node
}
```

**Concrete Stage-3 Memory Derivation (`~300 B/LOC` in `compilation`, assuming 32 src B/LOC and ~4.5 Core nodes/LOC):**
- Hot fixed SoA (`16 B/node × 4.5`): **72 B/LOC**
- Variable `extra` (`~2.0 u32/node × 4.5`): **36 B/LOC**
- Cold `origins` (`12 B/node × 4.5`): **54 B/LOC**
- `fns` (~5 B) + `locals` (~13 B) + `const_pool` (~2.4 B) + `externs` (~1 B): **~22 B/LOC**
- `Core_Module` subtotal = **~184 B/LOC** (+ ~26 B/LOC ~14% headroom for `Abi_Mode`/devirt clones = **~210 B/LOC**)
- Pre-sized output buffers (`js_buf` ~64 B + `map_buf` ~16 B + `dts_buf` ~10 B): **~90 B/LOC**
- **Total Stage 3 in `compilation` arena: ~300 B/LOC.**
- **`Int_Range` side table (`pass_scratch` only):** `Int_Range{min_i64, max_i64}` (16 B) lives strictly in `pass_scratch` in a compact `Int_Range_Map` populated **only for `Core_Id`s with `types[id] == TYPE_INT`** (~15–25% of nodes ≈ ~14 B/LOC transient; **0 B/LOC retained in `Core_Module`**).

**Exhaustive `Core_Op` Node Set (Structured ANF, Rule 8.4):**
- **Values & bindings:** `Const_Prim`, `Local_Get`, `Local_Set`, `Local_Decl`, `Closure_Make` (explicit captures + `Escape_Mode`), `Call_Direct`, `Call_Indirect`, `Tail_Call`, `Bin_Op`, `Unary_Op`, `Format_Value` (carries `Format_Spec` + canonical `Float` `-0.0`/`NaN` flag).
- **Records, variants & collections:** `Record_Make` (closed, canonical sorted order with defaults inserted), `Record_Get`, `Record_Update` (`Unique_In_Place` vs `Copy`), `Record_Extend_Open` / `Record_Restrict_Open` / `Record_Update_Open` (open-row scoped-label polymorphic operations), `Variant_Make`, `Variant_Tag`, `Variant_Field`, `Option_None`, `Option_Some`, `Option_Is_Some`, `Option_Unwrap`, `List_Make`, `List_Get`, `List_Set` (`Unique_In_Place` vs `Copy`), `List_Len`, `Vector_Op` (`New`/`Get`/`Set`/`Push`/`Pop`/`Len`), `Map_Op` (`New`/`Get`/`Set`/`Delete`/`Iter`/`Len` carrying `Ord` comparator), `Bytes_Op` (`New`/`Len`/`Get`/`Slice`/`Concat`), `Ref_New`, `Ref_Get`, `Ref_Set`.
- **Abilities:** Concrete ability calls (`Metric.format`, `Int.+`, closed-type `Show`/`Eq`/`Ord`) resolve during elaboration to direct `Call_Direct` / `Bin_Op` (0 dictionary overhead). Polymorphic `where a: Ability` functions receive explicit `Core_Cap_Id` dictionary parameters lowered via `Dict_Make` (static immutable vtable of `Core_Fn_Id`s) and `Dict_Call(dict, method_idx, args)`. Structural `Show`/`Eq`/`Ord` synthesize per-type functions on demand (only when reachable).
- **Control flow:** `Block`, `If`, `Switch` (compiled Maranget decision tree over dense tags/constants), `For_Range` (half-open/closed), `For_Slice`, `While`, `Loop`, `Break`, `Continue`, `Return`, `Escape_Block`, `Escape_Exit`, `Try_Finally` (unified affine resource closes + `defer` in strict LIFO order, with `Maybe_Moved` boolean drop guards).
- **Effects, `Async` & defects:** `Handler_Make` (flat struct of clause `Core_Fn_Id`s + captured state + `Handler_Shape`), `Handle_Scope` (topologically wired capabilities + body + `Handler_Shape`), `Perform_Op` (explicit `Core_Cap_Id`, op index, args, `Linear_One` flag), `Perform_Fail` (typed `err_type_id`, payload), `Resume_Call`, `Async_Prim` (`Scope`, `Spawn`, `Join`, `Cancel`, `Status`, `Sleep`, `Now`, `Yield`, `All`, `Race`, `Timeout`, `Retry`, `Parallel`, `Sem_New`/`Hold`, `Chan_New`/`Send`/`Recv`/`Close`), `Defect_Trap` (`Panic`, `Assert`, `Int_Overflow`, `Div_By_Zero`, `Out_Of_Bounds`, `Missing_Key`, `Capacity_Exceeded`, `Extern_Contract`), and `Extern_Call`.

### 4.2 Target-Independent Core IR Passes (Iterative Explicit Stacks, Rule 7.1–7.2)

Every lowering, optimization, verification, and emission traversal uses an explicit bounded stack in `pass_scratch` (`MAX_IR_DEPTH = 1_024`, 16 B/frame; exhaustion emits `E0790` — zero unbounded recursion):

1. **Mandatory $O(1)$ `Abi_Mode` Specialization (NEVER falls back across incompatible ABIs!):**
   - Computes concrete `Effect_Flags` and `Abi_Mode` (`Pure`, `Fail`, `Async`, `Async_Fail`, `Cps`, `Async_Cps`) per polymorphic instantiation via a deterministic fixed-point worklist.
   - Because `.Service` and `.Abortive` do not multiply calling conventions, each function produces **at most 6 `Abi_Mode` clones** (typically 1–2), strictly bounded by $\le 6 \cdot F$.
   - Sync instantiations of effect-polymorphic helpers clone into `Pure`/`Fail` with `.Async` stripped (`B6`); only functions transitively reachable under `One_Shot_Control`/`Multi_Shot_Control` clone into `Cps`/`Async_Cps`.
   - Exhaustion cannot occur for normal modules (linear in $F$), guaranteeing **zero unsafe calling-convention fallback**.
2. **Mandatory Concrete `Row.map`/`Row.fold` Unrolling & Optional Devirtualization (`MAX_DEVIRT_DEPTH = 16`, `MAX_DEVIRT_CLONES = 4_096`):**
   - Unrolls concrete `Row.map`/`Row.fold` unconditionally (bounded by `MAX_ROW_LEN = 256`).
   - Within a fixed `Abi_Mode`, inlines `Second_Class` literal-block combinators (`each`/`map`/`filter`/`fold`/`escape`, verifying `#inline_blocks` → `E0701`), devirtualizes statically known `Service` handlers into `Call_Direct` + scalar-replaced local state (`B3`), and monomorphizes concrete `Dict_Call` ability sites.
   - If `MAX_DEVIRT_CLONES` is reached on optional service/ability devirtualization, it falls back **within the identical `Abi_Mode`** to passing flat monomorphic handler/dictionary objects `{ op1, op2 }` — 100% sound, preserves `B2`/`B6`.
3. **`distinct` Erasure & Tail-Call Optimization:** Erases `Distinct_Wrap`/`Unwrap` to identity copies. Rewrites self-recursive `Tail_Call` (with zero enclosing `Try_Finally` or `Handle_Scope`) into `Loop` + reassignment; verifies `#tail` (`E0702`).
4. **Static `Int` Interval Analysis (`MAX_INTERVAL_WIDEN_ITERS = 4`):** Forward abstract interpretation writing `Int_Range{min_i64, max_i64}` into `pass_scratch` for `Int`-typed nodes from literals, `for i in 0..n`, `.length` (`[0, 2^32 - 1]`), bitwise masks, and branch refinements.
5. **Ownership-Provenance Uniqueness Analysis (`Unique_In_Place` vs `Copy`):**
   - Tracks forward **Ownership Provenance** (`Unique_Owned` vs `Shared`) combined with backward **Last-Use Liveness**:
     - **`Unique_Owned` sources ONLY:** fresh literals (`Record_Make`, `List_Make`, non-singleton `Variant_Make`, `Copy`-tagged updates), `Unique_Return` calls proved to return fresh values, or moved `Sink`/unique-callee parameters.
     - **Always `Shared` (NEVER `Unique_In_Place`):** non-`Sink` (borrowed) parameters, projections (`Record_Get`, `List_Get`, `Variant_Field`, `Map_Get`, `Vector_Get`), `Ref_Get`, module constants, closure captures, and `#extern` returns.
     - **Demotion to `Shared`:** aliasing copy (`y = x` while `x` stays live), storing into any aggregate/`Ref`/closure, OR **remaining live across ANY `Perform_Op` / call whose `Effect_Flags` includes `.Multi_Shot`** (banning in-place mutation across multi-shot continuations!).
   - Tags `Record_Update` / `List_Set` as `Unique_In_Place` **iff** target is `Unique_Owned`, overwritten in place with zero remaining live uses, and has not crossed a `.Multi_Shot` boundary.
6. **Effect-Flag / `May_Touch_Sync_Fail` Closure & Export-Rooted Reachability Pruning:**
   - Computes `Fn_Flag.May_Touch_Sync_Fail` (true if a function's body contains **any** `Perform_Fail` — even internally handled! — or an inter-procedural `Abortive` throw, or transitively calls any function with `May_Touch_Sync_Fail` or an unproved indirect callee). Used by the JS backend to emit GC-safe `$err` save/restore on every `finally` that could clobber an active `$FAIL`.
   - Marks intra-procedural `Fail<E>` / `escape` scopes (never escaping callee boundaries) for Tier-2 labeled-`break` lowering.
   - Prunes dead handlers, unused prelude helpers, and unreached functions from `export` roots (`B2`).

### 4.3 Internal Core IR Verifier (Rule 11.4, Explicit Stack `MAX_IR_DEPTH`)

Single $O(N)$ iterative pass enabled in all debug and test builds after lowering and after every optimization pass:
- Every `Core_Local_Id`, `Core_Fn_Id`, and `Core_Cap_Id` is bound in scope with exact matching `Type_Id`; zero unresolved `Var`/`Link` types remain.
- Every `Call_Direct`/`Call_Indirect` matches arity, argument types, capability slots, **exact `Abi_Mode`**, and `Effect_Flags` monotonicity.
- Every `Return` matches the enclosing function's return type and never occurs inside a closure/`do` block; `Break`/`Continue` target an enclosing loop; `Tail_Call` has zero enclosing `Try_Finally` or `Handle_Scope`.
- Every affine local is dropped/moved on 100% of paths, never used after move, and never live across a `.Multi_Shot` perform/call; no `defer` body contains `.Async`.
- **Independent `Unique_In_Place` invariant assertion:** Re-verifies ownership provenance, single last-use liveness, and absence of intervening `.Multi_Shot` operations on **every** `Unique_In_Place` node.

---

## 5. Independent `T0` Definitional Reference Evaluator (`§11.6, §18`)

`T0` is the sole semantic oracle for differential testing and fuzzing, sharing **zero** lowering or optimization assumptions with the JS backend:

- **Execution Model:** Explicit bounded CESK frame stack in Odin (`frames: []T0_Frame`, `MAX_T0_FRAMES = 16_384`, `MAX_T0_STEPS = 10_000_000`, Rules 7.1–7.2).
- **Exact Numeric & Collection Semantics:**
  - `Int`: native Odin `i64` with explicit checked `+ - *`, `MIN_I64 / -1`, `x / 0`, `x % 0` trapping immediately into `Defect.Int_Overflow` / `Defect.Div_By_Zero`; wrapping `+% -% *%` use explicit `u64` two's-complement wrap cast back to `i64`; shifts `<< >> >>>` mask shift counts modulo 64 (`k & 63`).
  - `Float`: native IEEE-754 `f64`, canonicalizing quiet `NaN` (`0x7FF8_0000_0000_0000`) and preserving `-0.0` sign in formatting (`"-0"`, `"-0.00"`) at every observation boundary.
  - Collections enforce `MAX_COLLECTION_LEN = 2^32 - 1`; immutable structural values (`Record` with scoped `(label, occ_index)` entries, `Variant`, `List`, `Vector`, `Map` sorted by `Ord`, `String`, `Bytes`) plus explicit `Ref` heap cells in a generational `T0_Store`.
- **Delimited Continuations & LIFO Unwinding:** `with resume` captures the exact slice of CESK frames up to the matching lexical `Handle_Scope` capability ID (one-shot moves; multi-shot deep-copies immutable frames). `Try_Finally` frames execute in strict LIFO order on normal exit, `Return`, `Break`, `Continue`, `Perform_Fail`, `Escape_Exit`, cancellation, and `Defect_Trap`.
- **Shared Deterministic Concurrency & Virtual Clock Contract (identical between `T0` and JS `exp test`):**
  1. **Monotonic Fiber IDs:** Every spawned fiber receives `fiber_id: u64` (`1, 2, ...`) in exact spawn order.
  2. **FIFO Ready Queue:** `Async.spawn` appends the child to the ready queue (parent runs until its next suspension point); `Async.yield()` appends the current fiber to the back.
  3. **Virtual Clock Min-Heap Tie-Breaking:** Timers order lexicographically by `(deadline_ns: i64, timer_seq: u64)` where `timer_seq` increments monotonically on each `Async.sleep`/`Async.timeout`. When the ready queue empties, Virtual Clock advances instantaneously to the earliest `deadline_ns` and enqueues all matching timers in ascending `timer_seq` order.
  4. **Waiter Queues:** `Channel` and `Semaphore` wake blocked fibers in strict FIFO order.
  5. **Fail-Fast Cancellation Tie-Breaking:** Inside `Async.scope`, the first child failure in scheduler execution order wins as the scope's re-raised error; active sibling fibers are cancelled in deterministic **reverse spawn order (LIFO)** and awaited to completion in spawn order.
- **Canonical Observation Trace:** Emits `T0_Trace { exit_kind, canonical_value, stdout_bytes, host_events, defect_code }` compared byte-for-byte against the JS backend on pinned V8 and JSC (`§18`).

---

## 6. Zero-Overhead ES2022+ JavaScript Backend (`EXP_STYLE.md §12`)

### 6.1 Engine-Friendly Data Representations (Rule 12.5)

- **Closed Records:** Fields always emit in **canonical UTF-8 sorted order** (`{ email, id, name }`). Known-row spreads emit flat fixed-shape literals (`{ age: 37, email: u.email, id: u.id, name: u.name }`) — single V8 Hidden Class / JSC Structure, zero `delete`, zero `Object.assign`, zero prototype mutation.
- **Scoped Duplicate Labels & Open-Row Polymorphic Records:**
  - Duplicate scoped labels (`Row_Entry.occ_index = k`) use canonical occurrence-suffixed keys: `occ_index == 0` → `"x"`, `occ_index == k > 0` → `"x$" + k` (`"x$1"`, `"x$2"`). Because `$` is illegal in Exp identifiers (`LANGUAGE.md §1`), zero collision with user field names is possible. Canonical key order sorts by `(label_name, occ_index)`.
  - Polymorphic open-row reads (`r.x`) emit plain `r.x` (outermost occurrence is always `"x"`, 0 helper cost).
  - Unspecialized open-row updates preserve `r`'s canonical key order; unspecialized open-row extension (`{ x: v | r }`) and restriction call `$recExtend(r, "x", v)` / `$recRestrict(r, "x")` (~240 B min, imported only when used) which shift `"x" ↔ "x$1" ↔ ...` while maintaining canonical sorted key order on every object.
- **Tuples:** Fixed-shape flat objects `{ _0: a, _1: b }` (monomorphic hidden classes, scalar-replaced by V8/JSC escape analysis).
- **Variants (Megamorphism-Safe Shape Policy):**
  - **All-nullary enums:** Unboxed integer constants `0, 1, ...` (0 heap allocs).
  - **≤ 4 payload constructors:** Compact integer `$tag` + canonical named fields (`{ $tag: 0, radius: r }`, `{ $tag: 1, w, h }`, matching `EXAMPLES.md §1`), staying inside V8/JSC's 4-entry polymorphic IC fast path; nullary ctors emit one frozen module singleton `const $None = { $tag: 0 };`.
  - **> 4 payload constructors:** Uniform positional slots `{ $tag: k, _0: a, _1: b, ... }` (padded with `undefined` to max arity when max arity ≤ 4, collapsing **all** constructors including nullary singletons into **1 single monomorphic Hidden Class**; grouped by exact arity when max arity > 4), eliminating megamorphic `switch (x.$tag)` ICs.
- **`Option<T>` (Niche-Unboxed):**
  - For any `T` statically known neither `Unit`, `Option`, nor polymorphic `Gen` (99.9% of uses: `Option<Int>`, `Option<User>`, `Option<String>`): `None` → `undefined`, `Some(v)` → `v`, match → `o === undefined` (**0 allocs, 0 runtime bytes**).
  - For `Option<Unit>`, nested `Option<Option<T>>`, and polymorphic `Option<T>` (including generic `List.get`/`Vector.get`/`Map.get` hits): uses frozen singleton `$SOME_UNDEF = { $opt: 0 }` and `$some(v)` / `$val(x)` (~130 B min) incrementing/decrementing `$opt` depth (`$` cannot collide with user records; `$some(v)` is an identity zero-alloc fast path for non-`undefined`/non-`$opt` values and is elided completely for monomorphic non-nullable element types). Because the encoding is bijective for every `Option^k<T>`, monomorphic `Option<Int>` passes directly to polymorphic `Option<T>` with **zero coercion and zero array copying**.
- **`distinct` types:** 100% erased (`UserId(5)` → `5`).
- **`List<T>`:** Native JS `Array` with direct `for (let i = 0; i < xs.length; i++)`; bounds-checked indexing traps on OOB; `Unique_In_Place` emits `xs[i] = v`, aliased emits `const $c = xs.slice(); $c[i] = v;`.
- **`Vector<T>`, `Map<K, V>`, `Bytes`, `Ref<T>`:**
  - `Ref<T>`: monomorphic `{ v: init }` (`r.v`, `r.v = x`, **0 runtime bytes**).
  - `Bytes`: native ES2022 `Uint8Array` (bounds-checked `u8` access, copy-on-write unless `Unique_In_Place`).
  - `Vector<T>`: persistent 32-way bit-partitioned radix trie (`$vec`, ~820 B min, imported only if used).
  - `Map<K, V>`: persistent sorted AA-tree (`$map`, ~1,220 B min, imported only if used) parameterized by Exp `Ord` comparator `cmp`, guaranteeing deterministic sorted key iteration.
- **Abilities & Maranget Decision Trees:** Concrete ability calls emit direct JS calls; polymorphic `Dict_Call` emits `dict.m0(x)` on static frozen method tables; Maranget decision trees emit dense JS `switch (x.$tag)` / `switch (x)` O(1) jump tables.

### 6.2 Exact 64-Bit `Int` Canonical Storage/ABI Contract & Speculative Fast Paths (`Rule 12.7`, `B1`)

1. **Canonical Internal Storage ABI (`Normalized Int`):**
   - Everywhere inside Exp (`List<Int>`, `Vector<Int>`, `Map<K, Int>`, `Option<Int>`, records, tuples, closures, polymorphic `T`, and internal Exp-to-Exp cross-module calls), every `Int` obeys one unique canonical form:
     - $x \in [-2^{53}+1, 2^{53}-1]$ (`[-9007199254740991, 9007199254740991]`): **always JS `number`** (never `-0`, never `bigint`).
     - $x \in [-2^{63}, -2^{53}] \cup [2^{53}, 2^{63}-1]$: **always JS `bigint`**.
   - Consequences: `List<Int>` stays V8 `PACKED_SMI_ELEMENTS`; `{ id: Int }` stores unboxed Smis; polymorphic `T` requires **zero conversion/boxing**; `a === b` is 100% exact across all $2^{64}$ values (disjoint domains + no `-0`); JS `< <= > >=` is natively exact across mixed `number`/`bigint`; `String(x)` is identical for both.
2. **Public JS/TS `.d.ts` `bigint` Boundary (Resolving the Export-Wrapper Contract):**
   - Public `.d.ts` exposes Exp `Int` strictly as `bigint` (exact 64-bit contract).
   - **Zero wrapper** for pure Tier-0 exports whose signature contains **no** `Int` (e.g., `export fn area(shape: Shape) -> Float` → `export function area(shape)` directly, `B2` = 0 B!).
   - **Explicit boundary wrappers ONLY** for exported functions taking/returning `Int` (or effectful exports, §6.7): internal Exp-to-Exp calls target `export function $fib(n)` (Normalized `Int`, 0 marshaling, excluded from `.d.ts`), while public `export function fib(n)` validates `typeof n === "bigint" && BigInt.asIntN(64, n) === n`, normalizes safe values to `number` on entry, calls `$fib`, and promotes to `bigint` (`typeof r === "bigint" ? r : BigInt(r)`) on exit—recursing structurally only when `Int` appears inside exported records, variants, tuples, options, or lists (while internal `$`-prefixed Exp-to-Exp calls pass Normalized `Int` structures zero-copy).
3. **Three-Tier Exact Arithmetic Lowering:**
   - **Tier A — Statically Proven Safe (`Int_Range` from `pass_scratch`):** Proven `[-2^31, 2^31-1]` lowers to direct 32-bit ops (`a + b`, `Math.imul(a, b)`, `a & b`, `(a / b) | 0`); proven `[-2^53+1, 2^53-1]` lowers to unboxed `number` ops with **zero overflow checks and zero `BigInt`**.
   - **Tier B — Speculative `int32` / Safe-`number` Fast Path + Exact Runtime `BigInt` Bailout:**
     - **32-bit hot loops:** Speculates `int32` inputs; `+`/`-`: `const r = a + b; if (r !== (r | 0)) /* bail */`; `*`: `const p = a * b, q = p | 0; if (p !== q) /* bail */` (exact because $\pm 2^{31}$ are exact binary64 floats, and `q` automatically clears `-0`!).
     - **Safe-int `+`/`-`/`*` and unary `-`:** On `typeof a === "number" && typeof b === "number"`, computes `const r = a + b;` (or `a - b`; `const r = (a * b) || 0;` on `*` and `(-a) || 0` on unary `-` to eliminate `-0`). By monotonicity of IEEE-754 binary64 rounding and exact representability of $\pm 2^{53}$, `r >= -9007199254740991 && r <= 9007199254740991` holds **if and only if** the exact integer result lies in $[-(2^{53}-1), 2^{53}-1]$ with zero rounding error! Outside that bound (or if either operand is `bigint`), bails out to the slow path: computes exact `BigInt`, traps via `if (BigInt.asIntN(64, br) !== br) $trapOverflow();` (catching `-(-2^63)` as well), and re-normalizes to `number` if `br >= -9007199254740991n && br <= 9007199254740991n`.
     - **Safe-int `/` and `%`:** Checks `if (b === 0) $trapDivZero();`. Computes `Math.trunc(a / b) || 0` (mathematically exact for **every** pair $|a|, |b| \le 2^{53}-1, b \ne 0$: at $2^m \le |a|/b < 2^{m+1}$ with ULP $u = 2^{m-52}$, $|a| < 2^{53} \implies b < 2/u \implies (b-1)/b < 1 - u/2$, so round-to-nearest-even can never round up to the next integer!) and `(a % b) || 0` (eliminating `-0`). Slow `BigInt` path checks `b === 0n` (`$trapDivZero`) and `a === -9223372036854775808n && b === -1n` (`$trapOverflow`), then re-normalizes.
     - **Wrapping `+% -% *%` & 64-bit bitwise:** Slow path uses `BigInt.asIntN(64, ...)` (and `BigInt.asUintN(64, a) >> BigInt(k & 63)` for logical `>>>`), re-normalizing the result.
   - **Tier C — Loop-Local Unboxed `(lo, hi)` `int32` Pairs (`B15`-gated):** For tight loops whose live `Int` accumulators use 64-bit wrapping/bitwise ops (`+% -% *% & | ^ ~ << >> >>>`), scalar-replaces accumulators into two `int32` locals `(lo, hi)` across the loop (converting once at loop entry/exit), achieving ~2–16 cyc/op and **0 `BigInt` allocs** (~4–10× faster than `BigInt`), with Tier B `BigInt` as the general fallback (Rule 15.2).
4. **`Float` NaN Canonicalization & `-0.0` Formatting Parity:** All arithmetic uses native IEEE-754 `number`. At observation boundaries (`Show`, interpolation, format specs, `Float.toBits`), `Number.isNaN(x)` canonicalizes to quiet NaN (`"NaN"` / `0x7FF8_0000_0000_0000`) and `Object.is(x, -0)` explicitly preserves the minus sign (`"-0"`, `"-0.00"` under `:.2`), matching `T0` byte-for-byte.

### 6.3 Exact Orthogonal Effect Lowering (Tiers 0–5, `Abortive`, `$FAIL`/`$CANCEL`, `Async_Cps`)

| Category (`Effect_Flags` / `Abi_Mode`) | Emitted ES2022+ JavaScript | Cost & Soundness Guarantee |
|---|---|---|
| **Tier 0 (`{}` / `Pure`)** | Plain `function f(a, b) { ... }`, native `for`/`switch`, 0 capability args | **0 runtime bytes (`B2`), 1.00–1.03× JS (`B1`)** |
| **Tier 1 (`.Service` / `Pure`)** | Topologically wired local `const`s + devirtualized direct calls; fallback passes flat fixed-shape `{ op1, op2 }` | **0 per-call allocs, 1.00–1.02× direct call (`B3`)** |
| **Tier 2 (Loops, blocks, intra-proc `escape`/`Fail`)** | Native `for`/`while`/`for (;;)`/`break`/`continue`/`return`; inlined `Second_Class` blocks; intra-proc `escape` & intra-proc `Fail<E>` → labeled `$blk0: { ... break $blk0; }` | **0 closure allocs, 0 `try/catch`, 0 sentinel traffic, 0 runtime bytes** |
| **Tier 3 (Inter-proc sync `.Fail` / `Fail`)** | **Unboxed Global Sentinel Protocol:** `const $FAIL = Symbol.for("exp.fail.v1")` (cross-bundle realm-wide singleton!) + `$err = { k: 0, v: undefined }`. Happy path returns unboxed `v`; `fail(e)` sets `$err.k = K; $err.v = e; return $FAIL;`. Callers check `if ($r === $FAIL) return $FAIL;`. Catch immediately copies & clears `$err.k = 0; $err.v = undefined;` (zero GC leaks!). | **0 `Error` allocs, 0 happy/fail wrapper allocs, ~0.70–0.90× tagged-result JS (`B4`)** |
| **Inter-proc `.Abortive`** (`Handler_Shape.Abortive`) | Pre-allocated frozen module sentinel `const $ABORT = Object.freeze({ $abort: 1 })` (NOT `new Error()`) + monotonic scope ID `$id = ++$abortSeq`. Sync writes `$abortSlot.{id, v}` (async writes per-fiber `$fiber.{abortId, abortV}`) and executes `throw $ABORT`. `handle` catches `if ($ex === $ABORT && slot.id === $id)`, extracts `v`, and clears `slot.id = 0; slot.v = undefined;` (GC-safe), rethrowing otherwise. | **0 `Error` allocs, 0 heap allocs on non-abort & abort paths, safe nested & fiber-safe across sync & async** |
| **Tier 4 (`.Async` / `Async`, `Async_Fail`)** | Native `async function f($fiber, ...args)`. **Per-fiber** `$fiber = { scope, errK: 0, errV: undefined, abortId: 0, abortV: undefined }` separate from **shared** `$scope = { cancelled: false, parent, clock, children }`. Cancellation unified into `$FAIL` via reserved `$CANCEL_KIND = -1` (bypassed by **all** user `Fail` handlers including `Error<U>`, intercepted only at `Async.scope`). Tier-4→Tier-3 calls bridge `$err` → `$fiber` atomically and clear `$err.v`. | **0 sibling error races, 0 `Promise` in sync clones (`B6`), single `$r === $FAIL` check** |
| **Tier 5 (`.One_Shot` / `.Multi_Shot` → `Cps`, `Async_Cps`)** | **Bounded-Depth Direct CPS ($D = 64$) + Explicit `$cf` Cleanup Stack:** Calls directly while `$d < 64`, returning `{ $t: 1, fn, ... }` bounce only at `$d === 64`. Pure sync uses `$run(step)` (**0 `Promise`s**); `.Async` + Tier-5 uses **`$runAsync($fiber, step)`** handling `{ $t: 2, p, k, onFail }` `Promise` suspension with cancellation. | **~3–6 ns/call, O(1) JS stack, 0 bytes outside `with resume`, full `Async`+CPS parity** |

**Exact Soundness Details for `$err` Save/Restore, Tier-4→Tier-3 Bridging, and Tier-5 `Try_Finally`:**
1. **GC-Safe `$err` Save/Restore on `finally`:** For **every** `Try_Finally` whose cleanup body has `May_Touch_Sync_Fail == true` (including cleanup that raises and *internally handles* a `Fail`, or performs an `Abortive` throw!), the emitter wraps cleanup:
   ```js
   const $ek = $err.k, $ev = $err.v; $err.k = 0; $err.v = undefined;
   let $exThrown = false;
   try { /* cleanup */ }
   catch ($ex) { $exThrown = true; $err.k = 0; $err.v = undefined; throw $ex; }
   finally { if (!$exThrown && $err.k === 0) { $err.k = $ek; $err.v = $ev; } }
   ```
   (Identical wrapper over `$fiber.errK / $fiber.errV` in `Async_Fail` when cleanup touches `Fail`.) Cleanup bodies with `May_Touch_Sync_Fail == false` emit plain `try { ... } finally { ... }` with zero wrapper.
2. **Tier-4 → Tier-3 Call Bridge:** Because JS executes synchronously between `await` points, every Tier-4 call to a Tier-3 (`Abi_Mode.Fail`) callee immediately bridges:
   ```js
   const $r = syncCallee(a, b);
   if ($r === $FAIL) { $fiber.errK = $err.k; $fiber.errV = $err.v; $err.k = 0; $err.v = undefined; return $FAIL; }
   ```
3. **Unified `$CANCEL_KIND = -1` Bypass:** Every `Fail` handler in `Async_Fail` (both constructor-specific and `Error<U>` catch-alls) guards `if ($fiber.errK === $CANCEL_KIND) return $FAIL;` so cancellation always unwinds user `Fail` handlers and executes LIFO `try/finally` up to the cancelling `Async.scope`.
4. **Tier-5 CPS `Try_Finally` Unwinding:** Any `Try_Finally` spanning a Tier-5 call/perform pushes an immutable cleanup frame `$cf = { fn: cleanupFn, prev: $cf }` (instead of broken JS `try/finally` across CPS returns!):
   - **Normal exit:** Pops `$cf` and runs `fn()` before invoking `$k`.
   - **Zero-shot abort (handler drops `resume`):** Handler wraps `resume` with `let $resumed = false`; on clause exit (via `try { ... } finally { if (!$resumed) $unwind($suspendedCf, $baseCf); }`), runs every pending frame in strict LIFO order.
   - **`Fail` / `$CANCEL_KIND`:** Unwinds `$cf` frame-by-frame up to the enclosing `Fail` handler or CPS boundary.
   - **Uncaught `Defect`:** `$run` and `$runAsync` wrap step execution in `try { ... } catch ($ex) { $unwind($activeCf, $rootCf); throw $ex; }` so defects also execute all CPS cleanups in LIFO order.

### 6.4 LIFO `try`/`finally` for Affine Drops, `defer`, and `Async.scope` Teardown (Rule 12.3)

- Per `LANGUAGE.md §7`, `defer` and `fn T.close(self)` are strictly **synchronous** (`Async` inside `defer` is rejected at compile time with `E0405`). Inside Tiers 0–4, every `Try_Finally` lowers to native lexical `try { ... } finally { ... }` with synchronous cleanup calls (`if ($drop_conn) Connection$close(conn);`).
- The **only** `await` inside a `finally` block is `Async.scope`'s structured concurrency teardown (`await $scopeJoin($childScope)`), which awaits all cancelled sibling fibers' LIFO cleanups so no fiber ever outlives its scope (`LANGUAGE.md §8`). Zero reliance on `FinalizationRegistry` or GC timing.

### 6.5 Complete Typed `#extern` Interop & Boundary Validation (Rule 12.8, `LANGUAGE.md §11`)

- `module: "node:fs/promises", name: "readFile"` → `import { readFile as $ext_readFile } from "node:fs/promises";`
- `global: "fetch"` → direct `fetch(...)`; `method: "text"` → direct `res.text()`.
- `async: true` → `const $r = await ...; if ($fiber.scope.cancelled) { $fiber.errK = $CANCEL_KIND; $fiber.errV = undefined; return $FAIL; }`.
- `throws: E` → wraps only the foreign call in `try { ... } catch ($ex) { ...; return $FAIL; }`; without `throws`, foreign JS exceptions propagate as Exp `Defect`s.
- **Complete Incoming Value Validation (untyped JS values never enter `.exp` unchecked; violations trap as `Defect.Extern_Contract`):**
  - `Unit`: ignores JS return value on `-> Unit`.
  - `Bool` / `Float` / `String` / `Bytes`: validates `typeof v === "boolean"` / `typeof v === "number"` / `typeof v === "string"` / `v instanceof Uint8Array`.
  - `Int`: accepts JS `number` satisfying `Number.isSafeInteger(v)` (normalized `v || 0`, so host APIs like `res.status: Int` work seamlessly!) OR JS `bigint` satisfying `BigInt.asIntN(64, v) === v` (normalized to safe `number` if in range); rejects non-integers, `NaN`, `±Infinity`, unsafe doubles, and >64-bit `bigint`s.
  - `Option<T>`: maps `null` or `undefined` → `undefined`, otherwise validates `T` (wrapping via `$some` if `T` can be `Unit`/`Option`).
  - `List<T>`: checks `Array.isArray(v)` and validates elements into a fresh defensive copy (preventing external JS mutation from aliasing Exp's immutable `List<T>`).
  - **Records vs `#extern(method:)` Host Handles:** Pure DTO records validate `v !== null && typeof v === "object"` and materialize a canonical sorted Exp record; host types used as `#extern(method: ...)` receivers (e.g., `JsResponse` in `EXAMPLES.md §8`) validate `v !== null && typeof v === "object"` and each declared field's type while preserving the underlying host object reference so method calls (`res.text()`) succeed.
  - **Variants & Functions:** Variants validate tag + payload fields; foreign functions check `typeof v === "function"` and wrap args/return with boundary marshalers.

### 6.6 Runtime Footprint Budget Breakdown (`B2`, `B7`)

Every helper lives in a granular, side-effect-free ESM export (`/*#__PURE__*/`), imported **only** when referenced by reachable Core IR:

| Runtime Module | Contents | Minified | Gzipped (indiv.) | Emitted for Pure Module? |
|---|---|---:|---:|---|
| Tier 0 (Pure) | Direct ES2022+ code | 0 B | 0 B | Yes (**0 B = `B2`**) |
| `$fail` | `Symbol.for("exp.fail.v1")`, `$err`, `$CANCEL_KIND`, `$trapOverflow`/`DivZero`/`Oob`/`Defect` | ~240 B | ~145 B | No |
| `$opt` | Nested/polymorphic `Option` (`$SOME_UNDEF`, `$some`, `$val`) | ~130 B | ~85 B | Only if nested/poly `Option` used |
| `$rec` | Open-row scoped-label `$recExtend`, `$recRestrict` | ~240 B | ~135 B | Only if unspecialized open-row used |
| `$extern` | Incoming JS boundary validators (`$vInt`, `$vArr`, `$vObj`, `$wrapEx`, `$trapExtern`) | ~380 B | ~200 B | Only if `#extern` used |
| `$fmt` | Structural `Show`/`Eq`/`Ord`, `-0.0`/`NaN` formatting, format specs | ~680 B | ~340 B | Only if called |
| `$vec` | Persistent 32-way radix trie `Vector<T>` | ~820 B | ~370 B | Only if `Vector` used |
| `$map` | Persistent sorted AA-tree `Map<K, V>` (`Ord` comparator + iterator) | ~1,220 B | ~500 B | Only if `Map` used |
| `$async` | `Async.scope`, `$fiber`, fail-fast LIFO cancel, `all`/`race`/`timeout`/`retry`/`parallel`/`Semaphore`/`Channel` | ~2,450 B | ~850 B | Only if `Async` used |
| `$cps` | Bounded-depth `$run`, `$runAsync`, explicit `$unwind` cleanup driver | ~480 B | ~230 B | Only if `with resume` used |
| **Total Production Runtime** | **All features enabled simultaneously** | **~6,640 B** (≤ 8 KB `B7`) | **~2,855 B sum / ~2,550 B combined** (≤ 3 KB `B7`) | — |
| `$vclock` (test-only) | Deterministic Virtual Clock + FIFO scheduler (`exp test`, never in prod) | ~720 B | ~320 B | Test builds only |

### 6.7 Single-Pass Byte Builder, Output Buffers, Export ABI, Fused Source Map v3, and Strict `.d.ts` (Rule 12.6)

- **Virtual-Reserved Output Buffers & Iterative Emitter (`compilation` arena, Rules 4.9, 5.6, 7.2):**
  - `js_buf`, `map_buf`, and `dts_buf` reserve virtual address space up front up to hard caps (`MAX_JS_OUTPUT_BYTES = 64 MiB`, `MAX_MAP_OUTPUT_BYTES = 32 MiB`, `MAX_DTS_OUTPUT_BYTES = 16 MiB`), committing pages on demand from pre-sized starts (`2×`, `0.5×`, `0.25×` `source_len_bytes`) and decommitting wholesale at compilation end. Exceeding any cap aborts cleanly with `E0791` leaving prior on-disk artifacts untouched (Rule 8.7).
  - The emitter walks Core IR via an explicit iterative stack (`MAX_IR_DEPTH = 1_024`) with zero intermediate string allocations, annotating pure top-level constants with `/*#__PURE__*/`.
- **Public JS/TS Export ABI vs Internal `$`-Prefixed Exp-to-Exp ABI:**
  - **Pure exports with no `Int` in signature:** Zero wrapper (`export function area(shape)` serves both public JS/TS and Exp-to-Exp).
  - **Exports taking/returning `Int` or carrying effects (`Async`, `Fail<E>`, `Service`):** Exp-to-Exp cross-module imports bind directly to internal zero-overhead `$`-prefixed ES exports (`$fib`, `$getText`, `$foo$async`, `$foo$cps`). The public export (`export function fib(n)`, `export async function getText(url)`) runs the thin boundary wrapper: validating/normalizing `bigint` `Int` args/results, initializing a root `$fiber`/`$scope` for `Async`, accepting explicit readonly handler records for `Service`, and converting unhandled `$FAIL` at the JS boundary into `{ readonly $ok: true; readonly value: T } | { readonly $ok: false; readonly error: E }` (0 `Error` allocs).
- **Fused Source Map v3 (Cross-Module Inlining Safe):**
  - Every `Core_Origin` preserves `(module_id, Byte_Span)` across cross-module inlining. Each referenced `module_id` maps to a dense `source_idx` in Source Map `sources[]` and precomputes `line_starts: []u32` once in `pass_scratch` (SWAR `\n` scan) with a `last_line_hint: u32`.
  - Resolving `(module_id, byte_offset)` checks `last_line_hint` and `last_line_hint + 1` in **O(1)** (fast path for sequential output), falling back to **iterative binary search** on `line_starts` whenever inlining, `defer` duplication, or desugaring jumps backward or across lines, then computes exact UTF-16 column (O(1) on ASCII lines) and appends Base64-VLQ tuples directly into `map_buf`.
- **Strict `.d.ts` Emission (Directly from Verified `Export_Table`, Gated by `tsc --noEmit --strict`):**
  - **All internal `$`-prefixed ABI exports are excluded from `.d.ts`** — only user-declared `export` symbols appear.
  - `Int` → `bigint`; `Float` → `number`; `Bool` → `boolean`; `String` → `string`; `Bytes` → `Uint8Array`; `Unit` → `void`.
  - Records → `export interface Name { readonly field: Type; ... }` (canonical order).
  - Tuples → `{ readonly _0: A; readonly _1: B; ... }` matching runtime layout 1:1.
  - Variants → numeric literal union (`0 | 1`) for enums; named fields (`{ readonly $tag: 0; readonly radius: number }`) for ≤ 4 payload ctors; positional fields (`{ readonly $tag: 0; readonly _0: number }`) for > 4 payload ctors (matching §6.1 1:1).
  - `Option<T>` → `T | undefined` for non-nested non-`Unit` `T`, or exact `ExpOption<T>` for generic/nested `Option`.
  - `distinct` types → branded TS types (`export type UserId = bigint & { readonly __exp_brand: "UserId" };`).
  - Exported functions → exact `Promise<T>`, `ExpResult<T, E>`, or `Promise<ExpResult<T, E>>` signatures.

---

## 7. Interchangeable Backend Contract and Zero-Leakage Audit (`EXP_STYLE.md §15`)

### 7.1 Backend Interface (Resolved Once at Compilation Start, Rules 8.3, 15.3)

```odin
Target_Kind :: enum u8 {
    Js_Es2022,
    // Phase 5 targets plug in here without changing Core IR or frontend:
    // Wasm_Gc,
    // Native_C,
}

Target_Caps :: struct {
    has_native_async:      bool,
    has_native_tail_calls: bool,
    has_gc:                bool,
    safe_fast_int_bits:    u8, // 53 for JS, 64 for Wasm/Native
}

Backend_Proc :: #type proc(
    core:       ^Core_Module,
    int_ranges: Int_Range_Map, // read-only pass_scratch table (Int nodes only)
    caps:       Target_Caps,
    arena:      mem.Allocator,
    scratch:    mem.Allocator,
) -> (Emit_Artifacts, Emit_Error)
```

Backends receive an immutable `^Core_Module` and read-only `Int_Range_Map` (Rule 11.3), never mutate Core IR, and never inspect AST or unification tables.

### 7.2 Zero JavaScript-Specific Leakage Audit (Phase 5 Readiness Proof)

| Semantic Domain | Core IR Representation (Target-Agnostic) | JS Backend Lowering | Phase 5 Wasm / Native Lowering |
|---|---|---|---|
| `Int` | Exact 64-bit signed trapping + wrapping `+% -% *%` + `Int_Range` (`pass_scratch`) | Normalized `Int` + speculative `int32`/safe-`number` + `BigInt` bailout + `(lo, hi)` loops | Native `i64` with overflow trap (elided via `Int_Range`) |
| `Float` | IEEE-754 binary64 + canonical quiet NaN & signed `-0.0` formatting contract | Native JS `number` + `Number.isNaN` / `Object.is(x, -0)` canon | Native `f64` + canonical NaN bitmask & signed-zero format |
| `Unit` / `Option` | Distinct `Unit` primitive & nominal `Option<T>` | `undefined`, niche-unboxed `undefined`/raw `v` + `$opt` sentinel | 0-byte unit, pointer-null niche / tagged struct |
| Records / Variants | Canonical `(label, occ_index)` sorted fields, open-row ops, dense `u32` tags | Monomorphic `{ a, b }` / `x$1`, ≤ 4 named vs > 4 positional `$tag` `switch` | Packed C/Wasm structs, dense `br_table`/jump table |
| Collections & `Ref` | `List`, `Vector`, `Map` (`Ord`), `Bytes`, `Ref`, language-wide `u32` length cap | `Array`, 32-way trie, AA-tree, `Uint8Array`, `{ v }` | Contiguous slices, persistent trees, heap/GC cells |
| Abilities | Direct `Call_Direct` (concrete) + `Dict_Make`/`Dict_Call` (polymorphic) | Direct call / static frozen vtable object | Direct call / static vtable struct or monomorphized fn |
| Effects & `Async` | `Effect_Flags`, `Abi_Mode`, `Handler_Shape`, `Perform_Op`/`Fail`, `Async_Prim` | Labeled `break`, `$FAIL`/`$CANCEL_KIND`, `$ABORT` sentinel, `async`/`$fiber`, bounded CPS | Multi-value status return, green fibers / WasmFX |
| Foreign Interop | Target-tagged union `Extern_Target_Meta` (`Js` / `Wasm` / `Native`) | ESM `import`, `globalThis`, `await`, `try/catch`, boundary validators | Wasm imports / C ABI `extern` |

**Audit Conclusion:** Zero JS quirks (53-bit `number` limit, `undefined`/`null`, `this`, prototype chains, JS `Error` stacks, JS-only extern fields) exist anywhere in the frontend or Core IR. Both `T0` and any Phase 5 backend execute directly over the identical verified Core IR contract (Rules 11.6, 15.1, 15.5).

---

## 8. Bounded Limits, Explicit Stacks, Allocators, and Deterministic Counters (`§4, §5, §7, §14.2`)

| Limit Constant | Value | Exhaustion / Fallback Behavior |
|---|---|---|
| `MAX_CORE_NODES_PER_MODULE` | `4_194_304` | Structured diagnostic `E0789` (no partial unsound emit) |
| `MAX_IR_DEPTH` | `1_024` (explicit stacks in lower, opt, verify, emit) | Structured diagnostic `E0790` (Rule 7.2, 7.4) |
| `MAX_ABI_MODES_PER_FN` | `6` (strictly $O(1)$ per function) | Hard mathematical bound — never falls back across ABIs |
| `MAX_DEVIRT_DEPTH` / `MAX_DEVIRT_CLONES` | `16` / `4_096` | Safe fallback within identical `Abi_Mode` to flat `{ op1, op2 }` / `Dict_Call` |
| `MAX_INTERVAL_WIDEN_ITERS` | `4` per loop | Widens cleanly to `[MIN_I64, MAX_I64]` (exact speculative/slow path) |
| `MAX_JS` / `MAP` / `DTS_OUTPUT_BYTES` | `64 MiB` / `32 MiB` / `16 MiB` | Virtual-reserved cap check; diagnostic `E0791`, prior outputs untouched |
| `MAX_COLLECTION_LEN` | `2^32 - 1` (Exp language-wide invariant) | Runtime `Defect.Capacity_Exceeded` identically in `T0` & all backends |
| `MAX_T0_FRAMES` / `MAX_T0_STEPS` | `16_384` / `10_000_000` | Structured `T0` fuel/stack diagnostic (never OS stack overflow) |

- **Allocators:** `compilation` owns `Core_Module` arrays and virtual-reserved `js_buf`/`map_buf`/`dts_buf` (decommitted wholesale at compilation end). `pass_scratch` owns `Int_Range_Map`, explicit traversal stacks (`lower`/`opt`/`verify`/`emit`), ABI/devirt worklists, provenance/liveness bitsets, per-module `line_starts`, and `T0` execution frames.
- **Deterministic counters (Rule 14.2):** `core_ir_nodes`, `abi_mode_clones`, `devirt_clones`, `specialized_handler_calls`, `unspecialized_handler_calls`, `unique_in_place_updates`, `proven_safe_int_ops`, `speculative_int_ops`, `bigint_ops`, `emitted_js_bytes`, `emitted_runtime_helpers`.

---

## 9. Review Checklist Against `EXP_STYLE.md`

- [x] **Complete 9-system survey** (ReScript, Gleam, Koka, Effekt, Flix, OCaml 5/`js_of_ocaml`, esbuild, oxc, Effect-TS) + **4 quantitative per-option floor tables** (`Fail<E>`, `Int`, Tier-5 trampoline, `Option<T>`) (1.12, 14.10).
- [x] **Exact 64-bit `Int` canonical ABI** (`Normalized Int` internal + explicit `bigint` boundary wrappers ONLY for exported `Int` fns) + speculative `int32`/safe-`number` fast paths with exact bailout + `(lo, hi)` 64-bit loop evaluation (12.7, `B1`, `B2`).
- [x] **Sound `$FAIL`/`$CANCEL` & GC safety:** `Symbol.for("exp.fail.v1")`, GC-safe `$err` save/restore on every `May_Touch_Sync_Fail` `finally`, per-fiber `$fiber` separate from shared `$scope`, Tier-4→Tier-3 bridge, unified `$CANCEL_KIND = -1` (1.1, 12.1, 12.3).
- [x] **Orthogonal `Effect_Flags` + $O(1)$ `Abi_Mode` cloning** separated from optional devirtualization, inter-proc `Abortive` `$ABORT` sentinel, and `Async_Cps` (`$runAsync`) composition (12.1, `B3`, `B6`).
- [x] **Sound `Unique_In_Place` provenance + `.Multi_Shot` ban** verified by Core IR Verifier, **Tier-5 CPS explicit `$cf` cleanup unwinding**, and **scoped-label canonical records** (11.4, 12.3–12.5).
- [x] **Zero JS leakage in Core IR** (`Extern_Target_Meta` union, language-wide `u32` collection length), concrete ~300 B/LOC SoA derivation with `Int_Range` in `pass_scratch`, explicit iterative stacks (`MAX_IR_DEPTH`), cross-module-safe Source Map v3, complete `#extern` validation, honest `B7` budget, and clean `.d.ts` excluding `$`-prefixed exports (4.9, 6.1, 7.2, 11.5, 12.6, 12.8, 15.1–15.5).
