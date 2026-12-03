package json_macros

import "core:strings"
import m "exp_sdk:exp_macro"

@(export, link_name = "json_encode")
entry_json_encode :: proc "contextless" (req_ptr, req_len, out_len_ptr: u32) -> u32 {
	return m.wasm_dispatch_entry(req_ptr, req_len, out_len_ptr, handle_json_encode)
}

@(export, link_name = "json_decode")
entry_json_decode :: proc "contextless" (req_ptr, req_len, out_len_ptr: u32) -> u32 {
	return m.wasm_dispatch_entry(req_ptr, req_len, out_len_ptr, handle_json_decode)
}

@(export, link_name = "json_trace")
entry_json_trace :: proc "contextless" (req_ptr, req_len, out_len_ptr: u32) -> u32 {
	return m.wasm_dispatch_entry(req_ptr, req_len, out_len_ptr, handle_json_trace)
}

@(export, link_name = "json_validate")
entry_json_validate :: proc "contextless" (req_ptr, req_len, out_len_ptr: u32) -> u32 {
	return m.wasm_dispatch_entry(req_ptr, req_len, out_len_ptr, handle_json_validate)
}

@(private = "file")
extract_quoted_arg :: proc(raw: string) -> string {
	first := strings.index_byte(raw, '"')
	if first < 0 || first + 1 >= len(raw) {
		return ""
	}
	rest := raw[first + 1:]
	second := strings.index_byte(rest, '"')
	if second < 0 {
		return ""
	}
	return rest[:second]
}

@(private = "file")
to_snake_case :: proc(name: string, alloc := context.allocator) -> string {
	buf := make([dynamic]u8, 0, len(name) + 4, alloc)
	for i := 0; i < len(name); i += 1 {
		c := name[i]
		if c >= 'A' && c <= 'Z' {
			if i > 0 {
				append(&buf, '_')
			}
			append(&buf, c + ('a' - 'A'))
		} else {
			append(&buf, c)
		}
	}
	return string(buf[:])
}

@(private = "file")
field_json_info :: proc(
	ctx: ^m.Context,
	f: m.Field_View,
	use_snake: bool,
) -> (wire_name: string, skipped: bool) {
	wire_name = to_snake_case(f.name, ctx.arena) if use_snake else f.name
	for ma in f.member_attrs {
		if ma.attr_name == "json.skip" || ma.attr_name == "skip" {
			return wire_name, true
		}
		if ma.attr_name == "json.rename" || ma.attr_name == "rename" {
			renamed := extract_quoted_arg(ma.args_src)
			if len(renamed) > 0 {
				wire_name = renamed
			}
		}
	}
	return wire_name, false
}

@(private = "file")
handle_json_encode :: proc(ctx: ^m.Context) {
	sv, ok := m.ast_struct_decl(ctx, ctx.target_node)
	if !ok {
		m.emit_error(ctx, "json/not-struct", ctx.call_span, "json.Encode requires a struct")
		return
	}
	use_snake := strings.contains(ctx.invoke_args_src, "snake_case")
	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, 512)
	if sv.is_exported {
		m.cb_str(&cb, "export ")
	}
	m.cb_str(&cb, "fn ")
	m.cb_str(&cb, sv.name)
	m.cb_str(&cb, ".toJson(self: ")
	m.cb_str(&cb, sv.name)
	m.cb_line(&cb, ") -> String")
	m.cb_str(&cb, "    \"\\{\"")
	emitted := 0
	for f in sv.fields {
		wire_name, skipped := field_json_info(ctx, f, use_snake)
		if skipped {
			continue
		}
		if emitted > 0 {
			m.cb_str(&cb, " ++ \",\"")
		}
		m.cb_str(&cb, " ++ \"\\\"")
		m.cb_str(&cb, wire_name)
		m.cb_str(&cb, "\\\":\" ++ ")
		tname := m.ast_type_name(ctx, f.type_ref)
		if tname == "String" {
			m.cb_str(&cb, "json.encodeStr(self.")
			m.cb_str(&cb, f.name)
			m.cb_str(&cb, ")")
		} else if tname == "Bool" {
			m.cb_str(&cb, "json.encodeBool(self.")
			m.cb_str(&cb, f.name)
			m.cb_str(&cb, ")")
		} else {
			m.cb_str(&cb, "json.encodeInt(self.")
			m.cb_str(&cb, f.name)
			m.cb_str(&cb, ")")
		}
		emitted += 1
	}
	m.cb_line(&cb, " ++ \"\\}\"")
	m.cb_line(&cb, "end")
	m.append_decl(ctx, m.cb_string(&cb))
}

@(private = "file")
handle_json_decode :: proc(ctx: ^m.Context) {
	sv, ok := m.ast_struct_decl(ctx, ctx.target_node)
	if !ok {
		m.emit_error(ctx, "json/not-struct", ctx.call_span, "json.Decode requires a struct")
		return
	}
	use_snake := strings.contains(ctx.invoke_args_src, "snake_case")
	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, 512)
	if sv.is_exported {
		m.cb_str(&cb, "export ")
	}
	m.cb_str(&cb, "fn ")
	m.cb_str(&cb, sv.name)
	m.cb_str(&cb, ".fromJson(raw: String) -> ")
	m.cb_line(&cb, sv.name)
	m.cb_str(&cb, "    ")
	m.cb_str(&cb, sv.name)
	m.cb_line(&cb, " {")
	for f in sv.fields {
		wire_name, skipped := field_json_info(ctx, f, use_snake)
		if skipped {
			continue
		}
		m.cb_str(&cb, "        ")
		m.cb_str(&cb, f.name)
		m.cb_str(&cb, ": ")
		tname := m.ast_type_name(ctx, f.type_ref)
		if tname == "String" {
			m.cb_str(&cb, "json.decodeStrField(raw, ")
			m.cb_quoted(&cb, wire_name)
			m.cb_line(&cb, ", \"\"),")
		} else if tname == "Bool" {
			m.cb_str(&cb, "json.decodeBoolField(raw, ")
			m.cb_quoted(&cb, wire_name)
			m.cb_line(&cb, ", false),")
		} else {
			m.cb_str(&cb, "json.decodeIntField(raw, ")
			m.cb_quoted(&cb, wire_name)
			m.cb_line(&cb, ", 0),")
		}
	}
	m.cb_line(&cb, "    }")
	m.cb_line(&cb, "end")
	m.append_decl(ctx, m.cb_string(&cb))
}

@(private = "file")
handle_json_trace :: proc(ctx: ^m.Context) {
	fv, ok := m.ast_fn_decl(ctx, ctx.target_node)
	if !ok {
		return
	}
	sig, sok := m.sema_fn_signature(ctx, fv.name)
	if !sok {
		return
	}
	body_src := m.ast_node_source(ctx, fv.body)
	if len(body_src) == 0 {
		return
	}
	hyg_tmp := m.ident_hygienic(ctx, "trace_res")
	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, 512)
	if fv.is_exported {
		m.cb_str(&cb, "export ")
	}
	m.cb_str(&cb, "fn ")
	m.cb_str(&cb, fv.name)
	m.cb_byte(&cb, '(')
	for p, i in fv.params {
		if i > 0 {
			m.cb_str(&cb, ", ")
		}
		m.cb_str(&cb, p.name)
		if m.ast_valid(ctx, p.type_ref) {
			m.cb_str(&cb, ": ")
			m.cb_str(&cb, m.ast_node_source(ctx, p.type_ref))
		}
	}
	m.cb_byte(&cb, ')')
	if len(sig.ret_type) > 0 {
		m.cb_str(&cb, " -> ")
		m.cb_str(&cb, sig.ret_type)
	}
	m.cb_byte(&cb, '\n')
	m.cb_str(&cb, "    ")
	m.cb_str(&cb, hyg_tmp)
	m.cb_line(&cb, " = do")
	m.cb_line(&cb, body_src)
	m.cb_line(&cb, "    end")
	m.cb_str(&cb, "    ")
	m.cb_str(&cb, hyg_tmp)
	m.cb_line(&cb, "()")
	m.cb_line(&cb, "end")
	m.set_replacement(ctx, m.cb_string(&cb))
}

@(private = "file")
handle_json_validate :: proc(ctx: ^m.Context) {
	sv, ok := m.ast_struct_decl(ctx, ctx.target_node)
	if !ok {
		return
	}
	for f in sv.fields {
		if f.name != "password" && f.name != "secret" {
			continue
		}
		has_skip := false
		for ma in f.member_attrs {
			if ma.attr_name == "json.skip" || ma.attr_name == "skip" {
				has_skip = true
				break
			}
		}
		if !has_skip {
			m.emit_warning(
				ctx,
				"json/unskipped-secret",
				f.span,
				"sensitive field should be marked #json.skip before serializing",
				m.Text_Edit{
					span        = m.Span{start = f.span.start, end = f.span.start},
					replacement = "#json.skip\n    ",
				},
			)
		}
	}
}
