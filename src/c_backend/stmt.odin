package c_backend

import "exp:base"
import "exp:core_ir"

@(private = "file")
stmt_push :: proc(
	em: ^C_Emitter,
	top: ^u32,
	node_id: base.Core_Id,
	dest: Emit_Dest,
) -> bool {
	if top^ >= core_ir.MAX_IR_DEPTH {
		em.err = .Max_Depth_Exceeded
		return false
	}
	em.stmt_stack[top^] = Stmt_Frame{node_id = node_id, dest = dest}
	top^ += 1
	return true
}

@(private = "file")
alloc_temp_slots :: proc(em: ^C_Emitter, count: u32) -> (u32, bool) {
	needed, ok := base.checked_add_u32(em.temp_pool_len, count)
	if !ok || int(needed) > len(em.temp_pool) {
		em.err = .Max_Depth_Exceeded
		return 0, false
	}
	start := em.temp_pool_len
	em.temp_pool_len = needed
	return start, true
}

@(private = "file")
push_child_to_temp :: proc(
	em: ^C_Emitter,
	top: ^u32,
	child_id: base.Core_Id,
) -> (u32, bool) {
	tid := next_temp(em)
	if !c_indent(em) || !c_str(em, "ExpVal ") || !c_temp_name(em, tid) ||
		!c_str(em, " = exp_unit();\n") {
		return 0, false
	}
	if !stmt_push(em, top, child_id, Emit_Dest{kind = .Assign_Temp, temp_id = tid}) {
		return 0, false
	}
	return tid, true
}

@(private = "file")
scope_push :: proc(em: ^C_Emitter, entry: Scope_Entry) -> bool {
	if em.scope_len >= core_ir.MAX_IR_DEPTH {
		em.err = .Max_Depth_Exceeded
		return false
	}
	em.scope_stack[em.scope_len] = entry
	em.scope_len += 1
	return true
}

@(private = "file")
has_active_unwind_scope :: proc(em: ^C_Emitter) -> bool {
	for i := u32(0); i < em.scope_len; i += 1 {
		k := em.scope_stack[i].kind
		if k == .Try_Finally || k == .Fail_Scope || k == .Abort_Scope {
			return true
		}
	}
	return false
}

@(private = "file")
emit_pop_abort_range :: proc(em: ^C_Emitter, low_excl: int, high_excl: int) -> bool {
	for i := low_excl + 1; i < high_excl; i += 1 {
		if em.scope_stack[i].kind == .Abort_Scope {
			return c_str(em, "exp_jmp_top = _af_") &&
				c_u64(em, u64(em.scope_stack[i].id)) && c_str(em, ".prev; ")
		}
	}
	return true
}

@(private = "file")
emit_fail_propagate_from :: proc(em: ^C_Emitter, active_len: u32) -> bool {
	for i := int(active_len) - 1; i >= 0; i -= 1 {
		e := em.scope_stack[i]
		if e.kind == .Try_Finally {
			return emit_pop_abort_range(em, i, int(active_len)) &&
				c_str(em, "goto _tf_") && c_u64(em, u64(e.id)) && c_str(em, ";")
		}
		if e.kind == .Fail_Scope {
			return emit_pop_abort_range(em, i, int(active_len)) &&
				c_str(em, "goto _fail_") && c_u64(em, u64(e.id)) && c_str(em, ";")
		}
	}
	return emit_pop_abort_range(em, -1, int(active_len)) && c_str(em, "return exp_unit();")
}

@(private = "file")
emit_fail_check :: proc(em: ^C_Emitter) -> bool {
	return c_indent(em) && c_str(em, "if (exp_fail_active) { ") &&
		emit_fail_propagate_from(em, em.scope_len) && c_str(em, " }\n")
}

@(private = "file")
emit_return_expr_or_temp :: proc(em: ^C_Emitter, val_is_temp: bool, tid: u32) -> bool {
	for i := int(em.scope_len) - 1; i >= 0; i -= 1 {
		e := em.scope_stack[i]
		if e.kind == .Try_Finally {
			if !c_indent(em) || !c_str(em, "_uw->k = 1; _uw->v = ") {
				return false
			}
			if val_is_temp {
				if !c_temp_name(em, tid) {
					return false
				}
			} else if !c_str(em, "exp_unit()") {
				return false
			}
			return c_str(em, "; ") && emit_pop_abort_range(em, i, int(em.scope_len)) &&
				c_str(em, "goto _tf_") && c_u64(em, u64(e.id)) && c_str(em, ";\n")
		}
	}
	if !c_indent(em) || !emit_pop_abort_range(em, -1, int(em.scope_len)) || !c_str(em, "return ") {
		return false
	}
	if val_is_temp {
		if !c_temp_name(em, tid) {
			return false
		}
	} else if !c_str(em, "exp_unit()") {
		return false
	}
	return c_str(em, ";\n")
}

@(private = "file")
emit_dest_temp :: proc(em: ^C_Emitter, dest: Emit_Dest, tid: u32) -> bool {
	switch dest.kind {
	case .Discard:
		return true
	case .Return:
		return emit_return_expr_or_temp(em, true, tid)
	case .Assign_Local:
		return c_indent(em) && c_local_ref(em, dest.local_id) && c_str(em, " = ") &&
			c_temp_name(em, tid) && c_str(em, ";\n")
	case .Assign_Temp:
		return c_indent(em) && c_temp_name(em, dest.temp_id) && c_str(em, " = ") &&
			c_temp_name(em, tid) && c_str(em, ";\n")
	}
	unreachable()
}

@(private = "file")
emit_dest_unit :: proc(em: ^C_Emitter, dest: Emit_Dest) -> bool {
	switch dest.kind {
	case .Discard:
		return true
	case .Return:
		return emit_return_expr_or_temp(em, false, 0)
	case .Assign_Local:
		return c_indent(em) && c_local_ref(em, dest.local_id) && c_str(em, " = exp_unit();\n")
	case .Assign_Temp:
		return c_indent(em) && c_temp_name(em, dest.temp_id) && c_str(em, " = exp_unit();\n")
	}
	unreachable()
}

@(private = "file")
emit_dest_inline_begin :: proc(em: ^C_Emitter, dest: Emit_Dest) -> (u32, bool, bool) {
	switch dest.kind {
	case .Discard:
		return 0, false, c_indent(em) && c_str(em, "(void)(")
	case .Assign_Local:
		return 0, false, c_indent(em) && c_local_ref(em, dest.local_id) && c_str(em, " = ")
	case .Assign_Temp:
		return 0, false, c_indent(em) && c_temp_name(em, dest.temp_id) && c_str(em, " = ")
	case .Return:
		if !has_active_unwind_scope(em) {
			return 0, false, c_indent(em) && c_str(em, "return ")
		}
		tid := next_temp(em)
		ok := c_indent(em) && c_str(em, "ExpVal ") && c_temp_name(em, tid) && c_str(em, " = ")
		return tid, true, ok
	}
	unreachable()
}

@(private = "file")
emit_dest_inline_end :: proc(em: ^C_Emitter, dest: Emit_Dest, tid: u32, via_tmp: bool) -> bool {
	if dest.kind == .Discard {
		return c_str(em, ");\n")
	}
	if !c_str(em, ";\n") {
		return false
	}
	if via_tmp {
		return emit_return_expr_or_temp(em, true, tid)
	}
	return true
}

@(private = "file")
emit_tf_dispatch_uw :: proc(em: ^C_Emitter) -> bool {
	for i := int(em.scope_len) - 1; i >= 0; i -= 1 {
		e := em.scope_stack[i]
		if e.kind == .Try_Finally {
			return c_indent(em) && emit_pop_abort_range(em, i, int(em.scope_len)) &&
				c_str(em, "goto _tf_") && c_u64(em, u64(e.id)) && c_str(em, ";\n")
		}
		if e.kind == .Loop {
			if !c_indent(em) || !c_str(em, "if (_uw->k == 2 && _uw->t == ") ||
				!c_u64(em, u64(e.id)) || !c_str(em, "u) { _uw->k = 0; ") {
				return false
			}
			if e.has_res {
				if !c_temp_name(em, e.res_temp) || !c_str(em, " = _uw->v; ") {
					return false
				}
			}
			if !emit_pop_abort_range(em, i, int(em.scope_len)) || !c_str(em, "goto _loop_brk_") ||
				!c_u64(em, u64(e.id)) || !c_str(em, "; }\n") {
				return false
			}
			if !c_indent(em) || !c_str(em, "if (_uw->k == 3 && _uw->t == ") ||
				!c_u64(em, u64(e.id)) || !c_str(em, "u) { _uw->k = 0; ") ||
				!emit_pop_abort_range(em, i, int(em.scope_len)) ||
				!c_str(em, "goto _loop_cont_") || !c_u64(em, u64(e.id)) || !c_str(em, "; }\n") {
				return false
			}
		} else if e.kind == .Labeled_Block {
			if !c_indent(em) || !c_str(em, "if (_uw->k == 4 && _uw->t == ") ||
				!c_u64(em, u64(e.id)) || !c_str(em, "u) { _uw->k = 0; ") {
				return false
			}
			if e.has_res {
				if !c_temp_name(em, e.res_temp) || !c_str(em, " = _uw->v; ") {
					return false
				}
			}
			if !emit_pop_abort_range(em, i, int(em.scope_len)) || !c_str(em, "goto _lbl_") ||
				!c_u64(em, u64(e.id)) || !c_str(em, "; }\n") {
				return false
			}
		}
	}
	return c_indent(em) && c_str(em, "if (_uw->k == 1) { _uw->k = 0; ") &&
		emit_pop_abort_range(em, -1, int(em.scope_len)) && c_str(em, "return _uw->v; }\n")
}

@(private = "file")
emit_record_op_from_temps :: proc(em: ^C_Emitter, id: base.Core_Id, ts: []u32) -> (bool, bool) {
	mod := em.mod
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	switch op {
	case .Record_New:
		return false, emit_record_new_from_temps(em, id, ts)
	case .Record_Get:
		fnm := get_str_from_mod(mod, base.Str_Id(mod.extra[d.a + 1]))
		ok := c_str(em, "exp_rec_get(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_cstr_lit(em, transmute([]u8)fnm) && c_str(em, ", ")
		if d.b == core_ir.OPEN_FIELD_INDEX {
			ok = ok && c_str(em, "UINT32_MAX)")
		} else {
			ok = ok && c_u64(em, u64(d.b)) && c_str(em, "u)")
		}
		return false, ok
	case .Record_Update:
		return false, emit_record_update_from_temps(em, id, ts)
	case .Record_Extend:
		fnm := get_str_from_mod(mod, base.Str_Id(d.b))
		return false, c_str(em, "exp_rec_extend(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_u64(em, u64(mod.types[u32(id)])) && c_str(em, "u, ") &&
			c_cstr_lit(em, transmute([]u8)fnm) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_byte(em, ')')
	case .Record_Restrict:
		fnm := get_str_from_mod(mod, base.Str_Id(d.b))
		return false, c_str(em, "exp_rec_restrict(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_u64(em, u64(mod.types[u32(id)])) && c_str(em, "u, ") &&
			c_cstr_lit(em, transmute([]u8)fnm) && c_byte(em, ')')
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Tuple_New,
		.Tuple_Get, .Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_None,
		.Option_Some,
		.Option_Is_Some, .Option_Unwrap, .List_New, .List_Get, .List_Set, .List_Len,
		.List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_New, .Map_Get, .Map_Set,
		.Map_Op, .String_Op, .Bytes_Op, .Ref_New, .Ref_Get, .Ref_Set, .Range_New, .Seq,
		.Let_Bind, .If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str, .Loop_While,
		.Loop_For_Range, .Loop_For_Each, .Loop_Infinite, .Break_Loop, .Continue_Loop,
		.Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally, .Drop_Affine, .Defect_Trap,
		.Closure_New, .Call_Direct, .Call_Indirect, .Call_Extern, .Dict_Make, .Dict_Call,
		.Handler_New, .Handle_Scope, .Perform_Service, .Perform_Fail, .Perform_Control,
		.Resume_Cont, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag, .Async_Prim, .Print_Val,
		.Assert_Cond, .Assert_Eq:
		unreachable()
	}
	unreachable()
}

@(private = "file")
emit_simple_op_from_temps :: proc(
	em: ^C_Emitter,
	id: base.Core_Id,
	ts: []u32,
) -> (bool, bool) {
	mod := em.mod
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	switch op {
	case .Unary_Op:
		return false, emit_unary_expr(em, core_ir.Core_Unary_Op(d.a), ts[0])
	case .Binary_Op:
		return false, emit_binary_expr(em, core_ir.Core_Bin_Op(d.b), ts[0], ts[1])
	case .String_Concat:
		return false, c_str(em, "exp_str_concat(") && emit_val_array_arg(em, ts) && c_byte(em, ')')
	case .String_Format:
		spec := get_str_from_mod(mod, base.Str_Id(d.b))
		return false, c_str(em, "exp_format_val(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_cstr_lit(em, transmute([]u8)spec) && c_byte(em, ')')
	case .Show_Value:
		if d.b != 0 && int(d.b) < len(mod.funcs) {
			return true, c_str(em, "exp_fn_") && c_u64(em, u64(d.b)) && c_byte(em, '(') &&
				c_temp_name(em, ts[0]) && c_byte(em, ')')
		}
		return false, c_str(em, "exp_val_show_str(") && c_temp_name(em, ts[0]) && c_byte(em, ')')
	case .Eq_Value:
		return false, c_str(em, "exp_bool(exp_val_eq(") && c_temp_name(em, ts[0]) &&
			c_str(em, ", ") && c_temp_name(em, ts[1]) && c_str(em, "))")
	case .Compare_Value:
		return false, c_str(em, "exp_int(exp_val_cmp(") && c_temp_name(em, ts[0]) &&
			c_str(em, ", ") && c_temp_name(em, ts[1]) && c_str(em, "))")
	case .Print_Val:
		return false, c_str(em, "exp_print_val(") && c_temp_name(em, ts[0]) && c_byte(em, ')')
	case .Record_New, .Record_Get, .Record_Update, .Record_Extend, .Record_Restrict:
		return emit_record_op_from_temps(em, id, ts)
	case .Tuple_New, .Tuple_Get, .Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set,
		.Option_Some,
		.Option_Is_Some, .Option_Unwrap, .List_New, .List_Get, .List_Set, .List_Len,
		.List_Concat, .List_Slice, .List_Op, .Vector_Op:
		return emit_agg_list_ops_from_temps(em, id, ts)
	case .Map_New, .Map_Get, .Map_Set, .Map_Op, .String_Op, .Bytes_Op, .Ref_New, .Ref_Get,
		.Ref_Set, .Range_New, .Closure_New, .Handler_New, .Error_Wrap, .Error_Unwrap,
		.Error_Match_Tag, .Call_Extern, .Async_Prim:
		return emit_coll_eff_ops_from_temps(em, id, ts)
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Option_None, .Seq,
		.Let_Bind, .If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str, .Loop_While,
		.Loop_For_Range, .Loop_For_Each, .Loop_Infinite, .Break_Loop, .Continue_Loop,
		.Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally, .Drop_Affine, .Defect_Trap,
		.Call_Direct, .Call_Indirect, .Dict_Make, .Dict_Call, .Handle_Scope, .Perform_Service,
		.Perform_Fail, .Perform_Control, .Resume_Cont, .Assert_Cond, .Assert_Eq:
		unreachable()
	}
	unreachable()
}

@(private = "file")
emit_agg_list_ops_from_temps :: proc(
	em: ^C_Emitter,
	id: base.Core_Id,
	ts: []u32,
) -> (bool, bool) {
	mod := em.mod
	d := mod.data[u32(id)]
	switch mod.ops[u32(id)] {
	case .Tuple_New:
		return false, c_str(em, "exp_tup_new(") && emit_val_array_arg(em, ts) && c_byte(em, ')')
	case .Tuple_Get:
		return false, emit_call_temp_u64(em, "exp_tup_get", ts[0], u64(d.b))
	case .Variant_New:
		return false, c_str(em, "exp_var_new(") && c_u64(em, u64(mod.types[u32(id)])) &&
			c_str(em, "u, ") && c_u64(em, u64(d.b)) && c_str(em, "u, ") &&
			emit_val_array_arg(em, ts) && c_byte(em, ')')
	case .Variant_Tag:
		return false, emit_call_1temp(em, "exp_var_tag", ts[0])
	case .Variant_Field:
		return false, emit_call_temp_u64(em, "exp_var_field", ts[0], u64(d.b))
	case .Variant_Field_Set:
		return false, c_str(em, "exp_var_field_set(") && c_temp_name(em, ts[0]) &&
			c_str(em, ", ") && c_u64(em, u64(d.b)) && c_str(em, "u, ") &&
			c_temp_name(em, ts[1]) && c_byte(em, ')')
	case .Option_Some:
		return false, emit_call_1temp(em, "exp_some", ts[0])
	case .Option_Is_Some:
		return false, c_str(em, "exp_bool(") && c_temp_name(em, ts[0]) && c_str(em, ".tag == VAL_SOME)")
	case .Option_Unwrap:
		return false, emit_call_1temp(em, "exp_opt_unwrap", ts[0])
	case .List_New:
		ty := mod.types[u32(id)]
		is_v := int(ty) < len(mod.types_table) && mod.types_table[u32(ty)].kind == .Vector
		fn_s := "exp_vec_new(" if is_v else "exp_list_new("
		return false, c_str(em, fn_s) && emit_val_array_arg(em, ts) && c_byte(em, ')')
	case .List_Get:
		opt := "true" if is_opt_get_result(mod, id, base.Core_Id(d.a), false) else "false"
		return false, c_str(em, "exp_list_get(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_str(em, ", ") && c_str(em, opt) && c_byte(em, ')')
	case .List_Set:
		return false, emit_call_3temp(em, "exp_list_set", ts[0], ts[1], ts[2])
	case .List_Len:
		return false, emit_call_1temp(em, "exp_list_len", ts[0])
	case .List_Concat:
		return false, emit_call_2temp(em, "exp_list_concat", ts[0], ts[1])
	case .List_Slice:
		return false, emit_call_3temp(em, "exp_list_slice", ts[0], ts[1], ts[2])
	case .List_Op:
		kind := core_ir.List_Prim_Kind(d.b)
		may_f := kind == .Map || kind == .Filter || kind == .Fold || kind == .Each ||
			kind == .Any || kind == .All || kind == .Flat_Map || (kind == .Sort && len(ts) >= 2)
		return may_f, emit_list_op_from_temps(em, id, ts)
	case .Vector_Op:
		return false, emit_vec_op_from_temps(em, id, ts)
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String, .Const_Bytes,
		.Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op, .String_Concat,
		.String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New, .Record_Get,
		.Record_Update, .Record_Extend, .Record_Restrict, .Option_None, .Map_New, .Map_Get,
		.Map_Set, .Map_Op, .String_Op, .Bytes_Op, .Ref_New, .Ref_Get, .Ref_Set, .Range_New, .Seq,
		.Let_Bind, .If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str, .Loop_While, .Loop_For_Range,
		.Loop_For_Each, .Loop_Infinite, .Break_Loop, .Continue_Loop, .Return_Val, .Labeled_Block,
		.Labeled_Break, .Try_Finally, .Drop_Affine, .Defect_Trap, .Closure_New, .Call_Direct,
		.Call_Indirect, .Call_Extern, .Dict_Make, .Dict_Call, .Handler_New, .Handle_Scope,
		.Perform_Service, .Perform_Fail, .Perform_Control, .Resume_Cont, .Error_Wrap,
		.Error_Unwrap, .Error_Match_Tag, .Async_Prim, .Print_Val, .Assert_Cond, .Assert_Eq:
		unreachable()
	}
	unreachable()
}

@(private = "file")
emit_call_1temp :: proc(em: ^C_Emitter, fn_name: string, t0: u32) -> bool {
	return c_str(em, fn_name) && c_byte(em, '(') && c_temp_name(em, t0) && c_byte(em, ')')
}

@(private = "file")
emit_call_2temp :: proc(em: ^C_Emitter, fn_name: string, t0, t1: u32) -> bool {
	return c_str(em, fn_name) && c_byte(em, '(') && c_temp_name(em, t0) &&
		c_str(em, ", ") && c_temp_name(em, t1) && c_byte(em, ')')
}

@(private = "file")
emit_call_3temp :: proc(em: ^C_Emitter, fn_name: string, t0, t1, t2: u32) -> bool {
	return c_str(em, fn_name) && c_byte(em, '(') && c_temp_name(em, t0) &&
		c_str(em, ", ") && c_temp_name(em, t1) && c_str(em, ", ") &&
		c_temp_name(em, t2) && c_byte(em, ')')
}

@(private = "file")
emit_call_temp_u64 :: proc(em: ^C_Emitter, fn_name: string, t0: u32, v: u64) -> bool {
	return c_str(em, fn_name) && c_byte(em, '(') && c_temp_name(em, t0) &&
		c_str(em, ", ") && c_u64(em, v) && c_byte(em, ')')
}

@(private = "file")
emit_coll_eff_ops_from_temps :: proc(
	em: ^C_Emitter,
	id: base.Core_Id,
	ts: []u32,
) -> (bool, bool) {
	mod := em.mod
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	switch op {
	case .Map_New:
		return false, emit_map_new_expr(em, ts)
	case .Map_Get:
		opt := "true" if is_opt_get_result(mod, id, base.Core_Id(d.a), true) else "false"
		return false, c_str(em, "exp_map_get(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_str(em, ", ") && c_str(em, opt) && c_byte(em, ')')
	case .Map_Set:
		return false, c_str(em, "exp_map_set(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_str(em, ", ") && c_temp_name(em, ts[2]) && c_byte(em, ')')
	case .Map_Op:
		return false, emit_map_op_from_temps(em, id, ts)
	case .String_Op:
		return false, emit_str_op_from_temps(em, id, ts)
	case .Bytes_Op:
		return false, emit_bytes_op_from_temps(em, id, ts)
	case .Ref_New:
		return false, c_str(em, "exp_ref_new(") && c_temp_name(em, ts[0]) && c_byte(em, ')')
	case .Ref_Get:
		return false, c_str(em, "exp_ref_get(") && c_temp_name(em, ts[0]) && c_byte(em, ')')
	case .Ref_Set:
		return false, c_str(em, "exp_ref_set(") && c_temp_name(em, ts[0]) && c_str(em, ", ") &&
			c_temp_name(em, ts[1]) && c_byte(em, ')')
	case .Range_New:
		inc := "true" if d.b != 0 else "false"
		return false, c_str(em, "exp_range_new(") && c_temp_name(em, ts[0]) && c_str(em, ".v.i, ") &&
			c_temp_name(em, ts[1]) && c_str(em, ".v.i, ") && c_str(em, inc) && c_byte(em, ')')
	case .Closure_New:
		return false, c_str(em, "exp_make_closure(exp_wrap_") && c_u64(em, u64(d.b)) &&
			c_str(em, ", ") && emit_val_array_arg(em, ts) && c_byte(em, ')')
	case .Handler_New:
		return false, c_str(em, "exp_handler_new(&exp_hdl_desc_") && c_u64(em, u64(d.b)) &&
			c_str(em, ", ") && emit_val_array_arg(em, ts) && c_byte(em, ')')
	case .Error_Wrap:
		return false, c_str(em, "exp_error_wrap(") && c_u64(em, u64(mod.types[d.a])) &&
			c_str(em, "u, ") && c_u64(em, u64(d.b)) && c_str(em, "u, ") &&
			c_temp_name(em, ts[0]) && c_str(em, ", true)")
	case .Error_Unwrap:
		return false, c_str(em, "exp_error_unwrap(") && c_temp_name(em, ts[0]) && c_byte(em, ')')
	case .Error_Match_Tag:
		return false, c_str(em, "exp_error_match_tag(") && c_temp_name(em, ts[0]) &&
			c_str(em, ", ") && c_u64(em, u64(d.b)) && c_str(em, "u)")
	case .Call_Extern:
		return true, emit_extern_from_temps(em, core_ir.Extern_Id(d.b), ts)
	case .Async_Prim:
		return false, c_str(em, "(exp_defect(\"unreachable\", \"async unsupported\"), exp_unit())")
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String, .Const_Bytes,
		.Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op, .String_Concat,
		.String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New, .Record_Get,
		.Record_Update, .Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get, .Variant_New,
		.Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_None, .Option_Some,
		.Option_Is_Some, .Option_Unwrap,
		.List_New, .List_Get, .List_Set, .List_Len, .List_Concat, .List_Slice, .List_Op,
		.Vector_Op, .Seq, .Let_Bind, .If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str,
		.Loop_While, .Loop_For_Range, .Loop_For_Each, .Loop_Infinite, .Break_Loop, .Continue_Loop,
		.Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally, .Drop_Affine, .Defect_Trap,
		.Call_Direct, .Call_Indirect, .Dict_Make, .Dict_Call, .Handle_Scope, .Perform_Service,
		.Perform_Fail, .Perform_Control, .Resume_Cont, .Print_Val, .Assert_Cond, .Assert_Eq:
		unreachable()
	}
	unreachable()
}

@(private = "file")
emit_map_new_expr :: proc(em: ^C_Emitter, ts: []u32) -> bool {
	if len(ts) == 0 {
		return c_str(em, "exp_map_new(NULL, 0)")
	}
	if !c_str(em, "exp_map_new((const ExpVal[]){") {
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
	return c_str(em, "}, ") && c_u64(em, u64(len(ts) / 2)) && c_byte(em, ')')
}

@(private = "file")
get_eval_child_info :: proc(
	mod: ^core_ir.Core_Module,
	id: base.Core_Id,
	idx: u32,
) -> (u32, base.Core_Id) {
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	switch op {
	case .Unary_Op:
		return 1, base.Core_Id(d.b)
	case .String_Format, .Show_Value, .Record_Restrict, .Tuple_Get, .Variant_Tag, .Option_Some,
		.Option_Is_Some, .Option_Unwrap, .List_Len, .Ref_New, .Ref_Get, .Error_Wrap,
		.Error_Unwrap, .Error_Match_Tag, .Print_Val:
		return 1, base.Core_Id(d.a)
	case .Eq_Value, .Compare_Value, .List_Get, .List_Concat, .Map_Get, .Ref_Set:
		return 2, base.Core_Id(d.a) if idx == 0 else base.Core_Id(d.b)
	case .Binary_Op, .Record_Extend, .Range_New, .Variant_Field_Set:
		return 2, base.Core_Id(mod.extra[d.a + idx]) if idx < 2 else base.INVALID_CORE
	case .Record_Get, .Variant_Field:
		return 1, base.Core_Id(mod.extra[d.a]) if idx < 1 else base.INVALID_CORE
	case .List_Set, .List_Slice, .Map_Set:
		return 3, base.Core_Id(mod.extra[d.a + idx]) if idx < 3 else base.INVALID_CORE
	case .String_Concat, .Record_New, .Tuple_New, .List_New:
		return d.b, base.Core_Id(mod.extra[d.a + idx]) if idx < d.b else base.INVALID_CORE
	case .Record_Update:
		cnt := 1 + d.b
		if idx == 0 {
			return cnt, base.Core_Id(mod.extra[d.a])
		}
		return cnt, base.Core_Id(mod.extra[d.a + 1 + (idx - 1) * 3 + 2]) if idx < cnt else
			base.INVALID_CORE
	case .Variant_New, .List_Op, .Vector_Op, .Map_Op, .String_Op, .Bytes_Op, .Call_Extern,
		.Handler_New, .Async_Prim:
		cnt := mod.extra[d.a]
		return cnt, base.Core_Id(mod.extra[d.a + 1 + idx]) if idx < cnt else base.INVALID_CORE
	case .Map_New:
		cnt := d.b * 2
		return cnt, base.Core_Id(mod.extra[d.a + 1 + idx]) if idx < cnt else base.INVALID_CORE
	case .Closure_New:
		cnt := mod.extra[d.a + 1]
		return cnt, base.Core_Id(mod.extra[d.a + 2 + idx]) if idx < cnt else base.INVALID_CORE
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Option_None, .Seq,
		.Let_Bind, .If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str, .Loop_While,
		.Loop_For_Range, .Loop_For_Each, .Loop_Infinite, .Break_Loop, .Continue_Loop,
		.Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally, .Drop_Affine, .Defect_Trap,
		.Call_Direct, .Call_Indirect, .Dict_Make, .Dict_Call, .Handle_Scope, .Perform_Service,
		.Perform_Fail, .Perform_Control, .Resume_Cont, .Assert_Cond, .Assert_Eq:
		unreachable()
	}
	unreachable()
}

@(private = "file")
step_eval_args_op :: proc(em: ^C_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	cnt, next_child := get_eval_child_info(em.mod, frame.node_id, frame.step)
	if frame.step == 0 {
		tb, ok := alloc_temp_slots(em, cnt)
		if !ok {
			return false
		}
		frame.temp_base = tb
		frame.temp_count = cnt
	}
	if frame.step < cnt {
		idx := frame.step
		frame.step += 1
		tid, ok := push_child_to_temp(em, top, next_child)
		if !ok {
			return false
		}
		em.temp_pool[frame.temp_base + idx] = tid
		return true
	}
	ts := em.temp_pool[frame.temp_base : frame.temp_base + frame.temp_count]
	em.temp_pool_len = frame.temp_base
	id := frame.node_id
	dest := frame.dest
	top^ -= 1
	res_t := next_temp(em)
	if !c_indent(em) || !c_str(em, "ExpVal ") || !c_temp_name(em, res_t) || !c_str(em, " = ") {
		return false
	}
	may_fail, ok := emit_simple_op_from_temps(em, id, ts)
	if !ok || !c_str(em, ";\n") {
		return false
	}
	if may_fail && !emit_fail_check(em) {
		return false
	}
	return emit_dest_temp(em, dest, res_t)
}

@(private = "file")
step_short_circuit_bin :: proc(em: ^C_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	d := em.mod.data[u32(frame.node_id)]
	is_and := core_ir.Core_Bin_Op(d.b) == .And_Bool
	if frame.step == 0 {
		frame.step = 1
		tid, ok := push_child_to_temp(em, top, base.Core_Id(em.mod.extra[d.a]))
		if !ok {
			return false
		}
		frame.aux_a = tid
		return true
	}
	if frame.step == 1 {
		frame.step = 2
		res_t := next_temp(em)
		frame.aux_b = res_t
		if !c_indent(em) || !c_str(em, "ExpVal ") || !c_temp_name(em, res_t) ||
			!c_str(em, " = exp_bool(") || !c_str(em, "false" if is_and else "true") ||
			!c_str(em, ");\n") || !c_indent(em) || !c_str(em, "if (") ||
			!c_str(em, "" if is_and else "!") || !c_temp_name(em, frame.aux_a) ||
			!c_str(em, ".v.b) {\n") {
			return false
		}
		em.indent += 1
		return stmt_push(
			em, top, base.Core_Id(em.mod.extra[d.a + 1]),
			Emit_Dest{kind = .Assign_Temp, temp_id = res_t},
		)
	}
	em.indent -= 1
	res_t := frame.aux_b
	dest := frame.dest
	top^ -= 1
	return c_indent(em) && c_str(em, "}\n") && emit_dest_temp(em, dest, res_t)
}

@(private = "file")
step_local_bind_set :: proc(em: ^C_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	d := em.mod.data[u32(frame.node_id)]
	if frame.step == 0 {
		frame.step = 1
		return stmt_push(
			em, top, base.Core_Id(d.b),
			Emit_Dest{kind = .Assign_Local, local_id = core_ir.Local_Id(d.a)},
		)
	}
	dest := frame.dest
	top^ -= 1
	return emit_dest_unit(em, dest)
}

@(private = "file")
step_seq :: proc(em: ^C_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	d := em.mod.data[u32(frame.node_id)]
	if d.b == 0 {
		dest := frame.dest
		top^ -= 1
		return emit_dest_unit(em, dest)
	}
	if frame.step + 1 < d.b {
		child := base.Core_Id(em.mod.extra[d.a + frame.step])
		frame.step += 1
		return stmt_push(em, top, child, Emit_Dest{kind = .Discard})
	}
	last := base.Core_Id(em.mod.extra[d.a + frame.step])
	dest := frame.dest
	top^ -= 1
	return stmt_push(em, top, last, dest)
}

@(private = "file")
step_if_branch :: proc(em: ^C_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	d := em.mod.data[u32(frame.node_id)]
	then_id := base.Core_Id(em.mod.extra[d.a + 1])
	else_id := base.Core_Id(em.mod.extra[d.a + 2])
	if frame.step == 0 {
		frame.step = 1
		tid, ok := push_child_to_temp(em, top, base.Core_Id(em.mod.extra[d.a]))
		if !ok {
			return false
		}
		frame.aux_a = tid
		return true
	}
	if frame.step == 1 {
		frame.step = 2
		if !c_indent(em) || !c_str(em, "if (") || !c_temp_name(em, frame.aux_a) ||
			!c_str(em, ".v.b) {\n") {
			return false
		}
		em.indent += 1
		return stmt_push(em, top, then_id, frame.dest)
	}
	if frame.step == 2 {
		em.indent -= 1
		if else_id == base.INVALID_CORE {
			dest := frame.dest
			top^ -= 1
			if dest.kind == .Discard {
				return c_indent(em) && c_str(em, "}\n")
			}
			if !c_indent(em) || !c_str(em, "} else {\n") {
				return false
			}
			em.indent += 1
			ok := emit_dest_unit(em, dest)
			em.indent -= 1
			return ok && c_indent(em) && c_str(em, "}\n")
		}
		frame.step = 3
		if !c_indent(em) || !c_str(em, "} else {\n") {
			return false
		}
		em.indent += 1
		return stmt_push(em, top, else_id, frame.dest)
	}
	em.indent -= 1
	top^ -= 1
	return c_indent(em) && c_str(em, "}\n")
}

@(private = "file")
step_switch_str :: proc(em: ^C_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	mod := em.mod
	d := mod.data[u32(frame.node_id)]
	def_id := base.Core_Id(mod.extra[d.a + 1])
	if frame.step == 0 {
		frame.step = 1
		tid, ok := push_child_to_temp(em, top, base.Core_Id(mod.extra[d.a]))
		if !ok {
			return false
		}
		frame.aux_a = tid
		return true
	}
	arm_idx := frame.step - 1
	if arm_idx > 0 {
		em.indent -= 1
		if !c_indent(em) || !c_str(em, "}") {
			return false
		}
	}
	if arm_idx < d.b {
		pos := d.a + 2 + arm_idx * 3
		raw := mod.str_pool[mod.extra[pos] : mod.extra[pos] + mod.extra[pos + 1]]
		body := base.Core_Id(mod.extra[pos + 2])
		frame.step += 1
		if arm_idx == 0 && !c_indent(em) {
			return false
		}
		if !c_str(em, " else if (" if arm_idx > 0 else "if (") ||
			!c_str(em, "exp_str_cmp_raw(exp_as_str(") || !c_temp_name(em, frame.aux_a) ||
			!c_str(em, "), (const ExpStr *)exp_str_lit(") || !c_cstr_lit(em, raw) ||
			!c_str(em, ", ") || !c_u64(em, u64(len(raw))) || !c_str(em, ").v.p) == 0) {\n") {
			return false
		}
		em.indent += 1
		return stmt_push(em, top, body, frame.dest)
	}
	if arm_idx == d.b {
		frame.step += 1
		if d.b > 0 {
			if !c_str(em, " else {\n") {
				return false
			}
			em.indent += 1
		}
		if def_id != base.INVALID_CORE {
			return stmt_push(em, top, def_id, frame.dest)
		}
		return c_indent(em) && c_str(em, "exp_defect(\"unreachable\", \"non-exhaustive switch\");\n")
	}
	top^ -= 1
	if d.b > 0 {
		return c_byte(em, '\n')
	}
	return true
}

@(private = "file")
step_switch_int_tag :: proc(em: ^C_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	mod := em.mod
	op := mod.ops[u32(frame.node_id)]
	d := mod.data[u32(frame.node_id)]
	def_id := base.Core_Id(mod.extra[d.a + 1])
	if frame.step == 0 {
		frame.step = 1
		tid, ok := push_child_to_temp(em, top, base.Core_Id(mod.extra[d.a]))
		if !ok {
			return false
		}
		frame.aux_a = tid
		return true
	}
	if frame.step == 1 {
		if !c_indent(em) || !c_str(em, "switch (") {
			return false
		}
		if op == .Switch_Tag {
			if !c_str(em, "exp_switch_tag(") || !c_temp_name(em, frame.aux_a) || !c_str(em, ")) {\n") {
				return false
			}
		} else if !c_temp_name(em, frame.aux_a) || !c_str(em, ".v.i) {\n") {
			return false
		}
		em.indent += 1
	} else {
		if !c_indent(em) || !c_str(em, "break;\n") {
			return false
		}
		em.indent -= 1
		if !c_indent(em) || !c_str(em, "}\n") {
			return false
		}
	}
	arm_idx := frame.step - 1
	if arm_idx < d.b {
		pos := d.a + 2 + arm_idx * 2
		frame.step += 1
		if !c_indent(em) || !c_str(em, "case ") {
			return false
		}
		if op == .Switch_Tag {
			if !c_u64(em, u64(mod.extra[pos])) || !c_str(em, "u: {\n") {
				return false
			}
		} else if !c_i64_lit(em, mod.int_pool[mod.extra[pos]]) || !c_str(em, ": {\n") {
			return false
		}
		em.indent += 1
		return stmt_push(em, top, base.Core_Id(mod.extra[pos + 1]), frame.dest)
	}
	if arm_idx == d.b {
		frame.step += 1
		if !c_indent(em) || !c_str(em, "default: {\n") {
			return false
		}
		em.indent += 1
		if def_id != base.INVALID_CORE {
			return stmt_push(em, top, def_id, frame.dest)
		}
		return c_indent(em) && c_str(em, "exp_defect(\"unreachable\", \"non-exhaustive switch\");\n")
	}
	em.indent -= 1
	top^ -= 1
	return c_indent(em) && c_str(em, "}\n")
}

@(private = "file")
step_loop_while :: proc(em: ^C_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	d := em.mod.data[u32(frame.node_id)]
	if frame.step == 0 {
		lid := next_scope_id(em)
		res_t := next_temp(em)
		frame.aux_a = lid
		frame.aux_b = res_t
		frame.step = 1
		if frame.dest.kind != .Discard {
			if !c_indent(em) || !c_str(em, "ExpVal ") || !c_temp_name(em, res_t) ||
				!c_str(em, " = exp_unit();\n") {
				return false
			}
		}
		if !c_indent(em) || !c_str(em, "{\n") {
			return false
		}
		em.indent += 1
		if !c_indent(em) || !c_str(em, "for (;;) {\n") {
			return false
		}
		em.indent += 1
		ct, ok := push_child_to_temp(em, top, base.Core_Id(d.a))
		if !ok {
			return false
		}
		frame.aux_c = ct
		return true
	}
	if frame.step == 1 {
		frame.step = 2
		if !c_indent(em) || !c_str(em, "if (!") || !c_temp_name(em, frame.aux_c) ||
			!c_str(em, ".v.b) break;\n") {
			return false
		}
		if !scope_push(em, Scope_Entry{
			kind = .Loop, id = frame.aux_a,
			has_res = frame.dest.kind != .Discard, res_temp = frame.aux_b,
		}) {
			return false
		}
		return stmt_push(em, top, base.Core_Id(d.b), Emit_Dest{kind = .Discard})
	}
	em.scope_len -= 1
	lid := frame.aux_a
	res_t := frame.aux_b
	dest := frame.dest
	top^ -= 1
	if !c_str(em, "_loop_cont_") || !c_u64(em, u64(lid)) || !c_str(em, ": ;\n") {
		return false
	}
	em.indent -= 1
	if !c_indent(em) || !c_str(em, "}\n") || !c_str(em, "_loop_brk_") || !c_u64(em, u64(lid)) ||
		!c_str(em, ": ;\n") {
		return false
	}
	em.indent -= 1
	return c_indent(em) && c_str(em, "}\n") && emit_dest_temp(em, dest, res_t)
}

@(private = "file")
step_loop_infinite :: proc(em: ^C_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	d := em.mod.data[u32(frame.node_id)]
	if frame.step == 0 {
		lid := next_scope_id(em)
		res_t := next_temp(em)
		frame.aux_a = lid
		frame.aux_b = res_t
		frame.step = 1
		if frame.dest.kind != .Discard {
			if !c_indent(em) || !c_str(em, "ExpVal ") || !c_temp_name(em, res_t) ||
				!c_str(em, " = exp_unit();\n") {
				return false
			}
		}
		if !c_indent(em) || !c_str(em, "{\n") {
			return false
		}
		em.indent += 1
		if !c_indent(em) || !c_str(em, "for (;;) {\n") {
			return false
		}
		em.indent += 1
		if !scope_push(em, Scope_Entry{
			kind = .Loop, id = lid,
			has_res = frame.dest.kind != .Discard, res_temp = res_t,
		}) {
			return false
		}
		return stmt_push(em, top, base.Core_Id(d.a), Emit_Dest{kind = .Discard})
	}
	em.scope_len -= 1
	lid := frame.aux_a
	res_t := frame.aux_b
	dest := frame.dest
	top^ -= 1
	if !c_str(em, "_loop_cont_") || !c_u64(em, u64(lid)) || !c_str(em, ": ;\n") {
		return false
	}
	em.indent -= 1
	if !c_indent(em) || !c_str(em, "}\n") || !c_str(em, "_loop_brk_") || !c_u64(em, u64(lid)) ||
		!c_str(em, ": ;\n") {
		return false
	}
	em.indent -= 1
	return c_indent(em) && c_str(em, "}\n") && emit_dest_temp(em, dest, res_t)
}

@(private = "file")
emit_for_range_header :: proc(
	em: ^C_Emitter,
	lid: u32,
	st: u32,
	et: u32,
	inc: bool,
	iter_loc: core_ir.Local_Id,
) -> bool {
	cmp_done := ">" if inc else ">="
	if !c_indent(em) || !c_str(em, "{\n") {
		return false
	}
	em.indent += 1
	if !c_indent(em) || !c_str(em, "int64_t _rs_") || !c_u64(em, u64(lid)) || !c_str(em, " = ") ||
		!c_temp_name(em, st) || !c_str(em, ".v.i; int64_t _re_") || !c_u64(em, u64(lid)) ||
		!c_str(em, " = ") || !c_temp_name(em, et) || !c_str(em, ".v.i;\n") || !c_indent(em) ||
		!c_str(em, "bool _rd_") || !c_u64(em, u64(lid)) || !c_str(em, " = (_rs_") ||
		!c_u64(em, u64(lid)) || !c_byte(em, ' ') || !c_str(em, cmp_done) ||
		!c_str(em, " _re_") || !c_u64(em, u64(lid)) || !c_str(em, ");\n") || !c_indent(em) ||
		!c_str(em, "while (!_rd_") || !c_u64(em, u64(lid)) || !c_str(em, ") {\n") {
		return false
	}
	em.indent += 1
	return c_indent(em) && c_local_ref(em, iter_loc) && c_str(em, " = exp_int(_rs_") &&
		c_u64(em, u64(lid)) && c_str(em, ");\n")
}

@(private = "file")
step_loop_for_range :: proc(em: ^C_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	mod := em.mod
	d := mod.data[u32(frame.node_id)]
	inc := d.b != 0
	if frame.step == 0 {
		frame.step = 1
		st, ok := push_child_to_temp(em, top, base.Core_Id(mod.extra[d.a + 1]))
		if !ok {
			return false
		}
		frame.aux_b = st
		return true
	}
	if frame.step == 1 {
		frame.step = 2
		et, ok := push_child_to_temp(em, top, base.Core_Id(mod.extra[d.a + 2]))
		if !ok {
			return false
		}
		frame.aux_c = et
		return true
	}
	if frame.step == 2 {
		lid := next_scope_id(em)
		res_t := next_temp(em)
		st := frame.aux_b
		et := frame.aux_c
		frame.aux_a = lid
		frame.aux_b = res_t
		frame.step = 3
		if frame.dest.kind != .Discard {
			if !c_indent(em) || !c_str(em, "ExpVal ") || !c_temp_name(em, res_t) ||
				!c_str(em, " = exp_unit();\n") {
				return false
			}
		}
		iter_loc := core_ir.Local_Id(mod.extra[d.a])
		if !emit_for_range_header(em, lid, st, et, inc, iter_loc) || !scope_push(em, Scope_Entry{
			kind = .Loop, id = lid,
			has_res = frame.dest.kind != .Discard, res_temp = res_t,
		}) {
			return false
		}
		return stmt_push(em, top, base.Core_Id(mod.extra[d.a + 3]), Emit_Dest{kind = .Discard})
	}
	em.scope_len -= 1
	lid := frame.aux_a
	res_t := frame.aux_b
	dest := frame.dest
	top^ -= 1
	if !c_str(em, "_loop_cont_") || !c_u64(em, u64(lid)) || !c_str(em, ": ;\n") || !c_indent(em) ||
		!c_str(em, "if (_rs_") || !c_u64(em, u64(lid)) || !c_str(em, "" if inc else " + 1") ||
		!c_str(em, " >= _re_") || !c_u64(em, u64(lid)) || !c_str(em, ") _rd_") ||
		!c_u64(em, u64(lid)) || !c_str(em, " = true; else _rs_") || !c_u64(em, u64(lid)) ||
		!c_str(em, " += 1;\n") {
		return false
	}
	em.indent -= 1
	if !c_indent(em) || !c_str(em, "}\n") || !c_str(em, "_loop_brk_") || !c_u64(em, u64(lid)) ||
		!c_str(em, ": ;\n") {
		return false
	}
	em.indent -= 1
	return c_indent(em) && c_str(em, "}\n") && emit_dest_temp(em, dest, res_t)
}

@(private = "file")
step_loop_for_each :: proc(em: ^C_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	mod := em.mod
	d := mod.data[u32(frame.node_id)]
	if frame.step == 0 {
		frame.step = 1
		ct, ok := push_child_to_temp(em, top, base.Core_Id(mod.extra[d.a + 1]))
		if !ok {
			return false
		}
		frame.aux_c = ct
		return true
	}
	if frame.step == 1 {
		lid := next_scope_id(em)
		res_t := next_temp(em)
		ct := frame.aux_c
		frame.aux_a = lid
		frame.aux_b = res_t
		frame.step = 2
		if frame.dest.kind != .Discard {
			if !c_indent(em) || !c_str(em, "ExpVal ") || !c_temp_name(em, res_t) ||
				!c_str(em, " = exp_unit();\n") {
				return false
			}
		}
		if !c_indent(em) || !c_str(em, "{\n") {
			return false
		}
		em.indent += 1
		if !c_indent(em) || !c_str(em, "ExpIter _it_") || !c_u64(em, u64(lid)) ||
			!c_str(em, " = exp_iter_init(") || !c_temp_name(em, ct) ||
			!c_str(em, "); ExpVal _iv_") || !c_u64(em, u64(lid)) || !c_str(em, ";\n") ||
			!c_indent(em) || !c_str(em, "while (exp_iter_next(&_it_") || !c_u64(em, u64(lid)) ||
			!c_str(em, ", &_iv_") || !c_u64(em, u64(lid)) || !c_str(em, ")) {\n") {
			return false
		}
		em.indent += 1
		iter_loc := core_ir.Local_Id(mod.extra[d.a])
		if !c_indent(em) || !c_local_ref(em, iter_loc) || !c_str(em, " = _iv_") ||
			!c_u64(em, u64(lid)) || !c_str(em, ";\n") {
			return false
		}
		if !scope_push(em, Scope_Entry{
			kind = .Loop, id = lid,
			has_res = frame.dest.kind != .Discard, res_temp = res_t,
		}) {
			return false
		}
		return stmt_push(em, top, base.Core_Id(mod.extra[d.a + 2]), Emit_Dest{kind = .Discard})
	}
	em.scope_len -= 1
	lid := frame.aux_a
	res_t := frame.aux_b
	dest := frame.dest
	top^ -= 1
	if !c_str(em, "_loop_cont_") || !c_u64(em, u64(lid)) || !c_str(em, ": ;\n") {
		return false
	}
	em.indent -= 1
	if !c_indent(em) || !c_str(em, "}\n") || !c_str(em, "_loop_brk_") || !c_u64(em, u64(lid)) ||
		!c_str(em, ": ;\n") {
		return false
	}
	em.indent -= 1
	return c_indent(em) && c_str(em, "}\n") && emit_dest_temp(em, dest, res_t)
}

@(private = "file")
emit_jump_to_target :: proc(
	em: ^C_Emitter,
	uw_kind: u32,
	target_idx: int,
	has_val: bool,
	val_tid: u32,
) -> bool {
	target := em.scope_stack[target_idx]
	for i := int(em.scope_len) - 1; i > target_idx; i -= 1 {
		if em.scope_stack[i].kind == .Try_Finally {
			if !c_indent(em) || !c_str(em, "_uw->k = ") || !c_u64(em, u64(uw_kind)) ||
				!c_str(em, "; _uw->t = ") || !c_u64(em, u64(target.id)) || !c_str(em, "u; ") {
				return false
			}
			if has_val {
				if !c_str(em, "_uw->v = ") || !c_temp_name(em, val_tid) || !c_str(em, "; ") {
					return false
				}
			} else if !c_str(em, "_uw->v = exp_unit(); ") {
				return false
			}
			return emit_pop_abort_range(em, i, int(em.scope_len)) &&
				c_str(em, "goto _tf_") && c_u64(em, u64(em.scope_stack[i].id)) && c_str(em, ";\n")
		}
	}
	if !c_indent(em) {
		return false
	}
	if uw_kind != 3 && target.has_res {
		if !c_temp_name(em, target.res_temp) || !c_str(em, " = ") {
			return false
		}
		if has_val {
			if !c_temp_name(em, val_tid) {
				return false
			}
		} else if !c_str(em, "exp_unit()") {
			return false
		}
		if !c_str(em, "; ") {
			return false
		}
	}
	if !emit_pop_abort_range(em, target_idx, int(em.scope_len)) {
		return false
	}
	lbl := "_loop_brk_" if uw_kind == 2 else ("_loop_cont_" if uw_kind == 3 else "_lbl_")
	return c_str(em, "goto ") && c_str(em, lbl) && c_u64(em, u64(target.id)) && c_str(em, ";\n")
}

@(private = "file")
step_labeled_block :: proc(em: ^C_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	d := em.mod.data[u32(frame.node_id)]
	if frame.step == 0 {
		sid := next_scope_id(em)
		res_t := next_temp(em)
		frame.aux_a = sid
		frame.aux_b = res_t
		frame.step = 1
		if frame.dest.kind != .Discard {
			if !c_indent(em) || !c_str(em, "ExpVal ") || !c_temp_name(em, res_t) ||
				!c_str(em, " = exp_unit();\n") {
				return false
			}
		}
		if !c_indent(em) || !c_str(em, "{\n") {
			return false
		}
		em.indent += 1
		if !scope_push(em, Scope_Entry{
			kind = .Labeled_Block, id = sid, label_id = core_ir.Label_Id(d.a),
			has_res = frame.dest.kind != .Discard, res_temp = res_t,
		}) {
			return false
		}
		bdest := Emit_Dest{kind = .Discard} if frame.dest.kind == .Discard else
			Emit_Dest{kind = .Assign_Temp, temp_id = res_t}
		return stmt_push(em, top, base.Core_Id(d.b), bdest)
	}
	em.scope_len -= 1
	sid := frame.aux_a
	res_t := frame.aux_b
	dest := frame.dest
	top^ -= 1
	if !c_str(em, "_lbl_") || !c_u64(em, u64(sid)) || !c_str(em, ": ;\n") {
		return false
	}
	em.indent -= 1
	return c_indent(em) && c_str(em, "}\n") && emit_dest_temp(em, dest, res_t)
}

@(private = "file")
step_jumps_and_labeled :: proc(em: ^C_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	op := em.mod.ops[u32(frame.node_id)]
	d := em.mod.data[u32(frame.node_id)]
	if op == .Labeled_Block {
		return step_labeled_block(em, frame, top)
	}
	if op == .Continue_Loop {
		top^ -= 1
		for i := int(em.scope_len) - 1; i >= 0; i -= 1 {
			if em.scope_stack[i].kind == .Loop {
				return emit_jump_to_target(em, 3, i, false, 0)
			}
		}
		return true
	}
	if op == .Break_Loop {
		val_id := base.Core_Id(d.a)
		if frame.step == 0 && val_id != base.INVALID_CORE {
			frame.step = 1
			tid, ok := push_child_to_temp(em, top, val_id)
			if !ok {
				return false
			}
			frame.aux_a = tid
			return true
		}
		tid := frame.aux_a
		top^ -= 1
		for i := int(em.scope_len) - 1; i >= 0; i -= 1 {
			if em.scope_stack[i].kind == .Loop {
				return emit_jump_to_target(em, 2, i, val_id != base.INVALID_CORE, tid)
			}
		}
		return true
	}
	if op == .Return_Val {
		if frame.step == 0 {
			frame.step = 1
			tid, ok := push_child_to_temp(em, top, base.Core_Id(d.a))
			if !ok {
				return false
			}
			frame.aux_a = tid
			return true
		}
		tid := frame.aux_a
		top^ -= 1
		return emit_return_expr_or_temp(em, true, tid)
	}
	val_id := base.Core_Id(d.b)
	if frame.step == 0 && val_id != base.INVALID_CORE {
		frame.step = 1
		tid, ok := push_child_to_temp(em, top, val_id)
		if !ok {
			return false
		}
		frame.aux_a = tid
		return true
	}
	tid := frame.aux_a
	lbl := core_ir.Label_Id(d.a)
	top^ -= 1
	for i := int(em.scope_len) - 1; i >= 0; i -= 1 {
		if em.scope_stack[i].kind == .Labeled_Block && em.scope_stack[i].label_id == lbl {
			return emit_jump_to_target(em, 4, i, val_id != base.INVALID_CORE, tid)
		}
	}
	return true
}

@(private = "file")
emit_tf_save_state :: proc(em: ^C_Emitter, tf_id: u32) -> bool {
	id_u := u64(tf_id)
	return c_str(em, "_tf_") && c_u64(em, id_u) && c_str(em, ": ;\n") &&
		c_indent(em) && c_str(em, "exp_jmp_top = _jf_") && c_u64(em, id_u) &&
		c_str(em, ".prev;\n") &&
		c_indent(em) && c_str(em, "ExpTfSave *volatile _sf_") && c_u64(em, id_u) &&
		c_str(em, " = exp_tf_save(_uw, _jmp_") && c_u64(em, id_u) && c_str(em, ");\n")
}

@(private = "file")
emit_tf_restore_state :: proc(em: ^C_Emitter, tf_id: u32) -> bool {
	id_u := u64(tf_id)
	if !c_indent(em) || !c_str(em, "if (_jmp_") || !c_u64(em, id_u) ||
		!c_str(em, ") { exp_tf_restore_jmp(_sf_") || !c_u64(em, id_u) || !c_str(em, "); }\n") {
		return false
	}
	if !c_indent(em) || !c_str(em, "if (_sf_") || !c_u64(em, id_u) ||
		!c_str(em, "->sfa) { exp_tf_restore_fail(_sf_") || !c_u64(em, id_u) || !c_str(em, "); ") ||
		!emit_fail_propagate_from(em, em.scope_len) || !c_str(em, " }\n") {
		return false
	}
	if !c_indent(em) || !c_str(em, "if (_sf_") || !c_u64(em, id_u) || !c_str(em, "->uw.k != 0) {\n") {
		return false
	}
	em.indent += 1
	if !c_indent(em) || !c_str(em, "*_uw = _sf_") || !c_u64(em, id_u) ||
		!c_str(em, "->uw; free(_sf_") || !c_u64(em, id_u) || !c_str(em, ");\n") ||
		!emit_tf_dispatch_uw(em) {
		return false
	}
	em.indent -= 1
	return c_indent(em) && c_str(em, "} else { free(_sf_") && c_u64(em, id_u) && c_str(em, "); }\n")
}

@(private = "file")
step_try_finally :: proc(em: ^C_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	d := em.mod.data[u32(frame.node_id)]
	if frame.step == 0 {
		tf_id := next_scope_id(em)
		res_t := next_temp(em)
		frame.aux_a = tf_id
		frame.aux_b = res_t
		frame.step = 1
		if frame.dest.kind != .Discard {
			if !c_indent(em) || !c_str(em, "ExpVal ") || !c_temp_name(em, res_t) ||
				!c_str(em, " = exp_unit();\n") {
				return false
			}
		}
		if !c_indent(em) || !c_str(em, "{\n") {
			return false
		}
		em.indent += 1
		id_u := u64(tf_id)
		if !c_indent(em) || !c_str(em, "ExpJmpFrame _jf_") || !c_u64(em, id_u) ||
			!c_str(em, "; volatile bool _jmp_") || !c_u64(em, id_u) || !c_str(em, " = false;\n") ||
			!c_indent(em) || !c_str(em, "_jf_") || !c_u64(em, id_u) ||
			!c_str(em, ".prev = exp_jmp_top; _jf_") || !c_u64(em, id_u) ||
			!c_str(em, ".is_try_finally = true; _jf_") || !c_u64(em, id_u) ||
			!c_str(em, ".installed = NULL; _jf_") || !c_u64(em, id_u) ||
			!c_str(em, ".ninstalled = 0; exp_jmp_top = &_jf_") || !c_u64(em, id_u) ||
			!c_str(em, ";\n") || !c_indent(em) || !c_str(em, "if (setjmp(_jf_") ||
			!c_u64(em, id_u) || !c_str(em, ".env) == 0) {\n") {
			return false
		}
		em.indent += 1
		if !scope_push(em, Scope_Entry{kind = .Try_Finally, id = tf_id}) {
			return false
		}
		bdest := Emit_Dest{kind = .Discard} if frame.dest.kind == .Discard else
			Emit_Dest{kind = .Assign_Temp, temp_id = res_t}
		return stmt_push(em, top, base.Core_Id(d.a), bdest)
	}
	if frame.step == 1 {
		em.scope_len -= 1
		em.indent -= 1
		frame.step = 2
		id_u := u64(frame.aux_a)
		if !c_indent(em) || !c_str(em, "} else { _jmp_") || !c_u64(em, id_u) ||
			!c_str(em, " = true; }\n") || !emit_tf_save_state(em, frame.aux_a) {
			return false
		}
		return stmt_push(em, top, base.Core_Id(d.b), Emit_Dest{kind = .Discard})
	}
	tf_id := frame.aux_a
	res_t := frame.aux_b
	dest := frame.dest
	top^ -= 1
	if !emit_tf_restore_state(em, tf_id) {
		return false
	}
	em.indent -= 1
	return c_indent(em) && c_str(em, "}\n") && emit_dest_temp(em, dest, res_t)
}

@(private = "file")
step_drop_affine :: proc(em: ^C_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	mod := em.mod
	d := mod.data[u32(frame.node_id)]
	dest := frame.dest
	top^ -= 1
	close_fn := base.Func_Id(d.b)
	if close_fn != base.INVALID_FUNC {
		tgt := core_ir.Local_Id(mod.extra[d.a])
		grd := core_ir.Local_Id(mod.extra[d.a + 1])
		if grd != core_ir.INVALID_LOCAL {
			if !c_indent(em) || !c_str(em, "if (") || !c_local_ref(em, grd) ||
				!c_str(em, ".tag != VAL_BOOL || ") || !c_local_ref(em, grd) ||
				!c_str(em, ".v.b) {\n") {
				return false
			}
			em.indent += 1
		}
		if !c_indent(em) || !c_str(em, "(void)exp_fn_") || !c_u64(em, u64(close_fn)) ||
			!c_byte(em, '(') || !c_local_ref(em, tgt) || !c_str(em, ");\n") ||
			!emit_fail_check(em) {
			return false
		}
		if grd != core_ir.INVALID_LOCAL {
			em.indent -= 1
			if !c_indent(em) || !c_str(em, "}\n") {
				return false
			}
		}
	}
	return emit_dest_unit(em, dest)
}

@(private = "file")
step_assert_and_trap :: proc(em: ^C_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	mod := em.mod
	op := mod.ops[u32(frame.node_id)]
	d := mod.data[u32(frame.node_id)]
	if op == .Defect_Trap {
		msg_id := base.Core_Id(d.b)
		if frame.step == 0 && msg_id != base.INVALID_CORE {
			frame.step = 1
			tid, ok := push_child_to_temp(em, top, msg_id)
			if !ok {
				return false
			}
			frame.aux_a = tid
			return true
		}
		kname := core_ir.get_defect_kind_name(core_ir.Defect_Kind(d.a))
		top^ -= 1
		if !c_indent(em) || !c_str(em, "exp_defect(") ||
			!c_cstr_lit(em, transmute([]u8)kname) || !c_str(em, ", ") {
			return false
		}
		if msg_id != base.INVALID_CORE {
			if !c_temp_name(em, frame.aux_a) || !c_str(em, ".tag == VAL_STR ? ((ExpStr *)") ||
				!c_temp_name(em, frame.aux_a) || !c_str(em, ".v.p)->data : ") ||
				!c_cstr_lit(em, transmute([]u8)kname) {
				return false
			}
		} else if !c_cstr_lit(em, transmute([]u8)kname) {
			return false
		}
		return c_str(em, ");\n")
	}
	if op == .Assert_Cond {
		return step_assert_cond(em, frame, top)
	}
	return step_assert_eq(em, frame, top)
}

@(private = "file")
step_assert_cond :: proc(em: ^C_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	d := em.mod.data[u32(frame.node_id)]
	msg_id := base.Core_Id(d.b)
	if frame.step == 0 {
		frame.step = 1
		ct, ok := push_child_to_temp(em, top, base.Core_Id(d.a))
		if !ok {
			return false
		}
		frame.aux_a = ct
		return true
	}
	if frame.step == 1 {
		if !c_indent(em) || !c_str(em, "if (!") || !c_temp_name(em, frame.aux_a) ||
			!c_str(em, ".v.b) {\n") {
			return false
		}
		em.indent += 1
		if msg_id != base.INVALID_CORE {
			frame.step = 2
			mt, ok := push_child_to_temp(em, top, msg_id)
			if !ok {
				return false
			}
			frame.aux_b = mt
			return true
		}
		if !c_indent(em) || !c_str(em, "exp_defect(\"assert_fail\", \"assertion failed\");\n") {
			return false
		}
		em.indent -= 1
		dest := frame.dest
		top^ -= 1
		return c_indent(em) && c_str(em, "}\n") && emit_dest_unit(em, dest)
	}
	mt := frame.aux_b
	dest := frame.dest
	top^ -= 1
	if !c_indent(em) || !c_str(em, "exp_defect(\"assert_fail\", ") || !c_temp_name(em, mt) ||
		!c_str(em, ".tag == VAL_STR ? ((ExpStr *)") || !c_temp_name(em, mt) ||
		!c_str(em, ".v.p)->data : \"assertion failed\");\n") {
		return false
	}
	em.indent -= 1
	return c_indent(em) && c_str(em, "}\n") && emit_dest_unit(em, dest)
}

@(private = "file")
step_assert_eq :: proc(em: ^C_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	mod := em.mod
	d := mod.data[u32(frame.node_id)]
	msg_id := base.Core_Id(mod.extra[d.a + 2])
	if frame.step == 0 {
		frame.step = 1
		t0, ok := push_child_to_temp(em, top, base.Core_Id(mod.extra[d.a]))
		if !ok {
			return false
		}
		frame.aux_a = t0
		return true
	}
	if frame.step == 1 {
		frame.step = 2
		t1, ok := push_child_to_temp(em, top, base.Core_Id(mod.extra[d.a + 1]))
		if !ok {
			return false
		}
		frame.aux_b = t1
		return true
	}
	if frame.step == 2 {
		if !c_indent(em) || !c_str(em, "if (!exp_val_eq(") || !c_temp_name(em, frame.aux_a) ||
			!c_str(em, ", ") || !c_temp_name(em, frame.aux_b) || !c_str(em, ")) {\n") {
			return false
		}
		em.indent += 1
		if msg_id != base.INVALID_CORE {
			frame.step = 3
			mt, ok := push_child_to_temp(em, top, msg_id)
			if !ok {
				return false
			}
			frame.aux_c = mt
			return true
		}
		if !c_indent(em) || !c_str(em, "exp_defect(\"assert_eq_fail\", \"assertEq failed\");\n") {
			return false
		}
		em.indent -= 1
		dest := frame.dest
		top^ -= 1
		return c_indent(em) && c_str(em, "}\n") && emit_dest_unit(em, dest)
	}
	mt := frame.aux_c
	dest := frame.dest
	top^ -= 1
	if !c_indent(em) || !c_str(em, "exp_defect(\"assert_eq_fail\", ") || !c_temp_name(em, mt) ||
		!c_str(em, ".tag == VAL_STR ? ((ExpStr *)") || !c_temp_name(em, mt) ||
		!c_str(em, ".v.p)->data : \"assertEq failed\");\n") {
		return false
	}
	em.indent -= 1
	return c_indent(em) && c_str(em, "}\n") && emit_dest_unit(em, dest)
}

@(private = "file")
emit_self_tco_jump :: proc(
	em: ^C_Emitter,
	arg_cnt: u32,
	cap_cnt: u32,
	ts: []u32,
) -> bool {
	p_off := em.cur_fn.params_start - em.cur_fn.locals_start
	for i := u32(0); i < u32(em.cur_fn.params_len) && i < arg_cnt; i += 1 {
		loc := core_ir.Local_Id(em.cur_fn.locals_start + p_off + i)
		if !c_indent(em) || !c_local_ref(em, loc) || !c_str(em, " = ") ||
			!c_temp_name(em, ts[i]) || !c_str(em, ";\n") {
			return false
		}
	}
	c_off := em.cur_fn.cap_params_start - em.cur_fn.locals_start
	for i := u32(0); i < u32(em.cur_fn.cap_params_len) && i < cap_cnt; i += 1 {
		loc := core_ir.Local_Id(em.cur_fn.locals_start + c_off + i)
		if !c_indent(em) || !c_local_ref(em, loc) || !c_str(em, " = ") ||
			!c_temp_name(em, ts[arg_cnt + i]) || !c_str(em, ";\n") {
			return false
		}
	}
	return c_indent(em) && c_str(em, "goto _tco_entry;\n")
}

@(private = "file")
emit_direct_arg_list :: proc(
	em: ^C_Emitter,
	callee: core_ir.Core_Func,
	arg_cnt: u32,
	cap_cnt: u32,
	ts: []u32,
) -> bool {
	exp_p := u32(callee.params_len)
	exp_k := u32(callee.cap_params_len)
	for i := u32(0); i < exp_p; i += 1 {
		if i > 0 && !c_str(em, ", ") {
			return false
		}
		if i < arg_cnt {
			if !c_temp_name(em, ts[i]) {
				return false
			}
		} else if !c_str(em, "exp_unit()") {
			return false
		}
	}
	for i := u32(0); i < exp_k; i += 1 {
		if (exp_p > 0 || i > 0) && !c_str(em, ", ") {
			return false
		}
		if i < cap_cnt {
			if !c_temp_name(em, ts[arg_cnt + i]) {
				return false
			}
		} else if !c_str(em, "exp_unit()") {
			return false
		}
	}
	return true
}

@(private = "file")
emit_call_direct_finish :: proc(
	em: ^C_Emitter,
	id: base.Core_Id,
	dest: Emit_Dest,
	ts: []u32,
) -> bool {
	mod := em.mod
	d := mod.data[u32(id)]
	arg_cnt := mod.extra[d.a]
	cap_cnt := mod.extra[d.a + 1]
	callee := mod.funcs[d.b]
	if .Is_Extern in callee.flags {
		res_t := next_temp(em)
		return c_indent(em) && c_str(em, "ExpVal ") && c_temp_name(em, res_t) &&
			c_str(em, " = ") &&
			emit_extern_from_temps(em, core_ir.Extern_Id(callee.extern_idx), ts[:arg_cnt]) &&
			c_str(em, ";\n") && emit_fail_check(em) && emit_dest_temp(em, dest, res_t)
	}
	is_tail := .Is_Tail_Call in mod.flags[u32(id)]
	no_uw := !has_active_unwind_scope(em)
	if is_tail && em.has_cur_fn && em.cur_self_tco && callee.id == em.cur_fn.id &&
		dest.kind == .Return && no_uw {
		return emit_self_tco_jump(em, arg_cnt, cap_cnt, ts)
	}
	may_fail := callee.abi_mode != .Pure || .May_Touch_Sync_Fail in callee.flags ||
		callee.effect_flags != {}
	pure_tail := is_tail && dest.kind == .Return && no_uw && !may_fail
	res_t: u32 = 0
	if pure_tail {
		if !c_indent(em) || !c_str(em, "return exp_fn_") || !c_u64(em, u64(d.b)) ||
			!c_byte(em, '(') {
			return false
		}
	} else {
		res_t = next_temp(em)
		if !c_indent(em) || !c_str(em, "ExpVal ") || !c_temp_name(em, res_t) ||
			!c_str(em, " = exp_fn_") || !c_u64(em, u64(d.b)) || !c_byte(em, '(') {
			return false
		}
	}
	if !emit_direct_arg_list(em, callee, arg_cnt, cap_cnt, ts) || !c_str(em, ");\n") {
		return false
	}
	if pure_tail {
		return true
	}
	return (!may_fail || emit_fail_check(em)) && emit_dest_temp(em, dest, res_t)
}

@(private = "file")
emit_indirect_or_perform_finish :: proc(
	em: ^C_Emitter,
	op: core_ir.Core_Op,
	d: core_ir.Core_Node_Data,
	dest: Emit_Dest,
	ts: []u32,
) -> bool {
	res_t := next_temp(em)
	if !c_indent(em) || !c_str(em, "ExpVal ") || !c_temp_name(em, res_t) || !c_str(em, " = ") {
		return false
	}
	if op == .Call_Indirect {
		arg_cnt := d.b
		if !c_str(em, "exp_call_closure(") || !c_temp_name(em, ts[0]) || !c_str(em, ", ") ||
			!emit_val_array_arg(em, ts[1 : 1 + arg_cnt]) || !c_str(em, ", ") ||
			!emit_val_array_arg(em, ts[1 + arg_cnt:]) || !c_str(em, ");\n") {
			return false
		}
	} else if op == .Dict_Call {
		if !c_str(em, "exp_dict_call(") || !c_temp_name(em, ts[0]) || !c_str(em, ", ") ||
			!c_u64(em, u64(d.b)) || !c_str(em, ", ") || !emit_val_array_arg(em, ts[1:]) ||
			!c_str(em, ");\n") {
			return false
		}
	} else {
		fn_s := "exp_perform_service(" if op == .Perform_Service else "exp_perform_control("
		cap_loc := core_ir.Local_Id(em.mod.extra[d.a])
		if !c_str(em, fn_s) || !c_local_ref(em, cap_loc) || !c_str(em, ", ") ||
			!c_u64(em, u64(d.b)) || !c_str(em, "u, ") || !emit_val_array_arg(em, ts) ||
			!c_str(em, ");\n") {
			return false
		}
	}
	return emit_fail_check(em) && emit_dest_temp(em, dest, res_t)
}

@(private = "file")
step_call_and_perform :: proc(em: ^C_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	mod := em.mod
	op := mod.ops[u32(frame.node_id)]
	d := mod.data[u32(frame.node_id)]
	total := mod.extra[d.a + 1]
	if op == .Call_Direct {
		total = mod.extra[d.a] + mod.extra[d.a + 1]
	} else if op == .Call_Indirect {
		total = 1 + d.b + mod.extra[d.a + 1]
	} else if op == .Dict_Call {
		total = 1 + mod.extra[d.a + 1]
	}
	if frame.step == 0 {
		tb, ok := alloc_temp_slots(em, total)
		if !ok {
			return false
		}
		frame.temp_base = tb
		frame.temp_count = total
	}
	if frame.step < total {
		idx := frame.step
		frame.step += 1
		child: base.Core_Id
		if (op == .Call_Indirect || op == .Dict_Call) && idx == 0 {
			child = base.Core_Id(mod.extra[d.a])
		} else if op == .Call_Indirect || op == .Dict_Call {
			child = base.Core_Id(mod.extra[d.a + 2 + idx - 1])
		} else {
			child = base.Core_Id(mod.extra[d.a + 2 + idx])
		}
		tid, ok := push_child_to_temp(em, top, child)
		if !ok {
			return false
		}
		em.temp_pool[frame.temp_base + idx] = tid
		return true
	}
	ts := em.temp_pool[frame.temp_base : frame.temp_base + frame.temp_count]
	em.temp_pool_len = frame.temp_base
	id := frame.node_id
	dest := frame.dest
	top^ -= 1
	if op == .Call_Direct {
		return emit_call_direct_finish(em, id, dest, ts)
	}
	return emit_indirect_or_perform_finish(em, op, d, dest, ts)
}

@(private = "file")
handle_scope_may_catch_fail :: proc(
	mod: ^core_ir.Core_Module,
	d: core_ir.Core_Node_Data,
	bc: u32,
) -> bool {
	body_id := base.Core_Id(mod.extra[d.a])
	if bc > 0 {
		for i := u32(0); i < bc; i += 1 {
			cap_loc := core_ir.Local_Id(mod.extra[d.a + 2 + i * 2])
			if u32(cap_loc) > 0 && int(cap_loc) < len(mod.locals) {
				ty := mod.locals[u32(cap_loc)].type_id
				if u32(ty) > 0 && int(ty) < len(mod.types_table) {
					td := mod.types_table[u32(ty)]
					if td.kind == .Handler && u32(td.handler_effect_id) > 0 &&
						int(td.handler_effect_id) < len(mod.effects) {
						eff := mod.effects[u32(td.handler_effect_id)]
						if get_str_from_mod(mod, eff.name) == "Fail" {
							return true
						}
					}
				}
			}
		}
	}
	return core_ir.Handler_Shape(d.b) == .Service && .Fail in mod.eff_flags[u32(body_id)]
}

@(private = "file")
emit_handle_scope_enter :: proc(
	em: ^C_Emitter,
	d: core_ir.Core_Node_Data,
	bc: u32,
	ts: []u32,
	hs_id: u32,
	res_t: u32,
	has_fail: bool,
	is_abort: bool,
) -> bool {
	if !c_indent(em) || !c_str(em, "ExpVal ") || !c_temp_name(em, res_t) ||
		!c_str(em, " = exp_unit();\n") || !c_indent(em) || !c_str(em, "{\n") {
		return false
	}
	em.indent += 1
	arr_sz := bc if bc > 0 else 1
	if !c_indent(em) || !c_str(em, "ExpVal _hs_h_") || !c_u64(em, u64(hs_id)) ||
		!c_byte(em, '[') || !c_u64(em, u64(arr_sz)) || !c_str(em, "];\n") {
		return false
	}
	for i := u32(0); i < bc; i += 1 {
		cap_loc := core_ir.Local_Id(em.mod.extra[d.a + 2 + i * 2])
		if !c_indent(em) || !c_str(em, "_hs_h_") || !c_u64(em, u64(hs_id)) ||
			!c_byte(em, '[') || !c_u64(em, u64(i)) || !c_str(em, "] = exp_handler_install(") ||
			!c_temp_name(em, ts[i]) || !c_str(em, ");\n") || !c_indent(em) ||
			!c_local_ref(em, cap_loc) || !c_str(em, " = _hs_h_") || !c_u64(em, u64(hs_id)) ||
			!c_byte(em, '[') || !c_u64(em, u64(i)) || !c_str(em, "];\n") {
			return false
		}
	}
	if has_fail && !scope_push(em, Scope_Entry{kind = .Fail_Scope, id = hs_id}) {
		return false
	}
	if is_abort {
		id_u := u64(hs_id)
		if !c_indent(em) || !c_str(em, "ExpJmpFrame _af_") || !c_u64(em, id_u) ||
			!c_str(em, "; volatile bool _ab_") || !c_u64(em, id_u) || !c_str(em, " = false;\n") ||
			!c_indent(em) || !c_str(em, "_af_") || !c_u64(em, id_u) ||
			!c_str(em, ".prev = exp_jmp_top; _af_") || !c_u64(em, id_u) ||
			!c_str(em, ".is_try_finally = false; _af_") || !c_u64(em, id_u) ||
			!c_str(em, ".installed = _hs_h_") || !c_u64(em, id_u) || !c_str(em, "; _af_") ||
			!c_u64(em, id_u) || !c_str(em, ".ninstalled = ") || !c_u64(em, u64(bc)) ||
			!c_str(em, "; exp_jmp_top = &_af_") || !c_u64(em, id_u) || !c_str(em, ";\n") ||
			!c_indent(em) || !c_str(em, "if (setjmp(_af_") || !c_u64(em, id_u) ||
			!c_str(em, ".env) == 0) {\n") {
			return false
		}
		em.indent += 1
		if !scope_push(em, Scope_Entry{kind = .Abort_Scope, id = hs_id}) {
			return false
		}
	}
	return true
}

@(private = "file")
emit_handle_scope_exit :: proc(
	em: ^C_Emitter,
	bc: u32,
	ret_fn: base.Func_Id,
	hs_id: u32,
	res_t: u32,
	has_fail: bool,
	is_abort: bool,
	dest: Emit_Dest,
) -> bool {
	id_u := u64(hs_id)
	outer_len := em.scope_len - (1 if is_abort else 0) - (1 if has_fail else 0)
	if is_abort {
		em.scope_len -= 1
		em.indent -= 1
		if !c_indent(em) || !c_str(em, "} else { _ab_") || !c_u64(em, id_u) ||
			!c_str(em, " = true; }\n") || !c_indent(em) || !c_str(em, "exp_jmp_top = _af_") ||
			!c_u64(em, id_u) || !c_str(em, ".prev;\n") || !c_indent(em) || !c_str(em, "if (_ab_") ||
			!c_u64(em, id_u) || !c_str(em, ") {\n") {
			return false
		}
		em.indent += 1
		if !c_indent(em) || !c_str(em, "if (exp_abort_matches(_hs_h_") || !c_u64(em, id_u) ||
			!c_str(em, ", ") || !c_u64(em, u64(bc)) || !c_str(em, ")) { ") ||
			!c_temp_name(em, res_t) || !c_str(em, " = exp_run_abort_clause(); ") ||
			!c_str(em, "if (exp_fail_active) { ") || !emit_fail_propagate_from(em, outer_len) ||
			!c_str(em, " } goto _hs_end_") || !c_u64(em, id_u) ||
			!c_str(em, "; } else { exp_unwind_jmp(); }\n") {
			return false
		}
		em.indent -= 1
		if !c_indent(em) || !c_str(em, "}\n") {
			return false
		}
	}
	if !c_indent(em) || !c_temp_name(em, res_t) || !c_str(em, " = exp_apply_handle_return(") {
		return false
	}
	if ret_fn != base.INVALID_FUNC {
		if !c_str(em, "exp_wrap_") || !c_u64(em, u64(ret_fn)) {
			return false
		}
	} else if !c_str(em, "NULL") {
		return false
	}
	if !c_str(em, ", _hs_h_") || !c_u64(em, id_u) || !c_str(em, ", ") || !c_u64(em, u64(bc)) ||
		!c_str(em, ", ") || !c_temp_name(em, res_t) || !c_str(em, ");\n") || !c_indent(em) ||
		!c_str(em, "if (exp_fail_active) { ") || !emit_fail_propagate_from(em, outer_len) ||
		!c_str(em, " }\n") {
		return false
	}
	if has_fail {
		em.scope_len -= 1
		if !c_indent(em) || !c_str(em, "goto _hs_end_") || !c_u64(em, id_u) || !c_str(em, ";\n") ||
			!c_str(em, "_fail_") || !c_u64(em, id_u) || !c_str(em, ": ;\n") || !c_indent(em) ||
			!c_str(em, "if (!exp_try_handle_fail(_hs_h_") || !c_u64(em, id_u) || !c_str(em, ", ") ||
			!c_u64(em, u64(bc)) || !c_str(em, ", &") || !c_temp_name(em, res_t) ||
			!c_str(em, ") || exp_fail_active) { ") || !emit_fail_propagate_from(em, em.scope_len) ||
			!c_str(em, " }\n") {
			return false
		}
	}
	if is_abort || has_fail {
		if !c_str(em, "_hs_end_") || !c_u64(em, id_u) || !c_str(em, ": ;\n") {
			return false
		}
	}
	em.indent -= 1
	return c_indent(em) && c_str(em, "}\n") && emit_dest_temp(em, dest, res_t)
}

@(private = "file")
step_handle_scope :: proc(em: ^C_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	mod := em.mod
	d := mod.data[u32(frame.node_id)]
	bc := mod.extra[d.a + 1]
	if frame.step == 0 {
		tb, ok := alloc_temp_slots(em, bc)
		if !ok {
			return false
		}
		frame.temp_base = tb
		frame.temp_count = bc
	}
	if frame.step < bc {
		i := frame.step
		frame.step += 1
		hexpr := base.Core_Id(mod.extra[d.a + 2 + i * 2 + 1])
		tid, ok := push_child_to_temp(em, top, hexpr)
		if !ok {
			return false
		}
		em.temp_pool[frame.temp_base + i] = tid
		return true
	}
	if frame.step == bc {
		ts := em.temp_pool[frame.temp_base : frame.temp_base + frame.temp_count]
		em.temp_pool_len = frame.temp_base
		hs_id := next_scope_id(em)
		res_t := next_temp(em)
		has_fail := handle_scope_may_catch_fail(mod, d, bc)
		is_abort := core_ir.Handler_Shape(d.b) == .Abortive
		frame.aux_a = hs_id
		frame.aux_b = res_t
		frame.aux_c = (u32(1) if has_fail else 0) | (u32(2) if is_abort else 0)
		frame.step += 1
		if !emit_handle_scope_enter(em, d, bc, ts, hs_id, res_t, has_fail, is_abort) {
			return false
		}
		return stmt_push(
			em, top, base.Core_Id(mod.extra[d.a]),
			Emit_Dest{kind = .Assign_Temp, temp_id = res_t},
		)
	}
	ret_fn := base.Func_Id(mod.extra[d.a + 2 + bc * 2])
	has_fail := (frame.aux_c & 1) != 0
	is_abort := (frame.aux_c & 2) != 0
	hs_id := frame.aux_a
	res_t := frame.aux_b
	dest := frame.dest
	top^ -= 1
	return emit_handle_scope_exit(em, bc, ret_fn, hs_id, res_t, has_fail, is_abort, dest)
}

@(private = "file")
step_fail_or_resume :: proc(em: ^C_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	op := em.mod.ops[u32(frame.node_id)]
	d := em.mod.data[u32(frame.node_id)]
	if op == .Perform_Fail {
		if frame.step == 0 {
			frame.step = 1
			tid, ok := push_child_to_temp(em, top, base.Core_Id(d.a))
			if !ok {
				return false
			}
			frame.aux_a = tid
			return true
		}
		tid := frame.aux_a
		top^ -= 1
		return c_indent(em) && c_str(em, "exp_raise_fail(") && c_temp_name(em, tid) &&
			c_str(em, ", ") && c_u64(em, u64(d.b)) && c_str(em, "u); ") &&
			emit_fail_propagate_from(em, em.scope_len) && c_byte(em, '\n')
	}
	if frame.step == 0 {
		frame.step = 1
		_, ok := push_child_to_temp(em, top, base.Core_Id(d.b))
		return ok
	}
	top^ -= 1
	return c_indent(em) &&
		c_str(em, "exp_defect(\"unreachable\", \"resume not supported in C99 backend\");\n")
}

@(private = "file")
step_stmt_frame :: proc(em: ^C_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	op := em.mod.ops[u32(frame.node_id)]
	switch op {
	case .Invalid:
		top^ -= 1
		return c_indent(em) && c_str(em, "exp_defect(\"unreachable\", \"invalid core ir op\");\n")
	case .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String, .Const_Bytes,
		.Local_Get, .Global_Ref, .Fn_Ref, .Option_None, .Dict_Make:
		id := frame.node_id
		dest := frame.dest
		top^ -= 1
		tid, via_t, ok := emit_dest_inline_begin(em, dest)
		return ok && emit_leaf_expr(em, id) && emit_dest_inline_end(em, dest, tid, via_t)
	case .Binary_Op:
		bop := core_ir.Core_Bin_Op(em.mod.data[u32(frame.node_id)].b)
		if bop == .And_Bool || bop == .Or_Bool {
			return step_short_circuit_bin(em, frame, top)
		}
		return step_eval_args_op(em, frame, top)
	case .Unary_Op, .String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value,
		.Record_New, .Record_Get, .Record_Update, .Record_Extend, .Record_Restrict, .Tuple_New,
		.Tuple_Get, .Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_Some,
		.Option_Is_Some,
		.Option_Unwrap, .List_New, .List_Get, .List_Set, .List_Len, .List_Concat, .List_Slice,
		.List_Op, .Vector_Op, .Map_New, .Map_Get, .Map_Set, .Map_Op, .String_Op, .Bytes_Op,
		.Ref_New, .Ref_Get, .Ref_Set, .Range_New, .Closure_New, .Handler_New, .Error_Wrap,
		.Error_Unwrap, .Error_Match_Tag, .Call_Extern, .Async_Prim, .Print_Val:
		return step_eval_args_op(em, frame, top)
	case .Local_Set, .Let_Bind:
		return step_local_bind_set(em, frame, top)
	case .Seq:
		return step_seq(em, frame, top)
	case .If_Branch:
		return step_if_branch(em, frame, top)
	case .Switch_Tag, .Switch_Int:
		return step_switch_int_tag(em, frame, top)
	case .Switch_Str:
		return step_switch_str(em, frame, top)
	case .Loop_While:
		return step_loop_while(em, frame, top)
	case .Loop_Infinite:
		return step_loop_infinite(em, frame, top)
	case .Loop_For_Range:
		return step_loop_for_range(em, frame, top)
	case .Loop_For_Each:
		return step_loop_for_each(em, frame, top)
	case .Break_Loop, .Continue_Loop, .Return_Val, .Labeled_Block, .Labeled_Break:
		return step_jumps_and_labeled(em, frame, top)
	case .Try_Finally:
		return step_try_finally(em, frame, top)
	case .Drop_Affine:
		return step_drop_affine(em, frame, top)
	case .Defect_Trap, .Assert_Cond, .Assert_Eq:
		return step_assert_and_trap(em, frame, top)
	case .Call_Direct, .Call_Indirect, .Dict_Call, .Perform_Service, .Perform_Control:
		return step_call_and_perform(em, frame, top)
	case .Handle_Scope:
		return step_handle_scope(em, frame, top)
	case .Perform_Fail, .Resume_Cont:
		return step_fail_or_resume(em, frame, top)
	}
	unreachable()
}

@(private = "package")
emit_stmt_tree :: proc(em: ^C_Emitter, root: base.Core_Id, dest: Emit_Dest) -> bool {
	if root == base.INVALID_CORE {
		return emit_dest_unit(em, dest)
	}
	top: u32 = 0
	if !stmt_push(em, &top, root, dest) {
		return false
	}
	for top > 0 {
		if !step_stmt_frame(em, &em.stmt_stack[top - 1], &top) {
			return false
		}
	}
	return true
}
