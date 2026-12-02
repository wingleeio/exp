export type ExpTokenKind =
  | "keyword"
  | "kw"
  | "kw_ctrl"
  | "kw_op"
  | "type"
  | "effect"
  | "ctor"
  | "fn"
  | "method"
  | "string"
  | "str"
  | "fmt_spec"
  | "number"
  | "num"
  | "bool"
  | "comment"
  | "doc"
  | "attr"
  | "operator"
  | "op"
  | "prop"
  | "field"
  | "punct"
  | "ident"
  | "var"
  | "param"
  | "local";

/** [startOffset, endOffset, kind, hoverId (-1 if none)] */
export type ExpTokenTuple = [number, number, string, number];

export interface ExpHoverEntry {
  name: string;
  kind: string;
  signature: string;
  type: string;
  effects: string[];
  errors: string[];
  capability: string;
  doc: string;
  def_line: number;
}

export interface ExpFixEdit {
  start_byte?: number;
  end_byte?: number;
  start_bytes?: number;
  end_bytes?: number;
  line?: number;
  col?: number;
  end_line?: number;
  end_col?: number;
  replacement: string;
  description?: string;
}

export interface ExpDiagnostic {
  code: string;
  severity: "error" | "warning" | "info";
  message: string;
  line: number;
  col: number;
  utf16_col?: number;
  end_line?: number;
  end_col?: number;
  start_byte?: number;
  end_byte?: number;
  start_bytes?: number;
  end_bytes?: number;
  hint?: string;
  fixes?: ExpFixEdit[];
  edits?: ExpFixEdit[];
}

export interface ExpT0Result {
  ok: boolean;
  stdout: string;
  value: string;
  defect?: string;
  error?: string;
  duration_ms?: number;
}

export interface ExpStats {
  compile_ms: number;
  js_bytes: number;
  dts_bytes: number;
  c_bytes: number;
  runtime_bytes: number;
  runtime_helpers?: number;
  tokens_lexed?: number;
  ast_nodes?: number;
  tier?: number;
  error_count: number;
  warning_count: number;
}

export interface ExpInspectResult {
  source: string;
  sourceEngine: "native-inspect" | "native-cli" | "wasm" | "fallback";
  tokens: ExpTokenTuple[];
  hovers: ExpHoverEntry[];
  diagnostics: ExpDiagnostic[];
  sig: string;
  js: string;
  dts: string;
  c: string;
  core_ir: string;
  t0: ExpT0Result | null;
  stats: ExpStats;
}
