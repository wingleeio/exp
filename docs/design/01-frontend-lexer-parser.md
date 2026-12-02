# Design Note 01: Frontend — Streaming Lexer, Flat Post-Order AST, and Explicit-Stack Parser

**Status:** Phase 1 Design Review — Revision 2 (`EXP_STYLE.md` Rules 1.11–1.14)  
**Scope:** Chunked L1-resident streaming lexing, three-tier string/identifier interning, Rule 4.9 reserved-VA flat post-order AST with cold span/trivia tables, and explicit-stack zero-backtracking Pratt/block/type parsing covering 100% of `LANGUAGE.md §1–§12`, `EXAMPLES.md`, and `exp sig`/`exp fmt`/`exp lsp` round-tripping.  
**Budgets governed:** `B8` (≥ 500,000 LOC/s full single-core pipeline), `B9` (≤ 5 ms incremental body edit on 50k-LOC workspace), `B10` (≤ 2 ms no-op), `B11` (≤ 1.5 KB/LOC peak RSS), `B12` (≤ 1.25× long-lived LSP memory), `B14` (≤ 4 MB stripped Odin binary), `B17` (≤ 70 lines/proc).

---

## 1. Problem Statement and Performance Target

At 3.5 GHz single-core, `B8` allows **7,000 cycles/LOC** for the *entire* pipeline (lex, parse, type/effect/linearity inference, Core IR lowering, JS/SourceMap/`.d.ts` emit), and `B11` allows **1,536 bytes/LOC** peak resident memory across all stages simultaneously. Assuming typical concise `.exp` density of **32 source bytes/LOC** (**6.5 tokens/LOC**, **3.2 AST nodes/LOC**, **1.5 identifier lookups/LOC**), the frontend targets:

- **Cycle floor:** **~350 cycles/LOC** ideal (~10.9 cyc/B → **~10.0 M LOC/s**), **~575–700 cycles/LOC** conservative real-world (~18–22 cyc/B → **~5.0–6.1 M LOC/s**), consuming **≤ 10% of `B8`**.
- **Memory floor:** **~118 B/LOC live** in `compilation` after parsing (**7.7% of `B11`**) plus **~33 KB O(1)** transient `pass_scratch` (8 KB L1 token ring + 1 KB `long_lens` + 20 KB parser stacks + 4 KB active scratch → **~121–151 B/LOC peak** on 1k–10k LOC modules, zero token retention in `check`/`build`).
- **Incremental `B9` re-parse margin:** At the conservative 5.0 M LOC/s floor, re-lexing and re-parsing a **200-LOC** edited module takes **~0.04 ms** (**125× below** the 5 ms `B9` budget); a **1,000-LOC** module takes **~0.20 ms** (**25× below** `B9`); even a **5,000-LOC** module finishes in **~1.0 ms**.
- **Hard invariants:**
  1. 100% lossless coverage of `LANGUAGE.md §1–§12` and `EXAMPLES.md`, including `exp sig` round-trip parsing (Rule 10.5) and single-parser sharing with `exp fmt`, `exp lsp`, and `exp mcp` (Rule 13.3).
  2. Strict linear $O(N)$ worst-case time, zero backtracking, and bounded explicit stacks on adversarial input (Rules 7.1–7.4).
  3. Zero `context.allocator` heap allocations on hot paths (Rules 5.1, 5.4) and zero lock contention across parallel module workers (Rule 6.2).

---

## 2. Survey of Fastest Existing Frontends (Rule 1.12)

| Compiler / Frontend | Language | Lexer Design | AST Memory Layout | Parser Control Flow | Measured / Known Ceiling vs Exp Budgets |
|---|---|---|---|---|---|
| **Zig (`std.zig.Ast`)** | Zig | Single-pass scanner emitting flat SoA `TokenList` (tag + start offset) | MultiArrayList SoA `Node` table (`u8` tag + `u32` main_token + `8 B` data = 13 B/node) + flat `extra_data: []u32`; zero pointers; spans recomputed lazily from tokens | Recursive descent + Pratt on OS call stack | Closest high-ceiling systems precedent (~5–7 M LOC/s lex+parse); retaining full `TokenList` adds ~32–52 B/LOC and spills L2/L3 on large files; OS recursion violates Rule 7.2. |
| **oxc** | Rust | On-demand streaming 256-entry table + SWAR/SIMD fast-skip; zero-copy slices | Bump-arena (`bumpalo`) pointer tree (`Box<'a, Expr<'a>>`); spans inline in every node | Recursive descent + Pratt with depth counter | Very fast streaming lex+parse (~4–6 M LOC/s), but 8-byte pointers + inline spans yield ~32–48 B/node (~290–390 B/LOC), hurting downstream cache streaming; OS stack recursion violates Rule 7.2. |
| **esbuild** | Go | Single-pass streaming hand-written scanner; zero full-file token buffer | Flat slices + compact structs + integer `Ref` indices; minimal GC pointers | Recursive descent + Pratt with fused scope/symbol binding | Strong throughput (~2.5–4.5 M LOC/s despite Go GC); fusing symbol binding into parse complicates `exp fmt`/LSP separation and uses OS call frames. |
| **ReScript (`res_parser`)** | OCaml | Hand-written byte scanner with zero-alloc lookahead | Heap-allocated OCaml minor-heap Parsetree blocks (header + boxed fields + `Location.t`) | Recursive descent + Pratt with sync recovery | Clean recovery (~1.0–1.8 M LOC/s lex+parse thanks to fast minor-heap bump alloc), but boxed GC blocks cap memory density (~450–650 B/LOC) and L1/L2 locality. |
| **Gleam** | Rust | Hand-written char-stream scanner (`Vec<Token>`) | Heap-boxed enum AST (`Box<UntypedExpr>`, `Vec` children, inline `SrcSpan`) | Recursive descent + Pratt | Ergonomic diagnostics, but per-node `malloc`/`Box`/`Vec` churn caps lex+parse to ~0.5–0.9 M LOC/s (full pipeline ~150–300 k LOC/s) and violates Rules 5.1/5.8. |
| **Koka** | Haskell | Alex + layout pass injecting virtual delimiters | Deeply nested algebraic AST on Haskell GC heap | Combinator parser + layout rewrite | Expressive effect syntax, but thunk/pointer chasing and layout token rewriting sit orders of magnitude below `B8`. |

### Alternatives Evaluated and Rejected Before Final Selection

- **Full-file pre-lexed `[]Token` array (Zig / Gleam style):** Rejected for hot compilation — materializing a 52 B/LOC token buffer spills L1/L2 on files >500 LOC, forces an extra memory round-trip, and adds 52 B/LOC peak RAM. Exp instead streams through an **8 KB L1-resident 512-token ring buffer** carrying `Sym_Id` and parsed numeric payloads inline, beating both full-file tokenizers and oxc's pointer AST.
- **Parser generators (LR/LALR/PEG):** Rejected — poor recovery, awkward handling of Exp's newline continuation, contextual words, `do |x|` blocks, and `match` arm boundaries; state tables bloat binary size (`B14`).
- **Full Red-Green CST (`rowan` / Roslyn style):** Rejected — retaining every whitespace byte and wrapper adds ~2.5–4.0 KB/LOC (violating `B11`). Exp stores cold `Trivia_Entry` (~3.5 B/LOC) **only** when `capture_trivia = true` (`exp fmt`/`exp lsp`), paying 0 bytes/0 cycles in `exp check`/`exp build`.
- **Recursive descent with depth counter:** Rejected — native Odin frames (~160–320 B/frame) waste 10–20× more L1 d-cache than 16-byte explicit stack frames, risk worker-thread stack exhaustion, and violate Rule 7.2.
- **Pointer-linked arena AST (oxc style):** Rejected — 64-bit pointers double child handle width over `u32`, inline spans pollute hot inference cache lines (Rule 6.1), and post-order linear cache streaming is lost.

---

## 3. Execution Floor Estimates for Candidate Designs (Rule 14.10)

Baseline workload: 3.5 GHz single core, 32 B/LOC, 6.5 tokens/LOC, 3.2 AST nodes/LOC, 1.5 identifier lookups/LOC. All throughput numbers below are **frontend-only (lex + intern + parse + AST build)** to compare architectures apples-to-apples.

| Candidate Architecture | Lex + Intern (cyc/B) | Parse + AST Build (cyc/B) | Total Frontend (cyc/B) | Frontend Throughput (LOC/s) | Frontend Memory (B/LOC) | Downstream Cache Impact |
|---|---|---|---|---|---|---|
| **A: Heap-boxed pointer AST + Recursive Descent** (ReScript / Gleam lex+parse class) | 12.0 | 68.0–98.0 | 80.0–110.0 (~2,560–3,520 cyc/LOC) | ~1.0–1.4 M (GC bump) / ~0.5–0.9 M (`malloc`/`Box`; Gleam full pipeline ~150–300 k) | ~480–650 B/LOC | High miss rate (pointer chasing + inline spans) |
| **B: Streaming Lexer + Bump-Arena Pointer AST + Recursive Descent** (oxc class) | 5.5 | 14.5 | 20.0 (~640 cyc/LOC) | ~5.5 M ideal (~3.5–5.0 M real) | ~290–390 B/LOC | Moderate (8 B pointers + inline spans = 32–48 B/node) |
| **C: Full-File `TokenList` + Flat SoA `u32` AST + Recursive Descent** (Zig `std.zig.Ast` class) | 6.0 | 7.5 | 13.5 (~432 cyc/LOC) | ~8.1 M ideal (~4.2–5.2 M real; L2/L3 token spill on large files) | ~170 B/LOC peak; ~150 B/LOC live w/ tokens | Strong SoA density, but full token buffer hurts peak RAM & large-file L2 residency |
| **D (Chosen): Chunked 8 KB L1 Streaming Lexer + Per-Module L1 Interner + Reserved-VA Post-Order SoA `u32` AST + Cold Spans/Trivia + Explicit-Stack Parser** | **4.8** | **6.1** | **10.9 (~350 cyc/LOC)** | **~10.0 M ideal** (**~5.0–6.1 M** conservative real-world floor) | **~118 B/LOC live + 33 KB O(1) scratch** (**~121–151 B/LOC peak**) | Optimal (**10 B/node** fixed hot SoA + **6 B/node** `extra` = **16 B/node**; strict post-order `child < parent`) |

### Component Floor Breakdown (Candidate D)

1. **Chunked L1 streaming lexer (128-token refill batches into 8 KB ring):**
   - Sequential source streaming (32 B/LOC from L1/L2 ≈ 2 cyc/LOC) + 256-entry byte-class table + SWAR 8-byte fast-skip (whitespace, identifiers, `--` comments, plain strings).
   - Inline single-pass identifier hashing + L1-resident per-module `Local_Interner` probe (~1.5 probes/LOC × ~14 cyc L1 hit = ~21 cyc/LOC).
   - Single-pass integer parsing + Eisel-Lemire `f64` conversion (~12 cyc/LOC), writing 6.5 × 16 B `Stream_Token`s strictly into L1 (0 L2/L3 writeback).
   - Subtotal: **~4.8 cyc/B = ~154 cycles/LOC**.
2. **Explicit-stack zero-backtracking parser draining L1 ring:**
   - L1 ring reads (6.5 tokens × ~1 cyc = ~7 cyc/LOC) + zero-lookahead cover-grammar/Pratt/block state steps (~78 cyc/LOC) + 16 B L1 stack frame push/pop (~22 cyc/LOC) + linear post-order appends to reserved/committed SoA arrays (~44 cyc/LOC) + validation/branches (~45 cyc/LOC).
   - Subtotal: **~6.1 cyc/B = ~196 cycles/LOC**.
3. **Total frontend floor:** `154 + 196` = **~350 cycles/LOC** (**~10.9 cyc/B**, **~10.0 M LOC/s** ideal; **~18–22 cyc/B = ~575–700 cyc/LOC → ~5.0–6.1 M LOC/s** real-world floor including branch mispredicts and first-touch OS page faults) — **≤ 10% of `B8`**.

### Peak and Live Memory Breakdown (Candidate D, Check/Build Mode)

| Allocation Region | Lifetime | Sizing Formula | Typical Cost (B/LOC) |
|---|---|---|---|
| Immutable UTF-8 `source` | `compilation` | `source_len_bytes` | 32.0 |
| Hot AST fixed SoA (`kinds` 1 B + `flags` 1 B + `data` 8 B) | `compilation` | 3.2 nodes/LOC × 10 B | 32.0 |
| Hot AST variable (`extra` ~6 B/node + `int_pool`/`fmt_specs`/`str_arena`) | `compilation` | 19.2 + 0.4 + 0.4 + 1.5 | 21.5 |
| Cold `spans: []Byte_Span` (8 B/node, untouched on happy path) | `compilation` | 3.2 nodes/LOC × 8 B | 25.6 |
| Cold `trivia: []Trivia_Entry` (`capture_trivia = false` in check/build) | `compilation` | 0 B (`~3.5 B/LOC` in `fmt`/`lsp`) | 0.0 |
| Per-module `Local_Interner` (zero UTF-8 copy; slices into `source`) | `compilation` | ~0.35 unique idents/LOC × 20 B | 7.0 |
| **Total live after parse** | `compilation` | — | **~118.1 B/LOC (7.7% of `B11`)** |
| Streaming `Lex_Ring` (8 KB) + `long_lens` (1 KB) + `interp_stack` + `ctrl`/`val` stacks (20 KB) + active `list_scratch` (4 KB) | `pass_scratch` | **~33 KB O(1)** (released immediately after parse) | **33 B/LOC @ 1k LOC; 3.3 B/LOC @ 10k LOC** |

### Why Candidate D Has the Highest Ceiling (Rules 1.11, 1.14)

- **Beats oxc/esbuild on memory and downstream locality:** Streaming 8 KB ring matches oxc/esbuild's zero-token-buffer L1 streaming floor while shrinking hot AST working set to **16 B/node** (vs 32–48 B/node in oxc), streaming 2–3× fewer cache lines through HM inference, Maranget lowering, and JS emit.
- **Beats Zig's `std.zig.Ast` on peak RAM and large-file throughput:** Eliminates full-file `TokenList` L2/L3 spill and 52 B/LOC retention; parallel cold `Byte_Span` (25.6 B/LOC) gives O(1) span access without retaining tokens or re-lexing.
- **Strict post-order + lock-free parallelism:** Every node satisfies `u32(child) < u32(parent)` (Rule 6.6), per-module `Local_Interner` eliminates cross-thread lock contention for parallel `B8` (Rule 6.2), and 16-byte explicit stack frames stay L1-resident even at depth 256 while strictly enforcing Rule 7.2.

---

## 4. Core Data Structures, Interning, and Cache Key (Rules 3.6, 6.1–6.7, 9.1–9.3)

All handles are `distinct u32`; all ranges are half-open `[start, end)`.

### 4.1 16-Byte Streaming Token and 8 KB L1 Ring Buffer (`pass_scratch`)

```odin
Node_Id   :: distinct u32
Span_Id   :: distinct u32
Sym_Id    :: distinct u32
Module_Id :: distinct u32

Token_Flag :: enum u8 {
    Leading_Newline,
    Leading_Space,
    Has_Escapes,       // decoded string bytes live in str_arena; payload packs (start_u32, len_u32)
    Long_Length,       // byte_len >= 65_536; len_bytes indexes lex.long_lens[0..<256]
    Max_I64_Plus_One,  // decimal literal is exactly 9223372036854775808 (valid only under unary '-')
    Radix_Literal,     // 0x / 0b / 0o 64-bit bit-pattern integer literal
}
Token_Flags :: bit_set[Token_Flag; u8]

Stream_Token :: struct {
    kind:        Token_Kind,   // u8 (<= 115 variants)
    flags:       Token_Flags,  // u8
    len_bytes:   u16,          // exact byte len if !(.Long_Length in flags); else index into lex.long_lens
    start_bytes: u32,          // byte offset in source
    payload:     u64,          // Sym_Id | parsed u64/i64 int | Eisel-Lemire f64 bits | packed str_arena (start, len) | inline 8B Format_Spec
}
```

- **Zero `Token`/`Sym_Id` contradiction:** Every `Stream_Token` carries its resolved `Sym_Id`, parsed 64-bit integer value, Eisel-Lemire `f64` bit pattern, inline 8-byte `Format_Spec`, or decoded `str_arena` range directly in `payload` — identifier bytes, numeric digits, and string escapes are touched **once**.
- **Chunked L1 streaming ring:**
  - `LEX_RING_CAP :: 512` (`512 × 16 B = 8,192 B` = **8 KB** inline in `Lexer`, 1/4–1/6 of L1d cache).
  - `LEX_BATCH_SIZE :: 128` (refills 128 tokens = 2 KB per batch when `ring_count < 64`, amortizing lexer dispatch while keeping both ring and lexer tables hot in L1).
  - **Bounded lookahead spill:** `peek(k)` indexes `(head + k) & 511` in 1 instruction for all `k < 512`. Only if a pathological single match-arm pattern exceeds 511 tokens does `Lexer` commit a contiguous spill deque in `pass_scratch` up to `MAX_LOOKAHEAD_TOKENS = 4,096` (64 KiB max; exceeding emits `E0007`). Normal files never allocate the spill deque.
- **Exact `Long_Length` rule:** `get_token_len_bytes(lex, tok)` branches **strictly** on `.Long_Length in tok.flags` (never on `len_bytes < 0xFFFF`):
  - If `!(.Long_Length in tok.flags)`: returns `u32(tok.len_bytes)` (`0..=65_535`, no sentinel needed).
  - If `.Long_Length in tok.flags` (set iff byte length `>= 65_536`): `tok.len_bytes` indexes `lex.long_lens: [256]u32` (1 KB fixed). Because `MAX_SOURCE_BYTES = 16 MiB`, at most `16 MiB / 64 KiB = 256` long tokens can exist in one file — `long_lens` can **mathematically never overflow**.
- **`Token_Kind` grouping & superscript linearity:** Keywords (`fn..export`) and reserved words (`true..not`) occupy one contiguous subrange `WORD_FIRST..=WORD_LAST` adjacent to `Ident_Lower`/`Ident_Upper`, making `is_field_name_token(k)` one unsigned range check. UTF-8 `¹` (`0xC2 0xB9`) lexes as `Token_Kind.Sup_One` for `exp sig` round-trip (`{Choose¹ | e}`, Rule 10.5).
- **Fast `scan_module_imports`:** Because lexing is streaming, module dependency discovery pulls tokens from the 8 KB ring only through the top-level `import` header and stops immediately without lexing function bodies.

### 4.2 Flat Post-Order SoA AST with Cold Parallel Tables (`compilation`)

```odin
Ast_Data :: struct {
    a: u32,
    b: u32,
}

Byte_Span :: struct {
    start_bytes: u32,
    end_bytes:   u32,
}

Trivia_Kind :: enum u8 {
    Line_Comment,
    Doc_Comment,
    Shebang,
    Blank_Line,
}

Trivia_Attach :: enum u8 {
    Leading,
    Trailing,
    Dangling,
}

Trivia_Entry :: struct {
    kind:        Trivia_Kind,
    attach:      Trivia_Attach,
    _pad:        [2]u8,
    owner_node:  Node_Id,      // bound in O(N) post-parse pass when capture_trivia == true
    start_bytes: u32,
    end_bytes:   u32,
}

Ast_Tree :: struct {
    // Hot SoA arrays (indexed by Node_Id; 0 is sentinel INVALID_NODE; strict post-order child < parent)
    kinds:      []Ast_Kind,    // 1 B/node (u8, ~95 node kinds)
    flags:      []Ast_Flags,   // 1 B/node (u8: Is_Export, Is_Distinct, Out_Of_Line_Pool, Linear_One, Radix_Literal, etc.)
    data:       []Ast_Data,    // 8 B/node (inline i32 ints in data.a; Node_Id / Sym_Id / Extra_Range)
    extra:      []u32,         // contiguous child slices: args, stmts, params, fields, arms, type_args, attrs
    int_pool:   []u64,         // naturally 8-byte aligned >i32 ints and Eisel-Lemire f64 bit patterns
    fmt_specs:  []Format_Spec, // compile-time validated interpolation format specs (8 B each)
    str_arena:  []u8,          // unescaped / dedented string payloads (only when escapes or ''' dedent used)
    // Cold parallel tables (untouched on happy-path inference; Rule 6.1)
    spans:      []Byte_Span,   // 8 B/node
    trivia:     []Trivia_Entry,// 0 bytes committed when capture_trivia == false
    root_items: Extra_Range,
    root_node:  Node_Id,       // Ast_Kind.Module at node_count - 1
}
```

- **Strict post-order invariant (Rule 6.6, 17.3):** No parent `Node_Id` is ever allocated before all of its children. For every node `p` and every direct child `c != INVALID_NODE` in `data[p]` or `extra`, **`u32(c) < u32(p)`** is asserted on every `push_node` write and verified by the debug/test AST verifier.
- **Inline `i32`-range integers:** `Int_Lit` and `Pat_Int` values in `[-2_147_483_648, 2_147_483_647]` (>98% of literals) store `transmute(u32)i32(val)` directly in `data[id].a` with `Out_Of_Line_Pool` unset (zero `int_pool` allocation or lookup). Only integers outside `i32` range (including `min(i64)` and 64-bit hex bit patterns) and IEEE-754 `f64` floats allocate an 8-byte slot in `int_pool` with `Ast_Flag.Out_Of_Line_Pool` set.
- **Zero-copy plain strings:** String literals without escapes or dedenting store `(start_bytes, len_bytes)` pointing directly into immutable `source`. Only escaped `"..."` and dedented `'''...'''` literals write into `str_arena` (whose byte length is mathematically bounded by `source_len_bytes`).

### 4.3 Three-Tier String Interning (Rules 4.1, 4.3, 6.2, `B8`, `B9`, `B12`)

Per Rule 4.1 (*"Short-lived data never goes into a longer-lived allocator"*), identifier interning is split cleanly across three lifetime tiers — eliminating monotonic `workspace` memory growth (`B12`), cross-thread locking (`B8`, Rule 6.2), and cold L3 probes (`B9`):

1. **`persistent` (immutable after startup, `Sym_Id(0 ..< 512)`):**
   - Fixed compile-time IDs for all 23 keywords, 5 reserved words, contextual words (`SYM_VALUE`, `SYM_DISTINCT`, `SYM_SELF`), primitive types, and prelude names. Zero writes after init → zero synchronization.
2. **`compilation` (per-module `Local_Interner`, `Sym_Id(512 ..< MAX_LOCAL_SYMS_PER_MODULE)`):**
   - Owned exclusively by one worker thread compiling one module: **zero locks, zero atomics, zero cache-line sharing**.
   - Open-addressed power-of-two table (linear probing, ≤ 0.5 load factor, reserved VA up to `MAX_LOCAL_SYMS_PER_MODULE` = 5 MiB; initial commit 256 hash slots × 4 B + 128 entries × 12 B = **2.5 KB**, 1 OS page → **100% L1-resident** on typical modules for `B9`).
   - Entries store `{ hash: u32, start_bytes: u32, len_bytes: u32 }` slicing directly into immutable `source` (**zero UTF-8 byte copies**).
   - Released wholesale via OS page decommit when the module's `compilation` arena ends — transient LSP edits and giant generated files leave **0 retained bytes** (`B12`).
3. **`workspace` (bounded, per-module reclaimable `Module_Export_Syms`):**
   - Only **exported interface symbols** (exported declaration names, exported record field labels, exported constructor/op names in `Export_Table`) are promoted from `Local_Interner` into a module's owned `Export_Table` block when its interface hash changes.
   - When a module is removed or its interface changes, its previous `Module_Export_Syms` block is freed/decommitted wholesale — strictly non-monotonic and capped by `MAX_WORKSPACE_EXPORT_SYMS` (~60 KB live for a 50k-LOC workspace).

### 4.4 Explicit Parse Cache Invalidation Key (Rule 3.6)

```odin
Parse_Cache_Key :: struct {
    module_id:        Module_Id,
    source_hash:      [16]u8,  // 128-bit XXH3/BLAKE3 of raw UTF-8 source bytes
    source_len_bytes: u32,
    capture_trivia:   bool,    // false for check/build; true for fmt/lsp/mcp/doc
    compiler_abi:     u32,     // AST schema / grammar version
}
```

Lexing and parsing are pure functions of `(source_bytes, capture_trivia)` with zero workspace/import dependency (Rule 8.2). A cached `Ast_Tree` (in LSP/watch memory) is valid iff all `Parse_Cache_Key` fields match; editing module B never invalidates module A's AST. On CLI no-op rebuilds (`B10`), `(mtime_ns, size_bytes)` stat checks avoid even hashing unchanged files (0 files lexed/parsed).

---

## 5. Lexer Architecture and Subtle Lexical Rules (`LANGUAGE.md §1`)

### 5.1 Single-Pass Byte Scanner with SWAR Fast Paths & Eisel-Lemire `f64`

- **Shebang (`#!` at byte 0):** Checked once at offset `0`; skips to first `\n` and records `Trivia_Kind.Shebang` (if `capture_trivia`).
- **Comments:** `--` (not `---`) uses SWAR 8-byte `\n` scan (`Trivia_Kind.Line_Comment`); `---` scans to EOL (`Trivia_Kind.Doc_Comment`). Blank lines (`\n` + optional horizontal space + `\n`) record `Trivia_Kind.Blank_Line` only when `capture_trivia == true`.
- **Identifiers and keywords:**
  - `a..z` or `_` + ident chars → `Ident_Lower` (exact single `_` → `Token_Kind.Underscore`).
  - `A..Z` + ident chars → `Ident_Upper`.
  - Keywords are checked only for `Ident_Lower` of length `2..8` via a length-bucketed lookup against the `persistent` keyword table (zero interner probe for keywords; `Ident_Upper` never collides). Contextual words (`value`, `distinct`, `self`) lex as `Ident_Lower` with pre-interned `persistent` `Sym_Id`s (`SYM_VALUE`, `SYM_DISTINCT`, `SYM_SELF`) matched in O(1) strictly in syntactic position.
- **Numeric literals (`Int` & `Float`):**
  - Decimal (`42`, `1_000_000`), hex (`0xff`), binary (`0b1010`), octal (`0o755`), validating `_` placement (no leading/trailing/adjacent `__` or `_` adjacent to radix/`.`/`e`).
  - **Exact 64-bit `Int` overflow & `Max_I64_Plus_One` rule:**
    - Decimal `0 ..= 9223372036854775807` (`max(i64)`): exact `u64` stored in `tok.payload`.
    - Decimal **exact `9223372036854775808` (`2^63`)**: emits `Int_Lit` with `tok.payload = 0x8000_0000_0000_0000` and sets **`Token_Flag.Max_I64_Plus_One`**. Valid **only** as the immediate operand of unary `-` in expressions (not followed by postfix `.`/`(`/etc.) or negative patterns (`-9223372036854775808` → `min(i64)`); **every** un-negated occurrence emits `E0013`.
    - Decimal `> 9223372036854775808`: emits `E0013` immediately at lex time.
    - Hex/binary/octal: parsed as exact 64-bit unsigned bit patterns (`Token_Flag.Radix_Literal`, reinterpreted as `i64` per `LANGUAGE.md §1`; values exceeding 64 bits emit `E0013`).
  - **Float disambiguation & correctly-rounded Eisel-Lemire conversion:**
    - A `.` after digits is consumed as a decimal point **iff** immediately followed by ASCII `'0'..'9'` (`5.abs()` → `Int_Lit`, `Dot`, `Ident_Lower`; `.5` → `Dot`, `Int_Lit` rejected cleanly). Exponents (`2.0e-3`, `6e23`) require ≥ 1 digit.
    - Decimal-to-`f64` uses the **Eisel-Lemire 128-bit fast path** (6 KB read-only powers-of-10 table in `persistent`, exact nearest-even IEEE-754 binary64 in ~15–25 cycles for >99.9% of floats, 0 heap allocs), falling back on <0.1% midpoint ties / >19-digit mantissas to a fixed stack-allocated **exact Clinger/multiprecision decimal** routine in `pass_scratch` (0 heap allocs, bit-exact match with `T0` and JS `Number()` per Rule 9.6).

### 5.2 String Interpolation, Delimiter Guards, Format Specs, and Regex `{3}`/`{2,5}`

The lexer maintains a fixed bounded interpolation stack (`interp_stack: [MAX_INTERP_DEPTH]Interp_Frame`, `MAX_INTERP_DEPTH = 32`, `MAX_INTERP_DELIM_DEPTH = 4,096`):

```odin
Interp_Frame :: struct {
    brace_depth:   u16,
    paren_depth:   u16,
    bracket_depth: u16,
}
```

1. **Escapes:** `\n`, `\t`, `\r`, `\0`, `\\`, `\"`, `\{`, `\}`, `\$`, and `\u{H...}` (1–6 hex digits, validated `<= 0x10FFFF` and non-surrogate `!(0xD800..=0xDFFF)`). Invalid `\x` records a diagnostic without aborting.
2. **Unescaped `{` rule (O(1) forward peek, zero backtracking):**
   - Treated as a literal `{` character if immediately followed by: (a) `\`, (b) `}`, (c) `\n`, `\r`, or EOF, or (d) a regex quantifier `digits '}'` (`{3}`) or `digits ',' digits? '}'` (`{2,}`, `{2,5}`).
   - Otherwise, if `interp_depth >= MAX_INTERP_DEPTH`, emit `E0006` and treat `{` as literal; else emit `String_Head`/`String_Mid`, push `Interp_Frame{0, 0, 0}`, and lex normal tokens.
3. **Underflow/overflow-safe nested delimiters & compile-time format specs (Rules 9.4, 9.7):**
   - Inside an active `Interp_Frame`:
     - `(`, `[`, `{` increment only after checking `depth < MAX_INTERP_DELIM_DEPTH` (else emit `E0006`).
     - `)`, `]`, `}` decrement **only when `depth > 0`** (`if frame.paren_depth > 0 { frame.paren_depth -= 1 }`, etc.) — unmatched `)` or `]` at depth 0 never underflow `u16` and pass through so the parser emits a clean syntax diagnostic.
   - At `brace_depth == 0 && paren_depth == 0 && bracket_depth == 0`:
     - `:` enters **format-spec mode** until `}`, validating `[[fill]align][sign][#][0][width][.precision][type]` into an inline 8-byte `Format_Spec` stored directly in `tok.payload` (appended to `Ast_Tree.fmt_specs` by the parser when emitting the `Interp_Part` node), emitting `Token_Kind.Format_Spec` (or structured error span if invalid).
     - `}` pops `Interp_Frame` and resumes string scanning (`String_Mid` or `String_Tail`).
   - At EOF with `interp_depth > 0`, unwinds `interp_stack` and emits an unclosed-interpolation diagnostic.
4. **Fast path:** Uninterpolated strings emit a single `Token_Kind.String_Lit` (zero-copy when `!Has_Escapes`).

### 5.3 Multi-Line Dedented Raw Strings (`'''...'''`)

- Single SWAR scan for closing `'''` (no escapes, no interpolation).
- Strips immediate leading `\r\n`/`\n` after opening `'''`, reads closing-line leading whitespace `[line_start, close_pos)` as `indent_prefix` (empty on single-line `'''raw'''`), copies interior lines into `str_arena` stripping `indent_prefix` from non-empty lines (blank lines become `\n`; shallower/mismatched indentation emits a diagnostic), and strips the final newline before the closing indent line. Two linear byte passes, zero heap allocation.

---

## 6. Explicit-Stack Pratt, Block, and Type Parser (`LANGUAGE.md §1–§12`)

### 6.1 Explicit State Machine & `B17` Helper Factoring (Rules 7.2, 8.4, 17.2)

The parser owns zero OS call-stack recursion over untrusted input. A ~45-line trampoline (`parse_module`) loops over two fixed L1-resident arrays in `pass_scratch`:
- `ctrl_stack: [MAX_PARSE_FRAMES]Parse_Frame` (16 B/frame: `kind: Frame_Kind`, `flags: Frame_Flags`, `min_bp: u8`, `aux: u32`, `list_base: u32`, `start_bytes: u32` — **no `node_hint`**, preserving strict post-order `child < parent`!).
- `val_stack: [MAX_PARSE_FRAMES]Node_Id` (completed child handles).
- `list_scratch: Reserved_Array(u32)` (nested child-list assembly; copied contiguously into `Ast_Tree.extra` on frame exit and popped back to `frame.list_base`).

To satisfy **`B17` (≤ 70 lines/proc)** and **Rule 8.4 (exhaustive switches)** without a monolithic switch, the trampoline dispatches `frame.kind` via an exhaustive `switch` to focused non-recursive helpers (`step_module_item`, `step_block_stmt`, `step_expr_nud`, `step_expr_led`, `step_paren_cover`, `step_call_args`, `step_do_block`, `step_if_expr`, `step_match_expr`, `step_handle_expr`, `step_loop_expr`, `step_use_stmt`, `step_fn_decl`, `step_type_decl`, `step_effect_decl`, `step_handler_decl`, `step_pattern`, `step_type_expr`, `step_type_paren_cover`, `step_effect_row`, `step_attr_list`, `recover_to_sync`), each ≤ 50–65 lines. OS call depth stays constant O(1) (≤ 3 frames).

### 6.2 Operator Precedence Table and Exact Newline Rule

| Level | Operators | Assoc / Kind | `(l_bp, r_bp)` | In `CONTINUES_AFTER_NEWLINE`? |
|---|---|---|---|---|
| 1 | `=>` (lambda) | Prefix / Cover-grammar (right-assoc body) | `(-, 1)` | **No** (never infix; `a\n=> b` is two statements) |
| 2 | `or` | Left infix | `(4, 5)` | Yes |
| 3 | `and` | Left infix | `(6, 7)` | Yes |
| 4 | `not` | Prefix | `(-, 8)` | No (prefix) |
| 5 | `== != < <= > >=` | Non-assoc infix (`prev_is_cmp` check) | `(10, 11)` | Yes |
| 6 | `++` | Left infix | `(12, 13)` | Yes |
| 7 | `.. ..=` | Non-assoc infix | `(14, 15)` | Yes |
| 8 | `\|` (bitwise or) | Left infix | `(16, 17)` | Yes |
| 9 | `^` | Left infix | `(18, 19)` | Yes |
| 10 | `&` | Left infix | `(20, 21)` | Yes |
| 11 | `<< >> >>>` | Left infix | `(22, 23)` | Yes |
| 12 | `+ - +% -%` | Left infix | `(24, 25)` | `+ +% -%`: Yes; `-`: **No** (can start unary `-x`) |
| 13 | `* / % *%` | Left infix | `(26, 27)` | Yes |
| 14 | `- ~` | Prefix | `(-, 28)` | No (prefix) |
| 15 | `. () []` & trailing `do` | Postfix | `(30, -)` | `.`: **Yes**; `(` `[` `do`: **No** |

**Exact Newline & Terminator Separation (`LANGUAGE.md §1`):**
1. Inside `( ... )`, `[ ... ]`, `{ ... }`, `< ... >`, and immediately after an already-consumed prefix/binary operator or `:`, newlines are ignored.
2. At the Pratt LED loop after a complete expression, if `Leading_Newline in peek(0).flags`:
   - The expression continues **iff** `peek(0).kind ∈ CONTINUES_AFTER_NEWLINE`, which contains **strictly** the binary infix operators marked `Yes` above plus `.` (`xs\n.map(f)\n.filter(g)`).
   - Leading `(`, `[`, `-`, `not`, `~`, `do`, `=>` after a newline **never** attach to the previous expression (`f\n(x)`, `a\n-b`, `a\n=> b` are two statements; `a -\nb` is subtraction because `-` was consumed before the newline).
3. **Construct terminators (`then`, `else`, `end`, `with`, `)`, `]`, `}`, `,`, `EOF`):** are **NOT** in `CONTINUES_AFTER_NEWLINE` — they have `l_bp = 0`, always terminate the inner Pratt expression regardless of `Leading_Newline`, and are consumed by their enclosing `Frame_Kind` (naturally permitting newlines before `then`, `else`, `end`, `with`, `)`, `]`, `}`).
4. **`return` rule:** `return` followed by `Leading_Newline` or any construct terminator (`end`, `else`, `with`, `)`, `]`, `}`, `,`, `EOF`) parses as bare `return` (`Unit`).

### 6.3 Complete Type, Effect, Ability, and `exp sig` Grammar (Zero Backtracking, Rule 10.5)

1. **Generic `>>`, `>>>`, `>=` splitting in `< ... >` (context-free lexer):**
   Inside `Frame_Kind.Type_Args`, when expecting closing `>` (or `,`):
   - `.Gt`: consume normally.
   - `.Shr` (`>>`): consume leading `>` and rewrite ring head slot **in-place** to `{ .Gt, {}, len = 1, start = tok.start + 1 }` (handles `List<Option<Int>>`).
   - `.Ushr` (`>>>`): consume leading `>` and rewrite head **in-place** to `{ .Shr, {}, len = 2, start = tok.start + 1 }` (handles `List<Map<K, Option<V>>>`).
   - `.Ge` (`>=`): consume leading `>` and rewrite head **in-place** to `{ .Eq, {}, len = 1, start = tok.start + 1 }` (handles `xs: List<Int>= []`).
   Zero allocation, exact `Byte_Span` preservation, lexer remains 100% context-free.
2. **`type` declarations (`LANGUAGE.md §5, §12`):**
   `type Upper ('<' type_params '>')? ('=' 'distinct'? type | type_body 'end')`.
   - `= distinct type` (checked via `sym == SYM_DISTINCT`) → `Ast_Kind.Type_Distinct`; `= type` → `Ast_Kind.Type_Alias`.
   - Inside `type_body`, each item dispatches in O(1) with 1-token lookahead:
     - `Ident_Upper`: variant constructor `Ctor ('(' ctor_field (',' ctor_field)* ','? ')')?`, where each `ctor_field` is named `field_name ':' type` (1-token peek `is_field_name_token(p0) && p1 == .Colon`, e.g. `Circle(radius: Float)`) or positional `type` (`InvalidId(Int)`).
     - `Token_Kind.Fn` with `p1 != .Colon`: ability method signature `fn ident ('<' type_params '>')? '(' sig_params? ')' ('->' type)? ('!' row)? ('where' ability_bounds)?` (`sig_params` allows `self`, `ident ':' type`, or bare `type`).
     - `is_field_name_token(p0) && p1 == .Colon`: record field `field_name ':' type ('=' expr)?` (covers `fontSize: Int = 14`, including keyword field names like `fn: String` or `type: Int`).
3. **`effect` declarations (`LANGUAGE.md §6, §12`):**
   `effect Upper ('<' type_params '>')? op_sig* 'end'`, where `op_sig ::= ident ('<' type_params '>')? '(' op_params? ')' ('->' type)? ('!' row)?` (bidirectional effects: `find(id: Int) -> User ! {Fail<UserError[NotFound]>}`).
4. **Type & row expressions (zero backtracking):**
   - **Named / qualified / parameterized / restrictable types:** `(Ident_Lower '.')? Ident_Upper ('<' type_arg_list '>')? ('[' ctor_ref ('|' ctor_ref)* ']')?` (covers `Fail<UserError[NotFound | Banned]>`, `net.Error`, `Handler<Database>`), with `|` error-union support inside `Fail<...>` / `Error<...>` (`Fail<UserError | PostError | AlertError>`).
   - **Record types:** `'{' (field_name ':' type (',' field_name ':' type)* ','?)? ('|' Ident_Lower)? '}'` (covers `{}`, `{ id: Int, name: String }`, open row `{ a: Int | r }`).
   - **Effect rows (`! row`):** either bare row variable `Ident_Lower` (`! e`) or braced `'{' (row_elem (',' row_elem)* ','?)? ('|' Ident_Lower)? '}'`, where `row_elem ::= type '¹'?` (`Token_Kind.Sup_One` sets `Ast_Flag.Linear_One`, covering `{Choose¹ | e}`).
   - **Function types `(A, B) -> C ! R` vs Tuple `(A, B)` vs Unit `()` vs Grouped `(A)` (zero backtracking):**
     `Frame_Kind.Type_Paren_Cover` parses `()` or comma-separated `type` items once until `)`, then checks `peek(0)` in O(1):
     - If `.Arrow` (`->`): consume `->`, parse return `type` and optional `'!' row` → `Ast_Kind.Type_Fn` (right-associative).
     - Else if 0 items → `Ast_Kind.Type_Unit`; 1 item → inner type; ≥ 2 items → `Ast_Kind.Type_Tuple`.
     Strictly O(N) even on `((((...))))` types!
   - **`fn` signatures, `where` bounds, and `exp sig` round-trip (Rule 10.5):**
     - `fnDecl ::= 'fn' fn_name ('<' type_params '>')? '(' params? ')' ('->' type)? ('!' row)? ('where' ability_bounds)? block 'end'` (return `-> type` and effect `! row` are independently optional, covering `fn transfer(a, b) ! {Ledger, Fail<BankError>}` and `#extern` empty bodies).
     - `ability_bounds ::= Ident_Lower ':' type_ref (',' Ident_Lower ':' type_ref)*` (covers `where a: Printable`).
     - `parse_signature` drives the exact same `Type_*`/`Row`/`Where` frames to parse standalone `exp sig` output (`fn area : (Shape) -> Float`, `fn renderAll : (List<a>) -> String where a: Printable`), guaranteeing 100% Rule 10.5 round-trip parity with zero duplicated parser logic.

### 6.4 Exact Handling of Subtle Surface Constructs (Strict $O(N)$)

1. **Zero-lookahead `(params) =>` cover grammar (strict $O(N)$ even on `((((...))))`):**
   - Prefix `=>` (zero-arg thunk): if `Leading_Newline in peek(0).flags` and enclosed in `(`, `[`, or `{`, parses a multi-statement `block` terminated by `)`, `]`, `}`, or `,` (`Async.timeout(100.ms(), =>\n Async.sleep(500.ms())\n 42\n)`); else single `expr` (`r_bp = 1`).
   - `Ident_Lower` / `_` followed by same-line `=>` (`!Leading_Newline`): O(1) 1-token lookahead → 1-param `Lambda`.
   - Prefix `(` pushes `Frame_Kind.Paren_Cover` (ZERO lookahead scan!):
     - `()` followed by same-line `=>` → 0-param `Lambda`; else `Unit_Lit`.
     - Inside `(...)`, each comma-separated item checks O(1) 1-token lookahead: if `(Ident_Lower | Underscore) ':'`, parses `Ast_Kind.Param` (`name: Type`) and sets `Has_Typed_Param`; else if `Underscore` before `,`/`)`, emits `Ast_Kind.Wildcard`; else parses a normal expression.
     - At closing `)`, checks `peek(0)` in **O(1)**:
       - Same-line `=>`: validates each collected item once (O(items)): `Param` kept; `Ident` (lowercase) or `Wildcard` converted **in-place** (`kinds[id] = .Param`, preserving `spans[id]` and strict post-order `param_id < lambda_id`); any other expression emits `E0021`. Consumes `=>` and parses body.
       - Not same-line `=>`: if `Has_Typed_Param`, emits `E0022`; else 1 item → `Paren` / inner expr, ≥ 2 items → `Tuple` (valid both as tuple value and tuple pattern LHS).
   - Every `(` and `)` is visited **exactly once** → strictly $O(N)$ on arbitrary nested `((((...))))`.
   - `.field`: prefix `.` + `is_field_name_token` → `Ast_Kind.Field_Accessor`.

2. **`match ... with` arm boundary detection (`peek_is_match_arm_start`) — Exact & Strict $O(N)$:**
   - At each non-first statement boundary inside a match arm block, `peek_is_match_arm_start` scans a **complete or-pattern** `pat ('|' pat)*` strictly within the closed pattern token subset:
     - Valid pattern atoms: `Underscore`, `Ident_Lower`, constructor path `(Ident_Lower '.')? Ident_Upper ('.' Ident_Upper)? ('(' pat_list ')')?`, literals (`Int_Lit`, `Float_Lit`, `String_Lit`, `true`, `false`, `'-' (Int_Lit | Float_Lit)`), tuples `'(' ... ')'`, lists `'[' ... ']'` (allowing `...`), records `'{' ... '}'` (allowing `is_field_name_token` immediately before `:`, e.g. `{ end: e }`). Nested `|` inside delimiters (`Some(1 | 2)`) is allowed.
     - Immediately aborts (`false`) on any non-pattern token (`=`, `+`, `*`, `==`, `=>`, `fn`, `match`, `handle`, `do`, `for`, `while`, `loop`, `return`, etc.), delimiter mismatch, depth `> MAX_PATTERN_DEPTH`, or length `> MAX_LOOKAHEAD_TOKENS`.
   - **Immediate termination without scanning guard expressions:** Once the complete `pat ('|' pat)*` scan finishes at delimiter depth 0, inspect ONLY the single next token `t`:
     - Return **`true`** iff `t.kind == .Then` **OR** (`t.kind == .If` **AND** `!(.Leading_Newline in t.flags)`).
     - Return **`false`** otherwise!
   - **Why both prior bugs are eliminated:**
     - `read_flag | write_flag` (or `1 | 2`) inside an arm body scans the full or-pattern, sees neither `then` nor same-line `if`, and returns **`false`**!
     - `x if x if x if ...` stops in **2 tokens** at the first same-line `if` (never scanning the guard!), since Exp has no postfix `if` expression.
     - `Rect(r, r)\nif r > 0.0 then ... end` sees `Leading_Newline` on `if` → returns **`false`** (two statements).
     - **Strict $O(N)$ proof (Rule 7.3):** Because the pattern subset excludes all block-introducing keywords, probes never descend into nested constructs; when a probe returns `false`, the expression parser consumes the probed span (including `|` chains and balanced delimiters) as one statement before probing again, so every source token is probed at most once across the entire file.

3. **Unary `-` and negative patterns with `Max_I64_Plus_One` (`-9223372036854775808`):**
   - In expressions (`step_expr_nud` on `-`): if immediate next token is `Int_Lit` with `.Max_I64_Plus_One in flags` AND the token after it is NOT postfix `.` / `(` / `[` (so `-9223372036854775808.abs()` still preserves postfix precedence and rejects overflowing `9223372036854775808`), fold directly into `Ast_Kind.Int_Lit` (`Out_Of_Line_Pool`, `min(i64)` in `int_pool`).
   - In patterns (`step_pattern` on `-`): `'-' Int_Lit` folds into `Ast_Kind.Pat_Int` (using `min(i64)` in `int_pool` when `.Max_I64_Plus_One` is set, else inline `i32` if in range); `'-' Float_Lit` negates sign bit into `Ast_Kind.Pat_Float`.
   - Any un-negated `Int_Lit` carrying `.Max_I64_Plus_One` (including `-(9223372036854775808)`) unconditionally emits `E0013`.

4. **`handler` declarations and `handle ... with` (`LANGUAGE.md §6, §12`):**
   - `handler Name ('(' params ')')? ':' type init_stmts* clause* 'end'`. Init statements run until a statement starts with `fn` followed by `value`, `Ident_Lower`, or `Ident_Upper '.' Ident_Lower` + `(`.
   - **Exact single-line vs multi-line clause rule:** After `fn op_ref '(' patterns? ')' ('with' ident)?`, inspect `t = peek(0)`:
     - **`Leading_Newline in t.flags` (multi-line clause):** parses multi-statement `block` requiring an explicit closing `end`.
     - **`!(.Leading_Newline in t.flags)` (single-line clause):** parses a single expression `expr`, then checks `next = peek(0)`: if `next.kind == .End` AND **`!(.Leading_Newline in next.flags)`**, consumes that same-line `end` as the clause terminator (`fn info(_) () end`); else if `Leading_Newline in next.flags` and `next.kind ∈ {.Fn, .End}`, closes the single-line clause implicitly without consuming the enclosing `handler`/`handle`'s `end` (`exp fmt` always emits canonical `end`); otherwise emits diagnostic `E0024` and synchronizes.
   - **`handle ... with`:** If `Leading_Newline` follows `handle`, parses multi-statement `block` until `with`; else single `expr` until `with`. After `with`, parses zero or more inline `fn` clauses and handler expressions separated by newlines **or optional commas `,`** (`handle app() with LiveUsers, MemoryCache, Postgres(url) end`) until `end`.

5. **LHS cover grammar & `use` statements with `_` wildcard (`LANGUAGE.md §2, §3, §12`):**
   - Statement-level LHS parses once via expression/cover grammar (explicitly permitting `Ast_Kind.Wildcard` `_` standalone and inside tuple/record patterns). If followed by `=` or `':' type '='`: validates target (`_`, `ident`, `Upper.ident`, `a.b`, `a[i]`, tuple/record pattern such as `_ = expr`, `(_, last) = pair`, `{ a, b: _ } = r`) into `Assign` / `Bind_Pattern` with zero re-parsing. Any `Ast_Kind.Wildcard` not consumed by a lambda parameter or LHS pattern emits `E0023`.
   - `use` statements (preserved in AST for `exp fmt`/LSP, desugared in Note 02):
     - `use handle H1, h2` (optional `,` separators) → `Ast_Kind.Use_Handle`.
     - `use a, _, b = expr` (bounded lookahead `(Ident_Lower | Underscore) (',' (Ident_Lower | Underscore))* '='`, allowing `use _ = expr`!) → `Ast_Kind.Use_Bind`.
     - `use expr` → `Ast_Kind.Use_Expr`.

6. **Remaining surface constructs:**
   - **Keywords in record field positions:** `is_field_name_token(k)` accepted in `.field`, field accessor `.field`, record literals/updates/types/patterns, `type` fields, and named call args `f(type: "x")`; shorthand `{ field }` accepts only `Ident_Lower` (keyword shorthand `{ end }` emits diagnostic + fix `{ end: e }`).
   - **Trailing `do |params| ... end`:** Enabled by `Frame_Flag.Allow_Trailing_Do` (false in `for`, `while`, `defer`, `if` headers); attaches only when `!Leading_Newline` on `do`.
   - **Loops, `break`, `continue`, `return`, `defer`:** `for pat in expr do block end`, `while expr do block end`, `loop do block end`, `break`, `continue`, `return [expr]`, `defer (do block end | expr)`.
   - **Attributes & modules:** `#ident` / `#ident(args)` attached to `export? (fn | type | effect | handler | binding)`; `import (ident '=')? string_lit`; capitalized top-level `fn ProfileCard()` and method `fn T.f(self, ...)`.

---

## 7. Reserved-VA Memory Model, Bounded Limits, Trivia, and Diagnostics

### 7.1 Rule 4.9 Virtual Reservation + On-Demand Commit (`Reserved_Array(T)`)

Every growable frontend table uses `Reserved_Array(T)` (Rules 4.8, 4.9, 5.6, 5.7):
1. **Reserve VA up to `MAX_*`:** `mmap(PROT_NONE)` / `VirtualAlloc(MEM_RESERVE)` reserves `MAX_* * size_of(T)` virtual bytes (**0 physical RSS, 0 committed RAM**).
2. **Pre-commit from `source_len_bytes` (Rule 5.2):** Initial commit window is page-aligned (`4 KiB`) to typical density (e.g., `nodes = source_len / 8`, `extra = source_len / 6`).
3. **In-place on-demand commit:** Dense valid files like `[1,1,1,...]` or `a+b+c+...` (up to ~1 node/source byte) commit additional contiguous pages in-place (doubling commit quantum up to 256 KiB, capped at `MAX_*`) — **zero pointer relocation, zero 2× bump-arena copy bloat, zero premature exhaustion**.
4. **Non-zeroed commit + poison-fill tests (Rule 5.7):** Committed spans written element-by-element before read skip zero-fill; test builds poison-fill freshly committed/recycled ranges with `0xAA` to assert every byte is written before read.
5. **True OS page release (Rules 4.2–4.4, `B12`):** On completion (`pass_scratch` after parse; `compilation` after CLI run or superseded LSP snapshot), pages decommit via `madvise(MADV_DONTNEED)` / `VirtualFree(MEM_DECOMMIT)`. Accounting reports all 6 Rule 4.7 quantities separately (`live`, `reserved`, `committed`, `resident`, `unused_retained`, `reclaimable_cache`).

### 7.2 Complete `MAX_*` Limits for Every Table and Stack (Rules 5.6, 7.1, 7.4)

| Limit Constant | Value | Table / Backing | Reserved VA | Exhaustion Behavior |
|---|---|---|---|---|
| `MAX_SOURCE_BYTES` | `16 MiB` (`16 << 20`) | `source: []u8` | ≤ 16 MiB | Rejected at driver boundary (`E0001`) |
| `MAX_TOKENS_PER_FILE` | `8,388,608` (`8M`) | Stream counter (8 KB ring) | 0 (O(1) ring) | Lexer halts cleanly (`E0002`) |
| `MAX_AST_NODES_PER_FILE` | `4,194,304` (`4M`) | `kinds`, `flags`, `data`, cold `spans` | 72 MiB | Parser halts with valid partial AST (`E0003`) |
| `MAX_EXTRA_U32_PER_FILE` | `8,388,608` (`8M` `u32`) | `Ast_Tree.extra` | 32 MiB | Clean exhaustion (`E0008`), cursor unchanged |
| `MAX_LIST_SCRATCH_U32` | `4,194,304` (`4M` `u32`) | `pass_scratch` `list_scratch` | 16 MiB | Clean exhaustion (`E0009`), unwinds to sync |
| `MAX_INT_POOL_PER_FILE` | `2,097,152` (`2M` `u64`) | `Ast_Tree.int_pool` | 16 MiB | Clean exhaustion (`E0010`) |
| `MAX_FMT_SPECS_PER_FILE` | `262,144` (`256K` × 8 B) | `Ast_Tree.fmt_specs` | 2 MiB | Clean exhaustion (`E0011`) |
| `MAX_STR_ARENA_BYTES` | `16 MiB` (`16 << 20`) | `Ast_Tree.str_arena` | 16 MiB | Mathematically ≤ `MAX_SOURCE_BYTES` (`E0012`) |
| `MAX_TRIVIA_PER_FILE` | `1,048,576` (`1M` × 16 B) | `Ast_Tree.trivia` (`fmt`/`lsp` only) | 16 MiB (0 in check) | Clean truncation marker (`E0014`) |
| `MAX_LOCAL_SYMS_PER_MODULE` | `262,144` (`256K` syms) | `compilation` `Local_Interner` | 5 MiB | Clean exhaustion (`E0015`) |
| `MAX_WORKSPACE_EXPORT_SYMS` | `262,144` (live total) | `workspace` reclaimable exports | Bounded per-mod | Clean workspace limit error (`E0016`) |
| `MAX_LOOKAHEAD_TOKENS` | `4,096` (`4K` × 16 B) | `pass_scratch` spill deque | 64 KiB (on spill) | Clean lookahead limit diagnostic (`E0007`) |
| `MAX_LONG_TOKENS` | `256` (fixed `[256]u32`) | `Lexer.long_lens` | 1 KiB fixed | Mathematical ceiling (`16 MiB / 64 KiB`) |
| `MAX_EXPR_DEPTH` | `256` | Per-kind depth counter | — | Exhaustion `E0004`, sync to block/decl |
| `MAX_TYPE_DEPTH` / `MAX_PATTERN_DEPTH` / `MAX_BLOCK_DEPTH` | `128` each | Per-kind depth counters | — | Exhaustion `E0005`, sync to decl |
| `MAX_PARSE_FRAMES` | `1,024` | `ctrl_stack` + `val_stack` | 20 KiB fixed | Exhaustion `E0005`, unwinds safely |
| `MAX_INTERP_DEPTH` / `MAX_INTERP_DELIM_DEPTH` | `32` / `4,096` | `Lexer.interp_stack` | 192 B fixed | Lexer diagnostic `E0006`, literal fallback |
| `MAX_DIAGNOSTICS_PER_FILE` | `128` | Diagnostic list | Fixed | Truncation marker, avoids flood |

Every append uses checked `Pool_Cursor` arithmetic (Rule 9.4); failure leaves cursors unchanged (Rule 8.7) and propagates a structured error (Rules 5.5, 8.5).

### 7.3 Trivia Ownership for `exp fmt` (Rules 13.3, 13.4)

- When `capture_trivia == false` (`exp check`, `exp build`): **0 bytes committed, 0 cycles spent**.
- When `capture_trivia == true` (`exp fmt`, `exp lsp`, `exp mcp`): the lexer appends `Trivia_Entry` records in monotonic `start_bytes` order with zero parser entanglement. Immediately after parsing completes, a dedicated linear $O(\text{nodes} + \text{trivia})$ pass (`attach_trivia_to_ast`, bounded by `MAX_PARSE_FRAMES`) binds every `Trivia_Entry.owner_node` and `Trivia_Attach`:
  - `Shebang` → `Leading` on `Module` root.
  - `Doc_Comment` → `Leading` on the immediately following declaration/member node (or `Dangling` on enclosing block if orphaned so `exp fmt` never drops text).
  - Same-line `Line_Comment` → `Trailing` on the deepest node ending on that line before the comment.
  - Standalone `Line_Comment` / `Blank_Line` → `Leading` on the next sibling node, or `Dangling` on the enclosing container before a closing delimiter (`end`, `else`, `with`, `)`, `]`, `}`, EOF).

### 7.4 Lazy UTF-16 Diagnostic Spans, Error Recovery, and Work Counters (Rules 8.5, 13.1, 14.2)

- **Zero-cost byte offsets on happy path:** Lexing and parsing track **only `u32` byte offsets** (`Byte_Span`) — never line numbers or UTF-16 columns.
- **Lazy `Line_Index` resolution:** Built on demand only when rendering diagnostics, serving LSP requests, or emitting Source Map v3 via a single SWAR `\n` scan (~1.5 cyc/B). `resolve_utf16_pos(line_index, source, offset_bytes)` binary-searches `line_starts: []u32` and uses a SWAR ASCII check (`word & 0x8080_8080_8080_8080`) to return `offset_bytes - line_start` in O(1) for ASCII lines, counting UTF-8 scalar lead bytes (+1 extra UTF-16 unit for 4-byte `>= U+10000` surrogates) only on non-ASCII lines.
- **Error recovery:** On syntax error, the parser records a structured diagnostic (`Byte_Span`), inserts an `Ast_Kind.Error` poison node (suppressing cascading inference errors), and synchronizes at the next `end`, `else`, `with`, or top-level declaration keyword (`fn`, `type`, `effect`, `handler`, `import`, `export`).
- **Deterministic counters (Rule 14.2):** `tokens_lexed`, `ast_nodes_allocated`, `extra_u32_written`, `local_syms_interned`, `parser_stack_high_water`, `lookahead_spills`, `frontend_heap_allocs` (asserted `== 0` under counting allocator).

---

## 8. Review Checklist Against `EXP_STYLE.md`

- [x] **Survey & floor consistency:** Reconciled Gleam/ReScript vs Candidate A, cited Zig's `std.zig.Ast` (Candidate C), quantified chosen streaming Candidate D (~350 cyc/LOC ideal, ~5.0–6.1 M LOC/s conservative, ~118 B/LOC live + 33 KB O(1) scratch), stated `B9` re-parse margins and `Parse_Cache_Key` (1.11–1.14, 3.6, 14.10).
- [x] **Eliminated streaming/interning/allocation ceilings:** 16 B `Stream_Token` in 8 KB L1 ring; three-tier interner (`persistent` fixed, `compilation` thread-local L1, `workspace` reclaimable exports); Rule 4.9 `Reserved_Array(T)` with `MAX_*` caps for every table, Rule 5.7 poison-fill tests, and OS page decommit (4.1–4.9, 5.1–5.7, 6.2, `B8`/`B11`/`B12`).
- [x] **Strict $O(N)$ zero-backtracking grammar:** Single-pass `Paren_Cover` / `Type_Paren_Cover` (even on `((((...))))`), full or-pattern `peek_is_match_arm_start` stopping immediately on `then` / same-line `if`, in-place `>>`/`>>>`/`>=` splitting, strict post-order `child < parent`, inline `i32` ints + Eisel-Lemire `f64`, complete `type`/`effect`/`ability`/`where`/`exp sig` grammar, and all lexer/syntax edge cases (6.6, 7.1–7.4, 9.4–9.7, 10.5, 13.1–13.4, `B17`).
