import * as React from "react";
import {
  SegmentedControl,
  SegmentedControlIndicator,
  SegmentedControlItem,
} from "@ui-sdk/react/segmented-control";
import {
  Tabs,
  TabsIndicator,
  TabsList,
  TabsPanel,
  TabsTab,
} from "@ui-sdk/react/tabs";
import {
  Tooltip,
  TooltipContent,
  TooltipTrigger,
} from "@ui-sdk/react/tooltip";
import { toast } from "@ui-sdk/react/toast";
import {
  Play,
  Copy,
  Check,
  ExternalLink,
  Terminal,
  CheckCircle2,
  XCircle,
  Loader2,
  X,
  ChevronRight,
  ChevronDown,
} from "lucide-react";
import type { PrecompiledCodeBundle } from "./ExpPlaygroundCard";
import { splitJsRuntimePrelude } from "../lib/exp-normalize";
import {
  highlightC,
  highlightCoreIr,
  highlightDts,
  highlightJs,
  highlightSig,
} from "../lib/highlight-targets";
import { runCompiledJsInSandbox, type SandboxRunResult } from "../lib/js-sandbox";
import { buildPlaygroundHref } from "../lib/share-url";
import { useExpTokenHover } from "./ExpHoverCard";

export interface HeroShowcaseItem {
  id: string;
  label: string;
  category: string;
  tagline: string;
  bundle: PrecompiledCodeBundle;
}

interface HeroShowcaseProps {
  items: HeroShowcaseItem[];
}

function formatBytes(bytes: number): string {
  if (bytes === 0) return "0 B";
  if (bytes < 1024) return `${bytes} B`;
  return `${(bytes / 1024).toFixed(1)} KB`;
}

export function HeroShowcase({ items }: HeroShowcaseProps) {
  const [selectedId, setSelectedId] = React.useState(items[0]?.id ?? "");
  const [outputTab, setOutputTab] = React.useState<string>("js");
  const [showPrelude, setShowPrelude] = React.useState(false);
  const [copied, setCopied] = React.useState(false);
  const [running, setRunning] = React.useState(false);
  const [runResult, setRunResult] = React.useState<SandboxRunResult | null>(null);

  const active = items.find((i) => i.id === selectedId) ?? items[0];
  const { bindTokenContainerProps, HoverCardPortal } = useExpTokenHover();

  React.useEffect(() => {
    setRunResult(null);
    setShowPrelude(false);
  }, [selectedId]);

  const bundle = active?.bundle;

  const jsSplit = React.useMemo(
    () => splitJsRuntimePrelude(bundle?.js ?? ""),
    [bundle?.js]
  );

  const visibleJs = showPrelude || !jsSplit.prelude ? (bundle?.js ?? "") : jsSplit.body;

  const jsHtml = React.useMemo(
    () => (outputTab === "js" && visibleJs ? highlightJs(visibleJs) : ""),
    [outputTab, visibleJs]
  );
  const dtsHtml = React.useMemo(
    () => (outputTab === "dts" && bundle?.dts ? highlightDts(bundle.dts) : ""),
    [outputTab, bundle?.dts]
  );
  const cHtml = React.useMemo(
    () => (outputTab === "c" && bundle?.c ? highlightC(bundle.c) : ""),
    [outputTab, bundle?.c]
  );
  const sigHtml = React.useMemo(
    () => (outputTab === "sig" && bundle?.sig ? highlightSig(bundle.sig) : ""),
    [outputTab, bundle?.sig]
  );
  const irHtml = React.useMemo(
    () => (outputTab === "ir" && bundle?.coreIr ? highlightCoreIr(bundle.coreIr) : ""),
    [outputTab, bundle?.coreIr]
  );

  if (!active || !bundle) return null;

  const isPure = bundle.stats.runtime_bytes === 0;
  const lineCount = bundle.source.split("\n").length;

  const handleRun = async () => {
    if (!bundle.js) return;
    setRunning(true);
    try {
      const result = await runCompiledJsInSandbox(bundle.js);
      setRunResult(result);
    } finally {
      setRunning(false);
    }
  };

  const handleCopySource = async () => {
    try {
      await navigator.clipboard.writeText(bundle.source);
      setCopied(true);
      toast.success("Copied Exp source", {
        description: `${active.id}.exp (${lineCount} lines)`,
      });
      window.setTimeout(() => setCopied(false), 1600);
    } catch {
      toast.error("Copy failed");
    }
  };

  const t0Verified =
    runResult?.ok &&
    bundle.t0?.ok &&
    runResult.stdout.trim() === bundle.t0.stdout.trim();

  return (
    <div className="space-y-3">
      <HoverCardPortal />

      {/* Top preset selector bar */}
      <div className="flex flex-wrap items-center justify-between gap-3">
        <SegmentedControl
          aria-label="Language examples"
          value={selectedId}
          onValueChange={(next) => {
            if (next) setSelectedId(next);
          }}
          className="flex-wrap"
        >
          <SegmentedControlIndicator />
          {items.map((item) => (
            <SegmentedControlItem
              key={item.id}
              value={item.id}
              className="px-3 py-1.5 text-[12.5px]"
            >
              {item.label}
            </SegmentedControlItem>
          ))}
        </SegmentedControl>

        <span className="font-mono text-[11.5px] text-[var(--ink-muted)]">
          {active.category}
        </span>
      </div>

      {/* Side-by-side Workbench Card */}
      <div className="overflow-hidden rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)]">
        {/* Card header */}
        <div className="flex flex-wrap items-center justify-between gap-2 border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-3.5 py-2">
          <div className="flex items-center gap-2.5 min-w-0">
            <span className="font-mono text-[12px] font-medium text-[var(--ink-primary)]">
              {active.id}.exp
            </span>
            <span
              className={`inline-flex items-center rounded border px-1.5 py-0.5 font-mono text-[11px] font-medium tabular-nums ${
                isPure
                  ? "border-[var(--accent-pure-border)] bg-[var(--accent-pure-bg)] text-[var(--accent-pure)]"
                  : "border-[var(--accent-effect-border)] bg-[var(--accent-effect-bg)] text-[var(--accent-effect)]"
              }`}
            >
              {isPure ? "0 B runtime" : `${formatBytes(bundle.stats.runtime_bytes)} runtime`}
            </span>
          </div>

          <div className="flex items-center gap-1.5">
            {bundle.hasMain && (
              <button
                type="button"
                onClick={handleRun}
                disabled={running}
                className="inline-flex h-7 items-center gap-1.5 rounded-md border border-[var(--accent-pure-border)] bg-[var(--accent-pure-solid)] px-2.5 text-[12px] font-semibold text-[var(--accent-pure-on-solid)] transition-opacity hover:opacity-90 cursor-pointer disabled:opacity-60"
              >
                {running ? (
                  <Loader2 className="h-3 w-3 animate-spin" aria-hidden="true" />
                ) : (
                  <Play className="h-3 w-3 fill-current" aria-hidden="true" />
                )}
                <span>Run</span>
              </button>
            )}

            <Tooltip delay={350}>
              <TooltipTrigger
                type="button"
                onClick={handleCopySource}
                aria-label="Copy Exp source"
                className="inline-flex h-7 w-7 items-center justify-center rounded-md border border-[var(--border-hairline)] bg-[var(--bg-surface)] text-[var(--ink-muted)] transition-colors hover:border-[var(--border-strong)] hover:text-[var(--ink-primary)] cursor-pointer"
              >
                {copied ? (
                  <Check className="h-3.5 w-3.5 text-[var(--accent-pure)]" aria-hidden="true" />
                ) : (
                  <Copy className="h-3.5 w-3.5" aria-hidden="true" />
                )}
              </TooltipTrigger>
              <TooltipContent side="top" sideOffset={6}>
                Copy Exp source
              </TooltipContent>
            </Tooltip>

            <Tooltip delay={350}>
              <TooltipTrigger
                render={(props) => (
                  <a
                    {...props}
                    href={buildPlaygroundHref(bundle.source)}
                    aria-label="Open in Playground"
                    className="inline-flex h-7 w-7 items-center justify-center rounded-md border border-[var(--border-hairline)] bg-[var(--bg-surface)] text-[var(--ink-muted)] transition-colors hover:border-[var(--border-strong)] hover:text-[var(--ink-primary)]"
                  >
                    <ExternalLink className="h-3.5 w-3.5" aria-hidden="true" />
                  </a>
                )}
              />
              <TooltipContent side="top" sideOffset={6}>
                Open in Playground
              </TooltipContent>
            </Tooltip>
          </div>
        </div>

        {/* Split grid: Exp Source (left) | Compiled Output (right) */}
        <div className="grid grid-cols-1 lg:grid-cols-2 bg-[var(--bg-code)]">
          {/* Left: Exp Source */}
          <div className="flex flex-col border-b lg:border-b-0 lg:border-r border-[var(--border-hairline)] min-w-0">
            <div className="flex items-center justify-between border-b border-[var(--border-hairline)]/80 bg-[var(--bg-subtle)] px-3.5 py-1.5 font-mono text-[11px] text-[var(--ink-muted)]">
              <span>Exp Source</span>
              <span>Hover any symbol for inferred type &amp; row</span>
            </div>
            <div className="relative overflow-auto max-h-[390px]">
              <div className="flex min-w-max py-3.5 text-[12.5px] font-mono leading-[1.65]">
                <div
                  aria-hidden="true"
                  className="select-none pr-3 pl-3.5 text-right text-[var(--ink-faint)] tabular-nums border-r border-[var(--border-hairline)]/60"
                >
                  {Array.from({ length: lineCount }, (_, idx) => (
                    <div key={idx}>{idx + 1}</div>
                  ))}
                </div>
                <pre className="m-0 px-3.5 flex-1 exp-code">
                  <code
                    {...bindTokenContainerProps(bundle.hovers)}
                    dangerouslySetInnerHTML={{ __html: bundle.expHtml }}
                  />
                </pre>
              </div>
            </div>
          </div>

          {/* Right: Live Compiled Target Output */}
          <div className="flex flex-col min-w-0">
            <Tabs
              value={outputTab}
              onValueChange={(next) => {
                if (next) setOutputTab(next);
              }}
              className="flex flex-1 flex-col min-h-0"
            >
              <div className="flex items-center justify-between border-b border-[var(--border-hairline)]/80 bg-[var(--bg-subtle)] px-2.5 py-1 overflow-x-auto">
                <TabsList aria-label="Compiled output target">
                  <TabsIndicator />
                  <TabsTab value="js">JavaScript</TabsTab>
                  {bundle.dts && <TabsTab value="dts">.d.ts</TabsTab>}
                  {bundle.sig && <TabsTab value="sig">exp sig</TabsTab>}
                  {bundle.c && <TabsTab value="c">C99</TabsTab>}
                  {bundle.coreIr && <TabsTab value="ir">Core IR</TabsTab>}
                </TabsList>
                <span className="hidden sm:inline font-mono text-[11px] tabular-nums text-[var(--ink-muted)] pr-1">
                  JS {formatBytes(bundle.stats.js_bytes)}
                </span>
              </div>

              <div className="overflow-auto max-h-[390px] flex-1">
                <TabsPanel value="js">
                  {jsSplit.prelude && (
                    <button
                      type="button"
                      onClick={() => setShowPrelude((prev) => !prev)}
                      className="flex w-full items-center justify-between border-b border-[var(--border-hairline)]/70 bg-[var(--bg-subtle)] px-3.5 py-1.5 font-mono text-[11px] text-[var(--ink-muted)] hover:text-[var(--ink-primary)] transition-colors cursor-pointer"
                    >
                      <span className="inline-flex items-center gap-1.5">
                        {showPrelude ? (
                          <ChevronDown className="h-3 w-3" aria-hidden="true" />
                        ) : (
                          <ChevronRight className="h-3 w-3" aria-hidden="true" />
                        )}
                        {showPrelude ? "Hide" : "Show"} compiler runtime prelude ({formatBytes(jsSplit.preludeBytes)})
                      </span>
                      <span className="text-[10.5px]">64-bit Int / effect helpers</span>
                    </button>
                  )}
                  <pre className="m-0 p-3.5 font-mono text-[12.5px] leading-[1.65]">
                    <code dangerouslySetInnerHTML={{ __html: jsHtml }} />
                  </pre>
                </TabsPanel>

                {bundle.dts && (
                  <TabsPanel value="dts">
                    <pre className="m-0 p-3.5 font-mono text-[12.5px] leading-[1.65]">
                      <code dangerouslySetInnerHTML={{ __html: dtsHtml }} />
                    </pre>
                  </TabsPanel>
                )}

                {bundle.sig && (
                  <TabsPanel value="sig">
                    <pre className="m-0 p-3.5 font-mono text-[12.5px] leading-[1.65]">
                      <code dangerouslySetInnerHTML={{ __html: sigHtml }} />
                    </pre>
                  </TabsPanel>
                )}

                {bundle.c && (
                  <TabsPanel value="c">
                    <pre className="m-0 p-3.5 font-mono text-[12.5px] leading-[1.65]">
                      <code dangerouslySetInnerHTML={{ __html: cHtml }} />
                    </pre>
                  </TabsPanel>
                )}

                {bundle.coreIr && (
                  <TabsPanel value="ir">
                    <pre className="m-0 p-3.5 font-mono text-[12.5px] leading-[1.65]">
                      <code dangerouslySetInnerHTML={{ __html: irHtml }} />
                    </pre>
                  </TabsPanel>
                )}
              </div>
            </Tabs>
          </div>
        </div>

        {/* Quiet caption footer */}
        <div className="flex flex-wrap items-center justify-between gap-2 border-t border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-3.5 py-1.5 font-mono text-[11px] text-[var(--ink-muted)]">
          <span>{active.tagline}</span>
          <span>ES2022+ ESM · tsc --strict .d.mts</span>
        </div>

        {/* Execution Output Drawer */}
        {runResult && (
          <div className="border-t border-[var(--border-hairline)] bg-[var(--bg-surface)]">
            <div className="flex items-center justify-between border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-3.5 py-1.5 text-[11.5px]">
              <div className="flex items-center gap-2">
                <Terminal className="h-3.5 w-3.5 text-[var(--ink-muted)]" aria-hidden="true" />
                <span className="font-medium text-[var(--ink-primary)]">Worker stdout</span>
                {runResult.ok ? (
                  <span className="inline-flex items-center gap-1 font-mono text-[11px] tabular-nums text-[var(--accent-pure)]">
                    <CheckCircle2 className="h-3 w-3" aria-hidden="true" />
                    {runResult.durationMs.toFixed(2)} ms
                  </span>
                ) : (
                  <span className="inline-flex items-center gap-1 font-mono text-[11px] text-[var(--accent-danger)]">
                    <XCircle className="h-3 w-3" aria-hidden="true" />
                    Runtime error
                  </span>
                )}
                {t0Verified && (
                  <span className="inline-flex items-center rounded border border-[var(--accent-pure-border)] bg-[var(--accent-pure-bg)] px-1.5 py-0.5 font-mono text-[10.5px] font-medium text-[var(--accent-pure)]">
                    T0 oracle match
                  </span>
                )}
              </div>
              <button
                type="button"
                onClick={() => setRunResult(null)}
                aria-label="Close output drawer"
                className="inline-flex h-5 w-5 items-center justify-center rounded text-[var(--ink-muted)] hover:bg-[var(--bg-hover)] hover:text-[var(--ink-primary)] cursor-pointer"
              >
                <X className="h-3.5 w-3.5" aria-hidden="true" />
              </button>
            </div>
            <pre className="m-0 max-h-44 overflow-auto p-3.5 font-mono text-[12.5px] leading-[1.6] text-[var(--ink-primary)]">
              {runResult.stdout ||
                (runResult.returnValue !== null
                  ? `=> ${runResult.returnValue}`
                  : runResult.error
                    ? null
                    : "(exited with 0 stdout)")}
              {runResult.error && (
                <span className="text-[var(--accent-danger)]">
                  {runResult.stdout ? `\n[error] ${runResult.error}` : runResult.error}
                </span>
              )}
            </pre>
          </div>
        )}
      </div>
    </div>
  );
}
