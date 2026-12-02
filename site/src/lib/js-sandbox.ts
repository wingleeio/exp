export interface SandboxRunResult {
  ok: boolean;
  stdout: string;
  returnValue: string | null;
  error: string | null;
  durationMs: number;
  timedOut: boolean;
}

/**
 * Format arbitrary Exp runtime values cleanly (BigInt, records, variants, strings).
 */
export function formatSandboxValue(v: unknown): string {
  if (v === undefined) return "undefined";
  if (v === null) return "null";
  if (typeof v === "string") return v;
  if (typeof v === "bigint") return v.toString();
  if (typeof v === "object") {
    try {
      return JSON.stringify(v, (_, x) => (typeof x === "bigint" ? x.toString() : x));
    } catch {
      return String(v);
    }
  }
  return String(v);
}

/**
 * Format Exp runtime defects (`{ $defect, message }`), unhandled `Fail` values
 * (`{ $ok: false, error }`), or standard JS Error exceptions cleanly.
 */
export function formatSandboxError(err: unknown): string {
  if (err && typeof err === "object") {
    const obj = err as Record<string, unknown>;
    if ("$defect" in obj) {
      const kind = String(obj.$defect);
      const msg = obj.message ? String(obj.message) : "";
      return msg && msg !== kind ? `Defect [${kind}]: ${msg}` : `Defect [${kind}]`;
    }
    if (obj.$ok === false && "error" in obj) {
      return `Unhandled Fail: ${formatSandboxValue(obj.error)}`;
    }
  }
  if (err instanceof Error) {
    return err.message || err.name;
  }
  return formatSandboxValue(err);
}

const WORKER_BOOTSTRAP = `
const fmt = (v) => {
  if (v === undefined) return "undefined";
  if (v === null) return "null";
  if (typeof v === "string") return v;
  if (typeof v === "bigint") return v.toString();
  if (typeof v === "object") {
    try { return JSON.stringify(v, (_, x) => typeof x === "bigint" ? x.toString() : x); }
    catch { return String(v); }
  }
  return String(v);
};

const formatErr = (err) => {
  if (err && typeof err === "object") {
    if ("$defect" in err) {
      const kind = String(err.$defect);
      const msg = err.message ? String(err.message) : "";
      return msg && msg !== kind ? "Defect [" + kind + "]: " + msg : "Defect [" + kind + "]";
    }
    if (err.$ok === false && "error" in err) {
      return "Unhandled Fail: " + fmt(err.error);
    }
  }
  if (err instanceof Error) return err.message || err.name;
  return fmt(err);
};

self.onmessage = async (event) => {
  const { jsCode, entry } = event.data;
  const stdout = [];
  let finished = false;

  const emitChunk = (chunk) => {
    stdout.push(chunk);
    self.postMessage({ type: "stdout", chunk });
  };

  console.log = (...args) => { emitChunk(args.map(fmt).join(" ") + "\\n"); };
  console.info = (...args) => { emitChunk(args.map(fmt).join(" ") + "\\n"); };
  console.warn = (...args) => { emitChunk(args.map(fmt).join(" ") + "\\n"); };
  console.error = (...args) => { emitChunk(args.map(fmt).join(" ") + "\\n"); };
  globalThis.__exp_print = (val) => {
    const s = fmt(val);
    emitChunk(s.endsWith("\\n") ? s : s + "\\n");
  };

  const t0 = performance.now();
  const onUnhandled = (ev) => {
    if (finished) return;
    finished = true;
    ev.preventDefault();
    self.postMessage({
      type: "done",
      ok: false,
      stdout: stdout.join(""),
      returnValue: null,
      error: formatErr(ev.reason),
      durationMs: performance.now() - t0,
    });
  };
  self.addEventListener("unhandledrejection", onUnhandled);

  const modBlob = new Blob([jsCode], { type: "text/javascript" });
  const modUrl = URL.createObjectURL(modBlob);

  try {
    const mod = await import(modUrl);
    let fn = null;
    if (entry && typeof mod[entry] === "function") fn = mod[entry];
    else if (typeof mod.__exp_main === "function") fn = mod.__exp_main;
    else if (typeof mod.main === "function") fn = mod.main;
    else if (typeof mod.default === "function") fn = mod.default;

    let ret = undefined;
    if (fn) {
      const r = fn();
      ret = (r && (typeof r === "object" || typeof r === "function") && typeof r.then === "function")
        ? await r
        : r;
    }

    if (finished) return;
    finished = true;
    const durationMs = performance.now() - t0;

    if (ret && typeof ret === "object" && ret.$ok === false && "error" in ret) {
      self.postMessage({
        type: "done",
        ok: false,
        stdout: stdout.join(""),
        returnValue: null,
        error: formatErr(ret),
        durationMs,
      });
      return;
    }

    const retStr = ret === undefined ? null : fmt(ret);
    self.postMessage({
      type: "done",
      ok: true,
      stdout: stdout.join(""),
      returnValue: retStr,
      error: null,
      durationMs,
    });
  } catch (err) {
    if (finished) return;
    finished = true;
    const durationMs = performance.now() - t0;
    self.postMessage({
      type: "done",
      ok: false,
      stdout: stdout.join(""),
      returnValue: null,
      error: formatErr(err),
      durationMs,
    });
  } finally {
    self.removeEventListener("unhandledrejection", onUnhandled);
    URL.revokeObjectURL(modUrl);
  }
};
`;

async function runFallbackDirectImport(
  jsCode: string,
  timeoutMs: number,
  entry?: string
): Promise<SandboxRunResult> {
  const stdout: string[] = [];
  const origLog = console.log;
  const origInfo = console.info;
  const origWarn = console.warn;
  const g = globalThis as Record<string, unknown>;
  const origPrint = g.__exp_print;

  console.log = (...args: unknown[]) => {
    stdout.push(args.map(formatSandboxValue).join(" ") + "\n");
  };
  console.info = console.log;
  console.warn = console.log;
  g.__exp_print = (val: unknown) => {
    const s = formatSandboxValue(val);
    stdout.push(s.endsWith("\n") ? s : s + "\n");
  };

  const modBlob = new Blob([jsCode], { type: "text/javascript" });
  const modUrl = URL.createObjectURL(modBlob);
  const t0 = performance.now();

  try {
    const runPromise = (async () => {
      const mod = (await import(/* @vite-ignore */ modUrl)) as Record<string, unknown>;
      const candidate =
        (entry && typeof mod[entry] === "function" ? mod[entry] : null) ??
        (typeof mod.__exp_main === "function" ? mod.__exp_main : null) ??
        (typeof mod.main === "function" ? mod.main : null) ??
        (typeof mod.default === "function" ? mod.default : null);

      let ret: unknown = undefined;
      if (typeof candidate === "function") {
        const r = (candidate as () => unknown)();
        ret =
          r && (typeof r === "object" || typeof r === "function") && "then" in r
            ? await (r as Promise<unknown>)
            : r;
      }
      return ret;
    })();

    let timeoutHandle: number | undefined;
    const timeoutPromise = new Promise<never>((_, reject) => {
      timeoutHandle = window.setTimeout(() => {
        reject({ __sandboxTimeout: true });
      }, timeoutMs);
    });

    try {
      const ret = await Promise.race([runPromise, timeoutPromise]);
      const durationMs = performance.now() - t0;
      if (ret && typeof ret === "object" && (ret as Record<string, unknown>).$ok === false) {
        return {
          ok: false,
          stdout: stdout.join(""),
          returnValue: null,
          error: formatSandboxError(ret),
          durationMs,
          timedOut: false,
        };
      }
      return {
        ok: true,
        stdout: stdout.join(""),
        returnValue: ret === undefined ? null : formatSandboxValue(ret),
        error: null,
        durationMs,
        timedOut: false,
      };
    } catch (err) {
      const durationMs = performance.now() - t0;
      if (err && typeof err === "object" && "__sandboxTimeout" in err) {
        return {
          ok: false,
          stdout: stdout.join(""),
          returnValue: null,
          error: `Execution timed out after ${timeoutMs} ms`,
          durationMs: timeoutMs,
          timedOut: true,
        };
      }
      return {
        ok: false,
        stdout: stdout.join(""),
        returnValue: null,
        error: formatSandboxError(err),
        durationMs,
        timedOut: false,
      };
    } finally {
      if (timeoutHandle !== undefined) window.clearTimeout(timeoutHandle);
    }
  } finally {
    console.log = origLog;
    console.info = origInfo;
    console.warn = origWarn;
    if (origPrint === undefined) delete g.__exp_print;
    else g.__exp_print = origPrint;
    URL.revokeObjectURL(modUrl);
  }
}

/**
 * Executes compiled ES2022+ Exp JavaScript inside an isolated Blob Web Worker
 * (falling back cleanly to sandboxed dynamic `import(blobUrl)` if Workers are unavailable).
 * Enforces a hard execution timeout so infinite loops never freeze the browser tab.
 */
export function runCompiledJsInSandbox(
  jsCode: string,
  options: { timeoutMs?: number; entry?: string } = {}
): Promise<SandboxRunResult> {
  const { timeoutMs = 3000, entry } = options;

  if (typeof window === "undefined") {
    return Promise.resolve({
      ok: false,
      stdout: "",
      returnValue: null,
      error: "Execution sandbox is only available in the browser.",
      durationMs: 0,
      timedOut: false,
    });
  }

  if (typeof Worker === "undefined") {
    return runFallbackDirectImport(jsCode, timeoutMs, entry);
  }

  return new Promise((resolve) => {
    let worker: Worker;
    const workerBlob = new Blob([WORKER_BOOTSTRAP], { type: "text/javascript" });
    const workerUrl = URL.createObjectURL(workerBlob);

    try {
      worker = new Worker(workerUrl, { type: "module" });
    } catch {
      URL.revokeObjectURL(workerUrl);
      void runFallbackDirectImport(jsCode, timeoutMs, entry).then(resolve);
      return;
    }

    let settled = false;
    const streamedStdout: string[] = [];

    const cleanup = () => {
      worker.terminate();
      URL.revokeObjectURL(workerUrl);
    };

    const timer = window.setTimeout(() => {
      if (settled) return;
      settled = true;
      cleanup();
      resolve({
        ok: false,
        stdout: streamedStdout.join(""),
        returnValue: null,
        error: `Execution timed out after ${timeoutMs} ms`,
        durationMs: timeoutMs,
        timedOut: true,
      });
    }, timeoutMs);

    worker.onmessage = (ev: MessageEvent) => {
      const data = ev.data as
        | { type: "stdout"; chunk: string }
        | {
            type: "done";
            ok: boolean;
            stdout: string;
            returnValue: string | null;
            error: string | null;
            durationMs: number;
          };

      if (data?.type === "stdout") {
        streamedStdout.push(data.chunk);
        return;
      }

      if (settled) return;
      settled = true;
      window.clearTimeout(timer);
      cleanup();
      resolve({
        ok: data.ok,
        stdout: data.stdout,
        returnValue: data.returnValue,
        error: data.error,
        durationMs: data.durationMs,
        timedOut: false,
      });
    };

    worker.onerror = (ev) => {
      if (settled) return;
      settled = true;
      window.clearTimeout(timer);
      cleanup();
      resolve({
        ok: false,
        stdout: streamedStdout.join(""),
        returnValue: null,
        error: ev.message || "Runtime error in Web Worker sandbox",
        durationMs: 0,
        timedOut: false,
      });
    };

    worker.postMessage({ jsCode, entry });
  });
}
