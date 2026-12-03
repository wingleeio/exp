package sema

import "exp:ast"
import "exp:base"

@(private = "file")
is_ignored_var_name :: proc(s: ^Sema, sym: base.Str_Id) -> bool {
	if sym == base.INVALID_STR || sym == s.prelude.s_wildcard {
		return true
	}
	txt := get_sym_text(s, sym)
	return len(txt) > 0 && txt[0] == '_'
}

push_scope_frame :: proc(s: ^Sema, frame: Scope_Frame) {
	f := frame
	f.entry_mark = s.scopes.count
	_, _ = buf_push(&s.scope_frames, s.comp_alloc, f)
}

pop_scope_frame :: proc(s: ^Sema, check_unused := true) {
	assert(s.scope_frames.count > 0)
	s.scope_frames.count -= 1
	frame := s.scope_frames.items[s.scope_frames.count]
	if check_unused {
		for i := frame.entry_mark; i < s.scopes.count; i += 1 {
			se := s.scopes.items[i]
			loc := s.locals.items[u32(se.local_sym)]
			if !loc.used && !loc.is_param && !is_ignored_var_name(s, loc.name) {
				emit_sema_error(s, .E0035_Unused_Variable, loc.span, "unused local variable")
			}
		}
	}
	s.scopes.count = frame.entry_mark
}

@(private = "file")
current_closure_node :: proc(s: ^Sema) -> (base.Node_Id, Esc_Node_Id, bool, bool) {
	for i := int(s.scope_frames.count) - 1; i >= 0; i -= 1 {
		f := s.scope_frames.items[i]
		if f.is_lambda || f.is_do_block {
			return f.closure_node, f.esc_node, f.is_lambda, f.is_do_block
		}
		if f.is_fn_boundary {
			break
		}
	}
	return base.INVALID_NODE, INVALID_ESC_NODE, false, false
}

record_capture_if_outer :: proc(s: ^Sema, loc_sym: Local_Sym) {
	loc := s.locals.items[u32(loc_sym)]
	for i := int(s.scope_frames.count) - 1; i >= 0; i -= 1 {
		f := s.scope_frames.items[i]
		if f.is_fn_boundary {
			break
		}
		is_cap_frame := f.is_lambda || f.is_do_block ||
			(f.is_handler_clause && f.closure_node != base.INVALID_NODE)
		if is_cap_frame && loc.scope_depth <= u32(i) {
			already := false
			for c in buf_slice(&s.captures) {
				if c.closure_node == f.closure_node && c.local_sym == loc_sym {
					already = true
					break
				}
			}
			if !already {
				_, _ = buf_push(&s.captures, s.comp_alloc, Capture_Entry{
					closure_node = f.closure_node,
					local_sym    = loc_sym,
				})
			}
		}
	}
}

current_fn_scope_base :: proc(s: ^Sema) -> u32 {
	for i := int(s.scope_frames.count) - 1; i >= 0; i -= 1 {
		if s.scope_frames.items[i].is_fn_boundary {
			return s.scope_frames.items[i].entry_mark
		}
	}
	return 0
}

node_syntax_ctx :: proc(s: ^Sema, node: base.Node_Id) -> base.Syntax_Ctx_Id {
	if s.ast_mod.node_provenance.len_count == 0 || node == base.INVALID_NODE {
		return base.SYNTAX_CTX_ROOT
	}
	if prov, ok := ast.ast_find_provenance(s.ast_mod, node); ok {
		return prov.syntax_ctx
	}
	return base.SYNTAX_CTX_ROOT
}

@(private = "file")
syntax_ctx_compatible :: proc(
	s: ^Sema,
	def_ctx: base.Syntax_Ctx_Id,
	use_ctx: base.Syntax_Ctx_Id,
) -> bool {
	if def_ctx == use_ctx || s.ast_mod.syntax_ctxs.len_count == 0 {
		return true
	}
	de, _ := ast.ast_get_syntax_ctx(s.ast_mod, def_ctx)
	ue, _ := ast.ast_get_syntax_ctx(s.ast_mod, use_ctx)
	if de.kind == .Def_Site || ue.kind == .Def_Site {
		return de.kind == .Def_Site && ue.kind == .Def_Site &&
			de.expansion_id == ue.expansion_id
	}
	return true
}

find_local_in_scopes :: proc(
	s: ^Sema,
	name: base.Str_Id,
	use_ctx := base.SYNTAX_CTX_ROOT,
) -> (Local_Sym, u32, bool) {
	base_idx := current_fn_scope_base(s)
	has_hyg := s.ast_mod.syntax_ctxs.len_count > 0
	for i := int(s.scopes.count) - 1; i >= int(base_idx); i -= 1 {
		se := s.scopes.items[i]
		if se.name == name && (!has_hyg || syntax_ctx_compatible(s, se.syntax_ctx, use_ctx)) {
			return se.local_sym, se.depth, true
		}
	}
	return INVALID_LOCAL, 0, false
}

@(private = "file")
find_enclosing_scrutinee_refinement :: proc(s: ^Sema, name: base.Str_Id) -> (Local_Sym, bool) {
	if s.scope_frames.count == 0 {
		return INVALID_LOCAL, false
	}
	top := s.scope_frames.items[s.scope_frames.count - 1]
	if top.scrutinee_local == INVALID_LOCAL {
		return INVALID_LOCAL, false
	}
	if s.locals.items[u32(top.scrutinee_local)].name == name {
		return top.scrutinee_local, true
	}
	return INVALID_LOCAL, false
}

declare_local :: proc(
	s: ^Sema,
	name: base.Str_Id,
	ty: base.Type_Id,
	decl_node: base.Node_Id,
	span: base.Byte_Span,
	is_param: bool,
	allow_refinement := false,
) -> Local_Sym {
	is_ref := false
	prev_loc := INVALID_LOCAL
	decl_ctx := node_syntax_ctx(s, decl_node)
	if !is_ignored_var_name(s, name) {
		if existing, _, found := find_local_in_scopes(s, name, decl_ctx); found {
			if allow_refinement {
				if scrut, is_sc := find_enclosing_scrutinee_refinement(s, name); is_sc {
					is_ref = true
					prev_loc = scrut
					s.locals.items[u32(existing)].used = true
				}
			}
			if !is_ref {
				emit_sema_error(
					s, .E0034_Variable_Shadowing, span, "variable shadows an existing binding",
				)
			}
		}
	}
	clos_node, _, _, _ := current_closure_node(s)
	idx, ok := buf_push(&s.locals, s.comp_alloc, Local_Var_Desc{
		name          = name,
		type_id       = ty,
		decl_node     = decl_node,
		span          = span,
		owner_fn      = s.current_fn,
		owner_closure = clos_node,
		scope_depth   = s.scope_frames.count,
		is_param      = is_param,
		is_refinement = is_ref,
		esc_node      = new_esc_node(s),
	})
	if !ok {
		return INVALID_LOCAL
	}
	lsym := Local_Sym(idx)
	s.locals.items[idx].id = lsym
	if !is_ignored_var_name(s, name) {
		_, _ = buf_push(&s.scopes, s.comp_alloc, Scope_Entry{
			name          = name,
			local_sym     = lsym,
			depth         = s.scope_frames.count,
			syntax_ctx    = decl_ctx,
			is_refinement = is_ref,
			shadowed_prev = prev_loc,
		})
	}
	return lsym
}

@(private = "file")
in_active_loop :: proc(s: ^Sema) -> bool {
	for i := int(s.scope_frames.count) - 1; i >= 0; i -= 1 {
		f := s.scope_frames.items[i]
		if f.is_loop {
			return true
		}
		if f.is_fn_boundary || f.is_lambda || f.is_do_block {
			return false
		}
	}
	return false
}

@(private = "file")
in_closure_or_do :: proc(s: ^Sema) -> bool {
	for i := int(s.scope_frames.count) - 1; i >= 0; i -= 1 {
		f := s.scope_frames.items[i]
		if f.is_lambda || f.is_do_block {
			return true
		}
		if f.is_fn_boundary {
			return false
		}
	}
	return false
}

infer_block :: proc(s: ^Sema, block_node: base.Node_Id, expected: base.Type_Id) -> base.Type_Id {
	if block_node == base.INVALID_NODE {
		return TY_UNIT
	}
	if ast.ast_get_kind(s.ast_mod, block_node) != .Block {
		return infer_stmt(s, block_node, expected)
	}
	d := ast.ast_get_data(s.ast_mod, block_node)
	stmts := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	push_scope_frame(s, Scope_Frame{})
	res := infer_stmt_slice(s, stmts, expected)
	pop_scope_frame(s, true)
	s.node_types[u32(block_node)] = res
	return res
}

infer_stmt_slice :: proc(s: ^Sema, stmts: []u32, expected: base.Type_Id) -> base.Type_Id {
	if len(stmts) == 0 {
		if expected != base.INVALID_TYPE {
			_ = unify_types(&s.uc, TY_UNIT, expected)
		}
		return TY_UNIT
	}
	last_ty := TY_UNIT
	for i := 0; i < len(stmts); i += 1 {
		st := base.Node_Id(stmts[i])
		k := ast.ast_get_kind(s.ast_mod, st)
		if k == .Use_Expr || k == .Use_Bind || k == .Use_Handle {
			return infer_use_stmt(s, st, stmts[i + 1:], expected)
		}
		is_last := i == len(stmts) - 1
		exp_ty := expected if is_last else base.INVALID_TYPE
		last_ty = infer_stmt(s, st, exp_ty)
	}
	return last_ty
}

infer_use_body_as_cb :: proc(
	s: ^Sema,
	use_node: base.Node_Id,
	pat_slice: []u32,
	rest: []u32,
	known_params: []base.Type_Id,
	exp_body_ret: base.Type_Id,
	exp_eff: base.Row_Id = base.INVALID_ROW,
) -> (base.Type_Id, base.Type_Id, Esc_Node_Id, base.Row_Id, base.Row_Id) {
	param_tys: Dyn_Buf(base.Type_Id)
	buf_init(&param_tys, 32)
	defer buf_destroy(&param_tys, s.scratch_alloc)
	esc := new_esc_node(s, .Second_Class)
	s.node_esc[u32(use_node)] = esc
	cb_eff, _ := tp_new_row_var(&s.tp, .Effect, s.current_level)
	cb_err, _ := tp_new_row_var(&s.tp, .Error, s.current_level)
	saved_eff, saved_err := s.current_eff_row, s.current_err_row
	s.current_eff_row, s.current_err_row = cb_eff, cb_err
	le_start, le_len := record_closure_latent_effs(s, use_node, exp_eff)
	push_scope_frame(s, Scope_Frame{
		is_do_block       = true,
		closure_node      = use_node,
		esc_node          = esc,
		latent_effs_start = le_start,
		latent_effs_len   = le_len,
	})
	for raw_p, idx in pat_slice {
		pt := base.INVALID_TYPE
		if idx < len(known_params) && known_params[idx] != base.INVALID_TYPE {
			pt = resolve_type_root(&s.tp, known_params[idx])
		} else {
			pt, _ = tp_new_var(&s.tp, s.current_level)
		}
		_, _ = buf_push(&param_tys, s.scratch_alloc, pt)
		infer_pattern(s, base.Node_Id(raw_p), pt, false)
	}
	ret_ty := exp_body_ret
	if ret_ty == base.INVALID_TYPE {
		ret_ty, _ = tp_new_var(&s.tp, s.current_level)
	}
	body_ty := infer_stmt_slice(s, rest, ret_ty)
	pop_scope_frame(s, true)
	s.current_eff_row, s.current_err_row = saved_eff, saved_err
	cb_ty, _ := tp_new_fn(&s.tp, buf_slice(&param_tys), body_ty, cb_eff, cb_err)
	_, _ = buf_push(&s.use_cb_types, s.comp_alloc, Use_Cb_Type{use_node = use_node, cb_ty = cb_ty})
	return cb_ty, resolve_type_root(&s.tp, body_ty), esc, cb_eff, cb_err
}

@(private = "file")
infer_use_stmt :: proc(
	s: ^Sema,
	use_node: base.Node_Id,
	rest: []u32,
	expected: base.Type_Id,
) -> base.Type_Id {
	k := ast.ast_get_kind(s.ast_mod, use_node)
	d := ast.ast_get_data(s.ast_mod, use_node)
	span := ast.ast_get_span(s.ast_mod, use_node)
	if k == .Use_Handle {
		return infer_use_handle_full(s, use_node, rest, expected)
	}
	rhs_node := base.Node_Id(d.a)
	pat_slice: []u32 = nil
	if k == .Use_Bind {
		items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
		if len(items) == 0 {
			return TY_UNIT
		}
		rhs_node = base.Node_Id(items[0])
		pat_slice = items[1:]
	}
	res_ty := infer_use_target(s, use_node, rhs_node, pat_slice, rest, expected, span)
	if expected != base.INVALID_TYPE {
		u := unify_types(&s.uc, res_ty, expected)
		emit_unify_diag(s, u, span)
	}
	s.node_types[u32(use_node)] = res_ty
	return res_ty
}

infer_stmt :: proc(s: ^Sema, node: base.Node_Id, expected: base.Type_Id) -> base.Type_Id {
	if node == base.INVALID_NODE {
		return TY_UNIT
	}
	k := ast.ast_get_kind(s.ast_mod, node)
	switch k {
	case .Assign:
		return infer_assign_stmt(s, node)
	case .Bind_Pattern:
		return infer_bind_pattern_stmt(s, node)
	case .For_Expr:
		return infer_for_stmt(s, node)
	case .While_Expr:
		return infer_while_stmt(s, node)
	case .Loop_Expr:
		return infer_loop_stmt(s, node)
	case .Break_Stmt:
		if !in_active_loop(s) {
			emit_sema_error(
				s, .E0053_Break_Or_Continue_Outside_Loop, ast.ast_get_span(s.ast_mod, node),
				"'break' used outside enclosing loop",
			)
		}
		s.node_types[u32(node)] = TY_UNIT
		return TY_UNIT
	case .Continue_Stmt:
		if !in_active_loop(s) {
			emit_sema_error(
				s, .E0053_Break_Or_Continue_Outside_Loop, ast.ast_get_span(s.ast_mod, node),
				"'continue' used outside enclosing loop",
			)
		}
		s.node_types[u32(node)] = TY_UNIT
		return TY_UNIT
	case .Return_Stmt:
		return infer_return_stmt(s, node)
	case .Defer_Stmt:
		s.has_any_defer = true
		return infer_defer_stmt(s, node)
	case .Invalid, .Error, .Module, .Import_Decl, .Attr, .Macro_Invoke, .Fn_Decl, .Type_Decl,
		.Effect_Decl, .Handler_Decl, .Binding_Decl, .Field_Decl, .Ctor_Decl, .Fn_Sig, .Type_Alias,
		.Type_Distinct, .Type_Ability, .Type_Record, .Type_Struct, .Type_Variant, .Type_Opaque,
		.Lit_Int,
		.Lit_Float, .Lit_Bool, .Lit_String, .Lit_Unit, .String_Interp, .Format_Part, .Ident_Lower,
		.Ident_Upper, .Wildcard, .Field_Accessor, .Unary_Op, .Binary_Op, .Field_Access,
		.Index_Access, .Call, .Named_Arg, .Record_Lit, .Record_Field, .Record_Spread, .Tuple_Lit,
		.List_Lit, .Map_Lit, .Map_Entry, .Range_Expr, .Block, .If_Expr, .Match_Expr, .Match_Arm,
		.Use_Bind, .Use_Expr, .Use_Handle, .Lambda, .Do_Block, .Handle_Expr, .Handler_Clause,
		.Value_Clause, .Path_Expr, .Typed_Expr, .Paren_Expr, .Pat_Wildcard, .Pat_Ident,
		.Pat_Lit_Int, .Pat_Lit_Float, .Pat_Lit_Bool, .Pat_Lit_String, .Pat_Unit, .Pat_Ctor,
		.Pat_Record, .Pat_Record_Field, .Pat_Tuple, .Pat_List, .Pat_List_Rest, .Pat_Or,
		.Ty_Named, .Ty_Var, .Ty_Fn, .Ty_Tuple, .Ty_Unit, .Ty_Record, .Ty_Record_Field,
		.Ty_Effect_Row, .Ty_Effect_Entry, .Ty_Fail_Set, .Ty_Error_Union, .Ty_Constraint,
		.Param, .Type_Param:
		return infer_expr(s, node, expected)
	}
	unreachable()
}

@(private = "file")
check_outer_local_assign :: proc(s: ^Sema, loc_sym: Local_Sym, span: base.Byte_Span) {
	loc := &s.locals.items[u32(loc_sym)]
	loc.is_mutated = true
	for i := int(s.scope_frames.count) - 1; i >= 0; i -= 1 {
		f := s.scope_frames.items[i]
		if f.is_fn_boundary {
			break
		}
		if loc.scope_depth > u32(i) {
			break
		}
		if f.is_lambda {
			emit_sema_error(
				s, .E0048_Closure_Assigns_Outer_Local, span,
				"lambda cannot assign to outer local variable; use Ref",
			)
			return
		}
		if f.is_handler_clause {
			loc.mutated_by_do = true
			record_capture_if_outer(s, loc_sym)
			continue
		}
		if f.is_do_block {
			loc.mutated_by_do = true
			record_capture_if_outer(s, loc_sym)
			_, _ = buf_push(&s.outer_writes, s.comp_alloc, Outer_Write{
				closure_node = f.closure_node,
				esc_node     = f.esc_node,
				target_local = loc_sym,
				span         = span,
			})
		}
	}
}

@(private = "file")
infer_assign_ident :: proc(
	s: ^Sema,
	assign_node: base.Node_Id,
	ident_node: base.Node_Id,
	annot_ty: base.Type_Id,
	rhs_node: base.Node_Id,
) -> base.Type_Id {
	span := ast.ast_get_span(s.ast_mod, assign_node)
	name := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, ident_node).a))
	use_ctx := node_syntax_ctx(s, ident_node)
	if existing, _, found := find_local_in_scopes(s, name, use_ctx); found {
		if annot_ty != base.INVALID_TYPE {
			emit_sema_error(
				s, .E0034_Variable_Shadowing, span, "cannot redeclare existing local variable",
			)
		}
		check_outer_local_assign(s, existing, span)
		loc := &s.locals.items[u32(existing)]
		rhs_ty := infer_expr(s, rhs_node, loc.type_id)
		u := unify_assignable(s, rhs_ty, loc.type_id)
		emit_unify_diag(s, u, span)
		add_esc_flow_edge(s, s.node_esc[u32(rhs_node)], loc.esc_node)
		s.node_res[u32(ident_node)] = Node_Res{kind = .Local, id = u32(existing)}
		s.node_res[u32(assign_node)] = Node_Res{kind = .Local, id = u32(existing), aux = 1}
		s.node_types[u32(assign_node)] = TY_UNIT
		return TY_UNIT
	}
	if _, is_top := find_local_bind_def(s, name); is_top {
		emit_sema_error(
			s, .E0036_Reassign_Top_Level_Binding, span, "cannot reassign top-level constant binding",
		)
		_ = infer_expr(s, rhs_node, base.INVALID_TYPE)
		s.node_types[u32(assign_node)] = TY_UNIT
		return TY_UNIT
	}
	rhs_ty := infer_expr(s, rhs_node, annot_ty)
	bind_ty := rhs_ty
	if annot_ty != base.INVALID_TYPE {
		u := unify_assignable(s, rhs_ty, annot_ty)
		emit_unify_diag(s, u, span)
		bind_ty = annot_ty
	}
	lsym := declare_local(s, name, bind_ty, ident_node, ast.ast_get_span(s.ast_mod, ident_node), false)
	if lsym != INVALID_LOCAL {
		add_esc_flow_edge(s, s.node_esc[u32(rhs_node)], s.locals.items[u32(lsym)].esc_node)
	}
	s.node_res[u32(ident_node)] = Node_Res{kind = .Local, id = u32(lsym)}
	s.node_res[u32(assign_node)] = Node_Res{kind = .Local, id = u32(lsym), aux = 0}
	s.node_types[u32(assign_node)] = TY_UNIT
	return TY_UNIT
}

@(private = "file")
try_infer_mut_struct_field_assign :: proc(
	s: ^Sema,
	node: base.Node_Id,
	lhs: base.Node_Id,
	obj_ty: base.Type_Id,
	fsym: base.Str_Id,
	rhs: base.Node_Id,
	span: base.Byte_Span,
) -> (base.Type_Id, bool) {
	if obj_ty == base.INVALID_TYPE || s.tp.kinds.items[u32(obj_ty)] != .Variant {
		return base.INVALID_TYPE, false
	}
	td_id := Type_Def_Id(s.tp.a.items[u32(obj_ty)])
	td := s.type_defs.items[u32(td_id)]
	if !td.is_single_ctor_rec || !td.has_mut_fields || td.ctors_len != 1 {
		return base.INVALID_TYPE, false
	}
	cd := s.ctor_defs.items[td.ctors_start]
	targs := get_nominal_args(&s.tp, obj_ty)
	for f := u32(0); f < u32(cd.fields_len); f += 1 {
		cf := s.field_defs.items[cd.fields_start + f]
		if cf.name != fsym {
			continue
		}
		ft := subst_gen_args(s, cf.type_id, targs) if len(targs) > 0 else cf.type_id
		rft := resolve_type_root(&s.tp, ft)
		if !cf.is_mut {
			emit_sema_error(
				s, .E0018_Invalid_Assignment_Target, span,
				"cannot mutate non-'mut' field on mutable struct",
			)
			_ = infer_expr(s, rhs, rft)
			s.node_types[u32(lhs)] = rft
			s.node_types[u32(node)] = TY_UNIT
			return TY_UNIT, true
		}
		rhs_ty := infer_expr(s, rhs, rft)
		emit_unify_diag(s, unify_assignable(s, rhs_ty, rft), span)
		mark_esc_first_class(s, s.node_esc[u32(rhs)])
		s.node_res[u32(lhs)] = Node_Res{kind = .Nominal_Field, id = u32(td_id), aux = f}
		s.node_res[u32(node)] = Node_Res{
			kind = .Nominal_Field, id = u32(td_id), aux = f, flags = NODE_FLAG_MUT_FIELD_SET,
		}
		s.node_types[u32(lhs)] = rft
		s.node_types[u32(node)] = TY_UNIT
		return TY_UNIT, true
	}
	return base.INVALID_TYPE, false
}

@(private = "file")
check_place_chain_mutability :: proc(
	s: ^Sema,
	parent_node: base.Node_Id,
	rhs: base.Node_Id,
	span: base.Byte_Span,
) {
	cur := parent_node
	for step := u32(0); step < 64 && cur != base.INVALID_NODE; step += 1 {
		k := ast.ast_get_kind(s.ast_mod, cur)
		if k == .Field_Access {
			d := ast.ast_get_data(s.ast_mod, cur)
			obj := base.Node_Id(d.a)
			oty := resolve_type_root(&s.tp, s.node_types[u32(obj)])
			if oty != base.INVALID_TYPE && s.tp.kinds.items[u32(oty)] == .Variant {
				td := s.type_defs.items[s.tp.a.items[u32(oty)]]
				if td.is_single_ctor_rec && td.has_mut_fields && td.ctors_len == 1 {
					cd := s.ctor_defs.items[td.ctors_start]
					fsym := map_ast_str(s, base.Str_Id(d.b))
					for f := u32(0); f < u32(cd.fields_len); f += 1 {
						cf := s.field_defs.items[cd.fields_start + f]
						if cf.name == fsym {
							if !cf.is_mut {
								emit_sema_error(
									s, .E0018_Invalid_Assignment_Target, span,
									"cannot mutate non-'mut' field on mutable struct",
								)
							} else {
								mark_esc_first_class(s, s.node_esc[u32(rhs)])
							}
							return
						}
					}
				}
			}
			cur = obj
		} else if k == .Index_Access {
			cur = base.Node_Id(ast.ast_get_data(s.ast_mod, cur).a)
		} else {
			break
		}
	}
	if cur != base.INVALID_NODE && s.node_res[u32(cur)].kind == .Local {
		check_outer_local_assign(s, Local_Sym(s.node_res[u32(cur)].id), span)
	}
}

@(private = "file")
infer_assign_field_stmt :: proc(
	s: ^Sema,
	node: base.Node_Id,
	lhs: base.Node_Id,
	rhs: base.Node_Id,
	span: base.Byte_Span,
) -> base.Type_Id {
	ld := ast.ast_get_data(s.ast_mod, lhs)
	obj_node := base.Node_Id(ld.a)
	fsym := map_ast_str(s, base.Str_Id(ld.b))
	obj_ty := resolve_type_root(&s.tp, infer_expr(s, obj_node, base.INVALID_TYPE))
	if mut_ty, handled := try_infer_mut_struct_field_assign(
		s, node, lhs, obj_ty, fsym, rhs, span,
	); handled {
		return mut_ty
	}
	if obj_ty != base.INVALID_TYPE && s.tp.kinds.items[u32(obj_ty)] == .Opaque_Extern {
		td_id := Type_Def_Id(s.tp.a.items[u32(obj_ty)])
		if sfn, sok := find_extern_setter_on_type(s, td_id, fsym); sok {
			inst_fn := instantiate_type(&s.uc, s.fn_defs.items[u32(sfn)].fn_type, s.current_level)
			fd := get_fn_desc(&s.tp, resolve_type_root(&s.tp, inst_fn))
			ps := get_fn_params(&s.tp, fd)
			if len(ps) == 2 {
				emit_unify_diag(s, unify_assignable(s, obj_ty, ps[0]), span)
				rhs_ty := infer_expr(s, rhs, ps[1])
				emit_unify_diag(s, unify_assignable(s, rhs_ty, ps[1]), span)
				mark_esc_first_class(s, s.node_esc[u32(rhs)])
				merge_eff_row_into(s, s.current_eff_row, fd.effect_row, span)
				merge_err_row_into(s, s.current_err_row, fd.error_row, span)
				s.node_res[u32(node)] = Node_Res{kind = .Method_Fn, id = u32(sfn)}
				s.node_types[u32(lhs)] = ps[1]
				s.node_types[u32(node)] = TY_UNIT
				return TY_UNIT
			}
		}
		emit_sema_error(
			s, .E0018_Invalid_Assignment_Target, span,
			"property is read-only or not found on extern type",
		)
		_ = infer_expr(s, rhs, base.INVALID_TYPE)
		s.node_types[u32(node)] = TY_UNIT
		return TY_UNIT
	}
	lhs_ty := infer_field_access_from_obj(s, lhs, obj_node, obj_ty, fsym, span)
	s.node_types[u32(lhs)] = lhs_ty
	rhs_ty := infer_expr(s, rhs, lhs_ty)
	emit_unify_diag(s, unify_assignable(s, rhs_ty, lhs_ty), span)
	check_place_chain_mutability(s, obj_node, rhs, span)
	s.node_types[u32(node)] = TY_UNIT
	return TY_UNIT
}

@(private = "file")
infer_assign_index_stmt :: proc(
	s: ^Sema,
	node: base.Node_Id,
	lhs: base.Node_Id,
	rhs: base.Node_Id,
	span: base.Byte_Span,
) -> base.Type_Id {
	ld := ast.ast_get_data(s.ast_mod, lhs)
	coll_node := base.Node_Id(ld.a)
	idx_node := base.Node_Id(ld.b)
	coll_ty := resolve_type_root(&s.tp, infer_expr(s, coll_node, base.INVALID_TYPE))
	if coll_ty != base.INVALID_TYPE && s.tp.kinds.items[u32(coll_ty)] == .Opaque_Extern {
		td_id := Type_Def_Id(s.tp.a.items[u32(coll_ty)])
		if sfn, sok := find_extern_index_fn_on_type(s, td_id, true); sok {
			inst_fn := instantiate_type(&s.uc, s.fn_defs.items[u32(sfn)].fn_type, s.current_level)
			fd := get_fn_desc(&s.tp, resolve_type_root(&s.tp, inst_fn))
			ps := get_fn_params(&s.tp, fd)
			if len(ps) == 3 {
				emit_unify_diag(s, unify_assignable(s, coll_ty, ps[0]), span)
				ity := infer_expr(s, idx_node, ps[1])
				emit_unify_diag(s, unify_assignable(s, ity, ps[1]), ast.ast_get_span(s.ast_mod, idx_node))
				rty := infer_expr(s, rhs, ps[2])
				emit_unify_diag(s, unify_assignable(s, rty, ps[2]), span)
				mark_esc_first_class(s, s.node_esc[u32(rhs)])
				merge_eff_row_into(s, s.current_eff_row, fd.effect_row, span)
				merge_err_row_into(s, s.current_err_row, fd.error_row, span)
				s.node_res[u32(node)] = Node_Res{kind = .Method_Fn, id = u32(sfn)}
				s.node_types[u32(lhs)] = ps[2]
				s.node_types[u32(node)] = TY_UNIT
				return TY_UNIT
			}
		}
		emit_sema_error(
			s, .E0018_Invalid_Assignment_Target, span, "extern type does not support index assignment",
		)
		_ = infer_expr(s, idx_node, base.INVALID_TYPE)
		_ = infer_expr(s, rhs, base.INVALID_TYPE)
		s.node_types[u32(node)] = TY_UNIT
		return TY_UNIT
	}
	lhs_ty := infer_index_access_from_coll(s, lhs, coll_ty, idx_node, span)
	s.node_types[u32(lhs)] = lhs_ty
	rhs_ty := infer_expr(s, rhs, lhs_ty)
	emit_unify_diag(s, unify_assignable(s, rhs_ty, lhs_ty), span)
	check_place_chain_mutability(s, coll_node, rhs, span)
	s.node_types[u32(node)] = TY_UNIT
	return TY_UNIT
}

@(private = "file")
infer_assign_stmt :: proc(s: ^Sema, node: base.Node_Id) -> base.Type_Id {
	d := ast.ast_get_data(s.ast_mod, node)
	span := ast.ast_get_span(s.ast_mod, node)
	lhs := base.Node_Id(d.a)
	rhs := base.Node_Id(d.b)
	annot_ty := base.INVALID_TYPE
	if ast.ast_get_kind(s.ast_mod, lhs) == .Typed_Expr {
		td := ast.ast_get_data(s.ast_mod, lhs)
		lhs = base.Node_Id(td.a)
		annot_ty = lower_type_node(s, base.Node_Id(td.b), nil)
	}
	lk := ast.ast_get_kind(s.ast_mod, lhs)
	if lk == .Ident_Lower {
		return infer_assign_ident(s, node, lhs, annot_ty, rhs)
	}
	if lk == .Field_Access {
		return infer_assign_field_stmt(s, node, lhs, rhs, span)
	}
	if lk == .Index_Access {
		return infer_assign_index_stmt(s, node, lhs, rhs, span)
	}
	emit_sema_error(s, .E0018_Invalid_Assignment_Target, span, "invalid assignment target")
	s.node_types[u32(node)] = TY_UNIT
	return TY_UNIT
}

@(private = "file")
propagate_pat_esc :: proc(s: ^Sema, pat: base.Node_Id, rhs_esc: Esc_Node_Id) {
	if pat == base.INVALID_NODE || rhs_esc == INVALID_ESC_NODE {
		return
	}
	k := ast.ast_get_kind(s.ast_mod, pat)
	d := ast.ast_get_data(s.ast_mod, pat)
	if k == .Pat_Ident {
		if s.node_res[u32(pat)].kind == .Local {
			loc := s.locals.items[s.node_res[u32(pat)].id]
			add_esc_flow_edge(s, rhs_esc, loc.esc_node)
		}
		return
	}
	if k == .Pat_Record {
		for raw in ast.ast_get_extra_slice(s.ast_mod, d.a, d.b) {
			fn_node := base.Node_Id(raw)
			if ast.ast_get_kind(s.ast_mod, fn_node) != .Pat_Record_Field {
				continue
			}
			fd := ast.ast_get_data(s.ast_mod, fn_node)
			fname := map_ast_str(s, base.Str_Id(fd.a))
			fe := ensure_field_esc(s, rhs_esc, fname)
			propagate_pat_esc(s, base.Node_Id(fd.b), fe)
		}
		return
	}
	if k == .Pat_Ctor && s.node_res[u32(pat)].kind == .Named_Record_Ctor {
		items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
		if len(items) >= 2 {
			propagate_pat_esc(s, base.Node_Id(items[1]), rhs_esc)
		}
		return
	}
	if k != .Pat_Wildcard && k != .Pat_Unit {
		mark_esc_first_class(s, rhs_esc)
	}
}

@(private = "file")
infer_bind_pattern_stmt :: proc(s: ^Sema, node: base.Node_Id) -> base.Type_Id {
	d := ast.ast_get_data(s.ast_mod, node)
	span := ast.ast_get_span(s.ast_mod, node)
	pat := base.Node_Id(d.a)
	rhs := base.Node_Id(d.b)
	annot_ty := base.INVALID_TYPE
	if ast.ast_get_kind(s.ast_mod, pat) == .Typed_Expr {
		td := ast.ast_get_data(s.ast_mod, pat)
		pat = base.Node_Id(td.a)
		annot_ty = lower_type_node(s, base.Node_Id(td.b), nil)
	}
	rhs_ty := infer_expr(s, rhs, annot_ty)
	if annot_ty != base.INVALID_TYPE {
		emit_unify_diag(s, unify_types(&s.uc, rhs_ty, annot_ty), span)
		rhs_ty = annot_ty
	}
	infer_pattern(s, pat, rhs_ty, false)
	propagate_pat_esc(s, pat, s.node_esc[u32(rhs)])
	if !pat_is_irrefutable(s, pat, rhs_ty) {
		emit_sema_error(
			s, .E0037_Refutable_Assignment_Pattern, ast.ast_get_span(s.ast_mod, pat),
			"refutable pattern in assignment; use 'match'",
		)
	}
	s.node_types[u32(node)] = TY_UNIT
	return TY_UNIT
}

@(private = "file")
infer_for_stmt :: proc(s: ^Sema, node: base.Node_Id) -> base.Type_Id {
	d := ast.ast_get_data(s.ast_mod, node)
	span := ast.ast_get_span(s.ast_mod, node)
	pat := base.Node_Id(d.a)
	pair := ast.ast_get_extra_slice(s.ast_mod, d.b, d.b + 2)
	iter_node := base.Node_Id(pair[0])
	body_node := base.Node_Id(pair[1])
	iter_ty := resolve_type_root(&s.tp, infer_expr(s, iter_node, base.INVALID_TYPE))
	elem_ty, _ := tp_new_var(&s.tp, s.current_level)
	if iter_ty != base.INVALID_TYPE {
		ik := s.tp.kinds.items[u32(iter_ty)]
		switch ik {
		case .Range:
			elem_ty = TY_INT
		case .List, .Vector, .Channel:
			elem_ty = base.Type_Id(s.tp.a.items[u32(iter_ty)])
			if ik == .Channel {
				add_async_effect(s, span)
			}
		case .Map:
			pair_tys := [2]base.Type_Id{
				base.Type_Id(s.tp.a.items[u32(iter_ty)]),
				base.Type_Id(s.tp.b.items[u32(iter_ty)]),
			}
			elem_ty, _ = tp_new_tuple(&s.tp, pair_tys[:])
		case .Prim_String:
			elem_ty = TY_STRING
		case .Var:
			list_ty, _ := tp_new_list(&s.tp, elem_ty)
			emit_unify_diag(s, unify_types(&s.uc, iter_ty, list_ty), span)
		case .Invalid, .Prim_Unit, .Prim_Never, .Prim_Bool, .Prim_Int, .Prim_Float, .Prim_Bytes,
			.Int_Lit_Poly, .Link, .Gen, .Rigid, .App, .Fn, .Tuple, .Record, .Variant, .Distinct,
			.Option, .Ref, .Handler, .Error_Union, .Fail_Set, .Fiber, .Semaphore, .Opaque_Extern:
			emit_sema_error(s, .E0038_Type_Mismatch, span, "expression is not iterable in 'for' loop")
		}
	}
	push_scope_frame(s, Scope_Frame{is_loop = true})
	infer_pattern(s, pat, elem_ty, false)
	if !pat_is_irrefutable(s, pat, elem_ty) {
		emit_sema_error(s, .E0037_Refutable_Assignment_Pattern, span, "refutable pattern in 'for'")
	}
	_ = infer_block(s, body_node, base.INVALID_TYPE)
	pop_scope_frame(s, true)
	s.node_types[u32(node)] = TY_UNIT
	return TY_UNIT
}

@(private = "file")
infer_while_stmt :: proc(s: ^Sema, node: base.Node_Id) -> base.Type_Id {
	d := ast.ast_get_data(s.ast_mod, node)
	cond_ty := infer_expr(s, base.Node_Id(d.a), TY_BOOL)
	emit_unify_diag(
		s, unify_types(&s.uc, cond_ty, TY_BOOL), ast.ast_get_span(s.ast_mod, base.Node_Id(d.a)),
	)
	push_scope_frame(s, Scope_Frame{is_loop = true})
	_ = infer_block(s, base.Node_Id(d.b), base.INVALID_TYPE)
	pop_scope_frame(s, true)
	s.node_types[u32(node)] = TY_UNIT
	return TY_UNIT
}

@(private = "file")
infer_loop_stmt :: proc(s: ^Sema, node: base.Node_Id) -> base.Type_Id {
	d := ast.ast_get_data(s.ast_mod, node)
	push_scope_frame(s, Scope_Frame{is_loop = true})
	_ = infer_block(s, base.Node_Id(d.a), base.INVALID_TYPE)
	pop_scope_frame(s, true)
	s.node_types[u32(node)] = TY_UNIT
	return TY_UNIT
}

@(private = "file")
infer_return_stmt :: proc(s: ^Sema, node: base.Node_Id) -> base.Type_Id {
	span := ast.ast_get_span(s.ast_mod, node)
	if in_closure_or_do(s) {
		emit_sema_error(
			s, .E0052_Return_In_Lambda_Or_Block, span,
			"'return' is disallowed inside lambdas and 'do' blocks",
		)
	}
	val_node := base.Node_Id(ast.ast_get_data(s.ast_mod, node).a)
	val_ty := TY_UNIT
	if val_node != base.INVALID_NODE {
		val_ty = infer_expr(s, val_node, s.current_ret_ty)
		mark_esc_first_class(s, s.node_esc[u32(val_node)])
	}
	if s.current_ret_ty != base.INVALID_TYPE {
		emit_unify_diag(s, unify_assignable(s, val_ty, s.current_ret_ty), span)
	}
	s.node_types[u32(node)] = TY_NEVER
	return TY_NEVER
}

@(private = "file")
infer_defer_stmt :: proc(s: ^Sema, node: base.Node_Id) -> base.Type_Id {
	body := base.Node_Id(ast.ast_get_data(s.ast_mod, node).a)
	span := ast.ast_get_span(s.ast_mod, node)
	def_eff, _ := tp_new_row_var(&s.tp, .Effect, s.current_level)
	saved_eff := s.current_eff_row
	s.current_eff_row = def_eff
	s.in_defer_depth += 1
	push_scope_frame(s, Scope_Frame{in_defer = true})
	_ = infer_expr(s, body, base.INVALID_TYPE)
	pop_scope_frame(s, true)
	s.in_defer_depth -= 1
	s.current_eff_row = saved_eff
	es: Dyn_Buf(Row_Entry)
	buf_init(&es, u32(MAX_ROW_LEN))
	defer buf_destroy(&es, s.scratch_alloc)
	_, _, _ = flatten_row(&s.uc, def_eff, &es)
	for e in buf_slice(&es) {
		if e.label_sym == s.prelude.s_async_eff {
			emit_sema_error(
				s, .E0054_Async_In_Defer, span, "async operation is disallowed inside 'defer'",
			)
		}
	}
	merge_eff_row_into(s, s.current_eff_row, def_eff, span)
	s.node_types[u32(node)] = TY_UNIT
	return TY_UNIT
}

@(private = "file")
Or_Binder :: struct {
	name:      base.Str_Id,
	local_sym: Local_Sym,
	ty:        base.Type_Id,
}

infer_pattern :: proc(
	s: ^Sema,
	pat: base.Node_Id,
	expected: base.Type_Id,
	allow_refinement: bool,
) {
	if pat == base.INVALID_NODE {
		return
	}
	s.node_types[u32(pat)] = expected
	k := ast.ast_get_kind(s.ast_mod, pat)
	d := ast.ast_get_data(s.ast_mod, pat)
	span := ast.ast_get_span(s.ast_mod, pat)
	switch k {
	case .Pat_Wildcard:
		return
	case .Pat_Ident:
		name := map_ast_str(s, base.Str_Id(d.a))
		lsym := declare_local(s, name, expected, pat, span, false, allow_refinement)
		s.node_res[u32(pat)] = Node_Res{kind = .Local, id = u32(lsym)}
	case .Pat_Unit:
		emit_unify_diag(s, unify_types(&s.uc, TY_UNIT, expected), span)
	case .Pat_Lit_Bool:
		emit_unify_diag(s, unify_types(&s.uc, TY_BOOL, expected), span)
	case .Pat_Lit_Int:
		lit_ty, _ := tp_new_int_lit_poly(&s.tp, s.current_level)
		emit_unify_diag(s, unify_types(&s.uc, lit_ty, expected), span)
	case .Pat_Lit_Float:
		emit_unify_diag(s, unify_types(&s.uc, TY_FLOAT, expected), span)
	case .Pat_Lit_String:
		emit_unify_diag(s, unify_types(&s.uc, TY_STRING, expected), span)
	case .Pat_Tuple:
		infer_pat_tuple(s, pat, expected, allow_refinement)
	case .Pat_List:
		infer_pat_list(s, pat, expected, allow_refinement)
	case .Pat_Record:
		infer_pat_record(s, pat, expected, allow_refinement)
	case .Pat_Ctor:
		infer_pat_ctor(s, pat, expected, allow_refinement)
	case .Pat_Or:
		infer_pat_or(s, pat, expected, allow_refinement)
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
infer_pat_tuple :: proc(
	s: ^Sema,
	pat: base.Node_Id,
	expected: base.Type_Id,
	allow_refinement: bool,
) {
	d := ast.ast_get_data(s.ast_mod, pat)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	elem_tys: Dyn_Buf(base.Type_Id)
	buf_init(&elem_tys, 64)
	defer buf_destroy(&elem_tys, s.scratch_alloc)
	for _ in items {
		et, _ := tp_new_var(&s.tp, s.current_level)
		_, _ = buf_push(&elem_tys, s.scratch_alloc, et)
	}
	tup_ty, _ := tp_new_tuple(&s.tp, buf_slice(&elem_tys))
	emit_unify_diag(s, unify_types(&s.uc, tup_ty, expected), ast.ast_get_span(s.ast_mod, pat))
	for raw, idx in items {
		et := resolve_type_root(&s.tp, elem_tys.items[idx])
		infer_pattern(s, base.Node_Id(raw), et, allow_refinement)
	}
}

@(private = "file")
infer_pat_list :: proc(
	s: ^Sema,
	pat: base.Node_Id,
	expected: base.Type_Id,
	allow_refinement: bool,
) {
	d := ast.ast_get_data(s.ast_mod, pat)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	elem_ty, _ := tp_new_var(&s.tp, s.current_level)
	list_ty, _ := tp_new_list(&s.tp, elem_ty)
	emit_unify_diag(s, unify_types(&s.uc, list_ty, expected), ast.ast_get_span(s.ast_mod, pat))
	elem_ty = resolve_type_root(&s.tp, elem_ty)
	for raw in items {
		it := base.Node_Id(raw)
		if ast.ast_get_kind(s.ast_mod, it) == .Pat_List_Rest {
			inner := base.Node_Id(ast.ast_get_data(s.ast_mod, it).a)
			if inner != base.INVALID_NODE {
				infer_pattern(s, inner, list_ty, allow_refinement)
			}
		} else {
			infer_pattern(s, it, elem_ty, allow_refinement)
		}
	}
}

@(private = "file")
infer_pat_record :: proc(
	s: ^Sema,
	pat: base.Node_Id,
	expected: base.Type_Id,
	allow_refinement: bool,
) {
	d := ast.ast_get_data(s.ast_mod, pat)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	entries: Dyn_Buf(Row_Entry)
	buf_init(&entries, u32(MAX_ROW_LEN))
	defer buf_destroy(&entries, s.scratch_alloc)
	for raw in items {
		fn_node := base.Node_Id(raw)
		fd := ast.ast_get_data(s.ast_mod, fn_node)
		label := map_ast_str(s, base.Str_Id(fd.a))
		ft, _ := tp_new_var(&s.tp, s.current_level)
		_, _ = buf_push(&entries, s.scratch_alloc, make_row_entry(s.interner, label, ft))
	}
	tail, _ := tp_new_row_var(&s.tp, .Record, s.current_level)
	row, _ := tp_new_row(&s.tp, .Record, buf_slice(&entries), tail, s.current_level)
	rec_ty, _ := tp_new_record(&s.tp, row)
	emit_unify_diag(s, unify_types(&s.uc, rec_ty, expected), ast.ast_get_span(s.ast_mod, pat))
	for raw, idx in items {
		fd := ast.ast_get_data(s.ast_mod, base.Node_Id(raw))
		ft := resolve_type_root(&s.tp, entries.items[idx].payload)
		infer_pattern(s, base.Node_Id(fd.b), ft, allow_refinement)
	}
}

@(private = "file")
infer_pat_ctor :: proc(
	s: ^Sema,
	pat: base.Node_Id,
	expected: base.Type_Id,
	allow_refinement: bool,
) {
	d := ast.ast_get_data(s.ast_mod, pat)
	span := ast.ast_get_span(s.ast_mod, pat)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	if len(items) == 0 {
		return
	}
	head := base.Node_Id(items[0])
	args := items[1:]
	if ast.ast_get_kind(s.ast_mod, head) == .Ident_Upper {
		cname := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, head).a))
		if cname == s.prelude.s_none {
			s.node_res[u32(pat)] = Node_Res{kind = .Option_None}
			elem, _ := tp_new_var(&s.tp, s.current_level)
			opt, _ := tp_new_option(&s.tp, elem)
			emit_unify_diag(s, unify_types(&s.uc, opt, expected), span)
			return
		}
		if cname == s.prelude.s_some {
			s.node_res[u32(pat)] = Node_Res{kind = .Option_Some}
			elem, _ := tp_new_var(&s.tp, s.current_level)
			opt, _ := tp_new_option(&s.tp, elem)
			emit_unify_diag(s, unify_types(&s.uc, opt, expected), span)
			if len(args) != 1 {
				emit_sema_error(s, .E0040_Arity_Mismatch, span, "Some expects 1 argument")
				return
			}
			infer_pattern(s, base.Node_Id(args[0]), resolve_type_root(&s.tp, elem), allow_refinement)
			return
		}
		if def_id, ok := find_local_type_def(s, cname); ok {
			td := s.type_defs.items[u32(def_id)]
			if td.kind == .Distinct {
				s.node_res[u32(pat)] = Node_Res{kind = .Distinct_Ctor, id = u32(def_id)}
				dty, _ := tp_new_nominal(&s.tp, .Distinct, def_id, nil)
				emit_unify_diag(s, unify_types(&s.uc, dty, expected), span)
				if len(args) == 1 {
					infer_pattern(s, base.Node_Id(args[0]), td.underlying_type, allow_refinement)
				}
				return
			}
			if td.kind == .Record && len(args) == 1 &&
			   ast.ast_get_kind(s.ast_mod, base.Node_Id(args[0])) == .Pat_Record {
				s.node_res[u32(pat)] = Node_Res{kind = .Named_Record_Ctor, id = u32(def_id)}
				targs: Dyn_Buf(base.Type_Id)
				buf_init(&targs, max(u32(1), u32(td.tparams_len)))
				defer buf_destroy(&targs, s.scratch_alloc)
				for i := u16(0); i < td.tparams_len; i += 1 {
					v, _ := tp_new_var(&s.tp, s.current_level)
					_, _ = buf_push(&targs, s.scratch_alloc, v)
				}
				rec_ty := build_named_record_type(s, def_id, buf_slice(&targs))
				emit_unify_diag(s, unify_types(&s.uc, rec_ty, expected), span)
				infer_pattern(s, base.Node_Id(args[0]), rec_ty, allow_refinement)
				return
			}
		}
	}
	ctor_id, ok := resolve_ctor_path(s, head, expected, span)
	if !ok {
		return
	}
	s.node_res[u32(pat)] = Node_Res{kind = .Ctor, id = u32(ctor_id)}
	infer_pat_ctor_fields(s, pat, ctor_id, args, expected, allow_refinement, span)
}

@(private = "file")
is_ctor_pat_record_arg :: proc(s: ^Sema, cd: Ctor_Def, args: []u32) -> bool {
	if !cd.has_named_fields || len(args) != 1 {
		return false
	}
	rp := base.Node_Id(args[0])
	if ast.ast_get_kind(s.ast_mod, rp) != .Pat_Record {
		return false
	}
	if cd.fields_len != 1 {
		return true
	}
	f0 := s.field_defs.items[cd.fields_start]
	rd := ast.ast_get_data(s.ast_mod, rp)
	for raw in ast.ast_get_extra_slice(s.ast_mod, rd.a, rd.b) {
		it := base.Node_Id(raw)
		if ast.ast_get_kind(s.ast_mod, it) == .Pat_Record_Field &&
		   map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, it).a)) == f0.name {
			return true
		}
	}
	rf0 := resolve_type_root(&s.tp, f0.type_id)
	return rf0 == base.INVALID_TYPE || s.tp.kinds.items[u32(rf0)] != .Record
}

@(private = "file")
infer_pat_ctor_named_list :: proc(
	s: ^Sema,
	cd: Ctor_Def,
	field_pats: []u32,
	targs: []base.Type_Id,
	allow_refinement: bool,
	span: base.Byte_Span,
) {
	for raw in field_pats {
		an := base.Node_Id(raw)
		if ast.ast_get_kind(s.ast_mod, an) != .Pat_Record_Field {
			continue
		}
		fd := ast.ast_get_data(s.ast_mod, an)
		fname := map_ast_str(s, base.Str_Id(fd.a))
		matched := false
		for f := u32(0); f < u32(cd.fields_len); f += 1 {
			cf := s.field_defs.items[cd.fields_start + f]
			if cf.name == fname {
				ft := subst_gen_args(s, cf.type_id, targs) if len(targs) > 0 else cf.type_id
				infer_pattern(s, base.Node_Id(fd.b), resolve_type_root(&s.tp, ft), allow_refinement)
				matched = true
				break
			}
		}
		if !matched {
			emit_sema_error(s, .E0041_Missing_Record_Field, span, "unknown constructor field")
		}
	}
}

@(private = "file")
infer_pat_ctor_fields :: proc(
	s: ^Sema,
	pat: base.Node_Id,
	ctor_id: Ctor_Def_Id,
	args: []u32,
	expected: base.Type_Id,
	allow_refinement: bool,
	span: base.Byte_Span,
) {
	cd := s.ctor_defs.items[u32(ctor_id)]
	td := s.type_defs.items[u32(cd.owner_type)]
	targs: Dyn_Buf(base.Type_Id)
	buf_init(&targs, 16)
	defer buf_destroy(&targs, s.scratch_alloc)
	for i := u16(0); i < td.tparams_len; i += 1 {
		v, _ := tp_new_var(&s.tp, s.current_level)
		_, _ = buf_push(&targs, s.scratch_alloc, v)
	}
	vty, _ := tp_new_nominal(&s.tp, .Variant, cd.owner_type, buf_slice(&targs))
	emit_unify_diag(s, unify_types(&s.uc, vty, expected), span)
	if is_ctor_pat_record_arg(s, cd, args) {
		rp := base.Node_Id(args[0])
		rd := ast.ast_get_data(s.ast_mod, rp)
		s.node_types[u32(rp)] = vty
		s.node_res[u32(pat)].flags |= NODE_FLAG_CTOR_PAT_RECORD
		infer_pat_ctor_named_list(
			s, cd, ast.ast_get_extra_slice(s.ast_mod, rd.a, rd.b), buf_slice(&targs), allow_refinement, span,
		)
		return
	}
	all_named := len(args) > 0
	for raw in args {
		if ast.ast_get_kind(s.ast_mod, base.Node_Id(raw)) != .Pat_Record_Field {
			all_named = false
			break
		}
	}
	if all_named {
		infer_pat_ctor_named_list(s, cd, args, buf_slice(&targs), allow_refinement, span)
		return
	}
	if len(args) != int(cd.fields_len) {
		emit_sema_error(s, .E0040_Arity_Mismatch, span, "constructor pattern arity mismatch")
		return
	}
	for raw, idx in args {
		an := base.Node_Id(raw)
		if ast.ast_get_kind(s.ast_mod, an) == .Pat_Record_Field {
			one := [1]u32{raw}
			infer_pat_ctor_named_list(s, cd, one[:], buf_slice(&targs), allow_refinement, span)
		} else {
			ft := s.field_defs.items[cd.fields_start + u32(idx)].type_id
			if targs.count > 0 {
				ft = subst_gen_args(s, ft, buf_slice(&targs))
			}
			infer_pattern(s, an, resolve_type_root(&s.tp, ft), allow_refinement)
		}
	}
}

@(private = "file")
infer_pat_or :: proc(
	s: ^Sema,
	pat: base.Node_Id,
	expected: base.Type_Id,
	allow_refinement: bool,
) {
	d := ast.ast_get_data(s.ast_mod, pat)
	span := ast.ast_get_span(s.ast_mod, pat)
	lhs := base.Node_Id(d.a)
	rhs := base.Node_Id(d.b)
	mark_a := s.scopes.count
	infer_pattern(s, lhs, expected, allow_refinement)
	left_binders: Dyn_Buf(Or_Binder)
	buf_init(&left_binders, 32)
	defer buf_destroy(&left_binders, s.scratch_alloc)
	for i := mark_a; i < s.scopes.count; i += 1 {
		se := s.scopes.items[i]
		_, _ = buf_push(&left_binders, s.scratch_alloc, Or_Binder{
			name      = se.name,
			local_sym = se.local_sym,
			ty        = s.locals.items[u32(se.local_sym)].type_id,
		})
	}
	s.scopes.count = mark_a
	infer_pattern(s, rhs, expected, allow_refinement)
	right_cnt := s.scopes.count - mark_a
	if right_cnt != left_binders.count {
		emit_sema_error(s, .E0044_Or_Pattern_Binder_Mismatch, span, "or-pattern binder set mismatch")
	} else {
		for i := mark_a; i < s.scopes.count; i += 1 {
			rse := s.scopes.items[i]
			matched := false
			for lb in buf_slice(&left_binders) {
				if lb.name == rse.name {
					emit_unify_diag(s, unify_types(&s.uc, s.locals.items[u32(rse.local_sym)].type_id, lb.ty), span)
					rebind_pat_ident_to_local(s, rhs, rse.local_sym, lb.local_sym)
					matched = true
					break
				}
			}
			if !matched {
				emit_sema_error(
					s, .E0044_Or_Pattern_Binder_Mismatch, span, "or-pattern binder names must match",
				)
			}
		}
	}
	s.scopes.count = mark_a
	for lb in buf_slice(&left_binders) {
		_, _ = buf_push(&s.scopes, s.comp_alloc, Scope_Entry{
			name      = lb.name,
			local_sym = lb.local_sym,
			depth     = s.scope_frames.count,
		})
	}
}

@(private = "file")
rebind_pat_ident_to_local :: proc(
	s: ^Sema,
	root: base.Node_Id,
	old_loc: Local_Sym,
	new_loc: Local_Sym,
) {
	if root == base.INVALID_NODE {
		return
	}
	k := ast.ast_get_kind(s.ast_mod, root)
	d := ast.ast_get_data(s.ast_mod, root)
	if k == .Pat_Ident && s.node_res[u32(root)].kind == .Local &&
	   Local_Sym(s.node_res[u32(root)].id) == old_loc {
		s.node_res[u32(root)].id = u32(new_loc)
		return
	}
	if k == .Pat_Or {
		rebind_pat_ident_to_local(s, base.Node_Id(d.a), old_loc, new_loc)
		rebind_pat_ident_to_local(s, base.Node_Id(d.b), old_loc, new_loc)
		return
	}
	if k == .Pat_Record_Field {
		rebind_pat_ident_to_local(s, base.Node_Id(d.b), old_loc, new_loc)
		return
	}
	if k == .Pat_List_Rest {
		rebind_pat_ident_to_local(s, base.Node_Id(d.a), old_loc, new_loc)
		return
	}
	if k == .Pat_Ctor || k == .Pat_Tuple || k == .Pat_List || k == .Pat_Record {
		items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
		start := 1 if k == .Pat_Ctor else 0
		for i := start; i < len(items); i += 1 {
			rebind_pat_ident_to_local(s, base.Node_Id(items[i]), old_loc, new_loc)
		}
	}
}
