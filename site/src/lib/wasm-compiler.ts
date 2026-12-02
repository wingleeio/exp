import type { ExpInspectResult } from "./exp-types";
import { normalizeInspectPayload } from "./exp-normalize";
import { analyzeExpFallback } from "./highlight-targets";

interface ExpWasmExports {
  memory: WebAssembly.Memory;
  _start?: () => void;
  exp_alloc: (size: number) => number;
  exp_free: (ptr: number, size: number) => void;
  exp_inspect: (ptr: number, len: number, flags?: number) => number;
  exp_format?: (ptr: number, len: number) => number;
  exp_fix?: (ptr: number, len: number) => number;
  exp_result_ptr: () => number;
}

export type WasmStatus = "idle" | "loading" | "ready" | "unavailable";

export interface WasmCompilerHandle {
  status: WasmStatus;
  loadTimeMs: number | null;
  error: string | null;
  inspect: (source: string, flags?: number) => ExpInspectResult;
  format: (source: string) => { ok: boolean; output: string; error?: string };
  fix: (source: string) => { ok: boolean; output: string; error?: string };
}

let cachedExports: ExpWasmExports | null = null;
let cachedLoadMs: number | null = null;
let loadPromise: Promise<ExpWasmExports | null> | null = null;

/**
 * Provides complete minimal imports for Odin's `js_wasm32` (`odin_env`) target
 * matching `/opt/odin/core/sys/wasm/js/odin.js`, alongside `env` and
 * `wasi_snapshot_preview1` compatibility shims.
 */
function createWasmImports(getMemory: () => WebAssembly.Memory | null): WebAssembly.Imports {
  const decoder = new TextDecoder("utf-8");
  let stdoutBuf = "";
  let stderrBuf = "";

  const loadString = (ptr: number, len: number): string => {
    const mem = getMemory();
    if (!mem || len <= 0) return "";
    return decoder.decode(new Uint8Array(mem.buffer, ptr, len));
  };

  const noop = () => 0;

  return {
    env: {
      exp_log: () => {},
      abort: () => {
        throw new Error("exp.wasm aborted");
      },
    },
    odin_env: {
      write: (fd: number, ptr: number, len: number) => {
        const text = loadString(ptr, len);
        if (fd === 1) {
          stdoutBuf += text;
          if (stdoutBuf.includes("\n")) {
            const parts = stdoutBuf.split("\n");
            stdoutBuf = parts.pop() ?? "";
            for (const line of parts) {
              if (line) console.debug("[exp.wasm]", line);
            }
          }
        } else if (fd === 2) {
          stderrBuf += text;
          if (stderrBuf.includes("\n")) {
            const parts = stderrBuf.split("\n");
            stderrBuf = parts.pop() ?? "";
            for (const line of parts) {
              if (line) console.warn("[exp.wasm]", line);
            }
          }
        }
      },
      trap: () => {
        throw new Error("exp.wasm trap");
      },
      alert: (ptr: number, len: number) => {
        console.warn("[exp.wasm alert]", loadString(ptr, len));
      },
      abort: () => {
        throw new Error("exp.wasm aborted");
      },
      evaluate: (_strPtr: number, _strLen: number) => {
        // Intentionally disabled in browser compiler sandbox
      },
      open: () => {},
      // Odin `js_wasm32` expects i64 (BigInt) milliseconds from `time_now`
      time_now: () => BigInt(Date.now()),
      tick_now: () => performance.now(),
      time_sleep: (_durationMs: number) => {},
      sqrt: Math.sqrt,
      sin: Math.sin,
      cos: Math.cos,
      pow: Math.pow,
      fmuladd: (x: number, y: number, z: number) => x * y + z,
      ln: Math.log,
      exp: Math.exp,
      ldexp: (x: number, e: number) => x * Math.pow(2, e),
      rand_bytes: (ptr: number, len: number) => {
        const mem = getMemory();
        if (!mem || len <= 0) return;
        const view = new Uint8Array(mem.buffer, ptr, len);
        if (typeof crypto !== "undefined" && typeof crypto.getRandomValues === "function") {
          crypto.getRandomValues(view);
        }
      },
    },
    wasi_snapshot_preview1: {
      args_get: noop,
      args_sizes_get: (argcPtr: number, argvBufPtr: number) => {
        const mem = getMemory();
        if (mem) {
          const view = new DataView(mem.buffer);
          view.setUint32(argcPtr, 0, true);
          view.setUint32(argvBufPtr, 0, true);
        }
        return 0;
      },
      environ_get: noop,
      environ_sizes_get: (countPtr: number, bufPtr: number) => {
        const mem = getMemory();
        if (mem) {
          const view = new DataView(mem.buffer);
          view.setUint32(countPtr, 0, true);
          view.setUint32(bufPtr, 0, true);
        }
        return 0;
      },
      clock_time_get: (_id: number, _prec: bigint, outPtr: number) => {
        const mem = getMemory();
        if (mem) {
          const view = new DataView(mem.buffer);
          view.setBigUint64(outPtr, BigInt(Math.floor(performance.now() * 1_000_000)), true);
        }
        return 0;
      },
      fd_close: noop,
      fd_fdstat_get: noop,
      fd_prestat_get: () => 8, // EBADF
      fd_prestat_dir_name: () => 8,
      fd_read: noop,
      fd_seek: noop,
      fd_write: (_fd: number, iovsPtr: number, iovsLen: number, nwrittenPtr: number) => {
        const mem = getMemory();
        if (mem) {
          const view = new DataView(mem.buffer);
          let total = 0;
          for (let i = 0; i < iovsLen; i++) {
            total += view.getUint32(iovsPtr + i * 8 + 4, true);
          }
          view.setUint32(nwrittenPtr, total, true);
        }
        return 0;
      },
      path_open: () => 44,
      proc_exit: (code: number) => {
        throw new Error(`WASI proc_exit(${code})`);
      },
      random_get: (bufPtr: number, bufLen: number) => {
        const mem = getMemory();
        if (mem && bufLen > 0) {
          const slice = new Uint8Array(mem.buffer, bufPtr, bufLen);
          crypto.getRandomValues(slice);
        }
        return 0;
      },
    },
  };
}

function isValidWasmMagic(bytes: ArrayBuffer): boolean {
  if (bytes.byteLength < 8) return false;
  const header = new Uint8Array(bytes, 0, 4);
  return header[0] === 0x00 && header[1] === 0x61 && header[2] === 0x73 && header[3] === 0x6d;
}

export async function loadExpWasm(): Promise<{
  exports: ExpWasmExports | null;
  loadMs: number | null;
  error: string | null;
}> {
  if (cachedExports) {
    return { exports: cachedExports, loadMs: cachedLoadMs, error: null };
  }
  if (typeof window === "undefined") {
    return { exports: null, loadMs: null, error: "SSR" };
  }

  if (!loadPromise) {
    const start = performance.now();
    loadPromise = (async () => {
      try {
        const res = await fetch("/exp.wasm", { cache: "default" });
        if (!res.ok) return null;
        const ct = (res.headers.get("content-type") ?? "").toLowerCase();
        if (ct.includes("text/html")) return null;

        let activeMemory: WebAssembly.Memory | null = null;
        const imports = createWasmImports(() => activeMemory);

        let instance: WebAssembly.Instance;
        const fallbackRes = res.clone();

        if (typeof WebAssembly.instantiateStreaming === "function" && ct.includes("wasm")) {
          try {
            const streamed = await WebAssembly.instantiateStreaming(res, imports);
            instance = streamed.instance;
          } catch {
            const bytes = await fallbackRes.arrayBuffer();
            if (!isValidWasmMagic(bytes)) return null;
            const instantiated = await WebAssembly.instantiate(bytes, imports);
            instance = instantiated.instance;
          }
        } else {
          const bytes = await res.arrayBuffer();
          if (!isValidWasmMagic(bytes)) return null;
          const instantiated = await WebAssembly.instantiate(bytes, imports);
          instance = instantiated.instance;
        }

        const exp = instance.exports as unknown as ExpWasmExports;
        activeMemory = exp.memory;
        if (
          !exp.memory ||
          typeof exp.exp_alloc !== "function" ||
          typeof exp.exp_inspect !== "function" ||
          typeof exp.exp_result_ptr !== "function"
        ) {
          return null;
        }

        // Run Odin `js_wasm32` / WASI initialization entry once if present
        if (typeof exp._start === "function") {
          exp._start();
        }

        cachedExports = exp;
        cachedLoadMs = Number((performance.now() - start).toFixed(1));
        return exp;
      } catch (err) {
        console.warn("[exp.wasm] load failed:", err);
        return null;
      }
    })();
  }

  const exp = await loadPromise;
  return {
    exports: exp,
    loadMs: cachedLoadMs,
    error: exp ? null : "exp.wasm not yet present in /public",
  };
}

function callWasmStringFn(
  wasm: ExpWasmExports,
  fn: (ptr: number, len: number, flags?: number) => number,
  input: string,
  flags?: number
): string {
  const encoder = new TextEncoder();
  const bytes = encoder.encode(input);
  const allocSize = Math.max(1, bytes.length);
  const ptr = wasm.exp_alloc(allocSize);
  if (!ptr) {
    throw new Error("exp_alloc returned null pointer");
  }
  try {
    if (bytes.length > 0) {
      new Uint8Array(wasm.memory.buffer, ptr, bytes.length).set(bytes);
    }
    const outLen = flags !== undefined ? fn(ptr, bytes.length, flags) : fn(ptr, bytes.length);
    if (outLen <= 0) return "";
    const resPtr = wasm.exp_result_ptr();
    // Always re-read wasm.memory.buffer after the call in case linear memory grew
    const outBytes = new Uint8Array(wasm.memory.buffer, resPtr, outLen);
    return new TextDecoder("utf-8").decode(outBytes);
  } finally {
    if (typeof wasm.exp_free === "function") {
      wasm.exp_free(ptr, allocSize);
    }
  }
}

export const WASM_FLAG_VIRTUAL_CLOCK = 1;
export const WASM_FLAG_RUN_T0 = 2;
export const WASM_FLAG_EMIT_C = 4;
export const WASM_FLAG_EMIT_CORE_IR = 8;
export const WASM_FLAGS_ALL =
  WASM_FLAG_VIRTUAL_CLOCK | WASM_FLAG_RUN_T0 | WASM_FLAG_EMIT_C | WASM_FLAG_EMIT_CORE_IR;

export function inspectWithWasm(
  wasm: ExpWasmExports,
  source: string,
  flags = WASM_FLAGS_ALL
): ExpInspectResult {
  const t0 = performance.now();
  let jsonStr = callWasmStringFn(wasm, wasm.exp_inspect, source, flags);
  // If output exceeded the 2 MB WASM output arena (e.g. huge C99 file), retry without C99
  if (!jsonStr && (flags & WASM_FLAG_EMIT_C) !== 0) {
    jsonStr = callWasmStringFn(wasm, wasm.exp_inspect, source, flags & ~WASM_FLAG_EMIT_C);
  }
  if (!jsonStr && flags !== (WASM_FLAG_VIRTUAL_CLOCK | WASM_FLAG_RUN_T0)) {
    jsonStr = callWasmStringFn(
      wasm,
      wasm.exp_inspect,
      source,
      WASM_FLAG_VIRTUAL_CLOCK | WASM_FLAG_RUN_T0
    );
  }
  const elapsed = Number((performance.now() - t0).toFixed(2));
  const raw = JSON.parse(jsonStr) as Record<string, unknown>;
  return normalizeInspectPayload(raw, source, "wasm", elapsed);
}

export function formatWithWasm(
  wasm: ExpWasmExports,
  source: string
): { ok: boolean; output: string; error?: string } {
  if (typeof wasm.exp_format !== "function") {
    return { ok: false, output: source, error: "exp_format not exported" };
  }
  const res = callWasmStringFn(wasm, wasm.exp_format, source);
  try {
    const parsed = JSON.parse(res) as {
      ok?: boolean;
      formatted?: string;
      source?: string;
      error?: string;
    };
    if (parsed.ok === false) {
      return {
        ok: false,
        output: source,
        error: parsed.error ?? "Syntax error: formatter refuses invalid source",
      };
    }
    if (typeof parsed.formatted === "string" && parsed.formatted.length > 0) {
      return { ok: true, output: parsed.formatted, error: parsed.error };
    }
    if (typeof parsed.source === "string" && parsed.source.length > 0) {
      return { ok: true, output: parsed.source };
    }
  } catch {
    if (res.length > 0) return { ok: true, output: res };
  }
  return { ok: false, output: source, error: "Syntax error: formatter refuses invalid source" };
}

export function fixWithWasm(
  wasm: ExpWasmExports,
  source: string
): { ok: boolean; output: string; error?: string } {
  if (typeof wasm.exp_fix !== "function") {
    return { ok: false, output: source, error: "exp_fix not exported" };
  }
  const res = callWasmStringFn(wasm, wasm.exp_fix, source);
  try {
    const parsed = JSON.parse(res) as {
      ok?: boolean;
      changed?: boolean;
      fixed?: string;
      source?: string;
      error?: string;
    };
    if (parsed.ok === false) {
      return {
        ok: false,
        output: source,
        error: parsed.error ?? "No automatic fixes available",
      };
    }
    if (typeof parsed.fixed === "string" && parsed.fixed.length > 0) {
      return { ok: true, output: parsed.fixed, error: parsed.error };
    }
    if (typeof parsed.source === "string" && parsed.source.length > 0) {
      return { ok: true, output: parsed.source };
    }
  } catch {
    if (res.length > 0) return { ok: true, output: res };
  }
  return { ok: false, output: source, error: "No automatic fixes available" };
}

export function inspectFallbackClient(source: string): ExpInspectResult {
  const { tokens, hovers } = analyzeExpFallback(source, "");
  return {
    source,
    sourceEngine: "fallback",
    tokens,
    hovers,
    diagnostics: [],
    sig: "",
    js: "",
    dts: "",
    c: "",
    core_ir: "",
    t0: null,
    stats: {
      compile_ms: 0,
      js_bytes: 0,
      dts_bytes: 0,
      c_bytes: 0,
      runtime_bytes: 0,
      tier: 0,
      error_count: 0,
      warning_count: 0,
    },
  };
}
