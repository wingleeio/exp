package incremental

import "core:mem"
import "exp:base"
import "exp:core_ir"

@(private = "file")
Dce_State :: struct {
	mod:            ^core_ir.Core_Module,
	scratch:        mem.Allocator,
	fn_live:        []bool,
	glb_live:       []bool,
	hdl_live:       []bool,
	node_visited:   []bool,
	fn_queue:       []base.Func_Id,
	fn_q_head:      u32,
	fn_q_tail:      u32,
	glb_queue:      []core_ir.Global_Id,
	glb_q_head:     u32,
	glb_q_tail:     u32,
	hdl_queue:      []base.Handler_Id,
	hdl_q_head:     u32,
	hdl_q_tail:     u32,
	node_queue:     []base.Core_Id,
	node_q_head:    u32,
	node_q_tail:    u32,
}

@(private = "package")
inc_alloc_zero_slice :: proc(
	alloc: mem.Allocator,
	$T: typeid,
	count: u32,
) -> ([]T, bool) {
	assert(alloc.procedure != nil)
	if count == 0 {
		return nil, true
	}
	bytes, ok := base.checked_mul_u32(count, u32(size_of(T)))
	if !ok {
		return nil, false
	}
	raw, err := alloc.procedure(alloc.data, .Alloc, int(bytes), align_of(T), nil, 0)
	if err != nil {
		return nil, false
	}
	return ([^]T)(raw_data(raw))[:count], true
}

@(private = "package")
inc_free_slice :: proc(alloc: mem.Allocator, s: []$T) {
	if len(s) > 0 && alloc.procedure != nil {
		mem.free_with_size(raw_data(s), len(s) * size_of(T), alloc)
	}
}

@(private = "file")
dce_check_extra :: proc(mod: ^core_ir.Core_Module, start: u32, count: u32) -> bool {
	end, ok := base.checked_add_u32(start, count)
	return ok && int(end) <= len(mod.extra)
}

@(private = "file")
dce_mark_func :: proc(st: ^Dce_State, fn_id: base.Func_Id) {
	idx := u32(fn_id)
	if idx == 0 || int(idx) >= len(st.fn_live) || st.fn_live[idx] {
		return
	}
	st.fn_live[idx] = true
	if int(st.fn_q_tail) < len(st.fn_queue) {
		st.fn_queue[st.fn_q_tail] = fn_id
		st.fn_q_tail += 1
	}
}

@(private = "file")
dce_mark_global :: proc(st: ^Dce_State, gid: core_ir.Global_Id) {
	idx := u32(gid)
	if idx == 0 || int(idx) >= len(st.glb_live) || st.glb_live[idx] {
		return
	}
	st.glb_live[idx] = true
	if int(st.glb_q_tail) < len(st.glb_queue) {
		st.glb_queue[st.glb_q_tail] = gid
		st.glb_q_tail += 1
	}
}

@(private = "file")
dce_mark_handler :: proc(st: ^Dce_State, hid: base.Handler_Id) {
	idx := u32(hid)
	if idx == 0 || int(idx) >= len(st.hdl_live) || st.hdl_live[idx] {
		return
	}
	st.hdl_live[idx] = true
	if int(st.hdl_q_tail) < len(st.hdl_queue) {
		st.hdl_queue[st.hdl_q_tail] = hid
		st.hdl_q_tail += 1
	}
}

@(private = "file")
dce_mark_node :: proc(st: ^Dce_State, id: base.Core_Id) {
	idx := u32(id)
	if idx == 0 || int(idx) >= len(st.node_visited) || st.node_visited[idx] {
		return
	}
	st.node_visited[idx] = true
	if int(st.node_q_tail) < len(st.node_queue) {
		st.node_queue[st.node_q_tail] = id
		st.node_q_tail += 1
	}
}

@(private = "file")
dce_init_state :: proc(st: ^Dce_State, mod: ^core_ir.Core_Module, scratch: mem.Allocator) -> bool {
	fn_n, ok_f := base.int_to_u32(len(mod.funcs))
	glb_n, ok_g := base.int_to_u32(len(mod.globals))
	hdl_n, ok_h := base.int_to_u32(len(mod.handlers))
	node_n, ok_n := base.int_to_u32(len(mod.ops))
	if !(ok_f && ok_g && ok_h && ok_n) {
		return false
	}
	st^ = Dce_State{mod = mod, scratch = scratch}
	ok0, ok1, ok2, ok3, ok4, ok5, ok6, ok7: bool
	st.fn_live, ok0 = inc_alloc_zero_slice(scratch, bool, fn_n)
	st.glb_live, ok1 = inc_alloc_zero_slice(scratch, bool, glb_n)
	st.hdl_live, ok2 = inc_alloc_zero_slice(scratch, bool, hdl_n)
	st.node_visited, ok3 = inc_alloc_zero_slice(scratch, bool, node_n)
	st.fn_queue, ok4 = inc_alloc_zero_slice(scratch, base.Func_Id, fn_n)
	st.glb_queue, ok5 = inc_alloc_zero_slice(scratch, core_ir.Global_Id, glb_n)
	st.hdl_queue, ok6 = inc_alloc_zero_slice(scratch, base.Handler_Id, hdl_n)
	st.node_queue, ok7 = inc_alloc_zero_slice(scratch, base.Core_Id, node_n)
	return ok0 && ok1 && ok2 && ok3 && ok4 && ok5 && ok6 && ok7
}

@(private = "file")
dce_destroy_state :: proc(st: ^Dce_State) {
	s := st.scratch
	inc_free_slice(s, st.fn_live)
	inc_free_slice(s, st.glb_live)
	inc_free_slice(s, st.hdl_live)
	inc_free_slice(s, st.node_visited)
	inc_free_slice(s, st.fn_queue)
	inc_free_slice(s, st.glb_queue)
	inc_free_slice(s, st.hdl_queue)
	inc_free_slice(s, st.node_queue)
}

@(private = "file")
dce_is_entry_func_name :: proc(mod: ^core_ir.Core_Module, name_id: base.Str_Id) -> bool {
	if name_id == base.INVALID_STR || mod.interner == nil {
		return false
	}
	if u32(name_id) > mod.interner.entry_count {
		return false
	}
	name := base.get_interned_string(mod.interner, name_id)
	return name == "main" || name == "__exp_main" || name == "__module_main"
}

@(private = "file")
dce_seed_roots :: proc(st: ^Dce_State) {
	mod := st.mod
	for ex in mod.exports {
		switch ex.kind {
		case .Func:
			dce_mark_func(st, ex.func_id)
		case .Global:
			dce_mark_global(st, ex.global_id)
		case .Type:
			tid := u32(ex.type_id)
			if tid > 0 && int(tid) < len(mod.types_table) {
				dce_mark_func(st, mod.types_table[tid].close_fn)
			}
		}
	}
	for td in mod.tests {
		dce_mark_func(st, td.fn_id)
	}
	for i := 1; i < len(mod.funcs); i += 1 {
		fn := mod.funcs[i]
		if .Is_Exported in fn.flags || dce_is_entry_func_name(mod, fn.name) {
			dce_mark_func(st, fn.id)
		}
	}
	for i := 1; i < len(mod.globals); i += 1 {
		glb := mod.globals[i]
		if .Is_Exported in glb.flags {
			dce_mark_global(st, glb.id)
		}
	}
}

@(private = "file")
dce_enqueue_extra_slice :: proc(st: ^Dce_State, start: u32, count: u32) {
	mod := st.mod
	if !dce_check_extra(mod, start, count) {
		return
	}
	for i := u32(0); i < count; i += 1 {
		dce_mark_node(st, base.Core_Id(mod.extra[start + i]))
	}
}

@(private = "file")
dce_visit_extra_data_node :: proc(st: ^Dce_State, op: core_ir.Core_Op, d: core_ir.Core_Node_Data) {
	mod := st.mod
	switch op {
	case .Record_Get, .Variant_Field:
		if dce_check_extra(mod, d.a, 2) {
			dce_mark_node(st, base.Core_Id(mod.extra[d.a]))
		}
	case .Binary_Op, .Record_Extend, .Range_New, .Variant_Field_Set:
		dce_enqueue_extra_slice(st, d.a, 2)
	case .List_Set, .List_Slice, .Map_Set, .If_Branch, .Assert_Eq:
		dce_enqueue_extra_slice(st, d.a, 3)
	case .String_Concat, .Record_New, .Tuple_New, .List_New, .Seq:
		dce_enqueue_extra_slice(st, d.a, d.b)
	case .Record_Update:
		mul_s, m_ok := base.checked_mul_u32(d.b, 3)
		tot, t_ok := base.checked_add_u32(1, mul_s)
		if m_ok && t_ok && dce_check_extra(mod, d.a, tot) {
			dce_mark_node(st, base.Core_Id(mod.extra[d.a]))
			for i := u32(0); i < d.b; i += 1 {
				dce_mark_node(st, base.Core_Id(mod.extra[d.a + 1 + i * 3 + 2]))
			}
		}
	case .Variant_New, .List_Op, .Vector_Op, .Map_Op, .String_Op, .Bytes_Op:
		if dce_check_extra(mod, d.a, 1) {
			dce_enqueue_extra_slice(st, d.a + 1, mod.extra[d.a])
		}
	case .Map_New:
		mul_s, m_ok := base.checked_mul_u32(d.b, 2)
		tot, t_ok := base.checked_add_u32(1, mul_s)
		if m_ok && t_ok && dce_check_extra(mod, d.a, tot) {
			dce_mark_func(st, base.Func_Id(mod.extra[d.a]))
			dce_enqueue_extra_slice(st, d.a + 1, mul_s)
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
		unreachable()
	}
}

@(private = "file")
dce_visit_switch_or_handle :: proc(st: ^Dce_State, op: core_ir.Core_Op, d: core_ir.Core_Node_Data) {
	mod := st.mod
	if op == .Handle_Scope {
		if !dce_check_extra(mod, d.a, 2) {
			return
		}
		bc := mod.extra[d.a + 1]
		mul_s, m_ok := base.checked_mul_u32(bc, 2)
		tot, t_ok := base.checked_add_u32(3, mul_s)
		if !m_ok || !t_ok || !dce_check_extra(mod, d.a, tot) {
			return
		}
		dce_mark_node(st, base.Core_Id(mod.extra[d.a]))
		for i := u32(0); i < bc; i += 1 {
			dce_mark_node(st, base.Core_Id(mod.extra[d.a + 2 + i * 2 + 1]))
		}
		dce_mark_func(st, base.Func_Id(mod.extra[d.a + 2 + mul_s]))
		return
	}
	stride: u32 = 3 if op == .Switch_Str else 2
	mul_s, m_ok := base.checked_mul_u32(d.b, stride)
	tot, t_ok := base.checked_add_u32(2, mul_s)
	if !m_ok || !t_ok || !dce_check_extra(mod, d.a, tot) {
		return
	}
	dce_mark_node(st, base.Core_Id(mod.extra[d.a]))
	dce_mark_node(st, base.Core_Id(mod.extra[d.a + 1]))
	for i := u32(0); i < d.b; i += 1 {
		dce_mark_node(st, base.Core_Id(mod.extra[d.a + 2 + i * stride + stride - 1]))
	}
}

@(private = "file")
dce_visit_extra_ctrl_node :: proc(st: ^Dce_State, op: core_ir.Core_Op, d: core_ir.Core_Node_Data) {
	mod := st.mod
	switch op {
	case .Switch_Tag, .Switch_Int, .Switch_Str, .Handle_Scope:
		dce_visit_switch_or_handle(st, op, d)
	case .Loop_For_Range:
		if dce_check_extra(mod, d.a, 4) {
			dce_enqueue_extra_slice(st, d.a + 1, 3)
		}
	case .Loop_For_Each:
		if dce_check_extra(mod, d.a, 3) {
			dce_enqueue_extra_slice(st, d.a + 1, 2)
		}
	case .Call_Extern, .Async_Prim:
		if dce_check_extra(mod, d.a, 1) {
			dce_enqueue_extra_slice(st, d.a + 1, mod.extra[d.a])
		}
	case .Handler_New:
		dce_mark_handler(st, base.Handler_Id(d.b))
		if dce_check_extra(mod, d.a, 1) {
			dce_enqueue_extra_slice(st, d.a + 1, mod.extra[d.a])
		}
	case .Closure_New:
		dce_mark_func(st, base.Func_Id(d.b))
		if dce_check_extra(mod, d.a, 2) {
			dce_enqueue_extra_slice(st, d.a + 2, mod.extra[d.a + 1])
		}
	case .Perform_Service, .Perform_Control:
		if dce_check_extra(mod, d.a, 2) {
			dce_enqueue_extra_slice(st, d.a + 2, mod.extra[d.a + 1])
		}
	case .Call_Direct:
		dce_mark_func(st, base.Func_Id(d.b))
		if dce_check_extra(mod, d.a, 2) {
			sum, ok := base.checked_add_u32(mod.extra[d.a], mod.extra[d.a + 1])
			if ok {
				dce_enqueue_extra_slice(st, d.a + 2, sum)
			}
		}
	case .Call_Indirect, .Dict_Call:
		if dce_check_extra(mod, d.a, 2) {
			dce_mark_node(st, base.Core_Id(mod.extra[d.a]))
			cnt := mod.extra[d.a + 1]
			if op == .Call_Indirect {
				if sum, ok := base.checked_add_u32(cnt, d.b); ok {
					cnt = sum
				} else {
					return
				}
			}
			dce_enqueue_extra_slice(st, d.a + 2, cnt)
		}
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New,
		.Record_Get, .Record_Update, .Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get,
		.Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_None,
		.Option_Some,
		.Option_Is_Some, .Option_Unwrap, .List_New, .List_Get, .List_Set, .List_Len,
		.List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_New, .Map_Get, .Map_Set,
		.Map_Op, .String_Op, .Bytes_Op, .Ref_New, .Ref_Get, .Ref_Set, .Range_New, .Seq,
		.Let_Bind, .If_Branch, .Loop_While, .Loop_Infinite, .Break_Loop, .Continue_Loop,
		.Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally, .Drop_Affine, .Defect_Trap,
		.Dict_Make, .Perform_Fail, .Resume_Cont, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag,
		.Print_Val, .Assert_Cond, .Assert_Eq:
		unreachable()
	}
}

@(private = "file")
dce_visit_node :: proc(st: ^Dce_State, id: base.Core_Id) {
	mod := st.mod
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	switch op {
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Option_None, .Continue_Loop:
	case .Global_Ref:
		dce_mark_global(st, core_ir.Global_Id(d.a))
	case .Fn_Ref:
		dce_mark_func(st, base.Func_Id(d.a))
	case .Drop_Affine:
		dce_mark_func(st, base.Func_Id(d.b))
	case .Dict_Make:
		if dce_check_extra(mod, d.a, d.b) {
			for i := u32(0); i < d.b; i += 1 {
				dce_mark_func(st, base.Func_Id(mod.extra[d.a + i]))
			}
		}
	case .Show_Value:
		dce_mark_node(st, base.Core_Id(d.a))
		if d.b != 0 {
			dce_mark_func(st, base.Func_Id(d.b))
		}
	case .Local_Set, .Let_Bind, .Unary_Op, .Labeled_Block, .Labeled_Break, .Defect_Trap,
		.Resume_Cont:
		dce_mark_node(st, base.Core_Id(d.b))
	case .String_Format, .Record_Restrict, .Tuple_Get, .Variant_Tag, .Option_Some,
		.Option_Is_Some, .Option_Unwrap, .List_Len, .Ref_New, .Ref_Get, .Loop_Infinite,
		.Break_Loop, .Return_Val, .Perform_Fail, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag,
		.Print_Val:
		dce_mark_node(st, base.Core_Id(d.a))
	case .Eq_Value, .Compare_Value, .List_Get, .List_Concat, .Map_Get, .Ref_Set,
		.Loop_While, .Try_Finally, .Assert_Cond:
		dce_mark_node(st, base.Core_Id(d.a))
		dce_mark_node(st, base.Core_Id(d.b))
	case .Binary_Op, .Record_Extend, .Range_New, .Record_Get, .Variant_Field, .Variant_Field_Set,
		.Record_Update,
		.String_Concat, .Record_New, .Tuple_New, .List_New, .Seq, .Variant_New, .List_Op,
		.Vector_Op, .Map_Op, .String_Op, .Bytes_Op, .List_Set, .List_Slice, .Map_Set,
		.Map_New, .If_Branch, .Assert_Eq:
		dce_visit_extra_data_node(st, op, d)
	case .Switch_Tag, .Switch_Int, .Switch_Str, .Loop_For_Range, .Loop_For_Each, .Closure_New,
		.Call_Direct, .Call_Indirect, .Call_Extern, .Dict_Call, .Handler_New, .Handle_Scope,
		.Perform_Service, .Perform_Control, .Async_Prim:
		dce_visit_extra_ctrl_node(st, op, d)
	}
}

@(private = "file")
dce_run_bfs :: proc(st: ^Dce_State) {
	mod := st.mod
	// INVARIANT: Each func/global/handler/node is marked and enqueued at most once.
	for st.fn_q_head < st.fn_q_tail || st.glb_q_head < st.glb_q_tail ||
	    st.hdl_q_head < st.hdl_q_tail || st.node_q_head < st.node_q_tail {
		for st.fn_q_head < st.fn_q_tail {
			fn_id := st.fn_queue[st.fn_q_head]
			st.fn_q_head += 1
			fn := mod.funcs[u32(fn_id)]
			if !(.Is_Extern in fn.flags) && fn.body != base.INVALID_CORE {
				dce_mark_node(st, fn.body)
			}
		}
		for st.glb_q_head < st.glb_q_tail {
			gid := st.glb_queue[st.glb_q_head]
			st.glb_q_head += 1
			glb := mod.globals[u32(gid)]
			if glb.init != base.INVALID_CORE {
				dce_mark_node(st, glb.init)
			}
		}
		for st.hdl_q_head < st.hdl_q_tail {
			hid := st.hdl_queue[st.hdl_q_head]
			st.hdl_q_head += 1
			hdl := mod.handlers[u32(hid)]
			dce_mark_func(st, hdl.return_fn)
			end, ok := base.checked_add_u32(hdl.clauses_start, u32(hdl.clauses_len))
			if ok && int(end) <= len(mod.handler_clauses) {
				for c := hdl.clauses_start; c < end; c += 1 {
					dce_mark_func(st, mod.handler_clauses[c].clause_fn)
				}
			}
		}
		for st.node_q_head < st.node_q_tail {
			nid := st.node_queue[st.node_q_head]
			st.node_q_head += 1
			dce_visit_node(st, nid)
		}
	}
}

@(private = "file")
dce_map_fn :: proc(fn_map: []base.Func_Id, id: base.Func_Id) -> base.Func_Id {
	idx := u32(id)
	if idx == 0 || int(idx) >= len(fn_map) {
		return base.INVALID_FUNC
	}
	return fn_map[idx]
}

@(private = "file")
dce_map_glb :: proc(glb_map: []core_ir.Global_Id, id: core_ir.Global_Id) -> core_ir.Global_Id {
	idx := u32(id)
	if idx == 0 || int(idx) >= len(glb_map) {
		return core_ir.INVALID_GLOBAL
	}
	return glb_map[idx]
}

@(private = "file")
dce_map_hdl :: proc(hdl_map: []base.Handler_Id, id: base.Handler_Id) -> base.Handler_Id {
	idx := u32(id)
	if idx == 0 || int(idx) >= len(hdl_map) {
		return base.INVALID_HANDLER
	}
	return hdl_map[idx]
}

@(private = "file")
dce_remap_visited_nodes :: proc(
	st: ^Dce_State,
	fn_map: []base.Func_Id,
	glb_map: []core_ir.Global_Id,
	hdl_map: []base.Handler_Id,
) {
	mod := st.mod
	for i := u32(1); int(i) < len(mod.ops); i += 1 {
		if !st.node_visited[i] {
			mod.ops[i] = .Invalid
			mod.data[i] = {}
			continue
		}
		d := &mod.data[i]
		switch mod.ops[i] {
		case .Call_Direct, .Closure_New, .Drop_Affine:
			d.b = u32(dce_map_fn(fn_map, base.Func_Id(d.b)))
		case .Fn_Ref:
			d.a = u32(dce_map_fn(fn_map, base.Func_Id(d.a)))
		case .Global_Ref:
			d.a = u32(dce_map_glb(glb_map, core_ir.Global_Id(d.a)))
		case .Handler_New:
			d.b = u32(dce_map_hdl(hdl_map, base.Handler_Id(d.b)))
		case .Show_Value:
			if d.b != 0 {
				d.b = u32(dce_map_fn(fn_map, base.Func_Id(d.b)))
			}
		case .Dict_Make:
			if dce_check_extra(mod, d.a, d.b) {
				for j := u32(0); j < d.b; j += 1 {
					mod.extra[d.a + j] = u32(dce_map_fn(fn_map, base.Func_Id(mod.extra[d.a + j])))
				}
			}
		case .Map_New:
			if dce_check_extra(mod, d.a, 1) {
				mod.extra[d.a] = u32(dce_map_fn(fn_map, base.Func_Id(mod.extra[d.a])))
			}
		case .Handle_Scope:
			if dce_check_extra(mod, d.a, 2) {
				bc := mod.extra[d.a + 1]
				mul_s, m_ok := base.checked_mul_u32(bc, 2)
				tot, t_ok := base.checked_add_u32(3, mul_s)
				if m_ok && t_ok && dce_check_extra(mod, d.a, tot) {
					rpos := d.a + 2 + mul_s
					mod.extra[rpos] = u32(dce_map_fn(fn_map, base.Func_Id(mod.extra[rpos])))
				}
			}
		case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
			.Const_Bytes, .Local_Get, .Local_Set, .Unary_Op, .Binary_Op, .String_Concat,
			.String_Format, .Eq_Value, .Compare_Value, .Record_New, .Record_Get, .Record_Update,
			.Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get, .Variant_New, .Variant_Tag,
			.Variant_Field, .Variant_Field_Set, .Option_None, .Option_Some, .Option_Is_Some,
			.Option_Unwrap,
			.List_New, .List_Get, .List_Set, .List_Len, .List_Concat, .List_Slice, .List_Op,
			.Vector_Op, .Map_Get, .Map_Set, .Map_Op, .String_Op, .Bytes_Op, .Ref_New, .Ref_Get,
			.Ref_Set, .Range_New, .Seq, .Let_Bind, .If_Branch, .Switch_Tag, .Switch_Int,
			.Switch_Str, .Loop_While, .Loop_For_Range, .Loop_For_Each, .Loop_Infinite,
			.Break_Loop, .Continue_Loop, .Return_Val, .Labeled_Block, .Labeled_Break,
			.Try_Finally, .Defect_Trap, .Call_Indirect, .Call_Extern, .Dict_Call,
			.Perform_Service, .Perform_Fail, .Perform_Control, .Resume_Cont, .Error_Wrap,
			.Error_Unwrap, .Error_Match_Tag, .Async_Prim, .Print_Val, .Assert_Cond, .Assert_Eq:
		}
	}
}

@(private = "file")
dce_remap_tables :: proc(
	st: ^Dce_State,
	fn_map: []base.Func_Id,
	glb_map: []core_ir.Global_Id,
	hdl_map: []base.Handler_Id,
) {
	mod := st.mod
	for i := 1; i < len(mod.funcs); i += 1 {
		if mod.funcs[i].source_fn_id != base.INVALID_FUNC {
			mod.funcs[i].source_fn_id = dce_map_fn(fn_map, mod.funcs[i].source_fn_id)
		}
	}
	cls_done, ok_cls := inc_alloc_zero_slice(st.scratch, bool, u32(len(mod.handler_clauses)))
	defer inc_free_slice(st.scratch, cls_done)
	for i := 1; i < len(mod.handlers); i += 1 {
		hdl := &mod.handlers[i]
		hdl.return_fn = dce_map_fn(fn_map, hdl.return_fn)
		end, ok := base.checked_add_u32(hdl.clauses_start, u32(hdl.clauses_len))
		if ok && int(end) <= len(mod.handler_clauses) {
			for c := hdl.clauses_start; c < end; c += 1 {
				if ok_cls && cls_done[c] {
					continue
				}
				if ok_cls {
					cls_done[c] = true
				}
				mod.handler_clauses[c].clause_fn = dce_map_fn(
					fn_map,
					mod.handler_clauses[c].clause_fn,
				)
			}
		}
	}
	for i := 1; i < len(mod.types_table); i += 1 {
		if mod.types_table[i].close_fn != base.INVALID_FUNC {
			mod.types_table[i].close_fn = dce_map_fn(fn_map, mod.types_table[i].close_fn)
		}
	}
	for i := 0; i < len(mod.exports); i += 1 {
		switch mod.exports[i].kind {
		case .Func:
			mod.exports[i].func_id = dce_map_fn(fn_map, mod.exports[i].func_id)
		case .Global:
			mod.exports[i].global_id = dce_map_glb(glb_map, mod.exports[i].global_id)
		case .Type:
		}
	}
	for i := 0; i < len(mod.tests); i += 1 {
		mod.tests[i].fn_id = dce_map_fn(fn_map, mod.tests[i].fn_id)
	}
	dce_remap_visited_nodes(st, fn_map, glb_map, hdl_map)
}

@(private = "file")
dce_compact_module :: proc(st: ^Dce_State) -> u32 {
	mod := st.mod
	fn_map, ok_f := inc_alloc_zero_slice(st.scratch, base.Func_Id, u32(len(mod.funcs)))
	glb_map, ok_g := inc_alloc_zero_slice(st.scratch, core_ir.Global_Id, u32(len(mod.globals)))
	hdl_map, ok_h := inc_alloc_zero_slice(st.scratch, base.Handler_Id, u32(len(mod.handlers)))
	defer {
		inc_free_slice(st.scratch, fn_map)
		inc_free_slice(st.scratch, glb_map)
		inc_free_slice(st.scratch, hdl_map)
	}
	if !(ok_f && ok_g && ok_h) {
		return 0
	}
	pruned: u32 = 0
	new_fn_n: u32 = 1
	for i := u32(1); int(i) < len(mod.funcs); i += 1 {
		if st.fn_live[i] {
			new_id := base.Func_Id(new_fn_n)
			mod.funcs[new_fn_n] = mod.funcs[i]
			mod.funcs[new_fn_n].id = new_id
			fn_map[i] = new_id
			new_fn_n += 1
		} else {
			pruned += 1
		}
	}
	new_glb_n: u32 = 1
	for i := u32(1); int(i) < len(mod.globals); i += 1 {
		if st.glb_live[i] {
			new_id := core_ir.Global_Id(new_glb_n)
			mod.globals[new_glb_n] = mod.globals[i]
			mod.globals[new_glb_n].id = new_id
			glb_map[i] = new_id
			new_glb_n += 1
		} else {
			pruned += 1
		}
	}
	new_hdl_n: u32 = 1
	for i := u32(1); int(i) < len(mod.handlers); i += 1 {
		if st.hdl_live[i] {
			new_id := base.Handler_Id(new_hdl_n)
			mod.handlers[new_hdl_n] = mod.handlers[i]
			mod.handlers[new_hdl_n].id = new_id
			hdl_map[i] = new_id
			new_hdl_n += 1
		} else {
			pruned += 1
		}
	}
	if pruned == 0 {
		return 0
	}
	mod.funcs = mod.funcs[:new_fn_n]
	mod.globals = mod.globals[:new_glb_n]
	mod.handlers = mod.handlers[:new_hdl_n]
	dce_remap_tables(st, fn_map, glb_map, hdl_map)
	return pruned
}

prune_unreachable_core :: proc(
	mod: ^core_ir.Core_Module,
	scratch_alloc: mem.Allocator,
) -> u32 {
	assert(mod != nil)
	assert(scratch_alloc.procedure != nil)
	if len(mod.ops) < 1 || len(mod.funcs) < 1 || len(mod.globals) < 1 || len(mod.handlers) < 1 {
		return 0
	}
	st: Dce_State
	if !dce_init_state(&st, mod, scratch_alloc) {
		dce_destroy_state(&st)
		return 0
	}
	defer dce_destroy_state(&st)
	dce_seed_roots(&st)
	dce_run_bfs(&st)
	return dce_compact_module(&st)
}
