#!/usr/bin/env node
// Zero-dependency WebAssembly (.wasm) -> Exp typed zero-overhead binding generator.
// Inspects a compiled .wasm binary (Rust, C, C++, Zig, AssemblyScript, etc.),
// parses its Type, Import, Function, and Export sections (cross-checked against
// WebAssembly.Module.exports), and emits a strongly-typed .exp module with
// zero-overhead #extern bindings plus buffer and streaming instantiation helpers.
//
// Usage:
//   node tools/wasm_to_exp.mjs <path/to/module.wasm> [--name Prefix] [--out path/to/out.exp]

import fs from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";

const EXP_KEYWORDS = new Set([
  "fn", "do", "end", "if", "then", "else", "match", "with", "type", "struct",
  "enum", "trait", "effect", "handler", "handle", "use", "for", "in", "while",
  "loop", "break", "continue", "return", "defer", "import", "export", "true",
  "false", "and", "or", "not", "self", "mut", "distinct", "where", "test",
]);

function parseArgs(argv) {
  const args = { input: null, name: null, out: null };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === "--name" && i + 1 < argv.length) {
      args.name = argv[++i];
    } else if (a === "--out" && i + 1 < argv.length) {
      args.out = argv[++i];
    } else if (!a.startsWith("-") && !args.input) {
      args.input = a;
    } else {
      throw new Error(`Unknown or incomplete argument: ${a}`);
    }
  }
  if (!args.input) {
    throw new Error("Usage: node tools/wasm_to_exp.mjs <module.wasm> [--name Prefix] [--out out.exp]");
  }
  return args;
}

function toPascalCase(raw) {
  const cleaned = raw.replace(/[^A-Za-z0-9]+/g, " ").trim();
  const parts = cleaned.split(/\s+/).filter(Boolean);
  let out = parts.map((p) => p[0].toUpperCase() + p.slice(1)).join("");
  if (!out || !/^[A-Z]/.test(out)) out = "Wasm" + out;
  return out;
}

function sanitizeMethodName(raw, used) {
  let name = raw.replace(/[^A-Za-z0-9_]/g, "_");
  if (!name || !/^[A-Za-z_]/.test(name)) name = "fn_" + name;
  if (/^[A-Z]/.test(name)) name = name[0].toLowerCase() + name.slice(1);
  if (EXP_KEYWORDS.has(name)) name = name + "_";
  while (used.has(name)) name += "_";
  used.add(name);
  return name;
}

class BinaryReader {
  constructor(bytes) {
    this.bytes = bytes;
    this.pos = 0;
  }
  u8() {
    if (this.pos >= this.bytes.length) throw new Error("Unexpected EOF reading u8");
    return this.bytes[this.pos++];
  }
  u32() {
    let result = 0;
    let shift = 0;
    while (true) {
      const b = this.u8();
      result |= (b & 0x7f) << shift;
      if ((b & 0x80) === 0) return result >>> 0;
      shift += 7;
      if (shift > 35) throw new Error("LEB128 u32 overflow");
    }
  }
  s32() {
    let result = 0;
    let shift = 0;
    let b;
    do {
      b = this.u8();
      result |= (b & 0x7f) << shift;
      shift += 7;
    } while ((b & 0x80) !== 0 && shift < 35);
    if (shift < 32 && (b & 0x40) !== 0) result |= ~0 << shift;
    return result;
  }
  str() {
    const len = this.u32();
    const slice = this.bytes.subarray(this.pos, this.pos + len);
    this.pos += len;
    return new TextDecoder("utf-8").decode(slice);
  }
  skip(n) {
    this.pos += n;
  }
  readValType() {
    const b = this.u8();
    switch (b) {
      case 0x7f: return "i32";
      case 0x7e: return "i64";
      case 0x7d: return "f32";
      case 0x7c: return "f64";
      case 0x7b: return "v128";
      case 0x70: return "funcref";
      case 0x6f: return "externref";
      case 0x63:
      case 0x64:
        // Typed heap reference (ref null ht / ref ht)
        this.s32();
        return "externref";
      default:
        return "any";
    }
  }
  readLimits() {
    const flags = this.u8();
    this.u32(); // min
    if ((flags & 0x01) !== 0) this.u32(); // max
  }
}

function parseWasmModule(bytes) {
  if (
    bytes.length < 8 ||
    bytes[0] !== 0x00 ||
    bytes[1] !== 0x61 ||
    bytes[2] !== 0x73 ||
    bytes[3] !== 0x6d
  ) {
    throw new Error("Input is not a valid WebAssembly binary (missing \\0asm magic)");
  }

  // Cross-validate with the JS engine's native WebAssembly validator/compiler
  const compiled = new WebAssembly.Module(bytes);
  const nativeExports = WebAssembly.Module.exports(compiled);
  const nativeImports = WebAssembly.Module.imports(compiled);

  const r = new BinaryReader(bytes);
  r.skip(8); // magic + version

  const types = []; // Array<{ params: string[], results: string[] } | null>
  const funcTypeIndices = []; // indexed by full function index space (imports first, then defined)
  const exportsList = [];

  while (r.pos < bytes.length) {
    const secId = r.u8();
    const secSize = r.u32();
    const secEnd = r.pos + secSize;

    if (secId === 1) {
      // Type section
      const count = r.u32();
      for (let i = 0; i < count; i++) {
        const form = r.u8();
        if (form === 0x60) {
          const pc = r.u32();
          const params = [];
          for (let j = 0; j < pc; j++) params.push(r.readValType());
          const rc = r.u32();
          const results = [];
          for (let j = 0; j < rc; j++) results.push(r.readValType());
          types.push({ params, results });
        } else {
          // Non-func GC/rec type: skip remainder of type section gracefully
          types.push(null);
          r.pos = secEnd;
          break;
        }
      }
    } else if (secId === 2) {
      // Import section
      const count = r.u32();
      for (let i = 0; i < count; i++) {
        r.str(); // module
        r.str(); // name
        const kind = r.u8();
        if (kind === 0x00) {
          funcTypeIndices.push(r.u32());
        } else if (kind === 0x01) {
          r.readValType();
          r.readLimits();
        } else if (kind === 0x02) {
          r.readLimits();
        } else if (kind === 0x03) {
          r.readValType();
          r.u8(); // mutability
        } else if (kind === 0x04) {
          r.u8(); // attribute
          r.u32(); // type idx
        } else {
          r.pos = secEnd;
          break;
        }
      }
    } else if (secId === 3) {
      // Function section
      const count = r.u32();
      for (let i = 0; i < count; i++) {
        funcTypeIndices.push(r.u32());
      }
    } else if (secId === 7) {
      // Export section
      const count = r.u32();
      for (let i = 0; i < count; i++) {
        const name = r.str();
        const kind = r.u8();
        const index = r.u32();
        exportsList.push({ name, kind, index });
      }
    }

    r.pos = secEnd;
  }

  return { types, funcTypeIndices, exportsList, nativeExports, nativeImports };
}

function mapWasmValType(vt) {
  switch (vt) {
    case "i32":
      return { expType: "Int", intRange: "i32" };
    case "f32":
    case "f64":
      return { expType: "Float", intRange: null };
    case "i64":
      // WebAssembly JS API bridges i64 <-> JS BigInt
      return { expType: "collections.JsAny", intRange: null };
    default:
      return { expType: "collections.JsAny", intRange: null };
  }
}

export function generateExpBindings(bytes, { prefix, sourceLabel }) {
  const { types, funcTypeIndices, exportsList, nativeExports, nativeImports } =
    parseWasmModule(bytes);

  const exportTypeName = `${prefix}Exports`;
  const lines = [
    `-- Auto-generated by tools/wasm_to_exp.mjs from ${sourceLabel}`,
    `-- Zero-overhead typed WebAssembly bindings (${nativeExports.length} exports, ${nativeImports.length} imports)`,
    ``,
    `import collections = "web/collections"`,
    `import binary = "web/binary"`,
    `import network = "web/network"`,
    ``,
  ];

  if (nativeImports.length > 0) {
    lines.push(`-- Module imports required by this Wasm binary:`);
    for (const imp of nativeImports) {
      lines.push(`--   ${imp.module}.${imp.name} (${imp.kind})`);
    }
    lines.push(``);
  }

  lines.push(`#extern(js, type: "WebAssembly.Exports", extends: collections.JsObject)`);
  lines.push(`export type ${exportTypeName}`);
  lines.push(``);

  const usedMethods = new Set();
  for (const exp of exportsList) {
    const safeName = sanitizeMethodName(exp.name, usedMethods);
    if (exp.kind === 0x00) {
      // Function export
      const typeIdx = funcTypeIndices[exp.index];
      const sig = typeIdx !== undefined ? types[typeIdx] : null;
      if (sig) {
        const params = ["self"];
        for (let i = 0; i < sig.params.length; i++) {
          const m = mapWasmValType(sig.params[i]);
          params.push(`p${i}: ${m.expType}`);
        }
        let retPart = "";
        let rangeAttr = "";
        if (sig.results.length === 1) {
          const rm = mapWasmValType(sig.results[0]);
          retPart = ` -> ${rm.expType}`;
          if (rm.intRange) rangeAttr = `, range: "${rm.intRange}"`;
        } else if (sig.results.length > 1) {
          retPart = ` -> collections.MutArray<collections.JsAny>`;
        }
        lines.push(`#extern(js, method: "${exp.name}", raw: true${rangeAttr})`);
        lines.push(`export fn ${exportTypeName}.${safeName}(${params.join(", ")})${retPart}`);
        lines.push(`end`);
        lines.push(``);
      } else {
        lines.push(`#extern(js, get: "${exp.name}", raw: true)`);
        lines.push(`export fn ${exportTypeName}.${safeName}(self) -> collections.JsAny`);
        lines.push(`end`);
        lines.push(``);
      }
    } else if (exp.kind === 0x01) {
      lines.push(`#extern(js, get: "${exp.name}", raw: true)`);
      lines.push(`export fn ${exportTypeName}.${safeName}(self) -> binary.Table`);
      lines.push(`end`);
      lines.push(``);
    } else if (exp.kind === 0x02) {
      lines.push(`#extern(js, get: "${exp.name}", raw: true)`);
      lines.push(`export fn ${exportTypeName}.${safeName}(self) -> binary.Memory`);
      lines.push(`end`);
      lines.push(``);
    } else if (exp.kind === 0x03) {
      lines.push(`#extern(js, get: "${exp.name}", raw: true)`);
      lines.push(`export fn ${exportTypeName}.${safeName}(self) -> binary.Global`);
      lines.push(`end`);
      lines.push(``);
    } else if (exp.kind === 0x04) {
      lines.push(`#extern(js, get: "${exp.name}", raw: true)`);
      lines.push(`export fn ${exportTypeName}.${safeName}(self) -> binary.Tag`);
      lines.push(`end`);
      lines.push(``);
    }
  }

  lines.push(`-- Typed instantiation helpers (buffer & streaming)`);
  lines.push(`export fn fromInstance(inst: binary.Instance) -> ${exportTypeName}`);
  lines.push(`    inst.exportsAs()`);
  lines.push(`end`);
  lines.push(``);
  lines.push(`export fn instantiate${prefix}(bytes: Union2<binary.ArrayBuffer, binary.ArrayBufferView>) -> ${exportTypeName} ! {Async}`);
  lines.push(`    src = binary.wasmInstantiate(bytes)`);
  lines.push(`    src.instance.exportsAs()`);
  lines.push(`end`);
  lines.push(``);
  lines.push(`export fn instantiate${prefix}With(bytes: Union2<binary.ArrayBuffer, binary.ArrayBufferView>, imports: collections.JsObject) -> ${exportTypeName} ! {Async}`);
  lines.push(`    src = binary.wasmInstantiateWith(bytes, imports)`);
  lines.push(`    src.instance.exportsAs()`);
  lines.push(`end`);
  lines.push(``);
  lines.push(`export fn instantiate${prefix}Streaming(response: network.Response) -> ${exportTypeName} ! {Async}`);
  lines.push(`    src = network.wasmInstantiateStreaming(response)`);
  lines.push(`    src.instance.exportsAs()`);
  lines.push(`end`);
  lines.push(``);
  lines.push(`export fn instantiate${prefix}StreamingWith(response: network.Response, imports: collections.JsObject) -> ${exportTypeName} ! {Async}`);
  lines.push(`    src = network.wasmInstantiateStreamingWith(response, imports)`);
  lines.push(`    src.instance.exportsAs()`);
  lines.push(`end`);

  return lines.join("\n") + "\n";
}

if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
  const args = parseArgs(process.argv.slice(2));
  const bytes = fs.readFileSync(args.input);
  const prefix = args.name ? toPascalCase(args.name) : toPascalCase(path.basename(args.input, ".wasm"));
  const code = generateExpBindings(bytes, {
    prefix,
    sourceLabel: path.basename(args.input),
  });
  if (args.out) {
    fs.mkdirSync(path.dirname(path.resolve(args.out)), { recursive: true });
    fs.writeFileSync(args.out, code, "utf8");
    console.log(`Generated ${args.out} (${prefix}Exports)`);
  } else {
    process.stdout.write(code);
  }
}
