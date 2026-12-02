export interface NavItem {
  title: string;
  href: string;
  description: string;
  badge?: string;
}

export interface NavGroup {
  label: string;
  items: NavItem[];
}

export const TOP_NAV = [
  { label: "Docs", href: "/docs/getting-started" },
  { label: "Playground", href: "/playground" },
  { label: "Benchmarks", href: "/docs/benchmarks" },
];

export const DOCS_SIDEBAR: NavGroup[] = [
  {
    label: "Guide",
    items: [
      {
        title: "Getting Started",
        href: "/docs/getting-started",
        description: "Install the Odin toolchain, compile your first .exp module, and inspect zero-overhead JS.",
      },
      {
        title: "Exp vs Effect-TS",
        href: "/docs/effect-ts",
        description: "Side-by-side comparison of Layers, TaggedErrors, Scopes, and verified benchmark numbers.",
        badge: "19–20×",
      },
    ],
  },
  {
    label: "Language",
    items: [
      {
        title: "Syntax & Control Flow",
        href: "/docs/syntax",
        description: "Minimal end-delimited blocks, mutable value semantics, loops, use flattening, and formatting.",
      },
      {
        title: "Type System & Abilities",
        href: "/docs/types",
        description: "Hindley–Milner inference, structural records, variants, distinct types, abilities, and Row.map.",
      },
    ],
  },
  {
    label: "Effects & Concurrency",
    items: [
      {
        title: "Algebraic Effects & DI",
        href: "/docs/effects",
        description: "Lexical capability passing, tunneling, service handlers, compile-time wiring, and with resume.",
      },
      {
        title: "Typed Errors & Resources",
        href: "/docs/errors-and-resources",
        description: "Restrictable Fail<T[A | B]> subtraction, defects vs errors, affine linearity (E¹), and LIFO defer.",
      },
      {
        title: "Colorless Concurrency",
        href: "/docs/concurrency",
        description: "Async.scope, fail-fast cancellation, row-mapped Async.all, retry, timeout, Semaphore, Channel, virtual clock.",
      },
    ],
  },
  {
    label: "Tooling & Backends",
    items: [
      {
        title: "JavaScript & TS Interop",
        href: "/docs/js-interop",
        description: "Typed #extern bindings, Promise bridging, exception boundaries, ESM, Source Maps, and strict .d.ts.",
      },
      {
        title: "CLI, LSP & MCP Toolchain",
        href: "/docs/toolchain",
        description: "exp build, check, sig, diff, fmt, fix, test, lsp, mcp, and the E0001–E0060 diagnostic catalog.",
      },
      {
        title: "Benchmarks & Budgets",
        href: "/docs/benchmarks",
        description: "Stratified lowering Tiers 0–5 and full verified B1–B14 measurements on V8, JSC, T0, and C99.",
        badge: "B1–B14",
      },
    ],
  },
];

export const FLAT_DOCS: NavItem[] = DOCS_SIDEBAR.flatMap((g) => g.items);

export function getPrevNextDocs(currentHref: string): {
  prev: NavItem | null;
  next: NavItem | null;
} {
  const normalized = currentHref.replace(/\/$/, "");
  const idx = FLAT_DOCS.findIndex((item) => item.href === normalized);
  if (idx === -1) return { prev: null, next: null };
  return {
    prev: idx > 0 ? FLAT_DOCS[idx - 1] : null,
    next: idx < FLAT_DOCS.length - 1 ? FLAT_DOCS[idx + 1] : null,
  };
}
