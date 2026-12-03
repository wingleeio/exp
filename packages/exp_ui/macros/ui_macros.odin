package ui_macros

import "core:strconv"
import "core:strings"
import m "exp_sdk:exp_macro"

@(export, link_name = "ui_store")
entry_ui_store :: proc "contextless" (req_ptr, req_len, out_len_ptr: u32) -> u32 {
	return m.wasm_dispatch_entry(req_ptr, req_len, out_len_ptr, handle_ui_store)
}

@(export, link_name = "ui_component")
entry_ui_component :: proc "contextless" (req_ptr, req_len, out_len_ptr: u32) -> u32 {
	return m.wasm_dispatch_entry(req_ptr, req_len, out_len_ptr, handle_ui_component)
}

@(export, link_name = "ui_kit_validate")
entry_ui_kit_validate :: proc "contextless" (req_ptr, req_len, out_len_ptr: u32) -> u32 {
	return m.wasm_dispatch_entry(req_ptr, req_len, out_len_ptr, handle_ui_kit_validate)
}

handle_ui_kit_validate :: proc(ctx: ^m.Context) {
	if ctx.phase != .Semantic_Validate {
		return
	}
	validate_module_kit_a11y(ctx, ctx.target_node)
}

NODE_FLAG_TRAILING_DO :: u16(1 << 5)

is_mixed_entry_call :: proc(
	ctx: ^m.Context,
	ref: m.Node_Ref,
) -> (rec_ref: m.Node_Ref, do_ref: m.Node_Ref, ok: bool) {
	if !m.ast_valid(ctx, ref) || m.ast_kind(ctx, ref) != .Call {
		return m.INVALID_NODE_REF, m.INVALID_NODE_REF, false
	}
	fl := m.ast_get(ctx, ref).flags
	if (fl & m.NODE_FLAG_RECORD_CALL) == 0 || (fl & NODE_FLAG_TRAILING_DO) == 0 {
		return m.INVALID_NODE_REF, m.INVALID_NODE_REF, false
	}
	ch := m.ast_children(ctx, ref)
	if len(ch) != 3 {
		return m.INVALID_NODE_REF, m.INVALID_NODE_REF, false
	}
	if m.ast_kind(ctx, ch[1]) != .Record_Lit || m.ast_kind(ctx, ch[2]) != .Do_Block {
		return m.INVALID_NODE_REF, m.INVALID_NODE_REF, false
	}
	return ch[1], ch[2], true
}

handle_ui_component :: proc(ctx: ^m.Context) {
	fv, ok := m.ast_fn_decl(ctx, ctx.target_node)
	if !ok {
		m.emit_error(
			ctx, "ui/invalid-target", m.ast_span(ctx, ctx.target_node),
			"#ui.component can only be applied to fn declarations",
		)
		return
	}
	if ctx.phase == .Syntax {
		transform_component_syntax(ctx, fv)
		return
	}
	if ctx.phase == .Semantic_Transform {
		transform_component_semantic(ctx, fv)
		return
	}
	if ctx.phase == .Semantic_Validate {
		validate_component(ctx, fv)
		return
	}
	if ctx.phase != .Specialize {
		return
	}
	ir, ir_ok := analyze_component(ctx, fv)
	if !ir_ok {
		return
	}
	ui_mode := m.target_cfg(ctx, "ui", "")
	if len(ui_mode) == 0 {
		if m.target_is_c(ctx) {
			ui_mode = "aether"
		} else if m.target_emit_js(ctx) {
			ui_mode = "web"
		} else {
			ui_mode = "headless"
		}
	}
	ui_debug := m.target_cfg_bool(ctx, "ui_debug", false)
	if ui_mode == "ssr" {
		emit_ssr_component(ctx, &ir)
	} else if ui_mode == "aether" {
		emit_aether_component(ctx, &ir)
	} else if ui_mode == "headless" {
		emit_headless_component(ctx, &ir)
	} else {
		emit_web_component(ctx, &ir, ui_debug)
	}
}

cap_first :: proc(s: string, alloc := context.allocator) -> string {
	if len(s) == 0 {
		return ""
	}
	buf := make([]u8, len(s), alloc)
	copy(buf, s)
	if buf[0] >= 'a' && buf[0] <= 'z' {
		buf[0] = buf[0] - ('a' - 'A')
	}
	return string(buf)
}

is_ident_char :: proc(c: u8) -> bool {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
		(c >= '0' && c <= '9') || c == '_'
}

is_upper_ident :: proc(s: string) -> bool {
	return len(s) > 0 && s[0] >= 'A' && s[0] <= 'Z'
}

fmt_u32_str :: proc(v: u32, alloc := context.allocator) -> string {
	buf: [32]u8
	s := strconv.write_uint(buf[:], u64(v), 10)
	copied, _ := strings.clone(s, alloc)
	return copied
}

html_escape_into :: proc(cb: ^m.Code_Builder, s: string) {
	for i := 0; i < len(s); i += 1 {
		c := s[i]
		if c == '&' {
			m.cb_str(cb, "&amp;")
		} else if c == '<' {
			m.cb_str(cb, "&lt;")
		} else if c == '>' {
			m.cb_str(cb, "&gt;")
		} else if c == '"' {
			m.cb_str(cb, "&quot;")
		} else {
			m.cb_byte(cb, c)
		}
	}
}

short_file_name :: proc(path: string) -> string {
	idx := strings.last_index_byte(path, '/')
	if idx >= 0 && idx + 1 < len(path) {
		return path[idx + 1:]
	}
	return path
}

node_src_loc :: proc(ctx: ^m.Context, ref: m.Node_Ref) -> string {
	sp := m.ast_span(ctx, ref)
	base_sp := m.ast_span(ctx, ctx.target_node)
	line: u32 = 1
	col: u32 = 1
	if sp.start >= base_sp.start {
		rel := int(sp.start - base_sp.start)
		if rel > len(ctx.target_source) {
			rel = len(ctx.target_source)
		}
		for i := 0; i < rel; i += 1 {
			if ctx.target_source[i] == '\n' {
				line += 1
				col = 1
			} else {
				col += 1
			}
		}
	}
	fname := short_file_name(ctx.target_module_path)
	if len(fname) == 0 {
		fname = "component.exp"
	}
	l_str := fmt_u32_str(line, ctx.arena)
	c_str := fmt_u32_str(col, ctx.arena)
	return strings.concatenate({fname, ":", l_str, ":", c_str}, ctx.arena)
}

replace_ident_in_expr :: proc(
	src: string,
	ident: string,
	replacement: string,
	alloc := context.allocator,
) -> string {
	if len(ident) == 0 || len(src) < len(ident) {
		return src
	}
	out := make([dynamic]u8, 0, len(src) + 16, alloc)
	in_str := false
	i := 0
	for i < len(src) {
		c := src[i]
		if c == '"' && (i == 0 || src[i - 1] != '\\') {
			in_str = !in_str
			append(&out, c)
			i += 1
			continue
		}
		if !in_str && i + len(ident) <= len(src) && src[i : i + len(ident)] == ident {
			prev_ok := i == 0 || (!is_ident_char(src[i - 1]) && src[i - 1] != '.')
			next_ok := i + len(ident) == len(src) || !is_ident_char(src[i + len(ident)])
			if prev_ok && next_ok {
				append(&out, ..transmute([]u8)replacement)
				i += len(ident)
				continue
			}
		}
		append(&out, c)
		i += 1
	}
	return string(out[:])
}

emit_fn_header :: proc(cb: ^m.Code_Builder, ctx: ^m.Context, fv: m.Fn_Decl_View) {
	if fv.is_exported {
		m.cb_str(cb, "export ")
	}
	m.cb_str(cb, "fn ")
	m.cb_str(cb, fv.name)
	if len(fv.type_params) > 0 {
		m.cb_byte(cb, '<')
		for tp, i in fv.type_params {
			if i > 0 {
				m.cb_str(cb, ", ")
			}
			m.cb_str(cb, m.ast_text(ctx, tp))
		}
		m.cb_byte(cb, '>')
	}
	m.cb_byte(cb, '(')
	for p, i in fv.params {
		if i > 0 {
			m.cb_str(cb, ", ")
		}
		m.cb_str(cb, p.name)
		if m.ast_valid(ctx, p.type_ref) {
			ts := m.ast_node_source(ctx, p.type_ref)
			if len(ts) > 0 {
				m.cb_str(cb, ": ")
				m.cb_str(cb, ts)
			}
		}
	}
	m.cb_byte(cb, ')')
	if m.ast_valid(ctx, fv.ret_type) {
		rs := m.ast_node_source(ctx, fv.ret_type)
		if len(rs) > 0 {
			m.cb_str(cb, " -> ")
			m.cb_str(cb, rs)
		}
	}
	if m.ast_valid(ctx, fv.eff_row) {
		es := strings.trim_space(m.ast_node_source(ctx, fv.eff_row))
		if len(es) > 0 {
			m.cb_str(cb, " ! ")
			m.cb_str(cb, es)
		}
	}
	if len(fv.constraints) > 0 {
		m.cb_str(cb, " where ")
		for c, i in fv.constraints {
			if i > 0 {
				m.cb_str(cb, ", ")
			}
			m.cb_str(cb, strings.trim_space(m.ast_node_source(ctx, c)))
		}
	}
	m.cb_byte(cb, '\n')
}
