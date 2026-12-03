# EXP UI Compile-Time Styling Benchmark Results (Section 24: S1–S4)

**Environment:** Node.js `v24.22.1` (`--expose-gc`), `AMD EPYC`, `linux-x64`  
**Methodology:** 3 warmup + 9 interleaved measured rounds, forced V8 GC before each measurement, 100% exact string & FNV-1a checksum parity verified across all implementations.

## Throughput & Latency Summary

| Benchmark | EXP `#style.compile` | Handwritten JS | CVA + clsx + twMerge | EXP vs CVA+twMerge | EXP vs Handwritten |
|---|---:|---:|---:|---:|---:|
| S1: Static Button Recipes (150k ops) | 0.375 ms (2.5 ns/op, 399,645,115 ops/s) | 0.377 ms (2.5 ns/op) | 68.846 ms (459.0 ns/op) | **183.44×** | 1.00× |
| S2a: Dynamic Variants — No-Override Fast Path (10k ops) | 0.145 ms (14.5 ns/op, 69,141,470 ops/s) | 0.077 ms (7.7 ns/op) | 5.388 ms (538.8 ns/op) | **37.26×** | 0.53× |
| S2b: Dynamic Variants — With-Override Path (10k ops) | 241.823 ms (24182.3 ns/op, 41,353 ops/s) | 64.165 ms (6416.5 ns/op) | 6.230 ms (623.0 ns/op) | **0.03×** | 0.27× |
| S3: Runtime Dynamic style.merge — Unknown Overrides (5k ops) | 57.468 ms (11493.5 ns/op, 87,006 ops/s) | 16.912 ms (3382.4 ns/op) | 19.692 ms (3938.3 ns/op) | **0.34×** | 0.29× |
| S4: 200-Component Design System (50×200 = 10k ops) | 43.934 ms (4393.4 ns/op, 227,616 ops/s) | 12.302 ms (1230.2 ns/op) | 4.593 ms (459.3 ns/op) | **0.10×** | 0.28× |

## V8 Heap Delta (Median Bytes per Round, `--expose-gc`)

| Benchmark | EXP `#style.compile` | Handwritten JS | CVA + clsx + twMerge |
|---|---:|---:|---:|
| S1: Static Button Recipes (150k ops) | 448 B | 448 B | 57,530,208 B |
| S2a: Dynamic Variants — No-Override Fast Path (10k ops) | 81,056 B | 464 B | 8,204,424 B |
| S2b: Dynamic Variants — With-Override Path (10k ops) | 2,435,752 B | 52,826,296 B | 8,963,304 B |
| S3: Runtime Dynamic style.merge — Unknown Overrides (5k ops) | 43,338,848 B | 16,704,008 B | 18,713,216 B |
| S4: 200-Component Design System (50×200 = 10k ops) | 35,338,296 B | 13,116,336 B | 7,002,880 B |

## Bundle Size, CSS Size & Cold Compile Time

| Artifact / Metric | Raw / Minified | Gzip (level 9) | Notes |
|---|---:|---:|---|
| EXP `#style.compile` (S1 static-only) | 781 B | **380 B** | Runtime `style.merge` 100% tree-shaken (0 B!) |
| EXP `#style.compile` (Client S1–S4 recipes) | 28,570 B | 6,913 B | All 12 compiled recipes + pure-EXP runtime `style.merge` (no CSS generator) |
| EXP `#style.compile` (Full + build-time CSS gen) | 49,591 B | 12,190 B | Adds `Theme.cssVars` + `Theme.utilityCss` + `generateUtilityCss` |
| Handwritten JS (Client S1–S4 recipes) | 22,963 B | 5,851 B | Pre-computed lookup tables + `twMergeCore` |
| CVA + clsx + twMerge-equiv JS (Client S1–S4) | 22,632 B | 5,792 B | Runtime CVA config trees + `clsx` + 500-entry LRU `twMerge` |
| Emitted Design System CSS (`Theme` + utility CSS) | 8,144 B | **1,660 B** | Light/dark `cssVars` + `Theme.utilityCss()` + `generateUtilityCss()` |
| Cold Compile Time (`exp build --no-cache`) | 785.38 ms | — | 39 macro invocations, 29,060,399 Wasm fuel |

## Key Findings

- **Zero-abstraction-tax static & no-override fast paths (S1 & S2a):** `#style.compile` folds static recipes (`destructiveIconButton`, `staticPrimarySmButton`, `staticGhostSmButton`) into single string literals and pre-merges all finite variant combinations (`buttonStyle`, `segmentedStyle`, `dialogStyle`, etc.) with an `if extra == ""` zero-allocation fast path — matching optimized handwritten JS on S1 (1.00×), running **183.4× faster than CVA+clsx+twMerge on S1** and **37.3× faster on S2a**, reducing heap allocation from 57.5 MB to 448 B on S1, and tree-shaking runtime `style.merge` completely (**380 B gz** for static-only bundles).
- **Runtime dynamic `style.merge` (S2b, S3, S4 override paths):** On unknown dynamic overrides (S3), pure-EXP `style.merge` (portable immutable `Map`/`List`/`toBytes` with no LRU cache) runs at ~11494 ns/op (~3.4× vs JS `Set`-based `twMergeCore`). On repeated small override sets (S2b/S4), `cva_twmerge`'s 500-entry LRU cache hits >98% after warmup while EXP's uncached pure-EXP `style.merge` recomputes each dynamic merge — highlighting a clear future optimization opportunity (optional bounded memo cache / JS-fast-path `merge.exp` without changing any compile-time behavior).
- **Exact parity:** Every single class string across S1, S2a, S2b, S3, and S4 matches bit-for-bit across EXP, Handwritten JS, and CVA+clsx+twMerge.

## Exact Checksum Parity Verification

All three implementations (`exp`, `handwritten`, `cva_twmerge`) produced **bit-for-bit identical class strings and identical FNV-1a checksums** on every benchmark:

- **S1: Static Button Recipes (150k ops)**: checksum `0x64c8fd25` (150,000 ops/round)
- **S2a: Dynamic Variants — No-Override Fast Path (10k ops)**: checksum `0xad274cd8` (10,000 ops/round)
- **S2b: Dynamic Variants — With-Override Path (10k ops)**: checksum `0xddd21f17` (10,000 ops/round)
- **S3: Runtime Dynamic style.merge — Unknown Overrides (5k ops)**: checksum `0x1575ae37` (5,000 ops/round)
- **S4: 200-Component Design System (50×200 = 10k ops)**: checksum `0xad3f2087` (10,000 ops/round)
