package sema

import "core:mem"
import "exp:base"

Unify_Error_Kind :: enum u8 {
	Ok,
	Type_Mismatch,
	Occurs_Check,
	Missing_Field,
	Arity_Mismatch,
	Linearity_Conflict,
	Ctor_Set_Conflict,
	Effect_Mismatch,
	Unify_Steps_Exceeded,
	Row_Limit_Exceeded,
	Capacity_Exceeded,
}

Unify_Result :: struct {
	err:           Unify_Error_Kind,
	missing_label: base.Str_Id,
	bad_ctor_mask: u64,
}

Occ_Work_Kind :: enum u8 {
	Type,
	Row,
}

Occ_Work_Item :: struct {
	kind: Occ_Work_Kind,
	id:   u32,
}

Unify_Ctx :: struct {
	tp:            ^Type_Pool,
	state_alloc:   mem.Allocator,
	scratch:       mem.Allocator,
	steps_used:    u32,
	current_stamp: u32,
	ty_stamp:      Dyn_Buf(u32),
	row_stamp:     Dyn_Buf(u32),
	occ_stack:     Dyn_Buf(Occ_Work_Item),
	flat_a:        Dyn_Buf(Row_Entry),
	flat_b:        Dyn_Buf(Row_Entry),
	diff_a:        Dyn_Buf(Row_Entry),
	diff_b:        Dyn_Buf(Row_Entry),
	gen_ty_map:    Dyn_Buf(u32),
	gen_row_map:   Dyn_Buf(u32),
	inst_ty_vars:  Dyn_Buf(base.Type_Id),
	inst_row_vars: Dyn_Buf(base.Row_Id),
}

unify_ctx_init :: proc(
	uc: ^Unify_Ctx,
	tp: ^Type_Pool,
	state_alloc: mem.Allocator,
	scratch: mem.Allocator,
) {
	assert(uc != nil && tp != nil && state_alloc.procedure != nil && scratch.procedure != nil)
	uc^ = Unify_Ctx{tp = tp, state_alloc = state_alloc, scratch = scratch}
	buf_init(&uc.ty_stamp)
	buf_init(&uc.row_stamp)
	buf_init(&uc.occ_stack, MAX_UNIFY_STEPS)
	buf_init(&uc.flat_a, u32(MAX_ROW_LEN) * 2)
	buf_init(&uc.flat_b, u32(MAX_ROW_LEN) * 2)
	buf_init(&uc.diff_a, u32(MAX_ROW_LEN) * 2)
	buf_init(&uc.diff_b, u32(MAX_ROW_LEN) * 2)
	buf_init(&uc.gen_ty_map)
	buf_init(&uc.gen_row_map)
	buf_init(&uc.inst_ty_vars)
	buf_init(&uc.inst_row_vars)
}

unify_ctx_destroy :: proc(uc: ^Unify_Ctx) {
	assert(uc != nil)
	s := uc.state_alloc
	buf_destroy(&uc.ty_stamp, s)
	buf_destroy(&uc.row_stamp, s)
	buf_destroy(&uc.occ_stack, s)
	buf_destroy(&uc.flat_a, s)
	buf_destroy(&uc.flat_b, s)
	buf_destroy(&uc.diff_a, s)
	buf_destroy(&uc.diff_b, s)
	buf_destroy(&uc.gen_ty_map, s)
	buf_destroy(&uc.gen_row_map, s)
	buf_destroy(&uc.inst_ty_vars, s)
	buf_destroy(&uc.inst_row_vars, s)
	uc^ = {}
}

resolve_type_root :: proc(tp: ^Type_Pool, id: base.Type_Id) -> base.Type_Id {
	if id == base.INVALID_TYPE {
		return base.INVALID_TYPE
	}
	cur := id
	for step := u32(0); step < MAX_UNIFY_CHAIN; step += 1 {
		idx := u32(cur)
		assert(idx < tp.kinds.count)
		if tp.kinds.items[idx] != .Link {
			return cur
		}
		nxt := base.Type_Id(tp.a.items[idx])
		nxt_idx := u32(nxt)
		if nxt_idx < tp.kinds.count && tp.kinds.items[nxt_idx] == .Link {
			tp.a.items[idx] = tp.a.items[nxt_idx]
		}
		cur = nxt
	}
	return cur
}

resolve_row_root :: proc(tp: ^Type_Pool, id: base.Row_Id) -> base.Row_Id {
	if id == base.INVALID_ROW {
		return base.INVALID_ROW
	}
	cur := id
	for step := u32(0); step < MAX_UNIFY_CHAIN; step += 1 {
		idx := u32(cur)
		assert(idx < tp.row_descs.count)
		if tp.row_descs.items[idx].kind != .Link {
			return cur
		}
		nxt := tp.row_descs.items[idx].tail
		nxt_idx := u32(nxt)
		if nxt_idx < tp.row_descs.count && tp.row_descs.items[nxt_idx].kind == .Link {
			tp.row_descs.items[idx].tail = tp.row_descs.items[nxt_idx].tail
		}
		cur = nxt
	}
	return cur
}

resolve_ctor_set_root :: proc(tp: ^Type_Pool, id: Ctor_Set_Id) -> Ctor_Set_Id {
	if id == INVALID_CTOR_SET {
		return INVALID_CTOR_SET
	}
	cur := id
	for step := u32(0); step < MAX_UNIFY_CHAIN; step += 1 {
		idx := u32(cur)
		if tp.ctor_sets.items[idx].kind != .Link {
			return cur
		}
		nxt := Ctor_Set_Id(tp.ctor_sets.items[idx].extra_index)
		cur = nxt
	}
	return cur
}

resolve_lin_root :: proc(tp: ^Type_Pool, id: Lin_Id) -> Lin_Id {
	cur := id
	for step := u32(0); step < MAX_UNIFY_CHAIN; step += 1 {
		idx := u32(cur)
		if tp.lins.items[idx].kind != .Link {
			return cur
		}
		cur = Lin_Id(tp.lins.items[idx].target_id)
	}
	return cur
}

@(private = "file")
unify_tick :: proc(uc: ^Unify_Ctx) -> bool {
	if uc.steps_used >= MAX_UNIFY_STEPS {
		return false
	}
	uc.steps_used += 1
	if uc.tp.counters != nil {
		uc.tp.counters.unification_steps += 1
	}
	return true
}

@(private = "file")
occ_push_type :: proc(uc: ^Unify_Ctx, ty: base.Type_Id) -> bool {
	if ty == base.INVALID_TYPE {
		return true
	}
	_, ok := buf_push(&uc.occ_stack, uc.state_alloc, Occ_Work_Item{kind = .Type, id = u32(ty)})
	return ok
}

@(private = "file")
occ_push_row :: proc(uc: ^Unify_Ctx, row: base.Row_Id) -> bool {
	if row == base.INVALID_ROW {
		return true
	}
	_, ok := buf_push(&uc.occ_stack, uc.state_alloc, Occ_Work_Item{kind = .Row, id = u32(row)})
	return ok
}

@(private = "file")
occ_visit_compound :: proc(uc: ^Unify_Ctx, ty: base.Type_Id, kind: Type_Kind) -> Unify_Error_Kind {
	tp := uc.tp
	idx := u32(ty)
	switch kind {
	case .Option, .List, .Vector, .Ref, .Fiber, .Channel, .Fail_Set:
		return .Ok if occ_push_type(uc, base.Type_Id(tp.a.items[idx])) else .Capacity_Exceeded
	case .Map:
		ok := occ_push_type(uc, base.Type_Id(tp.a.items[idx])) &&
			occ_push_type(uc, base.Type_Id(tp.b.items[idx]))
		return .Ok if ok else .Capacity_Exceeded
	case .Tuple:
		for elem in get_tuple_elems(tp, ty) {
			if !occ_push_type(uc, elem) {
				return .Capacity_Exceeded
			}
		}
	case .Record, .Error_Union:
		return .Ok if occ_push_row(uc, base.Row_Id(tp.a.items[idx])) else .Capacity_Exceeded
	case .Handler:
		for arg in get_handler_args(tp, ty) {
			if !occ_push_type(uc, arg) {
				return .Capacity_Exceeded
			}
		}
	case .Variant, .Distinct, .Opaque_Extern, .App:
		for arg in get_nominal_args(tp, ty) {
			if !occ_push_type(uc, arg) {
				return .Capacity_Exceeded
			}
		}
	case .Fn:
		fd := get_fn_desc(tp, ty)
		for param in get_fn_params(tp, fd) {
			if !occ_push_type(uc, param) {
				return .Capacity_Exceeded
			}
		}
		ok := occ_push_type(uc, fd.ret_type) && occ_push_row(uc, fd.effect_row) &&
			occ_push_row(uc, fd.error_row)
		return .Ok if ok else .Capacity_Exceeded
	case .Invalid, .Prim_Unit, .Prim_Never, .Prim_Bool, .Prim_Int, .Prim_Float, .Prim_String,
		.Prim_Bytes, .Int_Lit_Poly, .Var, .Link, .Gen, .Rigid, .Range, .Semaphore:
	}
	return .Ok
}

@(private = "file")
occ_visit_type :: proc(
	uc: ^Unify_Ctx,
	raw_id: base.Type_Id,
	target_ty: base.Type_Id,
	max_level: u16,
) -> Unify_Error_Kind {
	tp := uc.tp
	ty := resolve_type_root(tp, raw_id)
	if ty == base.INVALID_TYPE {
		return .Ok
	}
	if ty == target_ty {
		return .Occurs_Check
	}
	idx := u32(ty)
	if uc.ty_stamp.items[idx] == uc.current_stamp {
		return .Ok
	}
	uc.ty_stamp.items[idx] = uc.current_stamp
	kind := tp.kinds.items[idx]
	switch kind {
	case .Invalid, .Prim_Unit, .Prim_Never, .Prim_Bool, .Prim_Int, .Prim_Float, .Prim_String,
		.Prim_Bytes, .Range, .Gen, .Semaphore, .Link:
		return .Ok
	case .Var, .Int_Lit_Poly:
		if tp.levels.items[idx] > max_level {
			tp.levels.items[idx] = max_level
		}
		return .Ok
	case .Rigid:
		return .Type_Mismatch if tp.levels.items[idx] > max_level else .Ok
	case .Option, .List, .Vector, .Ref, .Fiber, .Channel, .Map, .Tuple, .Record, .Error_Union,
		.Variant, .Distinct, .Opaque_Extern, .App, .Fn, .Handler, .Fail_Set:
		return occ_visit_compound(uc, ty, kind)
	}
	unreachable()
}

@(private = "file")
occ_visit_row :: proc(
	uc: ^Unify_Ctx,
	raw_id: base.Row_Id,
	target_row: base.Row_Id,
	max_level: u16,
) -> Unify_Error_Kind {
	tp := uc.tp
	row := resolve_row_root(tp, raw_id)
	if row == base.INVALID_ROW {
		return .Ok
	}
	if row == target_row {
		return .Occurs_Check
	}
	idx := u32(row)
	if uc.row_stamp.items[idx] == uc.current_stamp {
		return .Ok
	}
	uc.row_stamp.items[idx] = uc.current_stamp
	rd := &tp.row_descs.items[idx]
	switch rd.kind {
	case .Closed, .Open:
		for e in get_row_entries(tp, row) {
			if !occ_push_type(uc, e.payload) {
				return .Capacity_Exceeded
			}
		}
		if rd.kind == .Open && !occ_push_row(uc, rd.tail) {
			return .Capacity_Exceeded
		}
	case .Var:
		if rd.level > max_level {
			rd.level = max_level
		}
	case .Rigid:
		if rd.level > max_level {
			return .Type_Mismatch
		}
	case .Gen, .Link:
	}
	return .Ok
}

occurs_and_clamp :: proc(
	uc: ^Unify_Ctx,
	target_ty: base.Type_Id,
	target_row: base.Row_Id,
	root_ty: base.Type_Id,
	root_row: base.Row_Id,
	max_level: u16,
) -> Unify_Error_Kind {
	tp := uc.tp
	if !buf_resize_zeroed(&uc.ty_stamp, uc.state_alloc, tp.kinds.count) ||
	   !buf_resize_zeroed(&uc.row_stamp, uc.state_alloc, tp.row_descs.count) {
		return .Capacity_Exceeded
	}
	uc.current_stamp += 1
	if uc.current_stamp == 0 {
		mem.zero_slice(buf_slice(&uc.ty_stamp))
		mem.zero_slice(buf_slice(&uc.row_stamp))
		uc.current_stamp = 1
	}
	buf_clear(&uc.occ_stack)
	if !occ_push_type(uc, root_ty) || !occ_push_row(uc, root_row) {
		return .Capacity_Exceeded
	}
	for uc.occ_stack.count > 0 {
		if !unify_tick(uc) {
			return .Unify_Steps_Exceeded
		}
		uc.occ_stack.count -= 1
		item := uc.occ_stack.items[uc.occ_stack.count]
		err: Unify_Error_Kind
		switch item.kind {
		case .Type:
			err = occ_visit_type(uc, base.Type_Id(item.id), target_ty, max_level)
		case .Row:
			err = occ_visit_row(uc, base.Row_Id(item.id), target_row, max_level)
		}
		if err != .Ok {
			return err
		}
	}
	return .Ok
}

unify_lin :: proc(tp: ^Type_Pool, a: Lin_Id, b: Lin_Id) -> Unify_Error_Kind {
	ra := resolve_lin_root(tp, a)
	rb := resolve_lin_root(tp, b)
	if ra == rb {
		return .Ok
	}
	da := &tp.lins.items[u32(ra)]
	db := &tp.lins.items[u32(rb)]
	if da.kind == .Open || db.kind == .Open || da.kind == .Gen || db.kind == .Gen {
		return .Ok
	}
	if da.kind == .Var {
		da.kind = .Link
		da.target_id = u32(rb)
		return .Ok
	}
	if db.kind == .Var {
		db.kind = .Link
		db.target_id = u32(ra)
		return .Ok
	}
	if (da.kind == .One && db.kind == .Multi) || (da.kind == .Multi && db.kind == .One) {
		return .Linearity_Conflict
	}
	if da.kind == db.kind {
		return .Ok
	}
	return .Linearity_Conflict
}

@(private = "file")
transfer_var_abils :: proc(tp: ^Type_Pool, from_ty: base.Type_Id, to_ty: base.Type_Id) {
	cur := tp_get_var_abil_head(tp, from_ty)
	for cur != 0 {
		node := tp.var_abils.items[cur]
		_ = tp_add_var_ability(tp, to_ty, node.abil_def)
		cur = node.next
	}
}

@(private = "file")
bind_type_var :: proc(uc: ^Unify_Ctx, var_ty: base.Type_Id, rhs_ty: base.Type_Id) -> Unify_Result {
	tp := uc.tp
	v_idx := u32(var_ty)
	r_idx := u32(rhs_ty)
	v_kind := tp.kinds.items[v_idx]
	r_kind := tp.kinds.items[r_idx]
	if v_kind == .Int_Lit_Poly {
		if r_kind != .Prim_Int && r_kind != .Prim_Float && r_kind != .Int_Lit_Poly &&
		   r_kind != .Var {
			return Unify_Result{err = .Type_Mismatch}
		}
	}
	is_prim_leaf := (r_kind >= .Prim_Unit && r_kind <= .Prim_Bytes) ||
		r_kind == .Range || r_kind == .Semaphore
	if !is_prim_leaf {
		occ := occurs_and_clamp(
			uc, var_ty, base.INVALID_ROW, rhs_ty, base.INVALID_ROW, tp.levels.items[v_idx],
		)
		if occ != .Ok {
			return Unify_Result{err = occ}
		}
	}
	if r_kind == .Var || r_kind == .Int_Lit_Poly {
		transfer_var_abils(tp, var_ty, rhs_ty)
	}
	tp.kinds.items[v_idx] = .Link
	tp.a.items[v_idx] = u32(rhs_ty)
	return Unify_Result{err = .Ok}
}

@(private = "file")
unify_fn_types :: proc(uc: ^Unify_Ctx, a: base.Type_Id, b: base.Type_Id) -> Unify_Result {
	tp := uc.tp
	fa := get_fn_desc(tp, a)
	fb := get_fn_desc(tp, b)
	if fa.param_count != fb.param_count {
		return Unify_Result{err = .Arity_Mismatch}
	}
	pa := get_fn_params(tp, fa)
	pb := get_fn_params(tp, fb)
	for i := 0; i < len(pa); i += 1 {
		res := unify_types(uc, pa[i], pb[i])
		if res.err != .Ok {
			return res
		}
	}
	ret_res := unify_types(uc, fa.ret_type, fb.ret_type)
	if ret_res.err != .Ok {
		return ret_res
	}
	if fa.effect_row != base.INVALID_ROW && fb.effect_row != base.INVALID_ROW {
		eff_res := unify_rows(uc, fa.effect_row, fb.effect_row)
		if eff_res.err != .Ok {
			return eff_res
		}
	}
	if fa.error_row != base.INVALID_ROW && fb.error_row != base.INVALID_ROW {
		err_res := unify_rows(uc, fa.error_row, fb.error_row)
		if err_res.err != .Ok {
			return err_res
		}
	}
	return Unify_Result{err = .Ok}
}

@(private = "file")
unify_type_slices :: proc(uc: ^Unify_Ctx, aa: []base.Type_Id, ab: []base.Type_Id) -> Unify_Result {
	if len(aa) != len(ab) {
		return Unify_Result{err = .Arity_Mismatch}
	}
	for i := 0; i < len(aa); i += 1 {
		r := unify_types(uc, aa[i], ab[i])
		if r.err != .Ok {
			return r
		}
	}
	return Unify_Result{err = .Ok}
}

@(private = "file")
unify_same_kind :: proc(
	uc: ^Unify_Ctx,
	kind: Type_Kind,
	a: base.Type_Id,
	b: base.Type_Id,
) -> Unify_Result {
	tp := uc.tp
	ai := u32(a)
	bi := u32(b)
	switch kind {
	case .Invalid, .Prim_Unit, .Prim_Never, .Prim_Bool, .Prim_Int, .Prim_Float, .Prim_String,
		.Prim_Bytes, .Range, .Semaphore:
		return Unify_Result{err = .Ok}
	case .Gen, .Rigid:
		return Unify_Result{err = .Ok if tp.a.items[ai] == tp.a.items[bi] else .Type_Mismatch}
	case .Option, .List, .Vector, .Ref, .Fiber, .Channel:
		return unify_types(uc, base.Type_Id(tp.a.items[ai]), base.Type_Id(tp.a.items[bi]))
	case .Map:
		r0 := unify_types(uc, base.Type_Id(tp.a.items[ai]), base.Type_Id(tp.a.items[bi]))
		if r0.err != .Ok {
			return r0
		}
		return unify_types(uc, base.Type_Id(tp.b.items[ai]), base.Type_Id(tp.b.items[bi]))
	case .Tuple:
		ea := get_tuple_elems(tp, a)
		eb := get_tuple_elems(tp, b)
		if len(ea) != len(eb) {
			return Unify_Result{err = .Type_Mismatch}
		}
		return unify_type_slices(uc, ea, eb)
	case .Record, .Error_Union:
		return unify_rows(uc, base.Row_Id(tp.a.items[ai]), base.Row_Id(tp.a.items[bi]))
	case .Variant, .Distinct, .Opaque_Extern, .App:
		if tp.a.items[ai] != tp.a.items[bi] {
			return Unify_Result{err = .Type_Mismatch}
		}
		return unify_type_slices(uc, get_nominal_args(tp, a), get_nominal_args(tp, b))
	case .Fn:
		return unify_fn_types(uc, a, b)
	case .Handler:
		if tp.a.items[ai] != tp.a.items[bi] {
			return Unify_Result{err = .Type_Mismatch}
		}
		return unify_type_slices(uc, get_handler_args(tp, a), get_handler_args(tp, b))
	case .Fail_Set:
		r0 := unify_types(uc, base.Type_Id(tp.a.items[ai]), base.Type_Id(tp.a.items[bi]))
		if r0.err != .Ok {
			return r0
		}
		return unify_ctor_sets(uc, Ctor_Set_Id(tp.b.items[ai]), Ctor_Set_Id(tp.b.items[bi]))
	case .Var, .Int_Lit_Poly, .Link:
		unreachable()
	}
	unreachable()
}

unify_types :: proc(uc: ^Unify_Ctx, raw_a: base.Type_Id, raw_b: base.Type_Id) -> Unify_Result {
	if !unify_tick(uc) {
		return Unify_Result{err = .Unify_Steps_Exceeded}
	}
	tp := uc.tp
	a := resolve_type_root(tp, raw_a)
	b := resolve_type_root(tp, raw_b)
	if a == b || a == base.INVALID_TYPE || b == base.INVALID_TYPE {
		return Unify_Result{err = .Ok}
	}
	ka := tp.kinds.items[u32(a)]
	kb := tp.kinds.items[u32(b)]
	if ka == .Prim_Never || kb == .Prim_Never {
		return Unify_Result{err = .Ok}
	}
	if ka == .Var {
		return bind_type_var(uc, a, b)
	}
	if kb == .Var {
		return bind_type_var(uc, b, a)
	}
	if ka == .Int_Lit_Poly {
		return bind_type_var(uc, a, b)
	}
	if kb == .Int_Lit_Poly {
		return bind_type_var(uc, b, a)
	}
	if ka != kb {
		return Unify_Result{err = .Type_Mismatch}
	}
	return unify_same_kind(uc, ka, a, b)
}

flatten_row :: proc(
	uc: ^Unify_Ctx,
	raw_row: base.Row_Id,
	out: ^Dyn_Buf(Row_Entry),
) -> (base.Row_Id, Row_Domain, Unify_Error_Kind) {
	tp := uc.tp
	buf_clear(out)
	cur := resolve_row_root(tp, raw_row)
	domain := tp.row_descs.items[u32(cur)].domain
	for hop := u32(0); hop < MAX_UNIFY_CHAIN; hop += 1 {
		rd := tp.row_descs.items[u32(cur)]
		if rd.kind != .Closed && rd.kind != .Open {
			sort_row_entries(tp.interner, buf_slice(out))
			return cur, domain, .Ok
		}
		seg := get_row_entries(tp, cur)
		for entry in seg {
			if out.count >= u32(MAX_ROW_LEN) {
				return base.INVALID_ROW, domain, .Row_Limit_Exceeded
			}
			shifted := entry
			existing_cnt: u16 = 0
			for prev in buf_slice(out) {
				if prev.label_sym == entry.label_sym {
					existing_cnt += 1
				}
			}
			shifted.occ_index = existing_cnt
			if _, ok := buf_push(out, uc.scratch, shifted); !ok {
				return base.INVALID_ROW, domain, .Capacity_Exceeded
			}
		}
		if rd.kind == .Closed || rd.tail == base.INVALID_ROW {
			sort_row_entries(tp.interner, buf_slice(out))
			return base.INVALID_ROW, domain, .Ok
		}
		cur = resolve_row_root(tp, rd.tail)
	}
	return base.INVALID_ROW, domain, .Unify_Steps_Exceeded
}

@(private = "file")
count_label_run :: proc(entries: []Row_Entry, start: int) -> int {
	sym := entries[start].label_sym
	end := start + 1
	for end < len(entries) && entries[end].label_sym == sym {
		end += 1
	}
	return end
}

@(private = "file")
bind_row_tail :: proc(
	uc: ^Unify_Ctx,
	tail_var: base.Row_Id,
	domain: Row_Domain,
	diff_entries: []Row_Entry,
	other_tail: base.Row_Id,
) -> Unify_Result {
	tp := uc.tp
	t_desc := tp.row_descs.items[u32(tail_var)]
	new_row, ok := tp_new_row(tp, domain, diff_entries, other_tail, t_desc.level)
	if !ok {
		return Unify_Result{err = .Row_Limit_Exceeded}
	}
	occ := occurs_and_clamp(uc, base.INVALID_TYPE, tail_var, base.INVALID_TYPE, new_row, t_desc.level)
	if occ != .Ok {
		return Unify_Result{err = occ}
	}
	if domain == .Effect && resolve_lin_root(tp, t_desc.tail_lin) == LIN_ONE {
		for e in diff_entries {
			if unify_lin(tp, e.lin, LIN_ONE) != .Ok {
				return Unify_Result{err = .Linearity_Conflict}
			}
		}
		if other_tail != base.INVALID_ROW {
			tp.row_descs.items[u32(other_tail)].tail_lin = LIN_ONE
		}
	}
	tp.row_descs.items[u32(tail_var)].kind = .Link
	tp.row_descs.items[u32(tail_var)].tail = new_row
	return Unify_Result{err = .Ok}
}

@(private = "file")
row_entries_has_active :: proc(
	tp: ^Type_Pool,
	domain: Row_Domain,
	es: []Row_Entry,
) -> (base.Str_Id, bool) {
	for e in es {
		if domain == .Error {
			pt := resolve_type_root(tp, e.payload)
			if pt != base.INVALID_TYPE && tp.kinds.items[u32(pt)] == .Fail_Set {
				cs := resolve_ctor_set_root(tp, Ctor_Set_Id(tp.b.items[u32(pt)]))
				if cs != INVALID_CTOR_SET && tp.ctor_sets.items[u32(cs)].lower == 0 &&
				   tp.ctor_sets.items[u32(cs)].upper == 0 {
					continue
				}
			}
		}
		return e.label_sym, true
	}
	return base.INVALID_STR, false
}

@(private = "file")
reconcile_row_tails :: proc(
	uc: ^Unify_Ctx,
	domain: Row_Domain,
	t1: base.Row_Id,
	t2: base.Row_Id,
	only1: []Row_Entry,
	only2: []Row_Entry,
) -> Unify_Result {
	tp := uc.tp
	t1_var := t1 != base.INVALID_ROW && tp.row_descs.items[u32(t1)].kind == .Var
	t2_var := t2 != base.INVALID_ROW && tp.row_descs.items[u32(t2)].kind == .Var
	miss_err: Unify_Error_Kind = .Missing_Field if domain == .Record else (
		.Effect_Mismatch if domain == .Effect else .Ctor_Set_Conflict
	)
	if !t1_var && !t2_var {
		if lbl, has1 := row_entries_has_active(tp, domain, only1); has1 {
			return Unify_Result{err = miss_err, missing_label = lbl}
		}
		if lbl, has2 := row_entries_has_active(tp, domain, only2); has2 {
			return Unify_Result{err = miss_err, missing_label = lbl}
		}
		if t1 == t2 {
			return Unify_Result{err = .Ok}
		}
		if t1 != base.INVALID_ROW && t2 != base.INVALID_ROW {
			d1 := tp.row_descs.items[u32(t1)]
			d2 := tp.row_descs.items[u32(t2)]
			if d1.kind == d2.kind && d1.entries_start == d2.entries_start {
				return Unify_Result{err = .Ok}
			}
		}
		return Unify_Result{err = .Effect_Mismatch if domain == .Effect else .Type_Mismatch}
	}
	if t1_var && !t2_var {
		if lbl, has1 := row_entries_has_active(tp, domain, only1); has1 {
			return Unify_Result{err = miss_err, missing_label = lbl}
		}
		return bind_row_tail(uc, t1, domain, only2, t2)
	}
	if !t1_var && t2_var {
		if lbl, has2 := row_entries_has_active(tp, domain, only2); has2 {
			return Unify_Result{err = miss_err, missing_label = lbl}
		}
		return bind_row_tail(uc, t2, domain, only1, t1)
	}
	if t1 == t2 {
		if len(only1) > 0 || len(only2) > 0 {
			return Unify_Result{err = .Occurs_Check}
		}
		return Unify_Result{err = .Ok}
	}
	lvl := min(tp.row_descs.items[u32(t1)].level, tp.row_descs.items[u32(t2)].level)
	tlin := LIN_OPEN
	if resolve_lin_root(tp, tp.row_descs.items[u32(t1)].tail_lin) == LIN_ONE ||
	   resolve_lin_root(tp, tp.row_descs.items[u32(t2)].tail_lin) == LIN_ONE {
		tlin = LIN_ONE
	}
	fresh, f_ok := tp_new_row_var(tp, domain, lvl, tlin)
	if !f_ok {
		return Unify_Result{err = .Capacity_Exceeded}
	}
	r1 := bind_row_tail(uc, t1, domain, only2, fresh)
	if r1.err != .Ok {
		return r1
	}
	return bind_row_tail(uc, t2, domain, only1, fresh)
}

@(private = "file")
append_shifted_diff :: proc(
	entries: []Row_Entry,
	from_idx: int,
	end_idx: int,
	shift_down: u16,
	dst: ^Dyn_Buf(Row_Entry),
	alloc: mem.Allocator,
) -> bool {
	for k := from_idx; k < end_idx; k += 1 {
		e := entries[k]
		assert(e.occ_index >= shift_down)
		e.occ_index -= shift_down
		if _, ok := buf_push(dst, alloc, e); !ok {
			return false
		}
	}
	return true
}

@(private = "file")
merge_matching_label_run :: proc(
	uc: ^Unify_Ctx,
	domain: Row_Domain,
	e1: []Row_Entry,
	e2: []Row_Entry,
	i: int,
	i_end: int,
	j: int,
	j_end: int,
	only1: ^Dyn_Buf(Row_Entry),
	only2: ^Dyn_Buf(Row_Entry),
) -> Unify_Result {
	tp := uc.tp
	c1 := i_end - i
	c2 := j_end - j
	if domain != .Record {
		for k := 0; k < c1; k += 1 {
			if r := unify_types(uc, e1[i + k].payload, e2[j].payload); r.err != .Ok {
				return r
			}
			if domain == .Effect && unify_lin(tp, e1[i + k].lin, e2[j].lin) != .Ok {
				return Unify_Result{err = .Linearity_Conflict}
			}
		}
		for k := 1; k < c2; k += 1 {
			if r := unify_types(uc, e1[i].payload, e2[j + k].payload); r.err != .Ok {
				return r
			}
			if domain == .Effect && unify_lin(tp, e1[i].lin, e2[j + k].lin) != .Ok {
				return Unify_Result{err = .Linearity_Conflict}
			}
		}
		return Unify_Result{err = .Ok}
	}
	shared := min(c1, c2)
	for k := 0; k < shared; k += 1 {
		if r := unify_types(uc, e1[i + k].payload, e2[j + k].payload); r.err != .Ok {
			return r
		}
	}
	if c1 > shared && !append_shifted_diff(e1, i + shared, i_end, u16(shared), only1, uc.scratch) {
		return Unify_Result{err = .Capacity_Exceeded}
	}
	if c2 > shared && !append_shifted_diff(e2, j + shared, j_end, u16(shared), only2, uc.scratch) {
		return Unify_Result{err = .Capacity_Exceeded}
	}
	return Unify_Result{err = .Ok}
}

@(private = "file")
merge_row_slices :: proc(
	uc: ^Unify_Ctx,
	domain: Row_Domain,
	e1: []Row_Entry,
	e2: []Row_Entry,
	only1: ^Dyn_Buf(Row_Entry),
	only2: ^Dyn_Buf(Row_Entry),
) -> Unify_Result {
	tp := uc.tp
	i := 0
	j := 0
	for i < len(e1) || j < len(e2) {
		if j >= len(e2) {
			if _, ok := buf_push(only1, uc.scratch, e1[i]); !ok {
				return Unify_Result{err = .Capacity_Exceeded}
			}
			i += 1
			continue
		}
		if i >= len(e1) {
			if _, ok := buf_push(only2, uc.scratch, e2[j]); !ok {
				return Unify_Result{err = .Capacity_Exceeded}
			}
			j += 1
			continue
		}
		cmp := compare_label_syms(
			tp.interner, e1[i].label_sym, e1[i].sort_prefix, e2[j].label_sym, e2[j].sort_prefix,
		)
		if cmp < 0 {
			if _, ok := buf_push(only1, uc.scratch, e1[i]); !ok {
				return Unify_Result{err = .Capacity_Exceeded}
			}
			i += 1
			continue
		}
		if cmp > 0 {
			if _, ok := buf_push(only2, uc.scratch, e2[j]); !ok {
				return Unify_Result{err = .Capacity_Exceeded}
			}
			j += 1
			continue
		}
		i_end := count_label_run(e1, i)
		j_end := count_label_run(e2, j)
		if r := merge_matching_label_run(uc, domain, e1, e2, i, i_end, j, j_end, only1, only2);
		   r.err != .Ok {
			return r
		}
		i = i_end
		j = j_end
	}
	return Unify_Result{err = .Ok}
}

unify_rows :: proc(uc: ^Unify_Ctx, raw_a: base.Row_Id, raw_b: base.Row_Id) -> Unify_Result {
	if !unify_tick(uc) {
		return Unify_Result{err = .Unify_Steps_Exceeded}
	}
	tp := uc.tp
	a := resolve_row_root(tp, raw_a)
	b := resolve_row_root(tp, raw_b)
	if a == b || a == base.INVALID_ROW || b == base.INVALID_ROW {
		return Unify_Result{err = .Ok}
	}
	local_a, local_b, only1, only2: Dyn_Buf(Row_Entry)
	buf_init(&local_a, u32(MAX_ROW_LEN) * 2)
	buf_init(&local_b, u32(MAX_ROW_LEN) * 2)
	buf_init(&only1, u32(MAX_ROW_LEN) * 2)
	buf_init(&only2, u32(MAX_ROW_LEN) * 2)
	defer {
		buf_destroy(&local_a, uc.scratch)
		buf_destroy(&local_b, uc.scratch)
		buf_destroy(&only1, uc.scratch)
		buf_destroy(&only2, uc.scratch)
	}
	t1, dom1, e1 := flatten_row(uc, a, &local_a)
	if e1 != .Ok {
		return Unify_Result{err = e1}
	}
	t2, dom2, e2 := flatten_row(uc, b, &local_b)
	if e2 != .Ok {
		return Unify_Result{err = e2}
	}
	if dom1 != dom2 {
		return Unify_Result{err = .Type_Mismatch}
	}
	m_res := merge_row_slices(uc, dom1, buf_slice(&local_a), buf_slice(&local_b), &only1, &only2)
	if m_res.err != .Ok {
		return m_res
	}
	return reconcile_row_tails(uc, dom1, t1, t2, buf_slice(&only1), buf_slice(&only2))
}

unify_ctor_sets :: proc(uc: ^Unify_Ctx, a: Ctor_Set_Id, b: Ctor_Set_Id) -> Unify_Result {
	tp := uc.tp
	ra := resolve_ctor_set_root(tp, a)
	rb := resolve_ctor_set_root(tp, b)
	if ra == rb || ra == INVALID_CTOR_SET || rb == INVALID_CTOR_SET {
		return Unify_Result{err = .Ok}
	}
	da := &tp.ctor_sets.items[u32(ra)]
	db := &tp.ctor_sets.items[u32(rb)]
	new_low := da.lower | db.lower
	new_up := da.upper & db.upper
	if (new_low & ~new_up) != 0 {
		return Unify_Result{err = .Ctor_Set_Conflict, bad_ctor_mask = new_low & ~new_up}
	}
	if da.kind == .Var {
		db.lower = new_low
		db.upper = new_up
		da.kind = .Link
		da.extra_index = u32(rb)
		return Unify_Result{err = .Ok}
	}
	if db.kind == .Var {
		da.lower = new_low
		da.upper = new_up
		db.kind = .Link
		db.extra_index = u32(ra)
		return Unify_Result{err = .Ok}
	}
	if da.lower == db.lower && da.upper == db.upper {
		return Unify_Result{err = .Ok}
	}
	return Unify_Result{err = .Ctor_Set_Conflict, bad_ctor_mask = da.lower ~ db.lower}
}

ctor_set_add_edge :: proc(
	tp: ^Type_Pool,
	src: Ctor_Set_Id,
	dst: Ctor_Set_Id,
	kind: Ctor_Edge_Kind,
	sub_mask: u64 = 0,
) -> Unify_Result {
	rs := resolve_ctor_set_root(tp, src)
	rd := resolve_ctor_set_root(tp, dst)
	ds := &tp.ctor_sets.items[u32(rs)]
	dd := &tp.ctor_sets.items[u32(rd)]
	e_idx, ok := buf_push(&tp.ctor_edges, tp.alloc, Ctor_Edge{
		src      = rs,
		dst      = rd,
		next_out = ds.edge_head,
		next_in  = dd.rev_head,
		sub_mask = sub_mask,
		kind     = kind,
	})
	if !ok {
		return Unify_Result{err = .Capacity_Exceeded}
	}
	ds.edge_head = e_idx
	dd.rev_head = e_idx
	switch kind {
	case .Sub:
		if dd.kind != .Const {
			dd.lower |= ds.lower
		}
		if ds.kind != .Const {
			ds.upper &= dd.upper
		}
	case .Diff:
		if dd.kind != .Const {
			dd.lower |= (ds.lower & ~sub_mask)
			dd.upper &= (ds.upper & ~sub_mask)
		}
		if ds.kind != .Const {
			ds.upper &= (dd.upper | sub_mask)
		}
	}
	if bad := ds.lower & ~ds.upper; bad != 0 {
		return Unify_Result{err = .Ctor_Set_Conflict, bad_ctor_mask = bad}
	}
	if bad := dd.lower & ~dd.upper; bad != 0 {
		return Unify_Result{err = .Ctor_Set_Conflict, bad_ctor_mask = bad}
	}
	return Unify_Result{err = .Ok}
}

ctor_set_solve_all :: proc(tp: ^Type_Pool) {
	n := tp.ctor_edges.count
	if n == 0 {
		return
	}
	max_iters := min(u32(256), n * 4 + 8)
	for iter := u32(0); iter < max_iters; iter += 1 {
		changed := false
		for i := u32(0); i < n; i += 1 {
			e := tp.ctor_edges.items[i]
			rs := resolve_ctor_set_root(tp, e.src)
			rd := resolve_ctor_set_root(tp, e.dst)
			ds := &tp.ctor_sets.items[u32(rs)]
			dd := &tp.ctor_sets.items[u32(rd)]
			switch e.kind {
			case .Sub:
				if dd.kind != .Const {
					nl := dd.lower | ds.lower
					if nl != dd.lower {
						dd.lower = nl
						changed = true
					}
				}
			case .Diff:
				if dd.kind != .Const {
					nl := dd.lower | (ds.lower & ~e.sub_mask)
					nu := dd.upper & (ds.upper & ~e.sub_mask)
					if nl != dd.lower || nu != dd.upper {
						dd.lower = nl
						dd.upper = nu
						changed = true
					}
				}
			}
		}
		if !changed {
			break
		}
	}
}

default_int_lit_vars :: proc(uc: ^Unify_Ctx, min_level: u16) {
	tp := uc.tp
	w: u32 = 0
	for lit_ty in buf_slice(&tp.int_lit_vars) {
		root := resolve_type_root(tp, lit_ty)
		idx := u32(root)
		if tp.kinds.items[idx] != .Int_Lit_Poly {
			continue
		}
		if tp.levels.items[idx] >= min_level {
			tp.kinds.items[idx] = .Link
			tp.a.items[idx] = u32(TY_INT)
			continue
		}
		tp.int_lit_vars.items[w] = root
		w += 1
	}
	tp.int_lit_vars.count = w
}

@(private = "file")
gen_walk_row :: proc(
	uc: ^Unify_Ctx,
	raw_row: base.Row_Id,
	min_level: u16,
	next_ty_gen: ^u32,
	next_row_gen: ^u32,
	depth: u32,
) {
	if raw_row == base.INVALID_ROW || depth >= MAX_TYPE_DEPTH {
		return
	}
	tp := uc.tp
	row := resolve_row_root(tp, raw_row)
	rd := &tp.row_descs.items[u32(row)]
	switch rd.kind {
	case .Closed, .Open:
		for e in get_row_entries(tp, row) {
			gen_walk_type(uc, e.payload, min_level, next_ty_gen, next_row_gen, depth + 1)
		}
		if rd.kind == .Open {
			gen_walk_row(uc, rd.tail, min_level, next_ty_gen, next_row_gen, depth + 1)
		}
	case .Var:
		if rd.level >= min_level {
			rd.kind = .Gen
			rd.entries_start = next_row_gen^
			rd.level = LEVEL_FROZEN
			next_row_gen^ += 1
		}
	case .Rigid:
		if rd.level >= min_level {
			rd.kind = .Gen
			rd.entries_start = next_row_gen^
			rd.level = LEVEL_FROZEN
			next_row_gen^ += 1
		}
	case .Gen, .Link:
	}
}

@(private = "file")
gen_walk_type :: proc(
	uc: ^Unify_Ctx,
	raw_ty: base.Type_Id,
	min_level: u16,
	next_ty_gen: ^u32,
	next_row_gen: ^u32,
	depth: u32,
) {
	if raw_ty == base.INVALID_TYPE || depth >= MAX_TYPE_DEPTH {
		return
	}
	tp := uc.tp
	ty := resolve_type_root(tp, raw_ty)
	idx := u32(ty)
	kind := tp.kinds.items[idx]
	switch kind {
	case .Invalid, .Prim_Unit, .Prim_Never, .Prim_Bool, .Prim_Int, .Prim_Float, .Prim_String,
		.Prim_Bytes, .Range, .Gen, .Semaphore, .Link:
		return
	case .Int_Lit_Poly:
		if tp.levels.items[idx] >= min_level {
			tp.kinds.items[idx] = .Link
			tp.a.items[idx] = u32(TY_INT)
		}
	case .Var, .Rigid:
		if tp.levels.items[idx] >= min_level {
			abil_head := tp.a.items[idx] if kind == .Var else tp.b.items[idx]
			tp.kinds.items[idx] = .Gen
			tp.a.items[idx] = next_ty_gen^
			tp.b.items[idx] = abil_head
			tp.levels.items[idx] = LEVEL_FROZEN
			next_ty_gen^ += 1
		}
	case .Option, .List, .Vector, .Ref, .Fiber, .Channel, .Fail_Set:
		gen_walk_type(uc, base.Type_Id(tp.a.items[idx]), min_level, next_ty_gen, next_row_gen, depth + 1)
	case .Map:
		gen_walk_type(uc, base.Type_Id(tp.a.items[idx]), min_level, next_ty_gen, next_row_gen, depth + 1)
		gen_walk_type(uc, base.Type_Id(tp.b.items[idx]), min_level, next_ty_gen, next_row_gen, depth + 1)
	case .Tuple:
		for elem in get_tuple_elems(tp, ty) {
			gen_walk_type(uc, elem, min_level, next_ty_gen, next_row_gen, depth + 1)
		}
	case .Record, .Error_Union:
		gen_walk_row(uc, base.Row_Id(tp.a.items[idx]), min_level, next_ty_gen, next_row_gen, depth + 1)
	case .Handler:
		for arg in get_handler_args(tp, ty) {
			gen_walk_type(uc, arg, min_level, next_ty_gen, next_row_gen, depth + 1)
		}
	case .Variant, .Distinct, .Opaque_Extern, .App:
		for arg in get_nominal_args(tp, ty) {
			gen_walk_type(uc, arg, min_level, next_ty_gen, next_row_gen, depth + 1)
		}
	case .Fn:
		fd := get_fn_desc(tp, ty)
		for param in get_fn_params(tp, fd) {
			gen_walk_type(uc, param, min_level, next_ty_gen, next_row_gen, depth + 1)
		}
		gen_walk_type(uc, fd.ret_type, min_level, next_ty_gen, next_row_gen, depth + 1)
		gen_walk_row(uc, fd.effect_row, min_level, next_ty_gen, next_row_gen, depth + 1)
		gen_walk_row(uc, fd.error_row, min_level, next_ty_gen, next_row_gen, depth + 1)
	}
}

generalize_type :: proc(uc: ^Unify_Ctx, ty: base.Type_Id, min_level: u16) -> (u32, u32) {
	default_int_lit_vars(uc, min_level)
	next_ty_gen: u32 = 0
	next_row_gen: u32 = 0
	gen_walk_type(uc, ty, min_level, &next_ty_gen, &next_row_gen, 0)
	return next_ty_gen, next_row_gen
}

generalize_eff_op :: proc(
	uc: ^Unify_Ctx,
	params: []base.Type_Id,
	ret_ty: base.Type_Id,
	eff_r: base.Row_Id,
	err_r: base.Row_Id,
	min_level: u16,
	start_ty_gen: u32,
) {
	next_ty_gen := start_ty_gen
	next_row_gen: u32 = 0
	for p in params {
		gen_walk_type(uc, p, min_level, &next_ty_gen, &next_row_gen, 0)
	}
	gen_walk_type(uc, ret_ty, min_level, &next_ty_gen, &next_row_gen, 0)
	gen_walk_row(uc, eff_r, min_level, &next_ty_gen, &next_row_gen, 0)
	gen_walk_row(uc, err_r, min_level, &next_ty_gen, &next_row_gen, 0)
}

inst_row_rec :: proc(
	uc: ^Unify_Ctx,
	raw_row: base.Row_Id,
	level: u16,
	depth: u32,
) -> base.Row_Id {
	if raw_row == base.INVALID_ROW || depth >= MAX_TYPE_DEPTH {
		return raw_row
	}
	tp := uc.tp
	row := resolve_row_root(tp, raw_row)
	rd := tp.row_descs.items[u32(row)]
	switch rd.kind {
	case .Var, .Rigid, .Link:
		return row
	case .Gen:
		g_idx := rd.entries_start
		for uc.inst_row_vars.count <= g_idx {
			_, _ = buf_push(&uc.inst_row_vars, uc.state_alloc, base.INVALID_ROW)
		}
		if uc.inst_row_vars.items[g_idx] == base.INVALID_ROW {
			v, _ := tp_new_row_var(tp, rd.domain, level, rd.tail_lin)
			uc.inst_row_vars.items[g_idx] = v
		}
		return uc.inst_row_vars.items[g_idx]
	case .Closed, .Open:
		orig := get_row_entries(tp, row)
		changed := false
		new_tail := inst_row_rec(uc, rd.tail, level, depth + 1) if rd.kind == .Open else base.INVALID_ROW
		if rd.kind == .Open && new_tail != rd.tail {
			changed = true
		}
		if len(orig) == 0 {
			return new_tail if changed else row
		}
		tmp: Dyn_Buf(Row_Entry)
		buf_init(&tmp, u32(MAX_ROW_LEN))
		defer buf_destroy(&tmp, uc.scratch)
		for e in orig {
			ne := e
			ne.payload = inst_type_rec(uc, e.payload, level, depth + 1)
			if ne.payload != e.payload {
				changed = true
			}
			_, _ = buf_push(&tmp, uc.scratch, ne)
		}
		if !changed {
			return row
		}
		res, _ := tp_new_row(tp, rd.domain, buf_slice(&tmp), new_tail, level)
		return res
	}
	unreachable()
}

@(private = "file")
inst_unary_container :: proc(
	uc: ^Unify_Ctx,
	ty: base.Type_Id,
	kind: Type_Kind,
	level: u16,
	depth: u32,
) -> base.Type_Id {
	tp := uc.tp
	e := base.Type_Id(tp.a.items[u32(ty)])
	ne := inst_type_rec(uc, e, level, depth + 1)
	if ne == e {
		return ty
	}
	res: base.Type_Id
	switch kind {
	case .Option:
		res, _ = tp_new_option(tp, ne)
	case .List:
		res, _ = tp_new_list(tp, ne)
	case .Vector:
		res, _ = tp_new_vector(tp, ne)
	case .Ref:
		res, _ = tp_new_ref(tp, ne)
	case .Fiber:
		res, _ = tp_new_fiber(tp, ne)
	case .Channel:
		res, _ = tp_new_channel(tp, ne)
	case .Invalid, .Prim_Unit, .Prim_Never, .Prim_Bool, .Prim_Int, .Prim_Float, .Prim_String,
		.Prim_Bytes, .Int_Lit_Poly, .Var, .Link, .Gen, .Rigid, .App, .Fn, .Tuple, .Record,
		.Variant, .Distinct, .Map, .Range, .Handler, .Error_Union, .Fail_Set, .Semaphore,
		.Opaque_Extern:
		return ty
	}
	return res
}

@(private = "file")
inst_slice_copy :: proc(
	uc: ^Unify_Ctx,
	src: []base.Type_Id,
	dst: ^Dyn_Buf(base.Type_Id),
	level: u16,
	depth: u32,
) -> bool {
	changed := false
	for e in src {
		ne := inst_type_rec(uc, e, level, depth + 1)
		if ne != e {
			changed = true
		}
		_, _ = buf_push(dst, uc.scratch, ne)
	}
	return changed
}

@(private = "file")
inst_fn_type :: proc(uc: ^Unify_Ctx, ty: base.Type_Id, level: u16, depth: u32) -> base.Type_Id {
	tp := uc.tp
	fd := get_fn_desc(tp, ty)
	tmp: Dyn_Buf(base.Type_Id)
	buf_init(&tmp, 256)
	defer buf_destroy(&tmp, uc.scratch)
	changed := inst_slice_copy(uc, get_fn_params(tp, fd), &tmp, level, depth)
	nret := inst_type_rec(uc, fd.ret_type, level, depth + 1)
	neff := inst_row_rec(uc, fd.effect_row, level, depth + 1)
	nerr := inst_row_rec(uc, fd.error_row, level, depth + 1)
	if !changed && nret == fd.ret_type && neff == fd.effect_row && nerr == fd.error_row {
		return ty
	}
	res, _ := tp_new_fn(tp, buf_slice(&tmp), nret, neff, nerr, fd.escape_mode, fd.region_id)
	return res
}

@(private = "file")
inst_handler_type :: proc(
	uc: ^Unify_Ctx,
	ty: base.Type_Id,
	level: u16,
	depth: u32,
) -> base.Type_Id {
	tp := uc.tp
	args := get_handler_args(tp, ty)
	if len(args) == 0 {
		return ty
	}
	tmp: Dyn_Buf(base.Type_Id)
	buf_init(&tmp, 32)
	defer buf_destroy(&tmp, uc.scratch)
	if !inst_slice_copy(uc, args, &tmp, level, depth) {
		return ty
	}
	res, _ := tp_new_handler(tp, Eff_Def_Id(tp.a.items[u32(ty)]), buf_slice(&tmp))
	return res
}

@(private = "file")
inst_compound_type :: proc(
	uc: ^Unify_Ctx,
	ty: base.Type_Id,
	kind: Type_Kind,
	level: u16,
	depth: u32,
) -> base.Type_Id {
	tp := uc.tp
	idx := u32(ty)
	switch kind {
	case .Tuple:
		tmp: Dyn_Buf(base.Type_Id)
		buf_init(&tmp, 256)
		defer buf_destroy(&tmp, uc.scratch)
		if !inst_slice_copy(uc, get_tuple_elems(tp, ty), &tmp, level, depth) {
			return ty
		}
		res, _ := tp_new_tuple(tp, buf_slice(&tmp))
		return res
	case .Variant, .Distinct, .Opaque_Extern, .App:
		args := get_nominal_args(tp, ty)
		if len(args) == 0 {
			return ty
		}
		tmp: Dyn_Buf(base.Type_Id)
		buf_init(&tmp, 64)
		defer buf_destroy(&tmp, uc.scratch)
		if !inst_slice_copy(uc, args, &tmp, level, depth) {
			return ty
		}
		res, _ := tp_new_nominal(tp, kind, Type_Def_Id(tp.a.items[idx]), buf_slice(&tmp))
		return res
	case .Handler:
		return inst_handler_type(uc, ty, level, depth)
	case .Record, .Error_Union:
		r := base.Row_Id(tp.a.items[idx])
		nr := inst_row_rec(uc, r, level, depth + 1)
		if nr == r {
			return ty
		}
		if kind == .Record {
			res, _ := tp_new_record(tp, nr, Type_Def_Id(tp.b.items[idx]))
			return res
		}
		res, _ := tp_new_error_union(tp, nr)
		return res
	case .Fn:
		return inst_fn_type(uc, ty, level, depth)
	case .Fail_Set:
		et := base.Type_Id(tp.a.items[idx])
		net := inst_type_rec(uc, et, level, depth + 1)
		if net == et {
			return ty
		}
		res, _ := tp_new_fail_set(tp, net, Ctor_Set_Id(tp.b.items[idx]))
		return res
	case .Invalid, .Prim_Unit, .Prim_Never, .Prim_Bool, .Prim_Int, .Prim_Float, .Prim_String,
		.Prim_Bytes, .Int_Lit_Poly, .Var, .Link, .Gen, .Rigid, .Option, .List, .Vector, .Map,
		.Ref, .Range, .Fiber, .Channel, .Semaphore:
		return ty
	}
	unreachable()
}

inst_type_rec :: proc(
	uc: ^Unify_Ctx,
	raw_ty: base.Type_Id,
	level: u16,
	depth: u32,
) -> base.Type_Id {
	if raw_ty == base.INVALID_TYPE || depth >= MAX_TYPE_DEPTH {
		return raw_ty
	}
	tp := uc.tp
	ty := resolve_type_root(tp, raw_ty)
	idx := u32(ty)
	kind := tp.kinds.items[idx]
	switch kind {
	case .Invalid, .Prim_Unit, .Prim_Never, .Prim_Bool, .Prim_Int, .Prim_Float, .Prim_String,
		.Prim_Bytes, .Range, .Var, .Int_Lit_Poly, .Rigid, .Semaphore, .Link:
		return ty
	case .Gen:
		g_idx := tp.a.items[idx]
		for uc.inst_ty_vars.count <= g_idx {
			_, _ = buf_push(&uc.inst_ty_vars, uc.state_alloc, base.INVALID_TYPE)
		}
		if uc.inst_ty_vars.items[g_idx] == base.INVALID_TYPE {
			v, _ := tp_new_var(tp, level)
			transfer_var_abils(tp, ty, v)
			uc.inst_ty_vars.items[g_idx] = v
		}
		return uc.inst_ty_vars.items[g_idx]
	case .Option, .List, .Vector, .Ref, .Fiber, .Channel:
		return inst_unary_container(uc, ty, kind, level, depth)
	case .Map:
		k := base.Type_Id(tp.a.items[idx])
		v := base.Type_Id(tp.b.items[idx])
		nk := inst_type_rec(uc, k, level, depth + 1)
		nv := inst_type_rec(uc, v, level, depth + 1)
		if nk == k && nv == v {
			return ty
		}
		res, _ := tp_new_map(tp, nk, nv)
		return res
	case .Tuple, .Record, .Variant, .Distinct, .Opaque_Extern, .App, .Fn, .Handler,
		.Error_Union, .Fail_Set:
		return inst_compound_type(uc, ty, kind, level, depth)
	}
	unreachable()
}

instantiate_type :: proc(uc: ^Unify_Ctx, ty: base.Type_Id, level: u16) -> base.Type_Id {
	buf_clear(&uc.inst_ty_vars)
	buf_clear(&uc.inst_row_vars)
	return inst_type_rec(uc, ty, level, 0)
}
