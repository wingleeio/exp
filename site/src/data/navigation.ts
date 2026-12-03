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
  { label: "Full-Stack", href: "/docs/fullstack" },
  { label: "EXP UI", href: "/docs/exp-ui" },
  { label: "Macros", href: "/docs/macros" },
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
        description: "Build the Odin compiler, compile your first module, and inspect emitted ES2022+ JS and .d.ts.",
      },
      {
        title: "Full-Stack & Runtimes",
        href: "/docs/fullstack",
        description: "exp/schema (5 secret policies + live LSP fixes), native Bun/Node/Workerd bindings, HTTP/RPC, and Durable Objects.",
        badge: "exp/*",
      },
      {
        title: "EXP UI Framework",
        href: "/docs/exp-ui",
        description: "Multi-target UI macros (Web DOM, SSR, C99 Aether, Headless AI), #ui.store services, and 1.026x Chromium DOM.",
        badge: "1.026x",
      },
      {
        title: "UI Kit (58 Primitives)",
        href: "/docs/ui-kit",
        description: "Zero-web_dom portable primitives, lexical scope effects, Web/SSR/Headless/Aether targets, Agent Bridge & WebMCP.",
        badge: "58",
      },
      {
        title: "Web Platform & Reactive DOM",
        href: "/docs/web-platform",
        description: "1,200 Web IDL host types, 12,530 zero-overhead externs, fine-grained signals, and 15/15 cross-browser suite.",
        badge: "15/15",
      },
      {
        title: "Exp vs Effect v4",
        href: "/docs/effect-ts",
        description: "Side-by-side comparison of Layers, TaggedErrors, Scopes, and verified B5 parity numbers against effect@4.2.0.",
        badge: "8.5x",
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
        title: "Type System & Traits",
        href: "/docs/types",
        description: "Hindley-Milner inference, structural records, structs with mut fields, enums, Union2..4, and Row.map.",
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
        description: "Restrictable Fail<T[A | B]> subtraction, defects vs errors, affine linearity (E1), and LIFO defer.",
      },
      {
        title: "Colorless Concurrency",
        href: "/docs/concurrency",
        description: "Async.scope, Async.signal(), Async.onCancel(), row-mapped Async.all, Semaphore, Channel, virtual clock.",
      },
    ],
  },
  {
    label: "Tooling & Backends",
    items: [
      {
        title: "JavaScript & TS Interop",
        href: "/docs/js-interop",
        description: "Zero-overhead #extern bindings, Promise bridging, exception boundaries, ESM, Source Maps, and .d.mts.",
      },
      {
        title: "Compile-Time Macros (Odin)",
        href: "/docs/macros",
        description: "Sandboxed pure-Odin Wasm32 macro host, 3-phase expansion, Odin Macro SDK, and lockfile capability security.",
        badge: "Odin",
      },
      {
        title: "CLI, LSP & MCP Toolchain",
        href: "/docs/toolchain",
        description: "exp build, check, macro build, expand, sig, diff, fmt, fix, test, lsp, mcp, and all 81 diagnostic codes.",
      },
      {
        title: "Benchmarks & Budgets",
        href: "/docs/benchmarks",
        description: "Chromium Web Framework benchmarks, Tiers 0 to 5, and full verified B1 to B14 measurements.",
        badge: "19/19",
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
