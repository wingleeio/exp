#!/usr/bin/env node
// TypeScript .d.ts -> Exp zero-overhead FFI binding generator.
// Uses the pinned TypeScript Compiler API (web/toolchain/node_modules/typescript)
// to emit strongly typed #extern(js, ...) Exp declarations for third-party JS/TS packages.
//
// Usage:
//   node tools/dts_to_exp.mjs <input.d.ts> --module <pkg-specifier> [--out <output.exp>] [--web-prefix <path>]

import fs from "node:fs";
import path from "node:path";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, "..");
const require = createRequire(import.meta.url);
const ts = require(path.join(REPO_ROOT, "web", "toolchain", "node_modules", "typescript"));

const EXP_KEYWORDS = new Set([
  "fn", "do", "end", "if", "then", "else", "match", "with", "type", "struct",
  "enum", "trait", "effect", "handler", "handle", "use", "for", "in", "while",
  "loop", "break", "continue", "return", "defer", "import", "export", "true",
  "false", "and", "or", "not", "self", "mut", "distinct", "where", "test",
]);

const EXP_PRELUDE_FNS = new Set([
  "print", "show", "panic", "assert", "assertEq", "test", "fail", "escape",
  "refEq", "collections",
]);

const EXP_BUILTINS = new Set([
  // Primitive & container builtins
  "Unit", "Never", "Bool", "Int", "Float", "String", "Bytes", "Range",
  "Option", "Result", "List", "Vector", "Map", "Set", "Ref",
  "Handler", "Error", "Row",
  // Concurrency & interop builtins
  "Fiber", "FiberStatus", "Channel", "Semaphore", "AbortSignal",
  "Union2", "Union3", "Union4",
  // Builtin constructors
  "Some", "None", "Ok", "Err", "Running", "Completed", "Cancelled", "Failed",
  // Builtin effects
  "Fail", "Async", "Escape", "Spawn",
  // Builtin abilities/traits
  "Show", "Eq", "Ord", "Add", "Sub", "Mul", "Div", "Rem", "Neg",
]);

function parseArgs(argv) {
  const opts = {
    input: null,
    moduleSpec: null,
    outPath: null,
    webPrefix: "web",
  };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === "--module" && i + 1 < argv.length) {
      opts.moduleSpec = argv[++i];
    } else if ((a === "--out" || a === "-o") && i + 1 < argv.length) {
      opts.outPath = argv[++i];
    } else if (a === "--web-prefix" && i + 1 < argv.length) {
      opts.webPrefix = argv[++i];
    } else if (!a.startsWith("-") && !opts.input) {
      opts.input = a;
    }
  }
  return opts;
}

function quoteExpStr(str) {
  return (
    '"' +
    String(str)
      .replace(/\\/g, "\\\\")
      .replace(/"/g, '\\"')
      .replace(/\{/g, "\\{")
      .replace(/\n/g, "\\n")
      .replace(/\r/g, "\\r")
      .replace(/\t/g, "\\t") +
    '"'
  );
}

function escapeIdent(name) {
  if (!name || typeof name !== "string") return "arg";
  let clean = name.replace(/[^A-Za-z0-9_]/g, "_");
  if (!clean) clean = "arg";
  if (/^[0-9]/.test(clean)) clean = "_" + clean;
  if (clean === "_") clean = name === "$" ? "dollar" : "_arg";
  if (/^[A-Z0-9_]+$/.test(clean) && /[A-Z]/.test(clean)) clean = clean.toLowerCase();
  else if (/^[A-Z]/.test(clean)) clean = clean[0].toLowerCase() + clean.slice(1);
  if (EXP_KEYWORDS.has(clean) || clean === "collections") clean = clean + "_";
  return clean;
}

function escapeParamIdent(name) {
  let clean = escapeIdent(name);
  // Exp treats local/parameter bindings starting with `_` as ignored discards
  // (not inserted into local scope), so parameters must start with `[a-z]`.
  if (clean.startsWith("_")) clean = "p" + clean;
  return clean;
}

function escapeTopIdent(name) {
  let clean = escapeIdent(name);
  if (EXP_PRELUDE_FNS.has(clean)) clean = clean + "_";
  return clean;
}

function escapeMemberName(name) {
  if (!name || typeof name !== "string") return "member_";
  let clean = name.replace(/[^A-Za-z0-9_]/g, "_");
  if (!clean) clean = "member_";
  if (/^[0-9]/.test(clean)) clean = "_" + clean;
  if (clean === "_") clean = name === "$" ? "dollar" : "_member";
  return clean;
}

function sanitizeTypeName(name) {
  let clean = (name || "Type").replace(/[^A-Za-z0-9_]/g, "_");
  if (!clean) clean = "Type";
  if (!/^[A-Z]/.test(clean)) clean = "T_" + clean;
  if (EXP_BUILTINS.has(clean)) clean = "Js" + clean;
  return clean;
}

function sanitizeTypeParam(name) {
  let clean = (name || "t").replace(/[^A-Za-z0-9_]/g, "_").toLowerCase();
  if (!clean) clean = "t";
  if (!/^[a-z]/.test(clean)) clean = clean.startsWith("_") ? "t" + clean : "t_" + clean;
  if (EXP_KEYWORDS.has(clean)) clean = clean + "_";
  return clean;
}

function buildTypeParams(tsTypeParams, existingExpNames = new Set()) {
  const used = new Set(existingExpNames);
  const out = [];
  for (const tp of tsTypeParams || []) {
    const tsName = tp.name.text;
    const base = sanitizeTypeParam(tsName);
    let expName = base;
    let suffix = 2;
    while (used.has(expName)) {
      expName = `${base}${suffix++}`;
    }
    used.add(expName);
    out.push({ tsName, expName, defaultNode: tp.default || null });
  }
  return out;
}

function hasExportModifier(node) {
  return Boolean(node.modifiers?.some((m) => m.kind === ts.SyntaxKind.ExportKeyword));
}

function hasDefaultModifier(node) {
  return Boolean(node.modifiers?.some((m) => m.kind === ts.SyntaxKind.DefaultKeyword));
}

function hasReadonlyModifier(node) {
  return Boolean(node.modifiers?.some((m) => m.kind === ts.SyntaxKind.ReadonlyKeyword));
}

function hasStaticModifier(node) {
  return Boolean(node.modifiers?.some((m) => m.kind === ts.SyntaxKind.StaticKeyword));
}

function hasAbstractModifier(node) {
  return Boolean(node.modifiers?.some((m) => m.kind === ts.SyntaxKind.AbstractKeyword));
}

function hasPrivateOrProtectedModifier(node) {
  return Boolean(
    node.modifiers?.some(
      (m) =>
        m.kind === ts.SyntaxKind.PrivateKeyword ||
        m.kind === ts.SyntaxKind.ProtectedKeyword
    )
  );
}

function isGlobalAugmentation(stmt) {
  return Boolean(
    (stmt.flags & ts.NodeFlags.GlobalAugmentation) !== 0 ||
      (ts.isIdentifier(stmt.name) && stmt.name.text === "global")
  );
}

function getMemberRawName(nameNode) {
  if (!nameNode) return null;
  if (ts.isIdentifier(nameNode)) return nameNode.text;
  if (ts.isStringLiteral(nameNode) || ts.isNoSubstitutionTemplateLiteral(nameNode)) {
    return nameNode.text;
  }
  return null;
}

function wrapOption(ty) {
  if (ty === "Unit" || ty.startsWith("Option<")) return ty;
  return `Option<${ty}>`;
}

function resolveTypeArg(m) {
  let ty = m.isPromise ? `collections.Promise<${m.expType}>` : m.expType;
  if (m.nullable) ty = wrapOption(ty);
  return ty;
}

function unwrapNamespace(stmt) {
  const names = [];
  let cur = stmt;
  while (ts.isModuleDeclaration(cur) && ts.isIdentifier(cur.name)) {
    names.push(cur.name.text);
    if (cur.body && ts.isModuleDeclaration(cur.body)) {
      cur = cur.body;
    } else {
      break;
    }
  }
  const blockStmts =
    cur.body && ts.isModuleBlock(cur.body) ? Array.from(cur.body.statements) : [];
  return { names, blockStmts };
}

function blockHasExplicitExports(stmts) {
  for (const s of stmts) {
    if (hasExportModifier(s) || ts.isExportDeclaration(s) || ts.isExportAssignment(s)) {
      return true;
    }
  }
  return false;
}

function collectNamedExports(stmts) {
  const map = new Map(); // localName -> Array<{ exportedName, isDefault }>
  const add = (localName, entry) => {
    if (!map.has(localName)) map.set(localName, []);
    const arr = map.get(localName);
    if (!arr.some((e) => e.isDefault === entry.isDefault && e.exportedName === entry.exportedName)) {
      arr.push(entry);
    }
  };

  for (const stmt of stmts) {
    if (ts.isExportDeclaration(stmt)) {
      if (stmt.moduleSpecifier || stmt.isTypeOnly) continue;
      if (stmt.exportClause && ts.isNamedExports(stmt.exportClause)) {
        for (const spec of stmt.exportClause.elements) {
          if (spec.isTypeOnly) continue;
          const localName = spec.propertyName ? spec.propertyName.text : spec.name.text;
          const exportedName = spec.name.text;
          add(localName, {
            exportedName,
            isDefault: exportedName === "default",
          });
        }
      }
    } else if (ts.isExportAssignment(stmt)) {
      if (ts.isIdentifier(stmt.expression)) {
        add(stmt.expression.text, { exportedName: "default", isDefault: true });
      }
    }
  }
  return map;
}

export function generateExpFromDts(sourceText, moduleSpec, fileName = "input.d.ts", webPrefix = "web") {
  const sf = ts.createSourceFile(fileName, sourceText, ts.ScriptTarget.Latest, true, ts.ScriptKind.TS);

  const declaredTypes = new Map(); // qualName -> { tsName, qualName, expName, tparams, stmts, nsChain }
  const typeAliases = new Map();   // qualName -> { typeNode, typeParams, nsChain }
  const orderedTypes = [];         // unique dt entries in declaration order
  const usedTypeNames = new Set();

  function allocUniqueTypeName(rawName) {
    const base = sanitizeTypeName(rawName);
    let name = base;
    let suffix = 2;
    while (usedTypeNames.has(name) || EXP_BUILTINS.has(name)) {
      name = `${base}${suffix++}`;
    }
    usedTypeNames.add(name);
    return name;
  }

  // Pass 1: collect all declared class/interface/type names across top-level,
  // `declare module "..."`, and `namespace` scopes (skipping `declare global`).
  function collectTypesFromStatements(stmts, nsChain) {
    for (const stmt of stmts) {
      if (ts.isInterfaceDeclaration(stmt) || ts.isClassDeclaration(stmt)) {
        if (!stmt.name) continue;
        const tsName = stmt.name.text;
        const qualName = nsChain.length > 0 ? [...nsChain, tsName].join(".") : tsName;
        if (declaredTypes.has(qualName)) {
          const existing = declaredTypes.get(qualName);
          existing.stmts.push(stmt);
          if (existing.tparams.length === 0 && stmt.typeParameters?.length) {
            existing.tparams = buildTypeParams(stmt.typeParameters);
          }
          continue;
        }
        const preferredName =
          nsChain.length > 0 && declaredTypes.has(tsName)
            ? [...nsChain, tsName].join("_")
            : tsName;
        const expName = allocUniqueTypeName(preferredName);
        const tparams = buildTypeParams(stmt.typeParameters);
        const dt = {
          tsName,
          qualName,
          expName,
          tparams,
          stmts: [stmt],
          nsChain: [...nsChain],
        };
        declaredTypes.set(qualName, dt);
        if (!declaredTypes.has(tsName)) {
          declaredTypes.set(tsName, dt);
        }
        orderedTypes.push(dt);
      } else if (ts.isTypeAliasDeclaration(stmt)) {
        const tsName = stmt.name.text;
        const qualName = nsChain.length > 0 ? [...nsChain, tsName].join(".") : tsName;
        const aliasEntry = {
          typeNode: stmt.type,
          typeParams: stmt.typeParameters ? Array.from(stmt.typeParameters) : [],
          nsChain: [...nsChain],
        };
        typeAliases.set(qualName, aliasEntry);
        if (!typeAliases.has(tsName)) {
          typeAliases.set(tsName, aliasEntry);
        }
      } else if (ts.isModuleDeclaration(stmt)) {
        if (isGlobalAugmentation(stmt)) continue;
        if (ts.isStringLiteral(stmt.name)) {
          if (stmt.name.text.includes("*")) continue;
          const blockStmts =
            stmt.body && ts.isModuleBlock(stmt.body) ? Array.from(stmt.body.statements) : [];
          collectTypesFromStatements(blockStmts, []);
        } else if (ts.isIdentifier(stmt.name)) {
          const { names, blockStmts } = unwrapNamespace(stmt);
          collectTypesFromStatements(blockStmts, [...nsChain, ...names]);
        }
      }
    }
  }

  collectTypesFromStatements(Array.from(sf.statements), []);

  function lookupDeclaredType(refName, nsChain) {
    for (let len = nsChain.length; len >= 1; len--) {
      const candidate = [...nsChain.slice(0, len), refName].join(".");
      if (declaredTypes.has(candidate)) return declaredTypes.get(candidate);
    }
    return declaredTypes.get(refName) || null;
  }

  function lookupTypeAlias(refName, nsChain) {
    for (let len = nsChain.length; len >= 1; len--) {
      const candidate = [...nsChain.slice(0, len), refName].join(".");
      if (typeAliases.has(candidate)) return typeAliases.get(candidate);
    }
    return typeAliases.get(refName) || null;
  }

  function mapTsType(node, tpMap, nsChain = [], selfType = null, depth = 0) {
    if (!node || depth > 8) {
      return { expType: "collections.JsAny", isPromise: false, nullable: false };
    }

    switch (node.kind) {
      case ts.SyntaxKind.VoidKeyword:
      case ts.SyntaxKind.UndefinedKeyword:
        return { expType: "Unit", isPromise: false, nullable: false };
      case ts.SyntaxKind.NullKeyword:
        return { expType: "Unit", isPromise: false, nullable: true };
      case ts.SyntaxKind.NeverKeyword:
        return { expType: "Never", isPromise: false, nullable: false };
      case ts.SyntaxKind.StringKeyword:
        return { expType: "String", isPromise: false, nullable: false };
      case ts.SyntaxKind.NumberKeyword:
        return { expType: "Float", isPromise: false, nullable: false };
      case ts.SyntaxKind.BooleanKeyword:
        return { expType: "Bool", isPromise: false, nullable: false };
      case ts.SyntaxKind.ObjectKeyword:
        return { expType: "collections.JsObject", isPromise: false, nullable: false };
      case ts.SyntaxKind.AnyKeyword:
      case ts.SyntaxKind.UnknownKeyword:
      case ts.SyntaxKind.BigIntKeyword:
      case ts.SyntaxKind.SymbolKeyword:
        return { expType: "collections.JsAny", isPromise: false, nullable: false };
      case ts.SyntaxKind.ThisType:
        if (selfType) {
          return { expType: selfType, isPromise: false, nullable: false };
        }
        return { expType: "collections.JsObject", isPromise: false, nullable: false };
    }

    if (ts.isParenthesizedTypeNode(node)) {
      return mapTsType(node.type, tpMap, nsChain, selfType, depth + 1);
    }

    if (ts.isLiteralTypeNode(node)) {
      if (node.literal.kind === ts.SyntaxKind.NullKeyword) {
        return { expType: "Unit", isPromise: false, nullable: true };
      }
      if (ts.isStringLiteral(node.literal)) {
        return { expType: "String", isPromise: false, nullable: false };
      }
      if (ts.isNumericLiteral(node.literal)) {
        return { expType: "Float", isPromise: false, nullable: false };
      }
      if (
        ts.isPrefixUnaryExpression(node.literal) &&
        ts.isNumericLiteral(node.literal.operand)
      ) {
        return { expType: "Float", isPromise: false, nullable: false };
      }
      if (
        node.literal.kind === ts.SyntaxKind.TrueKeyword ||
        node.literal.kind === ts.SyntaxKind.FalseKeyword
      ) {
        return { expType: "Bool", isPromise: false, nullable: false };
      }
    }

    if (ts.isArrayTypeNode(node)) {
      const elem = mapTsType(node.elementType, tpMap, nsChain, selfType, depth + 1);
      const et = resolveTypeArg(elem);
      return { expType: `collections.MutArray<${et}>`, isPromise: false, nullable: false };
    }

    if (ts.isTypeOperatorNode(node) && node.operator === ts.SyntaxKind.ReadonlyKeyword) {
      return mapTsType(node.type, tpMap, nsChain, selfType, depth + 1);
    }

    if (ts.isUnionTypeNode(node)) {
      let nullable = false;
      const arms = [];
      const seen = new Set();
      for (const t of node.types) {
        if (
          t.kind === ts.SyntaxKind.NullKeyword ||
          t.kind === ts.SyntaxKind.UndefinedKeyword ||
          (ts.isLiteralTypeNode(t) && t.literal.kind === ts.SyntaxKind.NullKeyword)
        ) {
          nullable = true;
          continue;
        }
        const m = mapTsType(t, tpMap, nsChain, selfType, depth + 1);
        if (m.nullable) nullable = true;
        const armTy = m.isPromise ? `collections.Promise<${m.expType}>` : m.expType;
        if (armTy === "collections.JsAny") {
          return { expType: "collections.JsAny", isPromise: false, nullable };
        }
        if (!seen.has(armTy)) {
          seen.add(armTy);
          arms.push(armTy);
        }
      }
      let expType = "collections.JsAny";
      if (arms.length === 1) expType = arms[0];
      else if (arms.length >= 2 && arms.length <= 4) {
        expType = `Union${arms.length}<${arms.join(", ")}>`;
      }
      return { expType, isPromise: false, nullable };
    }

    if (ts.isFunctionTypeNode(node)) {
      const pTys = node.parameters
        .filter((p, idx) => !(idx === 0 && ts.isIdentifier(p.name) && p.name.text === "this"))
        .map((p) => {
          const m = mapTsType(p.type, tpMap, nsChain, selfType, depth + 1);
          let t = m.isPromise ? `collections.Promise<${m.expType}>` : m.expType;
          if (t === "Unit") t = "collections.JsAny";
          if (p.questionToken || m.nullable) t = wrapOption(t);
          return t;
        });
      const ret = mapTsType(node.type, tpMap, nsChain, selfType, depth + 1);
      const rt = resolveTypeArg(ret);
      return { expType: `(${pTys.join(", ")}) -> ${rt}`, isPromise: false, nullable: false };
    }

    if (ts.isTypeReferenceNode(node)) {
      const refName = ts.isIdentifier(node.typeName)
        ? node.typeName.text
        : node.typeName.getText(sf);

      if (tpMap.has(refName)) {
        const bound = tpMap.get(refName);
        if (typeof bound === "string") {
          return { expType: bound, isPromise: false, nullable: false };
        }
        return bound;
      }

      const tArgs = (node.typeArguments || []).map((ta) =>
        mapTsType(ta, tpMap, nsChain, selfType, depth + 1)
      );

      // Local declared classes/interfaces take precedence over global JS builtins
      // (e.g., if a package defines its own `class Map<K, V>` or `interface Result<T>`).
      const dt = lookupDeclaredType(refName, nsChain);
      if (dt) {
        if (dt.tparams.length > 0) {
          const argStrs = [];
          const defTpMap = new Map();
          for (let i = 0; i < dt.tparams.length; i++) {
            const tp = dt.tparams[i];
            let mappedArg;
            if (i < tArgs.length) {
              mappedArg = tArgs[i];
            } else if (tp.defaultNode) {
              mappedArg = mapTsType(tp.defaultNode, defTpMap, dt.nsChain, null, depth + 1);
            } else {
              mappedArg = { expType: "collections.JsAny", isPromise: false, nullable: false };
            }
            defTpMap.set(tp.tsName, mappedArg);
            argStrs.push(resolveTypeArg(mappedArg));
          }
          return {
            expType: `${dt.expName}<${argStrs.join(", ")}>`,
            isPromise: false,
            nullable: false,
          };
        }
        return { expType: dt.expName, isPromise: false, nullable: false };
      }

      // Local type aliases with full generic type parameter substitution.
      const alias = lookupTypeAlias(refName, nsChain);
      if (alias) {
        const aliasTpMap = new Map();
        for (let i = 0; i < alias.typeParams.length; i++) {
          const tp = alias.typeParams[i];
          const tpName = tp.name.text;
          if (i < tArgs.length) {
            aliasTpMap.set(tpName, tArgs[i]);
          } else if (tp.default) {
            aliasTpMap.set(tpName, mapTsType(tp.default, aliasTpMap, alias.nsChain, null, depth + 1));
          } else {
            aliasTpMap.set(tpName, {
              expType: "collections.JsAny",
              isPromise: false,
              nullable: false,
            });
          }
        }
        return mapTsType(alias.typeNode, aliasTpMap, alias.nsChain, null, depth + 1);
      }

      if (refName === "Promise" || refName === "PromiseLike") {
        const inner = tArgs[0] || { expType: "collections.JsAny", isPromise: false, nullable: false };
        const rt = inner.nullable ? wrapOption(inner.expType) : inner.expType;
        return { expType: rt, isPromise: true, nullable: false };
      }
      if (refName === "Array" || refName === "ReadonlyArray") {
        const elem = tArgs[0] || { expType: "collections.JsAny", isPromise: false, nullable: false };
        return {
          expType: `collections.MutArray<${resolveTypeArg(elem)}>`,
          isPromise: false,
          nullable: false,
        };
      }
      if (refName === "Map" || refName === "ReadonlyMap") {
        const k = tArgs[0] ? resolveTypeArg(tArgs[0]) : "collections.JsAny";
        const v = tArgs[1] ? resolveTypeArg(tArgs[1]) : "collections.JsAny";
        return { expType: `collections.MutMap<${k}, ${v}>`, isPromise: false, nullable: false };
      }
      if (refName === "Set" || refName === "ReadonlySet") {
        const v = tArgs[0] ? resolveTypeArg(tArgs[0]) : "collections.JsAny";
        return { expType: `collections.MutSet<${v}>`, isPromise: false, nullable: false };
      }
      if (refName === "WeakMap") {
        const k = tArgs[0] ? resolveTypeArg(tArgs[0]) : "collections.JsObject";
        const v = tArgs[1] ? resolveTypeArg(tArgs[1]) : "collections.JsAny";
        return { expType: `collections.WeakMap<${k}, ${v}>`, isPromise: false, nullable: false };
      }
      if (refName === "WeakSet") {
        const v = tArgs[0] ? resolveTypeArg(tArgs[0]) : "collections.JsObject";
        return { expType: `collections.WeakSet<${v}>`, isPromise: false, nullable: false };
      }
      if (refName === "WeakRef") {
        const v = tArgs[0] ? resolveTypeArg(tArgs[0]) : "collections.JsObject";
        return { expType: `collections.WeakRef<${v}>`, isPromise: false, nullable: false };
      }
      if (refName === "NonNullable") {
        const inner = tArgs[0] || { expType: "collections.JsAny", isPromise: false, nullable: false };
        return { ...inner, nullable: false };
      }
      if (refName === "Readonly") {
        return tArgs[0] || { expType: "collections.JsObject", isPromise: false, nullable: false };
      }
      if (refName === "Record") {
        return { expType: "collections.JsObject", isPromise: false, nullable: false };
      }
      if (refName === "Date") return { expType: "collections.Date", isPromise: false, nullable: false };
      if (refName === "RegExp") return { expType: "collections.RegExp", isPromise: false, nullable: false };
      if (refName === "Error") return { expType: "collections.JsError", isPromise: false, nullable: false };

      return { expType: "collections.JsObject", isPromise: false, nullable: false };
    }

    if (ts.isTypeLiteralNode(node)) {
      return { expType: "collections.JsObject", isPromise: false, nullable: false };
    }

    return { expType: "collections.JsAny", isPromise: false, nullable: false };
  }

  // Pass 2: emit all opaque types for classes & interfaces (deduplicated & cycle-safe)
  const typeLines = [];
  const parentOf = new Map(); // expName -> parentExpName

  function wouldCreateCycle(childExp, candidateParentExp) {
    let cur = candidateParentExp;
    const visited = new Set([childExp]);
    while (cur) {
      if (visited.has(cur)) return true;
      visited.add(cur);
      cur = parentOf.get(cur) || null;
    }
    return false;
  }

  for (const dt of orderedTypes) {
    let parentExt = "collections.JsObject";
    for (const stmt of dt.stmts) {
      for (const hc of stmt.heritageClauses || []) {
        if (hc.token === ts.SyntaxKind.ExtendsKeyword && hc.types.length > 0) {
          const baseName = hc.types[0].expression.getText(sf);
          const baseDt = lookupDeclaredType(baseName, dt.nsChain);
          if (baseDt && !wouldCreateCycle(dt.expName, baseDt.expName)) {
            parentExt = baseDt.expName;
            parentOf.set(dt.expName, baseDt.expName);
          } else if (!baseDt && baseName === "Error") {
            parentExt = "collections.JsError";
          }
          break;
        }
      }
      if (parentExt !== "collections.JsObject") break;
    }
    const tpSuffix =
      dt.tparams.length > 0 ? `<${dt.tparams.map((p) => p.expName).join(", ")}>` : "";
    typeLines.push(`#extern(js, type: ${quoteExpStr(dt.qualName)}, extends: ${parentExt})`);
    typeLines.push(`export type ${dt.expName}${tpSuffix}`);
  }

  const bodyLines = [];
  const emittedTopNames = new Set();
  const emittedCtorGetters = new Map(); // key -> helperFnName
  const usedHelpers = {
    construct: false,
    pushArg: false,
    pushNull: false,
    pushUndefined: false,
    pushSpread: false,
  };

  function allocTopName(preferred) {
    let name = preferred;
    while (emittedTopNames.has(name)) {
      name += "_";
    }
    emittedTopNames.add(name);
    return name;
  }

  function formatParams(tsParams, tpMap, hasSelf, nsChain = [], selfType = null) {
    const seen = new Set(hasSelf ? ["self"] : []);
    const out = hasSelf ? ["self"] : [];
    const details = [];
    let hasOpt = false;
    let hasNull = false;
    let hasRest = false;
    for (let idx = 0; idx < tsParams.length; idx++) {
      const p = tsParams[idx];
      // TypeScript's `this: T` first parameter is compile-time only, not a JS runtime argument.
      if (idx === 0 && ts.isIdentifier(p.name) && p.name.text === "this") continue;
      const rawName = ts.isIdentifier(p.name) ? p.name.text : "arg";
      let pn = escapeParamIdent(rawName);
      while (seen.has(pn)) pn += "_";
      seen.add(pn);
      const m = mapTsType(p.type, tpMap, nsChain, selfType);
      let ty = m.isPromise ? `collections.Promise<${m.expType}>` : m.expType;
      if (ty === "Unit") ty = "collections.JsAny";
      const isRest = Boolean(p.dotDotDotToken);
      const isOptional = !isRest && Boolean(p.questionToken);
      const isNullable = !isRest && !isOptional && Boolean(m.nullable);
      if (isRest) {
        hasRest = true;
      } else if (isOptional) {
        ty = wrapOption(ty);
        hasOpt = true;
      } else if (isNullable) {
        ty = wrapOption(ty);
        hasNull = true;
      }
      out.push(`${pn}: ${ty}`);
      details.push({ name: pn, ty, isRest, isOptional, isNullable });
    }
    return { paramsStr: out.join(", "), details, paramNames: seen, hasOpt, hasNull, hasRest };
  }

  function pickFreshLocal(baseName, avoidSet) {
    let name = baseName;
    let i = 2;
    while (avoidSet.has(name)) {
      name = `${baseName}${i++}`;
    }
    return name;
  }

  function emitTopLevelFunction(stmt, modSpec, exportEntry, nsChain) {
    const rawFnName = exportEntry.isDefault
      ? stmt.name?.text || exportEntry.fallbackName || "defaultExport"
      : exportEntry.exportedName;
    const expName = escapeTopIdent(rawFnName);
    if (emittedTopNames.has(expName)) return;
    emittedTopNames.add(expName);

    const tps = buildTypeParams(stmt.typeParameters);
    const tpMap = new Map(tps.map((p) => [p.tsName, p.expName]));
    const tpStr = tps.length > 0 ? `<${tps.map((p) => p.expName).join(", ")}>` : "";
    const { paramsStr, hasOpt, hasNull, hasRest } = formatParams(
      stmt.parameters,
      tpMap,
      false,
      nsChain
    );
    const ret = mapTsType(stmt.type, tpMap, nsChain);
    const retTy = ret.nullable && !ret.isPromise ? wrapOption(ret.expType) : ret.expType;
    const attrParts = [
      `module: ${quoteExpStr(modSpec)}`,
      exportEntry.isDefault ? `default: true` : `name: ${quoteExpStr(exportEntry.exportedName)}`,
      `raw: true`,
    ];
    if (ret.isPromise) attrParts.push(`async: true`);
    if (hasNull) attrParts.push(`null_none: true`);
    if (hasOpt) attrParts.push(`omit_undefined: true`);
    if (hasRest) attrParts.push(`variadic: true`);
    const fmtRet = ret.isPromise && retTy.includes(" -> ") ? `(${retTy})` : retTy;
    const retPart = retTy === "Unit" && !ret.isPromise ? "" : ` -> ${fmtRet}`;
    const effPart = ret.isPromise ? " ! {Async}" : "";
    bodyLines.push(`#extern(js, ${attrParts.join(", ")})`);
    bodyLines.push(`export fn ${expName}${tpStr}(${paramsStr})${retPart}${effPart}`);
    bodyLines.push(`end`);
  }

  function emitTopLevelVar(decl, modSpec, exportEntry, nsChain) {
    const expName = escapeTopIdent(
      exportEntry.isDefault ? decl.name.text : exportEntry.exportedName
    );
    if (emittedTopNames.has(expName)) return;
    const mapped = mapTsType(decl.type, new Map(), nsChain);
    const retTy = resolveTypeArg(mapped);
    if (retTy === "Unit") return;
    emittedTopNames.add(expName);
    const attrParts = [
      `module: ${quoteExpStr(modSpec)}`,
      exportEntry.isDefault ? `default: true` : `name: ${quoteExpStr(exportEntry.exportedName)}`,
      `val: true`,
      `raw: true`,
    ];
    bodyLines.push(`#extern(js, ${attrParts.join(", ")})`);
    bodyLines.push(`export fn ${expName}() -> ${retTy}`);
    bodyLines.push(`end`);
  }

  function ensureCtorGetter(modSpec, exportEntry, nsInfo) {
    const key = nsInfo
      ? `ns:${nsInfo.typeName}:${exportEntry.exportedName}`
      : `mod:${modSpec}:${exportEntry.isDefault ? "default" : exportEntry.exportedName}`;
    if (emittedCtorGetters.has(key)) {
      return emittedCtorGetters.get(key);
    }
    const rawBase = nsInfo
      ? `_ctor_${nsInfo.typeName}_${exportEntry.exportedName}`
      : `_ctor_${exportEntry.isDefault ? "default" : exportEntry.exportedName}`;
    const getterName = allocTopName(escapeIdent(rawBase));
    if (nsInfo) {
      bodyLines.push(`#extern(js, get: ${quoteExpStr(exportEntry.exportedName)}, raw: true)`);
      bodyLines.push(`fn ${getterName}(nsObj: ${nsInfo.typeName}) -> collections.JsAny`);
      bodyLines.push(`end`);
      const expr = `${getterName}(${nsInfo.accessorExpr})`;
      emittedCtorGetters.set(key, expr);
      return expr;
    } else {
      const attrParts = [
        `module: ${quoteExpStr(modSpec)}`,
        exportEntry.isDefault ? `default: true` : `name: ${quoteExpStr(exportEntry.exportedName)}`,
        `val: true`,
        `raw: true`,
      ];
      bodyLines.push(`#extern(js, ${attrParts.join(", ")})`);
      bodyLines.push(`fn ${getterName}() -> collections.JsAny`);
      bodyLines.push(`end`);
      emittedCtorGetters.set(key, getterName);
      return getterName;
    }
  }

  function emitClassConstructors(stmt, dt, modSpec, exportEntries, nsInfo) {
    if (hasAbstractModifier(stmt) || exportEntries.length === 0) return;
    const ctors = stmt.members.filter(
      (m) => ts.isConstructorDeclaration(m) && !hasPrivateOrProtectedModifier(m)
    );
    if (ctors.length === 0) return;

    const classTpStr =
      dt.tparams.length > 0 ? `<${dt.tparams.map((p) => p.expName).join(", ")}>` : "";
    const retType = `${dt.expName}${classTpStr}`;
    const baseTpMap = new Map(dt.tparams.map((p) => [p.tsName, p.expName]));

    for (const exportEntry of exportEntries) {
      const baseClassName =
        exportEntry.isDefault || exportEntry.exportedName === dt.tsName
          ? dt.expName
          : sanitizeTypeName(exportEntry.exportedName);
      const seenArities = new Set();
      let overloadIdx = 0;
      let ctorExpr = null;

      for (const ctor of ctors) {
        const arityKey = ctor.parameters.length;
        if (seenArities.has(arityKey)) continue;
        seenArities.add(arityKey);
        overloadIdx++;

        const fnBase =
          overloadIdx === 1 ? `new${baseClassName}` : `new${baseClassName}${overloadIdx}`;
        const fnName = escapeTopIdent(fnBase);
        if (emittedTopNames.has(fnName)) continue;
        emittedTopNames.add(fnName);

        if (!ctorExpr) {
          ctorExpr = ensureCtorGetter(modSpec, exportEntry, nsInfo);
        }

        const { paramsStr, details, paramNames } = formatParams(
          ctor.parameters,
          baseTpMap,
          false,
          dt.nsChain,
          retType
        );

        usedHelpers.construct = true;
        bodyLines.push(`export fn ${fnName}${classTpStr}(${paramsStr}) -> ${retType}`);
        if (details.length === 0) {
          bodyLines.push(`    _jsConstruct(${ctorExpr}, collections.newMutArray())`);
        } else {
          const argsVar = pickFreshLocal("ctorArgs", new Set([...paramNames, "collections"]));
          const matchVar = pickFreshLocal("val", new Set([...paramNames, argsVar, "collections"]));
          bodyLines.push(`    ${argsVar} = collections.newMutArray()`);
          for (let i = 0; i < details.length; i++) {
            const p = details[i];
            const isLast = i === details.length - 1;
            if (p.isRest) {
              if (p.ty.startsWith("collections.MutArray<")) {
                usedHelpers.pushSpread = true;
                bodyLines.push(`    _pushArgSpread(${argsVar}, ${p.name})`);
              } else {
                usedHelpers.pushArg = true;
                bodyLines.push(`    _pushArg(${argsVar}, ${p.name})`);
              }
            } else if (p.isNullable) {
              usedHelpers.pushArg = true;
              usedHelpers.pushNull = true;
              bodyLines.push(`    match ${p.name} with`);
              bodyLines.push(`        Some(${matchVar}) then _pushArg(${argsVar}, ${matchVar})`);
              bodyLines.push(`        None then _pushNull(${argsVar}, None)`);
              bodyLines.push(`    end`);
            } else if (p.isOptional) {
              usedHelpers.pushArg = true;
              bodyLines.push(`    match ${p.name} with`);
              bodyLines.push(`        Some(${matchVar}) then _pushArg(${argsVar}, ${matchVar})`);
              if (isLast) {
                bodyLines.push(`        None then ()`);
              } else {
                usedHelpers.pushUndefined = true;
                bodyLines.push(`        None then _pushUndefined(${argsVar}, None)`);
              }
              bodyLines.push(`    end`);
            } else {
              usedHelpers.pushArg = true;
              bodyLines.push(`    _pushArg(${argsVar}, ${p.name})`);
            }
          }
          bodyLines.push(`    _jsConstruct(${ctorExpr}, ${argsVar})`);
        }
        bodyLines.push(`end`);
      }
    }
  }

  // Track emitted member names per declared type (supports declaration merging cleanly)
  const typeMemberState = new Map(); // dt.expName -> { rawSeen: Set, expSeen: Set }
  function getMemberState(expName) {
    if (!typeMemberState.has(expName)) {
      typeMemberState.set(expName, { rawSeen: new Set(), expSeen: new Set() });
    }
    return typeMemberState.get(expName);
  }

  function allocMemberName(state, rawName) {
    let name = escapeMemberName(rawName);
    while (state.expSeen.has(name)) {
      name += "_";
    }
    state.expSeen.add(name);
    return name;
  }

  function emitTypeMembers(stmt, dt) {
    const classTps = dt.tparams;
    const classExpNames = new Set(classTps.map((p) => p.expName));
    const baseTpMap = new Map(classTps.map((p) => [p.tsName, p.expName]));
    const classTpStr =
      classTps.length > 0 ? `<${classTps.map((p) => p.expName).join(", ")}>` : "";
    const selfType = `${dt.expName}${classTpStr}`;
    const state = getMemberState(dt.expName);

    const memberLines = [];
    for (const m of stmt.members) {
      if (hasPrivateOrProtectedModifier(m) || hasStaticModifier(m)) continue;

      if (ts.isPropertySignature(m) || ts.isPropertyDeclaration(m)) {
        const rawName = getMemberRawName(m.name);
        if (!rawName || state.rawSeen.has(`get:${rawName}`)) continue;
        state.rawSeen.add(`get:${rawName}`);
        const mapped = mapTsType(m.type, baseTpMap, dt.nsChain, selfType);
        const baseRet = mapped.isPromise ? `collections.Promise<${mapped.expType}>` : mapped.expType;
        const retTy = m.questionToken || mapped.nullable ? wrapOption(baseRet) : baseRet;
        if (retTy === "Unit") continue;
        const expPropName = allocMemberName(state, rawName);
        memberLines.push(`#extern(js, get: ${quoteExpStr(rawName)}, raw: true)`);
        memberLines.push(`export fn ${dt.expName}.${expPropName}${classTpStr}(self) -> ${retTy}`);
        memberLines.push(`end`);
        if (!hasReadonlyModifier(m) && !state.rawSeen.has(`set:${rawName}`)) {
          state.rawSeen.add(`set:${rawName}`);
          let setterName = `set${expPropName[0].toUpperCase()}${expPropName.slice(1)}`;
          while (state.expSeen.has(setterName)) setterName += "_";
          state.expSeen.add(setterName);
          const setNull = m.questionToken || mapped.nullable ? `, null_none: true` : "";
          memberLines.push(`#extern(js, set: ${quoteExpStr(rawName)}, raw: true${setNull})`);
          memberLines.push(
            `export fn ${dt.expName}.${setterName}${classTpStr}(self, value: ${retTy})`
          );
          memberLines.push(`end`);
        }
      } else if (ts.isGetAccessorDeclaration(m)) {
        const rawName = getMemberRawName(m.name);
        if (!rawName || state.rawSeen.has(`get:${rawName}`)) continue;
        state.rawSeen.add(`get:${rawName}`);
        const mapped = mapTsType(m.type, baseTpMap, dt.nsChain, selfType);
        const retTy = resolveTypeArg(mapped);
        if (retTy === "Unit") continue;
        const expPropName = allocMemberName(state, rawName);
        memberLines.push(`#extern(js, get: ${quoteExpStr(rawName)}, raw: true)`);
        memberLines.push(`export fn ${dt.expName}.${expPropName}${classTpStr}(self) -> ${retTy}`);
        memberLines.push(`end`);
      } else if (ts.isSetAccessorDeclaration(m)) {
        const rawName = getMemberRawName(m.name);
        if (!rawName || state.rawSeen.has(`set:${rawName}`) || m.parameters.length < 1) continue;
        state.rawSeen.add(`set:${rawName}`);
        const mapped = mapTsType(m.parameters[0].type, baseTpMap, dt.nsChain, selfType);
        const valTy = resolveTypeArg(mapped);
        if (valTy === "Unit") continue;
        const baseProp = escapeMemberName(rawName);
        let setterName = `set${baseProp[0].toUpperCase()}${baseProp.slice(1)}`;
        while (state.expSeen.has(setterName)) setterName += "_";
        state.expSeen.add(setterName);
        const setNull = mapped.nullable ? `, null_none: true` : "";
        memberLines.push(`#extern(js, set: ${quoteExpStr(rawName)}, raw: true${setNull})`);
        memberLines.push(
          `export fn ${dt.expName}.${setterName}${classTpStr}(self, value: ${valTy})`
        );
        memberLines.push(`end`);
      } else if (ts.isMethodSignature(m) || ts.isMethodDeclaration(m)) {
        const rawName = getMemberRawName(m.name);
        if (!rawName || state.rawSeen.has(`method:${rawName}`)) continue;
        state.rawSeen.add(`method:${rawName}`);
        const expMethodName = allocMemberName(state, rawName);

        // Deduplicate method type params against enclosing class type params.
        const methodTps = buildTypeParams(m.typeParameters, classExpNames);
        const tpMap = new Map(baseTpMap);
        for (const mtp of methodTps) {
          tpMap.set(mtp.tsName, mtp.expName);
        }
        const allTpNames = [
          ...classTps.map((p) => p.expName),
          ...methodTps.map((p) => p.expName),
        ];
        const tpStr = allTpNames.length > 0 ? `<${allTpNames.join(", ")}>` : "";

        const { paramsStr, hasOpt, hasNull, hasRest } = formatParams(
          m.parameters,
          tpMap,
          true,
          dt.nsChain,
          selfType
        );
        const ret = mapTsType(m.type, tpMap, dt.nsChain, selfType);
        const retTy = ret.nullable && !ret.isPromise ? wrapOption(ret.expType) : ret.expType;
        const attrParts = [`method: ${quoteExpStr(rawName)}`, `raw: true`];
        if (ret.isPromise) attrParts.push(`async: true`);
        if (hasNull) attrParts.push(`null_none: true`);
        if (hasOpt) attrParts.push(`omit_undefined: true`);
        if (hasRest) attrParts.push(`variadic: true`);
        const fmtRet = ret.isPromise && retTy.includes(" -> ") ? `(${retTy})` : retTy;
        const retPart = retTy === "Unit" && !ret.isPromise ? "" : ` -> ${fmtRet}`;
        const effPart = ret.isPromise ? " ! {Async}" : "";
        memberLines.push(`#extern(js, ${attrParts.join(", ")})`);
        memberLines.push(
          `export fn ${dt.expName}.${expMethodName}${tpStr}(${paramsStr})${retPart}${effPart}`
        );
        memberLines.push(`end`);
      } else if (ts.isIndexSignatureDeclaration(m) && m.parameters.length === 1) {
        const idxMapped = mapTsType(m.parameters[0].type, baseTpMap, dt.nsChain, selfType);
        const valMapped = mapTsType(m.type, baseTpMap, dt.nsChain, selfType);
        const idxTy = resolveTypeArg(idxMapped);
        const valTy = resolveTypeArg(valMapped);
        if (!state.expSeen.has("indexGet") && valTy !== "Unit") {
          state.expSeen.add("indexGet");
          memberLines.push(`#extern(js, index_get: true, raw: true)`);
          memberLines.push(
            `export fn ${dt.expName}.indexGet${classTpStr}(self, key: ${idxTy}) -> ${valTy}`
          );
          memberLines.push(`end`);
        }
        if (!hasReadonlyModifier(m) && !state.expSeen.has("indexSet") && valTy !== "Unit") {
          state.expSeen.add("indexSet");
          const setNull = valMapped.nullable ? `, null_none: true` : "";
          memberLines.push(`#extern(js, index_set: true, raw: true${setNull})`);
          memberLines.push(
            `export fn ${dt.expName}.indexSet${classTpStr}(self, key: ${idxTy}, value: ${valTy})`
          );
          memberLines.push(`end`);
        }
      }
    }

    if (memberLines.length > 0) {
      bodyLines.push(``);
      bodyLines.push(`-- ${dt.expName} members`);
      bodyLines.push(...memberLines);
    }
  }

  function emitNamespaceFunction(stmt, nsInfo, exportEntry, nsChain) {
    const rawName = exportEntry.exportedName;
    if (nsInfo.state.rawSeen.has(`method:${rawName}`)) return;
    nsInfo.state.rawSeen.add(`method:${rawName}`);
    const expMethodName = allocMemberName(nsInfo.state, rawName);

    const tps = buildTypeParams(stmt.typeParameters);
    const tpMap = new Map(tps.map((p) => [p.tsName, p.expName]));
    const tpStr = tps.length > 0 ? `<${tps.map((p) => p.expName).join(", ")}>` : "";
    const { paramsStr, hasOpt, hasNull, hasRest } = formatParams(
      stmt.parameters,
      tpMap,
      true,
      nsChain
    );
    const ret = mapTsType(stmt.type, tpMap, nsChain);
    const retTy = ret.nullable && !ret.isPromise ? wrapOption(ret.expType) : ret.expType;
    const attrParts = [`method: ${quoteExpStr(rawName)}`, `raw: true`];
    if (ret.isPromise) attrParts.push(`async: true`);
    if (hasNull) attrParts.push(`null_none: true`);
    if (hasOpt) attrParts.push(`omit_undefined: true`);
    if (hasRest) attrParts.push(`variadic: true`);
    const fmtRet = ret.isPromise && retTy.includes(" -> ") ? `(${retTy})` : retTy;
    const retPart = retTy === "Unit" && !ret.isPromise ? "" : ` -> ${fmtRet}`;
    const effPart = ret.isPromise ? " ! {Async}" : "";
    bodyLines.push(`#extern(js, ${attrParts.join(", ")})`);
    bodyLines.push(
      `export fn ${nsInfo.typeName}.${expMethodName}${tpStr}(${paramsStr})${retPart}${effPart}`
    );
    bodyLines.push(`end`);
  }

  function emitNamespaceVar(decl, nsInfo, exportEntry, nsChain) {
    const rawName = exportEntry.exportedName;
    if (nsInfo.state.rawSeen.has(`get:${rawName}`)) return;
    nsInfo.state.rawSeen.add(`get:${rawName}`);
    const mapped = mapTsType(decl.type, new Map(), nsChain);
    const retTy = resolveTypeArg(mapped);
    if (retTy === "Unit") return;
    const expPropName = allocMemberName(nsInfo.state, rawName);
    bodyLines.push(`#extern(js, get: ${quoteExpStr(rawName)}, raw: true)`);
    bodyLines.push(`export fn ${nsInfo.typeName}.${expPropName}(self) -> ${retTy}`);
    bodyLines.push(`end`);
  }

  function getRuntimeExports(stmt, localName, isExportedScope, implicitExport, namedExports) {
    if (!isExportedScope) return [];
    const results = [];
    const seen = new Set();
    const pushUnique = (entry) => {
      const k = `${entry.isDefault ? "1" : "0"}:${entry.exportedName}`;
      if (!seen.has(k)) {
        seen.add(k);
        results.push(entry);
      }
    };
    if (hasExportModifier(stmt)) {
      if (hasDefaultModifier(stmt)) {
        pushUnique({ exportedName: "default", isDefault: true });
      } else {
        pushUnique({ exportedName: localName, isDefault: false });
      }
    } else if (implicitExport) {
      pushUnique({ exportedName: localName, isDefault: false });
    }
    if (namedExports.has(localName)) {
      for (const entry of namedExports.get(localName)) {
        pushUnique(entry);
      }
    }
    return results;
  }

  const emittedNamespaces = new Map(); // key -> nsInfo

  // Pass 3: emit exported runtime functions, values, constructors, namespaces,
  // and class/interface instance members.
  function emitScope(stmts, modSpec, nsChain, isExportedScope, implicitExport, nsInfo = null) {
    const namedExports = collectNamedExports(stmts);

    for (const stmt of stmts) {
      if (ts.isFunctionDeclaration(stmt)) {
        if (!stmt.name) {
          if (isExportedScope && hasExportModifier(stmt) && hasDefaultModifier(stmt) && !nsInfo) {
            emitTopLevelFunction(
              stmt,
              modSpec,
              { exportedName: "default", isDefault: true, fallbackName: "defaultExport" },
              nsChain
            );
          }
          continue;
        }
        const tsName = stmt.name.text;
        const exports = getRuntimeExports(stmt, tsName, isExportedScope, implicitExport, namedExports);
        for (const entry of exports) {
          if (nsInfo) {
            emitNamespaceFunction(stmt, nsInfo, entry, nsChain);
          } else {
            emitTopLevelFunction(stmt, modSpec, entry, nsChain);
          }
        }
      } else if (ts.isVariableStatement(stmt)) {
        for (const decl of stmt.declarationList.declarations) {
          if (!ts.isIdentifier(decl.name)) continue;
          const tsName = decl.name.text;
          const exports = getRuntimeExports(stmt, tsName, isExportedScope, implicitExport, namedExports);
          for (const entry of exports) {
            if (nsInfo) {
              emitNamespaceVar(decl, nsInfo, entry, nsChain);
            } else {
              emitTopLevelVar(decl, modSpec, entry, nsChain);
            }
          }
        }
      } else if ((ts.isInterfaceDeclaration(stmt) || ts.isClassDeclaration(stmt)) && stmt.name) {
        const tsName = stmt.name.text;
        const qualName = nsChain.length > 0 ? [...nsChain, tsName].join(".") : tsName;
        const dt = declaredTypes.get(qualName) || declaredTypes.get(tsName);
        if (!dt) continue;

        if (ts.isClassDeclaration(stmt)) {
          const exports = getRuntimeExports(
            stmt,
            tsName,
            isExportedScope,
            implicitExport,
            namedExports
          );
          emitClassConstructors(stmt, dt, modSpec, exports, nsInfo);
        }
        emitTypeMembers(stmt, dt);
      } else if (ts.isModuleDeclaration(stmt)) {
        if (isGlobalAugmentation(stmt)) continue;
        if (ts.isStringLiteral(stmt.name)) {
          if (stmt.name.text.includes("*")) continue;
          const blockModSpec = stmt.name.text;
          const blockStmts =
            stmt.body && ts.isModuleBlock(stmt.body) ? Array.from(stmt.body.statements) : [];
          const blockImplicit = !blockHasExplicitExports(blockStmts);
          emitScope(blockStmts, blockModSpec, [], true, blockImplicit, null);
        } else if (ts.isIdentifier(stmt.name)) {
          const { names, blockStmts } = unwrapNamespace(stmt);
          const rootNsName = names[0];
          const exports = getRuntimeExports(
            stmt,
            rootNsName,
            isExportedScope,
            implicitExport,
            namedExports
          );
          const childNsChain = [...nsChain, ...names];
          if (exports.length === 0) {
            // Non-exported namespace: emit only type members (zero runtime imports).
            emitScope(blockStmts, modSpec, childNsChain, false, false, null);
          } else {
            for (const entry of exports) {
              // Build nested namespace accessors for e.g. `export namespace A.B`.
              let curNsInfo = nsInfo;
              let curChain = [...nsChain];
              for (let i = 0; i < names.length; i++) {
                const segName = i === 0 ? entry.exportedName : names[i];
                const segIsDefault = i === 0 && entry.isDefault;
                curChain = [...curChain, names[i]];
                const nsCacheKey = `${modSpec}::${curChain.join(".")}::${segIsDefault ? "default" : segName}`;
                if (emittedNamespaces.has(nsCacheKey)) {
                  curNsInfo = emittedNamespaces.get(nsCacheKey);
                  continue;
                }
                const nsTypeName = allocUniqueTypeName(`${curChain.join("_")}Namespace`);
                const qualNs = curChain.join(".");
                typeLines.push(
                  `#extern(js, type: ${quoteExpStr(`typeof ${qualNs}`)}, extends: collections.JsObject)`
                );
                typeLines.push(`export type ${nsTypeName}`);

                let accessorExpr;
                if (!curNsInfo) {
                  const fnName = allocTopName(
                    escapeTopIdent(segIsDefault ? names[0] : segName)
                  );
                  const attrParts = [
                    `module: ${quoteExpStr(modSpec)}`,
                    segIsDefault ? `default: true` : `name: ${quoteExpStr(segName)}`,
                    `val: true`,
                    `raw: true`,
                  ];
                  bodyLines.push(`#extern(js, ${attrParts.join(", ")})`);
                  bodyLines.push(`export fn ${fnName}() -> ${nsTypeName}`);
                  bodyLines.push(`end`);
                  accessorExpr = fnName;
                } else {
                  const expProp = allocMemberName(curNsInfo.state, segName);
                  bodyLines.push(`#extern(js, get: ${quoteExpStr(segName)}, raw: true)`);
                  bodyLines.push(
                    `export fn ${curNsInfo.typeName}.${expProp}(self) -> ${nsTypeName}`
                  );
                  bodyLines.push(`end`);
                  accessorExpr = `${curNsInfo.accessorExpr}.${expProp}`;
                }
                curNsInfo = {
                  typeName: nsTypeName,
                  accessorExpr,
                  state: getMemberState(nsTypeName),
                };
                emittedNamespaces.set(nsCacheKey, curNsInfo);
              }
              const blockImplicit = !blockHasExplicitExports(blockStmts);
              emitScope(blockStmts, modSpec, childNsChain, true, blockImplicit, curNsInfo);
            }
          }
        }
      }
    }
  }

  emitScope(Array.from(sf.statements), moduleSpec, [], true, false, null);

  const helperLines = [];
  if (usedHelpers.construct) {
    helperLines.push(`#extern(js, global: "Reflect.construct", raw: true)`);
    helperLines.push(
      `fn _jsConstruct<r>(ctor: collections.JsAny, args: collections.MutArray<collections.JsAny>) -> r`
    );
    helperLines.push(`end`);
  }
  if (usedHelpers.pushArg) {
    helperLines.push(`#extern(js, method: "push", raw: true)`);
    helperLines.push(
      `fn _pushArg<a>(arr: collections.MutArray<collections.JsAny>, value: a)`
    );
    helperLines.push(`end`);
  }
  if (usedHelpers.pushNull) {
    helperLines.push(`#extern(js, method: "push", raw: true, null_none: true)`);
    helperLines.push(
      `fn _pushNull(arr: collections.MutArray<collections.JsAny>, value: Option<collections.JsAny>)`
    );
    helperLines.push(`end`);
  }
  if (usedHelpers.pushUndefined) {
    helperLines.push(`#extern(js, method: "push", raw: true)`);
    helperLines.push(
      `fn _pushUndefined(arr: collections.MutArray<collections.JsAny>, value: Option<collections.JsAny>)`
    );
    helperLines.push(`end`);
  }
  if (usedHelpers.pushSpread) {
    helperLines.push(`#extern(js, method: "push", raw: true, variadic: true)`);
    helperLines.push(
      `fn _pushArgSpread<a>(arr: collections.MutArray<collections.JsAny>, values: collections.MutArray<a>)`
    );
    helperLines.push(`end`);
  }

  const lines = [
    `-- Auto-generated by tools/dts_to_exp.mjs from ${path.basename(fileName)}`,
    `-- Target ESM module: ${quoteExpStr(moduleSpec)}`,
    ``,
    `import collections = ${quoteExpStr(`${webPrefix}/collections`)}`,
    ``,
    ...helperLines,
    ...(helperLines.length > 0 ? [``] : []),
    ...typeLines,
    ``,
    ...bodyLines,
  ];

  return lines.join("\n").replace(/\n{3,}/g, "\n\n") + "\n";
}

// CLI entrypoint
if (process.argv[1] && path.resolve(process.argv[1]) === path.resolve(fileURLToPath(import.meta.url))) {
  const opts = parseArgs(process.argv.slice(2));
  if (!opts.input || !opts.moduleSpec) {
    console.error("Usage: node tools/dts_to_exp.mjs <input.d.ts> --module <pkg> [--out <file.exp>] [--web-prefix <path>]");
    process.exit(1);
  }
  const src = fs.readFileSync(opts.input, "utf8");
  const out = generateExpFromDts(src, opts.moduleSpec, opts.input, opts.webPrefix);
  if (opts.outPath) {
    fs.mkdirSync(path.dirname(path.resolve(opts.outPath)), { recursive: true });
    fs.writeFileSync(opts.outPath, out, "utf8");
    console.log(`Wrote ${opts.outPath} (${out.split("\n").length} lines)`);
  } else {
    process.stdout.write(out);
  }
}
