package sema

import "exp:ast"
import "exp:base"
import "exp:core_ir"

@(private = "file")
Raw_Handle_Item :: struct {
	kind:          Handle_Bind_Kind,
	eff_def:       Eff_Def_Id,
	hdl_def:       Hdl_Def_Id,
	ast_node:      base.Node_Id,
	shape:         core_ir.Handler_Shape,
	cap_class:     Cap_Class,
	eff_type:      base.Type_Id,
	req_eff_row:   base.Row_Id,
	req_err_row:   base.Row_Id,
	clauses_start: u32,
	clauses_len:   u16,
	orig_idx:      u32,
}

@(private = "file")
Fail_Sub_Entry :: struct {
	td_id: Type_Def_Id,
	mask:  u64,
}

@(private = "file")
is_fail_pat_irrefutable :: proc(s: ^Sema, pat: base.Node_Id) -> bool {
	if pat == base.INVALID_NODE {
		return true
	}
	k := ast.ast_get_kind(s.ast_mod, pat)
	d := ast.ast_get_data(s.ast_mod, pat)
	switch k {
	case .Pat_Wildcard, .Pat_Ident, .Pat_Unit:
		return true
	case .Pat_Or:
		return is_fail_pat_irrefutable(s, base.Node_Id(d.a)) &&
			is_fail_pat_irrefutable(s, base.Node_Id(d.b))
	case .Pat_Ctor:
		items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
		for raw in items[1:] {
			sub := base.Node_Id(raw)
			if ast.ast_get_kind(s.ast_mod, sub) == .Pat_Record_Field {
				sub = base.Node_Id(ast.ast_get_data(s.ast_mod, sub).b)
			}
			sk := ast.ast_get_kind(s.ast_mod, sub)
			if sk != .Pat_Wildcard && sk != .Pat_Ident && sk != .Pat_Unit {
				return false
			}
		}
		return true
	case .Pat_Tuple, .Pat_Record, .Pat_List, .Pat_Lit_Int, .Pat_Lit_Float, .Pat_Lit_Bool,
		.Pat_Lit_String, .Invalid, .Error, .Module, .Import_Decl, .Attr, .Macro_Invoke, .Fn_Decl,
		.Type_Decl, .Effect_Decl, .Handler_Decl, .Binding_Decl, .Field_Decl, .Ctor_Decl, .Fn_Sig,
		.Type_Alias, .Type_Distinct, .Type_Ability, .Type_Record, .Type_Struct, .Type_Variant,
		.Type_Opaque,
		.Lit_Int, .Lit_Float, .Lit_Bool, .Lit_String, .Lit_Unit, .String_Interp, .Format_Part,
		.Ident_Lower,
		.Ident_Upper, .Wildcard, .Field_Accessor, .Unary_Op, .Binary_Op, .Assign, .Bind_Pattern,
		.Field_Access, .Index_Access, .Call, .Named_Arg, .Record_Lit, .Record_Field,
		.Record_Spread, .Tuple_Lit, .List_Lit, .Map_Lit, .Map_Entry, .Range_Expr, .Block,
		.If_Expr, .Match_Expr, .Match_Arm, .For_Expr, .While_Expr, .Loop_Expr, .Break_Stmt,
		.Continue_Stmt, .Return_Stmt, .Defer_Stmt, .Use_Bind, .Use_Expr, .Use_Handle, .Lambda,
		.Do_Block, .Handle_Expr, .Handler_Clause, .Value_Clause, .Path_Expr, .Typed_Expr,
		.Paren_Expr, .Pat_Record_Field, .Pat_List_Rest, .Ty_Named, .Ty_Var, .Ty_Fn, .Ty_Tuple,
		.Ty_Unit, .Ty_Record, .Ty_Record_Field, .Ty_Effect_Row, .Ty_Effect_Entry, .Ty_Fail_Set,
		.Ty_Error_Union, .Ty_Constraint, .Param, .Type_Param:
		return false
	}
	unreachable()
}

@(private = "file")
collect_fail_pat_ctors :: proc(
	s: ^Sema,
	pat: base.Node_Id,
	out_td: ^Type_Def_Id,
	out_mask: ^u64,
	span: base.Byte_Span,
) {
	if pat == base.INVALID_NODE {
		return
	}
	k := ast.ast_get_kind(s.ast_mod, pat)
	d := ast.ast_get_data(s.ast_mod, pat)
	if k == .Pat_Or {
		collect_fail_pat_ctors(s, base.Node_Id(d.a), out_td, out_mask, span)
		collect_fail_pat_ctors(s, base.Node_Id(d.b), out_td, out_mask, span)
		return
	}
	if k != .Pat_Ctor {
		return
	}
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	if len(items) == 0 {
		return
	}
	if cid, ok := resolve_ctor_path(s, base.Node_Id(items[0]), base.INVALID_TYPE, span); ok {
		cd := s.ctor_defs.items[u32(cid)]
		if out_td^ == INVALID_TYPE_DEF {
			out_td^ = cd.owner_type
		}
		if cd.tag < 64 {
			out_mask^ |= (u64(1) << u64(cd.tag))
		}
	}
}

@(private = "file")
add_fail_sub_mask :: proc(s: ^Sema, subs: ^Dyn_Buf(Fail_Sub_Entry), td_id: Type_Def_Id, mask: u64) {
	if td_id == INVALID_TYPE_DEF || mask == 0 {
		return
	}
	for i := u32(0); i < subs.count; i += 1 {
		if subs.items[i].td_id == td_id {
			subs.items[i].mask |= mask
			return
		}
	}
	_, _ = buf_push(subs, s.scratch_alloc, Fail_Sub_Entry{td_id = td_id, mask = mask})
}

@(private = "file")
collect_handle_with_items :: proc(
	s: ^Sema,
	with_nodes: []u32,
	raw_items: ^Dyn_Buf(Raw_Handle_Item),
	inline_eff_cls: ^Dyn_Buf(base.Node_Id),
	fail_cls: ^Dyn_Buf(base.Node_Id),
	val_clause: ^base.Node_Id,
) {
	for raw in with_nodes {
		item := base.Node_Id(raw)
		ik := ast.ast_get_kind(s.ast_mod, item)
		if ik == .Value_Clause {
			val_clause^ = item
			continue
		}
		if ik == .Handler_Clause {
			cd := ast.ast_get_data(s.ast_mod, item)
			cex := ast.ast_get_extra_slice(s.ast_mod, cd.a, cd.b)
			if len(cex) < 5 {
				continue
			}
			esym := map_ast_str(s, base.Str_Id(cex[0]))
			if esym == s.prelude.s_fail_eff {
				_, _ = buf_push(fail_cls, s.scratch_alloc, item)
			} else {
				_, _ = buf_push(inline_eff_cls, s.scratch_alloc, item)
			}
			continue
		}
		collect_handle_expr_item(s, item, raw_items)
	}
	group_inline_eff_clauses(s, buf_slice(inline_eff_cls), raw_items)
}

@(private = "file")
push_raw_hdl_def_item :: proc(
	s: ^Sema,
	kind: Handle_Bind_Kind,
	hdl_id: Hdl_Def_Id,
	ast_node: base.Node_Id,
	hty: base.Type_Id,
	raw_items: ^Dyn_Buf(Raw_Handle_Item),
) {
	hd := s.hdl_defs.items[u32(hdl_id)]
	_, _ = buf_push(raw_items, s.scratch_alloc, Raw_Handle_Item{
		kind        = kind,
		eff_def     = hd.target_eff,
		hdl_def     = hdl_id,
		ast_node    = ast_node,
		shape       = hd.shape,
		cap_class   = hd.cap_class,
		eff_type    = hty,
		req_eff_row = hd.req_eff_row,
		req_err_row = hd.req_err_row,
		orig_idx    = raw_items.count,
	})
}

@(private = "file")
resolve_qualified_hdl_def :: proc(s: ^Sema, node: base.Node_Id) -> (Hdl_Def_Id, bool) {
	if ast.ast_get_kind(s.ast_mod, node) != .Field_Access {
		return INVALID_HDL_DEF, false
	}
	fd := ast.ast_get_data(s.ast_mod, node)
	recv := base.Node_Id(fd.a)
	if ast.ast_get_kind(s.ast_mod, recv) != .Ident_Lower {
		return INVALID_HDL_DEF, false
	}
	msym := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, recv).a))
	hsym := map_ast_str(s, base.Str_Id(fd.b))
	if imp, ok := find_import_by_alias(s, msym); ok {
		return find_imported_hdl(s, imp.module_id, hsym)
	}
	return INVALID_HDL_DEF, false
}

@(private = "file")
collect_handle_expr_item :: proc(
	s: ^Sema,
	item: base.Node_Id,
	raw_items: ^Dyn_Buf(Raw_Handle_Item),
) {
	ik := ast.ast_get_kind(s.ast_mod, item)
	id := ast.ast_get_data(s.ast_mod, item)
	if ik == .Ident_Upper {
		name := map_ast_str(s, base.Str_Id(id.a))
		if hdl_id, ok := find_hdl_def(s, name); ok {
			hty := infer_handler_ref_expr(s, item, hdl_id, true)
			push_raw_hdl_def_item(s, .Hdl_Ref, hdl_id, item, hty, raw_items)
			return
		}
	}
	if ik == .Field_Access {
		if hdl_id, ok := resolve_qualified_hdl_def(s, item); ok {
			hty := infer_handler_ref_expr(s, item, hdl_id, true)
			push_raw_hdl_def_item(s, .Hdl_Ref, hdl_id, item, hty, raw_items)
			return
		}
	}
	if ik == .Call {
		citems := ast.ast_get_extra_slice(s.ast_mod, id.a, id.b)
		if len(citems) > 0 {
			callee := base.Node_Id(citems[0])
			if ast.ast_get_kind(s.ast_mod, callee) == .Ident_Upper {
				cname := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, callee).a))
				if hdl_id, ok := find_hdl_def(s, cname); ok {
					hty := infer_handler_ctor_call(s, item, hdl_id, citems[1:], true)
					push_raw_hdl_def_item(s, .Hdl_Call, hdl_id, item, hty, raw_items)
					return
				}
			}
			if hdl_id, ok := resolve_qualified_hdl_def(s, callee); ok {
				hty := infer_handler_ctor_call(s, item, hdl_id, citems[1:], true)
				push_raw_hdl_def_item(s, .Hdl_Call, hdl_id, item, hty, raw_items)
				return
			}
		}
	}
	hty := resolve_type_root(&s.tp, infer_expr(s, item, base.INVALID_TYPE))
	eff_id := INVALID_EFF_DEF
	if hty != base.INVALID_TYPE && s.tp.kinds.items[u32(hty)] == .Handler {
		eff_id = Eff_Def_Id(s.tp.a.items[u32(hty)])
	} else {
		emit_sema_error(
			s, .E0038_Type_Mismatch, ast.ast_get_span(s.ast_mod, item),
			"expected handler in 'handle ... with'",
		)
	}
	_, _ = buf_push(raw_items, s.scratch_alloc, Raw_Handle_Item{
		kind        = .Hdl_Value,
		eff_def     = eff_id,
		ast_node    = item,
		shape       = .Service,
		cap_class   = .Service,
		eff_type    = hty,
		req_eff_row = ROW_EMPTY_EFF,
		req_err_row = ROW_EMPTY_ERR,
		orig_idx    = raw_items.count,
	})
}

@(private = "file")
collect_inline_clauses_for_eff :: proc(
	s: ^Sema,
	cls: []base.Node_Id,
	esym: base.Str_Id,
	eff_id: Eff_Def_Id,
) -> (u32, u16, core_ir.Handler_Shape, Cap_Class) {
	cl_start := s.inline_clauses.count
	shape: core_ir.Handler_Shape = .Service
	cap_cls: Cap_Class = .Service
	for cn2 in cls {
		cd2 := ast.ast_get_data(s.ast_mod, cn2)
		cf2 := ast.ast_get_flags(s.ast_mod, cn2)
		cex2 := ast.ast_get_extra_slice(s.ast_mod, cd2.a, cd2.b)
		if map_ast_str(s, base.Str_Id(cex2[0])) != esym {
			continue
		}
		op_sym := map_ast_str(s, base.Str_Id(cex2[1]))
		_, op_idx, _ := find_eff_op(s, eff_id, op_sym)
		has_res := .Has_Resume in cf2
		if has_res {
			cap_cls = .Scoped_Control
			rsym := map_ast_str(s, base.Str_Id(cex2[2]))
			_, multi := analyze_resume_usage_in_node(s, base.Node_Id(cex2[3]), rsym, false, 0)
			if multi {
				shape = .Multi_Shot_Control
			} else if shape != .Multi_Shot_Control {
				shape = .One_Shot_Control
			}
		}
		_, _ = buf_push(&s.inline_clauses, s.comp_alloc, Inline_Clause_Plan{
			ast_node   = cn2,
			eff_def    = eff_id,
			op_index   = op_idx,
			has_resume = has_res,
			body_node  = base.Node_Id(cex2[3]),
			guard_node = base.Node_Id(cex2[4]),
		})
	}
	return cl_start, u16(s.inline_clauses.count - cl_start), shape, cap_cls
}

@(private = "file")
group_inline_eff_clauses :: proc(
	s: ^Sema,
	cls: []base.Node_Id,
	raw_items: ^Dyn_Buf(Raw_Handle_Item),
) {
	seen: Dyn_Buf(Eff_Def_Id)
	buf_init(&seen, 16)
	defer buf_destroy(&seen, s.scratch_alloc)
	for cn in cls {
		cd := ast.ast_get_data(s.ast_mod, cn)
		cex := ast.ast_get_extra_slice(s.ast_mod, cd.a, cd.b)
		esym := map_ast_str(s, base.Str_Id(cex[0]))
		eff_id, ok := find_eff_def(s, esym)
		if !ok {
			emit_sema_error(
				s, .E0031_Unresolved_Effect, ast.ast_get_span(s.ast_mod, cn),
				"unresolved effect in inline handler clause",
			)
			continue
		}
		dup := false
		for prev in buf_slice(&seen) {
			if prev == eff_id {
				dup = true
				break
			}
		}
		if dup {
			continue
		}
		_, _ = buf_push(&seen, s.scratch_alloc, eff_id)
		cl_start, cl_len, shape, cap_cls := collect_inline_clauses_for_eff(s, cls, esym, eff_id)
		req_eff, _ := tp_new_row_var(&s.tp, .Effect, s.current_level)
		req_err, _ := tp_new_row_var(&s.tp, .Error, s.current_level)
		ed := s.eff_defs.items[u32(eff_id)]
		targs: Dyn_Buf(base.Type_Id)
		buf_init(&targs, 8)
		defer buf_destroy(&targs, s.scratch_alloc)
		for ti := u16(0); ti < ed.tparams_len; ti += 1 {
			tv, _ := tp_new_var(&s.tp, s.current_level)
			_, _ = buf_push(&targs, s.scratch_alloc, tv)
		}
		hty, _ := tp_new_handler(&s.tp, eff_id, buf_slice(&targs))
		_, _ = buf_push(raw_items, s.scratch_alloc, Raw_Handle_Item{
			kind          = .Inline_Eff,
			eff_def       = eff_id,
			shape         = shape,
			cap_class     = cap_cls,
			eff_type      = hty,
			req_eff_row   = req_eff,
			req_err_row   = req_err,
			clauses_start = cl_start,
			clauses_len   = cl_len,
			orig_idx      = raw_items.count,
		})
	}
}

@(private = "file")
infer_inline_eff_bind_clauses :: proc(
	s: ^Sema,
	item: ^Raw_Handle_Item,
	out_ty: base.Type_Id,
) {
	if item.kind != .Inline_Eff || item.eff_def == INVALID_EFF_DEF {
		return
	}
	ed := s.eff_defs.items[u32(item.eff_def)]
	targs := get_handler_args(&s.tp, item.eff_type)
	for ci := u32(0); ci < u32(item.clauses_len); ci += 1 {
		ic := &s.inline_clauses.items[item.clauses_start + ci]
		cd := ast.ast_get_data(s.ast_mod, ic.ast_node)
		cex := ast.ast_get_extra_slice(s.ast_mod, cd.a, cd.b)
		op := s.eff_ops.items[ed.ops_start + u32(ic.op_index)]
		le_start, le_len := record_closure_latent_effs(s, ic.ast_node, op.effect_row)
		push_scope_frame(s, Scope_Frame{
			is_handler_clause = true,
			closure_node      = ic.ast_node,
			latent_effs_start = le_start,
			latent_effs_len   = le_len,
		})
		for pi := u32(0); pi < u32(op.params_len) && int(5 + pi) < len(cex); pi += 1 {
			pt := s.eff_op_params.items[op.params_start + pi]
			if len(targs) > 0 {
				pt = subst_gen_args(s, pt, targs)
			}
			infer_pattern(s, base.Node_Id(cex[5 + pi]), pt, false)
		}
		op_ret := subst_gen_args(s, op.ret_type, targs) if len(targs) > 0 else op.ret_type
		want_ret := op_ret
		if ic.has_resume {
			rsym := map_ast_str(s, base.Str_Id(cex[2]))
			rp := [1]base.Type_Id{op_ret}
			rty, _ := tp_new_fn(&s.tp, rp[:], out_ty, ROW_EMPTY_EFF, ROW_EMPTY_ERR)
			rloc := declare_local(
				s, rsym, rty, ic.ast_node, ast.ast_get_span(s.ast_mod, ic.ast_node), true,
			)
			if rloc != INVALID_LOCAL {
				s.locals.items[u32(rloc)].is_resume_param = true
				s.locals.items[u32(rloc)].is_scoped_cap = true
			}
			ic.resume_local = rloc
			want_ret = out_ty
		}
		cl_eff, _ := tp_new_row_var(&s.tp, .Effect, s.current_level)
		cl_err, _ := tp_new_row_var(&s.tp, .Error, s.current_level)
		saved_eff, saved_err := s.current_eff_row, s.current_err_row
		s.current_eff_row, s.current_err_row = cl_eff, cl_err
		if ic.guard_node != base.INVALID_NODE {
			gty := infer_expr(s, ic.guard_node, TY_BOOL)
			emit_unify_diag(s, unify_types(&s.uc, gty, TY_BOOL), ast.ast_get_span(s.ast_mod, ic.guard_node))
		}
		bty := infer_block(s, ic.body_node, want_ret)
		sp := ast.ast_get_span(s.ast_mod, ic.ast_node)
		emit_unify_diag(s, unify_types(&s.uc, bty, want_ret), sp)
		s.current_eff_row, s.current_err_row = saved_eff, saved_err
		pop_scope_frame(s, false)
		ctor_set_solve_all(&s.tp)
		ic.body_eff_row = cl_eff
		ic.body_err_row = cl_err
		subtract_op_bidir_rows(
			s, cl_eff, cl_err, op.effect_row, op.error_row, item.req_eff_row, item.req_err_row, sp,
		)
	}
}

@(private = "file")
row_has_any_error :: proc(s: ^Sema, raw_row: base.Row_Id) -> bool {
	if raw_row == base.INVALID_ROW {
		return false
	}
	es: Dyn_Buf(Row_Entry)
	buf_init(&es, u32(MAX_ROW_LEN))
	defer buf_destroy(&es, s.scratch_alloc)
	tail, _, _ := flatten_row(&s.uc, raw_row, &es)
	for e in buf_slice(&es) {
		pt := resolve_type_root(&s.tp, e.payload)
		if pt != base.INVALID_TYPE && s.tp.kinds.items[u32(pt)] == .Fail_Set {
			cs := resolve_ctor_set_root(&s.tp, Ctor_Set_Id(s.tp.b.items[u32(pt)]))
			if s.tp.ctor_sets.items[u32(cs)].lower != 0 || s.tp.ctor_sets.items[u32(cs)].upper != 0 {
				return true
			}
		}
	}
	if tail != base.INVALID_ROW {
		tk := s.tp.row_descs.items[u32(tail)].kind
		if tk == .Rigid || tk == .Gen || (tk == .Var && row_var_referenced_in_params(s, tail)) {
			return true
		}
	}
	return false
}

@(private = "file")
infer_single_fail_clause :: proc(
	s: ^Sema,
	cn: base.Node_Id,
	body_err: base.Row_Id,
	out_ty: base.Type_Id,
	subs: ^Dyn_Buf(Fail_Sub_Entry),
	has_catch_all: ^bool,
	clause_has_fail: ^bool,
) {
	cd := ast.ast_get_data(s.ast_mod, cn)
	cf := ast.ast_get_flags(s.ast_mod, cn)
	cex := ast.ast_get_extra_slice(s.ast_mod, cd.a, cd.b)
	sp := ast.ast_get_span(s.ast_mod, cn)
	if len(cex) < 6 {
		return
	}
	pat, guard, body := base.Node_Id(cex[5]), base.Node_Id(cex[4]), base.Node_Id(cex[3])
	pk := ast.ast_get_kind(s.ast_mod, pat)
	push_scope_frame(s, Scope_Frame{is_handler_clause = true, closure_node = cn})
	err_td, err_ty, tag_mask := INVALID_TYPE_DEF, base.INVALID_TYPE, u64(0)
	catch_all := pk == .Pat_Wildcard || pk == .Pat_Ident
	irrefut := false
	if catch_all {
		if guard == base.INVALID_NODE {
			has_catch_all^ = true; irrefut = true
		}
		err_ty, _ = tp_new_error_union(&s.tp, body_err)
		infer_pattern(s, pat, err_ty, false)
	} else {
		collect_fail_pat_ctors(s, pat, &err_td, &tag_mask, sp)
		err_ty = instantiate_type_def(s, err_td, nil, sp) if err_td != INVALID_TYPE_DEF else TY_UNIT
		if err_td == INVALID_TYPE_DEF {
			err_ty, _ = tp_new_var(&s.tp, s.current_level)
		}
		infer_pattern(s, pat, err_ty, false)
		irrefut = guard == base.INVALID_NODE && is_fail_pat_irrefutable(s, pat)
		if irrefut {
			add_fail_sub_mask(s, subs, err_td, tag_mask)
		}
	}
	res_loc := INVALID_LOCAL
	if .Has_Resume in cf {
		rp := [1]base.Type_Id{TY_NEVER}
		rty, _ := tp_new_fn(&s.tp, rp[:], out_ty, ROW_EMPTY_EFF, ROW_EMPTY_ERR)
		res_loc = declare_local(s, map_ast_str(s, base.Str_Id(cex[2])), rty, cn, sp, true)
		if res_loc != INVALID_LOCAL {
			s.locals.items[u32(res_loc)].is_resume_param = true
			s.locals.items[u32(res_loc)].is_scoped_cap = true
		}
	}
	cl_err, _ := tp_new_row_var(&s.tp, .Error, s.current_level)
	saved_err := s.current_err_row; s.current_err_row = cl_err
	if guard != base.INVALID_NODE {
		gty := infer_expr(s, guard, TY_BOOL)
		emit_unify_diag(s, unify_types(&s.uc, gty, TY_BOOL), ast.ast_get_span(s.ast_mod, guard))
	}
	bty := infer_block(s, body, out_ty)
	emit_unify_diag(s, unify_types(&s.uc, bty, out_ty), sp)
	s.current_err_row = saved_err; pop_scope_frame(s, false)
	if row_has_any_error(s, cl_err) {
		clause_has_fail^ = true; merge_err_row_into(s, s.current_err_row, cl_err, sp)
	}
	_, _ = buf_push(&s.inline_clauses, s.comp_alloc, Inline_Clause_Plan{
		ast_node = cn, eff_def = s.eff_fail_id, has_resume = .Has_Resume in cf,
		resume_local = res_loc, body_node = body, guard_node = guard, fail_err_td = err_td,
		fail_err_ty = resolve_type_root(&s.tp, err_ty), fail_tag_mask = tag_mask,
		fail_catch_all = catch_all, fail_irrefut = irrefut, fail_pat_node = pat,
	})
}

@(private = "file")
infer_inline_fail_clauses :: proc(
	s: ^Sema,
	fail_cls: []base.Node_Id,
	body_err: base.Row_Id,
	out_ty: base.Type_Id,
	subs: ^Dyn_Buf(Fail_Sub_Entry),
) -> (u32, u16, bool, bool) {
	cl_start := s.inline_clauses.count
	has_catch_all := false
	clause_has_fail := false
	for cn in fail_cls {
		infer_single_fail_clause(s, cn, body_err, out_ty, subs, &has_catch_all, &clause_has_fail)
	}
	return cl_start, u16(s.inline_clauses.count - cl_start), has_catch_all, clause_has_fail
}

@(private = "file")
find_provider_for_dep :: proc(
	items: []Raw_Handle_Item,
	consumer_idx: int,
	dep_eff: Eff_Def_Id,
) -> i32 {
	if items[consumer_idx].eff_def == dep_eff {
		for j := consumer_idx + 1; j < len(items); j += 1 {
			if items[j].eff_def == dep_eff {
				return i32(j)
			}
		}
		return -1
	}
	for j := 0; j < len(items); j += 1 {
		if j != consumer_idx && items[j].eff_def == dep_eff {
			return i32(j)
		}
	}
	return -1
}

@(private = "file")
populate_handle_dep_edges :: proc(
	s: ^Sema,
	items: []Raw_Handle_Item,
	dep_mat: []bool,
	indeg: []u32,
) {
	n := len(items)
	for i := 0; i < n; i += 1 {
		for j := i + 1; j < n; j += 1 {
			if items[i].eff_def != INVALID_EFF_DEF && items[i].eff_def == items[j].eff_def {
				if !dep_mat[j * n + i] {
					dep_mat[j * n + i] = true
					indeg[i] += 1
				}
			}
		}
	}
	es: Dyn_Buf(Row_Entry)
	buf_init(&es, u32(MAX_ROW_LEN))
	defer buf_destroy(&es, s.scratch_alloc)
	for i := 0; i < n; i += 1 {
		buf_clear(&es)
		if items[i].req_eff_row != base.INVALID_ROW {
			_, _, _ = flatten_row(&s.uc, items[i].req_eff_row, &es)
		}
		for e in buf_slice(&es) {
			eid, ok := eff_def_from_row_entry(s, e)
			if !ok || eid == s.eff_fail_id || eid == s.eff_async_id {
				continue
			}
			prov := find_provider_for_dep(items, i, eid)
			if prov >= 0 && !dep_mat[int(prov) * n + i] {
				dep_mat[int(prov) * n + i] = true
				indeg[i] += 1
			}
		}
	}
}

@(private = "file")
build_and_sort_handle_deps :: proc(
	s: ^Sema,
	items: []Raw_Handle_Item,
	span: base.Byte_Span,
	sorted_order: ^Dyn_Buf(u32),
	dep_mat: []bool,
) {
	n := len(items)
	if n == 0 {
		return
	}
	indeg, ok0 := alloc_zero_slice(s.scratch_alloc, u32, u32(n))
	queue, ok1 := alloc_zero_slice(s.scratch_alloc, u32, u32(n))
	defer {
		free_typed_slice(s.scratch_alloc, indeg)
		free_typed_slice(s.scratch_alloc, queue)
	}
	if !ok0 || !ok1 {
		return
	}
	populate_handle_dep_edges(s, items, dep_mat, indeg)
	q_head, q_tail: u32 = 0, 0
	for i := n - 1; i >= 0; i -= 1 {
		if indeg[i] == 0 {
			queue[q_tail] = u32(i)
			q_tail += 1
		}
	}
	for q_head < q_tail {
		u := queue[q_head]
		q_head += 1
		_, _ = buf_push(sorted_order, s.scratch_alloc, u)
		for v := n - 1; v >= 0; v -= 1 {
			if dep_mat[int(u) * n + v] {
				indeg[v] -= 1
				if indeg[v] == 0 {
					queue[q_tail] = u32(v)
					q_tail += 1
				}
			}
		}
	}
	if int(sorted_order.count) < n {
		emit_sema_error(
			s, .E0051_Handler_Dependency_Cycle, span,
			"dependency cycle among handlers in 'handle ... with'",
		)
		buf_clear(sorted_order)
		for i := n - 1; i >= 0; i -= 1 {
			_, _ = buf_push(sorted_order, s.scratch_alloc, u32(i))
		}
	}
}

@(private = "file")
record_bind_wires :: proc(
	s: ^Sema,
	items: []Raw_Handle_Item,
	orig_to_pos: []i32,
	oi: u32,
	span: base.Byte_Span,
) -> (u32, u16) {
	it := items[oi]
	wire_start := s.handle_wires.count
	es: Dyn_Buf(Row_Entry)
	buf_init(&es, u32(MAX_ROW_LEN))
	defer buf_destroy(&es, s.scratch_alloc)
	if it.req_eff_row != base.INVALID_ROW {
		_, _, _ = flatten_row(&s.uc, it.req_eff_row, &es)
	}
	for e in buf_slice(&es) {
		eid, ok := eff_def_from_row_entry(s, e)
		if !ok {
			continue
		}
		prov := find_provider_for_dep(items, int(oi), eid)
		if prov >= 0 {
			_, _ = buf_push(&s.handle_wires, s.comp_alloc, Handle_Wire_Dep{
				eff_def = eid, provider_bind_idx = orig_to_pos[prov],
			})
		} else {
			_, _ = buf_push(&s.handle_wires, s.comp_alloc, Handle_Wire_Dep{
				eff_def = eid, provider_bind_idx = -1,
			})
			row_add_effect_entry(s, s.current_eff_row, e.label_sym, e.payload, e.lin, span)
			record_effect_use_in_closures(s, eid, span)
		}
	}
	if it.req_err_row != base.INVALID_ROW {
		merge_err_row_into(s, s.current_err_row, it.req_err_row, span)
	}
	return wire_start, u16(s.handle_wires.count - wire_start)
}

@(private = "file")
commit_sorted_handle_binds :: proc(
	s: ^Sema,
	items: []Raw_Handle_Item,
	sorted_order: []u32,
	fail_cl_start: u32,
	fail_cl_len: u16,
	span: base.Byte_Span,
) -> (u32, u16, core_ir.Handler_Shape) {
	n := len(items)
	orig_to_pos, _ := alloc_zero_slice(s.scratch_alloc, i32, u32(max(1, n)))
	defer free_typed_slice(s.scratch_alloc, orig_to_pos)
	for oi_u32, pos in sorted_order {
		orig_to_pos[oi_u32] = i32(pos)
	}
	binds_start := s.handle_binds.count
	scope_shape: core_ir.Handler_Shape = .Service
	for oi_u32 in sorted_order {
		it := items[oi_u32]
		if it.shape == .Multi_Shot_Control {
			scope_shape = .Multi_Shot_Control
		} else if it.shape == .One_Shot_Control && scope_shape != .Multi_Shot_Control {
			scope_shape = .One_Shot_Control
		}
		wire_start, wire_len := record_bind_wires(s, items, orig_to_pos, oi_u32, span)
		_, _ = buf_push(&s.handle_binds, s.comp_alloc, Handle_Bind_Plan{
			kind          = it.kind,
			eff_def       = it.eff_def,
			hdl_def       = it.hdl_def,
			ast_node      = it.ast_node,
			clauses_start = it.clauses_start,
			clauses_len   = it.clauses_len,
			shape         = it.shape,
			cap_class     = it.cap_class,
			eff_type      = it.eff_type,
			wire_start    = wire_start,
			wire_len      = wire_len,
		})
	}
	if fail_cl_len > 0 {
		_, _ = buf_push(&s.handle_binds, s.comp_alloc, Handle_Bind_Plan{
			kind          = .Inline_Fail,
			eff_def       = s.eff_fail_id,
			clauses_start = fail_cl_start,
			clauses_len   = fail_cl_len,
			shape         = .Service,
			cap_class     = .Service,
		})
	}
	return binds_start, u16(s.handle_binds.count - binds_start), scope_shape
}

row_var_in_type :: proc(s: ^Sema, raw_ty: base.Type_Id, target: base.Row_Id, depth: u32) -> bool {
	if raw_ty == base.INVALID_TYPE || depth >= MAX_TYPE_DEPTH {
		return false
	}
	ty := resolve_type_root(&s.tp, raw_ty)
	idx := u32(ty)
	switch s.tp.kinds.items[idx] {
	case .Fn:
		fd := get_fn_desc(&s.tp, ty)
		if row_var_in_row(s, fd.effect_row, target, depth + 1) ||
		   row_var_in_row(s, fd.error_row, target, depth + 1) {
			return true
		}
		for p in get_fn_params(&s.tp, fd) {
			if row_var_in_type(s, p, target, depth + 1) {
				return true
			}
		}
		return row_var_in_type(s, fd.ret_type, target, depth + 1)
	case .Error_Union, .Record:
		return row_var_in_row(s, base.Row_Id(s.tp.a.items[idx]), target, depth + 1)
	case .Option, .List, .Vector, .Ref, .Fiber, .Channel, .Fail_Set:
		return row_var_in_type(s, base.Type_Id(s.tp.a.items[idx]), target, depth + 1)
	case .Map:
		return row_var_in_type(s, base.Type_Id(s.tp.a.items[idx]), target, depth + 1) ||
			row_var_in_type(s, base.Type_Id(s.tp.b.items[idx]), target, depth + 1)
	case .Tuple:
		for e in get_tuple_elems(&s.tp, ty) {
			if row_var_in_type(s, e, target, depth + 1) {
				return true
			}
		}
	case .Handler:
		for a in get_handler_args(&s.tp, ty) {
			if row_var_in_type(s, a, target, depth + 1) {
				return true
			}
		}
	case .Variant, .Distinct, .Opaque_Extern, .App:
		for a in get_nominal_args(&s.tp, ty) {
			if row_var_in_type(s, a, target, depth + 1) {
				return true
			}
		}
	case .Invalid, .Prim_Unit, .Prim_Never, .Prim_Bool, .Prim_Int, .Prim_Float, .Prim_String,
		.Prim_Bytes, .Int_Lit_Poly, .Var, .Link, .Gen, .Rigid, .Range, .Semaphore:
	}
	return false
}

@(private = "file")
row_var_in_row :: proc(s: ^Sema, raw_row: base.Row_Id, target: base.Row_Id, depth: u32) -> bool {
	if raw_row == base.INVALID_ROW || depth >= MAX_TYPE_DEPTH {
		return false
	}
	r := resolve_row_root(&s.tp, raw_row)
	if r == target {
		return true
	}
	rd := s.tp.row_descs.items[u32(r)]
	if rd.kind == .Closed || rd.kind == .Open {
		for e in get_row_entries(&s.tp, r) {
			if row_var_in_type(s, e.payload, target, depth + 1) {
				return true
			}
		}
		if rd.kind == .Open {
			return row_var_in_row(s, rd.tail, target, depth + 1)
		}
	}
	return false
}

@(private = "file")
row_var_referenced_in_params :: proc(s: ^Sema, target: base.Row_Id) -> bool {
	if target == base.INVALID_ROW {
		return false
	}
	rt := resolve_row_root(&s.tp, target)
	base_idx := current_fn_scope_base(s)
	for i := base_idx; i < s.scopes.count; i += 1 {
		loc := s.locals.items[u32(s.scopes.items[i].local_sym)]
		if loc.is_param && row_var_in_type(s, loc.type_id, rt, 0) {
			return true
		}
	}
	return false
}

@(private = "file")
propagate_handle_row_tail :: proc(
	s: ^Sema,
	tail: base.Row_Id,
	dst_row: base.Row_Id,
	empty_row: base.Row_Id,
	span: base.Byte_Span,
) -> bool {
	if tail == base.INVALID_ROW {
		return false
	}
	tk := s.tp.row_descs.items[u32(tail)].kind
	if tk == .Var {
		if row_var_referenced_in_params(s, tail) {
			dst_tail := row_find_var_tail(&s.tp, dst_row)
			if dst_tail != base.INVALID_ROW && dst_tail != tail {
				emit_unify_diag(s, unify_rows(&s.uc, tail, dst_tail), span)
			}
			return true
		}
		_ = unify_rows(&s.uc, tail, empty_row)
		return false
	}
	if tk == .Rigid || tk == .Gen {
		dst_tail := row_find_open_tail(&s.tp, dst_row)
		if dst_tail != base.INVALID_ROW && dst_tail != tail {
			emit_unify_diag(s, unify_rows(&s.uc, tail, dst_tail), span)
		}
		return true
	}
	return false
}

@(private = "file")
propagate_handle_err_residuals :: proc(
	s: ^Sema,
	body_err: base.Row_Id,
	subs: []Fail_Sub_Entry,
	span: base.Byte_Span,
) -> bool {
	es: Dyn_Buf(Row_Entry)
	buf_init(&es, u32(MAX_ROW_LEN))
	defer buf_destroy(&es, s.scratch_alloc)
	err_tail, _, _ := flatten_row(&s.uc, body_err, &es)
	rem_has_fail := false
	for e in buf_slice(&es) {
		pt := resolve_type_root(&s.tp, e.payload)
		if pt == base.INVALID_TYPE || s.tp.kinds.items[u32(pt)] != .Fail_Set {
			continue
		}
		et := base.Type_Id(s.tp.a.items[u32(pt)])
		in_cs := resolve_ctor_set_root(&s.tp, Ctor_Set_Id(s.tp.b.items[u32(pt)]))
		sub_mask: u64 = 0
		ret := resolve_type_root(&s.tp, et)
		if ret != base.INVALID_TYPE && s.tp.kinds.items[u32(ret)] == .Variant {
			td_id := Type_Def_Id(s.tp.a.items[u32(ret)])
			for sub in subs {
				if sub.td_id == td_id {
					sub_mask = sub.mask
					break
				}
			}
		}
		if sub_mask == 0 {
			row_add_error_entry(s, s.current_err_row, et, in_cs, span)
			rem_has_fail = true
			continue
		}
		desc := s.tp.ctor_sets.items[u32(in_cs)]
		if desc.kind == .Const {
			rem := desc.lower & ~sub_mask
			if rem != 0 {
				out_cs, _ := tp_new_ctor_set_const(&s.tp, rem)
				row_add_error_entry(s, s.current_err_row, et, out_cs, span)
				rem_has_fail = true
			}
			continue
		}
		out_upper := desc.upper & ~sub_mask
		out_cs, _ := tp_new_ctor_set_var(&s.tp, s.current_level, out_upper)
		emit_unify_diag(s, ctor_set_add_edge(&s.tp, in_cs, out_cs, .Diff, sub_mask), span)
		if out_upper != 0 {
			row_add_error_entry(s, s.current_err_row, et, out_cs, span)
			rem_has_fail = true
		}
	}
	if propagate_handle_row_tail(s, err_tail, s.current_err_row, ROW_EMPTY_ERR, span) {
		rem_has_fail = true
	}
	return rem_has_fail
}

@(private = "file")
propagate_handle_residuals :: proc(
	s: ^Sema,
	body_eff: base.Row_Id,
	body_err: base.Row_Id,
	items: []Raw_Handle_Item,
	subs: []Fail_Sub_Entry,
	has_catch_all: bool,
	span: base.Byte_Span,
) -> bool {
	es: Dyn_Buf(Row_Entry)
	buf_init(&es, u32(MAX_ROW_LEN))
	defer buf_destroy(&es, s.scratch_alloc)
	eff_tail, _, _ := flatten_row(&s.uc, body_eff, &es)
	for e in buf_slice(&es) {
		handled := false
		for it in items {
			if it.eff_def != INVALID_EFF_DEF &&
			   s.eff_defs.items[u32(it.eff_def)].name == e.label_sym {
				handled = true
				emit_unify_diag(s, unify_types(&s.uc, e.payload, it.eff_type), span)
				if it.shape == .Multi_Shot_Control {
					if unify_lin(&s.tp, e.lin, LIN_MULTI) != .Ok {
						emit_sema_error(
							s, .E0049_Multi_Shot_Affine_Violation, span,
							"multi-shot handler cannot handle linear affine/defer effect",
						)
					}
				}
				break
			}
		}
		if !handled {
			row_add_effect_entry(s, s.current_eff_row, e.label_sym, e.payload, e.lin, span)
		}
	}
	_ = propagate_handle_row_tail(s, eff_tail, s.current_eff_row, ROW_EMPTY_EFF, span)
	if has_catch_all {
		return false
	}
	return propagate_handle_err_residuals(s, body_err, subs, span)
}

@(private = "file")
pre_register_handle_plan :: proc(
	s: ^Sema,
	handle_node: base.Node_Id,
	items: []Raw_Handle_Item,
) -> (u32, Region_Id) {
	has_ctrl := false
	for it in items {
		if it.cap_class == .Scoped_Control {
			has_ctrl = true
		}
	}
	reg := next_sema_region(s) if has_ctrl else Region_Id(0)
	plan_idx, _ := buf_push(&s.handle_plans, s.comp_alloc, Handle_Plan{
		ast_node  = handle_node,
		region_id = reg,
	})
	pre_binds_start := s.handle_binds.count
	for it in items {
		_, _ = buf_push(&s.handle_binds, s.comp_alloc, Handle_Bind_Plan{
			eff_def = it.eff_def, cap_class = it.cap_class, shape = it.shape,
		})
	}
	s.handle_plans.items[plan_idx].binds_start = pre_binds_start
	s.handle_plans.items[plan_idx].binds_len = u16(len(items))
	return plan_idx, reg
}

@(private = "file")
resolve_named_handler_value_ret :: proc(
	s: ^Sema,
	items: []Raw_Handle_Item,
	body_ty: base.Type_Id,
	span: base.Byte_Span,
) -> base.Type_Id {
	for it in items {
		if (it.kind == .Hdl_Ref || it.kind == .Hdl_Call) && it.hdl_def != INVALID_HDL_DEF {
			hd := s.hdl_defs.items[u32(it.hdl_def)]
			if hd.has_value_clause && hd.body_ret_ty != base.INVALID_TYPE &&
			   hd.out_ret_ty != base.INVALID_TYPE {
				emit_unify_diag(s, unify_types(&s.uc, body_ty, hd.body_ret_ty), span)
				return hd.out_ret_ty
			}
		}
	}
	return body_ty
}

@(private = "file")
infer_handle_val_clause :: proc(
	s: ^Sema,
	val_clause: base.Node_Id,
	body_ty: base.Type_Id,
	expected: base.Type_Id,
	esc: Esc_Node_Id,
	saved_eff: base.Row_Id,
	saved_err: base.Row_Id,
	span: base.Byte_Span,
) -> (base.Type_Id, Local_Sym, base.Row_Id, base.Row_Id) {
	val_eff, _ := tp_new_row_var(&s.tp, .Effect, s.current_level)
	val_err, _ := tp_new_row_var(&s.tp, .Error, s.current_level)
	s.current_eff_row, s.current_err_row = val_eff, val_err
	vd := ast.ast_get_data(s.ast_mod, val_clause)
	push_scope_frame(s, Scope_Frame{is_handler_clause = true, closure_node = val_clause})
	vpat := base.Node_Id(vd.b)
	infer_pattern(s, vpat, body_ty, false)
	val_param := INVALID_LOCAL
	if vpat != base.INVALID_NODE && s.node_res[u32(vpat)].kind == .Local {
		val_param = Local_Sym(s.node_res[u32(vpat)].id)
	}
	out_ty := infer_block(s, base.Node_Id(vd.a), expected)
	connect_block_tail_esc(s, base.Node_Id(vd.a), esc)
	pop_scope_frame(s, false)
	s.current_eff_row, s.current_err_row = saved_eff, saved_err
	merge_eff_row_into(s, saved_eff, val_eff, span)
	merge_err_row_into(s, saved_err, val_err, span)
	return out_ty, val_param, val_eff, val_err
}

@(private = "file")
infer_handle_common :: proc(
	s: ^Sema,
	handle_node: base.Node_Id,
	body_node: base.Node_Id,
	body_stmts: []u32,
	is_use_handle: bool,
	with_nodes: []u32,
	expected: base.Type_Id,
) -> base.Type_Id {
	span := ast.ast_get_span(s.ast_mod, handle_node)
	raw_items: Dyn_Buf(Raw_Handle_Item)
	inline_eff_cls, fail_cls: Dyn_Buf(base.Node_Id)
	subs: Dyn_Buf(Fail_Sub_Entry)
	buf_init(&raw_items, 16); buf_init(&inline_eff_cls, 16)
	buf_init(&fail_cls, 16); buf_init(&subs, 8)
	defer {
		buf_destroy(&raw_items, s.scratch_alloc)
		buf_destroy(&inline_eff_cls, s.scratch_alloc)
		buf_destroy(&fail_cls, s.scratch_alloc)
		buf_destroy(&subs, s.scratch_alloc)
	}
	val_clause := base.INVALID_NODE
	collect_handle_with_items(s, with_nodes, &raw_items, &inline_eff_cls, &fail_cls, &val_clause)
	plan_idx, reg := pre_register_handle_plan(s, handle_node, buf_slice(&raw_items))
	esc := new_esc_node(s, .Second_Class)
	s.node_esc[u32(handle_node)] = esc
	body_eff, _ := tp_new_row_var(&s.tp, .Effect, s.current_level)
	body_err, _ := tp_new_row_var(&s.tp, .Error, s.current_level)
	saved_eff, saved_err := s.current_eff_row, s.current_err_row
	s.current_eff_row, s.current_err_row = body_eff, body_err
	push_scope_frame(s, Scope_Frame{handle_plan_idx = plan_idx, region_id = reg})
	body_exp := base.INVALID_TYPE if val_clause != base.INVALID_NODE else expected
	body_ty: base.Type_Id
	if is_use_handle {
		body_ty = infer_stmt_slice(s, body_stmts, body_exp)
	} else if ast.ast_get_kind(s.ast_mod, body_node) == .Block {
		body_ty = infer_block(s, body_node, body_exp)
	} else {
		body_ty = infer_expr(s, body_node, body_exp)
	}
	pop_scope_frame(s, true)
	s.current_eff_row, s.current_err_row = saved_eff, saved_err
	out_ty := body_ty
	val_param := INVALID_LOCAL
	val_eff, val_err := base.INVALID_ROW, base.INVALID_ROW
	if val_clause != base.INVALID_NODE {
		out_ty, val_param, val_eff, val_err = infer_handle_val_clause(
			s, val_clause, body_ty, expected, esc, saved_eff, saved_err, span,
		)
	} else {
		out_ty = resolve_named_handler_value_ret(s, buf_slice(&raw_items), body_ty, span)
		if !is_use_handle {
			connect_block_tail_esc(s, body_node, esc)
		} else if len(body_stmts) > 0 {
			connect_block_tail_esc(s, base.Node_Id(body_stmts[len(body_stmts) - 1]), esc)
		}
	}
	return finish_handle_plan(
		s, handle_node, plan_idx, &raw_items, buf_slice(&fail_cls), &subs,
		val_clause, val_param, body_ty, out_ty, body_eff, body_err, val_eff, val_err, span,
	)
}

@(private = "file")
finish_handle_plan :: proc(
	s: ^Sema,
	handle_node: base.Node_Id,
	plan_idx: u32,
	raw_items: ^Dyn_Buf(Raw_Handle_Item),
	fail_cls: []base.Node_Id,
	subs: ^Dyn_Buf(Fail_Sub_Entry),
	val_clause: base.Node_Id,
	val_param: Local_Sym,
	body_ty: base.Type_Id,
	out_ty: base.Type_Id,
	body_eff: base.Row_Id,
	body_err: base.Row_Id,
	val_eff: base.Row_Id,
	val_err: base.Row_Id,
	span: base.Byte_Span,
) -> base.Type_Id {
	for i := u32(0); i < raw_items.count; i += 1 {
		infer_inline_eff_bind_clauses(s, &raw_items.items[i], out_ty)
	}
	fail_cl_start, fail_cl_len, has_catch_all, cl_fail := infer_inline_fail_clauses(
		s, fail_cls, body_err, out_ty, subs,
	)
	n := raw_items.count
	sorted_order: Dyn_Buf(u32)
	buf_init(&sorted_order, max(u32(4), n))
	defer buf_destroy(&sorted_order, s.scratch_alloc)
	dep_mat, _ := alloc_zero_slice(s.scratch_alloc, bool, max(u32(1), n * n))
	defer free_typed_slice(s.scratch_alloc, dep_mat)
	build_and_sort_handle_deps(s, buf_slice(raw_items), span, &sorted_order, dep_mat)
	b_start, b_len, scope_shape := commit_sorted_handle_binds(
		s, buf_slice(raw_items), buf_slice(&sorted_order), fail_cl_start, fail_cl_len, span,
	)
	rem_fail := propagate_handle_residuals(
		s, body_eff, body_err, buf_slice(raw_items), buf_slice(subs), has_catch_all, span,
	)
	val_fail := val_err != base.INVALID_ROW && row_has_fail_flag(s, val_err)
	hp := &s.handle_plans.items[plan_idx]
	hp.binds_start = b_start
	hp.binds_len = b_len
	hp.value_clause_node = val_clause
	hp.value_param_local = val_param
	hp.has_value_clause = val_clause != base.INVALID_NODE
	hp.body_ty = resolve_type_root(&s.tp, body_ty)
	hp.result_ty = resolve_type_root(&s.tp, out_ty)
	hp.scope_shape = scope_shape
	hp.handles_fail = fail_cl_len > 0
	hp.residual_has_fail = rem_fail || cl_fail || val_fail
	hp.body_eff_row = body_eff
	hp.body_err_row = body_err
	hp.val_eff_row = val_eff
	hp.val_err_row = val_err
	s.node_res[u32(handle_node)] = Node_Res{kind = .None, id = plan_idx}
	return resolve_type_root(&s.tp, out_ty)
}

infer_handle_expr_full :: proc(
	s: ^Sema,
	node: base.Node_Id,
	expected: base.Type_Id,
) -> base.Type_Id {
	d := ast.ast_get_data(s.ast_mod, node)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	if len(items) == 0 {
		return TY_UNIT
	}
	return infer_handle_common(s, node, base.Node_Id(items[0]), nil, false, items[1:], expected)
}

infer_use_handle_full :: proc(
	s: ^Sema,
	use_node: base.Node_Id,
	rest: []u32,
	expected: base.Type_Id,
) -> base.Type_Id {
	d := ast.ast_get_data(s.ast_mod, use_node)
	with_nodes := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	res := infer_handle_common(s, use_node, base.INVALID_NODE, rest, true, with_nodes, expected)
	s.node_types[u32(use_node)] = res
	return res
}
