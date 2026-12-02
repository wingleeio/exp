export interface PlaygroundPreset {
  id: string;
  label: string;
  category: string;
  tagline: string;
  tierLabel: string;
  code: string;
}

export const HERO_TABS: PlaygroundPreset[] = [
  {
    id: "pure-adts",
    label: "Pure ADTs",
    category: "Tier 0 · 0 B runtime",
    tagline: "Variants, guards, and native loops compile to plain ES2022+ JS with zero runtime imports.",
    tierLabel: "Tier 0",
    code: `export type Shape
    Circle(radius: Float)
    Rect(w: Float, h: Float)
end

--- Compute the area of a geometric shape.
export fn area(shape)
    match shape with
        Circle(r) then Float.pi * r * r
        Rect(w, h) if w == h then w * w
        Rect(w, h) then w * h
    end
end

export fn totalArea(shapes)
    sum = 0.0
    for s in shapes do
        sum = sum + area(s)
    end
    sum
end

fn main()
    shapes = [Circle(3.0), Rect(4.0, 4.0), Rect(2.0, 5.0)]
    print("total area = {totalArea(shapes):.2}")
end`,
  },
  {
    id: "typed-errors",
    label: "Typed Errors",
    category: "Tier 3 · Constructor subtraction",
    tagline: "Fail<E[...]> tracks exact raised constructors and subtracts handled cases automatically.",
    tierLabel: "Tier 3",
    code: `type UserError
    InvalidId(Int)
    NotFound(Int)
    Banned(String)
end

type DbError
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

fn loadOrGuest(id)
    handle loadProfile(id) with
        fn Fail.raise(InvalidId(_) | NotFound(_)) { id: 0, name: "guest" } end
        fn Fail.raise(Banned(reason)) { id: 0, name: "banned: {reason}" } end
    end
end

handler MockUsers: Users
    fn find(id)
        if id == 1 then { id: 1, name: "Ada" }
        else if id == 4 then fail(Banned("policy"))
        else fail(NotFound(id))
        end
    end
end

fn main()
    use handle MockUsers
    for id in [1, -3, 4, 99] do
        p = handle loadOrGuest(id) with
            fn Fail.raise(_) { id: -1, name: "db offline" } end
        end
        print("id={id} -> {p.name}")
    end
end`,
  },
  {
    id: "compile-time-di",
    label: "Compile-Time DI",
    category: "Tier 1 · Static wiring",
    tagline: "handle ... with solves the dependency graph at compile time — zero runtime Context maps.",
    tierLabel: "Tier 1",
    code: `type User
    id: Int
    name: String
end

type LookupError
    NotFound(Int)
end

effect Cache
    get(key: String) -> Option<User>
    set(key: String, user: User) -> Unit
end

effect Database
    queryUser(id: Int) -> User ! {Fail<LookupError[NotFound]>}
end

effect Logger
    info(msg: String) -> Unit
end

effect Users
    find(id: Int) -> User ! {Fail<LookupError[NotFound]>}
end

handler MemoryCache: Cache
    store = Ref.new([:])
    fn get(key) store.get().get(key) end
    fn set(key, user) store.set(store.get().set(key, user)) end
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
        if id == 1 then { id: 1, name: "Ada" } else fail(NotFound(id)) end
    end
end

handler StdoutLogger: Logger
    fn info(msg) print("[log] {msg}") end
end

fn main()
    db = TestDb
    use handle CachedUsers(db), MemoryCache, StdoutLogger
    first = handle Users.find(1) with fn Fail.raise(NotFound(_)) { id: 0, name: "none" } end end
    second = handle Users.find(1) with fn Fail.raise(NotFound(_)) { id: 0, name: "none" } end end
    print("1st={first.name}, 2nd={second.name} (cache hit)")
end`,
  },
  {
    id: "colorless-async",
    label: "Colorless Async",
    category: "Tier 4 · Structured concurrency",
    tagline: "No async/await keywords. Virtual clock tests run instantaneously with fail-fast cancellation.",
    tierLabel: "Tier 4",
    code: `type FetchErr
    Transient
end

fn fetchDashboard()
    Async.scope do
        attempt = Ref.new(0)
        Async.all({
            user: =>
                Async.sleep(10.ms())
                { id: 1, name: "Ada" }
            ,
            posts: => Async.retry(attempts: 3) do
                attempt.set(attempt.get() + 1)
                if attempt.get() < 2 then fail(Transient) end
                ["Algebraic Effects", "Zero-Cost DI"]
            end,
            alerts: => Async.timeout(50.ms(), =>
                Async.sleep(200.ms())
                ["never arrives"]
            ),
        })
    end
end

fn main()
    res = handle fetchDashboard() with
        fn Fail.raise(Transient) { user: { id: 0, name: "err" }, posts: [], alerts: None } end
    end
    alertLabel = match res.alerts with
        Some(xs) then "{xs.len()}"
        None then "timed out (None)"
    end
    print("user={res.user.name}, posts={res.posts.len()}, alerts={alertLabel}")
end`,
  },
];

export const PLAYGROUND_PRESETS: PlaygroundPreset[] = [
  ...HERO_TABS,
  {
    id: "affine-defer",
    label: "Affine Resources + LIFO defer",
    category: "Tier 3 · Deterministic cleanup",
    tagline: "Types with fn T.close(self) and defer unwind in strict LIFO order on every exit path.",
    tierLabel: "Tier 3",
    code: `type DbError
    EmptyRow
end

type Connection
    Connection(url: String, open: Ref<Bool>)
end

fn Connection.close(c)
    c.open.set(false)
    print("closed {c.url}")
end

fn openConnection(url: String) -> Connection
    print("opened {url}")
    Connection(url, Ref.new(true))
end

fn importBatch(url: String, rows: List<String>) -> Int ! {Fail<DbError>}
    if rows.isEmpty() then return 0 end
    defer print("defer: batch finished")

    conn = openConnection(url)
    count = 0
    for row in rows do
        if row == "" then fail(EmptyRow) end
        print("wrote '{row}' -> {conn.url}")
        count = count + 1
    end
    count
end

fn main()
    n = handle importBatch("pg://local", ["ada", "", "grace"]) with
        fn Fail.raise(EmptyRow)
            print("recovered EmptyRow")
            -1
        end
    end
    print("result = {n}")
end`,
  },
  {
    id: "multi-shot-choose",
    label: "Multi-Shot Control (Choose)",
    category: "Tier 5 · Isolated continuations",
    tagline: "Non-tail handlers use with resume. Continuation lowering applies strictly to reachable code.",
    tierLabel: "Tier 5",
    code: `effect Choose
    pick() -> Bool
end

fn pairs()
    a = if Choose.pick() then 10 else 20 end
    b = if Choose.pick() then 1 else 2 end
    a + b
end

fn allOutcomes() -> List<Int>
    handle pairs() with
        fn value(x) [x] end
        fn Choose.pick() with resume
            resume(true) ++ resume(false)
        end
    end
end

fn main()
    outcomes = allOutcomes()
    print("outcomes = {outcomes}")
end`,
  },
  {
    id: "records-abilities",
    label: "Records, Defaults & Abilities",
    category: "Tier 0 · Structural rows + coherent abilities",
    tagline: "Structural records with defaults, Option auto-None, and zero-boilerplate coherent abilities.",
    tierLabel: "Tier 0",
    code: `type RequestOptions
    timeoutMs: Int = 5000
    retries: Int = 2
    bearerToken: Option<String>
end

type Printable
    fn format(self) -> String
end

type Metric
    Metric(name: String, value: Float)
end

fn Metric.format(m)
    "{m.name}={m.value:.2}"
end

fn renderAll(xs)
    xs.map(x => x.format()).join(", ")
end

fn defaultRequest() -> RequestOptions
    { retries: 3 }
end

fn main()
    opts = defaultRequest()
    metrics = [Metric("p99_ms", 1.62), Metric("bundle_kb", 3.30)]
    print("timeout={opts.timeoutMs} retries={opts.retries} token={opts.bearerToken}")
    print(renderAll(metrics))
end`,
  },
  {
    id: "foreign-autofix",
    label: "Foreign JS/TS Idiom Auto-Fix",
    category: "Toolchain · exp fix",
    tagline: "Click 'Fix' to see exp fix rewrite JS/TS/Effect-TS foreign idioms cleanly into canonical Exp.",
    tierLabel: "exp fix",
    code: `-- Try clicking "Fix" above! exp fix detects common JS/TS mistakes
-- and provides semantics-preserving machine edits.

fn greet(name: String) -> String
    let greeting = "Hello, " ++ name
    return greeting
end

fn main()
    print(greet("Exp"))
end`,
  },
];
