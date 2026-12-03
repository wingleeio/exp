package sema

import "exp:ast"
import "exp:base"
import "exp:core_ir"

next_sema_region :: proc(s: ^Sema) -> Region_Id {
	s.next_region_id += 1
	return Region_Id(s.next_region_id)
}

row_find_var_tail :: proc(tp: ^Type_Pool, raw_row: base.Row_Id) -> base.Row_Id {
	cur := resolve_row_root(tp, raw_row)
	for step := u32(0); step < u32(MAX_ROW_LEN) * 4; step += 1 {
		if cur == base.INVALID_ROW {
			return base.INVALID_ROW
		}
		rd := tp.row_descs.items[u32(cur)]
		if rd.kind == .Var {
			return cur
		}
		if rd.kind != .Open || rd.tail == base.INVALID_ROW {
			return base.INVALID_ROW
		}
		cur = resolve_row_root(tp, rd.tail)
	}
	return base.INVALID_ROW
}

row_find_open_tail :: proc(tp: ^Type_Pool, raw_row: base.Row_Id) -> base.Row_Id {
	cur := resolve_row_root(tp, raw_row)
	for step := u32(0); step < u32(MAX_ROW_LEN) * 4; step += 1 {
		if cur == base.INVALID_ROW {
			return base.INVALID_ROW
		}
		rd := tp.row_descs.items[u32(cur)]
		if rd.kind == .Var || rd.kind == .Rigid || rd.kind == .Gen {
			return cur
		}
		if rd.kind != .Open || rd.tail == base.INVALID_ROW {
			return base.INVALID_ROW
		}
		cur = resolve_row_root(tp, rd.tail)
	}
	return base.INVALID_ROW
}

@(private = "file")
row_splice_entry_at_tail :: proc(
	s: ^Sema,
	target_row: base.Row_Id,
	domain: Row_Domain,
	entry: Row_Entry,
) {
	cur := target_row
	prev := base.INVALID_ROW
	for step := u32(0); step < u32(MAX_ROW_LEN) * 8; step += 1 {
		if cur == base.INVALID_ROW {
			return
		}
		rd := s.tp.row_descs.items[u32(cur)]
		if rd.kind == .Var {
			fresh, _ := tp_new_row_var(&s.tp, domain, rd.level, rd.tail_lin)
			ne := [1]Row_Entry{entry}
			if nr, ok := tp_new_row(&s.tp, domain, ne[:], fresh, rd.level); ok {
				s.tp.row_descs.items[u32(cur)].kind = .Link
				s.tp.row_descs.items[u32(cur)].tail = nr
			}
			return
		}
		if rd.kind == .Rigid && prev != base.INVALID_ROW {
			ne := [1]Row_Entry{entry}
			if nr, ok := tp_new_row(&s.tp, domain, ne[:], cur, rd.level); ok {
				s.tp.row_descs.items[u32(prev)].tail = nr
			}
			return
		}
		if rd.kind == .Link || rd.kind == .Open {
			prev = cur
			cur = rd.tail
			continue
		}
		return
	}
}

row_add_effect_entry :: proc(
	s: ^Sema,
	target_row: base.Row_Id,
	eff_sym: base.Str_Id,
	payload: base.Type_Id,
	lin: Lin_Id,
	span: base.Byte_Span,
) {
	if target_row == base.INVALID_ROW {
		return
	}
	entries: Dyn_Buf(Row_Entry)
	buf_init(&entries, u32(MAX_ROW_LEN))
	defer buf_destroy(&entries, s.scratch_alloc)
	tail, _, err := flatten_row(&s.uc, target_row, &entries)
	if err != .Ok {
		return
	}
	for e in buf_slice(&entries) {
		if e.label_sym == eff_sym {
			emit_unify_diag(s, unify_types(&s.uc, e.payload, payload), span)
			if unify_lin(&s.tp, e.lin, lin) != .Ok {
				emit_sema_error(
					s, .E0049_Multi_Shot_Affine_Violation, span, "multi-shot linearity conflict",
				)
			}
			return
		}
	}
	eff_lin := lin
	if tail != base.INVALID_ROW {
		t_desc := s.tp.row_descs.items[u32(tail)]
		if resolve_lin_root(&s.tp, t_desc.tail_lin) == LIN_ONE {
			if unify_lin(&s.tp, eff_lin, LIN_ONE) != .Ok {
				emit_sema_error(
					s, .E0049_Multi_Shot_Affine_Violation, span, "multi-shot linearity conflict",
				)
			}
			eff_lin = LIN_ONE
		}
	}
	ent := make_row_entry(s.interner, eff_sym, payload, 0, eff_lin)
	row_splice_entry_at_tail(s, target_row, .Effect, ent)
}

row_add_error_entry :: proc(
	s: ^Sema,
	target_row: base.Row_Id,
	err_ty: base.Type_Id,
	src_cs: Ctor_Set_Id,
	span: base.Byte_Span,
) {
	if target_row == base.INVALID_ROW || err_ty == base.INVALID_TYPE {
		return
	}
	lbl := get_error_type_label(s, err_ty)
	entries: Dyn_Buf(Row_Entry)
	buf_init(&entries, u32(MAX_ROW_LEN))
	defer buf_destroy(&entries, s.scratch_alloc)
	tail, _, err := flatten_row(&s.uc, target_row, &entries)
	if err != .Ok {
		return
	}
	for e in buf_slice(&entries) {
		if e.label_sym == lbl {
			pt := resolve_type_root(&s.tp, e.payload)
			if pt != base.INVALID_TYPE && s.tp.kinds.items[u32(pt)] == .Fail_Set {
				dst_cs := Ctor_Set_Id(s.tp.b.items[u32(pt)])
				emit_unify_diag(s, ctor_set_add_edge(&s.tp, src_cs, dst_cs, .Sub), span)
			}
			return
		}
	}
	lvl := s.current_level
	if tail != base.INVALID_ROW {
		lvl = s.tp.row_descs.items[u32(tail)].level
	}
	full_mask := get_type_full_ctor_mask(s, err_ty)
	dst_cs, _ := tp_new_ctor_set_var(&s.tp, lvl, full_mask)
	emit_unify_diag(s, ctor_set_add_edge(&s.tp, src_cs, dst_cs, .Sub), span)
	fs, _ := tp_new_fail_set(&s.tp, err_ty, dst_cs)
	row_splice_entry_at_tail(s, target_row, .Error, make_row_entry(s.interner, lbl, fs))
}

merge_eff_row_into :: proc(
	s: ^Sema,
	dst_row: base.Row_Id,
	src_row: base.Row_Id,
	span: base.Byte_Span,
) {
	if dst_row == base.INVALID_ROW || src_row == base.INVALID_ROW {
		return
	}
	entries: Dyn_Buf(Row_Entry)
	buf_init(&entries, u32(MAX_ROW_LEN))
	defer buf_destroy(&entries, s.scratch_alloc)
	src_tail, _, err := flatten_row(&s.uc, src_row, &entries)
	if err != .Ok {
		return
	}
	for e in buf_slice(&entries) {
		row_add_effect_entry(s, dst_row, e.label_sym, e.payload, e.lin, span)
	}
	if src_tail != base.INVALID_ROW {
		sk := s.tp.row_descs.items[u32(src_tail)].kind
		if sk == .Var {
			dst_tail := row_find_var_tail(&s.tp, dst_row)
			if dst_tail != base.INVALID_ROW && dst_tail != src_tail {
				emit_unify_diag(s, unify_rows(&s.uc, src_tail, dst_tail), span)
			}
		} else if sk == .Rigid || sk == .Gen {
			dst_tail := row_find_open_tail(&s.tp, dst_row)
			if dst_tail != base.INVALID_ROW && dst_tail != src_tail {
				emit_unify_diag(s, unify_rows(&s.uc, src_tail, dst_tail), span)
			}
		}
	}
}

merge_err_row_into :: proc(
	s: ^Sema,
	dst_row: base.Row_Id,
	src_row: base.Row_Id,
	span: base.Byte_Span,
) {
	if dst_row == base.INVALID_ROW || src_row == base.INVALID_ROW {
		return
	}
	entries: Dyn_Buf(Row_Entry)
	buf_init(&entries, u32(MAX_ROW_LEN))
	defer buf_destroy(&entries, s.scratch_alloc)
	src_tail, _, err := flatten_row(&s.uc, src_row, &entries)
	if err != .Ok {
		return
	}
	for e in buf_slice(&entries) {
		pt := resolve_type_root(&s.tp, e.payload)
		if pt != base.INVALID_TYPE && s.tp.kinds.items[u32(pt)] == .Fail_Set {
			et := base.Type_Id(s.tp.a.items[u32(pt)])
			cs := Ctor_Set_Id(s.tp.b.items[u32(pt)])
			row_add_error_entry(s, dst_row, et, cs, span)
		}
	}
	if src_tail != base.INVALID_ROW {
		sk := s.tp.row_descs.items[u32(src_tail)].kind
		if sk == .Var {
			dst_tail := row_find_var_tail(&s.tp, dst_row)
			if dst_tail != base.INVALID_ROW && dst_tail != src_tail {
				emit_unify_diag(s, unify_rows(&s.uc, src_tail, dst_tail), span)
			}
		} else if sk == .Rigid || sk == .Gen {
			dst_tail := row_find_open_tail(&s.tp, dst_row)
			if dst_tail != base.INVALID_ROW && dst_tail != src_tail {
				emit_unify_diag(s, unify_rows(&s.uc, src_tail, dst_tail), span)
			}
		}
	}
}

record_row_eff_uses_in_closures :: proc(
	s: ^Sema,
	eff_row: base.Row_Id,
	span: base.Byte_Span,
) {
	if eff_row == base.INVALID_ROW {
		return
	}
	entries: Dyn_Buf(Row_Entry)
	buf_init(&entries, u32(MAX_ROW_LEN))
	defer buf_destroy(&entries, s.scratch_alloc)
	_, _, _ = flatten_row(&s.uc, eff_row, &entries)
	for e in buf_slice(&entries) {
		if eid, ok := eff_def_from_row_entry(s, e); ok {
			record_effect_use_in_closures(s, eid, span)
		}
	}
}

record_closure_latent_effs :: proc(
	s: ^Sema,
	closure_node: base.Node_Id,
	eff_row: base.Row_Id,
) -> (u32, u16) {
	if closure_node == base.INVALID_NODE || eff_row == base.INVALID_ROW {
		return 0, 0
	}
	effs: Dyn_Buf(Eff_Def_Id)
	buf_init(&effs, 16)
	defer buf_destroy(&effs, s.scratch_alloc)
	collect_sorted_row_cap_effs(s, eff_row, &effs)
	if effs.count == 0 {
		return 0, 0
	}
	start := s.closure_latent_effs.count
	for eid in buf_slice(&effs) {
		if closure_has_latent_eff(s, closure_node, eid) {
			continue
		}
		_, _ = buf_push(&s.closure_latent_effs, s.comp_alloc, Closure_Latent_Eff{
			closure_node = closure_node,
			eff_def      = eid,
		})
	}
	return start, u16(s.closure_latent_effs.count - start)
}

frame_has_latent_eff :: proc(s: ^Sema, f: Scope_Frame, eff_id: Eff_Def_Id) -> bool {
	for i := u32(0); i < u32(f.latent_effs_len); i += 1 {
		if s.closure_latent_effs.items[f.latent_effs_start + i].eff_def == eff_id {
			return true
		}
	}
	return false
}

closure_has_latent_eff :: proc(s: ^Sema, clos: base.Node_Id, eff_id: Eff_Def_Id) -> bool {
	for le in buf_slice(&s.closure_latent_effs) {
		if le.closure_node == clos && le.eff_def == eff_id {
			return true
		}
	}
	return false
}

push_unique_closure_eff_use :: proc(
	s: ^Sema,
	clos: base.Node_Id,
	eff_id: Eff_Def_Id,
	reg: Region_Id,
	span: base.Byte_Span,
) {
	for i := u32(0); i < s.closure_eff_uses.count; i += 1 {
		u := &s.closure_eff_uses.items[i]
		if u.closure_node == clos && u.eff_def == eff_id {
			if reg != Region_Id(0) {
				u.region_id = reg
			}
			return
		}
	}
	_, _ = buf_push(&s.closure_eff_uses, s.comp_alloc, Closure_Eff_Use{
		closure_node = clos,
		eff_def      = eff_id,
		region_id    = reg,
		span         = span,
	})
}

record_effect_use_in_closures :: proc(s: ^Sema, eff_id: Eff_Def_Id, span: base.Byte_Span) {
	if !is_cap_passing_eff(s, eff_id) {
		return
	}
	hdl_region := Region_Id(0)
	for i := int(s.scope_frames.count) - 1; i >= 0; i -= 1 {
		f := s.scope_frames.items[i]
		if frame_has_latent_eff(s, f, eff_id) {
			break
		}
		if f.handle_plan_idx != 0 {
			hp := s.handle_plans.items[f.handle_plan_idx]
			for b := u32(0); b < u32(hp.binds_len); b += 1 {
				bp := s.handle_binds.items[hp.binds_start + b]
				if bp.eff_def == eff_id {
					if bp.cap_class == .Scoped_Control {
						hdl_region = hp.region_id
					}
					break
				}
			}
		}
		if hdl_region != Region_Id(0) || f.is_fn_boundary {
			break
		}
	}
	for i := int(s.scope_frames.count) - 1; i >= 0; i -= 1 {
		f := s.scope_frames.items[i]
		if f.is_fn_boundary || frame_has_latent_eff(s, f, eff_id) {
			break
		}
		if f.handle_plan_idx != 0 {
			hp := s.handle_plans.items[f.handle_plan_idx]
			handled_here := false
			for b := u32(0); b < u32(hp.binds_len); b += 1 {
				if s.handle_binds.items[hp.binds_start + b].eff_def == eff_id {
					handled_here = true
					break
				}
			}
			if handled_here {
				break
			}
		}
		is_cap_f := f.is_lambda || f.is_do_block ||
			(f.is_handler_clause && f.closure_node != base.INVALID_NODE)
		if is_cap_f {
			push_unique_closure_eff_use(s, f.closure_node, eff_id, hdl_region, span)
		}
	}
}

inst_eff_op_sig :: proc(
	s: ^Sema,
	op: Eff_Op_Def,
	targs: []base.Type_Id,
	out_params: ^Dyn_Buf(base.Type_Id),
) -> (base.Type_Id, base.Row_Id, base.Row_Id) {
	buf_clear(&s.uc.inst_ty_vars)
	buf_clear(&s.uc.inst_row_vars)
	for a in targs {
		_, _ = buf_push(&s.uc.inst_ty_vars, s.uc.state_alloc, a)
	}
	buf_clear(out_params)
	for i := u32(0); i < u32(op.params_len); i += 1 {
		pt := inst_type_rec(&s.uc, s.eff_op_params.items[op.params_start + i], s.current_level, 0)
		_, _ = buf_push(out_params, s.scratch_alloc, pt)
	}
	ret_ty := inst_type_rec(&s.uc, op.ret_type, s.current_level, 0)
	eff_r := inst_row_rec(&s.uc, op.effect_row, s.current_level, 0)
	err_r := inst_row_rec(&s.uc, op.error_row, s.current_level, 0)
	return ret_ty, eff_r, err_r
}

infer_effect_op_call :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	eff_id: Eff_Def_Id,
	op_name: base.Str_Id,
	args: []u32,
	expected: base.Type_Id,
) -> base.Type_Id {
	span := ast.ast_get_span(s.ast_mod, call_node)
	op, op_idx, found := find_eff_op(s, eff_id, op_name)
	if !found {
		emit_sema_error(s, .E0029_Unresolved_Name, span, "unknown operation on effect")
		return base.INVALID_TYPE
	}
	ed := s.eff_defs.items[u32(eff_id)]
	targs: Dyn_Buf(base.Type_Id)
	buf_init(&targs, 8)
	defer buf_destroy(&targs, s.scratch_alloc)
	for i := u16(0); i < ed.tparams_len; i += 1 {
		tv, _ := tp_new_var(&s.tp, s.current_level)
		_, _ = buf_push(&targs, s.scratch_alloc, tv)
	}
	if len(args) != int(op.params_len) {
		emit_sema_error(s, .E0040_Arity_Mismatch, span, "effect operation argument count mismatch")
		return op.ret_type
	}
	ta_sl := buf_slice(&targs)
	op_params: Dyn_Buf(base.Type_Id)
	buf_init(&op_params, 16)
	defer buf_destroy(&op_params, s.scratch_alloc)
	ret_ty, op_eff, op_err := inst_eff_op_sig(s, op, ta_sl, &op_params)
	for raw, i in args {
		pt := op_params.items[i]
		an := base.Node_Id(raw)
		aty := infer_expr(s, an, pt)
		emit_unify_diag(s, unify_types(&s.uc, aty, pt), ast.ast_get_span(s.ast_mod, an))
		mark_esc_first_class(s, s.node_esc[u32(an)])
	}
	if expected != base.INVALID_TYPE {
		_ = unify_types(&s.uc, ret_ty, expected)
	}
	hty, _ := tp_new_handler(&s.tp, eff_id, ta_sl)
	lvar, _ := tp_new_lin_var(&s.tp, s.current_level)
	row_add_effect_entry(s, s.current_eff_row, ed.name, hty, lvar, span)
	merge_eff_row_into(s, s.current_eff_row, op_eff, span)
	merge_err_row_into(s, s.current_err_row, op_err, span)
	record_effect_use_in_closures(s, eff_id, span)
	record_row_eff_uses_in_closures(s, op_eff, span)
	s.node_res[u32(call_node)] = Node_Res{kind = .Effect_Op, id = u32(eff_id), aux = u32(op_idx)}
	return resolve_type_root(&s.tp, ret_ty)
}

infer_handler_method_call :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	hdl_ty: base.Type_Id,
	op_name: base.Str_Id,
	args: []u32,
	expected: base.Type_Id,
) -> base.Type_Id {
	span := ast.ast_get_span(s.ast_mod, call_node)
	eff_id := Eff_Def_Id(s.tp.a.items[u32(hdl_ty)])
	op, op_idx, found := find_eff_op(s, eff_id, op_name)
	if !found {
		emit_sema_error(s, .E0029_Unresolved_Name, span, "unknown operation on handler")
		return base.INVALID_TYPE
	}
	if len(args) != int(op.params_len) {
		emit_sema_error(s, .E0040_Arity_Mismatch, span, "handler operation argument count mismatch")
		return op.ret_type
	}
	ta_sl := get_handler_args(&s.tp, hdl_ty)
	op_params: Dyn_Buf(base.Type_Id)
	buf_init(&op_params, 16)
	defer buf_destroy(&op_params, s.scratch_alloc)
	ret_ty, op_eff, op_err := inst_eff_op_sig(s, op, ta_sl, &op_params)
	for raw, i in args {
		pt := op_params.items[i]
		an := base.Node_Id(raw)
		aty := infer_expr(s, an, pt)
		emit_unify_diag(s, unify_types(&s.uc, aty, pt), ast.ast_get_span(s.ast_mod, an))
		mark_esc_first_class(s, s.node_esc[u32(an)])
	}
	if expected != base.INVALID_TYPE {
		_ = unify_types(&s.uc, ret_ty, expected)
	}
	merge_eff_row_into(s, s.current_eff_row, op_eff, span)
	merge_err_row_into(s, s.current_err_row, op_err, span)
	record_row_eff_uses_in_closures(s, op_eff, span)
	s.node_res[u32(call_node)] = Node_Res{
		kind  = .Effect_Op,
		id    = u32(eff_id),
		aux   = u32(op_idx),
		flags = NODE_FLAG_HANDLER_METHOD,
	}
	return resolve_type_root(&s.tp, ret_ty)
}

infer_fail_call :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	args: []u32,
) -> base.Type_Id {
	span := ast.ast_get_span(s.ast_mod, call_node)
	if len(args) != 1 {
		emit_sema_error(s, .E0040_Arity_Mismatch, span, "fail expects 1 argument")
		return TY_NEVER
	}
	arg := base.Node_Id(args[0])
	aty := resolve_type_root(&s.tp, infer_expr(s, arg, base.INVALID_TYPE))
	if aty == base.INVALID_TYPE {
		return TY_NEVER
	}
	ak := s.tp.kinds.items[u32(aty)]
	if ak == .Error_Union {
		merge_err_row_into(s, s.current_err_row, base.Row_Id(s.tp.a.items[u32(aty)]), span)
		return TY_NEVER
	}
	if ak == .Fail_Set {
		et := base.Type_Id(s.tp.a.items[u32(aty)])
		cs := Ctor_Set_Id(s.tp.b.items[u32(aty)])
		row_add_error_entry(s, s.current_err_row, et, cs, span)
		return TY_NEVER
	}
	mask := get_type_full_ctor_mask(s, aty)
	if s.node_res[u32(arg)].kind == .Ctor {
		cd := s.ctor_defs.items[s.node_res[u32(arg)].id]
		if cd.tag < 64 {
			mask = u64(1) << u64(cd.tag)
		}
	}
	cs, _ := tp_new_ctor_set_const(&s.tp, mask)
	row_add_error_entry(s, s.current_err_row, aty, cs, span)
	return TY_NEVER
}

@(private = "file")
infer_escape_indirect :: proc(
	s: ^Sema,
	cb: base.Node_Id,
	res_ty: base.Type_Id,
	span: base.Byte_Span,
) -> base.Type_Id {
	ep := [1]base.Type_Id{res_ty}
	exit_ty, _ := tp_new_fn(&s.tp, ep[:], TY_NEVER, s.current_eff_row, s.current_err_row)
	bp := [1]base.Type_Id{exit_ty}
	body_fn_ty, _ := tp_new_fn(&s.tp, bp[:], res_ty, s.current_eff_row, s.current_err_row)
	aty := infer_expr(s, cb, body_fn_ty)
	emit_unify_diag(s, unify_types(&s.uc, aty, body_fn_ty), span)
	return resolve_type_root(&s.tp, res_ty)
}

infer_escape_call_full :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	args: []u32,
	expected: base.Type_Id,
) -> base.Type_Id {
	span := ast.ast_get_span(s.ast_mod, call_node)
	res_ty := expected
	if res_ty == base.INVALID_TYPE {
		res_ty, _ = tp_new_var(&s.tp, s.current_level)
	}
	esc := new_esc_node(s, .Second_Class)
	s.node_esc[u32(call_node)] = esc
	if len(args) != 1 {
		emit_sema_error(s, .E0040_Arity_Mismatch, span, "escape expects 1 block argument")
		return res_ty
	}
	cb := base.Node_Id(args[0])
	ck := ast.ast_get_kind(s.ast_mod, cb)
	if ck != .Do_Block && ck != .Lambda {
		return infer_escape_indirect(s, cb, res_ty, span)
	}
	cd := ast.ast_get_data(s.ast_mod, cb)
	citems := ast.ast_get_extra_slice(s.ast_mod, cd.a, cd.b)
	if len(citems) < 2 {
		emit_sema_error(s, .E0040_Arity_Mismatch, span, "escape block expects 1 exit parameter")
		return res_ty
	}
	body := base.Node_Id(citems[0])
	exit_pn := base.Node_Id(citems[1])
	exit_sym := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, exit_pn).a))
	reg := next_sema_region(s)
	ep := [1]base.Type_Id{res_ty}
	exit_ty, _ := tp_new_fn(&s.tp, ep[:], TY_NEVER, ROW_EMPTY_EFF, ROW_EMPTY_ERR)
	push_scope_frame(s, Scope_Frame{region_id = reg})
	exit_loc := declare_local(
		s, exit_sym, exit_ty, exit_pn, ast.ast_get_span(s.ast_mod, exit_pn), true,
	)
	if exit_loc != INVALID_LOCAL {
		loc := &s.locals.items[u32(exit_loc)]
		loc.is_scoped_cap = true
		loc.scoped_region = reg
		loc.is_escape_exit = true
	}
	s.node_res[u32(exit_pn)] = Node_Res{kind = .Local, id = u32(exit_loc)}
	s.node_types[u32(exit_pn)] = exit_ty
	is_blk := ast.ast_get_kind(s.ast_mod, body) == .Block
	bty := infer_block(s, body, res_ty) if is_blk else infer_expr(s, body, res_ty)
	emit_unify_diag(s, unify_types(&s.uc, bty, res_ty), span)
	connect_block_tail_esc(s, body, esc)
	pop_scope_frame(s, true)
	site_idx, _ := buf_push(&s.escape_sites, s.comp_alloc, Escape_Site{
		call_node  = call_node,
		exit_local = exit_loc,
		region_id  = reg,
		ret_ty     = resolve_type_root(&s.tp, res_ty),
	})
	s.node_res[u32(call_node)] = Node_Res{
		kind  = .Prelude_Fn,
		id    = u32(Prelude_Fn_Kind.Escape),
		aux   = site_idx,
		flags = NODE_FLAG_ESCAPE_CALL,
	}
	return resolve_type_root(&s.tp, res_ty)
}

infer_use_escape_full :: proc(
	s: ^Sema,
	use_node: base.Node_Id,
	pat_slice: []u32,
	rest: []u32,
	expected: base.Type_Id,
	span: base.Byte_Span,
) -> base.Type_Id {
	res_ty := expected
	if res_ty == base.INVALID_TYPE {
		res_ty, _ = tp_new_var(&s.tp, s.current_level)
	}
	esc := new_esc_node(s, .Second_Class)
	s.node_esc[u32(use_node)] = esc
	if len(pat_slice) != 1 {
		emit_sema_error(s, .E0040_Arity_Mismatch, span, "use escape expects 1 exit binding")
		return res_ty
	}
	exit_pn := base.Node_Id(pat_slice[0])
	reg := next_sema_region(s)
	ep := [1]base.Type_Id{res_ty}
	exit_ty, _ := tp_new_fn(&s.tp, ep[:], TY_NEVER, ROW_EMPTY_EFF, ROW_EMPTY_ERR)
	push_scope_frame(s, Scope_Frame{region_id = reg})
	infer_pattern(s, exit_pn, exit_ty, false)
	exit_loc := INVALID_LOCAL
	if s.node_res[u32(exit_pn)].kind == .Local {
		exit_loc = Local_Sym(s.node_res[u32(exit_pn)].id)
		loc := &s.locals.items[u32(exit_loc)]
		loc.is_scoped_cap = true
		loc.scoped_region = reg
		loc.is_escape_exit = true
	}
	bty := infer_stmt_slice(s, rest, res_ty)
	emit_unify_diag(s, unify_types(&s.uc, bty, res_ty), span)
	if len(rest) > 0 {
		connect_block_tail_esc(s, base.Node_Id(rest[len(rest) - 1]), esc)
	}
	pop_scope_frame(s, true)
	site_idx, _ := buf_push(&s.escape_sites, s.comp_alloc, Escape_Site{
		call_node  = use_node,
		exit_local = exit_loc,
		region_id  = reg,
		ret_ty     = resolve_type_root(&s.tp, res_ty),
	})
	s.node_res[u32(use_node)] = Node_Res{
		kind  = .Prelude_Fn,
		id    = u32(Prelude_Fn_Kind.Escape),
		aux   = site_idx,
		flags = NODE_FLAG_ESCAPE_CALL,
	}
	return resolve_type_root(&s.tp, res_ty)
}

connect_block_tail_esc :: proc(s: ^Sema, node: base.Node_Id, dst_esc: Esc_Node_Id) {
	if node == base.INVALID_NODE || dst_esc == INVALID_ESC_NODE {
		return
	}
	if ast.ast_get_kind(s.ast_mod, node) == .Block {
		d := ast.ast_get_data(s.ast_mod, node)
		stmts := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
		if len(stmts) > 0 {
			last := base.Node_Id(stmts[len(stmts) - 1])
			add_esc_flow_edge(s, s.node_esc[u32(last)], dst_esc)
		}
		return
	}
	add_esc_flow_edge(s, s.node_esc[u32(node)], dst_esc)
}

analyze_resume_usage_in_node :: proc(
	s: ^Sema,
	node: base.Node_Id,
	resume_sym: base.Str_Id,
	in_loop_or_clos: bool,
	depth: u32,
) -> (u32, bool) {
	if node == base.INVALID_NODE || depth >= base.MAX_NESTING_DEPTH {
		return 0, false
	}
	k := ast.ast_get_kind(s.ast_mod, node)
	d := ast.ast_get_data(s.ast_mod, node)
	if k == .Call {
		items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
		cnt: u32 = 0
		multi := false
		if len(items) > 0 {
			callee := base.Node_Id(items[0])
			if ast.ast_get_kind(s.ast_mod, callee) == .Ident_Lower &&
			   map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, callee).a)) == resume_sym {
				cnt += 1
				if in_loop_or_clos {
					multi = true
				}
			}
		}
		for raw in items[1:] {
			c, m := analyze_resume_usage_in_node(
				s, base.Node_Id(raw), resume_sym, in_loop_or_clos, depth + 1,
			)
			cnt += c
			multi = multi || m
		}
		return cnt, multi || cnt > 1
	}
	if k == .If_Expr {
		pair := ast.ast_get_extra_slice(s.ast_mod, d.b, d.b + 2)
		cc, cm := analyze_resume_usage_in_node(
			s, base.Node_Id(d.a), resume_sym, in_loop_or_clos, depth + 1,
		)
		tc, tm := analyze_resume_usage_in_node(
			s, base.Node_Id(pair[0]), resume_sym, in_loop_or_clos, depth + 1,
		)
		ec, em := analyze_resume_usage_in_node(
			s, base.Node_Id(pair[1]), resume_sym, in_loop_or_clos, depth + 1,
		)
		tot := cc + max(tc, ec)
		return tot, cm || tm || em || tot > 1
	}
	if k == .For_Expr || k == .While_Expr || k == .Loop_Expr || k == .Lambda || k == .Do_Block {
		return analyze_resume_children(s, node, resume_sym, true, depth + 1)
	}
	return analyze_resume_children(s, node, resume_sym, in_loop_or_clos, depth + 1)
}

@(private = "file")
analyze_resume_children :: proc(
	s: ^Sema,
	node: base.Node_Id,
	resume_sym: base.Str_Id,
	in_loop_or_clos: bool,
	depth: u32,
) -> (u32, bool) {
	children: [64]base.Node_Id
	sp: u32 = 0
	push_ast_children_for_scan(s.ast_mod, node, children[:], &sp)
	tot: u32 = 0
	multi := false
	for i := u32(0); i < sp; i += 1 {
		c, m := analyze_resume_usage_in_node(s, children[i], resume_sym, in_loop_or_clos, depth)
		tot += c
		multi = multi || m
	}
	return tot, multi || tot > 1
}

setup_all_handler_sigs :: proc(s: ^Sema) {
	for i := u32(1); i < s.hdl_defs.count; i += 1 {
		hd := &s.hdl_defs.items[i]
		if hd.is_imported || hd.ast_node == base.INVALID_NODE {
			continue
		}
		data := ast.ast_get_data(s.ast_mod, hd.ast_node)
		extra := ast.ast_get_extra_slice(s.ast_mod, data.a, data.b)
		if len(extra) < 6 {
			continue
		}
		attr_cnt := extra[2]
		param_cnt := extra[3]
		p_base := 6 + attr_cnt
		p_start := s.fn_param_locals.count
		for pi := u32(0); pi < param_cnt && int(p_base + pi) < len(extra); pi += 1 {
			pn := base.Node_Id(extra[p_base + pi])
			pd := ast.ast_get_data(s.ast_mod, pn)
			psym := map_ast_str(s, base.Str_Id(pd.a))
			pty := lower_type_node(s, base.Node_Id(pd.b), nil)
			if pty == base.INVALID_TYPE {
				pty, _ = tp_new_var(&s.tp, 1)
			}
			l_idx, ok := buf_push(&s.locals, s.comp_alloc, Local_Var_Desc{
				name        = psym,
				type_id     = pty,
				decl_node   = pn,
				span        = ast.ast_get_span(s.ast_mod, pn),
				owner_hdl   = Hdl_Def_Id(i),
				scope_depth = 1,
				is_param    = true,
				esc_node    = new_esc_node(s, .First_Class),
			})
			if ok {
				s.locals.items[l_idx].id = Local_Sym(l_idx)
				_, _ = buf_push(&s.fn_param_locals, s.comp_alloc, Local_Sym(l_idx))
				s.node_res[u32(pn)] = Node_Res{kind = .Local, id = l_idx}
				s.node_types[u32(pn)] = pty
			}
		}
		hd = &s.hdl_defs.items[i]
		hd.params_start = p_start
		hd.params_len = u16(s.fn_param_locals.count - p_start)
	}
}

subtract_op_bidir_rows :: proc(
	s: ^Sema,
	cl_eff: base.Row_Id,
	cl_err: base.Row_Id,
	op_eff: base.Row_Id,
	op_err: base.Row_Id,
	req_eff: base.Row_Id,
	req_err: base.Row_Id,
	span: base.Byte_Span,
) {
	ce, oe: Dyn_Buf(Row_Entry)
	buf_init(&ce, u32(MAX_ROW_LEN))
	buf_init(&oe, u32(MAX_ROW_LEN))
	defer {
		buf_destroy(&ce, s.scratch_alloc)
		buf_destroy(&oe, s.scratch_alloc)
	}
	_, _, _ = flatten_row(&s.uc, cl_eff, &ce)
	_, _, _ = flatten_row(&s.uc, op_eff, &oe)
	for e in buf_slice(&ce) {
		in_op := false
		for o in buf_slice(&oe) {
			if o.label_sym == e.label_sym {
				in_op = true
				break
			}
		}
		if !in_op {
			row_add_effect_entry(s, req_eff, e.label_sym, e.payload, e.lin, span)
		}
	}
	buf_clear(&ce)
	buf_clear(&oe)
	_, _, _ = flatten_row(&s.uc, cl_err, &ce)
	_, _, _ = flatten_row(&s.uc, op_err, &oe)
	for e in buf_slice(&ce) {
		pt := resolve_type_root(&s.tp, e.payload)
		if pt == base.INVALID_TYPE || s.tp.kinds.items[u32(pt)] != .Fail_Set {
			continue
		}
		et := base.Type_Id(s.tp.a.items[u32(pt)])
		cs := resolve_ctor_set_root(&s.tp, Ctor_Set_Id(s.tp.b.items[u32(pt)]))
		op_mask: u64 = 0
		for o in buf_slice(&oe) {
			if o.label_sym == e.label_sym {
				opt := resolve_type_root(&s.tp, o.payload)
				if opt != base.INVALID_TYPE && s.tp.kinds.items[u32(opt)] == .Fail_Set {
					ocs := resolve_ctor_set_root(&s.tp, Ctor_Set_Id(s.tp.b.items[u32(opt)]))
					op_mask |= s.tp.ctor_sets.items[u32(ocs)].upper
				}
			}
		}
		rem := s.tp.ctor_sets.items[u32(cs)].lower & ~op_mask
		if rem != 0 {
			rcs, _ := tp_new_ctor_set_const(&s.tp, rem)
			row_add_error_entry(s, req_err, et, rcs, span)
		}
	}
}

@(private = "file")
bind_handler_clause_resume :: proc(
	s: ^Sema,
	hdl_id: Hdl_Def_Id,
	cl_idx: u32,
	cex: []u32,
	op_ret: base.Type_Id,
	out_ty: base.Type_Id,
) {
	cl := &s.hdl_clauses.items[cl_idx]
	res_sym := map_ast_str(s, base.Str_Id(cex[2]))
	rp := [1]base.Type_Id{op_ret}
	res_fn_ty, _ := tp_new_fn(&s.tp, rp[:], out_ty, ROW_EMPTY_EFF, ROW_EMPTY_ERR)
	rloc := declare_local(
		s, res_sym, res_fn_ty, cl.ast_node, ast.ast_get_span(s.ast_mod, cl.ast_node), true,
	)
	if rloc != INVALID_LOCAL {
		s.locals.items[u32(rloc)].is_resume_param = true
		s.locals.items[u32(rloc)].is_scoped_cap = true
	}
	cl = &s.hdl_clauses.items[cl_idx]
	cl.resume_local = rloc
	_, multi := analyze_resume_usage_in_node(s, cl.body_node, res_sym, false, 0)
	new_sh: core_ir.Handler_Shape = .Multi_Shot_Control if multi else .One_Shot_Control
	if new_sh == .Multi_Shot_Control || s.hdl_defs.items[u32(hdl_id)].shape != .Multi_Shot_Control {
		s.hdl_defs.items[u32(hdl_id)].shape = new_sh
		s.hdl_defs.items[u32(hdl_id)].cap_class = .Scoped_Control
	}
}

@(private = "file")
check_handler_clause_def :: proc(
	s: ^Sema,
	hdl_id: Hdl_Def_Id,
	cl_idx: u32,
	out_ty: base.Type_Id,
	req_eff: base.Row_Id,
	req_err: base.Row_Id,
) {
	hd := s.hdl_defs.items[u32(hdl_id)]
	cl := &s.hdl_clauses.items[cl_idx]
	if hd.target_eff == INVALID_EFF_DEF {
		return
	}
	op, _, ok := find_eff_op(s, hd.target_eff, cl.op_name)
	if !ok {
		emit_sema_error(
			s, .E0029_Unresolved_Name, ast.ast_get_span(s.ast_mod, cl.ast_node),
			"unknown operation in handler clause",
		)
		return
	}
	ta_end := hd.target_args_start + u32(hd.target_args_len)
	targs := s.hdl_target_args.items[hd.target_args_start:ta_end]
	cd := ast.ast_get_data(s.ast_mod, cl.ast_node)
	cex := ast.ast_get_extra_slice(s.ast_mod, cd.a, cd.b)
	le_start, le_len := record_closure_latent_effs(s, cl.ast_node, op.effect_row)
	push_scope_frame(s, Scope_Frame{
		is_handler_clause = true, closure_node = cl.ast_node,
		latent_effs_start = le_start, latent_effs_len = le_len,
	})
	ps_start := s.fn_param_locals.count
	for pi := u32(0); pi < u32(op.params_len) && int(5 + pi) < len(cex); pi += 1 {
		pat := base.Node_Id(cex[5 + pi])
		pt := s.eff_op_params.items[op.params_start + pi]
		if len(targs) > 0 {
			pt = subst_gen_args(s, pt, targs)
		}
		infer_pattern(s, pat, pt, false)
		res := s.node_res[u32(pat)]
		lsym := Local_Sym(res.id) if res.kind == .Local else INVALID_LOCAL
		_, _ = buf_push(&s.fn_param_locals, s.comp_alloc, lsym)
	}
	op_ret := subst_gen_args(s, op.ret_type, targs) if len(targs) > 0 else op.ret_type
	want_ret := op_ret
	if cl.has_resume {
		bind_handler_clause_resume(s, hdl_id, cl_idx, cex, op_ret, out_ty)
		want_ret = out_ty
	}
	cl = &s.hdl_clauses.items[cl_idx]
	cl.params_start = ps_start
	cl.params_len = u16(s.fn_param_locals.count - ps_start)
	cl_eff, _ := tp_new_row_var(&s.tp, .Effect, s.current_level)
	cl_err, _ := tp_new_row_var(&s.tp, .Error, s.current_level)
	saved_eff, saved_err, saved_ret := s.current_eff_row, s.current_err_row, s.current_ret_ty
	s.current_eff_row, s.current_err_row, s.current_ret_ty = cl_eff, cl_err, want_ret
	if cl.guard_node != base.INVALID_NODE {
		gty := infer_expr(s, cl.guard_node, TY_BOOL)
		emit_unify_diag(s, unify_types(&s.uc, gty, TY_BOOL), ast.ast_get_span(s.ast_mod, cl.guard_node))
	}
	bty := infer_block(s, cl.body_node, want_ret)
	sp := ast.ast_get_span(s.ast_mod, cl.ast_node)
	emit_unify_diag(s, unify_types(&s.uc, bty, want_ret), sp)
	s.current_eff_row, s.current_err_row, s.current_ret_ty = saved_eff, saved_err, saved_ret
	pop_scope_frame(s, false)
	ctor_set_solve_all(&s.tp)
	s.hdl_clauses.items[cl_idx].eff_row = cl_eff
	s.hdl_clauses.items[cl_idx].err_row = cl_err
	subtract_op_bidir_rows(s, cl_eff, cl_err, op.effect_row, op.error_row, req_eff, req_err, sp)
}

@(private = "file")
infer_handler_init_stmts :: proc(
	s: ^Sema,
	hdl_id: Hdl_Def_Id,
	init_eff: base.Row_Id,
	init_err: base.Row_Id,
) {
	hd := s.hdl_defs.items[u32(hdl_id)]
	s.current_eff_row = init_eff
	s.current_err_row = init_err
	init_loc_start := s.fn_param_locals.count
	init_stmts := ast.ast_get_extra_slice(s.ast_mod, hd.init_start, hd.init_start + u32(hd.init_len))
	for raw in init_stmts {
		st := base.Node_Id(raw)
		_ = infer_stmt(s, st, base.INVALID_TYPE)
		if ast.ast_get_kind(s.ast_mod, st) == .Assign && s.node_res[u32(st)].kind == .Local &&
		   s.node_res[u32(st)].aux == 0 {
			lsym := Local_Sym(s.node_res[u32(st)].id)
			s.locals.items[u32(lsym)].is_handler_init = true
			s.locals.items[u32(lsym)].owner_hdl = hdl_id
			_, _ = buf_push(&s.fn_param_locals, s.comp_alloc, lsym)
		}
	}
	hdp := &s.hdl_defs.items[u32(hdl_id)]
	hdp.init_locals_start = init_loc_start
	hdp.init_locals_len = u16(s.fn_param_locals.count - init_loc_start)
	hdp.init_eff_row = init_eff
	hdp.init_err_row = init_err
}

check_handler_body :: proc(s: ^Sema, hdl_id: Hdl_Def_Id) {
	hd := &s.hdl_defs.items[u32(hdl_id)]
	if hd.is_checked || hd.is_imported || hd.ast_node == base.INVALID_NODE {
		return
	}
	hd.is_checked = true
	hd.shape = .Service
	hd.cap_class = .Service
	saved_lvl, saved_hdl := s.current_level, s.current_hdl
	saved_eff, saved_err := s.current_eff_row, s.current_err_row
	saved_ret, saved_fn := s.current_ret_ty, s.current_fn
	s.current_level, s.current_hdl, s.current_fn = 1, hdl_id, INVALID_FN_DEF
	push_scope_frame(s, Scope_Frame{is_fn_boundary = true})
	for pi := u32(0); pi < u32(hd.params_len); pi += 1 {
		lsym := s.fn_param_locals.items[hd.params_start + pi]
		loc := s.locals.items[u32(lsym)]
		if loc.name != base.INVALID_STR && loc.name != s.prelude.s_wildcard {
			_, _ = buf_push(&s.scopes, s.comp_alloc, Scope_Entry{
				name = loc.name, local_sym = lsym, depth = s.scope_frames.count,
			})
		}
	}
	init_eff, _ := tp_new_row_var(&s.tp, .Effect, 1)
	init_err, _ := tp_new_row_var(&s.tp, .Error, 1)
	req_eff, _ := tp_new_row_var(&s.tp, .Effect, 1)
	req_err, _ := tp_new_row_var(&s.tp, .Error, 1)
	infer_handler_init_stmts(s, hdl_id, init_eff, init_err)
	hd = &s.hdl_defs.items[u32(hdl_id)]
	merge_eff_row_into(s, req_eff, init_eff, hd.span)
	merge_err_row_into(s, req_err, init_err, hd.span)
	body_ret, _ := tp_new_var(&s.tp, 1)
	out_ret := body_ret
	if hd.has_value_clause {
		val_eff, _ := tp_new_row_var(&s.tp, .Effect, 1)
		val_err, _ := tp_new_row_var(&s.tp, .Error, 1)
		s.current_eff_row, s.current_err_row = val_eff, val_err
		out_ret, _ = tp_new_var(&s.tp, 1)
		vd := ast.ast_get_data(s.ast_mod, hd.value_clause_node)
		push_scope_frame(s, Scope_Frame{
			is_handler_clause = true, closure_node = hd.value_clause_node,
		})
		vpat := base.Node_Id(vd.b)
		infer_pattern(s, vpat, body_ret, false)
		if vpat != base.INVALID_NODE && s.node_res[u32(vpat)].kind == .Local {
			s.hdl_defs.items[u32(hdl_id)].value_param_local = Local_Sym(s.node_res[u32(vpat)].id)
		}
		vty := infer_block(s, base.Node_Id(vd.a), out_ret)
		emit_unify_diag(s, unify_types(&s.uc, vty, out_ret), hd.span)
		pop_scope_frame(s, false)
		s.hdl_defs.items[u32(hdl_id)].val_eff_row = val_eff
		s.hdl_defs.items[u32(hdl_id)].val_err_row = val_err
		merge_eff_row_into(s, req_eff, val_eff, hd.span)
		merge_err_row_into(s, req_err, val_err, hd.span)
	}
	for ci := u32(0); ci < u32(s.hdl_defs.items[u32(hdl_id)].clauses_len); ci += 1 {
		check_handler_clause_def(
			s, hdl_id, s.hdl_defs.items[u32(hdl_id)].clauses_start + ci, out_ret, req_eff, req_err,
		)
	}
	pop_scope_frame(s, false)
	default_int_lit_vars(&s.uc, 1)
	ctor_set_solve_all(&s.tp)
	finalize_handler_req_caps(s, hdl_id, req_eff, req_err, body_ret, out_ret)
	s.current_level, s.current_hdl = saved_lvl, saved_hdl
	s.current_eff_row, s.current_err_row = saved_eff, saved_err
	s.current_ret_ty, s.current_fn = saved_ret, saved_fn
}

@(private = "file")
finalize_handler_req_caps :: proc(
	s: ^Sema,
	hdl_id: Hdl_Def_Id,
	req_eff: base.Row_Id,
	req_err: base.Row_Id,
	body_ret: base.Type_Id,
	out_ret: base.Type_Id,
) {
	es: Dyn_Buf(Row_Entry)
	buf_init(&es, u32(MAX_ROW_LEN))
	defer buf_destroy(&es, s.scratch_alloc)
	_, _, _ = flatten_row(&s.uc, req_eff, &es)
	rc_start := s.hdl_req_caps.count
	for e in buf_slice(&es) {
		if eid, ok := eff_def_from_row_entry(s, e); ok && is_cap_passing_eff(s, eid) {
			dup := false
			for prev in s.hdl_req_caps.items[rc_start:s.hdl_req_caps.count] {
				if prev == eid {
					dup = true
					break
				}
			}
			if !dup {
				_, _ = buf_push(&s.hdl_req_caps, s.comp_alloc, eid)
			}
		}
	}
	sort_eff_def_ids_canonical(s, s.hdl_req_caps.items[rc_start:s.hdl_req_caps.count])
	closed_eff := ROW_EMPTY_EFF
	if es.count > 0 {
		if nr, ok := tp_new_row(&s.tp, .Effect, buf_slice(&es), base.INVALID_ROW, 0); ok {
			closed_eff = nr
		}
	}
	buf_clear(&es)
	_, _, _ = flatten_row(&s.uc, req_err, &es)
	closed_err := ROW_EMPTY_ERR
	if es.count > 0 {
		if nr, ok := tp_new_row(&s.tp, .Error, buf_slice(&es), base.INVALID_ROW, 0); ok {
			closed_err = nr
		}
	}
	hd := &s.hdl_defs.items[u32(hdl_id)]
	hd.req_eff_row = closed_eff
	hd.req_err_row = closed_err
	hd.body_ret_ty = resolve_type_root(&s.tp, body_ret)
	hd.out_ret_ty = resolve_type_root(&s.tp, out_ret)
	hd.req_caps_start = rc_start
	hd.req_caps_len = u16(s.hdl_req_caps.count - rc_start)
}

check_all_handler_bodies :: proc(s: ^Sema) {
	for i := u32(1); i < s.hdl_defs.count; i += 1 {
		check_handler_body(s, Hdl_Def_Id(i))
	}
}

infer_handler_ref_expr :: proc(
	s: ^Sema,
	node: base.Node_Id,
	hdl_id: Hdl_Def_Id,
	in_handle_with: bool,
) -> base.Type_Id {
	check_handler_body(s, hdl_id)
	hd := s.hdl_defs.items[u32(hdl_id)]
	span := ast.ast_get_span(s.ast_mod, node)
	if hd.params_len != 0 {
		emit_sema_error(s, .E0040_Arity_Mismatch, span, "handler requires arguments")
	}
	if !in_handle_with && hd.cap_class == .Scoped_Control {
		emit_sema_error(
			s, .E0047_Escaped_Scoped_Capability, span,
			"scoped control handler cannot be used as a first-class value",
		)
	}
	if !in_handle_with {
		merge_eff_row_into(s, s.current_eff_row, hd.req_eff_row, span)
		merge_err_row_into(s, s.current_err_row, hd.req_err_row, span)
		record_row_eff_uses_in_closures(s, hd.req_eff_row, span)
	}
	s.node_res[u32(node)] = Node_Res{kind = .Handler_Ctor, id = u32(hdl_id)}
	return hd.handler_type
}

infer_handler_ctor_call :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	hdl_id: Hdl_Def_Id,
	args: []u32,
	in_handle_with: bool,
) -> base.Type_Id {
	check_handler_body(s, hdl_id)
	hd := s.hdl_defs.items[u32(hdl_id)]
	span := ast.ast_get_span(s.ast_mod, call_node)
	if len(args) != int(hd.params_len) {
		emit_sema_error(s, .E0040_Arity_Mismatch, span, "handler argument count mismatch")
	} else {
		for raw, i in args {
			an := base.Node_Id(raw)
			ploc := s.fn_param_locals.items[hd.params_start + u32(i)]
			pt := s.locals.items[u32(ploc)].type_id
			aty := infer_expr(s, an, pt)
			emit_unify_diag(s, unify_types(&s.uc, aty, pt), ast.ast_get_span(s.ast_mod, an))
			mark_esc_first_class(s, s.node_esc[u32(an)])
		}
	}
	if !in_handle_with && hd.cap_class == .Scoped_Control {
		emit_sema_error(
			s, .E0047_Escaped_Scoped_Capability, span,
			"scoped control handler cannot be constructed as a first-class value",
		)
	}
	if !in_handle_with {
		merge_eff_row_into(s, s.current_eff_row, hd.req_eff_row, span)
		merge_err_row_into(s, s.current_err_row, hd.req_err_row, span)
		record_row_eff_uses_in_closures(s, hd.req_eff_row, span)
	}
	s.node_res[u32(call_node)] = Node_Res{kind = .Handler_Ctor, id = u32(hdl_id)}
	return hd.handler_type
}
