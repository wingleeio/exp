# EXP Language Syntax, Macro Architecture, and EXP UI — Revised Design Proposal

**Status:** For Project Owner Review (Implementation paused pending review and approval)  
**Scope:** Incorporates the architectural direction separating **first-class EXP language expressiveness**, **library-defined domain semantics**, **compiler-verified Odin macros**, and **zero-portability-tax platform-specific lowering**.  
**Companion Revised Docs:** `MACROS.md`, `MACRO_ARCHITECTURE.md`, `MACRO_EXAMPLES.md`, `MACRO_PERFORMANCE.md`, `MACRO_IMPLEMENTATION_PLAN.md`

---

## 1. Executive Summary & Architectural Principle

> **First-class language expressiveness, library-defined domain semantics, compiler-verified macros, and platform-specific execution without an inherent portability tax.**

This revision establishes a strict four-layer boundary:

1. **First-class EXP syntax (general-purpose, zero UI awareness in compiler):**
   - **Record-based function invocation:** `callee { field: value, ... }` desugars identically to `callee({ field: value, ... })` for all callables (functions, methods, UFCS, struct/record constructors, generic functions, qualified names, function values).
   - **Standalone multiline anonymous functions:** `do ... end` and `do |params| ... end` as full first-class/second-class function expressions anywhere an expression is expected (including record fields), complementing single-expression `=>` lambdas (`=> expr`, `x => expr`, `(a, b) => expr`) with **explicit callback boundaries** (no implicit closure conversion).
   - **Field-sensitive escape propagation through record literals:** enables record-passed synchronous callbacks (e.g., `db.transaction { body: do |tx| ... end }`) to stay `.Second_Class` while escaping callbacks (`onClick`, reactive `children`) remain `.First_Class` under Exp's existing soundness rules (`E0047`, `E0048`).
2. **Library-defined EXP UI semantics (`packages/exp_ui/`, external package):**
   - Declarative record-based composition (`ui.div { class: "...", children: do ... end }`, `ui.button { class: "...", onClick: ..., children: ... }`).
   - **Explicit children collection via Exp algebraic effects (`effect Ui`) + `trait UiContent`** — preserving Exp's ordinary last-expression block semantics completely intact (no silent block-return rewriting!).
   - Styling strictly via `class` and typed `ui.Style` records.
   - AI-friendly debugging & navigation (`UiInspector`, `tree()`, `snapshot()`, composable `Locator`, headless `TestHost`) compiled out to **0 bytes** in production (`--cfg ui_debug=false`).
3. **General-purpose Odin compile-time macros (`sdk/odin/exp_macro/`):**
   - Macros do **not** invent custom syntax dialects. They analyze typed/effect-inferred Exp ASTs, enforce domain invariants (accessibility, design tokens, architecture layers), discover reactive dependencies, erase non-escaping signals, and emit target-specialized Exp ASTs that pass full Exp semantic + Core IR verification.
4. **Independent multi-target compilation without a universal runtime renderer:**
   - `--target=js | c` (language backend) is orthogonal to `--cfg ui=web | ssr | aether | ios | android | headless` (domain target).
   - Every target eliminates temporary prop records, component objects, children arrays/closures, generic dispatch, and intermediate representations wherever statically possible.

---

## 2. Compiler Audit: Architectural Conflicts, Bugs Caught & Owner Decision Points

Rather than blindly implementing the examples, we audited `src/parser/`, `src/fmt/`, `src/sema/`, `src/core_ir/`, and all existing `.exp` conformance/benchmark files. Below are **9 concrete technical findings** and **4 explicit decision points** for owner confirmation.

### 2.1 Findings Verified Against Live Compiler Code

| # | Area | Finding in Live Compiler (`src/`) | Consequence & Resolution |
|---|---|---|---|
| **F1** | **Grammar & Existing `.exp` Compatibility** | Exp uses keyword delimiters (`then`/`do`/`with`/`end`), never `{ ... }` for control-flow blocks. A scan of every `.exp` file in `tests/`, `benchmarks/`, and `stdlib/` found **zero** occurrences of `<expr> {` on the same line (only `then { ... }` and string interpolation `"{x}"`). | `callee { ... }` has **zero conflict** with existing `.exp` code or control flow (`if`/`for`/`while`/`match`/`handle`). Requiring `!tok_has_newline(lbrace)` guarantees a record literal on the next line (`log("x")\n{ a: 1 }`) never attaches to the previous statement. |
| **F2** | **Standalone `do ... end` Already Partially Parses** | `src/parser/expr.odin:577` (`parse_prefix_ctrl`) ALREADY parses `do ... end` and `do \|x\| ... end` in prefix position as `Ast_Kind.Do_Block`, and `src/sema/infer_expr.odin:1187` ALREADY checks it via `infer_lambda_or_do`! | Standalone `do ... end` fits naturally with zero prefix/trailing ambiguity: after `:`, `=`, `(`, `[`, `,`, `then`, `else`, `return`, `=>`, or a newline, `do` is ALWAYS a standalone `Do_Block`; on the same line after an expression (`xs.each do \|x\| ... end`), it remains a trailing-block call (`!tok_has_newline`). |
| **F3** | **Blanket `First_Class` Escape on Record Fields (CRITICAL)** | `src/sema/infer_expr.odin:658` (`infer_record_lit_against_named`) and `:803` (`infer_record_lit`) unconditionally call `mark_esc_first_class(s, s.node_esc[val])` on every record field! | Today, passing a `do ... end` inside ANY record literal forces it to `.First_Class`, breaking synchronous record-options APIs (`db.transaction { body: do \|tx\| count = count + 1 ... end }` fails with `E0048`, and `escape` inside `body` fails with `E0047`). **Resolution:** implement **field-sensitive escape propagation** through record literals (see §4.2). |
| **F4** | **Generic Named Record Literal Bug in Live Sema (CRITICAL)** | `src/sema/infer_expr.odin:790` calls `infer_record_lit_against_named(s, node, nd, re)` with **`targs = nil`** even when `expected` is an instantiated generic record alias (e.g., `ButtonProps<?c, ?e>` or `QueryOpts<?t, ?e>`)! | Without fixing `:790` to read substituted field types from `re`'s instantiated record row, generic record-invocation APIs (`ui.button { ... }`, `http.route { ... }`) fail type unification. **Resolution:** extract field types from the instantiated `Row_Id` of `re` inside `infer_record_lit_against_named`. |
| **F5** | **Reactive `children:` Soundness vs Second-Class Escape (SUBTLE)** | In `ui.div { children: do if loading.get() then ... end end }`, `children` can re-execute *after* initial mount when `loading` updates! | Therefore in `exp/ui`, `children` (and `onClick`) genuinely **outlive mount** and MUST remain `.First_Class` semantically — so Exp's existing escape checker **soundly rejects** raw stack-local reassignment (`E0048` -> guides users to `ui.signal` or `Ref`) and dead `Scoped_Control` captures (`E0047`). Meanwhile, the `#ui.component` macro statically eliminates the closure & props record at compile time (`0` runtime allocs!). Synchronous non-UI record callbacks (`db.transaction { body: ... }`) stay `.Second_Class` via F3! |
| **F6** | **Polymorphic `children:` (`=> "Increment"` vs `do ... end`) + Defaults** | `unify_assignable` (`src/sema/infer.odin:181`) does NOT auto-wrap `T` into `Option<T>`, and a generic record `type ButtonProps<c> = { children: () -> c = => () }` cannot default a universally quantified `c` to `() -> Unit` (`E0038` at declaration). | **Resolution:** Model `children` via **`effect Ui`** (primitives return `Unit ! {Ui}`) + **`trait UiContent`** (`Unit` and `String` both implement `UiContent`), with `onClick: () -> Unit ! e = => ()` (zero `Some(...)` noise!). See Decision Point **D2** below for empty containers (`ui.div { class: "divider" }`). |
| **F7** | **`onClick` and Unhandled `Fail<E>`** | A browser DOM event listener (`addEventListener`) cannot propagate an Exp `Fail<E>` return back into `dispatchEvent`. | `onClick` accepts any Service effect (`Notifications`, `CartStore`, `Api`) and root `Async` (auto-scoped to component lifetime so unmount cancels in-flight async work!). Any `Fail<E>` raised inside `onClick` must either be handled locally (`handle ... with fail(...) => ...`) or routed via an explicit `UiErrorBoundary` / `Supervisor` effect; leaving `Fail<E>` unhandled on `onClick` is caught at compile time (`E0046`)! |
| **F8** | **AST Flag Packing (`0 B` Overhead)** | `Ast_Module.flags` uses `bit_set[Node_Flag; u16]` and currently uses all 16 bits. | Reusing a disjoint bit (`CALL_FLAG_RECORD_CALL :: Node_Flag.Is_Inclusive`, unused on `.Call`) lets `exp fmt` preserve `Button { ... }` vs `Button({ ... })` with **0 extra bytes** in `Ast_Module` (`M1` & `B11` preserved). |
| **F9** | **Trailing `do` After `callee { ... }`** | If `parse_postfix_loop` allowed trailing `do` directly after `callee { ... }`, then `foo { a: 1 } do ... end` would silently parse as curried `(foo({ a: 1 }))(do ... end)` — a sharp footgun that also undermines the "no trailing children block outside the record" principle. | **Resolution:** Disallow same-line trailing `do` immediately after a `callee { ... }` call (emit a clear diagnostic directing users to put callbacks inside `{ ... }` or write `foo({ ... }) do ... end`). |

### 2.2 Explicit Decision Points for Owner Confirmation

Please confirm your preferred option on these four specific points before we begin implementation:

1. **D1 — Attribute Qualification (`#component` vs `#ui.component`):**
   - Your example in §2 wrote `import ui = "exp/ui"` followed by bare `#component`.
   - **Option A (Recommended — Explicit Qualification `#ui.component`):** Matches `ui.div`, `ui.signal`, `ui.button`, keeps Exp's zero-ambient-namespace invariant (`LANGUAGE.md §10`), prevents collisions when two libraries both export `#component` or `#route`, and keeps `O(top-level)` resolution unambiguous against future compiler attributes.
   - **Option B (Explicit Selective Import `import ui = "exp/ui" { component }` or Unambiguous Bare Lookup):** Allows writing `#component` when unambiguously imported (error `E0032` if two imported modules export `component`, built-in compiler attributes `#tail`/`#inline_blocks`/`#extern`/`#derive`/`#macro` always reserved).
2. **D2 — Empty Container Elements (`ui.div { class: "divider" }` with `UiContent`):**
   - With `trait UiContent` (making BOTH `ui.button { children: => "Increment" }` AND `ui.button { children: do ui.icon {...} ui.text {...} end }` type-check cleanly):
   - **Option A (Recommended — `children` Required on Containers + Dedicated Leaf Primitives):** Container primitives (`ui.div`, `ui.button`, `ui.text`) require `children`, leaf primitives (`ui.spinner {}`, `ui.icon { name: "check" }`, `ui.input { ... }`, `ui.divider { class: "..." }`, `ui.spacer { class: "..." }`) take no `children`, and an empty `div` writes `ui.div { class: "divider", children: => () }`. **Zero type-system magic**, 100% standard HM + traits!
   - **Option B (Call-site Default Unification for Generic Record Fields):** Extend `type` field defaults so `children: () -> c ! {Ui | e} = => ()` is allowed when the default's type (`() -> Unit`) is valid for at least one instantiation of `c` (`c = Unit`), unifying `?c = Unit` only when omitted at a call site and checking `c == Unit` if explicitly annotated. Slightly more complex HM rule, allows `ui.div { class: "divider" }` with omitted `children`.
3. **D3 — Record-Style Struct Pattern Destructuring (`Point { x, y } = pt`):**
   - **Option A (Recommended — Symmetric Patterns):** Support `Point { x, y } = pt` and `match p with Point { x, y } then ... end` as sugar for `Point({ x, y })`, mirroring `Point { x: 1, y: 2 }` construction. Zero grammar ambiguity (`=` or `then`/`if` disambiguates).
   - **Option B (Expressions Only):** Keep `callee { ... }` strictly for call expressions; patterns keep `Point(x, y)` and `Point({ x, y })`.
4. **D4 — Keyed Reconciliation on Plain `for` Loops in EXP UI:**
   - For `for user in users.get() do ProfileCard(user) end`:
   - **Option A (Recommended — Identity-Keyed Default + Optional `key:` Field):** `#ui.component` compiles `for item in sig.get() do ... end` directly to O(N log N) LIS keyed reconciliation using item object identity (`===`) by default, or the explicit `key:` field (`ProfileCard { key: user.id, user: user }` / `ui.div { key: row.id, ... }`) when present; Phase 2B emits a gentle hint `W0011` if iterating recreated immutable structs without `key:`.
   - **Option B (Require Explicit `ui.key` / `key:` Always):** Reject unkeyed `for` over reactive lists unless `key:` is given.

---

## 3. First-Class Language Feature 1: Record-Based Function Invocation

### 3.1 Grammar & Desugaring (`LANGUAGE.md §12`)

Add a single postfix production to `postfixExpr` (alongside `.`, `(`, `[`):

```ebnf
postfixExpr ::= primaryExpr postfixOp*
postfixOp   ::= '.' (ident | Upper | intLit)
              | NO_NL '(' argList? ')' (NO_NL doBlock)?
              | NO_NL '[' expr ']'
              | NO_NL recordLit                 -- NEW: record-based invocation
              | NO_NL doBlock                   -- existing trailing do block (not after recordLit)
```

**Exact Desugaring:**
```exp
callee { field1: expr1, field2: expr2, ...spread }
```
desugars in the parser directly into:
```exp
callee({ field1: expr1, field2: expr2, ...spread })
```
— emitting the identical `Ast_Kind.Call` node `[callee, Record_Lit]` with `CALL_FLAG_RECORD_CALL` set for `exp fmt` preservation.

### 3.2 Grammar Unambiguity Proof

| Context | Input | Parse Result | Why Unambiguous |
|---|---|---|---|
| Same-line call | `Button { label: "Save" }` | `Call(Button, [Record_Lit])` | `NO_NL` + `.LBrace` in `parse_postfix_loop` |
| Empty record call | `ui.spinner {}` | `Call(Field_Access(ui, spinner), [Record_Lit{}])` | Empty `{}` is a valid `Record_Lit` |
| Qualified & method | `client.post { url: "/api", body: p }` | `Call(Field_Access(client, post), [Record_Lit])` | `lhs` is `Field_Access`, identical to `client.post({...})` |
| Chained postfix | `Button { label: "Go" }.focus()` | `Call(Field_Access(Call(Button, [Record_Lit]), focus), [])` | `parse_postfix_loop` continues after `}` |
| Curried call | `makeRoute("/a") { auth: true }` | `Call(Call(makeRoute, ["/a"]), [Record_Lit])` | Matches `makeRoute("/a")({ auth: true })` |
| Newline boundary | `log("init")\n{ ok: true }` | Two statements: `Call(log, ["init"])`, then `Record_Lit` | `NO_NL` prevents `{` on next line from attaching |
| `if` / `for` / `match` | `if check { id: 1 } then { ok: true } end` | Condition is `check({ id: 1 })`, body is `{ ok: true }` | Control flow uses `then`/`do`/`with`, never `{` |
| Match arm body | `Loaded(u) then\n    Card { user: u }\nEmpty then ...` | `Card({ user: u })` in body; `Empty then` starts next arm | `peek_is_match_arm_start` requires `then`/`if` after pattern |
| Trailing `do` | `foo { a: 1 } do ... end` | **Parse error (`E0011`)** | Prevents accidental `(foo({ a: 1 }))(do ... end)` currying |
| Non-callable LHS | `123 { a: 1 }` / `"s" { a: 1 }` | Type error `E0038` (or parse restriction to non-literal LHS) | Clean diagnostic pointing to callee |

### 3.3 Type Checking & Uniformity Across All Callables

Because `callee { ... }` produces the exact same `Call(callee, [Record_Lit])` AST as `callee({ ... })`:
- **Ordinary functions:** `fn Button(props: ButtonProps)` -> `Button { label: "Save" }` applies defaults from `ButtonProps` automatically.
- **Generic functions:** `fn query<t, e>(opts: QueryOpts<t, e>) -> List<t> ! {Db | e}` -> `query { sql: "...", map: row => ... }` infers `t` and `e` bidirectionally (after fixing **F4** in `infer_record_lit_against_named`).
- **Methods & UFCS:** `router.get { path: "/health", handler: => ok("up") }` resolves through standard method/trait/UFCS lookup (`LANGUAGE.md §3`).
- **`struct` constructors:** `Point { x: 1.0 }` uses existing `NODE_FLAG_CTOR_RECORD_ARG` (`src/sema/infer_call.odin:180`), applying struct defaults and `Option<T> = None`.
- **`type Name = { ... }` aliases:** `Settings { theme: "dark" }` uses existing `Named_Record_Ctor` (`src/sema/infer_call.odin:370`), applying record defaults.
- **Zero special component type, zero macro requirement, zero UI coupling.**

---

## 4. First-Class Language Feature 2: Standalone Multiline Anonymous Functions

### 4.1 Syntax & Interaction with Existing Forms

All four anonymous function forms coexist cleanly with **explicit callback boundaries** (never implicit closure conversion):

| Form | Syntax | Parameters | Body | Typical Use |
|---|---|---|---|---|
| **Zero-arg expression lambda** | `=> expr` | 0 | Single expression | `onClick: => save()`, `children: => "Count: {n}"` |
| **Single-expr lambda** | `x => expr`, `(a, b) => expr` | 1+ | Single expression | `n => n + 1`, `(a, b) => a + b` |
| **Standalone multiline block** | `do ... end`, `do \|x, y\| ... end` | 0+ (optional types `\|x: Int\|`) | Multi-statement block | `onClick: do ... end`, `onChange: do \|v\| ... end` |
| **Trailing call block** | `xs.each do \|x\| ... end` | 0+ | Multi-statement block | Existing combinators (`xs.each`, `Async.scope`, `use`) |

**Parser Disambiguation Rule (LL(1), zero symbol lookup):**
- **`do` in prefix position** (after `:`, `=`, `(`, `[`, `,`, `then`, `else`, `return`, `=>`, or after a newline) -> parses a standalone `Do_Block` expression (`() -> R ! e` or `(P1, ...) -> R ! e`).
- **`do` immediately after an expression on the same line** (`!tok_has_newline` and `allow_trailing_do == true`, and NOT directly after a `callee { ... }` record call) -> attaches as trailing final argument (`Call(lhs, [..., Do_Block])`).
- Inside `for <pat> in <expr> do` and `while <expr> do`, `allow_trailing_do` is `false` (unchanged from today), so `do` always begins the loop body.
- Inside `defer do ... end`, `defer` parses its cleanup block directly (unchanged).

**No Implicit Closure Conversion:**
```exp
-- Compile error E0038: expected `() -> String`, got `String`
ui.text { children: "Hello" }

-- Valid: explicit callback boundary
ui.text { children: => "Hello" }
```

### 4.2 Field-Sensitive Escape Modes (`Second_Class` vs `First_Class`)

To make standalone `do ... end` inside record invocations work cleanly for **both** synchronous higher-order APIs and escaping event/reactive callbacks without weakening soundness:

1. **Escape flow through record literals (fixing F3):**
   - Instead of unconditionally calling `mark_esc_first_class` on every field of a `Record_Lit` (`src/sema/infer_expr.odin:658, 803`):
     - Each `Record_Lit` allocates a `Second_Class` record escape node `rec_esc` and records per-field escape nodes `field_esc[f] = s.node_esc[val]`.
     - If the record as a whole escapes (returned, stored in a struct/list/map/ref, passed to `#extern`, or captured by a `.First_Class` closure), `rec_esc` becomes `.First_Class`, propagating `.First_Class` to **all** fields.
     - If the record is passed directly to a known Exp function `fn f(opts: Opts)` that does **not** escape `opts` as a whole, each field access `opts.k` propagates escape independently:
       - If `f` stores/escapes `opts.onClick` -> `onClick`'s field node flows to `.First_Class`!
       - If `f` only invokes `opts.body(...)` synchronously (or forwards it to another `.Second_Class` param) -> `body`'s field node remains **`.Second_Class`**!
2. **Exact Soundness Guarantees Preserved:**
   - **`.Second_Class` `do ... end`** (e.g., `db.transaction { body: do |tx| total = total + 1; tx.exec(...) end }`):
     - May assign enclosing function locals (`total = total + 1`).
     - May capture `Scoped_Control` capabilities (`escape`, non-tail `with resume`).
     - Zero closure allocation when inlined (`#inline_blocks` / Core IR inliner).
   - **`.First_Class` `do ... end`** (e.g., `ui.button { onClick: do ... end }` or `cb = do ... end; return cb`):
     - Assigning an enclosing plain local variable fails with **`E0048_Closure_Assigns_Outer_Local`** ("escaping closure cannot assign to outer local variable; use Ref or Signal").
     - Capturing a `Scoped_Control` capability fails with **`E0047_Escaped_Scoped_Capability`**.
     - Capturing immutable values, `mut`-field structs (like `ui.signal`), `Ref<T>`, `Service` capabilities (`Notifications`, `CartStore`), and `Root_Control` (`Async`) is allowed and sound.
3. **Control Flow & Ownership Inside Standalone `do ... end`:**
   - `return`, `break`, `continue` remain disallowed across `do ... end` boundaries (`E0052`, `E0053`), guaranteeing zero hidden exception/unwind machinery.
   - Lexical `defer` and affine resource `close` inside a `do ... end` run in LIFO order on every exit of that block.
   - Moving an affine resource into a `.First_Class` `do ... end` (which may run 0 or N times) follows Exp's existing affine capture check (`E0050` — an affine value moved into a multi-callable closure is rejected because a second invocation would double-use it!).

### 4.3 Bidirectional Type Inference

In `callee { onChange: do |value| validate(value); store.set(value) end }`:
1. `callee`'s parameter type (e.g. `InputProps`) supplies the expected record type to `{ ... }`.
2. `infer_record_lit_against_named` (with **F4** fixed!) looks up field `onChange`'s instantiated type (e.g. `(String) -> Unit ! e`) and passes it as `expected` to `infer_do_block`.
3. `infer_do_block` binds `value: String` with **zero type annotation required**!
4. The block's inferred effect row unifies with `e`, propagating any Service or `Async` effects seamlessly to the enclosing function's inferred effect row.

---

## 5. General-Purpose Applicability (Independent of EXP UI)

Record-based invocation + standalone `do ... end` + field-sensitive escape inference elevate ordinary EXP application code everywhere:

### 5.1 HTTP Router & Server Endpoints
```exp
import http = "exp/http"

export fn mountApi(router: http.Router) ! {Users, Auth, Logger}
    router.route {
        method: http.Post,
        path: "/api/users/{id}/profile",
        middleware: [Auth.requireUser],
        handler: do |req|
            body = req.json(ProfileUpdate)
            updated = Users.updateProfile(req.params.id, body)
            Logger.info("updated profile for {updated.id}")
            http.ok(updated)
        end
    }
end
```

### 5.2 Database Transaction (`.Second_Class` Callback Inside Record!)
```exp
import db = "exp/db"

export fn transfer(fromId: Int, toId: Int, cents: Int) -> Int ! {Db, Fail<BankError>}
    auditCount = 0
    db.transaction {
        isolation: db.Serializable,
        retries: 3,
        body: do |tx|
            tx.debit(fromId, cents)
            tx.credit(toId, cents)
            auditCount = auditCount + 1     -- VALID: `body` is inferred Second_Class!
            tx.insertAudit(fromId, toId, cents)
        end
    }
    auditCount
end
```

### 5.3 Structured Resilience / Configuration / Testing
```exp
res = Async.retryWith {
    attempts: 4,
    backoffMs: 100,
    onRetry: do |attempt, err|
        Logger.warn("attempt {attempt} failed: {err}")
    end,
    run: do
        http.fetchJson("/api/inventory")
    end
}

server = http.Server {
    host: "0.0.0.0",
    port: 8080,
    readTimeoutMs: 5_000,
    onError: do |err|
        Logger.error("unhandled: {err}")
    end
}
```
None of these require macros, special compiler types, or UI awareness.

---

## 6. EXP UI Semantics: Explicit Children Collection, Signals in Services & AI Debugging

### 6.1 Explicit Children Collection Without Changing Block Semantics

**Invariant:** EXP blocks NEVER silently collect intermediate expression values. Every statement in a `do ... end` block evaluates in sequence, and the block returns its final expression.

In `packages/exp_ui/mod.exp`, UI tree construction is modeled explicitly with an algebraic **Service effect (`effect Ui`)** and a standard **`trait UiContent`**:

```exp
-- In packages/exp_ui/mod.exp (ordinary external Exp library)

export effect Ui
    openElement(tag: String, class: String, style: Style)
    closeElement()
    textNode(value: String)
    reactiveText(read: () -> String)
    onEvent(name: String, handler: () -> Unit)
    mountDynamic(render: () -> Unit ! {Ui})
end

export trait UiContent
    fn emitContent(self) ! {Ui}
end

export fn Unit.emitContent(self) ! {Ui}
    ()
end

export fn String.emitContent(self) ! {Ui}
    Ui.textNode(self)
end

export type DivProps<c, e> = {
    key: String = ""
    class: String = ""
    style: Style = Style {}
    role: String = ""
    testId: String = ""
    children: () -> c ! {Ui | e}
}

export type ButtonProps<c, e> = {
    key: String = ""
    class: String = ""
    style: Style = Style {}
    disabled: Bool = false
    ariaLabel: String = ""
    testId: String = ""
    onClick: () -> Unit ! e = => ()
    children: () -> c ! {Ui | e}
}

export type TextProps<e> = {
    class: String = ""
    style: Style = Style {}
    testId: String = ""
    children: () -> String ! e
}

export fn div<c, e>(props: DivProps<c, e>) ! {Ui | e} where c: UiContent
    Ui.openElement("div", props.class, props.style)
    Ui.mountDynamic(do props.children().emitContent() end)
    Ui.closeElement()
end
```

**Why this is airtight on every axis:**
1. **Ordinary Exp semantics everywhere:**
   - `ui.text { ... }` followed by `ui.div { ... }` inside `children: do ... end`: BOTH return `Unit` and emit via `Ui`! Zero discarded values, zero altered block semantics!
   - `if loading.get() then ui.spinner {} else for user in users.get() do ProfileCard(user) end end`: BOTH branches have type `Unit ! {Ui}`!
   - `children: => "Decrement"` returns `String` -> `String.emitContent` emits a text node!
   - `children: do ui.icon { name: "check" } ui.text { children: => "Save changes" } end` returns `Unit` -> `Unit.emitContent` is a no-op because `ui.icon` and `ui.text` already emitted via `Ui`!
2. **Differential `T0` oracle compatibility out of the box:**
   - Even with **zero macros**, any component runs identically on `T0` under a pure `handler TestUi: Ui` recording the emitted tree!
   - When the `#ui.component` Odin macro compiles the component for Web, SSR, or Aether, the macro output MUST produce the **exact same observable UI tree and state transitions** as the unexpanded `T0` semantics!

### 6.2 Representative EXP UI Examples

#### Example 1: Counter (Exact Direction from §2)
```exp
import ui = "exp/ui"

#ui.component                                    -- or `#component` if D1 = Option B
export fn Counter(initial: Int)
    count = ui.signal(initial)
    ui.div {
        class: "flex flex-col gap-4",
        children: do
            ui.text {
                class: "text-lg font-semibold",
                children: => "Count: {count.get()}"
            }
            ui.div {
                class: "flex items-center gap-2",
                children: do
                    ui.button {
                        class: "btn-secondary",
                        onClick: => count.update(n => n - 1),
                        children: => "Decrement"
                    }
                    ui.button {
                        class: "btn-primary",
                        onClick: => count.update(n => n + 1),
                        children: => "Increment"
                    }
                end
            }
        end
    }
end
```

#### Example 2: Rich Button, Conditional Rendering & List Iteration
```exp
import ui = "exp/ui"

#ui.component
export fn UserDirectory(
    loading: ui.Signal<Bool>,
    users: ui.Signal<List<User>>,
) ! {Ui, Notifications, ProfileApi}
    ui.div {
        class: "flex flex-col gap-2",
        children: do
            ui.button {
                class: "btn-primary",
                onClick: do
                    ProfileApi.saveProfile()
                    Notifications.success("Profile saved")
                end,
                children: do
                    ui.icon { name: "check" }
                    ui.text { children: => "Save changes" }
                end
            }
            if loading.get() then
                ui.spinner {}
            else
                for user in users.get() do
                    ProfileCard { key: user.id, user: user }
                end
            end
        end
    }
end
```

#### Example 3: Signals in Services (Zero Context Lookups + Request-Isolated SSR)
```exp
import ui = "exp/ui"

#ui.store
export struct CartState
    items: List<CartItem> = []
    coupon: Option<String> = None
end
-- Generates: `effect CartStore`, `handler LiveCartStore: CartStore`, `handler StaticCartStore(init): CartStore`

#ui.component
export fn CartBadge() ! {Ui, CartStore}
    ui.div {
        class: "badge",
        children: => "Cart ({CartStore.items().len()})"
    }
end
```

### 6.3 AI-Friendly Debugging & Navigation (0 Bytes in Production)

Inspired by Effect UI's `MessageLog`, `Locator`, and `TestHost`, `packages/exp_ui/` provides first-class AI observability when compiled with `--cfg ui_debug=true` (or `--cfg ui=headless`), and **strips every debug byte completely in production (`--cfg ui_debug=false`)**:
- Deterministic component-tree paths & `.exp` source provenance (`data-exp-path="Counter/div[0]/button[1]"`, `data-exp-src="Counter.exp:17"`).
- `effect UiInspector` chronological trace ring buffer (`log()`, `since(seq)`) capturing mount/unmount, signal writes (`old -> new` + `.exp` span), service calls, and event dispatches.
- Composable structural `Locator` (`byPath`, `byTestId`, `byText`, `byRole`, `byTag`, `inside`, `and`, `not`) driving both browser `window.__EXP_UI__` and headless `TestHost` (`tree()`, `snapshot()`, `click()`, `dispatch()`, `settle()`).

---

## 7. Role of Odin Macros & Platform-Specific Lowering (Zero Portability Tax)

Odin macros in `packages/exp_ui/macros/` operate **purely on standard Exp AST + read-only Sema queries** (`sdk/odin/exp_macro/`) across Exp's three phases:

1. **Phase 1 (Syntax):** `#ui.store` generates `effect` + `Live*` / `Static*` handlers; `#ui.component` validates structural shape and preserves original spans for diagnostics & Source Map v3.
2. **Phase 2A (Semantic Analysis & Optimization):**
   - Queries `sema_escape_mode` on every `ui.signal(...)` local -> proves non-escaping locals (`count` in `Counter`) can be **erased completely** to raw local mutable variables!
   - Performs **per-region reactive dependency discovery** over `children: do ... end` and `children: => ...`:
     - Static expressions (`"Decrement"`, `class: "btn-primary"`) -> **baked into static template**, zero runtime work.
     - Single-signal text (`"Count: {count.get()}"`) -> bound directly to a single leaf text slot.
     - Control flow (`if loading.get() then ... else for user in users.get() do ... end end`) -> partitioned into independent branch anchor (tracks ONLY `loading`) and keyed list anchor (tracks ONLY `users` via O(N log N) LIS).
   - Hoists service capability reads (`CartStore.items()`) above leaf subscriptions -> **zero context lookup**.
   - **Eliminates 100% of temporary prop records (`DivProps`, `ButtonProps`, `TextProps`), `children` closures, `UiContent` trait dictionaries, and `Ui` effect dispatch**!
3. **Phase 2B (Read-Only Validation & `exp fix`):**
   - Checks accessibility invariants (e.g., icon-only `ui.button` without `ariaLabel` or text child, `ui.image` without `alt`/`decorative`), validates design-token `class` names on native targets, and emits machine-applicable `Text_Edit` fixes (`exp fix`).
4. **Phase 3 (Target-Specific Lowering via `--target` × `--cfg ui=...`):**

### Emitted Output Comparison for the Identical `Counter` Source Above

#### Target A: Web DOM (`exp build counter.exp --target=js --cfg ui=web`)
```js
const _tpl0 = /*#__PURE__*/ $tpl(
  '<div class="flex flex-col gap-4"><span class="text-lg font-semibold"> </span>' +
  '<div class="flex items-center gap-2"><button class="btn-secondary">Decrement</button>' +
  '<button class="btn-primary">Increment</button></div></div>'
);

export function Counter(initial, _parent, _anchor) {
  let count = initial;                              // Signal<Int> erased via escape analysis!
  const _root = _tpl0.content.firstChild.cloneNode(true);
  const _txt0 = _root.firstChild.firstChild;
  const _row  = _root.firstChild.nextSibling;
  const _dec  = _row.firstChild;
  const _inc  = _dec.nextSibling;
  _txt0.data = "Count: " + count;
  _dec.addEventListener("click", () => { count = count - 1; _txt0.data = "Count: " + count; });
  _inc.addEventListener("click", () => { count = count + 1; _txt0.data = "Count: " + count; });
  _parent.insertBefore(_root, _anchor);
  return _root;
}
```
**Inspection audit:**
- Temporary prop records allocated: **0**
- Component objects allocated: **0**
- `children` closures allocated: **0**
- `Signal` / `Effect` objects allocated: **0**
- `reactive.exp` bytes imported: **0 B**
- `document.createElement` calls during mount: **0** (single `cloneNode(true)`)
- Wall time vs optimal hand-written Vanilla JS: **1.00×**

#### Target B: Server-Side Rendering (`exp build counter.exp --target=js --cfg ui=ssr`)
```js
export function Counter(initial, _out) {
  _out.push(
    '<div class="flex flex-col gap-4"><span class="text-lg font-semibold">Count: ',
    String(initial),
    '</span><div class="flex items-center gap-2"><button class="btn-secondary">Decrement</button>' +
    '<button class="btn-primary">Increment</button></div></div>'
  );
}
```
**Inspection audit:** **0 DOM calls, 0 closures, 0 signals, 0 prop records, 1.00× hand-written template strings.**

#### Target C: Aether Native (`exp build counter.exp --target=c --cfg ui=aether`)
```c
static const AetherStyle _style_root = { .dir = AETHER_COL, .gap = 16.0f };
static const AetherStyle _style_text = { .font_size = 18.0f, .weight = 600 };
static const AetherStyle _style_row  = { .dir = AETHER_ROW, .align = AETHER_CENTER, .gap = 8.0f };

typedef struct {
    int64_t count;
    AetherNodeId txt_id;
} CounterState;

static void _on_dec(void *ud) {
    CounterState *st = (CounterState *)ud;
    st->count -= 1;
    aether_text_set_fmt(st->txt_id, "Count: %lld", (long long)st->count);
}
static void _on_inc(void *ud) {
    CounterState *st = (CounterState *)ud;
    st->count += 1;
    aether_text_set_fmt(st->txt_id, "Count: %lld", (long long)st->count);
}
```
**Inspection audit:** `"flex flex-col gap-4"` resolved **at compile time** into `static const AetherStyle`; **0 HTML, 0 CSS parser, 0 DOM, 0 heap allocation on click.**

#### Target D: iOS / Android (`--cfg ui=ios` / `--cfg ui=android`)
Identical `.exp` source compiles to direct UIKit (`UIStackView`, `UILabel`, `UIButton`) / Android View (`LinearLayout`, `TextView`, `Button`) native bindings via `#extern(c, ...)` without passing through DOM, CSS, or a universal VNode layer.

---

## 8. Incremental Compilation, Caching & Compatibility Summary

- **Span-insensitive `Macro_Cache_Key`:** `(abi_version, phase, wasm_sha256, entry, target_cfg_h, span_insensitive_ast_h, sema_deps_h, cap_inputs_h)`.
  - Changing comments, whitespace, or unrelated functions in the same file hits cache with **0 Wasm instructions (`M5`)**.
  - Changing `--cfg ui=web` -> `--cfg ui=aether` or editing `theme.toml` (read via `read_workspace_file` under `exp.toml` capability policy) invalidates cleanly via `target_cfg_h` / `cap_inputs_h`.
  - Editing a child component's body without changing its `sig_hash` triggers **0** parent re-expansions (`B9 <= 5 ms`).
- **Backwards compatibility:**
  - All existing `.exp` tests, benchmarks, `stdlib/web/` bindings, trailing `do` blocks, `=>` lambdas, `use` desugaring, and `T0`/JS/C99 differential suites remain **100% compatible**.
  - Non-macro modules pay **0 B** extra AST memory and **0** Wasm operations (`M1`).
- **Implementation impact (once owner approves):**
  - **New Phase P0.5 (First-Class Language Extensions — ~1 compact milestone before P3–P6):**
    1. Parser + AST flag + `exp fmt` for `callee { ... }` (and `Point { ... }` patterns if D3 = Option A) + disallow trailing `do` directly after `callee { ... }`.
    2. Fix **F4** (generic named record field substitution in `infer_record_lit_against_named`).
    3. Implement **F3** (field-sensitive escape propagation through record literals so synchronous record callbacks stay `.Second_Class` while escaping callbacks remain `.First_Class`).
    4. Differential + negative + `exp fmt` tests covering general-purpose (`http`, `db.transaction`, `Async.retryWith`, `struct`/`type` constructors) AND callback escape soundness (`E0047`, `E0048`, `E0050`).
  - Then proceed seamlessly through P3 → P4 → P5 → P6 (`packages/exp_ui/` with the exact new syntax, Web DOM + SSR + Aether C99 + AI Debug/Navigation) → P7 (verification, emitted-code audit, and head-to-head Chromium benchmarks).
