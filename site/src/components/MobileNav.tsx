import * as React from "react";
import {
  Dialog,
  DialogBackdrop,
  DialogClose,
  DialogContent,
  DialogTitle,
  DialogTrigger,
} from "@ui-sdk/react/dialog";
import { Menu, Search, X } from "lucide-react";
import {
  DOCS_DOMAINS,
  TOP_NAV,
  getSidebarForDomain,
  inferDocsDomain,
  type DocsDomain,
} from "../data/navigation";

interface MobileNavProps {
  currentPath: string;
}

export function MobileNav({ currentPath }: MobileNavProps) {
  const normalized = currentPath.replace(/\/$/, "") || "/";
  const initialDomain: DocsDomain = normalized.startsWith("/docs")
    ? inferDocsDomain(normalized)
    : "language";
  const [selectedDomain, setSelectedDomain] = React.useState<DocsDomain>(initialDomain);
  const [uiFilter, setUiFilter] = React.useState("");

  const sidebarGroups = React.useMemo(() => {
    const groups = getSidebarForDomain(selectedDomain);
    if (selectedDomain !== "ui-kit" || !uiFilter.trim()) {
      return groups;
    }
    const q = uiFilter.trim().toLowerCase();
    return groups
      .map((g) => ({
        ...g,
        items: g.items.filter(
          (item) =>
            item.title.toLowerCase().includes(q) ||
            item.description.toLowerCase().includes(q)
        ),
      }))
      .filter((g) => g.items.length > 0);
  }, [selectedDomain, uiFilter]);

  return (
    <Dialog>
      <DialogTrigger
        aria-label="Open navigation menu"
        className="inline-flex lg:hidden h-8 w-8 items-center justify-center rounded-lg border border-[var(--border-hairline)] bg-[var(--bg-subtle)] text-[var(--ink-secondary)] hover:bg-[var(--bg-hover)] hover:text-[var(--ink-primary)] cursor-pointer"
      >
        <Menu className="h-4 w-4" aria-hidden="true" />
      </DialogTrigger>
      <DialogBackdrop />
      <DialogContent className="mobile-drawer-content">
        <div className="flex items-center justify-between border-b border-[var(--border-hairline)] px-4 py-3.5">
          <DialogTitle className="text-sm font-semibold tracking-[-0.02em] text-[var(--ink-primary)]">
            Exp Documentation
          </DialogTitle>
          <DialogClose
            aria-label="Close navigation menu"
            className="inline-flex h-7 w-7 items-center justify-center rounded-md text-[var(--ink-muted)] hover:bg-[var(--bg-hover)] hover:text-[var(--ink-primary)] cursor-pointer"
          >
            <X className="h-4 w-4" aria-hidden="true" />
          </DialogClose>
        </div>

        <div className="border-b border-[var(--border-hairline)] px-3 py-3 space-y-2.5">
          {/* Quick Top Destinations */}
          <div className="flex flex-wrap gap-1.5">
            {TOP_NAV.filter(
              (item) => item.href === "/playground" || item.href === "/docs/benchmarks"
            ).map((item) => {
              const active = normalized === item.href;
              return (
                <a
                  key={item.href}
                  href={item.href}
                  className={`rounded-md border px-2.5 py-1 text-[12px] font-medium transition-colors ${
                    active
                      ? "border-[var(--border-strong)] bg-[var(--bg-active)] text-[var(--ink-primary)]"
                      : "border-[var(--border-hairline)] bg-[var(--bg-subtle)] text-[var(--ink-secondary)] hover:text-[var(--ink-primary)]"
                  }`}
                >
                  {item.label}
                </a>
              );
            })}
            <a
              href="https://github.com/wingleeio/exp"
              target="_blank"
              rel="noreferrer"
              className="rounded-md border border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-2.5 py-1 text-[12px] font-medium text-[var(--ink-secondary)] hover:text-[var(--ink-primary)] transition-colors"
            >
              GitHub ↗
            </a>
          </div>

          {/* 3-Domain Segmented Switcher */}
          <div
            role="tablist"
            aria-label="Documentation domain"
            className="grid grid-cols-3 gap-0.5 rounded-lg border border-[var(--border-hairline)] bg-[var(--bg-subtle)] p-0.5"
          >
            {DOCS_DOMAINS.map((d) => {
              const isSelected = d.id === selectedDomain;
              return (
                <button
                  key={d.id}
                  type="button"
                  role="tab"
                  aria-selected={isSelected}
                  onClick={() => {
                    setSelectedDomain(d.id);
                    if (d.id !== "ui-kit") setUiFilter("");
                  }}
                  className={`rounded-[6px] px-2 py-1.5 text-[12px] font-medium transition-all cursor-pointer ${
                    isSelected
                      ? "bg-[var(--bg-raised)] text-[var(--ink-primary)] shadow-[var(--shadow-card)]"
                      : "text-[var(--ink-muted)] hover:text-[var(--ink-primary)]"
                  }`}
                >
                  {d.shortLabel}
                </button>
              );
            })}
          </div>

          {/* Instant Filter for 58 UI Kit Primitives */}
          {selectedDomain === "ui-kit" && (
            <div className="relative">
              <Search
                className="pointer-events-none absolute left-2.5 top-1/2 h-3.5 w-3.5 -translate-y-1/2 text-[var(--ink-muted)]"
                aria-hidden="true"
              />
              <input
                type="search"
                value={uiFilter}
                onChange={(e) => setUiFilter(e.target.value)}
                placeholder="Filter 58 primitives..."
                aria-label="Filter UI Kit primitives"
                className="w-full rounded-md border border-[var(--border-hairline)] bg-[var(--bg-code)] py-1.5 pl-8 pr-2.5 text-[12.5px] text-[var(--ink-primary)] placeholder:text-[var(--ink-muted)] focus:border-[var(--border-strong)] focus:outline-none"
              />
            </div>
          )}
        </div>

        <nav
          aria-label="Mobile documentation navigation"
          className="flex-1 overflow-y-auto px-3 py-4 space-y-5"
        >
          {sidebarGroups.length === 0 ? (
            <div className="px-2.5 py-6 text-center text-[13px] text-[var(--ink-muted)]">
              No matching primitives for "{uiFilter}"
            </div>
          ) : (
            sidebarGroups.map((group) => (
              <div key={group.label}>
                <div className="flex items-center justify-between px-2.5 pb-1.5">
                  <span className="font-mono text-[10.5px] font-semibold uppercase tracking-[0.07em] text-[var(--ink-muted)]">
                    {group.label}
                  </span>
                  {group.showCount && (
                    <span className="font-mono text-[10px] tabular-nums text-[var(--ink-faint)]">
                      {group.items.length}
                    </span>
                  )}
                </div>
                <div className="space-y-0.5">
                  {group.items.map((item) => {
                    const active = normalized === item.href;
                    return (
                      <a
                        key={item.href}
                        href={item.href}
                        aria-current={active ? "page" : undefined}
                        className={`block rounded-md px-2.5 py-1.5 text-[13.5px] transition-colors ${
                          active
                            ? "bg-[var(--bg-active)] font-medium text-[var(--ink-primary)]"
                            : "text-[var(--ink-secondary)] hover:bg-[var(--bg-hover)] hover:text-[var(--ink-primary)]"
                        }`}
                      >
                        {item.title}
                      </a>
                    );
                  })}
                </div>
              </div>
            ))
          )}
        </nav>
      </DialogContent>
    </Dialog>
  );
}
