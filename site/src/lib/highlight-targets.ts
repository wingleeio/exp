import type { ExpDiagnostic, ExpHoverEntry, ExpTokenTuple } from "./exp-types";

export function escapeHtml(str: string): string {
  return str
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}

const EXP_KEYWORDS = new Set([
  "fn",
  "do",
  "end",
  "if",
  "then",
  "else",
  "match",
  "with",
  "type",
  "struct",
  "enum",
  "trait",
  "effect",
  "handler",
  "handle",
  "use",
  "for",
  "in",
  "while",
  "loop",
  "break",
  "continue",
  "return",
  "defer",
  "import",
  "export",
  "true",
  "false",
  "and",
  "or",
  "not",
  "distinct",
  "where",
]);

const KNOWN_EFFECTS = new Set([
  "Async",
  "Fail",
  "Spawn",
  "Users",
  "Cache",
  "Database",
  "Logger",
  "Posts",
  "Alerts",
  "Choose",
  "Console",
  "Clock",
  "Ledger",
  "Http",
  "Loop",
]);

const TOKEN_CLASS_MAP: Record<string, string> = {
  keyword: "tok-kw",
  kw: "tok-kw",
  kw_ctrl: "tok-kw",
  kw_op: "tok-kw",
  type: "tok-type",
  effect: "tok-effect",
  ctor: "tok-ctor",
  constructor: "tok-ctor",
  fn: "tok-fn",
  function: "tok-fn",
  method: "tok-fn",
  string: "tok-str",
  str: "tok-str",
  fmt_spec: "tok-attr",
  number: "tok-num",
  num: "tok-num",
  bool: "tok-num",
  comment: "tok-comment",
  doc: "tok-doc",
  attr: "tok-attr",
  attribute: "tok-attr",
  operator: "tok-op",
  op: "tok-op",
  prop: "tok-prop",
  field: "tok-prop",
  punct: "tok-punct",
  ident: "tok-ident",
  var: "tok-ident",
  param: "tok-ident",
  local: "tok-ident",
};

export function tokenKindToClass(kind: string): string {
  return TOKEN_CLASS_MAP[kind] ?? "tok-ident";
}

/**
 * Convert UTF-8 byte offsets (emitted by Odin `exp inspect`) safely into JS UTF-16 indices.
 * Pure ASCII fast path is O(1).
 */
export function makeByteToCharMapper(source: string): (byteOffset: number) => number {
  let isAscii = true;
  for (let i = 0; i < source.length; i++) {
    if (source.charCodeAt(i) > 0x7f) {
      isAscii = false;
      break;
    }
  }
  if (isAscii) {
    return (b: number) => Math.max(0, Math.min(source.length, b));
  }

  const encoder = new TextEncoder();
  const totalBytes = encoder.encode(source).length;
  const map = new Int32Array(totalBytes + 1);
  let bytePos = 0;
  for (let charIdx = 0; charIdx < source.length; ) {
    const cp = source.codePointAt(charIdx)!;
    const charLen = cp > 0xffff ? 2 : 1;
    const utf8Len = cp < 0x80 ? 1 : cp < 0x800 ? 2 : cp < 0x10000 ? 3 : 4;
    for (let k = 0; k < utf8Len && bytePos + k <= totalBytes; k++) {
      map[bytePos + k] = charIdx;
    }
    bytePos += utf8Len;
    charIdx += charLen;
  }
  map[totalBytes] = source.length;
  return (b: number) => map[Math.max(0, Math.min(totalBytes, b))] ?? source.length;
}

/**
 * Renders Exp source code with semantic token spans, interactive `data-h` hover ids,
 * and optional inline diagnostic squiggles.
 */
export function renderExpCodeHtml(
  source: string,
  tokens: ExpTokenTuple[],
  diagnostics: ExpDiagnostic[] = [],
  offsetsAreBytes = true
): string {
  if (!source) return "";
  const mapOffset = offsetsAreBytes
    ? makeByteToCharMapper(source)
    : (n: number) => Math.max(0, Math.min(source.length, n));

  // Precompute line starts for line/col diagnostics fallback
  const lineStarts: number[] = [0];
  for (let i = 0; i < source.length; i++) {
    if (source[i] === "\n") lineStarts.push(i + 1);
  }

  const diagRanges = diagnostics
    .map((d) => {
      const startByte = d.start_byte ?? d.start_bytes;
      const endByte = d.end_byte ?? d.end_bytes;
      if (startByte !== undefined && endByte !== undefined && endByte > startByte) {
        return {
          start: mapOffset(startByte),
          end: mapOffset(endByte),
          severity: d.severity,
        };
      }
      const lineIdx = Math.max(0, (d.line || 1) - 1);
      const base = lineStarts[lineIdx] ?? 0;
      const start = Math.min(source.length, base + Math.max(0, (d.col || 1) - 1));
      const endLineIdx = Math.max(lineIdx, (d.end_line ?? d.line ?? 1) - 1);
      const endBase = lineStarts[endLineIdx] ?? base;
      const rawEnd =
        d.end_col !== undefined
          ? endBase + Math.max(0, d.end_col - 1)
          : Math.min(source.length, start + 6);
      const end = Math.max(start + 1, Math.min(source.length, rawEnd));
      return { start, end, severity: d.severity };
    })
    .filter((r) => r.end > r.start);

  const sorted = [...tokens].sort((a, b) => a[0] - b[0]);
  const out: string[] = [];
  let cursor = 0;

  for (const [rawStart, rawEnd, kind, hoverId] of sorted) {
    const start = mapOffset(rawStart);
    const end = mapOffset(rawEnd);
    if (end <= start || start < cursor) continue;
    if (start > cursor) {
      out.push(escapeHtml(source.slice(cursor, start)));
    }
    const text = source.slice(start, end);
    const cls = tokenKindToClass(kind);
    const matchingDiag = diagRanges.find((d) => start < d.end && end > d.start);
    const diagCls = matchingDiag
      ? matchingDiag.severity === "warning"
        ? " exp-diag-warning"
        : " exp-diag-error"
      : "";
    const hoverAttr = hoverId >= 0 ? ` data-h="${hoverId}" tabindex="0"` : "";
    out.push(`<span class="${cls}${diagCls}"${hoverAttr}>${escapeHtml(text)}</span>`);
    cursor = end;
  }

  if (cursor < source.length) {
    out.push(escapeHtml(source.slice(cursor)));
  }

  return out.join("");
}

/**
 * Pure-TS Exp tokenizer + semantic hover extractor.
 * Used as a fast fallback when native `exp inspect` or `/exp.wasm` isn't available yet,
 * and seamlessly augmented with real `exp sig` signatures from `exp-release sig`.
 */
export function analyzeExpFallback(
  source: string,
  sigOutput = ""
): { tokens: ExpTokenTuple[]; hovers: ExpHoverEntry[] } {
  const hovers: ExpHoverEntry[] = [];
  const hoverByName = new Map<string, number>();

  const registerHover = (entry: ExpHoverEntry): number => {
    const existing = hoverByName.get(entry.name);
    if (existing !== undefined) {
      const prev = hovers[existing];
      if (!prev.signature && entry.signature) prev.signature = entry.signature;
      if (!prev.doc && entry.doc) prev.doc = entry.doc;
      if (prev.effects.length === 0 && entry.effects.length > 0) prev.effects = entry.effects;
      if (prev.errors.length === 0 && entry.errors.length > 0) prev.errors = entry.errors;
      return existing;
    }
    const id = hovers.length;
    hovers.push(entry);
    hoverByName.set(entry.name, id);
    return id;
  };

  // 1. Parse real `exp sig` lines into rich hover entries
  const parseEffectsAndErrors = (sig: string): { effects: string[]; errors: string[]; cap: string } => {
    const bangIdx = sig.indexOf("!");
    if (bangIdx === -1) return { effects: [], errors: [], cap: "Pure" };
    const rowStr = sig.slice(bangIdx + 1).replace(/^\s*\{|\}\s*$/g, "").trim();
    if (!rowStr) return { effects: [], errors: [], cap: "Pure" };
    const effects: string[] = [];
    const errors: string[] = [];
    // Split top-level commas respecting <> and []
    let depth = 0;
    let start = 0;
    const parts: string[] = [];
    for (let i = 0; i <= rowStr.length; i++) {
      const ch = rowStr[i];
      if (ch === "<" || ch === "[" || ch === "(" || ch === "{") depth++;
      else if (ch === ">" || ch === "]" || ch === ")" || ch === "}") depth--;
      else if ((ch === "," || i === rowStr.length) && depth === 0) {
        const piece = rowStr.slice(start, i).trim();
        if (piece) parts.push(piece);
        start = i + 1;
      }
    }
    for (const part of parts) {
      if (part.startsWith("Fail<")) {
        errors.push(part);
      } else {
        effects.push(part);
      }
    }
    const cap =
      effects.some((e) => e.includes("¹"))
        ? "Affine (E¹)"
        : effects.includes("Choose")
          ? "Scoped Control"
          : effects.includes("Async")
            ? "Root Control"
            : effects.length > 0 || errors.length > 0
              ? "Service"
              : "Pure";
    return { effects, errors, cap };
  };

  for (const rawLine of sigOutput.split("\n")) {
    const line = rawLine.trim();
    const m = /^fn\s+([A-Za-z_][A-Za-z0-9_.]*)\s*:\s*(.+)$/.exec(line);
    if (!m) continue;
    const [, name, typeStr] = m;
    const { effects, errors, cap } = parseEffectsAndErrors(typeStr);
    registerHover({
      name,
      kind: "fn",
      signature: line,
      type: typeStr,
      effects,
      errors,
      capability: cap,
      doc: "",
      def_line: 0,
    });
  }

  // 2. Scan declarations and doc comments in source
  const lines = source.split("\n");
  const declaredEffects = new Set<string>(KNOWN_EFFECTS);
  const declaredTypes = new Set<string>([
    "Int",
    "Float",
    "Bool",
    "String",
    "Unit",
    "Never",
    "Bytes",
    "List",
    "Vector",
    "Map",
    "Option",
    "Ref",
    "Handler",
    "Channel",
    "Semaphore",
    "Error",
  ]);
  const declaredCtors = new Set<string>(["Some", "None"]);

  let pendingDoc: string[] = [];
  for (let idx = 0; idx < lines.length; idx++) {
    const lineNo = idx + 1;
    const trimmed = lines[idx].trim();

    if (trimmed.startsWith("---")) {
      pendingDoc.push(trimmed.slice(3).trim());
      continue;
    }

    const docText = pendingDoc.join(" ");
    if (trimmed && !trimmed.startsWith("#")) {
      pendingDoc = [];
    }

    let m: RegExpExecArray | null;
    if ((m = /^(?:export\s+)?effect\s+([A-Z][A-Za-z0-9_]*)/.exec(trimmed))) {
      const name = m[1];
      declaredEffects.add(name);
      registerHover({
        name,
        kind: "effect",
        signature: `effect ${name}`,
        type: `Effect`,
        effects: [name],
        errors: [],
        capability: "Capability",
        doc: docText || `Lexically scoped algebraic effect ${name}.`,
        def_line: lineNo,
      });
    } else if ((m = /^(?:export\s+)?handler\s+([A-Z][A-Za-z0-9_]*)(\([^)]*\))?\s*:\s*([A-Z][A-Za-z0-9_<>,\s]*)/.exec(trimmed))) {
      const [, name, params = "", target] = m;
      declaredTypes.add(name);
      const isControl = source.slice(source.indexOf(trimmed)).includes("with resume");
      registerHover({
        name,
        kind: "handler",
        signature: `handler ${name}${params}: ${target.trim()}`,
        type: `Handler<${target.trim()}>`,
        effects: [target.trim()],
        errors: [],
        capability: isControl ? "Scoped Control" : "Service",
        doc: docText || `Tail-resumptive service handler implementing ${target.trim()}.`,
        def_line: lineNo,
      });
    } else if ((m = /^(?:export\s+)?(type|struct|enum|trait)\s+([A-Z][A-Za-z0-9_]*)(?:\s*=\s*(.+))?/.exec(trimmed))) {
      const [, kw, name, rhs] = m;
      declaredTypes.add(name);
      registerHover({
        name,
        kind: kw,
        signature: rhs ? `${kw} ${name} = ${rhs.trim()}` : `${kw} ${name}`,
        type: rhs ? rhs.trim() : name,
        effects: [],
        errors: [],
        capability: "Type",
        doc: docText || `Exp ${kw} ${name}.`,
        def_line: lineNo,
      });
    } else if ((m = /^(?:export\s+)?fn\s+([A-Za-z_][A-Za-z0-9_.]*)\s*\(([^)]*)\)(?:\s*->\s*([^!]+?))?(?:\s*!\s*(\{[^}]+\}))?\s*$/.exec(trimmed))) {
      const [, name, params, ret, effRow] = m;
      const sigStr = `fn ${name}(${params})${ret ? ` -> ${ret.trim()}` : ""}${effRow ? ` ! ${effRow.trim()}` : ""}`;
      const { effects, errors, cap } = parseEffectsAndErrors(effRow ? `! ${effRow}` : "");
      const existingId = hoverByName.get(name);
      if (existingId !== undefined) {
        if (!hovers[existingId].def_line) hovers[existingId].def_line = lineNo;
        if (docText && !hovers[existingId].doc) hovers[existingId].doc = docText;
      } else {
        registerHover({
          name,
          kind: "fn",
          signature: sigStr,
          type: `(${params}) -> ${ret ? ret.trim() : "inferred"}${effRow ? ` ! ${effRow.trim()}` : ""}`,
          effects,
          errors,
          capability: cap,
          doc: docText,
          def_line: lineNo,
        });
      }
    } else if ((m = /^([A-Z][A-Za-z0-9_]*)\s*(\([^)]*\))?$/.exec(trimmed))) {
      // Variant constructor inside a `type` block
      const [, ctorName, args = ""] = m;
      if (!EXP_KEYWORDS.has(ctorName)) {
        declaredCtors.add(ctorName);
        registerHover({
          name: ctorName,
          kind: "ctor",
          signature: `${ctorName}${args}`,
          type: args ? `Constructor${args}` : `Nullary Constructor`,
          effects: [],
          errors: [],
          capability: "Pure",
          doc: docText || `Algebraic data constructor ${ctorName}.`,
          def_line: lineNo,
        });
      }
    }
  }

  // Register helpful built-in prelude hovers so hovering Async, fail, print, Ref, Option feels alive
  const preludeHovers: ExpHoverEntry[] = [
    {
      name: "fail",
      kind: "fn",
      signature: "fn fail : (e) -> Never ! {Fail<e>}",
      type: "(e) -> Never ! {Fail<e>}",
      effects: [],
      errors: ["Fail<e>"],
      capability: "Scoped Control",
      doc: "Raises a typed error into the restrictable Fail<E> channel with zero Error stack allocation.",
      def_line: 0,
    },
    {
      name: "print",
      kind: "fn",
      signature: "fn print : (a) -> Unit where a: Show",
      type: "(a) -> Unit",
      effects: [],
      errors: [],
      capability: "Pure",
      doc: "Writes formatted output to stdout using the Show trait.",
      def_line: 0,
    },
    {
      name: "Async",
      kind: "effect",
      signature: "effect Async",
      type: "Root Control Effect",
      effects: ["Async"],
      errors: [],
      capability: "Root Control",
      doc: "Colorless structured concurrency effect: Async.scope, Async.all, Async.race, Async.retry, Async.timeout, Async.sleep.",
      def_line: 0,
    },
    {
      name: "Fail",
      kind: "effect",
      signature: "effect Fail<E>",
      type: "Restrictable Error Effect",
      effects: [],
      errors: ["Fail<E>"],
      capability: "Scoped Control",
      doc: "Built-in typed error channel tracking exact variant constructor sets with set subtraction on handling.",
      def_line: 0,
    },
    {
      name: "Ref",
      kind: "type",
      signature: "type Ref<T>",
      type: "Mutable Cell",
      effects: [],
      errors: [],
      capability: "Service",
      doc: "Explicit mutable reference cell for handler state and escaping closures.",
      def_line: 0,
    },
    {
      name: "Option",
      kind: "enum",
      signature: "enum Option<T> { Some(T) | None }",
      type: "Option<T>",
      effects: [],
      errors: [],
      capability: "Pure",
      doc: "Optional value; Option<T> record fields default to None automatically.",
      def_line: 0,
    },
    {
      name: "Some",
      kind: "ctor",
      signature: "Option.Some(value: T) -> Option<T>",
      type: "(T) -> Option<T>",
      effects: [],
      errors: [],
      capability: "Pure",
      doc: "Present branch of Option<T>.",
      def_line: 0,
    },
    {
      name: "None",
      kind: "ctor",
      signature: "Option.None : Option<T>",
      type: "Option<T>",
      effects: [],
      errors: [],
      capability: "Pure",
      doc: "Absent branch of Option<T>.",
      def_line: 0,
    },
    {
      name: "assertEq",
      kind: "fn",
      signature: "fn assertEq : (a, a) -> Unit where a: Eq + Show",
      type: "(a, a) -> Unit",
      effects: [],
      errors: [],
      capability: "Pure",
      doc: "Asserts structural equality; raises a defect on mismatch.",
      def_line: 0,
    },
  ];
  for (const p of preludeHovers) {
    if (!hoverByName.has(p.name)) registerHover(p);
  }

  // 3. Tokenize Exp source cleanly
  const tokens: ExpTokenTuple[] = [];
  const n = source.length;
  let i = 0;

  while (i < n) {
    const ch = source[i];

    // Whitespace
    if (ch === " " || ch === "\t" || ch === "\r" || ch === "\n") {
      i++;
      continue;
    }

    // Shebang at byte 0
    if (i === 0 && ch === "#" && source[1] === "!") {
      const start = i;
      while (i < n && source[i] !== "\n") i++;
      tokens.push([start, i, "comment", -1]);
      continue;
    }

    // Comments: --- doc or -- line comment
    if (ch === "-" && source[i + 1] === "-") {
      const start = i;
      const isDoc = source[i + 2] === "-";
      while (i < n && source[i] !== "\n") i++;
      tokens.push([start, i, isDoc ? "doc" : "comment", -1]);
      continue;
    }

    // Raw multi-line string '''...'''
    if (ch === "'" && source[i + 1] === "'" && source[i + 2] === "'") {
      const start = i;
      i += 3;
      while (i < n && !(source[i] === "'" && source[i + 1] === "'" && source[i + 2] === "'")) {
        i++;
      }
      if (i < n) i += 3;
      tokens.push([start, i, "string", -1]);
      continue;
    }

    // Double-quoted string with escapes
    if (ch === '"') {
      const start = i;
      i++;
      while (i < n && source[i] !== '"') {
        if (source[i] === "\\") i += 2;
        else i++;
      }
      if (i < n) i++;
      tokens.push([start, i, "string", -1]);
      continue;
    }

    // Attribute #name
    if (ch === "#" && /[A-Za-z_]/.test(source[i + 1] ?? "")) {
      const start = i;
      i++;
      while (i < n && /[A-Za-z0-9_]/.test(source[i])) i++;
      tokens.push([start, i, "attr", -1]);
      continue;
    }

    // Number literal
    if (/[0-9]/.test(ch)) {
      const start = i;
      if (ch === "0" && /[xXbBoO]/.test(source[i + 1] ?? "")) {
        i += 2;
        while (i < n && /[0-9a-fA-F_]/.test(source[i])) i++;
      } else {
        while (i < n && /[0-9_]/.test(source[i])) i++;
        if (source[i] === "." && /[0-9]/.test(source[i + 1] ?? "")) {
          i++;
          while (i < n && /[0-9_]/.test(source[i])) i++;
        }
        if ((source[i] === "e" || source[i] === "E") && /[0-9+-]/.test(source[i + 1] ?? "")) {
          i++;
          if (source[i] === "+" || source[i] === "-") i++;
          while (i < n && /[0-9_]/.test(source[i])) i++;
        }
      }
      tokens.push([start, i, "number", -1]);
      continue;
    }

    // Identifiers, keywords, types, effects, constructors, functions
    if (/[A-Za-z_]/.test(ch)) {
      const start = i;
      while (i < n && /[A-Za-z0-9_]/.test(source[i])) i++;
      const word = source.slice(start, i);
      const nextNonWs = source.slice(i).match(/^\s*(.)/)?.[1] ?? "";
      const prevChar = start > 0 ? source[start - 1] : "";

      let kind = "ident";
      if (EXP_KEYWORDS.has(word) && prevChar !== ".") {
        kind = "keyword";
      } else if (word === "value" || word === "self") {
        kind = "keyword";
      } else if (prevChar === ".") {
        kind = nextNonWs === "(" ? "fn" : "prop";
      } else if (/^[A-Z]/.test(word)) {
        if (declaredEffects.has(word)) kind = "effect";
        else if (declaredCtors.has(word)) kind = "ctor";
        else kind = declaredTypes.has(word) ? "type" : nextNonWs === "(" ? "ctor" : "type";
      } else if (nextNonWs === "(") {
        kind = "fn";
      }

      const hId = hoverByName.get(word) ?? -1;
      tokens.push([start, i, kind, hId]);
      continue;
    }

    // Multi-char operators
    const two = source.slice(i, i + 2);
    const three = source.slice(i, i + 3);
    if (three === "..." || three === "..=" || three === ">>>") {
      tokens.push([i, i + 3, "operator", -1]);
      i += 3;
      continue;
    }
    if (
      two === "->" ||
      two === "=>" ||
      two === "==" ||
      two === "!=" ||
      two === "<=" ||
      two === ">=" ||
      two === "++" ||
      two === ".." ||
      two === "+%" ||
      two === "-%" ||
      two === "*%" ||
      two === "<<" ||
      two === ">>"
    ) {
      tokens.push([i, i + 2, "operator", -1]);
      i += 2;
      continue;
    }

    if ("+-*/%!|&^~<>=".includes(ch)) {
      tokens.push([i, i + 1, "operator", -1]);
      i++;
      continue;
    }

    if ("()[]{},:.;".includes(ch)) {
      tokens.push([i, i + 1, "punct", -1]);
      i++;
      continue;
    }

    i++;
  }

  return { tokens, hovers };
}

// ===========================================================================
// Ultra-fast zero-Shiki target language highlighters (JS, DTS, C99, sig, IR)
// ===========================================================================

interface LangRules {
  keywords: Set<string>;
  types?: Set<string>;
  lineComment: string;
  blockComment?: boolean;
  backticks?: boolean;
  directives?: boolean;
}

const JS_RULES: LangRules = {
  keywords: new Set([
    "export",
    "import",
    "from",
    "function",
    "async",
    "await",
    "return",
    "const",
    "let",
    "var",
    "if",
    "else",
    "switch",
    "case",
    "default",
    "break",
    "continue",
    "for",
    "while",
    "do",
    "try",
    "catch",
    "finally",
    "throw",
    "new",
    "class",
    "extends",
    "typeof",
    "instanceof",
    "void",
    "yield",
    "of",
    "in",
    "true",
    "false",
    "null",
    "undefined",
  ]),
  types: new Set(["Promise", "Map", "Set", "BigInt", "Error", "Symbol", "Array", "Object", "Math", "Number", "String", "Boolean", "Effect", "Layer", "Context", "Data", "Option", "Schedule"]),
  lineComment: "//",
  blockComment: true,
  backticks: true,
};

const DTS_RULES: LangRules = {
  keywords: new Set([
    "export",
    "declare",
    "function",
    "type",
    "interface",
    "readonly",
    "const",
    "import",
    "from",
    "extends",
    "keyof",
    "typeof",
    "never",
    "unknown",
    "void",
    "true",
    "false",
    "null",
    "undefined",
  ]),
  types: new Set([
    "number",
    "string",
    "boolean",
    "bigint",
    "Promise",
    "ReadonlyArray",
    "ReadonlyMap",
    "ReadonlySet",
    "Record",
    "Map",
    "Uint8Array",
    "ExpResult",
    "ExpOption",
  ]),
  lineComment: "//",
  blockComment: true,
};

const C99_RULES: LangRules = {
  keywords: new Set([
    "static",
    "inline",
    "const",
    "struct",
    "union",
    "enum",
    "typedef",
    "return",
    "if",
    "else",
    "switch",
    "case",
    "default",
    "break",
    "continue",
    "for",
    "while",
    "do",
    "goto",
    "sizeof",
    "void",
    "true",
    "false",
    "NULL",
  ]),
  types: new Set([
    "int",
    "double",
    "float",
    "char",
    "bool",
    "int64_t",
    "uint64_t",
    "int32_t",
    "uint32_t",
    "uint8_t",
    "size_t",
    "ExpVal",
    "ExpStr",
    "ExpList",
    "ExpResult",
  ]),
  lineComment: "//",
  blockComment: true,
  directives: true,
};

const IR_RULES: LangRules = {
  keywords: new Set([
    "module",
    "fn",
    "pure",
    "tier",
    "effect",
    "handler",
    "handle",
    "perform",
    "cap",
    "let",
    "var",
    "match",
    "case",
    "if",
    "else",
    "loop",
    "for",
    "while",
    "break",
    "continue",
    "return",
    "defer",
    "drop",
    "move",
    "lend",
    "tail",
    "service",
    "control",
    "sync",
    "async",
    "extern",
  ]),
  types: new Set(["Int", "Float", "Bool", "String", "Unit", "Never", "List", "Option", "Fail", "Async"]),
  lineComment: "--",
  blockComment: false,
};

function highlightWithRules(code: string, rules: LangRules): string {
  const out: string[] = [];
  const n = code.length;
  let i = 0;
  let plainStart = 0;

  const flushPlain = (end: number) => {
    if (end > plainStart) {
      out.push(escapeHtml(code.slice(plainStart, end)));
    }
  };

  const pushTok = (start: number, end: number, cls: string) => {
    flushPlain(start);
    out.push(`<span class="${cls}">${escapeHtml(code.slice(start, end))}</span>`);
    plainStart = end;
  };

  while (i < n) {
    const ch = code[i];

    // Preprocessor directive (#include, #define, etc.)
    if (rules.directives && ch === "#" && (i === 0 || code[i - 1] === "\n")) {
      const start = i;
      while (i < n && code[i] !== "\n") i++;
      pushTok(start, i, "tok-attr");
      continue;
    }

    // Line comment
    if (rules.lineComment && code.startsWith(rules.lineComment, i)) {
      const start = i;
      while (i < n && code[i] !== "\n") i++;
      pushTok(start, i, "tok-comment");
      continue;
    }

    // Block comment
    if (rules.blockComment && ch === "/" && code[i + 1] === "*") {
      const start = i;
      i += 2;
      while (i < n && !(code[i] === "*" && code[i + 1] === "/")) i++;
      if (i < n) i += 2;
      pushTok(start, i, "tok-comment");
      continue;
    }

    // Strings
    if (ch === '"' || ch === "'" || (rules.backticks && ch === "`")) {
      const quote = ch;
      const start = i;
      i++;
      while (i < n && code[i] !== quote) {
        if (code[i] === "\\") i += 2;
        else i++;
      }
      if (i < n) i++;
      pushTok(start, i, "tok-str");
      continue;
    }

    // Numbers
    if (/[0-9]/.test(ch) && (i === 0 || !/[A-Za-z0-9_$]/.test(code[i - 1]))) {
      const start = i;
      if (ch === "0" && /[xXbBoO]/.test(code[i + 1] ?? "")) {
        i += 2;
        while (i < n && /[0-9a-fA-F_n]/.test(code[i])) i++;
      } else {
        while (i < n && /[0-9_]/.test(code[i])) i++;
        if (code[i] === "." && /[0-9]/.test(code[i + 1] ?? "")) {
          i++;
          while (i < n && /[0-9_]/.test(code[i])) i++;
        }
        if (code[i] === "n" || code[i] === "L" || code[i] === "u") i++;
      }
      pushTok(start, i, "tok-num");
      continue;
    }

    // Words
    if (/[A-Za-z_$]/.test(ch)) {
      const start = i;
      while (i < n && /[A-Za-z0-9_$]/.test(code[i])) i++;
      const word = code.slice(start, i);
      const nextCh = code[i] ?? "";
      const prevCh = start > 0 ? code[start - 1] : "";

      if (rules.keywords.has(word) && prevCh !== ".") {
        pushTok(start, i, "tok-kw");
      } else if (rules.types?.has(word)) {
        pushTok(start, i, "tok-type");
      } else if (/^[A-Z]/.test(word) && !/^[A-Z0-9_]+$/.test(word)) {
        pushTok(start, i, "tok-type");
      } else if (nextCh === "(") {
        pushTok(start, i, "tok-fn");
      }
      continue;
    }

    i++;
  }

  flushPlain(n);
  return out.join("");
}

export function highlightJs(code: string): string {
  return highlightWithRules(code, JS_RULES);
}

export function highlightDts(code: string): string {
  return highlightWithRules(code, DTS_RULES);
}

export function highlightC(code: string): string {
  return highlightWithRules(code, C99_RULES);
}

export function highlightCoreIr(code: string): string {
  return highlightWithRules(code, IR_RULES);
}

export function highlightSig(code: string): string {
  const { tokens } = analyzeExpFallback(code);
  return renderExpCodeHtml(code, tokens, [], false);
}

export function highlightShell(code: string): string {
  return code
    .split("\n")
    .map((line) => {
      const trimmed = line.trimStart();
      if (trimmed.startsWith("#")) {
        return `<span class="tok-comment">${escapeHtml(line)}</span>`;
      }
      const m = /^(\s*)(\$\s+)?(exp|pnpm|npm|bun|node|odin|tsc|git|curl)\b(.*)$/.exec(line);
      if (m) {
        const [, indent, prompt = "", cmd, rest] = m;
        const coloredRest = escapeHtml(rest)
          .replace(/(--?[a-zA-Z0-9_-]+(?:=[^\s]+)?)/g, '<span class="tok-attr">$1</span>')
          .replace(/(&quot;[^&]*&quot;)/g, '<span class="tok-str">$1</span>');
        return `${escapeHtml(indent)}${prompt ? `<span class="tok-punct">${escapeHtml(prompt)}</span>` : ""}<span class="tok-kw">${escapeHtml(cmd)}</span>${coloredRest}`;
      }
      return escapeHtml(line);
    })
    .join("\n");
}
