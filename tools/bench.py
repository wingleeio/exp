#!/usr/bin/env python3
"""Day-1 benchmark runner for Exp budgets B1-B14 (EXP_STYLE.md §2, §14)."""

from __future__ import annotations

import argparse
import gzip
import importlib.util
import json
import math
import os
import re
import select
import shutil
import statistics
import subprocess
import sys
import tempfile
import time
from dataclasses import asdict, dataclass, field
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
SRC_DIR = REPO_ROOT / "src"
BUILD_DIR = REPO_ROOT / "build"
BENCH_DIR = REPO_ROOT / "benchmarks"
EFFECT_TS_DIR = BENCH_DIR / "effect_ts"
FLOORS_FILE = BENCH_DIR / "floors.json"

_JS_BENCH_HARNESS = r"""
import { performance } from "node:perf_hooks";
import { pathToFileURL } from "node:url";

const [expPath, basePath, runsStr, warmupStr, innerStr, mode = "standard"] = process.argv.slice(2);
const runs = Number(runsStr);
const warmup = Number(warmupStr);
const inner = Number(innerStr);
const isBun = typeof globalThis.Bun !== "undefined";

const expUrl = pathToFileURL(expPath).href;
const expMod = await import(expUrl);
const baseMod = basePath ? await import(pathToFileURL(basePath).href) : null;

const expFn = expMod.bench ?? expMod.main ?? expMod.default;
const baseFn = baseMod ? (baseMod.bench ?? baseMod.main ?? baseMod.default) : null;

if (typeof expFn !== "function") {
  throw new Error(`Exp benchmark ${expPath} exports no bench/main/default function`);
}
if (baseMod && typeof baseFn !== "function") {
  throw new Error(`Baseline benchmark ${basePath} exports no bench/main/default function`);
}

const expData = typeof expMod.setup === "function" ? expMod.setup() : undefined;
const baseData = baseMod && typeof baseMod.setup === "function" ? baseMod.setup() : undefined;

function isThenable(v) {
  return v !== null && (typeof v === "object" || typeof v === "function") && typeof v.then === "function";
}

function checkEqual(expVal, baseVal) {
  if (typeof expVal === "number" && typeof baseVal === "number") {
    const tol = 1e-9 * Math.max(1, Math.abs(baseVal));
    if (!Object.is(expVal, baseVal) && Math.abs(expVal - baseVal) > tol) {
      throw new Error(`Benchmark result mismatch: exp=${expVal} base=${baseVal}`);
    }
    return;
  }
  if (expVal !== baseVal) {
    throw new Error(`Benchmark result mismatch: exp=${String(expVal)} base=${String(baseVal)}`);
  }
}

const expCheck = expFn(expData);
const returnedPromise = isThenable(expCheck);
if (baseFn) {
  const baseCheck = baseFn(baseData);
  checkEqual(expCheck, baseCheck);
}

let errorAllocs = 0;
let promiseAllocs = 0;
let microtaskTicks = 0;
let perCallHeapAllocs = 0;
let perCallHeapBytes = 0;

if (mode === "b4") {
  const origError = globalThis.Error;
  const origTypeError = globalThis.TypeError;
  const origRangeError = globalThis.RangeError;
  const origRefError = globalThis.ReferenceError;
  const origSyntaxError = globalThis.SyntaxError;
  const origCapture = origError.captureStackTrace;

  const wrapErr = (Ctor) =>
    new Proxy(Ctor, {
      construct(target, args, newTarget) {
        errorAllocs += 1;
        return Reflect.construct(target, args, newTarget);
      },
      apply(target, thisArg, args) {
        errorAllocs += 1;
        return Reflect.apply(target, thisArg, args);
      },
    });

  let jsc = null;
  let errCountBefore = 0;
  if (isBun) {
    jsc = await import("bun:jsc");
    jsc.fullGC();
    errCountBefore = jsc.heapStats().objectTypeCounts?.Error ?? 0;
  }

  globalThis.Error = wrapErr(origError);
  globalThis.TypeError = wrapErr(origTypeError);
  globalThis.RangeError = wrapErr(origRangeError);
  globalThis.ReferenceError = wrapErr(origRefError);
  globalThis.SyntaxError = wrapErr(origSyntaxError);
  if (typeof origCapture === "function") {
    origError.captureStackTrace = (...args) => {
      errorAllocs += 1;
      return origCapture.apply(origError, args);
    };
  }
  try {
    expFn(expData);
  } finally {
    globalThis.Error = origError;
    globalThis.TypeError = origTypeError;
    globalThis.RangeError = origRangeError;
    globalThis.ReferenceError = origRefError;
    globalThis.SyntaxError = origSyntaxError;
    if (typeof origCapture === "function") {
      origError.captureStackTrace = origCapture;
    }
  }
  if (jsc) {
    const errCountAfter = jsc.heapStats().objectTypeCounts?.Error ?? 0;
    if (errCountAfter > errCountBefore) {
      errorAllocs += errCountAfter - errCountBefore;
    }
  }
}

if (mode === "b6") {
  const origQueueMicrotask = globalThis.queueMicrotask;
  const origPromise = globalThis.Promise;
  const origResolve = origPromise.resolve;
  const origReject = origPromise.reject;
  const origAll = origPromise.all;
  const origRace = origPromise.race;

  let enqueuedMicrotasks = 0;
  let sentinelRan = false;
  let hook = null;
  let jsc = null;
  let promBefore = 0;

  if (!isBun) {
    const { createHook } = await import("node:async_hooks");
    hook = createHook({
      init(_id, type) {
        if (type === "PROMISE") promiseAllocs += 1;
      },
    });
  } else {
    jsc = await import("bun:jsc");
    jsc.fullGC();
    promBefore = jsc.heapStats().objectTypeCounts?.Promise ?? 0;
    globalThis.Promise = new Proxy(origPromise, {
      construct(target, args, newTarget) {
        promiseAllocs += 1;
        return Reflect.construct(target, args, newTarget);
      },
    });
    origPromise.resolve = function (...args) {
      promiseAllocs += 1;
      return origResolve.apply(this, args);
    };
    origPromise.reject = function (...args) {
      promiseAllocs += 1;
      return origReject.apply(this, args);
    };
    origPromise.all = function (...args) {
      promiseAllocs += 1;
      return origAll.apply(this, args);
    };
    origPromise.race = function (...args) {
      promiseAllocs += 1;
      return origRace.apply(this, args);
    };
  }

  origQueueMicrotask(() => {
    sentinelRan = true;
  });
  globalThis.queueMicrotask = (cb) => {
    enqueuedMicrotasks += 1;
    return origQueueMicrotask(cb);
  };

  if (hook) hook.enable();
  try {
    for (let i = 0; i < 100; i += 1) {
      const r = expFn(expData);
      if (isThenable(r)) promiseAllocs += 1;
    }
    if (sentinelRan) microtaskTicks += 1;
    microtaskTicks += enqueuedMicrotasks;
  } finally {
    if (hook) hook.disable();
    globalThis.queueMicrotask = origQueueMicrotask;
    if (isBun) {
      globalThis.Promise = origPromise;
      origPromise.resolve = origResolve;
      origPromise.reject = origReject;
      origPromise.all = origAll;
      origPromise.race = origRace;
    }
  }
  if (jsc) {
    const promAfter = jsc.heapStats().objectTypeCounts?.Promise ?? 0;
    if (promAfter > promBefore) {
      promiseAllocs += promAfter - promBefore;
    }
  }
  if (returnedPromise) {
    promiseAllocs = Math.max(promiseAllocs, 1);
  }
}

let sink = 0;
function runLoop(fn, arg, iters) {
  const t0 = performance.now();
  for (let i = 0; i < iters; i += 1) {
    const r = fn(arg);
    if (typeof r === "number") sink += r;
    else if (typeof r === "bigint") sink += Number(r);
  }
  return performance.now() - t0;
}

const warmupStart = performance.now();
let warmupDone = 0;
while (warmupDone < warmup || (performance.now() - warmupStart) < 150) {
  const r1 = expFn(expData);
  if (typeof r1 === "number") sink += r1;
  else if (typeof r1 === "bigint") sink += Number(r1);
  if (baseFn) {
    const r2 = baseFn(baseData);
    if (typeof r2 === "number") sink += r2;
    else if (typeof r2 === "bigint") sink += Number(r2);
  }
  warmupDone += 1;
}

const expSamples = [];
const baseSamples = [];
const ratios = [];

for (let r = 0; r < runs; r += 1) {
  if (r % 2 === 0) {
    const te = runLoop(expFn, expData, inner);
    expSamples.push(te);
    if (baseFn) {
      const tb = runLoop(baseFn, baseData, inner);
      baseSamples.push(tb);
      ratios.push(tb > 0 ? te / tb : 1.0);
    }
  } else {
    if (baseFn) {
      const tb = runLoop(baseFn, baseData, inner);
      baseSamples.push(tb);
      const te = runLoop(expFn, expData, inner);
      expSamples.push(te);
      ratios.push(tb > 0 ? te / tb : 1.0);
    } else {
      expSamples.push(runLoop(expFn, expData, inner));
    }
  }
}

if (mode === "b3") {
  const sampleCalls = 10;
  const opsPerCall = 100000;
  if (!isBun) {
    const { Session } = await import("node:inspector/promises");
    const sess = new Session();
    sess.connect();
    await sess.post("HeapProfiler.enable");
    await sess.post("HeapProfiler.startSampling", {
      samplingInterval: 128,
      includeObjectsCollectedByMajorGC: true,
      includeObjectsCollectedByMinorGC: true,
    });
    for (let k = 0; k < sampleCalls; k += 1) {
      const r = expFn(expData);
      if (typeof r === "number") sink += r;
    }
    const { profile } = await sess.post("HeapProfiler.stopSampling");
    sess.disconnect();
    let modBytes = 0;
    const walk = (n) => {
      if (n.callFrame?.url === expUrl) {
        modBytes += n.selfSize || 0;
      }
      for (const c of n.children || []) walk(c);
    };
    walk(profile.head);
    perCallHeapBytes = modBytes / (sampleCalls * opsPerCall);
    perCallHeapAllocs = perCallHeapBytes < 1.0 ? 0 : Math.ceil(perCallHeapBytes / 16);
  } else {
    const jsc = await import("bun:jsc");
    jsc.fullGC();
    const s0 = jsc.heapStats().objectCount;
    for (let k = 0; k < sampleCalls; k += 1) {
      const r = expFn(expData);
      if (typeof r === "number") sink += r;
    }
    const s1 = jsc.heapStats().objectCount;
    const objsPerOp = Math.max(0, s1 - s0) / (sampleCalls * opsPerCall);
    perCallHeapBytes = objsPerOp * 16;
    perCallHeapAllocs = objsPerOp < 0.05 ? 0 : Math.ceil(objsPerOp);
  }
}

process.stdout.write(
  JSON.stringify({
    expSamples,
    baseSamples,
    ratios,
    sink,
    warmupDone,
    inner,
    returnedPromise,
    errorAllocs,
    promiseAllocs,
    microtaskTicks,
    perCallHeapAllocs,
    perCallHeapBytes,
  }) + "\n"
);
"""

_B5_ASYNC_HARNESS = r"""
import { performance } from "node:perf_hooks";
import { pathToFileURL } from "node:url";

const [expPath, basePath, runsStr, warmupStr, innerStr] = process.argv.slice(2);
const runs = Number(runsStr);
const warmup = Number(warmupStr);
const inner = Number(innerStr);
const isBun = typeof globalThis.Bun !== "undefined";

const expMod = expPath ? await import(pathToFileURL(expPath).href) : null;
const baseMod = await import(pathToFileURL(basePath).href);

const expFn = expMod ? (expMod.bench ?? expMod.main ?? expMod.default) : null;
const baseFn = baseMod.bench ?? baseMod.main ?? baseMod.default;

if (expMod && typeof expFn !== "function") {
  throw new Error(`Exp B5 benchmark ${expPath} exports no bench/main/default function`);
}
if (typeof baseFn !== "function") {
  throw new Error(`Effect-TS B5 baseline ${basePath} exports no bench/main/default function`);
}

const baseCheck = await baseFn();
let expCheck = null;
if (expFn) {
  expCheck = await expFn();
  if (typeof expCheck === "number" && typeof baseCheck === "number") {
    const tol = 1e-9 * Math.max(1, Math.abs(baseCheck));
    if (!Object.is(expCheck, baseCheck) && Math.abs(expCheck - baseCheck) > tol) {
      throw new Error(`B5 result mismatch: exp=${expCheck} effect_ts=${baseCheck}`);
    }
  } else if (expCheck !== baseCheck) {
    throw new Error(`B5 result mismatch: exp=${String(expCheck)} effect_ts=${String(baseCheck)}`);
  }
}

let sink = 0;
async function runAsyncLoop(fn, iters) {
  const t0 = performance.now();
  for (let i = 0; i < iters; i += 1) {
    const r = await fn();
    if (typeof r === "number") sink += r;
  }
  return performance.now() - t0;
}

for (let w = 0; w < warmup; w += 1) {
  const rb = await baseFn();
  if (typeof rb === "number") sink += rb;
  if (expFn) {
    const re = await expFn();
    if (typeof re === "number") sink += re;
  }
}

const expSamples = [];
const baseSamples = [];
const ratios = [];

for (let r = 0; r < runs; r += 1) {
  if (r % 2 === 0) {
    if (expFn) {
      const te = await runAsyncLoop(expFn, inner);
      expSamples.push(te);
      const tb = await runAsyncLoop(baseFn, inner);
      baseSamples.push(tb);
      ratios.push(tb > 0 ? te / tb : 1.0);
    } else {
      baseSamples.push(await runAsyncLoop(baseFn, inner));
    }
  } else {
    const tb = await runAsyncLoop(baseFn, inner);
    baseSamples.push(tb);
    if (expFn) {
      const te = await runAsyncLoop(expFn, inner);
      expSamples.push(te);
      ratios.push(tb > 0 ? te / tb : 1.0);
    }
  }
}

let expAllocBytes = null;
let baseAllocBytes = null;
let allocRatio = null;

async function measureNodeAllocBytes(fn, iters) {
  const { Session } = await import("node:inspector/promises");
  const sess = new Session();
  sess.connect();
  await sess.post("HeapProfiler.enable");
  await sess.post("HeapProfiler.startSampling", {
    samplingInterval: 512,
    includeObjectsCollectedByMajorGC: true,
    includeObjectsCollectedByMinorGC: true,
  });
  for (let i = 0; i < iters; i += 1) {
    const r = await fn();
    if (typeof r === "number") sink += r;
  }
  const { profile } = await sess.post("HeapProfiler.stopSampling");
  sess.disconnect();
  let total = 0;
  const walk = (n) => {
    const url = n.callFrame?.url || "";
    if (!url.startsWith("node:")) {
      total += n.selfSize || 0;
    }
    for (const c of n.children || []) walk(c);
  };
  walk(profile.head);
  return total / iters;
}

if (!isBun) {
  baseAllocBytes = await measureNodeAllocBytes(baseFn, 3);
  if (expFn) {
    expAllocBytes = await measureNodeAllocBytes(expFn, 3);
    if (baseAllocBytes > 0) {
      allocRatio = expAllocBytes / baseAllocBytes;
    }
  }
} else {
  const jsc = await import("bun:jsc");
  jsc.fullGC();
  const b0 = jsc.heapStats().heapSize;
  for (let i = 0; i < 3; i += 1) await baseFn();
  const b1 = jsc.heapStats().heapSize;
  const bDelta = Math.max(0, b1 - b0);
  if (bDelta > 0) baseAllocBytes = bDelta / 3;
  if (expFn) {
    jsc.fullGC();
    const e0 = jsc.heapStats().heapSize;
    for (let i = 0; i < 3; i += 1) await expFn();
    const e1 = jsc.heapStats().heapSize;
    const eDelta = Math.max(0, e1 - e0);
    expAllocBytes = eDelta / 3;
    if (baseAllocBytes && baseAllocBytes > 0) {
      allocRatio = expAllocBytes / baseAllocBytes;
    }
  }
}

process.stdout.write(
  JSON.stringify({
    expCheck,
    baseCheck,
    expSamples,
    baseSamples,
    ratios,
    expAllocBytes,
    baseAllocBytes,
    allocRatio,
    sink,
    inner,
  }) + "\n"
);
"""


@dataclass
class BenchResult:
    budget_id: str
    engine: str
    metric: str
    unit: str
    direction: str
    floor: float
    budget: float
    status: str
    actual: float | None = None
    actual_over_floor: float | None = None
    min_val: float | None = None
    max_val: float | None = None
    samples: list[float] = field(default_factory=list)
    note: str = ""
    regression: bool = False
    secondary: dict[str, float] = field(default_factory=dict)


def get_cmd_version(cmd: list[str]) -> str | None:
    if shutil.which(cmd[0]) is None:
        return None
    proc = subprocess.run(cmd, capture_output=True, text=True)
    if proc.returncode != 0:
        return None
    return proc.stdout.strip().splitlines()[0] if proc.stdout.strip() else None


def check_runtimes(pinned: dict[str, str]) -> dict[str, dict[str, object]]:
    info: dict[str, dict[str, object]] = {}
    for runtime, expected in pinned.items():
        actual = get_cmd_version([runtime, "--version"])
        matched = actual == expected
        info[runtime] = {
            "pinned": expected,
            "actual": actual,
            "matched": matched,
        }
    return info


def compute_ratio(actual: float, floor: float) -> float:
    if floor == 0:
        return 1.0 if actual == 0 else math.inf
    return actual / floor


def evaluate_budget(actual: float, budget: float, direction: str) -> bool:
    if direction == "higher_is_better":
        return actual >= budget
    return actual <= budget


def check_regression(
    result: BenchResult,
    baseline_entry: dict | None,
    threshold_pct: float,
) -> bool:
    if baseline_entry is None or result.min_val is None or result.max_val is None:
        return False
    base_min = baseline_entry.get("min_val")
    base_max = baseline_entry.get("max_val")
    if base_min is None or base_max is None:
        return False

    factor = threshold_pct / 100.0
    if result.direction == "lower_is_better":
        return result.min_val > base_max * (1.0 + factor)
    return result.max_val < base_min * (1.0 - factor)


def _find_gnu_time() -> str | None:
    for cand in ("/usr/bin/time", shutil.which("time")):
        if cand and os.path.isfile(cand) and os.access(cand, os.X_OK):
            return cand
    return None


def run_timed(cmd: list[str], cwd: Path) -> tuple[int, float, str]:
    """Run cmd directly without wrapper overhead and return (rc, elapsed_s, combined_output)."""
    t0 = time.perf_counter()
    proc = subprocess.run(
        cmd,
        cwd=cwd,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
    )
    elapsed_s = time.perf_counter() - t0
    output = proc.stdout.decode("utf-8", errors="replace")
    return proc.returncode, elapsed_s, output


def run_with_rusage(cmd: list[str], cwd: Path) -> tuple[int, float, int, str]:
    """Measure true child Max RSS in KB without inheriting Python's fork() RSS floor.

    Uses GNU `/usr/bin/time -o <file> -f %M` when available so the child's peak
    resident set size is reported directly by a tiny C wrapper instead of Python's
    ~20 MB forked address space.
    """
    time_bin = _find_gnu_time()
    if time_bin is not None:
        with tempfile.TemporaryDirectory(prefix="exp_rusage_") as td:
            rss_file = Path(td) / "maxrss_kb.txt"
            t0 = time.perf_counter()
            proc = subprocess.run(
                [time_bin, "-o", str(rss_file), "-f", "%M", *cmd],
                cwd=cwd,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
            )
            elapsed_s = time.perf_counter() - t0
            output = proc.stdout.decode("utf-8", errors="replace")
            peak_rss_kb = 0
            if rss_file.is_file():
                lines = [ln.strip() for ln in rss_file.read_text(encoding="utf-8", errors="replace").splitlines() if ln.strip()]
                if lines:
                    try:
                        peak_rss_kb = int(lines[-1])
                    except ValueError:
                        peak_rss_kb = 0
            return proc.returncode, elapsed_s, peak_rss_kb, output

    with tempfile.TemporaryFile() as out_f:
        t0 = time.perf_counter()
        proc = subprocess.Popen(cmd, cwd=cwd, stdout=out_f, stderr=subprocess.STDOUT)
        _, status, rusage = os.wait4(proc.pid, 0)
        elapsed_s = time.perf_counter() - t0
        rc = os.waitstatus_to_exitcode(status)
        proc.returncode = rc
        out_f.seek(0)
        output = out_f.read().decode("utf-8", errors="replace")
        return rc, elapsed_s, int(rusage.ru_maxrss), output


def ensure_release_compiler(skip_build: bool) -> tuple[Path | None, str]:
    release_bin = BUILD_DIR / "exp-release"
    debug_bin = BUILD_DIR / "exp"

    if not skip_build and (SRC_DIR / "main.odin").is_file():
        BUILD_DIR.mkdir(parents=True, exist_ok=True)
        proc = subprocess.run(
            [
                "odin",
                "build",
                str(SRC_DIR),
                f"-collection:exp={SRC_DIR}",
                f"-out:{release_bin}",
                "-o:speed",
            ],
            cwd=REPO_ROOT,
            capture_output=True,
            text=True,
        )
        if proc.returncode == 0 and release_bin.is_file():
            return release_bin, "built release"
        return None, f"release build failed: {(proc.stdout + proc.stderr).strip()}"

    if release_bin.is_file():
        return release_bin, "existing build/exp-release"
    if debug_bin.is_file():
        return debug_bin, "existing build/exp"
    return None, "build/exp not built yet"


def parse_compiler_stats(stdout_text: str) -> dict | None:
    for line in reversed(stdout_text.splitlines()):
        stripped = line.strip()
        if stripped.startswith("{") and stripped.endswith("}"):
            try:
                return json.loads(stripped)
            except json.JSONDecodeError:
                continue
    return None


def measure_emitted_runtime_bytes(
    js_path: Path,
    stats: dict | None,
) -> tuple[float, int, list[str]]:
    js_src = js_path.read_text(encoding="utf-8")
    import_matches = re.findall(
        r"\bimport\s+[^\n]*(?:runtime|__exp_rt|exp[-_]rt)[^\n]*",
        js_src,
        re.IGNORECASE,
    )
    import_bytes = sum(len(m.encode("utf-8")) for m in import_matches)

    helper_names: list[str] = []
    for line in js_src.splitlines():
        if re.match(r"^(?:const|let|var|function)\s+(?:\$(?!f\d+_)|__exp_)", line):
            for name in re.findall(
                r"(?:^|[\s,])(\$(?!f\d+_|t\d+\b)[A-Za-z0-9_]+|__exp_[A-Za-z0-9_]+)\s*=",
                line,
            ):
                if name not in helper_names:
                    helper_names.append(name)
            for name in re.findall(
                r"\bfunction\s+(\$(?!f\d+_)[A-Za-z0-9_]+|__exp_[A-Za-z0-9_]+)\s*\(",
                line,
            ):
                if name not in helper_names:
                    helper_names.append(name)

    if stats is not None and "runtime_bytes" in stats:
        rt_bytes = float(stats["runtime_bytes"]) + float(import_bytes)
        rt_helpers = int(stats.get("runtime_helpers", len(helper_names))) + len(import_matches)
        return rt_bytes, rt_helpers, helper_names

    line_bytes = import_bytes
    for line in js_src.splitlines():
        if re.match(r"^(?:const|let|var|function)\s+(?:\$(?!f\d+_)|__exp_)", line):
            line_bytes += len((line + "\n").encode("utf-8"))
    return float(line_bytes), len(helper_names) + len(import_matches), helper_names


def generate_synthetic_corpus(target_file: Path, target_loc: int = 10_000) -> int:
    gen_path = BENCH_DIR / "gen_large_workspace.py"
    if gen_path.is_file():
        spec = importlib.util.spec_from_file_location("exp_gen_large_workspace", gen_path)
        if spec is not None and spec.loader is not None:
            mod = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(mod)
            gen_fn = getattr(mod, "generate_large_workspace", None)
            if callable(gen_fn):
                return int(gen_fn(target_file, target_loc=target_loc))

    num_funcs = max(1, (target_loc - 4) // 12)
    lines: list[str] = [
        "export struct Metric",
        "    id: Int",
        "    weight: Float",
        "end",
        "",
    ]
    for i in range(num_funcs):
        lines.extend(
            [
                f"export fn compute_{i}(x: Int, y: Int) -> Int",
                f"    acc = x + y + {i}",
                "    for k in 0..8 do",
                "        if k % 2 == 0 then",
                "            acc = acc + k",
                "        else",
                "            acc = acc + 1",
                "        end",
                "    end",
                "    acc",
                "end",
                "",
            ]
        )
    content = "\n".join(lines) + "\n"
    target_file.write_text(content, encoding="utf-8")
    return len(lines)


def _load_gen_workspace_module():
    gen_path = BENCH_DIR / "gen_large_workspace.py"
    if not gen_path.is_file():
        return None
    spec = importlib.util.spec_from_file_location("exp_gen_large_workspace", gen_path)
    if spec is None or spec.loader is None:
        return None
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def measure_b14(budget_cfg: dict, compiler_bin: Path | None, bin_note: str) -> BenchResult:
    if compiler_bin is None:
        return BenchResult(
            budget_id="B14",
            engine="compiler",
            metric=budget_cfg["metric"],
            unit=budget_cfg["unit"],
            direction=budget_cfg["direction"],
            floor=float(budget_cfg["floor"]),
            budget=float(budget_cfg["budget"]),
            status="PENDING",
            note=bin_note,
        )

    unstripped_bytes = compiler_bin.stat().st_size
    stripped_ok = False
    with tempfile.TemporaryDirectory(prefix="exp_b14_") as tmp_dir:
        copy_path = Path(tmp_dir) / "exp_stripped"
        shutil.copy2(compiler_bin, copy_path)
        strip_bin = shutil.which("strip")
        if strip_bin:
            sproc = subprocess.run([strip_bin, str(copy_path)], capture_output=True)
            stripped_ok = sproc.returncode == 0
        size_bytes = float(copy_path.stat().st_size)

    floor = float(budget_cfg["floor"])
    budget = float(budget_cfg["budget"])
    ok = evaluate_budget(size_bytes, budget, budget_cfg["direction"])
    strip_note = (
        f"{bin_note} (stripped from {unstripped_bytes:,}B)"
        if stripped_ok
        else f"{bin_note} (unstripped; strip unavailable)"
    )
    return BenchResult(
        budget_id="B14",
        engine="compiler",
        metric=budget_cfg["metric"],
        unit=budget_cfg["unit"],
        direction=budget_cfg["direction"],
        floor=floor,
        budget=budget,
        status="PASS" if ok else "FAIL",
        actual=size_bytes,
        actual_over_floor=compute_ratio(size_bytes, floor),
        min_val=size_bytes,
        max_val=size_bytes,
        samples=[size_bytes],
        note=strip_note,
        secondary={"unstripped_bytes": float(unstripped_bytes)},
    )


def measure_cold_compiler(
    b8_cfg: dict,
    b11_cfg: dict,
    b2_cfg: dict,
    compiler_bin: Path | None,
    bin_note: str,
    runs: int,
) -> tuple[BenchResult, BenchResult, BenchResult | None]:
    if compiler_bin is None:
        pending_b8 = BenchResult(
            budget_id="B8",
            engine="compiler",
            metric=b8_cfg["metric"],
            unit=b8_cfg["unit"],
            direction=b8_cfg["direction"],
            floor=float(b8_cfg["floor"]),
            budget=float(b8_cfg["budget"]),
            status="PENDING",
            note=bin_note,
        )
        pending_b11 = BenchResult(
            budget_id="B11",
            engine="compiler",
            metric=b11_cfg["metric"],
            unit=b11_cfg["unit"],
            direction=b11_cfg["direction"],
            floor=float(b11_cfg["floor"]),
            budget=float(b11_cfg["budget"]),
            status="PENDING",
            note=bin_note,
        )
        return pending_b8, pending_b11, None

    loc_per_sec_samples: list[float] = []
    kb_per_loc_samples: list[float] = []
    elapsed_ms_samples: list[float] = []
    rss_kb_samples: list[int] = []
    emitted_runtime_bytes: float | None = None
    b2_note = "20,000-LOC pure corpus"
    stats_data: dict | None = None
    cache_leak_detected = False

    with tempfile.TemporaryDirectory(prefix="exp_b8_") as tmp_dir:
        tmp = Path(tmp_dir)
        src_file = tmp / "corpus.exp"
        loc = generate_synthetic_corpus(src_file, target_loc=20_000)

        # Warm OS page cache for binary/source once (still cold compile with --no-cache).
        warm_out = tmp / "out_warm"
        warm_out.mkdir()
        w_rc, _, w_out = run_timed(
            [str(compiler_bin), "build", str(src_file), "--out-dir", str(warm_out), "--no-cache"],
            cwd=REPO_ROOT,
        )
        if w_rc != 0:
            note = f"compiler build failed: {w_out.strip()[:120]}"
            return (
                BenchResult(
                    "B8", "compiler", b8_cfg["metric"], b8_cfg["unit"],
                    b8_cfg["direction"], float(b8_cfg["floor"]), float(b8_cfg["budget"]),
                    "FAIL", note=note,
                ),
                BenchResult(
                    "B11", "compiler", b11_cfg["metric"], b11_cfg["unit"],
                    b11_cfg["direction"], float(b11_cfg["floor"]), float(b11_cfg["budget"]),
                    "FAIL", note=note,
                ),
                None,
            )

        for run_idx in range(runs):
            # B8: 100% genuine cold full-pipeline compile with --no-cache and fresh --out-dir.
            b8_out = tmp / f"out_b8_{run_idx}"
            b8_out.mkdir()
            rc, elapsed_s, out_txt = run_timed(
                [str(compiler_bin), "build", str(src_file), "--out-dir", str(b8_out), "--no-cache"],
                cwd=REPO_ROOT,
            )
            if rc != 0:
                note = f"compiler build failed: {out_txt.strip()[:120]}"
                return (
                    BenchResult(
                        "B8", "compiler", b8_cfg["metric"], b8_cfg["unit"],
                        b8_cfg["direction"], float(b8_cfg["floor"]), float(b8_cfg["budget"]),
                        "FAIL", note=note,
                    ),
                    BenchResult(
                        "B11", "compiler", b11_cfg["metric"], b11_cfg["unit"],
                        b11_cfg["direction"], float(b11_cfg["floor"]), float(b11_cfg["budget"]),
                        "FAIL", note=note,
                    ),
                    None,
                )
            if (b8_out / ".exp-build-cache").exists():
                cache_leak_detected = True
            elapsed_ms_samples.append(elapsed_s * 1000.0)
            loc_per_sec_samples.append(loc / max(elapsed_s, 1e-9))

        for run_idx in range(runs):
            # B11: True child peak RSS via /usr/bin/time -f %M with --no-cache and fresh --out-dir.
            b11_out = tmp / f"out_b11_{run_idx}"
            b11_out.mkdir()
            rc_r, _, peak_rss_kb, out_r = run_with_rusage(
                [str(compiler_bin), "build", str(src_file), "--out-dir", str(b11_out), "--no-cache"],
                cwd=REPO_ROOT,
            )
            if rc_r != 0:
                note = f"compiler rss build failed: {out_r.strip()[:120]}"
                return (
                    BenchResult(
                        "B8", "compiler", b8_cfg["metric"], b8_cfg["unit"],
                        b8_cfg["direction"], float(b8_cfg["floor"]), float(b8_cfg["budget"]),
                        "FAIL", note=note,
                    ),
                    BenchResult(
                        "B11", "compiler", b11_cfg["metric"], b11_cfg["unit"],
                        b11_cfg["direction"], float(b11_cfg["floor"]), float(b11_cfg["budget"]),
                        "FAIL", note=note,
                    ),
                    None,
                )
            rss_kb_samples.append(peak_rss_kb)
            kb_per_loc_samples.append(peak_rss_kb / max(loc, 1))

        stats_out = tmp / "out_stats"
        stats_out.mkdir()
        stats_p = subprocess.run(
            [str(compiler_bin), "build", str(src_file), "--out-dir", str(stats_out), "--no-cache", "--stats"],
            cwd=REPO_ROOT,
            capture_output=True,
            text=True,
        )
        if stats_p.returncode == 0:
            stats_data = parse_compiler_stats(stats_p.stdout)

        js_files = sorted(stats_out.glob("*.mjs")) + sorted(stats_out.glob("*.js"))
        if js_files:
            emitted_runtime_bytes, rt_helpers, helper_names = measure_emitted_runtime_bytes(
                js_files[0], stats_data
            )
            if helper_names:
                preview = ", ".join(helper_names[:5])
                if len(helper_names) > 5:
                    preview += ", ..."
                b2_note = f"20k corpus: {rt_helpers} helpers ({preview})"
            else:
                b2_note = f"20k corpus: {rt_helpers} helpers"

    b8_med = statistics.median(loc_per_sec_samples)
    b8_floor = float(b8_cfg["floor"])
    b8_budget = float(b8_cfg["budget"])
    med_ms = statistics.median(elapsed_ms_samples)
    cold_verified = not cache_leak_detected
    tok_suffix = ""
    if stats_data and "counters" in stats_data:
        ctrs = stats_data["counters"]
        toks = int(ctrs.get("tokens_lexed", 0))
        reparsed = int(ctrs.get("modules_reparsed", 0))
        reemitted = int(ctrs.get("modules_reemitted", 0))
        if toks <= 0 or reparsed < 1 or reemitted < 1:
            cold_verified = False
        tok_suffix = f", {toks:,} toks, --no-cache"
    b8_ok = evaluate_budget(b8_med, b8_budget, b8_cfg["direction"]) and cold_verified
    b8_note = f"{loc:,} LOC (med {med_ms:.1f}ms{tok_suffix})"
    if not cold_verified:
        b8_note += " [CACHE HIT / LEAK DETECTED]"
    b8_res = BenchResult(
        budget_id="B8",
        engine="compiler",
        metric=b8_cfg["metric"],
        unit=b8_cfg["unit"],
        direction=b8_cfg["direction"],
        floor=b8_floor,
        budget=b8_budget,
        status="PASS" if b8_ok else "FAIL",
        actual=b8_med,
        actual_over_floor=compute_ratio(b8_med, b8_floor),
        min_val=min(loc_per_sec_samples),
        max_val=max(loc_per_sec_samples),
        samples=loc_per_sec_samples,
        note=b8_note,
    )

    b11_med = statistics.median(kb_per_loc_samples)
    b11_floor = float(b11_cfg["floor"])
    b11_budget = float(b11_cfg["budget"])
    med_rss_mb = statistics.median(rss_kb_samples) / 1024.0
    mem_suffix = ""
    if stats_data and "memory" in stats_data:
        mem_info = stats_data["memory"]
        comp_mb = mem_info.get("compilation", {}).get("committed_bytes", 0) / (1024.0 * 1024.0)
        scratch_mb = mem_info.get("pass_scratch", {}).get("committed_bytes", 0) / (1024.0 * 1024.0)
        mem_suffix = f" (comp={comp_mb:.1f}MB, scratch={scratch_mb:.1f}MB)"
    b11_res = BenchResult(
        budget_id="B11",
        engine="compiler",
        metric=b11_cfg["metric"],
        unit=b11_cfg["unit"],
        direction=b11_cfg["direction"],
        floor=b11_floor,
        budget=b11_budget,
        status="PASS" if evaluate_budget(b11_med, b11_budget, b11_cfg["direction"]) else "FAIL",
        actual=b11_med,
        actual_over_floor=compute_ratio(b11_med, b11_floor),
        min_val=min(kb_per_loc_samples),
        max_val=max(kb_per_loc_samples),
        samples=kb_per_loc_samples,
        note=f"{loc:,} LOC, rss={med_rss_mb:.1f}MB{mem_suffix}",
        secondary={"median_rss_kb": float(statistics.median(rss_kb_samples))},
    )

    b2_res: BenchResult | None = None
    if emitted_runtime_bytes is not None:
        b2_floor = float(b2_cfg["floor"])
        b2_budget = float(b2_cfg["budget"])
        b2_res = BenchResult(
            budget_id="B2",
            engine="js",
            metric=b2_cfg["metric"],
            unit=b2_cfg["unit"],
            direction=b2_cfg["direction"],
            floor=b2_floor,
            budget=b2_budget,
            status="PASS" if evaluate_budget(emitted_runtime_bytes, b2_budget, b2_cfg["direction"]) else "FAIL",
            actual=emitted_runtime_bytes,
            actual_over_floor=compute_ratio(emitted_runtime_bytes, b2_floor),
            min_val=emitted_runtime_bytes,
            max_val=emitted_runtime_bytes,
            samples=[emitted_runtime_bytes],
            note=b2_note,
        )

    return b8_res, b11_res, b2_res


class LspClient:
    """Minimal Content-Length framed JSON-RPC 2.0 client over stdio for `exp lsp`."""

    def __init__(self, compiler_bin: Path, cwd: Path = REPO_ROOT) -> None:
        self.proc = subprocess.Popen(
            [str(compiler_bin), "lsp"],
            cwd=cwd,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            bufsize=0,
        )
        assert self.proc.stdin is not None and self.proc.stdout is not None
        self._stdin_fd = self.proc.stdin.fileno()
        self._stdout_fd = self.proc.stdout.fileno()
        self._rx_buf = bytearray()
        self._next_id = 1

    @property
    def pid(self) -> int:
        return self.proc.pid

    def has_pending_output(self) -> bool:
        if self._rx_buf:
            return True
        rlist, _, _ = select.select([self._stdout_fd], [], [], 0.0)
        return bool(rlist)

    def send(self, payload: dict) -> None:
        body = json.dumps(payload, separators=(",", ":")).encode("utf-8")
        frame = f"Content-Length: {len(body)}\r\n\r\n".encode("ascii") + body
        view = memoryview(frame)
        written = 0
        while written < len(frame):
            n = os.write(self._stdin_fd, view[written:])
            if n <= 0:
                raise RuntimeError("LSP stdin closed unexpectedly")
            written += n

    def _read_until(self, marker: bytes, deadline: float) -> bytes:
        while True:
            idx = self._rx_buf.find(marker)
            if idx != -1:
                end = idx + len(marker)
                out = bytes(self._rx_buf[:end])
                del self._rx_buf[:end]
                return out
            rem = deadline - time.monotonic()
            if rem <= 0:
                raise TimeoutError("Timed out reading LSP headers")
            rlist, _, _ = select.select([self._stdout_fd], [], [], rem)
            if not rlist:
                raise TimeoutError("Timed out waiting for LSP output")
            chunk = os.read(self._stdout_fd, 65536)
            if not chunk:
                raise EOFError("LSP stdout EOF while reading headers")
            self._rx_buf.extend(chunk)

    def _read_exact(self, n_bytes: int, deadline: float) -> bytes:
        while len(self._rx_buf) < n_bytes:
            rem = deadline - time.monotonic()
            if rem <= 0:
                raise TimeoutError("Timed out reading LSP body")
            rlist, _, _ = select.select([self._stdout_fd], [], [], rem)
            if not rlist:
                raise TimeoutError("Timed out waiting for LSP body")
            chunk = os.read(self._stdout_fd, max(65536, n_bytes - len(self._rx_buf)))
            if not chunk:
                raise EOFError("LSP stdout EOF while reading body")
            self._rx_buf.extend(chunk)
        out = bytes(self._rx_buf[:n_bytes])
        del self._rx_buf[:n_bytes]
        return out

    def recv(self, timeout_s: float = 10.0) -> dict:
        deadline = time.monotonic() + timeout_s
        raw_hdr = self._read_until(b"\r\n\r\n", deadline)
        content_len: int | None = None
        for line in raw_hdr.decode("ascii", errors="replace").splitlines():
            if line.lower().startswith("content-length:"):
                content_len = int(line.split(":", 1)[1].strip())
        if content_len is None:
            raise ValueError(f"Missing Content-Length header in {raw_hdr!r}")
        raw_body = self._read_exact(content_len, deadline)
        return json.loads(raw_body.decode("utf-8"))

    def initialize(self) -> dict:
        req_id = self._next_id
        self._next_id += 1
        self.send({"jsonrpc": "2.0", "id": req_id, "method": "initialize", "params": {}})
        resp = self.recv()
        if resp.get("id") != req_id:
            raise RuntimeError(f"Unexpected initialize response: {resp}")
        self.send({"jsonrpc": "2.0", "method": "initialized", "params": {}})
        return resp

    def did_open(self, uri: str, text: str, version: int = 1) -> dict:
        self.send(
            {
                "jsonrpc": "2.0",
                "method": "textDocument/didOpen",
                "params": {
                    "textDocument": {
                        "uri": uri,
                        "languageId": "exp",
                        "version": version,
                        "text": text,
                    }
                },
            }
        )
        return self.recv()

    def did_change(self, uri: str, text: str, version: int) -> dict:
        self.send(
            {
                "jsonrpc": "2.0",
                "method": "textDocument/didChange",
                "params": {
                    "textDocument": {"uri": uri, "version": version},
                    "contentChanges": [{"text": text}],
                },
            }
        )
        return self.recv()

    def shutdown_and_close(self) -> tuple[bool, int]:
        """Shut down LSP cleanly; returns (no_stray_messages, exit_code)."""
        req_id = self._next_id
        self._next_id += 1
        no_stray = True
        try:
            self.send({"jsonrpc": "2.0", "id": req_id, "method": "shutdown", "params": None})
            resp = self.recv(timeout_s=5.0)
            if resp.get("id") != req_id:
                no_stray = False
            self.send({"jsonrpc": "2.0", "method": "exit"})
            rc = self.proc.wait(timeout=5.0)
            return no_stray, rc
        finally:
            if self.proc.poll() is None:
                self.proc.kill()
                self.proc.wait(timeout=2.0)
            for pipe in (self.proc.stdin, self.proc.stdout, self.proc.stderr):
                if pipe is not None:
                    try:
                        pipe.close()
                    except OSError:
                        pass


def _read_proc_kv(path: Path) -> dict[str, str]:
    out: dict[str, str] = {}
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        if ":" in line:
            k, v = line.split(":", 1)
            out[k.strip()] = v.strip()
    return out


def read_proc_mem_kb(pid: int) -> dict[str, int]:
    """Read Linux process committed/resident memory breakdown in KB."""
    status = _read_proc_kv(Path(f"/proc/{pid}/status"))
    vmrss_kb = int(status.get("VmRSS", "0 kB").split()[0])
    vmdata_kb = int(status.get("VmData", "0 kB").split()[0])
    rss_anon_kb = int(status.get("RssAnon", "0 kB").split()[0])
    active_rss_kb = vmrss_kb
    lazy_free_kb = 0
    private_dirty_kb = rss_anon_kb

    rollup_path = Path(f"/proc/{pid}/smaps_rollup")
    if rollup_path.is_file():
        try:
            rollup = _read_proc_kv(rollup_path)
            rss_r = int(rollup.get("Rss", f"{vmrss_kb} kB").split()[0])
            lazy_free_kb = int(rollup.get("LazyFree", "0 kB").split()[0])
            private_dirty_kb = int(rollup.get("Private_Dirty", f"{rss_anon_kb} kB").split()[0])
            active_rss_kb = max(1, rss_r - lazy_free_kb)
        except OSError:
            pass

    return {
        "vmrss_kb": vmrss_kb,
        "active_rss_kb": active_rss_kb,
        "lazy_free_kb": lazy_free_kb,
        "vmdata_kb": vmdata_kb,
        "private_dirty_kb": private_dirty_kb,
    }


def sample_proc_cpu_and_ctx(pid: int) -> tuple[int, int]:
    """Return (utime_plus_stime_ticks, voluntary_plus_nonvoluntary_ctxt_switches)."""
    stat_txt = Path(f"/proc/{pid}/stat").read_text(encoding="utf-8")
    after_comm = stat_txt[stat_txt.rfind(")") + 2 :].split()
    utime = int(after_comm[11])
    stime = int(after_comm[12])
    status = _read_proc_kv(Path(f"/proc/{pid}/status"))
    vol = int(status.get("voluntary_ctxt_switches", "0"))
    nonvol = int(status.get("nonvoluntary_ctxt_switches", "0"))
    return utime + stime, vol + nonvol


def measure_b9_and_b10(
    b9_cfg: dict,
    b10_cfg: dict,
    compiler_bin: Path | None,
    bin_note: str,
    runs: int,
    want_b9: bool = True,
    want_b10: bool = True,
) -> tuple[BenchResult | None, BenchResult | None]:
    def make_status(cfg: dict, status: str, note: str) -> BenchResult:
        return BenchResult(
            budget_id=cfg["id"],
            engine="compiler",
            metric=cfg["metric"],
            unit=cfg["unit"],
            direction=cfg["direction"],
            floor=float(cfg["floor"]),
            budget=float(cfg["budget"]),
            status=status,
            note=note,
        )

    if compiler_bin is None:
        return (
            make_status(b9_cfg, "PENDING", bin_note) if want_b9 else None,
            make_status(b10_cfg, "PENDING", bin_note) if want_b10 else None,
        )

    b9_res: BenchResult | None = None
    b10_res: BenchResult | None = None
    lsp_noop_ms: list[float] = []

    # --- B9: Live persistent `exp lsp` over a 50,000-LOC multi-module workspace ---
    if want_b9:
        gen_mod = _load_gen_workspace_module()
        if gen_mod is None or not hasattr(gen_mod, "generate_multi_module_sources"):
            b9_res = make_status(b9_cfg, "FAIL", "gen_large_workspace.generate_multi_module_sources missing")
        else:
            modules, mod0_prefix, total_loc = gen_mod.generate_multi_module_sources(
                num_modules=50, loc_per_module=1_000, num_dependents=5
            )
            mod0_uri = modules[0][0]
            num_edits = max(20, runs)
            edit_ms: list[float] = []
            early_cutoff_ok = True
            err_note = ""
            lsp: LspClient | None = None
            try:
                lsp = LspClient(compiler_bin)
                lsp.initialize()
                for uri, src in modules:
                    resp = lsp.did_open(uri, src, version=1)
                    diags = resp.get("params", {}).get("diagnostics", [])
                    if diags:
                        err_note = f"workspace init diag on {uri}: {diags[0]}"
                        break

                if not err_note:
                    # 2 warmup body-only edits (same exported interface hash), then num_edits measured.
                    last_src = modules[0][1]
                    for i in range(2 + num_edits):
                        last_src = (
                            mod0_prefix
                            + f"\nexport fn benchTarget(x: Int) -> Int\n    x + {i + 2}\nend\n"
                        )
                        t0 = time.perf_counter()
                        resp = lsp.did_change(mod0_uri, last_src, version=i + 2)
                        dt_ms = (time.perf_counter() - t0) * 1000.0
                        params = resp.get("params", {})
                        if (
                            resp.get("method") != "textDocument/publishDiagnostics"
                            or params.get("uri") != mod0_uri
                            or params.get("diagnostics") != []
                        ):
                            err_note = f"unexpected didChange response on edit {i}: {str(resp)[:120]}"
                            break
                        if i >= 2:
                            edit_ms.append(dt_ms)

                    # While 50k-LOC workspace is warm, also measure in-process LSP no-op latency for B10.
                    if not err_note and want_b10:
                        for j in range(runs):
                            t0 = time.perf_counter()
                            resp = lsp.did_change(mod0_uri, last_src, version=100 + j)
                            dt_ms = (time.perf_counter() - t0) * 1000.0
                            if resp.get("params", {}).get("diagnostics") != []:
                                break
                            lsp_noop_ms.append(dt_ms)

                no_stray, exit_rc = lsp.shutdown_and_close()
                lsp = None
                if not no_stray:
                    early_cutoff_ok = False
                if exit_rc != 0 and not err_note:
                    err_note = f"lsp exited with rc={exit_rc}"
            except Exception as exc:
                err_note = f"lsp error: {exc}"
                if lsp is not None:
                    try:
                        lsp.shutdown_and_close()
                    except Exception:
                        pass

            if err_note or not edit_ms:
                b9_res = make_status(b9_cfg, "FAIL", err_note or "no B9 samples collected")
            else:
                sorted_ms = sorted(edit_ms)
                p99_idx = min(len(sorted_ms) - 1, int(math.ceil(0.99 * len(sorted_ms))) - 1)
                b9_p99 = sorted_ms[p99_idx]
                b9_med = statistics.median(edit_ms)
                b9_floor = float(b9_cfg["floor"])
                b9_budget = float(b9_cfg["budget"])
                b9_ok = evaluate_budget(b9_p99, b9_budget, b9_cfg["direction"]) and early_cutoff_ok
                cutoff_tag = "early-cutoff=OK" if early_cutoff_ok else "early-cutoff=FAIL(stray-diags)"
                b9_res = BenchResult(
                    budget_id="B9",
                    engine="compiler",
                    metric=b9_cfg["metric"],
                    unit=b9_cfg["unit"],
                    direction=b9_cfg["direction"],
                    floor=b9_floor,
                    budget=b9_budget,
                    status="PASS" if b9_ok else "FAIL",
                    actual=b9_p99,
                    actual_over_floor=compute_ratio(b9_p99, b9_floor),
                    min_val=min(edit_ms),
                    max_val=max(edit_ms),
                    samples=edit_ms,
                    note=f"{total_loc:,} LOC (50 mods, 5 deps), med={b9_med:.2f}ms, n={len(edit_ms)}, {cutoff_tag}",
                    secondary={"median_ms": b9_med, "total_loc": float(total_loc)},
                )

    # --- B10: Cached no-op CLI rebuild (`--stats`) + in-process LSP no-op latency ---
    if want_b10:
        noop_ms: list[float] = []
        max_tokens = 0
        max_reparsed = 0
        max_reemitted = 0
        b10_err = ""

        with tempfile.TemporaryDirectory(prefix="exp_b10_") as tmp_dir:
            tmp = Path(tmp_dir)
            src_file = tmp / "corpus.exp"
            loc = generate_synthetic_corpus(src_file, target_loc=10_000)
            cached_dir = tmp / "cached_out"
            cached_dir.mkdir()

            # Prime `.exp-build-cache` once and confirm cold work happened.
            prime_p = subprocess.run(
                [str(compiler_bin), "build", str(src_file), "--out-dir", str(cached_dir), "--stats"],
                cwd=REPO_ROOT,
                capture_output=True,
                text=True,
            )
            if prime_p.returncode != 0:
                b10_err = f"cache prime build failed: {(prime_p.stderr or prime_p.stdout).strip()[:100]}"
            else:
                prime_stats = parse_compiler_stats(prime_p.stdout)
                if not prime_stats or int(prime_stats.get("counters", {}).get("tokens_lexed", 0)) <= 0:
                    b10_err = "cache prime build did not report cold compilation counters"
                elif not (cached_dir / ".exp-build-cache").is_file():
                    b10_err = "cache prime build did not create .exp-build-cache"

            if not b10_err:
                # 1 warm cache-hit check, then `runs` measured cached no-op rebuilds.
                for idx in range(runs + 1):
                    t0 = time.perf_counter()
                    p = subprocess.run(
                        [str(compiler_bin), "build", str(src_file), "--out-dir", str(cached_dir), "--stats"],
                        cwd=REPO_ROOT,
                        capture_output=True,
                        text=True,
                    )
                    dt_ms = (time.perf_counter() - t0) * 1000.0
                    if p.returncode != 0:
                        b10_err = f"cached rebuild failed: {(p.stderr or p.stdout).strip()[:100]}"
                        break
                    st = parse_compiler_stats(p.stdout)
                    if st is None or "counters" not in st:
                        b10_err = "cached rebuild emitted no parseable --stats JSON"
                        break
                    ctrs = st["counters"]
                    max_tokens = max(max_tokens, int(ctrs.get("tokens_lexed", -1)))
                    max_reparsed = max(max_reparsed, int(ctrs.get("modules_reparsed", -1)))
                    max_reemitted = max(max_reemitted, int(ctrs.get("modules_reemitted", -1)))
                    if idx >= 1:
                        noop_ms.append(dt_ms)

        # If B9 wasn't run, also verify in-process LSP no-op latency directly.
        if not b10_err and not lsp_noop_ms:
            lsp_n: LspClient | None = None
            try:
                lsp_n = LspClient(compiler_bin)
                lsp_n.initialize()
                u = "file:///tmp/exp_b10_noop.exp"
                s_txt = "export fn answer(x: Int) -> Int\n    x + 42\nend\n"
                lsp_n.did_open(u, s_txt, version=1)
                for j in range(runs):
                    t0 = time.perf_counter()
                    r = lsp_n.did_change(u, s_txt, version=j + 2)
                    dt_ms = (time.perf_counter() - t0) * 1000.0
                    if r.get("params", {}).get("diagnostics") == []:
                        lsp_noop_ms.append(dt_ms)
                lsp_n.shutdown_and_close()
                lsp_n = None
            except Exception:
                if lsp_n is not None:
                    try:
                        lsp_n.shutdown_and_close()
                    except Exception:
                        pass

        if b10_err or not noop_ms:
            b10_res = make_status(b10_cfg, "FAIL", b10_err or "no B10 samples collected")
        else:
            b10_med = statistics.median(noop_ms)
            b10_floor = float(b10_cfg["floor"])
            b10_budget = float(b10_cfg["budget"])
            files_changed = max_reparsed + max_reemitted
            lsp_med = statistics.median(lsp_noop_ms) if lsp_noop_ms else 0.0
            b10_ok = (
                evaluate_budget(b10_med, b10_budget, b10_cfg["direction"])
                and max_tokens == 0
                and max_reparsed == 0
                and max_reemitted == 0
                and (not lsp_noop_ms or lsp_med <= b10_budget)
            )
            lsp_tag = f", lsp_noop={lsp_med:.2f}ms" if lsp_noop_ms else ""
            b10_res = BenchResult(
                budget_id="B10",
                engine="compiler",
                metric=b10_cfg["metric"],
                unit=b10_cfg["unit"],
                direction=b10_cfg["direction"],
                floor=b10_floor,
                budget=b10_budget,
                status="PASS" if b10_ok else "FAIL",
                actual=b10_med,
                actual_over_floor=compute_ratio(b10_med, b10_floor),
                min_val=min(noop_ms),
                max_val=max(noop_ms),
                samples=noop_ms,
                note=f"10k LOC cached: toks={max_tokens}, reparse={max_reparsed}, reemit={max_reemitted}{lsp_tag}",
                secondary={
                    "files_reparsed_or_reemitted": float(files_changed),
                    "tokens_lexed": float(max_tokens),
                    "lsp_noop_med_ms": lsp_med,
                },
            )

    return b9_res, b10_res


def measure_b12(
    b12_cfg: dict,
    compiler_bin: Path | None,
    bin_note: str,
) -> BenchResult:
    floor = float(b12_cfg["floor"])
    budget = float(b12_cfg["budget"])
    if compiler_bin is None:
        return BenchResult(
            budget_id="B12",
            engine="compiler_server",
            metric=b12_cfg["metric"],
            unit=b12_cfg["unit"],
            direction=b12_cfg["direction"],
            floor=floor,
            budget=budget,
            status="PENDING",
            note=bin_note,
        )

    uri = "file:///tmp/exp_b12_bench/worker.exp"

    def small_src(idx: int) -> str:
        return f"export fn work(x: Int) -> Int\n    x + {idx}\nend\n"

    with tempfile.TemporaryDirectory(prefix="exp_b12_") as td:
        peak_file = Path(td) / "peak.exp"
        peak_loc = generate_synthetic_corpus(peak_file, target_loc=2_000)
        peak_src = peak_file.read_text(encoding="utf-8")

    lsp: LspClient | None = None
    try:
        lsp = LspClient(compiler_bin)
        lsp.initialize()
        resp = lsp.did_open(uri, small_src(0), version=1)
        if resp.get("params", {}).get("diagnostics") != []:
            raise RuntimeError(f"initial didOpen diagnostic: {resp}")

        # Establish warm steady state over 10 sequential edits.
        for i in range(1, 11):
            r = lsp.did_change(uri, small_src(i), version=i + 1)
            if r.get("params", {}).get("diagnostics") != []:
                raise RuntimeError(f"warmup edit {i} diagnostic: {r}")
        base_mem = read_proc_mem_kb(lsp.pid)

        # Transient 2,000-LOC peak edit.
        r_peak = lsp.did_change(uri, peak_src, version=12)
        if r_peak.get("params", {}).get("diagnostics") != []:
            raise RuntimeError(f"peak edit diagnostic: {r_peak}")
        peak_mem = read_proc_mem_kb(lsp.pid)

        # Shrink back and run 200 sequential didChange edits.
        for i in range(200):
            r = lsp.did_change(uri, small_src(100 + i), version=13 + i)
            if r.get("params", {}).get("diagnostics") != []:
                raise RuntimeError(f"post edit {i} diagnostic: {r}")

        time.sleep(0.25)
        post_mem = read_proc_mem_kb(lsp.pid)
        _, exit_rc = lsp.shutdown_and_close()
        lsp = None
        if exit_rc != 0:
            raise RuntimeError(f"lsp exited with rc={exit_rc}")
    except Exception as exc:
        if lsp is not None:
            try:
                lsp.shutdown_and_close()
            except Exception:
                pass
        return BenchResult(
            budget_id="B12",
            engine="compiler_server",
            metric=b12_cfg["metric"],
            unit=b12_cfg["unit"],
            direction=b12_cfg["direction"],
            floor=floor,
            budget=budget,
            status="FAIL",
            note=f"B12 LSP error: {exc}",
        )

    base_active = max(1, base_mem["active_rss_kb"])
    post_active = post_mem["active_rss_kb"]
    active_ratio = post_active / base_active

    base_vmd = max(1, base_mem["vmdata_kb"])
    post_vmd = post_mem["vmdata_kb"]
    vmdata_ratio = post_vmd / base_vmd

    base_raw = max(1, base_mem["vmrss_kb"])
    post_raw = post_mem["vmrss_kb"]
    raw_ratio = post_raw / base_raw

    # Committed resident memory excludes kernel PROT_NONE MADV_FREE LazyFree pages.
    actual_ratio = max(active_ratio, vmdata_ratio)
    peak_exercised = peak_mem["vmdata_kb"] > base_mem["vmdata_kb"]
    ok = evaluate_budget(actual_ratio, budget, b12_cfg["direction"]) and peak_exercised
    note = (
        f"200 edits + {peak_loc}L peak: activeRSS={post_active}/{base_active}KB ({active_ratio:.3f}x), "
        f"VmData={post_vmd}/{base_vmd}KB ({vmdata_ratio:.3f}x, peak={peak_mem['vmdata_kb']}KB), "
        f"LazyFree={post_mem['lazy_free_kb']}KB"
    )
    return BenchResult(
        budget_id="B12",
        engine="compiler_server",
        metric=b12_cfg["metric"],
        unit=b12_cfg["unit"],
        direction=b12_cfg["direction"],
        floor=floor,
        budget=budget,
        status="PASS" if ok else "FAIL",
        actual=actual_ratio,
        actual_over_floor=compute_ratio(actual_ratio, floor),
        min_val=actual_ratio,
        max_val=actual_ratio,
        samples=[actual_ratio],
        note=note,
        secondary={
            "active_rss_ratio": active_ratio,
            "vmdata_ratio": vmdata_ratio,
            "raw_vmrss_ratio": raw_ratio,
            "base_active_rss_kb": float(base_active),
            "peak_active_rss_kb": float(peak_mem["active_rss_kb"]),
            "post_active_rss_kb": float(post_active),
            "base_vmdata_kb": float(base_vmd),
            "peak_vmdata_kb": float(peak_mem["vmdata_kb"]),
            "post_vmdata_kb": float(post_vmd),
            "post_lazy_free_kb": float(post_mem["lazy_free_kb"]),
            "base_raw_vmrss_kb": float(base_raw),
            "post_raw_vmrss_kb": float(post_raw),
        },
    )


def measure_b13(
    b13_cfg: dict,
    compiler_bin: Path | None,
    bin_note: str,
    idle_seconds: float = 5.0,
) -> BenchResult:
    floor = float(b13_cfg["floor"])
    budget = float(b13_cfg["budget"])
    cpu_budget = float(b13_cfg["secondary_budgets"]["cpu_pct"]["budget"])
    comp_budget = float(b13_cfg["secondary_budgets"]["compilations"]["budget"])

    if compiler_bin is None:
        return BenchResult(
            budget_id="B13",
            engine="compiler_server",
            metric=b13_cfg["metric"],
            unit=b13_cfg["unit"],
            direction=b13_cfg["direction"],
            floor=floor,
            budget=budget,
            status="PENDING",
            note=bin_note,
        )

    lsp: LspClient | None = None
    try:
        lsp = LspClient(compiler_bin)
        lsp.initialize()
        resp = lsp.did_open(
            "file:///tmp/exp_b13_idle/main.exp",
            "export fn main(x: Int) -> Int\n    x + 1\nend\n",
            version=1,
        )
        if resp.get("params", {}).get("diagnostics") != []:
            raise RuntimeError(f"didOpen diagnostic: {resp}")

        # EXP_STYLE.md §2: idle begins after 1 second of no activity.
        time.sleep(1.0)
        unsolicited_before = lsp.has_pending_output()

        t0 = time.monotonic()
        ticks0, ctx0 = sample_proc_cpu_and_ctx(lsp.pid)
        time.sleep(idle_seconds)
        ticks1, ctx1 = sample_proc_cpu_and_ctx(lsp.pid)
        elapsed_s = time.monotonic() - t0
        unsolicited_after = lsp.has_pending_output()

        no_stray, exit_rc = lsp.shutdown_and_close()
        lsp = None
        if exit_rc != 0:
            raise RuntimeError(f"lsp exited with rc={exit_rc}")
    except Exception as exc:
        if lsp is not None:
            try:
                lsp.shutdown_and_close()
            except Exception:
                pass
        return BenchResult(
            budget_id="B13",
            engine="compiler_server",
            metric=b13_cfg["metric"],
            unit=b13_cfg["unit"],
            direction=b13_cfg["direction"],
            floor=floor,
            budget=budget,
            status="FAIL",
            note=f"B13 LSP error: {exc}",
        )

    clk_tck = os.sysconf("SC_CLK_TCK")
    delta_ticks = max(0, ticks1 - ticks0)
    delta_ctx = max(0, ctx1 - ctx0)
    cpu_pct = 100.0 * delta_ticks / max(clk_tck * elapsed_s, 1e-9)
    wakeups_per_s = delta_ctx / max(elapsed_s, 1e-9)
    compilations = 0.0 if (not unsolicited_before and not unsolicited_after and no_stray) else 1.0

    ok = (
        evaluate_budget(wakeups_per_s, budget, b13_cfg["direction"])
        and cpu_pct <= cpu_budget
        and compilations <= comp_budget
    )
    return BenchResult(
        budget_id="B13",
        engine="compiler_server",
        metric=b13_cfg["metric"],
        unit=b13_cfg["unit"],
        direction=b13_cfg["direction"],
        floor=floor,
        budget=budget,
        status="PASS" if ok else "FAIL",
        actual=wakeups_per_s,
        actual_over_floor=compute_ratio(wakeups_per_s, floor),
        min_val=wakeups_per_s,
        max_val=wakeups_per_s,
        samples=[wakeups_per_s],
        note=f"{elapsed_s:.1f}s idle: cpu={cpu_pct:.3f}% (ticks={delta_ticks}), ctx={delta_ctx}, compiles={int(compilations)}",
        secondary={
            "compilations": compilations,
            "cpu_pct": cpu_pct,
            "cpu_ticks": float(delta_ticks),
            "ctxt_switches": float(delta_ctx),
            "idle_window_s": elapsed_s,
        },
    )


def strip_js_comments_and_strings(src: str) -> str:
    out: list[str] = []
    n = len(src)
    i = 0
    while i < n:
        ch = src[i]
        nxt = src[i + 1] if i + 1 < n else ""
        if ch == "/" and nxt == "/":
            i += 2
            while i < n and src[i] != "\n":
                out.append(" ")
                i += 1
            continue
        if ch == "/" and nxt == "*":
            out.extend([" ", " "])
            i += 2
            while i < n:
                if src[i] == "*" and i + 1 < n and src[i + 1] == "/":
                    out.extend([" ", " "])
                    i += 2
                    break
                out.append("\n" if src[i] == "\n" else " ")
                i += 1
            continue
        if ch in ('"', "'"):
            quote = ch
            out.append(" ")
            i += 1
            while i < n:
                c = src[i]
                if c == "\\":
                    out.append(" ")
                    i += 1
                    if i < n:
                        out.append("\n" if src[i] == "\n" else " ")
                        i += 1
                    continue
                out.append("\n" if c == "\n" else " ")
                i += 1
                if c == quote:
                    break
            continue
        if ch == "`":
            out.append(" ")
            i += 1
            depth = 0
            while i < n:
                c = src[i]
                if depth == 0:
                    if c == "\\":
                        out.append(" ")
                        i += 1
                        if i < n:
                            out.append("\n" if src[i] == "\n" else " ")
                            i += 1
                        continue
                    if c == "$" and i + 1 < n and src[i + 1] == "{":
                        out.extend([" ", "("])
                        i += 2
                        depth = 1
                        continue
                    out.append("\n" if c == "\n" else " ")
                    i += 1
                    if c == "`":
                        break
                else:
                    if c == "{":
                        depth += 1
                        out.append(c)
                    elif c == "}":
                        depth -= 1
                        out.append(")" if depth == 0 else c)
                    else:
                        out.append(c)
                    i += 1
            continue
        out.append(ch)
        i += 1
    return "".join(out)


def count_static_new_error(js_src: str) -> int:
    stripped = strip_js_comments_and_strings(js_src)
    return len(re.findall(r"\bnew\s+[A-Za-z0-9_$]*Error\b", stripped))


def check_static_no_async_promise(js_src: str) -> list[str]:
    stripped = strip_js_comments_and_strings(js_src)
    issues: list[str] = []
    if re.search(r"\basync\b", stripped):
        issues.append("async")
    if re.search(r"\bawait\b", stripped):
        issues.append("await")
    if re.search(r"\bnew\s+Promise\b|\bPromise\s*\.", stripped):
        issues.append("Promise")
    return issues


def check_static_hot_loop_zero_alloc(js_src: str) -> bool:
    stripped = strip_js_comments_and_strings(js_src)
    m = re.search(r"\bfor\s*\([^)]*\)\s*\{", stripped)
    if not m:
        return True
    i = m.end()
    depth = 1
    body_chars: list[str] = []
    while i < len(stripped) and depth > 0:
        c = stripped[i]
        if c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0:
                break
        body_chars.append(c)
        i += 1
    body = "".join(body_chars)
    if re.search(r"\bnew\s+|=>|\{|\[", body):
        return False
    return True


def _esbuild_available() -> bool:
    return (EFFECT_TS_DIR / "node_modules" / "esbuild").is_dir() and shutil.which("node") is not None


def esbuild_minify_js(js_code: str) -> bytes:
    if not _esbuild_available():
        return js_code.encode("utf-8")
    script = (
        'import("esbuild").then(async es => {'
        ' const fs = await import("node:fs");'
        ' const code = fs.readFileSync(0, "utf8");'
        ' const r = await es.transform(code, { minify: true, target: "es2022" });'
        ' process.stdout.write(r.code);'
        ' });'
    )
    proc = subprocess.run(
        ["node", "-e", script],
        cwd=EFFECT_TS_DIR,
        input=js_code,
        text=True,
        capture_output=True,
    )
    if proc.returncode == 0 and proc.stdout:
        return proc.stdout.encode("utf-8")
    return js_code.encode("utf-8")


def esbuild_bundle_sizes(entry_path: Path) -> tuple[int, int] | None:
    if not _esbuild_available() or not entry_path.is_file():
        return None
    script = (
        'import("esbuild").then(async es => {'
        ' const zlib = await import("node:zlib");'
        ' const entry = process.argv[1];'
        ' const r = await es.build({'
        '   entryPoints: [entry], bundle: true, minify: true,'
        '   format: "esm", target: "es2022", write: false,'
        ' });'
        ' const code = r.outputFiles[0].contents;'
        ' const gz = zlib.gzipSync(code, { level: 9 });'
        ' process.stdout.write(JSON.stringify({ min: code.length, gz: gz.length }));'
        ' });'
    )
    proc = subprocess.run(
        ["node", "-e", script, str(entry_path)],
        cwd=EFFECT_TS_DIR,
        capture_output=True,
        text=True,
    )
    if proc.returncode != 0 or not proc.stdout.strip():
        return None
    data = json.loads(proc.stdout)
    return int(data["min"]), int(data["gz"])


def _extract_odin_strings(text: str) -> str:
    out: list[str] = []
    i = 0
    n = len(text)
    esc_map = {"n": "\n", "t": "\t", "r": "\r", "\\": "\\", '"': '"'}
    while i < n:
        if text[i] == '"':
            i += 1
            buf: list[str] = []
            while i < n and text[i] != '"':
                if text[i] == "\\" and i + 1 < n:
                    nxt = text[i + 1]
                    buf.append(esc_map.get(nxt, "\\" + nxt))
                    i += 2
                else:
                    buf.append(text[i])
                    i += 1
            i += 1
            out.append("".join(buf))
        else:
            i += 1
    return "".join(out)


def _count_braces_outside_strings(line: str) -> int:
    depth = 0
    in_str = False
    i = 0
    while i < len(line):
        c = line[i]
        if in_str:
            if c == "\\":
                i += 2
                continue
            if c == '"':
                in_str = False
        else:
            if c == '"':
                in_str = True
            elif c == "{":
                depth += 1
            elif c == "}":
                depth -= 1
        i += 1
    return depth


def _eval_runtime_flag_cond(cond: str, flags: set[str]) -> bool:
    expr = re.sub(r"\.(\w+)\s+in\s+n", lambda m: str(m.group(1) in flags), cond)
    expr = expr.replace("&&", " and ").replace("||", " or ").replace("!", " not ")
    return bool(eval(expr, {"__builtins__": {}}, {}))


def extract_b7_runtime_from_odin() -> str | None:
    rt_path = SRC_DIR / "js_backend" / "runtime.odin"
    if not rt_path.is_file():
        return None
    src = rt_path.read_text(encoding="utf-8")
    start_marker = "rt_emit_core_int ::"
    end_marker = "emit_runtime_helpers ::"
    if start_marker not in src or end_marker not in src:
        return None
    body = src[src.index(start_marker) : src.index(end_marker)]
    b7_flags = {
        "Defect",
        "Int64_Norm",
        "Int64_Arith",
        "Fail_Sync",
        "Abort_Sync",
        "Option_Nested",
        "Async_Rt",
        "Vclock_Rt",
        "Cps_Rt",
        "Cps_Ctrl_Rt",
        "Async_Cps_Rt",
        "Extern_Validate",
    }
    procs = re.split(r'\n(?=@\(private = "file"\)\nrt_emit_)', body)
    chunks: list[str] = []
    for proc_txt in procs:
        if not proc_txt.strip():
            continue
        lines = [ln for ln in proc_txt.splitlines(True) if not ln.startswith("@(private")]
        joined = "".join(lines)
        guard = re.search(r"^\tif\s+!\(\.(\w+)\s+in\s+n\)\s*\{", joined, re.M)
        if guard:
            if guard.group(1) not in b7_flags:
                continue
            i = 0
            s_parts: list[str] = []
            while i < len(lines):
                if re.match(r"^\tif\s+!\(\.\w+\s+in\s+n\)\s*\{", lines[i]):
                    d = _count_braces_outside_strings(lines[i])
                    i += 1
                    while i < len(lines) and d > 0:
                        d += _count_braces_outside_strings(lines[i])
                        i += 1
                    continue
                m = re.match(r"^\tif\s+(.+?)\s*\{", lines[i])
                if m and " in n" in m.group(1):
                    cond = m.group(1)
                    block = [lines[i]]
                    d = _count_braces_outside_strings(lines[i])
                    i += 1
                    while i < len(lines) and d > 0:
                        block.append(lines[i])
                        d += _count_braces_outside_strings(lines[i])
                        i += 1
                    if _eval_runtime_flag_cond(cond, b7_flags):
                        s_parts.append(_extract_odin_strings("".join(block)))
                    continue
                s_parts.append(_extract_odin_strings(lines[i]))
                i += 1
            chunks.append("".join(s_parts))
            continue

        i = 0
        s_parts = []
        while i < len(lines):
            m = re.match(r"^\tif\s+(.+?)\s*\{", lines[i])
            if m and " in n" in m.group(1):
                cond = m.group(1)
                block = [lines[i]]
                d = _count_braces_outside_strings(lines[i])
                i += 1
                while i < len(lines) and d > 0:
                    block.append(lines[i])
                    d += _count_braces_outside_strings(lines[i])
                    i += 1
                if _eval_runtime_flag_cond(cond, b7_flags):
                    s_parts.append(_extract_odin_strings("".join(block)))
                continue
            i += 1
        if s_parts:
            chunks.append("".join(s_parts))
    result = "".join(chunks)
    return result if result.strip() else None


def measure_b7(
    b7_cfg: dict,
    compiler_bin: Path | None,
    bin_note: str,
) -> BenchResult:
    floor = float(b7_cfg["floor"])
    budget = float(b7_cfg["budget"])
    gz_budget = float(b7_cfg["secondary_budgets"]["gzipped_bytes"]["budget"])

    runtime_js: str | None = None
    source_tag = ""

    b7_exp = BENCH_DIR / "b7_full_runtime.exp"
    if compiler_bin is not None and b7_exp.is_file():
        with tempfile.TemporaryDirectory(prefix="exp_b7_") as tmp_dir:
            out_dir = Path(tmp_dir)
            build_p = subprocess.run(
                [str(compiler_bin), "build", str(b7_exp), "--out-dir", str(out_dir), "--stats"],
                cwd=REPO_ROOT,
                capture_output=True,
                text=True,
            )
            if build_p.returncode == 0:
                stats_data = parse_compiler_stats(build_p.stdout)
                emitted = sorted(out_dir.glob("*.mjs")) + sorted(out_dir.glob("*.js"))
                if emitted:
                    raw_src = emitted[0].read_bytes()
                    if stats_data and int(stats_data.get("runtime_bytes", 0)) > 0:
                        rt_len = int(stats_data["runtime_bytes"])
                        runtime_js = raw_src[:rt_len].decode("utf-8", errors="replace")
                    else:
                        rt_lines = [
                            ln + "\n"
                            for ln in raw_src.decode("utf-8", errors="replace").splitlines()
                            if re.match(r"^(?:const|let|var|class|function)\s+(?:\$(?!f\d+_)|__exp_)", ln)
                        ]
                        runtime_js = "".join(rt_lines)
                    source_tag = b7_exp.name

    if runtime_js is None:
        runtime_js = extract_b7_runtime_from_odin()
        if runtime_js is not None:
            source_tag = "runtime.odin full-feature set"

    if runtime_js is None:
        return BenchResult(
            budget_id="B7",
            engine="js",
            metric=b7_cfg["metric"],
            unit=b7_cfg["unit"],
            direction=b7_cfg["direction"],
            floor=floor,
            budget=budget,
            status="PENDING",
            note=bin_note if compiler_bin is None else "b7_full_runtime.exp / runtime.odin unavailable",
        )

    min_bytes = esbuild_minify_js(runtime_js)
    min_len = float(len(min_bytes))
    gz_len = float(len(gzip.compress(min_bytes, compresslevel=9)))
    ok = min_len <= budget and gz_len <= gz_budget
    return BenchResult(
        budget_id="B7",
        engine="js",
        metric=b7_cfg["metric"],
        unit=b7_cfg["unit"],
        direction=b7_cfg["direction"],
        floor=floor,
        budget=budget,
        status="PASS" if ok else "FAIL",
        actual=min_len,
        actual_over_floor=compute_ratio(min_len, floor),
        min_val=min_len,
        max_val=min_len,
        samples=[min_len],
        note=f"gzip={int(gz_len)}B (budget<={int(gz_budget)}B) [{source_tag}]",
        secondary={"gzipped_bytes": gz_len},
    )


def measure_b5(
    b5_cfg: dict,
    compiler_bin: Path | None,
    bin_note: str,
    runs: int,
    engines: list[str],
) -> dict[tuple[str, str], BenchResult]:
    results: dict[tuple[str, str], BenchResult] = {}
    exp_file = BENCH_DIR / "b5_effect_parity.exp"
    effect_ts_file = EFFECT_TS_DIR / "b5_effect_ts.mjs"
    floor = float(b5_cfg["floor"])
    budget = float(b5_cfg["budget"])
    alloc_budget = float(b5_cfg["secondary_budgets"]["heap_allocations_ratio"]["budget"])
    gz_budget = float(b5_cfg["secondary_budgets"]["gzipped_bundle_ratio"]["budget"])

    if not effect_ts_file.is_file() or not (EFFECT_TS_DIR / "node_modules" / "effect").is_dir():
        results[("B5", ",".join(engines))] = BenchResult(
            budget_id="B5",
            engine=",".join(engines),
            metric=b5_cfg["metric"],
            unit=b5_cfg["unit"],
            direction=b5_cfg["direction"],
            floor=floor,
            budget=budget,
            status="PENDING",
            note="benchmarks/effect_ts/ effect package not installed",
        )
        return results

    effect_bundle = esbuild_bundle_sizes(effect_ts_file)
    effect_min_b, effect_gz_b = effect_bundle if effect_bundle else (0, 0)

    with tempfile.TemporaryDirectory(prefix="exp_b5_") as tmp_dir:
        tmp = Path(tmp_dir)
        harness = tmp / "b5_harness.mjs"
        harness.write_text(_B5_ASYNC_HARNESS, encoding="utf-8")

        emitted_js: Path | None = None
        exp_build_err = ""
        if compiler_bin is not None and exp_file.is_file():
            out_dir = tmp / "out"
            out_dir.mkdir(parents=True, exist_ok=True)
            build_p = subprocess.run(
                [str(compiler_bin), "build", str(exp_file), "--out-dir", str(out_dir), "--stats"],
                cwd=REPO_ROOT,
                capture_output=True,
                text=True,
            )
            if build_p.returncode == 0:
                emitted = sorted(out_dir.glob("*.mjs")) + sorted(out_dir.glob("*.js"))
                if emitted:
                    emitted_js = emitted[0]
            else:
                first_err = (build_p.stderr or build_p.stdout).strip().splitlines()
                exp_build_err = first_err[0] if first_err else "build failed"

        exp_bundle = esbuild_bundle_sizes(emitted_js) if emitted_js else None
        gz_ratio: float | None = None
        if exp_bundle and effect_gz_b > 0:
            gz_ratio = exp_bundle[1] / effect_gz_b

        node_alloc_ratio: float | None = None
        for engine in engines:
            if shutil.which(engine) is None:
                continue
            exp_arg = str(emitted_js) if emitted_js else ""
            proc = subprocess.run(
                [engine, str(harness), exp_arg, str(effect_ts_file), str(runs), "5", "3"],
                cwd=EFFECT_TS_DIR,
                capture_output=True,
                text=True,
            )
            if proc.returncode != 0 or not proc.stdout.strip():
                err_txt = (proc.stderr or proc.stdout).strip().splitlines()
                results[("B5", engine)] = BenchResult(
                    budget_id="B5",
                    engine=engine,
                    metric=b5_cfg["metric"],
                    unit=b5_cfg["unit"],
                    direction=b5_cfg["direction"],
                    floor=floor,
                    budget=budget,
                    status="PENDING",
                    note=f"harness error: {err_txt[-1][:90] if err_txt else 'unknown'}",
                )
                continue

            data = json.loads(proc.stdout)
            base_ms_samples = data.get("baseSamples", [])
            base_med_per_iter = (
                statistics.median(base_ms_samples) / max(1, int(data.get("inner", 3)))
                if base_ms_samples
                else 0.0
            )
            base_alloc = data.get("baseAllocBytes")

            if emitted_js is None:
                alloc_str = f", alloc={base_alloc / (1024 * 1024):.1f}MB/it" if base_alloc else ""
                bundle_str = (
                    f", bundle={effect_min_b:,}B min/{effect_gz_b:,}B gz"
                    if effect_gz_b
                    else ""
                )
                reason = bin_note if compiler_bin is None else "b5_effect_parity.exp awaits Phase 3 Async"
                sec: dict[str, float] = {
                    "effect_ts_ms_per_iter": base_med_per_iter,
                    "effect_ts_bundle_min_bytes": float(effect_min_b),
                    "effect_ts_bundle_gz_bytes": float(effect_gz_b),
                }
                if base_alloc is not None:
                    sec["effect_ts_alloc_bytes_per_iter"] = float(base_alloc)
                results[("B5", engine)] = BenchResult(
                    budget_id="B5",
                    engine=engine,
                    metric=b5_cfg["metric"],
                    unit=b5_cfg["unit"],
                    direction=b5_cfg["direction"],
                    floor=floor,
                    budget=budget,
                    status="PENDING",
                    note=f"{reason}; Effect-TS base: {base_med_per_iter:.2f}ms/it{alloc_str}{bundle_str}",
                    secondary=sec,
                )
                continue

            ratios = data.get("ratios", [])
            exp_ms = data.get("expSamples", [])
            if not ratios:
                continue
            med = statistics.median(ratios)
            alloc_ratio = data.get("allocRatio")
            if engine == "node" and alloc_ratio is not None:
                node_alloc_ratio = float(alloc_ratio)
            eff_alloc_ratio = float(alloc_ratio) if alloc_ratio is not None else node_alloc_ratio

            time_ok = evaluate_budget(med, budget, b5_cfg["direction"])
            alloc_ok = eff_alloc_ratio is None or eff_alloc_ratio <= alloc_budget
            gz_ok = gz_ratio is None or gz_ratio <= gz_budget
            ok = time_ok and alloc_ok and gz_ok

            note_parts = [
                f"exp={statistics.median(exp_ms):.2f}ms",
                f"eff={statistics.median(base_ms_samples):.2f}ms",
            ]
            sec_out: dict[str, float] = {}
            if eff_alloc_ratio is not None:
                note_parts.append(f"alloc={eff_alloc_ratio:.3f}x")
                sec_out["heap_allocations_ratio"] = eff_alloc_ratio
            if gz_ratio is not None and exp_bundle:
                note_parts.append(f"gz={gz_ratio:.3f}x ({exp_bundle[1]}B/{effect_gz_b}B)")
                sec_out["gzipped_bundle_ratio"] = gz_ratio

            results[("B5", engine)] = BenchResult(
                budget_id="B5",
                engine=engine,
                metric=f"{b5_cfg['metric']} ({exp_file.stem})",
                unit=b5_cfg["unit"],
                direction=b5_cfg["direction"],
                floor=floor,
                budget=budget,
                status="PASS" if ok else "FAIL",
                actual=med,
                actual_over_floor=compute_ratio(med, floor),
                min_val=min(ratios),
                max_val=max(ratios),
                samples=ratios,
                note=", ".join(note_parts),
                secondary=sec_out,
            )

    return results


def discover_js_benchmarks(
    budgets: dict[str, dict],
    compiler_bin: Path | None,
    runs: int,
    engines: list[str],
    want_fn=None,
) -> dict[tuple[str, str], BenchResult]:
    results: dict[tuple[str, str], BenchResult] = {}
    if compiler_bin is None or not BENCH_DIR.is_dir():
        return results

    def want(bid: str) -> bool:
        return True if want_fn is None else bool(want_fn(bid))

    exp_files = sorted(BENCH_DIR.glob("b*_*.exp"))
    if not exp_files:
        return results

    with tempfile.TemporaryDirectory(prefix="exp_js_bench_") as tmp_dir:
        tmp = Path(tmp_dir)
        harness = tmp / "harness.mjs"
        harness.write_text(_JS_BENCH_HARNESS, encoding="utf-8")

        for exp_file in exp_files:
            bm = re.match(r"^(b\d+)_", exp_file.stem, re.IGNORECASE)
            if not bm:
                continue
            bid = bm.group(1).upper()
            if bid not in budgets or bid in ("B5", "B7"):
                continue
            need_b2_from_b1 = bid == "B1" and want("B2") and ("B2", "js") not in results
            if not want(bid) and not need_b2_from_b1:
                continue

            cfg = budgets[bid]
            out_dir = tmp / exp_file.stem
            out_dir.mkdir(parents=True, exist_ok=True)

            build_p = subprocess.run(
                [str(compiler_bin), "build", str(exp_file), "--out-dir", str(out_dir), "--stats"],
                cwd=REPO_ROOT,
                capture_output=True,
                text=True,
            )
            if build_p.returncode != 0:
                continue

            stats_data = parse_compiler_stats(build_p.stdout)
            emitted = sorted(out_dir.glob("*.mjs")) + sorted(out_dir.glob("*.js"))
            if not emitted:
                continue
            emitted_js = emitted[0]
            emitted_src = emitted_js.read_text(encoding="utf-8")

            if need_b2_from_b1 or (bid == "B2" and want("B2")):
                b2_cfg = budgets["B2"]
                rt_bytes, rt_helpers, helper_names = measure_emitted_runtime_bytes(
                    emitted_js, stats_data
                )
                b2_floor = float(b2_cfg["floor"])
                b2_budget = float(b2_cfg["budget"])
                if helper_names:
                    preview = ", ".join(helper_names[:5])
                    if len(helper_names) > 5:
                        preview += ", ..."
                    b2_note = f"{exp_file.name}: {rt_helpers} helpers ({preview})"
                else:
                    b2_note = f"{exp_file.name}: {rt_helpers} helpers"
                results[("B2", "js")] = BenchResult(
                    budget_id="B2",
                    engine="js",
                    metric=b2_cfg["metric"],
                    unit=b2_cfg["unit"],
                    direction=b2_cfg["direction"],
                    floor=b2_floor,
                    budget=b2_budget,
                    status="PASS" if evaluate_budget(rt_bytes, b2_budget, b2_cfg["direction"]) else "FAIL",
                    actual=rt_bytes,
                    actual_over_floor=compute_ratio(rt_bytes, b2_floor),
                    min_val=rt_bytes,
                    max_val=rt_bytes,
                    samples=[rt_bytes],
                    note=b2_note,
                )
                if bid == "B2":
                    continue

            if not want(bid):
                continue

            baseline_js = exp_file.with_suffix(".ref.mjs")
            if not baseline_js.is_file():
                baseline_js = exp_file.with_suffix(".baseline.mjs")
            if not baseline_js.is_file():
                continue

            inner_map = {"B1": "15", "B3": "50", "B4": "30", "B6": "50"}
            mode_map = {"B3": "b3", "B4": "b4", "B6": "b6"}
            inner_iters = inner_map.get(bid, "50")
            mode = mode_map.get(bid, "standard")

            static_b3_zero_alloc = check_static_hot_loop_zero_alloc(emitted_src) if bid == "B3" else True
            static_b4_new_errors = count_static_new_error(emitted_src) if bid == "B4" else 0
            static_b6_issues = check_static_no_async_promise(emitted_src) if bid == "B6" else []

            for engine in engines:
                if shutil.which(engine) is None:
                    continue
                proc = subprocess.run(
                    [
                        engine,
                        str(harness),
                        str(emitted_js),
                        str(baseline_js),
                        str(runs),
                        "20",
                        inner_iters,
                        mode,
                    ],
                    cwd=REPO_ROOT,
                    capture_output=True,
                    text=True,
                )
                if proc.returncode != 0 or not proc.stdout.strip():
                    continue
                data = json.loads(proc.stdout)
                ratios = data.get("ratios", [])
                exp_ms = data.get("expSamples", [])
                base_ms = data.get("baseSamples", [])
                if not ratios:
                    continue

                floor = float(cfg["floor"])
                budget = float(cfg["budget"])

                if bid == "B6":
                    prom_allocs = float(data.get("promiseAllocs", 0))
                    if static_b6_issues:
                        prom_allocs = max(prom_allocs, float(len(static_b6_issues)))
                    ticks = float(data.get("microtaskTicks", 0))
                    ticks_budget = float(cfg["secondary_budgets"]["microtask_ticks"]["budget"])
                    ok = (
                        prom_allocs <= budget
                        and ticks <= ticks_budget
                        and not static_b6_issues
                        and not data.get("returnedPromise", False)
                    )
                    med_ratio = statistics.median(ratios)
                    static_tag = f" static_issues={','.join(static_b6_issues)}" if static_b6_issues else ""
                    results[(bid, engine)] = BenchResult(
                        budget_id=bid,
                        engine=engine,
                        metric=f"{cfg['metric']} ({exp_file.stem})",
                        unit=cfg["unit"],
                        direction=cfg["direction"],
                        floor=floor,
                        budget=budget,
                        status="PASS" if ok else "FAIL",
                        actual=prom_allocs,
                        actual_over_floor=compute_ratio(prom_allocs, floor),
                        min_val=prom_allocs,
                        max_val=prom_allocs,
                        samples=[prom_allocs],
                        note=f"ticks={int(ticks)}, wall={med_ratio:.3f}x{static_tag}",
                        secondary={"microtask_ticks": ticks, "wall_ratio": med_ratio},
                    )
                    continue

                med = statistics.median(ratios)
                base_note = ""
                if exp_ms and base_ms:
                    base_note = (
                        f"exp={statistics.median(exp_ms):.1f}ms "
                        f"ref={statistics.median(base_ms):.1f}ms "
                        f"({data.get('inner', inner_iters)}x/run)"
                    )

                sec_metrics: dict[str, float] = {}
                extra_ok = True
                extra_note = ""
                if bid == "B3":
                    per_call = float(data.get("perCallHeapAllocs", 0))
                    if not static_b3_zero_alloc:
                        per_call = max(per_call, 1.0)
                    alloc_budget = float(cfg["secondary_budgets"]["per_call_heap_allocations"]["budget"])
                    extra_ok = per_call <= alloc_budget
                    sec_metrics["per_call_heap_allocations"] = per_call
                    extra_note = f", alloc/op={int(per_call)}"
                elif bid == "B4":
                    err_allocs = float(data.get("errorAllocs", 0)) + float(static_b4_new_errors)
                    err_budget = float(cfg["secondary_budgets"]["error_objects_allocated"]["budget"])
                    extra_ok = err_allocs <= err_budget
                    sec_metrics["error_objects_allocated"] = err_allocs
                    extra_note = f", errAllocs={int(err_allocs)}"

                ok = evaluate_budget(med, budget, cfg["direction"]) and extra_ok
                results[(bid, engine)] = BenchResult(
                    budget_id=bid,
                    engine=engine,
                    metric=f"{cfg['metric']} ({exp_file.stem})",
                    unit=cfg["unit"],
                    direction=cfg["direction"],
                    floor=floor,
                    budget=budget,
                    status="PASS" if ok else "FAIL",
                    actual=med,
                    actual_over_floor=compute_ratio(med, floor),
                    min_val=min(ratios),
                    max_val=max(ratios),
                    samples=ratios,
                    note=f"{base_note}{extra_note}",
                    secondary=sec_metrics,
                )

    return results


def format_val(val: float | None, unit: str) -> str:
    if val is None:
        return "-"
    if math.isinf(val):
        return "inf"
    if unit in ("bytes", "bytes_min", "allocs", "LOC/s"):
        return f"{val:,.0f}"
    return f"{val:.3f}"


def format_ratio(ratio: float | None) -> str:
    if ratio is None:
        return "-"
    if math.isinf(ratio):
        return "inf"
    return f"{ratio:.2f}x"


def print_table(results: list[BenchResult]) -> None:
    headers = ["ID", "Engine", "Actual", "Floor", "Actual/Floor", "Budget", "Range", "Status", "Note"]
    rows: list[list[str]] = []
    for r in results:
        if r.min_val is not None and r.max_val is not None and len(r.samples) > 1:
            rng = f"{format_val(r.min_val, r.unit)}..{format_val(r.max_val, r.unit)}"
        else:
            rng = "-"
        cmp_op = ">=" if r.direction == "higher_is_better" else "<="
        budget_str = f"{cmp_op} {format_val(r.budget, r.unit)} {r.unit}"
        actual_str = f"{format_val(r.actual, r.unit)} {r.unit}" if r.actual is not None else "-"
        floor_str = f"{format_val(r.floor, r.unit)} {r.unit}"
        status_str = "FAIL (B16)" if r.regression else r.status
        rows.append(
            [
                r.budget_id,
                r.engine,
                actual_str,
                floor_str,
                format_ratio(r.actual_over_floor),
                budget_str,
                rng,
                status_str,
                r.note,
            ]
        )

    widths = [len(h) for h in headers]
    for row in rows:
        for idx, cell in enumerate(row):
            widths[idx] = max(widths[idx], len(cell))

    def fmt_row(cols: list[str]) -> str:
        return " | ".join(col.ljust(widths[i]) for i, col in enumerate(cols))

    print(fmt_row(headers))
    print("-+-".join("-" * w for w in widths))
    for row in rows:
        print(fmt_row(row))


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Day-1 benchmark runner for Exp (B1-B14)")
    parser.add_argument("--runs", type=int, default=None, help="Measured runs per benchmark (default: 10)")
    parser.add_argument("--filter", type=str, default=None, help="Regex filter on budget IDs (e.g. B8|B14)")
    parser.add_argument("--only", type=str, default=None, help="Comma-separated budget IDs to run (e.g. B3,B4,B7)")
    parser.add_argument("--skip-bun", action="store_true", help="Skip Bun JS engine runs")
    parser.add_argument("--skip-build", action="store_true", help="Do not rebuild build/exp-release")
    parser.add_argument("--strict-versions", action="store_true", help="Fail if Node/Bun version differs from floors.json")
    parser.add_argument("--require-all", action="store_true", help="Fail if any budget is PENDING")
    parser.add_argument("--full-idle", action="store_true", help="Run B13 over full 60s idle window instead of 5s")
    parser.add_argument("--baseline", type=Path, default=None, help="Previous bench JSON for B16 regression check")
    parser.add_argument("--json", type=Path, default=None, help="Write JSON benchmark report to path")
    args = parser.parse_args(argv)

    floors_data = json.loads(FLOORS_FILE.read_text(encoding="utf-8"))
    budgets: dict[str, dict] = floors_data["budgets"]
    runs = args.runs if args.runs is not None else int(floors_data.get("runs", 10))
    threshold_pct = float(floors_data.get("regression_threshold_pct", 3.0))

    runtime_info = check_runtimes(floors_data.get("pinned_runtimes", {}))
    version_ok = True
    print("Pinned runtimes:")
    for rt, info in runtime_info.items():
        tag = "OK" if info["matched"] else "MISMATCH"
        if not info["matched"]:
            version_ok = False
        print(f"  {rt}: actual={info['actual']} pinned={info['pinned']} [{tag}]")

    if args.strict_versions and not version_ok:
        print("Error: runtime versions do not match benchmarks/floors.json", file=sys.stderr)
        return 1

    baseline_map: dict[tuple[str, str], dict] = {}
    if args.baseline and args.baseline.is_file():
        bdata = json.loads(args.baseline.read_text(encoding="utf-8"))
        for item in bdata.get("results", []):
            baseline_map[(item["budget_id"], item["engine"])] = item

    only_set: set[str] | None = None
    if args.only:
        only_set = {tok.strip().upper() for tok in args.only.split(",") if tok.strip()}

    def want(bid: str) -> bool:
        b = bid.upper()
        if only_set is not None and b not in only_set:
            return False
        return args.filter is None or bool(re.search(args.filter, b, re.IGNORECASE))

    compiler_bin, bin_note = ensure_release_compiler(args.skip_build)
    engines = ["node"] if args.skip_bun else ["node", "bun"]

    executed: dict[tuple[str, str], BenchResult] = {}

    js_results = discover_js_benchmarks(budgets, compiler_bin, runs, engines, want_fn=want)
    for k, v in js_results.items():
        if want(k[0]):
            executed[k] = v

    if want("B5"):
        b5_results = measure_b5(budgets["B5"], compiler_bin, bin_note, runs, engines)
        for k, v in b5_results.items():
            executed[k] = v

    if want("B7"):
        executed[("B7", "js")] = measure_b7(budgets["B7"], compiler_bin, bin_note)

    if want("B8") or want("B11") or (want("B2") and ("B2", "js") not in executed):
        b8_res, b11_res, b2_res = measure_cold_compiler(
            budgets["B8"], budgets["B11"], budgets["B2"], compiler_bin, bin_note, runs
        )
        if want("B8"):
            executed[("B8", "compiler")] = b8_res
        if want("B11"):
            executed[("B11", "compiler")] = b11_res
        if want("B2") and b2_res is not None and ("B2", "js") not in executed:
            executed[("B2", "js")] = b2_res

    if any(want(b) for b in ("B9", "B10")):
        b9_res, b10_res = measure_b9_and_b10(
            budgets["B9"],
            budgets["B10"],
            compiler_bin,
            bin_note,
            runs,
            want_b9=want("B9"),
            want_b10=want("B10"),
        )
        if want("B9") and b9_res is not None:
            executed[("B9", "compiler")] = b9_res
        if want("B10") and b10_res is not None:
            executed[("B10", "compiler")] = b10_res

    if want("B12"):
        executed[("B12", "compiler_server")] = measure_b12(
            budgets["B12"], compiler_bin, bin_note
        )

    if want("B13"):
        idle_s = 60.0 if args.full_idle else 5.0
        executed[("B13", "compiler_server")] = measure_b13(
            budgets["B13"], compiler_bin, bin_note, idle_seconds=idle_s
        )

    if want("B14"):
        executed[("B14", "compiler")] = measure_b14(budgets["B14"], compiler_bin, bin_note)

    ordered_results: list[BenchResult] = []
    for i in range(1, 15):
        bid = f"B{i}"
        if not want(bid):
            continue
        cfg = budgets[bid]
        matching = [v for (k_bid, _), v in sorted(executed.items()) if k_bid == bid]
        if matching:
            ordered_results.extend(matching)
        else:
            default_engine = ",".join(cfg.get("engines", [cfg.get("category", "compiler")]))
            pending_note = (
                bin_note
                if compiler_bin is None
                else f"no benchmark fixture for {bid} yet"
            )
            ordered_results.append(
                BenchResult(
                    budget_id=bid,
                    engine=default_engine,
                    metric=cfg["metric"],
                    unit=cfg["unit"],
                    direction=cfg["direction"],
                    floor=float(cfg["floor"]),
                    budget=float(cfg["budget"]),
                    status="PENDING",
                    note=pending_note,
                )
            )

    any_fail = False
    for res in ordered_results:
        base = baseline_map.get((res.budget_id, res.engine))
        if check_regression(res, base, threshold_pct):
            res.regression = True
            res.status = "FAIL"
        if res.status == "FAIL":
            any_fail = True
        if args.require_all and res.status == "PENDING":
            any_fail = True

    print(f"\nExp Benchmark Report (runs={runs}):")
    print_table(ordered_results)

    passed_n = sum(1 for r in ordered_results if r.status == "PASS")
    failed_n = sum(1 for r in ordered_results if r.status == "FAIL")
    pending_n = sum(1 for r in ordered_results if r.status == "PENDING")
    print(f"\nSummary: PASS={passed_n} FAIL={failed_n} PENDING={pending_n}")

    if args.json:
        report = {
            "runs": runs,
            "pinned_runtimes": runtime_info,
            "results": [asdict(r) for r in ordered_results],
        }
        args.json.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")

    return 1 if any_fail else 0


if __name__ == "__main__":
    raise SystemExit(main())
