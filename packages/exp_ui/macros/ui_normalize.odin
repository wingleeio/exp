package ui_macros

import "core:strings"
import m "exp_sdk:exp_macro"

Src_Edit :: struct {
	rel_start:   u32,
	rel_end:     u32,
	replacement: string,
}

resolve_ui_alias :: proc(ctx: ^m.Context) -> (alias: string, needs_import: bool) {
	s := strings.trim_space(ctx.invoke_args_src)
	if len(s) > 0 && s[0] == '#' {
		s = strings.trim_space(s[1:])
	}
	if lp := strings.index_byte(s, '('); lp >= 0 {
		s = strings.trim_space(s[:lp])
	}
	if dot := strings.last_index_byte(s, '.'); dot > 0 {
		al := strings.trim_space(s[:dot])
		if len(al) > 0 {
			return al, false
		}
	}
	return "m_ui", true
}

node_rel_span :: proc(ctx: ^m.Context, ref: m.Node_Ref) -> (start: u32, end: u32, ok: bool) {
	if !m.ast_valid(ctx, ref) || !m.ast_valid(ctx, ctx.target_node) {
		return 0, 0, false
	}
	root_sp := m.ast_span(ctx, ctx.target_node)
	sp := m.ast_span(ctx, ref)
	if sp.start < root_sp.start || sp.end > root_sp.end || sp.start > sp.end {
		return 0, 0, false
	}
	rs := sp.start - root_sp.start
	re := sp.end - root_sp.start
	if int(re) > len(ctx.target_source) {
		return 0, 0, false
	}
	return rs, re, true
}

apply_src_edits :: proc(
	ctx: ^m.Context,
	base_src: string,
	base_offset: u32,
	edits: []Src_Edit,
) -> string {
	if len(edits) == 0 {
		return base_src
	}
	sorted := make([]Src_Edit, len(edits), ctx.arena)
	copy(sorted, edits)
	for i := 1; i < len(sorted); i += 1 {
		cur := sorted[i]
		j := i - 1
		for j >= 0 && sorted[j].rel_start > cur.rel_start {
			sorted[j + 1] = sorted[j]
			j -= 1
		}
		sorted[j + 1] = cur
	}
	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, len(base_src) + len(edits) * 24)
	cursor: u32 = 0
	src_len := u32(len(base_src))
	for e in sorted {
		if e.rel_start < base_offset || e.rel_end < base_offset {
			continue
		}
		s := e.rel_start - base_offset
		en := e.rel_end - base_offset
		if s < cursor || en > src_len || s > en {
			continue
		}
		if s > cursor {
			m.cb_str(&cb, base_src[cursor:s])
		}
		m.cb_str(&cb, e.replacement)
		cursor = en
	}
	if cursor < src_len {
		m.cb_str(&cb, base_src[cursor:src_len])
	}
	return m.cb_string(&cb)
}

check_schema_prop_edit :: proc(
	ctx: ^m.Context,
	call_ref: m.Node_Ref,
	rec_ref: m.Node_Ref,
	edits: ^[dynamic]Src_Edit,
) {
	ch := m.ast_children(ctx, call_ref)
	if len(ch) < 2 {
		return
	}
	callee := ch[0]
	if m.ast_kind(ctx, callee) != .Field_Access || m.ast_text(ctx, callee) != "Root" {
		return
	}
	val, found := find_record_field(ctx, rec_ref, "schema")
	if !found || !m.ast_valid(ctx, val) {
		return
	}
	vk := m.ast_kind(ctx, val)
	is_type_ref := false
	if vk == .Ident_Upper {
		is_type_ref = true
	} else if (vk == .Field_Access || vk == .Path_Expr) && is_upper_ident(m.ast_text(ctx, val)) {
		is_type_ref = true
	}
	if !is_type_ref {
		return
	}
	rs, re, rok := node_rel_span(ctx, val)
	if !rok {
		return
	}
	vsrc := m.ast_node_source(ctx, val)
	rep := strings.concatenate({vsrc, ".codec()"}, ctx.arena)
	append(edits, Src_Edit{rel_start = rs, rel_end = re, replacement = rep})
}

is_already_ui_emit_call :: proc(ctx: ^m.Context, ref: m.Node_Ref) -> bool {
	if !m.ast_valid(ctx, ref) || m.ast_kind(ctx, ref) != .Call {
		return false
	}
	ch := m.ast_children(ctx, ref)
	if len(ch) < 1 || m.ast_kind(ctx, ch[0]) != .Field_Access {
		return false
	}
	name := m.ast_text(ctx, ch[0])
	return name == "__emitText" || name == "emitText" ||
		name == "__emitOpen" || name == "emitOpen" ||
		name == "__emitClose" || name == "emitClose" ||
		name == "__uiChild" || name == "textNode"
}

is_known_void_ui_call :: proc(ctx: ^m.Context, ref: m.Node_Ref) -> bool {
	_, _, is_void, _, _, ok := match_ui_call(ctx, ref)
	return ok && is_void
}

is_legacy_ui_children_call :: proc(
	ctx: ^m.Context,
	ref: m.Node_Ref,
) -> (rec_ref: m.Node_Ref, ch_val: m.Node_Ref, ok: bool) {
	_, _, is_void, rec, do_ref, matched := match_ui_call(ctx, ref)
	if !matched || is_void || m.ast_valid(ctx, do_ref) {
		return m.INVALID_NODE_REF, m.INVALID_NODE_REF, false
	}
	cv, has_ch := find_record_field(ctx, rec, "children")
	if !has_ch {
		return m.INVALID_NODE_REF, m.INVALID_NODE_REF, false
	}
	return rec, cv, true
}

rewrite_legacy_ui_call :: proc(
	ctx: ^m.Context,
	call_ref: m.Node_Ref,
	rec_ref: m.Node_Ref,
	ch_val: m.Node_Ref,
	ui_alias: string,
	uses_ui_alias: ^bool,
) -> string {
	ch := m.ast_children(ctx, call_ref)
	callee_src := m.ast_node_source(ctx, ch[0])
	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, 128)
	m.cb_str(&cb, callee_src)
	m.cb_str(&cb, " { ")
	field_count := 0
	for fc in m.ast_children(ctx, rec_ref) {
		if m.ast_kind(ctx, fc) == .Record_Field && m.ast_text(ctx, fc) == "children" {
			continue
		}
		if field_count > 0 {
			m.cb_str(&cb, ", ")
		}
		m.cb_str(&cb, m.ast_node_source(ctx, fc))
		field_count += 1
	}
	if field_count > 0 {
		m.cb_str(&cb, ",\n")
	} else {
		m.cb_byte(&cb, '\n')
	}
	body, is_cb := unwrap_callback_body(ctx, ch_val)
	if is_cb && m.ast_valid(ctx, body) {
		sub_edits := make([dynamic]Src_Edit, ctx.arena)
		collect_syntax_node(ctx, body, ui_alias, &sub_edits, uses_ui_alias, true)
		bs, be, bok := node_rel_span(ctx, body)
		if bok && be > bs {
			body_src := ctx.target_source[bs:be]
			norm_body := apply_src_edits(ctx, body_src, bs, sub_edits[:])
			trimmed := strings.trim_space(norm_body)
			if len(trimmed) == 0 {
				m.cb_str(&cb, "()")
			} else {
				m.cb_str(&cb, norm_body)
			}
		} else {
			m.cb_str(&cb, "()")
		}
	} else {
		m.cb_str(&cb, "()")
	}
	m.cb_str(&cb, "\n}")
	return m.cb_string(&cb)
}

collect_syntax_node :: proc(
	ctx: ^m.Context,
	ref: m.Node_Ref,
	ui_alias: string,
	edits: ^[dynamic]Src_Edit,
	uses_ui_alias: ^bool,
	in_ui_child: bool,
) {
	if !m.ast_valid(ctx, ref) {
		return
	}
	k := m.ast_kind(ctx, ref)
	#partial switch k {
	case .Block:
		for s in m.ast_children(ctx, ref) {
			collect_syntax_node(ctx, s, ui_alias, edits, uses_ui_alias, in_ui_child)
		}
		return
	case .Do_Block:
		ch := m.ast_children(ctx, ref)
		if len(ch) >= 1 {
			collect_syntax_node(ctx, ch[0], ui_alias, edits, uses_ui_alias, true)
		}
		return
	case .Assign, .Bind_Pattern, .Defer_Stmt, .Return_Stmt, .Break_Stmt, .Continue_Stmt,
		.Use_Bind, .Use_Expr, .Use_Handle, .Fn_Decl, .Type_Decl, .Effect_Decl,
		.Handler_Decl, .Binding_Decl, .While_Expr, .Loop_Expr, .Lit_Unit:
		return
	case .If_Expr:
		ch := m.ast_children(ctx, ref)
		if len(ch) >= 2 {
			collect_syntax_node(ctx, ch[1], ui_alias, edits, uses_ui_alias, true)
		}
		if len(ch) >= 3 && m.ast_valid(ctx, ch[2]) {
			collect_syntax_node(ctx, ch[2], ui_alias, edits, uses_ui_alias, true)
		}
		return
	case .Match_Expr:
		ch := m.ast_children(ctx, ref)
		for i := 1; i < len(ch); i += 1 {
			arm := ch[i]
			if m.ast_valid(ctx, arm) && m.ast_kind(ctx, arm) == .Match_Arm {
				ach := m.ast_children(ctx, arm)
				if len(ach) >= 3 {
					collect_syntax_node(ctx, ach[2], ui_alias, edits, uses_ui_alias, true)
				}
			}
		}
		return
	case .For_Expr:
		ch := m.ast_children(ctx, ref)
		if len(ch) >= 3 {
			collect_syntax_node(ctx, ch[2], ui_alias, edits, uses_ui_alias, true)
		}
		return
	case .Handle_Expr:
		ch := m.ast_children(ctx, ref)
		if len(ch) >= 1 {
			collect_syntax_node(ctx, ch[0], ui_alias, edits, uses_ui_alias, in_ui_child)
		}
		return
	case .Lit_String, .String_Interp:
		if !in_ui_child {
			return
		}
		rs, re, rok := node_rel_span(ctx, ref)
		if rok {
			src := m.ast_node_source(ctx, ref)
			rep := strings.concatenate({ui_alias, ".__emitText(", src, ")"}, ctx.arena)
			append(edits, Src_Edit{rel_start = rs, rel_end = re, replacement = rep})
			uses_ui_alias^ = true
		}
		return
	case .Call:
		if rec_ref, do_ref, is_mixed := is_mixed_entry_call(ctx, ref); is_mixed {
			check_schema_prop_edit(ctx, ref, rec_ref, edits)
			collect_syntax_node(ctx, do_ref, ui_alias, edits, uses_ui_alias, true)
			return
		}
		if rec_ref, ch_val, is_legacy := is_legacy_ui_children_call(ctx, ref); is_legacy {
			rs, re, rok := node_rel_span(ctx, ref)
			if rok {
				rep := rewrite_legacy_ui_call(ctx, ref, rec_ref, ch_val, ui_alias, uses_ui_alias)
				append(edits, Src_Edit{rel_start = rs, rel_end = re, replacement = rep})
			}
			return
		}
		if is_already_ui_emit_call(ctx, ref) || is_known_void_ui_call(ctx, ref) {
			return
		}
		if (m.ast_get(ctx, ref).flags & m.NODE_FLAG_RECORD_CALL) != 0 {
			ch := m.ast_children(ctx, ref)
			if len(ch) == 2 && m.ast_kind(ctx, ch[1]) == .Record_Lit {
				sub_edits := make([dynamic]Src_Edit, ctx.arena)
				check_schema_prop_edit(ctx, ref, ch[1], &sub_edits)
				if in_ui_child {
					rs, re, rok := node_rel_span(ctx, ref)
					if rok {
						inner_src := m.ast_node_source(ctx, ref)
						if len(sub_edits) > 0 {
							inner_src = apply_src_edits(ctx, inner_src, rs, sub_edits[:])
						}
						rep := strings.concatenate({ui_alias, ".__uiChild(", inner_src, ")"}, ctx.arena)
						append(edits, Src_Edit{rel_start = rs, rel_end = re, replacement = rep})
						uses_ui_alias^ = true
					}
				} else {
					for se in sub_edits {
						append(edits, se)
					}
				}
				return
			}
		}
		if in_ui_child {
			rs, re, rok := node_rel_span(ctx, ref)
			if rok {
				src := m.ast_node_source(ctx, ref)
				rep := strings.concatenate({ui_alias, ".__uiChild(", src, ")"}, ctx.arena)
				append(edits, Src_Edit{rel_start = rs, rel_end = re, replacement = rep})
				uses_ui_alias^ = true
			}
		}
		return
	}
	if in_ui_child {
		rs, re, rok := node_rel_span(ctx, ref)
		if rok {
			src := m.ast_node_source(ctx, ref)
			rep := strings.concatenate({ui_alias, ".__uiChild(", src, ")"}, ctx.arena)
			append(edits, Src_Edit{rel_start = rs, rel_end = re, replacement = rep})
			uses_ui_alias^ = true
		}
	}
}

transform_component_syntax :: proc(ctx: ^m.Context, fv: m.Fn_Decl_View) {
	if !m.ast_valid(ctx, fv.body) {
		return
	}
	top_in_ui := true
	if m.ast_valid(ctx, fv.ret_type) {
		rt := strings.trim_space(m.ast_node_source(ctx, fv.ret_type))
		if len(rt) > 0 && rt != "Unit" && rt != "()" {
			top_in_ui = false
		}
	}
	ui_alias, needs_import := resolve_ui_alias(ctx)
	edits := make([dynamic]Src_Edit, ctx.arena)
	uses_ui_alias := false
	collect_syntax_node(ctx, fv.body, ui_alias, &edits, &uses_ui_alias, top_in_ui)
	if len(edits) == 0 {
		return
	}
	if uses_ui_alias && needs_import {
		m.add_hygienic_import(ctx, ui_alias, "exp/ui")
	}
	new_src := apply_src_edits(ctx, ctx.target_source, 0, edits[:])
	m.set_replacement(ctx, new_src, .Mixed_Site)
}

collect_semantic_ui_child_edits :: proc(
	ctx: ^m.Context,
	ref: m.Node_Ref,
	edits: ^[dynamic]Src_Edit,
	has_err: ^bool,
) {
	if !m.ast_valid(ctx, ref) {
		return
	}
	if m.ast_kind(ctx, ref) == .Call {
		ch := m.ast_children(ctx, ref)
		if len(ch) == 2 && m.ast_kind(ctx, ch[0]) == .Field_Access &&
			m.ast_text(ctx, ch[0]) == "__uiChild" {
			arg := ch[1]
			tv, tok := m.sema_node_type(ctx, arg)
			if !tok {
				return
			}
			is_unit := tv.name == "Unit" || tv.name == "()" || tv.name == "Never"
			is_str := tv.is_string || tv.name == "String"
			rs, re, rok := node_rel_span(ctx, ref)
			if is_unit {
				if rok {
					append(edits, Src_Edit{
						rel_start   = rs,
						rel_end     = re,
						replacement = m.ast_node_source(ctx, arg),
					})
				}
			} else if is_str {
				if rok {
					fch := m.ast_children(ctx, ch[0])
					alias_src := m.ast_node_source(ctx, fch[0]) if len(fch) >= 1 else "ui"
					rep := strings.concatenate(
						{alias_src, ".__emitText(", m.ast_node_source(ctx, arg), ")"},
						ctx.arena,
					)
					append(edits, Src_Edit{
						rel_start   = rs,
						rel_end     = re,
						replacement = rep,
					})
				}
			} else {
				has_err^ = true
				ty_disp := tv.name if len(tv.name) > 0 else "unknown"
				msg := strings.concatenate(
					{
						"UI child expression has type '",
						ty_disp,
						"'; only 'Unit' (components) and 'String' (text) are valid UI children. Use \"{expr}\" or show(expr) to format explicitly.",
					},
					ctx.arena,
				)
				m.emit_error(ctx, "ui/invalid-child-type", m.ast_span(ctx, arg), msg)
			}
			return
		}
	}
	for c in m.ast_children(ctx, ref) {
		collect_semantic_ui_child_edits(ctx, c, edits, has_err)
	}
}

transform_component_semantic :: proc(ctx: ^m.Context, fv: m.Fn_Decl_View) {
	if !m.ast_valid(ctx, fv.body) {
		return
	}
	edits := make([dynamic]Src_Edit, ctx.arena)
	has_err := false
	collect_semantic_ui_child_edits(ctx, fv.body, &edits, &has_err)
	if has_err || len(edits) == 0 {
		return
	}
	new_src := apply_src_edits(ctx, ctx.target_source, 0, edits[:])
	m.set_replacement(ctx, new_src, .Mixed_Site)
}
