import {
  Dialog,
  DialogBackdrop,
  DialogClose,
  DialogContent,
  DialogTitle,
  DialogTrigger,
} from "@ui-sdk/react/dialog";
import { Menu, X } from "lucide-react";
import { DOCS_SIDEBAR, TOP_NAV } from "../data/navigation";

interface MobileNavProps {
  currentPath: string;
}

export function MobileNav({ currentPath }: MobileNavProps) {
  const normalized = currentPath.replace(/\/$/, "") || "/";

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
            Exp Navigation
          </DialogTitle>
          <DialogClose
            aria-label="Close navigation menu"
            className="inline-flex h-7 w-7 items-center justify-center rounded-md text-[var(--ink-muted)] hover:bg-[var(--bg-hover)] hover:text-[var(--ink-primary)] cursor-pointer"
          >
            <X className="h-4 w-4" aria-hidden="true" />
          </DialogClose>
        </div>

        <nav className="flex-1 overflow-y-auto px-3 py-4 space-y-5">
          <div className="space-y-1">
            {TOP_NAV.map((item) => (
              <a
                key={item.href}
                href={item.href}
                className={`block rounded-md px-2.5 py-1.5 text-[13.5px] font-medium transition-colors ${
                  normalized === item.href
                    ? "bg-[var(--bg-active)] text-[var(--ink-primary)]"
                    : "text-[var(--ink-secondary)] hover:bg-[var(--bg-hover)] hover:text-[var(--ink-primary)]"
                }`}
              >
                {item.label}
              </a>
            ))}
          </div>

          {DOCS_SIDEBAR.map((group) => (
            <div key={group.label}>
              <div className="px-2.5 pb-1.5 text-[11px] font-semibold uppercase tracking-[0.06em] text-[var(--ink-muted)]">
                {group.label}
              </div>
              <div className="space-y-0.5">
                {group.items.map((item) => {
                  const active = normalized === item.href;
                  return (
                    <a
                      key={item.href}
                      href={item.href}
                      className={`flex items-center justify-between rounded-md px-2.5 py-1.5 text-[13.5px] transition-colors ${
                        active
                          ? "bg-[var(--bg-active)] font-medium text-[var(--ink-primary)]"
                          : "text-[var(--ink-secondary)] hover:bg-[var(--bg-hover)] hover:text-[var(--ink-primary)]"
                      }`}
                    >
                      <span>{item.title}</span>
                      {item.badge && (
                        <span className="rounded border border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-1.5 py-0.5 font-mono text-[10px] text-[var(--ink-muted)]">
                          {item.badge}
                        </span>
                      )}
                    </a>
                  );
                })}
              </div>
            </div>
          ))}
        </nav>
      </DialogContent>
    </Dialog>
  );
}
