package sema

import "exp:ast"
import "exp:base"
import "exp:core_ir"

@(private = "file")
unwrap_named_arg_node :: proc(s: ^Sema, node: base.Node_Id) -> base.Node_Id {
	if ast.ast_get_kind(s.ast_mod, node) == .Named_Arg {
		return base.Node_Id(ast.ast_get_data(s.ast_mod, node).b)
	}
	return node
}

@(private = "file")
lower_async_wrap_callable :: proc(
	lc: ^Lower_Ctx,
	fn_expr: base.Core_Id,
	fn_sema_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	rft := resolve_type_root(&s.tp, fn_sema_ty)
	if rft == base.INVALID_TYPE || s.tp.kinds.items[u32(rft)] != .Fn {
		return fn_expr
	}
	fdesc := get_fn_desc(&s.tp, rft)
	if row_has_effect_sym(s, fdesc.effect_row, s.prelude.s_async_eff) {
		return fn_expr
	}
	cfl, cabi := fn_type_call_effects(lc, rft)
	wfl := cfl + {.Async}
	wabi := core_ir.compute_abi_mode(wfl)
	ret_ty := lower_type(lc, fdesc.ret_type)
	fn_core_ty := lower_type(lc, rft)
	cfn, _ := core_ir.reserve_func(lc.b, make_synth_sym(lc, "__awrap_"), ret_ty, wfl, wabi, {}, sp)
	_, _ = buf_push(&lc.pending, lc.scratch, Pending_Closure{
		kind = .Async_Wrap_Call, core_fn = cfn, fn_type = rft, recv_type = fn_core_ty,
		aux_id = u32(cabi),
	})
	caps := [1]base.Core_Id{fn_expr}
	return emit_closure_new_node(lc, cfn, .Second_Class, caps[:], fn_core_ty, sp)
}

lower_pending_async_wrap_call :: proc(lc: ^Lower_Ctx, pc: Pending_Closure) {
	s := lc.s
	fdesc := get_fn_desc(&s.tp, pc.fn_type)
	ps := get_fn_params(&s.tp, fdesc)
	cargs: Dyn_Buf(base.Core_Id)
	buf_init(&cargs, u32(len(ps)))
	defer buf_destroy(&cargs, lc.scratch)
	for p in ps {
		pt := lower_type(lc, p)
		pl, _ := core_ir.add_func_param(lc.b, pc.core_fn, core_ir.Core_Local{
			name = make_synth_sym(lc, "__ap"), type_id = pt, ownership = .Lent,
		})
		g, _ := core_ir.emit_local_get(lc.b, pl, pt, {})
		_, _ = buf_push(&cargs, lc.scratch, g)
	}
	cloc, _ := core_ir.add_func_cap_param(lc.b, pc.core_fn, core_ir.Core_Local{
		name = make_synth_sym(lc, "__fn"), type_id = pc.recv_type, ownership = .Lent,
	})
	fg, _ := core_ir.emit_local_get(lc.b, cloc, pc.recv_type, {})
	cfl, cabi := fn_type_call_effects(lc, pc.fn_type)
	ret_ty := lower_type(lc, fdesc.ret_type)
	call, _ := core_ir.emit_call_indirect(lc.b, fg, buf_slice(&cargs), nil, ret_ty, {}, cfl, cabi, {})
	core_ir.set_func_body(lc.b, pc.core_fn, call)
}

lower_async_thunk_expr :: proc(lc: ^Lower_Ctx, node: base.Node_Id) -> base.Core_Id {
	s := lc.s
	k := ast.ast_get_kind(s.ast_mod, node)
	if k == .Lambda || k == .Do_Block {
		return lower_closure_expr_ex(lc, node, true)
	}
	expr := lower_expr(lc, node)
	sp := ast.ast_get_span(s.ast_mod, node)
	return lower_async_wrap_callable(lc, expr, s.node_types[u32(node)], sp)
}

@(private = "file")
lower_async_thunk_list :: proc(lc: ^Lower_Ctx, list_node: base.Node_Id) -> base.Core_Id {
	s := lc.s
	if ast.ast_get_kind(s.ast_mod, list_node) != .List_Lit {
		return lower_expr(lc, list_node)
	}
	d := ast.ast_get_data(s.ast_mod, list_node)
	sp := ast.ast_get_span(s.ast_mod, list_node)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	vals: Dyn_Buf(base.Core_Id)
	buf_init(&vals, u32(len(items)))
	defer buf_destroy(&vals, lc.scratch)
	for raw in items {
		_, _ = buf_push(&vals, lc.scratch, lower_async_thunk_expr(lc, base.Node_Id(raw)))
	}
	lty := lower_type(lc, s.node_types[u32(list_node)])
	id, _ := core_ir.emit_list_new(lc.b, buf_slice(&vals), lty, sp)
	return id
}

@(private = "file")
lower_async_thunk_record :: proc(lc: ^Lower_Ctx, rec_node: base.Node_Id) -> base.Core_Id {
	s := lc.s
	if ast.ast_get_kind(s.ast_mod, rec_node) != .Record_Lit {
		return lower_expr(lc, rec_node)
	}
	d := ast.ast_get_data(s.ast_mod, rec_node)
	sp := ast.ast_get_span(s.ast_mod, rec_node)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	sema_ty := resolve_type_root(&s.tp, s.node_types[u32(rec_node)])
	core_ty := lower_type(lc, sema_ty)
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
						val_id = lower_async_thunk_expr(lc, base.Node_Id(fd.b))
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

is_async_static_kind :: proc(kind: Prelude_Static_Kind) -> bool {
	switch kind {
	case .Channel_New, .Channel_Bounded, .Semaphore_New, .Async_Scope, .Async_Spawn,
		.Async_All, .Async_Race, .Async_Timeout, .Async_Retry, .Async_Parallel,
		.Async_Sleep, .Async_Now, .Async_Yield, .Async_Signal, .Async_On_Cancel:
		return true
	case .None, .Float_Pi, .Ref_New, .Vector_New, .Vector_From_List, .Bytes_New, .Map_From_List,
		.String_From_Bytes, .Row_Map, .Row_Fold:
		return false
	}
	unreachable()
}

is_async_method_kind :: proc(kind: Prelude_Method_Kind) -> bool {
	switch kind {
	case .Int_S, .Chan_Send, .Chan_Receive, .Chan_Close, .Sem_Hold, .Fiber_Join,
		.Fiber_Cancel, .Fiber_Status:
		return true
	case .None, .Int_Abs, .Int_To_Float, .Int_Ms, .Float_Abs, .Distinct_Value, .Opt_Unwrap,
		.Opt_Is_Some, .Opt_Is_None, .Opt_Unwrap_Or, .Ref_Get, .Ref_Set, .List_Len,
		.List_Is_Empty, .List_Get, .List_Set, .List_Push, .List_Pop, .List_Append,
		.List_Reverse, .List_Contains, .List_Index_Of, .List_Slice, .List_Map, .List_Filter,
		.List_Fold, .List_Each, .List_Any, .List_All, .List_Flat_Map, .List_Sort, .List_Zip,
		.List_Join, .Vec_Len, .Vec_Is_Empty, .Vec_Get, .Vec_Set, .Vec_Push, .Vec_Pop, .Vec_Slice,
		.Vec_To_List, .Map_Len, .Map_Is_Empty, .Map_Get, .Map_Set, .Map_Delete, .Map_Contains,
		.Map_Keys, .Map_Values, .Map_Entries, .Map_Merge, .Str_Len, .Str_Len_Bytes,
		.Str_Len_Chars, .Str_Is_Empty, .Str_Contains, .Str_Starts_With, .Str_Ends_With,
		.Str_Index_Of, .Str_Slice, .Str_Trim, .Str_To_Upper, .Str_To_Lower, .Str_Split,
		.Str_Replace, .Str_To_Int, .Str_To_Float, .Str_To_Bytes, .Bytes_Len, .Bytes_Get,
		.Bytes_Set, .Bytes_Slice, .Bytes_Concat, .Bytes_To_String, .Chan_Each:
		return false
	}
	unreachable()
}

@(private = "file")
lower_async_static_call_b :: proc(
	lc: ^Lower_Ctx,
	kind: Prelude_Static_Kind,
	args: []u32,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	switch kind {
	case .Async_Retry:
		att := lower_expr(lc, unwrap_named_arg_node(s, base.Node_Id(args[0])))
		if len(args) == 3 {
			del := lower_expr(lc, unwrap_named_arg_node(s, base.Node_Id(args[1])))
			th := lower_async_thunk_expr(lc, base.Node_Id(args[2]))
			a := [3]base.Core_Id{att, del, th}
			id, _ := core_ir.emit_async_prim(lc.b, .Retry, a[:], res_ty, .Async_Fail, sp)
			return id
		}
		th := lower_async_thunk_expr(lc, base.Node_Id(args[1]))
		a := [2]base.Core_Id{att, th}
		id, _ := core_ir.emit_async_prim(lc.b, .Retry, a[:], res_ty, .Async_Fail, sp)
		return id
	case .Async_Parallel:
		xs := lower_expr(lc, base.Node_Id(args[0]))
		lim := lower_expr(lc, unwrap_named_arg_node(s, base.Node_Id(args[1])))
		cb := lower_async_thunk_expr(lc, base.Node_Id(args[2]))
		a := [3]base.Core_Id{xs, lim, cb}
		id, _ := core_ir.emit_async_prim(lc.b, .Parallel, a[:], res_ty, .Async_Fail, sp)
		return id
	case .Async_Sleep:
		dur := lower_expr(lc, base.Node_Id(args[0]))
		a := [1]base.Core_Id{dur}
		id, _ := core_ir.emit_async_prim(lc.b, .Sleep, a[:], res_ty, .Async, sp)
		return id
	case .Async_Now:
		id, _ := core_ir.emit_async_prim(lc.b, .Now, nil, res_ty, .Async, sp)
		return id
	case .Async_Yield:
		id, _ := core_ir.emit_async_prim(lc.b, .Yield, nil, res_ty, .Async, sp)
		return id
	case .Async_Signal:
		id, _ := core_ir.emit_async_prim(lc.b, .Signal, nil, res_ty, .Async, sp)
		return id
	case .Async_On_Cancel:
		cb := lower_expr(lc, base.Node_Id(args[0]))
		a := [1]base.Core_Id{cb}
		id, _ := core_ir.emit_async_prim(lc.b, .On_Cancel, a[:], res_ty, .Async, sp)
		return id
	case .Channel_New:
		id, _ := core_ir.emit_async_prim(lc.b, .Chan_New, nil, res_ty, .Pure, sp)
		return id
	case .Channel_Bounded:
		cap_c := lower_expr(lc, base.Node_Id(args[0]))
		a := [1]base.Core_Id{cap_c}
		id, _ := core_ir.emit_async_prim(lc.b, .Chan_Bounded, a[:], res_ty, .Pure, sp)
		return id
	case .Semaphore_New:
		perm := lower_expr(lc, base.Node_Id(args[0]))
		a := [1]base.Core_Id{perm}
		id, _ := core_ir.emit_async_prim(lc.b, .Sem_New, a[:], res_ty, .Pure, sp)
		return id
	case .None, .Float_Pi, .Ref_New, .Vector_New, .Vector_From_List, .Bytes_New, .Map_From_List,
		.String_From_Bytes, .Row_Map, .Row_Fold, .Async_Scope, .Async_Spawn, .Async_All,
		.Async_Race, .Async_Timeout:
		unreachable()
	}
	unreachable()
}

lower_async_static_call :: proc(
	lc: ^Lower_Ctx,
	call_node: base.Node_Id,
	kind: Prelude_Static_Kind,
	args: []u32,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	s := lc.s
	switch kind {
	case .Async_Scope:
		th := lower_async_thunk_expr(lc, base.Node_Id(args[0]))
		a := [1]base.Core_Id{th}
		id, _ := core_ir.emit_async_prim(lc.b, .Scope, a[:], res_ty, .Async_Fail, sp)
		return id
	case .Async_Spawn:
		th := lower_async_thunk_expr(lc, base.Node_Id(args[0]))
		a := [1]base.Core_Id{th}
		id, _ := core_ir.emit_async_prim(lc.b, .Spawn, a[:], res_ty, .Async, sp)
		return id
	case .Async_All:
		if s.node_res[u32(call_node)].aux == 1 {
			rec := lower_async_thunk_record(lc, base.Node_Id(args[0]))
			a := [1]base.Core_Id{rec}
			id, _ := core_ir.emit_async_prim(lc.b, .All_Record, a[:], res_ty, .Async_Fail, sp)
			return id
		}
		lst := lower_async_thunk_list(lc, base.Node_Id(args[0]))
		a := [1]base.Core_Id{lst}
		id, _ := core_ir.emit_async_prim(lc.b, .All_List, a[:], res_ty, .Async_Fail, sp)
		return id
	case .Async_Race:
		lst := lower_async_thunk_list(lc, base.Node_Id(args[0]))
		a := [1]base.Core_Id{lst}
		id, _ := core_ir.emit_async_prim(lc.b, .Race, a[:], res_ty, .Async_Fail, sp)
		return id
	case .Async_Timeout:
		dur := lower_expr(lc, base.Node_Id(args[0]))
		th := lower_async_thunk_expr(lc, base.Node_Id(args[1]))
		a := [2]base.Core_Id{dur, th}
		id, _ := core_ir.emit_async_prim(lc.b, .Timeout, a[:], res_ty, .Async_Fail, sp)
		return id
	case .Async_Retry, .Async_Parallel, .Async_Sleep, .Async_Now, .Async_Yield,
		.Async_Signal, .Async_On_Cancel, .Channel_New, .Channel_Bounded, .Semaphore_New:
		return lower_async_static_call_b(lc, kind, args, res_ty, sp)
	case .None, .Float_Pi, .Ref_New, .Vector_New, .Vector_From_List, .Bytes_New, .Map_From_List,
		.String_From_Bytes, .Row_Map, .Row_Fold:
		unreachable()
	}
	unreachable()
}

lower_async_method_call :: proc(
	lc: ^Lower_Ctx,
	kind: Prelude_Method_Kind,
	recv: base.Core_Id,
	args: []u32,
	res_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> base.Core_Id {
	switch kind {
	case .Int_S:
		k1000, _ := core_ir.emit_const_int(lc.b, lc.cty_int, 1000, sp)
		id, _ := core_ir.emit_binary(lc.b, .Mul_Int, recv, k1000, lc.cty_int, sp)
		return id
	case .Chan_Send:
		val := lower_expr(lc, base.Node_Id(args[0]))
		a := [2]base.Core_Id{recv, val}
		id, _ := core_ir.emit_async_prim(lc.b, .Chan_Send, a[:], res_ty, .Async, sp)
		return id
	case .Chan_Receive:
		a := [1]base.Core_Id{recv}
		id, _ := core_ir.emit_async_prim(lc.b, .Chan_Recv, a[:], res_ty, .Async, sp)
		return id
	case .Chan_Close:
		a := [1]base.Core_Id{recv}
		id, _ := core_ir.emit_async_prim(lc.b, .Chan_Close, a[:], res_ty, .Pure, sp)
		return id
	case .Sem_Hold:
		th := lower_async_thunk_expr(lc, base.Node_Id(args[0]))
		a := [2]base.Core_Id{recv, th}
		id, _ := core_ir.emit_async_prim(lc.b, .Sem_Hold, a[:], res_ty, .Async_Fail, sp)
		return id
	case .Fiber_Join:
		a := [1]base.Core_Id{recv}
		id, _ := core_ir.emit_async_prim(lc.b, .Join, a[:], res_ty, .Async, sp)
		return id
	case .Fiber_Cancel:
		a := [1]base.Core_Id{recv}
		id, _ := core_ir.emit_async_prim(lc.b, .Cancel, a[:], res_ty, .Async, sp)
		return id
	case .Fiber_Status:
		a := [1]base.Core_Id{recv}
		id, _ := core_ir.emit_async_prim(lc.b, .Status, a[:], res_ty, .Pure, sp)
		return id
	case .None, .Int_Abs, .Int_To_Float, .Int_Ms, .Float_Abs, .Distinct_Value, .Opt_Unwrap,
		.Opt_Is_Some, .Opt_Is_None, .Opt_Unwrap_Or, .Ref_Get, .Ref_Set, .List_Len,
		.List_Is_Empty, .List_Get, .List_Set, .List_Push, .List_Pop, .List_Append,
		.List_Reverse, .List_Contains, .List_Index_Of, .List_Slice, .List_Map, .List_Filter,
		.List_Fold, .List_Each, .List_Any, .List_All, .List_Flat_Map, .List_Sort, .List_Zip,
		.List_Join, .Vec_Len, .Vec_Is_Empty, .Vec_Get, .Vec_Set, .Vec_Push, .Vec_Pop, .Vec_Slice,
		.Vec_To_List, .Map_Len, .Map_Is_Empty, .Map_Get, .Map_Set, .Map_Delete, .Map_Contains,
		.Map_Keys, .Map_Values, .Map_Entries, .Map_Merge, .Str_Len, .Str_Len_Bytes,
		.Str_Len_Chars, .Str_Is_Empty, .Str_Contains, .Str_Starts_With, .Str_Ends_With,
		.Str_Index_Of, .Str_Slice, .Str_Trim, .Str_To_Upper, .Str_To_Lower, .Str_Split,
		.Str_Replace, .Str_To_Int, .Str_To_Float, .Str_To_Bytes, .Bytes_Len, .Bytes_Get,
		.Bytes_Set, .Bytes_Slice, .Bytes_Concat, .Bytes_To_String, .Chan_Each:
		unreachable()
	}
	unreachable()
}

row_has_poly_tail :: proc(s: ^Sema, raw_row: base.Row_Id) -> bool {
	if raw_row == base.INVALID_ROW {
		return false
	}
	entries: Dyn_Buf(Row_Entry)
	buf_init(&entries, u32(MAX_ROW_LEN))
	defer buf_destroy(&entries, s.scratch_alloc)
	tail, _, err := flatten_row(&s.uc, raw_row, &entries)
	if err != .Ok || tail == base.INVALID_ROW {
		return false
	}
	tk := s.tp.row_descs.items[u32(tail)].kind
	return tk == .Gen || tk == .Var || tk == .Rigid
}

@(private = "file")
find_call_inst_eff :: proc(lc: ^Lower_Ctx, call_node: base.Node_Id) -> (Call_Inst_Eff, bool) {
	if lc.s.call_inst_effs.count == 0 {
		return {}, false
	}
	if len(lc.call_inst_eff_idx.entries) > 0 {
		if val, ok := sym_index_find(&lc.call_inst_eff_idx, base.Str_Id(call_node)); ok && val > 0 {
			return lc.s.call_inst_effs.items[val - 1], true
		}
		return {}, false
	}
	for site in buf_slice(&lc.s.call_inst_effs) {
		if site.call_node == call_node {
			return site, true
		}
	}
	return {}, false
}

@(private = "file")
get_or_enqueue_async_spec_fn :: proc(
	lc: ^Lower_Ctx,
	fn_id: Fn_Def_Id,
	eff: core_ir.Effect_Flags,
	abi: core_ir.Abi_Mode,
) -> base.Func_Id {
	is_fail := .Fail in eff
	tbl := lc.spec_async_fail_fn if is_fail else lc.spec_async_fn
	if tbl[u32(fn_id)] != base.INVALID_FUNC {
		return tbl[u32(fn_id)]
	}
	s := lc.s
	fd := s.fn_defs.items[u32(fn_id)]
	rfn := resolve_type_root(&s.tp, fd.fn_type)
	ret_ty := lc.cty_unit
	if rfn != base.INVALID_TYPE && s.tp.kinds.items[u32(rfn)] == .Fn {
		ret_ty = lower_type(lc, get_fn_desc(&s.tp, rfn).ret_type)
	}
	name := make_synth_sym(lc, "__async_")
	cfn, _ := core_ir.reserve_func(lc.b, name, ret_ty, eff, abi, {}, fd.span)
	tbl[u32(fn_id)] = cfn
	_, _ = buf_push(&lc.pending, lc.scratch, Pending_Closure{
		kind = .Async_Spec_Fn, core_fn = cfn, aux_id = u32(fn_id),
	})
	return cfn
}

emit_call_sema_fn_at :: proc(
	lc: ^Lower_Ctx,
	call_node: base.Node_Id,
	fn_id: Fn_Def_Id,
	args: []base.Core_Id,
	res_ty: base.Type_Id,
	flags: core_ir.Core_Flags,
	sp: base.Byte_Span,
	caps: []base.Core_Id = nil,
) -> base.Core_Id {
	s := lc.s
	fd := s.fn_defs.items[u32(fn_id)]
	if fd.is_imported || (.Extern in fd.attrs) || (.Macro in fd.attrs) {
		ext_id := lc.fn_def_to_ext[u32(fn_id)]
		call_args := args
		if fd.is_imported && !(.Extern in fd.attrs) && len(caps) > 0 {
			comb: Dyn_Buf(base.Core_Id)
			buf_init(&comb, u32(len(args) + len(caps)))
			defer buf_destroy(&comb, lc.scratch)
			for a in args {
				_, _ = buf_push(&comb, lc.scratch, a)
			}
			for c in caps {
				_, _ = buf_push(&comb, lc.scratch, c)
			}
			id, _ := core_ir.emit_call_extern(
				lc.b, ext_id, buf_slice(&comb), res_ty, fd.effect_flags, fd.abi_mode, sp,
			)
			return id
		}
		id, _ := core_ir.emit_call_extern(
			lc.b, ext_id, call_args, res_ty, fd.effect_flags, fd.abi_mode, sp,
		)
		return id
	}
	need_async := false
	need_fail := .Fail in fd.effect_flags
	if site, found := find_call_inst_eff(lc, call_node); found {
		if row_has_effect_sym(s, site.eff_row, s.prelude.s_async_eff) {
			need_async = true
		} else if lc.cur_spec_async && row_has_poly_tail(s, site.eff_row) {
			need_async = true
		}
		if row_has_fail_flag(s, site.err_row) ||
		   (lc.cur_spec_fail && row_has_poly_tail(s, site.err_row)) {
			need_fail = true
		}
	}
	if need_async && !(.Async in fd.effect_flags) {
		tfl := fd.effect_flags + {.Async}
		if need_fail {
			tfl += {.Fail}
		}
		tabi := core_ir.compute_abi_mode(tfl)
		cfn := get_or_enqueue_async_spec_fn(lc, fn_id, tfl, tabi)
		clean_flags := flags
		if lc.tail_barrier > 0 {
			clean_flags -= {.Is_Tail_Call}
		}
		id, _ := core_ir.emit_call_direct(lc.b, cfn, args, caps, res_ty, clean_flags, tfl, tabi, sp)
		return id
	}
	return emit_call_sema_fn(lc, fn_id, args, res_ty, flags, sp, caps)
}
