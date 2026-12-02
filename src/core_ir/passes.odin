package core_ir

import "core:mem"
import "exp:base"

@(private = "file")
Scan_Frame :: struct {
	node_id:   base.Core_Id,
	child_idx: u32,
}

@(private = "file")
Sync_Fail_State :: struct {
	mod:            ^Core_Module,
	fn_may_touch:   []bool,
	node_may_touch: []bool,
	stack:          []Scan_Frame,
	deg:            []u32,
	rev_head:       []u32,
	rev_cursor:     []u32,
	rev_edges:      []u32,
	queue:          []u32,
}

@(private = "file")
extern_touches_sync_fail :: proc(ext: Core_Extern_Desc) -> bool {
	if .Fail in ext.effect_flags || .Abortive in ext.effect_flags {
		return true
	}
	switch meta in ext.target_meta {
	case Js_Extern_Meta:
		return meta.throws_fail_ty != base.INVALID_TYPE
	case Wasm_Extern_Meta:
		return false
	case Native_Extern_Meta:
		return false
	}
	return false
}

@(private = "file")
node_direct_sync_fail_base :: proc(mod: ^Core_Module, id: base.Core_Id) -> bool {
	idx := u32(id)
	op := mod.ops[idx]
	if op == .Perform_Fail {
		return true
	}
	if .Fail in mod.eff_flags[idx] || .Abortive in mod.eff_flags[idx] {
		return true
	}
	if op == .Call_Indirect || op == .Dict_Call {
		return true
	}
	if op == .Call_Extern {
		ext_idx := mod.data[idx].b
		if ext_idx > 0 && int(ext_idx) < len(mod.externs) {
			return extern_touches_sync_fail(mod.externs[ext_idx])
		}
	}
	return false
}

@(private = "file")
find_service_effect_for_node :: proc(
	mod: ^Core_Module,
	fn: Core_Func,
	has_fn: bool,
	id: base.Core_Id,
) -> (base.Effect_Id, bool) {
	d := mod.data[u32(id)]
	if !check_extra_range(mod, d.a, 2) {
		return base.INVALID_EFFECT, false
	}
	loc_id := Local_Id(mod.extra[d.a])
	if _, ok := is_valid_local_in_func(fn, has_fn, loc_id); !ok {
		return base.INVALID_EFFECT, false
	}
	ty_id := mod.locals[u32(loc_id)].type_id
	if !is_valid_type_id(mod, ty_id) {
		return base.INVALID_EFFECT, false
	}
	td := mod.types_table[u32(ty_id)]
	if td.kind != .Handler || td.handler_effect_id == base.INVALID_EFFECT {
		return base.INVALID_EFFECT, false
	}
	return td.handler_effect_id, true
}

@(private = "file")
record_service_callee_edges :: proc(
	st: ^Sync_Fail_State,
	fn: Core_Func,
	id: base.Core_Id,
	caller_idx: u32,
	fill: bool,
) {
	mod := st.mod
	eff_id, has_eff := find_service_effect_for_node(mod, fn, true, id)
	if !has_eff {
		st.fn_may_touch[caller_idx] = true
		return
	}
	matched_any := false
	for h := 1; h < len(mod.handlers); h += 1 {
		hdl := mod.handlers[h]
		if hdl.effect_id != eff_id {
			continue
		}
		matched_any = true
		end, ok := base.checked_add_u32(hdl.clauses_start, u32(hdl.clauses_len))
		if !ok || int(end) > len(mod.handler_clauses) {
			continue
		}
		for c := hdl.clauses_start; c < end; c += 1 {
			cfn := mod.handler_clauses[c].clause_fn
			if is_valid_func_id(mod, cfn) {
				if fill {
					pos := st.rev_cursor[u32(cfn)]
					st.rev_edges[pos] = caller_idx
					st.rev_cursor[u32(cfn)] = pos + 1
				} else {
					st.deg[u32(cfn)] += 1
				}
			}
		}
	}
	if !matched_any {
		st.fn_may_touch[caller_idx] = true
	}
}

@(private = "file")
add_rev_edge_if_valid :: proc(
	st: ^Sync_Fail_State,
	callee: base.Func_Id,
	caller_idx: u32,
	fill: bool,
) {
	if !is_valid_func_id(st.mod, callee) {
		return
	}
	if fill {
		pos := st.rev_cursor[u32(callee)]
		st.rev_edges[pos] = caller_idx
		st.rev_cursor[u32(callee)] = pos + 1
	} else {
		st.deg[u32(callee)] += 1
	}
}

@(private = "file")
scan_func_sync_fail_edges :: proc(
	st: ^Sync_Fail_State,
	fn: Core_Func,
	fill: bool,
) -> bool {
	mod := st.mod
	caller_idx := u32(fn.id)
	if !is_valid_core_id(mod, fn.body) {
		return true
	}
	st.stack[0] = Scan_Frame{node_id = fn.body, child_idx = 0}
	stack_len: u32 = 1
	for stack_len > 0 {
		frame := &st.stack[stack_len - 1]
		cur := frame.node_id
		if frame.child_idx == 0 {
			if !fill && node_direct_sync_fail_base(mod, cur) {
				st.fn_may_touch[caller_idx] = true
			}
			op := mod.ops[u32(cur)]
			d := mod.data[u32(cur)]
			if op == .Call_Direct {
				add_rev_edge_if_valid(st, base.Func_Id(d.b), caller_idx, fill)
			} else if op == .Drop_Affine {
				add_rev_edge_if_valid(st, base.Func_Id(d.b), caller_idx, fill)
			} else if op == .Handle_Scope && check_extra_range(mod, d.a, 2) {
				bc := mod.extra[d.a + 1]
				mul_s, m_ok := base.checked_mul_u32(bc, 2)
				tot, t_ok := base.checked_add_u32(3, mul_s)
				if m_ok && t_ok && check_extra_range(mod, d.a, tot) {
					ret_fn := base.Func_Id(mod.extra[d.a + 2 + mul_s])
					add_rev_edge_if_valid(st, ret_fn, caller_idx, fill)
				}
			} else if op == .Perform_Service {
				record_service_callee_edges(st, fn, cur, caller_idx, fill)
			}
		}
		child, has_child := get_next_child_for_scan(mod, cur, frame.child_idx)
		if has_child {
			frame.child_idx += 1
			if !is_valid_core_id(mod, child) {
				continue
			}
			if stack_len >= MAX_IR_DEPTH {
				return false
			}
			st.stack[stack_len] = Scan_Frame{node_id = child, child_idx = 0}
			stack_len += 1
		} else {
			stack_len -= 1
		}
	}
	return true
}

@(private = "file")
node_direct_sync_fail_with_fns :: proc(
	st: ^Sync_Fail_State,
	fn: Core_Func,
	has_fn: bool,
	id: base.Core_Id,
) -> bool {
	mod := st.mod
	if node_direct_sync_fail_base(mod, id) {
		return true
	}
	idx := u32(id)
	op := mod.ops[idx]
	d := mod.data[idx]
	if op == .Call_Direct || op == .Drop_Affine {
		callee := base.Func_Id(d.b)
		if is_valid_func_id(mod, callee) {
			return st.fn_may_touch[u32(callee)]
		}
		return false
	}
	if op == .Handle_Scope && check_extra_range(mod, d.a, 2) {
		bc := mod.extra[d.a + 1]
		mul_s, m_ok := base.checked_mul_u32(bc, 2)
		tot, t_ok := base.checked_add_u32(3, mul_s)
		if m_ok && t_ok && check_extra_range(mod, d.a, tot) {
			ret_fn := base.Func_Id(mod.extra[d.a + 2 + mul_s])
			if is_valid_func_id(mod, ret_fn) {
				return st.fn_may_touch[u32(ret_fn)]
			}
		}
		return false
	}
	if op == .Perform_Service {
		eff_id, has_eff := find_service_effect_for_node(mod, fn, has_fn, id)
		if !has_eff {
			return true
		}
		matched_any := false
		for h := 1; h < len(mod.handlers); h += 1 {
			hdl := mod.handlers[h]
			if hdl.effect_id != eff_id {
				continue
			}
			matched_any = true
			end, ok := base.checked_add_u32(hdl.clauses_start, u32(hdl.clauses_len))
			if !ok || int(end) > len(mod.handler_clauses) {
				continue
			}
			for c := hdl.clauses_start; c < end; c += 1 {
				cfn := mod.handler_clauses[c].clause_fn
				if is_valid_func_id(mod, cfn) && st.fn_may_touch[u32(cfn)] {
					return true
				}
			}
		}
		return !matched_any
	}
	return false
}

@(private = "file")
mark_try_finally_in_tree :: proc(
	st: ^Sync_Fail_State,
	fn: Core_Func,
	has_fn: bool,
	root: base.Core_Id,
) -> bool {
	mod := st.mod
	if !is_valid_core_id(mod, root) {
		return true
	}
	st.stack[0] = Scan_Frame{node_id = root, child_idx = 0}
	stack_len: u32 = 1
	for stack_len > 0 {
		frame := &st.stack[stack_len - 1]
		cur := frame.node_id
		if frame.child_idx == 0 {
			st.node_may_touch[u32(cur)] = node_direct_sync_fail_with_fns(st, fn, has_fn, cur)
		}
		child, has_child := get_next_child_for_scan(mod, cur, frame.child_idx)
		if has_child {
			frame.child_idx += 1
			if !is_valid_core_id(mod, child) {
				continue
			}
			if stack_len >= MAX_IR_DEPTH {
				return false
			}
			st.stack[stack_len] = Scan_Frame{node_id = child, child_idx = 0}
			stack_len += 1
		} else {
			if mod.ops[u32(cur)] == .Try_Finally {
				mod.flags[u32(cur)] -= {.May_Touch_Sync_Fail}
				cleanup_id := base.Core_Id(mod.data[u32(cur)].b)
				if is_valid_core_id(mod, cleanup_id) && st.node_may_touch[u32(cleanup_id)] {
					mod.flags[u32(cur)] += {.May_Touch_Sync_Fail}
				}
			}
			touched := st.node_may_touch[u32(cur)]
			stack_len -= 1
			if touched && stack_len > 0 {
				parent := st.stack[stack_len - 1].node_id
				st.node_may_touch[u32(parent)] = true
			}
		}
	}
	return true
}

@(private = "file")
propagate_sync_fail_bfs :: proc(st: ^Sync_Fail_State, fn_count: u32) {
	q_head: u32 = 0
	q_tail: u32 = 0
	for f := u32(1); f < fn_count; f += 1 {
		if st.fn_may_touch[f] {
			st.queue[q_tail] = f
			q_tail += 1
		}
	}
	for q_head < q_tail {
		callee := st.queue[q_head]
		q_head += 1
		start := st.rev_head[callee]
		end := st.rev_head[callee + 1]
		for e := start; e < end; e += 1 {
			caller := st.rev_edges[e]
			if !st.fn_may_touch[caller] {
				st.fn_may_touch[caller] = true
				st.queue[q_tail] = caller
				q_tail += 1
			}
		}
	}
}

@(private = "file")
init_sync_fail_state :: proc(
	st: ^Sync_Fail_State,
	mod: ^Core_Module,
	scratch_alloc: mem.Allocator,
) -> (u32, bool) {
	fn_count, f_ok := base.int_to_u32(len(mod.funcs))
	node_count, n_ok := base.int_to_u32(len(mod.ops))
	head_len, h_ok := base.checked_add_u32(fn_count, 1)
	if !f_ok || !n_ok || !h_ok {
		return 0, false
	}
	st^ = Sync_Fail_State{mod = mod}
	ok := true
	st.fn_may_touch, ok = scratch_alloc_slice(scratch_alloc, bool, fn_count)
	if !ok {
		return 0, false
	}
	st.node_may_touch, ok = scratch_alloc_slice(scratch_alloc, bool, node_count)
	if !ok {
		return 0, false
	}
	st.stack, ok = scratch_alloc_slice(scratch_alloc, Scan_Frame, MAX_IR_DEPTH)
	if !ok {
		return 0, false
	}
	st.deg, ok = scratch_alloc_slice(scratch_alloc, u32, fn_count)
	if !ok {
		return 0, false
	}
	st.rev_head, ok = scratch_alloc_slice(scratch_alloc, u32, head_len)
	if !ok {
		return 0, false
	}
	st.rev_cursor, ok = scratch_alloc_slice(scratch_alloc, u32, fn_count)
	if !ok {
		return 0, false
	}
	st.queue, ok = scratch_alloc_slice(scratch_alloc, u32, fn_count)
	if !ok {
		return 0, false
	}
	return fn_count, true
}

@(private = "file")
module_needs_sync_fail_pass :: proc(mod: ^Core_Module) -> bool {
	for i := 1; i < len(mod.externs); i += 1 {
		if extern_touches_sync_fail(mod.externs[i]) {
			return true
		}
	}
	for i := 1; i < len(mod.ops); i += 1 {
		#partial switch mod.ops[i] {
		case .Perform_Fail, .Handle_Scope, .Perform_Service, .Perform_Control,
			.Try_Finally, .Call_Indirect, .Dict_Call, .Call_Extern, .Async_Prim:
			return true
		}
	}
	return false
}

compute_may_touch_sync_fail :: proc(mod: ^Core_Module, scratch_alloc: mem.Allocator) -> bool {
	assert(mod != nil && scratch_alloc.procedure != nil)
	if len(mod.ops) < 1 || len(mod.funcs) < 1 {
		return false
	}
	if !module_needs_sync_fail_pass(mod) {
		for f := 1; f < len(mod.funcs); f += 1 {
			mod.funcs[f].flags -= {.May_Touch_Sync_Fail}
		}
		return true
	}
	st: Sync_Fail_State
	fn_count, init_ok := init_sync_fail_state(&st, mod, scratch_alloc)
	if !init_ok {
		return false
	}
	for f := u32(1); f < fn_count; f += 1 {
		fn := mod.funcs[f]
		if .Is_Extern in fn.flags {
			if fn.extern_idx > 0 && int(fn.extern_idx) < len(mod.externs) {
				st.fn_may_touch[f] = extern_touches_sync_fail(mod.externs[fn.extern_idx])
			}
			continue
		}
		if !scan_func_sync_fail_edges(&st, fn, false) {
			return false
		}
	}
	total_edges: u32 = 0
	for f := u32(0); f < fn_count; f += 1 {
		st.rev_head[f] = total_edges
		st.rev_cursor[f] = total_edges
		next_total, add_ok := base.checked_add_u32(total_edges, st.deg[f])
		if !add_ok {
			return false
		}
		total_edges = next_total
	}
	st.rev_head[fn_count] = total_edges
	edge_ok: bool
	st.rev_edges, edge_ok = scratch_alloc_slice(scratch_alloc, u32, total_edges)
	if !edge_ok {
		return false
	}
	for f := u32(1); f < fn_count; f += 1 {
		fn := mod.funcs[f]
		if !(.Is_Extern in fn.flags) && !scan_func_sync_fail_edges(&st, fn, true) {
			return false
		}
	}
	propagate_sync_fail_bfs(&st, fn_count)
	for f := u32(1); f < fn_count; f += 1 {
		mod.funcs[f].flags -= {.May_Touch_Sync_Fail}
		if st.fn_may_touch[f] {
			mod.funcs[f].flags += {.May_Touch_Sync_Fail}
		}
	}
	for g := 1; g < len(mod.globals); g += 1 {
		if !mark_try_finally_in_tree(&st, Core_Func{}, false, mod.globals[g].init) {
			return false
		}
	}
	for f := u32(1); f < fn_count; f += 1 {
		fn := mod.funcs[f]
		if !(.Is_Extern in fn.flags) && !mark_try_finally_in_tree(&st, fn, true, fn.body) {
			return false
		}
	}
	return true
}

@(private = "file")
Uip_Log_Entry :: struct {
	node_id:       base.Core_Id,
	rel:           u32,
	loop_depth:    u32,
	prev_active:   u32,
	prev_loop_uip: u32,
	revoked:       bool,
}

@(private = "file")
Uip_State_Log :: struct {
	rel:            u32,
	old_prov:       Local_Prov,
	old_def_epoch:  u32,
	old_def_depth:  u32,
	old_uip_head:   u32,
	became_shared:  bool,
	left_uip_head:  u32,
}

@(private = "file")
Uip_Frame :: struct {
	node_id:     base.Core_Id,
	child_idx:   u32,
	log_mark:    u32,
	branch_mark: u32,
	saved_epoch: u32,
	max_epoch:   u32,
}

@(private = "file")
Uip_State :: struct {
	mod:              ^Core_Module,
	fn:               Core_Func,
	stack:            []Uip_Frame,
	stack_len:        u32,
	scan_stack:       []Scan_Frame,
	loop_depth:       u32,
	multi_shot_epoch: u32,
	prov:             []Local_Prov,
	def_epoch:        []u32,
	def_loop_depth:   []u32,
	uip_head:         []u32,
	loop_uip_head:    []u32,
	uip_log:          []Uip_Log_Entry,
	uip_log_len:      u32,
	state_log:        []Uip_State_Log,
	state_log_len:    u32,
	has_multi_shot:   []bool,
}

@(private = "file")
uip_log_local :: proc(st: ^Uip_State, rel: u32) {
	if int(st.state_log_len) < len(st.state_log) {
		st.state_log[st.state_log_len] = Uip_State_Log{
			rel           = rel,
			old_prov      = st.prov[rel],
			old_def_epoch = st.def_epoch[rel],
			old_def_depth = st.def_loop_depth[rel],
			old_uip_head  = st.uip_head[rel],
		}
		st.state_log_len += 1
	}
}

@(private = "file")
uip_prune_revoked_head :: proc(st: ^Uip_State, rel: u32) -> u32 {
	idx := st.uip_head[rel]
	for idx != 0 && st.uip_log[idx].revoked {
		idx = st.uip_log[idx].prev_active
	}
	st.uip_head[rel] = idx
	return idx
}

@(private = "file")
uip_revoke_active :: proc(st: ^Uip_State, rel: u32) {
	idx := uip_prune_revoked_head(st, rel)
	if idx == 0 {
		return
	}
	for idx != 0 {
		entry := &st.uip_log[idx]
		if !entry.revoked {
			entry.revoked = true
			st.mod.flags[u32(entry.node_id)] -= {.Unique_In_Place}
		}
		idx = entry.prev_active
	}
	st.uip_head[rel] = 0
}

@(private = "file")
uip_revoke_loop_entries :: proc(st: ^Uip_State, rel: u32, min_depth: u32) {
	idx := st.loop_uip_head[rel]
	for idx != 0 && st.uip_log[idx].loop_depth >= min_depth {
		entry := &st.uip_log[idx]
		if !entry.revoked {
			entry.revoked = true
			st.mod.flags[u32(entry.node_id)] -= {.Unique_In_Place}
		}
		idx = entry.prev_loop_uip
	}
	st.loop_uip_head[rel] = idx
}

@(private = "file")
uip_demote_if_local :: proc(st: ^Uip_State, expr_id: base.Core_Id) {
	if !is_valid_core_id(st.mod, expr_id) {
		return
	}
	if st.mod.ops[u32(expr_id)] != .Local_Get {
		return
	}
	loc_id := Local_Id(st.mod.data[u32(expr_id)].a)
	rel, ok := is_valid_local_in_func(st.fn, true, loc_id)
	if !ok {
		return
	}
	uip_revoke_active(st, rel)
	if st.loop_depth > st.def_loop_depth[rel] {
		uip_revoke_loop_entries(st, rel, st.def_loop_depth[rel] + 1)
	}
	if st.prov[rel] != .Shared {
		uip_log_local(st, rel)
		st.prov[rel] = .Shared
	}
}

@(private = "file")
uip_try_mark_node :: proc(
	st: ^Uip_State,
	node_id: base.Core_Id,
	base_expr: base.Core_Id,
	siblings_multi_shot: bool,
) -> bool {
	mod := st.mod
	if siblings_multi_shot || !is_valid_core_id(mod, base_expr) {
		return false
	}
	if is_fresh_unique_node(mod, base_expr) {
		mod.flags[u32(node_id)] += {.Unique_In_Place}
		return false
	}
	if mod.ops[u32(base_expr)] != .Local_Get {
		return false
	}
	loc_id := Local_Id(mod.data[u32(base_expr)].a)
	rel, loc_ok := is_valid_local_in_func(st.fn, true, loc_id)
	if !loc_ok {
		return false
	}
	if is_lent_param_in_fn(st.fn, mod, loc_id) {
		return false
	}
	if st.prov[rel] != .Unique_Owned || st.def_epoch[rel] < st.multi_shot_epoch {
		return false
	}
	if uip_prune_revoked_head(st, rel) != 0 {
		uip_revoke_active(st, rel)
		return false
	}
	if int(st.uip_log_len) >= len(st.uip_log) {
		return false
	}
	uip_log_local(st, rel)
	entry_idx := st.uip_log_len
	st.uip_log_len += 1
	prev_loop: u32 = 0
	if st.loop_depth > st.def_loop_depth[rel] {
		prev_loop = st.loop_uip_head[rel]
		st.loop_uip_head[rel] = entry_idx
	}
	st.uip_log[entry_idx] = Uip_Log_Entry{
		node_id       = node_id,
		rel           = rel,
		loop_depth    = st.loop_depth,
		prev_active   = 0,
		prev_loop_uip = prev_loop,
	}
	st.uip_head[rel] = entry_idx
	mod.flags[u32(node_id)] += {.Unique_In_Place}
	return true
}

@(private = "file")
uip_after_assign :: proc(st: ^Uip_State, loc_id: Local_Id, rhs: base.Core_Id) {
	rel, ok := is_valid_local_in_func(st.fn, true, loc_id)
	if !ok {
		return
	}
	uip_log_local(st, rel)
	is_self_uip := false
	if is_valid_core_id(st.mod, rhs) && .Unique_In_Place in st.mod.flags[u32(rhs)] {
		active := uip_prune_revoked_head(st, rel)
		if active != 0 && st.uip_log[active].node_id == rhs {
			is_self_uip = true
		}
	}
	if is_fresh_unique_node(st.mod, rhs) {
		st.prov[rel] = .Unique_Owned
		st.def_epoch[rel] = st.multi_shot_epoch
		if !is_self_uip {
			st.def_loop_depth[rel] = st.loop_depth
		}
	} else {
		uip_demote_if_local(st, rhs)
		st.prov[rel] = .Shared
	}
	st.uip_head[rel] = 0
}

@(private = "file")
uip_finish_branch :: proc(st: ^Uip_State, branch_mark: u32) {
	for i := branch_mark; i < st.state_log_len; i += 1 {
		rel := st.state_log[i].rel
		st.state_log[i].became_shared = st.prov[rel] != .Unique_Owned
		st.state_log[i].left_uip_head = uip_prune_revoked_head(st, rel)
	}
	for i := st.state_log_len; i > branch_mark; i -= 1 {
		e := st.state_log[i - 1]
		st.prov[e.rel] = e.old_prov
		st.def_epoch[e.rel] = e.old_def_epoch
		st.def_loop_depth[e.rel] = e.old_def_depth
		st.uip_head[e.rel] = e.old_uip_head
	}
}

@(private = "file")
uip_chain_active_head :: proc(st: ^Uip_State, rel: u32, branch_head: u32) {
	if branch_head == 0 || st.uip_log[branch_head].revoked {
		return
	}
	cur := uip_prune_revoked_head(st, rel)
	if cur == branch_head {
		return
	}
	if cur == 0 {
		st.uip_head[rel] = branch_head
		return
	}
	if int(st.uip_log_len) >= len(st.uip_log) {
		uip_revoke_active(st, rel)
		idx := branch_head
		for idx != 0 {
			entry := &st.uip_log[idx]
			entry.revoked = true
			st.mod.flags[u32(entry.node_id)] -= {.Unique_In_Place}
			idx = entry.prev_active
		}
		return
	}
	link_idx := st.uip_log_len
	st.uip_log_len += 1
	st.uip_log[link_idx] = Uip_Log_Entry{
		node_id     = st.uip_log[branch_head].node_id,
		rel         = rel,
		loop_depth  = st.uip_log[branch_head].loop_depth,
		prev_active = cur,
	}
	st.uip_head[rel] = link_idx
}

@(private = "file")
uip_join_branches :: proc(st: ^Uip_State, log_mark: u32, max_epoch: u32) {
	end := st.state_log_len
	write_pos := log_mark
	for i := log_mark; i < end; i += 1 {
		e := st.state_log[i]
		need_share := e.became_shared && st.prov[e.rel] == .Unique_Owned
		need_uip := e.left_uip_head != 0 && !st.uip_log[e.left_uip_head].revoked
		if need_share || need_uip {
			st.state_log[write_pos] = Uip_State_Log{
				rel           = e.rel,
				old_prov      = st.prov[e.rel],
				old_def_epoch = st.def_epoch[e.rel],
				old_def_depth = st.def_loop_depth[e.rel],
				old_uip_head  = st.uip_head[e.rel],
			}
			write_pos += 1
			if need_share {
				st.prov[e.rel] = .Shared
			}
			if need_uip {
				uip_chain_active_head(st, e.rel, e.left_uip_head)
			}
		}
	}
	st.state_log_len = write_pos
	st.multi_shot_epoch = max_epoch
}

@(private = "file")
uip_push_node :: proc(st: ^Uip_State, id: base.Core_Id) -> bool {
	if !is_valid_core_id(st.mod, id) {
		return true
	}
	if st.stack_len >= MAX_IR_DEPTH {
		return false
	}
	st.stack[st.stack_len] = Uip_Frame{node_id = id, child_idx = 0}
	st.stack_len += 1
	return true
}

@(private = "file")
uip_step_record_update :: proc(st: ^Uip_State, frame: ^Uip_Frame) -> bool {
	mod := st.mod
	id := frame.node_id
	d := mod.data[u32(id)]
	mul_slots, m_ok := base.checked_mul_u32(d.b, 3)
	total, t_ok := base.checked_add_u32(1, mul_slots)
	if !m_ok || !t_ok || !check_extra_range(mod, d.a, total) {
		st.stack_len -= 1
		return true
	}
	if frame.child_idx < d.b {
		val := base.Core_Id(mod.extra[d.a + 1 + frame.child_idx * 3 + 2])
		frame.child_idx += 1
		uip_demote_if_local(st, val)
		return uip_push_node(st, val)
	}
	if frame.child_idx == d.b {
		frame.child_idx += 1
		sib_ms := false
		for i := u32(0); i < d.b; i += 1 {
			v := base.Core_Id(mod.extra[d.a + 1 + i * 3 + 2])
			if len(st.has_multi_shot) > 0 && is_valid_core_id(mod, v) && st.has_multi_shot[u32(v)] {
				sib_ms = true
			}
		}
		base_expr := base.Core_Id(mod.extra[d.a])
		if uip_try_mark_node(st, id, base_expr, sib_ms) {
			st.stack_len -= 1
			return true
		}
		return uip_push_node(st, base_expr)
	}
	st.stack_len -= 1
	return true
}

@(private = "file")
uip_step_list_set :: proc(st: ^Uip_State, frame: ^Uip_Frame) -> bool {
	mod := st.mod
	id := frame.node_id
	d := mod.data[u32(id)]
	if !check_extra_range(mod, d.a, 3) {
		st.stack_len -= 1
		return true
	}
	if frame.child_idx == 0 {
		frame.child_idx = 1
		return uip_push_node(st, base.Core_Id(mod.extra[d.a + 1]))
	}
	if frame.child_idx == 1 {
		frame.child_idx = 2
		val := base.Core_Id(mod.extra[d.a + 2])
		uip_demote_if_local(st, val)
		return uip_push_node(st, val)
	}
	if frame.child_idx == 2 {
		frame.child_idx = 3
		idx_e := base.Core_Id(mod.extra[d.a + 1])
		val_e := base.Core_Id(mod.extra[d.a + 2])
		sib_ms := len(st.has_multi_shot) > 0 &&
			((is_valid_core_id(mod, idx_e) && st.has_multi_shot[u32(idx_e)]) ||
				(is_valid_core_id(mod, val_e) && st.has_multi_shot[u32(val_e)]))
		base_expr := base.Core_Id(mod.extra[d.a])
		if uip_try_mark_node(st, id, base_expr, sib_ms) {
			st.stack_len -= 1
			return true
		}
		return uip_push_node(st, base_expr)
	}
	st.stack_len -= 1
	return true
}

@(private = "file")
uip_step_list_push :: proc(st: ^Uip_State, frame: ^Uip_Frame) -> bool {
	mod := st.mod
	id := frame.node_id
	d := mod.data[u32(id)]
	if !check_extra_range(mod, d.a, 3) || mod.extra[d.a] != 2 {
		st.stack_len -= 1
		return true
	}
	if frame.child_idx == 0 {
		frame.child_idx = 1
		val := base.Core_Id(mod.extra[d.a + 2])
		uip_demote_if_local(st, val)
		return uip_push_node(st, val)
	}
	if frame.child_idx == 1 {
		frame.child_idx = 2
		val_e := base.Core_Id(mod.extra[d.a + 2])
		sib_ms := len(st.has_multi_shot) > 0 &&
			(is_valid_core_id(mod, val_e) && st.has_multi_shot[u32(val_e)])
		base_expr := base.Core_Id(mod.extra[d.a + 1])
		if uip_try_mark_node(st, id, base_expr, sib_ms) {
			st.stack_len -= 1
			return true
		}
		return uip_push_node(st, base_expr)
	}
	st.stack_len -= 1
	return true
}

@(private = "file")
uip_step_if_branch :: proc(st: ^Uip_State, frame: ^Uip_Frame) -> bool {
	mod := st.mod
	d := mod.data[u32(frame.node_id)]
	if !check_extra_range(mod, d.a, 3) {
		st.stack_len -= 1
		return true
	}
	if frame.child_idx == 0 {
		frame.child_idx = 1
		return uip_push_node(st, base.Core_Id(mod.extra[d.a]))
	}
	if frame.child_idx == 1 {
		frame.log_mark = st.state_log_len
		frame.branch_mark = st.state_log_len
		frame.saved_epoch = st.multi_shot_epoch
		frame.max_epoch = st.multi_shot_epoch
		frame.child_idx = 2
		return uip_push_node(st, base.Core_Id(mod.extra[d.a + 1]))
	}
	if frame.child_idx == 2 {
		if st.multi_shot_epoch > frame.max_epoch {
			frame.max_epoch = st.multi_shot_epoch
		}
		uip_finish_branch(st, frame.branch_mark)
		st.multi_shot_epoch = frame.saved_epoch
		else_id := base.Core_Id(mod.extra[d.a + 2])
		frame.child_idx = 3
		if else_id != base.INVALID_CORE {
			frame.branch_mark = st.state_log_len
			return uip_push_node(st, else_id)
		}
		uip_join_branches(st, frame.log_mark, frame.max_epoch)
		st.stack_len -= 1
		return true
	}
	if st.multi_shot_epoch > frame.max_epoch {
		frame.max_epoch = st.multi_shot_epoch
	}
	uip_finish_branch(st, frame.branch_mark)
	uip_join_branches(st, frame.log_mark, frame.max_epoch)
	st.stack_len -= 1
	return true
}

@(private = "file")
uip_step_switch :: proc(st: ^Uip_State, frame: ^Uip_Frame) -> bool {
	mod := st.mod
	op := mod.ops[u32(frame.node_id)]
	d := mod.data[u32(frame.node_id)]
	stride: u32 = 3 if op == .Switch_Str else 2
	mul_s, m_ok := base.checked_mul_u32(d.b, stride)
	tot, t_ok := base.checked_add_u32(2, mul_s)
	if !m_ok || !t_ok || !check_extra_range(mod, d.a, tot) {
		st.stack_len -= 1
		return true
	}
	if frame.child_idx == 0 {
		frame.child_idx = 1
		return uip_push_node(st, base.Core_Id(mod.extra[d.a]))
	}
	if frame.child_idx == 1 {
		frame.log_mark = st.state_log_len
		frame.saved_epoch = st.multi_shot_epoch
		frame.max_epoch = st.multi_shot_epoch
	} else {
		if st.multi_shot_epoch > frame.max_epoch {
			frame.max_epoch = st.multi_shot_epoch
		}
		uip_finish_branch(st, frame.branch_mark)
		st.multi_shot_epoch = frame.saved_epoch
	}
	arm_idx := frame.child_idx - 1
	if arm_idx < d.b {
		frame.branch_mark = st.state_log_len
		frame.child_idx += 1
		return uip_push_node(st, base.Core_Id(mod.extra[d.a + 2 + arm_idx * stride + stride - 1]))
	}
	if arm_idx == d.b {
		frame.child_idx += 1
		def_id := base.Core_Id(mod.extra[d.a + 1])
		if def_id != base.INVALID_CORE {
			frame.branch_mark = st.state_log_len
			return uip_push_node(st, def_id)
		}
	}
	uip_join_branches(st, frame.log_mark, frame.max_epoch)
	st.stack_len -= 1
	return true
}

@(private = "file")
uip_enter_loop :: proc(st: ^Uip_State, frame: ^Uip_Frame, body: base.Core_Id) -> bool {
	st.loop_depth += 1
	if len(st.has_multi_shot) > 0 && st.has_multi_shot[u32(frame.node_id)] {
		st.multi_shot_epoch += 1
	}
	frame.log_mark = st.state_log_len
	return uip_push_node(st, body)
}

@(private = "file")
uip_exit_loop :: proc(st: ^Uip_State, frame: ^Uip_Frame) {
	for i := frame.log_mark; i < st.state_log_len; i += 1 {
		rel := st.state_log[i].rel
		if st.def_loop_depth[rel] < st.loop_depth {
			if uip_prune_revoked_head(st, rel) != 0 {
				uip_revoke_active(st, rel)
			}
			if st.prov[rel] != .Unique_Owned {
				uip_revoke_loop_entries(st, rel, st.loop_depth)
			}
		}
	}
	st.loop_depth -= 1
	st.stack_len -= 1
}

@(private = "file")
uip_step_for_range_or_each :: proc(
	st: ^Uip_State,
	frame: ^Uip_Frame,
	is_range: bool,
) -> bool {
	mod := st.mod
	d := mod.data[u32(frame.node_id)]
	req: u32 = 4 if is_range else 3
	if !check_extra_range(mod, d.a, req) {
		st.stack_len -= 1
		return true
	}
	pre_children: u32 = 2 if is_range else 1
	if frame.child_idx < pre_children {
		c := base.Core_Id(mod.extra[d.a + 1 + frame.child_idx])
		frame.child_idx += 1
		return uip_push_node(st, c)
	}
	if frame.child_idx == pre_children {
		if rel, ok := is_valid_local_in_func(st.fn, true, Local_Id(mod.extra[d.a])); ok {
			uip_log_local(st, rel)
			st.prov[rel] = .Shared
			st.uip_head[rel] = 0
		}
		frame.child_idx = pre_children + 1
		return uip_enter_loop(st, frame, base.Core_Id(mod.extra[d.a + 1 + pre_children]))
	}
	uip_exit_loop(st, frame)
	return true
}

@(private = "file")
uip_step_loops :: proc(st: ^Uip_State, frame: ^Uip_Frame) -> bool {
	mod := st.mod
	op := mod.ops[u32(frame.node_id)]
	d := mod.data[u32(frame.node_id)]
	switch op {
	case .Loop_While:
		if frame.child_idx == 0 {
			frame.child_idx = 1
			return uip_push_node(st, base.Core_Id(d.a))
		}
		if frame.child_idx == 1 {
			frame.child_idx = 2
			return uip_enter_loop(st, frame, base.Core_Id(d.b))
		}
		uip_exit_loop(st, frame)
	case .Loop_For_Range:
		return uip_step_for_range_or_each(st, frame, true)
	case .Loop_For_Each:
		return uip_step_for_range_or_each(st, frame, false)
	case .Loop_Infinite:
		if frame.child_idx == 0 {
			frame.child_idx = 1
			return uip_enter_loop(st, frame, base.Core_Id(d.a))
		}
		uip_exit_loop(st, frame)
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New,
		.Record_Get, .Record_Update, .Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get,
		.Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_None,
		.Option_Some,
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
	return true
}

@(private = "file")
op_aliases_child :: proc(op: Core_Op, child_idx: u32) -> bool {
	switch op {
	case .Record_New, .Tuple_New, .List_New, .Variant_New, .Map_New, .Record_Extend,
		.Map_Set, .Option_Some, .Ref_New, .Closure_New, .Handler_New, .Call_Direct,
		.Call_Extern, .Perform_Service, .Perform_Control, .Resume_Cont, .Async_Prim:
		return true
	case .Ref_Set, .Variant_Field_Set:
		return child_idx == 1
	case .Call_Indirect, .Dict_Call:
		return child_idx > 0
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_Get,
		.Record_Update, .Record_Restrict, .Tuple_Get, .Variant_Tag, .Variant_Field,
		.Option_None, .Option_Is_Some, .Option_Unwrap, .List_Get, .List_Set, .List_Len,
		.List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_Get, .Map_Op, .String_Op,
		.Bytes_Op, .Ref_Get, .Range_New, .Seq, .Let_Bind, .If_Branch, .Switch_Tag,
		.Switch_Int, .Switch_Str, .Loop_While, .Loop_For_Range, .Loop_For_Each,
		.Loop_Infinite, .Break_Loop, .Continue_Loop, .Return_Val, .Labeled_Block,
		.Labeled_Break, .Try_Finally, .Drop_Affine, .Defect_Trap, .Dict_Make, .Handle_Scope,
		.Perform_Fail, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag, .Print_Val,
		.Assert_Cond, .Assert_Eq:
		return false
	}
	unreachable()
}

@(private = "file")
uip_step_generic :: proc(st: ^Uip_State, frame: ^Uip_Frame) -> bool {
	mod := st.mod
	id := frame.node_id
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	if op == .Local_Get {
		if rel, ok := is_valid_local_in_func(st.fn, true, Local_Id(d.a)); ok {
			uip_revoke_active(st, rel)
		}
		st.stack_len -= 1
		return true
	}
	if op == .Continue_Loop && st.loop_depth > 0 {
		for r := u32(0); r < u32(st.fn.locals_len); r += 1 {
			if st.def_loop_depth[r] < st.loop_depth && uip_prune_revoked_head(st, r) != 0 {
				uip_revoke_active(st, r)
			}
		}
		st.stack_len -= 1
		return true
	}
	if op == .Local_Set || op == .Let_Bind {
		if frame.child_idx == 0 {
			frame.child_idx = 1
			return uip_push_node(st, base.Core_Id(d.b))
		}
		uip_after_assign(st, Local_Id(d.a), base.Core_Id(d.b))
		st.stack_len -= 1
		return true
	}
	child, has_child := get_next_child_for_scan(mod, id, frame.child_idx)
	if has_child {
		c_idx := frame.child_idx
		frame.child_idx += 1
		if op_aliases_child(op, c_idx) {
			uip_demote_if_local(st, child)
		}
		return uip_push_node(st, child)
	}
	if node_is_direct_multi_shot(mod, id) ||
		((op == .Perform_Control || op == .Resume_Cont) && .Multi_Shot in st.fn.effect_flags) {
		st.multi_shot_epoch += 1
	}
	st.stack_len -= 1
	return true
}

@(private = "file")
scan_uip_multi_shot :: proc(st: ^Uip_State, root: base.Core_Id) -> bool {
	mod := st.mod
	if !is_valid_core_id(mod, root) {
		return true
	}
	st.scan_stack[0] = Scan_Frame{node_id = root, child_idx = 0}
	stack_len: u32 = 1
	for stack_len > 0 {
		frame := &st.scan_stack[stack_len - 1]
		cur := frame.node_id
		if frame.child_idx == 0 {
			st.has_multi_shot[u32(cur)] = node_is_direct_multi_shot(mod, cur)
		}
		child, has_child := get_next_child_for_scan(mod, cur, frame.child_idx)
		if has_child {
			frame.child_idx += 1
			if !is_valid_core_id(mod, child) {
				continue
			}
			if stack_len >= MAX_IR_DEPTH {
				return false
			}
			st.scan_stack[stack_len] = Scan_Frame{node_id = child, child_idx = 0}
			stack_len += 1
		} else {
			ms := st.has_multi_shot[u32(cur)]
			stack_len -= 1
			if ms && stack_len > 0 {
				parent := st.scan_stack[stack_len - 1].node_id
				st.has_multi_shot[u32(parent)] = true
			}
		}
	}
	return true
}

@(private = "file")
run_uip_on_func :: proc(st: ^Uip_State, fn: Core_Func) -> bool {
	st.fn = fn
	if len(st.has_multi_shot) > 0 && !scan_uip_multi_shot(st, fn.body) {
		return false
	}
	for i := u32(0); i < u32(fn.locals_len); i += 1 {
		loc_idx := fn.locals_start + i
		st.def_epoch[i] = 0
		st.def_loop_depth[i] = 0
		st.uip_head[i] = 0
		st.loop_uip_head[i] = 0
		if loc_idx >= fn.params_start && loc_idx < fn.params_start + u32(fn.params_len) {
			st.prov[i] = .Unique_Owned if st.mod.locals[loc_idx].ownership == .Sink else .Shared
		} else if loc_idx >= fn.cap_params_start &&
			loc_idx < fn.cap_params_start + u32(fn.cap_params_len) {
			st.prov[i] = .Shared
		} else {
			st.prov[i] = .Uninit
		}
	}
	st.stack_len = 0
	st.loop_depth = 0
	st.multi_shot_epoch = 0
	st.uip_log_len = 1
	st.state_log_len = 0
	if !uip_push_node(st, fn.body) {
		return false
	}
	for st.stack_len > 0 {
		frame := &st.stack[st.stack_len - 1]
		op := st.mod.ops[u32(frame.node_id)]
		ok: bool
		switch op {
		case .Record_Update:
			ok = uip_step_record_update(st, frame)
		case .List_Set:
			ok = uip_step_list_set(st, frame)
		case .List_Op:
			is_push := List_Prim_Kind(st.mod.data[u32(frame.node_id)].b) == .Push
			ok = uip_step_list_push(st, frame) if is_push else uip_step_generic(st, frame)
		case .If_Branch:
			ok = uip_step_if_branch(st, frame)
		case .Switch_Tag, .Switch_Int, .Switch_Str:
			ok = uip_step_switch(st, frame)
		case .Loop_While, .Loop_For_Range, .Loop_For_Each, .Loop_Infinite:
			ok = uip_step_loops(st, frame)
		case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
			.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
			.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New,
			.Record_Get, .Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get, .Variant_New,
			.Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_None, .Option_Some,
			.Option_Is_Some,
			.Option_Unwrap, .List_New, .List_Get, .List_Len, .List_Concat, .List_Slice,
			.Vector_Op, .Map_New, .Map_Get, .Map_Set, .Map_Op, .String_Op, .Bytes_Op,
			.Ref_New, .Ref_Get, .Ref_Set, .Range_New, .Seq, .Let_Bind, .Break_Loop,
			.Continue_Loop, .Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally,
			.Drop_Affine, .Defect_Trap, .Closure_New, .Call_Direct, .Call_Indirect, .Call_Extern,
			.Dict_Make, .Dict_Call, .Handler_New, .Handle_Scope, .Perform_Service, .Perform_Fail,
			.Perform_Control, .Resume_Cont, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag,
			.Async_Prim, .Print_Val, .Assert_Cond, .Assert_Eq:
			ok = uip_step_generic(st, frame)
		}
		if !ok {
			return false
		}
	}
	return true
}

@(private = "file")
compute_uip_log_caps :: proc(
	mod: ^Core_Module,
	node_count: u32,
	max_locals: u32,
) -> (u32, u32, bool) {
	uip_cap, u_ok := base.checked_mul_u32(node_count, 6)
	log_cap, l_ok := base.checked_mul_u32(node_count, 4)
	if !u_ok || !l_ok {
		return 0, 0, false
	}
	if len(mod.funcs) > 4 {
		est := max(u32(1024), max_locals * 32)
		uip_cap = min(uip_cap, est)
		log_cap = min(log_cap, est)
	}
	return max(uip_cap, u32(64)), max(log_cap, u32(64)), true
}

@(private = "file")
init_uip_state :: proc(
	st: ^Uip_State,
	mod: ^Core_Module,
	scratch_alloc: mem.Allocator,
) -> bool {
	node_count, n_ok := base.int_to_u32(len(mod.ops))
	if !n_ok {
		return false
	}
	max_locals: u32 = 0
	for i := 1; i < len(mod.funcs); i += 1 {
		if u32(mod.funcs[i].locals_len) > max_locals {
			max_locals = u32(mod.funcs[i].locals_len)
		}
	}
	uip_cap, log_cap, cap_ok := compute_uip_log_caps(mod, node_count, max_locals)
	if !cap_ok {
		return false
	}
	st^ = Uip_State{mod = mod}
	ok := true
	st.stack, ok = scratch_alloc_slice(scratch_alloc, Uip_Frame, MAX_IR_DEPTH)
	if !ok {
		return false
	}
	st.scan_stack, ok = scratch_alloc_slice(scratch_alloc, Scan_Frame, MAX_IR_DEPTH)
	if !ok {
		return false
	}
	if module_has_any_multi_shot(mod) {
		st.has_multi_shot, ok = scratch_alloc_slice(scratch_alloc, bool, node_count)
		if !ok {
			return false
		}
	}
	st.uip_log, ok = scratch_alloc_slice(scratch_alloc, Uip_Log_Entry, uip_cap)
	if !ok {
		return false
	}
	st.state_log, ok = scratch_alloc_slice(scratch_alloc, Uip_State_Log, log_cap)
	if !ok {
		return false
	}
	st.prov, ok = scratch_alloc_slice(scratch_alloc, Local_Prov, max_locals)
	if !ok {
		return false
	}
	st.def_epoch, ok = scratch_alloc_slice(scratch_alloc, u32, max_locals)
	if !ok {
		return false
	}
	st.def_loop_depth, ok = scratch_alloc_slice(scratch_alloc, u32, max_locals)
	if !ok {
		return false
	}
	st.uip_head, ok = scratch_alloc_slice(scratch_alloc, u32, max_locals)
	if !ok {
		return false
	}
	st.loop_uip_head, ok = scratch_alloc_slice(scratch_alloc, u32, max_locals)
	return ok
}

@(private = "file")
module_needs_uip_scan :: proc(mod: ^Core_Module) -> bool {
	any_fn := false
	for i := 1; i < len(mod.funcs); i += 1 {
		fn := mod.funcs[i]
		if !(.Is_Extern in fn.flags) && fn.body != base.INVALID_CORE && !fn.no_uip_ops {
			any_fn = true
			break
		}
	}
	if !any_fn {
		return false
	}
	for i := 1; i < len(mod.ops); i += 1 {
		op := mod.ops[i]
		if op == .Record_Update || op == .List_Set ||
			(op == .List_Op && List_Prim_Kind(mod.data[i].b) == .Push) {
			return true
		}
	}
	return false
}

compute_uniqueness_flags :: proc(mod: ^Core_Module, scratch_alloc: mem.Allocator) -> bool {
	assert(mod != nil)
	assert(scratch_alloc.procedure != nil)
	if len(mod.ops) < 1 || len(mod.funcs) < 1 {
		return false
	}
	for i := 1; i < len(mod.flags); i += 1 {
		mod.flags[i] -= {.Unique_In_Place}
	}
	if !module_needs_uip_scan(mod) {
		_, probe_ok := scratch_alloc_slice(scratch_alloc, u8, 1)
		return probe_ok
	}
	st: Uip_State
	if !init_uip_state(&st, mod, scratch_alloc) {
		return false
	}
	for i := 1; i < len(mod.funcs); i += 1 {
		fn := mod.funcs[i]
		if .Is_Extern in fn.flags || fn.body == base.INVALID_CORE || fn.no_uip_ops {
			continue
		}
		if !run_uip_on_func(&st, fn) {
			return false
		}
	}
	return true
}

MAX_EXACT_LOOP_TRIPS       :: u32(64)
MAX_INTERPROC_RANGE_ROUNDS :: u32(6)

@(private = "file")
Range_Log_Entry :: struct {
	rel:       u32,
	old_range: Int_Range,
	end_range: Int_Range,
}

@(private = "file")
Range_Frame :: struct {
	node_id:      base.Core_Id,
	child_idx:    u32,
	log_mark:     u32,
	branch_mark:  u32,
	body_mark:    u32,
	iter_count:   u32,
	exact_trips:  u32,
	iter_rel:     u32,
	has_iter_rel: bool,
	has_break:    bool,
}

@(private = "file")
Range_State :: struct {
	mod:               ^Core_Module,
	fn:                Core_Func,
	has_fn:            bool,
	ranges:            []Int_Range,
	local_ranges:      []Int_Range,
	branch_acc:        []Int_Range,
	branch_writes:     []u32,
	branch_seen:       []u32,
	seen_stamp:        u32,
	range_log:         []Range_Log_Entry,
	range_log_len:     u32,
	stack:             []Range_Frame,
	stack_len:         u32,
	fuel:              u32,
	fn_escaping:       []bool,
	fn_called_direct:  []bool,
	fn_active:         []bool,
	fn_seen_active:    []bool,
	fn_dirty:          []bool,
	fn_param_off:      []u32,
	cur_param_ranges:  []Int_Range,
	seen_param_ranges: []Int_Range,
	fn_ret_ranges:     []Int_Range,
	cur_fn_ret:        Int_Range,
	record_calls:      bool,
}

@(private = "file")
is_int_type :: proc(mod: ^Core_Module, ty_id: base.Type_Id) -> bool {
	if !is_valid_type_id(mod, ty_id) {
		return false
	}
	return mod.types_table[u32(ty_id)].kind == .Int
}

@(private = "file")
is_int_node :: proc(mod: ^Core_Module, id: base.Core_Id) -> bool {
	if !is_valid_core_id(mod, id) {
		return false
	}
	return is_int_type(mod, mod.types[u32(id)])
}

@(private = "file")
int_range_widen :: proc(old_r: Int_Range, cur_r: Int_Range) -> Int_Range {
	if !is_range_known(old_r) {
		return cur_r
	}
	if !is_range_known(cur_r) {
		return old_r
	}
	lo := min(i64) if cur_r.min_i64 < old_r.min_i64 else old_r.min_i64
	hi := max(i64) if cur_r.max_i64 > old_r.max_i64 else old_r.max_i64
	return Int_Range{min_i64 = lo, max_i64 = hi}
}

@(private = "file")
int_range_intersect :: proc(a: Int_Range, b: Int_Range) -> Int_Range {
	if !is_range_known(a) {
		return b
	}
	if !is_range_known(b) {
		return a
	}
	lo := max(a.min_i64, b.min_i64)
	hi := min(a.max_i64, b.max_i64)
	if lo > hi {
		return a
	}
	return Int_Range{min_i64 = lo, max_i64 = hi}
}

@(private = "file")
int_range_add_trapping :: proc(a: Int_Range, b: Int_Range) -> Int_Range {
	lo, ok1 := base.checked_add_i64(a.min_i64, b.min_i64)
	hi, ok2 := base.checked_add_i64(a.max_i64, b.max_i64)
	if !ok1 && b.min_i64 > 0 {
		return int_range_full()
	}
	if !ok2 && b.max_i64 < 0 {
		return int_range_full()
	}
	res_lo := lo if ok1 else min(i64)
	res_hi := hi if ok2 else max(i64)
	if res_lo > res_hi {
		return int_range_full()
	}
	return Int_Range{min_i64 = res_lo, max_i64 = res_hi}
}

@(private = "file")
int_range_sub_trapping :: proc(a: Int_Range, b: Int_Range) -> Int_Range {
	lo, ok1 := base.checked_sub_i64(a.min_i64, b.max_i64)
	hi, ok2 := base.checked_sub_i64(a.max_i64, b.min_i64)
	if !ok1 && b.max_i64 < 0 {
		return int_range_full()
	}
	if !ok2 && b.min_i64 > 0 {
		return int_range_full()
	}
	res_lo := lo if ok1 else min(i64)
	res_hi := hi if ok2 else max(i64)
	if res_lo > res_hi {
		return int_range_full()
	}
	return Int_Range{min_i64 = res_lo, max_i64 = res_hi}
}

@(private = "file")
int_range_mul :: proc(a: Int_Range, b: Int_Range) -> Int_Range {
	p0, ok0 := base.checked_mul_i64(a.min_i64, b.min_i64)
	p1, ok1 := base.checked_mul_i64(a.min_i64, b.max_i64)
	p2, ok2 := base.checked_mul_i64(a.max_i64, b.min_i64)
	p3, ok3 := base.checked_mul_i64(a.max_i64, b.max_i64)
	if !ok0 || !ok1 || !ok2 || !ok3 {
		return int_range_full()
	}
	lo := min(min(p0, p1), min(p2, p3))
	hi := max(max(p0, p1), max(p2, p3))
	return Int_Range{min_i64 = lo, max_i64 = hi}
}

@(private = "file")
int_range_div_or_rem :: proc(op: Core_Bin_Op, a: Int_Range, b: Int_Range) -> Int_Range {
	if op == .Div_Int {
		if b.min_i64 <= 0 && b.max_i64 >= 0 {
			return int_range_full()
		}
		q0, ok0 := base.checked_div_i64(a.min_i64, b.min_i64)
		q1, ok1 := base.checked_div_i64(a.min_i64, b.max_i64)
		q2, ok2 := base.checked_div_i64(a.max_i64, b.min_i64)
		q3, ok3 := base.checked_div_i64(a.max_i64, b.max_i64)
		if !ok0 || !ok1 || !ok2 || !ok3 {
			return int_range_full()
		}
		lo := min(min(q0, q1), min(q2, q3))
		hi := max(max(q0, q1), max(q2, q3))
		return Int_Range{min_i64 = lo, max_i64 = hi}
	}
	if b.min_i64 <= 0 {
		return int_range_full()
	}
	bound := b.max_i64 - 1
	if a.min_i64 >= 0 {
		return Int_Range{min_i64 = 0, max_i64 = min(a.max_i64, bound)}
	}
	neg_b, ok := base.checked_neg_i64(bound)
	if !ok {
		return int_range_full()
	}
	if a.max_i64 <= 0 {
		return Int_Range{min_i64 = max(a.min_i64, neg_b), max_i64 = 0}
	}
	return Int_Range{min_i64 = neg_b, max_i64 = bound}
}

@(private = "file")
bit_mask_upper :: proc(v: i64) -> i64 {
	assert(v >= 0)
	u := u64(v)
	u |= u >> 1
	u |= u >> 2
	u |= u >> 4
	u |= u >> 8
	u |= u >> 16
	u |= u >> 32
	if u > u64(max(i64)) {
		return max(i64)
	}
	return i64(u)
}

@(private = "file")
eval_bin_int_bitwise :: proc(op: Core_Bin_Op, a: Int_Range, b: Int_Range) -> Int_Range {
	switch op {
	case .Bit_And:
		if a.min_i64 >= 0 && b.min_i64 >= 0 {
			return Int_Range{min_i64 = 0, max_i64 = min(a.max_i64, b.max_i64)}
		}
		if b.min_i64 >= 0 {
			return Int_Range{min_i64 = 0, max_i64 = b.max_i64}
		}
		if a.min_i64 >= 0 {
			return Int_Range{min_i64 = 0, max_i64 = a.max_i64}
		}
		return int_range_full()
	case .Bit_Or, .Bit_Xor:
		if a.min_i64 == a.max_i64 && b.min_i64 == b.max_i64 {
			v := (a.min_i64 | b.min_i64) if op == .Bit_Or else (a.min_i64 ~ b.min_i64)
			return int_range_const(v)
		}
		if a.min_i64 >= 0 && b.min_i64 >= 0 {
			return Int_Range{
				min_i64 = 0,
				max_i64 = bit_mask_upper(max(a.max_i64, b.max_i64)),
			}
		}
		return int_range_full()
	case .Shr:
		if b.min_i64 == b.max_i64 {
			s := u64(b.min_i64) & 63
			return Int_Range{min_i64 = a.min_i64 >> s, max_i64 = a.max_i64 >> s}
		}
		return int_range_full()
	case .Ushr:
		if b.min_i64 == b.max_i64 {
			s := u64(b.min_i64) & 63
			if s == 0 {
				return a
			}
			if a.min_i64 >= 0 {
				return Int_Range{
					min_i64 = i64(u64(a.min_i64) >> s),
					max_i64 = i64(u64(a.max_i64) >> s),
					}
			}
			return Int_Range{min_i64 = 0, max_i64 = i64(max(u64) >> s)}
		}
		return int_range_full()
	case .Shl:
		if b.min_i64 == b.max_i64 {
			s := u64(b.min_i64) & 63
			if s == 0 {
				return a
			}
			if s < 63 {
				factor := i64(u64(1) << s)
				return int_range_mul(a, int_range_const(factor))
			}
		}
		return int_range_full()
	case .Add_Int, .Sub_Int, .Mul_Int, .Div_Int, .Rem_Int, .Add_Wrap, .Sub_Wrap, .Mul_Wrap,
		.Add_Float, .Sub_Float, .Mul_Float, .Div_Float, .Rem_Float, .Eq_Prim, .Neq_Prim, .Ref_Eq,
		.Lt_Int, .Lte_Int, .Gt_Int, .Gte_Int, .Lt_Float, .Lte_Float, .Gt_Float, .Gte_Float,
		.Lt_Str, .Lte_Str, .Gt_Str, .Gte_Str, .And_Bool, .Or_Bool:
		return int_range_full()
	}
	unreachable()
}

@(private = "file")
eval_bin_int_range :: proc(op: Core_Bin_Op, a: Int_Range, b: Int_Range) -> Int_Range {
	if !is_range_known(a) || !is_range_known(b) {
		return int_range_full()
	}
	switch op {
	case .Add_Int:
		return int_range_add_trapping(a, b)
	case .Sub_Int:
		return int_range_sub_trapping(a, b)
	case .Mul_Int, .Mul_Wrap:
		return int_range_mul(a, b)
	case .Div_Int, .Rem_Int:
		return int_range_div_or_rem(op, a, b)
	case .Add_Wrap:
		lo, ok1 := base.checked_add_i64(a.min_i64, b.min_i64)
		hi, ok2 := base.checked_add_i64(a.max_i64, b.max_i64)
		if ok1 && ok2 {
			return Int_Range{min_i64 = lo, max_i64 = hi}
		}
		return int_range_full()
	case .Sub_Wrap:
		lo, ok1 := base.checked_sub_i64(a.min_i64, b.max_i64)
		hi, ok2 := base.checked_sub_i64(a.max_i64, b.min_i64)
		if ok1 && ok2 {
			return Int_Range{min_i64 = lo, max_i64 = hi}
		}
		return int_range_full()
	case .Bit_And, .Bit_Or, .Bit_Xor, .Shl, .Shr, .Ushr:
		return eval_bin_int_bitwise(op, a, b)
	case .Add_Float, .Sub_Float, .Mul_Float, .Div_Float, .Rem_Float, .Eq_Prim, .Neq_Prim, .Ref_Eq,
		.Lt_Int, .Lte_Int, .Gt_Int, .Gte_Int, .Lt_Float, .Lte_Float, .Gt_Float, .Gte_Float,
		.Lt_Str, .Lte_Str, .Gt_Str, .Gte_Str, .And_Bool, .Or_Bool:
		return int_range_full()
	}
	unreachable()
}

@(private = "file")
range_set_local :: proc(st: ^Range_State, rel: u32, r: Int_Range) {
	if int(st.range_log_len) < len(st.range_log) {
		st.range_log[st.range_log_len] = Range_Log_Entry{
			rel       = rel,
			old_range = st.local_ranges[rel],
		}
		st.range_log_len += 1
	}
	st.local_ranges[rel] = r
}

@(private = "file")
refine_cmp_against :: proc(
	st: ^Range_State,
	rel: u32,
	op: Core_Bin_Op,
	other: Int_Range,
	truth: bool,
) {
	if !is_range_known(other) {
		return
	}
	cur := st.local_ranges[rel]
	if !is_range_known(cur) {
		cur = int_range_full()
	}
	bound := int_range_full()
	eff_op := op
	if !truth {
		switch op {
		case .Lt_Int:
			eff_op = .Gte_Int
		case .Lte_Int:
			eff_op = .Gt_Int
		case .Gt_Int:
			eff_op = .Lte_Int
		case .Gte_Int:
			eff_op = .Lt_Int
		case .Eq_Prim:
			eff_op = .Neq_Prim
		case .Neq_Prim:
			eff_op = .Eq_Prim
		case .Add_Int, .Sub_Int, .Mul_Int, .Div_Int, .Rem_Int, .Add_Wrap, .Sub_Wrap, .Mul_Wrap,
			.Add_Float, .Sub_Float, .Mul_Float, .Div_Float, .Rem_Float, .Bit_Or, .Bit_Xor,
			.Bit_And, .Shl, .Shr, .Ushr, .Lt_Float, .Lte_Float, .Gt_Float, .Gte_Float,
			.Lt_Str, .Lte_Str, .Gt_Str, .Gte_Str, .And_Bool, .Or_Bool, .Ref_Eq:
			return
		}
	}
	switch eff_op {
	case .Lt_Int:
		if hi, ok := base.checked_sub_i64(other.max_i64, 1); ok {
			bound = Int_Range{min_i64 = min(i64), max_i64 = hi}
		}
	case .Lte_Int:
		bound = Int_Range{min_i64 = min(i64), max_i64 = other.max_i64}
	case .Gt_Int:
		if lo, ok := base.checked_add_i64(other.min_i64, 1); ok {
			bound = Int_Range{min_i64 = lo, max_i64 = max(i64)}
		}
	case .Gte_Int:
		bound = Int_Range{min_i64 = other.min_i64, max_i64 = max(i64)}
	case .Eq_Prim:
		bound = other
	case .Neq_Prim, .Ref_Eq, .Add_Int, .Sub_Int, .Mul_Int, .Div_Int, .Rem_Int, .Add_Wrap, .Sub_Wrap,
		.Mul_Wrap, .Add_Float, .Sub_Float, .Mul_Float, .Div_Float, .Rem_Float, .Bit_Or, .Bit_Xor,
		.Bit_And, .Shl, .Shr, .Ushr, .Lt_Float, .Lte_Float, .Gt_Float, .Gte_Float, .Lt_Str,
		.Lte_Str, .Gt_Str, .Gte_Str, .And_Bool, .Or_Bool:
		return
	}
	refined := int_range_intersect(cur, bound)
	if refined != st.local_ranges[rel] {
		range_set_local(st, rel, refined)
	}
}

@(private = "file")
flip_cmp_op :: proc(op: Core_Bin_Op) -> (Core_Bin_Op, bool) {
	switch op {
	case .Lt_Int:
		return .Gt_Int, true
	case .Lte_Int:
		return .Gte_Int, true
	case .Gt_Int:
		return .Lt_Int, true
	case .Gte_Int:
		return .Lte_Int, true
	case .Eq_Prim:
		return .Eq_Prim, true
	case .Neq_Prim:
		return .Neq_Prim, true
	case .Add_Int, .Sub_Int, .Mul_Int, .Div_Int, .Rem_Int, .Add_Wrap, .Sub_Wrap, .Mul_Wrap,
		.Add_Float, .Sub_Float, .Mul_Float, .Div_Float, .Rem_Float, .Bit_Or, .Bit_Xor, .Bit_And,
		.Shl, .Shr, .Ushr, .Lt_Float, .Lte_Float, .Gt_Float, .Gte_Float, .Lt_Str, .Lte_Str,
		.Gt_Str, .Gte_Str, .And_Bool, .Or_Bool, .Ref_Eq:
		return op, false
	}
	unreachable()
}

@(private = "file")
apply_cond_refinement :: proc(st: ^Range_State, cond_id: base.Core_Id, truth: bool) {
	mod := st.mod
	if !st.has_fn || !is_valid_core_id(mod, cond_id) {
		return
	}
	if mod.ops[u32(cond_id)] != .Binary_Op {
		return
	}
	d := mod.data[u32(cond_id)]
	if !check_extra_range(mod, d.a, 2) {
		return
	}
	lhs := base.Core_Id(mod.extra[d.a])
	rhs := base.Core_Id(mod.extra[d.a + 1])
	if !is_int_node(mod, lhs) || !is_int_node(mod, rhs) {
		return
	}
	bin_op := Core_Bin_Op(d.b)
	if mod.ops[u32(lhs)] == .Local_Get {
		if rel, ok := is_valid_local_in_func(st.fn, true, Local_Id(mod.data[u32(lhs)].a)); ok {
			refine_cmp_against(st, rel, bin_op, st.ranges[u32(rhs)], truth)
		}
	}
	if mod.ops[u32(rhs)] == .Local_Get {
		if flipped, can_flip := flip_cmp_op(bin_op); can_flip {
			if rel, ok := is_valid_local_in_func(st.fn, true, Local_Id(mod.data[u32(rhs)].a)); ok {
				refine_cmp_against(st, rel, flipped, st.ranges[u32(lhs)], truth)
			}
		}
	}
}

@(private = "file")
range_finish_branch :: proc(st: ^Range_State, branch_mark: u32) {
	st.seen_stamp += 1
	stamp := st.seen_stamp
	for i := branch_mark; i < st.range_log_len; i += 1 {
		rel := st.range_log[i].rel
		st.range_log[i].end_range = st.local_ranges[rel]
		if st.branch_seen[rel] != stamp {
			st.branch_seen[rel] = stamp
			st.branch_writes[rel] += 1
		}
	}
	for i := st.range_log_len; i > branch_mark; i -= 1 {
		e := st.range_log[i - 1]
		st.local_ranges[e.rel] = e.old_range
	}
}

@(private = "file")
range_join_branches :: proc(st: ^Range_State, log_mark: u32, total_branches: u32) {
	end := st.range_log_len
	st.seen_stamp += 1
	init_stamp := st.seen_stamp
	for i := log_mark; i < end; i += 1 {
		e := st.range_log[i]
		rel := e.rel
		if st.branch_seen[rel] != init_stamp {
			st.branch_seen[rel] = init_stamp
			if st.branch_writes[rel] >= total_branches {
				st.branch_acc[rel] = INT_RANGE_UNSET
			} else {
				st.branch_acc[rel] = st.local_ranges[rel]
			}
		}
		st.branch_acc[rel] = int_range_join(st.branch_acc[rel], e.end_range)
	}
	write_pos := log_mark
	st.seen_stamp += 1
	apply_stamp := st.seen_stamp
	for i := log_mark; i < end; i += 1 {
		rel := st.range_log[i].rel
		if st.branch_seen[rel] == apply_stamp {
			continue
		}
		st.branch_seen[rel] = apply_stamp
		st.branch_writes[rel] = 0
		joined := st.branch_acc[rel]
		if joined != st.local_ranges[rel] {
			st.range_log[write_pos] = Range_Log_Entry{
				rel       = rel,
				old_range = st.local_ranges[rel],
			}
			write_pos += 1
			st.local_ranges[rel] = joined
		}
	}
	st.range_log_len = write_pos
}

@(private = "file")
range_push_node :: proc(st: ^Range_State, id: base.Core_Id) -> bool {
	if !is_valid_core_id(st.mod, id) {
		return true
	}
	if st.stack_len >= MAX_IR_DEPTH {
		return false
	}
	st.stack[st.stack_len] = Range_Frame{node_id = id, child_idx = 0}
	st.stack_len += 1
	return true
}

@(private = "file")
range_eval_unary :: proc(st: ^Range_State, d: Core_Node_Data) -> Int_Range {
	child := base.Core_Id(d.b)
	if !is_valid_core_id(st.mod, child) || !is_range_known(st.ranges[u32(child)]) {
		return int_range_full()
	}
	r := st.ranges[u32(child)]
	uop := Core_Unary_Op(d.a)
	if uop == .Neg_Int {
		lo, ok1 := base.checked_neg_i64(r.max_i64)
		hi, ok2 := base.checked_neg_i64(r.min_i64)
		if ok1 && ok2 {
			return Int_Range{min_i64 = lo, max_i64 = hi}
		}
	} else if uop == .Bit_Not {
		return Int_Range{min_i64 = ~r.max_i64, max_i64 = ~r.min_i64}
	}
	return int_range_full()
}

@(private = "file")
range_eval_len_prim :: proc(op: Core_Op, d: Core_Node_Data) -> Int_Range {
	len_range := Int_Range{min_i64 = 0, max_i64 = i64(MAX_COLLECTION_LEN)}
	if op == .List_Len {
		return len_range
	}
	if op == .String_Op {
		kind := String_Prim_Kind(d.b)
		if kind == .Len_Bytes || kind == .Len_Chars {
			return len_range
		}
	} else if op == .Bytes_Op && Bytes_Prim_Kind(d.b) == .Len {
		return len_range
	} else if op == .Vector_Op && Vector_Prim_Kind(d.b) == .Len {
		return len_range
	} else if op == .Map_Op && Map_Prim_Kind(d.b) == .Len {
		return len_range
	}
	return int_range_full()
}

@(private = "file")
range_forward_child :: proc(st: ^Range_State, child: base.Core_Id) -> Int_Range {
	if is_valid_core_id(st.mod, child) && is_range_known(st.ranges[u32(child)]) {
		return st.ranges[u32(child)]
	}
	return int_range_full()
}

@(private = "file")
range_eval_extern :: proc(mod: ^Core_Module, ext_idx: u32) -> Int_Range {
	if ext_idx > 0 && int(ext_idx) < len(mod.externs) {
		if jm, is_js := mod.externs[ext_idx].target_meta.(Js_Extern_Meta); is_js {
			if jm.int_range_kind == 1 {
				return Int_Range{min_i64 = 0, max_i64 = i64(max(u32))}
			}
			if jm.int_range_kind == 2 {
				return Int_Range{min_i64 = i64(min(i32)), max_i64 = i64(max(i32))}
			}
		}
	}
	return int_range_full()
}

@(private = "file")
range_compute_node_value :: proc(st: ^Range_State, id: base.Core_Id) -> Int_Range {
	mod := st.mod
	idx := u32(id)
	op := mod.ops[idx]
	d := mod.data[idx]
	switch op {
	case .Const_Int:
		if int(d.a) < len(mod.int_pool) {
			return int_range_const(mod.int_pool[d.a])
		}
		return int_range_full()
	case .Local_Get:
		if rel, ok := is_valid_local_in_func(st.fn, st.has_fn, Local_Id(d.a)); ok {
			if is_range_known(st.local_ranges[rel]) {
				return st.local_ranges[rel]
			}
		}
		return int_range_full()
	case .List_Len, .String_Op, .Bytes_Op, .Vector_Op, .Map_Op:
		return range_eval_len_prim(op, d)
	case .Unary_Op:
		return range_eval_unary(st, d)
	case .Binary_Op:
		if !check_extra_range(mod, d.a, 2) {
			return int_range_full()
		}
		lhs := base.Core_Id(mod.extra[d.a])
		rhs := base.Core_Id(mod.extra[d.a + 1])
		if !is_valid_core_id(mod, lhs) || !is_valid_core_id(mod, rhs) {
			return int_range_full()
		}
		return eval_bin_int_range(Core_Bin_Op(d.b), st.ranges[u32(lhs)], st.ranges[u32(rhs)])
	case .Seq:
		if d.b > 0 && check_extra_range(mod, d.a, d.b) {
			return range_forward_child(st, base.Core_Id(mod.extra[d.a + d.b - 1]))
		}
		return int_range_full()
	case .Try_Finally:
		return range_forward_child(st, base.Core_Id(d.a))
	case .Labeled_Block:
		return range_forward_child(st, base.Core_Id(d.b))
	case .Call_Direct:
		if is_valid_func_id(mod, base.Func_Id(d.b)) && int(d.b) < len(st.fn_ret_ranges) {
			if r := st.fn_ret_ranges[d.b]; is_range_known(r) {
				return r
			}
		}
		return int_range_full()
	case .Call_Extern:
		return range_eval_extern(mod, d.b)
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Float, .Const_String, .Const_Bytes,
		.Local_Set, .Global_Ref, .Fn_Ref, .String_Concat, .String_Format, .Show_Value,
		.Eq_Value, .Compare_Value, .Record_New, .Record_Get, .Record_Update, .Record_Extend,
		.Record_Restrict, .Tuple_New, .Tuple_Get, .Variant_New, .Variant_Tag, .Variant_Field,
		.Variant_Field_Set, .Option_None, .Option_Some, .Option_Is_Some, .Option_Unwrap,
		.List_New, .List_Get, .List_Set, .List_Concat, .List_Slice, .List_Op, .Map_New,
		.Map_Get, .Map_Set, .Ref_New, .Ref_Get, .Ref_Set, .Range_New, .Let_Bind, .If_Branch,
		.Switch_Tag, .Switch_Int, .Switch_Str, .Loop_While, .Loop_For_Range, .Loop_For_Each,
		.Loop_Infinite, .Break_Loop, .Continue_Loop, .Return_Val, .Labeled_Break, .Drop_Affine,
		.Defect_Trap, .Closure_New, .Call_Indirect, .Dict_Make, .Dict_Call,
		.Handler_New, .Handle_Scope, .Perform_Service, .Perform_Fail, .Perform_Control,
		.Resume_Cont, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag, .Async_Prim, .Print_Val,
		.Assert_Cond, .Assert_Eq:
		return int_range_full()
	}
	unreachable()
}

@(private = "file")
range_step_if_branch :: proc(st: ^Range_State, frame: ^Range_Frame) -> bool {
	mod := st.mod
	id := frame.node_id
	d := mod.data[u32(id)]
	if !check_extra_range(mod, d.a, 3) {
		st.stack_len -= 1
		return true
	}
	cond_id := base.Core_Id(mod.extra[d.a])
	then_id := base.Core_Id(mod.extra[d.a + 1])
	else_id := base.Core_Id(mod.extra[d.a + 2])
	if frame.child_idx == 0 {
		frame.child_idx = 1
		return range_push_node(st, cond_id)
	}
	if frame.child_idx == 1 {
		frame.log_mark = st.range_log_len
		frame.branch_mark = st.range_log_len
		apply_cond_refinement(st, cond_id, true)
		frame.child_idx = 2
		return range_push_node(st, then_id)
	}
	if frame.child_idx == 2 {
		range_finish_branch(st, frame.branch_mark)
		frame.child_idx = 3
		if else_id != base.INVALID_CORE {
			frame.branch_mark = st.range_log_len
			apply_cond_refinement(st, cond_id, false)
			return range_push_node(st, else_id)
		}
		range_join_branches(st, frame.log_mark, 2)
		if is_int_node(mod, id) {
			st.ranges[u32(id)] = int_range_full()
		}
		st.stack_len -= 1
		return true
	}
	range_finish_branch(st, frame.branch_mark)
	range_join_branches(st, frame.log_mark, 2)
	if is_int_node(mod, id) {
		r_then := st.ranges[u32(then_id)] if is_valid_core_id(mod, then_id) else int_range_full()
		r_else := st.ranges[u32(else_id)] if is_valid_core_id(mod, else_id) else int_range_full()
		st.ranges[u32(id)] = int_range_join(r_then, r_else)
	}
	st.stack_len -= 1
	return true
}

@(private = "file")
range_step_switch :: proc(st: ^Range_State, frame: ^Range_Frame) -> bool {
	mod := st.mod
	id := frame.node_id
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	stride: u32 = 3 if op == .Switch_Str else 2
	mul_s, m_ok := base.checked_mul_u32(d.b, stride)
	tot, t_ok := base.checked_add_u32(2, mul_s)
	if !m_ok || !t_ok || !check_extra_range(mod, d.a, tot) {
		st.stack_len -= 1
		return true
	}
	if frame.child_idx == 0 {
		frame.child_idx = 1
		return range_push_node(st, base.Core_Id(mod.extra[d.a]))
	}
	if frame.child_idx == 1 {
		frame.log_mark = st.range_log_len
	} else {
		range_finish_branch(st, frame.branch_mark)
	}
	arm_idx := frame.child_idx - 1
	if arm_idx < d.b {
		frame.branch_mark = st.range_log_len
		frame.child_idx += 1
		return range_push_node(st, base.Core_Id(mod.extra[d.a + 2 + arm_idx * stride + stride - 1]))
	}
	def_id := base.Core_Id(mod.extra[d.a + 1])
	if arm_idx == d.b {
		frame.child_idx += 1
		if def_id != base.INVALID_CORE {
			frame.branch_mark = st.range_log_len
			return range_push_node(st, def_id)
		}
	}
	range_join_branches(st, frame.log_mark, d.b + 1)
	if is_int_node(mod, id) {
		acc := INT_RANGE_UNSET
		for i := u32(0); i < d.b; i += 1 {
			body := base.Core_Id(mod.extra[d.a + 2 + i * stride + stride - 1])
			if is_valid_core_id(mod, body) {
				acc = int_range_join(acc, st.ranges[u32(body)])
			}
		}
		if def_id != base.INVALID_CORE && is_valid_core_id(mod, def_id) {
			acc = int_range_join(acc, st.ranges[u32(def_id)])
		}
		st.ranges[u32(id)] = acc if is_range_known(acc) else int_range_full()
	}
	st.stack_len -= 1
	return true
}

@(private = "file")
range_finish_loop_iter :: proc(st: ^Range_State, frame: ^Range_Frame) -> bool {
	end := st.range_log_len
	for i := frame.body_mark; i < end; i += 1 {
		rel := st.range_log[i].rel
		st.range_log[i].end_range = st.local_ranges[rel]
		if frame.exact_trips > 0 && frame.has_iter_rel && rel == frame.iter_rel {
			frame.exact_trips = 0
		}
	}
	for i := end; i > frame.branch_mark; i -= 1 {
		e := st.range_log[i - 1]
		st.local_ranges[e.rel] = e.old_range
	}
	st.range_log_len = frame.branch_mark
	changed := false
	exact := frame.exact_trips > 0 && st.fuel > 0
	widen_now := !exact && (frame.iter_count + 1 >= MAX_INTERVAL_WIDEN_ITERS || st.fuel == 0)
	st.seen_stamp += 1
	stamp := st.seen_stamp
	for i := frame.body_mark; i < end; i += 1 {
		e := st.range_log[i]
		rel := e.rel
		if st.branch_seen[rel] == stamp {
			continue
		}
		st.branch_seen[rel] = stamp
		entry_r := st.local_ranges[rel]
		joined := int_range_join(entry_r, e.end_range)
		if joined != entry_r {
			changed = true
			next_r := joined
			if !exact {
				if frame.iter_count >= MAX_INTERVAL_WIDEN_ITERS || st.fuel == 0 {
					next_r = int_range_full()
				} else if widen_now {
					next_r = int_range_widen(entry_r, joined)
				}
			}
			range_set_local(st, rel, next_r)
		}
	}
	if !changed {
		return false
	}
	if exact {
		if frame.iter_count + 1 >= frame.exact_trips {
			return false
		}
		frame.iter_count += 1
		return true
	}
	if frame.iter_count >= MAX_INTERVAL_WIDEN_ITERS {
		return false
	}
	frame.iter_count += 1
	if st.fuel == 0 {
		frame.iter_count = MAX_INTERVAL_WIDEN_ITERS
	}
	return true
}

@(private = "file")
range_step_loop_while :: proc(st: ^Range_State, frame: ^Range_Frame) -> bool {
	d := st.mod.data[u32(frame.node_id)]
	cond_id := base.Core_Id(d.a)
	body_id := base.Core_Id(d.b)
	if frame.child_idx == 0 {
		frame.log_mark = st.range_log_len
		frame.iter_count = 0
		frame.child_idx = 1
	}
	if frame.child_idx == 1 {
		frame.branch_mark = st.range_log_len
		frame.child_idx = 2
		return range_push_node(st, cond_id)
	}
	if frame.child_idx == 2 {
		apply_cond_refinement(st, cond_id, true)
		frame.body_mark = st.range_log_len
		frame.child_idx = 3
		return range_push_node(st, body_id)
	}
	if range_finish_loop_iter(st, frame) {
		frame.child_idx = 1
		return true
	}
	if !frame.has_break {
		apply_cond_refinement(st, cond_id, false)
	}
	st.stack_len -= 1
	return true
}

@(private = "file")
compute_for_range_trips :: proc(sr: Int_Range, er: Int_Range, inclusive: bool) -> u32 {
	if !is_range_known(sr) || !is_range_known(er) {
		return 0
	}
	if inclusive {
		if er.max_i64 < sr.min_i64 {
			return 1
		}
		if diff, ok := base.checked_sub_i64(er.max_i64, sr.min_i64); ok &&
			diff < i64(MAX_EXACT_LOOP_TRIPS) {
			return u32(diff + 1)
		}
		return 0
	}
	if er.max_i64 <= sr.min_i64 {
		return 1
	}
	if diff, ok := base.checked_sub_i64(er.max_i64, sr.min_i64); ok &&
		diff <= i64(MAX_EXACT_LOOP_TRIPS) {
		return u32(diff)
	}
	return 0
}

@(private = "file")
range_step_loop_for_range :: proc(st: ^Range_State, frame: ^Range_Frame) -> bool {
	mod := st.mod
	d := mod.data[u32(frame.node_id)]
	if !check_extra_range(mod, d.a, 4) {
		st.stack_len -= 1
		return true
	}
	if frame.child_idx < 2 {
		c := base.Core_Id(mod.extra[d.a + 1 + frame.child_idx])
		frame.child_idx += 1
		return range_push_node(st, c)
	}
	if frame.child_idx == 2 {
		s_id := base.Core_Id(mod.extra[d.a + 1])
		e_id := base.Core_Id(mod.extra[d.a + 2])
		iter_r := int_range_full()
		exact_trips: u32 = 0
		if is_valid_core_id(mod, s_id) && is_valid_core_id(mod, e_id) {
			sr := st.ranges[u32(s_id)]
			er := st.ranges[u32(e_id)]
			if is_range_known(sr) && is_range_known(er) {
				hi := er.max_i64
				if d.b == 0 {
					if sub_hi, ok := base.checked_sub_i64(er.max_i64, 1); ok {
						hi = sub_hi
					}
				}
				if sr.min_i64 <= hi {
					iter_r = Int_Range{min_i64 = sr.min_i64, max_i64 = hi}
				}
				exact_trips = compute_for_range_trips(sr, er, d.b != 0)
			}
		}
		iter_loc := Local_Id(mod.extra[d.a])
		if rel, ok := is_valid_local_in_func(st.fn, st.has_fn, iter_loc); ok {
			range_set_local(st, rel, iter_r)
			frame.iter_rel = rel
			frame.has_iter_rel = true
			if mod.locals[u32(iter_loc)].is_mutated {
				exact_trips = 0
			}
		}
		frame.exact_trips = exact_trips
		frame.log_mark = st.range_log_len
		frame.iter_count = 0
		frame.child_idx = 3
	}
	if frame.child_idx == 3 {
		frame.branch_mark = st.range_log_len
		frame.body_mark = st.range_log_len
		frame.child_idx = 4
		return range_push_node(st, base.Core_Id(mod.extra[d.a + 3]))
	}
	if range_finish_loop_iter(st, frame) {
		frame.child_idx = 3
		return true
	}
	st.stack_len -= 1
	return true
}

@(private = "file")
range_step_loop_each_or_inf :: proc(st: ^Range_State, frame: ^Range_Frame) -> bool {
	mod := st.mod
	op := mod.ops[u32(frame.node_id)]
	d := mod.data[u32(frame.node_id)]
	if op == .Loop_Infinite {
		if frame.child_idx == 0 {
			frame.log_mark = st.range_log_len
			frame.iter_count = 0
			frame.child_idx = 1
		}
		if frame.child_idx == 1 {
			frame.branch_mark = st.range_log_len
			frame.body_mark = st.range_log_len
			frame.child_idx = 2
			return range_push_node(st, base.Core_Id(d.a))
		}
		if range_finish_loop_iter(st, frame) {
			frame.child_idx = 1
			return true
		}
		st.stack_len -= 1
		return true
	}
	if !check_extra_range(mod, d.a, 3) {
		st.stack_len -= 1
		return true
	}
	if frame.child_idx == 0 {
		frame.child_idx = 1
		return range_push_node(st, base.Core_Id(mod.extra[d.a + 1]))
	}
	if frame.child_idx == 1 {
		if rel, ok := is_valid_local_in_func(st.fn, st.has_fn, Local_Id(mod.extra[d.a])); ok {
			if is_int_type(mod, mod.locals[u32(mod.extra[d.a])].type_id) {
				range_set_local(st, rel, int_range_full())
			}
		}
		frame.log_mark = st.range_log_len
		frame.iter_count = 0
		frame.child_idx = 2
	}
	if frame.child_idx == 2 {
		frame.branch_mark = st.range_log_len
		frame.body_mark = st.range_log_len
		frame.child_idx = 3
		return range_push_node(st, base.Core_Id(mod.extra[d.a + 2]))
	}
	if range_finish_loop_iter(st, frame) {
		frame.child_idx = 2
		return true
	}
	st.stack_len -= 1
	return true
}

@(private = "file")
range_mark_enclosing_loop_break :: proc(st: ^Range_State) {
	for i := st.stack_len; i > 0; i -= 1 {
		op := st.mod.ops[u32(st.stack[i - 1].node_id)]
		if op == .Loop_While || op == .Loop_For_Range ||
			op == .Loop_For_Each || op == .Loop_Infinite {
			st.stack[i - 1].has_break = true
			return
		}
	}
}

@(private = "file")
record_direct_call_arg_ranges :: proc(st: ^Range_State, d: Core_Node_Data) {
	mod := st.mod
	callee := base.Func_Id(d.b)
	if !is_valid_func_id(mod, callee) || st.fn_escaping[u32(callee)] {
		return
	}
	if !check_extra_range(mod, d.a, 2) {
		return
	}
	arg_cnt := mod.extra[d.a]
	if !check_extra_range(mod, d.a + 2, arg_cnt) {
		return
	}
	cfn := mod.funcs[u32(callee)]
	p_off := st.fn_param_off[u32(callee)]
	st.fn_seen_active[u32(callee)] = true
	lim := min(arg_cnt, u32(cfn.params_len))
	for k := u32(0); k < lim; k += 1 {
		p_loc := cfn.params_start + k
		if !is_int_type(mod, mod.locals[p_loc].type_id) {
			continue
		}
		arg_id := base.Core_Id(mod.extra[d.a + 2 + k])
		ar := st.ranges[u32(arg_id)] if is_valid_core_id(mod, arg_id) else int_range_full()
		if !is_range_known(ar) {
			ar = int_range_full()
		}
		st.seen_param_ranges[p_off + k] = int_range_join(st.seen_param_ranges[p_off + k], ar)
	}
}

@(private = "file")
range_step_generic :: proc(st: ^Range_State, frame: ^Range_Frame) -> bool {
	mod := st.mod
	id := frame.node_id
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	if op == .Break_Loop {
		range_mark_enclosing_loop_break(st)
	}
	child, has_child := get_next_child_for_scan(mod, id, frame.child_idx)
	if has_child {
		frame.child_idx += 1
		return range_push_node(st, child)
	}
	if op == .Local_Set || op == .Let_Bind {
		loc_id := Local_Id(d.a)
		if rel, ok := is_valid_local_in_func(st.fn, st.has_fn, loc_id); ok {
			if is_int_type(mod, mod.locals[u32(loc_id)].type_id) {
				rhs := base.Core_Id(d.b)
				r := st.ranges[u32(rhs)] if is_valid_core_id(mod, rhs) else int_range_full()
				if !is_range_known(r) {
					r = int_range_full()
				}
				range_set_local(st, rel, r)
			}
		}
	} else if op == .Call_Direct && st.record_calls {
		record_direct_call_arg_ranges(st, d)
	} else if op == .Return_Val && st.has_fn && is_int_type(mod, st.fn.ret_type) {
		val := base.Core_Id(d.a)
		r := st.ranges[u32(val)] if is_valid_core_id(mod, val) else int_range_full()
		if !is_range_known(r) {
			r = int_range_full()
		}
		st.cur_fn_ret = int_range_join(st.cur_fn_ret, r)
	}
	if is_int_node(mod, id) {
		st.ranges[u32(id)] = range_compute_node_value(st, id)
	}
	st.stack_len -= 1
	return true
}

@(private = "file")
run_ranges_on_root :: proc(st: ^Range_State, root: base.Core_Id) -> bool {
	if !is_valid_core_id(st.mod, root) {
		return true
	}
	st.stack_len = 0
	st.range_log_len = 0
	if !range_push_node(st, root) {
		return false
	}
	for st.stack_len > 0 {
		if st.fuel > 0 {
			st.fuel -= 1
		}
		frame := &st.stack[st.stack_len - 1]
		op := st.mod.ops[u32(frame.node_id)]
		ok: bool
		switch op {
		case .If_Branch:
			ok = range_step_if_branch(st, frame)
		case .Switch_Tag, .Switch_Int, .Switch_Str:
			ok = range_step_switch(st, frame)
		case .Loop_While:
			ok = range_step_loop_while(st, frame)
		case .Loop_For_Range:
			ok = range_step_loop_for_range(st, frame)
		case .Loop_For_Each, .Loop_Infinite:
			ok = range_step_loop_each_or_inf(st, frame)
		case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
			.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
			.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New,
			.Record_Get, .Record_Update, .Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get,
			.Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_None,
		.Option_Some,
			.Option_Is_Some, .Option_Unwrap, .List_New, .List_Get, .List_Set, .List_Len,
			.List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_New, .Map_Get, .Map_Set,
			.Map_Op, .String_Op, .Bytes_Op, .Ref_New, .Ref_Get, .Ref_Set, .Range_New, .Seq,
			.Let_Bind, .Break_Loop, .Continue_Loop, .Return_Val, .Labeled_Block, .Labeled_Break,
			.Try_Finally, .Drop_Affine, .Defect_Trap, .Closure_New, .Call_Direct, .Call_Indirect,
			.Call_Extern, .Dict_Make, .Dict_Call, .Handler_New, .Handle_Scope, .Perform_Service,
			.Perform_Fail, .Perform_Control, .Resume_Cont, .Error_Wrap, .Error_Unwrap,
			.Error_Match_Tag, .Async_Prim, .Print_Val, .Assert_Cond, .Assert_Eq:
			ok = range_step_generic(st, frame)
		}
		if !ok {
			return false
		}
	}
	return true
}

@(private = "file")
fill_range_unset :: proc(dst: []Int_Range) {
	for i := 0; i < len(dst); i += 1 {
		dst[i] = INT_RANGE_UNSET
	}
}

@(private = "file")
init_range_interproc_tables :: proc(
	st: ^Range_State,
	mod: ^Core_Module,
	scratch_alloc: mem.Allocator,
) -> bool {
	fn_count, f_ok := base.int_to_u32(len(mod.funcs))
	if !f_ok {
		return false
	}
	ok := true
	st.fn_escaping, ok = scratch_alloc_slice(scratch_alloc, bool, fn_count)
	if ok {
		st.fn_called_direct, ok = scratch_alloc_slice(scratch_alloc, bool, fn_count)
	}
	if ok {
		st.fn_active, ok = scratch_alloc_slice(scratch_alloc, bool, fn_count)
	}
	if ok {
		st.fn_seen_active, ok = scratch_alloc_slice(scratch_alloc, bool, fn_count)
	}
	if ok {
		st.fn_dirty, ok = scratch_alloc_slice(scratch_alloc, bool, fn_count)
	}
	if ok {
		st.fn_param_off, ok = scratch_alloc_slice(scratch_alloc, u32, fn_count + 1)
	}
	if ok {
		st.fn_ret_ranges, ok = scratch_alloc_slice(scratch_alloc, Int_Range, fn_count)
	}
	if !ok {
		return false
	}
	total_params: u32 = 0
	for i := u32(1); i < fn_count; i += 1 {
		st.fn_param_off[i] = total_params
		next_p, add_ok := base.checked_add_u32(total_params, u32(mod.funcs[i].params_len))
		if !add_ok {
			return false
		}
		total_params = next_p
	}
	st.fn_param_off[fn_count] = total_params
	st.cur_param_ranges, ok = scratch_alloc_slice(scratch_alloc, Int_Range, total_params)
	if ok {
		st.seen_param_ranges, ok = scratch_alloc_slice(scratch_alloc, Int_Range, total_params)
	}
	if !ok {
		return false
	}
	fill_range_unset(st.fn_ret_ranges)
	fill_range_unset(st.cur_param_ranges)
	fill_range_unset(st.seen_param_ranges)
	return true
}

@(private = "file")
init_range_state :: proc(
	st: ^Range_State,
	mod: ^Core_Module,
	scratch_alloc: mem.Allocator,
) -> (u32, bool) {
	node_count, n_ok := base.int_to_u32(len(mod.ops))
	if !n_ok {
		return 0, false
	}
	max_locals: u32 = 0
	for i := 1; i < len(mod.funcs); i += 1 {
		if u32(mod.funcs[i].locals_len) > max_locals {
			max_locals = u32(mod.funcs[i].locals_len)
		}
	}
	log_cap := max(u32(512), max_locals * 16)
	if nc_cap, mul_ok := base.checked_mul_u32(node_count, 8); mul_ok && nc_cap < log_cap {
		log_cap = max(u32(128), nc_cap)
	}
	any_private := false
	for i := 1; i < len(mod.funcs); i += 1 {
		fn := mod.funcs[i]
		if !(.Is_Exported in fn.flags) && !(.Is_Extern in fn.flags) && fn.body != base.INVALID_CORE {
			any_private = true
			break
		}
	}
	st^ = Range_State{mod = mod, cur_fn_ret = INT_RANGE_UNSET}
	ok := true
	st.ranges, ok = scratch_alloc_slice(scratch_alloc, Int_Range, node_count)
	if ok {
		st.stack, ok = scratch_alloc_slice(scratch_alloc, Range_Frame, MAX_IR_DEPTH)
	}
	if ok {
		st.range_log, ok = scratch_alloc_slice(scratch_alloc, Range_Log_Entry, log_cap)
	}
	if ok {
		st.local_ranges, ok = scratch_alloc_slice(scratch_alloc, Int_Range, max_locals)
	}
	if ok {
		st.branch_acc, ok = scratch_alloc_slice(scratch_alloc, Int_Range, max_locals)
	}
	if ok {
		st.branch_writes, ok = scratch_alloc_slice(scratch_alloc, u32, max_locals)
	}
	if ok {
		st.branch_seen, ok = scratch_alloc_slice(scratch_alloc, u32, max_locals)
	}
	if !ok {
		return 0, false
	}
	fill_range_unset(st.ranges)
	fill_range_unset(st.local_ranges)
	fill_range_unset(st.branch_acc)
	if any_private && !init_range_interproc_tables(st, mod, scratch_alloc) {
		return 0, false
	}
	return node_count, true
}

@(private = "file")
mark_fn_escaping_if_valid :: proc(st: ^Range_State, id: base.Func_Id) {
	if is_valid_func_id(st.mod, id) {
		st.fn_escaping[u32(id)] = true
	}
}

@(private = "file")
classify_range_functions :: proc(st: ^Range_State) {
	mod := st.mod
	for i := 1; i < len(mod.funcs); i += 1 {
		fn := mod.funcs[i]
		if .Is_Exported in fn.flags || .Is_Extern in fn.flags || fn.body == base.INVALID_CORE {
			st.fn_escaping[i] = true
		}
	}
	for exp in mod.exports {
		if exp.kind == .Func {
			mark_fn_escaping_if_valid(st, exp.func_id)
		}
	}
	for t in mod.tests {
		mark_fn_escaping_if_valid(st, t.fn_id)
	}
	for td in mod.types_table {
		mark_fn_escaping_if_valid(st, td.close_fn)
	}
	for h in mod.handlers {
		mark_fn_escaping_if_valid(st, h.return_fn)
	}
	for hc in mod.handler_clauses {
		mark_fn_escaping_if_valid(st, hc.clause_fn)
	}
	for i := 1; i < len(mod.ops); i += 1 {
		d := mod.data[i]
		op := mod.ops[i]
		if op == .Call_Direct {
			if is_valid_func_id(mod, base.Func_Id(d.b)) {
				st.fn_called_direct[d.b] = true
			}
		} else if op == .Fn_Ref {
			mark_fn_escaping_if_valid(st, base.Func_Id(d.a))
		} else if op == .Closure_New || op == .Drop_Affine {
			mark_fn_escaping_if_valid(st, base.Func_Id(d.b))
		} else if op == .Dict_Make && check_extra_range(mod, d.a, d.b) {
			for k := u32(0); k < d.b; k += 1 {
				mark_fn_escaping_if_valid(st, base.Func_Id(mod.extra[d.a + k]))
			}
		} else if op == .Map_New && check_extra_range(mod, d.a, 1) {
			mark_fn_escaping_if_valid(st, base.Func_Id(mod.extra[d.a]))
		} else if op == .Handle_Scope && check_extra_range(mod, d.a, 2) {
			bc := mod.extra[d.a + 1]
			if check_extra_range(mod, d.a, 3 + bc * 2) {
				mark_fn_escaping_if_valid(st, base.Func_Id(mod.extra[d.a + 2 + bc * 2]))
			}
		}
	}
	for i := 1; i < len(mod.funcs); i += 1 {
		if !st.fn_called_direct[i] {
			st.fn_escaping[i] = true
		}
		if st.fn_escaping[i] {
			st.fn_active[i] = true
			st.fn_dirty[i] = true
			p_off := st.fn_param_off[i]
			for p := u32(0); p < u32(mod.funcs[i].params_len); p += 1 {
				st.cur_param_ranges[p_off + p] = int_range_full()
			}
		}
	}
}

@(private = "file")
run_ranges_for_func :: proc(st: ^Range_State, fn_idx: u32, fuel_per_root: u32) -> bool {
	mod := st.mod
	fn := mod.funcs[fn_idx]
	if .Is_Extern in fn.flags || fn.body == base.INVALID_CORE {
		return true
	}
	st.has_fn = true
	st.fn = fn
	st.fuel = fuel_per_root
	st.cur_fn_ret = INT_RANGE_UNSET
	p_off := st.fn_param_off[fn_idx] if len(st.fn_param_off) > 0 else 0
	for l := u32(0); l < u32(fn.locals_len); l += 1 {
		loc_idx := fn.locals_start + l
		is_param := loc_idx >= fn.params_start && loc_idx < fn.params_start + u32(fn.params_len)
		if is_param && is_int_type(mod, mod.locals[loc_idx].type_id) {
			if len(st.cur_param_ranges) > 0 {
				p_idx := loc_idx - fn.params_start
				pr := st.cur_param_ranges[p_off + p_idx]
				st.local_ranges[l] = pr if is_range_known(pr) else int_range_full()
			} else {
				st.local_ranges[l] = int_range_full()
			}
		} else {
			st.local_ranges[l] = INT_RANGE_UNSET
		}
		st.branch_writes[l] = 0
	}
	if !run_ranges_on_root(st, fn.body) {
		return false
	}
	if len(st.fn_ret_ranges) > 0 && is_int_type(mod, fn.ret_type) && is_valid_core_id(mod, fn.body) {
		br := st.ranges[u32(fn.body)]
		if !is_range_known(br) {
			br = int_range_full()
		}
		st.cur_fn_ret = int_range_join(st.cur_fn_ret, br)
		st.fn_ret_ranges[fn_idx] = int_range_join(st.fn_ret_ranges[fn_idx], st.cur_fn_ret)
	}
	return true
}

@(private = "file")
propagate_seen_param_ranges :: proc(st: ^Range_State) -> bool {
	mod := st.mod
	any_changed := false
	for i := 1; i < len(mod.funcs); i += 1 {
		if st.fn_escaping[i] || !st.fn_seen_active[i] {
			continue
		}
		changed := !st.fn_active[i]
		st.fn_active[i] = true
		p_off := st.fn_param_off[i]
		for p := u32(0); p < u32(mod.funcs[i].params_len); p += 1 {
			sr := st.seen_param_ranges[p_off + p]
			if !is_range_known(sr) {
				continue
			}
			joined := int_range_join(st.cur_param_ranges[p_off + p], sr)
			if joined != st.cur_param_ranges[p_off + p] {
				st.cur_param_ranges[p_off + p] = joined
				changed = true
			}
		}
		if changed {
			st.fn_dirty[i] = true
			any_changed = true
		}
	}
	return any_changed
}

@(private = "file")
finalize_range_fallback :: proc(st: ^Range_State, converged: bool, fuel_per_root: u32) -> bool {
	mod := st.mod
	st.record_calls = false
	for i := u32(1); i < u32(len(mod.funcs)); i += 1 {
		need_widen := (!converged && !st.fn_escaping[i]) || !st.fn_active[i]
		if !need_widen {
			continue
		}
		p_off := st.fn_param_off[i]
		for p := u32(0); p < u32(mod.funcs[i].params_len); p += 1 {
			st.cur_param_ranges[p_off + p] = int_range_full()
		}
		st.fn_ret_ranges[i] = int_range_full()
		st.fn_active[i] = true
		st.fn_dirty[i] = true
	}
	for i := u32(1); i < u32(len(mod.funcs)); i += 1 {
		if st.fn_dirty[i] && !run_ranges_for_func(st, i, fuel_per_root) {
			return false
		}
	}
	return true
}

compute_int_ranges :: proc(
	mod: ^Core_Module,
	scratch_alloc: mem.Allocator,
) -> ([]Int_Range, bool) {
	assert(mod != nil)
	assert(scratch_alloc.procedure != nil)
	if len(mod.ops) < 1 || len(mod.funcs) < 1 {
		return nil, false
	}
	st: Range_State
	node_count, init_ok := init_range_state(&st, mod, scratch_alloc)
	if !init_ok {
		return nil, false
	}
	fuel_per_root, f_ok := base.checked_mul_u32(node_count, MAX_INTERVAL_WIDEN_ITERS + 4)
	if !f_ok {
		fuel_per_root = max(u32)
	}
	if fuel_per_root < 256 {
		fuel_per_root = 256
	}
	if len(st.fn_escaping) == 0 {
		for g := 1; g < len(mod.globals); g += 1 {
			st.has_fn = false
			st.fn = {}
			st.fuel = fuel_per_root
			if !run_ranges_on_root(&st, mod.globals[g].init) {
				return nil, false
			}
		}
		for i := u32(1); i < u32(len(mod.funcs)); i += 1 {
			if !run_ranges_for_func(&st, i, fuel_per_root) {
				return nil, false
			}
		}
		return st.ranges, true
	}
	classify_range_functions(&st)
	st.record_calls = true
	for g := 1; g < len(mod.globals); g += 1 {
		st.has_fn = false
		st.fn = {}
		st.fuel = fuel_per_root
		if !run_ranges_on_root(&st, mod.globals[g].init) {
			return nil, false
		}
	}
	_ = propagate_seen_param_ranges(&st)
	converged := false
	for round := u32(0); round < MAX_INTERPROC_RANGE_ROUNDS; round += 1 {
		for i := u32(1); i < u32(len(mod.funcs)); i += 1 {
			if !st.fn_active[i] || !st.fn_dirty[i] {
				continue
			}
			st.fn_dirty[i] = false
			if !run_ranges_for_func(&st, i, fuel_per_root) {
				return nil, false
			}
		}
		if !propagate_seen_param_ranges(&st) {
			converged = true
			break
		}
	}
	if !finalize_range_fallback(&st, converged, fuel_per_root) {
		return nil, false
	}
	return st.ranges, true
}
