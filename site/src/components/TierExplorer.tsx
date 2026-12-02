import * as React from "react";
import { LOWERING_TIERS } from "../data/benchmarks";
import { analyzeExpFallback, highlightJs, renderExpCodeHtml } from "../lib/highlight-targets";

export function TierExplorer() {
  const [activeId, setActiveId] = React.useState(LOWERING_TIERS[0].id);
  const active = LOWERING_TIERS.find((t) => t.id === activeId) ?? LOWERING_TIERS[0];

  const expHtml = React.useMemo(() => {
    const { tokens } = analyzeExpFallback(active.expSnippet);
    return renderExpCodeHtml(active.expSnippet, tokens, [], false);
  }, [active.expSnippet]);

  const jsHtml = React.useMemo(() => highlightJs(active.jsSnippet), [active.jsSnippet]);

  return (
    <div className="overflow-hidden rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)]">
      <div className="grid grid-cols-1 lg:grid-cols-12">
        {/* Tier rail */}
        <div
          role="tablist"
          aria-label="Stratified lowering tiers"
          className="divide-y divide-[var(--border-hairline)] border-b lg:border-b-0 lg:border-r border-[var(--border-hairline)] lg:col-span-5"
        >
          {LOWERING_TIERS.map((t) => {
            const selected = t.id === active.id;
            const toneBadge =
              t.tone === "pure"
                ? "text-[var(--accent-pure)]"
                : t.tone === "effect"
                  ? "text-[var(--accent-effect)]"
                  : "text-[var(--accent-error)]";
            return (
              <button
                key={t.id}
                type="button"
                role="tab"
                aria-selected={selected}
                onClick={() => setActiveId(t.id)}
                className={`flex w-full items-start justify-between gap-3 px-4 py-3 text-left transition-colors cursor-pointer ${
                  selected
                    ? "bg-[var(--bg-active)]"
                    : "bg-transparent hover:bg-[var(--bg-subtle)]"
                }`}
              >
                <div className="min-w-0">
                  <div className="flex items-center gap-2">
                    <span className={`font-mono text-[11.5px] font-semibold ${toneBadge}`}>
                      {t.tier}
                    </span>
                    <span className="text-[13.5px] font-semibold text-[var(--ink-primary)]">
                      {t.name}
                    </span>
                  </div>
                  <div className="mt-0.5 font-mono text-[11.5px] text-[var(--ink-muted)] truncate">
                    {t.row}
                  </div>
                </div>
                <span className="shrink-0 font-mono text-[11px] text-[var(--ink-secondary)]">
                  {t.runtimeCost.split(",")[0]}
                </span>
              </button>
            );
          })}
        </div>

        {/* Lowering detail & side-by-side preview */}
        <div className="flex flex-col bg-[var(--bg-code)] lg:col-span-7">
          <div className="border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-4 py-3 space-y-1">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <span className="text-[14px] font-semibold text-[var(--ink-primary)]">
                {active.tier}: {active.name}
              </span>
              <span className="font-mono text-[11px] tabular-nums text-[var(--accent-pure)]">
                Budget: {active.budget}
              </span>
            </div>
            <p className="m-0 text-[13px] leading-[1.55] text-[var(--ink-secondary)]">
              {active.jsLowering}. Cost: <strong className="text-[var(--ink-primary)]">{active.runtimeCost}</strong>.
            </p>
          </div>

          <div className="grid flex-1 grid-cols-1 md:grid-cols-2 divide-y md:divide-y-0 md:divide-x divide-[var(--border-hairline)]">
            <div className="flex flex-col min-w-0">
              <div className="border-b border-[var(--border-hairline)]/70 px-3.5 py-1.5 font-mono text-[10.5px] uppercase tracking-wider text-[var(--ink-muted)]">
                Exp Construct
              </div>
              <pre className="m-0 flex-1 overflow-auto p-3.5 font-mono text-[12px] leading-[1.62]">
                <code dangerouslySetInnerHTML={{ __html: expHtml }} />
              </pre>
            </div>
            <div className="flex flex-col min-w-0">
              <div className="border-b border-[var(--border-hairline)]/70 px-3.5 py-1.5 font-mono text-[10.5px] uppercase tracking-wider text-[var(--ink-muted)]">
                Emitted ES2022+ JS Pattern
              </div>
              <pre className="m-0 flex-1 overflow-auto p-3.5 font-mono text-[12px] leading-[1.62]">
                <code dangerouslySetInnerHTML={{ __html: jsHtml }} />
              </pre>
            </div>
          </div>
        </div>
      </div>
    </div>
  );
}
