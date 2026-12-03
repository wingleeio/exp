package sema

import "core:mem"
import "exp:ast"
import "exp:base"
import "exp:core_ir"

@(private = "file")
collect_clauses_captures :: proc(
	lc: ^Lower_Ctx,
	cl_start: u32,
	cl_len: u16,
	wires: []Handle_Wire_Dep,
	layer_caps: []core_ir.Local_Id,
	state_inits: ^Dyn_Buf(base.Core_Id),
	sp: base.Byte_Span,
) -> (u32, u16, u32, u16, u32, u16) {
	s := lc.s
	caps_start := lc.pending_caps.count
	for ci := u32(0); ci < u32(cl_len); ci += 1 {
		ic := s.inline_clauses.items[cl_start + ci]
		for cap in buf_slice(&s.captures) {
			if cap.closure_node != ic.ast_node {
				continue
			}
			dup := false
			for j := caps_start; j < lc.pending_caps.count; j += 1 {
				if lc.pending_caps.items[j] == cap.local_sym {
					dup = true
					break
				}
			}
			if !dup {
				cloc := ensure_local_slot(lc, cap.local_sym)
				g, _ := core_ir.emit_local_get(lc.b, cloc, lc.b.locals.items[u32(cloc)].type_id, sp)
				_, _ = buf_push(state_inits, lc.scratch, g)
				_, _ = buf_push(&lc.pending_caps, lc.scratch, cap.local_sym)
			}
		}
	}
	caps_len := u16(lc.pending_caps.count - caps_start)
	dicts_start, dicts_len := capture_active_dicts_pub(lc, state_inits, sp)
	eff_start := lc.pending_eff_caps.count
	for ci := u32(0); ci < u32(cl_len); ci += 1 {
		ic := s.inline_clauses.items[cl_start + ci]
		for u in buf_slice(&s.closure_eff_uses) {
			if u.closure_node != ic.ast_node || closure_has_latent_eff(s, ic.ast_node, u.eff_def) {
				continue
			}
			append_unique_eff_cap_init(lc, eff_start, u.eff_def, wires, layer_caps, state_inits, sp)
		}
	}
	for w in wires {
		append_unique_eff_cap_init(lc, eff_start, w.eff_def, wires, layer_caps, state_inits, sp)
	}
	eff_len := u16(lc.pending_eff_caps.count - eff_start)
	return caps_start, caps_len, dicts_start, dicts_len, eff_start, eff_len
}

@(private = "file")
append_unique_eff_cap_init :: proc(
	lc: ^Lower_Ctx,
	eff_start: u32,
	eff_id: Eff_Def_Id,
	wires: []Handle_Wire_Dep,
	layer_caps: []core_ir.Local_Id,
	state_inits: ^Dyn_Buf(base.Core_Id),
	sp: base.Byte_Span,
) {
	if eff_id == INVALID_EFF_DEF || eff_id == lc.s.eff_fail_id || eff_id == lc.s.eff_async_id {
		return
	}
	for j := eff_start; j < lc.pending_eff_caps.count; j += 1 {
		if lc.pending_eff_caps.items[j] == eff_id {
			return
		}
	}
	cloc := core_ir.INVALID_LOCAL
	for w in wires {
		if w.eff_def == eff_id && w.provider_bind_idx >= 0 && int(w.provider_bind_idx) < len(layer_caps) {
			cloc = layer_caps[w.provider_bind_idx]
			break
		}
	}
	if cloc == core_ir.INVALID_LOCAL {
		cloc, _, _ = find_active_cap(lc, eff_id)
	}
	if cloc != core_ir.INVALID_LOCAL {
		g, _ := core_ir.emit_local_get(lc.b, cloc, lc.b.locals.items[u32(cloc)].type_id, sp)
		_, _ = buf_push(state_inits, lc.scratch, g)
	} else {
		_, _ = buf_push(state_inits, lc.scratch, emit_unit(lc, sp))
	}
	_, _ = buf_push(&lc.pending_eff_caps, lc.scratch, eff_id)
}

restore_pending_caps_and_effs :: proc(lc: ^Lower_Ctx, pc: Pending_Closure) {
	s := lc.s
	for i := u32(0); i < u32(pc.caps_len); i += 1 {
		lsym := lc.pending_caps.items[pc.caps_start + i]
		loc := s.locals.items[u32(lsym)]
		cty := lower_type(lc, loc.type_id)
		if loc.is_escape_exit {
			cty, _ = core_ir.add_type(lc.b, core_ir.Core_Type_Desc{
				kind = .Handler, handler_effect_id = lc.eff_escape_core,
			})
		} else if loc.mutated_by_do {
			cty, _ = core_ir.add_type(lc.b, core_ir.Core_Type_Desc{kind = .Ref, elem_type = cty})
			lc_set_boxed(lc, u32(lsym))
		}
		cloc, _ := core_ir.add_func_cap_param(lc.b, pc.core_fn, core_ir.Core_Local{
			name = loc.name, type_id = cty, ownership = .Lent, is_cap = loc.is_escape_exit,
		})
		lc_set_local(lc, u32(lsym), cloc)
		if loc.is_escape_exit {
			_, _ = buf_push(&lc.escape_routes, lc.scratch, Active_Escape_Route{
				exit_local = lsym, is_abortive = true, cap_loc = cloc,
			})
		}
	}
	restore_pending_dicts_pub(lc, pc)
	for i := u32(0); i < u32(pc.eff_caps_len); i += 1 {
		eid := lc.pending_eff_caps.items[pc.eff_caps_start + i]
		hty, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{
			kind = .Handler, handler_effect_id = lc.eff_def_to_core[u32(eid)],
		})
		cloc, _ := core_ir.add_func_cap_param(lc.b, pc.core_fn, core_ir.Core_Local{
			name = make_synth_sym(lc, "__ecap_"), type_id = hty, ownership = .Lent, is_cap = true,
		})
		sh: core_ir.Handler_Shape = .Multi_Shot_Control if lc.eff_is_multi[u32(eid)] else (
			.One_Shot_Control if lc.eff_is_control[u32(eid)] else .Service
		)
		_, _ = buf_push(&lc.active_caps, lc.scratch, Active_Eff_Cap{
			eff_def = eid, cap_loc = cloc, shape = sh,
		})
	}
	for i := u32(0); i < u32(pc.latent_effs_len); i += 1 {
		eid := lc.pending_latent_effs.items[pc.latent_effs_start + i]
		hty, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{
			kind = .Handler, handler_effect_id = lc.eff_def_to_core[u32(eid)],
		})
		cloc, _ := core_ir.add_func_cap_param(lc.b, pc.core_fn, core_ir.Core_Local{
			name = make_synth_sym(lc, "__lcap_"), type_id = hty, ownership = .Lent, is_cap = true,
		})
		sh: core_ir.Handler_Shape = .Multi_Shot_Control if lc.eff_is_multi[u32(eid)] else (
			.One_Shot_Control if lc.eff_is_control[u32(eid)] else .Service
		)
		_, _ = buf_push(&lc.active_caps, lc.scratch, Active_Eff_Cap{
			eff_def = eid, cap_loc = cloc, shape = sh,
		})
	}
}

@(private = "file")
clause_pats_all_simple :: proc(s: ^Sema, ast_node: base.Node_Id) -> bool {
	cd := ast.ast_get_data(s.ast_mod, ast_node)
	cex := ast.ast_get_extra_slice(s.ast_mod, cd.a, cd.b)
	if len(cex) <= 5 {
		return true
	}
	for raw in cex[5:] {
		pk := ast.ast_get_kind(s.ast_mod, base.Node_Id(raw))
		if pk != .Pat_Wildcard && pk != .Pat_Ident && pk != .Pat_Unit {
			return false
		}
	}
	return true
}

@(private = "file")
analyze_eff_op_group :: proc(
	s: ^Sema,
	start: u32,
	len_c: u16,
	ci: u32,
	op_index: u16,
) -> (bool, bool, bool) {
	for prev := u32(0); prev < ci; prev += 1 {
		if s.inline_clauses.items[start + prev].op_index == op_index {
			return true, false, false
		}
	}
	cnt := u32(0)
	any_res := false
	needs_grp := false
	for cj := ci; cj < u32(len_c); cj += 1 {
		jc := s.inline_clauses.items[start + cj]
		if jc.op_index != op_index {
			continue
		}
		cnt += 1
		any_res = any_res || jc.has_resume
		if jc.guard_node != base.INVALID_NODE || !clause_pats_all_simple(s, jc.ast_node) {
			needs_grp = true
		}
	}
	return false, any_res, needs_grp || cnt > 1
}

@(private = "file")
lower_inline_eff_bind_new :: proc(
	lc: ^Lower_Ctx,
	bp: Handle_Bind_Plan,
	hp: Handle_Plan,
	layer_caps: []core_ir.Local_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	wires := s.handle_wires.items[bp.wire_start : bp.wire_start + u32(bp.wire_len)]
	state_inits: Dyn_Buf(base.Core_Id)
	cls: Dyn_Buf(core_ir.Core_Handler_Clause)
	buf_init(&state_inits)
	buf_init(&cls)
	defer {
		buf_destroy(&state_inits, lc.scratch)
		buf_destroy(&cls, lc.scratch)
	}
	cs, cl, ds, dl, es, el := collect_clauses_captures(
		lc, bp.clauses_start, bp.clauses_len, wires, layer_caps, &state_inits, sp,
	)
	ed := s.eff_defs.items[u32(bp.eff_def)]
	targs := get_handler_args(&s.tp, bp.eff_type)
	is_ms := bp.shape == .Multi_Shot_Control
	for ci := u32(0); ci < u32(bp.clauses_len); ci += 1 {
		ic := s.inline_clauses.items[bp.clauses_start + ci]
		seen, any_res, needs_grp := analyze_eff_op_group(
			s, bp.clauses_start, bp.clauses_len, ci, ic.op_index,
		)
		if seen {
			continue
		}
		op := s.eff_ops.items[ed.ops_start + u32(ic.op_index)]
		op_ret := subst_gen_args(s, op.ret_type, targs) if len(targs) > 0 else op.ret_type
		ret_ty := lower_type(lc, hp.result_ty) if any_res else lower_type(lc, op_ret)
		cfl := clause_eff_flags_for_group(
			lc, op, bp.clauses_start, bp.clauses_len, ic.op_index, any_res, is_ms,
		)
		cfn, _ := core_ir.reserve_func(
			lc.b, make_synth_sym(lc, "__icl_"), ret_ty, cfl, core_ir.compute_abi_mode(cfl), {}, sp,
		)
		pk := Pending_Closure_Kind.Inline_Eff_Group if needs_grp else .Inline_Eff_Clause
		_, _ = buf_push(&lc.pending, lc.scratch, Pending_Closure{
			kind = pk, core_fn = cfn, clause_idx = bp.clauses_start + ci,
			stmts_idx = bp.clauses_start, stmts_end = bp.clauses_start + u32(bp.clauses_len),
			aux_id = u32(ic.op_index), fn_type = bp.eff_type, body_ty = hp.result_ty,
			caps_start = cs, caps_len = cl, dicts_start = ds, dicts_len = dl,
			eff_caps_start = es, eff_caps_len = el, is_multi_shot = is_ms, is_use_handle = any_res,
		})
		_, _ = buf_push(&cls, lc.scratch, core_ir.Core_Handler_Clause{
			op_index = ic.op_index, clause_fn = cfn, is_tail_resumptive = !any_res,
			uses_resume = any_res, is_multi_shot = is_ms && any_res,
		})
	}
	ceff := lc.eff_def_to_core[u32(bp.eff_def)]
	hid, _ := core_ir.add_handler(
		lc.b, make_synth_sym(lc, "__ih_"), ceff, bp.shape, buf_slice(&cls), base.INVALID_FUNC, sp,
	)
	hty, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{kind = .Handler, handler_effect_id = ceff})
	hnew, _ := core_ir.emit_handler_new(lc.b, hid, buf_slice(&state_inits), hty, sp)
	return hnew
}

@(private = "file")
row_eff_flags :: proc(
	lc: ^Lower_Ctx,
	eff_row: base.Row_Id,
	err_row: base.Row_Id,
) -> core_ir.Effect_Flags {
	s := lc.s
	fl: core_ir.Effect_Flags = {}
	if eff_row != base.INVALID_ROW {
		es: Dyn_Buf(Row_Entry)
		buf_init(&es, u32(MAX_ROW_LEN))
		defer buf_destroy(&es, lc.scratch)
		_, _, _ = flatten_row(&s.uc, eff_row, &es)
		for e in buf_slice(&es) {
			if eid, ok := find_eff_def(s, e.label_sym); ok {
				if eid == s.eff_async_id {
					fl += {.Async}
				} else if int(u32(eid)) < len(lc.eff_is_multi) && lc.eff_is_multi[u32(eid)] {
					fl += {.Multi_Shot}
				} else if int(u32(eid)) < len(lc.eff_is_control) && lc.eff_is_control[u32(eid)] {
					fl += {.One_Shot}
				}
			}
		}
	}
	if err_row != base.INVALID_ROW && row_has_fail_flag(s, err_row) {
		fl += {.Fail}
	}
	return fl
}

@(private = "file")
clause_eff_flags_for_group :: proc(
	lc: ^Lower_Ctx,
	op: Eff_Op_Def,
	cl_start: u32,
	cl_len: u16,
	op_index: u16,
	any_res: bool,
	is_ms: bool,
) -> core_ir.Effect_Flags {
	s := lc.s
	cfl := row_eff_flags(lc, op.effect_row, op.error_row)
	if any_res {
		cfl += {.Multi_Shot} if is_ms else {.One_Shot}
	}
	for ci := u32(0); ci < u32(cl_len); ci += 1 {
		jc := s.inline_clauses.items[cl_start + ci]
		if jc.op_index == op_index {
			cfl |= row_eff_flags(lc, jc.body_eff_row, jc.body_err_row)
		}
	}
	return cfl
}

@(private = "file")
clause_eff_flags_from_op :: proc(
	s: ^Sema,
	op: Eff_Op_Def,
	any_res: bool,
	is_ms: bool,
) -> core_ir.Effect_Flags {
	cfl: core_ir.Effect_Flags = {}
	if row_has_effect_sym(s, op.effect_row, s.prelude.s_async_eff) {
		cfl += {.Async}
	}
	if any_res {
		cfl += {.Multi_Shot} if is_ms else {.One_Shot}
	}
	if row_has_fail_flag(s, op.error_row) {
		cfl += {.Fail}
	}
	return cfl
}

@(private = "file")
Fail_Tag_Key :: struct {
	td:     Type_Def_Id,
	tag:    u16,
	err_ty: base.Type_Id,
}

@(private = "file")
add_unique_fail_tag :: proc(
	keys: ^Dyn_Buf(Fail_Tag_Key),
	scratch: mem.Allocator,
	td: Type_Def_Id,
	tag: u16,
	err_ty: base.Type_Id,
) {
	for k in buf_slice(keys) {
		if k.td == td && k.tag == tag {
			return
		}
	}
	_, _ = buf_push(keys, scratch, Fail_Tag_Key{td = td, tag = tag, err_ty = err_ty})
}

@(private = "file")
analyze_fail_tag_group :: proc(
	s: ^Sema,
	start: u32,
	end: u32,
	td: Type_Def_Id,
	tag: u16,
) -> (u32, u32, bool) {
	first := start
	cnt := u32(0)
	needs_grp := false
	for ci := start; ci < end; ci += 1 {
		ic := s.inline_clauses.items[ci]
		matches := ic.fail_catch_all ||
			(ic.fail_err_td == td && (ic.fail_tag_mask & (u64(1) << tag)) != 0)
		if !matches {
			continue
		}
		if cnt == 0 {
			first = ci
		}
		cnt += 1
		if ic.fail_catch_all || ic.guard_node != base.INVALID_NODE || !ic.fail_irrefut ||
		   (ic.fail_pat_node != base.INVALID_NODE &&
		    ast.ast_get_kind(s.ast_mod, ic.fail_pat_node) == .Pat_Or) {
			needs_grp = true
		}
		if ic.fail_irrefut && ic.guard_node == base.INVALID_NODE {
			break
		}
	}
	return first, cnt, needs_grp || cnt > 1
}

@(private = "file")
collect_fail_bind_keys :: proc(
	s: ^Sema,
	c_start: u32,
	c_end: u32,
	scratch: mem.Allocator,
	tag_keys: ^Dyn_Buf(Fail_Tag_Key),
) -> (u32, u32, bool) {
	ca_cnt := u32(0)
	ca_first := c_start
	ca_guarded := false
	for ci := c_start; ci < c_end; ci += 1 {
		ic := s.inline_clauses.items[ci]
		if ic.fail_catch_all {
			if ca_cnt == 0 {
				ca_first = ci
			}
			ca_cnt += 1
			if ic.guard_node != base.INVALID_NODE {
				ca_guarded = true
			}
		} else {
			for tag := u16(0); tag < 64; tag += 1 {
				if (ic.fail_tag_mask & (u64(1) << tag)) != 0 {
					add_unique_fail_tag(tag_keys, scratch, ic.fail_err_td, tag, ic.fail_err_ty)
				}
			}
		}
	}
	return ca_cnt, ca_first, ca_guarded
}

@(private = "file")
lower_inline_fail_bind_new :: proc(
	lc: ^Lower_Ctx,
	bp: Handle_Bind_Plan,
	hp: Handle_Plan,
	layer_caps: []core_ir.Local_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	state_inits: Dyn_Buf(base.Core_Id)
	cls: Dyn_Buf(core_ir.Core_Handler_Clause)
	tag_keys: Dyn_Buf(Fail_Tag_Key)
	buf_init(&state_inits); buf_init(&cls); buf_init(&tag_keys)
	defer {
		buf_destroy(&state_inits, lc.scratch)
		buf_destroy(&cls, lc.scratch)
		buf_destroy(&tag_keys, lc.scratch)
	}
	cs, cl, ds, dl, es, el := collect_clauses_captures(
		lc, bp.clauses_start, bp.clauses_len, nil, layer_caps, &state_inits, sp,
	)
	ret_ty := lower_type(lc, hp.result_ty)
	cfl: core_ir.Effect_Flags = {.Fail}
	if .Async in lc.cur_fn_eff_flags {
		cfl += {.Async}
	}
	if lc.cur_fn_is_cps {
		cfl |= lc.cur_fn_eff_flags
	}
	cabi := core_ir.compute_abi_mode(cfl)
	c_start, c_end := bp.clauses_start, bp.clauses_start + u32(bp.clauses_len)
	ca_cnt, ca_first, ca_guarded := collect_fail_bind_keys(s, c_start, c_end, lc.scratch, &tag_keys)
	for tk in buf_slice(&tag_keys) {
		first, _, needs_grp := analyze_fail_tag_group(s, c_start, c_end, tk.td, tk.tag)
		cfn, _ := core_ir.reserve_func(lc.b, make_synth_sym(lc, "__fcl_"), ret_ty, cfl, cabi, {}, sp)
		pk := Pending_Closure_Kind.Inline_Fail_Group if needs_grp else .Inline_Fail_Clause
		_, _ = buf_push(&lc.pending, lc.scratch, Pending_Closure{
			kind = pk, core_fn = cfn, clause_idx = u32(tk.td) if needs_grp else first,
			stmts_idx = c_start, stmts_end = c_end, aux_id = u32(tk.tag), body_ty = tk.err_ty,
			caps_start = cs, caps_len = cl, dicts_start = ds, dicts_len = dl,
			eff_caps_start = es, eff_caps_len = el,
		})
		_, _ = buf_push(&cls, lc.scratch, core_ir.Core_Handler_Clause{
			op_index = tk.tag, clause_fn = cfn, is_tail_resumptive = true,
		})
	}
	if ca_cnt > 0 {
		needs_grp := ca_cnt > 1 || ca_guarded
		cfn, _ := core_ir.reserve_func(lc.b, make_synth_sym(lc, "__fcl_"), ret_ty, cfl, cabi, {}, sp)
		pk := Pending_Closure_Kind.Inline_Fail_Group if needs_grp else .Inline_Fail_Clause
		_, _ = buf_push(&lc.pending, lc.scratch, Pending_Closure{
			kind = pk, core_fn = cfn, clause_idx = 0 if needs_grp else ca_first,
			stmts_idx = c_start, stmts_end = c_end, aux_id = 0xffff,
			caps_start = cs, caps_len = cl, dicts_start = ds, dicts_len = dl,
			eff_caps_start = es, eff_caps_len = el,
		})
		_, _ = buf_push(&cls, lc.scratch, core_ir.Core_Handler_Clause{
			op_index = 0xffff, clause_fn = cfn, is_tail_resumptive = true,
		})
	}
	ceff := lc.eff_def_to_core[u32(s.eff_fail_id)]
	hid, _ := core_ir.add_handler(
		lc.b, make_synth_sym(lc, "__fh_"), ceff, .Service, buf_slice(&cls), base.INVALID_FUNC, sp,
	)
	hty, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{kind = .Handler, handler_effect_id = ceff})
	hnew, _ := core_ir.emit_handler_new(lc.b, hid, buf_slice(&state_inits), hty, sp)
	return hnew
}

lower_pending_inline_eff_clause :: proc(lc: ^Lower_Ctx, pc: Pending_Closure) {
	s := lc.s
	ic := s.inline_clauses.items[pc.clause_idx]
	ed := s.eff_defs.items[u32(ic.eff_def)]
	op := s.eff_ops.items[ed.ops_start + u32(ic.op_index)]
	cd := ast.ast_get_data(s.ast_mod, ic.ast_node)
	cex := ast.ast_get_extra_slice(s.ast_mod, cd.a, cd.b)
	sp := ast.ast_get_span(s.ast_mod, ic.ast_node)
	targs := get_handler_args(&s.tp, pc.fn_type)
	stmts: Dyn_Buf(base.Core_Id)
	p_locs: Dyn_Buf(core_ir.Local_Id)
	buf_init(&stmts)
	buf_init(&p_locs)
	defer {
		buf_destroy(&stmts, lc.scratch)
		buf_destroy(&p_locs, lc.scratch)
	}
	for pi := u32(0); pi < u32(op.params_len) && int(5 + pi) < len(cex); pi += 1 {
		pt := s.eff_op_params.items[op.params_start + pi]
		if len(targs) > 0 {
			pt = subst_gen_args(s, pt, targs)
		}
		pl, _ := core_ir.add_func_param(lc.b, pc.core_fn, core_ir.Core_Local{
			name = make_synth_sym(lc, "__op"), type_id = lower_type(lc, pt), ownership = .Lent,
		})
		_, _ = buf_push(&p_locs, lc.scratch, pl)
	}
	bidir_caps: Dyn_Buf(Active_Eff_Cap)
	buf_init(&bidir_caps, 8)
	defer buf_destroy(&bidir_caps, lc.scratch)
	bind_op_bidir_cap_params(lc, pc.core_fn, op, &bidir_caps)
	if ic.has_resume {
		rloc, _ := core_ir.add_func_param(lc.b, pc.core_fn, core_ir.Core_Local{
			name = make_synth_sym(lc, "__res"), type_id = lc.cty_poly, ownership = .Lent,
		})
		if ic.resume_local != INVALID_LOCAL {
			lc_set_local(lc, u32(ic.resume_local), rloc)
		}
	}
	restore_pending_caps_and_effs(lc, pc)
	push_active_caps(lc, buf_slice(&bidir_caps))
	for pi := u32(0); pi < p_locs.count; pi += 1 {
		pl := p_locs.items[pi]
		g, _ := core_ir.emit_local_get(lc.b, pl, lc.b.locals.items[u32(pl)].type_id, sp)
		lower_irrefutable_pat_bind(lc, base.Node_Id(cex[5 + pi]), g, &stmts)
	}
	body := lower_block(lc, ic.body_node)
	if stmts.count > 0 {
		_, _ = buf_push(&stmts, lc.scratch, body)
		body, _ = core_ir.emit_seq(lc.b, buf_slice(&stmts), lc.b.types[u32(body)], sp)
	}
	core_ir.set_func_body(lc.b, pc.core_fn, body)
}

@(private = "file")
lower_eff_clause_arm :: proc(
	lc: ^Lower_Ctx,
	ic: Inline_Clause_Plan,
	p_locs: []core_ir.Local_Id,
	rloc: core_ir.Local_Id,
	lbl: core_ir.Label_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	cd := ast.ast_get_data(s.ast_mod, ic.ast_node)
	cex := ast.ast_get_extra_slice(s.ast_mod, cd.a, cd.b)
	if ic.has_resume && ic.resume_local != INVALID_LOCAL && rloc != core_ir.INVALID_LOCAL {
		lc_set_local(lc, u32(ic.resume_local), rloc)
	}
	cond := base.INVALID_CORE
	for pi := u32(0); pi < u32(len(p_locs)) && int(5 + pi) < len(cex); pi += 1 {
		pl := p_locs[pi]
		c := build_pat_cond(lc, base.Node_Id(cex[5 + pi]), pl, lc.b.locals.items[u32(pl)].type_id, sp)
		if c != base.INVALID_CORE {
			if cond == base.INVALID_CORE {
				cond = c
			} else {
				f_lit, _ := core_ir.emit_const_bool(lc.b, lc.cty_bool, false, sp)
				cond, _ = core_ir.emit_if(lc.b, cond, c, f_lit, lc.cty_bool, sp)
			}
		}
	}
	inner: Dyn_Buf(base.Core_Id)
	buf_init(&inner, 8)
	defer buf_destroy(&inner, lc.scratch)
	for pi := u32(0); pi < u32(len(p_locs)) && int(5 + pi) < len(cex); pi += 1 {
		pl := p_locs[pi]
		g, _ := core_ir.emit_local_get(lc.b, pl, lc.b.locals.items[u32(pl)].type_id, sp)
		lower_irrefutable_pat_bind(lc, base.Node_Id(cex[5 + pi]), g, &inner)
	}
	bc := lower_block(lc, ic.body_node)
	brk, _ := core_ir.emit_node(
		lc.b, .Labeled_Break, lc.cty_never,
		core_ir.Core_Node_Data{a = u32(lbl), b = u32(bc)}, {}, {}, .Pure, sp,
	)
	if ic.guard_node != base.INVALID_NODE {
		gc := lower_expr(lc, ic.guard_node)
		nop, _ := core_ir.emit_const_unit(lc.b, lc.cty_unit, sp)
		gb, _ := core_ir.emit_if(lc.b, gc, brk, nop, lc.cty_unit, sp)
		_, _ = buf_push(&inner, lc.scratch, gb)
	} else {
		_, _ = buf_push(&inner, lc.scratch, brk)
	}
	then_c, _ := core_ir.emit_seq(lc.b, buf_slice(&inner), lc.cty_unit, sp)
	if cond == base.INVALID_CORE {
		return then_c
	}
	nop, _ := core_ir.emit_const_unit(lc.b, lc.cty_unit, sp)
	res, _ := core_ir.emit_if(lc.b, cond, then_c, nop, lc.cty_unit, sp)
	return res
}

lower_pending_inline_eff_group :: proc(lc: ^Lower_Ctx, pc: Pending_Closure) {
	s := lc.s
	first_ic := s.inline_clauses.items[pc.clause_idx]
	ed := s.eff_defs.items[u32(first_ic.eff_def)]
	op := s.eff_ops.items[ed.ops_start + pc.aux_id]
	sp := ast.ast_get_span(s.ast_mod, first_ic.ast_node)
	targs := get_handler_args(&s.tp, pc.fn_type)
	p_locs: Dyn_Buf(core_ir.Local_Id)
	stmts: Dyn_Buf(base.Core_Id)
	buf_init(&p_locs)
	buf_init(&stmts)
	defer {
		buf_destroy(&p_locs, lc.scratch)
		buf_destroy(&stmts, lc.scratch)
	}
	for pi := u32(0); pi < u32(op.params_len); pi += 1 {
		pt := s.eff_op_params.items[op.params_start + pi]
		if len(targs) > 0 {
			pt = subst_gen_args(s, pt, targs)
		}
		pl, _ := core_ir.add_func_param(lc.b, pc.core_fn, core_ir.Core_Local{
			name = make_synth_sym(lc, "__op"), type_id = lower_type(lc, pt), ownership = .Lent,
		})
		_, _ = buf_push(&p_locs, lc.scratch, pl)
	}
	bidir_caps: Dyn_Buf(Active_Eff_Cap)
	buf_init(&bidir_caps, 8)
	defer buf_destroy(&bidir_caps, lc.scratch)
	bind_op_bidir_cap_params(lc, pc.core_fn, op, &bidir_caps)
	rloc := core_ir.INVALID_LOCAL
	if pc.is_use_handle {
		rloc, _ = core_ir.add_func_param(lc.b, pc.core_fn, core_ir.Core_Local{
			name = make_synth_sym(lc, "__res"), type_id = lc.cty_poly, ownership = .Lent,
		})
	}
	restore_pending_caps_and_effs(lc, pc)
	push_active_caps(lc, buf_slice(&bidir_caps))
	lbl := core_ir.Label_Id(lc.synth_idx + 1)
	lc.synth_idx += 1
	for ci := pc.stmts_idx; ci < pc.stmts_end; ci += 1 {
		ic := s.inline_clauses.items[ci]
		if u32(ic.op_index) != pc.aux_id {
			continue
		}
		arm := lower_eff_clause_arm(lc, ic, buf_slice(&p_locs), rloc, lbl, sp)
		_, _ = buf_push(&stmts, lc.scratch, arm)
	}
	trap, _ := core_ir.emit_node(
		lc.b, .Defect_Trap, lc.cty_never,
		core_ir.Core_Node_Data{a = u32(core_ir.Defect_Kind.Unreachable)}, {}, {}, .Pure, sp,
	)
	_, _ = buf_push(&stmts, lc.scratch, trap)
	ret_ty := lc.b.funcs.items[u32(pc.core_fn)].ret_type
	seq, _ := core_ir.emit_seq(lc.b, buf_slice(&stmts), ret_ty, sp)
	blk, _ := core_ir.emit_node(
		lc.b, .Labeled_Block, ret_ty,
		core_ir.Core_Node_Data{a = u32(lbl), b = u32(seq)}, {}, {}, .Pure, sp,
	)
	core_ir.set_func_body(lc.b, pc.core_fn, blk)
}

lower_pending_inline_fail_clause :: proc(lc: ^Lower_Ctx, pc: Pending_Closure) {
	s := lc.s
	ic := s.inline_clauses.items[pc.clause_idx]
	sp := ast.ast_get_span(s.ast_mod, ic.ast_node)
	err_cty := lc.cty_error_union if ic.fail_catch_all else lower_type(lc, ic.fail_err_ty)
	eloc, _ := core_ir.add_func_param(lc.b, pc.core_fn, core_ir.Core_Local{
		name = make_synth_sym(lc, "__err"), type_id = err_cty, ownership = .Lent,
	})
	restore_pending_caps_and_effs(lc, pc)
	stmts: Dyn_Buf(base.Core_Id)
	buf_init(&stmts)
	defer buf_destroy(&stmts, lc.scratch)
	eg, _ := core_ir.emit_local_get(lc.b, eloc, err_cty, sp)
	lower_irrefutable_pat_bind(lc, ic.fail_pat_node, eg, &stmts)
	body := lower_block(lc, ic.body_node)
	if stmts.count > 0 {
		_, _ = buf_push(&stmts, lc.scratch, body)
		body, _ = core_ir.emit_seq(lc.b, buf_slice(&stmts), lc.b.types[u32(body)], sp)
	}
	if !ic.fail_irrefut {
		cond := build_pat_cond(lc, ic.fail_pat_node, eloc, err_cty, sp)
		if cond != base.INVALID_CORE {
			eg2, _ := core_ir.emit_local_get(lc.b, eloc, err_cty, sp)
			reraise, _ := core_ir.emit_perform_fail(lc.b, eg2, err_cty, lc.cty_never, sp)
			body, _ = core_ir.emit_if(lc.b, cond, body, reraise, lc.b.types[u32(body)], sp)
		}
	}
	core_ir.set_func_body(lc.b, pc.core_fn, body)
}

lower_pending_inline_fail_group :: proc(lc: ^Lower_Ctx, pc: Pending_Closure) {
	s := lc.s
	is_ca := pc.aux_id == 0xffff
	err_cty := lc.cty_error_union if is_ca else lower_type(lc, pc.body_ty)
	first_sp := ast.ast_get_span(s.ast_mod, s.inline_clauses.items[pc.stmts_idx].ast_node)
	eloc, _ := core_ir.add_func_param(lc.b, pc.core_fn, core_ir.Core_Local{
		name = make_synth_sym(lc, "__err"), type_id = err_cty, ownership = .Lent,
	})
	restore_pending_caps_and_effs(lc, pc)
	lbl := core_ir.Label_Id(lc.synth_idx + 1)
	lc.synth_idx += 1
	stmts: Dyn_Buf(base.Core_Id)
	buf_init(&stmts)
	defer buf_destroy(&stmts, lc.scratch)
	target_td := Type_Def_Id(pc.clause_idx)
	target_tag := u16(pc.aux_id)
	for ci := pc.stmts_idx; ci < pc.stmts_end; ci += 1 {
		ic := s.inline_clauses.items[ci]
		if is_ca {
			if !ic.fail_catch_all {
				continue
			}
			arm := lower_match_arm_step(
				lc, ic.fail_pat_node, ic.guard_node, ic.body_node, eloc, err_cty, lbl, first_sp,
			)
			_, _ = buf_push(&stmts, lc.scratch, arm)
		} else if ic.fail_catch_all {
			w_eg, _ := core_ir.emit_local_get(lc.b, eloc, err_cty, first_sp)
			wrapped, _ := core_ir.emit_node(
				lc.b, .Error_Wrap, lc.cty_error_union,
				core_ir.Core_Node_Data{a = u32(w_eg), b = u32(err_cty)}, {}, {}, .Pure, first_sp,
			)
			wloc := make_temp_local(lc, lc.cty_error_union, wrapped, first_sp, &stmts)
			arm := lower_match_arm_step(
				lc, ic.fail_pat_node, ic.guard_node, ic.body_node,
				wloc, lc.cty_error_union, lbl, first_sp,
			)
			_, _ = buf_push(&stmts, lc.scratch, arm)
		} else if ic.fail_err_td == target_td && (ic.fail_tag_mask & (u64(1) << target_tag)) != 0 {
			arm := lower_match_arm_step(
				lc, ic.fail_pat_node, ic.guard_node, ic.body_node, eloc, err_cty, lbl, first_sp,
			)
			_, _ = buf_push(&stmts, lc.scratch, arm)
		}
		if ic.fail_irrefut && ic.guard_node == base.INVALID_NODE &&
		   (ic.fail_catch_all || (!is_ca && ic.fail_err_td == target_td &&
		    (ic.fail_tag_mask & (u64(1) << target_tag)) != 0)) {
			break
		}
	}
	eg2, _ := core_ir.emit_local_get(lc.b, eloc, err_cty, first_sp)
	reraise, _ := core_ir.emit_perform_fail(lc.b, eg2, err_cty, lc.cty_never, first_sp)
	_, _ = buf_push(&stmts, lc.scratch, reraise)
	ret_ty := lc.b.funcs.items[u32(pc.core_fn)].ret_type
	seq, _ := core_ir.emit_seq(lc.b, buf_slice(&stmts), ret_ty, first_sp)
	blk, _ := core_ir.emit_node(
		lc.b, .Labeled_Block, ret_ty,
		core_ir.Core_Node_Data{a = u32(lbl), b = u32(seq)}, {}, {}, .Pure, first_sp,
	)
	core_ir.set_func_body(lc.b, pc.core_fn, blk)
}

lower_pending_inline_value_clause :: proc(lc: ^Lower_Ctx, pc: Pending_Closure) {
	s := lc.s
	hp := s.handle_plans.items[pc.plan_idx]
	vty := lower_type(lc, hp.body_ty)
	vloc, _ := core_ir.add_func_param(lc.b, pc.core_fn, core_ir.Core_Local{
		name = make_synth_sym(lc, "__v"), type_id = vty, ownership = .Lent,
	})
	restore_pending_caps_and_effs(lc, pc)
	vd := ast.ast_get_data(s.ast_mod, hp.value_clause_node)
	sp := ast.ast_get_span(s.ast_mod, hp.value_clause_node)
	stmts: Dyn_Buf(base.Core_Id)
	buf_init(&stmts)
	defer buf_destroy(&stmts, lc.scratch)
	vg, _ := core_ir.emit_local_get(lc.b, vloc, vty, sp)
	lower_irrefutable_pat_bind(lc, base.Node_Id(vd.b), vg, &stmts)
	body := lower_block(lc, base.Node_Id(vd.a))
	if stmts.count > 0 {
		_, _ = buf_push(&stmts, lc.scratch, body)
		body, _ = core_ir.emit_seq(lc.b, buf_slice(&stmts), lc.b.types[u32(body)], sp)
	}
	core_ir.set_func_body(lc.b, pc.core_fn, body)
}

@(private = "file")
emit_lifted_cps_handle_body :: proc(
	lc: ^Lower_Ctx,
	hp: Handle_Plan,
	plan_idx: u32,
	body_node: base.Node_Id,
	rest_start: u32,
	rest_end: u32,
	is_use_handle: bool,
	is_multi: bool,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	cap_exprs: Dyn_Buf(base.Core_Id)
	buf_init(&cap_exprs)
	defer buf_destroy(&cap_exprs, lc.scratch)
	caps_start := lc.pending_caps.count
	for i := u32(1); i < u32(len(lc.local_map)); i += 1 {
		if lc.local_map[i] != core_ir.INVALID_LOCAL {
			cloc := lc.local_map[i]
			g, _ := core_ir.emit_local_get(lc.b, cloc, lc.b.locals.items[u32(cloc)].type_id, sp)
			_, _ = buf_push(&cap_exprs, lc.scratch, g)
			_, _ = buf_push(&lc.pending_caps, lc.scratch, Local_Sym(i))
		}
	}
	caps_len := u16(lc.pending_caps.count - caps_start)
	ds, dl := capture_active_dicts_pub(lc, &cap_exprs, sp)
	eff_start := lc.pending_eff_caps.count
	for ai := u32(0); ai < lc.active_caps.count; ai += 1 {
		ac := lc.active_caps.items[ai]
		g, _ := core_ir.emit_local_get(lc.b, ac.cap_loc, lc.b.locals.items[u32(ac.cap_loc)].type_id, sp)
		_, _ = buf_push(&cap_exprs, lc.scratch, g)
		_, _ = buf_push(&lc.pending_eff_caps, lc.scratch, ac.eff_def)
	}
	eff_len := u16(lc.pending_eff_caps.count - eff_start)
	bfl: core_ir.Effect_Flags = {.Multi_Shot} if is_multi else {.One_Shot}
	if (.Async in lc.cur_fn_eff_flags) ||
	   row_has_effect_sym(s, hp.body_eff_row, s.prelude.s_async_eff) ||
	   row_has_effect_sym(s, hp.val_eff_row, s.prelude.s_async_eff) {
		bfl += {.Async}
	}
	if row_has_fail_flag(s, hp.body_err_row) || row_has_fail_flag(s, hp.val_err_row) {
		bfl += {.Fail}
	}
	babi := core_ir.compute_abi_mode(bfl)
	bty := lower_type(lc, hp.body_ty)
	lfn, _ := core_ir.reserve_func(lc.b, make_synth_sym(lc, "__cps_b_"), bty, bfl, babi, {}, sp)
	_, _ = buf_push(&lc.pending, lc.scratch, Pending_Closure{
		kind = .Cps_Body_Lift, core_fn = lfn, ast_node = body_node, plan_idx = plan_idx,
		stmts_idx = rest_start, stmts_end = rest_end, is_use_handle = is_use_handle,
		caps_start = caps_start, caps_len = caps_len, dicts_start = ds, dicts_len = dl,
		eff_caps_start = eff_start, eff_caps_len = eff_len,
	})
	call, _ := core_ir.emit_call_direct(lc.b, lfn, nil, buf_slice(&cap_exprs), bty, {}, bfl, babi, sp)
	return call
}

lower_pending_cps_body_lift :: proc(lc: ^Lower_Ctx, pc: Pending_Closure) {
	restore_pending_caps_and_effs(lc, pc)
	sp := ast.ast_get_span(lc.s.ast_mod, pc.ast_node) if pc.ast_node != base.INVALID_NODE else {}
	body: base.Core_Id
	if pc.is_use_handle {
		body = lower_stmt_slice(lc, pc.stmts_idx, pc.stmts_end, sp)
	} else {
		body = lower_block(lc, pc.ast_node)
	}
	core_ir.set_func_body(lc.b, pc.core_fn, body)
}

@(private = "file")
bind_depends_on_layer :: proc(s: ^Sema, bp: Handle_Bind_Plan, layer_start: u32) -> bool {
	for wi := u32(0); wi < u32(bp.wire_len); wi += 1 {
		w := s.handle_wires.items[bp.wire_start + wi]
		if w.provider_bind_idx >= i32(layer_start) {
			return true
		}
	}
	return false
}

@(private = "file")
lower_handle_bind_expr :: proc(
	lc: ^Lower_Ctx,
	bp: Handle_Bind_Plan,
	hp: Handle_Plan,
	layer_caps: []core_ir.Local_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	wires := s.handle_wires.items[bp.wire_start : bp.wire_start + u32(bp.wire_len)]
	switch bp.kind {
	case .Hdl_Ref:
		return lower_handler_new_from_def(lc, bp.hdl_def, nil, wires, layer_caps, sp)
	case .Hdl_Call:
		cd := ast.ast_get_data(s.ast_mod, bp.ast_node)
		citems := ast.ast_get_extra_slice(s.ast_mod, cd.a, cd.b)
		args := citems[1:] if len(citems) > 1 else nil
		return lower_handler_new_from_def(lc, bp.hdl_def, args, wires, layer_caps, sp)
	case .Hdl_Value:
		return lower_expr(lc, bp.ast_node)
	case .Inline_Eff:
		return lower_inline_eff_bind_new(lc, bp, hp, layer_caps, sp)
	case .Inline_Fail:
		return lower_inline_fail_bind_new(lc, bp, hp, layer_caps, sp)
	}
	unreachable()
}

@(private = "file")
collect_single_node_captures :: proc(
	lc: ^Lower_Ctx,
	cnode: base.Node_Id,
	state_inits: ^Dyn_Buf(base.Core_Id),
	sp: base.Byte_Span,
) -> (u32, u16, u32, u16, u32, u16) {
	s := lc.s
	caps_start := lc.pending_caps.count
	for cap in buf_slice(&s.captures) {
		if cap.closure_node != cnode {
			continue
		}
		dup := false
		for j := caps_start; j < lc.pending_caps.count; j += 1 {
			if lc.pending_caps.items[j] == cap.local_sym {
				dup = true
				break
			}
		}
		if !dup {
			cloc := ensure_local_slot(lc, cap.local_sym)
			g, _ := core_ir.emit_local_get(lc.b, cloc, lc.b.locals.items[u32(cloc)].type_id, sp)
			_, _ = buf_push(state_inits, lc.scratch, g)
			_, _ = buf_push(&lc.pending_caps, lc.scratch, cap.local_sym)
		}
	}
	caps_len := u16(lc.pending_caps.count - caps_start)
	dicts_start, dicts_len := capture_active_dicts_pub(lc, state_inits, sp)
	eff_start := lc.pending_eff_caps.count
	for u in buf_slice(&s.closure_eff_uses) {
		if u.closure_node == cnode {
			append_unique_eff_cap_init(lc, eff_start, u.eff_def, nil, nil, state_inits, sp)
		}
	}
	eff_len := u16(lc.pending_eff_caps.count - eff_start)
	return caps_start, caps_len, dicts_start, dicts_len, eff_start, eff_len
}

@(private = "file")
reserve_inline_value_clause :: proc(
	lc: ^Lower_Ctx,
	hp: Handle_Plan,
	plan_idx: u32,
	state_inits: ^Dyn_Buf(base.Core_Id),
	sp: base.Byte_Span,
) -> (base.Func_Id, core_ir.Effect_Flags, core_ir.Abi_Mode) {
	cs, cl, ds, dl, es, el := collect_single_node_captures(lc, hp.value_clause_node, state_inits, sp)
	rty := lower_type(lc, hp.result_ty)
	vfl, vabi := value_clause_eff_flags_and_abi(lc, hp)
	ret_fn, _ := core_ir.reserve_func(lc.b, make_synth_sym(lc, "__val_"), rty, vfl, vabi, {}, sp)
	_, _ = buf_push(&lc.pending, lc.scratch, Pending_Closure{
		kind = .Inline_Value_Clause, core_fn = ret_fn, plan_idx = plan_idx,
		caps_start = cs, caps_len = cl, dicts_start = ds, dicts_len = dl,
		eff_caps_start = es, eff_caps_len = el,
	})
	return ret_fn, vfl, vabi
}

@(private = "file")
value_clause_eff_flags_and_abi :: proc(
	lc: ^Lower_Ctx,
	hp: Handle_Plan,
) -> (core_ir.Effect_Flags, core_ir.Abi_Mode) {
	vfl := row_eff_flags(lc, hp.val_eff_row, hp.val_err_row)
	return vfl, core_ir.compute_abi_mode(vfl)
}

@(private = "file")
lower_handle_innermost_body :: proc(
	lc: ^Lower_Ctx,
	hp: Handle_Plan,
	plan_idx: u32,
	layer_shape: core_ir.Handler_Shape,
	body_node: base.Node_Id,
	rest_start: u32,
	rest_end: u32,
	is_use_handle: bool,
	preset_ret_fn: base.Func_Id,
	sp: base.Byte_Span,
) -> (base.Core_Id, base.Func_Id) {
	ret_fn := preset_ret_fn
	if ret_fn == base.INVALID_FUNC {
		for bi := u32(0); bi < u32(hp.binds_len); bi += 1 {
			bp := lc.s.handle_binds.items[hp.binds_start + bi]
			if (bp.kind == .Hdl_Ref || bp.kind == .Hdl_Call) && bp.hdl_def != INVALID_HDL_DEF {
				hd := lc.s.hdl_defs.items[u32(bp.hdl_def)]
				if hd.has_value_clause && hd.core_ret_fn != base.INVALID_FUNC {
					ret_fn = hd.core_ret_fn
					break
				}
			}
		}
	}
	is_ctrl := layer_shape == .One_Shot_Control || layer_shape == .Multi_Shot_Control
	if is_ctrl && !lc.cur_fn_is_cps {
		body := emit_lifted_cps_handle_body(
			lc, hp, plan_idx, body_node, rest_start, rest_end, is_use_handle,
			layer_shape == .Multi_Shot_Control, sp,
		)
		return body, ret_fn
	}
	if is_use_handle {
		return lower_stmt_slice(lc, rest_start, rest_end, sp), ret_fn
	}
	return lower_block(lc, body_node), ret_fn
}

@(private = "file")
handle_scope_eff_and_abi :: proc(
	lc: ^Lower_Ctx,
	hp: Handle_Plan,
) -> (core_ir.Effect_Flags, core_ir.Abi_Mode) {
	s := lc.s
	hfl: core_ir.Effect_Flags = {.Fail} if hp.residual_has_fail else {}
	if (.Async in lc.cur_fn_eff_flags) ||
	   row_has_effect_sym(s, hp.body_eff_row, s.prelude.s_async_eff) ||
	   row_has_effect_sym(s, hp.val_eff_row, s.prelude.s_async_eff) {
		hfl += {.Async}
	}
	if lc.cur_fn_is_cps {
		return hfl, .Async_Cps if .Async in hfl else .Cps
	}
	return hfl, core_ir.compute_abi_mode(hfl)
}

@(private = "file")
append_inline_val_binding :: proc(
	lc: ^Lower_Ctx,
	hp: Handle_Plan,
	plan_idx: u32,
	binds: ^Dyn_Buf(core_ir.Handle_Binding),
	sp: base.Byte_Span,
) -> base.Func_Id {
	val_inits: Dyn_Buf(base.Core_Id)
	buf_init(&val_inits)
	defer buf_destroy(&val_inits, lc.scratch)
	ret_fn, _, _ := reserve_inline_value_clause(lc, hp, plan_idx, &val_inits, sp)
	if val_inits.count > 0 {
		ceff := lc.eff_def_to_core[u32(lc.s.eff_async_id)]
		vhid, _ := core_ir.add_handler(
			lc.b, make_synth_sym(lc, "__vh_"), ceff, .Service, nil, ret_fn, sp,
		)
		hty, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{
			kind = .Handler, handler_effect_id = ceff,
		})
		vloc, _ := core_ir.add_func_local(lc.b, lc.cur_core_fn, core_ir.Core_Local{
			name = make_synth_sym(lc, "__vcap_"), type_id = hty, is_cap = true,
		})
		vhnew, _ := core_ir.emit_handler_new(lc.b, vhid, buf_slice(&val_inits), hty, sp)
		_, _ = buf_push(binds, lc.scratch, core_ir.Handle_Binding{
			cap_local = vloc, handler_expr = vhnew,
		})
	}
	return ret_fn
}

@(private = "file")
lower_handle_layer :: proc(
	lc: ^Lower_Ctx,
	plan_idx: u32,
	bind_idx: u32,
	layer_caps: []core_ir.Local_Id,
	body_node: base.Node_Id,
	rest_start: u32,
	rest_end: u32,
	is_use_handle: bool,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	hp := s.handle_plans.items[plan_idx]
	total := u32(hp.binds_len)
	end_idx := bind_idx + 1
	for end_idx < total {
		if bind_depends_on_layer(s, s.handle_binds.items[hp.binds_start + end_idx], bind_idx) {
			break
		}
		end_idx += 1
	}
	binds: Dyn_Buf(core_ir.Handle_Binding)
	buf_init(&binds, end_idx - bind_idx + 1)
	defer buf_destroy(&binds, lc.scratch)
	layer_shape: core_ir.Handler_Shape = .Service
	saved_caps := lc.active_caps.count
	preset_ret_fn := base.INVALID_FUNC
	if end_idx == total && hp.has_value_clause {
		preset_ret_fn = append_inline_val_binding(lc, hp, plan_idx, &binds, sp)
	}
	for bi := bind_idx; bi < end_idx; bi += 1 {
		bp := s.handle_binds.items[hp.binds_start + bi]
		hexpr := lower_handle_bind_expr(lc, bp, hp, layer_caps, sp)
		_, _ = buf_push(&binds, lc.scratch, core_ir.Handle_Binding{
			cap_local = layer_caps[bi], handler_expr = hexpr,
		})
		if bp.shape == .Multi_Shot_Control {
			layer_shape = .Multi_Shot_Control
		} else if bp.shape == .One_Shot_Control && layer_shape != .Multi_Shot_Control {
			layer_shape = .One_Shot_Control
		}
		if bp.eff_def != INVALID_EFF_DEF && bp.eff_def != s.eff_fail_id {
			_, _ = buf_push(&lc.active_caps, lc.scratch, Active_Eff_Cap{
				eff_def = bp.eff_def, cap_loc = layer_caps[bi], shape = bp.shape,
			})
		}
	}
	inner_body: base.Core_Id
	ret_fn := base.INVALID_FUNC
	if end_idx < total {
		inner_body = lower_handle_layer(
			lc, plan_idx, end_idx, layer_caps, body_node, rest_start, rest_end, is_use_handle, sp,
		)
	} else {
		inner_body, ret_fn = lower_handle_innermost_body(
			lc, hp, plan_idx, layer_shape, body_node, rest_start, rest_end, is_use_handle,
			preset_ret_fn, sp,
		)
	}
	lc.active_caps.count = saved_caps
	out_ty := lower_type(lc, hp.result_ty)
	hfl, habi := handle_scope_eff_and_abi(lc, hp)
	id, _ := core_ir.emit_handle_scope(
		lc.b, layer_shape, inner_body, buf_slice(&binds), ret_fn, out_ty, hfl, habi, sp,
	)
	return id
}

lower_handle_plan :: proc(
	lc: ^Lower_Ctx,
	plan_idx: u32,
	body_node: base.Node_Id,
	rest_start: u32,
	rest_end: u32,
	is_use_handle: bool,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	if plan_idx == 0 || plan_idx >= s.handle_plans.count {
		if is_use_handle {
			return lower_stmt_slice(lc, rest_start, rest_end, sp)
		}
		return lower_block(lc, body_node)
	}
	hp := s.handle_plans.items[plan_idx]
	if hp.binds_len == 0 {
		body := lower_stmt_slice(lc, rest_start, rest_end, sp) if is_use_handle else
			lower_block(lc, body_node)
		if !hp.has_value_clause {
			return body
		}
		rty := lower_type(lc, hp.result_ty)
		val_inits: Dyn_Buf(base.Core_Id)
		buf_init(&val_inits)
		defer buf_destroy(&val_inits, lc.scratch)
		ret_fn, vfl, vabi := reserve_inline_value_clause(lc, hp, plan_idx, &val_inits, sp)
		args := [1]base.Core_Id{body}
		call, _ := core_ir.emit_call_direct(
			lc.b, ret_fn, args[:], buf_slice(&val_inits), rty, {}, vfl, vabi, sp,
		)
		return call
	}
	layer_caps, _ := alloc_zero_slice(lc.scratch, core_ir.Local_Id, u32(hp.binds_len))
	defer free_typed_slice(lc.scratch, layer_caps)
	for bi := u32(0); bi < u32(hp.binds_len); bi += 1 {
		bp := s.handle_binds.items[hp.binds_start + bi]
		ceff := base.INVALID_EFFECT
		if bp.eff_def != INVALID_EFF_DEF {
			ceff = lc.eff_def_to_core[u32(bp.eff_def)]
		}
		hty, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{
			kind = .Handler, handler_effect_id = ceff,
		})
		cloc, _ := core_ir.add_func_local(lc.b, lc.cur_core_fn, core_ir.Core_Local{
			name = make_synth_sym(lc, "__hcap_"), type_id = hty, is_cap = true,
		})
		layer_caps[bi] = cloc
	}
	lc.tail_barrier += 1
	res := lower_handle_layer(
		lc, plan_idx, 0, layer_caps, body_node, rest_start, rest_end, is_use_handle, sp,
	)
	lc.tail_barrier -= 1
	return res
}
