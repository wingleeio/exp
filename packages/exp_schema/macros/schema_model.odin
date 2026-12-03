package schema_macros

import "core:strings"
import m "exp_sdk:exp_macro"

// ============================================================================
// #schema.model(variants: [...]) Attribute Macro
// Generates typed variant structs + full AOT codecs + base conversion helpers.
// ============================================================================

@(private = "file")
variant_suffix_and_policy :: proc(variant: string) -> (suffix: string, pol: Encode_Policy, is_partial: bool, ok: bool) {
	switch variant {
	case "select":   return "Select",   .Public,   false, true
	case "insert":   return "Insert",   .Wire,     false, true
	case "update":   return "Update",   .Wire,     true,  true
	case "public":   return "Public",   .Public,   false, true
	case "json":     return "Json",     .Public,   false, true
	case "create":   return "Create",   .Wire,     false, true
	case "patch":    return "Patch",    .Wire,     true,  true
	case "private":  return "Private",  .Private,  false, true
	case "wire":     return "Wire",     .Wire,     false, true
	case "database": return "Database", .Database, false, true
	}
	return "", .Public, false, false
}

@(private = "file")
struct_already_derives_codec :: proc(ctx: ^m.Context, sv: m.Struct_Decl_View) -> bool {
	for ar in sv.attrs {
		if !m.ast_valid(ctx, ar) {
			continue
		}
		if m.ast_text(ctx, ar) == "derive" {
			asrc := m.ast_node_source(ctx, ar)
			if strings.contains(asrc, ".Codec") || strings.contains(asrc, "(Codec") {
				return true
			}
		}
	}
	return false
}

@(private = "file")
should_include_field_in_variant :: proc(f: Struct_Field_Spec, variant: string) -> bool {
	if len(f.attrs.only_variants) > 0 {
		if !variant_in_list(f.attrs.only_variants[:], variant) {
			return false
		}
	}
	if len(f.attrs.except_variants) > 0 {
		if variant_in_list(f.attrs.except_variants[:], variant) {
			return false
		}
	}
	// Public Policy: statically omit secrets from public / json views unless #schema.allowPublicSecret
	if (variant == "public" || variant == "json") && f.is_secret && !f.attrs.allow_public_secret {
		return false
	}
	// Generated fields are excluded from write variants (create/patch/insert/update) unless explicitly in #schema.only
	if f.attrs.is_generated && (variant == "create" || variant == "patch" || variant == "insert" || variant == "update") {
		if !variant_in_list(f.attrs.only_variants[:], variant) {
			return false
		}
	}
	return true
}

@(private = "file")
emit_preserved_field_attrs :: proc(cb: ^m.Code_Builder, sa: ^Schema_Attrs, s_mod: string) {
	if sa.has_min_len {
		m.cb_str(cb, "    #")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".minLen(")
		m.cb_i64(cb, sa.min_len)
		m.cb_line(cb, ")")
	}
	if sa.has_max_len {
		m.cb_str(cb, "    #")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".maxLen(")
		m.cb_i64(cb, sa.max_len)
		m.cb_line(cb, ")")
	}
	if sa.has_min {
		m.cb_str(cb, "    #")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".min(")
		cb_exp_f64_or_i64(cb, sa.min_is_float, sa.min_int, sa.min_float)
		m.cb_line(cb, ")")
	}
	if sa.has_max {
		m.cb_str(cb, "    #")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".max(")
		cb_exp_f64_or_i64(cb, sa.max_is_float, sa.max_int, sa.max_float)
		m.cb_line(cb, ")")
	}
	if sa.non_empty {
		m.cb_str(cb, "    #")
		m.cb_str(cb, s_mod)
		m.cb_line(cb, ".nonEmpty")
	}
	if sa.has_pattern {
		m.cb_str(cb, "    #")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".pattern(")
		m.cb_quoted(cb, sa.pattern)
		m.cb_line(cb, ")")
	}
	if sa.is_email {
		m.cb_str(cb, "    #")
		m.cb_str(cb, s_mod)
		m.cb_line(cb, ".email")
	}
	if sa.is_uuid_v4 {
		m.cb_str(cb, "    #")
		m.cb_str(cb, s_mod)
		m.cb_line(cb, ".uuidV4")
	}
	if sa.has_rename {
		m.cb_str(cb, "    #")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".rename(")
		m.cb_quoted(cb, sa.rename)
		m.cb_line(cb, ")")
	}
	for al in sa.aliases {
		m.cb_str(cb, "    #")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".alias(")
		m.cb_quoted(cb, al)
		m.cb_line(cb, ")")
	}
	if sa.is_secret {
		m.cb_str(cb, "    #")
		m.cb_str(cb, s_mod)
		m.cb_line(cb, ".secret")
	}
	if sa.allow_public_secret {
		m.cb_str(cb, "    #")
		m.cb_str(cb, s_mod)
		m.cb_line(cb, ".allowPublicSecret")
	}
	for rf in sa.refinements {
		m.cb_str(cb, "    #")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".refine(")
		m.cb_str(cb, rf.fn_name)
		if len(rf.message) > 0 {
			m.cb_str(cb, ", ")
			m.cb_quoted(cb, rf.message)
		}
		m.cb_line(cb, ")")
	}
}

handle_schema_model :: proc(ctx: ^m.Context) {
	sv, ok := m.ast_struct_decl(ctx, ctx.target_node)
	if !ok {
		m.emit_error(ctx, "schema/not-struct", ctx.call_span, "schema.model can only be applied to a struct")
		return
	}
	s_mod := resolve_schema_alias(ctx, "model")
	base_spec := build_struct_spec_from_decl(ctx, sv)

	// Extract variants list from invoke_args_src (e.g. `#schema.model(variants: ["select", "create"])`)
	variants := make([dynamic]string, ctx.arena)
	inner := extract_paren_inner(ctx.invoke_args_src)
	extract_string_list(ctx, inner, &variants)
	if len(variants) == 0 {
		append(&variants, "select", "create", "patch", "public")
	}

	// Check secret-in-public compile-time error right away
	for f in base_spec.fields {
		fa := f.attrs
		if has_secret_in_public_violation(&fa, f.is_secret) {
			sp := fa.only_span if (fa.only_span.start != 0 || fa.only_span.end != 0) else ctx.call_span
			m.emit_error(
				ctx,
				"schema/secret-in-public",
				sp,
				"secret field cannot be included in public/json view without #schema.allowPublicSecret",
			)
		}
	}

	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, 8192)

	// Generate base struct codec unless #derive(schema.Codec) is also present
	if !struct_already_derives_codec(ctx, sv) {
		emit_struct_codec(ctx, &cb, &base_spec, s_mod)
	}

	// Deduplicate requested variants while preserving order
	seen_vars := make([dynamic]string, ctx.arena)
	for v in variants {
		dup := false
		for sv_name in seen_vars {
			if sv_name == v {
				dup = true
				break
			}
		}
		if dup {
			continue
		}
		append(&seen_vars, v)

		suffix, pol, is_partial, vok := variant_suffix_and_policy(v)
		if !vok {
			m.emit_error(
				ctx,
				"schema/unknown-variant",
				ctx.call_span,
				strings.concatenate({"unknown schema.model variant '", v, "'"}, ctx.arena),
			)
			continue
		}

		v_struct_name := strings.concatenate({sv.name, suffix}, ctx.arena)
		v_fields := make([dynamic]Struct_Field_Spec, ctx.arena)

		m.cb_line(&cb, GENERATED_MARKER)
		if sv.is_exported {
			m.cb_str(&cb, "export ")
		}
		m.cb_str(&cb, "struct ")
		m.cb_line(&cb, v_struct_name)

		for f in base_spec.fields {
			if !should_include_field_in_variant(f, v) {
				continue
			}
			vf := f
			if is_partial {
				if vf.type_expr != nil && vf.type_expr.kind == .Option && vf.type_expr.inner != nil {
					inner_te := vf.type_expr.inner
					wrapped_src := strings.concatenate({s_mod, ".Patch<", inner_te.raw_src, ">"}, ctx.arena)
					patch_te := new(Type_Expr, ctx.arena)
					patch_te.kind = .Patch
					patch_te.name = strings.concatenate({s_mod, ".Patch"}, ctx.arena)
					patch_te.raw_src = wrapped_src
					patch_te.inner = inner_te
					vf.type_expr = patch_te
					vf.default_src = strings.concatenate({s_mod, ".Patch.Unchanged"}, ctx.arena)
					vf.reject_null_on_opt = false
					vf.omit_none_on_encode = false
				} else if vf.type_expr != nil && vf.type_expr.kind == .Patch {
					vf.default_src = strings.concatenate({s_mod, ".Patch.Unchanged"}, ctx.arena)
					vf.reject_null_on_opt = false
					vf.omit_none_on_encode = false
				} else {
					wrapped_src := strings.concatenate({"Option<", vf.type_expr.raw_src, ">"}, ctx.arena)
					opt_te := new(Type_Expr, ctx.arena)
					opt_te.kind = .Option
					opt_te.name = "Option"
					opt_te.raw_src = wrapped_src
					opt_te.inner = vf.type_expr
					vf.type_expr = opt_te
					vf.default_src = "None"
					vf.reject_null_on_opt = true
					vf.omit_none_on_encode = true
				}
			}
			append(&v_fields, vf)

			fa := vf.attrs
			emit_preserved_field_attrs(&cb, &fa, s_mod)
			m.cb_str(&cb, "    ")
			m.cb_str(&cb, vf.name)
			m.cb_str(&cb, ": ")
			m.cb_str(&cb, vf.type_expr.raw_src)
			if len(vf.default_src) > 0 {
				m.cb_str(&cb, " = ")
				m.cb_str(&cb, vf.default_src)
			}
			m.cb_byte(&cb, '\n')
		}
		m.cb_line(&cb, "end\n")

		v_spec := Struct_Spec{
			name           = v_struct_name,
			is_exported    = sv.is_exported,
			default_policy = pol,
			has_version    = base_spec.has_version,
			version        = base_spec.version,
			fields         = v_fields[:],
		}
		emit_struct_codec(ctx, &cb, &v_spec, s_mod)

		// Generate conversion helper Base.to<Suffix>(self) -> <Base><Suffix> for non-partial projections
		if !is_partial {
			if sv.is_exported {
				m.cb_str(&cb, "export ")
			}
			m.cb_str(&cb, "fn ")
			m.cb_str(&cb, sv.name)
			m.cb_str(&cb, ".to")
			m.cb_str(&cb, suffix)
			m.cb_str(&cb, "(self: ")
			m.cb_str(&cb, sv.name)
			m.cb_str(&cb, ") -> ")
			m.cb_line(&cb, v_struct_name)
			m.cb_line(&cb, "    _ = self")
			m.cb_str(&cb, "    ")
			m.cb_str(&cb, v_struct_name)
			m.cb_line(&cb, " {")
			for vf in v_fields {
				m.cb_str(&cb, "        ")
				m.cb_str(&cb, vf.name)
				m.cb_str(&cb, ": self.")
				m.cb_str(&cb, vf.name)
				m.cb_line(&cb, ",")
			}
			m.cb_line(&cb, "    }")
			m.cb_line(&cb, "end\n")
		}
	}

	m.append_decl(ctx, m.cb_string(&cb))
}
