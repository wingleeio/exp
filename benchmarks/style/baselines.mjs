// Baselines for EXP UI Compile-Time Styling Benchmarks (Section 24: S1-S4)
//   1. `handwritten`: Optimized handwritten JS (pre-computed static/variant tables + fast merge)
//   2. `cvaTwMerge`:  CVA + clsx + tailwind-merge-equivalent runtime (config trees + clsx + 500-entry LRU twMerge)
// Both baselines implement exact 1-for-1 Tailwind utility conflict-resolution rules matching exp/ui/style.

// ============================================================================
// Exact Conflict-Resolution Engine (matches exp/ui/style/merge.exp 1-for-1)
// ============================================================================

const EXACT_GROUPS = new Map([
  ["block", "display"], ["inline-block", "display"], ["inline", "display"],
  ["flex", "display"], ["inline-flex", "display"], ["table", "display"],
  ["inline-table", "display"], ["table-caption", "display"], ["table-cell", "display"],
  ["table-column", "display"], ["table-column-group", "display"],
  ["table-footer-group", "display"], ["table-header-group", "display"],
  ["table-row-group", "display"], ["table-row", "display"],
  ["flow-root", "display"], ["grid", "display"], ["inline-grid", "display"],
  ["contents", "display"], ["list-item", "display"], ["hidden", "display"],
  ["static", "position"], ["fixed", "position"], ["absolute", "position"],
  ["relative", "position"], ["sticky", "position"],
  ["visible", "visibility"], ["invisible", "visibility"], ["collapse", "visibility"],
  ["isolate", "isolation"], ["isolation-auto", "isolation"],
  ["box-border", "box-sizing"], ["box-content", "box-sizing"],
  ["italic", "font-style"], ["not-italic", "font-style"],
  ["underline", "text-decoration"], ["overline", "text-decoration"],
  ["line-through", "text-decoration"], ["no-underline", "text-decoration"],
  ["uppercase", "text-transform"], ["lowercase", "text-transform"],
  ["capitalize", "text-transform"], ["normal-case", "text-transform"],
  ["truncate", "text-overflow"],
  ["sr-only", "sr-only"], ["not-sr-only", "sr-only"],
  ["rounded", "rounded"],
  ["border", "border-w"],
  ["ring", "ring-w"],
  ["ring-inset", "ring-inset"],
  ["outline", "outline-style"], ["outline-none", "outline-style"],
  ["outline-dashed", "outline-style"], ["outline-dotted", "outline-style"],
  ["outline-double", "outline-style"],
  ["shadow", "shadow"],
  ["transition", "transition"],
  ["grow", "grow"], ["flex-grow", "grow"],
  ["shrink", "shrink"], ["flex-shrink", "shrink"],
  ["resize", "resize"], ["resize-none", "resize"], ["resize-y", "resize"], ["resize-x", "resize"],
  ["blur", "blur"],
  ["backdrop-blur", "backdrop-blur"],
  ["normal-nums", "fvn"], ["lining-nums", "fvn"], ["oldstyle-nums", "fvn"],
  ["proportional-nums", "fvn"], ["tabular-nums", "fvn"],
]);

const TEXT_SIZES = new Set([
  "xs", "sm", "base", "lg", "xl", "2xl", "3xl", "4xl", "5xl", "6xl", "7xl", "8xl", "9xl",
]);
const FONT_WEIGHTS = new Set([
  "thin", "extralight", "light", "normal", "medium", "semibold", "bold", "extrabold", "black",
]);
const FONT_FAMILIES = new Set(["sans", "serif", "mono", "display", "body"]);
const SHADOW_SIZES = new Set(["none", "2xs", "xs", "sm", "md", "lg", "xl", "2xl", "inner"]);
const ROUNDED_DIRS = new Set([
  "t", "r", "b", "l", "s", "e", "tl", "tr", "br", "bl", "ss", "se", "ee", "es",
]);
const BORDER_DIRS = new Set(["x", "y", "t", "r", "b", "l", "s", "e"]);
const TEXT_ALIGNS = new Set(["left", "center", "right", "justify", "start", "end"]);
const TEXT_WRAPS = new Set(["wrap", "nowrap", "balance", "pretty"]);
const BG_POS = new Set([
  "bottom", "center", "left", "left-bottom", "left-top", "right", "right-bottom", "right-top", "top",
]);
const BG_REPEAT = new Set([
  "repeat", "no-repeat", "repeat-x", "repeat-y", "repeat-round", "repeat-space",
]);
const FLEX_DIR = new Set(["flex-row", "flex-row-reverse", "flex-col", "flex-col-reverse"]);
const FLEX_WRAP = new Set(["flex-wrap", "flex-wrap-reverse", "flex-nowrap"]);
const ALIGN_CONTENT = new Set([
  "content-normal", "content-center", "content-start", "content-end",
  "content-between", "content-around", "content-evenly", "content-baseline", "content-stretch",
]);

const OVERRIDDEN = new Map([
  ["p", ["p", "px", "py", "pt", "pr", "pb", "pl", "ps", "pe"]],
  ["px", ["px", "pl", "pr"]],
  ["py", ["py", "pt", "pb"]],
  ["m", ["m", "mx", "my", "mt", "mr", "mb", "ml", "ms", "me"]],
  ["mx", ["mx", "ml", "mr"]],
  ["my", ["my", "mt", "mb"]],
  ["gap", ["gap", "gap-x", "gap-y"]],
  ["size", ["size", "w", "h"]],
  ["inset", ["inset", "inset-x", "inset-y", "top", "right", "bottom", "left", "start", "end"]],
  ["inset-x", ["inset-x", "left", "right"]],
  ["inset-y", ["inset-y", "top", "bottom"]],
  ["overflow", ["overflow", "overflow-x", "overflow-y"]],
  ["overscroll", ["overscroll", "overscroll-x", "overscroll-y"]],
  ["rounded", [
    "rounded", "rounded-t", "rounded-r", "rounded-b", "rounded-l", "rounded-s", "rounded-e",
    "rounded-tl", "rounded-tr", "rounded-br", "rounded-bl", "rounded-ss", "rounded-se",
    "rounded-ee", "rounded-es",
  ]],
  ["rounded-t", ["rounded-t", "rounded-tl", "rounded-tr"]],
  ["rounded-r", ["rounded-r", "rounded-tr", "rounded-br"]],
  ["rounded-b", ["rounded-b", "rounded-bl", "rounded-br"]],
  ["rounded-l", ["rounded-l", "rounded-tl", "rounded-bl"]],
  ["rounded-s", ["rounded-s", "rounded-ss", "rounded-es"]],
  ["rounded-e", ["rounded-e", "rounded-se", "rounded-ee"]],
  ["border-w", [
    "border-w", "border-w-x", "border-w-y", "border-w-t", "border-w-r",
    "border-w-b", "border-w-l", "border-w-s", "border-w-e",
  ]],
  ["border-w-x", ["border-w-x", "border-w-l", "border-w-r"]],
  ["border-w-y", ["border-w-y", "border-w-t", "border-w-b"]],
  ["border-color", [
    "border-color", "border-color-x", "border-color-y", "border-color-t", "border-color-r",
    "border-color-b", "border-color-l", "border-color-s", "border-color-e",
  ]],
  ["border-color-x", ["border-color-x", "border-color-l", "border-color-r"]],
  ["border-color-y", ["border-color-y", "border-color-t", "border-color-b"]],
  ["border-spacing", ["border-spacing", "border-spacing-x", "border-spacing-y"]],
  ["scale", ["scale", "scale-x", "scale-y"]],
]);

function isArbitrary(s) {
  return s.length >= 3 && s.charCodeAt(0) === 91 && s.charCodeAt(s.length - 1) === 93;
}

function isArbitraryColor(s) {
  if (!isArbitrary(s)) return false;
  const inner = s.slice(1, -1);
  return inner.startsWith("#") || inner.startsWith("rgb(") || inner.startsWith("rgba(") ||
    inner.startsWith("hsl(") || inner.startsWith("hsla(") || inner.startsWith("oklch(") ||
    inner.startsWith("oklab(") || inner.startsWith("lab(") || inner.startsWith("lch(") ||
    inner.startsWith("color:") || inner.startsWith("color(");
}

function isArbitraryLength(s) {
  if (!isArbitrary(s)) return false;
  const inner = s.slice(1, -1);
  if (inner.startsWith("length:") || inner.startsWith("percentage:") ||
      inner.startsWith("calc(") || inner.startsWith("clamp(") ||
      inner.startsWith("min(") || inner.startsWith("max(")) {
    return true;
  }
  return inner === "0" || inner.endsWith("px") || inner.endsWith("rem") || inner.endsWith("em") ||
    inner.endsWith("vw") || inner.endsWith("vh") || inner.endsWith("%") || inner.endsWith("pt") ||
    inner.endsWith("ch") || inner.endsWith("ex") || inner.endsWith("svh") || inner.endsWith("dvh") ||
    inner.endsWith("lvh") || inner.endsWith("cqw") || inner.endsWith("cqh");
}

function isWidthVal(v) {
  return v === "0" || v === "1" || v === "2" || v === "4" || v === "8" || isArbitraryLength(v);
}

function isAllDigits(s) {
  if (!s.length) return false;
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i);
    if (c < 48 || c > 57) return false;
  }
  return true;
}

function classifyUtility(u) {
  const ex = EXACT_GROUPS.get(u);
  if (ex !== undefined) return ex;
  if (u.startsWith("p-")) return "p";
  if (u.startsWith("px-")) return "px";
  if (u.startsWith("py-")) return "py";
  if (u.startsWith("pt-")) return "pt";
  if (u.startsWith("pr-")) return "pr";
  if (u.startsWith("pb-")) return "pb";
  if (u.startsWith("pl-")) return "pl";
  if (u.startsWith("ps-")) return "ps";
  if (u.startsWith("pe-")) return "pe";
  if (u.startsWith("m-")) return "m";
  if (u.startsWith("mx-")) return "mx";
  if (u.startsWith("my-")) return "my";
  if (u.startsWith("mt-")) return "mt";
  if (u.startsWith("mr-")) return "mr";
  if (u.startsWith("mb-")) return "mb";
  if (u.startsWith("ml-")) return "ml";
  if (u.startsWith("ms-")) return "ms";
  if (u.startsWith("me-")) return "me";
  if (u === "space-x-reverse") return "space-x-reverse";
  if (u === "space-y-reverse") return "space-y-reverse";
  if (u.startsWith("space-x-")) return "space-x";
  if (u.startsWith("space-y-")) return "space-y";
  if (u.startsWith("gap-x-")) return "gap-x";
  if (u.startsWith("gap-y-")) return "gap-y";
  if (u.startsWith("gap-")) return "gap";
  if (u.startsWith("size-")) return "size";
  if (u.startsWith("w-")) return "w";
  if (u.startsWith("min-w-")) return "min-w";
  if (u.startsWith("max-w-")) return "max-w";
  if (u.startsWith("h-")) return "h";
  if (u.startsWith("min-h-")) return "min-h";
  if (u.startsWith("max-h-")) return "max-h";
  if (u.startsWith("inset-x-")) return "inset-x";
  if (u.startsWith("inset-y-")) return "inset-y";
  if (u.startsWith("inset-")) return "inset";
  if (u.startsWith("top-")) return "top";
  if (u.startsWith("right-")) return "right";
  if (u.startsWith("bottom-")) return "bottom";
  if (u.startsWith("left-")) return "left";
  if (u.startsWith("start-")) return "start";
  if (u.startsWith("end-")) return "end";
  if (u.startsWith("z-")) return "z";
  if (u.startsWith("overflow-x-")) return "overflow-x";
  if (u.startsWith("overflow-y-")) return "overflow-y";
  if (u.startsWith("overflow-")) return "overflow";
  if (u.startsWith("overscroll-x-")) return "overscroll-x";
  if (u.startsWith("overscroll-y-")) return "overscroll-y";
  if (u.startsWith("overscroll-")) return "overscroll";
  if (FLEX_DIR.has(u)) return "flex-direction";
  if (FLEX_WRAP.has(u)) return "flex-wrap";
  if (ALIGN_CONTENT.has(u)) return "align-content";
  if (u.startsWith("flex-grow-") || u.startsWith("grow-")) return "grow";
  if (u.startsWith("flex-shrink-") || u.startsWith("shrink-")) return "shrink";
  if (u.startsWith("flex-")) return "flex";
  if (u.startsWith("basis-")) return "basis";
  if (u.startsWith("order-")) return "order";
  if (u.startsWith("grid-cols-")) return "grid-cols";
  if (u.startsWith("grid-rows-")) return "grid-rows";
  if (u.startsWith("grid-flow-")) return "grid-flow";
  if (u.startsWith("col-start-")) return "col-start";
  if (u.startsWith("col-end-")) return "col-end";
  if (u === "col-auto" || u.startsWith("col-span-")) return "col-span";
  if (u.startsWith("row-start-")) return "row-start";
  if (u.startsWith("row-end-")) return "row-end";
  if (u === "row-auto" || u.startsWith("row-span-")) return "row-span";
  if (u.startsWith("auto-cols-")) return "auto-cols";
  if (u.startsWith("auto-rows-")) return "auto-rows";
  if (u.startsWith("justify-items-")) return "justify-items";
  if (u.startsWith("justify-self-")) return "justify-self";
  if (u.startsWith("justify-")) return "justify-content";
  if (u.startsWith("items-")) return "align-items";
  if (u.startsWith("self-")) return "align-self";
  if (u.startsWith("place-content-")) return "place-content";
  if (u.startsWith("place-items-")) return "place-items";
  if (u.startsWith("place-self-")) return "place-self";
  if (u.startsWith("text-")) {
    const rest = u.slice(5);
    if (TEXT_ALIGNS.has(rest)) return "text-align";
    if (TEXT_WRAPS.has(rest)) return "text-wrap";
    if (rest === "ellipsis" || rest === "clip") return "text-overflow";
    const slash = rest.indexOf("/");
    const base = slash >= 0 ? rest.slice(0, slash) : rest;
    if (TEXT_SIZES.has(base) || isArbitraryLength(base)) return "font-size";
    return "text-color";
  }
  if (u.startsWith("font-")) {
    const rest = u.slice(5);
    if (FONT_WEIGHTS.has(rest)) return "font-weight";
    if (isArbitrary(rest)) {
      const inner = rest.slice(1, -1);
      if (isAllDigits(inner) || inner.startsWith("number:")) return "font-weight";
    }
    if (FONT_FAMILIES.has(rest)) return "font-family";
    return "font-family";
  }
  if (u.startsWith("leading-")) return "leading";
  if (u.startsWith("tracking-")) return "tracking";
  if (u.startsWith("whitespace-")) return "whitespace";
  if (u === "break-normal" || u === "break-words" || u === "break-all" || u === "break-keep") return "word-break";
  if (u.startsWith("underline-offset-")) return "underline-offset";
  if (u.startsWith("decoration-")) {
    const rest = u.slice(11);
    if (rest === "solid" || rest === "double" || rest === "dotted" || rest === "dashed" || rest === "wavy") return "decoration-style";
    if (rest === "auto" || rest === "from-font" || isWidthVal(rest)) return "decoration-thickness";
    return "decoration-color";
  }
  if (u.startsWith("align-")) return "vertical-align";
  if (u.startsWith("bg-")) {
    const rest = u.slice(3);
    if (rest === "fixed" || rest === "local" || rest === "scroll") return "bg-attachment";
    if (BG_POS.has(rest)) return "bg-position";
    if (BG_REPEAT.has(rest)) return "bg-repeat";
    if (rest === "auto" || rest === "cover" || rest === "contain") return "bg-size";
    if (rest === "none") return "bg-image";
    if (rest.startsWith("clip-")) return "bg-clip";
    if (rest.startsWith("origin-")) return "bg-origin";
    if (rest.startsWith("gradient-to-") || rest.startsWith("linear-") || rest.startsWith("radial-") ||
        rest.startsWith("conic-") || rest.startsWith("[url(")) return "bg-image";
    return "bg-color";
  }
  if (u.startsWith("from-")) return "grad-from";
  if (u.startsWith("via-")) return "grad-via";
  if (u.startsWith("to-")) return "grad-to";
  if (u.startsWith("rounded-")) {
    const rest = u.slice(8);
    if (ROUNDED_DIRS.has(rest)) return "rounded-" + rest;
    const dash = rest.indexOf("-");
    if (dash >= 0) {
      const head = rest.slice(0, dash);
      if (ROUNDED_DIRS.has(head)) return "rounded-" + head;
    }
    return "rounded";
  }
  if (u.startsWith("border-")) {
    const rest = u.slice(7);
    if (rest === "solid" || rest === "dashed" || rest === "dotted" || rest === "double" || rest === "hidden" || rest === "none") return "border-style";
    if (rest === "collapse" || rest === "separate") return "border-collapse";
    if (rest.startsWith("spacing-x-")) return "border-spacing-x";
    if (rest.startsWith("spacing-y-")) return "border-spacing-y";
    if (rest.startsWith("spacing-")) return "border-spacing";
    if (BORDER_DIRS.has(rest)) return "border-w-" + rest;
    if (rest.length > 2 && rest.charCodeAt(1) === 45) {
      const dir = rest[0];
      if (BORDER_DIRS.has(dir)) {
        return isWidthVal(rest.slice(2)) ? "border-w-" + dir : "border-color-" + dir;
      }
    }
    return isWidthVal(rest) ? "border-w" : "border-color";
  }
  if (u.startsWith("ring-offset-")) return isWidthVal(u.slice(12)) ? "ring-offset-w" : "ring-offset-color";
  if (u.startsWith("ring-")) return isWidthVal(u.slice(5)) ? "ring-w" : "ring-color";
  if (u.startsWith("outline-offset-")) return "outline-offset";
  if (u.startsWith("outline-")) return isWidthVal(u.slice(8)) ? "outline-w" : "outline-color";
  if (u.startsWith("shadow-")) {
    const rest = u.slice(7);
    if (SHADOW_SIZES.has(rest) || (isArbitrary(rest) && !isArbitraryColor(rest))) return "shadow";
    return "shadow-color";
  }
  if (u.startsWith("opacity-")) return "opacity";
  if (u.startsWith("transition-")) return "transition";
  if (u.startsWith("duration-")) return "duration";
  if (u.startsWith("ease-")) return "ease";
  if (u.startsWith("delay-")) return "delay";
  if (u.startsWith("animate-")) return "animate";
  if (u.startsWith("scale-x-")) return "scale-x";
  if (u.startsWith("scale-y-")) return "scale-y";
  if (u.startsWith("scale-")) return "scale";
  if (u.startsWith("rotate-")) return "rotate";
  if (u.startsWith("translate-x-")) return "translate-x";
  if (u.startsWith("translate-y-")) return "translate-y";
  if (u.startsWith("skew-x-")) return "skew-x";
  if (u.startsWith("skew-y-")) return "skew-y";
  if (u.startsWith("origin-")) return "origin";
  if (u.startsWith("cursor-")) return "cursor";
  if (u.startsWith("pointer-events-")) return "pointer-events";
  if (u === "select-none" || u === "select-text" || u === "select-all" || u === "select-auto") return "user-select";
  if (u.startsWith("appearance-")) return "appearance";
  if (u.startsWith("backdrop-blur-")) return "backdrop-blur";
  if (u.startsWith("blur-")) return "blur";
  if (u.startsWith("aspect-")) return "aspect";
  if (u === "object-contain" || u === "object-cover" || u === "object-fill" || u === "object-none" || u === "object-scale-down") return "object-fit";
  if (u.startsWith("object-")) return "object-pos";
  if (u === "divide-x" || u === "divide-x-0" || u === "divide-x-2" || u === "divide-x-4" || u === "divide-x-8") return "divide-x";
  if (u === "divide-y" || u === "divide-y-0" || u === "divide-y-2" || u === "divide-y-4" || u === "divide-y-8") return "divide-y";
  if (u === "divide-solid" || u === "divide-dashed" || u === "divide-dotted" || u === "divide-double" || u === "divide-none") return "divide-style";
  if (u.startsWith("divide-")) return "divide-color";
  if (u.startsWith("fill-")) return "fill";
  if (u === "stroke-0" || u === "stroke-1" || u === "stroke-2") return "stroke-w";
  if (u.startsWith("stroke-")) return "stroke-color";
  if (u.startsWith("accent-")) return "accent";
  if (u.startsWith("caret-")) return "caret";
  if (u === "scroll-auto" || u === "scroll-smooth") return "scroll-behavior";
  if (u.startsWith("will-change-")) return "will-change";
  return "";
}

function parseToken(rawTok) {
  let depth = 0;
  let segStart = 0;
  let mods = null;
  for (let i = 0; i < rawTok.length; i++) {
    const c = rawTok.charCodeAt(i);
    if (c === 91 || c === 40) depth++;
    else if ((c === 93 || c === 41) && depth > 0) depth--;
    else if (c === 58 && depth === 0) {
      if (i > segStart) {
        if (!mods) mods = [];
        mods.push(rawTok.slice(segStart, i));
      }
      segStart = i + 1;
    }
  }
  let base = segStart > 0 ? rawTok.slice(segStart) : rawTok;
  let important = false;
  if (base.startsWith("!")) {
    important = true;
    base = base.slice(1);
  } else if (base.endsWith("!") && !base.endsWith("]")) {
    important = true;
    base = base.slice(0, -1);
  }
  if (base.startsWith("-")) {
    base = base.slice(1);
  }
  let modKey = "";
  if (mods) {
    if (mods.length === 1) {
      modKey = mods[0];
    } else {
      mods.sort();
      const uniq = [mods[0]];
      for (let i = 1; i < mods.length; i++) {
        if (mods[i] !== mods[i - 1]) uniq.push(mods[i]);
      }
      modKey = uniq.join(":");
    }
  }
  return { scope: modKey + (important ? "|!" : "|"), util: base };
}

export function twMergeCore(chunks) {
  const tokens = [];
  for (let c = 0; c < chunks.length; c++) {
    const s = chunks[c];
    if (!s) continue;
    let i = 0;
    const n = s.length;
    while (i < n) {
      while (i < n && s.charCodeAt(i) <= 32) i++;
      const start = i;
      while (i < n && s.charCodeAt(i) > 32) i++;
      if (i > start) tokens.push(s.slice(start, i));
    }
  }
  const n = tokens.length;
  if (n === 0) return "";
  if (n === 1) return tokens[0];
  const blocked = new Set();
  const seenCustom = new Set();
  const keptRev = [];
  for (let i = n - 1; i >= 0; i--) {
    const rawTok = tokens[i];
    const pt = parseToken(rawTok);
    const grp = classifyUtility(pt.util);
    if (!grp) {
      if (!seenCustom.has(rawTok)) {
        seenCustom.add(rawTok);
        keptRev.push(rawTok);
      }
    } else {
      const key = pt.scope + grp;
      if (!blocked.has(key)) {
        keptRev.push(rawTok);
        const ogs = OVERRIDDEN.get(grp);
        if (ogs) {
          for (let j = 0; j < ogs.length; j++) blocked.add(pt.scope + ogs[j]);
        } else {
          blocked.add(key);
        }
      }
    }
  }
  keptRev.reverse();
  return keptRev.join(" ");
}

// ============================================================================
// Baseline 1: Optimized Handwritten JS (Pre-computed tables + zero-overhead fast path)
// ============================================================================

const HW_DESTRUCTIVE_ICON =
  "inline-flex items-center justify-center rounded-md text-sm font-medium bg-destructive text-destructive-foreground size-9 px-0";
const HW_PRIMARY_SM =
  "inline-flex items-center justify-center gap-2 rounded-md font-medium transition-colors focus-visible:ring-2 bg-primary text-primary-foreground hover:bg-primary/90 h-8 px-3 text-xs";
const HW_GHOST_SM =
  "inline-flex items-center justify-center gap-2 rounded-md font-medium transition-colors focus-visible:ring-2 hover:bg-accent hover:text-accent-foreground h-8 text-xs px-2";

const HW_VARIANTS = [
  "bg-primary text-primary-foreground hover:bg-primary/90",
  "bg-secondary text-secondary-foreground hover:bg-secondary/80",
  "hover:bg-accent hover:text-accent-foreground",
  "bg-destructive text-destructive-foreground hover:bg-destructive/90",
];
const HW_SIZES = ["h-8 px-3 text-xs", "h-9 px-4", "h-10 px-6 text-base"];
const HW_BTN_BASE =
  "inline-flex items-center justify-center gap-2 rounded-md text-sm font-medium transition-colors focus-visible:ring-2";

// Pre-built flat 24-entry table (variant * 6 + size * 2 + (fullWidth ? 1 : 0))
const HW_BTN_TABLE = new Array(24);
for (let v = 0; v < 4; v++) {
  for (let s = 0; s < 3; s++) {
    for (let fw = 0; fw < 2; fw++) {
      HW_BTN_TABLE[v * 6 + s * 2 + fw] = twMergeCore([
        HW_BTN_BASE, HW_VARIANTS[v], HW_SIZES[s], fw ? "w-full" : "",
      ]);
    }
  }
}

const HW_ICON_BTN_TABLE = [
  twMergeCore(["inline-flex items-center justify-center rounded-md text-sm font-medium h-9 px-4", "bg-primary text-primary-foreground", "size-9 px-0"]),
  twMergeCore(["inline-flex items-center justify-center rounded-md text-sm font-medium h-9 px-4", "bg-secondary text-secondary-foreground", "size-9 px-0"]),
  twMergeCore(["inline-flex items-center justify-center rounded-md text-sm font-medium h-9 px-4", "hover:bg-accent", "size-9 px-0"]),
  twMergeCore(["inline-flex items-center justify-center rounded-md text-sm font-medium h-9 px-4", "bg-destructive text-destructive-foreground", "size-9 px-0"]),
];

const HW_BADGE_TABLE = [
  "bg-secondary text-secondary-foreground",
  "bg-primary text-primary-foreground",
  "bg-accent text-accent-foreground",
  "bg-muted text-foreground",
  "bg-destructive text-destructive-foreground",
].map((t) => twMergeCore(["inline-flex items-center rounded-full px-2.5 py-0.5 text-xs font-semibold transition-colors", t]));

const HW_CARD_TABLE = [
  twMergeCore(["flex flex-col gap-4 rounded-xl border border-border bg-background p-6 text-foreground", "shadow-none"]),
  twMergeCore(["flex flex-col gap-4 rounded-xl border border-border bg-background p-6 text-foreground", "shadow-card-shadow"]),
];

const HW_INPUT_TABLE = new Array(6);
const HW_INPUT_SIZES = ["h-8 px-2.5 text-xs", "h-9 px-3", "h-10 px-4 text-base"];
for (let s = 0; s < 3; s++) {
  for (let inv = 0; inv < 2; inv++) {
    HW_INPUT_TABLE[s * 2 + inv] = twMergeCore([
      "flex w-full rounded-md border border-input bg-background text-sm text-foreground focus-visible:ring-2",
      HW_INPUT_SIZES[s],
      inv ? "border-destructive ring-destructive" : "",
    ]);
  }
}

const HW_ALERT_TABLE = [
  "border-border bg-background text-foreground",
  "border-border bg-secondary text-secondary-foreground",
  "border-border bg-muted text-foreground",
  "border-destructive bg-destructive text-destructive-foreground",
].map((t) => twMergeCore(["relative flex items-start gap-3 rounded-lg border p-4 text-sm", t]));

const HW_AVATAR_TABLE = ["size-8 text-xs", "size-10 text-sm", "size-12 text-base"].map((sz) =>
  twMergeCore(["relative inline-flex shrink-0 items-center justify-center overflow-hidden rounded-full bg-muted font-medium text-muted-foreground", sz]),
);

const HW_SEG_ROOT = "relative inline-flex items-center rounded-lg bg-muted p-1";
const HW_SEG_IND = "absolute rounded-md bg-background shadow-sm transition-all";
const HW_SEG_ITEMS = ["px-2.5 py-1 text-xs", "px-3 py-1.5 text-sm", "px-4 py-2 text-base"].map((sz) =>
  twMergeCore(["relative z-10 inline-flex items-center justify-center font-medium text-muted-foreground data-selected:text-foreground", sz]),
);

const HW_DLG = {
  backdrop: "fixed inset-0 z-50 bg-black/50 data-starting-style:opacity-0 data-ending-style:opacity-0",
  content: "relative z-50 w-full max-w-lg rounded-xl bg-background p-6 shadow-lg",
  title: "text-lg font-semibold text-foreground",
  description: "text-sm text-muted-foreground",
  footer: "flex items-center justify-end gap-2 mt-4",
};

export const handwritten = {
  destructiveIconButton() {
    return HW_DESTRUCTIVE_ICON;
  },
  staticPrimarySmButton() {
    return HW_PRIMARY_SM;
  },
  staticGhostSmButton() {
    return HW_GHOST_SM;
  },
  buttonStyle(p) {
    const base = HW_BTN_TABLE[p.v * 6 + p.s * 2 + (p.fw ? 1 : 0)];
    return p.cls === "" ? base : twMergeCore([base, p.cls]);
  },
  iconButtonStyle(v, extra) {
    const base = HW_ICON_BTN_TABLE[v];
    return extra === "" ? base : twMergeCore([base, extra]);
  },
  badgeStyle(t, extra) {
    const base = HW_BADGE_TABLE[t];
    return extra === "" ? base : twMergeCore([base, extra]);
  },
  cardStyle(elev, extra) {
    const base = HW_CARD_TABLE[elev ? 1 : 0];
    return extra === "" ? base : twMergeCore([base, extra]);
  },
  inputStyle(s, inv, extra) {
    const base = HW_INPUT_TABLE[s * 2 + (inv ? 1 : 0)];
    return extra === "" ? base : twMergeCore([base, extra]);
  },
  alertStyle(t, extra) {
    const base = HW_ALERT_TABLE[t];
    return extra === "" ? base : twMergeCore([base, extra]);
  },
  avatarStyle(s, extra) {
    const base = HW_AVATAR_TABLE[s];
    return extra === "" ? base : twMergeCore([base, extra]);
  },
  segmentedStyle(s, ov) {
    return {
      root: ov.root === "" ? HW_SEG_ROOT : twMergeCore([HW_SEG_ROOT, ov.root]),
      indicator: ov.indicator === "" ? HW_SEG_IND : twMergeCore([HW_SEG_IND, ov.indicator]),
      item: ov.item === "" ? HW_SEG_ITEMS[s] : twMergeCore([HW_SEG_ITEMS[s], ov.item]),
    };
  },
  dialogStyle(ov) {
    return {
      backdrop: ov.backdrop === "" ? HW_DLG.backdrop : twMergeCore([HW_DLG.backdrop, ov.backdrop]),
      content: ov.content === "" ? HW_DLG.content : twMergeCore([HW_DLG.content, ov.content]),
      title: ov.title === "" ? HW_DLG.title : twMergeCore([HW_DLG.title, ov.title]),
      description: ov.description === "" ? HW_DLG.description : twMergeCore([HW_DLG.description, ov.description]),
      footer: ov.footer === "" ? HW_DLG.footer : twMergeCore([HW_DLG.footer, ov.footer]),
    };
  },
  mergeRuntime(chunks) {
    return twMergeCore(chunks);
  },
};

// ============================================================================
// Baseline 2: CVA + clsx + tailwind-merge-equivalent JS Runtime
// (Realistic runtime config trees + clsx array flattening + 500-entry LRU twMerge)
// ============================================================================

function clsx(...inputs) {
  let out = "";
  for (let i = 0; i < inputs.length; i++) {
    const x = inputs[i];
    if (!x) continue;
    if (typeof x === "string") {
      if (out) out += " ";
      out += x;
    } else if (Array.isArray(x)) {
      const sub = clsx(...x);
      if (sub) {
        if (out) out += " ";
        out += sub;
      }
    } else if (typeof x === "object") {
      for (const k in x) {
        if (x[k]) {
          if (out) out += " ";
          out += k;
        }
      }
    }
  }
  return out;
}

function createLruTwMerge(maxSize = 500) {
  const cache = new Map();
  return function twMerge(...inputs) {
    const joined = clsx(...inputs);
    if (!joined) return "";
    const hit = cache.get(joined);
    if (hit !== undefined) {
      cache.delete(joined);
      cache.set(joined, hit);
      return hit;
    }
    const merged = twMergeCore([joined]);
    if (cache.size >= maxSize) {
      const firstKey = cache.keys().next().value;
      cache.delete(firstKey);
    }
    cache.set(joined, merged);
    return merged;
  };
}

function cva(base, config = {}) {
  const { variants = {}, defaultVariants = {}, compoundVariants = [] } = config;
  const variantKeys = Object.keys(variants);
  return function recipe(props = {}) {
    const parts = [base];
    const resolved = {};
    for (let i = 0; i < variantKeys.length; i++) {
      const k = variantKeys[i];
      const val = props[k] !== undefined ? props[k] : defaultVariants[k];
      resolved[k] = val;
      const map = variants[k];
      const key = typeof val === "boolean" ? String(val) : val;
      if (map && key !== undefined && map[key]) {
        parts.push(map[key]);
      }
    }
    for (let i = 0; i < compoundVariants.length; i++) {
      const cv = compoundVariants[i];
      let match = true;
      for (const k in cv) {
        if (k === "class" || k === "className") continue;
        if (resolved[k] !== cv[k]) {
          match = false;
          break;
        }
      }
      if (match) parts.push(cv.class || cv.className || "");
    }
    if (props.className) parts.push(props.className);
    if (props.class) parts.push(props.class);
    return clsx(parts);
  };
}

const twMergeLru = createLruTwMerge(500);

const VARIANT_NAMES = ["primary", "secondary", "ghost", "destructive"];
const SIZE_NAMES = ["sm", "md", "lg"];
const BADGE_NAMES = ["neutral", "info", "success", "warning", "danger"];
const ALERT_NAMES = ["info", "success", "warning", "destructive"];

const cvaButton = cva(
  "inline-flex items-center justify-center gap-2 rounded-md text-sm font-medium transition-colors focus-visible:ring-2",
  {
    variants: {
      variant: {
        primary: "bg-primary text-primary-foreground hover:bg-primary/90",
        secondary: "bg-secondary text-secondary-foreground hover:bg-secondary/80",
        ghost: "hover:bg-accent hover:text-accent-foreground",
        destructive: "bg-destructive text-destructive-foreground hover:bg-destructive/90",
      },
      size: {
        sm: "h-8 px-3 text-xs",
        md: "h-9 px-4",
        lg: "h-10 px-6 text-base",
      },
      fullWidth: {
        true: "w-full",
        false: "",
      },
    },
    defaultVariants: { variant: "primary", size: "md", fullWidth: false },
  },
);

const cvaButtonCompound = cva(
  "inline-flex items-center justify-center gap-2 rounded-md text-sm font-medium transition-colors focus-visible:ring-2",
  {
    variants: {
      variant: {
        primary: "bg-primary text-primary-foreground hover:bg-primary/90",
        ghost: "hover:bg-accent hover:text-accent-foreground",
      },
      size: { sm: "h-8 px-3 text-xs", md: "h-9 px-4" },
    },
    compoundVariants: [{ variant: "ghost", size: "sm", class: "px-2" }],
    defaultVariants: { variant: "primary", size: "md" },
  },
);

const cvaIconButton = cva(
  "inline-flex items-center justify-center rounded-md text-sm font-medium h-9 px-4",
  {
    variants: {
      variant: {
        primary: "bg-primary text-primary-foreground",
        secondary: "bg-secondary text-secondary-foreground",
        ghost: "hover:bg-accent",
        destructive: "bg-destructive text-destructive-foreground",
      },
    },
    defaultVariants: { variant: "primary" },
  },
);

const cvaBadge = cva(
  "inline-flex items-center rounded-full px-2.5 py-0.5 text-xs font-semibold transition-colors",
  {
    variants: {
      tone: {
        neutral: "bg-secondary text-secondary-foreground",
        info: "bg-primary text-primary-foreground",
        success: "bg-accent text-accent-foreground",
        warning: "bg-muted text-foreground",
        danger: "bg-destructive text-destructive-foreground",
      },
    },
    defaultVariants: { tone: "neutral" },
  },
);

const cvaCard = cva(
  "flex flex-col gap-4 rounded-xl border border-border bg-background p-6 text-foreground",
  {
    variants: { elevated: { true: "shadow-card-shadow", false: "shadow-none" } },
    defaultVariants: { elevated: false },
  },
);

const cvaInput = cva(
  "flex w-full rounded-md border border-input bg-background text-sm text-foreground focus-visible:ring-2",
  {
    variants: {
      size: { sm: "h-8 px-2.5 text-xs", md: "h-9 px-3", lg: "h-10 px-4 text-base" },
      invalid: { true: "border-destructive ring-destructive", false: "" },
    },
    defaultVariants: { size: "md", invalid: false },
  },
);

const cvaAlert = cva("relative flex items-start gap-3 rounded-lg border p-4 text-sm", {
  variants: {
    tone: {
      info: "border-border bg-background text-foreground",
      success: "border-border bg-secondary text-secondary-foreground",
      warning: "border-border bg-muted text-foreground",
      destructive: "border-destructive bg-destructive text-destructive-foreground",
    },
  },
  defaultVariants: { tone: "info" },
});

const cvaAvatar = cva(
  "relative inline-flex shrink-0 items-center justify-center overflow-hidden rounded-full bg-muted font-medium text-muted-foreground",
  {
    variants: {
      size: { sm: "size-8 text-xs", md: "size-10 text-sm", lg: "size-12 text-base" },
    },
    defaultVariants: { size: "md" },
  },
);

const cvaSegItem = cva(
  "relative z-10 inline-flex items-center justify-center font-medium text-muted-foreground data-selected:text-foreground",
  {
    variants: {
      size: { sm: "px-2.5 py-1 text-xs", md: "px-3 py-1.5 text-sm", lg: "px-4 py-2 text-base" },
    },
    defaultVariants: { size: "md" },
  },
);

export const cvaTwMerge = {
  destructiveIconButton() {
    return twMergeLru(
      clsx(
        "inline-flex items-center justify-center rounded-md text-sm font-medium h-9 px-4 bg-primary text-primary-foreground",
        "bg-destructive text-destructive-foreground",
        "size-9 px-0",
      ),
    );
  },
  staticPrimarySmButton() {
    return twMergeLru(cvaButton({ variant: "primary", size: "sm", fullWidth: false }));
  },
  staticGhostSmButton() {
    return twMergeLru(cvaButtonCompound({ variant: "ghost", size: "sm" }));
  },
  buttonStyle(p) {
    return twMergeLru(
      cvaButton({
        variant: VARIANT_NAMES[p.v],
        size: SIZE_NAMES[p.s],
        fullWidth: p.fw,
        className: p.cls,
      }),
    );
  },
  iconButtonStyle(v, extra) {
    return twMergeLru(cvaIconButton({ variant: VARIANT_NAMES[v] }), "size-9 px-0", extra);
  },
  badgeStyle(t, extra) {
    return twMergeLru(cvaBadge({ tone: BADGE_NAMES[t], className: extra }));
  },
  cardStyle(elev, extra) {
    return twMergeLru(cvaCard({ elevated: elev, className: extra }));
  },
  inputStyle(s, inv, extra) {
    return twMergeLru(cvaInput({ size: SIZE_NAMES[s], invalid: inv, className: extra }));
  },
  alertStyle(t, extra) {
    return twMergeLru(cvaAlert({ tone: ALERT_NAMES[t], className: extra }));
  },
  avatarStyle(s, extra) {
    return twMergeLru(cvaAvatar({ size: SIZE_NAMES[s], className: extra }));
  },
  segmentedStyle(s, ov) {
    return {
      root: twMergeLru("relative inline-flex items-center rounded-lg bg-muted p-1", ov.root),
      indicator: twMergeLru("absolute rounded-md bg-background shadow-sm transition-all", ov.indicator),
      item: twMergeLru(cvaSegItem({ size: SIZE_NAMES[s], className: ov.item })),
    };
  },
  dialogStyle(ov) {
    return {
      backdrop: twMergeLru("fixed inset-0 z-50 bg-black/50 data-starting-style:opacity-0 data-ending-style:opacity-0", ov.backdrop),
      content: twMergeLru("relative z-50 w-full max-w-lg rounded-xl bg-background p-6 shadow-lg", ov.content),
      title: twMergeLru("text-lg font-semibold text-foreground", ov.title),
      description: twMergeLru("text-sm text-muted-foreground", ov.description),
      footer: twMergeLru("flex items-center justify-end gap-2 mt-4", ov.footer),
    };
  },
  mergeRuntime(chunks) {
    return twMergeLru(chunks);
  },
};
