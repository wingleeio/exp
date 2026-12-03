package schema_macros

import "core:strings"
import m "exp_sdk:exp_macro"

Struct_Field_Spec :: struct {
	name:        string,
	wire_name:   string,
	type_expr:   ^Type_Expr,
	default_src: string,
	attrs:       Schema_Attrs,
	is_secret:   bool,
	is_preserve: bool,
}

Struct_Spec :: struct {
	name:           string,
	is_exported:    bool,
	default_policy: Encode_Policy,
	has_version:    bool,
	version:        i64,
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

type_may_depend_on_policy :: proc(te: ^Type_Expr) -> bool {
	if te == nil {
		return true
	}
	switch te.kind {
	case .String, .Int, .Float, .Bool, .Unit, .JsonVal:
		return false
	case .Secret, .Named:
		return true
	case .Option, .List, .Map:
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
		m.cb_str(cb, ".encodeStr(")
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
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".encodeOption(")
		m.cb_str(cb, expr_src)
		m.cb_str(cb, ", ")
		m.cb_str(cb, var_n)
		m.cb_str(cb, " => ")
		emit_encode_expr(cb, te.inner, var_n, s_mod, pol, depth + 1)
		m.cb_str(cb, ")")
	case .List:
		var_n := depth_var(cb.ctx, "el", depth)
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".encodeList(")
		m.cb_str(cb, expr_src)
		m.cb_str(cb, ", ")
		m.cb_str(cb, var_n)
		m.cb_str(cb, " => ")
		emit_encode_expr(cb, te.inner, var_n, s_mod, pol, depth + 1)
		m.cb_str(cb, ")")
	case .Map:
		var_n := depth_var(cb.ctx, "mv", depth)
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".encodeMap(")
		m.cb_str(cb, expr_src)
		m.cb_str(cb, ", ")
		m.cb_str(cb, var_n)
		m.cb_str(cb, " => ")
		emit_encode_expr(cb, te.inner, var_n, s_mod, pol, depth + 1)
		m.cb_str(cb, ")")
	case .Named:
		m.cb_str(cb, "(")
		m.cb_str(cb, expr_src)
		m.cb_str(cb, ").")
		m.cb_str(cb, policy_method_name(pol))
		m.cb_str(cb, "()")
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
	case .Option, .List, .Map, .Secret, .Named:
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
	if eff_te == nil {
		return 0
	}
	cnt := 0
	if eff_te.kind == .String {
		if sa.non_empty { cnt += 1 }
		if sa.has_min_len { cnt += 1 }
		if sa.has_max_len { cnt += 1 }
		if sa.has_pattern { cnt += 1 }
		if sa.is_email { cnt += 1 }
		if sa.is_uuid_v4 { cnt += 1 }
	} else if eff_te.kind == .Int || eff_te.kind == .Float {
		if sa.has_min { cnt += 1 }
		if sa.has_max { cnt += 1 }
	}
	return cnt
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
) {
	check_val := val_expr
	eff_te := te
	if eff_te != nil && eff_te.kind == .Secret {
		check_val = strings.concatenate({"(", val_expr, ").exposePrivate()"}, cb.ctx.arena)
		eff_te = eff_te.inner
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
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".regexMatch(")
			m.cb_quoted(cb, sa.pattern)
			m.cb_str(cb, ", ")
			m.cb_str(cb, check_val)
			m.cb_line(cb, ") then")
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
			m.cb_str(cb, ".isValidEmail(")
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
			m.cb_str(cb, ".isValidUuidV4(")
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
) {
	check_val := val_expr
	eff_te := te
	if eff_te != nil && eff_te.kind == .Secret {
		check_val = strings.concatenate({"(", val_expr, ").exposePrivate()"}, cb.ctx.arena)
		eff_te = eff_te.inner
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
			m.cb_str(cb, errs_var)
			m.cb_str(cb, " = ")
			m.cb_str(cb, errs_var)
			m.cb_str(cb, ".push(")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".SchemaError.Refinement(")
			m.cb_str(cb, path_expr)
			m.cb_line(cb, ", \"nonEmpty\", \"must not be empty\"))")
			m.cb_str(cb, indent)
			m.cb_line(cb, "end")
		}
		if sa.has_min_len && sa.has_max_len {
			m.cb_str(cb, indent)
			m.cb_str(cb, "clen_ = ")
			m.cb_str(cb, check_val)
			m.cb_line(cb, ".lenChars()")
			m.cb_str(cb, indent)
			m.cb_str(cb, "if clen_ < ")
			m.cb_i64(cb, sa.min_len)
			m.cb_line(cb, " then")
			m.cb_str(cb, indent)
			m.cb_str(cb, "    ")
			m.cb_str(cb, errs_var)
			m.cb_str(cb, " = ")
			m.cb_str(cb, errs_var)
			m.cb_str(cb, ".push(")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".SchemaError.Refinement(")
			m.cb_str(cb, path_expr)
			m.cb_str(cb, ", \"minLen\", \"must be at least ")
			m.cb_i64(cb, sa.min_len)
			m.cb_line(cb, " characters\"))")
			m.cb_str(cb, indent)
			m.cb_line(cb, "end")
			m.cb_str(cb, indent)
			m.cb_str(cb, "if clen_ > ")
			m.cb_i64(cb, sa.max_len)
			m.cb_line(cb, " then")
			m.cb_str(cb, indent)
			m.cb_str(cb, "    ")
			m.cb_str(cb, errs_var)
			m.cb_str(cb, " = ")
			m.cb_str(cb, errs_var)
			m.cb_str(cb, ".push(")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".SchemaError.Refinement(")
			m.cb_str(cb, path_expr)
			m.cb_str(cb, ", \"maxLen\", \"must be at most ")
			m.cb_i64(cb, sa.max_len)
			m.cb_line(cb, " characters\"))")
			m.cb_str(cb, indent)
			m.cb_line(cb, "end")
		} else {
			if sa.has_min_len {
				m.cb_str(cb, indent)
				m.cb_str(cb, "if ")
				m.cb_str(cb, check_val)
				m.cb_str(cb, ".lenChars() < ")
				m.cb_i64(cb, sa.min_len)
				m.cb_line(cb, " then")
				m.cb_str(cb, indent)
				m.cb_str(cb, "    ")
				m.cb_str(cb, errs_var)
				m.cb_str(cb, " = ")
				m.cb_str(cb, errs_var)
				m.cb_str(cb, ".push(")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".SchemaError.Refinement(")
				m.cb_str(cb, path_expr)
				m.cb_str(cb, ", \"minLen\", \"must be at least ")
				m.cb_i64(cb, sa.min_len)
				m.cb_line(cb, " characters\"))")
				m.cb_str(cb, indent)
				m.cb_line(cb, "end")
			}
			if sa.has_max_len {
				m.cb_str(cb, indent)
				m.cb_str(cb, "if ")
				m.cb_str(cb, check_val)
				m.cb_str(cb, ".lenChars() > ")
				m.cb_i64(cb, sa.max_len)
				m.cb_line(cb, " then")
				m.cb_str(cb, indent)
				m.cb_str(cb, "    ")
				m.cb_str(cb, errs_var)
				m.cb_str(cb, " = ")
				m.cb_str(cb, errs_var)
				m.cb_str(cb, ".push(")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".SchemaError.Refinement(")
				m.cb_str(cb, path_expr)
				m.cb_str(cb, ", \"maxLen\", \"must be at most ")
				m.cb_i64(cb, sa.max_len)
				m.cb_line(cb, " characters\"))")
				m.cb_str(cb, indent)
				m.cb_line(cb, "end")
			}
		}
		if sa.has_pattern {
			m.cb_str(cb, indent)
			m.cb_str(cb, "if not ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".regexMatch(")
			m.cb_quoted(cb, sa.pattern)
			m.cb_str(cb, ", ")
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
			m.cb_str(cb, ".isValidEmail(")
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
			m.cb_str(cb, ".isValidUuidV4(")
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
			m.cb_str(cb, errs_var)
			m.cb_str(cb, " = ")
			m.cb_str(cb, errs_var)
			m.cb_str(cb, ".push(")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".SchemaError.Refinement(")
			m.cb_str(cb, path_expr)
			m.cb_str(cb, ", \"min\", \"must be >= ")
			m.cb_i64(cb, sa.min_int)
			m.cb_line(cb, "\"))")
			m.cb_str(cb, indent)
			m.cb_line(cb, "end")
		}
		if sa.has_max {
			m.cb_str(cb, indent)
			m.cb_str(cb, "if ")
			m.cb_str(cb, check_val)
			m.cb_str(cb, " > ")
			m.cb_i64(cb, sa.max_int)
			m.cb_line(cb, " then")
			m.cb_str(cb, indent)
			m.cb_str(cb, "    ")
			m.cb_str(cb, errs_var)
			m.cb_str(cb, " = ")
			m.cb_str(cb, errs_var)
			m.cb_str(cb, ".push(")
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
			m.cb_str(cb, errs_var)
			m.cb_str(cb, " = ")
			m.cb_str(cb, errs_var)
			m.cb_str(cb, ".push(")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".SchemaError.Refinement(")
			m.cb_str(cb, path_expr)
			m.cb_str(cb, ", \"min\", \"must be >= ")
			cb_f64(cb, sa.min_float)
			m.cb_line(cb, "\"))")
			m.cb_str(cb, indent)
			m.cb_line(cb, "end")
		}
		if sa.has_max {
			m.cb_str(cb, indent)
			m.cb_str(cb, "if ")
			m.cb_str(cb, check_val)
			m.cb_str(cb, " > ")
			cb_f64(cb, sa.max_float)
			m.cb_line(cb, " then")
			m.cb_str(cb, indent)
			m.cb_str(cb, "    ")
			m.cb_str(cb, errs_var)
			m.cb_str(cb, " = ")
			m.cb_str(cb, errs_var)
			m.cb_str(cb, ".push(")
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
) {
	if kind == .JsonVal {
		m.cb_str(cb, indent)
		m.cb_str(cb, target_var)
		if is_secret {
			m.cb_str(cb, " = Some(")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".Secret.wrap(")
			m.cb_str(cb, raw_var)
			m.cb_line(cb, "))")
		} else {
			m.cb_str(cb, " = Some(")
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
				m.cb_str(cb, " = Some(")
				m.cb_str(cb, s_mod)
				m.cb_line(cb, ".Secret.wrap(()))")
			} else {
				m.cb_line(cb, " = Some(())")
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
	case .Unit, .JsonVal, .Option, .List, .Map, .Secret, .Named:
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
		emit_refinement_checks(cb, inner_indent, "errs", inner_te, sa, val_var, path_expr, s_mod)
	}
	m.cb_str(cb, inner_indent)
	m.cb_str(cb, target_var)
	if is_secret {
		m.cb_str(cb, " = Some(")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".Secret.wrap(")
		m.cb_str(cb, val_var)
		m.cb_line(cb, "))")
	} else {
		m.cb_str(cb, " = Some(")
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
	root_name: string,
) {
	if te == nil {
		m.cb_str(cb, "\"\\{\\}\"")
		return
	}
	if te.kind == .Secret {
		emit_json_schema_expr(cb, te.inner, sa, s_mod, seen_var, root_name)
		return
	}
	if te.kind == .Option {
		m.cb_str(cb, "\"\\{\\\"anyOf\\\":[\" ++ ")
		emit_json_schema_expr(cb, te.inner, sa, s_mod, seen_var, root_name)
		m.cb_str(cb, " ++ \",\\{\\\"type\\\":\\\"null\\\"\\}]\\}\"")
		return
	}
	if te.kind == .List {
		m.cb_str(cb, "\"\\{\\\"type\\\":\\\"array\\\",\\\"items\\\":\" ++ ")
		emit_json_schema_expr(cb, te.inner, nil, s_mod, seen_var, root_name)
		m.cb_str(cb, " ++ \"\\}\"")
		return
	}
	if te.kind == .Map {
		m.cb_str(cb, "\"\\{\\\"type\\\":\\\"object\\\",\\\"additionalProperties\\\":\" ++ ")
		emit_json_schema_expr(cb, te.inner, nil, s_mod, seen_var, root_name)
		m.cb_str(cb, " ++ \"\\}\"")
		return
	}
	if te.kind == .String {
		m.cb_str(cb, "\"\\{\\\"type\\\":\\\"string\\\"")
		if sa != nil {
			if sa.non_empty && (!sa.has_min_len || sa.min_len < 1) {
				m.cb_str(cb, ",\\\"minLength\\\":1")
			}
			if sa.has_min_len {
				m.cb_str(cb, ",\\\"minLength\\\":")
				m.cb_i64(cb, sa.min_len)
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
	if te.name == root_name {
		m.cb_str(cb, "\"\\{\\\"$ref\\\":\\\"#\\\"\\}\"")
	} else {
		m.cb_str(cb, te.name)
		m.cb_str(cb, ".jsonSchemaWith(")
		m.cb_str(cb, seen_var)
		m.cb_str(cb, ")")
	}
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

@(private = "file")
emit_export_kw :: proc(cb: ^m.Code_Builder, is_exp: bool) {
	if is_exp {
		m.cb_str(cb, "export ")
	}
}

// ============================================================================
// Struct Codec Emitter (Zero-list-alloc encoders, compact AOT AST)
// ============================================================================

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
	for f in spec.fields {
		if f.is_preserve {
			continue
		}
		if pol == .Public && f.is_secret && !f.attrs.allow_public_secret {
			continue
		}
		emitted += 1
	}
	if emitted == 0 && len(preserve_field) == 0 {
		m.cb_line(cb, "    _ = self")
		m.cb_line(cb, "    \"\\{\\}\"")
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

emit_struct_codec :: proc(ctx: ^m.Context, cb: ^m.Code_Builder, spec: ^Struct_Spec, s_mod: string) {
	m.cb_line(cb, GENERATED_MARKER)

	// 1. Logging policy: Show & formatForLog (single concat expression, ALWAYS redacts secrets!)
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

	// 2. The 4 explicit JSON serialization policies + default encodeJson
	emit_struct_policy_encoder(cb, spec, .Public, s_mod)
	if struct_policies_differ(spec) {
		emit_struct_policy_encoder(cb, spec, .Private, s_mod)
		emit_struct_policy_encoder(cb, spec, .Database, s_mod)
		emit_struct_policy_encoder(cb, spec, .Wire, s_mod)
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

	// 3. decodeAt (single-pass multi-error collection + aliases + defaults + refinements + unknown field policy)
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
	m.cb_str(cb, "    entries = ")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".expectObj(raw, path)")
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
			m.cb_str(cb, ".JsonVal> = ")
			m.cb_str(cb, s_mod)
			m.cb_line(cb, ".extractPreservedFields(entries, knownKeys)")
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
		dec_te := f.type_expr.inner if is_opt else f.type_expr
		prim_kind, prim_secret, prim_inner_te, is_fast_prim := classify_fast_prim(dec_te)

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

		if is_opt {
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
			m.cb_line(cb, " = None")
			m.cb_line(cb, "            else")
			if is_fast_prim {
				fa := f.attrs
				emit_fast_prim_decode(
					cb, "                ", prim_kind, prim_secret, prim_inner_te, &fa,
					raw_n, val_n, tgt_n, lazy_path_expr, s_mod, true,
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
				emit_refinement_checks(cb, "                        ", "errs", f.type_expr.inner, &fa, val_n, path_n, s_mod)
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
					raw_n, val_n, tgt_n, lazy_path_expr, s_mod, false,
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
				emit_refinement_checks(cb, "                    ", "errs", f.type_expr, &fa, val_n, path_n, s_mod)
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
	m.cb_str(cb, "    ")
	m.cb_str(cb, spec.name)
	m.cb_line(cb, " {")
	for f in spec.fields {
		m.cb_str(cb, "        ")
		m.cb_str(cb, f.name)
		m.cb_str(cb, ": f_")
		m.cb_str(cb, f.name)
		if f.is_preserve || (f.type_expr != nil && f.type_expr.kind == .Option) {
			m.cb_line(cb, ",")
		} else {
			m.cb_line(cb, ".unwrap(),")
		}
	}
	m.cb_line(cb, "    }")
	m.cb_line(cb, "end\n")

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
	m.cb_str(cb, "    errs: List<")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".SchemaError> = []")

	for f in spec.fields {
		if f.is_preserve {
			m.cb_str(cb, "    f_")
			m.cb_str(cb, f.name)
			m.cb_str(cb, ": Map<String, ")
			m.cb_str(cb, s_mod)
			m.cb_line(cb, ".JsonVal> = [:]")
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
		m.cb_str(cb, "    k_")
		m.cb_str(cb, f.name)
		m.cb_str(cb, " = ")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".joinPath(prefix, ")
		m.cb_quoted(cb, f.wire_name)
		m.cb_line(cb, ")")

		path_n := strings.concatenate({"k_", f.name}, ctx.arena)
		if f.type_expr != nil && f.type_expr.kind == .Named {
			m.cb_str(cb, "    match ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".tryDecode(=> ")
			m.cb_str(cb, f.type_expr.name)
			m.cb_str(cb, ".decodeStringTreeAt(params, ")
			m.cb_str(cb, path_n)
			m.cb_line(cb, ")) with")
			m.cb_str(cb, "        ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".DecodeStep.OkVal(v_")
			m.cb_str(cb, f.name)
			m.cb_str(cb, ") then f_")
			m.cb_str(cb, f.name)
			m.cb_str(cb, " = Some(v_")
			m.cb_str(cb, f.name)
			m.cb_line(cb, ")")
			m.cb_str(cb, "        ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".DecodeStep.ErrVal(e_")
			m.cb_str(cb, f.name)
			m.cb_line(cb, ") then")
			if len(f.default_src) > 0 {
				m.cb_str(cb, "            _ = e_")
				m.cb_line(cb, f.name)
				m.cb_str(cb, "            f_")
				m.cb_str(cb, f.name)
				m.cb_str(cb, " = Some(")
				m.cb_str(cb, f.default_src)
				m.cb_line(cb, ")")
			} else {
				m.cb_str(cb, "            errs = ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".appendErr(errs, e_")
				m.cb_str(cb, f.name)
				m.cb_line(cb, ")")
			}
			m.cb_line(cb, "    end")
			continue
		}

		if len(f.attrs.aliases) == 0 {
			m.cb_str(cb, "    match params.get(")
			m.cb_str(cb, path_n)
			m.cb_line(cb, ") with")
		} else {
			m.cb_str(cb, "    match ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".lookupParam(params, ")
			m.cb_str(cb, path_n)
			m.cb_str(cb, ", [")
			for al, ai in f.attrs.aliases {
				if ai > 0 { m.cb_str(cb, ", ") }
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".joinPath(prefix, ")
				m.cb_quoted(cb, al)
				m.cb_str(cb, ")")
			}
			m.cb_line(cb, "]) with")
		}

		if f.type_expr != nil && f.type_expr.kind == .Option {
			m.cb_line(cb, "        None then ()")
			m.cb_str(cb, "        Some(s_")
			m.cb_str(cb, f.name)
			m.cb_line(cb, ") then")
			s_n := strings.concatenate({"s_", f.name}, ctx.arena)
			if f.type_expr.inner != nil && f.type_expr.inner.kind == .String {
				fa := f.attrs
				emit_refinement_checks(cb, "            ", "errs", f.type_expr.inner, &fa, s_n, path_n, s_mod)
				m.cb_str(cb, "            f_")
				m.cb_str(cb, f.name)
				m.cb_str(cb, " = Some(")
				m.cb_str(cb, s_n)
				m.cb_line(cb, ")")
			} else {
				m.cb_str(cb, "            match ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".tryDecode(=> ")
				emit_str_value_decode(cb, f.type_expr.inner, s_n, path_n, s_mod, 0)
				m.cb_line(cb, ") with")
				m.cb_str(cb, "                ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".DecodeStep.OkVal(v_")
				m.cb_str(cb, f.name)
				m.cb_line(cb, ") then")
				val_n := strings.concatenate({"v_", f.name}, ctx.arena)
				fa := f.attrs
				emit_refinement_checks(cb, "                    ", "errs", f.type_expr.inner, &fa, val_n, path_n, s_mod)
				m.cb_str(cb, "                    f_")
				m.cb_str(cb, f.name)
				m.cb_str(cb, " = Some(")
				m.cb_str(cb, val_n)
				m.cb_line(cb, ")")
				m.cb_str(cb, "                ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".DecodeStep.ErrVal(e_")
				m.cb_str(cb, f.name)
				m.cb_str(cb, ") then errs = ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".appendErr(errs, e_")
				m.cb_str(cb, f.name)
				m.cb_line(cb, ")")
				m.cb_line(cb, "            end")
			}
		} else {
			if len(f.default_src) > 0 {
				m.cb_str(cb, "        None then f_")
				m.cb_str(cb, f.name)
				m.cb_str(cb, " = Some(")
				m.cb_str(cb, f.default_src)
				m.cb_line(cb, ")")
			} else {
				m.cb_str(cb, "        None then errs = errs.push(")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".SchemaError.MissingField(prefix, ")
				m.cb_quoted(cb, f.wire_name)
				m.cb_line(cb, "))")
			}
			m.cb_str(cb, "        Some(s_")
			m.cb_str(cb, f.name)
			m.cb_line(cb, ") then")
			s_n := strings.concatenate({"s_", f.name}, ctx.arena)
			if f.type_expr != nil && f.type_expr.kind == .String {
				fa := f.attrs
				emit_refinement_checks(cb, "            ", "errs", f.type_expr, &fa, s_n, path_n, s_mod)
				m.cb_str(cb, "            f_")
				m.cb_str(cb, f.name)
				m.cb_str(cb, " = Some(")
				m.cb_str(cb, s_n)
				m.cb_line(cb, ")")
			} else {
				m.cb_str(cb, "            match ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".tryDecode(=> ")
				emit_str_value_decode(cb, f.type_expr, s_n, path_n, s_mod, 0)
				m.cb_line(cb, ") with")
				m.cb_str(cb, "                ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".DecodeStep.OkVal(v_")
				m.cb_str(cb, f.name)
				m.cb_line(cb, ") then")
				val_n := strings.concatenate({"v_", f.name}, ctx.arena)
				fa := f.attrs
				emit_refinement_checks(cb, "                    ", "errs", f.type_expr, &fa, val_n, path_n, s_mod)
				m.cb_str(cb, "                    f_")
				m.cb_str(cb, f.name)
				m.cb_str(cb, " = Some(")
				m.cb_str(cb, val_n)
				m.cb_line(cb, ")")
				m.cb_str(cb, "                ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".DecodeStep.ErrVal(e_")
				m.cb_str(cb, f.name)
				m.cb_str(cb, ") then errs = ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".appendErr(errs, e_")
				m.cb_str(cb, f.name)
				m.cb_line(cb, ")")
				m.cb_line(cb, "            end")
			}
		}
		m.cb_line(cb, "    end")
	}

	m.cb_line(cb, "    if errs.len() > 0 then")
	m.cb_str(cb, "        ")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".failErrors(errs)")
	m.cb_line(cb, "    end")
	m.cb_str(cb, "    ")
	m.cb_str(cb, spec.name)
	m.cb_line(cb, " {")
	for f in spec.fields {
		m.cb_str(cb, "        ")
		m.cb_str(cb, f.name)
		m.cb_str(cb, ": f_")
		m.cb_str(cb, f.name)
		if f.is_preserve || (f.type_expr != nil && f.type_expr.kind == .Option) {
			m.cb_line(cb, ",")
		} else {
			m.cb_line(cb, ".unwrap(),")
		}
	}
	m.cb_line(cb, "    }")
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

	// 6. Pure string JSON Schema 2020-12 emitter (single concat expression, zero list alloc!)
	emit_export_kw(cb, spec.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, spec.name)
	m.cb_line(cb, ".jsonSchemaWith(seen: List<String>) -> String")
	m.cb_str(cb, "    if seen.contains(")
	m.cb_quoted(cb, spec.name)
	m.cb_line(cb, ") then")
	m.cb_str(cb, "        return \"\\{\\\"$ref\\\":\\\"#/$defs/")
	m.cb_str(cb, spec.name)
	m.cb_line(cb, "\\\"\\}\"")
	m.cb_line(cb, "    end")
	m.cb_str(cb, "    nextSeen = seen.push(")
	m.cb_quoted(cb, spec.name)
	m.cb_line(cb, ")")
	m.cb_line(cb, "    _ = nextSeen")
	m.cb_str(cb, "    head = if seen.len() == 0 then \"\\\"$schema\\\":\\\"https://json-schema.org/draft/2020-12/schema\\\",\" else \"\" end\n")
	m.cb_str(cb, "    \"\\{\" ++ head ++ \"\\\"title\\\":\\\"")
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
		emit_json_schema_expr(cb, f.type_expr, &fa, s_mod, "nextSeen", spec.name)
		p_emitted += 1
	}
	m.cb_str(cb, " ++ \"\\}")
	r_emitted := 0
	for f in spec.fields {
		if f.is_preserve { continue }
		if spec.default_policy == .Public && f.is_secret && !f.attrs.allow_public_secret {
			continue
		}
		if len(f.default_src) == 0 && (f.type_expr == nil || f.type_expr.kind != .Option) {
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
	m.cb_line(cb, "\\}\"")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, spec.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, spec.name)
	m.cb_line(cb, ".jsonSchema() -> String")
	m.cb_str(cb, "    ")
	m.cb_str(cb, spec.name)
	m.cb_line(cb, ".jsonSchemaWith([])")
	m.cb_line(cb, "end\n")

	// 7. First-class Codec<T> bundles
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
	m.cb_str(cb, "    { encodeJson: x => x.encodePrivateJson(), decodeJson: s => ")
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
	m.cb_str(cb, ".dbCodec() -> ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".Codec<")
	m.cb_str(cb, spec.name)
	m.cb_line(cb, ">")
	m.cb_str(cb, "    { encodeJson: x => x.encodeDbJson(), decodeJson: s => ")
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
	m.cb_str(cb, ".wireCodec() -> ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".Codec<")
	m.cb_str(cb, spec.name)
	m.cb_line(cb, ">")
	m.cb_str(cb, "    { encodeJson: x => x.encodeWireJson(), decodeJson: s => ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".decodeJson(s), decodeForm: m => ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".decodeStringTree(m), jsonSchema: => ")
	m.cb_str(cb, spec.name)
	m.cb_line(cb, ".jsonSchema() }")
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
				pls[pi] = Enum_Payload_Spec{
					name      = m.ast_text(ctx, pref),
					is_named  = true,
					type_expr = parse_field_type_expr(ctx, ty_ref),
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
		ctors[ci] = Enum_Ctor_Spec{
			name            = c.name,
			tag_name        = tname,
			payloads        = pls,
			has_http_status = ca.has_http_status,
			http_status     = ca.http_status,
		}
	}

	emit_enum_policy_encoder(cb, ev.name, ev.is_exported, ctors, .Public, s_mod)
	if enum_policies_differ(ctors) {
		emit_enum_policy_encoder(cb, ev.name, ev.is_exported, ctors, .Private, s_mod)
		emit_enum_policy_encoder(cb, ev.name, ev.is_exported, ctors, .Database, s_mod)
		emit_enum_policy_encoder(cb, ev.name, ev.is_exported, ctors, .Wire, s_mod)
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
					cb, "                ", prim_kind, prim_secret, prim_inner_te, nil,
					rv_n, okv_n, tgt_n, m.cb_string(&lp_cb), s_mod, false,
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
				m.cb_str(cb, ".DecodeStep.OkVal(okv) then v")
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

	// Compact single-expression JSON Schema 2020-12
	emit_export_kw(cb, ev.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, ev.name)
	m.cb_line(cb, ".jsonSchemaWith(seen: List<String>) -> String")
	m.cb_str(cb, "    if seen.contains(")
	m.cb_quoted(cb, ev.name)
	m.cb_line(cb, ") then")
	m.cb_str(cb, "        return \"\\{\\\"$ref\\\":\\\"#/$defs/")
	m.cb_str(cb, ev.name)
	m.cb_line(cb, "\\\"\\}\"")
	m.cb_line(cb, "    end")
	m.cb_str(cb, "    nextSeen = seen.push(")
	m.cb_quoted(cb, ev.name)
	m.cb_line(cb, ")")
	m.cb_line(cb, "    _ = nextSeen")
	m.cb_str(cb, "    head = if seen.len() == 0 then \"\\\"$schema\\\":\\\"https://json-schema.org/draft/2020-12/schema\\\",\" else \"\" end\n")
	m.cb_str(cb, "    \"\\{\" ++ head ++ \"\\\"title\\\":\\\"")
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
			emit_json_schema_expr(cb, pl.type_expr, nil, s_mod, "nextSeen", ev.name)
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
	m.cb_line(cb, " ++ \"]\\}\"")
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, ev.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, ev.name)
	m.cb_line(cb, ".jsonSchema() -> String")
	m.cb_str(cb, "    ")
	m.cb_str(cb, ev.name)
	m.cb_line(cb, ".jsonSchemaWith([])")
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
	da := parse_decl_schema_attrs(ctx, dv.attrs)
	base_te := parse_field_type_expr(ctx, dv.base_ref)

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
		emit_single_refinement_fail(cb, "    ", base_te, &da, "raw", "path", s_mod)
	} else if ref_cnt > 1 {
		m.cb_str(cb, "    errs: List<")
		m.cb_str(cb, s_mod)
		m.cb_line(cb, ".SchemaError> = []")
		emit_refinement_checks(cb, "    ", "errs", base_te, &da, "raw", "path", s_mod)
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
	m.cb_line(cb, ".jsonSchemaWith(seen: List<String>) -> String")
	m.cb_line(cb, "    _ = seen")
	m.cb_str(cb, "    ")
	emit_json_schema_expr(cb, base_te, &da, s_mod, "seen", dv.name)
	m.cb_byte(cb, '\n')
	m.cb_line(cb, "end\n")

	emit_export_kw(cb, dv.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, dv.name)
	m.cb_line(cb, ".jsonSchema() -> String")
	m.cb_str(cb, "    ")
	m.cb_str(cb, dv.name)
	m.cb_line(cb, ".jsonSchemaWith([])")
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
