import { DIAGNOSTIC_CATALOG } from "./diagnostics";
import { FLAT_DOCS } from "./navigation";
import { PLAYGROUND_PRESETS } from "./presets";

export interface SearchEntry {
  id: string;
  group: "Pages" | "Language Concepts" | "Playground Presets" | "Diagnostics";
  title: string;
  subtitle: string;
  href: string;
  keywords: string[];
  badge?: string;
}

const CONCEPT_ENTRIES: SearchEntry[] = [
  {
    id: "concept-zero-runtime",
    group: "Language Concepts",
    title: "Tier 0 Pure Lowering (0 B Runtime)",
    subtitle: "Empty effect row compiles to plain ES2022+ JS with zero runtime imports",
    href: "/docs/benchmarks#tiers",
    keywords: ["tier 0", "pure", "zero overhead", "b1", "b2", "bundle"],
  },
  {
    id: "concept-fail-subtraction",
    group: "Language Concepts",
    title: "Restrictable Fail<T[A | B]> Error Subtraction",
    subtitle: "Handling constructors removes them from the inferred error row",
    href: "/docs/errors-and-resources#error-subtraction",
    keywords: ["fail", "error", "subtraction", "polarized", "union", "catch"],
  },
  {
    id: "concept-lexical-capabilities",
    group: "Language Concepts",
    title: "Lexical Capability Passing & Tunneling",
    subtitle: "Handlers bind lexically; polymorphic code forwards row variables opaquely",
    href: "/docs/effects#lexical-capabilities",
    keywords: ["capability", "tunneling", "handler", "effect row", "lexical"],
  },
  {
    id: "concept-compile-time-di",
    group: "Language Concepts",
    title: "Compile-Time Dependency Wiring (handle ... with)",
    subtitle: "Replaces Effect-TS Context & Layer with zero runtime service containers",
    href: "/docs/effects#dependency-wiring",
    keywords: ["di", "dependency injection", "layer", "context", "handle", "use handle"],
  },
  {
    id: "concept-affine-linearity",
    group: "Language Concepts",
    title: "Affine Resources, defer & Linearity (E¹)",
    subtitle: "fn T.close(self) and LIFO try/finally cleanup; multi-shot safety check",
    href: "/docs/errors-and-resources#affine-resources",
    keywords: ["affine", "defer", "close", "lifo", "linearity", "e1", "resource", "scope"],
  },
  {
    id: "concept-colorless-async",
    group: "Language Concepts",
    title: "Colorless Structured Concurrency (Async.scope)",
    subtitle: "No async/await syntax, Interrupt-Until-Resume cancellation, Channel/Semaphore invariants, virtual clock",
    href: "/docs/concurrency#async-scope",
    keywords: ["async", "await", "scope", "fiber", "join", "cancel", "channel", "semaphore", "virtual clock", "timeout", "retry", "invariants", "audit"],
  },
  {
    id: "concept-row-map",
    group: "Language Concepts",
    title: "Row-Generic Programming (Row.map / Row.fold)",
    subtitle: "Decidable Rose-style row mapping powering typed record Async.all and JSON decoding",
    href: "/docs/types#row-mapping",
    keywords: ["row", "row.map", "row.fold", "record", "structural", "polymorphism"],
  },
  {
    id: "concept-extern",
    group: "Language Concepts",
    title: "Typed JS/TS Foreign Interop (#extern)",
    subtitle: "Bridge Promises to Async and JS exceptions to Fail<E> with strict .d.ts emission",
    href: "/docs/js-interop#extern",
    keywords: ["extern", "js", "ts", "typescript", "dts", "promise", "throws", "fetch"],
  },
  {
    id: "concept-escape-modes",
    group: "Language Concepts",
    title: "Inferred Escape Modes (Blocks vs Closures)",
    subtitle: "Second-class do blocks mutate locals and inline with zero closure allocation",
    href: "/docs/syntax#escape-modes",
    keywords: ["escape", "second-class", "closure", "do block", "inline_blocks", "use"],
  },
  {
    id: "concept-c99-backend",
    group: "Language Concepts",
    title: "Interchangeable C99 Backend over Core IR",
    subtitle: "Zero JS leakage verified by three-way differential parity (T0, JS, C99)",
    href: "/docs/toolchain#backends",
    keywords: ["c99", "backend", "core ir", "t0", "oracle", "native"],
  },
];

export const SEARCH_INDEX: SearchEntry[] = [
  {
    id: "page-home",
    group: "Pages",
    title: "Home — Exp Language",
    subtitle: "Algebraic effects that compile away",
    href: "/",
    keywords: ["home", "overview", "landing"],
  },
  {
    id: "page-playground",
    group: "Pages",
    title: "Interactive Playground",
    subtitle: "Write, inspect types/effects, compile to JS/DTS/C99, and run Exp in the browser",
    href: "/playground",
    keywords: ["playground", "wasm", "repl", "editor", "try"],
    badge: "WASM",
  },
  ...FLAT_DOCS.map((doc) => ({
    id: `page-${doc.href}`,
    group: "Pages" as const,
    title: doc.title,
    subtitle: doc.description,
    href: doc.href,
    keywords: [doc.title.toLowerCase(), doc.description.toLowerCase()],
    badge: doc.badge,
  })),
  ...CONCEPT_ENTRIES,
  ...PLAYGROUND_PRESETS.map((preset) => ({
    id: `preset-${preset.id}`,
    group: "Playground Presets" as const,
    title: preset.label,
    subtitle: preset.tagline,
    href: `/playground?preset=${preset.id}`,
    keywords: [preset.label.toLowerCase(), preset.category.toLowerCase(), preset.tierLabel.toLowerCase()],
    badge: preset.tierLabel,
  })),
  ...DIAGNOSTIC_CATALOG.map((d) => ({
    id: `diag-${d.code}`,
    group: "Diagnostics" as const,
    title: `${d.code} · ${d.name}`,
    subtitle: d.summary,
    href: `/docs/toolchain#diag-${d.code}`,
    keywords: [d.code.toLowerCase(), d.name.toLowerCase(), d.category.toLowerCase(), d.summary.toLowerCase()],
    badge: d.category,
  })),
];
