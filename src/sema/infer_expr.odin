package sema

import "exp:ast"
import "exp:base"

infer_expr :: proc(s: ^Sema, node: base.Node_Id, expected: base.Type_Id) -> base.Type_Id {
	if node == base.INVALID_NODE {
		return base.INVALID_TYPE
	}
	if s.infer_depth >= base.MAX_NESTING_DEPTH {
		emit_sema_error(
			s, .E0026_Max_Nesting_Depth_Exceeded, ast.ast_get_span(s.ast_mod, node),
			"expression nesting depth exceeded",
		)
		return base.INVALID_TYPE
	}
	s.infer_depth += 1
	ty := infer_expr_inner(s, node, expected)
	s.infer_depth -= 1
	s.node_types[u32(node)] = ty
	return ty
}

@(private = "file")
infer_expr_inner :: proc(s: ^Sema, node: base.Node_Id, expected: base.Type_Id) -> base.Type_Id {
	k := ast.ast_get_kind(s.ast_mod, node)
	d := ast.ast_get_data(s.ast_mod, node)
	switch k {
	case .Lit_Unit, .Lit_Bool, .Lit_Float, .Lit_String, .Lit_Int:
		return infer_lit_expr(s, k)
	case .String_Interp:
		return infer_string_interp(s, node)
	case .Ident_Lower:
		return infer_ident_lower(s, node)
	case .Ident_Upper:
		return infer_ident_upper(s, node, expected)
	case .Field_Accessor:
		return infer_field_accessor(s, node)
	case .Paren_Expr:
		inner := base.Node_Id(d.a)
		t := infer_expr(s, inner, expected)
		s.node_esc[u32(node)] = s.node_esc[u32(inner)]
		return t
	case .Block:
		return infer_block(s, node, expected)
	case .Unary_Op:
		return infer_unary_op(s, node, expected)
	case .Binary_Op:
		return infer_binary_op(s, node, expected)
	case .Range_Expr:
		return infer_range_expr(s, node)
	case .Tuple_Lit:
		return infer_tuple_lit(s, node, expected)
	case .List_Lit:
		return infer_list_lit(s, node, expected)
	case .Map_Lit:
		return infer_map_lit(s, node, expected)
	case .Record_Lit:
		return infer_record_lit(s, node, expected)
	case .Field_Access:
		return infer_field_access(s, node, expected)
	case .Index_Access:
		return infer_index_access(s, node)
	case .Call:
		return infer_call_expr(s, node, expected)
	case .Lambda:
		return infer_lambda(s, node, expected)
	case .Do_Block:
		return infer_do_block(s, node, expected)
	case .If_Expr:
		return infer_if_expr(s, node, expected)
	case .Match_Expr:
		return infer_match_expr(s, node, expected)
	case .Handle_Expr:
		return infer_handle_expr(s, node, expected)
	case .Return_Stmt, .Break_Stmt, .Continue_Stmt:
		return infer_stmt(s, node, expected)
	case .Invalid, .Error, .Module, .Import_Decl, .Attr, .Macro_Invoke, .Fn_Decl, .Type_Decl,
		.Effect_Decl, .Handler_Decl, .Binding_Decl, .Field_Decl, .Ctor_Decl, .Fn_Sig, .Type_Alias,
		.Type_Distinct, .Type_Ability, .Type_Record, .Type_Struct, .Type_Variant, .Type_Opaque,
		.Format_Part,
		.Wildcard, .Assign, .Bind_Pattern, .Named_Arg, .Record_Field, .Record_Spread, .Map_Entry,
		.Match_Arm, .For_Expr, .While_Expr, .Loop_Expr, .Defer_Stmt, .Use_Bind, .Use_Expr,
		.Use_Handle, .Handler_Clause, .Value_Clause, .Path_Expr, .Typed_Expr, .Pat_Wildcard,
		.Pat_Ident, .Pat_Lit_Int, .Pat_Lit_Float, .Pat_Lit_Bool, .Pat_Lit_String, .Pat_Unit,
		.Pat_Ctor, .Pat_Record, .Pat_Record_Field, .Pat_Tuple, .Pat_List, .Pat_List_Rest,
		.Pat_Or, .Ty_Named, .Ty_Var, .Ty_Fn, .Ty_Tuple, .Ty_Unit, .Ty_Record, .Ty_Record_Field,
		.Ty_Effect_Row, .Ty_Effect_Entry, .Ty_Fail_Set, .Ty_Error_Union, .Ty_Constraint,
		.Param, .Type_Param:
		return base.INVALID_TYPE
	}
	unreachable()
}

@(private = "file")
infer_lit_expr :: proc(s: ^Sema, k: ast.Ast_Kind) -> base.Type_Id {
	if k == .Lit_Unit {
		return TY_UNIT
	}
	if k == .Lit_Bool {
		return TY_BOOL
	}
	if k == .Lit_Float {
		return TY_FLOAT
	}
	if k == .Lit_String {
		return TY_STRING
	}
	v, _ := tp_new_int_lit_poly(&s.tp, s.current_level)
	return v
}

@(private = "file")
infer_string_interp :: proc(s: ^Sema, node: base.Node_Id) -> base.Type_Id {
	d := ast.ast_get_data(s.ast_mod, node)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	for raw in items {
		part := base.Node_Id(raw)
		if ast.ast_get_kind(s.ast_mod, part) == .Format_Part {
			expr := base.Node_Id(ast.ast_get_data(s.ast_mod, part).b)
			ety := infer_expr(s, expr, base.INVALID_TYPE)
			queue_ability_check(s, ety, ABIL_SHOW, ast.ast_get_span(s.ast_mod, expr))
		}
	}
	return TY_STRING
}

@(private = "file")
infer_extern_val_ref :: proc(
	s: ^Sema,
	node: base.Node_Id,
	fn_id: Fn_Def_Id,
	span: base.Byte_Span,
) -> base.Type_Id {
	s.node_res[u32(node)] = Node_Res{
		kind = .Fn, id = u32(fn_id), flags = NODE_FLAG_EXTERN_VAL,
	}
	rfn := instantiate_type(&s.uc, s.fn_defs.items[u32(fn_id)].fn_type, s.current_level)
	rfn = resolve_type_root(&s.tp, rfn)
	if rfn == base.INVALID_TYPE || s.tp.kinds.items[u32(rfn)] != .Fn {
		return base.INVALID_TYPE
	}
	fdesc := get_fn_desc(&s.tp, rfn)
	merge_eff_row_into(s, s.current_eff_row, fdesc.effect_row, span)
	merge_err_row_into(s, s.current_err_row, fdesc.error_row, span)
	return resolve_type_root(&s.tp, fdesc.ret_type)
}

@(private = "file")
infer_ident_lower :: proc(s: ^Sema, node: base.Node_Id) -> base.Type_Id {
	d := ast.ast_get_data(s.ast_mod, node)
	span := ast.ast_get_span(s.ast_mod, node)
	name := map_ast_str(s, base.Str_Id(d.a))
	use_ctx := node_syntax_ctx(s, node)
	if lsym, _, found := find_local_in_scopes(s, name, use_ctx); found {
		loc := &s.locals.items[u32(lsym)]
		loc.used = true
		record_capture_if_outer(s, lsym)
		s.node_res[u32(node)] = Node_Res{kind = .Local, id = u32(lsym)}
		s.node_esc[u32(node)] = loc.esc_node
		return resolve_type_root(&s.tp, loc.type_id)
	}
	if fn_id, found := find_local_fn_def(s, name); found {
		if .Macro in s.fn_defs.items[u32(fn_id)].attrs {
			emit_sema_error(
				s, .E0070_Macro_Called_As_Value, span,
				"macro cannot be used as a runtime value; invoke with '#...'",
			)
			return base.INVALID_TYPE
		}
		if is_extern_val_fn(s, fn_id) {
			return infer_extern_val_ref(s, node, fn_id, span)
		}
		s.node_res[u32(node)] = Node_Res{kind = .Fn, id = u32(fn_id)}
		fd := s.fn_defs.items[u32(fn_id)]
		if s.current_fn != INVALID_FN_DEF && !fd.is_imported &&
			fd.scc_id == s.fn_defs.items[u32(s.current_fn)].scc_id {
			s.fn_defs.items[u32(s.current_fn)].has_recursive_call = true
		}
		if !fd.is_imported && fd.gen_ty_count == 0 && fd.gen_row_count == 0 &&
			row_is_closed_empty(&s.tp, fd.body_err_row) {
			return resolve_type_root(&s.tp, fd.fn_type)
		}
		return instantiate_type(&s.uc, fd.fn_type, s.current_level)
	}
	if bd_id, found := find_local_bind_def(s, name); found {
		s.node_res[u32(node)] = Node_Res{kind = .Bind, id = u32(bd_id)}
		return resolve_type_root(&s.tp, s.bind_defs.items[u32(bd_id)].type_id)
	}
	if imp, found := find_import_by_alias(s, name); found {
		s.node_res[u32(node)] = Node_Res{kind = .Import_Module, id = u32(imp.module_id)}
		return base.INVALID_TYPE
	}
	if pfk := find_prelude_fn(&s.prelude, name); pfk != .None {
		s.node_res[u32(node)] = Node_Res{kind = .Prelude_Fn, id = u32(pfk)}
		return make_prelude_fn_ref_type(s, pfk)
	}
	emit_sema_error(s, .E0029_Unresolved_Name, span, "unresolved identifier")
	return base.INVALID_TYPE
}

@(private = "file")
make_prelude_fn_ref_type :: proc(s: ^Sema, kind: Prelude_Fn_Kind) -> base.Type_Id {
	switch kind {
	case .Show:
		v, _ := tp_new_var(&s.tp, s.current_level)
		_ = tp_add_var_ability(&s.tp, v, ABIL_SHOW)
		p := [1]base.Type_Id{v}
		ft, _ := tp_new_fn(&s.tp, p[:], TY_STRING)
		return ft
	case .Print:
		v, _ := tp_new_var(&s.tp, s.current_level)
		_ = tp_add_var_ability(&s.tp, v, ABIL_SHOW)
		p := [1]base.Type_Id{v}
		ft, _ := tp_new_fn(&s.tp, p[:], TY_UNIT)
		return ft
	case .Panic:
		p := [1]base.Type_Id{TY_STRING}
		ft, _ := tp_new_fn(&s.tp, p[:], TY_NEVER)
		return ft
	case .Assert:
		p := [1]base.Type_Id{TY_BOOL}
		ft, _ := tp_new_fn(&s.tp, p[:], TY_UNIT)
		return ft
	case .Assert_Eq:
		v, _ := tp_new_var(&s.tp, s.current_level)
		_ = tp_add_var_ability(&s.tp, v, ABIL_EQ)
		p := [2]base.Type_Id{v, v}
		ft, _ := tp_new_fn(&s.tp, p[:], TY_UNIT)
		return ft
	case .Ref_Eq:
		v, _ := tp_new_var(&s.tp, s.current_level)
		p := [2]base.Type_Id{v, v}
		ft, _ := tp_new_fn(&s.tp, p[:], TY_BOOL)
		return ft
	case .None, .Test, .Fail, .Escape:
		v, _ := tp_new_var(&s.tp, s.current_level)
		return v
	}
	unreachable()
}

@(private = "file")
infer_ident_upper :: proc(s: ^Sema, node: base.Node_Id, expected: base.Type_Id) -> base.Type_Id {
	d := ast.ast_get_data(s.ast_mod, node)
	span := ast.ast_get_span(s.ast_mod, node)
	name := map_ast_str(s, base.Str_Id(d.a))
	if name == s.prelude.s_none {
		s.node_res[u32(node)] = Node_Res{kind = .Option_None}
		elem, _ := tp_new_var(&s.tp, s.current_level)
		opt, _ := tp_new_option(&s.tp, elem)
		if expected != base.INVALID_TYPE {
			_ = unify_types(&s.uc, opt, expected)
		}
		return resolve_type_root(&s.tp, opt)
	}
	if fn_id, found := find_local_fn_def(s, name); found {
		if .Macro in s.fn_defs.items[u32(fn_id)].attrs {
			emit_sema_error(
				s, .E0070_Macro_Called_As_Value, span,
				"macro cannot be used as a runtime value; invoke with '#...'",
			)
			return base.INVALID_TYPE
		}
		if is_extern_val_fn(s, fn_id) {
			return infer_extern_val_ref(s, node, fn_id, span)
		}
		s.node_res[u32(node)] = Node_Res{kind = .Fn, id = u32(fn_id)}
		fd := s.fn_defs.items[u32(fn_id)]
		if s.current_fn != INVALID_FN_DEF && !fd.is_imported &&
			fd.scc_id == s.fn_defs.items[u32(s.current_fn)].scc_id {
			s.fn_defs.items[u32(s.current_fn)].has_recursive_call = true
		}
		if !fd.is_imported && fd.gen_ty_count == 0 && fd.gen_row_count == 0 &&
			row_is_closed_empty(&s.tp, fd.body_err_row) {
			return resolve_type_root(&s.tp, fd.fn_type)
		}
		return instantiate_type(&s.uc, fd.fn_type, s.current_level)
	}
	if hdl_id, hfound := find_hdl_def(s, name); hfound {
		return infer_handler_ref_expr(s, node, hdl_id, false)
	}
	if cid, ok := resolve_bare_ctor(s, name, expected, span); ok {
		cd := s.ctor_defs.items[u32(cid)]
		if cd.fields_len == 0 {
			s.node_res[u32(node)] = Node_Res{kind = .Ctor, id = u32(cid)}
			return instantiate_zero_arg_ctor_type(s, cd.owner_type)
		}
		emit_sema_error(s, .E0040_Arity_Mismatch, span, "constructor requires arguments")
		return base.INVALID_TYPE
	}
	return base.INVALID_TYPE
}

@(private = "file")
instantiate_zero_arg_ctor_type :: proc(s: ^Sema, td_id: Type_Def_Id) -> base.Type_Id {
	td := s.type_defs.items[u32(td_id)]
	if td.tparams_len == 0 {
		vty, _ := tp_new_nominal(&s.tp, .Variant, td_id, nil)
		return vty
	}
	targs: Dyn_Buf(base.Type_Id)
	buf_init(&targs, u32(td.tparams_len))
	defer buf_destroy(&targs, s.scratch_alloc)
	for i := u16(0); i < td.tparams_len; i += 1 {
		v, _ := tp_new_var(&s.tp, s.current_level)
		_, _ = buf_push(&targs, s.scratch_alloc, v)
	}
	vty, _ := tp_new_nominal(&s.tp, .Variant, td_id, buf_slice(&targs))
	return vty
}

@(private = "file")
infer_field_accessor :: proc(s: ^Sema, node: base.Node_Id) -> base.Type_Id {
	label := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, node).a))
	ft, _ := tp_new_var(&s.tp, s.current_level)
	tail, _ := tp_new_row_var(&s.tp, .Record, s.current_level)
	e := [1]Row_Entry{make_row_entry(s.interner, label, ft)}
	row, _ := tp_new_row(&s.tp, .Record, e[:], tail, s.current_level)
	rec, _ := tp_new_record(&s.tp, row)
	p := [1]base.Type_Id{rec}
	fn_ty, _ := tp_new_fn(&s.tp, p[:], ft)
	s.node_res[u32(node)] = Node_Res{kind = .Record_Field, id = u32(label)}
	return fn_ty
}

@(private = "file")
infer_unary_op :: proc(s: ^Sema, node: base.Node_Id, expected: base.Type_Id) -> base.Type_Id {
	d := ast.ast_get_data(s.ast_mod, node)
	span := ast.ast_get_span(s.ast_mod, node)
	op := ast.Op_Kind(d.b)
	operand := base.Node_Id(d.a)
	switch op {
	case .Not:
		ot := infer_expr(s, operand, TY_BOOL)
		emit_unify_diag(s, unify_types(&s.uc, ot, TY_BOOL), span)
		return TY_BOOL
	case .Bit_Not:
		ot := infer_expr(s, operand, TY_INT)
		emit_unify_diag(s, unify_types(&s.uc, ot, TY_INT), span)
		return TY_INT
	case .Neg:
		ot := resolve_type_root(&s.tp, infer_expr(s, operand, expected))
		if ot == base.INVALID_TYPE {
			return base.INVALID_TYPE
		}
		k := s.tp.kinds.items[u32(ot)]
		if k == .Prim_Int || k == .Prim_Float || k == .Int_Lit_Poly {
			return ot
		}
		if k == .Distinct {
			td := s.type_defs.items[s.tp.a.items[u32(ot)]]
			uk := s.tp.kinds.items[u32(resolve_type_root(&s.tp, td.underlying_type))]
			if uk == .Prim_Int || uk == .Prim_Float {
				return ot
			}
		}
		if k == .Variant || k == .Record {
			td_id := Type_Def_Id(s.tp.b.items[u32(ot)] if k == .Record else s.tp.a.items[u32(ot)])
			if mfn, ok := find_method_on_type(s, td_id, s.prelude.s_neg); ok {
				s.node_res[u32(node)] = Node_Res{kind = .Method_Fn, id = u32(mfn), flags = NODE_FLAG_CUSTOM_OP}
				return ot
			}
		}
		if k == .Var {
			_ = tp_add_var_ability(&s.tp, ot, ABIL_NEG)
			return ot
		}
		emit_sema_error(s, .E0038_Type_Mismatch, span, "unary '-' requires numeric or Neg type")
		return ot
	case .Or, .And, .Eq, .Neq, .Lt, .Lte, .Gt, .Gte, .Concat, .Range_Half, .Range_Closed,
		.Bit_Or, .Bit_Xor, .Bit_And, .Shl, .Shr, .Ushr, .Add, .Sub, .Add_Wrap, .Sub_Wrap, .Mul,
		.Div, .Mod, .Mul_Wrap:
		return base.INVALID_TYPE
	}
	unreachable()
}

@(private = "file")
arith_op_ability :: proc(s: ^Sema, op: ast.Op_Kind) -> (Abil_Def_Id, base.Str_Id, bool) {
	switch op {
	case .Add:
		return ABIL_ADD, s.prelude.s_add, true
	case .Sub:
		return ABIL_SUB, s.prelude.s_sub, true
	case .Mul:
		return ABIL_MUL, s.prelude.s_mul, true
	case .Div:
		return ABIL_DIV, s.prelude.s_div, true
	case .Mod:
		return ABIL_REM, s.prelude.s_rem, true
	case .Or, .And, .Not, .Eq, .Neq, .Lt, .Lte, .Gt, .Gte, .Concat, .Range_Half, .Range_Closed,
		.Bit_Or, .Bit_Xor, .Bit_And, .Shl, .Shr, .Ushr, .Add_Wrap, .Sub_Wrap, .Mul_Wrap, .Neg,
		.Bit_Not:
		return INVALID_ABIL_DEF, base.INVALID_STR, false
	}
	unreachable()
}

@(private = "file")
infer_arith_binop :: proc(
	s: ^Sema,
	node: base.Node_Id,
	op: ast.Op_Kind,
	lhs: base.Node_Id,
	rhs: base.Node_Id,
	expected: base.Type_Id,
	span: base.Byte_Span,
) -> base.Type_Id {
	lt := infer_expr(s, lhs, expected)
	rt := infer_expr(s, rhs, lt)
	u := unify_types(&s.uc, lt, rt)
	if u.err != .Ok {
		emit_unify_diag(s, u, span)
		return resolve_type_root(&s.tp, lt)
	}
	res := resolve_type_root(&s.tp, lt)
	if res == base.INVALID_TYPE {
		return res
	}
	k := s.tp.kinds.items[u32(res)]
	if k == .Prim_Int || k == .Prim_Float || k == .Int_Lit_Poly {
		return res
	}
	if k == .Distinct {
		td := s.type_defs.items[s.tp.a.items[u32(res)]]
		uk := s.tp.kinds.items[u32(resolve_type_root(&s.tp, td.underlying_type))]
		if uk == .Prim_Int || uk == .Prim_Float {
			return res
		}
	}
	if abil, m_sym, ok := arith_op_ability(s, op); ok {
		if k == .Variant || k == .Record {
			td_id := Type_Def_Id(s.tp.b.items[u32(res)] if k == .Record else s.tp.a.items[u32(res)])
			if mfn, mok := find_method_on_type(s, td_id, m_sym); mok {
				s.node_res[u32(node)] = Node_Res{
					kind = .Method_Fn, id = u32(mfn), flags = NODE_FLAG_CUSTOM_OP,
				}
				return res
			}
		}
		if k == .Var {
			_ = tp_add_var_ability(&s.tp, res, abil)
			return res
		}
	}
	emit_sema_error(s, .E0038_Type_Mismatch, span, "invalid operand types for arithmetic operator")
	return res
}

@(private = "file")
try_tag_nominal_cmp_op :: proc(
	s: ^Sema,
	node: base.Node_Id,
	ty: base.Type_Id,
	m_sym: base.Str_Id,
) {
	rt := resolve_type_root(&s.tp, ty)
	if rt == base.INVALID_TYPE {
		return
	}
	k := s.tp.kinds.items[u32(rt)]
	if k == .Variant || k == .Distinct || (k == .Record && s.tp.b.items[u32(rt)] != 0) {
		td_id := Type_Def_Id(s.tp.b.items[u32(rt)] if k == .Record else s.tp.a.items[u32(rt)])
		if mfn, ok := find_method_on_type(s, td_id, m_sym); ok {
			s.node_res[u32(node)] = Node_Res{
				kind = .Method_Fn, id = u32(mfn), flags = NODE_FLAG_CUSTOM_OP,
			}
		}
	}
}

@(private = "file")
infer_binary_op :: proc(s: ^Sema, node: base.Node_Id, expected: base.Type_Id) -> base.Type_Id {
	d := ast.ast_get_data(s.ast_mod, node)
	span := ast.ast_get_span(s.ast_mod, node)
	op := ast.Op_Kind(d.a)
	pair := ast.ast_get_extra_slice(s.ast_mod, d.b, d.b + 2)
	lhs := base.Node_Id(pair[0])
	rhs := base.Node_Id(pair[1])
	switch op {
	case .And, .Or:
		emit_unify_diag(s, unify_types(&s.uc, infer_expr(s, lhs, TY_BOOL), TY_BOOL), span)
		emit_unify_diag(s, unify_types(&s.uc, infer_expr(s, rhs, TY_BOOL), TY_BOOL), span)
		return TY_BOOL
	case .Eq, .Neq:
		lt := infer_expr(s, lhs, base.INVALID_TYPE)
		rt := infer_expr(s, rhs, lt)
		if !is_opaque_subtype(s, lt, rt) && !is_opaque_subtype(s, rt, lt) {
			emit_unify_diag(s, unify_types(&s.uc, lt, rt), span)
		}
		queue_ability_check(s, lt, ABIL_EQ, span)
		try_tag_nominal_cmp_op(s, node, lt, s.prelude.s_eq)
		return TY_BOOL
	case .Lt, .Lte, .Gt, .Gte:
		lt := infer_expr(s, lhs, base.INVALID_TYPE)
		rt := infer_expr(s, rhs, lt)
		emit_unify_diag(s, unify_types(&s.uc, lt, rt), span)
		queue_ability_check(s, lt, ABIL_ORD, span)
		try_tag_nominal_cmp_op(s, node, lt, s.prelude.s_compare)
		return TY_BOOL
	case .Concat:
		lt := resolve_type_root(&s.tp, infer_expr(s, lhs, expected))
		rt := resolve_type_root(&s.tp, infer_expr(s, rhs, lt))
		emit_unify_diag(s, unify_types(&s.uc, lt, rt), span)
		res := resolve_type_root(&s.tp, lt)
		if res != base.INVALID_TYPE {
			rk := s.tp.kinds.items[u32(res)]
			if rk != .Prim_String && rk != .List && rk != .Var {
				emit_sema_error(s, .E0038_Type_Mismatch, span, "'++' requires String or List")
			}
		}
		return res
	case .Bit_Or, .Bit_Xor, .Bit_And, .Shl, .Shr, .Ushr, .Add_Wrap, .Sub_Wrap, .Mul_Wrap:
		lt := infer_expr(s, lhs, TY_INT)
		rt := infer_expr(s, rhs, TY_INT)
		emit_unify_diag(s, unify_types(&s.uc, lt, TY_INT), span)
		emit_unify_diag(s, unify_types(&s.uc, rt, TY_INT), span)
		return TY_INT
	case .Add, .Sub, .Mul, .Div, .Mod:
		return infer_arith_binop(s, node, op, lhs, rhs, expected, span)
	case .Not, .Range_Half, .Range_Closed, .Neg, .Bit_Not:
		return base.INVALID_TYPE
	}
	unreachable()
}

@(private = "file")
infer_range_expr :: proc(s: ^Sema, node: base.Node_Id) -> base.Type_Id {
	d := ast.ast_get_data(s.ast_mod, node)
	span := ast.ast_get_span(s.ast_mod, node)
	emit_unify_diag(s, unify_types(&s.uc, infer_expr(s, base.Node_Id(d.a), TY_INT), TY_INT), span)
	emit_unify_diag(s, unify_types(&s.uc, infer_expr(s, base.Node_Id(d.b), TY_INT), TY_INT), span)
	return TY_RANGE
}

@(private = "file")
infer_tuple_lit :: proc(s: ^Sema, node: base.Node_Id, expected: base.Type_Id) -> base.Type_Id {
	d := ast.ast_get_data(s.ast_mod, node)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	exp_elems: []base.Type_Id = nil
	if expected != base.INVALID_TYPE {
		re := resolve_type_root(&s.tp, expected)
		if re != base.INVALID_TYPE && s.tp.kinds.items[u32(re)] == .Tuple {
			exp_elems = get_tuple_elems(&s.tp, re)
		}
	}
	tys: Dyn_Buf(base.Type_Id)
	buf_init(&tys, 64)
	defer buf_destroy(&tys, s.scratch_alloc)
	for raw, idx in items {
		en := base.Node_Id(raw)
		e_exp := exp_elems[idx] if idx < len(exp_elems) else base.INVALID_TYPE
		et := infer_expr(s, en, e_exp)
		mark_esc_first_class(s, s.node_esc[u32(en)])
		_, _ = buf_push(&tys, s.scratch_alloc, et)
	}
	res, _ := tp_new_tuple(&s.tp, buf_slice(&tys))
	return res
}

@(private = "file")
infer_list_lit :: proc(s: ^Sema, node: base.Node_Id, expected: base.Type_Id) -> base.Type_Id {
	d := ast.ast_get_data(s.ast_mod, node)
	span := ast.ast_get_span(s.ast_mod, node)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	elem_ty, _ := tp_new_var(&s.tp, s.current_level)
	if expected != base.INVALID_TYPE {
		re := resolve_type_root(&s.tp, expected)
		if re != base.INVALID_TYPE && s.tp.kinds.items[u32(re)] == .List {
			elem_ty = base.Type_Id(s.tp.a.items[u32(re)])
		}
	}
	for raw in items {
		en := base.Node_Id(raw)
		et := infer_expr(s, en, elem_ty)
		emit_unify_diag(s, unify_assignable(s, et, elem_ty), ast.ast_get_span(s.ast_mod, en))
		mark_esc_first_class(s, s.node_esc[u32(en)])
	}
	res, _ := tp_new_list(&s.tp, resolve_type_root(&s.tp, elem_ty))
	if expected != base.INVALID_TYPE {
		emit_unify_diag(s, unify_assignable(s, res, expected), span)
	}
	return res
}

@(private = "file")
infer_map_lit :: proc(s: ^Sema, node: base.Node_Id, expected: base.Type_Id) -> base.Type_Id {
	d := ast.ast_get_data(s.ast_mod, node)
	span := ast.ast_get_span(s.ast_mod, node)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	kt, _ := tp_new_var(&s.tp, s.current_level)
	vt, _ := tp_new_var(&s.tp, s.current_level)
	if expected != base.INVALID_TYPE {
		re := resolve_type_root(&s.tp, expected)
		if re != base.INVALID_TYPE && s.tp.kinds.items[u32(re)] == .Map {
			kt = base.Type_Id(s.tp.a.items[u32(re)])
			vt = base.Type_Id(s.tp.b.items[u32(re)])
		}
	}
	for raw in items {
		ed := ast.ast_get_data(s.ast_mod, base.Node_Id(raw))
		kn := base.Node_Id(ed.a)
		vn := base.Node_Id(ed.b)
		emit_unify_diag(s, unify_types(&s.uc, infer_expr(s, kn, kt), kt), ast.ast_get_span(s.ast_mod, kn))
		emit_unify_diag(s, unify_types(&s.uc, infer_expr(s, vn, vt), vt), ast.ast_get_span(s.ast_mod, vn))
		mark_esc_first_class(s, s.node_esc[u32(vn)])
	}
	res, _ := tp_new_map(&s.tp, resolve_type_root(&s.tp, kt), resolve_type_root(&s.tp, vt))
	if len(items) > 0 {
		queue_ability_check(s, kt, ABIL_ORD, span)
	}
	return res
}

@(private = "file")
lookup_named_record_field_ty :: proc(
	s: ^Sema,
	named_ty: base.Type_Id,
	df: Field_Def,
	targs: []base.Type_Id,
) -> base.Type_Id {
	if len(targs) > 0 {
		return subst_gen_args(s, df.type_id, targs)
	}
	if named_ty != base.INVALID_TYPE && s.tp.kinds.items[u32(named_ty)] == .Record {
		row := resolve_row_root(&s.tp, base.Row_Id(s.tp.a.items[u32(named_ty)]))
		for e in get_row_entries(&s.tp, row) {
			if e.label_sym == df.name {
				return e.payload
			}
		}
	}
	return df.type_id
}

infer_record_lit_against_named :: proc(
	s: ^Sema,
	node: base.Node_Id,
	def_id: Type_Def_Id,
	named_ty: base.Type_Id,
	targs: []base.Type_Id = nil,
) -> base.Type_Id {
	d := ast.ast_get_data(s.ast_mod, node)
	span := ast.ast_get_span(s.ast_mod, node)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	td := s.type_defs.items[u32(def_id)]
	rec_esc := new_esc_node(s, .Second_Class)
	s.node_esc[u32(node)] = rec_esc
	seen_mask: u64 = 0
	explicit_mask: u64 = 0
	for raw in items {
		it := base.Node_Id(raw)
		if ast.ast_get_kind(s.ast_mod, it) == .Record_Spread {
			base_node := base.Node_Id(ast.ast_get_data(s.ast_mod, it).a)
			base_ty := infer_expr(s, base_node, named_ty)
			emit_unify_diag(s, unify_types(&s.uc, base_ty, named_ty), ast.ast_get_span(s.ast_mod, base_node))
			add_esc_flow_edge(s, s.node_esc[u32(base_node)], rec_esc)
			seen_mask = max(u64)
			continue
		}
		fd := ast.ast_get_data(s.ast_mod, it)
		fname := map_ast_str(s, base.Str_Id(fd.a))
		val := base.Node_Id(fd.b)
		matched := false
		for f := u32(0); f < u32(td.fields_len); f += 1 {
			df := s.field_defs.items[td.fields_start + f]
			if df.name == fname {
				if f < 64 {
					if (explicit_mask & (u64(1) << f)) != 0 {
						emit_sema_error(
							s, .E0033_Duplicate_Definition, ast.ast_get_span(s.ast_mod, it),
							"duplicate field in record literal",
						)
					}
					explicit_mask |= (u64(1) << f)
					seen_mask |= (u64(1) << f)
				}
				ft := lookup_named_record_field_ty(s, named_ty, df, targs)
				vty := infer_expr(s, val, ft)
				emit_unify_diag(s, unify_assignable(s, vty, ft), ast.ast_get_span(s.ast_mod, val))
				fe := ensure_field_esc(s, rec_esc, fname)
				add_esc_flow_edge(s, s.node_esc[u32(val)], fe)
				matched = true
				break
			}
		}
		if !matched {
			emit_sema_error(s, .E0041_Missing_Record_Field, ast.ast_get_span(s.ast_mod, it), "unknown field")
		}
	}
	for f := u32(0); f < u32(td.fields_len); f += 1 {
		df := s.field_defs.items[td.fields_start + f]
		if !df.has_default && !df.is_opt_auto && (f >= 64 || (seen_mask & (u64(1) << f)) == 0) {
			emit_sema_error(s, .E0041_Missing_Record_Field, span, "missing required field in record")
		}
	}
	s.node_res[u32(node)] = Node_Res{kind = .Named_Record_Ctor, id = u32(def_id)}
	s.node_types[u32(node)] = named_ty
	return named_ty
}

@(private = "file")
infer_single_ctor_spread :: proc(
	s: ^Sema,
	td: Type_Def,
	items: []u32,
	base_ty: base.Type_Id,
) -> base.Type_Id {
	cd := s.ctor_defs.items[td.ctors_start]
	targs := get_nominal_args(&s.tp, base_ty)
	for raw in items {
		it := base.Node_Id(raw)
		if ast.ast_get_kind(s.ast_mod, it) != .Record_Field {
			continue
		}
		fd := ast.ast_get_data(s.ast_mod, it)
		fname := map_ast_str(s, base.Str_Id(fd.a))
		val := base.Node_Id(fd.b)
		found := false
		for f := u32(0); f < u32(cd.fields_len); f += 1 {
			cf := s.field_defs.items[cd.fields_start + f]
			if cf.name == fname {
				ft := subst_gen_args(s, cf.type_id, targs) if len(targs) > 0 else cf.type_id
				vty := infer_expr(s, val, ft)
				sp := ast.ast_get_span(s.ast_mod, val)
				emit_unify_diag(s, unify_assignable(s, vty, ft), sp)
				found = true
				break
			}
		}
		if !found {
			emit_sema_error(
				s, .E0041_Missing_Record_Field, ast.ast_get_span(s.ast_mod, it), "unknown field",
			)
		}
	}
	return base_ty
}

@(private = "file")
infer_record_spread_lit :: proc(
	s: ^Sema,
	node: base.Node_Id,
	items: []u32,
	spread_node: base.Node_Id,
	expected: base.Type_Id,
) -> base.Type_Id {
	span := ast.ast_get_span(s.ast_mod, node)
	base_expr := base.Node_Id(ast.ast_get_data(s.ast_mod, spread_node).a)
	base_ty := resolve_type_root(&s.tp, infer_expr(s, base_expr, expected))
	if base_ty == base.INVALID_TYPE {
		return base.INVALID_TYPE
	}
	bk := s.tp.kinds.items[u32(base_ty)]
	if bk == .Variant {
		td := s.type_defs.items[s.tp.a.items[u32(base_ty)]]
		if td.is_single_ctor_rec {
			return infer_single_ctor_spread(s, td, items, base_ty)
		}
	}
	if bk != .Record {
		emit_sema_error(s, .E0038_Type_Mismatch, span, "spread base must be a record")
		return base_ty
	}
	row_id := resolve_row_root(&s.tp, base.Row_Id(s.tp.a.items[u32(base_ty)]))
	entries: Dyn_Buf(Row_Entry)
	buf_init(&entries, u32(MAX_ROW_LEN))
	defer buf_destroy(&entries, s.scratch_alloc)
	for e in get_row_entries(&s.tp, row_id) {
		_, _ = buf_push(&entries, s.scratch_alloc, e)
	}
	rec_esc := new_esc_node(s, .Second_Class)
	s.node_esc[u32(node)] = rec_esc
	add_esc_flow_edge(s, s.node_esc[u32(base_expr)], rec_esc)
	for raw in items {
		it := base.Node_Id(raw)
		if ast.ast_get_kind(s.ast_mod, it) != .Record_Field {
			continue
		}
		fd := ast.ast_get_data(s.ast_mod, it)
		fname := map_ast_str(s, base.Str_Id(fd.a))
		val := base.Node_Id(fd.b)
		replaced := false
		for i := u32(0); i < entries.count; i += 1 {
			if entries.items[i].label_sym == fname {
				entries.items[i].payload = infer_expr(s, val, entries.items[i].payload)
				replaced = true
				break
			}
		}
		if !replaced {
			vty := infer_expr(s, val, base.INVALID_TYPE)
			_, _ = buf_push(&entries, s.scratch_alloc, make_row_entry(s.interner, fname, vty))
		}
		fe := ensure_field_esc(s, rec_esc, fname)
		add_esc_flow_edge(s, s.node_esc[u32(val)], fe)
	}
	tail := s.tp.row_descs.items[u32(row_id)].tail
	nrow, _ := tp_new_row(&s.tp, .Record, buf_slice(&entries), tail)
	nrec, _ := tp_new_record(&s.tp, nrow, Type_Def_Id(s.tp.b.items[u32(base_ty)]))
	return nrec
}

@(private = "file")
lookup_expected_rec_field :: proc(
	s: ^Sema,
	exp_row: base.Row_Id,
	fname: base.Str_Id,
) -> base.Type_Id {
	if exp_row == base.INVALID_ROW {
		return base.INVALID_TYPE
	}
	for e in get_row_entries(&s.tp, exp_row) {
		if e.label_sym == fname {
			return e.payload
		}
	}
	return base.INVALID_TYPE
}

@(private = "file")
infer_record_lit :: proc(s: ^Sema, node: base.Node_Id, expected: base.Type_Id) -> base.Type_Id {
	d := ast.ast_get_data(s.ast_mod, node)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	for raw in items {
		it := base.Node_Id(raw)
		if ast.ast_get_kind(s.ast_mod, it) == .Record_Spread {
			return infer_record_spread_lit(s, node, items, it, expected)
		}
	}
	exp_row := base.INVALID_ROW
	if expected != base.INVALID_TYPE {
		re := resolve_type_root(&s.tp, expected)
		if re != base.INVALID_TYPE && s.tp.kinds.items[u32(re)] == .Record {
			nd := Type_Def_Id(s.tp.b.items[u32(re)])
			if nd != INVALID_TYPE_DEF {
				return infer_record_lit_against_named(s, node, nd, re)
			}
			exp_row = resolve_row_root(&s.tp, base.Row_Id(s.tp.a.items[u32(re)]))
		}
	}
	rec_esc := new_esc_node(s, .Second_Class)
	s.node_esc[u32(node)] = rec_esc
	entries: Dyn_Buf(Row_Entry)
	buf_init(&entries, u32(MAX_ROW_LEN))
	defer buf_destroy(&entries, s.scratch_alloc)
	for raw in items {
		it := base.Node_Id(raw)
		fd := ast.ast_get_data(s.ast_mod, it)
		fname := map_ast_str(s, base.Str_Id(fd.a))
		val := base.Node_Id(fd.b)
		vty := infer_expr(s, val, lookup_expected_rec_field(s, exp_row, fname))
		fe := ensure_field_esc(s, rec_esc, fname)
		add_esc_flow_edge(s, s.node_esc[u32(val)], fe)
		_, _ = buf_push(&entries, s.scratch_alloc, make_row_entry(s.interner, fname, vty))
	}
	row, _ := tp_new_row(&s.tp, .Record, buf_slice(&entries), base.INVALID_ROW)
	rec, _ := tp_new_record(&s.tp, row)
	return rec
}

parse_tuple_index :: proc(txt: string) -> (u32, bool) {
	if len(txt) == 0 || txt[0] < '0' || txt[0] > '9' {
		return 0, false
	}
	val: u32 = 0
	for ch in transmute([]u8)txt {
		if ch < '0' || ch > '9' {
			return 0, false
		}
		val = val * 10 + u32(ch - '0')
	}
	return val, true
}

@(private = "file")
try_infer_imported_member :: proc(
	s: ^Sema,
	node: base.Node_Id,
	obj: base.Node_Id,
	asym: base.Str_Id,
	fsym: base.Str_Id,
	span: base.Byte_Span,
) -> (base.Type_Id, bool) {
	imp, found := find_import_by_alias(s, asym)
	if !found {
		return base.INVALID_TYPE, false
	}
	s.node_res[u32(obj)] = Node_Res{kind = .Import_Module, id = u32(imp.module_id)}
	if bd, bok := find_imported_bind(s, imp.module_id, fsym); bok {
		s.node_res[u32(node)] = Node_Res{kind = .Bind, id = u32(bd)}
		return resolve_type_root(&s.tp, s.bind_defs.items[u32(bd)].type_id), true
	}
	if fn_id, fok := find_imported_fn(s, imp.module_id, fsym); fok {
		if .Macro in s.fn_defs.items[u32(fn_id)].attrs {
			emit_sema_error(
				s, .E0070_Macro_Called_As_Value, span,
				"macro cannot be used as a runtime value; invoke with '#...'",
			)
			return base.INVALID_TYPE, true
		}
		if is_extern_val_fn(s, fn_id) {
			return infer_extern_val_ref(s, node, fn_id, span), true
		}
		s.node_res[u32(node)] = Node_Res{kind = .Fn, id = u32(fn_id)}
		return instantiate_type(&s.uc, s.fn_defs.items[u32(fn_id)].fn_type, s.current_level), true
	}
	if hdl_id, hok := find_imported_hdl(s, imp.module_id, fsym); hok {
		return infer_handler_ref_expr(s, node, hdl_id, false), true
	}
	if td_id, tok := find_imported_type(s, imp.module_id, fsym); tok {
		s.node_res[u32(node)] = Node_Res{kind = .Type_Ref, id = u32(td_id)}
		return base.INVALID_TYPE, true
	}
	if cid, cnt := find_imported_ctor(s, imp.module_id, fsym); cnt == 1 {
		s.node_res[u32(node)] = Node_Res{kind = .Ctor, id = u32(cid)}
		td_id := s.ctor_defs.items[u32(cid)].owner_type
		return instantiate_zero_arg_ctor_type(s, td_id), true
	} else if cnt > 1 {
		emit_sema_error(
			s, .E0032_Ambiguous_Constructor, span,
			"ambiguous imported constructor; qualify as mod.Type.Ctor",
		)
		return base.INVALID_TYPE, true
	}
	emit_sema_error(s, .E0029_Unresolved_Name, span, "unresolved imported symbol")
	return base.INVALID_TYPE, true
}

@(private = "file")
try_infer_static_field_access :: proc(
	s: ^Sema,
	node: base.Node_Id,
	obj: base.Node_Id,
	fsym: base.Str_Id,
	span: base.Byte_Span,
) -> (base.Type_Id, bool) {
	ok := ast.ast_get_kind(s.ast_mod, obj)
	od := ast.ast_get_data(s.ast_mod, obj)
	if ok == .Ident_Lower {
		if ty, handled := try_infer_imported_member(
			s, node, obj, map_ast_str(s, base.Str_Id(od.a)), fsym, span,
		); handled {
			return ty, true
		}
	}
	if ok == .Field_Access {
		sub_d := ast.ast_get_data(s.ast_mod, obj)
		sub_obj := base.Node_Id(sub_d.a)
		if ast.ast_get_kind(s.ast_mod, sub_obj) == .Ident_Lower {
			asym := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, sub_obj).a))
			if imp, found := find_import_by_alias(s, asym); found {
				tsym := map_ast_str(s, base.Str_Id(sub_d.b))
				if td_id, tok := find_imported_type(s, imp.module_id, tsym); tok {
					if cid, cok := find_ctor_in_type(s, td_id, fsym); cok {
						s.node_res[u32(node)] = Node_Res{kind = .Ctor, id = u32(cid)}
						return instantiate_zero_arg_ctor_type(s, td_id), true
					}
					if sfn, sok := find_static_on_type(s, td_id, fsym); sok && is_extern_val_fn(s, sfn) {
						return infer_extern_val_ref(s, node, sfn, span), true
					}
				}
			}
		}
	}
	if ok == .Ident_Upper {
		tsym := map_ast_str(s, base.Str_Id(od.a))
		if psk := find_prelude_static(&s.prelude, tsym, fsym); psk == .Float_Pi {
			s.node_res[u32(node)] = Node_Res{kind = .Prelude_Static, id = u32(psk)}
			return TY_FLOAT, true
		}
		if td_id, tok := find_local_type_def(s, tsym); tok {
			if cid, cok := find_ctor_in_type(s, td_id, fsym); cok {
				s.node_res[u32(node)] = Node_Res{kind = .Ctor, id = u32(cid)}
				return instantiate_zero_arg_ctor_type(s, td_id), true
			}
			if sfn, sok := find_static_on_type(s, td_id, fsym); sok && is_extern_val_fn(s, sfn) {
				return infer_extern_val_ref(s, node, sfn, span), true
			}
		}
	}
	return base.INVALID_TYPE, false
}

infer_field_access_from_obj :: proc(
	s: ^Sema,
	node: base.Node_Id,
	obj: base.Node_Id,
	obj_ty: base.Type_Id,
	fsym: base.Str_Id,
	span: base.Byte_Span,
) -> base.Type_Id {
	if obj_ty == base.INVALID_TYPE {
		if s.node_res[u32(obj)].kind == .Type_Ref {
			emit_sema_error(s, .E0029_Unresolved_Name, span, "unresolved static member on type")
		}
		return base.INVALID_TYPE
	}
	ok := s.tp.kinds.items[u32(obj_ty)]
	if ok == .Tuple {
		idx, is_num := parse_tuple_index(get_sym_text(s, fsym))
		elems := get_tuple_elems(&s.tp, obj_ty)
		if !is_num || int(idx) >= len(elems) {
			emit_sema_error(s, .E0041_Missing_Record_Field, span, "tuple index out of bounds")
			return base.INVALID_TYPE
		}
		s.node_res[u32(node)] = Node_Res{kind = .Tuple_Field, id = idx}
		return resolve_type_root(&s.tp, elems[idx])
	}
	if ok == .Record {
		s.node_esc[u32(node)] = ensure_field_esc(s, s.node_esc[u32(obj)], fsym)
		return infer_record_field_access(s, node, obj_ty, fsym, span)
	}
	if ok == .Var {
		ft, _ := tp_new_var(&s.tp, s.current_level)
		tail, _ := tp_new_row_var(&s.tp, .Record, s.current_level)
		e := [1]Row_Entry{make_row_entry(s.interner, fsym, ft)}
		row, _ := tp_new_row(&s.tp, .Record, e[:], tail, s.current_level)
		rec, _ := tp_new_record(&s.tp, row)
		emit_unify_diag(s, unify_types(&s.uc, obj_ty, rec), span)
		s.node_res[u32(node)] = Node_Res{kind = .Record_Field, id = u32(fsym)}
		s.node_esc[u32(node)] = ensure_field_esc(s, s.node_esc[u32(obj)], fsym)
		return resolve_type_root(&s.tp, ft)
	}
	if ok == .Variant || ok == .Distinct || ok == .Opaque_Extern {
		return infer_nominal_field_or_bound_method(s, node, obj_ty, fsym, span)
	}
	emit_sema_error(s, .E0041_Missing_Record_Field, span, "field not found on type")
	return base.INVALID_TYPE
}

@(private = "file")
infer_field_access :: proc(s: ^Sema, node: base.Node_Id, expected: base.Type_Id) -> base.Type_Id {
	d := ast.ast_get_data(s.ast_mod, node)
	span := ast.ast_get_span(s.ast_mod, node)
	obj := base.Node_Id(d.a)
	fsym := map_ast_str(s, base.Str_Id(d.b))
	if ty, handled := try_infer_static_field_access(s, node, obj, fsym, span); handled {
		return ty
	}
	obj_ty := resolve_type_root(&s.tp, infer_expr(s, obj, base.INVALID_TYPE))
	_ = expected
	return infer_field_access_from_obj(s, node, obj, obj_ty, fsym, span)
}

@(private = "file")
infer_record_field_access :: proc(
	s: ^Sema,
	node: base.Node_Id,
	obj_ty: base.Type_Id,
	fsym: base.Str_Id,
	span: base.Byte_Span,
) -> base.Type_Id {
	row_id := resolve_row_root(&s.tp, base.Row_Id(s.tp.a.items[u32(obj_ty)]))
	rd := s.tp.row_descs.items[u32(row_id)]
	for e, idx in get_row_entries(&s.tp, row_id) {
		if e.label_sym == fsym {
			s.node_res[u32(node)] = Node_Res{kind = .Record_Field, id = u32(fsym), aux = u32(idx)}
			return resolve_type_root(&s.tp, e.payload)
		}
	}
	if rd.kind == .Open && rd.tail != base.INVALID_ROW {
		ft, _ := tp_new_var(&s.tp, s.current_level)
		new_tail, _ := tp_new_row_var(&s.tp, .Record, s.current_level)
		e := [1]Row_Entry{make_row_entry(s.interner, fsym, ft)}
		req, _ := tp_new_row(&s.tp, .Record, e[:], new_tail, s.current_level)
		u := unify_rows(&s.uc, row_id, req)
		if u.err == .Ok {
			s.node_res[u32(node)] = Node_Res{kind = .Record_Field, id = u32(fsym), aux = max(u32)}
			return resolve_type_root(&s.tp, ft)
		}
	}
	emit_sema_error(s, .E0041_Missing_Record_Field, span, "record has no such field")
	return base.INVALID_TYPE
}

@(private = "file")
infer_nominal_field_or_bound_method :: proc(
	s: ^Sema,
	node: base.Node_Id,
	obj_ty: base.Type_Id,
	fsym: base.Str_Id,
	span: base.Byte_Span,
) -> base.Type_Id {
	td_id := Type_Def_Id(s.tp.a.items[u32(obj_ty)])
	td := s.type_defs.items[u32(td_id)]
	if (td.kind == .Variant || td.kind == .Struct) && td.is_single_ctor_rec {
		cd := s.ctor_defs.items[td.ctors_start]
		targs := get_nominal_args(&s.tp, obj_ty)
		for f := u32(0); f < u32(cd.fields_len); f += 1 {
			cf := s.field_defs.items[cd.fields_start + f]
			if cf.name == fsym {
				s.node_res[u32(node)] = Node_Res{kind = .Nominal_Field, id = u32(td_id), aux = f}
				ft := subst_gen_args(s, cf.type_id, targs) if len(targs) > 0 else cf.type_id
				return resolve_type_root(&s.tp, ft)
			}
		}
	}
	if mfn, ok := find_method_on_type(s, td_id, fsym); ok {
		inst_fn := instantiate_type(&s.uc, s.fn_defs.items[u32(mfn)].fn_type, s.current_level)
		fd := get_fn_desc(&s.tp, resolve_type_root(&s.tp, inst_fn))
		ps := get_fn_params(&s.tp, fd)
		if len(ps) >= 1 {
			_ = unify_assignable(s, obj_ty, ps[0])
			if is_extern_get_method(s, mfn) {
				merge_eff_row_into(s, s.current_eff_row, fd.effect_row, span)
				merge_err_row_into(s, s.current_err_row, fd.error_row, span)
				s.node_res[u32(node)] = Node_Res{kind = .Method_Fn, id = u32(mfn)}
				return resolve_type_root(&s.tp, fd.ret_type)
			}
			bound_ty, _ := tp_new_fn(&s.tp, ps[1:], fd.ret_type, fd.effect_row, fd.error_row)
			s.node_res[u32(node)] = Node_Res{
				kind = .Method_Fn, id = u32(mfn), flags = NODE_FLAG_BOUND_METHOD,
			}
			return bound_ty
		}
	}
	emit_sema_error(s, .E0041_Missing_Record_Field, span, "field or method not found on type")
	return base.INVALID_TYPE
}

infer_index_access_from_coll :: proc(
	s: ^Sema,
	node: base.Node_Id,
	coll_ty: base.Type_Id,
	idx_node: base.Node_Id,
	span: base.Byte_Span,
) -> base.Type_Id {
	if coll_ty == base.INVALID_TYPE {
		_ = infer_expr(s, idx_node, base.INVALID_TYPE)
		return base.INVALID_TYPE
	}
	ck := s.tp.kinds.items[u32(coll_ty)]
	if ck == .List || ck == .Vector {
		emit_unify_diag(s, unify_types(&s.uc, infer_expr(s, idx_node, TY_INT), TY_INT), span)
		return resolve_type_root(&s.tp, base.Type_Id(s.tp.a.items[u32(coll_ty)]))
	}
	if ck == .Map {
		kt := base.Type_Id(s.tp.a.items[u32(coll_ty)])
		emit_unify_diag(s, unify_assignable(s, infer_expr(s, idx_node, kt), kt), span)
		return resolve_type_root(&s.tp, base.Type_Id(s.tp.b.items[u32(coll_ty)]))
	}
	if ck == .Opaque_Extern {
		td_id := Type_Def_Id(s.tp.a.items[u32(coll_ty)])
		if ifn, iok := find_extern_index_fn_on_type(s, td_id, false); iok {
			inst_fn := instantiate_type(&s.uc, s.fn_defs.items[u32(ifn)].fn_type, s.current_level)
			fd := get_fn_desc(&s.tp, resolve_type_root(&s.tp, inst_fn))
			ps := get_fn_params(&s.tp, fd)
			if len(ps) == 2 {
				emit_unify_diag(s, unify_assignable(s, coll_ty, ps[0]), span)
				ity := infer_expr(s, idx_node, ps[1])
				emit_unify_diag(s, unify_assignable(s, ity, ps[1]), ast.ast_get_span(s.ast_mod, idx_node))
				merge_eff_row_into(s, s.current_eff_row, fd.effect_row, span)
				merge_err_row_into(s, s.current_err_row, fd.error_row, span)
				s.node_res[u32(node)] = Node_Res{kind = .Method_Fn, id = u32(ifn)}
				return resolve_type_root(&s.tp, fd.ret_type)
			}
		}
	}
	emit_sema_error(s, .E0038_Type_Mismatch, span, "type cannot be indexed")
	return base.INVALID_TYPE
}

@(private = "file")
infer_index_access :: proc(s: ^Sema, node: base.Node_Id) -> base.Type_Id {
	d := ast.ast_get_data(s.ast_mod, node)
	span := ast.ast_get_span(s.ast_mod, node)
	coll_ty := resolve_type_root(&s.tp, infer_expr(s, base.Node_Id(d.a), base.INVALID_TYPE))
	return infer_index_access_from_coll(s, node, coll_ty, base.Node_Id(d.b), span)
}

@(private = "file")
infer_lambda_or_do :: proc(
	s: ^Sema,
	node: base.Node_Id,
	is_do: bool,
	expected: base.Type_Id,
) -> base.Type_Id {
	d := ast.ast_get_data(s.ast_mod, node)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	if len(items) == 0 {
		return base.INVALID_TYPE
	}
	body := base.Node_Id(items[0])
	param_nodes := items[1:]
	exp_params: []base.Type_Id = nil
	exp_ret := base.INVALID_TYPE
	exp_eff := base.INVALID_ROW
	if expected != base.INVALID_TYPE {
		re := resolve_type_root(&s.tp, expected)
		if re != base.INVALID_TYPE && s.tp.kinds.items[u32(re)] == .Fn {
			fd := get_fn_desc(&s.tp, re)
			exp_params = get_fn_params(&s.tp, fd)
			exp_ret = fd.ret_type
			exp_eff = fd.effect_row
		}
	}
	esc := new_esc_node(s, .Second_Class)
	s.node_esc[u32(node)] = esc
	le_start, le_len := record_closure_latent_effs(s, node, exp_eff)
	push_scope_frame(s, Scope_Frame{
		is_lambda         = !is_do,
		is_do_block       = is_do,
		closure_node      = node,
		esc_node          = esc,
		latent_effs_start = le_start,
		latent_effs_len   = le_len,
	})
	ptys: Dyn_Buf(base.Type_Id)
	buf_init(&ptys, 32)
	defer buf_destroy(&ptys, s.scratch_alloc)
	for raw, idx in param_nodes {
		pn := base.Node_Id(raw)
		pd := ast.ast_get_data(s.ast_mod, pn)
		psym := map_ast_str(s, base.Str_Id(pd.a))
		pty := base.INVALID_TYPE
		if base.Node_Id(pd.b) != base.INVALID_NODE {
			pty = lower_type_node(s, base.Node_Id(pd.b), nil)
		} else if idx < len(exp_params) {
			pty = exp_params[idx]
		} else {
			pty, _ = tp_new_var(&s.tp, s.current_level)
		}
		lsym := declare_local(s, psym, pty, pn, ast.ast_get_span(s.ast_mod, pn), true)
		s.node_res[u32(pn)] = Node_Res{kind = .Local, id = u32(lsym)}
		s.node_types[u32(pn)] = pty
		_, _ = buf_push(&ptys, s.scratch_alloc, pty)
	}
	lam_eff, _ := tp_new_row_var(&s.tp, .Effect, s.current_level)
	lam_err, _ := tp_new_row_var(&s.tp, .Error, s.current_level)
	saved_eff, saved_err := s.current_eff_row, s.current_err_row
	s.current_eff_row, s.current_err_row = lam_eff, lam_err
	is_blk := ast.ast_get_kind(s.ast_mod, body) == .Block
	body_ty := infer_block(s, body, exp_ret) if is_blk else infer_expr(s, body, exp_ret)
	s.current_eff_row, s.current_err_row = saved_eff, saved_err
	pop_scope_frame(s, true)
	fn_ty, _ := tp_new_fn(&s.tp, buf_slice(&ptys), body_ty, lam_eff, lam_err)
	return fn_ty
}

@(private = "file")
infer_lambda :: proc(s: ^Sema, node: base.Node_Id, expected: base.Type_Id) -> base.Type_Id {
	return infer_lambda_or_do(s, node, false, expected)
}

@(private = "file")
infer_do_block :: proc(s: ^Sema, node: base.Node_Id, expected: base.Type_Id) -> base.Type_Id {
	return infer_lambda_or_do(s, node, true, expected)
}

@(private = "file")
infer_if_expr :: proc(s: ^Sema, node: base.Node_Id, expected: base.Type_Id) -> base.Type_Id {
	d := ast.ast_get_data(s.ast_mod, node)
	flags := ast.ast_get_flags(s.ast_mod, node)
	span := ast.ast_get_span(s.ast_mod, node)
	cond := base.Node_Id(d.a)
	pair := ast.ast_get_extra_slice(s.ast_mod, d.b, d.b + 2)
	then_b := base.Node_Id(pair[0])
	else_b := base.Node_Id(pair[1])
	cty := infer_expr(s, cond, TY_BOOL)
	emit_unify_diag(s, unify_types(&s.uc, cty, TY_BOOL), ast.ast_get_span(s.ast_mod, cond))
	if !(.Has_Else in flags) || else_b == base.INVALID_NODE {
		_ = infer_block(s, then_b, base.INVALID_TYPE)
		return TY_UNIT
	}
	t_ty := infer_block(s, then_b, expected)
	e_ty := infer_block(s, else_b, t_ty if expected == base.INVALID_TYPE else expected)
	if is_opaque_subtype(s, e_ty, t_ty) {
		return resolve_type_root(&s.tp, t_ty)
	}
	if is_opaque_subtype(s, t_ty, e_ty) {
		return resolve_type_root(&s.tp, e_ty)
	}
	emit_unify_diag(s, unify_types(&s.uc, t_ty, e_ty), span)
	return resolve_type_root(&s.tp, t_ty)
}

@(private = "file")
infer_match_expr :: proc(s: ^Sema, node: base.Node_Id, expected: base.Type_Id) -> base.Type_Id {
	d := ast.ast_get_data(s.ast_mod, node)
	span := ast.ast_get_span(s.ast_mod, node)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	if len(items) == 0 {
		return TY_UNIT
	}
	scrut := base.Node_Id(items[0])
	arms := items[1:]
	scrut_ty := resolve_type_root(&s.tp, infer_expr(s, scrut, base.INVALID_TYPE))
	scrut_loc := INVALID_LOCAL
	if s.node_res[u32(scrut)].kind == .Local {
		scrut_loc = Local_Sym(s.node_res[u32(scrut)].id)
	}
	res_ty := expected
	if res_ty == base.INVALID_TYPE {
		res_ty, _ = tp_new_var(&s.tp, s.current_level)
	}
	for raw in arms {
		arm := base.Node_Id(raw)
		ad := ast.ast_get_data(s.ast_mod, arm)
		aflags := ast.ast_get_flags(s.ast_mod, arm)
		apair := ast.ast_get_extra_slice(s.ast_mod, ad.b, ad.b + 2)
		pat := base.Node_Id(ad.a)
		guard := base.Node_Id(apair[0])
		body := base.Node_Id(apair[1])
		push_scope_frame(s, Scope_Frame{scrutinee_local = scrut_loc})
		infer_pattern(s, pat, scrut_ty, scrut_loc != INVALID_LOCAL)
		if .Has_Guard in aflags && guard != base.INVALID_NODE {
			gt := infer_expr(s, guard, TY_BOOL)
			emit_unify_diag(s, unify_types(&s.uc, gt, TY_BOOL), ast.ast_get_span(s.ast_mod, guard))
		}
		bty := infer_block(s, body, res_ty)
		emit_unify_diag(s, unify_assignable(s, bty, res_ty), ast.ast_get_span(s.ast_mod, arm))
		pop_scope_frame(s, true)
	}
	check_match_exhaustiveness(s, node, resolve_type_root(&s.tp, scrut_ty), arms)
	_ = span
	return resolve_type_root(&s.tp, res_ty)
}

@(private = "file")
infer_handle_expr :: proc(s: ^Sema, node: base.Node_Id, expected: base.Type_Id) -> base.Type_Id {
	return infer_handle_expr_full(s, node, expected)
}
