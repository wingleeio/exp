import * as React from "react";
import { ArrowUpRight, Search, ShieldCheck, X } from "lucide-react";
import {
  UI_KIT_CATEGORIES,
  UI_KIT_PRIMITIVES,
  type UiKitCategory,
} from "../data/ui-kit";

type CategoryFilter = "All" | UiKitCategory;

const CATEGORY_COUNTS: Record<CategoryFilter, number> = {
  All: UI_KIT_PRIMITIVES.length,
  Controls: UI_KIT_PRIMITIVES.filter((p) => p.category === "Controls").length,
  Overlays: UI_KIT_PRIMITIVES.filter((p) => p.category === "Overlays").length,
  "Menus & Selection": UI_KIT_PRIMITIVES.filter((p) => p.category === "Menus & Selection").length,
  "Disclosure & Layout": UI_KIT_PRIMITIVES.filter((p) => p.category === "Disclosure & Layout").length,
  "Forms & Inputs": UI_KIT_PRIMITIVES.filter((p) => p.category === "Forms & Inputs").length,
  "Pickers & Media": UI_KIT_PRIMITIVES.filter((p) => p.category === "Pickers & Media").length,
  "Data & IDE": UI_KIT_PRIMITIVES.filter((p) => p.category === "Data & IDE").length,
};

function badgeToneClass(tone: "pure" | "effect" | "warning"): string {
  switch (tone) {
    case "pure":
      return "border-[var(--accent-pure-border)] bg-[var(--accent-pure-bg)] text-[var(--accent-pure)]";
    case "effect":
      return "border-[var(--accent-effect-border)] bg-[var(--accent-effect-bg)] text-[var(--accent-effect)]";
    case "warning":
      return "border-[var(--accent-error-border)] bg-[var(--accent-error-bg)] text-[var(--accent-error)]";
  }
}

export function UiKitExplorer() {
  const [query, setQuery] = React.useState("");
  const [category, setCategory] = React.useState<CategoryFilter>("All");

  const filtered = React.useMemo(() => {
    const q = query.trim().toLowerCase();
    return UI_KIT_PRIMITIVES.filter((p) => {
      if (category !== "All" && p.category !== category) return false;
      if (!q) return true;
      return (
        p.name.toLowerCase().includes(q) ||
        p.id.toLowerCase().includes(q) ||
        p.slug.toLowerCase().includes(q) ||
        p.importPath.toLowerCase().includes(q) ||
        p.category.toLowerCase().includes(q) ||
        (p.scope?.toLowerCase().includes(q) ?? false) ||
        p.tagline.toLowerCase().includes(q) ||
        p.summary.toLowerCase().includes(q) ||
        p.parts.some((part) => part.toLowerCase().includes(q)) ||
        p.agentActions.some((act) => act.toLowerCase().includes(q)) ||
        (p.badge?.label.toLowerCase().includes(q) ?? false)
      );
    });
  }, [query, category]);

  const filterOptions: CategoryFilter[] = ["All", ...UI_KIT_CATEGORIES];

  return (
    <div
      data-testid="ui-kit-explorer"
      className="not-prose my-6 overflow-hidden rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)]"
    >
      {/* Search + Count Header */}
      <div className="border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] p-4 sm:px-5">
        <div className="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
          <div className="relative flex-1 min-w-0">
            <Search
              className="pointer-events-none absolute left-3 top-1/2 h-3.5 w-3.5 -translate-y-1/2 text-[var(--ink-muted)]"
              aria-hidden="true"
            />
            <input
              type="search"
              value={query}
              onChange={(e) => setQuery(e.target.value)}
              aria-label="Filter 58 EXP UI Kit primitives"
              placeholder="Search primitives (Dialog, Waterfall, DialogScope, openAsync, [REDACTED])..."
              className="h-9 w-full rounded-lg border border-[var(--border-hairline)] bg-[var(--bg-canvas)] pl-9 pr-8 text-[13px] text-[var(--ink-primary)] placeholder:text-[var(--ink-muted)] transition-colors focus:border-[var(--border-strong)] focus:outline-none"
            />
            {query.length > 0 && (
              <button
                type="button"
                onClick={() => setQuery("")}
                aria-label="Clear search query"
                className="absolute right-2 top-1/2 -translate-y-1/2 inline-flex h-5 w-5 items-center justify-center rounded text-[var(--ink-muted)] hover:bg-[var(--bg-hover)] hover:text-[var(--ink-primary)] cursor-pointer"
              >
                <X className="h-3.5 w-3.5" aria-hidden="true" />
              </button>
            )}
          </div>

          <div
            data-testid="ui-kit-count"
            className="shrink-0 font-mono text-[11.5px] tabular-nums text-[var(--ink-muted)]"
          >
            Showing{" "}
            <strong className="font-semibold text-[var(--ink-primary)]">{filtered.length}</strong>{" "}
            of {UI_KIT_PRIMITIVES.length} primitives
          </div>
        </div>

        {/* Category Filter Pills */}
        <div
          role="tablist"
          aria-label="UI Kit primitive categories"
          className="mt-3 flex flex-wrap gap-1.5"
        >
          {filterOptions.map((cat) => {
            const active = category === cat;
            return (
              <button
                key={cat}
                type="button"
                role="tab"
                aria-selected={active}
                onClick={() => setCategory(cat)}
                className={`inline-flex items-center gap-1.5 rounded-md border px-2.5 py-1 text-[12px] font-medium transition-colors cursor-pointer ${
                  active
                    ? "border-[var(--border-strong)] bg-[var(--bg-active)] text-[var(--ink-primary)] shadow-[var(--specular-top)]"
                    : "border-[var(--border-hairline)] bg-[var(--bg-canvas)] text-[var(--ink-secondary)] hover:border-[var(--border-strong)] hover:text-[var(--ink-primary)]"
                }`}
              >
                <span>{cat === "All" ? "All 58" : cat}</span>
                <span
                  className={`font-mono text-[10.5px] tabular-nums ${
                    active ? "text-[var(--accent-pure)]" : "text-[var(--ink-muted)]"
                  }`}
                >
                  {CATEGORY_COUNTS[cat]}
                </span>
              </button>
            );
          })}
        </div>
      </div>

      {/* Results Grid */}
      <div className="p-4 sm:p-5">
        {filtered.length === 0 ? (
          <div className="flex flex-col items-center justify-center rounded-lg border border-dashed border-[var(--border-hairline)] bg-[var(--bg-canvas)] px-4 py-10 text-center">
            <p className="m-0 text-[13.5px] text-[var(--ink-secondary)]">
              No primitives match{" "}
              <span className="font-mono text-[var(--ink-primary)]">"{query}"</span>
              {category !== "All" ? ` in ${category}` : ""}.
            </p>
            <button
              type="button"
              onClick={() => {
                setQuery("");
                setCategory("All");
              }}
              className="mt-3 rounded-md border border-[var(--border-strong)] bg-[var(--bg-surface)] px-3 py-1.5 text-[12px] font-medium text-[var(--ink-primary)] hover:bg-[var(--bg-hover)] cursor-pointer"
            >
              Reset filters
            </button>
          </div>
        ) : (
          <div
            data-testid="ui-kit-grid"
            className="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-3"
          >
            {filtered.map((p) => (
              <a
                key={p.id}
                id={`kit-${p.id}`}
                href={`/docs/ui-kit/${p.slug}`}
                data-testid={`kit-card-${p.id}`}
                className="group flex min-w-0 flex-col justify-between gap-3 rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-canvas)] p-4 no-underline transition-all hover:border-[var(--border-strong)] hover:bg-[var(--bg-hover)]"
              >
                <div className="space-y-1.5 min-w-0">
                  <div className="flex items-start justify-between gap-2">
                    <div className="min-w-0">
                      <div className="flex items-center gap-1.5">
                        <span className="text-[14px] font-semibold tracking-[-0.015em] text-[var(--ink-primary)] group-hover:text-[var(--accent-effect)] transition-colors">
                          {p.name}
                        </span>
                        {p.badge && (
                          <span
                            className={`rounded border px-1.5 py-0.5 font-mono text-[9.5px] font-semibold leading-none ${badgeToneClass(
                              p.badge.tone
                            )}`}
                          >
                            {p.badge.label}
                          </span>
                        )}
                      </div>
                      <code className="mt-0.5 block truncate font-mono text-[11px] text-[var(--ink-muted)]">
                        {p.importPath}
                      </code>
                    </div>
                    <ArrowUpRight className="h-4 w-4 shrink-0 text-[var(--ink-faint)] transition-transform group-hover:translate-x-0.5 group-hover:-translate-y-0.5 group-hover:text-[var(--ink-primary)]" />
                  </div>

                  <p className="m-0 text-[12.5px] leading-[1.5] text-[var(--ink-secondary)] line-clamp-2">
                    {p.tagline}
                  </p>
                </div>

                <div className="flex flex-wrap items-center justify-between gap-1.5 border-t border-[var(--border-hairline)] pt-2.5 font-mono text-[10.5px]">
                  {p.scope ? (
                    <span className="truncate font-medium text-[var(--accent-effect)]">
                      {p.scope}
                    </span>
                  ) : (
                    <span className="text-[var(--ink-muted)]">Direct</span>
                  )}

                  <div className="flex items-center gap-1.5 shrink-0">
                    {p.sensitive && (
                      <span className="inline-flex items-center gap-0.5 text-[var(--accent-error)]">
                        <ShieldCheck className="h-3 w-3" />
                      </span>
                    )}
                    <span className="rounded border border-[var(--border-hairline)] bg-[var(--bg-surface)] px-1.5 py-0.5 text-[10px] text-[var(--ink-muted)]">
                      {p.parts.length} {p.parts.length === 1 ? "part" : "parts"}
                    </span>
                    {p.agentActions.length > 0 && (
                      <span className="rounded border border-[var(--accent-pure-border)] bg-[var(--accent-pure-bg)] px-1.5 py-0.5 text-[10px] text-[var(--accent-pure)]">
                        {p.agentActions.length} act
                      </span>
                    )}
                  </div>
                </div>
              </a>
            ))}
          </div>
        )}
      </div>
    </div>
  );
}
