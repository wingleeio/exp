package schema_macros

import "core:strings"
import m "exp_sdk:exp_macro"

// ============================================================================
// JS Target Specialized Fast-Path Decoders (Gated strictly on m.target_emit_js)
// Zero JsonVal AST, zero TextEncoder, zero errs list, zero tryDecode closures
// on the happy path; returns None on any error/edge case so callers fall back
// to canonical decodeAt(parseJson(s), "", opts) for 100% identical SchemaError!
// ============================================================================

@(private = "file")
is_js_obj_proto_key :: proc(k: string) -> bool {
	switch k {
	case "toString", "valueOf", "constructor", "hasOwnProperty",
		"isPrototypeOf", "propertyIsEnumerable", "toLocaleString", "__proto__":
		return true
	}
	return false
}

@(private = "file")
type_contains_json_val :: proc(te: ^Type_Expr) -> bool {
	if te == nil {
		return false
	}
	if te.kind == .JsonVal {
		return true
	}
	return type_contains_json_val(te.inner)
}

@(private = "file")
emit_js_refinement_guard :: proc(
	cb: ^m.Code_Builder,
	indent: string,
	te: ^Type_Expr,
	sa: ^Schema_Attrs,
	val_expr: string,
	s_mod: string,
	hoisted_re_var := "",
) {
	if sa == nil {
		return
	}
	check_val := val_expr
	eff_te := te
	if eff_te != nil && eff_te.kind == .Secret {
		check_val = strings.concatenate({"(", val_expr, ").exposePrivate()"}, cb.ctx.arena)
		eff_te = eff_te.inner
	}
	if eff_te != nil && eff_te.kind == .String {
		if sa.non_empty {
			m.cb_str(cb, indent)
			m.cb_str(cb, "if ")
			m.cb_str(cb, check_val)
			m.cb_line(cb, ".trim().isEmpty() then return None end")
		}
		if sa.has_min_len && sa.has_max_len {
			m.cb_str(cb, indent)
			m.cb_str(cb, "clen_ = ")
			m.cb_str(cb, check_val)
			m.cb_line(cb, ".lenChars()")
			m.cb_str(cb, indent)
			m.cb_str(cb, "if clen_ < ")
			m.cb_i64(cb, sa.min_len)
			m.cb_str(cb, " or clen_ > ")
			m.cb_i64(cb, sa.max_len)
			m.cb_line(cb, " then return None end")
		} else {
			if sa.has_min_len {
				m.cb_str(cb, indent)
				m.cb_str(cb, "if ")
				m.cb_str(cb, check_val)
				m.cb_str(cb, ".lenChars() < ")
				m.cb_i64(cb, sa.min_len)
				m.cb_line(cb, " then return None end")
			}
			if sa.has_max_len {
				m.cb_str(cb, indent)
				m.cb_str(cb, "if ")
				m.cb_str(cb, check_val)
				m.cb_str(cb, ".lenChars() > ")
				m.cb_i64(cb, sa.max_len)
				m.cb_line(cb, " then return None end")
			}
		}
		if sa.has_pattern {
			m.cb_str(cb, indent)
			if len(hoisted_re_var) > 0 {
				m.cb_str(cb, "if not ")
				m.cb_str(cb, hoisted_re_var)
				m.cb_str(cb, ".test(")
				m.cb_str(cb, check_val)
				m.cb_line(cb, ") then return None end")
			} else {
				m.cb_str(cb, "if not ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".regexMatch(")
				m.cb_quoted(cb, sa.pattern)
				m.cb_str(cb, ", ")
				m.cb_str(cb, check_val)
				m.cb_line(cb, ") then return None end")
			}
		}
		if sa.is_email {
			m.cb_str(cb, indent)
			m.cb_str(cb, "if not ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".jsIsValidEmail(")
			m.cb_str(cb, check_val)
			m.cb_line(cb, ") then return None end")
		}
		if sa.is_uuid_v4 {
			m.cb_str(cb, indent)
			m.cb_str(cb, "if not ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".jsIsValidUuidV4(")
			m.cb_str(cb, check_val)
			m.cb_line(cb, ") then return None end")
		}
	} else if eff_te != nil && (eff_te.kind == .List || eff_te.kind == .Map) {
		if sa.non_empty {
			m.cb_str(cb, indent)
			m.cb_str(cb, "if ")
			m.cb_str(cb, check_val)
			m.cb_line(cb, ".isEmpty() then return None end")
		}
		if sa.has_min_len && sa.has_max_len {
			m.cb_str(cb, indent)
			m.cb_str(cb, "clen_ = ")
			m.cb_str(cb, check_val)
			m.cb_line(cb, ".len()")
			m.cb_str(cb, indent)
			m.cb_str(cb, "if clen_ < ")
			m.cb_i64(cb, sa.min_len)
			m.cb_str(cb, " or clen_ > ")
			m.cb_i64(cb, sa.max_len)
			m.cb_line(cb, " then return None end")
		} else {
			if sa.has_min_len {
				m.cb_str(cb, indent)
				m.cb_str(cb, "if ")
				m.cb_str(cb, check_val)
				m.cb_str(cb, ".len() < ")
				m.cb_i64(cb, sa.min_len)
				m.cb_line(cb, " then return None end")
			}
			if sa.has_max_len {
				m.cb_str(cb, indent)
				m.cb_str(cb, "if ")
				m.cb_str(cb, check_val)
				m.cb_str(cb, ".len() > ")
				m.cb_i64(cb, sa.max_len)
				m.cb_line(cb, " then return None end")
			}
		}
	} else if eff_te != nil && eff_te.kind == .Int {
		if sa.has_min {
			m.cb_str(cb, indent)
			m.cb_str(cb, "if ")
			m.cb_str(cb, check_val)
			m.cb_str(cb, " < ")
			m.cb_i64(cb, sa.min_int)
			m.cb_line(cb, " then return None end")
		}
		if sa.has_max {
			m.cb_str(cb, indent)
			m.cb_str(cb, "if ")
			m.cb_str(cb, check_val)
			m.cb_str(cb, " > ")
			m.cb_i64(cb, sa.max_int)
			m.cb_line(cb, " then return None end")
		}
	} else if eff_te != nil && eff_te.kind == .Float {
		if sa.has_min {
			m.cb_str(cb, indent)
			m.cb_str(cb, "if ")
			m.cb_str(cb, check_val)
			m.cb_str(cb, " < ")
			cb_f64(cb, sa.min_float)
			m.cb_line(cb, " then return None end")
		}
		if sa.has_max {
			m.cb_str(cb, indent)
			m.cb_str(cb, "if ")
			m.cb_str(cb, check_val)
			m.cb_str(cb, " > ")
			cb_f64(cb, sa.max_float)
			m.cb_line(cb, " then return None end")
		}
	}
	for rf in sa.refinements {
		m.cb_str(cb, indent)
		m.cb_str(cb, "if not ")
		m.cb_str(cb, rf.fn_name)
		m.cb_byte(cb, '(')
		m.cb_str(cb, check_val)
		m.cb_line(cb, ") then return None end")
	}
}

// Emit a pure expression of type `Option<te>` decoding `val_expr: JsVal`
@(private = "file")
emit_js_val_decode_expr :: proc(
	cb: ^m.Code_Builder,
	te: ^Type_Expr,
	val_expr: string,
	s_mod: string,
	depth := 0,
) {
	if te == nil {
		m.cb_str(cb, "None")
		return
	}
	switch te.kind {
	case .String:
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".jsDecodeStrVal(")
		m.cb_str(cb, val_expr)
		m.cb_byte(cb, ')')
	case .Int:
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".jsDecodeIntVal(")
		m.cb_str(cb, val_expr)
		m.cb_byte(cb, ')')
	case .Float:
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".jsDecodeFloatVal(")
		m.cb_str(cb, val_expr)
		m.cb_byte(cb, ')')
	case .Bool:
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".jsDecodeBoolVal(")
		m.cb_str(cb, val_expr)
		m.cb_byte(cb, ')')
	case .Unit:
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".jsDecodeUnitVal(")
		m.cb_str(cb, val_expr)
		m.cb_byte(cb, ')')
	case .JsonVal:
		m.cb_str(cb, "None")
	case .Secret:
		sv := js_depth_var(cb.ctx, "jsv_", depth)
		m.cb_str(cb, "(match ")
		emit_js_val_decode_expr(cb, te.inner, val_expr, s_mod, depth + 1)
		m.cb_str(cb, " with\n        Some(")
		m.cb_str(cb, sv)
		m.cb_str(cb, ") then Some(")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".Secret.wrap(")
		m.cb_str(cb, sv)
		m.cb_str(cb, "))\n        None then None\n    end)")
	case .Option:
		ov := js_depth_var(cb.ctx, "jov_", depth)
		m.cb_str(cb, "(if ")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".jsIsNull(")
		m.cb_str(cb, val_expr)
		m.cb_str(cb, ") then Some(None) else (match ")
		emit_js_val_decode_expr(cb, te.inner, val_expr, s_mod, depth + 1)
		m.cb_str(cb, " with\n        Some(")
		m.cb_str(cb, ov)
		m.cb_str(cb, ") then Some(Some(")
		m.cb_str(cb, ov)
		m.cb_str(cb, "))\n        None then None\n    end) end)")
	case .Patch:
		pv := js_depth_var(cb.ctx, "jpv_", depth)
		m.cb_str(cb, "(if ")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".jsIsNull(")
		m.cb_str(cb, val_expr)
		m.cb_str(cb, ") then Some(")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".Patch.Clear) else (match ")
		emit_js_val_decode_expr(cb, te.inner, val_expr, s_mod, depth + 1)
		m.cb_str(cb, " with\n        Some(")
		m.cb_str(cb, pv)
		m.cb_str(cb, ") then Some(")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".Patch.Set(")
		m.cb_str(cb, pv)
		m.cb_str(cb, "))\n        None then None\n    end) end)")
	case .List:
		if te.inner != nil && te.inner.kind == .String {
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".jsDecodeStrListVal(")
			m.cb_str(cb, val_expr)
			m.cb_byte(cb, ')')
		} else if te.inner != nil && te.inner.kind == .Int {
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".jsDecodeIntListVal(")
			m.cb_str(cb, val_expr)
			m.cb_byte(cb, ')')
		} else {
			ev := js_depth_var(cb.ctx, "jel_", depth)
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".jsDecodeListVal(")
			m.cb_str(cb, val_expr)
			m.cb_str(cb, ", ")
			m.cb_str(cb, ev)
			m.cb_str(cb, " => ")
			emit_js_val_decode_expr(cb, te.inner, ev, s_mod, depth + 1)
			m.cb_byte(cb, ')')
		}
	case .Map:
		if te.inner != nil && te.inner.kind == .String {
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".jsDecodeStrMapVal(")
			m.cb_str(cb, val_expr)
			m.cb_byte(cb, ')')
		} else {
			mv := js_depth_var(cb.ctx, "jmv_", depth)
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".jsDecodeMapVal(")
			m.cb_str(cb, val_expr)
			m.cb_str(cb, ", ")
			m.cb_str(cb, mv)
			m.cb_str(cb, " => ")
			emit_js_val_decode_expr(cb, te.inner, mv, s_mod, depth + 1)
			m.cb_byte(cb, ')')
		}
	case .Named:
		if type_is_instant(te) {
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".jsDecodeInstantVal(")
			m.cb_str(cb, val_expr)
			m.cb_byte(cb, ')')
		} else {
			m.cb_str(cb, te.name)
			m.cb_str(cb, ".decodeJsVal(")
			m.cb_str(cb, val_expr)
			m.cb_byte(cb, ')')
		}
	}
}

@(private = "file")
js_depth_var :: proc(ctx: ^m.Context, prefix: string, depth: int) -> string {
	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, 16)
	m.cb_str(&cb, prefix)
	m.cb_i64(&cb, i64(depth))
	return m.cb_string(&cb)
}

// Inline decode of `raw_var: JsVal` into `out_var` (already non-undefined) returning None on mismatch
@(private = "file")
emit_js_inline_decode_into :: proc(
	cb: ^m.Code_Builder,
	indent: string,
	te: ^Type_Expr,
	raw_var: string,
	out_var: string,
	s_mod: string,
	assign_existing := false,
) {
	if te == nil {
		m.cb_str(cb, indent)
		m.cb_line(cb, "return None")
		return
	}
	is_sec := te.kind == .Secret
	inner := te.inner if is_sec else te
	target := strings.concatenate({out_var, "_raw"}, cb.ctx.arena) if is_sec else out_var
	_ = assign_existing

	if inner != nil && inner.kind == .String {
		m.cb_str(cb, indent)
		m.cb_str(cb, "if not ")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".jsIsStr(")
		m.cb_str(cb, raw_var)
		m.cb_line(cb, ") then return None end")
		m.cb_str(cb, indent)
		m.cb_str(cb, target)
		m.cb_str(cb, " = ")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".jsAsString(")
		m.cb_str(cb, raw_var)
		m.cb_line(cb, ")")
	} else if inner != nil && inner.kind == .Int {
		m.cb_str(cb, indent)
		m.cb_str(cb, "if not ")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".jsIsSafeInt(")
		m.cb_str(cb, raw_var)
		m.cb_line(cb, ") then return None end")
		m.cb_str(cb, indent)
		m.cb_str(cb, target)
		m.cb_str(cb, " = ")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".jsAsInt(")
		m.cb_str(cb, raw_var)
		m.cb_line(cb, ") + 0")
	} else if inner != nil && inner.kind == .Float {
		m.cb_str(cb, indent)
		m.cb_str(cb, "if not ")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".jsIsFiniteNum(")
		m.cb_str(cb, raw_var)
		m.cb_line(cb, ") then return None end")
		m.cb_str(cb, indent)
		m.cb_str(cb, target)
		m.cb_str(cb, " = ")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".jsAsFloat(")
		m.cb_str(cb, raw_var)
		m.cb_line(cb, ")")
	} else if inner != nil && inner.kind == .Bool {
		m.cb_str(cb, indent)
		m.cb_str(cb, "if not ")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".jsIsBool(")
		m.cb_str(cb, raw_var)
		m.cb_line(cb, ") then return None end")
		m.cb_str(cb, indent)
		m.cb_str(cb, target)
		m.cb_str(cb, " = ")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".jsAsBool(")
		m.cb_str(cb, raw_var)
		m.cb_line(cb, ")")
	} else if inner != nil && inner.kind == .Unit {
		m.cb_str(cb, indent)
		m.cb_str(cb, "if not ")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".jsIsNull(")
		m.cb_str(cb, raw_var)
		m.cb_line(cb, ") then return None end")
		m.cb_str(cb, indent)
		m.cb_str(cb, target)
		m.cb_line(cb, " = ()")
	} else {
		m.cb_str(cb, indent)
		m.cb_str(cb, target)
		m.cb_str(cb, " = match ")
		emit_js_val_decode_expr(cb, inner, raw_var, s_mod, 0)
		m.cb_line(cb, " with")
		m.cb_str(cb, indent)
		m.cb_line(cb, "    Some(dv_) then dv_")
		m.cb_str(cb, indent)
		m.cb_line(cb, "    None then return None")
		m.cb_str(cb, indent)
		m.cb_line(cb, "end")
	}

	if is_sec {
		m.cb_str(cb, indent)
		m.cb_str(cb, out_var)
		m.cb_str(cb, " = ")
		m.cb_str(cb, s_mod)
		m.cb_str(cb, ".Secret.wrap(")
		m.cb_str(cb, target)
		m.cb_line(cb, ")")
	}
}

emit_js_struct_fast :: proc(
	ctx: ^m.Context,
	cb: ^m.Code_Builder,
	spec: ^Struct_Spec,
	s_mod: string,
	has_preserve: bool,
) {
	can_fast := !has_preserve
	if can_fast {
		for f in spec.fields {
			if type_contains_json_val(f.type_expr) {
				can_fast = false
				break
			}
			if is_js_obj_proto_key(f.wire_name) {
				can_fast = false
				break
			}
			for al in f.attrs.aliases {
				if is_js_obj_proto_key(al) {
					can_fast = false
					break
				}
			}
			if !can_fast { break }
		}
	}

	emit_export_kw(cb, spec.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, spec.name)
	m.cb_str(cb, ".decodeJsVal(obj: ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".JsVal) -> Option<")
	m.cb_str(cb, spec.name)
	m.cb_line(cb, ">")
	if !can_fast {
		m.cb_line(cb, "    _ = obj")
		m.cb_line(cb, "    None")
		m.cb_line(cb, "end\n")
		return
	}
	m.cb_str(cb, "    if not ")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".jsIsPlainObj(obj) then return None end")
	if len(spec.fields) == 0 && len(spec.migrations) == 0 {
		m.cb_line(cb, "    _ = obj")
	}
		if len(spec.migrations) > 0 {
			has_v0 := false
			for mg in spec.migrations {
				if mg.from_version == 0 { has_v0 = true }
			}
			m.cb_str(cb, "    vv_ = ")
			m.cb_str(cb, s_mod)
			m.cb_line(cb, ".jsProp(obj, \"_v\")")
			if has_v0 {
				m.cb_str(cb, "    if ")
				m.cb_str(cb, s_mod)
				m.cb_line(cb, ".jsIsUndef(vv_) then return None end")
			}
			m.cb_str(cb, "    if not ")
			m.cb_str(cb, s_mod)
			m.cb_line(cb, ".jsIsUndef(vv_) then")
			m.cb_str(cb, "        if not ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".jsIsSafeInt(vv_) or ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".jsAsInt(vv_) != ")
			m.cb_i64(cb, spec.version)
			m.cb_line(cb, " then return None end")
			m.cb_line(cb, "    end")
		}

		for f in spec.fields {
			if f.is_preserve { continue }
			is_opt := f.type_expr != nil && f.type_expr.kind == .Option
			is_patch := f.type_expr != nil && f.type_expr.kind == .Patch
			dec_te := f.type_expr.inner if (is_opt || is_patch) else f.type_expr
			fa := f.attrs
			re_var := js_struct_field_re_var(ctx, spec.name, f.name) if fa.has_pattern else ""
			rv_n := strings.concatenate({"rv_", f.name}, ctx.arena)
			fv_n := strings.concatenate({"f_", f.name}, ctx.arena)

			m.cb_str(cb, "    ")
			m.cb_str(cb, rv_n)
			m.cb_str(cb, " = ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".jsProp(obj, ")
			m.cb_quoted(cb, f.wire_name)
			m.cb_line(cb, ")")
			for al in f.attrs.aliases {
				m.cb_str(cb, "    if ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".jsIsUndef(")
				m.cb_str(cb, rv_n)
				m.cb_str(cb, ") then ")
				m.cb_str(cb, rv_n)
				m.cb_str(cb, " = ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".jsProp(obj, ")
				m.cb_quoted(cb, al)
				m.cb_line(cb, ") end")
			}

			if is_patch {
				m.cb_str(cb, "    ")
				m.cb_str(cb, fv_n)
				m.cb_str(cb, ": ")
				m.cb_str(cb, f.type_expr.raw_src)
				m.cb_str(cb, " = ")
				m.cb_str(cb, s_mod)
				m.cb_line(cb, ".Patch.Unchanged")
				m.cb_str(cb, "    if not ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".jsIsUndef(")
				m.cb_str(cb, rv_n)
				m.cb_line(cb, ") then")
				m.cb_str(cb, "        if not ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".jsIsNull(")
				m.cb_str(cb, rv_n)
				m.cb_line(cb, ") then")
				pv_n := strings.concatenate({"pv_", f.name}, ctx.arena)
				emit_js_inline_decode_into(cb, "            ", dec_te, rv_n, pv_n, s_mod)
				emit_js_refinement_guard(cb, "            ", dec_te, &fa, pv_n, s_mod, re_var)
				m.cb_str(cb, "            ")
				m.cb_str(cb, fv_n)
				m.cb_str(cb, " = ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".Patch.Set(")
				m.cb_str(cb, pv_n)
				m.cb_line(cb, ")")
				m.cb_line(cb, "        else")
				m.cb_str(cb, "            ")
				m.cb_str(cb, fv_n)
				m.cb_str(cb, " = ")
				m.cb_str(cb, s_mod)
				m.cb_line(cb, ".Patch.Clear")
				m.cb_line(cb, "        end")
				m.cb_line(cb, "    end")
			} else if is_opt {
				m.cb_str(cb, "    ")
				m.cb_str(cb, fv_n)
				m.cb_str(cb, ": ")
				m.cb_str(cb, f.type_expr.raw_src)
				m.cb_str(cb, " = ")
				if len(f.default_src) > 0 {
					m.cb_line(cb, f.default_src)
				} else {
					m.cb_line(cb, "None")
				}
				m.cb_str(cb, "    if not ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".jsIsUndef(")
				m.cb_str(cb, rv_n)
				m.cb_line(cb, ") then")
				m.cb_str(cb, "        if not ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".jsIsNull(")
				m.cb_str(cb, rv_n)
				m.cb_line(cb, ") then")
				ov_n := strings.concatenate({"ov_", f.name}, ctx.arena)
				emit_js_inline_decode_into(cb, "            ", dec_te, rv_n, ov_n, s_mod)
				emit_js_refinement_guard(cb, "            ", dec_te, &fa, ov_n, s_mod, re_var)
				m.cb_str(cb, "            ")
				m.cb_str(cb, fv_n)
				m.cb_str(cb, " = Some(")
				m.cb_str(cb, ov_n)
				m.cb_line(cb, ")")
				m.cb_line(cb, "        else")
				if f.reject_null_on_opt {
					m.cb_line(cb, "            return None")
				} else {
					m.cb_str(cb, "            ")
					m.cb_str(cb, fv_n)
					m.cb_line(cb, " = None")
				}
				m.cb_line(cb, "        end")
				m.cb_line(cb, "    end")
			} else if len(f.default_src) > 0 {
				m.cb_str(cb, "    ")
				m.cb_str(cb, fv_n)
				m.cb_str(cb, ": ")
				m.cb_str(cb, f.type_expr.raw_src)
				m.cb_str(cb, " = ")
				m.cb_line(cb, f.default_src)
				m.cb_str(cb, "    if not ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".jsIsUndef(")
				m.cb_str(cb, rv_n)
				m.cb_line(cb, ") then")
				emit_js_inline_decode_into(cb, "        ", dec_te, rv_n, fv_n, s_mod, true)
				emit_js_refinement_guard(cb, "        ", dec_te, &fa, fv_n, s_mod, re_var)
				m.cb_line(cb, "    end")
			} else {
				m.cb_str(cb, "    if ")
				m.cb_str(cb, s_mod)
				m.cb_str(cb, ".jsIsUndef(")
				m.cb_str(cb, rv_n)
				m.cb_line(cb, ") then return None end")
				emit_js_inline_decode_into(cb, "    ", dec_te, rv_n, fv_n, s_mod)
				emit_js_refinement_guard(cb, "    ", dec_te, &fa, fv_n, s_mod, re_var)
			}
		}

		if len(spec.refinements) > 0 {
			m.cb_str(cb, "    out_ = ")
			m.cb_str(cb, spec.name)
			m.cb_line(cb, " {")
			for f in spec.fields {
				m.cb_str(cb, "        ")
				m.cb_str(cb, f.name)
				m.cb_str(cb, ": f_")
				m.cb_str(cb, f.name)
				m.cb_line(cb, ",")
			}
			m.cb_line(cb, "    }")
			for rf in spec.refinements {
				m.cb_str(cb, "    if not ")
				m.cb_str(cb, rf.fn_name)
				m.cb_line(cb, "(out_) then return None end")
			}
			m.cb_line(cb, "    Some(out_)")
		} else {
			m.cb_str(cb, "    Some(")
			m.cb_str(cb, spec.name)
			m.cb_line(cb, " {")
			for f in spec.fields {
				m.cb_str(cb, "        ")
				m.cb_str(cb, f.name)
				m.cb_str(cb, ": f_")
				m.cb_str(cb, f.name)
				m.cb_line(cb, ",")
			}
		m.cb_line(cb, "    })")
	}
	m.cb_line(cb, "end\n")
}

emit_js_enum_fast :: proc(
	ctx: ^m.Context,
	cb: ^m.Code_Builder,
	ev: m.Enum_Decl_View,
	ctors: []Enum_Ctor_Spec,
	s_mod: string,
) {
	can_fast := true
	for c in ctors {
		for pl in c.payloads {
			if type_contains_json_val(pl.type_expr) || is_js_obj_proto_key(pl.name) {
				can_fast = false
				break
			}
		}
		if !can_fast { break }
	}

	emit_export_kw(cb, ev.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, ev.name)
	m.cb_str(cb, ".decodeJsVal(v: ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".JsVal) -> Option<")
	m.cb_str(cb, ev.name)
	m.cb_line(cb, ">")
	if !can_fast || len(ctors) == 0 {
		m.cb_line(cb, "    _ = v")
		m.cb_line(cb, "    None")
		m.cb_line(cb, "end\n")
		return
	}

	// Bare string tag for unit variants
	has_unit := false
	for c in ctors {
		if len(c.payloads) == 0 {
			has_unit = true
			break
		}
	}
	if has_unit {
		m.cb_str(cb, "    if ")
		m.cb_str(cb, s_mod)
		m.cb_line(cb, ".jsIsStr(v) then")
		m.cb_str(cb, "        bt_ = ")
		m.cb_str(cb, s_mod)
		m.cb_line(cb, ".jsAsString(v)")
		first_u := true
		for c in ctors {
			if len(c.payloads) == 0 {
				if first_u {
					m.cb_str(cb, "        if bt_ == ")
					first_u = false
				} else {
					m.cb_str(cb, "        else if bt_ == ")
				}
				m.cb_quoted(cb, c.tag_name)
				m.cb_str(cb, " then return Some(")
				m.cb_str(cb, ev.name)
				m.cb_byte(cb, '.')
				m.cb_str(cb, c.name)
				m.cb_line(cb, ")")
			}
		}
		m.cb_line(cb, "        else return None")
		m.cb_line(cb, "        end")
		m.cb_line(cb, "    end")
	}

	m.cb_str(cb, "    if not ")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".jsIsPlainObj(v) then return None end")
	m.cb_str(cb, "    tv_ = ")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".jsProp(v, \"tag\")")
	m.cb_str(cb, "    if not ")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".jsIsStr(tv_) then return None end")
	m.cb_str(cb, "    tag_ = ")
	m.cb_str(cb, s_mod)
	m.cb_line(cb, ".jsAsString(tv_)")

	for c, ci in ctors {
		if ci == 0 {
			m.cb_str(cb, "    if tag_ == ")
		} else {
			m.cb_str(cb, "    else if tag_ == ")
		}
		m.cb_quoted(cb, c.tag_name)
		m.cb_line(cb, " then")
		for pl, pi in c.payloads {
			rv_n := js_depth_var(ctx, "rv_", pi)
			pv_n := js_depth_var(ctx, "pv_", pi)
			pa := pl.attrs
			re_var := js_enum_payload_re_var(ctx, ev.name, c.name, pl.name) if pa.has_pattern else ""
			m.cb_str(cb, "        ")
			m.cb_str(cb, rv_n)
			m.cb_str(cb, " = ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".jsProp(v, ")
			m.cb_quoted(cb, pl.name)
			m.cb_line(cb, ")")
			m.cb_str(cb, "        if ")
			m.cb_str(cb, s_mod)
			m.cb_str(cb, ".jsIsUndef(")
			m.cb_str(cb, rv_n)
			m.cb_line(cb, ") then return None end")
			emit_js_inline_decode_into(cb, "        ", pl.type_expr, rv_n, pv_n, s_mod)
			emit_js_refinement_guard(cb, "        ", pl.type_expr, &pa, pv_n, s_mod, re_var)
		}
		m.cb_str(cb, "        Some(")
		m.cb_str(cb, ev.name)
		m.cb_byte(cb, '.')
		m.cb_str(cb, c.name)
		if len(c.payloads) > 0 {
			m.cb_byte(cb, '(')
			for _, pi in c.payloads {
				if pi > 0 { m.cb_str(cb, ", ") }
				m.cb_str(cb, js_depth_var(ctx, "pv_", pi))
			}
			m.cb_byte(cb, ')')
		}
		m.cb_line(cb, ")")
	}
	m.cb_line(cb, "    else")
	m.cb_line(cb, "        None")
	m.cb_line(cb, "    end")
	m.cb_line(cb, "end\n")
}

emit_js_distinct_fast :: proc(
	ctx: ^m.Context,
	cb: ^m.Code_Builder,
	dv: Distinct_Decl_View,
	base_te: ^Type_Expr,
	da: ^Schema_Attrs,
	s_mod: string,
	re_var: string,
) {
	_ = ctx
	emit_export_kw(cb, dv.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, dv.name)
	m.cb_str(cb, ".decodeJsVal(v: ")
	m.cb_str(cb, s_mod)
	m.cb_str(cb, ".JsVal) -> Option<")
	m.cb_str(cb, dv.name)
	m.cb_line(cb, ">")
	if type_contains_json_val(base_te) {
		m.cb_line(cb, "    _ = v")
		m.cb_line(cb, "    None")
		m.cb_line(cb, "end\n")
		return
	}
	emit_js_inline_decode_into(cb, "    ", base_te, "v", "raw_", s_mod)
	emit_js_refinement_guard(cb, "    ", base_te, da, "raw_", s_mod, re_var)
	m.cb_str(cb, "    Some(")
	m.cb_str(cb, dv.name)
	m.cb_line(cb, "(raw_))")
	m.cb_line(cb, "end\n")
}
