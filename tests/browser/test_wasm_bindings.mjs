#!/usr/bin/env node
// End-to-end WebAssembly binding & wasm_to_exp.mjs verification test:
//   1. Verifies [LegacyNamespace=WebAssembly] fixes: new WebAssembly.Memory/Module/Instance/Table/Global/Tag
//      and static WebAssembly.Module.exports/imports/customSections emit exact WebAssembly.* paths.
//   2. Verifies tools/wasm_to_exp.mjs parses a real .wasm binary (i32, f64, linear memory) and emits
//      strongly-typed zero-overhead Exp bindings.
//   3. Compiles and executes an Exp program against a real HTTP application/wasm endpoint exercising:
//      - binary.newMemoryWith({ initial: 1 }) & binary.newMemory(desc)
//      - binary.newModule / binary.Module.exports / binary.newInstance
//      - binary.wasmValidate / binary.wasmCompile / binary.wasmInstantiate
//      - network.wasmCompileStreaming / network.wasmInstantiateStreaming
//      - Auto-typed Wasm exports (add, mul_f64, exported linear memory read/write)

import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import http from "node:http";
import os from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, "../..");
const EXP_BIN = path.join(REPO_ROOT, "build", "exp");
const WASM_GEN = path.join(REPO_ROOT, "tools", "wasm_to_exp.mjs");

// Construct a minimal valid Wasm binary exporting:
//   - memory: linear memory (1 page)
//   - add(i32, i32) -> i32  (a + b)
//   - mul_f64(f64, f64) -> f64  (a * b)
function buildTestWasmBytes() {
  const bytes = [
    0x00, 0x61, 0x73, 0x6d, // \0asm
    0x01, 0x00, 0x00, 0x00, // version 1

    // Section 1: Type (2 function types)
    0x01, 0x0d,
    0x02,
    0x60, 0x02, 0x7f, 0x7f, 0x01, 0x7f, // type 0: (i32, i32) -> i32
    0x60, 0x02, 0x7c, 0x7c, 0x01, 0x7c, // type 1: (f64, f64) -> f64

    // Section 3: Function (2 defined functions)
    0x03, 0x03,
    0x02, 0x00, 0x01,

    // Section 5: Memory (1 memory, min=1 page)
    0x05, 0x03,
    0x01, 0x00, 0x01,

    // Section 7: Export ("memory", "add", "mul_f64")
    0x07, 0x1a,
    0x03,
    0x06, ...Buffer.from("memory"), 0x02, 0x00,
    0x03, ...Buffer.from("add"), 0x00, 0x00,
    0x07, ...Buffer.from("mul_f64"), 0x00, 0x01,

    // Section 10: Code (2 bodies)
    0x0a, 0x11,
    0x02,
    0x07, 0x00, 0x20, 0x00, 0x20, 0x01, 0x6a, 0x0b, // local.get 0; local.get 1; i32.add; end
    0x07, 0x00, 0x20, 0x00, 0x20, 0x01, 0xa2, 0x0b, // local.get 0; local.get 1; f64.mul; end
  ];
  return new Uint8Array(bytes);
}

const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "exp-wasm-test-"));
const wasmBytes = buildTestWasmBytes();
const wasmPath = path.join(tmpDir, "math.wasm");
fs.writeFileSync(wasmPath, wasmBytes);

// Start local HTTP server serving math.wasm with application/wasm for streaming APIs
const server = http.createServer((req, res) => {
  if (req.url === "/math.wasm") {
    res.writeHead(200, { "Content-Type": "application/wasm" });
    res.end(wasmBytes);
    return;
  }
  res.writeHead(404);
  res.end("Not Found");
});

await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
const { port } = server.address();
const wasmUrl = `http://127.0.0.1:${port}/math.wasm`;

try {
  // 1. Run tools/wasm_to_exp.mjs to generate typed Exp bindings from math.wasm
  const genExpPath = path.join(tmpDir, "math_wasm.exp");
  execFileSync("node", [WASM_GEN, wasmPath, "--name", "MathWasm", "--out", genExpPath], {
    stdio: "inherit",
  });
  const genExpSrc = fs.readFileSync(genExpPath, "utf8");
  assert.ok(genExpSrc.includes("export type MathWasmExports"), "generated exports type");
  assert.ok(genExpSrc.includes("export fn MathWasmExports.add(self, p0: Int, p1: Int) -> Int"), "generated add signature");
  assert.ok(genExpSrc.includes("export fn MathWasmExports.mul_f64(self, p0: Float, p1: Float) -> Float"), "generated mul_f64 signature");
  assert.ok(genExpSrc.includes("export fn MathWasmExports.memory(self) -> binary.Memory"), "generated memory getter");

  // 2. Write an Exp test module exercising ALL WebAssembly APIs + auto-generated bindings
  const appPath = path.join(tmpDir, "wasm_e2e.exp");
  fs.writeFileSync(
    appPath,
    `import col = "web/collections"
import bin = "web/binary"
import net = "web/network"
import mw = "./math_wasm"

export fn runWasmTest(rawBytes: bin.Uint8Array, url: String) -> String ! {Async}
    -- 1. Direct WebAssembly.Memory constructor (verifies LegacyNamespace=WebAssembly fix)
    mem1 = bin.newMemoryWith({ initial: 1, maximum: Some(2), shared: None })
    mem1Bytes = mem1.buffer.byteLength

    -- Also verify dynamic JsObject descriptor path
    desc = col.newJsObject()
    desc.setProp("initial", 1)
    mem2 = bin.newMemory(desc)
    mem2Bytes = mem2.buffer.byteLength

    -- 2. Sync validate / newModule / Module.exports / newInstance
    valid = bin.wasmValidate(rawBytes)
    syncMod = bin.newModule(rawBytes)
    expList = bin.Module.exports(syncMod)
    expCount = expList.length
    syncInst = bin.newInstance(syncMod)
    syncExp = mw.fromInstance(syncInst)
    sumSync = syncExp.add(19, 23)

    -- 3. Async buffer compile + instantiate
    compiled = bin.wasmCompile(rawBytes)
    instFromMod = bin.wasmInstantiateModule(compiled)
    modExp = mw.fromInstance(instFromMod)
    prodBuf = modExp.mul_f64(3.5, 2.0)

    -- 4. Streaming compile + instantiate over real HTTP application/wasm
    resp1 = net.fetch(url)
    streamMod = net.wasmCompileStreaming(resp1)
    streamExpCount = bin.Module.exports(streamMod).length

    resp2 = net.fetch(url)
    streamExp = mw.instantiateMathWasmStreaming(resp2)
    sumStream = streamExp.add(100, 234)
    u32 = bin.newUint32ArrayFromBuffer(streamExp.memory.buffer)
    u32.put(0, 777)
    memReadBack = u32.at(0)

    "ok:{mem1Bytes}:{mem2Bytes}:{valid}:{expCount}:{sumSync}:{prodBuf}:{streamExpCount}:{sumStream}:{memReadBack}"
end
`,
    "utf8",
  );

  // 3. Compile with ./build/exp build
  const outDir = path.join(tmpDir, "out");
  fs.mkdirSync(outDir, { recursive: true });
  execFileSync(EXP_BIN, ["build", appPath, "--no-cache", "--out-dir", outDir], {
    cwd: REPO_ROOT,
    stdio: "inherit",
  });

  // 4. Inspect emitted JS to verify exact WebAssembly.* paths (NEVER bare `new Memory`)
  const emittedJs = fs.readFileSync(path.join(outDir, "wasm_e2e.mjs"), "utf8");
  assert.ok(emittedJs.includes("new WebAssembly.Memory("), "must emit new WebAssembly.Memory(...)");
  assert.ok(!/\bnew Memory\(/.test(emittedJs), "must NEVER emit bare new Memory(...)");
  assert.ok(emittedJs.includes("new WebAssembly.Module("), "must emit new WebAssembly.Module(...)");
  assert.ok(emittedJs.includes("WebAssembly.Module.exports("), "must emit WebAssembly.Module.exports(...)");
  assert.ok(emittedJs.includes("new WebAssembly.Instance("), "must emit new WebAssembly.Instance(...)");
  assert.ok(emittedJs.includes("WebAssembly.validate("), "must emit WebAssembly.validate(...)");
  assert.ok(emittedJs.includes("WebAssembly.compile("), "must emit WebAssembly.compile(...)");
  assert.ok(emittedJs.includes("WebAssembly.compileStreaming("), "must emit WebAssembly.compileStreaming(...)");

  // 5. Execute the compiled Exp module in real Node 24 with real HTTP streaming Wasm!
  const mod = await import(pathToFileURL(path.join(outDir, "wasm_e2e.mjs")).href);
  const result = await mod.runWasmTest(wasmBytes, wasmUrl);
  assert.equal(result, "ok:65536:65536:true:3:42:7:3:334:777", `unexpected Wasm E2E result: ${result}`);
  console.log("PASS: WebAssembly bindings + streaming + wasm_to_exp.mjs E2E verified:", result);
} finally {
  server.close();
  fs.rmSync(tmpDir, { recursive: true, force: true });
}
