# Exp Concurrency Semantics Contract

This document defines the authoritative runtime and operational semantics for Exp's structured concurrency model. All execution backends (T0 reference evaluator, ES2022+ JavaScript backend, and future native/WASM backends) must conform to these invariants independently of implementation details.

---

## 1. Execution Outcomes & Failure Causality

Every fiber and structured scope terminates in **exactly one** of four disjoint terminal outcomes:

| Outcome | Representation | Static Effect |
|---|---|---|
| `Completed(v: T)` | Typed value conforming to static type `T` | Normal return |
| `Failed(e: E)` | Typed error raised via `fail(e)` | Tracked in `Fail<E>` row |
| `Defected(cause)` | Unchecked runtime bug (`panic`, `assert`, overflow, OOB, extern contract) | Untracked; unwinds all lexical cleanups |
| `Cancelled` | Cooperative interruption propagated via scope/fiber cancellation | Untracked control flow; never catchable by `Fail.raise` |

### Causality & Precedence Rules
1. **No invalid typed values or unclassified failures (Type Soundness):** No internal sentinel (`$FAIL`, `$DEF`), `undefined` for non-`Unit` types, sparse/incomplete array, or missing value may ever be returned as `Completed(v)`. Every unsuccessful outcome leaving any combinator MUST preserve its causal classification (`Failed(e)`, `Defected(cause)`, or `Cancelled`); an unclassified `$FAIL` with error code `0` must never escape.
2. **Failure causality preservation (Transitive Supervision):** Cancellation triggered by a child or descendant `Failed(e)` or `Defected(cause)` is a *control mechanism* to stop sibling and parent execution, **not** the final outcome.
   - When a fiber terminates, it MUST drain all owned descendant fibers (`defer` and affine `Resource.close()` cleanups included) before finalizing its own terminal state.
   - Outcome reconciliation order for a fiber `F` with body outcome `B` and child-scope recorded cause `C` (first-writer-wins across `Failed` and `Defected`):
     1. Body `Defected(cause)` → `F` terminates as `Defected(cause)`.
     2. Body `Failed(e)` → `F` terminates as `Failed(e)`.
     3. Descendant `C = Failed(e)` → `F` terminates as `Failed(e)` (even if `B` observed `Cancelled` because `C` cancelled `F`).
     4. Descendant `C = Defected(cause)` → `F` terminates as `Defected(cause)` (even if `B` observed `Cancelled`).
     5. Body `Cancelled` or external scope cancellation → `F` terminates as `Cancelled`.
     6. Body `Completed(v)` → `F` terminates as `Completed(v)`.
   - This reconciliation applies transitively at arbitrary nesting depth (`root -> A -> B -> ... -> Z`).
3. **Structured scope exit:** An `Async.scope` cannot return while any owned child fiber remains active. Parent cancellation listeners remain armed throughout child draining and are detached only after all children reach a terminal state.
4. **No unhandled rejections:** Every child defect is caught inside structured supervision, cancels siblings immediately in LIFO order, awaits sibling cleanup, and re-surfaces at the enclosing scope boundary.

---

## 2. Cancellation Linearization Model (Interrupt-Until-Resume)

Every suspending operation progresses through four transitions:

```text
NotStarted ──► Waiting ──► Reserved / Settled ──► Committed (user code resumes)
```

### Universal Linearization Rule
**Cancellation wins at every transition strictly before `Committed`.**

- Commitment (`Committed`) occurs **synchronously at the caller's actual continuation boundary** (immediately upon resuming application code after any suspension point), never inside an inner helper Promise that may settle one or more microtask turns before user code resumes.
- Every generated asynchronous call site (direct/indirect/dict async calls, service handler ops, `Fiber.join`, `Async.scope`/`all`/`race`/`timeout`/`retry`/`parallel`/`sleep`/`yield`, `Semaphore.hold`, `Channel.send`/`receive`/`for x in ch`, `#extern(..., async: true)`, foreign async callbacks, and `Async_Cps` continuation steps) enforces cancellation at the continuation boundary.
- For ownership-transferring operations (`Channel.receive` and `for x in ch`), suspension returns a **reservation token** whose rollback listener remains armed across microtask hops until the caller's continuation synchronously commits ownership (or rolls back atomically on cancellation).
- If the caller fiber is cancelled while `NotStarted`, `Waiting`, `Reserved/Settled`, or while draining descendants prior to returning:
  - The operation MUST NOT commit a normal value to user code.
  - Any reserved ownership (channel delivery token, semaphore permit) MUST be rolled back or released atomically.
  - The operation returns `Cancelled` and unwinds lexical `defer` and affine resource drops in strict LIFO order.
- Once the awaiting continuation resumes with the caller fiber uncancelled and synchronously commits any reservation, the operation transitions to `Committed` and delivers its typed result.

### Primitive-Specific Contracts
- **`Fiber<T>.join() -> T`:**
  - Always checks caller cancellation at the caller's continuation boundary (even if the target fiber was already terminal when `join()` was invoked, or cancellation arrived in a microtask after helper resolution).
  - If the caller is cancelled while waiting, the join waiter detaches in O(1) immediately and interrupts the caller without waiting for the target.
  - Target `Completed(v)` → returns `v: T`.
  - Target `Cancelled` → interrupts the joining fiber with `Cancelled` (never fabricates `undefined` or a default `T`; if uncaught at the root entrypoint, terminates as a cancellation defect).
  - Target `Failed(e)` / `Defected(cause)` → propagates the failure/defect (or `Cancelled` when the enclosing scope has already cancelled the joiner to re-raise at scope exit).
- **`Async.all(thunks)` & `Async.all({ k: thunk, ... })` (Fail-Fast Aggregate Cancellation):**
  - Every branch is required to produce a typed result; an aggregate returns `Completed` if and only if **every** branch reaches `Completed(v)`.
  - **C09 Semantic Policy (Fail-Fast Cancellation):** If any branch terminates as `Cancelled` (for example, by joining a cancelled fiber), a successful aggregate is impossible: `Async.all` immediately cancels all remaining sibling branches, drains all branch cleanups, and reconciles the aggregate outcome (`Failed(e)` / `Defected(cause)` take precedence if a branch failed/defected; otherwise `Cancelled` with preserved cancellation cause).
- **`Async.parallel(items, limit:, fn)`:**
  - Clamps `limit = max(1, limit)` and runs at most `min(items.len(), limit)` concurrent worker fibers (O(`limit`) worker memory in both JS and T0), preserving exact input order.
  - Enforces the same fail-fast aggregate invariant as `Async.all`: returns `List<U>` if and only if every input index `0 ..< items.len()` completes with a valid `Completed(v)` result. Any worker termination by `Failed`, `Defected`, or `Cancelled` immediately cancels remaining workers, drains cleanups, and propagates the reconciled outcome without ever returning a sparse/incomplete array.
- **`Async.race(thunks)`:**
  - Empty `Async.race([])` traps with a `Panic` defect.
  - On a non-empty list, the first branch to reach `Completed`, `Failed`, or `Defected` claims the race winner synchronously and cancels all losing branches.
  - Losing branches cannot overwrite the winner (even if a loser fails or defects before or during teardown).
  - All losing branches MUST finish their `defer` and resource cleanups before `Async.race` exits.
  - **All-Cancelled Exhaustion (C10):** If a non-empty race drains with no `Completed`, `Failed`, or `Defected` winner (every branch terminated as `Cancelled`), `Async.race` reconciles explicitly as `Cancelled` (never `Panic`).
  - **Outer cancellation precedence:** Selecting a winner and completing the race are distinct events. If the caller's outer scope is cancelled before losing branches finish draining, outer `Cancelled` takes precedence over the selected winner.
- **`Async.timeout(dur, thunk) -> Option<T>`:**
  - Returns `Some(v)` if `thunk` completes before timeout and outer scope is uncancelled.
  - Returns `None` if and only if the timeout timer caused cancellation of `thunk` (`w` terminated as `Cancelled` due to timeout) and the outer scope is uncancelled.
  - Propagates `Failed(e)`, `Defected(cause)`, or `Cancelled` (never disguising outer cancellation or a cancelled join inside `thunk` as a timeout `None`).
- **`Async.retry(attempts, [delay,] thunk)`:**
  - Clamps `attempts = max(1, attempts)` and `delay = max(0, delay)`.
  - Retries only on typed `Failed(e)`; never retries `Defected` or `Cancelled`.
  - Checks cancellation both before invoking `thunk` and upon `thunk` settlement (never returning a normal value if the caller was cancelled during or immediately after the attempt).
  - Sleeps `delay` between failed attempts (never after the final failed attempt) and aborts immediately if cancelled during backoff sleep.
- **`#extern(..., async: true)` & Foreign Async Callbacks:**
  - Checks caller cancellation upon Promise resumption before validating and delivering the returned value to user code.

---

## 3. Channel Lifecycle, FIFO Ordering, Capacity & Terminal EOF

A channel `ch` maintains an explicit lifecycle:

```text
OPEN ──(close())──► CLOSING (pending or buffered items > 0) ──(empty)──► CLOSED / EOF
```

### Channel Invariants
1. **Capacity & Backpressure:**
   - `Channel.new()` has capacity `∞` (unbounded).
   - `Channel.bounded(n)` has capacity `max(0, n)` (`0` = zero-capacity rendezvous channel where sender blocks until a receiver matches).
   - Effective channel occupancy is `buffered + in_flight_pending`. A bounded channel admits new buffered writes only while `OPEN` and `buffered + in_flight_pending < capacity`.
2. **Strict FIFO Ordering Across Queued Senders & Cancellation Rollback (C15 Policy):**
   - **Queued Sender Admission FIFO:** Queued senders participate in strict FIFO admission order. While any live (uncancelled) sender is already queued waiting to send on `ch`, newly arriving senders MUST enqueue behind existing queued senders — they MUST NEVER bypass queued senders via direct receiver handoff or buffer insertion. This prevents both FIFO inversion and starvation of blocked senders, with amortized O(1) head inspection (no sorting or global scans).
   - **In-Flight Rollback FIFO:** Every item transferred to a receiver enters an ordered in-flight delivery queue (`pending`) in exact send order and stays reserved (with its cancellation rollback listener armed) until the receiver's actual continuation synchronously commits (`Committed`).
   - If a receiver is cancelled at any point before `Committed` (including in a microtask after helper settlement and before caller continuation resumption), its delivery transitions to `RolledBack` **in place** without altering its relative FIFO position.
   - Rolled-back items are re-delivered (or claimed by subsequent receives) strictly in FIFO head order; a later rolled-back delivery never leapfrogs an earlier pending delivery.
   - No accepted message is lost and no message is delivered twice.
3. **Close Semantics & Terminal EOF:**
   - `ch.close()` transitions `OPEN -> CLOSING`, immediately wakes all blocked senders with `()` (without admitting their writes), and rejects all subsequent `send()` calls as no-ops returning `()`.
   - While `ch` is `CLOSING` (`pending > 0`), `ch.receive()` MUST NOT observe `None` (EOF); receivers wait until in-flight deliveries either commit or roll back.
   - Once `ch` is `CLOSING` and both `pending == 0` and `buffered == 0`, `ch` enters `CLOSED / EOF`, waking all waiting receivers with `None`.
   - **Terminal EOF:** Once `None` is observed on a channel, no subsequent `receive()` can ever return `Some(v)`.

---

## 4. Semaphore Permit Conservation

For `Semaphore.new(n)`:
- Initial permits are clamped to `total = max(0, n)`.
- At every transition (acquisition, waiting, cancellation before handoff, cancellation between handoff and continuation resumption, normal return, typed failure, defect):
  ```text
  available_permits + active_held_permits + reserved_handoff_permits == total
  ```
- Cancelled waiters are removed from the wait queue in O(1) without altering `available_permits`.
- `Semaphore.hold` checks caller cancellation both before invoking its body and upon body settlement (never returning a normal value if cancelled before resumption) while releasing its permit exactly once on all exit paths.

---

## 5. Memory Retention Bounds

- Scope active-child registries, fiber join-waiter sets, channel receiver/sender wait sets, semaphore wait sets, and virtual-clock timer sets must use O(1) removable structures.
- Completed fibers and cancelled waiters must be reclaimed immediately upon completion/cancellation so heap usage scales with **active** concurrency, not historical operation count.
