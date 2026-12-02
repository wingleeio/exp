package c_backend

import "exp:base"
import "exp:core_ir"

@(private = "package")
emit_val_array_arg :: proc(em: ^C_Emitter, ts: []u32) -> bool {
	if len(ts) == 0 {
		return c_str(em, "NULL, 0")
	}
	if !c_str(em, "(const ExpVal[]){") {
		return false
	}
	for tid, i in ts {
		if i > 0 && !c_str(em, ", ") {
			return false
		}
		if !c_temp_name(em, tid) {
			return false
		}
	}
	return c_str(em, "}, ") && c_u64(em, u64(len(ts)))
}

@(private = "package")
emit_leaf_expr :: proc(em: ^C_Emitter, id: base.Core_Id) -> bool {
	mod := em.mod
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	switch op {
	case .Const_Unit:
		return c_str(em, "exp_unit()")
	case .Const_Bool:
		return c_str(em, "exp_bool(true)" if d.a != 0 else "exp_bool(false)")
	case .Const_Int:
		return c_str(em, "exp_int(") && c_i64_lit(em, mod.int_pool[d.a]) && c_byte(em, ')')
	case .Const_Float:
		bits := transmute(u64)base.canonicalize_f64(mod.float_pool[d.a])
		return c_str(em, "exp_float_bits(") && c_u64_hex(em, bits) && c_byte(em, ')')
	case .Const_String:
		raw := mod.str_pool[d.a : d.a + d.b]
		return c_str(em, "exp_str_lit(") && c_cstr_lit(em, raw) && c_str(em, ", ") &&
			c_u64(em, u64(d.b)) && c_byte(em, ')')
	case .Const_Bytes:
		return emit_const_bytes_expr(em, mod.str_pool[d.a : d.a + d.b])
	case .Local_Get:
		return c_local_ref(em, core_ir.Local_Id(d.a))
	case .Global_Ref:
		return c_str(em, "exp_glob_") && c_u64(em, u64(d.a))
	case .Fn_Ref:
		return c_str(em, "exp_make_closure(exp_wrap_") && c_u64(em, u64(d.a)) &&
			c_str(em, ", NULL, 0)")
	case .Option_None:
		return c_str(em, "exp_none()")
	case .Dict_Make:
		return emit_dict_make_expr(em, d)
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
		.Closure_New, .Call_Direct, .Call_Indirect, .Call_Extern, .Dict_Call, .Handler_New,
		.Handle_Scope, .Perform_Service, .Perform_Fail, .Perform_Control, .Resume_Cont,
		.Error_Wrap, .Error_Unwrap, .Error_Match_Tag, .Async_Prim, .Print_Val, .Assert_Cond,
		.Assert_Eq:
		unreachable()
	}
	unreachable()
}

@(private = "file")
emit_const_bytes_expr :: proc(em: ^C_Emitter, raw: []u8) -> bool {
	if len(raw) == 0 {
		return c_str(em, "exp_bytes_from_buf(NULL, 0)")
	}
	if !c_str(em, "exp_bytes_from_buf((const uint8_t[]){") {
		return false
	}
	for b, i in raw {
		if i > 0 && !c_str(em, ", ") {
			return false
		}
		if !c_u64(em, u64(b)) {
			return false
		}
	}
	return c_str(em, "}, ") && c_u64(em, u64(len(raw))) && c_byte(em, ')')
}

@(private = "file")
emit_dict_make_expr :: proc(em: ^C_Emitter, d: core_ir.Core_Node_Data) -> bool {
	if d.b == 0 {
		return c_str(em, "exp_make_dict(NULL, 0)")
	}
	if !c_str(em, "exp_make_dict((const ExpCallFn[]){") {
		return false
	}
	for i := u32(0); i < d.b; i += 1 {
		if i > 0 && !c_str(em, ", ") {
			return false
		}
		if !c_str(em, "exp_wrap_") || !c_u64(em, u64(em.mod.extra[d.a + i])) {
			return false
		}
	}
	return c_str(em, "}, ") && c_u64(em, u64(d.b)) && c_byte(em, ')')
}

@(private = "package")
emit_unary_expr :: proc(em: ^C_Emitter, uop: core_ir.Core_Unary_Op, tid: u32) -> bool {
	switch uop {
	case .Neg_Int:
		return c_str(em, "exp_neg_i64(") && c_temp_name(em, tid) && c_byte(em, ')')
	case .Neg_Float:
		return c_str(em, "exp_float(-") && c_temp_name(em, tid) && c_str(em, ".v.f)")
	case .Not_Bool:
		return c_str(em, "exp_bool(!") && c_temp_name(em, tid) && c_str(em, ".v.b)")
	case .Bit_Not:
		return c_str(em, "exp_int(~") && c_temp_name(em, tid) && c_str(em, ".v.i)")
	case .Int_To_Float:
		return c_str(em, "exp_float((double)") && c_temp_name(em, tid) && c_str(em, ".v.i)")
	}
	unreachable()
}

@(private = "file")
emit_binary_int_bit :: proc(em: ^C_Emitter, bop: core_ir.Core_Bin_Op, t0: u32, t1: u32) -> bool {
	fn_name := ""
	switch bop {
	case .Add_Int:  fn_name = "exp_add_i64"
	case .Sub_Int:  fn_name = "exp_sub_i64"
	case .Mul_Int:  fn_name = "exp_mul_i64"
	case .Div_Int:  fn_name = "exp_div_i64"
	case .Rem_Int:  fn_name = "exp_rem_i64"
	case .Add_Wrap: fn_name = "exp_add_wrap"
	case .Sub_Wrap: fn_name = "exp_sub_wrap"
	case .Mul_Wrap: fn_name = "exp_mul_wrap"
	case .Bit_Or:   fn_name = "exp_bit_or"
	case .Bit_Xor:  fn_name = "exp_bit_xor"
	case .Bit_And:  fn_name = "exp_bit_and"
	case .Shl:      fn_name = "exp_shl"
	case .Shr:      fn_name = "exp_shr"
	case .Ushr:     fn_name = "exp_ushr"
	case .Add_Float, .Sub_Float, .Mul_Float, .Div_Float, .Rem_Float, .Eq_Prim, .Neq_Prim, .Ref_Eq,
		.Lt_Int, .Lte_Int, .Gt_Int, .Gte_Int, .Lt_Float, .Lte_Float, .Gt_Float, .Gte_Float,
		.Lt_Str, .Lte_Str, .Gt_Str, .Gte_Str, .And_Bool, .Or_Bool:
		unreachable()
	}
	return c_str(em, fn_name) && c_byte(em, '(') && c_temp_name(em, t0) && c_str(em, ", ") &&
		c_temp_name(em, t1) && c_byte(em, ')')
}

@(private = "file")
emit_binary_cmp_flt :: proc(em: ^C_Emitter, bop: core_ir.Core_Bin_Op, t0: u32, t1: u32) -> bool {
	switch bop {
	case .Add_Float:
		return c_str(em, "exp_float(") && c_temp_name(em, t0) && c_str(em, ".v.f + ") &&
			c_temp_name(em, t1) && c_str(em, ".v.f)")
	case .Sub_Float:
		return c_str(em, "exp_float(") && c_temp_name(em, t0) && c_str(em, ".v.f - ") &&
			c_temp_name(em, t1) && c_str(em, ".v.f)")
	case .Mul_Float:
		return c_str(em, "exp_float(") && c_temp_name(em, t0) && c_str(em, ".v.f * ") &&
			c_temp_name(em, t1) && c_str(em, ".v.f)")
	case .Div_Float:
		return c_str(em, "exp_float(") && c_temp_name(em, t0) && c_str(em, ".v.f / ") &&
			c_temp_name(em, t1) && c_str(em, ".v.f)")
	case .Rem_Float:
		return c_str(em, "exp_float(fmod(") && c_temp_name(em, t0) && c_str(em, ".v.f, ") &&
			c_temp_name(em, t1) && c_str(em, ".v.f))")
	case .Eq_Prim:
		return c_str(em, "exp_bool(exp_val_eq(") && c_temp_name(em, t0) && c_str(em, ", ") &&
			c_temp_name(em, t1) && c_str(em, "))")
	case .Ref_Eq:
		return c_str(em, "exp_bool(exp_val_ref_eq(") && c_temp_name(em, t0) && c_str(em, ", ") &&
			c_temp_name(em, t1) && c_str(em, "))")
	case .Neq_Prim:
		return c_str(em, "exp_bool(!exp_val_eq(") && c_temp_name(em, t0) && c_str(em, ", ") &&
			c_temp_name(em, t1) && c_str(em, "))")
	case .Lt_Int, .Lte_Int, .Gt_Int, .Gte_Int:
		op_s := " < " if bop == .Lt_Int else (" <= " if bop == .Lte_Int else
			(" > " if bop == .Gt_Int else " >= "))
		return c_str(em, "exp_bool(") && c_temp_name(em, t0) && c_str(em, ".v.i") &&
			c_str(em, op_s) && c_temp_name(em, t1) && c_str(em, ".v.i)")
	case .Lt_Float, .Lte_Float, .Gt_Float, .Gte_Float:
		op_s := " < " if bop == .Lt_Float else (" <= " if bop == .Lte_Float else
			(" > " if bop == .Gt_Float else " >= "))
		return c_str(em, "exp_bool(") && c_temp_name(em, t0) && c_str(em, ".v.f") &&
			c_str(em, op_s) && c_temp_name(em, t1) && c_str(em, ".v.f)")
	case .Lt_Str, .Lte_Str, .Gt_Str, .Gte_Str:
		op_s := " < 0)" if bop == .Lt_Str else (" <= 0)" if bop == .Lte_Str else
			(" > 0)" if bop == .Gt_Str else " >= 0)"))
		return c_str(em, "exp_bool(exp_str_cmp_raw((ExpStr *)") && c_temp_name(em, t0) &&
			c_str(em, ".v.p, (ExpStr *)") && c_temp_name(em, t1) && c_str(em, ".v.p)") &&
			c_str(em, op_s)
	case .Add_Int, .Sub_Int, .Mul_Int, .Div_Int, .Rem_Int, .Add_Wrap, .Sub_Wrap, .Mul_Wrap,
		.Bit_Or, .Bit_Xor, .Bit_And, .Shl, .Shr, .Ushr, .And_Bool, .Or_Bool:
		unreachable()
	}
	unreachable()
}

@(private = "package")
emit_binary_expr :: proc(em: ^C_Emitter, bop: core_ir.Core_Bin_Op, t0: u32, t1: u32) -> bool {
	switch bop {
	case .Add_Int, .Sub_Int, .Mul_Int, .Div_Int, .Rem_Int, .Add_Wrap, .Sub_Wrap, .Mul_Wrap,
		.Bit_Or, .Bit_Xor, .Bit_And, .Shl, .Shr, .Ushr:
		return emit_binary_int_bit(em, bop, t0, t1)
	case .Add_Float, .Sub_Float, .Mul_Float, .Div_Float, .Rem_Float, .Eq_Prim, .Neq_Prim, .Ref_Eq,
		.Lt_Int, .Lte_Int, .Gt_Int, .Gte_Int, .Lt_Float, .Lte_Float, .Gt_Float, .Gte_Float,
		.Lt_Str, .Lte_Str, .Gt_Str, .Gte_Str:
		return emit_binary_cmp_flt(em, bop, t0, t1)
	case .And_Bool:
		return c_str(em, "exp_bool(") && c_temp_name(em, t0) && c_str(em, ".v.b && ") &&
			c_temp_name(em, t1) && c_str(em, ".v.b)")
	case .Or_Bool:
		return c_str(em, "exp_bool(") && c_temp_name(em, t0) && c_str(em, ".v.b || ") &&
			c_temp_name(em, t1) && c_str(em, ".v.b)")
	}
	unreachable()
}

@(private = "file")
emit_arg_ref :: proc(em: ^C_Emitter, ts: []u32, arr_name: string, idx: u32) -> bool {
	if len(arr_name) > 0 {
		return c_str(em, arr_name) && c_byte(em, '[') && c_u64(em, u64(idx)) && c_byte(em, ']')
	}
	return c_temp_name(em, ts[idx])
}

@(private = "file")
emit_builtin_int_ext :: proc(
	em: ^C_Emitter,
	name: string,
	ts: []u32,
	arr: string,
	argc: u32,
) -> (bool, bool) {
	if name == "Int.abs" && argc >= 1 {
		return true, c_str(em, "exp_int_abs(") && emit_arg_ref(em, ts, arr, 0) && c_byte(em, ')')
	}
	if name == "Int.min" && argc >= 2 {
		return true, c_str(em, "exp_int(") && emit_arg_ref(em, ts, arr, 0) &&
			c_str(em, ".v.i < ") && emit_arg_ref(em, ts, arr, 1) && c_str(em, ".v.i ? ") &&
			emit_arg_ref(em, ts, arr, 0) && c_str(em, ".v.i : ") &&
			emit_arg_ref(em, ts, arr, 1) && c_str(em, ".v.i)")
	}
	if name == "Int.max" && argc >= 2 {
		return true, c_str(em, "exp_int(") && emit_arg_ref(em, ts, arr, 0) &&
			c_str(em, ".v.i > ") && emit_arg_ref(em, ts, arr, 1) && c_str(em, ".v.i ? ") &&
			emit_arg_ref(em, ts, arr, 0) && c_str(em, ".v.i : ") &&
			emit_arg_ref(em, ts, arr, 1) && c_str(em, ".v.i)")
	}
	if name == "Int.toFloat" && argc >= 1 {
		return true, c_str(em, "exp_float((double)") && emit_arg_ref(em, ts, arr, 0) &&
			c_str(em, ".v.i)")
	}
	if name == "Int.toString" && argc >= 1 {
		return true, c_str(em, "exp_int_to_str(") && emit_arg_ref(em, ts, arr, 0) && c_byte(em, ')')
	}
	return false, true
}

@(private = "file")
emit_builtin_float_unary_ext :: proc(
	em: ^C_Emitter,
	name: string,
	ts: []u32,
	arr: string,
) -> (bool, bool) {
	if name == "Float.abs" || name == "Float.floor" || name == "Float.ceil" ||
		name == "Float.round" || name == "Float.sqrt" || name == "Float.sin" ||
		name == "Float.cos" {
		cfn := "fabs" if name == "Float.abs" else name[len("Float."):]
		return true, c_str(em, "exp_float(") && c_str(em, cfn) && c_byte(em, '(') &&
			emit_arg_ref(em, ts, arr, 0) && c_str(em, ".v.f))")
	}
	if name == "Float.toInt" {
		return true, c_str(em, "exp_float_to_int(") && emit_arg_ref(em, ts, arr, 0) &&
			c_byte(em, ')')
	}
	if name == "Float.toBits" {
		return true, c_str(em, "exp_int((int64_t)exp_f64_to_u64(exp_canon_f64(") &&
			emit_arg_ref(em, ts, arr, 0) && c_str(em, ".v.f)))")
	}
	if name == "Float.fromBits" {
		return true, c_str(em, "exp_float_bits((uint64_t)") && emit_arg_ref(em, ts, arr, 0) &&
			c_str(em, ".v.i)")
	}
	if name == "Float.isNaN" {
		return true, c_str(em, "exp_bool(isnan(") && emit_arg_ref(em, ts, arr, 0) &&
			c_str(em, ".v.f))")
	}
	if name == "Float.isInfinite" {
		return true, c_str(em, "exp_bool(isinf(") && emit_arg_ref(em, ts, arr, 0) &&
			c_str(em, ".v.f))")
	}
	if name == "Float.isFinite" {
		return true, c_str(em, "exp_bool(isfinite(") && emit_arg_ref(em, ts, arr, 0) &&
			c_str(em, ".v.f))")
	}
	if name == "Float.toString" {
		return true, c_str(em, "exp_val_show_str(") && emit_arg_ref(em, ts, arr, 0) &&
			c_byte(em, ')')
	}
	return false, true
}

@(private = "file")
emit_builtin_float_ext :: proc(
	em: ^C_Emitter,
	name: string,
	ts: []u32,
	arr: string,
	argc: u32,
) -> (bool, bool) {
	if name == "Float.pi" {
		return true, c_str(em, "exp_float_bits(0x400921fb54442d18ULL)")
	}
	if argc >= 1 {
		if matched, ok := emit_builtin_float_unary_ext(em, name, ts, arr); matched {
			return true, ok
		}
	}
	if argc >= 2 && (name == "Float.min" || name == "Float.max") {
		cmp := ".v.f <= " if name == "Float.min" else ".v.f >= "
		return true, c_str(em, "exp_float(") && emit_arg_ref(em, ts, arr, 0) &&
			c_str(em, cmp) && emit_arg_ref(em, ts, arr, 1) && c_str(em, ".v.f ? ") &&
			emit_arg_ref(em, ts, arr, 0) && c_str(em, ".v.f : ") &&
			emit_arg_ref(em, ts, arr, 1) && c_str(em, ".v.f)")
	}
	return false, true
}

@(private = "package")
emit_extern_expr_from_slice :: proc(
	em: ^C_Emitter,
	ext_id: core_ir.Extern_Id,
	arr: string,
	nargs_expr: string,
) -> bool {
	if u32(ext_id) == 0 || int(ext_id) >= len(em.mod.externs) {
		return c_str(em, "(exp_defect(\"extern_contract\", \"invalid extern\"), exp_unit())")
	}
	ext := em.mod.externs[u32(ext_id)]
	name := get_str_from_mod(em.mod, ext.name)
	argc := u32(ext.params_len)
	if matched, ok := emit_builtin_int_ext(em, name, nil, arr, argc); matched {
		return ok
	}
	if matched, ok := emit_builtin_float_ext(em, name, nil, arr, argc); matched {
		return ok
	}
	_ = nargs_expr
	return c_str(
		em, "(exp_defect(\"extern_contract\", \"unimplemented extern in C backend\"), exp_unit())",
	)
}

@(private = "package")
emit_extern_from_temps :: proc(em: ^C_Emitter, ext_id: core_ir.Extern_Id, ts: []u32) -> bool {
	if u32(ext_id) == 0 || int(ext_id) >= len(em.mod.externs) {
		return c_str(em, "(exp_defect(\"extern_contract\", \"invalid extern\"), exp_unit())")
	}
	ext := em.mod.externs[u32(ext_id)]
	name := get_str_from_mod(em.mod, ext.name)
	argc := u32(len(ts))
	if matched, ok := emit_builtin_int_ext(em, name, ts, "", argc); matched {
		return ok
	}
	if matched, ok := emit_builtin_float_ext(em, name, ts, "", argc); matched {
		return ok
	}
	return c_str(
		em, "(exp_defect(\"extern_contract\", \"unimplemented extern in C backend\"), exp_unit())",
	)
}

@(private = "package")
emit_record_new_from_temps :: proc(em: ^C_Emitter, id: base.Core_Id, ts: []u32) -> bool {
	mod := em.mod
	ty_id := mod.types[u32(id)]
	if len(ts) == 0 {
		return c_str(em, "exp_rec_new(") && c_u64(em, u64(ty_id)) && c_str(em, "u, NULL, 0)")
	}
	has_td := int(ty_id) < len(mod.types_table)
	td := mod.types_table[u32(ty_id)] if has_td else core_ir.Core_Type_Desc{}
	if !c_str(em, "exp_rec_new(") || !c_u64(em, u64(ty_id)) ||
		!c_str(em, "u, (const ExpRecField[]){") {
		return false
	}
	for tid, i in ts {
		if i > 0 && !c_str(em, ", ") {
			return false
		}
		fname := ""
		occ: u16 = 0
		if has_td && u32(i) < u32(td.fields_len) &&
			int(td.fields_start + u32(i)) < len(mod.fields_table) {
			tf := mod.fields_table[td.fields_start + u32(i)]
			fname = get_str_from_mod(mod, tf.name)
			occ = tf.occ_index
		}
		if !c_byte(em, '{') || !c_cstr_lit(em, transmute([]u8)fname) || !c_str(em, ", ") ||
			!c_u64(em, u64(occ)) || !c_str(em, "u, ") || !c_temp_name(em, tid) ||
			!c_byte(em, '}') {
			return false
		}
	}
	return c_str(em, "}, ") && c_u64(em, u64(len(ts))) && c_byte(em, ')')
}

@(private = "package")
emit_record_update_from_temps :: proc(em: ^C_Emitter, id: base.Core_Id, ts: []u32) -> bool {
	mod := em.mod
	d := mod.data[u32(id)]
	ty_id := mod.types[u32(id)]
	if d.b == 0 {
		return c_str(em, "exp_rec_update(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_u64(em, u64(ty_id)) && c_str(em, "u, NULL, 0)")
	}
	if !c_str(em, "exp_rec_update(") || !c_temp_name(em, ts[0]) || !c_str(em, ", ") ||
		!c_u64(em, u64(ty_id)) || !c_str(em, "u, (const ExpRecUpd[]){") {
		return false
	}
	for i := u32(0); i < d.b; i += 1 {
		if i > 0 && !c_str(em, ", ") {
			return false
		}
		pos := d.a + 1 + i * 3
		fname := get_str_from_mod(mod, base.Str_Id(mod.extra[pos]))
		hint := mod.extra[pos + 1]
		if !c_byte(em, '{') || !c_cstr_lit(em, transmute([]u8)fname) || !c_str(em, ", ") {
			return false
		}
		if hint == core_ir.OPEN_FIELD_INDEX {
			if !c_str(em, "UINT32_MAX, ") {
				return false
			}
		} else if !c_u64(em, u64(hint)) || !c_str(em, "u, ") {
			return false
		}
		if !c_temp_name(em, ts[1 + i]) || !c_byte(em, '}') {
			return false
		}
	}
	return c_str(em, "}, ") && c_u64(em, u64(d.b)) && c_byte(em, ')')
}

@(private = "package")
emit_list_op_from_temps :: proc(em: ^C_Emitter, id: base.Core_Id, ts: []u32) -> bool {
	mod := em.mod
	kind := core_ir.List_Prim_Kind(mod.data[u32(id)].b)
	node_ty := mod.types[u32(id)]
	ty_kind := mod.types_table[u32(node_ty)].kind if int(node_ty) < len(mod.types_table) else .Unit
	switch kind {
	case .Push:
		return c_str(em, "exp_list_push(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_byte(em, ')')
	case .Pop:
		pm := "0"
		if ty_kind == .Tuple {
			pm = "1"
		} else if ty_kind == .Option {
			et := mod.types_table[u32(node_ty)].elem_type
			if int(u32(et)) < len(mod.types_table) && mod.types_table[u32(et)].kind == .Tuple {
				pm = "2"
			}
		}
		return c_str(em, "exp_seq_pop_res(exp_as_list(") && c_temp_name(em, ts[0]) &&
			c_str(em, "), ") && c_str(em, pm) && c_str(em, ", VAL_LIST)")
	case .Append:
		return c_str(em, "exp_list_concat(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_byte(em, ')')
	case .Reverse:
		return c_str(em, "exp_list_reverse(") && c_temp_name(em, ts[0]) && c_byte(em, ')')
	case .Contains:
		return c_str(em, "exp_list_contains(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_byte(em, ')')
	case .Index_Of:
		as_o := "true" if ty_kind == .Option else "false"
		return c_str(em, "exp_list_index_of(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_str(em, ", ") && c_str(em, as_o) && c_byte(em, ')')
	case .Map:
		return c_str(em, "exp_list_map(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_byte(em, ')')
	case .Filter:
		return c_str(em, "exp_list_filter(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_byte(em, ')')
	case .Fold:
		return c_str(em, "exp_list_fold(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_str(em, ", ") && c_temp_name(em, ts[2]) && c_byte(em, ')')
	case .Each:
		return c_str(em, "exp_list_each(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_byte(em, ')')
	case .Any:
		return c_str(em, "exp_list_any(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_byte(em, ')')
	case .All:
		return c_str(em, "exp_list_all(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_byte(em, ')')
	case .Flat_Map:
		return c_str(em, "exp_list_flat_map(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_byte(em, ')')
	case .Sort:
		if len(ts) >= 2 {
			return c_str(em, "exp_list_sort_impl(") && c_temp_name(em, ts[0]) &&
				c_str(em, ", true, ") && c_temp_name(em, ts[1]) && c_byte(em, ')')
		}
		return c_str(em, "exp_list_sort_impl(") && c_temp_name(em, ts[0]) &&
			c_str(em, ", false, exp_unit())")
	case .Zip:
		return c_str(em, "exp_list_zip(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_byte(em, ')')
	case .Is_Empty:
		return c_str(em, "exp_bool(exp_as_list(") && c_temp_name(em, ts[0]) &&
			c_str(em, ")->len == 0)")
	}
	unreachable()
}

@(private = "package")
emit_vec_op_from_temps :: proc(em: ^C_Emitter, id: base.Core_Id, ts: []u32) -> bool {
	mod := em.mod
	d := mod.data[u32(id)]
	kind := core_ir.Vector_Prim_Kind(d.b)
	node_ty := mod.types[u32(id)]
	ty_kind := mod.types_table[u32(node_ty)].kind if int(node_ty) < len(mod.types_table) else .Unit
	switch kind {
	case .New:
		return c_str(em, "exp_vec_new(") && emit_val_array_arg(em, ts) && c_byte(em, ')')
	case .Get:
		coll_id := base.Core_Id(mod.extra[d.a + 1]) if int(d.a + 1) < len(mod.extra) else
			base.INVALID_CORE
		opt := "true" if is_opt_get_result(mod, id, coll_id, false) else "false"
		return c_str(em, "exp_vec_get(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_str(em, ", ") && c_str(em, opt) && c_byte(em, ')')
	case .Set:
		return c_str(em, "exp_vec_set(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_str(em, ", ") && c_temp_name(em, ts[2]) && c_byte(em, ')')
	case .Push:
		return c_str(em, "exp_vec_push(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_byte(em, ')')
	case .Pop:
		pm := "0"
		if ty_kind == .Tuple {
			pm = "1"
		} else if ty_kind == .Option {
			et := mod.types_table[u32(node_ty)].elem_type
			if int(u32(et)) < len(mod.types_table) && mod.types_table[u32(et)].kind == .Tuple {
				pm = "2"
			}
		}
		return c_str(em, "exp_seq_pop_res(exp_as_vec(") && c_temp_name(em, ts[0]) &&
			c_str(em, "), ") && c_str(em, pm) && c_str(em, ", VAL_VEC)")
	case .Len:
		return c_str(em, "exp_int((int64_t)exp_as_vec(") && c_temp_name(em, ts[0]) &&
			c_str(em, ")->len)")
	case .Is_Empty:
		return c_str(em, "exp_bool(exp_as_vec(") && c_temp_name(em, ts[0]) &&
			c_str(em, ")->len == 0)")
	case .Slice:
		return c_str(em, "exp_vec_slice(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_str(em, ", ") && c_temp_name(em, ts[2]) && c_byte(em, ')')
	case .To_List:
		return c_str(em, "exp_seq_make(VAL_LIST, exp_as_vec(") && c_temp_name(em, ts[0]) &&
			c_str(em, ")->elems, exp_as_vec(") && c_temp_name(em, ts[0]) && c_str(em, ")->len)")
	case .From_List:
		return c_str(em, "exp_seq_make(VAL_VEC, exp_as_list(") && c_temp_name(em, ts[0]) &&
			c_str(em, ")->elems, exp_as_list(") && c_temp_name(em, ts[0]) && c_str(em, ")->len)")
	}
	unreachable()
}

@(private = "package")
emit_map_op_from_temps :: proc(em: ^C_Emitter, id: base.Core_Id, ts: []u32) -> bool {
	kind := core_ir.Map_Prim_Kind(em.mod.data[u32(id)].b)
	switch kind {
	case .Len:
		return c_str(em, "exp_int((int64_t)exp_as_map(") && c_temp_name(em, ts[0]) &&
			c_str(em, ")->len)")
	case .Is_Empty:
		return c_str(em, "exp_bool(exp_as_map(") && c_temp_name(em, ts[0]) &&
			c_str(em, ")->len == 0)")
	case .Contains:
		return c_str(em, "exp_map_contains(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_byte(em, ')')
	case .Delete:
		return c_str(em, "exp_map_delete(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_byte(em, ')')
	case .Keys:
		return c_str(em, "exp_map_proj(") && c_temp_name(em, ts[0]) && c_str(em, ", 0)")
	case .Values:
		return c_str(em, "exp_map_proj(") && c_temp_name(em, ts[0]) && c_str(em, ", 1)")
	case .Entries:
		return c_str(em, "exp_map_proj(") && c_temp_name(em, ts[0]) && c_str(em, ", 2)")
	case .Merge:
		return c_str(em, "exp_map_merge(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_byte(em, ')')
	case .From_List:
		return c_str(em, "exp_map_from_list(") && c_temp_name(em, ts[0]) && c_byte(em, ')')
	}
	unreachable()
}

@(private = "package")
emit_str_op_from_temps :: proc(em: ^C_Emitter, id: base.Core_Id, ts: []u32) -> bool {
	mod := em.mod
	kind := core_ir.String_Prim_Kind(mod.data[u32(id)].b)
	node_ty := mod.types[u32(id)]
	ty_kind := mod.types_table[u32(node_ty)].kind if int(node_ty) < len(mod.types_table) else .Unit
	switch kind {
	case .Len_Bytes:
		return c_str(em, "exp_int((int64_t)exp_as_str(") && c_temp_name(em, ts[0]) &&
			c_str(em, ")->len)")
	case .Len_Chars:
		return c_str(em, "exp_int((int64_t)exp_utf8_rune_count(exp_as_str(") &&
			c_temp_name(em, ts[0]) && c_str(em, ")->data, exp_as_str(") &&
			c_temp_name(em, ts[0]) && c_str(em, ")->len))")
	case .Is_Empty:
		return c_str(em, "exp_bool(exp_as_str(") && c_temp_name(em, ts[0]) &&
			c_str(em, ")->len == 0)")
	case .Contains:
		return c_str(em, "exp_str_contains(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_byte(em, ')')
	case .Starts_With:
		return c_str(em, "exp_str_starts_with(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_byte(em, ')')
	case .Ends_With:
		return c_str(em, "exp_str_ends_with(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_byte(em, ')')
	case .Index_Of:
		as_o := "true" if ty_kind == .Option else "false"
		return c_str(em, "exp_str_index_of(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_str(em, ", ") && c_str(em, as_o) && c_byte(em, ')')
	case .Slice:
		return c_str(em, "exp_str_slice(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_str(em, ", ") && c_temp_name(em, ts[2]) && c_byte(em, ')')
	case .Trim:
		return c_str(em, "exp_str_trim(") && c_temp_name(em, ts[0]) && c_byte(em, ')')
	case .To_Upper:
		return c_str(em, "exp_str_case(") && c_temp_name(em, ts[0]) && c_str(em, ", true)")
	case .To_Lower:
		return c_str(em, "exp_str_case(") && c_temp_name(em, ts[0]) && c_str(em, ", false)")
	case .Split:
		return c_str(em, "exp_str_split(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_byte(em, ')')
	case .Join:
		return c_str(em, "exp_str_join(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_byte(em, ')')
	case .Replace:
		return c_str(em, "exp_str_replace(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_str(em, ", ") && c_temp_name(em, ts[2]) && c_byte(em, ')')
	case .To_Int:
		return c_str(em, "exp_str_to_int(") && c_temp_name(em, ts[0]) && c_byte(em, ')')
	case .To_Float:
		return c_str(em, "exp_str_to_float(") && c_temp_name(em, ts[0]) && c_byte(em, ')')
	case .From_Bytes:
		opt := "true" if option_nesting_depth(mod, node_ty) > 0 else "false"
		return c_str(em, "exp_bytes_to_str(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_str(em, opt) && c_byte(em, ')')
	case .To_Bytes:
		return c_str(em, "exp_str_to_bytes(") && c_temp_name(em, ts[0]) && c_byte(em, ')')
	}
	unreachable()
}

@(private = "package")
emit_bytes_op_from_temps :: proc(em: ^C_Emitter, id: base.Core_Id, ts: []u32) -> bool {
	mod := em.mod
	kind := core_ir.Bytes_Prim_Kind(mod.data[u32(id)].b)
	node_ty := mod.types[u32(id)]
	switch kind {
	case .New:
		return c_str(em, "exp_bytes_new(") && emit_val_array_arg(em, ts) && c_byte(em, ')')
	case .Len:
		return c_str(em, "exp_int((int64_t)((ExpBytes *)") && c_temp_name(em, ts[0]) &&
			c_str(em, ".v.p)->len)")
	case .Get:
		opt := "true" if option_nesting_depth(mod, node_ty) > 0 else "false"
		return c_str(em, "exp_bytes_get(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_str(em, ", ") && c_str(em, opt) && c_byte(em, ')')
	case .Set:
		return c_str(em, "exp_bytes_set(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_str(em, ", ") && c_temp_name(em, ts[2]) && c_byte(em, ')')
	case .Slice:
		return c_str(em, "exp_bytes_slice(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_str(em, ", ") && c_temp_name(em, ts[2]) && c_byte(em, ')')
	case .Concat:
		return c_str(em, "exp_bytes_concat(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_byte(em, ')')
	case .To_String:
		opt := "true" if option_nesting_depth(mod, node_ty) > 0 else "false"
		return c_str(em, "exp_bytes_to_str(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_str(em, opt) && c_byte(em, ')')
	}
	unreachable()
}
