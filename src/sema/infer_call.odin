package sema

import "exp:ast"
import "exp:base"

@(private = "file")
resolve_expected_variant_td :: proc(s: ^Sema, expected: base.Type_Id) -> Type_Def_Id {
	if expected == base.INVALID_TYPE {
		return INVALID_TYPE_DEF
	}
	rexp := resolve_type_root(&s.tp, expected)
	if rexp != base.INVALID_TYPE && s.tp.kinds.items[u32(rexp)] == .Variant {
		return Type_Def_Id(s.tp.a.items[u32(rexp)])
	}
	return INVALID_TYPE_DEF
}

resolve_ctor_path :: proc(
	s: ^Sema,
	head: base.Node_Id,
	expected: base.Type_Id,
	span: base.Byte_Span,
) -> (Ctor_Def_Id, bool) {
	hk := ast.ast_get_kind(s.ast_mod, head)
	hd := ast.ast_get_data(s.ast_mod, head)
	if hk == .Path_Expr {
		segs := ast.ast_get_extra_slice(s.ast_mod, hd.a, hd.b)
		if len(segs) == 2 {
			t_sym := map_ast_str(s, base.Str_Id(segs[0]))
			c_sym := map_ast_str(s, base.Str_Id(segs[1]))
			if td_id, ok := find_local_type_def(s, t_sym); ok {
				if cid, cok := find_ctor_in_type(s, td_id, c_sym); cok {
					return cid, true
				}
			}
			if imp, iok := find_import_by_alias(s, t_sym); iok {
				cid, cnt := find_imported_ctor(
					s, imp.module_id, c_sym, resolve_expected_variant_td(s, expected),
				)
				if cnt == 1 {
					return cid, true
				}
				if cnt > 1 {
					emit_sema_error(
						s, .E0032_Ambiguous_Constructor, span,
						"ambiguous imported constructor; qualify as mod.Type.Ctor",
					)
					return INVALID_CTOR_DEF, false
				}
			}
			emit_sema_error(s, .E0029_Unresolved_Name, span, "unresolved qualified constructor")
			return INVALID_CTOR_DEF, false
		}
		if len(segs) == 3 {
			m_sym := map_ast_str(s, base.Str_Id(segs[0]))
			t_sym := map_ast_str(s, base.Str_Id(segs[1]))
			c_sym := map_ast_str(s, base.Str_Id(segs[2]))
			if imp, iok := find_import_by_alias(s, m_sym); iok {
				if td_id, tok := find_imported_type(s, imp.module_id, t_sym); tok {
					if cid, cok := find_ctor_in_type(s, td_id, c_sym); cok {
						return cid, true
					}
				}
			}
			emit_sema_error(s, .E0029_Unresolved_Name, span, "unresolved imported constructor")
			return INVALID_CTOR_DEF, false
		}
	}
	if hk == .Ident_Upper {
		cname := map_ast_str(s, base.Str_Id(hd.a))
		return resolve_bare_ctor(s, cname, expected, span)
	}
	emit_sema_error(s, .E0029_Unresolved_Name, span, "unresolved constructor")
	return INVALID_CTOR_DEF, false
}

resolve_bare_ctor :: proc(
	s: ^Sema,
	cname: base.Str_Id,
	expected: base.Type_Id,
	span: base.Byte_Span,
) -> (Ctor_Def_Id, bool) {
	if expected != base.INVALID_TYPE {
		rexp := resolve_type_root(&s.tp, expected)
		if rexp != base.INVALID_TYPE && s.tp.kinds.items[u32(rexp)] == .Variant {
			td_id := Type_Def_Id(s.tp.a.items[u32(rexp)])
			if cid, ok := find_ctor_in_type(s, td_id, cname); ok {
				return cid, true
			}
		}
	}
	if len(s.ctor_name_idx.entries) > 0 {
		val, found := sym_index_find(&s.ctor_name_idx, cname)
		if !found {
			emit_sema_error(s, .E0029_Unresolved_Name, span, "unresolved constructor")
			return INVALID_CTOR_DEF, false
		}
		if val != SYM_INDEX_AMBIG {
			return Ctor_Def_Id(val), true
		}
	}
	local_hit := INVALID_CTOR_DEF
	local_cnt: u32 = 0
	any_hit := INVALID_CTOR_DEF
	any_cnt: u32 = 0
	for i := u32(1); i < s.ctor_defs.count; i += 1 {
		cd := s.ctor_defs.items[i]
		if cd.name != cname {
			continue
		}
		any_hit = cd.id
		any_cnt += 1
		td := s.type_defs.items[u32(cd.owner_type)]
		if !td.is_imported && !td.is_builtin {
			local_hit = cd.id
			local_cnt += 1
		}
	}
	if any_cnt == 1 {
		return any_hit, true
	}
	if local_cnt == 1 {
		return local_hit, true
	}
	if local_cnt > 1 || any_cnt > 1 {
		emit_sema_error(
			s, .E0032_Ambiguous_Constructor, span, "ambiguous constructor; qualify as Type.Ctor",
		)
		return INVALID_CTOR_DEF, false
	}
	emit_sema_error(s, .E0029_Unresolved_Name, span, "unresolved constructor")
	return INVALID_CTOR_DEF, false
}

@(private = "file")
is_ctor_record_arg_call :: proc(
	s: ^Sema,
	td: Type_Def,
	cd: Ctor_Def,
	args: []u32,
) -> bool {
	if td.kind != .Struct || len(args) != 1 {
		return false
	}
	rec := base.Node_Id(args[0])
	if ast.ast_get_kind(s.ast_mod, rec) != .Record_Lit {
		return false
	}
	if cd.fields_len != 1 {
		return true
	}
	f0 := s.field_defs.items[cd.fields_start]
	rd := ast.ast_get_data(s.ast_mod, rec)
	items := ast.ast_get_extra_slice(s.ast_mod, rd.a, rd.b)
	for raw in items {
		it := base.Node_Id(raw)
		if ast.ast_get_kind(s.ast_mod, it) == .Record_Field {
			if map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, it).a)) == f0.name {
				return true
			}
		}
	}
	rf0 := resolve_type_root(&s.tp, f0.type_id)
	if rf0 != base.INVALID_TYPE && s.tp.kinds.items[u32(rf0)] == .Record {
		return len(items) == 0 && (f0.has_default || f0.is_opt_auto)
	}
	return true
}

@(private = "file")
infer_ctor_record_arg :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	ctor_id: Ctor_Def_Id,
	rec_node: base.Node_Id,
	targs: []base.Type_Id,
	vty: base.Type_Id,
	span: base.Byte_Span,
) -> base.Type_Id {
	cd := s.ctor_defs.items[u32(ctor_id)]
	rd := ast.ast_get_data(s.ast_mod, rec_node)
	items := ast.ast_get_extra_slice(s.ast_mod, rd.a, rd.b)
	seen_mask: u64 = 0
	for raw in items {
		it := base.Node_Id(raw)
		if ast.ast_get_kind(s.ast_mod, it) != .Record_Field {
			continue
		}
		fd := ast.ast_get_data(s.ast_mod, it)
		fname := map_ast_str(s, base.Str_Id(fd.a))
		val := base.Node_Id(fd.b)
		matched := false
		for f := u32(0); f < u32(cd.fields_len); f += 1 {
			cf := s.field_defs.items[cd.fields_start + f]
			if cf.name == fname {
				if f < 64 {
					if (seen_mask & (u64(1) << f)) != 0 {
						emit_sema_error(
							s, .E0033_Duplicate_Definition, ast.ast_get_span(s.ast_mod, it),
							"duplicate field in constructor call",
						)
					}
					seen_mask |= (u64(1) << f)
				}
				ft := subst_gen_args(s, cf.type_id, targs) if len(targs) > 0 else cf.type_id
				v := infer_expr(s, val, ft)
				emit_unify_diag(s, unify_assignable(s, v, ft), ast.ast_get_span(s.ast_mod, val))
				mark_esc_first_class(s, s.node_esc[u32(val)])
				matched = true
				break
			}
		}
		if !matched {
			emit_sema_error(s, .E0041_Missing_Record_Field, ast.ast_get_span(s.ast_mod, it), "unknown field")
		}
	}
	for f := u32(0); f < u32(cd.fields_len); f += 1 {
		cf := s.field_defs.items[cd.fields_start + f]
		if !cf.has_default && !cf.is_opt_auto && (f >= 64 || (seen_mask & (u64(1) << f)) == 0) {
			emit_sema_error(s, .E0041_Missing_Record_Field, span, "missing required struct field")
		}
	}
	s.node_types[u32(rec_node)] = vty
	s.node_res[u32(call_node)] = Node_Res{
		kind = .Ctor, id = u32(ctor_id), flags = NODE_FLAG_CTOR_RECORD_ARG,
	}
	return vty
}

@(private = "file")
check_ctor_missing_fields :: proc(
	s: ^Sema,
	cd: Ctor_Def,
	td: Type_Def,
	seen_mask: u64,
	has_named: bool,
	span: base.Byte_Span,
) {
	for f := u32(0); f < u32(cd.fields_len); f += 1 {
		if f < 64 && (seen_mask & (u64(1) << f)) != 0 {
			continue
		}
		cf := s.field_defs.items[cd.fields_start + f]
		if td.kind == .Struct && (cf.has_default || cf.is_opt_auto) {
			continue
		}
		if has_named {
			emit_sema_error(s, .E0041_Missing_Record_Field, span, "missing required field")
		} else {
			emit_sema_error(s, .E0040_Arity_Mismatch, span, "constructor argument count mismatch")
			break
		}
	}
}

@(private = "file")
infer_ctor_regular_args :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	ctor_id: Ctor_Def_Id,
	args: []u32,
	targs: []base.Type_Id,
	span: base.Byte_Span,
) {
	cd := s.ctor_defs.items[u32(ctor_id)]
	td := s.type_defs.items[u32(cd.owner_type)]
	seen_mask: u64 = 0
	has_named := false
	pos_idx := u32(0)
	for raw in args {
		an := base.Node_Id(raw)
		if ast.ast_get_kind(s.ast_mod, an) == .Named_Arg {
			has_named = true
			ad := ast.ast_get_data(s.ast_mod, an)
			fname := map_ast_str(s, base.Str_Id(ad.a))
			val_node := base.Node_Id(ad.b)
			found := false
			for f := u32(0); f < u32(cd.fields_len); f += 1 {
				cf := s.field_defs.items[cd.fields_start + f]
				if cf.name == fname {
					if f < 64 {
						if (seen_mask & (u64(1) << f)) != 0 {
							emit_sema_error(
								s, .E0033_Duplicate_Definition, ast.ast_get_span(s.ast_mod, an),
								"duplicate named argument in constructor call",
							)
						}
						seen_mask |= (u64(1) << f)
					}
					ft := subst_gen_args(s, cf.type_id, targs) if len(targs) > 0 else cf.type_id
					aty := infer_expr(s, val_node, ft)
					emit_unify_diag(s, unify_assignable(s, aty, ft), ast.ast_get_span(s.ast_mod, val_node))
					mark_esc_first_class(s, s.node_esc[u32(val_node)])
					found = true
					break
				}
			}
			if !found {
				emit_sema_error(
					s, .E0041_Missing_Record_Field, ast.ast_get_span(s.ast_mod, an), "unknown field",
				)
			}
		} else if has_named || pos_idx >= u32(cd.fields_len) {
			emit_sema_error(s, .E0040_Arity_Mismatch, span, "constructor argument count mismatch")
			return
		} else {
			cf := s.field_defs.items[cd.fields_start + pos_idx]
			if pos_idx < 64 {
				seen_mask |= (u64(1) << pos_idx)
			}
			ft := subst_gen_args(s, cf.type_id, targs) if len(targs) > 0 else cf.type_id
			aty := infer_expr(s, an, ft)
			emit_unify_diag(s, unify_assignable(s, aty, ft), ast.ast_get_span(s.ast_mod, an))
			mark_esc_first_class(s, s.node_esc[u32(an)])
			pos_idx += 1
		}
	}
	check_ctor_missing_fields(s, cd, td, seen_mask, has_named, span)
	s.node_res[u32(call_node)] = Node_Res{kind = .Ctor, id = u32(ctor_id)}
}

infer_ctor_call :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	ctor_id: Ctor_Def_Id,
	args: []u32,
	expected: base.Type_Id,
) -> base.Type_Id {
	span := ast.ast_get_span(s.ast_mod, call_node)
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
	if expected != base.INVALID_TYPE {
		_ = unify_types(&s.uc, vty, expected)
	}
	if is_ctor_record_arg_call(s, td, cd, args) {
		return infer_ctor_record_arg(
			s, call_node, ctor_id, base.Node_Id(args[0]), buf_slice(&targs), vty, span,
		)
	}
	infer_ctor_regular_args(s, call_node, ctor_id, args, buf_slice(&targs), span)
	return vty
}

infer_named_record_ctor_call :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	def_id: Type_Def_Id,
	args: []u32,
) -> base.Type_Id {
	span := ast.ast_get_span(s.ast_mod, call_node)
	td := s.type_defs.items[u32(def_id)]
	targs: Dyn_Buf(base.Type_Id)
	buf_init(&targs, max(u32(1), u32(td.tparams_len)))
	defer buf_destroy(&targs, s.scratch_alloc)
	for i := u16(0); i < td.tparams_len; i += 1 {
		v, _ := tp_new_var(&s.tp, s.current_level)
		_, _ = buf_push(&targs, s.scratch_alloc, v)
	}
	ta_slice := buf_slice(&targs)
	rec_ty := build_named_record_type(s, def_id, ta_slice)
	s.node_res[u32(call_node)] = Node_Res{kind = .Named_Record_Ctor, id = u32(def_id)}
	if len(args) == 1 && ast.ast_get_kind(s.ast_mod, base.Node_Id(args[0])) == .Record_Lit {
		_ = infer_record_lit_against_named(s, base.Node_Id(args[0]), def_id, rec_ty, ta_slice)
		s.node_esc[u32(call_node)] = s.node_esc[u32(base.Node_Id(args[0]))]
		return rec_ty
	}
	rec_esc := new_esc_node(s, .Second_Class)
	s.node_esc[u32(call_node)] = rec_esc
	seen_mask: u64 = 0
	for raw in args {
		an := base.Node_Id(raw)
		if ast.ast_get_kind(s.ast_mod, an) != .Named_Arg {
			emit_sema_error(s, .E0038_Type_Mismatch, ast.ast_get_span(s.ast_mod, an), "expected named field")
			continue
		}
		ad := ast.ast_get_data(s.ast_mod, an)
		fname := map_ast_str(s, base.Str_Id(ad.a))
		val_node := base.Node_Id(ad.b)
		matched := false
		for f := u32(0); f < u32(td.fields_len); f += 1 {
			fd := s.field_defs.items[td.fields_start + f]
			if fd.name == fname {
				if f < 64 {
					if (seen_mask & (u64(1) << f)) != 0 {
						emit_sema_error(
							s, .E0033_Duplicate_Definition, ast.ast_get_span(s.ast_mod, an),
							"duplicate named field",
						)
					}
					seen_mask |= (u64(1) << f)
				}
				ft := subst_gen_args(s, fd.type_id, ta_slice) if len(ta_slice) > 0 else fd.type_id
				vty := infer_expr(s, val_node, ft)
				emit_unify_diag(s, unify_assignable(s, vty, ft), ast.ast_get_span(s.ast_mod, val_node))
				fe := ensure_field_esc(s, rec_esc, fname)
				add_esc_flow_edge(s, s.node_esc[u32(val_node)], fe)
				matched = true
				break
			}
		}
		if !matched {
			emit_sema_error(s, .E0041_Missing_Record_Field, ast.ast_get_span(s.ast_mod, an), "unknown field")
		}
	}
	for f := u32(0); f < u32(td.fields_len); f += 1 {
		fd := s.field_defs.items[td.fields_start + f]
		if !fd.has_default && !fd.is_opt_auto && (f >= 64 || (seen_mask & (u64(1) << f)) == 0) {
			emit_sema_error(s, .E0041_Missing_Record_Field, span, "missing required record field")
		}
	}
	return rec_ty
}

named_record_all_defaulted :: proc(s: ^Sema, def_id: Type_Def_Id) -> bool {
	td := s.type_defs.items[u32(def_id)]
	if td.kind != .Record {
		return false
	}
	for f := u32(0); f < u32(td.fields_len); f += 1 {
		fd := s.field_defs.items[td.fields_start + f]
		if !fd.has_default && !fd.is_opt_auto {
			return false
		}
	}
	return true
}

infer_prelude_fn_call :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	kind: Prelude_Fn_Kind,
	args: []u32,
	expected: base.Type_Id,
) -> base.Type_Id {
	span := ast.ast_get_span(s.ast_mod, call_node)
	s.node_res[u32(call_node)] = Node_Res{kind = .Prelude_Fn, id = u32(kind)}
	switch kind {
	case .None:
		return base.INVALID_TYPE
	case .Print, .Show:
		if len(args) != 1 {
			emit_sema_error(s, .E0040_Arity_Mismatch, span, "expected 1 argument")
			return TY_UNIT if kind == .Print else TY_STRING
		}
		aty := infer_expr(s, base.Node_Id(args[0]), base.INVALID_TYPE)
		queue_ability_check(s, aty, ABIL_SHOW, span)
		return TY_UNIT if kind == .Print else TY_STRING
	case .Panic:
		if len(args) != 1 {
			emit_sema_error(s, .E0040_Arity_Mismatch, span, "panic expects 1 String argument")
			return TY_NEVER
		}
		aty := infer_expr(s, base.Node_Id(args[0]), TY_STRING)
		emit_unify_diag(s, unify_types(&s.uc, aty, TY_STRING), span)
		return TY_NEVER
	case .Assert:
		if len(args) < 1 || len(args) > 2 {
			emit_sema_error(s, .E0040_Arity_Mismatch, span, "assert expects 1 or 2 arguments")
			return TY_UNIT
		}
		cty := infer_expr(s, base.Node_Id(args[0]), TY_BOOL)
		emit_unify_diag(s, unify_types(&s.uc, cty, TY_BOOL), span)
		if len(args) == 2 {
			mty := infer_expr(s, base.Node_Id(args[1]), TY_STRING)
			emit_unify_diag(s, unify_types(&s.uc, mty, TY_STRING), span)
		}
		return TY_UNIT
	case .Assert_Eq:
		if len(args) != 2 {
			emit_sema_error(s, .E0040_Arity_Mismatch, span, "assertEq expects 2 arguments")
			return TY_UNIT
		}
		t0 := infer_expr(s, base.Node_Id(args[0]), base.INVALID_TYPE)
		t1 := infer_expr(s, base.Node_Id(args[1]), t0)
		emit_unify_diag(s, unify_types(&s.uc, t0, t1), span)
		queue_ability_check(s, t0, ABIL_EQ, span)
		return TY_UNIT
	case .Test:
		return infer_test_call(s, call_node, args, span)
	case .Fail:
		return infer_fail_call(s, call_node, args)
	case .Escape:
		return infer_escape_call_full(s, call_node, args, expected)
	case .Ref_Eq:
		if len(args) != 2 {
			emit_sema_error(s, .E0040_Arity_Mismatch, span, "refEq expects 2 arguments")
			return TY_BOOL
		}
		t0 := infer_expr(s, base.Node_Id(args[0]), base.INVALID_TYPE)
		t1 := infer_expr(s, base.Node_Id(args[1]), base.INVALID_TYPE)
		if !is_opaque_subtype(s, t0, t1) && !is_opaque_subtype(s, t1, t0) {
			emit_unify_diag(s, unify_types(&s.uc, t0, t1), span)
		}
		return TY_BOOL
	}
	unreachable()
}

@(private = "file")
infer_test_call :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	args: []u32,
	span: base.Byte_Span,
) -> base.Type_Id {
	if len(args) != 2 {
		emit_sema_error(s, .E0040_Arity_Mismatch, span, "test expects (name, body)")
		return TY_UNIT
	}
	name_node := base.Node_Id(args[0])
	body_node := base.Node_Id(args[1])
	nty := infer_expr(s, name_node, TY_STRING)
	emit_unify_diag(s, unify_types(&s.uc, nty, TY_STRING), span)
	eff_r, _ := tp_new_row_var(&s.tp, .Effect, s.current_level)
	err_r, _ := tp_new_row_var(&s.tp, .Error, s.current_level)
	fn_ty, _ := tp_new_fn(&s.tp, nil, TY_UNIT, eff_r, err_r)
	bty := infer_expr(s, body_node, fn_ty)
	emit_unify_diag(s, unify_types(&s.uc, bty, fn_ty), span)
	tname_str := get_ast_string_lit(s, name_node)
	tname, _ := base.intern_string(s.interner, tname_str)
	_, _ = buf_push(&s.tests, s.comp_alloc, Test_Call_Desc{
		ast_node     = call_node,
		name         = tname,
		body         = body_node,
		span         = span,
		body_eff_row = eff_r,
		body_err_row = err_r,
	})
	return TY_UNIT
}

@(private = "file")
infer_row_map_or_fold :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	is_fold: bool,
	args: []u32,
) -> base.Type_Id {
	span := ast.ast_get_span(s.ast_mod, call_node)
	want_args := 3 if is_fold else 2
	if len(args) != want_args {
		emit_sema_error(s, .E0040_Arity_Mismatch, span, "wrong arity for Row operation")
		return base.INVALID_TYPE
	}
	rec_ty := resolve_type_root(&s.tp, infer_expr(s, base.Node_Id(args[0]), base.INVALID_TYPE))
	if rec_ty == base.INVALID_TYPE || s.tp.kinds.items[u32(rec_ty)] != .Record {
		emit_sema_error(s, .E0038_Type_Mismatch, span, "Row operation requires a record value")
		return base.INVALID_TYPE
	}
	row_id := resolve_row_root(&s.tp, base.Row_Id(s.tp.a.items[u32(rec_ty)]))
	entries := get_row_entries(&s.tp, row_id)
	if is_fold {
		return infer_row_fold_fields(
			s, call_node, rec_ty, entries, base.Node_Id(args[1]), base.Node_Id(args[2]), span,
		)
	}
	return infer_row_map_fields(s, call_node, rec_ty, entries, base.Node_Id(args[1]), span)
}

@(private = "file")
infer_row_map_fields :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	rec_ty: base.Type_Id,
	entries: []Row_Entry,
	cb_node: base.Node_Id,
	span: base.Byte_Span,
) -> base.Type_Id {
	out_entries: Dyn_Buf(Row_Entry)
	buf_init(&out_entries, u32(MAX_ROW_LEN))
	defer buf_destroy(&out_entries, s.scratch_alloc)
	f_base := s.row_field_insts.count
	for e in entries {
		s.row_map_steps += 1
		if s.row_map_steps > MAX_ROW_MAP_STEPS {
			emit_sema_error(s, .E0028_Max_Capacity_Exceeded, span, "Row.map step limit exceeded")
			return base.INVALID_TYPE
		}
		out_v, _ := tp_new_var(&s.tp, s.current_level)
		p := [1]base.Type_Id{e.payload}
		cb_exp, _ := tp_new_fn(&s.tp, p[:], out_v, s.current_eff_row, s.current_err_row)
		cb_ty := infer_expr(s, cb_node, cb_exp)
		emit_unify_diag(s, unify_types(&s.uc, cb_ty, cb_exp), span)
		res_out := resolve_type_root(&s.tp, out_v)
		_, _ = buf_push(&out_entries, s.scratch_alloc, make_row_entry(s.interner, e.label_sym, res_out))
		_, _ = buf_push(&s.row_field_insts, s.comp_alloc, Row_Field_Inst{
			label_sym = e.label_sym, in_type = e.payload, out_type = res_out, cb_type = cb_ty,
		})
	}
	out_row, _ := tp_new_row(&s.tp, .Record, buf_slice(&out_entries), base.INVALID_ROW)
	out_rec, _ := tp_new_record(&s.tp, out_row)
	_, _ = buf_push(&s.row_map_insts, s.comp_alloc, Row_Map_Inst{
		call_node = call_node, is_fold = false, rec_type = rec_ty, out_type = out_rec,
		cb_node = cb_node, field_base = f_base, field_len = u16(len(entries)),
	})
	s.node_res[u32(call_node)] = Node_Res{
		kind = .Prelude_Static, id = u32(Prelude_Static_Kind.Row_Map),
	}
	return out_rec
}

@(private = "file")
infer_row_fold_fields :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	rec_ty: base.Type_Id,
	entries: []Row_Entry,
	init_node: base.Node_Id,
	cb_node: base.Node_Id,
	span: base.Byte_Span,
) -> base.Type_Id {
	acc_ty := infer_expr(s, init_node, base.INVALID_TYPE)
	f_base := s.row_field_insts.count
	for e in entries {
		s.row_map_steps += 1
		if s.row_map_steps > MAX_ROW_MAP_STEPS {
			emit_sema_error(s, .E0028_Max_Capacity_Exceeded, span, "Row.fold step limit exceeded")
			return acc_ty
		}
		p := [2]base.Type_Id{acc_ty, e.payload}
		cb_exp, _ := tp_new_fn(&s.tp, p[:], acc_ty, s.current_eff_row, s.current_err_row)
		cb_ty := infer_expr(s, cb_node, cb_exp)
		emit_unify_diag(s, unify_types(&s.uc, cb_ty, cb_exp), span)
		_, _ = buf_push(&s.row_field_insts, s.comp_alloc, Row_Field_Inst{
			label_sym = e.label_sym, in_type = e.payload, out_type = acc_ty, cb_type = cb_ty,
		})
	}
	_, _ = buf_push(&s.row_map_insts, s.comp_alloc, Row_Map_Inst{
		call_node = call_node, is_fold = true, rec_type = rec_ty, out_type = acc_ty,
		cb_node = cb_node, field_base = f_base, field_len = u16(len(entries)),
	})
	s.node_res[u32(call_node)] = Node_Res{
		kind = .Prelude_Static, id = u32(Prelude_Static_Kind.Row_Fold),
	}
	return resolve_type_root(&s.tp, acc_ty)
}

@(private = "file")
infer_prelude_static_coll :: proc(
	s: ^Sema,
	kind: Prelude_Static_Kind,
	args: []u32,
	expected: base.Type_Id,
	span: base.Byte_Span,
) -> base.Type_Id {
	switch kind {
	case .Vector_New:
		elem, _ := tp_new_var(&s.tp, s.current_level)
		vty, _ := tp_new_vector(&s.tp, elem)
		if expected != base.INVALID_TYPE {
			_ = unify_types(&s.uc, vty, expected)
		}
		return vty
	case .Vector_From_List:
		elem, _ := tp_new_var(&s.tp, s.current_level)
		lty, _ := tp_new_list(&s.tp, elem)
		if len(args) == 1 {
			emit_unify_diag(s, unify_types(&s.uc, infer_expr(s, base.Node_Id(args[0]), lty), lty), span)
		}
		vty, _ := tp_new_vector(&s.tp, resolve_type_root(&s.tp, elem))
		return vty
	case .Bytes_New:
		lty, _ := tp_new_list(&s.tp, TY_INT)
		if len(args) == 1 {
			emit_unify_diag(s, unify_types(&s.uc, infer_expr(s, base.Node_Id(args[0]), lty), lty), span)
		}
		return TY_BYTES
	case .String_From_Bytes:
		if len(args) == 1 {
			aty := infer_expr(s, base.Node_Id(args[0]), TY_BYTES)
			emit_unify_diag(s, unify_types(&s.uc, aty, TY_BYTES), span)
		}
		return TY_STRING
	case .Map_From_List:
		kt, _ := tp_new_var(&s.tp, s.current_level)
		vt, _ := tp_new_var(&s.tp, s.current_level)
		ps := [2]base.Type_Id{kt, vt}
		tup, _ := tp_new_tuple(&s.tp, ps[:])
		lty, _ := tp_new_list(&s.tp, tup)
		if len(args) == 1 {
			emit_unify_diag(s, unify_types(&s.uc, infer_expr(s, base.Node_Id(args[0]), lty), lty), span)
		}
		mty, _ := tp_new_map(&s.tp, resolve_type_root(&s.tp, kt), resolve_type_root(&s.tp, vt))
		return mty
	case .None, .Row_Map, .Row_Fold, .Ref_New, .Float_Pi, .Channel_New, .Channel_Bounded,
		.Semaphore_New, .Async_Scope, .Async_Spawn, .Async_All, .Async_Race, .Async_Timeout,
		.Async_Retry, .Async_Parallel, .Async_Sleep, .Async_Now, .Async_Yield,
		.Async_Signal, .Async_On_Cancel:
		unreachable()
	}
	unreachable()
}

@(private = "file")
infer_prelude_static_call :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	kind: Prelude_Static_Kind,
	args: []u32,
	expected: base.Type_Id,
) -> base.Type_Id {
	span := ast.ast_get_span(s.ast_mod, call_node)
	s.node_res[u32(call_node)] = Node_Res{kind = .Prelude_Static, id = u32(kind)}
	switch kind {
	case .Row_Map:
		return infer_row_map_or_fold(s, call_node, false, args)
	case .Row_Fold:
		return infer_row_map_or_fold(s, call_node, true, args)
	case .Ref_New:
		if len(args) != 1 {
			emit_sema_error(s, .E0040_Arity_Mismatch, span, "Ref.new expects 1 argument")
			return base.INVALID_TYPE
		}
		vty := infer_expr(s, base.Node_Id(args[0]), base.INVALID_TYPE)
		mark_esc_first_class(s, s.node_esc[u32(base.Node_Id(args[0]))])
		rty, _ := tp_new_ref(&s.tp, vty)
		return rty
	case .Vector_New, .Vector_From_List, .Bytes_New, .String_From_Bytes, .Map_From_List:
		return infer_prelude_static_coll(s, kind, args, expected, span)
	case .Channel_New, .Channel_Bounded:
		elem, _ := tp_new_var(&s.tp, s.current_level)
		if kind == .Channel_Bounded && len(args) == 1 {
			_ = unify_types(&s.uc, infer_expr(s, base.Node_Id(args[0]), TY_INT), TY_INT)
		}
		cty, _ := tp_new_channel(&s.tp, elem)
		return cty
	case .Semaphore_New:
		if len(args) == 1 {
			_ = unify_types(&s.uc, infer_expr(s, base.Node_Id(args[0]), TY_INT), TY_INT)
		}
		sty, _ := tp_new_semaphore(&s.tp)
		return sty
	case .Async_Scope, .Async_Spawn, .Async_All, .Async_Race, .Async_Timeout, .Async_Retry,
		.Async_Parallel, .Async_Sleep, .Async_Now, .Async_Yield,
		.Async_Signal, .Async_On_Cancel:
		return infer_async_static_call(s, call_node, kind, args, expected, span)
	case .None, .Float_Pi:
		for raw in args {
			_ = infer_expr(s, base.Node_Id(raw), base.INVALID_TYPE)
		}
		v, _ := tp_new_var(&s.tp, s.current_level)
		return v
	}
	unreachable()
}

@(private = "file")
push_method_sig :: proc(
	s: ^Sema,
	ps: []base.Type_Id,
	ret: base.Type_Id,
	needs_ord: bool = false,
) -> ([]base.Type_Id, base.Type_Id, bool) {
	res_ps, _ := buf_push_slice(&s.tp.type_args, s.comp_alloc, ps)
	return s.tp.type_args.items[res_ps:res_ps + u32(len(ps))], ret, needs_ord
}

@(private = "file")
build_prelude_method_sig :: proc(
	s: ^Sema,
	recv_ty: base.Type_Id,
	kind: Prelude_Method_Kind,
) -> ([]base.Type_Id, base.Type_Id, bool) {
	ps: [2]base.Type_Id
	p_cnt := 0
	ret := TY_UNIT
	needs_ord := false
	elem := base.Type_Id(s.tp.a.items[u32(recv_ty)])
	val := base.Type_Id(s.tp.b.items[u32(recv_ty)])
	switch kind {
	case .Int_Abs, .Int_Ms, .Int_S, .List_Len, .Vec_Len, .Map_Len, .Str_Len, .Str_Len_Bytes,
		.Str_Len_Chars, .Bytes_Len:
		ret = TY_INT
	case .Fiber_Status:
		ret = s.ty_fiber_status
	case .Int_To_Float, .Float_Abs:
		ret = TY_FLOAT
	case .Distinct_Value:
		ret = s.type_defs.items[s.tp.a.items[u32(recv_ty)]].underlying_type
	case .Opt_Unwrap, .Ref_Get, .Fiber_Join:
		ret = elem
	case .Opt_Is_Some, .Opt_Is_None, .List_Is_Empty, .Vec_Is_Empty, .Map_Is_Empty, .Str_Is_Empty:
		ret = TY_BOOL
	case .Opt_Unwrap_Or:
		ps[0], p_cnt, ret = elem, 1, elem
	case .Ref_Set, .Chan_Send:
		ps[0], p_cnt, ret = elem, 1, TY_UNIT
	case .List_Get, .Vec_Get:
		ps[0], p_cnt = TY_INT, 1
		ret, _ = tp_new_option(&s.tp, elem)
	case .List_Set, .Vec_Set:
		ps[0], ps[1], p_cnt, ret = TY_INT, elem, 2, recv_ty
	case .List_Push, .Vec_Push:
		ps[0], p_cnt, ret = elem, 1, recv_ty
	case .List_Pop, .Vec_Pop:
		pair := [2]base.Type_Id{recv_ty, elem}
		tup, _ := tp_new_tuple(&s.tp, pair[:])
		ret, _ = tp_new_option(&s.tp, tup)
	case .List_Append:
		ps[0], p_cnt, ret = recv_ty, 1, recv_ty
	case .List_Reverse:
		ret = recv_ty
	case .List_Sort:
		ret, needs_ord = recv_ty, true
	case .List_Contains:
		ps[0], p_cnt, ret = elem, 1, TY_BOOL
	case .List_Index_Of:
		ps[0], p_cnt = elem, 1
		ret, _ = tp_new_option(&s.tp, TY_INT)
	case .List_Slice, .Vec_Slice:
		ps[0], ps[1], p_cnt, ret = TY_INT, TY_INT, 2, recv_ty
	case .Vec_To_List:
		ret, _ = tp_new_list(&s.tp, elem)
	case .List_Join:
		_ = unify_types(&s.uc, elem, TY_STRING)
		ps[0], p_cnt, ret = TY_STRING, 1, TY_STRING
	case .None, .List_Map, .List_Filter, .List_Fold, .List_Each, .List_Any, .List_All,
		.List_Flat_Map, .List_Zip, .Map_Get, .Map_Set, .Map_Delete, .Map_Contains, .Map_Keys,
		.Map_Values, .Map_Entries, .Map_Merge, .Str_Contains, .Str_Starts_With, .Str_Ends_With,
		.Str_Index_Of, .Str_Slice, .Str_Trim, .Str_To_Upper, .Str_To_Lower, .Str_Split,
		.Str_Replace, .Str_To_Int, .Str_To_Float, .Str_To_Bytes, .Bytes_Get, .Bytes_Set,
		.Bytes_Slice, .Bytes_Concat, .Bytes_To_String, .Chan_Receive, .Chan_Close, .Chan_Each,
		.Sem_Hold, .Fiber_Cancel:
		return build_prelude_method_sig_b(s, recv_ty, elem, val, kind)
	}
	return push_method_sig(s, ps[:p_cnt], ret, needs_ord)
}

@(private = "file")
make_open_cb_fn :: proc(s: ^Sema, ps: []base.Type_Id, ret: base.Type_Id) -> base.Type_Id {
	ce, _ := tp_new_row_var(&s.tp, .Effect, s.current_level)
	cu, _ := tp_new_row_var(&s.tp, .Error, s.current_level)
	ft, _ := tp_new_fn(&s.tp, ps, ret, ce, cu)
	return ft
}

@(private = "file")
build_prelude_method_sig_b :: proc(
	s: ^Sema,
	recv_ty: base.Type_Id,
	elem: base.Type_Id,
	val: base.Type_Id,
	kind: Prelude_Method_Kind,
) -> ([]base.Type_Id, base.Type_Id, bool) {
	ps: [2]base.Type_Id
	p_cnt := 0
	ret := TY_UNIT
	switch kind {
	case .List_Map:
		u, _ := tp_new_var(&s.tp, s.current_level)
		fp := [1]base.Type_Id{elem}
		ps[0], p_cnt = make_open_cb_fn(s, fp[:], u), 1
		ret, _ = tp_new_list(&s.tp, u)
	case .List_Filter, .List_Any, .List_All:
		fp := [1]base.Type_Id{elem}
		ps[0], p_cnt = make_open_cb_fn(s, fp[:], TY_BOOL), 1
		ret = recv_ty if kind == .List_Filter else TY_BOOL
	case .List_Fold:
		acc, _ := tp_new_var(&s.tp, s.current_level)
		fp := [2]base.Type_Id{acc, elem}
		ps[0], ps[1], p_cnt, ret = acc, make_open_cb_fn(s, fp[:], acc), 2, acc
	case .List_Each:
		fp := [1]base.Type_Id{elem}
		ps[0], p_cnt = make_open_cb_fn(s, fp[:], TY_UNIT), 1
	case .List_Flat_Map:
		u, _ := tp_new_var(&s.tp, s.current_level)
		ul, _ := tp_new_list(&s.tp, u)
		fp := [1]base.Type_Id{elem}
		ps[0], p_cnt, ret = make_open_cb_fn(s, fp[:], ul), 1, ul
	case .List_Zip:
		u, _ := tp_new_var(&s.tp, s.current_level)
		ps[0], _ = tp_new_list(&s.tp, u)
		p_cnt = 1
		pair := [2]base.Type_Id{elem, u}
		tup, _ := tp_new_tuple(&s.tp, pair[:])
		ret, _ = tp_new_list(&s.tp, tup)
	case .Map_Get, .Map_Set, .Map_Delete, .Map_Contains, .Map_Keys, .Map_Values, .Map_Entries,
		.Map_Merge:
		return build_prelude_map_sig(s, recv_ty, elem, val, kind)
	case .None, .Str_Contains, .Str_Starts_With, .Str_Ends_With, .Str_Index_Of, .Str_Slice,
		.Str_Trim, .Str_To_Upper, .Str_To_Lower, .Str_Split, .Str_Replace, .Str_To_Int,
		.Str_To_Float, .Str_To_Bytes, .Bytes_Get, .Bytes_Set, .Bytes_Slice, .Bytes_Concat,
		.Bytes_To_String, .Chan_Receive, .Chan_Close, .Sem_Hold, .Fiber_Cancel, .Int_Abs,
		.Int_To_Float, .Int_Ms, .Float_Abs, .Distinct_Value, .Opt_Unwrap, .Opt_Is_Some,
		.Opt_Is_None, .Opt_Unwrap_Or, .Ref_Get, .Ref_Set, .List_Len, .List_Is_Empty, .List_Get,
		.List_Set, .List_Push, .List_Pop, .List_Append, .List_Reverse, .List_Contains,
		.List_Index_Of, .List_Slice, .List_Sort, .List_Join, .Vec_Len, .Vec_Is_Empty, .Vec_Get,
		.Vec_Set, .Vec_Push, .Vec_Pop, .Vec_Slice, .Vec_To_List, .Map_Len, .Map_Is_Empty,
		.Str_Len, .Str_Len_Bytes, .Str_Len_Chars, .Str_Is_Empty, .Bytes_Len, .Int_S, .Chan_Send,
		.Chan_Each, .Fiber_Join, .Fiber_Status:
		return build_prelude_method_sig_c(s, elem, kind)
	}
	return push_method_sig(s, ps[:p_cnt], ret)
}

@(private = "file")
build_prelude_map_sig :: proc(
	s: ^Sema,
	recv_ty: base.Type_Id,
	elem: base.Type_Id,
	val: base.Type_Id,
	kind: Prelude_Method_Kind,
) -> ([]base.Type_Id, base.Type_Id, bool) {
	ps: [2]base.Type_Id
	p_cnt := 0
	ret := TY_UNIT
	switch kind {
	case .Map_Get:
		ps[0], p_cnt = elem, 1
		ret, _ = tp_new_option(&s.tp, val)
	case .Map_Set:
		ps[0], ps[1], p_cnt, ret = elem, val, 2, recv_ty
	case .Map_Delete:
		ps[0], p_cnt, ret = elem, 1, recv_ty
	case .Map_Contains:
		ps[0], p_cnt, ret = elem, 1, TY_BOOL
	case .Map_Keys:
		ret, _ = tp_new_list(&s.tp, elem)
	case .Map_Values:
		ret, _ = tp_new_list(&s.tp, val)
	case .Map_Entries:
		pair := [2]base.Type_Id{elem, val}
		tup, _ := tp_new_tuple(&s.tp, pair[:])
		ret, _ = tp_new_list(&s.tp, tup)
	case .Map_Merge:
		ps[0], p_cnt, ret = recv_ty, 1, recv_ty
	case .None, .Int_Abs, .Int_To_Float, .Int_Ms, .Float_Abs, .Distinct_Value, .Opt_Unwrap,
		.Opt_Is_Some, .Opt_Is_None, .Opt_Unwrap_Or, .Ref_Get, .Ref_Set, .List_Len,
		.List_Is_Empty, .List_Get, .List_Set, .List_Push, .List_Pop, .List_Append,
		.List_Reverse, .List_Contains, .List_Index_Of, .List_Slice, .List_Sort, .List_Join,
		.List_Map, .List_Filter, .List_Fold, .List_Each, .List_Any, .List_All, .List_Flat_Map,
		.List_Zip, .Vec_Len, .Vec_Is_Empty, .Vec_Get, .Vec_Set, .Vec_Push, .Vec_Pop, .Vec_Slice,
		.Vec_To_List, .Map_Len, .Map_Is_Empty, .Str_Len, .Str_Len_Bytes, .Str_Len_Chars,
		.Str_Is_Empty, .Str_Contains, .Str_Starts_With, .Str_Ends_With, .Str_Index_Of, .Str_Slice,
		.Str_Trim, .Str_To_Upper, .Str_To_Lower, .Str_Split, .Str_Replace, .Str_To_Int,
		.Str_To_Float, .Str_To_Bytes, .Bytes_Len, .Bytes_Get, .Bytes_Set, .Bytes_Slice,
		.Bytes_Concat, .Bytes_To_String, .Int_S, .Chan_Send, .Chan_Receive, .Chan_Close,
		.Chan_Each, .Sem_Hold, .Fiber_Join, .Fiber_Cancel, .Fiber_Status:
	}
	return push_method_sig(s, ps[:p_cnt], ret)
}

@(private = "file")
build_prelude_method_sig_c :: proc(
	s: ^Sema,
	elem: base.Type_Id,
	kind: Prelude_Method_Kind,
) -> ([]base.Type_Id, base.Type_Id, bool) {
	ps: [2]base.Type_Id
	p_cnt := 0
	ret := TY_UNIT
	switch kind {
	case .Str_Contains, .Str_Starts_With, .Str_Ends_With:
		ps[0], p_cnt, ret = TY_STRING, 1, TY_BOOL
	case .Str_Index_Of:
		ps[0], p_cnt = TY_STRING, 1
		ret, _ = tp_new_option(&s.tp, TY_INT)
	case .Str_Slice:
		ps[0], ps[1], p_cnt, ret = TY_INT, TY_INT, 2, TY_STRING
	case .Str_Trim, .Str_To_Upper, .Str_To_Lower, .Bytes_To_String:
		ret = TY_STRING
	case .Str_Split:
		ps[0], p_cnt = TY_STRING, 1
		ret, _ = tp_new_list(&s.tp, TY_STRING)
	case .Str_Replace:
		ps[0], ps[1], p_cnt, ret = TY_STRING, TY_STRING, 2, TY_STRING
	case .Str_To_Int:
		ret, _ = tp_new_option(&s.tp, TY_INT)
	case .Str_To_Float:
		ret, _ = tp_new_option(&s.tp, TY_FLOAT)
	case .Str_To_Bytes:
		ret = TY_BYTES
	case .Bytes_Get:
		ps[0], p_cnt = TY_INT, 1
		ret, _ = tp_new_option(&s.tp, TY_INT)
	case .Bytes_Set, .Bytes_Slice:
		ps[0], ps[1], p_cnt, ret = TY_INT, TY_INT, 2, TY_BYTES
	case .Bytes_Concat:
		ps[0], p_cnt, ret = TY_BYTES, 1, TY_BYTES
	case .Chan_Receive:
		ret, _ = tp_new_option(&s.tp, elem)
	case .Chan_Close, .Fiber_Cancel:
		ret = TY_UNIT
	case .Chan_Each:
		p := [1]base.Type_Id{elem}
		ps[0], p_cnt, ret = make_open_cb_fn(s, p[:], TY_UNIT), 1, TY_UNIT
	case .Sem_Hold:
		r, _ := tp_new_var(&s.tp, s.current_level)
		ps[0] = make_open_cb_fn(s, nil, r)
		p_cnt, ret = 1, r
	case .None, .Int_Abs, .Int_To_Float, .Int_Ms, .Int_S, .Float_Abs, .Distinct_Value, .Opt_Unwrap,
		.Opt_Is_Some, .Opt_Is_None, .Opt_Unwrap_Or, .Ref_Get, .Ref_Set, .List_Len,
		.List_Is_Empty, .List_Get, .List_Set, .List_Push, .List_Pop, .List_Append,
		.List_Reverse, .List_Contains, .List_Index_Of, .List_Slice, .List_Sort, .List_Join,
		.List_Map, .List_Filter, .List_Fold, .List_Each, .List_Any, .List_All, .List_Flat_Map,
		.List_Zip, .Vec_Len, .Vec_Is_Empty, .Vec_Get, .Vec_Set, .Vec_Push, .Vec_Pop, .Vec_Slice,
		.Vec_To_List, .Map_Len, .Map_Is_Empty, .Map_Get, .Map_Set, .Map_Delete, .Map_Contains,
		.Map_Keys, .Map_Values, .Map_Entries, .Map_Merge, .Str_Len, .Str_Len_Bytes,
		.Str_Len_Chars, .Str_Is_Empty, .Bytes_Len, .Chan_Send, .Fiber_Join, .Fiber_Status:
	}
	return push_method_sig(s, ps[:p_cnt], ret)
}

@(private = "file")
infer_prelude_method_call :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	recv_ty: base.Type_Id,
	kind: Prelude_Method_Kind,
	args: []u32,
	span: base.Byte_Span,
) -> base.Type_Id {
	s.node_res[u32(call_node)] = Node_Res{kind = .Prelude_Method, id = u32(kind)}
	params, ret, needs_ord := build_prelude_method_sig(s, recv_ty, kind)
	if len(args) != len(params) {
		emit_sema_error(s, .E0040_Arity_Mismatch, span, "method argument count mismatch")
		return ret
	}
	for raw, idx in args {
		an := base.Node_Id(raw)
		aty := infer_expr(s, an, params[idx])
		emit_unify_diag(s, unify_assignable(s, aty, params[idx]), ast.ast_get_span(s.ast_mod, an))
		rp := resolve_type_root(&s.tp, params[idx])
		if rp != base.INVALID_TYPE && s.tp.kinds.items[u32(rp)] == .Fn {
			cb_fd := get_fn_desc(&s.tp, rp)
			merge_eff_row_into(s, s.current_eff_row, cb_fd.effect_row, span)
			merge_err_row_into(s, s.current_err_row, cb_fd.error_row, span)
			record_row_eff_uses_in_closures(s, cb_fd.effect_row, span)
		}
	}
	if needs_ord {
		elem := base.Type_Id(s.tp.a.items[u32(recv_ty)])
		queue_ability_check(s, elem, ABIL_ORD, span)
	}
	if kind == .Fiber_Join || kind == .Fiber_Cancel || kind == .Chan_Send ||
	   kind == .Chan_Receive || kind == .Chan_Each || kind == .Sem_Hold {
		add_async_effect(s, span)
	}
	if kind == .List_Each || kind == .List_Map || kind == .List_Filter || kind == .List_Fold ||
	   kind == .Chan_Each {
		cb_idx := 1 if kind == .List_Fold else 0
		cb := base.Node_Id(args[cb_idx])
		ck := ast.ast_get_kind(s.ast_mod, cb)
		if ck == .Lambda || ck == .Do_Block || ck == .Field_Accessor {
			s.node_res[u32(call_node)].flags |= NODE_FLAG_INLINED_BLOCK
			s.node_res[u32(cb)].flags |= NODE_FLAG_INLINED_BLOCK
		}
	}
	return resolve_type_root(&s.tp, ret)
}

@(private = "file")
inst_fn_def_for_call :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	fd: Fn_Def,
	span: base.Byte_Span,
) -> base.Type_Id {
	if s.current_fn != INVALID_FN_DEF && !fd.is_imported &&
		fd.scc_id == s.fn_defs.items[u32(s.current_fn)].scc_id {
		s.fn_defs.items[u32(s.current_fn)].has_recursive_call = true
	}
	if !fd.is_imported && fd.gen_ty_count == 0 && fd.gen_row_count == 0 && fd.abil_params_len == 0 {
		return resolve_type_root(&s.tp, fd.fn_type)
	}
	inst_fn := instantiate_type(&s.uc, fd.fn_type, s.current_level)
	check_instantiated_fn_abilities(s, call_node, fd, span)
	return resolve_type_root(&s.tp, inst_fn)
}

@(private = "file")
can_omit_last_record_arg :: proc(s: ^Sema, fparams: []base.Type_Id, provided: int) -> bool {
	if provided + 1 != len(fparams) {
		return false
	}
	last_p := resolve_type_root(&s.tp, fparams[len(fparams) - 1])
	if last_p == base.INVALID_TYPE || s.tp.kinds.items[u32(last_p)] != .Record {
		return false
	}
	nd := Type_Def_Id(s.tp.b.items[u32(last_p)])
	return nd != INVALID_TYPE_DEF && named_record_all_defaulted(s, nd)
}

@(private = "file")
apply_imported_param_esc :: proc(s: ^Sema, fd: Fn_Def, p_idx: u32, arg_esc: Esc_Node_Id) {
	if arg_esc == INVALID_ESC_NODE {
		return
	}
	if p_idx < 64 && (fd.param_esc_mask & (u64(1) << p_idx)) != 0 {
		mark_esc_first_class(s, arg_esc)
		return
	}
	for i := u32(0); i < u32(fd.param_field_esc_len); i += 1 {
		pfe := s.fn_param_f_escs.items[fd.param_field_esc_start + i]
		if u32(pfe.param_idx) == p_idx {
			fe := ensure_field_esc(s, arg_esc, pfe.field_sym)
			mark_esc_first_class(s, fe)
		}
	}
}

@(private = "file")
connect_fn_arg_esc :: proc(s: ^Sema, fd: Fn_Def, p_idx: u32, arg_esc: Esc_Node_Id) {
	if .Extern in fd.attrs {
		mark_esc_first_class(s, arg_esc)
	} else if fd.is_imported {
		apply_imported_param_esc(s, fd, p_idx, arg_esc)
	} else if fd.params_start + p_idx < s.fn_param_locals.count {
		ploc := s.fn_param_locals.items[fd.params_start + p_idx]
		add_esc_flow_edge(s, arg_esc, s.locals.items[u32(ploc)].esc_node)
	}
}

@(private = "file")
infer_fn_def_call :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	fn_id: Fn_Def_Id,
	recv_ty: base.Type_Id,
	has_recv: bool,
	args: []u32,
	extra_cb_ty: base.Type_Id,
	extra_cb_esc: Esc_Node_Id,
	has_extra_cb: bool,
) -> base.Type_Id {
	span := ast.ast_get_span(s.ast_mod, call_node)
	fd := s.fn_defs.items[u32(fn_id)]
	if .Macro in fd.attrs {
		emit_sema_error(s, .E0070_Macro_Called_As_Value, span, "cannot call macro at runtime")
		return base.INVALID_TYPE
	}
	rfn := inst_fn_def_for_call(s, call_node, fd, span)
	if rfn == base.INVALID_TYPE || s.tp.kinds.items[u32(rfn)] != .Fn {
		return base.INVALID_TYPE
	}
	fdesc := get_fn_desc(&s.tp, rfn)
	fparams := get_fn_params(&s.tp, fdesc)
	provided := len(args) + (1 if has_recv else 0) + (1 if has_extra_cb else 0)
	omitted_named := can_omit_last_record_arg(s, fparams, provided)
	if provided != len(fparams) && !omitted_named {
		emit_sema_error(s, .E0040_Arity_Mismatch, span, "function argument count mismatch")
		return fdesc.ret_type
	}
	p_idx := 0
	if has_recv {
		emit_unify_diag(s, unify_assignable(s, recv_ty, fparams[0]), span)
		p_idx = 1
	}
	for raw in args {
		an := base.Node_Id(raw)
		aty := infer_expr(s, an, fparams[p_idx])
		emit_unify_diag(s, unify_assignable(s, aty, fparams[p_idx]), ast.ast_get_span(s.ast_mod, an))
		connect_fn_arg_esc(s, fd, u32(p_idx), s.node_esc[u32(an)])
		p_idx += 1
	}
	if has_extra_cb {
		emit_unify_diag(s, unify_assignable(s, extra_cb_ty, fparams[p_idx]), span)
		connect_fn_arg_esc(s, fd, u32(p_idx), extra_cb_esc)
	}
	if omitted_named {
		s.node_res[u32(call_node)].flags |= NODE_FLAG_OMITTED_REC
	}
	merge_eff_row_into(s, s.current_eff_row, fdesc.effect_row, span)
	merge_err_row_into(s, s.current_err_row, fdesc.error_row, span)
	record_row_eff_uses_in_closures(s, fdesc.effect_row, span)
	record_call_inst_eff(s, call_node, fdesc.effect_row, fdesc.error_row)
	return resolve_type_root(&s.tp, fdesc.ret_type)
}

row_is_closed_empty :: proc(tp: ^Type_Pool, raw: base.Row_Id) -> bool {
	if raw == base.INVALID_ROW || raw == ROW_EMPTY_EFF || raw == ROW_EMPTY_ERR {
		return true
	}
	r := resolve_row_root(tp, raw)
	rd := tp.row_descs.items[u32(r)]
	return rd.kind == .Closed && rd.entry_len == 0
}

@(private = "file")
record_call_inst_eff :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	eff_row: base.Row_Id,
	err_row: base.Row_Id,
) {
	if row_is_closed_empty(&s.tp, eff_row) && row_is_closed_empty(&s.tp, err_row) {
		return
	}
	_, _ = buf_push(&s.call_inst_effs, s.comp_alloc, Call_Inst_Eff{
		call_node = call_node, eff_row = eff_row, err_row = err_row,
	})
}

@(private = "file")
check_instantiated_fn_abilities :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	fd: Fn_Def,
	span: base.Byte_Span,
) {
	for g_idx := u32(0); g_idx < s.uc.inst_ty_vars.count; g_idx += 1 {
		v := s.uc.inst_ty_vars.items[g_idx]
		if v == base.INVALID_TYPE {
			continue
		}
		cur := tp_get_var_abil_head(&s.tp, v)
		for cur != 0 {
			node := s.tp.var_abils.items[cur]
			queue_ability_check(s, v, node.abil_def, span)
			cur = node.next
		}
	}
	if fd.abil_params_len == 0 {
		return
	}
	inst_start := s.call_inst_types.count
	for i := u32(0); i < u32(fd.abil_params_len); i += 1 {
		req := s.fn_abil_reqs.items[fd.abil_params_start + i]
		ty := base.INVALID_TYPE
		if req.gen_idx < s.uc.inst_ty_vars.count {
			ty = s.uc.inst_ty_vars.items[req.gen_idx]
		}
		_, _ = buf_push(&s.call_inst_types, s.comp_alloc, ty)
	}
	_, _ = buf_push(&s.call_dict_sites, s.comp_alloc, Call_Dict_Site{
		call_node = call_node, inst_start = inst_start, inst_len = fd.abil_params_len,
	})
}

@(private = "file")
extract_fn_cb_hint :: proc(
	s: ^Sema,
	raw_fn: base.Type_Id,
) -> ([]base.Type_Id, base.Type_Id, base.Row_Id) {
	rf := resolve_type_root(&s.tp, raw_fn)
	if rf == base.INVALID_TYPE || s.tp.kinds.items[u32(rf)] != .Fn {
		return nil, base.INVALID_TYPE, base.INVALID_ROW
	}
	fd := get_fn_desc(&s.tp, rf)
	return get_fn_params(&s.tp, fd), fd.ret_type, fd.effect_row
}

@(private = "file")
infer_use_async_static :: proc(
	s: ^Sema,
	use_node: base.Node_Id,
	rhs_node: base.Node_Id,
	psk: Prelude_Static_Kind,
	args: []u32,
	pat_slice: []u32,
	rest: []u32,
	expected: base.Type_Id,
	span: base.Byte_Span,
) -> (base.Type_Id, bool) {
	s.node_res[u32(rhs_node)] = Node_Res{kind = .Prelude_Static, id = u32(psk)}
	if psk == .Async_Scope {
		add_async_effect(s, span)
		if len(args) != 0 {
			emit_sema_error(s, .E0040_Arity_Mismatch, span, "Async.scope takes no leading arguments")
		}
		reg := next_sema_region(s)
		sc_err, _ := tp_new_row_var(&s.tp, .Error, s.current_level)
		push_scope_frame(s, Scope_Frame{
			is_async_scope = true, async_scope_region = reg, async_scope_err = sc_err,
		})
		_, body_ty, _, cb_eff, cb_err := infer_use_body_as_cb(s, use_node, pat_slice, rest, nil, expected)
		pop_scope_frame(s, true)
		merge_eff_row_into(s, s.current_eff_row, cb_eff, span)
		merge_err_row_into(s, s.current_err_row, cb_err, span)
		merge_err_row_into(s, s.current_err_row, sc_err, span)
		record_row_eff_uses_in_closures(s, cb_eff, span)
		return body_ty, true
	}
	if psk == .Async_Retry {
		add_async_effect(s, span)
		if len(args) < 1 || len(args) > 2 {
			emit_sema_error(
				s, .E0040_Arity_Mismatch, span, "Async.retry expects attempts and optional delay",
			)
		}
		for raw in args {
			vn := base.Node_Id(raw)
			if ast.ast_get_kind(s.ast_mod, vn) == .Named_Arg {
				vn = base.Node_Id(ast.ast_get_data(s.ast_mod, vn).b)
			}
			aty := infer_expr(s, vn, TY_INT)
			emit_unify_diag(s, unify_types(&s.uc, aty, TY_INT), ast.ast_get_span(s.ast_mod, vn))
		}
		_, body_ty, _, cb_eff, cb_err := infer_use_body_as_cb(s, use_node, pat_slice, rest, nil, expected)
		merge_eff_row_into(s, s.current_eff_row, cb_eff, span)
		merge_err_row_into(s, s.current_err_row, cb_err, span)
		record_row_eff_uses_in_closures(s, cb_eff, span)
		return body_ty, true
	}
	return infer_use_async_static_b(s, use_node, psk, args, pat_slice, rest, expected, span)
}

@(private = "file")
unwrap_use_named_arg :: proc(s: ^Sema, raw: u32) -> base.Node_Id {
	n := base.Node_Id(raw)
	if ast.ast_get_kind(s.ast_mod, n) == .Named_Arg {
		return base.Node_Id(ast.ast_get_data(s.ast_mod, n).b)
	}
	return n
}

@(private = "file")
infer_use_async_static_b :: proc(
	s: ^Sema,
	use_node: base.Node_Id,
	psk: Prelude_Static_Kind,
	args: []u32,
	pat_slice: []u32,
	rest: []u32,
	expected: base.Type_Id,
	span: base.Byte_Span,
) -> (base.Type_Id, bool) {
	if psk == .Async_Timeout {
		add_async_effect(s, span)
		if len(args) != 1 {
			emit_sema_error(s, .E0040_Arity_Mismatch, span, "Async.timeout expects duration")
		} else {
			vn := unwrap_use_named_arg(s, args[0])
			aty := infer_expr(s, vn, TY_INT)
			emit_unify_diag(s, unify_types(&s.uc, aty, TY_INT), ast.ast_get_span(s.ast_mod, vn))
		}
		exp_in := base.INVALID_TYPE
		if expected != base.INVALID_TYPE {
			re := resolve_type_root(&s.tp, expected)
			if re != base.INVALID_TYPE && s.tp.kinds.items[u32(re)] == .Option {
				exp_in = base.Type_Id(s.tp.a.items[u32(re)])
			}
		}
		_, body_ty, _, cb_eff, cb_err := infer_use_body_as_cb(s, use_node, pat_slice, rest, nil, exp_in)
		merge_eff_row_into(s, s.current_eff_row, cb_eff, span)
		merge_err_row_into(s, s.current_err_row, cb_err, span)
		record_row_eff_uses_in_closures(s, cb_eff, span)
		opt, _ := tp_new_option(&s.tp, body_ty)
		return opt, true
	}
	if psk == .Async_Parallel {
		add_async_effect(s, span)
		elem, _ := tp_new_var(&s.tp, s.current_level)
		if len(args) != 2 {
			emit_sema_error(s, .E0040_Arity_Mismatch, span, "Async.parallel expects list and limit")
		} else {
			a0 := base.Node_Id(args[0])
			want_l, _ := tp_new_list(&s.tp, elem)
			lt := infer_expr(s, a0, want_l)
			emit_unify_diag(s, unify_types(&s.uc, lt, want_l), ast.ast_get_span(s.ast_mod, a0))
			ln := unwrap_use_named_arg(s, args[1])
			lim_t := infer_expr(s, ln, TY_INT)
			emit_unify_diag(s, unify_types(&s.uc, lim_t, TY_INT), ast.ast_get_span(s.ast_mod, ln))
		}
		exp_out := base.INVALID_TYPE
		if expected != base.INVALID_TYPE {
			re := resolve_type_root(&s.tp, expected)
			if re != base.INVALID_TYPE && s.tp.kinds.items[u32(re)] == .List {
				exp_out = base.Type_Id(s.tp.a.items[u32(re)])
			}
		}
		kp := [1]base.Type_Id{resolve_type_root(&s.tp, elem)}
		_, body_ty, _, cb_eff, cb_err := infer_use_body_as_cb(
			s, use_node, pat_slice, rest, kp[:], exp_out,
		)
		merge_eff_row_into(s, s.current_eff_row, cb_eff, span)
		merge_err_row_into(s, s.current_err_row, cb_err, span)
		record_row_eff_uses_in_closures(s, cb_eff, span)
		res, _ := tp_new_list(&s.tp, body_ty)
		return res, true
	}
	return base.INVALID_TYPE, false
}

@(private = "file")
infer_use_fn_def_call :: proc(
	s: ^Sema,
	use_node: base.Node_Id,
	rhs_node: base.Node_Id,
	fn_id: Fn_Def_Id,
	recv_ty: base.Type_Id,
	has_recv: bool,
	args: []u32,
	pat_slice: []u32,
	rest: []u32,
	span: base.Byte_Span,
) -> base.Type_Id {
	fd := s.fn_defs.items[u32(fn_id)]
	rfn := inst_fn_def_for_call(s, rhs_node, fd, span)
	if rfn == base.INVALID_TYPE || s.tp.kinds.items[u32(rfn)] != .Fn {
		_, _, _, _, _ = infer_use_body_as_cb(s, use_node, pat_slice, rest, nil, base.INVALID_TYPE)
		return base.INVALID_TYPE
	}
	fdesc := get_fn_desc(&s.tp, rfn)
	fparams := get_fn_params(&s.tp, fdesc)
	provided := len(args) + (1 if has_recv else 0) + 1
	if provided != len(fparams) {
		emit_sema_error(s, .E0040_Arity_Mismatch, span, "function argument count mismatch")
		_, _, _, _, _ = infer_use_body_as_cb(s, use_node, pat_slice, rest, nil, base.INVALID_TYPE)
		return fdesc.ret_type
	}
	p_idx := 0
	if has_recv {
		emit_unify_diag(s, unify_assignable(s, recv_ty, fparams[0]), span)
		p_idx = 1
	}
	for raw in args {
		an := base.Node_Id(raw)
		aty := infer_expr(s, an, fparams[p_idx])
		emit_unify_diag(s, unify_assignable(s, aty, fparams[p_idx]), ast.ast_get_span(s.ast_mod, an))
		if .Extern in fd.attrs {
			mark_esc_first_class(s, s.node_esc[u32(an)])
		} else if !fd.is_imported && fd.params_start + u32(p_idx) < s.fn_param_locals.count {
			ploc := s.fn_param_locals.items[fd.params_start + u32(p_idx)]
			add_esc_flow_edge(s, s.node_esc[u32(an)], s.locals.items[u32(ploc)].esc_node)
		}
		p_idx += 1
	}
	kp, exp_ret, exp_eff := extract_fn_cb_hint(s, fparams[p_idx])
	cb_ty, _, esc, _, _ := infer_use_body_as_cb(s, use_node, pat_slice, rest, kp, exp_ret, exp_eff)
	emit_unify_diag(s, unify_types(&s.uc, cb_ty, fparams[p_idx]), span)
	if .Extern in fd.attrs {
		mark_esc_first_class(s, esc)
	} else if !fd.is_imported && fd.params_start + u32(p_idx) < s.fn_param_locals.count {
		ploc := s.fn_param_locals.items[fd.params_start + u32(p_idx)]
		add_esc_flow_edge(s, esc, s.locals.items[u32(ploc)].esc_node)
	}
	merge_eff_row_into(s, s.current_eff_row, fdesc.effect_row, span)
	merge_err_row_into(s, s.current_err_row, fdesc.error_row, span)
	record_row_eff_uses_in_closures(s, fdesc.effect_row, span)
	record_call_inst_eff(s, rhs_node, fdesc.effect_row, fdesc.error_row)
	return resolve_type_root(&s.tp, fdesc.ret_type)
}

@(private = "file")
infer_use_prelude_method :: proc(
	s: ^Sema,
	use_node: base.Node_Id,
	rhs_node: base.Node_Id,
	obj_ty: base.Type_Id,
	pmk: Prelude_Method_Kind,
	args: []u32,
	pat_slice: []u32,
	rest: []u32,
	span: base.Byte_Span,
) -> base.Type_Id {
	s.node_res[u32(rhs_node)] = Node_Res{kind = .Prelude_Method, id = u32(pmk)}
	params, ret, needs_ord := build_prelude_method_sig(s, obj_ty, pmk)
	if len(args) + 1 != len(params) {
		emit_sema_error(s, .E0040_Arity_Mismatch, span, "method argument count mismatch")
		_, _, _, _, _ = infer_use_body_as_cb(s, use_node, pat_slice, rest, nil, base.INVALID_TYPE)
		return ret
	}
	for raw, idx in args {
		an := base.Node_Id(raw)
		aty := infer_expr(s, an, params[idx])
		emit_unify_diag(s, unify_assignable(s, aty, params[idx]), ast.ast_get_span(s.ast_mod, an))
	}
	cb_param := params[len(params) - 1]
	kp, exp_ret, exp_eff := extract_fn_cb_hint(s, cb_param)
	cb_ty, _, _, cb_eff, cb_err := infer_use_body_as_cb(
		s, use_node, pat_slice, rest, kp, exp_ret, exp_eff,
	)
	emit_unify_diag(s, unify_types(&s.uc, cb_ty, cb_param), span)
	merge_eff_row_into(s, s.current_eff_row, cb_eff, span)
	merge_err_row_into(s, s.current_err_row, cb_err, span)
	record_row_eff_uses_in_closures(s, cb_eff, span)
	if needs_ord {
		queue_ability_check(s, base.Type_Id(s.tp.a.items[u32(obj_ty)]), ABIL_ORD, span)
	}
	if pmk == .Sem_Hold || pmk == .Chan_Each {
		add_async_effect(s, span)
	}
	return resolve_type_root(&s.tp, ret)
}

@(private = "file")
find_callable_struct_field :: proc(
	s: ^Sema,
	obj_ty: base.Type_Id,
	m_sym: base.Str_Id,
) -> (Type_Def_Id, u32, base.Type_Id, bool) {
	td_id := Type_Def_Id(s.tp.a.items[u32(obj_ty)])
	td := s.type_defs.items[u32(td_id)]
	if !td.is_single_ctor_rec || td.ctors_len != 1 {
		return INVALID_TYPE_DEF, 0, base.INVALID_TYPE, false
	}
	cd := s.ctor_defs.items[td.ctors_start]
	targs := get_nominal_args(&s.tp, obj_ty)
	for f := u32(0); f < u32(cd.fields_len); f += 1 {
		cf := s.field_defs.items[cd.fields_start + f]
		if cf.name == m_sym {
			ft := subst_gen_args(s, cf.type_id, targs) if len(targs) > 0 else cf.type_id
			return td_id, f, ft, true
		}
	}
	return INVALID_TYPE_DEF, 0, base.INVALID_TYPE, false
}

@(private = "file")
collect_eff_call_targs :: proc(
	s: ^Sema,
	ed: Eff_Def,
	hdl_ty: base.Type_Id,
	out: ^Dyn_Buf(base.Type_Id),
) {
	if hdl_ty != base.INVALID_TYPE {
		for a in get_handler_args(&s.tp, hdl_ty) {
			_, _ = buf_push(out, s.scratch_alloc, a)
		}
		return
	}
	for _ in 0 ..< ed.tparams_len {
		tv, _ := tp_new_var(&s.tp, s.current_level)
		_, _ = buf_push(out, s.scratch_alloc, tv)
	}
}

@(private = "file")
infer_use_effect_op_call :: proc(
	s: ^Sema,
	use_node: base.Node_Id,
	rhs_node: base.Node_Id,
	eff_id: Eff_Def_Id,
	op_name: base.Str_Id,
	args: []u32,
	pat_slice: []u32,
	rest: []u32,
	expected: base.Type_Id,
	span: base.Byte_Span,
	hdl_ty: base.Type_Id = base.INVALID_TYPE,
) -> base.Type_Id {
	op, op_idx, found := find_eff_op(s, eff_id, op_name)
	if !found {
		emit_sema_error(s, .E0029_Unresolved_Name, span, "unknown operation on effect")
		_, _, _, _, _ = infer_use_body_as_cb(s, use_node, pat_slice, rest, nil, base.INVALID_TYPE)
		return base.INVALID_TYPE
	}
	ed := s.eff_defs.items[u32(eff_id)]
	targs, op_params: Dyn_Buf(base.Type_Id)
	buf_init(&targs, 8)
	buf_init(&op_params, 16)
	defer {
		buf_destroy(&targs, s.scratch_alloc)
		buf_destroy(&op_params, s.scratch_alloc)
	}
	collect_eff_call_targs(s, ed, hdl_ty, &targs)
	if len(args) + 1 != int(op.params_len) {
		emit_sema_error(s, .E0040_Arity_Mismatch, span, "effect operation argument count mismatch")
		_, _, _, _, _ = infer_use_body_as_cb(s, use_node, pat_slice, rest, nil, base.INVALID_TYPE)
		return op.ret_type
	}
	ta_sl := buf_slice(&targs)
	ret_ty, op_eff, op_err := inst_eff_op_sig(s, op, ta_sl, &op_params)
	for raw, i in args {
		pt := op_params.items[i]
		an := base.Node_Id(raw)
		emit_unify_diag(
			s, unify_assignable(s, infer_expr(s, an, pt), pt), ast.ast_get_span(s.ast_mod, an),
		)
		mark_esc_first_class(s, s.node_esc[u32(an)])
	}
	cb_param := op_params.items[len(args)]
	kp, exp_ret, exp_eff := extract_fn_cb_hint(s, cb_param)
	cb_ty, _, esc, _, _ := infer_use_body_as_cb(s, use_node, pat_slice, rest, kp, exp_ret, exp_eff)
	emit_unify_diag(s, unify_types(&s.uc, cb_ty, cb_param), span)
	mark_esc_first_class(s, esc)
	if expected != base.INVALID_TYPE {
		_ = unify_types(&s.uc, ret_ty, expected)
	}
	if hdl_ty == base.INVALID_TYPE {
		hty, _ := tp_new_handler(&s.tp, eff_id, ta_sl)
		lvar, _ := tp_new_lin_var(&s.tp, s.current_level)
		row_add_effect_entry(s, s.current_eff_row, ed.name, hty, lvar, span)
		record_effect_use_in_closures(s, eff_id, span)
	}
	merge_eff_row_into(s, s.current_eff_row, op_eff, span)
	merge_err_row_into(s, s.current_err_row, op_err, span)
	record_row_eff_uses_in_closures(s, op_eff, span)
	fl := u16(NODE_FLAG_HANDLER_METHOD) if hdl_ty != base.INVALID_TYPE else u16(0)
	s.node_res[u32(rhs_node)] = Node_Res{
		kind = .Effect_Op, id = u32(eff_id), aux = u32(op_idx), flags = fl,
	}
	return resolve_type_root(&s.tp, ret_ty)
}

@(private = "file")
try_infer_use_mod_type_static :: proc(
	s: ^Sema,
	use_node: base.Node_Id,
	rhs_node: base.Node_Id,
	obj_node: base.Node_Id,
	m_sym: base.Str_Id,
	args: []u32,
	pat_slice: []u32,
	rest: []u32,
	expected: base.Type_Id,
	span: base.Byte_Span,
) -> (base.Type_Id, bool) {
	sub_d := ast.ast_get_data(s.ast_mod, obj_node)
	sub_obj := base.Node_Id(sub_d.a)
	if ast.ast_get_kind(s.ast_mod, sub_obj) != .Ident_Lower {
		return base.INVALID_TYPE, false
	}
	asym := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, sub_obj).a))
	imp, found := find_import_by_alias(s, asym)
	if !found {
		return base.INVALID_TYPE, false
	}
	tsym := map_ast_str(s, base.Str_Id(sub_d.b))
	if eff_id, eok := find_imported_eff(s, imp.module_id, tsym); eok {
		s.node_res[u32(sub_obj)] = Node_Res{kind = .Import_Module, id = u32(imp.module_id)}
		return infer_use_effect_op_call(
			s, use_node, rhs_node, eff_id, m_sym, args, pat_slice, rest, expected, span,
		), true
	}
	td_id, tok := find_imported_type(s, imp.module_id, tsym)
	if !tok {
		return base.INVALID_TYPE, false
	}
	s.node_res[u32(sub_obj)] = Node_Res{kind = .Import_Module, id = u32(imp.module_id)}
	s.node_res[u32(obj_node)] = Node_Res{kind = .Type_Ref, id = u32(td_id)}
	if sfn, sok := find_static_on_type(s, td_id, m_sym); sok {
		s.node_res[u32(rhs_node)] = Node_Res{kind = .Fn, id = u32(sfn)}
		return infer_use_fn_def_call(
			s, use_node, rhs_node, sfn, base.INVALID_TYPE, false, args, pat_slice, rest, span,
		), true
	}
	if mfn, mok := find_method_on_type(s, td_id, m_sym); mok {
		s.node_res[u32(rhs_node)] = Node_Res{kind = .Fn, id = u32(mfn)}
		return infer_use_fn_def_call(
			s, use_node, rhs_node, mfn, base.INVALID_TYPE, false, args, pat_slice, rest, span,
		), true
	}
	return base.INVALID_TYPE, false
}

@(private = "file")
infer_use_field_target :: proc(
	s: ^Sema,
	use_node: base.Node_Id,
	rhs_node: base.Node_Id,
	fa_node: base.Node_Id,
	args: []u32,
	pat_slice: []u32,
	rest: []u32,
	expected: base.Type_Id,
	span: base.Byte_Span,
) -> (base.Type_Id, bool) {
	fd := ast.ast_get_data(s.ast_mod, fa_node)
	obj_node := base.Node_Id(fd.a)
	m_sym := map_ast_str(s, base.Str_Id(fd.b))
	ok_k := ast.ast_get_kind(s.ast_mod, obj_node)
	od := ast.ast_get_data(s.ast_mod, obj_node)
	if ok_k == .Ident_Upper {
		tsym := map_ast_str(s, base.Str_Id(od.a))
		if psk := find_prelude_static(&s.prelude, tsym, m_sym); psk != .None {
			if ty, handled := infer_use_async_static(
				s, use_node, rhs_node, psk, args, pat_slice, rest, expected, span,
			); handled {
				return ty, true
			}
		}
		if td_id, tok := find_local_type_def(s, tsym); tok {
			if sfn, sok := find_static_on_type(s, td_id, m_sym); sok {
				s.node_res[u32(rhs_node)] = Node_Res{kind = .Fn, id = u32(sfn)}
				return infer_use_fn_def_call(
					s, use_node, rhs_node, sfn, base.INVALID_TYPE, false, args, pat_slice, rest, span,
				), true
			}
		}
		if eff_id, eok := find_eff_def(s, tsym); eok {
			return infer_use_effect_op_call(
				s, use_node, rhs_node, eff_id, m_sym, args, pat_slice, rest, expected, span,
			), true
		}
	}
	if ok_k == .Field_Access {
		if ty, handled := try_infer_use_mod_type_static(
			s, use_node, rhs_node, obj_node, m_sym, args, pat_slice, rest, expected, span,
		); handled {
			return ty, true
		}
	}
	if ok_k == .Ident_Lower {
		asym := map_ast_str(s, base.Str_Id(od.a))
		if imp, found := find_import_by_alias(s, asym); found {
			s.node_res[u32(obj_node)] = Node_Res{kind = .Import_Module, id = u32(imp.module_id)}
			if fn_id, fok := find_imported_fn(s, imp.module_id, m_sym); fok {
				s.node_res[u32(rhs_node)] = Node_Res{kind = .Fn, id = u32(fn_id)}
				return infer_use_fn_def_call(
					s, use_node, rhs_node, fn_id, base.INVALID_TYPE, false, args, pat_slice, rest, span,
				), true
			}
		}
	}
	return infer_use_instance_method(
		s, use_node, rhs_node, fa_node, obj_node, m_sym, args, pat_slice, rest, expected, span,
	)
}

resolve_callable_field :: proc(
	s: ^Sema,
	obj_ty: base.Type_Id,
	m_sym: base.Str_Id,
) -> (Node_Res, base.Type_Id, bool) {
	if obj_ty == base.INVALID_TYPE {
		return {}, base.INVALID_TYPE, false
	}
	ok := s.tp.kinds.items[u32(obj_ty)]
	if ok == .Record {
		row_id := resolve_row_root(&s.tp, base.Row_Id(s.tp.a.items[u32(obj_ty)]))
		entries: Dyn_Buf(Row_Entry)
		buf_init(&entries, u32(MAX_ROW_LEN))
		defer buf_destroy(&entries, s.scratch_alloc)
		_, _, _ = flatten_row(&s.uc, row_id, &entries)
		for e in buf_slice(&entries) {
			if e.label_sym == m_sym {
				return Node_Res{kind = .Record_Field, id = u32(m_sym)}, e.payload, true
			}
		}
	}
	if ok == .Variant {
		if td_id, f, ft, fok := find_callable_struct_field(s, obj_ty, m_sym); fok {
			return Node_Res{kind = .Nominal_Field, id = u32(td_id), aux = f}, ft, true
		}
	}
	if ok == .Tuple {
		idx, is_num := parse_tuple_index(get_sym_text(s, m_sym))
		elems := get_tuple_elems(&s.tp, obj_ty)
		if is_num && int(idx) < len(elems) {
			return Node_Res{kind = .Tuple_Field, id = idx}, elems[idx], true
		}
	}
	return {}, base.INVALID_TYPE, false
}

@(private = "file")
infer_use_instance_method :: proc(
	s: ^Sema,
	use_node: base.Node_Id,
	rhs_node: base.Node_Id,
	fa_node: base.Node_Id,
	obj_node: base.Node_Id,
	m_sym: base.Str_Id,
	args: []u32,
	pat_slice: []u32,
	rest: []u32,
	expected: base.Type_Id,
	span: base.Byte_Span,
) -> (base.Type_Id, bool) {
	obj_ty := resolve_type_root(&s.tp, infer_expr(s, obj_node, base.INVALID_TYPE))
	if obj_ty == base.INVALID_TYPE {
		_, _, _, _, _ = infer_use_body_as_cb(s, use_node, pat_slice, rest, nil, base.INVALID_TYPE)
		return base.INVALID_TYPE, true
	}
	ok := s.tp.kinds.items[u32(obj_ty)]
	if ok == .Handler {
		eff_id := Eff_Def_Id(s.tp.a.items[u32(obj_ty)])
		return infer_use_effect_op_call(
			s, use_node, rhs_node, eff_id, m_sym, args, pat_slice, rest, expected, span, obj_ty,
		), true
	}
	if fres, fty, fok := resolve_callable_field(s, obj_ty, m_sym); fok {
		s.node_res[u32(fa_node)] = fres
		s.node_types[u32(fa_node)] = fty
		return infer_use_indirect_ty(s, use_node, fty, args, pat_slice, rest, span), true
	}
	if ok == .Variant || ok == .Distinct || ok == .Opaque_Extern ||
		(ok == .Record && s.tp.b.items[u32(obj_ty)] != 0) {
		td_id := Type_Def_Id(s.tp.b.items[u32(obj_ty)] if ok == .Record else s.tp.a.items[u32(obj_ty)])
		if mfn, mok := find_method_on_type(s, td_id, m_sym); mok {
			s.node_res[u32(rhs_node)] = Node_Res{kind = .Method_Fn, id = u32(mfn)}
			return infer_use_fn_def_call(
				s, use_node, rhs_node, mfn, obj_ty, true, args, pat_slice, rest, span,
			), true
		}
	}
	if ok == .Var {
		if pmk := find_prelude_method(&s.prelude, .List, m_sym); pmk == .List_Map ||
		   pmk == .List_Filter || pmk == .List_Fold || pmk == .List_Each || pmk == .List_Any ||
		   pmk == .List_All || pmk == .List_Flat_Map {
			elem, _ := tp_new_var(&s.tp, s.current_level)
			lty, _ := tp_new_list(&s.tp, elem)
			emit_unify_diag(s, unify_types(&s.uc, obj_ty, lty), span)
			return infer_use_prelude_method(
				s, use_node, rhs_node, resolve_type_root(&s.tp, obj_ty), pmk, args, pat_slice, rest, span,
			), true
		}
	}
	if pmk := find_prelude_method(&s.prelude, ok, m_sym); pmk != .None {
		return infer_use_prelude_method(
			s, use_node, rhs_node, obj_ty, pmk, args, pat_slice, rest, span,
		), true
	}
	if ufcs_fn, uok := find_local_fn_def(s, m_sym); uok {
		s.node_res[u32(rhs_node)] = Node_Res{kind = .Ufcs_Fn, id = u32(ufcs_fn)}
		return infer_use_fn_def_call(
			s, use_node, rhs_node, ufcs_fn, obj_ty, true, args, pat_slice, rest, span,
		), true
	}
	emit_sema_error(s, .E0029_Unresolved_Name, span, "unresolved method call")
	_, _, _, _, _ = infer_use_body_as_cb(s, use_node, pat_slice, rest, nil, base.INVALID_TYPE)
	return base.INVALID_TYPE, true
}

@(private = "file")
infer_use_indirect_ty :: proc(
	s: ^Sema,
	use_node: base.Node_Id,
	callee_ty: base.Type_Id,
	args: []u32,
	pat_slice: []u32,
	rest: []u32,
	span: base.Byte_Span,
) -> base.Type_Id {
	ps: Dyn_Buf(base.Type_Id)
	buf_init(&ps, 32)
	defer buf_destroy(&ps, s.scratch_alloc)
	rc := resolve_type_root(&s.tp, callee_ty)
	kp: []base.Type_Id = nil
	exp_ret := base.INVALID_TYPE
	exp_eff := base.INVALID_ROW
	if rc != base.INVALID_TYPE && s.tp.kinds.items[u32(rc)] == .Fn {
		fparams := get_fn_params(&s.tp, get_fn_desc(&s.tp, rc))
		for raw, i in args {
			exp_p := fparams[i] if i < len(fparams) else base.INVALID_TYPE
			_, _ = buf_push(&ps, s.scratch_alloc, infer_expr(s, base.Node_Id(raw), exp_p))
		}
		if len(args) < len(fparams) {
			kp, exp_ret, exp_eff = extract_fn_cb_hint(s, fparams[len(args)])
		}
	} else {
		for raw in args {
			_, _ = buf_push(&ps, s.scratch_alloc, infer_expr(s, base.Node_Id(raw), base.INVALID_TYPE))
		}
	}
	cb_ty, _, _, cb_eff, cb_err := infer_use_body_as_cb(
		s, use_node, pat_slice, rest, kp, exp_ret, exp_eff,
	)
	_, _ = buf_push(&ps, s.scratch_alloc, cb_ty)
	ret, _ := tp_new_var(&s.tp, s.current_level)
	ce, _ := tp_new_row_var(&s.tp, .Effect, s.current_level)
	cu, _ := tp_new_row_var(&s.tp, .Error, s.current_level)
	want, _ := tp_new_fn(&s.tp, buf_slice(&ps), ret, ce, cu)
	emit_unify_diag(s, unify_types(&s.uc, callee_ty, want), span)
	merge_eff_row_into(s, s.current_eff_row, ce, span)
	merge_err_row_into(s, s.current_err_row, cu, span)
	merge_eff_row_into(s, s.current_eff_row, cb_eff, span)
	merge_err_row_into(s, s.current_err_row, cb_err, span)
	record_row_eff_uses_in_closures(s, ce, span)
	record_row_eff_uses_in_closures(s, cb_eff, span)
	return resolve_type_root(&s.tp, ret)
}

infer_use_target :: proc(
	s: ^Sema,
	use_node: base.Node_Id,
	rhs_node: base.Node_Id,
	pat_slice: []u32,
	rest: []u32,
	expected: base.Type_Id,
	span: base.Byte_Span,
) -> base.Type_Id {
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
	ck := ast.ast_get_kind(s.ast_mod, callee)
	if ck == .Field_Access {
		if ty, handled := infer_use_field_target(
			s, use_node, rhs_node, callee, args, pat_slice, rest, expected, span,
		); handled {
			return ty
		}
	}
	if ck == .Ident_Lower {
		name := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, callee).a))
		if _, _, is_loc := find_local_in_scopes(s, name); !is_loc {
			if pfk := find_prelude_fn(&s.prelude, name); pfk != .None {
				if pfk == .Escape && len(args) == 0 {
					return infer_use_escape_full(s, use_node, pat_slice, rest, expected, span)
				}
				emit_sema_error(s, .E0038_Type_Mismatch, span, "prelude function cannot be used with 'use'")
				return base.INVALID_TYPE
			}
			if fn_id, ok := find_local_fn_def(s, name); ok {
				s.node_res[u32(callee)] = Node_Res{kind = .Fn, id = u32(fn_id)}
				s.node_res[u32(rhs_node)] = Node_Res{kind = .Fn, id = u32(fn_id)}
				return infer_use_fn_def_call(
					s, use_node, rhs_node, fn_id, base.INVALID_TYPE, false, args, pat_slice, rest, span,
				)
			}
		}
	}
	callee_ty := infer_expr(s, callee, base.INVALID_TYPE)
	return infer_use_indirect_ty(s, use_node, callee_ty, args, pat_slice, rest, span)
}

@(private = "file")
infer_method_call_4step :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	fa_node: base.Node_Id,
	args: []u32,
	expected: base.Type_Id,
) -> base.Type_Id {
	d := ast.ast_get_data(s.ast_mod, fa_node)
	span := ast.ast_get_span(s.ast_mod, call_node)
	obj_node := base.Node_Id(d.a)
	m_sym := map_ast_str(s, base.Str_Id(d.b))
	if res_ty, handled := try_infer_qualified_or_static_call(
		s, call_node, obj_node, m_sym, args, expected,
	); handled {
		return res_ty
	}
	obj_ty := resolve_type_root(&s.tp, infer_expr(s, obj_node, base.INVALID_TYPE))
	if obj_ty == base.INVALID_TYPE {
		return base.INVALID_TYPE
	}
	ok := s.tp.kinds.items[u32(obj_ty)]
	if ok == .Handler {
		return infer_handler_method_call(s, call_node, obj_ty, m_sym, args, expected)
	}
	if rty, rok := try_infer_field_call(
		s, call_node, fa_node, obj_ty, ok, m_sym, args, span,
	); rok {
		return rty
	}
	if ok == .Variant || ok == .Distinct || ok == .Opaque_Extern ||
		(ok == .Record && s.tp.b.items[u32(obj_ty)] != 0) {
		td_id := Type_Def_Id(s.tp.b.items[u32(obj_ty)] if ok == .Record else s.tp.a.items[u32(obj_ty)])
		if mfn, mok := find_method_on_type(s, td_id, m_sym); mok {
			s.node_res[u32(call_node)] = Node_Res{kind = .Method_Fn, id = u32(mfn)}
			return infer_fn_def_call(
				s, call_node, mfn, obj_ty, true, args, base.INVALID_TYPE, INVALID_ESC_NODE, false,
			)
		}
	}
	if ok == .Var {
		if pmk := find_prelude_method(&s.prelude, .List, m_sym); pmk != .None &&
		   pmk != .List_Len && pmk != .List_Is_Empty && pmk != .List_Get && pmk != .List_Set &&
		   pmk != .List_Push && pmk != .List_Pop && pmk != .List_Slice && pmk != .List_Contains &&
		   pmk != .List_Index_Of {
			elem, _ := tp_new_var(&s.tp, s.current_level)
			lty, _ := tp_new_list(&s.tp, elem)
			emit_unify_diag(s, unify_types(&s.uc, obj_ty, lty), span)
			return infer_prelude_method_call(s, call_node, resolve_type_root(&s.tp, obj_ty), pmk, args, span)
		}
	}
	if pmk := find_prelude_method(&s.prelude, ok, m_sym); pmk != .None {
		return infer_prelude_method_call(s, call_node, obj_ty, pmk, args, span)
	}
	if abil_id, m_idx, is_ab := find_abil_by_method(s, m_sym); is_ab {
		return infer_ability_method_call(s, call_node, obj_ty, abil_id, m_idx, args, span)
	}
	if ufcs_fn, uok := find_local_fn_def(s, m_sym); uok {
		s.node_res[u32(call_node)] = Node_Res{kind = .Ufcs_Fn, id = u32(ufcs_fn)}
		return infer_fn_def_call(
			s, call_node, ufcs_fn, obj_ty, true, args, base.INVALID_TYPE, INVALID_ESC_NODE, false,
		)
	}
	emit_sema_error(s, .E0029_Unresolved_Name, span, "unresolved method call")
	return base.INVALID_TYPE
}

@(private = "file")
try_infer_field_call :: proc(
	s: ^Sema,
	call_node, fa_node: base.Node_Id,
	obj_ty: base.Type_Id,
	ok: Type_Kind,
	m_sym: base.Str_Id,
	args: []u32,
	span: base.Byte_Span,
) -> (base.Type_Id, bool) {
	_ = ok
	if fres, fty, fok := resolve_callable_field(s, obj_ty, m_sym); fok {
		s.node_res[u32(fa_node)] = fres
		s.node_types[u32(fa_node)] = fty
		return infer_indirect_call_args(s, call_node, fty, args, span), true
	}
	return base.INVALID_TYPE, false
}

@(private = "file")
try_infer_upper_static_call :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	tsym: base.Str_Id,
	m_sym: base.Str_Id,
	args: []u32,
	expected: base.Type_Id,
) -> (base.Type_Id, bool) {
	if psk := find_prelude_static(&s.prelude, tsym, m_sym); psk != .None {
		return infer_prelude_static_call(s, call_node, psk, args, expected), true
	}
	if eff_id, eok := find_eff_def(s, tsym); eok {
		return infer_effect_op_call(s, call_node, eff_id, m_sym, args, expected), true
	}
	if td_id, tok := find_local_type_def(s, tsym); tok {
		if cid, cok := find_ctor_in_type(s, td_id, m_sym); cok {
			return infer_ctor_call(s, call_node, cid, args, expected), true
		}
		if sfn, sok := find_static_on_type(s, td_id, m_sym); sok {
			s.node_res[u32(call_node)] = Node_Res{kind = .Fn, id = u32(sfn)}
			return infer_fn_def_call(
				s, call_node, sfn, base.INVALID_TYPE, false, args,
				base.INVALID_TYPE, INVALID_ESC_NODE, false,
			), true
		}
		if mfn, mok := find_method_on_type(s, td_id, m_sym); mok {
			s.node_res[u32(call_node)] = Node_Res{kind = .Fn, id = u32(mfn)}
			return infer_fn_def_call(
				s, call_node, mfn, base.INVALID_TYPE, false, args,
				base.INVALID_TYPE, INVALID_ESC_NODE, false,
			), true
		}
	}
	return base.INVALID_TYPE, false
}

@(private = "file")
try_infer_import_member_call :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	imp: Import_Binding,
	m_sym: base.Str_Id,
	args: []u32,
	expected: base.Type_Id,
	span: base.Byte_Span,
) -> base.Type_Id {
	if fn_id, fok := find_imported_fn(s, imp.module_id, m_sym); fok {
		s.node_res[u32(call_node)] = Node_Res{kind = .Fn, id = u32(fn_id)}
		return infer_fn_def_call(
			s, call_node, fn_id, base.INVALID_TYPE, false, args,
			base.INVALID_TYPE, INVALID_ESC_NODE, false,
		)
	}
	if hdl_id, hok := find_imported_hdl(s, imp.module_id, m_sym); hok {
		return infer_handler_ctor_call(s, call_node, hdl_id, args, false)
	}
	if td_id, tok := find_imported_type(s, imp.module_id, m_sym); tok {
		td := s.type_defs.items[u32(td_id)]
		if td.kind == .Distinct {
			s.node_res[u32(call_node)] = Node_Res{kind = .Distinct_Ctor, id = u32(td_id)}
			if len(args) != 1 {
				emit_sema_error(s, .E0040_Arity_Mismatch, span, "distinct constructor expects 1 arg")
			} else {
				aty := infer_expr(s, base.Node_Id(args[0]), td.underlying_type)
				emit_unify_diag(s, unify_types(&s.uc, aty, td.underlying_type), span)
			}
			dty, _ := tp_new_nominal(&s.tp, .Distinct, td_id, nil)
			return dty
		}
		if td.kind == .Record {
			return infer_named_record_ctor_call(s, call_node, td_id, args)
		}
		if td.kind == .Struct && td.ctors_len == 1 {
			return infer_ctor_call(
				s, call_node, s.ctor_defs.items[td.ctors_start].id, args, expected,
			)
		}
	}
	cid, cnt := find_imported_ctor(
		s, imp.module_id, m_sym, resolve_expected_variant_td(s, expected),
	)
	if cnt == 1 {
		return infer_ctor_call(s, call_node, cid, args, expected)
	}
	if cnt > 1 {
		emit_sema_error(
			s, .E0032_Ambiguous_Constructor, span,
			"ambiguous imported constructor; qualify as mod.Type.Ctor",
		)
		return base.INVALID_TYPE
	}
	emit_sema_error(s, .E0029_Unresolved_Name, span, "unresolved imported function")
	return base.INVALID_TYPE
}

@(private = "file")
try_infer_qualified_or_static_call :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	obj_node: base.Node_Id,
	m_sym: base.Str_Id,
	args: []u32,
	expected: base.Type_Id,
) -> (base.Type_Id, bool) {
	span := ast.ast_get_span(s.ast_mod, call_node)
	ok := ast.ast_get_kind(s.ast_mod, obj_node)
	od := ast.ast_get_data(s.ast_mod, obj_node)
	if ok == .Ident_Lower {
		asym := map_ast_str(s, base.Str_Id(od.a))
		if imp, found := find_import_by_alias(s, asym); found {
			s.node_res[u32(obj_node)] = Node_Res{kind = .Import_Module, id = u32(imp.module_id)}
			return try_infer_import_member_call(s, call_node, imp, m_sym, args, expected, span), true
		}
	}
	if ok == .Field_Access {
		sub_d := ast.ast_get_data(s.ast_mod, obj_node)
		sub_obj := base.Node_Id(sub_d.a)
		if ast.ast_get_kind(s.ast_mod, sub_obj) == .Ident_Lower {
			asym := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, sub_obj).a))
			if imp, found := find_import_by_alias(s, asym); found {
				tsym := map_ast_str(s, base.Str_Id(sub_d.b))
				if eff_id, eok := find_imported_eff(s, imp.module_id, tsym); eok {
					s.node_res[u32(sub_obj)] = Node_Res{kind = .Import_Module, id = u32(imp.module_id)}
					return infer_effect_op_call(s, call_node, eff_id, m_sym, args, expected), true
				}
				if td_id, tok := find_imported_type(s, imp.module_id, tsym); tok {
					s.node_res[u32(sub_obj)] = Node_Res{kind = .Import_Module, id = u32(imp.module_id)}
					s.node_res[u32(obj_node)] = Node_Res{kind = .Type_Ref, id = u32(td_id)}
					if cid, cok := find_ctor_in_type(s, td_id, m_sym); cok {
						return infer_ctor_call(s, call_node, cid, args, expected), true
					}
					if sfn, sok := find_static_on_type(s, td_id, m_sym); sok {
						s.node_res[u32(call_node)] = Node_Res{kind = .Fn, id = u32(sfn)}
						return infer_fn_def_call(
							s, call_node, sfn, base.INVALID_TYPE, false, args,
							base.INVALID_TYPE, INVALID_ESC_NODE, false,
						), true
					}
					if mfn, mok := find_method_on_type(s, td_id, m_sym); mok {
						s.node_res[u32(call_node)] = Node_Res{kind = .Fn, id = u32(mfn)}
						return infer_fn_def_call(
							s, call_node, mfn, base.INVALID_TYPE, false, args,
							base.INVALID_TYPE, INVALID_ESC_NODE, false,
						), true
					}
				}
			}
		}
	}
	if ok == .Ident_Upper {
		return try_infer_upper_static_call(
			s, call_node, map_ast_str(s, base.Str_Id(od.a)), m_sym, args, expected,
		)
	}
	return base.INVALID_TYPE, false
}

@(private = "file")
infer_ability_method_call :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	obj_ty: base.Type_Id,
	abil_id: Abil_Def_Id,
	m_idx: u16,
	args: []u32,
	span: base.Byte_Span,
) -> base.Type_Id {
	ad := s.abil_defs.items[u32(abil_id)]
	md := s.abil_methods.items[ad.methods_start + u32(m_idx)]
	ok := s.tp.kinds.items[u32(obj_ty)]
	if ok == .Var {
		_ = tp_add_var_ability(&s.tp, obj_ty, abil_id)
	} else {
		queue_ability_check(s, obj_ty, abil_id, span)
	}
	s.node_res[u32(call_node)] = Node_Res{
		kind = .Ability_Method, id = u32(abil_id), aux = u32(m_idx),
	}
	if len(args) + 1 != int(md.params_len) {
		emit_sema_error(s, .E0040_Arity_Mismatch, span, "trait method argument count mismatch")
		return md.ret_type
	}
	self_arr := [1]base.Type_Id{obj_ty}
	for raw, idx in args {
		pt := subst_gen_args(s, s.abil_method_ps.items[md.params_start + 1 + u32(idx)], self_arr[:])
		aty := infer_expr(s, base.Node_Id(raw), pt)
		emit_unify_diag(s, unify_types(&s.uc, aty, pt), ast.ast_get_span(s.ast_mod, base.Node_Id(raw)))
	}
	return subst_gen_args(s, md.ret_type, self_arr[:])
}

@(private = "file")
infer_indirect_call_args :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	callee_ty: base.Type_Id,
	args: []u32,
	span: base.Byte_Span,
) -> base.Type_Id {
	rc := resolve_type_root(&s.tp, callee_ty)
	param_tys: Dyn_Buf(base.Type_Id)
	buf_init(&param_tys, 32)
	defer buf_destroy(&param_tys, s.scratch_alloc)
	if rc != base.INVALID_TYPE && s.tp.kinds.items[u32(rc)] == .Fn {
		fd := get_fn_desc(&s.tp, rc)
		fp := get_fn_params(&s.tp, fd)
		if len(args) != len(fp) {
			emit_sema_error(s, .E0040_Arity_Mismatch, span, "call argument count mismatch")
			return fd.ret_type
		}
		for raw, i in args {
			an := base.Node_Id(raw)
			aty := infer_expr(s, an, fp[i])
			emit_unify_diag(s, unify_assignable(s, aty, fp[i]), ast.ast_get_span(s.ast_mod, an))
		}
		merge_eff_row_into(s, s.current_eff_row, fd.effect_row, span)
		merge_err_row_into(s, s.current_err_row, fd.error_row, span)
		record_row_eff_uses_in_closures(s, fd.effect_row, span)
		return resolve_type_root(&s.tp, fd.ret_type)
	}
	for raw in args {
		_, _ = buf_push(&param_tys, s.scratch_alloc, infer_expr(s, base.Node_Id(raw), base.INVALID_TYPE))
	}
	ret, _ := tp_new_var(&s.tp, s.current_level)
	ce, _ := tp_new_row_var(&s.tp, .Effect, s.current_level)
	cu, _ := tp_new_row_var(&s.tp, .Error, s.current_level)
	want, _ := tp_new_fn(&s.tp, buf_slice(&param_tys), ret, ce, cu)
	emit_unify_diag(s, unify_types(&s.uc, callee_ty, want), span)
	merge_eff_row_into(s, s.current_eff_row, ce, span)
	merge_err_row_into(s, s.current_err_row, cu, span)
	record_row_eff_uses_in_closures(s, ce, span)
	return resolve_type_root(&s.tp, ret)
}

infer_call_expr :: proc(s: ^Sema, node: base.Node_Id, expected: base.Type_Id) -> base.Type_Id {
	d := ast.ast_get_data(s.ast_mod, node)
	span := ast.ast_get_span(s.ast_mod, node)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	if len(items) == 0 {
		return base.INVALID_TYPE
	}
	callee := base.Node_Id(items[0])
	args := items[1:]
	ck := ast.ast_get_kind(s.ast_mod, callee)
	cd := ast.ast_get_data(s.ast_mod, callee)
	if ck == .Field_Access {
		return infer_method_call_4step(s, node, callee, args, expected)
	}
	if ck == .Ident_Upper {
		return infer_upper_callee_call(s, node, callee, map_ast_str(s, base.Str_Id(cd.a)), args, expected)
	}
	if ck == .Ident_Lower {
		name := map_ast_str(s, base.Str_Id(cd.a))
		if _, _, is_loc := find_local_in_scopes(s, name); !is_loc {
			if fn_id, fok := find_local_fn_def(s, name); fok {
				s.node_res[u32(callee)] = Node_Res{kind = .Fn, id = u32(fn_id)}
				s.node_res[u32(node)] = Node_Res{kind = .Fn, id = u32(fn_id)}
				return infer_fn_def_call(
					s, node, fn_id, base.INVALID_TYPE, false, args,
					base.INVALID_TYPE, INVALID_ESC_NODE, false,
				)
			}
			if pfk := find_prelude_fn(&s.prelude, name); pfk != .None {
				return infer_prelude_fn_call(s, node, pfk, args, expected)
			}
		}
	}
	callee_ty := infer_expr(s, callee, base.INVALID_TYPE)
	res_ty := infer_indirect_call_args(s, node, callee_ty, args, span)
	if s.node_res[u32(callee)].kind == .Local {
		lsym := Local_Sym(s.node_res[u32(callee)].id)
		loc := s.locals.items[u32(lsym)]
		if loc.is_escape_exit {
			s.node_res[u32(node)] = Node_Res{
				kind = .Local, id = u32(lsym), flags = NODE_FLAG_ESCAPE_CALL,
			}
		} else if loc.is_resume_param {
			s.node_res[u32(node)] = Node_Res{
				kind = .Local, id = u32(lsym), flags = NODE_FLAG_RESUME_CALL,
			}
		}
	}
	return res_ty
}

@(private = "file")
infer_upper_callee_call :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	callee: base.Node_Id,
	name: base.Str_Id,
	args: []u32,
	expected: base.Type_Id,
) -> base.Type_Id {
	span := ast.ast_get_span(s.ast_mod, call_node)
	if name == s.prelude.s_some {
		s.node_res[u32(call_node)] = Node_Res{kind = .Option_Some}
		if len(args) != 1 {
			emit_sema_error(s, .E0040_Arity_Mismatch, span, "Some expects 1 argument")
			return base.INVALID_TYPE
		}
		elem_exp := base.INVALID_TYPE
		if expected != base.INVALID_TYPE {
			re := resolve_type_root(&s.tp, expected)
			if re != base.INVALID_TYPE && s.tp.kinds.items[u32(re)] == .Option {
				elem_exp = base.Type_Id(s.tp.a.items[u32(re)])
			}
		}
		vty := infer_expr(s, base.Node_Id(args[0]), elem_exp)
		mark_esc_first_class(s, s.node_esc[u32(base.Node_Id(args[0]))])
		opt, _ := tp_new_option(&s.tp, vty)
		return opt
	}
	if fn_id, fok := find_local_fn_def(s, name); fok {
		s.node_res[u32(callee)] = Node_Res{kind = .Fn, id = u32(fn_id)}
		s.node_res[u32(call_node)] = Node_Res{kind = .Fn, id = u32(fn_id)}
		return infer_fn_def_call(
			s, call_node, fn_id, base.INVALID_TYPE, false, args,
			base.INVALID_TYPE, INVALID_ESC_NODE, false,
		)
	}
	if hdl_id, hok := find_hdl_def(s, name); hok {
		return infer_handler_ctor_call(s, call_node, hdl_id, args, false)
	}
	if def_id, dok := find_local_type_def(s, name); dok {
		td := s.type_defs.items[u32(def_id)]
		if td.kind == .Distinct {
			s.node_res[u32(call_node)] = Node_Res{kind = .Distinct_Ctor, id = u32(def_id)}
			if len(args) != 1 {
				emit_sema_error(s, .E0040_Arity_Mismatch, span, "distinct constructor expects 1 arg")
			} else {
				aty := infer_expr(s, base.Node_Id(args[0]), td.underlying_type)
				emit_unify_diag(s, unify_types(&s.uc, aty, td.underlying_type), span)
			}
			dty, _ := tp_new_nominal(&s.tp, .Distinct, def_id, nil)
			return dty
		}
		if td.kind == .Record {
			return infer_named_record_ctor_call(s, call_node, def_id, args)
		}
		if td.kind == .Struct && td.ctors_len == 1 {
			return infer_ctor_call(s, call_node, s.ctor_defs.items[td.ctors_start].id, args, expected)
		}
	}
	if cid, cok := resolve_bare_ctor(s, name, expected, span); cok {
		return infer_ctor_call(s, call_node, cid, args, expected)
	}
	return base.INVALID_TYPE
}
