package t0

import "exp:base"
import "exp:core_ir"

@(private = "file")
find_handler_clause :: proc(
	mod: ^core_ir.Core_Module,
	hdl_id: base.Handler_Id,
	op_idx: u16,
) -> (core_ir.Core_Handler_Clause, bool) {
	if u32(hdl_id) == 0 || int(hdl_id) >= len(mod.handlers) {
		return {}, false
	}
	hd := mod.handlers[u32(hdl_id)]
	for i := u32(0); i < u32(hd.clauses_len); i += 1 {
		cl := mod.handler_clauses[hd.clauses_start + i]
		if cl.op_index == op_idx {
			return cl, true
		}
	}
	return {}, false
}

@(private = "package")
invoke_handler_fn :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	fn_id: base.Func_Id,
	hdl: ^Val_Handler,
	op_args: []Val,
	cont_id: Cont_Id,
) -> bool {
	if u32(fn_id) == 0 || int(fn_id) >= len(vm.mod.funcs) {
		vm_trap_defect(f, .Unreachable, "invalid handler clause fn")
		return false
	}
	fn := vm.mod.funcs[u32(fn_id)]
	state := hdl.state if hdl != nil else nil
	s_len := len(state)
	a_len := len(op_args)
	if s_len == 0 {
		return vm_invoke_func(vm, f, fn_id, op_args, nil, false, cont_id)
	}
	p_len := int(fn.params_len)
	c_len := int(fn.cap_params_len)
	state_in_params := p_len - a_len
	if state_in_params < 0 || state_in_params > s_len {
		return vm_invoke_func(vm, f, fn_id, op_args, nil, false, cont_id)
	}
	all_args, ok1 := t0_alloc_slice(vm.eval_alloc, Val, u32(p_len))
	if !ok1 {
		vm_fail_oom(f)
		return false
	}
	if state_in_params > 0 {
		copy(all_args[:state_in_params], state[:state_in_params])
	}
	if a_len > 0 {
		copy(all_args[state_in_params:], op_args)
	}
	caps: []Val
	if c_len > 0 && state_in_params + c_len <= s_len {
		caps = state[state_in_params : state_in_params + c_len]
	}
	return vm_invoke_func(vm, f, fn_id, all_args, caps, false, cont_id)
}

@(private = "file")
clone_single_frame :: proc(vm: ^T0_VM, src: Eval_Frame, val_delta: i64) -> (Eval_Frame, bool) {
	dst := src
	dst.val_base = u32(i64(src.val_base) + val_delta)
	if (src.kind == .Call_Func || src.kind == .Handle_Scope) && len(src.locals) > 0 {
		locs, ok := t0_alloc_slice(vm.eval_alloc, Val, u32(len(src.locals)))
		if !ok {
			return {}, false
		}
		copy(locs, src.locals)
		dst.locals = locs
	}
	if src.loop_st != nil {
		ls, ok := t0_alloc_one(vm.eval_alloc, Loop_State)
		if !ok {
			return {}, false
		}
		ls^ = src.loop_st^
		dst.loop_st = ls
	}
	if src.try_st != nil {
		ts, ok := t0_alloc_one(vm.eval_alloc, Try_Finally_State)
		if !ok {
			return {}, false
		}
		ts^ = src.try_st^
		dst.try_st = ts
	}
	if src.handle_st != nil {
		hs, ok := t0_alloc_one(vm.eval_alloc, Handle_Scope_State)
		if !ok {
			return {}, false
		}
		hs^ = src.handle_st^
		dst.handle_st = hs
	}
	if src.ho_st != nil {
		ho, ok := t0_alloc_one(vm.eval_alloc, Ho_List_State)
		if !ok {
			return {}, false
		}
		ho^ = src.ho_st^
		if len(src.ho_st.out_items) > 0 {
			oi, ok2 := t0_alloc_slice(vm.eval_alloc, Val, u32(len(src.ho_st.out_items)))
			if !ok2 {
				return {}, false
			}
			copy(oi, src.ho_st.out_items)
			ho.out_items = oi
		}
		dst.ho_st = ho
	}
	return dst, true
}

@(private = "file")
recompute_call_depth :: proc(f: ^Fiber_State) -> u32 {
	d: u32 = 0
	for i := u32(0); i < f.frame_len; i += 1 {
		if f.frames[i].kind == .Call_Func {
			d += 1
		}
	}
	return d
}

@(private = "file")
find_matching_handle_frame :: proc(f: ^Fiber_State, scope_id: u64) -> (u32, bool) {
	for i := f.frame_len; i > 0; i -= 1 {
		fr := &f.frames[i - 1]
		if fr.kind != .Handle_Scope || fr.step != 1 || fr.handle_st == nil {
			continue
		}
		for h in fr.handle_st.installed {
			if h != nil && h.scope_id == scope_id {
				return i - 1, true
			}
		}
	}
	return 0, false
}

@(private = "file")
alloc_cont_obj :: proc(vm: ^T0_VM, f: ^Fiber_State, obj: Cont_Obj) -> (Cont_Id, bool) {
	if vm.cont_len >= MAX_T0_CONTS {
		vm_trap_defect(f, .Capacity_Exceeded, "max continuations exceeded")
		return INVALID_CONT, false
	}
	if int(vm.cont_len) >= len(vm.conts) {
		new_cap := min(MAX_T0_CONTS, max(u32(8), u32(len(vm.conts)) * 2))
		grown, ok := t0_grow_slice(vm.eval_alloc, vm.conts, new_cap)
		if !ok {
			vm_fail_oom(f)
			return INVALID_CONT, false
		}
		vm.conts = grown
	}
	cid := Cont_Id(vm.cont_len)
	vm.conts[vm.cont_len] = obj
	vm.cont_len += 1
	return cid, true
}

@(private = "package")
maybe_schedule_cont_drop_cleanup :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	frame: ^Eval_Frame,
	is_normal: bool,
	normal_val: Val,
) -> bool {
	cid := frame.cont_id
	frame.cont_id = INVALID_CONT
	if cid == INVALID_CONT || u32(cid) >= vm.cont_len {
		return false
	}
	cobj := &vm.conts[u32(cid)]
	if cobj.resumed_count > 0 || !cobj.has_cleanup || len(cobj.frames) <= 1 {
		return false
	}
	saved, ok := t0_alloc_one(vm.eval_alloc, Unwind_State)
	if !ok {
		vm_fail_oom(f)
		return true
	}
	if is_normal {
		saved^ = Unwind_State{kind = .None, val = normal_val}
	} else {
		saved^ = f.unwind
	}
	f.val_len = frame.val_base
	f.frame_len -= 1
	f.call_depth -= 1
	target_len := f.frame_len
	restore_vb := f.val_len
	for i := 0; i < len(cobj.frames); i += 1 {
		cloned, c_ok := clone_single_frame(vm, cobj.frames[i], i64(restore_vb))
		if !c_ok {
			vm_fail_oom(f)
			return true
		}
		if !fiber_push_frame(vm, f, cloned) {
			return true
		}
	}
	f.call_depth = recompute_call_depth(f)
	f.unwind = Unwind_State{
		kind             = .Drop_Cont_Cleanup,
		drop_target_len  = target_len,
		saved_after_drop = saved,
	}
	return true
}

@(private = "file")
clause_matches_fail_type :: proc(
	mod: ^core_ir.Core_Module,
	fn_id: base.Func_Id,
	state_len: int,
	err_type: base.Type_Id,
) -> (bool, bool) {
	if u32(fn_id) == 0 || int(fn_id) >= len(mod.funcs) {
		return false, false
	}
	fn := mod.funcs[u32(fn_id)]
	if fn.params_len == 0 {
		return true, false
	}
	err_param_idx := fn.params_len - 1
	if state_len < int(fn.params_len) {
		err_param_idx = u16(state_len)
	}
	ep_ty := mod.locals[fn.params_start + u32(err_param_idx)].type_id
	if ep_ty == base.INVALID_TYPE {
		return true, false
	}
	td := mod.types_table[u32(ep_ty)]
	if td.kind == .Error_Union {
		return true, true
	}
	if td.kind == .Poly_Var || ep_ty == err_type {
		return true, false
	}
	return false, false
}

@(private = "file")
try_match_fail_in_handler :: proc(
	mod: ^core_ir.Core_Module,
	hdl: ^Val_Handler,
	err_type: base.Type_Id,
	error_tag: u32,
) -> (base.Func_Id, bool, bool) {
	if hdl == nil || u32(hdl.handler_id) == 0 || int(hdl.handler_id) >= len(mod.handlers) {
		return base.INVALID_FUNC, false, false
	}
	hd := mod.handlers[u32(hdl.handler_id)]
	if u32(hd.effect_id) == 0 || int(hd.effect_id) >= len(mod.effects) {
		return base.INVALID_FUNC, false, false
	}
	eff := mod.effects[u32(hd.effect_id)]
	if get_interned_name(mod, eff.name) != "Fail" {
		return base.INVALID_FUNC, false, false
	}
	has_tagged := eff.ops_len > 1
	for i := u32(0); i < u32(hd.clauses_len); i += 1 {
		op_i := mod.handler_clauses[hd.clauses_start + i].op_index
		if op_i != 0 && op_i != 0xffff {
			has_tagged = true
		}
	}
	if has_tagged {
		for i := u32(0); i < u32(hd.clauses_len); i += 1 {
			cl := mod.handler_clauses[hd.clauses_start + i]
			if cl.op_index == u16(error_tag) {
				ok, wrap := clause_matches_fail_type(mod, cl.clause_fn, len(hdl.state), err_type)
				if ok {
					return cl.clause_fn, wrap, true
				}
			}
		}
		for i := u32(0); i < u32(hd.clauses_len); i += 1 {
			cl := mod.handler_clauses[hd.clauses_start + i]
			if cl.op_index == 0xffff {
				ok, wrap := clause_matches_fail_type(mod, cl.clause_fn, len(hdl.state), err_type)
				if ok {
					return cl.clause_fn, wrap, true
				}
			}
		}
		return base.INVALID_FUNC, false, false
	}
	for i := u32(0); i < u32(hd.clauses_len); i += 1 {
		cl := mod.handler_clauses[hd.clauses_start + i]
		ok, wrap := clause_matches_fail_type(mod, cl.clause_fn, len(hdl.state), err_type)
		if ok {
			return cl.clause_fn, wrap, true
		}
	}
	return base.INVALID_FUNC, false, false
}

@(private = "package")
handle_unwind_handle_scope :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) -> bool {
	hs := frame.handle_st
	vb := frame.val_base
	if frame.step != 1 || hs == nil || f.unwind.kind == .Cancel {
		f.val_len = vb
		f.frame_len -= 1
		return true
	}
	if f.unwind.kind == .Abort_To_Scope {
		for h in hs.installed {
			if h != nil && h.scope_id == f.unwind.target_scope_id {
				uw := f.unwind
				f.unwind = {}
				f.val_len = vb
				f.frame_len -= 1
				return invoke_handler_fn(
					vm, f, uw.abort_clause_fn, uw.abort_handler, uw.abort_args, INVALID_CONT,
				)
			}
		}
		f.val_len = vb
		f.frame_len -= 1
		return true
	}
	if f.unwind.kind == .Fail {
		for i := len(hs.installed); i > 0; i -= 1 {
			h := hs.installed[i - 1]
			cfn, wrap, matched := try_match_fail_in_handler(
				vm.mod, h, f.unwind.err_type, f.unwind.error_tag,
			)
			if !matched {
				continue
			}
			uw := f.unwind
			f.unwind = {}
			f.val_len = vb
			f.frame_len -= 1
			arg_v := uw.val
			if wrap {
				ev, ok := val_make_error(vm.eval_alloc, uw.err_type, uw.error_tag, uw.val, false)
				if !ok {
					vm_fail_oom(f)
					return false
				}
				arg_v = ev
			}
			args := [1]Val{arg_v}
			return invoke_handler_fn(vm, f, cfn, h, args[:], INVALID_CONT)
		}
	}
	f.val_len = vb
	f.frame_len -= 1
	return true
}

@(private = "package")
step_handle_scope_normal :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	vb := frame.val_base
	hs := frame.handle_st
	rv := fiber_pop_val(f)
	if frame.step == 1 && hs != nil {
		ret_fn := hs.return_fn
		owner: ^Val_Handler = nil
		if ret_fn == base.INVALID_FUNC {
			for i := len(hs.installed); i > 0; i -= 1 {
				h := hs.installed[i - 1]
				if h != nil && u32(h.handler_id) > 0 && int(h.handler_id) < len(vm.mod.handlers) {
					rfn := vm.mod.handlers[u32(h.handler_id)].return_fn
					if rfn != base.INVALID_FUNC {
						ret_fn = rfn
						owner = h
						break
					}
				}
			}
		} else if len(hs.installed) > 0 {
			for i := len(hs.installed); i > 0; i -= 1 {
				h := hs.installed[i - 1]
				if h != nil && u32(h.handler_id) > 0 && int(h.handler_id) < len(vm.mod.handlers) &&
					vm.mod.handlers[u32(h.handler_id)].return_fn == ret_fn {
					owner = h
					break
				}
			}
			if owner == nil {
				owner = hs.installed[0]
			}
		}
		if ret_fn != base.INVALID_FUNC {
			f.val_len = vb
			frame.step = 2
			args := [1]Val{rv}
			_ = invoke_handler_fn(vm, f, ret_fn, owner, args[:], INVALID_CONT)
			return
		}
	}
	finish_eval_node(vm, f, vb, rv)
}

@(private = "file")
step_handler_new :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	d := vm.mod.data[u32(frame.node_id)]
	cnt := vm.mod.extra[d.a]
	if step_extra_children(vm, f, frame, d.a + 1, cnt) {
		return
	}
	vb := frame.val_base
	st_vals, ok := t0_alloc_slice(vm.eval_alloc, Val, cnt)
	if !ok {
		vm_fail_oom(f)
		return
	}
	copy(st_vals, f.vals[vb : vb + cnt])
	hv, h_ok := val_make_handler(vm.eval_alloc, base.Handler_Id(d.b), 0, st_vals)
	if !h_ok {
		vm_fail_oom(f)
		return
	}
	finish_eval_node(vm, f, vb, hv)
}

@(private = "file")
step_handle_scope_node :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	mod := vm.mod
	d := mod.data[u32(frame.node_id)]
	vb := frame.val_base
	bc := mod.extra[d.a + 1]
	if frame.step < bc {
		c := base.Core_Id(mod.extra[d.a + 2 + frame.step * 2 + 1])
		frame.step += 1
		_ = fiber_push_node(vm, f, c)
		return
	}
	installed, ok1 := t0_alloc_slice(vm.eval_alloc, ^Val_Handler, bc)
	hs, ok2 := t0_alloc_one(vm.eval_alloc, Handle_Scope_State)
	if !ok1 || !ok2 {
		vm_fail_oom(f)
		return
	}
	for i := u32(0); i < bc; i += 1 {
		orig, h_ok := as_handler_val(f.vals[vb + i])
		if !h_ok {
			vm_trap_defect(f, .Unreachable, "expected handler value in handle scope")
			return
		}
		sid := vm.next_scope_uid
		vm.next_scope_uid += 1
		inst_v, i_ok := val_make_handler(vm.eval_alloc, orig.handler_id, sid, orig.state)
		if !i_ok {
			vm_fail_oom(f)
			return
		}
		installed[i] = inst_v.data.handler_val
		cap_loc := core_ir.Local_Id(mod.extra[d.a + 2 + i * 2])
		if !write_local_val(vm, f, cap_loc, inst_v) {
			return
		}
	}
	ret_fn := base.Func_Id(mod.extra[d.a + 2 + bc * 2])
	hs^ = Handle_Scope_State{
		shape     = core_ir.Handler_Shape(d.b),
		return_fn = ret_fn,
		installed = installed,
	}
	nid := frame.node_id
	f.val_len = vb
	f.frame_len -= 1
	if fiber_push_frame(vm, f, Eval_Frame{
		kind = .Handle_Scope, node_id = nid, step = 1, val_base = vb, handle_st = hs,
	}) {
		_ = fiber_push_node(vm, f, base.Core_Id(mod.extra[d.a]))
	}
}

@(private = "file")
step_perform_control :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	mod := vm.mod
	d := mod.data[u32(frame.node_id)]
	arg_cnt := mod.extra[d.a + 1]
	if step_extra_children(vm, f, frame, d.a + 2, arg_cnt) {
		return
	}
	vb := frame.val_base
	cap_v, cap_ok := read_local_val(vm, f, core_ir.Local_Id(mod.extra[d.a]))
	if !cap_ok {
		return
	}
	hdl, h_ok := as_handler_val(cap_v)
	if !h_ok || u32(hdl.handler_id) == 0 || int(hdl.handler_id) >= len(mod.handlers) {
		vm_trap_defect(f, .Unreachable, "expected control handler capability")
		return
	}
	cl, cl_ok := find_handler_clause(mod, hdl.handler_id, u16(d.b))
	if !cl_ok {
		vm_trap_defect(f, .Unreachable, "missing control handler clause")
		return
	}
	hdesc := mod.handlers[u32(hdl.handler_id)]
	if hdesc.shape == .Service || (hdesc.shape != .Abortive && cl.is_tail_resumptive) {
		args := f.vals[vb : vb + arg_cnt]
		f.val_len = vb
		f.frame_len -= 1
		_ = invoke_handler_fn(vm, f, cl.clause_fn, hdl, args, INVALID_CONT)
		return
	}
	hs_idx, found_hs := find_matching_handle_frame(f, hdl.scope_id)
	if !found_hs {
		vm_trap_defect(f, .Unreachable, "unhandled control effect")
		return
	}
	args_copy, a_ok := t0_alloc_slice(vm.eval_alloc, Val, arg_cnt)
	if !a_ok {
		vm_fail_oom(f)
		return
	}
	copy(args_copy, f.vals[vb : vb + arg_cnt])
	if hdesc.shape == .Abortive || !cl.uses_resume {
		f.val_len = vb
		f.frame_len -= 1
		f.unwind = Unwind_State{
			kind            = .Abort_To_Scope,
			target_scope_id = hdl.scope_id,
			abort_clause_fn = cl.clause_fn,
			abort_handler   = hdl,
			abort_args      = args_copy,
		}
		return
	}
	capture_cont_and_invoke(vm, f, hs_idx, vb, hdl, cl, hdesc, args_copy)
}

@(private = "file")
attach_enclosing_locals :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	hs_idx: u32,
	dst: ^Eval_Frame,
) -> bool {
	if dst.fn_id != base.INVALID_FUNC {
		return true
	}
	for i := hs_idx; i > 0; i -= 1 {
		fr := &f.frames[i - 1]
		if fr.kind == .Call_Func || (fr.kind == .Handle_Scope && fr.fn_id != base.INVALID_FUNC) {
			dst.fn_id = fr.fn_id
			if len(fr.locals) > 0 {
				locs, ok := t0_alloc_slice(vm.eval_alloc, Val, u32(len(fr.locals)))
				if !ok {
					return false
				}
				copy(locs, fr.locals)
				dst.locals = locs
			}
			return true
		}
	}
	return true
}

@(private = "file")
capture_cont_and_invoke :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	hs_idx: u32,
	pc_vb: u32,
	hdl: ^Val_Handler,
	cl: core_ir.Core_Handler_Clause,
	hdesc: core_ir.Core_Handler_Desc,
	args_copy: []Val,
) {
	f.frame_len -= 1
	f.val_len = pc_vb
	hs_vb := f.frames[hs_idx].val_base
	cap_f_len := f.frame_len - hs_idx
	cap_v_len := f.val_len - hs_vb
	cap_frames, ok1 := t0_alloc_slice(vm.eval_alloc, Eval_Frame, cap_f_len)
	cap_vals, ok2 := t0_alloc_slice(vm.eval_alloc, Val, cap_v_len)
	if !ok1 || !ok2 {
		vm_fail_oom(f)
		return
	}
	has_cleanup := false
	for i := u32(0); i < cap_f_len; i += 1 {
		cloned, c_ok := clone_single_frame(vm, f.frames[hs_idx + i], -i64(hs_vb))
		if !c_ok {
			vm_fail_oom(f)
			return
		}
		cap_frames[i] = cloned
		if i > 0 && ((cloned.kind == .Try_Finally && cloned.step == 1) ||
			(cloned.kind == .Async_Comb && cloned.async_st != nil && cloned.async_st.sem_acquired)) {
			has_cleanup = true
		}
	}
	if !attach_enclosing_locals(vm, f, hs_idx, &cap_frames[0]) {
		vm_fail_oom(f)
		return
	}
	copy(cap_vals, f.vals[hs_vb : hs_vb + cap_v_len])
	is_ms := cl.is_multi_shot || hdesc.shape == .Multi_Shot_Control
	cid, cid_ok := alloc_cont_obj(vm, f, Cont_Obj{
		frames        = cap_frames,
		vals          = cap_vals,
		is_multi_shot = is_ms,
		has_cleanup   = has_cleanup,
	})
	if !cid_ok {
		return
	}
	f.frame_len = hs_idx
	f.val_len = hs_vb
	f.call_depth = recompute_call_depth(f)
	call_args, ca_ok := t0_alloc_slice(vm.eval_alloc, Val, u32(len(args_copy) + 1))
	if !ca_ok {
		vm_fail_oom(f)
		return
	}
	copy(call_args[:len(args_copy)], args_copy)
	call_args[len(args_copy)] = val_cont(cid)
	_ = invoke_handler_fn(vm, f, cl.clause_fn, hdl, call_args, cid)
}

@(private = "file")
step_resume_cont :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	d := vm.mod.data[u32(frame.node_id)]
	vb := frame.val_base
	if frame.step == 0 {
		frame.step = 1
		_ = fiber_push_node(vm, f, base.Core_Id(d.b))
		return
	}
	if frame.step == 2 {
		finish_eval_node(vm, f, vb, f.vals[vb])
		return
	}
	arg_v := fiber_pop_val(f)
	cont_v, ok := read_local_val(vm, f, core_ir.Local_Id(d.a))
	if !ok {
		return
	}
	if cont_v.kind != .Cont {
		vm_trap_defect(f, .Unreachable, "expected continuation value")
		return
	}
	cid := u32(cont_v.data.cont_id)
	if cid == 0 || cid >= vm.cont_len {
		vm_trap_defect(f, .Unreachable, "invalid continuation id")
		return
	}
	cobj := &vm.conts[cid]
	if !cobj.is_multi_shot && cobj.resumed_count > 0 {
		vm_trap_defect(f, .Panic, "one-shot continuation resumed more than once")
		return
	}
	cobj.resumed_count += 1
	if f.frame_len + u32(len(cobj.frames)) > MAX_T0_CESK_FRAMES {
		f.unwind = Unwind_State{kind = .Stack_Overflow}
		return
	}
	extra_calls: u32 = 0
	for cf in cobj.frames {
		if cf.kind == .Call_Func {
			extra_calls += 1
		}
	}
	if f.call_depth + extra_calls > vm.config.max_frames {
		f.unwind = Unwind_State{kind = .Stack_Overflow}
		return
	}
	frame.step = 2
	restore_vb := f.val_len
	for v in cobj.vals {
		if !fiber_push_val(vm, f, v) {
			return
		}
	}
	for cf in cobj.frames {
		cloned, c_ok := clone_single_frame(vm, cf, i64(restore_vb))
		if !c_ok {
			vm_fail_oom(f)
			return
		}
		if !fiber_push_frame(vm, f, cloned) {
			return
		}
	}
	f.call_depth += extra_calls
	_ = fiber_push_val(vm, f, arg_v)
}

@(private = "file")
step_error_ops :: proc(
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
	if op == .Error_Wrap {
		ev, ok := val_make_error(vm.eval_alloc, vm.mod.types[d.a], d.b, v, true)
		if !ok {
			vm_fail_oom(f)
			return
		}
		finish_eval_node(vm, f, vb, ev)
	} else if op == .Error_Unwrap {
		ev, e_ok := as_error_val(v)
		out_v := ev.payload if e_ok else v
		finish_eval_node(vm, f, vb, out_v)
	} else {
		matched := false
		if ev, e_ok := as_error_val(v); e_ok {
			matched = (ev.tag == d.b) if ev.from_wrap else (ev.tag == d.b || u32(ev.err_type) == d.b)
		} else if vr, v_ok := as_variant_val(v); v_ok {
			matched = vr.tag == d.b
		}
		finish_eval_node(vm, f, vb, val_bool(matched))
	}
}

@(private = "file")
step_perform_service :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	mod := vm.mod
	d := mod.data[u32(frame.node_id)]
	arg_cnt := mod.extra[d.a + 1]
	if step_extra_children(vm, f, frame, d.a + 2, arg_cnt) {
		return
	}
	vb := frame.val_base
	cap_v, cap_ok := read_local_val(vm, f, core_ir.Local_Id(mod.extra[d.a]))
	if !cap_ok {
		return
	}
	hdl, h_ok := as_handler_val(cap_v)
	if !h_ok || u32(hdl.handler_id) == 0 || int(hdl.handler_id) >= len(mod.handlers) {
		vm_trap_defect(f, .Unreachable, "expected control handler capability")
		return
	}
	cl, cl_ok := find_handler_clause(mod, hdl.handler_id, u16(d.b))
	if !cl_ok {
		vm_trap_defect(f, .Unreachable, "missing service handler clause")
		return
	}
	args := f.vals[vb : vb + arg_cnt]
	f.val_len = vb
	f.frame_len -= 1
	_ = invoke_handler_fn(vm, f, cl.clause_fn, hdl, args, INVALID_CONT)
}

@(private = "package")
step_effect_op :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	frame: ^Eval_Frame,
	op: core_ir.Core_Op,
) {
	d := vm.mod.data[u32(frame.node_id)]
	vb := frame.val_base
	switch op {
	case .Handler_New:
		step_handler_new(vm, f, frame)
	case .Handle_Scope:
		step_handle_scope_node(vm, f, frame)
	case .Perform_Service:
		step_perform_service(vm, f, frame)
	case .Perform_Fail:
		if frame.step == 0 {
			frame.step = 1
			_ = fiber_push_node(vm, f, base.Core_Id(d.a))
			return
		}
		ev := f.vals[vb]
		err_ty := base.Type_Id(d.b)
		tag := u32(0)
		payload := ev
		if er, e_ok := as_error_val(ev); e_ok {
			err_ty = er.err_type
			tag = er.tag
			payload = er.payload
		}
		if vr, v_ok := as_variant_val(payload); v_ok {
			tag = vr.tag
		}
		f.val_len = vb
		f.frame_len -= 1
		f.unwind = Unwind_State{kind = .Fail, err_type = err_ty, error_tag = tag, val = payload}
	case .Perform_Control:
		step_perform_control(vm, f, frame)
	case .Resume_Cont:
		step_resume_cont(vm, f, frame)
	case .Error_Wrap, .Error_Unwrap, .Error_Match_Tag:
		step_error_ops(vm, f, frame, op)
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New,
		.Record_Get, .Record_Update, .Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get,
		.Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_None,
		.Option_Some,
		.Option_Is_Some, .Option_Unwrap, .List_New, .List_Get, .List_Set, .List_Len,
		.List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_New, .Map_Get, .Map_Set,
		.Map_Op, .String_Op, .Bytes_Op, .Ref_New, .Ref_Get, .Ref_Set, .Range_New, .Seq,
		.Let_Bind, .If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str, .Loop_While,
		.Loop_For_Range, .Loop_For_Each, .Loop_Infinite, .Break_Loop, .Continue_Loop,
		.Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally, .Drop_Affine, .Defect_Trap,
		.Closure_New, .Call_Direct, .Call_Indirect, .Call_Extern, .Dict_Make, .Dict_Call,
		.Async_Prim, .Print_Val, .Assert_Cond, .Assert_Eq:
		unreachable()
	}
}
