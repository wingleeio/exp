import * as React from "react";
import { Copy, Check } from "lucide-react";
import { toast } from "@ui-sdk/react/toast";
import type { ExpHoverEntry } from "../lib/exp-types";
import { useExpTokenHover } from "./ExpHoverCard";

interface ExpCodeBlockProps {
  html: string;
  hovers: ExpHoverEntry[];
  rawCode: string;
  title?: string;
}

/**
 * Hover-enabled Exp code block rendered for all `lang="exp"` `<CodeBlock>` usages across the docs.
 * Renders identical server HTML immediately and hydrates a lightweight singleton HoverCard controller
 * via `@ui-sdk/react/hover-card` so every symbol, macro attribute, type, and effect shows rich hover docs.
 */
export function ExpCodeBlock({ html, hovers, rawCode, title }: ExpCodeBlockProps) {
  const [copied, setCopied] = React.useState(false);
  const { bindTokenContainerProps, HoverCardPortal } = useExpTokenHover();

  const handleCopy = async () => {
    try {
      await navigator.clipboard.writeText(rawCode);
      setCopied(true);
      toast.success("Copied Exp snippet");
      window.setTimeout(() => setCopied(false), 1600);
    } catch {
      toast.error("Could not access clipboard");
    }
  };

  return (
    <div className="my-5 overflow-hidden rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)]">
      {(title || hovers.length > 0) && (
        <div className="flex items-center justify-between gap-3 border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-3.5 py-2">
          <div className="flex min-w-0 items-center gap-2.5">
            {title && (
              <span className="truncate font-mono text-[11.5px] font-medium text-[var(--ink-secondary)]">
                {title}
              </span>
            )}
          </div>
          <div className="flex shrink-0 items-center gap-2">
            {hovers.length > 0 && (
              <span className="hidden sm:inline-flex items-center gap-1.5 font-mono text-[10.5px] text-[var(--ink-muted)]">
                <span className="h-1.5 w-1.5 rounded-full bg-[var(--accent-pure)]" />
                hover for types
              </span>
            )}
            <span className="font-mono text-[10.5px] uppercase tracking-wider text-[var(--ink-muted)]">
              exp
            </span>
            <button
              type="button"
              onClick={handleCopy}
              aria-label="Copy code"
              className="inline-flex h-6 w-6 items-center justify-center rounded-md border border-transparent text-[var(--ink-muted)] transition-colors hover:border-[var(--border-hairline)] hover:bg-[var(--bg-surface)] hover:text-[var(--ink-primary)] cursor-pointer"
            >
              {copied ? (
                <Check className="h-3 w-3 text-[var(--accent-pure)]" />
              ) : (
                <Copy className="h-3 w-3" />
              )}
            </button>
          </div>
        </div>
      )}
      <pre className="exp-code m-0 overflow-x-auto bg-[var(--bg-code)] p-4 font-mono text-[13px] leading-[1.65] text-[var(--ink-primary)]">
        <code
          {...(hovers.length > 0 ? bindTokenContainerProps(hovers) : {})}
          dangerouslySetInnerHTML={{ __html: html }}
        />
      </pre>
      {hovers.length > 0 && <HoverCardPortal />}
    </div>
  );
}
