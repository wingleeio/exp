package style_macros

import "core:strconv"
import "core:strings"
import m "exp_sdk:exp_macro"

GENERATED_MARKER :: "-- @exp_style_generated"

// ============================================================================
// Wasm32 Entry Points
// ============================================================================

@(export, link_name = "style_compile")
entry_style_compile :: proc "contextless" (req_ptr, req_len, out_len_ptr: u32) -> u32 {
	return m.wasm_dispatch_entry(req_ptr, req_len, out_len_ptr, handle_style_compile)
}

@(export, link_name = "style_tokens")
entry_style_tokens :: proc "contextless" (req_ptr, req_len, out_len_ptr: u32) -> u32 {
	return m.wasm_dispatch_entry(req_ptr, req_len, out_len_ptr, handle_style_tokens)
}

@(export, link_name = "style_validate_module")
entry_style_validate_module :: proc "contextless" (req_ptr, req_len, out_len_ptr: u32) -> u32 {
	return m.wasm_dispatch_entry(req_ptr, req_len, out_len_ptr, handle_style_validate_module)
}

@(export, link_name = "style_target_fast")
entry_style_target_fast :: proc "contextless" (req_ptr, req_len, out_len_ptr: u32) -> u32 {
	return m.wasm_dispatch_entry(req_ptr, req_len, out_len_ptr, handle_style_target_fast)
}

handle_style_target_fast :: proc(ctx: ^m.Context) {
	if ctx.phase != .Specialize || !m.target_emit_js(ctx) {
		return
	}
	fv, ok := m.ast_fn_decl(ctx, ctx.target_node)
	if !ok {
		return
	}
	if fv.name == "merge" {
		m.set_replacement(
			ctx,
			"export fn merge(classes: List<String>) -> String\n    mergeJsFast(classes)\nend\n",
		)
	} else if fv.name == "merge2" {
		m.set_replacement(
			ctx,
			"export fn merge2(base: String, extra: String) -> String\n    merge2JsFast(base, extra)\nend\n",
		)
	}
}

// ============================================================================
// Shared Macro Helpers
// ============================================================================

attr_short_name :: proc(raw_name: string) -> string {
	if idx := strings.last_index_byte(raw_name, '.'); idx >= 0 && idx + 1 < len(raw_name) {
		return raw_name[idx + 1:]
	}
	return raw_name
}

is_ident_char :: proc(c: u8) -> bool {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
		(c >= '0' && c <= '9') || c == '_'
}

// Extract the user's import alias for exp/ui/style from invoke_args_src (e.g. "#style.tokens" -> "style")
// without prepending a hygienic import when already imported, preserving source spans cleanly.
resolve_style_alias :: proc(ctx: ^m.Context, macro_suffix: string) -> string {
	needle := strings.concatenate({".", macro_suffix}, ctx.arena)
	idx := strings.index(ctx.invoke_args_src, needle)
	if idx > 0 {
		end := idx
		start := end
		for start > 0 {
			c := ctx.invoke_args_src[start - 1]
			if is_ident_char(c) {
				start -= 1
			} else {
				break
			}
		}
		if start < end {
			return ctx.invoke_args_src[start:end]
		}
	}
	mod_path := ctx.macro_module_path if len(ctx.macro_module_path) > 0 else "exp/ui/style"
	m.add_hygienic_import(ctx, "m_style", mod_path)
	return "m_style"
}

camel_to_kebab :: proc(name: string, alloc := context.allocator) -> string {
	if len(name) == 0 {
		return ""
	}
	out := make([dynamic]u8, 0, len(name) + 8, alloc)
	for i := 0; i < len(name); i += 1 {
		b := name[i]
		if b == '_' {
			append(&out, '-')
		} else if b >= 'A' && b <= 'Z' {
			if i > 0 {
				prev := name[i - 1]
				if prev != '-' && prev != '_' {
					prev_ld := (prev >= 'a' && prev <= 'z') || (prev >= '0' && prev <= '9')
					next_l := i + 1 < len(name) && name[i + 1] >= 'a' && name[i + 1] <= 'z'
					if prev_ld || next_l {
						append(&out, '-')
					}
				}
			}
			append(&out, b + 32)
		} else {
			append(&out, b)
		}
	}
	return string(out[:])
}

is_style_merge_callee :: proc(name: string) -> bool {
	return name == "merge" || strings.has_suffix(name, ".merge")
}

is_style_merge2_callee :: proc(name: string) -> bool {
	return name == "merge2" || strings.has_suffix(name, ".merge2")
}

is_style_raw_callee :: proc(name: string) -> bool {
	return name == "raw" || strings.has_suffix(name, ".raw")
}

is_style_color_callee :: proc(name: string) -> bool {
	return name == "color" || strings.has_suffix(name, ".color")
}

is_style_ms_callee :: proc(name: string) -> bool {
	return name == "ms" || strings.has_suffix(name, ".ms")
}

callee_short_name :: proc(name: string) -> string {
	if idx := strings.last_index_byte(name, '.'); idx >= 0 && idx + 1 < len(name) {
		return name[idx + 1:]
	}
	return name
}

unwrap_paren :: proc(ctx: ^m.Context, ref: m.Node_Ref) -> m.Node_Ref {
	cur := ref
	for step := 0; step < 16 && m.ast_valid(ctx, cur) && m.ast_kind(ctx, cur) == .Paren_Expr; step += 1 {
		ch := m.ast_children(ctx, cur)
		if len(ch) == 0 {
			break
		}
		cur = ch[0]
	}
	return cur
}

emit_fn_header :: proc(cb: ^m.Code_Builder, ctx: ^m.Context, fv: m.Fn_Decl_View) {
	// Preserve non-compile inert attributes (e.g. #style.strict)
	for ar in fv.attrs {
		aname := m.ast_text(ctx, ar)
		short := attr_short_name(aname)
		if short == "compile" {
			continue
		}
		asrc := strings.trim_space(m.ast_node_source(ctx, ar))
		if len(asrc) > 0 {
			m.cb_line(cb, asrc)
		}
	}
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
			ts := strings.trim_space(m.ast_node_source(ctx, p.type_ref))
			if len(ts) > 0 {
				m.cb_str(cb, ": ")
				m.cb_str(cb, ts)
			}
		}
	}
	m.cb_byte(cb, ')')
	if m.ast_valid(ctx, fv.ret_type) {
		rs := strings.trim_space(m.ast_node_source(ctx, fv.ret_type))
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

fmt_f64_2dec :: proc(v: f64, alloc := context.allocator) -> string {
	scaled := i64(v * 100.0 + 0.5)
	whole := scaled / 100
	frac := scaled % 100
	if frac < 0 {
		frac = -frac
	}
	b1, b2: [32]u8
	ws := strconv.write_int(b1[:], whole, 10)
	fs := strconv.write_int(b2[:], frac, 10)
	if frac < 10 {
		return strings.concatenate({ws, ".0", fs}, alloc)
	}
	return strings.concatenate({ws, ".", fs}, alloc)
}
