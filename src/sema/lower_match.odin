package sema

import "exp:ast"
import "exp:base"
import "exp:core_ir"

ensure_local_slot :: proc(lc: ^Lower_Ctx, lsym: Local_Sym) -> core_ir.Local_Id {
	if lsym == INVALID_LOCAL || int(u32(lsym)) >= len(lc.local_map) {
		loc, _ := core_ir.add_func_local(lc.b, lc.cur_core_fn, core_ir.Core_Local{
			name = make_synth_sym(lc, "__tmp_"), type_id = lc.cty_poly,
		})
		return loc
	}
	if existing := lc.local_map[u32(lsym)]; existing != core_ir.INVALID_LOCAL {
		return existing
	}
	l := lc.s.locals.items[u32(lsym)]
	cty := lower_type(lc, l.type_id)
	if l.mutated_by_do {
		rty, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{kind = .Ref, elem_type = cty})
		cloc, _ := core_ir.add_func_local(lc.b, lc.cur_core_fn, core_ir.Core_Local{
			name = l.name, type_id = rty, is_mutated = true,
		})
		lc_set_local(lc, u32(lsym), cloc)
		lc_set_boxed(lc, u32(lsym))
		return cloc
	}
	cloc, _ := core_ir.add_func_local(lc.b, lc.cur_core_fn, core_ir.Core_Local{
		name = l.name, type_id = cty, is_mutated = l.is_mutated,
	})
	lc_set_local(lc, u32(lsym), cloc)
	return cloc
}

emit_bind_local_sym :: proc(
	lc: ^Lower_Ctx,
	lsym: Local_Sym,
	val_core: base.Core_Id,
	span: base.Byte_Span,
) -> base.Core_Id {
	cloc := ensure_local_slot(lc, lsym)
	if lsym != INVALID_LOCAL && int(u32(lsym)) < len(lc.boxed_ref) && lc.boxed_ref[u32(lsym)] {
		rty := lc.b.locals.items[u32(cloc)].type_id
		rnew, _ := core_ir.emit_node(
			lc.b, .Ref_New, rty, core_ir.Core_Node_Data{a = u32(val_core)}, {}, {}, .Pure, span,
		)
		bind, _ := core_ir.emit_let_bind(lc.b, cloc, rnew, lc.cty_unit, span)
		return bind
	}
	bind, _ := core_ir.emit_let_bind(lc.b, cloc, val_core, lc.cty_unit, span)
	return bind
}

emit_read_local_sym :: proc(
	lc: ^Lower_Ctx,
	lsym: Local_Sym,
	span: base.Byte_Span,
) -> base.Core_Id {
	cloc := ensure_local_slot(lc, lsym)
	loc_ty := lc.b.locals.items[u32(cloc)].type_id
	get_id, _ := core_ir.emit_local_get(lc.b, cloc, loc_ty, span)
	if lsym != INVALID_LOCAL && int(u32(lsym)) < len(lc.boxed_ref) && lc.boxed_ref[u32(lsym)] {
		elem_ty := lower_type(lc, lc.s.locals.items[u32(lsym)].type_id)
		rg, _ := core_ir.emit_node(
			lc.b, .Ref_Get, elem_ty, core_ir.Core_Node_Data{a = u32(get_id)}, {}, {}, .Pure, span,
		)
		return rg
	}
	return get_id
}

emit_write_local_sym :: proc(
	lc: ^Lower_Ctx,
	lsym: Local_Sym,
	val_core: base.Core_Id,
	span: base.Byte_Span,
) -> base.Core_Id {
	cloc := ensure_local_slot(lc, lsym)
	if lsym != INVALID_LOCAL && int(u32(lsym)) < len(lc.boxed_ref) && lc.boxed_ref[u32(lsym)] {
		loc_ty := lc.b.locals.items[u32(cloc)].type_id
		get_id, _ := core_ir.emit_local_get(lc.b, cloc, loc_ty, span)
		rs, _ := core_ir.emit_node(
			lc.b, .Ref_Set, lc.cty_unit,
			core_ir.Core_Node_Data{a = u32(get_id), b = u32(val_core)}, {}, {}, .Pure, span,
		)
		return rs
	}
	set_id, _ := core_ir.emit_local_set(lc.b, cloc, val_core, lc.cty_unit, span)
	return set_id
}

make_temp_local :: proc(
	lc: ^Lower_Ctx,
	ty: base.Type_Id,
	init: base.Core_Id,
	span: base.Byte_Span,
	out_stmts: ^Dyn_Buf(base.Core_Id),
) -> core_ir.Local_Id {
	loc, _ := core_ir.add_func_local(lc.b, lc.cur_core_fn, core_ir.Core_Local{
		name = make_synth_sym(lc, "__t"), type_id = ty,
	})
	bind, _ := core_ir.emit_let_bind(lc.b, loc, init, lc.cty_unit, span)
	_, _ = buf_push(out_stmts, lc.scratch, bind)
	return loc
}

@(private = "file")
reuse_or_make_temp_local :: proc(
	lc: ^Lower_Ctx,
	ty: base.Type_Id,
	init: base.Core_Id,
	span: base.Byte_Span,
	out_stmts: ^Dyn_Buf(base.Core_Id),
) -> core_ir.Local_Id {
	if lc.b.ops[u32(init)] == .Local_Get {
		loc := core_ir.Local_Id(lc.b.data[u32(init)].a)
		if !lc.b.locals.items[u32(loc)].is_mutated {
			return loc
		}
	}
	return make_temp_local(lc, ty, init, span, out_stmts)
}

find_record_field_slot :: proc(s: ^Sema, raw_ty: base.Type_Id, field: base.Str_Id) -> u32 {
	if raw_ty == base.INVALID_TYPE {
		return core_ir.OPEN_FIELD_INDEX
	}
	ty := resolve_type_root(&s.tp, raw_ty)
	if s.tp.kinds.items[u32(ty)] != .Record {
		return core_ir.OPEN_FIELD_INDEX
	}
	row_id := resolve_row_root(&s.tp, base.Row_Id(s.tp.a.items[u32(ty)]))
	rd := s.tp.row_descs.items[u32(row_id)]
	if rd.kind == .Closed {
		for e, idx in get_row_entries(&s.tp, row_id) {
			if e.label_sym == field {
				return u32(idx)
			}
		}
		return core_ir.OPEN_FIELD_INDEX
	}
	entries: Dyn_Buf(Row_Entry)
	buf_init(&entries, 64)
	defer buf_destroy(&entries, s.scratch_alloc)
	tail, _, _ := flatten_row(&s.uc, row_id, &entries)
	if tail != base.INVALID_ROW {
		tail_rd := s.tp.row_descs.items[u32(tail)]
		if tail_rd.kind == .Var || tail_rd.kind == .Gen || tail_rd.kind == .Rigid {
			return core_ir.OPEN_FIELD_INDEX
		}
	}
	for e, idx in buf_slice(&entries) {
		if e.label_sym == field {
			return u32(idx)
		}
	}
	return core_ir.OPEN_FIELD_INDEX
}

lower_irrefutable_pat_bind :: proc(
	lc: ^Lower_Ctx,
	pat: base.Node_Id,
	val_core: base.Core_Id,
	out_stmts: ^Dyn_Buf(base.Core_Id),
) {
	if pat == base.INVALID_NODE {
		return
	}
	s := lc.s
	k := ast.ast_get_kind(s.ast_mod, pat)
	d := ast.ast_get_data(s.ast_mod, pat)
	sp := ast.ast_get_span(s.ast_mod, pat)
	switch k {
	case .Pat_Wildcard, .Pat_Unit, .Pat_Lit_Int, .Pat_Lit_Float, .Pat_Lit_Bool, .Pat_Lit_String:
		return
	case .Pat_Ident:
		res := s.node_res[u32(pat)]
		if res.kind == .Local {
			bind := emit_bind_local_sym(lc, Local_Sym(res.id), val_core, sp)
			_, _ = buf_push(out_stmts, lc.scratch, bind)
		}
	case .Pat_Tuple:
		items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
		vty := lc.b.types[u32(val_core)]
		tmp := make_temp_local(lc, vty, val_core, sp, out_stmts)
		for raw, i in items {
			sub := base.Node_Id(raw)
			sub_ty := lower_type(lc, s.node_types[u32(sub)])
			tg, _ := core_ir.emit_local_get(lc.b, tmp, vty, sp)
			elem, _ := core_ir.emit_node(
				lc.b, .Tuple_Get, sub_ty, core_ir.Core_Node_Data{a = u32(tg), b = u32(i)}, {}, {}, .Pure, sp,
			)
			lower_irrefutable_pat_bind(lc, sub, elem, out_stmts)
		}
	case .Pat_Record:
		lower_pat_record_binds(lc, pat, val_core, out_stmts)
	case .Pat_Ctor:
		lower_pat_ctor_binds(lc, pat, val_core, out_stmts)
	case .Pat_List:
		lower_pat_list_binds(lc, pat, val_core, out_stmts)
	case .Pat_Or:
		lower_irrefutable_pat_bind(lc, base.Node_Id(d.a), val_core, out_stmts)
	case .Invalid, .Error, .Module, .Import_Decl, .Attr, .Macro_Invoke, .Fn_Decl, .Type_Decl,
		.Effect_Decl, .Handler_Decl, .Binding_Decl, .Field_Decl, .Ctor_Decl, .Fn_Sig, .Type_Alias,
		.Type_Distinct, .Type_Ability, .Type_Record, .Type_Struct, .Type_Variant, .Type_Opaque,
		.Lit_Int,
		.Lit_Float, .Lit_Bool, .Lit_String, .Lit_Unit, .String_Interp, .Format_Part, .Ident_Lower,
		.Ident_Upper, .Wildcard, .Field_Accessor, .Unary_Op, .Binary_Op, .Assign, .Bind_Pattern,
		.Field_Access, .Index_Access, .Call, .Named_Arg, .Record_Lit, .Record_Field,
		.Record_Spread, .Tuple_Lit, .List_Lit, .Map_Lit, .Map_Entry, .Range_Expr, .Block,
		.If_Expr, .Match_Expr, .Match_Arm, .For_Expr, .While_Expr, .Loop_Expr, .Break_Stmt,
		.Continue_Stmt, .Return_Stmt, .Defer_Stmt, .Use_Bind, .Use_Expr, .Use_Handle, .Lambda,
		.Do_Block, .Handle_Expr, .Handler_Clause, .Value_Clause, .Path_Expr, .Typed_Expr,
		.Paren_Expr, .Pat_Record_Field, .Pat_List_Rest, .Ty_Named, .Ty_Var, .Ty_Fn, .Ty_Tuple,
		.Ty_Unit, .Ty_Record, .Ty_Record_Field, .Ty_Effect_Row, .Ty_Effect_Entry, .Ty_Fail_Set,
		.Ty_Error_Union, .Ty_Constraint, .Param, .Type_Param:
	}
}

@(private = "file")
lower_pat_record_binds :: proc(
	lc: ^Lower_Ctx,
	pat: base.Node_Id,
	val_core: base.Core_Id,
	out_stmts: ^Dyn_Buf(base.Core_Id),
) {
	s := lc.s
	d := ast.ast_get_data(s.ast_mod, pat)
	sp := ast.ast_get_span(s.ast_mod, pat)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	vty := lc.b.types[u32(val_core)]
	tmp := make_temp_local(lc, vty, val_core, sp, out_stmts)
	pat_sema_ty := resolve_type_root(&s.tp, s.node_types[u32(pat)])
	is_sc_var := pat_sema_ty != base.INVALID_TYPE && s.tp.kinds.items[u32(pat_sema_ty)] == .Variant
	for raw in items {
		fnode := base.Node_Id(raw)
		if ast.ast_get_kind(s.ast_mod, fnode) != .Pat_Record_Field {
			continue
		}
		fd := ast.ast_get_data(s.ast_mod, fnode)
		fname := map_ast_str(s, base.Str_Id(fd.a))
		sub := base.Node_Id(fd.b)
		sub_ty := lower_type(lc, s.node_types[u32(sub)])
		tg, _ := core_ir.emit_local_get(lc.b, tmp, vty, sp)
		fval: base.Core_Id
		if is_sc_var {
			td := s.type_defs.items[s.tp.a.items[u32(pat_sema_ty)]]
			cd := s.ctor_defs.items[td.ctors_start]
			fidx := u32(0)
			for f := u32(0); f < u32(cd.fields_len); f += 1 {
				if s.field_defs.items[cd.fields_start + f].name == fname {
					fidx = f
					break
				}
			}
			fval, _ = core_ir.emit_variant_field(lc.b, tg, 0, fidx, sub_ty, sp)
		} else {
			slot := find_record_field_slot(s, pat_sema_ty, fname)
			fval, _ = core_ir.emit_record_get(lc.b, tg, fname, slot, sub_ty, sp)
		}
		lower_irrefutable_pat_bind(lc, sub, fval, out_stmts)
	}
}

@(private = "file")
lower_pat_ctor_binds :: proc(
	lc: ^Lower_Ctx,
	pat: base.Node_Id,
	val_core: base.Core_Id,
	out_stmts: ^Dyn_Buf(base.Core_Id),
) {
	s := lc.s
	d := ast.ast_get_data(s.ast_mod, pat)
	sp := ast.ast_get_span(s.ast_mod, pat)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	res := s.node_res[u32(pat)]
	if res.kind == .Option_Some && len(items) >= 2 {
		sub := base.Node_Id(items[1])
		sub_ty := lower_type(lc, s.node_types[u32(sub)])
		unw, _ := core_ir.emit_node(
			lc.b, .Option_Unwrap, sub_ty, core_ir.Core_Node_Data{a = u32(val_core)},
			{.Is_Elided_Check}, {}, .Pure, sp,
		)
		lower_irrefutable_pat_bind(lc, sub, unw, out_stmts)
		return
	}
	if (res.kind == .Distinct_Ctor || res.kind == .Named_Record_Ctor) && len(items) >= 2 {
		lower_irrefutable_pat_bind(lc, base.Node_Id(items[1]), val_core, out_stmts)
		return
	}
	if res.kind != .Ctor || len(items) < 2 {
		return
	}
	cd := s.ctor_defs.items[res.id]
	vty := lc.b.types[u32(val_core)]
	tmp := reuse_or_make_temp_local(lc, vty, val_core, sp, out_stmts)
	bind_items := items[1:]
	if (res.flags & NODE_FLAG_CTOR_PAT_RECORD) != 0 {
		rd := ast.ast_get_data(s.ast_mod, base.Node_Id(items[1]))
		bind_items = ast.ast_get_extra_slice(s.ast_mod, rd.a, rd.b)
	}
	for raw, idx in bind_items {
		arg := base.Node_Id(raw)
		if ast.ast_get_kind(s.ast_mod, arg) == .Pat_Record_Field {
			fd := ast.ast_get_data(s.ast_mod, arg)
			fname := map_ast_str(s, base.Str_Id(fd.a))
			sub := base.Node_Id(fd.b)
			fidx := u32(0)
			for f := u32(0); f < u32(cd.fields_len); f += 1 {
				if s.field_defs.items[cd.fields_start + f].name == fname {
					fidx = f
					break
				}
			}
			sub_ty := lower_type(lc, s.node_types[u32(sub)])
			tg, _ := core_ir.emit_local_get(lc.b, tmp, vty, sp)
			fv, _ := core_ir.emit_variant_field(lc.b, tg, u32(cd.tag), fidx, sub_ty, sp)
			lower_irrefutable_pat_bind(lc, sub, fv, out_stmts)
		} else {
			if ast.ast_get_kind(s.ast_mod, arg) == .Pat_Wildcard {
				continue
			}
			sub_ty := lower_type(lc, s.node_types[u32(arg)])
			tg, _ := core_ir.emit_local_get(lc.b, tmp, vty, sp)
			fv, _ := core_ir.emit_variant_field(lc.b, tg, u32(cd.tag), u32(idx), sub_ty, sp)
			lower_irrefutable_pat_bind(lc, arg, fv, out_stmts)
		}
	}
}

@(private = "file")
lower_pat_list_binds :: proc(
	lc: ^Lower_Ctx,
	pat: base.Node_Id,
	val_core: base.Core_Id,
	out_stmts: ^Dyn_Buf(base.Core_Id),
) {
	s := lc.s
	d := ast.ast_get_data(s.ast_mod, pat)
	sp := ast.ast_get_span(s.ast_mod, pat)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	vty := lc.b.types[u32(val_core)]
	tmp := make_temp_local(lc, vty, val_core, sp, out_stmts)
	for raw, idx in items {
		sub := base.Node_Id(raw)
		if ast.ast_get_kind(s.ast_mod, sub) == .Pat_List_Rest {
			inner := base.Node_Id(ast.ast_get_data(s.ast_mod, sub).a)
			if inner != base.INVALID_NODE && ast.ast_get_kind(s.ast_mod, inner) != .Pat_Wildcard {
				tg0, _ := core_ir.emit_local_get(lc.b, tmp, vty, sp)
				tg1, _ := core_ir.emit_local_get(lc.b, tmp, vty, sp)
				start_c, _ := core_ir.emit_const_int(lc.b, lc.cty_int, i64(idx), sp)
				len_c, _ := core_ir.emit_node(
					lc.b, .List_Len, lc.cty_int, core_ir.Core_Node_Data{a = u32(tg1)}, {}, {}, .Pure, sp,
				)
				ex := [3]u32{u32(tg0), u32(start_c), u32(len_c)}
				es, _ := core_ir.push_extra(lc.b, ex[:])
				sl, _ := core_ir.emit_node(
					lc.b, .List_Slice, vty, core_ir.Core_Node_Data{a = es},
					{.Is_Elided_Check}, {}, .Pure, sp,
				)
				lower_irrefutable_pat_bind(lc, inner, sl, out_stmts)
			}
			break
		}
		sub_ty := lower_type(lc, s.node_types[u32(sub)])
		tg, _ := core_ir.emit_local_get(lc.b, tmp, vty, sp)
		ic, _ := core_ir.emit_const_int(lc.b, lc.cty_int, i64(idx), sp)
		elem, _ := core_ir.emit_node(
			lc.b, .List_Get, sub_ty, core_ir.Core_Node_Data{a = u32(tg), b = u32(ic)},
			{.Is_Elided_Check}, {}, .Pure, sp,
		)
		lower_irrefutable_pat_bind(lc, sub, elem, out_stmts)
	}
}

@(private = "file")
and_cond :: proc(
	lc: ^Lower_Ctx,
	cur: base.Core_Id,
	extra: base.Core_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	if cur == base.INVALID_CORE {
		return extra
	}
	if extra == base.INVALID_CORE {
		return cur
	}
	f, _ := core_ir.emit_const_bool(lc.b, lc.cty_bool, false, sp)
	res, _ := core_ir.emit_if(lc.b, cur, extra, f, lc.cty_bool, sp)
	return res
}

@(private = "file")
build_pat_lit_cond :: proc(
	lc: ^Lower_Ctx,
	k: ast.Ast_Kind,
	pat: base.Node_Id,
	val_loc: core_ir.Local_Id,
	val_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	g, _ := core_ir.emit_local_get(lc.b, val_loc, val_ty, sp)
	if k == .Pat_Lit_Bool {
		if ast.ast_get_data(s.ast_mod, pat).a != 0 {
			return g
		}
		res, _ := core_ir.emit_unary(lc.b, .Not_Bool, g, lc.cty_bool, sp)
		return res
	}
	if k == .Pat_Lit_Int {
		lit := get_ast_int_val(s, pat)
		c := base.INVALID_CORE
		if core_type_kind(lc, val_ty) == .Float {
			c, _ = core_ir.emit_const_float(lc.b, lc.cty_float, f64(lit), sp)
		} else {
			c, _ = core_ir.emit_const_int(lc.b, lc.cty_int, lit, sp)
		}
		eq, _ := core_ir.emit_binary(lc.b, .Eq_Prim, g, c, lc.cty_bool, sp)
		return eq
	}
	if k == .Pat_Lit_Float {
		c, _ := core_ir.emit_const_float(lc.b, lc.cty_float, get_ast_float_val(s, pat), sp)
		eq, _ := core_ir.emit_binary(lc.b, .Eq_Prim, g, c, lc.cty_bool, sp)
		return eq
	}
	c, _ := core_ir.emit_const_string(lc.b, lc.cty_string, get_ast_string_lit(s, pat), sp)
	eq, _ := core_ir.emit_node(
		lc.b, .Eq_Value, lc.cty_bool, core_ir.Core_Node_Data{a = u32(g), b = u32(c)}, {}, {}, .Pure, sp,
	)
	return eq
}

build_pat_cond :: proc(
	lc: ^Lower_Ctx,
	pat: base.Node_Id,
	val_loc: core_ir.Local_Id,
	val_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	if pat == base.INVALID_NODE {
		return base.INVALID_CORE
	}
	s := lc.s
	k := ast.ast_get_kind(s.ast_mod, pat)
	d := ast.ast_get_data(s.ast_mod, pat)
	switch k {
	case .Pat_Wildcard, .Pat_Ident, .Pat_Unit:
		return base.INVALID_CORE
	case .Pat_Lit_Bool, .Pat_Lit_Int, .Pat_Lit_Float, .Pat_Lit_String:
		return build_pat_lit_cond(lc, k, pat, val_loc, val_ty, sp)
	case .Pat_Or:
		c1 := build_pat_cond(lc, base.Node_Id(d.a), val_loc, val_ty, sp)
		c2 := build_pat_cond(lc, base.Node_Id(d.b), val_loc, val_ty, sp)
		if c1 == base.INVALID_CORE || c2 == base.INVALID_CORE {
			return base.INVALID_CORE
		}
		t, _ := core_ir.emit_const_bool(lc.b, lc.cty_bool, true, sp)
		res, _ := core_ir.emit_if(lc.b, c1, t, c2, lc.cty_bool, sp)
		return res
	case .Pat_Ctor:
		return build_pat_ctor_cond(lc, pat, val_loc, val_ty, sp)
	case .Pat_List:
		return build_pat_list_cond(lc, pat, val_loc, val_ty, sp)
	case .Pat_Tuple:
		return build_pat_tuple_cond(lc, pat, val_loc, val_ty, sp)
	case .Pat_Record:
		return build_pat_record_cond(lc, pat, val_loc, val_ty, sp)
	case .Invalid, .Error, .Module, .Import_Decl, .Attr, .Macro_Invoke, .Fn_Decl, .Type_Decl,
		.Effect_Decl, .Handler_Decl, .Binding_Decl, .Field_Decl, .Ctor_Decl, .Fn_Sig, .Type_Alias,
		.Type_Distinct, .Type_Ability, .Type_Record, .Type_Struct, .Type_Variant, .Type_Opaque,
		.Lit_Int,
		.Lit_Float, .Lit_Bool, .Lit_String, .Lit_Unit, .String_Interp, .Format_Part, .Ident_Lower,
		.Ident_Upper, .Wildcard, .Field_Accessor, .Unary_Op, .Binary_Op, .Assign, .Bind_Pattern,
		.Field_Access, .Index_Access, .Call, .Named_Arg, .Record_Lit, .Record_Field,
		.Record_Spread, .Tuple_Lit, .List_Lit, .Map_Lit, .Map_Entry, .Range_Expr, .Block,
		.If_Expr, .Match_Expr, .Match_Arm, .For_Expr, .While_Expr, .Loop_Expr, .Break_Stmt,
		.Continue_Stmt, .Return_Stmt, .Defer_Stmt, .Use_Bind, .Use_Expr, .Use_Handle, .Lambda,
		.Do_Block, .Handle_Expr, .Handler_Clause, .Value_Clause, .Path_Expr, .Typed_Expr,
		.Paren_Expr, .Pat_Record_Field, .Pat_List_Rest, .Ty_Named, .Ty_Var, .Ty_Fn, .Ty_Tuple,
		.Ty_Unit, .Ty_Record, .Ty_Record_Field, .Ty_Effect_Row, .Ty_Effect_Entry, .Ty_Fail_Set,
		.Ty_Error_Union, .Ty_Constraint, .Param, .Type_Param:
		return base.INVALID_CORE
	}
	unreachable()
}

@(private = "file")
build_pat_option_cond :: proc(
	lc: ^Lower_Ctx,
	is_some: bool,
	items: []u32,
	val_loc: core_ir.Local_Id,
	val_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	g, _ := core_ir.emit_local_get(lc.b, val_loc, val_ty, sp)
	cond, _ := core_ir.emit_node(
		lc.b, .Option_Is_Some, lc.cty_bool, core_ir.Core_Node_Data{a = u32(g)}, {}, {}, .Pure, sp,
	)
	if !is_some {
		not_s, _ := core_ir.emit_unary(lc.b, .Not_Bool, cond, lc.cty_bool, sp)
		return not_s
	}
	if len(items) >= 2 && !pat_is_simple_var_or_wild(lc.s, base.Node_Id(items[1])) {
		sub := base.Node_Id(items[1])
		sub_ty := lower_type(lc, lc.s.node_types[u32(sub)])
		g2, _ := core_ir.emit_local_get(lc.b, val_loc, val_ty, sp)
		unw, _ := core_ir.emit_node(
			lc.b, .Option_Unwrap, sub_ty, core_ir.Core_Node_Data{a = u32(g2)},
			{.Is_Elided_Check}, {}, .Pure, sp,
		)
		cond = and_cond(lc, cond, build_pat_expr_cond(lc, sub, unw, sub_ty, sp), sp)
	}
	return cond
}

@(private = "file")
build_pat_ctor_cond :: proc(
	lc: ^Lower_Ctx,
	pat: base.Node_Id,
	val_loc: core_ir.Local_Id,
	val_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	d := ast.ast_get_data(s.ast_mod, pat)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	res := s.node_res[u32(pat)]
	if res.kind == .Option_None || res.kind == .Option_Some {
		return build_pat_option_cond(lc, res.kind == .Option_Some, items, val_loc, val_ty, sp)
	}
	if (res.kind == .Distinct_Ctor || res.kind == .Named_Record_Ctor) && len(items) >= 2 {
		return build_pat_cond(lc, base.Node_Id(items[1]), val_loc, val_ty, sp)
	}
	if res.kind != .Ctor {
		return base.INVALID_CORE
	}
	cd := s.ctor_defs.items[res.id]
	g, _ := core_ir.emit_local_get(lc.b, val_loc, val_ty, sp)
	tag_v, _ := core_ir.emit_node(
		lc.b, .Variant_Tag, lc.cty_int, core_ir.Core_Node_Data{a = u32(g)}, {}, {}, .Pure, sp,
	)
	tc, _ := core_ir.emit_const_int(lc.b, lc.cty_int, i64(cd.tag), sp)
	cond, _ := core_ir.emit_binary(lc.b, .Eq_Prim, tag_v, tc, lc.cty_bool, sp)
	check_items := items[1:]
	if (res.flags & NODE_FLAG_CTOR_PAT_RECORD) != 0 && len(items) >= 2 {
		rd := ast.ast_get_data(s.ast_mod, base.Node_Id(items[1]))
		check_items = ast.ast_get_extra_slice(s.ast_mod, rd.a, rd.b)
	}
	for raw, idx in check_items {
		arg := base.Node_Id(raw)
		sub, fidx := arg, u32(idx)
		if ast.ast_get_kind(s.ast_mod, arg) == .Pat_Record_Field {
			fd := ast.ast_get_data(s.ast_mod, arg)
			fname := map_ast_str(s, base.Str_Id(fd.a))
			sub = base.Node_Id(fd.b)
			for f := u32(0); f < u32(cd.fields_len); f += 1 {
				if s.field_defs.items[cd.fields_start + f].name == fname {
					fidx = f
					break
				}
			}
		}
		if !pat_is_simple_var_or_wild(s, sub) {
			sub_ty := lower_type(lc, s.node_types[u32(sub)])
			g2, _ := core_ir.emit_local_get(lc.b, val_loc, val_ty, sp)
			fv, _ := core_ir.emit_variant_field(lc.b, g2, u32(cd.tag), fidx, sub_ty, sp)
			cond = and_cond(lc, cond, build_pat_expr_cond(lc, sub, fv, sub_ty, sp), sp)
		}
	}
	return cond
}

@(private = "file")
pat_is_simple_var_or_wild :: proc(s: ^Sema, pat: base.Node_Id) -> bool {
	if pat == base.INVALID_NODE {
		return true
	}
	k := ast.ast_get_kind(s.ast_mod, pat)
	return k == .Pat_Wildcard || k == .Pat_Ident || k == .Pat_Unit
}

@(private = "file")
build_pat_expr_cond :: proc(
	lc: ^Lower_Ctx,
	pat: base.Node_Id,
	expr_core: base.Core_Id,
	expr_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	loc, _ := core_ir.add_func_local(lc.b, lc.cur_core_fn, core_ir.Core_Local{
		name = make_synth_sym(lc, "__pc"), type_id = expr_ty,
	})
	bind, _ := core_ir.emit_let_bind(lc.b, loc, expr_core, lc.cty_unit, sp)
	c := build_pat_cond(lc, pat, loc, expr_ty, sp)
	if c == base.INVALID_CORE {
		t, _ := core_ir.emit_const_bool(lc.b, lc.cty_bool, true, sp)
		c = t
	}
	seq := [2]base.Core_Id{bind, c}
	res, _ := core_ir.emit_seq(lc.b, seq[:], lc.cty_bool, sp)
	return res
}

@(private = "file")
build_pat_list_cond :: proc(
	lc: ^Lower_Ctx,
	pat: base.Node_Id,
	val_loc: core_ir.Local_Id,
	val_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	d := ast.ast_get_data(s.ast_mod, pat)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	has_rest := false
	fixed_cnt := u32(0)
	for raw in items {
		if ast.ast_get_kind(s.ast_mod, base.Node_Id(raw)) == .Pat_List_Rest {
			has_rest = true
			break
		}
		fixed_cnt += 1
	}
	g, _ := core_ir.emit_local_get(lc.b, val_loc, val_ty, sp)
	len_v, _ := core_ir.emit_node(
		lc.b, .List_Len, lc.cty_int, core_ir.Core_Node_Data{a = u32(g)}, {}, {}, .Pure, sp,
	)
	fc, _ := core_ir.emit_const_int(lc.b, lc.cty_int, i64(fixed_cnt), sp)
	cmp_op: core_ir.Core_Bin_Op = .Gte_Int if has_rest else .Eq_Prim
	cond, _ := core_ir.emit_binary(lc.b, cmp_op, len_v, fc, lc.cty_bool, sp)
	for i := u32(0); i < fixed_cnt; i += 1 {
		sub := base.Node_Id(items[i])
		if pat_is_simple_var_or_wild(s, sub) {
			continue
		}
		sub_ty := lower_type(lc, s.node_types[u32(sub)])
		g2, _ := core_ir.emit_local_get(lc.b, val_loc, val_ty, sp)
		ic, _ := core_ir.emit_const_int(lc.b, lc.cty_int, i64(i), sp)
		el, _ := core_ir.emit_node(
			lc.b, .List_Get, sub_ty, core_ir.Core_Node_Data{a = u32(g2), b = u32(ic)},
			{.Is_Elided_Check}, {}, .Pure, sp,
		)
		cond = and_cond(lc, cond, build_pat_expr_cond(lc, sub, el, sub_ty, sp), sp)
	}
	return cond
}

@(private = "file")
build_pat_tuple_cond :: proc(
	lc: ^Lower_Ctx,
	pat: base.Node_Id,
	val_loc: core_ir.Local_Id,
	val_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	d := ast.ast_get_data(s.ast_mod, pat)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	cond := base.INVALID_CORE
	for raw, i in items {
		sub := base.Node_Id(raw)
		if pat_is_simple_var_or_wild(s, sub) {
			continue
		}
		sub_ty := lower_type(lc, s.node_types[u32(sub)])
		g, _ := core_ir.emit_local_get(lc.b, val_loc, val_ty, sp)
		el, _ := core_ir.emit_node(
			lc.b, .Tuple_Get, sub_ty, core_ir.Core_Node_Data{a = u32(g), b = u32(i)}, {}, {}, .Pure, sp,
		)
		cond = and_cond(lc, cond, build_pat_expr_cond(lc, sub, el, sub_ty, sp), sp)
	}
	return cond
}

@(private = "file")
build_pat_record_cond :: proc(
	lc: ^Lower_Ctx,
	pat: base.Node_Id,
	val_loc: core_ir.Local_Id,
	val_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	d := ast.ast_get_data(s.ast_mod, pat)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	pat_sema_ty := resolve_type_root(&s.tp, s.node_types[u32(pat)])
	cond := base.INVALID_CORE
	for raw in items {
		fnode := base.Node_Id(raw)
		if ast.ast_get_kind(s.ast_mod, fnode) != .Pat_Record_Field {
			continue
		}
		fd := ast.ast_get_data(s.ast_mod, fnode)
		sub := base.Node_Id(fd.b)
		if pat_is_simple_var_or_wild(s, sub) {
			continue
		}
		fname := map_ast_str(s, base.Str_Id(fd.a))
		sub_ty := lower_type(lc, s.node_types[u32(sub)])
		g, _ := core_ir.emit_local_get(lc.b, val_loc, val_ty, sp)
		slot := find_record_field_slot(s, pat_sema_ty, fname)
		fv, _ := core_ir.emit_record_get(lc.b, g, fname, slot, sub_ty, sp)
		cond = and_cond(lc, cond, build_pat_expr_cond(lc, sub, fv, sub_ty, sp), sp)
	}
	return cond
}

@(private = "file")
Tag_Group_Info :: struct {
	tag:            u32,
	has_unguarded:  bool,
}

@(private = "file")
unwrap_core_distinct_ty :: proc(lc: ^Lower_Ctx, ty: base.Type_Id) -> base.Type_Id {
	cur := ty
	for step := 0; step < 8; step += 1 {
		idx := u32(cur)
		if idx == 0 || idx >= lc.b.types_table.count {
			return cur
		}
		td := lc.b.types_table.items[idx]
		if !td.is_erased_distinct || td.underlying_type == base.INVALID_TYPE {
			return cur
		}
		cur = td.underlying_type
	}
	return cur
}

@(private = "file")
can_lower_flat_ctor_switch :: proc(
	lc: ^Lower_Ctx,
	items: []u32,
	scrut_ty: base.Type_Id,
	groups: ^Dyn_Buf(Tag_Group_Info),
) -> (bool, bool, bool) {
	s := lc.s
	if len(items) < 2 {
		return false, false, false
	}
	real_ty := unwrap_core_distinct_ty(lc, scrut_ty)
	td := lc.b.types_table.items[u32(real_ty)]
	if td.kind != .Variant {
		return false, false, false
	}
	has_default := false
	for raw, idx in items[1:] {
		ad := ast.ast_get_data(s.ast_mod, base.Node_Id(raw))
		pat := base.Node_Id(ad.a)
		ap := ast.ast_get_extra_slice(s.ast_mod, ad.b, ad.b + 2)
		has_guard := base.Node_Id(ap[0]) != base.INVALID_NODE
		pk := ast.ast_get_kind(s.ast_mod, pat)
		if (pk == .Pat_Wildcard || pk == .Pat_Ident) && idx == len(items) - 2 && !has_guard {
			has_default = true
			continue
		}
		if pk != .Pat_Ctor || s.node_res[u32(pat)].kind != .Ctor {
			return false, false, false
		}
		pd := ast.ast_get_data(s.ast_mod, pat)
		for arg_raw in ast.ast_get_extra_slice(s.ast_mod, pd.a, pd.b)[1:] {
			arg := base.Node_Id(arg_raw)
			if ast.ast_get_kind(s.ast_mod, arg) == .Pat_Record_Field {
				arg = base.Node_Id(ast.ast_get_data(s.ast_mod, arg).b)
			}
			if !pat_is_simple_var_or_wild(s, arg) {
				return false, false, false
			}
		}
		tag := u32(s.ctor_defs.items[s.node_res[u32(pat)].id].tag)
		found := false
		for gi := u32(0); gi < groups.count; gi += 1 {
			if groups.items[gi].tag == tag {
				if !has_guard {
					groups.items[gi].has_unguarded = true
				}
				found = true
				break
			}
		}
		if !found {
			_, _ = buf_push(groups, lc.scratch, Tag_Group_Info{
				tag = tag, has_unguarded = !has_guard,
			})
		}
	}
	for g in buf_slice(groups) {
		if !g.has_unguarded {
			return false, false, false
		}
	}
	is_exhaustive := has_default || (groups.count == u32(td.ctors_len))
	return has_default, is_exhaustive, groups.count > 0
}

@(private = "file")
ctor_pat_arg_info :: proc(
	s: ^Sema,
	cd: Ctor_Def,
	arg: base.Node_Id,
	pos_idx: u32,
) -> (base.Node_Id, u32) {
	if ast.ast_get_kind(s.ast_mod, arg) != .Pat_Record_Field {
		return arg, pos_idx
	}
	fd := ast.ast_get_data(s.ast_mod, arg)
	fname := map_ast_str(s, base.Str_Id(fd.a))
	for f := u32(0); f < u32(cd.fields_len); f += 1 {
		if s.field_defs.items[cd.fields_start + f].name == fname {
			return base.Node_Id(fd.b), f
		}
	}
	return base.Node_Id(fd.b), 0
}

@(private = "file")
can_share_ctor_group_fields :: proc(lc: ^Lower_Ctx, matching: []base.Node_Id) -> bool {
	if len(matching) < 2 {
		return false
	}
	s := lc.s
	for arm in matching {
		pat := base.Node_Id(ast.ast_get_data(s.ast_mod, arm).a)
		res := s.node_res[u32(pat)]
		if res.kind != .Ctor {
			return false
		}
		cd := s.ctor_defs.items[res.id]
		pd := ast.ast_get_data(s.ast_mod, pat)
		for raw, idx in ast.ast_get_extra_slice(s.ast_mod, pd.a, pd.b)[1:] {
			sub, fidx := ctor_pat_arg_info(s, cd, base.Node_Id(raw), u32(idx))
			sk := ast.ast_get_kind(s.ast_mod, sub)
			if sk == .Pat_Wildcard {
				continue
			}
			if sk != .Pat_Ident || fidx >= 16 {
				return false
			}
			sr := s.node_res[u32(sub)]
			if sr.kind != .Local || sr.id >= u32(len(lc.local_map)) {
				return false
			}
			if lc.local_map[sr.id] != core_ir.INVALID_LOCAL {
				return false
			}
			loc := s.locals.items[sr.id]
			if loc.is_mutated || loc.mutated_by_do || loc.is_affine {
				return false
			}
		}
	}
	return true
}

@(private = "file")
bind_shared_ctor_group_fields :: proc(
	lc: ^Lower_Ctx,
	matching: []base.Node_Id,
	target_tag: u32,
	scrut_loc: core_ir.Local_Id,
	scrut_ty: base.Type_Id,
	sp: base.Byte_Span,
	prefix_stmts: ^Dyn_Buf(base.Core_Id),
) {
	s := lc.s
	shared_locs: [16]core_ir.Local_Id
	for arm in matching {
		pat := base.Node_Id(ast.ast_get_data(s.ast_mod, arm).a)
		cd := s.ctor_defs.items[s.node_res[u32(pat)].id]
		pd := ast.ast_get_data(s.ast_mod, pat)
		for raw, idx in ast.ast_get_extra_slice(s.ast_mod, pd.a, pd.b)[1:] {
			sub, fidx := ctor_pat_arg_info(s, cd, base.Node_Id(raw), u32(idx))
			if ast.ast_get_kind(s.ast_mod, sub) == .Pat_Wildcard {
				continue
			}
			lsym := Local_Sym(s.node_res[u32(sub)].id)
			if shared_locs[fidx] == core_ir.INVALID_LOCAL {
				sub_ty := lower_type(lc, s.node_types[u32(sub)])
				sg, _ := core_ir.emit_local_get(lc.b, scrut_loc, scrut_ty, sp)
				fv, _ := core_ir.emit_variant_field(lc.b, sg, target_tag, fidx, sub_ty, sp)
				bind := emit_bind_local_sym(lc, lsym, fv, sp)
				_, _ = buf_push(prefix_stmts, lc.scratch, bind)
				shared_locs[fidx] = lc.local_map[u32(lsym)]
			} else {
				lc_set_local(lc, u32(lsym), shared_locs[fidx])
			}
		}
	}
}

@(private = "file")
lower_ctor_tag_group :: proc(
	lc: ^Lower_Ctx,
	items: []u32,
	target_tag: u32,
	scrut_loc: core_ir.Local_Id,
	scrut_ty: base.Type_Id,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	matching: Dyn_Buf(base.Node_Id)
	buf_init(&matching)
	defer buf_destroy(&matching, lc.scratch)
	for raw in items[1:] {
		arm := base.Node_Id(raw)
		ad := ast.ast_get_data(s.ast_mod, arm)
		pat := base.Node_Id(ad.a)
		if ast.ast_get_kind(s.ast_mod, pat) != .Pat_Ctor {
			continue
		}
		if u32(s.ctor_defs.items[s.node_res[u32(pat)].id].tag) != target_tag {
			continue
		}
		_, _ = buf_push(&matching, lc.scratch, arm)
		ap := ast.ast_get_extra_slice(s.ast_mod, ad.b, ad.b + 2)
		if base.Node_Id(ap[0]) == base.INVALID_NODE {
			break
		}
	}
	assert(matching.count > 0)
	prefix_stmts: Dyn_Buf(base.Core_Id)
	buf_init(&prefix_stmts)
	defer buf_destroy(&prefix_stmts, lc.scratch)
	shared := can_share_ctor_group_fields(lc, buf_slice(&matching))
	if shared {
		bind_shared_ctor_group_fields(
			lc, buf_slice(&matching), target_tag, scrut_loc, scrut_ty, sp, &prefix_stmts,
		)
	}
	cur := base.INVALID_CORE
	for mi := int(matching.count) - 1; mi >= 0; mi -= 1 {
		ad := ast.ast_get_data(s.ast_mod, matching.items[mi])
		pat := base.Node_Id(ad.a)
		ap := ast.ast_get_extra_slice(s.ast_mod, ad.b, ad.b + 2)
		guard := base.Node_Id(ap[0])
		arm_stmts: Dyn_Buf(base.Core_Id)
		buf_init(&arm_stmts)
		defer buf_destroy(&arm_stmts, lc.scratch)
		if !shared {
			sg, _ := core_ir.emit_local_get(lc.b, scrut_loc, scrut_ty, sp)
			lower_irrefutable_pat_bind(lc, pat, sg, &arm_stmts)
		}
		bc := lower_block(lc, base.Node_Id(ap[1]))
		step := bc
		if guard != base.INVALID_NODE {
			gc := lower_expr(lc, guard)
			step, _ = core_ir.emit_if(lc.b, gc, bc, cur, res_ty, sp)
		}
		if arm_stmts.count > 0 {
			_, _ = buf_push(&arm_stmts, lc.scratch, step)
			step, _ = core_ir.emit_seq(lc.b, buf_slice(&arm_stmts), res_ty, sp)
		}
		cur = step
	}
	if prefix_stmts.count > 0 {
		_, _ = buf_push(&prefix_stmts, lc.scratch, cur)
		cur, _ = core_ir.emit_seq(lc.b, buf_slice(&prefix_stmts), res_ty, sp)
	}
	return cur
}

@(private = "file")
try_lower_flat_ctor_switch :: proc(
	lc: ^Lower_Ctx,
	items: []u32,
	scrut_loc: core_ir.Local_Id,
	scrut_ty: base.Type_Id,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> (base.Core_Id, bool) {
	groups: Dyn_Buf(Tag_Group_Info)
	buf_init(&groups)
	defer buf_destroy(&groups, lc.scratch)
	has_default, is_exhaustive, ok := can_lower_flat_ctor_switch(lc, items, scrut_ty, &groups)
	if !ok {
		return base.INVALID_CORE, false
	}
	s := lc.s
	arms: Dyn_Buf(core_ir.Switch_Tag_Arm)
	buf_init(&arms)
	defer buf_destroy(&arms, lc.scratch)
	for g in buf_slice(&groups) {
		body := lower_ctor_tag_group(lc, items, g.tag, scrut_loc, scrut_ty, res_ty, sp)
		_, _ = buf_push(&arms, lc.scratch, core_ir.Switch_Tag_Arm{tag = g.tag, body = body})
	}
	def_core := base.INVALID_CORE
	if has_default {
		ad := ast.ast_get_data(s.ast_mod, base.Node_Id(items[len(items) - 1]))
		pat := base.Node_Id(ad.a)
		ap := ast.ast_get_extra_slice(s.ast_mod, ad.b, ad.b + 2)
		arm_stmts: Dyn_Buf(base.Core_Id)
		buf_init(&arm_stmts)
		defer buf_destroy(&arm_stmts, lc.scratch)
		sg, _ := core_ir.emit_local_get(lc.b, scrut_loc, scrut_ty, sp)
		lower_irrefutable_pat_bind(lc, pat, sg, &arm_stmts)
		bc := lower_block(lc, base.Node_Id(ap[1]))
		def_core = bc
		if arm_stmts.count > 0 {
			_, _ = buf_push(&arm_stmts, lc.scratch, bc)
			def_core, _ = core_ir.emit_seq(lc.b, buf_slice(&arm_stmts), res_ty, sp)
		}
	} else if !is_exhaustive {
		def_core, _ = core_ir.emit_node(
			lc.b, .Defect_Trap, lc.cty_never,
			core_ir.Core_Node_Data{a = u32(core_ir.Defect_Kind.Unreachable)}, {}, {}, .Pure, sp,
		)
	}
	sg_scrut, _ := core_ir.emit_local_get(lc.b, scrut_loc, scrut_ty, sp)
	sw, _ := core_ir.emit_switch_tag(lc.b, sg_scrut, buf_slice(&arms), def_core, res_ty, sp)
	return sw, true
}

@(private = "file")
lower_opt_match_arm :: proc(
	lc: ^Lower_Ctx,
	arm: base.Node_Id,
	scrut_loc: core_ir.Local_Id,
	scrut_ty: base.Type_Id,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	ad := ast.ast_get_data(lc.s.ast_mod, arm)
	ap := ast.ast_get_extra_slice(lc.s.ast_mod, ad.b, ad.b + 2)
	stmts: Dyn_Buf(base.Core_Id)
	buf_init(&stmts)
	defer buf_destroy(&stmts, lc.scratch)
	sg, _ := core_ir.emit_local_get(lc.b, scrut_loc, scrut_ty, sp)
	lower_irrefutable_pat_bind(lc, base.Node_Id(ad.a), sg, &stmts)
	bc := lower_block(lc, base.Node_Id(ap[1]))
	if stmts.count == 0 {
		return bc
	}
	_, _ = buf_push(&stmts, lc.scratch, bc)
	res, _ := core_ir.emit_seq(lc.b, buf_slice(&stmts), res_ty, sp)
	return res
}

@(private = "file")
try_lower_option_match :: proc(
	lc: ^Lower_Ctx,
	items: []u32,
	scrut_loc: core_ir.Local_Id,
	scrut_ty: base.Type_Id,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> (base.Core_Id, bool) {
	s := lc.s
	if len(items) != 3 {
		return base.INVALID_CORE, false
	}
	if lc.b.types_table.items[u32(unwrap_core_distinct_ty(lc, scrut_ty))].kind != .Option {
		return base.INVALID_CORE, false
	}
	some_arm := base.INVALID_NODE
	none_arm := base.INVALID_NODE
	for raw, idx in items[1:] {
		arm := base.Node_Id(raw)
		ad := ast.ast_get_data(s.ast_mod, arm)
		pat := base.Node_Id(ad.a)
		ap := ast.ast_get_extra_slice(s.ast_mod, ad.b, ad.b + 2)
		if base.Node_Id(ap[0]) != base.INVALID_NODE {
			return base.INVALID_CORE, false
		}
		pk := ast.ast_get_kind(s.ast_mod, pat)
		res := s.node_res[u32(pat)]
		if pk == .Pat_Ctor && res.kind == .Option_Some {
			pd := ast.ast_get_data(s.ast_mod, pat)
			pitems := ast.ast_get_extra_slice(s.ast_mod, pd.a, pd.b)
			if len(pitems) != 2 || !pat_is_simple_var_or_wild(s, base.Node_Id(pitems[1])) {
				return base.INVALID_CORE, false
			}
			some_arm = arm
		} else if (pk == .Pat_Ctor && res.kind == .Option_None) ||
			(idx == 1 && (pk == .Pat_Wildcard || pk == .Pat_Ident)) {
			none_arm = arm
		} else {
			return base.INVALID_CORE, false
		}
	}
	if some_arm == base.INVALID_NODE || none_arm == base.INVALID_NODE {
		return base.INVALID_CORE, false
	}
	sg_cond, _ := core_ir.emit_local_get(lc.b, scrut_loc, scrut_ty, sp)
	is_some, _ := core_ir.emit_node(
		lc.b, .Option_Is_Some, lc.cty_bool, core_ir.Core_Node_Data{a = u32(sg_cond)}, {}, {},
		.Pure, sp,
	)
	then_c := lower_opt_match_arm(lc, some_arm, scrut_loc, scrut_ty, res_ty, sp)
	else_c := lower_opt_match_arm(lc, none_arm, scrut_loc, scrut_ty, res_ty, sp)
	if_c, _ := core_ir.emit_if(lc.b, is_some, then_c, else_c, res_ty, sp)
	return if_c, true
}

@(private = "file")
wrap_match_scrut_bind :: proc(
	lc: ^Lower_Ctx,
	bind_scrut: base.Core_Id,
	body: base.Core_Id,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	if bind_scrut == base.INVALID_CORE {
		return body
	}
	pair := [2]base.Core_Id{bind_scrut, body}
	res, _ := core_ir.emit_seq(lc.b, pair[:], res_ty, sp)
	return res
}

lower_match_expr :: proc(lc: ^Lower_Ctx, node: base.Node_Id) -> base.Core_Id {
	s := lc.s
	d := ast.ast_get_data(s.ast_mod, node)
	sp := ast.ast_get_span(s.ast_mod, node)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	res_ty := lower_type(lc, s.node_types[u32(node)])
	if len(items) == 0 {
		u, _ := core_ir.emit_const_unit(lc.b, lc.cty_unit, sp)
		return u
	}
	scrut_core := lower_expr(lc, base.Node_Id(items[0]))
	scrut_ty := lc.b.types[u32(scrut_core)]
	scrut_loc := core_ir.INVALID_LOCAL
	bind_scrut := base.INVALID_CORE
	if lc.b.ops[u32(scrut_core)] == .Local_Get {
		cand := core_ir.Local_Id(lc.b.data[u32(scrut_core)].a)
		if !lc.b.locals.items[u32(cand)].is_mutated {
			scrut_loc = cand
		}
	}
	if scrut_loc == core_ir.INVALID_LOCAL {
		scrut_loc, _ = core_ir.add_func_local(lc.b, lc.cur_core_fn, core_ir.Core_Local{
			name = make_synth_sym(lc, "__m"), type_id = scrut_ty,
		})
		bind_scrut, _ = core_ir.emit_let_bind(lc.b, scrut_loc, scrut_core, lc.cty_unit, sp)
	}
	if sw, ok := try_lower_flat_ctor_switch(lc, items, scrut_loc, scrut_ty, res_ty, sp); ok {
		return wrap_match_scrut_bind(lc, bind_scrut, sw, res_ty, sp)
	}
	if om, ok := try_lower_option_match(lc, items, scrut_loc, scrut_ty, res_ty, sp); ok {
		return wrap_match_scrut_bind(lc, bind_scrut, om, res_ty, sp)
	}
	lbl := core_ir.Label_Id(lc.synth_idx + 1)
	lc.synth_idx += 1
	stmts: Dyn_Buf(base.Core_Id)
	buf_init(&stmts)
	defer buf_destroy(&stmts, lc.scratch)
	if bind_scrut != base.INVALID_CORE {
		_, _ = buf_push(&stmts, lc.scratch, bind_scrut)
	}
	for raw in items[1:] {
		ad := ast.ast_get_data(s.ast_mod, base.Node_Id(raw))
		ap := ast.ast_get_extra_slice(s.ast_mod, ad.b, ad.b + 2)
		arm_check := lower_match_arm_step(
			lc, base.Node_Id(ad.a), base.Node_Id(ap[0]), base.Node_Id(ap[1]),
			scrut_loc, scrut_ty, lbl, sp,
		)
		_, _ = buf_push(&stmts, lc.scratch, arm_check)
	}
	trap, _ := core_ir.emit_node(
		lc.b, .Defect_Trap, lc.cty_never,
		core_ir.Core_Node_Data{a = u32(core_ir.Defect_Kind.Unreachable)}, {}, {}, .Pure, sp,
	)
	_, _ = buf_push(&stmts, lc.scratch, trap)
	body_seq, _ := core_ir.emit_seq(lc.b, buf_slice(&stmts), res_ty, sp)
	blk, _ := core_ir.emit_node(
		lc.b, .Labeled_Block, res_ty,
		core_ir.Core_Node_Data{a = u32(lbl), b = u32(body_seq)}, {}, {}, .Pure, sp,
	)
	return blk
}

reset_pat_locals :: proc(lc: ^Lower_Ctx, pat: base.Node_Id) {
	if pat == base.INVALID_NODE {
		return
	}
	s := lc.s
	k := ast.ast_get_kind(s.ast_mod, pat)
	d := ast.ast_get_data(s.ast_mod, pat)
	switch k {
	case .Pat_Ident:
		res := s.node_res[u32(pat)]
		if res.kind == .Local && res.id < u32(len(lc.local_map)) {
			lc.local_map[res.id] = core_ir.INVALID_LOCAL
		}
	case .Pat_Or:
		reset_pat_locals(lc, base.Node_Id(d.a))
		reset_pat_locals(lc, base.Node_Id(d.b))
	case .Pat_Record_Field:
		reset_pat_locals(lc, base.Node_Id(d.b))
	case .Pat_Ctor, .Pat_Record, .Pat_Tuple, .Pat_List:
		items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
		start := 1 if k == .Pat_Ctor else 0
		for raw in items[start:] {
			reset_pat_locals(lc, base.Node_Id(raw))
		}
	case .Pat_List_Rest:
		reset_pat_locals(lc, base.Node_Id(d.a))
	case .Invalid, .Error, .Module, .Import_Decl, .Attr, .Macro_Invoke, .Fn_Decl, .Type_Decl,
		.Effect_Decl, .Handler_Decl, .Binding_Decl, .Field_Decl, .Ctor_Decl, .Fn_Sig, .Type_Alias,
		.Type_Distinct, .Type_Ability, .Type_Record, .Type_Struct, .Type_Variant, .Type_Opaque,
		.Lit_Int,
		.Lit_Float, .Lit_Bool, .Lit_String, .Lit_Unit, .String_Interp, .Format_Part, .Ident_Lower,
		.Ident_Upper, .Wildcard, .Field_Accessor, .Unary_Op, .Binary_Op, .Assign, .Bind_Pattern,
		.Field_Access, .Index_Access, .Call, .Named_Arg, .Record_Lit, .Record_Field,
		.Record_Spread, .Tuple_Lit, .List_Lit, .Map_Lit, .Map_Entry, .Range_Expr, .Block,
		.If_Expr, .Match_Expr, .Match_Arm, .For_Expr, .While_Expr, .Loop_Expr, .Break_Stmt,
		.Continue_Stmt, .Return_Stmt, .Defer_Stmt, .Use_Bind, .Use_Expr, .Use_Handle, .Lambda,
		.Do_Block, .Handle_Expr, .Handler_Clause, .Value_Clause, .Path_Expr, .Typed_Expr,
		.Paren_Expr, .Pat_Wildcard, .Pat_Lit_Int, .Pat_Lit_Float, .Pat_Lit_Bool, .Pat_Lit_String,
		.Pat_Unit, .Ty_Named, .Ty_Var, .Ty_Fn, .Ty_Tuple, .Ty_Unit, .Ty_Record, .Ty_Record_Field,
		.Ty_Effect_Row, .Ty_Effect_Entry, .Ty_Fail_Set, .Ty_Error_Union, .Ty_Constraint, .Param,
		.Type_Param:
	}
}

lower_match_arm_step :: proc(
	lc: ^Lower_Ctx,
	pat: base.Node_Id,
	guard: base.Node_Id,
	body_node: base.Node_Id,
	scrut_loc: core_ir.Local_Id,
	scrut_ty: base.Type_Id,
	lbl: core_ir.Label_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	if pat != base.INVALID_NODE && ast.ast_get_kind(lc.s.ast_mod, pat) == .Pat_Or {
		d := ast.ast_get_data(lc.s.ast_mod, pat)
		s1 := lower_match_arm_step(lc, base.Node_Id(d.a), guard, body_node, scrut_loc, scrut_ty, lbl, sp)
		reset_pat_locals(lc, base.Node_Id(d.a))
		s2 := lower_match_arm_step(lc, base.Node_Id(d.b), guard, body_node, scrut_loc, scrut_ty, lbl, sp)
		pair := [2]base.Core_Id{s1, s2}
		res, _ := core_ir.emit_seq(lc.b, pair[:], lc.cty_unit, sp)
		return res
	}
	cond := build_pat_cond(lc, pat, scrut_loc, scrut_ty, sp)
	inner: Dyn_Buf(base.Core_Id)
	buf_init(&inner, 8)
	defer buf_destroy(&inner, lc.scratch)
	sg, _ := core_ir.emit_local_get(lc.b, scrut_loc, scrut_ty, sp)
	lower_irrefutable_pat_bind(lc, pat, sg, &inner)
	bc := lower_block(lc, body_node)
	brk, _ := core_ir.emit_node(
		lc.b, .Labeled_Break, lc.cty_never,
		core_ir.Core_Node_Data{a = u32(lbl), b = u32(bc)}, {}, {}, .Pure, sp,
	)
	if guard != base.INVALID_NODE {
		gc := lower_expr(lc, guard)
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
