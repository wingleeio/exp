import * as React from "react";
import {
  EFFECT_TS_B5,
  WEB_BENCH_ENV,
  WEB_BENCH_FRAMEWORKS,
  type WebFrameworkResult,
} from "../data/benchmarks";

const FRAMEWORK_COLORS: Record<WebFrameworkResult["id"], string> = {
  exp: "var(--chart-exp)",
  vanilla: "var(--chart-vanilla)",
  solid: "var(--chart-solid)",
  svelte: "var(--chart-svelte)",
  effect_ui: "var(--chart-effect-ui)",
};

const FRAMEWORK_ORDER: WebFrameworkResult["id"][] = [
  "exp",
  "vanilla",
  "solid",
  "svelte",
  "effect_ui",
];

function orderedFrameworks(): WebFrameworkResult[] {
  return FRAMEWORK_ORDER.map(
    (id) => WEB_BENCH_FRAMEWORKS.find((f) => f.id === id)!
  );
}

/**
 * Real Chromium Head-to-Head DOM Benchmark SVG Chart (GeoMean + Key Operations)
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

  return (
    <div className="overflow-hidden rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)]">
      <div className="flex flex-wrap items-center justify-between gap-3 border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-4 py-3">
        <div>
          <div className="text-[13.5px] font-semibold text-[var(--ink-primary)]">
            Head-to-Head Chromium DOM Benchmarks
          </div>
          <div className="font-mono text-[11px] text-[var(--ink-muted)]">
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

      <div className="p-4 sm:p-5">
        {view === "geomean" ? (
          <svg
            viewBox="0 0 680 250"
            className="w-full h-auto block"
            role="img"
            aria-labelledby="dom-geomean-title dom-geomean-desc"
          >
            <title id="dom-geomean-title">
              Chromium DOM Benchmark Geometric Mean vs Optimized Vanilla JS
            </title>
            <desc id="dom-geomean-desc">
              Lower is better.{" "}
              {frameworks
                .map((fw) => `${fw.name} scores ${fw.geoMeanVsVanilla.toFixed(3)}x`)
                .join(", ")}
              .
            </desc>

            {/* Gridlines at 0.0, 0.5, 1.0, 1.25 */}
            {[0, 0.5, 1.0, 1.25].map((tick) => {
              const x = 152 + (tick / 1.35) * 410;
              const isBaseline = tick === 1.0;
              return (
                <g key={tick}>
                  <line
                    x1={x}
                    y1={12}
                    x2={x}
                    y2={214}
                    stroke={isBaseline ? "var(--border-strong)" : "var(--chart-grid)"}
                    strokeDasharray={isBaseline ? "4 3" : undefined}
                    strokeWidth={isBaseline ? 1.25 : 1}
                  />
                  <text
                    x={x}
                    y={234}
                    textAnchor="middle"
                    fill={isBaseline ? "var(--ink-secondary)" : "var(--ink-muted)"}
                    fontSize="11"
                    fontFamily="var(--font-mono)"
                  >
                    {tick.toFixed(2)}x
                  </text>
                </g>
              );
            })}

            {frameworks.map((fw, idx) => {
              const y = 24 + idx * 38;
              const barW = (fw.geoMeanVsVanilla / 1.35) * 410;
              const isExp = fw.id === "exp";
              const note =
                fw.id === "vanilla"
                  ? "1.000x (baseline)"
                  : `${fw.geoMeanVsVanilla.toFixed(3)}x`;
              return (
                <g key={fw.id}>
                  <text
                    x={140}
                    y={y + 15}
                    textAnchor="end"
                    fill={isExp ? "var(--ink-primary)" : "var(--ink-secondary)"}
                    fontSize="12.5"
                    fontWeight={isExp ? "600" : "500"}
                    fontFamily="var(--font-sans)"
                  >
                    {fw.name}
                  </text>
                  <rect
                    x={152}
                    y={y}
                    width={410}
                    height={22}
                    rx={4}
                    fill="var(--chart-track)"
                  />
                  <rect
                    x={152}
                    y={y}
                    width={Math.max(4, barW)}
                    height={22}
                    rx={4}
                    fill={FRAMEWORK_COLORS[fw.id]}
                  />
                  <text
                    x={152 + barW + 9}
                    y={y + 15}
                    fill={isExp ? "var(--accent-pure)" : "var(--ink-primary)"}
                    fontSize="11.5"
                    fontWeight={isExp ? "600" : "500"}
                    fontFamily="var(--font-mono)"
                  >
                    {note}
                  </text>
                </g>
              );
            })}
          </svg>
        ) : (
          <div className="space-y-4">
            {/* Compact legend */}
            <div className="flex flex-wrap items-center gap-4 text-[11.5px] font-mono text-[var(--ink-secondary)]">
              {frameworks.map((fw) => (
                <span key={fw.id} className="inline-flex items-center gap-1.5">
                  <span
                    className="h-2.5 w-2.5 rounded-[3px]"
                    style={{ backgroundColor: FRAMEWORK_COLORS[fw.id] }}
                  />
                  <span>
                    {fw.name}
                    {fw.id === "solid"
                      ? ` ${WEB_BENCH_ENV.solidJs}`
                      : fw.id === "svelte"
                        ? ` ${WEB_BENCH_ENV.svelte}`
                        : fw.id === "effect_ui"
                          ? ` ${WEB_BENCH_ENV.effectUi}`
                          : ""}
                  </span>
                </span>
              ))}
            </div>

            <svg
              viewBox="0 0 680 412"
              className="w-full h-auto block"
              role="img"
              aria-labelledby="dom-ops-title dom-ops-desc"
            >
              <title id="dom-ops-title">Key Chromium DOM Operations Comparison in Milliseconds</title>
              <desc id="dom-ops-desc">
                Grouped horizontal bar chart normalized per operation showing median milliseconds
                for Exp, Vanilla JS, SolidJS {WEB_BENCH_ENV.solidJs}, Svelte {WEB_BENCH_ENV.svelte},
                and Effect UI {WEB_BENCH_ENV.effectUi} across 6 DOM operations.
              </desc>

              {ops.map((op, opIdx) => {
                const groupY = 6 + opIdx * 68;
                const vals = frameworks.map((fw) => fw.metrics[op.key]);
                const maxVal = Math.max(...vals, 0.1);
                return (
                  <g key={op.key}>
                    {opIdx > 0 && (
                      <line
                        x1={0}
                        y1={groupY - 5}
                        x2={680}
                        y2={groupY - 5}
                        stroke="var(--chart-grid)"
                      />
                    )}
                    <text
                      x={142}
                      y={groupY + 31}
                      textAnchor="end"
                      fill="var(--ink-primary)"
                      fontSize="12"
                      fontWeight="500"
                      fontFamily="var(--font-sans)"
                    >
                      {op.label}
                    </text>

                    {frameworks.map((fw, fIdx) => {
                      const v = fw.metrics[op.key];
                      const barY = groupY + fIdx * 11;
                      const w = (v / maxVal) * 428;
                      const isExp = fw.id === "exp";
                      return (
                        <g key={fw.id}>
                          <rect
                            x={154}
                            y={barY}
                            width={428}
                            height={8.5}
                            rx={2.5}
                            fill="var(--chart-track)"
                          />
                          <rect
                            x={154}
                            y={barY}
                            width={Math.max(3, w)}
                            height={8.5}
                            rx={2.5}
                            fill={FRAMEWORK_COLORS[fw.id]}
                          />
                          <text
                            x={590}
                            y={barY + 7.5}
                            fill={isExp ? "var(--accent-pure)" : "var(--ink-muted)"}
                            fontSize="10"
                            fontWeight={isExp ? "600" : "400"}
                            fontFamily="var(--font-mono)"
                          >
                            {v.toFixed(1)} {op.unit}
                          </text>
                        </g>
                      );
                    })}
                  </g>
                );
              })}
            </svg>
          </div>
        )}
      </div>
    </div>
  );
}

/**
 * Reactive Diamond Fan-Out SVG Chart (10,000 glitch-free updates)
 */
export function ReactiveDiamondChart() {
  const byId = Object.fromEntries(WEB_BENCH_FRAMEWORKS.map((f) => [f.id, f])) as Record<
    WebFrameworkResult["id"],
    WebFrameworkResult
  >;
  const expMs = byId.exp.metrics.diamond10k_ms;
  const solidMs = byId.solid.metrics.diamond10k_ms;
  const effectUiMs = byId.effect_ui.metrics.diamond10k_ms;
  const svelteMs = byId.svelte.metrics.diamond10k_ms;
  const rows = [
    {
      id: "exp" as const,
      label: "Exp Signals",
      ms: expMs,
      note: `${expMs.toFixed(2)} ms (1.00x)`,
    },
    {
      id: "solid" as const,
      label: `SolidJS ${WEB_BENCH_ENV.solidJs}`,
      ms: solidMs,
      note: `${solidMs.toFixed(2)} ms (${(solidMs / expMs).toFixed(2)}x)`,
    },
    {
      id: "effect_ui" as const,
      label: `Effect UI ${WEB_BENCH_ENV.effectUi}`,
      ms: effectUiMs,
      note: `${effectUiMs.toFixed(2)} ms (${(effectUiMs / expMs).toFixed(2)}x)`,
    },
    {
      id: "svelte" as const,
      label: `Svelte ${WEB_BENCH_ENV.svelte}`,
      ms: svelteMs,
      note: `${svelteMs.toFixed(2)} ms (${(svelteMs / expMs).toFixed(2)}x)`,
    },
  ];
  const maxMs = 40;

  return (
    <div className="overflow-hidden rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)]">
      <div className="border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-4 py-3">
        <div className="text-[13.5px] font-semibold text-[var(--ink-primary)]">
          Reactive Diamond Fan-Out (10,000 Glitch-Free Updates)
        </div>
        <div className="font-mono text-[11px] text-[var(--ink-muted)]">
          Push-pull dependency propagation (Exp Signals vs SolidJS, Effect Reactivity Atom, and Svelte 5 runes) · lower is faster
        </div>
      </div>
      <div className="p-4 sm:p-5">
        <svg
          viewBox="0 0 680 188"
          className="w-full h-auto block"
          role="img"
          aria-labelledby="diamond-title diamond-desc"
        >
          <title id="diamond-title">Reactive Diamond Fan-Out Benchmark (10,000 updates)</title>
          <desc id="diamond-desc">
            Exp completes 10,000 glitch-free diamond signal updates in {expMs.toFixed(2)} ms,
            SolidJS {WEB_BENCH_ENV.solidJs} in {solidMs.toFixed(2)} ms, Effect UI{" "}
            {WEB_BENCH_ENV.effectUi} in {effectUiMs.toFixed(2)} ms, and Svelte{" "}
            {WEB_BENCH_ENV.svelte} in {svelteMs.toFixed(2)} ms.
          </desc>

          {[0, 10, 20, 30, 40].map((tick) => {
            const x = 148 + (tick / maxMs) * 400;
            return (
              <g key={tick}>
                <line x1={x} y1={8} x2={x} y2={156} stroke="var(--chart-grid)" />
                <text
                  x={x}
                  y={176}
                  textAnchor="middle"
                  fill="var(--ink-muted)"
                  fontSize="11"
                  fontFamily="var(--font-mono)"
                >
                  {tick} ms
                </text>
              </g>
            );
          })}

          {rows.map((r, idx) => {
            const y = 16 + idx * 34;
            const w = (r.ms / maxMs) * 400;
            const isExp = r.id === "exp";
            return (
              <g key={r.id}>
                <text
                  x={136}
                  y={y + 15}
                  textAnchor="end"
                  fill={isExp ? "var(--ink-primary)" : "var(--ink-secondary)"}
                  fontSize="12.5"
                  fontWeight={isExp ? "600" : "500"}
                  fontFamily="var(--font-sans)"
                >
                  {r.label}
                </text>
                <rect x={148} y={y} width={400} height={22} rx={4} fill="var(--chart-track)" />
                <rect
                  x={148}
                  y={y}
                  width={Math.max(4, w)}
                  height={22}
                  rx={4}
                  fill={FRAMEWORK_COLORS[r.id]}
                />
                <text
                  x={148 + w + 9}
                  y={y + 15}
                  fill={isExp ? "var(--accent-pure)" : "var(--ink-primary)"}
                  fontSize="11.5"
                  fontWeight={isExp ? "600" : "500"}
                  fontFamily="var(--font-mono)"
                >
                  {r.note}
                </text>
              </g>
            );
          })}
        </svg>
      </div>
    </div>
  );
}

/**
 * Paired Memory Footprint & Production Bundle Size SVG Charts
 */
export function MemoryAndBundleCharts() {
  const frameworks = orderedFrameworks();
  const maxHeapDelta = 2.0;
  const maxGzipKb = 100;

  return (
    <div className="grid grid-cols-1 gap-4 lg:grid-cols-2">
      {/* Memory Footprint (Heap delta @ 1k rows) */}
      <div className="overflow-hidden rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)]">
        <div className="border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-4 py-3">
          <div className="text-[13.5px] font-semibold text-[var(--ink-primary)]">
            Memory Footprint (Heap Delta at 1k Rows)
          </div>
          <div className="font-mono text-[11px] text-[var(--ink-muted)]">
            Chromium CDP HeapProfiler post-GC · lower is smaller
          </div>
        </div>
        <div className="p-4">
          <svg
            viewBox="0 0 420 218"
            className="w-full h-auto block"
            role="img"
            aria-labelledby="heap-delta-title heap-delta-desc"
          >
            <title id="heap-delta-title">Heap Delta at 1,000 Mounted Rows</title>
            <desc id="heap-delta-desc">
              {frameworks
                .map((fw) => `${fw.name} adds ${fw.metrics.heap_delta_1k_mb.toFixed(2)} MB`)
                .join(", ")}
              .
            </desc>

            {[0, 0.5, 1.0, 1.5, 2.0].map((tick) => {
              const x = 96 + (tick / maxHeapDelta) * 240;
              return (
                <g key={tick}>
                  <line x1={x} y1={8} x2={x} y2={184} stroke="var(--chart-grid)" />
                  <text
                    x={x}
                    y={204}
                    textAnchor="middle"
                    fill="var(--ink-muted)"
                    fontSize="10.5"
                    fontFamily="var(--font-mono)"
                  >
                    {tick.toFixed(1)} MB
                  </text>
                </g>
              );
            })}

            {frameworks.map((fw, idx) => {
              const y = 16 + idx * 33;
              const val = fw.metrics.heap_delta_1k_mb;
              const w = (val / maxHeapDelta) * 240;
              const isExp = fw.id === "exp";
              return (
                <g key={fw.id}>
                  <text
                    x={86}
                    y={y + 14}
                    textAnchor="end"
                    fill={isExp ? "var(--ink-primary)" : "var(--ink-secondary)"}
                    fontSize="12"
                    fontWeight={isExp ? "600" : "500"}
                    fontFamily="var(--font-sans)"
                  >
                    {fw.name}
                  </text>
                  <rect x={96} y={y} width={240} height={20} rx={4} fill="var(--chart-track)" />
                  <rect
                    x={96}
                    y={y}
                    width={Math.max(4, w)}
                    height={20}
                    rx={4}
                    fill={FRAMEWORK_COLORS[fw.id]}
                  />
                  <text
                    x={96 + w + 8}
                    y={y + 14}
                    fill={isExp ? "var(--accent-pure)" : "var(--ink-primary)"}
                    fontSize="11"
                    fontWeight={isExp ? "600" : "500"}
                    fontFamily="var(--font-mono)"
                  >
                    +{val.toFixed(2)} MB
                  </text>
                </g>
              );
            })}
          </svg>
        </div>
      </div>

      {/* Production Bundle Size (Gzipped KB) */}
      <div className="overflow-hidden rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)]">
        <div className="border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-4 py-3">
          <div className="text-[13.5px] font-semibold text-[var(--ink-primary)]">
            Production Bundle Size (Gzipped)
          </div>
          <div className="font-mono text-[11px] text-[var(--ink-muted)]">
            Full benchmark app minified with esbuild {WEB_BENCH_ENV.esbuild} + gzip · lower is smaller
          </div>
        </div>
        <div className="p-4">
          <svg
            viewBox="0 0 420 218"
            className="w-full h-auto block"
            role="img"
            aria-labelledby="bundle-gz-title bundle-gz-desc"
          >
            <title id="bundle-gz-title">Production Gzipped Bundle Size Comparison</title>
            <desc id="bundle-gz-desc">
              {frameworks
                .map((fw) => `${fw.name} is ${(fw.gzipBytes / 1000).toFixed(1)} KB gzipped`)
                .join(", ")}
              .
            </desc>

            {[0, 25, 50, 75, 100].map((tick) => {
              const x = 96 + (tick / maxGzipKb) * 240;
              return (
                <g key={tick}>
                  <line x1={x} y1={8} x2={x} y2={184} stroke="var(--chart-grid)" />
                  <text
                    x={x}
                    y={204}
                    textAnchor="middle"
                    fill="var(--ink-muted)"
                    fontSize="10.5"
                    fontFamily="var(--font-mono)"
                  >
                    {tick} KB
                  </text>
                </g>
              );
            })}

            {frameworks.map((fw, idx) => {
              const y = 16 + idx * 33;
              const kb = fw.gzipBytes / 1000;
              const w = (kb / maxGzipKb) * 240;
              const isExp = fw.id === "exp";
              return (
                <g key={fw.id}>
                  <text
                    x={86}
                    y={y + 14}
                    textAnchor="end"
                    fill={isExp ? "var(--ink-primary)" : "var(--ink-secondary)"}
                    fontSize="12"
                    fontWeight={isExp ? "600" : "500"}
                    fontFamily="var(--font-sans)"
                  >
                    {fw.name}
                  </text>
                  <rect x={96} y={y} width={240} height={20} rx={4} fill="var(--chart-track)" />
                  <rect
                    x={96}
                    y={y}
                    width={Math.max(4, w)}
                    height={20}
                    rx={4}
                    fill={FRAMEWORK_COLORS[fw.id]}
                  />
                  <text
                    x={96 + w + 8}
                    y={y + 14}
                    fill={isExp ? "var(--accent-pure)" : "var(--ink-primary)"}
                    fontSize="11"
                    fontWeight={isExp ? "600" : "500"}
                    fontFamily="var(--font-mono)"
                  >
                    {kb.toFixed(1)} KB
                  </text>
                </g>
              );
            })}
          </svg>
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
      summary: `${EFFECT_TS_B5.v8Ratio.toFixed(3)}x (${EFFECT_TS_B5.v8Speedup} faster)`,
    },
    {
      label: "Wall time (JSC, Bun 1.3)",
      expRatio: EFFECT_TS_B5.jscRatio,
      summary: `${EFFECT_TS_B5.jscRatio.toFixed(3)}x (${EFFECT_TS_B5.jscSpeedup} faster)`,
    },
    {
      label: "JS heap allocations (V8)",
      expRatio: EFFECT_TS_B5.heapRatio,
      summary: `${EFFECT_TS_B5.heapRatio.toFixed(3)}x (${EFFECT_TS_B5.heapReduction} fewer)`,
    },
    {
      label: "Gzipped bundle size",
      expRatio: EFFECT_TS_B5.bundleRatio,
      summary: `${EFFECT_TS_B5.bundleRatio.toFixed(3)}x (${EFFECT_TS_B5.bundleReduction} smaller)`,
    },
  ];

  return (
    <div className="overflow-hidden rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)]">
      <div className="flex flex-wrap items-center justify-between gap-2 border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-4 py-3">
        <div>
          <div className="text-[13.5px] font-semibold text-[var(--ink-primary)]">
            B5 Parity Workload: Exp vs {EFFECT_TS_B5.baselineVersion}
          </div>
          <div className="font-mono text-[11px] text-[var(--ink-muted)]">
            DI layers + typed error narrowing + scoped cleanup + structured concurrency · normalized to Effect v4 = 1.000x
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

      <div className="p-4 sm:p-5">
        <svg
          viewBox="0 0 680 218"
          className="w-full h-auto block"
          role="img"
          aria-labelledby="b5-chart-title b5-chart-desc"
        >
          <title id="b5-chart-title">Exp vs Effect v4 B5 Parity Ratios</title>
          <desc id="b5-chart-desc">
            Relative to {EFFECT_TS_B5.baselineVersion} at 1.000x, Exp measures{" "}
            {EFFECT_TS_B5.v8Ratio.toFixed(3)}x on V8 wall time, {EFFECT_TS_B5.jscRatio.toFixed(3)}x
            on JSC wall time, {EFFECT_TS_B5.heapRatio.toFixed(3)}x heap allocations, and{" "}
            {EFFECT_TS_B5.bundleRatio.toFixed(3)}x gzipped bundle size.
          </desc>

          {[0, 0.25, 0.5, 0.75, 1.0].map((tick) => {
            const x = 180 + tick * 356;
            return (
              <g key={tick}>
                <line x1={x} y1={10} x2={x} y2={186} stroke="var(--chart-grid)" />
                <text
                  x={x}
                  y={204}
                  textAnchor="middle"
                  fill="var(--ink-muted)"
                  fontSize="10.5"
                  fontFamily="var(--font-mono)"
                >
                  {Math.round(tick * 100)}%
                </text>
              </g>
            );
          })}

          {rows.map((r, idx) => {
            const y = 18 + idx * 42;
            const expW = Math.max(8, r.expRatio * 356);
            return (
              <g key={r.label}>
                <text
                  x={168}
                  y={y + 18}
                  textAnchor="end"
                  fill="var(--ink-primary)"
                  fontSize="12"
                  fontWeight="500"
                  fontFamily="var(--font-sans)"
                >
                  {r.label}
                </text>

                {/* Effect-TS 1.000x reference bar */}
                <rect
                  x={180}
                  y={y + 16}
                  width={356}
                  height={9}
                  rx={3}
                  fill="var(--chart-effectts)"
                  opacity={0.42}
                />

                {/* Exp bar */}
                <rect
                  x={180}
                  y={y + 2}
                  width={expW}
                  height={12}
                  rx={3}
                  fill="var(--chart-exp)"
                />
                <text
                  x={180 + expW + 8}
                  y={y + 12}
                  fill="var(--accent-pure)"
                  fontSize="11"
                  fontWeight="600"
                  fontFamily="var(--font-mono)"
                >
                  {r.summary}
                </text>
              </g>
            );
          })}
        </svg>
      </div>
    </div>
  );
}

/**
 * Compiler JS Lowering Overhead Chart (B1, B3, B4 vs 1.00x hand-written JS baseline)
 */
export function CompilerOverheadChart() {
  const rows = [
    { id: "B1 Pure Compute", v8: 0.992, jsc: 1.006, budget: 1.05 },
    { id: "B3 Service Handler", v8: 1.0, jsc: 1.002, budget: 1.05 },
    { id: "B4 Sync Fail<E>", v8: 0.931, jsc: 0.666, budget: 1.15 },
  ];
  const maxVal = 1.2;

  return (
    <div className="overflow-hidden rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)]">
      <div className="flex flex-wrap items-center justify-between gap-2 border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-4 py-3">
        <div>
          <div className="text-[13.5px] font-semibold text-[var(--ink-primary)]">
            JS Lowering Overhead vs Hand-Written ES2022+ Baseline
          </div>
          <div className="font-mono text-[11px] text-[var(--ink-muted)]">
            10 warmed-up runs · dashed vertical rule marks 1.00x hand-written JS floor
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
      <div className="p-4 sm:p-5">
        <svg
          viewBox="0 0 680 184"
          className="w-full h-auto block"
          role="img"
          aria-labelledby="js-overhead-title js-overhead-desc"
        >
          <title id="js-overhead-title">Exp JS Lowering Overhead vs Hand-Written JS</title>
          <desc id="js-overhead-desc">
            B1 Pure Compute runs at 0.992x V8 and 1.006x JSC, B3 Service Handler at 1.000x V8 and
            1.002x JSC, and B4 Sync Fail at 0.931x V8 and 0.666x JSC.
          </desc>

          {[0, 0.5, 1.0, 1.15].map((tick) => {
            const x = 160 + (tick / maxVal) * 410;
            const isFloor = tick === 1.0;
            return (
              <g key={tick}>
                <line
                  x1={x}
                  y1={10}
                  x2={x}
                  y2={150}
                  stroke={isFloor ? "var(--border-strong)" : "var(--chart-grid)"}
                  strokeDasharray={isFloor ? "4 3" : undefined}
                  strokeWidth={isFloor ? 1.25 : 1}
                />
                <text
                  x={x}
                  y={169}
                  textAnchor="middle"
                  fill={isFloor ? "var(--ink-secondary)" : "var(--ink-muted)"}
                  fontSize="10.5"
                  fontFamily="var(--font-mono)"
                >
                  {tick.toFixed(2)}x
                </text>
              </g>
            );
          })}

          {rows.map((r, idx) => {
            const y = 20 + idx * 42;
            const v8W = (r.v8 / maxVal) * 410;
            const jscW = (r.jsc / maxVal) * 410;
            return (
              <g key={r.id}>
                <text
                  x={148}
                  y={y + 18}
                  textAnchor="end"
                  fill="var(--ink-primary)"
                  fontSize="12"
                  fontWeight="500"
                  fontFamily="var(--font-sans)"
                >
                  {r.id}
                </text>
                <rect x={160} y={y + 2} width={410} height={11} rx={3} fill="var(--chart-track)" />
                <rect x={160} y={y + 2} width={v8W} height={11} rx={3} fill="var(--chart-exp)" />
                <text
                  x={578}
                  y={y + 11}
                  fill="var(--accent-pure)"
                  fontSize="10.5"
                  fontWeight="600"
                  fontFamily="var(--font-mono)"
                >
                  {r.v8.toFixed(3)}x V8
                </text>

                <rect x={160} y={y + 16} width={410} height={11} rx={3} fill="var(--chart-track)" />
                <rect x={160} y={y + 16} width={jscW} height={11} rx={3} fill="var(--chart-solid)" />
                <text
                  x={578}
                  y={y + 25}
                  fill="var(--accent-effect)"
                  fontSize="10.5"
                  fontWeight="500"
                  fontFamily="var(--font-mono)"
                >
                  {r.jsc.toFixed(3)}x JSC
                </text>
              </g>
            );
          })}
        </svg>
      </div>
    </div>
  );
}
