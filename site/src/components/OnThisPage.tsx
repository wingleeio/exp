import * as React from "react";

export interface TocHeading {
  id: string;
  text: string;
  depth?: 2 | 3;
}

export function OnThisPage({ headings }: { headings: TocHeading[] }) {
  const [activeId, setActiveId] = React.useState<string>(headings[0]?.id ?? "");

  React.useEffect(() => {
    if (headings.length === 0) return;
    const elements = headings
      .map((h) => document.getElementById(h.id))
      .filter((el): el is HTMLElement => Boolean(el));

    if (elements.length === 0) return;

    const observer = new IntersectionObserver(
      (entries) => {
        const visible = entries
          .filter((e) => e.isIntersecting)
          .sort((a, b) => a.boundingClientRect.top - b.boundingClientRect.top);
        if (visible.length > 0) {
          setActiveId(visible[0].target.id);
        }
      },
      { rootMargin: "-72px 0px -70% 0px", threshold: 0.1 }
    );

    for (const el of elements) observer.observe(el);
    return () => observer.disconnect();
  }, [headings]);

  if (headings.length === 0) return null;

  return (
    <aside className="hidden xl:block w-56 shrink-0">
      <div className="sticky top-[84px] max-h-[calc(100vh-110px)] overflow-y-auto pl-2">
        <div className="mb-3 font-mono text-[11px] font-semibold uppercase tracking-[0.06em] text-[var(--ink-muted)]">
          On this page
        </div>
        <ul className="space-y-1 border-l border-[var(--border-hairline)]">
          {headings.map((h) => {
            const active = activeId === h.id;
            return (
              <li key={h.id}>
                <a
                  href={`#${h.id}`}
                  className={`-ml-px block border-l-2 py-1 text-[12.5px] leading-[1.45] transition-colors ${
                    h.depth === 3 ? "pl-5" : "pl-3"
                  } ${
                    active
                      ? "border-[var(--ink-primary)] font-medium text-[var(--ink-primary)]"
                      : "border-transparent text-[var(--ink-muted)] hover:border-[var(--border-strong)] hover:text-[var(--ink-primary)]"
                  }`}
                >
                  {h.text}
                </a>
              </li>
            );
          })}
        </ul>
      </div>
    </aside>
  );
}
