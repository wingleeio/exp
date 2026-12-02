import * as React from "react";
import { highlightJs, analyzeExpFallback, renderExpCodeHtml } from "../lib/highlight-targets";

const EXP_EXCERPT = `import col = "web/collections"
import dom = "web/dom"
import html = "web/html"
import rx = "../../../web/framework/reactive"
import fdom = "../../../web/framework/dom"

export struct TaskRow
    id: Int
    title: rx.Signal<String>
    done: rx.Signal<Bool>
    rev: rx.Signal<Int>
end

rowTpl = fdom.createTemplate(
    "<div class=\\"exp-demo-row\\">...</div>",
)

-- Keyed O(N log N) LIS reconciliation: swaps & reversals
-- move existing DOM nodes in place with 0 clones.
fdom.reconcileKeyed(
    listEl,
    visibleRows,
    do |r: TaskRow| r.id end,
    do |r: TaskRow|
        node = rowTpl.clone()
        el = asEl(node)
        fdom.bindTextContent(titleSpan, do r.title.get() end)
        fdom.bindTextContent(revSpan, do "r{r.rev.get()}" end)
        fdom.bindClass(el, "is-done", do r.done.get() end)
        node
    end,
)`;

const JS_EXCERPT = `// Excerpt emitted directly by \`exp build reactive_queue.exp\`
export function mountReactiveQueue(root) {
  let doc = document;
  let nextId = { v: 6 };
  let rowsSig = $f18_createSignal($f52_makeInitialRows());
  let filterSig = $f18_createSignal(0);
  let nodesCreatedSig = $f18_createSignal(0);
  let signalWritesSig = $f18_createSignal(0);
  ...
  const totalMemo = $f23_createMemo(() => $f19_get(rowsSig).length);
  const doneMemo = $f23_createMemo(() => {
    let cur = $f19_get(rowsSig), count = 0;
    const $t0 = cur.length;           // range: "u32" elides $add64
    for (let i = 0; i < $t0; i++) {
      if ($f20_peek(cur[i].done)) count = $add64(count, 1);
    }
    return count;
  });
  return $f39_mount(root, ...);       // 0 VDOM, 0 wrapper objects
}`;

export function LiveWebDemo() {
  const mountRef = React.useRef<HTMLDivElement | null>(null);
  const [codeTab, setCodeTab] = React.useState<"exp" | "js">("exp");
  const [status, setStatus] = React.useState<"loading" | "mounted" | "error">("loading");
  const [errorMsg, setErrorMsg] = React.useState<string | null>(null);

  React.useEffect(() => {
    const container = mountRef.current;
    if (!container) return;
    let dispose: (() => void) | null = null;
    let cancelled = false;

    const modulePath = "/demos/reactive_queue.min.mjs";
    import(/* @vite-ignore */ modulePath)
      .then((mod: { mountReactiveQueue?: (el: Element) => () => void }) => {
        if (cancelled) return;
        if (typeof mod.mountReactiveQueue !== "function") {
          setStatus("error");
          setErrorMsg("Compiled Exp module did not export mountReactiveQueue.");
          return;
        }
        container.textContent = "";
        dispose = mod.mountReactiveQueue(container);
        setStatus("mounted");
      })
      .catch((err: unknown) => {
        if (cancelled) return;
        setStatus("error");
        setErrorMsg(err instanceof Error ? err.message : String(err));
      });

    return () => {
      cancelled = true;
      if (dispose) dispose();
    };
  }, []);

  const expHtml = React.useMemo(() => {
    const { tokens } = analyzeExpFallback(EXP_EXCERPT);
    return renderExpCodeHtml(EXP_EXCERPT, tokens, [], false);
  }, []);

  const jsHtml = React.useMemo(() => highlightJs(JS_EXCERPT), []);

  return (
    <div className="overflow-hidden rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)]">
      {/* Header bar */}
      <div className="flex flex-wrap items-center justify-between gap-2 border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-4 py-2.5">
        <div className="flex items-center gap-2.5">
          <span className="font-mono text-[12px] font-semibold text-[var(--ink-primary)]">
            reactive_queue.exp
          </span>
          <span className="rounded border border-[var(--accent-pure-border)] bg-[var(--accent-pure-bg)] px-1.5 py-0.5 font-mono text-[10.5px] font-medium text-[var(--accent-pure)]">
            Live compiled ESM · 6.5 KB gz
          </span>
        </div>
        <div className="font-mono text-[11px] text-[var(--ink-muted)]">
          Compiled by <code className="text-[var(--ink-secondary)]">exp build</code> · 0 VDOM · LIS keyed DOM
        </div>
      </div>

      {/* Side-by-side live DOM app + source/emitted JS */}
      <div className="grid grid-cols-1 lg:grid-cols-12">
        {/* Live Exp DOM Mount */}
        <div className="p-4 sm:p-5 lg:col-span-7 border-b lg:border-b-0 lg:border-r border-[var(--border-hairline)]">
          <div className="mb-3 flex items-center justify-between text-[12px] text-[var(--ink-muted)]">
            <span>
              Click <strong className="text-[var(--ink-primary)]">Swap 1st &amp; last</strong> or{" "}
              <strong className="text-[var(--ink-primary)]">Reverse list</strong> and watch{" "}
              <code className="font-mono text-[var(--accent-pure)]">DOM Nodes Cloned</code> stay flat.
            </span>
          </div>

          <div
            data-exp-live-demo="true"
            data-demo-status={status}
            className="min-h-[340px]"
          >
            {status === "loading" && (
              <div className="flex h-[320px] items-center justify-center rounded-lg border border-[var(--border-hairline)] bg-[var(--bg-code)] font-mono text-[12px] text-[var(--ink-muted)]">
                Mounting Exp compiled DOM module...
              </div>
            )}
            {status === "error" && (
              <div className="rounded-lg border border-[var(--accent-danger-border)] bg-[var(--accent-danger-bg)] p-4 font-mono text-[12px] text-[var(--accent-danger)]">
                Failed to mount live demo: {errorMsg}
              </div>
            )}
            <div ref={mountRef} className={status === "mounted" ? "" : "hidden"} />
          </div>
        </div>

        {/* Source / Emitted JS inspector */}
        <div className="flex flex-col bg-[var(--bg-code)] lg:col-span-5">
          <div className="flex items-center justify-between border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-3 py-2">
            <div className="inline-flex rounded-md border border-[var(--border-hairline)] bg-[var(--bg-canvas)] p-0.5">
              <button
                type="button"
                onClick={() => setCodeTab("exp")}
                className={`rounded px-2.5 py-1 font-mono text-[11.5px] font-medium transition-colors cursor-pointer ${
                  codeTab === "exp"
                    ? "bg-[var(--bg-active)] text-[var(--ink-primary)]"
                    : "text-[var(--ink-muted)] hover:text-[var(--ink-primary)]"
                }`}
              >
                Exp Source
              </button>
              <button
                type="button"
                onClick={() => setCodeTab("js")}
                className={`rounded px-2.5 py-1 font-mono text-[11.5px] font-medium transition-colors cursor-pointer ${
                  codeTab === "js"
                    ? "bg-[var(--bg-active)] text-[var(--ink-primary)]"
                    : "text-[var(--ink-muted)] hover:text-[var(--ink-primary)]"
                }`}
              >
                Emitted JS
              </button>
            </div>
            <span className="font-mono text-[10.5px] text-[var(--ink-muted)]">
              {codeTab === "exp" ? "web/dom + web/html" : "1:1 native DOM ops"}
            </span>
          </div>

          <pre className="m-0 flex-1 overflow-auto p-4 font-mono text-[12px] leading-[1.62] max-h-[388px]">
            <code
              dangerouslySetInnerHTML={{
                __html: codeTab === "exp" ? expHtml : jsHtml,
              }}
            />
          </pre>
        </div>
      </div>
    </div>
  );
}
