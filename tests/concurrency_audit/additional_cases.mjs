import assert from "node:assert/strict";

export async function runAdditionalConcurrencyAudit(rt, opts = {}) {
  const {
    $FAIL: FAIL,
    $CANCEL: CANCEL,
    $rootFiber,
    $aSc,
    $aSp,
    $aJn,
    $aCn,
    $aRc,
    $aSl,
    $cNw,
    $cSd,
    $cRv,
    $cCl,
    $cS,
    $val,
  } = rt;

  const mkRoot = () => $rootFiber(opts.makeClock ? opts.makeClock() : null);
  const cases = [];

  const test = (name, fn) => {
    cases.push([name, fn]);
  };

  const fail = (f) => {
    f.errK = 7;
    f.errV = "typed-error";
    return FAIL;
  };

  // C01:
  // Joining a cancelled Fiber<Int> must not
  // produce a normal Int result.
  test("cancelled_join_type_safety", async () => {
    const root = mkRoot();

    const target = $aSp(root, async (c) => {
      if ((await $aSl(c, 100)) === FAIL) {
        return FAIL;
      }
      return 42;
    });

    $aCn(target);
    await target.p;

    const value = await $aJn(root, target);
    assert.equal(value, FAIL, `Cancelled Fiber<Int>.join() returned ${String(value)}`);
    assert.equal(root.errK, CANCEL);
  });

  // C02:
  // A grandchild's typed failure must not
  // become ordinary cancellation.
  test("transitive_typed_failure", async () => {
    const root = mkRoot();

    const result = await $aSc(root, async (s) => {
      $aSp(s, async (parent) => {
        $aSp(parent, async (child) => {
          return fail(child);
        });
        return await $aSl(parent, 100);
      });
      return 1;
    });

    assert.equal(result, FAIL);
    assert.equal(root.errK, 7);
    assert.equal(root.errV, "typed-error");
  });

  // C03:
  // Outer cancellation during race loser cleanup
  // must be respected under interrupt-until-return
  // semantics.
  test("race_outer_cancel_during_cleanup", async () => {
    const root = mkRoot();
    const log = [];

    const result = await $aRc(root, [
      async () => 42,
      async (c) => {
        try {
          return await $aSl(c, 100);
        } finally {
          $cS(root.scope);
          log.push("loser-cleanup");
        }
      },
    ]);

    assert.deepEqual(log, ["loser-cleanup"]);
    assert.equal(result, FAIL);
    assert.equal(root.errK, CANCEL);
  });

  // C04:
  // Rollback of multiple outstanding deliveries
  // must preserve FIFO ordering.
  test("channel_rollback_fifo", async () => {
    const ch = $cNw();
    const sender = mkRoot();

    const r1 = mkRoot();
    const r2 = mkRoot();

    const p1 = $cRv(r1, ch);
    const p2 = $cRv(r2, ch);

    $cSd(sender, ch, 1);
    $cSd(sender, ch, 2);

    // Cancel both receivers before their continuations resume.
    $cS(r1.scope);
    $cS(r2.scope);

    assert.equal(await p1, FAIL);
    assert.equal(await p2, FAIL);

    const actual = [$val(await $cRv(sender, ch)), $val(await $cRv(sender, ch))];
    assert.deepEqual(actual, [1, 2]);
  });

  // C05:
  // If outstanding deliveries can be rolled back,
  // EOF must remain terminal.
  test("channel_close_eof_terminal", async () => {
    const ch = $cNw();
    const sender = mkRoot();

    const r1 = mkRoot();
    const r2 = mkRoot();

    const delivery = $cRv(r1, ch);

    $cSd(sender, ch, 42);
    $cCl(ch);

    const first = $cRv(r2, ch);

    $cS(r1.scope);

    assert.equal(await delivery, FAIL);

    const actual = [$val(await first), $val(await $cRv(r2, ch))];
    assert.deepEqual(actual, [42, undefined]);
  });

  // C06:
  // Interrupt-until-resume linearization: cancellation wins until
  // the awaited join continuation resumes.
  test("completed_join_cancel_boundary", async () => {
    const root = mkRoot();
    const joiner = mkRoot();

    const target = $aSp(root, async () => 42);
    await target.p;

    const pending = $aJn(joiner, target);
    $cS(joiner.scope);

    assert.equal(await pending, FAIL);
    assert.equal(joiner.errK, CANCEL);
  });

  // Positive control:
  // Direct parent failure with live descendants
  // already propagates correctly.
  test("control_parent_failure_with_live_descendants", async () => {
    const root = mkRoot();

    const result = await $aSc(root, async (s) => {
      $aSp(s, async (parent) => {
        $aSp(parent, (c) => $aSl(c, 100));
        return fail(parent);
      });
      return 1;
    });

    assert.equal(result, FAIL);
    assert.equal(root.errK, 7);
    assert.equal(root.errV, "typed-error");
  });

  const failures = [];
  const passed = [];
  for (const [name, fn] of cases) {
    try {
      await fn();
      passed.push(name);
    } catch (error) {
      failures.push(new Error(`${name}: ${error.message}`, { cause: error }));
    }
  }

  if (failures.length) {
    throw new AggregateError(
      failures,
      `${failures.length} additional audit failures:\n` +
        failures.map((e) => `  - ${e.message}`).join("\n")
    );
  }
  return passed;
}
