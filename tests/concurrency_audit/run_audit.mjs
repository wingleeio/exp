#!/usr/bin/env node
/**
 * Mandatory concurrency, cancellation, memory-retention, and randomized scheduling audit
 * executed directly against the LIVE compiler-emitted JS runtime (both real clock and virtual clock)
 * under Node.js and Bun.
 */

import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { runAdditionalConcurrencyAudit } from "./additional_cases.mjs";
import { runCompositionalAudit } from "./compositional_cases.mjs";
import { runStateMachineOracleSuite, withWatchdog } from "./state_machine_oracle.mjs";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, "..", "..");
const FIXTURE_EXP = path.join(__dirname, "all_async_fixture.exp");
const COMPILER_BIN = process.argv[2]
  ? path.resolve(process.argv[2])
  : path.join(REPO_ROOT, "build", "exp");
const SEED = Number(process.env.EXP_AUDIT_SEED ?? 0x5eed1234) >>> 0;
const IS_BUN = typeof globalThis.Bun !== "undefined";

const unhandledRejections = [];
process.on("unhandledRejection", (reason) => {
  unhandledRejections.push(reason);
});

function makeRng(seed) {
  let s = seed >>> 0 || 1;
  return () => {
    s ^= s << 13;
    s ^= s >>> 17;
    s ^= s << 5;
    return (s >>> 0) / 4294967296;
  };
}

async function loadEmittedRuntime(tmpDir, name, virtualClock) {
  const outDir = path.join(tmpDir, name);
  fs.mkdirSync(outDir, { recursive: true });
  const args = ["build", FIXTURE_EXP, "--out-dir", outDir, "--no-cache"];
  if (virtualClock) args.push("--virtual-clock");
  execFileSync(COMPILER_BIN, args, { cwd: REPO_ROOT, stdio: ["ignore", "pipe", "pipe"] });
  const mjsPath = path.join(outDir, "all_async_fixture.mjs");
  const raw = fs.readFileSync(mjsPath, "utf8");
  const exportsList = [
    "$FAIL", "$CANCEL", "$rootFiber", "$aSc", "$aSp", "$aJn", "$aCn", "$aSt",
    "$aAl", "$aAr", "$aRc", "$aRt", "$aPr", "$aTo", "$aSl", "$aNw", "$aYd",
    "$sNw", "$sHd", "$cNw", "$cSd", "$cTk", "$cCm", "$cCl", "$cS", "$cF", "$some", "$val",
  ];
  if (virtualClock) exportsList.push("$makeVClock");
  const wrappedPath = path.join(outDir, "runtime_harness.mjs");
  fs.writeFileSync(
    wrappedPath,
    `${raw}\nconst $cRv = async (f, c) => $cCm(f, await $cTk(f, c));\n` +
      `export const __rt = { ${exportsList.join(", ")}, $cRv };\n`,
    "utf8"
  );
  const mod = await import(`${pathToFileURL(wrappedPath).href}?t=${Date.now()}`);
  return mod.__rt;
}

const flushMicrotasks = async (n = 4) => {
  for (let i = 0; i < n; i += 1) await Promise.resolve();
};

async function runAuditCases(rt, vcRt) {
  const results = [];
  async function check(name, fn) {
    const beforeRej = unhandledRejections.length;
    await fn();
    await flushMicrotasks(6);
    assert.equal(
      unhandledRejections.length,
      beforeRej,
      `${name}: produced unhandledRejection: ${String(unhandledRejections[beforeRej])}`
    );
    results.push(name);
  }

  // 1. Child defect cancels siblings
  await check("child_defect_cancels_siblings", async () => {
    const root = rt.$rootFiber(null);
    let siblingCancelled = false;
    let siblingCleaned = false;
    let caught = null;
    try {
      await rt.$aSc(root, async (sf) => {
        const ready = rt.$cNw();
        rt.$aSp(sf, async (c) => {
          try {
            await rt.$cSd(c, ready, 1);
            const r = await rt.$aSl(c, 5000);
            if (r === rt.$FAIL && c.errK === rt.$CANCEL) siblingCancelled = true;
            return r;
          } finally {
            siblingCleaned = true;
          }
        });
        rt.$aSp(sf, async (c) => {
          await rt.$cRv(c, ready);
          throw new Error("child_defect_boom");
        });
        return "ok";
      });
    } catch (e) {
      caught = e;
    }
    assert.ok(caught instanceof Error && caught.message === "child_defect_boom");
    assert.equal(siblingCancelled, true);
    assert.equal(siblingCleaned, true);
  });

  // 2. Scope-body defect cancels children
  await check("scope_body_defect_cancels_children", async () => {
    const root = rt.$rootFiber(null);
    let childCancelled = false;
    let childCleaned = false;
    let caught = null;
    try {
      await rt.$aSc(root, async (sf) => {
        const ready = rt.$cNw();
        rt.$aSp(sf, async (c) => {
          try {
            await rt.$cSd(c, ready, 1);
            const r = await rt.$aSl(c, 5000);
            if (r === rt.$FAIL && c.errK === rt.$CANCEL) childCancelled = true;
            return r;
          } finally {
            childCleaned = true;
          }
        });
        await rt.$cRv(sf, ready);
        throw new Error("body_defect_boom");
      });
    } catch (e) {
      caught = e;
    }
    assert.ok(caught instanceof Error && caught.message === "body_defect_boom");
    assert.equal(childCancelled, true);
    assert.equal(childCleaned, true);
  });

  // 3. Nested scope respects timeout (both real clock and virtual clock)
  await check("nested_scope_respects_timeout_real_and_vclock", async () => {
    for (const [label, curRt, useVc] of [
      ["real", rt, false],
      ["vclock", vcRt, true],
    ]) {
      const root = curRt.$rootFiber(useVc ? curRt.$makeVClock() : null);
      let childCleaned = false;
      const t0 = performance.now();
      const res = await curRt.$aTo(root, 20, async (w) => {
        return curRt.$aSc(w, async (inner) => {
          curRt.$aSp(inner, async (c) => {
            try {
              return await curRt.$aSl(c, 5000);
            } finally {
              childCleaned = true;
            }
          });
          return "body_done_early";
        });
      });
      const elapsed = performance.now() - t0;
      assert.equal(res, undefined, `${label}: expected None (timeout)`);
      assert.equal(childCleaned, true, `${label}: nested child cleanup must run`);
      assert.ok(elapsed < 1000, `${label}: timeout waited too long (${elapsed}ms)`);
    }
  });

  // 4. Async.retry with delay (3 args)
  await check("retry_with_delay_vclock", async () => {
    const vc = vcRt.$makeVClock();
    const root = vcRt.$rootFiber(vc);
    let tries = 0;
    const res = await vcRt.$aRt(root, 3, 100, async (f) => {
      tries += 1;
      if (tries < 3) {
        f.errK = 7;
        f.errV = "transient";
        return vcRt.$FAIL;
      }
      return 99;
    });
    assert.equal(res, 99);
    assert.equal(tries, 3);
    assert.equal(vc.now(), 200);
  });

  // 5 & 6. Closing bounded channel wakes blocked senders & rejects pending writes on drain
  await check("close_wakes_blocked_senders_and_rejects_pending_writes", async () => {
    const root = rt.$rootFiber(null);
    const ch = rt.$cNw(1);
    assert.equal(await rt.$cSd(root, ch, "A"), undefined);
    let senderDone = false;
    const senderP = Promise.resolve(rt.$cSd(root, ch, "B")).then((v) => {
      senderDone = true;
      return v;
    });
    await flushMicrotasks();
    assert.equal(senderDone, false);
    assert.equal(ch.w.size, 1);

    rt.$cCl(ch);
    const sRes = await senderP;
    assert.equal(senderDone, true);
    assert.equal(sRes, undefined);
    assert.equal(ch.w.size, 0);

    assert.equal(rt.$val(await rt.$cRv(root, ch)), "A");
    assert.equal(await rt.$cRv(root, ch), undefined);
  });

  // 7. Channel handoff during cancellation does not lose messages
  await check("channel_handoff_during_cancel_no_lost_message", async () => {
    const root = rt.$rootFiber(null);
    const ch = rt.$cNw(0);
    const rec1 = rt.$rootFiber(null);
    const rec2 = rt.$rootFiber(null);

    const p1 = rt.$cRv(rec1, ch);
    assert.equal(ch.r.size, 1);
    // Sender hands off "secret" to rec1 synchronously (no await before cancel!):
    assert.equal(rt.$cSd(root, ch, "secret"), undefined);
    // Immediately cancel rec1 in the SAME tick BEFORE rec1's await continuation resumes:
    rt.$cS(rec1.scope);
    const r1 = await p1;
    assert.equal(r1, rt.$FAIL);
    assert.equal(rec1.errK, rt.$CANCEL);

    // Message MUST still be recoverable from ch!
    const r2 = await rt.$cRv(rec2, ch);
    assert.equal(rt.$val(r2), "secret");

    // And test direct handoff to a second waiting receiver on cancel:
    const w1 = rt.$rootFiber(null);
    const w2 = rt.$rootFiber(null);
    const pw1 = rt.$cRv(w1, ch);
    const pw2 = rt.$cRv(w2, ch);
    assert.equal(rt.$cSd(root, ch, "forwarded"), undefined);
    rt.$cS(w1.scope);
    assert.equal(await pw1, rt.$FAIL);
    assert.equal(rt.$val(await pw2), "forwarded");
    assert.equal(ch.r.size, 0);
    assert.equal(ch.b.length, 0);
  });

  // 8. Cancellation interrupts a waiting join immediately
  await check("cancellation_interrupts_waiting_join", async () => {
    const root = rt.$rootFiber(null);
    const neverGate = rt.$cNw();
    const target = rt.$aSp(root, async (c) => {
      await rt.$cRv(c, neverGate);
      return 123;
    });
    const joiner = rt.$rootFiber(null);
    const jp = rt.$aJn(joiner, target);
    assert.equal(target.j.size, 1);
    rt.$cS(joiner.scope);
    const jr = await jp;
    assert.equal(jr, rt.$FAIL);
    assert.equal(joiner.errK, rt.$CANCEL);
    assert.equal(target.j.size, 0);
    // Clean up target
    rt.$cS(target.scope);
    await target.p;
  });

  // 9. Race returns first completion when later task immediately fails or defects
  await check("race_first_completion_not_overwritten_by_loser", async () => {
    const root = rt.$rootFiber(null);
    const winOverFail = await rt.$aRc(root, [
      async () => 42,
      async (c) => {
        c.errK = 9;
        c.errV = "late_fail";
        return rt.$FAIL;
      },
    ]);
    assert.equal(winOverFail, 42);
    assert.equal(root.errK, 0);

    const winOverDefect = await rt.$aRc(root, [
      async () => 42,
      async () => {
        throw new Error("late_defect");
      },
    ]);
    assert.equal(winOverDefect, 42);
  });

  // 10, 11, 12. Backend consistency: bounded(0), send-after-close, negative semaphore permits
  await check("backend_consistency_bounded0_send_after_close_neg_sem", async () => {
    const root = rt.$rootFiber(null);

    // Channel.bounded(0) must block sender until receiver arrives
    const ch0 = rt.$cNw(0);
    assert.equal(ch0.m, 0);
    let sent = false;
    const sp = Promise.resolve(rt.$cSd(root, ch0, "ping")).then(() => {
      sent = true;
    });
    await flushMicrotasks();
    assert.equal(sent, false);
    assert.equal(rt.$val(await rt.$cRv(root, ch0)), "ping");
    await sp;
    assert.equal(sent, true);

    // Sending after close returns undefined (unit) without sending or throwing
    rt.$cCl(ch0);
    assert.equal(await rt.$cSd(root, ch0, "after_close"), undefined);
    assert.equal(await rt.$cRv(root, ch0), undefined);

    // Negative semaphore permits clamped to 0 (blocks, does NOT acquire)
    const negSem = rt.$sNw(-5);
    assert.equal(negSem.p, 0);
    let acquired = false;
    const toRes = await rt.$aTo(root, 15, async (c) => {
      return rt.$sHd(c, negSem, async () => {
        acquired = true;
        return 1;
      });
    });
    assert.equal(toRes, undefined);
    assert.equal(acquired, false);
    assert.equal(negSem.q.size, 0);
  });

  // 13. Typed-failure cancellation control test
  await check("typed_failure_cancels_siblings", async () => {
    const root = rt.$rootFiber(null);
    let sibCleaned = false;
    const r = await rt.$aSc(root, async (sf) => {
      const ready = rt.$cNw();
      rt.$aSp(sf, async (c) => {
        try {
          await rt.$cSd(c, ready, 1);
          return await rt.$aSl(c, 5000);
        } finally {
          sibCleaned = true;
        }
      });
      rt.$aSp(sf, async (c) => {
        await rt.$cRv(c, ready);
        c.errK = 3;
        c.errV = "typed_boom";
        return rt.$FAIL;
      });
      return "ok";
    });
    assert.equal(r, rt.$FAIL);
    assert.equal(root.errK, 3);
    assert.equal(root.errV, "typed_boom");
    assert.equal(sibCleaned, true);
  });

  // 14. Virtual clock negative sleep clamped to 0
  await check("vclock_negative_sleep_clamped", async () => {
    const vc = vcRt.$makeVClock();
    const root = vcRt.$rootFiber(vc);
    await vcRt.$aSl(root, 50);
    assert.equal(vc.now(), 50);
    await vcRt.$aSl(root, -100);
    assert.equal(vc.now(), 50);
  });

  return results;
}

async function runMemoryRetentionTests(rt, vcRt) {
  const N = 10_000;
  const results = [];

  // R1: 10,000 completed fibers in a single long-lived scope
  {
    const root = rt.$rootFiber(null);
    let peakActive = 0;
    let maxRetainedAfterDrain = 0;
    await rt.$aSc(root, async (sf) => {
      for (let i = 0; i < N; i += 1) {
        const c = rt.$aSp(sf, async () => i);
        if (sf.scope.c.size > peakActive) peakActive = sf.scope.c.size;
        const v = await rt.$aJn(sf, c);
        assert.equal(v, i);
        if (sf.scope.c.size > maxRetainedAfterDrain) maxRetainedAfterDrain = sf.scope.c.size;
      }
      assert.equal(sf.scope.c.size, 0, "completed fibers retained in scope.c");
      assert.equal(sf.scope.h.size, 0, "stale cancel listeners retained in scope.h");
    });
    assert.equal(maxRetainedAfterDrain, 0);
    results.push(`completed_fibers_reclaimed(N=${N},retained=0)`);
  }

  // R2: 10,000 cancelled channel receive waiters
  {
    const ch = rt.$cNw(0);
    for (let i = 0; i < N; i += 1) {
      const f = rt.$rootFiber(null);
      const p = rt.$cRv(f, ch);
      rt.$cS(f.scope);
      assert.equal(await p, rt.$FAIL);
    }
    assert.equal(ch.r.size, 0, "cancelled recv waiters retained in ch.r");
    results.push(`cancelled_recv_waiters_removed(N=${N},retained=0)`);
  }

  // R3: 10,000 cancelled channel send waiters
  {
    const root = rt.$rootFiber(null);
    const ch = rt.$cNw(1);
    await rt.$cSd(root, ch, "full");
    for (let i = 0; i < N; i += 1) {
      const f = rt.$rootFiber(null);
      const p = rt.$cSd(f, ch, i);
      rt.$cS(f.scope);
      assert.equal(await p, rt.$FAIL);
    }
    assert.equal(ch.w.size, 0, "cancelled send waiters retained in ch.w");
    results.push(`cancelled_send_waiters_removed(N=${N},retained=0)`);
  }

  // R4: 10,000 cancelled semaphore waiters
  {
    const sem = rt.$sNw(0);
    for (let i = 0; i < N; i += 1) {
      const f = rt.$rootFiber(null);
      const p = rt.$sHd(f, sem, async () => 1);
      rt.$cS(f.scope);
      assert.equal(await p, rt.$FAIL);
    }
    assert.equal(sem.q.size, 0, "cancelled sem waiters retained in sem.q");
    assert.equal(sem.p, 0, "cancelled sem waiters corrupted permit count");
    results.push(`cancelled_sem_waiters_removed(N=${N},retained=0)`);
  }

  // R5: 10,000 cancelled join waiters on a single long-lived fiber
  {
    const root = rt.$rootFiber(null);
    const gate = rt.$cNw();
    const target = rt.$aSp(root, async (c) => {
      await rt.$cRv(c, gate);
      return 7;
    });
    for (let i = 0; i < N; i += 1) {
      const f = rt.$rootFiber(null);
      const p = rt.$aJn(f, target);
      rt.$cS(f.scope);
      assert.equal(await p, rt.$FAIL);
    }
    assert.equal(target.j.size, 0, "cancelled join waiters retained in target.j");
    rt.$cS(target.scope);
    await target.p;
    results.push(`cancelled_join_waiters_removed(N=${N},retained=0)`);
  }

  // R6: 10,000 cancelled virtual clock sleeps
  {
    const vc = vcRt.$makeVClock();
    for (let i = 0; i < N; i += 1) {
      const f = vcRt.$rootFiber(vc);
      const p = vcRt.$aSl(f, 10_000);
      vcRt.$cS(f.scope);
      assert.equal(await p, vcRt.$FAIL);
    }
    const fEnd = vcRt.$rootFiber(vc);
    await vcRt.$aSl(fEnd, 5);
    assert.equal(vc.now(), 5);
    results.push(`cancelled_vclock_timers_removed(N=${N})`);
  }

  // R7: Async.parallel over 10,000 items with limit: 4
  {
    const root = rt.$rootFiber(null);
    const items = Array.from({ length: N }, (_, i) => i);
    let active = 0;
    let peak = 0;
    const out = await rt.$aPr(root, items, 4, async (_c, x) => {
      active += 1;
      if (active > peak) peak = active;
      try {
        if ((x & 63) === 0) await Promise.resolve();
        return x * 2;
      } finally {
        active -= 1;
      }
    });
    assert.equal(out.length, N);
    assert.ok(peak >= 1 && peak <= 4, `peak concurrency ${peak} exceeded 4`);
    assert.equal(out[0], 0);
    assert.equal(out[N - 1], (N - 1) * 2);
    assert.equal(root.scope.c.size, 0);
    results.push(`parallel_bounded_pool(N=${N},peak=${peak})`);
  }

  return results;
}

async function runRandomizedSchedulerStress(vcRt) {
  const rng = makeRng(SEED);
  const TRIALS = 200;

  for (let trial = 0; trial < TRIALS; trial += 1) {
    const capMode = trial % 4; // 0 => bounded(0), 1 => bounded(1), 2 => bounded(3), 3 => unbounded
    const ch = capMode === 3 ? vcRt.$cNw() : vcRt.$cNw(capMode === 0 ? 0 : capMode === 1 ? 1 : 3);
    const vc = vcRt.$makeVClock();
    const root = vcRt.$rootFiber(vc);

    const nProducers = 2 + Math.floor(rng() * 3);
    const msgsPerProd = 3 + Math.floor(rng() * 4);
    const nConsumers = 2 + Math.floor(rng() * 3);

    const sentIds = new Set();
    const recvIds = [];
    const cancelConsumerIdx = rng() < 0.6 ? Math.floor(rng() * nConsumers) : -1;

    await vcRt.$aSc(root, async (sf) => {
      const consumers = [];
      for (let cIdx = 0; cIdx < nConsumers; cIdx += 1) {
        const fib = vcRt.$aSp(sf, async (c) => {
          while (true) {
            if (rng() < 0.35) {
              if ((await vcRt.$aYd(c)) === vcRt.$FAIL) return vcRt.$FAIL;
            }
            const r = await vcRt.$cRv(c, ch);
            if (r === vcRt.$FAIL) return vcRt.$FAIL;
            if (r === undefined) return 0;
            recvIds.push(vcRt.$val(r));
          }
        });
        consumers.push(fib);
      }

      const producers = [];
      for (let pIdx = 0; pIdx < nProducers; pIdx += 1) {
        const fib = vcRt.$aSp(sf, async (c) => {
          for (let m = 0; m < msgsPerProd; m += 1) {
            const id = pIdx * 100 + m;
            if (rng() < 0.35) {
              if ((await vcRt.$aYd(c)) === vcRt.$FAIL) return vcRt.$FAIL;
            }
            const sr = await vcRt.$cSd(c, ch, id);
            if (sr === vcRt.$FAIL) return vcRt.$FAIL;
            sentIds.add(id);
            if (cancelConsumerIdx >= 0 && pIdx === 0 && m === 1) {
              vcRt.$aCn(consumers[cancelConsumerIdx]);
            }
          }
          return 0;
        });
        producers.push(fib);
      }

      for (const p of producers) await vcRt.$aJn(sf, p);
      vcRt.$cCl(ch);
      for (const cons of consumers) await cons.p;
    });

    // Drain anything left in channel (should be empty because live consumers drained until close)
    assert.equal(ch.r.size, 0, `seed=${SEED} trial=${trial}: retained ch.r`);
    assert.equal(ch.w.size, 0, `seed=${SEED} trial=${trial}: retained ch.w`);
    assert.equal(ch.b.length, 0, `seed=${SEED} trial=${trial}: undrained ch.b`);
    assert.equal(root.scope.c.size, 0, `seed=${SEED} trial=${trial}: retained scope.c`);
    assert.equal(root.scope.h.size, 0, `seed=${SEED} trial=${trial}: retained scope.h`);

    // Exact delivery invariant: every sent message received EXACTLY once (0 lost, 0 duplicated)!
    const recvSet = new Set(recvIds);
    assert.equal(
      recvIds.length,
      recvSet.size,
      `seed=${SEED} trial=${trial}: duplicate delivery (${recvIds.length} vs ${recvSet.size})`
    );
    assert.equal(
      recvSet.size,
      sentIds.size,
      `seed=${SEED} trial=${trial} capMode=${capMode}: lost messages (sent=${sentIds.size}, recv=${recvSet.size})`
    );
    for (const id of sentIds) {
      assert.ok(recvSet.has(id), `seed=${SEED} trial=${trial}: missing msg ${id}`);
    }
  }

  // Randomized Semaphore + Timeout + Nested Scope permit conservation stress
  for (let trial = 0; trial < 100; trial += 1) {
    const vc = vcRt.$makeVClock();
    const root = vcRt.$rootFiber(vc);
    const permits = 1 + Math.floor(rng() * 3);
    const sem = vcRt.$sNw(permits);
    let active = 0;
    let peak = 0;
    let entered = 0;
    let exited = 0;

    await vcRt.$aSc(root, async (sf) => {
      const workers = [];
      for (let i = 0; i < 8; i += 1) {
        const timeoutMs = 1 + Math.floor(rng() * 15);
        const holdMs = 1 + Math.floor(rng() * 15);
        workers.push(
          vcRt.$aSp(sf, async (c) => {
            await vcRt.$aTo(c, timeoutMs, async (inner) => {
              return vcRt.$sHd(inner, sem, async (h) => {
                entered += 1;
                active += 1;
                if (active > peak) peak = active;
                try {
                  return await vcRt.$aSl(h, holdMs);
                } finally {
                  active -= 1;
                  exited += 1;
                }
              });
            });
            return 0;
          })
        );
      }
      for (const w of workers) await vcRt.$aJn(sf, w);
    });

    assert.ok(peak <= permits, `seed=${SEED} sem trial=${trial}: peak ${peak} > ${permits}`);
    assert.equal(active, 0, `seed=${SEED} sem trial=${trial}: active != 0`);
    assert.equal(entered, exited, `seed=${SEED} sem trial=${trial}: entered ${entered} != exited ${exited}`);
    assert.equal(sem.p, permits, `seed=${SEED} sem trial=${trial}: permit leak (${sem.p} != ${permits})`);
    assert.equal(sem.q.size, 0, `seed=${SEED} sem trial=${trial}: retained sem.q`);
  }

  return `random_stress(seed=0x${SEED.toString(16)},chan_trials=${TRIALS},sem_trials=100)`;
}

async function main() {
  const t0 = performance.now();
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "exp_conc_audit_"));
  try {
    const rt = await loadEmittedRuntime(tmpDir, "real", false);
    const vcRt = await loadEmittedRuntime(tmpDir, "vclock", true);

    const audit = await withWatchdog("runAuditCases", 10_000, () => runAuditCases(rt, vcRt));
    const additionalReal = await withWatchdog("additionalCases(real)", 10_000, () =>
      runAdditionalConcurrencyAudit(rt)
    );
    const additionalVc = await withWatchdog("additionalCases(vclock)", 10_000, () =>
      runAdditionalConcurrencyAudit(vcRt, { makeClock: () => vcRt.$makeVClock() })
    );
    const compositional = await withWatchdog("compositionalAudit", 15_000, () =>
      runCompositionalAudit(vcRt, {
        compilerBin: COMPILER_BIN,
        tmpDir,
        repoRoot: REPO_ROOT,
      })
    );
    const oracle = await runStateMachineOracleSuite(rt);
    const retention = await withWatchdog("runMemoryRetentionTests", 15_000, () =>
      runMemoryRetentionTests(rt, vcRt)
    );
    const stress = await withWatchdog("runRandomizedSchedulerStress", 15_000, () =>
      runRandomizedSchedulerStress(vcRt)
    );

    await flushMicrotasks(8);
    assert.equal(
      unhandledRejections.length,
      0,
      `Unhandled rejections detected: ${unhandledRejections.map(String).join("; ")}`
    );

    const elapsed = (performance.now() - t0).toFixed(1);
    console.log(
      `PASS [${IS_BUN ? "bun" : "node"}] audit=${audit.length} round2=${additionalReal.length}+${additionalVc.length}vc round3=${compositional.length} oracle_perms=${oracle.chanScenarios} retention=${retention.length} ${stress} (${elapsed} ms)`
    );
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

await main();
