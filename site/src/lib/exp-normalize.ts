import type { ExpDiagnostic, ExpFixEdit, ExpInspectResult, ExpT0Result } from "./exp-types";

/**
 * Measure UTF-8 byte length in both Node and browser environments without requiring node:buffer.
 */
export function utf8ByteLength(str: string): number {
  if (!str) return 0;
  return new TextEncoder().encode(str).length;
}

/**
 * Strip internal temporary `//# sourceMappingURL=...` footers emitted during build-time
 * compilation so displayed JS tabs stay clean and self-contained.
 */
export function cleanEmittedJs(js: string): string {
  if (!js) return "";
  return js.replace(/\n?\/\/# sourceMappingURL=[^\n]*\s*$/, "").trim();
}

/**
 * Estimate JS runtime helper bytes when `stats.runtime_bytes` is not explicitly supplied.
 * Recognizes both pure Tier 0 output (0 B) and the compact `$...` runtime prelude emitted by
 * `src/js_backend`.
 */
export function estimateRuntimeBytes(js: string): number {
  return splitJsRuntimePrelude(js).preludeBytes;
}

/**
 * Split emitted ES2022+ JavaScript into its optional runtime prelude (`$defect`, `$add64`,
 * `$Opt`, `$fiber`, etc.) and the user module declarations so code viewers can collapse the
 * minified prelude by default while keeping exact byte counts transparent.
 */
export function splitJsRuntimePrelude(js: string): {
  prelude: string;
  preludeBytes: number;
  body: string;
} {
  if (!js) return { prelude: "", preludeBytes: 0, body: "" };

  const rtStart = js.indexOf("// --- Exp Runtime");
  if (rtStart >= 0) {
    const rtEnd = js.indexOf("// --- Module", rtStart);
    if (rtEnd > rtStart) {
      const prelude = js.slice(0, rtEnd).trimEnd();
      const body = js.slice(rtEnd).trimStart();
      return { prelude, preludeBytes: utf8ByteLength(prelude), body };
    }
  }

  const lines = js.split("\n");
  let splitIdx = 0;
  for (let i = 0; i < lines.length; i++) {
    const trimmed = lines[i].trim();
    if (!trimmed) {
      if (splitIdx === i) splitIdx = i + 1;
      continue;
    }
    if (
      /^(?:export\s+|import\s+|async\s+function\s+\$f\d+_|function\s+\$f\d+_|const\s+\$g\d+_|let\s+\$g\d+_)/.test(
        trimmed
      )
    ) {
      break;
    }
    if (
      /^(?:const\s+\$|let\s+\$|class\s+\$|function\s+\$(?!f\d+_|g\d+_)|async\s+function\s+\$(?!f\d+_)|(?:const|let|function|async\s+function)\s+__exp_)/.test(
        trimmed
      )
    ) {
      splitIdx = i + 1;
      continue;
    }
    break;
  }

  if (splitIdx === 0) {
    return { prelude: "", preludeBytes: 0, body: js };
  }

  const prelude = lines.slice(0, splitIdx).join("\n").trimEnd();
  const body = lines.slice(splitIdx).join("\n").trimStart();
  if (!body) {
    return { prelude: "", preludeBytes: 0, body: js };
  }
  return {
    prelude,
    preludeBytes: utf8ByteLength(prelude) + 1,
    body,
  };
}

/**
 * Elide the ~2,400-line embedded C99 runtime prelude for UI display so users immediately see
 * the compiled module functions, while keeping `stats.c_bytes` equal to the true full C99 size.
 */
export function formatC99Preview(fullC: string): string {
  if (!fullC) return "";
  const trimmed = fullC.trim();
  if (trimmed.length < 16_000) return trimmed;

  const markers = [
    "static const ExpCtorMeta exp_ctor_meta_tbl[]",
    "static ExpVal exp_fn_1(",
    "static void exp_init_globals(",
  ];
  for (const marker of markers) {
    const idx = trimmed.indexOf(marker);
    if (idx > 4000) {
      const prelude = trimmed.slice(0, idx);
      const preludeLines = prelude.split("\n").length;
      const preludeKb = (utf8ByteLength(prelude) / 1024).toFixed(1);
      return (
        `/* Exp standalone C99 runtime prelude elided (${preludeLines.toLocaleString("en-US")} lines, ${preludeKb} KB)\n` +
        ` * Emitted verbatim as a single self-contained translation unit by \`exp build --target=c\` */\n\n` +
        trimmed.slice(idx)
      );
    }
  }
  return trimmed;
}

interface RawEdit {
  start_byte?: number;
  end_byte?: number;
  start_bytes?: number;
  end_bytes?: number;
  line?: number;
  col?: number;
  end_line?: number;
  end_col?: number;
  replacement?: string;
  description?: string;
}

interface RawDiagnostic {
  code?: string;
  severity?: string;
  message?: string;
  line?: number;
  col?: number;
  utf16_col?: number;
  end_line?: number;
  end_col?: number;
  start_byte?: number;
  end_byte?: number;
  start_bytes?: number;
  end_bytes?: number;
  hint?: string;
  span?: {
    start_bytes?: number;
    end_bytes?: number;
    start_line?: number;
    start_col?: number;
    end_line?: number;
    end_col?: number;
  };
  edits?: RawEdit[];
  fixes?: RawEdit[];
}

function normalizeFixEdit(raw: RawEdit): ExpFixEdit {
  const startByte = raw.start_byte ?? raw.start_bytes;
  const endByte = raw.end_byte ?? raw.end_bytes;
  return {
    start_byte: startByte,
    end_byte: endByte,
    start_bytes: startByte,
    end_bytes: endByte,
    line: raw.line,
    col: raw.col,
    end_line: raw.end_line,
    end_col: raw.end_col,
    replacement: typeof raw.replacement === "string" ? raw.replacement : "",
    description: raw.description,
  };
}

/**
 * Normalize diagnostic payloads from `exp inspect`, `exp.wasm`, or `exp check --json`
 * into one consistent `ExpDiagnostic[]` representation.
 */
export function normalizeExpDiagnostics(rawList: unknown): ExpDiagnostic[] {
  if (!Array.isArray(rawList)) return [];
  return rawList.map((item) => {
    const d = (item ?? {}) as RawDiagnostic;
    const severity: ExpDiagnostic["severity"] =
      d.severity === "warning" || d.severity === "info" ? d.severity : "error";
    const startByte = d.start_byte ?? d.start_bytes ?? d.span?.start_bytes;
    const endByte = d.end_byte ?? d.end_bytes ?? d.span?.end_bytes;
    const rawEdits = Array.isArray(d.fixes)
      ? d.fixes
      : Array.isArray(d.edits)
        ? d.edits
        : [];
    const normalizedFixes = rawEdits.map(normalizeFixEdit);

    return {
      code: typeof d.code === "string" ? d.code : "E0000",
      severity,
      message: typeof d.message === "string" ? d.message : "Compiler diagnostic",
      line: typeof d.line === "number" ? d.line : d.span?.start_line ?? 1,
      col: typeof d.col === "number" ? d.col : d.span?.start_col ?? 1,
      utf16_col: typeof d.utf16_col === "number" ? d.utf16_col : undefined,
      end_line: d.end_line ?? d.span?.end_line,
      end_col: d.end_col ?? d.span?.end_col,
      start_byte: startByte,
      end_byte: endByte,
      start_bytes: startByte,
      end_bytes: endByte,
      hint: typeof d.hint === "string" ? d.hint : undefined,
      fixes: normalizedFixes.length > 0 ? normalizedFixes : undefined,
      edits: normalizedFixes.length > 0 ? normalizedFixes : undefined,
    };
  });
}

export function normalizeT0Result(raw: unknown): ExpT0Result | null {
  if (!raw || typeof raw !== "object") return null;
  const r = raw as Record<string, unknown>;
  const ok = Boolean(r.ok);
  const stdout = typeof r.stdout === "string" ? r.stdout : "";
  const value = typeof r.value === "string" ? r.value : "";
  const defect = typeof r.defect === "string" && r.defect.length > 0 ? r.defect : undefined;
  const errStr = typeof r.error === "string" && r.error.length > 0 ? r.error : undefined;
  const duration_ms = typeof r.duration_ms === "number" ? r.duration_ms : undefined;
  return {
    ok,
    stdout,
    value,
    defect,
    error: errStr ?? defect,
    duration_ms,
  };
}

export function normalizeInspectPayload(
  raw: Record<string, unknown>,
  source: string,
  sourceEngine: ExpInspectResult["sourceEngine"],
  elapsedMs: number
): ExpInspectResult {
  const tokens = Array.isArray(raw.tokens)
    ? (raw.tokens as ExpInspectResult["tokens"])
    : [];
  const hovers = Array.isArray(raw.hovers)
    ? (raw.hovers as ExpInspectResult["hovers"])
    : [];
  const diagnostics = normalizeExpDiagnostics(raw.diagnostics);
  const js = cleanEmittedJs(typeof raw.js === "string" ? raw.js : "");
  const dts = typeof raw.dts === "string" ? raw.dts.trim() : "";
  const fullC = typeof raw.c === "string" ? raw.c.trim() : "";
  const cPreview = formatC99Preview(fullC);
  const sig = typeof raw.sig === "string" ? raw.sig.trim() : "";
  const core_ir = typeof raw.core_ir === "string" ? raw.core_ir.trim() : "";
  const t0 = normalizeT0Result(raw.t0);
  const statsRaw = (raw.stats ?? {}) as Partial<ExpInspectResult["stats"]>;

  const runtimeBytes =
    typeof statsRaw.runtime_bytes === "number"
      ? statsRaw.runtime_bytes
      : estimateRuntimeBytes(js);

  return {
    source,
    sourceEngine,
    tokens,
    hovers,
    diagnostics,
    sig,
    js,
    dts,
    c: cPreview,
    core_ir,
    t0,
    stats: {
      compile_ms: typeof statsRaw.compile_ms === "number" ? statsRaw.compile_ms : elapsedMs,
      js_bytes: typeof statsRaw.js_bytes === "number" ? statsRaw.js_bytes : utf8ByteLength(js),
      dts_bytes: typeof statsRaw.dts_bytes === "number" ? statsRaw.dts_bytes : utf8ByteLength(dts),
      c_bytes: typeof statsRaw.c_bytes === "number" ? statsRaw.c_bytes : utf8ByteLength(fullC),
      runtime_bytes: runtimeBytes,
      runtime_helpers:
        typeof statsRaw.runtime_helpers === "number" ? statsRaw.runtime_helpers : undefined,
      tokens_lexed:
        typeof statsRaw.tokens_lexed === "number" ? statsRaw.tokens_lexed : undefined,
      ast_nodes: typeof statsRaw.ast_nodes === "number" ? statsRaw.ast_nodes : undefined,
      tier: typeof statsRaw.tier === "number" ? statsRaw.tier : runtimeBytes === 0 ? 0 : undefined,
      error_count:
        typeof statsRaw.error_count === "number"
          ? statsRaw.error_count
          : diagnostics.filter((d) => d.severity === "error").length,
      warning_count:
        typeof statsRaw.warning_count === "number"
          ? statsRaw.warning_count
          : diagnostics.filter((d) => d.severity === "warning").length,
    },
  };
}
