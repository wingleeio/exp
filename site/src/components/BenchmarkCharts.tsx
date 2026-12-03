import * as React from "react";
import {
  EFFECT_TS_B5,
  WEB_BENCH_ENV,
  WEB_BENCH_FRAMEWORKS,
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

function tickAnchor(index: number, total: number): "start" | "middle" | "end" {
  if (index === 0) return "start";
  if (index === total - 1) return "end";
  return "middle";
}

function legendFrameworkLabel(fw: WebFrameworkResult): string {
  if (fw.id === "solid") return `SolidJS ${WEB_BENCH_ENV.solidJs}`;
  if (fw.id === "svelte") return `Svelte ${WEB_BENCH_ENV.svelte}`;
  if (fw.id === "effect_ui") return `Effect UI ${WEB_BENCH_ENV.effectUi}`;
  return fw.name;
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

  // Shared full-width horizontal rail (aligned with ReactiveDiamondChart)
  const W = 940;
  const geoTrackX = 120;
  const geoTrackW = 680;
  const geoTrackRight = geoTrackX + geoTrackW; // 800
  const geoValueX = geoTrackRight + 16; // 816
  const geoMax = 1.25;
  const geoTicks = [0, 0.25, 0.5, 0.75, 1.0, 1.25];

  const opsTrackX = 160;
  const opsTrackW = 712;

  // Compact mobile rail (fits 390px phone cleanly with zero horizontal scroll)
  const MW = 340;

  return (
    <div className="overflow-hidden rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)]">
      <div className="flex flex-wrap items-center justify-between gap-3 border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-4 py-3 sm:px-5 sm:py-3.5">
        <div>
          <div className="text-[13.5px] font-semibold tracking-[-0.01em] text-[var(--ink-primary)]">
            Head-to-Head Chromium DOM Benchmarks
          </div>
          <div className="mt-0.5 font-mono text-[11px] leading-[1.45] text-[var(--ink-muted)]">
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

      <div className="px-4 py-4 sm:px-5 sm:py-5">
        {view === "geomean" ? (
          <>
            {/* Desktop / Tablet SVG */}
            <svg
              viewBox={`0 0 ${W} 248`}
              className="hidden h-auto w-full sm:block"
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

              {geoTicks.map((tick, idx) => {
                const x = geoTrackX + (tick / geoMax) * geoTrackW;
                const isBaseline = tick === 1.0;
                return (
                  <g key={tick}>
                    <line
                      x1={x}
                      y1={6}
                      x2={x}
                      y2={216}
                      stroke={isBaseline ? "var(--border-strong)" : "var(--chart-grid)"}
                      strokeDasharray={isBaseline ? "4 3" : undefined}
                      strokeWidth={isBaseline ? 1.25 : 1}
                    />
                    <text
                      x={x}
                      y={236}
                      textAnchor={tickAnchor(idx, geoTicks.length)}
                      fill={isBaseline ? "var(--ink-secondary)" : "var(--ink-muted)"}
                      fontSize="10.5"
                      fontFamily="var(--font-mono)"
                    >
                      {tick.toFixed(2)}x
                    </text>
                  </g>
                );
              })}

              {frameworks.map((fw, idx) => {
                const y = 14 + idx * 34;
                const barH = 20;
                const midY = y + barH / 2;
                const barW = Math.min(geoTrackW, (fw.geoMeanVsVanilla / geoMax) * geoTrackW);
                const isExp = fw.id === "exp_ui" || fw.id === "exp";
                const isVanilla = fw.id === "vanilla";
                return (
                  <g key={fw.id}>
                    <text
                      x={0}
                      y={midY}
                      dy="0.35em"
                      textAnchor="start"
                      fill={isExp ? "var(--ink-primary)" : "var(--ink-secondary)"}
                      fontSize="11.5"
                      fontWeight={isExp ? "600" : "500"}
                      fontFamily="var(--font-sans)"
                    >
                      {fw.name}
                    </text>
                    <rect
                      x={geoTrackX}
                      y={y}
                      width={geoTrackW}
                      height={barH}
                      rx={4}
                      fill="var(--chart-track)"
                    />
                    <rect
                      x={geoTrackX}
                      y={y}
                      width={Math.max(4, barW)}
                      height={barH}
                      rx={4}
                      fill={FRAMEWORK_COLORS[fw.id]}
                    />
                    <text
                      x={geoValueX}
                      y={midY}
                      dy="0.35em"
                      textAnchor="start"
                      fill={isExp ? "var(--accent-pure)" : "var(--ink-primary)"}
                      fontSize="11"
                      fontWeight={isExp ? "600" : "500"}
                      fontFamily="var(--font-mono)"
                    >
                      {fw.geoMeanVsVanilla.toFixed(3)}x
                      {isVanilla && (
                        <tspan fill="var(--ink-muted)" fontWeight="400">
                          {" "}
                          (baseline)
                        </tspan>
                      )}
                    </text>
                  </g>
                );
              })}
            </svg>

            {/* Mobile stacked-label SVG */}
            <svg
              viewBox={`0 0 ${MW} 286`}
              className="block h-auto w-full sm:hidden"
              role="img"
              aria-labelledby="dom-geomean-mobile-title dom-geomean-mobile-desc"
            >
              <title id="dom-geomean-mobile-title">
                Chromium DOM Benchmark Geometric Mean vs Optimized Vanilla JS
              </title>
              <desc id="dom-geomean-mobile-desc">
                Lower is better.{" "}
                {frameworks
                  .map((fw) => `${fw.name} scores ${fw.geoMeanVsVanilla.toFixed(3)}x`)
                  .join(", ")}
                .
              </desc>

              {[0, 0.5, 1.0, 1.25].map((tick, idx, arr) => {
                const x = (tick / geoMax) * MW;
                const isBaseline = tick === 1.0;
                return (
                  <g key={tick}>
                    {frameworks.map((fw, fIdx) => {
                      const barTop = 4 + fIdx * 42 + 15;
                      return (
                        <line
                          key={fw.id}
                          x1={x}
                          y1={barTop}
                          x2={x}
                          y2={barTop + 17}
                          stroke={isBaseline ? "var(--border-strong)" : "var(--chart-grid)"}
                          strokeDasharray={isBaseline ? "3 2" : undefined}
                          strokeWidth={isBaseline ? 1.25 : 1}
                        />
                      );
                    })}
                    <text
                      x={x}
                      y={276}
                      textAnchor={tickAnchor(idx, arr.length)}
                      fill={isBaseline ? "var(--ink-secondary)" : "var(--ink-muted)"}
                      fontSize="10"
                      fontFamily="var(--font-mono)"
                    >
                      {tick.toFixed(2)}x
                    </text>
                  </g>
                );
              })}

              {frameworks.map((fw, idx) => {
                const y = 4 + idx * 42;
                const barY = y + 17;
                const barW = Math.min(MW, (fw.geoMeanVsVanilla / geoMax) * MW);
                const isExp = fw.id === "exp_ui" || fw.id === "exp";
                const isVanilla = fw.id === "vanilla";
                return (
                  <g key={fw.id}>
                    <text
                      x={0}
                      y={y + 11}
                      textAnchor="start"
                      fill={isExp ? "var(--ink-primary)" : "var(--ink-secondary)"}
                      fontSize="11.5"
                      fontWeight={isExp ? "600" : "500"}
                      fontFamily="var(--font-sans)"
                    >
                      {fw.name}
                    </text>
                    <text
                      x={MW}
                      y={y + 11}
                      textAnchor="end"
                      fill={isExp ? "var(--accent-pure)" : "var(--ink-primary)"}
                      fontSize="11"
                      fontWeight={isExp ? "600" : "500"}
                      fontFamily="var(--font-mono)"
                    >
                      {fw.geoMeanVsVanilla.toFixed(3)}x
                      {isVanilla && (
                        <tspan fill="var(--ink-muted)" fontWeight="400">
                          {" "}
                          (baseline)
                        </tspan>
                      )}
                    </text>
                    <rect x={0} y={barY} width={MW} height={13} rx={3.5} fill="var(--chart-track)" />
                    <rect
                      x={0}
                      y={barY}
                      width={Math.max(4, barW)}
                      height={13}
                      rx={3.5}
                      fill={FRAMEWORK_COLORS[fw.id]}
                    />
                  </g>
                );
              })}
            </svg>
          </>
        ) : (
          <div className="space-y-4">
            {/* Compact legend */}
            <div className="flex flex-wrap items-center gap-x-4 gap-y-1.5 text-[11.5px] font-mono text-[var(--ink-secondary)]">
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

            {/* Desktop / Tablet SVG */}
            <svg
              viewBox={`0 0 ${W} 572`}
              className="hidden h-auto w-full sm:block"
              role="img"
              aria-labelledby="dom-ops-title dom-ops-desc"
            >
              <title id="dom-ops-title">Key Chromium DOM Operations Comparison in Milliseconds</title>
              <desc id="dom-ops-desc">
                Grouped horizontal bar chart normalized per operation showing median milliseconds
                for Exp UI, Vanilla JS, Exp, SolidJS {WEB_BENCH_ENV.solidJs}, Svelte{" "}
                {WEB_BENCH_ENV.svelte}, and Effect UI {WEB_BENCH_ENV.effectUi} across 6 DOM
                operations.
              </desc>

              {ops.map((op, opIdx) => {
                const groupY = 6 + opIdx * 96;
                const vals = frameworks.map((fw) => fw.metrics[op.key]);
                const maxVal = Math.max(...vals, 0.1);
                return (
                  <g key={op.key}>
                    {opIdx > 0 && (
                      <line
                        x1={0}
                        y1={groupY - 9}
                        x2={W}
                        y2={groupY - 9}
                        stroke="var(--chart-grid)"
                      />
                    )}
                    <text
                      x={0}
                      y={groupY + 38}
                      dy="0.35em"
                      textAnchor="start"
                      fill="var(--ink-primary)"
                      fontSize="11.5"
                      fontWeight="500"
                      fontFamily="var(--font-sans)"
                    >
                      {op.label}
                    </text>

                    {frameworks.map((fw, fIdx) => {
                      const v = fw.metrics[op.key];
                      const barY = groupY + fIdx * 13.5;
                      const barH = 9;
                      const w = (v / maxVal) * opsTrackW;
                      const isExp = fw.id === "exp_ui" || fw.id === "exp";
                      return (
                        <g key={fw.id}>
                          <rect
                            x={opsTrackX}
                            y={barY}
                            width={opsTrackW}
                            height={barH}
                            rx={2.5}
                            fill="var(--chart-track)"
                          />
                          <rect
                            x={opsTrackX}
                            y={barY}
                            width={Math.max(3, w)}
                            height={barH}
                            rx={2.5}
                            fill={FRAMEWORK_COLORS[fw.id]}
                          />
                          <text
                            x={W}
                            y={barY + barH / 2}
                            dy="0.35em"
                            textAnchor="end"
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

            {/* Mobile stacked-group SVG */}
            <svg
              viewBox={`0 0 ${MW} 668`}
              className="block h-auto w-full sm:hidden"
              role="img"
              aria-labelledby="dom-ops-mobile-title dom-ops-mobile-desc"
            >
              <title id="dom-ops-mobile-title">
                Key Chromium DOM Operations Comparison in Milliseconds
              </title>
              <desc id="dom-ops-mobile-desc">
                Grouped horizontal bar chart normalized per operation across 6 DOM operations.
              </desc>

              {ops.map((op, opIdx) => {
                const groupY = 6 + opIdx * 111;
                const vals = frameworks.map((fw) => fw.metrics[op.key]);
                const maxVal = Math.max(...vals, 0.1);
                const barTrackW = 276;
                return (
                  <g key={op.key}>
                    {opIdx > 0 && (
                      <line
                        x1={0}
                        y1={groupY - 8}
                        x2={MW}
                        y2={groupY - 8}
                        stroke="var(--chart-grid)"
                      />
                    )}
                    <text
                      x={0}
                      y={groupY + 11}
                      textAnchor="start"
                      fill="var(--ink-primary)"
                      fontSize="11.5"
                      fontWeight="500"
                      fontFamily="var(--font-sans)"
                    >
                      {op.label}
                    </text>

                    {frameworks.map((fw, fIdx) => {
                      const v = fw.metrics[op.key];
                      const barY = groupY + 19 + fIdx * 13.5;
                      const barH = 8.5;
                      const w = (v / maxVal) * barTrackW;
                      const isExp = fw.id === "exp_ui" || fw.id === "exp";
                      return (
                        <g key={fw.id}>
                          <rect
                            x={0}
                            y={barY}
                            width={barTrackW}
                            height={barH}
                            rx={2.5}
                            fill="var(--chart-track)"
                          />
                          <rect
                            x={0}
                            y={barY}
                            width={Math.max(3, w)}
                            height={barH}
                            rx={2.5}
                            fill={FRAMEWORK_COLORS[fw.id]}
                          />
                          <text
                            x={MW}
                            y={barY + barH / 2}
                            dy="0.35em"
                            textAnchor="end"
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
  const expUiMs = byId.exp_ui.metrics.diamond10k_ms;
  const expMs = byId.exp.metrics.diamond10k_ms;
  const solidMs = byId.solid.metrics.diamond10k_ms;
  const effectUiMs = byId.effect_ui.metrics.diamond10k_ms;
  const svelteMs = byId.svelte.metrics.diamond10k_ms;
  const rows = [
    {
      id: "exp_ui" as const,
      label: "Exp UI Signals",
      ms: expUiMs,
      valueText: `${expUiMs.toFixed(2)} ms`,
      ratioText: "(1.00x)",
    },
    {
      id: "exp" as const,
      label: "Exp (manual)",
      ms: expMs,
      valueText: `${expMs.toFixed(2)} ms`,
      ratioText: `(${(expMs / expUiMs).toFixed(2)}x)`,
    },
    {
      id: "solid" as const,
      label: `SolidJS ${WEB_BENCH_ENV.solidJs}`,
      ms: solidMs,
      valueText: `${solidMs.toFixed(2)} ms`,
      ratioText: `(${(solidMs / expUiMs).toFixed(2)}x)`,
    },
    {
      id: "effect_ui" as const,
      label: `Effect UI ${WEB_BENCH_ENV.effectUi}`,
      ms: effectUiMs,
      valueText: `${effectUiMs.toFixed(2)} ms`,
      ratioText: `(${(effectUiMs / expUiMs).toFixed(2)}x)`,
    },
    {
      id: "svelte" as const,
      label: `Svelte ${WEB_BENCH_ENV.svelte}`,
      ms: svelteMs,
      valueText: `${svelteMs.toFixed(2)} ms`,
      ratioText: `(${(svelteMs / expUiMs).toFixed(2)}x)`,
    },
  ];

  // Shared full-width horizontal rail (aligned with WebDomComparisonChart)
  const W = 940;
  const trackX = 120;
  const trackW = 680;
  const valueEndX = 874; // ms column right edge (strictly outside trackRight = 800)
  const maxMs = 75;
  const ticks = [0, 15, 30, 45, 60, 75];

  const MW = 340;

  return (
    <div className="overflow-hidden rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)]">
      <div className="border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-4 py-3 sm:px-5 sm:py-3.5">
        <div className="text-[13.5px] font-semibold tracking-[-0.01em] text-[var(--ink-primary)]">
          Reactive Diamond Fan-Out (10,000 Glitch-Free Updates)
        </div>
        <div className="mt-0.5 font-mono text-[11px] leading-[1.45] text-[var(--ink-muted)]">
          Push-pull dependency propagation (Exp UI Signals vs Exp, SolidJS, Effect Reactivity Atom, and Svelte 5 runes) · lower is faster
        </div>
      </div>
      <div className="px-4 py-4 sm:px-5 sm:py-5">
        {/* Desktop / Tablet SVG */}
        <svg
          viewBox={`0 0 ${W} 214`}
          className="hidden h-auto w-full sm:block"
          role="img"
          aria-labelledby="diamond-title diamond-desc"
        >
          <title id="diamond-title">Reactive Diamond Fan-Out Benchmark (10,000 updates)</title>
          <desc id="diamond-desc">
            Exp UI completes 10,000 glitch-free diamond signal updates in {expUiMs.toFixed(2)} ms,
            Exp in {expMs.toFixed(2)} ms, SolidJS {WEB_BENCH_ENV.solidJs} in {solidMs.toFixed(2)}{" "}
            ms, Effect UI {WEB_BENCH_ENV.effectUi} in {effectUiMs.toFixed(2)} ms, and Svelte{" "}
            {WEB_BENCH_ENV.svelte} in {svelteMs.toFixed(2)} ms.
          </desc>

          {ticks.map((tick, idx) => {
            const x = trackX + (tick / maxMs) * trackW;
            return (
              <g key={tick}>
                <line x1={x} y1={6} x2={x} y2={182} stroke="var(--chart-grid)" />
                <text
                  x={x}
                  y={202}
                  textAnchor={tickAnchor(idx, ticks.length)}
                  fill="var(--ink-muted)"
                  fontSize="10.5"
                  fontFamily="var(--font-mono)"
                >
                  {tick} ms
                </text>
              </g>
            );
          })}

          {rows.map((r, idx) => {
            const y = 14 + idx * 34;
            const barH = 20;
            const midY = y + barH / 2;
            const w = Math.min(trackW, (r.ms / maxMs) * trackW);
            const isExp = r.id === "exp_ui" || r.id === "exp";
            return (
              <g key={r.id}>
                <text
                  x={0}
                  y={midY}
                  dy="0.35em"
                  textAnchor="start"
                  fill={isExp ? "var(--ink-primary)" : "var(--ink-secondary)"}
                  fontSize="11.5"
                  fontWeight={isExp ? "600" : "500"}
                  fontFamily="var(--font-sans)"
                >
                  {r.label}
                </text>
                <rect
                  x={trackX}
                  y={y}
                  width={trackW}
                  height={barH}
                  rx={4}
                  fill="var(--chart-track)"
                />
                <rect
                  x={trackX}
                  y={y}
                  width={Math.max(4, w)}
                  height={barH}
                  rx={4}
                  fill={FRAMEWORK_COLORS[r.id]}
                />
                <text
                  x={valueEndX}
                  y={midY}
                  dy="0.35em"
                  textAnchor="end"
                  fill={isExp ? "var(--accent-pure)" : "var(--ink-primary)"}
                  fontSize="11"
                  fontWeight={isExp ? "600" : "500"}
                  fontFamily="var(--font-mono)"
                >
                  {r.valueText}
                </text>
                <text
                  x={W}
                  y={midY}
                  dy="0.35em"
                  textAnchor="end"
                  fill={isExp ? "var(--accent-pure)" : "var(--ink-muted)"}
                  fontSize="11"
                  fontWeight={isExp ? "600" : "400"}
                  fontFamily="var(--font-mono)"
                >
                  {r.ratioText}
                </text>
              </g>
            );
          })}
        </svg>

        {/* Mobile stacked-label SVG */}
        <svg
          viewBox={`0 0 ${MW} 244`}
          className="block h-auto w-full sm:hidden"
          role="img"
          aria-labelledby="diamond-mobile-title diamond-mobile-desc"
        >
          <title id="diamond-mobile-title">
            Reactive Diamond Fan-Out Benchmark (10,000 updates)
          </title>
          <desc id="diamond-mobile-desc">
            Exp UI completes 10,000 glitch-free diamond signal updates in {expUiMs.toFixed(2)} ms,
            Exp in {expMs.toFixed(2)} ms, SolidJS {WEB_BENCH_ENV.solidJs} in {solidMs.toFixed(2)}{" "}
            ms, Effect UI {WEB_BENCH_ENV.effectUi} in {effectUiMs.toFixed(2)} ms, and Svelte{" "}
            {WEB_BENCH_ENV.svelte} in {svelteMs.toFixed(2)} ms.
          </desc>

          {ticks.map((tick, idx) => {
            const x = (tick / maxMs) * MW;
            return (
              <g key={tick}>
                {rows.map((r, rIdx) => {
                  const barTop = 4 + rIdx * 42 + 15;
                  return (
                    <line
                      key={r.id}
                      x1={x}
                      y1={barTop}
                      x2={x}
                      y2={barTop + 17}
                      stroke="var(--chart-grid)"
                    />
                  );
                })}
                <text
                  x={x}
                  y={234}
                  textAnchor={tickAnchor(idx, ticks.length)}
                  fill="var(--ink-muted)"
                  fontSize="10"
                  fontFamily="var(--font-mono)"
                >
                  {tick} ms
                </text>
              </g>
            );
          })}

          {rows.map((r, idx) => {
            const y = 4 + idx * 42;
            const barY = y + 17;
            const w = Math.min(MW, (r.ms / maxMs) * MW);
            const isExp = r.id === "exp_ui" || r.id === "exp";
            return (
              <g key={r.id}>
                <text
                  x={0}
                  y={y + 11}
                  textAnchor="start"
                  fill={isExp ? "var(--ink-primary)" : "var(--ink-secondary)"}
                  fontSize="11.5"
                  fontWeight={isExp ? "600" : "500"}
                  fontFamily="var(--font-sans)"
                >
                  {r.label}
                </text>
                <text
                  x={MW}
                  y={y + 11}
                  textAnchor="end"
                  fill={isExp ? "var(--accent-pure)" : "var(--ink-primary)"}
                  fontSize="10.5"
                  fontWeight={isExp ? "600" : "500"}
                  fontFamily="var(--font-mono)"
                >
                  {r.valueText}{" "}
                  <tspan
                    fill={isExp ? "var(--accent-pure)" : "var(--ink-muted)"}
                    fontWeight={isExp ? "600" : "400"}
                  >
                    {r.ratioText}
                  </tspan>
                </text>
                <rect x={0} y={barY} width={MW} height={13} rx={3.5} fill="var(--chart-track)" />
                <rect
                  x={0}
                  y={barY}
                  width={Math.max(4, w)}
                  height={13}
                  rx={3.5}
                  fill={FRAMEWORK_COLORS[r.id]}
                />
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
  const heapTicks = [0, 0.5, 1.0, 1.5, 2.0];
  const maxGzipKb = 100;
  const gzipTicks = [0, 25, 50, 75, 100];

  const W = 470;
  const trackX = 86;
  const trackW = 312; // trackRight = 398; right-aligned values occupy ~415..468
  const valueEndX = W - 2;

  return (
    <div className="@container">
      <div className="grid grid-cols-1 gap-5 @2xl:grid-cols-2">
        {/* Memory Footprint (Heap delta @ 1k rows) */}
        <div className="overflow-hidden rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)]">
          <div className="border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-4 py-3 sm:px-5 sm:py-3.5">
            <div className="text-[13.5px] font-semibold tracking-[-0.01em] text-[var(--ink-primary)]">
              Memory Footprint (Heap Delta at 1k Rows)
            </div>
            <div className="mt-0.5 font-mono text-[11px] leading-[1.45] text-[var(--ink-muted)]">
              Chromium CDP HeapProfiler post-GC · lower is smaller
            </div>
          </div>
          <div className="px-4 py-4 sm:px-5 sm:py-5">
            <svg
              viewBox={`0 0 ${W} 239`}
              className="block h-auto w-full"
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

              {heapTicks.map((tick, idx) => {
                const x = trackX + (tick / maxHeapDelta) * trackW;
                return (
                  <g key={tick}>
                    <line x1={x} y1={6} x2={x} y2={210} stroke="var(--chart-grid)" />
                    <text
                      x={x}
                      y={229}
                      textAnchor={tickAnchor(idx, heapTicks.length)}
                      fill="var(--ink-muted)"
                      fontSize="10"
                      fontFamily="var(--font-mono)"
                    >
                      {tick.toFixed(1)} MB
                    </text>
                  </g>
                );
              })}

              {frameworks.map((fw, idx) => {
                const y = 14 + idx * 33;
                const barH = 19;
                const midY = y + barH / 2;
                const val = fw.metrics.heap_delta_1k_mb;
                const w = Math.min(trackW, (val / maxHeapDelta) * trackW);
                const isExp = fw.id === "exp_ui" || fw.id === "exp";
                return (
                  <g key={fw.id}>
                    <text
                      x={0}
                      y={midY}
                      dy="0.35em"
                      textAnchor="start"
                      fill={isExp ? "var(--ink-primary)" : "var(--ink-secondary)"}
                      fontSize="11.5"
                      fontWeight={isExp ? "600" : "500"}
                      fontFamily="var(--font-sans)"
                    >
                      {fw.name}
                    </text>
                    <rect
                      x={trackX}
                      y={y}
                      width={trackW}
                      height={barH}
                      rx={4}
                      fill="var(--chart-track)"
                    />
                    <rect
                      x={trackX}
                      y={y}
                      width={Math.max(4, w)}
                      height={barH}
                      rx={4}
                      fill={FRAMEWORK_COLORS[fw.id]}
                    />
                    <text
                      x={valueEndX}
                      y={midY}
                      dy="0.35em"
                      textAnchor="end"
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
          <div className="border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-4 py-3 sm:px-5 sm:py-3.5">
            <div className="text-[13.5px] font-semibold tracking-[-0.01em] text-[var(--ink-primary)]">
              Production Bundle Size (Gzipped)
            </div>
            <div className="mt-0.5 font-mono text-[11px] leading-[1.45] text-[var(--ink-muted)]">
              Full benchmark app minified with esbuild {WEB_BENCH_ENV.esbuild} + gzip · lower is smaller
            </div>
          </div>
          <div className="px-4 py-4 sm:px-5 sm:py-5">
            <svg
              viewBox={`0 0 ${W} 239`}
              className="block h-auto w-full"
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

              {gzipTicks.map((tick, idx) => {
                const x = trackX + (tick / maxGzipKb) * trackW;
                return (
                  <g key={tick}>
                    <line x1={x} y1={6} x2={x} y2={210} stroke="var(--chart-grid)" />
                    <text
                      x={x}
                      y={229}
                      textAnchor={tickAnchor(idx, gzipTicks.length)}
                      fill="var(--ink-muted)"
                      fontSize="10"
                      fontFamily="var(--font-mono)"
                    >
                      {tick} KB
                    </text>
                  </g>
                );
              })}

              {frameworks.map((fw, idx) => {
                const y = 14 + idx * 33;
                const barH = 19;
                const midY = y + barH / 2;
                const kb = fw.gzipBytes / 1000;
                const w = Math.min(trackW, (kb / maxGzipKb) * trackW);
                const isExp = fw.id === "exp_ui" || fw.id === "exp";
                return (
                  <g key={fw.id}>
                    <text
                      x={0}
                      y={midY}
                      dy="0.35em"
                      textAnchor="start"
                      fill={isExp ? "var(--ink-primary)" : "var(--ink-secondary)"}
                      fontSize="11.5"
                      fontWeight={isExp ? "600" : "500"}
                      fontFamily="var(--font-sans)"
                    >
                      {fw.name}
                    </text>
                    <rect
                      x={trackX}
                      y={y}
                      width={trackW}
                      height={barH}
                      rx={4}
                      fill="var(--chart-track)"
                    />
                    <rect
                      x={trackX}
                      y={y}
                      width={Math.max(4, w)}
                      height={barH}
                      rx={4}
                      fill={FRAMEWORK_COLORS[fw.id]}
                    />
                    <text
                      x={valueEndX}
                      y={midY}
                      dy="0.35em"
                      textAnchor="end"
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

  // Shared left rail with CompilerOverheadChart (trackX = 162)
  const W = 940;
  const trackX = 162;
  const trackW = 612; // trackRight = 774
  const ratioEndX = 834;
  const ticks = [0, 0.25, 0.5, 0.75, 1.0];

  const MW = 340;

  return (
    <div className="overflow-hidden rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)]">
      <div className="flex flex-wrap items-center justify-between gap-2 border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-4 py-3 sm:px-5 sm:py-3.5">
        <div>
          <div className="text-[13.5px] font-semibold tracking-[-0.01em] text-[var(--ink-primary)]">
            B5 Parity Workload: Exp vs {EFFECT_TS_B5.baselineVersion}
          </div>
          <div className="mt-0.5 font-mono text-[11px] leading-[1.45] text-[var(--ink-muted)]">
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

      <div className="px-4 py-4 sm:px-5 sm:py-5">
        {/* Desktop / Tablet SVG */}
        <svg
          viewBox={`0 0 ${W} 212`}
          className="hidden h-auto w-full sm:block"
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

          {ticks.map((tick, idx) => {
            const x = trackX + tick * trackW;
            return (
              <g key={tick}>
                <line x1={x} y1={6} x2={x} y2={180} stroke="var(--chart-grid)" />
                <text
                  x={x}
                  y={200}
                  textAnchor={tickAnchor(idx, ticks.length)}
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
            const y = 14 + idx * 43;
            const expW = Math.max(6, Math.min(trackW, r.expRatio * trackW));
            const midY = y + 12;
            return (
              <g key={r.label}>
                <text
                  x={0}
                  y={midY}
                  dy="0.35em"
                  textAnchor="start"
                  fill="var(--ink-primary)"
                  fontSize="11.5"
                  fontWeight="500"
                  fontFamily="var(--font-sans)"
                >
                  {r.label}
                </text>

                {/* Exp track + proportional bar */}
                <rect
                  x={trackX}
                  y={y}
                  width={trackW}
                  height={11}
                  rx={3}
                  fill="var(--chart-track)"
                />
                <rect
                  x={trackX}
                  y={y}
                  width={expW}
                  height={11}
                  rx={3}
                  fill="var(--chart-exp)"
                />

                {/* Effect-TS 1.000x reference bar */}
                <rect
                  x={trackX}
                  y={y + 15}
                  width={trackW}
                  height={9}
                  rx={3}
                  fill="var(--chart-effectts)"
                  opacity={0.42}
                />

                {/* Strictly aligned right-hand value column */}
                <text
                  x={ratioEndX}
                  y={midY}
                  dy="0.35em"
                  textAnchor="end"
                  fill="var(--accent-pure)"
                  fontSize="11"
                  fontWeight="600"
                  fontFamily="var(--font-mono)"
                >
                  {r.ratioText}
                </text>
                <text
                  x={W}
                  y={midY}
                  dy="0.35em"
                  textAnchor="end"
                  fill="var(--ink-secondary)"
                  fontSize="11"
                  fontWeight="500"
                  fontFamily="var(--font-mono)"
                >
                  {r.deltaText}
                </text>
              </g>
            );
          })}
        </svg>

        {/* Mobile stacked-label SVG */}
        <svg
          viewBox={`0 0 ${MW} 236`}
          className="block h-auto w-full sm:hidden"
          role="img"
          aria-labelledby="b5-chart-mobile-title b5-chart-mobile-desc"
        >
          <title id="b5-chart-mobile-title">Exp vs Effect v4 B5 Parity Ratios</title>
          <desc id="b5-chart-mobile-desc">
            Relative to {EFFECT_TS_B5.baselineVersion} at 1.000x across V8, JSC, heap, and bundle.
          </desc>

          {ticks.map((tick, idx) => {
            const x = tick * MW;
            return (
              <g key={tick}>
                {rows.map((r, rIdx) => {
                  const barTop = 4 + rIdx * 51 + 15;
                  return (
                    <line
                      key={r.label}
                      x1={x}
                      y1={barTop}
                      x2={x}
                      y2={barTop + 25}
                      stroke="var(--chart-grid)"
                    />
                  );
                })}
                <text
                  x={x}
                  y={226}
                  textAnchor={tickAnchor(idx, ticks.length)}
                  fill="var(--ink-muted)"
                  fontSize="10"
                  fontFamily="var(--font-mono)"
                >
                  {Math.round(tick * 100)}%
                </text>
              </g>
            );
          })}

          {rows.map((r, idx) => {
            const y = 4 + idx * 51;
            const expW = Math.max(6, Math.min(MW, r.expRatio * MW));
            return (
              <g key={r.label}>
                <text
                  x={0}
                  y={y + 11}
                  textAnchor="start"
                  fill="var(--ink-primary)"
                  fontSize="11"
                  fontWeight="500"
                  fontFamily="var(--font-sans)"
                >
                  {r.label}
                </text>
                <text
                  x={MW}
                  y={y + 11}
                  textAnchor="end"
                  fill="var(--accent-pure)"
                  fontSize="10.5"
                  fontWeight="600"
                  fontFamily="var(--font-mono)"
                >
                  {r.ratioText}{" "}
                  <tspan fill="var(--ink-secondary)" fontWeight="500">
                    {r.deltaText}
                  </tspan>
                </text>
                <rect x={0} y={y + 17} width={MW} height={9.5} rx={3} fill="var(--chart-track)" />
                <rect x={0} y={y + 17} width={expW} height={9.5} rx={3} fill="var(--chart-exp)" />
                <rect
                  x={0}
                  y={y + 30}
                  width={MW}
                  height={7.5}
                  rx={2.5}
                  fill="var(--chart-effectts)"
                  opacity={0.42}
                />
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

  // Shared left rail with EffectTsComparisonChart (trackX = 162)
  const W = 940;
  const trackX = 162;
  const trackW = 682; // trackRight = 844
  const numEndX = 910;
  const engineStartX = 920;
  const maxVal = 1.2;
  const ticks = [0, 0.25, 0.5, 0.75, 1.0, 1.2];

  const MW = 340;

  return (
    <div className="overflow-hidden rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)]">
      <div className="flex flex-wrap items-center justify-between gap-2 border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-4 py-3 sm:px-5 sm:py-3.5">
        <div>
          <div className="text-[13.5px] font-semibold tracking-[-0.01em] text-[var(--ink-primary)]">
            JS Lowering Overhead vs Hand-Written ES2022+ Baseline
          </div>
          <div className="mt-0.5 font-mono text-[11px] leading-[1.45] text-[var(--ink-muted)]">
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
      <div className="px-4 py-4 sm:px-5 sm:py-5">
        {/* Desktop / Tablet SVG */}
        <svg
          viewBox={`0 0 ${W} 174`}
          className="hidden h-auto w-full sm:block"
          role="img"
          aria-labelledby="js-overhead-title js-overhead-desc"
        >
          <title id="js-overhead-title">Exp JS Lowering Overhead vs Hand-Written JS</title>
          <desc id="js-overhead-desc">
            B1 Pure Compute runs at 0.992x V8 and 1.006x JSC, B3 Service Handler at 1.000x V8 and
            1.002x JSC, and B4 Sync Fail at 0.931x V8 and 0.666x JSC.
          </desc>

          {ticks.map((tick, idx) => {
            const x = trackX + (tick / maxVal) * trackW;
            const isFloor = tick === 1.0;
            return (
              <g key={tick}>
                <line
                  x1={x}
                  y1={6}
                  x2={x}
                  y2={142}
                  stroke={isFloor ? "var(--border-strong)" : "var(--chart-grid)"}
                  strokeDasharray={isFloor ? "4 3" : undefined}
                  strokeWidth={isFloor ? 1.25 : 1}
                />
                <text
                  x={x}
                  y={162}
                  textAnchor={tickAnchor(idx, ticks.length)}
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
            const y = 14 + idx * 44;
            const v8W = Math.min(trackW, (r.v8 / maxVal) * trackW);
            const jscW = Math.min(trackW, (r.jsc / maxVal) * trackW);
            return (
              <g key={r.id}>
                <text
                  x={0}
                  y={y + 13}
                  dy="0.35em"
                  textAnchor="start"
                  fill="var(--ink-primary)"
                  fontSize="11.5"
                  fontWeight="500"
                  fontFamily="var(--font-sans)"
                >
                  {r.id}
                </text>

                <rect
                  x={trackX}
                  y={y}
                  width={trackW}
                  height={11}
                  rx={3}
                  fill="var(--chart-track)"
                />
                <rect
                  x={trackX}
                  y={y}
                  width={Math.max(4, v8W)}
                  height={11}
                  rx={3}
                  fill="var(--chart-exp)"
                />
                <text
                  x={numEndX}
                  y={y + 5.5}
                  dy="0.35em"
                  textAnchor="end"
                  fill="var(--accent-pure)"
                  fontSize="10.5"
                  fontWeight="600"
                  fontFamily="var(--font-mono)"
                >
                  {r.v8.toFixed(3)}x
                </text>
                <text
                  x={engineStartX}
                  y={y + 5.5}
                  dy="0.35em"
                  textAnchor="start"
                  fill="var(--ink-muted)"
                  fontSize="10.5"
                  fontWeight="500"
                  fontFamily="var(--font-mono)"
                >
                  V8
                </text>

                <rect
                  x={trackX}
                  y={y + 15}
                  width={trackW}
                  height={11}
                  rx={3}
                  fill="var(--chart-track)"
                />
                <rect
                  x={trackX}
                  y={y + 15}
                  width={Math.max(4, jscW)}
                  height={11}
                  rx={3}
                  fill="var(--chart-solid)"
                />
                <text
                  x={numEndX}
                  y={y + 20.5}
                  dy="0.35em"
                  textAnchor="end"
                  fill="var(--accent-effect)"
                  fontSize="10.5"
                  fontWeight="500"
                  fontFamily="var(--font-mono)"
                >
                  {r.jsc.toFixed(3)}x
                </text>
                <text
                  x={engineStartX}
                  y={y + 20.5}
                  dy="0.35em"
                  textAnchor="start"
                  fill="var(--ink-muted)"
                  fontSize="10.5"
                  fontWeight="500"
                  fontFamily="var(--font-mono)"
                >
                  JSC
                </text>
              </g>
            );
          })}
        </svg>

        {/* Mobile stacked-label SVG */}
        <svg
          viewBox={`0 0 ${MW} 196`}
          className="block h-auto w-full sm:hidden"
          role="img"
          aria-labelledby="js-overhead-mobile-title js-overhead-mobile-desc"
        >
          <title id="js-overhead-mobile-title">Exp JS Lowering Overhead vs Hand-Written JS</title>
          <desc id="js-overhead-mobile-desc">
            B1 Pure Compute runs at 0.992x V8 and 1.006x JSC, B3 Service Handler at 1.000x V8 and
            1.002x JSC, and B4 Sync Fail at 0.931x V8 and 0.666x JSC.
          </desc>

          {[0, 0.5, 1.0, 1.2].map((tick, idx, arr) => {
            const x = (tick / maxVal) * MW;
            const isFloor = tick === 1.0;
            return (
              <g key={tick}>
                {rows.map((r, rIdx) => {
                  const barTop = 4 + rIdx * 54 + 15;
                  return (
                    <line
                      key={r.id}
                      x1={x}
                      y1={barTop}
                      x2={x}
                      y2={barTop + 27}
                      stroke={isFloor ? "var(--border-strong)" : "var(--chart-grid)"}
                      strokeDasharray={isFloor ? "3 2" : undefined}
                      strokeWidth={isFloor ? 1.25 : 1}
                    />
                  );
                })}
                <text
                  x={x}
                  y={186}
                  textAnchor={tickAnchor(idx, arr.length)}
                  fill={isFloor ? "var(--ink-secondary)" : "var(--ink-muted)"}
                  fontSize="10"
                  fontFamily="var(--font-mono)"
                >
                  {tick.toFixed(2)}x
                </text>
              </g>
            );
          })}

          {rows.map((r, idx) => {
            const y = 4 + idx * 54;
            const v8W = Math.min(MW, (r.v8 / maxVal) * MW);
            const jscW = Math.min(MW, (r.jsc / maxVal) * MW);
            return (
              <g key={r.id}>
                <text
                  x={0}
                  y={y + 11}
                  textAnchor="start"
                  fill="var(--ink-primary)"
                  fontSize="11.5"
                  fontWeight="500"
                  fontFamily="var(--font-sans)"
                >
                  {r.id}
                </text>
                <text
                  x={MW}
                  y={y + 11}
                  textAnchor="end"
                  fontSize="10"
                  fontFamily="var(--font-mono)"
                >
                  <tspan fill="var(--accent-pure)" fontWeight="600">
                    {r.v8.toFixed(3)}x V8
                  </tspan>
                  <tspan fill="var(--ink-muted)"> · </tspan>
                  <tspan fill="var(--accent-effect)" fontWeight="500">
                    {r.jsc.toFixed(3)}x JSC
                  </tspan>
                </text>
                <rect x={0} y={y + 17} width={MW} height={9.5} rx={3} fill="var(--chart-track)" />
                <rect x={0} y={y + 17} width={Math.max(4, v8W)} height={9.5} rx={3} fill="var(--chart-exp)" />
                <rect x={0} y={y + 30} width={MW} height={9.5} rx={3} fill="var(--chart-track)" />
                <rect x={0} y={y + 30} width={Math.max(4, jscW)} height={9.5} rx={3} fill="var(--chart-solid)" />
              </g>
            );
          })}
        </svg>
      </div>
    </div>
  );
}
