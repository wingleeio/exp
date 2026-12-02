import {
  applyFee,
  buildInvoice,
  computeInvoiceAsync,
  defaultTaxBps,
  makeCents,
  sumTree,
  unwrapNestedOpt,
  wrapNestedOpt,
  type BillingError,
  type Cents,
  type Invoice,
  type LineItem,
  type NestedOpt,
  type PricingPlan,
  type Tree,
} from "./p3_interop_nodenext_ts_boundary.mjs";

function assert(cond: boolean, msg: string): asserts cond {
  if (!cond) {
    throw new Error(`TS NodeNext boundary assertion failed: ${msg}`);
  }
}

function isBillingError(val: unknown): val is BillingError {
  return typeof val === "object" && val !== null && "$tag" in val;
}

function expectExternContract(label: string, fn: () => unknown): void {
  let trapped = false;
  let detail = "";
  try {
    fn();
  } catch (err: unknown) {
    trapped = true;
    if (typeof err === "object" && err !== null) {
      const rec = err as { $defect?: unknown; message?: unknown };
      detail = `${String(rec.$defect ?? "")}:${String(rec.message ?? "")}`;
    } else {
      detail = String(err);
    }
  }
  assert(trapped, `${label}: expected Extern_Contract trap, but call succeeded`);
  assert(
    detail.includes("Extern_Contract"),
    `${label}: expected Extern_Contract trap, got '${detail}'`,
  );
}

async function runBoundaryChecks(): Promise<void> {
  // 1. Exported Int constant
  assert(typeof defaultTaxBps === "bigint", "defaultTaxBps must be bigint");
  assert(defaultTaxBps === 825n, `expected defaultTaxBps === 825n, got ${String(defaultTaxBps)}`);
  assert(defaultTaxBps + 1n === 826n, "defaultTaxBps + 1n must equal 826n");

  // 2. distinct Int (Cents) + structural record LineItem + Map IN/OUT + nominal record Invoice
  const unitPrice: Cents = makeCents(1500n);
  assert(typeof unitPrice === "bigint", "makeCents must return bigint");
  assert(unitPrice + 1n === 1501n, "makeCents(1500n) + 1n must equal 1501n");

  const lines: readonly LineItem[] = [{ qty: 2n, unitPrice, sku: "WIDGET" }];
  const flatPlan: PricingPlan = { $tag: 0, cents: 500n };
  const tieredPlan: PricingPlan = { $tag: 1, base: 200n, perUnit: 50n };
  const freePlan: PricingPlan = { $tag: 2 };

  const resWithDiscount = buildInvoice(
    101n,
    "Acme",
    flatPlan,
    lines,
    new Map<string, bigint>([
      ["k", 5n],
      ["discount", 100n],
    ]),
  );
  assert(resWithDiscount.$ok === true, "buildInvoice with discount must succeed");
  const inv: Invoice = resWithDiscount.value;

  assert(typeof inv.id === "bigint", "inv.id must be bigint");
  assert(inv.id === 101n && inv.id + 1n === 102n, "inv.id + 1n");

  assert(typeof inv.subtotal === "bigint", "inv.subtotal (distinct Int) must be bigint");
  assert(inv.subtotal === 3400n && inv.subtotal + 1n === 3401n, "inv.subtotal + 1n");

  assert(typeof inv.tax === "bigint", "inv.tax must be bigint");
  assert(inv.tax === 280n && inv.tax + 1n === 281n, "inv.tax + 1n");

  assert(inv.lines.length === 1, "inv.lines length");
  assert(typeof inv.lines[0].qty === "bigint", "inv.lines[0].qty must be bigint");
  assert(inv.lines[0].qty === 2n && inv.lines[0].qty + 1n === 3n, "inv.lines[0].qty + 1n");
  assert(typeof inv.lines[0].unitPrice === "bigint", "inv.lines[0].unitPrice must be bigint");
  assert(inv.lines[0].unitPrice + 1n === 1501n, "inv.lines[0].unitPrice + 1n");

  assert(typeof inv.discount === "bigint", "inv.discount (Some) must be bigint");
  assert(inv.discount === 100n && inv.discount + 1n === 101n, "inv.discount + 1n");

  assert(inv.meta instanceof Map, "inv.meta must be instanceof Map");
  const kVal = inv.meta.get("k");
  assert(typeof kVal === "bigint", "inv.meta.get('k') must be bigint");
  assert(kVal === 5n && kVal + 1n === 6n, "inv.meta.get('k') + 1n");
  const lcVal = inv.meta.get("lineCount");
  assert(typeof lcVal === "bigint" && lcVal === 1n, "inv.meta.get('lineCount') === 1n");

  // 3. Option<Int> None + Tiered & Free PricingPlan variants
  const resTiered = buildInvoice(
    102n,
    "TieredCo",
    tieredPlan,
    lines,
    new Map<string, bigint>([["k", 5n]]),
  );
  assert(resTiered.$ok === true, "buildInvoice tiered must succeed");
  assert(resTiered.value.discount === undefined, "inv.discount (None) must be undefined");
  assert(typeof resTiered.value.subtotal === "bigint", "tiered subtotal must be bigint");
  assert(resTiered.value.subtotal === 3300n && resTiered.value.subtotal + 1n === 3301n, "tiered subtotal");
  assert(resTiered.value.meta instanceof Map && resTiered.value.meta.get("k") === 5n, "tiered meta");

  const resFree = buildInvoice(105n, "FreeCo", freePlan, lines, new Map<string, bigint>([["k", 5n]]));
  assert(resFree.$ok === true, "buildInvoice free must succeed");
  assert(typeof resFree.value.subtotal === "bigint" && resFree.value.subtotal === 0n, "free subtotal");
  assert(resFree.value.discount === undefined, "free discount must be undefined");

  // 4. Recursive Tree variant
  const leafTree: Tree = { $tag: 0, _0: 10n };
  const leafSum = sumTree(leafTree);
  assert(typeof leafSum === "bigint", "sumTree(Leaf(10n)) must return bigint");
  assert(leafSum === 10n && leafSum + 1n === 11n, "sumTree(Leaf(10n)) + 1n");

  const deepTree: Tree = {
    $tag: 1,
    _0: { $tag: 0, _0: 10n },
    _1: {
      $tag: 1,
      _0: { $tag: 0, _0: 20n },
      _1: { $tag: 0, _0: 12n },
    },
  };
  const deepSum = sumTree(deepTree);
  assert(typeof deepSum === "bigint", "sumTree(Branch) must return bigint");
  assert(deepSum === 42n && deepSum + 1n === 43n, "sumTree(Branch) + 1n");

  // 5. Higher-order callback with Int parameter and return
  let cbSawBigint = false;
  const feeOut = applyFee(100n, (x: bigint) => {
    cbSawBigint = typeof x === "bigint";
    return x + 5n;
  });
  assert(cbSawBigint, "applyFee callback must receive bigint");
  assert(typeof feeOut === "bigint", "applyFee must return bigint");
  assert(feeOut === 105n && feeOut + 1n === 106n, "applyFee(100n, x => x + 5n) === 105n");

  // 6. Fail error returns carrying Int fields (positional _0 and named cents)
  const badQtyRes = buildInvoice(
    103n,
    "BadQty",
    flatPlan,
    [{ qty: -2n, unitPrice, sku: "BAD" }],
    new Map<string, bigint>(),
  );
  assert(badQtyRes.$ok === false, "expected InvalidQty failure");
  assert(isBillingError(badQtyRes.error), "InvalidQty error must be BillingError");
  assert(badQtyRes.error.$tag === 0, "InvalidQty must have $tag === 0");
  assert(typeof badQtyRes.error._0 === "bigint", "InvalidQty._0 must be bigint");
  assert(badQtyRes.error._0 === -2n && badQtyRes.error._0 + 1n === -1n, "InvalidQty._0 + 1n");

  const negTotalRes = buildInvoice(
    104n,
    "NegTotal",
    { $tag: 0, cents: -500n },
    [],
    new Map<string, bigint>(),
  );
  assert(negTotalRes.$ok === false, "expected NegativeTotal failure");
  assert(isBillingError(negTotalRes.error), "NegativeTotal error must be BillingError");
  assert(negTotalRes.error.$tag === 1, "NegativeTotal must have $tag === 1");
  assert(typeof negTotalRes.error.cents === "bigint", "NegativeTotal.cents must be bigint");
  assert(
    negTotalRes.error.cents === -500n && negTotalRes.error.cents + 1n === -499n,
    "NegativeTotal.cents + 1n",
  );

  // 7. Async returning Promise<ExpResult<Invoice, ...>>
  const asyncOk = await computeInvoiceAsync(7n);
  assert(asyncOk.$ok === true, "computeInvoiceAsync(7n) must succeed");
  const asyncInv: Invoice = asyncOk.value;
  assert(typeof asyncInv.id === "bigint" && asyncInv.id === 7n, "asyncInv.id");
  assert(typeof asyncInv.subtotal === "bigint", "asyncInv.subtotal must be bigint");
  assert(asyncInv.subtotal === 3350n && asyncInv.subtotal + 1n === 3351n, "asyncInv.subtotal + 1n");
  assert(typeof asyncInv.tax === "bigint" && asyncInv.tax === 276n, "asyncInv.tax");
  assert(asyncInv.meta instanceof Map && asyncInv.meta.get("k") === 7n, "asyncInv.meta");

  const asyncErr = await computeInvoiceAsync(-3n);
  assert(asyncErr.$ok === false, "computeInvoiceAsync(-3n) must fail");
  assert(isBillingError(asyncErr.error) && asyncErr.error.$tag === 0, "async InvalidQty tag");
  assert(
    typeof asyncErr.error._0 === "bigint" && asyncErr.error._0 + 1n === -2n,
    "async InvalidQty._0 + 1n",
  );

  // 8. Option<Option<Int>> boxed option boundary round-trip
  const optSomeSome: NestedOpt = wrapNestedOpt(42n);
  assert(typeof optSomeSome === "bigint", "wrapNestedOpt(42n) must return bigint");
  assert(optSomeSome === 42n && optSomeSome + 1n === 43n, "wrapNestedOpt(42n) + 1n");
  const unSomeSome = unwrapNestedOpt(optSomeSome);
  assert(typeof unSomeSome === "bigint" && unSomeSome === 42n, "unwrapNestedOpt(Some(Some(42n)))");

  const optSomeNone: NestedOpt = wrapNestedOpt(undefined);
  assert(
    typeof optSomeNone === "object" &&
      optSomeNone !== null &&
      "d" in optSomeNone &&
      optSomeNone.d === 0,
    "wrapNestedOpt(undefined) must return boxed Some(None) { d: 0 }",
  );
  const unSomeNone = unwrapNestedOpt(optSomeNone);
  assert(typeof unSomeNone === "bigint" && unSomeNone === -1n, "unwrapNestedOpt(Some(None))");

  const unNone = unwrapNestedOpt(undefined);
  assert(typeof unNone === "bigint" && unNone === -2n, "unwrapNestedOpt(None)");

  // 9. Passing a JS number instead of bigint into exported Int params must trap Extern_Contract
  expectExternContract("applyFee(number)", () => {
    (applyFee as unknown as (x: number, f: (v: bigint) => bigint) => bigint)(
      100,
      (v: bigint) => v + 1n,
    );
  });
  expectExternContract("sumTree(Leaf(number))", () => {
    sumTree({ $tag: 0, _0: 10 as unknown as bigint });
  });
  expectExternContract("buildInvoice(id=number)", () => {
    buildInvoice(101 as unknown as bigint, "BadId", flatPlan, lines, new Map<string, bigint>());
  });
  expectExternContract("buildInvoice(meta value=number)", () => {
    buildInvoice(
      101n,
      "BadMap",
      flatPlan,
      lines,
      new Map<string, unknown>([["k", 5]]) as unknown as ReadonlyMap<string, bigint>,
    );
  });

  console.log("ts_nodenext_boundary:ok");
}

await runBoundaryChecks();
