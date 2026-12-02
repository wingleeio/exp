package js_backend

import "core:mem"
import "exp:base"
import "exp:core_ir"

@(private = "file")
HDL_UNSEEN :: u8(0)
@(private = "file")
HDL_KNOWN :: u8(1)
@(private = "file")
HDL_CONFLICT :: u8(2)

@(private = "file")
all_state_inits_immutable_locals :: proc(
	mod: ^core_ir.Core_Module,
	extra_off: u32,
	scnt: u32,
) -> bool {
	for i := u32(0); i < scnt; i += 1 {
		arg := base.Core_Id(mod.extra[extra_off + 1 + i])
		if mod.ops[u32(arg)] != .Local_Get {
			return false
		}
		loc := mod.data[u32(arg)].a
		if int(loc) >= len(mod.locals) || mod.locals[loc].is_mutated {
			return false
		}
	}
	return true
}

@(private = "file")
merge_local_known_hdl :: proc(
	em: ^Js_Emitter,
	loc: u32,
	hid: base.Handler_Id,
	extra_off: u32,
) {
	st := em.local_hdl_state[loc]
	if st == HDL_CONFLICT {
		return
	}
	if st == HDL_UNSEEN {
		em.local_hdl_state[loc] = HDL_KNOWN
		em.local_hdl_id[loc] = hid
		em.local_hdl_extra[loc] = extra_off
		return
	}
	if em.local_hdl_id[loc] != hid || em.local_hdl_extra[loc] != extra_off {
		em.local_hdl_state[loc] = HDL_CONFLICT
	}
}

@(private = "file")
merge_stateless_arg_to_cand :: proc(
	em: ^Js_Emitter,
	cand_state: []u8,
	cand_hid: []base.Handler_Id,
	ploc: u32,
	arg: base.Core_Id,
) {
	if cand_state[ploc] == HDL_CONFLICT {
		return
	}
	if em.mod.ops[u32(arg)] != .Local_Get {
		cand_state[ploc] = HDL_CONFLICT
		return
	}
	sloc := em.mod.data[u32(arg)].a
	if int(sloc) >= len(em.local_hdl_state) || em.local_hdl_state[sloc] != HDL_KNOWN ||
		em.local_hdl_extra[sloc] != 0 {
		cand_state[ploc] = HDL_CONFLICT
		return
	}
	hid := em.local_hdl_id[sloc]
	if em.mod.handlers[u32(hid)].shape != .Service || is_fail_handler(em.mod, hid) {
		cand_state[ploc] = HDL_CONFLICT
		return
	}
	if cand_state[ploc] == HDL_UNSEEN {
		cand_state[ploc] = HDL_KNOWN
		cand_hid[ploc] = hid
	} else if cand_hid[ploc] != hid {
		cand_state[ploc] = HDL_CONFLICT
	}
}

@(private = "file")
scan_handle_scope_bindings :: proc(
	em: ^Js_Emitter,
	d: core_ir.Core_Node_Data,
	fn_escapes: []bool,
	hdl_not_hoistable: []bool,
) {
	mod := em.mod
	scope_shape := core_ir.Handler_Shape(d.b)
	bc := mod.extra[d.a + 1]
	ret_fn := base.Func_Id(mod.extra[d.a + 2 + bc * 2])
	if ret_fn != base.INVALID_FUNC && int(u32(ret_fn)) < len(fn_escapes) {
		fn_escapes[u32(ret_fn)] = true
	}
	for bi := u32(0); bi < bc; bi += 1 {
		cap_loc := mod.extra[d.a + 2 + bi * 2]
		hdl_expr := base.Core_Id(mod.extra[d.a + 2 + bi * 2 + 1])
		if scope_shape != .Service {
			em.local_hdl_state[cap_loc] = HDL_CONFLICT
			if mod.ops[u32(hdl_expr)] == .Handler_New {
				hdl_not_hoistable[mod.data[u32(hdl_expr)].b] = true
			}
			continue
		}
		if mod.ops[u32(hdl_expr)] != .Handler_New {
			em.local_hdl_state[cap_loc] = HDL_CONFLICT
			continue
		}
		hd := mod.data[u32(hdl_expr)]
		hid := base.Handler_Id(hd.b)
		hdl := mod.handlers[u32(hid)]
		scnt := mod.extra[hd.a]
		if is_fail_handler(mod, hid) {
			if scnt == 0 {
				merge_local_known_hdl(em, cap_loc, hid, 0)
			} else {
				em.local_hdl_state[cap_loc] = HDL_CONFLICT
			}
		} else if hdl.shape == .Service && all_state_inits_immutable_locals(mod, hd.a, scnt) {
			merge_local_known_hdl(em, cap_loc, hid, hd.a if scnt > 0 else 0)
		} else {
			em.local_hdl_state[cap_loc] = HDL_CONFLICT
		}
	}
}

@(private = "file")
hdl_has_async_clause :: proc(mod: ^core_ir.Core_Module, hdl: core_ir.Core_Handler_Desc) -> bool {
	end := hdl.clauses_start + u32(hdl.clauses_len)
	for c := hdl.clauses_start; c < end; c += 1 {
		fn := mod.funcs[u32(mod.handler_clauses[c].clause_fn)]
		if fn.abi_mode == .Async || fn.abi_mode == .Async_Fail || fn.abi_mode == .Async_Cps {
			return true
		}
	}
	return false
}

@(private = "file")
scan_initial_bindings_and_tags :: proc(
	em: ^Js_Emitter,
	fn_escapes: []bool,
	hdl_not_hoistable: []bool,
) {
	mod := em.mod
	for loc, i in mod.locals {
		if loc.is_mutated || em.local_mutated[i] {
			em.local_hdl_state[i] = HDL_CONFLICT
		}
	}
	for i := 1; i < len(mod.funcs); i += 1 {
		if em.fn_is_exported[i] {
			fn_escapes[i] = true
		}
	}
	for i := 1; i < len(mod.handlers); i += 1 {
		hdl := mod.handlers[i]
		is_non_svc := hdl.shape != .Service || is_fail_handler(mod, base.Handler_Id(i))
		if is_non_svc || (is_mixed_ctrl_service_hdl(mod, hdl) && hdl_has_async_clause(mod, hdl)) {
			hdl_not_hoistable[i] = true
		}
		if is_non_svc {
			end := hdl.clauses_start + u32(hdl.clauses_len)
			for c := hdl.clauses_start; c < end; c += 1 {
				fn_escapes[u32(mod.handler_clauses[c].clause_fn)] = true
			}
		}
	}
	for i := 1; i < len(mod.ops); i += 1 {
		op := mod.ops[i]
		d := mod.data[i]
		if op == .Variant_New && mod.extra[d.a] == 0 && d.b < 64 {
			td := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[i]))]
			if td.kind == .Variant {
				layout, _ := get_variant_layout(mod, td)
				if layout == .Named_Small {
					em.hoisted_nullary_tags |= u64(1) << d.b
				}
			}
		} else if op == .Fn_Ref {
			fn_escapes[d.a] = true
		} else if op == .Dict_Make {
			for k := u32(0); k < d.b; k += 1 {
				fn_escapes[mod.extra[d.a + k]] = true
			}
		} else if op == .Let_Bind || op == .Local_Set {
			em.local_hdl_state[d.a] = HDL_CONFLICT
		} else if op == .Handle_Scope {
			scan_handle_scope_bindings(em, d, fn_escapes, hdl_not_hoistable)
		}
	}
}

@(private = "file")
propagate_handler_new_to_cand :: proc(
	em: ^Js_Emitter,
	d: core_ir.Core_Node_Data,
	fn_escapes: []bool,
	cand_state: []u8,
	cand_hid: []base.Handler_Id,
) {
	mod := em.mod
	hid := base.Handler_Id(d.b)
	hdl := mod.handlers[u32(hid)]
	if hdl.shape != .Service || is_fail_handler(mod, hid) {
		return
	}
	scnt := mod.extra[d.a]
	end := hdl.clauses_start + u32(hdl.clauses_len)
	for c := hdl.clauses_start; c < end; c += 1 {
		cfn := mod.funcs[u32(mod.handler_clauses[c].clause_fn)]
		if fn_escapes[u32(cfn.id)] || cfn.cap_params_len == 0 {
			continue
		}
		for k := u32(0); k < u32(cfn.cap_params_len); k += 1 {
			ploc := cfn.cap_params_start + k
			if scnt == u32(cfn.cap_params_len) {
				merge_stateless_arg_to_cand(
					em, cand_state, cand_hid, ploc, base.Core_Id(mod.extra[d.a + 1 + k]),
				)
			} else {
				cand_state[ploc] = HDL_CONFLICT
			}
		}
	}
}

@(private = "file")
propagate_closure_new_to_cand :: proc(
	em: ^Js_Emitter,
	node_id: base.Core_Id,
	d: core_ir.Core_Node_Data,
	fn_escapes: []bool,
	cand_state: []u8,
	cand_hid: []base.Handler_Id,
) {
	mod := em.mod
	if d.b == 0 || int(d.b) >= len(mod.funcs) || fn_escapes[d.b] {
		return
	}
	callee := mod.funcs[d.b]
	cap_cnt := mod.extra[d.a + 1]
	in_cap := closure_caps_in_cap_params(mod, node_id, callee, cap_cnt)
	if in_cap {
		for p := u32(0); p < u32(callee.params_len); p += 1 {
			cand_state[callee.params_start + p] = HDL_CONFLICT
		}
		for k := u32(0); k < u32(callee.cap_params_len); k += 1 {
			ploc := callee.cap_params_start + k
			if k < cap_cnt {
				merge_stateless_arg_to_cand(
					em, cand_state, cand_hid, ploc, base.Core_Id(mod.extra[d.a + 2 + k]),
				)
			} else {
				cand_state[ploc] = HDL_CONFLICT
			}
		}
		return
	}
	for k := u32(0); k < u32(callee.cap_params_len); k += 1 {
		cand_state[callee.cap_params_start + k] = HDL_CONFLICT
	}
	if cap_cnt > u32(callee.params_len) {
		return
	}
	for k := u32(0); k < cap_cnt; k += 1 {
		ploc := callee.params_start + k
		merge_stateless_arg_to_cand(
			em, cand_state, cand_hid, ploc, base.Core_Id(mod.extra[d.a + 2 + k]),
		)
	}
	for p := cap_cnt; p < u32(callee.params_len); p += 1 {
		cand_state[callee.params_start + p] = HDL_CONFLICT
	}
}

@(private = "file")
propagate_known_handler_params_round :: proc(
	em: ^Js_Emitter,
	fn_escapes: []bool,
	cand_state: []u8,
	cand_hid: []base.Handler_Id,
) -> bool {
	mod := em.mod
	mem.zero_slice(cand_state)
	for i := 1; i < len(mod.ops); i += 1 {
		op := mod.ops[i]
		d := mod.data[i]
		if op == .Handler_New {
			propagate_handler_new_to_cand(em, d, fn_escapes, cand_state, cand_hid)
		} else if op == .Closure_New {
			propagate_closure_new_to_cand(em, base.Core_Id(i), d, fn_escapes, cand_state, cand_hid)
		} else if op == .Call_Direct {
			callee := mod.funcs[d.b]
			if fn_escapes[d.b] {
				continue
			}
			for p := u32(0); p < u32(callee.params_len); p += 1 {
				cand_state[callee.params_start + p] = HDL_CONFLICT
			}
			if callee.cap_params_len == 0 {
				continue
			}
			a_cnt := mod.extra[d.a]
			c_cnt := mod.extra[d.a + 1]
			for k := u32(0); k < u32(callee.cap_params_len); k += 1 {
				ploc := callee.cap_params_start + k
				if k < c_cnt {
					merge_stateless_arg_to_cand(
						em, cand_state, cand_hid, ploc, base.Core_Id(mod.extra[d.a + 2 + a_cnt + k]),
					)
				} else {
					cand_state[ploc] = HDL_CONFLICT
				}
			}
		}
	}
	changed := false
	for i := 1; i < len(mod.funcs); i += 1 {
		if fn_escapes[i] {
			continue
		}
		fn := mod.funcs[i]
		for p := u32(0); p < u32(fn.params_len); p += 1 {
			ploc := fn.params_start + p
			if cand_state[ploc] == HDL_KNOWN && em.local_hdl_state[ploc] == HDL_UNSEEN {
				em.local_hdl_state[ploc] = HDL_KNOWN
				em.local_hdl_id[ploc] = cand_hid[ploc]
				em.local_hdl_extra[ploc] = 0
				changed = true
			}
		}
		for k := u32(0); k < u32(fn.cap_params_len); k += 1 {
			ploc := fn.cap_params_start + k
			if cand_state[ploc] == HDL_KNOWN && em.local_hdl_state[ploc] == HDL_UNSEEN {
				em.local_hdl_state[ploc] = HDL_KNOWN
				em.local_hdl_id[ploc] = cand_hid[ploc]
				em.local_hdl_extra[ploc] = 0
				changed = true
			}
		}
	}
	return changed
}

@(private = "package")
find_devirt_service_clause :: proc(
	em: ^Js_Emitter,
	node_id: base.Core_Id,
	cap_loc: core_ir.Local_Id,
	op_idx: u32,
) -> (base.Func_Id, u32, bool, bool) {
	mod := em.mod
	if int(u32(cap_loc)) >= len(em.local_hdl_state) ||
		em.local_hdl_state[u32(cap_loc)] != HDL_KNOWN {
		return base.INVALID_FUNC, 0, false, false
	}
	hid := em.local_hdl_id[u32(cap_loc)]
	hdl := mod.handlers[u32(hid)]
	if hdl.shape != .Service || is_fail_handler(mod, hid) {
		return base.INVALID_FUNC, 0, false, false
	}
	cls_fn_id := base.INVALID_FUNC
	end := hdl.clauses_start + u32(hdl.clauses_len)
	for c := hdl.clauses_start; c < end; c += 1 {
		if u32(mod.handler_clauses[c].op_index) == op_idx {
			cls_fn_id = mod.handler_clauses[c].clause_fn
			break
		}
	}
	if cls_fn_id == base.INVALID_FUNC {
		return base.INVALID_FUNC, 0, false, false
	}
	cls_fn := mod.funcs[u32(cls_fn_id)]
	if cls_fn.abi_mode == .Cps || cls_fn.abi_mode == .Async_Cps {
		return base.INVALID_FUNC, 0, false, false
	}
	perf_abi := mod.abi_modes[u32(node_id)]
	cls_is_as := cls_fn.abi_mode == .Async || cls_fn.abi_mode == .Async_Fail
	perf_is_as := perf_abi == .Async || perf_abi == .Async_Fail || perf_abi == .Async_Cps
	if cls_is_as && !perf_is_as {
		return base.INVALID_FUNC, 0, false, false
	}
	extra_off := em.local_hdl_extra[u32(cap_loc)]
	if extra_off == 0 {
		if cls_fn.cap_params_len != 0 {
			return base.INVALID_FUNC, 0, false, false
		}
		return cls_fn_id, 0, false, true
	}
	scnt := mod.extra[extra_off]
	in_cap := scnt > 0 && scnt <= u32(cls_fn.cap_params_len)
	if in_cap && scnt == u32(cls_fn.cap_params_len) {
		return cls_fn_id, extra_off, true, true
	}
	if !in_cap && cls_fn.cap_params_len == 0 {
		return cls_fn_id, extra_off, false, true
	}
	return base.INVALID_FUNC, 0, false, false
}

@(private = "file")
finalize_skipped_and_hoisted :: proc(
	em: ^Js_Emitter,
	hdl_not_hoistable: []bool,
	local_used_raw: []bool,
	skipped_hnew: []bool,
) {
	mod := em.mod
	for i := 1; i < len(mod.ops); i += 1 {
		op := mod.ops[i]
		d := mod.data[i]
		if op == .Local_Get {
			local_used_raw[d.a] = true
		} else if op == .Perform_Control {
			local_used_raw[mod.extra[d.a]] = true
		} else if op == .Perform_Service {
			cap_loc := core_ir.Local_Id(mod.extra[d.a])
			_, _, _, ok := find_devirt_service_clause(em, base.Core_Id(i), cap_loc, d.b)
			if !ok {
				local_used_raw[u32(cap_loc)] = true
			}
		}
	}
	for i := 1; i < len(mod.ops); i += 1 {
		if mod.ops[i] != .Handle_Scope {
			continue
		}
		d := mod.data[i]
		if core_ir.Handler_Shape(d.b) != .Service {
			continue
		}
		bc := mod.extra[d.a + 1]
		ret_fn := base.Func_Id(mod.extra[d.a + 2 + bc * 2])
		if ret_cap, has_ret := find_ret_fn_cap_loc(mod, d, bc, ret_fn); has_ret {
			local_used_raw[u32(ret_cap)] = true
		}
		for bi := u32(0); bi < bc; bi += 1 {
			cap_loc := mod.extra[d.a + 2 + bi * 2]
			hdl_expr := base.Core_Id(mod.extra[d.a + 2 + bi * 2 + 1])
			if em.local_hdl_state[cap_loc] == HDL_KNOWN && !local_used_raw[cap_loc] {
				em.local_hdl_skip_bind[cap_loc] = true
				skipped_hnew[u32(hdl_expr)] = true
			}
		}
	}
	for i := 1; i < len(mod.ops); i += 1 {
		if mod.ops[i] != .Handler_New || skipped_hnew[i] {
			continue
		}
		d := mod.data[i]
		if mod.extra[d.a] == 0 && !hdl_not_hoistable[d.b] {
			em.handler_hoisted[d.b] = true
		}
	}
}

@(private = "file")
INLINE_INELIGIBLE :: base.Core_Id(max(u32))

@(private = "file")
INLINE_PARAM_OK :: base.Core_Id(max(u32) - 1)

@(private = "file")
analyze_inline_variant_fields :: proc(em: ^Js_Emitter) {
	mod := em.mod
	if len(em.local_inline_rhs) == 0 {
		return
	}
	for fi := 1; fi < len(mod.funcs); fi += 1 {
		fn := mod.funcs[fi]
		if fn.body == base.INVALID_CORE {
			continue
		}
		if fn.abi_mode == .Cps || em.fn_is_self_tco[fi] || em.fn_is_mutual_tco[fi] {
			end_l := fn.locals_start + u32(fn.locals_len)
			for l := fn.locals_start; l < end_l; l += 1 {
				em.local_inline_rhs[l] = INLINE_INELIGIBLE
			}
			continue
		}
		end_p := fn.params_start + u32(fn.params_len)
		for p := fn.params_start; p < end_p; p += 1 {
			if !em.local_mutated[p] && !mod.locals[p].is_affine {
				em.local_inline_rhs[p] = INLINE_PARAM_OK
			} else {
				em.local_inline_rhs[p] = INLINE_INELIGIBLE
			}
		}
		end_c := fn.cap_params_start + u32(fn.cap_params_len)
		for c := fn.cap_params_start; c < end_c; c += 1 {
			em.local_inline_rhs[c] = INLINE_INELIGIBLE
		}
	}
	for i := 1; i < len(mod.ops); i += 1 {
		if mod.ops[i] != .Let_Bind {
			continue
		}
		d := mod.data[i]
		loc := d.a
		rhs := base.Core_Id(d.b)
		if em.local_inline_rhs[loc] != base.INVALID_CORE {
			em.local_inline_rhs[loc] = INLINE_INELIGIBLE
			continue
		}
		ld := mod.locals[loc]
		td_k := mod.types_table[u32(unwrap_distinct_type(mod, ld.type_id))].kind
		if !em.local_mutated[loc] && !ld.is_affine && !ld.is_cap && td_k != .Handler &&
			rhs != base.INVALID_CORE && mod.ops[u32(rhs)] == .Variant_Field &&
			em.node_simple[u32(rhs)] {
			tgt := base.Core_Id(mod.extra[mod.data[u32(rhs)].a])
			tgt_mut := tgt != base.INVALID_CORE &&
				mod.types_table[u32(unwrap_distinct_type(mod, mod.types[u32(tgt)]))].has_mut_fields
			if !tgt_mut && tgt != base.INVALID_CORE && mod.ops[u32(tgt)] == .Local_Get &&
				em.local_inline_rhs[mod.data[u32(tgt)].a] == INLINE_PARAM_OK {
				em.local_inline_rhs[loc] = rhs
				continue
			}
		}
		em.local_inline_rhs[loc] = INLINE_INELIGIBLE
	}
	for l := 1; l < len(em.local_inline_rhs); l += 1 {
		v := em.local_inline_rhs[l]
		if v == INLINE_PARAM_OK || v == INLINE_INELIGIBLE {
			em.local_inline_rhs[l] = base.INVALID_CORE
		} else if v != base.INVALID_CORE {
			em.local_hoisted[l] = false
		}
	}
}

@(private = "file")
dict_make_matches :: proc(
	mod: ^core_ir.Core_Module,
	a: base.Core_Id,
	b: base.Core_Id,
) -> bool {
	da := mod.data[u32(a)]
	db := mod.data[u32(b)]
	if da.b != db.b {
		return false
	}
	for i := u32(0); i < da.b; i += 1 {
		if mod.extra[da.a + i] != mod.extra[db.a + i] {
			return false
		}
	}
	return true
}

@(private = "file")
analyze_hoisted_dicts :: proc(em: ^Js_Emitter) -> bool {
	mod := em.mod
	cnt := u32(0)
	for i := 1; i < len(mod.ops); i += 1 {
		if mod.ops[i] == .Dict_Make {
			cnt += 1
		}
	}
	if cnt == 0 {
		return true
	}
	ids, ok0 := alloc_scratch_slice(em.scratch, u32, u32(len(mod.ops)))
	nodes, ok1 := alloc_scratch_slice(em.scratch, base.Core_Id, cnt)
	if !ok0 || !ok1 {
		free_scratch_slice(em.scratch, ids)
		free_scratch_slice(em.scratch, nodes)
		em.err = .Scratch_Alloc_Failed
		return false
	}
	em.dict_hoist_id = ids
	em.dict_hoist_nodes = nodes
	unique := u32(0)
	for i := 1; i < len(mod.ops); i += 1 {
		if mod.ops[i] != .Dict_Make {
			continue
		}
		cur := base.Core_Id(i)
		found := u32(0)
		for u := u32(0); u < unique; u += 1 {
			if dict_make_matches(mod, nodes[u], cur) {
				found = u + 1
				break
			}
		}
		if found == 0 {
			nodes[unique] = cur
			unique += 1
			found = unique
		}
		ids[i] = found
	}
	em.dict_hoist_count = unique
	return true
}

@(private = "package")
analyze_handlers_and_consts :: proc(em: ^Js_Emitter) -> bool {
	analyze_inline_variant_fields(em)
	if !analyze_hoisted_dicts(em) {
		return false
	}
	mod := em.mod
	if len(mod.handlers) <= 1 {
		for i := 1; i < len(mod.ops); i += 1 {
			if mod.ops[i] == .Variant_New {
				d := mod.data[i]
				if mod.extra[d.a] == 0 && d.b < 64 {
					td := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[i]))]
					if td.kind == .Variant {
						layout, _ := get_variant_layout(mod, td)
						if layout == .Named_Small {
							em.hoisted_nullary_tags |= u64(1) << d.b
						}
					}
				}
			}
		}
		return true
	}
	s := em.scratch
	fn_escapes, ok0 := alloc_scratch_slice(s, bool, u32(len(mod.funcs)))
	hdl_not_hoistable, ok1 := alloc_scratch_slice(s, bool, u32(len(mod.handlers)))
	cand_state, ok2 := alloc_scratch_slice(s, u8, u32(len(mod.locals)))
	cand_hid, ok3 := alloc_scratch_slice(s, base.Handler_Id, u32(len(mod.locals)))
	local_used_raw, ok4 := alloc_scratch_slice(s, bool, u32(len(mod.locals)))
	skipped_hnew, ok5 := alloc_scratch_slice(s, bool, u32(len(mod.ops)))
	defer {
		free_scratch_slice(s, fn_escapes)
		free_scratch_slice(s, hdl_not_hoistable)
		free_scratch_slice(s, cand_state)
		free_scratch_slice(s, cand_hid)
		free_scratch_slice(s, local_used_raw)
		free_scratch_slice(s, skipped_hnew)
	}
	if !ok0 || !ok1 || !ok2 || !ok3 || !ok4 || !ok5 {
		em.err = .Scratch_Alloc_Failed
		return false
	}
	scan_initial_bindings_and_tags(em, fn_escapes, hdl_not_hoistable)
	for round := 0; round < 4; round += 1 {
		if !propagate_known_handler_params_round(em, fn_escapes, cand_state, cand_hid) {
			break
		}
	}
	finalize_skipped_and_hoisted(em, hdl_not_hoistable, local_used_raw, skipped_hnew)
	return true
}

@(private = "file")
is_single_pos_payload_variant :: proc(
	mod: ^core_ir.Core_Module,
	td: core_ir.Core_Type_Desc,
) -> bool {
	if td.kind != .Variant {
		return false
	}
	layout, max_arity := get_variant_layout(mod, td)
	if layout != .Named_Small || max_arity != 1 {
		return false
	}
	end, ok := base.checked_add_u32(td.ctors_start, u32(td.ctors_len))
	if !ok || int(end) > len(mod.ctors_table) {
		return false
	}
	for i := td.ctors_start; i < end; i += 1 {
		c := mod.ctors_table[i]
		if c.fields_len > 0 && (c.fields_len != 1 || c.has_named_fields) {
			return false
		}
	}
	return true
}

@(private = "file")
compute_pad1_nullary_tag_mask :: proc(mod: ^core_ir.Core_Module, mask: u64) -> u64 {
	if mask == 0 {
		return 0
	}
	pad1_ok: u64 = 0
	pad1_bad: u64 = 0
	for i := 1; i < len(mod.ops); i += 1 {
		if mod.ops[i] != .Variant_New {
			continue
		}
		d := mod.data[i]
		if mod.extra[d.a] != 0 || d.b >= 64 {
			continue
		}
		bit := u64(1) << d.b
		if (mask & bit) == 0 {
			continue
		}
		td := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[i]))]
		if td.kind != .Variant {
			continue
		}
		layout, _ := get_variant_layout(mod, td)
		if layout != .Named_Small {
			continue
		}
		if is_single_pos_payload_variant(mod, td) {
			pad1_ok |= bit
		} else {
			pad1_bad |= bit
		}
	}
	return pad1_ok & ~pad1_bad
}

@(private = "package")
emit_hoisted_module_consts :: proc(em: ^Js_Emitter) -> bool {
	mod := em.mod
	mask := em.hoisted_nullary_tags
	pad1_mask := compute_pad1_nullary_tag_mask(mod, mask)
	for tag := u32(0); mask != 0 && tag < 64; tag += 1 {
		bit := u64(1) << tag
		if (mask & bit) == 0 {
			continue
		}
		mask &= ~bit
		tail := ", _0: undefined };\n" if (pad1_mask & bit) != 0 else " };\n"
		if !js_str(em, "const $T") || !js_u64(em, u64(tag)) || !js_str(em, " = { $tag: ") ||
			!js_u64(em, u64(tag)) || !js_str(em, tail) {
			return false
		}
	}
	for i := 1; i < len(em.handler_hoisted); i += 1 {
		if !em.handler_hoisted[i] {
			continue
		}
		hdl := mod.handlers[i]
		is_mixed := !is_fail_handler(mod, base.Handler_Id(i)) && is_mixed_ctrl_service_hdl(mod, hdl)
		if !js_str(em, "const $H") || !js_u64(em, u64(i)) || !js_str(em, " = { ") {
			return false
		}
		end := hdl.clauses_start + u32(hdl.clauses_len)
		for c := hdl.clauses_start; c < end; c += 1 {
			cls := mod.handler_clauses[c]
			if c > hdl.clauses_start && !js_str(em, ", ") {
				return false
			}
			if !js_str(em, "op") || !js_u64(em, u64(cls.op_index)) || !js_str(em, ": ") {
				return false
			}
			if is_mixed {
				if !emit_dual_service_cps_clause(em, cls.clause_fn, nil, false) {
					return false
				}
			} else if !js_fn_name(em, cls.clause_fn) {
				return false
			}
		}
		if !js_str(em, " };\n") {
			return false
		}
	}
	for di := u32(0); di < em.dict_hoist_count; di += 1 {
		nid := em.dict_hoist_nodes[di]
		d := mod.data[u32(nid)]
		if !js_str(em, "const $D") || !js_u64(em, u64(di)) || !js_str(em, " = /*#__PURE__*/ { ") {
			return false
		}
		for k := u32(0); k < d.b; k += 1 {
			if k > 0 && !js_str(em, ", ") {
				return false
			}
			if !js_byte(em, 'm') || !js_u64(em, u64(k)) || !js_str(em, ": ") ||
				!js_fn_name(em, base.Func_Id(mod.extra[d.a + k])) {
				return false
			}
		}
		if !js_str(em, " };\n") {
			return false
		}
	}
	return true
}
