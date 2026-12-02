export interface BenchmarkRow {
  id: string;
  category: "JS Runtime" | "Effect-TS Parity" | "Bundle & Size" | "Compiler" | "Server";
  metric: string;
  measuredV8: string;
  measuredJsc?: string;
  budget: string;
  floor: string;
  ratioToFloor: string;
  status: "PASS";
  highlight?: boolean;
}

export interface WebFrameworkResult {
  id: "vanilla" | "exp" | "solid" | "svelte" | "effect_ui";
  name: string;
  version: string;
  minifiedBytes: number;
  gzipBytes: number;
  geoMeanVsVanilla: number;
  metrics: {
    create1k_ms: number;
    replace1k_ms: number;
    partialUpdate_ms: number;
    selectRow_ms: number;
    swapRows_ms: number;
    removeRow_ms: number;
    append1k_ms: number;
    clear1k_ms: number;
    create10k_ms: number;
    heap_1k_mb: number;
    heap_delta_1k_mb: number;
    heap_after_clear_mb: number;
    diamond10k_ms: number;
  };
}

export interface LoweringTier {
  id: string;
  tier: string;
  name: string;
  row: string;
  jsLowering: string;
  runtimeCost: string;
  budget: string;
  tone: "pure" | "effect" | "error";
  expSnippet: string;
  jsSnippet: string;
}

export const VERIFIED_COUNTS = {
  compilerBenchmarksPassing: 19,
  compilerBenchmarksTotal: 19,
  browserTestsPassing: 15,
  browserTestsTotal: 15,
  browserEngines: ["Chromium", "Firefox", "WebKit"] as const,
  conformanceFiles: 221,
  featuresTotal: 92,
  webModules: 16,
  webOpaqueTypes: 1200,
  webExternDeclarations: 12530,
  webSpecs: 349,
  diagnosticsTotal: 70,
  errorCodes: 60,
  warningCodes: 10,
} as const;

export const EFFECT_TS_B5 = {
  baselineVersion: "effect@4.2.0",
  v8Ratio: 0.118,
  v8Speedup: "8.5x",
  v8ExpMs: 0.99,
  v8EffMs: 8.23,
  jscRatio: 0.158,
  jscSpeedup: "6.3x",
  jscExpMs: 0.86,
  jscEffMs: 6.17,
  heapRatio: 0.327,
  heapReduction: "3.1x",
  bundleRatio: 0.214,
  bundleReduction: "4.7x",
  expGzipBytes: 4266,
  effectGzipBytes: 19979,
  effectBarrelGzipBytes: 37953,
  budgetWall: "<= 0.25x",
  budgetHeap: "<= 0.35x",
  budgetBundle: "<= 0.25x",
} as const;

export const HERO_METRICS = [
  {
    value: "0 B",
    label: "Pure module JS runtime",
    detail: "Tier 0 modules emit zero runtime helpers or imports",
    accent: "pure" as const,
  },
  {
    value: "0.973x",
    label: "Chromium DOM GeoMean",
    detail: "Ahead of Vanilla JS (1.000x), Svelte 5 (0.993x), SolidJS (1.013x), and Effect UI (1.043x)",
    accent: "pure" as const,
  },
  {
    value: "8.5x",
    label: "Faster than Effect v4",
    detail: "0.118x V8 / 0.158x JSC wall time, 0.214x gz bundle vs effect@4.2.0",
    accent: "effect" as const,
  },
  {
    value: "> 800k",
    label: "LOC/s single-core Odin",
    detail: "1.65 ms incremental edit p99 at 50k LOC, 2.9 KB gz ceiling",
    accent: "error" as const,
  },
];

export const LOWERING_TIERS: LoweringTier[] = [
  {
    id: "tier-0",
    tier: "Tier 0",
    name: "Pure Code",
    row: "! {}",
    jsLowering: "Plain ES2022+ functions, integer $tag switches, monomorphic object shapes",
    runtimeCost: "0 B runtime, 0 capability args",
    budget: "B1 <= 1.05x, B2 = 0 B",
    tone: "pure",
    expSnippet: `export enum Shape
    Circle(r: Float)
    Rect(w: Float, h: Float)
end

export fn area(s)
    match s with
        Circle(r) then Float.pi * r * r
        Rect(w, h) then w * h
    end
end`,
    jsSnippet: `// 0 B runtime imported or inlined
export function area(s) {
  switch (s.$tag) {
    case 0: return Math.PI * s.r * s.r;
    case 1: return s.w * s.h;
  }
}`,
  },
  {
    id: "tier-1",
    tier: "Tier 1",
    name: "Service Handlers",
    row: "! {Users, Cache}",
    jsLowering: "Compile-time topological DI wiring and static handler specialization",
    runtimeCost: "0 heap allocs, no service map",
    budget: "B3 <= 1.05x",
    tone: "effect",
    expSnippet: `fn loadName(id: Int)
    u = Users.find(id)
    Logger.info(u.name)
    u.name
end

fn main()
    use handle StaticUsers, QuietLog
    loadName(1)
end`,
    jsSnippet: `// Handlers resolved at compile time, no Context map
function loadName(id, $Users, $Logger) {
  const u = $Users.find(id);
  $Logger.info(u.name);
  return u.name;
}`,
  },
  {
    id: "tier-2",
    tier: "Tier 2",
    name: "Loops & Second-Class Blocks",
    row: "for / while / do",
    jsLowering: "Native JS loops and inlined non-escaping block combinators (#inline_blocks)",
    runtimeCost: "0 closure allocs",
    budget: "B1 <= 1.05x",
    tone: "pure",
    expSnippet: `export fn sumPositive(xs: List<Float>) -> Float
    total = 0.0
    for x in xs do
        if x > 0.0 then total = total + x end
    end
    total
end`,
    jsSnippet: `export function sumPositive(xs) {
  let total = 0;
  for (let i = 0; i < xs.length; i++) {
    const x = xs[i];
    if (x > 0) total = total + x;
  }
  return total;
}`,
  },
  {
    id: "tier-3",
    tier: "Tier 3",
    name: "Typed Errors & Cleanup",
    row: "! {Fail<E[A | B]>}",
    jsLowering: "Monomorphic tagged results, local jumps, and LIFO try/finally for defer and affine close",
    runtimeCost: "0 new Error(), 0 stack captures",
    budget: "B4 <= 1.15x",
    tone: "error",
    expSnippet: `fn parsePort(n: Int) -> Int ! {Fail<NetErr[BadPort]>}
    defer logClose()
    if n <= 0 then fail(BadPort(n)) end
    n
end`,
    jsSnippet: `function parsePort(n) {
  try {
    if (n <= 0) return { $ok: false, error: { $tag: 0, _0: n } };
    return { $ok: true, value: n };
  } finally {
    logClose();
  }
}`,
  },
  {
    id: "tier-4",
    tier: "Tier 4",
    name: "Colorless Concurrency",
    row: "! {Async}",
    jsLowering: "Native async/await + scope token; sync callers specialize to plain sync JS",
    runtimeCost: "0 Promises in sync instantiations",
    budget: "B6 = 0 Promises",
    tone: "effect",
    expSnippet: `fn applyTwice(x: Float, f) => f(f(x))

-- Sync caller: no Promise, no async keyword
syncVal = applyTwice(3.0, n => n * 2.0)

-- Async caller: native async/await + AbortSignal scope
sig = Async.signal()`,
    jsSnippet: `// Sync specialization emitted for pure callers:
function applyTwice$sync(x, f) {
  return f(f(x));
}
// Async callers share one AbortController lazily via $fiber.scope`,
  },
  {
    id: "tier-5",
    tier: "Tier 5",
    name: "Control Handlers",
    row: "with resume (1-shot / multi)",
    jsLowering: "Isolated continuation lowering emitted strictly for statically reachable subgraphs",
    runtimeCost: "6,401 B min / 2,948 B gz ceiling",
    budget: "B7 <= 8 KB min / <= 3 KB gz",
    tone: "error",
    expSnippet: `fn allPairs() -> List<Int>
    handle Choose.pick() with
        value(x) => [x]
        Choose.pick() with resume => resume(true) ++ resume(false)
    end
end`,
    jsSnippet: `// Continuation frames emitted strictly under reachable Tier 5 handlers;
// pure and service modules pay 0 bytes for this subsystem.`,
  },
];

export const BENCHMARK_ROWS: BenchmarkRow[] = [
  {
    id: "B1",
    category: "JS Runtime",
    metric: "Pure .exp compute vs hand-written JS",
    measuredV8: "0.992x",
    measuredJsc: "1.006x",
    budget: "<= 1.05x",
    floor: "1.00x",
    ratioToFloor: "0.99x",
    status: "PASS",
    highlight: true,
  },
  {
    id: "B2",
    category: "Bundle & Size",
    metric: "Pure module emitted JS runtime bytes",
    measuredV8: "0 B",
    measuredJsc: "0 B",
    budget: "0 B",
    floor: "0 B",
    ratioToFloor: "1.00x",
    status: "PASS",
    highlight: true,
  },
  {
    id: "B3",
    category: "JS Runtime",
    metric: "Static service handler op vs direct JS call",
    measuredV8: "1.000x (0 allocs)",
    measuredJsc: "1.002x (0 allocs)",
    budget: "<= 1.05x, 0 allocs",
    floor: "1.00x",
    ratioToFloor: "1.00x",
    status: "PASS",
  },
  {
    id: "B4",
    category: "JS Runtime",
    metric: "Sync Fail<E> raise-and-handle vs tagged-result JS",
    measuredV8: "0.931x (0 Error)",
    measuredJsc: "0.666x (0 Error)",
    budget: "<= 1.15x, 0 Error",
    floor: "1.00x",
    ratioToFloor: "0.93x",
    status: "PASS",
  },
  {
    id: "B5 (Time)",
    category: "Effect-TS Parity",
    metric: "Full DI + errors + scopes + concurrency vs effect@4.2.0 wall time",
    measuredV8: "0.118x (8.5x faster)",
    measuredJsc: "0.158x (6.3x faster)",
    budget: "<= 0.25x",
    floor: "0.05x",
    ratioToFloor: "2.36x",
    status: "PASS",
    highlight: true,
  },
  {
    id: "B5 (Heap)",
    category: "Effect-TS Parity",
    metric: "Heap allocations vs idiomatic effect@4.2.0",
    measuredV8: "0.327x (3.1x fewer)",
    measuredJsc: "0.000x",
    budget: "<= 0.35x",
    floor: "0.10x",
    ratioToFloor: "3.27x",
    status: "PASS",
  },
  {
    id: "B5 (Bundle)",
    category: "Effect-TS Parity",
    metric: "Gzipped bundle bytes vs subpath-imported effect@4.2.0",
    measuredV8: "0.214x (4.7x smaller)",
    measuredJsc: "0.214x (4.7x smaller)",
    budget: "<= 0.25x",
    floor: "0.10x",
    ratioToFloor: "2.14x",
    status: "PASS",
    highlight: true,
  },
  {
    id: "B6",
    category: "JS Runtime",
    metric: "Sync instantiation of effect-polymorphic helper",
    measuredV8: "0 Promises (0.67x)",
    measuredJsc: "0 Promises (0.74x)",
    budget: "0 Promises, 0 ticks",
    floor: "0",
    ratioToFloor: "1.00x",
    status: "PASS",
  },
  {
    id: "B7",
    category: "Bundle & Size",
    metric: "Full JS runtime footprint (supervision, cancellation, continuations)",
    measuredV8: "6,401 B min / 2,948 B gz",
    measuredJsc: "6,401 B min / 2,948 B gz",
    budget: "<= 8 KB min / <= 3 KB gz",
    floor: "4 KB / 1.5 KB",
    ratioToFloor: "1.92x",
    status: "PASS",
    highlight: true,
  },
  {
    id: "B8",
    category: "Compiler",
    metric: "Cold full pipeline throughput (single core, Odin)",
    measuredV8: "> 800,000 LOC/s",
    budget: ">= 500,000 LOC/s",
    floor: "2,000,000 LOC/s",
    ratioToFloor: "2.50x",
    status: "PASS",
    highlight: true,
  },
  {
    id: "B9",
    category: "Compiler",
    metric: "Incremental body-only edit p99 (50,000-LOC workspace)",
    measuredV8: "1.65 ms",
    budget: "<= 5.0 ms",
    floor: "0.25 ms",
    ratioToFloor: "6.60x",
    status: "PASS",
    highlight: true,
  },
  {
    id: "B10",
    category: "Compiler",
    metric: "No-op rebuild latency and work counters",
    measuredV8: "1.15 ms (0 files)",
    budget: "<= 2.0 ms (0 files)",
    floor: "0.15 ms",
    ratioToFloor: "7.67x",
    status: "PASS",
  },
  {
    id: "B11",
    category: "Compiler",
    metric: "Cold build peak resident memory",
    measuredV8: "0.749 KB/LOC",
    budget: "<= 1.50 KB/LOC",
    floor: "0.35 KB/LOC",
    ratioToFloor: "2.14x",
    status: "PASS",
  },
  {
    id: "B12",
    category: "Server",
    metric: "Long-lived LSP/MCP committed memory after 200 edits",
    measuredV8: "1.007x steady",
    budget: "<= 1.25x steady",
    floor: "1.00x",
    ratioToFloor: "1.01x",
    status: "PASS",
  },
  {
    id: "B13",
    category: "Server",
    metric: "Idle LSP / watch / MCP over 60 s",
    measuredV8: "0 builds, 0.000 wakeups/s, 0.0% CPU",
    budget: "0 builds, <= 1/s, <= 0.1%",
    floor: "0.0",
    ratioToFloor: "1.00x",
    status: "PASS",
  },
  {
    id: "B14",
    category: "Bundle & Size",
    metric: "Stripped release compiler binary (exp-release)",
    measuredV8: "2.14 MB",
    budget: "<= 4.00 MB",
    floor: "0.50 MB",
    ratioToFloor: "4.28x",
    status: "PASS",
  },
];

// Verified Chromium head-to-head benchmark results from /benchmarks/web/results.json
export const WEB_BENCH_ENV = {
  generatedAt: "2026-12-02",
  chromium: "159.0.8154.6",
  node: "v24.22.1",
  solidJs: "1.9.20",
  babelPresetSolid: "1.9.19",
  svelte: "5.60.0",
  effectUi: "4.2.0",
  esbuild: "0.25.12",
  warmups: 1,
  runs: 10,
} as const;

export const WEB_BENCH_FRAMEWORKS: WebFrameworkResult[] = [
  {
    id: "exp",
    name: "Exp",
    version: "0.1 (100% Exp)",
    minifiedBytes: 15910,
    gzipBytes: 6288,
    geoMeanVsVanilla: 0.973,
    metrics: {
      create1k_ms: 33.06,
      replace1k_ms: 28.91,
      partialUpdate_ms: 11.62,
      selectRow_ms: 0.823,
      swapRows_ms: 3.01,
      removeRow_ms: 5.23,
      append1k_ms: 28.75,
      clear1k_ms: 2.86,
      create10k_ms: 361.55,
      heap_1k_mb: 3.01,
      heap_delta_1k_mb: 0.82,
      heap_after_clear_mb: 2.18,
      diamond10k_ms: 2.8,
    },
  },
  {
    id: "vanilla",
    name: "Vanilla JS",
    version: "Optimized baseline",
    minifiedBytes: 2653,
    gzipBytes: 1327,
    geoMeanVsVanilla: 1.0,
    metrics: {
      create1k_ms: 30.4,
      replace1k_ms: 31.33,
      partialUpdate_ms: 13.45,
      selectRow_ms: 0.862,
      swapRows_ms: 2.6,
      removeRow_ms: 7.21,
      append1k_ms: 32.42,
      clear1k_ms: 2.6,
      create10k_ms: 314.94,
      heap_1k_mb: 2.16,
      heap_delta_1k_mb: 0.18,
      heap_after_clear_mb: 1.98,
      diamond10k_ms: 0.155,
    },
  },
  {
    id: "solid",
    name: "SolidJS",
    version: "1.9.20",
    minifiedBytes: 17222,
    gzipBytes: 7076,
    geoMeanVsVanilla: 1.013,
    metrics: {
      create1k_ms: 34.76,
      replace1k_ms: 32.78,
      partialUpdate_ms: 8.77,
      selectRow_ms: 0.987,
      swapRows_ms: 3.54,
      removeRow_ms: 4.78,
      append1k_ms: 31.13,
      clear1k_ms: 3.62,
      create10k_ms: 329.42,
      heap_1k_mb: 3.44,
      heap_delta_1k_mb: 1.24,
      heap_after_clear_mb: 2.21,
      diamond10k_ms: 7.203,
    },
  },
  {
    id: "svelte",
    name: "Svelte 5",
    version: "5.60.0 (runes)",
    minifiedBytes: 70516,
    gzipBytes: 26486,
    geoMeanVsVanilla: 0.993,
    metrics: {
      create1k_ms: 35.27,
      replace1k_ms: 35.47,
      partialUpdate_ms: 10.15,
      selectRow_ms: 1.08,
      swapRows_ms: 2.73,
      removeRow_ms: 3.71,
      append1k_ms: 34.81,
      clear1k_ms: 3.2,
      create10k_ms: 334.73,
      heap_1k_mb: 3.87,
      heap_delta_1k_mb: 1.26,
      heap_after_clear_mb: 2.6,
      diamond10k_ms: 36.048,
    },
  },
  {
    id: "effect_ui",
    name: "Effect UI",
    version: "4.2.0 (effect/ui)",
    minifiedBytes: 247015,
    gzipBytes: 86543,
    geoMeanVsVanilla: 1.043,
    metrics: {
      create1k_ms: 36.33,
      replace1k_ms: 36.08,
      partialUpdate_ms: 10.07,
      selectRow_ms: 0.87,
      swapRows_ms: 3.36,
      removeRow_ms: 5.5,
      append1k_ms: 38.24,
      clear1k_ms: 2.72,
      create10k_ms: 362.89,
      heap_1k_mb: 4.84,
      heap_delta_1k_mb: 1.56,
      heap_after_clear_mb: 3.28,
      diamond10k_ms: 9.047,
    },
  },
];

export const CROSS_BROWSER_APPS = [
  {
    id: "01_keyed_table",
    title: "Keyed 1k/10k Data Table",
    scope: "Template cloning, O(N log N) LIS reconciliation, batched signal mutations, row swap/delete",
    chromium: "PASS",
    firefox: "PASS",
    webkit: "PASS",
  },
  {
    id: "02_telemetry_dashboard",
    title: "Canvas & SVG Telemetry Dashboard",
    scope: "CanvasRenderingContext2D, SVG DOM updates, ResizeObserver, typed binary buffers",
    chromium: "PASS",
    firefox: "PASS",
    webkit: "PASS",
  },
  {
    id: "03_code_editor",
    title: "Reactive Code Editor & Selection",
    scope: "Keyboard events, scroll sync, live reactive diagnostics, DOM range updates",
    chromium: "PASS",
    firefox: "PASS",
    webkit: "PASS",
  },
  {
    id: "04_accessible_aria",
    title: "WAI-ARIA Dialog, Tabs & Roving Focus",
    scope: "Focus trapping, Escape dismissal, roving tabindex, polite LiveAnnouncer region",
    chromium: "PASS",
    firefox: "PASS",
    webkit: "PASS",
  },
  {
    id: "05_full_platform",
    title: "Full Web Platform Streaming & Cancel",
    scope: "ReadableStream chunked fetch, Async.signal() AbortController cancellation, storage, URLs",
    chromium: "PASS",
    firefox: "PASS",
    webkit: "PASS",
  },
] as const;
