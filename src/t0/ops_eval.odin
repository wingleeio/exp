package t0

import "core:math"
import "core:mem"
import "core:unicode/utf8"
import "exp:base"
import "exp:core_ir"

@(private = "file")
Scan_Entry :: struct {
	node_id:   base.Core_Id,
	child_idx: u32,
}

@(private = "file")
scan_child_data_ops :: proc(
	mod: ^core_ir.Core_Module,
	op: core_ir.Core_Op,
	d: core_ir.Core_Node_Data,
	idx: u32,
) -> (base.Core_Id, bool) {
	switch op {
	case .Record_Get, .Variant_Field:
		if idx == 0 {
			return base.Core_Id(mod.extra[d.a]), true
		}
	case .Binary_Op, .Record_Extend, .Range_New, .Variant_Field_Set:
		if idx < 2 {
			return base.Core_Id(mod.extra[d.a + idx]), true
		}
	case .List_Set, .List_Slice, .Map_Set:
		if idx < 3 {
			return base.Core_Id(mod.extra[d.a + idx]), true
		}
	case .If_Branch, .Assert_Eq:
		if idx < 3 {
			c := base.Core_Id(mod.extra[d.a + idx])
			return c, !(idx == 2 && c == base.INVALID_CORE)
		}
	case .String_Concat, .Record_New, .Tuple_New, .List_New, .Seq:
		if idx < d.b {
			return base.Core_Id(mod.extra[d.a + idx]), true
		}
	case .Record_Update:
		if idx == 0 {
			return base.Core_Id(mod.extra[d.a]), true
		}
		if idx - 1 < d.b {
			return base.Core_Id(mod.extra[d.a + 1 + (idx - 1) * 3 + 2]), true
		}
	case .Variant_New, .List_Op, .Vector_Op, .Map_Op, .String_Op, .Bytes_Op:
		if idx < mod.extra[d.a] {
			return base.Core_Id(mod.extra[d.a + 1 + idx]), true
		}
	case .Map_New:
		if idx < d.b * 2 {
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
scan_child_ctrl_ops :: proc(
	mod: ^core_ir.Core_Module,
	op: core_ir.Core_Op,
	d: core_ir.Core_Node_Data,
	idx: u32,
) -> (base.Core_Id, bool) {
	switch op {
	case .Switch_Tag, .Switch_Int, .Switch_Str:
		stride: u32 = 3 if op == .Switch_Str else 2
		if idx == 0 {
			return base.Core_Id(mod.extra[d.a]), true
		}
		if idx - 1 < d.b {
			return base.Core_Id(mod.extra[d.a + 2 + (idx - 1) * stride + stride - 1]), true
		}
		if idx - 1 == d.b {
			def_id := base.Core_Id(mod.extra[d.a + 1])
			return def_id, def_id != base.INVALID_CORE
		}
	case .Handle_Scope:
		bc := mod.extra[d.a + 1]
		if idx < bc {
			return base.Core_Id(mod.extra[d.a + 2 + idx * 2 + 1]), true
		}
		if idx == bc {
			return base.Core_Id(mod.extra[d.a]), true
		}
	case .Loop_For_Range:
		return base.Core_Id(mod.extra[d.a + 1 + idx]), idx < 3
	case .Loop_For_Each:
		return base.Core_Id(mod.extra[d.a + 1 + idx]), idx < 2
	case .Call_Extern, .Handler_New, .Async_Prim:
		return base.Core_Id(mod.extra[d.a + 1 + idx]), idx < mod.extra[d.a]
	case .Closure_New, .Perform_Service, .Perform_Control:
		return base.Core_Id(mod.extra[d.a + 2 + idx]), idx < mod.extra[d.a + 1]
	case .Call_Direct:
		return base.Core_Id(mod.extra[d.a + 2 + idx]), idx < mod.extra[d.a] + mod.extra[d.a + 1]
	case .Call_Indirect, .Dict_Call:
		if idx == 0 {
			return base.Core_Id(mod.extra[d.a]), true
		}
		cnt := mod.extra[d.a + 1] + (d.b if op == .Call_Indirect else 0)
		return base.Core_Id(mod.extra[d.a + 2 + idx - 1]), idx - 1 < cnt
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
		return base.INVALID_CORE, false
	}
	return base.INVALID_CORE, false
}

@(private = "file")
scan_next_child :: proc(
	mod: ^core_ir.Core_Module,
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
		return base.Core_Id(d.b), idx == 0
	case .String_Format, .Show_Value, .Record_Restrict, .Tuple_Get, .Variant_Tag, .Option_Some,
		.Option_Is_Some, .Option_Unwrap, .List_Len, .Ref_New, .Ref_Get, .Loop_Infinite,
		.Return_Val, .Perform_Fail, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag, .Print_Val:
		return base.Core_Id(d.a), idx == 0
	case .Break_Loop:
		return base.Core_Id(d.a), idx == 0 && base.Core_Id(d.a) != base.INVALID_CORE
	case .Labeled_Break, .Defect_Trap:
		return base.Core_Id(d.b), idx == 0 && base.Core_Id(d.b) != base.INVALID_CORE
	case .Eq_Value, .Compare_Value, .List_Get, .List_Concat, .Map_Get, .Ref_Set, .Loop_While,
		.Try_Finally:
		return (base.Core_Id(d.a) if idx == 0 else base.Core_Id(d.b)), idx < 2
	case .Assert_Cond:
		if idx == 0 {
			return base.Core_Id(d.a), true
		}
		return base.Core_Id(d.b), idx == 1 && base.Core_Id(d.b) != base.INVALID_CORE
	case .Binary_Op, .Record_Extend, .Range_New, .Record_Get, .Variant_Field, .Variant_Field_Set,
		.Record_Update,
		.String_Concat, .Record_New, .Tuple_New, .List_New, .Seq, .Variant_New, .List_Op,
		.Vector_Op, .Map_Op, .String_Op, .Bytes_Op, .List_Set, .List_Slice, .Map_Set,
		.Map_New, .If_Branch, .Assert_Eq:
		return scan_child_data_ops(mod, op, d, idx)
	case .Switch_Tag, .Switch_Int, .Switch_Str, .Loop_For_Range, .Loop_For_Each, .Closure_New,
		.Call_Direct, .Call_Indirect, .Call_Extern, .Dict_Call, .Handler_New, .Handle_Scope,
		.Perform_Service, .Perform_Control, .Async_Prim:
		return scan_child_ctrl_ops(mod, op, d, idx)
	}
	unreachable()
}

@(private = "file")
scan_global_deps :: proc(
	mod: ^core_ir.Core_Module,
	root: base.Core_Id,
	src_g: u32,
	g_count: u32,
	adj: []bool,
	visited_fn: []bool,
	stack: []Scan_Entry,
) {
	if root == base.INVALID_CORE {
		return
	}
	for i := 0; i < len(visited_fn); i += 1 {
		visited_fn[i] = false
	}
	stack[0] = Scan_Entry{node_id = root, child_idx = 0}
	top: u32 = 1
	for top > 0 {
		cur := &stack[top - 1]
		nid := cur.node_id
		if cur.child_idx == 0 {
			op := mod.ops[u32(nid)]
			d := mod.data[u32(nid)]
			if op == .Global_Ref && d.a > 0 && d.a < g_count && d.a != src_g {
				adj[d.a * g_count + src_g] = true
			} else if op == .Call_Direct || op == .Fn_Ref || op == .Closure_New {
				fn_idx := d.a if op == .Fn_Ref else d.b
				if fn_idx > 0 && int(fn_idx) < len(mod.funcs) && !visited_fn[fn_idx] {
					visited_fn[fn_idx] = true
					body := mod.funcs[fn_idx].body
					if body != base.INVALID_CORE && top < u32(len(stack)) {
						stack[top] = Scan_Entry{node_id = body, child_idx = 0}
						top += 1
						continue
					}
				}
			}
		}
		child, ok := scan_next_child(mod, nid, cur.child_idx)
		if ok {
			cur.child_idx += 1
			if child != base.INVALID_CORE && top < u32(len(stack)) {
				stack[top] = Scan_Entry{node_id = child, child_idx = 0}
				top += 1
			}
		} else {
			top -= 1
		}
	}
}

@(private = "package")
compute_global_topo_order :: proc(
	mod: ^core_ir.Core_Module,
	scratch: mem.Allocator,
) -> ([]u32, bool) {
	g_count, g_ok := base.int_to_u32(len(mod.globals))
	if !g_ok || g_count <= 1 {
		return nil, true
	}
	adj_len, m_ok := base.checked_mul_u32(g_count, g_count)
	if !m_ok {
		return nil, false
	}
	adj, ok1 := t0_alloc_slice(scratch, bool, adj_len)
	indeg, ok2 := t0_alloc_slice(scratch, u32, g_count)
	done, ok3 := t0_alloc_slice(scratch, bool, g_count)
	order, ok4 := t0_alloc_slice(scratch, u32, g_count - 1)
	vis_fn, ok5 := t0_alloc_slice(scratch, bool, u32(len(mod.funcs)))
	stack, ok6 := t0_alloc_slice(scratch, Scan_Entry, core_ir.MAX_IR_DEPTH)
	if !ok1 || !ok2 || !ok3 || !ok4 || !ok5 || !ok6 {
		return nil, false
	}
	for g := u32(1); g < g_count; g += 1 {
		scan_global_deps(mod, mod.globals[g].init, g, g_count, adj, vis_fn, stack)
	}
	for dep := u32(1); dep < g_count; dep += 1 {
		for usr := u32(1); usr < g_count; usr += 1 {
			if adj[dep * g_count + usr] {
				indeg[usr] += 1
			}
		}
	}
	for out_n := u32(0); out_n < g_count - 1; out_n += 1 {
		picked: u32 = 0
		for g := u32(1); g < g_count; g += 1 {
			if !done[g] && indeg[g] == 0 {
				picked = g
				break
			}
		}
		if picked == 0 {
			for g := u32(1); g < g_count; g += 1 {
				if !done[g] {
					picked = g
					break
				}
			}
		}
		done[picked] = true
		order[out_n] = picked
		for usr := u32(1); usr < g_count; usr += 1 {
			if adj[picked * g_count + usr] && indeg[usr] > 0 {
				indeg[usr] -= 1
			}
		}
	}
	return order, true
}

@(private = "package")
finish_eval_node :: proc(vm: ^T0_VM, f: ^Fiber_State, val_base: u32, result: Val) {
	f.val_len = val_base
	f.frame_len -= 1
	_ = fiber_push_val(vm, f, result)
}

@(private = "package")
step_extra_children :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	frame: ^Eval_Frame,
	extra_start: u32,
	count: u32,
) -> bool {
	if frame.step < count {
		idx, ok := base.checked_add_u32(extra_start, frame.step)
		if !ok || int(idx) >= len(vm.mod.extra) {
			vm_trap_defect(f, .Unreachable, "extra pool index out of bounds")
			return true
		}
		c := base.Core_Id(vm.mod.extra[idx])
		frame.step += 1
		_ = fiber_push_node(vm, f, c)
		return true
	}
	return false
}

@(private = "file")
step_pair_children :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	frame: ^Eval_Frame,
	first: base.Core_Id,
	second: base.Core_Id,
) -> bool {
	if frame.step == 0 {
		frame.step = 1
		_ = fiber_push_node(vm, f, first)
		return true
	}
	if frame.step == 1 {
		frame.step = 2
		_ = fiber_push_node(vm, f, second)
		return true
	}
	return false
}

@(private = "file")
eval_const_pool_leaf :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	vb: u32,
	d: core_ir.Core_Node_Data,
	op: core_ir.Core_Op,
) {
	mod := vm.mod
	if op == .Const_Int {
		if int(d.a) >= len(mod.int_pool) {
			vm_trap_defect(f, .Unreachable, "int pool index out of bounds")
			return
		}
		finish_eval_node(vm, f, vb, val_int(mod.int_pool[d.a]))
		return
	}
	if op == .Const_Float {
		if int(d.a) >= len(mod.float_pool) {
			vm_trap_defect(f, .Unreachable, "float pool index out of bounds")
			return
		}
		finish_eval_node(vm, f, vb, val_float(mod.float_pool[d.a]))
		return
	}
	end_off, add_ok := base.checked_add_u32(d.a, d.b)
	if !add_ok || int(end_off) > len(mod.str_pool) {
		vm_trap_defect(f, .Unreachable, "string pool slice out of bounds")
		return
	}
	if op == .Const_String {
		s, ok := t0_clone_string(vm.eval_alloc, string(mod.str_pool[d.a:end_off]))
		if !ok {
			vm_fail_oom(f)
			return
		}
		finish_eval_node(vm, f, vb, val_string(s))
		return
	}
	bs, ok := t0_clone_bytes(vm.eval_alloc, mod.str_pool[d.a:end_off])
	if !ok {
		vm_fail_oom(f)
		return
	}
	finish_eval_node(vm, f, vb, val_bytes(bs))
}

@(private = "file")
eval_const_and_leaf :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	frame: ^Eval_Frame,
	op: core_ir.Core_Op,
) {
	d := vm.mod.data[u32(frame.node_id)]
	vb := frame.val_base
	switch op {
	case .Const_Unit:
		finish_eval_node(vm, f, vb, val_unit())
	case .Const_Bool:
		finish_eval_node(vm, f, vb, val_bool(d.a != 0))
	case .Const_Int, .Const_Float, .Const_String, .Const_Bytes:
		eval_const_pool_leaf(vm, f, vb, d, op)
	case .Local_Get:
		if v, ok := read_local_val(vm, f, core_ir.Local_Id(d.a)); ok {
			finish_eval_node(vm, f, vb, v)
		}
	case .Global_Ref:
		if d.a == 0 || int(d.a) >= len(vm.globals) || !vm.global_ready[d.a] {
			vm_trap_defect(f, .Unreachable, "uninitialized global reference")
			return
		}
		finish_eval_node(vm, f, vb, vm.globals[d.a])
	case .Fn_Ref:
		v, ok := val_make_closure(vm.eval_alloc, base.Func_Id(d.a), nil)
		if !ok {
			vm_fail_oom(f)
			return
		}
		finish_eval_node(vm, f, vb, v)
	case .Option_None:
		finish_eval_node(vm, f, vb, val_option_none())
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
}

@(private = "file")
eval_bin_int_trapping :: proc(
	f: ^Fiber_State,
	bop: core_ir.Core_Bin_Op,
	a: i64,
	b: i64,
) -> (Val, bool) {
	switch bop {
	case .Add_Int:
		r, ok := base.checked_add_i64(a, b)
		if !ok {
			vm_trap_defect(f, .Int_Overflow, "integer addition overflow")
			return val_unit(), false
		}
		return val_int(r), true
	case .Sub_Int:
		r, ok := base.checked_sub_i64(a, b)
		if !ok {
			vm_trap_defect(f, .Int_Overflow, "integer subtraction overflow")
			return val_unit(), false
		}
		return val_int(r), true
	case .Mul_Int:
		r, ok := base.checked_mul_i64(a, b)
		if !ok {
			vm_trap_defect(f, .Int_Overflow, "integer multiplication overflow")
			return val_unit(), false
		}
		return val_int(r), true
	case .Div_Int:
		if b == 0 {
			vm_trap_defect(f, .Div_By_Zero, "integer division by zero")
			return val_unit(), false
		}
		r, ok := base.checked_div_i64(a, b)
		if !ok {
			vm_trap_defect(f, .Int_Overflow, "integer division overflow")
			return val_unit(), false
		}
		return val_int(r), true
	case .Rem_Int:
		if b == 0 {
			vm_trap_defect(f, .Div_By_Zero, "integer remainder by zero")
			return val_unit(), false
		}
		r, ok := base.checked_rem_i64(a, b)
		if !ok {
			vm_trap_defect(f, .Int_Overflow, "integer remainder overflow")
			return val_unit(), false
		}
		return val_int(r), true
	case .Add_Wrap, .Sub_Wrap, .Mul_Wrap, .Add_Float, .Sub_Float, .Mul_Float, .Div_Float,
		.Rem_Float, .Bit_Or, .Bit_Xor, .Bit_And, .Shl, .Shr, .Ushr, .Eq_Prim, .Neq_Prim, .Ref_Eq,
		.Lt_Int,
		.Lte_Int, .Gt_Int, .Gte_Int, .Lt_Float, .Lte_Float, .Gt_Float, .Gte_Float, .Lt_Str,
		.Lte_Str, .Gt_Str, .Gte_Str, .And_Bool, .Or_Bool:
		unreachable()
	}
	unreachable()
}

@(private = "file")
eval_bin_int_wrap_bit_cmp :: proc(bop: core_ir.Core_Bin_Op, a: i64, b: i64) -> Val {
	switch bop {
	case .Add_Wrap:
		return val_int(base.wrapping_add_i64(a, b))
	case .Sub_Wrap:
		return val_int(base.wrapping_sub_i64(a, b))
	case .Mul_Wrap:
		return val_int(base.wrapping_mul_i64(a, b))
	case .Bit_Or:
		return val_int(a | b)
	case .Bit_Xor:
		return val_int(a ~ b)
	case .Bit_And:
		return val_int(a & b)
	case .Shl:
		return val_int(i64(u64(a) << (u64(b) & 63)))
	case .Shr:
		return val_int(a >> (u64(b) & 63))
	case .Ushr:
		return val_int(i64(u64(a) >> (u64(b) & 63)))
	case .Lt_Int:
		return val_bool(a < b)
	case .Lte_Int:
		return val_bool(a <= b)
	case .Gt_Int:
		return val_bool(a > b)
	case .Gte_Int:
		return val_bool(a >= b)
	case .Add_Int, .Sub_Int, .Mul_Int, .Div_Int, .Rem_Int, .Add_Float, .Sub_Float, .Mul_Float,
		.Div_Float, .Rem_Float, .Eq_Prim, .Neq_Prim, .Ref_Eq, .Lt_Float, .Lte_Float, .Gt_Float,
		.Gte_Float,
		.Lt_Str, .Lte_Str, .Gt_Str, .Gte_Str, .And_Bool, .Or_Bool:
		unreachable()
	}
	unreachable()
}

@(private = "file")
eval_bin_value :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	bop: core_ir.Core_Bin_Op,
	lhs: Val,
	rhs: Val,
) -> (Val, bool) {
	switch bop {
	case .Add_Int, .Sub_Int, .Mul_Int, .Div_Int, .Rem_Int:
		return eval_bin_int_trapping(f, bop, lhs.data.int_val, rhs.data.int_val)
	case .Add_Wrap, .Sub_Wrap, .Mul_Wrap, .Bit_Or, .Bit_Xor, .Bit_And, .Shl, .Shr, .Ushr, .Lt_Int,
		.Lte_Int, .Gt_Int, .Gte_Int:
		return eval_bin_int_wrap_bit_cmp(bop, lhs.data.int_val, rhs.data.int_val), true
	case .Add_Float:
		return val_float(lhs.data.float_val + rhs.data.float_val), true
	case .Sub_Float:
		return val_float(lhs.data.float_val - rhs.data.float_val), true
	case .Mul_Float:
		return val_float(lhs.data.float_val * rhs.data.float_val), true
	case .Div_Float:
		return val_float(lhs.data.float_val / rhs.data.float_val), true
	case .Rem_Float:
		return val_float(math.mod_f64(lhs.data.float_val, rhs.data.float_val)), true
	case .Lt_Float:
		return val_bool(lhs.data.float_val < rhs.data.float_val), true
	case .Lte_Float:
		return val_bool(lhs.data.float_val <= rhs.data.float_val), true
	case .Gt_Float:
		return val_bool(lhs.data.float_val > rhs.data.float_val), true
	case .Gte_Float:
		return val_bool(lhs.data.float_val >= rhs.data.float_val), true
	case .Lt_Str:
		return val_bool(lhs.data.str_val < rhs.data.str_val), true
	case .Lte_Str:
		return val_bool(lhs.data.str_val <= rhs.data.str_val), true
	case .Gt_Str:
		return val_bool(lhs.data.str_val > rhs.data.str_val), true
	case .Gte_Str:
		return val_bool(lhs.data.str_val >= rhs.data.str_val), true
	case .Eq_Prim:
		return val_bool(val_eq(vm.mod, lhs, rhs)), true
	case .Neq_Prim:
		return val_bool(!val_eq(vm.mod, lhs, rhs)), true
	case .Ref_Eq:
		return val_bool(val_ref_eq(lhs, rhs)), true
	case .And_Bool:
		return val_bool(lhs.data.bool_val && rhs.data.bool_val), true
	case .Or_Bool:
		return val_bool(lhs.data.bool_val || rhs.data.bool_val), true
	}
	unreachable()
}

@(private = "file")
step_binary_op :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	d := vm.mod.data[u32(frame.node_id)]
	bop := core_ir.Core_Bin_Op(d.b)
	if frame.step == 0 {
		frame.step = 1
		_ = fiber_push_node(vm, f, base.Core_Id(vm.mod.extra[d.a]))
		return
	}
	if frame.step == 1 {
		lhs := f.vals[frame.val_base]
		if bop == .And_Bool && !lhs.data.bool_val {
			finish_eval_node(vm, f, frame.val_base, val_bool(false))
			return
		}
		if bop == .Or_Bool && lhs.data.bool_val {
			finish_eval_node(vm, f, frame.val_base, val_bool(true))
			return
		}
		frame.step = 2
		_ = fiber_push_node(vm, f, base.Core_Id(vm.mod.extra[d.a + 1]))
		return
	}
	res, ok := eval_bin_value(vm, f, bop, f.vals[frame.val_base], f.vals[frame.val_base + 1])
	if ok {
		finish_eval_node(vm, f, frame.val_base, res)
	}
}

@(private = "file")
step_unary_op :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	d := vm.mod.data[u32(frame.node_id)]
	if frame.step == 0 {
		frame.step = 1
		_ = fiber_push_node(vm, f, base.Core_Id(d.b))
		return
	}
	v := f.vals[frame.val_base]
	switch core_ir.Core_Unary_Op(d.a) {
	case .Neg_Int:
		r, ok := base.checked_neg_i64(v.data.int_val)
		if !ok {
			vm_trap_defect(f, .Int_Overflow, "integer negation overflow")
			return
		}
		finish_eval_node(vm, f, frame.val_base, val_int(r))
	case .Neg_Float:
		finish_eval_node(vm, f, frame.val_base, val_float(-v.data.float_val))
	case .Not_Bool:
		finish_eval_node(vm, f, frame.val_base, val_bool(!v.data.bool_val))
	case .Bit_Not:
		finish_eval_node(vm, f, frame.val_base, val_int(~v.data.int_val))
	case .Int_To_Float:
		finish_eval_node(vm, f, frame.val_base, val_float(f64(v.data.int_val)))
	}
}

@(private = "file")
step_string_concat :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	d := vm.mod.data[u32(frame.node_id)]
	if step_extra_children(vm, f, frame, d.a, d.b) {
		return
	}
	vb := frame.val_base
	bb: base.Byte_Builder
	base.builder_init(&bb, vm.scratch_alloc)
	defer base.builder_destroy(&bb)
	for i := u32(0); i < d.b; i += 1 {
		v := f.vals[vb + i]
		ok := base.push_string(&bb, v.data.str_val) if v.kind == .String else
			write_val_show(vm.mod, v, &bb)
		if !ok {
			vm_trap_defect(f, .Capacity_Exceeded, "string concat capacity exceeded")
			return
		}
	}
	out_s, s_ok := t0_clone_string(vm.eval_alloc, base.get_builder_string(&bb))
	if !s_ok {
		vm_fail_oom(f)
		return
	}
	finish_eval_node(vm, f, vb, val_string(out_s))
}

@(private = "file")
step_format_show_print :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	frame: ^Eval_Frame,
	op: core_ir.Core_Op,
) {
	d := vm.mod.data[u32(frame.node_id)]
	vb := frame.val_base
	if frame.step == 0 {
		frame.step = 1
		_ = fiber_push_node(vm, f, base.Core_Id(d.a))
		return
	}
	v := f.vals[vb]
	if op == .Print_Val {
		ok := base.push_string(vm.stdout, v.data.str_val) if v.kind == .String else
			write_val_show(vm.mod, v, vm.stdout)
		if !ok || !base.push_byte(vm.stdout, '\n') {
			vm_trap_defect(f, .Capacity_Exceeded, "stdout capacity exceeded")
			return
		}
		finish_eval_node(vm, f, vb, val_unit())
		return
	}
	if op == .Show_Value && d.b != 0 && int(d.b) < len(vm.mod.funcs) {
		arg := [1]Val{v}
		f.val_len = vb
		f.frame_len -= 1
		_ = vm_invoke_func(vm, f, base.Func_Id(d.b), arg[:], nil, false)
		return
	}
	bb: base.Byte_Builder
	base.builder_init(&bb, vm.scratch_alloc)
	defer base.builder_destroy(&bb)
	ok: bool
	if op == .String_Format {
		spec_str := get_interned_name(vm.mod, base.Str_Id(d.b))
		ok = format_val_with_spec(vm.mod, v, spec_str, vm.scratch_alloc, &bb)
	} else {
		ok = write_val_show(vm.mod, v, &bb)
	}
	if !ok {
		vm_trap_defect(f, .Capacity_Exceeded, "format capacity exceeded")
		return
	}
	out_s, s_ok := t0_clone_string(vm.eval_alloc, base.get_builder_string(&bb))
	if !s_ok {
		vm_fail_oom(f)
		return
	}
	finish_eval_node(vm, f, vb, val_string(out_s))
}

@(private = "file")
step_assert_and_trap :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	frame: ^Eval_Frame,
	op: core_ir.Core_Op,
) {
	d := vm.mod.data[u32(frame.node_id)]
	vb := frame.val_base
	if op == .Defect_Trap {
		if frame.step == 0 && base.Core_Id(d.b) != base.INVALID_CORE {
			frame.step = 1
			_ = fiber_push_node(vm, f, base.Core_Id(d.b))
			return
		}
		msg := core_ir.get_defect_kind_name(core_ir.Defect_Kind(d.a))
		if frame.step == 1 && f.vals[vb].kind == .String {
			msg = f.vals[vb].data.str_val
		}
		vm_trap_defect(f, core_ir.Defect_Kind(d.a), msg)
		return
	}
	if op == .Assert_Cond {
		if frame.step == 0 {
			frame.step = 1
			_ = fiber_push_node(vm, f, base.Core_Id(d.a))
			return
		}
		if frame.step == 1 {
			if f.vals[vb].data.bool_val {
				finish_eval_node(vm, f, vb, val_unit())
				return
			}
			if base.Core_Id(d.b) != base.INVALID_CORE {
				frame.step = 2
				_ = fiber_push_node(vm, f, base.Core_Id(d.b))
				return
			}
			vm_trap_defect(f, .Assert_Fail, "assertion failed")
			return
		}
		mv := f.vals[vb + 1]
		vm_trap_defect(f, .Assert_Fail, mv.data.str_val if mv.kind == .String else "assertion failed")
		return
	}
	if step_extra_children(vm, f, frame, d.a, 2) {
		return
	}
	if frame.step == 2 {
		if val_eq(vm.mod, f.vals[vb], f.vals[vb + 1]) {
			finish_eval_node(vm, f, vb, val_unit())
			return
		}
		msg_id := base.Core_Id(vm.mod.extra[d.a + 2])
		if msg_id != base.INVALID_CORE {
			frame.step = 3
			_ = fiber_push_node(vm, f, msg_id)
			return
		}
		vm_trap_defect(f, .Assert_Eq_Fail, "assertEq failed")
		return
	}
	mv := f.vals[vb + 2]
	vm_trap_defect(f, .Assert_Eq_Fail, mv.data.str_val if mv.kind == .String else "assertEq failed")
}

@(private = "file")
step_local_set_eq_cmp :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	frame: ^Eval_Frame,
	op: core_ir.Core_Op,
) {
	d := vm.mod.data[u32(frame.node_id)]
	vb := frame.val_base
	if op == .Local_Set || op == .Let_Bind {
		if frame.step == 0 {
			frame.step = 1
			_ = fiber_push_node(vm, f, base.Core_Id(d.b))
			return
		}
		if write_local_val(vm, f, core_ir.Local_Id(d.a), f.vals[vb]) {
			finish_eval_node(vm, f, vb, val_unit())
		}
		return
	}
	if step_pair_children(vm, f, frame, base.Core_Id(d.a), base.Core_Id(d.b)) {
		return
	}
	if op == .Eq_Value {
		finish_eval_node(vm, f, vb, val_bool(val_eq(vm.mod, f.vals[vb], f.vals[vb + 1])))
	} else {
		finish_eval_node(vm, f, vb, val_int(val_compare(vm.mod, f.vals[vb], f.vals[vb + 1])))
	}
}

@(private = "file")
find_record_field_idx :: proc(
	fields: []Val_Record_Field,
	name: base.Str_Id,
	hint: u32,
) -> (u32, bool) {
	if hint != core_ir.OPEN_FIELD_INDEX && int(hint) < len(fields) {
		if name == base.INVALID_STR || (fields[hint].name == name && fields[hint].occ_index == 0) {
			return hint, true
		}
	}
	for fld, idx in fields {
		if fld.name == name && fld.occ_index == 0 {
			return u32(idx), true
		}
	}
	return 0, false
}

@(private = "file")
step_record_new_and_get :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	frame: ^Eval_Frame,
	op: core_ir.Core_Op,
) {
	mod := vm.mod
	d := mod.data[u32(frame.node_id)]
	vb := frame.val_base
	if op == .Record_New {
		if step_extra_children(vm, f, frame, d.a, d.b) {
			return
		}
		ty_id := mod.types[u32(frame.node_id)]
		has_td := int(ty_id) < len(mod.types_table)
		td := mod.types_table[u32(ty_id)] if has_td else core_ir.Core_Type_Desc{}
		fields, ok := t0_alloc_slice(vm.eval_alloc, Val_Record_Field, d.b)
		if !ok {
			vm_fail_oom(f)
			return
		}
		for i := u32(0); i < d.b; i += 1 {
			fname := base.INVALID_STR
			occ: u16 = 0
			if has_td && i < u32(td.fields_len) && int(td.fields_start + i) < len(mod.fields_table) {
				tf := mod.fields_table[td.fields_start + i]
				fname = tf.name
				occ = tf.occ_index
			}
			fields[i] = Val_Record_Field{name = fname, occ_index = occ, val = f.vals[vb + i]}
		}
		sort_record_fields(mod, fields)
		rec_v, r_ok := val_make_record(vm.eval_alloc, ty_id, fields)
		if !r_ok {
			vm_fail_oom(f)
			return
		}
		finish_eval_node(vm, f, vb, rec_v)
		return
	}
	if frame.step == 0 {
		frame.step = 1
		_ = fiber_push_node(vm, f, base.Core_Id(mod.extra[d.a]))
		return
	}
	rec, rec_ok := as_record_val(f.vals[vb])
	if !rec_ok {
		vm_trap_defect(f, .Unreachable, "expected record value")
		return
	}
	idx, found := find_record_field_idx(rec.fields, base.Str_Id(mod.extra[d.a + 1]), d.b)
	if !found {
		vm_trap_defect(f, .Missing_Key, "record field not found")
		return
	}
	finish_eval_node(vm, f, vb, rec.fields[idx].val)
}

@(private = "file")
step_record_update :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	mod := vm.mod
	d := mod.data[u32(frame.node_id)]
	vb := frame.val_base
	if frame.step == 0 {
		frame.step = 1
		_ = fiber_push_node(vm, f, base.Core_Id(mod.extra[d.a]))
		return
	}
	if frame.step - 1 < d.b {
		upd_val := base.Core_Id(mod.extra[d.a + 1 + (frame.step - 1) * 3 + 2])
		frame.step += 1
		_ = fiber_push_node(vm, f, upd_val)
		return
	}
	base_rec, rec_ok := as_record_val(f.vals[vb])
	if !rec_ok {
		vm_trap_defect(f, .Unreachable, "expected record value")
		return
	}
	nf, ok := t0_alloc_slice(vm.eval_alloc, Val_Record_Field, u32(len(base_rec.fields)))
	if !ok {
		vm_fail_oom(f)
		return
	}
	copy(nf, base_rec.fields)
	for i := u32(0); i < d.b; i += 1 {
		pos := d.a + 1 + i * 3
		if slot, found := find_record_field_idx(
			nf, base.Str_Id(mod.extra[pos]), mod.extra[pos + 1],
		); found {
			nf[slot].val = f.vals[vb + 1 + i]
		}
	}
	rv, r_ok := val_make_record(vm.eval_alloc, mod.types[u32(frame.node_id)], nf)
	if !r_ok {
		vm_fail_oom(f)
		return
	}
	finish_eval_node(vm, f, vb, rv)
}

@(private = "file")
step_record_extend :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	mod := vm.mod
	d := mod.data[u32(frame.node_id)]
	if step_extra_children(vm, f, frame, d.a, 2) {
		return
	}
	vb := frame.val_base
	fname := base.Str_Id(d.b)
	base_rec, rec_ok := as_record_val(f.vals[vb])
	if !rec_ok {
		vm_trap_defect(f, .Unreachable, "expected record value")
		return
	}
	nf, ok := t0_alloc_slice(vm.eval_alloc, Val_Record_Field, u32(len(base_rec.fields) + 1))
	if !ok {
		vm_fail_oom(f)
		return
	}
	for fld, i in base_rec.fields {
		upd := fld
		if upd.name == fname {
			upd.occ_index += 1
		}
		nf[i] = upd
	}
	nf[len(base_rec.fields)] = Val_Record_Field{name = fname, occ_index = 0, val = f.vals[vb + 1]}
	sort_record_fields(mod, nf)
	rv, r_ok := val_make_record(vm.eval_alloc, mod.types[u32(frame.node_id)], nf)
	if !r_ok {
		vm_fail_oom(f)
		return
	}
	finish_eval_node(vm, f, vb, rv)
}

@(private = "file")
step_record_restrict :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	mod := vm.mod
	d := mod.data[u32(frame.node_id)]
	vb := frame.val_base
	if frame.step == 0 {
		frame.step = 1
		_ = fiber_push_node(vm, f, base.Core_Id(d.a))
		return
	}
	fname := base.Str_Id(d.b)
	base_rec, rec_ok := as_record_val(f.vals[vb])
	if !rec_ok {
		vm_trap_defect(f, .Unreachable, "expected record value")
		return
	}
	out_cnt := u32(0)
	for fld in base_rec.fields {
		if !(fld.name == fname && fld.occ_index == 0) {
			out_cnt += 1
		}
	}
	nf, ok := t0_alloc_slice(vm.eval_alloc, Val_Record_Field, out_cnt)
	if !ok {
		vm_fail_oom(f)
		return
	}
	w := u32(0)
	for fld in base_rec.fields {
		if fld.name == fname && fld.occ_index == 0 {
			continue
		}
		upd := fld
		if upd.name == fname && upd.occ_index > 0 {
			upd.occ_index -= 1
		}
		nf[w] = upd
		w += 1
	}
	sort_record_fields(mod, nf)
	rv, r_ok := val_make_record(vm.eval_alloc, mod.types[u32(frame.node_id)], nf)
	if !r_ok {
		vm_fail_oom(f)
		return
	}
	finish_eval_node(vm, f, vb, rv)
}

@(private = "file")
step_record_extend_restrict :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	frame: ^Eval_Frame,
	is_extend: bool,
) {
	if is_extend {
		step_record_extend(vm, f, frame)
	} else {
		step_record_restrict(vm, f, frame)
	}
}

@(private = "file")
step_tuple_and_option :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	frame: ^Eval_Frame,
	op: core_ir.Core_Op,
) {
	d := vm.mod.data[u32(frame.node_id)]
	vb := frame.val_base
	if op == .Tuple_New {
		if step_extra_children(vm, f, frame, d.a, d.b) {
			return
		}
		elems, ok := t0_alloc_slice(vm.eval_alloc, Val, d.b)
		if !ok {
			vm_fail_oom(f)
			return
		}
		copy(elems, f.vals[vb : vb + d.b])
		tv, t_ok := val_make_tuple(vm.eval_alloc, elems)
		if !t_ok {
			vm_fail_oom(f)
			return
		}
		finish_eval_node(vm, f, vb, tv)
		return
	}
	if frame.step == 0 {
		frame.step = 1
		_ = fiber_push_node(vm, f, base.Core_Id(d.a))
		return
	}
	v := f.vals[vb]
	if op == .Tuple_Get {
		elems, t_ok := as_tuple_elems(v)
		if !t_ok {
			vm_trap_defect(f, .Unreachable, "expected tuple value")
			return
		}
		if int(d.b) >= len(elems) {
			vm_trap_defect(f, .Index_Bounds, "tuple index out of bounds")
			return
		}
		finish_eval_node(vm, f, vb, elems[d.b])
	} else if op == .Option_Some {
		ov, o_ok := val_option_some(vm.eval_alloc, v)
		if !o_ok {
			vm_fail_oom(f)
			return
		}
		finish_eval_node(vm, f, vb, ov)
	} else if op == .Option_Is_Some {
		finish_eval_node(vm, f, vb, val_bool(v.kind == .Option_Some))
	} else {
		if v.kind != .Option_Some || v.data.opt_val == nil {
			vm_trap_defect(f, .Unwrap_None, "unwrapped None option")
			return
		}
		finish_eval_node(vm, f, vb, v.data.opt_val^)
	}
}

@(private = "file")
step_variant_field_set :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	d := vm.mod.data[u32(frame.node_id)]
	vb := frame.val_base
	if step_extra_children(vm, f, frame, d.a, 2) {
		return
	}
	vr, ok := as_variant_val(f.vals[vb])
	if !ok {
		vm_trap_defect(f, .Unreachable, "expected variant value")
		return
	}
	if int(d.b) >= len(vr.fields) {
		vm_trap_defect(f, .Index_Bounds, "variant field index out of bounds")
		return
	}
	vr.fields[d.b] = f.vals[vb + 1]
	finish_eval_node(vm, f, vb, val_unit())
}

@(private = "file")
step_variant_ops :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	frame: ^Eval_Frame,
	op: core_ir.Core_Op,
) {
	mod := vm.mod
	d := mod.data[u32(frame.node_id)]
	vb := frame.val_base
	if op == .Variant_New {
		cnt := mod.extra[d.a]
		if step_extra_children(vm, f, frame, d.a + 1, cnt) {
			return
		}
		fields, ok := t0_alloc_slice(vm.eval_alloc, Val, cnt)
		if !ok {
			vm_fail_oom(f)
			return
		}
		copy(fields, f.vals[vb : vb + cnt])
		vv, v_ok := val_make_variant(vm.eval_alloc, mod.types[u32(frame.node_id)], d.b, fields)
		if !v_ok {
			vm_fail_oom(f)
			return
		}
		finish_eval_node(vm, f, vb, vv)
		return
	}
	if op == .Variant_Tag {
		if frame.step == 0 {
			frame.step = 1
			_ = fiber_push_node(vm, f, base.Core_Id(d.a))
			return
		}
		vr, ok := as_variant_val(f.vals[vb])
		if !ok {
			vm_trap_defect(f, .Unreachable, "expected variant value")
			return
		}
		finish_eval_node(vm, f, vb, val_int(i64(vr.tag)))
		return
	}
	if op == .Variant_Field_Set {
		step_variant_field_set(vm, f, frame)
		return
	}
	if frame.step == 0 {
		frame.step = 1
		_ = fiber_push_node(vm, f, base.Core_Id(mod.extra[d.a]))
		return
	}
	vr, ok := as_variant_val(f.vals[vb])
	if !ok {
		vm_trap_defect(f, .Unreachable, "expected variant value")
		return
	}
	if int(d.b) >= len(vr.fields) {
		vm_trap_defect(f, .Index_Bounds, "variant field index out of bounds")
		return
	}
	finish_eval_node(vm, f, vb, vr.fields[d.b])
}

@(private = "file")
step_list_get :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	d := vm.mod.data[u32(frame.node_id)]
	if step_pair_children(vm, f, frame, base.Core_Id(d.a), base.Core_Id(d.b)) {
		return
	}
	vb := frame.val_base
	elems, l_ok := as_list_elems(f.vals[vb])
	if !l_ok {
		vm_trap_defect(f, .Unreachable, "expected list value")
		return
	}
	if f.vals[vb + 1].kind != .Int {
		vm_trap_defect(f, .Unreachable, "expected int list index")
		return
	}
	want_opt := is_opt_get_result(vm.mod, frame.node_id, base.Core_Id(d.a), false)
	idx := f.vals[vb + 1].data.int_val
	if idx < 0 || idx >= i64(len(elems)) {
		if want_opt {
			finish_eval_node(vm, f, vb, val_option_none())
			return
		}
		vm_trap_defect(f, .Index_Bounds, "list index out of bounds")
		return
	}
	if want_opt {
		ov, o_ok := val_option_some(vm.eval_alloc, elems[idx])
		if !o_ok {
			vm_fail_oom(f)
			return
		}
		finish_eval_node(vm, f, vb, ov)
		return
	}
	finish_eval_node(vm, f, vb, elems[idx])
}

@(private = "file")
step_list_new_get_len :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	frame: ^Eval_Frame,
	op: core_ir.Core_Op,
) {
	if op == .List_Get {
		step_list_get(vm, f, frame)
		return
	}
	d := vm.mod.data[u32(frame.node_id)]
	vb := frame.val_base
	if op == .List_New {
		if step_extra_children(vm, f, frame, d.a, d.b) {
			return
		}
		elems, ok := t0_alloc_slice(vm.eval_alloc, Val, d.b)
		if !ok {
			vm_fail_oom(f)
			return
		}
		copy(elems, f.vals[vb : vb + d.b])
		node_ty := vm.mod.types[u32(frame.node_id)]
		is_vec := int(node_ty) < len(vm.mod.types_table) &&
			vm.mod.types_table[u32(node_ty)].kind == .Vector
		lv: Val
		l_ok: bool
		if is_vec {
			lv, l_ok = val_make_vector(vm.eval_alloc, elems)
		} else {
			lv, l_ok = val_make_list(vm.eval_alloc, elems)
		}
		if !l_ok {
			vm_fail_oom(f)
			return
		}
		finish_eval_node(vm, f, vb, lv)
		return
	}
	if frame.step == 0 {
		frame.step = 1
		_ = fiber_push_node(vm, f, base.Core_Id(d.a))
		return
	}
	elems, l_ok := as_list_elems(f.vals[vb])
	if !l_ok {
		vm_trap_defect(f, .Unreachable, "expected list value")
		return
	}
	finish_eval_node(vm, f, vb, val_int(i64(len(elems))))
}

@(private = "file")
step_list_concat :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	d := vm.mod.data[u32(frame.node_id)]
	if step_pair_children(vm, f, frame, base.Core_Id(d.a), base.Core_Id(d.b)) {
		return
	}
	vb := frame.val_base
	a, ok_a := as_list_elems(f.vals[vb])
	b, ok_b := as_list_elems(f.vals[vb + 1])
	if !ok_a || !ok_b {
		vm_trap_defect(f, .Unreachable, "expected list value")
		return
	}
	total, ok_add := base.checked_add_u32(u32(len(a)), u32(len(b)))
	if !ok_add {
		vm_trap_defect(f, .Capacity_Exceeded, "list concat capacity exceeded")
		return
	}
	dst, ok := t0_alloc_slice(vm.eval_alloc, Val, total)
	if !ok {
		vm_fail_oom(f)
		return
	}
	copy(dst[:len(a)], a)
	copy(dst[len(a):], b)
	lv, l_ok := val_make_list(vm.eval_alloc, dst)
	if !l_ok {
		vm_fail_oom(f)
		return
	}
	finish_eval_node(vm, f, vb, lv)
}

@(private = "file")
step_list_set_concat_slice :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	frame: ^Eval_Frame,
	op: core_ir.Core_Op,
) {
	if op == .List_Concat {
		step_list_concat(vm, f, frame)
		return
	}
	d := vm.mod.data[u32(frame.node_id)]
	if step_extra_children(vm, f, frame, d.a, 3) {
		return
	}
	vb := frame.val_base
	src, l_ok := as_list_elems(f.vals[vb])
	if !l_ok {
		vm_trap_defect(f, .Unreachable, "expected list value")
		return
	}
	if op == .List_Set {
		if f.vals[vb + 1].kind != .Int {
			vm_trap_defect(f, .Unreachable, "expected int list index")
			return
		}
		idx := f.vals[vb + 1].data.int_val
		if idx < 0 || idx >= i64(len(src)) {
			vm_trap_defect(f, .Index_Bounds, "list set index out of bounds")
			return
		}
		dst, ok := t0_alloc_slice(vm.eval_alloc, Val, u32(len(src)))
		if !ok {
			vm_fail_oom(f)
			return
		}
		copy(dst, src)
		dst[idx] = f.vals[vb + 2]
		lv, mk_ok := val_make_list(vm.eval_alloc, dst)
		if !mk_ok {
			vm_fail_oom(f)
			return
		}
		finish_eval_node(vm, f, vb, lv)
		return
	}
	if f.vals[vb + 1].kind != .Int || f.vals[vb + 2].kind != .Int {
		vm_trap_defect(f, .Unreachable, "expected int slice bounds")
		return
	}
	st := f.vals[vb + 1].data.int_val
	en := f.vals[vb + 2].data.int_val
	if st < 0 || en < st || en > i64(len(src)) {
		vm_trap_defect(f, .Index_Bounds, "list slice out of bounds")
		return
	}
	dst, ok := t0_alloc_slice(vm.eval_alloc, Val, u32(en - st))
	if !ok {
		vm_fail_oom(f)
		return
	}
	copy(dst, src[st:en])
	lv, mk_ok := val_make_list(vm.eval_alloc, dst)
	if !mk_ok {
		vm_fail_oom(f)
		return
	}
	finish_eval_node(vm, f, vb, lv)
}

@(private = "package")
map_find_key :: proc(mod: ^core_ir.Core_Module, entries: []Val_Map_Entry, key: Val) -> (int, bool) {
	lo := 0
	hi := len(entries)
	for lo < hi {
		mid := lo + (hi - lo) / 2
		c := val_compare(mod, entries[mid].key, key)
		if c == 0 {
			return mid, true
		}
		if c < 0 {
			lo = mid + 1
		} else {
			hi = mid
		}
	}
	return lo, false
}

@(private = "package")
map_set_entry :: proc(
	vm: ^T0_VM,
	src: []Val_Map_Entry,
	key: Val,
	val: Val,
) -> ([]Val_Map_Entry, bool) {
	pos, found := map_find_key(vm.mod, src, key)
	if found {
		dst, ok := t0_alloc_slice(vm.eval_alloc, Val_Map_Entry, u32(len(src)))
		if !ok {
			return nil, false
		}
		copy(dst, src)
		dst[pos].val = val
		return dst, true
	}
	new_len, add_ok := base.checked_add_u32(u32(len(src)), 1)
	if !add_ok {
		return nil, false
	}
	dst, ok := t0_alloc_slice(vm.eval_alloc, Val_Map_Entry, new_len)
	if !ok {
		return nil, false
	}
	copy(dst[:pos], src[:pos])
	dst[pos] = Val_Map_Entry{key = key, val = val}
	copy(dst[pos + 1:], src[pos:])
	return dst, true
}

@(private = "file")
step_map_get :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	mod := vm.mod
	d := mod.data[u32(frame.node_id)]
	if step_pair_children(vm, f, frame, base.Core_Id(d.a), base.Core_Id(d.b)) {
		return
	}
	vb := frame.val_base
	mp, m_ok := as_map_val(f.vals[vb])
	if !m_ok {
		vm_trap_defect(f, .Unreachable, "expected map value")
		return
	}
	want_opt := is_opt_get_result(mod, frame.node_id, base.Core_Id(d.a), true)
	pos, found := map_find_key(mod, mp.entries, f.vals[vb + 1])
	if want_opt {
		if !found {
			finish_eval_node(vm, f, vb, val_option_none())
			return
		}
		ov, o_ok := val_option_some(vm.eval_alloc, mp.entries[pos].val)
		if !o_ok {
			vm_fail_oom(f)
			return
		}
		finish_eval_node(vm, f, vb, ov)
		return
	}
	if !found {
		vm_trap_defect(f, .Missing_Key, "map key not found")
		return
	}
	finish_eval_node(vm, f, vb, mp.entries[pos].val)
}

@(private = "file")
step_map_core_ops :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	frame: ^Eval_Frame,
	op: core_ir.Core_Op,
) {
	if op == .Map_Get {
		step_map_get(vm, f, frame)
		return
	}
	mod := vm.mod
	d := mod.data[u32(frame.node_id)]
	vb := frame.val_base
	if op == .Map_New {
		if step_extra_children(vm, f, frame, d.a + 1, d.b * 2) {
			return
		}
		entries: []Val_Map_Entry
		for i := u32(0); i < d.b; i += 1 {
			next_e, ok := map_set_entry(vm, entries, f.vals[vb + i * 2], f.vals[vb + i * 2 + 1])
			if !ok {
				vm_fail_oom(f)
				return
			}
			entries = next_e
		}
		mv, m_ok := val_make_map(vm.eval_alloc, base.Func_Id(mod.extra[d.a]), entries)
		if !m_ok {
			vm_fail_oom(f)
			return
		}
		finish_eval_node(vm, f, vb, mv)
		return
	}
	if step_extra_children(vm, f, frame, d.a, 3) {
		return
	}
	mp, mp_ok := as_map_val(f.vals[vb])
	if !mp_ok {
		vm_trap_defect(f, .Unreachable, "expected map value")
		return
	}
	next_e, ok := map_set_entry(vm, mp.entries, f.vals[vb + 1], f.vals[vb + 2])
	if !ok {
		vm_fail_oom(f)
		return
	}
	mv, m_ok := val_make_map(vm.eval_alloc, mp.cmp_fn, next_e)
	if !m_ok {
		vm_fail_oom(f)
		return
	}
	finish_eval_node(vm, f, vb, mv)
}

@(private = "file")
step_ref_and_range_ops :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	frame: ^Eval_Frame,
	op: core_ir.Core_Op,
) {
	d := vm.mod.data[u32(frame.node_id)]
	vb := frame.val_base
	if op == .Range_New {
		if step_extra_children(vm, f, frame, d.a, 2) {
			return
		}
		rv, r_ok := val_make_range(
			vm.eval_alloc, f.vals[vb].data.int_val, f.vals[vb + 1].data.int_val, d.b != 0,
		)
		if !r_ok {
			vm_fail_oom(f)
			return
		}
		finish_eval_node(vm, f, vb, rv)
		return
	}
	if op == .Ref_Set {
		if step_pair_children(vm, f, frame, base.Core_Id(d.a), base.Core_Id(d.b)) {
			return
		}
		rid := u32(f.vals[vb].data.ref_id)
		if f.vals[vb].kind != .Ref || rid == 0 || rid >= vm.ref_len {
			vm_trap_defect(f, .Unreachable, "invalid ref handle")
			return
		}
		vm.refs[rid] = f.vals[vb + 1]
		finish_eval_node(vm, f, vb, val_unit())
		return
	}
	if frame.step == 0 {
		frame.step = 1
		_ = fiber_push_node(vm, f, base.Core_Id(d.a))
		return
	}
	if op == .Ref_Get {
		rid := u32(f.vals[vb].data.ref_id)
		if f.vals[vb].kind != .Ref || rid == 0 || rid >= vm.ref_len {
			vm_trap_defect(f, .Unreachable, "invalid ref handle")
			return
		}
		finish_eval_node(vm, f, vb, vm.refs[rid])
		return
	}
	if vm.ref_len >= MAX_T0_REFS {
		vm_trap_defect(f, .Capacity_Exceeded, "max refs exceeded")
		return
	}
	if int(vm.ref_len) >= len(vm.refs) {
		grown, ok := t0_grow_slice(vm.eval_alloc, vm.refs, min(MAX_T0_REFS, u32(len(vm.refs)) * 2))
		if !ok {
			vm_fail_oom(f)
			return
		}
		vm.refs = grown
	}
	rid := Ref_Id(vm.ref_len)
	vm.refs[vm.ref_len] = f.vals[vb]
	vm.ref_len += 1
	finish_eval_node(vm, f, vb, val_ref(rid))
}

@(private = "file")
match_switch_target :: proc(
	mod: ^core_ir.Core_Module,
	d: core_ir.Core_Node_Data,
	op: core_ir.Core_Op,
	scrut: Val,
) -> (base.Core_Id, bool) {
	target := base.Core_Id(mod.extra[d.a + 1])
	if op == .Switch_Tag {
		tag_v: u32
		if vr, ok := as_variant_val(scrut); ok {
			tag_v = vr.tag
		} else if scrut.kind == .Int {
			tag_v = u32(scrut.data.int_val)
		} else if scrut.kind == .Bool {
			tag_v = u32(1 if scrut.data.bool_val else 0)
		} else {
			return base.INVALID_CORE, false
		}
		for i := u32(0); i < d.b; i += 1 {
			pos := d.a + 2 + i * 2
			if mod.extra[pos] == tag_v {
				return base.Core_Id(mod.extra[pos + 1]), true
			}
		}
		return target, true
	}
	if op == .Switch_Int {
		if scrut.kind != .Int {
			return base.INVALID_CORE, false
		}
		for i := u32(0); i < d.b; i += 1 {
			pos := d.a + 2 + i * 2
			pidx := mod.extra[pos]
			if int(pidx) < len(mod.int_pool) && mod.int_pool[pidx] == scrut.data.int_val {
				return base.Core_Id(mod.extra[pos + 1]), true
			}
		}
		return target, true
	}
	if scrut.kind != .String {
		return base.INVALID_CORE, false
	}
	for i := u32(0); i < d.b; i += 1 {
		pos := d.a + 2 + i * 3
		off := mod.extra[pos]
		end_off, add_ok := base.checked_add_u32(off, mod.extra[pos + 1])
		if add_ok && int(end_off) <= len(mod.str_pool) &&
			string(mod.str_pool[off:end_off]) == scrut.data.str_val {
			return base.Core_Id(mod.extra[pos + 2]), true
		}
	}
	return target, true
}

@(private = "file")
step_switch_node :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	frame: ^Eval_Frame,
	op: core_ir.Core_Op,
) {
	mod := vm.mod
	d := mod.data[u32(frame.node_id)]
	vb := frame.val_base
	if frame.step == 0 {
		frame.step = 1
		_ = fiber_push_node(vm, f, base.Core_Id(mod.extra[d.a]))
		return
	}
	target, ok := match_switch_target(mod, d, op, f.vals[vb])
	if !ok {
		vm_trap_defect(f, .Unreachable, "invalid switch scrutinee value")
		return
	}
	if target == base.INVALID_CORE {
		vm_trap_defect(f, .Unreachable, "non-exhaustive switch")
		return
	}
	f.val_len = vb
	f.frame_len -= 1
	_ = fiber_push_node(vm, f, target)
}

@(private = "file")
step_loop_for_init :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	frame: ^Eval_Frame,
	is_range: bool,
) {
	mod := vm.mod
	d := mod.data[u32(frame.node_id)]
	vb := frame.val_base
	nid := frame.node_id
	if is_range {
		if step_extra_children(vm, f, frame, d.a + 1, 2) {
			return
		}
		st_v := f.vals[vb].data.int_val
		en_v := f.vals[vb + 1].data.int_val
		inc := d.b != 0
		ls, ok := t0_alloc_one(vm.eval_alloc, Loop_State)
		if !ok {
			vm_fail_oom(f)
			return
		}
		ls^ = Loop_State{
			iter_local = core_ir.Local_Id(mod.extra[d.a]),
			cur_i64    = st_v,
			end_i64    = en_v,
			inclusive  = inc,
			done       = (st_v > en_v) if inc else (st_v >= en_v),
		}
		f.val_len = vb
		f.frame_len -= 1
		_ = fiber_push_frame(vm, f, Eval_Frame{
			kind = .Loop_For_Range, node_id = nid, val_base = vb, loop_st = ls,
		})
		return
	}
	if frame.step == 0 {
		frame.step = 1
		_ = fiber_push_node(vm, f, base.Core_Id(mod.extra[d.a + 1]))
		return
	}
	coll := f.vals[vb]
	ls, ok := t0_alloc_one(vm.eval_alloc, Loop_State)
	if !ok {
		vm_fail_oom(f)
		return
	}
	ls^ = Loop_State{iter_local = core_ir.Local_Id(mod.extra[d.a]), iter_val = coll}
	if r, r_ok := as_range_val(coll); r_ok {
		ls.cur_i64 = r.start
		ls.end_i64 = r.end
		ls.inclusive = r.inclusive
		ls.done = (r.start > r.end) if r.inclusive else (r.start >= r.end)
	}
	f.val_len = vb
	f.frame_len -= 1
	_ = fiber_push_frame(vm, f, Eval_Frame{
		kind = .Loop_For_Each, node_id = nid, val_base = vb, loop_st = ls,
	})
}

@(private = "file")
step_seq_if_loops :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	frame: ^Eval_Frame,
	op: core_ir.Core_Op,
) {
	mod := vm.mod
	d := mod.data[u32(frame.node_id)]
	vb := frame.val_base
	nid := frame.node_id
	if op == .Seq {
		if d.b == 0 {
			finish_eval_node(vm, f, vb, val_unit())
			return
		}
		if frame.step > 0 && frame.step < d.b {
			f.val_len = vb
		}
		if step_extra_children(vm, f, frame, d.a, d.b) {
			return
		}
		finish_eval_node(vm, f, vb, f.vals[vb])
	} else if op == .If_Branch {
		if frame.step == 0 {
			frame.step = 1
			_ = fiber_push_node(vm, f, base.Core_Id(mod.extra[d.a]))
			return
		}
		cond := f.vals[vb].data.bool_val
		branch := base.Core_Id(mod.extra[d.a + 1]) if cond else base.Core_Id(mod.extra[d.a + 2])
		if branch == base.INVALID_CORE {
			finish_eval_node(vm, f, vb, val_unit())
			return
		}
		f.val_len = vb
		f.frame_len -= 1
		_ = fiber_push_node(vm, f, branch)
	} else if op == .Loop_While {
		f.frame_len -= 1
		_ = fiber_push_frame(vm, f, Eval_Frame{kind = .Loop_While, node_id = nid, val_base = vb})
	} else if op == .Loop_Infinite {
		f.frame_len -= 1
		_ = fiber_push_frame(vm, f, Eval_Frame{kind = .Loop_Infinite, node_id = nid, val_base = vb})
	} else {
		step_loop_for_init(vm, f, frame, op == .Loop_For_Range)
	}
}

@(private = "file")
step_jumps_and_try :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	frame: ^Eval_Frame,
	op: core_ir.Core_Op,
) {
	d := vm.mod.data[u32(frame.node_id)]
	vb := frame.val_base
	nid := frame.node_id
	if op == .Continue_Loop {
		f.val_len = vb
		f.frame_len -= 1
		f.unwind = Unwind_State{kind = .Continue}
	} else if op == .Break_Loop {
		if frame.step == 0 && base.Core_Id(d.a) != base.INVALID_CORE {
			frame.step = 1
			_ = fiber_push_node(vm, f, base.Core_Id(d.a))
			return
		}
		bv := f.vals[vb] if frame.step == 1 else val_unit()
		f.val_len = vb
		f.frame_len -= 1
		f.unwind = Unwind_State{kind = .Break, val = bv}
	} else if op == .Return_Val {
		if frame.step == 0 {
			frame.step = 1
			_ = fiber_push_node(vm, f, base.Core_Id(d.a))
			return
		}
		rv := f.vals[vb]
		f.val_len = vb
		f.frame_len -= 1
		f.unwind = Unwind_State{kind = .Return, val = rv}
	} else if op == .Labeled_Block {
		f.frame_len -= 1
		if fiber_push_frame(vm, f, Eval_Frame{
			kind = .Labeled_Block, node_id = nid, val_base = vb, label_id = core_ir.Label_Id(d.a),
		}) {
			_ = fiber_push_node(vm, f, base.Core_Id(d.b))
		}
	} else if op == .Labeled_Break {
		if frame.step == 0 && base.Core_Id(d.b) != base.INVALID_CORE {
			frame.step = 1
			_ = fiber_push_node(vm, f, base.Core_Id(d.b))
			return
		}
		lv := f.vals[vb] if frame.step == 1 else val_unit()
		f.val_len = vb
		f.frame_len -= 1
		f.unwind = Unwind_State{kind = .Labeled_Break, label_id = core_ir.Label_Id(d.a), val = lv}
	} else if op == .Try_Finally {
		ts, ok := t0_alloc_one(vm.eval_alloc, Try_Finally_State)
		if !ok {
			vm_fail_oom(f)
			return
		}
		f.frame_len -= 1
		if fiber_push_frame(vm, f, Eval_Frame{
			kind = .Try_Finally, node_id = nid, step = 1, val_base = vb, try_st = ts,
		}) {
			_ = fiber_push_node(vm, f, base.Core_Id(d.a))
		}
	} else {
		step_drop_affine(vm, f, frame)
	}
}

@(private = "file")
step_drop_affine :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	mod := vm.mod
	d := mod.data[u32(frame.node_id)]
	vb := frame.val_base
	guard_loc := core_ir.Local_Id(mod.extra[d.a + 1])
	if guard_loc != core_ir.INVALID_LOCAL {
		gv, ok := read_local_val(vm, f, guard_loc)
		if !ok {
			return
		}
		if gv.kind == .Bool && !gv.data.bool_val {
			finish_eval_node(vm, f, vb, val_unit())
			return
		}
	}
	close_fn := base.Func_Id(d.b)
	if close_fn == base.INVALID_FUNC {
		finish_eval_node(vm, f, vb, val_unit())
		return
	}
	tv, ok := read_local_val(vm, f, core_ir.Local_Id(mod.extra[d.a]))
	if !ok {
		return
	}
	args := [1]Val{tv}
	f.val_len = vb
	f.frame_len -= 1
	_ = vm_invoke_func(vm, f, close_fn, args[:], nil, false)
}

@(private = "file")
step_closure_and_direct_call :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	frame: ^Eval_Frame,
	op: core_ir.Core_Op,
) {
	mod := vm.mod
	d := mod.data[u32(frame.node_id)]
	vb := frame.val_base
	is_tail := .Is_Tail_Call in mod.flags[u32(frame.node_id)]
	if op == .Closure_New {
		cap_cnt := mod.extra[d.a + 1]
		if step_extra_children(vm, f, frame, d.a + 2, cap_cnt) {
			return
		}
		caps, ok := t0_alloc_slice(vm.eval_alloc, Val, cap_cnt)
		if !ok {
			vm_fail_oom(f)
			return
		}
		copy(caps, f.vals[vb : vb + cap_cnt])
		cv, c_ok := val_make_closure(vm.eval_alloc, base.Func_Id(d.b), caps)
		if !c_ok {
			vm_fail_oom(f)
			return
		}
		finish_eval_node(vm, f, vb, cv)
		return
	}
	if op == .Call_Extern {
		arg_cnt := mod.extra[d.a]
		if step_extra_children(vm, f, frame, d.a + 1, arg_cnt) {
			return
		}
		rv, ok := eval_extern_call_by_id(vm, f, core_ir.Extern_Id(d.b), f.vals[vb : vb + arg_cnt])
		if ok {
			finish_eval_node(vm, f, vb, rv)
		}
		return
	}
	arg_cnt := mod.extra[d.a]
	cap_cnt := mod.extra[d.a + 1]
	total := arg_cnt + cap_cnt
	if step_extra_children(vm, f, frame, d.a + 2, total) {
		return
	}
	args := f.vals[vb : vb + arg_cnt]
	caps := f.vals[vb + arg_cnt : vb + total]
	f.val_len = vb
	f.frame_len -= 1
	_ = vm_invoke_func(vm, f, base.Func_Id(d.b), args, caps, is_tail)
}

@(private = "file")
step_dict_make :: proc(vm: ^T0_VM, f: ^Fiber_State, vb: u32, d: core_ir.Core_Node_Data) {
	methods, ok := t0_alloc_slice(vm.eval_alloc, base.Func_Id, d.b)
	if !ok {
		vm_fail_oom(f)
		return
	}
	for i := u32(0); i < d.b; i += 1 {
		methods[i] = base.Func_Id(vm.mod.extra[d.a + i])
	}
	dv, d_ok := val_make_dict(vm.eval_alloc, methods)
	if !d_ok {
		vm_fail_oom(f)
		return
	}
	finish_eval_node(vm, f, vb, dv)
}

@(private = "file")
step_indirect_and_dict_call :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	frame: ^Eval_Frame,
	op: core_ir.Core_Op,
) {
	mod := vm.mod
	d := mod.data[u32(frame.node_id)]
	vb := frame.val_base
	is_tail := .Is_Tail_Call in mod.flags[u32(frame.node_id)]
	if op == .Dict_Make {
		step_dict_make(vm, f, vb, d)
		return
	}
	if frame.step == 0 {
		frame.step = 1
		_ = fiber_push_node(vm, f, base.Core_Id(mod.extra[d.a]))
		return
	}
	if op == .Call_Indirect {
		arg_cnt := d.b
		cap_cnt := mod.extra[d.a + 1]
		total := arg_cnt + cap_cnt
		if frame.step - 1 < total {
			c := base.Core_Id(mod.extra[d.a + 2 + (frame.step - 1)])
			frame.step += 1
			_ = fiber_push_node(vm, f, c)
			return
		}
		callee := f.vals[vb]
		args := f.vals[vb + 1 : vb + 1 + arg_cnt]
		caps := f.vals[vb + 1 + arg_cnt : vb + 1 + total]
		f.val_len = vb
		f.frame_len -= 1
		_ = vm_invoke_callable(vm, f, callee, args, caps, is_tail)
		return
	}
	arg_cnt := mod.extra[d.a + 1]
	if frame.step - 1 < arg_cnt {
		c := base.Core_Id(mod.extra[d.a + 2 + (frame.step - 1)])
		frame.step += 1
		_ = fiber_push_node(vm, f, c)
		return
	}
	dict, d_ok := as_dict_val(f.vals[vb])
	if !d_ok {
		vm_trap_defect(f, .Unreachable, "expected dict value")
		return
	}
	if int(d.b) >= len(dict.methods) {
		vm_trap_defect(f, .Index_Bounds, "dict method index out of bounds")
		return
	}
	args := f.vals[vb + 1 : vb + 1 + arg_cnt]
	f.val_len = vb
	f.frame_len -= 1
	_ = vm_invoke_func(vm, f, dict.methods[d.b], args, nil, is_tail)
}

@(private = "package")
advance_loop_on_continue :: proc(frame: ^Eval_Frame) {
	switch frame.kind {
	case .Loop_While, .Loop_Infinite, .Loop_For_Each:
		frame.step = 0
	case .Loop_For_Range:
		ls := frame.loop_st
		if ls.inclusive {
			if ls.cur_i64 >= ls.end_i64 {
				ls.done = true
			} else {
				ls.cur_i64 += 1
			}
		} else {
			if ls.cur_i64 + 1 >= ls.end_i64 {
				ls.done = true
			} else {
				ls.cur_i64 += 1
			}
		}
		frame.step = 0
	case .Eval_Node, .Call_Func, .Labeled_Block, .Try_Finally, .Handle_Scope, .Ho_List_Op,
		.Async_Comb:
		unreachable()
	}
}

@(private = "file")
fetch_next_for_each_seq :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	ls: ^Loop_State,
) -> (Val, bool) {
	coll := ls.iter_val
	if elems, ok := as_list_elems(coll); ok {
		if int(ls.iter_idx) >= len(elems) {
			return val_unit(), false
		}
		v := elems[ls.iter_idx]
		ls.iter_idx += 1
		return v, true
	}
	if elems, ok := as_vec_elems(coll); ok {
		if int(ls.iter_idx) >= len(elems) {
			return val_unit(), false
		}
		v := elems[ls.iter_idx]
		ls.iter_idx += 1
		return v, true
	}
	if coll.kind == .Bytes {
		bs := coll.data.bytes_val
		if int(ls.iter_idx) >= len(bs) {
			return val_unit(), false
		}
		v := val_int(i64(bs[ls.iter_idx]))
		ls.iter_idx += 1
		return v, true
	}
	mp, m_ok := as_map_val(coll)
	if !m_ok {
		vm_trap_defect(f, .Unreachable, "invalid collection in for-each")
		return val_unit(), false
	}
	entries := mp.entries
	if int(ls.iter_idx) >= len(entries) {
		return val_unit(), false
	}
	e := entries[ls.iter_idx]
	ls.iter_idx += 1
	pair, ok := t0_alloc_slice(vm.eval_alloc, Val, 2)
	if !ok {
		vm_fail_oom(f)
		return val_unit(), false
	}
	pair[0] = e.key
	pair[1] = e.val
	tv, t_ok := val_make_tuple(vm.eval_alloc, pair)
	if !t_ok {
		vm_fail_oom(f)
		return val_unit(), false
	}
	return tv, true
}

@(private = "file")
fetch_next_for_each_item :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	ls: ^Loop_State,
) -> (Val, bool, bool) {
	coll := ls.iter_val
	switch coll.kind {
	case .List, .Vector, .Map, .Bytes:
		v, ok := fetch_next_for_each_seq(vm, f, ls)
		return v, ok, false
	case .String:
		s := coll.data.str_val
		if int(ls.byte_pos) >= len(s) {
			return val_unit(), false, false
		}
		_, w := utf8.decode_rune_in_string(s[ls.byte_pos:])
		step := u32(w) if w > 0 else u32(1)
		sub, ok := t0_clone_string(vm.eval_alloc, s[ls.byte_pos : ls.byte_pos + step])
		if !ok {
			vm_fail_oom(f)
			return val_unit(), false, false
		}
		ls.byte_pos += step
		return val_string(sub), true, false
	case .Range:
		if ls.done {
			return val_unit(), false, false
		}
		v := val_int(ls.cur_i64)
		if (ls.inclusive && ls.cur_i64 >= ls.end_i64) ||
			(!ls.inclusive && ls.cur_i64 + 1 >= ls.end_i64) {
			ls.done = true
		} else {
			ls.cur_i64 += 1
		}
		return v, true, false
	case .Channel:
		return chan_try_recv_for_each(vm, f, coll.data.chan_id)
	case .Unit, .Bool, .Int, .Float, .Record, .Tuple, .Variant, .Option_None, .Option_Some, .Ref,
		.Closure, .Handler, .Error_Val, .Fiber, .Semaphore, .Cont, .Dict:
		return val_unit(), false, false
	}
	unreachable()
}

@(private = "package")
step_loop_frame :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	d := vm.mod.data[u32(frame.node_id)]
	vb := frame.val_base
	switch frame.kind {
	case .Loop_While:
		if frame.step == 0 {
			frame.step = 1
			_ = fiber_push_node(vm, f, base.Core_Id(d.a))
			return
		}
		if frame.step == 1 {
			if !fiber_pop_val(f).data.bool_val {
				finish_eval_node(vm, f, vb, val_unit())
				return
			}
			frame.step = 2
			_ = fiber_push_node(vm, f, base.Core_Id(d.b))
			return
		}
		f.val_len = vb
		frame.step = 0
	case .Loop_Infinite:
		if frame.step == 0 {
			frame.step = 1
			_ = fiber_push_node(vm, f, base.Core_Id(d.a))
			return
		}
		f.val_len = vb
		frame.step = 0
	case .Loop_For_Range:
		ls := frame.loop_st
		if frame.step == 0 {
			if ls.done {
				finish_eval_node(vm, f, vb, val_unit())
				return
			}
			if write_local_val(vm, f, ls.iter_local, val_int(ls.cur_i64)) {
				frame.step = 1
				_ = fiber_push_node(vm, f, base.Core_Id(vm.mod.extra[d.a + 3]))
			}
			return
		}
		f.val_len = vb
		advance_loop_on_continue(frame)
	case .Loop_For_Each:
		ls := frame.loop_st
		if frame.step == 0 {
			item, has_item, susp := fetch_next_for_each_item(vm, f, ls)
			if susp || f.unwind.kind != .None {
				return
			}
			if !has_item {
				finish_eval_node(vm, f, vb, val_unit())
				return
			}
			if write_local_val(vm, f, ls.iter_local, item) {
				frame.step = 1
				_ = fiber_push_node(vm, f, base.Core_Id(vm.mod.extra[d.a + 2]))
			}
			return
		}
		f.val_len = vb
		frame.step = 0
	case .Eval_Node, .Call_Func, .Labeled_Block, .Try_Finally, .Handle_Scope, .Ho_List_Op,
		.Async_Comb:
		unreachable()
	}
}

@(private = "package")
step_eval_node :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	op := vm.mod.ops[u32(frame.node_id)]
	switch op {
	case .Invalid:
		vm_trap_defect(f, .Unreachable, "invalid core ir op")
	case .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String, .Const_Bytes,
		.Local_Get, .Global_Ref, .Fn_Ref, .Option_None:
		eval_const_and_leaf(vm, f, frame, op)
	case .Unary_Op:
		step_unary_op(vm, f, frame)
	case .Binary_Op:
		step_binary_op(vm, f, frame)
	case .String_Concat:
		step_string_concat(vm, f, frame)
	case .String_Format, .Show_Value, .Print_Val:
		step_format_show_print(vm, f, frame, op)
	case .Local_Set, .Let_Bind, .Eq_Value, .Compare_Value:
		step_local_set_eq_cmp(vm, f, frame, op)
	case .Assert_Cond, .Assert_Eq, .Defect_Trap:
		step_assert_and_trap(vm, f, frame, op)
	case .Record_New, .Record_Get:
		step_record_new_and_get(vm, f, frame, op)
	case .Record_Update:
		step_record_update(vm, f, frame)
	case .Record_Extend, .Record_Restrict:
		step_record_extend_restrict(vm, f, frame, op == .Record_Extend)
	case .Tuple_New, .Tuple_Get, .Option_Some, .Option_Is_Some, .Option_Unwrap:
		step_tuple_and_option(vm, f, frame, op)
	case .Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set:
		step_variant_ops(vm, f, frame, op)
	case .List_New, .List_Get, .List_Len:
		step_list_new_get_len(vm, f, frame, op)
	case .List_Set, .List_Concat, .List_Slice:
		step_list_set_concat_slice(vm, f, frame, op)
	case .Map_New, .Map_Get, .Map_Set:
		step_map_core_ops(vm, f, frame, op)
	case .Ref_New, .Ref_Get, .Ref_Set, .Range_New:
		step_ref_and_range_ops(vm, f, frame, op)
	case .Switch_Tag, .Switch_Int, .Switch_Str:
		step_switch_node(vm, f, frame, op)
	case .Seq, .If_Branch, .Loop_While, .Loop_For_Range, .Loop_For_Each, .Loop_Infinite:
		step_seq_if_loops(vm, f, frame, op)
	case .Break_Loop, .Continue_Loop, .Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally,
		.Drop_Affine:
		step_jumps_and_try(vm, f, frame, op)
	case .Closure_New, .Call_Direct, .Call_Extern:
		step_closure_and_direct_call(vm, f, frame, op)
	case .Call_Indirect, .Dict_Make, .Dict_Call:
		step_indirect_and_dict_call(vm, f, frame, op)
	case .List_Op, .Vector_Op, .Map_Op, .String_Op, .Bytes_Op:
		step_stdlib_op(vm, f, frame, op)
	case .Handler_New, .Handle_Scope, .Perform_Service, .Perform_Fail, .Perform_Control,
		.Resume_Cont, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag:
		step_effect_op(vm, f, frame, op)
	case .Async_Prim:
		step_async_prim_node(vm, f, frame)
	}
}
