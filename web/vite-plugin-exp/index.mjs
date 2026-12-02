// Vite & esbuild plugin for compiling .exp files using Exp's native compiler.
// Emits zero-overhead ESM with multi-source Source Map v3, HMR watch tracking,
// and optional TypeScript .d.mts emission.

import { execFileSync } from "node:child_process";
import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

function defaultExpBin() {
  if (process.env.EXP_BIN) return process.env.EXP_BIN;
  let dir = process.cwd();
  for (let i = 0; i < 8; i++) {
    const cand = path.join(dir, "build", "exp");
    if (fs.existsSync(cand)) return cand;
    const parent = path.dirname(dir);
    if (parent === dir) break;
    dir = parent;
  }
  return "exp";
}

function compileExpFile(filePath, options = {}) {
  const expBin = options.expBin || defaultExpBin();
  const absPath = path.resolve(filePath);
  const hash = crypto.createHash("sha256").update(absPath).digest("hex").slice(0, 12);
  const outDir = path.join(options.cacheDir || path.join(os.tmpdir(), "exp-vite-cache"), hash);
  fs.mkdirSync(outDir, { recursive: true });

  const args = ["build", absPath, "--out-dir", outDir];
  if (options.noCache) args.push("--no-cache");

  try {
    execFileSync(expBin, args, { encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] });
  } catch (err) {
    const stderr = err && err.stderr ? err.stderr.toString().trim() : "";
    const stdout = err && err.stdout ? err.stdout.toString().trim() : "";
    throw new Error(stderr || stdout || (err && err.message) || String(err));
  }

  const stem = path.basename(absPath, ".exp");
  const mjsPath = path.join(outDir, `${stem}.mjs`);
  const mapPath = path.join(outDir, `${stem}.mjs.map`);
  const dtsPath = path.join(outDir, `${stem}.d.mts`);

  const code = fs.readFileSync(mjsPath, "utf8");
  let map = null;
  if (fs.existsSync(mapPath)) {
    map = JSON.parse(fs.readFileSync(mapPath, "utf8"));
  }
  const dts = fs.existsSync(dtsPath) ? fs.readFileSync(dtsPath, "utf8") : null;
  const watchFiles = [];
  if (map && Array.isArray(map.sources)) {
    for (const s of map.sources) {
      if (typeof s === "string" && s.endsWith(".exp")) {
        const resolved = path.isAbsolute(s) ? s : path.resolve(path.dirname(absPath), s);
        if (fs.existsSync(resolved)) watchFiles.push(resolved);
      }
    }
  }
  return { code, map, dts, watchFiles };
}

export function expPlugin(options = {}) {
  return {
    name: "vite-plugin-exp",
    enforce: "pre",
    resolveId(source, importer) {
      if (source.endsWith(".exp")) {
        if (path.isAbsolute(source)) return source;
        if (importer) return path.resolve(path.dirname(importer), source);
        return path.resolve(source);
      }
      return null;
    },
    load(id) {
      const cleanId = id.split("?")[0];
      if (!cleanId.endsWith(".exp")) return null;
      const compiled = compileExpFile(cleanId, options);
      for (const wf of compiled.watchFiles) {
        if (wf !== cleanId) this.addWatchFile(wf);
      }
      return {
        code: compiled.code,
        map: compiled.map,
      };
    },
  };
}

export function expEsbuildPlugin(options = {}) {
  return {
    name: "esbuild-plugin-exp",
    setup(build) {
      build.onLoad({ filter: /\.exp$/ }, (args) => {
        const compiled = compileExpFile(args.path, options);
        let contents = compiled.code;
        if (compiled.map) {
          const b64 = Buffer.from(JSON.stringify(compiled.map), "utf8").toString("base64");
          const inlineComment = `//# sourceMappingURL=data:application/json;base64,${b64}`;
          if (/\/\/# sourceMappingURL=.*$/m.test(contents)) {
            contents = contents.replace(/\/\/# sourceMappingURL=.*$/m, inlineComment);
          } else {
            contents = `${contents}\n${inlineComment}`;
          }
        }
        return {
          contents,
          loader: "js",
          resolveDir: path.dirname(args.path),
          watchFiles: compiled.watchFiles,
        };
      });
    },
  };
}

export default expPlugin;
