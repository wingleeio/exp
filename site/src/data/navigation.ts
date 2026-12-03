import { UI_KIT_CATEGORIES, UI_KIT_PRIMITIVES, type UiKitPrimitive } from "./ui-kit";

export type DocsDomain = "language" | "fullstack" | "ui-kit";

export interface NavItem {
  title: string;
  href: string;
  description: string;
  badge?: string;
}

export interface NavGroup {
  label: string;
  items: NavItem[];
  showCount?: boolean;
}

export interface DocsDomainMeta {
  id: DocsDomain;
  label: string;
  shortLabel: string;
  href: string;
  description: string;
}

export const DOCS_DOMAINS: DocsDomainMeta[] = [
  {
    id: "language",
    label: "Language",
    shortLabel: "Language",
    href: "/docs/getting-started",
    description: "Core syntax, Hindley-Milner types, algebraic effects, concurrency, Odin macros, and toolchain.",
  },
  {
    id: "fullstack",
    label: "Full-Stack",
    shortLabel: "Full-Stack",
    href: "/docs/fullstack",
    description: "AOT schemas, HTTP APIs, RPC, Cloudflare Durable Objects, and native Workers, Bun, and Node runtimes.",
  },
  {
    id: "ui-kit",
    label: "UI Kit",
    shortLabel: "UI Kit",
    href: "/docs/ui-kit",
    description: "58 portable UI primitives, lexical scope effects, multi-target EXP UI, and Agent Bridge.",
  },
];

export const TOP_NAV = [
  { label: "Docs", href: "/docs/getting-started" },
  { label: "Full-Stack", href: "/docs/fullstack" },
  { label: "UI Kit", href: "/docs/ui-kit" },
  { label: "Playground", href: "/playground" },
  { label: "Benchmarks", href: "/docs/benchmarks" },
];

export function uiKitSlug(id: string): string {
  return id.replace(/_/g, "-");
}

const UPPER_TOKENS = new Set(["otp", "id", "ide", "url", "ui", "api", "dom", "ssr"]);

export function formatUiKitTitle(prim: UiKitPrimitive): string {
  const maybeNamed = prim as UiKitPrimitive & { name?: string };
  if (typeof maybeNamed.name === "string" && maybeNamed.name.trim().length > 0) {
    return maybeNamed.name;
  }
  return prim.id
    .split("_")
    .map((part) => {
      if (UPPER_TOKENS.has(part.toLowerCase())) {
        return part.toUpperCase();
      }
      return part.charAt(0).toUpperCase() + part.slice(1);
    })
    .join(" ");
}

export const LANGUAGE_SIDEBAR: NavGroup[] = [
  {
    label: "Start Here",
    items: [
      {
        title: "Documentation Hub",
        href: "/docs",
        description: "Navigate Exp across the core language, full-stack runtime ecosystem, and 58-primitive UI Kit.",
      },
      {
        title: "Getting Started",
        href: "/docs/getting-started",
        description: "Build the Odin compiler, compile your first module, and inspect emitted ES2022+ JS and .d.mts.",
      },
      {
        title: "Exp vs Effect v4",
        href: "/docs/effect-ts",
        description: "Side-by-side comparison of Layers, TaggedErrors, Scopes, and verified B5 parity numbers against effect@4.2.0.",
      },
    ],
  },
  {
    label: "Core Language",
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
        description: "Async.scope, Async.signal(), Async.onCancel(), row-mapped Async.all, Semaphore, Channel, and virtual clock.",
      },
    ],
  },
  {
    label: "Macros & Interop",
    items: [
      {
        title: "Odin Compile-Time Macros",
        href: "/docs/macros",
        description: "Sandboxed pure-Odin Wasm32 macro host, 3-phase expansion, Odin Macro SDK, and lockfile capability security.",
      },
      {
        title: "JavaScript & TS Interop",
        href: "/docs/js-interop",
        description: "Zero-overhead #extern bindings, Promise bridging, exception boundaries, ESM, Source Maps, and .d.mts.",
      },
      {
        title: "Web Platform & DOM",
        href: "/docs/web-platform",
        description: "1,200 Web IDL host types, 12,530 zero-overhead externs, fine-grained signals, and cross-browser parity.",
      },
    ],
  },
  {
    label: "Reference",
    items: [
      {
        title: "CLI, LSP & MCP Toolchain",
        href: "/docs/toolchain",
        description: "exp build, check, macro build, expand, sig, diff, fmt, fix, test, lsp, mcp, and all 81 diagnostic codes.",
      },
      {
        title: "Benchmarks & Floors",
        href: "/docs/benchmarks",
        description: "Chromium Web Framework benchmarks, full-stack floors, Tiers 0 to 5, and verified B1 to B14 measurements.",
      },
    ],
  },
];

export const FULLSTACK_SIDEBAR: NavGroup[] = [
  {
    label: "Architecture",
    items: [
      {
        title: "Full-Stack Overview",
        href: "/docs/fullstack",
        description: "Mental model, modular exp/* package map, vertical-slice request flow, and deep-dive architecture guides.",
      },
    ],
  },
  {
    label: "Data & Contracts",
    items: [
      {
        title: "Schema, Models & LSP",
        href: "/docs/schema",
        description: "AOT #derive(schema.Codec), #schema.model projections, 5 Secret<T> policies, evolution, and live LSP quick-fixes.",
      },
      {
        title: "HTTP APIs, Auth & RPC",
        href: "/docs/http-and-rpc",
        description: "Declarative #api.group contracts, OpenAPI 3.1.0, server-side AuthGuard, TransportError, and streaming RPC.",
      },
    ],
  },
  {
    label: "State & Runtimes",
    items: [
      {
        title: "Durable Objects & Consistency",
        href: "/docs/durable-objects",
        description: "#durable.export_class, IdempotencyStore, Versioned<T> CAS, TransactionalOutbox, DoSockets, and TestNamespace.",
      },
      {
        title: "Runtimes: Workers, Bun & Node",
        href: "/docs/runtimes",
        description: "Portable exp/platform effects + TestRuntime alongside full native Cloudflare Workers, Bun, and Node.js bindings.",
      },
    ],
  },
  {
    label: "Compare & Measure",
    items: [
      {
        title: "Exp vs Effect v4",
        href: "/docs/effect-ts",
        description: "Side-by-side comparison of Layers, TaggedErrors, Scopes, and verified B5 parity numbers against effect@4.2.0.",
      },
      {
        title: "Benchmarks & Floors",
        href: "/docs/benchmarks",
        description: "Measured full-stack router, Durable Objects, schema, and Chromium DOM floor benchmarks.",
      },
    ],
  },
];

export const UI_KIT_SIDEBAR: NavGroup[] = [
  {
    label: "Overview",
    items: [
      {
        title: "UI Kit Introduction",
        href: "/docs/ui-kit",
        description: "58 portable zero-web_dom primitives, lexical scope effects, behaviors, and interactive catalog.",
      },
      {
        title: "EXP UI Architecture",
        href: "/docs/exp-ui",
        description: "Multi-target UI macros (Web DOM, SSR, C99 Aether, Headless AI), #ui.store services, and O(1) Selector.",
      },
      {
        title: "Building Custom Primitives",
        href: "/docs/custom-primitives",
        description: "Author accessible, multi-target, agent-ready compound components with exp/ui/primitive.",
        badge: "SDK",
      },
      {
        title: "Styling & Design Systems",
        href: "/docs/styling",
        description: "Compile-time style merging, typed variants, multi-platform tokens, semantic states, and #style.strict.",
        badge: "Style",
      },
      {
        title: "Behaviors & Targets",
        href: "/docs/ui-kit#targets",
        description: "Portable FocusHost, OverlayHost, AnnouncerHost, MediaHost, and TimerHost across all 4 targets.",
      },
      {
        title: "Agent Bridge & Testing",
        href: "/docs/ui-kit#agent",
        description: "Privacy-enforcing [REDACTED] snapshots, WebMCP integration, and sub-ms headless UiTestSession tests.",
      },
    ],
  },
  ...UI_KIT_CATEGORIES.map((category) => ({
    label: category,
    showCount: true,
    items: UI_KIT_PRIMITIVES.filter((p) => p.category === category).map((prim) => ({
      title: formatUiKitTitle(prim),
      href: `/docs/ui-kit/${uiKitSlug(prim.id)}`,
      description: prim.summary,
    })),
  })),
];

export function inferDocsDomain(pathname: string): DocsDomain {
  const normalized = pathname.replace(/\/$/, "") || "/";
  if (
    normalized === "/docs/ui-kit" ||
    normalized.startsWith("/docs/ui-kit/") ||
    normalized === "/docs/exp-ui" ||
    normalized.startsWith("/docs/exp-ui/") ||
    normalized === "/docs/custom-primitives" ||
    normalized.startsWith("/docs/custom-primitives/") ||
    normalized === "/docs/styling" ||
    normalized.startsWith("/docs/styling/")
  ) {
    return "ui-kit";
  }
  if (
    normalized === "/docs/fullstack" ||
    normalized.startsWith("/docs/fullstack/") ||
    normalized === "/docs/schema" ||
    normalized.startsWith("/docs/schema/") ||
    normalized === "/docs/http-and-rpc" ||
    normalized.startsWith("/docs/http-and-rpc/") ||
    normalized === "/docs/durable-objects" ||
    normalized.startsWith("/docs/durable-objects/") ||
    normalized === "/docs/runtimes" ||
    normalized.startsWith("/docs/runtimes/")
  ) {
    return "fullstack";
  }
  return "language";
}

export function getSidebarForDomain(domain: DocsDomain): NavGroup[] {
  switch (domain) {
    case "fullstack":
      return FULLSTACK_SIDEBAR;
    case "ui-kit":
      return UI_KIT_SIDEBAR;
    case "language":
    default:
      return LANGUAGE_SIDEBAR;
  }
}

export function getDomainMeta(domain: DocsDomain): DocsDomainMeta {
  return DOCS_DOMAINS.find((d) => d.id === domain) ?? DOCS_DOMAINS[0];
}

export function findNavGroupForPath(pathname: string, domain: DocsDomain): NavGroup | null {
  const normalized = pathname.replace(/\/$/, "") || "/docs";
  const sidebar = getSidebarForDomain(domain);
  for (const group of sidebar) {
    if (group.items.some((item) => item.href === normalized)) {
      return group;
    }
  }
  return null;
}

// Backwards-compatible alias for core documentation navigation
export const DOCS_SIDEBAR: NavGroup[] = LANGUAGE_SIDEBAR;

// Deduplicated list of guide pages across all 3 domains (excludes individual 58 UI primitives & hash anchors)
const ALL_GUIDE_CANDIDATES: NavItem[] = [
  ...LANGUAGE_SIDEBAR.flatMap((g) => g.items),
  ...FULLSTACK_SIDEBAR.flatMap((g) => g.items),
  ...UI_KIT_SIDEBAR[0].items.filter((item) => !item.href.includes("#")),
];

const seenHrefs = new Set<string>();
export const FLAT_DOCS: NavItem[] = ALL_GUIDE_CANDIDATES.filter((item) => {
  if (item.href.includes("#") || seenHrefs.has(item.href)) return false;
  seenHrefs.add(item.href);
  return true;
});

export function getPrevNextDocs(
  currentHref: string,
  domain?: DocsDomain,
): {
  prev: NavItem | null;
  next: NavItem | null;
} {
  const normalized = currentHref.replace(/\/$/, "") || "/docs";
  const resolvedDomain = domain ?? inferDocsDomain(normalized);
  const items = getSidebarForDomain(resolvedDomain)
    .flatMap((g) => g.items)
    .filter((item) => !item.href.includes("#"));
  const idx = items.findIndex((item) => item.href === normalized);
  if (idx === -1) return { prev: null, next: null };
  return {
    prev: idx > 0 ? items[idx - 1] : null,
    next: idx < items.length - 1 ? items[idx + 1] : null,
  };
}
