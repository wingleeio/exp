# Exp Macro System Architecture

**Status:** Draft for Project Owner Review (Tier-2 Foundational Design, `EXP_STYLE.md §1.12`)  
**Companion Documents:** `MACROS.md`, `MACRO_EXAMPLES.md`, `MACRO_PERFORMANCE.md`, `SCOPE_PROPOSAL.md`, `MACRO_IMPLEMENTATION_PLAN.md`

This document defines how Odin-authored compile-time macros integrate into the pure-Odin `exp` compiler without compromising soundness, security, determinism, incremental latency (`B9`, `B10`), long-lived LSP memory (`B12`), binary size (`B14`), or zero external native dependencies (`EXP_STYLE.md §16.1`).

---

## 1. Execution Model Survey and Tradeoff Analysis

Macro systems fail in practice along four axes: **security** (arbitrary code execution during `lsp` / `check`), **determinism** (host leaks breaking incremental caches), **distribution** (requiring every consumer to have a matching host compiler), and **latency** (process-spawn or serialization overhead blowing edit-loop budgets `B9`/`B10`).

We evaluate four architectures for executing Odin-authored macros:

### Option 1: In-Process Native Shared Libraries (`odin build -build-mode:shared` + `dlopen`)
- **Mechanism:** Compile macro packages to `.so`/`.dylib`/`.dll`, `dlopen` into `exp`, call exported C-ABI entry points.
- **Estimated Ceiling:** Lowest call latency (~1–10 µs).
- **Fatal Drawbacks:**
  1. **Zero sandboxing:** Third-party macros inherit full OS credentials (filesystem, network, SSH keys, env) and direct read/write access to `exp`'s compiler arenas. Unacceptable during `exp check` or `exp lsp` on untrusted repos.
  2. **Zero fault or memory isolation:** A panic, segfault, or allocator leak inside a macro crashes `exp lsp` or permanently bloats resident memory (`B12`). Duplicate Odin `runtime` globals across `.so` boundaries cause subtle TLS/context hazards.
  3. **Non-portable:** Fails inside browser `site/public/exp.wasm`, requires per-(OS, arch) prebuilt binaries or forcing every end-user to install a version-matched Odin toolchain.
- **Verdict:** **Rejected.** Unsound security and reliability model.

### Option 2: Isolated Native Subprocess Worker (`exp-macro-host` over Binary IPC)
- **Mechanism:** Compile each macro package to a native Odin executable (`~/.cache/exp/macros/<hash>/host`), keep a persistent per-session worker process alive, communicate via binary framed IPC over pipes or shared memory, and apply OS sandboxes (`seccomp-bpf` + Landlock on Linux, Seatbelt on macOS, AppContainer + Job Objects on Windows).
- **Estimated Ceiling:** High throughput (~5–80 µs/RPC when persistent, full native CPU speed).
- **Tradeoffs:**
  - Good crash and RSS isolation (worker can be killed on OOM/timeout).
  - **Fragile cross-OS sandboxing:** Three separate OS sandbox backends; macOS Seatbelt (`sandbox_init`) is formally deprecated; Linux containers/CI runners frequently disable Landlock or user namespaces, silently degrading sandboxing.
  - **Poor consumer portability:** Consumers still need either an OS×arch matrix of native binaries or a local Odin compiler installation; cannot run in browser `exp.wasm`.
  - **No deterministic fuel metering:** Wall-clock timeouts are nondeterministic across fast vs slow CI machines (`EXP_STYLE.md §18.2`).
- **Verdict:** **Rejected as default; retained as optional `--macro-exec=native` developer/trusted fast path over the exact same binary ABI.**

### Option 3: Exp-Authored Macros Evaluated on `T0`
- **Mechanism:** Write macros in `.exp` instead of Odin and interpret them with `src/t0/`.
- **Tradeoffs:**
  - Single language for authors; reuses `T0`.
  - Violates the Odin-macro requirement and forces `T0` (a definitional semantic oracle, `SCOPE.md`) to carry production compiler-plugin workloads. External optimizing compilers (e.g., EXP UI targeting Web DOM, Aether, iOS, Android; CSS/SQL/Proto parsers) benefit enormously from Odin's arenas, bitsets, manual layouts, and mature core libraries.
- **Verdict:** **Rejected.** Keeps `T0` pure as the definitional semantic oracle.

### Option 4 (Selected): Sandboxed `freestanding_wasm32` Odin Macros + Pure-Odin Wasm32 VM + Unified Binary ABI (`exp_macro_abi_v1`)
- **Mechanism:**
  - Macro authors write idiomatic Odin against the versioned `exp:macro_sdk` package.
  - Macros compile with `odin build <pkg> -target:freestanding_wasm32 -o:size` into a single portable, deterministic `.wasm` artifact (~30–180 KB) — the exact same Odin `wasm32` toolchain already proven in this repository (`src/wasm/main.odin` -> `site/public/exp.wasm`).
  - `exp` embeds a compact, zero-dependency **pure-Odin Wasm32 VM** (`src/wasm_vm/`, ~3,500 LOC Odin, ~150–220 KB stripped binary delta) supporting Wasm 1.0 + LLVM's standard Odin codegen features (`sign-ext`, `bulk-memory`, `nontrapping-fptoint`, `mutable-globals`).
  - Both the Wasm32 VM and the optional native test/worker harness speak **one identical versioned binary protocol (`exp_macro_abi_v1`)**.

#### Comparison Matrix

| Criterion | Opt 1: Native `.so` | Opt 2: Native Subprocess | Opt 3: Exp on `T0` | **Opt 4: Odin -> Wasm32 (Pure-Odin VM)** |
|---|---|---|---|---|
| **Airtight cross-OS sandbox** | None | Fragile (3 OS backends) | Partial | **Mathematical (0 ambient imports)** |
| **Deterministic fuel / termination** | No | No (wall-clock only) | Fuel only | **Exact instruction fuel + mem cap** |
| **100% cross-OS determinism** | No | No | Yes | **Yes (no clock/RNG/OS calls)** |
| **Consumer needs Odin installed?** | Yes (or OS×arch) | Yes (or OS×arch) | No | **No (single portable `.wasm`)** |
| **Works in browser `exp.wasm`?** | No | No | Yes | **Yes (native browser Wasm JIT)** |
| **Zero external deps in `exp` (`§16.1`)** | Yes | Yes | Yes | **Yes (pure Odin VM)** |
| **`exp` binary size (`B14 ≤ 4 MB`)** | +20 KB | +60 KB | +0 KB | **+150–220 KB (well inside 4 MB)** |
| **Cold module load + instance reset** | ~1 ms / 1 µs | ~8 ms spawn / 50 µs | 0 ms | **~0.4 ms decode / < 5 µs reset** |
| **Typical macro invocation (cold)** | ~0.02 ms | ~0.10 ms | ~2–10 ms | **~0.10–0.80 ms (0 µs cached)** |
| **Native Odin debugging (`odin test`)** | Hard | Good | N/A | **First-class via `exp_macro/testing`** |

**Why Option 4 wins on ceiling (`EXP_STYLE.md §1.11`):**
1. **No security ceiling:** A `freestanding_wasm32` module imports ONLY `exp_macro_abi_v1` host functions. It physically cannot touch sockets, files, env vars, clocks, or compiler memory unless explicitly authorized through a capability-checked host import.
2. **No portability ceiling:** One `.wasm` binary runs identically on Linux, macOS, Windows, ARM64/x86_64 CI containers, and inside `site/public/exp.wasm` (using the browser's own Wasm engine). End-users consuming `exp/ui` never need to install Odin.
3. **No performance ceiling:** For typical macro workloads (10k–150k Wasm ops), a compact pure-Odin register/threaded-bytecode Wasm32 interpreter runs in **0.08–0.8 ms** cold and **< 5 µs** on incremental cache hit. Crucially, because the ABI is pure Wasm32, if a future workload ever demands faster cold macro throughput, `src/wasm_vm/` can transparently add a pure-Odin single-pass baseline JIT (x86_64/arm64) or run trusted local macros via `--macro-exec=native` **without changing a single line of the Odin Macro SDK or any published `.wasm` artifact**.

> **Note on `SCOPE.md`:** `SCOPE.md` currently excludes a "custom bytecode VM" (written to prevent building a runtime execution VM for Exp applications). `SCOPE_PROPOSAL.md` explicitly surfaces this distinction for owner approval before implementation, and notes that Option 2 (native subprocess only) remains cleanly pluggable behind the identical `exp_macro_abi_v1` transport if the owner prefers zero VM inside `exp`.

---

## 2. Compiler Pipeline Integration

Macros integrate cleanly into the existing package structure (`src/`) without breaking any existing package boundaries or `EXP_STYLE.md §8.2` ("Compiler passes are pure functions of their inputs; I/O lives in `src/driver/`"):

### 2.1 New Packages

```
src/
├── wasm_vm/                 -- Pure-Odin Wasm32 decoder, validator, bounded VM with fuel + memory cap
│   ├── module.odin          -- Binary section parser + structural/type validator
│   ├── vm.odin              -- Explicit-stack VM (no host recursion, deterministic fuel metering)
│   ├── memory.odin          -- Virtual_Arena-backed linear memory with page decommit (B12)
│   └── wasm_vm_test.odin    -- Wasm spec core tests + adversarial OOB/fuel/trap tests
├── macro_host/              -- Compiler-side macro orchestration, ABI codec, hygiene, cache
│   ├── abi.odin             -- Versioned exp_macro_abi_v1 binary encoder/decoder
│   ├── host.odin            -- Macro_Host_Engine (Wasm32 default + optional native IPC transport)
│   ├── policy.odin          -- Capability enforcement (exp.toml + exp.macros.lock SHA-256)
│   ├── expand_syntax.odin   -- Phase 1 deterministic worklist & AST splicing
│   ├── expand_sema.odin     -- Phase 2A SCC transform/recheck + Phase 2B read-only validation
│   ├── expand_spec.odin     -- Phase 3 call-site & static-handler specialization
│   └── cache.odin           -- Content-addressed macro expansion cache (memory + disk)
sdk/
└── odin/
    └── exp_macro/           -- Public versioned Odin Macro SDK (external-facing, zero compiler internals)
        ├── abi.odin         -- Wire-format mirror of exp_macro_abi_v1 (ABI_VERSION = 1)
        ├── ast.odin         -- Read-only AST view + ergonomic Arena AST Builder + Hygiene helpers
        ├── sema.odin        -- Read-only Type, Effect Row, Error Set, Escape, Affine & Trait queries
        ├── target.odin      -- Target_Config (backend, ui_target, profile, features)
        ├── diag.odin        -- Diagnostic + Machine-Applicable Text_Edit builder
        ├── caps.odin        -- Capability-gated read_file / read_env helpers
        ├── entry.odin       -- Wasm32 + Native entry-point registration shim
        └── testing/         -- Native `odin test` harness (compile-free unit testing of macros)
```

### 2.2 Changes to Existing Compiler Packages (Minimal, Zero Overhead When Unused)

| Package | Changes | Overhead on 0-Macro Modules |
|---|---|---|
| `src/base/ids.odin` | Add `Expansion_Id :: distinct u32`, `Syntax_Ctx_Id :: distinct u32`, `Macro_Def_Id :: distinct u32`. | 0 bytes |
| `src/base/diag.odin` | Add `E0070`–`E0080` and `W0011`, plus optional `macro_code: string` & `expansion_note` on `Diagnostic`. | 0 bytes on clean checks |
| `src/base/counters.odin` | Add `macro_invocations`, `macro_cache_hits`, `macro_wasm_fuel_used`, `macro_ast_nodes_emitted`, `macro_rechecks` to `Work_Counters`. | 0 increments |
| `src/ast/kinds.odin`, `pool.odin` | Add `.Macro_Invoke` AST node; add **cold optional side tables** `macro_origins: []Node_Provenance` and `syntax_ctxs: []Syntax_Ctx` (left `nil` when `expansion_count == 0`, `EXP_STYLE.md §6.1`). | **0 bytes allocated** |
| `src/parser/decl.odin`, `expr.odin` | Parse dotted `#mod.attr`, member attrs on fields/ctors/ops/sigs, and `#mod.macro!(args) do ... end`. | ~1 branch on `#` token |
| `src/fmt/` | Canonical formatting for qualified `#mod.attr`, member attrs, and `#mod.macro!(...)`. | 0 |
| `src/sema/` | Register `#macro(...)` declarations (`Macro_Def`); honor `Syntax_Ctx_Id` in `resolve.odin` (fast path `ctx == 0` skips hygiene table completely); expose read-only query bridge for Phase 2/3; support targeted single-SCC re-inference after Phase 2A signature changes. | 1 integer check (`ctx == 0`) |
| `src/core_ir/`, `src/t0/`, `src/js_backend/`, `src/c_backend/` | **UNCHANGED semantic contract!** Core IR remains 100% portable and macro-free; `T0`, JS, and C99 receive normal verified `Core_Module` with preserved `Core_Origin` spans for Source Map v3. | **0** |
| `src/driver/`, `src/incremental/`, `src/server/` | Load `exp.toml`/`exp.macros.lock` at driver boundary (`§8.2`), attach `Macro_Host_Engine` to `Compile_Session` / `Workspace` / `Lsp_Server`, run Phase 1/2/3, record macro artifact & read-file hashes in `Build_Input_Hash` and `Module_Workspace_Slab`, decommit Wasm arenas between peak workloads (`B12`). | 0 when workspace declares no macros |

---

## 3. Versioned Odin Macro SDK (`sdk/odin/exp_macro/`)

The compiler NEVER exposes `^ast.Ast_Module`, `^sema.Sema`, or internal pool pointers to macros. Macros interact exclusively with a stable, versioned SDK backed by `exp_macro_abi_v1`.

### 3.1 Binary ABI & Memory Contract (`exp_macro_abi_v1`)

Inside the Wasm32 module, the SDK exports four tiny C-ABI entrypoints:
- `exp_macro_abi_version() -> u32` (must return `1`)
- `exp_macro_manifest(out_ptr: ^u32, out_len: ^u32)` (returns static manifest: exported macro entry names, expected phases, declared capabilities)
- `exp_macro_alloc(size: u32, align: u32) -> rawptr` (allocates from the macro's resettable bump arena)
- `exp_macro_invoke(entry_id: u32, req_ptr: rawptr, req_len: u32, out_ptr: ^u32, out_len: ^u32) -> u32`

The host (`src/macro_host/`) provides a minimal set of deterministic host imports (all taking linear-memory slices, strictly bounds-checked):
- `host_query_sema(query_ptr, query_len, resp_ptr_out, resp_len_out) -> u32` (Phase 2/3 lazy semantic queries — avoids serializing the entire module's type table when a macro only inspects 3 symbols!)
- `host_read_file(path_ptr, path_len, out_ptr, out_len) -> u32` (only succeeds if `read_files` capability allows path; automatically hashes file into incremental cache key!)
- `host_read_env(key_ptr, key_len, out_ptr, out_len) -> u32` (only succeeds if `read_env` capability allows key; automatically hashes key+value into cache key!)
- `host_parse_exp_fragment(src_ptr, src_len, mode: u32, out_ptr, out_len) -> u32` (lets macros use the compiler's **real** parser for verified quasiquotation without duplicating an Exp parser in every macro!)

**Why lazy `host_query_sema` + compact binary AST snapshots beat monolithic JSON/Protobuf dumps:**
- A module importing `stdlib/web/` has thousands of symbols; eagerly serializing the whole `Sema` table would destroy `B9 ≤ 5 ms`.
- Instead, the initial request contains ONLY the compact binary AST slice of the target declaration + invocation args + `Target_Config` (typically 200 B – 4 KB, encoded linearly in ~2 µs).
- Semantic queries (`get_node_type(node_id)`, `get_fn_effects(fn_sym)`, `get_struct_fields(type_id)`, `is_subtype(a, b)`, `get_escape_mode(node_id)`, `get_static_handler(eff_id)`) run lazily over the host bridge AND every query result is hashed into a **semantic dependency fingerprint** (`sema_deps_hash`) for exact incremental cache invalidation!

### 3.2 Ergonomic Odin SDK Surface

```odin
package exp_macro

// Context passed to every Odin macro entrypoint
Context :: struct {
    arena:        mem.Allocator,  // Reset automatically after each invocation
    phase:        Phase,          // .Syntax, .Semantic_Transform, .Semantic_Validate, .Specialize
    target:       Target_Config,  // backend (.Js | .C), ui (.Web | .Aether | .Ios | .Android | .Ssr), profile
    call_span:    Span,           // Span of the invoking #attr or #macro!
    macro_module: Module_Ref,     // Defining module for Def_Site hygienic references
    // Opaque host query state (never raw compiler pointers)
}

// 1. Read-only AST inspection
ast_kind        :: proc(ctx: ^Context, id: Ast_Node) -> Ast_Kind
ast_span        :: proc(ctx: ^Context, id: Ast_Node) -> Span
ast_fn_decl     :: proc(ctx: ^Context, id: Ast_Node) -> Fn_Decl_View
ast_struct_decl :: proc(ctx: ^Context, id: Ast_Node) -> Struct_Decl_View
ast_enum_decl   :: proc(ctx: ^Context, id: Ast_Node) -> Enum_Decl_View
ast_attrs       :: proc(ctx: ^Context, id: Ast_Node) -> []Attr_View
ast_call_args   :: proc(ctx: ^Context, id: Ast_Node) -> []Arg_View

// 2. Hygienic AST construction (typed builder + checked quasiquote)
ident_hygienic  :: proc(ctx: ^Context, base_name: string, span: Span = {}) -> Ident // Def_Site
ident_call_site :: proc(ctx: ^Context, name: string, span: Span = {}) -> Ident      // Call_Site
ref_self_module :: proc(ctx: ^Context, export_name: string, span: Span = {}) -> Expr // Macro's own module
build_fn        :: proc(ctx: ^Context, spec: Fn_Spec) -> Ast_Node
build_struct    :: proc(ctx: ^Context, spec: Struct_Spec) -> Ast_Node
build_effect    :: proc(ctx: ^Context, spec: Effect_Spec) -> Ast_Node
build_handler   :: proc(ctx: ^Context, spec: Handler_Spec) -> Ast_Node
quote_expr      :: proc(ctx: ^Context, tmpl: string, splices: ..Splice) -> (Ast_Node, bool)
quote_decls     :: proc(ctx: ^Context, tmpl: string, splices: ..Splice) -> ([]Ast_Node, bool)

// 3. Semantic & ownership queries (Phase 2 & 3; returns false in Phase 1)
sema_node_type      :: proc(ctx: ^Context, node: Ast_Node) -> (Type_View, bool)
sema_node_res       :: proc(ctx: ^Context, node: Ast_Node) -> (Node_Res_View, bool)
sema_fn_signature   :: proc(ctx: ^Context, sym: Sym_Ref) -> (Fn_Sig_View, bool)
sema_type_info      :: proc(ctx: ^Context, ty: Type_Id) -> (Type_Def_View, bool)
sema_effect_info    :: proc(ctx: ^Context, eff: Eff_Id) -> (Eff_Def_View, bool)
sema_escape_mode    :: proc(ctx: ^Context, node: Ast_Node) -> (Escape_Mode, bool)
sema_local_info     :: proc(ctx: ^Context, sym: Local_Ref) -> (Local_View, bool) // is_affine, is_mutated, escape
sema_implements     :: proc(ctx: ^Context, ty: Type_Id, trait_sym: Sym_Ref) -> bool
sema_is_subtype     :: proc(ctx: ^Context, sub: Type_Id, sup: Type_Id) -> bool
sema_is_const_expr  :: proc(ctx: ^Context, node: Ast_Node) -> (Const_Val, bool)
sema_static_handler :: proc(ctx: ^Context, eff: Eff_Id) -> (Static_Handler_View, bool) // Phase 3

// 4. Diagnostics & machine-applicable fixes
emit_error   :: proc(ctx: ^Context, code: string, span: Span, msg: string, fixes: ..Text_Edit)
emit_warning :: proc(ctx: ^Context, code: string, span: Span, msg: string, fixes: ..Text_Edit)
emit_note    :: proc(ctx: ^Context, span: Span, msg: string)

// 5. Capability-gated deterministic I/O (requires exp.toml grant; auto-tracked in cache)
read_workspace_file :: proc(ctx: ^Context, rel_path: string) -> ([]u8, Cap_Error)
read_env_var        :: proc(ctx: ^Context, name: string) -> (string, Cap_Error)
```

Notice `quote_expr` / `quote_decls`: macros get BOTH type-safe AST constructors (for zero-overhead programmatic codegen like tight loops over struct fields or UI templates) AND checked quasiquotation powered by `host_parse_exp_fragment` (with hygienic splice placeholders `$name`, `$:expr`, `$:type`, `$:ident`) so complex generated Exp remains readable and guaranteed syntactically valid!

---

## 4. Security and Trust Model

Third-party macros execute code at compile time (including automatically inside `exp lsp` on editor open). Exp enforces defense in depth:

### 4.1 Zero Ambient Authority
- Default macro capability set is **empty (`PURE`)**: AST/Sema input -> AST/Diagnostic output only.
- Inside the `freestanding_wasm32` sandbox, there is no WASI, no `libc`, no syscalls, no ambient clock, and no host memory pointers.

### 4.2 Explicit Project Policy (`exp.toml`) and Integrity Pinning (`exp.macros.lock`)

```toml
# exp.toml
[target]
backend = "js"
ui = "web"          # Domain target read by exp/ui ("web" | "aether" | "ios" | "android" | "ssr")
profile = "release"

[macros]
fuel_limit = 50_000_000        # Max Wasm instructions per invocation (hard ceiling: 200_000_000)
memory_limit_mb = 64           # Max linear memory per Wasm instance (hard ceiling: 128 MB)
allow_local_odin_build = true  # Auto-compile local workspace Odin macros when changed

[macros.permissions."exp/ui"]
# Pure macro package: needs zero I/O permissions
capabilities = []

[macros.permissions."exp/proto"]
capabilities = ["read_files"]
read_files = ["schema/**/*.proto"]

[macros.permissions."exp/env"]
capabilities = ["read_env"]
read_env = ["PUBLIC_*"]
```

```toml
# exp.macros.lock (auto-maintained, reviewed in git / `exp diff`)
[[macro_package]]
module = "exp/ui"
artifact = "packages/exp_ui/macros/ui_macros.wasm"
sha256 = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
abi_version = 1
capabilities = []
```

### 4.3 Hard Sandbox Controls
1. **Hash verification before decode:** Every third-party `.wasm` artifact is verified against `exp.macros.lock` SHA-256 before decoding (`E0080_Macro_Artifact_Integrity`).
2. **Path canonicalization:** `host_read_file` resolves symlinks, rejects absolute paths, rejects `..` escapes outside the workspace root, and checks the resolved path against the package's `read_files` glob allowlist before reading (`E0076_Macro_Capability_Denied`).
3. **Bounded CPU & RAM:** Every Wasm loop back-edge and function entry decrements `fuel_remaining`; hitting `0` aborts cleanly with `E0071_Macro_Fuel_Exceeded`. `memory.grow` beyond `memory_limit_mb` returns `-1` and traps cleanly with `E0077_Macro_Trap`.
4. **Safe inspection mode (`--no-macros` / LSP untrusted workspace):** Editors opening an untrusted repository can start `exp lsp --safe` which disables unapproved third-party macro binaries while preserving syntax, formatting, and non-macro type checking.
5. **Auditability in `exp diff`:** Any PR that adds a new macro package, changes a `.wasm` digest, or expands `read_files`/`read_env` permissions is surfaced prominently in `exp diff` output alongside effect-row changes (`EXP_STYLE.md §13.5`).

---

## 5. Incremental Expansion, Caching, and Memory Discipline

To keep `B9` (`≤ 5 ms` body-only edit on 50k-LOC workspace), `B10` (`≤ 2 ms` no-op rebuild), and `B12` (`≤ 1.25×` LSP steady-state memory) strictly intact:

### 5.1 Content-Addressed Macro Cache Key
Every macro invocation is keyed deterministically by a 128-bit XXH3 digest (`Macro_Cache_Key`):

```odin
Macro_Cache_Key :: struct {
    abi_version:       u32,
    phase:             Macro_Phase,
    macro_wasm_sha256: [32]u8,      // Exact macro binary identity
    entry_id:          u32,
    target_config_h:   u64,         // Backend + UI target + profile + feature flags
    input_ast_h:       u64,         // Canonical AST hash of target decl + macro args (span-insensitive!)
    sema_deps_h:       u64,         // Hash of exact Sema queries answered during Phase 2/3
    cap_inputs_h:      u64,         // Hash of all read_workspace_file / read_env_var results
}
```

**Critical detail — span-insensitive `input_ast_h`:** Editing comments, whitespace, or unrelated functions shifts byte offsets of a macro-annotated declaration. By hashing the canonical AST structure + literal values (and remapping stored output spans by a uniform `span_delta` when the declaration shifts without changing content!), **editing function `B` NEVER re-executes macros on unchanged function `A` in the same file!**

### 5.2 Two-Level Cache & Workspace Integration
1. **In-memory `Workspace` cache (`src/incremental/workspace.odin`):**
   - Decoded Wasm modules (`Compiled_Wasm_Module`) live in a bounded workspace-level LRU cache (default cap: 32 MB) with pooled resettable linear-memory instances (`Virtual_Arena` backed).
   - After a transient compilation peak or 10 s idle (`B12`, `B13`), idle Wasm linear-memory pages above the steady-state floor are **decommitted back to the OS** (`EXP_STYLE.md §4.4`) with zero background threads or polling timers.
   - `Module_Workspace_Slab` records `macro_cache_entries` and `export_sig_hash` (computed *after* Phase 2A), so downstream modules get full early cutoff even when upstream modules use macros.
2. **On-disk build cache (`src/driver/cache.odin`):**
   - `.exp-build-cache` (bumped to `exp-cache-v2`) records every loaded macro `.wasm` digest, `Target_Config` hash, and every `read_workspace_file` path + content hash alongside `.exp` module hashes, guaranteeing `B10` (`≤ 2 ms`, 0 files re-parsed or re-expanded on no-op rebuild).

---

## 6. Separating Language Backends from UI / Domain Targets

A central architectural invariant is keeping **Language Compilation Backends** orthogonal to **Domain / UI Targets**:

| Axis | Examples | Owned By | Controls |
|---|---|---|---|
| **Language Backend** (`--target`) | `js` (ES2022+ ESM), `c` (C99), future `wasm` / native | `exp` compiler (`src/js_backend/`, `src/c_backend/`) | How portable Core IR lowers to executable code, memory layout, ABI, runtime helpers |
| **Domain / UI Target** (`target.ui` in `exp.toml` or `--cfg ui=web`) | `web`, `ssr`, `aether`, `ios`, `android`, `terminal` | External packages (`exp/ui` Odin macros) | Which specialized Exp AST and `#extern` platform bindings the macro emits |

- **No compiler coupling:** `exp` does not hardcode `"web"` or `"aether"` anywhere in `src/sema/` or `src/core_ir/`. It merely passes an opaque, sorted key-value map (`target.cfg: []Config_KV`, e.g., `ui=web`, `ui=aether`, `ui=ios`, `mode=ssr`) plus `target.backend` (`js` | `c`) into `Macro_Context.target` and hashes it into `Macro_Cache_Key`.
- **Single source, independent vertical optimization:**
  - `exp build app.exp --target=js --cfg ui=web` -> `#ui.component` compiles declarative views directly to `<template>` cloning, pointer-walked `Text.data` updates, erased non-escaping local signals, compile-time service capability subscriptions, and hoisted delegated events using `stdlib/web/` `#extern(js, ..., raw: true)`.
  - `exp build app.exp --target=js --cfg ui=ssr` (or Phase 3 specialization inside `handle ... with SsrRenderer, StaticStore`) -> emits direct string-buffer rendering with 0 DOM calls and 0 subscriptions.
  - `exp build app.exp --target=c --cfg ui=aether` -> compiles the **identical `.exp` application** to `#extern(c, ...)` Aether native retained-scene / arena layout / GPU draw-command buffers with zero HTML, zero CSS, and zero DOM concepts.
  - `exp build app.exp --target=c --cfg ui=ios` / `ui=android` -> compiles to native UIKit/CoreAnimation or Android View/JNI pooled bindings.
- **Shared observable semantics:** Regardless of UI target, the application's state transitions, effect rows, error sets, cleanup order, and event semantics are enforced identically by Exp's frontend and verifiable differentially on `T0` using a pure mock renderer handler!

---

## 7. Browser Playground (`site/public/exp.wasm`) Compatibility

Because Odin macros compile to standard `freestanding_wasm32` modules with zero WASI imports:
- In native `exp` CLI/LSP: `src/wasm_vm/` executes `.wasm` macros directly in pure Odin.
- In browser `exp.wasm`: the JS host bridge (`site/src/lib/wasm-compiler.ts`) can instantiate the **exact same `.wasm` macro module** via native `WebAssembly.instantiate` and route `exp_macro_abi_v1` callbacks between `exp.wasm` and the macro `.wasm` — enabling live interactive EXP UI & macro compilation directly in the browser playground with zero server round-trip!
