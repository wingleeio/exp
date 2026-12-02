package t0

import "exp:base"
import "exp:core_ir"

@(private = "file")
is_fiber_terminal :: proc(s: Fiber_Status) -> bool {
	return s == .Completed || s == .Failed || s == .Cancelled || s == .Defected
}

@(private = "package")
is_scope_cancelled :: proc(vm: ^T0_VM, scope_id: u32) -> bool {
	sid := scope_id
	for sid > 0 && sid < vm.scope_len {
		if vm.scopes[sid].cancelled {
			return true
		}
		sid = vm.scopes[sid].parent_id
	}
	return false
}

@(private = "package")
is_fiber_or_scope_cancelled :: proc(vm: ^T0_VM, f: ^Fiber_State) -> bool {
	return f.cancelled || is_scope_cancelled(vm, f.scope_id)
}

@(private = "file")
ready_enqueue :: proc(vm: ^T0_VM, fid: Fiber_Id) -> bool {
	if fid == INVALID_FIBER || u32(fid) >= vm.fiber_len {
		return false
	}
	f := vm.fibers[u32(fid)]
	if is_fiber_terminal(f.status) || f.status == .Ready {
		return true
	}
	f.status = .Ready
	if vm.ready_head + vm.ready_len >= u32(len(vm.ready_queue)) {
		if vm.ready_head > 0 {
			copy(vm.ready_queue[:vm.ready_len], vm.ready_queue[vm.ready_head : vm.ready_head + vm.ready_len])
			vm.ready_head = 0
		}
		if vm.ready_len >= u32(len(vm.ready_queue)) {
			new_cap := max(u32(16), u32(len(vm.ready_queue)) * 2)
			grown, ok := t0_grow_slice(vm.eval_alloc, vm.ready_queue, new_cap)
			if !ok {
				return false
			}
			vm.ready_queue = grown
		}
	}
	vm.ready_queue[vm.ready_head + vm.ready_len] = fid
	vm.ready_len += 1
	return true
}

@(private = "file")
ready_dequeue :: proc(vm: ^T0_VM) -> (Fiber_Id, bool) {
	if vm.ready_len == 0 {
		return INVALID_FIBER, false
	}
	fid := vm.ready_queue[vm.ready_head]
	vm.ready_head += 1
	vm.ready_len -= 1
	if vm.ready_len == 0 {
		vm.ready_head = 0
	}
	return fid, true
}

@(private = "file")
append_fiber_id :: proc(
	vm: ^T0_VM,
	buf: ^[]Fiber_Id,
	count: ^u32,
	fid: Fiber_Id,
) -> bool {
	if int(count^) >= len(buf^) {
		new_cap := max(u32(4), u32(len(buf^)) * 2)
		grown, ok := t0_grow_slice(vm.eval_alloc, buf^, new_cap)
		if !ok {
			return false
		}
		buf^ = grown
	}
	buf^[count^] = fid
	count^ += 1
	return true
}

@(private = "file")
remove_fiber_id :: proc(buf: []Fiber_Id, count: ^u32, fid: Fiber_Id) {
	for i := u32(0); i < count^; i += 1 {
		if buf[i] == fid {
			for j := i + 1; j < count^; j += 1 {
				buf[j - 1] = buf[j]
			}
			count^ -= 1
			return
		}
	}
}

@(private = "file")
alloc_async_scope :: proc(vm: ^T0_VM, parent_id: u32, owner: Fiber_Id) -> (u32, bool) {
	if vm.scope_len >= MAX_T0_SCOPES {
		return 0, false
	}
	if int(vm.scope_len) >= len(vm.scopes) {
		new_cap := min(MAX_T0_SCOPES, max(u32(8), u32(len(vm.scopes)) * 2))
		grown, ok := t0_grow_slice(vm.eval_alloc, vm.scopes, new_cap)
		if !ok {
			return 0, false
		}
		vm.scopes = grown
	}
	sid := vm.scope_len
	vm.scopes[sid] = Async_Scope_Obj{id = sid, parent_id = parent_id, owner_fiber = owner}
	vm.scope_len += 1
	return sid, true
}

@(private = "package")
vm_spawn_raw_fiber :: proc(vm: ^T0_VM, scope_id: u32) -> (Fiber_Id, bool) {
	if vm.fiber_len >= MAX_T0_FIBERS {
		return INVALID_FIBER, false
	}
	if int(vm.fiber_len) >= len(vm.fibers) {
		new_cap := min(MAX_T0_FIBERS, max(u32(8), u32(len(vm.fibers)) * 2))
		grown, ok := t0_grow_slice(vm.eval_alloc, vm.fibers, new_cap)
		if !ok {
			return INVALID_FIBER, false
		}
		vm.fibers = grown
	}
	fid := Fiber_Id(vm.fiber_len)
	fobj, f_ok := t0_alloc_one(vm.eval_alloc, Fiber_State)
	if !f_ok {
		return INVALID_FIBER, false
	}
	fobj^ = Fiber_State{
		id              = fid,
		status          = .Suspended,
		scope_id        = scope_id,
		parent_scope_id = scope_id,
	}
	vm.fibers[vm.fiber_len] = fobj
	vm.fiber_len += 1
	if scope_id > 0 && scope_id < vm.scope_len {
		if is_scope_cancelled(vm, scope_id) {
			fobj.cancelled = true
		}
		sc := &vm.scopes[scope_id]
		if !append_fiber_id(vm, &sc.children, &sc.child_len, fid) {
			return INVALID_FIBER, false
		}
	}
	return fid, true
}

@(private = "file")
push_fiber_own_scope :: proc(vm: ^T0_VM, child: ^Fiber_State, parent_sid: u32) -> bool {
	own_sid, ok := alloc_async_scope(vm, parent_sid, child.id)
	if !ok {
		return false
	}
	if is_scope_cancelled(vm, parent_sid) {
		vm.scopes[own_sid].cancelled = true
	}
	st, st_ok := t0_alloc_one(vm.eval_alloc, Async_Comb_State)
	if !st_ok {
		return false
	}
	st^ = Async_Comb_State{
		kind           = .Scope,
		scope_id       = own_sid,
		prev_scope_id  = parent_sid,
		is_fiber_scope = true,
	}
	child.scope_id = own_sid
	return fiber_push_frame(vm, child, Eval_Frame{
		kind     = .Async_Comb,
		step     = 1,
		val_base = 0,
		async_st = st,
	})
}

@(private = "file")
spawn_callable_fiber :: proc(
	vm: ^T0_VM,
	scope_id: u32,
	callee: Val,
	args: []Val,
) -> (Fiber_Id, bool) {
	fid, ok := vm_spawn_raw_fiber(vm, scope_id)
	if !ok {
		return INVALID_FIBER, false
	}
	child := vm.fibers[u32(fid)]
	if !push_fiber_own_scope(vm, child, scope_id) {
		return INVALID_FIBER, false
	}
	if !vm_invoke_callable(vm, child, callee, args, nil, false) {
		return INVALID_FIBER, false
	}
	if !ready_enqueue(vm, fid) {
		return INVALID_FIBER, false
	}
	return fid, true
}

@(private = "file")
register_timer :: proc(
	vm: ^T0_VM,
	duration: i64,
	is_timeout: bool,
	target_fiber: Fiber_Id,
	target_scope: u32,
) -> (u32, bool) {
	if vm.timer_len >= MAX_T0_TIMERS {
		return 0, false
	}
	if int(vm.timer_len) >= len(vm.timers) {
		new_cap := min(MAX_T0_TIMERS, max(u32(16), u32(len(vm.timers)) * 2))
		grown, ok := t0_grow_slice(vm.eval_alloc, vm.timers, new_cap)
		if !ok {
			return 0, false
		}
		vm.timers = grown
	}
	dur := duration if duration > 0 else i64(0)
	deadline, ok := base.checked_add_i64(vm.clock_ns, dur)
	if !ok {
		deadline = max(i64)
	}
	idx := vm.timer_len
	vm.timers[idx] = Timer_Obj{
		deadline_ns  = deadline,
		seq          = vm.next_timer_seq,
		active       = true,
		is_timeout   = is_timeout,
		target_fiber = target_fiber,
		target_scope = target_scope,
	}
	vm.next_timer_seq += 1
	vm.timer_len += 1
	return idx, true
}

@(private = "file")
all_scope_children_terminal :: proc(vm: ^T0_VM, scope_id: u32) -> bool {
	if scope_id == 0 || scope_id >= vm.scope_len {
		return true
	}
	sc := &vm.scopes[scope_id]
	for i := u32(0); i < sc.child_len; i += 1 {
		cid := sc.children[i]
		if !is_fiber_terminal(vm.fibers[u32(cid)].status) {
			return false
		}
	}
	return true
}

@(private = "file")
detach_suspended_fiber :: proc(vm: ^T0_VM, f: ^Fiber_State) {
	switch f.wait_kind {
	case .None:
	case .Scope_Wait:
		if f.wait_target > 0 && f.wait_target < vm.scope_len {
			if vm.scopes[f.wait_target].scope_waiter == f.id {
				vm.scopes[f.wait_target].scope_waiter = INVALID_FIBER
			}
		}
	case .Race_Wait:
		if f.wait_target > 0 && f.wait_target < vm.scope_len {
			if vm.scopes[f.wait_target].race_waiter == f.id {
				vm.scopes[f.wait_target].race_waiter = INVALID_FIBER
			}
		}
	case .Timeout_Wait:
		if f.wait_target > 0 && f.wait_target < vm.scope_len {
			if vm.scopes[f.wait_target].timeout_waiter == f.id {
				vm.scopes[f.wait_target].timeout_waiter = INVALID_FIBER
			}
		}
	case .Timer:
		if f.wait_target < vm.timer_len {
			vm.timers[f.wait_target].active = false
		}
	case .Join_Fiber:
		if f.wait_target > 0 && f.wait_target < vm.fiber_len {
			tf := vm.fibers[f.wait_target]
			remove_fiber_id(tf.join_waiters, &tf.join_len, f.id)
		}
	case .Chan_Send:
		if f.wait_target > 0 && f.wait_target < vm.chan_len {
			ch := &vm.chans[f.wait_target]
			remove_fiber_id(ch.send_waiters, &ch.send_len, f.id)
		}
	case .Chan_Recv:
		if f.wait_target > 0 && f.wait_target < vm.chan_len {
			ch := &vm.chans[f.wait_target]
			remove_fiber_id(ch.recv_waiters, &ch.recv_len, f.id)
		}
	case .Sem_Acquire:
		if f.wait_target > 0 && f.wait_target < vm.sem_len {
			sm := &vm.sems[f.wait_target]
			remove_fiber_id(sm.waiters, &sm.waiter_len, f.id)
		}
	}
	f.wait_kind = .None
	f.wait_target = 0
}

@(private = "file")
run_sync_cancel_hook :: proc(vm: ^T0_VM, scope_id: u32, cb: Val) {
	if cb.kind != .Closure {
		return
	}
	hf: Fiber_State
	hf.status = .Running
	hf.scope_id = 1
	if !vm_invoke_callable(vm, &hf, cb, nil, nil, false) {
		return
	}
	for step_fiber_once(vm, &hf) {}
	if hf.unwind.kind == .Defect && scope_id > 0 && scope_id < vm.scope_len {
		sc := &vm.scopes[scope_id]
		if !sc.has_failure && !sc.has_defect && !sc.is_race {
			sc.has_defect = true
			sc.defect_kind = hf.unwind.defect_kind
			sc.defect_msg = hf.unwind.defect_msg
		}
	}
}

@(private = "file")
fire_scope_cancel_hooks :: proc(vm: ^T0_VM, scope_id: u32) {
	sc := &vm.scopes[scope_id]
	if sc.signal_ref != INVALID_REF && u32(sc.signal_ref) < vm.ref_len {
		vm.refs[u32(sc.signal_ref)] = val_bool(true)
	}
	n := sc.cancel_len
	sc.cancel_free_head = 0
	for i := u32(0); i < n; i += 1 {
		e := &vm.scopes[scope_id].cancel_hooks[i]
		if !e.active {
			continue
		}
		cb := e.cb
		e.active = false
		e.cb = val_unit()
		e.gen += 1
		run_sync_cancel_hook(vm, scope_id, cb)
	}
	vm.scopes[scope_id].cancel_len = 0
}

@(private = "file")
cancel_scope_children_lifo :: proc(vm: ^T0_VM, scope_id: u32, skip: Fiber_Id = INVALID_FIBER) {
	if scope_id == 0 || scope_id >= vm.scope_len {
		return
	}
	vm.scopes[scope_id].cancelled = true
	fire_scope_cancel_hooks(vm, scope_id)
	if vm.scopes[scope_id].timeout_waiter != INVALID_FIBER &&
		vm.scopes[scope_id].timeout_timer < vm.timer_len {
		vm.timers[vm.scopes[scope_id].timeout_timer].active = false
	}
	count := vm.scopes[scope_id].child_len
	for i := count; i > 0; i -= 1 {
		cid := vm.scopes[scope_id].children[i - 1]
		if cid != skip {
			cancel_fiber(vm, cid)
		}
	}
	for s := vm.scope_len; s > 1; s -= 1 {
		csid := s - 1
		if vm.scopes[csid].parent_id == scope_id && !vm.scopes[csid].cancelled &&
			vm.scopes[csid].owner_fiber != skip {
			cancel_scope_children_lifo(vm, csid, INVALID_FIBER)
		}
	}
	owner_id := vm.scopes[scope_id].owner_fiber
	if owner_id != INVALID_FIBER && owner_id != skip && u32(owner_id) < vm.fiber_len {
		owner := vm.fibers[u32(owner_id)]
		if owner.scope_id == scope_id && !is_fiber_terminal(owner.status) {
			if owner.has_handoff {
				rollback_chan_handoff(vm, owner)
			}
			if owner.status == .Suspended && owner.wait_kind != .Scope_Wait &&
				owner.wait_kind != .Race_Wait && owner.wait_kind != .Timeout_Wait {
				detach_suspended_fiber(vm, owner)
				owner.unwind = Unwind_State{kind = .Cancel}
				_ = ready_enqueue(vm, owner_id)
			}
		}
	}
}

@(private = "file")
cancel_fiber :: proc(vm: ^T0_VM, fid: Fiber_Id) {
	if fid == INVALID_FIBER || u32(fid) >= vm.fiber_len {
		return
	}
	f := vm.fibers[u32(fid)]
	if is_fiber_terminal(f.status) || f.cancelled {
		return
	}
	f.cancelled = true
	if f.has_handoff {
		rollback_chan_handoff(vm, f)
	}
	for s := vm.scope_len; s > 1; s -= 1 {
		if vm.scopes[s - 1].owner_fiber == fid && !vm.scopes[s - 1].cancelled {
			cancel_scope_children_lifo(vm, s - 1, fid)
		}
	}
	f = vm.fibers[u32(fid)]
	if f.status == .Suspended && f.wait_kind != .Scope_Wait &&
		f.wait_kind != .Race_Wait && f.wait_kind != .Timeout_Wait {
		detach_suspended_fiber(vm, f)
		f.cancel_delivered = true
		f.unwind = Unwind_State{kind = .Cancel}
		_ = ready_enqueue(vm, fid)
	}
}

@(private = "file")
notify_scope_on_child_done :: proc(vm: ^T0_VM, f: ^Fiber_State) {
	sid := f.parent_scope_id
	if sid == 0 || sid >= vm.scope_len {
		return
	}
	sc := &vm.scopes[sid]
	if sc.is_race {
		if !sc.has_race_win &&
			(f.status == .Completed || f.status == .Failed || f.status == .Defected) {
			sc.has_race_win = true
			sc.race_winner = f.id
			cancel_scope_children_lifo(vm, sid, f.id)
		}
	} else if f.status == .Failed && !sc.has_failure && !sc.has_defect {
		sc.has_failure = true
		sc.fail_type = f.fail_type
		sc.fail_tag = f.fail_tag
		sc.fail_val = f.fail_val
		cancel_scope_children_lifo(vm, sid, f.id)
	} else if f.status == .Defected && !sc.has_failure && !sc.has_defect {
		sc.has_defect = true
		sc.defect_kind = f.defect_kind
		sc.defect_msg = f.defect_msg
		cancel_scope_children_lifo(vm, sid, f.id)
	} else if f.status == .Cancelled && sc.fail_fast_cancel {
		sc.has_cancelled_child = true
		cancel_scope_children_lifo(vm, sid, f.id)
	}
	sc = &vm.scopes[sid]
	if sc.timeout_waiter != INVALID_FIBER && !sc.timed_out && f.status != .Cancelled {
		if sc.timeout_timer < vm.timer_len {
			vm.timers[sc.timeout_timer].active = false
		}
	}
	if all_scope_children_terminal(vm, sid) {
		if sc.scope_waiter != INVALID_FIBER {
			w := sc.scope_waiter
			sc.scope_waiter = INVALID_FIBER
			vm.fibers[u32(w)].wait_kind = .None
			_ = ready_enqueue(vm, w)
		}
		if sc.race_waiter != INVALID_FIBER {
			w := sc.race_waiter
			sc.race_waiter = INVALID_FIBER
			vm.fibers[u32(w)].wait_kind = .None
			_ = ready_enqueue(vm, w)
		}
		if sc.timeout_waiter != INVALID_FIBER {
			w := sc.timeout_waiter
			sc.timeout_waiter = INVALID_FIBER
			vm.fibers[u32(w)].wait_kind = .None
			_ = ready_enqueue(vm, w)
		}
	}
}

@(private = "file")
deliver_join_outcome :: proc(vm: ^T0_VM, wf: ^Fiber_State, tf: ^Fiber_State) {
	switch tf.status {
	case .Completed:
		_ = fiber_push_val(vm, wf, tf.result_val)
	case .Cancelled:
		wf.unwind = Unwind_State{kind = .Cancel}
	case .Failed:
		wf.unwind = Unwind_State{
			kind      = .Fail,
			err_type  = tf.fail_type,
			error_tag = tf.fail_tag,
			val       = tf.fail_val,
		}
	case .Defected:
		vm_trap_defect(wf, tf.defect_kind, tf.defect_msg)
	case .Ready, .Running, .Suspended:
		unreachable()
	}
}

@(private = "file")
finish_fiber :: proc(vm: ^T0_VM, fid: Fiber_Id) {
	f := vm.fibers[u32(fid)]
	if f.unwind.kind == .None {
		f.status = .Completed
		f.result_val = fiber_pop_val(f) if f.val_len > 0 else val_unit()
	} else if f.unwind.kind == .Fail {
		f.status = .Failed
		f.fail_type = f.unwind.err_type
		f.fail_tag = f.unwind.error_tag
		f.fail_val = f.unwind.val
	} else if f.unwind.kind == .Cancel {
		f.status = .Cancelled
	} else if f.unwind.kind == .Defect {
		f.status = .Defected
		f.defect_kind = f.unwind.defect_kind
		f.defect_msg = f.unwind.defect_msg
	} else {
		f.status = .Completed
		f.result_val = val_unit()
	}
	for i := u32(0); i < f.join_len; i += 1 {
		wid := f.join_waiters[i]
		wf := vm.fibers[u32(wid)]
		if wf.status == .Suspended && wf.wait_kind == .Join_Fiber {
			wf.wait_kind = .None
			deliver_join_outcome(vm, wf, f)
			wf.resumed_from_async = true
			_ = ready_enqueue(vm, wid)
		}
	}
	f.join_len = 0
	notify_scope_on_child_done(vm, f)
}

@(private = "file")
advance_virtual_clock :: proc(vm: ^T0_VM) -> bool {
	found := false
	earliest: i64 = 0
	for i := u32(0); i < vm.timer_len; i += 1 {
		t := vm.timers[i]
		if !t.active {
			continue
		}
		if !found || t.deadline_ns < earliest {
			earliest = t.deadline_ns
			found = true
		}
	}
	if !found {
		return false
	}
	if earliest > vm.clock_ns {
		vm.clock_ns = earliest
	}
	for i := u32(0); i < vm.timer_len; i += 1 {
		if !vm.timers[i].active || vm.timers[i].deadline_ns > vm.clock_ns {
			continue
		}
		vm.timers[i].active = false
		t := vm.timers[i]
		if t.is_timeout {
			sc := &vm.scopes[t.target_scope]
			if !sc.timed_out {
				sc.timed_out = true
				cancel_scope_children_lifo(vm, t.target_scope, INVALID_FIBER)
				if all_scope_children_terminal(vm, t.target_scope) &&
					sc.timeout_waiter != INVALID_FIBER {
					w := sc.timeout_waiter
					sc.timeout_waiter = INVALID_FIBER
					vm.fibers[u32(w)].wait_kind = .None
					_ = ready_enqueue(vm, w)
				}
			}
		} else {
			tf := vm.fibers[u32(t.target_fiber)]
			if tf.status == .Suspended && tf.wait_kind == .Timer {
				tf.wait_kind = .None
				_ = fiber_push_val(vm, tf, val_unit())
				tf.resumed_from_async = true
				_ = ready_enqueue(vm, t.target_fiber)
			}
		}
	}
	return true
}

@(private = "package")
vm_run_scheduler :: proc(vm: ^T0_VM, root_fid: Fiber_Id) -> T0_Result {
	for {
		rf := vm.fibers[u32(root_fid)]
		if is_fiber_terminal(rf.status) {
			return make_result_from_fiber(vm, rf)
		}
		if rf.status == .Running {
			vm.cur_fiber = root_fid
			for step_fiber_once(vm, vm.fibers[u32(root_fid)]) {}
			rf = vm.fibers[u32(root_fid)]
			if rf.unwind.kind == .Fuel_Exhausted || rf.unwind.kind == .Stack_Overflow {
				return make_result_from_fiber(vm, rf)
			}
			if rf.status == .Running {
				finish_fiber(vm, root_fid)
			}
			continue
		}
		next_fid, has_ready := ready_dequeue(vm)
		if !has_ready {
			if !advance_virtual_clock(vm) {
				rf = vm.fibers[u32(root_fid)]
				vm_trap_defect(rf, .Unreachable, "async scheduler deadlock")
				return make_result_from_fiber(vm, rf)
			}
			continue
		}
		vm.cur_fiber = next_fid
		vm.fibers[u32(next_fid)].status = .Running
		for step_fiber_once(vm, vm.fibers[u32(next_fid)]) {}
		cf := vm.fibers[u32(next_fid)]
		if cf.unwind.kind == .Fuel_Exhausted || cf.unwind.kind == .Stack_Overflow {
			vm.fibers[u32(root_fid)].unwind = cf.unwind
			return make_result_from_fiber(vm, vm.fibers[u32(root_fid)])
		}
		if cf.status == .Running {
			finish_fiber(vm, next_fid)
		}
	}
}

@(private = "file")
chan_buf_push :: proc(vm: ^T0_VM, ch: ^Chan_Obj, v: Val) -> bool {
	if int(ch.buf_len) >= len(ch.buf) {
		new_cap := max(u32(8), u32(len(ch.buf)) * 2)
		grown, ok := t0_alloc_slice(vm.eval_alloc, Val, new_cap)
		if !ok {
			return false
		}
		old_cap := u32(len(ch.buf))
		for i := u32(0); i < ch.buf_len; i += 1 {
			grown[i] = ch.buf[(ch.buf_head + i) % old_cap]
		}
		ch.buf = grown
		ch.buf_head = 0
	}
	idx := (ch.buf_head + ch.buf_len) % u32(len(ch.buf))
	ch.buf[idx] = v
	ch.buf_len += 1
	return true
}

@(private = "file")
chan_pending_push :: proc(
	vm: ^T0_VM,
	ch: ^Chan_Obj,
	payload: Val,
) -> (u32, bool) {
	if int(ch.pending_len) >= len(ch.pending) {
		new_cap := max(u32(8), u32(len(ch.pending)) * 2)
		grown, ok := t0_grow_slice(vm.eval_alloc, ch.pending, new_cap)
		if !ok {
			return 0, false
		}
		ch.pending = grown
	}
	ch.next_delivery_id += 1
	idx := ch.pending_len
	ch.pending[idx] = Pending_Delivery{
		id    = ch.next_delivery_id,
		val   = payload,
		state = 0,
		owner = INVALID_FIBER,
	}
	ch.pending_len += 1
	return idx, true
}

@(private = "file")
chan_pending_remove_at :: proc(ch: ^Chan_Obj, idx: u32) {
	for j := idx + 1; j < ch.pending_len; j += 1 {
		ch.pending[j - 1] = ch.pending[j]
	}
	ch.pending_len -= 1
}

@(private = "file")
chan_peek_live_waiter :: proc(vm: ^T0_VM, buf: []Fiber_Id, count: ^u32) -> (Fiber_Id, bool) {
	for count^ > 0 {
		fid := buf[0]
		f := vm.fibers[u32(fid)]
		if !is_fiber_or_scope_cancelled(vm, f) && !is_fiber_terminal(f.status) {
			return fid, true
		}
		remove_fiber_id(buf, count, fid)
	}
	return INVALID_FIBER, false
}

@(private = "file")
chan_assign_delivery :: proc(vm: ^T0_VM, cid: Chan_Id, d_idx: u32) -> (bool, bool) {
	ch := &vm.chans[u32(cid)]
	rid, has_r := chan_peek_live_waiter(vm, ch.recv_waiters, &ch.recv_len)
	if !has_r {
		return false, true
	}
	remove_fiber_id(ch.recv_waiters, &ch.recv_len, rid)
	rf := vm.fibers[u32(rid)]
	d := &ch.pending[d_idx]
	if d.state == 2 {
		ch.rb_count -= 1
	}
	d.state = 0
	d.owner = rid
	rf.wait_kind = .None
	rf.has_handoff = true
	rf.handoff_chan = cid
	rf.handoff_id = d.id
	rf.handoff_val = d.val
	if rf.frame_len > 0 && rf.frames[rf.frame_len - 1].kind == .Loop_For_Each {
		rf.wait_payload = d.val
		rf.has_wait_payload = true
		rf.handoff_for_each = true
	} else {
		rf.handoff_for_each = false
		ov, ok := val_option_some(vm.eval_alloc, d.val)
		if !ok {
			rf.has_handoff = false
			d.state = 2
			d.owner = INVALID_FIBER
			ch.rb_count += 1
			return false, false
		}
		_ = fiber_push_val(vm, rf, ov)
	}
	rf.resumed_from_async = true
	_ = ready_enqueue(vm, rid)
	return true, true
}

@(private = "file")
chan_flush :: proc(vm: ^T0_VM, cid: Chan_Id) {
	ch := &vm.chans[u32(cid)]
	if ch.pending_len > 0 && ch.pending[0].state == 2 {
		_, _ = chan_assign_delivery(vm, cid, 0)
	}
	for !ch.closed && ch.send_len > 0 && (ch.unbounded || ch.buf_len + ch.pending_len < ch.capacity) {
		sid, has_s := chan_peek_live_waiter(vm, ch.send_waiters, &ch.send_len)
		if !has_s {
			break
		}
		remove_fiber_id(ch.send_waiters, &ch.send_len, sid)
		sf := vm.fibers[u32(sid)]
		sf.wait_kind = .None
		_ = chan_buf_push(vm, ch, sf.wait_payload)
		_ = fiber_push_val(vm, sf, val_unit())
		sf.resumed_from_async = true
		_ = ready_enqueue(vm, sid)
	}
	for ch.pending_len == 0 && ch.buf_len > 0 && ch.recv_len > 0 {
		if _, has_r := chan_peek_live_waiter(vm, ch.recv_waiters, &ch.recv_len); !has_r {
			break
		}
		item := chan_buf_pop(ch)
		d_idx, p_ok := chan_pending_push(vm, ch, item)
		if !p_ok {
			break
		}
		_, _ = chan_assign_delivery(vm, cid, d_idx)
	}
	for !ch.closed && ch.pending_len == 0 && ch.buf_len == 0 && ch.send_len > 0 && ch.recv_len > 0 {
		if _, has_r := chan_peek_live_waiter(vm, ch.recv_waiters, &ch.recv_len); !has_r {
			break
		}
		sid, has_s := chan_peek_live_waiter(vm, ch.send_waiters, &ch.send_len)
		if !has_s {
			break
		}
		remove_fiber_id(ch.send_waiters, &ch.send_len, sid)
		sf := vm.fibers[u32(sid)]
		sf.wait_kind = .None
		d_idx, p_ok := chan_pending_push(vm, ch, sf.wait_payload)
		if p_ok {
			_, _ = chan_assign_delivery(vm, cid, d_idx)
		}
		_ = fiber_push_val(vm, sf, val_unit())
		sf.resumed_from_async = true
		_ = ready_enqueue(vm, sid)
	}
	if ch.closed && ch.pending_len == 0 && ch.buf_len == 0 {
		for i := u32(0); i < ch.recv_len; i += 1 {
			rid := ch.recv_waiters[i]
			rf := vm.fibers[u32(rid)]
			rf.wait_kind = .None
			if !(rf.frame_len > 0 && rf.frames[rf.frame_len - 1].kind == .Loop_For_Each) {
				_ = fiber_push_val(vm, rf, val_option_none())
			}
			rf.resumed_from_async = true
			_ = ready_enqueue(vm, rid)
		}
		ch.recv_len = 0
	}
}

@(private = "package")
commit_chan_handoff :: proc(vm: ^T0_VM, f: ^Fiber_State) {
	if !f.has_handoff {
		return
	}
	cid := f.handoff_chan
	did := f.handoff_id
	f.has_handoff = false
	f.handoff_chan = INVALID_CHAN
	f.handoff_id = 0
	f.handoff_val = val_unit()
	f.handoff_for_each = false
	if u32(cid) == 0 || u32(cid) >= vm.chan_len {
		return
	}
	ch := &vm.chans[u32(cid)]
	for i := u32(0); i < ch.pending_len; i += 1 {
		if ch.pending[i].id == did {
			chan_pending_remove_at(ch, i)
			break
		}
	}
	chan_flush(vm, cid)
}

@(private = "package")
rollback_chan_handoff :: proc(vm: ^T0_VM, f: ^Fiber_State) {
	if !f.has_handoff {
		return
	}
	cid := f.handoff_chan
	did := f.handoff_id
	is_for_each := f.handoff_for_each
	f.has_handoff = false
	f.handoff_chan = INVALID_CHAN
	f.handoff_id = 0
	f.handoff_val = val_unit()
	f.handoff_for_each = false
	if is_for_each {
		f.has_wait_payload = false
		f.wait_payload = val_unit()
	} else if f.val_len > 0 {
		f.val_len -= 1
	}
	if u32(cid) == 0 || u32(cid) >= vm.chan_len {
		return
	}
	ch := &vm.chans[u32(cid)]
	for i := u32(0); i < ch.pending_len; i += 1 {
		if ch.pending[i].id == did {
			if ch.pending[i].state == 0 {
				ch.pending[i].state = 2
				ch.pending[i].owner = INVALID_FIBER
				ch.rb_count += 1
			}
			break
		}
	}
	chan_flush(vm, cid)
}

@(private = "file")
chan_buf_pop :: proc(ch: ^Chan_Obj) -> Val {
	assert(ch.buf_len > 0)
	v := ch.buf[ch.buf_head]
	ch.buf_head = (ch.buf_head + 1) % u32(len(ch.buf))
	ch.buf_len -= 1
	return v
}

@(private = "file")
alloc_chan :: proc(vm: ^T0_VM, f: ^Fiber_State, unbounded: bool, cap_val: u32) -> (Chan_Id, bool) {
	if vm.chan_len >= MAX_T0_CHANS {
		vm_trap_defect(f, .Capacity_Exceeded, "max channels exceeded")
		return INVALID_CHAN, false
	}
	if vm.chan_len == 0 {
		vm.chan_len = 1
	}
	if int(vm.chan_len) >= len(vm.chans) {
		new_cap := min(MAX_T0_CHANS, max(u32(8), u32(len(vm.chans)) * 2))
		grown, ok := t0_grow_slice(vm.eval_alloc, vm.chans, new_cap)
		if !ok {
			vm_fail_oom(f)
			return INVALID_CHAN, false
		}
		vm.chans = grown
	}
	cid := Chan_Id(vm.chan_len)
	vm.chans[vm.chan_len] = Chan_Obj{id = cid, unbounded = unbounded, capacity = cap_val}
	vm.chan_len += 1
	return cid, true
}

@(private = "file")
alloc_sem :: proc(vm: ^T0_VM, f: ^Fiber_State, permits: i64) -> (Sem_Id, bool) {
	if vm.sem_len >= MAX_T0_SEMS {
		vm_trap_defect(f, .Capacity_Exceeded, "max semaphores exceeded")
		return INVALID_SEM, false
	}
	if vm.sem_len == 0 {
		vm.sem_len = 1
	}
	if int(vm.sem_len) >= len(vm.sems) {
		new_cap := min(MAX_T0_SEMS, max(u32(8), u32(len(vm.sems)) * 2))
		grown, ok := t0_grow_slice(vm.eval_alloc, vm.sems, new_cap)
		if !ok {
			vm_fail_oom(f)
			return INVALID_SEM, false
		}
		vm.sems = grown
	}
	sid := Sem_Id(vm.sem_len)
	vm.sems[vm.sem_len] = Sem_Obj{id = sid, permits = permits if permits > 0 else 0}
	vm.sem_len += 1
	return sid, true
}

@(private = "file")
sem_release_one :: proc(vm: ^T0_VM, sem_id: Sem_Id) {
	if sem_id == INVALID_SEM || u32(sem_id) >= vm.sem_len {
		return
	}
	sm := &vm.sems[u32(sem_id)]
	for sm.waiter_len > 0 {
		wid := sm.waiters[0]
		remove_fiber_id(sm.waiters, &sm.waiter_len, wid)
		wf := vm.fibers[u32(wid)]
		if is_fiber_or_scope_cancelled(vm, wf) || is_fiber_terminal(wf.status) {
			continue
		}
		wf.wait_kind = .None
		if wf.frame_len > 0 && wf.frames[wf.frame_len - 1].kind == .Async_Comb {
			ast := wf.frames[wf.frame_len - 1].async_st
			if ast != nil && ast.kind == .Sem_Hold {
				ast.sem_acquired = true
			}
		}
		wf.resumed_from_async = true
		_ = ready_enqueue(vm, wid)
		return
	}
	sm.permits += 1
}

@(private = "file")
eval_chan_send :: proc(vm: ^T0_VM, f: ^Fiber_State, vb: u32, cid: Chan_Id, payload: Val) {
	if is_fiber_or_scope_cancelled(vm, f) {
		f.val_len = vb
		f.frame_len -= 1
		f.unwind = Unwind_State{kind = .Cancel}
		return
	}
	ch := &vm.chans[u32(cid)]
	if ch.closed {
		finish_eval_node(vm, f, vb, val_unit())
		return
	}
	_, has_queued_sender := chan_peek_live_waiter(vm, ch.send_waiters, &ch.send_len)
	if !has_queued_sender && ch.buf_len == 0 && ch.pending_len == 0 {
		if _, has_r := chan_peek_live_waiter(vm, ch.recv_waiters, &ch.recv_len); has_r {
			d_idx, p_ok := chan_pending_push(vm, ch, payload)
			if !p_ok {
				vm_fail_oom(f)
				return
			}
			_, ok := chan_assign_delivery(vm, cid, d_idx)
			if !ok {
				vm_fail_oom(f)
				return
			}
			finish_eval_node(vm, f, vb, val_unit())
			return
		}
	}
	if !has_queued_sender && (ch.unbounded || ch.buf_len + ch.pending_len < ch.capacity) {
		if !chan_buf_push(vm, ch, payload) {
			vm_fail_oom(f)
			return
		}
		finish_eval_node(vm, f, vb, val_unit())
		return
	}
	f.val_len = vb
	f.frame_len -= 1
	f.wait_kind = .Chan_Send
	f.wait_target = u32(cid)
	f.wait_payload = payload
	f.status = .Suspended
	_ = append_fiber_id(vm, &ch.send_waiters, &ch.send_len, f.id)
}

@(private = "file")
chan_try_take_ready :: proc(vm: ^T0_VM, cid: Chan_Id) -> (Val, bool, bool) {
	ch := &vm.chans[u32(cid)]
	if ch.pending_len > 0 {
		if ch.pending[0].state == 2 {
			item := ch.pending[0].val
			ch.rb_count -= 1
			chan_pending_remove_at(ch, 0)
			chan_flush(vm, cid)
			return item, true, false
		}
		return val_unit(), false, false
	}
	if ch.buf_len > 0 {
		item := chan_buf_pop(ch)
		chan_flush(vm, cid)
		return item, true, false
	}
	if !ch.closed {
		if sid, has_s := chan_peek_live_waiter(vm, ch.send_waiters, &ch.send_len); has_s {
			remove_fiber_id(ch.send_waiters, &ch.send_len, sid)
			sf := vm.fibers[u32(sid)]
			sf.wait_kind = .None
			item := sf.wait_payload
			_ = fiber_push_val(vm, sf, val_unit())
			sf.resumed_from_async = true
			_ = ready_enqueue(vm, sid)
			return item, true, false
		}
	}
	if ch.closed {
		return val_unit(), false, true
	}
	return val_unit(), false, false
}

@(private = "file")
eval_chan_recv :: proc(vm: ^T0_VM, f: ^Fiber_State, vb: u32, cid: Chan_Id) {
	if is_fiber_or_scope_cancelled(vm, f) {
		f.val_len = vb
		f.frame_len -= 1
		f.unwind = Unwind_State{kind = .Cancel}
		return
	}
	ch := &vm.chans[u32(cid)]
	item, got, is_eof := chan_try_take_ready(vm, cid)
	if got {
		ov, ok := val_option_some(vm.eval_alloc, item)
		if !ok {
			vm_fail_oom(f)
			return
		}
		finish_eval_node(vm, f, vb, ov)
		return
	}
	if is_eof {
		finish_eval_node(vm, f, vb, val_option_none())
		return
	}
	f.val_len = vb
	f.frame_len -= 1
	f.wait_kind = .Chan_Recv
	f.wait_target = u32(cid)
	f.status = .Suspended
	_ = append_fiber_id(vm, &ch.recv_waiters, &ch.recv_len, f.id)
}

@(private = "package")
chan_try_recv_for_each :: proc(vm: ^T0_VM, f: ^Fiber_State, cid: Chan_Id) -> (Val, bool, bool) {
	if is_fiber_or_scope_cancelled(vm, f) {
		f.unwind = Unwind_State{kind = .Cancel}
		return val_unit(), false, false
	}
	if u32(cid) == 0 || u32(cid) >= vm.chan_len {
		vm_trap_defect(f, .Unreachable, "invalid channel handle")
		return val_unit(), false, false
	}
	ch := &vm.chans[u32(cid)]
	if f.has_wait_payload {
		v := f.wait_payload
		f.wait_payload = val_unit()
		f.has_wait_payload = false
		return v, true, false
	}
	item, got, is_eof := chan_try_take_ready(vm, cid)
	if got {
		return item, true, false
	}
	if is_eof {
		return val_unit(), false, false
	}
	f.wait_kind = .Chan_Recv
	f.wait_target = u32(cid)
	f.status = .Suspended
	_ = append_fiber_id(vm, &ch.recv_waiters, &ch.recv_len, f.id)
	return val_unit(), false, true
}

@(private = "file")
eval_chan_close :: proc(vm: ^T0_VM, f: ^Fiber_State, vb: u32, cid: Chan_Id) {
	ch := &vm.chans[u32(cid)]
	ch.closed = true
	for i := u32(0); i < ch.send_len; i += 1 {
		sid := ch.send_waiters[i]
		sf := vm.fibers[u32(sid)]
		sf.wait_kind = .None
		_ = fiber_push_val(vm, sf, val_unit())
		sf.resumed_from_async = true
		_ = ready_enqueue(vm, sid)
	}
	ch.send_len = 0
	chan_flush(vm, cid)
	finish_eval_node(vm, f, vb, val_unit())
}

@(private = "file")
make_fiber_status_val :: proc(vm: ^T0_VM, node_id: base.Core_Id, st: Fiber_Status) -> (Val, bool) {
	tag: u32 = 0
	switch st {
	case .Ready, .Running, .Suspended:
		tag = 0
	case .Completed:
		tag = 1
	case .Cancelled:
		tag = 2
	case .Failed, .Defected:
		tag = 3
	}
	ty_id := vm.mod.types[u32(node_id)]
	if vm.mod.types_table[u32(ty_id)].kind == .Variant {
		return val_make_variant(vm.eval_alloc, ty_id, tag, nil)
	}
	return val_int(i64(tag)), true
}

@(private = "file")
init_async_comb_timed :: proc(
	f: ^Fiber_State,
	kind: core_ir.Async_Prim_Kind,
	args: []Val,
	st: ^Async_Comb_State,
) -> bool {
	if kind == .Timeout {
		if len(args) < 2 {
			vm_trap_defect(f, .Unreachable, "async timeout missing arguments")
			return false
		}
		st.timeout_dur = args[0].data.int_val
		st.retry_thunk = args[1]
		return true
	}
	if kind == .Retry {
		if len(args) < 2 {
			vm_trap_defect(f, .Unreachable, "async retry missing arguments")
			return false
		}
		att := args[0].data.int_val
		st.attempts_left = att if att > 0 else 1
		if len(args) >= 3 {
			st.retry_delay = args[1].data.int_val
			st.retry_thunk = args[2]
		} else {
			st.retry_thunk = args[1]
		}
		return true
	}
	if len(args) < 2 || args[0].kind != .Semaphore {
		vm_trap_defect(f, .Unreachable, "invalid semaphore hold arguments")
		return false
	}
	st.sem_id = args[0].data.sem_id
	st.retry_thunk = args[1]
	return true
}

@(private = "file")
init_async_combinator_state :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	nid: base.Core_Id,
	kind: core_ir.Async_Prim_Kind,
	args: []Val,
	st: ^Async_Comb_State,
) -> bool {
	switch kind {
	case .Scope:
		if len(args) < 1 {
			vm_trap_defect(f, .Unreachable, "async scope missing thunk")
			return false
		}
		st.retry_thunk = args[0]
	case .All_List, .Race:
		if len(args) < 1 {
			vm_trap_defect(f, .Unreachable, "async combinator missing list")
			return false
		}
		thunks, ok := as_list_elems(args[0])
		if !ok {
			vm_trap_defect(f, .Unreachable, "expected list of thunks")
			return false
		}
		st.thunks = thunks
	case .All_Record:
		if len(args) < 1 {
			vm_trap_defect(f, .Unreachable, "async allRecord missing record")
			return false
		}
		rec, ok := as_record_val(args[0])
		if !ok {
			vm_trap_defect(f, .Unreachable, "expected record of thunks")
			return false
		}
		st.field_names = rec.fields
		st.rec_type_id = vm.mod.types[u32(nid)]
	case .Parallel:
		if len(args) < 2 {
			vm_trap_defect(f, .Unreachable, "async parallel missing arguments")
			return false
		}
		thunks, ok := as_list_elems(args[0])
		if !ok {
			vm_trap_defect(f, .Unreachable, "expected list in async parallel")
			return false
		}
		st.thunks = thunks
		if len(args) >= 3 {
			st.timeout_dur = args[1].data.int_val
			st.par_fn = args[2]
		} else {
			st.timeout_dur = i64(max(1, len(st.thunks)))
			st.par_fn = args[1]
		}
	case .Timeout, .Retry, .Sem_Hold:
		return init_async_comb_timed(f, kind, args, st)
	case .Spawn, .Join, .Cancel, .Status, .Sleep, .Now, .Yield, .Sem_New, .Chan_New, .Chan_Bounded,
		.Chan_Send, .Chan_Recv, .Chan_Close, .Signal, .On_Cancel:
		unreachable()
	}
	return true
}

@(private = "file")
launch_async_combinator :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	frame: ^Eval_Frame,
	kind: core_ir.Async_Prim_Kind,
	args: []Val,
) {
	nid := frame.node_id
	vb := frame.val_base
	st, ok := t0_alloc_one(vm.eval_alloc, Async_Comb_State)
	if !ok {
		vm_fail_oom(f)
		return
	}
	st^ = Async_Comb_State{kind = kind, prev_scope_id = f.scope_id}
	if !init_async_combinator_state(vm, f, nid, kind, args, st) {
		return
	}
	if kind == .Race && len(st.thunks) == 0 {
		vm_trap_defect(f, .Panic, "Async.race on empty list")
		return
	}
	if is_fiber_or_scope_cancelled(vm, f) {
		f.val_len = vb
		f.frame_len -= 1
		f.unwind = Unwind_State{kind = .Cancel}
		return
	}
	f.val_len = vb
	f.frame_len -= 1
	_ = fiber_push_frame(vm, f, Eval_Frame{
		kind = .Async_Comb, node_id = nid, step = 0, val_base = vb, async_st = st,
	})
}

@(private = "file")
step_async_chan_sem_prim :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	vb: u32,
	kind: core_ir.Async_Prim_Kind,
	args: []Val,
) {
	switch kind {
	case .Sem_New:
		if len(args) < 1 {
			vm_trap_defect(f, .Unreachable, "sem new missing permits argument")
			return
		}
		if sid, ok := alloc_sem(vm, f, args[0].data.int_val); ok {
			finish_eval_node(vm, f, vb, val_semaphore(sid))
		}
	case .Chan_New:
		if cid, ok := alloc_chan(vm, f, true, 0); ok {
			finish_eval_node(vm, f, vb, val_channel(cid))
		}
	case .Chan_Bounded:
		if len(args) < 1 {
			vm_trap_defect(f, .Unreachable, "bounded channel missing capacity")
			return
		}
		cap_u, c_ok := base.i64_to_u32(args[0].data.int_val)
		if !c_ok {
			cap_u = 0
		}
		if cid, ok := alloc_chan(vm, f, false, cap_u); ok {
			finish_eval_node(vm, f, vb, val_channel(cid))
		}
	case .Chan_Send:
		if len(args) < 2 || args[0].kind != .Channel || u32(args[0].data.chan_id) == 0 ||
			u32(args[0].data.chan_id) >= vm.chan_len {
			vm_trap_defect(f, .Unreachable, "invalid channel send arguments")
			return
		}
		eval_chan_send(vm, f, vb, args[0].data.chan_id, args[1])
	case .Chan_Recv:
		if len(args) < 1 || args[0].kind != .Channel || u32(args[0].data.chan_id) == 0 ||
			u32(args[0].data.chan_id) >= vm.chan_len {
			vm_trap_defect(f, .Unreachable, "invalid channel recv arguments")
			return
		}
		eval_chan_recv(vm, f, vb, args[0].data.chan_id)
	case .Chan_Close:
		if len(args) < 1 || args[0].kind != .Channel || u32(args[0].data.chan_id) == 0 ||
			u32(args[0].data.chan_id) >= vm.chan_len {
			vm_trap_defect(f, .Unreachable, "invalid channel close arguments")
			return
		}
		eval_chan_close(vm, f, vb, args[0].data.chan_id)
	case .Scope, .Spawn, .Join, .Cancel, .Status, .All_List, .All_Record, .Race, .Timeout, .Retry,
		.Parallel, .Sleep, .Now, .Yield, .Sem_Hold, .Signal, .On_Cancel:
		unreachable()
	}
}

@(private = "file")
step_async_fiber_prim :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	frame: ^Eval_Frame,
	kind: core_ir.Async_Prim_Kind,
	args: []Val,
) {
	vb := frame.val_base
	if len(args) < 1 || args[0].kind != .Fiber {
		vm_trap_defect(f, .Unreachable, "invalid fiber handle")
		return
	}
	tid := args[0].data.fiber_id
	if kind == .Cancel {
		cancel_fiber(vm, tid)
		finish_eval_node(vm, f, vb, val_unit())
		return
	}
	if u32(tid) == 0 || u32(tid) >= vm.fiber_len {
		vm_trap_defect(f, .Unreachable, "invalid fiber handle")
		return
	}
	tf := vm.fibers[u32(tid)]
	if kind == .Status {
		sv, ok := make_fiber_status_val(vm, frame.node_id, tf.status)
		if !ok {
			vm_fail_oom(f)
			return
		}
		finish_eval_node(vm, f, vb, sv)
		return
	}
	if is_fiber_or_scope_cancelled(vm, f) {
		f.val_len = vb
		f.frame_len -= 1
		f.unwind = Unwind_State{kind = .Cancel}
		return
	}
	if is_fiber_terminal(tf.status) {
		f.val_len = vb
		f.frame_len -= 1
		deliver_join_outcome(vm, f, tf)
		return
	}
	f.val_len = vb
	f.frame_len -= 1
	f.wait_kind = .Join_Fiber
	f.wait_target = u32(tid)
	f.status = .Suspended
	_ = append_fiber_id(vm, &tf.join_waiters, &tf.join_len, f.id)
}

@(private = "file")
eval_async_signal_or_cancel :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	vb: u32,
	kind: core_ir.Async_Prim_Kind,
	args: []Val,
) {
	sid := f.scope_id
	if sid == 0 || sid >= vm.scope_len {
		finish_eval_node(vm, f, vb, val_unit())
		return
	}
	sc := &vm.scopes[sid]
	if kind == .Signal {
		if sc.signal_ref == INVALID_REF {
			if int(vm.ref_len) >= len(vm.refs) {
				ncap := min(MAX_T0_REFS, u32(len(vm.refs)) * 2)
				grown, ok := t0_grow_slice(vm.eval_alloc, vm.refs, ncap)
				if !ok {
					vm_fail_oom(f)
					return
				}
				vm.refs = grown
			}
			rid := Ref_Id(vm.ref_len)
			vm.refs[vm.ref_len] = val_bool(is_fiber_or_scope_cancelled(vm, f))
			vm.ref_len += 1
			sc.signal_ref = rid
		}
		finish_eval_node(vm, f, vb, val_ref(sc.signal_ref))
		return
	}
	if len(args) < 1 {
		vm_trap_defect(f, .Unreachable, "onCancel missing callback")
		return
	}
	idx := u32(0)
	gen := u32(0)
	if is_fiber_or_scope_cancelled(vm, f) {
		run_sync_cancel_hook(vm, sid, args[0])
		sid = 0
	} else {
		reg_ok: bool
		idx, gen, reg_ok = register_scope_cancel_hook(vm, f, sc, args[0])
		if !reg_ok {
			return
		}
	}
	caps, ok := t0_alloc_slice(vm.eval_alloc, Val, 3)
	if !ok {
		vm_fail_oom(f)
		return
	}
	caps[0] = val_int(i64(sid))
	caps[1] = val_int(i64(idx))
	caps[2] = val_int(i64(gen))
	unsub, cok := val_make_closure(vm.eval_alloc, base.INVALID_FUNC, caps)
	if !cok {
		vm_fail_oom(f)
		return
	}
	finish_eval_node(vm, f, vb, unsub)
}

@(private = "file")
register_scope_cancel_hook :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	sc: ^Async_Scope_Obj,
	cb: Val,
) -> (u32, u32, bool) {
	idx, gen: u32
	if sc.cancel_free_head > 0 {
		idx = sc.cancel_free_head - 1
		sc.cancel_free_head = sc.cancel_hooks[idx].next_free
		gen = sc.cancel_hooks[idx].gen
	} else {
		if int(sc.cancel_len) >= len(sc.cancel_hooks) {
			ncap := max(u32(4), u32(len(sc.cancel_hooks)) * 2)
			grown, ok := t0_grow_slice(vm.eval_alloc, sc.cancel_hooks, ncap)
			if !ok {
				vm_fail_oom(f)
				return 0, 0, false
			}
			sc.cancel_hooks = grown
		}
		idx = sc.cancel_len
		sc.cancel_len += 1
	}
	sc.cancel_hooks[idx] = Cancel_Hook_Entry{cb = cb, gen = gen, active = true}
	return idx, gen, true
}

@(private = "file")
step_async_leaf_prim :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	frame: ^Eval_Frame,
	kind: core_ir.Async_Prim_Kind,
	args: []Val,
) {
	vb := frame.val_base
	switch kind {
	case .Now:
		finish_eval_node(vm, f, vb, val_int(vm.clock_ns))
	case .Yield:
		f.val_len = vb
		f.frame_len -= 1
		if is_fiber_or_scope_cancelled(vm, f) {
			f.unwind = Unwind_State{kind = .Cancel}
			return
		}
		_ = fiber_push_val(vm, f, val_unit())
		f.resumed_from_async = true
		_ = ready_enqueue(vm, f.id)
	case .Sleep:
		if len(args) < 1 {
			vm_trap_defect(f, .Unreachable, "async sleep missing duration")
			return
		}
		if is_fiber_or_scope_cancelled(vm, f) {
			f.val_len = vb
			f.frame_len -= 1
			f.unwind = Unwind_State{kind = .Cancel}
			return
		}
		tidx, ok := register_timer(vm, args[0].data.int_val, false, f.id, 0)
		if !ok {
			vm_trap_defect(f, .Capacity_Exceeded, "max timers exceeded")
			return
		}
		f.val_len = vb
		f.frame_len -= 1
		f.wait_kind = .Timer
		f.wait_target = tidx
		f.status = .Suspended
	case .Spawn:
		if len(args) < 1 {
			vm_trap_defect(f, .Unreachable, "async spawn missing thunk")
			return
		}
		fid, ok := spawn_callable_fiber(vm, f.scope_id, args[0], nil)
		if !ok {
			vm_trap_defect(f, .Capacity_Exceeded, "failed to spawn fiber")
			return
		}
		finish_eval_node(vm, f, vb, val_fiber(fid))
	case .Join, .Cancel, .Status:
		step_async_fiber_prim(vm, f, frame, kind, args)
	case .Sem_New, .Chan_New, .Chan_Bounded, .Chan_Send, .Chan_Recv, .Chan_Close:
		step_async_chan_sem_prim(vm, f, vb, kind, args)
	case .Signal, .On_Cancel:
		eval_async_signal_or_cancel(vm, f, vb, kind, args)
	case .Scope, .All_List, .All_Record, .Race, .Timeout, .Retry, .Parallel, .Sem_Hold:
		unreachable()
	}
}

@(private = "package")
step_async_prim_node :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	d := vm.mod.data[u32(frame.node_id)]
	cnt := vm.mod.extra[d.a]
	if step_extra_children(vm, f, frame, d.a + 1, cnt) {
		return
	}
	vb := frame.val_base
	args := f.vals[vb : vb + cnt]
	kind := core_ir.Async_Prim_Kind(d.b)
	switch kind {
	case .Scope, .All_List, .All_Record, .Race, .Timeout, .Retry, .Parallel, .Sem_Hold:
		launch_async_combinator(vm, f, frame, kind, args)
	case .Spawn, .Join, .Cancel, .Status, .Sleep, .Now, .Yield, .Sem_New, .Chan_New, .Chan_Bounded,
		.Chan_Send, .Chan_Recv, .Chan_Close, .Signal, .On_Cancel:
		step_async_leaf_prim(vm, f, frame, kind, args)
	}
}

@(private = "file")
complete_scope_frame :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	st := frame.async_st
	sc := &vm.scopes[st.scope_id]
	f.scope_id = st.prev_scope_id
	vb := frame.val_base
	f.val_len = vb
	f.frame_len -= 1
	if st.body_unwind.kind == .Defect || st.body_unwind.kind == .Fail {
		f.unwind = st.body_unwind
		return
	}
	if sc.has_failure {
		f.unwind = Unwind_State{
			kind      = .Fail,
			err_type  = sc.fail_type,
			error_tag = sc.fail_tag,
			val       = sc.fail_val,
		}
		return
	}
	if sc.has_defect {
		vm_trap_defect(f, sc.defect_kind, sc.defect_msg)
		return
	}
	if st.body_unwind.kind != .None {
		f.unwind = st.body_unwind
		return
	}
	if f.cancelled || is_scope_cancelled(vm, st.prev_scope_id) {
		f.unwind = Unwind_State{kind = .Cancel}
		return
	}
	_ = fiber_push_val(vm, f, st.body_val)
}

@(private = "file")
step_async_scope_comb :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	st := frame.async_st
	if frame.step == 0 {
		sid, ok := alloc_async_scope(vm, f.scope_id, f.id)
		if !ok {
			vm_trap_defect(f, .Capacity_Exceeded, "max async scopes exceeded")
			return
		}
		st.scope_id = sid
		f.scope_id = sid
		frame.step = 1
		_ = vm_invoke_callable(vm, f, st.retry_thunk, nil, nil, false)
		return
	}
	if frame.step == 1 {
		st.body_val = fiber_pop_val(f)
		frame.step = 2
	}
	if !all_scope_children_terminal(vm, st.scope_id) {
		vm.scopes[st.scope_id].scope_waiter = f.id
		f.wait_kind = .Scope_Wait
		f.wait_target = st.scope_id
		f.status = .Suspended
		return
	}
	complete_scope_frame(vm, f, frame)
}

@(private = "file")
spawn_parallel_pool :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	st: ^Async_Comb_State,
	sid: u32,
	n: u32,
) -> bool {
	res, r_ok := t0_alloc_slice(vm.eval_alloc, Val, n)
	if !r_ok {
		vm_fail_oom(f)
		return false
	}
	st.results = res
	st.idx = 0
	st.done_count = 0
	lim_i64 := st.timeout_dur if st.timeout_dur > 0 else i64(1)
	lim := n if lim_i64 >= i64(n) else u32(lim_i64)
	for _ in 0 ..< lim {
		cid, c_ok := vm_spawn_raw_fiber(vm, sid)
		if !c_ok {
			vm_trap_defect(f, .Capacity_Exceeded, "failed to spawn parallel worker")
			return false
		}
		wst, w_ok := t0_alloc_one(vm.eval_alloc, Async_Comb_State)
		if !w_ok {
			vm_fail_oom(f)
			return false
		}
		wst^ = Async_Comb_State{kind = .Parallel, par_parent = st}
		wf := vm.fibers[u32(cid)]
		if !push_fiber_own_scope(vm, wf, sid) {
			vm_trap_defect(f, .Capacity_Exceeded, "failed to allocate worker scope")
			return false
		}
		_ = fiber_push_frame(vm, wf, Eval_Frame{kind = .Async_Comb, async_st = wst})
		_ = ready_enqueue(vm, cid)
	}
	return true
}

@(private = "file")
spawn_all_or_parallel_workers :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	st: ^Async_Comb_State,
) -> bool {
	sid, ok := alloc_async_scope(vm, f.scope_id, f.id)
	if !ok {
		vm_trap_defect(f, .Capacity_Exceeded, "max async scopes exceeded")
		return false
	}
	st.scope_id = sid
	vm.scopes[sid].fail_fast_cancel = true
	n := u32(len(st.field_names)) if st.kind == .All_Record else u32(len(st.thunks))
	if st.kind == .Parallel {
		return spawn_parallel_pool(vm, f, st, sid, n)
	}
	fids, f_ok := t0_alloc_slice(vm.eval_alloc, Fiber_Id, n)
	if !f_ok {
		vm_fail_oom(f)
		return false
	}
	st.fibers = fids
	for i := u32(0); i < n; i += 1 {
		th := st.field_names[i].val if st.kind == .All_Record else st.thunks[i]
		cid, c_ok := spawn_callable_fiber(vm, sid, th, nil)
		if !c_ok {
			vm_trap_defect(f, .Capacity_Exceeded, "failed to spawn fiber")
			return false
		}
		fids[i] = cid
	}
	return true
}

@(private = "file")
step_parallel_worker :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	st := frame.async_st
	pst := st.par_parent
	if frame.step == 1 {
		pst.results[st.slot_idx] = fiber_pop_val(f)
		pst.done_count += 1
		frame.step = 0
	}
	if is_fiber_or_scope_cancelled(vm, f) {
		f.val_len = frame.val_base
		f.frame_len -= 1
		f.unwind = Unwind_State{kind = .Cancel}
		return
	}
	if pst.idx >= u32(len(pst.thunks)) {
		finish_eval_node(vm, f, frame.val_base, val_unit())
		return
	}
	j := pst.idx
	pst.idx += 1
	st.slot_idx = j
	frame.step = 1
	arg := [1]Val{pst.thunks[j]}
	_ = vm_invoke_callable(vm, f, pst.par_fn, arg[:], nil, false)
}

@(private = "file")
complete_all_or_parallel_values :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	st := frame.async_st
	vb := frame.val_base
	if st.kind == .Parallel {
		if st.done_count < u32(len(st.thunks)) {
			st.body_unwind = Unwind_State{kind = .Cancel}
			complete_scope_frame(vm, f, frame)
			return
		}
		lv, l_ok := val_make_list(vm.eval_alloc, st.results)
		if !l_ok {
			vm_fail_oom(f)
			return
		}
		finish_eval_node(vm, f, vb, lv)
		return
	}
	n := u32(len(st.fibers))
	for i := u32(0); i < n; i += 1 {
		if vm.fibers[u32(st.fibers[i])].status != .Completed {
			st.body_unwind = Unwind_State{kind = .Cancel}
			complete_scope_frame(vm, f, frame)
			return
		}
	}
	if st.kind == .All_Record {
		fields, ok := t0_alloc_slice(vm.eval_alloc, Val_Record_Field, n)
		if !ok {
			vm_fail_oom(f)
			return
		}
		for i := u32(0); i < n; i += 1 {
			fields[i] = st.field_names[i]
			fields[i].val = vm.fibers[u32(st.fibers[i])].result_val
		}
		rv, r_ok := val_make_record(vm.eval_alloc, st.rec_type_id, fields)
		if !r_ok {
			vm_fail_oom(f)
			return
		}
		finish_eval_node(vm, f, vb, rv)
		return
	}
	elems, ok := t0_alloc_slice(vm.eval_alloc, Val, n)
	if !ok {
		vm_fail_oom(f)
		return
	}
	for i := u32(0); i < n; i += 1 {
		elems[i] = vm.fibers[u32(st.fibers[i])].result_val
	}
	lv, l_ok := val_make_list(vm.eval_alloc, elems)
	if !l_ok {
		vm_fail_oom(f)
		return
	}
	finish_eval_node(vm, f, vb, lv)
}

@(private = "file")
step_async_all_and_parallel :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	st := frame.async_st
	if st.kind == .Parallel && st.par_parent != nil {
		step_parallel_worker(vm, f, frame)
		return
	}
	if frame.step == 0 {
		if !spawn_all_or_parallel_workers(vm, f, st) {
			return
		}
		frame.step = 2
	}
	if !all_scope_children_terminal(vm, st.scope_id) {
		vm.scopes[st.scope_id].scope_waiter = f.id
		f.wait_kind = .Scope_Wait
		f.wait_target = st.scope_id
		f.status = .Suspended
		return
	}
	sc := &vm.scopes[st.scope_id]
	if sc.has_failure || sc.has_defect || st.body_unwind.kind != .None {
		complete_scope_frame(vm, f, frame)
		return
	}
	if sc.has_cancelled_child || f.cancelled || is_scope_cancelled(vm, st.prev_scope_id) {
		st.body_unwind = Unwind_State{kind = .Cancel}
		complete_scope_frame(vm, f, frame)
		return
	}
	complete_all_or_parallel_values(vm, f, frame)
}

@(private = "file")
step_async_race :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	st := frame.async_st
	vb := frame.val_base
	if frame.step == 0 {
		if len(st.thunks) == 0 {
			vm_trap_defect(f, .Panic, "Async.race on empty list")
			return
		}
		sid, ok := alloc_async_scope(vm, f.scope_id, f.id)
		if !ok {
			vm_trap_defect(f, .Capacity_Exceeded, "max async scopes exceeded")
			return
		}
		st.scope_id = sid
		vm.scopes[sid].is_race = true
		vm.scopes[sid].race_waiter = f.id
		for th in st.thunks {
			if _, c_ok := spawn_callable_fiber(vm, sid, th, nil); !c_ok {
				vm_trap_defect(f, .Capacity_Exceeded, "failed to spawn race fiber")
				return
			}
		}
		frame.step = 2
	}
	if !all_scope_children_terminal(vm, st.scope_id) {
		vm.scopes[st.scope_id].race_waiter = f.id
		f.wait_kind = .Race_Wait
		f.wait_target = st.scope_id
		f.status = .Suspended
		return
	}
	sc := &vm.scopes[st.scope_id]
	if st.body_unwind.kind != .None || f.cancelled ||
		is_scope_cancelled(vm, st.prev_scope_id) || !sc.has_race_win {
		if st.body_unwind.kind == .None {
			st.body_unwind = Unwind_State{kind = .Cancel}
		}
		complete_scope_frame(vm, f, frame)
		return
	}
	wf := vm.fibers[u32(sc.race_winner)]
	if wf.status == .Failed {
		f.val_len = vb
		f.frame_len -= 1
		f.unwind = Unwind_State{
			kind      = .Fail,
			err_type  = wf.fail_type,
			error_tag = wf.fail_tag,
			val       = wf.fail_val,
		}
		return
	}
	if wf.status == .Defected {
		f.val_len = vb
		f.frame_len -= 1
		vm_trap_defect(f, wf.defect_kind, wf.defect_msg)
		return
	}
	finish_eval_node(vm, f, vb, wf.result_val)
}

@(private = "file")
step_async_timeout :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	st := frame.async_st
	vb := frame.val_base
	if frame.step == 0 {
		sid, ok := alloc_async_scope(vm, f.scope_id, f.id)
		if !ok {
			vm_trap_defect(f, .Capacity_Exceeded, "max async scopes exceeded")
			return
		}
		st.scope_id = sid
		tidx, t_ok := register_timer(vm, st.timeout_dur, true, f.id, sid)
		if !t_ok {
			vm_trap_defect(f, .Capacity_Exceeded, "max timers exceeded")
			return
		}
		vm.scopes[sid].timeout_timer = tidx
		vm.scopes[sid].timeout_waiter = f.id
		cid, c_ok := spawn_callable_fiber(vm, sid, st.retry_thunk, nil)
		if !c_ok {
			vm_trap_defect(f, .Capacity_Exceeded, "failed to spawn timeout fiber")
			return
		}
		st.timeout_fiber = cid
		frame.step = 2
	}
	if !all_scope_children_terminal(vm, st.scope_id) {
		vm.scopes[st.scope_id].timeout_waiter = f.id
		f.wait_kind = .Timeout_Wait
		f.wait_target = st.scope_id
		f.status = .Suspended
		return
	}
	sc := &vm.scopes[st.scope_id]
	if sc.has_failure || sc.has_defect {
		complete_scope_frame(vm, f, frame)
		return
	}
	if st.body_unwind.kind != .None || f.cancelled || is_scope_cancelled(vm, st.prev_scope_id) {
		if st.body_unwind.kind == .None {
			st.body_unwind = Unwind_State{kind = .Cancel}
		}
		complete_scope_frame(vm, f, frame)
		return
	}
	tf := vm.fibers[u32(st.timeout_fiber)]
	if sc.timed_out && tf.status == .Cancelled {
		finish_eval_node(vm, f, vb, val_option_none())
		return
	}
	if tf.status != .Completed {
		f.val_len = vb
		f.frame_len -= 1
		f.unwind = Unwind_State{kind = .Cancel}
		return
	}
	ov, o_ok := val_option_some(vm.eval_alloc, tf.result_val)
	if !o_ok {
		vm_fail_oom(f)
		return
	}
	finish_eval_node(vm, f, vb, ov)
}

@(private = "file")
step_async_race_timeout :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	if frame.async_st.kind == .Race {
		step_async_race(vm, f, frame)
	} else {
		step_async_timeout(vm, f, frame)
	}
}

@(private = "file")
invoke_sem_hold_body :: proc(vm: ^T0_VM, f: ^Fiber_State, st: ^Async_Comb_State) {
	if st.idx == 1 {
		arg := [1]Val{st.body_val}
		_ = vm_invoke_callable(vm, f, st.retry_thunk, arg[:], nil, false)
	} else {
		_ = vm_invoke_callable(vm, f, st.retry_thunk, nil, nil, false)
	}
}

@(private = "file")
step_async_retry_sem_hold :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	st := frame.async_st
	vb := frame.val_base
	if st.kind == .Retry {
		if frame.step == 0 {
			frame.step = 1
			_ = vm_invoke_callable(vm, f, st.retry_thunk, nil, nil, false)
			return
		}
		if frame.step == 2 {
			_ = fiber_pop_val(f)
			frame.step = 1
			_ = vm_invoke_callable(vm, f, st.retry_thunk, nil, nil, false)
			return
		}
		rv := fiber_pop_val(f)
		if is_fiber_or_scope_cancelled(vm, f) {
			f.val_len = vb
			f.frame_len -= 1
			f.unwind = Unwind_State{kind = .Cancel}
			return
		}
		finish_eval_node(vm, f, vb, rv)
		return
	}
	if frame.step == 0 {
		if u32(st.sem_id) == 0 || u32(st.sem_id) >= vm.sem_len {
			vm_trap_defect(f, .Unreachable, "invalid semaphore handle")
			return
		}
		sm := &vm.sems[u32(st.sem_id)]
		if sm.permits > 0 {
			sm.permits -= 1
			st.sem_acquired = true
			frame.step = 1
			invoke_sem_hold_body(vm, f, st)
			return
		}
		f.wait_kind = .Sem_Acquire
		f.wait_target = u32(st.sem_id)
		f.status = .Suspended
		_ = append_fiber_id(vm, &sm.waiters, &sm.waiter_len, f.id)
		frame.step = 3
		return
	}
	if frame.step == 3 {
		st.sem_acquired = true
		frame.step = 1
		invoke_sem_hold_body(vm, f, st)
		return
	}
	rv := fiber_pop_val(f)
	if st.sem_acquired {
		st.sem_acquired = false
		sem_release_one(vm, st.sem_id)
	}
	if is_fiber_or_scope_cancelled(vm, f) {
		f.val_len = vb
		f.frame_len -= 1
		f.unwind = Unwind_State{kind = .Cancel}
		return
	}
	finish_eval_node(vm, f, vb, rv)
}

@(private = "file")
propagate_fiber_scope_err_to_parent :: proc(vm: ^T0_VM, f: ^Fiber_State, st: ^Async_Comb_State) {
	if !st.is_fiber_scope || (st.body_unwind.kind != .Fail && st.body_unwind.kind != .Defect) {
		return
	}
	psid := st.prev_scope_id
	if psid == 0 || psid >= vm.scope_len {
		return
	}
	psc := &vm.scopes[psid]
	if psc.is_race || psc.has_failure || psc.has_defect {
		return
	}
	if st.body_unwind.kind == .Fail {
		psc.has_failure = true
		psc.fail_type = st.body_unwind.err_type
		psc.fail_tag = st.body_unwind.error_tag
		psc.fail_val = st.body_unwind.val
	} else {
		psc.has_defect = true
		psc.defect_kind = st.body_unwind.defect_kind
		psc.defect_msg = st.body_unwind.defect_msg
	}
	cancel_scope_children_lifo(vm, psid, f.id)
}

@(private = "package")
step_async_comb :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	switch frame.async_st.kind {
	case .Scope:
		step_async_scope_comb(vm, f, frame)
	case .All_List, .All_Record, .Parallel:
		step_async_all_and_parallel(vm, f, frame)
	case .Race, .Timeout:
		step_async_race_timeout(vm, f, frame)
	case .Retry, .Sem_Hold:
		step_async_retry_sem_hold(vm, f, frame)
	case .Spawn, .Join, .Cancel, .Status, .Sleep, .Now, .Yield, .Sem_New, .Chan_New, .Chan_Bounded,
		.Chan_Send, .Chan_Recv, .Chan_Close, .Signal, .On_Cancel:
		unreachable()
	}
}

@(private = "package")
handle_unwind_async_comb :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) -> bool {
	st := frame.async_st
	vb := frame.val_base
	if st.kind == .Sem_Hold {
		if st.sem_acquired {
			st.sem_acquired = false
			sem_release_one(vm, st.sem_id)
		}
		f.val_len = vb
		f.frame_len -= 1
		return true
	}
	if st.kind == .Retry && frame.step == 1 && f.unwind.kind == .Fail && st.attempts_left > 1 &&
		!is_fiber_or_scope_cancelled(vm, f) {
		st.attempts_left -= 1
		f.unwind = {}
		f.val_len = vb
		if st.retry_delay > 0 {
			tidx, ok := register_timer(vm, st.retry_delay, false, f.id, 0)
			if !ok {
				vm_trap_defect(f, .Capacity_Exceeded, "max timers exceeded")
				return false
			}
			frame.step = 2
			f.wait_kind = .Timer
			f.wait_target = tidx
			f.status = .Suspended
			return false
		}
		frame.step = 0
		return true
	}
	if (st.kind == .Scope || st.kind == .All_List || st.kind == .All_Record ||
		st.kind == .Race || st.kind == .Timeout || st.kind == .Parallel) && st.scope_id != 0 {
		sc := &vm.scopes[st.scope_id]
		if st.kind == .Timeout && sc.timeout_timer < vm.timer_len {
			vm.timers[sc.timeout_timer].active = false
		}
		if st.body_unwind.kind == .None {
			st.body_unwind = f.unwind
		}
		f.unwind = {}
		f.val_len = vb
		cancel_scope_children_lifo(vm, st.scope_id, INVALID_FIBER)
		propagate_fiber_scope_err_to_parent(vm, f, st)
		if !all_scope_children_terminal(vm, st.scope_id) {
			frame.step = 2
			vm.scopes[st.scope_id].scope_waiter = f.id
			f.wait_kind = .Scope_Wait
			f.wait_target = st.scope_id
			f.status = .Suspended
			return false
		}
		complete_scope_frame(vm, f, frame)
		return true
	}
	f.val_len = vb
	f.frame_len -= 1
	return true
}
