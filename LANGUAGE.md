# Exp Language Specification

Exp is a statically typed, effect-inferred application language using `.exp` source files. It combines minimal `end`-delimited syntax, Hindley–Milner type and row inference, lexically scoped algebraic effects, restrictable typed error sets, affine resource management and colorless structured concurrency — compiled by an Odin toolchain with interchangeable backends, targeting zero-overhead JavaScript first.

---

## 1. Lexical structure

### Keywords (26, reserved)

```
fn  do  end  if  then  else  match  with  type  struct  enum  trait
effect  handler  handle  use  for  in  while  loop  break  continue
return  defer  import  export
```

### Literal and operator words (reserved)

```
true  false  and  or  not
```

### Contextual words

Meaningful only in position, otherwise ordinary identifiers: `value` (handler return clause), `distinct`, `self`.

### Library and effect names (not keywords)

`escape`, `panic`, `assert`, `assertEq`, `test`, `fail`, `print`. All of these are ordinary functions or effect operations.

### Identifiers and lexical capitalization

- A leading **uppercase** letter marks the *type namespace*: types, structs, enums, traits, effects, constructors, and handlers.
- A leading **lowercase** letter marks the *value namespace*: functions, locals, modules and fields.
- Patterns parse without symbol lookup: `Some(x)` is always a constructor pattern binding `x`, and `x` is always a binder.
- Exception: top-level functions may be capitalized (for component or constructor-style APIs such as `fn ProfileCard()`), since functions never appear in patterns.
- Keywords are allowed in record field positions (`x.end`, `x.in`, `x.struct`, `x.enum`, `x.trait`, `{ type: 1, struct: 2 }`, `.match`), where they cannot be confused with syntax. In pattern shorthands, bind explicitly (`{ end: e }`).

### Comments and shebang

- `--` starts a line comment to end of line.
- `---` starts a doc comment attached to the following declaration.
- `#!` at byte 0 ignores the first line.

### Literals

- **Integers:** decimal `42`, hex `0xff`, binary `0b1010`, octal `0o755`, with `_` separators (`1_000_000`, `0xffff_0000`). Decimal literals outside signed 64-bit range are compile errors; hex/binary/octal literals denote 64-bit bit patterns.
- **Floats:** digits on both sides of `.` and optional exponent (`1.5`, `2.0e-3`, `6e23`). `.5` and `5.` are invalid so `5.abs()` parses unambiguously as a method call.
- **Integer literal polymorphism:** an integer literal adopts `Int` or `Float` from context (`total = 0` followed by `total = total + 2.5` infers `Float`; `[1, 2.5]` is `List<Float>`). Unconstrained literals default to `Int` at generalization.
- **Strings:** `"..."` with escapes `\n \t \r \0 \\ \" \{ \} \$` and `\u{1F600}` (1–6 hex digits). `{expr}` interpolates any value implementing `Show`; `{expr:spec}` checks Python/Rust-style format specs at compile time (`{price:.2}`, `{n:08x}`, `{s:>10}`, `{v:?}`). A `{` followed by `\`, `}`, end of line, or a regex count (`{3}`, `{2,5}`) is literal without escaping, so JSON and regex strings work cleanly. `'''...'''` delimits multi-line raw strings with no escapes or interpolation and leading indentation stripped to match the closing delimiter.

### Attributes and compile-time macros

`#path` or `#path(args)` attaches an attribute to a declaration or member (`struct` field, `enum` constructor, `effect` operation, `trait` signature). Freestanding compile-time macro invocations use `#path!(args)` (with an optional trailing `do ... end` block) at module top level or in expression position (see `MACROS.md`). Attributes never silently change semantics; the compiler either proves the requested guarantee or emits a compile error:

- `#tail` — every recursive/tail call in the function is proved to be a proper tail call.
- `#inline_blocks` — every literal-block combinator call in the function is proved to inline without closure allocation.
- `#extern(target, ...)` — declares a typed foreign binding across a backend boundary (§11).
- `#derive(mod.Trait, ...)` — invokes one or more additive derive macros on a `struct` or `enum`.
- `#macro(...)` — declares a compile-time macro exported by an Exp module (`MACROS.md`).

### Operators (loosest to tightest)

```
=>                         lambda / handler clause arm
or
and
not                        (prefix)
== != < <= > >=            non-associative
++                         concatenation (strings, lists)
..  ..=                    ranges (half-open, closed)
|                          bitwise or
^                          bitwise xor
&                          bitwise and
<< >> >>>                  shifts (>> arithmetic, >>> logical)
+ - +% -%                  (+% -% wrap)
* / % *%
- ~                        (prefix: negation, bitwise not)
. ( ) [ ]                  field/method, call, index
```

Bitwise operators bind more tightly than comparisons, so `x & mask == 0` means `(x & mask) == 0`. `|` also serves in or-patterns (`A | B`), block parameters (`do |x|`) and error unions (`Fail<A | B>`).

### Newline rule

Exp is free-form with one rule: a newline ends an expression unless the next line starts with a token that cannot begin an expression (a binary operator, `.`, `then`, `else`, `end`, `with`, `)`, `]`, `}`). Leading `.` chains calls cleanly across lines; leading `(` or `[` never attaches to the previous line.

---

## 2. Values, variables and mutable value semantics

Values are immutable. Local variables can be reassigned. There is no `let`, `var` or `const`:

- `x = expr` **assigns** if a local `x` is already in scope in the current function (or enclosing function when inside a second-class `do` block). Otherwise it **declares** `x`.
- Shadowing is forbidden, and unused variables are compile errors (use `_ = expr` to discard explicitly).
- Top-level bindings are pure constants and cannot be reassigned.
- Optional type annotations on bindings: `limit: Int = 10`.

Field and index assignments rebuild the value and assign it back:

```exp
user.age = 37        -- means: user = { ...user, age: 37 }
scores[i] = 10       -- means: scores = scores.set(i, 10)
```

No aliasing is ever observable. When static uniqueness analysis proves the value is uniquely owned, backends emit an in-place update with zero allocation.

### Pattern bindings and refinement

Irrefutable patterns may appear on the left of `=`:

```exp
(total, count) = stats(xs)
{ name, age: years } = user
(_, last) = pair
```

Refutable patterns on `=` (such as `Some(x) = find(id)`) are compile errors; use `match`.

Pattern binders always declare new names, with one exception — **refinement**: when a `match` scrutinee is a local variable, an arm may rebind that same name (`match user with Some(user) then ... end`). Inside that arm the name refers to the unwrapped value; after the `match` it refers to the original.

---

## 3. Functions, blocks and escape modes

```exp
fn add(a: Int, b: Int) -> Int
    a + b
end
```

- The last expression of a block is its implicit result.
- `return expr` (or `return` for `Unit`) exits the enclosing `fn` early, running all active `defer` statements and affine resource closes in LIFO order. `return` is disallowed inside lambdas and `do` blocks so it always lowers directly to a native function return with zero hidden handlers; use `escape` for non-local exit across callbacks.
- Every `fn` declaration is generalized (rank-1) in strongly connected component (SCC) order. Local value bindings stay monomorphic.
- Type and effect annotations are optional everywhere except higher-rank parameters and polymorphic recursion. Any subset may be annotated (`fn transfer(a, b) ! {Ledger, Fail<BankError>}`).
- Every call in tail position is a guaranteed proper tail call (except when a `defer` or affine resource close runs after the call; `#tail` turns that loss into an error).

### Lambdas, standalone `do` blocks, and record calls

| Form | Syntax |
|---|---|
| Single-expression lambda | `x => x * 2`, `(a, b) => a + b` |
| Zero-argument thunk | `=> compute()` |
| Field accessor | `.name` |
| Multi-line trailing block | `xs.each do \|x\| ... end` |
| Standalone anonymous block | `do ... end`, `do \|x\| ... end` |
| Record-based function call | `Button { label: "Save", disabled: false }` |
| Mixed-entry brace call | `timed { label: "load", x = fetch(), enrich(x) }` |
| Function reference | `xs.map(show)` |

- A `do ... end` block after a call expression is passed as that call's final argument.
- A standalone `do ... end` (or `do |params| ... end`) is a first-class multi-line anonymous function expression valid anywhere an expression is expected, including inside record literals (`onClick: do ... end`, `children: do ... end`). There is no implicit closure conversion; callback boundaries remain explicit.
- `callee { field: value, ... }` on the same line is first-class syntactic sugar for `callee({ field: value, ... })` (and `callee {}` for `callee({})`). It works with ordinary functions, methods, constructors, generic functions, and qualified names under normal type checking, without requiring macros or special types. A trailing `do` block cannot follow a record call directly; pass callback fields explicitly or use mixed-entry brace call syntax.
- **Mixed-entry brace calls:** A brace call `callee { ... }` may contain zero or more leading named/spread entries (`key: expr`, `...base`) followed by one or more unnamed body statements/expressions (separated by commas and/or newlines). Any bare lowercase identifier inside a brace call expression is an unnamed body expression (not record field shorthand; plain record literals `{ x, y }` and destructuring patterns `Point { x, y } = p` retain field shorthand). Named/spread entries must precede body statements (`E0011` otherwise); typed local bindings (`x: Type = rhs`) remain valid body statements. Desugaring is general-purpose:
  - `callee { a: 1, expr1, expr2 }` desugars to `callee({ a: 1 }, do expr1; expr2 end)`
  - `callee { expr1, expr2 }` desugars to `callee({}, do expr1; expr2 end)`

### Flattening callbacks with `use`

`use` passes the remainder of the enclosing block as a callback or handler body:

- `use expr` desugars to `expr do <rest> end`
- `use a, b = expr` desugars to `expr do |a, b| <rest> end`
- `use handle H1, h2` desugars to `handle <rest> with H1 h2 end`
- Single-line inline `=>` clause: `use handle Logger.info(msg) => print("[log] {msg}")` or `use handle fail(NotFound(_)) => fallback`
- Multi-line `use handle` block (one closing `end`) mixing handler values and inline `=>` clauses:

```exp
use handle
    CachedUsers(db)
    MemoryCache
    Logger.info(msg) => print("[log] {msg}")
end
```

### Escape modes (inferred)

Every function-typed parameter and function-typed record field is inferred as either:

- **Second-class (block):** only called or forwarded to other second-class parameters or record fields. May assign enclosing locals, may capture scoped-control capabilities, allocates no closure environment when inlined.
- **First-class (closure):** may be stored, returned or captured by an escaping value. Cannot assign enclosing locals (use `Ref`) and cannot capture scoped-control capabilities (compile error).

Escape inference is field-sensitive across record literals and function calls: passing `{ children: do ... end, onClick: => save() }` allows `children` to remain second-class while `onClick` escapes as a first-class closure.

### Method resolution

`x.f(a)` resolves in order:
1. Record field `f` of `x` (if callable)
2. Method `fn T.f(self, ...)` on `x`'s nominal type `T`
3. Trait method `f` for `x`'s type
4. Function `f` in lexical scope (uniform call syntax)

`fn T.f(x, ...)` is a method when its first parameter is the receiver (`self` or `T`); otherwise it is a static function called as `T.f(...)`. `x.f` without parentheses (when `f` is not a field) forms a bound method reference.

---

## 4. Control flow

`if/then/else/end` and `match/with/end` are expressions. Omitting `else` gives `Unit`. `else if` chains share a single closing `end`.

Patterns support constructors, nominal struct and named-record destructuring (`Point { x, y }`, `Settings { theme }`), structural records (`{ name, age: a }`), literals, tuples (`(a, b)`), lists (`[head, ...tail]`), or-patterns (`A | B`, nested as `Some(1 | 2)` with matching binder sets), guards (`Rect(w, h) if w == h then`), and `_`. Exhaustiveness is checked by Maranget's algorithm relative to the scrutinee's restricted constructor set (§6).

### Loops and early exit

Loops are first-class structured control flow that lower directly to native target loops (including native `await` when the body performs `Async`, and native `try`/`finally` cleanup on exit):

```exp
for i in 0..n do              -- 0..n half-open, 0..=n closed
    if skip(i) then continue end
    if done(i) then break end
    work(i)
end

for x in xs do                -- Range, List, Vector, Map, String, Channel
    total = total + x
end

for (k, v) in counts do       -- irrefutable pattern binding on the loop variable
    print("{k}: {v}")
end

while i < n do
    i = i + 1
end

loop do
    msg = inbox.receive()
    if msg == Stop then break end
    process(msg)
end
```

- `break` and `continue` target the innermost enclosing loop and have type `Unit`; using them outside a loop (or across a lambda/`do` block boundary) is a compile error.
- `return expr` / `return` exits the enclosing `fn` early (§3).
- `escape do |exit| ... exit(val) ... end` is a prelude effect for structured non-local exit with a value across nested loops or callbacks.
- Higher-order combinators (`xs.each`, `xs.map`, `xs.filter`, `xs.fold`) remain ordinary library methods taking second-class blocks.

---

## 5. Types

Exp uses Hindley–Milner type inference with level-based generalization, extended with scoped-label row polymorphism, restrictable variant sets, single-parameter traits, escape modes, linearity qualifiers and Rose-style row mapping.

Type declarations are split into four single-purpose forms (`type` always uses `=`; block declarations always end with `end`):

### Primitives

`Unit`, `Never`, `Bool`, `Int` (64-bit signed, trapping overflow; `+% -% *%` wrap), `Float` (IEEE-754 binary64, canonical NaN at observation points), `String` (UTF-8, scalar-indexed), `Bytes`.

### Records

Structural with row polymorphism (`{ name: a | r }`). Canonical field ordering ensures equal row types share identical layout and monomorphic object shapes across modules and backends.

Named structural record aliases use `type Name = { ... }` (single-line or multi-line with optional commas across newlines) and may declare default values (`Option<T>` fields default to `None` automatically):

```exp
type Settings = {
    theme: String
    fontSize: Int = 14
    note: Option<String>
}
```

`Settings({ theme: "dark" })`, `Settings(theme: "dark")`, or `{ theme: "dark" }` where a `Settings` is expected fills defaults automatically.

### Structs and enums

`struct` declares a **nominal record** with field defaults (`= expr` and automatic `Option<T>` = `None`), methods (`fn T.method(self)`), trait implementations, and optional affine cleanup (`fn T.close(self)`). `enum` declares a **nominal sum type** (variants only):

```exp
struct Point
    x: Float
    y: Float = 0.0
end

enum Shape
    Circle(radius: Float)
    Rect(w: Float, h: Float)
end
```

- Structs construct positionally (`Point(1.0, 2.0)`), by named field (`Point(x: 1.0, y: 2.0)`), or from a record argument (`Point({ x: 1.0, y: 2.0 })`), support `p.x`, `{ ...p, x: 9.0 }`, `p.x = 9.0`, and destructure via `Point(x, y)`, `Point(x: px)`, or `Point({ x })`, while preserving strict nominal identity.
- Enum constructors belong to their type (`Type.Ctor`). A bare constructor name resolves by uniqueness, then expected type, then current file; otherwise it is ambiguous and qualified as `Type.Ctor`.

### Tuples, lists, vectors and maps

- **Tuples:** `(a, b)` with zero-based positional access `t.0`, `t.1` (desugared to unboxed records).
- **Named arguments:** trailing record argument; when the last parameter is a declared record type, defaults apply and the argument may be omitted if every field has a default or is `Option`.
- **Lists:** `[1, 2, 3]` (`List<T>`), contiguous with value semantics.
- **Vectors:** `Vector<T>`, persistent indexed sequence for frequent index updates (`O(log n)`).
- **Maps:** `["a": 1, "b": 2]` (`[:]` empty), persistent sorted `Map<K, V>` iterating in deterministic key order.
- **Indexing contract:** `xs[i]` and `m[k]` return the element and raise a **defect** when out of range/missing; `xs.get(i)` and `m.get(k)` return `Option<T>`.

### Distinct types

```exp
type UserId = distinct Int
```

Zero-cost nominal wrapper erased at runtime. Constructed with `UserId(5)`, unwrapped with `id.value()` or pattern matching `UserId(n)`. Distinct numeric types keep their base arithmetic without implicit conversion.

### Traits

`trait` declares a single-parameter, globally coherent typeclass (orphan rule applies, no overlap, no higher kinds):

```exp
trait Measurable
    fn area(self) -> Float
end
```

`Show`, `Eq` and `Ord` are derived structurally for all data types; nominal `struct` and `enum` types may override them via pure `fn T.show`, `fn T.eq` and `fn T.compare`. Arithmetic operators (`+ - * / %` and unary `-`) map to split traits (`Add`, `Sub`, `Mul`, `Div`, `Rem`, `Neg`).

---

## 6. Algebraic effects, handlers and typed errors

### Effect declarations

```exp
effect Users
    find(id: Int) -> User ! {Fail<UserError[UserNotFound]>}
    create(user: User) -> User
end
```

Operations may declare effects of their own (bidirectional effects), making failure or dependency contracts visible at every perform site.

### Lexical capability passing and tunneling

Handlers are **lexically scoped**, never dynamically searched on a stack:

1. Each concrete effect `E` in a function's inferred row becomes an implicit capability parameter.
2. An effect row variable `e` passes as an opaque capability bundle that polymorphic code forwards without intercepting (tunneling). Accidental handling is impossible.
3. Function values capture capabilities from their lexical definition site, except concrete effects declared in the expected parameter type (latent effects supplied by the callee, such as `Loop` for `for`).
4. Pure functions (`! {}`) receive zero capability parameters and pay zero effect cost.

### Handlers, initialization and first-class services

```exp
handler Postgres(url: String): Database
    conn = Pg.connect(url)
    fn find(id) => conn.queryOne(id)
    fn create(user) => conn.insert(user)
end

handler QuietLogger: Logger
    fn info(_) => ()
end
```

- Statements before clauses initialize the handler where it is constructed/installed; their effects appear in the handler constructor's signature, and their locals serve all clauses.
- Named `handler` declarations support both single-expression shorthand (`fn op(args) => expr`, `fn op(args) with resume => expr`, `fn value(pat) => expr` — with no per-method `end`) and multi-statement blocks (`fn find(id) ... end`).
- A clause without `with resume` is **tail-resumptive** (its result returns directly to the perform site).
- A clause with `with resume` receives the deep continuation and may call `resume` zero, one or many times. `fn value(pat) => expr` (or `fn value(pat) ... end`) transforms the body's normal return value.

Every handler belongs to one of three statically inferred **capability classes**:

| Class | Definition | First-class (may escape)? |
|---|---|---|
| **Service** | All clauses are tail-resumptive | Yes — usable as a value (`db = Postgres(url)`, `db.find(1)`, `handle app() with db`) |
| **Root control** | Runtime-provided effects (`Async`, host effects) | Yes |
| **Scoped control** | Uses `resume` non-tail, aborts (`Never`), or multi-shot | No — second-class; capturing in an escaping closure is a compile error |

### Dependency-wired composition

Inline `handle` clauses use unified `=>` arms with no per-clause `fn` or `end`:

- Service / abort clause: `Effect.op(pat1, pat2) => body`
- Control continuation clause: `Effect.op(pat1, pat2) with resume => body`
- Return value clause: `value(pat) => body`
- Error shorthand: `fail(pat) => body` (canonical shorthand for `Fail.raise(pat) => body`)

Clause patterns support guards (`if cond`) and or-patterns (`A | B`), identical to `match` patterns. Multi-statement bodies run until the next clause head or outer `end`.

**Single-line `handle`** (no closing `end`) accepts one inline clause or one handler value on the same line after `with`, terminating at newline or an enclosing delimiter:

```exp
first = handle Users.find(1) with fail(NotFound(_)) => { id: 0, name: "none" }
logged = handle work() with Logger.info(_) => ()
res = handle app() with TestDb
foo(handle app() with TestDb, 42)
```

**Multi-line / multi-item `handle ... with ... end`** mixes named handlers and inline `=>` clauses under a single closing `end`:

```exp
result = handle loadProfile(id) with
    MemoryCache
    Logger.info(msg)                 => print("[log] {msg}")
    fail(InvalidId(_) | NotFound(_)) => { id: 0, name: "guest" }
    fail(Banned(reason))             => { id: 0, name: "banned: {reason}" }
    Choose.pick() with resume        =>
        a = resume(true)
        b = resume(false)
        a ++ b
    value(x)                         => [x]
end
```

`handle` solves the dependency graph among its handlers at compile time. Unsatisfied needs propagate into the `handle` expression's effect row. Cycles are compile errors; unused handlers warn. Order matters only when two handlers handle the same effect (explicitly ordered inner-to-outer).

### Restrictable typed errors vs defects

Errors are operations of the built-in `Fail<E>` effect raised via `fail(err)`. Variant error types track the exact set of constructors that may be raised:

- `fail(InvalidId(id))` contributes `Fail<UserError[InvalidId]>`.
- Different error types are distinct row entries (`Fail<UserError[...]>, Fail<DbError[...]>`).
- Handling a constructor pattern (`fail(UserNotFound(_)) => ...`, canonical shorthand for `Fail.raise(UserNotFound(_)) => ...`) subtracts it from the set; handling all raised constructors removes the entry completely. Unmatched errors forward to the outer handler. Explicit `Fail.raise(pat) => body` is also accepted and canonicalized by `exp fmt` to `fail(pat) => body`; `exp fix` migrates legacy `fn ... end` inline handler clauses.
- A catch-all over an open or multi-type union receives `Error<U>`, and `fail(e)` re-raises the exact union `U` (enabling exact error-polymorphic combinators like `Async.retry`).
- **Defects** (`panic`, `assert`, `assertEq`, integer overflow, out-of-bounds `xs[i]`, missing `m[k]`, `unwrap`) represent bugs, never appear in effect rows, run all lexical cleanups, and surface only at supervisor boundaries.

---

## 7. Linearity and deterministic resource cleanup

- Types holding native/external handles or defining `fn T.close(self)` are **affine** (used at most once), as is any record, variant or list containing them.
- Ownership is inferred per SCC: parameters are *lent* unless a path moves them (*sink*). Returning, storing, rebinding or passing to a sink moves a resource; method calls and reads lend it.
- An owned resource closes automatically at the end of its lexical scope on every exit path (normal return, `return`, `break`, `continue`, `Fail`, `escape`, cancellation, defect) in strict LIFO order.
- `defer expr` and `defer do ... end` attach arbitrary lexical LIFO cleanup to the enclosing block, unified with affine resource drop elaboration in Core IR. Deferred cleanup runs on every exit path and may not suspend (`Async` is disallowed inside `defer`).
- **Multi-shot safety:** an effect row entry inferred across a live affine resource carries the linearity qualifier `E¹` (at-most-once resumption). Applying a multi-shot handler to an `E¹` computation is a compile error.

---

## 8. Concurrency without coloring

Functions never carry `async`/`await` syntax. Calling a suspending operation simply adds `Async` to the inferred effect row. Formal runtime invariants across T0 and compiled backends are specified in `docs/design/04-concurrency-semantics.md`.

- **`Async.scope do ... end`** introduces a lexical `Spawn<E>` capability. Every spawned fiber's error row merges into `E`. Every fiber and scope terminates in one of four disjoint outcomes: `Completed(v: T)`, `Failed(e: E)`, `Defected(cause)`, or `Cancelled`. If any child or the scope body fails or defects, all siblings are cancelled and drained (running LIFO `defer` and affine cleanups), and descendant failures/defects are reconciled transitively and deterministically before the scope exits. Nothing outlives its scope.
- **Type-sound `Fiber<T>.join()`:** joining a completed fiber returns `T`; joining a cancelled fiber interrupts the joiner with `Cancelled` (never fabricating `undefined` or an invalid `T`); joining a failed or defected fiber propagates the typed failure/defect while the enclosing scope cancels siblings and deterministically reconciles descendant failures/defects (`docs/design/04-concurrency-semantics.md`).
- **Interrupt-Until-Resume cancellation linearization:** across every generated suspension point (direct/indirect async calls, service handler ops, `join`, `channel.receive`, `for x in ch`, `channel.send`, `semaphore.hold`, `Async.sleep`/`Async.yield`, `Async.all`, `Async.parallel`, `Async.race`, `Async.timeout`, `Async.retry`, `#extern(..., async: true)` promises, foreign async callbacks, and `Async_Cps` continuations), cancellation wins at every transition strictly before user code resumes (`Committed`) at the caller's continuation boundary. Channel receives use a reservation-and-commit protocol so cancellation before continuation resumption rolls back ownership in place without message loss, and lexical LIFO cleanups unwind deterministically.
- Spawning a fiber that can fail requires an enclosing `Async.scope`; root `Spawn` admits only infallible fibers.
- **Prelude combinators** (all error-polymorphic):
  - `Async.all([=> a(), => b()])` and row-mapped `Async.all({ users: => ..., posts: => ... })` — fail-fast aggregate evaluation: if any branch fails, defects, or cancels (e.g. joining a cancelled fiber), remaining branches are cancelled and drained immediately, preserving the causal outcome (`Failed`/`Defected` over `Cancelled`, never an unclassified failure).
  - `Async.race([=> primary(), => backup()])` — empty `Async.race([])` panics; on a non-empty list, the first branch to reach `Completed`, `Failed`, or `Defected` wins and cancels all losers (draining losing `defer` cleanups before exit). Outer cancellation during teardown overrides the winner, and a non-empty race where every branch cancels reconciles as `Cancelled` (never `Panic`).
  - `Async.timeout(500.ms(), => work()) -> Option<T>` — returns `None` iff the timeout timer cancelled `work()`, propagating typed failures, defects, and outer cancellation faithfully.
  - `Async.retry(attempts: 3) do work() end` and `Async.retry(3, 100.ms()) do work() end` (with optional retry delay; retries only typed `Fail`, never defects or cancellation, checks cancellation before and after each attempt, and aborts immediately if cancelled during backoff sleep).
  - `Async.parallel(items, limit: 4) do |item| work(item) end` — bounded `O(limit)` worker pool preserving input order and fail-fast aggregate cancellation; never returns sparse or incomplete lists.
  - `Semaphore.new(n)` with `gate.hold do ... end` (strict permit conservation `available + held + reserved == total` across errors and cancellation, never returning a normal value after cancellation).
  - `Channel.new()` / `Channel.bounded(n)` with `send`, `receive`, `close`, `each`: explicit `OPEN -> CLOSING -> CLOSED/EOF` lifecycle, strict FIFO queued-sender admission (later senders never bypass blocked senders), continuation-linearized in-flight handoff rollback preserving strict FIFO ordering, capacity conservation (`buffered + pending <= capacity`), and terminal non-resurrecting EOF.
  - `Async.sleep(d)`, `Async.now()`, `Async.yield()`, `fiber.cancel()`, `fiber.status()`
  - `Async.signal() -> AbortSignal ! {Async}` and `Async.onCancel(cb: () -> Unit) -> (() -> Unit) ! {Async}`: lazily allocates a single `AbortController` per enclosing fiber scope on first call and fires `abort()` / cancel callbacks automatically when the scope cancels or times out (zero runtime bytes emitted unless used). If an awaited web API rejects with `AbortError` because its own scope's `AbortSignal` was aborted, the rejection linearizes cleanly as cancellation rather than an uncaught defect.
- **Determinism:** `exp test` runs with a deterministic virtual clock that advances instantaneously to the next timer deadline, making concurrent and timeout tests fast and reproducible.

---

## 9. Row-generic programming

`Row.map(rec, x => ...)` and `Row.fold(rec, init, (acc, x) => ...)` operate across record fields at each field's concrete type using decidable first-order Rose-style row typing. This powers typed `Async.all` over records and schema-free typed JSON decoding (`Json.decode`).

---

## 10. Modules and packages

```exp
import geo = "lib/geometry"
import "lib/colors"               -- binds `colors` from the final path segment

export type Bounds = {
    width: Float
    height: Float
}

export fn area(shape)
    geo.area(shape)
end
```

- `import` and `export` are static compile-time module directives, enabling O(top-level) module-graph extraction for incremental builds and exact `.d.ts` emission.
- `export` marks top-level `fn`, `type`, `struct`, `enum`, `trait`, `effect`, `handler` and constant bindings as part of a module's public interface.
- Top-level bindings are pure (empty effect row); module import performs no side effects and there is no ambient mutable global state.
- Exported functions, values, types, effects and handlers are accessed through the import alias (`geo.area`, `net.Error`, `net.Error.Timeout`).
- Program declarations shadow prelude declarations cleanly so prelude additions never break user code.

---

## 11. Zero-overhead JavaScript, TypeScript, and Web Platform interop

Exp interacts with host JavaScript, TypeScript, and browser Web Platform APIs through explicit typed `#extern` declarations that compile 1:1 to native JavaScript expressions with zero wrapper objects, zero proxies, zero reflection, and zero runtime bytes:

```exp
#extern(js, type: "EventTarget")
export type EventTarget

#extern(js, type: "Node", extends: EventTarget)
export type Node

#extern(js, type: "Element", extends: Node)
export type Element

#extern(js, val: "document", raw: true)
export fn document() -> Document
end

#extern(js, get: "textContent", raw: true)
export fn Node.textContent(self) -> Option<String>
end

#extern(js, set: "textContent", raw: true)
export fn Node.setTextContent(self, value: String)
end

#extern(js, get: "length", raw: true, range: "u32")
export fn MutArray.length<t>(self) -> Int
end

#extern(js, module: "node:fs/promises", name: "readFile", async: true, throws: JsError)
fn rawReadFile(path: String, encoding: String) -> String ! {Async, Fail<JsError>}
end
```

- **Opaque host types and nominal inheritance:** `#extern(js, type: "HTMLDivElement", extends: HTMLElement)` declares a zero-cost host type whose subtyping hierarchy (`HTMLDivElement <: HTMLElement <: Element <: Node <: EventTarget`) is checked at compile time and erased completely in JS. Opaque types support unboxed `Option<T>` (`T | undefined`), `===` identity equality via `Eq` and `refEq(a, b)`, and user-defined affine `fn Handle.close(self)` destructors.
- **Zero-overhead binding forms (`raw: true`):** `val:`, `global:`, `new:`, `method:`, `get:`, `set:`, `index_get: true`, `index_set: true`, `instanceof:`, `identity: true` (zero-cost value cast), plus ESM imports (`module:` with `name:`, `default: true`, `namespace: true`, `side_effect:`, and `dynamic_import: true`).
- **Marshaling and range metadata:** `null_none: true` converts `None` arguments to JS `null` and normalizes `null`/`undefined` returns to unboxed `Option<T>`; `omit_undefined: true` strips trailing `None` optional arguments; `variadic: true` spreads the final array argument; `range: "u32"` or `"i32"` enables safe-int53 range proof so loops like `for i in 0..arr.length do` emit raw `for (i = 0; i < arr.length; i++)` with zero `$add64` calls.
- **Untagged JS unions:** built-in `Union2<a, b>`, `Union3<a, b, c>`, and `Union4<a, b, c, d>` accept any arm (including subtypes) directly at zero runtime cost and emit `(A | B)` in `.d.mts`.
- **Opt-in `mut` struct fields:** marking specific fields `mut` inside a `struct` enables in-place mutation (`c.value = next`) across shared references and closures, compiling single-constructor mutable structs to monomorphic zero-`$tag` JS objects (`{ value: 0, version: 0 }`) while preserving value semantics for immutable structs, `List`, `Vector`, and `Map`.
- **Async and error boundaries:** `async: true` bridges a returned JS `Promise<T>` into Exp's `Async` effect; `throws: E` catches thrown JS exceptions (matching `DOMException.name` / `Error.name` to enum constructors) and converts them into typed `Fail<E>` values.
- **Authoritative Web Platform bindings and `.d.ts` import:** `stdlib/web/` provides 16 acyclic modules generated from pinned W3C `@webref/idl`, `@mdn/browser-compat-data`, and TypeScript `lib.dom.d.ts` (see `docs/web-api-coverage.md`), importable directly via `import dom = "web/dom"`. Arbitrary third-party `.d.ts` declarations can be converted with `node tools/dts_to_exp.mjs`.
- **TypeScript output:** every `export` declaration emits an ES module export, a strict `.d.mts` declaration, and multi-source Source Map v3.

---

## 12. Grammar summary

```ebnf
module       ::= item*
item         ::= importDecl | macroInvoke | attr* 'export'? (fnDecl | typeDecl | structDecl | enumDecl | traitDecl | effectDecl | handlerDecl | binding) | expr
importDecl   ::= 'import' (ident '=')? stringLit
attrPath     ::= ident ('.' (ident | Upper))*
attr         ::= '#' attrPath ('(' args ')')?
macroInvoke  ::= '#' attrPath '!' ('(' args ')')? doBlock?
fnDecl       ::= 'fn' fnName '(' params? ')' ('->' type ('!' row)?)? block 'end'
typeDecl     ::= 'type' Upper typeParams? ('=' ( 'distinct' type | '{' fieldDecl* ('|' ident)? '}' | type ))?
structDecl   ::= 'struct' Upper typeParams? fieldDecl* 'end'
enumDecl     ::= 'enum' Upper typeParams? ctorDecl* 'end'
traitDecl    ::= 'trait' Upper typeParams? (attr* fnSig)* 'end'
fieldDecl    ::= attr* 'mut'? ident ':' type ('=' expr)?
binding      ::= (Upper '.')? ident (':' type)? '=' expr
effectDecl   ::= 'effect' Upper typeParams? (attr* opSig)* 'end'
handlerDecl   ::= 'handler' Upper ('(' params ')')? ':' type block? handlerMethod* 'end'
handlerMethod ::= 'fn' (ident | 'value') '(' patterns? ')' ('with' ident)? ( '=>' expr | block 'end' )
clauseHead    ::= ( Upper '.' ident | 'fail' | 'value' ) '(' patterns? ')' ('if' expr)? ('with' ident)?
handleClause  ::= clauseHead '=>' block
handleItem    ::= handleClause | handlerRef | valueExpr
handleExpr    ::= 'handle' (expr | NEWLINE block) 'with' ( clauseHead '=>' expr | handlerRef | valueExpr | NEWLINE handleItem* 'end' )
matchExpr     ::= 'match' expr 'with' (pattern ('if' expr)? 'then' block)* 'end'
ctorRef       ::= Upper ('.' Upper)?
ifExpr        ::= 'if' expr 'then' block ('else' block)? 'end'
forExpr       ::= 'for' pattern 'in' expr 'do' block 'end'
whileExpr     ::= 'while' expr 'do' block 'end'
loopExpr      ::= 'loop' 'do' block 'end'
breakStmt     ::= 'break'
continueStmt  ::= 'continue'
returnStmt    ::= 'return' expr?
deferStmt     ::= 'defer' ( 'do' block 'end' | expr )
doBlock       ::= 'do' ('|' params '|')? block 'end'
useStmt       ::= 'use' ( 'handle' ( clauseHead '=>' expr | handleItem (',' handleItem)* | NEWLINE handleItem* 'end' ) | (ident (',' ident)* '=')? expr )
lambda        ::= ident '=>' expr | '(' params ')' '=>' expr | '=>' expr | '.' ident
```
