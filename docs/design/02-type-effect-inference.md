# Design Note 02: Type, Effect, Error-Set, Escape, and Linearity Inference

**Status:** Phase 1 Design Review — Revised (`EXP_STYLE.md` Rules 1.11–1.14)  
**Scope:** Name resolution, module graph, HM type inference with level-based generalization and rigid skolems, scoped-label row polymorphism (records, effects, and dedicated error rows), polarized bitset-interval error sets (`Fail<T[A | B]>` & `Error<U>`), lexical capability passing with zero-bundle tunneling, capability classes, compile-time `handle ... with` dependency wiring, inferred per-closure/region escape modes, affine ownership & linearity polymorphism (`E¹`), coherent single-parameter abilities, higher-rank Rose-style row mapping (`Row.map`/`Row.fold`), DAG-consed Maranget decision trees, and split canonical interface hashing for incremental early cutoff.  
**Budgets governed:** `B3` (≤ 1.05× static service call, 0 allocs), `B6` (0 `Promise` on sync instantiation), `B8` (≥ 500,000 LOC/s full single-core pipeline), `B9` (≤ 5 ms incremental body edit on 50k-LOC workspace), `B10` (≤ 2 ms no-op rebuild), `B11` (≤ 1.5 KB/LOC peak RSS), `B12` (≤ 1.25× long-lived LSP memory).

---

## 1. Problem Statement and Performance Target

Static inference in Exp has two inseparable duties (`EXP_STYLE.md §1.1, §10`):

1. **Complete compile-time soundness:** Prove zero unhandled effects, zero escaped `Scoped_Control` capabilities (through closures, handlers, outer-local writes, or `Val`-kinded type variables), zero duplicated or leaked affine resources (including across loops, callbacks, partial moves, `defer`, and multi-shot resumptions `E¹`), polarized constructor-level `Fail<T[...]>` tracking/subtraction and open `Error<U>` catch-alls, exhaustive pattern matching relative to restricted constructor sets, and strict separation of expected errors from defects—without requiring annotations in ordinary code.
2. **Maximum runtime lowering ceiling:** Produce exact static metadata (purity, `can_fail`, concrete capability slots, capability classes, handler shapes, escape modes, affine drop points, `defer` LIFO scopes, ability dispatch targets, compiled Maranget decision DAGs, and selective cross-module specialization templates) so Core IR and backends (Note 03) eliminate runtime service containers, `Promise` wrappers, `Error` allocations, and closure environments. *(Mutable-value uniqueness analysis for in-place `Record_Update` / `List_Set` runs as a backward liveness + alias pass over verified Core IR in Note 03 §4.2, not during frontend type inference.)*

Within `B8`'s 7,000 cycles/LOC full-pipeline budget (3.5 GHz single core) and `B11`'s 1,536 B/LOC RSS ceiling, the inference + elaboration stage targets a floor of **1,845–2,695 cycles/LOC** (**1.30–1.90 M LOC/s**) and **~380 B/LOC** live in `compilation` arena (+ ~110 B/LOC peak transient `pass_scratch`), leaving >40% of cycles and memory for lex/parse (Note 01) and Core IR/JS emission (Note 03).

---

## 2. Survey of Fastest Existing Compilers and Effect Systems (Rule 1.12)

| System | Type & Effect Inference | Effect Passing / Isolation | Error Sets & Resources | Ceiling / Limitations vs Exp Budgets |
|---|---|---|---|---|
| **Koka** | Leijen scoped-label HM rows; linked-list row AST in Haskell | Runtime evidence passing (`evv` vector) with dynamic handler search; requires `mask` against accidental capture; Perceus RC | Standard sum-type errors; RC drop insertion | Dynamic `evv` lookup/rotation adds JS runtime cost for polymorphic rows; dynamic search permits accidental capture without `mask`; Haskell GC heap caps compile speed far below `B8`. |
| **Effekt** | Bidirectional checking with lexical capability passing, regions, and second-class blocks vs first-class closures | Lexical capability passing with zero-bundle closure tunneling; direct argument passing | Region-based capability escape safety; no restrictable error sets | Highest-ceiling effect passing model, **which Exp adopts and extends**; however Effekt requires explicit block/value syntax (`{f}` vs `f`) and explicit signatures rather than full HM + row + escape inference. |
| **Flix** | HM + Boolean-algebra effect polymorphism (`Pure`, `Impure`, `e1 + e2`, `¬e`) via Boolean unification; scoped `Region[r]`; **restrictable variants** | Boolean effect tracking over JVM bytecode | Bit-level/algebraic restrictable variants (`Flix` 2023) | Boolean unification can blow up exponentially on nested polymorphic effect terms (violates Rule 7.3) and runs on JVM. Exp adopts **restrictable variants** via $O(1)$ polarized bitset-interval constraints while replacing Boolean effect unification with $O(k)$ sorted scoped-label rows. |
| **Roc** | Rank-based HM + structural open/closed tag unions and records stored in flat SoA/arena union-find `Subs` table | None (no algebraic effects; host-provided platform tasks) | Structural tag unions; Perceus-style RC/morphing | Proves flat dense SoA union-find tables achieve C-like cache locality and high inference throughput—**an architectural pattern Exp adopts for `Type_Pool` / `Ctor_Set_Pool`**—but lacks algebraic effects, scoped handlers, and affine control-flow linearity (`E¹`). |
| **OCaml 5** | Level-based HM (OCaml core); effects are **untyped** | Runtime heap-allocated segmented fibers (one-shot delimited continuations) | Unhandled effects crash at runtime; no static separation of service vs control handlers | Zero compile-time effect checking; cannot specialize sync vs `Async`, cannot devirtualize service handlers, cannot reject escaped capabilities or multi-shot affine bugs, and fibers do not map directly to JS. |
| **Gleam** | Level-based HM in Rust (`Arc<Type>` tree) | None (no algebraic effects) | Explicit `Result(a, e)` without constructor subtraction | Clean and fast (~150–300k LOC/s), but `Arc<Type>` refcount/heap churn limits throughput and L1 locality; no effect/DI/resource inference. |
| **ReScript** | Level-based HM + row-polymorphic objects/variants (OCaml compiler core) | None | Manual `result` / JS exceptions | Fast compilation and great JS output, but lacks effect inference, capability safety, and affine resource checking; OCaml GC memory model. |
| **Effect-TS** | Encodes `Effect<A, E, R>` inside TypeScript structural types + `Layer`/`Context`/`Scope` | Runtime fiber interpreter, `Context` service map, `Exit`/`Cause` objects | Structural union `E` via TypeScript conditional types | TypeScript structural checking takes **seconds** on medium apps (quadratic/exponential conditional-type instantiation) and runtime carries heavy fiber/map/bundle overhead (`B5`). |
| **oxc / esbuild** | No HM or algebraic effect inference (JS/TS syntax/bundle domain; surveyed in Notes 01 & 03) | N/A | N/A | Relevant architectural bar for pass design: Exp adopts their flat index-addressed symbol tables, pre-sized bump buffers, and zero-allocation pass boundaries for name resolution and incremental hashing. |

### Alternatives Evaluated and Rejected Before Final Selection

- **Boolean-algebra effect unification (Flix):** Rejected — worst-case exponential SAT/BDD solving violates Rule 7.3 and breaks predictable `B9` ≤ 5 ms latency. Sorted scoped-label rows unify in $O(k_1 + k_2)$ linear time while preserving duplicate scoped handlers cleanly.
- **Dynamic evidence vectors (Koka) or runtime `Cap_Bundle` for row variables:** Rejected — Effekt-style lexical capability passing captures concrete capabilities in closures at definition time, giving **zero runtime vector lookup**, **zero `Cap_Bundle` argument forwarding** for row variables `e`, **automatic tunneling** without `mask`, and direct function-argument lowering (`B3`).
- **Naive `OR`-only error bitmasks & boolean `E¹` flags:** Rejected — symmetric `OR` destroys contravariant checking and polymorphic subtraction; a single boolean flag cannot distinguish multi-shot-required (`Lin_Multi`) from linear-one (`Lin_One`). Polarized `(lower, upper)` bitset intervals and 3-state linearity polymorphism (`Lin_Var` / `Lin_One` / `Lin_Multi`) preserve $O(1)$ bit-level speed with complete soundness.
- **Linked-list rows (`RowExtend(l, t, tail)`):** Rejected — causes $O(k^2)$ scans and pointer chasing. **Sorted flat `Row_Entry` arrays** merge in one sequential $O(k_1 + k_2)$ L1-resident pass and yield canonical field ordering for V8/JSC hidden classes and deterministic hashes.
- **Heap-allocated `Type` objects (`Arc<Type>` / `Box<Type>`):** Rejected — breaks linear cache streaming and violates Rules 5.1, 5.8, and 6.4.

---

## 3. Execution Floor Estimates (Rule 14.10)

### 3.1 Unification, Row Merging, and Full Inference Floor

| Operation / Sub-pass | Candidate Rejected Floor | Chosen Design Floor | Work per LOC | Cycles / LOC (3.5 GHz) |
|---|---|---|---|---|
| **HM Unification + DAG-safe Occurs/Clamp** | Pointer tree + env-scan gen: ~180 cyc/unify, $O(2^d)$ DAG risk | Flat 12 B SoA `Type_Pool` + path halving + Kiselyov levels + `visited_stamp` bitset + explicit worklist: **~42 cyc/unify** | ~8–10 unifies/LOC | **350–450** |
| **Row Unification** (records, effects, error rows) | Linked-list rows: $O(k^2)$ ~250–600 cyc/merge | Flat sorted `Row_Entry` arrays ($k \le 8$ in 1–2 cache lines), no transient hash-consing, `occ_index` shifting: **~48 cyc/merge** | ~4–6 row merges/LOC | **210–330** |
| **Error Sets (`Fail<T[...]>`) + Linearity (`Lin_Pool`)** | Set/list diff: ~120 cyc | Polarized `(lower, upper)` `u64` interval propagation (`OR`/`AND`/`ANDN` = 1 cyc) + `Lin_Pool` union-find | ~1–2 ops/LOC | **15–35** |
| **Name Resolution + Tarjan SCC** | Hash-map per scope with allocs | Purely syntactic scope stack + sorted dependency edges in `pass_scratch` | 1 pass/AST node | **220–300** |
| **Escape + Region + Affine + `E¹` + Kahn Wiring** | Multi-pass SCC fixed-point ($O(V^2)$) | Single-pass $O(V + E)$ reverse-edge worklists (`Second_Class < First_Class`, `Lent < Sink`) + forward affine pass + Kahn `provider -> consumer` | Strictly $O(V + E)$ | **320–470** |
| **Abilities + Rose `Row.map` + Maranget DAG** | Naive matrix copy (exponential or-patterns) | 1-column constructor-bitset fast path + DAG-consed Maranget in `pass_scratch` + static ability/row unrolling | Amortized linear | **380–620** |
| **XXH3-128 Split Hashes + Core IR Elaboration** | AST-to-text hashing / BLAKE3 on short buffers | Single-pass **XXH3-128** (`Signature_Hash` + selective `Template_Hash`, ~20 cyc/export) + flat Core IR emit | Linear $O(N)$ | **350–490** |
| **Total Type/Effect Inference Stage** | ~6,000–12,000 cyc/LOC | **1,845–2,695 cycles/LOC** (**1.30–1.90 M LOC/s**) | — | **1,845–2,695** |

**Memory footprint:** ~6.5 `Type_Node`s/LOC (12 B = 78 B) + ~0.4 `Fn_Type_Desc`/LOC (24 B = 10 B) + ~1.5 `Row_Desc` (20 B) & ~2.2 `Row_Entry` (16 B)/LOC (65 B) + `Ctor_Set_Pool` (40 B desc + 32 B edge) & `Lin_Pool` (8 B) (~22 B) + `resolved_sym` & `expr_types` side arrays (26 B) + capability/wiring/Maranget tables (~95 B) + amortized per-module `workspace` slabs (`Export_Table` + selective Core templates, ~86 B) ≈ **~382 B/LOC live** (+ ~110 B/LOC transient `pass_scratch` recycled between SCCs). Combined with Note 01 (130 B/LOC) and Note 03 (310 B/LOC), full cold peak RSS is **~932 B/LOC** (nearly 40% below `B11`'s 1,536 B/LOC ceiling).

### 3.2 Incremental Checking Floor (`B9` ≤ 5 ms, `B10` ≤ 2 ms)

- **`B10` (No-op rebuild):**
  - **LSP / watch daemon mode (any project size):** OS file watcher (`inotify`/`FSEvents`/`ReadDirectoryChangesW`) maintains a dirty-module bitset (0 polling, Rule 3.7). Empty dirty bitset → **$O(1)$ < 5 µs**, 0 `stat` syscalls, 0 files lexed/parsed/emitted, regardless of workspace size.
  - **Cold CLI invocation ($M$ modules):** Loads compact binary workspace cache (~50 KB for 250 modules, ~0.15 ms) and checks `(mtime_ns, size_bytes)` via `fstatat` (~1.5 µs/module, content-hashing only on metadata change). This has an irreducible OS syscall floor of $O(M \cdot t_{\text{stat}})$: **~0.55 ms** at 50k LOC (250 modules, 3.6× under `B10`) and ~1.8 ms at ~1,000 modules (200k LOC). Workspaces exceeding `COLD_STAT_THRESHOLD = 1_000` modules automatically reuse the running FS-watcher daemon journal when active so `B10` remains ≤ 2 ms at arbitrary scale; without a daemon, cold CLI reports the OS `stat` floor transparently (Rule 14.10) with 0 compiler work counters incremented.
- **`B9` (Single-module body-only edit on 50k-LOC workspace, unchanged `Signature_Hash` and `Template_Hash`):**
  - Per-module reclaimable `Module_Workspace_Slab`s hold each module's `Export_Table`, `Signature_Hash`, `Template_Hash`, and selective specialization templates (~75 KB total across 50k LOC).
  - Editing a 200-LOC ordinary module body:
    1. Lex + Parse (Note 01): **~0.03 ms**
    2. Resolve against immutable neighbor slabs + infer + elaborate Core IR: **~0.15 ms**
    3. Compute 128-bit **XXH3-128** `Signature_Hash` & `Template_Hash` and compare: **~0.002 ms** → **Early cutoff fires!** 0 dependent modules re-typechecked, 0 dependent modules re-emitted, 0 `.d.ts` files rewritten; work counters are strictly identical at $N$ and $10N$ modules (Rule 3.3).
    4. Emit JS + Source Map v3: **~0.06 ms** + atomic swap of module slab (old slab page-decommitted) + atomic file write (~0.15 ms).
  - **Total `B9` floor: ~0.39–0.82 ms** (6–12× under 5 ms p99 budget; even a 1,000-LOC edited module finishes in ~1.5–2.2 ms).

---

## 4. Module Graph, Name Resolution, and Deterministic Ordering

### 4.1 Module Graph (`LANGUAGE.md §10`)

- `import` and `export` are static top-level directives. `scan_module_imports` extracts the directed import DAG in $O(\text{top-level imports})$ without parsing function bodies.
- Cycle detection runs Tarjan SCC on the module graph; cyclic imports emit an exact cycle diagnostic.
- Independent modules at the same topological depth check in parallel using per-worker `compilation` and `pass_scratch` arenas padded to 64-byte cache-line boundaries (Rule 6.2), reading neighbor `Module_Workspace_Slab`s immutably (zero cross-thread mutation).

### 4.2 Purely Syntactic Name Resolution and Surface Desugaring (`LANGUAGE.md §2, §3, §5, §10`)

Resolved in one linear pass over the flat AST into parallel `resolved_sym: []Sym_Ref` indexed by `Node_Id`, with **zero dependence on type or escape inference** (eliminating any phase-ordering circularity):

1. **Namespaces:** Value namespace (`Ident_Lower`, plus capitalized top-level `fn`) and Type/Effect/Ctor/Handler/Ability namespace (`Ident_Upper`). Program declarations shadow prelude declarations cleanly (`LANGUAGE.md §10`).
2. **Purely syntactic `Assign` vs `Declare` (`LANGUAGE.md §2`):**
   - **Inside a `do` block:** `x = expr` searches outward through enclosing blocks and `do` blocks up to the enclosing `fn` (stopping at `fn` and `=>` lambda boundaries). If found → resolves to `Assign(x)` and records `(do_block_node, x)` in `outer_writes` (enforced later against escape mode: if `do_block_node` becomes `First_Class`, escape analysis emits `E0330`!). If not found → `Declare(x)` in the current block.
   - **Inside a `=>` lambda:** `x = expr` searches the lambda's own local scope first (found → `Assign(x)`). If not found in the lambda scope, checks enclosing `fn` scope: if found → emits **`E0330`** directly (lambdas cannot mutate enclosing locals and shadowing is forbidden; fix suggests `Ref` or a second-class `do` block); otherwise → `Declare(x)` local to the lambda.
   - Re-declaring an in-scope name in an inner block (shadowing) is a compile error; unused locals (except `_`) emit a compile error.
3. **Match refinement (`LANGUAGE.md §2`):** When a `match` scrutinee is a local variable `x`, binding `x` inside an arm temporarily overlays `x` in that arm's scope without triggering the shadowing error; after `match`, `x` resumes its original binding and type.
4. **Field & index assignment desugaring:** `user.age = 37` resolves to `user = { ...user, age: 37 }`; `scores[i] = 10` resolves to `scores = scores.set(i, 10)` (in-place mutation is proved later by Core IR uniqueness analysis in Note 03 §4.2).
5. **`use` desugaring (`LANGUAGE.md §3`):** While resolving `stmts[0..n)`, encountering `use` at index `i` transforms `stmts[i+1..n)` via slice bounds (zero AST reallocation) into `handle <rest> with ...` (`Use_Handle`), `expr do |a, b| <rest> end` (`Use_Bind`), or `expr do <rest> end` (`Use_Expr`).
6. **Constructor resolution (`LANGUAGE.md §5`):** Qualified `Type.Ctor` or `mod.Type.Ctor` resolves directly. Bare `Ctor` resolves in strict order: (a) unique in-scope constructor name, (b) expected type from bidirectional context, (c) constructor defined in the current file; otherwise emits an ambiguity diagnostic suggesting `Type.Ctor`.
7. **4-step method resolution (`LANGUAGE.md §3`):** Deferred to inference for `x.f(args)` once `x`'s head type resolves: (1) callable record field `f`, (2) method `fn T.f(self, ...)` on nominal `T`, (3) ability method `f` for `T`, (4) lexical function `f(x, args)` (uniform call syntax). Bare `x.f` (non-field) elaborates to a bound method closure.
8. **Declaration SCC ordering (Rule 10.2):** Top-level `fn`, `handler`, and constant bindings are sorted by `(source_order, Sym_Id)` and partitioned into Tarjan SCCs. Inference processes SCCs strictly in deterministic topological order—never hash-map iteration order—guaranteeing byte-identical signatures, hashes, and output.

---

## 5. Flat Pools, Level-Based HM, Scoped-Label Rows, Polarized Error Sets, and Linearity

### 5.1 Flat `Type_Pool`, `Row_Pool`, `Ctor_Set_Pool`, and `Lin_Pool` (`compilation` arena)

All handles are `distinct u32` (Rule 9.1); ranges are half-open `[start, end)` (Rule 9.3).

```odin
Type_Id     :: distinct u32
Row_Id      :: distinct u32
Ctor_Set_Id :: distinct u32
Lin_Id      :: distinct u32
Region_Id   :: distinct u32

Type_Kind :: enum u8 {
    Var,         // unbound meta-var: level in levels[id], abilities_idx in a[id], extra_flags in b[id]
    Link,        // union-find redirect: target Type_Id in a[id]
    Gen,         // rank-1 quantified var: gen_index in a[id], abilities_idx in b[id]
    Rigid,       // skolem param for checking explicit annotations / exp sig: sym in a[id], abilities in b[id]
    Prim,        // Unit, Never, Bool, Int, Float, String, Bytes (Prim_Kind in a[id])
    Nominal,     // ADT / distinct / ability ref: sym in a[id], type_args slice handle in b[id]
    Fn,          // index into fn_descs in a[id] -> Fn_Type_Desc
    Record,      // Row_Id in a[id] (Row_Domain.Record)
    Fail_Set,    // err_type Type_Id in a[id], Ctor_Set_Id (u32!) in b[id]
    Error_Union, // Row_Id in a[id] (Row_Domain.Error, for catch-all Error<U>)
    Handler,     // effect Type_Id in a[id], handler_desc_idx in b[id]
}

// Type_Pool hot SoA layout: exactly 12 B/type (1 + 1 + 2 + 4 + 4)
Type_Pool :: struct {
    kinds:  []Type_Kind,  // 1 B/type
    flags:  []Type_Flags, // 1 B/type (Int_Lit_Poly, Val_Kind, Is_Affine_Known, Is_Affine_Val)
    levels: []u16,        // 2 B/type (Kiselyov level; 0xFFFF = frozen/generic)
    a:      []u32,        // 4 B/type
    b:      []u32,        // 4 B/type (stores Ctor_Set_Id for Fail_Set -> zero 64-bit bloat!)
}

Fn_Type_Desc :: struct { // 24 B exact
    params_start: u32,       // slice into fn_param_types: []Type_Id
    param_count:  u16,
    flags:        Fn_Flags,  // Escape_Mode (Second_Class / First_Class / Var), Has_Latent_Caps
    _pad:         u8,
    ret_type:     Type_Id,
    effect_row:   Row_Id,    // non-Fail effects ONLY (Users, Logger, Async, Choose, ...)
    error_row:    Row_Id,    // Fail<T[...]> entries ONLY (ROW_EMPTY == pure / infallible!)
    region_id:    Region_Id, // lexical escape region / scope depth
}

Row_Kind :: enum u8 {
    Closed, // finite sorted entries, tail == ROW_EMPTY
    Open,   // sorted entries + open tail Row_Id (tail != ROW_EMPTY)
    Var,    // unbound row meta-var (entry_len == 0, level in level, tail_lin in tail_lin)
    Link,   // union-find redirect (target Row_Id in tail; iteratively path-compressed)
    Gen,    // rank-1 quantified row var (gen_index in entries_start, tail_lin in tail_lin)
    Rigid,  // skolem row param for explicit annotations (rigid_sym in entries_start, tail_lin in tail_lin)
}

Row_Domain :: enum u8 {
    Record, // structural fields, sorted by immutable UTF-8 prefix + byte tiebreak
    Effect, // non-Fail effects, scoped duplicate occ_index + per-entry Lin_Id
    Error,  // Fail<T[ctor_set]> entries, unique per T (occ_index == 0), polarized Ctor_Set_Id
}

Row_Entry :: struct { // 16 B exact
    label_sym: Sym_Id,
    payload:   Type_Id,
    lin:       Lin_Id,          // Effect domain only (0 otherwise)
    occ_index: u16,             // 0, 1, ... relative to enclosing Row_Desc
    flags:     Row_Entry_Flags, // Row_Mapped, Has_Default
    _pad:      u8,
}

Row_Desc :: struct { // 20 B exact
    entries_start: u32, // slice start in row_entries, or gen_index / rigid_sym
    tail:          Row_Id,
    tail_lin:      Lin_Id, // LIN_OPEN (0) or LIN_ONE (1) for open effect tails (e¹)
    entry_len:     u16,    // <= MAX_ROW_LEN (256)
    level:         u16,    // Kiselyov level (0..MAX_TYPE_LEVEL)
    kind:          Row_Kind,
    domain:        Row_Domain,
    flags:         Row_Flags, // Has_Async, Has_Control, Is_Finalized_Interned
}
```

- **Union-Find with Path Halving (Rule 8.1):** `resolve_type_root(pool, id)` (and `resolve_row_root`, `resolve_ctor_set_root`, `resolve_lin_root`) walks `.Link` chains iteratively (bounded by `MAX_UNIFY_CHAIN = 4_096`, emitting `E0298` if exceeded) and rewrites `a[curr] = a[next]` in-place. Pure non-mutating table lookups use `find_`.
- **Level-Based Generalization, Skolems, and DAG-Safe Occurs Check (Remy / Kiselyov):**
  - Entering an `fn` SCC increments `current_level: u16` (checked `<= MAX_TYPE_LEVEL = 1_024`, else `E0289`). Every fresh `Type_Kind.Var`, `Row_Kind.Var`, `Ctor_Set_Kind.Var`, and `Lin_Kind.Var` records `level = current_level`.
  - **DAG-safe occurs check + level clamping (`O(|V| + |E|)`):** Unifying `Var(v, lvl)` with compound type `T` pushes `T` onto `unify_worklist` in `pass_scratch` (bounded by `MAX_UNIFY_STEPS = 65_536` and `MAX_TYPE_DEPTH = 128`) and maintains a monotonic `visited_stamp: []u32` (indexed by `Type_Id` and `Row_Id`) incremented once per `occurs_and_clamp` invocation. Any node with `visited_stamp[id] == current_stamp` is skipped in $O(1)$—**completely eliminating $O(2^d)$ DAG blowup on shared product/tuple types**—while checking for cycles (`E0291`) and clamping `level = min(level, lvl)` across all reachable `Type`, `Row`, `Ctor_Set`, and `Lin` vars.
  - **Rigid Skolems (Explicit Annotations & `exp sig` Round-Trip, Rule 10.5):** When checking a declaration carrying explicit polymorphic type/row/ctor-set/linearity parameters, enter `level + 1` and bind each parameter to a `Rigid` skolem at `level + 1`. A `Rigid(s)` unifies ONLY with itself or with an unbound `Var` at `level >= level(s)` (preventing skolem escape into outer meta-variables). On check completion, each `Rigid(s)` converts back to `Gen(idx)`.
  - **`Int_Lit_Poly` defaulting (including monomorphic locals, `LANGUAGE.md §1`):** Every integer literal allocates a `Var` carrying `Type_Flag.Int_Lit_Poly` and appends its `Type_Id` to `int_lit_vars` in `pass_scratch`. It unifies freely with `Int` or `Float` (e.g., `total = 0; total = total + 2.5` infers `Float`). At the end of each `fn` SCC (or top-level constant), **immediately before generalization**, the checker walks `int_lit_vars` in deterministic creation order and unifies every still-unresolved `Int_Lit_Poly` variable (including monomorphic locals such as `x = 42; "{x}"` constrained only by `Show`) to `Prim.Int`, verifying all accumulated ability constraints.
  - **Local monomorphism (`LANGUAGE.md §3`, Rule 10.1):** Local bindings do not bump `current_level` and are never generalized, guaranteeing sound mutation (`Ref.new`) with zero value-restriction edge cases.
  - **Default-field typechecking (`LANGUAGE.md §5`):** Every `field: T = default_expr` in a `type` declaration is checked at declaration time against expected type `T` requiring **strict purity** (`effect_row == ROW_EMPTY && error_row == ROW_EMPTY`, else `E0260`), **no affine type** (`!is_affine(T)`, else `E0408` since defaults instantiate on every construction), and **closed scope** (no references to sibling fields or outer locals). `Option<T>` fields without an explicit default synthesize `None`. At record construction (`Settings({ theme: "dark" })`, `Settings(theme: "dark")`, expected-type literal `{ theme: "dark" }`, or omitted trailing named-arg record when all fields have defaults/`Option`), elaboration inserts every omitted field's validated default expression directly into `Core_Op.Record_Make` in canonical sorted order (Rule 11.1).

### 5.2 Scoped-Label Row Unification (Records, Effects, and Error Rows)

- **Immutable Canonical Field Ordering (Zero Workspace Rank-Table Mutation, Preserving `B9`):** Every interned `Sym_Id` carries an immutable `sort_prefix: u64` computed once at intern time: the first 8 UTF-8 bytes of the identifier packed big-endian (zero-padded right). Row entry ordering compares `sort_prefix[a] < sort_prefix[b]` (1 integer compare for >98% of names, zero string-table dereference), breaking ties only on equal 8-byte prefixes by lexicographic UTF-8 byte comparison. Adding identifiers in an edited module **never** mutates any global rank table or reorders fields in untouched modules—preserving lock-free parallel checking, `B9` early cutoff, and monomorphic V8/JSC hidden classes (Rule 12.5).
- **Zero Transient Hash-Consing:** Intermediate `Row_Desc`s created during unification are allocated linearly without hash-consing (avoiding table churn and memory bloat). Only finalized closed canonical rows (post-SCC generalization / Core IR elaboration) are interned, with `ROW_EMPTY = Row_Id(0)` pre-interned.
- **Unifying `r1` and `r2` (same `Row_Domain`):**
  1. **Tail-chain flattening & path compression:** Follow `.Link` chains via `resolve_row_root` (bounded `MAX_UNIFY_CHAIN = 4_096`). Walk any nested `.Open` chain `r_0 -> r_1 -> ... -> r_m` into `pass_scratch`, shifting every label `L`'s `occ_index` **UP** by the cumulative count `count_so_far(L)` of outer segments (`occ_flat = occ_seg + count_so_far(L)`), maintaining `(label_sym, occ_flat)` sort order and checking total length `<= MAX_ROW_LEN` (256, else `E0292`). If chain length > 1, path-compress `r_0` to `.Link` to the flattened `Row_Desc`.
  2. Short-circuit in $O(1)$ if flattened tails and slices are identical (`r1 == r2`).
  3. **Two-pointer merge of `(E1, t1)` and `(E2, t2)`** (grouping runs per `label_sym` `L` of counts `c1` in `E1` and `c2` in `E2`):
     - For `k = 0 .. min(c1, c2) - 1`: unify payloads (`E1[L, k]` with `E2[L, k]`); in `Effect` domain, call `unify_lin(e1.lin, e2.lin)`; in `Error` domain, unify/constrain `Ctor_Set_Id` per §5.3.
     - If `c1 > c2`: append `E1[L, c2 .. c1 - 1]` to `only_in_1` with `occ_index` **shifted DOWN by `c2`** (`occ_new = occ - c2`, yielding `0 .. c1 - c2 - 1` so re-flattening under `E2` shifts them back to `c2 .. c1 - 1`!).
     - If `c2 > c1`: symmetrically append `E2[L, c1 .. c2 - 1]` to `only_in_2` with `occ_new = occ - c1`.
  4. **Tail reconciliation + indirect cyclic-row occurs check:**
     - Both `Closed`: if `only_in_1` or `only_in_2` is non-empty (except erased empty `Fail_Set`s in `Error` domain where `upper == 0`, §5.3) → exact missing/extra field or unhandled effect diagnostic.
     - One `Var` (`t1`), one `Closed`/`Rigid`/`Gen` (`t2`): `only_in_1` must be empty (modulo empty `Error` sets); run `occurs_and_clamp(target_row = t1, rhs = { only_in_2 | t2 }, max_level = t1.level)` (checking BOTH direct tail equality AND indirect cycles through payload `Record`/`Fn`/`Error_Union` types using `visited_stamp`, firing `E0291` on any cycle!), propagate `t1.tail_lin` if `Lin_One`, and bind `t1` via `.Link` to `{ only_in_2 | t2 }`.
     - Both `Var` (`t1`, `t2`): if `t1 == t2` and either diff is non-empty → cyclic row `E0291`. Otherwise allocate one shared fresh tail `t_fresh` at `level = min(t1.level, t2.level)` (with `tail_lin = LIN_ONE` if either `t1` or `t2` has `LIN_ONE`), run `occurs_and_clamp` for both bindings (`t1 -> { only_in_2 | t_fresh }` and `t2 -> { only_in_1 | t_fresh }`), propagate `tail_lin`, and link both tails.

### 5.3 Dedicated `error_row`, Polarized `Fail<T[...]>` Intervals, and Catch-All `Error<U>`

- **Dedicated `error_row: Row_Id` on `Fn_Type_Desc`:** Every function type carries `effect_row` (non-`Fail` effects) and `error_row` (`Fail<T[ctor_set]>` entries keyed uniquely by error type `T`, `occ_index == 0`).
  - Pure / infallible functions have `error_row == ROW_EMPTY` — giving Tier 3 an **$O(1)$ `can_fail`** predicate (`error_row != ROW_EMPTY`).
  - Surface `! {...}` syntax remains unified: the checker routes `Fail<T[...]>` / `Fail<u>` entries into `error_row` and all other effects into `effect_row` (an unqualified row var `e` expands to `(effect_tail = e_eff, error_tail = e_err)` when unseparated).
  - **O(1) Catch-All `Error<U>` over Open Effect Rows:** Handling `fn Fail.raise(err)` captures `body.error_row` wholesale as `err: Error<?u>` (pointing directly to `Row_Id ?u`) and replaces the outer `error_row` with the clause body's `error_row` (`ROW_EMPTY` if recovered, or `?u` when re-raised via `fail(err)`), leaving `effect_row = ?e` **completely untouched in $O(1)$**!
  - **`Async.retry` and `Async.scope`:** `Async.retry(attempts, f)` catches `?u` and re-raises `?u` while tunneling arbitrary open `?e`; `Async.scope` introduces `Spawn<u_scope>` where each spawned fiber unifies its `error_row` into `u_scope` and `fiber.join()` has `error_row == ROW_EMPTY`.
- **Polarized Bitset-Interval Constraints (`Ctor_Set_Pool` in `compilation` arena):**

```odin
Ctor_Set_Kind :: enum u8 {
    Const, // exact constructor set: lower == upper
    Var,   // polarized interval: lower ⊆ ?s ⊆ upper
    Link,  // union-find redirect (invariant equality)
    Gen,   // rank-1 quantified ctor-set var
    Rigid, // skolem ctor-set var (explicit annotations / exp sig)
}

Ctor_Set_Desc :: struct { // 40 B exact (inline u64 fast path for K <= 64)
    lower:       u64,           // must-include bitmask (lower ⊆ ?s)
    upper:       u64,           // may-include bitmask (?s ⊆ upper; init = full_mask(T))
    edge_head:   u32,           // outgoing directed edges (NO_EDGE = 0xFFFF_FFFF)
    rev_head:    u32,           // incoming directed edges (for backward upper propagation)
    extra_index: u32,           // bitset_words offset if word_count > 1, else Link/Gen/Rigid payload
    level:       u16,           // Kiselyov level
    word_count:  u16,           // 1 for K <= 64; ceil(K/64) <= 16 for K <= MAX_CTORS_PER_TYPE (1024)
    kind:        Ctor_Set_Kind,
    flags:       Ctor_Set_Flags,
    _pad:        [2]u8,
}

Ctor_Edge_Kind :: enum u8 {
    Sub,  // v1 ⊆ v2
    Diff, // v2 = v1 \ sub_mask (exact constructor subtraction on handle)
}

Ctor_Edge :: struct { // 32 B exact
    src:      Ctor_Set_Id,
    dst:      Ctor_Set_Id,
    next_out: u32,
    next_in:  u32,
    sub_mask: u64, // handled bitmask M (or word-slice index if word_count > 1)
    kind:     Ctor_Edge_Kind,
    _pad:     [7]u8,
}
```

- **Directional Error-Row Subtyping (`sub_error_row(r_actual, r_expected)`):**
  - Shared error type `T`: emits `Sub` edge `s_actual ⊆ s_expected` (or bidirectional `Sub` in invariant positions like `Ref`).
  - `T` only in `r_actual` when `r_expected` is `Closed`: constrains `s_actual ⊆ ∅` (`upper(s_actual) &= 0`), succeeding iff `lower(s_actual) == 0` (an erased subtracted set) and otherwise reporting the exact unhandled constructors in `lower(s_actual)`.
  - `T` only in `r_expected` when `r_actual` is `Closed`: `∅ ⊆ s_expected` succeeds trivially (a pure function satisfies any expected `Fail<...>` signature).
  - Open tails push unmatched entries into the opposing tail var via §5.2 step 4; upon finalization, any `Fail<T>` entry with `upper == 0` is pruned so fully handled rows canonicalize to `ROW_EMPTY`.

- **O(1) Bitwise Propagation Rules (bounded worklist in `pass_scratch`):**
  - **`Sub` edge (`v1 ⊆ v2`):**
    - Forward: `lower(v2) |= lower(v1)`
    - Backward: `upper(v1) &= upper(v2)`
  - **`Diff` edge (`v2 = v1 \ M`, emitted by `fn Fail.raise(pat)` where `M` contains ONLY bits of unguarded, irrefutable-payload patterns for type `T`—guarded arms and refutable payload patterns like `InvalidId(0)` do NOT set bits in `M`):**
    - Forward: `lower(v2) |= (lower(v1) & ~M)` and `upper(v2) &= (upper(v1) & ~M)` (single `ANDN`!)
    - Backward: `upper(v1) &= (upper(v2) | M)` and `lower(v1) |= lower(v2)`
  - **Conflict detection:** After any update, check `(lower(v) & ~upper(v)) != 0`. Any set bit in `bad = lower(v) & ~upper(v)` names the exact disallowed constructor(s) immediately!
  - **Exact soundness properties preserved:**
    1. **Contravariant `&`:** A callback constrained by `s ⊆ {A, B}` and `s ⊆ {B, C}` propagates `upper(s) = {A, B} & {B, C} = {B}` automatically; passing `() -> Int ! {Fail<T[A | B]>}` where `() -> Int ! {Fail<T[A]>}` is expected triggers `bad = {B}` immediately.
    2. **Invariant equality:** Inside invariant constructors (e.g. `Ref`), emit bidirectional `Sub` edges (`v1 ⊆ v2` and `v2 ⊆ v1`).
    3. **Exact polymorphic subtraction & erasure:** In `handle f() with fn Fail.raise(A) ... end` where `f` has `Fail<T[?s]>`, `s_out = ?s \ {A}` initializes `upper(s_out) = full_mask(T) & ~{A}`. When instantiated at `?s := Const({A})`, `upper(s_out) = {A} & ~{A} = 0` and `lower(s_out) = 0`, proving `s_out == ∅` and **erasing the `Fail<T>` entry completely** from the outer `error_row`!
    4. **Principal simplification at SCC exit:** Covariant-only `Var`s simplify to `Const(lower)` (erasing if `lower == 0`), contravariant-only `Var`s simplify to `Const(upper)`, and bipolar `Var`s generalize to `Gen(k)` carrying their residual `Diff`/upper constraints (printed cleanly by `exp sig` as `Fail<T[s]>` / `Fail<T[s - A]>` using the existing `-` token for Rule 10.5 round-trip).
- **Strict defect separation (Rule 10.4):** `panic`, `assert`, `assertEq`, integer overflow, `xs[i]`, `m[k]`, and `unwrap` contribute `error_row == ROW_EMPTY` and never insert `Fail<...>` into any row.

### 5.4 Control-Flow Linearity Polymorphism (`Lin_Pool`, `E¹` vs `E`)

```odin
Lin_Kind :: enum u8 {
    Multi, // multi-shot safe / required (LIN_MULTI = 0)
    One,   // at-most-once resumption E¹ (LIN_ONE = 1)
    Var,   // linearity meta-var (level-tracked)
    Link,  // union-find redirect
    Gen,   // rank-1 quantified linearity var (multi-shot-safe default)
    Rigid, // skolem linearity param (explicit annotation checking)
}

Lin_Desc :: struct { // 8 B exact
    kind:      Lin_Kind,
    _pad:      u8,
    level:     u16,
    target_id: u32, // Link target / Gen index / Rigid sym
}
```

- **Integration with effect inference:**
  1. Every `Row_Entry` in an `Effect` row carries `lin: Lin_Id`, and every open `Effect` `Row_Desc` carries `tail_lin: Lin_Id` (`LIN_OPEN = 0` unconstrained vs `LIN_ONE = 1` linear-one `e¹`).
  2. Performing an effect operation without an active affine resource or active `defer` creates a fresh `Lin_Var` at `current_level` (generalizing to `Lin_Gen` at SCC exit—compatible with BOTH one-shot and multi-shot handlers!).
  3. At any effect perform or effectful call site where **either** (a) an affine local is `Owned`/`Maybe_Moved` and remains live across the call, **or** (b) an active `defer` is registered in an enclosing block of the current function, every ambient effect entry AND `tail_lin` at that site is constrained via `unify_lin(lin, LIN_ONE)` (marking `E¹` and `e¹`). Whenever an open tail with `tail_lin == LIN_ONE` is later unified with `{ entries | sub_tail }`, every entry's `lin` and `sub_tail.tail_lin` are constrained to `LIN_ONE` (whereas an unconstrained `LIN_OPEN` tail leaves entries with independent `Lin_Id`s so `{Choose, State¹}` never falsely conflicts!).
  4. A `Multi_Shot` handler clause for effect `E` constrains `E`'s entry in the handled body via `unify_lin(entry.lin, LIN_MULTI)`.
  5. **Conflict rule:** Unifying `Lin_One` with `Lin_Multi` fires compile error **`E0410`** naming the live affine resource or active `defer` and the multi-shot handler clause!
  6. **`exp sig` round-trip (Rule 10.5):** `Lin_One` prints as `E¹` / `e¹` in all positions. Bare `E` prints for `Lin_Gen` (covariant return/effect position: multi-shot-safe) and `Lin_Multi` (contravariant parameter position: caller must supply multi-shot-safe `E`). When parsing an explicit annotation back: bare `E` in contravariant parameter position maps to `Lin_Multi`; bare `E` in covariant return/effect position checks the body against `Lin_Multi` (rejecting live affine resources/`defer` across `E` with `E0410`) and then generalizes the verified exported entry to `Lin_Gen` (callable under both `Lin_Multi` and `Lin_One` contexts); `E¹` everywhere maps to `Lin_One`—round-tripping cleanly with zero new tokens beyond `¹`.

---

## 6. Capabilities, Tunneling, Dependency Wiring, Escape, and Affine Ownership

### 6.1 Lexical Capability Passing and Zero-Bundle Tunneling (`LANGUAGE.md §6`)

During Core IR elaboration:
1. Every concrete effect `E` in a function's resolved `effect_row` becomes an explicit `Core_Cap_Param` passed lexically from call site to callee.
2. **Zero runtime `Cap_Bundle` for row variables `e`:** Quantified effect/error row variables (`e`, `u`) elaborate to **0 runtime capability parameters**! Because closures lexically capture their own concrete capabilities at definition time (Effekt-style), polymorphic higher-order functions simply invoke their closure parameters without receiving, inspecting, or forwarding any capability bundle—making accidental capture structurally impossible at zero runtime cost.
3. **ABI differences via O(1) Core IR ABI cloning:** When an effect-polymorphic function's `e` or `u` is instantiated with an ABI-affecting effect (`Async` → `$scope` + `async/await`; `Fail` → `$FAIL`; `with resume` → selective CPS `k`), Core IR specializes one of at most 4 ABI clones (`Tier_0_Pure`, `Tier_3_Sync_Fail`, `Tier_4_Async`, `Tier_5_Control_Resume`, Note 03 §4.2), guaranteeing `B2` (0 runtime bytes when pure) and `B6` (0 `Promise`s when sync).
4. Function values / closures capture capabilities from their lexical definition site, **except** concrete effects declared explicitly in the expected parameter type (latent effects supplied by the callee, e.g., `Loop`), which bind as callee-supplied `Core_Cap_Param`s.
5. Empty rows (`effect_row == ROW_EMPTY && error_row == ROW_EMPTY`) elaborate **0 capability parameters** (`B2`, Tier 0).
6. Bidirectional effect operations (`effect Users; find(id) -> User ! {Fail<UserError[NotFound]>}`) unify `Users` into `effect_row` and `Fail<UserError[NotFound]>` into `error_row` at every perform site.

### 6.2 Capability Classes and Sound `Handler<E>` Escaping (Rule 10.3)

Decided statically at handler definition / inline `handle`:

| Capability Class | Static Criteria | Escaping Allowed? | Core IR Lowering Hint |
|---|---|---|---|
| **Service** | All clauses omit `with resume` AND no operation returns `Never` | **Conditional (see `Handler<E>` rule below)** | Tier 1: inline/devirtualize or flat monomorphic handler record |
| **Root Control** | Built-in `Async` and host root effects | **Yes** (within fiber/async runtime) | Tier 4: native `async`/`await` + explicit `$scope` |
| **Scoped Control** | Any clause uses `with resume` OR any operation aborts (`-> Never`, e.g., `Fail`, `Escape`) | **No** (second-class only; escape = `E0312`) | Tier 2/3/5: lexical break, `$FAIL` sentinel, or isolated CPS |

**Sound `Handler<E>` First-Class Criterion:**
- Every `Service` handler `H` has init effects (run at construction), **bidirectional operation effects** (declared on `E`'s operations and supplied at each `h.op()` / `handle` use-site, e.g., `Fail<UserError[NotFound]>` in `TestDb`—never captured at construction!), **unwired residual requirements `R_req`** (typed as `Handler<E ! R_req>`, wired at the `handle ... with h` or `h.op()` use-site, printed as `Handler<E>` when `R_req = ∅`), and **lexically captured capabilities `R_captured`**.
- A `Handler<E ! R_req>` value is **`First_Class`** **if and only if** `R_captured` contains **ZERO `Scoped_Control` capabilities** (only `Service` and/or `Root_Control`). If any clause captures an enclosing `Scoped_Control` capability (e.g., `exit` from `escape`, `Choose`, or a lexical non-bidirectional `Fail` scope), the handler value is **`Second_Class`** bound to that capability's `Region_Id` and **cannot escape** that scope (`E0312`).

### 6.3 Compile-Time Handler Dependency Wiring (`handle ... with H_0, ..., H_{m-1}`)

Given `handle body with H_0, H_1, ..., H_{m-1} end` (bounded `MAX_HANDLERS_PER_BLOCK = 64`, else `E0294`):
1. For each item $H_i$, determine its provided effect $E_i$ and required effects $R_i$ (init effects + residual clause effects + `R_req` if $H_i$ is a `Handler<E ! R_req>` value).
2. **Directed dependency graph (`provider -> consumer`):**
   - Group items by provided effect $E$. Within a duplicate-effect group listed inner-to-outer $[H_0, H_1, \dots, H_{k-1}]$ (where $H_0$ serves `body`, and $H_j$'s own needs for $E$ resolve to outer $H_{j+1}$), add edge **`H_{j+1} -> H_j`** (outer provider initializes and wraps **before** inner consumer!).
   - For every other required effect $E' \in R_i$, if a provider group exists for $E'$ in the `with` list, add edge **`innermost(E') -> H_i`** (provider initializes **before** consumer!).
3. Run deterministic **Kahn's topological sort** (min-heap breaking ties by source order so init effects run deterministically), producing outermost-first order `[P_0, P_1, ..., P_{m-1}]` where every provider strictly precedes every consumer.
4. **Diagnostics & Propagation:**
   - Unvisited nodes after Kahn's sort → compile error **`E0320`** reporting the exact dependency cycle.
   - Any $H_i$ unreachable from `body` via transitive dependency edges → warning **`W0321`** (and pruned from Core IR if its init is pure, Rule 3.9).
   - Any unsatisfied effect in `effects(body) ∪ ⋃ R_i` propagates into the enclosing expression's `effect_row`/`error_row`.
5. **Lexical Nesting & Elaboration:**
   - **`Service` providers** elaborate to flat sequential topologically ordered local `const` bindings (`P_0`, then `P_1`, ...) and direct capability arguments—**zero runtime service map or lookup table** (Rule 12.2).
   - **`Scoped_Control` providers** elaborate to **lexically nested `Core_Op.Handle_Scope`s** from outermost `P_0` inward to innermost `P_{m-1}` wrapping `body`, ensuring every provider lexically encloses all its consumers so continuations/aborts unwind soundly with zero escaped capabilities.

### 6.4 Per-Closure / Per-Region Escape Analysis ($O(V + E)$ Single-Pass Worklist)

Escape tracking applies to **EVERY closure expression (`do` block, `=>` lambda, bound method), `Handler` expression, and function-typed parameter/local**—not just `fn` parameters:

- **Lexical Region Tracking:** A monotonic `Region_Id` depth increments on every `fn` body and every `handle` / `escape` scope introducing a `Scoped_Control` capability. Every local records `decl_region(x)`; every `Scoped_Control` capability records `cap_region(cap)`.
- **`Val`-Kinded Type Variables:** Ordinary polymorphic type variables `a` (in `id(x: a) -> a`, `Some(x: a)`, `List<a>`, `Ref<a>`, record fields `{ f: a }`, variant payloads) carry `Type_Flag.Val_Kind` and may only instantiate with first-class values (`Second_Class` functions/handlers cannot instantiate a `Val`-kinded type variable; doing so promotes them to `First_Class`).
- **Single-Pass $O(V + E)$ Reverse-Edge Worklist (`Second_Class < First_Class`):**
  1. Initialize every closure/handler/fn-param node in the SCC to `Second_Class`.
  2. Build reverse dataflow edges `v ->_rev u` whenever value `u` flows into parameter/slot `v` (stored flat in `pass_scratch`).
  3. Seed the worklist with every node forced to `First_Class`:
     - Returned from a `fn`, OR returned past a `handle`/`escape` scope whose `Region_Id <= max_cap_region(node)`.
     - Assigned to a mutable/reassigned local or any outer local with `decl_region(x) < max_cap_region(node)`.
     - Instantiating a `Val`-kinded type variable (`id(f)`, `Some(f)`, `[f]`, `Ref.new(f)`, record/variant field).
     - Captured inside an already-`First_Class` closure or forwarded to a known external `First_Class` parameter.
  4. Pop `v` from worklist; for each reverse neighbor `u`, if `mode[u] == .Second_Class`, set `mode[u] = .First_Class` and push `u`. Each node flips at most once → strictly **$O(V + E)$**.
- **Soundness checks enforced immediately after worklist completion:**
  1. For every recorded `(do_block_node, x)` in `outer_writes` (§4.2): if `mode[do_block_node] == .First_Class` → compile error **`E0330`** (fix: use `Ref`).
  2. For every `First_Class` closure or `First_Class` `Handler` capturing any `Scoped_Control` capability → compile error **`E0312`** naming both the capability and the escape site.
  3. For any `Second_Class` closure/handler whose `max_cap_region` exceeds its use/storage region → compile error **`E0312`**.

### 6.5 Affine Ownership, `defer`, Loops/Callbacks, Partial Moves, and Multi-Shot Classification

1. **Affine type predicate (`is_affine`, memoized in `Type_Pool.flags`):** True for native/extern handles, any nominal type defining `fn T.close(self)`, and structurally any record/tuple/variant/list containing an affine type.
2. **Lent vs Sink Parameter Inference ($O(V + E)$ Single-Pass Reverse-Edge Worklist):**
   - Over the 2-point lattice `Lent < Sink`: build reverse call-argument edges `callee_param ->_rev caller_param` across the SCC in `pass_scratch`.
   - Seed the worklist with every affine parameter moved on any path (returned, stored in aggregate/`Ref`, destructured, rebound via `y = x`, passed to `close`, or passed to an external `Sink` param).
   - Pop `v`, mark every `Lent` reverse neighbor `u` as `Sink` and push `u` → strictly **$O(V + E)$**. Method calls and non-affine field reads keep parameters `Lent`.
3. **Intra-Procedural Ownership, Closure/Loop/Partial-Move Soundness, and Drop Elaboration:**
   Single forward abstract-state pass tracking each affine local as `{Owned, Moved, Maybe_Moved}`:
   - **Use after move:** Reading, lending, or moving a `Moved` (or `Maybe_Moved`) local → compile error **`E0401`**.
   - **Closure capture rules:**
     - A **`First_Class` closure** may NEVER capture any affine local (neither by move nor by lend) → compile error **`E0402`** (prevents double-use, leaks, and use-after-close).
     - A **`Second_Class` closure** may **lend** outer affine locals (since it cannot outlive its call site), but may **NEVER move** an outer affine local → compile error **`E0404`** (callbacks like `xs.each` may run multiple times). Affine locals declared *inside* the closure are owned by that invocation.
   - **Loop back-edge & `continue` check:** Snapshot outer `Owned`/`Maybe_Moved` affine locals on loop entry (`for`, `while`, `loop`). On every `continue` and at the loop body's fallthrough back-edge, if any outer affine local became `Moved` or `Maybe_Moved` (without unconditional rebind to a fresh `Owned` value), emit compile error **`E0403`**. Moving an outer affine local immediately before `break`/`return` (never reaching the back-edge) is sound and joins as `Maybe_Moved` at loop exit.
   - **Pattern destructuring & partial field moves:**
     - Destructuring an affine aggregate (`(a, b) = pair`, `{ db, cache } = ctx`, `match opt with Some(c)`) moves the **entire** scrutinee local to `Moved` and transfers ownership to the bound affine variables (any wildcard `_` affine component emits an immediate drop).
     - Moving an affine field out of an aggregate (`c = ctx.db`) is forbidden (**`E0406`**, suggesting full destructuring `{ db, ... } = ctx`); reading non-affine fields (`conn.url`) and lending method calls (`ctx.db.query(...)`) keep `ctx` `Owned`.
     - Updating an affine field (`ctx.db = new_conn`) closes the old `ctx.db` first before installing `new_conn`.
   - **Overwrite & branch merge:**
     - Overwriting an `Owned` affine local emits unconditional `close(old_x)` before rebinding (`-> Owned`).
     - Overwriting a **`Maybe_Moved`** affine local emits a **guarded drop** `if $drop_x then close(old_x) end` before rebinding and resetting `$drop_x = true` (`-> Owned`).
     - Merging branches where one branch moved `x` and another did not transitions `x` to `Maybe_Moved`, allocating one boolean drop-flag slot `$drop_x` in Core IR.
   - **`defer` soundness & LIFO cleanup:**
     - Every `defer` body must satisfy `Async ∉ effect_row(defer_body)` (else **`E0405`**).
     - Moving an affine local that is borrowed by an already-registered active `defer` in the enclosing block is forbidden (**`E0407`**).
     - At lexical block exit, emits explicit LIFO `Core_Op.Try_Finally` nodes unifying affine `close` calls (with `$drop_x` guards for `Maybe_Moved`) and `defer` bodies (`LANGUAGE.md §7`).
     - Both live affine resources AND active `defer` statements constrain ambient effects/tails at enclosed performs/calls to `Lin_One` (§5.4).
4. **Handler `resume` Multi-Shot Classification:**
   Each `with resume` clause runs the affine usage check on `resume`:
   - `Zero_Shot`: `resume` never called.
   - `One_Shot`: `resume` called at most once across all paths, never inside a loop or `Second_Class` callback, never captured in a `First_Class` closure.
   - `Multi_Shot`: otherwise (requires `Lin_Multi` on the handled effect entry → `E0410` against `Lin_One`).

---

## 7. Coherent Abilities, Higher-Rank Rose Row Mapping, and Maranget Decision DAGs

### 7.1 Coherent Single-Parameter Abilities & Structural Synthesis (`LANGUAGE.md §5`)

- A `type` body with only `fn` signatures defines a single-parameter ability (no higher kinds, no multi-parameter overlap).
- **Coherence & orphan rule:** `fn T.method` for ability `A` is permitted only in the module defining `T` or the module defining `A`. The `workspace` ability index rejects overlapping/orphan implementations with **`E0501`**.
- **Built-ins, structural record synthesis, and auto-derive exclusions:**
  - Arithmetic operators map to split abilities `Add`, `Sub`, `Mul`, `Div`, `Rem`, `Neg` (implemented for `Int`, `Float`, numeric `distinct` types, and user nominal types).
  - **Auto-derive exclusions:** Functions (`Fn`), `Handler<E>`, `Ref`, `Channel`, `Semaphore`, and opaque `#extern` handles are **excluded** from auto-derived `Show`, `Eq`, and `Ord` (attempting equality/ordering on them emits **`E0502`**).
  - **Structural records `{ k_0: T_0, ... }` and tuples `(T_0, ...)`:** Synthesize `Show`, `Eq`, and `Ord` automatically **if and only if every field `T_i` satisfies the ability** (comparing/ordering fields deterministically in canonical sorted field order; for open rows `{ k: T | r }`, the ability constraint propagates to `r` until closed).
  - **Nominal variants, nominal records, and `distinct` types:** Auto-derive `Show`, `Eq`, and `Ord` structurally (tag index `0..K-1`, then declaration-order fields) iff every payload field satisfies the ability, unless overridden by a pure (`! {}`) `fn T.show`, `fn T.eq`, or `fn T.compare` in `T`'s defining module.
- **Zero-cost elaboration:** Concrete types resolve statically to direct `Call_Direct` calls; polymorphic functions constrained by `where a: Printable` elaborate to explicit dictionary/fn-pointer parameters in Core IR.

### 7.2 Higher-Rank Rose-Style Row Mapping (`Row.map` / `Row.fold`, `LANGUAGE.md §9`)

- Uses decidable first-order Rose-style row constraints (`Row_Map(r_in, r_out, cb, eff_row, err_row)` and `Row_Fold(r_in, acc_ty, cb, eff_row, err_row)`), bounded by `MAX_ROW_LEN = 256` and `MAX_ROW_MAP_STEPS = 4_096` (`E0299` on exhaustion):
  1. **Concrete closed `r_in = { k_0: T_0, ..., k_{n-1}: T_{n-1} }`:**
     - **Higher-rank inline lambda spec:** When `cb` is a syntactic inline lambda (`x => ...`), `do` block, field accessor (`.field`), or generalized polymorphic function reference, the checker instantiates and typechecks `cb` **independently at each concrete field type `T_i -> U_i ! E_i`** (so `Async.all({ user: => Users.find(id), posts: => Posts.byUser(id) })` and `Row.map(rec, x => show(x))` typecheck exact heterogeneous fields!), unifies `r_out` with `{ k_0: U_0, ..., k_{n-1}: U_{n-1} }`, merges every `E_i` into `eff_row`/`err_row`, and elaborates to statically unrolled field-by-field Core IR (zero runtime reflection).
     - When `cb` is a monomorphic local value, its single type is unified against every `T_i`.
  2. **Open polymorphic `r_in`:**
     - `cb` must be a generalized polymorphic function scheme (e.g., `where a: Show` or parametric `Option<a> -> a`) or carry an explicit higher-rank annotation (`LANGUAGE.md §3`). The constraint persists in the exported signature and resolves upon monomorphic instantiation via the module's specialization template (§8).
     - If `cb` is an unannotated inline lambda whose body cannot generalize independently over unknown field types in open `r_in` (e.g., ambiguous overloaded method/field access), emit compile error **`E0510`** (ambiguous open `Row.map`/`Row.fold` callback; annotate callback or concrete record type).

### 7.3 Maranget Exhaustiveness and DAG-Consed Decision Trees (`LANGUAGE.md §4`)

- **1-Column Constructor-Bitset Fast Path:** When every arm matches a single top-level constructor / or-pattern of constructors / wildcard with only variable or wildcard sub-patterns, completeness is checked in **$O(\text{arms})$ bitset ops** (`covered |= ctor_bit` for unguarded arms; `missing = active_universe & ~covered`), emitting a single flat `Core_Op.Switch` with zero matrix allocation.
- **General Multi-Column Maranget with DAG Subtree Hash-Consing:** Uses a flat `pass_scratch` pattern matrix (`MAX_MATCH_MATRIX_CELLS = 65_536`, `E0296`) and hash-conses compiled decision nodes by `(column_path, test_kind, child_ids[])` so nested or-patterns (`(A | B, C | D, ...)`) and shared wildcard fallbacks share one target block in a DAG—preventing exponential code blowup—capped at **`MAX_DECISION_NODES = 16_384`** (`E0297`).
- **Restricted constructor universe:** Constructor completeness queries the scrutinee's exact active constructor bitset (`upper(ctor_set)` for `Fail<T[...]>`—e.g. `{NotFound, Banned}`, NOT all constructors of `T`).
- **Guards, Or-Patterns, and Witnesses:** Guarded arms are checked for reachability (`W0602`) but excluded from proving total coverage. Or-patterns verify identical binder names and unified binder types across alternatives and share one arm block. When `U(P, _)` is true, constructs a minimal concrete counterexample witness for **`E0601`**.

---

## 8. Split XXH3-128 Interface Hashing, Cross-Module Templates, and Incremental Cutoff (`B3`, `B6`, `B9`, `B10`, `B12`)

Every exported declaration computes up to two deterministic 128-bit **XXH3-128** hashes (chosen over BLAKE3: ~30–50 GB/s, ~15–25 cycles on short 64–512 B export buffers, $2^{-128}$ collision probability, <2 KB binary cost for `B14`):

1. **`Signature_Hash` (XXH3-128 — governs typechecking early cutoff, `B9`):** Canonical binary serialization of:
   - Exported symbol name, kind (`fn`, `type`, `effect`, `handler`, `const`), and attribute contracts (`#extern`, `#tail`, `#inline_blocks`).
   - Alpha-normalized parameter types and return type (`Gen(0..k-1)`), canonical sorted record fields, default-field presence bitmask & types, nominal/structural identity, and `where` ability bounds.
   - Exact canonical `effect_row` (sorted labels, `occ_index`, `Lin_One`/`Lin_Multi`/`Lin_Gen`), `error_row` (`Fail<T[...]>` polarized bitsets/constraints, `Error<U>`), `Row_Map`/`Row_Fold` residual constraints, escape modes (`Second_Class`/`First_Class`), ownership (`Lent`/`Sink`), and handler capability class / `R_req`.
2. **`Template_Hash` (XXH3-128 — governs selective cross-module codegen specialization, `B3`/`B6`):**
   - **Retained ONLY for specializable exports** (4 narrow categories + default-field expressions):
     1. Effect-polymorphic exported functions (open `effect_row`/`error_row` vars → enables cross-module `B6` sync/async/fail/CPS ABI cloning),
     2. Open `Row.map` / `Row.fold` exported functions (enables cross-module concrete field unrolling),
     3. `#inline_blocks` / `Second_Class`-callback exported combinators (enables cross-module Tier 2 zero-closure inlining),
     4. Exported `Service` handler definitions (enables cross-module `B3` static devirtualization/inlining) and named-record default-field expressions.
   - For all ordinary monomorphic exports, `has_template == false` and `Template_Hash == 0`.
   - Compact serialized Core IR templates for these exports live inside the module's own `Module_Workspace_Slab`.

**Invalidation & Reclamation Contract (Rules 3.3, 3.6, 4.3, 4.6, 8.7):**
- On edit to module $M$: allocate a candidate `Module_Workspace_Slab`, re-lex/re-parse/re-infer $M$ against immutable neighbor slabs, and compute `(new_sig_hash, new_tpl_hash)` per export.
- **Case 1 (`new_sig == old_sig` AND `new_tpl == old_tpl`, the common `B9` body edit):** **Full early cutoff!** 0 dependents re-typecheck, 0 dependents re-emit, 0 `.d.ts` files rewrite; work counters are identical at $N$ and $10N$ modules.
- **Case 2 (`new_sig == old_sig` AND `new_tpl != old_tpl`, body edit inside a specializable template):** **Typecheck early cutoff!** 0 dependents re-typecheck and 0 `.d.ts` files rewrite; only direct codegen consumers referencing that changed export's template re-run Core specialization + JS emit.
- **Case 3 (`new_sig != old_sig`):** Only direct dependents referencing the changed declaration symbol are queued for re-check.
- **Atomic commit & `B12` reclamation:** On success, swap $M$'s `Module_Workspace_Slab` pointer atomically and **release + OS-page-decommit** (`madvise(MADV_DONTNEED)` / `VirtualFree(MEM_DECOMMIT)`) the superseded slab (with 1-slab hysteresis, Rule 4.6). On check failure, discard the candidate slab immediately, leaving the previous valid slab and on-disk outputs untouched (Rule 8.7).

---

## 9. Bounded Limits, Allocators, and Deterministic Counters (`EXP_STYLE.md §4, §5, §7, §14.2`)

| Limit Constant | Value | Exhaustion Diagnostic |
|---|---|---|
| `MAX_TYPE_LEVEL` | 1,024 nested generalization levels | `E0289` (type generalization depth limit) |
| `MAX_UNIFY_STEPS` | 65,536 per declaration SCC | `E0290` (unification step budget exceeded) |
| `MAX_TYPE_DEPTH` | 128 | `E0291` (type nesting limit / cyclic type or row) |
| `MAX_ROW_LEN` | 256 fields/effects per row | `E0292` (row capacity exceeded) |
| `MAX_CTORS_PER_TYPE` | 1,024 constructors (≤ 16 `u64` words) | `E0293` (variant constructor limit) |
| `MAX_HANDLERS_PER_BLOCK` | 64 handlers in one `handle ... with` | `E0294` (handler wiring limit) |
| `MAX_MATCH_MATRIX_CELLS` | 65,536 cells | `E0296` (pattern matrix limit) |
| `MAX_DECISION_NODES` | 16,384 DAG nodes per `match` | `E0297` (decision DAG limit) |
| `MAX_UNIFY_CHAIN` | 4,096 link/tail hops | `E0298` (unification chain limit) |
| `MAX_ROW_MAP_STEPS` | 4,096 field instantiations per SCC | `E0299` (row-map instantiation limit) |

- **Allocators (Rules 4.1–4.9):**
  - `workspace`: module graph, ability coherence index, and **per-module reclaimable `Module_Workspace_Slab`s** (each slab holds one module's `Export_Table`, `Signature_Hash`/`Template_Hash`, selective Core templates, and dependency edges; decommitted per-module on edit swap or workspace close → satisfies `B12` across 200+ LSP edits).
  - `compilation`: `Type_Pool`, `Fn_Type_Desc`s, `Row_Pool`, `Ctor_Set_Pool`, `Lin_Pool`, resolved symbol tables, and Core IR (released wholesale with OS page decommit after each check/build).
  - `pass_scratch`: unification worklists, `visited_stamp` arrays, `int_lit_vars`, Tarjan SCC stacks, reverse-edge escape/ownership worklists, Kahn wiring queues, row-flatten/merge slices, and Maranget matrices/DAG hash tables (reset between SCCs/passes).
- **Deterministic counters (Rule 14.2):** `type_vars_created`, `unification_steps`, `row_merges`, `ctor_set_propagations`, `escape_worklist_pops`, `ownership_worklist_pops`, `modules_checked`, `sig_early_cutoffs`, `tpl_specializations`, `maranget_nodes`.

---

## 10. Why This Design Achieves the Highest Soundness + Runtime Performance Ceiling

1. **Mathematically complete static proofs at near-linear cost:** Dedicated `error_row` + polarized `(lower, upper)` bitset intervals + 3-state linearity polymorphism (`Lin_Var`/`Lin_One`/`Lin_Multi`) + rigid skolems + per-closure region escape analysis + single-pass $O(V + E)$ reverse-edge worklists + DAG-safe `visited_stamp` occurs-check + DAG-consed Maranget eliminate every soundness hole and quadratic/exponential worst case while producing exact Tier 0–5 proofs for Note 03.
2. **Cache-optimal flat representation & cross-module zero-overhead specialization:** 12-byte SoA `Type_Pool` + contiguous sorted `Row_Entry` slices with immutable 8-byte prefix keys + zero-`Cap_Bundle` lexical closure tunneling + split XXH3-128 `Signature_Hash`/`Template_Hash` + per-module decommittable `workspace` slabs beat pointer-tree compilers (Gleam, ReScript, Koka) and structural-type encodings (Effect-TS) while simultaneously hitting `B3`, `B6`, `B8`, `B9`, `B10`, `B11`, and `B12`.

---

## 11. Review Checklist Against `EXP_STYLE.md`

- [x] **Surveyed fastest compilers & effect systems** (Koka, Effekt, Flix, Roc, OCaml 5, Gleam, ReScript, Effect-TS, plus `oxc`/`esbuild` applicability) and documented rejected alternatives (1.12).
- [x] **Hardware floor estimates** provided for union-find HM, sorted row unification, polarized bitset intervals, $O(V+E)$ worklists, full inference throughput (`B8`), incremental split-hash early cutoff (`B9`), and daemon vs cold-CLI `B10` scaling (1.12, 14.10).
- [x] **All static soundness invariants proved at compile time:** polarized `Fail<T[...]>` & dedicated `error_row` (`Error<U>`), linearity polymorphism (`E¹` across affine resources & `defer`), rigid skolems & `exp sig` round-trip, `Handler<E>` & per-closure region escape (`Val` kind, return, outer-local writes), purely syntactic name resolution, complete affine rules (closures, loops, partial moves, `Maybe_Moved` overwrite), scoped-label `occ_index` shifting & indirect cyclic-row occurs check, default-field purity, structural abilities, and DAG-consed Maranget (1.1, 10.1–10.6).
- [x] **Explicit bounded limits, four-tier reclaimable per-module allocators (`B12`), zero-bundle tunneling + selective cross-module templates (`B3`, `B6`), Rule 8.1 naming (`resolve_type_root`), and deterministic counters** specified (3.3–3.6, 4.1–4.9, 5.1, 7.1–7.4, 8.1, 14.2).
