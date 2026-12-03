# Proposed Update to `SCOPE.md` (Odin-Powered Compile-Time Macros)

**Status:** Proposal for Project Owner Approval  
**Note:** Per `SCOPE.md §Changing this file` ("Only the project owner changes this file"), `SCOPE.md` itself has **not** been modified. Upon owner approval, the diff in §2 below should be applied to `SCOPE.md`.

---

## 1. Conflict Analysis Against Existing `SCOPE.md` Decisions

Before extending scope, every existing clause in `SCOPE.md` and `EXP_STYLE.md` was audited for potential conflict:

### 1.1 Conflict 1 — Excluded: "Custom bytecode VM, JIT tiers and live-fiber hot reload"
- **Existing wording (`SCOPE.md` line 34):**
  > "Custom bytecode VM, JIT tiers and live-fiber hot reload. Exp compiles to target backends rather than shipping an embedded VM runtime or C embedding ABI; `T0` exists strictly as the semantic oracle for differential testing."
- **Tension:** Our recommended macro execution architecture (`MACRO_ARCHITECTURE.md §1`, Option 4) embeds a small pure-Odin **Wasm32 sandbox VM** (`src/wasm_vm/`, ~3,500 LOC, ~150–220 KB stripped) strictly inside the **compiler host** to execute third-party Odin macros deterministically and safely.
- **Why this is NOT a violation of intent — and the alternative if the owner rejects it:**
  - The original exclusion rejected shipping a **runtime application VM** for `.exp` user programs (which still compile directly to zero-overhead JS and C99 with zero VM runtime).
  - The embedded Wasm32 VM executes **compile-time macros only** and is never linked into emitted application code (`M2 = 0 B`).
  - **Alternative if the owner prefers zero VM inside `exp`:** We can ship Option 2 (isolated native Odin subprocess worker communicating over the **exact same `exp_macro_abi_v1` binary ABI**) as the default executor instead. Tradeoffs documented in `MACRO_ARCHITECTURE.md §1`: eliminates `src/wasm_vm/`, but requires OS-specific sandboxes (Landlock/Seatbelt/AppContainer), loses deterministic instruction fuel metering, loses browser `exp.wasm` macro execution, and requires consumers to either have Odin installed or fetch OS×arch native macro binaries.
- **Decision required from owner:** Approve **Option 4 (Pure-Odin Wasm32 Sandbox VM default + optional native worker)** OR select **Option 2 (Native Subprocess Worker only)** before Phase P1 starts.

### 1.2 Tension 2 — Excluded: "LLVM and non-Odin compiler dependencies"
- **Existing wording (`SCOPE.md` line 37):**
  > "LLVM and non-Odin compiler dependencies. The `exp` compiler is pure Odin with no LLVM or C++ toolchain dependency."
- **Audit result:** **Preserved for `exp` itself.** Neither `exp`, `src/wasm_vm/`, nor `src/macro_host/` introduces any LLVM, Rust, C++, or third-party C library dependency (no Wasmtime, no Wasmer, no WAMR). `exp` stays 100% pure Odin and stays inside `B14 ≤ 4 MB`.
- **Nuance to clarify explicitly in `SCOPE.md`:** Macro *authors* compile their Odin macro packages using the `odin` compiler (which internally uses LLVM), while *consumers* of prebuilt `.wasm` macro packages and the `exp` compiler itself have zero LLVM or Odin runtime dependency.

### 1.3 Audit 3 — Excluded: "Built-in UI framework or DOM renderer"
- **Existing wording (`SCOPE.md` line 35):**
  > "Built-in UI framework or DOM renderer. Exp provides typed JS interop to target DOM, React, Solid or any host UI library without shipping its own renderer."
- **Audit result:** **Fully preserved.** No UI concepts, reactive primitives, DOM APIs, CSS, or layout logic enter the `exp` compiler frontend or Core IR. EXP UI (`exp/ui`) lives strictly as an **external validation package** authored using the public Odin Macro SDK and standard `#extern` bindings.

### 1.4 Audit 4 — `LANGUAGE.md` Surface Syntax & Zero-Keyword Budget
- **Existing wording (`SCOPE.md` line 9):** Every construct in `LANGUAGE.md` is required and tracked in `features.json`.
- **Delta:** Four minimal grammar additions (`#mod.attr`, member attributes, `#mod.macro!(...)`, `#macro(...)` declaration directive) with **0 new keywords** and 100% backward compatibility. `LANGUAGE.md` and `tools/gen_features.py` will be updated in lockstep once approved.

### 1.5 Audit 5 — `EXP_STYLE.md §2` Budgets (`B1`–`B20`)
- **Audit result:** Zero existing budgets are weakened. Twelve new macro and UI validation budgets (`M1`–`M12`) are proposed in `MACRO_PERFORMANCE.md` and added to `benchmarks/floors.json`.

---

## 2. Proposed Patch to `SCOPE.md`

```diff
--- a/SCOPE.md
+++ b/SCOPE.md
@@ -17,6 +17,12 @@
    - Swappable handlers and deterministic virtual-clock testing (`exp test`), corresponding to Effect-TS `TestClock` and test layers.
    - Flat composition (`use`, `do` blocks, method chaining) without generator/pipe boilerplate.
 5. **Conformance matrix (`features.json`).** A script generates `features.json` from the sections of `LANGUAGE.md`, the Effect-TS parity scenarios, the JS interop contract and the zero-overhead lowering invariants. Each entry lists its required differential tests (`T0` vs JS), negative type/effect tests, `.d.ts` strict-check tests and emitted-code assertions, with status: passing, failing, not started or excluded. Agents do not edit `features.json` by hand.
+6. **Odin-powered compile-time macros (`MACROS.md`, `MACRO_ARCHITECTURE.md`).** General-purpose, extensible compile-time macros authored in Odin against a versioned public SDK (`sdk/odin/exp_macro/`), executing in a deterministic, capability-sandboxed compile-time host across three explicit phases (syntax expansion, semantic expansion/validation, and target/call-site specialization). All macro output passes through full Exp semantic checking, Core IR verification, and `T0` differential validation, with zero macro runtime bytes emitted into target code and zero domain-specific UI/framework logic inside the compiler.
@@ -32,10 +38,10 @@
 - **Legacy JavaScript targets.** Emitted JavaScript targets ES2022+ ESM only. No ES5 downleveling, no CommonJS output, no legacy browser polyfills and no `var`/IIFE wrappers.
 - **JavaScript bundling, minification and npm package management.** Exp emits clean, tree-shakeable ESM `.js`, `.js.map` and `.d.ts` files. Users use existing JS ecosystem tools (Vite, esbuild, Rolldown, Bun, pnpm) for bundling, minifying and npm dependencies.
-- **Custom bytecode VM, JIT tiers and live-fiber hot reload.** Exp compiles to target backends rather than shipping an embedded VM runtime or C embedding ABI; `T0` exists strictly as the semantic oracle for differential testing.
-- **Built-in UI framework or DOM renderer.** Exp provides typed JS interop to target DOM, React, Solid or any host UI library without shipping its own renderer.
+- **Application runtime bytecode VM, JIT tiers and live-fiber hot reload.** Exp compiles user programs directly to target backends rather than shipping a runtime VM or C embedding ABI; `T0` exists strictly as the semantic oracle for differential testing. (Note: a compact, pure-Odin compile-time Wasm32 sandbox inside the `exp` compiler host for executing third-party Odin macros is permitted and never emitted into application output.)
+- **Built-in UI framework or DOM renderer inside the compiler.** The `exp` compiler contains no hardcoded UI, DOM, reactive, or layout concepts. UI frameworks (including the external `exp/ui` validation package) are ordinary external Exp modules built on the public macro SDK and typed `#extern` bindings.
 - **Shared-memory multi-threaded parallelism in the JavaScript backend.** `Parallel.map` is outside single-realm JS semantics; in the JS backend it does not require `SharedArrayBuffer` worker pools or cross-thread object sharing.
-- **LLVM and non-Odin compiler dependencies.** The `exp` compiler is pure Odin with no LLVM or C++ toolchain dependency.
+- **LLVM and non-Odin compiler dependencies in `exp`.** The `exp` compiler binary remains pure Odin with no LLVM, Rust, or C++ library dependency. (Macro authors use the `odin` toolchain to compile Odin macro packages into portable `.wasm` artifacts; consumers of prebuilt macro packages require no Odin or LLVM installation.)
@@ -47,6 +53,8 @@
 3. **Colorless async, structured concurrency and JS/TS interop.** ...
 4. **Toolchain, agent workflow, incremental compiler and full Effect-TS parity.** ...
 5. **Interchangeable backend proof.** A second backend (target confirmed by the project owner, such as WebAssembly or native C/machine code) built over the unchanged Core IR, verifying zero JavaScript-specific leakage in the frontend or Core IR.
+6. **Odin-powered compile-time macros & SDK.** Surface `#attr` / `#path!(...)` / `#macro(...)` grammar, pure-Odin Wasm32 sandboxed macro host, versioned Odin Macro SDK, three-phase expansion (syntax, semantic transform/validation, target/handler specialization), hygiene, capability security (`exp.toml` + `exp.macros.lock`), incremental macro caching, and LSP/SourceMap/`.d.mts` integration (`M1`–`M7`).
+7. **External EXP UI validation package (`exp/ui`).** External package built exclusively on the public Odin Macro SDK and Exp algebraic effects (including Signals in Services), validating zero-portability-tax web DOM (`M8`–`M11`), SSR (`M12`), and multi-target (`ui=aether` C99) code generation against hand-written Vanilla JS, SolidJS, Svelte 5, and Effect UI.
```

---

## 3. Open Owner Decisions Before Implementation Starts

1. **Macro Execution Default (`MACRO_ARCHITECTURE.md §1`):**
   - **(Recommended)** Option 4: Pure-Odin Wasm32 sandbox VM inside `exp` (default) + unified `exp_macro_abi_v1` + native `odin test` harness & optional `--macro-exec=native`.
   - Option 2 alternative: Native subprocess worker only (zero VM in `exp`, OS-specific sandboxes, requires Odin or OS×arch prebuilt binaries).
2. **Freestanding Macro Invocation Syntax (`MACROS.md §2.4`):**
   - **(Recommended)** `#mod.macro!(args)` / `#mod.macro! do ... end` (LL(1) unambiguous at top level and in expressions, 0 new keywords) alongside `#mod.attr` / `#derive(...)` for attached attributes.
3. **Target Configuration Flags (`MACRO_ARCHITECTURE.md §6`):**
   - Confirm `--cfg key=value` (e.g., `--cfg ui=web`, `--cfg ui=aether`) + `[target]` in `exp.toml` as the general-purpose domain-target configuration mechanism.
