package style_macros

import "core:strconv"
import "core:strings"
import m "exp_sdk:exp_macro"

// ============================================================================
// #style.compile Macro:
//   - Syntax phase: emits __<fnName>_candidates() -> List<String> AND phantom
//     #style.__recipeMeta type metadata for zero-overhead cross-recipe inlining
//   - Validate phase: on --cfg ui=aether, checks portable native utility subset
//   - Specialize phase: cross-recipe inlining, compile-time style.merge/merge2
//     folding, compact hoisted lookup-table codegen, and style.merge2 fast paths
// ============================================================================

MAX_SPECIALIZE_LEAVES :: 32
MAX_RECIPE_META_BYTES :: 4096
MAX_INLINE_DEPTH      :: 4

handle_style_compile :: proc(ctx: ^m.Context) {
	fv, ok := m.ast_fn_decl(ctx, ctx.target_node)
	if !ok {
		m.emit_error(
			ctx, "style/invalid-target", m.ast_span(ctx, ctx.target_node),
			"#style.compile can only be applied to fn declarations",
		)
		return
	}
	if ctx.phase == .Syntax {
		emit_candidates_and_recipe_meta(ctx, fv)
		return
	}
	if ctx.phase == .Semantic_Validate {
		validate_compile_native_subset(ctx, fv)
		return
	}
	if ctx.phase == .Specialize {
		specialize_style_fn(ctx, fv)
		return
	}
}

@(private = "file")
sanitize_fn_ident :: proc(name: string, alloc := context.allocator) -> string {
	if strings.index_byte(name, '.') < 0 {
		return name
	}
	out := make([]u8, len(name), alloc)
	for i := 0; i < len(name); i += 1 {
		out[i] = '_' if name[i] == '.' else name[i]
	}
	return string(out)
}

@(private = "file")
recipe_meta_type_name :: proc(callee_name: string, alloc := context.allocator) -> string {
	if dot := strings.last_index_byte(callee_name, '.'); dot > 0 && dot + 1 < len(callee_name) {
		mod_part := callee_name[:dot]
		fn_part := callee_name[dot + 1:]
		return strings.concatenate({mod_part, ".ExpStyleRecipe_", fn_part}, alloc)
	}
	return strings.concatenate({"ExpStyleRecipe_", sanitize_fn_ident(callee_name, alloc)}, alloc)
}

// ============================================================================
// Phase 1 (Syntax): Static Utility Candidate Discovery + Recipe Metadata
// ============================================================================

@(private = "file")
append_unique_str :: proc(list: ^[dynamic]string, val: string) {
	for ex in list^ {
		if ex == val {
			return
		}
	}
	append(list, val)
}

@(private = "file")
collect_candidates_from_expr :: proc(ctx: ^m.Context, ref: m.Node_Ref, out: ^[dynamic]string) {
	if !m.ast_valid(ctx, ref) {
		return
	}
	n := m.ast_get(ctx, ref)
	#partial switch n.kind {
	case .Lit_String:
		for tok in split_whitespace(n.text, ctx.arena) {
			append_unique_str(out, tok)
		}
	case .Paren_Expr, .Return_Stmt:
		ch := m.ast_children(ctx, ref)
		if len(ch) > 0 {
			collect_candidates_from_expr(ctx, ch[0], out)
		}
	case .Block:
		for stmt in m.ast_children(ctx, ref) {
			collect_candidates_from_expr(ctx, stmt, out)
		}
	case .Assign, .Bind_Pattern:
		ch := m.ast_children(ctx, ref)
		if len(ch) >= 2 {
			collect_candidates_from_expr(ctx, ch[1], out)
		}
	case .Binary_Op:
		// Only walk string concatenation (++), never equality checks like x == ""
		if m.Op_Kind(n.aux_u32) == .Concat {
			for c in m.ast_children(ctx, ref) {
				collect_candidates_from_expr(ctx, c, out)
			}
		}
	case .List_Lit:
		for c in m.ast_children(ctx, ref) {
			collect_candidates_from_expr(ctx, c, out)
		}
	case .Record_Lit:
		if rv, ok := m.ast_record_lit(ctx, ref); ok {
			for f in rv.fields {
				collect_candidates_from_expr(ctx, f.value, out)
			}
		}
	case .Call:
		if cv, ok := m.ast_call(ctx, ref); ok {
			for a in cv.args {
				collect_candidates_from_expr(ctx, a.value, out)
			}
			if cv.is_record_call && m.ast_valid(ctx, cv.record_ref) {
				collect_candidates_from_expr(ctx, cv.record_ref, out)
			}
		}
	case .If_Expr:
		ch := m.ast_children(ctx, ref)
		if len(ch) >= 2 {
			collect_candidates_from_expr(ctx, ch[1], out)
		}
		if len(ch) >= 3 {
			collect_candidates_from_expr(ctx, ch[2], out)
		}
	case .Match_Expr:
		ch := m.ast_children(ctx, ref)
		for i := 1; i < len(ch); i += 1 {
			arm := ch[i]
			if m.ast_valid(ctx, arm) && m.ast_kind(ctx, arm) == .Match_Arm {
				ach := m.ast_children(ctx, arm)
				if len(ach) >= 3 {
					collect_candidates_from_expr(ctx, ach[2], out)
				}
			}
		}
	}
}

@(private = "file")
emit_candidates_and_recipe_meta :: proc(ctx: ^m.Context, fv: m.Fn_Decl_View) {
	cands := make([dynamic]string, 0, 32, ctx.arena)
	collect_candidates_from_expr(ctx, fv.body, &cands)

	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, 256)
	m.cb_line(&cb, GENERATED_MARKER)
	if fv.is_exported {
		m.cb_str(&cb, "export ")
	}
	m.cb_str(&cb, "fn __")
	m.cb_str(&cb, fv.name)
	m.cb_line(&cb, "_candidates() -> List<String>")
	m.cb_str(&cb, "    [")
	for c, i in cands {
		if i > 0 {
			m.cb_str(&cb, ", ")
		}
		m.cb_quoted(&cb, c)
	}
	m.cb_line(&cb, "]")
	m.cb_line(&cb, "end")

	// Also emit compact phantom recipe metadata for cross-recipe inlining (0 B runtime!)
	if meta_str, ok := build_recipe_meta_str(ctx, fv); ok && len(meta_str) <= MAX_RECIPE_META_BYTES {
		s_alias := resolve_style_alias(ctx, "compile")
		m.cb_str(&cb, "#")
		m.cb_str(&cb, s_alias)
		m.cb_str(&cb, ".__recipeMeta(")
		m.cb_quoted(&cb, meta_str)
		m.cb_line(&cb, ")")
		if fv.is_exported {
			m.cb_str(&cb, "export ")
		}
		m.cb_str(&cb, "type ExpStyleRecipe_")
		m.cb_str(&cb, sanitize_fn_ident(fv.name, ctx.arena))
		m.cb_line(&cb, " = Unit")
	}

	m.append_decl(ctx, m.cb_string(&cb))
}

// ============================================================================
// Phase 2B (Validate): Portable Native Subset Validation (--cfg ui=aether)
// ============================================================================

@(private = "file")
validate_native_expr :: proc(ctx: ^m.Context, ref: m.Node_Ref) {
	if !m.ast_valid(ctx, ref) {
		return
	}
	n := m.ast_get(ctx, ref)
	#partial switch n.kind {
	case .Lit_String:
		for tok in split_whitespace(n.text, ctx.arena) {
			if !is_portable_native_token(tok, ctx.arena) {
				msg := strings.concatenate(
					{
						"utility '", tok,
						"' is not supported on native target (--cfg ui=aether); use portable layout/paint utilities or wrap explicitly in style.raw(...)",
					},
					ctx.arena,
				)
				m.emit_error(ctx, "style/unsupported-native-utility", n.span, msg)
			}
		}
	case .Paren_Expr, .Return_Stmt:
		ch := m.ast_children(ctx, ref)
		if len(ch) > 0 {
			validate_native_expr(ctx, ch[0])
		}
	case .Block:
		for stmt in m.ast_children(ctx, ref) {
			validate_native_expr(ctx, stmt)
		}
	case .Assign, .Bind_Pattern:
		ch := m.ast_children(ctx, ref)
		if len(ch) >= 2 {
			validate_native_expr(ctx, ch[1])
		}
	case .Binary_Op:
		if m.Op_Kind(n.aux_u32) == .Concat {
			for c in m.ast_children(ctx, ref) {
				validate_native_expr(ctx, c)
			}
		}
	case .List_Lit:
		for c in m.ast_children(ctx, ref) {
			validate_native_expr(ctx, c)
		}
	case .Record_Lit:
		if rv, ok := m.ast_record_lit(ctx, ref); ok {
			for f in rv.fields {
				validate_native_expr(ctx, f.value)
			}
		}
	case .Call:
		if cv, ok := m.ast_call(ctx, ref); ok {
			if is_style_raw_callee(cv.callee_name) {
				return
			}
			for a in cv.args {
				validate_native_expr(ctx, a.value)
			}
		}
	case .If_Expr:
		ch := m.ast_children(ctx, ref)
		if len(ch) >= 2 {
			validate_native_expr(ctx, ch[1])
		}
		if len(ch) >= 3 {
			validate_native_expr(ctx, ch[2])
		}
	case .Match_Expr:
		ch := m.ast_children(ctx, ref)
		for i := 1; i < len(ch); i += 1 {
			arm := ch[i]
			if m.ast_valid(ctx, arm) && m.ast_kind(ctx, arm) == .Match_Arm {
				ach := m.ast_children(ctx, arm)
				if len(ach) >= 3 {
					validate_native_expr(ctx, ach[2])
				}
			}
		}
	}
}

@(private = "file")
validate_compile_native_subset :: proc(ctx: ^m.Context, fv: m.Fn_Decl_View) {
	ui_mode := m.target_cfg(ctx, "ui", "")
	explicit_aether := strings.contains(ctx.invoke_args_src, "\"aether\"") ||
		(strings.contains(ctx.invoke_args_src, "portable:") && strings.contains(ctx.invoke_args_src, "true"))
	if ui_mode != "aether" && !explicit_aether {
		return
	}
	validate_native_expr(ctx, fv.body)
}

// ============================================================================
// Phase 3 (Specialize): Compile-Time Folding, Cross-Recipe Inlining & Tables
// ============================================================================

Style_Expr_Kind :: enum u8 {
	Dynamic,
	Static,
	If_Expr,
	Match_Expr,
	Merge_List,
	Tail_Merge,   // Finite prefix + 1 or more trailing dynamic overrides with fast path
	Lookup_Table, // Pre-merged flat string table + compact index expression / tree
}

Style_Match_Arm :: struct {
	pat_src:   string,
	guard_src: string,
	body:      ^Style_Expr,
}

Style_Expr :: struct {
	kind:          Style_Expr_Kind,
	text:          string,            // Static merged value OR Dynamic expression source
	cond_src:      string,            // If_Expr condition OR Match_Expr scrutinee
	scrut_ref:     m.Node_Ref,        // Match_Expr scrutinee AST node (for sema_node_type)
	then_branch:   ^Style_Expr,       // If_Expr then
	else_branch:   ^Style_Expr,       // If_Expr else
	arms:          []Style_Match_Arm, // Match_Expr arms
	items:         []^Style_Expr,     // Merge_List items OR Tail_Merge dynamic tails
	prefix:        ^Style_Expr,       // Tail_Merge finite prefix
	table_entries: []string,          // Lookup_Table pre-merged leaf strings
	index_code:    string,            // Lookup_Table flat index expression
	index_tree:    ^Style_Expr,       // Lookup_Table fallback integer-leaf decision tree
}

Local_Binding_Info :: struct {
	name:           string,
	expr:           ^Style_Expr,
	reassigned:     bool,
	used_in_merge:  bool,
	used_elsewhere: bool,
	stmt_idx:       int,
}

Hoisted_Bind :: struct {
	name:     string,
	type_ann: string,
	code:     string,
}

Hoisted_Table :: struct {
	name:    string,
	entries: []string,
}

Compile_State :: struct {
	ctx:          ^m.Context,
	style_alias:  string,
	orig_fn_name: string,
	fn_ident:     string,
	locals:       [dynamic]Local_Binding_Info,
	hoisted:      [dynamic]Hoisted_Bind,
	tables:       [dynamic]Hoisted_Table,
	temp_id:      u32,
	tbl_id:       u32,
	inline_depth: int,
	any_folded:   bool,
}

@(private = "file")
new_style_expr :: proc(cs: ^Compile_State, se: Style_Expr) -> ^Style_Expr {
	p := new(Style_Expr, cs.ctx.arena)
	p^ = se
	if p.scrut_ref == 0 && p.kind != .Match_Expr {
		p.scrut_ref = m.INVALID_NODE_REF
	}
	return p
}

@(private = "file")
find_local :: proc(cs: ^Compile_State, name: string) -> ^Local_Binding_Info {
	for &lb in cs.locals {
		if lb.name == name {
			return &lb
		}
	}
	return nil
}

@(private = "file")
is_finite_expr :: proc(e: ^Style_Expr) -> bool {
	if e == nil {
		return true
	}
	#partial switch e.kind {
	case .Static:
		return true
	case .If_Expr:
		return is_finite_expr(e.then_branch) && is_finite_expr(e.else_branch)
	case .Match_Expr:
		for arm in e.arms {
			if !is_finite_expr(arm.body) {
				return false
			}
		}
		return true
	}
	return false
}

@(private = "file")
count_finite_leaves :: proc(e: ^Style_Expr) -> int {
	if e == nil {
		return 1
	}
	#partial switch e.kind {
	case .Static:
		return 1
	case .If_Expr:
		return count_finite_leaves(e.then_branch) + count_finite_leaves(e.else_branch)
	case .Match_Expr:
		tot := 0
		for arm in e.arms {
			tot += count_finite_leaves(arm.body)
		}
		return max(tot, 1)
	}
	return 1
}

// ============================================================================
// Compact Serialization / Deserialization of Style_Expr for #style.__recipeMeta
// ============================================================================

@(private = "file")
enc_len_str :: proc(cb: ^m.Code_Builder, s: string) {
	m.cb_u32(cb, u32(len(s)))
	m.cb_byte(cb, ':')
	m.cb_str(cb, s)
}

@(private = "file")
encode_style_expr :: proc(cb: ^m.Code_Builder, e: ^Style_Expr) -> bool {
	if e == nil {
		m.cb_str(cb, "S0:")
		return true
	}
	#partial switch e.kind {
	case .Static:
		m.cb_byte(cb, 'S')
		enc_len_str(cb, e.text)
		return true
	case .Dynamic:
		m.cb_byte(cb, 'D')
		enc_len_str(cb, e.text)
		return true
	case .If_Expr:
		m.cb_byte(cb, 'I')
		enc_len_str(cb, e.cond_src)
		return encode_style_expr(cb, e.then_branch) && encode_style_expr(cb, e.else_branch)
	case .Match_Expr:
		m.cb_byte(cb, 'M')
		enc_len_str(cb, e.cond_src)
		m.cb_u32(cb, u32(len(e.arms)))
		m.cb_byte(cb, ';')
		for arm in e.arms {
			enc_len_str(cb, arm.pat_src)
			enc_len_str(cb, arm.guard_src)
			if !encode_style_expr(cb, arm.body) {
				return false
			}
		}
		return true
	case .Merge_List:
		m.cb_byte(cb, 'L')
		m.cb_u32(cb, u32(len(e.items)))
		m.cb_byte(cb, ';')
		for it in e.items {
			if !encode_style_expr(cb, it) {
				return false
			}
		}
		return true
	case .Tail_Merge:
		m.cb_byte(cb, 'T')
		if !encode_style_expr(cb, e.prefix) {
			return false
		}
		m.cb_u32(cb, u32(len(e.items)))
		m.cb_byte(cb, ';')
		for it in e.items {
			if !encode_style_expr(cb, it) {
				return false
			}
		}
		return true
	}
	return false
}

@(private = "file")
Recipe_Dec :: struct {
	src: string,
	pos: int,
	ok:  bool,
}

@(private = "file")
dec_uint :: proc(d: ^Recipe_Dec) -> int {
	if !d.ok || d.pos >= len(d.src) {
		d.ok = false
		return 0
	}
	start := d.pos
	v := 0
	for d.pos < len(d.src) && d.src[d.pos] >= '0' && d.src[d.pos] <= '9' {
		v = v * 10 + int(d.src[d.pos] - '0')
		d.pos += 1
	}
	if d.pos == start {
		d.ok = false
		return 0
	}
	return v
}

@(private = "file")
dec_expect :: proc(d: ^Recipe_Dec, ch: u8) {
	if !d.ok || d.pos >= len(d.src) || d.src[d.pos] != ch {
		d.ok = false
		return
	}
	d.pos += 1
}

@(private = "file")
dec_len_str :: proc(d: ^Recipe_Dec) -> string {
	n := dec_uint(d)
	dec_expect(d, ':')
	if !d.ok || n < 0 || d.pos + n > len(d.src) {
		d.ok = false
		return ""
	}
	s := d.src[d.pos : d.pos + n]
	d.pos += n
	return s
}

@(private = "file")
decode_style_expr :: proc(cs: ^Compile_State, d: ^Recipe_Dec, depth: int) -> ^Style_Expr {
	if !d.ok || depth > 24 || d.pos >= len(d.src) {
		d.ok = false
		return nil
	}
	tag := d.src[d.pos]
	d.pos += 1
	switch tag {
	case 'S':
		txt := dec_len_str(d)
		return new_style_expr(cs, Style_Expr{kind = .Static, text = txt})
	case 'D':
		txt := dec_len_str(d)
		return new_style_expr(cs, Style_Expr{kind = .Dynamic, text = txt})
	case 'I':
		cond := dec_len_str(d)
		tb := decode_style_expr(cs, d, depth + 1)
		eb := decode_style_expr(cs, d, depth + 1)
		return new_style_expr(cs, Style_Expr{
			kind        = .If_Expr,
			cond_src    = cond,
			then_branch = tb,
			else_branch = eb,
		})
	case 'M':
		scrut := dec_len_str(d)
		narms := dec_uint(d)
		dec_expect(d, ';')
		if !d.ok || narms < 0 || narms > 64 {
			d.ok = false
			return nil
		}
		arms := make([]Style_Match_Arm, narms, cs.ctx.arena)
		for i := 0; i < narms && d.ok; i += 1 {
			p := dec_len_str(d)
			g := dec_len_str(d)
			b := decode_style_expr(cs, d, depth + 1)
			arms[i] = Style_Match_Arm{pat_src = p, guard_src = g, body = b}
		}
		return new_style_expr(cs, Style_Expr{
			kind      = .Match_Expr,
			cond_src  = scrut,
			scrut_ref = m.INVALID_NODE_REF,
			arms      = arms,
		})
	case 'L':
		nitems := dec_uint(d)
		dec_expect(d, ';')
		if !d.ok || nitems < 0 || nitems > 64 {
			d.ok = false
			return nil
		}
		items := make([]^Style_Expr, nitems, cs.ctx.arena)
		for i := 0; i < nitems && d.ok; i += 1 {
			items[i] = decode_style_expr(cs, d, depth + 1)
		}
		return new_style_expr(cs, Style_Expr{kind = .Merge_List, items = items})
	case 'T':
		pref := decode_style_expr(cs, d, depth + 1)
		ntails := dec_uint(d)
		dec_expect(d, ';')
		if !d.ok || ntails < 0 || ntails > 32 {
			d.ok = false
			return nil
		}
		tails := make([]^Style_Expr, ntails, cs.ctx.arena)
		for i := 0; i < ntails && d.ok; i += 1 {
			tails[i] = decode_style_expr(cs, d, depth + 1)
		}
		return new_style_expr(cs, Style_Expr{kind = .Tail_Merge, prefix = pref, items = tails})
	}
	d.ok = false
	return nil
}

@(private = "file")
extract_quoted_attr_arg :: proc(ctx: ^m.Context, raw: string) -> (string, bool) {
	first := strings.index_byte(raw, '"')
	if first < 0 || first + 1 >= len(raw) {
		return "", false
	}
	buf := make([dynamic]u8, 0, len(raw), ctx.arena)
	i := first + 1
	for i < len(raw) {
		c := raw[i]
		if c == '"' {
			return string(buf[:]), true
		}
		if c == '\\' && i + 1 < len(raw) {
			nx := raw[i + 1]
			switch nx {
			case '"':  append(&buf, '"')
			case '\\': append(&buf, '\\')
			case 'n':  append(&buf, '\n')
			case 'r':  append(&buf, '\r')
			case 't':  append(&buf, '\t')
			case '{':  append(&buf, '{')
			case '}':  append(&buf, '}')
			case '$':  append(&buf, '$')
			case:
				append(&buf, '\\')
				append(&buf, nx)
			}
			i += 2
			continue
		}
		append(&buf, c)
		i += 1
	}
	return "", false
}

@(private = "file")
build_recipe_meta_str :: proc(ctx: ^m.Context, fv: m.Fn_Decl_View) -> (string, bool) {
	if !m.ast_valid(ctx, fv.body) {
		return "", false
	}
	// Only record string-returning recipes (skip multi-slot record-returning functions)
	if m.ast_valid(ctx, fv.ret_type) {
		rt := strings.trim_space(m.ast_node_source(ctx, fv.ret_type))
		if len(rt) > 0 && rt != "String" {
			return "", false
		}
	}
	stmts: []m.Node_Ref
	if m.ast_kind(ctx, fv.body) == .Block {
		stmts = m.ast_children(ctx, fv.body)
	} else {
		single := make([]m.Node_Ref, 1, ctx.arena)
		single[0] = fv.body
		stmts = single
	}
	if len(stmts) == 0 {
		return "", false
	}
	cs := Compile_State{
		ctx          = ctx,
		style_alias  = "style",
		orig_fn_name = fv.name,
		fn_ident     = sanitize_fn_ident(fv.name, ctx.arena),
		locals       = make([dynamic]Local_Binding_Info, 0, 8, ctx.arena),
		hoisted      = make([dynamic]Hoisted_Bind, 0, 4, ctx.arena),
		tables       = make([dynamic]Hoisted_Table, 0, 2, ctx.arena),
	}
	// Ensure all prefix statements are pure single-assignment local bindings
	for i := 0; i < len(stmts) - 1; i += 1 {
		sref := stmts[i]
		if m.ast_kind(ctx, sref) != .Assign {
			return "", false
		}
		ach := m.ast_children(ctx, sref)
		if len(ach) != 2 || m.ast_kind(ctx, ach[0]) != .Ident_Lower {
			return "", false
		}
		lname := m.ast_text(ctx, ach[0])
		if find_local(&cs, lname) != nil {
			return "", false
		}
		rhs_se := analyze_style_expr_raw(&cs, ach[1], false)
		append(&cs.locals, Local_Binding_Info{
			name     = lname,
			expr     = rhs_se,
			stmt_idx = i,
		})
	}
	last_stmt := stmts[len(stmts) - 1]
	last_expr := last_stmt
	if m.ast_kind(ctx, last_stmt) == .Return_Stmt {
		rch := m.ast_children(ctx, last_stmt)
		if len(rch) == 0 {
			return "", false
		}
		last_expr = rch[0]
	}
	u := unwrap_paren(ctx, last_expr)
	if !m.ast_valid(ctx, u) || m.ast_kind(ctx, u) == .Record_Lit {
		return "", false
	}
	if m.ast_kind(ctx, u) == .Call {
		if cv, cok := m.ast_call(ctx, u); cok && cv.is_record_call {
			return "", false
		}
	}
	// Build raw (unexpanded) Style_Expr for metadata: ZERO merge distribution in Phase.Syntax!
	// Keeps buttonStyle metadata compact (~450 B) and slashes compile-time Wasm fuel!
	body_se := analyze_style_expr_raw(&cs, u, false)
	if body_se == nil {
		return "", false
	}
	// Reject if any non-inlined local variable would be left dangling in caller scope
	for lb in cs.locals {
		if lb.used_elsewhere && !is_finite_expr(lb.expr) {
			return "", false
		}
	}
	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, 256)
	m.cb_str(&cb, "R1|")
	m.cb_u32(&cb, u32(len(fv.params)))
	m.cb_byte(&cb, ';')
	for p in fv.params {
		enc_len_str(&cb, p.name)
	}
	m.cb_byte(&cb, '|')
	if !encode_style_expr(&cb, body_se) {
		return "", false
	}
	return m.cb_string(&cb), true
}

// ============================================================================
// Finite Expression Merging & Compact Lookup-Table Construction
// ============================================================================

@(private = "file")
merge_finite_pair :: proc(cs: ^Compile_State, lhs, rhs: ^Style_Expr) -> ^Style_Expr {
	if lhs == nil || (lhs.kind == .Static && len(lhs.text) == 0) {
		return normalize_finite_expr(cs, rhs)
	}
	if rhs == nil || (rhs.kind == .Static && len(rhs.text) == 0) {
		return normalize_finite_expr(cs, lhs)
	}
	if lhs.kind == .Static && rhs.kind == .Static {
		merged := merge_two(lhs.text, rhs.text, cs.ctx.arena)
		return new_style_expr(cs, Style_Expr{kind = .Static, text = merged})
	}
	if lhs.kind == .If_Expr {
		return new_style_expr(cs, Style_Expr{
			kind        = .If_Expr,
			cond_src    = lhs.cond_src,
			then_branch = merge_finite_pair(cs, lhs.then_branch, rhs),
			else_branch = merge_finite_pair(cs, lhs.else_branch, rhs),
		})
	}
	if lhs.kind == .Match_Expr {
		new_arms := make([]Style_Match_Arm, len(lhs.arms), cs.ctx.arena)
		for arm, i in lhs.arms {
			new_arms[i] = Style_Match_Arm{
				pat_src   = arm.pat_src,
				guard_src = arm.guard_src,
				body      = merge_finite_pair(cs, arm.body, rhs),
			}
		}
		return new_style_expr(cs, Style_Expr{
			kind      = .Match_Expr,
			cond_src  = lhs.cond_src,
			scrut_ref = lhs.scrut_ref,
			arms      = new_arms,
		})
	}
	if rhs.kind == .If_Expr {
		return new_style_expr(cs, Style_Expr{
			kind        = .If_Expr,
			cond_src    = rhs.cond_src,
			then_branch = merge_finite_pair(cs, lhs, rhs.then_branch),
			else_branch = merge_finite_pair(cs, lhs, rhs.else_branch),
		})
	}
	if rhs.kind == .Match_Expr {
		new_arms := make([]Style_Match_Arm, len(rhs.arms), cs.ctx.arena)
		for arm, i in rhs.arms {
			new_arms[i] = Style_Match_Arm{
				pat_src   = arm.pat_src,
				guard_src = arm.guard_src,
				body      = merge_finite_pair(cs, lhs, arm.body),
			}
		}
		return new_style_expr(cs, Style_Expr{
			kind      = .Match_Expr,
			cond_src  = rhs.cond_src,
			scrut_ref = rhs.scrut_ref,
			arms      = new_arms,
		})
	}
	return lhs
}

@(private = "file")
normalize_finite_expr :: proc(cs: ^Compile_State, e: ^Style_Expr) -> ^Style_Expr {
	if e == nil {
		return new_style_expr(cs, Style_Expr{kind = .Static, text = ""})
	}
	#partial switch e.kind {
	case .Static:
		merged := merge_class_strings({e.text}, cs.ctx.arena)
		return new_style_expr(cs, Style_Expr{kind = .Static, text = merged})
	case .If_Expr:
		return new_style_expr(cs, Style_Expr{
			kind        = .If_Expr,
			cond_src    = e.cond_src,
			then_branch = normalize_finite_expr(cs, e.then_branch),
			else_branch = normalize_finite_expr(cs, e.else_branch),
		})
	case .Match_Expr:
		new_arms := make([]Style_Match_Arm, len(e.arms), cs.ctx.arena)
		for arm, i in e.arms {
			new_arms[i] = Style_Match_Arm{
				pat_src   = arm.pat_src,
				guard_src = arm.guard_src,
				body      = normalize_finite_expr(cs, arm.body),
			}
		}
		return new_style_expr(cs, Style_Expr{
			kind      = .Match_Expr,
			cond_src  = e.cond_src,
			scrut_ref = e.scrut_ref,
			arms      = new_arms,
		})
	}
	return e
}

@(private = "file")
Rect_Dim :: struct {
	item_idx:      int,
	size:          int,
	vals:          []string,
	idx_expr:      string,
	is_direct_tag: bool,
}

@(private = "file")
pat_matches_ctor :: proc(pat_src: string, ctor_name: string) -> bool {
	p := strings.trim_space(pat_src)
	if p == "_" {
		return true
	}
	// Handle or-patterns: A | B
	if strings.index_byte(p, '|') >= 0 {
		rest := p
		for len(rest) > 0 {
			bar := strings.index_byte(rest, '|')
			part := rest[:bar] if bar >= 0 else rest
			if pat_matches_ctor(part, ctor_name) {
				return true
			}
			if bar < 0 {
				break
			}
			rest = rest[bar + 1:]
		}
		return false
	}
	if p == ctor_name {
		return true
	}
	if dot := strings.last_index_byte(p, '.'); dot >= 0 && dot + 1 < len(p) {
		return p[dot + 1:] == ctor_name
	}
	return false
}

@(private = "file")
try_resolve_unit_enum_dim :: proc(cs: ^Compile_State, e: ^Style_Expr) -> (vals: []string, idx_expr: string, ok: bool) {
	ctx := cs.ctx
	if ctx.phase != .Specialize || !m.target_emit_js(ctx) {
		return nil, "", false
	}
	enum_type := ""
	if m.ast_valid(ctx, e.scrut_ref) {
		if tv, tok := m.sema_node_type(ctx, e.scrut_ref); tok && len(tv.name) > 0 {
			enum_type = tv.name
		}
	}
	if len(enum_type) == 0 {
		// Fallback for deserialized cross-recipe matches: infer enum name from first Enum.Ctor pattern
		for arm in e.arms {
			p := strings.trim_space(arm.pat_src)
			if dot := strings.last_index_byte(p, '.'); dot > 0 && strings.index_byte(p, '|') < 0 {
				enum_type = p[:dot]
				break
			}
		}
	}
	if len(enum_type) == 0 {
		return nil, "", false
	}
	ti, tiok := m.sema_type_info(ctx, enum_type)
	if !tiok || ti.kind != "enum" || len(ti.ctors) < 2 || len(ti.ctors) > MAX_SPECIALIZE_LEAVES {
		return nil, "", false
	}
	c_cnt := len(ti.ctors)
	seen_tag := make([]bool, c_cnt, ctx.arena)
	tag_vals := make([]string, c_cnt, ctx.arena)
	for c in ti.ctors {
		if len(c.fields) > 0 || int(c.tag) >= c_cnt || seen_tag[c.tag] {
			return nil, "", false
		}
		matched := false
		for arm in e.arms {
			if len(arm.guard_src) > 0 || arm.body == nil || arm.body.kind != .Static {
				return nil, "", false
			}
			if pat_matches_ctor(arm.pat_src, c.name) {
				tag_vals[c.tag] = arm.body.text
				seen_tag[c.tag] = true
				matched = true
				break
			}
		}
		if !matched {
			return nil, "", false
		}
	}
	expr := strings.concatenate({cs.style_alias, ".__jsEnumTag(", e.cond_src, ")"}, ctx.arena)
	return tag_vals, expr, true
}

@(private = "file")
try_build_rect_lookup_table :: proc(cs: ^Compile_State, items: []^Style_Expr) -> (^Style_Expr, bool) {
	ctx := cs.ctx
	if ctx.phase != .Specialize {
		return nil, false
	}
	dims := make([dynamic]Rect_Dim, 0, 4, ctx.arena)
	prod := 1
	for it, idx in items {
		if it == nil || it.kind == .Static {
			continue
		}
		if it.kind == .If_Expr && it.then_branch != nil && it.else_branch != nil &&
			it.then_branch.kind == .Static && it.else_branch.kind == .Static {
			prod *= 2
			if prod > MAX_SPECIALIZE_LEAVES {
				return nil, false
			}
			vals := make([]string, 2, ctx.arena)
			vals[0] = it.else_branch.text
			vals[1] = it.then_branch.text
			idx_e := strings.concatenate({"(if ", it.cond_src, " then 1 else 0 end)"}, ctx.arena)
			append(&dims, Rect_Dim{item_idx = idx, size = 2, vals = vals, idx_expr = idx_e})
			continue
		}
		if it.kind == .Match_Expr && len(it.arms) >= 2 {
			all_static := true
			for arm in it.arms {
				if len(arm.guard_src) > 0 || arm.body == nil || arm.body.kind != .Static {
					all_static = false
					break
				}
			}
			if !all_static {
				return nil, false
			}
			if tvals, texpr, tok := try_resolve_unit_enum_dim(cs, it); tok {
				prod *= len(tvals)
				if prod > MAX_SPECIALIZE_LEAVES {
					return nil, false
				}
				append(&dims, Rect_Dim{
					item_idx      = idx,
					size          = len(tvals),
					vals          = tvals,
					idx_expr      = texpr,
					is_direct_tag = true,
				})
				continue
			}
			prod *= len(it.arms)
			if prod > MAX_SPECIALIZE_LEAVES {
				return nil, false
			}
			vals := make([]string, len(it.arms), ctx.arena)
			mcb: m.Code_Builder
			m.code_builder_init(&mcb, ctx, 128)
			m.cb_str(&mcb, "(match ")
			m.cb_str(&mcb, it.cond_src)
			m.cb_str(&mcb, " with ")
			for arm, ai in it.arms {
				vals[ai] = arm.body.text
				if ai > 0 {
					m.cb_str(&mcb, " ")
				}
				m.cb_str(&mcb, arm.pat_src)
				m.cb_str(&mcb, " then ")
				m.cb_i64(&mcb, i64(ai))
			}
			m.cb_str(&mcb, " end)")
			append(&dims, Rect_Dim{item_idx = idx, size = len(it.arms), vals = vals, idx_expr = m.cb_string(&mcb)})
			continue
		}
		return nil, false
	}

	if len(dims) == 0 {
		return nil, false
	}
	use_table := (prod >= 4 && prod <= MAX_SPECIALIZE_LEAVES) ||
		(m.target_emit_js(ctx) && len(dims) == 1 && dims[0].is_direct_tag && prod >= 3)
	if !use_table {
		return nil, false
	}

	// Compute strides & pre-merged flat table entries in exact left-to-right item order!
	strides := make([]int, len(dims), ctx.arena)
	s := 1
	for d := len(dims) - 1; d >= 0; d -= 1 {
		strides[d] = s
		s *= dims[d].size
	}

	entries := make([]string, prod, ctx.arena)
	chunks := make([]string, len(items), ctx.arena)
	for flat := 0; flat < prod; flat += 1 {
		dim_cur := 0
		for it, k in items {
			if it == nil {
				chunks[k] = ""
			} else if it.kind == .Static {
				chunks[k] = it.text
			} else {
				d_idx := (flat / strides[dim_cur]) % dims[dim_cur].size
				chunks[k] = dims[dim_cur].vals[d_idx]
				dim_cur += 1
			}
		}
		entries[flat] = merge_class_strings(chunks, ctx.arena)
	}

	// Build compact 1D flat lookup-table index expression.
	// On JS, for unit-enum dims (tags in 0..31), emit raw shift-add on (tag & 31) so Core IR
	// proves int32 range and emits native `<<` + `+` (zero `|| 0`, zero Math.imul, single array load!).
	icb: m.Code_Builder
	m.code_builder_init(&icb, ctx, 96)
	for dim, d in dims {
		if d > 0 {
			m.cb_str(&icb, " + ")
		}
		st := strides[d]
		if st == 1 {
			m.cb_str(&icb, dim.idx_expr)
		} else if m.target_emit_js(ctx) && dim.is_direct_tag && dim.size <= 32 && st <= 32 {
			masked := strings.concatenate({"(", dim.idx_expr, " & 31)"}, ctx.arena)
			// Binary shift-add decomposition of st (guaranteed <= 3 terms for st <= 32)
			first_bit := true
			for bit := u32(5); bit > 0; bit -= 1 {
				if (u32(st) & (u32(1) << bit)) != 0 {
					if !first_bit {
						m.cb_str(&icb, " + ")
					}
					m.cb_byte(&icb, '(')
					m.cb_str(&icb, masked)
					m.cb_str(&icb, " << ")
					m.cb_u32(&icb, bit)
					m.cb_byte(&icb, ')')
					first_bit = false
				}
			}
			if (u32(st) & 1) != 0 {
				if !first_bit {
					m.cb_str(&icb, " + ")
				}
				m.cb_str(&icb, masked)
			}
		} else {
			m.cb_str(&icb, dim.idx_expr)
			m.cb_str(&icb, " * ")
			m.cb_i64(&icb, i64(st))
		}
	}

	return new_style_expr(cs, Style_Expr{
		kind          = .Lookup_Table,
		table_entries = entries,
		index_code    = m.cb_string(&icb),
	}), true
}

@(private = "file")
intern_table_leaf :: proc(leaves: ^[dynamic]string, val: string) -> int {
	for ex, i in leaves^ {
		if ex == val {
			return i
		}
	}
	idx := len(leaves^)
	append(leaves, val)
	return idx
}

@(private = "file")
build_index_tree :: proc(cs: ^Compile_State, e: ^Style_Expr, leaves: ^[dynamic]string) -> ^Style_Expr {
	if e == nil || e.kind == .Static {
		val := e.text if e != nil else ""
		idx := intern_table_leaf(leaves, val)
		buf: [16]u8
		s := strconv.write_int(buf[:], i64(idx), 10)
		s_clone, _ := strings.clone(s, cs.ctx.arena)
		return new_style_expr(cs, Style_Expr{kind = .Dynamic, text = s_clone})
	}
	if e.kind == .If_Expr {
		return new_style_expr(cs, Style_Expr{
			kind        = .If_Expr,
			cond_src    = e.cond_src,
			then_branch = build_index_tree(cs, e.then_branch, leaves),
			else_branch = build_index_tree(cs, e.else_branch, leaves),
		})
	}
	if e.kind == .Match_Expr {
		new_arms := make([]Style_Match_Arm, len(e.arms), cs.ctx.arena)
		for arm, i in e.arms {
			new_arms[i] = Style_Match_Arm{
				pat_src   = arm.pat_src,
				guard_src = arm.guard_src,
				body      = build_index_tree(cs, arm.body, leaves),
			}
		}
		return new_style_expr(cs, Style_Expr{
			kind      = .Match_Expr,
			cond_src  = e.cond_src,
			scrut_ref = e.scrut_ref,
			arms      = new_arms,
		})
	}
	return e
}

@(private = "file")
maybe_compact_finite_to_table :: proc(cs: ^Compile_State, e: ^Style_Expr) -> ^Style_Expr {
	if cs.ctx.phase != .Specialize || e == nil || e.kind == .Static || e.kind == .Lookup_Table {
		return e
	}
	if !is_finite_expr(e) {
		return e
	}
	leaves := count_finite_leaves(e)
	if leaves < 4 || leaves > MAX_SPECIALIZE_LEAVES {
		return e
	}
	unique := make([dynamic]string, 0, leaves, cs.ctx.arena)
	idx_tree := build_index_tree(cs, e, &unique)
	if len(unique) == 1 {
		return new_style_expr(cs, Style_Expr{kind = .Static, text = unique[0]})
	}
	return new_style_expr(cs, Style_Expr{
		kind          = .Lookup_Table,
		table_entries = unique[:],
		index_tree    = idx_tree,
	})
}

@(private = "file")
fold_finite_sequence :: proc(cs: ^Compile_State, items: []^Style_Expr) -> (^Style_Expr, bool) {
	if len(items) == 0 {
		return new_style_expr(cs, Style_Expr{kind = .Static, text = ""}), true
	}
	if tbl, ok := try_build_rect_lookup_table(cs, items); ok {
		return tbl, true
	}
	prod := 1
	for it in items {
		if !is_finite_expr(it) {
			return nil, false
		}
		prod *= count_finite_leaves(it)
		if prod > MAX_SPECIALIZE_LEAVES {
			return nil, false
		}
	}
	acc := normalize_finite_expr(cs, items[0])
	for i := 1; i < len(items); i += 1 {
		acc = merge_finite_pair(cs, acc, items[i])
	}
	return maybe_compact_finite_to_table(cs, acc), true
}

@(private = "file")
simplify_merge_items :: proc(cs: ^Compile_State, raw_items: []^Style_Expr) -> ^Style_Expr {
	cs.any_folded = true
	// 1. Flatten nested Merge_List / Tail_Merge and drop empty Static("")
	flat := make([dynamic]^Style_Expr, 0, len(raw_items) + 4, cs.ctx.arena)
	for it in raw_items {
		if it == nil {
			continue
		}
		if it.kind == .Merge_List {
			for sub in it.items {
				if sub != nil && !(sub.kind == .Static && len(sub.text) == 0) {
					append(&flat, sub)
				}
			}
		} else if it.kind == .Tail_Merge {
			if it.prefix != nil && !(it.prefix.kind == .Static && len(it.prefix.text) == 0) {
				append(&flat, it.prefix)
			}
			for tail in it.items {
				append(&flat, tail)
			}
		} else if it.kind == .Static && len(it.text) == 0 {
			continue
		} else {
			append(&flat, it)
		}
	}

	// 2. Coalesce adjacent Static items
	coal := make([dynamic]^Style_Expr, 0, len(flat), cs.ctx.arena)
	for it in flat {
		if it.kind == .Static {
			norm := merge_class_strings({it.text}, cs.ctx.arena)
			if len(norm) == 0 {
				continue
			}
			if len(coal) > 0 && coal[len(coal) - 1].kind == .Static {
				prev := coal[len(coal) - 1]
				prev.text = merge_two(prev.text, norm, cs.ctx.arena)
			} else {
				append(&coal, new_style_expr(cs, Style_Expr{kind = .Static, text = norm}))
			}
		} else {
			append(&coal, it)
		}
	}

	if len(coal) == 0 {
		return new_style_expr(cs, Style_Expr{kind = .Static, text = ""})
	}
	if len(coal) == 1 && is_finite_expr(coal[0]) {
		if tbl, ok := try_build_rect_lookup_table(cs, coal[:]); ok {
			return tbl
		}
		return maybe_compact_finite_to_table(cs, normalize_finite_expr(cs, coal[0]))
	}

	// 3. Find longest finite prefix
	split_idx := 0
	for split_idx < len(coal) && is_finite_expr(coal[split_idx]) {
		split_idx += 1
	}

	// Case A: ALL items are finite!
	if split_idx == len(coal) {
		if folded, ok := fold_finite_sequence(cs, coal[:]); ok {
			return folded
		}
		if len(coal) >= 2 && coal[0].kind == .Static && count_finite_leaves(coal[1]) <= MAX_SPECIALIZE_LEAVES {
			merged01 := maybe_compact_finite_to_table(cs, merge_finite_pair(cs, coal[0], coal[1]))
			rest := make([]^Style_Expr, len(coal) - 1, cs.ctx.arena)
			rest[0] = merged01
			for i := 2; i < len(coal); i += 1 {
				rest[i - 1] = coal[i]
			}
			return new_style_expr(cs, Style_Expr{kind = .Merge_List, items = rest})
		}
		return new_style_expr(cs, Style_Expr{kind = .Merge_List, items = coal[:]})
	}

	// Case B: Finite prefix followed ONLY by Dynamic trailing overrides!
	all_tail_dyn := split_idx > 0
	for i := split_idx; i < len(coal); i += 1 {
		if coal[i].kind != .Dynamic {
			all_tail_dyn = false
			break
		}
	}
	if all_tail_dyn {
		if prefix_folded, ok := fold_finite_sequence(cs, coal[:split_idx]); ok {
			tails := make([]^Style_Expr, len(coal) - split_idx, cs.ctx.arena)
			copy(tails, coal[split_idx:])
			return new_style_expr(cs, Style_Expr{
				kind   = .Tail_Merge,
				prefix = prefix_folded,
				items  = tails,
			})
		}
	}

	// Case C: Mixed dynamic/static — fold finite chunks while preserving order
	out := make([dynamic]^Style_Expr, 0, len(coal), cs.ctx.arena)
	i := 0
	for i < len(coal) {
		if is_finite_expr(coal[i]) {
			j := i
			for j < len(coal) && is_finite_expr(coal[j]) {
				j += 1
			}
			if j - i > 1 {
				if sub, ok := fold_finite_sequence(cs, coal[i:j]); ok {
					append(&out, sub)
					i = j
					continue
				}
			}
		}
		append(&out, coal[i])
		i += 1
	}
	return new_style_expr(cs, Style_Expr{kind = .Merge_List, items = out[:]})
}

// ============================================================================
// Cross-Recipe Inlining & Parameter Substitution + Constant Folding
// ============================================================================

@(private = "file")
Subst_Entry :: struct {
	key:   string, // either "param.field" or "param"
	val:   string,
	is_dot: bool,
}

@(private = "file")
subst_src_idents :: proc(src: string, subs: []Subst_Entry, alloc := context.allocator) -> string {
	if len(subs) == 0 || len(src) == 0 {
		return src
	}
	out := make([dynamic]u8, 0, len(src) + 16, alloc)
	n := len(src)
	i := 0
	in_str := false
	for i < n {
		c := src[i]
		if in_str {
			append(&out, c)
			if c == '\\' && i + 1 < n {
				append(&out, src[i + 1])
				i += 2
				continue
			}
			if c == '"' {
				in_str = false
			}
			i += 1
			continue
		}
		if c == '"' {
			in_str = true
			append(&out, c)
			i += 1
			continue
		}
		prev_ok := i == 0 || (!is_ident_char(src[i - 1]) && src[i - 1] != '.')
		if prev_ok && is_ident_char(c) {
			matched := false
			// Try longest/dotted keys first (param.field before param)
			for sub in subs {
				if !sub.is_dot { continue }
				klen := len(sub.key)
				if i + klen <= n && src[i : i + klen] == sub.key {
					after_ok := (i + klen == n) || !is_ident_char(src[i + klen])
					if after_ok {
						append(&out, ..transmute([]u8)sub.val)
						i += klen
						matched = true
						break
					}
				}
			}
			if matched {
				continue
			}
			for sub in subs {
				if sub.is_dot { continue }
				klen := len(sub.key)
				if i + klen <= n && src[i : i + klen] == sub.key {
					after_ok := (i + klen == n) || !is_ident_char(src[i + klen])
					if after_ok {
						append(&out, ..transmute([]u8)sub.val)
						i += klen
						matched = true
						break
					}
				}
			}
			if matched {
				continue
			}
		}
		append(&out, c)
		i += 1
	}
	return string(out[:])
}

@(private = "file")
try_parse_string_lit :: proc(ctx: ^m.Context, raw: string) -> (string, bool) {
	s := strings.trim_space(raw)
	if len(s) < 2 || s[0] != '"' || s[len(s) - 1] != '"' {
		return "", false
	}
	// Make sure closing quote is at the very end (not `"a" ++ "b"`)
	buf := make([dynamic]u8, 0, len(s), ctx.arena)
	i := 1
	for i < len(s) {
		c := s[i]
		if c == '"' {
			if i == len(s) - 1 {
				return string(buf[:]), true
			}
			return "", false
		}
		if c == '\\' && i + 1 < len(s) {
			nx := s[i + 1]
			switch nx {
			case '"':  append(&buf, '"')
			case '\\': append(&buf, '\\')
			case 'n':  append(&buf, '\n')
			case 'r':  append(&buf, '\r')
			case 't':  append(&buf, '\t')
			case:
				append(&buf, '\\')
				append(&buf, nx)
			}
			i += 2
			continue
		}
		if c == '{' {
			// Interpolated string — not static
			return "", false
		}
		append(&buf, c)
		i += 1
	}
	return "", false
}

@(private = "file")
is_const_atom_expr :: proc(raw: string) -> bool {
	s := strings.trim_space(raw)
	if len(s) == 0 {
		return false
	}
	if s == "true" || s == "false" {
		return true
	}
	if s[0] == '"' && s[len(s) - 1] == '"' {
		return true
	}
	// Uppercase enum ctor like `ButtonVariant.Destructive` or `Size.Sm`
	if s[0] >= 'A' && s[0] <= 'Z' {
		for i := 0; i < len(s); i += 1 {
			c := s[i]
			if !is_ident_char(c) && c != '.' {
				return false
			}
		}
		return true
	}
	// Integer literal
	start := 1 if (s[0] == '-' && len(s) > 1) else 0
	for i := start; i < len(s); i += 1 {
		if s[i] < '0' || s[i] > '9' {
			return false
		}
	}
	return len(s) > start
}

@(private = "file")
try_eval_const_bool :: proc(raw: string) -> (val: bool, ok: bool) {
	s := strings.trim_space(raw)
	if s == "true" { return true, true }
	if s == "false" { return false, true }
	// Handle `A and B`
	if idx := strings.index(s, " and "); idx > 0 {
		lv, lok := try_eval_const_bool(s[:idx])
		rv, rok := try_eval_const_bool(s[idx + 5:])
		if lok && !lv { return false, true }
		if lok && rok { return lv && rv, true }
		return false, false
	}
	// Handle `A or B`
	if idx := strings.index(s, " or "); idx > 0 {
		lv, lok := try_eval_const_bool(s[:idx])
		rv, rok := try_eval_const_bool(s[idx + 4:])
		if lok && lv { return true, true }
		if lok && rok { return lv || rv, true }
		return false, false
	}
	// Handle `A == B` or `A != B` on concrete atoms
	if idx := strings.index(s, " == "); idx > 0 {
		l := strings.trim_space(s[:idx])
		r := strings.trim_space(s[idx + 4:])
		if is_const_atom_expr(l) && is_const_atom_expr(r) {
			return l == r, true
		}
	}
	if idx := strings.index(s, " != "); idx > 0 {
		l := strings.trim_space(s[:idx])
		r := strings.trim_space(s[idx + 4:])
		if is_const_atom_expr(l) && is_const_atom_expr(r) {
			return l != r, true
		}
	}
	return false, false
}

@(private = "file")
pat_matches_const_scrut :: proc(pat_src: string, scrut: string) -> bool {
	p := strings.trim_space(pat_src)
	if p == "_" {
		return true
	}
	if strings.index_byte(p, '|') >= 0 {
		rest := p
		for len(rest) > 0 {
			bar := strings.index_byte(rest, '|')
			part := rest[:bar] if bar >= 0 else rest
			if pat_matches_const_scrut(part, scrut) {
				return true
			}
			if bar < 0 { break }
			rest = rest[bar + 1:]
		}
		return false
	}
	if p == scrut {
		return true
	}
	// Match Enum.Ctor against Ctor or mod.Enum.Ctor
	if dot := strings.last_index_byte(scrut, '.'); dot >= 0 && dot + 1 < len(scrut) {
		ctor := scrut[dot + 1:]
		if p == ctor || (len(p) > len(ctor) && p[len(p) - len(ctor) - 1] == '.' && p[len(p) - len(ctor):] == ctor) {
			return true
		}
	}
	return false
}

@(private = "file")
subst_and_fold_style_expr :: proc(cs: ^Compile_State, e: ^Style_Expr, subs: []Subst_Entry) -> ^Style_Expr {
	if e == nil {
		return new_style_expr(cs, Style_Expr{kind = .Static, text = ""})
	}
	#partial switch e.kind {
	case .Static:
		return e
	case .Dynamic:
		ns := strings.trim_space(subst_src_idents(e.text, subs, cs.ctx.arena))
		if sval, is_lit := try_parse_string_lit(cs.ctx, ns); is_lit {
			return new_style_expr(cs, Style_Expr{kind = .Static, text = sval})
		}
		return new_style_expr(cs, Style_Expr{kind = .Dynamic, text = ns})
	case .If_Expr:
		nc := strings.trim_space(subst_src_idents(e.cond_src, subs, cs.ctx.arena))
		if bv, bok := try_eval_const_bool(nc); bok {
			return subst_and_fold_style_expr(cs, e.then_branch if bv else e.else_branch, subs)
		}
		tb := subst_and_fold_style_expr(cs, e.then_branch, subs)
		eb := subst_and_fold_style_expr(cs, e.else_branch, subs)
		if tb.kind == .Static && eb.kind == .Static && tb.text == eb.text {
			return tb
		}
		return new_style_expr(cs, Style_Expr{
			kind        = .If_Expr,
			cond_src    = nc,
			then_branch = tb,
			else_branch = eb,
		})
	case .Match_Expr:
		ns := strings.trim_space(subst_src_idents(e.cond_src, subs, cs.ctx.arena))
		if is_const_atom_expr(ns) {
			for arm in e.arms {
				if len(arm.guard_src) > 0 {
					break
				}
				if pat_matches_const_scrut(arm.pat_src, ns) {
					return subst_and_fold_style_expr(cs, arm.body, subs)
				}
			}
		}
		new_arms := make([]Style_Match_Arm, len(e.arms), cs.ctx.arena)
		for arm, i in e.arms {
			ng := strings.trim_space(subst_src_idents(arm.guard_src, subs, cs.ctx.arena)) if len(arm.guard_src) > 0 else ""
			new_arms[i] = Style_Match_Arm{
				pat_src   = arm.pat_src,
				guard_src = ng,
				body      = subst_and_fold_style_expr(cs, arm.body, subs),
			}
		}
		return new_style_expr(cs, Style_Expr{
			kind      = .Match_Expr,
			cond_src  = ns,
			scrut_ref = m.INVALID_NODE_REF,
			arms      = new_arms,
		})
	case .Merge_List:
		sub_items := make([]^Style_Expr, len(e.items), cs.ctx.arena)
		for it, i in e.items {
			sub_items[i] = subst_and_fold_style_expr(cs, it, subs)
		}
		return simplify_merge_items(cs, sub_items)
	case .Tail_Merge:
		all := make([]^Style_Expr, 1 + len(e.items), cs.ctx.arena)
		all[0] = subst_and_fold_style_expr(cs, e.prefix, subs)
		for it, i in e.items {
			all[1 + i] = subst_and_fold_style_expr(cs, it, subs)
		}
		return simplify_merge_items(cs, all)
	}
	return e
}

@(private = "file")
is_simple_pure_arg_expr :: proc(ctx: ^m.Context, ref: m.Node_Ref) -> bool {
	u := unwrap_paren(ctx, ref)
	if !m.ast_valid(ctx, u) {
		return true
	}
	#partial switch m.ast_kind(ctx, u) {
	case .Lit_Int, .Lit_Float, .Lit_Bool, .Lit_String, .Lit_Unit,
		.Ident_Lower, .Ident_Upper, .Path_Expr:
		return true
	case .Field_Access:
		ch := m.ast_children(ctx, u)
		if len(ch) >= 1 {
			return is_simple_pure_arg_expr(ctx, ch[0])
		}
		return true
	}
	return false
}

@(private = "file")
expr_uses_bare_or_missing_field :: proc(e: ^Style_Expr, param: string, provided: []string) -> bool {
	check_str :: proc(s: string, param: string, provided: []string) -> bool {
		plen := len(param)
		n := len(s)
		i := 0
		in_str := false
		for i < n {
			c := s[i]
			if in_str {
				if c == '\\' && i + 1 < n { i += 2; continue }
				if c == '"' { in_str = false }
				i += 1
				continue
			}
			if c == '"' { in_str = true; i += 1; continue }
			prev_ok := i == 0 || (!is_ident_char(s[i - 1]) && s[i - 1] != '.')
			if prev_ok && i + plen <= n && s[i : i + plen] == param {
				after_idx := i + plen
				if after_idx < n && s[after_idx] == '.' {
					fstart := after_idx + 1
					fend := fstart
					for fend < n && is_ident_char(s[fend]) {
						fend += 1
					}
					fname := s[fstart:fend]
					found := false
					for pf in provided {
						if pf == fname { found = true; break }
					}
					if !found {
						return true
					}
					i = fend
					continue
				}
				if after_idx == n || !is_ident_char(s[after_idx]) {
					return true
				}
			}
			i += 1
		}
		return false
	}
	if e == nil { return false }
	#partial switch e.kind {
	case .Dynamic:
		return check_str(e.text, param, provided)
	case .If_Expr:
		return check_str(e.cond_src, param, provided) ||
			expr_uses_bare_or_missing_field(e.then_branch, param, provided) ||
			expr_uses_bare_or_missing_field(e.else_branch, param, provided)
	case .Match_Expr:
		if check_str(e.cond_src, param, provided) { return true }
		for arm in e.arms {
			if check_str(arm.guard_src, param, provided) ||
				expr_uses_bare_or_missing_field(arm.body, param, provided) {
				return true
			}
		}
	case .Merge_List:
		for it in e.items {
			if expr_uses_bare_or_missing_field(it, param, provided) { return true }
		}
	case .Tail_Merge:
		if expr_uses_bare_or_missing_field(e.prefix, param, provided) { return true }
		for it in e.items {
			if expr_uses_bare_or_missing_field(it, param, provided) { return true }
		}
	}
	return false
}

@(private = "file")
lookup_recipe_meta :: proc(ctx: ^m.Context, callee_name: string) -> (string, bool) {
	if ctx.phase != .Specialize || len(callee_name) == 0 {
		return "", false
	}
	// Fast reject: uppercase struct/enum constructors and known style builtins are never recipes
	short := callee_short_name(callee_name)
	if len(short) == 0 || (short[0] >= 'A' && short[0] <= 'Z') {
		return "", false
	}
	if strings.has_prefix(callee_name, "style.") || strings.has_prefix(callee_name, "m_style.") {
		return "", false
	}
	mtype := recipe_meta_type_name(callee_name, ctx.arena)
	ti, ok := m.sema_type_info(ctx, mtype)
	if !ok {
		return "", false
	}
	for attr in ti.attrs {
		if attr_short_name(attr.name) == "__recipeMeta" {
			return extract_quoted_attr_arg(ctx, attr.raw_args)
		}
	}
	return "", false
}

@(private = "file")
try_inline_recipe_call :: proc(cs: ^Compile_State, call_ref: m.Node_Ref, cv: m.Call_View) -> (^Style_Expr, bool) {
	ctx := cs.ctx
	if ctx.phase != .Specialize || cs.inline_depth >= MAX_INLINE_DEPTH {
		return nil, false
	}
	if cv.callee_name == cs.orig_fn_name {
		return nil, false
	}
	meta_str, ok := lookup_recipe_meta(ctx, cv.callee_name)
	if !ok || !strings.has_prefix(meta_str, "R1|") {
		return nil, false
	}

	d := Recipe_Dec{src = meta_str, pos = 3, ok = true}
	nparams := dec_uint(&d)
	dec_expect(&d, ';')
	if !d.ok || nparams < 0 || nparams > 16 {
		return nil, false
	}
	pnames := make([]string, nparams, ctx.arena)
	for i := 0; i < nparams && d.ok; i += 1 {
		pnames[i] = dec_len_str(&d)
	}
	dec_expect(&d, '|')
	if !d.ok {
		return nil, false
	}
	body_se := decode_style_expr(cs, &d, 0)
	if !d.ok || body_se == nil {
		return nil, false
	}

	subs := make([dynamic]Subst_Entry, 0, nparams + 4, ctx.arena)

	if cv.is_record_call && m.ast_valid(ctx, cv.record_ref) {
		if nparams != 1 {
			return nil, false
		}
		rv, rok := m.ast_record_lit(ctx, cv.record_ref)
		if !rok || len(rv.spreads) > 0 {
			return nil, false
		}
		provided := make([dynamic]string, 0, len(rv.fields), ctx.arena)
		for f in rv.fields {
			append(&provided, f.name)
			fsrc := strings.trim_space(m.ast_node_source(ctx, f.value))
			if !is_simple_pure_arg_expr(ctx, f.value) {
				tname := alloc_temp_name(cs, "m_arg_")
				append(&cs.hoisted, Hoisted_Bind{name = tname, code = fsrc})
				fsrc = tname
			}
			append(&subs, Subst_Entry{
				key    = strings.concatenate({pnames[0], ".", f.name}, ctx.arena),
				val    = fsrc,
				is_dot = true,
			})
		}
		if expr_uses_bare_or_missing_field(body_se, pnames[0], provided[:]) {
			sig, sok := m.sema_fn_signature(ctx, cv.callee_name)
			if !sok || len(sig.param_types) != 1 {
				return nil, false
			}
			ptype := sig.param_types[0]
			rec_src := strings.trim_space(m.ast_node_source(ctx, cv.record_ref))
			tname := alloc_temp_name(cs, "m_rec_")
			if ti, tiok := m.sema_type_info(ctx, ptype); tiok && ti.kind == "struct" {
				append(&cs.hoisted, Hoisted_Bind{
					name = tname,
					code = strings.concatenate({ptype, " ", rec_src}, ctx.arena),
				})
			} else {
				append(&cs.hoisted, Hoisted_Bind{
					name     = tname,
					type_ann = ptype,
					code     = rec_src,
				})
			}
			append(&subs, Subst_Entry{key = pnames[0], val = tname, is_dot = false})
		}
	} else {
		if len(cv.args) != nparams {
			return nil, false
		}
		// Special case: single struct/record literal argument like buttonStyle(ButtonProps { ... })
		if nparams == 1 && !cv.args[0].is_named {
			au := unwrap_paren(ctx, cv.args[0].value)
			rec_ref := m.INVALID_NODE_REF
			struct_ctor := ""
			if m.ast_valid(ctx, au) && m.ast_kind(ctx, au) == .Record_Lit {
				rec_ref = au
			} else if m.ast_valid(ctx, au) && m.ast_kind(ctx, au) == .Call {
				if acv, acok := m.ast_call(ctx, au); acok && acv.is_record_call && m.ast_valid(ctx, acv.record_ref) {
					rec_ref = acv.record_ref
					struct_ctor = acv.callee_name
				}
			}
			if m.ast_valid(ctx, rec_ref) {
				if rv, rok := m.ast_record_lit(ctx, rec_ref); rok && len(rv.spreads) == 0 {
					provided := make([dynamic]string, 0, len(rv.fields), ctx.arena)
					for f in rv.fields {
						append(&provided, f.name)
						fsrc := strings.trim_space(m.ast_node_source(ctx, f.value))
						if !is_simple_pure_arg_expr(ctx, f.value) {
							tname := alloc_temp_name(cs, "m_arg_")
							append(&cs.hoisted, Hoisted_Bind{name = tname, code = fsrc})
							fsrc = tname
						}
						append(&subs, Subst_Entry{
							key    = strings.concatenate({pnames[0], ".", f.name}, ctx.arena),
							val    = fsrc,
							is_dot = true,
						})
					}
					if expr_uses_bare_or_missing_field(body_se, pnames[0], provided[:]) {
						tname := alloc_temp_name(cs, "m_rec_")
						if len(struct_ctor) > 0 {
							append(&cs.hoisted, Hoisted_Bind{
								name = tname,
								code = strings.trim_space(m.ast_node_source(ctx, au)),
							})
						} else {
							sig, sok := m.sema_fn_signature(ctx, cv.callee_name)
							if !sok || len(sig.param_types) != 1 {
								return nil, false
							}
							append(&cs.hoisted, Hoisted_Bind{
								name     = tname,
								type_ann = sig.param_types[0],
								code     = strings.trim_space(m.ast_node_source(ctx, au)),
							})
						}
						append(&subs, Subst_Entry{key = pnames[0], val = tname, is_dot = false})
					}
					cs.inline_depth += 1
					folded := subst_and_fold_style_expr(cs, body_se, subs[:])
					cs.inline_depth -= 1
					cs.any_folded = true
					return folded, true
				}
			}
		}

		// Standard positional / named arguments
		for a, ai in cv.args {
			pname := a.name if a.is_named else pnames[ai]
			asrc := strings.trim_space(m.ast_node_source(ctx, a.value))
			if !is_simple_pure_arg_expr(ctx, a.value) {
				tname := alloc_temp_name(cs, "m_arg_")
				append(&cs.hoisted, Hoisted_Bind{name = tname, code = asrc})
				asrc = tname
			}
			append(&subs, Subst_Entry{key = pname, val = asrc, is_dot = false})
		}
	}

	_ = call_ref
	cs.inline_depth += 1
	folded := subst_and_fold_style_expr(cs, body_se, subs[:])
	cs.inline_depth -= 1
	cs.any_folded = true
	return folded, true
}

// ============================================================================
// AST Analysis into Style_Expr
// ============================================================================

// Raw syntax-only Style_Expr builder for Phase.Syntax #style.__recipeMeta:
// Preserves Merge_List unexpanded (zero merge distribution in Phase.Syntax!)
@(private = "file")
analyze_style_expr_raw :: proc(cs: ^Compile_State, ref: m.Node_Ref, in_merge: bool) -> ^Style_Expr {
	ctx := cs.ctx
	u := unwrap_paren(ctx, ref)
	if !m.ast_valid(ctx, u) {
		return new_style_expr(cs, Style_Expr{kind = .Static, text = ""})
	}
	n := m.ast_get(ctx, u)
	#partial switch n.kind {
	case .Lit_String:
		return new_style_expr(cs, Style_Expr{kind = .Static, text = n.text})
	case .Ident_Lower:
		if lb := find_local(cs, n.text); lb != nil && !lb.reassigned && lb.expr != nil {
			if in_merge {
				lb.used_in_merge = true
			} else {
				lb.used_elsewhere = true
			}
			return lb.expr
		}
		return new_style_expr(cs, Style_Expr{kind = .Dynamic, text = n.text})
	case .Binary_Op:
		if m.Op_Kind(n.aux_u32) == .Concat {
			ch := m.ast_children(ctx, u)
			if len(ch) == 2 {
				l := analyze_style_expr_raw(cs, ch[0], in_merge)
				r := analyze_style_expr_raw(cs, ch[1], in_merge)
				if l.kind == .Static && r.kind == .Static {
					return new_style_expr(cs, Style_Expr{
						kind = .Static,
						text = strings.concatenate({l.text, r.text}, ctx.arena),
					})
				}
			}
		}
	case .Block:
		ch := m.ast_children(ctx, u)
		if len(ch) == 1 {
			return analyze_style_expr_raw(cs, ch[0], in_merge)
		}
	case .Call:
		if cv, ok := m.ast_call(ctx, u); ok {
			if is_style_raw_callee(cv.callee_name) && len(cv.args) == 1 {
				return analyze_style_expr_raw(cs, cv.args[0].value, in_merge)
			}
			if is_style_merge_callee(cv.callee_name) && len(cv.args) == 1 {
				arg := unwrap_paren(ctx, cv.args[0].value)
				if m.ast_valid(ctx, arg) && m.ast_kind(ctx, arg) == .List_Lit {
					elems := m.ast_children(ctx, arg)
					items := make([]^Style_Expr, len(elems), ctx.arena)
					for el, i in elems {
						items[i] = analyze_style_expr_raw(cs, el, true)
					}
					return new_style_expr(cs, Style_Expr{kind = .Merge_List, items = items})
				}
			}
			if is_style_merge2_callee(cv.callee_name) && len(cv.args) == 2 {
				pair := make([]^Style_Expr, 2, ctx.arena)
				pair[0] = analyze_style_expr_raw(cs, cv.args[0].value, true)
				pair[1] = analyze_style_expr_raw(cs, cv.args[1].value, true)
				return new_style_expr(cs, Style_Expr{kind = .Merge_List, items = pair})
			}
		}
	case .If_Expr:
		ch := m.ast_children(ctx, u)
		if len(ch) >= 2 {
			cond_src := strings.trim_space(m.ast_node_source(ctx, ch[0]))
			then_e := analyze_style_expr_raw(cs, ch[1], in_merge)
			else_e := analyze_style_expr_raw(cs, ch[2], in_merge) if len(ch) >= 3 && m.ast_valid(ctx, ch[2]) else new_style_expr(cs, Style_Expr{kind = .Static, text = ""})
			return new_style_expr(cs, Style_Expr{
				kind        = .If_Expr,
				cond_src    = cond_src,
				then_branch = then_e,
				else_branch = else_e,
			})
		}
	case .Match_Expr:
		ch := m.ast_children(ctx, u)
		if len(ch) >= 2 {
			scrut_src := strings.trim_space(m.ast_node_source(ctx, ch[0]))
			arms := make([dynamic]Style_Match_Arm, 0, len(ch) - 1, ctx.arena)
			for i := 1; i < len(ch); i += 1 {
				arm := ch[i]
				if !m.ast_valid(ctx, arm) || m.ast_kind(ctx, arm) != .Match_Arm {
					continue
				}
				ach := m.ast_children(ctx, arm)
				if len(ach) < 3 {
					continue
				}
				pat_s := strings.trim_space(m.ast_node_source(ctx, ach[0]))
				grd_s := strings.trim_space(m.ast_node_source(ctx, ach[1])) if m.ast_valid(ctx, ach[1]) else ""
				body_e := analyze_style_expr_raw(cs, ach[2], in_merge)
				append(&arms, Style_Match_Arm{pat_src = pat_s, guard_src = grd_s, body = body_e})
			}
			return new_style_expr(cs, Style_Expr{
				kind      = .Match_Expr,
				cond_src  = scrut_src,
				scrut_ref = ch[0],
				arms      = arms[:],
			})
		}
	}
	return new_style_expr(cs, Style_Expr{
		kind = .Dynamic,
		text = strings.trim_space(m.ast_node_source(ctx, u)),
	})
}

@(private = "file")
analyze_style_expr :: proc(cs: ^Compile_State, ref: m.Node_Ref, in_merge: bool) -> ^Style_Expr {
	ctx := cs.ctx
	u := unwrap_paren(ctx, ref)
	if !m.ast_valid(ctx, u) {
		return new_style_expr(cs, Style_Expr{kind = .Static, text = ""})
	}
	n := m.ast_get(ctx, u)
	#partial switch n.kind {
	case .Lit_String:
		return new_style_expr(cs, Style_Expr{kind = .Static, text = n.text})
	case .Ident_Lower:
		if lb := find_local(cs, n.text); lb != nil && !lb.reassigned && lb.expr != nil {
			if in_merge {
				lb.used_in_merge = true
			} else {
				lb.used_elsewhere = true
			}
			if is_finite_expr(lb.expr) {
				return lb.expr
			}
		}
		return new_style_expr(cs, Style_Expr{kind = .Dynamic, text = n.text})
	case .Binary_Op:
		if m.Op_Kind(n.aux_u32) == .Concat {
			ch := m.ast_children(ctx, u)
			if len(ch) == 2 {
				l := analyze_style_expr(cs, ch[0], in_merge)
				r := analyze_style_expr(cs, ch[1], in_merge)
				if l.kind == .Static && r.kind == .Static {
					return new_style_expr(cs, Style_Expr{
						kind = .Static,
						text = strings.concatenate({l.text, r.text}, ctx.arena),
					})
				}
			}
		}
	case .Block:
		ch := m.ast_children(ctx, u)
		if len(ch) == 1 {
			return analyze_style_expr(cs, ch[0], in_merge)
		}
	case .Call:
		if cv, ok := m.ast_call(ctx, u); ok {
			if is_style_raw_callee(cv.callee_name) && len(cv.args) == 1 {
				cs.any_folded = true
				return analyze_style_expr(cs, cv.args[0].value, in_merge)
			}
			if is_style_merge_callee(cv.callee_name) && len(cv.args) == 1 {
				arg := unwrap_paren(ctx, cv.args[0].value)
				if m.ast_valid(ctx, arg) && m.ast_kind(ctx, arg) == .List_Lit {
					elems := m.ast_children(ctx, arg)
					analyzed := make([]^Style_Expr, len(elems), ctx.arena)
					for el, i in elems {
						analyzed[i] = analyze_style_expr(cs, el, true)
					}
					return simplify_merge_items(cs, analyzed)
				}
			}
			if is_style_merge2_callee(cv.callee_name) && len(cv.args) == 2 {
				pair := make([]^Style_Expr, 2, ctx.arena)
				pair[0] = analyze_style_expr(cs, cv.args[0].value, true)
				pair[1] = analyze_style_expr(cs, cv.args[1].value, true)
				return simplify_merge_items(cs, pair)
			}
			// Cross-recipe inlining: resolve callee's #style.__recipeMeta via sema_type_info!
			if inlined, iok := try_inline_recipe_call(cs, u, cv); iok {
				return inlined
			}
		}
	case .If_Expr:
		ch := m.ast_children(ctx, u)
		if len(ch) >= 2 {
			cond_src := strings.trim_space(m.ast_node_source(ctx, ch[0]))
			then_e := analyze_style_expr(cs, ch[1], in_merge)
			else_e := analyze_style_expr(cs, ch[2], in_merge) if len(ch) >= 3 && m.ast_valid(ctx, ch[2]) else new_style_expr(cs, Style_Expr{kind = .Static, text = ""})
			return new_style_expr(cs, Style_Expr{
				kind        = .If_Expr,
				cond_src    = cond_src,
				then_branch = then_e,
				else_branch = else_e,
			})
		}
	case .Match_Expr:
		ch := m.ast_children(ctx, u)
		if len(ch) >= 2 {
			scrut_src := strings.trim_space(m.ast_node_source(ctx, ch[0]))
			arms := make([dynamic]Style_Match_Arm, 0, len(ch) - 1, ctx.arena)
			for i := 1; i < len(ch); i += 1 {
				arm := ch[i]
				if !m.ast_valid(ctx, arm) || m.ast_kind(ctx, arm) != .Match_Arm {
					continue
				}
				ach := m.ast_children(ctx, arm)
				if len(ach) < 3 {
					continue
				}
				pat_s := strings.trim_space(m.ast_node_source(ctx, ach[0]))
				grd_s := strings.trim_space(m.ast_node_source(ctx, ach[1])) if m.ast_valid(ctx, ach[1]) else ""
				body_e := analyze_style_expr(cs, ach[2], in_merge)
				append(&arms, Style_Match_Arm{pat_src = pat_s, guard_src = grd_s, body = body_e})
			}
			return new_style_expr(cs, Style_Expr{
				kind      = .Match_Expr,
				cond_src  = scrut_src,
				scrut_ref = ch[0],
				arms      = arms[:],
			})
		}
	}
	return new_style_expr(cs, Style_Expr{
		kind = .Dynamic,
		text = strings.trim_space(m.ast_node_source(ctx, u)),
	})
}

// ============================================================================
// Code Emission (Compact Lookup Tables + style.merge2 Fast Path)
// ============================================================================

@(private = "file")
alloc_temp_name :: proc(cs: ^Compile_State, prefix: string) -> string {
	cs.temp_id += 1
	cb: m.Code_Builder
	m.code_builder_init(&cb, cs.ctx, 24)
	m.cb_str(&cb, prefix)
	m.cb_u32(&cb, cs.temp_id)
	return m.cb_string(&cb)
}

@(private = "file")
alloc_table_name :: proc(cs: ^Compile_State) -> string {
	cs.tbl_id += 1
	cb: m.Code_Builder
	m.code_builder_init(&cb, cs.ctx, 32)
	m.cb_str(&cb, "m_tbl_")
	m.cb_str(&cb, cs.fn_ident)
	m.cb_byte(&cb, '_')
	m.cb_u32(&cb, cs.tbl_id)
	return m.cb_string(&cb)
}

@(private = "file")
emit_indent :: proc(cb: ^m.Code_Builder, depth: int) {
	for i := 0; i < depth; i += 1 {
		m.cb_str(cb, "    ")
	}
}

@(private = "file")
emit_style_expr :: proc(cs: ^Compile_State, cb: ^m.Code_Builder, e: ^Style_Expr, indent: int) {
	if e == nil {
		m.cb_str(cb, "\"\"")
		return
	}
	switch e.kind {
	case .Static:
		m.cb_quoted(cb, e.text)
	case .Dynamic:
		m.cb_str(cb, e.text)
	case .Lookup_Table:
		tbl_name := alloc_table_name(cs)
		append(&cs.tables, Hoisted_Table{
			name    = tbl_name,
			entries = e.table_entries,
		})
		idx_src := e.index_code
		if len(idx_src) == 0 && e.index_tree != nil {
			iname := alloc_temp_name(cs, "m_idx_")
			icb: m.Code_Builder
			m.code_builder_init(&icb, cs.ctx, 128)
			emit_style_expr(cs, &icb, e.index_tree, 1)
			append(&cs.hoisted, Hoisted_Bind{name = iname, code = m.cb_string(&icb)})
			idx_src = iname
		}
		if m.target_emit_js(cs.ctx) {
			m.cb_str(cb, cs.style_alias)
			m.cb_str(cb, ".__jsTblAt(")
			m.cb_str(cb, tbl_name)
			m.cb_str(cb, ", ")
			m.cb_str(cb, idx_src)
			m.cb_byte(cb, ')')
		} else {
			m.cb_str(cb, tbl_name)
			m.cb_str(cb, ".get(")
			m.cb_str(cb, idx_src)
			m.cb_str(cb, ").unwrapOr(\"\")")
		}
	case .If_Expr:
		m.cb_str(cb, "if ")
		m.cb_str(cb, e.cond_src)
		m.cb_line(cb, " then")
		emit_indent(cb, indent + 1)
		emit_style_expr(cs, cb, e.then_branch, indent + 1)
		m.cb_byte(cb, '\n')
		emit_indent(cb, indent)
		m.cb_line(cb, "else")
		emit_indent(cb, indent + 1)
		emit_style_expr(cs, cb, e.else_branch, indent + 1)
		m.cb_byte(cb, '\n')
		emit_indent(cb, indent)
		m.cb_str(cb, "end")
	case .Match_Expr:
		m.cb_str(cb, "match ")
		m.cb_str(cb, e.cond_src)
		m.cb_line(cb, " with")
		for arm in e.arms {
			emit_indent(cb, indent + 1)
			m.cb_str(cb, arm.pat_src)
			if len(arm.guard_src) > 0 {
				m.cb_str(cb, " if ")
				m.cb_str(cb, arm.guard_src)
			}
			m.cb_str(cb, " then ")
			emit_style_expr(cs, cb, arm.body, indent + 1)
			m.cb_byte(cb, '\n')
		}
		emit_indent(cb, indent)
		m.cb_str(cb, "end")
	case .Merge_List:
		if len(e.items) == 2 {
			m.cb_str(cb, cs.style_alias)
			m.cb_str(cb, ".merge2(")
			emit_style_expr(cs, cb, e.items[0], indent + 1)
			m.cb_str(cb, ", ")
			emit_style_expr(cs, cb, e.items[1], indent + 1)
			m.cb_byte(cb, ')')
		} else {
			m.cb_str(cb, cs.style_alias)
			m.cb_str(cb, ".merge([")
			for it, i in e.items {
				if i > 0 {
					m.cb_str(cb, ", ")
				}
				emit_style_expr(cs, cb, it, indent + 1)
			}
			m.cb_str(cb, "])")
		}
	case .Tail_Merge:
		// Hoist dynamic overrides to ensure single evaluation & emit zero-alloc fast path!
		ov_names := make([]string, len(e.items), cs.ctx.arena)
		for tail, i in e.items {
			tname := alloc_temp_name(cs, "m_ov_")
			ov_names[i] = tname
			append(&cs.hoisted, Hoisted_Bind{name = tname, code = tail.text})
		}
		base_ref := ""
		if e.prefix.kind == .Static {
			b_cb: m.Code_Builder
			m.code_builder_init(&b_cb, cs.ctx, len(e.prefix.text) + 4)
			m.cb_quoted(&b_cb, e.prefix.text)
			base_ref = m.cb_string(&b_cb)
		} else {
			bname := alloc_temp_name(cs, "m_base_")
			b_cb: m.Code_Builder
			m.code_builder_init(&b_cb, cs.ctx, 256)
			emit_style_expr(cs, &b_cb, e.prefix, 1)
			append(&cs.hoisted, Hoisted_Bind{name = bname, code = m.cb_string(&b_cb)})
			base_ref = bname
		}
		m.cb_str(cb, "if ")
		for on, i in ov_names {
			if i > 0 {
				m.cb_str(cb, " and ")
			}
			m.cb_str(cb, on)
			m.cb_str(cb, " == \"\"")
		}
		m.cb_str(cb, " then ")
		m.cb_str(cb, base_ref)
		m.cb_str(cb, " else ")
		if len(ov_names) == 1 {
			m.cb_str(cb, cs.style_alias)
			m.cb_str(cb, ".merge2(")
			m.cb_str(cb, base_ref)
			m.cb_str(cb, ", ")
			m.cb_str(cb, ov_names[0])
			m.cb_str(cb, ") end")
		} else {
			m.cb_str(cb, cs.style_alias)
			m.cb_str(cb, ".merge([")
			m.cb_str(cb, base_ref)
			for on in ov_names {
				m.cb_str(cb, ", ")
				m.cb_str(cb, on)
			}
			m.cb_str(cb, "]) end")
		}
	}
}

// Check if an AST subtree contains any style.merge / style.merge2 / style.raw OR cross-recipe call
@(private = "file")
subtree_has_style_call :: proc(ctx: ^m.Context, root: m.Node_Ref, self_name: string) -> bool {
	if !m.ast_valid(ctx, root) {
		return false
	}
	Check_Ctx :: struct {
		found:     bool,
		self_name: string,
	}
	cc := Check_Ctx{self_name = self_name}
	check :: proc(ctx: ^m.Context, ref: m.Node_Ref, ud: rawptr) {
		c := (^Check_Ctx)(ud)
		if c.found {
			return
		}
		if m.ast_kind(ctx, ref) == .Call {
			if cv, ok := m.ast_call(ctx, ref); ok {
				if is_style_merge_callee(cv.callee_name) ||
					is_style_merge2_callee(cv.callee_name) ||
					is_style_raw_callee(cv.callee_name) {
					c.found = true
					return
				}
				if ctx.phase == .Specialize && cv.callee_name != c.self_name {
					if _, has_meta := lookup_recipe_meta(ctx, cv.callee_name); has_meta {
						c.found = true
					}
				}
			}
		}
	}
	m.ast_walk(ctx, root, check, &cc)
	return cc.found
}

@(private = "file")
mark_ident_refs_outside_merge :: proc(ctx: ^m.Context, root: m.Node_Ref, cs: ^Compile_State) {
	if !m.ast_valid(ctx, root) {
		return
	}
	n := m.ast_get(ctx, root)
	if n.kind == .Ident_Lower {
		if lb := find_local(cs, n.text); lb != nil {
			lb.used_elsewhere = true
		}
		return
	}
	for c in m.ast_children(ctx, root) {
		mark_ident_refs_outside_merge(ctx, c, cs)
	}
}

@(private = "file")
emit_optimized_return_expr :: proc(
	cs: ^Compile_State,
	ref: m.Node_Ref,
	indent: int,
) -> string {
	ctx := cs.ctx
	u := unwrap_paren(ctx, ref)
	if !m.ast_valid(ctx, u) {
		return ""
	}
	if m.ast_kind(ctx, u) == .Record_Lit {
		if rv, ok := m.ast_record_lit(ctx, u); ok {
			rcb: m.Code_Builder
			m.code_builder_init(&rcb, ctx, 256)
			m.cb_line(&rcb, "{")
			for f in rv.fields {
				emit_indent(&rcb, indent + 1)
				m.cb_str(&rcb, f.name)
				m.cb_str(&rcb, ": ")
				if subtree_has_style_call(ctx, f.value, cs.orig_fn_name) {
					se := analyze_style_expr(cs, f.value, false)
					emit_style_expr(cs, &rcb, se, indent + 1)
				} else {
					mark_ident_refs_outside_merge(ctx, f.value, cs)
					m.cb_str(&rcb, strings.trim_space(m.ast_node_source(ctx, f.value)))
				}
				m.cb_line(&rcb, ",")
			}
			for sp in rv.spreads {
				emit_indent(&rcb, indent + 1)
				m.cb_str(&rcb, "..")
				mark_ident_refs_outside_merge(ctx, sp, cs)
				m.cb_line(&rcb, strings.trim_space(m.ast_node_source(ctx, sp)))
			}
			emit_indent(&rcb, indent)
			m.cb_byte(&rcb, '}')
			return m.cb_string(&rcb)
		}
	}
	if m.ast_kind(ctx, u) == .Call {
		if cv, ok := m.ast_call(ctx, u); ok && cv.is_record_call && m.ast_valid(ctx, cv.record_ref) {
			// If this record call is actually a cross-recipe call (e.g. buttonStyle { ... }), inline it!
			if _, has_meta := lookup_recipe_meta(ctx, cv.callee_name); !has_meta {
				rec_code := emit_optimized_return_expr(cs, cv.record_ref, indent)
				return strings.concatenate({cv.callee_name, " ", rec_code}, ctx.arena)
			}
		}
	}
	if subtree_has_style_call(ctx, u, cs.orig_fn_name) {
		se := analyze_style_expr(cs, u, false)
		ecb: m.Code_Builder
		m.code_builder_init(&ecb, ctx, 256)
		emit_style_expr(cs, &ecb, se, indent)
		return m.cb_string(&ecb)
	}
	mark_ident_refs_outside_merge(ctx, u, cs)
	return strings.trim_space(m.ast_node_source(ctx, u))
}

@(private = "file")
specialize_style_fn :: proc(ctx: ^m.Context, fv: m.Fn_Decl_View) {
	if !m.ast_valid(ctx, fv.body) || !subtree_has_style_call(ctx, fv.body, fv.name) {
		return
	}
	cs := Compile_State{
		ctx          = ctx,
		style_alias  = resolve_style_alias(ctx, "compile"),
		orig_fn_name = fv.name,
		fn_ident     = sanitize_fn_ident(fv.name, ctx.arena),
		locals       = make([dynamic]Local_Binding_Info, 0, 8, ctx.arena),
		hoisted      = make([dynamic]Hoisted_Bind, 0, 8, ctx.arena),
		tables       = make([dynamic]Hoisted_Table, 0, 4, ctx.arena),
	}

	stmts: []m.Node_Ref
	if m.ast_kind(ctx, fv.body) == .Block {
		stmts = m.ast_children(ctx, fv.body)
	} else {
		single := make([]m.Node_Ref, 1, ctx.arena)
		single[0] = fv.body
		stmts = single
	}
	if len(stmts) == 0 {
		return
	}

	// Pass 1: Discover local assignments and mark any reassigned locals
	for sref, idx in stmts {
		if idx == len(stmts) - 1 {
			break
		}
		if m.ast_kind(ctx, sref) == .Assign {
			ach := m.ast_children(ctx, sref)
			if len(ach) == 2 && m.ast_kind(ctx, ach[0]) == .Ident_Lower {
				lname := m.ast_text(ctx, ach[0])
				if existing := find_local(&cs, lname); existing != nil {
					existing.reassigned = true
				} else {
					rhs_se := analyze_style_expr(&cs, ach[1], false)
					append(&cs.locals, Local_Binding_Info{
						name     = lname,
						expr     = rhs_se,
						stmt_idx = idx,
					})
				}
			}
		}
	}

	// Pass 2: Analyze and render the final expression
	last_idx := len(stmts) - 1
	last_stmt := stmts[last_idx]
	last_is_return := m.ast_kind(ctx, last_stmt) == .Return_Stmt
	last_expr := last_stmt
	if last_is_return {
		rch := m.ast_children(ctx, last_stmt)
		if len(rch) > 0 {
			last_expr = rch[0]
		}
	}

	final_code := emit_optimized_return_expr(&cs, last_expr, 1)
	if !cs.any_folded {
		return
	}

	// Pass 3: Keep any non-inlined prefix statements
	kept_stmts := make([dynamic]string, 0, len(stmts), ctx.arena)
	for i := 0; i < last_idx; i += 1 {
		sref := stmts[i]
		drop := false
		if m.ast_kind(ctx, sref) == .Assign {
			ach := m.ast_children(ctx, sref)
			if len(ach) == 2 && m.ast_kind(ctx, ach[0]) == .Ident_Lower {
				if lb := find_local(&cs, m.ast_text(ctx, ach[0])); lb != nil && lb.stmt_idx == i {
					if !lb.reassigned && is_finite_expr(lb.expr) && lb.used_in_merge && !lb.used_elsewhere {
						drop = true
					}
				}
			}
		}
		if drop {
			continue
		}
		if m.ast_kind(ctx, sref) == .Assign {
			ach := m.ast_children(ctx, sref)
			if len(ach) == 2 && subtree_has_style_call(ctx, ach[1], cs.orig_fn_name) {
				lhs_s := strings.trim_space(m.ast_node_source(ctx, ach[0]))
				rhs_code := emit_optimized_return_expr(&cs, ach[1], 1)
				append(&kept_stmts, strings.concatenate({lhs_s, " = ", rhs_code}, ctx.arena))
				continue
			}
		}
		append(&kept_stmts, strings.trim_space(m.ast_node_source(ctx, sref)))
	}

	// Emit hoisted module-level constant lookup tables (0 runtime overhead, tree-shaken when unused)
	if len(cs.tables) > 0 {
		tcb: m.Code_Builder
		m.code_builder_init(&tcb, ctx, 512)
		m.cb_line(&tcb, GENERATED_MARKER)
		for tbl in cs.tables {
			m.cb_str(&tcb, tbl.name)
			m.cb_line(&tcb, ": List<String> = [")
			for entry in tbl.entries {
				m.cb_str(&tcb, "    ")
				m.cb_quoted(&tcb, entry)
				m.cb_line(&tcb, ",")
			}
			m.cb_line(&tcb, "]")
		}
		m.append_decl(ctx, m.cb_string(&tcb))
	}

	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, 512)
	emit_fn_header(&cb, ctx, fv)
	for ks in kept_stmts {
		m.cb_str(&cb, "    ")
		m.cb_line(&cb, ks)
	}
	for hb in cs.hoisted {
		m.cb_str(&cb, "    ")
		m.cb_str(&cb, hb.name)
		if len(hb.type_ann) > 0 {
			m.cb_str(&cb, ": ")
			m.cb_str(&cb, hb.type_ann)
		}
		m.cb_str(&cb, " = ")
		m.cb_line(&cb, hb.code)
	}
	m.cb_str(&cb, "    ")
	if last_is_return {
		m.cb_str(&cb, "return ")
	}
	m.cb_line(&cb, final_code)
	m.cb_line(&cb, "end")

	m.set_replacement(ctx, m.cb_string(&cb))
}
