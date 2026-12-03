import * as React from "react";
import { ArrowUpRight, Check, Code2, Copy, Eye, ShieldCheck, Terminal } from "lucide-react";
import { toast } from "@ui-sdk/react/toast";
import type { ExpHoverEntry } from "../lib/exp-types";
import { useExpTokenHover } from "./ExpHoverCard";
import { UiKitLiveDemo, type AgentSnapshotNode } from "./UiKitLiveDemos";

export interface UiKitExampleStageProps {
  slug: string;
  name: string;
  caption: string;
  sensitive?: boolean;
  codeHtml: string;
  codeHovers: ExpHoverEntry[];
  rawCode: string;
  detailHref?: string;
}

type StageTab = "preview" | "code" | "snapshot";

function renderSnapshotJson(nodes: AgentSnapshotNode[]): React.ReactNode {
  const json = JSON.stringify(nodes, null, 2);
  const lines = json.split("\n");
  return lines.map((line, i) => {
    const parts = line.split(/("\[REDACTED\]")/g);
    return (
      <div key={i} className="leading-[1.62]">
        {parts.map((part, j) => {
          if (part === '"[REDACTED]"') {
            return (
              <span
                key={j}
                className="rounded border border-[var(--accent-error-border)] bg-[var(--accent-error-bg)] px-1 py-[0.5px] font-semibold text-[var(--accent-error)]"
              >
                "[REDACTED]"
              </span>
            );
          }
          // Light JSON key/string/boolean tinting
          const keyMatch = /^(\s*)("[^"]+")(:)(.*)$/.exec(part);
          if (keyMatch) {
            const [, indent, key, colon, rest] = keyMatch;
            const trimmed = rest.trim();
            let valCls = "text-[var(--tok-ident)]";
            if (trimmed.startsWith('"')) valCls = "text-[var(--tok-str)]";
            else if (trimmed.startsWith("true") || trimmed.startsWith("false")) valCls = "text-[var(--tok-num)]";
            return (
              <React.Fragment key={j}>
                {indent}
                <span className="text-[var(--tok-kw)]">{key}</span>
                <span className="text-[var(--tok-punct)]">{colon}</span>
                <span className={valCls}>{rest}</span>
              </React.Fragment>
            );
          }
          return (
            <span key={j} className="text-[var(--tok-str)]">
              {part}
            </span>
          );
        })}
      </div>
    );
  });
}

export function UiKitExampleStage({
  slug,
  name,
  caption,
  sensitive = false,
  codeHtml,
  codeHovers,
  rawCode,
  detailHref,
}: UiKitExampleStageProps) {
  const [tab, setTab] = React.useState<StageTab>("preview");
  const [snapshot, setSnapshot] = React.useState<AgentSnapshotNode[]>([]);
  const [copied, setCopied] = React.useState(false);
  const { bindTokenContainerProps, HoverCardPortal } = useExpTokenHover();

  const handleSnapshot = React.useCallback((nodes: AgentSnapshotNode[]) => {
    setSnapshot(nodes);
  }, []);

  const hasRedacted = sensitive || snapshot.some((n) => n.sensitive);
  const firstNode = snapshot[0];
  const liveSummary = hasRedacted
    ? "[REDACTED]"
    : firstNode
      ? `${firstNode.component}: ${firstNode.value || "ready"}`
      : "ready";

  const handleCopy = async () => {
    const payload = tab === "snapshot" ? JSON.stringify(snapshot, null, 2) : rawCode;
    try {
      await navigator.clipboard.writeText(payload);
      setCopied(true);
      toast.success(tab === "snapshot" ? "Copied Agent Snapshot JSON" : `Copied ${name} Exp snippet`);
      window.setTimeout(() => setCopied(false), 1500);
    } catch {
      toast.error("Could not access clipboard");
    }
  };

  return (
    <div
      data-testid={`uikit-stage-${slug}`}
      className="not-prose my-6 overflow-hidden rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)]"
    >
      {/* Top Toolbar */}
      <div className="flex flex-wrap items-center justify-between gap-2 border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-3 py-2">
        <div
          role="tablist"
          aria-label={`${name} example views`}
          className="inline-flex max-w-full items-center gap-0.5 overflow-x-auto rounded-lg border border-[var(--border-hairline)] bg-[var(--bg-canvas)] p-0.5"
        >
          <button
            type="button"
            role="tab"
            aria-selected={tab === "preview"}
            onClick={() => setTab("preview")}
            className={`inline-flex shrink-0 whitespace-nowrap items-center gap-1.5 rounded-md px-2 py-1 text-[11.5px] sm:px-2.5 sm:text-[12px] font-medium transition-colors cursor-pointer ${
              tab === "preview"
                ? "bg-[var(--bg-active)] text-[var(--ink-primary)] shadow-[var(--specular-top)]"
                : "text-[var(--ink-muted)] hover:text-[var(--ink-primary)]"
            }`}
          >
            <Eye className="h-3.5 w-3.5 shrink-0" />
            Preview
          </button>

          <button
            type="button"
            role="tab"
            aria-selected={tab === "code"}
            onClick={() => setTab("code")}
            className={`inline-flex shrink-0 whitespace-nowrap items-center gap-1.5 rounded-md px-2 py-1 text-[11.5px] sm:px-2.5 sm:text-[12px] font-medium transition-colors cursor-pointer ${
              tab === "code"
                ? "bg-[var(--bg-active)] text-[var(--ink-primary)] shadow-[var(--specular-top)]"
                : "text-[var(--ink-muted)] hover:text-[var(--ink-primary)]"
            }`}
          >
            <Code2 className="h-3.5 w-3.5 shrink-0" />
            Exp Code
          </button>

          <button
            type="button"
            role="tab"
            aria-selected={tab === "snapshot"}
            onClick={() => setTab("snapshot")}
            className={`inline-flex shrink-0 whitespace-nowrap items-center gap-1.5 rounded-md px-2 py-1 text-[11.5px] sm:px-2.5 sm:text-[12px] font-medium transition-colors cursor-pointer ${
              tab === "snapshot"
                ? "bg-[var(--bg-active)] text-[var(--ink-primary)] shadow-[var(--specular-top)]"
                : "text-[var(--ink-muted)] hover:text-[var(--ink-primary)]"
            }`}
          >
            <Terminal className="h-3.5 w-3.5 shrink-0" />
            <span>Agent Snapshot</span>
            {hasRedacted ? (
              <span className="ml-0.5 inline-flex items-center gap-0.5 rounded border border-[var(--accent-error-border)] bg-[var(--accent-error-bg)] px-1 py-0 font-mono text-[9.5px] font-semibold text-[var(--accent-error)]">
                <ShieldCheck className="h-2.5 w-2.5" />
                redacted
              </span>
            ) : (
              <span className="h-1.5 w-1.5 shrink-0 rounded-full bg-[var(--accent-pure)]" />
            )}
          </button>
        </div>

        <div className="flex items-center gap-2">
          {tab === "code" && codeHovers.length > 0 && (
            <span className="hidden sm:inline-flex items-center gap-1.5 font-mono text-[10.5px] text-[var(--ink-muted)]">
              <span className="h-1.5 w-1.5 rounded-full bg-[var(--accent-pure)]" />
              hover for types
            </span>
          )}

          <button
            type="button"
            onClick={handleCopy}
            className="inline-flex h-7 items-center gap-1.5 rounded-md border border-[var(--border-hairline)] bg-[var(--bg-canvas)] px-2.5 font-mono text-[11px] font-medium text-[var(--ink-secondary)] transition-colors hover:border-[var(--border-strong)] hover:text-[var(--ink-primary)] cursor-pointer"
          >
            {copied ? (
              <>
                <Check className="h-3 w-3 text-[var(--accent-pure)]" />
                Copied
              </>
            ) : (
              <>
                <Copy className="h-3 w-3" />
                {tab === "snapshot" ? "Copy JSON" : "Copy Exp"}
              </>
            )}
          </button>

          {detailHref && (
            <a
              href={detailHref}
              className="inline-flex h-7 items-center gap-1 rounded-md border border-[var(--border-hairline)] bg-[var(--bg-canvas)] px-2.5 text-[11.5px] font-medium text-[var(--ink-primary)] no-underline transition-colors hover:border-[var(--border-strong)] hover:bg-[var(--bg-hover)]"
            >
              <span>{name} docs</span>
              <ArrowUpRight className="h-3.5 w-3.5 text-[var(--ink-muted)]" />
            </a>
          )}
        </div>
      </div>

      {/* Preview Stage (stays mounted while hidden so live state persists across tabs!) */}
      <div
        role="tabpanel"
        data-stage-panel="preview"
        hidden={tab !== "preview"}
        className={tab === "preview" ? "block" : "hidden"}
      >
        <div
          data-stage-canvas
          className="relative flex min-h-[260px] w-full items-center justify-center bg-[var(--stage-bg)] p-6 sm:p-8"
          style={{
            backgroundImage: "radial-gradient(circle, var(--stage-dot) 1px, transparent 1px)",
            backgroundSize: "18px 18px",
            backgroundPosition: "-1px -1px",
          }}
        >
          <UiKitLiveDemo slug={slug} onSnapshot={handleSnapshot} />
        </div>

        <div className="flex flex-col gap-2 border-t border-[var(--border-hairline)] bg-[var(--bg-surface)] px-4 py-2.5 sm:flex-row sm:items-center sm:justify-between sm:gap-3">
          <p className="m-0 min-w-0 flex-1 text-[12.5px] leading-[1.45] text-[var(--ink-secondary)]">
            {caption}
          </p>
          <button
            type="button"
            onClick={() => setTab("snapshot")}
            className="inline-flex w-fit shrink-0 items-center gap-1.5 rounded-md border border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-2 py-0.5 font-mono text-[10.5px] text-[var(--ink-secondary)] transition-colors hover:border-[var(--border-strong)] hover:text-[var(--ink-primary)] cursor-pointer"
          >
            <span
              className={`h-1.5 w-1.5 rounded-full ${
                hasRedacted ? "bg-[var(--accent-error)]" : "bg-[var(--accent-pure)]"
              }`}
            />
            <span className="max-w-[190px] truncate">{liveSummary}</span>
          </button>
        </div>
      </div>

      {/* Exp Code Tab (with live ExpHoverCard tooltips!) */}
      <div
        role="tabpanel"
        data-stage-panel="code"
        hidden={tab !== "code"}
        className={tab === "code" ? "block" : "hidden"}
      >
        <pre className="exp-code m-0 max-h-[420px] overflow-auto bg-[var(--bg-code)] p-4 font-mono text-[13px] leading-[1.65] text-[var(--ink-primary)]">
          <code
            {...(codeHovers.length > 0 ? bindTokenContainerProps(codeHovers) : {})}
            dangerouslySetInnerHTML={{ __html: codeHtml }}
          />
        </pre>
      </div>

      {/* Live Semantic Agent Snapshot Tab */}
      <div
        role="tabpanel"
        data-stage-panel="snapshot"
        hidden={tab !== "snapshot"}
        className={tab === "snapshot" ? "block" : "hidden"}
      >
        <div className="flex flex-wrap items-center justify-between gap-2 border-b border-[var(--border-hairline)] bg-[var(--bg-code)] px-4 py-2 font-mono text-[11px] text-[var(--ink-muted)]">
          <span>bridge.snapshotJson() — live semantic state</span>
          {hasRedacted ? (
            <span className="inline-flex items-center gap-1 text-[var(--accent-error)]">
              <ShieldCheck className="h-3.5 w-3.5" />
              Sensitive fields strictly masked as [REDACTED]
            </span>
          ) : (
            <span className="text-[var(--accent-pure)]">0 web_dom deps · deterministic refs</span>
          )}
        </div>
        <pre className="m-0 max-h-[380px] overflow-auto bg-[var(--bg-code)] p-4 font-mono text-[12.5px] text-[var(--ink-primary)]">
          <code>{renderSnapshotJson(snapshot)}</code>
        </pre>
      </div>

      {codeHovers.length > 0 && <HoverCardPortal />}
    </div>
  );
}

// ============================================================================
// Featured Landing Page Tabbed Showcase (used on /docs/ui-kit/)
// ============================================================================

export interface FeaturedStageItem {
  slug: string;
  name: string;
  category: string;
  caption: string;
  sensitive?: boolean;
  codeHtml: string;
  codeHovers: ExpHoverEntry[];
  rawCode: string;
}

export function UiKitFeaturedShowcase({ items }: { items: FeaturedStageItem[] }) {
  const [activeSlug, setActiveSlug] = React.useState(items[0]?.slug ?? "dialog");
  const active = items.find((i) => i.slug === activeSlug) ?? items[0];

  if (!active) return null;

  return (
    <div data-testid="uikit-featured-showcase" className="not-prose my-6 space-y-3">
      <div
        role="tablist"
        aria-label="Featured EXP UI Kit live previews"
        className="flex flex-wrap items-center gap-1.5"
      >
        {items.map((item) => {
          const isCurrent = item.slug === active.slug;
          return (
            <button
              key={item.slug}
              type="button"
              role="tab"
              aria-selected={isCurrent}
              onClick={() => setActiveSlug(item.slug)}
              className={`inline-flex items-center gap-1.5 rounded-lg border px-3 py-1.5 text-[12.5px] font-medium transition-colors cursor-pointer ${
                isCurrent
                  ? "border-[var(--border-strong)] bg-[var(--bg-active)] text-[var(--ink-primary)] shadow-[var(--specular-top)]"
                  : "border-[var(--border-hairline)] bg-[var(--bg-surface)] text-[var(--ink-secondary)] hover:border-[var(--border-strong)] hover:text-[var(--ink-primary)]"
              }`}
            >
              <span>{item.name}</span>
              {item.sensitive && (
                <span className="rounded border border-[var(--accent-error-border)] bg-[var(--accent-error-bg)] px-1 py-0 font-mono text-[9.5px] font-semibold text-[var(--accent-error)]">
                  [REDACTED]
                </span>
              )}
            </button>
          );
        })}
      </div>

      <UiKitExampleStage
        key={active.slug}
        slug={active.slug}
        name={active.name}
        caption={active.caption}
        sensitive={active.sensitive}
        codeHtml={active.codeHtml}
        codeHovers={active.codeHovers}
        rawCode={active.rawCode}
        detailHref={`/docs/ui-kit/${active.slug}`}
      />
    </div>
  );
}
