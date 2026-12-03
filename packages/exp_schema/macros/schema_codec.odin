package schema_macros

import "core:strings"
import m "exp_sdk:exp_macro"

Struct_Field_Spec :: struct {
	name:                string,
	wire_name:           string,
	type_expr:           ^Type_Expr,
	default_src:         string,
	attrs:               Schema_Attrs,
	is_secret:           bool,
	is_preserve:         bool,
	reject_null_on_opt:  bool,
	omit_none_on_encode: bool,
}

Struct_Spec :: struct {
	name:           string,
	is_exported:    bool,
	default_policy: Encode_Policy,
	has_version:    bool,
	version:        i64,
	refinements:    []Refine_Spec,
	migrations:     []Migrate_Spec,
	fields:         []Struct_Field_Spec,
}

policy_method_name :: proc(pol: Encode_Policy) -> string {
	switch pol {
	case .Public:   return "encodePublicJson"
	case .Private:  return "encodePrivateJson"
	case .Database: return "encodeDbJson"
	case .Wire:     return "encodeWireJson"
	}
	return "encodePublicJson"
}

policy_secret_expose :: proc(pol: Encode_Policy) -> string {
	switch pol {
	case .Public:   return "exposePrivate"
	case .Private:  return "exposePrivate"
	case .Database: return "exposeForDb"
	case .Wire:     return "exposeForWire"
	}
	return "exposePrivate"
}

expected_type_name :: proc(te: ^Type_Expr) -> string {
	if te == nil {
		return "value"
	}
	eff := unwrap_option_and_secret(te)
	if eff == nil {
		return "value"
	}
	switch eff.kind {
	case .String:  return "string"
	case .Int:     return "integer"
	case .Float:   return "number"
	case .Bool:    return "boolean"
	case .Unit:    return "null"
	case .List:    return "array"
	case .Map:     return "object"
	case .JsonVal: return "value"
	case .Named:   return eff.name if len(eff.name) > 0 else "value"
	case .Option, .Patch, .Secret: return "value"
	}
	return "value"
}

type_may_depend_on_policy :: proc(te: ^Type_Expr) -> bool {
	if te == nil {
		return true
	}
	switch te.kind {
	case .String, .Int, .Float, .Bool, .Unit, .JsonVal:
		return false
	case .Secret, .Named:
		return true
	case .Option, .Patch, .List, .Map:
		return type_may_depend_on_policy(te.inner)
	}
	return true
}

struct_policies_differ :: proc(spec: ^Struct_Spec) -> bool {
	for f in spec.fields {
		if f.is_secret || type_may_depend_on_policy(f.type_expr) {
			return true
		}
	}
	return false
}

// Emit an expression encoding `expr_src` of type `te` under `pol`
emit_encode_expr :: proc(cb: ^m.Code_Builder, te: ^Type_Expr, expr_src: string, s_mod: string, pol: Encode_Policy, depth := 0) {
	is_js := m.target_emit_js(cb.ctx)
	if te == nil {
		m.cb_str(cb, "(")
		m.cb_str(cb, expr_src)
		m.cb_str(cb, ").")
		m.cb_str(cb, policy_method_name(pol))
		m.cb_str(cb, "()")
		return
	}
	switch te.kind {
	case .String:
		m.cb_str(cb, s_mod)
		if is_js {
			m.cb_str(cb, ".jsEncodeStr(")
		} else {
			m.cb_str(cb, ".encodeStr(")
		}
		m.cb_str(cb, expr_src)
		m.cb_str(cb, ")")
	case .Int:
		m.cb_str(cb, "show(")
		m.cb_str(cb, expr_src)
		m.cb_str(cb, ")")
	case .Float:
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".encodeFloat(")
		m.cb_str(cb, expr_src)
		m.cb_str(cb, ")")
	case .Bool:
		m.cb_str(cb, "(if ")
		m.cb_str(cb, expr_src)
		m.cb_str(cb, " then \"true\" else \"false\" end)")
	case .Unit:
		m.cb_str(cb, "\"null\"")
	case .JsonVal:
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".encodeJsonVal(")
		m.cb_str(cb, expr_src)
		m.cb_str(cb, ")")
	case .Secret:
		unwrapped := strings.concatenate({"(", expr_src, ").", policy_secret_expose(pol), "()"}, cb.ctx.arena)
		emit_encode_expr(cb, te.inner, unwrapped, s_mod, pol, depth + 1)
	case .Option:
		var_n := depth_var(cb.ctx, "ev", depth)
		m.cb_str(cb, "(match ")
		m.cb_str(cb, expr_src)
		m.cb_str(cb, " with\n        None then \"null\"\n        Some(")
		m.cb_str(cb, var_n)
		m.cb_str(cb, ") then ")
		emit_encode_expr(cb, te.inner, var_n, s_mod, pol, depth + 1)
		m.cb_str(cb, "\n    end)")
	case .Patch:
		var_n := depth_var(cb.ctx, "pv", depth)
		m.cb_str(cb, "(match ")
		m.cb_str(cb, expr_src)
		m.cb_str(cb, " with\n        ")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".Patch.Set(")
		m.cb_str(cb, var_n)
		m.cb_str(cb, ") then ")
		emit_encode_expr(cb, te.inner, var_n, s_mod, pol, depth + 1)
		m.cb_str(cb, "\n        _ then \"null\"\n    end)")
	case .List:
		var_n := depth_var(cb.ctx, "el", depth)
		m.cb_str(cb, s_mod)
		if is_js {
			m.cb_str(cb, ".jsEncodeList(")
		} else {
			m.cb_str(cb, ".encodeList(")
		}
		m.cb_str(cb, expr_src)
		m.cb_str(cb, ", ")
		m.cb_str(cb, var_n)
		m.cb_str(cb, " => ")
		emit_encode_expr(cb, te.inner, var_n, s_mod, pol, depth + 1)
		m.cb_str(cb, ")")
	case .Map:
		var_n := depth_var(cb.ctx, "mv", depth)
		m.cb_str(cb, s_mod)
		if is_js {
			m.cb_str(cb, ".jsEncodeMap(")
		} else {
			m.cb_str(cb, ".encodeMap(")
		}
		m.cb_str(cb, expr_src)
		m.cb_str(cb, ", ")
		m.cb_str(cb, var_n)
		m.cb_str(cb, " => ")
		emit_encode_expr(cb, te.inner, var_n, s_mod, pol, depth + 1)
		m.cb_str(cb, ")")
	case .Named:
		if is_js && type_is_instant(te) {
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".jsEncodeStr((")
			m.cb_str(cb, expr_src)
			m.cb_str(cb, ").value())")
		} else {
			m.cb_str(cb, "(")
			m.cb_str(cb, expr_src)
			m.cb_str(cb, ").")
			m.cb_str(cb, policy_method_name(pol))
			m.cb_str(cb, "()")
		}
	}
}

@(private = "file")
depth_var :: proc(ctx: ^m.Context, prefix: string, depth: int) -> string {
	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, 16)
	m.cb_str(&cb, prefix)
	m.cb_i64(&cb, i64(depth))
	return m.cb_string(&cb)
}

// Emit an expression decoding `raw_expr` at `path_expr` with `opts_expr` to type `te`
emit_decode_expr :: proc(
	cb: ^m.Code_Builder,
	te: ^Type_Expr,
	raw_expr: string,
	path_expr: string,
	opts_expr: string,
	s_mod: string,
	depth := 0,
) {
	if te == nil {
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".decodeJsonVal(")
		m.cb_str(cb, raw_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, path_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, opts_expr)
		m.cb_str(cb, ")")
		return
	}
	switch te.kind {
	case .String:
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".decodeStr(")
		m.cb_str(cb, raw_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, path_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, opts_expr)
		m.cb_str(cb, ")")
	case .Int:
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".decodeInt(")
		m.cb_str(cb, raw_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, path_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, opts_expr)
		m.cb_str(cb, ")")
	case .Float:
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".decodeFloat(")
		m.cb_str(cb, raw_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, path_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, opts_expr)
		m.cb_str(cb, ")")
	case .Bool:
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".decodeBool(")
		m.cb_str(cb, raw_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, path_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, opts_expr)
		m.cb_str(cb, ")")
	case .Unit:
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".decodeUnit(")
		m.cb_str(cb, raw_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, path_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, opts_expr)
		m.cb_str(cb, ")")
	case .JsonVal:
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".decodeJsonVal(")
		m.cb_str(cb, raw_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, path_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, opts_expr)
		m.cb_str(cb, ")")
	case .Secret:
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".Secret.wrap(")
		emit_decode_expr(cb, te.inner, raw_expr, path_expr, opts_expr, s_mod, depth + 1)
		m.cb_str(cb, ")")
	case .Option:
		vr := depth_var(cb.ctx, "dr", depth)
		vp := depth_var(cb.ctx, "dp", depth)
		vo := depth_var(cb.ctx, "dopt", depth)
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".decodeOption(")
		m.cb_str(cb, raw_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, path_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, opts_expr)
		m.cb_str(cb, ", (")
		m.cb_str(cb, vr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, vp)
		m.cb_str(cb, ", ")
		m.cb_str(cb, vo)
		m.cb_str(cb, ") => ")
		emit_decode_expr(cb, te.inner, vr, vp, vo, s_mod, depth + 1)
		m.cb_str(cb, ")")
	case .Patch:
		m.cb_str(cb, "(if ")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".isNullVal(")
		m.cb_str(cb, raw_expr)
		m.cb_str(cb, ") then ")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".Patch.Clear else ")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".Patch.Set(")
		emit_decode_expr(cb, te.inner, raw_expr, path_expr, opts_expr, s_mod, depth + 1)
		m.cb_str(cb, ") end)")
	case .List:
		vr := depth_var(cb.ctx, "dr", depth)
		vp := depth_var(cb.ctx, "dp", depth)
		vo := depth_var(cb.ctx, "dopt", depth)
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".decodeList(")
		m.cb_str(cb, raw_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, path_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, opts_expr)
		m.cb_str(cb, ", (")
		m.cb_str(cb, vr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, vp)
		m.cb_str(cb, ", ")
		m.cb_str(cb, vo)
		m.cb_str(cb, ") => ")
		emit_decode_expr(cb, te.inner, vr, vp, vo, s_mod, depth + 1)
		m.cb_str(cb, ")")
	case .Map:
		vr := depth_var(cb.ctx, "dr", depth)
		vp := depth_var(cb.ctx, "dp", depth)
		vo := depth_var(cb.ctx, "dopt", depth)
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".decodeMap(")
		m.cb_str(cb, raw_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, path_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, opts_expr)
		m.cb_str(cb, ", (")
		m.cb_str(cb, vr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, vp)
		m.cb_str(cb, ", ")
		m.cb_str(cb, vo)
		m.cb_str(cb, ") => ")
		emit_decode_expr(cb, te.inner, vr, vp, vo, s_mod, depth + 1)
		m.cb_str(cb, ")")
	case .Named:
		m.cb_str(cb, te.name)
		m.cb_str(cb, ".decodeAt(")
		m.cb_str(cb, raw_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, path_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, opts_expr)
		m.cb_str(cb, ")")
	}
}

@(private = "file")
classify_fast_prim :: proc(te: ^Type_Expr) -> (kind: Type_Expr_Kind, is_secret: bool, inner_te: ^Type_Expr, ok: bool) {
	if te == nil {
		return .JsonVal, false, nil, true
	}
	if te.kind == .Secret && te.inner != nil {
		k, sec, it, ok2 := classify_fast_prim(te.inner)
		if ok2 && !sec {
			return k, true, it, true
		}
		return .Named, false, nil, false
	}
	switch te.kind {
	case .String, .Int, .Float, .Bool, .Unit, .JsonVal:
		return te.kind, false, te, true
	case .Option, .Patch, .List, .Map, .Secret, .Named:
		return .Named, false, nil, false
	}
	return .Named, false, nil, false
}

@(private = "file")
count_refinements :: proc(te: ^Type_Expr, sa: ^Schema_Attrs) -> int {
	eff_te := te
	if eff_te != nil && eff_te.kind == .Secret {
		eff_te = eff_te.inner
	}
	cnt := len(sa.refinements)
	if eff_te == nil {
		return cnt
	}
	if eff_te.kind == .String {
		if sa.non_empty { cnt += 1 }
		if sa.has_min_len { cnt += 1 }
		if sa.has_max_len { cnt += 1 }
		if sa.has_pattern { cnt += 1 }
		if sa.is_email { cnt += 1 }
		if sa.is_uuid_v4 { cnt += 1 }
	} else if eff_te.kind == .List || eff_te.kind == .Map {
		if sa.non_empty { cnt += 1 }
		if sa.has_min_len { cnt += 1 }
		if sa.has_max_len { cnt += 1 }
	} else if eff_te.kind == .Int || eff_te.kind == .Float {
		if sa.has_min { cnt += 1 }
		if sa.has_max { cnt += 1 }
	}
	return cnt
}

refine_err_msg :: proc(ctx: ^m.Context, rf: Refine_Spec) -> string {
	if len(rf.message) > 0 {
		return rf.message
	}
	return strings.concatenate({"failed refinement '", rf.fn_name, "'"}, ctx.arena)
}

@(private = "file")
emit_single_refinement_fail :: proc(
	cb: ^m.Code_Builder,
	indent: string,
	te: ^Type_Expr,
	sa: ^Schema_Attrs,
	val_expr: string,
	path_expr: string,
	s_mod: string,
	hoisted_re_var := "",
) {
	is_js := m.target_emit_js(cb.ctx)
	check_val := val_expr
	eff_te := te
	if eff_te != nil && eff_te.kind == .Secret {
		check_val = strings.concatenate({"(", val_expr, ").exposePrivate()"}, cb.ctx.arena)
		eff_te = eff_te.inner
	}
	if len(sa.refinements) == 1 && (eff_te == nil || count_refinements(eff_te, sa) == 1) {
		rf := sa.refinements[0]
		m.cb_str(cb, indent)
		m.cb_str(cb, "if not ")
		m.cb_str(cb, rf.fn_name)
		m.cb_byte(cb, '(')
		m.cb_str(cb, check_val)
		m.cb_line(cb, ") then")
		m.cb_str(cb, indent)
		m.cb_str(cb, "    ")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".raiseError(")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".SchemaError.Refinement(")
		m.cb_str(cb, path_expr)
		m.cb_str(cb, ", \"refine\", ")
		m.cb_quoted(cb, refine_err_msg(cb.ctx, rf))
		m.cb_line(cb, "))")
		m.cb_str(cb, indent)
		m.cb_line(cb, "end")
		return
	}
	if eff_te == nil {
		return
	}
	if eff_te.kind == .String {
		if sa.non_empty {
			m.cb_str(cb, indent)
			m.cb_str(cb, "if ")
			m.cb_str(cb, check_val)
			m.cb_line(cb, ".trim().isEmpty() then")
			m.cb_str(cb, indent)
			m.cb_str(cb, "    ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".raiseError(")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".SchemaError.Refinement(")
			m.cb_str(cb, path_expr)
			m.cb_line(cb, ", \"nonEmpty\", \"must not be empty\"))")
			m.cb_str(cb, indent)
			m.cb_line(cb, "end")
		} else if sa.has_min_len {
			m.cb_str(cb, indent)
			m.cb_str(cb, "if ")
			m.cb_str(cb, check_val)
			m.cb_str(cb, ".lenChars() < ")
			m.cb_i64(cb, sa.min_len)
			m.cb_line(cb, " then")
			m.cb_str(cb, indent)
			m.cb_str(cb, "    ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".raiseError(")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".SchemaError.Refinement(")
			m.cb_str(cb, path_expr)
			m.cb_str(cb, ", \"minLen\", \"must be at least ")
			m.cb_i64(cb, sa.min_len)
			m.cb_line(cb, " characters\"))")
			m.cb_str(cb, indent)
			m.cb_line(cb, "end")
		} else if sa.has_max_len {
			m.cb_str(cb, indent)
			m.cb_str(cb, "if ")
			m.cb_str(cb, check_val)
			m.cb_str(cb, ".lenChars() > ")
			m.cb_i64(cb, sa.max_len)
			m.cb_line(cb, " then")
			m.cb_str(cb, indent)
			m.cb_str(cb, "    ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".raiseError(")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".SchemaError.Refinement(")
			m.cb_str(cb, path_expr)
			m.cb_str(cb, ", \"maxLen\", \"must be at most ")
			m.cb_i64(cb, sa.max_len)
			m.cb_line(cb, " characters\"))")
			m.cb_str(cb, indent)
			m.cb_line(cb, "end")
		} else if sa.has_pattern {
			m.cb_str(cb, indent)
			m.cb_str(cb, "if not ")
			if is_js && len(hoisted_re_var) > 0 {
				m.cb_str(cb, hoisted_re_var)
				m.cb_str(cb, ".test(")
				m.cb_str(cb, check_val)
				m.cb_line(cb, ") then")
			} else {
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".regexMatch(")
				m.cb_quoted(cb, sa.pattern)
				m.cb_str(cb, ", ")
				m.cb_str(cb, check_val)
				m.cb_line(cb, ") then")
			}
			m.cb_str(cb, indent)
			m.cb_str(cb, "    ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".raiseError(")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".SchemaError.Refinement(")
			m.cb_str(cb, path_expr)
			m.cb_str(cb, ", \"pattern\", ")
			m.cb_quoted(cb, strings.concatenate({"does not match required pattern '", sa.pattern, "'"}, cb.ctx.arena))
			m.cb_line(cb, "))")
			m.cb_str(cb, indent)
			m.cb_line(cb, "end")
		} else if sa.is_email {
			m.cb_str(cb, indent)
			m.cb_str(cb, "if not ")
			m.cb_str(cb, s_mod)
			if is_js {
				m.cb_str(cb, ".jsIsValidEmail(")
			} else {
				m.cb_str(cb, ".isValidEmail(")
			}
			m.cb_str(cb, check_val)
			m.cb_line(cb, ") then")
			m.cb_str(cb, indent)
			m.cb_str(cb, "    ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".raiseError(")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".SchemaError.Refinement(")
			m.cb_str(cb, path_expr)
			m.cb_line(cb, ", \"email\", \"must be a valid email address\"))")
			m.cb_str(cb, indent)
			m.cb_line(cb, "end")
		} else if sa.is_uuid_v4 {
			m.cb_str(cb, indent)
			m.cb_str(cb, "if not ")
			m.cb_str(cb, s_mod)
			if is_js {
				m.cb_str(cb, ".jsIsValidUuidV4(")
			} else {
				m.cb_str(cb, ".isValidUuidV4(")
			}
			m.cb_str(cb, check_val)
			m.cb_line(cb, ") then")
			m.cb_str(cb, indent)
			m.cb_str(cb, "    ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".raiseError(")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".SchemaError.Refinement(")
			m.cb_str(cb, path_expr)
			m.cb_line(cb, ", \"uuidV4\", \"must be a valid UUID v4\"))")
			m.cb_str(cb, indent)
			m.cb_line(cb, "end")
		}
	} else if eff_te.kind == .List || eff_te.kind == .Map {
		unit_word := "items" if eff_te.kind == .List else "entries"
		if sa.non_empty {
			m.cb_str(cb, indent)
			m.cb_str(cb, "if ")
			m.cb_str(cb, check_val)
			m.cb_line(cb, ".isEmpty() then")
			m.cb_str(cb, indent)
			m.cb_str(cb, "    ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".raiseError(")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".SchemaError.Refinement(")
			m.cb_str(cb, path_expr)
			m.cb_line(cb, ", \"nonEmpty\", \"must not be empty\"))")
			m.cb_str(cb, indent)
			m.cb_line(cb, "end")
		} else if sa.has_min_len {
			m.cb_str(cb, indent)
			m.cb_str(cb, "if ")
			m.cb_str(cb, check_val)
			m.cb_str(cb, ".len() < ")
			m.cb_i64(cb, sa.min_len)
			m.cb_line(cb, " then")
			m.cb_str(cb, indent)
			m.cb_str(cb, "    ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".raiseError(")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".SchemaError.Refinement(")
			m.cb_str(cb, path_expr)
			m.cb_str(cb, ", \"minLen\", \"must have at least ")
			m.cb_i64(cb, sa.min_len)
			m.cb_byte(cb, ' ')
			m.cb_str(cb, unit_word)
			m.cb_line(cb, "\"))")
			m.cb_str(cb, indent)
			m.cb_line(cb, "end")
		} else if sa.has_max_len {
			m.cb_str(cb, indent)
			m.cb_str(cb, "if ")
			m.cb_str(cb, check_val)
			m.cb_str(cb, ".len() > ")
			m.cb_i64(cb, sa.max_len)
			m.cb_line(cb, " then")
			m.cb_str(cb, indent)
			m.cb_str(cb, "    ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".raiseError(")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".SchemaError.Refinement(")
			m.cb_str(cb, path_expr)
			m.cb_str(cb, ", \"maxLen\", \"must have at most ")
			m.cb_i64(cb, sa.max_len)
			m.cb_byte(cb, ' ')
			m.cb_str(cb, unit_word)
			m.cb_line(cb, "\"))")
			m.cb_str(cb, indent)
			m.cb_line(cb, "end")
		}
	} else if eff_te.kind == .Int {
		if sa.has_min {
			m.cb_str(cb, indent)
			m.cb_str(cb, "if ")
			m.cb_str(cb, check_val)
			m.cb_str(cb, " < ")
			m.cb_i64(cb, sa.min_int)
			m.cb_line(cb, " then")
			m.cb_str(cb, indent)
			m.cb_str(cb, "    ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".raiseError(")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".SchemaError.Refinement(")
			m.cb_str(cb, path_expr)
			m.cb_str(cb, ", \"min\", \"must be >= ")
			m.cb_i64(cb, sa.min_int)
			m.cb_line(cb, "\"))")
			m.cb_str(cb, indent)
			m.cb_line(cb, "end")
		} else if sa.has_max {
			m.cb_str(cb, indent)
			m.cb_str(cb, "if ")
			m.cb_str(cb, check_val)
			m.cb_str(cb, " > ")
			m.cb_i64(cb, sa.max_int)
			m.cb_line(cb, " then")
			m.cb_str(cb, indent)
			m.cb_str(cb, "    ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".raiseError(")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".SchemaError.Refinement(")
			m.cb_str(cb, path_expr)
			m.cb_str(cb, ", \"max\", \"must be <= ")
			m.cb_i64(cb, sa.max_int)
			m.cb_line(cb, "\"))")
			m.cb_str(cb, indent)
			m.cb_line(cb, "end")
		}
	} else if eff_te.kind == .Float {
		if sa.has_min {
			m.cb_str(cb, indent)
			m.cb_str(cb, "if ")
			m.cb_str(cb, check_val)
			m.cb_str(cb, " < ")
			cb_f64(cb, sa.min_float)
			m.cb_line(cb, " then")
			m.cb_str(cb, indent)
			m.cb_str(cb, "    ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".raiseError(")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".SchemaError.Refinement(")
			m.cb_str(cb, path_expr)
			m.cb_str(cb, ", \"min\", \"must be >= ")
			cb_f64(cb, sa.min_float)
			m.cb_line(cb, "\"))")
			m.cb_str(cb, indent)
			m.cb_line(cb, "end")
		} else if sa.has_max {
			m.cb_str(cb, indent)
			m.cb_str(cb, "if ")
			m.cb_str(cb, check_val)
			m.cb_str(cb, " > ")
			cb_f64(cb, sa.max_float)
			m.cb_line(cb, " then")
			m.cb_str(cb, indent)
			m.cb_str(cb, "    ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".raiseError(")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".SchemaError.Refinement(")
			m.cb_str(cb, path_expr)
			m.cb_str(cb, ", \"max\", \"must be <= ")
			cb_f64(cb, sa.max_float)
			m.cb_line(cb, "\"))")
			m.cb_str(cb, indent)
			m.cb_line(cb, "end")
		}
	}
}

// Emit inline refinement checks on `val_expr` (unwrapping Secret<T> if needed, NEVER interpolating secret values)
emit_refinement_checks :: proc(
	cb: ^m.Code_Builder,
	indent: string,
	errs_var: string,
	te: ^Type_Expr,
	sa: ^Schema_Attrs,
	val_expr: string,
	path_expr: string,
	s_mod: string,
	hoisted_re_var := "",
) {
	is_js := m.target_emit_js(cb.ctx)
	check_val := val_expr
	eff_te := te
	if eff_te != nil && eff_te.kind == .Secret {
		check_val = strings.concatenate({"(", val_expr, ").exposePrivate()"}, cb.ctx.arena)
		eff_te = eff_te.inner
	}
	if eff_te != nil && eff_te.kind == .String {
		if sa.non_empty || sa.has_min_len || sa.has_max_len {
			m.cb_str(cb, indent)
			m.cb_str(cb, errs_var)
			m.cb_str(cb, " = ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".checkStrLen(")
			m.cb_str(cb, errs_var)
			m.cb_str(cb, ", ")
			m.cb_str(cb, path_expr)
			m.cb_str(cb, ", ")
			m.cb_str(cb, check_val)
			m.cb_str(cb, ", ")
			m.cb_str(cb, "true" if sa.non_empty else "false")
			m.cb_str(cb, ", ")
			m.cb_i64(cb, sa.min_len if sa.has_min_len else -1)
			m.cb_str(cb, ", ")
			m.cb_i64(cb, sa.max_len if sa.has_max_len else -1)
			m.cb_line(cb, ")")
		}
		if sa.has_pattern {
			m.cb_str(cb, indent)
			m.cb_str(cb, "if not ")
			if is_js && len(hoisted_re_var) > 0 {
				m.cb_str(cb, hoisted_re_var)
				m.cb_str(cb, ".test(")
				m.cb_str(cb, check_val)
				m.cb_line(cb, ") then")
			} else {
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".regexMatch(")
				m.cb_quoted(cb, sa.pattern)
				m.cb_str(cb, ", ")
				m.cb_str(cb, check_val)
				m.cb_line(cb, ") then")
			}
			m.cb_str(cb, indent)
			m.cb_str(cb, "    ")
			m.cb_str(cb, errs_var)
			m.cb_str(cb, " = ")
			m.cb_str(cb, errs_var)
			m.cb_str(cb, ".push(")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".SchemaError.Refinement(")
			m.cb_str(cb, path_expr)
			m.cb_str(cb, ", \"pattern\", ")
			m.cb_quoted(cb, strings.concatenate({"does not match required pattern '", sa.pattern, "'"}, cb.ctx.arena))
			m.cb_line(cb, "))")
			m.cb_str(cb, indent)
			m.cb_line(cb, "end")
		}
		if sa.is_email {
			m.cb_str(cb, indent)
			m.cb_str(cb, "if not ")
			m.cb_str(cb, s_mod)
			if is_js {
				m.cb_str(cb, ".jsIsValidEmail(")
			} else {
				m.cb_str(cb, ".isValidEmail(")
			}
			m.cb_str(cb, check_val)
			m.cb_line(cb, ") then")
			m.cb_str(cb, indent)
			m.cb_str(cb, "    ")
			m.cb_str(cb, errs_var)
			m.cb_str(cb, " = ")
			m.cb_str(cb, errs_var)
			m.cb_str(cb, ".push(")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".SchemaError.Refinement(")
			m.cb_str(cb, path_expr)
			m.cb_line(cb, ", \"email\", \"must be a valid email address\"))")
			m.cb_str(cb, indent)
			m.cb_line(cb, "end")
		}
		if sa.is_uuid_v4 {
			m.cb_str(cb, indent)
			m.cb_str(cb, "if not ")
			m.cb_str(cb, s_mod)
			if is_js {
				m.cb_str(cb, ".jsIsValidUuidV4(")
			} else {
				m.cb_str(cb, ".isValidUuidV4(")
			}
			m.cb_str(cb, check_val)
			m.cb_line(cb, ") then")
			m.cb_str(cb, indent)
			m.cb_str(cb, "    ")
			m.cb_str(cb, errs_var)
			m.cb_str(cb, " = ")
			m.cb_str(cb, errs_var)
			m.cb_str(cb, ".push(")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".SchemaError.Refinement(")
			m.cb_str(cb, path_expr)
			m.cb_line(cb, ", \"uuidV4\", \"must be a valid UUID v4\"))")
			m.cb_str(cb, indent)
			m.cb_line(cb, "end")
		}
	} else if eff_te != nil && (eff_te.kind == .List || eff_te.kind == .Map) {
		if sa.non_empty || sa.has_min_len || sa.has_max_len {
			m.cb_str(cb, indent)
			m.cb_str(cb, errs_var)
			m.cb_str(cb, " = ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".checkCollLen(")
			m.cb_str(cb, errs_var)
			m.cb_str(cb, ", ")
			m.cb_str(cb, path_expr)
			m.cb_str(cb, ", ")
			m.cb_str(cb, check_val)
			m.cb_str(cb, ".len(), ")
			m.cb_str(cb, "true" if sa.non_empty else "false")
			m.cb_str(cb, ", ")
			m.cb_i64(cb, sa.min_len if sa.has_min_len else -1)
			m.cb_str(cb, ", ")
			m.cb_i64(cb, sa.max_len if sa.has_max_len else -1)
			m.cb_line(cb, ")")
		}
	} else if eff_te != nil && eff_te.kind == .Int {
		if sa.has_min || sa.has_max {
			m.cb_str(cb, indent)
			m.cb_str(cb, errs_var)
			m.cb_str(cb, " = ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".checkIntRange(")
			m.cb_str(cb, errs_var)
			m.cb_str(cb, ", ")
			m.cb_str(cb, path_expr)
			m.cb_str(cb, ", ")
			m.cb_str(cb, check_val)
			m.cb_str(cb, ", ")
			m.cb_str(cb, "true" if sa.has_min else "false")
			m.cb_str(cb, ", ")
			m.cb_i64(cb, sa.min_int if sa.has_min else 0)
			m.cb_str(cb, ", ")
			m.cb_str(cb, "true" if sa.has_max else "false")
			m.cb_str(cb, ", ")
			m.cb_i64(cb, sa.max_int if sa.has_max else 0)
			m.cb_line(cb, ")")
		}
	} else if eff_te != nil && eff_te.kind == .Float {
		if sa.has_min || sa.has_max {
			m.cb_str(cb, indent)
			m.cb_str(cb, errs_var)
			m.cb_str(cb, " = ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".checkFloatRange(")
			m.cb_str(cb, errs_var)
			m.cb_str(cb, ", ")
			m.cb_str(cb, path_expr)
			m.cb_str(cb, ", ")
			m.cb_str(cb, check_val)
			m.cb_str(cb, ", ")
			m.cb_str(cb, "true" if sa.has_min else "false")
			m.cb_str(cb, ", ")
			cb_f64(cb, sa.min_float if sa.has_min else 0.0)
			m.cb_str(cb, ", ")
			m.cb_str(cb, "true" if sa.has_max else "false")
			m.cb_str(cb, ", ")
			cb_f64(cb, sa.max_float if sa.has_max else 0.0)
			m.cb_line(cb, ")")
		}
	}
	for rf in sa.refinements {
		m.cb_str(cb, indent)
		m.cb_str(cb, "if not ")
		m.cb_str(cb, rf.fn_name)
		m.cb_byte(cb, '(')
		m.cb_str(cb, check_val)
		m.cb_line(cb, ") then")
		m.cb_str(cb, indent)
		m.cb_str(cb, "    ")
		m.cb_str(cb, errs_var)
		m.cb_str(cb, " = ")
		m.cb_str(cb, errs_var)
		m.cb_str(cb, ".push(")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".SchemaError.Refinement(")
		m.cb_str(cb, path_expr)
		m.cb_str(cb, ", \"refine\", ")
		m.cb_quoted(cb, refine_err_msg(cb.ctx, rf))
		m.cb_line(cb, "))")
		m.cb_str(cb, indent)
		m.cb_line(cb, "end")
	}
}

@(private = "file")
emit_fast_prim_decode :: proc(
	cb: ^m.Code_Builder,
	indent: string,
	kind: Type_Expr_Kind,
	is_secret: bool,
	inner_te: ^Type_Expr,
	sa: ^Schema_Attrs,
	raw_var: string,
	val_var: string,
	target_var: string,
	path_expr: string,
	s_mod: string,
	already_non_null: bool,
	is_patch_target := false,
	hoisted_re_var := "",
) {
	wrap_prefix := strings.concatenate({s_mod, ".Patch.Set("}, cb.ctx.arena) if is_patch_target else "Some("
	if kind == .JsonVal {
		m.cb_str(cb, indent)
		m.cb_str(cb, target_var)
		if is_secret {
			m.cb_str(cb, " = ")
			m.cb_str(cb, wrap_prefix)
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".Secret.wrap(")
			m.cb_str(cb, raw_var)
			m.cb_line(cb, "))")
		} else {
			m.cb_str(cb, " = ")
			m.cb_str(cb, wrap_prefix)
			m.cb_str(cb, raw_var)
			m.cb_line(cb, ")")
		}
		return
	}
	if kind == .Unit {
		if already_non_null {
			m.cb_str(cb, indent)
			m.cb_str(cb, "errs = errs.push(")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".typeMismatchErr(")
			m.cb_str(cb, raw_var)
			m.cb_str(cb, ", ")
			m.cb_str(cb, path_expr)
			m.cb_line(cb, ", \"null\"))")
		} else {
			m.cb_str(cb, indent)
			m.cb_str(cb, "if ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".isNullVal(")
			m.cb_str(cb, raw_var)
			m.cb_line(cb, ") then")
			m.cb_str(cb, indent)
			m.cb_str(cb, "    ")
			m.cb_str(cb, target_var)
			if is_secret {
				m.cb_str(cb, " = ")
				m.cb_str(cb, wrap_prefix)
				m.cb_str(cb, s_mod)
				m.cb_line(cb, ".Secret.wrap(()))")
			} else {
				m.cb_str(cb, " = ")
				m.cb_str(cb, wrap_prefix)
				m.cb_line(cb, "())")
			}
			m.cb_str(cb, indent)
			m.cb_line(cb, "else")
			m.cb_str(cb, indent)
			m.cb_str(cb, "    errs = errs.push(")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".typeMismatchErr(")
			m.cb_str(cb, raw_var)
			m.cb_str(cb, ", ")
			m.cb_str(cb, path_expr)
			m.cb_line(cb, ", \"null\"))")
			m.cb_str(cb, indent)
			m.cb_line(cb, "end")
		}
		return
	}
	helper_name := "asStr"
	expected_name := "string"
	pass_opts := false
	switch kind {
	case .String:
		helper_name = "asStr"
		expected_name = "string"
	case .Int:
		helper_name = "asInt"
		expected_name = "integer"
		pass_opts = true
	case .Float:
		helper_name = "asFloat"
		expected_name = "number"
		pass_opts = true
	case .Bool:
		helper_name = "asBool"
		expected_name = "boolean"
		pass_opts = true
	case .Unit, .JsonVal, .Option, .Patch, .List, .Map, .Secret, .Named:
		return
	}
	m.cb_str(cb, indent)
	m.cb_str(cb, "match ")
	m.cb_str(cb, s_mod)
	m.cb_byte(cb, '.')
	m.cb_str(cb, helper_name)
	m.cb_byte(cb, '(')
	m.cb_str(cb, raw_var)
	if pass_opts {
		m.cb_str(cb, ", opts")
	}
	m.cb_line(cb, ") with")
	m.cb_str(cb, indent)
	m.cb_str(cb, "    Some(")
	m.cb_str(cb, val_var)
	m.cb_line(cb, ") then")
	inner_indent := strings.concatenate({indent, "        "}, cb.ctx.arena)
	if sa != nil {
		emit_refinement_checks(cb, inner_indent, "errs", inner_te, sa, val_var, path_expr, s_mod, hoisted_re_var)
	}
	m.cb_str(cb, inner_indent)
	m.cb_str(cb, target_var)
	if is_secret {
		m.cb_str(cb, " = ")
		m.cb_str(cb, wrap_prefix)
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".Secret.wrap(")
		m.cb_str(cb, val_var)
		m.cb_line(cb, "))")
	} else {
		m.cb_str(cb, " = ")
		m.cb_str(cb, wrap_prefix)
		m.cb_str(cb, val_var)
		m.cb_line(cb, ")")
	}
	m.cb_str(cb, indent)
	m.cb_str(cb, "    None then errs = errs.push(")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".typeMismatchErr(")
	m.cb_str(cb, raw_var)
	m.cb_str(cb, ", ")
	m.cb_str(cb, path_expr)
	m.cb_str(cb, ", \"")
	m.cb_str(cb, expected_name)
	m.cb_line(cb, "\"))")
	m.cb_str(cb, indent)
	m.cb_line(cb, "end")
}

// Emit JSON Schema 2020-12 expression for type `te` with optional refinements `sa`
emit_json_schema_expr :: proc(
	cb: ^m.Code_Builder,
	te: ^Type_Expr,
	sa: ^Schema_Attrs,
	s_mod: string,
	seen_var: string,
	defs_var: string,
	non_null_opt := false,
) {
	if te == nil {
		m.cb_str(cb, "\"\\{\\}\"")
		return
	}
	if te.kind == .Secret {
		emit_json_schema_expr(cb, te.inner, sa, s_mod, seen_var, defs_var, non_null_opt)
		return
	}
	if te.kind == .Option {
		if non_null_opt {
			emit_json_schema_expr(cb, te.inner, sa, s_mod, seen_var, defs_var, false)
			return
		}
		m.cb_str(cb, "\"\\{\\\"anyOf\\\":[\" ++ ")
		emit_json_schema_expr(cb, te.inner, sa, s_mod, seen_var, defs_var, false)
		m.cb_str(cb, " ++ \",\\{\\\"type\\\":\\\"null\\\"\\}]\\}\"")
		return
	}
	if te.kind == .Patch {
		m.cb_str(cb, "\"\\{\\\"anyOf\\\":[\" ++ ")
		emit_json_schema_expr(cb, te.inner, sa, s_mod, seen_var, defs_var, false)
		m.cb_str(cb, " ++ \",\\{\\\"type\\\":\\\"null\\\"\\}]\\}\"")
		return
	}
	if te.kind == .List {
		m.cb_str(cb, "\"\\{\\\"type\\\":\\\"array\\\",\\\"items\\\":\" ++ ")
		emit_json_schema_expr(cb, te.inner, nil, s_mod, seen_var, defs_var, false)
		m.cb_str(cb, " ++ \"")
		if sa != nil {
			has_eff_min := sa.non_empty || sa.has_min_len
			eff_min := sa.min_len if sa.has_min_len else i64(1)
			if sa.non_empty && eff_min < 1 {
				eff_min = 1
			}
			if has_eff_min {
				m.cb_str(cb, ",\\\"minItems\\\":")
				m.cb_i64(cb, eff_min)
			}
			if sa.has_max_len {
				m.cb_str(cb, ",\\\"maxItems\\\":")
				m.cb_i64(cb, sa.max_len)
			}
		}
		m.cb_str(cb, "\\}\"")
		return
	}
	if te.kind == .Map {
		m.cb_str(cb, "\"\\{\\\"type\\\":\\\"object\\\",\\\"additionalProperties\\\":\" ++ ")
		emit_json_schema_expr(cb, te.inner, nil, s_mod, seen_var, defs_var, false)
		m.cb_str(cb, " ++ \"")
		if sa != nil {
			has_eff_min := sa.non_empty || sa.has_min_len
			eff_min := sa.min_len if sa.has_min_len else i64(1)
			if sa.non_empty && eff_min < 1 {
				eff_min = 1
			}
			if has_eff_min {
				m.cb_str(cb, ",\\\"minProperties\\\":")
				m.cb_i64(cb, eff_min)
			}
			if sa.has_max_len {
				m.cb_str(cb, ",\\\"maxProperties\\\":")
				m.cb_i64(cb, sa.max_len)
			}
		}
		m.cb_str(cb, "\\}\"")
		return
	}
	if te.kind == .String {
		m.cb_str(cb, "\"\\{\\\"type\\\":\\\"string\\\"")
		if sa != nil {
			has_eff_min := sa.non_empty || sa.has_min_len
			eff_min := sa.min_len if sa.has_min_len else i64(1)
			if sa.non_empty && eff_min < 1 {
				eff_min = 1
			}
			if has_eff_min {
				m.cb_str(cb, ",\\\"minLength\\\":")
				m.cb_i64(cb, eff_min)
			}
			if sa.has_max_len {
				m.cb_str(cb, ",\\\"maxLength\\\":")
				m.cb_i64(cb, sa.max_len)
			}
			if sa.is_email {
				m.cb_str(cb, ",\\\"format\\\":\\\"email\\\"")
			}
			if sa.is_uuid_v4 {
				m.cb_str(cb, ",\\\"format\\\":\\\"uuid\\\"")
			}
			if sa.has_pattern {
				m.cb_str(cb, ",\\\"pattern\\\":\" ++ ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".encodeJsonStr(")
				m.cb_quoted(cb, sa.pattern)
				m.cb_str(cb, ") ++ \"")
			}
		}
		m.cb_str(cb, "\\}\"")
		return
	}
	if te.kind == .Int {
		m.cb_str(cb, "\"\\{\\\"type\\\":\\\"integer\\\"")
		if sa != nil {
			if sa.has_min {
				m.cb_str(cb, ",\\\"minimum\\\":")
				m.cb_i64(cb, sa.min_int)
			}
			if sa.has_max {
				m.cb_str(cb, ",\\\"maximum\\\":")
				m.cb_i64(cb, sa.max_int)
			}
		}
		m.cb_str(cb, "\\}\"")
		return
	}
	if te.kind == .Float {
		m.cb_str(cb, "\"\\{\\\"type\\\":\\\"number\\\"")
		if sa != nil {
			if sa.has_min {
				m.cb_str(cb, ",\\\"minimum\\\":")
				cb_f64(cb, sa.min_float)
			}
			if sa.has_max {
				m.cb_str(cb, ",\\\"maximum\\\":")
				cb_f64(cb, sa.max_float)
			}
		}
		m.cb_str(cb, "\\}\"")
		return
	}
	if te.kind == .Bool {
		m.cb_str(cb, "\"\\{\\\"type\\\":\\\"boolean\\\"\\}\"")
		return
	}
	if te.kind == .Unit {
		m.cb_str(cb, "\"\\{\\\"type\\\":\\\"null\\\"\\}\"")
		return
	}
	if te.kind == .JsonVal {
		m.cb_str(cb, "\"\\{\\}\"")
		return
	}
	m.cb_str(cb, te.name)
	m.cb_str(cb, ".jsonSchemaInto(")
	m.cb_str(cb, seen_var)
	m.cb_str(cb, ", ")
	m.cb_str(cb, defs_var)
	m.cb_str(cb, ")")
}

// Emit string-tree decoder expression for a single string value `s_expr` at `p_expr`
emit_str_value_decode :: proc(cb: ^m.Code_Builder, te: ^Type_Expr, s_expr: string, p_expr: string, s_mod: string, depth := 0) {
	if te == nil {
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".decodeStrFromStr(")
		m.cb_str(cb, s_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, p_expr)
		m.cb_str(cb, ")")
		return
	}
	switch te.kind {
	case .String:
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".decodeStrFromStr(")
		m.cb_str(cb, s_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, p_expr)
		m.cb_str(cb, ")")
	case .Int:
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".decodeIntFromStr(")
		m.cb_str(cb, s_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, p_expr)
		m.cb_str(cb, ")")
	case .Float:
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".decodeFloatFromStr(")
		m.cb_str(cb, s_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, p_expr)
		m.cb_str(cb, ")")
	case .Bool:
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".decodeBoolFromStr(")
		m.cb_str(cb, s_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, p_expr)
		m.cb_str(cb, ")")
	case .Unit:
		m.cb_str(cb, "()")
	case .JsonVal:
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".parseJson(")
		m.cb_str(cb, s_expr)
		m.cb_str(cb, ")")
	case .Secret:
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".Secret.wrap(")
		emit_str_value_decode(cb, te.inner, s_expr, p_expr, s_mod, depth + 1)
		m.cb_str(cb, ")")
	case .Option:
		m.cb_str(cb, "Some(")
		emit_str_value_decode(cb, te.inner, s_expr, p_expr, s_mod, depth + 1)
		m.cb_str(cb, ")")
	case .Patch:
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".Patch.Set(")
		emit_str_value_decode(cb, te.inner, s_expr, p_expr, s_mod, depth + 1)
		m.cb_str(cb, ")")
	case .List:
		vs := depth_var(cb.ctx, "sv", depth)
		vp := depth_var(cb.ctx, "sp", depth)
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".decodeListFromStr(")
		m.cb_str(cb, s_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, p_expr)
		m.cb_str(cb, ", (")
		m.cb_str(cb, vs)
		m.cb_str(cb, ", ")
		m.cb_str(cb, vp)
		m.cb_str(cb, ") => ")
		emit_str_value_decode(cb, te.inner, vs, vp, s_mod, depth + 1)
		m.cb_str(cb, ")")
	case .Map:
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".decodeMap(")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".parseJson(")
		m.cb_str(cb, s_expr)
		m.cb_str(cb, "), ")
		m.cb_str(cb, p_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".defaultDecodeOptions(), (dr, dp, dopt) => ")
		emit_decode_expr(cb, te.inner, "dr", "dp", "dopt", s_mod, depth + 1)
		m.cb_str(cb, ")")
	case .Named:
		m.cb_str(cb, te.name)
		m.cb_str(cb, ".decodeStrAt(")
		m.cb_str(cb, s_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, p_expr)
		m.cb_str(cb, ")")
	}
}

@(private = "file")
emit_aliases_list :: proc(cb: ^m.Code_Builder, aliases: []string) {
	m.cb_byte(cb, '[')
	for al, i in aliases {
		if i > 0 { m.cb_str(cb, ", ") }
		m.cb_quoted(cb, al)
	}
	m.cb_byte(cb, ']')
}

emit_export_kw :: proc(cb: ^m.Code_Builder, is_exp: bool) {
	if is_exp {
		m.cb_str(cb, "export ")
	}
}

// ============================================================================
// Struct Codec Emitter (Zero-list-alloc encoders, compact AOT AST)
// ============================================================================

js_struct_field_re_var :: proc(ctx: ^m.Context, sname: string, fname: string) -> string {
	return strings.concatenate({"reS_", sname, "_", fname}, ctx.arena)
}

js_distinct_re_var :: proc(ctx: ^m.Context, dname: string) -> string {
	return strings.concatenate({"reD_", dname}, ctx.arena)
}

js_enum_payload_re_var :: proc(ctx: ^m.Context, ename: string, cname: string, pname: string) -> string {
	return strings.concatenate({"reE_", ename, "_", cname, "_", pname}, ctx.arena)
}

emit_json_default_expr :: proc(cb: ^m.Code_Builder, f: Struct_Field_Spec, s_mod: string, pol: Encode_Policy) {
	if f.default_src == "None" {
		m.cb_str(cb, "\"null\"")
		return
	}
	if f.default_src == "[]" {
		m.cb_str(cb, "\"[]\"")
		return
	}
	if f.default_src == "[:]" {
		m.cb_str(cb, "\"\\{\\}\"")
		return
	}
	emit_encode_expr(cb, f.type_expr, f.default_src, s_mod, pol, 0)
}

emit_struct_policy_encoder :: proc(cb: ^m.Code_Builder, spec: ^Struct_Spec, pol: Encode_Policy, s_mod: string) {
	emit_export_kw(cb, spec.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, spec.name)
	m.cb_byte(cb, '.')
	m.cb_str(cb, policy_method_name(pol))
	m.cb_str(cb, "(self: ")
	m.cb_str(cb, spec.name)
	m.cb_line(cb, ") -> String")
	preserve_field := ""
	for f in spec.fields {
		if f.is_preserve {
			preserve_field = f.name
		}
	}
	emitted := 0
	has_cond := false
	for f in spec.fields {
		if f.is_preserve {
			continue
		}
		if pol == .Public && f.is_secret && !f.attrs.allow_public_secret {
			continue
		}
		emitted += 1
		if f.omit_none_on_encode || (f.type_expr != nil && f.type_expr.kind == .Patch) {
			has_cond = true
		}
	}
	if emitted == 0 && len(preserve_field) == 0 {
		m.cb_line(cb, "    _ = self")
		m.cb_line(cb, "    \"\\{\\}\"")
		m.cb_line(cb, "end\n")
		return
	}
	if has_cond {
		m.cb_line(cb, "    parts: List<String> = []")
		for f in spec.fields {
			if f.is_preserve { continue }
			if pol == .Public && f.is_secret && !f.attrs.allow_public_secret { continue }
			if f.type_expr != nil && f.type_expr.kind == .Patch {
				m.cb_str(cb, "    match self.")
				m.cb_str(cb, f.name)
				m.cb_line(cb, " with")
				m.cb_str(cb, "        ")
				m.cb_str(cb, s_mod)
				m.cb_line(cb, ".Patch.Unchanged then ()")
				m.cb_str(cb, "        ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".Patch.Clear then parts = parts.push(\"\\\"")
				m.cb_str(cb, f.wire_name)
				m.cb_line(cb, "\\\":null\")")
				m.cb_str(cb, "        ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".Patch.Set(pv_) then parts = parts.push(\"\\\"")
				m.cb_str(cb, f.wire_name)
				m.cb_str(cb, "\\\":\" ++ ")
				emit_encode_expr(cb, f.type_expr.inner, "pv_", s_mod, pol, 0)
				m.cb_line(cb, ")")
				m.cb_line(cb, "    end")
			} else if f.omit_none_on_encode && f.type_expr != nil && f.type_expr.kind == .Option {
				m.cb_str(cb, "    match self.")
				m.cb_str(cb, f.name)
				m.cb_line(cb, " with")
				m.cb_line(cb, "        None then ()")
				m.cb_str(cb, "        Some(ov_) then parts = parts.push(\"\\\"")
				m.cb_str(cb, f.wire_name)
				m.cb_str(cb, "\\\":\" ++ ")
				emit_encode_expr(cb, f.type_expr.inner, "ov_", s_mod, pol, 0)
				m.cb_line(cb, ")")
				m.cb_line(cb, "    end")
			} else {
				m.cb_str(cb, "    parts = parts.push(\"\\\"")
				m.cb_str(cb, f.wire_name)
				m.cb_str(cb, "\\\":\" ++ ")
				fexpr := strings.concatenate({"self.", f.name}, cb.ctx.arena)
				emit_encode_expr(cb, f.type_expr, fexpr, s_mod, pol, 0)
				m.cb_line(cb, ")")
			}
		}
		if len(preserve_field) > 0 {
			m.cb_line(cb, "    res = \"\\{\" ++ parts.join(\",\") ++ \"\\}\"")
			m.cb_str(cb, "    ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".appendJsonExtra(res, self.")
			m.cb_str(cb, preserve_field)
			m.cb_line(cb, ")")
		} else {
			m.cb_line(cb, "    \"\\{\" ++ parts.join(\",\") ++ \"\\}\"")
		}
		m.cb_line(cb, "end\n")
		return
	}
	if len(preserve_field) > 0 {
		m.cb_str(cb, "    res = ")
	} else {
		m.cb_str(cb, "    ")
	}
	if emitted == 0 {
		m.cb_line(cb, "\"\\{\\}\"")
	} else {
		fi := 0
		for f in spec.fields {
			if f.is_preserve {
				continue
			}
			if pol == .Public && f.is_secret && !f.attrs.allow_public_secret {
				continue
			}
			if fi == 0 {
				m.cb_str(cb, "\"\\{\\\"")
			} else {
				m.cb_str(cb, " ++ \",\\\"")
			}
			m.cb_str(cb, f.wire_name)
			m.cb_str(cb, "\\\":\" ++ ")
			fexpr := strings.concatenate({"self.", f.name}, cb.ctx.arena)
			emit_encode_expr(cb, f.type_expr, fexpr, s_mod, pol, 0)
			fi += 1
		}
		m.cb_line(cb, " ++ \"\\}\"")
	}
	if len(preserve_field) > 0 {
		m.cb_str(cb, "    ")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".appendJsonExtra(res, self.")
		m.cb_str(cb, preserve_field)
		m.cb_line(cb, ")")
	}
	m.cb_line(cb, "end\n")
}

emit_struct_log_encoder :: proc(cb: ^m.Code_Builder, spec: ^Struct_Spec, s_mod: string) {
	has_sec := false
	has_non_pres := false
	uses_self := false
	for f in spec.fields {
		if f.is_preserve { continue }
		has_non_pres = true
		if f.is_secret {
			has_sec = true
		} else {
			uses_self = true
		}
	}
	emit_export_kw(cb, spec.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".encodeLogJson(self: ")
	m.cb_str(cb, spec.name)
	m.cb_line(cb, ") -> String")
	if !has_sec {
		m.cb_line(cb, "    self.encodePublicJson()")
		m.cb_line(cb, "end\n")
		return
	}
	if !has_non_pres {
		m.cb_line(cb, "    _ = self")
		m.cb_line(cb, "    \"\\{\\}\"")
		m.cb_line(cb, "end\n")
		return
	}
	if !uses_self {
		m.cb_line(cb, "    _ = self")
	}
	m.cb_str(cb, "    ")
	fi := 0
	for f in spec.fields {
		if f.is_preserve { continue }
		if fi == 0 {
			m.cb_str(cb, "\"\\{\\\"")
		} else {
			m.cb_str(cb, " ++ \",\\\"")
		}
		m.cb_str(cb, f.wire_name)
		m.cb_str(cb, "\\\":")
		if f.is_secret {
			m.cb_str(cb, "\\\"[REDACTED]\\\"\"")
		} else {
			m.cb_str(cb, "\" ++ ")
			fexpr := strings.concatenate({"self.", f.name}, cb.ctx.arena)
			emit_encode_expr(cb, f.type_expr, fexpr, s_mod, .Public, 0)
		}
		fi += 1
	}
	m.cb_line(cb, " ++ \"\\}\"")
	m.cb_line(cb, "end\n")
}

emit_struct_validate_methods :: proc(ctx: ^m.Context, cb: ^m.Code_Builder, spec: ^Struct_Spec, s_mod: string) {
	is_js := m.target_emit_js(ctx)
	any_check := len(spec.refinements) > 0
	for f in spec.fields {
		if f.is_preserve { continue }
		inner := f.type_expr
		if inner != nil && (inner.kind == .Option || inner.kind == .Patch) {
			inner = inner.inner
		}
		fa := f.attrs
		if count_refinements(inner, &fa) > 0 {
			any_check = true
			break
		}
	}

	emit_export_kw(cb, spec.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".validate(self: ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ") -> Unit ! {Fail<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>}")
	if !any_check {
		m.cb_line(cb, "    _ = self")
		m.cb_line(cb, "    ()")
		m.cb_line(cb, "end\n")
	} else {
		m.cb_str(cb, "    errs: List<")
		m.cb_str(cb, s_mod)
		m.cb_line(cb, ".SchemaError> = []")
		for f in spec.fields {
			if f.is_preserve { continue }
			is_opt := f.type_expr != nil && f.type_expr.kind == .Option
			is_patch := f.type_expr != nil && f.type_expr.kind == .Patch
			check_te := f.type_expr.inner if (is_opt || is_patch) else f.type_expr
			fa := f.attrs
			if count_refinements(check_te, &fa) == 0 { continue }
			re_var := js_struct_field_re_var(ctx, spec.name, f.name) if (is_js && fa.has_pattern) else ""
			lp_cb: m.Code_Builder
			m.code_builder_init(&lp_cb, ctx, 32)
			m.cb_quoted(&lp_cb, f.wire_name)
			lp := m.cb_string(&lp_cb)
			if is_opt {
				m.cb_str(cb, "    match self.")
				m.cb_str(cb, f.name)
				m.cb_line(cb, " with")
				m.cb_line(cb, "        Some(vf_) then")
				emit_refinement_checks(cb, "            ", "errs", check_te, &fa, "vf_", lp, s_mod, re_var)
				m.cb_line(cb, "        None then ()")
				m.cb_line(cb, "    end")
			} else if is_patch {
				m.cb_str(cb, "    match self.")
				m.cb_str(cb, f.name)
				m.cb_line(cb, " with")
				m.cb_str(cb, "        ")
				m.cb_str(cb, s_mod)
				m.cb_line(cb, ".Patch.Set(vf_) then")
				emit_refinement_checks(cb, "            ", "errs", check_te, &fa, "vf_", lp, s_mod, re_var)
				m.cb_line(cb, "        _ then ()")
				m.cb_line(cb, "    end")
			} else {
				fexpr := strings.concatenate({"self.", f.name}, ctx.arena)
				emit_refinement_checks(cb, "    ", "errs", check_te, &fa, fexpr, lp, s_mod, re_var)
			}
		}
		for rf in spec.refinements {
			m.cb_str(cb, "    if not ")
			m.cb_str(cb, rf.fn_name)
			m.cb_line(cb, "(self) then")
			m.cb_str(cb, "        errs = errs.push(")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".SchemaError.Refinement(\"\", \"refine\", ")
			m.cb_quoted(cb, refine_err_msg(ctx, rf))
			m.cb_line(cb, "))")
			m.cb_line(cb, "    end")
		}
		m.cb_line(cb, "    if not errs.isEmpty() then")
		m.cb_str(cb, "        ")
		m.cb_str(cb, s_mod)
		m.cb_line(cb, ".failErrors(errs)")
		m.cb_line(cb, "    end")
		m.cb_line(cb, "end\n")
	}

	emit_export_kw(cb, spec.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".parse(self: ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ") -> ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, " ! {Fail<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>}")
	if any_check {
		m.cb_line(cb, "    self.validate()")
	}
	m.cb_line(cb, "    self")
	m.cb_line(cb, "end\n")
}

emit_struct_codec :: proc(ctx: ^m.Context, cb: ^m.Code_Builder, spec: ^Struct_Spec, s_mod: string) {
	m.cb_line(cb, GENERATED_MARKER)
	is_js := m.target_emit_js(ctx)

	// Hoist native JS RegExp literals for pattern-constrained fields on --target=js
	if is_js {
		for f in spec.fields {
			if f.is_preserve { continue }
			if f.attrs.has_pattern {
				m.cb_str(cb, js_struct_field_re_var(ctx, spec.name, f.name))
				m.cb_str(cb, " = ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".jsNewRegExp(")
				m.cb_quoted(cb, f.attrs.pattern)
				m.cb_line(cb, ")")
			}
		}
	}

	// 1. Logging policy: Show, formatForLog, encodeLogJson (ALWAYS redacts secrets!)
	emit_export_kw(cb, spec.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".show(self: ")
	m.cb_str(cb, spec.name)
	m.cb_line(cb, ") -> String")
	if len(spec.fields) == 0 {
		m.cb_line(cb, "    _ = self")
		m.cb_str(cb, "    ")
		m.cb_quoted(cb, strings.concatenate({spec.name, " {}"}, ctx.arena))
		m.cb_byte(cb, '\n')
	} else {
		uses_self := false
		for f in spec.fields {
			if !f.is_secret {
				uses_self = true
				break
			}
		}
		if !uses_self {
			m.cb_line(cb, "    _ = self")
		}
		m.cb_str(cb, "    ")
		m.cb_quoted(cb, strings.concatenate({spec.name, " { "}, ctx.arena))
		for f, fi in spec.fields {
			if fi > 0 { m.cb_str(cb, " ++ \", \"") }
			if f.is_secret {
				m.cb_str(cb, " ++ ")
				m.cb_quoted(cb, strings.concatenate({f.name, ": [REDACTED]"}, ctx.arena))
			} else {
				m.cb_str(cb, " ++ ")
				m.cb_quoted(cb, strings.concatenate({f.name, ": "}, ctx.arena))
				m.cb_str(cb, " ++ show(self.")
				m.cb_str(cb, f.name)
				m.cb_str(cb, ")")
			}
		}
		m.cb_line(cb, " ++ \" \\}\"")
	}
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, spec.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".formatForLog(self: ")
	m.cb_str(cb, spec.name)
	m.cb_line(cb, ") -> String")
	m.cb_line(cb, "    self.show()")
	m.cb_line(cb, "end\n")

	emit_struct_log_encoder(cb, spec, s_mod)

	// 2. The 4 explicit JSON serialization policies + default encodeJson
	emit_struct_policy_encoder(cb, spec, .Public, s_mod)
	if struct_policies_differ(spec) {
		emit_struct_policy_encoder(cb, spec, .Private, s_mod)
		priv_deleg := [2]Encode_Policy{.Database, .Wire}
		for pol in priv_deleg {
			emit_export_kw(cb, spec.is_exported)
			m.cb_str(cb, "fn ")
			m.cb_str(cb, spec.name)
			m.cb_byte(cb, '.')
			m.cb_str(cb, policy_method_name(pol))
			m.cb_str(cb, "(self: ")
			m.cb_str(cb, spec.name)
			m.cb_line(cb, ") -> String")
			m.cb_line(cb, "    self.encodePrivateJson()")
			m.cb_line(cb, "end\n")
		}
	} else {
		other_pols := [3]Encode_Policy{.Private, .Database, .Wire}
		for pol in other_pols {
			emit_export_kw(cb, spec.is_exported)
			m.cb_str(cb, "fn ")
			m.cb_str(cb, spec.name)
			m.cb_byte(cb, '.')
			m.cb_str(cb, policy_method_name(pol))
			m.cb_str(cb, "(self: ")
			m.cb_str(cb, spec.name)
			m.cb_line(cb, ") -> String")
			m.cb_line(cb, "    self.encodePublicJson()")
			m.cb_line(cb, "end\n")
		}
	}

	emit_export_kw(cb, spec.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".encodeJson(self: ")
	m.cb_str(cb, spec.name)
	m.cb_line(cb, ") -> String")
	m.cb_str(cb, "    self.")
	m.cb_str(cb, policy_method_name(spec.default_policy))
	m.cb_line(cb, "()")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, spec.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".encodeJsonWithExtra(self: ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ", extra: Map<String, ")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".JsonVal>) -> String")
	m.cb_str(cb, "    ")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".appendJsonExtra(self.encodeJson(), extra)")
	m.cb_line(cb, "end\n")

	// Checked validation methods: validateAt, validate, parse
	emit_struct_validate_methods(ctx, cb, spec, s_mod)

	// 3. decodeAt (single-pass multi-error collection + migrations + aliases + defaults + 3-state Patch + refinements + unknown field policy)
	emit_export_kw(cb, spec.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".decodeAt(raw: ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".JsonVal, path: String, opts: ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".DecodeOptions) -> ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, " ! {Fail<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>}")

	raw_input_name := "raw"
	if len(spec.migrations) > 0 {
		sorted_migs := make([]Migrate_Spec, len(spec.migrations), ctx.arena)
		for mg, mi in spec.migrations {
			sorted_migs[mi] = mg
		}
		for i := 1; i < len(sorted_migs); i += 1 {
			cur := sorted_migs[i]
			j := i - 1
			for j >= 0 && sorted_migs[j].from_version > cur.from_version {
				sorted_migs[j + 1] = sorted_migs[j]
				j -= 1
			}
			sorted_migs[j + 1] = cur
		}
		m.cb_line(cb, "    curRaw_ = raw")
		m.cb_str(cb, "    match ")
		m.cb_str(cb, s_mod)
		m.cb_line(cb, ".jsonVersion(curRaw_) with")
		m.cb_line(cb, "        Some(ver_) then")
		m.cb_line(cb, "            v_ = ver_")
		for mg in sorted_migs {
			m.cb_str(cb, "            if v_ == ")
			m.cb_i64(cb, mg.from_version)
			m.cb_line(cb, " then")
			m.cb_str(cb, "                curRaw_ = ")
			m.cb_str(cb, mg.fn_name)
			m.cb_line(cb, "(curRaw_)")
			m.cb_str(cb, "                v_ = ")
			m.cb_i64(cb, mg.from_version + 1)
			m.cb_byte(cb, '\n')
			m.cb_line(cb, "            end")
		}
		m.cb_line(cb, "            _ = v_")
		m.cb_line(cb, "        None then ()")
		m.cb_line(cb, "    end")
		raw_input_name = "curRaw_"
	}

	m.cb_str(cb, "    entries = ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".expectObj(")
	m.cb_str(cb, raw_input_name)
	m.cb_line(cb, ", path)")
	m.cb_str(cb, "    errs: List<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError> = []")

	has_preserve := false
	for f in spec.fields {
		if f.is_preserve {
			has_preserve = true
			break
		}
	}
	if has_preserve {
		m.cb_str(cb, "    knownKeys: List<String> = [")
		k_emitted := 0
		if spec.has_version {
			m.cb_str(cb, "\"_v\"")
			k_emitted += 1
		}
		for f in spec.fields {
			if f.is_preserve { continue }
			if k_emitted > 0 { m.cb_str(cb, ", ") }
			m.cb_quoted(cb, f.wire_name)
			k_emitted += 1
			for al in f.attrs.aliases {
				m.cb_str(cb, ", ")
				m.cb_quoted(cb, al)
				k_emitted += 1
			}
		}
		m.cb_line(cb, "]")
	}

	for f in spec.fields {
		if f.is_preserve {
			m.cb_str(cb, "    f_")
			m.cb_str(cb, f.name)
			m.cb_str(cb, ": Map<String, ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".JsonVal> = if ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".isPreserveUnknown(opts) then ")
			m.cb_str(cb, s_mod)
			m.cb_line(cb, ".extractPreservedFields(entries, knownKeys) else [:] end")
		} else if f.type_expr != nil && f.type_expr.kind == .Patch {
			m.cb_str(cb, "    f_")
			m.cb_str(cb, f.name)
			m.cb_str(cb, ": ")
			m.cb_str(cb, f.type_expr.raw_src)
			m.cb_str(cb, " = ")
			m.cb_str(cb, s_mod)
			m.cb_line(cb, ".Patch.Unchanged")
		} else if f.type_expr != nil && f.type_expr.kind == .Option {
			m.cb_str(cb, "    f_")
			m.cb_str(cb, f.name)
			m.cb_str(cb, ": ")
			m.cb_str(cb, f.type_expr.raw_src)
			if len(f.default_src) > 0 {
				m.cb_str(cb, " = ")
				m.cb_line(cb, f.default_src)
			} else {
				m.cb_line(cb, " = None")
			}
		} else {
			m.cb_str(cb, "    f_")
			m.cb_str(cb, f.name)
			m.cb_str(cb, ": Option<")
			m.cb_str(cb, f.type_expr.raw_src)
			m.cb_line(cb, "> = None")
		}
	}

	for f in spec.fields {
		if f.is_preserve { continue }
		is_opt := f.type_expr != nil && f.type_expr.kind == .Option
		is_patch := f.type_expr != nil && f.type_expr.kind == .Patch
		dec_te := f.type_expr.inner if (is_opt || is_patch) else f.type_expr
		prim_kind, prim_secret, prim_inner_te, is_fast_prim := classify_fast_prim(dec_te)
		re_var := js_struct_field_re_var(ctx, spec.name, f.name) if (is_js && f.attrs.has_pattern) else ""

		if !is_fast_prim {
			m.cb_str(cb, "    p_")
			m.cb_str(cb, f.name)
			m.cb_str(cb, " = ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".joinPath(path, ")
			m.cb_quoted(cb, f.wire_name)
			m.cb_line(cb, ")")
		}

		m.cb_str(cb, "    match ")
		m.cb_str(cb, s_mod)
		if len(f.attrs.aliases) == 0 {
			m.cb_str(cb, ".lookupField1(entries, ")
			m.cb_quoted(cb, f.wire_name)
			m.cb_line(cb, ") with")
		} else if len(f.attrs.aliases) == 1 {
			m.cb_str(cb, ".lookupField2(entries, ")
			m.cb_quoted(cb, f.wire_name)
			m.cb_str(cb, ", ")
			m.cb_quoted(cb, f.attrs.aliases[0])
			m.cb_line(cb, ") with")
		} else {
			m.cb_str(cb, ".lookupField(entries, ")
			m.cb_quoted(cb, f.wire_name)
			m.cb_str(cb, ", ")
			emit_aliases_list(cb, f.attrs.aliases[:])
			m.cb_line(cb, ") with")
		}

		raw_n := strings.concatenate({"raw_", f.name}, ctx.arena)
		val_n := strings.concatenate({"v_", f.name}, ctx.arena)
		tgt_n := strings.concatenate({"f_", f.name}, ctx.arena)
		lazy_path_cb: m.Code_Builder
		m.code_builder_init(&lazy_path_cb, ctx, 48)
		m.cb_str(&lazy_path_cb, s_mod)
		m.cb_str(&lazy_path_cb, ".joinPath(path, ")
		m.cb_quoted(&lazy_path_cb, f.wire_name)
		m.cb_byte(&lazy_path_cb, ')')
		lazy_path_expr := m.cb_string(&lazy_path_cb)

		if is_patch {
			m.cb_line(cb, "        None then ()")
			m.cb_str(cb, "        Some(")
			m.cb_str(cb, raw_n)
			m.cb_line(cb, ") then")
			m.cb_str(cb, "            if ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".isNullVal(")
			m.cb_str(cb, raw_n)
			m.cb_line(cb, ") then")
			m.cb_str(cb, "                ")
			m.cb_str(cb, tgt_n)
			m.cb_str(cb, " = ")
			m.cb_str(cb, s_mod)
			m.cb_line(cb, ".Patch.Clear")
			m.cb_line(cb, "            else")
			if is_fast_prim {
				fa := f.attrs
				emit_fast_prim_decode(
					cb, "                ", prim_kind, prim_secret, prim_inner_te, &fa,
					raw_n, val_n, tgt_n, lazy_path_expr, s_mod, true, true, re_var,
				)
			} else {
				path_n := strings.concatenate({"p_", f.name}, ctx.arena)
				m.cb_str(cb, "                match ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".tryDecode(=> ")
				emit_decode_expr(cb, f.type_expr.inner, raw_n, path_n, "opts", s_mod, 0)
				m.cb_line(cb, ") with")
				m.cb_str(cb, "                    ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".DecodeStep.OkVal(")
				m.cb_str(cb, val_n)
				m.cb_line(cb, ") then")
				fa := f.attrs
				emit_refinement_checks(cb, "                        ", "errs", f.type_expr.inner, &fa, val_n, path_n, s_mod, re_var)
				m.cb_str(cb, "                        ")
				m.cb_str(cb, tgt_n)
				m.cb_str(cb, " = ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".Patch.Set(")
				m.cb_str(cb, val_n)
				m.cb_line(cb, ")")
				m.cb_str(cb, "                    ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".DecodeStep.ErrVal(e_")
				m.cb_str(cb, f.name)
				m.cb_line(cb, ") then")
				m.cb_str(cb, "                        errs = ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".appendErr(errs, e_")
				m.cb_str(cb, f.name)
				m.cb_line(cb, ")")
				m.cb_line(cb, "                end")
			}
			m.cb_line(cb, "            end")
		} else if is_opt {
			m.cb_line(cb, "        None then ()")
			m.cb_str(cb, "        Some(")
			m.cb_str(cb, raw_n)
			m.cb_line(cb, ") then")
			m.cb_str(cb, "            if ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".isNullVal(")
			m.cb_str(cb, raw_n)
			m.cb_line(cb, ") then")
			if f.reject_null_on_opt {
				m.cb_str(cb, "                errs = errs.push(")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".typeMismatchErr(")
				m.cb_str(cb, raw_n)
				m.cb_str(cb, ", ")
				m.cb_str(cb, lazy_path_expr)
				m.cb_str(cb, ", ")
				m.cb_quoted(cb, expected_type_name(dec_te))
				m.cb_line(cb, "))")
			} else {
				m.cb_str(cb, "                ")
				m.cb_str(cb, tgt_n)
				m.cb_line(cb, " = None")
			}
			m.cb_line(cb, "            else")
			if is_fast_prim {
				fa := f.attrs
				emit_fast_prim_decode(
					cb, "                ", prim_kind, prim_secret, prim_inner_te, &fa,
					raw_n, val_n, tgt_n, lazy_path_expr, s_mod, true, false, re_var,
				)
			} else {
				path_n := strings.concatenate({"p_", f.name}, ctx.arena)
				m.cb_str(cb, "                match ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".tryDecode(=> ")
				emit_decode_expr(cb, f.type_expr.inner, raw_n, path_n, "opts", s_mod, 0)
				m.cb_line(cb, ") with")
				m.cb_str(cb, "                    ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".DecodeStep.OkVal(")
				m.cb_str(cb, val_n)
				m.cb_line(cb, ") then")
				fa := f.attrs
				emit_refinement_checks(cb, "                        ", "errs", f.type_expr.inner, &fa, val_n, path_n, s_mod, re_var)
				m.cb_str(cb, "                        ")
				m.cb_str(cb, tgt_n)
				m.cb_str(cb, " = Some(")
				m.cb_str(cb, val_n)
				m.cb_line(cb, ")")
				m.cb_str(cb, "                    ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".DecodeStep.ErrVal(e_")
				m.cb_str(cb, f.name)
				m.cb_line(cb, ") then")
				m.cb_str(cb, "                        errs = ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".appendErr(errs, e_")
				m.cb_str(cb, f.name)
				m.cb_line(cb, ")")
				m.cb_line(cb, "                end")
			}
			m.cb_line(cb, "            end")
		} else {
			if len(f.default_src) > 0 {
				m.cb_str(cb, "        None then ")
				m.cb_str(cb, tgt_n)
				m.cb_str(cb, " = Some(")
				m.cb_str(cb, f.default_src)
				m.cb_line(cb, ")")
			} else {
				m.cb_str(cb, "        None then errs = errs.push(")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".SchemaError.MissingField(path, ")
				m.cb_quoted(cb, f.wire_name)
				m.cb_line(cb, "))")
			}
			m.cb_str(cb, "        Some(")
			m.cb_str(cb, raw_n)
			m.cb_line(cb, ") then")
			if is_fast_prim {
				fa := f.attrs
				emit_fast_prim_decode(
					cb, "            ", prim_kind, prim_secret, prim_inner_te, &fa,
					raw_n, val_n, tgt_n, lazy_path_expr, s_mod, false, false, re_var,
				)
			} else {
				path_n := strings.concatenate({"p_", f.name}, ctx.arena)
				m.cb_str(cb, "            match ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".tryDecode(=> ")
				emit_decode_expr(cb, f.type_expr, raw_n, path_n, "opts", s_mod, 0)
				m.cb_line(cb, ") with")
				m.cb_str(cb, "                ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".DecodeStep.OkVal(")
				m.cb_str(cb, val_n)
				m.cb_line(cb, ") then")
				fa := f.attrs
				emit_refinement_checks(cb, "                    ", "errs", f.type_expr, &fa, val_n, path_n, s_mod, re_var)
				m.cb_str(cb, "                    ")
				m.cb_str(cb, tgt_n)
				m.cb_str(cb, " = Some(")
				m.cb_str(cb, val_n)
				m.cb_line(cb, ")")
				m.cb_str(cb, "                ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".DecodeStep.ErrVal(e_")
				m.cb_str(cb, f.name)
				m.cb_line(cb, ") then")
				m.cb_str(cb, "                    errs = ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".appendErr(errs, e_")
				m.cb_str(cb, f.name)
				m.cb_line(cb, ")")
				m.cb_line(cb, "            end")
			}
		}
		m.cb_line(cb, "    end")
	}

	m.cb_str(cb, "    if ")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".isRejectUnknown(opts) then")
	if !has_preserve {
		m.cb_str(cb, "        knownKeys: List<String> = [")
		k_emitted := 0
		if spec.has_version {
			m.cb_str(cb, "\"_v\"")
			k_emitted += 1
		}
		for f in spec.fields {
			if f.is_preserve { continue }
			if k_emitted > 0 { m.cb_str(cb, ", ") }
			m.cb_quoted(cb, f.wire_name)
			k_emitted += 1
			for al in f.attrs.aliases {
				m.cb_str(cb, ", ")
				m.cb_quoted(cb, al)
				k_emitted += 1
			}
		}
		m.cb_line(cb, "]")
	}
	m.cb_str(cb, "        errs = ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".appendErrs(errs, ")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".collectUnknownFields(entries, knownKeys, path, opts))")
	m.cb_line(cb, "    end")
	m.cb_line(cb, "    if not errs.isEmpty() then")
	m.cb_str(cb, "        ")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".failErrors(errs)")
	m.cb_line(cb, "    end")
	if len(spec.refinements) > 0 {
		m.cb_str(cb, "    out_ = ")
	} else {
		m.cb_str(cb, "    ")
	}
	m.cb_str(cb, spec.name)
	m.cb_line(cb, " {")
	for f in spec.fields {
		m.cb_str(cb, "        ")
		m.cb_str(cb, f.name)
		m.cb_str(cb, ": f_")
		m.cb_str(cb, f.name)
		if f.is_preserve || (f.type_expr != nil && (f.type_expr.kind == .Option || f.type_expr.kind == .Patch)) {
			m.cb_line(cb, ",")
		} else {
			m.cb_line(cb, ".unwrap(),")
		}
	}
	m.cb_line(cb, "    }")
	if len(spec.refinements) > 0 {
		for rf in spec.refinements {
			m.cb_str(cb, "    if not ")
			m.cb_str(cb, rf.fn_name)
			m.cb_line(cb, "(out_) then")
			m.cb_str(cb, "        errs = errs.push(")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".SchemaError.Refinement(path, \"refine\", ")
			m.cb_quoted(cb, refine_err_msg(ctx, rf))
			m.cb_line(cb, "))")
			m.cb_line(cb, "    end")
		}
		m.cb_line(cb, "    if not errs.isEmpty() then")
		m.cb_str(cb, "        ")
		m.cb_str(cb, s_mod)
		m.cb_line(cb, ".failErrors(errs)")
		m.cb_line(cb, "    end")
		m.cb_line(cb, "    out_")
	}
	m.cb_line(cb, "end\n")

	// JS target specialized fast-path decoder (`decodeJsObj` + `decodeJsVal`)
	if is_js {
		emit_js_struct_fast(ctx, cb, spec, s_mod, has_preserve)
	}

	// 4. Convenience decode wrappers + Preserving decoders
	emit_export_kw(cb, spec.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".decode(raw: ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".JsonVal) -> ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, " ! {Fail<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>}")
	m.cb_str(cb, "    ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".decodeAt(raw, \"\", ")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".defaultDecodeOptions())")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, spec.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".decodeWith(raw: ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".JsonVal, opts: ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".DecodeOptions) -> ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, " ! {Fail<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>}")
	m.cb_str(cb, "    ")
	m.cb_str(cb, spec.name)
	m.cb_line(cb, ".decodeAt(raw, \"\", opts)")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, spec.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".decodeJson(s: String) -> ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, " ! {Fail<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>}")
	if is_js && !has_preserve {
		m.cb_str(cb, "    jv_ = ")
		m.cb_str(cb, s_mod)
		m.cb_line(cb, ".jsTryParseObj(s)")
		m.cb_line(cb, "    if jv_.isSome() then")
		m.cb_str(cb, "        rv_ = ")
		m.cb_str(cb, spec.name)
		m.cb_line(cb, ".decodeJsVal(jv_.unwrap())")
		m.cb_line(cb, "        if rv_.isSome() then return rv_.unwrap() end")
		m.cb_line(cb, "    end")
	}
	m.cb_str(cb, "    ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".decodeAt(")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".parseJson(s), \"\", ")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".defaultDecodeOptions())")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, spec.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".decodeJsonWith(s: String, opts: ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".DecodeOptions) -> ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, " ! {Fail<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>}")
	if is_js && !has_preserve {
		m.cb_str(cb, "    if ")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".isDefaultDecodeOpts(opts) then return ")
		m.cb_str(cb, spec.name)
		m.cb_line(cb, ".decodeJson(s) end")
	}
	m.cb_str(cb, "    ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".decodeAt(")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".parseJson(s), \"\", opts)")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, spec.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".decodePreserving(raw: ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".JsonVal) -> (")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ", Map<String, ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".JsonVal>) ! {Fail<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>}")
	m.cb_str(cb, "    entries = ")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".expectObj(raw, \"\")")
	m.cb_str(cb, "    knownKeys: List<String> = [")
	ke := 0
	if spec.has_version {
		m.cb_str(cb, "\"_v\"")
		ke += 1
	}
	for f in spec.fields {
		if f.is_preserve { continue }
		if ke > 0 { m.cb_str(cb, ", ") }
		m.cb_quoted(cb, f.wire_name)
		ke += 1
		for al in f.attrs.aliases {
			m.cb_str(cb, ", ")
			m.cb_quoted(cb, al)
			ke += 1
		}
	}
	m.cb_line(cb, "]")
	m.cb_str(cb, "    (")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".decodeAt(raw, \"\", ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".preserveDecodeOptions()), ")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".extractPreservedFields(entries, knownKeys))")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, spec.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".decodeJsonPreserving(s: String) -> (")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ", Map<String, ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".JsonVal>) ! {Fail<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>}")
	m.cb_str(cb, "    ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".decodePreserving(")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".parseJson(s))")
	m.cb_line(cb, "end\n")

	// 5. decodeStringTree & decodeStringTreeAt (HTTP path/query/header coercion)
	emit_export_kw(cb, spec.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".decodeStringTreeAt(params: Map<String, String>, prefix: String) -> ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, " ! {Fail<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>}")
	m.cb_line(cb, "    _ = params")
	m.cb_line(cb, "    _ = prefix")
	m.cb_str(cb, "    errsRef: Ref<List<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>> = Ref.new([])")

	for f in spec.fields {
		if f.is_preserve {
			m.cb_str(cb, "    f_")
			m.cb_str(cb, f.name)
			m.cb_str(cb, ": Map<String, ")
			m.cb_str(cb, s_mod)
			m.cb_line(cb, ".JsonVal> = [:]")
			continue
		}
		is_patch := f.type_expr != nil && f.type_expr.kind == .Patch
		is_opt := f.type_expr != nil && f.type_expr.kind == .Option
		dec_te := f.type_expr.inner if (is_opt || is_patch) else f.type_expr
		fa := f.attrs
		re_var := js_struct_field_re_var(ctx, spec.name, f.name) if (is_js && fa.has_pattern) else ""

		if f.type_expr != nil && f.type_expr.kind == .Named {
			m.cb_str(cb, "    f_")
			m.cb_str(cb, f.name)
			m.cb_str(cb, " = ")
			m.cb_str(cb, s_mod)
			if len(f.default_src) > 0 {
				m.cb_str(cb, ".decodeParamTreeDef(params, prefix, ")
				m.cb_quoted(cb, f.wire_name)
				m.cb_str(cb, ", (m_, p_) => ")
				m.cb_str(cb, f.type_expr.name)
				m.cb_str(cb, ".decodeStringTreeAt(m_, p_), ")
				m.cb_str(cb, f.default_src)
				m.cb_line(cb, ")")
			} else {
				m.cb_str(cb, ".decodeParamTreeReq(params, prefix, ")
				m.cb_quoted(cb, f.wire_name)
				m.cb_str(cb, ", (m_, p_) => ")
				m.cb_str(cb, f.type_expr.name)
				m.cb_line(cb, ".decodeStringTreeAt(m_, p_), errsRef)")
			}
		} else {
			m.cb_str(cb, "    f_")
			m.cb_str(cb, f.name)
			m.cb_str(cb, " = ")
			m.cb_str(cb, s_mod)
			if is_patch {
				m.cb_str(cb, ".decodeParamPatch(params, prefix, ")
			} else if is_opt {
				m.cb_str(cb, ".decodeParamOpt(params, prefix, ")
			} else if len(f.default_src) > 0 {
				m.cb_str(cb, ".decodeParamDef(params, prefix, ")
			} else {
				m.cb_str(cb, ".decodeParamReq(params, prefix, ")
			}
			m.cb_quoted(cb, f.wire_name)
			m.cb_str(cb, ", [")
			for al, ai in f.attrs.aliases {
				if ai > 0 { m.cb_str(cb, ", ") }
				m.cb_quoted(cb, al)
			}
			m.cb_str(cb, "], (s_, p_) => ")
			emit_str_value_decode(cb, dec_te, "s_", "p_", s_mod, 0)
			if is_patch {
				m.cb_line(cb, ", errsRef)")
			} else if is_opt {
				m.cb_str(cb, ", ")
				if len(f.default_src) > 0 {
					m.cb_str(cb, f.default_src)
				} else {
					m.cb_str(cb, "None")
				}
				m.cb_line(cb, ", errsRef)")
			} else if len(f.default_src) > 0 {
				m.cb_str(cb, ", ")
				m.cb_str(cb, f.default_src)
				m.cb_line(cb, ", errsRef)")
			} else {
				m.cb_line(cb, ", errsRef)")
			}
		}

		if count_refinements(dec_te, &fa) > 0 {
			lp_cb: m.Code_Builder
			m.code_builder_init(&lp_cb, ctx, 48)
			m.cb_str(&lp_cb, s_mod)
			m.cb_str(&lp_cb, ".joinPath(prefix, ")
			m.cb_quoted(&lp_cb, f.wire_name)
			m.cb_byte(&lp_cb, ')')
			lp := m.cb_string(&lp_cb)
			if is_patch {
				m.cb_str(cb, "    match f_")
				m.cb_str(cb, f.name)
				m.cb_line(cb, " with")
				m.cb_str(cb, "        ")
				m.cb_str(cb, s_mod)
				m.cb_line(cb, ".Patch.Set(rv_) then")
				m.cb_line(cb, "            re_ = errsRef.get()")
				emit_refinement_checks(cb, "            ", "re_", dec_te, &fa, "rv_", lp, s_mod, re_var)
				m.cb_line(cb, "            errsRef.set(re_)")
				m.cb_line(cb, "        _ then ()")
				m.cb_line(cb, "    end")
			} else {
				m.cb_str(cb, "    if f_")
				m.cb_str(cb, f.name)
				m.cb_line(cb, ".isSome() then")
				m.cb_line(cb, "        re_ = errsRef.get()")
				vexpr := strings.concatenate({"f_", f.name, ".unwrap()"}, ctx.arena)
				emit_refinement_checks(cb, "        ", "re_", dec_te, &fa, vexpr, lp, s_mod, re_var)
				m.cb_line(cb, "        errsRef.set(re_)")
				m.cb_line(cb, "    end")
			}
		}
	}

	m.cb_line(cb, "    errs = errsRef.get()")
	m.cb_line(cb, "    if errs.len() > 0 then")
	m.cb_str(cb, "        ")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".failErrors(errs)")
	m.cb_line(cb, "    end")
	if len(spec.refinements) > 0 {
		m.cb_str(cb, "    out_ = ")
	} else {
		m.cb_str(cb, "    ")
	}
	m.cb_str(cb, spec.name)
	m.cb_line(cb, " {")
	for f in spec.fields {
		m.cb_str(cb, "        ")
		m.cb_str(cb, f.name)
		m.cb_str(cb, ": f_")
		m.cb_str(cb, f.name)
		if f.is_preserve || (f.type_expr != nil && (f.type_expr.kind == .Option || f.type_expr.kind == .Patch)) {
			m.cb_line(cb, ",")
		} else {
			m.cb_line(cb, ".unwrap(),")
		}
	}
	m.cb_line(cb, "    }")
	if len(spec.refinements) > 0 {
		for rf in spec.refinements {
			m.cb_str(cb, "    if not ")
			m.cb_str(cb, rf.fn_name)
			m.cb_line(cb, "(out_) then")
			m.cb_str(cb, "        errs = errs.push(")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".SchemaError.Refinement(prefix, \"refine\", ")
			m.cb_quoted(cb, refine_err_msg(ctx, rf))
			m.cb_line(cb, "))")
			m.cb_line(cb, "    end")
		}
		m.cb_line(cb, "    if not errs.isEmpty() then")
		m.cb_str(cb, "        ")
		m.cb_str(cb, s_mod)
		m.cb_line(cb, ".failErrors(errs)")
		m.cb_line(cb, "    end")
		m.cb_line(cb, "    out_")
	}
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, spec.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".decodeStringTree(params: Map<String, String>) -> ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, " ! {Fail<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>}")
	m.cb_str(cb, "    ")
	m.cb_str(cb, spec.name)
	m.cb_line(cb, ".decodeStringTreeAt(params, \"\")")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, spec.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".decodeStrAt(s: String, path: String) -> ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, " ! {Fail<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>}")
	m.cb_str(cb, "    ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".decodeAt(")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".parseJson(s), path, ")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".defaultDecodeOptions())")
	m.cb_line(cb, "end\n")

	// 6. JSON Schema 2020-12 emitter with real $defs for recursive/mutually-recursive schemas + defaults!
	emit_export_kw(cb, spec.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, spec.name)
	m.cb_line(cb, ".jsonSchemaInto(seen: List<String>, defs: Ref<Map<String, String>>) -> String")
	m.cb_str(cb, "    match ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".checkJsonSchemaCycle(")
	m.cb_quoted(cb, spec.name)
	m.cb_line(cb, ", seen, defs) with")
	m.cb_line(cb, "        Some(r_) then return r_")
	m.cb_line(cb, "        None then ()")
	m.cb_line(cb, "    end")
	m.cb_str(cb, "    nextSeen = seen.push(")
	m.cb_quoted(cb, spec.name)
	m.cb_line(cb, ")")
	m.cb_line(cb, "    _ = nextSeen")
	m.cb_str(cb, "    innerBody = \"\\\"title\\\":\\\"")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, "\\\",\\\"type\\\":\\\"object\\\",\\\"properties\\\":\\{\"")
	p_emitted := 0
	for f in spec.fields {
		if f.is_preserve { continue }
		if spec.default_policy == .Public && f.is_secret && !f.attrs.allow_public_secret {
			continue
		}
		if p_emitted > 0 { m.cb_str(cb, " ++ \",\"") }
		m.cb_str(cb, " ++ \"\\\"")
		m.cb_str(cb, f.wire_name)
		m.cb_str(cb, "\\\":\" ++ ")
		fa := f.attrs
		emit_def := len(f.default_src) > 0 && !f.omit_none_on_encode && !f.is_secret && (f.type_expr == nil || f.type_expr.kind != .Patch)
		if emit_def {
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".addJsonSchemaDefault(")
		}
		emit_json_schema_expr(cb, f.type_expr, &fa, s_mod, "nextSeen", "defs", f.reject_null_on_opt)
		if emit_def {
			m.cb_str(cb, ", ")
			emit_json_default_expr(cb, f, s_mod, spec.default_policy)
			m.cb_byte(cb, ')')
		}
		p_emitted += 1
	}
	m.cb_str(cb, " ++ \"\\}")
	r_emitted := 0
	for f in spec.fields {
		if f.is_preserve { continue }
		if spec.default_policy == .Public && f.is_secret && !f.attrs.allow_public_secret {
			continue
		}
		if len(f.default_src) == 0 && (f.type_expr == nil || (f.type_expr.kind != .Option && f.type_expr.kind != .Patch)) {
			if r_emitted == 0 {
				m.cb_str(cb, ",\\\"required\\\":[")
			} else {
				m.cb_str(cb, ",")
			}
			m.cb_str(cb, "\\\"")
			m.cb_str(cb, f.wire_name)
			m.cb_str(cb, "\\\"")
			r_emitted += 1
		}
	}
	if r_emitted > 0 {
		m.cb_str(cb, "]")
	}
	if spec.has_version {
		m.cb_str(cb, ",\\\"x-version\\\":")
		m.cb_i64(cb, spec.version)
	}
	m.cb_line(cb, "\"")
	m.cb_str(cb, "    ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".finishJsonSchema(")
	m.cb_quoted(cb, spec.name)
	m.cb_line(cb, ", innerBody, seen, defs)")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, spec.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, spec.name)
	m.cb_line(cb, ".jsonSchema() -> String")
	m.cb_str(cb, "    ")
	m.cb_str(cb, spec.name)
	m.cb_line(cb, ".jsonSchemaInto([], Ref.new([:]))")
	m.cb_line(cb, "end\n")

	// 7. First-class Codec<T> bundles (delegated to minimize generated AST)
	pols_diff := struct_policies_differ(spec)
	emit_export_kw(cb, spec.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".codec() -> ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".Codec<")
	m.cb_str(cb, spec.name)
	m.cb_line(cb, ">")
	m.cb_str(cb, "    { encodeJson: x => x.encodeJson(), decodeJson: s => ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".decodeJson(s), decodeForm: m => ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".decodeStringTree(m), jsonSchema: => ")
	m.cb_str(cb, spec.name)
	m.cb_line(cb, ".jsonSchema() }")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, spec.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".privateCodec() -> ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".Codec<")
	m.cb_str(cb, spec.name)
	m.cb_line(cb, ">")
	if !pols_diff || spec.default_policy != .Public {
		m.cb_str(cb, "    ")
		m.cb_str(cb, spec.name)
		m.cb_line(cb, ".codec()")
	} else {
		m.cb_str(cb, "    { encodeJson: x => x.encodePrivateJson(), decodeJson: s => ")
		m.cb_str(cb, spec.name)
		m.cb_str(cb, ".decodeJson(s), decodeForm: m => ")
		m.cb_str(cb, spec.name)
		m.cb_str(cb, ".decodeStringTree(m), jsonSchema: => ")
		m.cb_str(cb, spec.name)
		m.cb_line(cb, ".jsonSchema() }")
	}
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, spec.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".dbCodec() -> ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".Codec<")
	m.cb_str(cb, spec.name)
	m.cb_line(cb, ">")
	m.cb_str(cb, "    ")
	m.cb_str(cb, spec.name)
	m.cb_line(cb, ".privateCodec()")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, spec.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".wireCodec() -> ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".Codec<")
	m.cb_str(cb, spec.name)
	m.cb_line(cb, ">")
	m.cb_str(cb, "    ")
	m.cb_str(cb, spec.name)
	m.cb_line(cb, ".privateCodec()")
	m.cb_line(cb, "end\n")

	if spec.has_version {
		emit_export_kw(cb, spec.is_exported)
		m.cb_str(cb, "fn ")
		m.cb_str(cb, spec.name)
		m.cb_line(cb, ".schemaVersion() -> Int")
		m.cb_str(cb, "    ")
		m.cb_i64(cb, spec.version)
		m.cb_byte(cb, '\n')
		m.cb_line(cb, "end\n")

		emit_export_kw(cb, spec.is_exported)
		m.cb_str(cb, "fn ")
		m.cb_str(cb, spec.name)
		m.cb_str(cb, ".encodeVersionedJson(self: ")
		m.cb_str(cb, spec.name)
		m.cb_line(cb, ") -> String")
		m.cb_str(cb, "    ")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".prependJsonVersion(self.encodeJson(), ")
		m.cb_i64(cb, spec.version)
		m.cb_line(cb, ")")
		m.cb_line(cb, "end\n")

		emit_export_kw(cb, spec.is_exported)
		m.cb_str(cb, "fn ")
		m.cb_str(cb, spec.name)
		m.cb_str(cb, ".decodeVersionedJson(s: String) -> ")
		m.cb_str(cb, spec.name)
		m.cb_str(cb, " ! {Fail<")
		m.cb_str(cb, s_mod)
		m.cb_line(cb, ".SchemaError>}")
		m.cb_str(cb, "    ")
		m.cb_str(cb, spec.name)
		m.cb_line(cb, ".decodeJson(s)")
		m.cb_line(cb, "end\n")
	}
}

build_struct_spec_from_decl :: proc(ctx: ^m.Context, sv: m.Struct_Decl_View) -> Struct_Spec {
	decl_attrs := parse_decl_schema_attrs(ctx, sv.attrs)
	fspecs := make([]Struct_Field_Spec, len(sv.fields), ctx.arena)
	for f, i in sv.fields {
		fa := parse_member_schema_attrs(ctx, f.member_attrs)
		te := parse_field_type_expr(ctx, f.type_ref)
		wname := fa.rename if fa.has_rename else f.name
		def_src := ""
		if m.ast_valid(ctx, f.default_ref) {
			def_src = strings.trim_space(m.ast_node_source(ctx, f.default_ref))
		}
		is_sec := type_is_secret(te, &fa)
		is_pres := (fa.is_preserve || f.name == "unknownFields" || f.name == "extra") && type_is_json_map(te)
		fspecs[i] = Struct_Field_Spec{
			name        = f.name,
			wire_name   = wname,
			type_expr   = te,
			default_src = def_src,
			attrs       = fa,
			is_secret   = is_sec,
			is_preserve = is_pres,
		}
	}
	return Struct_Spec{
		name           = sv.name,
		is_exported    = sv.is_exported,
		default_policy = .Public,
		has_version    = decl_attrs.has_version,
		version        = decl_attrs.version,
		refinements    = decl_attrs.refinements[:],
		migrations     = decl_attrs.migrations[:],
		fields         = fspecs,
	}
}

// ============================================================================
// Enum Tagged-Union Codec Emitter (Zero-list-alloc encoders)
// ============================================================================

Enum_Payload_Spec :: struct {
	name:      string,
	is_named:  bool,
	type_expr: ^Type_Expr,
	attrs:     Schema_Attrs,
}

Enum_Ctor_Spec :: struct {
	name:            string,
	tag_name:        string,
	payloads:        []Enum_Payload_Spec,
	has_http_status: bool,
	http_status:     i64,
}

@(private = "file")
enum_policies_differ :: proc(ctors: []Enum_Ctor_Spec) -> bool {
	for c in ctors {
		for pl in c.payloads {
			if type_may_depend_on_policy(pl.type_expr) {
				return true
			}
		}
	}
	return false
}

@(private = "file")
emit_enum_policy_encoder :: proc(
	cb: ^m.Code_Builder,
	ename: string,
	is_exp: bool,
	ctors: []Enum_Ctor_Spec,
	pol: Encode_Policy,
	s_mod: string,
) {
	emit_export_kw(cb, is_exp)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, ename)
	m.cb_byte(cb, '.')
	m.cb_str(cb, policy_method_name(pol))
	m.cb_str(cb, "(self: ")
	m.cb_str(cb, ename)
	m.cb_line(cb, ") -> String")
	m.cb_line(cb, "    match self with")
	for c in ctors {
		m.cb_str(cb, "        ")
		m.cb_str(cb, ename)
		m.cb_byte(cb, '.')
		m.cb_str(cb, c.name)
		if len(c.payloads) > 0 {
			m.cb_byte(cb, '(')
			for _, pi in c.payloads {
				if pi > 0 { m.cb_str(cb, ", ") }
				m.cb_str(cb, "p")
				m.cb_i64(cb, i64(pi))
			}
			m.cb_byte(cb, ')')
		}
		m.cb_str(cb, " then \"\\{\\\"tag\\\":\\\"")
		m.cb_str(cb, c.tag_name)
		m.cb_str(cb, "\\\"")
		for pl, pi in c.payloads {
			pvar := depth_var(cb.ctx, "p", pi)
			m.cb_str(cb, ",\\\"")
			m.cb_str(cb, pl.name)
			m.cb_str(cb, "\\\":\" ++ ")
			emit_encode_expr(cb, pl.type_expr, pvar, s_mod, pol, 0)
			m.cb_str(cb, " ++ \"")
		}
		m.cb_line(cb, "\\}\"")
	}
	m.cb_line(cb, "    end")
	m.cb_line(cb, "end\n")
}

emit_enum_codec :: proc(ctx: ^m.Context, cb: ^m.Code_Builder, ev: m.Enum_Decl_View, s_mod: string) {
	m.cb_line(cb, GENERATED_MARKER)
	is_js := m.target_emit_js(ctx)
	ctors := make([]Enum_Ctor_Spec, len(ev.ctors), ctx.arena)
	any_http_status := false
	for c, ci in ev.ctors {
		ca := parse_member_schema_attrs(ctx, c.member_attrs)
		if ca.has_http_status { any_http_status = true }
		tname := ca.rename if ca.has_rename else c.name
		pls := make([]Enum_Payload_Spec, len(c.payloads), ctx.arena)
		for pref, pi in c.payloads {
			if m.ast_kind(ctx, pref) == .Field_Decl {
				fch := m.ast_children(ctx, pref)
				ty_ref := fch[0] if len(fch) >= 1 else m.INVALID_NODE_REF
				pa := parse_member_schema_attrs(ctx, m.ast_member_attrs(ctx, pref))
				pls[pi] = Enum_Payload_Spec{
					name      = m.ast_text(ctx, pref),
					is_named  = true,
					type_expr = parse_field_type_expr(ctx, ty_ref),
					attrs     = pa,
				}
			} else {
				pname := "value" if len(c.payloads) == 1 else depth_var(ctx, "_", pi)
				pls[pi] = Enum_Payload_Spec{
					name      = pname,
					is_named  = false,
					type_expr = parse_field_type_expr(ctx, pref),
				}
			}
		}
		if len(pls) == 1 && has_any_refinement_attr(&ca) {
			pls[0].attrs = ca
		}
		ctors[ci] = Enum_Ctor_Spec{
			name            = c.name,
			tag_name        = tname,
			payloads        = pls,
			has_http_status = ca.has_http_status,
			http_status     = ca.http_status,
		}
	}

	if is_js {
		for c in ctors {
			for pl in c.payloads {
				if pl.attrs.has_pattern {
					m.cb_str(cb, js_enum_payload_re_var(ctx, ev.name, c.name, pl.name))
					m.cb_str(cb, " = ")
					m.cb_str(cb, s_mod)
					m.cb_str(cb, ".jsNewRegExp(")
					m.cb_quoted(cb, pl.attrs.pattern)
					m.cb_line(cb, ")")
				}
			}
		}
	}

	emit_enum_policy_encoder(cb, ev.name, ev.is_exported, ctors, .Public, s_mod)
	if enum_policies_differ(ctors) {
		emit_enum_policy_encoder(cb, ev.name, ev.is_exported, ctors, .Private, s_mod)
		priv_deleg := [2]Encode_Policy{.Database, .Wire}
		for pol in priv_deleg {
			emit_export_kw(cb, ev.is_exported)
			m.cb_str(cb, "fn ")
			m.cb_str(cb, ev.name)
			m.cb_byte(cb, '.')
			m.cb_str(cb, policy_method_name(pol))
			m.cb_str(cb, "(self: ")
			m.cb_str(cb, ev.name)
			m.cb_line(cb, ") -> String")
			m.cb_line(cb, "    self.encodePrivateJson()")
			m.cb_line(cb, "end\n")
		}
	} else {
		other_pols := [3]Encode_Policy{.Private, .Database, .Wire}
		for pol in other_pols {
			emit_export_kw(cb, ev.is_exported)
			m.cb_str(cb, "fn ")
			m.cb_str(cb, ev.name)
			m.cb_byte(cb, '.')
			m.cb_str(cb, policy_method_name(pol))
			m.cb_str(cb, "(self: ")
			m.cb_str(cb, ev.name)
			m.cb_line(cb, ") -> String")
			m.cb_line(cb, "    self.encodePublicJson()")
			m.cb_line(cb, "end\n")
		}
	}

	emit_export_kw(cb, ev.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, ev.name)
	m.cb_str(cb, ".encodeJson(self: ")
	m.cb_str(cb, ev.name)
	m.cb_line(cb, ") -> String")
	m.cb_line(cb, "    self.encodePublicJson()")
	m.cb_line(cb, "end\n")

	if any_http_status {
		emit_export_kw(cb, ev.is_exported)
		m.cb_str(cb, "fn ")
		m.cb_str(cb, ev.name)
		m.cb_str(cb, ".httpStatus(self: ")
		m.cb_str(cb, ev.name)
		m.cb_line(cb, ") -> Int")
		m.cb_line(cb, "    match self with")
		for c in ctors {
			m.cb_str(cb, "        ")
			m.cb_str(cb, ev.name)
			m.cb_byte(cb, '.')
			m.cb_str(cb, c.name)
			if len(c.payloads) > 0 {
				m.cb_byte(cb, '(')
				for _, pi in c.payloads {
					if pi > 0 { m.cb_str(cb, ", ") }
					m.cb_byte(cb, '_')
				}
				m.cb_byte(cb, ')')
			}
			m.cb_str(cb, " then ")
			m.cb_i64(cb, c.http_status if c.has_http_status else 500)
			m.cb_byte(cb, '\n')
		}
		m.cb_line(cb, "    end")
		m.cb_line(cb, "end\n")
	}

	emit_export_kw(cb, ev.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, ev.name)
	m.cb_str(cb, ".encodeStr(self: ")
	m.cb_str(cb, ev.name)
	m.cb_line(cb, ") -> String")
	m.cb_line(cb, "    match self with")
	for c in ctors {
		m.cb_str(cb, "        ")
		m.cb_str(cb, ev.name)
		m.cb_byte(cb, '.')
		m.cb_str(cb, c.name)
		if len(c.payloads) > 0 {
			m.cb_byte(cb, '(')
			for _, pi in c.payloads {
				if pi > 0 { m.cb_str(cb, ", ") }
				m.cb_byte(cb, '_')
			}
			m.cb_byte(cb, ')')
			m.cb_line(cb, " then self.encodeJson()")
		} else {
			m.cb_str(cb, " then ")
			m.cb_quoted(cb, c.tag_name)
			m.cb_byte(cb, '\n')
		}
	}
	m.cb_line(cb, "    end")
	m.cb_line(cb, "end\n")

	// decodeAt
	emit_export_kw(cb, ev.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, ev.name)
	m.cb_str(cb, ".decodeAt(raw: ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".JsonVal, path: String, opts: ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".DecodeOptions) -> ")
	m.cb_str(cb, ev.name)
	m.cb_str(cb, " ! {Fail<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>}")
	m.cb_line(cb, "    _ = opts")
	m.cb_str(cb, "    match ")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".asStr(raw) with")
	m.cb_line(cb, "        Some(bareTag) then")
	has_unit := false
	for c in ctors {
		if len(c.payloads) == 0 {
			if !has_unit {
				m.cb_str(cb, "            if bareTag == ")
				has_unit = true
			} else {
				m.cb_str(cb, "            else if bareTag == ")
			}
			m.cb_quoted(cb, c.tag_name)
			m.cb_str(cb, " then return ")
			m.cb_str(cb, ev.name)
			m.cb_byte(cb, '.')
			m.cb_line(cb, c.name)
		}
	}
	if has_unit {
		m.cb_str(cb, "            else ")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".raiseError(")
		m.cb_str(cb, s_mod)
		m.cb_line(cb, ".SchemaError.Refinement(path, \"enum\", \"unknown variant tag\"))")
		m.cb_line(cb, "            end")
	} else {
		m.cb_line(cb, "            _ = bareTag")
	}
	m.cb_line(cb, "        None then ()")
	m.cb_line(cb, "    end")

	m.cb_str(cb, "    entries = ")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".expectObj(raw, path)")
	m.cb_str(cb, "    tagVal = match ")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".lookupField1(entries, \"tag\") with")
	m.cb_str(cb, "        None then ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".raiseError(")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError.MissingField(path, \"tag\"))")
	m.cb_line(cb, "        Some(tv) then tv")
	m.cb_line(cb, "    end")
	m.cb_str(cb, "    tag = ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".decodeStr(tagVal, ")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".joinPath(path, \"tag\"), opts)")

	for c, ci in ctors {
		if ci == 0 {
			m.cb_str(cb, "    if tag == ")
		} else {
			m.cb_str(cb, "    else if tag == ")
		}
		m.cb_quoted(cb, c.tag_name)
		m.cb_line(cb, " then")
		m.cb_str(cb, "        errs: List<")
		m.cb_str(cb, s_mod)
		m.cb_line(cb, ".SchemaError> = []")
		for pl, pi in c.payloads {
			m.cb_str(cb, "        v")
			m.cb_i64(cb, i64(pi))
			m.cb_str(cb, ": Option<")
			m.cb_str(cb, pl.type_expr.raw_src)
			m.cb_line(cb, "> = None")
		}
		for pl, pi in c.payloads {
			prim_kind, prim_secret, prim_inner_te, is_fast_prim := classify_fast_prim(pl.type_expr)
			if !is_fast_prim {
				m.cb_str(cb, "        pp")
				m.cb_i64(cb, i64(pi))
				m.cb_str(cb, " = ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".joinPath(path, ")
				m.cb_quoted(cb, pl.name)
				m.cb_line(cb, ")")
			}
			m.cb_str(cb, "        match ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".lookupField1(entries, ")
			m.cb_quoted(cb, pl.name)
			m.cb_line(cb, ") with")
			m.cb_str(cb, "            None then errs = errs.push(")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".SchemaError.MissingField(path, ")
			m.cb_quoted(cb, pl.name)
			m.cb_line(cb, "))")
			m.cb_str(cb, "            Some(rv")
			m.cb_i64(cb, i64(pi))
			m.cb_line(cb, ") then")
			rv_n := depth_var(ctx, "rv", pi)
			pa := pl.attrs
			re_var := js_enum_payload_re_var(ctx, ev.name, c.name, pl.name) if (is_js && pa.has_pattern) else ""
			if is_fast_prim {
				tgt_n := depth_var(ctx, "v", pi)
				okv_n := depth_var(ctx, "okv", pi)
				lp_cb: m.Code_Builder
				m.code_builder_init(&lp_cb, ctx, 48)
				m.cb_str(&lp_cb, s_mod)
				m.cb_str(&lp_cb, ".joinPath(path, ")
				m.cb_quoted(&lp_cb, pl.name)
				m.cb_byte(&lp_cb, ')')
				emit_fast_prim_decode(
					cb, "                ", prim_kind, prim_secret, prim_inner_te, &pa,
					rv_n, okv_n, tgt_n, m.cb_string(&lp_cb), s_mod, false, false, re_var,
				)
			} else {
				pp_n := depth_var(ctx, "pp", pi)
				m.cb_str(cb, "                match ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".tryDecode(=> ")
				emit_decode_expr(cb, pl.type_expr, rv_n, pp_n, "opts", s_mod, 0)
				m.cb_line(cb, ") with")
				m.cb_str(cb, "                    ")
				m.cb_str(cb, s_mod)
				m.cb_line(cb, ".DecodeStep.OkVal(okv) then")
				if count_refinements(pl.type_expr, &pa) > 0 {
					emit_refinement_checks(cb, "                        ", "errs", pl.type_expr, &pa, "okv", pp_n, s_mod, re_var)
				}
				m.cb_str(cb, "                        v")
				m.cb_i64(cb, i64(pi))
				m.cb_line(cb, " = Some(okv)")
				m.cb_str(cb, "                    ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".DecodeStep.ErrVal(ev) then errs = ")
				m.cb_str(cb, s_mod)
				m.cb_line(cb, ".appendErr(errs, ev)")
				m.cb_line(cb, "                end")
			}
			m.cb_line(cb, "        end")
		}
		m.cb_str(cb, "        if ")
		m.cb_str(cb, s_mod)
		m.cb_line(cb, ".isRejectUnknown(opts) then")
		m.cb_str(cb, "            knownKeys: List<String> = [\"tag\"")
		for pl in c.payloads {
			m.cb_str(cb, ", ")
			m.cb_quoted(cb, pl.name)
		}
		m.cb_line(cb, "]")
		m.cb_str(cb, "            errs = ")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".appendErrs(errs, ")
		m.cb_str(cb, s_mod)
		m.cb_line(cb, ".collectUnknownFields(entries, knownKeys, path, opts))")
		m.cb_line(cb, "        end")
		m.cb_line(cb, "        if not errs.isEmpty() then")
		m.cb_str(cb, "            ")
		m.cb_str(cb, s_mod)
		m.cb_line(cb, ".failErrors(errs)")
		m.cb_line(cb, "        end")
		m.cb_str(cb, "        ")
		m.cb_str(cb, ev.name)
		m.cb_byte(cb, '.')
		m.cb_str(cb, c.name)
		if len(c.payloads) > 0 {
			m.cb_byte(cb, '(')
			for _, pi in c.payloads {
				if pi > 0 { m.cb_str(cb, ", ") }
				m.cb_str(cb, "v")
				m.cb_i64(cb, i64(pi))
				m.cb_str(cb, ".unwrap()")
			}
			m.cb_byte(cb, ')')
		}
		m.cb_byte(cb, '\n')
	}
	if len(ctors) > 0 {
		m.cb_line(cb, "    else")
		m.cb_str(cb, "        ")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".raiseError(")
		m.cb_str(cb, s_mod)
		m.cb_line(cb, ".SchemaError.Refinement(path, \"enum\", \"unknown variant tag\"))")
		m.cb_line(cb, "    end")
	} else {
		m.cb_str(cb, "    ")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".raiseError(")
		m.cb_str(cb, s_mod)
		m.cb_line(cb, ".SchemaError.Refinement(path, \"enum\", \"empty enum\"))")
	}
	m.cb_line(cb, "end\n")

	if is_js {
		emit_js_enum_fast(ctx, cb, ev, ctors, s_mod)
	}

	emit_export_kw(cb, ev.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, ev.name)
	m.cb_str(cb, ".decode(raw: ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".JsonVal) -> ")
	m.cb_str(cb, ev.name)
	m.cb_str(cb, " ! {Fail<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>}")
	m.cb_str(cb, "    ")
	m.cb_str(cb, ev.name)
	m.cb_str(cb, ".decodeAt(raw, \"\", ")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".defaultDecodeOptions())")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, ev.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, ev.name)
	m.cb_str(cb, ".decodeWith(raw: ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".JsonVal, opts: ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".DecodeOptions) -> ")
	m.cb_str(cb, ev.name)
	m.cb_str(cb, " ! {Fail<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>}")
	m.cb_str(cb, "    ")
	m.cb_str(cb, ev.name)
	m.cb_line(cb, ".decodeAt(raw, \"\", opts)")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, ev.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, ev.name)
	m.cb_str(cb, ".decodeJson(s: String) -> ")
	m.cb_str(cb, ev.name)
	m.cb_str(cb, " ! {Fail<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>}")
	if is_js {
		m.cb_str(cb, "    jv_ = ")
		m.cb_str(cb, s_mod)
		m.cb_line(cb, ".jsTryParseVal(s)")
		m.cb_line(cb, "    if jv_.isSome() then")
		m.cb_str(cb, "        rv_ = ")
		m.cb_str(cb, ev.name)
		m.cb_line(cb, ".decodeJsVal(jv_.unwrap())")
		m.cb_line(cb, "        if rv_.isSome() then return rv_.unwrap() end")
		m.cb_line(cb, "    end")
	}
	m.cb_str(cb, "    ")
	m.cb_str(cb, ev.name)
	m.cb_str(cb, ".decodeAt(")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".parseJson(s), \"\", ")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".defaultDecodeOptions())")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, ev.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, ev.name)
	m.cb_str(cb, ".decodeJsonWith(s: String, opts: ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".DecodeOptions) -> ")
	m.cb_str(cb, ev.name)
	m.cb_str(cb, " ! {Fail<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>}")
	if is_js {
		m.cb_str(cb, "    if ")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".isDefaultDecodeOpts(opts) then return ")
		m.cb_str(cb, ev.name)
		m.cb_line(cb, ".decodeJson(s) end")
	}
	m.cb_str(cb, "    ")
	m.cb_str(cb, ev.name)
	m.cb_str(cb, ".decodeAt(")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".parseJson(s), \"\", opts)")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, ev.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, ev.name)
	m.cb_str(cb, ".decodeStrAt(s: String, path: String) -> ")
	m.cb_str(cb, ev.name)
	m.cb_str(cb, " ! {Fail<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>}")
	m.cb_line(cb, "    if s.trim().startsWith(\"\\{\") then")
	m.cb_str(cb, "        return ")
	m.cb_str(cb, ev.name)
	m.cb_str(cb, ".decodeAt(")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".parseJson(s), path, ")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".defaultDecodeOptions())")
	m.cb_line(cb, "    end")
	m.cb_str(cb, "    ")
	m.cb_str(cb, ev.name)
	m.cb_str(cb, ".decodeAt(")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".jStr(s), path, ")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".defaultDecodeOptions())")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, ev.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, ev.name)
	m.cb_str(cb, ".decodeStr(s: String) -> ")
	m.cb_str(cb, ev.name)
	m.cb_str(cb, " ! {Fail<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>}")
	m.cb_str(cb, "    ")
	m.cb_str(cb, ev.name)
	m.cb_line(cb, ".decodeStrAt(s, \"\")")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, ev.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, ev.name)
	m.cb_str(cb, ".decodeStringTreeAt(params: Map<String, String>, prefix: String) -> ")
	m.cb_str(cb, ev.name)
	m.cb_str(cb, " ! {Fail<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>}")
	m.cb_line(cb, "    match params.get(prefix) with")
	m.cb_str(cb, "        None then ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".raiseError(")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError.MissingField(\"\", prefix))")
	m.cb_str(cb, "        Some(sv) then ")
	m.cb_str(cb, ev.name)
	m.cb_line(cb, ".decodeStrAt(sv, prefix)")
	m.cb_line(cb, "    end")
	m.cb_line(cb, "end\n")

	// Compact JSON Schema 2020-12 with real $defs and payload field constraints
	emit_export_kw(cb, ev.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, ev.name)
	m.cb_line(cb, ".jsonSchemaInto(seen: List<String>, defs: Ref<Map<String, String>>) -> String")
	m.cb_str(cb, "    match ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".checkJsonSchemaCycle(")
	m.cb_quoted(cb, ev.name)
	m.cb_line(cb, ", seen, defs) with")
	m.cb_line(cb, "        Some(r_) then return r_")
	m.cb_line(cb, "        None then ()")
	m.cb_line(cb, "    end")
	m.cb_str(cb, "    nextSeen = seen.push(")
	m.cb_quoted(cb, ev.name)
	m.cb_line(cb, ")")
	m.cb_line(cb, "    _ = nextSeen")
	m.cb_str(cb, "    innerBody = \"\\\"title\\\":\\\"")
	m.cb_str(cb, ev.name)
	m.cb_str(cb, "\\\",\\\"oneOf\\\":[\"")
	for c, ci in ctors {
		if ci > 0 { m.cb_str(cb, " ++ \",\"") }
		m.cb_str(cb, " ++ \"\\{\\\"type\\\":\\\"object\\\",\\\"properties\\\":\\{\\\"tag\\\":\\{\\\"const\\\":\\\"")
		m.cb_str(cb, c.tag_name)
		m.cb_str(cb, "\\\"\\}")
		for pl in c.payloads {
			m.cb_str(cb, ",\\\"")
			m.cb_str(cb, pl.name)
			m.cb_str(cb, "\\\":\" ++ ")
			pa := pl.attrs
			emit_json_schema_expr(cb, pl.type_expr, &pa, s_mod, "nextSeen", "defs")
			m.cb_str(cb, " ++ \"")
		}
		m.cb_str(cb, "\\},\\\"required\\\":[\\\"tag\\\"")
		for pl in c.payloads {
			m.cb_str(cb, ",\\\"")
			m.cb_str(cb, pl.name)
			m.cb_str(cb, "\\\"")
		}
		m.cb_str(cb, "]\\}\"")
	}
	m.cb_line(cb, " ++ \"]\"")
	m.cb_str(cb, "    ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".finishJsonSchema(")
	m.cb_quoted(cb, ev.name)
	m.cb_line(cb, ", innerBody, seen, defs)")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, ev.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, ev.name)
	m.cb_line(cb, ".jsonSchema() -> String")
	m.cb_str(cb, "    ")
	m.cb_str(cb, ev.name)
	m.cb_line(cb, ".jsonSchemaInto([], Ref.new([:]))")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, ev.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, ev.name)
	m.cb_str(cb, ".codec() -> ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".Codec<")
	m.cb_str(cb, ev.name)
	m.cb_line(cb, ">")
	m.cb_str(cb, "    { encodeJson: x => x.encodeJson(), decodeJson: s => ")
	m.cb_str(cb, ev.name)
	m.cb_str(cb, ".decodeJson(s), decodeForm: m => ")
	m.cb_str(cb, ev.name)
	m.cb_str(cb, ".decodeStringTreeAt(m, \"\"), jsonSchema: => ")
	m.cb_str(cb, ev.name)
	m.cb_line(cb, ".jsonSchema() }")
	m.cb_line(cb, "end\n")
}

// ============================================================================
// Distinct Branded Type Codec Emitter
// ============================================================================

emit_distinct_codec :: proc(ctx: ^m.Context, cb: ^m.Code_Builder, dv: Distinct_Decl_View, s_mod: string) {
	m.cb_line(cb, GENERATED_MARKER)
	is_js := m.target_emit_js(ctx)
	da := parse_decl_schema_attrs(ctx, dv.attrs)
	base_te := parse_field_type_expr(ctx, dv.base_ref)
	re_var := ""
	if is_js && da.has_pattern {
		re_var = js_distinct_re_var(ctx, dv.name)
		m.cb_str(cb, re_var)
		m.cb_str(cb, " = ")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".jsNewRegExp(")
		m.cb_quoted(cb, da.pattern)
		m.cb_line(cb, ")")
	}

	emit_export_kw(cb, dv.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, ".validateAt(raw: ")
	m.cb_str(cb, base_te.raw_src)
	m.cb_str(cb, ", path: String) -> ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, " ! {Fail<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>}")
	m.cb_line(cb, "    _ = path")
	ref_cnt := count_refinements(base_te, &da)
	if ref_cnt == 1 {
		emit_single_refinement_fail(cb, "    ", base_te, &da, "raw", "path", s_mod, re_var)
	} else if ref_cnt > 1 {
		m.cb_str(cb, "    errs: List<")
		m.cb_str(cb, s_mod)
		m.cb_line(cb, ".SchemaError> = []")
		emit_refinement_checks(cb, "    ", "errs", base_te, &da, "raw", "path", s_mod, re_var)
		m.cb_line(cb, "    if not errs.isEmpty() then")
		m.cb_str(cb, "        ")
		m.cb_str(cb, s_mod)
		m.cb_line(cb, ".failErrors(errs)")
		m.cb_line(cb, "    end")
	}
	m.cb_str(cb, "    ")
	m.cb_str(cb, dv.name)
	m.cb_line(cb, "(raw)")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, dv.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, ".validate(raw: ")
	m.cb_str(cb, base_te.raw_src)
	m.cb_str(cb, ") -> ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, " ! {Fail<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>}")
	m.cb_str(cb, "    ")
	m.cb_str(cb, dv.name)
	m.cb_line(cb, ".validateAt(raw, \"\")")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, dv.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, ".parse(raw: ")
	m.cb_str(cb, base_te.raw_src)
	m.cb_str(cb, ") -> ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, " ! {Fail<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>}")
	m.cb_str(cb, "    ")
	m.cb_str(cb, dv.name)
	m.cb_line(cb, ".validateAt(raw, \"\")")
	m.cb_line(cb, "end\n")

	// Encoders (policy delegators for primitive base types)
	emit_export_kw(cb, dv.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, ".encodePublicJson(self: ")
	m.cb_str(cb, dv.name)
	m.cb_line(cb, ") -> String")
	m.cb_str(cb, "    ")
	emit_encode_expr(cb, base_te, "self.value()", s_mod, .Public, 0)
	m.cb_byte(cb, '\n')
	m.cb_line(cb, "end\n")

	other_pols := [3]Encode_Policy{.Private, .Database, .Wire}
	for pol in other_pols {
		emit_export_kw(cb, dv.is_exported)
		m.cb_str(cb, "fn ")
		m.cb_str(cb, dv.name)
		m.cb_byte(cb, '.')
		m.cb_str(cb, policy_method_name(pol))
		m.cb_str(cb, "(self: ")
		m.cb_str(cb, dv.name)
		m.cb_line(cb, ") -> String")
		if type_may_depend_on_policy(base_te) {
			m.cb_str(cb, "    ")
			emit_encode_expr(cb, base_te, "self.value()", s_mod, pol, 0)
			m.cb_byte(cb, '\n')
		} else {
			m.cb_line(cb, "    self.encodePublicJson()")
		}
		m.cb_line(cb, "end\n")
	}

	emit_export_kw(cb, dv.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, ".encodeJson(self: ")
	m.cb_str(cb, dv.name)
	m.cb_line(cb, ") -> String")
	m.cb_line(cb, "    self.encodePublicJson()")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, dv.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, ".decodeAt(raw: ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".JsonVal, path: String, opts: ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".DecodeOptions) -> ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, " ! {Fail<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>}")
	m.cb_str(cb, "    ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, ".validateAt(")
	emit_decode_expr(cb, base_te, "raw", "path", "opts", s_mod, 0)
	m.cb_line(cb, ", path)")
	m.cb_line(cb, "end\n")

	if is_js {
		emit_js_distinct_fast(ctx, cb, dv, base_te, &da, s_mod, re_var)
	}

	emit_export_kw(cb, dv.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, ".decode(raw: ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".JsonVal) -> ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, " ! {Fail<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>}")
	m.cb_str(cb, "    ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, ".decodeAt(raw, \"\", ")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".defaultDecodeOptions())")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, dv.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, ".decodeWith(raw: ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".JsonVal, opts: ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".DecodeOptions) -> ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, " ! {Fail<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>}")
	m.cb_str(cb, "    ")
	m.cb_str(cb, dv.name)
	m.cb_line(cb, ".decodeAt(raw, \"\", opts)")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, dv.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, ".decodeJson(s: String) -> ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, " ! {Fail<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>}")
	if is_js {
		m.cb_str(cb, "    jv_ = ")
		m.cb_str(cb, s_mod)
		m.cb_line(cb, ".jsTryParseVal(s)")
		m.cb_line(cb, "    if jv_.isSome() then")
		m.cb_str(cb, "        rv_ = ")
		m.cb_str(cb, dv.name)
		m.cb_line(cb, ".decodeJsVal(jv_.unwrap())")
		m.cb_line(cb, "        if rv_.isSome() then return rv_.unwrap() end")
		m.cb_line(cb, "    end")
	}
	m.cb_str(cb, "    ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, ".decodeAt(")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".parseJson(s), \"\", ")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".defaultDecodeOptions())")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, dv.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, ".decodeJsonWith(s: String, opts: ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".DecodeOptions) -> ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, " ! {Fail<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>}")
	if is_js {
		m.cb_str(cb, "    if ")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".isDefaultDecodeOpts(opts) then return ")
		m.cb_str(cb, dv.name)
		m.cb_line(cb, ".decodeJson(s) end")
	}
	m.cb_str(cb, "    ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, ".decodeAt(")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".parseJson(s), \"\", opts)")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, dv.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, ".encodeStr(self: ")
	m.cb_str(cb, dv.name)
	m.cb_line(cb, ") -> String")
	if base_te.kind == .String {
		m.cb_line(cb, "    self.value()")
	} else if base_te.kind == .Bool {
		m.cb_line(cb, "    if self.value() then \"true\" else \"false\" end")
	} else {
		m.cb_line(cb, "    show(self.value())")
	}
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, dv.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, ".decodeStrAt(s: String, path: String) -> ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, " ! {Fail<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>}")
	m.cb_str(cb, "    ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, ".validateAt(")
	emit_str_value_decode(cb, base_te, "s", "path", s_mod, 0)
	m.cb_line(cb, ", path)")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, dv.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, ".decodeStr(s: String) -> ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, " ! {Fail<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>}")
	m.cb_str(cb, "    ")
	m.cb_str(cb, dv.name)
	m.cb_line(cb, ".decodeStrAt(s, \"\")")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, dv.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, ".decodeStringTreeAt(params: Map<String, String>, prefix: String) -> ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, " ! {Fail<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError>}")
	m.cb_line(cb, "    match params.get(prefix) with")
	m.cb_str(cb, "        None then ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".raiseError(")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError.MissingField(\"\", prefix))")
	m.cb_str(cb, "        Some(sv) then ")
	m.cb_str(cb, dv.name)
	m.cb_line(cb, ".decodeStrAt(sv, prefix)")
	m.cb_line(cb, "    end")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, dv.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, dv.name)
	m.cb_line(cb, ".jsonSchemaInto(seen: List<String>, defs: Ref<Map<String, String>>) -> String")
	m.cb_line(cb, "    _ = seen")
	m.cb_line(cb, "    _ = defs")
	m.cb_str(cb, "    ")
	emit_json_schema_expr(cb, base_te, &da, s_mod, "seen", "defs")
	m.cb_byte(cb, '\n')
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, dv.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, dv.name)
	m.cb_line(cb, ".jsonSchema() -> String")
	m.cb_str(cb, "    ")
	m.cb_str(cb, dv.name)
	m.cb_line(cb, ".jsonSchemaInto([], Ref.new([:]))")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, dv.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, ".codec() -> ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".Codec<")
	m.cb_str(cb, dv.name)
	m.cb_line(cb, ">")
	m.cb_str(cb, "    { encodeJson: x => x.encodeJson(), decodeJson: s => ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, ".decodeJson(s), decodeForm: m => ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, ".decodeStringTreeAt(m, \"\"), jsonSchema: => ")
	m.cb_str(cb, dv.name)
	m.cb_line(cb, ".jsonSchema() }")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, dv.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, ".stringCodec() -> ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".StringCodec<")
	m.cb_str(cb, dv.name)
	m.cb_line(cb, ">")
	m.cb_str(cb, "    { encodeStr: x => x.encodeStr(), decodeStr: s => ")
	m.cb_str(cb, dv.name)
	m.cb_line(cb, ".decodeStr(s) }")
	m.cb_line(cb, "end\n")
}

// ============================================================================
// #derive(schema.Codec) Entry Handler
// ============================================================================

handle_schema_derive_codec :: proc(ctx: ^m.Context) {
	s_mod := resolve_schema_alias(ctx, "Codec")
	if sv, ok := m.ast_struct_decl(ctx, ctx.target_node); ok {
		spec := build_struct_spec_from_decl(ctx, sv)
		cb: m.Code_Builder
		m.code_builder_init(&cb, ctx, 4096)
		emit_struct_codec(ctx, &cb, &spec, s_mod)
		m.append_decl(ctx, m.cb_string(&cb))
		return
	}
	if ev, ok := m.ast_enum_decl(ctx, ctx.target_node); ok {
		cb: m.Code_Builder
		m.code_builder_init(&cb, ctx, 4096)
		emit_enum_codec(ctx, &cb, ev, s_mod)
		m.append_decl(ctx, m.cb_string(&cb))
		return
	}
	if dv, ok := ast_distinct_decl(ctx, ctx.target_node); ok {
		cb: m.Code_Builder
		m.code_builder_init(&cb, ctx, 2048)
		emit_distinct_codec(ctx, &cb, dv, s_mod)
		m.append_decl(ctx, m.cb_string(&cb))
		return
	}
	m.emit_error(ctx, "schema/not-codec-target", ctx.call_span, "schema.Codec can only be derived on struct, enum, or distinct types")
}
