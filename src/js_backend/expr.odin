package js_backend

import "exp:base"
import "exp:core_ir"

@(private = "package")
bin_op_render_spec :: proc(
	em: ^Js_Emitter,
	id: base.Core_Id,
) -> (string, string, string) {
	mod := em.mod
	d := mod.data[u32(id)]
	lhs := base.Core_Id(mod.extra[d.a])
	rhs := base.Core_Id(mod.extra[d.a + 1])
	ra := get_node_range(em, lhs)
	rb := get_node_range(em, rhs)
	rr := get_node_range(em, id)
	bin_op := core_ir.Core_Bin_Op(d.b)
	switch bin_op {
	case .Add_Int:
		if core_ir.is_range_safe_int53(ra) && core_ir.is_range_safe_int53(rb) &&
			core_ir.is_range_safe_int53(rr) {
			return "(", " + ", ")"
		}
		return "$add64(", ", ", ")"
	case .Sub_Int:
		if core_ir.is_range_safe_int53(ra) && core_ir.is_range_safe_int53(rb) &&
			core_ir.is_range_safe_int53(rr) {
			return "(", " - ", ")"
		}
		return "$sub64(", ", ", ")"
	case .Mul_Int:
		if core_ir.is_range_int32(ra) && core_ir.is_range_int32(rb) && core_ir.is_range_int32(rr) {
			return "Math.imul(", ", ", ")"
		}
		if core_ir.is_range_safe_int53(ra) && core_ir.is_range_safe_int53(rb) &&
			core_ir.is_range_safe_int53(rr) {
			return "((", " * ", ") || 0)"
		}
		return "$mul64(", ", ", ")"
	case .Div_Int:
		if is_div_int32_safe(ra, rb) {
			return "((", " / ", ") | 0)"
		}
		if is_div_int53_safe(ra, rb) {
			return "(Math.trunc(", " / ", ") || 0)"
		}
		return "$div64(", ", ", ")"
	case .Rem_Int:
		if is_div_int53_safe(ra, rb) {
			if ra.min_i64 >= 0 {
				return "(", " % ", ")"
			}
			return "((", " % ", ") || 0)"
		}
		return "$rem64(", ", ", ")"
	case .Add_Wrap, .Sub_Wrap, .Mul_Wrap, .Bit_And, .Bit_Or, .Bit_Xor, .Shl, .Shr, .Ushr:
		return bin_op_wrap_bit_spec(bin_op, ra, rb, rr)
	case .Add_Float, .Sub_Float, .Mul_Float, .Div_Float, .Rem_Float, .Eq_Prim, .Neq_Prim, .Ref_Eq,
		.Lt_Int, .Lte_Int, .Gt_Int, .Gte_Int, .Lt_Float, .Lte_Float, .Gt_Float, .Gte_Float,
		.Lt_Str, .Lte_Str, .Gt_Str, .Gte_Str, .And_Bool, .Or_Bool:
		return bin_op_direct_spec(bin_op)
	}
	unreachable()
}

@(private = "file")
bin_op_direct_spec :: proc(op: core_ir.Core_Bin_Op) -> (string, string, string) {
	switch op {
	case .Add_Float:
		return "(", " + ", ")"
	case .Sub_Float:
		return "(", " - ", ")"
	case .Mul_Float:
		return "(", " * ", ")"
	case .Div_Float:
		return "(", " / ", ")"
	case .Rem_Float:
		return "(", " % ", ")"
	case .Eq_Prim, .Ref_Eq:
		return "(", " === ", ")"
	case .Neq_Prim:
		return "(", " !== ", ")"
	case .Lt_Int, .Lt_Float, .Lt_Str:
		return "(", " < ", ")"
	case .Lte_Int, .Lte_Float, .Lte_Str:
		return "(", " <= ", ")"
	case .Gt_Int, .Gt_Float, .Gt_Str:
		return "(", " > ", ")"
	case .Gte_Int, .Gte_Float, .Gte_Str:
		return "(", " >= ", ")"
	case .And_Bool:
		return "(", " && ", ")"
	case .Or_Bool:
		return "(", " || ", ")"
	case .Add_Int, .Sub_Int, .Mul_Int, .Div_Int, .Rem_Int, .Add_Wrap, .Sub_Wrap, .Mul_Wrap,
		.Bit_Or, .Bit_Xor, .Bit_And, .Shl, .Shr, .Ushr:
		unreachable()
	}
	unreachable()
}

@(private = "file")
bin_op_wrap_bit_spec :: proc(
	op: core_ir.Core_Bin_Op,
	ra: core_ir.Int_Range,
	rb: core_ir.Int_Range,
	rr: core_ir.Int_Range,
) -> (string, string, string) {
	safe53 := core_ir.is_range_safe_int53(ra) && core_ir.is_range_safe_int53(rb) &&
		core_ir.is_range_safe_int53(rr)
	both32 := core_ir.is_range_int32(ra) && core_ir.is_range_int32(rb)
	const_s := rb.min_i64 == rb.max_i64 && rb.min_i64 >= 0 && rb.min_i64 <= 31
	switch op {
	case .Add_Wrap:
		if safe53 {
			return "(", " + ", ")"
		}
		return "$addw64(", ", ", ")"
	case .Sub_Wrap:
		if safe53 {
			return "(", " - ", ")"
		}
		return "$subw64(", ", ", ")"
	case .Mul_Wrap:
		if safe53 {
			return "((", " * ", ") || 0)"
		}
		return "$mulw64(", ", ", ")"
	case .Bit_And:
		if both32 {
			return "(", " & ", ")"
		}
		return "$band64(", ", ", ")"
	case .Bit_Or:
		if both32 {
			return "(", " | ", ")"
		}
		return "$bor64(", ", ", ")"
	case .Bit_Xor:
		if both32 {
			return "(", " ^ ", ")"
		}
		return "$bxor64(", ", ", ")"
	case .Shl:
		if const_s && core_ir.is_range_int32(ra) && core_ir.is_range_int32(rr) {
			return "(", " << ", ")"
		}
		return "$shl64(", ", ", ")"
	case .Shr:
		if const_s && core_ir.is_range_int32(ra) {
			return "(", " >> ", ")"
		}
		return "$shr64(", ", ", ")"
	case .Ushr:
		if const_s && core_ir.is_range_int32(ra) && ra.min_i64 >= 0 {
			return "(", " >>> ", ")"
		}
		return "$ushr64(", ", ", ")"
	case .Add_Int, .Sub_Int, .Mul_Int, .Div_Int, .Rem_Int, .Add_Float, .Sub_Float, .Mul_Float,
		.Div_Float, .Rem_Float, .Eq_Prim, .Neq_Prim, .Ref_Eq, .Lt_Int, .Lte_Int, .Gt_Int,
		.Gte_Int, .Lt_Float, .Lte_Float, .Gt_Float, .Gte_Float, .Lt_Str, .Lte_Str, .Gt_Str,
		.Gte_Str, .And_Bool, .Or_Bool:
		unreachable()
	}
	unreachable()
}

@(private = "package")
get_nth_sorted_field_idx :: proc(
	mod: ^core_ir.Core_Module,
	start: u32,
	count: u32,
	rank: u32,
) -> u32 {
	sorted := true
	for i := u32(1); i < count; i += 1 {
		if compare_type_fields(mod, mod.fields_table[start + i - 1], mod.fields_table[start + i]) >
			0 {
			sorted = false
			break
		}
	}
	if sorted {
		return rank
	}
	for cand := u32(0); cand < count; cand += 1 {
		less_count: u32 = 0
		cf := mod.fields_table[start + cand]
		for other := u32(0); other < count; other += 1 {
			if other == cand {
				continue
			}
			cmp := compare_type_fields(mod, mod.fields_table[start + other], cf)
			if cmp < 0 || (cmp == 0 && other < cand) {
				less_count += 1
			}
		}
		if less_count == rank {
			return cand
		}
	}
	return rank
}

@(private = "package")
find_ctor_by_tag :: proc(
	mod: ^core_ir.Core_Module,
	td: core_ir.Core_Type_Desc,
	tag: u32,
) -> (core_ir.Core_Ctor_Desc, bool) {
	end, ok := base.checked_add_u32(td.ctors_start, u32(td.ctors_len))
	if !ok || int(end) > len(mod.ctors_table) {
		return {}, false
	}
	for i := td.ctors_start; i < end; i += 1 {
		if u32(mod.ctors_table[i].tag) == tag {
			return mod.ctors_table[i], true
		}
	}
	return {}, false
}

@(private = "file")
expr_push :: proc(em: ^Js_Emitter, top: ^u32, id: base.Core_Id) -> bool {
	if top^ >= core_ir.MAX_IR_DEPTH {
		em.err = .Max_Depth_Exceeded
		return false
	}
	em.expr_stack[top^] = Expr_Frame{node_id = id, step = 0}
	top^ += 1
	return true
}

@(private = "file")
emit_const_bytes_lit :: proc(em: ^Js_Emitter, offset: u32, length: u32) -> bool {
	if !js_str(em, "new Uint8Array([") {
		return false
	}
	raw := core_ir.get_str_bytes(em.mod, offset, length)
	for b, i in raw {
		if i > 0 && !js_byte(em, ',') {
			return false
		}
		if !js_u64(em, u64(b)) {
			return false
		}
	}
	return js_str(em, "])")
}

@(private = "file")
emit_inlined_variant_field :: proc(em: ^Js_Emitter, vf_id: base.Core_Id) -> bool {
	mod := em.mod
	d := mod.data[u32(vf_id)]
	var_id := base.Core_Id(mod.extra[d.a])
	base_loc := core_ir.Local_Id(mod.data[u32(var_id)].a)
	if !js_byte(em, '(') || !js_local_name(em, base_loc) || !js_byte(em, ')') {
		return false
	}
	td := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[u32(var_id)]))]
	layout, _ := get_variant_layout(mod, td)
	if layout == .Named_Small || layout == .Struct_Plain {
		if ctor, found := find_ctor_by_tag(mod, td, mod.extra[d.a + 1]); found {
			if ctor.has_named_fields && d.b < u32(ctor.fields_len) {
				return js_prop_access_field(em, mod.fields_table[ctor.fields_start + d.b])
			}
		}
	}
	return js_str(em, "._") && js_u64(em, u64(d.b))
}

@(private = "file")
emit_leaf_expr :: proc(em: ^Js_Emitter, id: base.Core_Id) -> bool {
	mod := em.mod
	idx := u32(id)
	op := mod.ops[idx]
	d := mod.data[idx]
	switch op {
	case .Const_Unit, .Option_None:
		return js_str(em, "undefined")
	case .Const_Bool:
		return js_str(em, "true" if d.a != 0 else "false")
	case .Const_Int:
		return js_int_norm_const(em, mod.int_pool[d.a])
	case .Const_Float:
		return js_f64(em, mod.float_pool[d.a])
	case .Const_String:
		raw := core_ir.get_str_bytes(mod, d.a, d.b)
		return js_quoted_str(em, string(raw))
	case .Const_Bytes:
		return emit_const_bytes_lit(em, d.a, d.b)
	case .Local_Get:
		if int(d.a) < len(em.local_inline_rhs) && em.local_inline_rhs[d.a] != base.INVALID_CORE {
			return emit_inlined_variant_field(em, em.local_inline_rhs[d.a])
		}
		return js_local_name(em, core_ir.Local_Id(d.a))
	case .Global_Ref:
		return js_global_name(em, core_ir.Global_Id(d.a))
	case .Fn_Ref:
		return js_fn_name(em, base.Func_Id(d.a))
	case .Closure_New:
		return js_fn_name(em, base.Func_Id(d.b))
	case .Dict_Make:
		if int(idx) < len(em.dict_hoist_id) && em.dict_hoist_id[idx] > 0 {
			return js_str(em, "$D") && js_u64(em, u64(em.dict_hoist_id[idx] - 1))
		}
		if !js_str(em, "{ ") {
			return false
		}
		for i := u32(0); i < d.b; i += 1 {
			if i > 0 && !js_str(em, ", ") {
				return false
			}
			if !js_byte(em, 'm') || !js_u64(em, u64(i)) || !js_str(em, ": ") ||
				!js_fn_name(em, base.Func_Id(mod.extra[d.a + i])) {
				return false
			}
		}
		return js_str(em, " }")
	case .Invalid, .Local_Set, .Unary_Op, .Binary_Op, .String_Concat, .String_Format, .Show_Value,
		.Eq_Value, .Compare_Value, .Record_New, .Record_Get, .Record_Update, .Record_Extend,
		.Record_Restrict, .Tuple_New, .Tuple_Get, .Variant_New, .Variant_Tag, .Variant_Field,
		.Variant_Field_Set,
		.Option_Some, .Option_Is_Some, .Option_Unwrap, .List_New, .List_Get, .List_Set,
		.List_Len, .List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_New, .Map_Get,
		.Map_Set, .Map_Op, .String_Op, .Bytes_Op, .Ref_New, .Ref_Get, .Ref_Set, .Range_New,
		.Seq, .Let_Bind, .If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str, .Loop_While,
		.Loop_For_Range, .Loop_For_Each, .Loop_Infinite, .Break_Loop, .Continue_Loop,
		.Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally, .Drop_Affine, .Defect_Trap,
		.Call_Direct, .Call_Indirect, .Call_Extern, .Dict_Call, .Handler_New, .Handle_Scope,
		.Perform_Service, .Perform_Fail, .Perform_Control, .Resume_Cont, .Error_Wrap,
		.Error_Unwrap, .Error_Match_Tag, .Async_Prim, .Print_Val, .Assert_Cond, .Assert_Eq:
		unreachable()
	}
	unreachable()
}

@(private = "package")
emit_float_prec_prefix :: proc(em: ^Js_Emitter, prec: u32) -> bool {
	if !js_str(em, "(($v) => Object.is($v, -0) ? \"-0") {
		return false
	}
	if prec > 0 {
		if !js_byte(em, '.') {
			return false
		}
		for i := u32(0); i < prec; i += 1 {
			if !js_byte(em, '0') {
				return false
			}
		}
	}
	return js_str(em, "\" : Number.isNaN($v) ? \"NaN\" : $v.toFixed(") &&
		js_u64(em, u64(prec)) && js_str(em, "))(")
}

@(private = "file")
try_emit_neg_const :: proc(
	em: ^Js_Emitter,
	uop: core_ir.Core_Unary_Op,
	child: base.Core_Id,
) -> (bool, bool) {
	mod := em.mod
	if uop == .Neg_Float && mod.ops[u32(child)] == .Const_Float {
		return true, js_f64(em, -mod.float_pool[mod.data[u32(child)].a])
	}
	if uop == .Neg_Int && mod.ops[u32(child)] == .Const_Int {
		v := mod.int_pool[mod.data[u32(child)].a]
		if v > 0 && v <= core_ir.SAFE_INT53_MAX {
			return true, js_int_norm_const(em, -v)
		}
	}
	return false, true
}

@(private = "file")
expr_step_unary_and_fmt :: proc(em: ^Js_Emitter, frame: ^Expr_Frame, top: ^u32) -> bool {
	mod := em.mod
	id := frame.node_id
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	switch op {
	case .Unary_Op:
		child := base.Core_Id(d.b)
		uop := core_ir.Core_Unary_Op(d.a)
		r := get_node_range(em, child)
		if frame.step == 0 {
			if handled, ok := try_emit_neg_const(em, uop, child); handled {
				top^ -= 1
				return ok
			}
			frame.step = 1
			ok: bool
			switch uop {
			case .Neg_Int:
				if core_ir.is_range_safe_int53(r) {
					ok = js_str(em, "(-(" if r.min_i64 > 0 || r.max_i64 < 0 else "((-(")
				} else {
					ok = js_str(em, "$neg64(")
				}
			case .Neg_Float:
				ok = js_str(em, "(-(")
			case .Not_Bool:
				ok = js_str(em, "(!(")
			case .Bit_Not:
				ok = js_str(em, "(~(" if core_ir.is_range_int32(r) else "$bnot64(")
			case .Int_To_Float:
				ok = true if core_ir.is_range_safe_int53(r) else js_str(em, "Number(")
			}
			return ok && expr_push(em, top, child)
		}
		top^ -= 1
		switch uop {
		case .Neg_Int:
			if core_ir.is_range_safe_int53(r) {
				return js_str(em, "))" if r.min_i64 > 0 || r.max_i64 < 0 else ")) || 0)")
			}
			return js_byte(em, ')')
		case .Neg_Float, .Not_Bool:
			return js_str(em, "))")
		case .Bit_Not:
			return js_str(em, "))" if core_ir.is_range_int32(r) else ")")
		case .Int_To_Float:
			return true if core_ir.is_range_safe_int53(r) else js_byte(em, ')')
		}
	case .String_Format, .Show_Value:
		return expr_step_show_or_fmt(em, frame, top)
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Binary_Op,
		.String_Concat, .Eq_Value, .Compare_Value, .Record_New, .Record_Get, .Record_Update,
		.Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get, .Variant_New, .Variant_Tag,
		.Variant_Field, .Variant_Field_Set, .Option_None, .Option_Some, .Option_Is_Some,
		.Option_Unwrap, .List_New,
		.List_Get, .List_Set, .List_Len, .List_Concat, .List_Slice, .List_Op, .Vector_Op,
		.Map_New, .Map_Get, .Map_Set, .Map_Op, .String_Op, .Bytes_Op, .Ref_New, .Ref_Get,
		.Ref_Set, .Range_New, .Seq, .Let_Bind, .If_Branch, .Switch_Tag, .Switch_Int,
		.Switch_Str, .Loop_While, .Loop_For_Range, .Loop_For_Each, .Loop_Infinite, .Break_Loop,
		.Continue_Loop, .Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally, .Drop_Affine,
		.Defect_Trap, .Closure_New, .Call_Direct, .Call_Indirect, .Call_Extern, .Dict_Make,
		.Dict_Call, .Handler_New, .Handle_Scope, .Perform_Service, .Perform_Fail,
		.Perform_Control, .Resume_Cont, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag,
		.Async_Prim, .Print_Val, .Assert_Cond, .Assert_Eq:
		unreachable()
	}
	unreachable()
}

@(private = "file")
expr_step_fmt_with_spec :: proc(
	em: ^Js_Emitter,
	frame: ^Expr_Frame,
	top: ^u32,
	child: base.Core_Id,
	arg_k: core_ir.Core_Type_Kind,
	spec: string,
	is_opt: bool,
	opt_d: u32,
) -> bool {
	prec, is_fp := is_simple_float_prec_spec(spec)
	if arg_k == .Float && is_fp {
		if frame.step == 0 {
			frame.step = 1
			return emit_float_prec_prefix(em, prec) && expr_push(em, top, child)
		}
		top^ -= 1
		return js_byte(em, ')')
	}
	if frame.step == 0 {
		frame.step = 1
		return js_str(em, "$fmt(") && expr_push(em, top, child)
	}
	top^ -= 1
	if !js_str(em, ", ") || !js_quoted_str(em, spec) {
		return false
	}
	if is_opt {
		return js_str(em, ", ") && js_u64(em, u64(opt_d + 1)) && js_byte(em, ')')
	}
	return js_byte(em, ')')
}

@(private = "file")
expr_step_show_or_fmt :: proc(em: ^Js_Emitter, frame: ^Expr_Frame, top: ^u32) -> bool {
	mod := em.mod
	id := frame.node_id
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	child := base.Core_Id(d.a)
	if fn_id, has_custom := find_custom_show_fn(mod, id); has_custom {
		if frame.step == 0 {
			frame.step = 1
			return js_fn_name(em, fn_id) && js_byte(em, '(') && expr_push(em, top, child)
		}
		top^ -= 1
		return js_byte(em, ')')
	}
	arg_k := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[d.a]))].kind
	is_opt, opt_d := get_option_show_mode(mod, mod.types[d.a])
	spec := get_str_from_mod(mod, base.Str_Id(d.b)) if op == .String_Format else ""
	if len(spec) > 0 {
		return expr_step_fmt_with_spec(em, frame, top, child, arg_k, spec, is_opt, opt_d)
	}
	if frame.step == 0 {
		frame.step = 1
		if is_opt {
			return js_str(em, "$sO(") && expr_push(em, top, child)
		}
		if arg_k == .String {
			return expr_push(em, top, child)
		}
		if arg_k == .Int || arg_k == .Bool {
			return js_str(em, "String(") && expr_push(em, top, child)
		}
		if arg_k == .Float {
			return js_str(em, "(($v) => Object.is($v, -0) ? \"-0\" : String($v))(") &&
				expr_push(em, top, child)
		}
		return js_str(em, "$show(") && expr_push(em, top, child)
	}
	top^ -= 1
	if is_opt {
		return js_str(em, ", ") && js_u64(em, u64(opt_d)) && js_byte(em, ')')
	}
	if arg_k == .String {
		return true
	}
	return js_byte(em, ')')
}

@(private = "file")
list_get_render_spec :: proc(
	mod: ^core_ir.Core_Module,
	id: base.Core_Id,
	lhs: base.Core_Id,
) -> (string, string, string) {
	if is_opt_get_result(mod, id, lhs, false) {
		td := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[u32(id)]))]
		if td.kind == .Option && option_needs_box(mod, td.elem_type) {
			return "$listGetOptN(", ", ", ")"
		}
		return "$listGetOpt(", ", ", ")"
	}
	if .Is_Elided_Check in mod.flags[u32(id)] {
		return "(", ")[", "]"
	}
	return "$listGet(", ", ", ")"
}

@(private = "file")
binary_pair_spec :: proc(
	em: ^Js_Emitter,
	id: base.Core_Id,
) -> (lhs, rhs: base.Core_Id, pre, sep, suf: string) {
	mod := em.mod
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	switch op {
	case .Binary_Op:
		lhs = base.Core_Id(mod.extra[d.a])
		rhs = base.Core_Id(mod.extra[d.a + 1])
		pre, sep, suf = bin_op_render_spec(em, id)
	case .Eq_Value:
		lhs, rhs = base.Core_Id(d.a), base.Core_Id(d.b)
		if is_primitive_eq_type(mod, mod.types[d.a]) {
			pre, sep, suf = "(", " === ", ")"
		} else {
			pre, sep, suf = "$eq(", ", ", ")"
		}
	case .Compare_Value:
		lhs, rhs = base.Core_Id(d.a), base.Core_Id(d.b)
		rk := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[u32(id)]))].kind
		if rk == .Variant {
			pre, sep, suf = "($cmp(", ", ", ") + 1)"
		} else {
			pre, sep, suf = "$cmp(", ", ", ")"
		}
	case .List_Get:
		lhs, rhs = base.Core_Id(d.a), base.Core_Id(d.b)
		pre, sep, suf = list_get_render_spec(mod, id, lhs)
	case .List_Concat:
		lhs, rhs = base.Core_Id(d.a), base.Core_Id(d.b)
		pre, sep, suf = "(", ").concat(", ")"
	case .Map_Get:
		lhs, rhs = base.Core_Id(d.a), base.Core_Id(d.b)
		if is_opt_get_result(mod, id, lhs, true) {
			pre, sep, suf = "$mO(", ", ", ")"
		} else {
			pre, sep, suf = "$mG(", ", ", ")"
		}
	case .Range_New:
		lhs = base.Core_Id(mod.extra[d.a + 1])
		rhs = base.Core_Id(mod.extra[d.a])
		pre = "{ end: "
		sep = ", inc: true, start: " if d.b != 0 else ", inc: false, start: "
		suf = " }"
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op,
		.String_Concat, .String_Format, .Show_Value, .Record_New, .Record_Get, .Record_Update,
		.Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get, .Variant_New, .Variant_Tag,
		.Variant_Field, .Variant_Field_Set, .Option_None, .Option_Some, .Option_Is_Some,
		.Option_Unwrap, .List_New,
		.List_Set, .List_Len, .List_Slice, .List_Op, .Vector_Op, .Map_New, .Map_Set, .Map_Op,
		.String_Op, .Bytes_Op, .Ref_New, .Ref_Get, .Ref_Set, .Seq, .Let_Bind, .If_Branch,
		.Switch_Tag, .Switch_Int, .Switch_Str, .Loop_While, .Loop_For_Range, .Loop_For_Each,
		.Loop_Infinite, .Break_Loop, .Continue_Loop, .Return_Val, .Labeled_Block,
		.Labeled_Break, .Try_Finally, .Drop_Affine, .Defect_Trap, .Closure_New, .Call_Direct,
		.Call_Indirect, .Call_Extern, .Dict_Make, .Dict_Call, .Handler_New, .Handle_Scope,
		.Perform_Service, .Perform_Fail, .Perform_Control, .Resume_Cont, .Error_Wrap,
		.Error_Unwrap, .Error_Match_Tag, .Async_Prim, .Print_Val, .Assert_Cond, .Assert_Eq:
		unreachable()
	}
	return lhs, rhs, pre, sep, suf
}

@(private = "file")
expr_step_binary_pair :: proc(em: ^Js_Emitter, frame: ^Expr_Frame, top: ^u32) -> bool {
	lhs, rhs, pre, sep, suf := binary_pair_spec(em, frame.node_id)
	if frame.step == 0 {
		frame.step = 1
		return js_str(em, pre) && expr_push(em, top, lhs)
	}
	if frame.step == 1 {
		frame.step = 2
		return js_str(em, sep) && expr_push(em, top, rhs)
	}
	top^ -= 1
	return js_str(em, suf)
}

@(private = "file")
expr_step_rec_get_ext :: proc(em: ^Js_Emitter, frame: ^Expr_Frame, top: ^u32) -> bool {
	mod := em.mod
	op := mod.ops[u32(frame.node_id)]
	d := mod.data[u32(frame.node_id)]
	if op == .Record_Get {
		rec_id := base.Core_Id(mod.extra[d.a])
		if frame.step == 0 {
			frame.step = 1
			return js_byte(em, '(') && expr_push(em, top, rec_id)
		}
		top^ -= 1
		if !js_byte(em, ')') {
			return false
		}
		td := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[u32(rec_id)]))]
		if d.b != core_ir.OPEN_FIELD_INDEX && td.kind == .Record && d.b < u32(td.fields_len) {
			return js_prop_access_field(em, mod.fields_table[td.fields_start + d.b])
		}
		return js_prop_access_field(
			em,
			core_ir.Core_Type_Field{name = base.Str_Id(mod.extra[d.a + 1])},
		)
	}
	if op == .Record_Restrict {
		if frame.step == 0 {
			frame.step = 1
			return js_str(em, "$rR(") && expr_push(em, top, base.Core_Id(d.a))
		}
		top^ -= 1
		return js_str(em, ", ") && js_quoted_str(em, get_str_from_mod(mod, base.Str_Id(d.b))) &&
			js_byte(em, ')')
	}
	if frame.step == 0 {
		frame.step = 1
		return js_str(em, "$rE(") && expr_push(em, top, base.Core_Id(mod.extra[d.a]))
	}
	if frame.step == 1 {
		frame.step = 2
		return js_str(em, ", ") && js_quoted_str(em, get_str_from_mod(mod, base.Str_Id(d.b))) &&
			js_str(em, ", ") && expr_push(em, top, base.Core_Id(mod.extra[d.a + 1]))
	}
	top^ -= 1
	return js_byte(em, ')')
}

@(private = "file")
expr_step_single_wrap :: proc(em: ^Js_Emitter, frame: ^Expr_Frame, top: ^u32) -> bool {
	mod := em.mod
	id := frame.node_id
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	switch op {
	case .Record_Get, .Record_Restrict, .Record_Extend:
		return expr_step_rec_get_ext(em, frame, top)
	case .Tuple_Get:
		if frame.step == 0 {
			frame.step = 1
			return js_byte(em, '(') && expr_push(em, top, base.Core_Id(d.a))
		}
		top^ -= 1
		return js_str(em, ")._") && js_u64(em, u64(d.b))
	case .Variant_Tag:
		td := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[d.a]))]
		layout, _ := get_variant_layout(mod, td)
		if layout == .Struct_Plain {
			top^ -= 1
			return js_byte(em, '0')
		}
		if frame.step == 0 {
			frame.step = 1
			return js_byte(em, '(') && expr_push(em, top, base.Core_Id(d.a))
		}
		top^ -= 1
		return js_byte(em, ')') if layout == .Enum_Int else js_str(em, ").$tag")
	case .Variant_Field:
		return expr_step_variant_field(em, frame, top)
	case .Option_Some, .Option_Is_Some, .Option_Unwrap, .List_Len, .Ref_New, .Ref_Get,
		.Error_Wrap, .Error_Unwrap, .Error_Match_Tag:
		return expr_step_opt_ref_err(em, frame, top)
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New,
		.Record_Update, .Tuple_New, .Variant_New, .Variant_Field_Set, .Option_None, .List_New,
		.List_Get,
		.List_Set, .List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_New, .Map_Get,
		.Map_Set, .Map_Op, .String_Op, .Bytes_Op, .Ref_Set, .Range_New, .Seq, .Let_Bind,
		.If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str, .Loop_While, .Loop_For_Range,
		.Loop_For_Each, .Loop_Infinite, .Break_Loop, .Continue_Loop, .Return_Val,
		.Labeled_Block, .Labeled_Break, .Try_Finally, .Drop_Affine, .Defect_Trap, .Closure_New,
		.Call_Direct, .Call_Indirect, .Call_Extern, .Dict_Make, .Dict_Call, .Handler_New,
		.Handle_Scope, .Perform_Service, .Perform_Fail, .Perform_Control, .Resume_Cont,
		.Async_Prim, .Print_Val, .Assert_Cond, .Assert_Eq:
		unreachable()
	}
	unreachable()
}

@(private = "file")
expr_step_variant_field :: proc(em: ^Js_Emitter, frame: ^Expr_Frame, top: ^u32) -> bool {
	mod := em.mod
	d := mod.data[u32(frame.node_id)]
	var_id := base.Core_Id(mod.extra[d.a])
	if frame.step == 0 {
		frame.step = 1
		return js_byte(em, '(') && expr_push(em, top, var_id)
	}
	top^ -= 1
	if !js_byte(em, ')') {
		return false
	}
	td := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[u32(var_id)]))]
	layout, _ := get_variant_layout(mod, td)
	if layout == .Named_Small || layout == .Struct_Plain {
		if ctor, found := find_ctor_by_tag(mod, td, mod.extra[d.a + 1]); found {
			if ctor.has_named_fields && d.b < u32(ctor.fields_len) {
				return js_prop_access_field(em, mod.fields_table[ctor.fields_start + d.b])
			}
		}
	}
	return js_str(em, "._") && js_u64(em, u64(d.b))
}

@(private = "file")
expr_opt_ref_err_open :: proc(
	em: ^Js_Emitter,
	id: base.Core_Id,
	op: core_ir.Core_Op,
	d: core_ir.Core_Node_Data,
) -> bool {
	mod := em.mod
	switch op {
	case .Option_Some:
		td := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[u32(id)]))]
		if td.kind == .Option && option_needs_box(mod, td.elem_type) {
			return js_str(em, "$some(")
		}
		return true
	case .Option_Is_Some, .Error_Match_Tag:
		return js_str(em, "((")
	case .Option_Unwrap:
		td := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[d.a]))]
		nested := td.kind == .Option && option_needs_box(mod, td.elem_type)
		elided := .Is_Elided_Check in mod.flags[u32(id)]
		if nested {
			return js_str(em, "$val(" if elided else "$uN(")
		}
		return true if elided else js_str(em, "$uO(")
	case .List_Len, .Ref_Get, .Error_Unwrap:
		return js_byte(em, '(')
	case .Ref_New:
		return js_str(em, "{ v: ")
	case .Error_Wrap:
		return js_str(em, "{ $etag: ") && js_u64(em, u64(d.b)) && js_str(em, ", $ev: ")
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New,
		.Record_Get, .Record_Update, .Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get,
		.Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_None, .List_New,
		.List_Get,
		.List_Set, .List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_New, .Map_Get,
		.Map_Set, .Map_Op, .String_Op, .Bytes_Op, .Ref_Set, .Range_New, .Seq, .Let_Bind,
		.If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str, .Loop_While, .Loop_For_Range,
		.Loop_For_Each, .Loop_Infinite, .Break_Loop, .Continue_Loop, .Return_Val,
		.Labeled_Block, .Labeled_Break, .Try_Finally, .Drop_Affine, .Defect_Trap, .Closure_New,
		.Call_Direct, .Call_Indirect, .Call_Extern, .Dict_Make, .Dict_Call, .Handler_New,
		.Handle_Scope, .Perform_Service, .Perform_Fail, .Perform_Control, .Resume_Cont,
		.Async_Prim, .Print_Val, .Assert_Cond, .Assert_Eq:
		unreachable()
	}
	unreachable()
}

@(private = "file")
expr_step_opt_ref_err :: proc(em: ^Js_Emitter, frame: ^Expr_Frame, top: ^u32) -> bool {
	mod := em.mod
	id := frame.node_id
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	if frame.step == 0 {
		frame.step = 1
		return expr_opt_ref_err_open(em, id, op, d) && expr_push(em, top, base.Core_Id(d.a))
	}
	top^ -= 1
	switch op {
	case .Option_Some:
		td := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[u32(id)]))]
		return js_byte(em, ')') if (td.kind == .Option && option_needs_box(mod, td.elem_type)) else true
	case .Option_Is_Some:
		return js_str(em, ") !== undefined)")
	case .Option_Unwrap:
		td := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[d.a]))]
		nested := td.kind == .Option && option_needs_box(mod, td.elem_type)
		elided := .Is_Elided_Check in mod.flags[u32(id)]
		return true if (!nested && elided) else js_byte(em, ')')
	case .List_Len:
		return js_str(em, ").length")
	case .Ref_New, .Error_Wrap:
		return js_str(em, " }")
	case .Ref_Get:
		return js_str(em, ").v")
	case .Error_Unwrap:
		return js_str(em, ").$ev")
	case .Error_Match_Tag:
		return js_str(em, ").$etag === ") && js_u64(em, u64(d.b)) && js_byte(em, ')')
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New,
		.Record_Get, .Record_Update, .Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get,
		.Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_None, .List_New,
		.List_Get,
		.List_Set, .List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_New, .Map_Get,
		.Map_Set, .Map_Op, .String_Op, .Bytes_Op, .Ref_Set, .Range_New, .Seq, .Let_Bind,
		.If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str, .Loop_While, .Loop_For_Range,
		.Loop_For_Each, .Loop_Infinite, .Break_Loop, .Continue_Loop, .Return_Val,
		.Labeled_Block, .Labeled_Break, .Try_Finally, .Drop_Affine, .Defect_Trap, .Closure_New,
		.Call_Direct, .Call_Indirect, .Call_Extern, .Dict_Make, .Dict_Call, .Handler_New,
		.Handle_Scope, .Perform_Service, .Perform_Fail, .Perform_Control, .Resume_Cont,
		.Async_Prim, .Print_Val, .Assert_Cond, .Assert_Eq:
		unreachable()
	}
	unreachable()
}

@(private = "file")
expr_step_list_str_concat :: proc(em: ^Js_Emitter, frame: ^Expr_Frame, top: ^u32) -> bool {
	mod := em.mod
	op := mod.ops[u32(frame.node_id)]
	d := mod.data[u32(frame.node_id)]
	if op == .List_New {
		if frame.step == 0 && !js_byte(em, '[') {
			return false
		}
		if frame.step < d.b {
			i := frame.step
			frame.step += 1
			if i > 0 && !js_str(em, ", ") {
				return false
			}
			return expr_push(em, top, base.Core_Id(mod.extra[d.a + i]))
		}
		top^ -= 1
		return js_byte(em, ']')
	}
	if d.b == 0 {
		top^ -= 1
		return js_str(em, "\"\"")
	}
	if frame.step == 0 && !js_byte(em, '(') {
		return false
	}
	if frame.step < d.b {
		i := frame.step
		frame.step += 1
		if i > 0 && !js_str(em, " + ") {
			return false
		}
		return expr_push(em, top, base.Core_Id(mod.extra[d.a + i]))
	}
	top^ -= 1
	return js_byte(em, ')')
}

@(private = "file")
expr_step_record_tuple_list :: proc(em: ^Js_Emitter, frame: ^Expr_Frame, top: ^u32) -> bool {
	mod := em.mod
	id := frame.node_id
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	if op == .List_New || op == .String_Concat {
		return expr_step_list_str_concat(em, frame, top)
	}
	if op == .Record_New {
		td := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[u32(id)]))]
		cnt := d.b
		if frame.step == 0 && !js_str(em, "{ ") {
			return false
		}
		if frame.step < cnt {
			rank := frame.step
			frame.step += 1
			if rank > 0 && !js_str(em, ", ") {
				return false
			}
			f_idx := em_sorted_field_idx(em, td.fields_start, cnt, rank)
			f := mod.fields_table[td.fields_start + f_idx]
			return js_field_key(em, f) && js_str(em, ": ") &&
				expr_push(em, top, base.Core_Id(mod.extra[d.a + f_idx]))
		}
		top^ -= 1
		return js_str(em, " }")
	}
	if frame.step == 0 && !js_str(em, "{ ") {
		return false
	}
	if frame.step < d.b {
		i := frame.step
		frame.step += 1
		if i > 0 && !js_str(em, ", ") {
			return false
		}
		return js_byte(em, '_') && js_u64(em, u64(i)) && js_str(em, ": ") &&
			expr_push(em, top, base.Core_Id(mod.extra[d.a + i]))
	}
	top^ -= 1
	return js_str(em, " }")
}

@(private = "file")
expr_step_variant_new :: proc(em: ^Js_Emitter, frame: ^Expr_Frame, top: ^u32) -> bool {
	mod := em.mod
	id := frame.node_id
	d := mod.data[u32(id)]
	td := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[u32(id)]))]
	layout, max_arity := get_variant_layout(mod, td)
	if layout == .Enum_Int {
		top^ -= 1
		return js_u64(em, u64(d.b))
	}
	arg_cnt := mod.extra[d.a]
	if arg_cnt == 0 && layout == .Named_Small && d.b < 64 &&
		(em.hoisted_nullary_tags & (u64(1) << d.b)) != 0 {
		top^ -= 1
		return js_str(em, "$T") && js_u64(em, u64(d.b))
	}
	if frame.step == 0 {
		if layout == .Struct_Plain {
			if !js_str(em, "{ ") {
				return false
			}
		} else if !js_str(em, "{ $tag: ") || !js_u64(em, u64(d.b)) {
			return false
		}
	}
	if frame.step < arg_cnt {
		i := frame.step
		frame.step += 1
		if (layout != .Struct_Plain || i > 0) && !js_str(em, ", ") {
			return false
		}
		named := false
		if layout == .Named_Small || layout == .Struct_Plain {
			if ctor, found := find_ctor_by_tag(mod, td, d.b); found {
				if ctor.has_named_fields && i < u32(ctor.fields_len) {
					named = true
					if !js_field_key(em, mod.fields_table[ctor.fields_start + i]) {
						return false
					}
				}
			}
		}
		if !named {
			if !js_byte(em, '_') || !js_u64(em, u64(i)) {
				return false
			}
		}
		return js_str(em, ": ") && expr_push(em, top, base.Core_Id(mod.extra[d.a + 1 + i]))
	}
	if layout == .Positional_Wide && max_arity <= 4 {
		for pad := arg_cnt; pad < u32(max_arity); pad += 1 {
			if !js_str(em, ", _") || !js_u64(em, u64(pad)) || !js_str(em, ": undefined") {
				return false
			}
		}
	}
	top^ -= 1
	return js_str(em, " }")
}

@(private = "file")
expr_step_map_new :: proc(em: ^Js_Emitter, frame: ^Expr_Frame, top: ^u32) -> bool {
	mod := em.mod
	d := mod.data[u32(frame.node_id)]
	cmp_fn := base.Func_Id(mod.extra[d.a])
	if d.b == 0 {
		top^ -= 1
		if !js_str(em, "$mN(") {
			return false
		}
		if cmp_fn != base.INVALID_FUNC && !js_fn_name(em, cmp_fn) {
			return false
		}
		return js_byte(em, ')')
	}
	tot := d.b * 2
	if frame.step == 0 {
		if !js_str(em, "$mF(") {
			return false
		}
		if cmp_fn != base.INVALID_FUNC {
			if !js_fn_name(em, cmp_fn) {
				return false
			}
		} else if !js_str(em, "null") {
			return false
		}
		if !js_str(em, ", [") {
			return false
		}
	}
	if frame.step < tot {
		i := frame.step
		frame.step += 1
		if i % 2 == 0 {
			if i > 0 && !js_str(em, "], ") {
				return false
			}
			if !js_byte(em, '[') {
				return false
			}
		} else if !js_str(em, ", ") {
			return false
		}
		return expr_push(em, top, base.Core_Id(mod.extra[d.a + 1 + i]))
	}
	top^ -= 1
	return js_str(em, "]])")
}

@(private = "file")
expr_step_prim_call_args :: proc(
	em: ^Js_Emitter,
	frame: ^Expr_Frame,
	top: ^u32,
	fn_prefix: string,
	args_start: u32,
	arg_cnt: u32,
) -> bool {
	if frame.step == 0 && !js_str(em, fn_prefix) {
		return false
	}
	if frame.step < arg_cnt {
		i := frame.step
		frame.step += 1
		if i > 0 && !js_str(em, ", ") {
			return false
		}
		return expr_push(em, top, base.Core_Id(em.mod.extra[args_start + i]))
	}
	top^ -= 1
	return js_byte(em, ')')
}

@(private = "package")
get_list_prim_js_prefix :: proc(kind: core_ir.List_Prim_Kind) -> string {
	switch kind {
	case .Contains:
		return "$listContains("
	case .Index_Of:
		return "$listIndexOf("
	case .Map:
		return "$listMap("
	case .Filter:
		return "$listFilter("
	case .Fold:
		return "$listFold("
	case .Each:
		return "$listEach("
	case .Any:
		return "$listAny("
	case .All:
		return "$listAll("
	case .Flat_Map:
		return "$listFlatMap("
	case .Sort:
		return "$listSort("
	case .Zip:
		return "$listZip("
	case .Push, .Pop, .Append, .Reverse, .Is_Empty:
		return ""
	}
	unreachable()
}

@(private = "file")
expr_step_list_prim :: proc(em: ^Js_Emitter, frame: ^Expr_Frame, top: ^u32) -> bool {
	mod := em.mod
	d := mod.data[u32(frame.node_id)]
	cnt := mod.extra[d.a]
	kind := core_ir.List_Prim_Kind(d.b)
	pre := get_list_prim_js_prefix(kind)
	if len(pre) > 0 {
		return expr_step_prim_call_args(em, frame, top, pre, d.a + 1, cnt)
	}
	switch kind {
	case .Push:
		if frame.step == 0 {
			frame.step = 1
			return js_str(em, "[...") && expr_push(em, top, base.Core_Id(mod.extra[d.a + 1]))
		}
		if frame.step == 1 {
			frame.step = 2
			return js_str(em, ", ") && expr_push(em, top, base.Core_Id(mod.extra[d.a + 2]))
		}
		top^ -= 1
		return js_byte(em, ']')
	case .Pop:
		if frame.step == 0 {
			frame.step = 1
			return js_str(
				em, "(($a) => $a.length === 0 ? undefined : { _0: $a.slice(0, -1), _1: $a[$a.length - 1] })(",
			) && expr_push(em, top, base.Core_Id(mod.extra[d.a + 1]))
		}
		top^ -= 1
		return js_byte(em, ')')
	case .Append:
		if frame.step == 0 {
			frame.step = 1
			return js_byte(em, '(') && expr_push(em, top, base.Core_Id(mod.extra[d.a + 1]))
		}
		if frame.step == 1 {
			frame.step = 2
			return js_str(em, ").concat(") && expr_push(em, top, base.Core_Id(mod.extra[d.a + 2]))
		}
		top^ -= 1
		return js_byte(em, ')')
	case .Reverse:
		if frame.step == 0 {
			frame.step = 1
			return js_byte(em, '(') && expr_push(em, top, base.Core_Id(mod.extra[d.a + 1]))
		}
		top^ -= 1
		return js_str(em, ").slice().reverse()")
	case .Is_Empty:
		if frame.step == 0 {
			frame.step = 1
			return js_str(em, "((") && expr_push(em, top, base.Core_Id(mod.extra[d.a + 1]))
		}
		top^ -= 1
		return js_str(em, ").length === 0)")
	case .Contains, .Index_Of, .Map, .Filter, .Fold, .Each, .Any, .All, .Flat_Map, .Sort, .Zip:
		unreachable()
	}
	unreachable()
}

@(private = "file")
expr_step_vec_prim :: proc(em: ^Js_Emitter, frame: ^Expr_Frame, top: ^u32) -> bool {
	mod := em.mod
	id := frame.node_id
	d := mod.data[u32(id)]
	cnt := mod.extra[d.a]
	kind := core_ir.Vector_Prim_Kind(d.b)
	switch kind {
	case .New:
		return expr_step_prim_call_args(em, frame, top, "$vN(", d.a + 1, cnt)
	case .Get:
		coll := base.Core_Id(mod.extra[d.a + 1])
		fn_p := "$vO(" if is_opt_get_result(mod, id, coll, false) else "$vG("
		return expr_step_prim_call_args(em, frame, top, fn_p, d.a + 1, cnt)
	case .Set:
		return expr_step_prim_call_args(em, frame, top, "$vT(", d.a + 1, cnt)
	case .Push:
		return expr_step_prim_call_args(em, frame, top, "$vP(", d.a + 1, cnt)
	case .Pop:
		return expr_step_prim_call_args(em, frame, top, "$vX(", d.a + 1, cnt)
	case .Len:
		if frame.step == 0 {
			frame.step = 1
			return js_byte(em, '(') && expr_push(em, top, base.Core_Id(mod.extra[d.a + 1]))
		}
		top^ -= 1
		return js_str(em, ").len")
	case .Is_Empty:
		if frame.step == 0 {
			frame.step = 1
			return js_str(em, "((") && expr_push(em, top, base.Core_Id(mod.extra[d.a + 1]))
		}
		top^ -= 1
		return js_str(em, ").len === 0)")
	case .Slice:
		return expr_step_prim_call_args(em, frame, top, "$vC(", d.a + 1, cnt)
	case .To_List:
		return expr_step_prim_call_args(em, frame, top, "$vL(", d.a + 1, cnt)
	case .From_List:
		return expr_step_prim_call_args(em, frame, top, "$vF(", d.a + 1, cnt)
	}
	unreachable()
}

@(private = "file")
expr_step_map_prim :: proc(em: ^Js_Emitter, frame: ^Expr_Frame, top: ^u32) -> bool {
	mod := em.mod
	d := mod.data[u32(frame.node_id)]
	cnt := mod.extra[d.a]
	kind := core_ir.Map_Prim_Kind(d.b)
	switch kind {
	case .Len:
		if frame.step == 0 {
			frame.step = 1
			return js_byte(em, '(') && expr_push(em, top, base.Core_Id(mod.extra[d.a + 1]))
		}
		top^ -= 1
		return js_str(em, ").n")
	case .Is_Empty:
		if frame.step == 0 {
			frame.step = 1
			return js_str(em, "((") && expr_push(em, top, base.Core_Id(mod.extra[d.a + 1]))
		}
		top^ -= 1
		return js_str(em, ").n === 0)")
	case .Contains:
		return expr_step_prim_call_args(em, frame, top, "$mH(", d.a + 1, cnt)
	case .Delete:
		return expr_step_prim_call_args(em, frame, top, "$mD(", d.a + 1, cnt)
	case .Keys:
		return expr_step_prim_call_args(em, frame, top, "$mK(", d.a + 1, cnt)
	case .Values:
		return expr_step_prim_call_args(em, frame, top, "$mV(", d.a + 1, cnt)
	case .Entries:
		return expr_step_prim_call_args(em, frame, top, "$mE(", d.a + 1, cnt)
	case .Merge:
		return expr_step_prim_call_args(em, frame, top, "$mM(", d.a + 1, cnt)
	case .From_List:
		return expr_step_prim_call_args(em, frame, top, "$mF(null, ", d.a + 1, cnt)
	}
	unreachable()
}

@(private = "file")
expr_step_str_method :: proc(
	em: ^Js_Emitter,
	frame: ^Expr_Frame,
	top: ^u32,
	method: string,
	args_start: u32,
	cnt: u32,
) -> bool {
	if frame.step == 0 {
		frame.step = 1
		return js_byte(em, '(') && expr_push(em, top, base.Core_Id(em.mod.extra[args_start]))
	}
	if frame.step == 1 {
		if !js_str(em, ").") || !js_str(em, method) || !js_byte(em, '(') {
			return false
		}
	}
	if frame.step < cnt {
		i := frame.step
		frame.step += 1
		if i > 1 && !js_str(em, ", ") {
			return false
		}
		return expr_push(em, top, base.Core_Id(em.mod.extra[args_start + i]))
	}
	top^ -= 1
	return js_byte(em, ')')
}

@(private = "file")
expr_step_bytes_prim :: proc(em: ^Js_Emitter, frame: ^Expr_Frame, top: ^u32) -> bool {
	mod := em.mod
	id := frame.node_id
	d := mod.data[u32(id)]
	cnt := mod.extra[d.a]
	kind := core_ir.Bytes_Prim_Kind(d.b)
	switch kind {
	case .New:
		return expr_step_prim_call_args(em, frame, top, "$bytesNew(", d.a + 1, cnt)
	case .Len:
		if frame.step == 0 {
			frame.step = 1
			return js_byte(em, '(') && expr_push(em, top, base.Core_Id(mod.extra[d.a + 1]))
		}
		top^ -= 1
		return js_str(em, ").length")
	case .Get:
		coll := base.Core_Id(mod.extra[d.a + 1])
		p := "$bytesGetOpt(" if is_opt_get_result(mod, id, coll, false) else "$bytesGet("
		return expr_step_prim_call_args(em, frame, top, p, d.a + 1, cnt)
	case .Set:
		return expr_step_prim_call_args(em, frame, top, "$bytesSet(", d.a + 1, cnt)
	case .Slice:
		return expr_step_prim_call_args(em, frame, top, "$bytesSlice(", d.a + 1, cnt)
	case .Concat:
		return expr_step_prim_call_args(em, frame, top, "$bytesConcat(", d.a + 1, cnt)
	case .To_String:
		return expr_step_prim_call_args(em, frame, top, "$strFromBytes(", d.a + 1, cnt)
	}
	unreachable()
}

@(private = "file")
expr_step_str_prim :: proc(em: ^Js_Emitter, frame: ^Expr_Frame, top: ^u32) -> bool {
	mod := em.mod
	d := mod.data[u32(frame.node_id)]
	cnt := mod.extra[d.a]
	kind := core_ir.String_Prim_Kind(d.b)
	switch kind {
	case .Len_Bytes:
		return expr_step_prim_call_args(em, frame, top, "$strLenBytes(", d.a + 1, cnt)
	case .Len_Chars:
		return expr_step_prim_call_args(em, frame, top, "$strLenChars(", d.a + 1, cnt)
	case .Is_Empty:
		if frame.step == 0 {
			frame.step = 1
			return js_str(em, "((") && expr_push(em, top, base.Core_Id(mod.extra[d.a + 1]))
		}
		top^ -= 1
		return js_str(em, ").length === 0)")
	case .Contains:
		return expr_step_str_method(em, frame, top, "includes", d.a + 1, cnt)
	case .Starts_With:
		return expr_step_str_method(em, frame, top, "startsWith", d.a + 1, cnt)
	case .Ends_With:
		return expr_step_str_method(em, frame, top, "endsWith", d.a + 1, cnt)
	case .Index_Of:
		return expr_step_prim_call_args(em, frame, top, "$strIndexOf(", d.a + 1, cnt)
	case .Slice:
		return expr_step_prim_call_args(em, frame, top, "$strSlice(", d.a + 1, cnt)
	case .Trim:
		return expr_step_str_method(em, frame, top, "trim", d.a + 1, cnt)
	case .To_Upper:
		return expr_step_str_method(em, frame, top, "toUpperCase", d.a + 1, cnt)
	case .To_Lower:
		return expr_step_str_method(em, frame, top, "toLowerCase", d.a + 1, cnt)
	case .Split:
		return expr_step_str_method(em, frame, top, "split", d.a + 1, cnt)
	case .Join:
		return expr_step_str_method(em, frame, top, "join", d.a + 1, cnt)
	case .Replace:
		return expr_step_prim_call_args(em, frame, top, "$strRep(", d.a + 1, cnt)
	case .To_Int:
		return expr_step_prim_call_args(em, frame, top, "$strToInt(", d.a + 1, cnt)
	case .To_Float:
		return expr_step_prim_call_args(em, frame, top, "$strToFloat(", d.a + 1, cnt)
	case .From_Bytes:
		return expr_step_prim_call_args(em, frame, top, "$strFromBytes(", d.a + 1, cnt)
	case .To_Bytes:
		return expr_step_prim_call_args(em, frame, top, "(new TextEncoder()).encode(", d.a + 1, cnt)
	}
	unreachable()
}

@(private = "file")
expr_step_if_expr :: proc(em: ^Js_Emitter, frame: ^Expr_Frame, top: ^u32) -> bool {
	mod := em.mod
	d := mod.data[u32(frame.node_id)]
	if frame.step == 0 {
		frame.step = 1
		return js_str(em, "((") && expr_push(em, top, base.Core_Id(mod.extra[d.a]))
	}
	if frame.step == 1 {
		frame.step = 2
		return js_str(em, ") ? (") && expr_push(em, top, base.Core_Id(mod.extra[d.a + 1]))
	}
	if frame.step == 2 {
		frame.step = 3
		return js_str(em, ") : (") && expr_push(em, top, base.Core_Id(mod.extra[d.a + 2]))
	}
	top^ -= 1
	return js_str(em, "))")
}

@(private = "file")
expr_step_call_indirect_dict :: proc(em: ^Js_Emitter, frame: ^Expr_Frame, top: ^u32) -> bool {
	mod := em.mod
	op := mod.ops[u32(frame.node_id)]
	d := mod.data[u32(frame.node_id)]
	cnt := mod.extra[d.a + 1] + (d.b if op == .Call_Indirect else 0)
	if frame.step == 0 {
		frame.step = 1
		return js_byte(em, '(') && expr_push(em, top, base.Core_Id(mod.extra[d.a]))
	}
	if frame.step == 1 {
		if op == .Dict_Call {
			if !js_str(em, ").m") || !js_u64(em, u64(d.b)) || !js_byte(em, '(') {
				return false
			}
		} else if !js_str(em, ")(") {
			return false
		}
	}
	if frame.step - 1 < cnt {
		i := frame.step - 1
		frame.step += 1
		if i > 0 && !js_str(em, ", ") {
			return false
		}
		return expr_push(em, top, base.Core_Id(mod.extra[d.a + 2 + i]))
	}
	top^ -= 1
	return js_byte(em, ')')
}

@(private = "file")
expr_step_perform_service :: proc(em: ^Js_Emitter, frame: ^Expr_Frame, top: ^u32) -> bool {
	mod := em.mod
	id := frame.node_id
	d := mod.data[u32(id)]
	cap_loc := core_ir.Local_Id(mod.extra[d.a])
	cnt := mod.extra[d.a + 1]
	cls_fn_id, extra_off, in_cap, devirt := find_devirt_service_clause(em, id, cap_loc, d.b)
	if !devirt {
		if frame.step == 0 {
			if em.counters != nil {
				em.counters.unspecialized_handler_calls += 1
			}
			if !js_local_name(em, cap_loc) || !js_str(em, ".op") ||
				!js_u64(em, u64(d.b)) || !js_byte(em, '(') {
				return false
			}
		}
		if frame.step < cnt {
			i := frame.step
			frame.step += 1
			if i > 0 && !js_str(em, ", ") {
				return false
			}
			return expr_push(em, top, base.Core_Id(mod.extra[d.a + 2 + i]))
		}
		top^ -= 1
		return js_byte(em, ')')
	}
	scnt := mod.extra[extra_off] if extra_off != 0 else 0
	total := cnt + scnt
	if frame.step == 0 {
		if em.counters != nil {
			em.counters.specialized_handler_calls += 1
		}
		if !js_fn_name(em, cls_fn_id) || !js_byte(em, '(') {
			return false
		}
	}
	if frame.step < total {
		i := frame.step
		frame.step += 1
		if i > 0 && !js_str(em, ", ") {
			return false
		}
		arg_node: base.Core_Id
		if in_cap {
			arg_node = base.Core_Id(mod.extra[d.a + 2 + i]) if i < cnt else
				base.Core_Id(mod.extra[extra_off + 1 + (i - cnt)])
		} else {
			arg_node = base.Core_Id(mod.extra[extra_off + 1 + i]) if i < scnt else
				base.Core_Id(mod.extra[d.a + 2 + (i - scnt)])
		}
		return expr_push(em, top, arg_node)
	}
	top^ -= 1
	return js_byte(em, ')')
}

@(private = "file")
expr_step_raw_extern_args :: proc(
	em: ^Js_Emitter,
	frame: ^Expr_Frame,
	top: ^u32,
	ext: core_ir.Core_Extern_Desc,
	meta: core_ir.Js_Extern_Meta,
	arg_base: u32,
	first_arg: u32,
	cnt: u32,
	needs_opt: bool,
) -> bool {
	mod := em.mod
	for {
		if (frame.aux_b & 1) != 0 {
			frame.aux_b &= ~u32(1)
			if !js_str(em, " ?? null)") {
				return false
			}
		}
		i := frame.aux_a
		if i >= cnt {
			top^ -= 1
			return js_str(em, ") ?? undefined)" if needs_opt else ")")
		}
		if i > first_arg && !js_str(em, ", ") {
			return false
		}
		frame.aux_a = i + 1
		arg_node := base.Core_Id(mod.extra[arg_base + i])
		if meta.is_variadic && i + 1 == u32(ext.params_len) {
			return js_str(em, "...") && expr_push(em, top, arg_node)
		}
		if meta.null_none && ext_param_is_option(mod, ext, i) {
			if mod.ops[u32(arg_node)] == .Option_None {
				if !js_str(em, "null") {
					return false
				}
				continue
			}
			frame.aux_b |= 1
			return js_byte(em, '(') && expr_push(em, top, arg_node)
		}
		return expr_push(em, top, arg_node)
	}
}

@(private = "file")
expr_step_raw_extern_head :: proc(
	em: ^Js_Emitter,
	frame: ^Expr_Frame,
	top: ^u32,
	ext_id: core_ir.Extern_Id,
	ext: core_ir.Core_Extern_Desc,
	meta: core_ir.Js_Extern_Meta,
	arg_base: u32,
	cnt: u32,
	needs_opt: bool,
) -> bool {
	fname := get_str_from_mod(em.mod, meta.foreign_name)
	switch meta.binding_kind {
	case .Val:
		top^ -= 1
		if needs_opt {
			return js_byte(em, '(') && emit_extern_raw_path(em, fname) && js_str(em, " ?? undefined)")
		}
		return emit_extern_raw_path(em, fname)
	case .Module, .Module_Default, .Module_Namespace:
		aid := extern_import_id(em, ext_id)
		if meta.binding_kind == .Module_Namespace || meta.is_val {
			top^ -= 1
			if needs_opt {
				return js_str(em, "($ext_") && js_u64(em, u64(aid)) && js_str(em, " ?? undefined)")
			}
			return js_str(em, "$ext_") && js_u64(em, u64(aid))
		}
		frame.step, frame.aux_a = 2, 0
		if (needs_opt && !js_byte(em, '(')) || !js_str(em, "$ext_") || !js_u64(em, u64(aid)) ||
			!js_byte(em, '(') {
			return false
		}
		return expr_step_raw_extern_args(em, frame, top, ext, meta, arg_base, 0, cnt, needs_opt)
	case .Global, .New:
		frame.step, frame.aux_a = 2, 0
		if (needs_opt && !js_byte(em, '(')) || (meta.binding_kind == .New && !js_str(em, "new ")) ||
			!emit_extern_raw_path(em, fname) || !js_byte(em, '(') {
			return false
		}
		return expr_step_raw_extern_args(em, frame, top, ext, meta, arg_base, 0, cnt, needs_opt)
	case .Method, .Get, .Index_Get:
		frame.step = 1
		if needs_opt && !js_byte(em, '(') {
			return false
		}
		return expr_push(em, top, base.Core_Id(em.mod.extra[arg_base]))
	case .Instanceof:
		frame.step = 1
		return js_byte(em, '(') && expr_push(em, top, base.Core_Id(em.mod.extra[arg_base]))
	case .Identity:
		frame.step = 1
		if needs_opt && !js_byte(em, '(') {
			return false
		}
		return expr_push(em, top, base.Core_Id(em.mod.extra[arg_base]))
	case .Side_Effect, .Dynamic_Import, .Set, .Index_Set:
		unreachable()
	}
	unreachable()
}

@(private = "file")
expr_step_raw_extern :: proc(em: ^Js_Emitter, frame: ^Expr_Frame, top: ^u32) -> bool {
	mod := em.mod
	id := frame.node_id
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	ext_id: core_ir.Extern_Id
	arg_base, raw_cnt: u32
	if op == .Call_Extern {
		ext_id = core_ir.Extern_Id(d.b)
		arg_base = d.a + 1
		raw_cnt = mod.extra[d.a]
	} else {
		ext_id = core_ir.Extern_Id(mod.funcs[d.b].extern_idx)
		arg_base = d.a + 2
		raw_cnt = mod.extra[d.a] + mod.extra[d.a + 1]
	}
	ext := mod.externs[u32(ext_id)]
	meta := ext.target_meta.(core_ir.Js_Extern_Meta)
	cnt := effective_extern_arg_count(mod, meta, arg_base, raw_cnt)
	needs_opt := ext_ret_is_unboxed_option(mod, mod.types[u32(id)])
	if frame.step == 0 {
		return expr_step_raw_extern_head(em, frame, top, ext_id, ext, meta, arg_base, cnt, needs_opt)
	}
	fname := get_str_from_mod(mod, meta.foreign_name)
	if meta.binding_kind == .Identity {
		top^ -= 1
		return js_str(em, " ?? undefined)") if needs_opt else true
	}
	if meta.binding_kind == .Get {
		top^ -= 1
		return emit_extern_prop_access(em, fname) &&
			(js_str(em, " ?? undefined)") if needs_opt else true)
	}
	if meta.binding_kind == .Instanceof {
		top^ -= 1
		return js_str(em, " instanceof ") && emit_extern_raw_path(em, fname) && js_byte(em, ')')
	}
	if meta.binding_kind == .Index_Get {
		if frame.step == 1 {
			frame.step = 2
			return js_byte(em, '[') && expr_push(em, top, base.Core_Id(mod.extra[arg_base + 1]))
		}
		top^ -= 1
		return js_str(em, "] ?? undefined)" if needs_opt else "]")
	}
	if meta.binding_kind == .Method && frame.step == 1 {
		frame.step = 2
		frame.aux_a = 1
		if !emit_extern_prop_access(em, fname) || !js_byte(em, '(') {
			return false
		}
	}
	first_arg := u32(1) if meta.binding_kind == .Method else u32(0)
	return expr_step_raw_extern_args(em, frame, top, ext, meta, arg_base, first_arg, cnt, needs_opt)
}

@(private = "file")
expr_step_calls :: proc(em: ^Js_Emitter, frame: ^Expr_Frame, top: ^u32) -> bool {
	mod := em.mod
	id := frame.node_id
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	if op == .Call_Extern {
		return expr_step_raw_extern(em, frame, top)
	}
	if op == .Call_Indirect || op == .Dict_Call {
		return expr_step_call_indirect_dict(em, frame, top)
	}
	if op == .Call_Direct {
		if .Is_Extern in mod.funcs[d.b].flags {
			return expr_step_raw_extern(em, frame, top)
		}
		sum := mod.extra[d.a] + mod.extra[d.a + 1]
		if frame.step == 0 && (!js_fn_name(em, base.Func_Id(d.b)) || !js_byte(em, '(')) {
			return false
		}
		if frame.step < sum {
			i := frame.step
			frame.step += 1
			if i > 0 && !js_str(em, ", ") {
				return false
			}
			return expr_push(em, top, base.Core_Id(mod.extra[d.a + 2 + i]))
		}
		top^ -= 1
		return js_byte(em, ')')
	}
	return expr_step_perform_service(em, frame, top)
}

@(private = "package")
emit_simple_expr :: proc(em: ^Js_Emitter, root: base.Core_Id) -> bool {
	top: u32 = 0
	if !expr_push(em, &top, root) {
		return false
	}
	for top > 0 {
		frame := &em.expr_stack[top - 1]
		id := frame.node_id
		op := em.mod.ops[u32(id)]
		if frame.step == 0 {
			sm_record_origin(&em.sm, em.mod.origins[u32(id)])
		}
		ok: bool
		switch op {
		case .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String, .Const_Bytes,
			.Local_Get, .Global_Ref, .Fn_Ref, .Option_None, .Closure_New, .Dict_Make:
			ok = emit_leaf_expr(em, id)
			top -= 1
		case .Unary_Op, .String_Format, .Show_Value:
			ok = expr_step_unary_and_fmt(em, frame, &top)
		case .Binary_Op, .Eq_Value, .Compare_Value, .List_Get, .List_Concat, .Map_Get,
			.Range_New:
			ok = expr_step_binary_pair(em, frame, &top)
		case .Record_Get, .Record_Restrict, .Record_Extend, .Tuple_Get, .Variant_Tag,
			.Variant_Field, .Option_Some, .Option_Is_Some, .Option_Unwrap, .List_Len, .Ref_New,
			.Ref_Get, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag:
			ok = expr_step_single_wrap(em, frame, &top)
		case .Record_New, .Tuple_New, .List_New, .String_Concat:
			ok = expr_step_record_tuple_list(em, frame, &top)
		case .Variant_New:
			ok = expr_step_variant_new(em, frame, &top)
		case .List_Slice:
			ok = expr_step_prim_call_args(em, frame, &top, "$listSlice(", em.mod.data[u32(id)].a, 3)
		case .Map_Set:
			ok = expr_step_prim_call_args(em, frame, &top, "$mS(", em.mod.data[u32(id)].a, 3)
		case .Map_New:
			ok = expr_step_map_new(em, frame, &top)
		case .List_Op:
			ok = expr_step_list_prim(em, frame, &top)
		case .Vector_Op:
			ok = expr_step_vec_prim(em, frame, &top)
		case .Map_Op:
			ok = expr_step_map_prim(em, frame, &top)
		case .String_Op:
			ok = expr_step_str_prim(em, frame, &top)
		case .Bytes_Op:
			ok = expr_step_bytes_prim(em, frame, &top)
		case .Call_Direct, .Call_Indirect, .Call_Extern, .Dict_Call, .Perform_Service:
			ok = expr_step_calls(em, frame, &top)
		case .If_Branch:
			ok = expr_step_if_expr(em, frame, &top)
		case .Invalid, .Local_Set, .Record_Update, .List_Set, .Ref_Set, .Variant_Field_Set, .Seq,
			.Let_Bind,
			.Switch_Tag, .Switch_Int, .Switch_Str, .Loop_While, .Loop_For_Range,
			.Loop_For_Each, .Loop_Infinite, .Break_Loop, .Continue_Loop, .Return_Val,
			.Labeled_Block, .Labeled_Break, .Try_Finally, .Drop_Affine, .Defect_Trap,
			.Handler_New, .Handle_Scope, .Perform_Fail, .Perform_Control,
			.Resume_Cont, .Async_Prim, .Print_Val, .Assert_Cond, .Assert_Eq:
			unreachable()
		}
		if !ok {
			return false
		}
	}
	return true
}
