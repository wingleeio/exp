package sema

import "exp:ast"
import "exp:base"
import "exp:core_ir"

ensure_affine_guard_slot :: proc(lc: ^Lower_Ctx, lsym: Local_Sym) -> core_ir.Local_Id {
	if lsym == INVALID_LOCAL || int(u32(lsym)) >= len(lc.affine_guards) {
		return core_ir.INVALID_LOCAL
	}
	if lc.affine_guards[u32(lsym)] != core_ir.INVALID_LOCAL {
		return lc.affine_guards[u32(lsym)]
	}
	gloc, _ := core_ir.add_func_local(lc.b, lc.cur_core_fn, core_ir.Core_Local{
		name = make_synth_sym(lc, "__alive_"), type_id = lc.cty_bool, is_mutated = true,
	})
	lc_set_guard(lc, u32(lsym), gloc)
	return gloc
}

get_or_create_close_fn :: proc(
	lc: ^Lower_Ctx,
	sema_ty: base.Type_Id,
	core_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Func_Id {
	s := lc.s
	if sema_ty == base.INVALID_TYPE {
		return base.INVALID_FUNC
	}
	rt := resolve_type_root(&s.tp, sema_ty)
	idx := u32(rt)
	k := s.tp.kinds.items[idx]
	if k == .Variant || k == .Distinct || k == .Opaque_Extern {
		td := s.type_defs.items[s.tp.a.items[idx]]
		if td.close_fn != INVALID_FN_DEF {
			return lc.fn_def_to_core[u32(td.close_fn)]
		}
		cur := td.super_type
		for step := u32(0); step < 32 && cur != INVALID_TYPE_DEF; step += 1 {
			if u32(cur) >= s.type_defs.count {
				break
			}
			std := s.type_defs.items[u32(cur)]
			if std.close_fn != INVALID_FN_DEF {
				return lc.fn_def_to_core[u32(std.close_fn)]
			}
			cur = std.super_type
		}
	}
	if k == .Record && s.tp.b.items[idx] != 0 {
		td := s.type_defs.items[s.tp.b.items[idx]]
		if td.close_fn != INVALID_FN_DEF {
			return lc.fn_def_to_core[u32(td.close_fn)]
		}
	}
	if !type_is_affine(s, rt) {
		return base.INVALID_FUNC
	}
	for entry in buf_slice(&lc.agg_drop_fns) {
		if entry.core_ty == core_ty {
			return entry.drop_fn
		}
	}
	cfn, _ := core_ir.reserve_func(
		lc.b, make_synth_sym(lc, "__drop_agg_"), lc.cty_unit, {}, .Pure, {}, sp,
	)
	_, _ = buf_push(&lc.agg_drop_fns, lc.scratch, Agg_Drop_Entry{core_ty = core_ty, drop_fn = cfn})
	_, _ = buf_push(&lc.pending, lc.scratch, Pending_Closure{
		kind = .Agg_Drop_Fn, core_fn = cfn, fn_type = rt, body_ty = core_ty,
	})
	return cfn
}

@(private = "file")
emit_agg_drop_call :: proc(
	lc: ^Lower_Ctx,
	sema_ty: base.Type_Id,
	val_core: base.Core_Id,
	stmts: ^Dyn_Buf(base.Core_Id),
) {
	if !type_is_affine(lc.s, sema_ty) {
		return
	}
	cty := lower_type(lc, sema_ty)
	cfn := get_or_create_close_fn(lc, sema_ty, cty, {})
	if cfn == base.INVALID_FUNC {
		return
	}
	args := [1]base.Core_Id{val_core}
	call, _ := core_ir.emit_call_direct(lc.b, cfn, args[:], nil, lc.cty_unit, {}, {}, .Pure, {})
	_, _ = buf_push(stmts, lc.scratch, call)
}

@(private = "file")
emit_agg_drop_variant :: proc(
	lc: ^Lower_Ctx,
	ploc: core_ir.Local_Id,
	pc: Pending_Closure,
	stmts: ^Dyn_Buf(base.Core_Id),
) {
	s := lc.s
	td_id := Type_Def_Id(s.tp.a.items[u32(pc.fn_type)])
	td := s.type_defs.items[u32(td_id)]
	targs := get_nominal_args(&s.tp, pc.fn_type)
	if td.ctors_len == 1 {
		cd := s.ctor_defs.items[td.ctors_start]
		for f := i32(cd.fields_len) - 1; f >= 0; f -= 1 {
			raw_ft := s.field_defs.items[cd.fields_start + u32(f)].type_id
			ft := subst_gen_args(s, raw_ft, targs) if len(targs) > 0 else raw_ft
			if !type_is_affine(s, ft) {
				continue
			}
			vg, _ := core_ir.emit_local_get(lc.b, ploc, pc.body_ty, {})
			fv, _ := core_ir.emit_variant_field(lc.b, vg, u32(cd.tag), u32(f), lower_type(lc, ft), {})
			emit_agg_drop_call(lc, ft, fv, stmts)
		}
		return
	}
	arms: Dyn_Buf(core_ir.Switch_Tag_Arm)
	buf_init(&arms, u32(td.ctors_len))
	defer buf_destroy(&arms, lc.scratch)
	for ci := u32(0); ci < u32(td.ctors_len); ci += 1 {
		cd := s.ctor_defs.items[td.ctors_start + ci]
		arm_stmts: Dyn_Buf(base.Core_Id)
		buf_init(&arm_stmts, 4)
		defer buf_destroy(&arm_stmts, lc.scratch)
		for f := i32(cd.fields_len) - 1; f >= 0; f -= 1 {
			raw_ft := s.field_defs.items[cd.fields_start + u32(f)].type_id
			ft := subst_gen_args(s, raw_ft, targs) if len(targs) > 0 else raw_ft
			if !type_is_affine(s, ft) {
				continue
			}
			vg, _ := core_ir.emit_local_get(lc.b, ploc, pc.body_ty, {})
			fv, _ := core_ir.emit_variant_field(lc.b, vg, u32(cd.tag), u32(f), lower_type(lc, ft), {})
			emit_agg_drop_call(lc, ft, fv, &arm_stmts)
		}
		_, _ = buf_push(&arm_stmts, lc.scratch, emit_unit(lc, {}))
		abody, _ := core_ir.emit_seq(lc.b, buf_slice(&arm_stmts), lc.cty_unit, {})
		_, _ = buf_push(&arms, lc.scratch, core_ir.Switch_Tag_Arm{tag = u32(cd.tag), body = abody})
	}
	vg, _ := core_ir.emit_local_get(lc.b, ploc, pc.body_ty, {})
	sw, _ := core_ir.emit_switch_tag(lc.b, vg, buf_slice(&arms), emit_unit(lc, {}), lc.cty_unit, {})
	_, _ = buf_push(stmts, lc.scratch, sw)
}

@(private = "file")
emit_agg_drop_option :: proc(
	lc: ^Lower_Ctx,
	ploc: core_ir.Local_Id,
	pc: Pending_Closure,
	stmts: ^Dyn_Buf(base.Core_Id),
) {
	elem := base.Type_Id(lc.s.tp.a.items[u32(pc.fn_type)])
	if !type_is_affine(lc.s, elem) {
		return
	}
	vg1, _ := core_ir.emit_local_get(lc.b, ploc, pc.body_ty, {})
	is_s, _ := core_ir.emit_node(
		lc.b, .Option_Is_Some, lc.cty_bool, core_ir.Core_Node_Data{a = u32(vg1)}, {}, {}, .Pure, {},
	)
	vg2, _ := core_ir.emit_local_get(lc.b, ploc, pc.body_ty, {})
	uw, _ := core_ir.emit_node(
		lc.b, .Option_Unwrap, lower_type(lc, elem), core_ir.Core_Node_Data{a = u32(vg2)},
		{}, {}, .Pure, {},
	)
	then_s: Dyn_Buf(base.Core_Id)
	buf_init(&then_s, 2)
	defer buf_destroy(&then_s, lc.scratch)
	emit_agg_drop_call(lc, elem, uw, &then_s)
	_, _ = buf_push(&then_s, lc.scratch, emit_unit(lc, {}))
	tb, _ := core_ir.emit_seq(lc.b, buf_slice(&then_s), lc.cty_unit, {})
	br, _ := core_ir.emit_if(lc.b, is_s, tb, emit_unit(lc, {}), lc.cty_unit, {})
	_, _ = buf_push(stmts, lc.scratch, br)
}

@(private = "file")
emit_agg_drop_map :: proc(
	lc: ^Lower_Ctx,
	ploc: core_ir.Local_Id,
	pc: Pending_Closure,
	stmts: ^Dyn_Buf(base.Core_Id),
) {
	s := lc.s
	kt := base.Type_Id(s.tp.a.items[u32(pc.fn_type)])
	vt := base.Type_Id(s.tp.b.items[u32(pc.fn_type)])
	if !type_is_affine(s, kt) && !type_is_affine(s, vt) {
		return
	}
	pair := [2]base.Type_Id{kt, vt}
	pair_sema, _ := tp_new_tuple(&s.tp, pair[:])
	pair_cty := lower_type(lc, pair_sema)
	iloc, _ := core_ir.add_func_local(lc.b, pc.core_fn, core_ir.Core_Local{
		name = make_synth_sym(lc, "__dm"), type_id = pair_cty,
	})
	bs: Dyn_Buf(base.Core_Id)
	buf_init(&bs, 4)
	defer buf_destroy(&bs, lc.scratch)
	if type_is_affine(s, vt) {
		ig, _ := core_ir.emit_local_get(lc.b, iloc, pair_cty, {})
		ev, _ := core_ir.emit_node(
			lc.b, .Tuple_Get, lower_type(lc, vt), core_ir.Core_Node_Data{a = u32(ig), b = 1},
			{}, {}, .Pure, {},
		)
		emit_agg_drop_call(lc, vt, ev, &bs)
	}
	if type_is_affine(s, kt) {
		ig, _ := core_ir.emit_local_get(lc.b, iloc, pair_cty, {})
		ek, _ := core_ir.emit_node(
			lc.b, .Tuple_Get, lower_type(lc, kt), core_ir.Core_Node_Data{a = u32(ig), b = 0},
			{}, {}, .Pure, {},
		)
		emit_agg_drop_call(lc, kt, ek, &bs)
	}
	_, _ = buf_push(&bs, lc.scratch, emit_unit(lc, {}))
	lb, _ := core_ir.emit_seq(lc.b, buf_slice(&bs), lc.cty_unit, {})
	vg, _ := core_ir.emit_local_get(lc.b, ploc, pc.body_ty, {})
	ex := [3]u32{u32(iloc), u32(vg), u32(lb)}
	es, _ := core_ir.push_extra(lc.b, ex[:])
	lp, _ := core_ir.emit_node(
		lc.b, .Loop_For_Each, lc.cty_unit, core_ir.Core_Node_Data{a = es}, {}, {}, .Pure, {},
	)
	_, _ = buf_push(stmts, lc.scratch, lp)
}

@(private = "file")
emit_agg_drop_coll :: proc(
	lc: ^Lower_Ctx,
	ploc: core_ir.Local_Id,
	pc: Pending_Closure,
	k: Type_Kind,
	stmts: ^Dyn_Buf(base.Core_Id),
) {
	s := lc.s
	if k == .Option {
		emit_agg_drop_option(lc, ploc, pc, stmts)
		return
	}
	if k == .Distinct {
		td := s.type_defs.items[s.tp.a.items[u32(pc.fn_type)]]
		vg, _ := core_ir.emit_local_get(lc.b, ploc, pc.body_ty, {})
		emit_agg_drop_call(lc, td.underlying_type, vg, stmts)
		return
	}
	if k == .List || k == .Vector {
		elem := base.Type_Id(s.tp.a.items[u32(pc.fn_type)])
		if !type_is_affine(s, elem) {
			return
		}
		ecty := lower_type(lc, elem)
		iloc, _ := core_ir.add_func_local(lc.b, pc.core_fn, core_ir.Core_Local{
			name = make_synth_sym(lc, "__di"), type_id = ecty,
		})
		ig, _ := core_ir.emit_local_get(lc.b, iloc, ecty, {})
		bs: Dyn_Buf(base.Core_Id)
		buf_init(&bs, 2)
		defer buf_destroy(&bs, lc.scratch)
		emit_agg_drop_call(lc, elem, ig, &bs)
		_, _ = buf_push(&bs, lc.scratch, emit_unit(lc, {}))
		lb, _ := core_ir.emit_seq(lc.b, buf_slice(&bs), lc.cty_unit, {})
		vg, _ := core_ir.emit_local_get(lc.b, ploc, pc.body_ty, {})
		ex := [3]u32{u32(iloc), u32(vg), u32(lb)}
		es, _ := core_ir.push_extra(lc.b, ex[:])
		lp, _ := core_ir.emit_node(
			lc.b, .Loop_For_Each, lc.cty_unit, core_ir.Core_Node_Data{a = es}, {}, {}, .Pure, {},
		)
		_, _ = buf_push(stmts, lc.scratch, lp)
		return
	}
	if k == .Map {
		emit_agg_drop_map(lc, ploc, pc, stmts)
	}
}

lower_pending_agg_drop_fn :: proc(lc: ^Lower_Ctx, pc: Pending_Closure) {
	s := lc.s
	ploc, _ := core_ir.add_func_param(lc.b, pc.core_fn, core_ir.Core_Local{
		name = make_synth_sym(lc, "__v"), type_id = pc.body_ty, ownership = .Sink, is_affine = true,
	})
	stmts: Dyn_Buf(base.Core_Id)
	buf_init(&stmts, 8)
	defer buf_destroy(&stmts, lc.scratch)
	k := s.tp.kinds.items[u32(pc.fn_type)]
	if k == .Tuple {
		elems := get_tuple_elems(&s.tp, pc.fn_type)
		for i := len(elems) - 1; i >= 0; i -= 1 {
			if !type_is_affine(s, elems[i]) {
				continue
			}
			vg, _ := core_ir.emit_local_get(lc.b, ploc, pc.body_ty, {})
			eg, _ := core_ir.emit_node(
				lc.b, .Tuple_Get, lower_type(lc, elems[i]),
				core_ir.Core_Node_Data{a = u32(vg), b = u32(i)}, {}, {}, .Pure, {},
			)
			emit_agg_drop_call(lc, elems[i], eg, &stmts)
		}
	} else if k == .Record {
		row := resolve_row_root(&s.tp, base.Row_Id(s.tp.a.items[u32(pc.fn_type)]))
		es: Dyn_Buf(Row_Entry)
		buf_init(&es, 32)
		defer buf_destroy(&es, lc.scratch)
		_, _, _ = flatten_row(&s.uc, row, &es)
		sl := buf_slice(&es)
		for i := len(sl) - 1; i >= 0; i -= 1 {
			if !type_is_affine(s, sl[i].payload) {
				continue
			}
			vg, _ := core_ir.emit_local_get(lc.b, ploc, pc.body_ty, {})
			fg, _ := core_ir.emit_record_get(
				lc.b, vg, sl[i].label_sym, u32(i), lower_type(lc, sl[i].payload), {},
			)
			emit_agg_drop_call(lc, sl[i].payload, fg, &stmts)
		}
	} else if k == .Variant {
		emit_agg_drop_variant(lc, ploc, pc, &stmts)
	} else {
		emit_agg_drop_coll(lc, ploc, pc, k, &stmts)
	}
	_, _ = buf_push(&stmts, lc.scratch, emit_unit(lc, {}))
	body, _ := core_ir.emit_seq(lc.b, buf_slice(&stmts), lc.cty_unit, {})
	core_ir.set_func_body(lc.b, pc.core_fn, body)
}

emit_affine_move_read :: proc(
	lc: ^Lower_Ctx,
	lsym: Local_Sym,
	sp: base.Byte_Span,
) -> base.Core_Id {
	val := emit_read_local_sym(lc, lsym, sp)
	if lsym == INVALID_LOCAL || int(u32(lsym)) >= len(lc.affine_guards) {
		return val
	}
	gloc := lc.affine_guards[u32(lsym)]
	if gloc == core_ir.INVALID_LOCAL {
		return val
	}
	vty := lc.b.types[u32(val)]
	stmts: Dyn_Buf(base.Core_Id)
	buf_init(&stmts, 4)
	defer buf_destroy(&stmts, lc.scratch)
	tmp := make_temp_local(lc, vty, val, sp, &stmts)
	cf, _ := core_ir.emit_const_bool(lc.b, lc.cty_bool, false, sp)
	gs, _ := core_ir.emit_local_set(lc.b, gloc, cf, lc.cty_unit, sp)
	_, _ = buf_push(&stmts, lc.scratch, gs)
	tg, _ := core_ir.emit_local_get(lc.b, tmp, vty, sp)
	_, _ = buf_push(&stmts, lc.scratch, tg)
	seq, _ := core_ir.emit_seq(lc.b, buf_slice(&stmts), vty, sp)
	return seq
}

emit_affine_overwrite :: proc(
	lc: ^Lower_Ctx,
	lsym: Local_Sym,
	val_core: base.Core_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	loc := lc.s.locals.items[u32(lsym)]
	vty := lc.b.types[u32(val_core)]
	target_loc := ensure_local_slot(lc, lsym)
	gloc := ensure_affine_guard_slot(lc, lsym)
	close_fn := get_or_create_close_fn(lc, loc.type_id, vty, sp)
	stmts: Dyn_Buf(base.Core_Id)
	buf_init(&stmts, 6)
	defer buf_destroy(&stmts, lc.scratch)
	tmp := make_temp_local(lc, vty, val_core, sp, &stmts)
	if close_fn != base.INVALID_FUNC {
		dr, _ := core_ir.emit_drop_affine(lc.b, target_loc, gloc, close_fn, lc.cty_unit, sp)
		_, _ = buf_push(&stmts, lc.scratch, dr)
	}
	tg, _ := core_ir.emit_local_get(lc.b, tmp, vty, sp)
	_, _ = buf_push(&stmts, lc.scratch, emit_write_local_sym(lc, lsym, tg, sp))
	ct, _ := core_ir.emit_const_bool(lc.b, lc.cty_bool, true, sp)
	gs, _ := core_ir.emit_local_set(lc.b, gloc, ct, lc.cty_unit, sp)
	_, _ = buf_push(&stmts, lc.scratch, gs)
	seq, _ := core_ir.emit_seq(lc.b, buf_slice(&stmts), lc.cty_unit, sp)
	return seq
}

collect_pat_affine_locals :: proc(
	lc: ^Lower_Ctx,
	pat: base.Node_Id,
	out: ^Dyn_Buf(Local_Sym),
) {
	if pat == base.INVALID_NODE {
		return
	}
	s := lc.s
	k := ast.ast_get_kind(s.ast_mod, pat)
	d := ast.ast_get_data(s.ast_mod, pat)
	if k == .Pat_Ident && s.node_res[u32(pat)].kind == .Local {
		lsym := Local_Sym(s.node_res[u32(pat)].id)
		if type_is_affine(s, s.locals.items[u32(lsym)].type_id) {
			_, _ = buf_push(out, lc.scratch, lsym)
		}
		return
	}
	if k == .Pat_Or {
		collect_pat_affine_locals(lc, base.Node_Id(d.a), out)
		return
	}
	if k == .Pat_Record_Field {
		collect_pat_affine_locals(lc, base.Node_Id(d.b), out)
		return
	}
	if k == .Pat_Tuple || k == .Pat_List || k == .Pat_Record || k == .Pat_Ctor {
		items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
		start := 1 if k == .Pat_Ctor else 0
		for i := start; i < len(items); i += 1 {
			collect_pat_affine_locals(lc, base.Node_Id(items[i]), out)
		}
	}
}

collect_stmt_new_affine_locals :: proc(
	lc: ^Lower_Ctx,
	st: base.Node_Id,
	out: ^Dyn_Buf(Local_Sym),
) {
	s := lc.s
	k := ast.ast_get_kind(s.ast_mod, st)
	if k == .Assign {
		res := s.node_res[u32(st)]
		if res.kind == .Local && res.aux == 0 {
			lsym := Local_Sym(res.id)
			if type_is_affine(s, s.locals.items[u32(lsym)].type_id) {
				_, _ = buf_push(out, lc.scratch, lsym)
			}
		}
		return
	}
	if k == .Bind_Pattern {
		d := ast.ast_get_data(s.ast_mod, st)
		collect_pat_affine_locals(lc, base.Node_Id(d.a), out)
	}
}

wrap_stmt_with_affine_drops :: proc(
	lc: ^Lower_Ctx,
	bind_core: base.Core_Id,
	aff_locals: []Local_Sym,
	rest_start: u32,
	rest_end: u32,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	pre: Dyn_Buf(base.Core_Id)
	buf_init(&pre, u32(len(aff_locals)) + 2)
	defer buf_destroy(&pre, lc.scratch)
	_, _ = buf_push(&pre, lc.scratch, bind_core)
	for lsym in aff_locals {
		gloc := ensure_affine_guard_slot(lc, lsym)
		ct, _ := core_ir.emit_const_bool(lc.b, lc.cty_bool, true, sp)
		gb, _ := core_ir.emit_let_bind(lc.b, gloc, ct, lc.cty_unit, sp)
		_, _ = buf_push(&pre, lc.scratch, gb)
	}
	lc.tail_barrier += 1
	wrapped := lower_stmt_slice(lc, rest_start, rest_end, sp)
	lc.tail_barrier -= 1
	for i := len(aff_locals) - 1; i >= 0; i -= 1 {
		lsym := aff_locals[i]
		loc := s.locals.items[u32(lsym)]
		tloc := ensure_local_slot(lc, lsym)
		gloc := lc.affine_guards[u32(lsym)]
		cty := lc.b.locals.items[u32(tloc)].type_id
		cfn := get_or_create_close_fn(lc, loc.type_id, cty, sp)
		if cfn == base.INVALID_FUNC {
			continue
		}
		dr, _ := core_ir.emit_drop_affine(lc.b, tloc, gloc, cfn, lc.cty_unit, sp)
		rty := lc.b.types[u32(wrapped)]
		wrapped, _ = core_ir.emit_try_finally(lc.b, wrapped, dr, rty, {}, sp)
	}
	_, _ = buf_push(&pre, lc.scratch, wrapped)
	rty := lc.b.types[u32(wrapped)]
	seq, _ := core_ir.emit_seq(lc.b, buf_slice(&pre), rty, sp)
	return seq
}

init_fn_sink_param_guards :: proc(
	lc: ^Lower_Ctx,
	fd: Fn_Def,
	stmts: ^Dyn_Buf(base.Core_Id),
) {
	s := lc.s
	for p := u32(0); p < u32(fd.params_len); p += 1 {
		if is_close_fn_def(s, fd.id) && p == 0 {
			continue
		}
		if !is_fn_param_sink(s, fd.id, p) {
			continue
		}
		lsym := s.fn_param_locals.items[fd.params_start + p]
		gloc := ensure_affine_guard_slot(lc, lsym)
		ct, _ := core_ir.emit_const_bool(lc.b, lc.cty_bool, true, fd.span)
		gb, _ := core_ir.emit_let_bind(lc.b, gloc, ct, lc.cty_unit, fd.span)
		_, _ = buf_push(stmts, lc.scratch, gb)
	}
}

wrap_fn_sink_param_drops :: proc(
	lc: ^Lower_Ctx,
	fd: Fn_Def,
	body_core: base.Core_Id,
) -> base.Core_Id {
	s := lc.s
	cur := body_core
	for pi := int(fd.params_len) - 1; pi >= 0; pi -= 1 {
		p := u32(pi)
		if is_close_fn_def(s, fd.id) && p == 0 {
			continue
		}
		if !is_fn_param_sink(s, fd.id, p) {
			continue
		}
		lsym := s.fn_param_locals.items[fd.params_start + p]
		loc := s.locals.items[u32(lsym)]
		tloc := lc.local_map[u32(lsym)]
		gloc := lc.affine_guards[u32(lsym)]
		cty := lc.b.locals.items[u32(tloc)].type_id
		cfn := get_or_create_close_fn(lc, loc.type_id, cty, fd.span)
		if cfn == base.INVALID_FUNC {
			continue
		}
		dr, _ := core_ir.emit_drop_affine(lc.b, tloc, gloc, cfn, lc.cty_unit, fd.span)
		rty := lc.b.types[u32(cur)]
		cur, _ = core_ir.emit_try_finally(lc.b, cur, dr, rty, {}, fd.span)
	}
	return cur
}
