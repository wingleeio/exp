import * as React from "react";
import {
  Select,
  SelectContent,
  SelectItem,
  SelectItemIndicator,
  SelectTrigger,
  SelectValue,
} from "@ui-sdk/react/select";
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
import { useShortcut, useShortcutHint } from "@ui-sdk/react/shortcuts";
import { toast } from "@ui-sdk/react/toast";
import {
  Play,
  Wrench,
  AlignLeft,
  Share2,
  Check,
  ChevronDown,
  ChevronRight,
  Terminal,
  AlertCircle,
  AlertTriangle,
  CheckCircle2,
  Loader2,
  Cpu,
} from "lucide-react";
import { PLAYGROUND_PRESETS } from "../data/presets";
import type { ExpDiagnostic, ExpInspectResult } from "../lib/exp-types";
import { splitJsRuntimePrelude } from "../lib/exp-normalize";
import {
  highlightC,
  highlightCoreIr,
  highlightDts,
  highlightJs,
  highlightSig,
  renderExpCodeHtml,
} from "../lib/highlight-targets";
import { runCompiledJsInSandbox, type SandboxRunResult } from "../lib/js-sandbox";
import { decodePlaygroundCode, encodePlaygroundCode } from "../lib/share-url";
import {
  WASM_FLAGS_ALL,
  fixWithWasm,
  formatWithWasm,
  inspectFallbackClient,
  inspectWithWasm,
  loadExpWasm,
  type WasmStatus,
} from "../lib/wasm-compiler";
import { useExpTokenHover } from "./ExpHoverCard";

interface LivePlaygroundProps {
  precompiledPresets: Record<string, ExpInspectResult>;
}

const PRESET_SELECT_ITEMS = PLAYGROUND_PRESETS.map((p) => ({
  value: p.id,
  label: p.label,
}));

function formatBytes(n: number): string {
  if (n === 0) return "0 B";
  if (n < 1024) return `${n} B`;
  return `${(n / 1024).toFixed(1)} KB`;
}

export function LivePlayground({ precompiledPresets }: LivePlaygroundProps) {
  const [presetId, setPresetId] = React.useState<string>(PLAYGROUND_PRESETS[0].id);
  const [source, setSource] = React.useState<string>(PLAYGROUND_PRESETS[0].code);
  const [activeTab, setActiveTab] = React.useState<string>("output");
  const [showPrelude, setShowPrelude] = React.useState(false);
  const [wasmStatus, setWasmStatus] = React.useState<WasmStatus>("loading");
  const [wasmLoadMs, setWasmLoadMs] = React.useState<number | null>(null);
  const wasmExportsRef = React.useRef<Awaited<ReturnType<typeof loadExpWasm>>["exports"]>(null);

  const [inspectResult, setInspectResult] = React.useState<ExpInspectResult>(
    () =>
      precompiledPresets[PLAYGROUND_PRESETS[0].id] ??
      inspectFallbackClient(PLAYGROUND_PRESETS[0].code)
  );
  const [running, setRunning] = React.useState(false);
  const [runResult, setRunResult] = React.useState<SandboxRunResult | null>(null);

  const textareaRef = React.useRef<HTMLTextAreaElement | null>(null);
  const highlightLayerRef = React.useRef<HTMLPreElement | null>(null);
  const gutterRef = React.useRef<HTMLDivElement | null>(null);
  const cachedSpansRef = React.useRef<HTMLElement[]>([]);
  const rafIdRef = React.useRef<number | null>(null);
  const pointerPosRef = React.useRef<{ x: number; y: number } | null>(null);

  const runHint = useShortcutHint("mod+enter");
  const { controller: hoverController, HoverCardPortal } = useExpTokenHover();

  // Read initial #code=... hash or ?preset=... query on mount
  React.useEffect(() => {
    const hash = window.location.hash;
    if (hash.startsWith("#code=")) {
      const decoded = decodePlaygroundCode(hash.slice("#code=".length));
      if (decoded !== null) {
        setSource(decoded);
        return;
      }
    }
    const params = new URLSearchParams(window.location.search);
    const rawPreset = params.get("preset");
    const requestedPreset = rawPreset === "records-abilities" ? "records-traits" : rawPreset;
    if (requestedPreset) {
      const found = PLAYGROUND_PRESETS.find((p) => p.id === requestedPreset);
      if (found) {
        setPresetId(found.id);
        setSource(found.code);
        if (precompiledPresets[found.id]) {
          setInspectResult(precompiledPresets[found.id]);
        }
      }
    }
  }, [precompiledPresets]);

  // Load /exp.wasm asynchronously on mount
  React.useEffect(() => {
    let alive = true;
    setWasmStatus("loading");
    loadExpWasm().then(({ exports, loadMs }) => {
      if (!alive) return;
      if (exports) {
        wasmExportsRef.current = exports;
        setWasmLoadMs(loadMs);
        setWasmStatus("ready");
      } else {
        setWasmStatus("unavailable");
      }
    });
    return () => {
      alive = false;
    };
  }, []);

  // Re-inspect source whenever source changes or WASM becomes ready
  React.useEffect(() => {
    const timer = window.setTimeout(() => {
      const wasm = wasmExportsRef.current;
      if (wasm) {
        try {
          const next = inspectWithWasm(wasm, source, WASM_FLAGS_ALL);
          setInspectResult(next);
          return;
        } catch {
          // fall through to precompiled / fallback
        }
      }

      const matchingPreset = PLAYGROUND_PRESETS.find((p) => p.code.trim() === source.trim());
      if (matchingPreset && precompiledPresets[matchingPreset.id]) {
        setInspectResult(precompiledPresets[matchingPreset.id]);
        return;
      }

      setInspectResult(inspectFallbackClient(source));
    }, 55);
    return () => window.clearTimeout(timer);
  }, [source, wasmStatus, precompiledPresets]);

  const handleRun = React.useCallback(async () => {
    if (!inspectResult.js) {
      if (inspectResult.diagnostics.some((d) => d.severity === "error")) {
        setActiveTab("diagnostics");
        toast.error("Fix compile errors before running");
      } else {
        toast.info("Waiting for exp.wasm compiler", {
          description: "Select a preset or wait for /exp.wasm to finish loading.",
        });
      }
      return;
    }
    setRunning(true);
    setActiveTab("output");
    try {
      const res = await runCompiledJsInSandbox(inspectResult.js);
      setRunResult(res);
    } finally {
      setRunning(false);
    }
  }, [inspectResult]);

  useShortcut(
    "mod+enter",
    (e) => {
      e.preventDefault();
      void handleRun();
    },
    { description: "Run compiled Exp code in browser Worker" }
  );

  const handleSelectPreset = (nextId: string | null) => {
    if (!nextId) return;
    const found = PLAYGROUND_PRESETS.find((p) => p.id === nextId);
    if (!found) return;
    setPresetId(found.id);
    setSource(found.code);
    setRunResult(null);
    setShowPrelude(false);
    if (window.location.hash) {
      window.history.replaceState(null, "", `/playground?preset=${found.id}`);
    }
  };

  const handleFormat = () => {
    const wasm = wasmExportsRef.current;
    if (!wasm) {
      toast.info("Formatter requires exp.wasm", {
        description: "Available automatically once /exp.wasm finishes loading.",
      });
      return;
    }
    const res = formatWithWasm(wasm, source);
    if (res.ok) {
      setSource(res.output);
      toast.success("Formatted canonically (exp fmt)");
    } else {
      toast.error("Format skipped", { description: res.error });
    }
  };

  const handleFix = () => {
    const wasm = wasmExportsRef.current;
    if (wasm) {
      const res = fixWithWasm(wasm, source);
      if (res.ok && res.output !== source) {
        setSource(res.output);
        toast.success("Applied machine fixes (exp fix)");
        return;
      }
    }
    const rewritten = source
      .replace(/^(\s*)let\s+([a-z_][A-Za-z0-9_]*)\s*=/gm, "$1$2 =")
      .replace(/^(\s*)const\s+([a-z_][A-Za-z0-9_]*)\s*=/gm, "$1$2 =");
    if (rewritten !== source) {
      setSource(rewritten);
      toast.success("Applied JS/TS idiom fix", {
        description: "Replaced foreign let/const declarations with Exp bindings.",
      });
    } else {
      toast.info("No automatic fixes needed");
    }
  };

  const handleShare = async () => {
    const encoded = encodePlaygroundCode(source);
    const url = `${window.location.origin}/playground#code=${encoded}`;
    window.history.replaceState(null, "", `#code=${encoded}`);
    try {
      await navigator.clipboard.writeText(url);
      toast.success("Share URL copied", {
        description: "Link encodes your current Exp program in the URL hash.",
      });
    } catch {
      toast.info("URL updated in address bar");
    }
  };

  const jumpToDiagnostic = (d: ExpDiagnostic) => {
    const ta = textareaRef.current;
    if (!ta) return;
    const lines = source.split("\n");
    const targetLineIdx = Math.max(0, d.line - 1);
    let offset = 0;
    for (let i = 0; i < targetLineIdx && i < lines.length; i++) {
      offset += lines[i].length + 1;
    }
    offset += Math.max(0, (d.col || 1) - 1);
    ta.focus();
    ta.setSelectionRange(offset, offset);
    const targetTop = Math.max(0, targetLineIdx * 22 - 88);
    ta.scrollTop = targetTop;
    window.requestAnimationFrame(handleScroll);
  };

  const applyDiagnosticFix = (d: ExpDiagnostic) => {
    const fix = d.fixes?.[0] ?? d.edits?.[0];
    if (!fix) return;
    const startByte = fix.start_byte ?? fix.start_bytes;
    const endByte = fix.end_byte ?? fix.end_bytes;
    if (startByte !== undefined && endByte !== undefined) {
      const bytes = new TextEncoder().encode(source);
      const before = new TextDecoder().decode(bytes.slice(0, startByte));
      const after = new TextDecoder().decode(bytes.slice(endByte));
      setSource(before + fix.replacement + after);
      toast.success("Applied machine fix", { description: fix.description ?? d.code });
    }
  };

  const handleScroll = () => {
    const ta = textareaRef.current;
    if (!ta) return;
    if (highlightLayerRef.current) {
      highlightLayerRef.current.scrollTop = ta.scrollTop;
      highlightLayerRef.current.scrollLeft = ta.scrollLeft;
    }
    if (gutterRef.current) {
      gutterRef.current.scrollTop = ta.scrollTop;
    }
  };

  // Insert 4 spaces on Tab key (canonical Exp indentation)
  const handleKeyDown = (e: React.KeyboardEvent<HTMLTextAreaElement>) => {
    if (e.key === "Tab") {
      e.preventDefault();
      const ta = e.currentTarget;
      const start = ta.selectionStart;
      const end = ta.selectionEnd;
      const next = source.slice(0, start) + "    " + source.slice(end);
      setSource(next);
      window.requestAnimationFrame(() => {
        ta.selectionStart = ta.selectionEnd = start + 4;
      });
    }
  };

  const offsetsAreBytes =
    inspectResult.sourceEngine === "native-inspect" || inspectResult.sourceEngine === "wasm";

  const highlightedExpHtml = React.useMemo(
    () =>
      renderExpCodeHtml(
        source,
        inspectResult.tokens,
        inspectResult.diagnostics,
        offsetsAreBytes
      ) + "\n",
    [source, inspectResult.tokens, inspectResult.diagnostics, offsetsAreBytes]
  );

  // Cache `[data-h]` span elements only when highlighted HTML updates (avoids querySelectorAll on mousemove)
  React.useEffect(() => {
    const pre = highlightLayerRef.current;
    if (!pre) {
      cachedSpansRef.current = [];
      return;
    }
    cachedSpansRef.current = Array.from(pre.querySelectorAll<HTMLElement>("[data-h]"));
  }, [highlightedExpHtml]);

  const hoverCloseTimer = React.useRef<number | null>(null);
  const lastHoveredSpanRef = React.useRef<HTMLElement | null>(null);

  const clearHoveredToken = React.useCallback(() => {
    if (lastHoveredSpanRef.current) {
      lastHoveredSpanRef.current.removeAttribute("data-active-hover");
      lastHoveredSpanRef.current = null;
    }
  }, []);

  React.useEffect(() => {
    return () => {
      if (hoverCloseTimer.current !== null) window.clearTimeout(hoverCloseTimer.current);
      if (rafIdRef.current !== null) window.cancelAnimationFrame(rafIdRef.current);
      clearHoveredToken();
    };
  }, [clearHoveredToken]);

  // rAF-throttled binary search over cached span vertical positions
  const runHoverHitTest = React.useCallback(() => {
    rafIdRef.current = null;
    const pos = pointerPosRef.current;
    const pre = highlightLayerRef.current;
    const spans = cachedSpansRef.current;
    if (!pos || !pre || spans.length === 0 || inspectResult.hovers.length === 0) return;

    const { x, y } = pos;
    const preRect = pre.getBoundingClientRect();
    if (x < preRect.left || x > preRect.right || y < preRect.top || y > preRect.bottom) {
      return;
    }

    // Binary search for first span whose bottom >= y
    let lo = 0;
    let hi = spans.length - 1;
    let firstCandidate = spans.length;
    while (lo <= hi) {
      const mid = (lo + hi) >> 1;
      const r = spans[mid].getBoundingClientRect();
      if (r.bottom >= y) {
        firstCandidate = mid;
        hi = mid - 1;
      } else {
        lo = mid + 1;
      }
    }

    let matched: HTMLElement | null = null;
    for (let i = firstCandidate; i < spans.length; i++) {
      const r = spans[i].getBoundingClientRect();
      if (r.top > y) break;
      if (x >= r.left && x <= r.right && y >= r.top && y <= r.bottom) {
        matched = spans[i];
        break;
      }
    }

    if (matched) {
      if (hoverCloseTimer.current !== null) {
        window.clearTimeout(hoverCloseTimer.current);
        hoverCloseTimer.current = null;
      }
      if (lastHoveredSpanRef.current === matched && hoverController.isOpen()) {
        return;
      }
      const hId = Number(matched.dataset.h);
      const entry = inspectResult.hovers[hId];
      if (entry) {
        if (lastHoveredSpanRef.current && lastHoveredSpanRef.current !== matched) {
          lastHoveredSpanRef.current.removeAttribute("data-active-hover");
        }
        lastHoveredSpanRef.current = matched;
        matched.setAttribute("data-active-hover", "true");
        void hoverController.open({ payload: entry, anchor: matched });
        return;
      }
    }

    if (hoverController.isOpen() && hoverCloseTimer.current === null) {
      hoverCloseTimer.current = window.setTimeout(() => {
        clearHoveredToken();
        hoverController.close();
        hoverCloseTimer.current = null;
      }, 150);
    }
  }, [clearHoveredToken, hoverController, inspectResult.hovers]);

  const handleEditorMouseMove = (e: React.MouseEvent<HTMLTextAreaElement>) => {
    pointerPosRef.current = { x: e.clientX, y: e.clientY };
    if (rafIdRef.current === null) {
      rafIdRef.current = window.requestAnimationFrame(runHoverHitTest);
    }
  };

  const handleEditorMouseLeave = () => {
    pointerPosRef.current = null;
    if (rafIdRef.current !== null) {
      window.cancelAnimationFrame(rafIdRef.current);
      rafIdRef.current = null;
    }
    if (hoverCloseTimer.current !== null) window.clearTimeout(hoverCloseTimer.current);
    hoverCloseTimer.current = window.setTimeout(() => {
      clearHoveredToken();
      hoverController.close();
      hoverCloseTimer.current = null;
    }, 140);
  };

  const jsSplit = React.useMemo(
    () => splitJsRuntimePrelude(inspectResult.js),
    [inspectResult.js]
  );
  const visibleJs = showPrelude || !jsSplit.prelude ? inspectResult.js : jsSplit.body;

  const jsHtml = React.useMemo(
    () => (visibleJs ? highlightJs(visibleJs) : ""),
    [visibleJs]
  );
  const dtsHtml = React.useMemo(
    () => (inspectResult.dts ? highlightDts(inspectResult.dts) : ""),
    [inspectResult.dts]
  );
  const cHtml = React.useMemo(
    () => (inspectResult.c ? highlightC(inspectResult.c) : ""),
    [inspectResult.c]
  );
  const sigHtml = React.useMemo(
    () => (inspectResult.sig ? highlightSig(inspectResult.sig) : ""),
    [inspectResult.sig]
  );
  const irHtml = React.useMemo(
    () => (inspectResult.core_ir ? highlightCoreIr(inspectResult.core_ir) : ""),
    [inspectResult.core_ir]
  );

  const linesCount = React.useMemo(() => source.split("\n").length, [source]);
  const errorCount = inspectResult.stats.error_count;
  const isPure = inspectResult.stats.runtime_bytes === 0;

  return (
    <div className="flex flex-1 flex-col min-h-[calc(100dvh-56px)] bg-[var(--bg-canvas)]">
      <HoverCardPortal />

      {/* Top IDE Toolbar */}
      <div className="flex flex-wrap items-center justify-between gap-2 border-b border-[var(--border-hairline)] bg-[var(--bg-surface)] px-3 sm:px-4 py-2">
        <div className="flex flex-wrap items-center gap-2">
          <Select
            items={PRESET_SELECT_ITEMS}
            value={presetId}
            onValueChange={handleSelectPreset}
          >
            <SelectTrigger aria-label="Select playground preset" className="min-w-[220px]">
              <SelectValue />
              <ChevronDown className="h-3.5 w-3.5 text-[var(--ink-muted)]" aria-hidden="true" />
            </SelectTrigger>
            <SelectContent side="bottom" align="start" sideOffset={6}>
              {PLAYGROUND_PRESETS.map((preset) => (
                <SelectItem key={preset.id} value={preset.id}>
                  <div className="flex flex-col gap-0.5 pr-4">
                    <span className="text-[12.5px]">{preset.label}</span>
                    <span className="font-mono text-[10.5px] text-[var(--ink-muted)]">
                      {preset.category}
                    </span>
                  </div>
                  <SelectItemIndicator>
                    <Check className="h-3.5 w-3.5 text-[var(--accent-pure)]" aria-hidden="true" />
                  </SelectItemIndicator>
                </SelectItem>
              ))}
            </SelectContent>
          </Select>

          <button
            type="button"
            onClick={() => void handleRun()}
            disabled={running}
            className="inline-flex h-8 items-center gap-1.5 rounded-lg border border-[var(--accent-pure-border)] bg-[var(--accent-pure-solid)] px-3 text-[12.5px] font-semibold text-[var(--accent-pure-on-solid)] transition-opacity hover:opacity-90 cursor-pointer disabled:opacity-60"
          >
            {running ? (
              <Loader2 className="h-3.5 w-3.5 animate-spin" aria-hidden="true" />
            ) : (
              <Play className="h-3.5 w-3.5 fill-current" aria-hidden="true" />
            )}
            <span>Run</span>
            <kbd className="hidden sm:inline rounded bg-black/15 px-1 py-0.5 font-mono text-[10px]">
              {runHint.text}
            </kbd>
          </button>

          <Tooltip delay={300}>
            <TooltipTrigger
              type="button"
              onClick={handleFormat}
              className="inline-flex h-8 items-center gap-1.5 rounded-lg border border-[var(--border-hairline)] bg-[var(--bg-raised)] px-2.5 text-[12.5px] font-medium text-[var(--ink-secondary)] transition-colors hover:border-[var(--border-strong)] hover:text-[var(--ink-primary)] cursor-pointer"
            >
              <AlignLeft className="h-3.5 w-3.5" aria-hidden="true" />
              <span className="hidden sm:inline">Format</span>
            </TooltipTrigger>
            <TooltipContent side="bottom" sideOffset={6}>
              Canonical formatting (exp fmt)
            </TooltipContent>
          </Tooltip>

          <Tooltip delay={300}>
            <TooltipTrigger
              type="button"
              onClick={handleFix}
              className="inline-flex h-8 items-center gap-1.5 rounded-lg border border-[var(--border-hairline)] bg-[var(--bg-raised)] px-2.5 text-[12.5px] font-medium text-[var(--ink-secondary)] transition-colors hover:border-[var(--border-strong)] hover:text-[var(--ink-primary)] cursor-pointer"
            >
              <Wrench className="h-3.5 w-3.5 text-[var(--accent-error)]" aria-hidden="true" />
              <span className="hidden sm:inline">Fix</span>
            </TooltipTrigger>
            <TooltipContent side="bottom" sideOffset={6}>
              Apply semantics-preserving machine fixes (exp fix)
            </TooltipContent>
          </Tooltip>

          <Tooltip delay={300}>
            <TooltipTrigger
              type="button"
              onClick={() => void handleShare()}
              className="inline-flex h-8 items-center gap-1.5 rounded-lg border border-[var(--border-hairline)] bg-[var(--bg-raised)] px-2.5 text-[12.5px] font-medium text-[var(--ink-secondary)] transition-colors hover:border-[var(--border-strong)] hover:text-[var(--ink-primary)] cursor-pointer"
            >
              <Share2 className="h-3.5 w-3.5" aria-hidden="true" />
              <span className="hidden sm:inline">Share</span>
            </TooltipTrigger>
            <TooltipContent side="bottom" sideOffset={6}>
              Copy shareable URL (#code=...)
            </TooltipContent>
          </Tooltip>
        </div>

        {/* Quiet monospace status line */}
        <div className="flex flex-wrap items-center gap-3 font-mono text-[11px] tabular-nums text-[var(--ink-muted)]">
          <span
            className={`font-medium ${
              isPure ? "text-[var(--accent-pure)]" : "text-[var(--accent-effect)]"
            }`}
          >
            {isPure ? "0 B runtime" : `${formatBytes(inspectResult.stats.runtime_bytes)} rt`}
          </span>
          <span className="hidden md:inline">{inspectResult.stats.compile_ms.toFixed(1)} ms</span>
          <span className={errorCount > 0 ? "text-[var(--accent-danger)] font-medium" : undefined}>
            {errorCount} {errorCount === 1 ? "error" : "errors"}
          </span>
          <span className="hidden lg:inline-flex items-center gap-1.5">
            <Cpu className="h-3 w-3 text-[var(--accent-effect)]" aria-hidden="true" />
            {wasmStatus === "ready"
              ? `exp.wasm (${wasmLoadMs ?? 0} ms)`
              : wasmStatus === "loading"
                ? "Loading exp.wasm..."
                : "Prebuilt presets"}
          </span>
        </div>
      </div>

      {/* Split Pane Workspace */}
      <div className="grid flex-1 grid-cols-1 lg:grid-cols-2 min-h-0">
        {/* Left Pane: Synchronized Highlighted Editor */}
        <div className="flex flex-col border-b lg:border-b-0 lg:border-r border-[var(--border-hairline)] bg-[var(--bg-code)] min-h-[420px]">
          <div className="flex items-center justify-between border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-3.5 py-2 text-[11.5px] text-[var(--ink-muted)]">
            <span className="font-mono font-medium text-[var(--ink-secondary)]">main.exp</span>
            <span className="font-mono text-[11px]">
              Hover any symbol for inferred types and effects
            </span>
          </div>

          <div className="relative flex flex-1 min-h-0 overflow-hidden">
            <div
              ref={gutterRef}
              aria-hidden="true"
              className="exp-editor-gutter w-12 shrink-0 select-none overflow-hidden border-r border-[var(--border-hairline)]/70 bg-[var(--bg-subtle)] pr-3 text-right text-[var(--ink-faint)] tabular-nums"
            >
              {Array.from({ length: linesCount }, (_, i) => (
                <div key={i}>{i + 1}</div>
              ))}
            </div>

            <div className="relative flex-1 min-w-0 overflow-hidden">
              <pre
                ref={highlightLayerRef}
                aria-hidden="true"
                className="exp-editor-layer exp-editor-pre exp-code pointer-events-none absolute inset-0 m-0 overflow-hidden"
              >
                <code dangerouslySetInnerHTML={{ __html: highlightedExpHtml }} />
              </pre>

              <textarea
                ref={textareaRef}
                value={source}
                onChange={(e) => setSource(e.target.value)}
                onScroll={handleScroll}
                onKeyDown={handleKeyDown}
                onMouseMove={handleEditorMouseMove}
                onMouseLeave={handleEditorMouseLeave}
                wrap="off"
                spellCheck={false}
                autoCapitalize="off"
                autoComplete="off"
                autoCorrect="off"
                aria-label="Exp source editor"
                className="exp-editor-layer absolute inset-0 h-full w-full resize-none overflow-auto border-0 bg-transparent text-transparent caret-[var(--ink-primary)] outline-none selection:bg-[var(--accent-effect-bg)]"
              />
            </div>
          </div>
        </div>

        {/* Right Pane: Output & Backend Artifacts */}
        <div className="flex flex-col bg-[var(--bg-surface)] min-h-[420px]">
          <Tabs
            value={activeTab}
            onValueChange={(next) => {
              if (next) setActiveTab(next);
            }}
            className="flex flex-1 flex-col min-h-0"
          >
            <div className="flex items-center justify-between border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-3 py-1.5 overflow-x-auto">
              <TabsList aria-label="Compiler outputs">
                <TabsIndicator />
                <TabsTab value="output">Output</TabsTab>
                <TabsTab value="js">JavaScript</TabsTab>
                <TabsTab value="dts">.d.ts</TabsTab>
                <TabsTab value="c">C99</TabsTab>
                <TabsTab value="sig">exp sig</TabsTab>
                <TabsTab value="ir">Core IR</TabsTab>
                <TabsTab value="diagnostics">
                  Diagnostics
                  {inspectResult.diagnostics.length > 0 && (
                    <span
                      className={`ml-1 rounded px-1.5 py-0.5 font-mono text-[10px] tabular-nums ${
                        errorCount > 0
                          ? "bg-[var(--accent-danger-bg)] text-[var(--accent-danger)]"
                          : "bg-[var(--accent-error-bg)] text-[var(--accent-error)]"
                      }`}
                    >
                      {inspectResult.diagnostics.length}
                    </span>
                  )}
                </TabsTab>
              </TabsList>
            </div>

            <div className="flex-1 overflow-auto bg-[var(--bg-code)]">
              <TabsPanel value="output" className="p-4 space-y-4">
                <div className="rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] overflow-hidden">
                  <div className="flex items-center justify-between border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-3.5 py-2 text-[12px]">
                    <div className="flex items-center gap-2">
                      <Terminal className="h-3.5 w-3.5 text-[var(--ink-muted)]" aria-hidden="true" />
                      <span className="font-medium text-[var(--ink-primary)]">
                        Sandboxed ES2022+ Worker
                      </span>
                    </div>
                    {runResult && (
                      <div className="flex items-center gap-2">
                        {runResult.ok &&
                          inspectResult.t0?.ok &&
                          runResult.stdout.trim() === inspectResult.t0.stdout.trim() && (
                            <span className="inline-flex items-center rounded border border-[var(--accent-pure-border)] bg-[var(--accent-pure-bg)] px-1.5 py-0.5 font-mono text-[10.5px] font-medium text-[var(--accent-pure)]">
                              T0 oracle match
                            </span>
                          )}
                        <span
                          className={`font-mono text-[11px] tabular-nums ${
                            runResult.ok ? "text-[var(--accent-pure)]" : "text-[var(--accent-danger)]"
                          }`}
                        >
                          {runResult.ok
                            ? `OK · ${runResult.durationMs.toFixed(2)} ms`
                            : runResult.timedOut
                              ? "TIMEOUT"
                              : "ERROR"}
                        </span>
                      </div>
                    )}
                  </div>
                  <div className="p-4 font-mono text-[13px] leading-[1.65]">
                    {runResult ? (
                      <pre className="m-0 whitespace-pre-wrap text-[var(--ink-primary)]">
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
                    ) : (
                      <p className="m-0 text-[12.5px] text-[var(--ink-muted)]">
                        Click <strong className="text-[var(--ink-primary)]">Run</strong> or press{" "}
                        <kbd className="rounded border border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-1.5 py-0.5 text-[11px]">
                          {runHint.text}
                        </kbd>{" "}
                        to execute the compiled ES2022+ JavaScript in an isolated Web Worker.
                      </p>
                    )}
                  </div>
                </div>

                {inspectResult.t0 && inspectResult.t0.ok && (
                  <div className="rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] overflow-hidden">
                    <div className="flex items-center justify-between border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-3.5 py-2 text-[12px]">
                      <div className="flex items-center gap-2">
                        <CheckCircle2 className="h-3.5 w-3.5 text-[var(--accent-pure)]" aria-hidden="true" />
                        <span className="font-medium text-[var(--ink-primary)]">
                          T0 Reference Evaluator (Virtual Clock)
                        </span>
                      </div>
                      {inspectResult.t0.duration_ms !== undefined && (
                        <span className="font-mono text-[11px] tabular-nums text-[var(--ink-muted)]">
                          {inspectResult.t0.duration_ms} ms
                        </span>
                      )}
                    </div>
                    <pre className="m-0 p-4 font-mono text-[13px] leading-[1.65] whitespace-pre-wrap text-[var(--ink-primary)]">
                      {inspectResult.t0.stdout || inspectResult.t0.value || "(ok)"}
                    </pre>
                  </div>
                )}

                {inspectResult.sig && (
                  <div className="rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] overflow-hidden">
                    <div className="border-b border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-3.5 py-2 font-mono text-[11.5px] font-medium text-[var(--ink-secondary)]">
                      Inferred Signatures (exp sig)
                    </div>
                    <pre className="m-0 overflow-x-auto p-4 font-mono text-[12.5px] leading-[1.65]">
                      <code dangerouslySetInnerHTML={{ __html: sigHtml }} />
                    </pre>
                  </div>
                )}
              </TabsPanel>

              <TabsPanel value="js">
                {jsSplit.prelude && (
                  <button
                    type="button"
                    onClick={() => setShowPrelude((prev) => !prev)}
                    className="flex w-full items-center justify-between border-b border-[var(--border-hairline)]/70 bg-[var(--bg-subtle)] px-4 py-1.5 font-mono text-[11px] text-[var(--ink-muted)] hover:text-[var(--ink-primary)] transition-colors cursor-pointer"
                  >
                    <span className="inline-flex items-center gap-1.5">
                      {showPrelude ? (
                        <ChevronDown className="h-3 w-3" aria-hidden="true" />
                      ) : (
                        <ChevronRight className="h-3 w-3" aria-hidden="true" />
                      )}
                      {showPrelude ? "Hide" : "Show"} runtime prelude ({formatBytes(jsSplit.preludeBytes)})
                    </span>
                    <span className="tabular-nums">Total JS: {formatBytes(inspectResult.stats.js_bytes)}</span>
                  </button>
                )}
                <pre className="m-0 p-4 font-mono text-[13px] leading-[1.65]">
                  <code
                    dangerouslySetInnerHTML={{
                      __html:
                        jsHtml ||
                        '<span class="tok-comment">// Compile output unavailable (fix diagnostics or load exp.wasm)</span>',
                    }}
                  />
                </pre>
              </TabsPanel>

              <TabsPanel value="dts">
                <pre className="m-0 p-4 font-mono text-[13px] leading-[1.65]">
                  <code
                    dangerouslySetInnerHTML={{
                      __html:
                        dtsHtml ||
                        '<span class="tok-comment">// Add `export` to declarations to emit strict TypeScript .d.ts definitions.</span>',
                    }}
                  />
                </pre>
              </TabsPanel>

              <TabsPanel value="c">
                <pre className="m-0 p-4 font-mono text-[13px] leading-[1.65]">
                  <code
                    dangerouslySetInnerHTML={{
                      __html:
                        cHtml ||
                        '<span class="tok-comment">// C99 backend output unavailable for this snippet.</span>',
                    }}
                  />
                </pre>
              </TabsPanel>

              <TabsPanel value="sig">
                <pre className="m-0 p-4 font-mono text-[13px] leading-[1.65]">
                  <code
                    dangerouslySetInnerHTML={{
                      __html: sigHtml || '<span class="tok-comment">// No top-level function signatures</span>',
                    }}
                  />
                </pre>
              </TabsPanel>

              <TabsPanel value="ir">
                <pre className="m-0 p-4 font-mono text-[13px] leading-[1.65]">
                  <code
                    dangerouslySetInnerHTML={{
                      __html: irHtml || '<span class="tok-comment">// Core IR not emitted</span>',
                    }}
                  />
                </pre>
              </TabsPanel>

              <TabsPanel value="diagnostics" className="p-4">
                {inspectResult.diagnostics.length === 0 ? (
                  <div className="flex items-center gap-2.5 rounded-xl border border-[var(--accent-pure-border)] bg-[var(--accent-pure-bg)] px-4 py-3 text-[13px] text-[var(--accent-pure)]">
                    <CheckCircle2 className="h-4 w-4 shrink-0" aria-hidden="true" />
                    <span>Zero diagnostics. Types, effects, linearity, and exhaustiveness verified.</span>
                  </div>
                ) : (
                  <ul className="space-y-2.5">
                    {inspectResult.diagnostics.map((d, idx) => (
                      <li
                        key={`${d.code}-${idx}`}
                        className="rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] p-3.5 transition-colors hover:border-[var(--border-strong)]"
                      >
                        <div className="flex items-start justify-between gap-3">
                          <button
                            type="button"
                            onClick={() => jumpToDiagnostic(d)}
                            className="flex items-start gap-2.5 text-left cursor-pointer"
                          >
                            {d.severity === "warning" ? (
                              <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0 text-[var(--accent-error)]" aria-hidden="true" />
                            ) : (
                              <AlertCircle className="mt-0.5 h-4 w-4 shrink-0 text-[var(--accent-danger)]" aria-hidden="true" />
                            )}
                            <div className="space-y-1">
                              <div className="flex items-center gap-2 font-mono text-[12px]">
                                <span
                                  className={
                                    d.severity === "warning"
                                      ? "font-semibold text-[var(--accent-error)]"
                                      : "font-semibold text-[var(--accent-danger)]"
                                  }
                                >
                                  {d.code}
                                </span>
                                <span className="text-[var(--ink-muted)] tabular-nums">
                                  line {d.line}:{d.col}
                                </span>
                              </div>
                              <p className="m-0 text-[13px] text-[var(--ink-primary)]">{d.message}</p>
                              {d.hint && (
                                <p className="m-0 text-[12px] text-[var(--ink-muted)]">{d.hint}</p>
                              )}
                            </div>
                          </button>

                          {((d.fixes && d.fixes.length > 0) || (d.edits && d.edits.length > 0)) && (
                            <button
                              type="button"
                              onClick={() => applyDiagnosticFix(d)}
                              className="shrink-0 inline-flex items-center gap-1 rounded-md border border-[var(--accent-pure-border)] bg-[var(--accent-pure-bg)] px-2 py-1 font-mono text-[11px] font-medium text-[var(--accent-pure)] hover:bg-[var(--accent-pure-solid)] hover:text-[var(--accent-pure-on-solid)] cursor-pointer"
                            >
                              <Wrench className="h-3 w-3" aria-hidden="true" />
                              Apply Fix
                            </button>
                          )}
                        </div>
                      </li>
                    ))}
                  </ul>
                )}
              </TabsPanel>
            </div>
          </Tabs>
        </div>
      </div>
    </div>
  );
}
