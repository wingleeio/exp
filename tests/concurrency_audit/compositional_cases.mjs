import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";

/**
 * Round 3 Compositional Concurrency Audit, Compiler-Generated Continuation-Boundary Tests,
 * and Independent Semantics Oracle Matrix (C07-C15 + Cartesian composition + timing matrix).
 */

const COMPILED_BOUNDARY_EXP = `
#extern(js, global: "__expTestAsyncBridge", async: true)
fn hostAsyncValue() -> Int ! {Async}
end

effect AsyncSvc
    fetch(x: Int) -> Int ! {Async}
end

effect Step
    step(n: Int) -> Int
end

handler LiveSvc: AsyncSvc
    fn fetch(x)
        Async.yield()
        x + 10
    end
end

fn innerAsync(x: Int) -> Int ! {Async}
    Async.yield()
    x * 2
end

export fn joinBoundary(target: Fiber<Int>, resumed: Ref<Bool>, cleaned: Ref<Bool>) -> Int ! {Async}
    defer cleaned.set(true)
    v = target.join()
    resumed.set(true)
    v
end

export fn chanRecvBoundary(ch: Channel<Int>, resumed: Ref<Bool>, cleaned: Ref<Bool>) -> Int ! {Async}
    defer cleaned.set(true)
    m = ch.receive()
    resumed.set(true)
    match m with
        Some(v) then v
        None then -1
    end
end

export fn chanForEachBoundary(ch: Channel<Int>, resumed: Ref<Bool>, cleaned: Ref<Bool>) -> Int ! {Async}
    defer cleaned.set(true)
    total = 0
    for v in ch do
        resumed.set(true)
        total = total + v
    end
    total
end

export fn directCallBoundary(resumed: Ref<Bool>, cleaned: Ref<Bool>) -> Int ! {Async}
    defer cleaned.set(true)
    v = innerAsync(21)
    resumed.set(true)
    v
end

export fn indirectCallBoundary(cb: (Int) -> Int ! {Async}, resumed: Ref<Bool>, cleaned: Ref<Bool>) -> Int ! {Async}
    defer cleaned.set(true)
    v = cb(21)
    resumed.set(true)
    v
end

export fn serviceCallBoundary(resumed: Ref<Bool>, cleaned: Ref<Bool>) -> Int ! {Async}
    use handle LiveSvc
    defer cleaned.set(true)
    v = AsyncSvc.fetch(32)
    resumed.set(true)
    v
end

export fn retryBoundary(resumed: Ref<Bool>, cleaned: Ref<Bool>) -> Int ! {Async}
    defer cleaned.set(true)
    v = Async.retry(attempts: 2) do
        Async.yield()
        42
    end
    resumed.set(true)
    v
end

export fn semHoldBoundary(sem: Semaphore, resumed: Ref<Bool>, cleaned: Ref<Bool>) -> Int ! {Async}
    defer cleaned.set(true)
    v = sem.hold do
        Async.yield()
        42
    end
    resumed.set(true)
    v
end

fn cpsStepRecv(ch: Channel<Int>, resumed: Ref<Bool>, cleaned: Ref<Bool>) -> Int ! {Async, Step}
    defer cleaned.set(true)
    base = Step.step(1)
    m = ch.receive()
    resumed.set(true)
    match m with
        Some(v) then base + v
        None then -1
    end
end

export fn externAsyncBoundary(resumed: Ref<Bool>, cleaned: Ref<Bool>) -> Int ! {Async}
    defer cleaned.set(true)
    v = hostAsyncValue()
    resumed.set(true)
    v
end

export fn asyncCpsChanBoundary(ch: Channel<Int>, resumed: Ref<Bool>, cleaned: Ref<Bool>) -> Int ! {Async}
    handle cpsStepRecv(ch, resumed, cleaned) with
        Step.step(n) with resume => resume(n * 10)
    end
end
`;

async function loadCompiledBoundaryModule(compilerBin, tmpDir, repoRoot) {
  const dir = path.join(tmpDir, "compiled_boundary");
  fs.mkdirSync(dir, { recursive: true });
  const expPath = path.join(dir, "boundary.exp");
  fs.writeFileSync(expPath, COMPILED_BOUNDARY_EXP, "utf8");
  execFileSync(compilerBin, ["build", expPath, "--out-dir", dir, "--no-cache"], {
    cwd: repoRoot,
    stdio: ["ignore", "pipe", "pipe"],
  });
  const mjsPath = path.join(dir, "boundary.mjs");
  const raw = fs.readFileSync(mjsPath, "utf8");
  const fnBindings = [
    "joinBoundary",
    "chanRecvBoundary",
    "chanForEachBoundary",
    "directCallBoundary",
    "indirectCallBoundary",
    "serviceCallBoundary",
    "retryBoundary",
    "semHoldBoundary",
    "externAsyncBoundary",
    "asyncCpsChanBoundary",
  ].map((nm) => {
    const m = raw.match(new RegExp(`function (\\$f\\d+_${nm})\\(`));
    if (!m) throw new Error(`Could not find internal JS function for ${nm}`);
    return `${nm}: ${m[1]}`;
  });
  const wrappedPath = path.join(dir, "boundary_harness.mjs");
  fs.writeFileSync(
    wrappedPath,
    `${raw}\nexport const __internal = {\n` +
      `  $FAIL, $CANCEL, $rootFiber, $aSp, $cS, $cNw, $cSd, $cTk, $cCm, $cCl, $sNw, $val, $some,\n` +
      `  ${fnBindings.join(",\n  ")},\n` +
      `};\n`,
    "utf8"
  );
  const mod = await import(`${pathToFileURL(wrappedPath).href}?t=${Date.now()}`);
  return mod.__internal;
}

/**
 * Independent formal-contract semantics oracle for (outerOp, innerOutcome).
 * Derived directly from docs/design/04-concurrency-semantics.md without consulting JS/T0.
 */
function expectedCompositionalOutcome(outerOp, innerOutcome) {
  // Inner outcomes: "success" | "typed_failure" | "defect" | "cancelled_join"
  //                 | "descendant_failure" | "descendant_cancel"
  switch (outerOp) {
    case "scope":
      if (innerOutcome === "success") return "completed";
      if (innerOutcome === "typed_failure" || innerOutcome === "descendant_failure") return "failed";
      if (innerOutcome === "defect") return "defected";
      if (innerOutcome === "cancelled_join") return "cancelled";
      // In plain Async.scope, a child cancelling itself does not cancel the scope body.
      if (innerOutcome === "descendant_cancel") return "completed";
      throw new Error(`unknown innerOutcome: ${innerOutcome}`);
    case "spawn_join":
      if (innerOutcome === "success" || innerOutcome === "descendant_cancel") return "completed";
      if (innerOutcome === "typed_failure" || innerOutcome === "descendant_failure") return "failed";
      if (innerOutcome === "defect") return "defected";
      if (innerOutcome === "cancelled_join") return "cancelled";
      throw new Error(`unknown innerOutcome: ${innerOutcome}`);
    case "all_list":
    case "all_record":
    case "parallel":
      if (innerOutcome === "success") return "completed";
      if (innerOutcome === "typed_failure" || innerOutcome === "descendant_failure") return "failed";
      if (innerOutcome === "defect") return "defected";
      if (innerOutcome === "cancelled_join" || innerOutcome === "descendant_cancel") return "cancelled";
      throw new Error(`unknown innerOutcome: ${innerOutcome}`);
    case "race_single":
      if (innerOutcome === "success") return "completed";
      if (innerOutcome === "typed_failure" || innerOutcome === "descendant_failure") return "failed";
      if (innerOutcome === "defect") return "defected";
      if (innerOutcome === "cancelled_join" || innerOutcome === "descendant_cancel") return "cancelled";
      throw new Error(`unknown innerOutcome: ${innerOutcome}`);
    case "timeout":
      if (innerOutcome === "success" || innerOutcome === "descendant_cancel") return "completed";
      if (innerOutcome === "typed_failure" || innerOutcome === "descendant_failure") return "failed";
      if (innerOutcome === "defect") return "defected";
      if (innerOutcome === "cancelled_join") return "cancelled";
      throw new Error(`unknown innerOutcome: ${innerOutcome}`);
    case "retry":
      // Retry retries typed_failure / descendant_failure up to attempts, then surfaces failed.
      if (innerOutcome === "success" || innerOutcome === "descendant_cancel") return "completed";
      if (innerOutcome === "typed_failure" || innerOutcome === "descendant_failure") return "failed";
      if (innerOutcome === "defect") return "defected";
      if (innerOutcome === "cancelled_join") return "cancelled";
      throw new Error(`unknown innerOutcome: ${innerOutcome}`);
    case "semaphore_hold":
      if (innerOutcome === "success" || innerOutcome === "descendant_cancel") return "completed";
      if (innerOutcome === "typed_failure" || innerOutcome === "descendant_failure") return "failed";
      if (innerOutcome === "defect") return "defected";
      if (innerOutcome === "cancelled_join") return "cancelled";
      throw new Error(`unknown innerOutcome: ${innerOutcome}`);
    default:
      throw new Error(`unknown outerOp: ${outerOp}`);
  }
}

export async function runCompositionalAudit(rt, opts = {}) {
  const {
    $FAIL: FAIL,
    $CANCEL: CANCEL,
    $rootFiber,
    $aSc,
    $aSp,
    $aCn,
    $aJn,
    $aAl,
    $aAr,
    $aPr,
    $aRc,
    $aRt,
    $aTo,
    $aSl,
    $sNw,
    $sHd,
    $cNw,
    $cSd,
    $cTk,
    $cCm,
    $cRv,
    $cCl,
    $cS,
    $cF,
    $val,
    $makeVClock,
  } = rt;

  const tests = [];
  function test(name, fn) {
    tests.push([name, fn]);
  }

  async function cancelledTarget(root) {
    const target = $aSp(root, (c) => $aSl(c, 100));
    $aCn(target);
    await target.p;
    return target;
  }

  // C07: Async.parallel must never return incomplete typed arrays when a worker cancels.
  test("C07_parallel_cancelled_worker_type_soundness", async () => {
    const root = $rootFiber();
    const target = await cancelledTarget(root);
    let siblingCleaned = false;
    const value = await $aPr(root, [1, 2, 3], 2, async (c, x) => {
      if (x === 1) return $aJn(c, target);
      try {
        const sr = await $aSl(c, 100);
        if (sr === FAIL) return FAIL;
        return x * 2;
      } finally {
        siblingCleaned = true;
      }
    });
    assert.equal(value, FAIL, "Parallel returned an incomplete result");
    assert.equal(root.errK, CANCEL);
    assert.equal(siblingCleaned, true, "Sibling worker cleanup must run");
    assert.equal(root.scope.c.size, 0);
  });

  // C08: Async.all (list & record) must preserve cancellation cause (never errK === 0).
  test("C08_all_preserves_cancellation_cause", async () => {
    const root = $rootFiber();
    const target = await cancelledTarget(root);
    const listVal = await $aAl(root, [(c) => $aJn(c, target), async () => 2]);
    assert.equal(listVal, FAIL);
    assert.equal(root.errK, CANCEL);

    const root2 = $rootFiber();
    const target2 = await cancelledTarget(root2);
    const recVal = await $aAr(root2, { a: (c) => $aJn(c, target2), b: async () => 2 });
    assert.equal(recVal, FAIL);
    assert.equal(root2.errK, CANCEL);
  });

  // C09: Fail-fast cancellation — cancelled branch immediately cancels siblings at t = 0.
  test("C09_all_and_parallel_cancelled_branch_cancels_siblings", async () => {
    const root = $rootFiber();
    const target = await cancelledTarget(root);
    const clock = $makeVClock();
    const caller = $rootFiber(clock);
    let sibCleaned = false;
    const value = await $aAl(caller, [
      (c) => $aJn(c, target),
      async (c) => {
        try {
          return await $aSl(c, 100);
        } finally {
          sibCleaned = true;
        }
      },
    ]);
    assert.equal(value, FAIL);
    assert.equal(clock.now(), 0, "Cancelled branch allowed sibling to continue");
    assert.equal(caller.errK, CANCEL);
    assert.equal(sibCleaned, true);

    // Same fail-fast check for Async.parallel on virtual clock:
    const clock2 = $makeVClock();
    const caller2 = $rootFiber(clock2);
    const pVal = await $aPr(caller2, [1, 2], 2, async (c, x) =>
      x === 1 ? $aJn(c, target) : $aSl(c, 100)
    );
    assert.equal(pVal, FAIL);
    assert.equal(clock2.now(), 0, "Parallel cancelled worker allowed sibling to continue");
    assert.equal(caller2.errK, CANCEL);
  });

  // C10: Non-empty race where every branch cancels returns Cancelled (never Panic);
  // empty race still panics; mixed [cancelled, success] still returns success.
  test("C10_race_all_branches_cancelled", async () => {
    const root = $rootFiber();
    const target = await cancelledTarget(root);
    const value = await $aRc(root, [(c) => $aJn(c, target), (c) => $aJn(c, target)]);
    assert.equal(value, FAIL);
    assert.equal(root.errK, CANCEL);

    const root2 = $rootFiber();
    const mixed = await $aRc(root2, [(c) => $aJn(c, target), async () => 99]);
    assert.equal(mixed, 99);
    assert.equal(root2.errK, 0);

    const root3 = $rootFiber();
    await assert.rejects(() => $aRc(root3, []), (e) => e?.$defect === "Panic");
  });

  // C11: Retry must not return success when cancelled after callback settlement,
  // and must not retry a cancelled join.
  test("C11_retry_cancel_after_callback_settlement", async () => {
    const caller = $rootFiber();
    const pending = $aRt(caller, 1, async () => 42);
    $cS(caller.scope);
    assert.equal(await pending, FAIL);
    assert.equal(caller.errK, CANCEL);

    const caller2 = $rootFiber();
    const target = await cancelledTarget(caller2);
    let tries = 0;
    const r2 = await $aRt(caller2, 3, async (c) => {
      tries += 1;
      return $aJn(c, target);
    });
    assert.equal(r2, FAIL);
    assert.equal(caller2.errK, CANCEL);
    assert.equal(tries, 1, "Retry must not retry Cancelled");
  });

  // C12: Semaphore.hold must propagate cancellation after callback settlement
  // while strictly conserving permits.
  test("C12_semaphore_cancel_after_callback_settlement", async () => {
    const caller = $rootFiber();
    const semaphore = $sNw(1);
    const pending = $sHd(caller, semaphore, async () => 42);
    $cS(caller.scope);
    assert.equal(await pending, FAIL);
    assert.equal(caller.errK, CANCEL);
    assert.equal(semaphore.p, 1);
    assert.equal(semaphore.q.size, 0);
  });

  // C14 protocol test: reservation ($cTk) + continuation commit ($cCm) across microtasks
  // + combined C14 & C05 (closed channel rollback preserves message & terminal EOF).
  test("C14_channel_reservation_commit_protocol_and_closed_eof", async () => {
    const ch = $cNw();
    const receiver = $rootFiber();
    const sender = $rootFiber();
    $cSd(sender, ch, 42);
    let resumed = false;
    const pending = (async () => {
      const value = $cCm(receiver, await $cTk(receiver, ch));
      if (value === FAIL) return FAIL;
      resumed = true;
      return value;
    })();
    queueMicrotask(() => {
      $cS(receiver.scope);
    });
    assert.equal(await pending, FAIL);
    assert.equal(receiver.errK, CANCEL);
    assert.equal(resumed, false);
    assert.equal($val(await $cRv(sender, ch)), 42);
    assert.equal(ch.p.size, 0);

    // Combined C14 + C05: close while ticket reserved, cancel via queueMicrotask before $cCm!
    const ch2 = $cNw();
    const r1 = $rootFiber();
    const r2 = $rootFiber();
    $cSd(sender, ch2, 77);
    const p1 = (async () => $cCm(r1, await $cTk(r1, ch2)))();
    $cCl(ch2);
    const p2 = (async () => $cCm(r2, await $cTk(r2, ch2)))();
    queueMicrotask(() => {
      $cS(r1.scope);
    });
    assert.equal(await p1, FAIL);
    assert.equal(r1.errK, CANCEL);
    assert.equal($val(await p2), 77);
    assert.equal(await $cRv(r2, ch2), undefined);
    assert.equal(await $cRv(r2, ch2), undefined);
    assert.equal(ch2.p.size, 0);
  });

  // C15: Strict FIFO admission for blocked senders across cap = 0, 1, 2 + starvation resistance.
  test("C15_channel_blocked_sender_fifo_admission_and_fairness", async () => {
    for (const cap of [0, 1, 2]) {
      const channel = $cNw(cap);
      const s = Array.from({ length: 5 }, () => $rootFiber());
      const r1 = $rootFiber();
      const r2 = $rootFiber();

      const sendPs = [];
      for (let i = 0; i < cap + 1; i += 1) {
        sendPs.push(Promise.resolve($cSd(s[i], channel, i + 1)));
      }
      // Now cap items are buffered and sender[cap] is blocked in channel.w.
      const first = $cRv(r1, channel);
      const second = $cRv(r2, channel);
      // Newly arriving senders must NOT bypass blocked sender[cap]!
      const later1 = Promise.resolve($cSd(s[cap + 1], channel, cap + 2));
      const later2 = Promise.resolve($cSd(s[cap + 2], channel, cap + 3));

      const received = [$val(await first), $val(await second)];
      for (let i = 2; i < cap + 3; i += 1) {
        received.push($val(await $cRv(s[0], channel)));
      }
      await Promise.all([...sendPs, later1, later2]);
      const expected = Array.from({ length: cap + 3 }, (_, i) => i + 1);
      assert.deepEqual(received, expected, `cap=${cap}: sender FIFO violated`);
      assert.equal(channel.p.size, 0);
      assert.equal(channel.w.size, 0);
      assert.equal(channel.r.size, 0);
    }

    // Continuous arriving senders cannot starve an older blocked sender:
    const ch = $cNw(1);
    const s1 = $rootFiber();
    const s2 = $rootFiber();
    const r = $rootFiber();
    $cSd(s1, ch, 1);
    const oldBlocked = Promise.resolve($cSd(s2, ch, 2));
    const got = [];
    for (let k = 3; k <= 8; k += 1) {
      const recvP = $cRv(r, ch);
      const newcomer = Promise.resolve($cSd($rootFiber(), ch, k));
      got.push($val(await recvP));
      // Drain only after loop; newcomer queues strictly behind older senders.
      void newcomer;
    }
    got.push($val(await $cRv(r, ch)));
    got.push($val(await $cRv(r, ch)));
    await oldBlocked;
    assert.deepEqual(got, [1, 2, 3, 4, 5, 6, 7, 8]);
  });

  // C13 & C14 REAL COMPILER-GENERATED .exp CONTINUATION-BOUNDARY SUITE!
  if (opts.compilerBin && opts.tmpDir && opts.repoRoot) {
    test("C13_C14_compiled_exp_continuation_boundaries", async () => {
      const m = await loadCompiledBoundaryModule(opts.compilerBin, opts.tmpDir, opts.repoRoot);
      const recvOne = async (f, ch) => m.$cCm(f, await m.$cTk(f, ch));

      // 1. Compiled Fiber.join() on already-completed target with microtask cancel between
      // helper settlement and application continuation resumption (C13):
      {
        const root = m.$rootFiber(null);
        const joiner = m.$rootFiber(null);
        const target = m.$aSp(root, async () => 42n);
        await target.p;
        const resumed = { v: false };
        const cleaned = { v: false };
        const pending = m.joinBoundary(joiner, target, resumed, cleaned);
        queueMicrotask(() => m.$cS(joiner.scope));
        assert.equal(await pending, m.$FAIL);
        assert.equal(joiner.errK, m.$CANCEL);
        assert.equal(resumed.v, false, "Compiled join() resumed user code after cancellation");
        assert.equal(cleaned.v, true, "Compiled join() must run lexical defer cleanup");
      }

      // 2. Compiled ch.receive() with microtask cancel before user continuation (C14):
      {
        const ch = m.$cNw();
        const receiver = m.$rootFiber(null);
        const sender = m.$rootFiber(null);
        m.$cSd(sender, ch, 42n);
        const resumed = { v: false };
        const cleaned = { v: false };
        const pending = m.chanRecvBoundary(receiver, ch, resumed, cleaned);
        queueMicrotask(() => m.$cS(receiver.scope));
        assert.equal(await pending, m.$FAIL);
        assert.equal(receiver.errK, m.$CANCEL);
        assert.equal(resumed.v, false, "Compiled ch.receive() resumed user code after cancellation");
        assert.equal(cleaned.v, true, "Compiled ch.receive() must run lexical defer cleanup");
        assert.equal(m.$val(await recvOne(sender, ch)), 42n, "Compiled ch.receive() lost message!");
      }

      // 3. Compiled `for v in ch do ... end` with microtask cancel before loop body (C14):
      {
        const ch = m.$cNw();
        const receiver = m.$rootFiber(null);
        const sender = m.$rootFiber(null);
        m.$cSd(sender, ch, 99n);
        const resumed = { v: false };
        const cleaned = { v: false };
        const pending = m.chanForEachBoundary(receiver, ch, resumed, cleaned);
        queueMicrotask(() => m.$cS(receiver.scope));
        assert.equal(await pending, m.$FAIL);
        assert.equal(receiver.errK, m.$CANCEL);
        assert.equal(resumed.v, false, "Compiled for-in-channel resumed body after cancellation");
        assert.equal(cleaned.v, true);
        assert.equal(m.$val(await recvOne(sender, ch)), 99n, "Compiled for-in-channel lost message!");
      }

      // 4. Compiled direct async call, indirect async call, service handler call, retry, sem.hold:
      for (const [label, invoke] of [
        ["directCall", (f, r, c) => m.directCallBoundary(f, r, c)],
        [
          "indirectCall",
          (f, r, c) => m.indirectCallBoundary(f, async (_f, x) => { await 0; return x; }, r, c),
        ],
        ["serviceCall", (f, r, c) => m.serviceCallBoundary(f, r, c)],
        ["retry", (f, r, c) => m.retryBoundary(f, r, c)],
        ["semHold", (f, r, c) => m.semHoldBoundary(f, m.$sNw(1), r, c)],
        [
          "externAsync",
          (f, r, c) => {
            globalThis.__expTestAsyncBridge = async () => {
              await 0;
              return 42n;
            };
            return m.externAsyncBoundary(f, r, c);
          },
        ],
      ]) {
        const caller = m.$rootFiber(null);
        const resumed = { v: false };
        const cleaned = { v: false };
        const pending = invoke(caller, resumed, cleaned);
        queueMicrotask(() => m.$cS(caller.scope));
        assert.equal(await pending, m.$FAIL, `${label}: expected FAIL`);
        assert.equal(caller.errK, m.$CANCEL, `${label}: expected CANCEL`);
        assert.equal(resumed.v, false, `${label}: resumed user code after cancellation`);
        assert.equal(cleaned.v, true, `${label}: defer cleanup did not run`);
      }

      // 5. Compiled Async_Cps (continuation handler + Channel.receive) (C13 + C14):
      {
        const ch = m.$cNw();
        const receiver = m.$rootFiber(null);
        const sender = m.$rootFiber(null);
        m.$cSd(sender, ch, 55n);
        const resumed = { v: false };
        const cleaned = { v: false };
        const pending = m.asyncCpsChanBoundary(receiver, ch, resumed, cleaned);
        queueMicrotask(() => m.$cS(receiver.scope));
        assert.equal(await pending, m.$FAIL);
        assert.equal(receiver.errK, m.$CANCEL);
        assert.equal(resumed.v, false, "Async_Cps channel receive resumed after cancel");
        assert.equal(cleaned.v, true, "Async_Cps defer cleanup must unwind");
        assert.equal(m.$val(await recvOne(sender, ch)), 55n, "Async_Cps channel receive lost message!");
      }
    });

    // Round 4 (C16, C17, C18, C19): compiled end-to-end regressions across JS and T0.
    test("C16_C17_C18_C19_round4_compiled_regressions", async () => {
      const r4Dir = path.join(opts.tmpDir, "round4_regressions");
      fs.mkdirSync(r4Dir, { recursive: true });

      // C18 runtime-level: body cleanup defect > earlier child typed failure;
      // body typed failure > earlier child defect; child failure > clean body cancellation.
      {
        const root = $rootFiber();
        let caught = null;
        try {
          await $aSc(root, async (sf) => {
            $aSp(sf, async (c) => {
              await $aSl(c, 1);
              c.errK = 9;
              c.errV = "child-failure";
              return FAIL;
            });
            try {
              return await $aSl(sf, 50);
            } finally {
              throw { $defect: "Panic", message: "body-cleanup-defect" };
            }
          });
        } catch (e) {
          caught = e;
        }
        assert.ok(caught && caught.$defect === "Panic" && caught.message === "body-cleanup-defect");
        assert.equal(root.scope.c.size, 0);
      }
      {
        const root = $rootFiber();
        const res = await $aSc(root, async (sf) => {
          $aSp(sf, async (c) => {
            await $aSl(c, 1);
            throw new Error("child-defect");
          });
          await $aSl(sf, 50);
          sf.errK = 11;
          sf.errV = "body-typed-failure";
          return FAIL;
        });
        assert.equal(res, FAIL);
        assert.equal(root.errK, 11);
        assert.equal(root.errV, "body-typed-failure");
      }

      // C18 compiled JS AND T0 parity: body cleanup defect must beat earlier child failure.
      {
        const c18Dir = path.join(r4Dir, "c18");
        const c18Out = path.join(c18Dir, "out");
        fs.mkdirSync(c18Dir, { recursive: true });
        const c18Exp = path.join(c18Dir, "c18.exp");
        fs.writeFileSync(
          c18Exp,
          `enum Err\n    ChildFail(msg: String)\nend\n\n` +
            `fn run()\n    Async.scope do\n        Async.spawn do\n` +
            `            Async.yield()\n            fail(ChildFail("child-failure"))\n` +
            `        end\n        defer panic("body-cleanup-defect")\n` +
            `        Async.sleep(50.ms())\n        1\n    end\nend\n\n` +
            `export fn main()\n    res = handle run() with\n` +
            `        fail(ChildFail(e)) =>\n            print("caught:{e}")\n            0\n` +
            `    end\n    print(res)\nend\n`,
          "utf8"
        );
        execFileSync(opts.compilerBin, ["build", c18Exp, "--out-dir", c18Out, "--no-cache"], {
          cwd: opts.repoRoot,
          stdio: ["ignore", "pipe", "pipe"],
        });
        const mod = await import(`${pathToFileURL(path.join(c18Out, "c18.mjs")).href}?t=${Date.now()}`);
        let jsCaught = null;
        try {
          await mod.main();
        } catch (e) {
          jsCaught = e;
        }
        assert.ok(
          jsCaught && jsCaught.$defect === "panic" && jsCaught.message === "body-cleanup-defect",
          `C18 JS expected body-cleanup-defect, got ${JSON.stringify(jsCaught)}`
        );
        const t0 = spawnSync(opts.compilerBin, ["eval", c18Exp], {
          cwd: opts.repoRoot,
          encoding: "utf8",
          timeout: 10000,
        });
        assert.notEqual(t0.status, 0, "C18 T0 must exit non-zero on body cleanup defect");
        assert.ok(
          t0.stderr.includes("body-cleanup-defect") && !t0.stdout.includes("caught:child-failure"),
          `C18 T0 expected body-cleanup-defect, got stdout=${t0.stdout} stderr=${t0.stderr}`
        );
      }

      // C19 compiled: direct + CPS cancelled async extern rejection -> Cancelled;
      // uncancelled CPS rejection -> typed error; cancelled CPS resolution -> Cancelled.
      {
        const c19Dir = path.join(r4Dir, "c19");
        const c19Out = path.join(c19Dir, "out");
        fs.mkdirSync(c19Dir, { recursive: true });
        const helperSrc =
          `export function rejectLater(ms) {\n` +
          `  return new Promise((_, reject) => setTimeout(() => reject(new Error("boom")), Number(ms)));\n` +
          `}\n` +
          `export function resolveLater(ms) {\n` +
          `  return new Promise((resolve) => setTimeout(() => resolve(7), Number(ms)));\n` +
          `}\n`;
        fs.writeFileSync(path.join(c19Dir, "helper.mjs"), helperSrc, "utf8");
        const c19Exp = path.join(c19Dir, "c19.exp");
        fs.writeFileSync(
          c19Exp,
          `enum ExtErr\n    Boom(message: String)\nend\n\n` +
            `#extern(js, module: "./helper.mjs", name: "rejectLater", async: true, throws: ExtErr)\n` +
            `fn reject_later(ms: Int) -> Int ! {Async, Fail<ExtErr>}\nend\n\n` +
            `#extern(js, module: "./helper.mjs", name: "resolveLater", async: true, throws: ExtErr)\n` +
            `fn resolve_later(ms: Int) -> Int ! {Async, Fail<ExtErr>}\nend\n\n` +
            `effect Step\n    step(x: Int) -> Int\nend\n\n` +
            `fn statusLabel(s: FiberStatus) -> String\n    match s with\n` +
            `        Running then "Running"\n        Completed then "Completed"\n` +
            `        Cancelled then "Cancelled"\n        Failed then "Failed"\n    end\nend\n\n` +
            `fn cpsReject(ms: Int)\n    handle\n        _ = Step.step(1)\n        reject_later(ms)\n` +
            `    with\n        Step.step(x) with resume => resume(x)\n    end\nend\n\n` +
            `fn cpsResolve(ms: Int)\n    handle\n        _ = Step.step(1)\n        resolve_later(ms)\n` +
            `    with\n        Step.step(x) with resume => resume(x)\n    end\nend\n\n` +
            `export fn runC19() -> String ! {Async}\n` +
            `    caughtDirect = Ref.new(false)\n    caughtCps = Ref.new(false)\n` +
            `    f1 = Async.scope do\n        f = Async.spawn do\n` +
            `            handle reject_later(35) with\n                fail(Boom(_)) =>\n` +
            `                    caughtDirect.set(true)\n                    -1\n            end\n` +
            `        end\n        Async.sleep(10.ms())\n        f.cancel()\n        f\n    end\n` +
            `    f2 = Async.scope do\n        f = Async.spawn do\n` +
            `            handle cpsReject(35) with\n                fail(Boom(_)) =>\n` +
            `                    caughtCps.set(true)\n                    -1\n            end\n` +
            `        end\n        Async.sleep(10.ms())\n        f.cancel()\n        f\n    end\n` +
            `    r3 = handle cpsReject(10) with\n        fail(Boom(msg)) => "caught:{msg}"\n` +
            `        value(_) => "ok"\n    end\n` +
            `    f4 = Async.scope do\n        f = Async.spawn do\n` +
            `            handle cpsResolve(35) with\n                fail(Boom(_)) => -1\n            end\n` +
            `        end\n        Async.sleep(10.ms())\n        f.cancel()\n        f\n    end\n` +
            `    "{statusLabel(f1.status())}:{caughtDirect.get()}:{statusLabel(f2.status())}:{caughtCps.get()}:{r3}:{statusLabel(f4.status())}"\nend\n`,
          "utf8"
        );
        execFileSync(opts.compilerBin, ["build", c19Exp, "--out-dir", c19Out, "--no-cache"], {
          cwd: opts.repoRoot,
          stdio: ["ignore", "pipe", "pipe"],
        });
        fs.writeFileSync(path.join(c19Out, "helper.mjs"), helperSrc, "utf8");
        const mod = await import(`${pathToFileURL(path.join(c19Out, "c19.mjs")).href}?t=${Date.now()}`);
        const out = await mod.runC19();
        assert.equal(out, "Cancelled:false:Cancelled:false:caught:boom:Cancelled");
      }
    });
  }

  // Cartesian Compositional Matrix (Section 15):
  // Outer operation x Inner outcome verified against independent formal semantics oracle.
  test("compositional_cartesian_matrix_against_oracle", async () => {
    const outerOps = [
      "scope",
      "spawn_join",
      "all_list",
      "all_record",
      "parallel",
      "race_single",
      "timeout",
      "retry",
      "semaphore_hold",
    ];
    const innerOutcomes = [
      "success",
      "typed_failure",
      "defect",
      "cancelled_join",
      "descendant_failure",
      "descendant_cancel",
    ];

    let cells = 0;
    for (const outerOp of outerOps) {
      for (const innerOutcome of innerOutcomes) {
        cells += 1;
        const root = $rootFiber($makeVClock());
        const cancelledFib = await cancelledTarget(root);
        const sem = $sNw(1);

        const runInner = async (c) => {
          switch (innerOutcome) {
            case "success":
              return 42;
            case "typed_failure":
              c.errK = 7;
              c.errV = "boom";
              return FAIL;
            case "defect":
              throw new Error("matrix_defect");
            case "cancelled_join":
              return $aJn(c, cancelledFib);
            case "descendant_failure":
              return await $aSc(c, async (s) => {
                $aSp(s, async (child) => {
                  child.errK = 7;
                  child.errV = "desc_boom";
                  return FAIL;
                });
                return await $aSl(s, 50);
              });
            case "descendant_cancel": {
              const child = $aSp(c, (k) => $aSl(k, 50));
              $aCn(child);
              await child.p;
              return 42;
            }
          }
        };

        let actualKind = "completed";
        let actualVal;
        let caughtErr = null;
        try {
          switch (outerOp) {
            case "scope":
              actualVal = await $aSc(root, runInner);
              break;
            case "spawn_join":
              actualVal = await $aSc(root, async (s) => {
                const fib = $aSp(s, runInner);
                return $aJn(s, fib);
              });
              break;
            case "all_list":
              actualVal = await $aAl(
                root,
                innerOutcome === "descendant_cancel"
                  ? [(c) => $aJn(c, cancelledFib), async () => 1]
                  : [runInner, async () => 1]
              );
              break;
            case "all_record":
              actualVal = await $aAr(
                root,
                innerOutcome === "descendant_cancel"
                  ? { a: (c) => $aJn(c, cancelledFib), b: async () => 1 }
                  : { a: runInner, b: async () => 1 }
              );
              break;
            case "parallel":
              actualVal = await $aPr(root, [1, 2], 2, async (c, x) => {
                if (x === 1) {
                  return innerOutcome === "descendant_cancel" ? $aJn(c, cancelledFib) : runInner(c);
                }
                return 10;
              });
              break;
            case "race_single":
              actualVal = await $aRc(root, [
                innerOutcome === "descendant_cancel" ? (c) => $aJn(c, cancelledFib) : runInner,
              ]);
              break;
            case "timeout":
              actualVal = await $aTo(root, 500, runInner);
              break;
            case "retry":
              actualVal = await $aRt(root, 2, runInner);
              break;
            case "semaphore_hold":
              actualVal = await $sHd(root, sem, runInner);
              break;
          }
          if (actualVal === FAIL) {
            assert.notEqual(
              root.errK,
              0,
              `(${outerOp}, ${innerOutcome}): unclassified FAIL with errK=0`
            );
            actualKind = root.errK === CANCEL ? "cancelled" : "failed";
          }
        } catch (e) {
          actualKind = "defected";
          caughtErr = e;
        }

        const expected = expectedCompositionalOutcome(outerOp, innerOutcome);
        assert.equal(
          actualKind,
          expected,
          `(${outerOp}, ${innerOutcome}): expected ${expected}, got ${actualKind} (errK=${root.errK}, err=${caughtErr})`
        );

        // Separate typed completeness invariant:
        if (actualKind === "completed") {
          if (outerOp === "all_list" || outerOp === "parallel") {
            assert.ok(Array.isArray(actualVal));
            for (let i = 0; i < actualVal.length; i += 1) {
              assert.ok(i in actualVal, `(${outerOp}, ${innerOutcome}): sparse array hole at ${i}`);
              assert.notEqual(actualVal[i], undefined);
              assert.notEqual(actualVal[i], FAIL);
            }
          } else if (outerOp === "all_record") {
            assert.equal(actualVal.a, 42);
            assert.equal(actualVal.b, 1);
          } else if (outerOp === "timeout") {
            assert.equal($val(actualVal), 42);
          } else {
            assert.equal(actualVal, 42);
          }
        }

        // Separate permit conservation & zero-leak invariants:
        assert.equal(sem.p, 1, `(${outerOp}, ${innerOutcome}): semaphore permit leaked`);
        assert.equal(sem.q.size, 0, `(${outerOp}, ${innerOutcome}): semaphore waiter leaked`);
        assert.equal(root.scope.c.size, 0, `(${outerOp}, ${innerOutcome}): active child leaked`);
      }
    }
    assert.equal(cells, outerOps.length * innerOutcomes.length);
  });

  // Cancellation timing matrix across multiple microtask boundaries:
  test("cancellation_timing_matrix_multi_microtask", async () => {
    // 1. Before invocation across combinators:
    for (const invoke of [
      (f) => $aAl(f, [async () => 1]),
      (f) => $aPr(f, [1, 2], 2, async (_, x) => x),
      (f) => $aRc(f, [async () => 1]),
      (f) => $aRt(f, 2, async () => 1),
      (f) => $aTo(f, 50, async () => 1),
      (f) => $sHd(f, $sNw(1), async () => 1),
    ]) {
      const f = $rootFiber();
      $cS(f.scope);
      assert.equal(await invoke(f), FAIL);
      assert.equal(f.errK, CANCEL);
    }

    // 2. Semaphore permit handoff cancelled after reservation (between w.r(1) and f2 resuming):
    {
      const sem = $sNw(1);
      const f1 = $rootFiber();
      const f2 = $rootFiber();
      let releaseF1;
      let f2Ran = false;
      const p1 = $sHd(f1, sem, async () => {
        await new Promise((r) => {
          releaseF1 = r;
        });
        return 1;
      });
      const p2 = $sHd(f2, sem, async () => {
        f2Ran = true;
        return 2;
      });
      assert.equal(sem.q.size, 1);
      // Schedule cancellation on the exact microtask right after f1's finally hands off w.r(1):
      releaseF1();
      queueMicrotask(() => {
        $cS(f2.scope);
      });
      assert.equal(await p1, 1);
      assert.equal(await p2, FAIL);
      assert.equal(f2.errK, CANCEL);
      assert.equal(f2Ran, false);
      assert.equal(sem.p, 1, "Permit lost when reserved handoff was cancelled");
      assert.equal(sem.q.size, 0);
    }

    // 3. Cancellation during scope exit / descendant cleanup:
    {
      const root = $rootFiber();
      let cleaned = false;
      const res = await $aSc(root, async (s) => {
        $aSp(s, async (c) => {
          try {
            return await $aSl(c, 50);
          } finally {
            $cS(root.scope);
            cleaned = true;
          }
        });
        $cS(s.scope);
        return 42;
      });
      assert.equal(cleaned, true);
      assert.equal(res, FAIL);
      assert.equal(root.errK, CANCEL);
      assert.equal(root.scope.c.size, 0);
    }
  });

  const failures = [];
  const passed = [];
  for (const [name, fn] of tests) {
    let timer;
    try {
      await Promise.race([
        fn(),
        new Promise((_, reject) => {
          timer = setTimeout(() => {
            reject(new Error(`Watchdog timeout: ${name}`));
          }, 3000);
        }),
      ]);
      passed.push(name);
    } catch (error) {
      failures.push(new Error(`${name}: ${error?.message ?? error}`, { cause: error }));
    } finally {
      clearTimeout(timer);
    }
  }
  if (failures.length) {
    throw new AggregateError(
      failures,
      `${failures.length} compositional audit failures:\n` +
        failures.map((e) => `  - ${e.message}`).join("\n")
    );
  }
  return passed;
}
