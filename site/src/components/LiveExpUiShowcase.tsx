import * as React from "react";
import {
  CART_STORE_SOURCE,
  COUNTER_SOURCE,
  COUNTER_TARGET_OUTPUTS,
  SELECTOR_DEMO_SOURCE,
} from "../data/exp-ui-examples";
import {
  analyzeExpFallback,
  highlightJs,
  renderExpCodeHtml,
} from "../lib/highlight-targets";

type DemoTab = "counter" | "cart-ai" | "selector";
type CounterTargetTab = "source" | "web" | "ssr" | "aether" | "headless";
type AiViewTab = "tree" | "log" | "snapshot" | "source";

interface ExpUiDebugApi {
  tree: () => string;
  snapshot: () => string;
  log: () => string;
  since: (seq: bigint) => string;
  clear: () => void;
  clickPath: (p: string) => boolean;
  clickText: (t: string) => boolean;
  clickRole: (r: string) => boolean;
  clickTestId: (tid: string) => boolean;
  textOfPath: (p: string) => string;
  countRole: (r: string) => bigint;
  setSignal: (p: string, v: string) => boolean;
}

declare global {
  interface Window {
    __EXP_UI__?: ExpUiDebugApi;
  }
}

function renderExpHtml(code: string): string {
  const { tokens } = analyzeExpFallback(code);
  return renderExpCodeHtml(code, tokens, [], false);
}

export function LiveExpUiShowcase({
  initialTab = "counter",
}: {
  initialTab?: DemoTab;
}) {
  const [tab, setTab] = React.useState<DemoTab>(initialTab);
  const [counterView, setCounterView] = React.useState<CounterTargetTab>("web");
  const [aiView, setAiView] = React.useState<AiViewTab>("tree");
  const [aiState, setAiState] = React.useState<{
    tree: string;
    log: string;
    snapshot: string;
    buttonCount: number;
  }>({ tree: "", log: "", snapshot: "", buttonCount: 0 });
  const [selStats, setSelStats] = React.useState<{
    lastMutations: number;
    lastEvent: string;
    preservedIdentity: boolean | null;
  }>({ lastMutations: 0, lastEvent: "Click any row to measure O(1) DOM writes", preservedIdentity: null });
  const [mountErr, setMountErr] = React.useState<string | null>(null);

  const counterRef = React.useRef<HTMLDivElement | null>(null);
  const cartRef = React.useRef<HTMLDivElement | null>(null);
  const selectorRef = React.useRef<HTMLDivElement | null>(null);

  const refreshAiInspector = React.useCallback(() => {
    const api = window.__EXP_UI__;
    if (!api) return;
    let formattedSnap = "";
    try {
      formattedSnap = JSON.stringify(JSON.parse(api.snapshot()), null, 2);
    } catch {
      formattedSnap = api.snapshot();
    }
    setAiState({
      tree: api.tree(),
      log: api.log() || "(no events recorded yet — click a button or run an agent locator)",
      snapshot: formattedSnap,
      buttonCount: Number(api.countRole("button")),
    });
  }, []);

  // Mount Tab 1: Counter (production Web bundle, 1.0 KB gz, 0 B reactive runtime)
  React.useEffect(() => {
    if (tab !== "counter") return;
    const container = counterRef.current;
    if (!container) return;
    let cancelled = false;
    let dispose: (() => void) | null = null;
    setMountErr(null);

    const modUrl = "/demos/exp_ui_counter.min.mjs";
    import(/* @vite-ignore */ modUrl)
      .then((mod: { mountCounter?: (el: Element, init: bigint) => () => void }) => {
        if (cancelled || !mod.mountCounter) return;
        container.textContent = "";
        dispose = mod.mountCounter(container, 10n);
      })
      .catch((err: unknown) => {
        if (!cancelled) setMountErr(err instanceof Error ? err.message : String(err));
      });

    return () => {
      cancelled = true;
      if (dispose) dispose();
      container.textContent = "";
    };
  }, [tab]);

  // Mount Tab 2: Signals in Services + Live AI Debug Inspector (__EXP_UI__)
  React.useEffect(() => {
    if (tab !== "cart-ai") return;
    const container = cartRef.current;
    if (!container) return;
    let cancelled = false;
    let dispose: (() => void) | null = null;
    setMountErr(null);

    const onContainerClick = () => {
      queueMicrotask(refreshAiInspector);
    };
    container.addEventListener("click", onContainerClick);

    const modUrl = "/demos/exp_ui_cart.min.mjs";
    import(/* @vite-ignore */ modUrl)
      .then((mod: { mountCart?: (el: Element) => () => void }) => {
        if (cancelled || !mod.mountCart) return;
        container.textContent = "";
        dispose = mod.mountCart(container);
        refreshAiInspector();
      })
      .catch((err: unknown) => {
        if (!cancelled) setMountErr(err instanceof Error ? err.message : String(err));
      });

    return () => {
      cancelled = true;
      container.removeEventListener("click", onContainerClick);
      if (dispose) dispose();
      container.textContent = "";
    };
  }, [tab, refreshAiInspector]);

  // Mount Tab 3: O(1) Keyed Selector + Delegated Click + Live MutationObserver
  React.useEffect(() => {
    if (tab !== "selector") return;
    const container = selectorRef.current;
    if (!container) return;
    let cancelled = false;
    let dispose: (() => void) | null = null;
    let mo: MutationObserver | null = null;
    let clickCleanup: (() => void) | null = null;
    setMountErr(null);

    const modUrl = "/demos/exp_ui_selector.min.mjs";
    import(/* @vite-ignore */ modUrl)
      .then((mod: { mountSelectorDemo?: (el: Element) => () => void }) => {
        if (cancelled || !mod.mountSelectorDemo) return;
        container.textContent = "";
        dispose = mod.mountSelectorDemo(container);

        const listEl = container.querySelector("#eui-sel-list");
        if (!listEl) return;

        let batchCount = 0;
        let lastActionLabel = "DOM update";
        let firstBefore: Element | null = null;
        let lastBefore: Element | null = null;
        let checkingSwap = false;

        mo = new MutationObserver((records) => {
          batchCount += records.length;
          let preserved: boolean | null = null;
          if (checkingSwap && firstBefore && lastBefore && listEl.children.length >= 2) {
            preserved =
              listEl.children[0] === lastBefore &&
              listEl.children[listEl.children.length - 1] === firstBefore;
            checkingSwap = false;
          }
          setSelStats({
            lastMutations: batchCount,
            lastEvent: lastActionLabel,
            preservedIdentity: preserved,
          });
        });
        mo.observe(listEl, {
          attributes: true,
          attributeFilter: ["class"],
          childList: true,
          characterData: true,
          subtree: true,
        });

        const onCaptureClick = (ev: Event) => {
          batchCount = 0;
          checkingSwap = false;
          const t = ev.target as HTMLElement | null;
          if (!t) return;
          if (t.closest("#eui-sel-swap")) {
            lastActionLabel = "Swap 1st <-> Last (LIS move)";
            firstBefore = listEl.children[0] ?? null;
            lastBefore = listEl.children[listEl.children.length - 1] ?? null;
            checkingSwap = true;
          } else if (t.closest("#eui-sel-rev")) {
            lastActionLabel = "Reverse order (LIS move)";
          } else if (t.closest("#eui-sel-upd")) {
            lastActionLabel = "Patch every 3rd row text";
          } else if (t.closest("#eui-sel-add")) {
            lastActionLabel = "Append keyed row";
          } else if (t.closest(".eui-sel-lbl")) {
            lastActionLabel = "O(1) Selector row click";
          } else if (t.closest(".eui-sel-del")) {
            lastActionLabel = "Delegated row remove";
          }
        };
        container.addEventListener("click", onCaptureClick, true);
        clickCleanup = () => container.removeEventListener("click", onCaptureClick, true);
      })
      .catch((err: unknown) => {
        if (!cancelled) setMountErr(err instanceof Error ? err.message : String(err));
      });

    return () => {
      cancelled = true;
      if (mo) mo.disconnect();
      if (clickCleanup) clickCleanup();
      if (dispose) dispose();
      container.textContent = "";
    };
  }, [tab]);

  const counterHtml = React.useMemo(() => {
    if (counterView === "source") return renderExpHtml(COUNTER_SOURCE);
    const t = COUNTER_TARGET_OUTPUTS[counterView];
    return t.lang === "js" ? highlightJs(t.code) : renderExpHtml(t.code);
  }, [counterView]);

  const cartSourceHtml = React.useMemo(() => renderExpHtml(CART_STORE_SOURCE), []);
  const selectorSourceHtml = React.useMemo(() => renderExpHtml(SELECTOR_DEMO_SOURCE), []);

  const runAgentAction = (fn: (api: ExpUiDebugApi) => void) => {
    const api = window.__EXP_UI__;
    if (!api) return;
    fn(api);
    refreshAiInspector();
  };

  return (
    <div className="overflow-hidden rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)]">
      {/* Top Demo Selector Bar */}
      <div className="flex flex-wrap items-center justify-between gap-3 border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-4 py-2.5 sm:px-5">
        <div
          role="tablist"
          aria-label="Live EXP UI demos"
          className="inline-flex flex-wrap gap-1 rounded-lg border border-[var(--border-hairline)] bg-[var(--bg-canvas)] p-0.5"
        >
          {(
            [
              ["counter", "1. Counter · 1.0 KB gz"],
              ["cart-ai", "2. Services + AI Inspector"],
              ["selector", "3. O(1) Keyed Selector"],
            ] as const
          ).map(([id, label]) => (
            <button
              key={id}
              type="button"
              role="tab"
              aria-selected={tab === id}
              onClick={() => setTab(id)}
              className={`rounded-md px-2.5 py-1 text-[12px] font-medium transition-colors cursor-pointer ${
                tab === id
                  ? "bg-[var(--bg-active)] text-[var(--ink-primary)]"
                  : "text-[var(--ink-muted)] hover:text-[var(--ink-primary)]"
              }`}
            >
              {label}
            </button>
          ))}
        </div>

        <div className="font-mono text-[11px] text-[var(--ink-muted)]">
          Real compiled <code className="text-[var(--ink-secondary)]">exp build --cfg ui=web</code>{" "}
          ESM running live
        </div>
      </div>

      {mountErr && (
        <div className="border-b border-[var(--accent-danger-border)] bg-[var(--accent-danger-bg)] px-4 py-2 font-mono text-[12px] text-[var(--accent-danger)]">
          Failed to mount live EXP UI demo: {mountErr}
        </div>
      )}

      {/* TAB 1: COUNTER + 4-TARGET COMPILER OUTPUT */}
      {tab === "counter" && (
        <div className="grid grid-cols-1 lg:grid-cols-12">
          <div className="border-b border-[var(--border-hairline)] p-4 sm:p-5 lg:col-span-5 lg:border-r lg:border-b-0">
            <div className="mb-3 flex items-center justify-between gap-2">
              <span className="font-mono text-[11.5px] font-semibold text-[var(--ink-primary)]">
                Live Web DOM Mount
              </span>
              <span className="rounded border border-[var(--accent-pure-border)] bg-[var(--accent-pure-bg)] px-1.5 py-0.5 font-mono text-[10.5px] text-[var(--accent-pure)]">
                0 B reactive runtime
              </span>
            </div>

            <div ref={counterRef} className="min-h-[144px]" />

            <div className="mt-4 rounded-lg border border-[var(--border-hairline)] bg-[var(--bg-subtle)] p-3 font-mono text-[11px] leading-[1.55] text-[var(--ink-secondary)]">
              <div className="font-semibold text-[var(--ink-primary)]">
                Escape-proven signal erasure
              </div>
              <p className="mt-1 m-0">
                Because <code className="text-[var(--accent-pure)]">count</code> never escapes{" "}
                <code className="text-[var(--ink-primary)]">Counter</code>, the Odin macro erases
                the reactive graph entirely: clicks update{" "}
                <code className="text-[var(--ink-primary)]">m_n_4.data</code> directly (~35 ns/click).
                Switch target tabs on the right to inspect the exact output emitted from this same
                source for SSR, Native C99 Aether, and Headless AI.
              </p>
            </div>
          </div>

          <div className="flex flex-col bg-[var(--bg-code)] lg:col-span-7">
            <div className="flex flex-wrap items-center justify-between gap-2 border-b border-[var(--border-hairline)] px-4 py-2">
              <div className="flex flex-wrap items-center gap-1">
                {(
                  [
                    ["web", "Web JS"],
                    ["ssr", "SSR"],
                    ["aether", "C99"],
                    ["headless", "Headless"],
                    ["source", "Source"],
                  ] as const
                ).map(([id, label]) => (
                  <button
                    key={id}
                    type="button"
                    onClick={() => setCounterView(id)}
                    className={`rounded px-2 py-1 font-mono text-[11px] font-medium transition-colors cursor-pointer ${
                      counterView === id
                        ? "bg-[var(--bg-active)] text-[var(--ink-primary)]"
                        : "text-[var(--ink-muted)] hover:text-[var(--ink-primary)]"
                    }`}
                  >
                    {label}
                  </button>
                ))}
              </div>
              <span className="font-mono text-[10.5px] text-[var(--accent-pure)]">
                {counterView === "source"
                  ? "Single portable source"
                  : COUNTER_TARGET_OUTPUTS[counterView].badge}
              </span>
            </div>

            {counterView !== "source" && (
              <div className="border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-4 py-2 text-[11.5px] leading-[1.5] text-[var(--ink-secondary)]">
                <code className="mr-2 rounded bg-[var(--bg-surface)] px-1.5 py-0.5 font-mono text-[10.5px] text-[var(--accent-effect)]">
                  {COUNTER_TARGET_OUTPUTS[counterView].flag}
                </code>
                {COUNTER_TARGET_OUTPUTS[counterView].note}
              </div>
            )}

            <pre className="m-0 max-h-[340px] overflow-auto px-4 py-3.5 font-mono text-[12px] leading-[1.6]">
              <code dangerouslySetInnerHTML={{ __html: counterHtml }} />
            </pre>
          </div>
        </div>
      )}

      {/* TAB 2: SIGNALS IN SERVICES + LIVE AI DEBUG INSPECTOR */}
      {tab === "cart-ai" && (
        <div className="grid grid-cols-1 lg:grid-cols-12">
          <div className="border-b border-[var(--border-hairline)] p-4 sm:p-5 lg:col-span-5 lg:border-r lg:border-b-0">
            <div className="mb-3 flex items-center justify-between gap-2">
              <span className="font-mono text-[11.5px] font-semibold text-[var(--ink-primary)]">
                #ui.store + ThemeService
              </span>
              <span className="rounded border border-[var(--accent-effect-border)] bg-[var(--accent-effect-bg)] px-1.5 py-0.5 font-mono text-[10.5px] text-[var(--accent-effect)]">
                --cfg ui_debug=true
              </span>
            </div>

            <div ref={cartRef} className="min-h-[164px]" />

            <div className="mt-4 rounded-lg border border-[var(--border-hairline)] bg-[var(--bg-subtle)] p-3">
              <div className="flex items-center justify-between gap-2 font-mono text-[11px]">
                <span className="font-semibold text-[var(--ink-primary)]">
                  Drive via window.__EXP_UI__
                </span>
                <span className="text-[var(--ink-muted)]">
                  {aiState.buttonCount} role=button nodes
                </span>
              </div>
              <p className="mt-1 mb-2.5 text-[11.5px] leading-[1.45] text-[var(--ink-muted)]">
                Click any locator command below to drive the live DOM programmatically through the
                debug bridge and inspect the chronological event log:
              </p>
              <div className="flex flex-wrap gap-1.5">
                <button
                  type="button"
                  onClick={() => runAgentAction((a) => a.clickTestId("btn-add"))}
                  className="rounded border border-[var(--accent-pure-border)] bg-[var(--accent-pure-bg)] px-2 py-1 font-mono text-[11px] text-[var(--accent-pure)] transition-opacity hover:opacity-85 cursor-pointer"
                >
                  clickTestId("btn-add")
                </button>
                <button
                  type="button"
                  onClick={() => runAgentAction((a) => a.clickTestId("btn-theme"))}
                  className="rounded border border-[var(--accent-effect-border)] bg-[var(--accent-effect-bg)] px-2 py-1 font-mono text-[11px] text-[var(--accent-effect)] transition-opacity hover:opacity-85 cursor-pointer"
                >
                  clickTestId("btn-theme")
                </button>
                <button
                  type="button"
                  onClick={() => runAgentAction((a) => a.clickTestId("btn-clear"))}
                  className="rounded border border-[var(--accent-danger-border)] bg-[var(--accent-danger-bg)] px-2 py-1 font-mono text-[11px] text-[var(--accent-danger)] transition-opacity hover:opacity-85 cursor-pointer"
                >
                  clickTestId("btn-clear")
                </button>
                <button
                  type="button"
                  onClick={() => runAgentAction((a) => a.clear())}
                  className="rounded border border-[var(--border-hairline)] bg-[var(--bg-surface)] px-2 py-1 font-mono text-[11px] text-[var(--ink-muted)] hover:text-[var(--ink-primary)] cursor-pointer"
                >
                  clear()
                </button>
              </div>
            </div>
          </div>

          <div className="flex flex-col bg-[var(--bg-code)] lg:col-span-7">
            <div className="flex flex-wrap items-center justify-between gap-2 border-b border-[var(--border-hairline)] px-4 py-2">
              <div className="flex flex-wrap items-center gap-1">
                {(
                  [
                    ["tree", "tree()"],
                    ["log", "log()"],
                    ["snapshot", "snapshot()"],
                    ["source", "Source"],
                  ] as const
                ).map(([id, label]) => (
                  <button
                    key={id}
                    type="button"
                    onClick={() => setAiView(id)}
                    className={`rounded px-2 py-1 font-mono text-[11px] font-medium transition-colors cursor-pointer ${
                      aiView === id
                        ? "bg-[var(--bg-active)] text-[var(--ink-primary)]"
                        : "text-[var(--ink-muted)] hover:text-[var(--ink-primary)]"
                    }`}
                  >
                    {label}
                  </button>
                ))}
              </div>
              <span className="font-mono text-[10.5px] text-[var(--ink-muted)]">
                0 B when ui_debug=false
              </span>
            </div>

            {aiView === "source" ? (
              <pre className="m-0 max-h-[360px] overflow-auto px-4 py-3.5 font-mono text-[12px] leading-[1.6]">
                <code dangerouslySetInnerHTML={{ __html: cartSourceHtml }} />
              </pre>
            ) : (
              <pre className="m-0 max-h-[360px] overflow-auto whitespace-pre-wrap break-words px-4 py-3.5 font-mono text-[11.5px] leading-[1.58] text-[var(--ink-secondary)]">
                {aiView === "tree"
                  ? aiState.tree
                  : aiView === "log"
                    ? aiState.log
                    : aiState.snapshot}
              </pre>
            )}
          </div>
        </div>
      )}

      {/* TAB 3: O(1) KEYED SELECTOR + LIVE MUTATIONOBSERVER */}
      {tab === "selector" && (
        <div className="grid grid-cols-1 lg:grid-cols-12">
          <div className="border-b border-[var(--border-hairline)] p-4 sm:p-5 lg:col-span-6 lg:border-r lg:border-b-0">
            <div className="mb-3 flex flex-wrap items-center justify-between gap-2">
              <span className="font-mono text-[11.5px] font-semibold text-[var(--ink-primary)]">
                Live Keyed List · Click rows to select
              </span>
              <span className="rounded border border-[var(--accent-pure-border)] bg-[var(--accent-pure-bg)] px-2 py-0.5 font-mono text-[11px] font-semibold tabular-nums text-[var(--accent-pure)]">
                DOM mutations: {selStats.lastMutations}
              </span>
            </div>

            <div ref={selectorRef} className="min-h-[300px]" />

            <div className="mt-3 flex flex-wrap items-center justify-between gap-2 rounded-lg border border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-3 py-2 font-mono text-[11px] text-[var(--ink-secondary)]">
              <span>{selStats.lastEvent}</span>
              {selStats.preservedIdentity !== null && (
                <span className="text-[var(--accent-pure)]">
                  DOM node identity preserved: {selStats.preservedIdentity ? "true (0 clones)" : "false"}
                </span>
              )}
            </div>
          </div>

          <div className="flex flex-col bg-[var(--bg-code)] lg:col-span-6">
            <div className="flex items-center justify-between gap-2 border-b border-[var(--border-hairline)] px-4 py-2">
              <span className="font-mono text-[11.5px] font-medium text-[var(--ink-primary)]">
                exp_ui_selector.exp
              </span>
              <span className="font-mono text-[10.5px] text-[var(--accent-pure)]">
                5.9 KB gz · O(1) selector + LIS
              </span>
            </div>
            <pre className="m-0 max-h-[395px] overflow-auto px-4 py-3.5 font-mono text-[12px] leading-[1.6]">
              <code dangerouslySetInnerHTML={{ __html: selectorSourceHtml }} />
            </pre>
          </div>
        </div>
      )}
    </div>
  );
}
