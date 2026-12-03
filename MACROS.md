# Exp Compile-Time Macros Specification

**Status:** Revised Draft for Project Owner Review (Tier-2 Foundational Design — see `DESIGN_REVISION_PROPOSAL.md`)  
**Companion Documents:** `DESIGN_REVISION_PROPOSAL.md`, `MACRO_ARCHITECTURE.md`, `MACRO_EXAMPLES.md`, `MACRO_PERFORMANCE.md`, `SCOPE_PROPOSAL.md`, `MACRO_IMPLEMENTATION_PLAN.md`

Exp macros extend compile-time behavior using Odin-authored macro packages while preserving every static guarantee of `LANGUAGE.md`: Hindley-Milner + row inference, algebraic effects, restrictable `Fail<E[...]>` error sets, affine resource ownership, escape modes, structured concurrency, and the backend-independent Core IR + `T0` semantic oracle.

Macros do **not** define custom UI dialects or library-specific surface syntax. Declarative record-based composition (`callee { ... }`) and standalone multiline callbacks (`do ... end`, `do |x| ... end`) are first-class, general-purpose EXP language features. Macros operate strictly on standard, typed EXP ASTs to perform compile-time analysis, validation, reactive specialization, and platform-specific lowering without baking domain abstractions into the compiler.

---

## 1. Design Principles

1. **Zero new keywords.** Macros build strictly on Exp's existing `#attribute` syntax and module `import`/`export` system. Exp stays at 26 reserved keywords (`LANGUAGE.md §1`).
2. **General-purpose core.** The compiler knows nothing about UI components, signals, DOM, CSS, layout, SQL, JSON, or HTTP. Every domain abstraction lives in an external Exp package backed by Odin macros.
3. **Explicit, three-phase determinism.** Syntax expansion, semantic expansion, and target specialization execute in strict, deterministic order with bounded recursion and explicit rechecking rules.
4. **Never bypass soundness.** Every macro-generated declaration or expression is type-checked, effect-checked, escape-checked, affine-checked, and Core-IR-verified by the exact same compiler passes as hand-written Exp. A macro can never silence a check, fabricate an unproven capability, or mutate Core IR unsafely.
5. **Hygiene by default, explicit opt-in to call-site names.** Generated locals and private references never collide with or get hijacked by user bindings.
6. **Zero runtime macro tax.** No macro code, Odin runtime, or reflection metadata is ever emitted into compiled application output.
7. **Beautiful, canonical Exp syntax.** Every macro invocation parses cleanly without executing macros, formats deterministically under `exp fmt`, and preserves accurate diagnostics, machine-applicable `exp fix` edits, Source Map v3, `.d.mts` declarations, and LSP hover/go-to-definition.

---

## 2. Surface Syntax

Exp extends `#attribute` syntax in four minimal, LL(1)-unambiguous ways while adding **zero keywords**:

### 2.1 Qualified Attribute Paths (`#mod.attr`)

Built-in compiler attributes remain bare (`#tail`, `#inline_blocks`, `#extern(...)`, `#inline`, `#derive(...)`, `#macro(...)`). Library macros resolve through the module's explicit `import` aliases:

```exp
import ui = "exp/ui"
import json = "exp/json"
import http = "exp/http"

#ui.component
export fn Counter()
    ...
end

#http.get("/users/{id}")
export fn getUser(id: UserId) -> User ! {Users, Fail<UserError>}
    Users.find(id)
end
```

Macro arguments reuse Exp's existing positional and named argument syntax (`#ui.component(tag: "x-counter", shadow: true)`). Because module-qualified paths use the same `import` graph as functions and types, there is no ambient global macro namespace, no name shadowing across packages, and `O(top-level)` dependency extraction remains intact.

### 2.2 Derive Attributes (`#derive(...)`)

`#derive` is a built-in additive dispatcher attribute for `struct` and `enum` declarations, accepting one or more module-qualified derive macros (with optional arguments):

```exp
#derive(json.Encode(renameAll: "camelCase"), json.Decode)
export struct User
    id: UserId
    displayName: String
    #json.skip
    passwordHash: String
end
```

**Derive contract:** A `derive` macro is strictly additive. It receives the target `struct`/`enum` AST (including any inert member attributes belonging to its module) and may emit companion declarations (`fn`, `struct`, `enum`, `type`, `trait`, `effect`, `handler`, `binding`), but may **never** alter or remove the annotated `struct`/`enum`. Multiple derives in `#derive(A, B)` expand left-to-right against the original type AST, so their outputs are mutually independent and deterministic.

### 2.3 Member Attributes (Fields, Variants, Operations, Trait Methods)

Attributes may attach to structural members so macros can inspect per-field or per-operation metadata without fragile string conventions:

- `struct` fields and named record `type Name = { ... }` fields (`#json.rename("user_id")`, `#ui.prop`)
- `enum` constructors (`#json.tag("created")`)
- `effect` operations (`#ui.reactive`, `#http.header("X-Request-Id")`)
- `trait` method signatures and `handler` clauses

Member attributes are **inert metadata** unless an enclosing declaration macro (or a member-level macro) consumes them. An unrecognized or unconsumed member attribute is a compile error (`E0019_Invalid_Attribute`), never silently ignored.

### 2.4 Freestanding Macro Invocations (`#path!(...)`)

Freestanding macros generate declarations at module top level or expressions inside blocks. They use a trailing `!` after the qualified macro path so an LL(1) parser with zero symbol lookup can distinguish them unambiguously from declaration attributes:

```exp
import proto = "exp/proto"
import sql = "exp/sql"
import embed = "exp/embed"

-- Top-level item macro: generates types and codecs; NEVER attaches to `fn findUser`
#proto.include!("schema/user.proto")

export fn findUser(id: Int) -> Option<User> ! {Db}
    -- Expression macro: validates SQL against schema and generates typed query call
    #sql.query!("SELECT id, name FROM users WHERE id = $1", id)
end

logoBytes = #embed.bytes!("assets/logo.svg")
```

Freestanding invocations also accept Exp's trailing `do ... end` block syntax when expressive:

```exp
router = #http.routes! do
    get("/health", healthCheck)
    get("/users/{id}", getUser)
    post("/users", createUser)
end
```

**Why `!` is unambiguous in Exp:** In `LANGUAGE.md`, `!` only appears after `-> Type` in function/operation signatures (`! {Eff}`). It never follows an identifier immediately after `#`. Thus:
- `#mod.name` / `#mod.name(args)` always attaches as an attribute to the immediately following declaration or member.
- `#mod.name!(args)` / `#mod.name! do ... end` is always a freestanding item or expression macro invocation.

### 2.5 Declaring Macros in Exp Modules (`#macro(...)`)

A library exports its Odin macros through its normal `.exp` module interface using `#macro(...)` on a bodyless `fn` declaration (mirroring `#extern(js, ...)` in `LANGUAGE.md §11`):

```exp
-- In exp/ui/mod.exp

--- Compiles a declarative UI function into a target-specialized, zero-overhead component.
#macro(
    package: "./macros/ui_macros",
    entry: "ui_component",
    kind: "attribute",
    targets: ["fn"],
    phases: ["syntax", "semantic", "specialize"],
)
export fn component(tag: Option<String> = None, shadow: Bool = false)
end

--- Marks an effect operation as a reactive read source for compile-time UI tracking.
#macro(
    kind: "inert",
    targets: ["effect_op"],
)
export fn reactive()
end
```

Benefits of declaring macro interfaces as bodyless `#macro` functions:
1. **Typed macro arguments:** `#ui.component(shadow: 123)` fails with `E0038_Type_Mismatch` before invoking the Odin binary.
2. **First-class tooling:** Doc comments (`---`), parameter signatures, go-to-definition (`#ui.component` jumps to `exp/ui/mod.exp`), `exp sig`, and `exp diff` work uniformly.
3. **Runtime call protection:** Calling `ui.component()` as a normal expression is rejected (`E0070_Macro_Called_As_Value`).
4. **Declared inert attributes:** `#macro(kind: "inert", targets: [...])` registers marker attributes (like `#json.rename`, `#ui.reactive`) so typos are caught at compile time while valid markers carry typed argument validation.

### 2.6 Grammar Delta (`LANGUAGE.md §12`)

```ebnf
attrPath     ::= ident ('.' (ident | Upper))*
attr         ::= '#' attrPath ('(' args ')')?
macroInvoke  ::= '#' attrPath '!' ('(' args ')')? doBlock?

item         ::= importDecl
               | macroInvoke
               | attr* 'export'? (fnDecl | typeDecl | structDecl | enumDecl
                                  | traitDecl | effectDecl | handlerDecl | binding)
               | expr

fieldDecl    ::= attr* 'mut'? ident ':' type ('=' expr)?
ctorDecl     ::= attr* Upper ('(' ... ')')?
opSig        ::= attr* ident ...
fnSig        ::= attr* 'fn' ident ...
primaryExpr  ::= ... | macroInvoke
```

No existing valid `.exp` program changes meaning. `exp fmt` formats all macro attributes and `#path!(...)` invocations canonically without executing any macro.

---

## 3. Compilation Phases and Expansion Semantics

Macro execution is split into three explicit, strictly ordered phases integrated into Exp's existing pipeline:

```
Source (.exp)
  │
  ▼
[Lexer + Parser] ──────────────────────────────────► Flat Ast_Module (pure syntax)
  │
  ▼
[Phase 1: Syntax Expansion] ───────────────────────► Expanded Ast_Module + Provenance Table
  │   • #derive, syntax #attr, #item!, #expr!
  │   • Generates decls, types, structs, enums, traits, effects, handlers, signatures
  │   • Bounded worklist, deterministic source order
  │
  ▼
[Sema Pass 1: Resolve + HM/Row/Effect/Escape/Affine Inference (SCC order)]
  │
  ▼
[Phase 2A: Semantic Transform] ────────────────────► Rewritten Ast_Module (SCC order)
  │   • Inspects inferred types, effects, errors, capability classes, escape & affine modes
  │   • Rewrites annotated decls / emits companion decls
  │   • Re-runs full Sema on rewritten decls + invalidated reverse deps if sig_hash changed
  │
  ▼
[Phase 2B: Semantic Validation (Read-Only)] ───────► Diagnostics + Machine-Applicable Fixes
  │   • Inspects final verified Sema state (cannot mutate AST)
  │   • Enforces domain invariants (a11y, design tokens, architecture boundaries)
  │
  ▼
[Phase 3: Target & Call-Site Specialization] ──────► Specialized Ast_Module
  │   • Inspects monomorphic instantiations, constant args, static Handle_Plan, Target_Config
  │   • Emits target-specialized AST (Web DOM, SSR, Aether C99, iOS, Android)
  │   • Local Sema verification on specialized clones
  │
  ▼
[Core IR Lowering + Core IR Verifier] ─────────────► Verified Portable Core_Module
  │
  ├──► T0 Semantic Oracle (differential verification)
  ├──► JS Backend (ES2022+ ESM + Source Map v3 + .d.mts)
  └──► C99 / Future Native Backends
```

### 3.1 Phase 1: Syntax Expansion (Pre-Sema)

- **Trigger:** Any declaration, member, or expression carrying a macro with `"syntax"` in its `phases` (including all `derive`, `item`, and `expr` macros).
- **Inputs:** Parsed AST slice of the target item/invocation, validated attribute arguments, current module's import table, and `Target_Config` (backend, UI target, build profile, feature flags).
- **Outputs:**
  - `derive`: Zero or more sibling top-level declarations.
  - `attribute`: Replacement declaration (optional; may be modified signature/body) plus zero or more sibling declarations.
  - `item`: Zero or more top-level declarations replacing `#mod.item!(...)`.
  - `expr`: Replacement expression/block AST replacing `#mod.expr!(...)`.
  - Diagnostics and machine-applicable `Text_Edit`s.
- **Ordering:**
  1. Top-level items expand in strict **source order** (never hash-table order, `EXP_STYLE.md §10.2`).
  2. Stacked attributes on one declaration expand **outer-to-inner** (top attribute wraps/transforms the declaration seen by lower attributes).
  3. `#derive(A, B, C)` expands left-to-right against the unmodified target type AST.
  4. Expression macros inside a declaration expand top-down (outermost `#expr!` first so an outer macro can inspect an inner `#expr!` if desired, then any remaining inner `#expr!` invocations expand).
  5. Newly emitted declarations or expressions carrying Phase 1 macros are queued in source order at `depth + 1` until a fixed point is reached or a hard limit triggers.

### 3.2 Phase 2: Semantic Expansion (Post-Inference)

Phase 2 operates on **compiler-proven semantic facts** computed by `src/sema/`.

#### Available Semantic Queries (Read-Only Snapshot)
A Phase 2 macro can query (via stable SDK handles, never raw compiler pointers):
- **Types (`Type_View`):** Primitives, `Option<T>`, `List<T>`, `Vector<T>`, `Map<K, V>`, `Ref<T>`, tuples, structural records (canonical sorted fields + row tail), nominal `struct`s (fields, `mut` flags, defaults, `is_affine`), `enum`s (variants, tags, payload fields), `distinct` underlying type, `Opaque_Extern` (TS/extern name, `super_type` inheritance chain, subtype predicate `is_subtype(a, b)`), functions (params, return type, effect row, generic params).
- **Effects & Errors (`Effect_Row_View`):** Concrete effect entries (`Eff_Def`, type args, linearity `E¹`), row tail variable, restrictable `Fail<E[C1 | C2]>` constructor bitmasks, and handler capability class (`Service` vs `Root_Control` vs `Scoped_Control`).
- **Resolution & Ownership (`Node_Sema_View`):** Exact resolved symbol kind (`Local`, `Fn`, `Method_Fn`, `Effect_Op`, `Handler_Ctor`, `Nominal_Field`, `Record_Field`, etc.), inferred `Escape_Mode` (`Second_Class` vs `First_Class`) for closures/locals/params, `is_affine`, `is_affine_sink`, `is_affine_lent`, `is_mutated`, and constant-evaluability of literals.
- **Trait & Cross-Module Facts:** `implements_trait(type, trait_def)`, exported signatures and inert attributes of declarations imported from other modules (crucial for inspecting `effect CartStore`'s `#ui.reactive` operations or `Signal<T>` return types across module boundaries).

#### Phase 2A: Semantic Transformation & Rechecking Rules
Phase 2A macros may transform an annotated declaration's body, transform its signature (params, generics, constraints, return type, effect row), or emit companion declarations.

To guarantee **determinism, minimal work, and termination**, Phase 2A obeys five strict rules:
1. **SCC Topological Order:** Phase 2A runs in the module's sorted dependency SCC order (callees before callers, deterministic tie-breaking by source offset).
2. **Single-Fire Per `(Decl, Macro)`:** A Phase 2A macro executes at most once on a given declaration. Re-emitting the same Phase 2A macro attribute onto the rewritten declaration is an immediate error (`E0075_Macro_Semantic_Cycle`).
3. **Bounded Cascading Rounds:** If a Phase 2A macro emits a *new* sibling declaration carrying a *different* Phase 2A macro, that sibling expands in the next round up to `MAX_SEMANTIC_ROUNDS = 4`.
4. **Full Re-Inference + Early-Cutoff Invalidation:**
   - Every rewritten or newly emitted declaration is checked from scratch by `sema` (name resolution, type/row/effect/error/escape/affine inference, exhaustiveness, `#tail`/`#inline_blocks` proofs).
   - The compiler computes `post_sig_hash` (`src/sema/sig_hash.odin`) and compares it with `pre_sig_hash`:
     - **Signature unchanged (`post_sig_hash == pre_sig_hash`):** Body-only transformation. **Zero callers and zero downstream modules are invalidated.**
     - **Signature changed (`post_sig_hash != pre_sig_hash`):** Only reverse-dependent declarations in the module's call/type graph are invalidated and re-inferred in topological order. Downstream modules in the workspace recheck only if the module's exported `export_sig_hash` changed (reusing `Module_Workspace_Slab` early cutoff in `src/incremental/workspace.odin`).
5. **Mutual Signature Cycle Rejection:** If declarations `A` and `B` are in the same SCC and both have signature-changing Phase 2A macros without an explicit type/effect annotation breaking the cycle, the compiler rejects the cycle deterministically with `E0075_Macro_Semantic_Cycle` and suggests annotating one signature.

#### Phase 2B: Read-Only Semantic Validation
Phase 2B runs once after all Phase 2A expansions and rechecks have converged. Phase 2B macros cannot modify AST or emit declarations; they only emit structured diagnostics (`Error`, `Warning`, `Note`) with spans and machine-applicable `Text_Edit`s. Because they are pure observers over final Sema state, Phase 2B validators can run in deterministic declaration order with zero invalidation cascades.

### 3.3 Phase 3: Target and Call-Site Specialization

Phase 3 runs after Phase 2B succeeds and immediately before Core IR lowering. It solves a problem neither syntax macros nor declaration-local semantic macros can solve alone: **call-site and handler-context specialization**.

- **Trigger:** A call site invoking a function/component registered with `"specialize"` in its macro `phases`.
- **Additional Call-Site Facts Visible to Phase 3:**
  - Concrete monomorphic type arguments at the call site.
  - Compile-time constant arguments (literals, constant records/enums/flags).
  - **Statically known enclosing handlers** from `Sema.handle_plans` (`Handle_Plan` / `Handle_Bind_Plan`): e.g., knowing whether a component is called inside `handle ... with LiveCartStore(...)` vs `handle ... with StaticCartStore(...)`, or `WebDomRenderer` vs `SsrRenderer`!
  - Full `Target_Config` (`backend`, `ui_target`, `profile`, `features`).
- **Output:** A specialized companion function AST (deduplicated by specialization key so identical call sites share one specialized function!) and a call-site rewrite pointing to it.
- **Verification:** Each specialized clone runs through local `sema` checking (purely within the clone, never invalidating unrelated declarations) before entering the unchanged `src/sema/lower.odin` -> `src/core_ir/verify.odin` pipeline.

**Why Phase 3 lowers to Typed Exp AST rather than mutable Core IR:**
- Preserves Core IR as an internal, evolvable compiler contract (`EXP_STYLE.md §11`).
- Guarantees 100% of Exp's type, effect, escape, affine drop, and concurrency invariants on every specialized variant without trusting macro authors to hand-assemble valid Core IR.
- Allows `T0` to evaluate macro-expanded and specialized programs directly for differential testing against JS and C99 backends.
- Still hits the exact `1.00x` native/vanilla performance floor because Exp's `#extern(js, ..., raw: true)` and `#extern(c, ...)` bindings plus `#inline` / `#inline_blocks` / `mut` structs lower 1:1 to raw target operations (`docs/design/05-web-platform-integration.md`).

---

## 4. Hygiene and Name Resolution

Exp adopts **mixed-site hygiene** (inspired by Racket/Scheme syntax marks and Rust 2018+ `Span::mixed_site()`), stored in a cold side table so non-macro AST nodes pay zero bytes (`EXP_STYLE.md §6.1`):

1. **Default is hygienic (`Def_Site`):**
   - Local variables created by a macro carry `(Str_Id, Expansion_Id)`. They never shadow user variables (`E0034` is never falsely triggered), never capture user locals, and cannot be accessed accidentally by user expressions spliced into the macro output.
   - Free type, function, effect, and handler references emitted by a macro with `Def_Site` hygiene resolve in the **macro's defining module** (and prelude), NOT in the caller's lexical scope. Even if the user defines a local `fn signal()` or shadows `List`, macro-generated code binds cleanly to the library's own `ui.signal` and prelude `List`.
   - **Automatic Hygienic Module Import:** If module `A` invokes `#ui.component` from `"exp/ui"`, references emitted by `ui_component` to internal exported helpers of `"exp/ui"` (or `"exp/ui"`'s declared runtime support module) resolve via an implicit hygienic import attached to the expansion context without polluting `A`'s visible namespace.
2. **Explicit call-site resolution (`Call_Site`):**
   - Macros explicitly opt into `Call_Site` hygiene when generating user-facing names (`fn User.toJson(self)`, `handler LiveCartStore`) or when referencing identifiers supplied by the user in macro arguments or spliced user AST subtrees (which retain their original `SYNTAX_CTX_ROOT` mark).
3. **No unhygienic string pasting:** Macros construct typed AST nodes through the Odin SDK (or checked quasiquotation that parses into hygienic AST nodes), never raw unparsed string concatenation into the surrounding file.

---

## 5. Soundness Guarantees and Invariants

Every invariant in `EXP_STYLE.md §1.1`, `§10`, and `§11` holds unconditionally in the presence of macros:

| Guarantee | Enforcement Mechanism |
|---|---|
| **Type & row soundness** | All Phase 1, 2A, and 3 AST outputs run through full `sema` unification and exhaustiveness checking. |
| **Effect & error safety** | Macros cannot suppress `Fail<E[...]>` or arbitrary effects; any effect performed by generated code must appear in the checked effect row or be handled by a type-checked `handle ... with`. |
| **Capability escape safety** | Scoped control capabilities cannot escape in macro-generated closures (`E0047`). |
| **Affine resource & `defer` safety** | Macro-generated resource handles obey single-use affine ownership (`E0050`), multi-shot linearity `E¹` (`E0049`), and LIFO cleanup across normal exit, `return`, `Fail`, and cancellation. |
| **Concurrency linearization** | Macro-generated async code lowers through the unchanged Core IR `Async` / `AbortSignal` / `Async.scope` pipeline (`docs/design/04-concurrency-semantics.md`). |
| **Core IR & `T0` integrity** | Core IR verifier runs on all macro-expanded modules in debug/test builds; `T0` differentially validates JS and C99 outputs on macro-expanded programs. |
| **Bounded termination** | Hard bounds on expansion depth (`32`), total expansions per module (`4096`), emitted AST nodes per call (`65,536`), semantic rounds (`4`), Wasm fuel (`50M` ops), and linear memory (`64 MB`). |
| **Determinism** | Zero wall-clock, RNG, host I/O, or hash-map-order dependence; identical inputs produce byte-identical AST, signatures, interface hashes, JS/C99 output, Source Maps, and `.d.mts`. |

---

## 6. Diagnostics, Source Provenance, and Tooling

### 6.1 Span Provenance
Every macro-emitted AST node retains a `Provenance_Id` linking:
- **Mapped user span:** By default the invoking `#attr` / `#macro!` span, or a fine-grained user expression span explicitly preserved by the macro (e.g., pointing straight at `{count.get()}` inside `#ui.component`).
- **Expansion frame:** Macro module, macro name, phase, and parent `Provenance_Id` (for nested expansions).

### 6.2 Structured Macro Diagnostics and Machine Fixes
Macros emit diagnostics through the SDK using either compiler-standard codes or namespaced macro diagnostic codes (e.g., `M[ui/a11y-missing-alt]`, serialized alongside a stable compiler envelope code `E0078_Macro_Diagnostic` / `W0011_Macro_Warning` in `exp check --json`):

- Every diagnostic carries severity (`Error` | `Warning` | `Note`), exact user `Byte_Span`, concise message, optional secondary spans, and optional machine-applicable `Text_Edit` fixes.
- `exp fix` validates every macro-emitted `Text_Edit` for non-overlapping bounds inside the user source file and applies semantics-preserving fixes identically to built-in diagnostics (`EXP_STYLE.md §13.2`).

### 6.3 Reserved Compiler Diagnostic Codes for Macros

| Code | Name | Meaning |
|---|---|---|
| `E0070` | `Macro_Called_As_Value` | Attempted to invoke a `#macro` declaration as a runtime function |
| `E0071` | `Macro_Fuel_Exceeded` | Macro execution exceeded deterministic instruction fuel budget |
| `E0072` | `Macro_Expansion_Depth_Exceeded` | Nested macro expansion exceeded `MAX_MACRO_EXPANSION_DEPTH` (32) |
| `E0073` | `Macro_Expansion_Limit_Exceeded` | Module exceeded `MAX_MACRO_TOTAL_EXPANSIONS_PER_MODULE` (4096) |
| `E0074` | `Macro_Output_Too_Large` | Single macro emitted more than `MAX_MACRO_EMITTED_NODES` (65,536) |
| `E0075` | `Macro_Semantic_Cycle` | Cyclic Phase 2A signature dependency or self-retriggering semantic macro |
| `E0076` | `Macro_Capability_Denied` | Macro requested `read_files` or `read_env` not granted in `exp.toml` |
| `E0077` | `Macro_Trap` | Macro trapped (OOB memory, unreachable, stack overflow, invalid ABI payload) |
| `E0078` | `Macro_Diagnostic` | Domain error emitted by a macro (includes namespaced `macro_code`) |
| `E0079` | `Macro_Invalid_Target` | Macro applied to unsupported declaration/member kind |
| `E0080` | `Macro_Artifact_Integrity` | Macro `.wasm` missing or SHA-256 mismatch against `exp.macros.lock` |
| `W0011` | `Macro_Warning` | Domain warning emitted by a macro (includes namespaced `macro_code`) |

### 6.4 CLI, LSP, MCP, Source Maps, and `.d.mts`
- **`exp expand <file.exp> [--phase=syntax|semantic|all] [--decl=Name]`**: Prints formatted, canonical Exp source showing the exact post-expansion code (`exp fmt` layout) for inspection and debugging.
- **`exp sig` / `exp diff`**: Displays final post-Phase-2A signatures and highlights any changes to macro versions, `.wasm` SHA-256 digests, or requested capabilities (`read_files`, `read_env`).
- **`exp lsp` / `exp mcp`**: Full hover types/effects on macro-annotated declarations and generated methods, go-to-definition to `#macro` declarations and generating `#derive` attributes, quick fixes for macro `Text_Edit`s, and an `"Expand macro"` code action / MCP tool.
- **Source Map v3 (`src/js_backend/sourcemap.odin`)**: Macro-generated Core IR nodes preserve mapped user `Core_Origin` spans, so stack traces, breakpoints, and profiler flamegraphs map directly to original `.exp` lines.
- **TypeScript `.d.mts` (`src/js_backend/dts.odin`)**: Exported macro-generated structs, enums, handlers, and specialized component entry points emit strict TypeScript declarations verified by `tsc --noEmit --strict`.
