package sema

import "core:mem"
import "exp:ast"
import "exp:base"
import "exp:core_ir"

emit_op_with_count :: proc(
	lc: ^Lower_Ctx,
	op: core_ir.Core_Op,
	sub_kind: u32,
	args: []base.Core_Id,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	ex: Dyn_Buf(u32)
	buf_init(&ex, u32(len(args)) + 1)
	defer buf_destroy(&ex, lc.scratch)
	_, _ = buf_push(&ex, lc.scratch, u32(len(args)))
	for a in args {
		_, _ = buf_push(&ex, lc.scratch, u32(a))
	}
	es, _ := core_ir.push_extra(lc.b, buf_slice(&ex))
	id, _ := core_ir.emit_node(
		lc.b, op, res_ty, core_ir.Core_Node_Data{a = es, b = sub_kind}, {}, {}, .Pure, sp,
	)
	return id
}

emit_list_op :: proc(
	lc: ^Lower_Ctx,
	kind: core_ir.List_Prim_Kind,
	args: []base.Core_Id,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	return emit_op_with_count(lc, .List_Op, u32(kind), args, res_ty, sp)
}

emit_vector_op :: proc(
	lc: ^Lower_Ctx,
	kind: core_ir.Vector_Prim_Kind,
	args: []base.Core_Id,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	return emit_op_with_count(lc, .Vector_Op, u32(kind), args, res_ty, sp)
}

emit_map_op :: proc(
	lc: ^Lower_Ctx,
	kind: core_ir.Map_Prim_Kind,
	args: []base.Core_Id,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	return emit_op_with_count(lc, .Map_Op, u32(kind), args, res_ty, sp)
}

emit_string_op :: proc(
	lc: ^Lower_Ctx,
	kind: core_ir.String_Prim_Kind,
	args: []base.Core_Id,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	return emit_op_with_count(lc, .String_Op, u32(kind), args, res_ty, sp)
}

emit_bytes_op :: proc(
	lc: ^Lower_Ctx,
	kind: core_ir.Bytes_Prim_Kind,
	args: []base.Core_Id,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	return emit_op_with_count(lc, .Bytes_Op, u32(kind), args, res_ty, sp)
}

emit_call_sema_fn :: proc(
	lc: ^Lower_Ctx,
	fn_id: Fn_Def_Id,
	args: []base.Core_Id,
	res_ty: base.Type_Id,
	flags: core_ir.Core_Flags,
	sp: base.Byte_Span,
	caps: []base.Core_Id = nil,
) -> base.Core_Id {
	fd := lc.s.fn_defs.items[u32(fn_id)]
	if fd.is_imported || (.Extern in fd.attrs) || (.Macro in fd.attrs) {
		ext_id := lc.fn_def_to_ext[u32(fn_id)]
		id, _ := core_ir.emit_call_extern(lc.b, ext_id, args, res_ty, fd.effect_flags, fd.abi_mode, sp)
		return id
	}
	cfn := lc.fn_def_to_core[u32(fn_id)]
	clean_flags := flags
	if lc.tail_barrier > 0 {
		clean_flags -= {.Is_Tail_Call}
	}
	id, _ := core_ir.emit_call_direct(
		lc.b, cfn, args, caps, res_ty, clean_flags, fd.effect_flags, fd.abi_mode, sp,
	)
	return id
}

@(private = "file")
find_active_dict_local :: proc(
	lc: ^Lower_Ctx,
	gen_idx: u32,
	abil_id: Abil_Def_Id,
) -> (core_ir.Local_Id, bool) {
	for dp in buf_slice(&lc.cur_dict_params) {
		if dp.gen_idx == gen_idx && dp.abil_def == abil_id {
			return dp.local_id, true
		}
	}
	return core_ir.INVALID_LOCAL, false
}

@(private = "file")
find_call_dict_site :: proc(lc: ^Lower_Ctx, call_node: base.Node_Id) -> (Call_Dict_Site, bool) {
	if lc.s.call_dict_sites.count == 0 {
		return {}, false
	}
	if len(lc.call_dict_site_idx.entries) > 0 {
		if val, ok := sym_index_find(&lc.call_dict_site_idx, base.Str_Id(call_node)); ok && val > 0 {
			return lc.s.call_dict_sites.items[val - 1], true
		}
		return {}, false
	}
	for site in buf_slice(&lc.s.call_dict_sites) {
		if site.call_node == call_node {
			return site, true
		}
	}
	return Call_Dict_Site{}, false
}

@(private = "file")
emit_dict_for_type :: proc(
	lc: ^Lower_Ctx,
	sema_ty: base.Type_Id,
	abil_id: Abil_Def_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	rt := resolve_type_root(&s.tp, sema_ty) if sema_ty != base.INVALID_TYPE else base.INVALID_TYPE
	if rt != base.INVALID_TYPE {
		rk := s.tp.kinds.items[u32(rt)]
		if rk == .Gen {
			if dloc, ok := find_active_dict_local(lc, s.tp.a.items[u32(rt)], abil_id); ok {
				g, _ := core_ir.emit_local_get(lc.b, dloc, lc.cty_poly, sp)
				return g
			}
		}
		if rk == .Variant || rk == .Distinct || (rk == .Record && s.tp.b.items[u32(rt)] != 0) {
			raw_td := s.tp.b.items[u32(rt)] if rk == .Record else s.tp.a.items[u32(rt)]
			td_id := Type_Def_Id(raw_td)
			ad := s.abil_defs.items[u32(abil_id)]
			fns: Dyn_Buf(u32)
			buf_init(&fns, u32(ad.methods_len))
			defer buf_destroy(&fns, lc.scratch)
			for m := u32(0); m < u32(ad.methods_len); m += 1 {
				md := s.abil_methods.items[ad.methods_start + m]
				if mfn, ok := find_method_on_type(s, td_id, md.name); ok {
					_, _ = buf_push(&fns, lc.scratch, u32(lc.fn_def_to_core[u32(mfn)]))
				}
			}
			es, _ := core_ir.push_extra(lc.b, buf_slice(&fns))
			id, _ := core_ir.emit_node(
				lc.b, .Dict_Make, lc.cty_poly, core_ir.Core_Node_Data{a = es, b = fns.count},
				{}, {}, .Pure, sp,
			)
			return id
		}
	}
	id, _ := core_ir.emit_node(
		lc.b, .Dict_Make, lc.cty_poly, core_ir.Core_Node_Data{a = 0, b = 0}, {}, {}, .Pure, sp,
	)
	return id
}

@(private = "file")
build_call_dict_caps :: proc(
	lc: ^Lower_Ctx,
	call_node: base.Node_Id,
	fn_id: Fn_Def_Id,
	out_caps: ^Dyn_Buf(base.Core_Id),
	sp: base.Byte_Span,
) {
	s := lc.s
	fd := s.fn_defs.items[u32(fn_id)]
	if fd.abil_params_len == 0 {
		return
	}
	site, found := find_call_dict_site(lc, call_node)
	for i := u32(0); i < u32(fd.abil_params_len); i += 1 {
		req := s.fn_abil_reqs.items[fd.abil_params_start + i]
		dict_c := base.INVALID_CORE
		if found && i < u32(site.inst_len) {
			inst_ty := s.call_inst_types.items[site.inst_start + i]
			dict_c = emit_dict_for_type(lc, inst_ty, req.abil_def, sp)
		} else if dloc, ok := find_active_dict_local(lc, req.gen_idx, req.abil_def); ok {
			dict_c, _ = core_ir.emit_local_get(lc.b, dloc, lc.cty_poly, sp)
		} else {
			dict_c, _ = core_ir.emit_node(
				lc.b, .Dict_Make, lc.cty_poly, core_ir.Core_Node_Data{a = 0, b = 0},
				{}, {}, .Pure, sp,
			)
		}
		_, _ = buf_push(out_caps, lc.scratch, dict_c)
	}
}

lower_call_expr :: proc(lc: ^Lower_Ctx, node: base.Node_Id) -> base.Core_Id {
	s := lc.s
	d := ast.ast_get_data(s.ast_mod, node)
	sp := ast.ast_get_span(s.ast_mod, node)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	if len(items) == 0 {
		return emit_unit(lc, sp)
	}
	callee := base.Node_Id(items[0])
	args := items[1:]
	res := s.node_res[u32(node)]
	res_ty := lower_type(lc, s.node_types[u32(node)])
	switch res.kind {
	case .Fn, .Method_Fn, .Ufcs_Fn:
		return lower_direct_fn_call(lc, node, callee, args, res, res_ty, sp)
	case .Ctor:
		return lower_ctor_call(lc, Ctor_Def_Id(res.id), res, args, res_ty, sp)
	case .Option_Some:
		val := lower_expr(lc, base.Node_Id(args[0])) if len(args) > 0 else emit_unit(lc, sp)
		id, _ := core_ir.emit_node(
			lc.b, .Option_Some, res_ty, core_ir.Core_Node_Data{a = u32(val)}, {}, {}, .Pure, sp,
		)
		return id
	case .Distinct_Ctor:
		return lower_expr(lc, base.Node_Id(args[0])) if len(args) > 0 else emit_unit(lc, sp)
	case .Named_Record_Ctor:
		return lower_named_record_ctor_call(lc, Type_Def_Id(res.id), args, res_ty, sp)
	case .Prelude_Fn:
		return lower_prelude_fn_call(lc, res, args, res_ty, sp)
	case .Prelude_Static:
		return lower_prelude_static_call(lc, node, Prelude_Static_Kind(res.id), args, res_ty, sp)
	case .Prelude_Method:
		return lower_prelude_method_call(
			lc, node, callee, Prelude_Method_Kind(res.id), args, res, res_ty, sp,
		)
	case .Ability_Method:
		return lower_ability_method_call(lc, callee, Abil_Def_Id(res.id), u16(res.aux), args, res_ty, sp)
	case .Effect_Op:
		if (res.flags & NODE_FLAG_HANDLER_METHOD) != 0 {
			return lower_handler_method_call(lc, callee, Eff_Def_Id(res.id), u16(res.aux), args, res_ty, sp)
		}
		return lower_effect_op_call(lc, Eff_Def_Id(res.id), u16(res.aux), args, res_ty, sp)
	case .Handler_Ctor:
		return lower_handler_new_from_def(lc, Hdl_Def_Id(res.id), args, nil, nil, sp)
	case .Local:
		if (res.flags & NODE_FLAG_ESCAPE_CALL) != 0 {
			return lower_escape_exit_call(lc, Local_Sym(res.id), args, sp)
		}
		if (res.flags & NODE_FLAG_RESUME_CALL) != 0 {
			return lower_resume_call(lc, Local_Sym(res.id), args, res_ty, sp)
		}
		return lower_indirect_call(lc, callee, args, res_ty, sp)
	case .None, .Bind, .Option_None, .Record_Field, .Tuple_Field, .Nominal_Field,
		.Import_Module, .Type_Ref:
		return lower_indirect_call(lc, callee, args, res_ty, sp)
	}
	unreachable()
}

@(private = "file")
lower_direct_fn_call :: proc(
	lc: ^Lower_Ctx,
	node: base.Node_Id,
	callee: base.Node_Id,
	args: []u32,
	res: Node_Res,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	fn_id := Fn_Def_Id(res.id)
	cargs: Dyn_Buf(base.Core_Id)
	buf_init(&cargs, u32(len(args)) + 2)
	defer buf_destroy(&cargs, lc.scratch)
	if (res.kind == .Method_Fn || res.kind == .Ufcs_Fn) &&
	   ast.ast_get_kind(s.ast_mod, callee) == .Field_Access {
		recv := base.Node_Id(ast.ast_get_data(s.ast_mod, callee).a)
		_, _ = buf_push(&cargs, lc.scratch, lower_expr(lc, recv))
	}
	for raw in args {
		_, _ = buf_push(&cargs, lc.scratch, lower_expr(lc, base.Node_Id(raw)))
	}
	if (res.flags & NODE_FLAG_OMITTED_REC) != 0 {
		fd := s.fn_defs.items[u32(fn_id)]
		fdesc := get_fn_desc(&s.tp, resolve_type_root(&s.tp, fd.fn_type))
		fps := get_fn_params(&s.tp, fdesc)
		if len(fps) > 0 {
			last_p := resolve_type_root(&s.tp, fps[len(fps) - 1])
			td_id := Type_Def_Id(s.tp.b.items[u32(last_p)])
			def_rec := lower_named_record_with_defaults(lc, td_id, nil, lower_type(lc, last_p), sp)
			_, _ = buf_push(&cargs, lc.scratch, def_rec)
		}
	}
	c_flags: core_ir.Core_Flags
	if (res.flags & NODE_FLAG_TAIL_CALL) != 0 && lc.tail_barrier == 0 {
		c_flags += {.Is_Tail_Call}
	}
	dcaps: Dyn_Buf(base.Core_Id)
	buf_init(&dcaps)
	defer buf_destroy(&dcaps, lc.scratch)
	build_call_dict_caps(lc, node, fn_id, &dcaps, sp)
	build_call_eff_caps(lc, fn_id, &dcaps, sp)
	return emit_call_sema_fn_at(
		lc, node, fn_id, buf_slice(&cargs), res_ty, c_flags, sp, buf_slice(&dcaps),
	)
}

emit_field_default_val :: proc(
	lc: ^Lower_Ctx,
	td: Type_Def,
	cf: Field_Def,
	sp: base.Byte_Span,
) -> base.Core_Id {
	if cf.default_node != base.INVALID_NODE {
		return lower_expr(lc, cf.default_node)
	}
	if cf.has_default {
		s := lc.s
		sym := make_synth_default_sym(s, td.name, cf.name)
		for i := u32(1); i < s.fn_defs.count; i += 1 {
			fd := s.fn_defs.items[i]
			if fd.name == sym && fd.origin_module == td.origin_module {
				ft := lower_type(lc, cf.type_id)
				cid, _ := core_ir.emit_call_direct(
					lc.b, lc.fn_def_to_core[i], nil, nil, ft, {}, {}, .Pure, sp,
				)
				return cid
			}
		}
	}
	if cf.is_opt_auto {
		ft := lower_type(lc, cf.type_id)
		none_id, _ := core_ir.emit_node(lc.b, .Option_None, ft, {}, {}, {}, .Pure, sp)
		return none_id
	}
	return emit_unit(lc, sp)
}

@(private = "file")
lower_ctor_call :: proc(
	lc: ^Lower_Ctx,
	ctor_id: Ctor_Def_Id,
	res: Node_Res,
	args: []u32,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	cd := s.ctor_defs.items[u32(ctor_id)]
	owner_td := s.type_defs.items[u32(cd.owner_type)]
	cargs: Dyn_Buf(base.Core_Id)
	buf_init(&cargs, u32(cd.fields_len))
	defer buf_destroy(&cargs, lc.scratch)
	if (res.flags & NODE_FLAG_CTOR_RECORD_ARG) != 0 && len(args) == 1 {
		rd := ast.ast_get_data(s.ast_mod, base.Node_Id(args[0]))
		items := ast.ast_get_extra_slice(s.ast_mod, rd.a, rd.b)
		for f := u32(0); f < u32(cd.fields_len); f += 1 {
			cf := s.field_defs.items[cd.fields_start + f]
			v := base.INVALID_CORE
			for raw in items {
				it := base.Node_Id(raw)
				if ast.ast_get_kind(s.ast_mod, it) == .Record_Field {
					fd := ast.ast_get_data(s.ast_mod, it)
					if map_ast_str(s, base.Str_Id(fd.a)) == cf.name {
						v = lower_expr(lc, base.Node_Id(fd.b))
						break
					}
				}
			}
			if v == base.INVALID_CORE {
				v = emit_field_default_val(lc, owner_td, cf, sp)
			}
			_, _ = buf_push(&cargs, lc.scratch, v)
		}
		id, _ := core_ir.emit_variant_new(lc.b, u32(cd.tag), buf_slice(&cargs), res_ty, sp)
		return id
	}
	pos_count := u32(0)
	for raw in args {
		if ast.ast_get_kind(s.ast_mod, base.Node_Id(raw)) == .Named_Arg {
			break
		}
		pos_count += 1
	}
	for f := u32(0); f < u32(cd.fields_len); f += 1 {
		cf := s.field_defs.items[cd.fields_start + f]
		if f < pos_count {
			_, _ = buf_push(&cargs, lc.scratch, lower_expr(lc, base.Node_Id(args[f])))
			continue
		}
		v := base.INVALID_CORE
		for raw in args[pos_count:] {
			an := base.Node_Id(raw)
			if ast.ast_get_kind(s.ast_mod, an) == .Named_Arg {
				ad := ast.ast_get_data(s.ast_mod, an)
				if map_ast_str(s, base.Str_Id(ad.a)) == cf.name {
					v = lower_expr(lc, base.Node_Id(ad.b))
					break
				}
			}
		}
		if v == base.INVALID_CORE {
			v = emit_field_default_val(lc, owner_td, cf, sp)
		}
		_, _ = buf_push(&cargs, lc.scratch, v)
	}
	id, _ := core_ir.emit_variant_new(lc.b, u32(cd.tag), buf_slice(&cargs), res_ty, sp)
	return id
}

@(private = "file")
lower_named_record_ctor_call :: proc(
	lc: ^Lower_Ctx,
	td_id: Type_Def_Id,
	args: []u32,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	if len(args) == 1 && ast.ast_get_kind(s.ast_mod, base.Node_Id(args[0])) == .Record_Lit {
		rd := ast.ast_get_data(s.ast_mod, base.Node_Id(args[0]))
		items := ast.ast_get_extra_slice(s.ast_mod, rd.a, rd.b)
		return lower_named_record_with_defaults(lc, td_id, items, res_ty, sp)
	}
	return lower_named_record_with_defaults(lc, td_id, args, res_ty, sp)
}

@(private = "file")
lower_prelude_fn_call :: proc(
	lc: ^Lower_Ctx,
	res: Node_Res,
	args: []u32,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	kind := Prelude_Fn_Kind(res.id)
	switch kind {
	case .Print:
		v := lower_expr(lc, base.Node_Id(args[0])) if len(args) > 0 else emit_unit(lc, sp)
		id, _ := core_ir.emit_node(
			lc.b, .Print_Val, lc.cty_unit, core_ir.Core_Node_Data{a = u32(v)}, {}, {}, .Pure, sp,
		)
		return id
	case .Show:
		if len(args) == 0 {
			cs, _ := core_ir.emit_const_string(lc.b, lc.cty_string, "", sp)
			return cs
		}
		arg := base.Node_Id(args[0])
		return emit_show_for_expr(lc, s.node_types[u32(arg)], lower_expr(lc, arg), sp)
	case .Panic:
		msg := lower_expr(lc, base.Node_Id(args[0])) if len(args) > 0 else base.INVALID_CORE
		id, _ := core_ir.emit_node(
			lc.b, .Defect_Trap, lc.cty_never,
			core_ir.Core_Node_Data{a = u32(core_ir.Defect_Kind.Panic), b = u32(msg)}, {}, {}, .Pure, sp,
		)
		return id
	case .Assert:
		c := lower_expr(lc, base.Node_Id(args[0])) if len(args) > 0 else emit_unit(lc, sp)
		m := lower_expr(lc, base.Node_Id(args[1])) if len(args) > 1 else base.INVALID_CORE
		id, _ := core_ir.emit_node(
			lc.b, .Assert_Cond, lc.cty_unit, core_ir.Core_Node_Data{a = u32(c), b = u32(m)},
			{}, {}, .Pure, sp,
		)
		return id
	case .Assert_Eq:
		a := lower_expr(lc, base.Node_Id(args[0])) if len(args) > 0 else emit_unit(lc, sp)
		b := lower_expr(lc, base.Node_Id(args[1])) if len(args) > 1 else emit_unit(lc, sp)
		ex := [3]u32{u32(a), u32(b), u32(base.INVALID_CORE)}
		es, _ := core_ir.push_extra(lc.b, ex[:])
		id, _ := core_ir.emit_node(
			lc.b, .Assert_Eq, lc.cty_unit, core_ir.Core_Node_Data{a = es}, {}, {}, .Pure, sp,
		)
		return id
	case .Fail:
		p := lower_expr(lc, base.Node_Id(args[0])) if len(args) > 0 else emit_unit(lc, sp)
		et := lc.b.types[u32(p)]
		id, _ := core_ir.emit_perform_fail(lc.b, p, et, lc.cty_never, sp)
		return id
	case .Escape:
		return lower_escape_call_core(lc, res.aux, args, res_ty, sp)
	case .Ref_Eq:
		a := lower_expr(lc, base.Node_Id(args[0])) if len(args) > 0 else emit_unit(lc, sp)
		b := lower_expr(lc, base.Node_Id(args[1])) if len(args) > 1 else emit_unit(lc, sp)
		id, _ := core_ir.emit_binary(lc.b, .Ref_Eq, a, b, lc.cty_bool, sp)
		return id
	case .None, .Test:
		return emit_unit(lc, sp)
	}
	unreachable()
}

@(private = "file")
lower_row_map_unrolled :: proc(
	lc: ^Lower_Ctx,
	inst: Row_Map_Inst,
	args: []u32,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	rec_core := lower_expr(lc, base.Node_Id(args[0]))
	rec_ty := lc.b.types[u32(rec_core)]
	stmts: Dyn_Buf(base.Core_Id)
	buf_init(&stmts, u32(inst.field_len) + 4)
	defer buf_destroy(&stmts, lc.scratch)
	rec_loc := make_temp_local(lc, rec_ty, rec_core, sp, &stmts)
	if !inst.is_fold {
		vals: Dyn_Buf(base.Core_Id)
		buf_init(&vals, u32(inst.field_len))
		defer buf_destroy(&vals, lc.scratch)
		for i := u32(0); i < u32(inst.field_len); i += 1 {
			fi := s.row_field_insts.items[inst.field_base + i]
			rg, _ := core_ir.emit_local_get(lc.b, rec_loc, rec_ty, sp)
			fv, _ := core_ir.emit_record_get(lc.b, rg, fi.label_sym, i, lower_type(lc, fi.in_type), sp)
			mv := apply_row_cb_step(lc, inst.cb_node, fi, base.INVALID_CORE, fv, sp)
			_, _ = buf_push(&vals, lc.scratch, mv)
		}
		rnew, _ := core_ir.emit_record_new(lc.b, buf_slice(&vals), res_ty, sp)
		_, _ = buf_push(&stmts, lc.scratch, rnew)
		seq, _ := core_ir.emit_seq(lc.b, buf_slice(&stmts), res_ty, sp)
		return seq
	}
	init_core := lower_expr(lc, base.Node_Id(args[1]))
	acc_loc := make_temp_local(lc, res_ty, init_core, sp, &stmts)
	for i := u32(0); i < u32(inst.field_len); i += 1 {
		fi := s.row_field_insts.items[inst.field_base + i]
		rg, _ := core_ir.emit_local_get(lc.b, rec_loc, rec_ty, sp)
		fv, _ := core_ir.emit_record_get(lc.b, rg, fi.label_sym, i, lower_type(lc, fi.in_type), sp)
		ag, _ := core_ir.emit_local_get(lc.b, acc_loc, res_ty, sp)
		nv := apply_row_cb_step(lc, inst.cb_node, fi, ag, fv, sp)
		upd, _ := core_ir.emit_local_set(lc.b, acc_loc, nv, lc.cty_unit, sp)
		_, _ = buf_push(&stmts, lc.scratch, upd)
	}
	fin, _ := core_ir.emit_local_get(lc.b, acc_loc, res_ty, sp)
	_, _ = buf_push(&stmts, lc.scratch, fin)
	seq, _ := core_ir.emit_seq(lc.b, buf_slice(&stmts), res_ty, sp)
	return seq
}

@(private = "file")
apply_row_cb_step :: proc(
	lc: ^Lower_Ctx,
	cb_node: base.Node_Id,
	fi: Row_Field_Inst,
	acc_core: base.Core_Id,
	field_core: base.Core_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	ck := ast.ast_get_kind(s.ast_mod, cb_node)
	out_ty := lower_type(lc, fi.out_type)
	if ck == .Ident_Lower && s.node_res[u32(cb_node)].kind == .Prelude_Fn &&
	   Prelude_Fn_Kind(s.node_res[u32(cb_node)].id) == .Show {
		return emit_show_for_expr(lc, fi.in_type, field_core, sp)
	}
	if ck == .Lambda || ck == .Do_Block {
		cd := ast.ast_get_data(s.ast_mod, cb_node)
		items := ast.ast_get_extra_slice(s.ast_mod, cd.a, cd.b)
		if len(items) >= 2 {
			body := base.Node_Id(items[0])
			stmts: Dyn_Buf(base.Core_Id)
			buf_init(&stmts, 4)
			defer buf_destroy(&stmts, lc.scratch)
			if acc_core != base.INVALID_CORE && len(items) >= 3 {
				p0 := base.Node_Id(items[1])
				p1 := base.Node_Id(items[2])
				if s.node_res[u32(p0)].kind == .Local {
					b0 := emit_bind_local_sym(lc, Local_Sym(s.node_res[u32(p0)].id), acc_core, sp)
					_, _ = buf_push(&stmts, lc.scratch, b0)
				}
				if s.node_res[u32(p1)].kind == .Local {
					b1 := emit_bind_local_sym(lc, Local_Sym(s.node_res[u32(p1)].id), field_core, sp)
					_, _ = buf_push(&stmts, lc.scratch, b1)
				}
			} else if s.node_res[u32(base.Node_Id(items[1]))].kind == .Local {
				ls := Local_Sym(s.node_res[u32(base.Node_Id(items[1]))].id)
				_, _ = buf_push(&stmts, lc.scratch, emit_bind_local_sym(lc, ls, field_core, sp))
			}
			bc := lower_block(lc, body)
			_, _ = buf_push(&stmts, lc.scratch, bc)
			seq, _ := core_ir.emit_seq(lc.b, buf_slice(&stmts), lc.b.types[u32(bc)], sp)
			return seq
		}
	}
	cb_core := lower_expr(lc, cb_node)
	cb_sema := resolve_indirect_callee_type(s, cb_node)
	cfl, cabi := fn_type_call_effects(lc, cb_sema)
	icaps: Dyn_Buf(base.Core_Id)
	buf_init(&icaps, 8)
	defer buf_destroy(&icaps, lc.scratch)
	build_indirect_call_eff_caps(lc, cb_sema, &icaps, sp)
	if acc_core != base.INVALID_CORE {
		ca := [2]base.Core_Id{acc_core, field_core}
		id, _ := core_ir.emit_call_indirect(
			lc.b, cb_core, ca[:], buf_slice(&icaps), out_ty, {}, cfl, cabi, sp,
		)
		return id
	}
	ca := [1]base.Core_Id{field_core}
	id, _ := core_ir.emit_call_indirect(
		lc.b, cb_core, ca[:], buf_slice(&icaps), out_ty, {}, cfl, cabi, sp,
	)
	return id
}

@(private = "file")
lower_prelude_static_call :: proc(
	lc: ^Lower_Ctx,
	call_node: base.Node_Id,
	kind: Prelude_Static_Kind,
	args: []u32,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	if kind == .Row_Map || kind == .Row_Fold {
		for inst in buf_slice(&lc.s.row_map_insts) {
			if inst.call_node == call_node {
				return lower_row_map_unrolled(lc, inst, args, res_ty, sp)
			}
		}
		return emit_unit(lc, sp)
	}
	if is_async_static_kind(kind) {
		return lower_async_static_call(lc, call_node, kind, args, res_ty, sp)
	}
	cargs: Dyn_Buf(base.Core_Id)
	buf_init(&cargs, u32(len(args)))
	defer buf_destroy(&cargs, lc.scratch)
	for raw in args {
		_, _ = buf_push(&cargs, lc.scratch, lower_expr(lc, base.Node_Id(raw)))
	}
	as := buf_slice(&cargs)
	switch kind {
	case .Ref_New:
		v := as[0] if len(as) > 0 else emit_unit(lc, sp)
		id, _ := core_ir.emit_node(
			lc.b, .Ref_New, res_ty, core_ir.Core_Node_Data{a = u32(v)}, {}, {}, .Pure, sp,
		)
		return id
	case .Vector_New:
		return emit_vector_op(lc, .New, as, res_ty, sp)
	case .Vector_From_List:
		return emit_vector_op(lc, .From_List, as, res_ty, sp)
	case .Bytes_New:
		return emit_bytes_op(lc, .New, as, res_ty, sp)
	case .String_From_Bytes:
		return emit_string_op(lc, .From_Bytes, as, res_ty, sp)
	case .Map_From_List:
		return emit_map_op(lc, .From_List, as, res_ty, sp)
	case .None, .Row_Map, .Row_Fold, .Float_Pi, .Channel_New, .Channel_Bounded, .Semaphore_New,
		.Async_Scope, .Async_Spawn, .Async_All, .Async_Race, .Async_Timeout, .Async_Retry,
		.Async_Parallel, .Async_Sleep, .Async_Now, .Async_Yield, .Async_Signal, .Async_On_Cancel:
		return emit_unit(lc, sp)
	}
	return emit_unit(lc, sp)
}

@(private = "file")
lower_inlined_field_map :: proc(
	lc: ^Lower_Ctx,
	recv_core: base.Core_Id,
	cb_node: base.Node_Id,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	fname := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, cb_node).a))
	cb_sema := resolve_type_root(&s.tp, s.node_types[u32(cb_node)])
	in_sema, out_sema := base.INVALID_TYPE, base.INVALID_TYPE
	if cb_sema != base.INVALID_TYPE && s.tp.kinds.items[u32(cb_sema)] == .Fn {
		fdesc := get_fn_desc(&s.tp, cb_sema)
		ps := get_fn_params(&s.tp, fdesc)
		if len(ps) > 0 {
			in_sema = ps[0]
		}
		out_sema = fdesc.ret_type
	}
	in_ty := lower_type(lc, in_sema)
	out_ty := lower_type(lc, out_sema)
	elem_loc, _ := core_ir.add_func_local(lc.b, lc.cur_core_fn, core_ir.Core_Local{
		name = make_synth_sym(lc, "__e"), type_id = in_ty,
	})
	stmts: Dyn_Buf(base.Core_Id)
	buf_init(&stmts, 4)
	defer buf_destroy(&stmts, lc.scratch)
	empty_l, _ := core_ir.emit_list_new(lc.b, nil, res_ty, sp)
	acc_loc := make_temp_local(lc, res_ty, empty_l, sp, &stmts)
	eg, _ := core_ir.emit_local_get(lc.b, elem_loc, in_ty, sp)
	slot := find_record_field_slot(s, in_sema, fname)
	step, _ := core_ir.emit_record_get(lc.b, eg, fname, slot, out_ty, sp)
	ag, _ := core_ir.emit_local_get(lc.b, acc_loc, res_ty, sp)
	pushed := emit_list_op(lc, .Push, {ag, step}, res_ty, sp)
	loop_body, _ := core_ir.emit_local_set(lc.b, acc_loc, pushed, lc.cty_unit, sp)
	lp, _ := core_ir.emit_loop_for_each(lc.b, elem_loc, recv_core, loop_body, lc.cty_unit, sp)
	lc.b.flags[u32(lp)] += {.Is_Inlined_Block}
	_, _ = buf_push(&stmts, lc.scratch, lp)
	fin, _ := core_ir.emit_local_get(lc.b, acc_loc, res_ty, sp)
	_, _ = buf_push(&stmts, lc.scratch, fin)
	seq, _ := core_ir.emit_seq(lc.b, buf_slice(&stmts), res_ty, sp)
	return seq
}

@(private = "file")
lower_inlined_list_combinator :: proc(
	lc: ^Lower_Ctx,
	kind: Prelude_Method_Kind,
	recv_core: base.Core_Id,
	args: []u32,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	cb_node := base.Node_Id(args[1] if kind == .List_Fold else args[0])
	if ast.ast_get_kind(s.ast_mod, cb_node) == .Field_Accessor && kind == .List_Map {
		return lower_inlined_field_map(lc, recv_core, cb_node, res_ty, sp)
	}
	cd := ast.ast_get_data(s.ast_mod, cb_node)
	items := ast.ast_get_extra_slice(s.ast_mod, cd.a, cd.b)
	body_node := base.Node_Id(items[0])
	elem_p := base.Node_Id(items[2] if kind == .List_Fold else items[1])
	elem_loc := ensure_local_slot(lc, Local_Sym(s.node_res[u32(elem_p)].id))
	if kind == .List_Each || kind == .Chan_Each {
		body := lower_block(lc, body_node)
		lp, _ := core_ir.emit_loop_for_each(lc.b, elem_loc, recv_core, body, lc.cty_unit, sp)
		lc.b.flags[u32(lp)] += {.Is_Inlined_Block}
		return lp
	}
	stmts: Dyn_Buf(base.Core_Id)
	buf_init(&stmts, 4)
	defer buf_destroy(&stmts, lc.scratch)
	acc_loc: core_ir.Local_Id
	if kind == .List_Fold {
		acc_p := base.Node_Id(items[1])
		acc_lsym := Local_Sym(s.node_res[u32(acc_p)].id)
		acc_loc = ensure_local_slot(lc, acc_lsym)
		init_c := lower_expr(lc, base.Node_Id(args[0]))
		_, _ = buf_push(&stmts, lc.scratch, emit_bind_local_sym(lc, acc_lsym, init_c, sp))
		step := lower_block(lc, body_node)
		upd := emit_write_local_sym(lc, acc_lsym, step, sp)
		lp, _ := core_ir.emit_loop_for_each(lc.b, elem_loc, recv_core, upd, lc.cty_unit, sp)
		lc.b.flags[u32(lp)] += {.Is_Inlined_Block}
		_, _ = buf_push(&stmts, lc.scratch, lp)
		_, _ = buf_push(&stmts, lc.scratch, emit_read_local_sym(lc, acc_lsym, sp))
		seq, _ := core_ir.emit_seq(lc.b, buf_slice(&stmts), res_ty, sp)
		return seq
	}
	empty_l, _ := core_ir.emit_list_new(lc.b, nil, res_ty, sp)
	acc_loc = make_temp_local(lc, res_ty, empty_l, sp, &stmts)
	step := lower_block(lc, body_node)
	loop_body: base.Core_Id
	if kind == .List_Map {
		ag, _ := core_ir.emit_local_get(lc.b, acc_loc, res_ty, sp)
		pushed := emit_list_op(lc, .Push, {ag, step}, res_ty, sp)
		loop_body, _ = core_ir.emit_local_set(lc.b, acc_loc, pushed, lc.cty_unit, sp)
	} else {
		ag, _ := core_ir.emit_local_get(lc.b, acc_loc, res_ty, sp)
		eg, _ := core_ir.emit_local_get(lc.b, elem_loc, lc.b.locals.items[u32(elem_loc)].type_id, sp)
		pushed := emit_list_op(lc, .Push, {ag, eg}, res_ty, sp)
		set_a, _ := core_ir.emit_local_set(lc.b, acc_loc, pushed, lc.cty_unit, sp)
		loop_body, _ = core_ir.emit_if(lc.b, step, set_a, emit_unit(lc, sp), lc.cty_unit, sp)
	}
	lp, _ := core_ir.emit_loop_for_each(lc.b, elem_loc, recv_core, loop_body, lc.cty_unit, sp)
	lc.b.flags[u32(lp)] += {.Is_Inlined_Block}
	_, _ = buf_push(&stmts, lc.scratch, lp)
	fin, _ := core_ir.emit_local_get(lc.b, acc_loc, res_ty, sp)
	_, _ = buf_push(&stmts, lc.scratch, fin)
	seq, _ := core_ir.emit_seq(lc.b, buf_slice(&stmts), res_ty, sp)
	return seq
}

@(private = "file")
lower_prelude_method_call :: proc(
	lc: ^Lower_Ctx,
	call_node: base.Node_Id,
	callee: base.Node_Id,
	kind: Prelude_Method_Kind,
	args: []u32,
	res: Node_Res,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	_ = call_node
	s := lc.s
	recv_node := base.Node_Id(ast.ast_get_data(s.ast_mod, callee).a)
	recv := lower_expr(lc, recv_node)
	if (res.flags & NODE_FLAG_INLINED_BLOCK) != 0 &&
	   (kind == .List_Each || kind == .List_Map || kind == .List_Filter || kind == .List_Fold ||
		   kind == .Chan_Each) {
		return lower_inlined_list_combinator(lc, kind, recv, args, res_ty, sp)
	}
	if is_async_method_kind(kind) {
		return lower_async_method_call(lc, kind, recv, args, res_ty, sp)
	}
	cargs: Dyn_Buf(base.Core_Id)
	buf_init(&cargs, u32(len(args)) + 1)
	defer buf_destroy(&cargs, lc.scratch)
	_, _ = buf_push(&cargs, lc.scratch, recv)
	for raw in args {
		_, _ = buf_push(&cargs, lc.scratch, lower_expr(lc, base.Node_Id(raw)))
	}
	return lower_prelude_method_dispatch(lc, kind, buf_slice(&cargs), res_ty, sp)
}

@(private = "file")
lower_opt_unwrap_or :: proc(
	lc: ^Lower_Ctx,
	recv: base.Core_Id,
	fallback: base.Core_Id,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	stmts: Dyn_Buf(base.Core_Id)
	buf_init(&stmts, 2)
	defer buf_destroy(&stmts, lc.scratch)
	opt_ty := lc.b.types[u32(recv)]
	tmp := make_temp_local(lc, opt_ty, recv, sp, &stmts)
	g0, _ := core_ir.emit_local_get(lc.b, tmp, opt_ty, sp)
	g1, _ := core_ir.emit_local_get(lc.b, tmp, opt_ty, sp)
	chk, _ := core_ir.emit_node(
		lc.b, .Option_Is_Some, lc.cty_bool, core_ir.Core_Node_Data{a = u32(g0)}, {}, {}, .Pure, sp,
	)
	unw, _ := core_ir.emit_node(
		lc.b, .Option_Unwrap, res_ty, core_ir.Core_Node_Data{a = u32(g1)}, {}, {}, .Pure, sp,
	)
	br, _ := core_ir.emit_if(lc.b, chk, unw, fallback, res_ty, sp)
	_, _ = buf_push(&stmts, lc.scratch, br)
	seq, _ := core_ir.emit_seq(lc.b, buf_slice(&stmts), res_ty, sp)
	return seq
}

@(private = "file")
lower_num_abs :: proc(
	lc: ^Lower_Ctx,
	recv: base.Core_Id,
	is_float: bool,
	sp: base.Byte_Span,
) -> base.Core_Id {
	ty := lc.cty_float if is_float else lc.cty_int
	stmts: Dyn_Buf(base.Core_Id)
	buf_init(&stmts, 2)
	defer buf_destroy(&stmts, lc.scratch)
	tmp := make_temp_local(lc, ty, recv, sp, &stmts)
	g0, _ := core_ir.emit_local_get(lc.b, tmp, ty, sp)
	g1, _ := core_ir.emit_local_get(lc.b, tmp, ty, sp)
	g2, _ := core_ir.emit_local_get(lc.b, tmp, ty, sp)
	zero: base.Core_Id
	if is_float {
		zero, _ = core_ir.emit_const_float(lc.b, lc.cty_float, 0.0, sp)
	} else {
		zero, _ = core_ir.emit_const_int(lc.b, lc.cty_int, 0, sp)
	}
	lt_op: core_ir.Core_Bin_Op = .Lt_Float if is_float else .Lt_Int
	neg_op: core_ir.Core_Unary_Op = .Neg_Float if is_float else .Neg_Int
	cond, _ := core_ir.emit_binary(lc.b, lt_op, g0, zero, lc.cty_bool, sp)
	neg, _ := core_ir.emit_unary(lc.b, neg_op, g1, ty, sp)
	else_v := g2
	if is_float {
		z2, _ := core_ir.emit_const_float(lc.b, lc.cty_float, 0.0, sp)
		else_v, _ = core_ir.emit_binary(lc.b, .Add_Float, g2, z2, lc.cty_float, sp)
	}
	br, _ := core_ir.emit_if(lc.b, cond, neg, else_v, ty, sp)
	_, _ = buf_push(&stmts, lc.scratch, br)
	seq, _ := core_ir.emit_seq(lc.b, buf_slice(&stmts), ty, sp)
	return seq
}

@(private = "file")
lower_list_safe_get :: proc(
	lc: ^Lower_Ctx,
	list_c: base.Core_Id,
	idx_c: base.Core_Id,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	list_ty := lc.b.types[u32(list_c)]
	elem_ty := lc.b.types_table.items[u32(res_ty)].elem_type
	stmts: Dyn_Buf(base.Core_Id)
	buf_init(&stmts, 3)
	defer buf_destroy(&stmts, lc.scratch)
	l_loc := make_temp_local(lc, list_ty, list_c, sp, &stmts)
	i_loc := make_temp_local(lc, lc.cty_int, idx_c, sp, &stmts)
	i0, _ := core_ir.emit_local_get(lc.b, i_loc, lc.cty_int, sp)
	z, _ := core_ir.emit_const_int(lc.b, lc.cty_int, 0, sp)
	ge0, _ := core_ir.emit_binary(lc.b, .Gte_Int, i0, z, lc.cty_bool, sp)
	i1, _ := core_ir.emit_local_get(lc.b, i_loc, lc.cty_int, sp)
	l0, _ := core_ir.emit_local_get(lc.b, l_loc, list_ty, sp)
	l_len, _ := core_ir.emit_node(
		lc.b, .List_Len, lc.cty_int, core_ir.Core_Node_Data{a = u32(l0)}, {}, {}, .Pure, sp,
	)
	lt_len, _ := core_ir.emit_binary(lc.b, .Lt_Int, i1, l_len, lc.cty_bool, sp)
	cond, _ := core_ir.emit_binary(lc.b, .And_Bool, ge0, lt_len, lc.cty_bool, sp)
	l1, _ := core_ir.emit_local_get(lc.b, l_loc, list_ty, sp)
	i2, _ := core_ir.emit_local_get(lc.b, i_loc, lc.cty_int, sp)
	elem, _ := core_ir.emit_node(
		lc.b, .List_Get, elem_ty, core_ir.Core_Node_Data{a = u32(l1), b = u32(i2)},
		{.Is_Elided_Check}, {}, .Pure, sp,
	)
	some_v, _ := core_ir.emit_node(
		lc.b, .Option_Some, res_ty, core_ir.Core_Node_Data{a = u32(elem)}, {}, {}, .Pure, sp,
	)
	none_v, _ := core_ir.emit_node(lc.b, .Option_None, res_ty, {}, {}, {}, .Pure, sp)
	br, _ := core_ir.emit_if(lc.b, cond, some_v, none_v, res_ty, sp)
	_, _ = buf_push(&stmts, lc.scratch, br)
	seq, _ := core_ir.emit_seq(lc.b, buf_slice(&stmts), res_ty, sp)
	return seq
}

@(private = "file")
lower_prelude_method_dispatch :: proc(
	lc: ^Lower_Ctx,
	kind: Prelude_Method_Kind,
	as: []base.Core_Id,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	recv := as[0]
	switch kind {
	case .Distinct_Value, .Int_Ms:
		return recv
	case .Int_To_Float:
		id, _ := core_ir.emit_unary(lc.b, .Int_To_Float, recv, lc.cty_float, sp)
		return id
	case .Int_Abs:
		return lower_num_abs(lc, recv, false, sp)
	case .Float_Abs:
		return lower_num_abs(lc, recv, true, sp)
	case .Opt_Unwrap:
		id, _ := core_ir.emit_node(
			lc.b, .Option_Unwrap, res_ty, core_ir.Core_Node_Data{a = u32(recv)}, {}, {}, .Pure, sp,
		)
		return id
	case .Opt_Is_Some:
		id, _ := core_ir.emit_node(
			lc.b, .Option_Is_Some, lc.cty_bool, core_ir.Core_Node_Data{a = u32(recv)}, {}, {}, .Pure, sp,
		)
		return id
	case .Opt_Is_None:
		s_id, _ := core_ir.emit_node(
			lc.b, .Option_Is_Some, lc.cty_bool, core_ir.Core_Node_Data{a = u32(recv)}, {}, {}, .Pure, sp,
		)
		n_id, _ := core_ir.emit_unary(lc.b, .Not_Bool, s_id, lc.cty_bool, sp)
		return n_id
	case .Opt_Unwrap_Or:
		return lower_opt_unwrap_or(lc, recv, as[1], res_ty, sp)
	case .Ref_Get:
		id, _ := core_ir.emit_node(
			lc.b, .Ref_Get, res_ty, core_ir.Core_Node_Data{a = u32(recv)}, {}, {}, .Pure, sp,
		)
		return id
	case .Ref_Set:
		id, _ := core_ir.emit_node(
			lc.b, .Ref_Set, lc.cty_unit, core_ir.Core_Node_Data{a = u32(recv), b = u32(as[1])},
			{}, {}, .Pure, sp,
		)
		return id
	case .None, .List_Len, .List_Get, .List_Set, .List_Slice, .List_Is_Empty, .List_Push,
		.List_Pop, .List_Append, .List_Reverse, .List_Contains, .List_Index_Of, .List_Map,
		.List_Filter, .List_Fold, .List_Each, .List_Any, .List_All, .List_Flat_Map, .List_Sort,
		.List_Zip, .List_Join, .Vec_Len, .Vec_Is_Empty, .Vec_Get, .Vec_Set, .Vec_Push, .Vec_Pop,
		.Vec_Slice, .Vec_To_List, .Map_Len, .Map_Is_Empty, .Map_Get, .Map_Set, .Map_Delete,
		.Map_Contains, .Map_Keys, .Map_Values, .Map_Entries, .Map_Merge, .Str_Len, .Str_Len_Bytes,
		.Str_Len_Chars, .Str_Is_Empty, .Str_Contains, .Str_Starts_With, .Str_Ends_With,
		.Str_Index_Of, .Str_Slice, .Str_Trim, .Str_To_Upper, .Str_To_Lower, .Str_Split,
		.Str_Replace, .Str_To_Int, .Str_To_Float, .Str_To_Bytes, .Bytes_Len, .Bytes_Get,
		.Bytes_Set, .Bytes_Slice, .Bytes_Concat, .Bytes_To_String, .Int_S, .Chan_Send,
		.Chan_Receive, .Chan_Close, .Chan_Each, .Sem_Hold, .Fiber_Join, .Fiber_Cancel,
		.Fiber_Status:
		return lower_prelude_method_dispatch_b(lc, kind, as, res_ty, sp)
	}
	unreachable()
}

@(private = "file")
lower_list_core_method :: proc(
	lc: ^Lower_Ctx,
	kind: Prelude_Method_Kind,
	as: []base.Core_Id,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	if kind == .List_Len {
		id, _ := core_ir.emit_node(
			lc.b, .List_Len, lc.cty_int, core_ir.Core_Node_Data{a = u32(as[0])}, {}, {}, .Pure, sp,
		)
		return id
	}
	if kind == .List_Get {
		return lower_list_safe_get(lc, as[0], as[1], res_ty, sp)
	}
	if kind == .List_Set {
		id, _ := core_ir.emit_list_set(lc.b, as[0], as[1], as[2], res_ty, {}, sp)
		return id
	}
	ex := [3]u32{u32(as[0]), u32(as[1]), u32(as[2])}
	es, _ := core_ir.push_extra(lc.b, ex[:])
	id, _ := core_ir.emit_node(
		lc.b, .List_Slice, res_ty, core_ir.Core_Node_Data{a = es}, {}, {}, .Pure, sp,
	)
	return id
}

@(private = "file")
lower_prelude_method_dispatch_b :: proc(
	lc: ^Lower_Ctx,
	kind: Prelude_Method_Kind,
	as: []base.Core_Id,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	switch kind {
	case .List_Len, .List_Get, .List_Set, .List_Slice:
		return lower_list_core_method(lc, kind, as, res_ty, sp)
	case .List_Is_Empty:
		return emit_list_op(lc, .Is_Empty, as, res_ty, sp)
	case .List_Push:
		return emit_list_op(lc, .Push, as, res_ty, sp)
	case .List_Pop:
		return emit_list_op(lc, .Pop, as, res_ty, sp)
	case .List_Append:
		return emit_list_op(lc, .Append, as, res_ty, sp)
	case .List_Reverse:
		return emit_list_op(lc, .Reverse, as, res_ty, sp)
	case .List_Contains:
		return emit_list_op(lc, .Contains, as, res_ty, sp)
	case .List_Index_Of:
		return emit_list_op(lc, .Index_Of, as, res_ty, sp)
	case .List_Map:
		return emit_list_op(lc, .Map, as, res_ty, sp)
	case .List_Filter:
		return emit_list_op(lc, .Filter, as, res_ty, sp)
	case .List_Fold:
		return emit_list_op(lc, .Fold, as, res_ty, sp)
	case .List_Each:
		return emit_list_op(lc, .Each, as, res_ty, sp)
	case .List_Any:
		return emit_list_op(lc, .Any, as, res_ty, sp)
	case .List_All:
		return emit_list_op(lc, .All, as, res_ty, sp)
	case .List_Flat_Map:
		return emit_list_op(lc, .Flat_Map, as, res_ty, sp)
	case .List_Sort:
		return emit_list_op(lc, .Sort, as, res_ty, sp)
	case .List_Zip:
		return emit_list_op(lc, .Zip, as, res_ty, sp)
	case .List_Join:
		return emit_string_op(lc, .Join, as, res_ty, sp)
	case .None, .Int_Abs, .Int_To_Float, .Int_Ms, .Float_Abs, .Distinct_Value, .Opt_Unwrap,
		.Opt_Is_Some, .Opt_Is_None, .Opt_Unwrap_Or, .Ref_Get, .Ref_Set, .Vec_Len, .Vec_Is_Empty,
		.Vec_Get, .Vec_Set, .Vec_Push, .Vec_Pop, .Vec_Slice, .Vec_To_List, .Map_Len, .Map_Is_Empty,
		.Map_Get, .Map_Set, .Map_Delete, .Map_Contains, .Map_Keys, .Map_Values, .Map_Entries,
		.Map_Merge, .Str_Len, .Str_Len_Bytes, .Str_Len_Chars, .Str_Is_Empty, .Str_Contains,
		.Str_Starts_With, .Str_Ends_With, .Str_Index_Of, .Str_Slice, .Str_Trim, .Str_To_Upper,
		.Str_To_Lower, .Str_Split, .Str_Replace, .Str_To_Int, .Str_To_Float, .Str_To_Bytes,
		.Bytes_Len, .Bytes_Get, .Bytes_Set, .Bytes_Slice, .Bytes_Concat, .Bytes_To_String,
		.Int_S, .Chan_Send, .Chan_Receive, .Chan_Close, .Chan_Each, .Sem_Hold, .Fiber_Join,
		.Fiber_Cancel, .Fiber_Status:
		return lower_prelude_method_dispatch_c(lc, kind, as, res_ty, sp)
	}
	unreachable()
}

@(private = "file")
lower_prelude_method_dispatch_c :: proc(
	lc: ^Lower_Ctx,
	kind: Prelude_Method_Kind,
	as: []base.Core_Id,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	switch kind {
	case .Vec_Len:
		return emit_vector_op(lc, .Len, as, res_ty, sp)
	case .Vec_Is_Empty:
		return emit_vector_op(lc, .Is_Empty, as, res_ty, sp)
	case .Vec_Get:
		return emit_vector_op(lc, .Get, as, res_ty, sp)
	case .Vec_Set:
		return emit_vector_op(lc, .Set, as, res_ty, sp)
	case .Vec_Push:
		return emit_vector_op(lc, .Push, as, res_ty, sp)
	case .Vec_Pop:
		return emit_vector_op(lc, .Pop, as, res_ty, sp)
	case .Vec_Slice:
		return emit_vector_op(lc, .Slice, as, res_ty, sp)
	case .Vec_To_List:
		return emit_vector_op(lc, .To_List, as, res_ty, sp)
	case .Map_Len:
		return emit_map_op(lc, .Len, as, res_ty, sp)
	case .Map_Is_Empty:
		return emit_map_op(lc, .Is_Empty, as, res_ty, sp)
	case .Map_Get:
		id, _ := core_ir.emit_node(
			lc.b, .Map_Get, res_ty, core_ir.Core_Node_Data{a = u32(as[0]), b = u32(as[1])},
			{}, {}, .Pure, sp,
		)
		return id
	case .Map_Set:
		ex := [3]u32{u32(as[0]), u32(as[1]), u32(as[2])}
		es, _ := core_ir.push_extra(lc.b, ex[:])
		id, _ := core_ir.emit_node(
			lc.b, .Map_Set, res_ty, core_ir.Core_Node_Data{a = es}, {}, {}, .Pure, sp,
		)
		return id
	case .Map_Delete:
		return emit_map_op(lc, .Delete, as, res_ty, sp)
	case .Map_Contains:
		return emit_map_op(lc, .Contains, as, res_ty, sp)
	case .Map_Keys:
		return emit_map_op(lc, .Keys, as, res_ty, sp)
	case .Map_Values:
		return emit_map_op(lc, .Values, as, res_ty, sp)
	case .Map_Entries:
		return emit_map_op(lc, .Entries, as, res_ty, sp)
	case .Map_Merge:
		return emit_map_op(lc, .Merge, as, res_ty, sp)
	case .None, .Int_Abs, .Int_To_Float, .Int_Ms, .Float_Abs, .Distinct_Value, .Opt_Unwrap,
		.Opt_Is_Some, .Opt_Is_None, .Opt_Unwrap_Or, .Ref_Get, .Ref_Set, .List_Len,
		.List_Is_Empty, .List_Get, .List_Set, .List_Push, .List_Pop, .List_Append,
		.List_Reverse, .List_Contains, .List_Index_Of, .List_Slice, .List_Map, .List_Filter,
		.List_Fold, .List_Each, .List_Any, .List_All, .List_Flat_Map, .List_Sort, .List_Zip,
		.List_Join, .Str_Len, .Str_Len_Bytes, .Str_Len_Chars, .Str_Is_Empty, .Str_Contains,
		.Str_Starts_With, .Str_Ends_With, .Str_Index_Of, .Str_Slice, .Str_Trim, .Str_To_Upper,
		.Str_To_Lower, .Str_Split, .Str_Replace, .Str_To_Int, .Str_To_Float, .Str_To_Bytes,
		.Bytes_Len, .Bytes_Get, .Bytes_Set, .Bytes_Slice, .Bytes_Concat, .Bytes_To_String,
		.Int_S, .Chan_Send, .Chan_Receive, .Chan_Close, .Chan_Each, .Sem_Hold, .Fiber_Join,
		.Fiber_Cancel, .Fiber_Status:
		return lower_prelude_method_dispatch_d(lc, kind, as, res_ty, sp)
	}
	unreachable()
}

@(private = "file")
lower_prelude_method_dispatch_d :: proc(
	lc: ^Lower_Ctx,
	kind: Prelude_Method_Kind,
	as: []base.Core_Id,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	switch kind {
	case .Str_Len, .Str_Len_Chars:
		return emit_string_op(lc, .Len_Chars, as, res_ty, sp)
	case .Str_Len_Bytes:
		return emit_string_op(lc, .Len_Bytes, as, res_ty, sp)
	case .Str_Is_Empty:
		return emit_string_op(lc, .Is_Empty, as, res_ty, sp)
	case .Str_Contains:
		return emit_string_op(lc, .Contains, as, res_ty, sp)
	case .Str_Starts_With:
		return emit_string_op(lc, .Starts_With, as, res_ty, sp)
	case .Str_Ends_With:
		return emit_string_op(lc, .Ends_With, as, res_ty, sp)
	case .Str_Index_Of:
		return emit_string_op(lc, .Index_Of, as, res_ty, sp)
	case .Str_Slice:
		return emit_string_op(lc, .Slice, as, res_ty, sp)
	case .Str_Trim:
		return emit_string_op(lc, .Trim, as, res_ty, sp)
	case .Str_To_Upper:
		return emit_string_op(lc, .To_Upper, as, res_ty, sp)
	case .Str_To_Lower:
		return emit_string_op(lc, .To_Lower, as, res_ty, sp)
	case .Str_Split:
		return emit_string_op(lc, .Split, as, res_ty, sp)
	case .Str_Replace:
		return emit_string_op(lc, .Replace, as, res_ty, sp)
	case .Str_To_Int:
		return emit_string_op(lc, .To_Int, as, res_ty, sp)
	case .Str_To_Float:
		return emit_string_op(lc, .To_Float, as, res_ty, sp)
	case .Str_To_Bytes:
		return emit_string_op(lc, .To_Bytes, as, res_ty, sp)
	case .Bytes_Len:
		return emit_bytes_op(lc, .Len, as, res_ty, sp)
	case .Bytes_Get:
		return emit_bytes_op(lc, .Get, as, res_ty, sp)
	case .Bytes_Set:
		return emit_bytes_op(lc, .Set, as, res_ty, sp)
	case .Bytes_Slice:
		return emit_bytes_op(lc, .Slice, as, res_ty, sp)
	case .Bytes_Concat:
		return emit_bytes_op(lc, .Concat, as, res_ty, sp)
	case .Bytes_To_String:
		return emit_bytes_op(lc, .To_String, as, res_ty, sp)
	case .None, .Int_Abs, .Int_To_Float, .Int_Ms, .Float_Abs, .Distinct_Value, .Opt_Unwrap,
		.Opt_Is_Some, .Opt_Is_None, .Opt_Unwrap_Or, .Ref_Get, .Ref_Set, .List_Len,
		.List_Is_Empty, .List_Get, .List_Set, .List_Push, .List_Pop, .List_Append,
		.List_Reverse, .List_Contains, .List_Index_Of, .List_Slice, .List_Map, .List_Filter,
		.List_Fold, .List_Each, .List_Any, .List_All, .List_Flat_Map, .List_Sort, .List_Zip,
		.List_Join, .Vec_Len, .Vec_Is_Empty, .Vec_Get, .Vec_Set, .Vec_Push, .Vec_Pop, .Vec_Slice,
		.Vec_To_List, .Map_Len, .Map_Is_Empty, .Map_Get, .Map_Set, .Map_Delete, .Map_Contains,
		.Map_Keys, .Map_Values, .Map_Entries, .Map_Merge, .Int_S, .Chan_Send, .Chan_Receive,
		.Chan_Close, .Chan_Each, .Sem_Hold, .Fiber_Join, .Fiber_Cancel, .Fiber_Status:
		return emit_unit(lc, sp)
	}
	unreachable()
}

@(private = "file")
lower_ability_method_call :: proc(
	lc: ^Lower_Ctx,
	callee: base.Node_Id,
	abil_id: Abil_Def_Id,
	m_idx: u16,
	args: []u32,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	recv_node := base.Node_Id(ast.ast_get_data(s.ast_mod, callee).a)
	recv_sema := resolve_type_root(&s.tp, s.node_types[u32(recv_node)])
	recv_core := lower_expr(lc, recv_node)
	cargs: Dyn_Buf(base.Core_Id)
	buf_init(&cargs, u32(len(args)) + 1)
	defer buf_destroy(&cargs, lc.scratch)
	_, _ = buf_push(&cargs, lc.scratch, recv_core)
	for raw in args {
		_, _ = buf_push(&cargs, lc.scratch, lower_expr(lc, base.Node_Id(raw)))
	}
	ad := s.abil_defs.items[u32(abil_id)]
	md := s.abil_methods.items[ad.methods_start + u32(m_idx)]
	if recv_sema != base.INVALID_TYPE {
		rk := s.tp.kinds.items[u32(recv_sema)]
		if rk == .Variant || rk == .Distinct || (rk == .Record && s.tp.b.items[u32(recv_sema)] != 0) {
			raw_td := s.tp.b.items[u32(recv_sema)] if rk == .Record else s.tp.a.items[u32(recv_sema)]
			if mfn, ok := find_method_on_type(s, Type_Def_Id(raw_td), md.name); ok {
				return emit_call_sema_fn(lc, mfn, buf_slice(&cargs), res_ty, {}, sp)
			}
		}
	}
	if abil_id == ABIL_SHOW {
		return emit_show_for_expr(lc, recv_sema, recv_core, sp)
	}
	dict_c := emit_dict_for_type(lc, recv_sema, abil_id, sp)
	ex: Dyn_Buf(u32)
	buf_init(&ex, cargs.count + 2)
	defer buf_destroy(&ex, lc.scratch)
	_, _ = buf_push(&ex, lc.scratch, u32(dict_c))
	_, _ = buf_push(&ex, lc.scratch, cargs.count)
	for a in buf_slice(&cargs) {
		_, _ = buf_push(&ex, lc.scratch, u32(a))
	}
	es, _ := core_ir.push_extra(lc.b, buf_slice(&ex))
	id, _ := core_ir.emit_node(
		lc.b, .Dict_Call, res_ty, core_ir.Core_Node_Data{a = es, b = u32(m_idx)}, {}, {}, .Pure, sp,
	)
	return id
}

fn_type_call_effects :: proc(
	lc: ^Lower_Ctx,
	raw_ty: base.Type_Id,
) -> (core_ir.Effect_Flags, core_ir.Abi_Mode) {
	s := lc.s
	fl: core_ir.Effect_Flags = {}
	if raw_ty == base.INVALID_TYPE {
		return fl, .Pure
	}
	rt := resolve_type_root(&s.tp, raw_ty)
	if rt == base.INVALID_TYPE || s.tp.kinds.items[u32(rt)] != .Fn {
		return fl, .Pure
	}
	fdesc := get_fn_desc(&s.tp, rt)
	es: Dyn_Buf(Row_Entry)
	buf_init(&es, u32(MAX_ROW_LEN))
	defer buf_destroy(&es, lc.scratch)
	_, _, _ = flatten_row(&s.uc, fdesc.effect_row, &es)
	for e in buf_slice(&es) {
		if eid, ok := eff_def_from_row_entry(s, e); ok {
			if eid == s.eff_async_id {
				fl += {.Async}
			} else if lc.eff_is_multi[u32(eid)] {
				fl += {.Multi_Shot}
			} else if lc.eff_is_control[u32(eid)] {
				fl += {.One_Shot}
			} else if eid != s.eff_fail_id {
				fl += {.Service}
			}
		}
	}
	if lc.cur_spec_async && row_has_poly_tail(s, fdesc.effect_row) {
		fl += {.Async}
	}
	if row_has_fail_flag(s, fdesc.error_row) ||
	   (lc.cur_spec_fail && row_has_poly_tail(s, fdesc.error_row)) {
		fl += {.Fail}
	}
	return fl, core_ir.compute_abi_mode(fl)
}

@(private = "file")
resolve_indirect_callee_type :: proc(s: ^Sema, callee: base.Node_Id) -> base.Type_Id {
	if ty := s.node_types[u32(callee)]; ty != base.INVALID_TYPE {
		return ty
	}
	if ast.ast_get_kind(s.ast_mod, callee) == .Field_Access {
		fd := ast.ast_get_data(s.ast_mod, callee)
		obj_ty := resolve_type_root(&s.tp, s.node_types[fd.a])
		m_sym := map_ast_str(s, base.Str_Id(fd.b))
		if _, fty, fok := resolve_callable_field(s, obj_ty, m_sym); fok {
			return fty
		}
	}
	return base.INVALID_TYPE
}

@(private = "file")
build_indirect_call_eff_caps :: proc(
	lc: ^Lower_Ctx,
	callee_sema_ty: base.Type_Id,
	out_caps: ^Dyn_Buf(base.Core_Id),
	sp: base.Byte_Span,
) {
	s := lc.s
	if callee_sema_ty == base.INVALID_TYPE {
		return
	}
	rt := resolve_type_root(&s.tp, callee_sema_ty)
	if rt == base.INVALID_TYPE || s.tp.kinds.items[u32(rt)] != .Fn {
		return
	}
	fdesc := get_fn_desc(&s.tp, rt)
	effs: Dyn_Buf(Eff_Def_Id)
	buf_init(&effs, 16)
	defer buf_destroy(&effs, lc.scratch)
	collect_sorted_row_cap_effs(s, fdesc.effect_row, &effs)
	for eid in buf_slice(&effs) {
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
lower_indirect_call :: proc(
	lc: ^Lower_Ctx,
	callee: base.Node_Id,
	args: []u32,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	cc := lower_expr(lc, callee)
	cargs: Dyn_Buf(base.Core_Id)
	buf_init(&cargs, u32(len(args)))
	defer buf_destroy(&cargs, lc.scratch)
	for raw in args {
		_, _ = buf_push(&cargs, lc.scratch, lower_expr(lc, base.Node_Id(raw)))
	}
	callee_ty := resolve_indirect_callee_type(lc.s, callee)
	cfl, cabi := fn_type_call_effects(lc, callee_ty)
	icaps: Dyn_Buf(base.Core_Id)
	buf_init(&icaps, 8)
	defer buf_destroy(&icaps, lc.scratch)
	build_indirect_call_eff_caps(lc, callee_ty, &icaps, sp)
	id, _ := core_ir.emit_call_indirect(
		lc.b, cc, buf_slice(&cargs), buf_slice(&icaps), res_ty, {}, cfl, cabi, sp,
	)
	return id
}

emit_closure_new_node :: proc(
	lc: ^Lower_Ctx,
	cfn: base.Func_Id,
	esc: core_ir.Escape_Mode,
	cap_exprs: []base.Core_Id,
	fn_core_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	ex: Dyn_Buf(u32)
	buf_init(&ex, u32(len(cap_exprs)) + 2)
	defer buf_destroy(&ex, lc.scratch)
	_, _ = buf_push(&ex, lc.scratch, u32(esc))
	_, _ = buf_push(&ex, lc.scratch, u32(len(cap_exprs)))
	for c in cap_exprs {
		_, _ = buf_push(&ex, lc.scratch, u32(c))
	}
	es, _ := core_ir.push_extra(lc.b, buf_slice(&ex))
	id, _ := core_ir.emit_node(
		lc.b, .Closure_New, fn_core_ty, core_ir.Core_Node_Data{a = es, b = u32(cfn)}, {}, {}, .Pure, sp,
	)
	return id
}

capture_active_dicts_pub :: proc(
	lc: ^Lower_Ctx,
	cap_exprs: ^Dyn_Buf(base.Core_Id),
	sp: base.Byte_Span,
) -> (u32, u16) {
	dicts_start := lc.pending_dicts.count
	for dp in buf_slice(&lc.cur_dict_params) {
		g, _ := core_ir.emit_local_get(lc.b, dp.local_id, lc.cty_poly, sp)
		_, _ = buf_push(cap_exprs, lc.scratch, g)
		_, _ = buf_push(&lc.pending_dicts, lc.scratch, Fn_Abil_Req{
			gen_idx = dp.gen_idx, abil_def = dp.abil_def,
		})
	}
	return dicts_start, u16(lc.pending_dicts.count - dicts_start)
}

restore_pending_dicts_pub :: proc(lc: ^Lower_Ctx, pc: Pending_Closure) {
	for i := u32(0); i < u32(pc.dicts_len); i += 1 {
		req := lc.pending_dicts.items[pc.dicts_start + i]
		dloc, _ := core_ir.add_func_cap_param(lc.b, pc.core_fn, core_ir.Core_Local{
			name = make_synth_sym(lc, "__dict_"), type_id = lc.cty_poly, ownership = .Lent,
		})
		_, _ = buf_push(&lc.cur_dict_params, lc.scratch, Active_Dict_Param{
			gen_idx = req.gen_idx, abil_def = req.abil_def, local_id = dloc,
		})
	}
}

@(private = "file")
push_unique_eff_id :: proc(buf: ^Dyn_Buf(Eff_Def_Id), alloc: mem.Allocator, eid: Eff_Def_Id) {
	for prev in buf_slice(buf) {
		if prev == eid {
			return
		}
	}
	_, _ = buf_push(buf, alloc, eid)
}

@(private = "file")
eff_id_in_slice :: proc(sl: []Eff_Def_Id, eid: Eff_Def_Id) -> bool {
	for x in sl {
		if x == eid {
			return true
		}
	}
	return false
}

@(private = "file")
collect_closure_eff_and_latent_caps :: proc(
	lc: ^Lower_Ctx,
	node: base.Node_Id,
	cap_exprs: ^Dyn_Buf(base.Core_Id),
	cfl: ^core_ir.Effect_Flags,
	sp: base.Byte_Span,
) -> (u32, u16, u32, u16) {
	s := lc.s
	lat: Dyn_Buf(Eff_Def_Id)
	buf_init(&lat, 16)
	defer buf_destroy(&lat, lc.scratch)
	for le in buf_slice(&s.closure_latent_effs) {
		if le.closure_node == node {
			push_unique_eff_id(&lat, lc.scratch, le.eff_def)
		}
	}
	eff_start := lc.pending_eff_caps.count
	for u in buf_slice(&s.closure_eff_uses) {
		if u.closure_node != node {
			continue
		}
		if u.eff_def == s.eff_async_id {
			cfl^ += {.Async}
		} else if lc.eff_is_multi[u32(u.eff_def)] {
			cfl^ += {.Multi_Shot}
		} else if lc.eff_is_control[u32(u.eff_def)] {
			cfl^ += {.One_Shot}
		}
		if eff_id_in_slice(buf_slice(&lat), u.eff_def) {
			continue
		}
		if cloc, _, ok := find_active_cap(lc, u.eff_def); ok {
			g, _ := core_ir.emit_local_get(lc.b, cloc, lc.b.locals.items[u32(cloc)].type_id, sp)
			_, _ = buf_push(cap_exprs, lc.scratch, g)
			_, _ = buf_push(&lc.pending_eff_caps, lc.scratch, u.eff_def)
		} else if is_cap_passing_eff(s, u.eff_def) {
			push_unique_eff_id(&lat, lc.scratch, u.eff_def)
		}
	}
	sort_eff_def_ids_canonical(s, buf_slice(&lat))
	lat_start := lc.pending_latent_effs.count
	for eid in buf_slice(&lat) {
		if lc.eff_is_multi[u32(eid)] {
			cfl^ += {.Multi_Shot}
		} else if lc.eff_is_control[u32(eid)] {
			cfl^ += {.One_Shot}
		}
		_, _ = buf_push(&lc.pending_latent_effs, lc.scratch, eid)
	}
	eff_len := u16(lc.pending_eff_caps.count - eff_start)
	lat_len := u16(lc.pending_latent_effs.count - lat_start)
	return eff_start, eff_len, lat_start, lat_len
}

lower_closure_expr :: proc(lc: ^Lower_Ctx, node: base.Node_Id) -> base.Core_Id {
	return lower_closure_expr_ex(lc, node, false)
}

lower_closure_expr_ex :: proc(
	lc: ^Lower_Ctx,
	node: base.Node_Id,
	force_async: bool,
) -> base.Core_Id {
	s := lc.s
	sp := ast.ast_get_span(s.ast_mod, node)
	fn_sema_ty := resolve_type_root(&s.tp, s.node_types[u32(node)])
	fn_core_ty := lower_type(lc, fn_sema_ty)
	ret_ty := lc.cty_unit
	if fn_sema_ty != base.INVALID_TYPE && s.tp.kinds.items[u32(fn_sema_ty)] == .Fn {
		ret_ty = lower_type(lc, get_fn_desc(&s.tp, fn_sema_ty).ret_type)
	}
	cfl, _ := fn_type_call_effects(lc, fn_sema_ty)
	if force_async {
		cfl += {.Async}
	}
	caps_start := lc.pending_caps.count
	cap_exprs: Dyn_Buf(base.Core_Id)
	buf_init(&cap_exprs)
	defer buf_destroy(&cap_exprs, lc.scratch)
	for cap in buf_slice(&s.captures) {
		if cap.closure_node != node {
			continue
		}
		if s.locals.items[u32(cap.local_sym)].is_escape_exit {
			cfl += {.Abortive}
		}
		cloc := ensure_local_slot(lc, cap.local_sym)
		g, _ := core_ir.emit_local_get(lc.b, cloc, lc.b.locals.items[u32(cloc)].type_id, sp)
		_, _ = buf_push(&cap_exprs, lc.scratch, g)
		_, _ = buf_push(&lc.pending_caps, lc.scratch, cap.local_sym)
	}
	local_caps_len := u16(cap_exprs.count)
	dicts_start, dicts_len := capture_active_dicts_pub(lc, &cap_exprs, sp)
	eff_start, eff_len, lat_start, lat_len := collect_closure_eff_and_latent_caps(
		lc, node, &cap_exprs, &cfl, sp,
	)
	cabi := core_ir.compute_abi_mode(cfl)
	cfn, _ := core_ir.reserve_func(lc.b, make_synth_sym(lc, "__clos_"), ret_ty, cfl, cabi, {}, sp)
	_, _ = buf_push(&lc.pending, lc.scratch, Pending_Closure{
		kind = .Ast_Closure, core_fn = cfn, ast_node = node, fn_type = fn_sema_ty,
		caps_start = caps_start, caps_len = local_caps_len,
		dicts_start = dicts_start, dicts_len = dicts_len,
		eff_caps_start = eff_start, eff_caps_len = eff_len,
		latent_effs_start = lat_start, latent_effs_len = lat_len,
	})
	esc := core_ir.Escape_Mode.First_Class
	if s.node_esc[u32(node)] != INVALID_ESC_NODE {
		esc = s.esc_modes.items[u32(s.node_esc[u32(node)])]
	}
	return emit_closure_new_node(lc, cfn, esc, buf_slice(&cap_exprs), fn_core_ty, sp)
}

lower_field_accessor_expr :: proc(lc: ^Lower_Ctx, node: base.Node_Id) -> base.Core_Id {
	s := lc.s
	sp := ast.ast_get_span(s.ast_mod, node)
	fname := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, node).a))
	fn_sema_ty := resolve_type_root(&s.tp, s.node_types[u32(node)])
	fn_core_ty := lower_type(lc, fn_sema_ty)
	ret_ty := lc.cty_poly
	if fn_sema_ty != base.INVALID_TYPE && s.tp.kinds.items[u32(fn_sema_ty)] == .Fn {
		ret_ty = lower_type(lc, get_fn_desc(&s.tp, fn_sema_ty).ret_type)
	}
	cfn, _ := core_ir.reserve_func(lc.b, make_synth_sym(lc, "__acc_"), ret_ty, {}, .Pure, {}, sp)
	_, _ = buf_push(&lc.pending, lc.scratch, Pending_Closure{
		kind = .Field_Accessor, core_fn = cfn, ast_node = node, fn_type = fn_sema_ty, aux_sym = fname,
	})
	return emit_closure_new_node(lc, cfn, .First_Class, nil, fn_core_ty, sp)
}

lower_bound_method_ref :: proc(
	lc: ^Lower_Ctx,
	obj: base.Node_Id,
	res: Node_Res,
	fn_sema_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	obj_core := lower_expr(lc, obj)
	rft := resolve_type_root(&s.tp, fn_sema_ty)
	fn_core_ty := lower_type(lc, rft)
	ret_ty := lc.cty_poly
	if rft != base.INVALID_TYPE && s.tp.kinds.items[u32(rft)] == .Fn {
		ret_ty = lower_type(lc, get_fn_desc(&s.tp, rft).ret_type)
	}
	cfn, _ := core_ir.reserve_func(lc.b, make_synth_sym(lc, "__bm_"), ret_ty, {}, .Pure, {}, sp)
	_, _ = buf_push(&lc.pending, lc.scratch, Pending_Closure{
		kind = .Bound_Method, core_fn = cfn, fn_type = rft, recv_type = s.node_types[u32(obj)],
		aux_id = res.id,
	})
	caps := [1]base.Core_Id{obj_core}
	return emit_closure_new_node(lc, cfn, .First_Class, caps[:], fn_core_ty, sp)
}

enqueue_prelude_fn_ref :: proc(
	lc: ^Lower_Ctx,
	kind: Prelude_Fn_Kind,
	fn_sema_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	rft := resolve_type_root(&s.tp, fn_sema_ty)
	fn_core_ty := lower_type(lc, rft)
	ret_ty := lc.cty_string if kind == .Show else lc.cty_unit
	cfn, _ := core_ir.reserve_func(lc.b, make_synth_sym(lc, "__pf_"), ret_ty, {}, .Pure, {}, sp)
	_, _ = buf_push(&lc.pending, lc.scratch, Pending_Closure{
		kind = .Prelude_Fn_Ref, core_fn = cfn, fn_type = rft, aux_id = u32(kind),
	})
	return emit_closure_new_node(lc, cfn, .First_Class, nil, fn_core_ty, sp)
}

@(private = "file")
find_use_cb_type :: proc(s: ^Sema, use_node: base.Node_Id) -> base.Type_Id {
	for entry in buf_slice(&s.use_cb_types) {
		if entry.use_node == use_node {
			return entry.cb_ty
		}
	}
	return base.INVALID_TYPE
}

@(private = "file")
unwrap_use_arg :: proc(s: ^Sema, raw: u32) -> base.Node_Id {
	n := base.Node_Id(raw)
	if ast.ast_get_kind(s.ast_mod, n) == .Named_Arg {
		return base.Node_Id(ast.ast_get_data(s.ast_mod, n).b)
	}
	return n
}

@(private = "file")
emit_use_async_static :: proc(
	lc: ^Lower_Ctx,
	psk: Prelude_Static_Kind,
	args: []u32,
	clos: base.Core_Id,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	switch psk {
	case .Async_Scope:
		a := [1]base.Core_Id{clos}
		id, _ := core_ir.emit_async_prim(lc.b, .Scope, a[:], res_ty, .Async_Fail, sp)
		return id
	case .Async_Timeout:
		dur := lower_expr(lc, unwrap_use_arg(s, args[0]))
		a := [2]base.Core_Id{dur, clos}
		id, _ := core_ir.emit_async_prim(lc.b, .Timeout, a[:], res_ty, .Async_Fail, sp)
		return id
	case .Async_Retry:
		att := lower_expr(lc, unwrap_use_arg(s, args[0]))
		if len(args) == 2 {
			del := lower_expr(lc, unwrap_use_arg(s, args[1]))
			a := [3]base.Core_Id{att, del, clos}
			id, _ := core_ir.emit_async_prim(lc.b, .Retry, a[:], res_ty, .Async_Fail, sp)
			return id
		}
		a := [2]base.Core_Id{att, clos}
		id, _ := core_ir.emit_async_prim(lc.b, .Retry, a[:], res_ty, .Async_Fail, sp)
		return id
	case .Async_Parallel:
		xs := lower_expr(lc, base.Node_Id(args[0]))
		lim := lower_expr(lc, unwrap_use_arg(s, args[1]))
		a := [3]base.Core_Id{xs, lim, clos}
		id, _ := core_ir.emit_async_prim(lc.b, .Parallel, a[:], res_ty, .Async_Fail, sp)
		return id
	case .None, .Float_Pi, .Ref_New, .Vector_New, .Vector_From_List, .Bytes_New, .Map_From_List,
		.String_From_Bytes, .Row_Map, .Row_Fold, .Channel_New, .Channel_Bounded, .Semaphore_New,
		.Async_Spawn, .Async_All, .Async_Race, .Async_Sleep, .Async_Now, .Async_Yield,
		.Async_Signal, .Async_On_Cancel:
		return emit_unit(lc, sp)
	}
	return emit_unit(lc, sp)
}

@(private = "file")
emit_use_prelude_method :: proc(
	lc: ^Lower_Ctx,
	callee: base.Node_Id,
	pmk: Prelude_Method_Kind,
	args: []u32,
	clos: base.Core_Id,
	cb_sema_ty: base.Type_Id,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	recv_node := base.Node_Id(ast.ast_get_data(s.ast_mod, callee).a)
	recv := lower_expr(lc, recv_node)
	if pmk == .Sem_Hold {
		a := [2]base.Core_Id{recv, clos}
		id, _ := core_ir.emit_async_prim(lc.b, .Sem_Hold, a[:], res_ty, .Async_Fail, sp)
		return id
	}
	if pmk == .Chan_Each {
		elem_ty := lc.cty_poly
		recv_sema := resolve_type_root(&s.tp, s.node_types[u32(recv_node)])
		if recv_sema != base.INVALID_TYPE && s.tp.kinds.items[u32(recv_sema)] == .Channel {
			elem_ty = lower_type(lc, base.Type_Id(s.tp.a.items[u32(recv_sema)]))
		}
		eloc, _ := core_ir.add_func_local(lc.b, lc.cur_core_fn, core_ir.Core_Local{
			name = make_synth_sym(lc, "__ce"), type_id = elem_ty,
		})
		eg, _ := core_ir.emit_local_get(lc.b, eloc, elem_ty, sp)
		cfl, cabi := fn_type_call_effects(lc, cb_sema_ty)
		cfl += {.Async}
		cabi = core_ir.compute_abi_mode(cfl)
		ca := [1]base.Core_Id{eg}
		body, _ := core_ir.emit_call_indirect(lc.b, clos, ca[:], nil, lc.cty_unit, {}, cfl, cabi, sp)
		lp, _ := core_ir.emit_loop_for_each(lc.b, eloc, recv, body, lc.cty_unit, sp)
		return lp
	}
	cargs: Dyn_Buf(base.Core_Id)
	buf_init(&cargs, u32(len(args)) + 2)
	defer buf_destroy(&cargs, lc.scratch)
	_, _ = buf_push(&cargs, lc.scratch, recv)
	for raw in args {
		_, _ = buf_push(&cargs, lc.scratch, lower_expr(lc, base.Node_Id(raw)))
	}
	_, _ = buf_push(&cargs, lc.scratch, clos)
	return lower_prelude_method_dispatch(lc, pmk, buf_slice(&cargs), res_ty, sp)
}

@(private = "file")
emit_use_effect_op_rhs :: proc(
	lc: ^Lower_Ctx,
	callee: base.Node_Id,
	rres: Node_Res,
	cargs: ^Dyn_Buf(base.Core_Id),
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	eff_id := Eff_Def_Id(rres.id)
	op_idx := u16(rres.aux)
	if (rres.flags & NODE_FLAG_HANDLER_METHOD) != 0 {
		obj_node := base.Node_Id(ast.ast_get_data(lc.s.ast_mod, callee).a)
		obj_core := lower_expr(lc, obj_node)
		stmts: Dyn_Buf(base.Core_Id)
		buf_init(&stmts, 4)
		defer buf_destroy(&stmts, lc.scratch)
		hloc := make_temp_local(lc, lc.b.types[u32(obj_core)], obj_core, sp, &stmts)
		perf := emit_handler_method_perform(lc, hloc, eff_id, op_idx, cargs, res_ty, sp)
		_, _ = buf_push(&stmts, lc.scratch, perf)
		seq, _ := core_ir.emit_seq(lc.b, buf_slice(&stmts), res_ty, sp)
		return seq
	}
	return emit_effect_op_perform(lc, eff_id, op_idx, cargs, res_ty, sp)
}

@(private = "file")
emit_use_rhs_call :: proc(
	lc: ^Lower_Ctx,
	rhs_node: base.Node_Id,
	clos: base.Core_Id,
	cb_sema_ty: base.Type_Id,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	callee := rhs_node
	args: []u32 = nil
	if ast.ast_get_kind(s.ast_mod, rhs_node) == .Call {
		cd := ast.ast_get_data(s.ast_mod, rhs_node)
		items := ast.ast_get_extra_slice(s.ast_mod, cd.a, cd.b)
		if len(items) > 0 {
			callee = base.Node_Id(items[0])
			args = items[1:]
		}
	}
	rres := s.node_res[u32(rhs_node)]
	if rres.kind == .Prelude_Static {
		return emit_use_async_static(lc, Prelude_Static_Kind(rres.id), args, clos, res_ty, sp)
	}
	if rres.kind == .Prelude_Method {
		return emit_use_prelude_method(
			lc, callee, Prelude_Method_Kind(rres.id), args, clos, cb_sema_ty, res_ty, sp,
		)
	}
	cargs: Dyn_Buf(base.Core_Id)
	buf_init(&cargs, u32(len(args)) + 2)
	defer buf_destroy(&cargs, lc.scratch)
	if (rres.kind == .Method_Fn || rres.kind == .Ufcs_Fn) &&
	   ast.ast_get_kind(s.ast_mod, callee) == .Field_Access {
		recv := base.Node_Id(ast.ast_get_data(s.ast_mod, callee).a)
		_, _ = buf_push(&cargs, lc.scratch, lower_expr(lc, recv))
	}
	for raw in args {
		_, _ = buf_push(&cargs, lc.scratch, lower_expr(lc, base.Node_Id(raw)))
	}
	_, _ = buf_push(&cargs, lc.scratch, clos)
	if rres.kind == .Effect_Op {
		return emit_use_effect_op_rhs(lc, callee, rres, &cargs, res_ty, sp)
	}
	if rres.kind == .Fn || rres.kind == .Method_Fn || rres.kind == .Ufcs_Fn {
		dcaps: Dyn_Buf(base.Core_Id)
		buf_init(&dcaps)
		defer buf_destroy(&dcaps, lc.scratch)
		build_call_dict_caps(lc, rhs_node, Fn_Def_Id(rres.id), &dcaps, sp)
		build_call_eff_caps(lc, Fn_Def_Id(rres.id), &dcaps, sp)
		return emit_call_sema_fn_at(
			lc, rhs_node, Fn_Def_Id(rres.id), buf_slice(&cargs), res_ty, {}, sp, buf_slice(&dcaps),
		)
	}
	cc := lower_expr(lc, callee)
	callee_ty := resolve_indirect_callee_type(s, callee)
	cfl, cabi := fn_type_call_effects(lc, callee_ty)
	icaps: Dyn_Buf(base.Core_Id)
	buf_init(&icaps, 8)
	defer buf_destroy(&icaps, lc.scratch)
	build_indirect_call_eff_caps(lc, callee_ty, &icaps, sp)
	id, _ := core_ir.emit_call_indirect(
		lc.b, cc, buf_slice(&cargs), buf_slice(&icaps), res_ty, {}, cfl, cabi, sp,
	)
	return id
}

@(private = "file")
compute_use_cont_effects :: proc(
	lc: ^Lower_Ctx,
	use_node: base.Node_Id,
	rhs_node: base.Node_Id,
	cb_sema_ty: base.Type_Id,
) -> (core_ir.Effect_Flags, core_ir.Abi_Mode) {
	s := lc.s
	ufl, _ := fn_type_call_effects(lc, cb_sema_ty)
	rres := s.node_res[u32(rhs_node)]
	if (rres.kind == .Prelude_Static && is_async_static_kind(Prelude_Static_Kind(rres.id))) ||
	   (rres.kind == .Prelude_Method &&
		   (is_async_method_kind(Prelude_Method_Kind(rres.id)) ||
			   Prelude_Method_Kind(rres.id) == .Chan_Each)) ||
	   .Async in lc.cur_fn_eff_flags {
		ufl += {.Async}
	}
	for u in buf_slice(&s.closure_eff_uses) {
		if u.closure_node == use_node {
			if u.eff_def == s.eff_async_id {
				ufl += {.Async}
			} else if lc.eff_is_multi[u32(u.eff_def)] {
				ufl += {.Multi_Shot}
			} else if lc.eff_is_control[u32(u.eff_def)] {
				ufl += {.One_Shot}
			}
		}
	}
	return ufl, core_ir.compute_abi_mode(ufl)
}

@(private = "file")
collect_used_locals_in_stmts :: proc(
	lc: ^Lower_Ctx,
	stmts: []u32,
	used: []bool,
) {
	s := lc.s
	stack, ok := alloc_zero_slice(lc.scratch, base.Node_Id, base.MAX_NESTING_DEPTH * 4)
	if !ok {
		for i := 0; i < len(used); i += 1 {
			used[i] = true
		}
		return
	}
	defer free_typed_slice(lc.scratch, stack)
	sp := u32(0)
	overflow := false
	for raw in stmts {
		if sp < u32(len(stack)) {
			stack[sp] = base.Node_Id(raw)
			sp += 1
		} else {
			overflow = true
			break
		}
	}
	for sp > 0 && !overflow {
		sp -= 1
		cur := stack[sp]
		if cur == base.INVALID_NODE || u32(cur) >= u32(len(s.node_res)) {
			continue
		}
		res := s.node_res[u32(cur)]
		if res.kind == .Local && int(res.id) < len(used) {
			used[res.id] = true
		} else if res.kind == .Prelude_Fn && Prelude_Fn_Kind(res.id) == .Escape {
			if res.aux < s.escape_sites.count {
				el := s.escape_sites.items[res.aux].exit_local
				if int(u32(el)) < len(used) {
					used[u32(el)] = true
				}
			}
		}
		push_ast_children_for_scan(s.ast_mod, cur, stack, &sp, &overflow)
	}
	if overflow {
		for i := 0; i < len(used); i += 1 {
			used[i] = true
		}
	}
}

@(private = "file")
capture_used_use_locals :: proc(
	lc: ^Lower_Ctx,
	rest_start: u32,
	rest_end: u32,
	cap_exprs: ^Dyn_Buf(base.Core_Id),
	sp: base.Byte_Span,
) {
	used_locs, u_ok := alloc_zero_slice(lc.scratch, bool, u32(len(lc.local_map)))
	defer if u_ok { free_typed_slice(lc.scratch, used_locs) }
	if u_ok {
		stmts := ast.ast_get_extra_slice(lc.s.ast_mod, rest_start, rest_end)
		collect_used_locals_in_stmts(lc, stmts, used_locs)
	}
	for i := u32(1); i < u32(len(lc.local_map)); i += 1 {
		if lc.local_map[i] != core_ir.INVALID_LOCAL && (!u_ok || used_locs[i]) {
			cloc := lc.local_map[i]
			lty := lc.b.locals.items[u32(cloc)].type_id
			g, _ := core_ir.emit_local_get(lc.b, cloc, lty, sp)
			_, _ = buf_push(cap_exprs, lc.scratch, g)
			_, _ = buf_push(&lc.pending_caps, lc.scratch, Local_Sym(i))
		}
	}
}

@(private = "file")
collect_use_eff_and_latent_caps :: proc(
	lc: ^Lower_Ctx,
	use_node: base.Node_Id,
	cap_exprs: ^Dyn_Buf(base.Core_Id),
	sp: base.Byte_Span,
) -> (u32, u16, u32, u16) {
	s := lc.s
	lat: Dyn_Buf(Eff_Def_Id)
	buf_init(&lat, 16)
	defer buf_destroy(&lat, lc.scratch)
	for le in buf_slice(&s.closure_latent_effs) {
		if le.closure_node == use_node {
			push_unique_eff_id(&lat, lc.scratch, le.eff_def)
		}
	}
	sort_eff_def_ids_canonical(s, buf_slice(&lat))
	eff_start := lc.pending_eff_caps.count
	for ai := u32(0); ai < lc.active_caps.count; ai += 1 {
		ac := lc.active_caps.items[ai]
		if eff_id_in_slice(buf_slice(&lat), ac.eff_def) {
			continue
		}
		g, _ := core_ir.emit_local_get(lc.b, ac.cap_loc, lc.b.locals.items[u32(ac.cap_loc)].type_id, sp)
		_, _ = buf_push(cap_exprs, lc.scratch, g)
		_, _ = buf_push(&lc.pending_eff_caps, lc.scratch, ac.eff_def)
	}
	lat_start := lc.pending_latent_effs.count
	for eid in buf_slice(&lat) {
		_, _ = buf_push(&lc.pending_latent_effs, lc.scratch, eid)
	}
	eff_len := u16(lc.pending_eff_caps.count - eff_start)
	lat_len := u16(lc.pending_latent_effs.count - lat_start)
	return eff_start, eff_len, lat_start, lat_len
}

lower_use_stmt_rest :: proc(
	lc: ^Lower_Ctx,
	use_node: base.Node_Id,
	rest_start: u32,
	rest_end: u32,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	k := ast.ast_get_kind(s.ast_mod, use_node)
	d := ast.ast_get_data(s.ast_mod, use_node)
	if k == .Use_Handle {
		return lower_handle_plan(
			lc, s.node_res[u32(use_node)].id, base.INVALID_NODE, rest_start, rest_end, true, sp,
		)
	}
	ures := s.node_res[u32(use_node)]
	if ures.kind == .Prelude_Fn && Prelude_Fn_Kind(ures.id) == .Escape {
		return lower_escape_body_core(
			lc, ures.aux, base.INVALID_NODE, rest_start, rest_end, true,
			lower_type(lc, s.node_types[u32(use_node)]), sp,
		)
	}
	rhs_node := base.Node_Id(d.a)
	if k == .Use_Bind {
		items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
		rhs_node = base.Node_Id(items[0])
	}
	res_ty := lower_type(lc, s.node_types[u32(use_node)])
	cb_sema_ty := resolve_type_root(&s.tp, find_use_cb_type(s, use_node))
	cb_core_ty := lower_type(lc, cb_sema_ty) if cb_sema_ty != base.INVALID_TYPE else lc.cty_poly
	cb_ret_ty := res_ty
	if cb_sema_ty != base.INVALID_TYPE && s.tp.kinds.items[u32(cb_sema_ty)] == .Fn {
		cb_ret_ty = lower_type(lc, get_fn_desc(&s.tp, cb_sema_ty).ret_type)
	}
	ufl, uabi := compute_use_cont_effects(lc, use_node, rhs_node, cb_sema_ty)
	cfn, _ := core_ir.reserve_func(lc.b, make_synth_sym(lc, "__use_"), cb_ret_ty, ufl, uabi, {}, sp)
	caps_start := lc.pending_caps.count
	cap_exprs: Dyn_Buf(base.Core_Id)
	buf_init(&cap_exprs)
	defer buf_destroy(&cap_exprs, lc.scratch)
	capture_used_use_locals(lc, rest_start, rest_end, &cap_exprs, sp)
	local_caps_len := u16(cap_exprs.count)
	dicts_start, dicts_len := capture_active_dicts_pub(lc, &cap_exprs, sp)
	eff_start, eff_len, lat_start, lat_len := collect_use_eff_and_latent_caps(
		lc, use_node, &cap_exprs, sp,
	)
	_, _ = buf_push(&lc.pending, lc.scratch, Pending_Closure{
		kind = .Use_Cont, core_fn = cfn, use_node = use_node, stmts_idx = rest_start,
		stmts_end = rest_end, caps_start = caps_start, caps_len = local_caps_len,
		dicts_start = dicts_start, dicts_len = dicts_len,
		eff_caps_start = eff_start, eff_caps_len = eff_len,
		latent_effs_start = lat_start, latent_effs_len = lat_len,
	})
	clos := emit_closure_new_node(lc, cfn, .Second_Class, buf_slice(&cap_exprs), cb_core_ty, sp)
	return emit_use_rhs_call(lc, rhs_node, clos, cb_sema_ty, res_ty, sp)
}

lower_pending_ast_closure :: proc(lc: ^Lower_Ctx, pc: Pending_Closure) {
	s := lc.s
	d := ast.ast_get_data(s.ast_mod, pc.ast_node)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	body_node := base.Node_Id(items[0])
	for raw in items[1:] {
		pn := base.Node_Id(raw)
		lsym := Local_Sym(s.node_res[u32(pn)].id)
		loc := s.locals.items[u32(lsym)]
		cloc, _ := core_ir.add_func_param(lc.b, pc.core_fn, core_ir.Core_Local{
			name = loc.name, type_id = lower_type(lc, loc.type_id), ownership = .Lent,
		})
		lc_set_local(lc, u32(lsym), cloc)
	}
	restore_pending_caps_and_effs(lc, pc)
	body := lower_block(lc, body_node)
	core_ir.set_func_body(lc.b, pc.core_fn, body)
}

lower_pending_field_accessor :: proc(lc: ^Lower_Ctx, pc: Pending_Closure) {
	s := lc.s
	sp := ast.ast_get_span(s.ast_mod, pc.ast_node)
	param_sema := base.INVALID_TYPE
	ret_ty := lc.cty_poly
	if pc.fn_type != base.INVALID_TYPE && s.tp.kinds.items[u32(pc.fn_type)] == .Fn {
		fdesc := get_fn_desc(&s.tp, pc.fn_type)
		ps := get_fn_params(&s.tp, fdesc)
		if len(ps) > 0 {
			param_sema = ps[0]
		}
		ret_ty = lower_type(lc, fdesc.ret_type)
	}
	pty := lower_type(lc, param_sema)
	ploc, _ := core_ir.add_func_param(lc.b, pc.core_fn, core_ir.Core_Local{
		name = make_synth_sym(lc, "__r"), type_id = pty, ownership = .Lent,
	})
	pg, _ := core_ir.emit_local_get(lc.b, ploc, pty, sp)
	slot := find_record_field_slot(s, param_sema, pc.aux_sym)
	rg, _ := core_ir.emit_record_get(lc.b, pg, pc.aux_sym, slot, ret_ty, sp)
	core_ir.set_func_body(lc.b, pc.core_fn, rg)
}

lower_pending_bound_method :: proc(lc: ^Lower_Ctx, pc: Pending_Closure) {
	s := lc.s
	fdesc := get_fn_desc(&s.tp, pc.fn_type)
	ps := get_fn_params(&s.tp, fdesc)
	cargs: Dyn_Buf(base.Core_Id)
	buf_init(&cargs, u32(len(ps)) + 1)
	defer buf_destroy(&cargs, lc.scratch)
	plocs: Dyn_Buf(core_ir.Local_Id)
	buf_init(&plocs, u32(len(ps)))
	defer buf_destroy(&plocs, lc.scratch)
	for p in ps {
		pt := lower_type(lc, p)
		pl, _ := core_ir.add_func_param(lc.b, pc.core_fn, core_ir.Core_Local{
			name = make_synth_sym(lc, "__p"), type_id = pt, ownership = .Lent,
		})
		_, _ = buf_push(&plocs, lc.scratch, pl)
	}
	rty := lower_type(lc, pc.recv_type)
	rloc, _ := core_ir.add_func_cap_param(lc.b, pc.core_fn, core_ir.Core_Local{
		name = make_synth_sym(lc, "__self"), type_id = rty, ownership = .Lent,
	})
	rg, _ := core_ir.emit_local_get(lc.b, rloc, rty, {})
	_, _ = buf_push(&cargs, lc.scratch, rg)
	for pl, i in buf_slice(&plocs) {
		g, _ := core_ir.emit_local_get(lc.b, pl, lower_type(lc, ps[i]), {})
		_, _ = buf_push(&cargs, lc.scratch, g)
	}
	ret_ty := lower_type(lc, fdesc.ret_type)
	call := emit_call_sema_fn(lc, Fn_Def_Id(pc.aux_id), buf_slice(&cargs), ret_ty, {}, {})
	core_ir.set_func_body(lc.b, pc.core_fn, call)
}

lower_pending_prelude_fn_ref :: proc(lc: ^Lower_Ctx, pc: Pending_Closure) {
	s := lc.s
	kind := Prelude_Fn_Kind(pc.aux_id)
	param_sema := base.INVALID_TYPE
	if pc.fn_type != base.INVALID_TYPE && s.tp.kinds.items[u32(pc.fn_type)] == .Fn {
		ps := get_fn_params(&s.tp, get_fn_desc(&s.tp, pc.fn_type))
		if len(ps) > 0 {
			param_sema = ps[0]
		}
	}
	pty := lower_type(lc, param_sema)
	ploc, _ := core_ir.add_func_param(lc.b, pc.core_fn, core_ir.Core_Local{
		name = make_synth_sym(lc, "__x"), type_id = pty, ownership = .Lent,
	})
	pg, _ := core_ir.emit_local_get(lc.b, ploc, pty, {})
	body := emit_unit(lc, {})
	if kind == .Show {
		body = emit_show_for_expr(lc, param_sema, pg, {})
	} else if kind == .Print {
		body, _ = core_ir.emit_node(
			lc.b, .Print_Val, lc.cty_unit, core_ir.Core_Node_Data{a = u32(pg)}, {}, {}, .Pure, {},
		)
	}
	core_ir.set_func_body(lc.b, pc.core_fn, body)
}

lower_test_body_closure :: proc(lc: ^Lower_Ctx, body_node: base.Node_Id) -> base.Core_Id {
	s := lc.s
	if ast.ast_get_kind(s.ast_mod, body_node) == .Do_Block ||
	   ast.ast_get_kind(s.ast_mod, body_node) == .Lambda {
		d := ast.ast_get_data(s.ast_mod, body_node)
		items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
		if len(items) > 0 {
			return lower_block(lc, base.Node_Id(items[0]))
		}
	}
	return lower_block(lc, body_node)
}

lower_pending_top_main :: proc(lc: ^Lower_Ctx, cfn: base.Func_Id) {
	s := lc.s
	stmts: Dyn_Buf(base.Core_Id)
	buf_init(&stmts, s.top_exprs.count + 1)
	defer buf_destroy(&stmts, lc.scratch)
	for expr in buf_slice(&s.top_exprs) {
		_, _ = buf_push(&stmts, lc.scratch, lower_stmt(lc, expr))
	}
	_, _ = buf_push(&stmts, lc.scratch, emit_unit(lc, {}))
	body, _ := core_ir.emit_seq(lc.b, buf_slice(&stmts), lc.cty_unit, {})
	core_ir.set_func_body(lc.b, cfn, body)
}

lower_pending_use_cont :: proc(lc: ^Lower_Ctx, pc: Pending_Closure) {
	s := lc.s
	sp := ast.ast_get_span(s.ast_mod, pc.use_node)
	stmts: Dyn_Buf(base.Core_Id)
	buf_init(&stmts)
	defer buf_destroy(&stmts, lc.scratch)
	p_locs: Dyn_Buf(core_ir.Local_Id)
	buf_init(&p_locs)
	defer buf_destroy(&p_locs, lc.scratch)
	uk := ast.ast_get_kind(s.ast_mod, pc.use_node)
	ud := ast.ast_get_data(s.ast_mod, pc.use_node)
	if uk == .Use_Bind {
		items := ast.ast_get_extra_slice(s.ast_mod, ud.a, ud.b)
		for raw in items[1:] {
			pt := lower_type(lc, s.node_types[u32(base.Node_Id(raw))])
			pl, _ := core_ir.add_func_param(lc.b, pc.core_fn, core_ir.Core_Local{
				name = make_synth_sym(lc, "__u"), type_id = pt, ownership = .Lent,
			})
			_, _ = buf_push(&p_locs, lc.scratch, pl)
		}
	}
	restore_pending_caps_and_effs(lc, pc)
	if uk == .Use_Bind {
		items := ast.ast_get_extra_slice(s.ast_mod, ud.a, ud.b)
		for raw, idx in items[1:] {
			pl := p_locs.items[idx]
			g, _ := core_ir.emit_local_get(lc.b, pl, lc.b.locals.items[u32(pl)].type_id, sp)
			lower_irrefutable_pat_bind(lc, base.Node_Id(raw), g, &stmts)
		}
	}
	rest := lower_stmt_slice(lc, pc.stmts_idx, pc.stmts_end, sp)
	_, _ = buf_push(&stmts, lc.scratch, rest)
	rty := lc.b.types[u32(rest)]
	body, _ := core_ir.emit_seq(lc.b, buf_slice(&stmts), rty, sp)
	core_ir.set_func_body(lc.b, pc.core_fn, body)
}
