package t0

import "core:math"
import "core:strconv"
import "core:strings"
import "core:unicode"
import "core:unicode/utf8"
import "exp:base"
import "exp:core_ir"

@(private = "file")
merge_sort_vals_structural :: proc(
	vm: ^T0_VM,
	src: []Val,
) -> ([]Val, bool) {
	n := len(src)
	dst, ok1 := t0_alloc_slice(vm.eval_alloc, Val, u32(n))
	if !ok1 {
		return nil, false
	}
	copy(dst, src)
	if n <= 1 {
		return dst, true
	}
	buf, ok2 := t0_alloc_slice(vm.scratch_alloc, Val, u32(n))
	if !ok2 {
		return nil, false
	}
	defer t0_free_slice(vm.scratch_alloc, buf)
	width := 1
	for width < n {
		left := 0
		for left < n {
			mid := min(left + width, n)
			right := min(left + width * 2, n)
			i := left
			j := mid
			k := left
			for i < mid && j < right {
				if val_compare(vm.mod, dst[i], dst[j]) <= 0 {
					buf[k] = dst[i]
					i += 1
				} else {
					buf[k] = dst[j]
					j += 1
				}
				k += 1
			}
			for i < mid {
				buf[k] = dst[i]
				i += 1
				k += 1
			}
			for j < right {
				buf[k] = dst[j]
				j += 1
				k += 1
			}
			copy(dst[left:right], buf[left:right])
			left += width * 2
		}
		width *= 2
	}
	return dst, true
}

@(private = "file")
eval_seq_pop_pair :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	elems: []Val,
	is_vec: bool,
	wrap_opt: bool,
) -> (Val, bool) {
	if wrap_opt && len(elems) == 0 {
		return val_option_none(), true
	}
	new_len := u32(len(elems) - 1) if len(elems) > 0 else u32(0)
	rest, ok1 := t0_alloc_slice(vm.eval_alloc, Val, new_len)
	if !ok1 {
		vm_fail_oom(f)
		return val_unit(), false
	}
	if new_len > 0 {
		copy(rest, elems[:new_len])
	}
	seq_v: Val
	ok2: bool
	if is_vec {
		seq_v, ok2 = val_make_vector(vm.eval_alloc, rest)
	} else {
		seq_v, ok2 = val_make_list(vm.eval_alloc, rest)
	}
	if !ok2 {
		vm_fail_oom(f)
		return val_unit(), false
	}
	popped: Val
	if wrap_opt {
		popped = elems[len(elems) - 1]
	} else {
		popped = val_option_none()
		if len(elems) > 0 {
			ov, ok3 := val_option_some(vm.eval_alloc, elems[len(elems) - 1])
			if !ok3 {
				vm_fail_oom(f)
				return val_unit(), false
			}
			popped = ov
		}
	}
	pair, ok4 := t0_alloc_slice(vm.eval_alloc, Val, 2)
	if !ok4 {
		vm_fail_oom(f)
		return val_unit(), false
	}
	pair[0] = seq_v
	pair[1] = popped
	tv, ok5 := val_make_tuple(vm.eval_alloc, pair)
	if !ok5 {
		vm_fail_oom(f)
		return val_unit(), false
	}
	if !wrap_opt {
		return tv, true
	}
	ov, ok6 := val_option_some(vm.eval_alloc, tv)
	if !ok6 {
		vm_fail_oom(f)
		return val_unit(), false
	}
	return ov, true
}

@(private = "file")
eval_list_pop_result :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	node_id: base.Core_Id,
	elems: []Val,
	is_vec: bool = false,
) -> (Val, bool) {
	node_ty := vm.mod.types[u32(node_id)]
	td := vm.mod.types_table[u32(node_ty)]
	if td.kind == .Tuple {
		return eval_seq_pop_pair(vm, f, elems, is_vec, false)
	}
	if td.kind == .Option && u32(td.elem_type) < u32(len(vm.mod.types_table)) &&
		vm.mod.types_table[u32(td.elem_type)].kind == .Tuple {
		return eval_seq_pop_pair(vm, f, elems, is_vec, true)
	}
	if len(elems) == 0 {
		return val_option_none(), true
	}
	ov, ok := val_option_some(vm.eval_alloc, elems[len(elems) - 1])
	if !ok {
		vm_fail_oom(f)
		return val_unit(), false
	}
	return ov, true
}

@(private = "file")
eval_list_push_append_rev :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	kind: core_ir.List_Prim_Kind,
	args: []Val,
) -> (Val, bool) {
	need := 1 if kind == .Reverse else 2
	if len(args) < need {
		vm_trap_defect(f, .Unreachable, "list op missing arguments")
		return val_unit(), false
	}
	elems, e_ok := as_list_elems(args[0])
	if !e_ok {
		vm_trap_defect(f, .Unreachable, "expected list value")
		return val_unit(), false
	}
	if kind == .Push {
		new_len, add_ok := base.checked_add_u32(u32(len(elems)), 1)
		if !add_ok {
			vm_trap_defect(f, .Capacity_Exceeded, "list push capacity exceeded")
			return val_unit(), false
		}
		dst, ok := t0_alloc_slice(vm.eval_alloc, Val, new_len)
		if !ok {
			vm_fail_oom(f)
			return val_unit(), false
		}
		copy(dst[:len(elems)], elems)
		dst[len(elems)] = args[1]
		lv, l_ok := val_make_list(vm.eval_alloc, dst)
		if !l_ok {
			vm_fail_oom(f)
			return val_unit(), false
		}
		return lv, true
	}
	if kind == .Append {
		b, b_ok := as_list_elems(args[1])
		if !b_ok {
			vm_trap_defect(f, .Unreachable, "expected list value")
			return val_unit(), false
		}
		total, add_ok := base.checked_add_u32(u32(len(elems)), u32(len(b)))
		if !add_ok {
			vm_trap_defect(f, .Capacity_Exceeded, "list append capacity exceeded")
			return val_unit(), false
		}
		dst, ok := t0_alloc_slice(vm.eval_alloc, Val, total)
		if !ok {
			vm_fail_oom(f)
			return val_unit(), false
		}
		copy(dst[:len(elems)], elems)
		copy(dst[len(elems):], b)
		lv, l_ok := val_make_list(vm.eval_alloc, dst)
		if !l_ok {
			vm_fail_oom(f)
			return val_unit(), false
		}
		return lv, true
	}
	return eval_list_reverse(vm, f, elems)
}

@(private = "file")
eval_list_reverse :: proc(vm: ^T0_VM, f: ^Fiber_State, elems: []Val) -> (Val, bool) {
	dst, ok := t0_alloc_slice(vm.eval_alloc, Val, u32(len(elems)))
	if !ok {
		vm_fail_oom(f)
		return val_unit(), false
	}
	for i := 0; i < len(elems); i += 1 {
		dst[i] = elems[len(elems) - 1 - i]
	}
	lv, l_ok := val_make_list(vm.eval_alloc, dst)
	if !l_ok {
		vm_fail_oom(f)
		return val_unit(), false
	}
	return lv, true
}

@(private = "file")
eval_list_zip :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	elems: []Val,
	other: Val,
) -> (Val, bool) {
	b, b_ok := as_list_elems(other)
	if !b_ok {
		vm_trap_defect(f, .Unreachable, "expected list value")
		return val_unit(), false
	}
	n := u32(min(len(elems), len(b)))
	dst, ok := t0_alloc_slice(vm.eval_alloc, Val, n)
	if !ok {
		vm_fail_oom(f)
		return val_unit(), false
	}
	for i := u32(0); i < n; i += 1 {
		pair, p_ok := t0_alloc_slice(vm.eval_alloc, Val, 2)
		if !p_ok {
			vm_fail_oom(f)
			return val_unit(), false
		}
		pair[0] = elems[i]
		pair[1] = b[i]
		tv, t_ok := val_make_tuple(vm.eval_alloc, pair)
		if !t_ok {
			vm_fail_oom(f)
			return val_unit(), false
		}
		dst[i] = tv
	}
	lv, l_ok := val_make_list(vm.eval_alloc, dst)
	if !l_ok {
		vm_fail_oom(f)
		return val_unit(), false
	}
	return lv, true
}

@(private = "file")
eval_list_query_zip :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	node_id: base.Core_Id,
	kind: core_ir.List_Prim_Kind,
	args: []Val,
) -> (Val, bool) {
	need := 1 if kind == .Is_Empty else 2
	if len(args) < need {
		vm_trap_defect(f, .Unreachable, "list op missing arguments")
		return val_unit(), false
	}
	elems, e_ok := as_list_elems(args[0])
	if !e_ok {
		vm_trap_defect(f, .Unreachable, "expected list value")
		return val_unit(), false
	}
	if kind == .Is_Empty {
		return val_bool(len(elems) == 0), true
	}
	if kind == .Contains {
		for el in elems {
			if val_eq(vm.mod, el, args[1]) {
				return val_bool(true), true
			}
		}
		return val_bool(false), true
	}
	if kind == .Index_Of {
		found_idx := i64(-1)
		for el, i in elems {
			if val_eq(vm.mod, el, args[1]) {
				found_idx = i64(i)
				break
			}
		}
		node_ty := vm.mod.types[u32(node_id)]
		if int(node_ty) < len(vm.mod.types_table) && vm.mod.types_table[u32(node_ty)].kind == .Option {
			if found_idx < 0 {
				return val_option_none(), true
			}
			ov, ok := val_option_some(vm.eval_alloc, val_int(found_idx))
			if !ok {
				vm_fail_oom(f)
				return val_unit(), false
			}
			return ov, true
		}
		return val_int(found_idx), true
	}
	return eval_list_zip(vm, f, elems, args[1])
}

@(private = "file")
launch_ho_list_op :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	frame: ^Eval_Frame,
	kind: core_ir.List_Prim_Kind,
	args: []Val,
) {
	need := 3 if kind == .Fold else 2
	if len(args) < need {
		vm_trap_defect(f, .Unreachable, "list higher-order op missing arguments")
		return
	}
	elems, e_ok := as_list_elems(args[0])
	if !e_ok {
		vm_trap_defect(f, .Unreachable, "expected list value")
		return
	}
	nid := frame.node_id
	vb := frame.val_base
	hs, ok := t0_alloc_one(vm.eval_alloc, Ho_List_State)
	if !ok {
		vm_fail_oom(f)
		return
	}
	hs^ = Ho_List_State{kind = kind, items = elems}
	if kind == .Fold {
		hs.acc = args[1]
		hs.fn_val = args[2]
	} else {
		hs.fn_val = args[1]
	}
	if kind == .Map || kind == .Filter {
		out_buf, b_ok := t0_alloc_slice(vm.eval_alloc, Val, u32(len(elems)))
		if !b_ok {
			vm_fail_oom(f)
			return
		}
		hs.out_items = out_buf
	} else if kind == .Sort {
		work, w_ok := t0_alloc_slice(vm.eval_alloc, Val, u32(len(elems)))
		sbuf, s_ok := t0_alloc_slice(vm.eval_alloc, Val, u32(len(elems)))
		if !w_ok || !s_ok {
			vm_fail_oom(f)
			return
		}
		copy(work, elems)
		hs.out_items = work
		hs.sort_buf = sbuf
		hs.sort_width = 1
		hs.sort_left = 0
		hs.sort_mid = min(u32(1), u32(len(elems)))
		hs.sort_right = min(u32(2), u32(len(elems)))
		hs.sort_i = 0
		hs.sort_j = hs.sort_mid
		hs.sort_k = 0
	}
	f.val_len = vb
	f.frame_len -= 1
	_ = fiber_push_frame(vm, f, Eval_Frame{
		kind     = .Ho_List_Op,
		node_id  = nid,
		step     = 0,
		val_base = vb,
		ho_st    = hs,
	})
}

@(private = "file")
step_list_op_node :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	d := vm.mod.data[u32(frame.node_id)]
	cnt := vm.mod.extra[d.a]
	if step_extra_children(vm, f, frame, d.a + 1, cnt) {
		return
	}
	vb := frame.val_base
	args := f.vals[vb : vb + cnt]
	kind := core_ir.List_Prim_Kind(d.b)
	switch kind {
	case .Push, .Append, .Reverse:
		if v, ok := eval_list_push_append_rev(vm, f, kind, args); ok {
			finish_eval_node(vm, f, vb, v)
		}
	case .Pop:
		if len(args) < 1 {
			vm_trap_defect(f, .Unreachable, "list pop missing argument")
			return
		}
		elems, e_ok := as_list_elems(args[0])
		if !e_ok {
			vm_trap_defect(f, .Unreachable, "expected list value")
			return
		}
		if v, ok := eval_list_pop_result(vm, f, frame.node_id, elems); ok {
			finish_eval_node(vm, f, vb, v)
		}
	case .Is_Empty, .Contains, .Index_Of, .Zip:
		if v, ok := eval_list_query_zip(vm, f, frame.node_id, kind, args); ok {
			finish_eval_node(vm, f, vb, v)
		}
	case .Sort:
		if cnt == 1 {
			elems, e_ok := as_list_elems(args[0])
			if !e_ok {
				vm_trap_defect(f, .Unreachable, "expected list value")
				return
			}
			sorted, ok := merge_sort_vals_structural(vm, elems)
			if !ok {
				vm_fail_oom(f)
				return
			}
			lv, l_ok := val_make_list(vm.eval_alloc, sorted)
			if !l_ok {
				vm_fail_oom(f)
				return
			}
			finish_eval_node(vm, f, vb, lv)
		} else {
			launch_ho_list_op(vm, f, frame, kind, args)
		}
	case .Map, .Filter, .Fold, .Each, .Any, .All, .Flat_Map:
		launch_ho_list_op(vm, f, frame, kind, args)
	}
}

@(private = "file")
ho_append_out :: proc(vm: ^T0_VM, f: ^Fiber_State, hs: ^Ho_List_State, v: Val) -> bool {
	if int(hs.out_len) >= len(hs.out_items) {
		new_cap := max(u32(8), u32(len(hs.out_items)) * 2)
		grown, ok := t0_grow_slice(vm.eval_alloc, hs.out_items, new_cap)
		if !ok {
			vm_fail_oom(f)
			return false
		}
		hs.out_items = grown
	}
	hs.out_items[hs.out_len] = v
	hs.out_len += 1
	return true
}

@(private = "file")
step_ho_list_sort :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	hs := frame.ho_st
	n := u32(len(hs.out_items))
	if frame.step == 1 {
		cmp_res := fiber_pop_val(f).data.int_val
		if cmp_res <= 0 {
			hs.sort_buf[hs.sort_k] = hs.out_items[hs.sort_i]
			hs.sort_i += 1
		} else {
			hs.sort_buf[hs.sort_k] = hs.out_items[hs.sort_j]
			hs.sort_j += 1
		}
		hs.sort_k += 1
		frame.step = 0
	}
	for hs.sort_width < n {
		for hs.sort_left < n {
			if hs.sort_i < hs.sort_mid && hs.sort_j < hs.sort_right {
				args := [2]Val{hs.out_items[hs.sort_i], hs.out_items[hs.sort_j]}
				frame.step = 1
				_ = vm_invoke_callable(vm, f, hs.fn_val, args[:], nil, false)
				return
			}
			for hs.sort_i < hs.sort_mid {
				hs.sort_buf[hs.sort_k] = hs.out_items[hs.sort_i]
				hs.sort_i += 1
				hs.sort_k += 1
			}
			for hs.sort_j < hs.sort_right {
				hs.sort_buf[hs.sort_k] = hs.out_items[hs.sort_j]
				hs.sort_j += 1
				hs.sort_k += 1
			}
			copy(hs.out_items[hs.sort_left:hs.sort_right], hs.sort_buf[hs.sort_left:hs.sort_right])
			hs.sort_left += hs.sort_width * 2
			hs.sort_mid = min(hs.sort_left + hs.sort_width, n)
			hs.sort_right = min(hs.sort_left + hs.sort_width * 2, n)
			hs.sort_i = hs.sort_left
			hs.sort_j = hs.sort_mid
			hs.sort_k = hs.sort_left
		}
		hs.sort_width *= 2
		hs.sort_left = 0
		hs.sort_mid = min(hs.sort_width, n)
		hs.sort_right = min(hs.sort_width * 2, n)
		hs.sort_i = 0
		hs.sort_j = hs.sort_mid
		hs.sort_k = 0
	}
	lv, ok := val_make_list(vm.eval_alloc, hs.out_items)
	if !ok {
		vm_fail_oom(f)
		return
	}
	finish_eval_node(vm, f, frame.val_base, lv)
}

@(private = "file")
step_ho_list_consume :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) -> bool {
	hs := frame.ho_st
	res := fiber_pop_val(f)
	frame.step = 0
	switch hs.kind {
	case .Map:
		hs.out_items[hs.idx - 1] = res
		hs.out_len = hs.idx
	case .Filter:
		if res.data.bool_val {
			hs.out_items[hs.out_len] = hs.items[hs.idx - 1]
			hs.out_len += 1
		}
	case .Fold:
		hs.acc = res
	case .Each:
	case .Any:
		if res.data.bool_val {
			finish_eval_node(vm, f, frame.val_base, val_bool(true))
			return true
		}
	case .All:
		if !res.data.bool_val {
			finish_eval_node(vm, f, frame.val_base, val_bool(false))
			return true
		}
	case .Flat_Map:
		sub, s_ok := as_list_elems(res)
		if !s_ok {
			vm_trap_defect(f, .Unreachable, "flatMap callback did not return list")
			return true
		}
		for el in sub {
			if !ho_append_out(vm, f, hs, el) {
				return true
			}
		}
	case .Push, .Pop, .Append, .Reverse, .Contains, .Index_Of, .Sort, .Zip, .Is_Empty:
		unreachable()
	}
	return false
}

@(private = "package")
step_ho_list_op :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	hs := frame.ho_st
	if hs.kind == .Sort {
		step_ho_list_sort(vm, f, frame)
		return
	}
	if frame.step == 1 {
		if step_ho_list_consume(vm, f, frame) {
			return
		}
	}
	if int(hs.idx) < len(hs.items) {
		item := hs.items[hs.idx]
		hs.idx += 1
		frame.step = 1
		if hs.kind == .Fold {
			args := [2]Val{hs.acc, item}
			_ = vm_invoke_callable(vm, f, hs.fn_val, args[:], nil, false)
		} else {
			args := [1]Val{item}
			_ = vm_invoke_callable(vm, f, hs.fn_val, args[:], nil, false)
		}
		return
	}
	vb := frame.val_base
	switch hs.kind {
	case .Map, .Filter, .Flat_Map:
		lv, ok := val_make_list(vm.eval_alloc, hs.out_items[:hs.out_len])
		if !ok {
			vm_fail_oom(f)
			return
		}
		finish_eval_node(vm, f, vb, lv)
	case .Fold:
		finish_eval_node(vm, f, vb, hs.acc)
	case .Each:
		finish_eval_node(vm, f, vb, val_unit())
	case .Any:
		finish_eval_node(vm, f, vb, val_bool(false))
	case .All:
		finish_eval_node(vm, f, vb, val_bool(true))
	case .Push, .Pop, .Append, .Reverse, .Contains, .Index_Of, .Sort, .Zip, .Is_Empty:
		unreachable()
	}
}

@(private = "file")
eval_vector_get_or_pop :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	node_id: base.Core_Id,
	is_pop: bool,
	args: []Val,
) -> (Val, bool) {
	need := 1 if is_pop else 2
	if len(args) < need {
		vm_trap_defect(f, .Unreachable, "vector op missing arguments")
		return val_unit(), false
	}
	elems, v_ok := as_vec_elems(args[0])
	if !v_ok {
		vm_trap_defect(f, .Unreachable, "expected vector value")
		return val_unit(), false
	}
	if is_pop {
		return eval_list_pop_result(vm, f, node_id, elems, true)
	}
	if args[1].kind != .Int {
		vm_trap_defect(f, .Unreachable, "expected int vector index")
		return val_unit(), false
	}
	d := vm.mod.data[u32(node_id)]
	coll_node := base.Core_Id(vm.mod.extra[d.a + 1]) if int(d.a + 1) < len(vm.mod.extra) else
		base.INVALID_CORE
	want_opt := is_opt_get_result(vm.mod, node_id, coll_node, false)
	idx := args[1].data.int_val
	if idx < 0 || idx >= i64(len(elems)) {
		if want_opt {
			return val_option_none(), true
		}
		vm_trap_defect(f, .Index_Bounds, "vector index out of bounds")
		return val_unit(), false
	}
	if want_opt {
		ov, ok := val_option_some(vm.eval_alloc, elems[idx])
		if !ok {
			vm_fail_oom(f)
			return val_unit(), false
		}
		return ov, true
	}
	return elems[idx], true
}

@(private = "file")
eval_vector_slice :: proc(vm: ^T0_VM, f: ^Fiber_State, elems: []Val, args: []Val) -> (Val, bool) {
	if len(args) < 3 || args[1].kind != .Int || args[2].kind != .Int {
		vm_trap_defect(f, .Unreachable, "invalid vector slice arguments")
		return val_unit(), false
	}
	st := args[1].data.int_val
	en := args[2].data.int_val
	if st < 0 || en < st || en > i64(len(elems)) {
		vm_trap_defect(f, .Index_Bounds, "vector slice out of bounds")
		return val_unit(), false
	}
	dst, ok := t0_alloc_slice(vm.eval_alloc, Val, u32(en - st))
	if !ok {
		vm_fail_oom(f)
		return val_unit(), false
	}
	copy(dst, elems[st:en])
	vv, v_ok := val_make_vector(vm.eval_alloc, dst)
	if !v_ok {
		vm_fail_oom(f)
		return val_unit(), false
	}
	return vv, true
}

@(private = "file")
eval_vector_set_push_slice :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	kind: core_ir.Vector_Prim_Kind,
	args: []Val,
) -> (Val, bool) {
	if len(args) < 2 {
		vm_trap_defect(f, .Unreachable, "vector op missing arguments")
		return val_unit(), false
	}
	elems, e_ok := as_vec_elems(args[0])
	if !e_ok {
		vm_trap_defect(f, .Unreachable, "expected vector value")
		return val_unit(), false
	}
	if kind == .Slice {
		return eval_vector_slice(vm, f, elems, args)
	}
	if kind == .Set {
		if len(args) < 3 || args[1].kind != .Int {
			vm_trap_defect(f, .Unreachable, "invalid vector set arguments")
			return val_unit(), false
		}
		idx := args[1].data.int_val
		if idx < 0 || idx >= i64(len(elems)) {
			vm_trap_defect(f, .Index_Bounds, "vector set index out of bounds")
			return val_unit(), false
		}
		dst, ok := t0_alloc_slice(vm.eval_alloc, Val, u32(len(elems)))
		if !ok {
			vm_fail_oom(f)
			return val_unit(), false
		}
		copy(dst, elems)
		dst[idx] = args[2]
		vv, v_ok := val_make_vector(vm.eval_alloc, dst)
		if !v_ok {
			vm_fail_oom(f)
			return val_unit(), false
		}
		return vv, true
	}
	new_len, add_ok := base.checked_add_u32(u32(len(elems)), 1)
	if !add_ok {
		vm_trap_defect(f, .Capacity_Exceeded, "vector push capacity exceeded")
		return val_unit(), false
	}
	dst, ok := t0_alloc_slice(vm.eval_alloc, Val, new_len)
	if !ok {
		vm_fail_oom(f)
		return val_unit(), false
	}
	copy(dst[:len(elems)], elems)
	dst[len(elems)] = args[1]
	vv, v_ok := val_make_vector(vm.eval_alloc, dst)
	if !v_ok {
		vm_fail_oom(f)
		return val_unit(), false
	}
	return vv, true
}

@(private = "file")
eval_vector_convert :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	to_list: bool,
	args: []Val,
) -> (Val, bool) {
	if len(args) < 1 {
		vm_trap_defect(f, .Unreachable, "vector conversion missing argument")
		return val_unit(), false
	}
	src: []Val
	s_ok: bool
	if to_list {
		src, s_ok = as_vec_elems(args[0])
	} else {
		src, s_ok = as_list_elems(args[0])
	}
	if !s_ok {
		vm_trap_defect(f, .Unreachable, "expected sequence value")
		return val_unit(), false
	}
	dst, ok := t0_alloc_slice(vm.eval_alloc, Val, u32(len(src)))
	if !ok {
		vm_fail_oom(f)
		return val_unit(), false
	}
	copy(dst, src)
	v: Val
	mk_ok: bool
	if to_list {
		v, mk_ok = val_make_list(vm.eval_alloc, dst)
	} else {
		v, mk_ok = val_make_vector(vm.eval_alloc, dst)
	}
	if !mk_ok {
		vm_fail_oom(f)
		return val_unit(), false
	}
	return v, true
}

@(private = "file")
step_vector_op_node :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	d := vm.mod.data[u32(frame.node_id)]
	cnt := vm.mod.extra[d.a]
	if step_extra_children(vm, f, frame, d.a + 1, cnt) {
		return
	}
	vb := frame.val_base
	args := f.vals[vb : vb + cnt]
	kind := core_ir.Vector_Prim_Kind(d.b)
	switch kind {
	case .New:
		dst, ok := t0_alloc_slice(vm.eval_alloc, Val, cnt)
		if !ok {
			vm_fail_oom(f)
			return
		}
		copy(dst, args)
		vv, v_ok := val_make_vector(vm.eval_alloc, dst)
		if !v_ok {
			vm_fail_oom(f)
			return
		}
		finish_eval_node(vm, f, vb, vv)
	case .Get, .Pop:
		if v, ok := eval_vector_get_or_pop(vm, f, frame.node_id, kind == .Pop, args); ok {
			finish_eval_node(vm, f, vb, v)
		}
	case .Set, .Push, .Slice:
		if v, ok := eval_vector_set_push_slice(vm, f, kind, args); ok {
			finish_eval_node(vm, f, vb, v)
		}
	case .Len, .Is_Empty:
		if len(args) < 1 {
			vm_trap_defect(f, .Unreachable, "vector op missing argument")
			return
		}
		elems, e_ok := as_vec_elems(args[0])
		if !e_ok {
			vm_trap_defect(f, .Unreachable, "expected vector value")
			return
		}
		out := val_int(i64(len(elems))) if kind == .Len else val_bool(len(elems) == 0)
		finish_eval_node(vm, f, vb, out)
	case .To_List, .From_List:
		if v, ok := eval_vector_convert(vm, f, kind == .To_List, args); ok {
			finish_eval_node(vm, f, vb, v)
		}
	}
}

@(private = "file")
eval_map_keys_vals_entries :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	kind: core_ir.Map_Prim_Kind,
	entries: []Val_Map_Entry,
) -> (Val, bool) {
	dst, ok := t0_alloc_slice(vm.eval_alloc, Val, u32(len(entries)))
	if !ok {
		vm_fail_oom(f)
		return val_unit(), false
	}
	for e, i in entries {
		if kind == .Keys {
			dst[i] = e.key
		} else if kind == .Values {
			dst[i] = e.val
		} else {
			pair, p_ok := t0_alloc_slice(vm.eval_alloc, Val, 2)
			if !p_ok {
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
			dst[i] = tv
		}
	}
	lv, l_ok := val_make_list(vm.eval_alloc, dst)
	if !l_ok {
		vm_fail_oom(f)
		return val_unit(), false
	}
	return lv, true
}

@(private = "file")
eval_map_from_list :: proc(vm: ^T0_VM, f: ^Fiber_State, args: []Val) -> (Val, bool) {
	if len(args) < 1 {
		vm_trap_defect(f, .Unreachable, "map fromList missing argument")
		return val_unit(), false
	}
	pairs, p_ok := as_list_elems(args[0])
	if !p_ok {
		vm_trap_defect(f, .Unreachable, "expected list of pairs")
		return val_unit(), false
	}
	entries: []Val_Map_Entry
	for p in pairs {
		te, t_ok := as_tuple_elems(p)
		if !t_ok || len(te) < 2 {
			vm_trap_defect(f, .Unreachable, "expected pair tuple in map fromList")
			return val_unit(), false
		}
		next_e, ok := map_set_entry(vm, entries, te[0], te[1])
		if !ok {
			vm_fail_oom(f)
			return val_unit(), false
		}
		entries = next_e
	}
	mv, m_ok := val_make_map(vm.eval_alloc, base.INVALID_FUNC, entries)
	if !m_ok {
		vm_fail_oom(f)
		return val_unit(), false
	}
	return mv, true
}

@(private = "file")
eval_map_delete_merge_from :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	kind: core_ir.Map_Prim_Kind,
	args: []Val,
) -> (Val, bool) {
	if kind == .From_List {
		return eval_map_from_list(vm, f, args)
	}
	if len(args) < 2 {
		vm_trap_defect(f, .Unreachable, "map op missing arguments")
		return val_unit(), false
	}
	if kind == .Delete {
		mp, m_ok := as_map_val(args[0])
		if !m_ok {
			vm_trap_defect(f, .Unreachable, "expected map value")
			return val_unit(), false
		}
		pos, found := map_find_key(vm.mod, mp.entries, args[1])
		if !found {
			return args[0], true
		}
		dst, ok := t0_alloc_slice(vm.eval_alloc, Val_Map_Entry, u32(len(mp.entries) - 1))
		if !ok {
			vm_fail_oom(f)
			return val_unit(), false
		}
		copy(dst[:pos], mp.entries[:pos])
		copy(dst[pos:], mp.entries[pos + 1:])
		mv, mk_ok := val_make_map(vm.eval_alloc, mp.cmp_fn, dst)
		if !mk_ok {
			vm_fail_oom(f)
			return val_unit(), false
		}
		return mv, true
	}
	m1, ok1 := as_map_val(args[0])
	m2, ok2 := as_map_val(args[1])
	if !ok1 || !ok2 {
		vm_trap_defect(f, .Unreachable, "expected map value")
		return val_unit(), false
	}
	entries := m1.entries
	for e in m2.entries {
		next_e, ok := map_set_entry(vm, entries, e.key, e.val)
		if !ok {
			vm_fail_oom(f)
			return val_unit(), false
		}
		entries = next_e
	}
	mv, m_ok := val_make_map(vm.eval_alloc, m1.cmp_fn, entries)
	if !m_ok {
		vm_fail_oom(f)
		return val_unit(), false
	}
	return mv, true
}

@(private = "file")
step_map_op_node :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	d := vm.mod.data[u32(frame.node_id)]
	cnt := vm.mod.extra[d.a]
	if step_extra_children(vm, f, frame, d.a + 1, cnt) {
		return
	}
	vb := frame.val_base
	args := f.vals[vb : vb + cnt]
	kind := core_ir.Map_Prim_Kind(d.b)
	switch kind {
	case .Len, .Is_Empty, .Contains, .Keys, .Values, .Entries:
		need := 2 if kind == .Contains else 1
		if len(args) < need {
			vm_trap_defect(f, .Unreachable, "map op missing arguments")
			return
		}
		mp, m_ok := as_map_val(args[0])
		if !m_ok {
			vm_trap_defect(f, .Unreachable, "expected map value")
			return
		}
		if kind == .Len {
			finish_eval_node(vm, f, vb, val_int(i64(len(mp.entries))))
		} else if kind == .Is_Empty {
			finish_eval_node(vm, f, vb, val_bool(len(mp.entries) == 0))
		} else if kind == .Contains {
			_, found := map_find_key(vm.mod, mp.entries, args[1])
			finish_eval_node(vm, f, vb, val_bool(found))
		} else if v, ok := eval_map_keys_vals_entries(vm, f, kind, mp.entries); ok {
			finish_eval_node(vm, f, vb, v)
		}
	case .Delete, .Merge, .From_List:
		if v, ok := eval_map_delete_merge_from(vm, f, kind, args); ok {
			finish_eval_node(vm, f, vb, v)
		}
	}
}

@(private = "file")
string_trim_ws :: proc(s: string) -> string {
	start := 0
	for start < len(s) {
		r, w := utf8.decode_rune_in_string(s[start:])
		if !unicode.is_space(r) {
			break
		}
		start += w if w > 0 else 1
	}
	end := len(s)
	for end > start {
		r, w := utf8.decode_last_rune_in_string(s[:end])
		if !unicode.is_space(r) {
			break
		}
		end -= w if w > 0 else 1
	}
	return s[start:end]
}

@(private = "file")
string_map_case :: proc(vm: ^T0_VM, f: ^Fiber_State, s: string, upper: bool) -> (Val, bool) {
	bb: base.Byte_Builder
	base.builder_init(&bb, vm.scratch_alloc)
	defer base.builder_destroy(&bb)
	pos := 0
	for pos < len(s) {
		r, w := utf8.decode_rune_in_string(s[pos:])
		pos += w if w > 0 else 1
		mapped := unicode.to_upper(r) if upper else unicode.to_lower(r)
		enc, ew := utf8.encode_rune(mapped)
		if !base.push_bytes(&bb, enc[:ew]) {
			vm_fail_oom(f)
			return val_unit(), false
		}
	}
	out_s, ok := t0_clone_string(vm.eval_alloc, base.get_builder_string(&bb))
	if !ok {
		vm_fail_oom(f)
		return val_unit(), false
	}
	return val_string(out_s), true
}

@(private = "file")
string_split_val :: proc(vm: ^T0_VM, f: ^Fiber_State, s: string, sep: string) -> (Val, bool) {
	if len(sep) == 0 {
		rc := u32(utf8.rune_count_in_string(s))
		elems, ok := t0_alloc_slice(vm.eval_alloc, Val, rc)
		if !ok {
			vm_fail_oom(f)
			return val_unit(), false
		}
		pos := 0
		idx := u32(0)
		for pos < len(s) {
			_, w := utf8.decode_rune_in_string(s[pos:])
			step := w if w > 0 else 1
			part, p_ok := t0_clone_string(vm.eval_alloc, s[pos : pos + step])
			if !p_ok {
				vm_fail_oom(f)
				return val_unit(), false
			}
			elems[idx] = val_string(part)
			idx += 1
			pos += step
		}
		lv, l_ok := val_make_list(vm.eval_alloc, elems)
		if !l_ok {
			vm_fail_oom(f)
			return val_unit(), false
		}
		return lv, true
	}
	count := u32(1)
	scan := 0
	for {
		off := strings.index(s[scan:], sep)
		if off < 0 {
			break
		}
		count += 1
		scan += off + len(sep)
	}
	elems, ok := t0_alloc_slice(vm.eval_alloc, Val, count)
	if !ok {
		vm_fail_oom(f)
		return val_unit(), false
	}
	pos := 0
	for i := u32(0); i < count; i += 1 {
		off := strings.index(s[pos:], sep)
		end := (pos + off) if off >= 0 else len(s)
		part, p_ok := t0_clone_string(vm.eval_alloc, s[pos:end])
		if !p_ok {
			vm_fail_oom(f)
			return val_unit(), false
		}
		elems[i] = val_string(part)
		pos = end + len(sep)
	}
	lv, l_ok := val_make_list(vm.eval_alloc, elems)
	if !l_ok {
		vm_fail_oom(f)
		return val_unit(), false
	}
	return lv, true
}

@(private = "file")
string_join_replace :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	is_join: bool,
	args: []Val,
) -> (Val, bool) {
	bb: base.Byte_Builder
	base.builder_init(&bb, vm.scratch_alloc)
	defer base.builder_destroy(&bb)
	if is_join {
		if len(args) < 2 {
			vm_trap_defect(f, .Unreachable, "string join missing arguments")
			return val_unit(), false
		}
		list_v := args[0] if args[0].kind == .List else args[1]
		sep_v := args[1] if args[0].kind == .List else args[0]
		elems, e_ok := as_list_elems(list_v)
		if !e_ok {
			vm_trap_defect(f, .Unreachable, "expected list value in join")
			return val_unit(), false
		}
		sep := sep_v.data.str_val if sep_v.kind == .String else ""
		for el, idx in elems {
			if idx > 0 && !base.push_string(&bb, sep) {
				vm_fail_oom(f)
				return val_unit(), false
			}
			ok := base.push_string(&bb, el.data.str_val) if el.kind == .String else
				write_val_show(vm.mod, el, &bb)
			if !ok {
				vm_fail_oom(f)
				return val_unit(), false
			}
		}
	} else {
		if len(args) < 3 {
			vm_trap_defect(f, .Unreachable, "string replace missing arguments")
			return val_unit(), false
		}
		s := args[0].data.str_val
		old := args[1].data.str_val
		rep := args[2].data.str_val
		if len(old) == 0 {
			return args[0], true
		}
		pos := 0
		for {
			off := strings.index(s[pos:], old)
			if off < 0 {
				if !base.push_string(&bb, s[pos:]) {
					vm_fail_oom(f)
					return val_unit(), false
				}
				break
			}
			if !base.push_string(&bb, s[pos : pos + off]) || !base.push_string(&bb, rep) {
				vm_fail_oom(f)
				return val_unit(), false
			}
			pos += off + len(old)
		}
	}
	out_s, ok := t0_clone_string(vm.eval_alloc, base.get_builder_string(&bb))
	if !ok {
		vm_fail_oom(f)
		return val_unit(), false
	}
	return val_string(out_s), true
}

@(private = "file")
parse_strict_i64 :: proc(text: string) -> (i64, bool) {
	if len(text) == 0 {
		return 0, false
	}
	pos := 0
	neg := false
	if text[pos] == '-' {
		neg = true
		pos += 1
	} else if text[pos] == '+' {
		pos += 1
	}
	if pos >= len(text) {
		return 0, false
	}
	limit: u64 = u64(max(i64)) + 1 if neg else u64(max(i64))
	acc: u64 = 0
	for pos < len(text) {
		ch := text[pos]
		if ch < '0' || ch > '9' {
			return 0, false
		}
		d := u64(ch - '0')
		if acc > (limit - d) / 10 {
			return 0, false
		}
		acc = acc * 10 + d
		pos += 1
	}
	if neg {
		if acc == u64(max(i64)) + 1 {
			return min(i64), true
		}
		return -i64(acc), true
	}
	return i64(acc), true
}

@(private = "file")
eval_string_slice_or_index :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	node_id: base.Core_Id,
	is_slice: bool,
	args: []Val,
) -> (Val, bool) {
	s := args[0].data.str_val
	if !is_slice {
		off := strings.index(s, args[1].data.str_val)
		r_idx := i64(utf8.rune_count_in_string(s[:off])) if off >= 0 else i64(-1)
		node_ty := vm.mod.types[u32(node_id)]
		if vm.mod.types_table[u32(node_ty)].kind == .Option {
			if r_idx < 0 {
				return val_option_none(), true
			}
			ov, ok := val_option_some(vm.eval_alloc, val_int(r_idx))
			if !ok {
				vm_fail_oom(f)
				return val_unit(), false
			}
			return ov, true
		}
		return val_int(r_idx), true
	}
	st := args[1].data.int_val
	en := args[2].data.int_val
	rc := i64(utf8.rune_count_in_string(s))
	if st < 0 || en < st || en > rc {
		vm_trap_defect(f, .Index_Bounds, "string slice out of bounds")
		return val_unit(), false
	}
	b_start := 0
	b_end := 0
	pos := 0
	idx := i64(0)
	for pos < len(s) && idx < en {
		if idx == st {
			b_start = pos
		}
		_, w := utf8.decode_rune_in_string(s[pos:])
		pos += w if w > 0 else 1
		idx += 1
	}
	if st == en {
		b_start = pos
	}
	b_end = pos
	sub, ok := t0_clone_string(vm.eval_alloc, s[b_start:b_end])
	if !ok {
		vm_fail_oom(f)
		return val_unit(), false
	}
	return val_string(sub), true
}

@(private = "file")
eval_bytes_to_string :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	node_id: base.Core_Id,
	arg: Val,
) -> (Val, bool) {
	if arg.kind != .Bytes {
		vm_trap_defect(f, .Unreachable, "expected bytes value")
		return val_unit(), false
	}
	raw := string(arg.data.bytes_val)
	want_opt := option_nesting_depth(vm.mod, vm.mod.types[u32(node_id)]) > 0
	if !utf8.valid_string(raw) {
		if want_opt {
			return val_option_none(), true
		}
		vm_trap_defect(f, .Panic, "invalid utf-8 bytes")
		return val_unit(), false
	}
	s, s_ok := t0_clone_string(vm.eval_alloc, raw)
	if !s_ok {
		vm_fail_oom(f)
		return val_unit(), false
	}
	if want_opt {
		ov, o_ok := val_option_some(vm.eval_alloc, val_string(s))
		if !o_ok {
			vm_fail_oom(f)
			return val_unit(), false
		}
		return ov, true
	}
	return val_string(s), true
}

@(private = "file")
eval_string_parse_bytes :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	node_id: base.Core_Id,
	kind: core_ir.String_Prim_Kind,
	arg: Val,
) -> (Val, bool) {
	if kind == .From_Bytes {
		return eval_bytes_to_string(vm, f, node_id, arg)
	}
	if kind == .To_Int {
		v, ok := parse_strict_i64(arg.data.str_val)
		if !ok {
			return val_option_none(), true
		}
		ov, o_ok := val_option_some(vm.eval_alloc, val_int(v))
		if !o_ok {
			vm_fail_oom(f)
			return val_unit(), false
		}
		return ov, true
	}
	if kind == .To_Float {
		v, ok := strconv.parse_f64(arg.data.str_val)
		if !ok {
			return val_option_none(), true
		}
		ov, o_ok := val_option_some(vm.eval_alloc, val_float(v))
		if !o_ok {
			vm_fail_oom(f)
			return val_unit(), false
		}
		return ov, true
	}
	if arg.kind != .String {
		vm_trap_defect(f, .Unreachable, "expected string value")
		return val_unit(), false
	}
	bs, ok := t0_clone_bytes(vm.eval_alloc, transmute([]u8)arg.data.str_val)
	if !ok {
		vm_fail_oom(f)
		return val_unit(), false
	}
	return val_bytes(bs), true
}

@(private = "file")
min_string_op_args :: proc(kind: core_ir.String_Prim_Kind) -> int {
	switch kind {
	case .Len_Bytes, .Len_Chars, .Is_Empty, .Trim, .To_Upper, .To_Lower, .To_Int, .To_Float,
		.From_Bytes, .To_Bytes:
		return 1
	case .Contains, .Starts_With, .Ends_With, .Index_Of, .Split, .Join:
		return 2
	case .Slice, .Replace:
		return 3
	}
	unreachable()
}

@(private = "file")
step_string_op_node :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	d := vm.mod.data[u32(frame.node_id)]
	cnt := vm.mod.extra[d.a]
	if step_extra_children(vm, f, frame, d.a + 1, cnt) {
		return
	}
	vb := frame.val_base
	args := f.vals[vb : vb + cnt]
	kind := core_ir.String_Prim_Kind(d.b)
	if len(args) < min_string_op_args(kind) {
		vm_trap_defect(f, .Unreachable, "string op missing arguments")
		return
	}
	if kind != .Join && kind != .From_Bytes && args[0].kind != .String {
		vm_trap_defect(f, .Unreachable, "expected string value")
		return
	}
	switch kind {
	case .Len_Bytes:
		finish_eval_node(vm, f, vb, val_int(i64(len(args[0].data.str_val))))
	case .Len_Chars:
		finish_eval_node(vm, f, vb, val_int(i64(utf8.rune_count_in_string(args[0].data.str_val))))
	case .Is_Empty:
		finish_eval_node(vm, f, vb, val_bool(len(args[0].data.str_val) == 0))
	case .Contains:
		res := strings.contains(args[0].data.str_val, args[1].data.str_val)
		finish_eval_node(vm, f, vb, val_bool(res))
	case .Starts_With:
		res := strings.has_prefix(args[0].data.str_val, args[1].data.str_val)
		finish_eval_node(vm, f, vb, val_bool(res))
	case .Ends_With:
		res := strings.has_suffix(args[0].data.str_val, args[1].data.str_val)
		finish_eval_node(vm, f, vb, val_bool(res))
	case .Index_Of, .Slice:
		if v, ok := eval_string_slice_or_index(vm, f, frame.node_id, kind == .Slice, args); ok {
			finish_eval_node(vm, f, vb, v)
		}
	case .Trim:
		trimmed, ok := t0_clone_string(vm.eval_alloc, string_trim_ws(args[0].data.str_val))
		if !ok {
			vm_fail_oom(f)
			return
		}
		finish_eval_node(vm, f, vb, val_string(trimmed))
	case .To_Upper, .To_Lower:
		if v, ok := string_map_case(vm, f, args[0].data.str_val, kind == .To_Upper); ok {
			finish_eval_node(vm, f, vb, v)
		}
	case .Split:
		if v, ok := string_split_val(vm, f, args[0].data.str_val, args[1].data.str_val); ok {
			finish_eval_node(vm, f, vb, v)
		}
	case .Join, .Replace:
		if v, ok := string_join_replace(vm, f, kind == .Join, args); ok {
			finish_eval_node(vm, f, vb, v)
		}
	case .To_Int, .To_Float, .From_Bytes, .To_Bytes:
		if v, ok := eval_string_parse_bytes(vm, f, frame.node_id, kind, args[0]); ok {
			finish_eval_node(vm, f, vb, v)
		}
	}
}

@(private = "file")
eval_bytes_new :: proc(vm: ^T0_VM, f: ^Fiber_State, args: []Val) -> (Val, bool) {
	if len(args) == 0 {
		return val_bytes(nil), true
	}
	if len(args) == 1 && args[0].kind == .List {
		elems, e_ok := as_list_elems(args[0])
		if !e_ok {
			vm_trap_defect(f, .Unreachable, "expected list value")
			return val_unit(), false
		}
		buf, ok := t0_alloc_slice(vm.eval_alloc, u8, u32(len(elems)))
		if !ok {
			vm_fail_oom(f)
			return val_unit(), false
		}
		for el, i in elems {
			buf[i] = u8(el.data.int_val & 0xff)
		}
		return val_bytes(buf), true
	}
	if len(args) == 1 && args[0].kind == .Int {
		n, n_ok := base.i64_to_u32(args[0].data.int_val)
		if !n_ok {
			vm_trap_defect(f, .Index_Bounds, "invalid bytes length")
			return val_unit(), false
		}
		buf, ok := t0_alloc_slice(vm.eval_alloc, u8, n)
		if !ok {
			vm_fail_oom(f)
			return val_unit(), false
		}
		return val_bytes(buf), true
	}
	buf, ok := t0_alloc_slice(vm.eval_alloc, u8, u32(len(args)))
	if !ok {
		vm_fail_oom(f)
		return val_unit(), false
	}
	for a, i in args {
		buf[i] = u8(a.data.int_val & 0xff)
	}
	return val_bytes(buf), true
}

@(private = "file")
eval_bytes_set_slice_concat :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	kind: core_ir.Bytes_Prim_Kind,
	args: []Val,
) -> (Val, bool) {
	need := 2 if kind == .Concat else 3
	if len(args) < need || args[0].kind != .Bytes {
		vm_trap_defect(f, .Unreachable, "invalid bytes op arguments")
		return val_unit(), false
	}
	bs := args[0].data.bytes_val
	if kind == .Set {
		if args[1].kind != .Int {
			vm_trap_defect(f, .Unreachable, "expected int bytes index")
			return val_unit(), false
		}
		idx := args[1].data.int_val
		if idx < 0 || idx >= i64(len(bs)) {
			vm_trap_defect(f, .Index_Bounds, "bytes set index out of bounds")
			return val_unit(), false
		}
		dst, ok := t0_clone_bytes(vm.eval_alloc, bs)
		if !ok {
			vm_fail_oom(f)
			return val_unit(), false
		}
		dst[idx] = u8(args[2].data.int_val & 0xff)
		return val_bytes(dst), true
	}
	if kind == .Slice {
		if args[1].kind != .Int || args[2].kind != .Int {
			vm_trap_defect(f, .Unreachable, "expected int bytes slice bounds")
			return val_unit(), false
		}
		st := args[1].data.int_val
		en := args[2].data.int_val
		if st < 0 || en < st || en > i64(len(bs)) {
			vm_trap_defect(f, .Index_Bounds, "bytes slice out of bounds")
			return val_unit(), false
		}
		dst, ok := t0_clone_bytes(vm.eval_alloc, bs[st:en])
		if !ok {
			vm_fail_oom(f)
			return val_unit(), false
		}
		return val_bytes(dst), true
	}
	if args[1].kind != .Bytes {
		vm_trap_defect(f, .Unreachable, "expected bytes value")
		return val_unit(), false
	}
	b2 := args[1].data.bytes_val
	total, add_ok := base.checked_add_u32(u32(len(bs)), u32(len(b2)))
	if !add_ok {
		vm_trap_defect(f, .Capacity_Exceeded, "bytes concat capacity exceeded")
		return val_unit(), false
	}
	dst, ok := t0_alloc_slice(vm.eval_alloc, u8, total)
	if !ok {
		vm_fail_oom(f)
		return val_unit(), false
	}
	copy(dst[:len(bs)], bs)
	copy(dst[len(bs):], b2)
	return val_bytes(dst), true
}

@(private = "file")
step_bytes_op_node :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	d := vm.mod.data[u32(frame.node_id)]
	cnt := vm.mod.extra[d.a]
	if step_extra_children(vm, f, frame, d.a + 1, cnt) {
		return
	}
	vb := frame.val_base
	args := f.vals[vb : vb + cnt]
	kind := core_ir.Bytes_Prim_Kind(d.b)
	switch kind {
	case .New:
		if v, ok := eval_bytes_new(vm, f, args); ok {
			finish_eval_node(vm, f, vb, v)
		}
	case .Len:
		if len(args) < 1 || args[0].kind != .Bytes {
			vm_trap_defect(f, .Unreachable, "expected bytes value")
			return
		}
		finish_eval_node(vm, f, vb, val_int(i64(len(args[0].data.bytes_val))))
	case .Get:
		if len(args) < 2 || args[0].kind != .Bytes || args[1].kind != .Int {
			vm_trap_defect(f, .Unreachable, "invalid bytes get arguments")
			return
		}
		bs := args[0].data.bytes_val
		idx := args[1].data.int_val
		want_opt := option_nesting_depth(vm.mod, vm.mod.types[u32(frame.node_id)]) > 0
		if idx < 0 || idx >= i64(len(bs)) {
			if want_opt {
				finish_eval_node(vm, f, vb, val_option_none())
			} else {
				vm_trap_defect(f, .Index_Bounds, "bytes index out of bounds")
			}
			return
		}
		iv := val_int(i64(bs[idx]))
		if want_opt {
			ov, ok := val_option_some(vm.eval_alloc, iv)
			if !ok {
				vm_fail_oom(f)
				return
			}
			finish_eval_node(vm, f, vb, ov)
		} else {
			finish_eval_node(vm, f, vb, iv)
		}
	case .Set, .Slice, .Concat:
		if v, ok := eval_bytes_set_slice_concat(vm, f, kind, args); ok {
			finish_eval_node(vm, f, vb, v)
		}
	case .To_String:
		if len(args) < 1 {
			vm_trap_defect(f, .Unreachable, "bytes toString missing argument")
			return
		}
		if v, ok := eval_string_parse_bytes(vm, f, frame.node_id, .From_Bytes, args[0]); ok {
			finish_eval_node(vm, f, vb, v)
		}
	}
}

@(private = "package")
step_stdlib_op :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	frame: ^Eval_Frame,
	op: core_ir.Core_Op,
) {
	switch op {
	case .List_Op:
		step_list_op_node(vm, f, frame)
	case .Vector_Op:
		step_vector_op_node(vm, f, frame)
	case .Map_Op:
		step_map_op_node(vm, f, frame)
	case .String_Op:
		step_string_op_node(vm, f, frame)
	case .Bytes_Op:
		step_bytes_op_node(vm, f, frame)
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New,
		.Record_Get, .Record_Update, .Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get,
		.Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_None,
		.Option_Some,
		.Option_Is_Some, .Option_Unwrap, .List_New, .List_Get, .List_Set, .List_Len,
		.List_Concat, .List_Slice, .Map_New, .Map_Get, .Map_Set, .Ref_New, .Ref_Get, .Ref_Set,
		.Range_New, .Seq, .Let_Bind, .If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str,
		.Loop_While, .Loop_For_Range, .Loop_For_Each, .Loop_Infinite, .Break_Loop,
		.Continue_Loop, .Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally, .Drop_Affine,
		.Defect_Trap, .Closure_New, .Call_Direct, .Call_Indirect, .Call_Extern, .Dict_Make,
		.Dict_Call, .Handler_New, .Handle_Scope, .Perform_Service, .Perform_Fail,
		.Perform_Control, .Resume_Cont, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag,
		.Async_Prim, .Print_Val, .Assert_Cond, .Assert_Eq:
		unreachable()
	}
}

@(private = "file")
eval_builtin_int_extern :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	name: string,
	args: []Val,
) -> (Val, bool, bool) {
	if name == "Int.abs" && len(args) == 1 {
		v := args[0].data.int_val
		if v == min(i64) {
			vm_trap_defect(f, .Int_Overflow, "Int.abs overflow")
			return val_unit(), true, false
		}
		return val_int(-v if v < 0 else v), true, true
	}
	if name == "Int.min" && len(args) == 2 {
		return val_int(min(args[0].data.int_val, args[1].data.int_val)), true, true
	}
	if name == "Int.max" && len(args) == 2 {
		return val_int(max(args[0].data.int_val, args[1].data.int_val)), true, true
	}
	if name == "Int.toFloat" && len(args) == 1 {
		return val_float(f64(args[0].data.int_val)), true, true
	}
	if name == "Int.toString" && len(args) == 1 {
		bb: base.Byte_Builder
		base.builder_init(&bb, vm.scratch_alloc)
		defer base.builder_destroy(&bb)
		if !base.push_i64(&bb, args[0].data.int_val) {
			vm_fail_oom(f)
			return val_unit(), true, false
		}
		s, ok := t0_clone_string(vm.eval_alloc, base.get_builder_string(&bb))
		if !ok {
			vm_fail_oom(f)
			return val_unit(), true, false
		}
		return val_string(s), true, true
	}
	return val_unit(), false, true
}

@(private = "file")
eval_builtin_float_unary :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	name: string,
	arg: Val,
) -> (Val, bool, bool) {
	x := arg.data.float_val
	if name == "Float.abs" {
		return val_float(math.abs(x)), true, true
	}
	if name == "Float.floor" {
		return val_float(math.floor(x)), true, true
	}
	if name == "Float.ceil" {
		return val_float(math.ceil(x)), true, true
	}
	if name == "Float.round" {
		return val_float(math.round(x)), true, true
	}
	if name == "Float.sqrt" {
		return val_float(math.sqrt(x)), true, true
	}
	if name == "Float.sin" {
		return val_float(math.sin(x)), true, true
	}
	if name == "Float.cos" {
		return val_float(math.cos(x)), true, true
	}
	if name == "Float.toInt" {
		if math.is_nan(x) || math.is_inf(x, 0) {
			vm_trap_defect(f, .Int_Overflow, "Float.toInt on non-finite float")
			return val_unit(), true, false
		}
		return val_int(i64(math.trunc(x))), true, true
	}
	if name == "Float.toBits" {
		return val_int(transmute(i64)base.canonicalize_f64(x)), true, true
	}
	if name == "Float.fromBits" {
		return val_float(transmute(f64)arg.data.int_val), true, true
	}
	if name == "Float.isNaN" {
		return val_bool(math.is_nan(x)), true, true
	}
	if name == "Float.isInfinite" {
		return val_bool(math.is_inf(x, 0)), true, true
	}
	if name == "Float.isFinite" {
		return val_bool(!math.is_nan(x) && !math.is_inf(x, 0)), true, true
	}
	if name == "Float.toString" {
		bb: base.Byte_Builder
		base.builder_init(&bb, vm.scratch_alloc)
		defer base.builder_destroy(&bb)
		if !write_float_canonical(&bb, x) {
			vm_fail_oom(f)
			return val_unit(), true, false
		}
		s, ok := t0_clone_string(vm.eval_alloc, base.get_builder_string(&bb))
		if !ok {
			vm_fail_oom(f)
			return val_unit(), true, false
		}
		return val_string(s), true, true
	}
	return val_unit(), false, true
}

@(private = "file")
eval_builtin_float_extern :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	name: string,
	args: []Val,
) -> (Val, bool, bool) {
	if name == "Float.pi" {
		return val_float(math.PI), true, true
	}
	if len(args) == 1 {
		return eval_builtin_float_unary(vm, f, name, args[0])
	}
	if len(args) == 2 {
		a := args[0].data.float_val
		b := args[1].data.float_val
		if name == "Float.min" {
			return val_float(a if a <= b else b), true, true
		}
		if name == "Float.max" {
			return val_float(a if a >= b else b), true, true
		}
	}
	return val_unit(), false, true
}

@(private = "package")
eval_extern_call_by_id :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	ext_id: core_ir.Extern_Id,
	args: []Val,
) -> (Val, bool) {
	if u32(ext_id) == 0 || int(ext_id) >= len(vm.mod.externs) {
		vm_trap_defect(f, .Extern_Contract, "invalid extern id")
		return val_unit(), false
	}
	ext := vm.mod.externs[u32(ext_id)]
	if vm.config.extern_hook != nil {
		hr := vm.config.extern_hook(vm.config.extern_user_data, vm.mod, ext, args, vm.eval_alloc)
		if hr.handled {
			if hr.is_defect {
				vm_trap_defect(f, hr.defect_kind, hr.defect_msg)
				return val_unit(), false
			}
			if hr.is_fail {
				tag := hr.fail_val.data.variant_val.tag if hr.fail_val.kind == .Variant else u32(0)
				f.unwind = Unwind_State{
					kind      = .Fail,
					err_type  = hr.fail_type,
					error_tag = tag,
					val       = hr.fail_val,
				}
				return val_unit(), false
			}
			return hr.value, true
		}
	}
	name := get_interned_name(vm.mod, ext.name)
	if v, matched, ok := eval_builtin_int_extern(vm, f, name, args); matched {
		return v, ok
	}
	if v, matched, ok := eval_builtin_float_extern(vm, f, name, args); matched {
		return v, ok
	}
	vm_trap_defect(f, .Extern_Contract, "unimplemented extern in T0")
	return val_unit(), false
}
