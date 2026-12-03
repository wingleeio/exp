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
    category: "Tier 0 / 0 B runtime",
    tagline: "Variants, guards, and native loops emit plain ES2022+ JS with 0 runtime bytes.",
    tierLabel: "Tier 0",
    code: `export enum Shape
    Circle(radius: Float)
    Rect(w: Float, h: Float)
end

--- Compute the area of any Shape using exhaustive pattern matching.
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

export fn main()
    shapes = [Circle(3.0), Rect(4.0, 4.0), Rect(2.0, 5.0)]
    print("total area = {totalArea(shapes):.2}")
end`,
  },
  {
    id: "web-ffi-mut",
    label: "Web FFI + mut",
    category: "Web Platform / 0 B runtime",
    tagline: "Nominal host types, direct property/method ops, mut struct fields, and untagged Union2 with 0 B runtime.",
    tierLabel: "0 B Web FFI",
    code: `#extern(js, type: "Object")
export type JsObj

#extern(js, type: "URL", extends: JsObj)
export type JsURL

#extern(js, type: "URLSearchParams", extends: JsObj)
export type JsParams

#extern(js, new: "URL", raw: true)
fn newURL(input: String) -> JsURL
end

#extern(js, get: "hostname", raw: true)
fn JsURL.hostname(self) -> String
end

#extern(js, set: "hostname", raw: true)
fn JsURL.setHostname(self, v: String)
end

#extern(js, get: "searchParams", raw: true)
fn JsURL.searchParams(self) -> JsParams
end

#extern(js, method: "append", raw: true)
fn JsParams.append(self, k: String, v: String)
end

#extern(js, get: "href", raw: true)
fn JsURL.href(self) -> String
end

#extern(js, global: "String", raw: true)
fn toJsStr(x: Union2<String, Float>) -> String
end

export struct MetricBox
    label: String
    mut value: Float
end

export fn formatTag(x: Union2<String, Float>) -> String
    toJsStr(x)
end

export fn main()
    u = newURL("https://example.com/docs")
    u.hostname = "exp.zeron.sh"
    u.searchParams.append("tier", formatTag(0.0))

    m = MetricBox(label: "geomean", value: 1.0)
    m.value = 1.021
    print("{u.href} | {m.label}={m.value}")
end`,
  },
  {
    id: "typed-errors",
    label: "Typed Errors",
    category: "Tier 3 / Constructor subtraction",
    tagline: "Fail<E[...]> tracks raised constructors and subtracts handled cases automatically.",
    tierLabel: "Tier 3",
    code: `export enum UserError
    InvalidId(Int)
    NotFound(Int)
    Banned(String)
end

export enum DbError
    Timeout
    Disconnected
end

export type Profile = {
    id: Int
    name: String
}

effect Users
    find(id: Int) -> Profile ! {Fail<UserError[NotFound | Banned]>, Fail<DbError>}
end

fn loadProfile(id: Int)
    if id <= 0 then fail(InvalidId(id)) end
    Users.find(id)
end

fn loadOrGuest(id: Int)
    handle loadProfile(id) with
        fail(InvalidId(_) | NotFound(_)) => { id: 0, name: "guest" }
        fail(Banned(reason))             => { id: 0, name: "banned: {reason}" }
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

export fn resolveUser(id: Int) -> Profile
    use handle MockUsers
    handle loadOrGuest(id) with fail(_) => { id: -1, name: "db offline" }
end

export fn main()
    for id in [1, -3, 4, 99] do
        p = resolveUser(id)
        print("id={id} -> {p.name}")
    end
end`,
  },
  {
    id: "compile-time-di",
    label: "Compile-Time DI",
    category: "Tier 1 / Static wiring",
    tagline: "handle ... with solves the dependency graph at compile time with zero Context map.",
    tierLabel: "Tier 1",
    code: `export type User = {
    id: Int
    name: String
}

export enum LookupError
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
        if id == 1 then { id: 1, name: "Ada" } else fail(NotFound(id)) end
    end
end

handler StdoutLogger: Logger
    fn info(msg) => print("[log] {msg}")
end

export fn fetchTwice(id: Int) -> { first: User, second: User }
    db = TestDb
    use handle CachedUsers(db), MemoryCache, StdoutLogger
    first = handle Users.find(id) with fail(NotFound(_)) => { id: 0, name: "none" }
    second = handle Users.find(id) with fail(NotFound(_)) => { id: 0, name: "none" }
    { first: first, second: second }
end

export fn main()
    res = fetchTwice(1)
    print("1st={res.first.name}, 2nd={res.second.name} (cache hit)")
end`,
  },
];

export const PLAYGROUND_PRESETS: PlaygroundPreset[] = [
  ...HERO_TABS,
  {
    id: "reactive-signals",
    label: "Fine-Grained Reactive Diamond",
    category: "Web Framework / mut structs",
    tagline: "Glitch-free push-pull diamond evaluation using mut struct fields with zero wrapper allocs.",
    tierLabel: "Reactive",
    code: `export struct Signal
    mut value: Int
    mut version: Int
end

export struct Memo
    mut cached: Int
    mut seenVer: Int
    mut evals: Int
end

export fn newSignal(v: Int) -> Signal
    Signal(value: v, version: 0)
end

export fn setSignal(s: Signal, next: Int)
    if s.value != next then
        s.value = next
        s.version = s.version + 1
    end
end

fn readLeft(src: Signal, m: Memo) -> Int
    if m.seenVer != src.version then
        m.cached = src.value * 2
        m.seenVer = src.version
        m.evals = m.evals + 1
    end
    m.cached
end

fn readRight(src: Signal, m: Memo) -> Int
    if m.seenVer != src.version then
        m.cached = src.value + 10
        m.seenVer = src.version
        m.evals = m.evals + 1
    end
    m.cached
end

export fn runDiamond(steps: Int) -> { sum: Int, leftEvals: Int, rightEvals: Int }
    src = newSignal(0)
    left = Memo(cached: 0, seenVer: -1, evals: 0)
    right = Memo(cached: 0, seenVer: -1, evals: 0)
    total = 0
    for i in 1..=steps do
        setSignal(src, i)
        -- Both branches observe src.version atomically with zero glitch
        total = readLeft(src, left) + readRight(src, right)
    end
    { sum: total, leftEvals: left.evals, rightEvals: right.evals }
end

export fn main()
    res = runDiamond(1000)
    print("diamond(1000): sum={res.sum} leftEvals={res.leftEvals} rightEvals={res.rightEvals}")
end`,
  },
  {
    id: "async-abort-signal",
    label: "Async.signal() & Cancellation",
    category: "Tier 4 / AbortSignal bridge",
    tagline: "Structured Async.scope cancellation propagates straight to native browser AbortSignal.",
    tierLabel: "Tier 4",
    code: `#extern(js, get: "aborted", raw: true)
fn AbortSignal.isAborted(self) -> Bool
end

export fn runTimeoutProbe() -> { timedOut: Bool, aborted: Bool, cancelHooks: Int } ! {Async}
    hooks = Ref.new(0)
    saved: Ref<Option<AbortSignal>> = Ref.new(None)

    res = Async.timeout(20.ms()) do
        sig = Async.signal()
        saved.set(Some(sig))
        _ = Async.onCancel do
            hooks.set(hooks.get() + 1)
        end
        Async.sleep(5000.ms())
        42
    end

    aborted = match saved.get() with
        Some(s) then s.isAborted
        None then false
    end
    timedOut = match res with
        None then true
        Some(_) then false
    end
    { timedOut: timedOut, aborted: aborted, cancelHooks: hooks.get() }
end

export fn main()
    r = runTimeoutProbe()
    print("timedOut={r.timedOut} aborted={r.aborted} cancelHooks={r.cancelHooks}")
end`,
  },
  {
    id: "colorless-async",
    label: "Colorless Async & Virtual Clock",
    category: "Tier 4 / Structured concurrency",
    tagline: "No async/await keywords. Row-mapped Async.all, retry, and timeout in one scope.",
    tierLabel: "Tier 4",
    code: `export enum FetchErr
    Transient
end

export type Dashboard = {
    user: { id: Int, name: String }
    posts: List<String>
    alerts: Option<List<String>>
}

export fn fetchDashboard() -> Dashboard ! {Async, Fail<FetchErr[Transient]>}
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

export fn main()
    res = handle fetchDashboard() with
        fail(Transient) => { user: { id: 0, name: "err" }, posts: [], alerts: None }
    end
    alertLabel = match res.alerts with
        Some(xs) then "{xs.len()}"
        None then "timed out (None)"
    end
    print("user={res.user.name}, posts={res.posts.len()}, alerts={alertLabel}")
end`,
  },
  {
    id: "affine-defer",
    label: "Affine Resources + LIFO defer",
    category: "Tier 3 / Deterministic cleanup",
    tagline: "Types with fn T.close(self) and defer unwind in strict LIFO order on every exit path.",
    tierLabel: "Tier 3",
    code: `export enum DbError
    EmptyRow
end

export struct Connection
    url: String
    open: Ref<Bool>
end

fn Connection.close(c)
    c.open.set(false)
    print("closed {c.url}")
end

fn openConnection(url: String) -> Connection
    print("opened {url}")
    Connection(url, Ref.new(true))
end

export fn importBatch(url: String, rows: List<String>) -> Int ! {Fail<DbError[EmptyRow]>}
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

export fn main()
    n = handle importBatch("pg://local", ["ada", "", "grace"]) with
        fail(EmptyRow) =>
            print("recovered EmptyRow")
            -1
    end
    print("result = {n}")
end`,
  },
  {
    id: "multi-shot-choose",
    label: "Multi-Shot Control (Choose)",
    category: "Tier 5 / Isolated continuations",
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

export fn allOutcomes() -> List<Int>
    handle pairs() with
        value(x)                  => [x]
        Choose.pick() with resume =>
            a = resume(true)
            b = resume(false)
            a ++ b
    end
end

export fn main()
    outcomes = allOutcomes()
    print("outcomes = {outcomes}")
end`,
  },
  {
    id: "records-traits",
    label: "Records, Structs & Traits",
    category: "Tier 0 / Structural rows & traits",
    tagline: "Structural records with defaults, nominal structs, Option auto-None, and coherent traits.",
    tierLabel: "Tier 0",
    code: `export type RequestOptions = {
    timeoutMs: Int = 5000
    retries: Int = 2
    bearerToken: Option<String>
}

trait Printable
    fn format(self) -> String
end

export struct Metric
    name: String
    value: Float
end

fn Metric.format(m)
    "{m.name}={m.value:.2}"
end

export fn renderAll(xs: List<Metric>) -> String
    xs.map(x => x.format()).join(", ")
end

export fn defaultRequest() -> RequestOptions
    { retries: 3 }
end

export fn main()
    opts = defaultRequest()
    metrics = [Metric("p99_ms", 1.65), Metric("rt_kb", 2.95)]
    print("timeout={opts.timeoutMs} retries={opts.retries} token={opts.bearerToken}")
    print(renderAll(metrics))
end`,
  },
  {
    id: "record-call-do",
    label: "Record Calls & Standalone do",
    category: "First-Class Syntax / UI-Ready",
    tagline: "Record-based function calls, standalone multiline do ... end closures, generic defaults, and symmetric patterns.",
    tierLabel: "Tier 0",
    code: `-- First-class Exp syntax powering EXP UI — works with any ordinary function!

export type ButtonProps = {
    label: String
    variant: String = "primary"
    disabled: Bool = false
    onClick: () -> String
}

export fn Button(props: ButtonProps) -> String
    state = if props.disabled then "disabled" else props.onClick() end
    "[{props.variant}] {props.label} -> {state}"
end

export struct Point
    x: Int
    y: Int
end

export fn main()
    clicks = Ref.new(0)
    -- Record-based call + standalone multiline do ... end closure:
    rendered = Button {
        label: "Save Profile",
        onClick: do
            clicks.set(clicks.get() + 1)
            "saved #{clicks.get()}"
        end
    }
    -- Symmetric named struct destructuring:
    Point { x, y } = Point { x: 12, y: 30 }
    print("{rendered} @ ({x}, {y})")
end`,
  },
  {
    id: "foreign-autofix",
    label: "Foreign JS/TS Idiom Auto-Fix",
    category: "Toolchain / exp fix (W0010)",
    tagline: "Click Fix to rewrite foreign JS, TS, and Effect-TS idioms into canonical Exp.",
    tierLabel: "exp fix",
    code: `-- Click "Fix" in the toolbar to run exp fix on foreign JS/TS idioms.
-- Notice warning W0010 in the Diagnostics tab with machine-applicable edits.

export fn greet(name: String) -> String
    let greeting = "Hello, " ++ name
    return greeting
end

export fn main()
    print(greet("Exp"))
end`,
  },
];
