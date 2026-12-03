# EXP UI Compile-Time Styling Benchmark Results (Section 24: S1–S4)

**Environment:** Node.js `v24.22.1` (`--expose-gc`), `AMD EPYC`, `linux-x64`  
**Methodology:** 3 warmup + 9 interleaved measured rounds, forced V8 GC before each measurement, 100% exact string & FNV-1a checksum parity verified across all implementations.

## Throughput & Latency Summary

| Benchmark | EXP `#style.compile` | Handwritten JS | CVA + clsx + twMerge | EXP vs CVA+twMerge | EXP vs Handwritten |
|---|---:|---:|---:|---:|---:|
| S1: Static Button Recipes (150k ops) | 0.669 ms (4.5 ns/op, 224,360,796 ops/s) | 0.675 ms (4.5 ns/op) | 133.248 ms (888.3 ns/op) | **199.29×** | 1.01× |
| S2a: Dynamic Variants — No-Override Fast Path (10k ops) | 0.096 ms (9.6 ns/op, 104,743,849 ops/s) | 0.099 ms (9.9 ns/op) | 9.688 ms (968.8 ns/op) | **101.45×** | 1.03× |
| S2b: Dynamic Variants — With-Override Path (10k ops) | 0.549 ms (55.0 ns/op, 18,199,521 ops/s) | 117.163 ms (11716.3 ns/op) | 10.847 ms (1084.7 ns/op) | **19.74×** | 213.22× |
| S3: Runtime Dynamic style.merge — Unknown Overrides (5k ops) | 5.797 ms (1159.4 ns/op, 862,504 ops/s) | 36.019 ms (7203.7 ns/op) | 39.085 ms (7816.9 ns/op) | **6.74×** | 6.21× |
| S4: 200-Component Design System (50×200 = 10k ops) | 0.309 ms (30.9 ns/op, 32,390,552 ops/s) | 24.477 ms (2447.7 ns/op) | 8.566 ms (856.6 ns/op) | **27.75×** | 79.29× |

## V8 Heap Delta (Median Bytes per Round, `--expose-gc`)

| Benchmark | EXP `#style.compile` | Handwritten JS | CVA + clsx + twMerge |
|---|---:|---:|---:|
| S1: Static Button Recipes (150k ops) | 448 B | 448 B | 57,569,760 B |
| S2a: Dynamic Variants — No-Override Fast Path (10k ops) | 464 B | 464 B | 8,100,024 B |
| S2b: Dynamic Variants — With-Override Path (10k ops) | 79,568 B | 52,829,488 B | 8,941,944 B |
| S3: Runtime Dynamic style.merge — Unknown Overrides (5k ops) | 3,754,872 B | 16,725,136 B | 18,719,536 B |
| S4: 200-Component Design System (50×200 = 10k ops) | 189,584 B | 13,123,712 B | 7,002,864 B |

## Bundle Size, CSS Size & Cold Compile Time

| Artifact / Metric | Raw / Minified | Gzip (level 9) | Notes |
|---|---:|---:|---|
| EXP `#style.compile` (S1 static-only) | 781 B | **380 B** | Runtime `style.merge` 100% tree-shaken (0 B!) |
| EXP `#style.compile` (Client S1–S4 recipes) | 27,961 B | 6,489 B | All 12 compiled recipes + pure-EXP runtime `style.merge` (no CSS generator) |
| EXP `#style.compile` (Full + build-time CSS gen) | 51,060 B | 12,920 B | Adds `Theme.cssVars` + `Theme.utilityCss` + `generateUtilityCss` |
| Handwritten JS (Client S1–S4 recipes) | 22,963 B | 5,851 B | Pre-computed lookup tables + `twMergeCore` |
| CVA + clsx + twMerge-equiv JS (Client S1–S4) | 22,632 B | 5,792 B | Runtime CVA config trees + `clsx` + 500-entry LRU `twMerge` |
| Emitted Design System CSS (`Theme` + utility CSS) | 8,144 B | **1,660 B** | Light/dark `cssVars` + `Theme.utilityCss()` + `generateUtilityCss()` |
| Cold Compile Time (`exp build --no-cache`) | 1665.78 ms | — | 41 macro invocations, 24,796,007 Wasm fuel |

## Key Findings

- **Zero-abstraction-tax static & no-override fast paths (S1 & S2a):** `#style.compile` folds static recipes (`destructiveIconButton`, `staticPrimarySmButton`, `staticGhostSmButton`) into single string literals and pre-merges all finite variant combinations (`buttonStyle`, `segmentedStyle`, `dialogStyle`, etc.) with an `if extra == ""` zero-allocation fast path — matching optimized handwritten JS on S1 (1.01×), running **199.3× faster than CVA+clsx+twMerge on S1** and **101.4× faster on S2a**, reducing heap allocation from 57.6 MB to 448 B on S1, and tree-shaking runtime `style.merge` completely (**380 B gz** for static-only bundles).
- **Runtime dynamic `style.merge` (S2b, S3, S4 override paths):** On unknown dynamic overrides (S3), pure-EXP `style.merge` (portable immutable `Map`/`List`/`toBytes` with no LRU cache) runs at ~1159 ns/op (~0.2× vs JS `Set`-based `twMergeCore`). On repeated small override sets (S2b/S4), `cva_twmerge`'s 500-entry LRU cache hits >98% after warmup while EXP's uncached pure-EXP `style.merge` recomputes each dynamic merge — highlighting a clear future optimization opportunity (optional bounded memo cache / JS-fast-path `merge.exp` without changing any compile-time behavior).
- **Exact parity:** Every single class string across S1, S2a, S2b, S3, and S4 matches bit-for-bit across EXP, Handwritten JS, and CVA+clsx+twMerge.

## Exact Checksum Parity Verification

All three implementations (`exp`, `handwritten`, `cva_twmerge`) produced **bit-for-bit identical class strings and identical FNV-1a checksums** on every benchmark:

- **S1: Static Button Recipes (150k ops)**: checksum `0x64c8fd25` (150,000 ops/round)
- **S2a: Dynamic Variants — No-Override Fast Path (10k ops)**: checksum `0xad274cd8` (10,000 ops/round)
- **S2b: Dynamic Variants — With-Override Path (10k ops)**: checksum `0xddd21f17` (10,000 ops/round)
- **S3: Runtime Dynamic style.merge — Unknown Overrides (5k ops)**: checksum `0x1575ae37` (5,000 ops/round)
- **S4: 200-Component Design System (50×200 = 10k ops)**: checksum `0xad3f2087` (10,000 ops/round)
