import * as React from "react";
import {
  HoverCard,
  HoverCardArrow,
  HoverCardContent,
  createHoverCardController,
} from "@ui-sdk/react/hover-card";
import type { ExpHoverEntry } from "../lib/exp-types";
import { highlightSig } from "../lib/highlight-targets";

export interface ExpHoverControllerApi {
  controller: ReturnType<typeof createHoverCardController<ExpHoverEntry>>;
  bindTokenContainerProps: (hovers: ExpHoverEntry[]) => {
    onMouseOver: (e: React.MouseEvent<HTMLElement>) => void;
    onMouseOut: (e: React.MouseEvent<HTMLElement>) => void;
    onFocus: (e: React.FocusEvent<HTMLElement>) => void;
    onBlur: (e: React.FocusEvent<HTMLElement>) => void;
    onKeyDown: (e: React.KeyboardEvent<HTMLElement>) => void;
  };
  HoverCardPortal: React.FC;
}

function capabilityBadgeStyle(capability: string): string {
  const c = capability.toLowerCase();
  if (c.includes("pure")) {
    return "border-[var(--accent-pure-border)] bg-[var(--accent-pure-bg)] text-[var(--accent-pure)]";
  }
  if (c.includes("affine") || c.includes("scoped") || c.includes("error")) {
    return "border-[var(--accent-error-border)] bg-[var(--accent-error-bg)] text-[var(--accent-error)]";
  }
  return "border-[var(--accent-effect-border)] bg-[var(--accent-effect-bg)] text-[var(--accent-effect)]";
}

function renderDocWithCode(text: string): React.ReactNode {
  const parts = text.split(/(`[^`]+`)/g);
  return parts.map((part, idx) =>
    part.startsWith("`") && part.endsWith("`") && part.length > 2 ? (
      <code
        key={idx}
        className="rounded border border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-1 py-[0.5px] font-mono text-[11px] text-[var(--ink-primary)]"
      >
        {part.slice(1, -1)}
      </code>
    ) : (
      <React.Fragment key={idx}>{part}</React.Fragment>
    )
  );
}

function ExpHoverCardBody({ entry }: { entry: ExpHoverEntry }) {
  const sigHtml = React.useMemo(
    () => highlightSig(entry.signature || `${entry.name} : ${entry.type}`),
    [entry.signature, entry.name, entry.type]
  );

  return (
    <div className="min-w-[260px] max-w-[440px] text-[12.5px]">
      {/* Signature header */}
      <div className="border-b border-[var(--border-hairline)] bg-[var(--bg-code)] px-3 py-2 rounded-t-[9px]">
        <pre className="m-0 overflow-x-auto font-mono text-[12px] leading-[1.55] whitespace-pre-wrap break-words">
          <code dangerouslySetInnerHTML={{ __html: sigHtml }} />
        </pre>
      </div>

      {/* Metadata pills: capability, effects, errors */}
      <div className="px-3 py-2 space-y-2">
        <div className="flex flex-wrap items-center gap-1.5">
          {entry.capability && (
            <span
              className={`inline-flex items-center gap-1 rounded-md border px-1.5 py-0.5 font-mono text-[10.5px] font-medium ${capabilityBadgeStyle(entry.capability)}`}
            >
              {entry.capability}
            </span>
          )}
          {entry.kind && (
            <span className="inline-flex items-center rounded-md border border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-1.5 py-0.5 font-mono text-[10.5px] text-[var(--ink-muted)]">
              {entry.kind}
            </span>
          )}
          {entry.def_line > 0 && (
            <span className="ml-auto font-mono text-[10.5px] tabular-nums text-[var(--ink-muted)]">
              line {entry.def_line}
            </span>
          )}
        </div>

        {(entry.effects.length > 0 || entry.errors.length > 0) && (
          <div className="flex flex-wrap items-center gap-1.5">
            {entry.effects.map((eff) => (
              <span
                key={eff}
                className="inline-flex items-center rounded-md border border-[var(--accent-effect-border)] bg-[var(--accent-effect-bg)] px-1.5 py-0.5 font-mono text-[11px] text-[var(--accent-effect)]"
              >
                ! {eff}
              </span>
            ))}
            {entry.errors.map((err) => (
              <span
                key={err}
                className="inline-flex items-center rounded-md border border-[var(--accent-error-border)] bg-[var(--accent-error-bg)] px-1.5 py-0.5 font-mono text-[11px] text-[var(--accent-error)]"
              >
                {err}
              </span>
            ))}
          </div>
        )}

        {entry.doc && (
          <p className="m-0 text-[12px] leading-[1.55] text-[var(--ink-secondary)]">
            {renderDocWithCode(entry.doc)}
          </p>
        )}
      </div>
    </div>
  );
}

/**
 * Shared singleton HoverCard controller hook powered by Vercel UI SDK (`@ui-sdk/react/hover-card`).
 * Delegates hover/focus across hundreds of `<span data-h="...">` code tokens with a single popup node.
 */
export function useExpTokenHover(): ExpHoverControllerApi {
  const controller = React.useMemo(() => createHoverCardController<ExpHoverEntry>(), []);
  const openTimerRef = React.useRef<number | null>(null);
  const closeTimerRef = React.useRef<number | null>(null);
  const activeElRef = React.useRef<HTMLElement | null>(null);
  const pointerOnCardRef = React.useRef(false);

  const clearTimers = React.useCallback(() => {
    if (openTimerRef.current !== null) {
      window.clearTimeout(openTimerRef.current);
      openTimerRef.current = null;
    }
    if (closeTimerRef.current !== null) {
      window.clearTimeout(closeTimerRef.current);
      closeTimerRef.current = null;
    }
  }, []);

  React.useEffect(() => () => clearTimers(), [clearTimers]);

  const scheduleClose = React.useCallback(() => {
    if (openTimerRef.current !== null) {
      window.clearTimeout(openTimerRef.current);
      openTimerRef.current = null;
    }
    if (closeTimerRef.current !== null) {
      window.clearTimeout(closeTimerRef.current);
    }
    closeTimerRef.current = window.setTimeout(() => {
      if (!pointerOnCardRef.current) {
        if (activeElRef.current) {
          activeElRef.current.removeAttribute("data-active-hover");
          activeElRef.current = null;
        }
        controller.close();
      }
    }, 130);
  }, [controller]);

  const showForToken = React.useCallback(
    (tokenEl: HTMLElement, hovers: ExpHoverEntry[], immediate: boolean) => {
      const idStr = tokenEl.dataset.h;
      if (idStr === undefined) return;
      const entry = hovers[Number(idStr)];
      if (!entry) return;

      clearTimers();

      const openNow = () => {
        if (activeElRef.current && activeElRef.current !== tokenEl) {
          activeElRef.current.removeAttribute("data-active-hover");
        }
        activeElRef.current = tokenEl;
        tokenEl.setAttribute("data-active-hover", "true");
        void controller.open({ payload: entry, anchor: tokenEl });
      };

      if (immediate || controller.isOpen()) {
        openNow();
      } else {
        openTimerRef.current = window.setTimeout(openNow, 65);
      }
    },
    [clearTimers, controller]
  );

  const bindTokenContainerProps = React.useCallback(
    (hovers: ExpHoverEntry[]) => ({
      onMouseOver: (e: React.MouseEvent<HTMLElement>) => {
        const target = (e.target as HTMLElement | null)?.closest<HTMLElement>("[data-h]");
        if (target) {
          showForToken(target, hovers, false);
        }
      },
      onMouseOut: (e: React.MouseEvent<HTMLElement>) => {
        const target = (e.target as HTMLElement | null)?.closest<HTMLElement>("[data-h]");
        if (!target) return;
        const related = e.relatedTarget as HTMLElement | null;
        if (related?.closest?.("[data-h]") === target) return;
        if (related?.closest?.('[data-slot="hover-card-content"]')) return;
        scheduleClose();
      },
      onFocus: (e: React.FocusEvent<HTMLElement>) => {
        const target = (e.target as HTMLElement | null)?.closest<HTMLElement>("[data-h]");
        if (target) {
          showForToken(target, hovers, true);
        }
      },
      onBlur: (e: React.FocusEvent<HTMLElement>) => {
        const related = e.relatedTarget as HTMLElement | null;
        if (related?.closest?.('[data-slot="hover-card-content"]')) return;
        scheduleClose();
      },
      onKeyDown: (e: React.KeyboardEvent<HTMLElement>) => {
        if (e.key === "Escape" && controller.isOpen()) {
          clearTimers();
          if (activeElRef.current) {
            activeElRef.current.removeAttribute("data-active-hover");
            activeElRef.current = null;
          }
          controller.close();
        }
      },
    }),
    [showForToken, scheduleClose, clearTimers, controller]
  );

  const HoverCardPortal: React.FC = React.useMemo(
    () =>
      function ExpHoverPortal() {
        return (
          <HoverCard
            controller={controller}
            delay={60}
            closeDelay={120}
            onOpenChange={(open) => {
              if (!open && activeElRef.current) {
                activeElRef.current.removeAttribute("data-active-hover");
                activeElRef.current = null;
              }
            }}
          >
            <HoverCardContent<ExpHoverEntry>
              side="top"
              align="start"
              sideOffset={8}
              collisionPadding={12}
              arrowPadding={10}
              onMouseEnter={() => {
                pointerOnCardRef.current = true;
                clearTimers();
              }}
              onMouseLeave={() => {
                pointerOnCardRef.current = false;
                scheduleClose();
              }}
            >
              {(state) => (
                <>
                  {state.payload && <ExpHoverCardBody entry={state.payload} />}
                  <HoverCardArrow />
                </>
              )}
            </HoverCardContent>
          </HoverCard>
        );
      },
    [controller, clearTimers, scheduleClose]
  );

  return { controller, bindTokenContainerProps, HoverCardPortal };
}
