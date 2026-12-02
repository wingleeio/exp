package core_ir

import "core:mem"
import "exp:base"

Verify_Error_Kind :: enum u8 {
	Ok,
	Empty_Node_Table,
	Soa_Length_Mismatch,
	Max_Depth_Exceeded,
	Invalid_Core_Id,
	Invalid_Op,
	Invalid_Type_Id,
	Invalid_Func_Id,
	Invalid_Local_Id,
	Invalid_Global_Id,
	Invalid_Extern_Id,
	Invalid_Effect_Id,
	Invalid_Handler_Id,
	Invalid_Pool_Index,
	Invalid_Extra_Range,
	Call_Arity_Mismatch,
	Call_Cap_Arity_Mismatch,
	Break_Outside_Loop,
	Continue_Outside_Loop,
	Labeled_Break_Unbound,
	Tail_Call_Inside_Cleanup_Or_Handler,
	Unique_In_Place_Invalid_Op,
	Unique_In_Place_Non_Sink_Param,
	Unique_In_Place_Shared_Source,
	Unique_In_Place_Across_Multi_Shot,
	Unique_In_Place_Use_After_Consume,
	Control_Op_Without_Control_Effect,
	Control_Op_Invalid_Abi_Mode,
	Async_In_Cleanup,
	Invalid_Drop_Close_Fn,
	Scratch_Alloc_Failed,
}

Verify_Result :: struct {
	ok:      bool,
	reason:  Verify_Error_Kind,
	func_id: base.Func_Id,
	node_id: base.Core_Id,
}

@(private = "package")
Local_Prov :: enum u8 {
	Uninit,
	Unique_Owned,
	Shared,
}

@(private = "file")
State_Log_Entry :: struct {
	rel:           u32,
	old_prov:      Local_Prov,
	old_def_epoch: u32,
	old_consumed:  bool,
	became_shared: bool,
	left_consumed: bool,
}

@(private = "file")
Verify_Frame :: struct {
	node_id:     base.Core_Id,
	child_idx:   u32,
	log_mark:    u32,
	branch_mark: u32,
	saved_epoch: u32,
	max_epoch:   u32,
}

@(private = "file")
Verify_State :: struct {
	mod:              ^Core_Module,
	fn:               Core_Func,
	has_fn:           bool,
	stack:            []Verify_Frame,
	stack_len:        u32,
	labels:           []Label_Id,
	label_len:        u32,
	loop_depth:       u32,
	sync_cleanup:     u32,
	tail_barrier:     u32,
	multi_shot_epoch: u32,
	prov:             []Local_Prov,
	def_epoch:        []u32,
	consumed:         []bool,
	state_log:        []State_Log_Entry,
	state_log_len:    u32,
	has_multi_shot:   []bool,
}

@(private = "file")
make_ok :: proc() -> Verify_Result {
	return Verify_Result{ok = true, reason = .Ok}
}

@(private = "file")
make_err :: proc(
	reason: Verify_Error_Kind,
	func_id: base.Func_Id = base.INVALID_FUNC,
	node_id: base.Core_Id = base.INVALID_CORE,
) -> Verify_Result {
	return Verify_Result{
		ok      = false,
		reason  = reason,
		func_id = func_id,
		node_id = node_id,
	}
}

@(private = "package")
scratch_alloc_slice :: proc(
	scratch: mem.Allocator,
	$T: typeid,
	count: u32,
) -> ([]T, bool) {
	if count == 0 {
		return nil, true
	}
	bytes, mul_ok := base.checked_mul_u32(count, u32(size_of(T)))
	if !mul_ok {
		return nil, false
	}
	raw, err := scratch.procedure(
		scratch.data,
		.Alloc,
		int(bytes),
		align_of(T),
		nil,
		0,
	)
	if err != nil {
		return nil, false
	}
	return ([^]T)(raw_data(raw))[:count], true
}

@(private = "package")
check_extra_range :: proc(mod: ^Core_Module, start: u32, count: u32) -> bool {
	end, ok := base.checked_add_u32(start, count)
	if !ok {
		return false
	}
	return int(end) <= len(mod.extra)
}

@(private = "package")
is_valid_type_id :: proc(mod: ^Core_Module, id: base.Type_Id) -> bool {
	idx := u32(id)
	return idx > 0 && int(idx) < len(mod.types_table)
}

@(private = "package")
is_valid_func_id :: proc(mod: ^Core_Module, id: base.Func_Id) -> bool {
	idx := u32(id)
	return idx > 0 && int(idx) < len(mod.funcs)
}

@(private = "package")
is_valid_core_id :: proc(mod: ^Core_Module, id: base.Core_Id) -> bool {
	idx := u32(id)
	return idx > 0 && int(idx) < len(mod.ops)
}

@(private = "package")
is_valid_local_in_func :: proc(fn: Core_Func, has_fn: bool, id: Local_Id) -> (u32, bool) {
	if !has_fn || id == INVALID_LOCAL {
		return 0, false
	}
	idx := u32(id)
	if idx < fn.locals_start {
		return 0, false
	}
	rel := idx - fn.locals_start
	if rel >= u32(fn.locals_len) {
		return 0, false
	}
	return rel, true
}

@(private = "file")
is_valid_local_in_fn :: proc(st: ^Verify_State, id: Local_Id) -> (u32, bool) {
	return is_valid_local_in_func(st.fn, st.has_fn, id)
}

@(private = "package")
is_lent_param_in_fn :: proc(fn: Core_Func, mod: ^Core_Module, id: Local_Id) -> bool {
	idx := u32(id)
	if idx >= fn.params_start && idx < fn.params_start + u32(fn.params_len) {
		return mod.locals[idx].ownership == .Lent
	}
	return false
}

@(private = "package")
is_fresh_unique_node :: proc(mod: ^Core_Module, id: base.Core_Id) -> bool {
	if !is_valid_core_id(mod, id) {
		return false
	}
	op := mod.ops[u32(id)]
	switch op {
	case .Record_New, .Tuple_New, .Variant_New, .List_New, .Map_New,
		.Record_Update, .Record_Extend, .Record_Restrict, .List_Set, .List_Concat,
		.List_Slice, .Map_Set:
		return true
	case .List_Op:
		return List_Prim_Kind(mod.data[u32(id)].b) == .Push
	case .Call_Direct:
		fn_id := base.Func_Id(mod.data[u32(id)].b)
		if is_valid_func_id(mod, fn_id) {
			return .Is_Unique_Return in mod.funcs[u32(fn_id)].flags
		}
		return false
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_Get,
		.Tuple_Get, .Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_None, .Option_Some,
		.Option_Is_Some, .Option_Unwrap, .List_Get, .List_Len, .Vector_Op, .Map_Get, .Map_Op,
		.String_Op, .Bytes_Op, .Ref_New, .Ref_Get, .Ref_Set, .Range_New, .Seq, .Let_Bind,
		.If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str, .Loop_While, .Loop_For_Range,
		.Loop_For_Each, .Loop_Infinite, .Break_Loop, .Continue_Loop, .Return_Val,
		.Labeled_Block, .Labeled_Break, .Try_Finally, .Drop_Affine, .Defect_Trap,
		.Closure_New, .Call_Indirect, .Call_Extern, .Dict_Make, .Dict_Call, .Handler_New,
		.Handle_Scope, .Perform_Service, .Perform_Fail, .Perform_Control, .Resume_Cont,
		.Error_Wrap, .Error_Unwrap, .Error_Match_Tag, .Async_Prim, .Print_Val,
		.Assert_Cond, .Assert_Eq:
		return false
	}
	unreachable()
}

@(private = "file")
verify_log_local_change :: proc(st: ^Verify_State, rel: u32) {
	if int(st.state_log_len) < len(st.state_log) {
		st.state_log[st.state_log_len] = State_Log_Entry{
			rel           = rel,
			old_prov      = st.prov[rel],
			old_def_epoch = st.def_epoch[rel],
			old_consumed  = st.consumed[rel],
		}
		st.state_log_len += 1
	}
}

@(private = "file")
verify_finish_branch :: proc(st: ^Verify_State, branch_mark: u32) {
	for i := branch_mark; i < st.state_log_len; i += 1 {
		rel := st.state_log[i].rel
		st.state_log[i].became_shared = st.prov[rel] != .Unique_Owned
		st.state_log[i].left_consumed = st.consumed[rel]
	}
	for i := st.state_log_len; i > branch_mark; i -= 1 {
		e := st.state_log[i - 1]
		st.prov[e.rel] = e.old_prov
		st.def_epoch[e.rel] = e.old_def_epoch
		st.consumed[e.rel] = e.old_consumed
	}
}

@(private = "file")
verify_join_branches :: proc(st: ^Verify_State, log_mark: u32, max_epoch: u32) {
	end := st.state_log_len
	write_pos := log_mark
	for i := log_mark; i < end; i += 1 {
		e := st.state_log[i]
		need_share := e.became_shared && st.prov[e.rel] == .Unique_Owned
		need_consume := e.left_consumed && !st.consumed[e.rel]
		if need_share || need_consume {
			st.state_log[write_pos] = State_Log_Entry{
				rel           = e.rel,
				old_prov      = st.prov[e.rel],
				old_def_epoch = st.def_epoch[e.rel],
				old_consumed  = st.consumed[e.rel],
			}
			write_pos += 1
			if need_share {
				st.prov[e.rel] = .Shared
			}
			if need_consume {
				st.consumed[e.rel] = true
			}
		}
	}
	st.state_log_len = write_pos
	st.multi_shot_epoch = max_epoch
}

@(private = "file")
verify_soa_lengths :: proc(mod: ^Core_Module) -> Verify_Result {
	n := len(mod.ops)
	if n < 1 || len(mod.funcs) < 1 || len(mod.locals) < 1 || len(mod.globals) < 1 {
		return make_err(.Empty_Node_Table)
	}
	if len(mod.types_table) < 1 || len(mod.effects) < 1 || len(mod.handlers) < 1 {
		return make_err(.Empty_Node_Table)
	}
	if len(mod.externs) < 1 {
		return make_err(.Empty_Node_Table)
	}
	if len(mod.flags) != n || len(mod.eff_flags) != n || len(mod.abi_modes) != n {
		return make_err(.Soa_Length_Mismatch)
	}
	if len(mod.types) != n || len(mod.data) != n || len(mod.spans) != n {
		return make_err(.Soa_Length_Mismatch)
	}
	if len(mod.origins) != n {
		return make_err(.Soa_Length_Mismatch)
	}
	return make_ok()
}

@(private = "file")
verify_types_table :: proc(mod: ^Core_Module) -> Verify_Result {
	for i := 1; i < len(mod.types_table); i += 1 {
		td := mod.types_table[i]
		f_end, f_ok := base.checked_add_u32(td.fields_start, u32(td.fields_len))
		if !f_ok || int(f_end) > len(mod.fields_table) {
			return make_err(.Invalid_Extra_Range)
		}
		c_end, c_ok := base.checked_add_u32(td.ctors_start, u32(td.ctors_len))
		if !c_ok || int(c_end) > len(mod.ctors_table) {
			return make_err(.Invalid_Extra_Range)
		}
		if !check_extra_range(mod, td.fn_params_start, u32(td.fn_params_len)) {
			return make_err(.Invalid_Extra_Range)
		}
		if td.elem_type != base.INVALID_TYPE && !is_valid_type_id(mod, td.elem_type) {
			return make_err(.Invalid_Type_Id)
		}
		if td.value_type != base.INVALID_TYPE && !is_valid_type_id(mod, td.value_type) {
			return make_err(.Invalid_Type_Id)
		}
		if td.fn_ret != base.INVALID_TYPE && !is_valid_type_id(mod, td.fn_ret) {
			return make_err(.Invalid_Type_Id)
		}
		if td.underlying_type != base.INVALID_TYPE && !is_valid_type_id(mod, td.underlying_type) {
			return make_err(.Invalid_Type_Id)
		}
		if td.close_fn != base.INVALID_FUNC && !is_valid_func_id(mod, td.close_fn) {
			return make_err(.Invalid_Func_Id)
		}
		if td.handler_effect_id != base.INVALID_EFFECT {
			eid := u32(td.handler_effect_id)
			if eid == 0 || int(eid) >= len(mod.effects) {
				return make_err(.Invalid_Effect_Id)
			}
		}
	}
	return make_ok()
}

@(private = "file")
verify_decls_tables :: proc(mod: ^Core_Module) -> Verify_Result {
	for i := 1; i < len(mod.effects); i += 1 {
		eff := mod.effects[i]
		end, ok := base.checked_add_u32(eff.ops_start, u32(eff.ops_len))
		if !ok || int(end) > len(mod.effect_ops) {
			return make_err(.Invalid_Extra_Range)
		}
	}
	for i := 1; i < len(mod.handlers); i += 1 {
		hdl := mod.handlers[i]
		eid := u32(hdl.effect_id)
		if eid == 0 || int(eid) >= len(mod.effects) {
			return make_err(.Invalid_Effect_Id)
		}
		end, ok := base.checked_add_u32(hdl.clauses_start, u32(hdl.clauses_len))
		if !ok || int(end) > len(mod.handler_clauses) {
			return make_err(.Invalid_Extra_Range)
		}
		if hdl.return_fn != base.INVALID_FUNC && !is_valid_func_id(mod, hdl.return_fn) {
			return make_err(.Invalid_Func_Id)
		}
	}
	for i := 1; i < len(mod.externs); i += 1 {
		ext := mod.externs[i]
		if !check_extra_range(mod, ext.params_start, u32(ext.params_len)) {
			return make_err(.Invalid_Extra_Range)
		}
		if !is_valid_type_id(mod, ext.ret_type) {
			return make_err(.Invalid_Type_Id)
		}
	}
	for test_desc in mod.tests {
		if !is_valid_func_id(mod, test_desc.fn_id) {
			return make_err(.Invalid_Func_Id)
		}
	}
	for exp_desc in mod.exports {
		switch exp_desc.kind {
		case .Func:
			if !is_valid_func_id(mod, exp_desc.func_id) {
				return make_err(.Invalid_Func_Id)
			}
		case .Global:
			gid := u32(exp_desc.global_id)
			if gid == 0 || int(gid) >= len(mod.globals) {
				return make_err(.Invalid_Global_Id)
			}
		case .Type:
			if !is_valid_type_id(mod, exp_desc.type_id) {
				return make_err(.Invalid_Type_Id)
			}
		}
	}
	return make_ok()
}

@(private = "file")
verify_func_header :: proc(mod: ^Core_Module, fn: Core_Func) -> Verify_Result {
	if !is_valid_type_id(mod, fn.ret_type) {
		return make_err(.Invalid_Type_Id, fn.id)
	}
	p_end, p_ok := base.checked_add_u32(fn.params_start, u32(fn.params_len))
	c_end, c_ok := base.checked_add_u32(fn.cap_params_start, u32(fn.cap_params_len))
	l_end, l_ok := base.checked_add_u32(fn.locals_start, u32(fn.locals_len))
	if !p_ok || !c_ok || !l_ok {
		return make_err(.Invalid_Local_Id, fn.id)
	}
	if int(p_end) > len(mod.locals) || int(c_end) > len(mod.locals) || int(l_end) > len(mod.locals) {
		return make_err(.Invalid_Local_Id, fn.id)
	}
	for idx := fn.locals_start; idx < l_end; idx += 1 {
		if !is_valid_type_id(mod, mod.locals[idx].type_id) {
			return make_err(.Invalid_Type_Id, fn.id)
		}
	}
	if .Is_Extern in fn.flags {
		if fn.extern_idx == 0 || int(fn.extern_idx) >= len(mod.externs) {
			return make_err(.Invalid_Extern_Id, fn.id)
		}
	} else if fn.body != base.INVALID_CORE && !is_valid_core_id(mod, fn.body) {
		return make_err(.Invalid_Core_Id, fn.id, fn.body)
	}
	return make_ok()
}

@(private = "file")
push_verify_node :: proc(st: ^Verify_State, id: base.Core_Id) -> Verify_Result {
	if !is_valid_core_id(st.mod, id) {
		return make_err(.Invalid_Core_Id, st.fn.id, id)
	}
	if st.stack_len >= MAX_IR_DEPTH {
		return make_err(.Max_Depth_Exceeded, st.fn.id, id)
	}
	st.stack[st.stack_len] = Verify_Frame{node_id = id, child_idx = 0}
	st.stack_len += 1
	return make_ok()
}

@(private = "file")
verify_node_header :: proc(st: ^Verify_State, id: base.Core_Id) -> Verify_Result {
	mod := st.mod
	idx := u32(id)
	op := mod.ops[idx]
	if op == .Invalid {
		return make_err(.Invalid_Op, st.fn.id, id)
	}
	if !is_valid_type_id(mod, mod.types[idx]) {
		return make_err(.Invalid_Type_Id, st.fn.id, id)
	}
	node_flags := mod.flags[idx]
	node_eff := mod.eff_flags[idx]
	if .Is_Tail_Call in node_flags && st.tail_barrier > 0 {
		return make_err(.Tail_Call_Inside_Cleanup_Or_Handler, st.fn.id, id)
	}
	if .Unique_In_Place in node_flags {
		is_list_push := op == .List_Op && List_Prim_Kind(mod.data[idx].b) == .Push
		if op != .Record_Update && op != .List_Set && !is_list_push {
			return make_err(.Unique_In_Place_Invalid_Op, st.fn.id, id)
		}
	}
	if st.sync_cleanup > 0 {
		if .Async in node_eff || op == .Async_Prim {
			return make_err(.Async_In_Cleanup, st.fn.id, id)
		}
	}
	return make_ok()
}

@(private = "file")
verify_record_or_list_uip :: proc(
	st: ^Verify_State,
	node_id: base.Core_Id,
	base_expr: base.Core_Id,
) -> Verify_Result {
	mod := st.mod
	if !(.Unique_In_Place in mod.flags[u32(node_id)]) {
		return make_ok()
	}
	if !is_valid_core_id(mod, base_expr) {
		return make_err(.Invalid_Core_Id, st.fn.id, base_expr)
	}
	if is_fresh_unique_node(mod, base_expr) {
		return make_ok()
	}
	if mod.ops[u32(base_expr)] != .Local_Get {
		return make_err(.Unique_In_Place_Shared_Source, st.fn.id, node_id)
	}
	if res := verify_node_header(st, base_expr); !res.ok {
		return res
	}
	loc_id := Local_Id(mod.data[u32(base_expr)].a)
	rel, loc_ok := is_valid_local_in_fn(st, loc_id)
	if !loc_ok {
		return make_err(.Invalid_Local_Id, st.fn.id, base_expr)
	}
	if is_lent_param_in_fn(st.fn, mod, loc_id) {
		return make_err(.Unique_In_Place_Non_Sink_Param, st.fn.id, node_id)
	}
	if st.prov[rel] != .Unique_Owned {
		return make_err(.Unique_In_Place_Shared_Source, st.fn.id, node_id)
	}
	if st.def_epoch[rel] < st.multi_shot_epoch {
		return make_err(.Unique_In_Place_Across_Multi_Shot, st.fn.id, node_id)
	}
	if st.consumed[rel] {
		return make_err(.Unique_In_Place_Use_After_Consume, st.fn.id, node_id)
	}
	verify_log_local_change(st, rel)
	st.consumed[rel] = true
	return make_ok()
}

@(private = "file")
verify_demote_if_local :: proc(st: ^Verify_State, expr_id: base.Core_Id) {
	if !is_valid_core_id(st.mod, expr_id) {
		return
	}
	if st.mod.ops[u32(expr_id)] != .Local_Get {
		return
	}
	loc_id := Local_Id(st.mod.data[u32(expr_id)].a)
	rel, ok := is_valid_local_in_fn(st, loc_id)
	if ok && st.prov[rel] != .Shared {
		verify_log_local_change(st, rel)
		st.prov[rel] = .Shared
	}
}

@(private = "file")
verify_update_local_after_assign :: proc(
	st: ^Verify_State,
	loc_id: Local_Id,
	rhs: base.Core_Id,
) {
	rel, ok := is_valid_local_in_fn(st, loc_id)
	if !ok {
		return
	}
	verify_log_local_change(st, rel)
	if is_fresh_unique_node(st.mod, rhs) {
		st.prov[rel] = .Unique_Owned
		st.def_epoch[rel] = st.multi_shot_epoch
	} else {
		verify_demote_if_local(st, rhs)
		st.prov[rel] = .Shared
	}
	st.consumed[rel] = false
}

@(private = "file")
verify_step_single_child :: proc(
	st: ^Verify_State,
	frame: ^Verify_Frame,
	child: base.Core_Id,
	demote: bool = false,
) -> Verify_Result {
	if frame.child_idx == 0 {
		frame.child_idx = 1
		if demote {
			verify_demote_if_local(st, child)
		}
		return push_verify_node(st, child)
	}
	st.stack_len -= 1
	return make_ok()
}

@(private = "file")
verify_step_pair_children :: proc(
	st: ^Verify_State,
	frame: ^Verify_Frame,
	first: base.Core_Id,
	second: base.Core_Id,
	demote_second: bool = false,
) -> Verify_Result {
	if frame.child_idx == 0 {
		frame.child_idx = 1
		return push_verify_node(st, first)
	}
	if frame.child_idx == 1 {
		frame.child_idx = 2
		if demote_second {
			verify_demote_if_local(st, second)
		}
		return push_verify_node(st, second)
	}
	st.stack_len -= 1
	return make_ok()
}

@(private = "file")
verify_step_extra_list :: proc(
	st: ^Verify_State,
	frame: ^Verify_Frame,
	start: u32,
	count: u32,
	demote_children: bool,
) -> Verify_Result {
	mod := st.mod
	if !check_extra_range(mod, start, count) {
		return make_err(.Invalid_Extra_Range, st.fn.id, frame.node_id)
	}
	if frame.child_idx < count {
		child := base.Core_Id(mod.extra[start + frame.child_idx])
		frame.child_idx += 1
		if demote_children {
			verify_demote_if_local(st, child)
		}
		return push_verify_node(st, child)
	}
	st.stack_len -= 1
	return make_ok()
}

@(private = "file")
verify_step_const_leaf :: proc(st: ^Verify_State, frame: ^Verify_Frame) -> Verify_Result {
	mod := st.mod
	id := frame.node_id
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	switch op {
	case .Const_Unit, .Const_Bool, .Option_None:
		st.stack_len -= 1
	case .Const_Int:
		if int(d.a) >= len(mod.int_pool) {
			return make_err(.Invalid_Pool_Index, st.fn.id, id)
		}
		st.stack_len -= 1
	case .Const_Float:
		if int(d.a) >= len(mod.float_pool) {
			return make_err(.Invalid_Pool_Index, st.fn.id, id)
		}
		st.stack_len -= 1
	case .Const_String, .Const_Bytes:
		end, ok := base.checked_add_u32(d.a, d.b)
		if !ok || int(end) > len(mod.str_pool) {
			return make_err(.Invalid_Pool_Index, st.fn.id, id)
		}
		st.stack_len -= 1
	case .Local_Get:
		rel, ok := is_valid_local_in_fn(st, Local_Id(d.a))
		if !ok {
			return make_err(.Invalid_Local_Id, st.fn.id, id)
		}
		if st.consumed[rel] {
			return make_err(.Unique_In_Place_Use_After_Consume, st.fn.id, id)
		}
		st.stack_len -= 1
	case .Global_Ref:
		if d.a == 0 || int(d.a) >= len(mod.globals) {
			return make_err(.Invalid_Global_Id, st.fn.id, id)
		}
		st.stack_len -= 1
	case .Fn_Ref:
		if !is_valid_func_id(mod, base.Func_Id(d.a)) {
			return make_err(.Invalid_Func_Id, st.fn.id, id)
		}
		st.stack_len -= 1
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
		.Closure_New, .Call_Direct, .Call_Indirect, .Call_Extern, .Dict_Make, .Dict_Call,
		.Handler_New, .Handle_Scope, .Perform_Service, .Perform_Fail, .Perform_Control,
		.Resume_Cont, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag, .Async_Prim, .Print_Val,
		.Assert_Cond, .Assert_Eq:
		unreachable()
	}
	return make_ok()
}

@(private = "file")
verify_step_prim_ops :: proc(st: ^Verify_State, frame: ^Verify_Frame) -> Verify_Result {
	mod := st.mod
	id := frame.node_id
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	switch op {
	case .Local_Set, .Let_Bind:
		loc_id := Local_Id(d.a)
		if _, ok := is_valid_local_in_fn(st, loc_id); !ok {
			return make_err(.Invalid_Local_Id, st.fn.id, id)
		}
		if frame.child_idx == 0 {
			frame.child_idx = 1
			return push_verify_node(st, base.Core_Id(d.b))
		}
		verify_update_local_after_assign(st, loc_id, base.Core_Id(d.b))
		st.stack_len -= 1
	case .Unary_Op:
		return verify_step_single_child(st, frame, base.Core_Id(d.b))
	case .Binary_Op:
		return verify_step_extra_list(st, frame, d.a, 2, false)
	case .String_Concat:
		return verify_step_extra_list(st, frame, d.a, d.b, false)
	case .String_Format, .Show_Value, .Print_Val, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag:
		return verify_step_single_child(st, frame, base.Core_Id(d.a))
	case .Eq_Value, .Compare_Value:
		return verify_step_pair_children(st, frame, base.Core_Id(d.a), base.Core_Id(d.b))
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Global_Ref, .Fn_Ref, .Record_New, .Record_Get, .Record_Update,
		.Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get, .Variant_New, .Variant_Tag,
		.Variant_Field, .Variant_Field_Set, .Option_None, .Option_Some, .Option_Is_Some,
		.Option_Unwrap, .List_New,
		.List_Get, .List_Set, .List_Len, .List_Concat, .List_Slice, .List_Op, .Vector_Op,
		.Map_New, .Map_Get, .Map_Set, .Map_Op, .String_Op, .Bytes_Op, .Ref_New, .Ref_Get,
		.Ref_Set, .Range_New, .Seq, .If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str,
		.Loop_While, .Loop_For_Range, .Loop_For_Each, .Loop_Infinite, .Break_Loop,
		.Continue_Loop, .Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally, .Drop_Affine,
		.Defect_Trap, .Closure_New, .Call_Direct, .Call_Indirect, .Call_Extern, .Dict_Make,
		.Dict_Call, .Handler_New, .Handle_Scope, .Perform_Service, .Perform_Fail,
		.Perform_Control, .Resume_Cont, .Async_Prim, .Assert_Cond, .Assert_Eq:
		unreachable()
	}
	return make_ok()
}

@(private = "file")
verify_step_record_update :: proc(st: ^Verify_State, frame: ^Verify_Frame) -> Verify_Result {
	mod := st.mod
	id := frame.node_id
	d := mod.data[u32(id)]
	mul_slots, mul_ok := base.checked_mul_u32(d.b, 3)
	total, add_ok := base.checked_add_u32(1, mul_slots)
	if !mul_ok || !add_ok || !check_extra_range(mod, d.a, total) {
		return make_err(.Invalid_Extra_Range, st.fn.id, id)
	}
	if frame.child_idx < d.b {
		val := base.Core_Id(mod.extra[d.a + 1 + frame.child_idx * 3 + 2])
		frame.child_idx += 1
		verify_demote_if_local(st, val)
		return push_verify_node(st, val)
	}
	base_expr := base.Core_Id(mod.extra[d.a])
	if frame.child_idx == d.b {
		frame.child_idx += 1
		if .Unique_In_Place in mod.flags[u32(id)] {
			res := verify_record_or_list_uip(st, id, base_expr)
			if !res.ok {
				return res
			}
			if mod.ops[u32(base_expr)] == .Local_Get {
				st.stack_len -= 1
				return make_ok()
			}
		}
		return push_verify_node(st, base_expr)
	}
	st.stack_len -= 1
	return make_ok()
}

@(private = "file")
verify_step_list_set :: proc(st: ^Verify_State, frame: ^Verify_Frame) -> Verify_Result {
	mod := st.mod
	id := frame.node_id
	d := mod.data[u32(id)]
	if !check_extra_range(mod, d.a, 3) {
		return make_err(.Invalid_Extra_Range, st.fn.id, id)
	}
	if frame.child_idx == 0 {
		frame.child_idx = 1
		return push_verify_node(st, base.Core_Id(mod.extra[d.a + 1]))
	}
	if frame.child_idx == 1 {
		frame.child_idx = 2
		val := base.Core_Id(mod.extra[d.a + 2])
		verify_demote_if_local(st, val)
		return push_verify_node(st, val)
	}
	base_expr := base.Core_Id(mod.extra[d.a])
	if frame.child_idx == 2 {
		frame.child_idx = 3
		if .Unique_In_Place in mod.flags[u32(id)] {
			res := verify_record_or_list_uip(st, id, base_expr)
			if !res.ok {
				return res
			}
			if mod.ops[u32(base_expr)] == .Local_Get {
				st.stack_len -= 1
				return make_ok()
			}
		}
		return push_verify_node(st, base_expr)
	}
	st.stack_len -= 1
	return make_ok()
}

@(private = "file")
verify_step_list_push :: proc(st: ^Verify_State, frame: ^Verify_Frame) -> Verify_Result {
	mod := st.mod
	id := frame.node_id
	d := mod.data[u32(id)]
	if !check_extra_range(mod, d.a, 3) || mod.extra[d.a] != 2 {
		return make_err(.Invalid_Extra_Range, st.fn.id, id)
	}
	if frame.child_idx == 0 {
		frame.child_idx = 1
		val := base.Core_Id(mod.extra[d.a + 2])
		verify_demote_if_local(st, val)
		return push_verify_node(st, val)
	}
	base_expr := base.Core_Id(mod.extra[d.a + 1])
	if frame.child_idx == 1 {
		frame.child_idx = 2
		if .Unique_In_Place in mod.flags[u32(id)] {
			res := verify_record_or_list_uip(st, id, base_expr)
			if !res.ok {
				return res
			}
			if mod.ops[u32(base_expr)] == .Local_Get {
				st.stack_len -= 1
				return make_ok()
			}
		}
		return push_verify_node(st, base_expr)
	}
	st.stack_len -= 1
	return make_ok()
}

@(private = "file")
verify_step_map_new :: proc(st: ^Verify_State, frame: ^Verify_Frame) -> Verify_Result {
	mod := st.mod
	id := frame.node_id
	d := mod.data[u32(id)]
	mul_slots, m_ok := base.checked_mul_u32(d.b, 2)
	total, t_ok := base.checked_add_u32(1, mul_slots)
	if !m_ok || !t_ok || !check_extra_range(mod, d.a, total) {
		return make_err(.Invalid_Extra_Range, st.fn.id, id)
	}
	cmp_fn := base.Func_Id(mod.extra[d.a])
	if cmp_fn != base.INVALID_FUNC && !is_valid_func_id(mod, cmp_fn) {
		return make_err(.Invalid_Func_Id, st.fn.id, id)
	}
	return verify_step_extra_list(st, frame, d.a + 1, mul_slots, true)
}

@(private = "file")
verify_step_agg_and_coll :: proc(st: ^Verify_State, frame: ^Verify_Frame) -> Verify_Result {
	mod := st.mod
	id := frame.node_id
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	switch op {
	case .Record_New, .Tuple_New, .List_New:
		return verify_step_extra_list(st, frame, d.a, d.b, true)
	case .Record_Get, .Variant_Field:
		if !check_extra_range(mod, d.a, 2) {
			return make_err(.Invalid_Extra_Range, st.fn.id, id)
		}
		return verify_step_single_child(st, frame, base.Core_Id(mod.extra[d.a]))
	case .Record_Update:
		return verify_step_record_update(st, frame)
	case .Record_Extend, .Range_New, .Variant_Field_Set:
		return verify_step_extra_list(
			st, frame, d.a, 2, op == .Record_Extend || op == .Variant_Field_Set,
		)
	case .Record_Restrict, .Tuple_Get, .Variant_Tag, .Option_Some, .Option_Is_Some,
		.Option_Unwrap, .List_Len, .Ref_New, .Ref_Get:
		demote := op == .Ref_New || op == .Option_Some
		return verify_step_single_child(st, frame, base.Core_Id(d.a), demote)
	case .List_Op:
		if List_Prim_Kind(d.b) == .Push {
			return verify_step_list_push(st, frame)
		}
		if !check_extra_range(mod, d.a, 1) {
			return make_err(.Invalid_Extra_Range, st.fn.id, id)
		}
		return verify_step_extra_list(st, frame, d.a + 1, mod.extra[d.a], false)
	case .Variant_New, .Vector_Op, .Map_Op, .String_Op, .Bytes_Op:
		if !check_extra_range(mod, d.a, 1) {
			return make_err(.Invalid_Extra_Range, st.fn.id, id)
		}
		return verify_step_extra_list(st, frame, d.a + 1, mod.extra[d.a], op == .Variant_New)
	case .List_Get, .List_Concat, .Map_Get, .Ref_Set:
		return verify_step_pair_children(st, frame, base.Core_Id(d.a), base.Core_Id(d.b), op == .Ref_Set)
	case .List_Set:
		return verify_step_list_set(st, frame)
	case .List_Slice, .Map_Set:
		return verify_step_extra_list(st, frame, d.a, 3, op == .Map_Set)
	case .Map_New:
		return verify_step_map_new(st, frame)
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Option_None,
		.Seq, .Let_Bind, .If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str, .Loop_While,
		.Loop_For_Range, .Loop_For_Each, .Loop_Infinite, .Break_Loop, .Continue_Loop,
		.Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally, .Drop_Affine, .Defect_Trap,
		.Closure_New, .Call_Direct, .Call_Indirect, .Call_Extern, .Dict_Make, .Dict_Call,
		.Handler_New, .Handle_Scope, .Perform_Service, .Perform_Fail, .Perform_Control,
		.Resume_Cont, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag, .Async_Prim, .Print_Val,
		.Assert_Cond, .Assert_Eq:
		unreachable()
	}
	return make_ok()
}

@(private = "file")
verify_step_if_branch :: proc(st: ^Verify_State, frame: ^Verify_Frame) -> Verify_Result {
	mod := st.mod
	id := frame.node_id
	d := mod.data[u32(id)]
	if !check_extra_range(mod, d.a, 3) {
		return make_err(.Invalid_Extra_Range, st.fn.id, id)
	}
	if frame.child_idx == 0 {
		frame.child_idx = 1
		return push_verify_node(st, base.Core_Id(mod.extra[d.a]))
	}
	if frame.child_idx == 1 {
		frame.log_mark = st.state_log_len
		frame.branch_mark = st.state_log_len
		frame.saved_epoch = st.multi_shot_epoch
		frame.max_epoch = st.multi_shot_epoch
		frame.child_idx = 2
		return push_verify_node(st, base.Core_Id(mod.extra[d.a + 1]))
	}
	if frame.child_idx == 2 {
		if st.multi_shot_epoch > frame.max_epoch {
			frame.max_epoch = st.multi_shot_epoch
		}
		verify_finish_branch(st, frame.branch_mark)
		st.multi_shot_epoch = frame.saved_epoch
		else_id := base.Core_Id(mod.extra[d.a + 2])
		frame.child_idx = 3
		if else_id != base.INVALID_CORE {
			frame.branch_mark = st.state_log_len
			return push_verify_node(st, else_id)
		}
		verify_join_branches(st, frame.log_mark, frame.max_epoch)
		st.stack_len -= 1
		return make_ok()
	}
	if st.multi_shot_epoch > frame.max_epoch {
		frame.max_epoch = st.multi_shot_epoch
	}
	verify_finish_branch(st, frame.branch_mark)
	verify_join_branches(st, frame.log_mark, frame.max_epoch)
	st.stack_len -= 1
	return make_ok()
}

@(private = "file")
verify_step_switch :: proc(st: ^Verify_State, frame: ^Verify_Frame) -> Verify_Result {
	mod := st.mod
	id := frame.node_id
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	stride: u32 = 3 if op == .Switch_Str else 2
	mul_slots, m_ok := base.checked_mul_u32(d.b, stride)
	total, t_ok := base.checked_add_u32(2, mul_slots)
	if !m_ok || !t_ok || !check_extra_range(mod, d.a, total) {
		return make_err(.Invalid_Extra_Range, st.fn.id, id)
	}
	if frame.child_idx == 0 {
		frame.child_idx = 1
		return push_verify_node(st, base.Core_Id(mod.extra[d.a]))
	}
	if frame.child_idx == 1 {
		frame.log_mark = st.state_log_len
		frame.saved_epoch = st.multi_shot_epoch
		frame.max_epoch = st.multi_shot_epoch
	} else {
		if st.multi_shot_epoch > frame.max_epoch {
			frame.max_epoch = st.multi_shot_epoch
		}
		verify_finish_branch(st, frame.branch_mark)
		st.multi_shot_epoch = frame.saved_epoch
	}
	arm_idx := frame.child_idx - 1
	if arm_idx < d.b {
		pos := d.a + 2 + arm_idx * stride
		if op == .Switch_Int && int(mod.extra[pos]) >= len(mod.int_pool) {
			return make_err(.Invalid_Pool_Index, st.fn.id, id)
		}
		if op == .Switch_Str {
			s_end, s_ok := base.checked_add_u32(mod.extra[pos], mod.extra[pos + 1])
			if !s_ok || int(s_end) > len(mod.str_pool) {
				return make_err(.Invalid_Pool_Index, st.fn.id, id)
			}
		}
		frame.branch_mark = st.state_log_len
		frame.child_idx += 1
		return push_verify_node(st, base.Core_Id(mod.extra[pos + stride - 1]))
	}
	if arm_idx == d.b {
		frame.child_idx += 1
		def_id := base.Core_Id(mod.extra[d.a + 1])
		if def_id != base.INVALID_CORE {
			frame.branch_mark = st.state_log_len
			return push_verify_node(st, def_id)
		}
	}
	verify_join_branches(st, frame.log_mark, frame.max_epoch)
	st.stack_len -= 1
	return make_ok()
}

@(private = "file")
verify_enter_loop_body :: proc(
	st: ^Verify_State,
	frame: ^Verify_Frame,
	body: base.Core_Id,
) -> Verify_Result {
	st.loop_depth += 1
	if len(st.has_multi_shot) > 0 && st.has_multi_shot[u32(frame.node_id)] {
		st.multi_shot_epoch += 1
	}
	frame.log_mark = st.state_log_len
	return push_verify_node(st, body)
}

@(private = "file")
verify_exit_loop_body :: proc(st: ^Verify_State, frame: ^Verify_Frame) -> Verify_Result {
	for i := frame.log_mark; i < st.state_log_len; i += 1 {
		e := st.state_log[i]
		if e.old_prov == .Unique_Owned && !e.old_consumed && st.consumed[e.rel] {
			return make_err(.Unique_In_Place_Use_After_Consume, st.fn.id, frame.node_id)
		}
	}
	st.loop_depth -= 1
	st.stack_len -= 1
	return make_ok()
}

@(private = "file")
verify_step_for_range :: proc(st: ^Verify_State, frame: ^Verify_Frame) -> Verify_Result {
	mod := st.mod
	id := frame.node_id
	d := mod.data[u32(id)]
	if !check_extra_range(mod, d.a, 4) {
		return make_err(.Invalid_Extra_Range, st.fn.id, id)
	}
	rel, loc_ok := is_valid_local_in_fn(st, Local_Id(mod.extra[d.a]))
	if !loc_ok {
		return make_err(.Invalid_Local_Id, st.fn.id, id)
	}
	if frame.child_idx < 2 {
		child := base.Core_Id(mod.extra[d.a + 1 + frame.child_idx])
		frame.child_idx += 1
		return push_verify_node(st, child)
	}
	if frame.child_idx == 2 {
		verify_log_local_change(st, rel)
		st.prov[rel] = .Shared
		st.consumed[rel] = false
		frame.child_idx = 3
		return verify_enter_loop_body(st, frame, base.Core_Id(mod.extra[d.a + 3]))
	}
	return verify_exit_loop_body(st, frame)
}

@(private = "file")
verify_step_for_each :: proc(st: ^Verify_State, frame: ^Verify_Frame) -> Verify_Result {
	mod := st.mod
	id := frame.node_id
	d := mod.data[u32(id)]
	if !check_extra_range(mod, d.a, 3) {
		return make_err(.Invalid_Extra_Range, st.fn.id, id)
	}
	rel, loc_ok := is_valid_local_in_fn(st, Local_Id(mod.extra[d.a]))
	if !loc_ok {
		return make_err(.Invalid_Local_Id, st.fn.id, id)
	}
	if frame.child_idx == 0 {
		frame.child_idx = 1
		return push_verify_node(st, base.Core_Id(mod.extra[d.a + 1]))
	}
	if frame.child_idx == 1 {
		verify_log_local_change(st, rel)
		st.prov[rel] = .Shared
		st.consumed[rel] = false
		frame.child_idx = 2
		return verify_enter_loop_body(st, frame, base.Core_Id(mod.extra[d.a + 2]))
	}
	return verify_exit_loop_body(st, frame)
}

@(private = "file")
verify_step_loops :: proc(st: ^Verify_State, frame: ^Verify_Frame) -> Verify_Result {
	mod := st.mod
	id := frame.node_id
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	switch op {
	case .Loop_While:
		if frame.child_idx == 0 {
			frame.child_idx = 1
			return push_verify_node(st, base.Core_Id(d.a))
		}
		if frame.child_idx == 1 {
			frame.child_idx = 2
			return verify_enter_loop_body(st, frame, base.Core_Id(d.b))
		}
		return verify_exit_loop_body(st, frame)
	case .Loop_For_Range:
		return verify_step_for_range(st, frame)
	case .Loop_For_Each:
		return verify_step_for_each(st, frame)
	case .Loop_Infinite:
		if frame.child_idx == 0 {
			frame.child_idx = 1
			return verify_enter_loop_body(st, frame, base.Core_Id(d.a))
		}
		return verify_exit_loop_body(st, frame)
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New,
		.Record_Get, .Record_Update, .Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get,
		.Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_None, .Option_Some,
		.Option_Is_Some, .Option_Unwrap, .List_New, .List_Get, .List_Set, .List_Len,
		.List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_New, .Map_Get, .Map_Set,
		.Map_Op, .String_Op, .Bytes_Op, .Ref_New, .Ref_Get, .Ref_Set, .Range_New, .Seq,
		.Let_Bind, .If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str, .Break_Loop,
		.Continue_Loop, .Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally,
		.Drop_Affine, .Defect_Trap, .Closure_New, .Call_Direct, .Call_Indirect, .Call_Extern,
		.Dict_Make, .Dict_Call, .Handler_New, .Handle_Scope, .Perform_Service, .Perform_Fail,
		.Perform_Control, .Resume_Cont, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag,
		.Async_Prim, .Print_Val, .Assert_Cond, .Assert_Eq:
		unreachable()
	}
	return make_ok()
}

@(private = "file")
verify_step_try_finally :: proc(st: ^Verify_State, frame: ^Verify_Frame) -> Verify_Result {
	mod := st.mod
	id := frame.node_id
	d := mod.data[u32(id)]
	is_async_cln := .Is_Async_Cleanup in mod.flags[u32(id)]
	if frame.child_idx == 0 {
		st.tail_barrier += 1
		frame.child_idx = 1
		return push_verify_node(st, base.Core_Id(d.a))
	}
	if frame.child_idx == 1 {
		st.tail_barrier -= 1
		if !is_async_cln {
			st.sync_cleanup += 1
		}
		frame.child_idx = 2
		return push_verify_node(st, base.Core_Id(d.b))
	}
	if !is_async_cln {
		st.sync_cleanup -= 1
	}
	st.stack_len -= 1
	return make_ok()
}

@(private = "file")
verify_step_labeled_and_try :: proc(st: ^Verify_State, frame: ^Verify_Frame) -> Verify_Result {
	mod := st.mod
	id := frame.node_id
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	switch op {
	case .Labeled_Block:
		lbl := Label_Id(d.a)
		if lbl == INVALID_LABEL {
			return make_err(.Labeled_Break_Unbound, st.fn.id, id)
		}
		if frame.child_idx == 0 {
			if st.label_len >= MAX_IR_DEPTH {
				return make_err(.Max_Depth_Exceeded, st.fn.id, id)
			}
			st.labels[st.label_len] = lbl
			st.label_len += 1
			frame.child_idx = 1
			return push_verify_node(st, base.Core_Id(d.b))
		}
		st.label_len -= 1
		st.stack_len -= 1
	case .Labeled_Break:
		lbl := Label_Id(d.a)
		found := false
		for i := st.label_len; i > 0; i -= 1 {
			if st.labels[i - 1] == lbl {
				found = true
				break
			}
		}
		if lbl == INVALID_LABEL || !found {
			return make_err(.Labeled_Break_Unbound, st.fn.id, id)
		}
		if frame.child_idx == 0 && base.Core_Id(d.b) != base.INVALID_CORE {
			frame.child_idx = 1
			return push_verify_node(st, base.Core_Id(d.b))
		}
		st.stack_len -= 1
	case .Try_Finally:
		return verify_step_try_finally(st, frame)
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New,
		.Record_Get, .Record_Update, .Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get,
		.Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_None, .Option_Some,
		.Option_Is_Some, .Option_Unwrap, .List_New, .List_Get, .List_Set, .List_Len,
		.List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_New, .Map_Get, .Map_Set,
		.Map_Op, .String_Op, .Bytes_Op, .Ref_New, .Ref_Get, .Ref_Set, .Range_New, .Seq,
		.Let_Bind, .If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str, .Loop_While,
		.Loop_For_Range, .Loop_For_Each, .Loop_Infinite, .Break_Loop, .Continue_Loop,
		.Return_Val, .Drop_Affine, .Defect_Trap, .Closure_New, .Call_Direct, .Call_Indirect,
		.Call_Extern, .Dict_Make, .Dict_Call, .Handler_New, .Handle_Scope, .Perform_Service,
		.Perform_Fail, .Perform_Control, .Resume_Cont, .Error_Wrap, .Error_Unwrap,
		.Error_Match_Tag, .Async_Prim, .Print_Val, .Assert_Cond, .Assert_Eq:
		unreachable()
	}
	return make_ok()
}

@(private = "file")
verify_step_drop_affine :: proc(st: ^Verify_State, frame: ^Verify_Frame) -> Verify_Result {
	mod := st.mod
	id := frame.node_id
	d := mod.data[u32(id)]
	if !check_extra_range(mod, d.a, 2) {
		return make_err(.Invalid_Extra_Range, st.fn.id, id)
	}
	if _, ok := is_valid_local_in_fn(st, Local_Id(mod.extra[d.a])); !ok {
		return make_err(.Invalid_Local_Id, st.fn.id, id)
	}
	guard_loc := Local_Id(mod.extra[d.a + 1])
	if guard_loc != INVALID_LOCAL {
		if _, ok := is_valid_local_in_fn(st, guard_loc); !ok {
			return make_err(.Invalid_Local_Id, st.fn.id, id)
		}
	}
	close_fn := base.Func_Id(d.b)
	if close_fn != base.INVALID_FUNC {
		if !is_valid_func_id(mod, close_fn) {
			return make_err(.Invalid_Func_Id, st.fn.id, id)
		}
		cf := mod.funcs[u32(close_fn)]
		if .Async in cf.effect_flags {
			return make_err(.Async_In_Cleanup, st.fn.id, id)
		}
		if cf.params_len != 1 {
			return make_err(.Invalid_Drop_Close_Fn, st.fn.id, id)
		}
	}
	st.stack_len -= 1
	return make_ok()
}

@(private = "file")
verify_step_control :: proc(st: ^Verify_State, frame: ^Verify_Frame) -> Verify_Result {
	mod := st.mod
	id := frame.node_id
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	switch op {
	case .Seq:
		return verify_step_extra_list(st, frame, d.a, d.b, false)
	case .If_Branch:
		return verify_step_if_branch(st, frame)
	case .Switch_Tag, .Switch_Int, .Switch_Str:
		return verify_step_switch(st, frame)
	case .Loop_While, .Loop_For_Range, .Loop_For_Each, .Loop_Infinite:
		return verify_step_loops(st, frame)
	case .Break_Loop:
		if st.loop_depth == 0 {
			return make_err(.Break_Outside_Loop, st.fn.id, id)
		}
		if frame.child_idx == 0 && base.Core_Id(d.a) != base.INVALID_CORE {
			frame.child_idx = 1
			return push_verify_node(st, base.Core_Id(d.a))
		}
		st.stack_len -= 1
	case .Continue_Loop:
		if st.loop_depth == 0 {
			return make_err(.Continue_Outside_Loop, st.fn.id, id)
		}
		st.stack_len -= 1
	case .Return_Val:
		return verify_step_single_child(st, frame, base.Core_Id(d.a))
	case .Labeled_Block, .Labeled_Break, .Try_Finally:
		return verify_step_labeled_and_try(st, frame)
	case .Drop_Affine:
		return verify_step_drop_affine(st, frame)
	case .Defect_Trap:
		if frame.child_idx == 0 && base.Core_Id(d.b) != base.INVALID_CORE {
			frame.child_idx = 1
			return push_verify_node(st, base.Core_Id(d.b))
		}
		st.stack_len -= 1
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New,
		.Record_Get, .Record_Update, .Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get,
		.Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_None, .Option_Some,
		.Option_Is_Some, .Option_Unwrap, .List_New, .List_Get, .List_Set, .List_Len,
		.List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_New, .Map_Get, .Map_Set,
		.Map_Op, .String_Op, .Bytes_Op, .Ref_New, .Ref_Get, .Ref_Set, .Range_New, .Let_Bind,
		.Closure_New, .Call_Direct, .Call_Indirect, .Call_Extern, .Dict_Make, .Dict_Call,
		.Handler_New, .Handle_Scope, .Perform_Service, .Perform_Fail, .Perform_Control,
		.Resume_Cont, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag, .Async_Prim, .Print_Val,
		.Assert_Cond, .Assert_Eq:
		unreachable()
	}
	return make_ok()
}

@(private = "file")
verify_step_call_direct :: proc(st: ^Verify_State, frame: ^Verify_Frame) -> Verify_Result {
	mod := st.mod
	id := frame.node_id
	d := mod.data[u32(id)]
	if !is_valid_func_id(mod, base.Func_Id(d.b)) {
		return make_err(.Invalid_Func_Id, st.fn.id, id)
	}
	if !check_extra_range(mod, d.a, 2) {
		return make_err(.Invalid_Extra_Range, st.fn.id, id)
	}
	callee := mod.funcs[d.b]
	arg_count := mod.extra[d.a]
	cap_count := mod.extra[d.a + 1]
	if arg_count != u32(callee.params_len) {
		return make_err(.Call_Arity_Mismatch, st.fn.id, id)
	}
	if cap_count != u32(callee.cap_params_len) {
		return make_err(.Call_Cap_Arity_Mismatch, st.fn.id, id)
	}
	if st.sync_cleanup > 0 && .Async in callee.effect_flags {
		return make_err(.Async_In_Cleanup, st.fn.id, id)
	}
	sum, s_ok := base.checked_add_u32(arg_count, cap_count)
	if !s_ok || !check_extra_range(mod, d.a + 2, sum) {
		return make_err(.Invalid_Extra_Range, st.fn.id, id)
	}
	if frame.child_idx < sum {
		child := base.Core_Id(mod.extra[d.a + 2 + frame.child_idx])
		frame.child_idx += 1
		return push_verify_node(st, child)
	}
	if .Multi_Shot in callee.effect_flags || .Multi_Shot in mod.eff_flags[u32(id)] {
		st.multi_shot_epoch += 1
	}
	st.stack_len -= 1
	return make_ok()
}

@(private = "file")
verify_step_call_indirect_or_dict :: proc(
	st: ^Verify_State,
	frame: ^Verify_Frame,
	is_indirect: bool,
) -> Verify_Result {
	mod := st.mod
	id := frame.node_id
	d := mod.data[u32(id)]
	if !check_extra_range(mod, d.a, 2) {
		return make_err(.Invalid_Extra_Range, st.fn.id, id)
	}
	sum := mod.extra[d.a + 1]
	if is_indirect {
		s, s_ok := base.checked_add_u32(d.b, sum)
		if !s_ok {
			return make_err(.Invalid_Extra_Range, st.fn.id, id)
		}
		sum = s
	}
	if !check_extra_range(mod, d.a + 2, sum) {
		return make_err(.Invalid_Extra_Range, st.fn.id, id)
	}
	if frame.child_idx == 0 {
		frame.child_idx = 1
		return push_verify_node(st, base.Core_Id(mod.extra[d.a]))
	}
	if frame.child_idx - 1 < sum {
		child := base.Core_Id(mod.extra[d.a + 2 + frame.child_idx - 1])
		frame.child_idx += 1
		return push_verify_node(st, child)
	}
	if .Multi_Shot in mod.eff_flags[u32(id)] {
		st.multi_shot_epoch += 1
	}
	st.stack_len -= 1
	return make_ok()
}

@(private = "file")
verify_step_calls :: proc(st: ^Verify_State, frame: ^Verify_Frame) -> Verify_Result {
	mod := st.mod
	id := frame.node_id
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	switch op {
	case .Closure_New:
		if !is_valid_func_id(mod, base.Func_Id(d.b)) {
			return make_err(.Invalid_Func_Id, st.fn.id, id)
		}
		if !check_extra_range(mod, d.a, 2) {
			return make_err(.Invalid_Extra_Range, st.fn.id, id)
		}
		return verify_step_extra_list(st, frame, d.a + 2, mod.extra[d.a + 1], true)
	case .Call_Direct:
		return verify_step_call_direct(st, frame)
	case .Call_Indirect:
		return verify_step_call_indirect_or_dict(st, frame, true)
	case .Call_Extern:
		if d.b == 0 || int(d.b) >= len(mod.externs) {
			return make_err(.Invalid_Extern_Id, st.fn.id, id)
		}
		ext := mod.externs[d.b]
		if st.sync_cleanup > 0 && .Async in ext.effect_flags {
			return make_err(.Async_In_Cleanup, st.fn.id, id)
		}
		if !check_extra_range(mod, d.a, 1) {
			return make_err(.Invalid_Extra_Range, st.fn.id, id)
		}
		arg_count := mod.extra[d.a]
		if arg_count != u32(ext.params_len) {
			return make_err(.Call_Arity_Mismatch, st.fn.id, id)
		}
		return verify_step_extra_list(st, frame, d.a + 1, arg_count, false)
	case .Dict_Make:
		if !check_extra_range(mod, d.a, d.b) {
			return make_err(.Invalid_Extra_Range, st.fn.id, id)
		}
		for i := u32(0); i < d.b; i += 1 {
			if !is_valid_func_id(mod, base.Func_Id(mod.extra[d.a + i])) {
				return make_err(.Invalid_Func_Id, st.fn.id, id)
			}
		}
		st.stack_len -= 1
	case .Dict_Call:
		return verify_step_call_indirect_or_dict(st, frame, false)
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New,
		.Record_Get, .Record_Update, .Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get,
		.Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_None, .Option_Some,
		.Option_Is_Some, .Option_Unwrap, .List_New, .List_Get, .List_Set, .List_Len,
		.List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_New, .Map_Get, .Map_Set,
		.Map_Op, .String_Op, .Bytes_Op, .Ref_New, .Ref_Get, .Ref_Set, .Range_New, .Seq,
		.Let_Bind, .If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str, .Loop_While,
		.Loop_For_Range, .Loop_For_Each, .Loop_Infinite, .Break_Loop, .Continue_Loop,
		.Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally, .Drop_Affine, .Defect_Trap,
		.Handler_New, .Handle_Scope, .Perform_Service, .Perform_Fail, .Perform_Control,
		.Resume_Cont, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag, .Async_Prim, .Print_Val,
		.Assert_Cond, .Assert_Eq:
		unreachable()
	}
	return make_ok()
}

@(private = "file")
verify_control_abi :: proc(st: ^Verify_State, id: base.Core_Id, is_resume: bool) -> Verify_Result {
	if !st.has_fn {
		return make_err(.Control_Op_Without_Control_Effect, st.fn.id, id)
	}
	fn_eff := st.fn.effect_flags
	node_eff := st.mod.eff_flags[u32(id)]
	if is_resume {
		if !is_resumable_effects(fn_eff) {
			return make_err(.Control_Op_Without_Control_Effect, st.fn.id, id)
		}
		if st.fn.abi_mode != .Cps && st.fn.abi_mode != .Async_Cps {
			return make_err(.Control_Op_Invalid_Abi_Mode, st.fn.id, id)
		}
		return make_ok()
	}
	if !is_control_effects(fn_eff) {
		return make_err(.Control_Op_Without_Control_Effect, st.fn.id, id)
	}
	needs_cps := is_resumable_effects(fn_eff) || is_resumable_effects(node_eff)
	if needs_cps {
		if st.fn.abi_mode != .Cps && st.fn.abi_mode != .Async_Cps {
			return make_err(.Control_Op_Invalid_Abi_Mode, st.fn.id, id)
		}
		if .Async in fn_eff && st.fn.abi_mode != .Async_Cps {
			return make_err(.Control_Op_Invalid_Abi_Mode, st.fn.id, id)
		}
	}
	return make_ok()
}

@(private = "file")
verify_step_handle_scope :: proc(st: ^Verify_State, frame: ^Verify_Frame) -> Verify_Result {
	mod := st.mod
	id := frame.node_id
	d := mod.data[u32(id)]
	if !check_extra_range(mod, d.a, 2) {
		return make_err(.Invalid_Extra_Range, st.fn.id, id)
	}
	bind_count := mod.extra[d.a + 1]
	mul_slots, m_ok := base.checked_mul_u32(bind_count, 2)
	total, t_ok := base.checked_add_u32(3, mul_slots)
	if !m_ok || !t_ok || !check_extra_range(mod, d.a, total) {
		return make_err(.Invalid_Extra_Range, st.fn.id, id)
	}
	ret_fn := base.Func_Id(mod.extra[d.a + 2 + mul_slots])
	if ret_fn != base.INVALID_FUNC && !is_valid_func_id(mod, ret_fn) {
		return make_err(.Invalid_Func_Id, st.fn.id, id)
	}
	if frame.child_idx < bind_count {
		pos := d.a + 2 + frame.child_idx * 2
		if _, ok := is_valid_local_in_fn(st, Local_Id(mod.extra[pos])); !ok {
			return make_err(.Invalid_Local_Id, st.fn.id, id)
		}
		frame.child_idx += 1
		return push_verify_node(st, base.Core_Id(mod.extra[pos + 1]))
	}
	if frame.child_idx == bind_count {
		st.tail_barrier += 1
		frame.child_idx += 1
		return push_verify_node(st, base.Core_Id(mod.extra[d.a]))
	}
	st.tail_barrier -= 1
	st.stack_len -= 1
	return make_ok()
}

@(private = "file")
verify_step_perform_control :: proc(st: ^Verify_State, frame: ^Verify_Frame) -> Verify_Result {
	mod := st.mod
	id := frame.node_id
	d := mod.data[u32(id)]
	if res := verify_control_abi(st, id, false); !res.ok {
		return res
	}
	if !check_extra_range(mod, d.a, 2) {
		return make_err(.Invalid_Extra_Range, st.fn.id, id)
	}
	if _, ok := is_valid_local_in_fn(st, Local_Id(mod.extra[d.a])); !ok {
		return make_err(.Invalid_Local_Id, st.fn.id, id)
	}
	arg_count := mod.extra[d.a + 1]
	if !check_extra_range(mod, d.a + 2, arg_count) {
		return make_err(.Invalid_Extra_Range, st.fn.id, id)
	}
	if frame.child_idx < arg_count {
		child := base.Core_Id(mod.extra[d.a + 2 + frame.child_idx])
		frame.child_idx += 1
		return push_verify_node(st, child)
	}
	if .Multi_Shot in mod.eff_flags[u32(id)] || .Multi_Shot in st.fn.effect_flags {
		st.multi_shot_epoch += 1
	}
	st.stack_len -= 1
	return make_ok()
}

@(private = "file")
verify_step_asserts :: proc(st: ^Verify_State, frame: ^Verify_Frame) -> Verify_Result {
	mod := st.mod
	id := frame.node_id
	d := mod.data[u32(id)]
	if mod.ops[u32(id)] == .Assert_Cond {
		if frame.child_idx == 0 {
			frame.child_idx = 1
			return push_verify_node(st, base.Core_Id(d.a))
		}
		if frame.child_idx == 1 && base.Core_Id(d.b) != base.INVALID_CORE {
			frame.child_idx = 2
			return push_verify_node(st, base.Core_Id(d.b))
		}
		st.stack_len -= 1
		return make_ok()
	}
	if !check_extra_range(mod, d.a, 3) {
		return make_err(.Invalid_Extra_Range, st.fn.id, id)
	}
	if frame.child_idx < 2 {
		child := base.Core_Id(mod.extra[d.a + frame.child_idx])
		frame.child_idx += 1
		return push_verify_node(st, child)
	}
	if frame.child_idx == 2 && base.Core_Id(mod.extra[d.a + 2]) != base.INVALID_CORE {
		frame.child_idx = 3
		return push_verify_node(st, base.Core_Id(mod.extra[d.a + 2]))
	}
	st.stack_len -= 1
	return make_ok()
}

@(private = "file")
verify_step_effects_and_misc :: proc(st: ^Verify_State, frame: ^Verify_Frame) -> Verify_Result {
	mod := st.mod
	id := frame.node_id
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	switch op {
	case .Handler_New:
		if d.b == 0 || int(d.b) >= len(mod.handlers) {
			return make_err(.Invalid_Handler_Id, st.fn.id, id)
		}
		if !check_extra_range(mod, d.a, 1) {
			return make_err(.Invalid_Extra_Range, st.fn.id, id)
		}
		return verify_step_extra_list(st, frame, d.a + 1, mod.extra[d.a], true)
	case .Handle_Scope:
		return verify_step_handle_scope(st, frame)
	case .Perform_Service:
		if !check_extra_range(mod, d.a, 2) {
			return make_err(.Invalid_Extra_Range, st.fn.id, id)
		}
		if _, ok := is_valid_local_in_fn(st, Local_Id(mod.extra[d.a])); !ok {
			return make_err(.Invalid_Local_Id, st.fn.id, id)
		}
		return verify_step_extra_list(st, frame, d.a + 2, mod.extra[d.a + 1], false)
	case .Perform_Fail:
		if !is_valid_type_id(mod, base.Type_Id(d.b)) {
			return make_err(.Invalid_Type_Id, st.fn.id, id)
		}
		return verify_step_single_child(st, frame, base.Core_Id(d.a))
	case .Perform_Control:
		return verify_step_perform_control(st, frame)
	case .Resume_Cont:
		if res := verify_control_abi(st, id, true); !res.ok {
			return res
		}
		if _, ok := is_valid_local_in_fn(st, Local_Id(d.a)); !ok {
			return make_err(.Invalid_Local_Id, st.fn.id, id)
		}
		if frame.child_idx == 0 {
			frame.child_idx = 1
			return push_verify_node(st, base.Core_Id(d.b))
		}
		if .Multi_Shot in mod.eff_flags[u32(id)] || .Multi_Shot in st.fn.effect_flags {
			st.multi_shot_epoch += 1
		}
		st.stack_len -= 1
	case .Async_Prim:
		if !check_extra_range(mod, d.a, 1) {
			return make_err(.Invalid_Extra_Range, st.fn.id, id)
		}
		return verify_step_extra_list(st, frame, d.a + 1, mod.extra[d.a], false)
	case .Assert_Cond, .Assert_Eq:
		return verify_step_asserts(st, frame)
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New,
		.Record_Get, .Record_Update, .Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get,
		.Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_None, .Option_Some,
		.Option_Is_Some, .Option_Unwrap, .List_New, .List_Get, .List_Set, .List_Len,
		.List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_New, .Map_Get, .Map_Set,
		.Map_Op, .String_Op, .Bytes_Op, .Ref_New, .Ref_Get, .Ref_Set, .Range_New, .Seq,
		.Let_Bind, .If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str, .Loop_While,
		.Loop_For_Range, .Loop_For_Each, .Loop_Infinite, .Break_Loop, .Continue_Loop,
		.Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally, .Drop_Affine, .Defect_Trap,
		.Closure_New, .Call_Direct, .Call_Indirect, .Call_Extern, .Dict_Make, .Dict_Call,
		.Error_Wrap, .Error_Unwrap, .Error_Match_Tag, .Print_Val:
		unreachable()
	}
	return make_ok()
}

@(private = "file")
verify_step_frame :: proc(st: ^Verify_State, frame: ^Verify_Frame) -> Verify_Result {
	op := st.mod.ops[u32(frame.node_id)]
	switch op {
	case .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String, .Const_Bytes,
		.Local_Get, .Global_Ref, .Fn_Ref, .Option_None:
		return verify_step_const_leaf(st, frame)
	case .Local_Set, .Let_Bind, .Unary_Op, .Binary_Op, .String_Concat, .String_Format,
		.Show_Value, .Eq_Value, .Compare_Value, .Print_Val, .Error_Wrap, .Error_Unwrap,
		.Error_Match_Tag:
		return verify_step_prim_ops(st, frame)
	case .Record_New, .Record_Get, .Record_Update, .Record_Extend, .Record_Restrict,
		.Tuple_New, .Tuple_Get, .Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set,
		.Option_Some,
		.Option_Is_Some, .Option_Unwrap, .List_New, .List_Get, .List_Set, .List_Len,
		.List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_New, .Map_Get, .Map_Set,
		.Map_Op, .String_Op, .Bytes_Op, .Ref_New, .Ref_Get, .Ref_Set, .Range_New:
		return verify_step_agg_and_coll(st, frame)
	case .Seq, .If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str, .Loop_While,
		.Loop_For_Range, .Loop_For_Each, .Loop_Infinite, .Break_Loop, .Continue_Loop,
		.Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally, .Drop_Affine, .Defect_Trap:
		return verify_step_control(st, frame)
	case .Closure_New, .Call_Direct, .Call_Indirect, .Call_Extern, .Dict_Make, .Dict_Call:
		return verify_step_calls(st, frame)
	case .Handler_New, .Handle_Scope, .Perform_Service, .Perform_Fail, .Perform_Control,
		.Resume_Cont, .Async_Prim, .Assert_Cond, .Assert_Eq:
		return verify_step_effects_and_misc(st, frame)
	case .Invalid:
		return make_err(.Invalid_Op, st.fn.id, frame.node_id)
	}
	unreachable()
}

@(private = "package")
module_has_any_multi_shot :: proc(mod: ^Core_Module) -> bool {
	for i := 1; i < len(mod.funcs); i += 1 {
		if .Multi_Shot in mod.funcs[i].effect_flags {
			return true
		}
	}
	for i := 1; i < len(mod.eff_flags); i += 1 {
		if .Multi_Shot in mod.eff_flags[i] {
			return true
		}
	}
	return false
}

@(private = "package")
node_is_direct_multi_shot :: proc(mod: ^Core_Module, id: base.Core_Id) -> bool {
	if !is_valid_core_id(mod, id) {
		return false
	}
	idx := u32(id)
	if .Multi_Shot in mod.eff_flags[idx] {
		return true
	}
	if mod.ops[idx] == .Call_Direct {
		fn_id := base.Func_Id(mod.data[idx].b)
		if is_valid_func_id(mod, fn_id) && .Multi_Shot in mod.funcs[u32(fn_id)].effect_flags {
			return true
		}
	}
	return false
}

@(private = "package")
get_next_child_for_scan :: proc(
	mod: ^Core_Module,
	id: base.Core_Id,
	idx: u32,
) -> (base.Core_Id, bool) {
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	switch op {
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Global_Ref, .Fn_Ref, .Option_None, .Continue_Loop,
		.Drop_Affine, .Dict_Make:
		return base.INVALID_CORE, false
	case .Local_Set, .Let_Bind, .Unary_Op, .Labeled_Block, .Resume_Cont:
		if idx == 0 {
			return base.Core_Id(d.b), true
		}
		return base.INVALID_CORE, false
	case .String_Format, .Show_Value, .Record_Restrict, .Tuple_Get, .Variant_Tag,
		.Option_Some, .Option_Is_Some, .Option_Unwrap, .List_Len, .Ref_New, .Ref_Get,
		.Loop_Infinite, .Return_Val, .Perform_Fail, .Error_Wrap, .Error_Unwrap,
		.Error_Match_Tag, .Print_Val:
		if idx == 0 {
			return base.Core_Id(d.a), true
		}
		return base.INVALID_CORE, false
	case .Break_Loop:
		if idx == 0 && base.Core_Id(d.a) != base.INVALID_CORE {
			return base.Core_Id(d.a), true
		}
		return base.INVALID_CORE, false
	case .Labeled_Break, .Defect_Trap:
		if idx == 0 && base.Core_Id(d.b) != base.INVALID_CORE {
			return base.Core_Id(d.b), true
		}
		return base.INVALID_CORE, false
	case .Eq_Value, .Compare_Value, .List_Get, .List_Concat, .Map_Get, .Ref_Set,
		.Loop_While, .Try_Finally:
		if idx == 0 {
			return base.Core_Id(d.a), true
		}
		if idx == 1 {
			return base.Core_Id(d.b), true
		}
		return base.INVALID_CORE, false
	case .Assert_Cond:
		if idx == 0 {
			return base.Core_Id(d.a), true
		}
		if idx == 1 && base.Core_Id(d.b) != base.INVALID_CORE {
			return base.Core_Id(d.b), true
		}
		return base.INVALID_CORE, false
	case .Binary_Op, .Record_Extend, .Range_New, .Record_Get, .Variant_Field, .Variant_Field_Set,
		.Record_Update,
		.String_Concat, .Record_New, .Tuple_New, .List_New, .Seq, .Variant_New, .List_Op,
		.Vector_Op, .Map_Op, .String_Op, .Bytes_Op, .List_Set, .List_Slice, .Map_Set,
		.Map_New, .If_Branch, .Assert_Eq:
		return get_extra_child_data_ops(mod, id, idx)
	case .Switch_Tag, .Switch_Int, .Switch_Str, .Loop_For_Range, .Loop_For_Each, .Closure_New,
		.Call_Direct, .Call_Indirect, .Call_Extern, .Dict_Call, .Handler_New, .Handle_Scope,
		.Perform_Service, .Perform_Control, .Async_Prim:
		return get_extra_child_ctrl_ops(mod, id, idx)
	}
	unreachable()
}

@(private = "file")
get_extra_child_data_ops :: proc(
	mod: ^Core_Module,
	id: base.Core_Id,
	idx: u32,
) -> (base.Core_Id, bool) {
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	switch op {
	case .Record_Get, .Variant_Field:
		if idx == 0 && check_extra_range(mod, d.a, 2) {
			return base.Core_Id(mod.extra[d.a]), true
		}
	case .Binary_Op, .Record_Extend, .Range_New, .Variant_Field_Set:
		if idx < 2 && check_extra_range(mod, d.a, 2) {
			return base.Core_Id(mod.extra[d.a + idx]), true
		}
	case .List_Set, .List_Slice, .Map_Set:
		if idx < 3 && check_extra_range(mod, d.a, 3) {
			return base.Core_Id(mod.extra[d.a + idx]), true
		}
	case .If_Branch, .Assert_Eq:
		if idx < 3 && check_extra_range(mod, d.a, 3) {
			c := base.Core_Id(mod.extra[d.a + idx])
			if idx == 2 && c == base.INVALID_CORE {
				return base.INVALID_CORE, false
			}
			return c, true
		}
	case .String_Concat, .Record_New, .Tuple_New, .List_New, .Seq:
		if idx < d.b && check_extra_range(mod, d.a, d.b) {
			return base.Core_Id(mod.extra[d.a + idx]), true
		}
	case .Record_Update:
		mul_s, m_ok := base.checked_mul_u32(d.b, 3)
		tot, t_ok := base.checked_add_u32(1, mul_s)
		if m_ok && t_ok && check_extra_range(mod, d.a, tot) {
			if idx == 0 {
				return base.Core_Id(mod.extra[d.a]), true
			}
			if idx - 1 < d.b {
				return base.Core_Id(mod.extra[d.a + 1 + (idx - 1) * 3 + 2]), true
			}
		}
	case .Variant_New, .List_Op, .Vector_Op, .Map_Op, .String_Op, .Bytes_Op:
		if check_extra_range(mod, d.a, 1) {
			cnt := mod.extra[d.a]
			if idx < cnt && check_extra_range(mod, d.a + 1, cnt) {
				return base.Core_Id(mod.extra[d.a + 1 + idx]), true
			}
		}
	case .Map_New:
		mul_s, m_ok := base.checked_mul_u32(d.b, 2)
		if m_ok && idx < mul_s && check_extra_range(mod, d.a + 1, mul_s) {
			return base.Core_Id(mod.extra[d.a + 1 + idx]), true
		}
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .String_Format,
		.Show_Value, .Eq_Value, .Compare_Value, .Record_Restrict, .Tuple_Get, .Variant_Tag,
		.Option_None, .Option_Some, .Option_Is_Some, .Option_Unwrap, .List_Get, .List_Len,
		.List_Concat, .Map_Get, .Ref_New, .Ref_Get, .Ref_Set, .Let_Bind, .Switch_Tag,
		.Switch_Int, .Switch_Str, .Loop_While, .Loop_For_Range, .Loop_For_Each, .Loop_Infinite,
		.Break_Loop, .Continue_Loop, .Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally,
		.Drop_Affine, .Defect_Trap, .Closure_New, .Call_Direct, .Call_Indirect, .Call_Extern,
		.Dict_Make, .Dict_Call, .Handler_New, .Handle_Scope, .Perform_Service, .Perform_Fail,
		.Perform_Control, .Resume_Cont, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag,
		.Async_Prim, .Print_Val, .Assert_Cond:
		return base.INVALID_CORE, false
	}
	return base.INVALID_CORE, false
}

@(private = "file")
get_extra_child_switch_or_handle :: proc(
	mod: ^Core_Module,
	op: Core_Op,
	d: Core_Node_Data,
	idx: u32,
) -> (base.Core_Id, bool) {
	if op == .Handle_Scope {
		if check_extra_range(mod, d.a, 2) {
			bc := mod.extra[d.a + 1]
			mul_s, m_ok := base.checked_mul_u32(bc, 2)
			tot, t_ok := base.checked_add_u32(3, mul_s)
			if m_ok && t_ok && check_extra_range(mod, d.a, tot) {
				if idx < bc {
					return base.Core_Id(mod.extra[d.a + 2 + idx * 2 + 1]), true
				}
				if idx == bc {
					return base.Core_Id(mod.extra[d.a]), true
				}
			}
		}
		return base.INVALID_CORE, false
	}
	stride: u32 = 3 if op == .Switch_Str else 2
	mul_s, m_ok := base.checked_mul_u32(d.b, stride)
	tot, t_ok := base.checked_add_u32(2, mul_s)
	if m_ok && t_ok && check_extra_range(mod, d.a, tot) {
		if idx == 0 {
			return base.Core_Id(mod.extra[d.a]), true
		}
		if idx - 1 < d.b {
			return base.Core_Id(mod.extra[d.a + 2 + (idx - 1) * stride + stride - 1]), true
		}
		if idx - 1 == d.b {
			def_id := base.Core_Id(mod.extra[d.a + 1])
			if def_id != base.INVALID_CORE {
				return def_id, true
			}
		}
	}
	return base.INVALID_CORE, false
}

@(private = "file")
get_extra_child_indirect_call :: proc(
	mod: ^Core_Module,
	op: Core_Op,
	d: Core_Node_Data,
	idx: u32,
) -> (base.Core_Id, bool) {
	if !check_extra_range(mod, d.a, 2) {
		return base.INVALID_CORE, false
	}
	cnt := mod.extra[d.a + 1]
	if op == .Call_Indirect {
		s, ok := base.checked_add_u32(d.b, cnt)
		if !ok {
			return base.INVALID_CORE, false
		}
		cnt = s
	}
	if idx == 0 {
		return base.Core_Id(mod.extra[d.a]), true
	}
	if idx - 1 < cnt && check_extra_range(mod, d.a + 2, cnt) {
		return base.Core_Id(mod.extra[d.a + 2 + idx - 1]), true
	}
	return base.INVALID_CORE, false
}

@(private = "file")
get_extra_child_ctrl_ops :: proc(
	mod: ^Core_Module,
	id: base.Core_Id,
	idx: u32,
) -> (base.Core_Id, bool) {
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	switch op {
	case .Switch_Tag, .Switch_Int, .Switch_Str, .Handle_Scope:
		return get_extra_child_switch_or_handle(mod, op, d, idx)
	case .Loop_For_Range:
		if idx < 3 && check_extra_range(mod, d.a, 4) {
			return base.Core_Id(mod.extra[d.a + 1 + idx]), true
		}
	case .Loop_For_Each:
		if idx < 2 && check_extra_range(mod, d.a, 3) {
			return base.Core_Id(mod.extra[d.a + 1 + idx]), true
		}
	case .Call_Extern, .Handler_New, .Async_Prim:
		if check_extra_range(mod, d.a, 1) {
			cnt := mod.extra[d.a]
			if idx < cnt && check_extra_range(mod, d.a + 1, cnt) {
				return base.Core_Id(mod.extra[d.a + 1 + idx]), true
			}
		}
	case .Closure_New, .Perform_Service, .Perform_Control:
		if check_extra_range(mod, d.a, 2) {
			cnt := mod.extra[d.a + 1]
			if idx < cnt && check_extra_range(mod, d.a + 2, cnt) {
				return base.Core_Id(mod.extra[d.a + 2 + idx]), true
			}
		}
	case .Call_Direct:
		if check_extra_range(mod, d.a, 2) {
			sum, s_ok := base.checked_add_u32(mod.extra[d.a], mod.extra[d.a + 1])
			if s_ok && idx < sum && check_extra_range(mod, d.a + 2, sum) {
				return base.Core_Id(mod.extra[d.a + 2 + idx]), true
			}
		}
	case .Call_Indirect, .Dict_Call:
		return get_extra_child_indirect_call(mod, op, d, idx)
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New,
		.Record_Get, .Record_Update, .Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get,
		.Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_None, .Option_Some,
		.Option_Is_Some, .Option_Unwrap, .List_New, .List_Get, .List_Set, .List_Len,
		.List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_New, .Map_Get, .Map_Set,
		.Map_Op, .String_Op, .Bytes_Op, .Ref_New, .Ref_Get, .Ref_Set, .Range_New, .Seq,
		.Let_Bind, .If_Branch, .Loop_While, .Loop_Infinite, .Break_Loop, .Continue_Loop,
		.Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally, .Drop_Affine, .Defect_Trap,
		.Dict_Make, .Perform_Fail, .Resume_Cont, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag,
		.Print_Val, .Assert_Cond, .Assert_Eq:
		return base.INVALID_CORE, false
	}
	return base.INVALID_CORE, false
}

@(private = "file")
scan_multi_shot_subtree :: proc(
	st: ^Verify_State,
	root: base.Core_Id,
) -> Verify_Result {
	st.stack_len = 0
	if !is_valid_core_id(st.mod, root) {
		return make_err(.Invalid_Core_Id, st.fn.id, root)
	}
	st.stack[0] = Verify_Frame{node_id = root, child_idx = 0}
	st.stack_len = 1
	for st.stack_len > 0 {
		frame := &st.stack[st.stack_len - 1]
		cur := frame.node_id
		if frame.child_idx == 0 {
			st.has_multi_shot[u32(cur)] = node_is_direct_multi_shot(st.mod, cur)
		}
		child, has_child := get_next_child_for_scan(st.mod, cur, frame.child_idx)
		if has_child {
			frame.child_idx += 1
			if !is_valid_core_id(st.mod, child) {
				return make_err(.Invalid_Core_Id, st.fn.id, child)
			}
			if st.stack_len >= MAX_IR_DEPTH {
				return make_err(.Max_Depth_Exceeded, st.fn.id, child)
			}
			st.stack[st.stack_len] = Verify_Frame{node_id = child, child_idx = 0}
			st.stack_len += 1
		} else {
			ms := st.has_multi_shot[u32(cur)]
			st.stack_len -= 1
			if ms && st.stack_len > 0 {
				parent := st.stack[st.stack_len - 1].node_id
				st.has_multi_shot[u32(parent)] = true
			}
		}
	}
	return make_ok()
}

@(private = "file")
verify_expr_tree :: proc(st: ^Verify_State, root: base.Core_Id) -> Verify_Result {
	if len(st.has_multi_shot) > 0 {
		if res := scan_multi_shot_subtree(st, root); !res.ok {
			return res
		}
	}
	st.stack_len = 0
	st.label_len = 0
	st.loop_depth = 0
	st.sync_cleanup = 0
	st.tail_barrier = 0
	st.multi_shot_epoch = 0
	st.state_log_len = 0
	if res := push_verify_node(st, root); !res.ok {
		return res
	}
	for st.stack_len > 0 {
		frame := &st.stack[st.stack_len - 1]
		if frame.child_idx == 0 {
			if res := verify_node_header(st, frame.node_id); !res.ok {
				return res
			}
		}
		if res := verify_step_frame(st, frame); !res.ok {
			return res
		}
	}
	return make_ok()
}

@(private = "file")
init_func_local_state :: proc(st: ^Verify_State, fn: Core_Func) {
	for i := u32(0); i < u32(fn.locals_len); i += 1 {
		loc_idx := fn.locals_start + i
		st.consumed[i] = false
		st.def_epoch[i] = 0
		if loc_idx >= fn.params_start && loc_idx < fn.params_start + u32(fn.params_len) {
			if st.mod.locals[loc_idx].ownership == .Sink {
				st.prov[i] = .Unique_Owned
			} else {
				st.prov[i] = .Shared
			}
		} else if loc_idx >= fn.cap_params_start &&
			loc_idx < fn.cap_params_start + u32(fn.cap_params_len) {
			st.prov[i] = .Shared
		} else {
			st.prov[i] = .Uninit
		}
	}
}

@(private = "file")
verify_init_scratch :: proc(
	st: ^Verify_State,
	mod: ^Core_Module,
	scratch: mem.Allocator,
) -> bool {
	max_locals: u32 = 0
	for i := 1; i < len(mod.funcs); i += 1 {
		if u32(mod.funcs[i].locals_len) > max_locals {
			max_locals = u32(mod.funcs[i].locals_len)
		}
	}
	node_count, n_ok := base.int_to_u32(len(mod.ops))
	if !n_ok {
		return false
	}
	log_cap, mul_ok := base.checked_mul_u32(node_count, 4)
	if !mul_ok {
		return false
	}
	if len(mod.funcs) > 4 {
		est := max(u32(1024), max_locals * 32)
		if log_cap > est {
			log_cap = est
		}
	}
	if log_cap < 64 {
		log_cap = 64
	}
	ok := true
	st.stack, ok = scratch_alloc_slice(scratch, Verify_Frame, MAX_IR_DEPTH)
	if !ok {
		return false
	}
	st.labels, ok = scratch_alloc_slice(scratch, Label_Id, MAX_IR_DEPTH)
	if !ok {
		return false
	}
	if module_has_any_multi_shot(mod) {
		st.has_multi_shot, ok = scratch_alloc_slice(scratch, bool, node_count)
		if !ok {
			return false
		}
	}
	st.state_log, ok = scratch_alloc_slice(scratch, State_Log_Entry, log_cap)
	if !ok {
		return false
	}
	st.prov, ok = scratch_alloc_slice(scratch, Local_Prov, max_locals)
	if !ok {
		return false
	}
	st.def_epoch, ok = scratch_alloc_slice(scratch, u32, max_locals)
	if !ok {
		return false
	}
	st.consumed, ok = scratch_alloc_slice(scratch, bool, max_locals)
	return ok
}

verify_module :: proc(mod: ^Core_Module, scratch: mem.Allocator) -> Verify_Result {
	assert(mod != nil)
	assert(scratch.procedure != nil)
	if res := verify_soa_lengths(mod); !res.ok {
		return res
	}
	if res := verify_types_table(mod); !res.ok {
		return res
	}
	if res := verify_decls_tables(mod); !res.ok {
		return res
	}
	st := Verify_State{mod = mod}
	if !verify_init_scratch(&st, mod, scratch) {
		return make_err(.Scratch_Alloc_Failed)
	}
	for i := 1; i < len(mod.globals); i += 1 {
		glb := mod.globals[i]
		if !is_valid_type_id(mod, glb.type_id) {
			return make_err(.Invalid_Type_Id)
		}
		if glb.init != base.INVALID_CORE {
			st.has_fn = false
			st.fn = {}
			if res := verify_expr_tree(&st, glb.init); !res.ok {
				return res
			}
		}
	}
	for i := 1; i < len(mod.funcs); i += 1 {
		fn := mod.funcs[i]
		if res := verify_func_header(mod, fn); !res.ok {
			return res
		}
		if !(.Is_Extern in fn.flags) && fn.body != base.INVALID_CORE {
			st.has_fn = true
			st.fn = fn
			init_func_local_state(&st, fn)
			if res := verify_expr_tree(&st, fn.body); !res.ok {
				return res
			}
		}
	}
	return make_ok()
}
