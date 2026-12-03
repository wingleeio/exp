package t0

import "core:mem"
import "exp:base"
import "exp:core_ir"

MAX_T0_FRAMES      :: u32(4_096)
MAX_T0_CESK_FRAMES :: u32(16_384)
MAX_T0_VALS        :: u32(65_536)
MAX_T0_STEPS       :: u64(10_000_000)
MAX_T0_FIBERS      :: u32(4_096)
MAX_T0_SCOPES      :: u32(4_096)
MAX_T0_TIMERS      :: u32(16_384)
MAX_T0_REFS        :: u32(65_536)
MAX_T0_CONTS       :: u32(16_384)
MAX_T0_CHANS       :: u32(4_096)
MAX_T0_SEMS        :: u32(4_096)

T0_Outcome :: enum u8 {
	Ok,
	Fail,
	Defect,
	Fuel_Exhausted,
	Stack_Overflow,
}

T0_Result :: struct {
	outcome:        T0_Outcome,
	value:          Val,
	defect_kind:    core_ir.Defect_Kind,
	defect_msg:     string,
	error_tag:      u32,
	error_val:      Val,
	stdout:         string,
	steps_executed: u64,
}

Extern_Hook_Result :: struct {
	handled:     bool,
	value:       Val,
	is_fail:     bool,
	fail_type:   base.Type_Id,
	fail_val:    Val,
	is_defect:   bool,
	defect_kind: core_ir.Defect_Kind,
	defect_msg:  string,
}

Extern_Hook_Proc :: #type proc(
	user_data: rawptr,
	mod: ^core_ir.Core_Module,
	ext: core_ir.Core_Extern_Desc,
	args: []Val,
	eval_alloc: mem.Allocator,
) -> Extern_Hook_Result

T0_Config :: struct {
	max_frames:       u32,
	max_steps:        u64,
	extern_hook:      Extern_Hook_Proc,
	extern_user_data: rawptr,
}

DEFAULT_T0_CONFIG :: T0_Config{
	max_frames = MAX_T0_FRAMES,
	max_steps  = MAX_T0_STEPS,
}

@(private = "package")
Unwind_Kind :: enum u8 {
	None,
	Return,
	Break,
	Continue,
	Labeled_Break,
	Fail,
	Abort_To_Scope,
	Drop_Cont_Cleanup,
	Cancel,
	Defect,
	Fuel_Exhausted,
	Stack_Overflow,
}

@(private = "package")
Unwind_State :: struct {
	kind:             Unwind_Kind,
	val:              Val,
	label_id:         core_ir.Label_Id,
	err_type:         base.Type_Id,
	error_tag:        u32,
	defect_kind:      core_ir.Defect_Kind,
	defect_msg:       string,
	target_scope_id:  u64,
	abort_clause_fn:  base.Func_Id,
	abort_handler:    ^Val_Handler,
	abort_args:       []Val,
	drop_target_len:  u32,
	saved_after_drop: ^Unwind_State,
}

@(private = "package")
Frame_Kind :: enum u8 {
	Eval_Node,
	Call_Func,
	Loop_While,
	Loop_For_Range,
	Loop_For_Each,
	Loop_Infinite,
	Labeled_Block,
	Try_Finally,
	Handle_Scope,
	Ho_List_Op,
	Async_Comb,
}

@(private = "package")
Loop_State :: struct {
	iter_local: core_ir.Local_Id,
	iter_val:   Val,
	iter_idx:   u32,
	byte_pos:   u32,
	cur_i64:    i64,
	end_i64:    i64,
	inclusive:  bool,
	done:       bool,
}

@(private = "package")
Try_Finally_State :: struct {
	saved_val:    Val,
	saved_unwind: Unwind_State,
}

@(private = "package")
Handle_Scope_State :: struct {
	shape:      core_ir.Handler_Shape,
	return_fn:  base.Func_Id,
	installed:  []^Val_Handler,
	active_hdl: ^Val_Handler,
}

@(private = "package")
Ho_List_State :: struct {
	kind:        core_ir.List_Prim_Kind,
	items:       []Val,
	fn_val:      Val,
	idx:         u32,
	acc:         Val,
	out_items:   []Val,
	out_len:     u32,
	sort_buf:    []Val,
	sort_width:  u32,
	sort_left:   u32,
	sort_mid:    u32,
	sort_right:  u32,
	sort_i:      u32,
	sort_j:      u32,
	sort_k:      u32,
}

@(private = "package")
Async_Comb_State :: struct {
	kind:          core_ir.Async_Prim_Kind,
	scope_id:      u32,
	prev_scope_id: u32,
	body_val:      Val,
	body_unwind:   Unwind_State,
	thunks:        []Val,
	field_names:   []Val_Record_Field,
	rec_type_id:   base.Type_Id,
	fibers:        []Fiber_Id,
	results:       []Val,
	idx:           u32,
	done_count:    u32,
	slot_idx:      u32,
	par_parent:    ^Async_Comb_State,
	attempts_left: i64,
	retry_delay:   i64,
	retry_thunk:   Val,
	sem_id:        Sem_Id,
	sem_acquired:  bool,
	par_fn:        Val,
	timeout_dur:    i64,
	timeout_fiber:  Fiber_Id,
	timer_idx:      u32,
	is_fiber_scope: bool,
}

@(private = "package")
Eval_Frame :: struct {
	kind:      Frame_Kind,
	node_id:   base.Core_Id,
	step:      u32,
	val_base:  u32,
	fn_id:     base.Func_Id,
	locals:    []Val,
	cont_id:   Cont_Id,
	label_id:  core_ir.Label_Id,
	loop_st:   ^Loop_State,
	try_st:    ^Try_Finally_State,
	handle_st: ^Handle_Scope_State,
	ho_st:     ^Ho_List_State,
	async_st:  ^Async_Comb_State,
}

@(private = "package")
Cont_Obj :: struct {
	frames:        []Eval_Frame,
	vals:          []Val,
	is_multi_shot: bool,
	resumed_count: u32,
	has_cleanup:   bool,
}

@(private = "package")
Fiber_Status :: enum u8 {
	Ready,
	Running,
	Suspended,
	Completed,
	Failed,
	Cancelled,
	Defected,
}

@(private = "package")
Wait_Kind :: enum u8 {
	None,
	Join_Fiber,
	Timer,
	Chan_Send,
	Chan_Recv,
	Sem_Acquire,
	Scope_Wait,
	Race_Wait,
	Timeout_Wait,
}

@(private = "package")
Fiber_State :: struct {
	id:                 Fiber_Id,
	status:             Fiber_Status,
	scope_id:           u32,
	parent_scope_id:    u32,
	frames:             []Eval_Frame,
	frame_len:          u32,
	vals:               []Val,
	val_len:            u32,
	call_depth:         u32,
	unwind:             Unwind_State,
	result_val:         Val,
	fail_type:          base.Type_Id,
	fail_tag:           u32,
	fail_val:           Val,
	defect_kind:        core_ir.Defect_Kind,
	defect_msg:         string,
	cancelled:          bool,
	cancel_delivered:   bool,
	resumed_from_async: bool,
	wait_kind:        Wait_Kind,
	wait_target:      u32,
	wait_payload:     Val,
	has_wait_payload: bool,
	handoff_chan:     Chan_Id,
	handoff_id:       u64,
	handoff_val:      Val,
	has_handoff:      bool,
	handoff_for_each: bool,
	join_waiters:     []Fiber_Id,
	join_len:         u32,
}

@(private = "package")
Cancel_Hook_Entry :: struct {
	cb:        Val,
	gen:       u32,
	next_free: u32,
	active:    bool,
}

@(private = "package")
Async_Scope_Obj :: struct {
	id:             u32,
	parent_id:      u32,
	owner_fiber:    Fiber_Id,
	children:       []Fiber_Id,
	child_len:      u32,
	cancelled:      bool,
	has_failure:    bool,
	fail_type:      base.Type_Id,
	fail_tag:       u32,
	fail_val:       Val,
	has_defect:     bool,
	defect_kind:    core_ir.Defect_Kind,
	defect_msg:     string,
	scope_waiter:   Fiber_Id,
	race_winner:         Fiber_Id,
	has_race_win:        bool,
	is_race:             bool,
	fail_fast_cancel:    bool,
	has_cancelled_child: bool,
	race_waiter:         Fiber_Id,
	timeout_waiter: Fiber_Id,
	timeout_timer:  u32,
	timed_out:      bool,
	signal_ref:       Ref_Id,
	cancel_hooks:     []Cancel_Hook_Entry,
	cancel_len:       u32,
	cancel_free_head: u32,
}

@(private = "package")
Timer_Obj :: struct {
	deadline_ns:  i64,
	seq:          u64,
	active:       bool,
	is_timeout:   bool,
	target_fiber: Fiber_Id,
	target_scope: u32,
}

@(private = "package")
Pending_Delivery :: struct {
	id:    u64,
	val:   Val,
	state: u8,
	owner: Fiber_Id,
}

@(private = "package")
Chan_Obj :: struct {
	id:               Chan_Id,
	unbounded:        bool,
	capacity:         u32,
	closed:           bool,
	buf:              []Val,
	buf_head:         u32,
	buf_len:          u32,
	pending:          []Pending_Delivery,
	pending_len:      u32,
	rb_count:         u32,
	next_delivery_id: u64,
	send_waiters:     []Fiber_Id,
	send_len:         u32,
	recv_waiters:     []Fiber_Id,
	recv_len:         u32,
}

@(private = "package")
Sem_Obj :: struct {
	id:         Sem_Id,
	permits:    i64,
	waiters:    []Fiber_Id,
	waiter_len: u32,
}

@(private = "package")
T0_VM :: struct {
	mod:            ^core_ir.Core_Module,
	eval_alloc:     mem.Allocator,
	scratch_alloc:  mem.Allocator,
	stdout:         ^base.Byte_Builder,
	config:         T0_Config,
	steps:          u64,
	next_scope_uid: u64,
	globals:        []Val,
	global_ready:   []bool,
	refs:           []Val,
	ref_len:        u32,
	conts:          []Cont_Obj,
	cont_len:       u32,
	fibers:         []^Fiber_State,
	fiber_len:      u32,
	cur_fiber:      Fiber_Id,
	ready_queue:    []Fiber_Id,
	ready_head:     u32,
	ready_len:      u32,
	scopes:         []Async_Scope_Obj,
	scope_len:      u32,
	timers:         []Timer_Obj,
	timer_len:      u32,
	clock_ns:       i64,
	next_timer_seq: u64,
	chans:          []Chan_Obj,
	chan_len:       u32,
	sems:           []Sem_Obj,
	sem_len:        u32,
}

@(private = "package")
vm_cur_fiber :: proc(vm: ^T0_VM) -> ^Fiber_State {
	assert(vm != nil)
	idx := u32(vm.cur_fiber)
	assert(idx > 0 && idx < vm.fiber_len)
	return vm.fibers[idx]
}

@(private = "package")
vm_fail_oom :: proc(f: ^Fiber_State) {
	f.unwind = Unwind_State{
		kind        = .Defect,
		defect_kind = .Capacity_Exceeded,
		defect_msg  = "evaluator allocation failed",
	}
}

@(private = "package")
vm_trap_defect :: proc(f: ^Fiber_State, kind: core_ir.Defect_Kind, msg: string) {
	f.unwind = Unwind_State{
		kind        = .Defect,
		defect_kind = kind,
		defect_msg  = msg,
	}
}

@(private = "package")
fiber_push_val :: proc(vm: ^T0_VM, f: ^Fiber_State, v: Val) -> bool {
	if f.val_len >= MAX_T0_VALS {
		f.unwind = Unwind_State{kind = .Stack_Overflow}
		return false
	}
	if int(f.val_len) >= len(f.vals) {
		new_cap := max(u32(64), u32(len(f.vals)) * 2)
		if new_cap > MAX_T0_VALS {
			new_cap = MAX_T0_VALS
		}
		grown, ok := t0_grow_slice(vm.eval_alloc, f.vals, new_cap)
		if !ok {
			vm_fail_oom(f)
			return false
		}
		f.vals = grown
	}
	f.vals[f.val_len] = v
	f.val_len += 1
	return true
}

@(private = "package")
fiber_pop_val :: proc(f: ^Fiber_State) -> Val {
	assert(f.val_len > 0)
	f.val_len -= 1
	return f.vals[f.val_len]
}

@(private = "package")
fiber_push_frame :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: Eval_Frame) -> bool {
	if f.frame_len >= MAX_T0_CESK_FRAMES {
		f.unwind = Unwind_State{kind = .Stack_Overflow}
		return false
	}
	if int(f.frame_len) >= len(f.frames) {
		new_cap := max(u32(64), u32(len(f.frames)) * 2)
		if new_cap > MAX_T0_CESK_FRAMES {
			new_cap = MAX_T0_CESK_FRAMES
		}
		grown, ok := t0_grow_slice(vm.eval_alloc, f.frames, new_cap)
		if !ok {
			vm_fail_oom(f)
			return false
		}
		f.frames = grown
	}
	f.frames[f.frame_len] = frame
	f.frame_len += 1
	return true
}

@(private = "package")
fiber_push_node :: proc(vm: ^T0_VM, f: ^Fiber_State, node_id: base.Core_Id) -> bool {
	if u32(node_id) == 0 || int(node_id) >= len(vm.mod.ops) {
		vm_trap_defect(f, .Unreachable, "invalid core node id")
		return false
	}
	return fiber_push_frame(vm, f, Eval_Frame{
		kind     = .Eval_Node,
		node_id  = node_id,
		step     = 0,
		val_base = f.val_len,
	})
}

@(private = "package")
find_cur_call_frame :: proc(f: ^Fiber_State) -> (^Eval_Frame, bool) {
	for i := f.frame_len; i > 0; i -= 1 {
		fr := &f.frames[i - 1]
		if fr.kind == .Call_Func || (fr.kind == .Handle_Scope && fr.fn_id != base.INVALID_FUNC) {
			return fr, true
		}
	}
	return nil, false
}

@(private = "package")
read_local_val :: proc(vm: ^T0_VM, f: ^Fiber_State, loc_id: core_ir.Local_Id) -> (Val, bool) {
	cf, ok := find_cur_call_frame(f)
	if !ok || u32(cf.fn_id) == 0 || int(cf.fn_id) >= len(vm.mod.funcs) {
		vm_trap_defect(f, .Unreachable, "local access outside function")
		return val_unit(), false
	}
	fn := vm.mod.funcs[u32(cf.fn_id)]
	if u32(loc_id) < fn.locals_start {
		vm_trap_defect(f, .Unreachable, "invalid local slot")
		return val_unit(), false
	}
	rel := u32(loc_id) - fn.locals_start
	if rel >= u32(len(cf.locals)) {
		vm_trap_defect(f, .Unreachable, "invalid local slot")
		return val_unit(), false
	}
	return cf.locals[rel], true
}

@(private = "package")
write_local_val :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	loc_id: core_ir.Local_Id,
	v: Val,
) -> bool {
	cf, ok := find_cur_call_frame(f)
	if !ok || u32(cf.fn_id) == 0 || int(cf.fn_id) >= len(vm.mod.funcs) {
		vm_trap_defect(f, .Unreachable, "local write outside function")
		return false
	}
	fn := vm.mod.funcs[u32(cf.fn_id)]
	if u32(loc_id) < fn.locals_start {
		vm_trap_defect(f, .Unreachable, "invalid local slot")
		return false
	}
	rel := u32(loc_id) - fn.locals_start
	if rel >= u32(len(cf.locals)) {
		vm_trap_defect(f, .Unreachable, "invalid local slot")
		return false
	}
	cf.locals[rel] = v
	return true
}

@(private = "package")
can_tail_reuse_call :: proc(f: ^Fiber_State) -> (u32, bool) {
	for i := f.frame_len; i > 0; i -= 1 {
		k := f.frames[i - 1].kind
		if k == .Call_Func {
			return i - 1, true
		}
		if k == .Try_Finally || k == .Handle_Scope || k == .Ho_List_Op || k == .Async_Comb {
			return 0, false
		}
	}
	return 0, false
}

@(private = "package")
populate_func_locals :: proc(
	fn: core_ir.Core_Func,
	locals: []Val,
	args: []Val,
	caps: []Val,
) {
	for i := 0; i < len(locals); i += 1 {
		locals[i] = val_unit()
	}
	if fn.params_start >= fn.locals_start {
		p_off := fn.params_start - fn.locals_start
		for i := 0; i < len(args) && i < int(fn.params_len); i += 1 {
			if p_off + u32(i) < u32(len(locals)) {
				locals[p_off + u32(i)] = args[i]
			}
		}
	}
	if fn.cap_params_start >= fn.locals_start {
		c_off := fn.cap_params_start - fn.locals_start
		for i := 0; i < len(caps) && i < int(fn.cap_params_len); i += 1 {
			if c_off + u32(i) < u32(len(locals)) {
				locals[c_off + u32(i)] = caps[i]
			}
		}
	}
}

@(private = "file")
try_reuse_tail_call :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	fn_id: base.Func_Id,
	fn: core_ir.Core_Func,
	args: []Val,
	caps: []Val,
) -> (bool, bool) {
	cf_idx, ok := can_tail_reuse_call(f)
	if !ok {
		return false, true
	}
	cf := &f.frames[cf_idx]
	if cf.cont_id != INVALID_CONT {
		return false, true
	}
	f.frame_len = cf_idx + 1
	f.val_len = cf.val_base
	if len(cf.locals) < int(fn.locals_len) {
		new_locs, loc_ok := t0_alloc_slice(vm.eval_alloc, Val, u32(fn.locals_len))
		if !loc_ok {
			vm_fail_oom(f)
			return true, false
		}
		cf.locals = new_locs
	}
	cf.fn_id = fn_id
	cf.step = 1
	populate_func_locals(fn, cf.locals[:fn.locals_len], args, caps)
	if fn.body == base.INVALID_CORE {
		return true, fiber_push_val(vm, f, val_unit())
	}
	return true, fiber_push_node(vm, f, fn.body)
}

@(private = "package")
vm_invoke_func :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	fn_id: base.Func_Id,
	args: []Val,
	caps: []Val,
	is_tail: bool,
	cont_id: Cont_Id = INVALID_CONT,
) -> bool {
	if u32(fn_id) == 0 || int(fn_id) >= len(vm.mod.funcs) {
		vm_trap_defect(f, .Unreachable, "invalid function id")
		return false
	}
	fn := vm.mod.funcs[u32(fn_id)]
	if .Is_Extern in fn.flags {
		ext_val, ext_ok := eval_extern_call_by_id(vm, f, core_ir.Extern_Id(fn.extern_idx), args)
		if !ext_ok {
			return false
		}
		return fiber_push_val(vm, f, ext_val)
	}
	if is_tail && cont_id == INVALID_CONT {
		reused, tail_ok := try_reuse_tail_call(vm, f, fn_id, fn, args, caps)
		if reused {
			return tail_ok
		}
	}
	if f.call_depth >= vm.config.max_frames {
		f.unwind = Unwind_State{kind = .Stack_Overflow}
		return false
	}
	locs, loc_ok := t0_alloc_slice(vm.eval_alloc, Val, u32(fn.locals_len))
	if !loc_ok {
		vm_fail_oom(f)
		return false
	}
	populate_func_locals(fn, locs, args, caps)
	if !fiber_push_frame(vm, f, Eval_Frame{
		kind     = .Call_Func,
		fn_id    = fn_id,
		locals   = locs,
		step     = 1,
		val_base = f.val_len,
		cont_id  = cont_id,
	}) {
		return false
	}
	f.call_depth += 1
	if fn.body == base.INVALID_CORE {
		return fiber_push_val(vm, f, val_unit())
	}
	return fiber_push_node(vm, f, fn.body)
}

@(private = "package")
vm_invoke_callable :: proc(
	vm: ^T0_VM,
	f: ^Fiber_State,
	callee: Val,
	args: []Val,
	caps: []Val,
	is_tail: bool,
) -> bool {
	if callee.kind != .Closure || callee.data.closure_val == nil {
		vm_trap_defect(f, .Unreachable, "callee is not callable")
		return false
	}
	cls := callee.data.closure_val
	if cls.fn_id == base.INVALID_FUNC && len(cls.captures) == 3 {
		sid := u32(cls.captures[0].data.int_val)
		idx := u32(cls.captures[1].data.int_val)
		gen := u32(cls.captures[2].data.int_val)
		if sid > 0 && sid < vm.scope_len && idx < vm.scopes[sid].cancel_len {
			sc := &vm.scopes[sid]
			e := &sc.cancel_hooks[idx]
			if e.active && e.gen == gen {
				e.active = false
				e.cb = val_unit()
				e.gen += 1
				if !sc.cancelled {
					e.next_free = sc.cancel_free_head
					sc.cancel_free_head = idx + 1
				}
			}
		}
		return fiber_push_val(vm, f, val_unit())
	}
	if u32(cls.fn_id) == 0 || int(cls.fn_id) >= len(vm.mod.funcs) {
		vm_trap_defect(f, .Unreachable, "invalid closure function id")
		return false
	}
	fn := vm.mod.funcs[u32(cls.fn_id)]
	c_len := len(cls.captures)
	a_len := len(args)
	k_len := len(caps)
	if c_len == 0 {
		return vm_invoke_func(vm, f, cls.fn_id, args, caps, is_tail)
	}
	if int(fn.params_len) == c_len + a_len && int(fn.cap_params_len) == k_len {
		all_args, ok := t0_alloc_slice(vm.eval_alloc, Val, u32(c_len + a_len))
		if !ok {
			vm_fail_oom(f)
			return false
		}
		copy(all_args[:c_len], cls.captures)
		copy(all_args[c_len:], args)
		return vm_invoke_func(vm, f, cls.fn_id, all_args, caps, is_tail)
	}
	if int(fn.params_len) == a_len && int(fn.cap_params_len) == c_len + k_len {
		all_caps, ok := t0_alloc_slice(vm.eval_alloc, Val, u32(c_len + k_len))
		if !ok {
			vm_fail_oom(f)
			return false
		}
		copy(all_caps[:c_len], cls.captures)
		copy(all_caps[c_len:], caps)
		return vm_invoke_func(vm, f, cls.fn_id, args, all_caps, is_tail)
	}
	if int(fn.params_len) == a_len && int(fn.cap_params_len) == c_len {
		return vm_invoke_func(vm, f, cls.fn_id, args, cls.captures, is_tail)
	}
	return vm_invoke_func(vm, f, cls.fn_id, args, caps, is_tail)
}

@(private = "file")
handle_unwind_try_finally :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) -> bool {
	if frame.step == 1 {
		frame.try_st.saved_unwind = f.unwind
		f.unwind = {}
		f.val_len = frame.val_base
		frame.step = 2
		cleanup_id := base.Core_Id(vm.mod.data[u32(frame.node_id)].b)
		return fiber_push_node(vm, f, cleanup_id)
	}
	f.frame_len -= 1
	f.val_len = frame.val_base
	return true
}

@(private = "file")
handle_unwind_call_func :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) -> bool {
	if frame.cont_id != INVALID_CONT {
		if maybe_schedule_cont_drop_cleanup(vm, f, frame, false, val_unit()) {
			return true
		}
	}
	if f.unwind.kind == .Return {
		ret_v := f.unwind.val
		f.unwind = {}
		f.val_len = frame.val_base
		f.frame_len -= 1
		f.call_depth -= 1
		return fiber_push_val(vm, f, ret_v)
	}
	f.val_len = frame.val_base
	f.frame_len -= 1
	f.call_depth -= 1
	return true
}

@(private = "file")
handle_unwind_loop :: proc(f: ^Fiber_State, frame: ^Eval_Frame) -> bool {
	if f.unwind.kind == .Break {
		bv := f.unwind.val
		f.unwind = {}
		f.val_len = frame.val_base
		f.frame_len -= 1
		if int(f.val_len) < len(f.vals) {
			f.vals[f.val_len] = bv
			f.val_len += 1
			return true
		}
		return false
	}
	if f.unwind.kind == .Continue {
		f.unwind = {}
		f.val_len = frame.val_base
		advance_loop_on_continue(frame)
		return true
	}
	f.val_len = frame.val_base
	f.frame_len -= 1
	return true
}

@(private = "file")
step_fiber_unwind_drop_done :: proc(vm: ^T0_VM, f: ^Fiber_State) -> bool {
	saved := f.unwind.saved_after_drop
	f.unwind = {}
	if saved == nil || saved.kind == .None {
		ret_v := saved.val if saved != nil else val_unit()
		return fiber_push_val(vm, f, ret_v)
	}
	f.unwind = saved^
	return true
}

@(private = "file")
step_fiber_unwind :: proc(vm: ^T0_VM, f: ^Fiber_State) -> bool {
	if f.unwind.kind == .Fuel_Exhausted || f.unwind.kind == .Stack_Overflow {
		return false
	}
	if f.unwind.kind == .Drop_Cont_Cleanup && f.frame_len <= f.unwind.drop_target_len {
		return step_fiber_unwind_drop_done(vm, f)
	}
	if f.frame_len == 0 {
		return false
	}
	frame := &f.frames[f.frame_len - 1]
	switch frame.kind {
	case .Eval_Node, .Ho_List_Op:
		f.val_len = frame.val_base
		f.frame_len -= 1
		return true
	case .Try_Finally:
		return handle_unwind_try_finally(vm, f, frame)
	case .Call_Func:
		return handle_unwind_call_func(vm, f, frame)
	case .Loop_While, .Loop_For_Range, .Loop_For_Each, .Loop_Infinite:
		if f.unwind.kind == .Break {
			bv := f.unwind.val
			f.unwind = {}
			f.val_len = frame.val_base
			f.frame_len -= 1
			return fiber_push_val(vm, f, bv)
		}
		return handle_unwind_loop(f, frame)
	case .Labeled_Block:
		if f.unwind.kind == .Labeled_Break && f.unwind.label_id == frame.label_id {
			lv := f.unwind.val
			f.unwind = {}
			f.val_len = frame.val_base
			f.frame_len -= 1
			return fiber_push_val(vm, f, lv)
		}
		f.val_len = frame.val_base
		f.frame_len -= 1
		return true
	case .Handle_Scope:
		return handle_unwind_handle_scope(vm, f, frame)
	case .Async_Comb:
		return handle_unwind_async_comb(vm, f, frame)
	}
	unreachable()
}

@(private = "file")
step_try_finally_normal :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	if frame.step == 1 {
		frame.try_st.saved_val = fiber_pop_val(f)
		frame.try_st.saved_unwind = {}
		f.val_len = frame.val_base
		frame.step = 2
		cleanup_id := base.Core_Id(vm.mod.data[u32(frame.node_id)].b)
		_ = fiber_push_node(vm, f, cleanup_id)
		return
	}
	f.val_len = frame.val_base
	saved_uw := frame.try_st.saved_unwind
	saved_v := frame.try_st.saved_val
	f.frame_len -= 1
	if saved_uw.kind == .None {
		_ = fiber_push_val(vm, f, saved_v)
	} else {
		f.unwind = saved_uw
	}
}

@(private = "file")
step_call_func_normal :: proc(vm: ^T0_VM, f: ^Fiber_State, frame: ^Eval_Frame) {
	ret_v := fiber_pop_val(f)
	if frame.cont_id != INVALID_CONT {
		if maybe_schedule_cont_drop_cleanup(vm, f, frame, true, ret_v) {
			return
		}
	}
	f.val_len = frame.val_base
	f.frame_len -= 1
	f.call_depth -= 1
	_ = fiber_push_val(vm, f, ret_v)
}

@(private = "package")
step_fiber_once :: proc(vm: ^T0_VM, f: ^Fiber_State) -> bool {
	if vm.steps >= vm.config.max_steps {
		f.unwind = Unwind_State{kind = .Fuel_Exhausted}
		return false
	}
	vm.steps += 1
	if f.resumed_from_async {
		f.resumed_from_async = false
		if f.unwind.kind == .None && is_fiber_or_scope_cancelled(vm, f) {
			if f.has_handoff {
				rollback_chan_handoff(vm, f)
			}
			if f.cancelled {
				f.cancel_delivered = true
			}
			f.unwind = Unwind_State{kind = .Cancel}
		}
	}
	if f.cancelled && !f.cancel_delivered && f.unwind.kind == .None {
		if f.has_handoff {
			rollback_chan_handoff(vm, f)
		}
		f.cancel_delivered = true
		f.unwind = Unwind_State{kind = .Cancel}
	} else if f.has_handoff && f.unwind.kind == .None {
		commit_chan_handoff(vm, f)
	}
	if f.unwind.kind != .None {
		return step_fiber_unwind(vm, f)
	}
	if f.frame_len == 0 {
		return false
	}
	frame := &f.frames[f.frame_len - 1]
	switch frame.kind {
	case .Eval_Node:
		step_eval_node(vm, f, frame)
	case .Call_Func:
		step_call_func_normal(vm, f, frame)
	case .Loop_While, .Loop_For_Range, .Loop_For_Each, .Loop_Infinite:
		step_loop_frame(vm, f, frame)
	case .Labeled_Block:
		rv := fiber_pop_val(f)
		f.val_len = frame.val_base
		f.frame_len -= 1
		_ = fiber_push_val(vm, f, rv)
	case .Try_Finally:
		step_try_finally_normal(vm, f, frame)
	case .Handle_Scope:
		step_handle_scope_normal(vm, f, frame)
	case .Ho_List_Op:
		step_ho_list_op(vm, f, frame)
	case .Async_Comb:
		step_async_comb(vm, f, frame)
	}
	return f.status == .Running && (f.frame_len > 0 || f.unwind.kind != .None)
}

@(private = "file")
vm_init :: proc(
	vm: ^T0_VM,
	mod: ^core_ir.Core_Module,
	eval_alloc: mem.Allocator,
	scratch_alloc: mem.Allocator,
	stdout: ^base.Byte_Builder,
	config: T0_Config,
) -> bool {
	cfg := config
	if cfg.max_frames == 0 {
		cfg.max_frames = MAX_T0_FRAMES
	}
	if cfg.max_steps == 0 {
		cfg.max_steps = MAX_T0_STEPS
	}
	vm^ = T0_VM{
		mod            = mod,
		eval_alloc     = eval_alloc,
		scratch_alloc  = scratch_alloc,
		stdout         = stdout,
		config         = cfg,
		next_scope_uid = 1,
		next_timer_seq = 1,
	}
	g_count, g_ok := base.int_to_u32(len(mod.globals))
	if !g_ok {
		return false
	}
	ok1, ok2, ok3, ok4, ok5, ok6, ok7: bool
	vm.globals, ok1 = t0_alloc_slice(eval_alloc, Val, g_count)
	vm.global_ready, ok2 = t0_alloc_slice(eval_alloc, bool, g_count)
	vm.refs, ok3 = t0_alloc_slice(eval_alloc, Val, 16)
	vm.conts, ok4 = t0_alloc_slice(eval_alloc, Cont_Obj, 8)
	vm.fibers, ok5 = t0_alloc_slice(eval_alloc, ^Fiber_State, 8)
	vm.scopes, ok6 = t0_alloc_slice(eval_alloc, Async_Scope_Obj, 8)
	vm.ready_queue, ok7 = t0_alloc_slice(eval_alloc, Fiber_Id, 16)
	if !ok1 || !ok2 || !ok3 || !ok4 || !ok5 || !ok6 || !ok7 {
		return false
	}
	vm.ref_len = 1
	vm.cont_len = 1
	vm.fiber_len = 1
	vm.scope_len = 2
	vm.scopes[1] = Async_Scope_Obj{id = 1, parent_id = 0}
	return true
}

@(private = "file")
run_root_expr :: proc(vm: ^T0_VM, root_node: base.Core_Id) -> T0_Result {
	fid, ok := vm_spawn_raw_fiber(vm, 1)
	if !ok {
		return T0_Result{
			outcome     = .Defect,
			defect_kind = .Capacity_Exceeded,
			defect_msg  = "failed to allocate root fiber",
		}
	}
	vm.cur_fiber = fid
	f := vm_cur_fiber(vm)
	f.status = .Running
	if !fiber_push_node(vm, f, root_node) {
		return make_result_from_fiber(vm, f)
	}
	return vm_run_scheduler(vm, fid)
}

@(private = "file")
run_entry_func :: proc(vm: ^T0_VM, entry_fn: base.Func_Id, args: []Val) -> T0_Result {
	fid, ok := vm_spawn_raw_fiber(vm, 1)
	if !ok {
		return T0_Result{
			outcome     = .Defect,
			defect_kind = .Capacity_Exceeded,
			defect_msg  = "failed to allocate root fiber",
		}
	}
	vm.cur_fiber = fid
	f := vm_cur_fiber(vm)
	f.status = .Running
	if !vm_invoke_func(vm, f, entry_fn, args, nil, false) {
		return make_result_from_fiber(vm, f)
	}
	return vm_run_scheduler(vm, fid)
}

@(private = "package")
make_result_from_fiber :: proc(vm: ^T0_VM, f: ^Fiber_State) -> T0_Result {
	stdout_str := base.get_builder_string(vm.stdout) if vm.stdout != nil else ""
	if f.unwind.kind == .Fuel_Exhausted {
		return T0_Result{
			outcome        = .Fuel_Exhausted,
			stdout         = stdout_str,
			steps_executed = vm.steps,
		}
	}
	if f.unwind.kind == .Stack_Overflow {
		return T0_Result{
			outcome        = .Stack_Overflow,
			stdout         = stdout_str,
			steps_executed = vm.steps,
		}
	}
	if f.status == .Failed || f.unwind.kind == .Fail {
		et := f.fail_tag if f.status == .Failed else f.unwind.error_tag
		ev := f.fail_val if f.status == .Failed else f.unwind.val
		return T0_Result{
			outcome        = .Fail,
			error_tag      = et,
			error_val      = ev,
			stdout         = stdout_str,
			steps_executed = vm.steps,
		}
	}
	if f.status == .Defected || f.unwind.kind == .Defect {
		dk := f.defect_kind if f.status == .Defected else f.unwind.defect_kind
		dm := f.defect_msg if f.status == .Defected else f.unwind.defect_msg
		return T0_Result{
			outcome        = .Defect,
			defect_kind    = dk,
			defect_msg     = dm,
			stdout         = stdout_str,
			steps_executed = vm.steps,
		}
	}
	if f.status == .Cancelled || f.unwind.kind == .Cancel {
		return T0_Result{
			outcome        = .Defect,
			defect_kind    = .Panic,
			defect_msg     = "root fiber cancelled",
			stdout         = stdout_str,
			steps_executed = vm.steps,
		}
	}
	return T0_Result{
		outcome        = .Ok,
		value          = f.result_val,
		stdout         = stdout_str,
		steps_executed = vm.steps,
	}
}

@(private = "file")
eval_all_globals_topo :: proc(vm: ^T0_VM) -> (T0_Result, bool) {
	mod := vm.mod
	g_count := len(mod.globals)
	if g_count <= 1 {
		return T0_Result{outcome = .Ok}, true
	}
	order, ok := compute_global_topo_order(mod, vm.scratch_alloc)
	if !ok {
		return T0_Result{
			outcome     = .Defect,
			defect_kind = .Capacity_Exceeded,
			defect_msg  = "failed to order globals",
		}, false
	}
	for gid in order {
		g := mod.globals[gid]
		if g.init == base.INVALID_CORE {
			vm.globals[gid] = val_unit()
			vm.global_ready[gid] = true
			continue
		}
		res := run_root_expr(vm, g.init)
		if res.outcome != .Ok {
			return res, false
		}
		vm.globals[gid] = res.value
		vm.global_ready[gid] = true
	}
	vm.fiber_len = 1
	vm.ready_head = 0
	vm.ready_len = 0
	vm.scope_len = 2
	vm.scopes[1] = Async_Scope_Obj{id = 1, parent_id = 0}
	vm.timer_len = 0
	vm.clock_ns = 0
	vm.next_timer_seq = 1
	return T0_Result{outcome = .Ok}, true
}

t0_eval_func_with_args :: proc(
	mod: ^core_ir.Core_Module,
	entry_fn: base.Func_Id,
	args: []Val,
	eval_alloc: mem.Allocator,
	out_stdout: ^base.Byte_Builder = nil,
	scratch_alloc: mem.Allocator = {},
	config: T0_Config = DEFAULT_T0_CONFIG,
) -> T0_Result {
	assert(mod != nil)
	assert(eval_alloc.procedure != nil)
	eff_scratch := scratch_alloc if scratch_alloc.procedure != nil else eval_alloc
	local_stdout: base.Byte_Builder
	stdout_ptr := out_stdout
	if stdout_ptr == nil {
		base.builder_init(&local_stdout, eval_alloc)
		stdout_ptr = &local_stdout
	}
	if u32(entry_fn) == 0 || int(entry_fn) >= len(mod.funcs) {
		return T0_Result{
			outcome     = .Defect,
			defect_kind = .Unreachable,
			defect_msg  = "invalid entry function id",
			stdout      = base.get_builder_string(stdout_ptr),
		}
	}
	vm: T0_VM
	if !vm_init(&vm, mod, eval_alloc, eff_scratch, stdout_ptr, config) {
		return T0_Result{
			outcome     = .Defect,
			defect_kind = .Capacity_Exceeded,
			defect_msg  = "failed to initialize T0 VM",
			stdout      = base.get_builder_string(stdout_ptr),
		}
	}
	if g_res, g_ok := eval_all_globals_topo(&vm); !g_ok {
		return g_res
	}
	return run_entry_func(&vm, entry_fn, args)
}

t0_eval_module :: proc(
	mod: ^core_ir.Core_Module,
	entry_fn: base.Func_Id,
	eval_alloc: mem.Allocator,
	out_stdout: ^base.Byte_Builder = nil,
	scratch_alloc: mem.Allocator = {},
	config: T0_Config = DEFAULT_T0_CONFIG,
) -> T0_Result {
	return t0_eval_func_with_args(mod, entry_fn, nil, eval_alloc, out_stdout, scratch_alloc, config)
}

t0_eval_func_by_name :: proc(
	mod: ^core_ir.Core_Module,
	func_name: string,
	eval_alloc: mem.Allocator,
	out_stdout: ^base.Byte_Builder = nil,
	scratch_alloc: mem.Allocator = {},
	config: T0_Config = DEFAULT_T0_CONFIG,
) -> T0_Result {
	assert(mod != nil)
	if mod.interner == nil {
		return T0_Result{
			outcome     = .Defect,
			defect_kind = .Unreachable,
			defect_msg  = "module has no string interner",
		}
	}
	name_id, found_str := base.find_string(mod.interner, func_name)
	if !found_str {
		return T0_Result{
			outcome     = .Defect,
			defect_kind = .Unreachable,
			defect_msg  = "entry function not found",
		}
	}
	fn_id, found_fn := core_ir.find_func_by_name(mod, name_id)
	if !found_fn {
		return T0_Result{
			outcome     = .Defect,
			defect_kind = .Unreachable,
			defect_msg  = "entry function not found",
		}
	}
	return t0_eval_func_with_args(mod, fn_id, nil, eval_alloc, out_stdout, scratch_alloc, config)
}
