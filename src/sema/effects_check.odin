package sema

import "exp:ast"
import "exp:base"
import "exp:core_ir"

@(private = "file")
row_var_in_fn_params :: proc(s: ^Sema, fdesc: Fn_Type_Desc, target: base.Row_Id) -> bool {
	if target == base.INVALID_ROW {
		return false
	}
	rt := resolve_row_root(&s.tp, target)
	for p in get_fn_params(&s.tp, fdesc) {
		if row_var_in_type(s, p, rt, 0) {
			return true
		}
	}
	return false
}

close_unreferenced_fn_row_tails :: proc(s: ^Sema, fn_id: Fn_Def_Id) {
	ctor_set_solve_all(&s.tp)
	fd := s.fn_defs.items[u32(fn_id)]
	if fd.fn_type == base.INVALID_TYPE || fd.is_imported {
		return
	}
	rfn := resolve_type_root(&s.tp, fd.fn_type)
	if rfn == base.INVALID_TYPE || s.tp.kinds.items[u32(rfn)] != .Fn {
		return
	}
	fdesc := get_fn_desc(&s.tp, rfn)
	eff_tail := row_find_var_tail(&s.tp, fdesc.effect_row)
	if eff_tail != base.INVALID_ROW && !row_var_in_fn_params(s, fdesc, eff_tail) {
		_ = unify_rows(&s.uc, eff_tail, ROW_EMPTY_EFF)
	}
	err_tail := row_find_var_tail(&s.tp, fdesc.error_row)
	if err_tail != base.INVALID_ROW && !row_var_in_fn_params(s, fdesc, err_tail) {
		_ = unify_rows(&s.uc, err_tail, ROW_EMPTY_ERR)
	}
}

@(private = "file")
check_scoped_capability_escapes :: proc(s: ^Sema) {
	for c in buf_slice(&s.captures) {
		loc := s.locals.items[u32(c.local_sym)]
		clos_esc := s.node_esc[u32(c.closure_node)]
		is_fc := clos_esc != INVALID_ESC_NODE && s.esc_modes.items[u32(clos_esc)] == .First_Class
		if is_fc && loc.is_scoped_cap {
			emit_sema_error(
				s, .E0047_Escaped_Scoped_Capability, ast.ast_get_span(s.ast_mod, c.closure_node),
				"scoped control capability cannot escape its handling scope",
			)
		}
		if loc.is_escape_exit && (s.node_res[u32(c.closure_node)].flags & NODE_FLAG_INLINED_BLOCK) == 0 {
			for i := u32(0); i < s.escape_sites.count; i += 1 {
				if s.escape_sites.items[i].exit_local == c.local_sym {
					s.escape_sites.items[i].captured_in_closure = true
				}
			}
		}
	}
	for u in buf_slice(&s.closure_eff_uses) {
		if u.region_id == Region_Id(0) {
			continue
		}
		clos_esc := s.node_esc[u32(u.closure_node)]
		if clos_esc != INVALID_ESC_NODE && s.esc_modes.items[u32(clos_esc)] == .First_Class {
			emit_sema_error(
				s, .E0047_Escaped_Scoped_Capability, u.span,
				"scoped control capability cannot escape its handling scope",
			)
		}
	}
}

@(private = "file")
row_tail_subsumed :: proc(s: ^Sema, body_tail: base.Row_Id, decl_tail: base.Row_Id) -> bool {
	if body_tail == base.INVALID_ROW {
		return true
	}
	bt := resolve_row_root(&s.tp, body_tail)
	bk := s.tp.row_descs.items[u32(bt)].kind
	if bk != .Gen && bk != .Rigid {
		return true
	}
	if decl_tail == base.INVALID_ROW {
		return false
	}
	dt := resolve_row_root(&s.tp, decl_tail)
	if bt == dt {
		return true
	}
	bd := s.tp.row_descs.items[u32(bt)]
	dd := s.tp.row_descs.items[u32(dt)]
	return bd.kind == dd.kind && bd.entries_start == dd.entries_start
}

@(private = "file")
check_eff_row_subsumed :: proc(
	s: ^Sema,
	body_eff: base.Row_Id,
	decl_eff: base.Row_Id,
	span: base.Byte_Span,
) {
	be, de: Dyn_Buf(Row_Entry)
	buf_init(&be, u32(MAX_ROW_LEN))
	buf_init(&de, u32(MAX_ROW_LEN))
	defer {
		buf_destroy(&be, s.scratch_alloc)
		buf_destroy(&de, s.scratch_alloc)
	}
	body_tail, _, _ := flatten_row(&s.uc, body_eff, &be)
	decl_tail, _, _ := flatten_row(&s.uc, decl_eff, &de)
	for b in buf_slice(&be) {
		found := false
		for d in buf_slice(&de) {
			if d.label_sym == b.label_sym {
				found = true
				if unify_lin(&s.tp, b.lin, d.lin) != .Ok {
					emit_sema_error(
						s, .E0049_Multi_Shot_Affine_Violation, span,
						"effect linearity conflicts with declared signature",
					)
				}
				break
			}
		}
		if !found {
			emit_sema_error(
				s, .E0046_Unhandled_Effect, span,
				"unhandled effect escapes function boundary",
			)
			return
		}
	}
	if !row_tail_subsumed(s, body_tail, decl_tail) {
		emit_sema_error(
			s, .E0046_Unhandled_Effect, span,
			"unhandled polymorphic effect row escapes function boundary",
		)
	}
}

@(private = "file")
check_err_row_subsumed :: proc(
	s: ^Sema,
	body_err: base.Row_Id,
	decl_err: base.Row_Id,
	span: base.Byte_Span,
) {
	be, de: Dyn_Buf(Row_Entry)
	buf_init(&be, u32(MAX_ROW_LEN))
	buf_init(&de, u32(MAX_ROW_LEN))
	defer {
		buf_destroy(&be, s.scratch_alloc)
		buf_destroy(&de, s.scratch_alloc)
	}
	body_tail, _, _ := flatten_row(&s.uc, body_err, &be)
	decl_tail, _, _ := flatten_row(&s.uc, decl_err, &de)
	for b in buf_slice(&be) {
		bpt := resolve_type_root(&s.tp, b.payload)
		if bpt == base.INVALID_TYPE || s.tp.kinds.items[u32(bpt)] != .Fail_Set {
			continue
		}
		bcs := resolve_ctor_set_root(&s.tp, Ctor_Set_Id(s.tp.b.items[u32(bpt)]))
		need := s.tp.ctor_sets.items[u32(bcs)].lower
		if need == 0 {
			continue
		}
		allow: u64 = 0
		for d in buf_slice(&de) {
			if d.label_sym == b.label_sym {
				dpt := resolve_type_root(&s.tp, d.payload)
				if dpt != base.INVALID_TYPE && s.tp.kinds.items[u32(dpt)] == .Fail_Set {
					dcs := resolve_ctor_set_root(&s.tp, Ctor_Set_Id(s.tp.b.items[u32(dpt)]))
					allow |= s.tp.ctor_sets.items[u32(dcs)].upper
				}
			}
		}
		if (need & ~allow) != 0 {
			emit_sema_error(
				s, .E0046_Unhandled_Effect, span,
				"unhandled Fail error escapes function boundary",
			)
			return
		}
	}
	if !row_tail_subsumed(s, body_tail, decl_tail) {
		emit_sema_error(
			s, .E0046_Unhandled_Effect, span,
			"unhandled polymorphic Fail error row escapes function boundary",
		)
	}
}

@(private = "file")
make_async_only_eff_row :: proc(s: ^Sema) -> base.Row_Id {
	hty, _ := tp_new_handler(&s.tp, s.eff_async_id)
	ent := [1]Row_Entry{make_row_entry(s.interner, s.prelude.s_async_eff, hty, 0, LIN_ONE)}
	r, _ := tp_new_row(&s.tp, .Effect, ent[:], base.INVALID_ROW)
	return r
}

@(private = "file")
check_all_fn_effect_subsumption :: proc(s: ^Sema) {
	ctor_set_solve_all(&s.tp)
	async_only := make_async_only_eff_row(s)
	for i := u32(1); i < s.fn_defs.count; i += 1 {
		fd := s.fn_defs.items[i]
		if fd.is_imported || .Extern in fd.attrs || .Macro in fd.attrs ||
			fd.ast_node == base.INVALID_NODE {
			continue
		}
		is_main := get_sym_text(s, fd.name) == "main"
		if !fd.has_eff_annot && !fd.has_ret_annot && !is_main {
			continue
		}
		decl_eff := async_only if (is_main && !fd.has_eff_annot) else ROW_EMPTY_EFF
		decl_err := ROW_EMPTY_ERR
		if !is_main || fd.has_eff_annot {
			rfn := resolve_type_root(&s.tp, fd.fn_type)
			if rfn != base.INVALID_TYPE && s.tp.kinds.items[u32(rfn)] == .Fn {
				fdesc := get_fn_desc(&s.tp, rfn)
				decl_eff = fdesc.effect_row
				decl_err = fdesc.error_row
			}
		}
		check_eff_row_subsumed(s, fd.body_eff_row, decl_eff, fd.span)
		check_err_row_subsumed(s, fd.body_err_row, decl_err, fd.span)
	}
	for chk in buf_slice(&s.root_spawn_checks) {
		check_err_row_subsumed(s, chk.err_row, ROW_EMPTY_ERR, chk.span)
	}
	for t in buf_slice(&s.tests) {
		check_eff_row_subsumed(s, t.body_eff_row, async_only, t.span)
		check_err_row_subsumed(s, t.body_err_row, ROW_EMPTY_ERR, t.span)
	}
}

@(private = "file")
collect_module_control_effects :: proc(
	s: ^Sema,
	eff_ctrl: []bool,
	eff_multi: []bool,
) {
	for i := u32(1); i < s.hdl_defs.count; i += 1 {
		hd := s.hdl_defs.items[i]
		if hd.target_eff == INVALID_EFF_DEF || int(hd.target_eff) >= len(eff_ctrl) {
			continue
		}
		if hd.shape == .One_Shot_Control || hd.shape == .Multi_Shot_Control {
			eff_ctrl[u32(hd.target_eff)] = true
		}
		if hd.shape == .Multi_Shot_Control {
			eff_multi[u32(hd.target_eff)] = true
		}
	}
	for b in buf_slice(&s.handle_binds) {
		if b.eff_def == INVALID_EFF_DEF || int(b.eff_def) >= len(eff_ctrl) {
			continue
		}
		if b.shape == .One_Shot_Control || b.shape == .Multi_Shot_Control {
			eff_ctrl[u32(b.eff_def)] = true
		}
		if b.shape == .Multi_Shot_Control {
			eff_multi[u32(b.eff_def)] = true
		}
	}
}

is_cap_passing_eff :: proc(s: ^Sema, eid: Eff_Def_Id) -> bool {
	return eid != INVALID_EFF_DEF && eid != s.eff_fail_id && eid != s.eff_async_id &&
		eid != s.eff_spawn_id && eid != s.eff_escape_id
}

eff_def_from_row_entry :: proc(s: ^Sema, e: Row_Entry) -> (Eff_Def_Id, bool) {
	if e.payload != base.INVALID_TYPE {
		pt := resolve_type_root(&s.tp, e.payload)
		if pt != base.INVALID_TYPE && s.tp.kinds.items[u32(pt)] == .Handler {
			eid := Eff_Def_Id(s.tp.a.items[u32(pt)])
			if eid != INVALID_EFF_DEF && u32(eid) < s.eff_defs.count {
				return eid, true
			}
		}
	}
	return find_eff_def(s, e.label_sym)
}

compare_eff_defs_canonical :: proc(s: ^Sema, a: Eff_Def_Id, b: Eff_Def_Id) -> int {
	if a == b {
		return 0
	}
	ea := s.eff_defs.items[u32(a)]
	eb := s.eff_defs.items[u32(b)]
	ma := get_sym_text(s, ea.origin_mod_name)
	mb := get_sym_text(s, eb.origin_mod_name)
	if ma != mb {
		return -1 if ma < mb else 1
	}
	na := get_sym_text(s, ea.name)
	nb := get_sym_text(s, eb.name)
	if na != nb {
		return -1 if na < nb else 1
	}
	if u32(ea.origin_module) != u32(eb.origin_module) {
		return -1 if u32(ea.origin_module) < u32(eb.origin_module) else 1
	}
	return -1 if u32(a) < u32(b) else 1
}

sort_eff_def_ids_canonical :: proc(s: ^Sema, sl: []Eff_Def_Id) {
	for i := 1; i < len(sl); i += 1 {
		key := sl[i]
		j := i - 1
		for j >= 0 && compare_eff_defs_canonical(s, sl[j], key) > 0 {
			sl[j + 1] = sl[j]
			j -= 1
		}
		sl[j + 1] = key
	}
}

collect_sorted_row_cap_effs :: proc(
	s: ^Sema,
	eff_row: base.Row_Id,
	out: ^Dyn_Buf(Eff_Def_Id),
) {
	buf_clear(out)
	if eff_row == base.INVALID_ROW {
		return
	}
	es: Dyn_Buf(Row_Entry)
	buf_init(&es, u32(MAX_ROW_LEN))
	defer buf_destroy(&es, s.scratch_alloc)
	_, _, err := flatten_row(&s.uc, eff_row, &es)
	if err != .Ok {
		return
	}
	for e in buf_slice(&es) {
		eid, ok := eff_def_from_row_entry(s, e)
		if !ok || !is_cap_passing_eff(s, eid) {
			continue
		}
		dup := false
		for prev in buf_slice(out) {
			if prev == eid {
				dup = true
				break
			}
		}
		if !dup {
			_, _ = buf_push(out, s.scratch_alloc, eid)
		}
	}
	sort_eff_def_ids_canonical(s, buf_slice(out))
}

@(private = "file")
sort_and_store_fn_eff_caps :: proc(s: ^Sema, fd: ^Fn_Def, caps: ^Dyn_Buf(Fn_Eff_Cap)) {
	sl := buf_slice(caps)
	for i := 1; i < len(sl); i += 1 {
		key := sl[i]
		j := i - 1
		for j >= 0 && compare_eff_defs_canonical(s, sl[j].eff_def, key.eff_def) > 0 {
			sl[j + 1] = sl[j]
			j -= 1
		}
		sl[j + 1] = key
	}
	if len(sl) > 0 {
		start, ok := buf_push_slice(&s.fn_eff_caps, s.comp_alloc, sl)
		if ok {
			fd.eff_caps_start = start
			fd.eff_caps_len = u16(len(sl))
		}
	}
}

row_has_effect_sym :: proc(s: ^Sema, eff_row: base.Row_Id, sym: base.Str_Id) -> bool {
	if eff_row == base.INVALID_ROW {
		return false
	}
	es: Dyn_Buf(Row_Entry)
	buf_init(&es, u32(MAX_ROW_LEN))
	defer buf_destroy(&es, s.scratch_alloc)
	_, _, err := flatten_row(&s.uc, eff_row, &es)
	if err != .Ok {
		return false
	}
	for e in buf_slice(&es) {
		if e.label_sym == sym {
			return true
		}
	}
	return false
}

row_has_fail_flag :: proc(s: ^Sema, err_row: base.Row_Id) -> bool {
	es: Dyn_Buf(Row_Entry)
	buf_init(&es, u32(MAX_ROW_LEN))
	defer buf_destroy(&es, s.scratch_alloc)
	err_tail, _, _ := flatten_row(&s.uc, err_row, &es)
	for e in buf_slice(&es) {
		pt := resolve_type_root(&s.tp, e.payload)
		if pt != base.INVALID_TYPE && s.tp.kinds.items[u32(pt)] == .Fail_Set {
			cs := resolve_ctor_set_root(&s.tp, Ctor_Set_Id(s.tp.b.items[u32(pt)]))
			if s.tp.ctor_sets.items[u32(cs)].lower != 0 || s.tp.ctor_sets.items[u32(cs)].upper != 0 {
				return true
			}
		}
	}
	if err_tail != base.INVALID_ROW {
		tk := s.tp.row_descs.items[u32(err_tail)].kind
		if tk == .Gen || tk == .Rigid {
			return true
		}
	}
	return false
}

@(private = "file")
compute_single_fn_caps_and_abi :: proc(
	s: ^Sema,
	fn_id: Fn_Def_Id,
	eff_ctrl: []bool,
	eff_multi: []bool,
) {
	fd := &s.fn_defs.items[u32(fn_id)]
	rfn := resolve_type_root(&s.tp, fd.fn_type)
	if rfn == base.INVALID_TYPE || s.tp.kinds.items[u32(rfn)] != .Fn {
		return
	}
	fdesc := get_fn_desc(&s.tp, rfn)
	caps: Dyn_Buf(Fn_Eff_Cap)
	buf_init(&caps, 16)
	defer buf_destroy(&caps, s.scratch_alloc)
	es: Dyn_Buf(Row_Entry)
	buf_init(&es, u32(MAX_ROW_LEN))
	defer buf_destroy(&es, s.scratch_alloc)
	_, _, _ = flatten_row(&s.uc, fdesc.effect_row, &es)
	flags: core_ir.Effect_Flags = {}
	for e in buf_slice(&es) {
		eid, ok := eff_def_from_row_entry(s, e)
		if !ok || eid == s.eff_fail_id || eid == s.eff_spawn_id || eid == s.eff_escape_id {
			continue
		}
		if eid == s.eff_async_id {
			flags += {.Async}
			continue
		}
		if !fd.is_synth_hdl_ctor && int(eid) < len(eff_multi) && eff_multi[u32(eid)] {
			flags += {.Multi_Shot}
		} else if !fd.is_synth_hdl_ctor && int(eid) < len(eff_ctrl) && eff_ctrl[u32(eid)] {
			flags += {.One_Shot}
		} else {
			flags += {.Service}
		}
		dup := false
		for prev in buf_slice(&caps) {
			if prev.eff_def == eid {
				dup = true
				break
			}
		}
		if !dup {
			_, _ = buf_push(&caps, s.scratch_alloc, Fn_Eff_Cap{eff_def = eid})
		}
	}
	sort_and_store_fn_eff_caps(s, fd, &caps)
	if !fd.is_imported && get_sym_text(s, fd.name) == "main" && !fd.has_eff_annot &&
	   row_has_effect_sym(s, fd.body_eff_row, s.prelude.s_async_eff) {
		flags += {.Async}
	}
	if row_has_fail_flag(s, fdesc.error_row) {
		flags += {.Fail}
	}
	fd.effect_flags = flags
	fd.is_cps = .One_Shot in flags || .Multi_Shot in flags
	fd.abi_mode = core_ir.compute_abi_mode(flags)
}

@(private = "file")
compute_fn_eff_caps_and_abi :: proc(s: ^Sema) {
	n_eff := max(u32(1), s.eff_defs.count)
	eff_ctrl, ok0 := alloc_zero_slice(s.scratch_alloc, bool, n_eff)
	eff_multi, ok1 := alloc_zero_slice(s.scratch_alloc, bool, n_eff)
	defer {
		free_typed_slice(s.scratch_alloc, eff_ctrl)
		free_typed_slice(s.scratch_alloc, eff_multi)
	}
	if !ok0 || !ok1 {
		return
	}
	collect_module_control_effects(s, eff_ctrl, eff_multi)
	for i := u32(1); i < s.fn_defs.count; i += 1 {
		compute_single_fn_caps_and_abi(s, Fn_Def_Id(i), eff_ctrl, eff_multi)
	}
}

finalize_effects_and_escapes :: proc(s: ^Sema) {
	check_scoped_capability_escapes(s)
	check_all_fn_effect_subsumption(s)
	compute_fn_eff_caps_and_abi(s)
}
