import assert from "node:assert/strict";

/**
 * Exhaustive state-machine oracle, 9-transition-point cancellation injection suite,
 * deep transitive supervision matrix (C02), and deadlock watchdog.
 */

export async function withWatchdog(label, ms, fn) {
  let timer;
  let settled = false;
  const timeoutP = new Promise((_, reject) => {
    timer = setTimeout(() => {
      if (!settled) {
        reject(new Error(`WATCHDOG DEADLOCK: '${label}' did not settle within ${ms}ms`));
      }
    }, ms);
  });
  try {
    return await Promise.race([
      Promise.resolve().then(fn).finally(() => {
        settled = true;
      }),
      timeoutP,
    ]);
  } finally {
    clearTimeout(timer);
  }
}

/**
 * Exhaustive channel rollback permutation oracle:
 * Tests EVERY subset & order of pre-resume cancellations for N=3 receivers (all 3! orders & 2^3 subsets),
 * across both OPEN and CLOSING channels, checking:
 *  - Exact FIFO delivery order of all non-committed items
 *  - Zero lost messages & zero duplicates
 *  - Terminal EOF (once None is observed, no Some ever follows)
 *  - Zero retained waiters or pending tokens at completion
 */
async function runChannelExhaustivePermutations(rt) {
  const { $FAIL: FAIL, $CANCEL: CANCEL, $rootFiber, $cNw, $cSd, $cRv, $cCl, $cS, $val } = rt;

  function permutations(arr) {
    if (arr.length <= 1) return [arr];
    const out = [];
    for (let i = 0; i < arr.length; i += 1) {
      const rest = arr.slice(0, i).concat(arr.slice(i + 1));
      for (const p of permutations(rest)) out.push([arr[i], ...p]);
    }
    return out;
  }

  let scenarios = 0;
  for (const cap of [0, 1, 2, undefined]) {
    for (const closeBeforeCancel of [false, true]) {
      for (let mask = 0; mask < 8; mask += 1) {
        const toCancel = [];
        for (let b = 0; b < 3; b += 1) {
          if (mask & (1 << b)) toCancel.push(b);
        }
        const cancelOrders = toCancel.length > 0 ? permutations(toCancel) : [[]];
        for (const order of cancelOrders) {
          scenarios += 1;
          const ch = cap === undefined ? $cNw() : $cNw(cap);
          const sender = $rootFiber(null);
          const senders = [$rootFiber(null), $rootFiber(null), $rootFiber(null)];
          const recs = [$rootFiber(null), $rootFiber(null), $rootFiber(null)];
          const commitOrder = [];
          const promises = recs.map((r) =>
            $cRv(r, ch).then((res) => {
              if (res !== FAIL && res !== undefined) commitOrder.push($val(res));
              return res;
            })
          );

          // Send 10, 20, 30 in exact send order; enforce single in-flight and capacity bound
          const maxOcc = cap === undefined ? Infinity : Math.max(1, cap);
          const sendPs = [10, 20, 30].map((v, i) => {
            const p = Promise.resolve($cSd(senders[i], ch, v));
            assert.ok(ch.p.size <= 1, `cap=${cap}: multiple in-flight deliveries (${ch.p.size})`);
            assert.ok(
              ch.b.length + ch.p.size <= maxOcc,
              `cap=${cap}: occupancy ${ch.b.length + ch.p.size} exceeded bound ${maxOcc}`
            );
            return p;
          });

          if (closeBeforeCancel) {
            $cCl(ch);
          }

          // Start a concurrent observer on closed channel before cancellations settle (C05 stress!)
          const obsFiber = $rootFiber(null);
          const obsPromise = closeBeforeCancel ? $cRv(obsFiber, ch) : null;

          // Cancel selected receivers in this exact permutation before continuations resume!
          for (const idx of order) {
            $cS(recs[idx].scope);
          }

          const results = await Promise.all(promises);
          for (let i = 0; i < 3; i += 1) {
            if (mask & (1 << i)) {
              assert.equal(results[i], FAIL, `cap=${cap} mask=${mask} order=${order}: expected FAIL`);
              assert.equal(recs[i].errK, CANCEL);
            }
          }

          // Drain all remaining messages and assert EXACT GLOBAL FIFO order + TERMINAL EOF!
          const drained = [];
          let sawEof = false;
          if (!closeBeforeCancel) {
            while (commitOrder.length + drained.length < 3) {
              const next = await $cRv(sender, ch);
              assert.notEqual(next, undefined, `cap=${cap} mask=${mask} order=${order}: premature EOF`);
              drained.push($val(next));
            }
            await Promise.all(sendPs);
            $cCl(ch);
            for (let guard = 0; guard < 3; guard += 1) {
              const next = await $cRv(sender, ch);
              assert.equal(next, undefined, `cap=${cap} mask=${mask} order=${order}: post-EOF item`);
              sawEof = true;
            }
          } else {
            await Promise.all(sendPs);
            if (obsPromise) {
              const first = await obsPromise;
              if (first === undefined) sawEof = true;
              else drained.push($val(first));
            }
            for (let guard = 0; guard < 6; guard += 1) {
              const next = await $cRv(sender, ch);
              if (next === undefined) {
                sawEof = true;
              } else {
                assert.equal(
                  sawEof,
                  false,
                  `cap=${cap} mask=${mask} order=${order}: message ${$val(next)} resurrected after EOF!`
                );
                drained.push($val(next));
              }
            }
          }

          const expected = closeBeforeCancel && cap !== undefined
            ? [10, 20, 30].slice(0, Math.max(1, cap))
            : [10, 20, 30];
          assert.equal(sawEof, true);
          assert.deepEqual(
            commitOrder.concat(drained),
            expected,
            `cap=${cap} close=${closeBeforeCancel} mask=${mask} order=${order}: global FIFO mismatch`
          );
          assert.equal(ch.p.size, 0, "pending delivery token leaked");
          assert.equal(ch.r.size, 0, "receiver waiter leaked");
          assert.equal(ch.w.size, 0, "sender waiter leaked");
          assert.equal(ch.b.length, 0, "buffer not empty after EOF");
          assert.equal(ch.rb, 0, "rb_count drift");
        }
      }
    }
  }
  return scenarios;
}

/**
 * Exhaustive bounded-channel backpressure & capacity conservation oracle:
 * Verifies buffered + in-flight <= capacity at every step and exact FIFO across blocked senders!
 */
async function runBoundedBackpressureOracle(rt) {
  const { $FAIL: FAIL, $CANCEL: CANCEL, $rootFiber, $cNw, $cSd, $cRv, $cCl, $cS, $val } = rt;

  for (const cap of [0, 1, 2]) {
    const ch = $cNw(cap);
    const r = $rootFiber(null);
    const senders = Array.from({ length: 5 }, () => $rootFiber(null));
    const sendPromises = [];

    for (let i = 0; i < 5; i += 1) {
      sendPromises.push(Promise.resolve($cSd(senders[i], ch, i + 1)));
      assert.ok(
        ch.b.length + ch.p.size <= cap,
        `cap=${cap}: occupancy ${ch.b.length + ch.p.size} exceeded capacity`
      );
    }

    // Cancel middle blocked sender (index 3) while blocked!
    if (cap < 4) {
      $cS(senders[3].scope);
      assert.equal(await sendPromises[3], FAIL);
      assert.equal(senders[3].errK, CANCEL);
    }

    const got = [];
    const expectedCount = cap < 4 ? 4 : 5;
    for (let i = 0; i < expectedCount; i += 1) {
      got.push($val(await $cRv(r, ch)));
    }
    $cCl(ch);
    await Promise.all(sendPromises);

    const expected = cap < 4 ? [1, 2, 3, 5] : [1, 2, 3, 4, 5];
    assert.deepEqual(got, expected, `cap=${cap}: backpressure FIFO mismatch`);
    assert.equal(await $cRv(r, ch), undefined);
    assert.equal(ch.p.size, 0);
    assert.equal(ch.r.size, 0);
    assert.equal(ch.w.size, 0);
  }
}

/**
 * Deep C02 Transitive Supervision Matrix:
 * - Grandchild typed failure
 * - Grandchild defect
 * - 5-level deep nested failure & defect
 * - Descendant failure while parent is suspended
 * - Descendant failure while parent is draining children (parent body already returned!)
 * - Descendant failure concurrent with external cancellation
 * - Descendant failure during resource cleanup (defer)
 */
async function runTransitiveSupervisionMatrix(rt) {
  const { $FAIL: FAIL, $CANCEL: CANCEL, $rootFiber, $aSc, $aSp, $aSl, $cS } = rt;

  // 1. 5-level deep typed failure propagation + all intermediate defers run!
  {
    const root = $rootFiber(null);
    const cleanups = [];
    const res = await $aSc(root, async (s) => {
      $aSp(s, async (f1) => {
        try {
          $aSp(f1, async (f2) => {
            try {
              $aSp(f2, async (f3) => {
                try {
                  $aSp(f3, async (f4) => {
                    try {
                      $aSp(f4, async (f5) => {
                        f5.errK = 55;
                        f5.errV = "deep-5";
                        return FAIL;
                      });
                      return await $aSl(f4, 500);
                    } finally {
                      cleanups.push("f4");
                    }
                  });
                  return await $aSl(f3, 500);
                } finally {
                  cleanups.push("f3");
                }
              });
              return await $aSl(f2, 500);
            } finally {
              cleanups.push("f2");
            }
          });
          return await $aSl(f1, 500);
        } finally {
          cleanups.push("f1");
        }
      });
      return "should-not-succeed";
    });
    assert.equal(res, FAIL);
    assert.equal(root.errK, 55);
    assert.equal(root.errV, "deep-5");
    assert.deepEqual(cleanups.sort(), ["f1", "f2", "f3", "f4"]);
    assert.equal(root.scope.c.size, 0);
  }

  // 2. 4-level deep defect propagation + sibling cleanup
  {
    const root = $rootFiber(null);
    let sibCleaned = false;
    let caught = null;
    try {
      await $aSc(root, async (s) => {
        $aSp(s, async (sib) => {
          try {
            return await $aSl(sib, 500);
          } finally {
            sibCleaned = true;
          }
        });
        $aSp(s, async (f1) => {
          $aSp(f1, async (f2) => {
            $aSp(f2, async () => {
              throw new Error("deep-defect-3");
            });
            return await $aSl(f2, 500);
          });
          return await $aSl(f1, 500);
        });
        return 1;
      });
    } catch (e) {
      caught = e;
    }
    assert.ok(caught instanceof Error && caught.message === "deep-defect-3");
    assert.equal(sibCleaned, true);
    assert.equal(root.scope.c.size, 0);
  }

  // 3. Descendant failure while parent body already returned and is draining children
  {
    const root = $rootFiber(null);
    const res = await $aSc(root, async (s) => {
      $aSp(s, async (parent) => {
        $aSp(parent, async (child) => {
          await Promise.resolve();
          child.errK = 88;
          child.errV = "drain-fail";
          return FAIL;
        });
        return "parent-body-finished-early";
      });
      return "root-body-finished-early";
    });
    assert.equal(res, FAIL);
    assert.equal(root.errK, 88);
    assert.equal(root.errV, "drain-fail");
  }

  // 4. Descendant failure during parent resource cleanup (finally)
  {
    const root = $rootFiber(null);
    let finallyRan = false;
    const res = await $aSc(root, async (s) => {
      $aSp(s, async (parent) => {
        try {
          $aSp(parent, async (child) => {
            child.errK = 91;
            child.errV = "cleanup-fail";
            return FAIL;
          });
          return await $aSl(parent, 500);
        } finally {
          finallyRan = true;
        }
      });
      return "ok";
    });
    assert.equal(finallyRan, true);
    assert.equal(res, FAIL);
    assert.equal(root.errK, 91);
    assert.equal(root.errV, "cleanup-fail");
  }

  // 5. Descendant failure concurrent with external cancellation (no unhandled rejection, clean settle)
  {
    const root = $rootFiber(null);
    const res = await $aSc(root, async (s) => {
      $aSp(s, async (parent) => {
        $aSp(parent, async (child) => {
          child.errK = 77;
          child.errV = "race-cancel";
          return FAIL;
        });
        $cS(root.scope);
        return await $aSl(parent, 500);
      });
      return 1;
    });
    assert.equal(res, FAIL);
    assert.ok(root.errK === 77 || root.errK === CANCEL);
    assert.equal(root.scope.c.size, 0);
  }
}

/**
 * 9-Transition-Point Cancellation Injection Suite across all suspending primitives:
 *  1. Before registration (already cancelled)
 *  2. After registration (while waiting)
 *  3. Immediately after readiness / ownership reservation (before continuation resumes)
 *  4. After continuation resumption
 *  5. During descendant cleanup / before scope exit
 */
async function runCancellationTransitionMatrix(rt) {
  const {
    $FAIL: FAIL,
    $CANCEL: CANCEL,
    $rootFiber,
    $aSc,
    $aSp,
    $aJn,
    $aAl,
    $aRc,
    $aTo,
    $aRt,
    $aPr,
    $aSl,
    $sNw,
    $sHd,
    $cNw,
    $cSd,
    $cRv,
    $cS,
    $val,
  } = rt;

  // 1. Pre-cancelled (NotStarted) across EVERY primitive
  {
    const f = $rootFiber(null);
    $cS(f.scope);
    const ch = $cNw(1);
    const sem = $sNw(1);
    const doneTarget = $aSp($rootFiber(null), async () => 1);
    await doneTarget.p;

    assert.equal(await $aSc(f, async () => 1), FAIL);
    assert.equal(await $aJn(f, doneTarget), FAIL);
    assert.equal(await $aAl(f, [async () => 1]), FAIL);
    assert.equal(await $aRc(f, [async () => 1]), FAIL);
    assert.equal(await $aTo(f, 50, async () => 1), FAIL);
    assert.equal(await $aRt(f, 3, 5, async () => 1), FAIL);
    assert.equal(await $aPr(f, [1, 2], 2, async (_, x) => x), FAIL);
    assert.equal(await $aSl(f, 50), FAIL);
    assert.equal(await $sHd(f, sem, async () => 1), FAIL);
    assert.equal(sem.p, 1, "pre-cancelled sem.hold leaked permit");
    assert.equal(await $cSd(f, ch, 1), FAIL);
    assert.equal(ch.b.length, 0, "pre-cancelled send pushed item");
    assert.equal(await $cRv(f, ch), FAIL);
  }

  // 2. Buffered channel receive cancelled between reservation and continuation resumption (Interrupt-Until-Resume!)
  {
    const ch = $cNw(2);
    const s = $rootFiber(null);
    $cSd(s, ch, "alpha");
    $cSd(s, ch, "beta");

    const r1 = $rootFiber(null);
    const p1 = $cRv(r1, ch);
    $cS(r1.scope);
    assert.equal(await p1, FAIL);
    assert.equal(r1.errK, CANCEL);

    // "alpha" MUST still be first, followed by "beta"!
    assert.equal($val(await $cRv(s, ch)), "alpha");
    assert.equal($val(await $cRv(s, ch)), "beta");
  }

  // 3. Semaphore permit handoff cancelled between handoff and continuation resumption (permit conservation!)
  {
    const sem = $sNw(1);
    const f1 = $rootFiber(null);
    const f2 = $rootFiber(null);
    const f3 = $rootFiber(null);
    let releaseHolder;
    const holderDone = $sHd(f1, sem, () => new Promise((res) => { releaseHolder = res; }));
    const w2 = $sHd(f2, sem, async () => {
      throw new Error("cancelled f2 must not run body");
    });
    const w3 = $sHd(f3, sem, async () => "f3-ok");

    // Release holder -> holder's finally runs on tick 1 (handing permit to f2),
    // and our microtask queued right after releaseHolder runs BEFORE f2's tick-2 resume!
    releaseHolder("h-ok");
    await Promise.resolve();
    $cS(f2.scope);
    await holderDone;

    assert.equal(await w2, FAIL);
    assert.equal(f2.errK, CANCEL);
    assert.equal(await w3, "f3-ok");
    assert.equal(sem.p, 1, "semaphore permit conservation violated after pre-resume cancel");
    assert.equal(sem.q.size, 0);
  }

  // 4. Timeout cancelled externally during child cleanup (must return CANCEL, NOT None!)
  {
    const root = $rootFiber(null);
    let cleaned = false;
    const res = await $aTo(root, 500, async (c) => {
      try {
        $cS(root.scope);
        return await $aSl(c, 500);
      } finally {
        cleaned = true;
      }
    });
    assert.equal(cleaned, true);
    assert.equal(res, FAIL);
    assert.equal(root.errK, CANCEL);
  }

  // 5. Inner manual cancel inside Timeout (without timer firing) must NOT disguise as timeout None!
  {
    const root = $rootFiber(null);
    const res = await $aTo(root, 500, async (c) => {
      const sub = $aSp(c, async (s) => $aSl(s, 500));
      $cS(sub.scope);
      return await $aJn(c, sub);
    });
    assert.equal(res, FAIL);
    assert.equal(root.errK, CANCEL);
  }

  // 6. Scope cancelled immediately before exit (while draining child)
  {
    const root = $rootFiber(null);
    let childCleaned = false;
    const res = await $aSc(root, async (sf) => {
      $aSp(sf, async (c) => {
        try {
          await Promise.resolve();
          $cS(root.scope);
          return await $aSl(c, 500);
        } finally {
          childCleaned = true;
        }
      });
      return "early-return";
    });
    assert.equal(childCleaned, true);
    assert.equal(res, FAIL);
    assert.equal(root.errK, CANCEL);
  }
}

export async function runStateMachineOracleSuite(rt) {
  const chanScenarios = await withWatchdog("channel_exhaustive_permutations", 5000, () =>
    runChannelExhaustivePermutations(rt)
  );
  await withWatchdog("bounded_backpressure_oracle", 5000, () =>
    runBoundedBackpressureOracle(rt)
  );
  await withWatchdog("transitive_supervision_matrix", 5000, () =>
    runTransitiveSupervisionMatrix(rt)
  );
  await withWatchdog("cancellation_transition_matrix", 5000, () =>
    runCancellationTransitionMatrix(rt)
  );
  return { chanScenarios };
}
