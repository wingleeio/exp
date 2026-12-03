package sema

import "core:strconv"
import "exp:ast"
import "exp:base"
import "exp:core_ir"

emit_unit :: proc(lc: ^Lower_Ctx, sp: base.Byte_Span) -> base.Core_Id {
	id, _ := core_ir.emit_const_unit(lc.b, lc.cty_unit, sp)
	return id
}

lower_block :: proc(lc: ^Lower_Ctx, node: base.Node_Id) -> base.Core_Id {
	if node == base.INVALID_NODE {
		return emit_unit(lc, {})
	}
	s := lc.s
	if ast.ast_get_kind(s.ast_mod, node) != .Block {
		return lower_expr(lc, node)
	}
	d := ast.ast_get_data(s.ast_mod, node)
	sp := ast.ast_get_span(s.ast_mod, node)
	stmts := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	if len(stmts) == 0 {
		return emit_unit(lc, sp)
	}
	return lower_stmt_slice(lc, d.a, d.b, sp)
}

lower_stmt_slice :: proc(
	lc: ^Lower_Ctx,
	start: u32,
	end: u32,
	sp: base.Byte_Span,
) -> base.Core_Id {
	if start >= end {
		return emit_unit(lc, sp)
	}
	s := lc.s
	stmts := ast.ast_get_extra_slice(s.ast_mod, start, end)
	out: Dyn_Buf(base.Core_Id)
	buf_init(&out, end - start + 2)
	defer buf_destroy(&out, lc.scratch)
	for raw, rel in stmts {
		idx := start + u32(rel)
		st := base.Node_Id(raw)
		k := ast.ast_get_kind(s.ast_mod, st)
		if k == .Defer_Stmt {
			cleanup := lower_expr(lc, base.Node_Id(ast.ast_get_data(s.ast_mod, st).a))
			lc.tail_barrier += 1
			rest := lower_stmt_slice(lc, idx + 1, end, sp)
			lc.tail_barrier -= 1
			rty := lc.b.types[u32(rest)]
			tf, _ := core_ir.emit_try_finally(lc.b, rest, cleanup, rty, {}, sp)
			_, _ = buf_push(&out, lc.scratch, tf)
			break
		}
		if k == .Use_Expr || k == .Use_Bind || k == .Use_Handle {
			uc := lower_use_stmt_rest(lc, st, idx + 1, end, sp)
			_, _ = buf_push(&out, lc.scratch, uc)
			break
		}
		st_core := lower_stmt(lc, st)
		if k == .Assign || k == .Bind_Pattern {
			aff_locs: Dyn_Buf(Local_Sym)
			buf_init(&aff_locs, 4)
			defer buf_destroy(&aff_locs, lc.scratch)
			collect_stmt_new_affine_locals(lc, st, &aff_locs)
			if aff_locs.count > 0 {
				wc := wrap_stmt_with_affine_drops(lc, st_core, buf_slice(&aff_locs), idx + 1, end, sp)
				_, _ = buf_push(&out, lc.scratch, wc)
				break
			}
		}
		_, _ = buf_push(&out, lc.scratch, st_core)
	}
	if out.count == 0 {
		return emit_unit(lc, sp)
	}
	if out.count == 1 {
		return out.items[0]
	}
	last_ty := lc.b.types[u32(out.items[out.count - 1])]
	seq, _ := core_ir.emit_seq(lc.b, buf_slice(&out), last_ty, sp)
	return seq
}

lower_stmt :: proc(lc: ^Lower_Ctx, node: base.Node_Id) -> base.Core_Id {
	if node == base.INVALID_NODE {
		return emit_unit(lc, {})
	}
	s := lc.s
	k := ast.ast_get_kind(s.ast_mod, node)
	d := ast.ast_get_data(s.ast_mod, node)
	sp := ast.ast_get_span(s.ast_mod, node)
	switch k {
	case .Assign:
		return lower_assign_stmt(lc, node)
	case .Bind_Pattern:
		return lower_bind_pattern_stmt(lc, node)
	case .For_Expr:
		return lower_for_stmt(lc, node)
	case .While_Expr:
		cond := lower_expr(lc, base.Node_Id(d.a))
		body := lower_block(lc, base.Node_Id(d.b))
		res, _ := core_ir.emit_loop_while(lc.b, cond, body, lc.cty_unit, sp)
		return res
	case .Loop_Expr:
		body := lower_block(lc, base.Node_Id(d.a))
		res, _ := core_ir.emit_node(
			lc.b, .Loop_Infinite, lc.cty_unit, core_ir.Core_Node_Data{a = u32(body)}, {}, {}, .Pure, sp,
		)
		return res
	case .Break_Stmt:
		val := base.INVALID_CORE
		if base.Node_Id(d.a) != base.INVALID_NODE {
			val = lower_expr(lc, base.Node_Id(d.a))
		}
		res, _ := core_ir.emit_node(
			lc.b, .Break_Loop, lc.cty_never, core_ir.Core_Node_Data{a = u32(val)}, {}, {}, .Pure, sp,
		)
		return res
	case .Continue_Stmt:
		res, _ := core_ir.emit_node(lc.b, .Continue_Loop, lc.cty_never, {}, {}, {}, .Pure, sp)
		return res
	case .Return_Stmt:
		val := emit_unit(lc, sp)
		if base.Node_Id(d.a) != base.INVALID_NODE {
			val = lower_expr(lc, base.Node_Id(d.a))
		}
		res, _ := core_ir.emit_node(
			lc.b, .Return_Val, lc.cty_never, core_ir.Core_Node_Data{a = u32(val)}, {}, {}, .Pure, sp,
		)
		return res
	case .Invalid, .Error, .Module, .Import_Decl, .Attr, .Macro_Invoke, .Fn_Decl, .Type_Decl,
		.Effect_Decl, .Handler_Decl, .Binding_Decl, .Field_Decl, .Ctor_Decl, .Fn_Sig, .Type_Alias,
		.Type_Distinct, .Type_Ability, .Type_Record, .Type_Struct, .Type_Variant, .Type_Opaque,
		.Lit_Int,
		.Lit_Float, .Lit_Bool, .Lit_String, .Lit_Unit, .String_Interp, .Format_Part, .Ident_Lower,
		.Ident_Upper, .Wildcard, .Field_Accessor, .Unary_Op, .Binary_Op, .Field_Access,
		.Index_Access, .Call, .Named_Arg, .Record_Lit, .Record_Field, .Record_Spread,
		.Tuple_Lit, .List_Lit, .Map_Lit, .Map_Entry, .Range_Expr, .Block, .If_Expr,
		.Match_Expr, .Match_Arm, .Defer_Stmt, .Use_Bind, .Use_Expr, .Use_Handle, .Lambda,
		.Do_Block, .Handle_Expr, .Handler_Clause, .Value_Clause, .Path_Expr, .Typed_Expr,
		.Paren_Expr, .Pat_Wildcard, .Pat_Ident, .Pat_Lit_Int, .Pat_Lit_Float, .Pat_Lit_Bool,
		.Pat_Lit_String, .Pat_Unit, .Pat_Ctor, .Pat_Record, .Pat_Record_Field, .Pat_Tuple,
		.Pat_List, .Pat_List_Rest, .Pat_Or, .Ty_Named, .Ty_Var, .Ty_Fn, .Ty_Tuple, .Ty_Unit,
		.Ty_Record, .Ty_Record_Field, .Ty_Effect_Row, .Ty_Effect_Entry, .Ty_Fail_Set,
		.Ty_Error_Union, .Ty_Constraint, .Param, .Type_Param:
		return lower_expr(lc, node)
	}
	unreachable()
}

@(private = "file")
lower_bind_pattern_stmt :: proc(lc: ^Lower_Ctx, node: base.Node_Id) -> base.Core_Id {
	d := ast.ast_get_data(lc.s.ast_mod, node)
	sp := ast.ast_get_span(lc.s.ast_mod, node)
	val := lower_expr(lc, base.Node_Id(d.b))
	stmts: Dyn_Buf(base.Core_Id)
	buf_init(&stmts, 8)
	defer buf_destroy(&stmts, lc.scratch)
	lower_irrefutable_pat_bind(lc, base.Node_Id(d.a), val, &stmts)
	if stmts.count == 0 {
		u := emit_unit(lc, sp)
		pair := [2]base.Core_Id{val, u}
		seq, _ := core_ir.emit_seq(lc.b, pair[:], lc.cty_unit, sp)
		return seq
	}
	if stmts.count == 1 {
		return stmts.items[0]
	}
	seq, _ := core_ir.emit_seq(lc.b, buf_slice(&stmts), lc.cty_unit, sp)
	return seq
}

@(private = "file")
lower_assign_stmt :: proc(lc: ^Lower_Ctx, node: base.Node_Id) -> base.Core_Id {
	s := lc.s
	d := ast.ast_get_data(s.ast_mod, node)
	sp := ast.ast_get_span(s.ast_mod, node)
	lhs := base.Node_Id(d.a)
	rhs := base.Node_Id(d.b)
	lk := ast.ast_get_kind(s.ast_mod, lhs)
	if lk == .Ident_Lower || lk == .Typed_Expr {
		val := lower_expr(lc, rhs)
		res := s.node_res[u32(node)]
		if res.kind == .Local {
			lsym := Local_Sym(res.id)
			if res.aux == 1 {
				if (res.flags & NODE_FLAG_AFFINE_OVERWRITE) != 0 {
					return emit_affine_overwrite(lc, lsym, val, sp)
				}
				return emit_write_local_sym(lc, lsym, val, sp)
			}
			return emit_bind_local_sym(lc, lsym, val, sp)
		}
		return emit_unit(lc, sp)
	}
	ares := s.node_res[u32(node)]
	if ares.kind == .Nominal_Field && (ares.flags & NODE_FLAG_MUT_FIELD_SET) != 0 &&
	   lk == .Field_Access {
		ld := ast.ast_get_data(s.ast_mod, lhs)
		obj_c := lower_expr(lc, base.Node_Id(ld.a))
		val := lower_expr(lc, rhs)
		res, _ := core_ir.emit_variant_field_set(lc.b, obj_c, ares.aux, val, lc.cty_unit, sp)
		return res
	}
	if ares.kind == .Method_Fn {
		ld := ast.ast_get_data(s.ast_mod, lhs)
		if lk == .Field_Access {
			obj_c := lower_expr(lc, base.Node_Id(ld.a))
			val := lower_expr(lc, rhs)
			ca := [2]base.Core_Id{obj_c, val}
			return emit_call_sema_fn(lc, Fn_Def_Id(ares.id), ca[:], lc.cty_unit, {}, sp)
		}
		if lk == .Index_Access {
			coll_c := lower_expr(lc, base.Node_Id(ld.a))
			idx_c := lower_expr(lc, base.Node_Id(ld.b))
			val := lower_expr(lc, rhs)
			ca := [3]base.Core_Id{coll_c, idx_c, val}
			return emit_call_sema_fn(lc, Fn_Def_Id(ares.id), ca[:], lc.cty_unit, {}, sp)
		}
	}
	if lk == .Field_Access {
		return lower_field_assign(lc, lhs, rhs, sp)
	}
	if lk == .Index_Access {
		return lower_index_assign(lc, lhs, rhs, sp)
	}
	_ = lower_expr(lc, rhs)
	return emit_unit(lc, sp)
}

@(private = "file")
Place_Step :: struct {
	node:     base.Node_Id,
	is_index: bool,
	fname:    base.Str_Id,
	idx_node: base.Node_Id,
	idx_loc:  core_ir.Local_Id,
	idx_ty:   base.Type_Id,
	obj_sema: base.Type_Id,
	obj_ty:   base.Type_Id,
	res_ty:   base.Type_Id,
}

@(private = "file")
read_place_step :: proc(
	lc: ^Lower_Ctx,
	obj_core: base.Core_Id,
	st: Place_Step,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	if !st.is_index {
		if st.obj_sema != base.INVALID_TYPE && s.tp.kinds.items[u32(st.obj_sema)] == .Variant {
			td := s.type_defs.items[s.tp.a.items[u32(st.obj_sema)]]
			cd := s.ctor_defs.items[td.ctors_start]
			for f := u32(0); f < u32(cd.fields_len); f += 1 {
				if s.field_defs.items[cd.fields_start + f].name == st.fname {
					vf, _ := core_ir.emit_variant_field(lc.b, obj_core, u32(cd.tag), f, st.res_ty, sp)
					return vf
				}
			}
		}
		slot := find_record_field_slot(s, st.obj_sema, st.fname)
		rg, _ := core_ir.emit_record_get(lc.b, obj_core, st.fname, slot, st.res_ty, sp)
		return rg
	}
	idx_c, _ := core_ir.emit_local_get(lc.b, st.idx_loc, st.idx_ty, sp)
	ok := s.tp.kinds.items[u32(st.obj_sema)] if st.obj_sema != base.INVALID_TYPE else .Invalid
	if ok == .Vector {
		return emit_vector_op(lc, .Get, {obj_core, idx_c}, st.res_ty, sp)
	}
	if ok == .Map {
		if lc.b.types_table.items[u32(st.res_ty)].kind != .Option {
			mg, _ := core_ir.emit_node(
				lc.b, .Map_Get, st.res_ty, core_ir.Core_Node_Data{a = u32(obj_core), b = u32(idx_c)},
				{}, {}, .Pure, sp,
			)
			return mg
		}
		opt_ty, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{kind = .Option, elem_type = st.res_ty})
		mg, _ := core_ir.emit_node(
			lc.b, .Map_Get, opt_ty, core_ir.Core_Node_Data{a = u32(obj_core), b = u32(idx_c)},
			{}, {}, .Pure, sp,
		)
		unw, _ := core_ir.emit_node(
			lc.b, .Option_Unwrap, st.res_ty, core_ir.Core_Node_Data{a = u32(mg)}, {}, {}, .Pure, sp,
		)
		return unw
	}
	lg, _ := core_ir.emit_node(
		lc.b, .List_Get, st.res_ty, core_ir.Core_Node_Data{a = u32(obj_core), b = u32(idx_c)},
		{}, {}, .Pure, sp,
	)
	return lg
}

@(private = "file")
update_place_step :: proc(
	lc: ^Lower_Ctx,
	obj_core: base.Core_Id,
	st: Place_Step,
	val: base.Core_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	if !st.is_index {
		if st.obj_sema != base.INVALID_TYPE && s.tp.kinds.items[u32(st.obj_sema)] == .Variant {
			td := s.type_defs.items[s.tp.a.items[u32(st.obj_sema)]]
			if td.is_single_ctor_rec {
				return lower_single_ctor_field_update(
					lc, td, st.obj_sema, obj_core, st.obj_ty, st.fname, val, sp,
				)
			}
		}
		slot := find_record_field_slot(s, st.obj_sema, st.fname)
		upds := [1]core_ir.Record_Field_Update{{name = st.fname, field_index = slot, value = val}}
		upd, _ := core_ir.emit_record_update(lc.b, obj_core, upds[:], st.obj_ty, {}, sp)
		return upd
	}
	idx_c, _ := core_ir.emit_local_get(lc.b, st.idx_loc, st.idx_ty, sp)
	ok := s.tp.kinds.items[u32(st.obj_sema)] if st.obj_sema != base.INVALID_TYPE else .Invalid
	if ok == .Vector {
		return emit_vector_op(lc, .Set, {obj_core, idx_c, val}, st.obj_ty, sp)
	}
	if ok == .Map {
		ex := [3]u32{u32(obj_core), u32(idx_c), u32(val)}
		es, _ := core_ir.push_extra(lc.b, ex[:])
		upd, _ := core_ir.emit_node(
			lc.b, .Map_Set, st.obj_ty, core_ir.Core_Node_Data{a = es}, {}, {}, .Pure, sp,
		)
		return upd
	}
	upd, _ := core_ir.emit_list_set(lc.b, obj_core, idx_c, val, st.obj_ty, {}, sp)
	return upd
}

@(private = "file")
find_innermost_mut_step :: proc(s: ^Sema, steps: []Place_Step) -> (int, u32) {
	for i := len(steps) - 1; i >= 0; i -= 1 {
		st := steps[i]
		if st.is_index || st.obj_sema == base.INVALID_TYPE ||
		   s.tp.kinds.items[u32(st.obj_sema)] != .Variant {
			continue
		}
		td := s.type_defs.items[s.tp.a.items[u32(st.obj_sema)]]
		if !td.is_single_ctor_rec || !td.has_mut_fields || td.ctors_len != 1 {
			continue
		}
		cd := s.ctor_defs.items[td.ctors_start]
		for f := u32(0); f < u32(cd.fields_len); f += 1 {
			cf := s.field_defs.items[cd.fields_start + f]
			if cf.name == st.fname && cf.is_mut {
				return i, f
			}
		}
	}
	return -1, 0
}

@(private = "file")
lower_nested_place_assign :: proc(
	lc: ^Lower_Ctx,
	lhs: base.Node_Id,
	rhs: base.Node_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	steps: Dyn_Buf(Place_Step)
	buf_init(&steps, 8)
	defer buf_destroy(&steps, lc.scratch)
	cur := lhs
	for cur != base.INVALID_NODE {
		k := ast.ast_get_kind(s.ast_mod, cur)
		if k != .Field_Access && k != .Index_Access {
			break
		}
		d := ast.ast_get_data(s.ast_mod, cur)
		parent := base.Node_Id(d.a)
		p_sema := resolve_type_root(&s.tp, s.node_types[u32(parent)])
		_, _ = buf_push(&steps, lc.scratch, Place_Step{
			node = cur, is_index = k == .Index_Access,
			fname = map_ast_str(s, base.Str_Id(d.b)) if k == .Field_Access else base.INVALID_STR,
			idx_node = base.Node_Id(d.b) if k == .Index_Access else base.INVALID_NODE,
			obj_sema = p_sema, obj_ty = lower_type(lc, p_sema),
			res_ty = lower_type(lc, s.node_types[u32(cur)]),
		})
		cur = parent
	}
	n := steps.count
	for i := u32(0); i < n / 2; i += 1 {
		steps.items[i], steps.items[n - 1 - i] = steps.items[n - 1 - i], steps.items[i]
	}
	stmts: Dyn_Buf(base.Core_Id)
	buf_init(&stmts, 16)
	defer buf_destroy(&stmts, lc.scratch)
	obj_locs: Dyn_Buf(core_ir.Local_Id)
	buf_init(&obj_locs, 8)
	defer buf_destroy(&obj_locs, lc.scratch)
	for i := u32(0); i < n; i += 1 {
		if steps.items[i].is_index {
			idx_n := steps.items[i].idx_node
			ity := lower_type(lc, s.node_types[u32(idx_n)])
			steps.items[i].idx_ty = ity
			steps.items[i].idx_loc = make_temp_local(lc, ity, lower_expr(lc, idx_n), sp, &stmts)
		}
		_, _ = buf_push(&obj_locs, lc.scratch, core_ir.INVALID_LOCAL)
	}
	obj_locs.items[0] = make_temp_local(lc, steps.items[0].obj_ty, lower_expr(lc, cur), sp, &stmts)
	for i := u32(0); i + 1 < n; i += 1 {
		prev := emit_local_get_or_unit(lc, obj_locs.items[i], steps.items[i].obj_ty, sp)
		nxt := read_place_step(lc, prev, steps.items[i], sp)
		obj_locs.items[i + 1] = make_temp_local(lc, steps.items[i].res_ty, nxt, sp, &stmts)
	}
	val := lower_expr(lc, rhs)
	mut_idx, mut_f := find_innermost_mut_step(s, buf_slice(&steps))
	stop_i := mut_idx + 1 if mut_idx >= 0 else 0
	for i := int(n) - 1; i >= stop_i; i -= 1 {
		base_c := emit_local_get_or_unit(lc, obj_locs.items[i], steps.items[i].obj_ty, sp)
		val = update_place_step(lc, base_c, steps.items[i], val, sp)
	}
	if mut_idx >= 0 {
		m_obj := emit_local_get_or_unit(lc, obj_locs.items[mut_idx], steps.items[mut_idx].obj_ty, sp)
		ms, _ := core_ir.emit_variant_field_set(lc.b, m_obj, mut_f, val, lc.cty_unit, sp)
		_, _ = buf_push(&stmts, lc.scratch, ms)
	} else {
		_, _ = buf_push(&stmts, lc.scratch, write_back_root(lc, cur, val, sp))
	}
	res, _ := core_ir.emit_seq(lc.b, buf_slice(&stmts), lc.cty_unit, sp)
	return res
}

@(private = "file")
emit_local_get_or_unit :: proc(
	lc: ^Lower_Ctx,
	loc: core_ir.Local_Id,
	ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	g, _ := core_ir.emit_local_get(lc.b, loc, ty, sp)
	return g
}

@(private = "file")
write_back_root :: proc(
	lc: ^Lower_Ctx,
	root: base.Node_Id,
	val: base.Core_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	if ast.ast_get_kind(lc.s.ast_mod, root) == .Ident_Lower &&
		lc.s.node_res[u32(root)].kind == .Local {
		return emit_write_local_sym(lc, Local_Sym(lc.s.node_res[u32(root)].id), val, sp)
	}
	return val
}

@(private = "file")
lower_field_assign :: proc(
	lc: ^Lower_Ctx,
	lhs: base.Node_Id,
	rhs: base.Node_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	ld := ast.ast_get_data(s.ast_mod, lhs)
	base_node := base.Node_Id(ld.a)
	bk := ast.ast_get_kind(s.ast_mod, base_node)
	if bk == .Field_Access || bk == .Index_Access {
		return lower_nested_place_assign(lc, lhs, rhs, sp)
	}
	fname := map_ast_str(s, base.Str_Id(ld.b))
	val := lower_expr(lc, rhs)
	base_sema_ty := resolve_type_root(&s.tp, s.node_types[u32(base_node)])
	base_core_ty := lower_type(lc, base_sema_ty)
	base_core := lower_expr(lc, base_node)
	updated := base_core
	if base_sema_ty != base.INVALID_TYPE && s.tp.kinds.items[u32(base_sema_ty)] == .Variant {
		td := s.type_defs.items[s.tp.a.items[u32(base_sema_ty)]]
		if td.is_single_ctor_rec {
			updated = lower_single_ctor_field_update(
				lc, td, base_sema_ty, base_core, base_core_ty, fname, val, sp,
			)
		}
	} else {
		slot := find_record_field_slot(s, base_sema_ty, fname)
		upds := [1]core_ir.Record_Field_Update{{name = fname, field_index = slot, value = val}}
		updated, _ = core_ir.emit_record_update(lc.b, base_core, upds[:], base_core_ty, {}, sp)
	}
	return write_back_root(lc, base_node, updated, sp)
}

@(private = "file")
lower_single_ctor_field_update :: proc(
	lc: ^Lower_Ctx,
	td: Type_Def,
	var_sema_ty: base.Type_Id,
	base_core: base.Core_Id,
	var_ty: base.Type_Id,
	fname: base.Str_Id,
	val: base.Core_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	cd := s.ctor_defs.items[td.ctors_start]
	targs := get_nominal_args(&s.tp, var_sema_ty)
	stmts: Dyn_Buf(base.Core_Id)
	buf_init(&stmts, 4)
	defer buf_destroy(&stmts, lc.scratch)
	tmp := make_temp_local(lc, var_ty, base_core, sp, &stmts)
	args: Dyn_Buf(base.Core_Id)
	buf_init(&args, u32(cd.fields_len))
	defer buf_destroy(&args, lc.scratch)
	for f := u32(0); f < u32(cd.fields_len); f += 1 {
		cf := s.field_defs.items[cd.fields_start + f]
		if cf.name == fname {
			_, _ = buf_push(&args, lc.scratch, val)
		} else {
			g, _ := core_ir.emit_local_get(lc.b, tmp, var_ty, sp)
			rft := subst_gen_args(s, cf.type_id, targs) if len(targs) > 0 else cf.type_id
			ft := lower_type(lc, rft)
			fv, _ := core_ir.emit_variant_field(lc.b, g, u32(cd.tag), f, ft, sp)
			_, _ = buf_push(&args, lc.scratch, fv)
		}
	}
	vnew, _ := core_ir.emit_variant_new(lc.b, u32(cd.tag), buf_slice(&args), var_ty, sp)
	_, _ = buf_push(&stmts, lc.scratch, vnew)
	res, _ := core_ir.emit_seq(lc.b, buf_slice(&stmts), var_ty, sp)
	return res
}

@(private = "file")
lower_index_assign :: proc(
	lc: ^Lower_Ctx,
	lhs: base.Node_Id,
	rhs: base.Node_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	ld := ast.ast_get_data(s.ast_mod, lhs)
	obj_node := base.Node_Id(ld.a)
	ok_k := ast.ast_get_kind(s.ast_mod, obj_node)
	if ok_k == .Field_Access || ok_k == .Index_Access {
		return lower_nested_place_assign(lc, lhs, rhs, sp)
	}
	idx_node := base.Node_Id(ld.b)
	obj_sema_ty := resolve_type_root(&s.tp, s.node_types[u32(obj_node)])
	obj_core_ty := lower_type(lc, obj_sema_ty)
	obj_core := lower_expr(lc, obj_node)
	idx_core := lower_expr(lc, idx_node)
	val_core := lower_expr(lc, rhs)
	ok := s.tp.kinds.items[u32(obj_sema_ty)] if obj_sema_ty != base.INVALID_TYPE else .Invalid
	if ok == .Vector {
		upd := emit_vector_op(lc, .Set, {obj_core, idx_core, val_core}, obj_core_ty, sp)
		return write_back_root(lc, obj_node, upd, sp)
	}
	if ok == .Map {
		ex := [3]u32{u32(obj_core), u32(idx_core), u32(val_core)}
		es, _ := core_ir.push_extra(lc.b, ex[:])
		upd, _ := core_ir.emit_node(
			lc.b, .Map_Set, obj_core_ty, core_ir.Core_Node_Data{a = es}, {}, {}, .Pure, sp,
		)
		return write_back_root(lc, obj_node, upd, sp)
	}
	upd, _ := core_ir.emit_list_set(lc.b, obj_core, idx_core, val_core, obj_core_ty, {}, sp)
	return write_back_root(lc, obj_node, upd, sp)
}

@(private = "file")
lower_for_stmt :: proc(lc: ^Lower_Ctx, node: base.Node_Id) -> base.Core_Id {
	s := lc.s
	d := ast.ast_get_data(s.ast_mod, node)
	sp := ast.ast_get_span(s.ast_mod, node)
	pat := base.Node_Id(d.a)
	pair := ast.ast_get_extra_slice(s.ast_mod, d.b, d.b + 2)
	iter_node := base.Node_Id(pair[0])
	body_node := base.Node_Id(pair[1])
	elem_ty := lower_type(lc, s.node_types[u32(pat)])
	iter_loc: core_ir.Local_Id
	need_destructure := false
	if ast.ast_get_kind(s.ast_mod, pat) == .Pat_Ident && s.node_res[u32(pat)].kind == .Local {
		lsym := Local_Sym(s.node_res[u32(pat)].id)
		if !s.locals.items[u32(lsym)].mutated_by_do {
			iter_loc = ensure_local_slot(lc, lsym)
		} else {
			iter_loc, _ = core_ir.add_func_local(lc.b, lc.cur_core_fn, core_ir.Core_Local{
				name = make_synth_sym(lc, "__it"), type_id = elem_ty,
			})
			need_destructure = true
		}
	} else {
		iter_loc, _ = core_ir.add_func_local(lc.b, lc.cur_core_fn, core_ir.Core_Local{
			name = make_synth_sym(lc, "__it"), type_id = elem_ty,
		})
		need_destructure = true
	}
	body := lower_block(lc, body_node)
	if need_destructure {
		stmts: Dyn_Buf(base.Core_Id)
		buf_init(&stmts, 8)
		defer buf_destroy(&stmts, lc.scratch)
		g, _ := core_ir.emit_local_get(lc.b, iter_loc, elem_ty, sp)
		lower_irrefutable_pat_bind(lc, pat, g, &stmts)
		_, _ = buf_push(&stmts, lc.scratch, body)
		body, _ = core_ir.emit_seq(lc.b, buf_slice(&stmts), lc.cty_unit, sp)
	}
	if ast.ast_get_kind(s.ast_mod, iter_node) == .Range_Expr {
		rd := ast.ast_get_data(s.ast_mod, iter_node)
		incl := .Is_Inclusive in ast.ast_get_flags(s.ast_mod, iter_node)
		st_c := lower_expr(lc, base.Node_Id(rd.a))
		en_c := lower_expr(lc, base.Node_Id(rd.b))
		res, _ := core_ir.emit_loop_for_range(lc.b, iter_loc, st_c, en_c, body, incl, lc.cty_unit, sp)
		return res
	}
	coll := lower_expr(lc, iter_node)
	res, _ := core_ir.emit_loop_for_each(lc.b, iter_loc, coll, body, lc.cty_unit, sp)
	return res
}

@(private = "file")
lower_range_expr :: proc(lc: ^Lower_Ctx, node: base.Node_Id) -> base.Core_Id {
	d := ast.ast_get_data(lc.s.ast_mod, node)
	sp := ast.ast_get_span(lc.s.ast_mod, node)
	a := lower_expr(lc, base.Node_Id(d.a))
	b := lower_expr(lc, base.Node_Id(d.b))
	ex := [2]u32{u32(a), u32(b)}
	es, _ := core_ir.push_extra(lc.b, ex[:])
	incl := u32(1 if (.Is_Inclusive in ast.ast_get_flags(lc.s.ast_mod, node)) else 0)
	res, _ := core_ir.emit_node(
		lc.b, .Range_New, lc.cty_range, core_ir.Core_Node_Data{a = es, b = incl}, {}, {}, .Pure, sp,
	)
	return res
}

lower_expr :: proc(lc: ^Lower_Ctx, node: base.Node_Id) -> base.Core_Id {
	if node == base.INVALID_NODE || lc.depth >= base.MAX_NESTING_DEPTH {
		return emit_unit(lc, {})
	}
	lc.depth += 1
	defer lc.depth -= 1
	s := lc.s
	k := ast.ast_get_kind(s.ast_mod, node)
	d := ast.ast_get_data(s.ast_mod, node)
	sp := ast.ast_get_span(s.ast_mod, node)
	switch k {
	case .Lit_Unit, .Lit_Bool, .Lit_Int, .Lit_Float, .Lit_String:
		c, _ := try_lower_simple_const(lc, node)
		return c
	case .String_Interp:
		return lower_string_interp(lc, node)
	case .Ident_Lower:
		return lower_ident_lower(lc, node)
	case .Ident_Upper:
		return lower_ident_upper(lc, node)
	case .Field_Accessor:
		return lower_field_accessor_expr(lc, node)
	case .Paren_Expr:
		return lower_expr(lc, base.Node_Id(d.a))
	case .Block:
		return lower_block(lc, node)
	case .Unary_Op:
		return lower_unary_op(lc, node)
	case .Binary_Op:
		return lower_binary_op(lc, node)
	case .Range_Expr:
		return lower_range_expr(lc, node)
	case .Tuple_Lit, .List_Lit:
		return lower_tuple_or_list_lit(lc, node, k == .Tuple_Lit)
	case .Map_Lit:
		return lower_map_lit(lc, node)
	case .Record_Lit:
		return lower_record_lit(lc, node)
	case .Field_Access:
		return lower_field_access(lc, node)
	case .Index_Access:
		return lower_index_access(lc, node)
	case .Call:
		return lower_call_expr(lc, node)
	case .Lambda, .Do_Block:
		return lower_closure_expr(lc, node)
	case .If_Expr:
		return lower_if_expr(lc, node)
	case .Match_Expr:
		return lower_match_expr(lc, node)
	case .Handle_Expr:
		return lower_handle_expr(lc, node)
	case .Invalid, .Error, .Module, .Import_Decl, .Attr, .Macro_Invoke, .Fn_Decl, .Type_Decl,
		.Effect_Decl, .Handler_Decl, .Binding_Decl, .Field_Decl, .Ctor_Decl, .Fn_Sig, .Type_Alias,
		.Type_Distinct, .Type_Ability, .Type_Record, .Type_Struct, .Type_Variant, .Type_Opaque,
		.Format_Part, .Wildcard, .Assign,
		.Bind_Pattern, .Named_Arg, .Record_Field, .Record_Spread, .Map_Entry, .Match_Arm,
		.For_Expr, .While_Expr, .Loop_Expr, .Break_Stmt, .Continue_Stmt, .Return_Stmt, .Defer_Stmt,
		.Use_Bind, .Use_Expr, .Use_Handle, .Handler_Clause, .Value_Clause, .Path_Expr,
		.Typed_Expr, .Pat_Wildcard, .Pat_Ident, .Pat_Lit_Int, .Pat_Lit_Float, .Pat_Lit_Bool,
		.Pat_Lit_String, .Pat_Unit, .Pat_Ctor, .Pat_Record, .Pat_Record_Field, .Pat_Tuple,
		.Pat_List, .Pat_List_Rest, .Pat_Or, .Ty_Named, .Ty_Var, .Ty_Fn, .Ty_Tuple, .Ty_Unit,
		.Ty_Record, .Ty_Record_Field, .Ty_Effect_Row, .Ty_Effect_Entry, .Ty_Fail_Set,
		.Ty_Error_Union, .Ty_Constraint, .Param, .Type_Param:
		return emit_unit(lc, sp)
	}
	return emit_unit(lc, sp)
}

@(private = "file")
intern_format_spec :: proc(lc: ^Lower_Ctx, spec_idx: u32) -> (base.Str_Id, bool) {
	spec := ast.ast_get_fmt_spec(lc.s.ast_mod, spec_idx)
	buf: [32]u8
	pos := 0
	if spec.align != 0 {
		if spec.fill != 0 {
			buf[pos] = spec.fill
			pos += 1
		}
		buf[pos] = spec.align
		pos += 1
	}
	if spec.sign != 0 {
		buf[pos] = spec.sign
		pos += 1
	}
	if spec.align == 0 && spec.fill == '0' {
		buf[pos] = '0'
		pos += 1
	}
	if spec.width > 0 {
		w_txt, _ := strconv.write_uint(buf[pos:], u64(spec.width), 10)
		pos += len(w_txt)
	}
	if spec.precision != ast.FORMAT_PRECISION_NONE {
		buf[pos] = '.'
		pos += 1
		p_txt, _ := strconv.write_uint(buf[pos:], u64(spec.precision), 10)
		pos += len(p_txt)
	}
	if spec.kind != 0 {
		buf[pos] = spec.kind
		pos += 1
	}
	if pos == 0 {
		return base.INVALID_STR, false
	}
	sym, ok := base.intern_string(lc.s.interner, string(buf[:pos]))
	return sym, ok
}

@(private = "file")
lower_string_interp :: proc(lc: ^Lower_Ctx, node: base.Node_Id) -> base.Core_Id {
	s := lc.s
	d := ast.ast_get_data(s.ast_mod, node)
	sp := ast.ast_get_span(s.ast_mod, node)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	parts: Dyn_Buf(base.Core_Id)
	buf_init(&parts, u32(len(items)))
	defer buf_destroy(&parts, lc.scratch)
	for raw in items {
		p := base.Node_Id(raw)
		pk := ast.ast_get_kind(s.ast_mod, p)
		psp := ast.ast_get_span(s.ast_mod, p)
		if pk == .Lit_String {
			cs, _ := core_ir.emit_const_string(lc.b, lc.cty_string, get_ast_string_lit(s, p), psp)
			_, _ = buf_push(&parts, lc.scratch, cs)
		} else if pk == .Format_Part {
			fd := ast.ast_get_data(s.ast_mod, p)
			en := base.Node_Id(fd.b)
			val := lower_expr(lc, en)
			spec_sym := base.INVALID_STR
			has_spec := false
			if fd.a != ast.EXTRA_NONE {
				spec_sym, has_spec = intern_format_spec(lc, fd.a)
			}
			if !has_spec {
				sv := emit_show_for_expr(lc, s.node_types[u32(en)], val, psp)
				_, _ = buf_push(&parts, lc.scratch, sv)
			} else {
				f_id, _ := core_ir.emit_node(
					lc.b, .String_Format, lc.cty_string,
					core_ir.Core_Node_Data{a = u32(val), b = u32(spec_sym)}, {}, {}, .Pure, psp,
				)
				_, _ = buf_push(&parts, lc.scratch, f_id)
			}
		} else {
			val := lower_expr(lc, p)
			sv := emit_show_for_expr(lc, s.node_types[u32(p)], val, psp)
			_, _ = buf_push(&parts, lc.scratch, sv)
		}
	}
	if parts.count == 0 {
		cs, _ := core_ir.emit_const_string(lc.b, lc.cty_string, "", sp)
		return cs
	}
	if parts.count == 1 {
		return parts.items[0]
	}
	ex: Dyn_Buf(u32)
	buf_init(&ex, parts.count)
	defer buf_destroy(&ex, lc.scratch)
	for c in buf_slice(&parts) {
		_, _ = buf_push(&ex, lc.scratch, u32(c))
	}
	es, _ := core_ir.push_extra(lc.b, buf_slice(&ex))
	res, _ := core_ir.emit_node(
		lc.b, .String_Concat, lc.cty_string, core_ir.Core_Node_Data{a = es, b = parts.count},
		{}, {}, .Pure, sp,
	)
	return res
}

emit_show_for_expr :: proc(
	lc: ^Lower_Ctx,
	sema_ty: base.Type_Id,
	val: base.Core_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	if sema_ty != base.INVALID_TYPE {
		rt := resolve_type_root(&s.tp, sema_ty)
		k := s.tp.kinds.items[u32(rt)]
		if k == .Prim_String {
			return val
		}
		if k == .Variant || k == .Distinct || (k == .Record && s.tp.b.items[u32(rt)] != 0) {
			td_id := Type_Def_Id(s.tp.b.items[u32(rt)] if k == .Record else s.tp.a.items[u32(rt)])
			if mfn, ok := find_method_on_type(s, td_id, s.prelude.s_show); ok {
				args := [1]base.Core_Id{val}
				return emit_call_sema_fn(lc, mfn, args[:], lc.cty_string, {}, sp)
			}
		}
	}
	sv, _ := core_ir.emit_node(
		lc.b, .Show_Value, lc.cty_string, core_ir.Core_Node_Data{a = u32(val)}, {}, {}, .Pure, sp,
	)
	return sv
}

@(private = "file")
lower_ident_lower :: proc(lc: ^Lower_Ctx, node: base.Node_Id) -> base.Core_Id {
	s := lc.s
	sp := ast.ast_get_span(s.ast_mod, node)
	res := s.node_res[u32(node)]
	ty := lower_type(lc, s.node_types[u32(node)])
	switch res.kind {
	case .Local:
		if (res.flags & NODE_FLAG_AFFINE_MOVE) != 0 {
			return emit_affine_move_read(lc, Local_Sym(res.id), sp)
		}
		return emit_read_local_sym(lc, Local_Sym(res.id), sp)
	case .Bind:
		gid := lc.bind_def_to_core[res.id]
		g, _ := core_ir.emit_node(
			lc.b, .Global_Ref, ty, core_ir.Core_Node_Data{a = u32(gid)}, {}, {}, .Pure, sp,
		)
		return g
	case .Fn:
		if (res.flags & NODE_FLAG_EXTERN_VAL) != 0 {
			return emit_call_sema_fn(lc, Fn_Def_Id(res.id), nil, ty, {}, sp)
		}
		cfn := lc.fn_def_to_core[res.id]
		f, _ := core_ir.emit_node(
			lc.b, .Fn_Ref, ty, core_ir.Core_Node_Data{a = u32(cfn)}, {}, {}, .Pure, sp,
		)
		return f
	case .Prelude_Fn:
		return enqueue_prelude_fn_ref(lc, Prelude_Fn_Kind(res.id), s.node_types[u32(node)], sp)
	case .None, .Ctor, .Option_Some, .Option_None, .Distinct_Ctor, .Named_Record_Ctor,
		.Prelude_Static, .Prelude_Method, .Record_Field, .Tuple_Field, .Nominal_Field,
		.Method_Fn, .Ability_Method, .Ufcs_Fn, .Import_Module, .Effect_Op, .Handler_Ctor,
		.Type_Ref:
		return emit_unit(lc, sp)
	}
	return emit_unit(lc, sp)
}

@(private = "file")
lower_ident_upper :: proc(lc: ^Lower_Ctx, node: base.Node_Id) -> base.Core_Id {
	s := lc.s
	sp := ast.ast_get_span(s.ast_mod, node)
	res := s.node_res[u32(node)]
	ty := lower_type(lc, s.node_types[u32(node)])
	if res.kind == .Option_None {
		id, _ := core_ir.emit_node(lc.b, .Option_None, ty, {}, {}, {}, .Pure, sp)
		return id
	}
	if res.kind == .Ctor {
		cd := s.ctor_defs.items[res.id]
		id, _ := core_ir.emit_variant_new(lc.b, u32(cd.tag), nil, ty, sp)
		return id
	}
	if res.kind == .Fn {
		if (res.flags & NODE_FLAG_EXTERN_VAL) != 0 {
			return emit_call_sema_fn(lc, Fn_Def_Id(res.id), nil, ty, {}, sp)
		}
		cfn := lc.fn_def_to_core[res.id]
		id, _ := core_ir.emit_node(
			lc.b, .Fn_Ref, ty, core_ir.Core_Node_Data{a = u32(cfn)}, {}, {}, .Pure, sp,
		)
		return id
	}
	if res.kind == .Handler_Ctor {
		return lower_handler_new_from_def(lc, Hdl_Def_Id(res.id), nil, nil, nil, sp)
	}
	return emit_unit(lc, sp)
}

@(private = "file")
lower_unary_op :: proc(lc: ^Lower_Ctx, node: base.Node_Id) -> base.Core_Id {
	s := lc.s
	d := ast.ast_get_data(s.ast_mod, node)
	sp := ast.ast_get_span(s.ast_mod, node)
	op := ast.Op_Kind(d.b)
	operand := lower_expr(lc, base.Node_Id(d.a))
	res_ty := lower_type(lc, s.node_types[u32(node)])
	res := s.node_res[u32(node)]
	if (res.flags & NODE_FLAG_CUSTOM_OP) != 0 && (res.kind == .Fn || res.kind == .Method_Fn) {
		args := [1]base.Core_Id{operand}
		return emit_call_sema_fn(lc, Fn_Def_Id(res.id), args[:], res_ty, {}, sp)
	}
	cop: core_ir.Core_Unary_Op = .Neg_Float if core_type_kind(lc, res_ty) == .Float else .Neg_Int
	if op == .Not {
		cop = .Not_Bool
	} else if op == .Bit_Not {
		cop = .Bit_Not
	}
	id, _ := core_ir.emit_unary(lc.b, cop, operand, res_ty, sp)
	return id
}

@(private = "file")
lower_custom_binop :: proc(
	lc: ^Lower_Ctx,
	fn_id: Fn_Def_Id,
	op: ast.Op_Kind,
	lv: base.Core_Id,
	rv: base.Core_Id,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	args := [2]base.Core_Id{lv, rv}
	if op == .Neq {
		eq := emit_call_sema_fn(lc, fn_id, args[:], lc.cty_bool, {}, sp)
		neq, _ := core_ir.emit_unary(lc.b, .Not_Bool, eq, lc.cty_bool, sp)
		return neq
	}
	if op == .Lt || op == .Lte || op == .Gt || op == .Gte {
		cmp := emit_call_sema_fn(lc, fn_id, args[:], lc.cty_int, {}, sp)
		zero, _ := core_ir.emit_const_int(lc.b, lc.cty_int, 0, sp)
		cop: core_ir.Core_Bin_Op = .Lt_Int
		if op == .Lte {
			cop = .Lte_Int
		} else if op == .Gt {
			cop = .Gt_Int
		} else if op == .Gte {
			cop = .Gte_Int
		}
		res, _ := core_ir.emit_binary(lc.b, cop, cmp, zero, lc.cty_bool, sp)
		return res
	}
	return emit_call_sema_fn(lc, fn_id, args[:], res_ty, {}, sp)
}

@(private = "file")
extract_str_len_recv :: proc(s: ^Sema, n: base.Node_Id) -> (base.Node_Id, bool) {
	if ast.ast_get_kind(s.ast_mod, n) != .Call {
		return base.INVALID_NODE, false
	}
	r := s.node_res[u32(n)]
	if r.kind != .Prelude_Method {
		return base.INVALID_NODE, false
	}
	pmk := Prelude_Method_Kind(r.id)
	if pmk != .Str_Len && pmk != .Str_Len_Chars && pmk != .Str_Len_Bytes {
		return base.INVALID_NODE, false
	}
	cd := ast.ast_get_data(s.ast_mod, n)
	items := ast.ast_get_extra_slice(s.ast_mod, cd.a, cd.b)
	if len(items) != 1 {
		return base.INVALID_NODE, false
	}
	callee := base.Node_Id(items[0])
	if ast.ast_get_kind(s.ast_mod, callee) != .Field_Access {
		return base.INVALID_NODE, false
	}
	return base.Node_Id(ast.ast_get_data(s.ast_mod, callee).a), true
}

@(private = "file")
try_lower_str_len_zero_cmp :: proc(
	lc: ^Lower_Ctx,
	op: ast.Op_Kind,
	ln, rn: base.Node_Id,
	sp: base.Byte_Span,
) -> (base.Core_Id, bool) {
	s := lc.s
	recv := base.INVALID_NODE
	want_empty := false
	matched := false
	if ast.ast_get_kind(s.ast_mod, rn) == .Lit_Int && get_ast_int_val(s, rn) == 0 {
		if r, ok := extract_str_len_recv(s, ln); ok {
			if op == .Eq || op == .Lte {
				recv, want_empty, matched = r, true, true
			} else if op == .Neq || op == .Gt {
				recv, want_empty, matched = r, false, true
			}
		}
	} else if ast.ast_get_kind(s.ast_mod, ln) == .Lit_Int && get_ast_int_val(s, ln) == 0 {
		if r, ok := extract_str_len_recv(s, rn); ok {
			if op == .Eq || op == .Gte {
				recv, want_empty, matched = r, true, true
			} else if op == .Neq || op == .Lt {
				recv, want_empty, matched = r, false, true
			}
		}
	}
	if !matched {
		return base.INVALID_CORE, false
	}
	args := [1]base.Core_Id{lower_expr(lc, recv)}
	is_e := emit_string_op(lc, .Is_Empty, args[:], lc.cty_bool, sp)
	if want_empty {
		return is_e, true
	}
	neg, _ := core_ir.emit_unary(lc.b, .Not_Bool, is_e, lc.cty_bool, sp)
	return neg, true
}

@(private = "file")
lower_binary_op :: proc(lc: ^Lower_Ctx, node: base.Node_Id) -> base.Core_Id {
	s := lc.s
	d := ast.ast_get_data(s.ast_mod, node)
	sp := ast.ast_get_span(s.ast_mod, node)
	op := ast.Op_Kind(d.a)
	pair := ast.ast_get_extra_slice(s.ast_mod, d.b, d.b + 2)
	ln, rn := base.Node_Id(pair[0]), base.Node_Id(pair[1])
	res := s.node_res[u32(node)]
	if (res.flags & NODE_FLAG_CUSTOM_OP) == 0 {
		if cid, ok := try_lower_str_len_zero_cmp(lc, op, ln, rn, sp); ok {
			return cid
		}
	}
	lv := lower_expr(lc, ln)
	rv := lower_expr(lc, rn)
	res_ty := lower_type(lc, s.node_types[u32(node)])
	if (res.flags & NODE_FLAG_CUSTOM_OP) != 0 && (res.kind == .Fn || res.kind == .Method_Fn) {
		return lower_custom_binop(lc, Fn_Def_Id(res.id), op, lv, rv, res_ty, sp)
	}
	lty := lc.b.types[u32(lv)]
	if op == .Concat {
		l_sema := resolve_type_root(&s.tp, s.node_types[u32(ln)])
		if l_sema != base.INVALID_TYPE && s.tp.kinds.items[u32(l_sema)] == .List {
			id, _ := core_ir.emit_node(
				lc.b, .List_Concat, res_ty, core_ir.Core_Node_Data{a = u32(lv), b = u32(rv)},
				{}, {}, .Pure, sp,
			)
			return id
		}
		ex := [2]u32{u32(lv), u32(rv)}
		es, _ := core_ir.push_extra(lc.b, ex[:])
		id, _ := core_ir.emit_node(
			lc.b, .String_Concat, lc.cty_string, core_ir.Core_Node_Data{a = es, b = 2}, {}, {}, .Pure, sp,
		)
		return id
	}
	if op == .Eq || op == .Neq {
		lk := core_type_kind(lc, lty)
		if lk == .Opaque_Extern {
			eq_id, _ := core_ir.emit_binary(lc.b, .Ref_Eq, lv, rv, lc.cty_bool, sp)
			if op == .Neq {
				neq, _ := core_ir.emit_unary(lc.b, .Not_Bool, eq_id, lc.cty_bool, sp)
				return neq
			}
			return eq_id
		}
		if lk == .Int || lk == .Float || lk == .Bool {
			cop: core_ir.Core_Bin_Op = .Eq_Prim if op == .Eq else .Neq_Prim
			id, _ := core_ir.emit_binary(lc.b, cop, lv, rv, lc.cty_bool, sp)
			return id
		}
		eq_id, _ := core_ir.emit_node(
			lc.b, .Eq_Value, lc.cty_bool, core_ir.Core_Node_Data{a = u32(lv), b = u32(rv)},
			{}, {}, .Pure, sp,
		)
		if op == .Neq {
			neq, _ := core_ir.emit_unary(lc.b, .Not_Bool, eq_id, lc.cty_bool, sp)
			return neq
		}
		return eq_id
	}
	return lower_binary_op_core(lc, op, lv, rv, lty, res_ty, sp)
}

@(private = "file")
lower_binary_op_core :: proc(
	lc: ^Lower_Ctx,
	op: ast.Op_Kind,
	lv: base.Core_Id,
	rv: base.Core_Id,
	lty: base.Type_Id,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	lk := core_type_kind(lc, lty)
	is_f := lk == .Float
	is_s := lk == .String
	cop: core_ir.Core_Bin_Op = .Add_Int
	switch op {
	case .Add:
		cop = .Add_Float if is_f else .Add_Int
	case .Sub:
		cop = .Sub_Float if is_f else .Sub_Int
	case .Mul:
		cop = .Mul_Float if is_f else .Mul_Int
	case .Div:
		cop = .Div_Float if is_f else .Div_Int
	case .Mod:
		cop = .Rem_Float if is_f else .Rem_Int
	case .Add_Wrap:
		cop = .Add_Wrap
	case .Sub_Wrap:
		cop = .Sub_Wrap
	case .Mul_Wrap:
		cop = .Mul_Wrap
	case .Bit_Or:
		cop = .Bit_Or
	case .Bit_Xor:
		cop = .Bit_Xor
	case .Bit_And:
		cop = .Bit_And
	case .Shl:
		cop = .Shl
	case .Shr:
		cop = .Shr
	case .Ushr:
		cop = .Ushr
	case .And:
		cop = .And_Bool
	case .Or:
		cop = .Or_Bool
	case .Lt, .Lte, .Gt, .Gte:
		return lower_ord_bin_op(lc, op, lv, rv, is_f, is_s, lk == .Int, sp)
	case .Not, .Eq, .Neq, .Concat, .Range_Half, .Range_Closed, .Neg, .Bit_Not:
		unreachable()
	}
	id, _ := core_ir.emit_binary(lc.b, cop, lv, rv, res_ty, sp)
	return id
}

@(private = "file")
lower_ord_bin_op :: proc(
	lc: ^Lower_Ctx,
	op: ast.Op_Kind,
	lv: base.Core_Id,
	rv: base.Core_Id,
	is_f: bool,
	is_s: bool,
	is_i: bool,
	sp: base.Byte_Span,
) -> base.Core_Id {
	if is_i || is_f || is_s {
		cop: core_ir.Core_Bin_Op
		if op == .Lt {
			cop = .Lt_Float if is_f else (.Lt_Str if is_s else .Lt_Int)
		} else if op == .Lte {
			cop = .Lte_Float if is_f else (.Lte_Str if is_s else .Lte_Int)
		} else if op == .Gt {
			cop = .Gt_Float if is_f else (.Gt_Str if is_s else .Gt_Int)
		} else {
			cop = .Gte_Float if is_f else (.Gte_Str if is_s else .Gte_Int)
		}
		id, _ := core_ir.emit_binary(lc.b, cop, lv, rv, lc.cty_bool, sp)
		return id
	}
	cmp, _ := core_ir.emit_node(
		lc.b, .Compare_Value, lc.cty_int, core_ir.Core_Node_Data{a = u32(lv), b = u32(rv)},
		{}, {}, .Pure, sp,
	)
	zero, _ := core_ir.emit_const_int(lc.b, lc.cty_int, 0, sp)
	cop: core_ir.Core_Bin_Op = .Lt_Int
	if op == .Lte {
		cop = .Lte_Int
	} else if op == .Gt {
		cop = .Gt_Int
	} else if op == .Gte {
		cop = .Gte_Int
	}
	id, _ := core_ir.emit_binary(lc.b, cop, cmp, zero, lc.cty_bool, sp)
	return id
}

@(private = "file")
lower_tuple_or_list_lit :: proc(
	lc: ^Lower_Ctx,
	node: base.Node_Id,
	is_tuple: bool,
) -> base.Core_Id {
	s := lc.s
	d := ast.ast_get_data(s.ast_mod, node)
	sp := ast.ast_get_span(s.ast_mod, node)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	ty := lower_type(lc, s.node_types[u32(node)])
	elems: Dyn_Buf(base.Core_Id)
	buf_init(&elems, u32(len(items)))
	defer buf_destroy(&elems, lc.scratch)
	for raw in items {
		_, _ = buf_push(&elems, lc.scratch, lower_expr(lc, base.Node_Id(raw)))
	}
	if is_tuple {
		id, _ := core_ir.emit_tuple_new(lc.b, buf_slice(&elems), ty, sp)
		return id
	}
	id, _ := core_ir.emit_list_new(lc.b, buf_slice(&elems), ty, sp)
	return id
}

@(private = "file")
lower_map_lit :: proc(lc: ^Lower_Ctx, node: base.Node_Id) -> base.Core_Id {
	s := lc.s
	d := ast.ast_get_data(s.ast_mod, node)
	sp := ast.ast_get_span(s.ast_mod, node)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	ty := lower_type(lc, s.node_types[u32(node)])
	ex: Dyn_Buf(u32)
	buf_init(&ex, u32(len(items)) * 2 + 1)
	defer buf_destroy(&ex, lc.scratch)
	_, _ = buf_push(&ex, lc.scratch, u32(base.INVALID_FUNC))
	for raw in items {
		ed := ast.ast_get_data(s.ast_mod, base.Node_Id(raw))
		kv := lower_expr(lc, base.Node_Id(ed.a))
		vv := lower_expr(lc, base.Node_Id(ed.b))
		_, _ = buf_push(&ex, lc.scratch, u32(kv))
		_, _ = buf_push(&ex, lc.scratch, u32(vv))
	}
	es, _ := core_ir.push_extra(lc.b, buf_slice(&ex))
	id, _ := core_ir.emit_node(
		lc.b, .Map_New, ty, core_ir.Core_Node_Data{a = es, b = u32(len(items))}, {}, {}, .Pure, sp,
	)
	return id
}

@(private = "file")
lower_record_lit :: proc(lc: ^Lower_Ctx, node: base.Node_Id) -> base.Core_Id {
	s := lc.s
	d := ast.ast_get_data(s.ast_mod, node)
	sp := ast.ast_get_span(s.ast_mod, node)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	sema_ty := resolve_type_root(&s.tp, s.node_types[u32(node)])
	core_ty := lower_type(lc, sema_ty)
	for raw in items {
		it := base.Node_Id(raw)
		if ast.ast_get_kind(s.ast_mod, it) == .Record_Spread {
			return lower_record_spread_lit(lc, it, items, sema_ty, core_ty, sp)
		}
	}
	if sema_ty != base.INVALID_TYPE && s.tp.kinds.items[u32(sema_ty)] == .Record &&
	   s.tp.b.items[u32(sema_ty)] != 0 {
		td_id := Type_Def_Id(s.tp.b.items[u32(sema_ty)])
		return lower_named_record_with_defaults(lc, td_id, items, core_ty, sp)
	}
	return lower_structural_record_lit(lc, items, sema_ty, core_ty, sp)
}

@(private = "file")
lower_record_spread_lit :: proc(
	lc: ^Lower_Ctx,
	spread: base.Node_Id,
	items: []u32,
	sema_ty: base.Type_Id,
	core_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	base_expr := base.Node_Id(ast.ast_get_data(s.ast_mod, spread).a)
	base_core := lower_expr(lc, base_expr)
	if sema_ty != base.INVALID_TYPE && s.tp.kinds.items[u32(sema_ty)] == .Variant {
		td := s.type_defs.items[s.tp.a.items[u32(sema_ty)]]
		if td.is_single_ctor_rec {
			return lower_single_ctor_spread_lit(lc, td, sema_ty, base_core, items, core_ty, sp)
		}
	}
	upds: Dyn_Buf(core_ir.Record_Field_Update)
	buf_init(&upds, u32(len(items)))
	defer buf_destroy(&upds, lc.scratch)
	for raw in items {
		it := base.Node_Id(raw)
		if ast.ast_get_kind(s.ast_mod, it) != .Record_Field {
			continue
		}
		fd := ast.ast_get_data(s.ast_mod, it)
		fname := map_ast_str(s, base.Str_Id(fd.a))
		val := lower_expr(lc, base.Node_Id(fd.b))
		slot := find_record_field_slot(s, sema_ty, fname)
		_, _ = buf_push(&upds, lc.scratch, core_ir.Record_Field_Update{
			name = fname, field_index = slot, value = val,
		})
	}
	id, _ := core_ir.emit_record_update(lc.b, base_core, buf_slice(&upds), core_ty, {}, sp)
	return id
}

@(private = "file")
lower_single_ctor_spread_lit :: proc(
	lc: ^Lower_Ctx,
	td: Type_Def,
	var_sema_ty: base.Type_Id,
	base_core: base.Core_Id,
	items: []u32,
	var_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	cd := s.ctor_defs.items[td.ctors_start]
	targs := get_nominal_args(&s.tp, var_sema_ty)
	stmts: Dyn_Buf(base.Core_Id)
	buf_init(&stmts, 4)
	defer buf_destroy(&stmts, lc.scratch)
	tmp := make_temp_local(lc, var_ty, base_core, sp, &stmts)
	args: Dyn_Buf(base.Core_Id)
	buf_init(&args, u32(cd.fields_len))
	defer buf_destroy(&args, lc.scratch)
	for f := u32(0); f < u32(cd.fields_len); f += 1 {
		cf := s.field_defs.items[cd.fields_start + f]
		found := false
		for raw in items {
			it := base.Node_Id(raw)
			if ast.ast_get_kind(s.ast_mod, it) != .Record_Field {
				continue
			}
			fd := ast.ast_get_data(s.ast_mod, it)
			if map_ast_str(s, base.Str_Id(fd.a)) == cf.name {
				_, _ = buf_push(&args, lc.scratch, lower_expr(lc, base.Node_Id(fd.b)))
				found = true
				break
			}
		}
		if !found {
			g, _ := core_ir.emit_local_get(lc.b, tmp, var_ty, sp)
			rft := subst_gen_args(s, cf.type_id, targs) if len(targs) > 0 else cf.type_id
			fv, _ := core_ir.emit_variant_field(lc.b, g, u32(cd.tag), f, lower_type(lc, rft), sp)
			_, _ = buf_push(&args, lc.scratch, fv)
		}
	}
	vnew, _ := core_ir.emit_variant_new(lc.b, u32(cd.tag), buf_slice(&args), var_ty, sp)
	_, _ = buf_push(&stmts, lc.scratch, vnew)
	res, _ := core_ir.emit_seq(lc.b, buf_slice(&stmts), var_ty, sp)
	return res
}

lower_named_record_with_defaults :: proc(
	lc: ^Lower_Ctx,
	td_id: Type_Def_Id,
	items: []u32,
	core_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	td := s.type_defs.items[u32(td_id)]
	order: Dyn_Buf(u32)
	buf_init(&order, u32(td.fields_len))
	defer buf_destroy(&order, lc.scratch)
	sort_field_def_indices(lc, td, &order)
	vals: Dyn_Buf(base.Core_Id)
	buf_init(&vals, u32(td.fields_len))
	defer buf_destroy(&vals, lc.scratch)
	ctd := lc.b.types_table.items[u32(core_ty)]
	for f, pos in buf_slice(&order) {
		fd := s.field_defs.items[td.fields_start + f]
		if ctd.kind == .Record && u32(ctd.fields_len) == u32(td.fields_len) {
			assert(lc.b.fields_table.items[ctd.fields_start + u32(pos)].name == fd.name)
		}
		provided := base.INVALID_NODE
		for raw in items {
			it := base.Node_Id(raw)
			ik := ast.ast_get_kind(s.ast_mod, it)
			if ik == .Record_Field || ik == .Named_Arg {
				id := ast.ast_get_data(s.ast_mod, it)
				if map_ast_str(s, base.Str_Id(id.a)) == fd.name {
					provided = base.Node_Id(id.b)
					break
				}
			}
		}
		if provided != base.INVALID_NODE {
			_, _ = buf_push(&vals, lc.scratch, lower_expr(lc, provided))
		} else if fd.default_node != base.INVALID_NODE || fd.has_default {
			_, _ = buf_push(&vals, lc.scratch, emit_field_default_val(lc, td, fd, sp))
		} else {
			ft := lower_type(lc, fd.type_id)
			none_id, _ := core_ir.emit_node(lc.b, .Option_None, ft, {}, {}, {}, .Pure, sp)
			_, _ = buf_push(&vals, lc.scratch, none_id)
		}
	}
	id, _ := core_ir.emit_record_new(lc.b, buf_slice(&vals), core_ty, sp)
	return id
}

@(private = "file")
lower_structural_record_lit :: proc(
	lc: ^Lower_Ctx,
	items: []u32,
	sema_ty: base.Type_Id,
	core_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	if sema_ty == base.INVALID_TYPE || s.tp.kinds.items[u32(sema_ty)] != .Record {
		id, _ := core_ir.emit_record_new(lc.b, nil, core_ty, sp)
		return id
	}
	row_id := resolve_row_root(&s.tp, base.Row_Id(s.tp.a.items[u32(sema_ty)]))
	entries: Dyn_Buf(Row_Entry)
	buf_init(&entries, 64)
	defer buf_destroy(&entries, lc.scratch)
	_, _, _ = flatten_row(&s.uc, row_id, &entries)
	vals: Dyn_Buf(base.Core_Id)
	buf_init(&vals, entries.count)
	defer buf_destroy(&vals, lc.scratch)
	for e in buf_slice(&entries) {
		val_id := emit_unit(lc, sp)
		occ_seen: u16 = 0
		for raw in items {
			it := base.Node_Id(raw)
			if ast.ast_get_kind(s.ast_mod, it) == .Record_Field {
				fd := ast.ast_get_data(s.ast_mod, it)
				if map_ast_str(s, base.Str_Id(fd.a)) == e.label_sym {
					if occ_seen == e.occ_index {
						val_id = lower_expr(lc, base.Node_Id(fd.b))
						break
					}
					occ_seen += 1
				}
			}
		}
		_, _ = buf_push(&vals, lc.scratch, val_id)
	}
	id, _ := core_ir.emit_record_new(lc.b, buf_slice(&vals), core_ty, sp)
	return id
}

@(private = "file")
lower_field_access :: proc(lc: ^Lower_Ctx, node: base.Node_Id) -> base.Core_Id {
	s := lc.s
	d := ast.ast_get_data(s.ast_mod, node)
	sp := ast.ast_get_span(s.ast_mod, node)
	obj := base.Node_Id(d.a)
	fname := map_ast_str(s, base.Str_Id(d.b))
	res := s.node_res[u32(node)]
	ty := lower_type(lc, s.node_types[u32(node)])
	if res.kind == .Prelude_Static && Prelude_Static_Kind(res.id) == .Float_Pi {
		id, _ := core_ir.emit_const_float(lc.b, lc.cty_float, 3.14159265358979323846, sp)
		return id
	}
	if res.kind == .Bind {
		gid := lc.bind_def_to_core[res.id]
		id, _ := core_ir.emit_node(
			lc.b, .Global_Ref, ty, core_ir.Core_Node_Data{a = u32(gid)}, {}, {}, .Pure, sp,
		)
		return id
	}
	if res.kind == .Fn {
		if (res.flags & NODE_FLAG_EXTERN_VAL) != 0 {
			return emit_call_sema_fn(lc, Fn_Def_Id(res.id), nil, ty, {}, sp)
		}
		cfn := lc.fn_def_to_core[res.id]
		id, _ := core_ir.emit_node(
			lc.b, .Fn_Ref, ty, core_ir.Core_Node_Data{a = u32(cfn)}, {}, {}, .Pure, sp,
		)
		return id
	}
	if res.kind == .Ctor {
		cd := s.ctor_defs.items[res.id]
		id, _ := core_ir.emit_variant_new(lc.b, u32(cd.tag), nil, ty, sp)
		return id
	}
	if res.kind == .Handler_Ctor {
		return lower_handler_new_from_def(lc, Hdl_Def_Id(res.id), nil, nil, nil, sp)
	}
	if (res.flags & NODE_FLAG_BOUND_METHOD) != 0 {
		return lower_bound_method_ref(lc, obj, res, s.node_types[u32(node)], sp)
	}
	obj_core := lower_expr(lc, obj)
	if res.kind == .Method_Fn {
		ca := [1]base.Core_Id{obj_core}
		return emit_call_sema_fn(lc, Fn_Def_Id(res.id), ca[:], ty, {}, sp)
	}
	if res.kind == .Tuple_Field {
		id, _ := core_ir.emit_node(
			lc.b, .Tuple_Get, ty, core_ir.Core_Node_Data{a = u32(obj_core), b = res.id},
			{}, {}, .Pure, sp,
		)
		return id
	}
	if res.kind == .Nominal_Field {
		id, _ := core_ir.emit_variant_field(lc.b, obj_core, 0, res.aux, ty, sp)
		return id
	}
	slot := find_record_field_slot(s, s.node_types[u32(obj)], fname)
	id, _ := core_ir.emit_record_get(lc.b, obj_core, fname, slot, ty, sp)
	return id
}

@(private = "file")
lower_index_access :: proc(lc: ^Lower_Ctx, node: base.Node_Id) -> base.Core_Id {
	s := lc.s
	d := ast.ast_get_data(s.ast_mod, node)
	sp := ast.ast_get_span(s.ast_mod, node)
	obj_node := base.Node_Id(d.a)
	idx_node := base.Node_Id(d.b)
	obj_sema := resolve_type_root(&s.tp, s.node_types[u32(obj_node)])
	obj_core := lower_expr(lc, obj_node)
	idx_core := lower_expr(lc, idx_node)
	res_ty := lower_type(lc, s.node_types[u32(node)])
	ires := s.node_res[u32(node)]
	if ires.kind == .Method_Fn {
		ca := [2]base.Core_Id{obj_core, idx_core}
		return emit_call_sema_fn(lc, Fn_Def_Id(ires.id), ca[:], res_ty, {}, sp)
	}
	ok := s.tp.kinds.items[u32(obj_sema)] if obj_sema != base.INVALID_TYPE else .Invalid
	if ok == .Vector {
		return emit_vector_op(lc, .Get, {obj_core, idx_core}, res_ty, sp)
	}
	if ok == .Map {
		if lc.b.types_table.items[u32(res_ty)].kind != .Option {
			mg, _ := core_ir.emit_node(
				lc.b, .Map_Get, res_ty, core_ir.Core_Node_Data{a = u32(obj_core), b = u32(idx_core)},
				{}, {}, .Pure, sp,
			)
			return mg
		}
		opt_ty, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{kind = .Option, elem_type = res_ty})
		mg, _ := core_ir.emit_node(
			lc.b, .Map_Get, opt_ty, core_ir.Core_Node_Data{a = u32(obj_core), b = u32(idx_core)},
			{}, {}, .Pure, sp,
		)
		unw, _ := core_ir.emit_node(
			lc.b, .Option_Unwrap, res_ty, core_ir.Core_Node_Data{a = u32(mg)}, {}, {}, .Pure, sp,
		)
		return unw
	}
	if ok == .Prim_Bytes {
		return emit_bytes_op(lc, .Get, {obj_core, idx_core}, res_ty, sp)
	}
	id, _ := core_ir.emit_node(
		lc.b, .List_Get, res_ty, core_ir.Core_Node_Data{a = u32(obj_core), b = u32(idx_core)},
		{}, {}, .Pure, sp,
	)
	return id
}

@(private = "file")
lower_if_expr :: proc(lc: ^Lower_Ctx, node: base.Node_Id) -> base.Core_Id {
	s := lc.s
	d := ast.ast_get_data(s.ast_mod, node)
	sp := ast.ast_get_span(s.ast_mod, node)
	flags := ast.ast_get_flags(s.ast_mod, node)
	pair := ast.ast_get_extra_slice(s.ast_mod, d.b, d.b + 2)
	cond := lower_expr(lc, base.Node_Id(d.a))
	then_c := lower_block(lc, base.Node_Id(pair[0]))
	else_c := emit_unit(lc, sp)
	if .Has_Else in flags && base.Node_Id(pair[1]) != base.INVALID_NODE {
		else_c = lower_block(lc, base.Node_Id(pair[1]))
	}
	res_ty := lower_type(lc, s.node_types[u32(node)])
	id, _ := core_ir.emit_if(lc.b, cond, then_c, else_c, res_ty, sp)
	return id
}

@(private = "file")
lower_handle_expr :: proc(lc: ^Lower_Ctx, node: base.Node_Id) -> base.Core_Id {
	s := lc.s
	d := ast.ast_get_data(s.ast_mod, node)
	sp := ast.ast_get_span(s.ast_mod, node)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	if len(items) == 0 {
		return emit_unit(lc, sp)
	}
	return lower_handle_plan(lc, s.node_res[u32(node)].id, base.Node_Id(items[0]), 0, 0, false, sp)
}
