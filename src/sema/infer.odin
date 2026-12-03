package sema

import "exp:ast"
import "exp:base"

@(private = "file")
is_untagged_union_def :: proc(s: ^Sema, td_id: Type_Def_Id) -> bool {
	if td_id == s.ty_union2_def || td_id == s.ty_union3_def || td_id == s.ty_union4_def {
		return true
	}
	if td_id == INVALID_TYPE_DEF || u32(td_id) >= s.type_defs.count {
		return false
	}
	ts := s.type_defs.items[u32(td_id)].extern_ts_name
	return ts == s.prelude.s_union2 || ts == s.prelude.s_union3 || ts == s.prelude.s_union4
}

@(private = "file")
types_match_for_union :: proc(
	s: ^Sema,
	raw_actual: base.Type_Id,
	raw_arm: base.Type_Id,
	depth: u32,
	covariant: bool = true,
) -> bool {
	if raw_actual == base.INVALID_TYPE || raw_arm == base.INVALID_TYPE || depth >= 16 {
		return false
	}
	actual := resolve_type_root(&s.tp, raw_actual)
	arm := resolve_type_root(&s.tp, raw_arm)
	if actual == arm {
		return true
	}
	if covariant && is_opaque_subtype(s, actual, arm, depth + 1) {
		return true
	}
	ak := s.tp.kinds.items[u32(actual)]
	bk := s.tp.kinds.items[u32(arm)]
	if ak == .Int_Lit_Poly && bk == .Prim_Int {
		return true
	}
	if ak == bk {
		switch ak {
		case .Prim_Unit, .Prim_Never, .Prim_Bool, .Prim_Int, .Prim_Float, .Prim_String,
			.Prim_Bytes:
			return true
		case .Option, .List, .Vector:
			return types_match_for_union(
				s, base.Type_Id(s.tp.a.items[u32(actual)]), base.Type_Id(s.tp.a.items[u32(arm)]),
				depth + 1, covariant,
			)
		case .Ref:
			return types_match_for_union(
				s, base.Type_Id(s.tp.a.items[u32(actual)]), base.Type_Id(s.tp.a.items[u32(arm)]),
				depth + 1, false,
			)
		case .Variant, .Distinct, .Opaque_Extern:
			a_td := Type_Def_Id(s.tp.a.items[u32(actual)])
			b_td := Type_Def_Id(s.tp.a.items[u32(arm)])
			same := a_td == b_td
			if !same && ak == .Opaque_Extern {
				ats := s.type_defs.items[u32(a_td)].extern_ts_name
				bts := s.type_defs.items[u32(b_td)].extern_ts_name
				same = ats != base.INVALID_STR && ats == bts
			}
			if !same {
				return false
			}
			arg_cov := covariant && ak != .Opaque_Extern &&
				!(ak == .Variant && s.type_defs.items[u32(a_td)].has_mut_fields)
			a_args := get_nominal_args(&s.tp, actual)
			b_args := get_nominal_args(&s.tp, arm)
			if len(a_args) != len(b_args) {
				return false
			}
			for i := 0; i < len(a_args); i += 1 {
				if !types_match_for_union(s, a_args[i], b_args[i], depth + 1, arg_cov) {
					return false
				}
			}
			return true
		case .Invalid, .Int_Lit_Poly, .Var, .Link, .Gen, .Rigid, .App, .Fn, .Tuple, .Record,
			.Map, .Range, .Handler, .Error_Union, .Fail_Set, .Fiber, .Channel, .Semaphore:
		}
	}
	return false
}

@(private = "file")
is_assignable_to_union :: proc(
	s: ^Sema,
	actual: base.Type_Id,
	expected: base.Type_Id,
	depth: u32,
) -> bool {
	exp_args := get_nominal_args(&s.tp, expected)
	if len(exp_args) == 0 {
		return false
	}
	ak := s.tp.kinds.items[u32(actual)]
	if ak == .Opaque_Extern && is_untagged_union_def(s, Type_Def_Id(s.tp.a.items[u32(actual)])) {
		act_args := get_nominal_args(&s.tp, actual)
		if len(act_args) == 0 {
			return false
		}
		for a_arm in act_args {
			matched := false
			for e_arm in exp_args {
				if types_match_for_union(s, a_arm, e_arm, depth + 1) {
					matched = true
					break
				}
			}
			if !matched {
				return false
			}
		}
		return true
	}
	for e_arm in exp_args {
		if types_match_for_union(s, actual, e_arm, depth + 1) {
			return true
		}
	}
	return false
}

is_opaque_subtype :: proc(
	s: ^Sema,
	raw_actual: base.Type_Id,
	raw_expected: base.Type_Id,
	depth: u32 = 0,
) -> bool {
	if raw_actual == base.INVALID_TYPE || raw_expected == base.INVALID_TYPE || depth >= 16 {
		return false
	}
	actual := resolve_type_root(&s.tp, raw_actual)
	expected := resolve_type_root(&s.tp, raw_expected)
	if actual == expected {
		return false
	}
	ak := s.tp.kinds.items[u32(actual)]
	ek := s.tp.kinds.items[u32(expected)]
	if ak == .Option && ek == .Option {
		return is_opaque_subtype(
			s, base.Type_Id(s.tp.a.items[u32(actual)]), base.Type_Id(s.tp.a.items[u32(expected)]),
			depth + 1,
		)
	}
	if ak == .List && ek == .List {
		return is_opaque_subtype(
			s, base.Type_Id(s.tp.a.items[u32(actual)]), base.Type_Id(s.tp.a.items[u32(expected)]),
			depth + 1,
		)
	}
	if ek == .Opaque_Extern && is_untagged_union_def(s, Type_Def_Id(s.tp.a.items[u32(expected)])) {
		return is_assignable_to_union(s, actual, expected, depth)
	}
	if ak != .Opaque_Extern || ek != .Opaque_Extern {
		return false
	}
	target_td_id := Type_Def_Id(s.tp.a.items[u32(expected)])
	target_td := s.type_defs.items[u32(target_td_id)]
	cur := Type_Def_Id(s.tp.a.items[u32(actual)])
	for hop := 0; hop < 32 && cur != INVALID_TYPE_DEF; hop += 1 {
		ctd := s.type_defs.items[u32(cur)]
		matched := cur == target_td_id ||
			(target_td.extern_ts_name != base.INVALID_STR &&
				ctd.extern_ts_name == target_td.extern_ts_name)
		if matched {
			if cur == target_td_id && len(get_nominal_args(&s.tp, expected)) > 0 {
				return false
			}
			return len(get_nominal_args(&s.tp, expected)) == 0
		}
		cur = ctd.super_type
	}
	return false
}

unify_assignable :: proc(s: ^Sema, actual: base.Type_Id, expected: base.Type_Id) -> Unify_Result {
	if is_opaque_subtype(s, actual, expected, 0) {
		return Unify_Result{err = .Ok}
	}
	return unify_types(&s.uc, actual, expected)
}

@(private = "file")
precheck_extern_fns :: proc(s: ^Sema) {
	mark := base.scratch_mark_save(s.scratch_alloc)
	defer base.scratch_mark_restore(mark)
	tp_binds: Dyn_Buf(Ty_Param_Binding)
	buf_init(&tp_binds, 32)
	defer buf_destroy(&tp_binds, s.scratch_alloc)
	s.current_level = 1
	for i := u32(1); i < s.fn_defs.count; i += 1 {
		fd := &s.fn_defs.items[i]
		if fd.is_imported || (!(.Extern in fd.attrs) && !(.Macro in fd.attrs)) {
			continue
		}
		fn_id := Fn_Def_Id(i)
		setup_fn_sig(s, fn_id, &tp_binds)
		if .Extern in fd.attrs {
			validate_extern_fn_decl(s, fn_id)
		} else {
			validate_macro_fn_decl(s, fn_id)
		}
		close_unreferenced_fn_row_tails(s, fn_id)
		ty_cnt, row_cnt := generalize_type(&s.uc, fd.fn_type, 1)
		fd.gen_ty_count = ty_cnt
		fd.gen_row_count = row_cnt
		collect_fn_abil_reqs(s, fn_id)
	}
	s.current_level = 0
}

queue_ability_check :: proc(
	s: ^Sema,
	ty: base.Type_Id,
	abil: Abil_Def_Id,
	span: base.Byte_Span,
) {
	if ty == base.INVALID_TYPE || abil == INVALID_ABIL_DEF {
		return
	}
	_, _ = buf_push(&s.abil_checks, s.comp_alloc, Abil_Check_Task{
		ty = ty, abil = abil, span = span, fn_def = s.current_fn,
	})
}

@(private = "file")
var_has_ability :: proc(s: ^Sema, ty: base.Type_Id, abil: Abil_Def_Id) -> bool {
	cur := tp_get_var_abil_head(&s.tp, ty)
	for cur != 0 {
		if s.tp.var_abils.items[cur].abil_def == abil {
			return true
		}
		cur = s.tp.var_abils.items[cur].next
	}
	return false
}

@(private = "file")
type_has_explicit_impl :: proc(s: ^Sema, def_id: Type_Def_Id, abil: Abil_Def_Id) -> bool {
	for impl in buf_slice(&s.abil_impls) {
		if impl.type_def == def_id && impl.abil_def == abil {
			return true
		}
	}
	return false
}

type_satisfies_ability :: proc(
	s: ^Sema,
	raw_ty: base.Type_Id,
	abil: Abil_Def_Id,
	depth: u32 = 0,
) -> bool {
	vis: [MAX_TYPE_DEPTH]Type_Def_Id
	vis_len: u32 = 0
	return type_satisfies_ability_rec(s, raw_ty, abil, depth, &vis, &vis_len)
}

@(private = "file")
type_satisfies_ability_rec :: proc(
	s: ^Sema,
	raw_ty: base.Type_Id,
	abil: Abil_Def_Id,
	depth: u32,
	vis: ^[MAX_TYPE_DEPTH]Type_Def_Id,
	vis_len: ^u32,
) -> bool {
	if raw_ty == base.INVALID_TYPE || depth >= MAX_TYPE_DEPTH {
		return true
	}
	ty := resolve_type_root(&s.tp, raw_ty)
	idx := u32(ty)
	k := s.tp.kinds.items[idx]
	if k == .Var || k == .Gen || k == .Rigid {
		if abil == ABIL_SHOW || abil == ABIL_EQ || abil == ABIL_ORD {
			return true
		}
		return var_has_ability(s, ty, abil)
	}
	if abil == ABIL_SHOW || abil == ABIL_EQ || abil == ABIL_ORD {
		return type_satisfies_structural_abil(s, ty, k, abil, depth, vis, vis_len)
	}
	if abil >= ABIL_ADD && abil <= ABIL_NEG {
		if k == .Prim_Int || k == .Prim_Float || k == .Int_Lit_Poly {
			return true
		}
		if k == .Distinct {
			td := s.type_defs.items[s.tp.a.items[idx]]
			uk := s.tp.kinds.items[u32(resolve_type_root(&s.tp, td.underlying_type))]
			return uk == .Prim_Int || uk == .Prim_Float
		}
	}
	if k == .Variant || k == .Distinct || k == .Opaque_Extern {
		return type_has_explicit_impl(s, Type_Def_Id(s.tp.a.items[idx]), abil)
	}
	if k == .Record && s.tp.b.items[idx] != 0 {
		return type_has_explicit_impl(s, Type_Def_Id(s.tp.b.items[idx]), abil)
	}
	return false
}

@(private = "file")
variant_satisfies_structural_abil :: proc(
	s: ^Sema,
	ty: base.Type_Id,
	td_id: Type_Def_Id,
	abil: Abil_Def_Id,
	depth: u32,
	vis: ^[MAX_TYPE_DEPTH]Type_Def_Id,
	vis_len: ^u32,
) -> bool {
	if type_has_explicit_impl(s, td_id, abil) {
		return true
	}
	for i := u32(0); i < vis_len^; i += 1 {
		if vis[i] == td_id {
			return true
		}
	}
	if vis_len^ < MAX_TYPE_DEPTH {
		vis[vis_len^] = td_id
		vis_len^ += 1
	}
	defer if vis_len^ > 0 && vis[vis_len^ - 1] == td_id { vis_len^ -= 1 }
	targs := get_nominal_args(&s.tp, ty)
	td := s.type_defs.items[u32(td_id)]
	for c := u32(0); c < u32(td.ctors_len); c += 1 {
		cd := s.ctor_defs.items[td.ctors_start + c]
		for f := u32(0); f < u32(cd.fields_len); f += 1 {
			raw_ft := s.field_defs.items[cd.fields_start + f].type_id
			ft := subst_gen_args(s, raw_ft, targs) if len(targs) > 0 else raw_ft
			if !type_satisfies_ability_rec(s, ft, abil, depth + 1, vis, vis_len) {
				return false
			}
		}
	}
	return true
}

@(private = "file")
type_satisfies_structural_abil :: proc(
	s: ^Sema,
	ty: base.Type_Id,
	k: Type_Kind,
	abil: Abil_Def_Id,
	depth: u32,
	vis: ^[MAX_TYPE_DEPTH]Type_Def_Id,
	vis_len: ^u32,
) -> bool {
	idx := u32(ty)
	switch k {
	case .Invalid, .Prim_Unit, .Prim_Never, .Prim_Bool, .Prim_Int, .Prim_Float, .Prim_String,
		.Prim_Bytes, .Int_Lit_Poly, .Range:
		return true
	case .Fn, .Handler, .Ref, .Channel, .Semaphore, .Fiber:
		return false
	case .Opaque_Extern:
		return abil == ABIL_EQ || type_has_explicit_impl(s, Type_Def_Id(s.tp.a.items[idx]), abil)
	case .Option, .List, .Vector:
		elem := base.Type_Id(s.tp.a.items[idx])
		return type_satisfies_ability_rec(s, elem, abil, depth + 1, vis, vis_len)
	case .Map:
		kt := base.Type_Id(s.tp.a.items[idx])
		vt := base.Type_Id(s.tp.b.items[idx])
		return type_satisfies_ability_rec(s, kt, abil, depth + 1, vis, vis_len) &&
			type_satisfies_ability_rec(s, vt, abil, depth + 1, vis, vis_len)
	case .Tuple:
		for e in get_tuple_elems(&s.tp, ty) {
			if !type_satisfies_ability_rec(s, e, abil, depth + 1, vis, vis_len) {
				return false
			}
		}
		return true
	case .Record:
		row_id := resolve_row_root(&s.tp, base.Row_Id(s.tp.a.items[idx]))
		for e in get_row_entries(&s.tp, row_id) {
			if !type_satisfies_ability_rec(s, e.payload, abil, depth + 1, vis, vis_len) {
				return false
			}
		}
		return true
	case .Distinct:
		td_id := Type_Def_Id(s.tp.a.items[idx])
		if type_has_explicit_impl(s, td_id, abil) {
			return true
		}
		return type_satisfies_ability_rec(
			s, s.type_defs.items[u32(td_id)].underlying_type, abil, depth + 1, vis, vis_len,
		)
	case .Variant:
		return variant_satisfies_structural_abil(
			s, ty, Type_Def_Id(s.tp.a.items[idx]), abil, depth, vis, vis_len,
		)
	case .Var, .Link, .Gen, .Rigid, .App, .Error_Union, .Fail_Set:
		return true
	}
	unreachable()
}

@(private = "file")
check_all_ability_tasks :: proc(s: ^Sema) {
	for task in buf_slice(&s.abil_checks) {
		if !type_satisfies_ability(s, task.ty, task.abil, 0) {
			emit_sema_error(
				s, .E0058_Missing_Ability_Instance, task.span,
				"type does not satisfy required trait constraint",
			)
		}
	}
}

make_synth_default_sym :: proc(s: ^Sema, td_name, fld_name: base.Str_Id) -> base.Str_Id {
	bb: base.Byte_Builder
	base.builder_init(&bb, s.scratch_alloc)
	defer base.builder_destroy(&bb)
	_ = base.push_string(&bb, "$def_")
	_ = base.push_string(&bb, get_sym_text(s, td_name))
	_ = base.push_byte(&bb, '$')
	_ = base.push_string(&bb, get_sym_text(s, fld_name))
	sym, _ := base.intern_string(s.interner, base.get_builder_string(&bb))
	return sym
}

make_synth_hdl_ctor_sym :: proc(s: ^Sema, hdl_name: base.Str_Id) -> base.Str_Id {
	bb: base.Byte_Builder
	base.builder_init(&bb, s.scratch_alloc)
	defer base.builder_destroy(&bb)
	_ = base.push_string(&bb, "$hdl_")
	_ = base.push_string(&bb, get_sym_text(s, hdl_name))
	sym, _ := base.intern_string(s.interner, base.get_builder_string(&bb))
	return sym
}

@(private = "file")
build_synth_hdl_ctor_eff_row :: proc(s: ^Sema, hd: Hdl_Def) -> base.Row_Id {
	entries: Dyn_Buf(Row_Entry)
	buf_init(&entries, u32(MAX_ROW_LEN))
	defer buf_destroy(&entries, s.scratch_alloc)
	for ci := u32(0); ci < u32(hd.req_caps_len); ci += 1 {
		eid := s.hdl_req_caps.items[hd.req_caps_start + ci]
		ed := s.eff_defs.items[u32(eid)]
		hty, _ := tp_new_handler(&s.tp, eid)
		ent := make_row_entry(s.interner, ed.name, hty, 0, LIN_OPEN)
		_, _ = buf_push(&entries, s.scratch_alloc, ent)
	}
	if row_has_effect_sym(s, hd.init_eff_row, s.prelude.s_async_eff) {
		hty, _ := tp_new_handler(&s.tp, s.eff_async_id)
		ent := make_row_entry(s.interner, s.prelude.s_async_eff, hty, 0, LIN_ONE)
		_, _ = buf_push(&entries, s.scratch_alloc, ent)
	}
	if entries.count == 0 {
		return ROW_EMPTY_EFF
	}
	r, _ := tp_new_row(&s.tp, .Effect, buf_slice(&entries), base.INVALID_ROW, 0)
	return r
}

@(private = "file")
build_closed_err_row :: proc(s: ^Sema, raw_err: base.Row_Id) -> base.Row_Id {
	if raw_err == base.INVALID_ROW {
		return ROW_EMPTY_ERR
	}
	es: Dyn_Buf(Row_Entry)
	buf_init(&es, u32(MAX_ROW_LEN))
	defer buf_destroy(&es, s.scratch_alloc)
	_, _, _ = flatten_row(&s.uc, raw_err, &es)
	if es.count == 0 {
		return ROW_EMPTY_ERR
	}
	r, _ := tp_new_row(&s.tp, .Error, buf_slice(&es), base.INVALID_ROW, 0)
	return r
}

@(private = "file")
register_exported_handler_ctor_fns :: proc(s: ^Sema) {
	ptys: Dyn_Buf(base.Type_Id)
	buf_init(&ptys, 16)
	defer buf_destroy(&ptys, s.scratch_alloc)
	for i := u32(1); i < s.hdl_defs.count; i += 1 {
		hd := s.hdl_defs.items[i]
		if hd.is_imported || !hd.is_exported || hd.ast_node == base.INVALID_NODE ||
		   hd.handler_type == base.INVALID_TYPE {
			continue
		}
		buf_clear(&ptys)
		for pi := u32(0); pi < u32(hd.params_len); pi += 1 {
			ploc := s.fn_param_locals.items[hd.params_start + pi]
			pt := resolve_type_root(&s.tp, s.locals.items[u32(ploc)].type_id)
			_, _ = buf_push(&ptys, s.scratch_alloc, pt)
		}
		eff_r := build_synth_hdl_ctor_eff_row(s, hd)
		err_r := build_closed_err_row(s, hd.init_err_row)
		fn_ty, _ := tp_new_fn(&s.tp, buf_slice(&ptys), hd.handler_type, eff_r, err_r)
		sym := make_synth_hdl_ctor_sym(s, hd.name)
		f_idx, ok := buf_push(&s.fn_defs, s.comp_alloc, Fn_Def{
			name              = sym,
			ast_node          = base.INVALID_NODE,
			span              = hd.span,
			origin_module     = s.module_id,
			is_exported       = true,
			is_synth_hdl_ctor = true,
			synth_hdl_id      = Hdl_Def_Id(i),
			fn_type           = fn_ty,
			params_len        = hd.params_len,
		})
		if ok {
			s.fn_defs.items[f_idx].id = Fn_Def_Id(f_idx)
			s.hdl_defs.items[i].ctor_fn = Fn_Def_Id(f_idx)
		}
	}
}

@(private = "file")
register_exported_default_fns :: proc(s: ^Sema) {
	for i := u32(1); i < s.type_defs.count; i += 1 {
		td := s.type_defs.items[i]
		if td.is_imported || !td.is_exported || (td.kind != .Record && td.kind != .Struct) {
			continue
		}
		for f := u32(0); f < u32(td.fields_len); f += 1 {
			fd := s.field_defs.items[td.fields_start + f]
			if !fd.has_default || fd.default_node == base.INVALID_NODE {
				continue
			}
			sym := make_synth_default_sym(s, td.name, fd.name)
			fn_ty, _ := tp_new_fn(&s.tp, nil, fd.type_id, ROW_EMPTY_EFF, ROW_EMPTY_ERR)
			f_idx, ok := buf_push(&s.fn_defs, s.comp_alloc, Fn_Def{
				name             = sym,
				ast_node         = fd.default_node,
				span             = ast.ast_get_span(s.ast_mod, fd.default_node),
				origin_module    = s.module_id,
				is_exported      = true,
				is_synth_default = true,
				fn_type          = fn_ty,
				abi_mode         = .Pure,
			})
			if ok {
				s.fn_defs.items[f_idx].id = Fn_Def_Id(f_idx)
			}
		}
	}
}

@(private = "file")
check_default_field_exprs :: proc(s: ^Sema) {
	for i := u32(1); i < s.type_defs.count; i += 1 {
		td := s.type_defs.items[i]
		if td.is_imported || (td.kind != .Record && td.kind != .Struct) {
			continue
		}
		for f := u32(0); f < u32(td.fields_len); f += 1 {
			fd := s.field_defs.items[td.fields_start + f]
			if fd.has_default && fd.default_node != base.INVALID_NODE {
				dty := infer_expr(s, fd.default_node, fd.type_id)
				emit_unify_diag(
					s, unify_assignable(s, dty, fd.type_id), ast.ast_get_span(s.ast_mod, fd.default_node),
				)
			}
		}
	}
	default_int_lit_vars(&s.uc, 0)
}

@(private = "file")
expr_refs_unchecked_local_fn :: proc(s: ^Sema, root: base.Node_Id) -> bool {
	if root == base.INVALID_NODE {
		return false
	}
	stack: [256]base.Node_Id
	sp: u32 = 1
	stack[0] = root
	for sp > 0 {
		sp -= 1
		cur := stack[sp]
		if cur == base.INVALID_NODE {
			continue
		}
		k := ast.ast_get_kind(s.ast_mod, cur)
		d := ast.ast_get_data(s.ast_mod, cur)
		if k == .Ident_Lower || k == .Ident_Upper {
			sym := map_ast_str(s, base.Str_Id(d.a))
			if fid, found := find_local_fn_def(s, sym); found {
				if s.fn_defs.items[u32(fid)].fn_type == base.INVALID_TYPE {
					return true
				}
			}
			continue
		}
		if k == .Field_Access {
			msym := map_ast_str(s, base.Str_Id(d.b))
			for i := u32(1); i < s.fn_defs.count; i += 1 {
				fd := s.fn_defs.items[i]
				if !fd.is_imported && (fd.is_method || fd.is_static_fn) &&
					fd.name == msym && fd.fn_type == base.INVALID_TYPE {
					return true
				}
			}
		}
		push_ast_children_for_scan(s.ast_mod, cur, stack[:], &sp)
	}
	return false
}

@(private = "file")
check_top_level_bindings :: proc(s: ^Sema) {
	for i := u32(1); i < s.bind_defs.count; i += 1 {
		bd := &s.bind_defs.items[i]
		if bd.is_imported || bd.ast_node == base.INVALID_NODE {
			continue
		}
		d := ast.ast_get_data(s.ast_mod, bd.ast_node)
		ex := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
		if len(ex) < 3 {
			continue
		}
		ty_node := base.Node_Id(ex[1])
		init_node := base.Node_Id(ex[2])
		annot := lower_type_node(s, ty_node, nil) if ty_node != base.INVALID_NODE else base.INVALID_TYPE
		if expr_refs_unchecked_local_fn(s, init_node) {
			if annot != base.INVALID_TYPE {
				bd.type_id = annot
			} else {
				bd.type_id, _ = tp_new_var(&s.tp, 0)
			}
			bd.is_deferred = true
			continue
		}
		s.current_level = 1
		ity := infer_expr(s, init_node, annot)
		if annot != base.INVALID_TYPE {
			emit_unify_diag(s, unify_assignable(s, ity, annot), bd.span)
			bd.type_id = annot
		} else {
			default_int_lit_vars(&s.uc, 1)
			bd.type_id = resolve_type_root(&s.tp, ity)
		}
		s.current_level = 0
	}
}

@(private = "file")
check_deferred_top_level_bindings :: proc(s: ^Sema) {
	for i := u32(1); i < s.bind_defs.count; i += 1 {
		bd := &s.bind_defs.items[i]
		if !bd.is_deferred || bd.ast_node == base.INVALID_NODE {
			continue
		}
		bd.is_deferred = false
		d := ast.ast_get_data(s.ast_mod, bd.ast_node)
		ex := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
		if len(ex) < 3 {
			continue
		}
		init_node := base.Node_Id(ex[2])
		s.current_level = 1
		ity := infer_expr(s, init_node, bd.type_id)
		emit_unify_diag(s, unify_assignable(s, ity, bd.type_id), bd.span)
		default_int_lit_vars(&s.uc, 1)
		bd.type_id = resolve_type_root(&s.tp, bd.type_id)
		s.current_level = 0
	}
}

@(private = "file")
bind_fn_type_params_and_where :: proc(
	s: ^Sema,
	ex: []u32,
	tp_binds: ^Dyn_Buf(Ty_Param_Binding),
) {
	ret_node := base.Node_Id(ex[2])
	eff_node := base.Node_Id(ex[3])
	tp_base := 9 + ex[5]
	p_base := tp_base + ex[6]
	c_base := p_base + ex[7]
	buf_clear(tp_binds)
	for i := u32(0); i < ex[6]; i += 1 {
		tpn := base.Node_Id(ex[tp_base + i])
		sym := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, tpn).a))
		dom, is_row := classify_row_type_param(
			s, ex[p_base:p_base + ex[7]], ret_node, eff_node, sym,
		)
		if is_row {
			rv, _ := tp_new_row_rigid(&s.tp, dom, sym, s.current_level)
			ev := base.INVALID_ROW
			if dom == .Effect {
				ev, _ = tp_new_row_rigid(&s.tp, .Error, sym, s.current_level)
			} else if dom == .Error {
				ev = rv
			}
			b := Ty_Param_Binding{
				name       = sym,
				row_id     = rv,
				err_row_id = ev,
				row_domain = dom,
				is_row     = true,
			}
			_, _ = buf_push(tp_binds, s.scratch_alloc, b)
		} else {
			tv, _ := tp_new_rigid(&s.tp, sym, s.current_level)
			_, _ = buf_push(tp_binds, s.scratch_alloc, Ty_Param_Binding{name = sym, type_id = tv})
		}
	}
	for i := u32(0); i < ex[8]; i += 1 {
		cd := ast.ast_get_data(s.ast_mod, base.Node_Id(ex[c_base + i]))
		vsym := map_ast_str(s, base.Str_Id(cd.a))
		ab_node := base.Node_Id(cd.b)
		if ast.ast_get_kind(s.ast_mod, ab_node) != .Ty_Named {
			continue
		}
		ad := ast.ast_get_data(s.ast_mod, ab_node)
		aitems := ast.ast_get_extra_slice(s.ast_mod, ad.a, ad.b)
		if len(aitems) == 0 {
			continue
		}
		asym := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, base.Node_Id(aitems[0])).a))
		if abil_id, ok := find_abil_def(s, asym); ok {
			for b in buf_slice(tp_binds) {
				if b.name == vsym && !b.is_row {
					_ = tp_add_var_ability(&s.tp, b.type_id, abil_id)
				}
			}
		}
	}
}

@(private = "file")
bind_method_recv_tparams :: proc(
	s: ^Sema,
	fd: Fn_Def,
	tp_binds: ^Dyn_Buf(Ty_Param_Binding),
	recv_targs: ^Dyn_Buf(base.Type_Id),
) {
	if !fd.is_method || fd.recv_type_def == INVALID_TYPE_DEF {
		return
	}
	rtd := s.type_defs.items[u32(fd.recv_type_def)]
	for ti := u32(0); ti < u32(rtd.tparams_len); ti += 1 {
		tsym := s.tparam_syms.items[rtd.tparams_start + ti]
		found_tv := base.INVALID_TYPE
		for b in buf_slice(tp_binds) {
			if b.name == tsym && !b.is_row {
				found_tv = b.type_id
				break
			}
		}
		if found_tv == base.INVALID_TYPE {
			found_tv, _ = tp_new_rigid(&s.tp, tsym, s.current_level)
			_, _ = buf_push(
				tp_binds, s.scratch_alloc, Ty_Param_Binding{name = tsym, type_id = found_tv},
			)
		}
		_, _ = buf_push(recv_targs, s.scratch_alloc, found_tv)
	}
}

@(private = "file")
setup_fn_sig :: proc(s: ^Sema, fn_id: Fn_Def_Id, tp_binds: ^Dyn_Buf(Ty_Param_Binding)) {
	fd := &s.fn_defs.items[u32(fn_id)]
	d := ast.ast_get_data(s.ast_mod, fd.ast_node)
	ex := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	ret_node := base.Node_Id(ex[2])
	eff_node := base.Node_Id(ex[3])
	p_cnt := ex[7]
	p_base := 9 + ex[5] + ex[6]
	bind_fn_type_params_and_where(s, ex, tp_binds)
	recv_targs: Dyn_Buf(base.Type_Id)
	buf_init(&recv_targs, 8)
	defer buf_destroy(&recv_targs, s.scratch_alloc)
	bind_method_recv_tparams(s, fd^, tp_binds, &recv_targs)
	env := Ty_Env{dyn_binds = tp_binds, level = s.current_level, use_rigid_rows = true}
	ptys: Dyn_Buf(base.Type_Id)
	buf_init(&ptys, 64)
	defer buf_destroy(&ptys, s.scratch_alloc)
	fd.params_start = s.fn_param_locals.count
	for i := u32(0); i < p_cnt; i += 1 {
		pn := base.Node_Id(ex[p_base + i])
		pd := ast.ast_get_data(s.ast_mod, pn)
		psym := map_ast_str(s, base.Str_Id(pd.a))
		pty := base.INVALID_TYPE
		if base.Node_Id(pd.b) != base.INVALID_NODE {
			pty = lower_type_node(s, base.Node_Id(pd.b), &env)
			fd.has_type_annots = true
		} else if i == 0 && fd.is_method && fd.recv_type_def != INVALID_TYPE_DEF {
			pty = instantiate_type_def(s, fd.recv_type_def, buf_slice(&recv_targs), fd.span)
		} else {
			pty, _ = tp_new_var(&s.tp, s.current_level)
		}
		_, _ = buf_push(&ptys, s.scratch_alloc, pty)
		lsym := declare_param_placeholder(s, fn_id, psym, pty, pn)
		_, _ = buf_push(&s.fn_param_locals, s.comp_alloc, lsym)
		s.node_res[u32(pn)] = Node_Res{kind = .Local, id = u32(lsym)}
		s.node_types[u32(pn)] = pty
	}
	fd.has_ret_annot = ret_node != base.INVALID_NODE
	fd.has_eff_annot = eff_node != base.INVALID_NODE
	ret_ty := base.INVALID_TYPE
	if ret_node != base.INVALID_NODE {
		ret_ty = lower_type_node(s, ret_node, &env)
		fd.has_type_annots = true
	} else {
		ret_ty, _ = tp_new_var(&s.tp, s.current_level)
	}
	eff_r, err_r := ROW_EMPTY_EFF, ROW_EMPTY_ERR
	if eff_node != base.INVALID_NODE {
		eff_r, err_r = lower_effect_row_node(s, eff_node, &env, 0)
	} else if !fd.has_ret_annot {
		eff_r, _ = tp_new_row_var(&s.tp, .Effect, s.current_level)
		err_r, _ = tp_new_row_var(&s.tp, .Error, s.current_level)
	}
	fn_ty, _ := tp_new_fn(&s.tp, buf_slice(&ptys), ret_ty, eff_r, err_r)
	fd.fn_type = fn_ty
}

@(private = "file")
declare_param_placeholder :: proc(
	s: ^Sema,
	fn_id: Fn_Def_Id,
	name: base.Str_Id,
	ty: base.Type_Id,
	pn: base.Node_Id,
) -> Local_Sym {
	idx, ok := buf_push(&s.locals, s.comp_alloc, Local_Var_Desc{
		name        = name,
		type_id     = ty,
		decl_node   = pn,
		span        = ast.ast_get_span(s.ast_mod, pn),
		owner_fn    = fn_id,
		scope_depth = 1,
		is_param    = true,
		esc_node    = new_esc_node(s, .Second_Class),
	})
	if !ok {
		return INVALID_LOCAL
	}
	s.locals.items[idx].id = Local_Sym(idx)
	return Local_Sym(idx)
}

@(private = "file")
classify_row_type_param :: proc(
	s: ^Sema,
	params: []u32,
	ret_node: base.Node_Id,
	eff_node: base.Node_Id,
	sym: base.Str_Id,
) -> (Row_Domain, bool) {
	if eff_node != base.INVALID_NODE {
		if dom, ok := node_classify_row_var(s, eff_node, sym, 0); ok {
			return dom, true
		}
	}
	if ret_node != base.INVALID_NODE {
		if dom, ok := node_classify_row_var(s, ret_node, sym, 0); ok {
			return dom, true
		}
	}
	for raw in params {
		ty_n := base.Node_Id(ast.ast_get_data(s.ast_mod, base.Node_Id(raw)).b)
		if ty_n != base.INVALID_NODE {
			if dom, ok := node_classify_row_var(s, ty_n, sym, 0); ok {
				return dom, true
			}
		}
	}
	return .Record, false
}

@(private = "file")
err_arg_mentions_ty_var :: proc(
	s: ^Sema,
	node: base.Node_Id,
	sym: base.Str_Id,
	depth: u32,
) -> bool {
	if node == base.INVALID_NODE || depth >= MAX_TYPE_DEPTH {
		return false
	}
	k := ast.ast_get_kind(s.ast_mod, node)
	d := ast.ast_get_data(s.ast_mod, node)
	if k == .Ty_Var {
		return map_ast_str(s, base.Str_Id(d.a)) == sym
	}
	if k == .Ty_Error_Union {
		for raw in ast.ast_get_extra_slice(s.ast_mod, d.a, d.b) {
			if err_arg_mentions_ty_var(s, base.Node_Id(raw), sym, depth + 1) {
				return true
			}
		}
	}
	return false
}

@(private = "file")
node_classify_row_var :: proc(
	s: ^Sema,
	node: base.Node_Id,
	sym: base.Str_Id,
	depth: u32,
) -> (Row_Domain, bool) {
	if node == base.INVALID_NODE || depth >= MAX_TYPE_DEPTH {
		return .Record, false
	}
	k := ast.ast_get_kind(s.ast_mod, node)
	d := ast.ast_get_data(s.ast_mod, node)
	if k == .Ty_Record || k == .Ty_Effect_Row {
		items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
		if len(items) > 0 && base.Node_Id(items[0]) != base.INVALID_NODE {
			tsym := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, base.Node_Id(items[0])).a))
			if tsym == sym {
				return (.Effect if k == .Ty_Effect_Row else .Record), true
			}
		}
		for i := 1; i < len(items); i += 1 {
			if dom, ok := node_classify_row_var(s, base.Node_Id(items[i]), sym, depth + 1); ok {
				return dom, true
			}
		}
		return .Record, false
	}
	if k == .Ty_Effect_Entry {
		return node_classify_row_var(s, base.Node_Id(d.a), sym, depth + 1)
	}
	if k == .Ty_Named {
		items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
		if len(items) >= 2 && ast.ast_get_kind(s.ast_mod, base.Node_Id(items[0])) == .Ident_Upper {
			hsym := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, base.Node_Id(items[0])).a))
			if hsym == s.prelude.s_fail_eff || hsym == s.prelude.s_error {
				for raw in items[1:] {
					if err_arg_mentions_ty_var(s, base.Node_Id(raw), sym, depth + 1) {
						return .Error, true
					}
				}
			}
		}
		for raw in items {
			if dom, ok := node_classify_row_var(s, base.Node_Id(raw), sym, depth + 1); ok {
				return dom, true
			}
		}
		return .Record, false
	}
	if k == .Ty_Tuple || k == .Ty_Fn {
		for raw in ast.ast_get_extra_slice(s.ast_mod, d.a, d.b) {
			if dom, ok := node_classify_row_var(s, base.Node_Id(raw), sym, depth + 1); ok {
				return dom, true
			}
		}
		return .Record, false
	}
	if k == .Ty_Record_Field {
		return node_classify_row_var(s, base.Node_Id(d.b), sym, depth + 1)
	}
	if k == .Field_Decl {
		pair := ast.ast_get_extra_slice(s.ast_mod, d.b, d.b + 2)
		return node_classify_row_var(s, base.Node_Id(pair[0]), sym, depth + 1)
	}
	return .Record, false
}

@(private = "file")
infer_fn_body :: proc(s: ^Sema, fn_id: Fn_Def_Id) {
	fd := &s.fn_defs.items[u32(fn_id)]
	if .Extern in fd.attrs {
		validate_extern_fn_decl(s, fn_id)
		return
	}
	d := ast.ast_get_data(s.ast_mod, fd.ast_node)
	ex := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	body := base.Node_Id(ex[4])
	fdesc := get_fn_desc(&s.tp, fd.fn_type)
	body_eff, _ := tp_new_row_var(&s.tp, .Effect, s.current_level)
	body_err, _ := tp_new_row_var(&s.tp, .Error, s.current_level)
	fd.body_eff_row = body_eff
	fd.body_err_row = body_err
	s.current_fn = fn_id
	s.current_ret_ty = fdesc.ret_type
	s.current_eff_row = body_eff
	s.current_err_row = body_err
	push_scope_frame(s, Scope_Frame{is_fn_boundary = true})
	for i := u32(0); i < u32(fd.params_len); i += 1 {
		lsym := s.fn_param_locals.items[fd.params_start + i]
		loc := s.locals.items[u32(lsym)]
		if loc.name != base.INVALID_STR && loc.name != s.prelude.s_wildcard {
			_, _ = buf_push(&s.scopes, s.comp_alloc, Scope_Entry{
				name = loc.name, local_sym = lsym, depth = s.scope_frames.count,
			})
		}
	}
	bty := infer_block(s, body, fdesc.ret_type)
	emit_unify_diag(s, unify_assignable(s, bty, fdesc.ret_type), ast.ast_get_span(s.ast_mod, body))
	mark_block_tail_escape(s, body)
	pop_scope_frame(s, true)
	if !fd.has_eff_annot && !fd.has_ret_annot {
		_ = unify_rows(&s.uc, fdesc.effect_row, body_eff)
		_ = unify_rows(&s.uc, fdesc.error_row, body_err)
	}
	s.current_fn = INVALID_FN_DEF
}

@(private = "file")
mark_block_tail_escape :: proc(s: ^Sema, block_node: base.Node_Id) {
	if block_node == base.INVALID_NODE {
		return
	}
	if ast.ast_get_kind(s.ast_mod, block_node) == .Block {
		d := ast.ast_get_data(s.ast_mod, block_node)
		stmts := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
		if len(stmts) > 0 {
			last := base.Node_Id(stmts[len(stmts) - 1])
			mark_esc_first_class(s, s.node_esc[u32(last)])
		}
		return
	}
	mark_esc_first_class(s, s.node_esc[u32(block_node)])
}

@(private = "file")
push_unique_abil_req :: proc(s: ^Sema, reqs: ^Dyn_Buf(Fn_Abil_Req), req: Fn_Abil_Req) {
	for prev in buf_slice(reqs) {
		if prev.gen_idx == req.gen_idx && prev.abil_def == req.abil_def {
			return
		}
	}
	_, _ = buf_push(reqs, s.scratch_alloc, req)
}

@(private = "file")
collect_abil_reqs_row :: proc(
	s: ^Sema,
	raw_row: base.Row_Id,
	reqs: ^Dyn_Buf(Fn_Abil_Req),
	depth: u32,
) {
	if raw_row == base.INVALID_ROW || depth >= MAX_TYPE_DEPTH {
		return
	}
	row := resolve_row_root(&s.tp, raw_row)
	rd := s.tp.row_descs.items[u32(row)]
	switch rd.kind {
	case .Closed, .Open:
		for e in get_row_entries(&s.tp, row) {
			collect_abil_reqs_type(s, e.payload, reqs, depth + 1)
		}
		if rd.kind == .Open {
			collect_abil_reqs_row(s, rd.tail, reqs, depth + 1)
		}
	case .Var, .Link, .Gen, .Rigid:
	}
}

@(private = "file")
collect_abil_reqs_type :: proc(
	s: ^Sema,
	raw_ty: base.Type_Id,
	reqs: ^Dyn_Buf(Fn_Abil_Req),
	depth: u32,
) {
	if raw_ty == base.INVALID_TYPE || depth >= MAX_TYPE_DEPTH {
		return
	}
	ty := resolve_type_root(&s.tp, raw_ty)
	idx := u32(ty)
	switch s.tp.kinds.items[idx] {
	case .Gen:
		gen_idx := s.tp.a.items[idx]
		cur := s.tp.b.items[idx]
		for cur != 0 {
			node := s.tp.var_abils.items[cur]
			ab := node.abil_def
			if ab != INVALID_ABIL_DEF && !s.abil_defs.items[u32(ab)].is_builtin {
				push_unique_abil_req(s, reqs, Fn_Abil_Req{gen_idx = gen_idx, abil_def = ab})
			}
			cur = node.next
		}
	case .Option, .List, .Vector, .Ref, .Fiber, .Channel, .Fail_Set:
		collect_abil_reqs_type(s, base.Type_Id(s.tp.a.items[idx]), reqs, depth + 1)
	case .Map:
		collect_abil_reqs_type(s, base.Type_Id(s.tp.a.items[idx]), reqs, depth + 1)
		collect_abil_reqs_type(s, base.Type_Id(s.tp.b.items[idx]), reqs, depth + 1)
	case .Tuple:
		for e in get_tuple_elems(&s.tp, ty) {
			collect_abil_reqs_type(s, e, reqs, depth + 1)
		}
	case .Record, .Error_Union:
		collect_abil_reqs_row(s, base.Row_Id(s.tp.a.items[idx]), reqs, depth + 1)
	case .Handler:
		for arg in get_handler_args(&s.tp, ty) {
			collect_abil_reqs_type(s, arg, reqs, depth + 1)
		}
	case .Variant, .Distinct, .Opaque_Extern, .App:
		for arg in get_nominal_args(&s.tp, ty) {
			collect_abil_reqs_type(s, arg, reqs, depth + 1)
		}
	case .Fn:
		fdesc := get_fn_desc(&s.tp, ty)
		for p in get_fn_params(&s.tp, fdesc) {
			collect_abil_reqs_type(s, p, reqs, depth + 1)
		}
		collect_abil_reqs_type(s, fdesc.ret_type, reqs, depth + 1)
		collect_abil_reqs_row(s, fdesc.effect_row, reqs, depth + 1)
		collect_abil_reqs_row(s, fdesc.error_row, reqs, depth + 1)
	case .Invalid, .Prim_Unit, .Prim_Never, .Prim_Bool, .Prim_Int, .Prim_Float, .Prim_String,
		.Prim_Bytes, .Int_Lit_Poly, .Var, .Link, .Rigid, .Range, .Semaphore:
	}
}

@(private = "file")
collect_fn_abil_reqs :: proc(s: ^Sema, fn_id: Fn_Def_Id) {
	fd := &s.fn_defs.items[u32(fn_id)]
	if fd.gen_ty_count == 0 || fd.fn_type == base.INVALID_TYPE {
		return
	}
	reqs: Dyn_Buf(Fn_Abil_Req)
	buf_init(&reqs, 16)
	defer buf_destroy(&reqs, s.scratch_alloc)
	collect_abil_reqs_type(s, fd.fn_type, &reqs, 0)
	if reqs.count == 0 {
		return
	}
	sl := buf_slice(&reqs)
	for i := 1; i < len(sl); i += 1 {
		key := sl[i]
		j := i - 1
		for j >= 0 && (sl[j].gen_idx > key.gen_idx ||
			(sl[j].gen_idx == key.gen_idx && u32(sl[j].abil_def) > u32(key.abil_def))) {
			sl[j + 1] = sl[j]
			j -= 1
		}
		sl[j + 1] = key
	}
	start, ok := buf_push_slice(&s.fn_abil_reqs, s.comp_alloc, sl)
	if ok {
		fd.abil_params_start = start
		fd.abil_params_len = u16(len(sl))
	}
}

@(private = "file")
check_fn_sccs :: proc(s: ^Sema) {
	if s.scc_starts.count < 2 {
		return
	}
	for scc_i := u32(0); scc_i + 1 < s.scc_starts.count; scc_i += 1 {
		scc_mark := base.scratch_mark_save(s.scratch_alloc)
		tp_binds: Dyn_Buf(Ty_Param_Binding)
		buf_init(&tp_binds, 32)
		if s.counters != nil {
			s.counters.scc_passes += 1
		}
		start := s.scc_starts.items[scc_i]
		end := s.scc_starts.items[scc_i + 1]
		s.current_level = 1
		for k := start; k < end; k += 1 {
			fn_id := s.scc_order.items[k]
			a := s.fn_defs.items[u32(fn_id)].attrs
			if !(.Extern in a) && !(.Macro in a) {
				setup_fn_sig(s, fn_id, &tp_binds)
			}
		}
		buf_destroy(&tp_binds, s.scratch_alloc)
		for k := start; k < end; k += 1 {
			fn_id := s.scc_order.items[k]
			a := s.fn_defs.items[u32(fn_id)].attrs
			if !(.Extern in a) && !(.Macro in a) {
				infer_fn_body(s, fn_id)
			}
		}
		for k := start; k < end; k += 1 {
			fn_id := s.scc_order.items[k]
			fd := &s.fn_defs.items[u32(fn_id)]
			if .Extern in fd.attrs || .Macro in fd.attrs {
				continue
			}
			close_unreferenced_fn_row_tails(s, fn_id)
			ty_cnt, row_cnt := generalize_type(&s.uc, fd.fn_type, 1)
			fd.gen_ty_count = ty_cnt
			fd.gen_row_count = row_cnt
			collect_fn_abil_reqs(s, fn_id)
		}
		s.current_level = 0
		for k := start; k < end; k += 1 {
			verify_fn_attributes(s, s.scc_order.items[k])
		}
		base.scratch_mark_restore(scc_mark)
	}
}

@(private = "file")
verify_fn_attributes :: proc(s: ^Sema, fn_id: Fn_Def_Id) {
	fd := s.fn_defs.items[u32(fn_id)]
	if .Extern in fd.attrs || .Macro in fd.attrs || fd.ast_node == base.INVALID_NODE {
		return
	}
	need_tail := fd.has_recursive_call || (.Tail in fd.attrs)
	need_inl := .Inline_Blocks in fd.attrs
	if !need_tail && !need_inl {
		return
	}
	d := ast.ast_get_data(s.ast_mod, fd.ast_node)
	ex := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	body := base.Node_Id(ex[4])
	if need_tail {
		check_tail_calls_walk(s, fn_id, fd.scc_id, .Tail in fd.attrs, body, true, 0)
	}
	if need_inl {
		check_inline_blocks_walk(s, body, 0)
	}
}

@(private = "file")
check_tail_call_node :: proc(
	s: ^Sema,
	fn_id: Fn_Def_Id,
	scc_id: u32,
	require_tail: bool,
	node: base.Node_Id,
	in_tail: bool,
	depth: u32,
) {
	d := ast.ast_get_data(s.ast_mod, node)
	res := s.node_res[u32(node)]
	if res.kind == .Fn {
		callee := Fn_Def_Id(res.id)
		if callee == fn_id || s.fn_defs.items[u32(callee)].scc_id == scc_id {
			if in_tail {
				s.node_res[u32(node)].flags |= NODE_FLAG_TAIL_CALL
			} else if require_tail {
				emit_sema_error(
					s, .E0059_Tail_Call_Proof_Failed, ast.ast_get_span(s.ast_mod, node),
					"recursive call is not in proper tail position",
				)
			}
		}
	}
	for raw in ast.ast_get_extra_slice(s.ast_mod, d.a, d.b) {
		check_tail_calls_walk(s, fn_id, scc_id, require_tail, base.Node_Id(raw), false, depth + 1)
	}
}

@(private = "file")
check_tail_match_node :: proc(
	s: ^Sema,
	fn_id: Fn_Def_Id,
	scc_id: u32,
	require_tail: bool,
	node: base.Node_Id,
	in_tail: bool,
	depth: u32,
) {
	d := ast.ast_get_data(s.ast_mod, node)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	if len(items) == 0 {
		return
	}
	check_tail_calls_walk(s, fn_id, scc_id, require_tail, base.Node_Id(items[0]), false, depth + 1)
	for raw in items[1:] {
		ad := ast.ast_get_data(s.ast_mod, base.Node_Id(raw))
		ap := ast.ast_get_extra_slice(s.ast_mod, ad.b, ad.b + 2)
		check_tail_calls_walk(s, fn_id, scc_id, require_tail, base.Node_Id(ap[0]), false, depth + 1)
		check_tail_calls_walk(s, fn_id, scc_id, require_tail, base.Node_Id(ap[1]), in_tail, depth + 1)
	}
}

@(private = "file")
check_tail_calls_walk :: proc(
	s: ^Sema,
	fn_id: Fn_Def_Id,
	scc_id: u32,
	require_tail: bool,
	node: base.Node_Id,
	in_tail: bool,
	depth: u32,
) {
	if node == base.INVALID_NODE || depth >= base.MAX_NESTING_DEPTH {
		return
	}
	k := ast.ast_get_kind(s.ast_mod, node)
	d := ast.ast_get_data(s.ast_mod, node)
	switch k {
	case .Block:
		stmts := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
		has_defer := false
		for raw in stmts {
			if ast.ast_get_kind(s.ast_mod, base.Node_Id(raw)) == .Defer_Stmt {
				has_defer = true
			}
		}
		for raw, idx in stmts {
			tail_here := in_tail && idx == len(stmts) - 1 && !has_defer
			check_tail_calls_walk(
				s, fn_id, scc_id, require_tail, base.Node_Id(raw), tail_here, depth + 1,
			)
		}
	case .If_Expr:
		pair := ast.ast_get_extra_slice(s.ast_mod, d.b, d.b + 2)
		check_tail_calls_walk(s, fn_id, scc_id, require_tail, base.Node_Id(d.a), false, depth + 1)
		check_tail_calls_walk(s, fn_id, scc_id, require_tail, base.Node_Id(pair[0]), in_tail, depth + 1)
		check_tail_calls_walk(s, fn_id, scc_id, require_tail, base.Node_Id(pair[1]), in_tail, depth + 1)
	case .Match_Expr:
		check_tail_match_node(s, fn_id, scc_id, require_tail, node, in_tail, depth)
	case .Return_Stmt:
		check_tail_calls_walk(s, fn_id, scc_id, require_tail, base.Node_Id(d.a), true, depth + 1)
	case .Paren_Expr:
		check_tail_calls_walk(s, fn_id, scc_id, require_tail, base.Node_Id(d.a), in_tail, depth + 1)
	case .Call:
		check_tail_call_node(s, fn_id, scc_id, require_tail, node, in_tail, depth)
	case .Binary_Op:
		pair := ast.ast_get_extra_slice(s.ast_mod, d.b, d.b + 2)
		check_tail_calls_walk(s, fn_id, scc_id, require_tail, base.Node_Id(pair[0]), false, depth + 1)
		check_tail_calls_walk(s, fn_id, scc_id, require_tail, base.Node_Id(pair[1]), false, depth + 1)
	case .Unary_Op:
		check_tail_calls_walk(s, fn_id, scc_id, require_tail, base.Node_Id(d.a), false, depth + 1)
	case .Assign, .Bind_Pattern:
		check_tail_calls_walk(s, fn_id, scc_id, require_tail, base.Node_Id(d.b), false, depth + 1)
	case .Invalid, .Error, .Module, .Import_Decl, .Attr, .Macro_Invoke, .Fn_Decl, .Type_Decl,
		.Effect_Decl, .Handler_Decl, .Binding_Decl, .Field_Decl, .Ctor_Decl, .Fn_Sig, .Type_Alias,
		.Type_Distinct, .Type_Ability, .Type_Record, .Type_Struct, .Type_Variant, .Type_Opaque,
		.Lit_Int,
		.Lit_Float, .Lit_Bool, .Lit_String, .Lit_Unit, .String_Interp, .Format_Part, .Ident_Lower,
		.Ident_Upper, .Wildcard, .Field_Accessor, .Field_Access, .Index_Access, .Named_Arg,
		.Record_Lit, .Record_Field, .Record_Spread, .Tuple_Lit, .List_Lit, .Map_Lit, .Map_Entry,
		.Range_Expr, .Match_Arm, .For_Expr, .While_Expr, .Loop_Expr, .Break_Stmt, .Continue_Stmt,
		.Defer_Stmt, .Use_Bind, .Use_Expr, .Use_Handle, .Lambda, .Do_Block, .Handle_Expr,
		.Handler_Clause, .Value_Clause, .Path_Expr, .Typed_Expr, .Pat_Wildcard, .Pat_Ident,
		.Pat_Lit_Int, .Pat_Lit_Float, .Pat_Lit_Bool, .Pat_Lit_String, .Pat_Unit, .Pat_Ctor,
		.Pat_Record, .Pat_Record_Field, .Pat_Tuple, .Pat_List, .Pat_List_Rest, .Pat_Or, .Ty_Named,
		.Ty_Var, .Ty_Fn, .Ty_Tuple, .Ty_Unit, .Ty_Record, .Ty_Record_Field, .Ty_Effect_Row,
		.Ty_Effect_Entry, .Ty_Fail_Set, .Ty_Error_Union, .Ty_Constraint, .Param, .Type_Param:
	}
}

@(private = "file")
check_inline_blocks_walk :: proc(s: ^Sema, root: base.Node_Id, depth: u32) {
	if root == base.INVALID_NODE || depth >= base.MAX_NESTING_DEPTH {
		return
	}
	stack, ok := alloc_zero_slice(s.scratch_alloc, base.Node_Id, base.MAX_NESTING_DEPTH * 4)
	if !ok {
		return
	}
	defer free_typed_slice(s.scratch_alloc, stack)
	sp: u32 = 1
	stack[0] = root
	for sp > 0 {
		sp -= 1
		cur := stack[sp]
		if cur == base.INVALID_NODE {
			continue
		}
		if ast.ast_get_kind(s.ast_mod, cur) == .Call {
			res := s.node_res[u32(cur)]
			if res.kind == .Prelude_Method {
				pm := Prelude_Method_Kind(res.id)
				is_comb := pm == .List_Map || pm == .List_Filter || pm == .List_Fold ||
					pm == .List_Each
				if is_comb && (res.flags & NODE_FLAG_INLINED_BLOCK) == 0 {
					emit_sema_error(
						s, .E0060_Inline_Blocks_Proof_Failed, ast.ast_get_span(s.ast_mod, cur),
						"combinator callback cannot be proved inlineable",
					)
				}
			}
		}
		push_ast_children_for_scan(s.ast_mod, cur, stack, &sp)
	}
}

@(private = "file")
propagate_field_escape_upstream :: proc(
	s: ^Sema,
	owner: Esc_Node_Id,
	fsym: base.Str_Id,
	queue: []Esc_Node_Id,
	q_tail: ^u32,
	up_q: []Esc_Node_Id,
	up_vis: []u32,
	vis_gen: u32,
) {
	up_head: u32 = 0
	up_tail: u32 = 0
	up_q[0] = owner
	up_tail = 1
	up_vis[u32(owner)] = vis_gen
	for up_head < up_tail {
		cur := up_q[up_head]
		up_head += 1
		edge := s.esc_rev_head.items[u32(cur)]
		for edge != NO_EDGE {
			e := s.esc_rev_edges.items[edge]
			src := e.src
			edge = e.next
			if s.esc_field_owner.items[u32(src)] == cur {
				continue
			}
			if up_vis[u32(src)] == vis_gen {
				continue
			}
			up_vis[u32(src)] = vis_gen
			up_q[up_tail] = src
			up_tail += 1
			src_fe := find_field_esc(s, src, fsym)
			if src_fe != INVALID_ESC_NODE && s.esc_modes.items[u32(src_fe)] == .Second_Class {
				s.esc_modes.items[u32(src_fe)] = .First_Class
				queue[q_tail^] = src_fe
				q_tail^ += 1
			}
		}
	}
}

@(private = "file")
summarize_fn_param_escapes :: proc(s: ^Sema) {
	for i := u32(1); i < s.fn_defs.count; i += 1 {
		fd := &s.fn_defs.items[i]
		if fd.is_imported || .Extern in fd.attrs || .Macro in fd.attrs {
			continue
		}
		mask: u64 = 0
		f_start := s.fn_param_f_escs.count
		for pi := u32(0); pi < u32(fd.params_len); pi += 1 {
			if fd.params_start + pi >= s.fn_param_locals.count {
				break
			}
			ploc := s.fn_param_locals.items[fd.params_start + pi]
			pesc := s.locals.items[u32(ploc)].esc_node
			if pesc == INVALID_ESC_NODE || u32(pesc) >= s.esc_modes.count {
				continue
			}
			if s.esc_modes.items[u32(pesc)] == .First_Class {
				if pi < 64 {
					mask |= (u64(1) << pi)
				}
				continue
			}
			fi := s.esc_field_head.items[u32(pesc)]
			for fi != NO_EDGE {
				fn_n := s.esc_field_nodes.items[fi]
				if s.esc_modes.items[u32(fn_n.field_esc)] == .First_Class {
					_, _ = buf_push(&s.fn_param_f_escs, s.comp_alloc, Param_Field_Esc{
						param_idx = u16(pi), field_sym = fn_n.field_sym,
					})
				}
				fi = fn_n.next
			}
		}
		fd.param_esc_mask = mask
		fd.param_field_esc_start = f_start
		fd.param_field_esc_len = u16(s.fn_param_f_escs.count - f_start)
	}
}

@(private = "file")
solve_escape_modes :: proc(s: ^Sema) {
	n := s.esc_modes.count
	if n <= 1 {
		return
	}
	queue, ok := alloc_zero_slice(s.scratch_alloc, Esc_Node_Id, n)
	up_q, ok2 := alloc_zero_slice(s.scratch_alloc, Esc_Node_Id, n)
	up_vis, ok3 := alloc_zero_slice(s.scratch_alloc, u32, n)
	if !(ok && ok2 && ok3) {
		free_typed_slice(s.scratch_alloc, queue)
		free_typed_slice(s.scratch_alloc, up_q)
		free_typed_slice(s.scratch_alloc, up_vis)
		return
	}
	defer {
		free_typed_slice(s.scratch_alloc, queue)
		free_typed_slice(s.scratch_alloc, up_q)
		free_typed_slice(s.scratch_alloc, up_vis)
	}
	q_head: u32 = 0
	q_tail: u32 = 0
	for i := u32(1); i < n; i += 1 {
		if s.esc_modes.items[i] == .First_Class {
			queue[q_tail] = Esc_Node_Id(i)
			q_tail += 1
		}
	}
	vis_gen: u32 = 0
	for q_head < q_tail {
		v := queue[q_head]
		q_head += 1
		edge := s.esc_rev_head.items[u32(v)]
		for edge != NO_EDGE {
			e := s.esc_rev_edges.items[edge]
			if s.esc_modes.items[u32(e.src)] == .Second_Class {
				s.esc_modes.items[u32(e.src)] = .First_Class
				queue[q_tail] = e.src
				q_tail += 1
			}
			edge = e.next
		}
		owner := s.esc_field_owner.items[u32(v)]
		if owner != INVALID_ESC_NODE {
			vis_gen += 1
			propagate_field_escape_upstream(
				s, owner, s.esc_field_sym.items[u32(v)], queue, &q_tail, up_q, up_vis, vis_gen,
			)
		}
	}
	summarize_fn_param_escapes(s)
	for ow in buf_slice(&s.outer_writes) {
		if ow.esc_node != INVALID_ESC_NODE && s.esc_modes.items[u32(ow.esc_node)] == .First_Class {
			emit_sema_error(
				s, .E0048_Closure_Assigns_Outer_Local, ow.span,
				"escaping closure cannot assign to outer local variable; use Ref",
			)
		}
	}
}

check_module :: proc(s: ^Sema, compute_hashes := true) -> bool {
	assert(s != nil)
	if s.counters != nil {
		s.counters.modules_checked += 1
	}
	res_mark := base.scratch_mark_save(s.scratch_alloc)
	resolve_module_decls(s)
	base.scratch_mark_restore(res_mark)
	setup_all_handler_sigs(s)
	precheck_extern_fns(s)
	check_default_field_exprs(s)
	check_top_level_bindings(s)
	check_fn_sccs(s)
	check_deferred_top_level_bindings(s)
	check_all_handler_bodies(s)
	for expr in buf_slice(&s.top_exprs) {
		_ = infer_stmt(s, expr, base.INVALID_TYPE)
	}
	default_int_lit_vars(&s.uc, 0)
	check_all_ability_tasks(s)
	solve_escape_modes(s)
	register_exported_handler_ctor_fns(s)
	finalize_effects_and_escapes(s)
	validate_js_export_decls(s)
	aff_mark := base.scratch_mark_save(s.scratch_alloc)
	check_affine_and_defer(s)
	base.scratch_mark_restore(aff_mark)
	register_exported_default_fns(s)
	if compute_hashes {
		compute_module_hashes(s)
	}
	return !s.error_occurred && (s.diags == nil || !base.has_errors(s.diags))
}
