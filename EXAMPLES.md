# Exp Examples

Idiomatic `.exp` examples covering the surface language, exact type and error inference, algebraic effects, Effect-TS-equivalent patterns, and the zero-overhead JavaScript output the first backend targets.

---

## 1. Pure code and zero-overhead JavaScript

Pure `.exp` functions have an empty effect row and compile to plain ES2022+ JavaScript with zero runtime imports.

```exp
export enum Shape
    Circle(radius: Float)
    Rect(w: Float, h: Float)
end

export fn area(shape)
    match shape with
        Circle(r) then Float.pi * r * r
        Rect(w, h) if w == h then w * w
        Rect(w, h) then w * h
    end
end
-- exp sig:  fn area : (Shape) -> Float

export fn totalArea(shapes)
    sum = 0.0
    for s in shapes do
        sum = sum + area(s)
    end
    sum
end
-- exp sig:  fn totalArea : (List<Shape>) -> Float
```

Target JavaScript output (0 bytes of runtime imported, direct JS `for` loop):

```js
export function area(shape) {
  switch (shape.$tag) {
    case 0: return 3.141592653589793 * shape.radius * shape.radius;
    case 1: return shape.w === shape.h ? shape.w * shape.w : shape.w * shape.h;
  }
}

export function totalArea(shapes) {
  let sum = 0.0;
  for (let i = 0; i < shapes.length; i++) {
    sum = sum + area(shapes[i]);
  }
  return sum;
}
```

---

## 2. Exact error inference and constructor subtraction

Errors are typed effects (`Fail<E>`). Signatures track the exact constructors that can be raised, and handling a constructor removes it from the remaining error row.

```exp
enum UserError
    InvalidId(Int)
    NotFound(Int)
    Banned(String)
end

enum DbError
    Timeout
    Disconnected
end

effect Users
    find(id: Int) -> { id: Int, name: String } ! {Fail<UserError[NotFound | Banned]>, Fail<DbError>}
end

fn loadProfile(id)
    if id <= 0 then fail(InvalidId(id)) end
    Users.find(id)
end
-- exp sig:  fn loadProfile : (Int) -> { id: Int, name: String }
--              ! {Users, Fail<UserError[InvalidId | NotFound | Banned]>, Fail<DbError>}

fn loadOrGuest(id)
    handle loadProfile(id) with
        fail(InvalidId(_) | NotFound(_)) => { id: 0, name: "guest" }
        fail(Banned(reason))             => { id: 0, name: "banned: {reason}" }
    end
end
-- exp sig:  fn loadOrGuest : (Int) -> { id: Int, name: String } ! {Users, Fail<DbError>}
```

Every `UserError` constructor is handled, so `Fail<UserError[...]>` disappears completely while `Fail<DbError>` propagates automatically. On the JS backend, synchronous `Fail` lowers to a monomorphic tagged result with zero `new Error()` stack-trace allocations.

---

## 3. Compile-time dependency injection (`handle ... with`)

Handlers declare their own needs implicitly by performing other effects. `handle ... with` wires the entire dependency graph at compile time — the equivalent of Effect-TS `Context` and `Layer` with no runtime service map.

```exp
type User = {
    id: Int
    name: String
    email: String
}

effect Cache
    get(key: String) -> Option<User>
    set(key: String, user: User) -> Unit
end

effect Database
    queryUser(id: Int) -> User ! {Fail<UserError[NotFound]>}
end

effect Logger
    info(msg: String) -> Unit
end

handler MemoryCache: Cache
    store = Ref.new([:])
    fn get(key) => store.get().get(key)
    fn set(key, user) => store.set(store.get().set(key, user))
end

handler CachedUsers(db: Handler<Database>): Users
    fn find(id)
        key = "user:{id}"
        match Cache.get(key) with
            Some(user) then user
            None then
                user = db.queryUser(id)
                Cache.set(key, user)
                Logger.info("cached {user.name}")
                user
        end
    end
end

handler TestDb: Database
    fn queryUser(id)
        if id == 1 then
            { id: 1, name: "Ada", email: "ada@example.com" }
        else
            fail(NotFound(id))
        end
    end
end

handler QuietLogger: Logger
    fn info(_) => ()
end

fn main()
    db = TestDb
    use handle CachedUsers(db), MemoryCache, QuietLogger
    user = handle Users.find(1) with fail(NotFound(_)) => { id: 0, name: "unknown", email: "" }
    print("Hello, {user.name}")
end
```

- `MemoryCache`, `QuietLogger` and `CachedUsers(db)` are **service handlers** (all clauses tail-resumptive). Single-expression handler methods use `fn op(args) => expr` shorthand, while multi-line methods keep `fn find(id) ... end`.
- Single-line `handle Users.find(1) with fail(NotFound(_)) => ...` needs no closing `end`. Inline `=>` clauses also work directly in `use handle` (single-line `use handle Logger.info(msg) => print("[log] {msg}")` or a multi-line `use handle ... end` block).
- The compiler resolves that `CachedUsers` needs `{Cache, Logger}`, wires `MemoryCache` and `QuietLogger` directly, and emits plain argument passing / inlined calls in JavaScript.
- Multiple instances of the same service coexist naturally as values (`primary = Postgres(url1)`, `replica = Postgres(url2)`).

---

## 4. `defer`, early `return` and deterministic resource cleanup

`defer` and affine resources (any type with `fn T.close(self)`) run deterministically in LIFO order on every exit path, while `use` flattens nested handlers and callback scopes without `yield*` generator wrappers.

```exp
struct Connection
    url: String
    open: Ref<Bool>
end

fn Connection.close(c)
    c.open.set(false)
end

fn openConnection(url: String) -> Connection
    Connection(url, Ref.new(true))
end

fn importBatch(url: String, rows: List<String>) -> Int ! {Logger, Fail<DbError>}
    if rows.isEmpty() then return 0 end
    defer Logger.info("import finished")

    conn = openConnection(url)
    count = 0
    for row in rows do
        if row == "" then fail(Disconnected) end
        Logger.info("writing {row} to {conn.url}")
        count = count + 1
    end
    count
end
```

When `importBatch` exits — whether normally, via `return`, via `fail(Disconnected)`, or via sibling cancellation — `conn.close()` runs first, then `Logger.info("import finished")`. In JavaScript this lowers directly to nested `try { ... } finally { ... }`.

---

## 5. Colorless structured concurrency

There are no `async` or `await` keywords. Suspending functions infer `Async`; pure or synchronous callers of polymorphic combinators specialize to synchronous JS with zero `Promise` overhead.

```exp
fn fetchDashboard(userId: Int)
    Async.scope do
        Async.all({
            user: => Users.find(userId),
            posts: => Async.retry(attempts: 3) do Posts.byUser(userId) end,
            notifications: => Async.timeout(500.ms(), => Alerts.unread(userId)),
        })
    end
end
-- exp sig:  fn fetchDashboard : (Int) -> {
--              user: User,
--              posts: List<Post>,
--              notifications: Option<List<Alert>>,
--           } ! {Users, Posts, Alerts, Async, Fail<UserError | PostError | AlertError>}
```

- If `Users.find` fails, `Async.scope` immediately cancels `Posts.byUser` and `Alerts.unread` and re-raises the exact typed error.
- `Async.all` over a record preserves every field's exact type via row mapping.
- In `exp test`, `500.ms()` runs on the deterministic virtual clock without sleeping in real time.

---

## 6. Control handlers (`with resume`) and multi-shot safety

Handlers that capture continuations use `with resume`. Continuation machinery is emitted only for code reachable under such a handler; pure and service-only modules pay zero cost for it.

```exp
effect Choose
    pick() -> Bool
end

fn pairs()
    a = if Choose.pick() then 10 else 20 end
    b = if Choose.pick() then 1 else 2 end
    a + b
end

fn allOutcomes() -> List<Int>
    handle pairs() with
        value(x)                  => [x]
        Choose.pick() with resume =>
            a = resume(true)
            b = resume(false)
            a ++ b
    end
end
-- allOutcomes() == [11, 12, 21, 22]
```

If an affine resource (like `Connection`) were live across `Choose.pick()`, `pairs` would infer `Choose¹`, and applying the multi-shot handler above would be rejected at compile time to prevent double-closing the resource.

---

## 7. Records with defaults, structs, traits and pattern matching

```exp
type RequestOptions = {
    timeoutMs: Int = 5000
    retries: Int = 2
    bearerToken: Option<String>
}

trait Printable
    fn format(self) -> String
end

struct Metric
    name: String
    value: Float
end

fn Metric.format(m)
    "{m.name}={m.value:.2}"
end

fn renderAll(xs)
    xs.map(x => x.format()).join(", ")
end
-- exp sig:  fn renderAll : (List<a>) -> String where a: Printable

fn defaultRequest() -> RequestOptions
    { retries: 3 }   -- timeoutMs defaults to 5000, bearerToken defaults to None
end
```

---

## 8. Typed JavaScript interop (`#extern`)

```exp
enum FetchError
    NetworkFailure(String)
    BadStatus(Int)
end

type JsResponse = {
    status: Int
    ok: Bool
}

#extern(js, global: "fetch", async: true, throws: FetchError)
fn jsFetch(url: String) -> JsResponse ! {Async, Fail<FetchError>}
end

#extern(js, method: "text", async: true, throws: FetchError)
fn jsResponseText(res: JsResponse) -> String ! {Async, Fail<FetchError>}
end

export fn getText(url: String) -> String ! {Async, Fail<FetchError>}
    res = jsFetch(url)
    if not res.ok then fail(BadStatus(res.status)) end
    jsResponseText(res)
end
```

Compiling with the JS backend emits clean ES2022+ `export async function getText(url)` plus a matching strict `.d.ts` file.

---

## 9. Deterministic testing

```exp
test("loadOrGuest recovers from NotFound and Banned") do
    use handle TestDb, MemoryCache, QuietLogger, CachedUsers(TestDb)
    guest = loadOrGuest(999)
    assertEq(guest.name, "guest")
end

test("timeout returns None on virtual clock") do
    result = Async.timeout(100.ms(), =>
        Async.sleep(500.ms())
        42
    )
    assertEq(result, None)
end
```

---

## 10. Zero-overhead Web Platform DOM and structured `AbortSignal` cancellation

```exp
import dom = "web/dom"
import html = "web/html"
import col = "web/collections"
import net = "web/network"

export fn renderList(root: dom.Element, labels: col.MutArray<String>) -> html.HTMLDivElement
    doc = dom.document()
    wrap = html.createDiv(doc, "div")
    wrap.className = "items"
    for i in 0..labels.length do
        row = html.createDiv(doc, "div")
        row.textContent = labels[i]
        _ = wrap.appendChild(row)
    end
    _ = root.appendChild(wrap)
    wrap
end

export fn fetchWithTimeout(url: String, ms: Int) -> Option<String> ! {Async}
    Async.timeout(ms) do
        init = col.newJsObject()
        init["signal"] = Async.signal()
        resp = net.fetchInit(url, init)
        resp.text()
    end
end
```

`renderList` compiles to 1:1 native JS (`document.createElement("div")`, `row.textContent = labels[i]`, native `for (i = 0; i < $t0; i++)`) with 0 bytes of emitted runtime helpers and a strict `.d.mts` signature using native DOM types (`Element`, `Array<string>`, `HTMLDivElement`). In `fetchWithTimeout`, `Async.signal()` binds a lazy `AbortController` to the enclosing timeout scope so browser `fetch` aborts immediately when the deadline expires.
