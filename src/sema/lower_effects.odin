package sema

import "exp:ast"
import "exp:base"
import "exp:core_ir"

reserve_all_effects :: proc(lc: ^Lower_Ctx) {
	s := lc.s
	for i := u32(1); i < s.hdl_defs.count; i += 1 {
		hd := s.hdl_defs.items[i]
		if hd.target_eff == INVALID_EFF_DEF || int(hd.target_eff) >= len(lc.eff_is_control) {
			continue
		}
		if hd.shape == .One_Shot_Control || hd.shape == .Multi_Shot_Control {
			lc.eff_is_control[u32(hd.target_eff)] = true
		}
		if hd.shape == .Multi_Shot_Control {
			lc.eff_is_multi[u32(hd.target_eff)] = true
		}
	}
	for bp in buf_slice(&s.handle_binds) {
		if bp.eff_def == INVALID_EFF_DEF || int(bp.eff_def) >= len(lc.eff_is_control) {
			continue
		}
		if bp.shape == .One_Shot_Control || bp.shape == .Multi_Shot_Control {
			lc.eff_is_control[u32(bp.eff_def)] = true
		}
		if bp.shape == .Multi_Shot_Control {
			lc.eff_is_multi[u32(bp.eff_def)] = true
		}
	}
	for i := u32(1); i < s.eff_defs.count; i += 1 {
		ed := s.eff_defs.items[i]
		sh: core_ir.Handler_Shape = .Service
		if lc.eff_is_multi[i] {
			sh = .Multi_Shot_Control
		} else if lc.eff_is_control[i] {
			sh = .One_Shot_Control
		}
		cid, _ := core_ir.add_effect(lc.b, ed.name, nil, sh, ed.span)
		lc.eff_def_to_core[i] = cid
	}
	esc_sym, _ := base.intern_string(s.interner, "Escape")
	lc.eff_escape_core, _ = core_ir.add_effect(lc.b, esc_sym, nil, .Abortive)
}

populate_all_effects :: proc(lc: ^Lower_Ctx) {
	s := lc.s
	ops_buf: Dyn_Buf(core_ir.Core_Effect_Op_Desc)
	ptys: Dyn_Buf(base.Type_Id)
	buf_init(&ops_buf)
	buf_init(&ptys)
	defer {
		buf_destroy(&ops_buf, lc.scratch)
		buf_destroy(&ptys, lc.scratch)
	}
	for i := u32(1); i < s.eff_defs.count; i += 1 {
		ed := s.eff_defs.items[i]
		ceff := lc.eff_def_to_core[i]
		buf_clear(&ops_buf)
		if i == u32(s.eff_fail_id) {
			p := [1]base.Type_Id{lc.cty_poly}
			ps0, pl0, _ := core_ir.add_type_id_list(lc.b, p[:])
			r0, _ := base.intern_string(s.interner, "raise")
			r1, _ := base.intern_string(s.interner, "raise_tag")
			_, _ = buf_push(&ops_buf, lc.scratch, core_ir.Core_Effect_Op_Desc{
				name = r0, params_start = ps0, params_len = pl0, ret_type = lc.cty_never,
				is_abortive = true,
			})
			_, _ = buf_push(&ops_buf, lc.scratch, core_ir.Core_Effect_Op_Desc{
				name = r1, params_start = ps0, params_len = pl0, ret_type = lc.cty_never,
				is_abortive = true,
			})
		} else {
			for oi := u32(0); oi < u32(ed.ops_len); oi += 1 {
				op := s.eff_ops.items[ed.ops_start + oi]
				buf_clear(&ptys)
				for pi := u32(0); pi < u32(op.params_len); pi += 1 {
					_, _ = buf_push(&ptys, lc.scratch, lower_type(lc, s.eff_op_params.items[op.params_start + pi]))
				}
				ps, pl, _ := core_ir.add_type_id_list(lc.b, buf_slice(&ptys))
				_, _ = buf_push(&ops_buf, lc.scratch, core_ir.Core_Effect_Op_Desc{
					name          = op.name,
					params_start  = ps,
					params_len    = pl,
					ret_type      = lower_type(lc, op.ret_type),
					is_resumable  = lc.eff_is_control[i],
					is_multi_shot = lc.eff_is_multi[i],
				})
			}
		}
		if ops_buf.count > 0 {
			st := lc.b.effect_ops.count
			for opd in buf_slice(&ops_buf) {
				_, _ = buf_push_core_eff_op(lc.b, opd)
			}
			lc.b.effects.items[u32(ceff)].ops_start = st
			lc.b.effects.items[u32(ceff)].ops_len = u16(ops_buf.count)
		}
	}
	ep := [1]base.Type_Id{lc.cty_poly}
	eps, epl, _ := core_ir.add_type_id_list(lc.b, ep[:])
	esym, _ := base.intern_string(s.interner, "exit")
	est := lc.b.effect_ops.count
	_, _ = buf_push_core_eff_op(lc.b, core_ir.Core_Effect_Op_Desc{
		name = esym, params_start = eps, params_len = epl, ret_type = lc.cty_never, is_abortive = true,
	})
	lc.b.effects.items[u32(lc.eff_escape_core)].ops_start = est
	lc.b.effects.items[u32(lc.eff_escape_core)].ops_len = 1
}

@(private = "file")
buf_push_core_eff_op :: proc(
	b: ^core_ir.Core_Builder,
	op: core_ir.Core_Effect_Op_Desc,
) -> (u32, bool) {
	if b.effect_ops.count >= b.effect_ops.max {
		return 0, false
	}
	if int(b.effect_ops.count) >= len(b.effect_ops.items) {
		nc := max(u32(16), u32(len(b.effect_ops.items)) * 2)
		if nc > b.effect_ops.max {
			nc = b.effect_ops.max
		}
		raw, err := b.arena.procedure(
			b.arena.data,
			.Resize_Non_Zeroed if len(b.effect_ops.items) > 0 else .Alloc_Non_Zeroed,
			int(nc) * size_of(core_ir.Core_Effect_Op_Desc),
			align_of(core_ir.Core_Effect_Op_Desc),
			raw_data(b.effect_ops.items) if len(b.effect_ops.items) > 0 else nil,
			len(b.effect_ops.items) * size_of(core_ir.Core_Effect_Op_Desc),
		)
		if err != nil {
			return 0, false
		}
		b.effect_ops.items = ([^]core_ir.Core_Effect_Op_Desc)(raw_data(raw))[:nc]
	}
	idx := b.effect_ops.count
	b.effect_ops.items[idx] = op
	b.effect_ops.count += 1
	return idx, true
}

@(private = "file")
clause_eff_flags_and_abi :: proc(
	s: ^Sema,
	has_resume: bool,
	is_multi: bool,
	eff_row_a: base.Row_Id,
	eff_row_b: base.Row_Id,
	err_row_a: base.Row_Id,
	err_row_b: base.Row_Id,
) -> (core_ir.Effect_Flags, core_ir.Abi_Mode) {
	fl: core_ir.Effect_Flags = {}
	if row_has_effect_sym(s, eff_row_a, s.prelude.s_async_eff) ||
	   row_has_effect_sym(s, eff_row_b, s.prelude.s_async_eff) {
		fl += {.Async}
	}
	if row_has_fail_flag(s, err_row_a) || row_has_fail_flag(s, err_row_b) {
		fl += {.Fail}
	}
	if has_resume {
		fl += {.Multi_Shot} if is_multi else {.One_Shot}
	}
	return fl, core_ir.compute_abi_mode(fl)
}

reserve_all_handlers :: proc(lc: ^Lower_Ctx) {
	s := lc.s
	cls: Dyn_Buf(core_ir.Core_Handler_Clause)
	buf_init(&cls)
	defer buf_destroy(&cls, lc.scratch)
	for i := u32(1); i < s.hdl_defs.count; i += 1 {
		hd := s.hdl_defs.items[i]
		if hd.is_imported || hd.target_eff == INVALID_EFF_DEF {
			continue
		}
		buf_clear(&cls)
		ta_end := hd.target_args_start + u32(hd.target_args_len)
		targs := s.hdl_target_args.items[hd.target_args_start:ta_end]
		for ci := u32(0); ci < u32(hd.clauses_len); ci += 1 {
			cl := s.hdl_clauses.items[hd.clauses_start + ci]
			op, op_idx, ok := find_eff_op(s, hd.target_eff, cl.op_name)
			if !ok {
				continue
			}
			op_ret := subst_gen_args(s, op.ret_type, targs) if len(targs) > 0 else op.ret_type
			ret_ty := lower_type(lc, hd.out_ret_ty) if cl.has_resume else lower_type(lc, op_ret)
			is_ms := hd.shape == .Multi_Shot_Control
			cfl, cabi := clause_eff_flags_and_abi(
				s, cl.has_resume, is_ms, op.effect_row, cl.eff_row, op.error_row, cl.err_row,
			)
			cfn, _ := core_ir.reserve_func(
				lc.b, make_synth_sym(lc, "__hcl_"), ret_ty, cfl, cabi, {}, hd.span,
			)
			_, _ = buf_push(&lc.pending, lc.scratch, Pending_Closure{
				kind       = .Hdl_Clause,
				core_fn    = cfn,
				hdl_id     = hd.id,
				clause_idx = hd.clauses_start + ci,
			})
			_, _ = buf_push(&cls, lc.scratch, core_ir.Core_Handler_Clause{
				op_index           = op_idx,
				clause_fn          = cfn,
				is_tail_resumptive = !cl.has_resume,
				uses_resume        = cl.has_resume,
				is_multi_shot      = is_ms && cl.has_resume,
			})
		}
		ret_fn := base.INVALID_FUNC
		if hd.has_value_clause {
			vty := lower_type(lc, hd.out_ret_ty)
			vfl, vabi := clause_eff_flags_and_abi(
				s, false, false, hd.val_eff_row, base.INVALID_ROW, hd.val_err_row, base.INVALID_ROW,
			)
			ret_fn, _ = core_ir.reserve_func(
				lc.b, make_synth_sym(lc, "__hval_"), vty, vfl, vabi, {}, hd.span,
			)
			_, _ = buf_push(&lc.pending, lc.scratch, Pending_Closure{
				kind = .Hdl_Value_Clause, core_fn = ret_fn, hdl_id = hd.id,
			})
		}
		ceff := lc.eff_def_to_core[u32(hd.target_eff)]
		hid, _ := core_ir.add_handler(lc.b, hd.name, ceff, hd.shape, buf_slice(&cls), ret_fn, hd.span)
		lc.hdl_def_to_core[i] = hid
		s.hdl_defs.items[i].core_ret_fn = ret_fn
	}
}

add_fn_eff_cap_params :: proc(lc: ^Lower_Ctx, cfn: base.Func_Id, fd: Fn_Def) {
	s := lc.s
	for ci := u32(0); ci < u32(fd.eff_caps_len); ci += 1 {
		eid := s.fn_eff_caps.items[fd.eff_caps_start + ci].eff_def
		hty, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{
			kind = .Handler, handler_effect_id = lc.eff_def_to_core[u32(eid)],
		})
		cloc, _ := core_ir.add_func_cap_param(lc.b, cfn, core_ir.Core_Local{
			name = make_synth_sym(lc, "__cap_"), type_id = hty, ownership = .Lent, is_cap = true,
		})
		sh: core_ir.Handler_Shape = .Service
		if lc.eff_is_multi[u32(eid)] {
			sh = .Multi_Shot_Control
		} else if lc.eff_is_control[u32(eid)] {
			sh = .One_Shot_Control
		}
		_, _ = buf_push(&lc.active_caps, lc.scratch, Active_Eff_Cap{
			eff_def = eid, cap_loc = cloc, shape = sh,
		})
	}
}

find_active_cap :: proc(
	lc: ^Lower_Ctx,
	eff_id: Eff_Def_Id,
) -> (core_ir.Local_Id, core_ir.Handler_Shape, bool) {
	for i := int(lc.active_caps.count) - 1; i >= 0; i -= 1 {
		ac := lc.active_caps.items[i]
		if ac.eff_def == eff_id {
			return ac.cap_loc, ac.shape, true
		}
	}
	return core_ir.INVALID_LOCAL, .Service, false
}

build_call_eff_caps :: proc(
	lc: ^Lower_Ctx,
	fn_id: Fn_Def_Id,
	out_caps: ^Dyn_Buf(base.Core_Id),
	sp: base.Byte_Span,
) {
	s := lc.s
	fd := s.fn_defs.items[u32(fn_id)]
	for ci := u32(0); ci < u32(fd.eff_caps_len); ci += 1 {
		eid := s.fn_eff_caps.items[fd.eff_caps_start + ci].eff_def
		if cloc, _, ok := find_active_cap(lc, eid); ok {
			ty := lc.b.locals.items[u32(cloc)].type_id
			g, _ := core_ir.emit_local_get(lc.b, cloc, ty, sp)
			_, _ = buf_push(out_caps, lc.scratch, g)
		} else {
			_, _ = buf_push(out_caps, lc.scratch, emit_unit(lc, sp))
		}
	}
}

@(private = "file")
bind_hdl_state_cap_params :: proc(lc: ^Lower_Ctx, cfn: base.Func_Id, hd: Hdl_Def) {
	s := lc.s
	for pi := u32(0); pi < u32(hd.params_len); pi += 1 {
		lsym := s.fn_param_locals.items[hd.params_start + pi]
		loc := s.locals.items[u32(lsym)]
		cty := lower_type(lc, loc.type_id)
		cloc, _ := core_ir.add_func_cap_param(lc.b, cfn, core_ir.Core_Local{
			name = loc.name, type_id = cty, ownership = .Lent, is_cap = true,
		})
		lc_set_local(lc, u32(lsym), cloc)
	}
	for ii := u32(0); ii < u32(hd.init_locals_len); ii += 1 {
		lsym := s.fn_param_locals.items[hd.init_locals_start + ii]
		loc := s.locals.items[u32(lsym)]
		cty := lower_type(lc, loc.type_id)
		if loc.mutated_by_do {
			cty, _ = core_ir.add_type(lc.b, core_ir.Core_Type_Desc{kind = .Ref, elem_type = cty})
			lc_set_boxed(lc, u32(lsym))
		}
		cloc, _ := core_ir.add_func_cap_param(lc.b, cfn, core_ir.Core_Local{
			name = loc.name, type_id = cty, ownership = .Lent, is_cap = true,
		})
		lc_set_local(lc, u32(lsym), cloc)
	}
	for ri := u32(0); ri < u32(hd.req_caps_len); ri += 1 {
		eid := s.hdl_req_caps.items[hd.req_caps_start + ri]
		hty, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{
			kind = .Handler, handler_effect_id = lc.eff_def_to_core[u32(eid)],
		})
		cloc, _ := core_ir.add_func_cap_param(lc.b, cfn, core_ir.Core_Local{
			name = make_synth_sym(lc, "__hcap_"), type_id = hty, ownership = .Lent, is_cap = true,
		})
		sh: core_ir.Handler_Shape = .Multi_Shot_Control if lc.eff_is_multi[u32(eid)] else (
			.One_Shot_Control if lc.eff_is_control[u32(eid)] else .Service
		)
		_, _ = buf_push(&lc.active_caps, lc.scratch, Active_Eff_Cap{
			eff_def = eid, cap_loc = cloc, shape = sh,
		})
	}
}

push_active_caps :: proc(lc: ^Lower_Ctx, caps: []Active_Eff_Cap) {
	for ac in caps {
		_, _ = buf_push(&lc.active_caps, lc.scratch, ac)
	}
}

bind_op_bidir_cap_params :: proc(
	lc: ^Lower_Ctx,
	cfn: base.Func_Id,
	op: Eff_Op_Def,
	out_caps: ^Dyn_Buf(Active_Eff_Cap),
) {
	s := lc.s
	effs: Dyn_Buf(Eff_Def_Id)
	buf_init(&effs, 8)
	defer buf_destroy(&effs, lc.scratch)
	collect_sorted_row_cap_effs(s, op.effect_row, &effs)
	for eid in buf_slice(&effs) {
		hty, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{
			kind = .Handler, handler_effect_id = lc.eff_def_to_core[u32(eid)],
		})
		cloc, _ := core_ir.add_func_param(lc.b, cfn, core_ir.Core_Local{
			name = make_synth_sym(lc, "__bcap_"), type_id = hty, ownership = .Lent, is_cap = true,
		})
		sh: core_ir.Handler_Shape = .Multi_Shot_Control if lc.eff_is_multi[u32(eid)] else (
			.One_Shot_Control if lc.eff_is_control[u32(eid)] else .Service
		)
		_, _ = buf_push(out_caps, lc.scratch, Active_Eff_Cap{
			eff_def = eid, cap_loc = cloc, shape = sh,
		})
	}
}

@(private = "file")
append_op_bidir_cap_args :: proc(
	lc: ^Lower_Ctx,
	op: Eff_Op_Def,
	cargs: ^Dyn_Buf(base.Core_Id),
	sp: base.Byte_Span,
) {
	effs: Dyn_Buf(Eff_Def_Id)
	buf_init(&effs, 8)
	defer buf_destroy(&effs, lc.scratch)
	collect_sorted_row_cap_effs(lc.s, op.effect_row, &effs)
	for eid in buf_slice(&effs) {
		if cloc, _, ok := find_active_cap(lc, eid); ok {
			ty := lc.b.locals.items[u32(cloc)].type_id
			g, _ := core_ir.emit_local_get(lc.b, cloc, ty, sp)
			_, _ = buf_push(cargs, lc.scratch, g)
		} else {
			_, _ = buf_push(cargs, lc.scratch, emit_unit(lc, sp))
		}
	}
}

lower_pending_hdl_clause :: proc(lc: ^Lower_Ctx, pc: Pending_Closure) {
	s := lc.s
	hd := s.hdl_defs.items[u32(pc.hdl_id)]
	cl := s.hdl_clauses.items[pc.clause_idx]
	cd := ast.ast_get_data(s.ast_mod, cl.ast_node)
	cex := ast.ast_get_extra_slice(s.ast_mod, cd.a, cd.b)
	op, _, _ := find_eff_op(s, hd.target_eff, cl.op_name)
	ta_end := hd.target_args_start + u32(hd.target_args_len)
	targs := s.hdl_target_args.items[hd.target_args_start:ta_end]
	stmts: Dyn_Buf(base.Core_Id)
	p_locs: Dyn_Buf(core_ir.Local_Id)
	bidir_caps: Dyn_Buf(Active_Eff_Cap)
	buf_init(&stmts)
	buf_init(&p_locs)
	buf_init(&bidir_caps, 8)
	defer {
		buf_destroy(&stmts, lc.scratch)
		buf_destroy(&p_locs, lc.scratch)
		buf_destroy(&bidir_caps, lc.scratch)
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
	bind_op_bidir_cap_params(lc, pc.core_fn, op, &bidir_caps)
	if cl.has_resume {
		rloc, _ := core_ir.add_func_param(lc.b, pc.core_fn, core_ir.Core_Local{
			name = make_synth_sym(lc, "__res"), type_id = lc.cty_poly, ownership = .Lent,
		})
		if cl.resume_local != INVALID_LOCAL {
			lc_set_local(lc, u32(cl.resume_local), rloc)
		}
	}
	bind_hdl_state_cap_params(lc, pc.core_fn, hd)
	push_active_caps(lc, buf_slice(&bidir_caps))
	sp := ast.ast_get_span(s.ast_mod, cl.ast_node)
	for pi := u32(0); pi < p_locs.count; pi += 1 {
		pl := p_locs.items[pi]
		g, _ := core_ir.emit_local_get(lc.b, pl, lc.b.locals.items[u32(pl)].type_id, sp)
		lower_irrefutable_pat_bind(lc, base.Node_Id(cex[5 + pi]), g, &stmts)
	}
	body := lower_block(lc, cl.body_node)
	if stmts.count > 0 {
		_, _ = buf_push(&stmts, lc.scratch, body)
		body, _ = core_ir.emit_seq(lc.b, buf_slice(&stmts), lc.b.types[u32(body)], sp)
	}
	core_ir.set_func_body(lc.b, pc.core_fn, body)
}

lower_pending_hdl_value_clause :: proc(lc: ^Lower_Ctx, pc: Pending_Closure) {
	s := lc.s
	hd := s.hdl_defs.items[u32(pc.hdl_id)]
	vty := lower_type(lc, hd.body_ret_ty)
	vloc, _ := core_ir.add_func_param(lc.b, pc.core_fn, core_ir.Core_Local{
		name = make_synth_sym(lc, "__v"), type_id = vty, ownership = .Lent,
	})
	bind_hdl_state_cap_params(lc, pc.core_fn, hd)
	vd := ast.ast_get_data(s.ast_mod, hd.value_clause_node)
	sp := ast.ast_get_span(s.ast_mod, hd.value_clause_node)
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
resolve_hdl_req_cap_expr :: proc(
	lc: ^Lower_Ctx,
	eid: Eff_Def_Id,
	wires: []Handle_Wire_Dep,
	layer_caps: []core_ir.Local_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	cap_loc := core_ir.INVALID_LOCAL
	for w in wires {
		if w.eff_def == eid && w.provider_bind_idx >= 0 && int(w.provider_bind_idx) < len(layer_caps) {
			cap_loc = layer_caps[w.provider_bind_idx]
			break
		}
	}
	if cap_loc == core_ir.INVALID_LOCAL {
		cap_loc, _, _ = find_active_cap(lc, eid)
	}
	if cap_loc != core_ir.INVALID_LOCAL {
		g, _ := core_ir.emit_local_get(lc.b, cap_loc, lc.b.locals.items[u32(cap_loc)].type_id, sp)
		return g
	}
	return emit_unit(lc, sp)
}

@(private = "file")
lower_imported_handler_new :: proc(
	lc: ^Lower_Ctx,
	hd: Hdl_Def,
	arg_nodes: []u32,
	wires: []Handle_Wire_Dep,
	layer_caps: []core_ir.Local_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	cargs, caps: Dyn_Buf(base.Core_Id)
	buf_init(&cargs, u32(hd.params_len))
	buf_init(&caps, 8)
	defer {
		buf_destroy(&cargs, lc.scratch)
		buf_destroy(&caps, lc.scratch)
	}
	for pi := u32(0); pi < u32(hd.params_len); pi += 1 {
		av := emit_unit(lc, sp)
		if int(pi) < len(arg_nodes) {
			av = lower_expr(lc, base.Node_Id(arg_nodes[pi]))
		}
		_, _ = buf_push(&cargs, lc.scratch, av)
	}
	cfd := s.fn_defs.items[u32(hd.ctor_fn)]
	for ci := u32(0); ci < u32(cfd.eff_caps_len); ci += 1 {
		eid := s.fn_eff_caps.items[cfd.eff_caps_start + ci].eff_def
		_, _ = buf_push(&caps, lc.scratch, resolve_hdl_req_cap_expr(lc, eid, wires, layer_caps, sp))
	}
	hty, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{
		kind = .Handler, handler_effect_id = lc.eff_def_to_core[u32(hd.target_eff)],
	})
	return emit_call_sema_fn_at(
		lc, base.INVALID_NODE, hd.ctor_fn, buf_slice(&cargs), hty, {}, sp, buf_slice(&caps),
	)
}

lower_synth_hdl_ctor_fn :: proc(lc: ^Lower_Ctx, fd: Fn_Def, cfn: base.Func_Id) {
	s := lc.s
	hd := s.hdl_defs.items[u32(fd.synth_hdl_id)]
	lc.cur_core_fn = cfn
	lc.cur_fn_is_cps = fd.is_cps
	lc.cur_fn_eff_flags = fd.effect_flags
	lc.cur_spec_async = false
	lc.cur_spec_fail = false
	lc.tail_barrier = 0
	buf_clear(&lc.cur_dict_params)
	buf_clear(&lc.active_caps)
	buf_clear(&lc.escape_routes)
	lc_reset_locals(lc)
	core_ir.begin_func_locals(lc.b, cfn)
	stmts, inits: Dyn_Buf(base.Core_Id)
	buf_init(&stmts)
	buf_init(&inits)
	defer {
		buf_destroy(&stmts, lc.scratch)
		buf_destroy(&inits, lc.scratch)
	}
	for pi := u32(0); pi < u32(hd.params_len); pi += 1 {
		lsym := s.fn_param_locals.items[hd.params_start + pi]
		loc := s.locals.items[u32(lsym)]
		pty := lower_type(lc, loc.type_id)
		ploc, _ := core_ir.add_func_param(lc.b, cfn, core_ir.Core_Local{
			name = loc.name, type_id = pty, ownership = .Lent,
		})
		lc_set_local(lc, u32(lsym), ploc)
		g, _ := core_ir.emit_local_get(lc.b, ploc, pty, hd.span)
		_, _ = buf_push(&inits, lc.scratch, g)
	}
	add_fn_eff_cap_params(lc, cfn, fd)
	init_stmts := ast.ast_get_extra_slice(s.ast_mod, hd.init_start, hd.init_start + u32(hd.init_len))
	for raw in init_stmts {
		_, _ = buf_push(&stmts, lc.scratch, lower_stmt(lc, base.Node_Id(raw)))
	}
	for ii := u32(0); ii < u32(hd.init_locals_len); ii += 1 {
		lsym := s.fn_param_locals.items[hd.init_locals_start + ii]
		iloc := ensure_local_slot(lc, lsym)
		g, _ := core_ir.emit_local_get(lc.b, iloc, lc.b.locals.items[u32(iloc)].type_id, hd.span)
		_, _ = buf_push(&inits, lc.scratch, g)
	}
	for ri := u32(0); ri < u32(hd.req_caps_len); ri += 1 {
		eid := s.hdl_req_caps.items[hd.req_caps_start + ri]
		_, _ = buf_push(&inits, lc.scratch, resolve_hdl_req_cap_expr(lc, eid, nil, nil, hd.span))
	}
	hty, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{
		kind = .Handler, handler_effect_id = lc.eff_def_to_core[u32(hd.target_eff)],
	})
	hid := lc.hdl_def_to_core[u32(hd.id)]
	hnew, _ := core_ir.emit_handler_new(lc.b, hid, buf_slice(&inits), hty, hd.span)
	body := hnew
	if stmts.count > 0 {
		_, _ = buf_push(&stmts, lc.scratch, hnew)
		body, _ = core_ir.emit_seq(lc.b, buf_slice(&stmts), hty, hd.span)
	}
	core_ir.set_func_body(lc.b, cfn, body)
}

lower_handler_new_from_def :: proc(
	lc: ^Lower_Ctx,
	hdl_id: Hdl_Def_Id,
	arg_nodes: []u32,
	wires: []Handle_Wire_Dep,
	layer_caps: []core_ir.Local_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	hd := s.hdl_defs.items[u32(hdl_id)]
	if hd.is_imported && hd.ctor_fn != INVALID_FN_DEF {
		return lower_imported_handler_new(lc, hd, arg_nodes, wires, layer_caps, sp)
	}
	stmts: Dyn_Buf(base.Core_Id)
	inits: Dyn_Buf(base.Core_Id)
	buf_init(&stmts)
	buf_init(&inits)
	defer {
		buf_destroy(&stmts, lc.scratch)
		buf_destroy(&inits, lc.scratch)
	}
	for pi := u32(0); pi < u32(hd.params_len); pi += 1 {
		lsym := s.fn_param_locals.items[hd.params_start + pi]
		av := emit_unit(lc, sp)
		if int(pi) < len(arg_nodes) {
			av = lower_expr(lc, base.Node_Id(arg_nodes[pi]))
		}
		ploc := make_temp_local(lc, lc.b.types[u32(av)], av, sp, &stmts)
		lc_set_local(lc, u32(lsym), ploc)
		g, _ := core_ir.emit_local_get(lc.b, ploc, lc.b.locals.items[u32(ploc)].type_id, sp)
		_, _ = buf_push(&inits, lc.scratch, g)
	}
	init_stmts := ast.ast_get_extra_slice(s.ast_mod, hd.init_start, hd.init_start + u32(hd.init_len))
	for raw in init_stmts {
		_, _ = buf_push(&stmts, lc.scratch, lower_stmt(lc, base.Node_Id(raw)))
	}
	for ii := u32(0); ii < u32(hd.init_locals_len); ii += 1 {
		lsym := s.fn_param_locals.items[hd.init_locals_start + ii]
		iloc := ensure_local_slot(lc, lsym)
		g, _ := core_ir.emit_local_get(lc.b, iloc, lc.b.locals.items[u32(iloc)].type_id, sp)
		_, _ = buf_push(&inits, lc.scratch, g)
	}
	for ri := u32(0); ri < u32(hd.req_caps_len); ri += 1 {
		eid := s.hdl_req_caps.items[hd.req_caps_start + ri]
		_, _ = buf_push(&inits, lc.scratch, resolve_hdl_req_cap_expr(lc, eid, wires, layer_caps, sp))
	}
	hty, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{
		kind = .Handler, handler_effect_id = lc.eff_def_to_core[u32(hd.target_eff)],
	})
	hid := lc.hdl_def_to_core[u32(hdl_id)]
	hnew, _ := core_ir.emit_handler_new(lc.b, hid, buf_slice(&inits), hty, sp)
	if stmts.count == 0 {
		return hnew
	}
	_, _ = buf_push(&stmts, lc.scratch, hnew)
	seq, _ := core_ir.emit_seq(lc.b, buf_slice(&stmts), hty, sp)
	return seq
}

emit_effect_op_perform :: proc(
	lc: ^Lower_Ctx,
	eff_id: Eff_Def_Id,
	op_idx: u16,
	cargs: ^Dyn_Buf(base.Core_Id),
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	cap_loc, sh, ok := find_active_cap(lc, eff_id)
	if !ok {
		return emit_unit(lc, sp)
	}
	ed := s.eff_defs.items[u32(eff_id)]
	op := s.eff_ops.items[ed.ops_start + u32(op_idx)]
	append_op_bidir_cap_args(lc, op, cargs, sp)
	op_can_fail := row_has_fail_flag(s, op.error_row)
	op_is_async := row_has_effect_sym(s, op.effect_row, s.prelude.s_async_eff)
	if sh == .One_Shot_Control || sh == .Multi_Shot_Control {
		is_ms := sh == .Multi_Shot_Control
		fl: core_ir.Effect_Flags = {.Multi_Shot} if is_ms else {.One_Shot}
		if op_can_fail {
			fl += {.Fail}
		}
		if op_is_async || (.Async in lc.cur_fn_eff_flags) {
			fl += {.Async}
		}
		abi := core_ir.compute_abi_mode(fl)
		id, _ := core_ir.emit_perform_control(
			lc.b, cap_loc, u32(op_idx), buf_slice(cargs), res_ty, fl, abi, sp,
		)
		return id
	}
	id, _ := core_ir.emit_perform_service(lc.b, cap_loc, u32(op_idx), buf_slice(cargs), res_ty, sp)
	sfl: core_ir.Effect_Flags = {}
	if op_is_async {
		sfl += {.Async}
	}
	if op_can_fail {
		sfl += {.Fail}
	}
	if sfl != {} {
		lc.b.eff_flags[u32(id)] += sfl
		if lc.cur_fn_is_cps {
			lc.b.abi_modes[u32(id)] = .Async_Cps if .Async in sfl else .Cps
		} else {
			lc.b.abi_modes[u32(id)] = core_ir.compute_abi_mode(sfl)
		}
	}
	return id
}

lower_effect_op_call :: proc(
	lc: ^Lower_Ctx,
	eff_id: Eff_Def_Id,
	op_idx: u16,
	args: []u32,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	cargs: Dyn_Buf(base.Core_Id)
	buf_init(&cargs, u32(len(args)) + 4)
	defer buf_destroy(&cargs, lc.scratch)
	for raw in args {
		_, _ = buf_push(&cargs, lc.scratch, lower_expr(lc, base.Node_Id(raw)))
	}
	return emit_effect_op_perform(lc, eff_id, op_idx, &cargs, res_ty, sp)
}

emit_handler_method_perform :: proc(
	lc: ^Lower_Ctx,
	hloc: core_ir.Local_Id,
	eff_id: Eff_Def_Id,
	op_idx: u16,
	cargs: ^Dyn_Buf(base.Core_Id),
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	ed := s.eff_defs.items[u32(eff_id)]
	op := s.eff_ops.items[ed.ops_start + u32(op_idx)]
	append_op_bidir_cap_args(lc, op, cargs, sp)
	perf, _ := core_ir.emit_perform_service(lc.b, hloc, u32(op_idx), buf_slice(cargs), res_ty, sp)
	sfl: core_ir.Effect_Flags = {}
	if row_has_effect_sym(s, op.effect_row, s.prelude.s_async_eff) {
		sfl += {.Async}
	}
	if row_has_fail_flag(s, op.error_row) {
		sfl += {.Fail}
	}
	if sfl != {} {
		lc.b.eff_flags[u32(perf)] += sfl
		if lc.cur_fn_is_cps {
			lc.b.abi_modes[u32(perf)] = .Async_Cps if .Async in sfl else .Cps
		} else {
			lc.b.abi_modes[u32(perf)] = core_ir.compute_abi_mode(sfl)
		}
	}
	return perf
}

lower_handler_method_call :: proc(
	lc: ^Lower_Ctx,
	callee: base.Node_Id,
	eff_id: Eff_Def_Id,
	op_idx: u16,
	args: []u32,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	obj_node := base.Node_Id(ast.ast_get_data(s.ast_mod, callee).a)
	obj_core := lower_expr(lc, obj_node)
	stmts: Dyn_Buf(base.Core_Id)
	cargs: Dyn_Buf(base.Core_Id)
	buf_init(&stmts, 4)
	buf_init(&cargs, u32(len(args)) + 4)
	defer {
		buf_destroy(&stmts, lc.scratch)
		buf_destroy(&cargs, lc.scratch)
	}
	hloc := make_temp_local(lc, lc.b.types[u32(obj_core)], obj_core, sp, &stmts)
	for raw in args {
		_, _ = buf_push(&cargs, lc.scratch, lower_expr(lc, base.Node_Id(raw)))
	}
	perf := emit_handler_method_perform(lc, hloc, eff_id, op_idx, &cargs, res_ty, sp)
	_, _ = buf_push(&stmts, lc.scratch, perf)
	seq, _ := core_ir.emit_seq(lc.b, buf_slice(&stmts), res_ty, sp)
	return seq
}

lower_resume_call :: proc(
	lc: ^Lower_Ctx,
	res_loc: Local_Sym,
	args: []u32,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	cloc := ensure_local_slot(lc, res_loc)
	arg := lower_expr(lc, base.Node_Id(args[0])) if len(args) > 0 else emit_unit(lc, sp)
	fl := lc.cur_fn_eff_flags
	if !(.One_Shot in fl) && !(.Multi_Shot in fl) {
		fl += {.One_Shot}
	}
	id, _ := core_ir.emit_resume_cont(lc.b, cloc, arg, res_ty, fl, .Cps, sp)
	return id
}

find_escape_route :: proc(lc: ^Lower_Ctx, exit_loc: Local_Sym) -> (Active_Escape_Route, bool) {
	for i := int(lc.escape_routes.count) - 1; i >= 0; i -= 1 {
		if lc.escape_routes.items[i].exit_local == exit_loc {
			return lc.escape_routes.items[i], true
		}
	}
	return {}, false
}

lower_escape_exit_call :: proc(
	lc: ^Lower_Ctx,
	exit_loc: Local_Sym,
	args: []u32,
	sp: base.Byte_Span,
) -> base.Core_Id {
	val := lower_expr(lc, base.Node_Id(args[0])) if len(args) > 0 else emit_unit(lc, sp)
	if r, ok := find_escape_route(lc, exit_loc); ok && !r.is_abortive {
		id, _ := core_ir.emit_node(
			lc.b, .Labeled_Break, lc.cty_never,
			core_ir.Core_Node_Data{a = r.label_id, b = u32(val)}, {}, {}, .Pure, sp,
		)
		return id
	}
	cloc := ensure_local_slot(lc, exit_loc)
	va := [1]base.Core_Id{val}
	id, _ := core_ir.emit_perform_control(
		lc.b, cloc, 0, va[:], lc.cty_never, {.Abortive}, .Pure, sp,
	)
	return id
}

lower_escape_body_core :: proc(
	lc: ^Lower_Ctx,
	site_idx: u32,
	body_node: base.Node_Id,
	rest_start: u32,
	rest_end: u32,
	is_use: bool,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	if int(site_idx) >= int(s.escape_sites.count) {
		return emit_unit(lc, sp)
	}
	site := s.escape_sites.items[site_idx]
	if !site.captured_in_closure {
		lc.next_label_id += 1
		lbl := lc.next_label_id
		_, _ = buf_push(&lc.escape_routes, lc.scratch, Active_Escape_Route{
			exit_local = site.exit_local, is_abortive = false, label_id = lbl,
		})
		lc.tail_barrier += 1
		body := lower_stmt_slice(lc, rest_start, rest_end, sp) if is_use else lower_block(lc, body_node)
		lc.tail_barrier -= 1
		lc.escape_routes.count -= 1
		id, _ := core_ir.emit_node(
			lc.b, .Labeled_Block, res_ty, core_ir.Core_Node_Data{a = lbl, b = u32(body)},
			{}, {}, .Pure, sp,
		)
		return id
	}
	cfn, _ := core_ir.reserve_func(lc.b, make_synth_sym(lc, "__esc_"), res_ty, {}, .Pure, {}, sp)
	_, _ = buf_push(&lc.pending, lc.scratch, Pending_Closure{
		kind = .Escape_Abort_Clause, core_fn = cfn, body_ty = res_ty,
	})
	cls := [1]core_ir.Core_Handler_Clause{{op_index = 0, clause_fn = cfn}}
	hid, _ := core_ir.add_handler(
		lc.b, make_synth_sym(lc, "__esc_h_"), lc.eff_escape_core, .Abortive, cls[:],
		base.INVALID_FUNC, sp,
	)
	hty, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{
		kind = .Handler, handler_effect_id = lc.eff_escape_core,
	})
	cap_loc, _ := core_ir.add_func_local(lc.b, lc.cur_core_fn, core_ir.Core_Local{
		name = make_synth_sym(lc, "__exit_"), type_id = hty, is_cap = true,
	})
	lc_set_local(lc, u32(site.exit_local), cap_loc)
	_, _ = buf_push(&lc.escape_routes, lc.scratch, Active_Escape_Route{
		exit_local = site.exit_local, is_abortive = true, cap_loc = cap_loc,
	})
	hnew, _ := core_ir.emit_handler_new(lc.b, hid, nil, hty, sp)
	lc.tail_barrier += 1
	body := lower_stmt_slice(lc, rest_start, rest_end, sp) if is_use else lower_block(lc, body_node)
	lc.tail_barrier -= 1
	lc.escape_routes.count -= 1
	binds := [1]core_ir.Handle_Binding{{cap_local = cap_loc, handler_expr = hnew}}
	id, _ := core_ir.emit_handle_scope(
		lc.b, .Abortive, body, binds[:], base.INVALID_FUNC, res_ty, {}, .Pure, sp,
	)
	return id
}

lower_escape_call_core :: proc(
	lc: ^Lower_Ctx,
	site_idx: u32,
	args: []u32,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	if int(site_idx) >= int(s.escape_sites.count) || len(args) != 1 {
		return emit_unit(lc, sp)
	}
	cb := base.Node_Id(args[0])
	cd := ast.ast_get_data(s.ast_mod, cb)
	citems := ast.ast_get_extra_slice(s.ast_mod, cd.a, cd.b)
	if len(citems) < 2 {
		return emit_unit(lc, sp)
	}
	return lower_escape_body_core(lc, site_idx, base.Node_Id(citems[0]), 0, 0, false, res_ty, sp)
}

lower_pending_escape_abort_clause :: proc(lc: ^Lower_Ctx, pc: Pending_Closure) {
	ploc, _ := core_ir.add_func_param(lc.b, pc.core_fn, core_ir.Core_Local{
		name = make_synth_sym(lc, "__v"), type_id = pc.body_ty, ownership = .Lent,
	})
	g, _ := core_ir.emit_local_get(lc.b, ploc, pc.body_ty, {})
	core_ir.set_func_body(lc.b, pc.core_fn, g)
}
