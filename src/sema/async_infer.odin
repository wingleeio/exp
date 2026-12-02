package sema

import "exp:ast"
import "exp:base"

add_async_effect :: proc(s: ^Sema, span: base.Byte_Span) {
	hty, _ := tp_new_handler(&s.tp, s.eff_async_id)
	row_add_effect_entry(s, s.current_eff_row, s.prelude.s_async_eff, hty, LIN_ONE, span)
}

@(private = "file")
get_thunk_tail_esc :: proc(s: ^Sema, thunk: base.Node_Id) -> Esc_Node_Id {
	k := ast.ast_get_kind(s.ast_mod, thunk)
	if k != .Do_Block && k != .Lambda {
		return INVALID_ESC_NODE
	}
	d := ast.ast_get_data(s.ast_mod, thunk)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	if len(items) == 0 {
		return INVALID_ESC_NODE
	}
	body := base.Node_Id(items[0])
	if ast.ast_get_kind(s.ast_mod, body) == .Block {
		bd := ast.ast_get_data(s.ast_mod, body)
		stmts := ast.ast_get_extra_slice(s.ast_mod, bd.a, bd.b)
		if len(stmts) > 0 {
			return s.node_esc[u32(base.Node_Id(stmts[len(stmts) - 1]))]
		}
		return INVALID_ESC_NODE
	}
	return s.node_esc[u32(body)]
}

@(private = "file")
infer_open_thunk :: proc(
	s: ^Sema,
	thunk_node: base.Node_Id,
	exp_ret: base.Type_Id,
	span: base.Byte_Span,
) -> (base.Type_Id, base.Row_Id, base.Row_Id) {
	ret_ty := exp_ret
	if ret_ty == base.INVALID_TYPE {
		ret_ty, _ = tp_new_var(&s.tp, s.current_level)
	}
	eff_r, _ := tp_new_row_var(&s.tp, .Effect, s.current_level)
	err_r, _ := tp_new_row_var(&s.tp, .Error, s.current_level)
	want, _ := tp_new_fn(&s.tp, nil, ret_ty, eff_r, err_r)
	got := infer_expr(s, thunk_node, want)
	emit_unify_diag(s, unify_types(&s.uc, got, want), span)
	return resolve_type_root(&s.tp, ret_ty), eff_r, err_r
}

@(private = "file")
infer_async_scope :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	args: []u32,
	expected: base.Type_Id,
	span: base.Byte_Span,
) -> base.Type_Id {
	add_async_effect(s, span)
	if len(args) != 1 {
		emit_sema_error(s, .E0040_Arity_Mismatch, span, "Async.scope expects 1 block argument")
		v, _ := tp_new_var(&s.tp, s.current_level)
		return v
	}
	reg := next_sema_region(s)
	sc_err, _ := tp_new_row_var(&s.tp, .Error, s.current_level)
	push_scope_frame(s, Scope_Frame{
		is_async_scope     = true,
		async_scope_region = reg,
		async_scope_err    = sc_err,
	})
	thunk := base.Node_Id(args[0])
	ret_ty, th_eff, th_err := infer_open_thunk(s, thunk, expected, span)
	s.node_esc[u32(call_node)] = get_thunk_tail_esc(s, thunk)
	pop_scope_frame(s, true)
	merge_eff_row_into(s, s.current_eff_row, th_eff, span)
	merge_err_row_into(s, s.current_err_row, th_err, span)
	merge_err_row_into(s, s.current_err_row, sc_err, span)
	record_row_eff_uses_in_closures(s, th_eff, span)
	return ret_ty
}

@(private = "file")
infer_async_spawn :: proc(
	s: ^Sema,
	args: []u32,
	expected: base.Type_Id,
	span: base.Byte_Span,
) -> base.Type_Id {
	add_async_effect(s, span)
	exp_ret := base.INVALID_TYPE
	if expected != base.INVALID_TYPE {
		re := resolve_type_root(&s.tp, expected)
		if re != base.INVALID_TYPE && s.tp.kinds.items[u32(re)] == .Fiber {
			exp_ret = base.Type_Id(s.tp.a.items[u32(re)])
		}
	}
	if len(args) != 1 {
		emit_sema_error(s, .E0040_Arity_Mismatch, span, "Async.spawn expects 1 thunk argument")
		v, _ := tp_new_var(&s.tp, s.current_level)
		ft, _ := tp_new_fiber(&s.tp, v)
		return ft
	}
	ret_ty, ch_eff, ch_err := infer_open_thunk(s, base.Node_Id(args[0]), exp_ret, span)
	merge_eff_row_into(s, s.current_eff_row, ch_eff, span)
	record_row_eff_uses_in_closures(s, ch_eff, span)
	found_scope := false
	sc_reg := Region_Id(0)
	sc_err := base.INVALID_ROW
	for i := s.scope_frames.count; i > 0; i -= 1 {
		f := s.scope_frames.items[i - 1]
		if f.is_async_scope {
			found_scope = true
			sc_reg = f.async_scope_region
			sc_err = f.async_scope_err
			break
		}
		if f.is_fn_boundary {
			break
		}
	}
	if found_scope {
		for i := s.scope_frames.count; i > 0; i -= 1 {
			f := s.scope_frames.items[i - 1]
			if f.is_async_scope || f.is_fn_boundary {
				break
			}
			if (f.is_lambda || f.is_do_block) && f.closure_node != base.INVALID_NODE {
				push_unique_closure_eff_use(s, f.closure_node, s.eff_spawn_id, sc_reg, span)
			}
		}
		merge_err_row_into(s, sc_err, ch_err, span)
	} else {
		_, _ = buf_push(&s.root_spawn_checks, s.comp_alloc, Root_Spawn_Check{
			err_row = ch_err, span = span,
		})
	}
	ft, _ := tp_new_fiber(&s.tp, ret_ty)
	return ft
}

@(private = "file")
infer_async_all_record_lit :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	rec_node: base.Node_Id,
	span: base.Byte_Span,
) -> base.Type_Id {
	d := ast.ast_get_data(s.ast_mod, rec_node)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	in_entries, out_entries: Dyn_Buf(Row_Entry)
	buf_init(&in_entries, u32(MAX_ROW_LEN))
	buf_init(&out_entries, u32(MAX_ROW_LEN))
	defer {
		buf_destroy(&in_entries, s.scratch_alloc)
		buf_destroy(&out_entries, s.scratch_alloc)
	}
	for raw in items {
		it := base.Node_Id(raw)
		if ast.ast_get_kind(s.ast_mod, it) != .Record_Field {
			continue
		}
		fd := ast.ast_get_data(s.ast_mod, it)
		fname := map_ast_str(s, base.Str_Id(fd.a))
		val := base.Node_Id(fd.b)
		vsp := ast.ast_get_span(s.ast_mod, val)
		rty, teff, terr := infer_open_thunk(s, val, base.INVALID_TYPE, vsp)
		merge_eff_row_into(s, s.current_eff_row, teff, vsp)
		merge_err_row_into(s, s.current_err_row, terr, vsp)
		record_row_eff_uses_in_closures(s, teff, vsp)
		th_ty := resolve_type_root(&s.tp, s.node_types[u32(val)])
		_, _ = buf_push(&in_entries, s.scratch_alloc, make_row_entry(s.interner, fname, th_ty))
		_, _ = buf_push(&out_entries, s.scratch_alloc, make_row_entry(s.interner, fname, rty))
	}
	in_row, _ := tp_new_row(&s.tp, .Record, buf_slice(&in_entries), base.INVALID_ROW)
	in_rec, _ := tp_new_record(&s.tp, in_row)
	s.node_types[u32(rec_node)] = in_rec
	out_row, _ := tp_new_row(&s.tp, .Record, buf_slice(&out_entries), base.INVALID_ROW)
	out_rec, _ := tp_new_record(&s.tp, out_row)
	s.node_res[u32(call_node)].aux = 1
	_ = span
	return out_rec
}

@(private = "file")
infer_async_thunk_list_arg :: proc(
	s: ^Sema,
	list_node: base.Node_Id,
	exp_elem: base.Type_Id,
	span: base.Byte_Span,
) -> base.Type_Id {
	elem_ty := exp_elem
	if elem_ty == base.INVALID_TYPE {
		elem_ty, _ = tp_new_var(&s.tp, s.current_level)
	}
	if ast.ast_get_kind(s.ast_mod, list_node) == .List_Lit {
		d := ast.ast_get_data(s.ast_mod, list_node)
		items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
		sh_eff, _ := tp_new_row_var(&s.tp, .Effect, s.current_level)
		sh_err, _ := tp_new_row_var(&s.tp, .Error, s.current_level)
		for raw in items {
			en := base.Node_Id(raw)
			esp := ast.ast_get_span(s.ast_mod, en)
			rty, teff, terr := infer_open_thunk(s, en, elem_ty, esp)
			emit_unify_diag(s, unify_types(&s.uc, rty, elem_ty), esp)
			merge_eff_row_into(s, sh_eff, teff, esp)
			merge_err_row_into(s, sh_err, terr, esp)
			record_row_eff_uses_in_closures(s, teff, esp)
		}
		merge_eff_row_into(s, s.current_eff_row, sh_eff, span)
		merge_err_row_into(s, s.current_err_row, sh_err, span)
		th_ty, _ := tp_new_fn(&s.tp, nil, resolve_type_root(&s.tp, elem_ty), sh_eff, sh_err)
		lty, _ := tp_new_list(&s.tp, th_ty)
		s.node_types[u32(list_node)] = lty
		return resolve_type_root(&s.tp, elem_ty)
	}
	teff, _ := tp_new_row_var(&s.tp, .Effect, s.current_level)
	terr, _ := tp_new_row_var(&s.tp, .Error, s.current_level)
	th_ty, _ := tp_new_fn(&s.tp, nil, elem_ty, teff, terr)
	lty, _ := tp_new_list(&s.tp, th_ty)
	got := infer_expr(s, list_node, lty)
	emit_unify_diag(s, unify_types(&s.uc, got, lty), span)
	merge_eff_row_into(s, s.current_eff_row, teff, span)
	merge_err_row_into(s, s.current_err_row, terr, span)
	record_row_eff_uses_in_closures(s, teff, span)
	return resolve_type_root(&s.tp, elem_ty)
}

@(private = "file")
infer_async_all_var_record :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	rec_ty: base.Type_Id,
	span: base.Byte_Span,
) -> base.Type_Id {
	row_id := resolve_row_root(&s.tp, base.Row_Id(s.tp.a.items[u32(rec_ty)]))
	in_es, out_es: Dyn_Buf(Row_Entry)
	buf_init(&in_es, u32(MAX_ROW_LEN))
	buf_init(&out_es, u32(MAX_ROW_LEN))
	defer {
		buf_destroy(&in_es, s.scratch_alloc)
		buf_destroy(&out_es, s.scratch_alloc)
	}
	_, _, _ = flatten_row(&s.uc, row_id, &in_es)
	for e in buf_slice(&in_es) {
		rty, _ := tp_new_var(&s.tp, s.current_level)
		teff, _ := tp_new_row_var(&s.tp, .Effect, s.current_level)
		terr, _ := tp_new_row_var(&s.tp, .Error, s.current_level)
		want, _ := tp_new_fn(&s.tp, nil, rty, teff, terr)
		emit_unify_diag(s, unify_types(&s.uc, e.payload, want), span)
		merge_eff_row_into(s, s.current_eff_row, teff, span)
		merge_err_row_into(s, s.current_err_row, terr, span)
		record_row_eff_uses_in_closures(s, teff, span)
		_, _ = buf_push(&out_es, s.scratch_alloc, make_row_entry(s.interner, e.label_sym, rty))
	}
	out_row, _ := tp_new_row(&s.tp, .Record, buf_slice(&out_es), base.INVALID_ROW)
	out_rec, _ := tp_new_record(&s.tp, out_row)
	s.node_res[u32(call_node)].aux = 1
	return out_rec
}

@(private = "file")
infer_async_all :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	args: []u32,
	expected: base.Type_Id,
	span: base.Byte_Span,
) -> base.Type_Id {
	add_async_effect(s, span)
	if len(args) != 1 {
		emit_sema_error(s, .E0040_Arity_Mismatch, span, "Async.all expects 1 argument")
		v, _ := tp_new_var(&s.tp, s.current_level)
		return v
	}
	arg0 := base.Node_Id(args[0])
	if ast.ast_get_kind(s.ast_mod, arg0) == .Record_Lit {
		return infer_async_all_record_lit(s, call_node, arg0, span)
	}
	if ast.ast_get_kind(s.ast_mod, arg0) == .List_Lit {
		exp_elem := base.INVALID_TYPE
		if expected != base.INVALID_TYPE {
			re := resolve_type_root(&s.tp, expected)
			if re != base.INVALID_TYPE && s.tp.kinds.items[u32(re)] == .List {
				exp_elem = base.Type_Id(s.tp.a.items[u32(re)])
			}
		}
		elem := infer_async_thunk_list_arg(s, arg0, exp_elem, span)
		res, _ := tp_new_list(&s.tp, elem)
		return res
	}
	got := resolve_type_root(&s.tp, infer_expr(s, arg0, base.INVALID_TYPE))
	if got != base.INVALID_TYPE && s.tp.kinds.items[u32(got)] == .Record {
		return infer_async_all_var_record(s, call_node, got, span)
	}
	elem, _ := tp_new_var(&s.tp, s.current_level)
	teff, _ := tp_new_row_var(&s.tp, .Effect, s.current_level)
	terr, _ := tp_new_row_var(&s.tp, .Error, s.current_level)
	th_ty, _ := tp_new_fn(&s.tp, nil, elem, teff, terr)
	want, _ := tp_new_list(&s.tp, th_ty)
	emit_unify_diag(s, unify_types(&s.uc, got, want), span)
	merge_eff_row_into(s, s.current_eff_row, teff, span)
	merge_err_row_into(s, s.current_err_row, terr, span)
	record_row_eff_uses_in_closures(s, teff, span)
	res, _ := tp_new_list(&s.tp, resolve_type_root(&s.tp, elem))
	return res
}

@(private = "file")
infer_async_retry :: proc(
	s: ^Sema,
	args: []u32,
	expected: base.Type_Id,
	span: base.Byte_Span,
) -> base.Type_Id {
	add_async_effect(s, span)
	if len(args) < 2 || len(args) > 3 {
		emit_sema_error(s, .E0040_Arity_Mismatch, span, "Async.retry expects attempts and block")
		v, _ := tp_new_var(&s.tp, s.current_level)
		return v
	}
	for i := 0; i < len(args) - 1; i += 1 {
		an := base.Node_Id(args[i])
		vn := an
		if ast.ast_get_kind(s.ast_mod, an) == .Named_Arg {
			vn = base.Node_Id(ast.ast_get_data(s.ast_mod, an).b)
		}
		aty := infer_expr(s, vn, TY_INT)
		emit_unify_diag(s, unify_types(&s.uc, aty, TY_INT), ast.ast_get_span(s.ast_mod, vn))
	}
	thunk := base.Node_Id(args[len(args) - 1])
	ret_ty, teff, terr := infer_open_thunk(s, thunk, expected, span)
	merge_eff_row_into(s, s.current_eff_row, teff, span)
	merge_err_row_into(s, s.current_err_row, terr, span)
	record_row_eff_uses_in_closures(s, teff, span)
	return ret_ty
}

@(private = "file")
infer_async_parallel :: proc(
	s: ^Sema,
	args: []u32,
	expected: base.Type_Id,
	span: base.Byte_Span,
) -> base.Type_Id {
	add_async_effect(s, span)
	if len(args) != 3 {
		emit_sema_error(
			s, .E0040_Arity_Mismatch, span, "Async.parallel expects (items, limit:, block)",
		)
		v, _ := tp_new_var(&s.tp, s.current_level)
		return v
	}
	in_elem, _ := tp_new_var(&s.tp, s.current_level)
	in_list, _ := tp_new_list(&s.tp, in_elem)
	got_list := infer_expr(s, base.Node_Id(args[0]), in_list)
	lst_sp := ast.ast_get_span(s.ast_mod, base.Node_Id(args[0]))
	emit_unify_diag(s, unify_types(&s.uc, got_list, in_list), lst_sp)
	lim_node := base.Node_Id(args[1])
	if ast.ast_get_kind(s.ast_mod, lim_node) == .Named_Arg {
		lim_node = base.Node_Id(ast.ast_get_data(s.ast_mod, lim_node).b)
	}
	lim_ty := infer_expr(s, lim_node, TY_INT)
	emit_unify_diag(s, unify_types(&s.uc, lim_ty, TY_INT), ast.ast_get_span(s.ast_mod, lim_node))
	out_elem, _ := tp_new_var(&s.tp, s.current_level)
	if expected != base.INVALID_TYPE {
		re := resolve_type_root(&s.tp, expected)
		if re != base.INVALID_TYPE && s.tp.kinds.items[u32(re)] == .List {
			out_elem = base.Type_Id(s.tp.a.items[u32(re)])
		}
	}
	teff, _ := tp_new_row_var(&s.tp, .Effect, s.current_level)
	terr, _ := tp_new_row_var(&s.tp, .Error, s.current_level)
	ps := [1]base.Type_Id{resolve_type_root(&s.tp, in_elem)}
	want_cb, _ := tp_new_fn(&s.tp, ps[:], out_elem, teff, terr)
	cb_node := base.Node_Id(args[2])
	got_cb := infer_expr(s, cb_node, want_cb)
	emit_unify_diag(s, unify_types(&s.uc, got_cb, want_cb), ast.ast_get_span(s.ast_mod, cb_node))
	merge_eff_row_into(s, s.current_eff_row, teff, span)
	merge_err_row_into(s, s.current_err_row, terr, span)
	record_row_eff_uses_in_closures(s, teff, span)
	res, _ := tp_new_list(&s.tp, resolve_type_root(&s.tp, out_elem))
	return res
}

@(private = "file")
infer_async_timeout :: proc(
	s: ^Sema,
	args: []u32,
	expected: base.Type_Id,
	span: base.Byte_Span,
) -> base.Type_Id {
	add_async_effect(s, span)
	if len(args) != 2 {
		emit_sema_error(s, .E0040_Arity_Mismatch, span, "Async.timeout expects 2 arguments")
		v, _ := tp_new_var(&s.tp, s.current_level)
		opt, _ := tp_new_option(&s.tp, v)
		return opt
	}
	d_node := base.Node_Id(args[0])
	dty := infer_expr(s, d_node, TY_INT)
	emit_unify_diag(s, unify_types(&s.uc, dty, TY_INT), ast.ast_get_span(s.ast_mod, d_node))
	exp_in := base.INVALID_TYPE
	if expected != base.INVALID_TYPE {
		re := resolve_type_root(&s.tp, expected)
		if re != base.INVALID_TYPE && s.tp.kinds.items[u32(re)] == .Option {
			exp_in = base.Type_Id(s.tp.a.items[u32(re)])
		}
	}
	rty, teff, terr := infer_open_thunk(s, base.Node_Id(args[1]), exp_in, span)
	merge_eff_row_into(s, s.current_eff_row, teff, span)
	merge_err_row_into(s, s.current_err_row, terr, span)
	record_row_eff_uses_in_closures(s, teff, span)
	opt, _ := tp_new_option(&s.tp, rty)
	return opt
}

@(private = "file")
infer_async_on_cancel :: proc(s: ^Sema, args: []u32, span: base.Byte_Span) -> base.Type_Id {
	add_async_effect(s, span)
	cb_want, _ := tp_new_fn(&s.tp, nil, TY_UNIT, ROW_EMPTY_EFF, ROW_EMPTY_ERR)
	if len(args) != 1 {
		emit_sema_error(s, .E0040_Arity_Mismatch, span, "Async.onCancel expects 1 callback")
		return cb_want
	}
	cb_n := base.Node_Id(args[0])
	got := infer_expr(s, cb_n, cb_want)
	emit_unify_diag(s, unify_types(&s.uc, got, cb_want), ast.ast_get_span(s.ast_mod, cb_n))
	mark_esc_first_class(s, s.node_esc[u32(cb_n)])
	return cb_want
}

infer_async_static_call :: proc(
	s: ^Sema,
	call_node: base.Node_Id,
	kind: Prelude_Static_Kind,
	args: []u32,
	expected: base.Type_Id,
	span: base.Byte_Span,
) -> base.Type_Id {
	switch kind {
	case .Async_Scope:
		return infer_async_scope(s, call_node, args, expected, span)
	case .Async_Spawn:
		return infer_async_spawn(s, args, expected, span)
	case .Async_All:
		return infer_async_all(s, call_node, args, expected, span)
	case .Async_Race:
		add_async_effect(s, span)
		if len(args) != 1 {
			emit_sema_error(s, .E0040_Arity_Mismatch, span, "Async.race expects 1 list argument")
			v, _ := tp_new_var(&s.tp, s.current_level)
			return v
		}
		return infer_async_thunk_list_arg(s, base.Node_Id(args[0]), expected, span)
	case .Async_Timeout:
		return infer_async_timeout(s, args, expected, span)
	case .Async_Retry:
		return infer_async_retry(s, args, expected, span)
	case .Async_Parallel:
		return infer_async_parallel(s, args, expected, span)
	case .Async_Sleep:
		add_async_effect(s, span)
		if len(args) != 1 {
			emit_sema_error(s, .E0040_Arity_Mismatch, span, "Async.sleep expects 1 argument")
		} else {
			dty := infer_expr(s, base.Node_Id(args[0]), TY_INT)
			emit_unify_diag(s, unify_types(&s.uc, dty, TY_INT), span)
		}
		return TY_UNIT
	case .Async_Now:
		add_async_effect(s, span)
		if len(args) != 0 {
			emit_sema_error(s, .E0040_Arity_Mismatch, span, "Async.now expects 0 arguments")
		}
		return TY_INT
	case .Async_Yield:
		add_async_effect(s, span)
		if len(args) != 0 {
			emit_sema_error(s, .E0040_Arity_Mismatch, span, "Async.yield expects 0 arguments")
		}
		return TY_UNIT
	case .Async_Signal:
		add_async_effect(s, span)
		if len(args) != 0 {
			emit_sema_error(s, .E0040_Arity_Mismatch, span, "Async.signal expects 0 arguments")
		}
		return s.ty_abort_signal
	case .Async_On_Cancel:
		return infer_async_on_cancel(s, args, span)
	case .None, .Float_Pi, .Ref_New, .Vector_New, .Vector_From_List, .Bytes_New, .Map_From_List,
		.String_From_Bytes, .Row_Map, .Row_Fold, .Channel_New, .Channel_Bounded, .Semaphore_New:
		unreachable()
	}
	unreachable()
}
