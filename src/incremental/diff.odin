package incremental

import "core:hash/xxhash"
import "core:mem"
import "exp:ast"
import "exp:base"
import "exp:lexer"
import "exp:parser"
import "exp:sema"

Authority_Change_Kind :: enum u8 {
	Added,
	Removed,
	Signature_Changed,
	Effect_Added,
	Effect_Removed,
	Error_Added,
	Error_Removed,
}

Authority_Diff :: struct {
	symbol:  string,
	kind:    Authority_Change_Kind,
	old_sig: string,
	new_sig: string,
}

@(private = "package")
Error_Ctor_Item :: struct {
	type_name: string,
	ctor_name: string,
	has_ctor:  bool,
}

@(private = "package")
Export_Snap :: struct {
	entry:         Decl_Sig_Entry,
	base_sig_text: string,
	effects:       []string,
	errors:        []Error_Ctor_Item,
}

@(private = "file")
Canon_Constraint :: struct {
	var_idx:  u32,
	abil_def: sema.Abil_Def_Id,
}

@(private = "file")
Canon_Fmt :: struct {
	s:           ^sema.Sema,
	out:         ^base.Byte_Builder,
	scratch:     mem.Allocator,
	ty_vars:     sema.Dyn_Buf(u64),
	rec_rows:    sema.Dyn_Buf(u64),
	eff_rows:    sema.Dyn_Buf(u64),
	constraints: sema.Dyn_Buf(Canon_Constraint),
}

@(private = "file")
DIFF_TEMP_ARENA_BYTES :: uint(16 * 1024 * 1024)

@(private = "package")
inc_clone_str :: proc(alloc: mem.Allocator, text: string) -> (string, bool) {
	if len(text) == 0 {
		return "", true
	}
	n, ok_n := base.int_to_u32(len(text))
	if !ok_n {
		return "", false
	}
	buf, ok := inc_alloc_zero_slice(alloc, u8, n)
	if !ok {
		return "", false
	}
	copy(buf, text)
	return string(buf), true
}

@(private = "package")
inc_free_str :: proc(alloc: mem.Allocator, text: string) {
	if len(text) > 0 && alloc.procedure != nil {
		raw := transmute([]u8)text
		mem.free_with_size(raw_data(raw), len(raw), alloc)
	}
}

@(private = "file")
canon_fmt_init :: proc(
	f: ^Canon_Fmt,
	s: ^sema.Sema,
	out: ^base.Byte_Builder,
	scratch: mem.Allocator,
) {
	f^ = Canon_Fmt{s = s, out = out, scratch = scratch}
	sema.buf_init(&f.ty_vars, 64)
	sema.buf_init(&f.rec_rows, 32)
	sema.buf_init(&f.eff_rows, 32)
	sema.buf_init(&f.constraints, 64)
}

@(private = "file")
canon_fmt_destroy :: proc(f: ^Canon_Fmt) {
	sema.buf_destroy(&f.ty_vars, f.scratch)
	sema.buf_destroy(&f.rec_rows, f.scratch)
	sema.buf_destroy(&f.eff_rows, f.scratch)
	sema.buf_destroy(&f.constraints, f.scratch)
}

@(private = "file")
canon_intern_var :: proc(f: ^Canon_Fmt, buf: ^sema.Dyn_Buf(u64), key: u64) -> u32 {
	for existing, i in sema.buf_slice(buf) {
		if existing == key {
			return u32(i)
		}
	}
	idx, ok := sema.buf_push(buf, f.scratch, key)
	return idx if ok else 0
}

@(private = "file")
canon_record_var_abils :: proc(f: ^Canon_Fmt, ty: base.Type_Id, var_idx: u32) {
	cur := sema.tp_get_var_abil_head(&f.s.tp, ty)
	for cur != 0 {
		abil := f.s.tp.var_abils.items[cur].abil_def
		dup := false
		for existing in sema.buf_slice(&f.constraints) {
			if existing.var_idx == var_idx && existing.abil_def == abil {
				dup = true
				break
			}
		}
		if !dup {
			_, _ = sema.buf_push(&f.constraints, f.scratch, Canon_Constraint{
				var_idx  = var_idx,
				abil_def = abil,
			})
		}
		cur = f.s.tp.var_abils.items[cur].next
	}
}

@(private = "file")
canon_push_ty_var :: proc(out: ^base.Byte_Builder, idx: u32) -> bool {
	if idx < 26 {
		return base.push_byte(out, byte('a' + idx))
	}
	return base.push_byte(out, 't') && base.push_u64(out, u64(idx - 26))
}

@(private = "file")
canon_push_row_var :: proc(out: ^base.Byte_Builder, prefix: byte, idx: u32) -> bool {
	if idx == 0 {
		return base.push_byte(out, prefix)
	}
	return base.push_byte(out, prefix) && base.push_u64(out, u64(idx))
}

@(private = "file")
fail_set_active_mask :: proc(s: ^sema.Sema, cs_id: sema.Ctor_Set_Id) -> u64 {
	root := sema.resolve_ctor_set_root(&s.tp, cs_id)
	if root == sema.INVALID_CTOR_SET || u32(root) >= s.tp.ctor_sets.count {
		return 0
	}
	cs := s.tp.ctor_sets.items[u32(root)]
	switch cs.kind {
	case .Const, .Var:
		return cs.lower
	case .Gen, .Rigid:
		return cs.lower if cs.lower != 0 else cs.upper
	case .Link:
		return cs.lower
	}
	unreachable()
}

@(private = "file")
canon_fmt_fail_set :: proc(f: ^Canon_Fmt, ty: base.Type_Id, depth: u32) -> bool {
	s := f.s
	idx := u32(ty)
	err_ty := sema.resolve_type_root(&s.tp, base.Type_Id(s.tp.a.items[idx]))
	cs_id := sema.Ctor_Set_Id(s.tp.b.items[idx])
	mask := fail_set_active_mask(s, cs_id)
	if err_ty == base.INVALID_TYPE {
		return base.push_string(f.out, "Unit")
	}
	e_idx := u32(err_ty)
	if s.tp.kinds.items[e_idx] != .Variant {
		return canon_fmt_type(f, err_ty, depth + 1)
	}
	td := s.type_defs.items[s.tp.a.items[e_idx]]
	ok := base.push_string(f.out, sema.get_sym_text(s, td.name))
	if mask == 0 || td.ctors_len == 0 {
		return ok
	}
	ok = ok && base.push_byte(f.out, '[')
	printed: u32 = 0
	for c := u32(0); c < u32(td.ctors_len); c += 1 {
		cd := s.ctor_defs.items[td.ctors_start + c]
		if cd.tag < 64 && (mask & (u64(1) << u64(cd.tag))) != 0 {
			if printed > 0 {
				ok = ok && base.push_string(f.out, " | ")
			}
			ok = ok && base.push_string(f.out, sema.get_sym_text(s, cd.name))
			printed += 1
		}
	}
	return ok && base.push_byte(f.out, ']')
}

@(private = "file")
canon_fmt_type_args :: proc(f: ^Canon_Fmt, args: []base.Type_Id, depth: u32) -> bool {
	if len(args) == 0 {
		return true
	}
	ok := base.push_byte(f.out, '<')
	for arg, i in args {
		if i > 0 {
			ok = ok && base.push_string(f.out, ", ")
		}
		ok = ok && canon_fmt_type(f, arg, depth + 1)
	}
	return ok && base.push_byte(f.out, '>')
}

@(private = "file")
canon_fmt_record :: proc(f: ^Canon_Fmt, ty: base.Type_Id, depth: u32) -> bool {
	s := f.s
	idx := u32(ty)
	if s.tp.b.items[idx] != 0 {
		td := s.type_defs.items[s.tp.b.items[idx]]
		return base.push_string(f.out, sema.get_sym_text(s, td.name))
	}
	row_id := sema.resolve_row_root(&s.tp, base.Row_Id(s.tp.a.items[idx]))
	entries: sema.Dyn_Buf(sema.Row_Entry)
	sema.buf_init(&entries, 64)
	defer sema.buf_destroy(&entries, f.scratch)
	tail, _, _ := sema.flatten_row(&s.uc, row_id, &entries)
	ok := base.push_byte(f.out, '{')
	es := sema.buf_slice(&entries)
	if len(es) > 0 {
		ok = ok && base.push_byte(f.out, ' ')
		for e, i in es {
			if i > 0 {
				ok = ok && base.push_string(f.out, ", ")
			}
			ok = ok && base.push_string(f.out, sema.get_sym_text(s, e.label_sym))
			ok = ok && base.push_string(f.out, ": ")
			ok = ok && canon_fmt_type(f, e.payload, depth + 1)
		}
	}
	tail_rd := s.tp.row_descs.items[u32(tail)]
	if tail_rd.kind == .Var || tail_rd.kind == .Gen || tail_rd.kind == .Rigid {
		t_id := tail_rd.entries_start if tail_rd.kind == .Gen else u32(tail)
		key := (u64(tail_rd.kind) << 32) | u64(t_id)
		ridx := canon_intern_var(f, &f.rec_rows, key)
		ok = ok && base.push_string(f.out, " | ")
		ok = ok && canon_push_row_var(f.out, 'r', ridx)
		ok = ok && base.push_byte(f.out, ' ')
	} else if len(es) > 0 {
		ok = ok && base.push_byte(f.out, ' ')
	}
	return ok && base.push_byte(f.out, '}')
}

@(private = "file")
row_tail_is_open_var :: proc(s: ^sema.Sema, tail: base.Row_Id) -> bool {
	if tail == base.INVALID_ROW {
		return false
	}
	rd := s.tp.row_descs.items[u32(tail)]
	return rd.kind == .Var || rd.kind == .Gen || rd.kind == .Rigid
}

@(private = "file")
canon_fmt_eff_and_err_rows :: proc(
	f: ^Canon_Fmt,
	eff_row: base.Row_Id,
	err_row: base.Row_Id,
	depth: u32,
) -> bool {
	s := f.s
	eff_es, err_es: sema.Dyn_Buf(sema.Row_Entry)
	sema.buf_init(&eff_es, 32)
	sema.buf_init(&err_es, 32)
	defer sema.buf_destroy(&eff_es, f.scratch)
	defer sema.buf_destroy(&err_es, f.scratch)
	eff_tail := sema.ROW_EMPTY_EFF
	if eff_row != base.INVALID_ROW {
		eff_tail, _, _ = sema.flatten_row(&s.uc, eff_row, &eff_es)
	}
	if err_row != base.INVALID_ROW {
		_, _, _ = sema.flatten_row(&s.uc, err_row, &err_es)
	}
	active_err_cnt: u32 = 0
	for e in sema.buf_slice(&err_es) {
		pt := sema.resolve_type_root(&s.tp, e.payload)
		if pt != base.INVALID_TYPE && s.tp.kinds.items[u32(pt)] == .Fail_Set {
			if fail_set_active_mask(s, sema.Ctor_Set_Id(s.tp.b.items[u32(pt)])) != 0 {
				active_err_cnt += 1
			}
		}
	}
	has_tail := row_tail_is_open_var(s, eff_tail)
	if eff_es.count == 0 && active_err_cnt == 0 && !has_tail {
		return true
	}
	ok := base.push_string(f.out, " ! {")
	printed: u32 = 0
	for e in sema.buf_slice(&eff_es) {
		if printed > 0 {
			ok = ok && base.push_string(f.out, ", ")
		}
		ok = ok && base.push_string(f.out, sema.get_sym_text(s, e.label_sym))
		if sema.resolve_lin_root(&s.tp, e.lin) == sema.LIN_ONE {
			ok = ok && base.push_string(f.out, "\xc2\xb9")
		}
		printed += 1
	}
	for e in sema.buf_slice(&err_es) {
		pt := sema.resolve_type_root(&s.tp, e.payload)
		if pt == base.INVALID_TYPE || s.tp.kinds.items[u32(pt)] != .Fail_Set {
			continue
		}
		if fail_set_active_mask(s, sema.Ctor_Set_Id(s.tp.b.items[u32(pt)])) == 0 {
			continue
		}
		if printed > 0 {
			ok = ok && base.push_string(f.out, ", ")
		}
		ok = ok && base.push_string(f.out, "Fail<") && canon_fmt_fail_set(f, pt, depth + 1) &&
			base.push_byte(f.out, '>')
		printed += 1
	}
	if has_tail {
		tail_rd := s.tp.row_descs.items[u32(eff_tail)]
		t_id := tail_rd.entries_start if tail_rd.kind == .Gen else u32(eff_tail)
		key := (u64(tail_rd.kind) << 32) | u64(t_id)
		eidx := canon_intern_var(f, &f.eff_rows, key)
		ok = ok && base.push_string(f.out, " | ") && canon_push_row_var(f.out, 'e', eidx)
	}
	return ok && base.push_byte(f.out, '}')
}

@(private = "file")
canon_fmt_fn :: proc(f: ^Canon_Fmt, ty: base.Type_Id, depth: u32, include_effs: bool) -> bool {
	s := f.s
	fd := sema.get_fn_desc(&s.tp, ty)
	params := sema.get_fn_params(&s.tp, fd)
	ok := base.push_byte(f.out, '(')
	for p, i in params {
		if i > 0 {
			ok = ok && base.push_string(f.out, ", ")
		}
		ok = ok && canon_fmt_type(f, p, depth + 1)
	}
	ok = ok && base.push_string(f.out, ") -> ")
	ok = ok && canon_fmt_type(f, fd.ret_type, depth + 1)
	if include_effs {
		ok = ok && canon_fmt_eff_and_err_rows(f, fd.effect_row, fd.error_row, depth + 1)
	}
	return ok
}

@(private = "file")
canon_fmt_generic_unary :: proc(
	f: ^Canon_Fmt,
	prefix: string,
	inner: base.Type_Id,
	depth: u32,
) -> bool {
	return base.push_string(f.out, prefix) &&
		canon_fmt_type(f, inner, depth + 1) && base.push_byte(f.out, '>')
}

@(private = "file")
canon_fmt_compound :: proc(f: ^Canon_Fmt, ty: base.Type_Id, k: sema.Type_Kind, depth: u32) -> bool {
	s := f.s
	idx := u32(ty)
	inner := base.Type_Id(s.tp.a.items[idx])
	switch k {
	case .Fn:
		return canon_fmt_fn(f, ty, depth, true)
	case .Tuple:
		ok := base.push_byte(f.out, '(')
		for e, i in sema.get_tuple_elems(&s.tp, ty) {
			if i > 0 {
				ok = ok && base.push_string(f.out, ", ")
			}
			ok = ok && canon_fmt_type(f, e, depth + 1)
		}
		return ok && base.push_byte(f.out, ')')
	case .Record:
		return canon_fmt_record(f, ty, depth)
	case .Variant, .Distinct, .Opaque_Extern:
		td := s.type_defs.items[s.tp.a.items[idx]]
		ok := base.push_string(f.out, sema.get_sym_text(s, td.name))
		if k == .Variant {
			ok = ok && canon_fmt_type_args(f, sema.get_nominal_args(&s.tp, ty), depth + 1)
		}
		return ok
	case .Option:
		return canon_fmt_generic_unary(f, "Option<", inner, depth)
	case .List:
		return canon_fmt_generic_unary(f, "List<", inner, depth)
	case .Vector:
		return canon_fmt_generic_unary(f, "Vector<", inner, depth)
	case .Ref:
		return canon_fmt_generic_unary(f, "Ref<", inner, depth)
	case .Fiber:
		return canon_fmt_generic_unary(f, "Fiber<", inner, depth)
	case .Channel:
		return canon_fmt_generic_unary(f, "Channel<", inner, depth)
	case .Map:
		return base.push_string(f.out, "Map<") && canon_fmt_type(f, inner, depth + 1) &&
			base.push_string(f.out, ", ") &&
			canon_fmt_type(f, base.Type_Id(s.tp.b.items[idx]), depth + 1) &&
			base.push_byte(f.out, '>')
	case .Handler:
		ed := s.eff_defs.items[s.tp.a.items[idx]]
		ok := base.push_string(f.out, "Handler<") &&
			base.push_string(f.out, sema.get_sym_text(s, ed.name))
		ok = ok && canon_fmt_type_args(f, sema.get_handler_args(&s.tp, ty), depth + 1)
		return ok && base.push_byte(f.out, '>')
	case .Fail_Set:
		return canon_fmt_fail_set(f, ty, depth)
	case .Error_Union:
		return base.push_string(f.out, "Error")
	case .App:
		return base.push_string(f.out, "Unit")
	case .Invalid, .Prim_Unit, .Prim_Never, .Prim_Bool, .Prim_Int, .Prim_Float, .Prim_String,
		.Prim_Bytes, .Int_Lit_Poly, .Var, .Link, .Gen, .Rigid, .Range, .Semaphore:
		unreachable()
	}
	unreachable()
}

@(private = "file")
canon_fmt_type :: proc(f: ^Canon_Fmt, raw_ty: base.Type_Id, depth: u32) -> bool {
	if raw_ty == base.INVALID_TYPE || depth >= 64 {
		return base.push_string(f.out, "Unit")
	}
	s := f.s
	ty := sema.resolve_type_root(&s.tp, raw_ty)
	idx := u32(ty)
	k := s.tp.kinds.items[idx]
	switch k {
	case .Invalid, .Prim_Unit:
		return base.push_string(f.out, "Unit")
	case .Prim_Never:
		return base.push_string(f.out, "Never")
	case .Prim_Bool:
		return base.push_string(f.out, "Bool")
	case .Prim_Int, .Int_Lit_Poly:
		return base.push_string(f.out, "Int")
	case .Prim_Float:
		return base.push_string(f.out, "Float")
	case .Prim_String:
		return base.push_string(f.out, "String")
	case .Prim_Bytes:
		return base.push_string(f.out, "Bytes")
	case .Range:
		return base.push_string(f.out, "Range")
	case .Semaphore:
		return base.push_string(f.out, "Semaphore")
	case .Var, .Gen, .Rigid:
		key := (u64(k) << 32) | u64(s.tp.a.items[idx] if k == .Gen else idx)
		vidx := canon_intern_var(f, &f.ty_vars, key)
		canon_record_var_abils(f, ty, vidx)
		return canon_push_ty_var(f.out, vidx)
	case .Link:
		return canon_fmt_type(f, base.Type_Id(s.tp.a.items[idx]), depth + 1)
	case .App, .Fn, .Tuple, .Record, .Variant, .Distinct, .Option, .List, .Vector, .Map, .Ref,
		.Handler, .Error_Union, .Fail_Set, .Fiber, .Channel, .Opaque_Extern:
		return canon_fmt_compound(f, ty, k, depth)
	}
	unreachable()
}

@(private = "file")
canon_fmt_where_clauses :: proc(f: ^Canon_Fmt) -> bool {
	cs := sema.buf_slice(&f.constraints)
	if len(cs) == 0 {
		return true
	}
	ok := base.push_string(f.out, " where ")
	for c, i in cs {
		if i > 0 {
			ok = ok && base.push_string(f.out, ", ")
		}
		ok = ok && canon_push_ty_var(f.out, c.var_idx) && base.push_string(f.out, ": ") &&
			base.push_string(f.out, sema.get_sym_text(f.s, f.s.abil_defs.items[u32(c.abil_def)].name))
	}
	return ok
}

@(private = "file")
format_fn_sig_ex :: proc(
	s: ^sema.Sema,
	fd: sema.Fn_Def,
	out: ^base.Byte_Builder,
	scratch: mem.Allocator,
	include_effs: bool,
) -> bool {
	f: Canon_Fmt
	canon_fmt_init(&f, s, out, scratch)
	defer canon_fmt_destroy(&f)
	ok := base.push_string(out, "fn ")
	if fd.recv_type_name != base.INVALID_STR {
		ok = ok && base.push_string(out, sema.get_sym_text(s, fd.recv_type_name)) &&
			base.push_byte(out, '.')
	}
	ok = ok && base.push_string(out, sema.get_sym_text(s, fd.name)) &&
		base.push_string(out, " : ")
	rfn := sema.resolve_type_root(&s.tp, fd.fn_type)
	if rfn != base.INVALID_TYPE && s.tp.kinds.items[u32(rfn)] == .Fn {
		ok = ok && canon_fmt_fn(&f, rfn, 0, include_effs)
	} else {
		ok = ok && canon_fmt_type(&f, fd.fn_type, 0)
	}
	return ok && canon_fmt_where_clauses(&f)
}

@(private = "file")
sort_strings :: proc(items: []string) {
	for i := 1; i < len(items); i += 1 {
		key := items[i]
		j := i - 1
		for j >= 0 && items[j] > key {
			items[j + 1] = items[j]
			j -= 1
		}
		items[j + 1] = key
	}
}

@(private = "file")
compare_error_items :: proc(a: Error_Ctor_Item, b: Error_Ctor_Item) -> int {
	if a.type_name < b.type_name {
		return -1
	}
	if a.type_name > b.type_name {
		return 1
	}
	if a.ctor_name < b.ctor_name {
		return -1
	}
	if a.ctor_name > b.ctor_name {
		return 1
	}
	return 0
}

@(private = "file")
sort_error_items :: proc(items: []Error_Ctor_Item) {
	for i := 1; i < len(items); i += 1 {
		key := items[i]
		j := i - 1
		for j >= 0 && compare_error_items(items[j], key) > 0 {
			items[j + 1] = items[j]
			j -= 1
		}
		items[j + 1] = key
	}
}

@(private = "file")
collect_row_effects :: proc(
	s: ^sema.Sema,
	eff_row: base.Row_Id,
	out_alloc: mem.Allocator,
	scratch: mem.Allocator,
) -> ([]string, string, bool) {
	if eff_row == base.INVALID_ROW {
		return nil, "", true
	}
	es: sema.Dyn_Buf(sema.Row_Entry)
	sema.buf_init(&es, 32)
	defer sema.buf_destroy(&es, scratch)
	tail, _, _ := sema.flatten_row(&s.uc, eff_row, &es)
	has_tail := row_tail_is_open_var(s, tail)
	total := es.count + (1 if has_tail else 0)
	if total == 0 {
		return nil, "", true
	}
	items, ok := inc_alloc_zero_slice(out_alloc, string, total)
	if !ok {
		return nil, "", false
	}
	tmp: base.Byte_Builder
	base.builder_init(&tmp, scratch)
	defer base.builder_destroy(&tmp)
	pos: u32 = 0
	for e in sema.buf_slice(&es) {
		base.reset(&tmp)
		_ = base.push_string(&tmp, sema.get_sym_text(s, e.label_sym))
		if sema.resolve_lin_root(&s.tp, e.lin) == sema.LIN_ONE {
			_ = base.push_string(&tmp, "\xc2\xb9")
		}
		cloned, cok := inc_clone_str(out_alloc, base.get_builder_string(&tmp))
		if !cok {
			return nil, "", false
		}
		items[pos] = cloned
		pos += 1
	}
	if has_tail {
		cloned, cok := inc_clone_str(out_alloc, "| e")
		if !cok {
			return nil, "", false
		}
		items[pos] = cloned
		pos += 1
	}
	sort_strings(items[:pos])
	base.reset(&tmp)
	_ = format_effect_list(items[:pos], &tmp)
	summary, sok := inc_clone_str(out_alloc, base.get_builder_string(&tmp))
	return items[:pos], summary, sok
}

@(private = "file")
format_effect_list :: proc(effects: []string, out: ^base.Byte_Builder) -> bool {
	if len(effects) == 0 {
		return true
	}
	ok := base.push_string(out, "! {")
	for eff, i in effects {
		if i > 0 {
			ok = ok && base.push_string(out, ", ")
		}
		ok = ok && base.push_string(out, eff)
	}
	return ok && base.push_byte(out, '}')
}

@(private = "file")
format_error_item_list :: proc(items: []Error_Ctor_Item, out: ^base.Byte_Builder) -> bool {
	if len(items) == 0 {
		return true
	}
	ok := true
	i := 0
	first_group := true
	for i < len(items) {
		tname := items[i].type_name
		if !first_group {
			ok = ok && base.push_string(out, ", ")
		}
		first_group = false
		ok = ok && base.push_string(out, "Fail<") && base.push_string(out, tname)
		if items[i].has_ctor {
			ok = ok && base.push_byte(out, '[')
			first_ctor := true
			for i < len(items) && items[i].type_name == tname && items[i].has_ctor {
				if !first_ctor {
					ok = ok && base.push_string(out, " | ")
				}
				first_ctor = false
				ok = ok && base.push_string(out, items[i].ctor_name)
				i += 1
			}
			ok = ok && base.push_byte(out, ']')
		} else {
			i += 1
		}
		ok = ok && base.push_byte(out, '>')
	}
	return ok
}

@(private = "file")
append_fail_entry_ctors :: proc(
	s: ^sema.Sema,
	e: sema.Row_Entry,
	buf: ^sema.Dyn_Buf(Error_Ctor_Item),
	scratch: mem.Allocator,
) {
	pt := sema.resolve_type_root(&s.tp, e.payload)
	if pt == base.INVALID_TYPE || s.tp.kinds.items[u32(pt)] != .Fail_Set {
		return
	}
	mask := fail_set_active_mask(s, sema.Ctor_Set_Id(s.tp.b.items[u32(pt)]))
	if mask == 0 {
		return
	}
	err_ty := sema.resolve_type_root(&s.tp, base.Type_Id(s.tp.a.items[u32(pt)]))
	if err_ty != base.INVALID_TYPE && s.tp.kinds.items[u32(err_ty)] == .Variant {
		td := s.type_defs.items[s.tp.a.items[u32(err_ty)]]
		tname := sema.get_sym_text(s, td.name)
		for c := u32(0); c < u32(td.ctors_len); c += 1 {
			cd := s.ctor_defs.items[td.ctors_start + c]
			if cd.tag < 64 && (mask & (u64(1) << u64(cd.tag))) != 0 {
				_, _ = sema.buf_push(buf, scratch, Error_Ctor_Item{
					type_name = tname,
					ctor_name = sema.get_sym_text(s, cd.name),
					has_ctor  = true,
				})
			}
		}
		return
	}
	_, _ = sema.buf_push(buf, scratch, Error_Ctor_Item{
		type_name = sema.get_sym_text(s, e.label_sym),
		has_ctor  = false,
	})
}

@(private = "file")
collect_row_errors :: proc(
	s: ^sema.Sema,
	err_row: base.Row_Id,
	out_alloc: mem.Allocator,
	scratch: mem.Allocator,
) -> ([]Error_Ctor_Item, string, bool) {
	if err_row == base.INVALID_ROW {
		return nil, "", true
	}
	es: sema.Dyn_Buf(sema.Row_Entry)
	sema.buf_init(&es, 32)
	defer sema.buf_destroy(&es, scratch)
	_, _, _ = sema.flatten_row(&s.uc, err_row, &es)
	buf: sema.Dyn_Buf(Error_Ctor_Item)
	sema.buf_init(&buf, 256)
	defer sema.buf_destroy(&buf, scratch)
	for e in sema.buf_slice(&es) {
		append_fail_entry_ctors(s, e, &buf, scratch)
	}
	if buf.count == 0 {
		return nil, "", true
	}
	sort_error_items(sema.buf_slice(&buf))
	out_items, ok := inc_alloc_zero_slice(out_alloc, Error_Ctor_Item, buf.count)
	if !ok {
		return nil, "", false
	}
	pos: u32 = 0
	for item in sema.buf_slice(&buf) {
		if pos > 0 && compare_error_items(out_items[pos - 1], item) == 0 {
			continue
		}
		tn, ok0 := inc_clone_str(out_alloc, item.type_name)
		cn, ok1 := inc_clone_str(out_alloc, item.ctor_name)
		if !(ok0 && ok1) {
			return nil, "", false
		}
		out_items[pos] = Error_Ctor_Item{type_name = tn, ctor_name = cn, has_ctor = item.has_ctor}
		pos += 1
	}
	tmp: base.Byte_Builder
	base.builder_init(&tmp, scratch)
	defer base.builder_destroy(&tmp)
	_ = format_error_item_list(out_items[:pos], &tmp)
	summary, sok := inc_clone_str(out_alloc, base.get_builder_string(&tmp))
	return out_items[:pos], summary, sok
}

@(private = "file")
fn_has_specializable_template :: proc(s: ^sema.Sema, fd: sema.Fn_Def) -> bool {
	if .Inline_Blocks in fd.attrs {
		return true
	}
	if fd.fn_type == base.INVALID_TYPE {
		return false
	}
	ft := sema.resolve_type_root(&s.tp, fd.fn_type)
	if s.tp.kinds.items[u32(ft)] != .Fn {
		return false
	}
	fdesc := sema.get_fn_desc(&s.tp, ft)
	eff_es, err_es: sema.Dyn_Buf(sema.Row_Entry)
	sema.buf_init(&eff_es, 16)
	sema.buf_init(&err_es, 16)
	defer sema.buf_destroy(&eff_es, s.scratch_alloc)
	defer sema.buf_destroy(&err_es, s.scratch_alloc)
	if fdesc.effect_row != base.INVALID_ROW {
		t, _, _ := sema.flatten_row(&s.uc, fdesc.effect_row, &eff_es)
		if row_tail_is_open_var(s, t) {
			return true
		}
	}
	if fdesc.error_row != base.INVALID_ROW {
		t, _, _ := sema.flatten_row(&s.uc, fdesc.error_row, &err_es)
		if row_tail_is_open_var(s, t) {
			return true
		}
	}
	for i := u32(0); i < u32(fd.params_len); i += 1 {
		lsym := s.fn_param_locals.items[fd.params_start + i]
		loc := s.locals.items[u32(lsym)]
		pty := sema.resolve_type_root(&s.tp, loc.type_id)
		if s.tp.kinds.items[u32(pty)] == .Fn && loc.esc_node != sema.INVALID_ESC_NODE &&
			s.esc_modes.items[u32(loc.esc_node)] == .Second_Class {
			return true
		}
	}
	return false
}

@(private = "file")
hash_ast_subtree_u64 :: proc(s: ^sema.Sema, root: base.Node_Id, scratch: mem.Allocator) -> u64 {
	if root == base.INVALID_NODE {
		return 0
	}
	stack, ok := inc_alloc_zero_slice(scratch, base.Node_Id, base.MAX_NESTING_DEPTH * 4)
	if !ok {
		return 0
	}
	defer inc_free_slice(scratch, stack)
	bb: base.Byte_Builder
	base.builder_init(&bb, scratch)
	defer base.builder_destroy(&bb)
	sp: u32 = 1
	stack[0] = root
	for sp > 0 {
		sp -= 1
		cur := stack[sp]
		if cur == base.INVALID_NODE {
			continue
		}
		k := ast.ast_get_kind(s.ast_mod, cur)
		_ = base.push_u64(&bb, u64(k))
		_ = base.push_byte(&bb, ':')
		if k == .Lit_Int {
			_ = base.push_i64(&bb, sema.get_ast_int_val(s, cur))
		} else if k == .Lit_String {
			_ = base.push_string(&bb, sema.get_ast_string_lit(s, cur))
		} else if k == .Ident_Lower || k == .Ident_Upper {
			sym := sema.map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, cur).a))
			_ = base.push_string(&bb, sema.get_sym_text(s, sym))
		}
		_ = base.push_byte(&bb, ';')
		sema.push_ast_children_for_scan(s.ast_mod, cur, stack, &sp)
	}
	b := base.get_bytes(&bb)
	return xxhash.XXH3_64(b) if len(b) > 0 else 0
}

@(private = "file")
compute_fn_sig_hash :: proc(
	s: ^sema.Sema,
	fd: sema.Fn_Def,
	sig_text: string,
	scratch: mem.Allocator,
) -> u64 {
	bb: base.Byte_Builder
	base.builder_init(&bb, scratch)
	defer base.builder_destroy(&bb)
	_ = base.push_string(&bb, sig_text)
	_ = base.push_byte(&bb, '|')
	_ = base.push_u64(&bb, u64(transmute(u8)fd.attrs))
	for i := u32(0); i < u32(fd.params_len); i += 1 {
		lsym := s.fn_param_locals.items[fd.params_start + i]
		loc := s.locals.items[u32(lsym)]
		esc: u8 = 0
		if loc.esc_node != sema.INVALID_ESC_NODE {
			esc = u8(s.esc_modes.items[u32(loc.esc_node)])
		}
		_ = base.push_byte(&bb, ',')
		_ = base.push_u64(&bb, u64(esc))
		_ = base.push_byte(&bb, 's' if loc.is_affine_sink else 'l')
	}
	b := base.get_bytes(&bb)
	return xxhash.XXH3_64(b) if len(b) > 0 else 0
}

@(private = "file")
extract_exported_fn_snaps :: proc(
	s: ^sema.Sema,
	snaps: ^sema.Dyn_Buf(Export_Snap),
	out_alloc: mem.Allocator,
	scratch: mem.Allocator,
) -> bool {
	sig_bb, base_bb, name_bb: base.Byte_Builder
	base.builder_init(&sig_bb, scratch)
	base.builder_init(&base_bb, scratch)
	base.builder_init(&name_bb, scratch)
	defer {
		base.builder_destroy(&sig_bb)
		base.builder_destroy(&base_bb)
		base.builder_destroy(&name_bb)
	}
	for i := u32(1); i < s.fn_defs.count; i += 1 {
		fd := s.fn_defs.items[i]
		if fd.is_imported || !fd.is_exported || fd.is_synth_default {
			continue
		}
		base.reset(&name_bb)
		if fd.recv_type_name != base.INVALID_STR {
			_ = base.push_string(&name_bb, sema.get_sym_text(s, fd.recv_type_name))
			_ = base.push_byte(&name_bb, '.')
		}
		_ = base.push_string(&name_bb, sema.get_sym_text(s, fd.name))
		base.reset(&sig_bb)
		base.reset(&base_bb)
		_ = format_fn_sig_ex(s, fd, &sig_bb, scratch, true)
		_ = format_fn_sig_ex(s, fd, &base_bb, scratch, false)
		eff_row, err_row := sema.ROW_EMPTY_EFF, sema.ROW_EMPTY_ERR
		rfn := sema.resolve_type_root(&s.tp, fd.fn_type)
		if rfn != base.INVALID_TYPE && s.tp.kinds.items[u32(rfn)] == .Fn {
			fdesc := sema.get_fn_desc(&s.tp, rfn)
			eff_row = fdesc.effect_row
			err_row = fdesc.error_row
		}
		effs, eff_sum, ok_e := collect_row_effects(s, eff_row, out_alloc, scratch)
		errs, err_sum, ok_r := collect_row_errors(s, err_row, out_alloc, scratch)
		nm, ok_n := inc_clone_str(out_alloc, base.get_builder_string(&name_bb))
		st, ok_s := inc_clone_str(out_alloc, base.get_builder_string(&sig_bb))
		bs, ok_b := inc_clone_str(out_alloc, base.get_builder_string(&base_bb))
		if !(ok_e && ok_r && ok_n && ok_s && ok_b) {
			return false
		}
		tpl_h: u64 = 0
		if fn_has_specializable_template(s, fd) {
			tpl_h = hash_ast_subtree_u64(s, fd.ast_node, scratch)
		}
		sig_h := compute_fn_sig_hash(s, fd, st, scratch)
		_, ok_p := sema.buf_push(snaps, out_alloc, Export_Snap{
			entry = Decl_Sig_Entry{
				name           = nm,
				sig_text       = st,
				sig_hash       = sig_h,
				template_hash  = tpl_h,
				is_exported    = true,
				effect_summary = eff_sum,
				error_summary  = err_sum,
			},
			base_sig_text = bs,
			effects       = effs,
			errors        = errs,
		})
		if !ok_p {
			return false
		}
	}
	return true
}

@(private = "file")
format_type_def_canon :: proc(
	s: ^sema.Sema,
	td: sema.Type_Def,
	out: ^base.Byte_Builder,
	scratch: mem.Allocator,
) {
	f: Canon_Fmt
	canon_fmt_init(&f, s, out, scratch)
	defer canon_fmt_destroy(&f)
	_ = base.push_string(out, "type ")
	_ = base.push_string(out, sema.get_sym_text(s, td.name))
	if td.is_affine {
		_ = base.push_string(out, " [affine]")
	}
	switch td.kind {
	case .Alias:
		_ = base.push_string(out, " = ")
		_ = canon_fmt_type(&f, td.underlying_type, 0)
	case .Distinct:
		_ = base.push_string(out, " = distinct ")
		_ = canon_fmt_type(&f, td.underlying_type, 0)
	case .Record, .Struct:
		_ = base.push_string(out, " struct { " if td.kind == .Struct else " { ")
		for fi := u32(0); fi < u32(td.fields_len); fi += 1 {
			if fi > 0 {
				_ = base.push_string(out, ", ")
			}
			fld := s.field_defs.items[td.fields_start + fi]
			_ = base.push_string(out, sema.get_sym_text(s, fld.name))
			_ = base.push_string(out, ": ")
			_ = canon_fmt_type(&f, fld.type_id, 0)
			if fld.has_default {
				_ = base.push_string(out, " = default")
			}
		}
		_ = base.push_string(out, " }")
	case .Variant:
		_ = base.push_string(out, " = ")
		for ci := u32(0); ci < u32(td.ctors_len); ci += 1 {
			if ci > 0 {
				_ = base.push_string(out, " | ")
			}
			cd := s.ctor_defs.items[td.ctors_start + ci]
			_ = base.push_string(out, sema.get_sym_text(s, cd.name))
			if cd.fields_len > 0 {
				_ = base.push_byte(out, '(')
				for fi := u32(0); fi < u32(cd.fields_len); fi += 1 {
					if fi > 0 {
						_ = base.push_string(out, ", ")
					}
					fld := s.field_defs.items[cd.fields_start + fi]
					if fld.name != base.INVALID_STR {
						_ = base.push_string(out, sema.get_sym_text(s, fld.name))
						_ = base.push_string(out, ": ")
					}
					_ = canon_fmt_type(&f, fld.type_id, 0)
				}
				_ = base.push_byte(out, ')')
			}
		}
	case .Opaque_Extern:
		_ = base.push_string(out, " [extern]")
	case .Invalid:
	}
}

@(private = "file")
extract_exported_bind_snaps :: proc(
	s: ^sema.Sema,
	snaps: ^sema.Dyn_Buf(Export_Snap),
	out_alloc: mem.Allocator,
	scratch: mem.Allocator,
	bb: ^base.Byte_Builder,
) -> bool {
	for i := u32(1); i < s.bind_defs.count; i += 1 {
		bd := s.bind_defs.items[i]
		if bd.is_imported || !bd.is_exported {
			continue
		}
		base.reset(bb)
		f: Canon_Fmt
		canon_fmt_init(&f, s, bb, scratch)
		_ = base.push_string(bb, "val ")
		_ = base.push_string(bb, sema.get_sym_text(s, bd.name))
		_ = base.push_string(bb, " : ")
		_ = canon_fmt_type(&f, bd.type_id, 0)
		canon_fmt_destroy(&f)
		nm, ok0 := inc_clone_str(out_alloc, sema.get_sym_text(s, bd.name))
		st, ok1 := inc_clone_str(out_alloc, base.get_builder_string(bb))
		if !(ok0 && ok1) {
			return false
		}
		_, ok_p := sema.buf_push(snaps, out_alloc, Export_Snap{
			entry = Decl_Sig_Entry{
				name        = nm,
				sig_text    = st,
				sig_hash    = xxhash.XXH3_64(transmute([]u8)st),
				is_exported = true,
			},
			base_sig_text = st,
		})
		if !ok_p {
			return false
		}
	}
	return true
}

@(private = "file")
extract_exported_type_and_bind_snaps :: proc(
	s: ^sema.Sema,
	snaps: ^sema.Dyn_Buf(Export_Snap),
	out_alloc: mem.Allocator,
	scratch: mem.Allocator,
) -> bool {
	bb: base.Byte_Builder
	base.builder_init(&bb, scratch)
	defer base.builder_destroy(&bb)
	for i := u32(1); i < s.type_defs.count; i += 1 {
		td := s.type_defs.items[i]
		if td.is_imported || td.is_builtin || !td.is_exported {
			continue
		}
		base.reset(&bb)
		format_type_def_canon(s, td, &bb, scratch)
		nm, ok0 := inc_clone_str(out_alloc, sema.get_sym_text(s, td.name))
		st, ok1 := inc_clone_str(out_alloc, base.get_builder_string(&bb))
		if !(ok0 && ok1) {
			return false
		}
		tpl_h: u64 = 0
		if td.kind == .Record || td.kind == .Struct {
			for fi := u32(0); fi < u32(td.fields_len); fi += 1 {
				fld := s.field_defs.items[td.fields_start + fi]
				if fld.has_default && fld.default_node != base.INVALID_NODE {
					tpl_h ~= hash_ast_subtree_u64(s, fld.default_node, scratch)
				}
			}
		}
		_, ok_p := sema.buf_push(snaps, out_alloc, Export_Snap{
			entry = Decl_Sig_Entry{
				name          = nm,
				sig_text      = st,
				sig_hash      = xxhash.XXH3_64(transmute([]u8)st),
				template_hash = tpl_h,
				is_exported   = true,
			},
			base_sig_text = st,
		})
		if !ok_p {
			return false
		}
	}
	return extract_exported_bind_snaps(s, snaps, out_alloc, scratch, &bb)
}

@(private = "file")
extract_exported_eff_and_hdl_snaps :: proc(
	s: ^sema.Sema,
	snaps: ^sema.Dyn_Buf(Export_Snap),
	out_alloc: mem.Allocator,
	scratch: mem.Allocator,
) -> bool {
	bb: base.Byte_Builder
	base.builder_init(&bb, scratch)
	defer base.builder_destroy(&bb)
	for i := u32(1); i < s.eff_defs.count; i += 1 {
		ed := s.eff_defs.items[i]
		if ed.is_imported || ed.is_builtin || !ed.is_exported {
			continue
		}
		base.reset(&bb)
		f: Canon_Fmt
		canon_fmt_init(&f, s, &bb, scratch)
		_ = base.push_string(&bb, "effect ")
		_ = base.push_string(&bb, sema.get_sym_text(s, ed.name))
		_ = base.push_string(&bb, " { ")
		for oi := u32(0); oi < u32(ed.ops_len); oi += 1 {
			if oi > 0 {
				_ = base.push_string(&bb, "; ")
			}
			op := s.eff_ops.items[ed.ops_start + oi]
			_ = base.push_string(&bb, sema.get_sym_text(s, op.name))
			_ = base.push_byte(&bb, '(')
			for pi := u32(0); pi < u32(op.params_len); pi += 1 {
				if pi > 0 {
					_ = base.push_string(&bb, ", ")
				}
				_ = canon_fmt_type(&f, s.eff_op_params.items[op.params_start + pi], 0)
			}
			_ = base.push_string(&bb, ") -> ")
			_ = canon_fmt_type(&f, op.ret_type, 0)
			_ = canon_fmt_eff_and_err_rows(&f, op.effect_row, op.error_row, 0)
		}
		_ = base.push_string(&bb, " }")
		canon_fmt_destroy(&f)
		nm, ok0 := inc_clone_str(out_alloc, sema.get_sym_text(s, ed.name))
		st, ok1 := inc_clone_str(out_alloc, base.get_builder_string(&bb))
		if !(ok0 && ok1) {
			return false
		}
		_, ok_p := sema.buf_push(snaps, out_alloc, Export_Snap{
			entry = Decl_Sig_Entry{
				name        = nm,
				sig_text    = st,
				sig_hash    = xxhash.XXH3_64(transmute([]u8)st),
				is_exported = true,
			},
			base_sig_text = st,
		})
		if !ok_p {
			return false
		}
	}
	return extract_exported_hdl_snaps(s, snaps, out_alloc, scratch, &bb)
}

@(private = "file")
extract_exported_hdl_snaps :: proc(
	s: ^sema.Sema,
	snaps: ^sema.Dyn_Buf(Export_Snap),
	out_alloc: mem.Allocator,
	scratch: mem.Allocator,
	bb: ^base.Byte_Builder,
) -> bool {
	for i := u32(1); i < s.hdl_defs.count; i += 1 {
		hd := s.hdl_defs.items[i]
		if hd.is_imported || !hd.is_exported {
			continue
		}
		base.reset(bb)
		_ = base.push_string(bb, "handler ")
		_ = base.push_string(bb, sema.get_sym_text(s, hd.name))
		if hd.target_eff != sema.INVALID_EFF_DEF {
			_ = base.push_string(bb, ": ")
			_ = base.push_string(bb, sema.get_sym_text(s, s.eff_defs.items[u32(hd.target_eff)].name))
		}
		effs, eff_sum, ok_e := collect_row_effects(s, hd.req_eff_row, out_alloc, scratch)
		errs, err_sum, ok_r := collect_row_errors(s, hd.req_err_row, out_alloc, scratch)
		bs, ok_b := inc_clone_str(out_alloc, base.get_builder_string(bb))
		if len(eff_sum) > 0 {
			_ = base.push_byte(bb, ' ')
			_ = base.push_string(bb, eff_sum)
		}
		if len(err_sum) > 0 {
			_ = base.push_string(bb, " ! {")
			_ = base.push_string(bb, err_sum)
			_ = base.push_byte(bb, '}')
		}
		nm, ok0 := inc_clone_str(out_alloc, sema.get_sym_text(s, hd.name))
		st, ok1 := inc_clone_str(out_alloc, base.get_builder_string(bb))
		if !(ok_e && ok_r && ok_b && ok0 && ok1) {
			return false
		}
		tpl_h: u64 = 0
		if hd.cap_class == .Service {
			tpl_h = hash_ast_subtree_u64(s, hd.ast_node, scratch)
		}
		_, ok_p := sema.buf_push(snaps, out_alloc, Export_Snap{
			entry = Decl_Sig_Entry{
				name           = nm,
				sig_text       = st,
				sig_hash       = xxhash.XXH3_64(transmute([]u8)st),
				template_hash  = tpl_h,
				is_exported    = true,
				effect_summary = eff_sum,
				error_summary  = err_sum,
			},
			base_sig_text = bs,
			effects       = effs,
			errors        = errs,
		})
		if !ok_p {
			return false
		}
	}
	return true
}

@(private = "file")
sort_export_snaps :: proc(items: []Export_Snap) {
	for i := 1; i < len(items); i += 1 {
		key := items[i]
		j := i - 1
		for j >= 0 {
			cmp := 0
			if items[j].entry.name < key.entry.name {
				cmp = -1
			} else if items[j].entry.name > key.entry.name {
				cmp = 1
			} else if items[j].entry.sig_text < key.entry.sig_text {
				cmp = -1
			} else if items[j].entry.sig_text > key.entry.sig_text {
				cmp = 1
			}
			if cmp <= 0 {
				break
			}
			items[j + 1] = items[j]
			j -= 1
		}
		items[j + 1] = key
	}
}

@(private = "file")
extract_exported_abil_snaps :: proc(
	s: ^sema.Sema,
	snaps: ^sema.Dyn_Buf(Export_Snap),
	out_alloc: mem.Allocator,
	scratch: mem.Allocator,
) -> bool {
	bb: base.Byte_Builder
	base.builder_init(&bb, scratch)
	defer base.builder_destroy(&bb)
	for i := u32(1); i < s.abil_defs.count; i += 1 {
		ad := s.abil_defs.items[i]
		if ad.is_imported || ad.is_builtin || !ad.is_exported {
			continue
		}
		base.reset(&bb)
		f: Canon_Fmt
		canon_fmt_init(&f, s, &bb, scratch)
		_ = base.push_string(&bb, "trait ")
		_ = base.push_string(&bb, sema.get_sym_text(s, ad.name))
		_ = base.push_string(&bb, " { ")
		for mi := u32(0); mi < u32(ad.methods_len); mi += 1 {
			if mi > 0 {
				_ = base.push_string(&bb, "; ")
			}
			md := s.abil_methods.items[ad.methods_start + mi]
			_ = base.push_string(&bb, sema.get_sym_text(s, md.name))
			_ = base.push_byte(&bb, '(')
			for pi := u32(0); pi < u32(md.params_len); pi += 1 {
				if pi > 0 {
					_ = base.push_string(&bb, ", ")
				}
				_ = canon_fmt_type(&f, s.abil_method_ps.items[md.params_start + pi], 0)
			}
			_ = base.push_string(&bb, ") -> ")
			_ = canon_fmt_type(&f, md.ret_type, 0)
		}
		_ = base.push_string(&bb, " }")
		canon_fmt_destroy(&f)
		nm, ok0 := inc_clone_str(out_alloc, sema.get_sym_text(s, ad.name))
		st, ok1 := inc_clone_str(out_alloc, base.get_builder_string(&bb))
		if !(ok0 && ok1) {
			return false
		}
		_, ok_p := sema.buf_push(snaps, out_alloc, Export_Snap{
			entry = Decl_Sig_Entry{
				name        = nm,
				sig_text    = st,
				sig_hash    = xxhash.XXH3_64(transmute([]u8)st) if len(st) > 0 else 0,
				is_exported = true,
			},
			base_sig_text = st,
		})
		if !ok_p {
			return false
		}
	}
	return true
}

@(private = "package")
extract_sema_export_snaps :: proc(
	s: ^sema.Sema,
	out_alloc: mem.Allocator,
	scratch: mem.Allocator,
) -> ([]Export_Snap, bool) {
	snaps: sema.Dyn_Buf(Export_Snap)
	sema.buf_init(&snaps, 4096)
	ok := extract_exported_type_and_bind_snaps(s, &snaps, out_alloc, scratch)
	ok = ok && extract_exported_abil_snaps(s, &snaps, out_alloc, scratch)
	ok = ok && extract_exported_eff_and_hdl_snaps(s, &snaps, out_alloc, scratch)
	ok = ok && extract_exported_fn_snaps(s, &snaps, out_alloc, scratch)
	if !ok {
		return nil, false
	}
	res := sema.buf_slice(&snaps)
	sort_export_snaps(res)
	return res, true
}

@(private = "file")
check_source_and_extract :: proc(
	src: string,
	out_alloc: mem.Allocator,
) -> ([]Export_Snap, bool) {
	comp_arena, pass_arena: base.Virtual_Arena
	if base.virtual_arena_init(&comp_arena, DIFF_TEMP_ARENA_BYTES) != nil {
		return nil, false
	}
	defer base.virtual_arena_destroy(&comp_arena)
	if base.virtual_arena_init(&pass_arena, DIFF_TEMP_ARENA_BYTES) != nil {
		return nil, false
	}
	defer base.virtual_arena_destroy(&pass_arena)
	comp := base.virtual_arena_allocator(&comp_arena)
	pass_scratch := base.virtual_arena_allocator(&pass_arena)

	ast_mod: ast.Ast_Module
	src_len, ok_len := base.int_to_u32(len(src))
	if !ok_len || ast.ast_module_init(&ast_mod, src_len, false, false) != nil {
		return nil, false
	}
	defer ast.ast_module_destroy(&ast_mod)

	local_intr: lexer.Local_Interner
	lexer.local_interner_init(&local_intr, comp)
	str_buf: base.Byte_Builder
	base.builder_init(&str_buf, comp)
	interner: base.String_Interner
	base.interner_init(&interner, comp)
	diags: base.Diag_List
	base.diag_list_init(&diags, comp)

	parse_ok := parser.parse_module(
		src, &ast_mod, &local_intr, &str_buf, &diags, nil, pass_scratch, false,
	)
	base.virtual_arena_reset(&pass_arena)
	if !parse_ok {
		return nil, false
	}
	s: sema.Sema
	if !sema.sema_init(
		&s, &ast_mod, src, &local_intr, &interner, &diags, nil,
		comp, pass_scratch, base.Module_Id(1), "diff_mod", nil,
	) {
		return nil, false
	}
	if !sema.check_module(&s) {
		return nil, false
	}
	return extract_sema_export_snaps(&s, out_alloc, pass_scratch)
}

@(private = "file")
push_authority_diff :: proc(
	diffs: ^sema.Dyn_Buf(Authority_Diff),
	alloc: mem.Allocator,
	sym: string,
	kind: Authority_Change_Kind,
	old_sig: string,
	new_sig: string,
) -> bool {
	c_sym, ok0 := inc_clone_str(alloc, sym)
	c_old, ok1 := inc_clone_str(alloc, old_sig)
	c_new, ok2 := inc_clone_str(alloc, new_sig)
	if !(ok0 && ok1 && ok2) {
		inc_free_str(alloc, c_sym)
		inc_free_str(alloc, c_old)
		inc_free_str(alloc, c_new)
		return false
	}
	_, ok3 := sema.buf_push(diffs, alloc, Authority_Diff{
		symbol  = c_sym,
		kind    = kind,
		old_sig = c_old,
		new_sig = c_new,
	})
	if !ok3 {
		inc_free_str(alloc, c_sym)
		inc_free_str(alloc, c_old)
		inc_free_str(alloc, c_new)
		return false
	}
	return true
}

@(private = "file")
diff_symbol_effects :: proc(
	diffs: ^sema.Dyn_Buf(Authority_Diff),
	alloc: mem.Allocator,
	scratch: mem.Allocator,
	old_s: Export_Snap,
	new_s: Export_Snap,
) -> (bool, bool) {
	added, removed: sema.Dyn_Buf(string)
	sema.buf_init(&added, 64)
	sema.buf_init(&removed, 64)
	defer sema.buf_destroy(&added, scratch)
	defer sema.buf_destroy(&removed, scratch)
	i, j := 0, 0
	for i < len(old_s.effects) && j < len(new_s.effects) {
		if old_s.effects[i] == new_s.effects[j] {
			i += 1
			j += 1
		} else if old_s.effects[i] < new_s.effects[j] {
			_, _ = sema.buf_push(&removed, scratch, old_s.effects[i])
			i += 1
		} else {
			_, _ = sema.buf_push(&added, scratch, new_s.effects[j])
			j += 1
		}
	}
	for i < len(old_s.effects) {
		_, _ = sema.buf_push(&removed, scratch, old_s.effects[i])
		i += 1
	}
	for j < len(new_s.effects) {
		_, _ = sema.buf_push(&added, scratch, new_s.effects[j])
		j += 1
	}
	bb: base.Byte_Builder
	base.builder_init(&bb, scratch)
	defer base.builder_destroy(&bb)
	emitted := false
	if added.count > 0 {
		_ = format_effect_list(sema.buf_slice(&added), &bb)
		if !push_authority_diff(
			diffs, alloc, new_s.entry.name, .Effect_Added,
			old_s.entry.effect_summary, base.get_builder_string(&bb),
		) {
			return false, false
		}
		emitted = true
	}
	if removed.count > 0 {
		base.reset(&bb)
		_ = format_effect_list(sema.buf_slice(&removed), &bb)
		if !push_authority_diff(
			diffs, alloc, old_s.entry.name, .Effect_Removed,
			base.get_builder_string(&bb), new_s.entry.effect_summary,
		) {
			return false, false
		}
		emitted = true
	}
	return emitted, true
}

@(private = "file")
diff_symbol_errors :: proc(
	diffs: ^sema.Dyn_Buf(Authority_Diff),
	alloc: mem.Allocator,
	scratch: mem.Allocator,
	old_s: Export_Snap,
	new_s: Export_Snap,
) -> (bool, bool) {
	added, removed: sema.Dyn_Buf(Error_Ctor_Item)
	sema.buf_init(&added, 64)
	sema.buf_init(&removed, 64)
	defer sema.buf_destroy(&added, scratch)
	defer sema.buf_destroy(&removed, scratch)
	i, j := 0, 0
	for i < len(old_s.errors) && j < len(new_s.errors) {
		cmp := compare_error_items(old_s.errors[i], new_s.errors[j])
		if cmp == 0 {
			i += 1
			j += 1
		} else if cmp < 0 {
			_, _ = sema.buf_push(&removed, scratch, old_s.errors[i])
			i += 1
		} else {
			_, _ = sema.buf_push(&added, scratch, new_s.errors[j])
			j += 1
		}
	}
	for i < len(old_s.errors) {
		_, _ = sema.buf_push(&removed, scratch, old_s.errors[i])
		i += 1
	}
	for j < len(new_s.errors) {
		_, _ = sema.buf_push(&added, scratch, new_s.errors[j])
		j += 1
	}
	bb: base.Byte_Builder
	base.builder_init(&bb, scratch)
	defer base.builder_destroy(&bb)
	emitted := false
	if added.count > 0 {
		_ = format_error_item_list(sema.buf_slice(&added), &bb)
		if !push_authority_diff(
			diffs, alloc, new_s.entry.name, .Error_Added,
			old_s.entry.error_summary, base.get_builder_string(&bb),
		) {
			return false, false
		}
		emitted = true
	}
	if removed.count > 0 {
		base.reset(&bb)
		_ = format_error_item_list(sema.buf_slice(&removed), &bb)
		if !push_authority_diff(
			diffs, alloc, old_s.entry.name, .Error_Removed,
			base.get_builder_string(&bb), new_s.entry.error_summary,
		) {
			return false, false
		}
		emitted = true
	}
	return emitted, true
}

@(private = "file")
diff_matching_symbol :: proc(
	diffs: ^sema.Dyn_Buf(Authority_Diff),
	alloc: mem.Allocator,
	scratch: mem.Allocator,
	old_s: Export_Snap,
	new_s: Export_Snap,
) -> bool {
	if old_s.entry.sig_text == new_s.entry.sig_text {
		return true
	}
	eff_emitted, ok_e := diff_symbol_effects(diffs, alloc, scratch, old_s, new_s)
	if !ok_e {
		return false
	}
	err_emitted, ok_r := diff_symbol_errors(diffs, alloc, scratch, old_s, new_s)
	if !ok_r {
		return false
	}
	if old_s.base_sig_text != new_s.base_sig_text || (!eff_emitted && !err_emitted) {
		return push_authority_diff(
			diffs, alloc, new_s.entry.name, .Signature_Changed,
			old_s.entry.sig_text, new_s.entry.sig_text,
		)
	}
	return true
}

diff_list_destroy :: proc(diffs: []Authority_Diff, alloc: mem.Allocator) {
	if alloc.procedure == nil {
		return
	}
	for d in diffs {
		inc_free_str(alloc, d.symbol)
		inc_free_str(alloc, d.old_sig)
		inc_free_str(alloc, d.new_sig)
	}
	inc_free_slice(alloc, diffs)
}

@(private = "file")
merge_export_diffs :: proc(
	old_snaps: []Export_Snap,
	new_snaps: []Export_Snap,
	diffs: ^sema.Dyn_Buf(Authority_Diff),
	alloc: mem.Allocator,
	scratch: mem.Allocator,
) -> bool {
	ok := true
	i, j := 0, 0
	for ok && i < len(old_snaps) && j < len(new_snaps) {
		oname := old_snaps[i].entry.name
		nname := new_snaps[j].entry.name
		if oname == nname {
			ok = diff_matching_symbol(diffs, alloc, scratch, old_snaps[i], new_snaps[j])
			i += 1
			j += 1
		} else if oname < nname {
			ok = push_authority_diff(
				diffs, alloc, oname, .Removed, old_snaps[i].entry.sig_text, "",
			)
			i += 1
		} else {
			ok = push_authority_diff(
				diffs, alloc, nname, .Added, "", new_snaps[j].entry.sig_text,
			)
			j += 1
		}
	}
	for ok && i < len(old_snaps) {
		ok = push_authority_diff(
			diffs, alloc, old_snaps[i].entry.name, .Removed, old_snaps[i].entry.sig_text, "",
		)
		i += 1
	}
	for ok && j < len(new_snaps) {
		ok = push_authority_diff(
			diffs, alloc, new_snaps[j].entry.name, .Added, "", new_snaps[j].entry.sig_text,
		)
		j += 1
	}
	return ok
}

@(private = "file")
free_diff_buf_all :: proc(diffs: ^sema.Dyn_Buf(Authority_Diff), alloc: mem.Allocator) {
	for d in sema.buf_slice(diffs) {
		inc_free_str(alloc, d.symbol)
		inc_free_str(alloc, d.old_sig)
		inc_free_str(alloc, d.new_sig)
	}
	sema.buf_destroy(diffs, alloc)
}

diff_sources :: proc(
	old_src: string,
	new_src: string,
	alloc: mem.Allocator,
	scratch_alloc: mem.Allocator,
) -> ([]Authority_Diff, bool) {
	assert(alloc.procedure != nil)
	assert(scratch_alloc.procedure != nil)
	snap_arena: base.Virtual_Arena
	if base.virtual_arena_init(&snap_arena, DIFF_TEMP_ARENA_BYTES) != nil {
		return nil, false
	}
	defer base.virtual_arena_destroy(&snap_arena)
	snap_alloc := base.virtual_arena_allocator(&snap_arena)

	old_snaps, ok_old := check_source_and_extract(old_src, snap_alloc)
	if !ok_old {
		return nil, false
	}
	new_snaps, ok_new := check_source_and_extract(new_src, snap_alloc)
	if !ok_new {
		return nil, false
	}
	diffs: sema.Dyn_Buf(Authority_Diff)
	sema.buf_init(&diffs, 4096)
	if !merge_export_diffs(old_snaps, new_snaps, &diffs, alloc, scratch_alloc) {
		free_diff_buf_all(&diffs, alloc)
		return nil, false
	}
	if diffs.count == 0 {
		sema.buf_destroy(&diffs, alloc)
		return nil, true
	}
	exact, ok_ex := inc_alloc_zero_slice(alloc, Authority_Diff, diffs.count)
	if !ok_ex {
		free_diff_buf_all(&diffs, alloc)
		return nil, false
	}
	copy(exact, sema.buf_slice(&diffs))
	sema.buf_destroy(&diffs, alloc)
	return exact, true
}

@(private = "file")
get_change_kind_json_name :: proc(kind: Authority_Change_Kind) -> string {
	switch kind {
	case .Added:
		return "added"
	case .Removed:
		return "removed"
	case .Signature_Changed:
		return "signature_changed"
	case .Effect_Added:
		return "effect_added"
	case .Effect_Removed:
		return "effect_removed"
	case .Error_Added:
		return "error_added"
	case .Error_Removed:
		return "error_removed"
	}
	unreachable()
}

@(private = "file")
format_authority_diff_json :: proc(diffs: []Authority_Diff, out: ^base.Byte_Builder) -> bool {
	if !base.push_byte(out, '[') {
		return false
	}
	for d, i in diffs {
		if i > 0 && !base.push_byte(out, ',') {
			return false
		}
		ok := base.push_string(out, "{\"symbol\":") &&
			base.push_json_string(out, d.symbol) &&
			base.push_string(out, ",\"kind\":") &&
			base.push_json_string(out, get_change_kind_json_name(d.kind)) &&
			base.push_string(out, ",\"old_sig\":") &&
			base.push_json_string(out, d.old_sig) &&
			base.push_string(out, ",\"new_sig\":") &&
			base.push_json_string(out, d.new_sig) &&
			base.push_byte(out, '}')
		if !ok {
			return false
		}
	}
	return base.push_byte(out, ']')
}

@(private = "file")
format_authority_diff_text :: proc(diffs: []Authority_Diff, out: ^base.Byte_Builder) -> bool {
	if len(diffs) == 0 {
		return base.push_string(out, "no exported authority changes\n")
	}
	for d in diffs {
		ok: bool
		switch d.kind {
		case .Added:
			ok = base.push_string(out, "+ added     ") && base.push_string(out, d.symbol) &&
				base.push_string(out, ": ") && base.push_string(out, d.new_sig) &&
				base.push_byte(out, '\n')
		case .Removed:
			ok = base.push_string(out, "- removed   ") && base.push_string(out, d.symbol) &&
				base.push_string(out, ": ") && base.push_string(out, d.old_sig) &&
				base.push_byte(out, '\n')
		case .Signature_Changed:
			ok = base.push_string(out, "~ signature ") && base.push_string(out, d.symbol) &&
				base.push_string(out, ": ") && base.push_string(out, d.old_sig) &&
				base.push_string(out, " -> ") && base.push_string(out, d.new_sig) &&
				base.push_byte(out, '\n')
		case .Effect_Added:
			ok = base.push_string(out, "+ effect    ") && base.push_string(out, d.symbol) &&
				base.push_string(out, ": ") && base.push_string(out, d.new_sig) &&
				base.push_byte(out, '\n')
		case .Effect_Removed:
			ok = base.push_string(out, "- effect    ") && base.push_string(out, d.symbol) &&
				base.push_string(out, ": ") && base.push_string(out, d.old_sig) &&
				base.push_byte(out, '\n')
		case .Error_Added:
			ok = base.push_string(out, "+ error     ") && base.push_string(out, d.symbol) &&
				base.push_string(out, ": ") && base.push_string(out, d.new_sig) &&
				base.push_byte(out, '\n')
		case .Error_Removed:
			ok = base.push_string(out, "- error     ") && base.push_string(out, d.symbol) &&
				base.push_string(out, ": ") && base.push_string(out, d.old_sig) &&
				base.push_byte(out, '\n')
		}
		if !ok {
			return false
		}
	}
	return true
}

format_authority_diff :: proc(
	diffs: []Authority_Diff,
	out: ^base.Byte_Builder,
	json_mode: bool,
) -> bool {
	assert(out != nil)
	if json_mode {
		return format_authority_diff_json(diffs, out)
	}
	return format_authority_diff_text(diffs, out)
}
