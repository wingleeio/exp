package sema

import "exp:ast"
import "exp:base"

@(private = "file")
mq_wr_u8 :: proc(b: ^base.Byte_Builder, v: u8) {
	_ = base.push_byte(b, v)
}

@(private = "file")
mq_wr_u32 :: proc(b: ^base.Byte_Builder, v: u32) {
	buf := [4]u8{u8(v), u8(v >> 8), u8(v >> 16), u8(v >> 24)}
	_ = base.push_bytes(b, buf[:])
}

@(private = "file")
mq_wr_u64 :: proc(b: ^base.Byte_Builder, v: u64) {
	mq_wr_u32(b, u32(v))
	mq_wr_u32(b, u32(v >> 32))
}

@(private = "file")
mq_wr_str :: proc(b: ^base.Byte_Builder, s: string) {
	mq_wr_u32(b, u32(len(s)))
	if len(s) > 0 {
		_ = base.push_string(b, s)
	}
}

@(private = "file")
mq_rd_u32 :: proc(req: []u8, pos: ^u32) -> (u32, bool) {
	if pos^ + 4 > u32(len(req)) {
		return 0, false
	}
	p := pos^
	pos^ += 4
	return u32(req[p]) | (u32(req[p + 1]) << 8) |
		(u32(req[p + 2]) << 16) | (u32(req[p + 3]) << 24), true
}

@(private = "file")
mq_rd_str :: proc(req: []u8, pos: ^u32) -> (string, bool) {
	n, ok := mq_rd_u32(req, pos)
	if !ok || pos^ + n > u32(len(req)) {
		return "", false
	}
	s := string(req[pos^ : pos^ + n])
	pos^ += n
	return s, true
}

@(private = "file")
mq_type_str :: proc(s: ^Sema, ty: base.Type_Id) -> string {
	tb: base.Byte_Builder
	base.builder_init(&tb, s.scratch_alloc)
	_ = format_type_canonical(s, ty, &tb)
	return base.get_builder_string(&tb)
}

@(private = "file")
mq_query_node_type :: proc(s: ^Sema, req: []u8, pos: ^u32, out: ^base.Byte_Builder) -> u8 {
	nid, ok := mq_rd_u32(req, pos)
	if !ok || int(nid) >= len(s.node_types) {
		return 1
	}
	ty := resolve_type_root(&s.tp, s.node_types[nid])
	if ty == base.INVALID_TYPE {
		return 1
	}
	mq_wr_u32(out, u32(ty))
	mq_wr_str(out, mq_type_str(s, ty))
	flags: u8 = 0
	if type_is_affine(s, ty) { flags |= 1 }
	if s.tp.kinds.items[u32(ty)] == .Fn &&
		s.tp.fn_descs.items[s.tp.a.items[u32(ty)]].escape_mode == .Second_Class {
		flags |= 2
	}
	if ty == TY_INT || ty == TY_FLOAT { flags |= 4 }
	if ty == TY_STRING { flags |= 8 }
	if ty == TY_BOOL { flags |= 16 }
	mq_wr_u8(out, flags)
	return 0
}

@(private = "file")
mq_query_fn_sig :: proc(s: ^Sema, req: []u8, pos: ^u32, out: ^base.Byte_Builder) -> u8 {
	name, ok := mq_rd_str(req, pos)
	if !ok {
		return 3
	}
	for i := u32(1); i < s.fn_defs.count; i += 1 {
		fd := s.fn_defs.items[i]
		if get_sym_text(s, fd.name) != name {
			continue
		}
		mq_wr_str(out, name)
		ret_ty := base.INVALID_TYPE
		ft := resolve_type_root(&s.tp, fd.fn_type)
		if ft != base.INVALID_TYPE && s.tp.kinds.items[u32(ft)] == .Fn {
			ret_ty = resolve_type_root(&s.tp, s.tp.fn_descs.items[s.tp.a.items[u32(ft)]].ret_type)
		}
		mq_wr_str(out, mq_type_str(s, ret_ty))
		flags: u8 = 0
		if fd.eff_caps_len == 0 && !fd.is_cps { flags |= 1 }
		if fd.is_cps || .Async in fd.effect_flags { flags |= 2 }
		mq_wr_u8(out, flags)
		mq_wr_u32(out, u32(fd.eff_caps_len))
		for k := u32(0); k < u32(fd.eff_caps_len); k += 1 {
			cap := s.fn_eff_caps.items[fd.eff_caps_start + k]
			eff_name := get_sym_text(s, s.eff_defs.items[u32(cap.eff_def)].name)
			mq_wr_str(out, eff_name)
		}
		mq_wr_u32(out, u32(fd.params_len))
		for p := u32(0); p < u32(fd.params_len); p += 1 {
			lsym := s.fn_param_locals.items[fd.params_start + p]
			loc := s.locals.items[u32(lsym)]
			mq_wr_str(out, get_sym_text(s, loc.name))
			mq_wr_str(out, mq_type_str(s, resolve_type_root(&s.tp, loc.type_id)))
		}
		return 0
	}
	return 1
}

@(private = "file")
mq_query_escape_mode :: proc(s: ^Sema, req: []u8, pos: ^u32, out: ^base.Byte_Builder) -> u8 {
	nid, ok := mq_rd_u32(req, pos)
	if !ok || int(nid) >= len(s.node_esc) {
		return 1
	}
	en := s.node_esc[nid]
	if en == INVALID_ESC_NODE || u32(en) >= s.esc_modes.count {
		mq_wr_u8(out, 0)
		return 0
	}
	mode := s.esc_modes.items[u32(en)]
	mq_wr_u8(out, 0 if mode == .Second_Class else 2)
	return 0
}

@(private = "file")
mq_query_local_info :: proc(s: ^Sema, req: []u8, pos: ^u32, out: ^base.Byte_Builder) -> u8 {
	nid, ok := mq_rd_u32(req, pos)
	if !ok || int(nid) >= len(s.node_res) {
		return 1
	}
	nr := s.node_res[nid]
	if nr.kind != .Local || nr.id == 0 || nr.id >= s.locals.count {
		return 1
	}
	loc := s.locals.items[nr.id]
	mq_wr_str(out, get_sym_text(s, loc.name))
	mq_wr_str(out, mq_type_str(s, resolve_type_root(&s.tp, loc.type_id)))
	esc_val: u8 = 0
	if loc.esc_node != INVALID_ESC_NODE && u32(loc.esc_node) < s.esc_modes.count {
		esc_val = 0 if s.esc_modes.items[u32(loc.esc_node)] == .Second_Class else 2
	}
	mq_wr_u8(out, esc_val)
	flags: u8 = 0
	if loc.is_affine || type_is_affine(s, loc.type_id) { flags |= 1 }
	if loc.is_mutated || loc.mutated_by_do { flags |= 2 }
	mq_wr_u8(out, flags)
	return 0
}

@(private = "file")
mq_query_implements :: proc(s: ^Sema, req: []u8, pos: ^u32, out: ^base.Byte_Builder) -> u8 {
	ty_name, ok1 := mq_rd_str(req, pos)
	tr_name, ok2 := mq_rd_str(req, pos)
	if !ok1 || !ok2 {
		return 3
	}
	matched := false
	for impl in buf_slice(&s.abil_impls) {
		tn := get_sym_text(s, s.type_defs.items[u32(impl.type_def)].name)
		an := get_sym_text(s, s.abil_defs.items[u32(impl.abil_def)].name)
		if tn == ty_name && an == tr_name {
			matched = true
			break
		}
	}
	mq_wr_u8(out, 1 if matched else 0)
	return 0
}

@(private = "file")
mq_query_const_expr :: proc(s: ^Sema, req: []u8, pos: ^u32, out: ^base.Byte_Builder) -> u8 {
	nid_u32, ok := mq_rd_u32(req, pos)
	if !ok || nid_u32 == 0 || nid_u32 >= ast.ast_node_count(s.ast_mod) {
		return 1
	}
	nid := base.Node_Id(nid_u32)
	k := ast.ast_get_kind(s.ast_mod, nid)
	d := ast.ast_get_data(s.ast_mod, nid)
	if k == .Lit_Int {
		fl := ast.ast_get_flags(s.ast_mod, nid)
		iv := ast.ast_get_i64(s.ast_mod, d.a) if .Out_Of_Line_Pool in fl else i64(i32(d.a))
		mq_wr_u8(out, 1)
		mq_wr_u64(out, transmute(u64)iv)
		return 0
	}
	if k == .Lit_Bool {
		mq_wr_u8(out, 2)
		mq_wr_u8(out, 1 if d.a != 0 else 0)
		return 0
	}
	if k == .Lit_String {
		mq_wr_u8(out, 3)
		mq_wr_str(out, get_ast_string_lit(s, nid))
		return 0
	}
	return 1
}

@(private = "file")
mq_query_static_handler :: proc(s: ^Sema, req: []u8, pos: ^u32, out: ^base.Byte_Builder) -> u8 {
	eff_name, ok := mq_rd_str(req, pos)
	if !ok {
		return 3
	}
	for b in buf_slice(&s.handle_binds) {
		en := get_sym_text(s, s.eff_defs.items[u32(b.eff_def)].name)
		if en != eff_name {
			continue
		}
		hname := ""
		if b.hdl_def != INVALID_HDL_DEF && u32(b.hdl_def) < s.hdl_defs.count {
			hname = get_sym_text(s, s.hdl_defs.items[u32(b.hdl_def)].name)
		}
		mq_wr_str(out, en)
		mq_wr_str(out, hname)
		flags: u8 = 1
		if b.kind == .Inline_Eff {
			flags |= 2
		}
		mq_wr_u8(out, flags)
		return 0
	}
	return 1
}

@(private = "file")
mq_type_kind_str :: proc(k: Type_Def_Kind) -> string {
	switch k {
	case .Struct, .Record:
		return "struct"
	case .Variant:
		return "enum"
	case .Distinct:
		return "distinct"
	case .Alias:
		return "alias"
	case .Opaque_Extern:
		return "opaque"
	case .Invalid:
		return ""
	}
	unreachable()
}

@(private = "file")
mq_resolve_type_def_by_name :: proc(s: ^Sema, raw_name: string) -> (Type_Def_Id, bool) {
	name := raw_name
	for i := 0; i < len(name); i += 1 {
		if name[i] == '<' {
			name = name[:i]
			break
		}
	}
	if len(name) == 0 {
		return INVALID_TYPE_DEF, false
	}
	dot := -1
	for i := 0; i < len(name); i += 1 {
		if name[i] == '.' {
			dot = i
			break
		}
	}
	if dot > 0 && dot + 1 < len(name) {
		alias_str := name[:dot]
		base_str := name[dot + 1:]
		for imp in buf_slice(&s.imports) {
			if get_sym_text(s, imp.alias) != alias_str {
				continue
			}
			for i := u32(1); i < s.type_defs.count; i += 1 {
				td := s.type_defs.items[i]
				if td.is_imported && td.origin_module == imp.module_id &&
					get_sym_text(s, td.name) == base_str {
					return td.id, true
				}
			}
		}
		return INVALID_TYPE_DEF, false
	}
	for i := u32(1); i < s.type_defs.count; i += 1 {
		td := s.type_defs.items[i]
		if !td.is_imported && !td.is_builtin && get_sym_text(s, td.name) == name {
			return td.id, true
		}
	}
	for i := u32(1); i < s.type_defs.count; i += 1 {
		td := s.type_defs.items[i]
		if td.is_imported && get_sym_text(s, td.name) == name {
			return td.id, true
		}
	}
	return INVALID_TYPE_DEF, false
}

@(private = "file")
mq_wr_attr_range :: proc(s: ^Sema, out: ^base.Byte_Builder, start: u32, count: u16) {
	if count == 0 || start + u32(count) > s.attr_metas.count {
		mq_wr_u32(out, 0)
		return
	}
	mq_wr_u32(out, u32(count))
	for i := u32(0); i < u32(count); i += 1 {
		am := s.attr_metas.items[start + i]
		mq_wr_str(out, get_sym_text(s, am.name))
		mq_wr_str(out, get_sym_text(s, am.raw_args))
	}
}

@(private = "file")
mq_query_type_info :: proc(s: ^Sema, req: []u8, pos: ^u32, out: ^base.Byte_Builder) -> u8 {
	name, ok := mq_rd_str(req, pos)
	if !ok {
		return 3
	}
	td_id, found := mq_resolve_type_def_by_name(s, name)
	if !found {
		return 1
	}
	td := s.type_defs.items[u32(td_id)]
	mq_wr_str(out, get_sym_text(s, td.name))
	mq_wr_str(out, mq_type_kind_str(td.kind))
	base_str := ""
	if td.kind == .Distinct || td.kind == .Alias {
		base_str = mq_type_str(s, resolve_type_root(&s.tp, td.underlying_type))
	}
	mq_wr_str(out, base_str)
	mq_wr_attr_range(s, out, td.attrs_start, td.attrs_len)
	f_start := td.fields_start
	f_len := td.fields_len
	if f_len == 0 && td.ctors_len == 1 && td.ctors_start < s.ctor_defs.count {
		cd := s.ctor_defs.items[td.ctors_start]
		if cd.has_named_fields {
			f_start = cd.fields_start
			f_len = cd.fields_len
		}
	}
	if f_start + u32(f_len) > s.field_defs.count {
		f_len = 0
	}
	mq_wr_u32(out, u32(f_len))
	for i := u32(0); i < u32(f_len); i += 1 {
		fld := s.field_defs.items[f_start + i]
		mq_wr_str(out, get_sym_text(s, fld.name))
		mq_wr_str(out, mq_type_str(s, resolve_type_root(&s.tp, fld.type_id)))
		flags: u8 = 0
		if fld.has_default { flags |= 1 }
		if fld.is_mut { flags |= 2 }
		mq_wr_u8(out, flags)
		mq_wr_attr_range(s, out, fld.attrs_start, fld.attrs_len)
	}
	return 0
}

handle_macro_sema_query :: proc(
	s: ^Sema,
	req_bytes: []u8,
	out_buf: ^base.Byte_Builder,
) -> u8 {
	if s == nil || len(req_bytes) == 0 {
		return 1
	}
	kind := req_bytes[0]
	pos: u32 = 1
	if kind == 0 {
		return mq_query_node_type(s, req_bytes, &pos, out_buf)
	}
	if kind == 2 {
		return mq_query_fn_sig(s, req_bytes, &pos, out_buf)
	}
	if kind == 3 {
		return mq_query_type_info(s, req_bytes, &pos, out_buf)
	}
	if kind == 5 {
		return mq_query_escape_mode(s, req_bytes, &pos, out_buf)
	}
	if kind == 6 {
		return mq_query_local_info(s, req_bytes, &pos, out_buf)
	}
	if kind == 7 {
		return mq_query_implements(s, req_bytes, &pos, out_buf)
	}
	if kind == 9 {
		return mq_query_const_expr(s, req_bytes, &pos, out_buf)
	}
	if kind == 10 {
		return mq_query_static_handler(s, req_bytes, &pos, out_buf)
	}
	return 1
}
