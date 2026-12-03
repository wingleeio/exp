package style_macros

import "core:strings"
import m "exp_sdk:exp_macro"

// ============================================================================
// #style.compile Macro:
//   - Syntax phase: emits __<fnName>_candidates() -> List<String> (keeps fn intact)
//   - Validate phase: on --cfg ui=aether, checks portable native utility subset
//   - Specialize phase: compile-time style.merge folding & partial specialization
// ============================================================================

MAX_SPECIALIZE_LEAVES :: 32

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
		emit_candidates_fn(ctx, fv)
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

// ============================================================================
// Phase 1 (Syntax): Static Utility Candidate Discovery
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
		}
	case .If_Expr:
		ch := m.ast_children(ctx, ref)
		// ch[0] is condition (skip!), ch[1] is then, ch[2] is else
		if len(ch) >= 2 {
			collect_candidates_from_expr(ctx, ch[1], out)
		}
		if len(ch) >= 3 {
			collect_candidates_from_expr(ctx, ch[2], out)
		}
	case .Match_Expr:
		ch := m.ast_children(ctx, ref)
		// ch[0] is scrutinee (skip!), ch[1..] are Match_Arm
		for i := 1; i < len(ch); i += 1 {
			arm := ch[i]
			if m.ast_valid(ctx, arm) && m.ast_kind(ctx, arm) == .Match_Arm {
				ach := m.ast_children(ctx, arm)
				// ach[0] pattern, ach[1] guard, ach[2] body
				if len(ach) >= 3 {
					collect_candidates_from_expr(ctx, ach[2], out)
				}
			}
		}
	}
}

@(private = "file")
emit_candidates_fn :: proc(ctx: ^m.Context, fv: m.Fn_Decl_View) {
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
			// Explicit escape hatch: style.raw(...) bypasses native portability error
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
// Phase 3 (Specialize): Compile-Time Folding & Partial Specialization IR
// ============================================================================

Style_Expr_Kind :: enum u8 {
	Dynamic,
	Static,
	If_Expr,
	Match_Expr,
	Merge_List,
	Tail_Merge, // Finite prefix + 1 or more trailing dynamic overrides with fast path
}

Style_Match_Arm :: struct {
	pat_src:   string,
	guard_src: string,
	body:      ^Style_Expr,
}

Style_Expr :: struct {
	kind:        Style_Expr_Kind,
	text:        string,          // Static merged value OR Dynamic expression source
	cond_src:    string,          // If_Expr condition OR Match_Expr scrutinee
	then_branch: ^Style_Expr,     // If_Expr then
	else_branch: ^Style_Expr,     // If_Expr else
	arms:        []Style_Match_Arm, // Match_Expr arms
	items:       []^Style_Expr,   // Merge_List items OR Tail_Merge dynamic tails
	prefix:      ^Style_Expr,     // Tail_Merge finite prefix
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
	name: string,
	code: string,
}

Compile_State :: struct {
	ctx:         ^m.Context,
	style_alias: string,
	locals:      [dynamic]Local_Binding_Info,
	hoisted:     [dynamic]Hoisted_Bind,
	temp_id:     u32,
	any_folded:  bool,
}

@(private = "file")
new_style_expr :: proc(cs: ^Compile_State, se: Style_Expr) -> ^Style_Expr {
	p := new(Style_Expr, cs.ctx.arena)
	p^ = se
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

// Merge two finite Style_Exprs in exact left-to-right order: merge(lhs, rhs)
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
	// Distribute over lhs first (preserves exact left-to-right evaluation order!)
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
			kind     = .Match_Expr,
			cond_src = lhs.cond_src,
			arms     = new_arms,
		})
	}
	// lhs is Static; distribute into rhs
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
			kind     = .Match_Expr,
			cond_src = rhs.cond_src,
			arms     = new_arms,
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
			kind     = .Match_Expr,
			cond_src = e.cond_src,
			arms     = new_arms,
		})
	}
	return e
}

@(private = "file")
fold_finite_sequence :: proc(cs: ^Compile_State, items: []^Style_Expr) -> (^Style_Expr, bool) {
	if len(items) == 0 {
		return new_style_expr(cs, Style_Expr{kind = .Static, text = ""}), true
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
	return acc, true
}

@(private = "file")
simplify_merge_items :: proc(cs: ^Compile_State, raw_items: []^Style_Expr) -> ^Style_Expr {
	cs.any_folded = true
	// 1. Flatten nested Merge_List and drop empty Static("")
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
		return normalize_finite_expr(cs, coal[0])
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
		// Exceeds MAX_SPECIALIZE_LEAVES: still fold leading Static into first branch safely
		if len(coal) >= 2 && coal[0].kind == .Static && count_finite_leaves(coal[1]) <= MAX_SPECIALIZE_LEAVES {
			merged01 := merge_finite_pair(cs, coal[0], coal[1])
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

	// Case C: Mixed dynamic/static — fold finite prefix chunks where possible while preserving order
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
				kind     = .Match_Expr,
				cond_src = scrut_src,
				arms     = arms[:],
			})
		}
	}
	return new_style_expr(cs, Style_Expr{
		kind = .Dynamic,
		text = strings.trim_space(m.ast_node_source(ctx, u)),
	})
}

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
		m.cb_str(cb, cs.style_alias)
		m.cb_str(cb, ".merge([")
		for it, i in e.items {
			if i > 0 {
				m.cb_str(cb, ", ")
			}
			emit_style_expr(cs, cb, it, indent + 1)
		}
		m.cb_str(cb, "])")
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

// Check if an AST subtree contains any style.merge(...) or style.raw(...) call
@(private = "file")
subtree_has_style_call :: proc(ctx: ^m.Context, root: m.Node_Ref) -> bool {
	if !m.ast_valid(ctx, root) {
		return false
	}
	found := false
	check :: proc(ctx: ^m.Context, ref: m.Node_Ref, ud: rawptr) {
		f := (^bool)(ud)
		if f^ {
			return
		}
		if m.ast_kind(ctx, ref) == .Call {
			if cv, ok := m.ast_call(ctx, ref); ok {
				if is_style_merge_callee(cv.callee_name) || is_style_raw_callee(cv.callee_name) {
					f^ = true
				}
			}
		}
	}
	m.ast_walk(ctx, root, check, &found)
	return found
}

// Check if a name is referenced inside an arbitrary expression subtree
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
	// Handle anonymous record literal { root: ..., indicator: ..., item: ... }
	if m.ast_kind(ctx, u) == .Record_Lit {
		if rv, ok := m.ast_record_lit(ctx, u); ok {
			rcb: m.Code_Builder
			m.code_builder_init(&rcb, ctx, 256)
			m.cb_line(&rcb, "{")
			for f in rv.fields {
				emit_indent(&rcb, indent + 1)
				m.cb_str(&rcb, f.name)
				m.cb_str(&rcb, ": ")
				if subtree_has_style_call(ctx, f.value) {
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
	// Handle nominal struct record call: DialogClasses { backdrop: ..., content: ... }
	if m.ast_kind(ctx, u) == .Call {
		if cv, ok := m.ast_call(ctx, u); ok && cv.is_record_call && m.ast_valid(ctx, cv.record_ref) {
			rec_code := emit_optimized_return_expr(cs, cv.record_ref, indent)
			return strings.concatenate({cv.callee_name, " ", rec_code}, ctx.arena)
		}
	}
	// Ordinary expression (String, style.merge, if, match, etc.)
	if subtree_has_style_call(ctx, u) {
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
	if !m.ast_valid(ctx, fv.body) || !subtree_has_style_call(ctx, fv.body) {
		return
	}
	cs := Compile_State{
		ctx         = ctx,
		style_alias = resolve_style_alias(ctx, "compile"),
		locals      = make([dynamic]Local_Binding_Info, 0, 8, ctx.arena),
		hoisted     = make([dynamic]Hoisted_Bind, 0, 8, ctx.arena),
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

	// Pass 2: Analyze and render the final expression (and any non-inlined prefix statements)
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

	// Check which non-last statements must be kept (any statement that isn't an inlined pure-finite local!)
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
			if len(ach) == 2 && subtree_has_style_call(ctx, ach[1]) {
				lhs_s := strings.trim_space(m.ast_node_source(ctx, ach[0]))
				rhs_code := emit_optimized_return_expr(&cs, ach[1], 1)
				append(&kept_stmts, strings.concatenate({lhs_s, " = ", rhs_code}, ctx.arena))
				continue
			}
		}
		append(&kept_stmts, strings.trim_space(m.ast_node_source(ctx, sref)))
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
