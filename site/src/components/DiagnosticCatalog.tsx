import * as React from "react";
import { DIAGNOSTIC_CATALOG, type DiagnosticDoc } from "../data/diagnostics";

const CATEGORIES: ("All" | DiagnosticDoc["category"])[] = [
  "All",
  "Lexical",
  "Syntax",
  "Limits",
  "Resolution",
  "Type",
  "Effect & Linearity",
  "Traits & Proofs",
  "Warnings",
];

export function DiagnosticCatalog() {
  const [category, setCategory] = React.useState<"All" | DiagnosticDoc["category"]>("All");
  const [query, setQuery] = React.useState("");

  const filtered = React.useMemo(() => {
    const q = query.trim().toLowerCase();
    return DIAGNOSTIC_CATALOG.filter((d) => {
      if (category !== "All" && d.category !== category) return false;
      if (!q) return true;
      return (
        d.code.toLowerCase().includes(q) ||
        d.name.toLowerCase().includes(q) ||
        d.summary.toLowerCase().includes(q)
      );
    });
  }, [category, query]);

  return (
    <div className="my-6 space-y-3">
      {/* Filter controls */}
      <div className="flex flex-wrap items-center justify-between gap-2.5">
        <div className="flex flex-wrap items-center gap-1.5" role="group" aria-label="Filter diagnostics by category">
          {CATEGORIES.map((cat) => {
            const active = category === cat;
            const count =
              cat === "All"
                ? DIAGNOSTIC_CATALOG.length
                : DIAGNOSTIC_CATALOG.filter((d) => d.category === cat).length;
            return (
              <button
                key={cat}
                type="button"
                aria-pressed={active}
                onClick={() => setCategory(cat)}
                className={`rounded-md border px-2 py-1 font-mono text-[11px] transition-colors cursor-pointer ${
                  active
                    ? "border-[var(--border-strong)] bg-[var(--bg-active)] font-semibold text-[var(--ink-primary)]"
                    : "border-[var(--border-hairline)] bg-[var(--bg-surface)] text-[var(--ink-muted)] hover:border-[var(--border-strong)] hover:text-[var(--ink-primary)]"
                }`}
              >
                {cat} ({count})
              </button>
            );
          })}
        </div>

        <input
          type="search"
          value={query}
          onChange={(e) => setQuery(e.target.value)}
          placeholder="Filter E0001..W0010..."
          aria-label="Filter diagnostics"
          className="h-8 w-full sm:w-52 rounded-lg border border-[var(--border-hairline)] bg-[var(--bg-surface)] px-2.5 font-mono text-[12px] text-[var(--ink-primary)] placeholder:text-[var(--ink-muted)]"
        />
      </div>

      {/* Table */}
      <div className="docs-table-wrap !my-0">
        <table>
          <thead>
            <tr>
              <th>Code</th>
              <th>Severity</th>
              <th>Category</th>
              <th>Identifier &amp; Description</th>
            </tr>
          </thead>
          <tbody>
            {filtered.map((d) => (
              <tr key={d.code} id={`diag-${d.code}`} className="scroll-mt-24">
                <td
                  className={`font-mono text-[12px] font-semibold whitespace-nowrap ${
                    d.severity === "warning"
                      ? "text-[var(--accent-error)]"
                      : "text-[var(--accent-danger)]"
                  }`}
                >
                  {d.code}
                </td>
                <td className="font-mono text-[11px] whitespace-nowrap">
                  <span
                    className={`rounded border px-1.5 py-0.5 ${
                      d.severity === "warning"
                        ? "border-[var(--accent-error-border)] bg-[var(--accent-error-bg)] text-[var(--accent-error)]"
                        : "border-[var(--accent-danger-border)] bg-[var(--accent-danger-bg)] text-[var(--accent-danger)]"
                    }`}
                  >
                    {d.severity}
                  </span>
                </td>
                <td className="font-mono text-[11px] text-[var(--ink-muted)] whitespace-nowrap">
                  {d.category}
                </td>
                <td>
                  <span className="font-mono text-[12.5px] font-medium text-[var(--ink-primary)]">
                    {d.name}:
                  </span>{" "}
                  <span>{d.summary}</span>
                </td>
              </tr>
            ))}
            {filtered.length === 0 && (
              <tr>
                <td colSpan={4} className="text-center font-mono text-[12px] text-[var(--ink-muted)] py-6">
                  No diagnostic codes match "{query}".
                </td>
              </tr>
            )}
          </tbody>
        </table>
      </div>
    </div>
  );
}
