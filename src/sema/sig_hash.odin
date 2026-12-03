package sema

import "core:hash/xxhash"
import "exp:ast"
import "exp:base"

@(private = "file")
Sig_Constraint :: struct {
	var_idx:  u32,
	abil_def: Abil_Def_Id,
}

@(private = "file")
Sig_Fmt :: struct {
	s:           ^Sema,
	out:         ^base.Byte_Builder,
	ty_vars:     Dyn_Buf(u64),
	rec_rows:    Dyn_Buf(u64),
	eff_rows:    Dyn_Buf(u64),
	constraints: Dyn_Buf(Sig_Constraint),
}

@(private = "file")
sig_fmt_init :: proc(f: ^Sig_Fmt, s: ^Sema, out: ^base.Byte_Builder) {
	f^ = Sig_Fmt{s = s, out = out}
	buf_init(&f.ty_vars, 64)
	buf_init(&f.rec_rows, 32)
	buf_init(&f.eff_rows, 32)
	buf_init(&f.constraints, 64)
}

@(private = "file")
sig_fmt_destroy :: proc(f: ^Sig_Fmt) {
	alloc := f.s.scratch_alloc
	buf_destroy(&f.ty_vars, alloc)
	buf_destroy(&f.rec_rows, alloc)
	buf_destroy(&f.eff_rows, alloc)
	buf_destroy(&f.constraints, alloc)
}

@(private = "file")
intern_sig_var :: proc(f: ^Sig_Fmt, buf: ^Dyn_Buf(u64), key: u64) -> u32 {
	for existing, i in buf_slice(buf) {
		if existing == key {
			return u32(i)
		}
	}
	idx, ok := buf_push(buf, f.s.scratch_alloc, key)
	return idx if ok else 0
}

@(private = "file")
record_var_constraints :: proc(f: ^Sig_Fmt, ty: base.Type_Id, var_idx: u32) {
	cur := tp_get_var_abil_head(&f.s.tp, ty)
	for cur != 0 {
		abil := f.s.tp.var_abils.items[cur].abil_def
		dup := false
		for existing in buf_slice(&f.constraints) {
			if existing.var_idx == var_idx && existing.abil_def == abil {
				dup = true
				break
			}
		}
		if !dup {
			_, _ = buf_push(&f.constraints, f.s.scratch_alloc, Sig_Constraint{
				var_idx = var_idx, abil_def = abil,
			})
		}
		cur = f.s.tp.var_abils.items[cur].next
	}
}

@(private = "file")
push_ty_var_name :: proc(out: ^base.Byte_Builder, idx: u32) -> bool {
	if idx < 26 {
		return base.push_byte(out, byte('a' + idx))
	}
	return base.push_byte(out, 't') && base.push_u64(out, u64(idx - 26))
}

@(private = "file")
push_row_var_name :: proc(out: ^base.Byte_Builder, prefix: byte, idx: u32) -> bool {
	if idx == 0 {
		return base.push_byte(out, prefix)
	}
	return base.push_byte(out, prefix) && base.push_u64(out, u64(idx))
}

@(private = "file")
row_has_printable_content :: proc(s: ^Sema, row_id: base.Row_Id) -> bool {
	if row_id == base.INVALID_ROW {
		return false
	}
	root := resolve_row_root(&s.tp, row_id)
	rd := s.tp.row_descs.items[u32(root)]
	if rd.entry_len > 0 {
		return true
	}
	if rd.tail != base.INVALID_ROW {
		return row_has_printable_content(s, rd.tail)
	}
	return rd.kind == .Var || rd.kind == .Gen || rd.kind == .Rigid
}

@(private = "file")
fmt_type_args :: proc(f: ^Sig_Fmt, args: []base.Type_Id, depth: u32) -> bool {
	if len(args) == 0 {
		return true
	}
	ok := base.push_byte(f.out, '<')
	for arg, i in args {
		if i > 0 {
			ok = ok && base.push_string(f.out, ", ")
		}
		ok = ok && fmt_type(f, arg, depth + 1)
	}
	return ok && base.push_byte(f.out, '>')
}

@(private = "file")
fmt_record_type :: proc(f: ^Sig_Fmt, ty: base.Type_Id, depth: u32) -> bool {
	s := f.s
	idx := u32(ty)
	td_raw := s.tp.b.items[idx]
	if td_raw != 0 {
		td := s.type_defs.items[td_raw]
		return base.push_string(f.out, get_sym_text(s, td.name))
	}
	row_id := resolve_row_root(&s.tp, base.Row_Id(s.tp.a.items[idx]))
	entries: Dyn_Buf(Row_Entry)
	buf_init(&entries, 32)
	defer buf_destroy(&entries, s.scratch_alloc)
	tail, _, _ := flatten_row(&s.uc, row_id, &entries)
	ok := base.push_byte(f.out, '{')
	es := buf_slice(&entries)
	if len(es) > 0 {
		ok = ok && base.push_byte(f.out, ' ')
		for e, i in es {
			if i > 0 {
				ok = ok && base.push_string(f.out, ", ")
			}
			ok = ok && base.push_string(f.out, get_sym_text(s, e.label_sym))
			ok = ok && base.push_string(f.out, ": ")
			ok = ok && fmt_type(f, e.payload, depth + 1)
		}
	}
	tail_rd := s.tp.row_descs.items[u32(tail)]
	if tail_rd.kind == .Var || tail_rd.kind == .Gen || tail_rd.kind == .Rigid {
		t_id := tail_rd.entries_start if tail_rd.kind == .Gen else u32(tail)
		key := (u64(tail_rd.kind) << 32) | u64(t_id)
		ridx := intern_sig_var(f, &f.rec_rows, key)
		ok = ok && base.push_string(f.out, " | ")
		ok = ok && push_row_var_name(f.out, 'r', ridx)
		ok = ok && base.push_byte(f.out, ' ')
	} else if len(es) > 0 {
		ok = ok && base.push_byte(f.out, ' ')
	}
	return ok && base.push_byte(f.out, '}')
}

@(private = "file")
sig_fail_set_mask :: proc(s: ^Sema, cs_id: Ctor_Set_Id) -> u64 {
	root := resolve_ctor_set_root(&s.tp, cs_id)
	if root == INVALID_CTOR_SET || u32(root) >= s.tp.ctor_sets.count {
		return 0
	}
	cs := s.tp.ctor_sets.items[u32(root)]
	if cs.kind == .Gen || cs.kind == .Rigid {
		return cs.lower if cs.lower != 0 else cs.upper
	}
	return cs.lower
}

@(private = "file")
sig_active_err_ty :: proc(s: ^Sema, payload: base.Type_Id) -> (base.Type_Id, bool) {
	pt := resolve_type_root(&s.tp, payload)
	if pt == base.INVALID_TYPE {
		return base.INVALID_TYPE, false
	}
	if s.tp.kinds.items[u32(pt)] == .Fail_Set &&
		sig_fail_set_mask(s, Ctor_Set_Id(s.tp.b.items[u32(pt)])) == 0 {
		return base.INVALID_TYPE, false
	}
	return pt, true
}

@(private = "file")
fmt_fail_set :: proc(f: ^Sig_Fmt, ty: base.Type_Id, depth: u32) -> bool {
	s := f.s
	idx := u32(ty)
	err_ty := resolve_type_root(&s.tp, base.Type_Id(s.tp.a.items[idx]))
	mask := sig_fail_set_mask(s, Ctor_Set_Id(s.tp.b.items[idx]))
	if err_ty == base.INVALID_TYPE {
		return base.push_string(f.out, "Unit")
	}
	e_idx := u32(err_ty)
	if s.tp.kinds.items[e_idx] != .Variant {
		return fmt_type(f, err_ty, depth + 1)
	}
	td := s.type_defs.items[s.tp.a.items[e_idx]]
	ok := base.push_string(f.out, get_sym_text(s, td.name))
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
			ok = ok && base.push_string(f.out, get_sym_text(s, cd.name))
			printed += 1
		}
	}
	return ok && base.push_byte(f.out, ']')
}

@(private = "file")
fmt_eff_and_err_rows :: proc(
	f: ^Sig_Fmt,
	eff_row: base.Row_Id,
	err_row: base.Row_Id,
	depth: u32,
) -> bool {
	s := f.s
	has_eff := row_has_printable_content(s, eff_row)
	has_err := row_has_printable_content(s, err_row)
	if !has_eff && !has_err {
		return true
	}
	eff_es, err_es: Dyn_Buf(Row_Entry)
	buf_init(&eff_es, 16)
	buf_init(&err_es, 16)
	defer buf_destroy(&eff_es, s.scratch_alloc)
	defer buf_destroy(&err_es, s.scratch_alloc)
	eff_tail := ROW_EMPTY_EFF
	if eff_row != base.INVALID_ROW {
		eff_tail, _, _ = flatten_row(&s.uc, eff_row, &eff_es)
	}
	if err_row != base.INVALID_ROW {
		_, _, _ = flatten_row(&s.uc, err_row, &err_es)
	}
	active_errs: u32 = 0
	for e in buf_slice(&err_es) {
		if _, active := sig_active_err_ty(s, e.payload); active {
			active_errs += 1
		}
	}
	tail_rd := s.tp.row_descs.items[u32(eff_tail)]
	has_tail := tail_rd.kind == .Var || tail_rd.kind == .Gen || tail_rd.kind == .Rigid
	if eff_es.count == 0 && active_errs == 0 && !has_tail {
		return true
	}
	ok := base.push_string(f.out, " ! {")
	printed: u32 = 0
	for e in buf_slice(&eff_es) {
		if printed > 0 {
			ok = ok && base.push_string(f.out, ", ")
		}
		ok = ok && base.push_string(f.out, get_sym_text(s, e.label_sym))
		if resolve_lin_root(&s.tp, e.lin) == LIN_ONE {
			ok = ok && base.push_string(f.out, "\xc2\xb9")
		}
		printed += 1
	}
	for e in buf_slice(&err_es) {
		pt, active := sig_active_err_ty(s, e.payload)
		if !active {
			continue
		}
		if printed > 0 {
			ok = ok && base.push_string(f.out, ", ")
		}
		ok = ok && base.push_string(f.out, "Fail<") && fmt_type(f, pt, depth + 1) &&
			base.push_byte(f.out, '>')
		printed += 1
	}
	if has_tail {
		t_id := tail_rd.entries_start if tail_rd.kind == .Gen else u32(eff_tail)
		eidx := intern_sig_var(f, &f.eff_rows, (u64(tail_rd.kind) << 32) | u64(t_id))
		if printed > 0 {
			ok = ok && base.push_string(f.out, " | ")
		}
		ok = ok && push_row_var_name(f.out, 'e', eidx)
	}
	return ok && base.push_byte(f.out, '}')
}

@(private = "file")
fmt_fn_type :: proc(f: ^Sig_Fmt, ty: base.Type_Id, depth: u32) -> bool {
	s := f.s
	fd := get_fn_desc(&s.tp, ty)
	params := get_fn_params(&s.tp, fd)
	ok := base.push_byte(f.out, '(')
	for p, i in params {
		if i > 0 {
			ok = ok && base.push_string(f.out, ", ")
		}
		ok = ok && fmt_type(f, p, depth + 1)
	}
	ok = ok && base.push_string(f.out, ") -> ")
	ok = ok && fmt_type(f, fd.ret_type, depth + 1)
	ok = ok && fmt_eff_and_err_rows(f, fd.effect_row, fd.error_row, depth + 1)
	return ok
}

@(private = "file")
fmt_named_nominal :: proc(f: ^Sig_Fmt, ty: base.Type_Id, depth: u32) -> bool {
	s := f.s
	idx := u32(ty)
	td := s.type_defs.items[s.tp.a.items[idx]]
	ok := base.push_string(f.out, get_sym_text(s, td.name))
	if s.tp.kinds.items[idx] == .Variant {
		args := get_nominal_args(&s.tp, ty)
		ok = ok && fmt_type_args(f, args, depth + 1)
	}
	return ok
}

@(private = "file")
fmt_compound_type :: proc(f: ^Sig_Fmt, ty: base.Type_Id, k: Type_Kind, depth: u32) -> bool {
	s := f.s
	idx := u32(ty)
	switch k {
	case .Fn:
		return fmt_fn_type(f, ty, depth)
	case .Tuple:
		ok := base.push_byte(f.out, '(')
		for e, i in get_tuple_elems(&s.tp, ty) {
			if i > 0 {
				ok = ok && base.push_string(f.out, ", ")
			}
			ok = ok && fmt_type(f, e, depth + 1)
		}
		return ok && base.push_byte(f.out, ')')
	case .Record:
		return fmt_record_type(f, ty, depth)
	case .Variant, .Distinct, .Opaque_Extern:
		return fmt_named_nominal(f, ty, depth)
	case .Option:
		return base.push_string(f.out, "Option<") &&
			fmt_type(f, base.Type_Id(s.tp.a.items[idx]), depth + 1) && base.push_byte(f.out, '>')
	case .List:
		return base.push_string(f.out, "List<") &&
			fmt_type(f, base.Type_Id(s.tp.a.items[idx]), depth + 1) && base.push_byte(f.out, '>')
	case .Vector:
		return base.push_string(f.out, "Vector<") &&
			fmt_type(f, base.Type_Id(s.tp.a.items[idx]), depth + 1) && base.push_byte(f.out, '>')
	case .Ref:
		return base.push_string(f.out, "Ref<") &&
			fmt_type(f, base.Type_Id(s.tp.a.items[idx]), depth + 1) && base.push_byte(f.out, '>')
	case .Fiber:
		return base.push_string(f.out, "Fiber<") &&
			fmt_type(f, base.Type_Id(s.tp.a.items[idx]), depth + 1) && base.push_byte(f.out, '>')
	case .Channel:
		return base.push_string(f.out, "Channel<") &&
			fmt_type(f, base.Type_Id(s.tp.a.items[idx]), depth + 1) && base.push_byte(f.out, '>')
	case .Map:
		return base.push_string(f.out, "Map<") &&
			fmt_type(f, base.Type_Id(s.tp.a.items[idx]), depth + 1) &&
			base.push_string(f.out, ", ") &&
			fmt_type(f, base.Type_Id(s.tp.b.items[idx]), depth + 1) && base.push_byte(f.out, '>')
	case .Handler:
		ed := s.eff_defs.items[s.tp.a.items[idx]]
		ok := base.push_string(f.out, "Handler<") && base.push_string(f.out, get_sym_text(s, ed.name))
		ok = ok && fmt_type_args(f, get_handler_args(&s.tp, ty), depth + 1)
		return ok && base.push_byte(f.out, '>')
	case .Fail_Set:
		return fmt_fail_set(f, ty, depth)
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
fmt_type :: proc(f: ^Sig_Fmt, raw_ty: base.Type_Id, depth: u32) -> bool {
	if raw_ty == base.INVALID_TYPE || depth >= MAX_TYPE_DEPTH {
		return base.push_string(f.out, "Unit")
	}
	s := f.s
	ty := resolve_type_root(&s.tp, raw_ty)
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
		vidx := intern_sig_var(f, &f.ty_vars, key)
		record_var_constraints(f, ty, vidx)
		return push_ty_var_name(f.out, vidx)
	case .Link:
		return fmt_type(f, base.Type_Id(s.tp.a.items[idx]), depth + 1)
	case .App, .Fn, .Tuple, .Record, .Variant, .Distinct, .Option, .List, .Vector, .Map, .Ref,
		.Handler, .Error_Union, .Fail_Set, .Fiber, .Channel, .Opaque_Extern:
		return fmt_compound_type(f, ty, k, depth)
	}
	unreachable()
}

format_type_canonical :: proc(s: ^Sema, ty: base.Type_Id, out: ^base.Byte_Builder) -> bool {
	assert(s != nil && out != nil)
	f: Sig_Fmt
	sig_fmt_init(&f, s, out)
	defer sig_fmt_destroy(&f)
	return fmt_type(&f, ty, 0)
}

format_eff_row_canonical :: proc(
	s: ^Sema,
	eff_row: base.Row_Id,
	err_row: base.Row_Id,
	out: ^base.Byte_Builder,
) -> bool {
	assert(s != nil && out != nil)
	f: Sig_Fmt
	sig_fmt_init(&f, s, out)
	defer sig_fmt_destroy(&f)
	return fmt_eff_and_err_rows(&f, eff_row, err_row, 0)
}

format_fn_signature :: proc(s: ^Sema, fn_id: Fn_Def_Id, out: ^base.Byte_Builder) -> bool {
	assert(s != nil && out != nil)
	if u32(fn_id) == 0 || u32(fn_id) >= s.fn_defs.count {
		return false
	}
	fd := s.fn_defs.items[u32(fn_id)]
	f: Sig_Fmt
	sig_fmt_init(&f, s, out)
	defer sig_fmt_destroy(&f)
	ok := base.push_string(out, "fn ")
	if fd.recv_type_name != base.INVALID_STR {
		ok = ok && base.push_string(out, get_sym_text(s, fd.recv_type_name))
		ok = ok && base.push_byte(out, '.')
	}
	ok = ok && base.push_string(out, get_sym_text(s, fd.name))
	ok = ok && base.push_string(out, " : ")
	ok = ok && fmt_type(&f, fd.fn_type, 0)
	cs := buf_slice(&f.constraints)
	if len(cs) > 0 {
		ok = ok && base.push_string(out, " where ")
		for c, i in cs {
			if i > 0 {
				ok = ok && base.push_string(out, ", ")
			}
			ok = ok && push_ty_var_name(out, c.var_idx)
			ok = ok && base.push_string(out, ": ")
			ok = ok && base.push_string(out, get_sym_text(s, s.abil_defs.items[u32(c.abil_def)].name))
		}
	}
	return ok
}

@(private = "file")
hash_bytes_128 :: proc(data: []u8) -> [16]u8 {
	if len(data) == 0 {
		return {}
	}
	h := xxhash.XXH3_128(data)
	be := u128be(h)
	return transmute([16]u8)be
}

@(private = "file")
fn_needs_template :: proc(s: ^Sema, fd: Fn_Def) -> bool {
	if .Inline_Blocks in fd.attrs {
		return true
	}
	if fd.fn_type != base.INVALID_TYPE {
		ft := resolve_type_root(&s.tp, fd.fn_type)
		if s.tp.kinds.items[u32(ft)] == .Fn {
			fdesc := get_fn_desc(&s.tp, ft)
			if row_has_printable_content(s, fdesc.effect_row) {
				return true
			}
			for i := u32(0); i < u32(fd.params_len); i += 1 {
				lsym := s.fn_param_locals.items[fd.params_start + i]
				loc := s.locals.items[u32(lsym)]
				pty := resolve_type_root(&s.tp, loc.type_id)
				if s.tp.kinds.items[u32(pty)] == .Fn && loc.esc_node != INVALID_ESC_NODE &&
					s.esc_modes.items[u32(loc.esc_node)] == .Second_Class {
					return true
				}
			}
		}
	}
	return false
}

@(private = "file")
append_ast_template_tokens :: proc(s: ^Sema, root: base.Node_Id, b: ^base.Byte_Builder) {
	if root == base.INVALID_NODE {
		return
	}
	stack: [base.MAX_NESTING_DEPTH * 4]base.Node_Id
	sp: u32 = 1
	stack[0] = root
	for sp > 0 {
		sp -= 1
		cur := stack[sp]
		if cur == base.INVALID_NODE {
			continue
		}
		k := ast.ast_get_kind(s.ast_mod, cur)
		_ = base.push_u64(b, u64(k))
		_ = base.push_byte(b, ';')
		push_ast_children_for_scan(s.ast_mod, cur, stack[:], &sp)
	}
}

@(private = "file")
append_type_def_sig :: proc(s: ^Sema, td: Type_Def, out: ^base.Byte_Builder) {
	_ = base.push_string(out, "type ")
	_ = base.push_string(out, get_sym_text(s, td.name))
	_ = base.push_byte(out, ':')
	_ = base.push_u64(out, u64(td.kind))
	if td.kind == .Alias || td.kind == .Distinct {
		_ = base.push_byte(out, '=')
		_ = format_type_canonical(s, td.underlying_type, out)
	} else if td.kind == .Record || td.kind == .Struct {
		_ = base.push_byte(out, '{')
		for f := u32(0); f < u32(td.fields_len); f += 1 {
			fd := s.field_defs.items[td.fields_start + f]
			_ = base.push_string(out, get_sym_text(s, fd.name))
			_ = base.push_byte(out, ':')
			_ = format_type_canonical(s, fd.type_id, out)
			_ = base.push_byte(out, '1' if fd.has_default else '0')
			_ = base.push_byte(out, ',')
		}
		_ = base.push_byte(out, '}')
	} else if td.kind == .Variant {
		for c := u32(0); c < u32(td.ctors_len); c += 1 {
			cd := s.ctor_defs.items[td.ctors_start + c]
			_ = base.push_byte(out, '|')
			_ = base.push_string(out, get_sym_text(s, cd.name))
			_ = base.push_byte(out, '(')
			for f := u32(0); f < u32(cd.fields_len); f += 1 {
				fd := s.field_defs.items[cd.fields_start + f]
				_ = format_type_canonical(s, fd.type_id, out)
				_ = base.push_byte(out, ',')
			}
			_ = base.push_byte(out, ')')
		}
	}
	_ = base.push_byte(out, '\n')
}

compute_module_hashes :: proc(s: ^Sema) {
	assert(s != nil)
	mod_sig, mod_tpl, item_buf: base.Byte_Builder
	base.builder_init(&mod_sig, s.scratch_alloc)
	base.builder_init(&mod_tpl, s.scratch_alloc)
	base.builder_init(&item_buf, s.scratch_alloc)
	defer base.builder_destroy(&mod_sig)
	defer base.builder_destroy(&mod_tpl)
	defer base.builder_destroy(&item_buf)
	for i := u32(1); i < s.type_defs.count; i += 1 {
		td := s.type_defs.items[i]
		if !td.is_imported && td.is_exported {
			append_type_def_sig(s, td, &mod_sig)
		}
	}
	for i := u32(1); i < s.bind_defs.count; i += 1 {
		bd := &s.bind_defs.items[i]
		if bd.is_imported || !bd.is_exported {
			continue
		}
		base.reset(&item_buf)
		_ = base.push_string(&item_buf, get_sym_text(s, bd.name))
		_ = base.push_string(&item_buf, " : ")
		_ = format_type_canonical(s, bd.type_id, &item_buf)
		bd.sig_hash = hash_bytes_128(base.get_bytes(&item_buf))
		_ = base.push_bytes(&mod_sig, base.get_bytes(&item_buf))
		_ = base.push_byte(&mod_sig, '\n')
	}
	for i := u32(1); i < s.fn_defs.count; i += 1 {
		fd := &s.fn_defs.items[i]
		if fd.is_imported || !fd.is_exported {
			continue
		}
		base.reset(&item_buf)
		_ = format_fn_signature(s, fd.id, &item_buf)
		fd.sig_hash = hash_bytes_128(base.get_bytes(&item_buf))
		_ = base.push_bytes(&mod_sig, base.get_bytes(&item_buf))
		_ = base.push_byte(&mod_sig, '\n')
		if fn_needs_template(s, fd^) {
			fd.has_template = true
			base.reset(&item_buf)
			append_ast_template_tokens(s, fd.ast_node, &item_buf)
			fd.tpl_hash = hash_bytes_128(base.get_bytes(&item_buf))
			_ = base.push_bytes(&mod_tpl, base.get_bytes(&item_buf))
			_ = base.push_byte(&mod_tpl, '\n')
		}
	}
	s.module_sig_hash = hash_bytes_128(base.get_bytes(&mod_sig))
	s.module_tpl_hash = hash_bytes_128(base.get_bytes(&mod_tpl))
}
