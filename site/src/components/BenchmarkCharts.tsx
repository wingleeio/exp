import * as React from "react";
import {
  EFFECT_TS_B5,
  FULLSTACK_BENCH_ENV,
  FULLSTACK_BENCH_WORKLOADS,
  WEB_BENCH_ENV,
  WEB_BENCH_FRAMEWORKS,
  type FullStackBenchWorkload,
  type WebFrameworkResult,
} from "../data/benchmarks";

const FRAMEWORK_COLORS: Record<WebFrameworkResult["id"], string> = {
  exp_ui: "var(--chart-exp)",
  exp: "var(--chart-exp-ui)",
  vanilla: "var(--chart-vanilla)",
  solid: "var(--chart-solid)",
  svelte: "var(--chart-svelte)",
  effect_ui: "var(--chart-effect-ui)",
};

const FRAMEWORK_ORDER: WebFrameworkResult["id"][] = [
  "exp_ui",
  "vanilla",
  "exp",
  "solid",
  "svelte",
  "effect_ui",
];

function orderedFrameworks(): WebFrameworkResult[] {
  return FRAMEWORK_ORDER.map(
    (id) => WEB_BENCH_FRAMEWORKS.find((f) => f.id === id)!
  );
}

function legendFrameworkLabel(fw: WebFrameworkResult): string {
  if (fw.id === "solid") return `SolidJS ${WEB_BENCH_ENV.solidJs}`;
  if (fw.id === "svelte") return `Svelte ${WEB_BENCH_ENV.svelte}`;
  if (fw.id === "effect_ui") return `Effect UI ${WEB_BENCH_ENV.effectUi}`;
  return fw.name;
}

interface BarRowItem {
  id: string;
  label: React.ReactNode;
  value: number;
  color: string;
  highlight?: boolean;
  valueNode: React.ReactNode;
}

interface BarTick {
  value: number;
  label: string;
  emphasis?: boolean;
}

/**
 * Responsive zero-gap horizontal bar chart built on CSS Grid (max-content / 1fr / max-content).
 * Guarantees identical crisp typography, tight gaps, and subpixel-aligned tick lines at every width.
 */
function HorizontalBarChart({
  rows,
  max,
  ticks,
  ariaLabel,
  barHeight = 20,
}: {
  rows: BarRowItem[];
  max: number;
  ticks: BarTick[];
  ariaLabel: string;
  barHeight?: number;
}) {
  return (
    <div role="img" aria-label={ariaLabel}>
      {/* Desktop / Tablet: exact 3-column grid (label | fluid bar track | value) */}
      <div className="hidden sm:grid sm:grid-cols-[max-content_minmax(0,1fr)_max-content] sm:items-center sm:gap-x-3.5">
        {/* Continuous vertical gridlines spanning all bar rows */}
        <div
          aria-hidden="true"
          className="pointer-events-none relative col-start-2 row-start-1 h-full w-full"
          style={{ gridRowEnd: rows.length + 1 }}
        >
          {ticks.map((t) => {
            const pct = (t.value / max) * 100;
            return (
              <div
                key={t.value}
                className="absolute inset-y-0"
                style={{
                  left: pct >= 100 ? "calc(100% - 1px)" : `${pct}%`,
                  borderLeft: t.emphasis
                    ? "1.25px dashed var(--border-strong)"
                    : "1px solid var(--chart-grid)",
                }}
              />
            );
          })}
        </div>

        {rows.map((row, idx) => {
          const pct = Math.min(100, Math.max(0, (row.value / max) * 100));
          const rowLine = idx + 1;
          return (
            <React.Fragment key={row.id}>
              <div
                className={`col-start-1 whitespace-nowrap text-[12.5px] leading-none ${
                  row.highlight
                    ? "font-semibold text-[var(--ink-primary)]"
                    : "font-medium text-[var(--ink-secondary)]"
                }`}
                style={{ gridRow: rowLine }}
              >
                {row.label}
              </div>

              <div
                className="relative z-10 col-start-2 py-[6px]"
                style={{ gridRow: rowLine }}
              >
                <div
                  className="w-full overflow-hidden rounded-[4px] bg-[var(--chart-track)]"
                  style={{ height: `${barHeight}px` }}
                >
                  <div
                    className="h-full rounded-[4px]"
                    style={{
                      width: `${pct}%`,
                      minWidth: row.value > 0 ? "4px" : "0px",
                      backgroundColor: row.color,
                    }}
                  />
                </div>
              </div>

              <div
                className={`col-start-3 whitespace-nowrap text-right font-mono text-[12px] leading-none tabular-nums ${
                  row.highlight
                    ? "font-semibold text-[var(--accent-pure)]"
                    : "font-medium text-[var(--ink-primary)]"
                }`}
                style={{ gridRow: rowLine }}
              >
                {row.valueNode}
              </div>
            </React.Fragment>
          );
        })}

        {/* Bottom tick axis aligned to exact track column */}
        <div
          aria-hidden="true"
          className="@container relative col-start-2 mt-1.5 h-4 select-none"
          style={{ gridRow: rows.length + 1 }}
        >
          {ticks.map((t, idx) => {
            const pct = (t.value / max) * 100;
            const alignClass =
              idx === 0
                ? "translate-x-0"
                : idx === ticks.length - 1
                  ? "-translate-x-full"
                  : "-translate-x-1/2";
            const hideWhenTight =
              ticks.length >= 5 &&
              idx > 0 &&
              idx < ticks.length - 1 &&
              idx % 2 === 1 &&
              !t.emphasis;
            return (
              <span
                key={t.value}
                className={`absolute top-0 whitespace-nowrap font-mono text-[11px] leading-none tabular-nums ${alignClass} ${
                  hideWhenTight ? "hidden @[300px]:inline" : ""
                } ${
                  t.emphasis ? "text-[var(--ink-secondary)]" : "text-[var(--ink-muted)]"
                }`}
                style={{ left: `${pct}%` }}
              >
                {t.label}
              </span>
            );
          })}
        </div>
      </div>

      {/* Mobile (< 640px): stacked label+value header above full-width bar */}
      <div className="space-y-3 sm:hidden">
        {rows.map((row) => {
          const pct = Math.min(100, Math.max(0, (row.value / max) * 100));
          return (
            <div key={row.id} className="space-y-1">
              <div className="flex items-baseline justify-between gap-2">
                <span
                  className={`text-[12.5px] ${
                    row.highlight
                      ? "font-semibold text-[var(--ink-primary)]"
                      : "font-medium text-[var(--ink-secondary)]"
                  }`}
                >
                  {row.label}
                </span>
                <span
                  className={`font-mono text-[11.5px] tabular-nums ${
                    row.highlight
                      ? "font-semibold text-[var(--accent-pure)]"
                      : "font-medium text-[var(--ink-primary)]"
                  }`}
                >
                  {row.valueNode}
                </span>
              </div>
              <div className="relative h-3.5 w-full overflow-hidden rounded-[3.5px] bg-[var(--chart-track)]">
                {ticks.map((t) => {
                  const tPct = (t.value / max) * 100;
                  return (
                    <div
                      key={t.value}
                      aria-hidden="true"
                      className="pointer-events-none absolute inset-y-0"
                      style={{
                        left: tPct >= 100 ? "calc(100% - 1px)" : `${tPct}%`,
                        borderLeft: t.emphasis
                          ? "1px dashed var(--border-strong)"
                          : "1px solid var(--chart-grid)",
                      }}
                    />
                  );
                })}
                <div
                  className="relative z-10 h-full rounded-[3.5px]"
                  style={{
                    width: `${pct}%`,
                    minWidth: row.value > 0 ? "4px" : "0px",
                    backgroundColor: row.color,
                  }}
                />
              </div>
            </div>
          );
        })}
        <div className="@container relative mt-1 h-4 select-none">
          {ticks.map((t, idx) => {
            const pct = (t.value / max) * 100;
            const alignClass =
              idx === 0
                ? "translate-x-0"
                : idx === ticks.length - 1
                  ? "-translate-x-full"
                  : "-translate-x-1/2";
            const hideWhenTight =
              ticks.length >= 5 &&
              idx > 0 &&
              idx < ticks.length - 1 &&
              idx % 2 === 1 &&
              !t.emphasis;
            return (
              <span
                key={t.value}
                className={`absolute top-0 whitespace-nowrap font-mono text-[10.5px] leading-none tabular-nums ${alignClass} ${
                  hideWhenTight ? "hidden @[300px]:inline" : ""
                } ${
                  t.emphasis ? "text-[var(--ink-secondary)]" : "text-[var(--ink-muted)]"
                }`}
                style={{ left: `${pct}%` }}
              >
                {t.label}
              </span>
            );
          })}
        </div>
      </div>
    </div>
  );
}

/**
 * Real Chromium Head-to-Head DOM Benchmark Chart (GeoMean + Key Operations)
 * Sourced directly from /benchmarks/web/results.json.
 */
export function WebDomComparisonChart() {
  const [view, setView] = React.useState<"geomean" | "ops">("geomean");
  const frameworks = orderedFrameworks();

  const ops: {
    key: keyof WebFrameworkResult["metrics"];
    label: string;
    unit: string;
  }[] = [
    { key: "create1k_ms", label: "Create 1k rows", unit: "ms" },
    { key: "replace1k_ms", label: "Replace 1k rows", unit: "ms" },
    { key: "swapRows_ms", label: "Swap rows (1 <-> 998)", unit: "ms" },
    { key: "removeRow_ms", label: "Remove single row", unit: "ms" },
    { key: "clear1k_ms", label: "Clear 1k rows", unit: "ms" },
    { key: "create10k_ms", label: "Create 10k rows", unit: "ms" },
  ];

  const geoRows: BarRowItem[] = frameworks.map((fw) => {
    const isExp = fw.id === "exp_ui" || fw.id === "exp";
    const isVanilla = fw.id === "vanilla";
    return {
      id: fw.id,
      label: isVanilla ? (
        <>
          <span>{fw.name}</span>
          <span className="ml-1.5 font-mono text-[10.5px] font-normal text-[var(--ink-muted)]">
            baseline
          </span>
        </>
      ) : (
        fw.name
      ),
      value: fw.geoMeanVsVanilla,
      color: FRAMEWORK_COLORS[fw.id],
      highlight: isExp,
      valueNode: `${fw.geoMeanVsVanilla.toFixed(3)}x`,
    };
  });

  const geoTicks: BarTick[] = [0, 0.25, 0.5, 0.75, 1.0, 1.25].map((v) => ({
    value: v,
    label: `${v.toFixed(2)}x`,
    emphasis: v === 1.0,
  }));

  return (
    <div className="overflow-hidden rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)]">
      <div className="flex flex-wrap items-center justify-between gap-3 border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-4 py-3 sm:px-5">
        <div>
          <div className="text-[13.5px] font-semibold tracking-[-0.01em] text-[var(--ink-primary)]">
            Head-to-Head Chromium DOM Benchmarks
          </div>
          <div className="mt-0.5 font-mono text-[11px] leading-[1.4] text-[var(--ink-muted)]">
            Chromium {WEB_BENCH_ENV.chromium} · median of {WEB_BENCH_ENV.runs} runs · lower is faster
          </div>
        </div>

        <div
          role="tablist"
          aria-label="DOM benchmark chart view"
          className="inline-flex rounded-lg border border-[var(--border-hairline)] bg-[var(--bg-canvas)] p-0.5"
        >
          <button
            type="button"
            role="tab"
            aria-selected={view === "geomean"}
            onClick={() => setView("geomean")}
            className={`rounded-md px-2.5 py-1 text-[12px] font-medium transition-colors cursor-pointer ${
              view === "geomean"
                ? "bg-[var(--bg-active)] text-[var(--ink-primary)]"
                : "text-[var(--ink-muted)] hover:text-[var(--ink-primary)]"
            }`}
          >
            GeoMean Score
          </button>
          <button
            type="button"
            role="tab"
            aria-selected={view === "ops"}
            onClick={() => setView("ops")}
            className={`rounded-md px-2.5 py-1 text-[12px] font-medium transition-colors cursor-pointer ${
              view === "ops"
                ? "bg-[var(--bg-active)] text-[var(--ink-primary)]"
                : "text-[var(--ink-muted)] hover:text-[var(--ink-primary)]"
            }`}
          >
            Key Operations (ms)
          </button>
        </div>
      </div>

      <div className="px-4 py-4 sm:px-5">
        {view === "geomean" ? (
          <HorizontalBarChart
            rows={geoRows}
            max={1.25}
            ticks={geoTicks}
            ariaLabel={`Chromium DOM Benchmark Geometric Mean vs Optimized Vanilla JS: ${frameworks
              .map((fw) => `${fw.name} ${fw.geoMeanVsVanilla.toFixed(3)}x`)
              .join(", ")}`}
          />
        ) : (
          <div className="space-y-4">
            <div className="flex flex-wrap items-center gap-x-4 gap-y-1.5 font-mono text-[11.5px] text-[var(--ink-secondary)]">
              {frameworks.map((fw) => (
                <span key={fw.id} className="inline-flex items-center gap-1.5">
                  <span
                    className="h-2.5 w-2.5 rounded-[3px]"
                    style={{ backgroundColor: FRAMEWORK_COLORS[fw.id] }}
                  />
                  <span>{legendFrameworkLabel(fw)}</span>
                </span>
              ))}
            </div>

            <div className="divide-y divide-[var(--border-hairline)]">
              {ops.map((op) => {
                const maxVal = Math.max(...frameworks.map((fw) => fw.metrics[op.key]), 0.1);
                return (
                  <div
                    key={op.key}
                    className="grid grid-cols-1 gap-2 py-3 first:pt-0 last:pb-0 sm:grid-cols-[152px_minmax(0,1fr)] sm:items-center sm:gap-4"
                  >
                    <div className="text-[12.5px] font-medium text-[var(--ink-primary)]">
                      {op.label}
                    </div>
                    <div className="space-y-1.5">
                      {frameworks.map((fw) => {
                        const v = fw.metrics[op.key];
                        const pct = Math.min(100, (v / maxVal) * 100);
                        const isExp = fw.id === "exp_ui" || fw.id === "exp";
                        return (
                          <div
                            key={fw.id}
                            className="grid grid-cols-[minmax(0,1fr)_64px] items-center gap-3"
                          >
                            <div className="h-[9px] w-full overflow-hidden rounded-[2.5px] bg-[var(--chart-track)]">
                              <div
                                className="h-full rounded-[2.5px]"
                                style={{
                                  width: `${pct}%`,
                                  minWidth: "4px",
                                  backgroundColor: FRAMEWORK_COLORS[fw.id],
                                }}
                              />
                            </div>
                            <span
                              className={`text-right font-mono text-[11px] leading-none tabular-nums ${
                                isExp
                                  ? "font-semibold text-[var(--accent-pure)]"
                                  : "text-[var(--ink-muted)]"
                              }`}
                            >
                              {v.toFixed(1)} {op.unit}
                            </span>
                          </div>
                        );
                      })}
                    </div>
                  </div>
                );
              })}
            </div>
          </div>
        )}
      </div>
    </div>
  );
}

/**
 * Reactive Diamond Fan-Out Chart (10,000 glitch-free updates)
 */
export function ReactiveDiamondChart() {
  const byId = Object.fromEntries(WEB_BENCH_FRAMEWORKS.map((f) => [f.id, f])) as Record<
    WebFrameworkResult["id"],
    WebFrameworkResult
  >;
  const expUiMs = byId.exp_ui.metrics.diamond10k_ms;
  const expMs = byId.exp.metrics.diamond10k_ms;
  const solidMs = byId.solid.metrics.diamond10k_ms;
  const effectUiMs = byId.effect_ui.metrics.diamond10k_ms;
  const svelteMs = byId.svelte.metrics.diamond10k_ms;

  const entries = [
    { id: "exp_ui" as const, label: "Exp UI Signals", ms: expUiMs, highlight: true },
    { id: "exp" as const, label: "Exp (manual)", ms: expMs, highlight: true },
    { id: "solid" as const, label: `SolidJS ${WEB_BENCH_ENV.solidJs}`, ms: solidMs, highlight: false },
    { id: "effect_ui" as const, label: `Effect UI ${WEB_BENCH_ENV.effectUi}`, ms: effectUiMs, highlight: false },
    { id: "svelte" as const, label: `Svelte ${WEB_BENCH_ENV.svelte}`, ms: svelteMs, highlight: false },
  ];

  const rows: BarRowItem[] = entries.map((e) => ({
    id: e.id,
    label: e.label,
    value: e.ms,
    color: FRAMEWORK_COLORS[e.id],
    highlight: e.highlight,
    valueNode: (
      <span className="inline-flex items-baseline gap-1.5">
        <span>{e.ms.toFixed(2)} ms</span>
        <span
          className={`inline-block w-[54px] text-right ${
            e.highlight ? "text-[var(--accent-pure)]" : "font-normal text-[var(--ink-muted)]"
          }`}
        >
          ({(e.ms / expUiMs).toFixed(2)}x)
        </span>
      </span>
    ),
  }));

  const ticks: BarTick[] = [0, 15, 30, 45, 60, 75].map((v) => ({
    value: v,
    label: `${v} ms`,
  }));

  return (
    <div className="overflow-hidden rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)]">
      <div className="border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-4 py-3 sm:px-5">
        <div className="text-[13.5px] font-semibold tracking-[-0.01em] text-[var(--ink-primary)]">
          Reactive Diamond Fan-Out (10,000 Glitch-Free Updates)
        </div>
        <div className="mt-0.5 font-mono text-[11px] leading-[1.4] text-[var(--ink-muted)]">
          Push-pull dependency propagation · lower is faster
        </div>
      </div>
      <div className="px-4 py-4 sm:px-5">
        <HorizontalBarChart
          rows={rows}
          max={75}
          ticks={ticks}
          ariaLabel={`Reactive Diamond Fan-Out (10,000 updates): ${entries
            .map((e) => `${e.label} ${e.ms.toFixed(2)} ms`)
            .join(", ")}`}
        />
      </div>
    </div>
  );
}

/**
 * Paired Memory Footprint & Production Bundle Size Charts
 */
export function MemoryAndBundleCharts() {
  const frameworks = orderedFrameworks();

  const heapRows: BarRowItem[] = frameworks.map((fw) => ({
    id: fw.id,
    label: fw.name,
    value: fw.metrics.heap_delta_1k_mb,
    color: FRAMEWORK_COLORS[fw.id],
    highlight: fw.id === "exp_ui" || fw.id === "exp",
    valueNode: `+${fw.metrics.heap_delta_1k_mb.toFixed(2)} MB`,
  }));

  const heapTicks: BarTick[] = [0, 0.5, 1.0, 1.5, 2.0].map((v) => ({
    value: v,
    label: `${v.toFixed(1)} MB`,
  }));

  const bundleRows: BarRowItem[] = frameworks.map((fw) => ({
    id: fw.id,
    label: fw.name,
    value: fw.gzipBytes / 1000,
    color: FRAMEWORK_COLORS[fw.id],
    highlight: fw.id === "exp_ui" || fw.id === "exp",
    valueNode: `${(fw.gzipBytes / 1000).toFixed(1)} KB`,
  }));

  const bundleTicks: BarTick[] = [0, 25, 50, 75, 100].map((v) => ({
    value: v,
    label: `${v} KB`,
  }));

  return (
    <div className="@container">
      <div className="grid grid-cols-1 gap-5 @4xl:grid-cols-2">
        <div className="flex min-w-0 flex-col overflow-hidden rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)]">
          <div className="border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-4 py-3 sm:px-5">
            <div className="text-[13.5px] font-semibold tracking-[-0.01em] text-[var(--ink-primary)]">
              Memory Footprint (Heap Delta at 1k Rows)
            </div>
            <div className="mt-0.5 font-mono text-[11px] leading-[1.4] text-[var(--ink-muted)]">
              CDP HeapProfiler post-GC · lower is smaller
            </div>
          </div>
          <div className="flex-1 px-4 py-4 sm:px-5">
            <HorizontalBarChart
              rows={heapRows}
              max={2.0}
              ticks={heapTicks}
              barHeight={18}
              ariaLabel={`Heap Delta at 1,000 rows: ${frameworks
                .map((fw) => `${fw.name} +${fw.metrics.heap_delta_1k_mb.toFixed(2)} MB`)
                .join(", ")}`}
            />
          </div>
        </div>

        <div className="flex min-w-0 flex-col overflow-hidden rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)]">
          <div className="border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-4 py-3 sm:px-5">
            <div className="text-[13.5px] font-semibold tracking-[-0.01em] text-[var(--ink-primary)]">
              Production Bundle Size (Gzipped)
            </div>
            <div className="mt-0.5 font-mono text-[11px] leading-[1.4] text-[var(--ink-muted)]">
              esbuild {WEB_BENCH_ENV.esbuild} + gzip · lower is smaller
            </div>
          </div>
          <div className="flex-1 px-4 py-4 sm:px-5">
            <HorizontalBarChart
              rows={bundleRows}
              max={100}
              ticks={bundleTicks}
              barHeight={18}
              ariaLabel={`Production Gzipped Bundle Size: ${frameworks
                .map((fw) => `${fw.name} ${(fw.gzipBytes / 1000).toFixed(1)} KB`)
                .join(", ")}`}
            />
          </div>
        </div>
      </div>
    </div>
  );
}

/**
 * Effect v4 B5 Parity Proportional Bar Chart (Exp vs effect@4.2.0)
 */
export function EffectTsComparisonChart() {
  const rows = [
    {
      label: "Wall time (V8, Node 24)",
      expRatio: EFFECT_TS_B5.v8Ratio,
      ratioText: `${EFFECT_TS_B5.v8Ratio.toFixed(3)}x`,
      deltaText: `(${EFFECT_TS_B5.v8Speedup} faster)`,
    },
    {
      label: "Wall time (JSC, Bun 1.3)",
      expRatio: EFFECT_TS_B5.jscRatio,
      ratioText: `${EFFECT_TS_B5.jscRatio.toFixed(3)}x`,
      deltaText: `(${EFFECT_TS_B5.jscSpeedup} faster)`,
    },
    {
      label: "JS heap allocations (V8)",
      expRatio: EFFECT_TS_B5.heapRatio,
      ratioText: `${EFFECT_TS_B5.heapRatio.toFixed(3)}x`,
      deltaText: `(${EFFECT_TS_B5.heapReduction} fewer)`,
    },
    {
      label: "Gzipped bundle size",
      expRatio: EFFECT_TS_B5.bundleRatio,
      ratioText: `${EFFECT_TS_B5.bundleRatio.toFixed(3)}x`,
      deltaText: `(${EFFECT_TS_B5.bundleReduction} smaller)`,
    },
  ];
  const ticks = [0, 0.25, 0.5, 0.75, 1.0];

  return (
    <div className="overflow-hidden rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)]">
      <div className="flex flex-wrap items-center justify-between gap-2 border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-4 py-3 sm:px-5">
        <div>
          <div className="text-[13.5px] font-semibold tracking-[-0.01em] text-[var(--ink-primary)]">
            B5 Parity Workload: Exp vs {EFFECT_TS_B5.baselineVersion}
          </div>
          <div className="mt-0.5 font-mono text-[11px] leading-[1.4] text-[var(--ink-muted)]">
            DI layers + error narrowing + scoped cleanup + concurrency · normalized to Effect v4 = 1.000x
          </div>
        </div>
        <div className="flex items-center gap-4 font-mono text-[11px] text-[var(--ink-muted)]">
          <span className="inline-flex items-center gap-1.5">
            <span className="h-2.5 w-2.5 rounded-[3px] bg-[var(--chart-exp)]" />
            Exp
          </span>
          <span className="inline-flex items-center gap-1.5">
            <span className="h-2.5 w-2.5 rounded-[3px] bg-[var(--chart-effectts)] opacity-55" />
            {EFFECT_TS_B5.baselineVersion} (1.000x)
          </span>
        </div>
      </div>

      <div className="px-4 py-4 sm:px-5">
        <div className="hidden sm:grid sm:grid-cols-[max-content_minmax(0,1fr)_max-content] sm:items-center sm:gap-x-4">
          <div
            aria-hidden="true"
            className="pointer-events-none relative col-start-2 row-start-1 h-full w-full"
            style={{ gridRowEnd: rows.length + 1 }}
          >
            {ticks.map((t) => (
              <div
                key={t}
                className="absolute inset-y-0"
                style={{
                  left: t >= 1 ? "calc(100% - 1px)" : `${t * 100}%`,
                  borderLeft: "1px solid var(--chart-grid)",
                }}
              />
            ))}
          </div>

          {rows.map((r, idx) => {
            const rowLine = idx + 1;
            const pct = Math.min(100, Math.max(1.5, r.expRatio * 100));
            return (
              <React.Fragment key={r.label}>
                <div
                  className="col-start-1 whitespace-nowrap text-[12.5px] font-medium text-[var(--ink-primary)]"
                  style={{ gridRow: rowLine }}
                >
                  {r.label}
                </div>
                <div
                  className="relative z-10 col-start-2 space-y-1 py-[7px]"
                  style={{ gridRow: rowLine }}
                >
                  <div className="h-[11px] w-full overflow-hidden rounded-[3px] bg-[var(--chart-track)]">
                    <div
                      className="h-full rounded-[3px] bg-[var(--chart-exp)]"
                      style={{ width: `${pct}%` }}
                    />
                  </div>
                  <div className="h-[9px] w-full rounded-[3px] bg-[var(--chart-effectts)] opacity-40" />
                </div>
                <div
                  className="col-start-3 whitespace-nowrap text-right font-mono text-[12px] tabular-nums"
                  style={{ gridRow: rowLine }}
                >
                  <span className="font-semibold text-[var(--accent-pure)]">{r.ratioText}</span>
                  <span className="ml-1.5 inline-block w-[102px] text-right font-medium text-[var(--ink-secondary)]">
                    {r.deltaText}
                  </span>
                </div>
              </React.Fragment>
            );
          })}

          <div
            aria-hidden="true"
            className="relative col-start-2 mt-1.5 h-4 select-none"
            style={{ gridRow: rows.length + 1 }}
          >
            {ticks.map((t, idx) => {
              const alignClass =
                idx === 0
                  ? "translate-x-0"
                  : idx === ticks.length - 1
                    ? "-translate-x-full"
                    : "-translate-x-1/2";
              return (
                <span
                  key={t}
                  className={`absolute top-0 whitespace-nowrap font-mono text-[11px] leading-none tabular-nums text-[var(--ink-muted)] ${alignClass}`}
                  style={{ left: `${t * 100}%` }}
                >
                  {Math.round(t * 100)}%
                </span>
              );
            })}
          </div>
        </div>

        {/* Mobile stacked */}
        <div className="space-y-3.5 sm:hidden">
          {rows.map((r) => (
            <div key={r.label} className="space-y-1.5">
              <div className="flex items-baseline justify-between gap-2">
                <span className="text-[12.5px] font-medium text-[var(--ink-primary)]">
                  {r.label}
                </span>
                <span className="font-mono text-[11.5px] tabular-nums">
                  <span className="font-semibold text-[var(--accent-pure)]">{r.ratioText}</span>{" "}
                  <span className="text-[var(--ink-secondary)]">{r.deltaText}</span>
                </span>
              </div>
              <div className="space-y-1">
                <div className="h-[10px] w-full overflow-hidden rounded-[3px] bg-[var(--chart-track)]">
                  <div
                    className="h-full rounded-[3px] bg-[var(--chart-exp)]"
                    style={{ width: `${Math.min(100, Math.max(2, r.expRatio * 100))}%` }}
                  />
                </div>
                <div className="h-[8px] w-full rounded-[3px] bg-[var(--chart-effectts)] opacity-40" />
              </div>
            </div>
          ))}
        </div>
      </div>
    </div>
  );
}

/**
 * Compiler JS Lowering Overhead Chart (B1, B3, B4 vs 1.00x hand-written JS baseline)
 */
export function CompilerOverheadChart() {
  const rows = [
    { id: "B1 Pure Compute", v8: 0.992, jsc: 1.006 },
    { id: "B3 Service Handler", v8: 1.0, jsc: 1.002 },
    { id: "B4 Sync Fail<E>", v8: 0.931, jsc: 0.666 },
  ];
  const maxVal = 1.2;
  const ticks = [0, 0.25, 0.5, 0.75, 1.0, 1.2];

  return (
    <div className="overflow-hidden rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)]">
      <div className="flex flex-wrap items-center justify-between gap-2 border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-4 py-3 sm:px-5">
        <div>
          <div className="text-[13.5px] font-semibold tracking-[-0.01em] text-[var(--ink-primary)]">
            JS Lowering Overhead vs Hand-Written ES2022+ Baseline
          </div>
          <div className="mt-0.5 font-mono text-[11px] leading-[1.4] text-[var(--ink-muted)]">
            10 warmed-up runs · dashed rule marks 1.00x hand-written JS floor
          </div>
        </div>
        <div className="flex items-center gap-4 font-mono text-[11px] text-[var(--ink-muted)]">
          <span className="inline-flex items-center gap-1.5">
            <span className="h-2.5 w-2.5 rounded-[3px] bg-[var(--chart-exp)]" />
            V8 (Node 24)
          </span>
          <span className="inline-flex items-center gap-1.5">
            <span className="h-2.5 w-2.5 rounded-[3px] bg-[var(--chart-solid)]" />
            JSC (Bun 1.3)
          </span>
        </div>
      </div>

      <div className="px-4 py-4 sm:px-5">
        <div className="hidden sm:grid sm:grid-cols-[max-content_minmax(0,1fr)_max-content] sm:items-center sm:gap-x-4">
          <div
            aria-hidden="true"
            className="pointer-events-none relative col-start-2 row-start-1 h-full w-full"
            style={{ gridRowEnd: rows.length + 1 }}
          >
            {ticks.map((t) => {
              const pct = (t / maxVal) * 100;
              return (
                <div
                  key={t}
                  className="absolute inset-y-0"
                  style={{
                    left: pct >= 100 ? "calc(100% - 1px)" : `${pct}%`,
                    borderLeft:
                      t === 1.0
                        ? "1.25px dashed var(--border-strong)"
                        : "1px solid var(--chart-grid)",
                  }}
                />
              );
            })}
          </div>

          {rows.map((r, idx) => {
            const rowLine = idx + 1;
            return (
              <React.Fragment key={r.id}>
                <div
                  className="col-start-1 whitespace-nowrap text-[12.5px] font-medium text-[var(--ink-primary)]"
                  style={{ gridRow: rowLine }}
                >
                  {r.id}
                </div>
                <div
                  className="relative z-10 col-start-2 space-y-1.5 py-[7px]"
                  style={{ gridRow: rowLine }}
                >
                  <div className="h-[11px] w-full overflow-hidden rounded-[3px] bg-[var(--chart-track)]">
                    <div
                      className="h-full rounded-[3px] bg-[var(--chart-exp)]"
                      style={{ width: `${Math.min(100, (r.v8 / maxVal) * 100)}%` }}
                    />
                  </div>
                  <div className="h-[11px] w-full overflow-hidden rounded-[3px] bg-[var(--chart-track)]">
                    <div
                      className="h-full rounded-[3px] bg-[var(--chart-solid)]"
                      style={{ width: `${Math.min(100, (r.jsc / maxVal) * 100)}%` }}
                    />
                  </div>
                </div>
                <div
                  className="col-start-3 space-y-1 py-[7px] text-right font-mono text-[11.5px] leading-[11px] tabular-nums"
                  style={{ gridRow: rowLine }}
                >
                  <div>
                    <span className="font-semibold text-[var(--accent-pure)]">
                      {r.v8.toFixed(3)}x
                    </span>
                    <span className="ml-1.5 inline-block w-[26px] text-left text-[var(--ink-muted)]">
                      V8
                    </span>
                  </div>
                  <div>
                    <span className="font-medium text-[var(--accent-effect)]">
                      {r.jsc.toFixed(3)}x
                    </span>
                    <span className="ml-1.5 inline-block w-[26px] text-left text-[var(--ink-muted)]">
                      JSC
                    </span>
                  </div>
                </div>
              </React.Fragment>
            );
          })}

          <div
            aria-hidden="true"
            className="relative col-start-2 mt-1.5 h-4 select-none"
            style={{ gridRow: rows.length + 1 }}
          >
            {ticks.map((t, idx) => {
              const alignClass =
                idx === 0
                  ? "translate-x-0"
                  : idx === ticks.length - 1
                    ? "-translate-x-full"
                    : "-translate-x-1/2";
              return (
                <span
                  key={t}
                  className={`absolute top-0 whitespace-nowrap font-mono text-[11px] leading-none tabular-nums ${alignClass} ${
                    t === 1.0 ? "text-[var(--ink-secondary)]" : "text-[var(--ink-muted)]"
                  }`}
                  style={{ left: `${(t / maxVal) * 100}%` }}
                >
                  {t.toFixed(2)}x
                </span>
              );
            })}
          </div>
        </div>

        {/* Mobile stacked */}
        <div className="space-y-3.5 sm:hidden">
          {rows.map((r) => (
            <div key={r.id} className="space-y-1.5">
              <div className="flex items-baseline justify-between gap-2">
                <span className="text-[12.5px] font-medium text-[var(--ink-primary)]">{r.id}</span>
                <span className="font-mono text-[11px] tabular-nums">
                  <span className="font-semibold text-[var(--accent-pure)]">
                    {r.v8.toFixed(3)}x V8
                  </span>
                  <span className="mx-1 text-[var(--ink-muted)]">·</span>
                  <span className="font-medium text-[var(--accent-effect)]">
                    {r.jsc.toFixed(3)}x JSC
                  </span>
                </span>
              </div>
              <div className="space-y-1">
                <div className="h-[10px] w-full overflow-hidden rounded-[3px] bg-[var(--chart-track)]">
                  <div
                    className="h-full rounded-[3px] bg-[var(--chart-exp)]"
                    style={{ width: `${Math.min(100, (r.v8 / maxVal) * 100)}%` }}
                  />
                </div>
                <div className="h-[10px] w-full overflow-hidden rounded-[3px] bg-[var(--chart-track)]">
                  <div
                    className="h-full rounded-[3px] bg-[var(--chart-solid)]"
                    style={{ width: `${Math.min(100, (r.jsc / maxVal) * 100)}%` }}
                  />
                </div>
              </div>
            </div>
          ))}
        </div>
      </div>
    </div>
  );
}

const FULLSTACK_CHART_COLORS: Record<FullStackBenchWorkload["id"], string> = {
  W2_http_router: "var(--chart-exp)",
  W4_ui_kit: "var(--chart-exp-ui)",
  W4b_ui_kit_headless_env: "var(--chart-solid)",
  W3_durable: "var(--chart-effect-ui)",
  W1_schema: "var(--chart-svelte)",
};

const FULLSTACK_SHORT_NAMES: Record<FullStackBenchWorkload["id"], string> = {
  W2_http_router: "W2 · HTTP Router + Auth",
  W4_ui_kit: "W4 · UI Kit (O(1) Host)",
  W4b_ui_kit_headless_env: "W4b · UI Kit (Headless)",
  W3_durable: "W3 · Durable RPC + Idem",
  W1_schema: "W1 · Schema Codec",
};

/**
 * Full-Stack Ecosystem Floor Benchmark Chart (Throughput ops/s + Gzipped Bundle Size)
 * Sourced directly from /benchmarks/fullstack/results.json.
 */
export function FullStackFloorChart() {
  const [view, setView] = React.useState<"throughput" | "bundle">("throughput");

  const throughputRows: BarRowItem[] = FULLSTACK_BENCH_WORKLOADS.map((w) => ({
    id: w.id,
    label: FULLSTACK_SHORT_NAMES[w.id],
    value: w.exp.opsPerSec / 1000,
    color: FULLSTACK_CHART_COLORS[w.id],
    highlight: w.id === "W2_http_router" || w.id === "W4_ui_kit",
    valueNode: (
      <span className="inline-flex items-baseline gap-1.5">
        <span>{Math.round(w.exp.opsPerSec / 1000).toLocaleString("en-US")}k/s</span>
        <span className="inline-block w-[68px] text-right font-normal text-[var(--ink-muted)]">
          ({w.exp.medianNsPerOp >= 1000
            ? `${(w.exp.medianNsPerOp / 1000).toFixed(2)} µs`
            : `${w.exp.medianNsPerOp.toFixed(0)} ns`})
        </span>
      </span>
    ),
  }));

  const throughputTicks: BarTick[] = [0, 300, 600, 900, 1200].map((v) => ({
    value: v,
    label: v === 0 ? "0" : v >= 1000 ? `${(v / 1000).toFixed(1)}M` : `${v}k`,
  }));

  const bundleRows: BarRowItem[] = FULLSTACK_BENCH_WORKLOADS.map((w) => ({
    id: w.id,
    label: FULLSTACK_SHORT_NAMES[w.id],
    value: w.exp.gzBytes / 1000,
    color: FULLSTACK_CHART_COLORS[w.id],
    highlight: w.id === "W2_http_router" || w.id === "W3_durable",
    valueNode: (
      <span className="inline-flex items-baseline gap-1.5">
        <span>{(w.exp.gzBytes / 1000).toFixed(1)} KB</span>
        <span className="inline-block w-[74px] text-right font-normal text-[var(--ink-muted)]">
          ({w.compileMs.toFixed(1)} ms)
        </span>
      </span>
    ),
  }));

  const bundleTicks: BarTick[] = [0, 3, 6, 9, 12].map((v) => ({
    value: v,
    label: `${v} KB`,
  }));

  return (
    <div className="overflow-hidden rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)]">
      <div className="flex flex-wrap items-center justify-between gap-3 border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-4 py-3 sm:px-5">
        <div>
          <div className="text-[13.5px] font-semibold tracking-[-0.01em] text-[var(--ink-primary)]">
            Full-Stack Ecosystem Benchmarks (Compiled EXP)
          </div>
          <div className="mt-0.5 font-mono text-[11px] leading-[1.4] text-[var(--ink-muted)]">
            {FULLSTACK_BENCH_ENV.runtime} · {FULLSTACK_BENCH_ENV.rounds} GC-isolated rounds ·{" "}
            {view === "throughput" ? "higher is faster" : "esbuild min + gzip (cold compile ms)"}
          </div>
        </div>

        <div
          role="tablist"
          aria-label="Full-stack benchmark chart view"
          className="inline-flex rounded-lg border border-[var(--border-hairline)] bg-[var(--bg-canvas)] p-0.5"
        >
          <button
            type="button"
            role="tab"
            aria-selected={view === "throughput"}
            onClick={() => setView("throughput")}
            className={`rounded-md px-2.5 py-1 text-[12px] font-medium transition-colors cursor-pointer ${
              view === "throughput"
                ? "bg-[var(--bg-active)] text-[var(--ink-primary)]"
                : "text-[var(--ink-muted)] hover:text-[var(--ink-primary)]"
            }`}
          >
            Throughput (ops/s)
          </button>
          <button
            type="button"
            role="tab"
            aria-selected={view === "bundle"}
            onClick={() => setView("bundle")}
            className={`rounded-md px-2.5 py-1 text-[12px] font-medium transition-colors cursor-pointer ${
              view === "bundle"
                ? "bg-[var(--bg-active)] text-[var(--ink-primary)]"
                : "text-[var(--ink-muted)] hover:text-[var(--ink-primary)]"
            }`}
          >
            Bundle (KB gz)
          </button>
        </div>
      </div>

      <div className="px-4 py-4 sm:px-5">
        {view === "throughput" ? (
          <HorizontalBarChart
            rows={throughputRows}
            max={1200}
            ticks={throughputTicks}
            ariaLabel={`Full-Stack EXP Throughput: ${FULLSTACK_BENCH_WORKLOADS.map(
              (w) => `${FULLSTACK_SHORT_NAMES[w.id]} ${w.exp.opsPerSec.toLocaleString("en-US")} ops/s`
            ).join(", ")}`}
          />
        ) : (
          <HorizontalBarChart
            rows={bundleRows}
            max={12}
            ticks={bundleTicks}
            ariaLabel={`Full-Stack EXP Gzipped Bundle Sizes: ${FULLSTACK_BENCH_WORKLOADS.map(
              (w) => `${FULLSTACK_SHORT_NAMES[w.id]} ${(w.exp.gzBytes / 1000).toFixed(1)} KB gz`
            ).join(", ")}`}
          />
        )}
      </div>
    </div>
  );
}
