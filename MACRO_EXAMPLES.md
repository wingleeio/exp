# Exp Macro & EXP UI Examples (Revised)

**Status:** Revised Draft for Project Owner Review  
**Companion Documents:** `DESIGN_REVISION_PROPOSAL.md`, `MACROS.md`, `MACRO_ARCHITECTURE.md`, `MACRO_PERFORMANCE.md`, `SCOPE_PROPOSAL.md`, `MACRO_IMPLEMENTATION_PLAN.md`

These examples demonstrate:
1. First-class EXP syntax (`callee { ... }` record invocation + standalone multiline `do ... end` blocks) in general-purpose, non-UI code (§0).
2. General-purpose Odin macros across all three compilation phases (§1–§4).
3. EXP UI built on ordinary EXP syntax (`ui.div { ... }`, explicit `children:` callbacks, `onClick: do ... end`, `effect Ui` + `trait UiContent`), compiled to optimal platform-specific Web DOM, SSR, and Aether C99 code with zero portability tax (§5).

---

## 0. General-Purpose First-Class Syntax (Zero Macros Required)

Record-based function invocation (`callee { ... }`) and standalone multiline `do ... end` blocks work for all ordinary functions, methods, constructors, and generic APIs without any macro or UI awareness:

```exp
import http = "exp/http"
import db = "exp/db"

export fn mountProfileRoute(router: http.Router) ! {Users, Auth, Logger}
    router.route {
        method: http.Post,
        path: "/api/users/{id}/profile",
        middleware: [Auth.requireUser],
        handler: do |req|
            payload = req.json(ProfileUpdate)
            updated = Users.updateProfile(req.params.id, payload)
            Logger.info("saved profile {updated.id}")
            http.ok(updated)
        end
    }
end

export fn transferFunds(fromId: Int, toId: Int, cents: Int) -> Int ! {Db, Fail<BankError>}
    auditWrites = 0
    db.transaction {
        isolation: db.Serializable,
        retries: 3,
        body: do |tx|
            tx.debit(fromId, cents)
            tx.credit(toId, cents)
            auditWrites = auditWrites + 1    -- Second-class record callback: outer assign allowed!
            tx.insertAudit(fromId, toId, cents)
        end
    }
    auditWrites
end
```

---

## 1. Derive Macro (Phase 1: Syntax Expansion)

`#derive(json.Encode, json.Decode)` generates zero-allocation JSON serializers and parsers directly from a `struct` or `enum` definition, honoring inert field attributes (`#json.rename`, `#json.skip`).

### User Exp Source

```exp
import json = "exp/json"

#derive(json.Encode(renameAll: "camelCase"), json.Decode)
export struct UserProfile
    id: Int
    displayName: String
    #json.rename("avatar_url")
    avatarUrl: Option<String>
    #json.skip
    internalSession: String = ""
end
```

### Odin Macro Authoring (`packages/exp_json/macros/derive.odin`)

```odin
package exp_json_macros

import "core:strings"
import sdk "exp:macro_sdk"

@(init)
register :: proc() {
    sdk.register_macro("derive_encode", expand_derive_encode)
}

expand_derive_encode :: proc(ctx: ^sdk.Context, target: sdk.Ast_Node) -> sdk.Expand_Result {
    st, ok := sdk.ast_struct_decl(ctx, target)
    if !ok {
        sdk.emit_error(ctx, "json/derive-target", sdk.ast_span(ctx, target),
            "#derive(json.Encode) only supports struct and enum declarations")
        return {}
    }

    rename_camel := sdk.attr_arg_string(ctx, "renameAll") == "camelCase"
    buf := sdk.ident_hygienic(ctx, "out")
    stmts := make([dynamic]sdk.Ast_Node, ctx.arena)

    append(&stmts, sdk.quote_stmt(ctx, "$buf = $new_buf()",
        sdk.splice("buf", buf),
        sdk.splice("new_buf", sdk.ref_self_module(ctx, "newStringBuilder")),
    ))
    append(&stmts, sdk.quote_stmt(ctx, "$buf.push(\"{\")", sdk.splice("buf", buf)))

    first := true
    for field in st.fields {
        if sdk.has_attr(ctx, field.node, "skip") {
            continue
        }
        wire_name := field.name
        if renamed, has := sdk.attr_first_string(ctx, field.node, "rename"); has {
            wire_name = renamed
        } else if rename_camel {
            wire_name = to_camel_case(ctx.arena, wire_name)
        }
        prefix := "\"" if first else ",\""
        first = false
        append(&stmts, sdk.quote_stmt(ctx,
            "$buf.push($key)\n$enc($buf, self.$field)",
            sdk.splice("buf", buf),
            sdk.splice("key", sdk.lit_string(ctx, strings.concatenate({prefix, wire_name, "\":"}, ctx.arena))),
            sdk.splice("enc", sdk.ref_self_module(ctx, "writeValue")),
            sdk.splice("field", sdk.ident_call_site(ctx, field.name, field.span)),
        ))
    }

    append(&stmts, sdk.quote_stmt(ctx, "$buf.push(\"}\")\n$buf.finish()", sdk.splice("buf", buf)))

    method := sdk.build_fn(ctx, sdk.Fn_Spec{
        exported  = st.exported,
        recv_type = sdk.ident_call_site(ctx, st.name, st.span),
        name      = sdk.ident_call_site(ctx, "toJson", ctx.call_span),
        params    = {sdk.param_self(ctx)},
        ret_type  = sdk.ty_named(ctx, "String"),
        body      = sdk.block(ctx, stmts[:]),
    })
    return sdk.emit_siblings(method)
}
```

### Expanded Exp (`exp expand`) and Emitted JS

```exp
-- Generated sibling (checked by full Sema; zero runtime reflection!)
export fn UserProfile.toJson(self) -> String
    out#1 = json#self.newStringBuilder()
    out#1.push("{")
    out#1.push("\"id\":")
    json#self.writeValue(out#1, self.id)
    out#1.push(",\"displayName\":")
    json#self.writeValue(out#1, self.displayName)
    out#1.push(",\"avatar_url\":")
    json#self.writeValue(out#1, self.avatarUrl)
    out#1.push("}")
    out#1.finish()
end
```

On the JS backend, `writeValue` specializes per concrete field type and inlines into straight string concatenation with **0 reflection, 0 schema objects, and 0 `Object.keys()` allocations**.

---

## 2. Signature-Transforming Macro (Phase 2A: Semantic Transform + Rechecking)

`#rpc.endpoint` inspects the **inferred** parameter types, return type, and exact restrictable `Fail<OrderError[InvalidQty | OutOfStock]>` error set of a handler function, verifies every payload implements `json.Codec`, transforms the endpoint into a typed RPC descriptor, and triggers targeted rechecking of any callers if its signature changes.

### User Exp Source

```exp
import rpc = "exp/rpc"
import json = "exp/json"

#derive(json.Encode, json.Decode)
export struct OrderReq
    sku: String
    qty: Int
end

#derive(json.Encode)
export enum OrderError
    InvalidQty(Int)
    OutOfStock(String)
    PaymentDeclined(String)
end

#rpc.endpoint(method: "POST", path: "/api/orders")
export fn placeOrder(req: OrderReq)
    if req.qty <= 0 then
        fail(InvalidQty(req.qty))
    end
    Inventory.reserve(req.sku, req.qty)
end
-- Pre-macro inferred signature:
--   fn placeOrder : (OrderReq) -> Receipt ! {Inventory, Fail<OrderError[InvalidQty | OutOfStock]>}
```

### What `#rpc.endpoint` Does in Phase 2A
1. Queries `sdk.sema_fn_signature(ctx, fn_sym)`:
   - Verifies `OrderReq` implements `json.Decode` and `Receipt` implements `json.Encode` (`sdk.sema_implements`). If not, emits an actionable error pointing at the parameter/return type with a machine fix to add `#derive(json.Encode)`.
   - Reads the exact inferred `Fail<OrderError[InvalidQty | OutOfStock]>` constructor mask — notice `PaymentDeclined` is **not** in the inferred set, so the macro does not generate dead HTTP error-mapping branches for unreachable variants!
2. Emits a companion `placeOrderRoute: rpc.Route<OrderReq, Receipt> ! {Inventory}` binding whose HTTP status mapper handles ONLY `InvalidQty` (`400`) and `OutOfStock` (`409`), subtracting `Fail<OrderError[...]>` cleanly so `sema` proves exhaustiveness!
3. If `placeOrder` itself keeps its original signature (`post_sig_hash == pre_sig_hash`), **zero callers of `placeOrder` are invalidated**. If an attribute macro does rewrite a function's signature (for example, `#rpc.middleware` injecting a `RequestContext` parameter or narrowing an effect row), `sig_hash` changes and `sema` automatically rechecks only reverse-dependent declarations in topological order.

---

## 3. Effect- and Ownership-Aware Macro (Phase 2A: Zero-Coloring Instrumentation)

A classic pitfall in Rust/TypeScript decorators is blindly wrapping every instrumented function in `async`/`Promise` or cloning affine resources. In Exp, a Phase 2A macro inspects the exact **inferred effect row**, **capability class**, and **affine ownership** before emitting code.

### User Exp Source

```exp
import trace = "exp/trace"

#trace.span("billing.charge")
export fn computeTax(subtotalCents: Int, rateBps: Int) -> Int
    (subtotalCents * rateBps) / 10_000
end

#trace.span("billing.chargeAsync")
export fn chargeCard(conn: DbConn, amountCents: Int)
    -- `conn` is affine (`fn DbConn.close(self)`), lent here; body performs `Async` + `Fail<PayError>`
    conn.execute("INSERT INTO charges ...", amountCents)
end
```

### What `#trace.span` Inspects and Generates
- On `computeTax`: `sdk.sema_fn_signature` reports empty effect row `! {}` (pure, non-`Async`, non-`Fail`). The macro emits a **synchronous** `defer trace.endSpan(span)` wrapper — **0 `Promise` allocations, 0 microtask ticks (`B6`), and exact tail/LIFO cleanup**.
- On `chargeCard`:
  - `sdk.sema_fn_signature` sees `Async` and `Fail<PayError>` in the inferred row -> emits an error-preserving `handle` + `defer` wrapper that records `status = "error"` on `Fail`, `"cancelled"` via `Async.onCancel`, and `"ok"` on normal return.
  - `sdk.sema_local_info` sees `conn` is `is_affine == true` and `is_affine_lent == true` -> the macro never attempts to clone or log `conn` by value (which would violate affine ownership `E0050`), only recording scalar parameters (`amountCents`)!
  - If someone applies `#trace.span` to a handler clause using multi-shot `resume` across an `E¹` linear resource, `sema` catches any misuse immediately.

---

## 4. Compile-Time Validation and Machine-Applicable Fixes (Phase 2B)

Phase 2B macros perform pure read-only semantic validation over final inferred types and effect rows, emitting exact diagnostics and `exp fix` edits.

### User Exp Source (Containing Two Violations)

```exp
import ui = "exp/ui"
import arch = "exp/arch"

#arch.layer("ui", forbidEffects: ["Database", "FileSystem"])
#ui.component
export fn AvatarCard(userId: Int)
    user = Database.queryUser(userId)          -- Violation 1: UI layer performs Database directly
    ui.div {
        class: "flex flex-col gap-2",
        children: do
            ui.image { src: user.avatarUrl }   -- Violation 2: Missing `alt` or `decorative: true`
            ui.text { children: => user.name }
        end
    }
end
```

### Compiler Diagnostics (`exp check --json` / LSP)

```text
AvatarCard.exp:7:12: error[E0078 / arch/forbidden-effect]: UI component 'AvatarCard' performs forbidden effect 'Database'
  note: inferred effect row is ! {Database, Fail<DbError>}
  help: depend on a read-only service effect (e.g. 'UserStore') instead of 'Database'

AvatarCard.exp:11:13: error[E0078 / ui/a11y-missing-alt]: 'ui.image' requires non-empty 'alt' text or 'decorative: true'
  fix: insert ', alt: ""' at AvatarCard.exp:11:42 (or 'decorative: true' for purely decorative images)
```

Because Phase 2B runs on final inferred effect rows, `#arch.layer` catches **transitive** `Database` usage even if `AvatarCard` calls a helper three modules deep that silently performs `Database` — something syntactic linters like ESLint cannot prove!

---

## 5. Primary Validation Use Case: EXP UI and Signals in Services

This is the centerpiece showcase for Exp's architecture: **first-class Exp syntax** (`callee { ... }` + standalone `do ... end`) + **algebraic effects** (`effect Ui`, Signals in Services) + **Odin macros** for platform-specific zero-tax compilation.

### 5A. Local Signals: Escape-Analysis Erasure to 1.00× Vanilla JS

#### User Exp Source

```exp
import ui = "exp/ui"

#ui.component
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

#### What the Odin `#ui.component` Macro Proves (Phase 2A)
1. **Static template extraction:** All static tags, classes, and static text (`"Decrement"`, `"Increment"`) collapse into ONE `/*#__PURE__*/` module-level `<template>`. Temporary `DivProps`/`TextProps`/`ButtonProps` records, `children` closures, and `UiContent` dictionaries are **100% eliminated**.
2. **Escape-mode proof (`sdk.sema_escape_mode` + `sdk.sema_local_info`):**
   - `count` is a local `ui.Signal<Int>` created inside `Counter`, never returned or stored externally.
   - `#ui.component` **erases the `ui.Signal<Int>` object completely** into a plain local variable!
3. **Static dependency proof:** The text node reads ONLY `count`. Zero `ReactiveNode`, zero `activeObserver`, zero subscriber arrays, zero `reactive.exp` bytes imported!

#### Resulting Emitted JavaScript (`--target=js --cfg ui=web`)

```js
const _tpl_Counter = /*#__PURE__*/ createTemplate(
  '<div class="flex flex-col gap-4"><span class="text-lg font-semibold"> </span>' +
  '<div class="flex items-center gap-2"><button class="btn-secondary">Decrement</button>' +
  '<button class="btn-primary">Increment</button></div></div>'
);

export function Counter(initial, parent) {
  let count = initial;
  const root = _tpl_Counter.content.firstChild.cloneNode(true);
  const txt = root.firstChild.firstChild;
  const row = root.firstChild.nextSibling;
  const btnDec = row.firstChild;
  const btnInc = btnDec.nextSibling;
  txt.data = "Count: " + count;
  btnDec.onclick = () => { count -= 1; txt.data = "Count: " + count; };
  btnInc.onclick = () => { count += 1; txt.data = "Count: " + count; };
  parent.appendChild(root);
  return { root, dispose() { btnDec.onclick = null; btnInc.onclick = null; root.remove(); } };
}
```

**Emitted-code audit:** `0` prop records, `0` component objects, `0` children closures, `0` Signal/Effect allocations, `0 B` reactive runtime imported — literally **1.00× hand-written Vanilla JS**.

---

### 5B. Signals in Services: Exp's Unique Architectural Superpower

In React, SolidJS, and Svelte, sharing reactive state across components forces a trade-off between leaky module globals and runtime Context walks. In Exp, **services ARE algebraic effects**, resolved at compile time via `handle ... with`:

#### User Exp Source

```exp
import ui = "exp/ui"

#ui.store
export struct CartStore
    items: List<CartItem> = []
    couponCode: Option<String> = None
end

export effect ThemeService
    #ui.reactive
    mode() -> ui.ReadSignal<ThemeMode>
    toggle() -> Unit
end

export handler LiveTheme(initial: ThemeMode): ThemeService
    current = ui.signal(initial)
    fn mode() => current.readOnly()
    fn toggle() => current.update(m => if m == Dark then Light else Dark end)
end

export fn cartTotalCents() -> Int ! {CartStore}
    CartStore.items().get().fold(0, (acc, it) => acc + it.priceCents * it.qty)
end

#ui.component
export fn CartHeader()
    ui.div {
        class: "flex items-center gap-4 {ThemeService.mode().get().cssName()}",
        children: do
            ui.text { class: "text-xl font-bold", children: => "Checkout" }
            ui.text { class: "badge", children: => "{CartStore.items().get().len()} items" }
            ui.text { children: => "Total: \${cartTotalCents().toFloat() / 100.0:.2}" }
            ui.button {
                class: "btn-secondary",
                onClick: => ThemeService.toggle(),
                children: => "Toggle Theme"
            }
            ui.button {
                class: "btn-danger",
                onClick: do
                    CartStore.setItems([])
                    Notifications.info("Cart cleared")
                end,
                children: => "Clear"
            }
        end
    }
end
```

#### Why This Excels on Both Client AND Server (Phase 2A + Phase 3)

1. **Zero runtime context lookup:** `CartHeader` receives `ThemeService`, `CartStore`, and `Notifications` as direct compile-time capability arguments (`handle ... with` wires the graph statically with 0 `WeakMap`/tree walks!).
2. **Hoisted direct service subscriptions (Web DOM):** `#ui.component` hoists `modeSig = ThemeService.mode()` and `itemsSig = CartStore.items()` **once at mount** and subscribes only the affected DOM leaf attributes/text nodes directly.
3. **Zero-subscription SSR specialization (`--cfg ui=ssr` / Phase 3):**
   ```exp
   export fn handleHttpRequest(req: HttpRequest) -> String
       use handle ui.SsrRenderer, StaticTheme(req.theme), StaticCartStore(req.cart)
       ui.render(=> CartHeader())
   end
   ```
   Lowers directly to linear string-buffer concatenation (**0 DOM calls, 0 Signal allocations, 0 subscriptions, request-isolated by construction**).
4. **AI-friendly headless testing (`--cfg ui=headless`):**
   ```exp
   test "CartHeader updates total when item added" do
       use handle ui.TestHost, LiveTheme(Light), LiveCartStore([])
       host = ui.mountHeadless(=> CartHeader())
       assertEq(host.byRole("button").count(), 2)
       CartStore.updateItems(xs => xs ++ [CartItem { sku: "exp-tee", priceCents: 2500, qty: 2 }])
       assert(host.byText("Total: $50.00").exists())
   end
   ```

---

### 5C. Conditionals, Iteration & Keyed 1,000-Row Data Table

Ordinary Exp `if`/`then`/`else`/`end` and `for ... in ... do ... end` inside explicit `children: do ... end` callbacks compile directly to targeted branch anchors, O(1) selection selectors, O(1) delegated listeners, and O(N log N) LIS keyed reconciliation:

```exp
import ui = "exp/ui"

#ui.store
export struct TableStore
    rows: List<BenchRow> = []
    selectedId: Option<Int> = None
end

#ui.component
export fn BenchTable()
    ui.div {
        id: "main",
        children: do
            ui.div {
                class: "controls",
                children: do
                    ui.button { id: "run",      onClick: => TableStore.create(1000),  children: => "Create 1,000 rows" }
                    ui.button { id: "runlots",  onClick: => TableStore.create(10000), children: => "Create 10,000 rows" }
                    ui.button { id: "add",      onClick: => TableStore.append(1000),  children: => "Append 1,000 rows" }
                    ui.button { id: "update",   onClick: => TableStore.update10th(),  children: => "Update every 10th" }
                    ui.button { id: "clear",    onClick: => TableStore.clear(),       children: => "Clear" }
                    ui.button { id: "swaprows", onClick: => TableStore.swapRows(),    children: => "Swap Rows" }
                end
            }
            ui.table {
                children: do
                    ui.tbody {
                        id: "tbody",
                        children: do
                            for row in TableStore.rows().get() do
                                isSelected = TableStore.selectedId().get() == Some(row.id)
                                ui.tr {
                                    key: "{row.id}",
                                    class: if isSelected then "danger" else "" end,
                                    children: do
                                        ui.td { class: "col-md-1", children: => "{row.id}" }
                                        ui.td {
                                            class: "col-md-4",
                                            children: do
                                                ui.a {
                                                    class: "lbl",
                                                    onClick: => TableStore.setSelectedId(Some(row.id)),
                                                    children: => row.label.get()
                                                }
                                            end
                                        }
                                        ui.td {
                                            class: "col-md-1",
                                            children: do
                                                ui.a {
                                                    class: "remove",
                                                    onClick: => TableStore.remove(row.id),
                                                    children: do
                                                        ui.span { class: "glyphicon", children: => "x" }
                                                    end
                                                }
                                            end
                                        }
                                        ui.td { class: "col-md-6", children: => "" }
                                    end
                                }
                            end
                        end
                    }
                end
            }
        end
    }
end
```

**What `#ui.component` compiles automatically:**
1. Hoists the `<tr>...</tr>` DOM skeleton into one `<template>` cloned with `cloneNode(true)` (**0 prop records, 0 `children` closures**).
2. Recognizes `TableStore.selectedId().get() == Some(row.id)` as an **O(1) selector** updating only `prevRow` and `nextRow`.
3. Hoists ONE delegated `click` listener on `<tbody>` instead of 2,000 per-row listeners.
4. Lowers `for row in TableStore.rows().get() do` with `key:` directly to O(N log N) LIS keyed reconciliation.

---

### 5D. Multi-Target Specialization from Identical Source (`web` vs `aether` vs `ios` / `android`)

Compiling the **exact same `Counter` component** from §5A with `--target=c --cfg ui=aether`:

```exp
-- Expanded Exp generated by `exp/ui` when ctx.target.cfg["ui"] == "aether"
-- Compile-time style resolution maps "flex flex-col gap-4" -> AetherLayoutStyle { dir: Col, gap: 16.0 }!
export fn Counter(initial: Int, scene#1: aether.Scene, parent#1: aether.NodeId) -> aether.NodeId
    col#1 = aether.allocContainer(scene#1, parent#1, _style_col_gap16#1)
    lbl#1 = aether.allocText(scene#1, col#1, _style_lg_semibold#1, "Count: {initial}")
    row#1 = aether.allocContainer(scene#1, col#1, _style_row_center_gap8#1)
    btnDec#1 = aether.allocButton(scene#1, row#1, _style_btn_secondary#1, "Decrement")
    btnInc#1 = aether.allocButton(scene#1, row#1, _style_btn_primary#1, "Increment")

    state#1 = _CounterState#1 { count: initial }
    aether.onPress(scene#1, btnDec#1, do
        state#1.count = state#1.count - 1
        aether.setTextFmtInt(scene#1, lbl#1, "Count: ", state#1.count)
    end)
    aether.onPress(scene#1, btnInc#1, do
        state#1.count = state#1.count + 1
        aether.setTextFmtInt(scene#1, lbl#1, "Count: ", state#1.count)
    end)
    col#1
end
```

- **Zero HTML, zero CSS runtime parser, zero DOM, zero VDOM, zero prop records, zero JS.**
- Static `class` strings are resolved at **compile time** into constant C99 layout/theme structs.
- Identical architecture targets iOS (`--cfg ui=ios`) and Android (`--cfg ui=android`) without modifying the EXP compiler frontend.
