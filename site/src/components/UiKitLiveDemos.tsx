import * as React from "react";
import {
  AlertTriangle,
  AlignCenter,
  AlignLeft,
  ArrowLeft,
  ArrowRight,
  Bold,
  Calendar as CalendarIcon,
  Check,
  ChevronDown,
  ChevronLeft,
  ChevronRight,
  Code2,
  Copy,
  Eye,
  EyeOff,
  FileCode2,
  Folder,
  FolderOpen,
  GripVertical,
  Info,
  Italic,
  Layers,
  Loader2,
  Minus,
  Moon,
  Plus,
  RefreshCw,
  Search,
  ShieldCheck,
  Sliders,
  Sparkles,
  Star,
  Terminal,
  Trash2,
  Upload,
  X,
} from "lucide-react";

export interface AgentSnapshotNode {
  ref: string;
  component: string;
  label: string;
  role: string;
  value: string;
  state: Record<string, string>;
  disabled: boolean;
  sensitive: boolean;
  actions: string[];
  src: string;
}

export interface DemoProps {
  onSnapshot: (nodes: AgentSnapshotNode[]) => void;
}

// ============================================================================
// Shared restrained Vercel/Linear UI style tokens (dark & light safe)
// ============================================================================
const BTN_BASE =
  "inline-flex items-center justify-center gap-1.5 rounded-lg border border-[var(--border-hairline)] bg-[var(--bg-surface)] px-3 py-1.5 text-[12.5px] font-medium text-[var(--ink-primary)] shadow-[var(--shadow-card)] transition-all hover:border-[var(--border-strong)] hover:bg-[var(--bg-hover)] disabled:opacity-45 disabled:cursor-not-allowed cursor-pointer select-none";

const BTN_SOLID =
  "inline-flex items-center justify-center gap-1.5 rounded-lg border border-transparent bg-[var(--ink-primary)] px-3 py-1.5 text-[12.5px] font-medium text-[var(--bg-canvas)] transition-opacity hover:opacity-90 disabled:opacity-45 disabled:cursor-not-allowed cursor-pointer select-none";

const BTN_DANGER =
  "inline-flex items-center justify-center gap-1.5 rounded-lg border border-[var(--accent-danger-border)] bg-[var(--accent-danger-bg)] px-3 py-1.5 text-[12.5px] font-medium text-[var(--accent-danger)] transition-colors hover:bg-[var(--accent-danger)] hover:text-[var(--bg-canvas)] cursor-pointer select-none";

const INPUT_BASE =
  "h-9 w-full rounded-lg border border-[var(--border-hairline)] bg-[var(--bg-surface)] px-3 text-[13px] text-[var(--ink-primary)] placeholder:text-[var(--ink-muted)] transition-colors focus:border-[var(--border-strong)] focus:outline-none";

const PILL_BTN = (active: boolean) =>
  `inline-flex items-center gap-1 rounded-md border px-2 py-1 text-[11.5px] font-medium transition-colors cursor-pointer select-none ${
    active
      ? "border-[var(--border-strong)] bg-[var(--bg-active)] text-[var(--ink-primary)]"
      : "border-[var(--border-hairline)] bg-[var(--bg-surface)] text-[var(--ink-muted)] hover:text-[var(--ink-primary)]"
  }`;

function useEmitSnapshot(
  onSnapshot: (nodes: AgentSnapshotNode[]) => void,
  nodes: AgentSnapshotNode[]
) {
  const key = JSON.stringify(nodes);
  React.useEffect(() => {
    onSnapshot(nodes);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [key, onSnapshot]);
}

// ============================================================================
// 1. CONTROLS (10)
// ============================================================================

function ButtonDemo({ onSnapshot }: DemoProps) {
  const [clicks, setClicks] = React.useState(0);
  const [loading, setLoading] = React.useState(false);
  const [disabled, setDisabled] = React.useState(false);
  const [focusableDisabled, setFocusableDisabled] = React.useState(true);

  const isInert = disabled || loading;

  useEmitSnapshot(onSnapshot, [
    {
      ref: "deploy-btn",
      component: "button",
      label: "Deploy production",
      role: "button",
      value: String(clicks),
      state: {
        presses: String(clicks),
        loading: String(loading),
        focusableWhenDisabled: String(focusableDisabled),
      },
      disabled: isInert,
      sensitive: false,
      actions: ["press"],
      src: "exp/ui/kit/button#deploy-btn",
    },
  ]);

  return (
    <div className="flex flex-col items-center gap-4 w-full max-w-sm">
      <button
        type="button"
        disabled={isInert && !focusableDisabled}
        aria-disabled={isInert ? "true" : undefined}
        aria-busy={loading ? "true" : undefined}
        onClick={() => {
          if (isInert) return;
          setClicks((c) => c + 1);
        }}
        className={`${BTN_SOLID} min-w-[152px] h-9 ${isInert ? "opacity-50 cursor-not-allowed" : ""}`}
      >
        {loading ? (
          <>
            <Loader2 className="h-3.5 w-3.5 animate-spin" />
            Deploying…
          </>
        ) : (
          <>Deploy{clicks > 0 ? ` (${clicks})` : ""}</>
        )}
      </button>

      <div className="flex flex-wrap items-center justify-center gap-2">
        <button type="button" onClick={() => setLoading((v) => !v)} className={PILL_BTN(loading)}>
          loading: {String(loading)}
        </button>
        <button type="button" onClick={() => setDisabled((v) => !v)} className={PILL_BTN(disabled)}>
          disabled: {String(disabled)}
        </button>
        <button
          type="button"
          onClick={() => setFocusableDisabled((v) => !v)}
          className={PILL_BTN(focusableDisabled)}
        >
          focusableWhenDisabled: {String(focusableDisabled)}
        </button>
      </div>
    </div>
  );
}

function ToggleDemo({ onSnapshot }: DemoProps) {
  const [mode, setMode] = React.useState<"multiple" | "single">("multiple");
  const [pressed, setPressed] = React.useState<string[]>(["bold"]);
  const btnRefs = React.useRef<Array<HTMLButtonElement | null>>([]);
  const items = [
    { id: "bold", label: "Bold", icon: Bold },
    { id: "italic", label: "Italic", icon: Italic },
    { id: "code", label: "Code", icon: Code2 },
  ];

  const toggleItem = (id: string) => {
    setPressed((prev) => {
      if (mode === "single") return prev.includes(id) ? [] : [id];
      return prev.includes(id) ? prev.filter((x) => x !== id) : [...prev, id];
    });
  };

  useEmitSnapshot(onSnapshot, [
    {
      ref: "fmt-group",
      component: "toggle",
      label: "Formatting",
      role: "group",
      value: pressed.join(","),
      state: { mode, pressed: pressed.join(",") || "none" },
      disabled: false,
      sensitive: false,
      actions: ["toggle", "setPressed"],
      src: "exp/ui/kit/toggle#fmt-group",
    },
  ]);

  return (
    <div className="flex flex-col items-center gap-4">
      <div
        role="group"
        aria-label="Formatting"
        className="inline-flex items-center gap-1 rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] p-1 shadow-[var(--shadow-card)]"
      >
        {items.map((item, idx) => {
          const active = pressed.includes(item.id);
          const Icon = item.icon;
          return (
            <button
              key={item.id}
              ref={(el) => {
                btnRefs.current[idx] = el;
              }}
              type="button"
              aria-pressed={active}
              aria-label={item.label}
              onClick={() => toggleItem(item.id)}
              onKeyDown={(e) => {
                if (e.key === "ArrowRight") {
                  e.preventDefault();
                  btnRefs.current[(idx + 1) % items.length]?.focus();
                } else if (e.key === "ArrowLeft") {
                  e.preventDefault();
                  btnRefs.current[(idx - 1 + items.length) % items.length]?.focus();
                }
              }}
              className={`inline-flex h-8 items-center gap-1.5 rounded-lg px-3 text-[12.5px] font-medium transition-colors cursor-pointer ${
                active
                  ? "bg-[var(--bg-active)] text-[var(--ink-primary)] border border-[var(--border-strong)]"
                  : "text-[var(--ink-muted)] border border-transparent hover:bg-[var(--bg-hover)] hover:text-[var(--ink-primary)]"
              }`}
            >
              <Icon className="h-3.5 w-3.5" />
              <span>{item.label}</span>
            </button>
          );
        })}
      </div>

      <div className="flex items-center gap-2">
        <button
          type="button"
          onClick={() => {
            setMode("multiple");
          }}
          className={PILL_BTN(mode === "multiple")}
        >
          Multiple
        </button>
        <button
          type="button"
          onClick={() => {
            setMode("single");
            setPressed((p) => (p.length > 0 ? [p[0]] : []));
          }}
          className={PILL_BTN(mode === "single")}
        >
          Single
        </button>
      </div>
    </div>
  );
}

function CheckboxDemo({ onSnapshot }: DemoProps) {
  const options = [
    { id: "deploys", label: "Deployment status" },
    { id: "errors", label: "Runtime errors & alerts" },
    { id: "weekly", label: "Weekly usage digest" },
  ];
  const [selected, setSelected] = React.useState<string[]>(["deploys", "errors"]);
  const allChecked = selected.length === options.length;
  const indeterminate = selected.length > 0 && !allChecked;

  const toggleAll = () => {
    setSelected(allChecked ? [] : options.map((o) => o.id));
  };

  const toggleOne = (id: string) => {
    setSelected((prev) => (prev.includes(id) ? prev.filter((x) => x !== id) : [...prev, id]));
  };

  useEmitSnapshot(onSnapshot, [
    {
      ref: "select-all",
      component: "checkbox",
      label: "Select all channels",
      role: "checkbox",
      value: allChecked ? "checked" : indeterminate ? "indeterminate" : "unchecked",
      state: {
        checked: allChecked ? "true" : indeterminate ? "mixed" : "false",
        values: selected.join(","),
      },
      disabled: false,
      sensitive: false,
      actions: ["toggle", "selectAll", "clear", "setValues"],
      src: "exp/ui/kit/checkbox#select-all",
    },
  ]);

  return (
    <div className="w-full max-w-[280px] rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] p-3.5 shadow-[var(--shadow-card)] space-y-2.5">
      <button
        type="button"
        role="checkbox"
        aria-checked={indeterminate ? "mixed" : allChecked}
        onClick={toggleAll}
        className="flex w-full items-center gap-2.5 border-b border-[var(--border-hairline)] pb-2.5 text-left cursor-pointer"
      >
        <span
          className={`flex h-4 w-4 shrink-0 items-center justify-center rounded border transition-colors ${
            allChecked || indeterminate
              ? "border-[var(--ink-primary)] bg-[var(--ink-primary)] text-[var(--bg-canvas)]"
              : "border-[var(--border-strong)] bg-[var(--bg-canvas)]"
          }`}
        >
          {allChecked ? (
            <Check className="h-3 w-3 stroke-[2.5]" />
          ) : indeterminate ? (
            <Minus className="h-3 w-3 stroke-[2.5]" />
          ) : null}
        </span>
        <span className="text-[13px] font-medium text-[var(--ink-primary)]">
          All notification channels
        </span>
        <span className="ml-auto font-mono text-[10.5px] text-[var(--ink-muted)]">
          {selected.length}/{options.length}
        </span>
      </button>

      <div className="space-y-1.5 pl-1">
        {options.map((opt) => {
          const checked = selected.includes(opt.id);
          return (
            <button
              key={opt.id}
              type="button"
              role="checkbox"
              aria-checked={checked}
              onClick={() => toggleOne(opt.id)}
              className="flex w-full items-center gap-2.5 rounded-md py-1 text-left transition-colors hover:text-[var(--ink-primary)] cursor-pointer"
            >
              <span
                className={`flex h-4 w-4 shrink-0 items-center justify-center rounded border transition-colors ${
                  checked
                    ? "border-[var(--accent-pure)] bg-[var(--accent-pure)] text-[var(--accent-pure-on-solid)]"
                    : "border-[var(--border-strong)] bg-[var(--bg-canvas)]"
                }`}
              >
                {checked && <Check className="h-3 w-3 stroke-[2.5]" />}
              </span>
              <span className="text-[12.5px] text-[var(--ink-secondary)]">{opt.label}</span>
            </button>
          );
        })}
      </div>
    </div>
  );
}

function SwitchDemo({ onSnapshot }: DemoProps) {
  const [checked, setChecked] = React.useState(true);
  const [disabled, setDisabled] = React.useState(false);

  useEmitSnapshot(onSnapshot, [
    {
      ref: "auto-failover",
      component: "switch",
      label: "Automatic failover",
      role: "switch",
      value: String(checked),
      state: { checked: String(checked) },
      disabled,
      sensitive: false,
      actions: ["toggle", "setChecked"],
      src: "exp/ui/kit/switch#auto-failover",
    },
  ]);

  return (
    <div className="flex flex-col items-center gap-4 w-full max-w-[300px]">
      <div className="flex w-full items-center justify-between gap-4 rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] px-4 py-3 shadow-[var(--shadow-card)]">
        <div className="min-w-0">
          <div className="text-[13px] font-medium text-[var(--ink-primary)]">Automatic failover</div>
          <div className="text-[11.5px] text-[var(--ink-muted)]">
            {checked ? "Active across 34 edge POPs" : "Paused — manual promotion only"}
          </div>
        </div>
        <button
          type="button"
          role="switch"
          aria-checked={checked}
          aria-label="Automatic failover"
          disabled={disabled}
          onClick={() => setChecked((v) => !v)}
          className={`relative inline-flex h-6 w-11 shrink-0 items-center rounded-full border transition-colors cursor-pointer disabled:opacity-45 disabled:cursor-not-allowed ${
            checked
              ? "border-[var(--accent-pure-border)] bg-[var(--accent-pure-solid)]"
              : "border-[var(--border-strong)] bg-[var(--bg-subtle)]"
          }`}
        >
          <span
            className={`inline-block h-4 w-4 rounded-full bg-[var(--bg-canvas)] shadow transition-transform ${
              checked ? "translate-x-5" : "translate-x-1"
            }`}
          />
        </button>
      </div>
      <button type="button" onClick={() => setDisabled((d) => !d)} className={PILL_BTN(disabled)}>
        disabled: {String(disabled)}
      </button>
    </div>
  );
}

function RadioDemo({ onSnapshot }: DemoProps) {
  const options = [
    { value: "web", label: "Web DOM", note: "1.026x Vanilla GeoMean" },
    { value: "ssr", label: "Request-isolated SSR", note: "1.64M pages/sec" },
    { value: "aether", label: "Native C99 Aether", note: "Zero JS/DOM strings" },
    { value: "wasi", label: "WASI Preview 3", note: "Disabled in demo", disabled: true },
  ];
  const [value, setValue] = React.useState("web");
  const refs = React.useRef<Array<HTMLButtonElement | null>>([]);
  const enabledIdx = options.map((o, i) => (o.disabled ? -1 : i)).filter((i) => i >= 0);

  useEmitSnapshot(onSnapshot, [
    {
      ref: "deploy-target",
      component: "radio-group",
      label: "Compilation target",
      role: "radiogroup",
      value,
      state: { value },
      disabled: false,
      sensitive: false,
      actions: ["setValue"],
      src: "exp/ui/kit/radio#deploy-target",
    },
  ]);

  const move = (curIdx: number, dir: 1 | -1) => {
    const pos = enabledIdx.indexOf(curIdx);
    const nextIdx = enabledIdx[(pos + dir + enabledIdx.length) % enabledIdx.length];
    setValue(options[nextIdx].value);
    refs.current[nextIdx]?.focus();
  };

  return (
    <div
      role="radiogroup"
      aria-label="Compilation target"
      className="w-full max-w-[300px] space-y-1.5"
    >
      {options.map((opt, idx) => {
        const checked = value === opt.value;
        return (
          <button
            key={opt.value}
            ref={(el) => {
              refs.current[idx] = el;
            }}
            type="button"
            role="radio"
            aria-checked={checked}
            disabled={opt.disabled}
            tabIndex={checked ? 0 : -1}
            onClick={() => !opt.disabled && setValue(opt.value)}
            onKeyDown={(e) => {
              if (e.key === "ArrowDown" || e.key === "ArrowRight") {
                e.preventDefault();
                move(idx, 1);
              } else if (e.key === "ArrowUp" || e.key === "ArrowLeft") {
                e.preventDefault();
                move(idx, -1);
              }
            }}
            className={`flex w-full items-center gap-3 rounded-xl border px-3.5 py-2.5 text-left transition-colors cursor-pointer disabled:opacity-45 disabled:cursor-not-allowed ${
              checked
                ? "border-[var(--border-strong)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)]"
                : "border-[var(--border-hairline)] bg-[var(--bg-canvas)] hover:bg-[var(--bg-hover)]"
            }`}
          >
            <span
              className={`flex h-4 w-4 shrink-0 items-center justify-center rounded-full border ${
                checked ? "border-[var(--accent-pure)]" : "border-[var(--border-strong)]"
              }`}
            >
              {checked && <span className="h-2 w-2 rounded-full bg-[var(--accent-pure)]" />}
            </span>
            <div className="min-w-0 flex-1">
              <div className="text-[12.5px] font-medium text-[var(--ink-primary)]">{opt.label}</div>
              <div className="font-mono text-[11px] text-[var(--ink-muted)]">{opt.note}</div>
            </div>
          </button>
        );
      })}
    </div>
  );
}

function SegmentedControlDemo({ onSnapshot }: DemoProps) {
  const options = [
    { value: "day", label: "Day", stat: "14,280 requests · 1.2ms p95" },
    { value: "week", label: "Week", stat: "118,940 requests · 1.4ms p95" },
    { value: "month", label: "Month", stat: "512,400 requests · 1.5ms p95" },
  ];
  const [value, setValue] = React.useState("week");
  const idx = options.findIndex((o) => o.value === value);
  const refs = React.useRef<Array<HTMLButtonElement | null>>([]);

  useEmitSnapshot(onSnapshot, [
    {
      ref: "metrics-range",
      component: "segmented_control",
      label: "Time range",
      role: "radiogroup",
      value,
      state: { value },
      disabled: false,
      sensitive: false,
      actions: ["setValue"],
      src: "exp/ui/kit/segmented_control#metrics-range",
    },
  ]);

  return (
    <div className="flex flex-col items-center gap-3">
      <div
        role="radiogroup"
        aria-label="Time range"
        className="relative grid grid-cols-3 rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-subtle)] p-1 w-[240px]"
      >
        <span
          aria-hidden="true"
          className="pointer-events-none absolute top-1 bottom-1 left-1 w-[calc((100%-8px)/3)] rounded-lg border border-[var(--border-hairline)] bg-[var(--bg-raised)] shadow-[var(--shadow-card)] transition-transform duration-200 ease-out"
          style={{ transform: `translateX(${idx * 100}%)` }}
        />
        {options.map((opt, i) => {
          const active = opt.value === value;
          return (
            <button
              key={opt.value}
              ref={(el) => {
                refs.current[i] = el;
              }}
              type="button"
              role="radio"
              aria-checked={active}
              tabIndex={active ? 0 : -1}
              onClick={() => setValue(opt.value)}
              onKeyDown={(e) => {
                if (e.key === "ArrowRight") {
                  e.preventDefault();
                  const next = (i + 1) % options.length;
                  setValue(options[next].value);
                  refs.current[next]?.focus();
                } else if (e.key === "ArrowLeft") {
                  e.preventDefault();
                  const next = (i - 1 + options.length) % options.length;
                  setValue(options[next].value);
                  refs.current[next]?.focus();
                }
              }}
              className={`relative z-10 py-1.5 text-[12.5px] font-medium transition-colors cursor-pointer ${
                active ? "text-[var(--ink-primary)]" : "text-[var(--ink-muted)] hover:text-[var(--ink-primary)]"
              }`}
            >
              {opt.label}
            </button>
          );
        })}
      </div>
      <div className="font-mono text-[11.5px] text-[var(--ink-secondary)]">
        {options[idx]?.stat}
      </div>
    </div>
  );
}

function SliderDemo({ onSnapshot }: DemoProps) {
  const [range, setRange] = React.useState<[number, number]>([20, 75]);
  const trackRef = React.useRef<HTMLDivElement>(null);
  const draggingRef = React.useRef<0 | 1 | null>(null);

  const clampStep = (v: number) => Math.max(0, Math.min(100, Math.round(v / 5) * 5));

  const updateThumb = React.useCallback((index: 0 | 1, raw: number) => {
    const val = clampStep(raw);
    setRange(([lo, hi]) => (index === 0 ? [Math.min(val, hi - 5), hi] : [lo, Math.max(val, lo + 5)]));
  }, []);

  const handlePointer = (clientX: number, thumb: 0 | 1) => {
    const rect = trackRef.current?.getBoundingClientRect();
    if (!rect || rect.width === 0) return;
    const pct = ((clientX - rect.left) / rect.width) * 100;
    updateThumb(thumb, pct);
  };

  useEmitSnapshot(onSnapshot, [
    {
      ref: "worker-bounds",
      component: "slider",
      label: "Worker concurrency range",
      role: "slider",
      value: `${range[0]}..${range[1]}`,
      state: { min: "0", max: "100", thumb0: String(range[0]), thumb1: String(range[1]) },
      disabled: false,
      sensitive: false,
      actions: ["setValue"],
      src: "exp/ui/kit/slider#worker-bounds",
    },
  ]);

  return (
    <div className="w-full max-w-[320px] space-y-3">
      <div className="flex items-center justify-between text-[12.5px]">
        <span className="font-medium text-[var(--ink-primary)]">Worker concurrency</span>
        <span className="font-mono text-[12px] tabular-nums text-[var(--accent-pure)]">
          {range[0]} – {range[1]} isolates
        </span>
      </div>

      <div
        ref={trackRef}
        onPointerMove={(e) => {
          if (draggingRef.current !== null) handlePointer(e.clientX, draggingRef.current);
        }}
        onPointerUp={() => {
          draggingRef.current = null;
        }}
        onPointerCancel={() => {
          draggingRef.current = null;
        }}
        onClick={(e) => {
          const rect = trackRef.current?.getBoundingClientRect();
          if (!rect) return;
          const pct = ((e.clientX - rect.left) / rect.width) * 100;
          const closest: 0 | 1 = Math.abs(pct - range[0]) <= Math.abs(pct - range[1]) ? 0 : 1;
          updateThumb(closest, pct);
        }}
        className="relative flex h-6 items-center cursor-pointer touch-none"
      >
        <div className="h-1.5 w-full rounded-full bg-[var(--bg-active)]" />
        <div
          className="absolute h-1.5 rounded-full bg-[var(--accent-pure)]"
          style={{ left: `${range[0]}%`, width: `${range[1] - range[0]}%` }}
        />
        {([0, 1] as const).map((idx) => (
          <button
            key={idx}
            type="button"
            role="slider"
            aria-label={idx === 0 ? "Minimum workers" : "Maximum workers"}
            aria-valuemin={0}
            aria-valuemax={100}
            aria-valuenow={range[idx]}
            onPointerDown={(e) => {
              e.stopPropagation();
              (e.currentTarget as HTMLElement).setPointerCapture(e.pointerId);
              draggingRef.current = idx;
            }}
            onKeyDown={(e) => {
              const delta =
                e.key === "ArrowRight" || e.key === "ArrowUp"
                  ? 5
                  : e.key === "ArrowLeft" || e.key === "ArrowDown"
                    ? -5
                    : e.key === "PageUp"
                      ? 20
                      : e.key === "PageDown"
                        ? -20
                        : e.key === "Home"
                          ? -100
                          : e.key === "End"
                            ? 100
                            : 0;
              if (delta !== 0) {
                e.preventDefault();
                updateThumb(idx, range[idx] + delta);
              }
            }}
            style={{ left: `${range[idx]}%` }}
            className="absolute -ml-2.5 flex h-5 w-5 items-center justify-center rounded-full border-2 border-[var(--accent-pure)] bg-[var(--bg-canvas)] shadow-md transition-transform hover:scale-110 cursor-grab active:cursor-grabbing"
          />
        ))}
      </div>
    </div>
  );
}

function RatingDemo({ onSnapshot }: DemoProps) {
  const [value, setValue] = React.useState(4.5);
  const [hover, setHover] = React.useState<number | null>(null);
  const shown = hover ?? value;

  useEmitSnapshot(onSnapshot, [
    {
      ref: "release-rating",
      component: "rating",
      label: "Compiler ergonomics",
      role: "slider",
      value: String(value),
      state: { value: String(value), max: "5", allowHalf: "true" },
      disabled: false,
      sensitive: false,
      actions: ["setValue", "clear"],
      src: "exp/ui/kit/rating#release-rating",
    },
  ]);

  return (
    <div className="flex flex-col items-center gap-3">
      <div
        role="slider"
        tabIndex={0}
        aria-label="Compiler ergonomics"
        aria-valuemin={0}
        aria-valuemax={5}
        aria-valuenow={value}
        onMouseLeave={() => setHover(null)}
        onKeyDown={(e) => {
          if (e.key === "ArrowRight" || e.key === "ArrowUp") {
            e.preventDefault();
            setValue((v) => Math.min(5, v + 0.5));
          } else if (e.key === "ArrowLeft" || e.key === "ArrowDown") {
            e.preventDefault();
            setValue((v) => Math.max(0, v - 0.5));
          } else if (e.key === "Home") {
            e.preventDefault();
            setValue(0);
          } else if (e.key === "End") {
            e.preventDefault();
            setValue(5);
          }
        }}
        className="inline-flex items-center gap-1 rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] px-3.5 py-2.5 shadow-[var(--shadow-card)]"
      >
        {[1, 2, 3, 4, 5].map((star) => {
          const fillPct = shown >= star ? 100 : shown >= star - 0.5 ? 50 : 0;
          return (
            <button
              key={star}
              type="button"
              tabIndex={-1}
              aria-label={`Rate ${star} stars`}
              onMouseMove={(e) => {
                const rect = e.currentTarget.getBoundingClientRect();
                const isHalf = e.clientX - rect.left < rect.width / 2;
                setHover(isHalf ? star - 0.5 : star);
              }}
              onClick={() => {
                const next = hover ?? star;
                setValue((prev) => (prev === next ? 0 : next));
              }}
              className="relative h-6 w-6 cursor-pointer transition-transform hover:scale-110"
            >
              <Star className="h-6 w-6 text-[var(--border-strong)]" />
              {fillPct > 0 && (
                <span
                  className="pointer-events-none absolute inset-0 overflow-hidden"
                  style={{ width: `${fillPct}%` }}
                >
                  <Star className="h-6 w-6 fill-[var(--accent-error)] text-[var(--accent-error)]" />
                </span>
              )}
            </button>
          );
        })}
      </div>
      <div className="flex items-center gap-2 font-mono text-[11.5px] text-[var(--ink-secondary)]">
        <span>{shown.toFixed(1)} / 5.0</span>
        {value > 0 && (
          <button type="button" onClick={() => setValue(0)} className={PILL_BTN(false)}>
            Clear
          </button>
        )}
      </div>
    </div>
  );
}

function LabelDemo({ onSnapshot }: DemoProps) {
  const [val, setVal] = React.useState("acme-edge");
  const [focused, setFocused] = React.useState(false);

  useEmitSnapshot(onSnapshot, [
    {
      ref: "workspace-slug",
      component: "label",
      label: "Workspace slug",
      role: "textbox",
      value: val,
      state: { htmlFor: "demo-workspace-slug", focused: String(focused), value: val },
      disabled: false,
      sensitive: false,
      actions: [],
      src: "exp/ui/kit/label#workspace-slug",
    },
  ]);

  return (
    <div className="w-full max-w-[290px] space-y-1.5">
      <div className="flex items-center justify-between">
        <label
          htmlFor="demo-workspace-slug"
          className="text-[12.5px] font-medium text-[var(--ink-primary)] cursor-pointer hover:text-[var(--accent-effect)] transition-colors"
        >
          Workspace slug <span className="text-[var(--accent-danger)]">*</span>
        </label>
        <span className="font-mono text-[10.5px] text-[var(--ink-muted)]">
          {focused ? "focused" : "click label"}
        </span>
      </div>
      <input
        id="demo-workspace-slug"
        type="text"
        value={val}
        onFocus={() => setFocused(true)}
        onBlur={() => setFocused(false)}
        onChange={(e) => setVal(e.target.value)}
        className={INPUT_BASE}
      />
    </div>
  );
}

function SeparatorDemo({ onSnapshot }: DemoProps) {
  const [orientation, setOrientation] = React.useState<"horizontal" | "vertical">("horizontal");
  const [decorative, setDecorative] = React.useState(false);

  useEmitSnapshot(onSnapshot, [
    {
      ref: "section-sep",
      component: "separator",
      label: "Section divider",
      role: decorative ? "none" : "separator",
      value: orientation,
      state: {
        orientation,
        decorative: String(decorative),
        role: decorative ? "none" : "separator",
      },
      disabled: false,
      sensitive: false,
      actions: [],
      src: "exp/ui/kit/separator#section-sep",
    },
  ]);

  return (
    <div className="flex flex-col items-center gap-4 w-full max-w-[320px]">
      <div
        className={`flex items-center justify-center gap-3 rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] p-4 w-full shadow-[var(--shadow-card)] ${
          orientation === "horizontal" ? "flex-col" : "flex-row h-16"
        }`}
      >
        <span className="font-mono text-[12px] text-[var(--ink-primary)]">Core Signals</span>
        <div
          role={decorative ? "none" : "separator"}
          aria-orientation={decorative ? undefined : orientation}
          className={
            orientation === "horizontal"
              ? "h-px w-full bg-[var(--border-strong)]"
              : "w-px h-full bg-[var(--border-strong)]"
          }
        />
        <span className="font-mono text-[12px] text-[var(--ink-secondary)]">58 Primitives</span>
      </div>
      <div className="flex items-center gap-2">
        <button
          type="button"
          onClick={() => setOrientation((o) => (o === "horizontal" ? "vertical" : "horizontal"))}
          className={PILL_BTN(true)}
        >
          orientation: {orientation}
        </button>
        <button
          type="button"
          onClick={() => setDecorative((d) => !d)}
          className={PILL_BTN(decorative)}
        >
          decorative: {String(decorative)}
        </button>
      </div>
    </div>
  );
}

// ============================================================================
// 2. OVERLAYS (9)
// ============================================================================

function DialogDemo({ onSnapshot }: DemoProps) {
  const [open, setOpen] = React.useState(false);
  const [lastReason, setLastReason] = React.useState<string>("—");
  const [copied, setCopied] = React.useState(false);
  const triggerRef = React.useRef<HTMLButtonElement>(null);

  const closeWith = React.useCallback((reason: string) => {
    setOpen(false);
    setLastReason(reason);
    window.setTimeout(() => triggerRef.current?.focus(), 0);
  }, []);

  React.useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") {
        e.preventDefault();
        closeWith("escape");
      }
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [open, closeWith]);

  useEmitSnapshot(onSnapshot, [
    {
      ref: "share-dialog",
      component: "dialog",
      label: "Share project",
      role: "dialog",
      value: String(open),
      state: { open: String(open), modal: "true", lastDismissReason: lastReason },
      disabled: false,
      sensitive: false,
      actions: ["open", "close"],
      src: "exp/ui/kit/dialog#share-dialog",
    },
  ]);

  return (
    <div className="relative flex min-h-[250px] w-full flex-col items-center justify-center gap-2.5">
      <button ref={triggerRef} type="button" onClick={() => setOpen(true)} className={BTN_SOLID}>
        Share project
      </button>
      <span className="font-mono text-[11px] text-[var(--ink-muted)]">
        {open ? "status: open (FocusScope active)" : `last dismiss: ${lastReason}`}
      </span>

      {open && (
        <div
          className="absolute inset-0 z-20 flex items-center justify-center rounded-lg bg-black/55 backdrop-blur-[2px] p-4"
          onClick={(e) => {
            if (e.target === e.currentTarget) closeWith("outside-press");
          }}
        >
          <div
            role="dialog"
            aria-modal="true"
            aria-labelledby="dlg-share-title"
            className="w-full max-w-[340px] rounded-xl border border-[var(--border-strong)] bg-[var(--bg-raised)] p-4 shadow-[var(--shadow-popover)] space-y-3"
          >
            <div className="flex items-start justify-between gap-2">
              <div>
                <h3 id="dlg-share-title" className="m-0 text-[14px] font-semibold text-[var(--ink-primary)]">
                  Share project
                </h3>
                <p className="m-0 mt-0.5 text-[12px] text-[var(--ink-secondary)]">
                  Anyone with this link can inspect live edge metrics.
                </p>
              </div>
              <button
                type="button"
                aria-label="Close"
                onClick={() => closeWith("close-button")}
                className="inline-flex h-6 w-6 items-center justify-center rounded-md text-[var(--ink-muted)] hover:bg-[var(--bg-hover)] hover:text-[var(--ink-primary)] cursor-pointer"
              >
                <X className="h-3.5 w-3.5" />
              </button>
            </div>

            <div className="flex items-center gap-1.5">
              <input
                type="text"
                readOnly
                value="https://exp.zeron.sh/p/edge-kv"
                aria-label="Share URL"
                className={`${INPUT_BASE} font-mono text-[12px]`}
              />
              <button
                type="button"
                onClick={() => {
                  setCopied(true);
                  window.setTimeout(() => setCopied(false), 1200);
                }}
                className={`${BTN_BASE} h-9 shrink-0 px-2.5`}
              >
                {copied ? <Check className="h-3.5 w-3.5 text-[var(--accent-pure)]" /> : <Copy className="h-3.5 w-3.5" />}
              </button>
            </div>

            <div className="flex justify-end gap-2 pt-1">
              <button type="button" onClick={() => closeWith("done-button")} className={BTN_SOLID}>
                Done
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}

function AlertDialogDemo({ onSnapshot }: DemoProps) {
  const [open, setOpen] = React.useState(false);
  const [blockedHint, setBlockedHint] = React.useState(false);
  const [outcome, setOutcome] = React.useState("idle");
  const cancelRef = React.useRef<HTMLButtonElement>(null);

  React.useEffect(() => {
    if (open) {
      setBlockedHint(false);
      window.setTimeout(() => cancelRef.current?.focus(), 0);
    }
  }, [open]);

  React.useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") {
        e.preventDefault();
        setOpen(false);
        setOutcome("cancelled (escape)");
      }
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [open]);

  useEmitSnapshot(onSnapshot, [
    {
      ref: "delete-alert",
      component: "alert-dialog",
      label: "Delete edge-kv?",
      role: "alertdialog",
      value: String(open),
      state: { open: String(open), outcome, outsideDismissible: "false" },
      disabled: false,
      sensitive: false,
      actions: ["open", "cancel", "confirm"],
      src: "exp/ui/kit/alert_dialog#delete-alert",
    },
  ]);

  return (
    <div className="relative flex min-h-[250px] w-full flex-col items-center justify-center gap-2.5">
      <button type="button" onClick={() => setOpen(true)} className={BTN_DANGER}>
        <Trash2 className="h-3.5 w-3.5" />
        Delete project
      </button>
      <span className="font-mono text-[11px] text-[var(--ink-muted)]">outcome: {outcome}</span>

      {open && (
        <div
          className="absolute inset-0 z-20 flex items-center justify-center rounded-lg bg-black/60 backdrop-blur-[2px] p-4"
          onClick={(e) => {
            if (e.target === e.currentTarget) {
              setBlockedHint(true);
            }
          }}
        >
          <div
            role="alertdialog"
            aria-modal="true"
            aria-labelledby="adlg-title"
            className={`w-full max-w-[340px] rounded-xl border bg-[var(--bg-raised)] p-4 shadow-[var(--shadow-popover)] space-y-3 transition-transform ${
              blockedHint ? "border-[var(--accent-error)] scale-[1.015]" : "border-[var(--border-strong)]"
            }`}
          >
            <div className="space-y-1">
              <h3 id="adlg-title" className="m-0 text-[14px] font-semibold text-[var(--ink-primary)]">
                Delete edge-kv permanently?
              </h3>
              <p className="m-0 text-[12px] text-[var(--ink-secondary)]">
                Durable Object storage and snapshots cannot be recovered.
              </p>
            </div>
            {blockedHint && (
              <div className="rounded-md border border-[var(--accent-error-border)] bg-[var(--accent-error-bg)] px-2.5 py-1.5 font-mono text-[11px] text-[var(--accent-error)]">
                Outside press blocked — choose Keep or Delete.
              </div>
            )}
            <div className="flex justify-end gap-2 pt-1">
              <button
                ref={cancelRef}
                type="button"
                onClick={() => {
                  setOpen(false);
                  setOutcome("cancelled");
                }}
                className={BTN_BASE}
              >
                Keep project
              </button>
              <button
                type="button"
                onClick={() => {
                  setOpen(false);
                  setOutcome("confirmed");
                }}
                className={BTN_DANGER}
              >
                Delete
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}

function ConfirmDemo({ onSnapshot }: DemoProps) {
  const [pending, setPending] = React.useState(false);
  const [result, setResult] = React.useState<string>("Waiting for confirm() call");

  useEmitSnapshot(onSnapshot, [
    {
      ref: "confirm-host",
      component: "confirm",
      label: "ConfirmService host",
      role: "alertdialog",
      value: pending ? "pending" : result,
      state: { pending: String(pending), lastResult: result },
      disabled: false,
      sensitive: false,
      actions: [],
      src: "exp/ui/kit/confirm#confirm-host",
    },
  ]);

  return (
    <div className="relative flex min-h-[240px] w-full flex-col items-center justify-center gap-3">
      <button type="button" onClick={() => setPending(true)} className={BTN_SOLID}>
        Rotate API keys (await confirm)
      </button>
      <div className="rounded-md border border-[var(--border-hairline)] bg-[var(--bg-surface)] px-3 py-1 font-mono text-[11.5px] text-[var(--ink-secondary)]">
        {result}
      </div>

      {pending && (
        <div className="absolute inset-0 z-20 flex items-center justify-center rounded-lg bg-black/55 backdrop-blur-[2px] p-4">
          <div
            role="alertdialog"
            aria-modal="true"
            className="w-full max-w-[330px] rounded-xl border border-[var(--border-strong)] bg-[var(--bg-raised)] p-4 shadow-[var(--shadow-popover)] space-y-3"
          >
            <div>
              <div className="text-[13.5px] font-semibold text-[var(--ink-primary)]">
                Rotate production keys?
              </div>
              <div className="mt-1 text-[12px] text-[var(--ink-secondary)]">
                Resolves <code className="font-mono">ConfirmResult ! &#123;Async&#125;</code> inline.
              </div>
            </div>
            <div className="flex justify-end gap-2">
              <button
                type="button"
                onClick={() => {
                  setPending(false);
                  setResult("ConfirmResult.Cancelled");
                }}
                className={BTN_BASE}
              >
                Cancel
              </button>
              <button
                type="button"
                onClick={() => {
                  setPending(false);
                  setResult("ConfirmResult.Confirmed");
                }}
                className={BTN_SOLID}
              >
                Rotate keys
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}

function DrawerDemo({ onSnapshot }: DemoProps) {
  const [open, setOpen] = React.useState(false);
  const [snap, setSnap] = React.useState<number>(0.75);

  React.useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") setOpen(false);
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [open]);

  useEmitSnapshot(onSnapshot, [
    {
      ref: "deploy-drawer",
      component: "drawer",
      label: "Release v2.14.0",
      role: "dialog",
      value: String(open),
      state: { open: String(open), edge: "bottom", snapPoint: String(snap) },
      disabled: false,
      sensitive: false,
      actions: ["open", "close", "snapTo"],
      src: "exp/ui/kit/drawer#deploy-drawer",
    },
  ]);

  return (
    <div className="relative flex min-h-[280px] w-full flex-col items-center justify-center gap-2.5 overflow-hidden rounded-lg">
      <button type="button" onClick={() => setOpen(true)} className={BTN_SOLID}>
        Open bottom drawer
      </button>
      <span className="font-mono text-[11px] text-[var(--ink-muted)]">
        snapPoints: [40%, 75%, 100%] · active: {Math.round(snap * 100)}%
      </span>

      {open && (
        <div
          className="absolute inset-0 z-20 flex items-end bg-black/50 backdrop-blur-[2px]"
          onClick={(e) => {
            if (e.target === e.currentTarget) setOpen(false);
          }}
        >
          <div
            role="dialog"
            aria-modal="true"
            style={{ height: `${Math.round(snap * 100)}%` }}
            className="flex w-full flex-col rounded-t-2xl border-t border-[var(--border-strong)] bg-[var(--bg-raised)] px-4 pb-4 pt-2.5 shadow-[var(--shadow-popover)] transition-[height] duration-200"
          >
            <div className="mx-auto mb-3 h-1 w-10 rounded-full bg-[var(--border-strong)]" />
            <div className="flex items-center justify-between gap-2">
              <span className="text-[13.5px] font-semibold text-[var(--ink-primary)]">
                Release v2.14.0
              </span>
              <div className="flex items-center gap-1">
                {[0.4, 0.75, 1.0].map((sp) => (
                  <button
                    key={sp}
                    type="button"
                    onClick={() => setSnap(sp)}
                    className={PILL_BTN(snap === sp)}
                  >
                    {Math.round(sp * 100)}%
                  </button>
                ))}
                <button
                  type="button"
                  aria-label="Close drawer"
                  onClick={() => setOpen(false)}
                  className="ml-1 inline-flex h-6 w-6 items-center justify-center rounded-md text-[var(--ink-muted)] hover:bg-[var(--bg-hover)] cursor-pointer"
                >
                  <X className="h-3.5 w-3.5" />
                </button>
              </div>
            </div>
            <p className="m-0 mt-2 text-[12px] text-[var(--ink-secondary)]">
              34 edge POPs verified · 0 unhandled effects · C99 Aether binary 48 KB.
            </p>
          </div>
        </div>
      )}
    </div>
  );
}

function PopoverDemo({ onSnapshot }: DemoProps) {
  const [rows, setRows] = React.useState([
    { id: "api-gw", path: "/api/v2/orders" },
    { id: "edge-kv", path: "/kv/sessions" },
  ]);
  const [activeId, setActiveId] = React.useState<string | null>(null);
  const [draft, setDraft] = React.useState("");

  const openFor = (row: { id: string; path: string }) => {
    setActiveId(row.id);
    setDraft(row.path);
  };

  React.useEffect(() => {
    if (!activeId) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") setActiveId(null);
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [activeId]);

  useEmitSnapshot(onSnapshot, [
    {
      ref: "row-pop",
      component: "popover",
      label: "Edit route details",
      role: "dialog",
      value: String(activeId !== null),
      state: { open: String(activeId !== null), payload: activeId ?? "none" },
      disabled: false,
      sensitive: false,
      actions: ["open", "close"],
      src: "exp/ui/kit/popover#row-pop",
    },
  ]);

  return (
    <div className="w-full max-w-[340px] space-y-2">
      {rows.map((row) => {
        const isOpen = activeId === row.id;
        return (
          <div
            key={row.id}
            className="relative flex items-center justify-between rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] px-3.5 py-2.5 shadow-[var(--shadow-card)]"
          >
            <div>
              <div className="font-mono text-[12px] font-medium text-[var(--ink-primary)]">{row.id}</div>
              <div className="font-mono text-[11px] text-[var(--ink-muted)]">{row.path}</div>
            </div>
            <button
              type="button"
              aria-expanded={isOpen}
              onClick={() => (isOpen ? setActiveId(null) : openFor(row))}
              className={BTN_BASE}
            >
              Edit details
            </button>

            {isOpen && (
              <div
                role="dialog"
                className="absolute right-0 top-[calc(100%+6px)] z-30 w-[250px] rounded-xl border border-[var(--border-strong)] bg-[var(--bg-raised)] p-3 shadow-[var(--shadow-popover)] space-y-2.5"
              >
                <div className="flex items-center justify-between">
                  <span className="font-mono text-[11.5px] font-semibold text-[var(--ink-primary)]">
                    {row.id}
                  </span>
                  <button
                    type="button"
                    aria-label="Close popover"
                    onClick={() => setActiveId(null)}
                    className="text-[var(--ink-muted)] hover:text-[var(--ink-primary)] cursor-pointer"
                  >
                    <X className="h-3.5 w-3.5" />
                  </button>
                </div>
                <input
                  type="text"
                  value={draft}
                  onChange={(e) => setDraft(e.target.value)}
                  aria-label="Route path"
                  className={`${INPUT_BASE} h-8 font-mono text-[12px]`}
                />
                <div className="flex justify-end gap-1.5">
                  <button
                    type="button"
                    onClick={() => {
                      setRows((rs) => rs.map((r) => (r.id === row.id ? { ...r, path: draft } : r)));
                      setActiveId(null);
                    }}
                    className={`${BTN_SOLID} py-1 text-[11.5px]`}
                  >
                    Save
                  </button>
                </div>
              </div>
            )}
          </div>
        );
      })}
    </div>
  );
}

function TooltipDemo({ onSnapshot }: DemoProps) {
  const [active, setActive] = React.useState<string | null>(null);
  const [warm, setWarm] = React.useState(false);
  const timerRef = React.useRef<number | null>(null);

  const items = [
    { id: "run", label: "Run check (⌘↵)", icon: Terminal },
    { id: "fmt", label: "Format buffer", icon: Sparkles },
    { id: "copy", label: "Copy permalink", icon: Copy },
  ];

  const openTip = (id: string, instant: boolean) => {
    if (timerRef.current) window.clearTimeout(timerRef.current);
    if (instant || warm) {
      setActive(id);
      setWarm(true);
    } else {
      timerRef.current = window.setTimeout(() => {
        setActive(id);
        setWarm(true);
      }, 260);
    }
  };

  const closeTip = () => {
    if (timerRef.current) window.clearTimeout(timerRef.current);
    setActive(null);
    timerRef.current = window.setTimeout(() => setWarm(false), 380);
  };

  useEmitSnapshot(onSnapshot, [
    {
      ref: "tt-group",
      component: "tooltip",
      label: "Editor toolbar tooltips",
      role: "tooltip",
      value: active ?? "closed",
      state: { open: String(active !== null), activeTrigger: active ?? "none", warmSkip: String(warm) },
      disabled: false,
      sensitive: false,
      actions: ["open", "close"],
      src: "exp/ui/kit/tooltip#tt-group",
    },
  ]);

  return (
    <div className="flex flex-col items-center gap-3">
      <div className="inline-flex items-center gap-1 rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] p-1.5 shadow-[var(--shadow-card)]">
        {items.map((item) => {
          const Icon = item.icon;
          const isOpen = active === item.id;
          return (
            <div key={item.id} className="relative">
              <button
                type="button"
                aria-label={item.label}
                onMouseEnter={() => openTip(item.id, false)}
                onMouseLeave={closeTip}
                onFocus={() => openTip(item.id, true)}
                onBlur={closeTip}
                onKeyDown={(e) => {
                  if (e.key === "Escape") setActive(null);
                }}
                className="inline-flex h-8 w-8 items-center justify-center rounded-lg text-[var(--ink-secondary)] transition-colors hover:bg-[var(--bg-hover)] hover:text-[var(--ink-primary)] cursor-pointer"
              >
                <Icon className="h-4 w-4" />
              </button>
              {isOpen && (
                <div
                  role="tooltip"
                  className="pointer-events-none absolute bottom-[calc(100%+8px)] left-1/2 z-30 -translate-x-1/2 whitespace-nowrap rounded-md border border-[var(--border-strong)] bg-[var(--bg-raised)] px-2.5 py-1 text-[11.5px] font-medium text-[var(--ink-primary)] shadow-[var(--shadow-popover)]"
                >
                  {item.label}
                </div>
              )}
            </div>
          );
        })}
      </div>
      <span className="font-mono text-[11px] text-[var(--ink-muted)]">
        {warm ? "TooltipGroupScope: warm (0ms sibling handoff)" : "Hover or focus an icon (260ms open delay)"}
      </span>
    </div>
  );
}

function HoverCardDemo({ onSnapshot }: DemoProps) {
  const [open, setOpen] = React.useState(false);
  const closeTimer = React.useRef<number | null>(null);

  const enter = () => {
    if (closeTimer.current) window.clearTimeout(closeTimer.current);
    setOpen(true);
  };

  const leave = () => {
    closeTimer.current = window.setTimeout(() => setOpen(false), 160);
  };

  useEmitSnapshot(onSnapshot, [
    {
      ref: "author-card",
      component: "hover-card",
      label: "@exp-compiler",
      role: "region",
      value: String(open),
      state: { open: String(open) },
      disabled: false,
      sensitive: false,
      actions: ["open", "close"],
      src: "exp/ui/kit/hover_card#author-card",
    },
  ]);

  return (
    <div className="relative flex flex-col items-center">
      <p className="m-0 text-[13px] text-[var(--ink-secondary)]">
        Maintained by{" "}
        <button
          type="button"
          onMouseEnter={enter}
          onMouseLeave={leave}
          onFocus={enter}
          onBlur={leave}
          onKeyDown={(e) => {
            if (e.key === "Escape") setOpen(false);
          }}
          className="font-mono text-[12.5px] font-semibold text-[var(--accent-effect)] underline decoration-dotted underline-offset-4 cursor-pointer"
        >
          @exp-compiler
        </button>{" "}
        in <code className="font-mono text-[12px]">packages/exp_ui</code>.
      </p>

      {open && (
        <div
          onMouseEnter={enter}
          onMouseLeave={leave}
          className="absolute top-[calc(100%+10px)] z-30 w-[290px] rounded-xl border border-[var(--border-strong)] bg-[var(--bg-raised)] p-3.5 shadow-[var(--shadow-popover)] space-y-2"
        >
          <div className="flex items-center gap-2.5">
            <div className="flex h-8 w-8 items-center justify-center rounded-full border border-[var(--accent-pure-border)] bg-[var(--accent-pure-bg)] font-mono text-[11px] font-bold text-[var(--accent-pure)]">
              EX
            </div>
            <div>
              <div className="text-[13px] font-semibold text-[var(--ink-primary)]">EXP Compiler Team</div>
              <div className="font-mono text-[11px] text-[var(--ink-muted)]">@exp-compiler</div>
            </div>
          </div>
          <p className="m-0 text-[12px] leading-[1.5] text-[var(--ink-secondary)]">
            Zero-abstraction-tax multi-target UI kit compiled across Web, SSR, Headless, and C99 Aether.
          </p>
        </div>
      )}
    </div>
  );
}

function ToastDemo({ onSnapshot }: DemoProps) {
  type ToastEntry = { id: number; level: "success" | "warning" | "error"; title: string; politeness: string };
  const [items, setItems] = React.useState<ToastEntry[]>([]);
  const seqRef = React.useRef(1);

  const push = (level: "success" | "warning" | "error", title: string) => {
    const id = seqRef.current++;
    const politeness = level === "error" ? "assertive" : "polite";
    setItems((prev) => [...prev.slice(-2), { id, level, title, politeness }]);
    window.setTimeout(() => {
      setItems((prev) => prev.filter((t) => t.id !== id));
    }, 3600);
  };

  useEmitSnapshot(onSnapshot, [
    {
      ref: "app-toasts",
      component: "toast",
      label: "Notification queue",
      role: "status",
      value: String(items.length),
      state: {
        visibleCount: String(items.length),
        latest: items[items.length - 1]?.title ?? "none",
      },
      disabled: false,
      sensitive: false,
      actions: [],
      src: "exp/ui/kit/toast#app-toasts",
    },
  ]);

  return (
    <div className="flex w-full max-w-[360px] flex-col items-center gap-3">
      <div className="flex flex-wrap items-center justify-center gap-2">
        <button type="button" onClick={() => push("success", "Deployed build 8f31a (420ms)")} className={BTN_BASE}>
          <Check className="h-3.5 w-3.5 text-[var(--accent-pure)]" />
          Success
        </button>
        <button type="button" onClick={() => push("warning", "Edge cache warming in fra")} className={BTN_BASE}>
          <AlertTriangle className="h-3.5 w-3.5 text-[var(--accent-error)]" />
          Warning
        </button>
        <button type="button" onClick={() => push("error", "SQLite alarm retry failed")} className={BTN_BASE}>
          <Info className="h-3.5 w-3.5 text-[var(--accent-danger)]" />
          Error
        </button>
      </div>

      <div className="w-full space-y-1.5 min-h-[76px]">
        {items.length === 0 ? (
          <div className="rounded-lg border border-dashed border-[var(--border-hairline)] py-5 text-center font-mono text-[11px] text-[var(--ink-muted)]">
            Toast Viewport empty — trigger a notification above
          </div>
        ) : (
          items.map((t) => (
            <div
              key={t.id}
              role={t.level === "error" ? "alert" : "status"}
              className="flex items-center justify-between gap-2 rounded-lg border border-[var(--border-strong)] bg-[var(--bg-raised)] px-3 py-2 text-[12px] shadow-[var(--shadow-card)]"
            >
              <div className="flex items-center gap-2 min-w-0">
                <span
                  className={`h-2 w-2 shrink-0 rounded-full ${
                    t.level === "success"
                      ? "bg-[var(--accent-pure)]"
                      : t.level === "warning"
                        ? "bg-[var(--accent-error)]"
                        : "bg-[var(--accent-danger)]"
                  }`}
                />
                <span className="truncate text-[var(--ink-primary)]">{t.title}</span>
              </div>
              <div className="flex items-center gap-1.5 shrink-0">
                <span className="font-mono text-[10px] text-[var(--ink-muted)]">{t.politeness}</span>
                <button
                  type="button"
                  aria-label="Dismiss toast"
                  onClick={() => setItems((prev) => prev.filter((x) => x.id !== t.id))}
                  className="text-[var(--ink-muted)] hover:text-[var(--ink-primary)] cursor-pointer"
                >
                  <X className="h-3 w-3" />
                </button>
              </div>
            </div>
          ))
        )}
      </div>
    </div>
  );
}

function OverlaysDemo({ onSnapshot }: DemoProps) {
  const [stack, setStack] = React.useState<Array<{ id: string; kind: string }>>([
    { id: "settings-dialog", kind: "dialog" },
  ]);
  const seqRef = React.useRef(2);

  React.useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape" && stack.length > 0) {
        setStack((s) => s.slice(0, -1));
      }
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [stack.length]);

  useEmitSnapshot(onSnapshot, [
    {
      ref: "overlay-host",
      component: "overlays",
      label: "OverlayManager stack",
      role: "region",
      value: String(stack.length),
      state: {
        depth: String(stack.length),
        topmost: stack[stack.length - 1]?.id ?? "none",
      },
      disabled: false,
      sensitive: false,
      actions: [],
      src: "exp/ui/kit/overlays#overlay-host",
    },
  ]);

  return (
    <div className="w-full max-w-[360px] space-y-3">
      <div className="flex flex-wrap items-center justify-center gap-2">
        <button
          type="button"
          onClick={() =>
            setStack((s) => [...s, { id: `dialog-${seqRef.current++}`, kind: "dialog" }])
          }
          className={BTN_BASE}
        >
          <Plus className="h-3.5 w-3.5" />
          Push dialog
        </button>
        <button
          type="button"
          onClick={() =>
            setStack((s) => [...s, { id: `sheet-${seqRef.current++}`, kind: "drawer" }])
          }
          className={BTN_BASE}
        >
          <Layers className="h-3.5 w-3.5" />
          Push sheet
        </button>
        <button
          type="button"
          disabled={stack.length === 0}
          onClick={() => setStack((s) => s.slice(0, -1))}
          className={BTN_BASE}
        >
          Pop topmost
        </button>
      </div>

      <div className="space-y-1.5">
        {stack.length === 0 ? (
          <div className="rounded-lg border border-dashed border-[var(--border-hairline)] py-5 text-center font-mono text-[11px] text-[var(--ink-muted)]">
            OverlayManager stack empty
          </div>
        ) : (
          stack.map((layer, idx) => {
            const top = idx === stack.length - 1;
            return (
              <div
                key={layer.id}
                className={`flex items-center justify-between rounded-lg border px-3 py-2 font-mono text-[11.5px] ${
                  top
                    ? "border-[var(--accent-effect-border)] bg-[var(--accent-effect-bg)] text-[var(--ink-primary)]"
                    : "border-[var(--border-hairline)] bg-[var(--bg-surface)] text-[var(--ink-muted)]"
                }`}
              >
                <span>
                  z[{idx}] {layer.id} ({layer.kind})
                </span>
                {top && (
                  <span className="rounded bg-[var(--bg-canvas)] px-1.5 py-0.5 text-[10px] text-[var(--accent-effect)]">
                    topmost · Esc
                  </span>
                )}
              </div>
            );
          })
        )}
      </div>
    </div>
  );
}

// ============================================================================
// 3. MENUS & SELECTION (8)
// ============================================================================

function MenuDemo({ onSnapshot }: DemoProps) {
  const [open, setOpen] = React.useState(false);
  const [subOpen, setSubOpen] = React.useState(false);
  const [autoFmt, setAutoFmt] = React.useState(true);
  const [target, setTarget] = React.useState("web");
  const [lastAction, setLastAction] = React.useState("none");

  React.useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") {
        setOpen(false);
        setSubOpen(false);
      }
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [open]);

  useEmitSnapshot(onSnapshot, [
    {
      ref: "actions-menu",
      component: "menu",
      label: "Actions",
      role: "menu",
      value: String(open),
      state: { open: String(open), autoFormat: String(autoFmt), target, lastAction },
      disabled: false,
      sensitive: false,
      actions: ["open", "close", "activateItem"],
      src: "exp/ui/kit/menu#actions-menu",
    },
  ]);

  return (
    <div className="relative flex min-h-[240px] flex-col items-center pt-4 gap-2">
      <div className="relative">
        <button
          type="button"
          aria-haspopup="menu"
          aria-expanded={open}
          onClick={() => {
            setOpen((v) => !v);
            setSubOpen(false);
          }}
          className={BTN_BASE}
        >
          Actions
          <ChevronDown className="h-3.5 w-3.5 text-[var(--ink-muted)]" />
        </button>

        {open && (
          <div
            role="menu"
            className="absolute left-1/2 top-[calc(100%+6px)] z-30 w-[215px] -translate-x-1/2 rounded-xl border border-[var(--border-strong)] bg-[var(--bg-raised)] p-1.5 shadow-[var(--shadow-popover)] text-[12.5px]"
          >
            <button
              type="button"
              role="menuitem"
              onClick={() => {
                setLastAction("duplicate");
                setOpen(false);
              }}
              className="flex w-full items-center justify-between rounded-md px-2.5 py-1.5 text-left text-[var(--ink-primary)] hover:bg-[var(--bg-active)] cursor-pointer"
            >
              <span>Duplicate module</span>
              <span className="font-mono text-[10.5px] text-[var(--ink-muted)]">⌘D</span>
            </button>

            <button
              type="button"
              role="menuitemcheckbox"
              aria-checked={autoFmt}
              onClick={() => {
                setAutoFmt((v) => !v);
                setLastAction("toggle-auto-format");
              }}
              className="flex w-full items-center justify-between rounded-md px-2.5 py-1.5 text-left text-[var(--ink-primary)] hover:bg-[var(--bg-active)] cursor-pointer"
            >
              <span>Auto-format on save</span>
              {autoFmt && <Check className="h-3.5 w-3.5 text-[var(--accent-pure)]" />}
            </button>

            <div className="my-1 h-px bg-[var(--border-hairline)]" />
            <div className="px-2.5 py-1 font-mono text-[10px] uppercase tracking-wider text-[var(--ink-muted)]">
              Build Target
            </div>
            {(["web", "ssr", "c99"] as const).map((t) => (
              <button
                key={t}
                type="button"
                role="menuitemradio"
                aria-checked={target === t}
                onClick={() => {
                  setTarget(t);
                  setLastAction(`target:${t}`);
                }}
                className="flex w-full items-center justify-between rounded-md px-2.5 py-1 text-left text-[var(--ink-secondary)] hover:bg-[var(--bg-active)] hover:text-[var(--ink-primary)] cursor-pointer"
              >
                <span className="font-mono text-[12px]">--cfg ui={t}</span>
                {target === t && <span className="h-1.5 w-1.5 rounded-full bg-[var(--accent-effect)]" />}
              </button>
            ))}

            <div className="my-1 h-px bg-[var(--border-hairline)]" />
            <div
              className="relative"
              onMouseEnter={() => setSubOpen(true)}
              onMouseLeave={() => setSubOpen(false)}
            >
              <button
                type="button"
                role="menuitem"
                aria-expanded={subOpen}
                onClick={() => setSubOpen((s) => !s)}
                onKeyDown={(e) => {
                  if (e.key === "ArrowRight") setSubOpen(true);
                  if (e.key === "ArrowLeft") setSubOpen(false);
                }}
                className="flex w-full items-center justify-between rounded-md px-2.5 py-1.5 text-left text-[var(--ink-primary)] hover:bg-[var(--bg-active)] cursor-pointer"
              >
                <span>Export artifact</span>
                <ChevronRight className="h-3.5 w-3.5 text-[var(--ink-muted)]" />
              </button>

              {subOpen && (
                <div
                  role="menu"
                  className="absolute left-[calc(100%+4px)] top-0 z-40 w-[150px] rounded-xl border border-[var(--border-strong)] bg-[var(--bg-raised)] p-1.5 shadow-[var(--shadow-popover)]"
                >
                  {["ES Modules (.mjs)", "Native C99 (.c)", "TypeScript (.d.ts)"].map((exp) => (
                    <button
                      key={exp}
                      type="button"
                      role="menuitem"
                      onClick={() => {
                        setLastAction(`export:${exp}`);
                        setSubOpen(false);
                        setOpen(false);
                      }}
                      className="flex w-full rounded-md px-2.5 py-1.5 text-left text-[12px] text-[var(--ink-primary)] hover:bg-[var(--bg-active)] cursor-pointer"
                    >
                      {exp}
                    </button>
                  ))}
                </div>
              )}
            </div>
          </div>
        )}
      </div>

      <span className="font-mono text-[11px] text-[var(--ink-muted)]">
        last: {lastAction} · target: {target}
      </span>
    </div>
  );
}

function MenubarDemo({ onSnapshot }: DemoProps) {
  const menus = [
    { id: "file", label: "File", items: ["New Module", "Save All", "Build Release"] },
    { id: "edit", label: "Edit", items: ["Undo", "Format Buffer", "Apply exp fix"] },
    { id: "view", label: "View", items: ["Toggle Core IR", "Inspect Effects", "Show Agent Tree"] },
  ];
  const [active, setActive] = React.useState<string | null>(null);
  const [ran, setRan] = React.useState("—");

  React.useEffect(() => {
    if (!active) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") setActive(null);
      if (e.key === "ArrowRight") {
        const idx = menus.findIndex((m) => m.id === active);
        setActive(menus[(idx + 1) % menus.length].id);
      } else if (e.key === "ArrowLeft") {
        const idx = menus.findIndex((m) => m.id === active);
        setActive(menus[(idx - 1 + menus.length) % menus.length].id);
      }
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [active]);

  useEmitSnapshot(onSnapshot, [
    {
      ref: "ide-menubar",
      component: "menubar",
      label: "IDE Menubar",
      role: "menubar",
      value: active ?? "closed",
      state: { activeMenu: active ?? "none", lastCommand: ran },
      disabled: false,
      sensitive: false,
      actions: ["openMenu", "close"],
      src: "exp/ui/kit/menubar#ide-menubar",
    },
  ]);

  return (
    <div className="flex min-h-[200px] flex-col items-center pt-3 gap-3">
      <div
        role="menubar"
        aria-label="IDE Menubar"
        className="inline-flex items-center gap-1 rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] p-1 shadow-[var(--shadow-card)]"
      >
        {menus.map((m) => {
          const open = active === m.id;
          return (
            <div key={m.id} className="relative">
              <button
                type="button"
                role="menuitem"
                aria-expanded={open}
                onClick={() => setActive(open ? null : m.id)}
                onMouseEnter={() => {
                  if (active !== null) setActive(m.id);
                }}
                className={`rounded-lg px-3 py-1 text-[12.5px] font-medium transition-colors cursor-pointer ${
                  open
                    ? "bg-[var(--bg-active)] text-[var(--ink-primary)]"
                    : "text-[var(--ink-secondary)] hover:bg-[var(--bg-hover)] hover:text-[var(--ink-primary)]"
                }`}
              >
                {m.label}
              </button>
              {open && (
                <div
                  role="menu"
                  className="absolute left-0 top-[calc(100%+6px)] z-30 w-[180px] rounded-xl border border-[var(--border-strong)] bg-[var(--bg-raised)] p-1.5 shadow-[var(--shadow-popover)]"
                >
                  {m.items.map((item) => (
                    <button
                      key={item}
                      type="button"
                      role="menuitem"
                      onClick={() => {
                        setRan(item);
                        setActive(null);
                      }}
                      className="flex w-full rounded-md px-2.5 py-1.5 text-left text-[12px] text-[var(--ink-primary)] hover:bg-[var(--bg-active)] cursor-pointer"
                    >
                      {item}
                    </button>
                  ))}
                </div>
              )}
            </div>
          );
        })}
      </div>
      <span className="font-mono text-[11px] text-[var(--ink-muted)]">command: {ran}</span>
    </div>
  );
}

function TriggerMenuDemo({ onSnapshot }: DemoProps) {
  const [text, setText] = React.useState("Assign review to ");
  const [highlight, setHighlight] = React.useState(0);
  const taRef = React.useRef<HTMLTextAreaElement>(null);

  const match = /(^|\s)([@/])([a-zA-Z0-9_-]*)$/.exec(text);
  const triggerChar = match?.[2] ?? null;
  const query = (match?.[3] ?? "").toLowerCase();

  const pool =
    triggerChar === "@"
      ? [
          { value: "@ada", label: "@ada", desc: "Compiler Lead" },
          { value: "@kofi", label: "@kofi", desc: "UI Kit Maintainer" },
          { value: "@wren", label: "@wren", desc: "Aether C99 Target" },
        ]
      : triggerChar === "/"
        ? [
            { value: "/deploy ", label: "/deploy", desc: "Deploy current branch" },
            { value: "/check ", label: "/check", desc: "Run exp check --all" },
            { value: "/trace ", label: "/trace", desc: "Attach waterfall trace" },
          ]
        : [];

  const filtered = pool.filter((o) => o.label.toLowerCase().includes(query));
  const open = triggerChar !== null;

  const insertSuggestion = (val: string) => {
    if (!match) return;
    const prefix = text.slice(0, match.index + match[1].length);
    setText(`${prefix}${val} `);
    setHighlight(0);
    taRef.current?.focus();
  };

  useEmitSnapshot(onSnapshot, [
    {
      ref: "comment-triggers",
      component: "trigger_menu",
      label: "Inline trigger composer",
      role: "combobox",
      value: text,
      state: {
        open: String(open),
        trigger: triggerChar ?? "none",
        matches: String(filtered.length),
      },
      disabled: false,
      sensitive: false,
      actions: ["selectSuggestion", "close"],
      src: "exp/ui/kit/trigger_menu#comment-triggers",
    },
  ]);

  return (
    <div className="relative w-full max-w-[360px] space-y-2">
      <div className="flex items-center justify-between">
        <span className="text-[12px] font-medium text-[var(--ink-secondary)]">Composer</span>
        <div className="flex items-center gap-1.5">
          <button
            type="button"
            onClick={() => {
              setText((t) => `${t.trimEnd()} @`);
              taRef.current?.focus();
            }}
            className={PILL_BTN(triggerChar === "@")}
          >
            Insert @
          </button>
          <button
            type="button"
            onClick={() => {
              setText((t) => `${t.trimEnd()} /`);
              taRef.current?.focus();
            }}
            className={PILL_BTN(triggerChar === "/")}
          >
            Insert /
          </button>
        </div>
      </div>

      <textarea
        ref={taRef}
        rows={3}
        value={text}
        onChange={(e) => {
          setText(e.target.value);
          setHighlight(0);
        }}
        onKeyDown={(e) => {
          if (!open || filtered.length === 0) return;
          if (e.key === "ArrowDown") {
            e.preventDefault();
            setHighlight((h) => (h + 1) % filtered.length);
          } else if (e.key === "ArrowUp") {
            e.preventDefault();
            setHighlight((h) => (h - 1 + filtered.length) % filtered.length);
          } else if (e.key === "Enter" || e.key === "Tab") {
            e.preventDefault();
            insertSuggestion(filtered[highlight]?.value ?? filtered[0].value);
          } else if (e.key === "Escape") {
            e.preventDefault();
            setText((t) => `${t} `);
          }
        }}
        placeholder="Type @ to mention or / for commands…"
        className="w-full rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] p-3 text-[13px] text-[var(--ink-primary)] placeholder:text-[var(--ink-muted)] focus:border-[var(--border-strong)] focus:outline-none"
      />

      {open && (
        <div
          role="listbox"
          className="absolute left-0 top-[calc(100%+4px)] z-30 w-full rounded-xl border border-[var(--border-strong)] bg-[var(--bg-raised)] p-1.5 shadow-[var(--shadow-popover)]"
        >
          {filtered.length === 0 ? (
            <div className="px-2.5 py-2 text-[12px] text-[var(--ink-muted)]">No matching suggestions</div>
          ) : (
            filtered.map((opt, idx) => (
              <button
                key={opt.value}
                type="button"
                role="option"
                aria-selected={highlight === idx}
                onClick={() => insertSuggestion(opt.value)}
                className={`flex w-full items-center justify-between rounded-md px-2.5 py-1.5 text-left text-[12.5px] cursor-pointer ${
                  highlight === idx
                    ? "bg-[var(--bg-active)] text-[var(--ink-primary)]"
                    : "text-[var(--ink-secondary)] hover:bg-[var(--bg-hover)]"
                }`}
              >
                <span className="font-mono font-medium">{opt.label}</span>
                <span className="text-[11px] text-[var(--ink-muted)]">{opt.desc}</span>
              </button>
            ))
          )}
        </div>
      )}
    </div>
  );
}

function SelectDemo({ onSnapshot }: DemoProps) {
  const options = [
    { value: "viewer", label: "Viewer" },
    { value: "editor", label: "Editor" },
    { value: "admin", label: "Admin" },
    { value: "billing", label: "Billing (Enterprise)", disabled: true },
  ];
  const [value, setValue] = React.useState("editor");
  const [open, setOpen] = React.useState(false);
  const [hi, setHi] = React.useState(1);
  const enabledIdx = options.map((o, i) => (o.disabled ? -1 : i)).filter((i) => i >= 0);

  const selectedLabel = options.find((o) => o.value === value)?.label ?? "Select role";

  React.useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") setOpen(false);
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [open]);

  useEmitSnapshot(onSnapshot, [
    {
      ref: "member-role",
      component: "select",
      label: "Role",
      role: "combobox",
      value,
      state: { value, open: String(open) },
      disabled: false,
      sensitive: false,
      actions: ["open", "close", "setValue", "clear"],
      src: "exp/ui/kit/select#member-role",
    },
  ]);

  return (
    <div className="relative flex min-h-[210px] w-full max-w-[260px] flex-col pt-3 gap-1.5">
      <span className="text-[12px] font-medium text-[var(--ink-secondary)]">Role</span>
      <div className="relative">
        <button
          type="button"
          role="combobox"
          aria-expanded={open}
          aria-label="Role"
          onClick={() => setOpen((o) => !o)}
          onKeyDown={(e) => {
            if (!open && (e.key === "ArrowDown" || e.key === "Enter" || e.key === " ")) {
              e.preventDefault();
              setOpen(true);
            } else if (open && e.key === "ArrowDown") {
              e.preventDefault();
              const pos = enabledIdx.indexOf(hi);
              setHi(enabledIdx[(pos + 1) % enabledIdx.length]);
            } else if (open && e.key === "ArrowUp") {
              e.preventDefault();
              const pos = enabledIdx.indexOf(hi);
              setHi(enabledIdx[(pos - 1 + enabledIdx.length) % enabledIdx.length]);
            } else if (open && e.key === "Enter") {
              e.preventDefault();
              const opt = options[hi];
              if (opt && !opt.disabled) {
                setValue(opt.value);
                setOpen(false);
              }
            }
          }}
          className="flex h-9 w-full items-center justify-between rounded-lg border border-[var(--border-hairline)] bg-[var(--bg-surface)] px-3 text-[13px] font-medium text-[var(--ink-primary)] shadow-[var(--shadow-card)] transition-colors hover:border-[var(--border-strong)] cursor-pointer"
        >
          <span>{selectedLabel}</span>
          <ChevronDown className={`h-3.5 w-3.5 text-[var(--ink-muted)] transition-transform ${open ? "rotate-180" : ""}`} />
        </button>

        {open && (
          <div
            role="listbox"
            className="absolute left-0 top-[calc(100%+6px)] z-30 w-full rounded-xl border border-[var(--border-strong)] bg-[var(--bg-raised)] p-1.5 shadow-[var(--shadow-popover)]"
          >
            {options.map((opt, idx) => {
              const selected = opt.value === value;
              return (
                <button
                  key={opt.value}
                  type="button"
                  role="option"
                  aria-selected={selected}
                  disabled={opt.disabled}
                  onMouseEnter={() => !opt.disabled && setHi(idx)}
                  onClick={() => {
                    if (opt.disabled) return;
                    setValue(opt.value);
                    setOpen(false);
                  }}
                  className={`flex w-full items-center justify-between rounded-md px-2.5 py-1.5 text-left text-[12.5px] cursor-pointer disabled:opacity-40 disabled:cursor-not-allowed ${
                    hi === idx && !opt.disabled
                      ? "bg-[var(--bg-active)] text-[var(--ink-primary)]"
                      : "text-[var(--ink-secondary)]"
                  }`}
                >
                  <span>{opt.label}</span>
                  {selected && <Check className="h-3.5 w-3.5 text-[var(--accent-pure)]" />}
                </button>
              );
            })}
          </div>
        )}
      </div>
    </div>
  );
}

function highlightMatch(label: string, query: string): React.ReactNode {
  const q = query.trim().toLowerCase();
  if (!q) return label;
  const idx = label.toLowerCase().indexOf(q);
  if (idx === -1) return label;
  return (
    <>
      {label.slice(0, idx)}
      <strong className="font-semibold text-[var(--accent-pure)]">{label.slice(idx, idx + q.length)}</strong>
      {label.slice(idx + q.length)}
    </>
  );
}

function ComboboxDemo({ onSnapshot }: DemoProps) {
  const runtimes = [
    { value: "cf-workers", label: "Cloudflare Workers" },
    { value: "node-22", label: "Node.js 22 LTS" },
    { value: "aether-c99", label: "Native C99 Aether" },
    { value: "web-dom", label: "Web DOM (Browser)" },
    { value: "bun", label: "Bun Runtime" },
  ];
  const [query, setQuery] = React.useState("");
  const [selected, setSelected] = React.useState("aether-c99");
  const [open, setOpen] = React.useState(false);

  const filtered = runtimes.filter(
    (r) =>
      r.label.toLowerCase().includes(query.toLowerCase()) ||
      r.value.toLowerCase().includes(query.toLowerCase())
  );

  useEmitSnapshot(onSnapshot, [
    {
      ref: "runtime-combo",
      component: "combobox",
      label: "Runtime target",
      role: "combobox",
      value: selected,
      state: { query, value: selected, open: String(open), matches: String(filtered.length) },
      disabled: false,
      sensitive: false,
      actions: ["setQuery", "select", "clear", "open", "close"],
      src: "exp/ui/kit/combobox#runtime-combo",
    },
  ]);

  return (
    <div className="relative flex min-h-[220px] w-full max-w-[290px] flex-col pt-3 gap-1.5">
      <span className="text-[12px] font-medium text-[var(--ink-secondary)]">Runtime target</span>
      <div className="relative">
        <Search className="pointer-events-none absolute left-2.5 top-1/2 h-3.5 w-3.5 -translate-y-1/2 text-[var(--ink-muted)]" />
        <input
          type="text"
          role="combobox"
          aria-expanded={open}
          aria-label="Runtime target"
          value={open ? query : runtimes.find((r) => r.value === selected)?.label ?? query}
          onFocus={() => setOpen(true)}
          onChange={(e) => {
            setQuery(e.target.value);
            setOpen(true);
          }}
          onKeyDown={(e) => {
            if (e.key === "Escape") setOpen(false);
            if (e.key === "Enter" && filtered[0]) {
              setSelected(filtered[0].value);
              setQuery("");
              setOpen(false);
            }
          }}
          placeholder="Search runtime…"
          className={`${INPUT_BASE} pl-8 pr-8`}
        />
        {(query || selected) && (
          <button
            type="button"
            aria-label="Clear runtime"
            onClick={() => {
              setQuery("");
              setSelected("");
              setOpen(true);
            }}
            className="absolute right-2 top-1/2 -translate-y-1/2 text-[var(--ink-muted)] hover:text-[var(--ink-primary)] cursor-pointer"
          >
            <X className="h-3.5 w-3.5" />
          </button>
        )}

        {open && (
          <div
            role="listbox"
            className="absolute left-0 top-[calc(100%+6px)] z-30 w-full rounded-xl border border-[var(--border-strong)] bg-[var(--bg-raised)] p-1.5 shadow-[var(--shadow-popover)]"
          >
            {filtered.length === 0 ? (
              <div className="px-2.5 py-2 text-[12px] text-[var(--ink-muted)]">No matching runtime</div>
            ) : (
              filtered.map((item) => (
                <button
                  key={item.value}
                  type="button"
                  role="option"
                  aria-selected={item.value === selected}
                  onClick={() => {
                    setSelected(item.value);
                    setQuery("");
                    setOpen(false);
                  }}
                  className="flex w-full items-center justify-between rounded-md px-2.5 py-1.5 text-left text-[12.5px] text-[var(--ink-primary)] hover:bg-[var(--bg-active)] cursor-pointer"
                >
                  <span>{highlightMatch(item.label, query)}</span>
                  {item.value === selected && <Check className="h-3.5 w-3.5 text-[var(--accent-pure)]" />}
                </button>
              ))
            )}
          </div>
        )}
      </div>
    </div>
  );
}

function AutocompleteDemo({ onSnapshot }: DemoProps) {
  const suggestions = ["iad-us-east", "fra-eu-central", "hnd-ap-east", "sjc-us-west", "lhr-eu-west"];
  const [val, setVal] = React.useState("iad-us-east");
  const [open, setOpen] = React.useState(false);

  const filtered = suggestions.filter((s) => s.includes(val.toLowerCase()));
  const isCustom = val.trim().length > 0 && !suggestions.includes(val);

  useEmitSnapshot(onSnapshot, [
    {
      ref: "region-ac",
      component: "autocomplete",
      label: "Edge region or custom cluster",
      role: "combobox",
      value: val,
      state: { value: val, customValue: String(isCustom), open: String(open) },
      disabled: false,
      sensitive: false,
      actions: ["setValue", "selectSuggestion"],
      src: "exp/ui/kit/autocomplete#region-ac",
    },
  ]);

  return (
    <div className="relative flex min-h-[210px] w-full max-w-[290px] flex-col pt-3 gap-1.5">
      <div className="flex items-center justify-between">
        <span className="text-[12px] font-medium text-[var(--ink-secondary)]">Edge cluster</span>
        <span className="font-mono text-[10.5px] text-[var(--ink-muted)]">
          {isCustom ? "custom value" : "preset"}
        </span>
      </div>
      <div className="relative">
        <input
          type="text"
          value={val}
          onFocus={() => setOpen(true)}
          onBlur={() => window.setTimeout(() => setOpen(false), 120)}
          onChange={(e) => {
            setVal(e.target.value);
            setOpen(true);
          }}
          onKeyDown={(e) => {
            if (e.key === "Escape") setOpen(false);
          }}
          placeholder="Region or custom cluster…"
          className={`${INPUT_BASE} font-mono text-[12.5px]`}
        />
        {open && filtered.length > 0 && (
          <div className="absolute left-0 top-[calc(100%+6px)] z-30 w-full rounded-xl border border-[var(--border-strong)] bg-[var(--bg-raised)] p-1.5 shadow-[var(--shadow-popover)]">
            {filtered.map((s) => (
              <button
                key={s}
                type="button"
                onMouseDown={(e) => {
                  e.preventDefault();
                  setVal(s);
                  setOpen(false);
                }}
                className="flex w-full items-center justify-between rounded-md px-2.5 py-1.5 text-left font-mono text-[12px] text-[var(--ink-primary)] hover:bg-[var(--bg-active)] cursor-pointer"
              >
                <span>{highlightMatch(s, val)}</span>
              </button>
            ))}
          </div>
        )}
      </div>
    </div>
  );
}

function ListboxDemo({ onSnapshot }: DemoProps) {
  const scopes = [
    { value: "kv:read", label: "kv:read", desc: "Read KV namespaces" },
    { value: "kv:write", label: "kv:write", desc: "Mutate KV keys" },
    { value: "do:sql", label: "do:sql", desc: "Query Durable Object SQLite" },
    { value: "r2:put", label: "r2:put", desc: "Upload R2 objects" },
    { value: "logs:tail", label: "logs:tail", desc: "Stream edge logs" },
  ];
  const [selected, setSelected] = React.useState<string[]>(["kv:read", "do:sql"]);
  const [anchor, setAnchor] = React.useState(0);

  const toggle = (idx: number, shift: boolean) => {
    if (shift) {
      const lo = Math.min(anchor, idx);
      const hi = Math.max(anchor, idx);
      const slice = scopes.slice(lo, hi + 1).map((s) => s.value);
      setSelected((prev) => Array.from(new Set([...prev, ...slice])));
      return;
    }
    setAnchor(idx);
    const val = scopes[idx].value;
    setSelected((prev) => (prev.includes(val) ? prev.filter((x) => x !== val) : [...prev, val]));
  };

  useEmitSnapshot(onSnapshot, [
    {
      ref: "scopes-listbox",
      component: "listbox",
      label: "Token scopes",
      role: "listbox",
      value: selected.join(","),
      state: { selected: selected.join(",") || "none", count: String(selected.length) },
      disabled: false,
      sensitive: false,
      actions: ["select", "toggle", "clear"],
      src: "exp/ui/kit/listbox#scopes-listbox",
    },
  ]);

  return (
    <div className="w-full max-w-[310px] space-y-2">
      <div className="flex items-center justify-between text-[12px]">
        <span className="font-medium text-[var(--ink-secondary)]">Token scopes (Shift+Click range)</span>
        {selected.length > 0 && (
          <button type="button" onClick={() => setSelected([])} className={PILL_BTN(false)}>
            Clear
          </button>
        )}
      </div>
      <div
        role="listbox"
        aria-multiselectable="true"
        aria-label="Token scopes"
        className="rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] p-1.5 shadow-[var(--shadow-card)] space-y-0.5"
      >
        {scopes.map((sc, idx) => {
          const isSel = selected.includes(sc.value);
          return (
            <button
              key={sc.value}
              type="button"
              role="option"
              aria-selected={isSel}
              onClick={(e) => toggle(idx, e.shiftKey)}
              className={`flex w-full items-center justify-between rounded-lg px-2.5 py-1.5 text-left transition-colors cursor-pointer ${
                isSel
                  ? "bg-[var(--bg-active)] text-[var(--ink-primary)]"
                  : "text-[var(--ink-secondary)] hover:bg-[var(--bg-hover)]"
              }`}
            >
              <div>
                <div className="font-mono text-[12px] font-medium">{sc.label}</div>
                <div className="text-[11px] text-[var(--ink-muted)]">{sc.desc}</div>
              </div>
              {isSel && <Check className="h-3.5 w-3.5 text-[var(--accent-pure)]" />}
            </button>
          );
        })}
      </div>
    </div>
  );
}

function CommandDemo({ onSnapshot }: DemoProps) {
  const [query, setQuery] = React.useState("");
  const [pages, setPages] = React.useState<string[]>([]);
  const [lastRan, setLastRan] = React.useState("—");
  const currentPage = pages[pages.length - 1] ?? "root";

  const itemsByPage: Record<string, Array<{ id: string; label: string; push?: string; shortcut?: string }>> = {
    root: [
      { id: "deploy", label: "Deploy to edge", shortcut: "⌘D" },
      { id: "check", label: "Run exp check --all", shortcut: "⌘K" },
      { id: "theme", label: "Change theme…", push: "theme" },
      { id: "target", label: "Switch compilation target…", push: "target" },
    ],
    theme: [
      { id: "theme-dark", label: "Dark (Graphite)" },
      { id: "theme-light", label: "Light (Paper & Ink)" },
      { id: "theme-system", label: "System preference" },
    ],
    target: [
      { id: "target-web", label: "Web DOM (--cfg ui=web)" },
      { id: "target-ssr", label: "Request SSR (--cfg ui=ssr)" },
      { id: "target-aether", label: "Native C99 Aether (--target=c)" },
    ],
  };

  const list = (itemsByPage[currentPage] ?? []).filter((item) =>
    item.label.toLowerCase().includes(query.toLowerCase())
  );

  useEmitSnapshot(onSnapshot, [
    {
      ref: "ws-command",
      component: "command",
      label: "Workspace command palette",
      role: "combobox",
      value: query,
      state: { page: currentPage, query, lastCommand: lastRan, visibleCount: String(list.length) },
      disabled: false,
      sensitive: false,
      actions: ["setQuery", "runCommand", "pushPage", "popPage"],
      src: "exp/ui/kit/command#ws-command",
    },
  ]);

  return (
    <div className="w-full max-w-[370px] overflow-hidden rounded-xl border border-[var(--border-strong)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)]">
      <div className="flex items-center gap-2 border-b border-[var(--border-hairline)] px-3 py-2">
        <Search className="h-3.5 w-3.5 shrink-0 text-[var(--ink-muted)]" />
        {pages.map((p) => (
          <span
            key={p}
            className="inline-flex items-center gap-1 rounded bg-[var(--bg-active)] px-1.5 py-0.5 font-mono text-[10.5px] text-[var(--ink-primary)]"
          >
            {p}
          </span>
        ))}
        <input
          type="text"
          value={query}
          aria-label="Search commands"
          placeholder={pages.length ? "Filter… (Backspace to pop)" : "Type a command or search…"}
          onChange={(e) => setQuery(e.target.value)}
          onKeyDown={(e) => {
            if (e.key === "Backspace" && query === "" && pages.length > 0) {
              e.preventDefault();
              setPages((ps) => ps.slice(0, -1));
            } else if (e.key === "Escape") {
              if (query) setQuery("");
              else if (pages.length > 0) setPages((ps) => ps.slice(0, -1));
            }
          }}
          className="w-full bg-transparent text-[13px] text-[var(--ink-primary)] placeholder:text-[var(--ink-muted)] focus:outline-none"
        />
      </div>

      <div className="p-1.5 space-y-0.5 max-h-[190px] overflow-y-auto">
        {list.length === 0 ? (
          <div className="py-6 text-center text-[12px] text-[var(--ink-muted)]">No matching commands.</div>
        ) : (
          list.map((item) => (
            <button
              key={item.id}
              type="button"
              onClick={() => {
                if (item.push) {
                  setPages((ps) => [...ps, item.push!]);
                  setQuery("");
                } else {
                  setLastRan(item.id);
                }
              }}
              className="flex w-full items-center justify-between rounded-lg px-2.5 py-1.5 text-left text-[12.5px] text-[var(--ink-primary)] hover:bg-[var(--bg-active)] cursor-pointer"
            >
              <span className="flex items-center gap-2">
                {item.push && <Moon className="h-3.5 w-3.5 text-[var(--ink-muted)]" />}
                <span>{highlightMatch(item.label, query)}</span>
              </span>
              {item.shortcut ? (
                <kbd className="rounded border border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-1.5 py-0.5 font-mono text-[10px] text-[var(--ink-muted)]">
                  {item.shortcut}
                </kbd>
              ) : item.push ? (
                <ChevronRight className="h-3.5 w-3.5 text-[var(--ink-muted)]" />
              ) : null}
            </button>
          ))
        )}
        {pages.length > 0 && (
          <button
            type="button"
            onClick={() => setPages((ps) => ps.slice(0, -1))}
            className="flex w-full items-center gap-1.5 rounded-lg px-2.5 py-1.5 text-left text-[12px] text-[var(--ink-muted)] hover:bg-[var(--bg-hover)] hover:text-[var(--ink-primary)] cursor-pointer"
          >
            <ArrowLeft className="h-3.5 w-3.5" />
            Go back
          </button>
        )}
      </div>

      <div className="flex items-center justify-between border-t border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-3 py-1.5 font-mono text-[10.5px] text-[var(--ink-muted)]">
        <span>page: {currentPage}</span>
        <span>ran: {lastRan}</span>
      </div>
    </div>
  );
}

// ============================================================================
// 4. DISCLOSURE & LAYOUT (9)
// ============================================================================

function AccordionDemo({ onSnapshot }: DemoProps) {
  const items = [
    {
      id: "zero-dom",
      q: "Why zero web_dom imports in core?",
      a: "Five algebraic host effects let all 58 primitives run natively on Web DOM, SSR, Headless tests, and C99 Aether.",
    },
    {
      id: "scopes",
      q: "How are sub-parts validated?",
      a: "Lexical effects (DialogScope, SelectScope, FieldScope) turn orphaned parts into compile-time errors.",
    },
    {
      id: "privacy",
      q: "How does AgentBridge protect secrets?",
      a: "Password, OTP, and sensitive inputs mask values as [REDACTED] across snapshots, traces, and enclosing forms.",
    },
  ];
  const [mode, setMode] = React.useState<"single" | "multiple">("single");
  const [openIds, setOpenIds] = React.useState<string[]>(["zero-dom"]);

  const toggle = (id: string) => {
    setOpenIds((prev) => {
      if (prev.includes(id)) return prev.filter((x) => x !== id);
      return mode === "single" ? [id] : [...prev, id];
    });
  };

  useEmitSnapshot(onSnapshot, [
    {
      ref: "kit-faq",
      component: "accordion",
      label: "UI Kit FAQ",
      role: "region",
      value: openIds.join(","),
      state: { mode, expanded: openIds.join(",") || "none" },
      disabled: false,
      sensitive: false,
      actions: ["toggle", "expand", "collapse"],
      src: "exp/ui/kit/accordion#kit-faq",
    },
  ]);

  return (
    <div className="w-full max-w-[380px] space-y-3">
      <div className="flex justify-end gap-1.5">
        <button
          type="button"
          onClick={() => {
            setMode("single");
            setOpenIds((o) => (o.length ? [o[0]] : []));
          }}
          className={PILL_BTN(mode === "single")}
        >
          Single
        </button>
        <button type="button" onClick={() => setMode("multiple")} className={PILL_BTN(mode === "multiple")}>
          Multiple
        </button>
      </div>
      <div className="divide-y divide-[var(--border-hairline)] overflow-hidden rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)]">
        {items.map((item) => {
          const isOpen = openIds.includes(item.id);
          return (
            <div key={item.id}>
              <button
                type="button"
                aria-expanded={isOpen}
                onClick={() => toggle(item.id)}
                className="flex w-full items-center justify-between gap-3 px-3.5 py-2.5 text-left text-[12.5px] font-medium text-[var(--ink-primary)] hover:bg-[var(--bg-hover)] cursor-pointer"
              >
                <span>{item.q}</span>
                <ChevronDown
                  className={`h-3.5 w-3.5 shrink-0 text-[var(--ink-muted)] transition-transform ${
                    isOpen ? "rotate-180" : ""
                  }`}
                />
              </button>
              {isOpen && (
                <div className="px-3.5 pb-3 text-[12px] leading-[1.55] text-[var(--ink-secondary)]">
                  {item.a}
                </div>
              )}
            </div>
          );
        })}
      </div>
    </div>
  );
}

function CollapsibleDemo({ onSnapshot }: DemoProps) {
  const [open, setOpen] = React.useState(false);

  useEmitSnapshot(onSnapshot, [
    {
      ref: "build-log",
      component: "collapsible",
      label: "Compiler trace",
      role: "region",
      value: String(open),
      state: { open: String(open) },
      disabled: false,
      sensitive: false,
      actions: ["toggle", "open", "close"],
      src: "exp/ui/kit/collapsible#build-log",
    },
  ]);

  return (
    <div className="w-full max-w-[360px] rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] p-3 shadow-[var(--shadow-card)] space-y-2">
      <div className="flex items-center justify-between gap-2">
        <span className="font-mono text-[12px] font-medium text-[var(--ink-primary)]">
          exp build --cfg ui=web
        </span>
        <button
          type="button"
          aria-expanded={open}
          onClick={() => setOpen((o) => !o)}
          className={PILL_BTN(open)}
        >
          {open ? "Hide trace" : "Show 4 phases"}
          <ChevronDown className={`h-3 w-3 transition-transform ${open ? "rotate-180" : ""}`} />
        </button>
      </div>
      {open && (
        <div className="rounded-lg border border-[var(--border-hairline)] bg-[var(--bg-code)] p-2.5 font-mono text-[11px] leading-[1.6] text-[var(--ink-secondary)]">
          <div>[1/4] Phase 1 macros ······· 2.1ms</div>
          <div>[2/4] Effect row check ····· 3.4ms</div>
          <div>[3/4] A11y static audit ···· 0.8ms</div>
          <div className="text-[var(--accent-pure)]">[4/4] Emit web DOM ········· 6.5 KB gz</div>
        </div>
      )}
    </div>
  );
}

function TabsDemo({ onSnapshot }: DemoProps) {
  const tabs = [
    { id: "overview", label: "Overview", body: "34 edge POPs active · 1.026x DOM GeoMean vs Vanilla JS." },
    { id: "effects", label: "Effects", body: "Required host row: ! {Ui, FocusHost, OverlayHost, TimerHost}." },
    { id: "deploys", label: "Deployments", body: "Latest build 8f31a promoted 4 minutes ago with zero errors." },
  ];
  const [value, setValue] = React.useState("overview");
  const idx = tabs.findIndex((t) => t.id === value);
  const refs = React.useRef<Array<HTMLButtonElement | null>>([]);

  useEmitSnapshot(onSnapshot, [
    {
      ref: "project-tabs",
      component: "tabs",
      label: "Project views",
      role: "tablist",
      value,
      state: { value },
      disabled: false,
      sensitive: false,
      actions: ["setValue"],
      src: "exp/ui/kit/tabs#project-tabs",
    },
  ]);

  return (
    <div className="w-full max-w-[380px] space-y-2.5">
      <div
        role="tablist"
        aria-label="Project views"
        className="relative grid grid-cols-3 rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-subtle)] p-1"
      >
        <span
          aria-hidden="true"
          className="pointer-events-none absolute top-1 bottom-1 left-1 w-[calc((100%-8px)/3)] rounded-lg border border-[var(--border-hairline)] bg-[var(--bg-raised)] shadow-[var(--shadow-card)] transition-transform duration-200"
          style={{ transform: `translateX(${idx * 100}%)` }}
        />
        {tabs.map((t, i) => {
          const active = t.id === value;
          return (
            <button
              key={t.id}
              ref={(el) => {
                refs.current[i] = el;
              }}
              type="button"
              role="tab"
              aria-selected={active}
              tabIndex={active ? 0 : -1}
              onClick={() => setValue(t.id)}
              onKeyDown={(e) => {
                if (e.key === "ArrowRight") {
                  e.preventDefault();
                  const next = (i + 1) % tabs.length;
                  setValue(tabs[next].id);
                  refs.current[next]?.focus();
                } else if (e.key === "ArrowLeft") {
                  e.preventDefault();
                  const next = (i - 1 + tabs.length) % tabs.length;
                  setValue(tabs[next].id);
                  refs.current[next]?.focus();
                }
              }}
              className={`relative z-10 py-1.5 text-[12.5px] font-medium transition-colors cursor-pointer ${
                active ? "text-[var(--ink-primary)]" : "text-[var(--ink-muted)] hover:text-[var(--ink-primary)]"
              }`}
            >
              {t.label}
            </button>
          );
        })}
      </div>

      <div
        role="tabpanel"
        className="rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] p-3.5 text-[12.5px] leading-[1.55] text-[var(--ink-secondary)] shadow-[var(--shadow-card)]"
      >
        {tabs[idx]?.body}
      </div>
    </div>
  );
}

function NavigationMenuDemo({ onSnapshot }: DemoProps) {
  const sections: Record<string, Array<{ title: string; desc: string }>> = {
    docs: [
      { title: "58 UI Primitives", desc: "Zero web_dom core with lexical scopes." },
      { title: "Algebraic Effects", desc: "Colorless handlers & typed Fail<E>." },
    ],
    ecosystem: [
      { title: "exp/schema", desc: "Nominal codecs & Secret<T> redaction." },
      { title: "Durable Objects", desc: "Transactional SQLite + WebSocket actors." },
    ],
    resources: [
      { title: "llms-ui-kit.txt", desc: "Machine-readable contract for AI agents." },
      { title: "Headless Test Kit", desc: "Sub-ms keyboard & ARIA testing." },
    ],
  };
  const [openKey, setOpenKey] = React.useState<string | null>(null);

  React.useEffect(() => {
    if (!openKey) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") setOpenKey(null);
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [openKey]);

  useEmitSnapshot(onSnapshot, [
    {
      ref: "top-nav",
      component: "navigation_menu",
      label: "Site navigation",
      role: "navigation",
      value: openKey ?? "closed",
      state: { activeItem: openKey ?? "none" },
      disabled: false,
      sensitive: false,
      actions: ["openItem", "close"],
      src: "exp/ui/kit/navigation_menu#top-nav",
    },
  ]);

  return (
    <div
      className="relative flex min-h-[200px] w-full max-w-[380px] flex-col items-center pt-2"
      onMouseLeave={() => setOpenKey(null)}
    >
      <nav
        aria-label="Site navigation"
        className="inline-flex items-center gap-1 rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] p-1 shadow-[var(--shadow-card)]"
      >
        {Object.keys(sections).map((k) => {
          const active = openKey === k;
          return (
            <button
              key={k}
              type="button"
              aria-expanded={active}
              onMouseEnter={() => setOpenKey(k)}
              onClick={() => setOpenKey(active ? null : k)}
              className={`inline-flex items-center gap-1 rounded-lg px-3 py-1.5 text-[12.5px] font-medium capitalize transition-colors cursor-pointer ${
                active
                  ? "bg-[var(--bg-active)] text-[var(--ink-primary)]"
                  : "text-[var(--ink-secondary)] hover:text-[var(--ink-primary)]"
              }`}
            >
              {k}
              <ChevronDown className={`h-3 w-3 transition-transform ${active ? "rotate-180" : ""}`} />
            </button>
          );
        })}
      </nav>

      {openKey && (
        <div className="mt-2 grid w-full grid-cols-2 gap-2 rounded-xl border border-[var(--border-strong)] bg-[var(--bg-raised)] p-2.5 shadow-[var(--shadow-popover)]">
          {sections[openKey].map((item) => (
            <button
              key={item.title}
              type="button"
              onClick={() => setOpenKey(null)}
              className="rounded-lg border border-transparent p-2 text-left transition-colors hover:border-[var(--border-hairline)] hover:bg-[var(--bg-hover)] cursor-pointer"
            >
              <div className="text-[12.5px] font-medium text-[var(--ink-primary)]">{item.title}</div>
              <div className="mt-0.5 text-[11px] leading-[1.4] text-[var(--ink-muted)]">{item.desc}</div>
            </button>
          ))}
        </div>
      )}
    </div>
  );
}

function ToolbarDemo({ onSnapshot }: DemoProps) {
  const [formats, setFormats] = React.useState<string[]>(["bold"]);
  const [align, setAlign] = React.useState<"left" | "center">("left");
  const [focusIdx, setFocusIdx] = React.useState(0);
  const refs = React.useRef<Array<HTMLButtonElement | null>>([]);

  const toggleFmt = (f: string) =>
    setFormats((prev) => (prev.includes(f) ? prev.filter((x) => x !== f) : [...prev, f]));

  const controls = [
    { id: "bold", label: "Bold", icon: Bold, active: formats.includes("bold"), onClick: () => toggleFmt("bold") },
    { id: "italic", label: "Italic", icon: Italic, active: formats.includes("italic"), onClick: () => toggleFmt("italic") },
    { id: "code", label: "Code", icon: Code2, active: formats.includes("code"), onClick: () => toggleFmt("code") },
    { id: "align-left", label: "Align Left", icon: AlignLeft, active: align === "left", onClick: () => setAlign("left") },
    { id: "align-center", label: "Align Center", icon: AlignCenter, active: align === "center", onClick: () => setAlign("center") },
  ];

  useEmitSnapshot(onSnapshot, [
    {
      ref: "editor-toolbar",
      component: "toolbar",
      label: "Formatting tools",
      role: "toolbar",
      value: formats.join(",") || "none",
      state: { activeFormats: formats.join(",") || "none", align, focusedIndex: String(focusIdx) },
      disabled: false,
      sensitive: false,
      actions: ["focusNext", "focusPrev", "focusFirst", "focusLast", "press"],
      src: "exp/ui/kit/toolbar#editor-toolbar",
    },
  ]);

  return (
    <div className="flex flex-col items-center gap-3">
      <div
        role="toolbar"
        aria-label="Formatting tools"
        className="inline-flex items-center gap-1 rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] p-1 shadow-[var(--shadow-card)]"
      >
        {controls.map((c, idx) => {
          const Icon = c.icon;
          return (
            <React.Fragment key={c.id}>
              {idx === 3 && <div role="separator" aria-orientation="vertical" className="mx-1 h-5 w-px bg-[var(--border-hairline)]" />}
              <button
                ref={(el) => {
                  refs.current[idx] = el;
                }}
                type="button"
                aria-label={c.label}
                aria-pressed={c.active}
                tabIndex={focusIdx === idx ? 0 : -1}
                onFocus={() => setFocusIdx(idx)}
                onClick={c.onClick}
                onKeyDown={(e) => {
                  let next = idx;
                  if (e.key === "ArrowRight") next = (idx + 1) % controls.length;
                  else if (e.key === "ArrowLeft") next = (idx - 1 + controls.length) % controls.length;
                  else if (e.key === "Home") next = 0;
                  else if (e.key === "End") next = controls.length - 1;
                  else return;
                  e.preventDefault();
                  setFocusIdx(next);
                  refs.current[next]?.focus();
                }}
                className={`inline-flex h-8 w-8 items-center justify-center rounded-lg transition-colors cursor-pointer ${
                  c.active
                    ? "bg-[var(--bg-active)] text-[var(--ink-primary)] border border-[var(--border-strong)]"
                    : "text-[var(--ink-muted)] border border-transparent hover:bg-[var(--bg-hover)] hover:text-[var(--ink-primary)]"
                }`}
              >
                <Icon className="h-3.5 w-3.5" />
              </button>
            </React.Fragment>
          );
        })}
      </div>
      <div className="font-mono text-[11px] text-[var(--ink-muted)]">
        single tab stop · active: [{formats.join(", ") || "plain"}] · align: {align}
      </div>
    </div>
  );
}

function ResizableDemo({ onSnapshot }: DemoProps) {
  const [leftPct, setLeftPct] = React.useState(34);
  const [collapsed, setCollapsed] = React.useState(false);
  const wrapRef = React.useRef<HTMLDivElement>(null);
  const draggingRef = React.useRef(false);

  const effectiveLeft = collapsed ? 0 : leftPct;
  const effectiveRight = 100 - effectiveLeft;

  const setClamped = (next: number) => {
    setCollapsed(false);
    setLeftPct(Math.max(20, Math.min(65, Math.round(next))));
  };

  useEmitSnapshot(onSnapshot, [
    {
      ref: "ide-split",
      component: "resizable",
      label: "IDE split layout",
      role: "separator",
      value: `${effectiveLeft}/${effectiveRight}`,
      state: {
        sidebarPct: String(effectiveLeft),
        editorPct: String(effectiveRight),
        collapsed: String(collapsed),
      },
      disabled: false,
      sensitive: false,
      actions: ["resize", "collapse", "expand"],
      src: "exp/ui/kit/resizable#ide-split",
    },
  ]);

  return (
    <div className="w-full max-w-[420px] space-y-2.5">
      <div className="flex items-center justify-between">
        <span className="font-mono text-[11px] text-[var(--ink-muted)]">
          sidebar {effectiveLeft}% · editor {effectiveRight}%
        </span>
        <button
          type="button"
          onClick={() => setCollapsed((c) => !c)}
          className={PILL_BTN(collapsed)}
        >
          {collapsed ? "Expand sidebar" : "Collapse sidebar"}
        </button>
      </div>

      <div
        ref={wrapRef}
        onPointerMove={(e) => {
          if (!draggingRef.current || !wrapRef.current) return;
          const rect = wrapRef.current.getBoundingClientRect();
          const pct = ((e.clientX - rect.left) / rect.width) * 100;
          setClamped(pct);
        }}
        onPointerUp={() => {
          draggingRef.current = false;
        }}
        onPointerCancel={() => {
          draggingRef.current = false;
        }}
        className="flex h-[132px] w-full overflow-hidden rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)] select-none"
      >
        {!collapsed && (
          <div
            style={{ width: `${effectiveLeft}%` }}
            className="flex flex-col justify-between bg-[var(--bg-subtle)] p-3 overflow-hidden"
          >
            <div className="font-mono text-[10.5px] uppercase tracking-wider text-[var(--ink-muted)]">
              Explorer
            </div>
            <div className="font-mono text-[12px] text-[var(--ink-primary)] truncate">dialog.exp</div>
            <div className="font-mono text-[11px] tabular-nums text-[var(--accent-effect)]">
              {effectiveLeft}%
            </div>
          </div>
        )}

        <div
          role="separator"
          tabIndex={0}
          aria-orientation="vertical"
          aria-label="Resize panels"
          aria-valuemin={20}
          aria-valuemax={65}
          aria-valuenow={effectiveLeft}
          onPointerDown={(e) => {
            (e.currentTarget as HTMLElement).setPointerCapture(e.pointerId);
            draggingRef.current = true;
          }}
          onKeyDown={(e) => {
            const step = e.shiftKey ? 10 : 3;
            if (e.key === "ArrowLeft") {
              e.preventDefault();
              setClamped(leftPct - step);
            } else if (e.key === "ArrowRight") {
              e.preventDefault();
              setClamped(leftPct + step);
            } else if (e.key === "Enter") {
              e.preventDefault();
              setCollapsed((c) => !c);
            }
          }}
          className="flex w-3 shrink-0 items-center justify-center border-x border-[var(--border-hairline)] bg-[var(--bg-canvas)] text-[var(--ink-muted)] hover:bg-[var(--bg-hover)] hover:text-[var(--ink-primary)] cursor-col-resize"
        >
          <GripVertical className="h-3.5 w-3.5" />
        </div>

        <div
          style={{ width: `${effectiveRight}%` }}
          className="flex flex-1 flex-col justify-between p-3 overflow-hidden"
        >
          <div className="font-mono text-[10.5px] uppercase tracking-wider text-[var(--ink-muted)]">
            Editor
          </div>
          <div className="font-mono text-[11.5px] text-[var(--ink-secondary)] truncate">
            use handle dlgScope
          </div>
          <div className="font-mono text-[11px] tabular-nums text-[var(--accent-pure)]">
            {effectiveRight}%
          </div>
        </div>
      </div>
    </div>
  );
}

function ScrollAreaDemo({ onSnapshot }: DemoProps) {
  const [lines, setLines] = React.useState([
    "08:41:01  [edge]  booting isolate iad-04",
    "08:41:02  [macro] expanded 58 kit primitives (2.1ms)",
    "08:41:02  [check] 0 unhandled effects",
    "08:41:03  [sql]   Durable Object WAL checkpoint ok",
    "08:41:04  [http]  GET /docs/ui-kit 200 (1.1ms)",
  ]);
  const [follow, setFollow] = React.useState(true);
  const [scrollPct, setScrollPct] = React.useState(100);
  const vpRef = React.useRef<HTMLDivElement>(null);

  React.useEffect(() => {
    if (follow && vpRef.current) {
      vpRef.current.scrollTop = vpRef.current.scrollHeight;
      setScrollPct(100);
    }
  }, [lines.length, follow]);

  useEmitSnapshot(onSnapshot, [
    {
      ref: "deploy-logs",
      component: "scroll_area",
      label: "Live deployment logs",
      role: "region",
      value: `${scrollPct}%`,
      state: { lineCount: String(lines.length), followToEnd: String(follow), scrollPct: String(scrollPct) },
      disabled: false,
      sensitive: false,
      actions: ["scrollToTop", "scrollToBottom"],
      src: "exp/ui/kit/scroll_area#deploy-logs",
    },
  ]);

  return (
    <div className="w-full max-w-[390px] space-y-2">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <button
          type="button"
          onClick={() =>
            setLines((prev) => [
              ...prev,
              `08:41:${String(5 + prev.length).padStart(2, "0")}  [http]  POST /api/act 200 (0.${(prev.length % 7) + 2}ms)`,
            ])
          }
          className={BTN_BASE}
        >
          <Plus className="h-3.5 w-3.5" />
          Append log line
        </button>
        <div className="flex items-center gap-1.5">
          <button type="button" onClick={() => setFollow((f) => !f)} className={PILL_BTN(follow)}>
            followToEnd: {String(follow)}
          </button>
          <button
            type="button"
            onClick={() => {
              setFollow(false);
              if (vpRef.current) vpRef.current.scrollTop = 0;
              setScrollPct(0);
            }}
            className={PILL_BTN(false)}
          >
            Top
          </button>
        </div>
      </div>

      <div
        ref={vpRef}
        onScroll={(e) => {
          const el = e.currentTarget;
          const max = Math.max(1, el.scrollHeight - el.clientHeight);
          const pct = Math.round((el.scrollTop / max) * 100);
          setScrollPct(pct);
          if (pct < 92 && follow) setFollow(false);
        }}
        className="h-[130px] overflow-y-auto rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-code)] p-3 font-mono text-[11px] leading-[1.65] text-[var(--ink-secondary)]"
      >
        {lines.map((l, idx) => (
          <div key={idx} className="whitespace-pre">
            {l}
          </div>
        ))}
      </div>
    </div>
  );
}

function computePageTokens(current: number, total: number): Array<number | "…"> {
  if (total <= 7) return Array.from({ length: total }, (_, i) => i + 1);
  if (current <= 4) return [1, 2, 3, 4, 5, "…", total];
  if (current >= total - 3) return [1, "…", total - 4, total - 3, total - 2, total - 1, total];
  return [1, "…", current - 1, current, current + 1, "…", total];
}

function PaginationDemo({ onSnapshot }: DemoProps) {
  const total = 12;
  const [page, setPage] = React.useState(6);
  const tokens = computePageTokens(page, total);

  useEmitSnapshot(onSnapshot, [
    {
      ref: "results-pagination",
      component: "pagination",
      label: "Results pagination",
      role: "navigation",
      value: String(page),
      state: { page: String(page), totalPages: String(total) },
      disabled: false,
      sensitive: false,
      actions: ["goToPage", "next", "prev"],
      src: "exp/ui/kit/pagination#results-pagination",
    },
  ]);

  return (
    <nav aria-label="Pagination" className="flex flex-col items-center gap-2.5">
      <div className="inline-flex items-center gap-1 rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] p-1 shadow-[var(--shadow-card)]">
        <button
          type="button"
          disabled={page <= 1}
          aria-label="Previous page"
          onClick={() => setPage((p) => Math.max(1, p - 1))}
          className="inline-flex h-8 w-8 items-center justify-center rounded-lg text-[var(--ink-secondary)] hover:bg-[var(--bg-hover)] disabled:opacity-35 cursor-pointer disabled:cursor-not-allowed"
        >
          <ChevronLeft className="h-4 w-4" />
        </button>

        {tokens.map((tok, i) =>
          tok === "…" ? (
            <span
              key={`e-${i}`}
              className="inline-flex h-8 w-8 items-center justify-center font-mono text-[12px] text-[var(--ink-muted)]"
            >
              …
            </span>
          ) : (
            <button
              key={tok}
              type="button"
              aria-current={tok === page ? "page" : undefined}
              onClick={() => setPage(tok)}
              className={`inline-flex h-8 w-8 items-center justify-center rounded-lg font-mono text-[12px] font-medium transition-colors cursor-pointer ${
                tok === page
                  ? "bg-[var(--ink-primary)] text-[var(--bg-canvas)]"
                  : "text-[var(--ink-secondary)] hover:bg-[var(--bg-hover)] hover:text-[var(--ink-primary)]"
              }`}
            >
              {tok}
            </button>
          )
        )}

        <button
          type="button"
          disabled={page >= total}
          aria-label="Next page"
          onClick={() => setPage((p) => Math.min(total, p + 1))}
          className="inline-flex h-8 w-8 items-center justify-center rounded-lg text-[var(--ink-secondary)] hover:bg-[var(--bg-hover)] disabled:opacity-35 cursor-pointer disabled:cursor-not-allowed"
        >
          <ChevronRight className="h-4 w-4" />
        </button>
      </div>
      <span className="font-mono text-[11px] text-[var(--ink-muted)]">
        page {page} of {total} · constant 7-slot width
      </span>
    </nav>
  );
}

function CarouselDemo({ onSnapshot }: DemoProps) {
  const slides = [
    { tag: "Target 1", title: "Web DOM", desc: "Hoisted templates + O(1) Selector · 1.026x Vanilla GeoMean." },
    { tag: "Target 2", title: "Request-isolated SSR", desc: "Rope concatenation with zero closures · 1.64M pages/sec." },
    { tag: "Target 3", title: "Native C99 Aether", desc: "Zero HTML, CSS, or JS strings · compiles with cc -std=c99 -O2." },
  ];
  const [index, setIndex] = React.useState(0);
  const [reducedMotion, setReducedMotion] = React.useState(false);

  React.useEffect(() => {
    if (reducedMotion) return;
    const id = window.setInterval(() => setIndex((i) => (i + 1) % slides.length), 3600);
    return () => window.clearInterval(id);
  }, [reducedMotion, slides.length]);

  useEmitSnapshot(onSnapshot, [
    {
      ref: "target-carousel",
      component: "carousel",
      label: "Compilation targets",
      role: "region",
      value: String(index),
      state: { activeIndex: String(index), slideTitle: slides[index].title, paused: String(reducedMotion) },
      disabled: false,
      sensitive: false,
      actions: ["next", "prev", "goTo"],
      src: "exp/ui/kit/carousel#target-carousel",
    },
  ]);

  return (
    <div
      aria-roledescription="carousel"
      tabIndex={0}
      onKeyDown={(e) => {
        if (e.key === "ArrowRight") setIndex((i) => (i + 1) % slides.length);
        if (e.key === "ArrowLeft") setIndex((i) => (i - 1 + slides.length) % slides.length);
      }}
      className="w-full max-w-[370px] space-y-3"
    >
      <div className="rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] p-4 shadow-[var(--shadow-card)]">
        <div className="font-mono text-[10.5px] uppercase tracking-wider text-[var(--accent-pure)]">
          {slides[index].tag}
        </div>
        <div className="mt-1 text-[15px] font-semibold text-[var(--ink-primary)]">
          {slides[index].title}
        </div>
        <p className="m-0 mt-1 text-[12.5px] leading-[1.5] text-[var(--ink-secondary)]">
          {slides[index].desc}
        </p>
      </div>

      <div className="flex items-center justify-between">
        <div className="flex items-center gap-1.5">
          <button
            type="button"
            aria-label="Previous slide"
            onClick={() => setIndex((i) => (i - 1 + slides.length) % slides.length)}
            className={`${BTN_BASE} h-7 w-7 p-0`}
          >
            <ArrowLeft className="h-3.5 w-3.5" />
          </button>
          <button
            type="button"
            aria-label="Next slide"
            onClick={() => setIndex((i) => (i + 1) % slides.length)}
            className={`${BTN_BASE} h-7 w-7 p-0`}
          >
            <ArrowRight className="h-3.5 w-3.5" />
          </button>
        </div>

        <div className="flex items-center gap-1.5">
          {slides.map((s, i) => (
            <button
              key={s.title}
              type="button"
              aria-label={`Go to slide ${i + 1}`}
              onClick={() => setIndex(i)}
              className={`h-2 rounded-full transition-all cursor-pointer ${
                i === index ? "w-5 bg-[var(--ink-primary)]" : "w-2 bg-[var(--border-strong)]"
              }`}
            />
          ))}
        </div>

        <button
          type="button"
          onClick={() => setReducedMotion((r) => !r)}
          className={PILL_BTN(reducedMotion)}
        >
          {reducedMotion ? "Paused" : "Auto-play"}
        </button>
      </div>
    </div>
  );
}

// ============================================================================
// 5. FORMS & INPUTS (9)
// ============================================================================

function evalPasswordStrength(pwd: string): { score: number; label: "Empty" | "Weak" | "Fair" | "Good" | "Strong" } {
  const n = pwd.length;
  if (n === 0) return { score: 0, label: "Empty" };
  let classes = 0;
  if (/[a-z]/.test(pwd)) classes++;
  if (/[A-Z]/.test(pwd)) classes++;
  if (/[0-9]/.test(pwd)) classes++;
  if (/[^a-zA-Z0-9]/.test(pwd)) classes++;
  if (n < 6) return { score: 1, label: "Weak" };
  if (n >= 12 && classes >= 3) return { score: 4, label: "Strong" };
  if (n >= 8 && classes >= 3) return { score: 3, label: "Good" };
  if (n >= 8 && classes >= 2) return { score: 2, label: "Fair" };
  return { score: 1, label: "Weak" };
}

function FormDemo({ onSnapshot }: DemoProps) {
  const [slug, setSlug] = React.useState("edge-kv");
  const [secret, setSecret] = React.useState("whsec_live_9821a");
  const [errors, setErrors] = React.useState<{ slug?: string; secret?: string }>({});
  const [submitted, setSubmitted] = React.useState(false);

  const validate = (s: string, sec: string) => {
    const next: { slug?: string; secret?: string } = {};
    if (!/^[a-z0-9-]{3,40}$/.test(s)) {
      next.slug = "Use 3–40 lowercase letters, digits, or hyphens.";
    }
    if (sec.length < 8) {
      next.secret = "Webhook secret must be at least 8 characters.";
    }
    return next;
  };

  useEmitSnapshot(onSnapshot, [
    {
      ref: "create-project-form",
      component: "form",
      label: "Create project",
      role: "form",
      value: submitted ? "submitted" : "editing",
      state: {
        slug,
        webhookSecret: "[REDACTED]",
        valid: String(Object.keys(errors).length === 0),
        submitted: String(submitted),
      },
      disabled: false,
      sensitive: true,
      actions: ["setField", "submit", "reset"],
      src: "exp/ui/kit/form#create-project-form",
    },
  ]);

  return (
    <form
      onSubmit={(e) => {
        e.preventDefault();
        const errs = validate(slug, secret);
        setErrors(errs);
        setSubmitted(Object.keys(errs).length === 0);
      }}
      className="w-full max-w-[330px] rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] p-4 shadow-[var(--shadow-card)] space-y-3"
    >
      <div className="space-y-1">
        <label htmlFor="form-slug" className="text-[12px] font-medium text-[var(--ink-primary)]">
          Project slug
        </label>
        <input
          id="form-slug"
          type="text"
          value={slug}
          aria-invalid={Boolean(errors.slug)}
          onChange={(e) => {
            setSlug(e.target.value);
            setSubmitted(false);
          }}
          className={`${INPUT_BASE} font-mono text-[12.5px] ${errors.slug ? "border-[var(--accent-danger)]" : ""}`}
        />
        {errors.slug && (
          <div className="text-[11px] text-[var(--accent-danger)]">{errors.slug}</div>
        )}
      </div>

      <div className="space-y-1">
        <div className="flex items-center justify-between">
          <label htmlFor="form-secret" className="text-[12px] font-medium text-[var(--ink-primary)]">
            Webhook secret
          </label>
          <span className="font-mono text-[10px] text-[var(--accent-error)]">[REDACTED]</span>
        </div>
        <input
          id="form-secret"
          type="password"
          value={secret}
          aria-invalid={Boolean(errors.secret)}
          onChange={(e) => {
            setSecret(e.target.value);
            setSubmitted(false);
          }}
          className={`${INPUT_BASE} font-mono text-[12.5px] ${errors.secret ? "border-[var(--accent-danger)]" : ""}`}
        />
        {errors.secret && (
          <div className="text-[11px] text-[var(--accent-danger)]">{errors.secret}</div>
        )}
      </div>

      <div className="flex items-center justify-between pt-1">
        <span className="font-mono text-[11px] text-[var(--accent-pure)]">
          {submitted ? "Validated & created!" : ""}
        </span>
        <button type="submit" className={BTN_SOLID}>
          Create project
        </button>
      </div>
    </form>
  );
}

function FieldDemo({ onSnapshot }: DemoProps) {
  const [email, setEmail] = React.useState("ada@zeron.sh");
  const [forceInvalid, setForceInvalid] = React.useState(false);
  const invalid = forceInvalid || !email.includes("@");

  useEmitSnapshot(onSnapshot, [
    {
      ref: "fld-email",
      component: "field",
      label: "Work email",
      role: "group",
      value: email,
      state: {
        controlId: "fld-email-input",
        ariaInvalid: String(invalid),
        ariaDescribedBy: invalid ? "fld-email-error" : "fld-email-desc",
      },
      disabled: false,
      sensitive: false,
      actions: [],
      src: "exp/ui/kit/field#fld-email",
    },
  ]);

  return (
    <div className="w-full max-w-[320px] space-y-3">
      <div className="space-y-1.5">
        <div className="flex items-center justify-between">
          <label htmlFor="fld-email-input" className="text-[12.5px] font-medium text-[var(--ink-primary)]">
            Work email <span className="text-[var(--accent-danger)]">*</span>
          </label>
          <button
            type="button"
            onClick={() => setForceInvalid((v) => !v)}
            className={PILL_BTN(invalid)}
          >
            aria-invalid: {String(invalid)}
          </button>
        </div>
        <input
          id="fld-email-input"
          type="email"
          value={email}
          aria-invalid={invalid}
          aria-describedby={invalid ? "fld-email-error" : "fld-email-desc"}
          onChange={(e) => setEmail(e.target.value)}
          className={`${INPUT_BASE} ${invalid ? "border-[var(--accent-danger)]" : ""}`}
        />
        {invalid ? (
          <p id="fld-email-error" role="alert" className="m-0 text-[11.5px] text-[var(--accent-danger)]">
            Enter a valid work email address.
          </p>
        ) : (
          <p id="fld-email-desc" className="m-0 text-[11.5px] text-[var(--ink-muted)]">
            Receives zero-downtime deployment notifications.
          </p>
        )}
      </div>
    </div>
  );
}

function InputDemo({ onSnapshot }: DemoProps) {
  const [value, setValue] = React.useState("docs.exp.zeron.sh");

  useEmitSnapshot(onSnapshot, [
    {
      ref: "custom-domain",
      component: "input",
      label: "Custom domain",
      role: "textbox",
      value,
      state: { value, filled: String(value.length > 0), clearable: "true" },
      disabled: false,
      sensitive: false,
      actions: ["setValue", "clear"],
      src: "exp/ui/kit/input#custom-domain",
    },
  ]);

  return (
    <div className="w-full max-w-[300px] space-y-1.5">
      <div className="flex items-center justify-between">
        <label htmlFor="demo-domain-inp" className="text-[12px] font-medium text-[var(--ink-secondary)]">
          Custom domain (Esc clears)
        </label>
        <span className="font-mono text-[10.5px] text-[var(--ink-muted)]">{value.length} chars</span>
      </div>
      <div className="relative">
        <input
          id="demo-domain-inp"
          type="text"
          value={value}
          onChange={(e) => setValue(e.target.value)}
          onKeyDown={(e) => {
            if (e.key === "Escape") setValue("");
          }}
          placeholder="docs.example.com"
          className={`${INPUT_BASE} pr-8 font-mono text-[12.5px]`}
        />
        {value.length > 0 && (
          <button
            type="button"
            aria-label="Clear domain"
            onClick={() => setValue("")}
            className="absolute right-2 top-1/2 -translate-y-1/2 inline-flex h-5 w-5 items-center justify-center rounded text-[var(--ink-muted)] hover:bg-[var(--bg-hover)] hover:text-[var(--ink-primary)] cursor-pointer"
          >
            <X className="h-3.5 w-3.5" />
          </button>
        )}
      </div>
    </div>
  );
}

function TextareaDemo({ onSnapshot }: DemoProps) {
  const [text, setText] = React.useState("Shipped 58 portable UI primitives.\nZero web_dom imports in core.");
  const [savedCount, setSavedCount] = React.useState(0);
  const rows = Math.max(2, Math.min(6, text.split("\n").length));

  useEmitSnapshot(onSnapshot, [
    {
      ref: "release-notes",
      component: "textarea",
      label: "Release notes",
      role: "textbox",
      value: text,
      state: { rows: String(rows), chars: String(text.length), submits: String(savedCount) },
      disabled: false,
      sensitive: false,
      actions: ["setValue", "clear"],
      src: "exp/ui/kit/textarea#release-notes",
    },
  ]);

  return (
    <div className="w-full max-w-[350px] space-y-1.5">
      <div className="flex items-center justify-between text-[12px]">
        <label htmlFor="demo-ta" className="font-medium text-[var(--ink-secondary)]">
          Release notes (⌘↵ submits)
        </label>
        <span className="font-mono text-[10.5px] text-[var(--ink-muted)]">
          rows: {rows}/6 {savedCount > 0 ? `· saved ×${savedCount}` : ""}
        </span>
      </div>
      <textarea
        id="demo-ta"
        rows={rows}
        value={text}
        onChange={(e) => setText(e.target.value)}
        onKeyDown={(e) => {
          if ((e.metaKey || e.ctrlKey) && e.key === "Enter") {
            e.preventDefault();
            setSavedCount((c) => c + 1);
          }
        }}
        className="w-full resize-none rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] p-3 text-[12.5px] leading-[1.55] text-[var(--ink-primary)] focus:border-[var(--border-strong)] focus:outline-none"
      />
    </div>
  );
}

function NumberInputDemo({ onSnapshot }: DemoProps) {
  const [val, setVal] = React.useState(8080);
  const clamp = (n: number) => Math.max(1024, Math.min(65535, n));

  useEmitSnapshot(onSnapshot, [
    {
      ref: "server-port",
      component: "number-input",
      label: "HTTP Port",
      role: "spinbutton",
      value: String(val),
      state: { value: String(val), min: "1024", max: "65535", step: "1" },
      disabled: false,
      sensitive: false,
      actions: ["setValue", "increment", "decrement"],
      src: "exp/ui/kit/number_input#server-port",
    },
  ]);

  return (
    <div className="flex flex-col items-center gap-2.5">
      <span className="text-[12px] font-medium text-[var(--ink-secondary)]">
        HTTP Port (Arrow / Shift×10 / Home / End)
      </span>
      <div className="inline-flex items-center overflow-hidden rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)]">
        <button
          type="button"
          aria-label="Decrement port"
          disabled={val <= 1024}
          onClick={() => setVal((v) => clamp(v - 1))}
          className="inline-flex h-9 w-9 items-center justify-center border-r border-[var(--border-hairline)] text-[var(--ink-secondary)] hover:bg-[var(--bg-hover)] disabled:opacity-35 cursor-pointer"
        >
          <Minus className="h-3.5 w-3.5" />
        </button>
        <input
          type="text"
          inputMode="numeric"
          role="spinbutton"
          aria-label="HTTP Port"
          aria-valuemin={1024}
          aria-valuemax={65535}
          aria-valuenow={val}
          value={val}
          onChange={(e) => {
            const parsed = Number.parseInt(e.target.value, 10);
            if (!Number.isNaN(parsed)) setVal(parsed);
          }}
          onBlur={() => setVal((v) => clamp(v))}
          onKeyDown={(e) => {
            const mult = e.shiftKey ? 10 : 1;
            if (e.key === "ArrowUp") {
              e.preventDefault();
              setVal((v) => clamp(v + mult));
            } else if (e.key === "ArrowDown") {
              e.preventDefault();
              setVal((v) => clamp(v - mult));
            } else if (e.key === "Home") {
              e.preventDefault();
              setVal(1024);
            } else if (e.key === "End") {
              e.preventDefault();
              setVal(65535);
            }
          }}
          className="h-9 w-[104px] bg-transparent text-center font-mono text-[13px] tabular-nums text-[var(--ink-primary)] focus:outline-none"
        />
        <button
          type="button"
          aria-label="Increment port"
          disabled={val >= 65535}
          onClick={() => setVal((v) => clamp(v + 1))}
          className="inline-flex h-9 w-9 items-center justify-center border-l border-[var(--border-hairline)] text-[var(--ink-secondary)] hover:bg-[var(--bg-hover)] disabled:opacity-35 cursor-pointer"
        >
          <Plus className="h-3.5 w-3.5" />
        </button>
      </div>
    </div>
  );
}

function PasswordInputDemo({ onSnapshot }: DemoProps) {
  const [val, setVal] = React.useState("Exp#Edge2026!");
  const [revealed, setRevealed] = React.useState(false);
  const strength = evalPasswordStrength(val);

  // ALWAYS strictly redacted in Agent Snapshot!
  useEmitSnapshot(onSnapshot, [
    {
      ref: "signing-secret",
      component: "password-input",
      label: "Signing secret",
      role: "textbox",
      value: "[REDACTED]",
      state: {
        value: "[REDACTED]",
        revealed: "[REDACTED]",
        strength: "[REDACTED]",
      },
      disabled: false,
      sensitive: true,
      actions: ["setValue", "toggleVisibility"],
      src: "exp/ui/kit/password_input#signing-secret",
    },
  ]);

  const barColor =
    strength.score >= 4
      ? "bg-[var(--accent-pure)]"
      : strength.score === 3
        ? "bg-[var(--accent-effect)]"
        : strength.score === 2
          ? "bg-[var(--accent-error)]"
          : "bg-[var(--accent-danger)]";

  return (
    <div className="w-full max-w-[320px] space-y-2.5">
      <div className="flex items-center justify-between">
        <label htmlFor="demo-pwd" className="text-[12.5px] font-medium text-[var(--ink-primary)]">
          Signing secret
        </label>
        <span className="inline-flex items-center gap-1 rounded border border-[var(--accent-error-border)] bg-[var(--accent-error-bg)] px-1.5 py-0.5 font-mono text-[10px] font-semibold text-[var(--accent-error)]">
          <ShieldCheck className="h-3 w-3" />
          [REDACTED]
        </span>
      </div>

      <div className="relative">
        <input
          id="demo-pwd"
          type={revealed ? "text" : "password"}
          value={val}
          onChange={(e) => setVal(e.target.value)}
          placeholder="Enter secret…"
          className={`${INPUT_BASE} pr-10 font-mono text-[12.5px]`}
        />
        <button
          type="button"
          aria-label={revealed ? "Hide password" : "Show password"}
          aria-pressed={revealed}
          onClick={() => setRevealed((r) => !r)}
          className="absolute right-2 top-1/2 -translate-y-1/2 inline-flex h-6 w-6 items-center justify-center rounded text-[var(--ink-muted)] hover:bg-[var(--bg-hover)] hover:text-[var(--ink-primary)] cursor-pointer"
        >
          {revealed ? <EyeOff className="h-3.5 w-3.5" /> : <Eye className="h-3.5 w-3.5" />}
        </button>
      </div>

      <div className="space-y-1">
        <div className="grid grid-cols-4 gap-1">
          {[1, 2, 3, 4].map((step) => (
            <div
              key={step}
              className={`h-1.5 rounded-full transition-colors ${
                strength.score >= step ? barColor : "bg-[var(--bg-active)]"
              }`}
            />
          ))}
        </div>
        <div className="flex items-center justify-between font-mono text-[11px] text-[var(--ink-muted)]">
          <span>Strength: {strength.label}</span>
          <span>AgentBridge sees: [REDACTED]</span>
        </div>
      </div>
    </div>
  );
}

function OtpInputDemo({ onSnapshot }: DemoProps) {
  const [digits, setDigits] = React.useState<string[]>(["4", "8", "", "", "", ""]);
  const refs = React.useRef<Array<HTMLInputElement | null>>([]);
  const complete = digits.every((d) => d.length === 1);

  const pasteCode = (code: string) => {
    const clean = code.replace(/\D/g, "").slice(0, 6).split("");
    setDigits(Array.from({ length: 6 }, (_, i) => clean[i] ?? ""));
    refs.current[Math.min(5, clean.length)]?.focus();
  };

  useEmitSnapshot(onSnapshot, [
    {
      ref: "mfa-otp",
      component: "otp-input",
      label: "6-digit verification code",
      role: "group",
      value: "[REDACTED]",
      state: {
        code: "[REDACTED]",
        complete: "[REDACTED]",
      },
      disabled: false,
      sensitive: true,
      actions: ["setCode", "clear"],
      src: "exp/ui/kit/otp_input#mfa-otp",
    },
  ]);

  return (
    <div className="flex flex-col items-center gap-3">
      <div className="flex items-center gap-1.5" role="group" aria-label="Verification code">
        {digits.map((d, idx) => (
          <React.Fragment key={idx}>
            {idx === 3 && <span className="px-1 font-mono text-[var(--ink-muted)]">—</span>}
            <input
              ref={(el) => {
                refs.current[idx] = el;
              }}
              type="text"
              inputMode="numeric"
              maxLength={1}
              aria-label={`Digit ${idx + 1}`}
              value={d}
              onPaste={(e) => {
                e.preventDefault();
                pasteCode(e.clipboardData.getData("text"));
              }}
              onChange={(e) => {
                const ch = e.target.value.replace(/\D/g, "").slice(-1);
                setDigits((prev) => prev.map((v, i) => (i === idx ? ch : v)));
                if (ch && idx < 5) refs.current[idx + 1]?.focus();
              }}
              onKeyDown={(e) => {
                if (e.key === "Backspace" && !digits[idx] && idx > 0) {
                  refs.current[idx - 1]?.focus();
                } else if (e.key === "ArrowLeft" && idx > 0) {
                  refs.current[idx - 1]?.focus();
                } else if (e.key === "ArrowRight" && idx < 5) {
                  refs.current[idx + 1]?.focus();
                }
              }}
              className={`h-11 w-9 rounded-lg border text-center font-mono text-[15px] font-semibold text-[var(--ink-primary)] bg-[var(--bg-surface)] transition-colors focus:border-[var(--accent-effect)] focus:outline-none ${
                d ? "border-[var(--border-strong)]" : "border-[var(--border-hairline)]"
              }`}
            />
          </React.Fragment>
        ))}
      </div>

      <div className="flex items-center gap-2">
        <button type="button" onClick={() => pasteCode("482910")} className={BTN_BASE}>
          Paste 482910
        </button>
        <button
          type="button"
          onClick={() => {
            setDigits(["", "", "", "", "", ""]);
            refs.current[0]?.focus();
          }}
          className={PILL_BTN(false)}
        >
          Clear
        </button>
        {complete && (
          <span className="font-mono text-[11px] text-[var(--accent-pure)]">onComplete fired</span>
        )}
      </div>
    </div>
  );
}

function FileInputDemo({ onSnapshot }: DemoProps) {
  type FileItem = { id: string; name: string; sizeKb: number };
  const [files, setFiles] = React.useState<FileItem[]>([
    { id: "f-1", name: "ui_app.exp", sizeKb: 18 },
  ]);
  const [rejection, setRejection] = React.useState<string | null>(null);
  const inputRef = React.useRef<HTMLInputElement>(null);

  const tryAdd = (name: string, sizeBytes: number) => {
    setRejection(null);
    if (!name.endsWith(".exp") && !name.endsWith(".json")) {
      setRejection(`InvalidType: ${name} (accepts .exp, .json)`);
      return;
    }
    if (sizeBytes > 5 * 1024 * 1024) {
      setRejection(`TooLarge: ${name} exceeds 5 MB limit`);
      return;
    }
    if (files.length >= 4) {
      setRejection("TooManyFiles: maxFiles is 4");
      return;
    }
    setFiles((prev) => [
      ...prev,
      { id: `f-${Date.now()}-${prev.length}`, name, sizeKb: Math.max(1, Math.round(sizeBytes / 1024)) },
    ]);
  };

  useEmitSnapshot(onSnapshot, [
    {
      ref: "module-files",
      component: "file-input",
      label: "Module upload queue",
      role: "region",
      value: String(files.length),
      state: {
        files: files.map((f) => f.name).join(",") || "empty",
        lastRejection: rejection ?? "none",
      },
      disabled: false,
      sensitive: false,
      actions: ["addFiles", "removeFile", "clear"],
      src: "exp/ui/kit/file_input#module-files",
    },
  ]);

  return (
    <div className="w-full max-w-[380px] space-y-2.5">
      <div
        onDragOver={(e) => e.preventDefault()}
        onDrop={(e) => {
          e.preventDefault();
          const f = e.dataTransfer.files[0];
          if (f) tryAdd(f.name, f.size);
        }}
        className="flex flex-col items-center gap-2 rounded-xl border border-dashed border-[var(--border-strong)] bg-[var(--bg-surface)] p-4 text-center"
      >
        <Upload className="h-4 w-4 text-[var(--ink-muted)]" />
        <div className="text-[12px] text-[var(--ink-secondary)]">
          Drop <code className="font-mono">.exp</code> or <code className="font-mono">.json</code> (max 5 MB)
        </div>
        <input
          ref={inputRef}
          type="file"
          className="hidden"
          onChange={(e) => {
            const f = e.target.files?.[0];
            if (f) tryAdd(f.name, f.size);
          }}
        />
        <div className="flex flex-wrap items-center justify-center gap-1.5 pt-1">
          <button type="button" onClick={() => inputRef.current?.click()} className={BTN_BASE}>
            Browse…
          </button>
          <button type="button" onClick={() => tryAdd("router.exp", 14 * 1024)} className={PILL_BTN(false)}>
            + router.exp
          </button>
          <button type="button" onClick={() => tryAdd("huge.exp", 8.2 * 1024 * 1024)} className={PILL_BTN(false)}>
            + 8.2MB (TooLarge)
          </button>
          <button type="button" onClick={() => tryAdd("notes.pdf", 40 * 1024)} className={PILL_BTN(false)}>
            + notes.pdf
          </button>
        </div>
      </div>

      {rejection && (
        <div className="rounded-lg border border-[var(--accent-danger-border)] bg-[var(--accent-danger-bg)] px-3 py-1.5 font-mono text-[11px] text-[var(--accent-danger)]">
          {rejection}
        </div>
      )}

      <div className="space-y-1">
        {files.map((f) => (
          <div
            key={f.id}
            className="flex items-center justify-between rounded-lg border border-[var(--border-hairline)] bg-[var(--bg-surface)] px-3 py-1.5 font-mono text-[11.5px]"
          >
            <span className="text-[var(--ink-primary)]">{f.name}</span>
            <div className="flex items-center gap-2">
              <span className="text-[var(--ink-muted)]">{f.sizeKb} KB</span>
              <button
                type="button"
                aria-label={`Remove ${f.name}`}
                onClick={() => setFiles((prev) => prev.filter((x) => x.id !== f.id))}
                className="text-[var(--ink-muted)] hover:text-[var(--accent-danger)] cursor-pointer"
              >
                <X className="h-3.5 w-3.5" />
              </button>
            </div>
          </div>
        ))}
      </div>
    </div>
  );
}

function TokenInputDemo({ onSnapshot }: DemoProps) {
  const [tokens, setTokens] = React.useState(["edge", "aether-c99", "zero-dom"]);
  const [draft, setDraft] = React.useState("");
  const [armedIdx, setArmedIdx] = React.useState<number | null>(null);

  const commit = (raw: string) => {
    const clean = raw.trim().toLowerCase();
    if (!clean) return;
    if (!tokens.includes(clean)) {
      setTokens((prev) => [...prev, clean]);
    }
    setDraft("");
    setArmedIdx(null);
  };

  useEmitSnapshot(onSnapshot, [
    {
      ref: "release-tags",
      component: "token-input",
      label: "Release tags",
      role: "group",
      value: tokens.join(","),
      state: { tokens: tokens.join(","), draft },
      disabled: false,
      sensitive: false,
      actions: ["addToken", "removeToken", "setInput", "clear"],
      src: "exp/ui/kit/token_input#release-tags",
    },
  ]);

  return (
    <div className="w-full max-w-[360px] space-y-1.5">
      <span className="text-[12px] font-medium text-[var(--ink-secondary)]">
        Tags (Enter adds · Backspace ×2 removes last)
      </span>
      <div className="flex flex-wrap items-center gap-1.5 rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] p-2 focus-within:border-[var(--border-strong)]">
        {tokens.map((tok, idx) => (
          <span
            key={tok}
            className={`inline-flex items-center gap-1 rounded-md border px-2 py-0.5 font-mono text-[11.5px] ${
              armedIdx === idx
                ? "border-[var(--accent-danger)] bg-[var(--accent-danger-bg)] text-[var(--accent-danger)]"
                : "border-[var(--border-hairline)] bg-[var(--bg-active)] text-[var(--ink-primary)]"
            }`}
          >
            {tok}
            <button
              type="button"
              aria-label={`Remove ${tok}`}
              onClick={() => setTokens((prev) => prev.filter((x) => x !== tok))}
              className="text-[var(--ink-muted)] hover:text-[var(--ink-primary)] cursor-pointer"
            >
              <X className="h-3 w-3" />
            </button>
          </span>
        ))}
        <input
          type="text"
          value={draft}
          onChange={(e) => {
            setDraft(e.target.value);
            setArmedIdx(null);
          }}
          onKeyDown={(e) => {
            if (e.key === "Enter" || e.key === ",") {
              e.preventDefault();
              commit(draft);
            } else if (e.key === "Backspace" && draft === "" && tokens.length > 0) {
              e.preventDefault();
              if (armedIdx === tokens.length - 1) {
                setTokens((prev) => prev.slice(0, -1));
                setArmedIdx(null);
              } else {
                setArmedIdx(tokens.length - 1);
              }
            }
          }}
          placeholder="Add tag…"
          className="min-w-[90px] flex-1 bg-transparent px-1 py-0.5 text-[12.5px] text-[var(--ink-primary)] placeholder:text-[var(--ink-muted)] focus:outline-none"
        />
      </div>
    </div>
  );
}

// ============================================================================
// 6. PICKERS & MEDIA (10)
// ============================================================================

function daysInMonth(year: number, month: number): number {
  return new Date(year, month, 0).getDate();
}

function pad2(n: number): string {
  return String(n).padStart(2, "0");
}

function DateInputDemo({ onSnapshot }: DemoProps) {
  const [year, setYear] = React.useState(2024);
  const [month, setMonth] = React.useState(2);
  const [day, setDay] = React.useState(29);
  const segRefs = React.useRef<Array<HTMLButtonElement | null>>([]);

  const maxDay = daysInMonth(year, month);
  const clampedDay = Math.min(day, maxDay);
  const iso = `${year}-${pad2(month)}-${pad2(clampedDay)}`;

  const adjust = (seg: "year" | "month" | "day", delta: number) => {
    if (seg === "year") {
      const ny = Math.max(1970, Math.min(2099, year + delta));
      setYear(ny);
      setDay((d) => Math.min(d, daysInMonth(ny, month)));
    } else if (seg === "month") {
      const nm = ((month - 1 + delta + 12) % 12) + 1;
      setMonth(nm);
      setDay((d) => Math.min(d, daysInMonth(year, nm)));
    } else {
      const md = daysInMonth(year, month);
      const nd = ((clampedDay - 1 + delta + md) % md) + 1;
      setDay(nd);
    }
  };

  useEmitSnapshot(onSnapshot, [
    {
      ref: "launch-date",
      component: "date-input",
      label: "Launch date",
      role: "group",
      value: iso,
      state: { isoDate: iso, leapYear: String((year % 4 === 0 && year % 100 !== 0) || year % 400 === 0) },
      disabled: false,
      sensitive: false,
      actions: ["setDate"],
      src: "exp/ui/kit/date_input#launch-date",
    },
  ]);

  const segments: Array<{ key: "year" | "month" | "day"; text: string; aria: string }> = [
    { key: "year", text: String(year), aria: "Year" },
    { key: "month", text: pad2(month), aria: "Month" },
    { key: "day", text: pad2(clampedDay), aria: "Day" },
  ];

  return (
    <div className="flex flex-col items-center gap-3">
      <div
        role="group"
        aria-label="Launch date"
        className="inline-flex items-center gap-1 rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] px-3 py-2 font-mono text-[14px] shadow-[var(--shadow-card)]"
      >
        {segments.map((seg, idx) => (
          <React.Fragment key={seg.key}>
            {idx > 0 && <span className="text-[var(--ink-muted)]">-</span>}
            <button
              ref={(el) => {
                segRefs.current[idx] = el;
              }}
              type="button"
              role="spinbutton"
              aria-label={seg.aria}
              aria-valuenow={Number(seg.text)}
              onClick={() => adjust(seg.key, 1)}
              onKeyDown={(e) => {
                if (e.key === "ArrowUp") {
                  e.preventDefault();
                  adjust(seg.key, 1);
                } else if (e.key === "ArrowDown") {
                  e.preventDefault();
                  adjust(seg.key, -1);
                } else if (e.key === "ArrowRight") {
                  e.preventDefault();
                  segRefs.current[(idx + 1) % 3]?.focus();
                } else if (e.key === "ArrowLeft") {
                  e.preventDefault();
                  segRefs.current[(idx + 2) % 3]?.focus();
                }
              }}
              className="rounded-md px-2 py-0.5 tabular-nums text-[var(--ink-primary)] hover:bg-[var(--bg-hover)] focus:bg-[var(--accent-effect-bg)] focus:text-[var(--accent-effect)] cursor-pointer"
            >
              {seg.text}
            </button>
          </React.Fragment>
        ))}
      </div>
      <span className="font-mono text-[11px] text-[var(--ink-muted)]">
        ISO: {iso} · Feb days: {daysInMonth(year, 2)} (ArrowUp/Down on Year!)
      </span>
    </div>
  );
}

function TimeInputDemo({ onSnapshot }: DemoProps) {
  const [hour24, setHour24] = React.useState(14);
  const [minute, setMinute] = React.useState(30);
  const [hour12Mode, setHour12Mode] = React.useState(true);

  const isPm = hour24 >= 12;
  const displayHour = hour12Mode ? (hour24 % 12 === 0 ? 12 : hour24 % 12) : hour24;
  const formatted24 = `${pad2(hour24)}:${pad2(minute)}`;

  useEmitSnapshot(onSnapshot, [
    {
      ref: "deploy-time",
      component: "time-input",
      label: "Maintenance window",
      role: "group",
      value: formatted24,
      state: { time24: formatted24, hour12: String(hour12Mode), period: isPm ? "PM" : "AM" },
      disabled: false,
      sensitive: false,
      actions: ["setTime"],
      src: "exp/ui/kit/time_input#deploy-time",
    },
  ]);

  return (
    <div className="flex flex-col items-center gap-3">
      <div className="inline-flex items-center gap-1 rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] px-3 py-2 font-mono text-[14px] shadow-[var(--shadow-card)]">
        <button
          type="button"
          role="spinbutton"
          aria-label="Hour"
          aria-valuenow={displayHour}
          onClick={() => setHour24((h) => (h + 1) % 24)}
          onKeyDown={(e) => {
            if (e.key === "ArrowUp") {
              e.preventDefault();
              setHour24((h) => (h + 1) % 24);
            } else if (e.key === "ArrowDown") {
              e.preventDefault();
              setHour24((h) => (h + 23) % 24);
            }
          }}
          className="rounded-md px-2 py-0.5 tabular-nums text-[var(--ink-primary)] hover:bg-[var(--bg-hover)] cursor-pointer"
        >
          {pad2(displayHour)}
        </button>
        <span className="text-[var(--ink-muted)]">:</span>
        <button
          type="button"
          role="spinbutton"
          aria-label="Minute"
          aria-valuenow={minute}
          onClick={() => setMinute((m) => (m + 5) % 60)}
          onKeyDown={(e) => {
            if (e.key === "ArrowUp") {
              e.preventDefault();
              setMinute((m) => (m + 1) % 60);
            } else if (e.key === "ArrowDown") {
              e.preventDefault();
              setMinute((m) => (m + 59) % 60);
            }
          }}
          className="rounded-md px-2 py-0.5 tabular-nums text-[var(--ink-primary)] hover:bg-[var(--bg-hover)] cursor-pointer"
        >
          {pad2(minute)}
        </button>
        {hour12Mode && (
          <button
            type="button"
            aria-label="AM or PM"
            onClick={() => setHour24((h) => (h + 12) % 24)}
            onKeyDown={(e) => {
              if (e.key.toLowerCase() === "a") setHour24((h) => h % 12);
              if (e.key.toLowerCase() === "p") setHour24((h) => (h % 12) + 12);
            }}
            className="ml-1 rounded-md border border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-2 py-0.5 text-[12px] text-[var(--accent-effect)] hover:bg-[var(--bg-hover)] cursor-pointer"
          >
            {isPm ? "PM" : "AM"}
          </button>
        )}
      </div>

      <div className="flex items-center gap-2">
        <button type="button" onClick={() => setHour12Mode(true)} className={PILL_BTN(hour12Mode)}>
          12h
        </button>
        <button type="button" onClick={() => setHour12Mode(false)} className={PILL_BTN(!hour12Mode)}>
          24h ({formatted24})
        </button>
      </div>
    </div>
  );
}

const MONTH_NAMES = [
  "January", "February", "March", "April", "May", "June",
  "July", "August", "September", "October", "November", "December",
];

function CalendarDemo({ onSnapshot }: DemoProps) {
  const [year, setYear] = React.useState(2026);
  const [month, setMonth] = React.useState(12); // 1-12
  const [mode, setMode] = React.useState<"single" | "range">("range");
  const [startIso, setStartIso] = React.useState<string>("2026-12-08");
  const [endIso, setEndIso] = React.useState<string | null>("2026-12-14");

  const firstDow = new Date(year, month - 1, 1).getDay();
  const numDays = daysInMonth(year, month);
  const cells: Array<{ iso: string; day: number; outside: boolean }> = [];
  const prevMonthDays = daysInMonth(month === 1 ? year - 1 : year, month === 1 ? 12 : month - 1);

  for (let i = 0; i < firstDow; i++) {
    const d = prevMonthDays - firstDow + i + 1;
    const py = month === 1 ? year - 1 : year;
    const pm = month === 1 ? 12 : month - 1;
    cells.push({ iso: `${py}-${pad2(pm)}-${pad2(d)}`, day: d, outside: true });
  }
  for (let d = 1; d <= numDays; d++) {
    cells.push({ iso: `${year}-${pad2(month)}-${pad2(d)}`, day: d, outside: false });
  }
  while (cells.length < 42) {
    const d = cells.length - firstDow - numDays + 1;
    const ny = month === 12 ? year + 1 : year;
    const nm = month === 12 ? 1 : month + 1;
    cells.push({ iso: `${ny}-${pad2(nm)}-${pad2(d)}`, day: d, outside: true });
  }

  const pick = (iso: string) => {
    if (mode === "single") {
      setStartIso(iso);
      setEndIso(null);
      return;
    }
    if (!startIso || endIso) {
      setStartIso(iso);
      setEndIso(null);
    } else if (iso < startIso) {
      setEndIso(startIso);
      setStartIso(iso);
    } else {
      setEndIso(iso);
    }
  };

  const stepMonth = (delta: number) => {
    const m0 = month - 1 + delta;
    const nextDate = new Date(year, m0, 1);
    setYear(nextDate.getFullYear());
    setMonth(nextDate.getMonth() + 1);
  };

  const valueSummary = mode === "range" && endIso ? `${startIso}..${endIso}` : startIso;

  useEmitSnapshot(onSnapshot, [
    {
      ref: "release-cal",
      component: "calendar",
      label: "Release calendar",
      role: "grid",
      value: valueSummary,
      state: { mode, month: `${year}-${pad2(month)}`, selected: valueSummary },
      disabled: false,
      sensitive: false,
      actions: ["selectDate", "nextMonth", "prevMonth"],
      src: "exp/ui/kit/calendar#release-cal",
    },
  ]);

  return (
    <div className="w-full max-w-[300px] space-y-2.5">
      <div className="flex items-center justify-between">
        <span className="font-mono text-[11px] text-[var(--ink-muted)]">{valueSummary}</span>
        <div className="flex gap-1">
          <button
            type="button"
            onClick={() => {
              setMode("single");
              setEndIso(null);
            }}
            className={PILL_BTN(mode === "single")}
          >
            Single
          </button>
          <button type="button" onClick={() => setMode("range")} className={PILL_BTN(mode === "range")}>
            Range
          </button>
        </div>
      </div>

      <div className="rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] p-3 shadow-[var(--shadow-card)]">
        <div className="mb-2 flex items-center justify-between">
          <button
            type="button"
            aria-label="Previous month"
            onClick={() => stepMonth(-1)}
            className="inline-flex h-7 w-7 items-center justify-center rounded-md text-[var(--ink-muted)] hover:bg-[var(--bg-hover)] hover:text-[var(--ink-primary)] cursor-pointer"
          >
            <ChevronLeft className="h-4 w-4" />
          </button>
          <span className="text-[12.5px] font-semibold text-[var(--ink-primary)]">
            {MONTH_NAMES[month - 1]} {year}
          </span>
          <button
            type="button"
            aria-label="Next month"
            onClick={() => stepMonth(1)}
            className="inline-flex h-7 w-7 items-center justify-center rounded-md text-[var(--ink-muted)] hover:bg-[var(--bg-hover)] hover:text-[var(--ink-primary)] cursor-pointer"
          >
            <ChevronRight className="h-4 w-4" />
          </button>
        </div>

        <div className="grid grid-cols-7 gap-0.5 text-center font-mono text-[10px] text-[var(--ink-muted)] mb-1">
          {["Su", "Mo", "Tu", "We", "Th", "Fr", "Sa"].map((d) => (
            <div key={d} className="py-1">
              {d}
            </div>
          ))}
        </div>

        <div role="grid" className="grid grid-cols-7 gap-0.5">
          {cells.map((cell) => {
            const isEdge = cell.iso === startIso || cell.iso === endIso;
            const inRange =
              mode === "range" && endIso !== null && cell.iso > startIso && cell.iso < endIso;
            return (
              <button
                key={cell.iso}
                type="button"
                aria-selected={isEdge || inRange}
                onClick={() => pick(cell.iso)}
                className={`h-7 w-full rounded-md font-mono text-[11.5px] tabular-nums transition-colors cursor-pointer ${
                  isEdge
                    ? "bg-[var(--ink-primary)] font-semibold text-[var(--bg-canvas)]"
                    : inRange
                      ? "bg-[var(--accent-pure-bg)] text-[var(--accent-pure)]"
                      : cell.outside
                        ? "text-[var(--ink-faint)] hover:bg-[var(--bg-hover)]"
                        : "text-[var(--ink-primary)] hover:bg-[var(--bg-hover)]"
                }`}
              >
                {cell.day}
              </button>
            );
          })}
        </div>
      </div>
    </div>
  );
}

function DatePickerDemo({ onSnapshot }: DemoProps) {
  const [iso, setIso] = React.useState("2026-12-15");
  const [open, setOpen] = React.useState(false);

  React.useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") setOpen(false);
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [open]);

  useEmitSnapshot(onSnapshot, [
    {
      ref: "schedule-picker",
      component: "date-picker",
      label: "Publish date",
      role: "combobox",
      value: iso || "none",
      state: { isoDate: iso || "none", open: String(open) },
      disabled: false,
      sensitive: false,
      actions: ["open", "close", "setDate", "clear"],
      src: "exp/ui/kit/date_picker#schedule-picker",
    },
  ]);

  return (
    <div className="relative flex min-h-[250px] w-full max-w-[270px] flex-col pt-2 gap-1.5">
      <span className="text-[12px] font-medium text-[var(--ink-secondary)]">Publish date</span>
      <div className="flex items-center gap-1.5">
        <button
          type="button"
          aria-expanded={open}
          onClick={() => setOpen((o) => !o)}
          className="flex h-9 flex-1 items-center justify-between rounded-lg border border-[var(--border-hairline)] bg-[var(--bg-surface)] px-3 font-mono text-[12.5px] text-[var(--ink-primary)] shadow-[var(--shadow-card)] hover:border-[var(--border-strong)] cursor-pointer"
        >
          <span>{iso || "YYYY-MM-DD"}</span>
          <CalendarIcon className="h-3.5 w-3.5 text-[var(--ink-muted)]" />
        </button>
        {iso && (
          <button
            type="button"
            aria-label="Clear date"
            onClick={() => setIso("")}
            className={`${BTN_BASE} h-9 w-9 p-0`}
          >
            <X className="h-3.5 w-3.5" />
          </button>
        )}
      </div>

      {open && (
        <div className="absolute left-0 top-[68px] z-30 w-full rounded-xl border border-[var(--border-strong)] bg-[var(--bg-raised)] p-2.5 shadow-[var(--shadow-popover)]">
          <div className="mb-1.5 text-center font-mono text-[11.5px] font-semibold text-[var(--ink-primary)]">
            December 2026
          </div>
          <div className="grid grid-cols-7 gap-0.5">
            {Array.from({ length: 31 }, (_, i) => i + 1).map((d) => {
              const cand = `2026-12-${pad2(d)}`;
              const sel = cand === iso;
              return (
                <button
                  key={cand}
                  type="button"
                  onClick={() => {
                    setIso(cand);
                    setOpen(false);
                  }}
                  className={`h-7 rounded-md font-mono text-[11px] cursor-pointer ${
                    sel
                      ? "bg-[var(--ink-primary)] font-semibold text-[var(--bg-canvas)]"
                      : "text-[var(--ink-secondary)] hover:bg-[var(--bg-hover)] hover:text-[var(--ink-primary)]"
                  }`}
                >
                  {d}
                </button>
              );
            })}
          </div>
        </div>
      )}
    </div>
  );
}

function hsvToHex(h: number, s: number, v: number): string {
  const f = (n: number) => {
    const k = (n + h / 60) % 6;
    const val = v - v * s * Math.max(Math.min(k, 4 - k, 1), 0);
    return Math.round(val * 255)
      .toString(16)
      .padStart(2, "0");
  };
  return `#${f(5)}${f(3)}${f(1)}`;
}

function ColorPickerDemo({ onSnapshot }: DemoProps) {
  const [hue, setHue] = React.useState(199);
  const [sat, setSat] = React.useState(0.77);
  const [val, setVal] = React.useState(0.97);
  const areaRef = React.useRef<HTMLDivElement>(null);
  const hex = hsvToHex(hue, sat, val);

  const presets = [
    { hex: "#34d399", h: 158, s: 0.75, v: 0.83 },
    { hex: "#38bdf8", h: 199, s: 0.77, v: 0.97 },
    { hex: "#f59e0b", h: 38, s: 0.95, v: 0.96 },
    { hex: "#f87171", h: 0, s: 0.54, v: 0.97 },
    { hex: "#a78bfa", h: 255, s: 0.44, v: 0.98 },
  ];

  const pickPoint = (clientX: number, clientY: number) => {
    const rect = areaRef.current?.getBoundingClientRect();
    if (!rect) return;
    setSat(Math.max(0, Math.min(1, (clientX - rect.left) / rect.width)));
    setVal(Math.max(0, Math.min(1, 1 - (clientY - rect.top) / rect.height)));
  };

  useEmitSnapshot(onSnapshot, [
    {
      ref: "accent-color",
      component: "color-picker",
      label: "Accent color",
      role: "group",
      value: hex,
      state: { hex, hue: String(Math.round(hue)), sat: String(Math.round(sat * 100)), val: String(Math.round(val * 100)) },
      disabled: false,
      sensitive: false,
      actions: ["setHex", "setHsva"],
      src: "exp/ui/kit/color_picker#accent-color",
    },
  ]);

  return (
    <div className="w-full max-w-[280px] rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] p-3 shadow-[var(--shadow-card)] space-y-2.5">
      <div
        ref={areaRef}
        onPointerDown={(e) => {
          (e.currentTarget as HTMLElement).setPointerCapture(e.pointerId);
          pickPoint(e.clientX, e.clientY);
        }}
        onPointerMove={(e) => {
          if (e.buttons === 1) pickPoint(e.clientX, e.clientY);
        }}
        style={{ backgroundColor: `hsl(${hue}, 100%, 50%)` }}
        className="relative h-[108px] w-full overflow-hidden rounded-lg cursor-crosshair select-none touch-none"
      >
        <div className="absolute inset-0 bg-gradient-to-r from-white to-transparent" />
        <div className="absolute inset-0 bg-gradient-to-t from-black to-transparent" />
        <div
          style={{ left: `${sat * 100}%`, top: `${(1 - val) * 100}%` }}
          className="pointer-events-none absolute -ml-2 -mt-2 h-4 w-4 rounded-full border-2 border-white shadow"
        />
      </div>

      <input
        type="range"
        min={0}
        max={359}
        value={hue}
        aria-label="Hue"
        onChange={(e) => setHue(Number(e.target.value))}
        className="h-2.5 w-full cursor-pointer appearance-none rounded-full"
        style={{
          background:
            "linear-gradient(to right, #f00, #ff0, #0f0, #0ff, #00f, #f0f, #f00)",
        }}
      />

      <div className="flex items-center justify-between gap-2">
        <div className="flex items-center gap-2">
          <span
            className="h-6 w-6 rounded-md border border-[var(--border-strong)]"
            style={{ backgroundColor: hex }}
          />
          <span className="font-mono text-[12px] font-medium text-[var(--ink-primary)]">{hex}</span>
        </div>
        <div className="flex items-center gap-1">
          {presets.map((p) => (
            <button
              key={p.hex}
              type="button"
              aria-label={`Select ${p.hex}`}
              onClick={() => {
                setHue(p.h);
                setSat(p.s);
                setVal(p.v);
              }}
              style={{ backgroundColor: p.hex }}
              className="h-5 w-5 rounded-md border border-black/20 transition-transform hover:scale-110 cursor-pointer"
            />
          ))}
        </div>
      </div>
    </div>
  );
}

function AvatarDemo({ onSnapshot }: DemoProps) {
  const [status, setStatus] = React.useState<"loaded" | "loading" | "error">("loaded");

  useEmitSnapshot(onSnapshot, [
    {
      ref: "member-avatar",
      component: "avatar",
      label: "Ada Lovelace",
      role: "img",
      value: status,
      state: { status, delayMs: "180" },
      disabled: false,
      sensitive: false,
      actions: [],
      src: "exp/ui/kit/avatar#member-avatar",
    },
  ]);

  return (
    <div className="flex flex-col items-center gap-4">
      <div className="flex items-center gap-3 rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] px-4 py-3 shadow-[var(--shadow-card)]">
        <div className="relative flex h-11 w-11 items-center justify-center overflow-hidden rounded-full border border-[var(--border-strong)] bg-[var(--bg-subtle)]">
          {status === "loaded" ? (
            <svg viewBox="0 0 44 44" className="h-full w-full" aria-label="Ada Lovelace portrait">
              <defs>
                <linearGradient id="expAvGrad" x1="0" y1="0" x2="1" y2="1">
                  <stop offset="0%" stopColor="#10b981" />
                  <stop offset="100%" stopColor="#0284c7" />
                </linearGradient>
              </defs>
              <rect width="44" height="44" fill="url(#expAvGrad)" />
              <circle cx="22" cy="17" r="7" fill="rgba(255,255,255,0.9)" />
              <path d="M9 40c2-8 24-8 26 0" fill="rgba(255,255,255,0.85)" />
            </svg>
          ) : status === "loading" ? (
            <Loader2 className="h-4 w-4 animate-spin text-[var(--ink-muted)]" />
          ) : (
            <span className="font-mono text-[13px] font-semibold text-[var(--ink-primary)]">AL</span>
          )}
        </div>
        <div>
          <div className="text-[13px] font-medium text-[var(--ink-primary)]">Ada Lovelace</div>
          <div className="font-mono text-[11px] text-[var(--ink-muted)]">status: {status}</div>
        </div>
      </div>

      <div className="flex items-center gap-1.5">
        {(["loaded", "loading", "error"] as const).map((s) => (
          <button key={s} type="button" onClick={() => setStatus(s)} className={PILL_BTN(status === s)}>
            {s}
          </button>
        ))}
      </div>
    </div>
  );
}

function ImageDemo({ onSnapshot }: DemoProps) {
  const [status, setStatus] = React.useState<"loaded" | "error">("loaded");
  const [decorative, setDecorative] = React.useState(false);

  useEmitSnapshot(onSnapshot, [
    {
      ref: "arch-diagram",
      component: "image",
      label: decorative ? "" : "EXP lowering pipeline",
      role: decorative ? "presentation" : "img",
      value: status,
      state: {
        status,
        decorative: String(decorative),
        alt: decorative ? "(omitted — decorative)" : "EXP lowering pipeline",
      },
      disabled: false,
      sensitive: false,
      actions: [],
      src: "exp/ui/kit/image#arch-diagram",
    },
  ]);

  return (
    <div className="w-full max-w-[340px] space-y-3">
      <div className="flex h-[126px] w-full items-center justify-center overflow-hidden rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)]">
        {status === "loaded" ? (
          <div
            role={decorative ? "presentation" : "img"}
            aria-label={decorative ? undefined : "EXP lowering pipeline"}
            aria-hidden={decorative ? "true" : undefined}
            className="flex items-center gap-2 font-mono text-[11.5px] text-[var(--ink-primary)]"
          >
            <span className="rounded-md border border-[var(--accent-effect-border)] bg-[var(--accent-effect-bg)] px-2 py-1 text-[var(--accent-effect)]">
              kit.exp
            </span>
            <ArrowRight className="h-3.5 w-3.5 text-[var(--ink-muted)]" />
            <span className="rounded-md border border-[var(--accent-pure-border)] bg-[var(--accent-pure-bg)] px-2 py-1 text-[var(--accent-pure)]">
              Web · SSR · C99
            </span>
          </div>
        ) : (
          <div className="flex flex-col items-center gap-2 text-center">
            <span className="text-[12px] text-[var(--ink-muted)]">Failed to load media asset</span>
            <button type="button" onClick={() => setStatus("loaded")} className={BTN_BASE}>
              <RefreshCw className="h-3.5 w-3.5" />
              Retry load
            </button>
          </div>
        )}
      </div>

      <div className="flex items-center justify-center gap-2">
        <button
          type="button"
          onClick={() => setStatus((s) => (s === "loaded" ? "error" : "loaded"))}
          className={PILL_BTN(status === "error")}
        >
          status: {status}
        </button>
        <button
          type="button"
          onClick={() => setDecorative((d) => !d)}
          className={PILL_BTN(decorative)}
        >
          decorative: {String(decorative)}
        </button>
      </div>
    </div>
  );
}

function ImageCropperDemo({ onSnapshot }: DemoProps) {
  const [zoom, setZoom] = React.useState(1.2);
  const [aspect, setAspect] = React.useState<"free" | "1:1" | "16:9">("1:1");
  const [crop, setCrop] = React.useState({ x: 52, y: 20, w: 120, h: 120 });

  const applyAspect = (next: "free" | "1:1" | "16:9") => {
    setAspect(next);
    if (next === "1:1") setCrop({ x: 64, y: 18, w: 112, h: 112 });
    else if (next === "16:9") setCrop({ x: 24, y: 26, w: 192, h: 108 });
    else setCrop({ x: 40, y: 16, w: 150, h: 116 });
  };

  useEmitSnapshot(onSnapshot, [
    {
      ref: "avatar-cropper",
      component: "image-cropper",
      label: "Image cropper",
      role: "application",
      value: `${crop.x},${crop.y},${crop.w}x${crop.h}`,
      state: { zoom: zoom.toFixed(2), aspect, rect: `${crop.x},${crop.y},${crop.w},${crop.h}` },
      disabled: false,
      sensitive: false,
      actions: ["setCrop", "setZoom", "reset"],
      src: "exp/ui/kit/image_cropper#avatar-cropper",
    },
  ]);

  return (
    <div className="w-full max-w-[300px] space-y-2.5">
      <div
        tabIndex={0}
        onKeyDown={(e) => {
          const step = e.shiftKey ? 10 : 4;
          if (e.key === "ArrowLeft") setCrop((c) => ({ ...c, x: Math.max(0, c.x - step) }));
          if (e.key === "ArrowRight") setCrop((c) => ({ ...c, x: Math.min(240 - c.w, c.x + step) }));
          if (e.key === "ArrowUp") setCrop((c) => ({ ...c, y: Math.max(0, c.y - step) }));
          if (e.key === "ArrowDown") setCrop((c) => ({ ...c, y: Math.min(148 - c.h, c.y + step) }));
        }}
        className="relative mx-auto h-[148px] w-[240px] overflow-hidden rounded-xl border border-[var(--border-strong)] bg-[var(--bg-code)] select-none"
      >
        <div
          style={{ transform: `scale(${zoom})` }}
          className="h-full w-full bg-[radial-gradient(circle_at_30%_35%,var(--accent-pure-bg),transparent_60%),radial-gradient(circle_at_75%_65%,var(--accent-effect-bg),transparent_60%)] transition-transform"
        />
        <div
          style={{ left: crop.x, top: crop.y, width: crop.w, height: crop.h }}
          className="absolute border-2 border-[var(--accent-pure)] shadow-[0_0_0_999px_rgba(0,0,0,0.45)]"
        >
          <span className="absolute -left-1 -top-1 h-2.5 w-2.5 rounded-sm bg-[var(--accent-pure)]" />
          <span className="absolute -right-1 -bottom-1 h-2.5 w-2.5 rounded-sm bg-[var(--accent-pure)]" />
        </div>
      </div>

      <div className="flex items-center gap-2">
        <Sliders className="h-3.5 w-3.5 text-[var(--ink-muted)]" />
        <input
          type="range"
          min={1}
          max={2.4}
          step={0.05}
          value={zoom}
          aria-label="Zoom level"
          onChange={(e) => setZoom(Number(e.target.value))}
          className="flex-1 accent-[var(--accent-pure)] cursor-pointer"
        />
        <span className="font-mono text-[11px] tabular-nums text-[var(--ink-muted)]">
          {zoom.toFixed(2)}x
        </span>
      </div>

      <div className="flex items-center justify-between gap-1">
        <div className="flex gap-1">
          {(["free", "1:1", "16:9"] as const).map((a) => (
            <button key={a} type="button" onClick={() => applyAspect(a)} className={PILL_BTN(aspect === a)}>
              {a}
            </button>
          ))}
        </div>
        <button
          type="button"
          onClick={() => {
            setZoom(1.2);
            applyAspect("1:1");
          }}
          className={PILL_BTN(false)}
        >
          Reset
        </button>
      </div>
    </div>
  );
}

function ProgressDemo({ onSnapshot }: DemoProps) {
  const [val, setVal] = React.useState(64);
  const [indeterminate, setIndeterminate] = React.useState(false);

  const stateName = indeterminate ? "indeterminate" : val >= 100 ? "complete" : "loading";

  useEmitSnapshot(onSnapshot, [
    {
      ref: "build-progress",
      component: "progress",
      label: "Compiling modules",
      role: "progressbar",
      value: indeterminate ? "None" : String(val),
      state: indeterminate
        ? { state: "indeterminate", ariaValuenow: "(omitted)" }
        : { state: stateName, value: String(val), max: "100" },
      disabled: false,
      sensitive: false,
      actions: [],
      src: "exp/ui/kit/progress#build-progress",
    },
  ]);

  return (
    <div className="w-full max-w-[340px] space-y-3">
      <div className="flex items-center justify-between text-[12.5px]">
        <span className="font-medium text-[var(--ink-primary)]">Compiling modules</span>
        <span className="font-mono text-[11.5px] tabular-nums text-[var(--ink-muted)]">
          {indeterminate ? "indeterminate (None)" : `${val}%`}
        </span>
      </div>

      <div
        role="progressbar"
        aria-label="Compiling modules"
        aria-valuemin={0}
        aria-valuemax={100}
        aria-valuenow={indeterminate ? undefined : val}
        className="relative h-2 w-full overflow-hidden rounded-full bg-[var(--bg-active)]"
      >
        {indeterminate ? (
          <div className="h-full w-1/3 animate-pulse rounded-full bg-[var(--accent-effect)] translate-x-full" />
        ) : (
          <div
            className="h-full rounded-full bg-[var(--accent-pure)] transition-[width] duration-150"
            style={{ width: `${val}%` }}
          />
        )}
      </div>

      <div className="flex items-center gap-3">
        <input
          type="range"
          min={0}
          max={100}
          value={val}
          disabled={indeterminate}
          aria-label="Progress percentage"
          onChange={(e) => setVal(Number(e.target.value))}
          className="flex-1 accent-[var(--accent-pure)] cursor-pointer disabled:opacity-40"
        />
        <button
          type="button"
          onClick={() => setIndeterminate((i) => !i)}
          className={PILL_BTN(indeterminate)}
        >
          Indeterminate
        </button>
      </div>
    </div>
  );
}

function MeterDemo({ onSnapshot }: DemoProps) {
  const [gb, setGb] = React.useState(48);
  const zone = gb < 60 ? "Optimal" : gb < 85 ? "Suboptimal" : "EvenLessOptimal";
  const barCls =
    zone === "Optimal"
      ? "bg-[var(--accent-pure)]"
      : zone === "Suboptimal"
        ? "bg-[var(--accent-error)]"
        : "bg-[var(--accent-danger)]";
  const textCls =
    zone === "Optimal"
      ? "text-[var(--accent-pure)]"
      : zone === "Suboptimal"
        ? "text-[var(--accent-error)]"
        : "text-[var(--accent-danger)]";

  useEmitSnapshot(onSnapshot, [
    {
      ref: "kv-quota",
      component: "meter",
      label: "Durable Object storage",
      role: "meter",
      value: String(gb),
      state: { value: String(gb), low: "60", high: "85", optimum: "25", zone },
      disabled: false,
      sensitive: false,
      actions: [],
      src: "exp/ui/kit/meter#kv-quota",
    },
  ]);

  return (
    <div className="w-full max-w-[340px] space-y-3">
      <div className="flex items-center justify-between text-[12.5px]">
        <span className="font-medium text-[var(--ink-primary)]">Storage quota</span>
        <span className={`font-mono text-[11.5px] font-semibold ${textCls}`}>
          {gb} GB · {zone}
        </span>
      </div>

      <div
        role="meter"
        aria-label="Durable Object storage"
        aria-valuemin={0}
        aria-valuemax={100}
        aria-valuenow={gb}
        className="relative h-2.5 w-full overflow-hidden rounded-full bg-[var(--bg-active)]"
      >
        <div
          className={`h-full rounded-full transition-all duration-150 ${barCls}`}
          style={{ width: `${gb}%` }}
        />
      </div>

      <input
        type="range"
        min={0}
        max={100}
        value={gb}
        aria-label="Storage used in GB"
        onChange={(e) => setGb(Number(e.target.value))}
        className="w-full accent-[var(--ink-primary)] cursor-pointer"
      />

      <div className="flex justify-between font-mono text-[10.5px] text-[var(--ink-muted)]">
        <span>0–59 Optimal</span>
        <span>60–84 Suboptimal</span>
        <span>85–100 Critical</span>
      </div>
    </div>
  );
}

// ============================================================================
// 7. DATA & IDE (3)
// ============================================================================

function TreeDemo({ onSnapshot }: DemoProps) {
  type Node = { id: string; label: string; children?: Node[] };
  const treeData: Node[] = [
    {
      id: "packages",
      label: "packages/exp_ui",
      children: [
        {
          id: "behaviors",
          label: "behaviors",
          children: [
            { id: "focus.exp", label: "focus.exp" },
            { id: "overlay.exp", label: "overlay.exp" },
          ],
        },
        {
          id: "kit",
          label: "kit",
          children: [
            { id: "dialog.exp", label: "dialog.exp" },
            { id: "select.exp", label: "select.exp" },
            { id: "waterfall.exp", label: "waterfall.exp" },
          ],
        },
        { id: "llms.txt", label: "llms.txt" },
      ],
    },
  ];

  const [expanded, setExpanded] = React.useState<string[]>(["packages", "kit"]);
  const [selected, setSelected] = React.useState("dialog.exp");

  const flat: Array<{ node: Node; depth: number; isBranch: boolean }> = [];
  const walk = (nodes: Node[], depth: number) => {
    for (const node of nodes) {
      const isBranch = Boolean(node.children?.length);
      flat.push({ node, depth, isBranch });
      if (isBranch && expanded.includes(node.id)) {
        walk(node.children!, depth + 1);
      }
    }
  };
  walk(treeData, 0);

  const toggleBranch = (id: string) =>
    setExpanded((prev) => (prev.includes(id) ? prev.filter((x) => x !== id) : [...prev, id]));

  useEmitSnapshot(onSnapshot, [
    {
      ref: "exp-tree",
      component: "tree",
      label: "Workspace files",
      role: "tree",
      value: selected,
      state: { selected, expanded: expanded.join(","), visibleRows: String(flat.length) },
      disabled: false,
      sensitive: false,
      actions: ["expand", "collapse", "select"],
      src: "exp/ui/kit/tree#exp-tree",
    },
  ]);

  return (
    <div
      role="tree"
      aria-label="Workspace files"
      className="w-full max-w-[330px] rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] p-2 shadow-[var(--shadow-card)] font-mono text-[12px]"
    >
      {flat.map(({ node, depth, isBranch }, idx) => {
        const isOpen = expanded.includes(node.id);
        const isSel = selected === node.id;
        return (
          <button
            key={node.id}
            type="button"
            role="treeitem"
            aria-level={depth + 1}
            aria-expanded={isBranch ? isOpen : undefined}
            aria-selected={isSel}
            onClick={() => {
              setSelected(node.id);
              if (isBranch) toggleBranch(node.id);
            }}
            onKeyDown={(e) => {
              if (e.key === "ArrowRight" && isBranch && !isOpen) {
                e.preventDefault();
                toggleBranch(node.id);
              } else if (e.key === "ArrowLeft" && isBranch && isOpen) {
                e.preventDefault();
                toggleBranch(node.id);
              } else if (e.key === "ArrowDown" && idx < flat.length - 1) {
                e.preventDefault();
                setSelected(flat[idx + 1].node.id);
              } else if (e.key === "ArrowUp" && idx > 0) {
                e.preventDefault();
                setSelected(flat[idx - 1].node.id);
              }
            }}
            style={{ paddingLeft: `${depth * 16 + 8}px` }}
            className={`flex w-full items-center gap-1.5 rounded-md py-1.5 pr-2 text-left transition-colors cursor-pointer ${
              isSel
                ? "bg-[var(--bg-active)] text-[var(--ink-primary)] font-medium"
                : "text-[var(--ink-secondary)] hover:bg-[var(--bg-hover)]"
            }`}
          >
            {isBranch ? (
              isOpen ? (
                <FolderOpen className="h-3.5 w-3.5 shrink-0 text-[var(--accent-effect)]" />
              ) : (
                <Folder className="h-3.5 w-3.5 shrink-0 text-[var(--ink-muted)]" />
              )
            ) : (
              <FileCode2 className="h-3.5 w-3.5 shrink-0 text-[var(--accent-pure)]" />
            )}
            <span className="truncate">{node.label}</span>
          </button>
        );
      })}
    </div>
  );
}

function TimelineDemo({ onSnapshot }: DemoProps) {
  const steps = [
    { id: "check", title: "Type & effect check", status: "complete", detail: "0 errors across 58 kit modules (3.4ms)" },
    { id: "lower", title: "Odin macro lowering", status: "complete", detail: "Emitted Web, SSR, Headless, and C99 targets" },
    { id: "verify", title: "Edge canary verification", status: "current", detail: "34 POPs healthy · p95 latency 1.3ms" },
    { id: "promote", title: "Promote 100% traffic", status: "upcoming", detail: "Awaiting canary sign-off" },
  ];
  const [activeId, setActiveId] = React.useState("verify");

  useEmitSnapshot(onSnapshot, [
    {
      ref: "deploy-timeline",
      component: "timeline",
      label: "Release pipeline",
      role: "list",
      value: activeId,
      state: { activeStep: activeId, currentStep: "verify" },
      disabled: false,
      sensitive: false,
      actions: ["focusItem"],
      src: "exp/ui/kit/timeline#deploy-timeline",
    },
  ]);

  return (
    <div role="list" aria-label="Release pipeline" className="w-full max-w-[360px] space-y-0">
      {steps.map((step, idx) => {
        const active = activeId === step.id;
        return (
          <button
            key={step.id}
            type="button"
            role="listitem"
            aria-current={step.status === "current" ? "step" : undefined}
            onClick={() => setActiveId(step.id)}
            className={`group relative flex w-full items-start gap-3 rounded-lg px-3 py-2 text-left transition-colors cursor-pointer ${
              active ? "bg-[var(--bg-surface)] border border-[var(--border-hairline)]" : "border border-transparent hover:bg-[var(--bg-hover)]"
            }`}
          >
            <div className="relative flex flex-col items-center pt-1">
              <span
                className={`h-2.5 w-2.5 rounded-full ${
                  step.status === "complete"
                    ? "bg-[var(--accent-pure)]"
                    : step.status === "current"
                      ? "bg-[var(--accent-effect)] ring-4 ring-[var(--accent-effect-bg)]"
                      : "bg-[var(--border-strong)]"
                }`}
              />
              {idx < steps.length - 1 && (
                <span className="mt-1 h-7 w-px bg-[var(--border-hairline)]" />
              )}
            </div>
            <div className="min-w-0 flex-1">
              <div className="flex items-center justify-between gap-2">
                <span className="text-[12.5px] font-medium text-[var(--ink-primary)]">
                  {step.title}
                </span>
                <span className="font-mono text-[10px] uppercase text-[var(--ink-muted)]">
                  {step.status}
                </span>
              </div>
              <div className="mt-0.5 text-[11.5px] text-[var(--ink-secondary)]">{step.detail}</div>
            </div>
          </button>
        );
      })}
    </div>
  );
}

function WaterfallDemo({ onSnapshot }: DemoProps) {
  type Span = {
    id: string;
    label: string;
    startMs: number;
    durationMs: number;
    category: "http" | "do" | "sql" | "kv";
    children?: Span[];
  };

  const trace: Span[] = [
    {
      id: "req-root",
      label: "POST /api/orders",
      startMs: 0,
      durationMs: 48.2,
      category: "http",
      children: [
        { id: "auth-jwt", label: "Verify JWT (ed25519)", startMs: 1.4, durationMs: 4.1, category: "http" },
        {
          id: "do-order",
          label: "DurableObject::Orders",
          startMs: 6.2,
          durationMs: 36.8,
          category: "do",
          children: [
            { id: "sql-insert", label: "SQLite INSERT orders", startMs: 9.0, durationMs: 18.4, category: "sql" },
            { id: "kv-cache", label: "KV put order:latest", startMs: 28.2, durationMs: 9.6, category: "kv" },
          ],
        },
        { id: "json-ser", label: "Encode Wire JSON", startMs: 43.4, durationMs: 4.2, category: "http" },
      ],
    },
  ];

  const [expanded, setExpanded] = React.useState<string[]>(["req-root", "do-order"]);
  const [selectedId, setSelectedId] = React.useState("sql-insert");
  const [zoomed, setZoomed] = React.useState(false);

  const minMs = zoomed ? 6.0 : 0.0;
  const maxMs = zoomed ? 43.5 : 48.2;
  const spanTotal = maxMs - minMs;

  const flat: Array<{ span: Span; depth: number; hasChildren: boolean }> = [];
  const walk = (list: Span[], depth: number) => {
    for (const sp of list) {
      const hasChildren = Boolean(sp.children?.length);
      flat.push({ span: sp, depth, hasChildren });
      if (hasChildren && expanded.includes(sp.id)) {
        walk(sp.children!, depth + 1);
      }
    }
  };
  walk(trace, 0);

  const selectedSpan = flat.find((r) => r.span.id === selectedId)?.span ?? flat[0].span;

  const catColor = (c: Span["category"]) => {
    switch (c) {
      case "http":
        return "bg-[var(--accent-effect)]";
      case "do":
        return "bg-[var(--accent-pure)]";
      case "sql":
        return "bg-[var(--accent-error)]";
      case "kv":
        return "bg-[var(--chart-effect-ui)]";
    }
  };

  useEmitSnapshot(onSnapshot, [
    {
      ref: "trace-wf",
      component: "waterfall",
      label: "Edge request trace",
      role: "treegrid",
      value: selectedSpan.id,
      state: {
        selectedSpan: selectedSpan.id,
        durationMs: `${selectedSpan.durationMs}ms`,
        expanded: expanded.join(","),
        zoomWindow: `${minMs}..${maxMs}ms`,
      },
      disabled: false,
      sensitive: false,
      actions: ["expand", "collapse", "selectSpan"],
      src: "exp/ui/kit/waterfall#trace-wf",
    },
  ]);

  return (
    <div className="w-full max-w-[460px] space-y-2">
      <div className="flex items-center justify-between">
        <span className="font-mono text-[11px] text-[var(--ink-muted)]">
          Axis: {minMs.toFixed(1)}ms → {maxMs.toFixed(1)}ms
        </span>
        <button type="button" onClick={() => setZoomed((z) => !z)} className={PILL_BTN(zoomed)}>
          {zoomed ? "Reset zoom" : "Zoom DO window"}
        </button>
      </div>

      <div className="overflow-hidden rounded-xl border border-[var(--border-hairline)] bg-[var(--bg-surface)] shadow-[var(--shadow-card)]">
        <div className="divide-y divide-[var(--border-hairline)]">
          {flat.map(({ span, depth, hasChildren }) => {
            const isOpen = expanded.includes(span.id);
            const isSel = selectedSpan.id === span.id;
            const leftPct = Math.max(0, Math.min(100, ((span.startMs - minMs) / spanTotal) * 100));
            const rightPct = Math.max(
              leftPct + 1.5,
              Math.min(100, ((span.startMs + span.durationMs - minMs) / spanTotal) * 100)
            );
            const widthPct = Math.max(1.5, rightPct - leftPct);

            return (
              <div
                key={span.id}
                onClick={() => setSelectedId(span.id)}
                className={`grid grid-cols-[175px_1fr] items-center gap-2 px-2.5 py-1.5 text-[11.5px] cursor-pointer transition-colors ${
                  isSel ? "bg-[var(--bg-active)]" : "hover:bg-[var(--bg-hover)]"
                }`}
              >
                <div
                  style={{ paddingLeft: `${depth * 12}px` }}
                  className="flex items-center gap-1 min-w-0 font-mono"
                >
                  {hasChildren ? (
                    <button
                      type="button"
                      aria-label={isOpen ? "Collapse span" : "Expand span"}
                      onClick={(e) => {
                        e.stopPropagation();
                        setExpanded((prev) =>
                          prev.includes(span.id)
                            ? prev.filter((x) => x !== span.id)
                            : [...prev, span.id]
                        );
                      }}
                      className="inline-flex h-4 w-4 shrink-0 items-center justify-center rounded text-[var(--ink-muted)] hover:bg-[var(--bg-hover)] cursor-pointer"
                    >
                      <ChevronRight
                        className={`h-3 w-3 transition-transform ${isOpen ? "rotate-90" : ""}`}
                      />
                    </button>
                  ) : (
                    <span className="inline-block w-4 shrink-0" />
                  )}
                  <span className="truncate text-[var(--ink-primary)]">{span.label}</span>
                </div>

                <div className="relative h-5 rounded bg-[var(--bg-subtle)]">
                  <div
                    style={{ left: `${leftPct}%`, width: `${widthPct}%` }}
                    className={`absolute top-1 bottom-1 rounded-sm ${catColor(span.category)}`}
                  />
                </div>
              </div>
            );
          })}
        </div>

        <div className="flex flex-wrap items-center justify-between gap-2 border-t border-[var(--border-hairline)] bg-[var(--bg-subtle)] px-3 py-1.5 font-mono text-[11px]">
          <span className="text-[var(--ink-primary)]">{selectedSpan.label}</span>
          <span className="text-[var(--ink-muted)]">
            start {selectedSpan.startMs.toFixed(1)}ms · dur{" "}
            <strong className="text-[var(--accent-pure)]">{selectedSpan.durationMs.toFixed(1)}ms</strong>{" "}
            · {selectedSpan.category}
          </span>
        </div>
      </div>
    </div>
  );
}

// ============================================================================
// Master 58-Primitive Live Demo Router
// ============================================================================

const DEMO_MAP: Record<string, React.ComponentType<DemoProps>> = {
  // Controls (10)
  button: ButtonDemo,
  toggle: ToggleDemo,
  checkbox: CheckboxDemo,
  switch: SwitchDemo,
  radio: RadioDemo,
  "segmented-control": SegmentedControlDemo,
  slider: SliderDemo,
  rating: RatingDemo,
  label: LabelDemo,
  separator: SeparatorDemo,
  // Overlays (9)
  dialog: DialogDemo,
  "alert-dialog": AlertDialogDemo,
  confirm: ConfirmDemo,
  drawer: DrawerDemo,
  popover: PopoverDemo,
  tooltip: TooltipDemo,
  "hover-card": HoverCardDemo,
  toast: ToastDemo,
  overlays: OverlaysDemo,
  // Menus & Selection (8)
  menu: MenuDemo,
  menubar: MenubarDemo,
  "trigger-menu": TriggerMenuDemo,
  select: SelectDemo,
  combobox: ComboboxDemo,
  autocomplete: AutocompleteDemo,
  listbox: ListboxDemo,
  command: CommandDemo,
  // Disclosure & Layout (9)
  accordion: AccordionDemo,
  collapsible: CollapsibleDemo,
  tabs: TabsDemo,
  "navigation-menu": NavigationMenuDemo,
  toolbar: ToolbarDemo,
  resizable: ResizableDemo,
  "scroll-area": ScrollAreaDemo,
  pagination: PaginationDemo,
  carousel: CarouselDemo,
  // Forms & Inputs (9)
  form: FormDemo,
  field: FieldDemo,
  input: InputDemo,
  textarea: TextareaDemo,
  "number-input": NumberInputDemo,
  "password-input": PasswordInputDemo,
  "otp-input": OtpInputDemo,
  "file-input": FileInputDemo,
  "token-input": TokenInputDemo,
  // Pickers & Media (10)
  "date-input": DateInputDemo,
  "time-input": TimeInputDemo,
  calendar: CalendarDemo,
  "date-picker": DatePickerDemo,
  "color-picker": ColorPickerDemo,
  avatar: AvatarDemo,
  image: ImageDemo,
  "image-cropper": ImageCropperDemo,
  progress: ProgressDemo,
  meter: MeterDemo,
  // Data & IDE (3)
  tree: TreeDemo,
  timeline: TimelineDemo,
  waterfall: WaterfallDemo,
};

export function UiKitLiveDemo({
  slug,
  onSnapshot,
}: {
  slug: string;
  onSnapshot: (nodes: AgentSnapshotNode[]) => void;
}) {
  const Component = DEMO_MAP[slug];
  if (!Component) {
    return (
      <div className="font-mono text-[12px] text-[var(--ink-muted)]">
        Unknown primitive: {slug}
      </div>
    );
  }
  return <Component onSnapshot={onSnapshot} />;
}



