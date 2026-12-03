package sema

import "exp:ast"
import "exp:base"

@(private = "file")
Pat_Col :: struct {
	pat:  base.Node_Id,
	ty:   base.Type_Id,
}

@(private = "file")
Pat_Matrix :: struct {
	rows:  Dyn_Buf(u32),
	cells: Dyn_Buf(Pat_Col),
	cols:  u32,
}

@(private = "file")
pm_destroy :: proc(s: ^Sema, m: ^Pat_Matrix) {
	buf_destroy(&m.rows, s.scratch_alloc)
	buf_destroy(&m.cells, s.scratch_alloc)
}

@(private = "file")
pm_push_row :: proc(s: ^Sema, m: ^Pat_Matrix, row: []Pat_Col) -> bool {
	assert(u32(len(row)) == m.cols)
	if m.cells.count + m.cols > MAX_MATCH_MATRIX_CELLS {
		return false
	}
	start, ok0 := buf_push_slice(&m.cells, s.scratch_alloc, row)
	_, ok1 := buf_push(&m.rows, s.scratch_alloc, start)
	return ok0 && ok1
}

@(private = "file")
pat_is_wildcard :: proc(s: ^Sema, pat: base.Node_Id) -> bool {
	if pat == base.INVALID_NODE {
		return true
	}
	k := ast.ast_get_kind(s.ast_mod, pat)
	return k == .Pat_Wildcard || k == .Pat_Ident
}

@(private = "file")
expand_or_into_matrix :: proc(
	s: ^Sema,
	m: ^Pat_Matrix,
	pat: base.Node_Id,
	ty: base.Type_Id,
	tail: []Pat_Col,
	depth: u32,
) -> bool {
	if depth >= MAX_TYPE_DEPTH {
		return false
	}
	if pat != base.INVALID_NODE && ast.ast_get_kind(s.ast_mod, pat) == .Pat_Or {
		d := ast.ast_get_data(s.ast_mod, pat)
		if !expand_or_into_matrix(s, m, base.Node_Id(d.a), ty, tail, depth + 1) {
			return false
		}
		return expand_or_into_matrix(s, m, base.Node_Id(d.b), ty, tail, depth + 1)
	}
	row_buf: Dyn_Buf(Pat_Col)
	buf_init(&row_buf, 256)
	defer buf_destroy(&row_buf, s.scratch_alloc)
	_, ok0 := buf_push(&row_buf, s.scratch_alloc, Pat_Col{pat = pat, ty = ty})
	_, ok1 := buf_push_slice(&row_buf, s.scratch_alloc, tail)
	if !(ok0 && ok1) {
		return false
	}
	return pm_push_row(s, m, buf_slice(&row_buf))
}

@(private = "file")
extract_ctor_fields_subpats :: proc(
	s: ^Sema,
	cd: Ctor_Def,
	res: Node_Res,
	items: []u32,
	arity: u32,
	field_types: []base.Type_Id,
	out: ^Dyn_Buf(Pat_Col),
) -> bool {
	if (res.flags & NODE_FLAG_CTOR_PAT_RECORD) != 0 && len(items) >= 2 {
		rd := ast.ast_get_data(s.ast_mod, base.Node_Id(items[1]))
		rec_items := ast.ast_get_extra_slice(s.ast_mod, rd.a, rd.b)
		for i := u32(0); i < arity; i += 1 {
			sub := find_named_pat_sub(s, rec_items, s.field_defs.items[cd.fields_start + i].name)
			_, _ = buf_push(out, s.scratch_alloc, Pat_Col{pat = sub, ty = field_types[i]})
		}
		return true
	}
	has_named := len(items) > 1 &&
		ast.ast_get_kind(s.ast_mod, base.Node_Id(items[1])) == .Pat_Record_Field
	for i := u32(0); i < arity; i += 1 {
		sub := base.INVALID_NODE
		if has_named {
			sub = find_named_pat_sub(s, items[1:], s.field_defs.items[cd.fields_start + i].name)
		} else if int(1 + i) < len(items) {
			cand := base.Node_Id(items[1 + i])
			if ast.ast_get_kind(s.ast_mod, cand) == .Pat_Record_Field {
				sub = find_named_pat_sub(s, items[1:], s.field_defs.items[cd.fields_start + i].name)
			} else {
				sub = cand
			}
		}
		_, _ = buf_push(out, s.scratch_alloc, Pat_Col{pat = sub, ty = field_types[i]})
	}
	return true
}

@(private = "file")
extract_ctor_subpats :: proc(
	s: ^Sema,
	pat: base.Node_Id,
	expected_tag: u16,
	arity: u32,
	field_types: []base.Type_Id,
	out: ^Dyn_Buf(Pat_Col),
) -> bool {
	if pat_is_wildcard(s, pat) {
		for i := u32(0); i < arity; i += 1 {
			_, _ = buf_push(out, s.scratch_alloc, Pat_Col{pat = base.INVALID_NODE, ty = field_types[i]})
		}
		return true
	}
	if ast.ast_get_kind(s.ast_mod, pat) != .Pat_Ctor {
		return false
	}
	res := s.node_res[u32(pat)]
	if res.kind == .Option_None {
		return expected_tag == 0
	}
	if res.kind == .Option_Some || res.kind == .Distinct_Ctor || res.kind == .Named_Record_Ctor {
		if res.kind == .Option_Some && expected_tag != 1 {
			return false
		}
		d := ast.ast_get_data(s.ast_mod, pat)
		items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
		sub := base.Node_Id(items[1]) if len(items) > 1 else base.INVALID_NODE
		_, _ = buf_push(out, s.scratch_alloc, Pat_Col{pat = sub, ty = field_types[0]})
		return true
	}
	if res.kind != .Ctor {
		return false
	}
	cd := s.ctor_defs.items[res.id]
	if cd.tag != expected_tag {
		return false
	}
	d := ast.ast_get_data(s.ast_mod, pat)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	return extract_ctor_fields_subpats(s, cd, res, items, arity, field_types, out)
}

@(private = "file")
find_named_pat_sub :: proc(s: ^Sema, items: []u32, fname: base.Str_Id) -> base.Node_Id {
	for raw in items {
		n := base.Node_Id(raw)
		if ast.ast_get_kind(s.ast_mod, n) == .Pat_Record_Field {
			fd := ast.ast_get_data(s.ast_mod, n)
			if map_ast_str(s, base.Str_Id(fd.a)) == fname {
				return base.Node_Id(fd.b)
			}
		}
	}
	return base.INVALID_NODE
}

@(private = "file")
specialize_ctor_matrix :: proc(
	s: ^Sema,
	m: ^Pat_Matrix,
	tag: u16,
	field_types: []base.Type_Id,
	depth: u32,
) -> bool {
	arity := u32(len(field_types))
	sub: Pat_Matrix
	sub.cols = arity + m.cols - 1
	buf_init(&sub.rows, 256)
	buf_init(&sub.cells, MAX_MATCH_MATRIX_CELLS)
	defer pm_destroy(s, &sub)
	tmp: Dyn_Buf(Pat_Col)
	buf_init(&tmp, 256)
	defer buf_destroy(&tmp, s.scratch_alloc)
	for r_start in buf_slice(&m.rows) {
		head := m.cells.items[r_start]
		tail := m.cells.items[r_start + 1:r_start + m.cols]
		buf_clear(&tmp)
		if !extract_ctor_subpats(s, head.pat, tag, arity, field_types, &tmp) {
			continue
		}
		_, _ = buf_push_slice(&tmp, s.scratch_alloc, tail)
		if sub.cols == 0 {
			_, _ = buf_push(&sub.rows, s.scratch_alloc, 0)
		} else if !expand_row_ors(s, &sub, buf_slice(&tmp), depth + 1) {
			return false
		}
	}
	return is_matrix_exhaustive(s, &sub, depth + 1)
}

@(private = "file")
expand_row_ors :: proc(s: ^Sema, dst: ^Pat_Matrix, row: []Pat_Col, depth: u32) -> bool {
	if len(row) == 0 {
		_, ok := buf_push(&dst.rows, s.scratch_alloc, 0)
		return ok
	}
	return expand_or_into_matrix(s, dst, row[0].pat, row[0].ty, row[1:], depth)
}

@(private = "file")
check_bool_exhaustive :: proc(s: ^Sema, m: ^Pat_Matrix, depth: u32) -> bool {
	for b_val := u32(0); b_val < 2; b_val += 1 {
		sub: Pat_Matrix
		sub.cols = m.cols - 1
		buf_init(&sub.rows, 256)
		buf_init(&sub.cells, MAX_MATCH_MATRIX_CELLS)
		defer pm_destroy(s, &sub)
		for r_start in buf_slice(&m.rows) {
			head := m.cells.items[r_start]
			tail := m.cells.items[r_start + 1:r_start + m.cols]
			matches := pat_is_wildcard(s, head.pat)
			if !matches && ast.ast_get_kind(s.ast_mod, head.pat) == .Pat_Lit_Bool {
				matches = ast.ast_get_data(s.ast_mod, head.pat).a == b_val
			}
			if matches {
				_ = expand_row_ors(s, &sub, tail, depth + 1)
			}
		}
		if !is_matrix_exhaustive(s, &sub, depth + 1) {
			return false
		}
	}
	return true
}

@(private = "file")
check_tuple_exhaustive :: proc(
	s: ^Sema,
	m: ^Pat_Matrix,
	head_ty: base.Type_Id,
	depth: u32,
) -> bool {
	elems := get_tuple_elems(&s.tp, head_ty)
	arity := u32(len(elems))
	sub: Pat_Matrix
	sub.cols = arity + m.cols - 1
	buf_init(&sub.rows, 256)
	buf_init(&sub.cells, MAX_MATCH_MATRIX_CELLS)
	defer pm_destroy(s, &sub)
	tmp: Dyn_Buf(Pat_Col)
	buf_init(&tmp, 256)
	defer buf_destroy(&tmp, s.scratch_alloc)
	for r_start in buf_slice(&m.rows) {
		head := m.cells.items[r_start]
		tail := m.cells.items[r_start + 1:r_start + m.cols]
		buf_clear(&tmp)
		if pat_is_wildcard(s, head.pat) {
			for e in elems {
				_, _ = buf_push(&tmp, s.scratch_alloc, Pat_Col{pat = base.INVALID_NODE, ty = e})
			}
		} else if ast.ast_get_kind(s.ast_mod, head.pat) == .Pat_Tuple {
			d := ast.ast_get_data(s.ast_mod, head.pat)
			items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
			for e, idx in elems {
				sp := base.Node_Id(items[idx]) if idx < len(items) else base.INVALID_NODE
				_, _ = buf_push(&tmp, s.scratch_alloc, Pat_Col{pat = sp, ty = e})
			}
		} else {
			continue
		}
		_, _ = buf_push_slice(&tmp, s.scratch_alloc, tail)
		_ = expand_row_ors(s, &sub, buf_slice(&tmp), depth + 1)
	}
	return is_matrix_exhaustive(s, &sub, depth + 1)
}

@(private = "file")
check_list_exhaustive :: proc(s: ^Sema, m: ^Pat_Matrix, depth: u32) -> bool {
	covered_empty := false
	min_rest_prefix := max(u32)
	exact_mask: u64 = 0
	for r_start in buf_slice(&m.rows) {
		head := m.cells.items[r_start]
		tail := m.cells.items[r_start + 1:r_start + m.cols]
		if !all_wildcards(s, tail) {
			continue
		}
		if pat_is_wildcard(s, head.pat) {
			return true
		}
		if ast.ast_get_kind(s.ast_mod, head.pat) != .Pat_List {
			continue
		}
		d := ast.ast_get_data(s.ast_mod, head.pat)
		items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
		has_rest := false
		fixed_cnt: u32 = 0
		all_elem_wild := true
		for raw in items {
			it := base.Node_Id(raw)
			if ast.ast_get_kind(s.ast_mod, it) == .Pat_List_Rest {
				has_rest = true
			} else {
				if !pat_is_wildcard(s, it) {
					all_elem_wild = false
				}
				fixed_cnt += 1
			}
		}
		if !all_elem_wild {
			continue
		}
		if has_rest {
			if fixed_cnt < min_rest_prefix {
				min_rest_prefix = fixed_cnt
			}
		} else if fixed_cnt == 0 {
			covered_empty = true
		} else if fixed_cnt < 64 {
			exact_mask |= (u64(1) << fixed_cnt)
		}
	}
	if min_rest_prefix == 0 {
		return true
	}
	if min_rest_prefix == max(u32) || !covered_empty {
		return false
	}
	for k := u32(1); k < min_rest_prefix; k += 1 {
		if k >= 64 || (exact_mask & (u64(1) << k)) == 0 {
			return false
		}
	}
	return depth < MAX_TYPE_DEPTH
}

@(private = "file")
all_wildcards :: proc(s: ^Sema, cols: []Pat_Col) -> bool {
	for c in cols {
		if !pat_is_wildcard(s, c.pat) {
			return false
		}
	}
	return true
}

@(private = "file")
check_default_matrix :: proc(s: ^Sema, m: ^Pat_Matrix, depth: u32) -> bool {
	sub: Pat_Matrix
	sub.cols = m.cols - 1
	buf_init(&sub.rows, 256)
	buf_init(&sub.cells, MAX_MATCH_MATRIX_CELLS)
	defer pm_destroy(s, &sub)
	for r_start in buf_slice(&m.rows) {
		head := m.cells.items[r_start]
		tail := m.cells.items[r_start + 1:r_start + m.cols]
		if pat_is_wildcard(s, head.pat) {
			_ = expand_row_ors(s, &sub, tail, depth + 1)
		}
	}
	return is_matrix_exhaustive(s, &sub, depth + 1)
}

@(private = "file")
check_variant_exhaustive :: proc(
	s: ^Sema,
	m: ^Pat_Matrix,
	head_ty: base.Type_Id,
	depth: u32,
) -> bool {
	def_id := Type_Def_Id(s.tp.a.items[u32(head_ty)])
	td := s.type_defs.items[u32(def_id)]
	targs := get_nominal_args(&s.tp, head_ty)
	ftys: Dyn_Buf(base.Type_Id)
	buf_init(&ftys, 64)
	defer buf_destroy(&ftys, s.scratch_alloc)
	for c := u32(0); c < u32(td.ctors_len); c += 1 {
		cd := s.ctor_defs.items[td.ctors_start + c]
		buf_clear(&ftys)
		for f := u32(0); f < u32(cd.fields_len); f += 1 {
			ft := s.field_defs.items[cd.fields_start + f].type_id
			if len(targs) > 0 {
				ft = subst_gen_args(s, ft, targs)
			}
			_, _ = buf_push(&ftys, s.scratch_alloc, ft)
		}
		if !specialize_ctor_matrix(s, m, cd.tag, buf_slice(&ftys), depth) {
			return false
		}
	}
	return true
}

@(private = "file")
col0_all_wildcards :: proc(s: ^Sema, m: ^Pat_Matrix) -> bool {
	for r_start in buf_slice(&m.rows) {
		if !pat_is_wildcard(s, m.cells.items[r_start].pat) {
			return false
		}
	}
	return true
}

@(private = "file")
is_matrix_exhaustive :: proc(s: ^Sema, m: ^Pat_Matrix, depth: u32) -> bool {
	if m.rows.count == 0 {
		return false
	}
	if m.cols == 0 {
		return true
	}
	if depth >= MAX_TYPE_DEPTH {
		return false
	}
	if col0_all_wildcards(s, m) {
		return check_default_matrix(s, m, depth)
	}
	head_ty := resolve_type_root(&s.tp, m.cells.items[m.rows.items[0]].ty)
	if head_ty == base.INVALID_TYPE {
		return true
	}
	k := s.tp.kinds.items[u32(head_ty)]
	switch k {
	case .Prim_Unit, .Prim_Never:
		return check_default_matrix_or_unit(s, m, depth)
	case .Prim_Bool:
		return check_bool_exhaustive(s, m, depth)
	case .Option:
		elem := [1]base.Type_Id{base.Type_Id(s.tp.a.items[u32(head_ty)])}
		if !specialize_ctor_matrix(s, m, 0, nil, depth) {
			return false
		}
		return specialize_ctor_matrix(s, m, 1, elem[:], depth)
	case .Variant:
		return check_variant_exhaustive(s, m, head_ty, depth)
	case .Distinct:
		def_id := Type_Def_Id(s.tp.a.items[u32(head_ty)])
		inner := [1]base.Type_Id{s.type_defs.items[u32(def_id)].underlying_type}
		return specialize_ctor_matrix(s, m, 0, inner[:], depth)
	case .Tuple:
		return check_tuple_exhaustive(s, m, head_ty, depth)
	case .List:
		return check_list_exhaustive(s, m, depth)
	case .Record:
		return check_record_exhaustive(s, m, head_ty, depth)
	case .Invalid, .Prim_Int, .Prim_Float, .Prim_String, .Prim_Bytes, .Int_Lit_Poly, .Var,
		.Link, .Gen, .Rigid, .App, .Fn, .Vector, .Map, .Ref, .Range, .Handler, .Error_Union,
		.Fail_Set, .Fiber, .Channel, .Semaphore, .Opaque_Extern:
		return check_default_matrix(s, m, depth)
	}
	unreachable()
}

@(private = "file")
check_default_matrix_or_unit :: proc(s: ^Sema, m: ^Pat_Matrix, depth: u32) -> bool {
	sub: Pat_Matrix
	sub.cols = m.cols - 1
	buf_init(&sub.rows, 256)
	buf_init(&sub.cells, MAX_MATCH_MATRIX_CELLS)
	defer pm_destroy(s, &sub)
	for r_start in buf_slice(&m.rows) {
		head := m.cells.items[r_start]
		tail := m.cells.items[r_start + 1:r_start + m.cols]
		if pat_is_wildcard(s, head.pat) || ast.ast_get_kind(s.ast_mod, head.pat) == .Pat_Unit {
			_ = expand_row_ors(s, &sub, tail, depth + 1)
		}
	}
	return is_matrix_exhaustive(s, &sub, depth + 1)
}

@(private = "file")
check_record_exhaustive :: proc(
	s: ^Sema,
	m: ^Pat_Matrix,
	head_ty: base.Type_Id,
	depth: u32,
) -> bool {
	row_id := resolve_row_root(&s.tp, base.Row_Id(s.tp.a.items[u32(head_ty)]))
	entries := get_row_entries(&s.tp, row_id)
	sub: Pat_Matrix
	sub.cols = u32(len(entries)) + m.cols - 1
	buf_init(&sub.rows, 256)
	buf_init(&sub.cells, MAX_MATCH_MATRIX_CELLS)
	defer pm_destroy(s, &sub)
	tmp: Dyn_Buf(Pat_Col)
	buf_init(&tmp, 256)
	defer buf_destroy(&tmp, s.scratch_alloc)
	for r_start in buf_slice(&m.rows) {
		head := m.cells.items[r_start]
		tail := m.cells.items[r_start + 1:r_start + m.cols]
		buf_clear(&tmp)
		rec_pat := head.pat
		if rec_pat != base.INVALID_NODE && ast.ast_get_kind(s.ast_mod, rec_pat) == .Pat_Ctor &&
			s.node_res[u32(rec_pat)].kind == .Named_Record_Ctor {
			cd := ast.ast_get_data(s.ast_mod, rec_pat)
			citems := ast.ast_get_extra_slice(s.ast_mod, cd.a, cd.b)
			rec_pat = base.Node_Id(citems[1]) if len(citems) >= 2 else base.INVALID_NODE
		}
		if pat_is_wildcard(s, rec_pat) {
			for e in entries {
				_, _ = buf_push(&tmp, s.scratch_alloc, Pat_Col{pat = base.INVALID_NODE, ty = e.payload})
			}
		} else if ast.ast_get_kind(s.ast_mod, rec_pat) == .Pat_Record {
			d := ast.ast_get_data(s.ast_mod, rec_pat)
			items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
			for e in entries {
				sp := find_named_pat_sub(s, items, e.label_sym)
				_, _ = buf_push(&tmp, s.scratch_alloc, Pat_Col{pat = sp, ty = e.payload})
			}
		} else {
			continue
		}
		_, _ = buf_push_slice(&tmp, s.scratch_alloc, tail)
		_ = expand_row_ors(s, &sub, buf_slice(&tmp), depth + 1)
	}
	return is_matrix_exhaustive(s, &sub, depth + 1)
}

check_match_exhaustiveness :: proc(
	s: ^Sema,
	match_node: base.Node_Id,
	scrut_ty: base.Type_Id,
	arm_nodes: []u32,
) {
	m: Pat_Matrix
	m.cols = 1
	buf_init(&m.rows, 256)
	buf_init(&m.cells, MAX_MATCH_MATRIX_CELLS)
	defer pm_destroy(s, &m)
	for raw in arm_nodes {
		arm := base.Node_Id(raw)
		flags := ast.ast_get_flags(s.ast_mod, arm)
		if .Has_Guard in flags {
			continue
		}
		pat := base.Node_Id(ast.ast_get_data(s.ast_mod, arm).a)
		_ = expand_or_into_matrix(s, &m, pat, scrut_ty, nil, 0)
	}
	if !is_matrix_exhaustive(s, &m, 0) {
		emit_sema_error(
			s,
			.E0043_Non_Exhaustive_Match,
			ast.ast_get_span(s.ast_mod, match_node),
			"non-exhaustive match expression",
		)
	}
}

pat_is_irrefutable :: proc(s: ^Sema, pat: base.Node_Id, ty: base.Type_Id) -> bool {
	m: Pat_Matrix
	m.cols = 1
	buf_init(&m.rows, 32)
	buf_init(&m.cells, 1024)
	defer pm_destroy(s, &m)
	_ = expand_or_into_matrix(s, &m, pat, ty, nil, 0)
	return is_matrix_exhaustive(s, &m, 0)
}
