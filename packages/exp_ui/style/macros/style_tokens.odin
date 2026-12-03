package style_macros

import "core:strings"
import m "exp_sdk:exp_macro"

// ============================================================================
// #style.tokens Macro:
//   - Syntax phase: generates cssVars, inlineVars, utilityCss, nativeTheme,
//     tokenNames, tokenEntries, and tokenSchema (supporting nested token structs!)
//   - Validate phase: validates default token field values & default WCAG AA contrast
// ============================================================================

Token_Field_Kind :: enum u8 {
	Color,
	Length,
	Shadow,
	Custom,
	Nested,
}

classify_token_field_type :: proc(type_src: string) -> (kind: Token_Field_Kind, nested_type: string) {
	ts := strings.trim_space(type_src)
	short := callee_short_name(ts)
	switch short {
	case "Color":
		return .Color, ""
	case "Length", "Radius", "Spacing", "FontSize", "Breakpoint":
		return .Length, ""
	case "Shadow":
		return .Shadow, ""
	case "FontFamily", "FontWeight", "Motion", "String":
		return .Custom, ""
	}
	if len(short) > 0 && short[0] >= 'A' && short[0] <= 'Z' &&
		short != "Int" && short != "Float" && short != "Bool" && short != "List" &&
		short != "Map" && short != "Option" {
		return .Nested, ts
	}
	return .Custom, ""
}

token_kind_str :: proc(k: Token_Field_Kind) -> string {
	switch k {
	case .Color:  return "color"
	case .Length: return "length"
	case .Shadow: return "shadow"
	case .Custom, .Nested: return "custom"
	}
	return "custom"
}

handle_style_tokens :: proc(ctx: ^m.Context) {
	sv, ok := m.ast_struct_decl(ctx, ctx.target_node)
	if !ok {
		m.emit_error(
			ctx, "style/invalid-target", m.ast_span(ctx, ctx.target_node),
			"#style.tokens can only be applied to struct declarations",
		)
		return
	}
	if ctx.phase == .Syntax {
		emit_tokens_methods(ctx, sv)
		return
	}
	if ctx.phase == .Semantic_Validate {
		validate_tokens_struct_defaults(ctx, sv)
		return
	}
}

@(private = "file")
emit_tokens_methods :: proc(ctx: ^m.Context, sv: m.Struct_Decl_View) {
	alias := resolve_style_alias(ctx, "tokens")
	exp_kw := "export " if sv.is_exported else ""

	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, 1024)
	m.cb_line(&cb, GENERATED_MARKER)

	// 1. tokenEntries(self, prefix: String) -> List<(String, String)>
	m.cb_str(&cb, exp_kw)
	m.cb_str(&cb, "fn ")
	m.cb_str(&cb, sv.name)
	m.cb_line(&cb, ".tokenEntries(self, prefix: String) -> List<(String, String)>")
	m.cb_line(&cb, "    out: List<(String, String)> = []")
	for f in sv.fields {
		ts := m.ast_node_source(ctx, f.type_ref)
		kind, _ := classify_token_field_type(ts)
		kebab := camel_to_kebab(f.name, ctx.arena)
		if kind == .Nested {
			m.cb_str(&cb, "    sub_")
			m.cb_str(&cb, f.name)
			m.cb_str(&cb, " = if prefix.len() > 0 then prefix ++ \"-")
			m.cb_str(&cb, kebab)
			m.cb_str(&cb, "\" else \"")
			m.cb_str(&cb, kebab)
			m.cb_line(&cb, "\" end")
			m.cb_str(&cb, "    out = out.append(self.")
			m.cb_str(&cb, f.name)
			m.cb_str(&cb, ".tokenEntries(sub_")
			m.cb_str(&cb, f.name)
			m.cb_line(&cb, "))")
		} else {
			m.cb_str(&cb, "    k_")
			m.cb_str(&cb, f.name)
			m.cb_str(&cb, " = if prefix.len() > 0 then prefix ++ \"-")
			m.cb_str(&cb, kebab)
			m.cb_str(&cb, "\" else \"")
			m.cb_str(&cb, kebab)
			m.cb_line(&cb, "\" end")
			m.cb_str(&cb, "    out = out.push((k_")
			m.cb_str(&cb, f.name)
			m.cb_str(&cb, ", self.")
			m.cb_str(&cb, f.name)
			m.cb_line(&cb, "))")
		}
	}
	m.cb_line(&cb, "    out")
	m.cb_line(&cb, "end")
	m.cb_byte(&cb, '\n')

	// 2. tokenSchema() -> List<(String, String)>
	m.cb_str(&cb, exp_kw)
	m.cb_str(&cb, "fn ")
	m.cb_str(&cb, sv.name)
	m.cb_line(&cb, ".tokenSchema() -> List<(String, String)>")
	m.cb_line(&cb, "    out: List<(String, String)> = []")
	for f in sv.fields {
		ts := m.ast_node_source(ctx, f.type_ref)
		kind, nested_ty := classify_token_field_type(ts)
		kebab := camel_to_kebab(f.name, ctx.arena)
		if kind == .Nested {
			m.cb_str(&cb, "    out = out.append(")
			m.cb_str(&cb, alias)
			m.cb_str(&cb, ".prefixTokenEntries(")
			m.cb_quoted(&cb, kebab)
			m.cb_str(&cb, ", ")
			m.cb_str(&cb, nested_ty)
			m.cb_line(&cb, ".tokenSchema()))")
		} else {
			m.cb_str(&cb, "    out = out.push((")
			m.cb_quoted(&cb, kebab)
			m.cb_str(&cb, ", ")
			m.cb_quoted(&cb, token_kind_str(kind))
			m.cb_line(&cb, "))")
		}
	}
	m.cb_line(&cb, "    out")
	m.cb_line(&cb, "end")
	m.cb_byte(&cb, '\n')

	// 3. cssVars(self, selector: String) -> String
	m.cb_str(&cb, exp_kw)
	m.cb_str(&cb, "fn ")
	m.cb_str(&cb, sv.name)
	m.cb_line(&cb, ".cssVars(self, selector: String) -> String")
	m.cb_str(&cb, "    ")
	m.cb_str(&cb, alias)
	m.cb_line(&cb, ".cssVarsBlock(selector, self.tokenEntries(\"\"))")
	m.cb_line(&cb, "end")
	m.cb_byte(&cb, '\n')

	// 4. inlineVars(self) -> String
	m.cb_str(&cb, exp_kw)
	m.cb_str(&cb, "fn ")
	m.cb_str(&cb, sv.name)
	m.cb_line(&cb, ".inlineVars(self) -> String")
	m.cb_str(&cb, "    ")
	m.cb_str(&cb, alias)
	m.cb_line(&cb, ".inlineVarsStyle(self.tokenEntries(\"\"))")
	m.cb_line(&cb, "end")
	m.cb_byte(&cb, '\n')

	// 5. utilityCss() -> String
	m.cb_str(&cb, exp_kw)
	m.cb_str(&cb, "fn ")
	m.cb_str(&cb, sv.name)
	m.cb_line(&cb, ".utilityCss() -> String")
	m.cb_str(&cb, "    ")
	m.cb_str(&cb, alias)
	m.cb_str(&cb, ".buildTokenUtilityCss(")
	m.cb_str(&cb, sv.name)
	m.cb_line(&cb, ".tokenSchema())")
	m.cb_line(&cb, "end")
	m.cb_byte(&cb, '\n')

	// 6. nativeTheme(self) -> <alias>.NativeTheme
	m.cb_str(&cb, exp_kw)
	m.cb_str(&cb, "fn ")
	m.cb_str(&cb, sv.name)
	m.cb_str(&cb, ".nativeTheme(self) -> ")
	m.cb_str(&cb, alias)
	m.cb_line(&cb, ".NativeTheme")
	m.cb_str(&cb, "    ")
	m.cb_str(&cb, alias)
	m.cb_str(&cb, ".buildNativeTheme(self.tokenEntries(\"\"), ")
	m.cb_str(&cb, sv.name)
	m.cb_line(&cb, ".tokenSchema())")
	m.cb_line(&cb, "end")
	m.cb_byte(&cb, '\n')

	// 7. tokenNames() -> List<String>
	m.cb_str(&cb, exp_kw)
	m.cb_str(&cb, "fn ")
	m.cb_str(&cb, sv.name)
	m.cb_line(&cb, ".tokenNames() -> List<String>")
	m.cb_str(&cb, "    ")
	m.cb_str(&cb, alias)
	m.cb_str(&cb, ".extractTokenNames(")
	m.cb_str(&cb, sv.name)
	m.cb_line(&cb, ".tokenSchema())")
	m.cb_line(&cb, "end")

	m.append_decl(ctx, m.cb_string(&cb))
}

@(private = "file")
validate_tokens_struct_defaults :: proc(ctx: ^m.Context, sv: m.Struct_Decl_View) {
	strict := false
	for ar in sv.attrs {
		sh := attr_short_name(m.ast_text(ctx, ar))
		if sh == "strict" || sh == "policy" {
			strict = true
			break
		}
	}
	hex_fields := make([dynamic]Hex_Field_Val, 0, len(sv.fields), ctx.arena)
	for f in sv.fields {
		if !m.ast_valid(ctx, f.default_ref) {
			continue
		}
		ts := m.ast_node_source(ctx, f.type_ref)
		kind, _ := classify_token_field_type(ts)
		if kind == .Color {
			if col, sp, ok := extract_static_color_value(ctx, f.default_ref); ok {
				if !is_valid_css_color(col) {
					m.emit_error(
						ctx, "style/invalid-color", sp,
						strings.concatenate({"invalid CSS color literal '", col, "' in token field '", f.name, "'"}, ctx.arena),
					)
				} else if _, _, _, hok := parse_hex_rgb(col); hok {
					append(&hex_fields, Hex_Field_Val{name = f.name, hex = col, span = sp})
				}
			}
		} else if kind == .Length {
			if ls, sp, ok := extract_static_string_expr(ctx, f.default_ref); ok {
				if !is_valid_css_length(ls) {
					m.emit_error(
						ctx, "style/invalid-length", sp,
						strings.concatenate({"invalid CSS length literal '", ls, "' in token field '", f.name, "'"}, ctx.arena),
					)
				}
			}
		}
	}
	check_hex_contrast_pairs(ctx, hex_fields[:], strict)
}
