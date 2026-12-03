import * as React from "react";
import {
  Dialog,
  DialogBackdrop,
  DialogContent,
  DialogTitle,
} from "@ui-sdk/react/dialog";
import {
  Command,
  CommandEmpty,
  CommandGroup,
  CommandGroupLabel,
  CommandInput,
  CommandItem,
  CommandList,
  CommandSeparator,
} from "@ui-sdk/react/command";
import { useShortcut, useShortcutHint } from "@ui-sdk/react/shortcuts";
import {
  BookOpen,
  Code2,
  Cpu,
  Layers,
  AlertCircle,
  Search,
  CornerDownLeft,
  ArrowUpDown,
} from "lucide-react";
import { SEARCH_INDEX, type SearchEntry } from "../data/search-index";

const GROUPS: SearchEntry["group"][] = [
  "Pages",
  "Language Concepts",
  "UI Kit Primitives",
  "Playground Presets",
  "Diagnostics",
];

function GroupIcon({ group }: { group: SearchEntry["group"] }) {
  switch (group) {
    case "Pages":
      return <BookOpen className="h-3.5 w-3.5 shrink-0 text-[var(--ink-muted)]" aria-hidden="true" />;
    case "Language Concepts":
      return <Cpu className="h-3.5 w-3.5 shrink-0 text-[var(--accent-effect)]" aria-hidden="true" />;
    case "UI Kit Primitives":
      return <Layers className="h-3.5 w-3.5 shrink-0 text-[var(--accent-pure)]" aria-hidden="true" />;
    case "Playground Presets":
      return <Code2 className="h-3.5 w-3.5 shrink-0 text-[var(--accent-pure)]" aria-hidden="true" />;
    case "Diagnostics":
      return <AlertCircle className="h-3.5 w-3.5 shrink-0 text-[var(--accent-error)]" aria-hidden="true" />;
  }
}

export function CommandPalette() {
  const [open, setOpen] = React.useState(false);
  const [query, setQuery] = React.useState("");
  const hint = useShortcutHint("mod+k");

  useShortcut(
    "mod+k",
    (event) => {
      event.preventDefault();
      setOpen((prev) => !prev);
    },
    { description: "Search documentation, concepts, and diagnostics" }
  );

  const entryById = React.useMemo(() => {
    const map = new Map<string, SearchEntry>();
    for (const item of SEARCH_INDEX) map.set(item.id, item);
    return map;
  }, []);

  const filteredGroups = React.useMemo(() => {
    const q = query.trim().toLowerCase();
    return GROUPS.map((group) => {
      const items = SEARCH_INDEX.filter((item) => {
        if (item.group !== group) return false;
        if (!q) {
          // Keep default view focused: show top 6 diagnostics & top 4 UI kit primitives when query is empty
          if (group === "Diagnostics") {
            return ["E0034", "E0043", "E0046", "E0047", "E0049", "W0010"].some((c) =>
              item.title.startsWith(c)
            );
          }
          if (group === "UI Kit Primitives") {
            return ["kit-dialog", "kit-select", "kit-password_input", "kit-waterfall"].includes(
              item.id
            );
          }
          return true;
        }
        return (
          item.title.toLowerCase().includes(q) ||
          item.subtitle.toLowerCase().includes(q) ||
          item.keywords.some((kw) => kw.includes(q))
        );
      });
      return { group, items };
    }).filter((g) => g.items.length > 0);
  }, [query]);

  const handleAction = (value: string) => {
    const entry = entryById.get(value);
    if (!entry) return;
    setOpen(false);
    setQuery("");
    window.location.href = entry.href;
  };

  return (
    <>
      <button
        type="button"
        onClick={() => setOpen(true)}
        aria-label="Search documentation"
        aria-keyshortcuts={hint.ariaKeyshortcuts}
        className="group inline-flex h-8 items-center gap-2 rounded-lg border border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-2.5 text-[12.5px] text-[var(--ink-muted)] transition-colors hover:border-[var(--border-strong)] hover:bg-[var(--bg-hover)] hover:text-[var(--ink-primary)] cursor-pointer"
      >
        <Search className="h-3.5 w-3.5 text-[var(--ink-muted)] group-hover:text-[var(--ink-primary)]" aria-hidden="true" />
        <span className="hidden sm:inline pr-2">Search docs, E0001…</span>
        <kbd className="hidden sm:inline-flex items-center rounded border border-[var(--border-hairline)] bg-[var(--bg-surface)] px-1.5 py-0.5 font-mono text-[10.5px] font-medium text-[var(--ink-muted)]">
          {hint.text}
        </kbd>
      </button>

      <Dialog
        open={open}
        onOpenChange={(next) => {
          setOpen(next);
          if (!next) setQuery("");
        }}
      >
        <DialogBackdrop />
        <DialogContent className="cmd-dialog-content">
          <DialogTitle className="sr-only">Search Exp Documentation</DialogTitle>
          <Command
            query={query}
            onQueryChange={(next) => setQuery(next)}
            filter={false}
            onAction={handleAction}
          >
            <div className="flex items-center gap-2.5 border-b border-[var(--border-hairline)] px-3.5 py-3">
              <Search className="h-4 w-4 shrink-0 text-[var(--ink-muted)]" aria-hidden="true" />
              <CommandInput
                aria-label="Search docs, concepts, diagnostics, and presets"
                placeholder="Search docs, concepts, E0001-W0010, or presets..."
                autoFocus
              />
              <kbd className="shrink-0 rounded border border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-1.5 py-0.5 font-mono text-[10.5px] text-[var(--ink-muted)]">
                ESC
              </kbd>
            </div>

            {filteredGroups.length === 0 && (
              <CommandEmpty>
                No matches for <span className="font-mono text-[var(--ink-primary)]">"{query}"</span>
              </CommandEmpty>
            )}

            <CommandList>
              {filteredGroups.map(({ group, items }, gIdx) => (
                <React.Fragment key={group}>
                  {gIdx > 0 && <CommandSeparator />}
                  <CommandGroup>
                    <CommandGroupLabel>{group}</CommandGroupLabel>
                    {items.map((item) => (
                      <CommandItem
                        key={item.id}
                        value={item.id}
                        keywords={item.keywords}
                      >
                        <div className="flex items-center gap-2.5 min-w-0">
                          <GroupIcon group={group} />
                          <div className="flex flex-col min-w-0">
                            <span className="truncate font-medium text-[var(--ink-primary)]">
                              {item.title}
                            </span>
                            <span className="truncate text-[11.5px] text-[var(--ink-muted)]">
                              {item.subtitle}
                            </span>
                          </div>
                        </div>
                        {item.badge && (
                          <span className="shrink-0 rounded border border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-1.5 py-0.5 font-mono text-[10.5px] text-[var(--ink-muted)]">
                            {item.badge}
                          </span>
                        )}
                      </CommandItem>
                    ))}
                  </CommandGroup>
                </React.Fragment>
              ))}
            </CommandList>

            <div className="flex items-center justify-between border-t border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-3.5 py-2 text-[11px] text-[var(--ink-muted)]">
              <div className="flex items-center gap-3">
                <span className="inline-flex items-center gap-1">
                  <ArrowUpDown className="h-3 w-3" aria-hidden="true" /> Navigate
                </span>
                <span className="inline-flex items-center gap-1">
                  <CornerDownLeft className="h-3 w-3" aria-hidden="true" /> Open
                </span>
              </div>
              <span className="font-mono tabular-nums">{SEARCH_INDEX.length} indexed entries</span>
            </div>
          </Command>
        </DialogContent>
      </Dialog>
    </>
  );
}
