package sema

import "exp:ast"
import "exp:base"

find_import_by_alias :: proc(s: ^Sema, alias: base.Str_Id) -> (Import_Binding, bool) {
	for imp in buf_slice(&s.imports) {
		if imp.alias == alias {
			return imp, true
		}
	}
	return Import_Binding{}, false
}

find_local_type_def :: proc(s: ^Sema, name: base.Str_Id) -> (Type_Def_Id, bool) {
	if len(s.local_type_idx.entries) > 0 {
		if id, ok := sym_index_find(&s.local_type_idx, name); ok {
			return Type_Def_Id(id), true
		}
		return INVALID_TYPE_DEF, false
	}
	builtin_hit := INVALID_TYPE_DEF
	for i := u32(1); i < s.type_defs.count; i += 1 {
		td := s.type_defs.items[i]
		if !td.is_imported && td.name == name {
			if !td.is_builtin {
				return td.id, true
			}
			builtin_hit = td.id
		}
	}
	if builtin_hit != INVALID_TYPE_DEF {
		return builtin_hit, true
	}
	return INVALID_TYPE_DEF, false
}

find_abil_def :: proc(s: ^Sema, name: base.Str_Id) -> (Abil_Def_Id, bool) {
	for i := u32(1); i < s.abil_defs.count; i += 1 {
		ad := s.abil_defs.items[i]
		if !ad.is_imported && ad.name == name {
			return ad.id, true
		}
	}
	for i := u32(1); i < s.abil_defs.count; i += 1 {
		ad := s.abil_defs.items[i]
		if ad.is_imported && ad.name == name {
			return ad.id, true
		}
	}
	return INVALID_ABIL_DEF, false
}

find_abil_by_method :: proc(s: ^Sema, method_name: base.Str_Id) -> (Abil_Def_Id, u16, bool) {
	for i := u32(1); i < s.abil_defs.count; i += 1 {
		ad := s.abil_defs.items[i]
		for m := u16(0); m < ad.methods_len; m += 1 {
			if s.abil_methods.items[ad.methods_start + u32(m)].name == method_name {
				return ad.id, m, true
			}
		}
	}
	return INVALID_ABIL_DEF, 0, false
}

find_local_fn_def :: proc(s: ^Sema, name: base.Str_Id) -> (Fn_Def_Id, bool) {
	if len(s.local_fn_idx.entries) > 0 {
		if id, ok := sym_index_find(&s.local_fn_idx, name); ok {
			return Fn_Def_Id(id), true
		}
		return INVALID_FN_DEF, false
	}
	for i := u32(1); i < s.fn_defs.count; i += 1 {
		fd := s.fn_defs.items[i]
		if !fd.is_imported && !fd.is_method && !fd.is_static_fn && !fd.is_synth_hdl_ctor &&
		   fd.name == name {
			return fd.id, true
		}
	}
	return INVALID_FN_DEF, false
}

find_local_bind_def :: proc(s: ^Sema, name: base.Str_Id) -> (Bind_Def_Id, bool) {
	if len(s.local_bind_idx.entries) > 0 {
		if id, ok := sym_index_find(&s.local_bind_idx, name); ok {
			return Bind_Def_Id(id), true
		}
		return INVALID_BIND_DEF, false
	}
	for i := u32(1); i < s.bind_defs.count; i += 1 {
		bd := s.bind_defs.items[i]
		if !bd.is_imported && bd.owner_type == base.INVALID_STR && bd.name == name {
			return bd.id, true
		}
	}
	return INVALID_BIND_DEF, false
}

link_type_method :: proc(s: ^Sema, r_def: Type_Def_Id, fn_id: Fn_Def_Id) {
	if r_def == INVALID_TYPE_DEF || fn_id == INVALID_FN_DEF {
		return
	}
	td := &s.type_defs.items[u32(r_def)]
	s.fn_defs.items[u32(fn_id)].next_type_method = td.first_method_fn
	td.first_method_fn = fn_id
}

@(private = "file")
has_type_method_def :: proc(s: ^Sema, r_def: Type_Def_Id, name: base.Str_Id) -> bool {
	if r_def == INVALID_TYPE_DEF {
		return false
	}
	cur_fn := s.type_defs.items[u32(r_def)].first_method_fn
	for cur_fn != INVALID_FN_DEF {
		fd := s.fn_defs.items[u32(cur_fn)]
		if fd.name == name {
			return true
		}
		cur_fn = fd.next_type_method
	}
	return false
}

find_method_on_type :: proc(
	s: ^Sema,
	type_def: Type_Def_Id,
	name: base.Str_Id,
) -> (Fn_Def_Id, bool) {
	if s.indices_built && !s.has_any_methods {
		return INVALID_FN_DEF, false
	}
	cur := type_def
	for step := u32(0); step < 32 && cur != INVALID_TYPE_DEF; step += 1 {
		cur_fn := s.type_defs.items[u32(cur)].first_method_fn
		for cur_fn != INVALID_FN_DEF {
			fd := s.fn_defs.items[u32(cur_fn)]
			if fd.is_method && fd.name == name {
				return fd.id, true
			}
			cur_fn = fd.next_type_method
		}
		cur = s.type_defs.items[u32(cur)].super_type
	}
	return INVALID_FN_DEF, false
}

find_static_on_type :: proc(
	s: ^Sema,
	type_def: Type_Def_Id,
	name: base.Str_Id,
) -> (Fn_Def_Id, bool) {
	if s.indices_built && !s.has_any_statics {
		return INVALID_FN_DEF, false
	}
	for i := u32(1); i < s.fn_defs.count; i += 1 {
		fd := s.fn_defs.items[i]
		if fd.is_static_fn && fd.recv_type_def == type_def && fd.name == name {
			return fd.id, true
		}
	}
	return INVALID_FN_DEF, false
}

find_ctor_in_type :: proc(
	s: ^Sema,
	type_def: Type_Def_Id,
	name: base.Str_Id,
) -> (Ctor_Def_Id, bool) {
	td := s.type_defs.items[u32(type_def)]
	for i := u32(0); i < u32(td.ctors_len); i += 1 {
		cd := s.ctor_defs.items[td.ctors_start + i]
		if cd.name == name {
			return cd.id, true
		}
	}
	return INVALID_CTOR_DEF, false
}

find_eff_def :: proc(s: ^Sema, name: base.Str_Id) -> (Eff_Def_Id, bool) {
	for i := u32(1); i < s.eff_defs.count; i += 1 {
		ed := s.eff_defs.items[i]
		if !ed.is_imported && ed.name == name {
			return ed.id, true
		}
	}
	for i := u32(1); i < s.eff_defs.count; i += 1 {
		if s.eff_defs.items[i].name == name {
			return s.eff_defs.items[i].id, true
		}
	}
	return INVALID_EFF_DEF, false
}

find_imported_eff :: proc(
	s: ^Sema,
	mod_id: base.Module_Id,
	name: base.Str_Id,
) -> (Eff_Def_Id, bool) {
	for i := u32(1); i < s.eff_defs.count; i += 1 {
		ed := s.eff_defs.items[i]
		if ed.is_imported && ed.origin_module == mod_id && ed.name == name {
			return ed.id, true
		}
	}
	return INVALID_EFF_DEF, false
}

find_hdl_def :: proc(s: ^Sema, name: base.Str_Id) -> (Hdl_Def_Id, bool) {
	for i := u32(1); i < s.hdl_defs.count; i += 1 {
		hd := s.hdl_defs.items[i]
		if !hd.is_imported && hd.name == name {
			return hd.id, true
		}
	}
	for i := u32(1); i < s.hdl_defs.count; i += 1 {
		if s.hdl_defs.items[i].name == name {
			return s.hdl_defs.items[i].id, true
		}
	}
	return INVALID_HDL_DEF, false
}

find_imported_hdl :: proc(
	s: ^Sema,
	mod_id: base.Module_Id,
	name: base.Str_Id,
) -> (Hdl_Def_Id, bool) {
	for i := u32(1); i < s.hdl_defs.count; i += 1 {
		hd := s.hdl_defs.items[i]
		if hd.is_imported && hd.origin_module == mod_id && hd.name == name {
			return hd.id, true
		}
	}
	return INVALID_HDL_DEF, false
}

find_imported_fn :: proc(s: ^Sema, mod_id: base.Module_Id, name: base.Str_Id) -> (Fn_Def_Id, bool) {
	for i := u32(1); i < s.fn_defs.count; i += 1 {
		fd := s.fn_defs.items[i]
		if fd.is_imported && fd.origin_module == mod_id && !fd.is_method &&
		   !fd.is_synth_hdl_ctor && fd.name == name {
			return fd.id, true
		}
	}
	return INVALID_FN_DEF, false
}

find_imported_synth_hdl_ctor :: proc(
	s: ^Sema,
	mod_id: base.Module_Id,
	name: base.Str_Id,
) -> (Fn_Def_Id, bool) {
	for i := u32(1); i < s.fn_defs.count; i += 1 {
		fd := s.fn_defs.items[i]
		if fd.is_imported && fd.origin_module == mod_id && fd.is_synth_hdl_ctor &&
		   fd.name == name {
			return fd.id, true
		}
	}
	return INVALID_FN_DEF, false
}

find_imported_bind :: proc(
	s: ^Sema,
	mod_id: base.Module_Id,
	name: base.Str_Id,
) -> (Bind_Def_Id, bool) {
	for i := u32(1); i < s.bind_defs.count; i += 1 {
		bd := s.bind_defs.items[i]
		if bd.is_imported && bd.origin_module == mod_id && bd.name == name {
			return bd.id, true
		}
	}
	return INVALID_BIND_DEF, false
}

find_imported_type :: proc(
	s: ^Sema,
	mod_id: base.Module_Id,
	name: base.Str_Id,
) -> (Type_Def_Id, bool) {
	for b in buf_slice(&s.imported_type_bindings) {
		if b.module_id == mod_id && b.name == name {
			return b.type_def, true
		}
	}
	for i := u32(1); i < s.type_defs.count; i += 1 {
		td := s.type_defs.items[i]
		if td.is_imported && td.origin_module == mod_id && td.name == name {
			return td.id, true
		}
	}
	return INVALID_TYPE_DEF, false
}

find_imported_ctor :: proc(
	s: ^Sema,
	mod_id: base.Module_Id,
	name: base.Str_Id,
	expected_td: Type_Def_Id = INVALID_TYPE_DEF,
) -> (Ctor_Def_Id, u32) {
	hit := INVALID_CTOR_DEF
	cnt: u32 = 0
	for i := u32(1); i < s.ctor_defs.count; i += 1 {
		cd := s.ctor_defs.items[i]
		if cd.name != name {
			continue
		}
		td := s.type_defs.items[u32(cd.owner_type)]
		if !td.is_imported || td.origin_module != mod_id {
			continue
		}
		if expected_td != INVALID_TYPE_DEF && cd.owner_type == expected_td {
			return cd.id, 1
		}
		hit = cd.id
		cnt += 1
	}
	return hit, cnt
}

@(private = "file")
extract_import_alias_text :: proc(path: string) -> string {
	start := 0
	for i := 0; i < len(path); i += 1 {
		if path[i] == '/' || path[i] == '\\' {
			start = i + 1
		}
	}
	seg := path[start:]
	if len(seg) > 4 && seg[len(seg) - 4:] == ".exp" {
		seg = seg[:len(seg) - 4]
	}
	return seg
}

@(private = "file")
strip_rel_prefix :: proc(path: string) -> string {
	cur := path
	for {
		if len(cur) >= 3 && cur[:3] == "../" {
			cur = cur[3:]
			continue
		}
		if len(cur) >= 2 && cur[:2] == "./" {
			cur = cur[2:]
			continue
		}
		break
	}
	return cur
}

@(private = "file")
find_provided_import :: proc(s: ^Sema, path: string) -> (Imported_Module, bool) {
	norm := strip_rel_prefix(path)
	for imp in s.provided_imports {
		if imp.path == path || strip_rel_prefix(imp.path) == norm {
			return imp, true
		}
	}
	return Imported_Module{}, false
}

@(private = "file")
find_existing_type_for_import :: proc(
	dst: ^Sema,
	orig_mod: base.Module_Id,
	st: Type_Def,
) -> (Type_Def_Id, bool) {
	for i := u32(1); i < dst.type_defs.count; i += 1 {
		dt := dst.type_defs.items[i]
		if st.is_builtin && dt.is_builtin && dt.name == st.name {
			return dt.id, true
		}
		if dt.origin_module == orig_mod && dt.name == st.name {
			return dt.id, true
		}
		if st.kind == .Opaque_Extern && dt.kind == .Opaque_Extern &&
		   st.extern_ts_name != base.INVALID_STR && dt.extern_ts_name == st.extern_ts_name {
			return dt.id, true
		}
	}
	return INVALID_TYPE_DEF, false
}

clone_attr_metas :: proc(
	dst: ^Sema,
	src: ^Sema,
	start: u32,
	count: u16,
) -> (u32, bool) {
	dst_start := dst.attr_metas.count
	if count == 0 || start + u32(count) > src.attr_metas.count {
		return dst_start, true
	}
	same_interner := dst.interner == src.interner
	for i := u32(0); i < u32(count); i += 1 {
		am := src.attr_metas.items[start + i]
		nam := am
		if !same_interner {
			if am.name != base.INVALID_STR {
				nam.name, _ = base.intern_string(dst.interner, get_sym_text(src, am.name))
			}
			if am.raw_args != base.INVALID_STR {
				nam.raw_args, _ = base.intern_string(dst.interner, get_sym_text(src, am.raw_args))
			}
		}
		if _, ok := buf_push(&dst.attr_metas, dst.comp_alloc, nam); !ok {
			return dst_start, false
		}
	}
	return dst_start, true
}

@(private = "file")
extract_attr_raw_args :: proc(s: ^Sema, attr_node: base.Node_Id) -> base.Str_Id {
	sp := ast.ast_get_span(s.ast_mod, attr_node)
	if int(sp.end_bytes) > len(s.source) || sp.start_bytes > sp.end_bytes {
		return base.INVALID_STR
	}
	txt := s.source[sp.start_bytes:sp.end_bytes]
	lp := -1
	for i := 0; i < len(txt); i += 1 {
		if txt[i] == '(' {
			lp = i
			break
		}
	}
	if lp < 0 {
		return base.INVALID_STR
	}
	rp := -1
	for i := len(txt) - 1; i > lp; i -= 1 {
		if txt[i] == ')' {
			rp = i
			break
		}
	}
	if rp <= lp {
		return base.INVALID_STR
	}
	lo := lp + 1
	hi := rp
	for lo < hi && (txt[lo] == ' ' || txt[lo] == '\t' || txt[lo] == '\n' || txt[lo] == '\r') {
		lo += 1
	}
	for hi > lo && (txt[hi - 1] == ' ' || txt[hi - 1] == '\t' || txt[hi - 1] == '\n' ||
		txt[hi - 1] == '\r') {
		hi -= 1
	}
	if lo >= hi {
		return base.INVALID_STR
	}
	sym, _ := base.intern_string(s.interner, txt[lo:hi])
	return sym
}

@(private = "file")
record_attr_node_meta :: proc(s: ^Sema, attr_node: base.Node_Id) {
	ad := ast.ast_get_data(s.ast_mod, attr_node)
	aitems := ast.ast_get_extra_slice(s.ast_mod, ad.a, ad.b)
	if len(aitems) == 0 {
		return
	}
	name_sym := map_ast_str(s, base.Str_Id(aitems[0]))
	raw_args := extract_attr_raw_args(s, attr_node)
	_, _ = buf_push(&s.attr_metas, s.comp_alloc, Attr_Meta{name = name_sym, raw_args = raw_args})
}

@(private = "file")
record_member_attrs_for_node :: proc(s: ^Sema, owner_node: base.Node_Id) -> (u32, u16) {
	start := s.attr_metas.count
	for entry in ast.ast_get_member_attrs(s.ast_mod) {
		if entry.owner_node == owner_node {
			record_attr_node_meta(s, entry.attr_node)
		}
	}
	return start, u16(s.attr_metas.count - start)
}

@(private = "file")
record_imported_type_binding :: proc(
	dst: ^Sema,
	mod_id: base.Module_Id,
	name: base.Str_Id,
	did: Type_Def_Id,
) {
	for b in buf_slice(&dst.imported_type_bindings) {
		if b.module_id == mod_id && b.name == name {
			return
		}
	}
	_, _ = buf_push(&dst.imported_type_bindings, dst.comp_alloc, Imported_Type_Binding{
		module_id = mod_id,
		name      = name,
		type_def  = did,
	})
}

@(private = "file")
import_types_from_mod :: proc(
	dst: ^Sema,
	src: ^Sema,
	mod_id: base.Module_Id,
	type_map: []Type_Def_Id,
) {
	newly_added := make([]bool, src.type_defs.count, dst.scratch_alloc)
	defer delete(newly_added, dst.scratch_alloc)
	for i := u32(1); i < src.type_defs.count; i += 1 {
		st := src.type_defs.items[i]
		if !st.is_exported && !st.is_imported && !st.is_builtin {
			continue
		}
		orig := st.origin_module if (st.is_imported || st.is_builtin) else mod_id
		if existing, found := find_existing_type_for_import(dst, orig, st); found {
			type_map[i] = existing
			if st.is_exported && !st.is_imported {
				record_imported_type_binding(dst, mod_id, st.name, existing)
			}
			continue
		}
		new_idx, ok := buf_push(&dst.type_defs, dst.comp_alloc, Type_Def{
			name               = st.name,
			kind               = st.kind,
			span               = st.span,
			origin_module      = orig,
			is_imported        = true,
			is_single_ctor_rec = st.is_single_ctor_rec,
			has_mut_fields     = st.has_mut_fields,
			is_affine          = st.is_affine,
			tparams_len        = st.tparams_len,
			extern_ts_name     = st.extern_ts_name,
		})
		if !ok {
			continue
		}
		did := Type_Def_Id(new_idx)
		dst.type_defs.items[new_idx].id = did
		type_map[i] = did
		newly_added[i] = true
		if st.is_exported && !st.is_imported {
			record_imported_type_binding(dst, mod_id, st.name, did)
		}
	}
	for i := u32(1); i < src.type_defs.count; i += 1 {
		did := type_map[i]
		if did == INVALID_TYPE_DEF {
			continue
		}
		st := src.type_defs.items[i]
		if st.super_type != INVALID_TYPE_DEF && int(u32(st.super_type)) < len(type_map) {
			mapped_sup := type_map[u32(st.super_type)]
			cur_sup := dst.type_defs.items[u32(did)].super_type
			if mapped_sup != INVALID_TYPE_DEF && cur_sup == INVALID_TYPE_DEF {
				dst.type_defs.items[u32(did)].super_type = mapped_sup
			}
		}
		if (st.is_exported && !st.is_imported) || (newly_added[i] && !st.is_builtin) {
			import_type_body_from_mod(dst, src, st, did, type_map)
		}
	}
}

@(private = "file")
import_type_body_from_mod :: proc(
	dst: ^Sema,
	src: ^Sema,
	st: Type_Def,
	did: Type_Def_Id,
	type_map: []Type_Def_Id,
) {
	dt := &dst.type_defs.items[u32(did)]
	dt.underlying_type = clone_type_from_sema(dst, src, st.underlying_type, type_map)
	ta_start, _ := clone_attr_metas(dst, src, st.attrs_start, st.attrs_len)
	dt.attrs_start = ta_start
	dt.attrs_len = st.attrs_len
	dt.fields_start = dst.field_defs.count
	for f := u32(0); f < u32(st.fields_len); f += 1 {
		sf := src.field_defs.items[st.fields_start + f]
		nf := sf
		nf.default_node = base.INVALID_NODE
		nf.type_id = clone_type_from_sema(dst, src, sf.type_id, type_map)
		fa_start, _ := clone_attr_metas(dst, src, sf.attrs_start, sf.attrs_len)
		nf.attrs_start = fa_start
		nf.attrs_len = sf.attrs_len
		_, _ = buf_push(&dst.field_defs, dst.comp_alloc, nf)
	}
	dt.fields_len = st.fields_len
	dt.ctors_start = dst.ctor_defs.count
	for c := u32(0); c < u32(st.ctors_len); c += 1 {
		sc := src.ctor_defs.items[st.ctors_start + c]
		f_start := dst.field_defs.count
		for f := u32(0); f < u32(sc.fields_len); f += 1 {
			sf := src.field_defs.items[sc.fields_start + f]
			nf := sf
			nf.default_node = base.INVALID_NODE
			nf.type_id = clone_type_from_sema(dst, src, sf.type_id, type_map)
			fa_start, _ := clone_attr_metas(dst, src, sf.attrs_start, sf.attrs_len)
			nf.attrs_start = fa_start
			nf.attrs_len = sf.attrs_len
			_, _ = buf_push(&dst.field_defs, dst.comp_alloc, nf)
		}
		ca_start, _ := clone_attr_metas(dst, src, sc.attrs_start, sc.attrs_len)
		c_idx, ok := buf_push(&dst.ctor_defs, dst.comp_alloc, Ctor_Def{
			owner_type       = did,
			name             = sc.name,
			tag              = sc.tag,
			fields_start     = f_start,
			fields_len       = sc.fields_len,
			has_named_fields = sc.has_named_fields,
			span             = sc.span,
			attrs_start      = ca_start,
			attrs_len        = sc.attrs_len,
		})
		if ok {
			dst.ctor_defs.items[c_idx].id = Ctor_Def_Id(c_idx)
		}
	}
	dt.ctors_len = st.ctors_len
}

find_existing_eff_for_import :: proc(
	dst: ^Sema,
	orig_mod: base.Module_Id,
	name: base.Str_Id,
) -> (Eff_Def_Id, bool) {
	for i := u32(1); i < dst.eff_defs.count; i += 1 {
		de := dst.eff_defs.items[i]
		if de.origin_module == orig_mod && de.name == name {
			return de.id, true
		}
	}
	return INVALID_EFF_DEF, false
}

@(private = "file")
clone_eff_ops_from_mod :: proc(
	dst: ^Sema,
	src: ^Sema,
	se: Eff_Def,
	type_map: []Type_Def_Id,
) -> (u32, u16) {
	ops_start := dst.eff_ops.count
	for oi := u32(0); oi < u32(se.ops_len); oi += 1 {
		so := src.eff_ops.items[se.ops_start + oi]
		ps_start := dst.eff_op_params.count
		for pi := u32(0); pi < u32(so.params_len); pi += 1 {
			pt := clone_type_from_sema(
				dst, src, src.eff_op_params.items[so.params_start + pi], type_map,
			)
			_, _ = buf_push(&dst.eff_op_params, dst.comp_alloc, pt)
			pname := base.INVALID_STR
			if so.params_start + pi < src.eff_op_param_names.count {
				raw_pn := src.eff_op_param_names.items[so.params_start + pi]
				if raw_pn != base.INVALID_STR {
					pname, _ = base.intern_string(dst.interner, get_sym_text(src, raw_pn))
				}
			}
			_, _ = buf_push(&dst.eff_op_param_names, dst.comp_alloc, pname)
		}
		rt := clone_type_from_sema(dst, src, so.ret_type, type_map)
		er := clone_row_from_sema(dst, src, so.effect_row, type_map, 0)
		fr := clone_row_from_sema(dst, src, so.error_row, type_map, 0)
		oa_start, _ := clone_attr_metas(dst, src, so.attrs_start, so.attrs_len)
		_, _ = buf_push(&dst.eff_ops, dst.comp_alloc, Eff_Op_Def{
			name         = so.name,
			op_index     = so.op_index,
			params_start = ps_start,
			params_len   = so.params_len,
			ret_type     = rt,
			effect_row   = er,
			error_row    = fr,
			attrs_start  = oa_start,
			attrs_len    = so.attrs_len,
		})
	}
	return ops_start, se.ops_len
}

@(private = "file")
map_src_eff_to_dst :: proc(
	dst: ^Sema,
	src: ^Sema,
	src_mod_id: base.Module_Id,
	src_eff: Eff_Def_Id,
) -> Eff_Def_Id {
	if src_eff == INVALID_EFF_DEF || u32(src_eff) >= src.eff_defs.count {
		return INVALID_EFF_DEF
	}
	se := src.eff_defs.items[u32(src_eff)]
	orig := se.origin_module if (se.is_imported || se.is_builtin) else src_mod_id
	if eid, ok := find_existing_eff_for_import(dst, orig, se.name); ok {
		return eid
	}
	if eid, ok := find_eff_def(dst, se.name); ok {
		return eid
	}
	return INVALID_EFF_DEF
}

@(private = "file")
import_effects_from_mod :: proc(
	dst: ^Sema,
	src: ^Sema,
	mod_id: base.Module_Id,
	type_map: []Type_Def_Id,
) {
	mapped, ok := alloc_zero_slice(dst.scratch_alloc, Eff_Def_Id, src.eff_defs.count)
	if !ok {
		return
	}
	defer free_typed_slice(dst.scratch_alloc, mapped)
	for i := u32(1); i < src.eff_defs.count; i += 1 {
		se := src.eff_defs.items[i]
		if (!se.is_exported && !se.is_imported) || se.is_builtin {
			continue
		}
		orig := se.origin_module if se.is_imported else mod_id
		if existing, exists := find_existing_eff_for_import(dst, orig, se.name); exists {
			mapped[i] = existing
			continue
		}
		orig_mn_sym := se.origin_mod_name if se.origin_mod_name != base.INVALID_STR else src.module_name
		mn, _ := base.intern_string(dst.interner, get_sym_text(src, orig_mn_sym))
		ea_start, _ := clone_attr_metas(dst, src, se.attrs_start, se.attrs_len)
		e_idx, eok := buf_push(&dst.eff_defs, dst.comp_alloc, Eff_Def{
			name            = se.name,
			origin_module   = orig,
			origin_mod_name = mn,
			is_imported     = true,
			tparams_len     = se.tparams_len,
			attrs_start     = ea_start,
			attrs_len       = se.attrs_len,
		})
		if eok {
			dst.eff_defs.items[e_idx].id = Eff_Def_Id(e_idx)
			mapped[i] = Eff_Def_Id(e_idx)
		}
	}
	for i := u32(1); i < src.eff_defs.count; i += 1 {
		if mapped[i] == INVALID_EFF_DEF {
			continue
		}
		se := src.eff_defs.items[i]
		de := &dst.eff_defs.items[u32(mapped[i])]
		if de.ops_len == 0 && se.ops_len > 0 {
			de.ops_start, de.ops_len = clone_eff_ops_from_mod(dst, src, se, type_map)
		}
	}
}

@(private = "file")
import_handlers_from_mod :: proc(
	dst: ^Sema,
	src: ^Sema,
	mod_id: base.Module_Id,
	type_map: []Type_Def_Id,
) {
	for i := u32(1); i < src.hdl_defs.count; i += 1 {
		sh := src.hdl_defs.items[i]
		if !sh.is_exported || sh.is_imported || sh.target_eff == INVALID_EFF_DEF {
			continue
		}
		dst_eff := map_src_eff_to_dst(dst, src, mod_id, sh.target_eff)
		if dst_eff == INVALID_EFF_DEF {
			continue
		}
		ta_start := dst.hdl_target_args.count
		for ti := u32(0); ti < u32(sh.target_args_len); ti += 1 {
			at := clone_type_from_sema(
				dst, src, src.hdl_target_args.items[sh.target_args_start + ti], type_map,
			)
			_, _ = buf_push(&dst.hdl_target_args, dst.comp_alloc, at)
		}
		p_start := dst.fn_param_locals.count
		for pi := u32(0); pi < u32(sh.params_len); pi += 1 {
			sp := src.locals.items[u32(src.fn_param_locals.items[sh.params_start + pi])]
			pt := clone_type_from_sema(dst, src, sp.type_id, type_map)
			pname, _ := base.intern_string(dst.interner, get_sym_text(src, sp.name))
			l_idx, lok := buf_push(&dst.locals, dst.comp_alloc, Local_Var_Desc{
				name = pname, type_id = pt, is_param = true,
				esc_node = new_esc_node(dst, .First_Class),
			})
			if lok {
				dst.locals.items[l_idx].id = Local_Sym(l_idx)
				_, _ = buf_push(&dst.fn_param_locals, dst.comp_alloc, Local_Sym(l_idx))
			}
		}
		rc_start := dst.hdl_req_caps.count
		for ci := u32(0); ci < u32(sh.req_caps_len); ci += 1 {
			ce := map_src_eff_to_dst(dst, src, mod_id, src.hdl_req_caps.items[sh.req_caps_start + ci])
			if ce != INVALID_EFF_DEF {
				_, _ = buf_push(&dst.hdl_req_caps, dst.comp_alloc, ce)
			}
		}
		sort_eff_def_ids_canonical(dst, dst.hdl_req_caps.items[rc_start:dst.hdl_req_caps.count])
		hty := clone_type_from_sema(dst, src, sh.handler_type, type_map)
		req_eff := clone_row_from_sema(dst, src, sh.req_eff_row, type_map, 0)
		req_err := clone_row_from_sema(dst, src, sh.req_err_row, type_map, 0)
		ctor_sym := make_synth_hdl_ctor_sym(dst, sh.name)
		ctor_fn, _ := find_imported_synth_hdl_ctor(dst, mod_id, ctor_sym)
		h_idx, hok := buf_push(&dst.hdl_defs, dst.comp_alloc, Hdl_Def{
			name = sh.name, origin_module = mod_id, is_imported = true, is_checked = true,
			target_eff = dst_eff, target_args_start = ta_start, target_args_len = sh.target_args_len,
			params_start = p_start, params_len = u16(dst.fn_param_locals.count - p_start),
			shape = sh.shape, cap_class = sh.cap_class, handler_type = hty,
			req_eff_row = req_eff, req_err_row = req_err,
			req_caps_start = rc_start, req_caps_len = u16(dst.hdl_req_caps.count - rc_start),
			ctor_fn = ctor_fn,
		})
		if hok {
			dst.hdl_defs.items[h_idx].id = Hdl_Def_Id(h_idx)
		}
	}
}

@(private = "file")
import_abils_from_mod :: proc(
	dst: ^Sema,
	src: ^Sema,
	mod_id: base.Module_Id,
	type_map: []Type_Def_Id,
) {
	for i := u32(1); i < src.abil_defs.count; i += 1 {
		sa := src.abil_defs.items[i]
		if !sa.is_exported || sa.is_builtin || sa.is_imported {
			continue
		}
		m_start := dst.abil_methods.count
		for m := u32(0); m < u32(sa.methods_len); m += 1 {
			sm := src.abil_methods.items[sa.methods_start + m]
			ps_start := dst.abil_method_ps.count
			for p := u32(0); p < u32(sm.params_len); p += 1 {
				pt := clone_type_from_sema(
					dst, src, src.abil_method_ps.items[sm.params_start + p], type_map,
				)
				_, _ = buf_push(&dst.abil_method_ps, dst.comp_alloc, pt)
			}
			rt := clone_type_from_sema(dst, src, sm.ret_type, type_map)
			_, _ = buf_push(&dst.abil_methods, dst.comp_alloc, Abil_Method_Def{
				name = sm.name, params_start = ps_start, params_len = sm.params_len, ret_type = rt,
			})
		}
		a_idx, aok := buf_push(&dst.abil_defs, dst.comp_alloc, Abil_Def{
			name = sa.name, origin_module = mod_id, is_imported = true,
			methods_start = m_start, methods_len = sa.methods_len,
		})
		if aok {
			dst.abil_defs.items[a_idx].id = Abil_Def_Id(a_idx)
		}
	}
}

@(private = "file")
mark_exported_super_ancestors :: proc(src: ^Sema, dst: ^Sema) -> []bool {
	used, ok := alloc_zero_slice(dst.scratch_alloc, bool, src.type_defs.count)
	if !ok {
		return nil
	}
	for i := u32(1); i < src.type_defs.count; i += 1 {
		st := src.type_defs.items[i]
		if (!st.is_exported || st.is_imported) && !(st.is_builtin && st.super_type != INVALID_TYPE_DEF) {
			continue
		}
		cur := st.super_type
		for step := u32(0); step < 32 && cur != INVALID_TYPE_DEF; step += 1 {
			if u32(cur) >= src.type_defs.count || used[u32(cur)] {
				break
			}
			used[u32(cur)] = true
			cur = src.type_defs.items[u32(cur)].super_type
		}
	}
	return used
}

@(private = "file")
clone_fn_param_field_escs :: proc(dst: ^Sema, src: ^Sema, sf: Fn_Def) -> (u32, u16) {
	pfe_start := dst.fn_param_f_escs.count
	for fi := u32(0); fi < u32(sf.param_field_esc_len); fi += 1 {
		pfe := src.fn_param_f_escs.items[sf.param_field_esc_start + fi]
		fsym, _ := base.intern_string(dst.interner, get_sym_text(src, pfe.field_sym))
		_, _ = buf_push(&dst.fn_param_f_escs, dst.comp_alloc, Param_Field_Esc{
			param_idx = pfe.param_idx, field_sym = fsym,
		})
	}
	return pfe_start, u16(dst.fn_param_f_escs.count - pfe_start)
}

@(private = "file")
import_binds_from_mod :: proc(
	dst: ^Sema,
	src: ^Sema,
	mod_id: base.Module_Id,
	type_map: []Type_Def_Id,
) {
	for i := u32(1); i < src.bind_defs.count; i += 1 {
		sb := src.bind_defs.items[i]
		if !sb.is_exported || sb.is_imported {
			continue
		}
		b_ty := clone_type_from_sema(dst, src, sb.type_id, type_map)
		b_idx, bok := buf_push(&dst.bind_defs, dst.comp_alloc, Bind_Def{
			name = sb.name, owner_type = sb.owner_type, origin_module = mod_id,
			is_imported = true, type_id = b_ty,
		})
		if bok {
			dst.bind_defs.items[b_idx].id = Bind_Def_Id(b_idx)
		}
	}
}

@(private = "file")
import_decls_from_mod :: proc(dst: ^Sema, imp: Imported_Module) {
	src := imp.sema_ctx
	if src == nil {
		return
	}
	type_map, ok := alloc_zero_slice(dst.scratch_alloc, Type_Def_Id, src.type_defs.count)
	if !ok {
		return
	}
	defer free_typed_slice(dst.scratch_alloc, type_map)
	anc_used := mark_exported_super_ancestors(src, dst)
	defer free_typed_slice(dst.scratch_alloc, anc_used)
	import_types_from_mod(dst, src, imp.module_id, type_map)
	import_effects_from_mod(dst, src, imp.module_id, type_map)
	import_abils_from_mod(dst, src, imp.module_id, type_map)
	import_exported_macros(dst, src, imp.module_id)
	for i := u32(1); i < src.fn_defs.count; i += 1 {
		sf := src.fn_defs.items[i]
		is_direct := sf.is_exported && !sf.is_imported
		is_anc := int(u32(sf.recv_type_def)) < len(anc_used) && anc_used[u32(sf.recv_type_def)]
		is_trans_ext := sf.is_imported && sf.is_method && (.Extern in sf.attrs) && is_anc
		if !is_direct && !is_trans_ext {
			continue
		}
		r_def := INVALID_TYPE_DEF
		if u32(sf.recv_type_def) < src.type_defs.count {
			r_def = type_map[u32(sf.recv_type_def)]
		}
		if sf.is_method && r_def != INVALID_TYPE_DEF && has_type_method_def(dst, r_def, sf.name) {
			continue
		}
		cloned_ty := clone_type_from_sema(dst, src, sf.fn_type, type_map)
		throws_ty := clone_type_from_sema(dst, src, sf.throws_sema_ty, type_map)
		orig_mod := sf.origin_module if sf.is_imported else imp.module_id
		pfe_start, pfe_len := clone_fn_param_field_escs(dst, src, sf)
		f_idx, fok := buf_push(&dst.fn_defs, dst.comp_alloc, Fn_Def{
			name = sf.name, recv_type_name = sf.recv_type_name, recv_type_def = r_def,
			origin_module = orig_mod, is_imported = true, is_method = sf.is_method,
			is_static_fn = sf.is_static_fn, is_synth_default = sf.is_synth_default,
			is_synth_hdl_ctor = sf.is_synth_hdl_ctor,
			attrs = sf.attrs, ext_meta = sf.ext_meta, throws_sema_ty = throws_ty,
			throws_ctor_tag = sf.throws_ctor_tag, fn_type = cloned_ty, params_len = sf.params_len,
			param_esc_mask = sf.param_esc_mask,
			param_field_esc_start = pfe_start, param_field_esc_len = pfe_len,
		})
		if fok {
			dst.fn_defs.items[f_idx].id = Fn_Def_Id(f_idx)
			if sf.is_method && r_def != INVALID_TYPE_DEF {
				link_type_method(dst, r_def, Fn_Def_Id(f_idx))
				if sf.name == dst.prelude.s_close && !(.Extern in sf.attrs) &&
				   dst.type_defs.items[u32(r_def)].close_fn == INVALID_FN_DEF {
					dst.type_defs.items[u32(r_def)].close_fn = Fn_Def_Id(f_idx)
				}
			}
		}
	}
	import_handlers_from_mod(dst, src, imp.module_id, type_map)
	import_binds_from_mod(dst, src, imp.module_id, type_map)
}

@(private = "file")
collect_import_decl :: proc(s: ^Sema, node: base.Node_Id) {
	data := ast.ast_get_data(s.ast_mod, node)
	span := ast.ast_get_span(s.ast_mod, node)
	alias := map_ast_str(s, base.Str_Id(data.a))
	str_node := base.Node_Id(data.b)
	path := get_ast_string_lit(s, str_node)
	if alias == base.INVALID_STR {
		alias_txt := extract_import_alias_text(path)
		if len(alias_txt) == 0 {
			emit_sema_error(s, .E0020_Invalid_Import_Declaration, span, "empty import path")
			return
		}
		alias, _ = base.intern_string(s.interner, alias_txt)
	}
	prov, found := find_provided_import(s, path)
	mod_id := prov.module_id if found else base.Module_Id(s.imports.count + 100)
	_, _ = buf_push(&s.imports, s.comp_alloc, Import_Binding{
		alias      = alias,
		path       = path,
		ast_node   = node,
		span       = span,
		source_mod = prov.sema_ctx if found else nil,
		module_id  = mod_id,
	})
	if found {
		import_decls_from_mod(s, prov)
	}
}

@(private = "file")
collect_type_decl_header :: proc(s: ^Sema, node: base.Node_Id) {
	data := ast.ast_get_data(s.ast_mod, node)
	flags := ast.ast_get_flags(s.ast_mod, node)
	span := ast.ast_get_span(s.ast_mod, node)
	extra := ast.ast_get_extra_slice(s.ast_mod, data.a, data.b)
	if len(extra) < 4 {
		return
	}
	name := map_ast_str(s, base.Str_Id(extra[0]))
	body := base.Node_Id(extra[1])
	attr_cnt := extra[2]
	tp_cnt := extra[3]
	is_exp := .Exported in flags
	if body != base.INVALID_NODE && ast.ast_get_kind(s.ast_mod, body) == .Type_Ability {
		idx, ok := buf_push(&s.abil_defs, s.comp_alloc, Abil_Def{
			name = name, ast_node = node, span = span, origin_module = s.module_id,
			is_exported = is_exp,
		})
		if ok {
			s.abil_defs.items[idx].id = Abil_Def_Id(idx)
		}
		return
	}
	tp_start := s.tparam_syms.count
	tp_base := 4 + attr_cnt
	for i := u32(0); i < tp_cnt; i += 1 {
		tpn := base.Node_Id(extra[tp_base + i])
		tpsym := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, tpn).a))
		_, _ = buf_push(&s.tparam_syms, s.comp_alloc, tpsym)
	}
	td_kind := Type_Def_Kind.Variant
	if body != base.INVALID_NODE {
		bk := ast.ast_get_kind(s.ast_mod, body)
		if bk == .Type_Alias {
			td_kind = .Alias
		} else if bk == .Type_Distinct {
			td_kind = .Distinct
		} else if bk == .Type_Record {
			td_kind = .Record
		} else if bk == .Type_Struct {
			td_kind = .Struct
		} else if bk == .Type_Opaque {
			td_kind = .Opaque_Extern
		}
	}
	if td_kind == .Opaque_Extern && name == s.prelude.s_abort_signal &&
	   s.ty_abort_signal_def != INVALID_TYPE_DEF &&
	   s.type_defs.items[u32(s.ty_abort_signal_def)].ast_node == base.INVALID_NODE {
		td := &s.type_defs.items[u32(s.ty_abort_signal_def)]
		td.ast_node = node
		td.span = span
		td.is_exported = is_exp
		return
	}
	ta_start := s.attr_metas.count
	for i := u32(0); i < attr_cnt && int(4 + i) < len(extra); i += 1 {
		record_attr_node_meta(s, base.Node_Id(extra[4 + i]))
	}
	ta_len := u16(s.attr_metas.count - ta_start)
	idx, ok := buf_push(&s.type_defs, s.comp_alloc, Type_Def{
		name = name, kind = td_kind, ast_node = node, span = span, origin_module = s.module_id,
		is_exported = is_exp, tparams_start = tp_start, tparams_len = u16(tp_cnt),
		attrs_start = ta_start, attrs_len = ta_len,
	})
	if ok {
		s.type_defs.items[idx].id = Type_Def_Id(idx)
	}
}

@(private = "file")
is_js_export_extern_attr :: proc(s: ^Sema, aitems: []u32) -> bool {
	if len(aitems) < 3 {
		return false
	}
	tnode := base.Node_Id(aitems[1])
	if ast.ast_get_kind(s.ast_mod, tnode) != .Ident_Lower {
		return false
	}
	tsym := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, tnode).a))
	if tsym != s.prelude.s_js {
		return false
	}
	ps := &s.prelude
	for raw in aitems[2:] {
		an := base.Node_Id(raw)
		if ast.ast_get_kind(s.ast_mod, an) != .Named_Arg {
			continue
		}
		key := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, an).a))
		if key == ps.s_export_default || key == ps.s_export_class ||
			key == ps.s_extends_module || key == ps.s_extends_name {
			return true
		}
	}
	return false
}

@(private = "file")
parse_fn_attrs :: proc(s: ^Sema, extra: []u32, attr_cnt: u32) -> Fn_Attr_Flags {
	res: Fn_Attr_Flags
	for i := u32(0); i < attr_cnt; i += 1 {
		an := base.Node_Id(extra[9 + i])
		ad := ast.ast_get_data(s.ast_mod, an)
		aitems := ast.ast_get_extra_slice(s.ast_mod, ad.a, ad.b)
		if len(aitems) == 0 {
			continue
		}
		asym := map_ast_str(s, base.Str_Id(aitems[0]))
		if asym == s.prelude.s_tail {
			res += {.Tail}
		} else if asym == s.prelude.s_inline_blocks {
			res += {.Inline_Blocks}
		} else if asym == s.prelude.s_extern {
			if is_js_export_extern_attr(s, aitems) {
				res += {.Js_Export}
			} else {
				res += {.Extern}
			}
		} else if asym == s.prelude.s_macro {
			res += {.Macro}
		}
	}
	return res
}

@(private = "file")
collect_fn_decl_header :: proc(s: ^Sema, node: base.Node_Id, order: u32) {
	data := ast.ast_get_data(s.ast_mod, node)
	flags := ast.ast_get_flags(s.ast_mod, node)
	span := ast.ast_get_span(s.ast_mod, node)
	extra := ast.ast_get_extra_slice(s.ast_mod, data.a, data.b)
	if len(extra) < 9 {
		return
	}
	fn_sym := map_ast_str(s, base.Str_Id(extra[0]))
	recv_sym := map_ast_str(s, base.Str_Id(extra[1]))
	attr_cnt := extra[5]
	param_cnt := extra[7]
	attrs := parse_fn_attrs(s, extra, attr_cnt)
	idx, ok := buf_push(&s.fn_defs, s.comp_alloc, Fn_Def{
		name           = fn_sym,
		recv_type_name = recv_sym,
		ast_node       = node,
		span           = span,
		origin_module  = s.module_id,
		source_order   = order,
		is_exported    = .Exported in flags,
		is_method      = .Is_Method in flags,
		attrs          = attrs,
		params_len     = u16(param_cnt),
	})
	if ok {
		s.fn_defs.items[idx].id = Fn_Def_Id(idx)
	}
}

@(private = "file")
collect_binding_decl_header :: proc(s: ^Sema, node: base.Node_Id, order: u32) {
	data := ast.ast_get_data(s.ast_mod, node)
	flags := ast.ast_get_flags(s.ast_mod, node)
	span := ast.ast_get_span(s.ast_mod, node)
	extra := ast.ast_get_extra_slice(s.ast_mod, data.a, data.b)
	if len(extra) < 3 {
		return
	}
	target := base.Node_Id(extra[0])
	owner_sym := base.INVALID_STR
	name_sym := base.INVALID_STR
	tk := ast.ast_get_kind(s.ast_mod, target)
	td := ast.ast_get_data(s.ast_mod, target)
	if tk == .Ident_Lower {
		name_sym = map_ast_str(s, base.Str_Id(td.a))
	} else if tk == .Path_Expr {
		segs := ast.ast_get_extra_slice(s.ast_mod, td.a, td.b)
		if len(segs) == 2 {
			owner_sym = map_ast_str(s, base.Str_Id(segs[0]))
			name_sym = map_ast_str(s, base.Str_Id(segs[1]))
		}
	}
	idx, ok := buf_push(&s.bind_defs, s.comp_alloc, Bind_Def{
		name          = name_sym,
		owner_type    = owner_sym,
		ast_node      = node,
		span          = span,
		origin_module = s.module_id,
		source_order  = order,
		is_exported   = .Exported in flags,
	})
	if ok {
		s.bind_defs.items[idx].id = Bind_Def_Id(idx)
	}
}

@(private = "file")
collect_effect_and_handler_header :: proc(s: ^Sema, node: base.Node_Id, kind: ast.Ast_Kind) {
	data := ast.ast_get_data(s.ast_mod, node)
	flags := ast.ast_get_flags(s.ast_mod, node)
	span := ast.ast_get_span(s.ast_mod, node)
	extra := ast.ast_get_extra_slice(s.ast_mod, data.a, data.b)
	if len(extra) == 0 {
		return
	}
	name := map_ast_str(s, base.Str_Id(extra[0]))
	if kind == .Effect_Decl {
		tp_start := s.tparam_syms.count
		tp_cnt := extra[2] if len(extra) >= 4 else u32(0)
		attr_cnt := extra[1] if len(extra) >= 4 else u32(0)
		ea_start := s.attr_metas.count
		for i := u32(0); i < attr_cnt && int(4 + i) < len(extra); i += 1 {
			record_attr_node_meta(s, base.Node_Id(extra[4 + i]))
		}
		ea_len := u16(s.attr_metas.count - ea_start)
		for i := u32(0); i < tp_cnt && int(4 + attr_cnt + i) < len(extra); i += 1 {
			tp_n := base.Node_Id(extra[4 + attr_cnt + i])
			tp_sym := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, tp_n).a))
			_, _ = buf_push(&s.tparam_syms, s.comp_alloc, tp_sym)
		}
		idx, ok := buf_push(&s.eff_defs, s.comp_alloc, Eff_Def{
			name            = name,
			ast_node        = node,
			span            = span,
			origin_module   = s.module_id,
			origin_mod_name = s.module_name,
			is_exported     = .Exported in flags,
			tparams_start   = tp_start,
			tparams_len     = u16(tp_cnt),
			attrs_start     = ea_start,
			attrs_len       = ea_len,
		})
		if ok {
			s.eff_defs.items[idx].id = Eff_Def_Id(idx)
		}
		return
	}
	idx, ok := buf_push(&s.hdl_defs, s.comp_alloc, Hdl_Def{
		name          = name,
		ast_node      = node,
		span          = span,
		origin_module = s.module_id,
		is_exported   = .Exported in flags,
	})
	if ok {
		s.hdl_defs.items[idx].id = Hdl_Def_Id(idx)
	}
}

@(private = "file")
populate_type_def_body :: proc(s: ^Sema, def_id: Type_Def_Id) {
	td := &s.type_defs.items[u32(def_id)]
	if td.is_imported || td.ast_node == base.INVALID_NODE {
		return
	}
	data := ast.ast_get_data(s.ast_mod, td.ast_node)
	extra := ast.ast_get_extra_slice(s.ast_mod, data.a, data.b)
	body := base.Node_Id(extra[1])
	if body == base.INVALID_NODE {
		return
	}
	tp_binds: Dyn_Buf(Ty_Param_Binding)
	buf_init(&tp_binds, 32)
	defer buf_destroy(&tp_binds, s.scratch_alloc)
	for i := u32(0); i < u32(td.tparams_len); i += 1 {
		g, _ := tp_new_gen(&s.tp, i)
		sym := s.tparam_syms.items[td.tparams_start + i]
		_, _ = buf_push(&tp_binds, s.scratch_alloc, Ty_Param_Binding{name = sym, type_id = g})
	}
	env := Ty_Env{bindings = buf_slice(&tp_binds), level = 1}
	bk := ast.ast_get_kind(s.ast_mod, body)
	bd := ast.ast_get_data(s.ast_mod, body)
	if bk == .Type_Alias || bk == .Type_Distinct {
		td.underlying_type = lower_type_node(s, base.Node_Id(bd.a), &env)
		return
	}
	if bk == .Type_Record {
		populate_record_fields(s, def_id, bd, &env)
		return
	}
	if bk == .Type_Struct {
		populate_struct_fields(s, def_id, bd, &env)
		return
	}
	if bk == .Type_Opaque {
		populate_opaque_extern_type(s, def_id)
		return
	}
	if bk == .Type_Variant {
		populate_variant_ctors(s, def_id, bd, &env)
	}
}

@(private = "file")
populate_struct_fields :: proc(s: ^Sema, def_id: Type_Def_Id, bd: ast.Ast_Data, env: ^Ty_Env) {
	populate_record_fields(s, def_id, bd, env)
	td := &s.type_defs.items[u32(def_id)]
	c_start := s.ctor_defs.count
	c_idx, ok := buf_push(&s.ctor_defs, s.comp_alloc, Ctor_Def{
		owner_type       = def_id,
		name             = td.name,
		tag              = 0,
		fields_start     = td.fields_start,
		fields_len       = td.fields_len,
		has_named_fields = true,
		span             = td.span,
	})
	if ok {
		s.ctor_defs.items[c_idx].id = Ctor_Def_Id(c_idx)
		td.ctors_start = c_start
		td.ctors_len = 1
		td.is_single_ctor_rec = true
		for f := u32(0); f < u32(td.fields_len); f += 1 {
			if s.field_defs.items[td.fields_start + f].is_mut {
				td.has_mut_fields = true
				break
			}
		}
	}
}

@(private = "file")
populate_record_fields :: proc(s: ^Sema, def_id: Type_Def_Id, bd: ast.Ast_Data, env: ^Ty_Env) {
	items := ast.ast_get_extra_slice(s.ast_mod, bd.a, bd.b)
	start := s.field_defs.count
	for raw in items {
		fnode := base.Node_Id(raw)
		fd := ast.ast_get_data(s.ast_mod, fnode)
		fname := map_ast_str(s, base.Str_Id(fd.a))
		dup := false
		for fi := start; fi < s.field_defs.count; fi += 1 {
			if s.field_defs.items[fi].name == fname {
				emit_sema_error(
					s, .E0033_Duplicate_Definition, ast.ast_get_span(s.ast_mod, fnode),
					"duplicate field name in record or struct",
				)
				dup = true
				break
			}
		}
		if dup {
			continue
		}
		pair := ast.ast_get_extra_slice(s.ast_mod, fd.b, fd.b + 2)
		fty := lower_type_node(s, base.Node_Id(pair[0]), env)
		def_expr := base.Node_Id(pair[1])
		rfty := resolve_type_root(&s.tp, fty)
		is_opt := rfty != base.INVALID_TYPE && s.tp.kinds.items[u32(rfty)] == .Option
		prefix := compute_sort_prefix(get_sym_text(s, fname))
		fa_start, fa_len := record_member_attrs_for_node(s, fnode)
		_, _ = buf_push(&s.field_defs, s.comp_alloc, Field_Def{
			name         = fname,
			sort_prefix  = prefix,
			type_id      = fty,
			default_node = def_expr,
			has_default  = def_expr != base.INVALID_NODE,
			is_opt_auto  = is_opt && def_expr == base.INVALID_NODE,
			is_mut       = ast.FIELD_FLAG_MUT in ast.ast_get_flags(s.ast_mod, fnode),
			attrs_start  = fa_start,
			attrs_len    = fa_len,
		})
	}
	td := &s.type_defs.items[u32(def_id)]
	td.fields_start = start
	td.fields_len = u16(s.field_defs.count - start)
}

@(private = "file")
populate_variant_ctors :: proc(s: ^Sema, def_id: Type_Def_Id, bd: ast.Ast_Data, env: ^Ty_Env) {
	items := ast.ast_get_extra_slice(s.ast_mod, bd.a, bd.b)
	c_start := s.ctor_defs.count
	for raw, tag_idx in items {
		cnode := base.Node_Id(raw)
		cd := ast.ast_get_data(s.ast_mod, cnode)
		cspan := ast.ast_get_span(s.ast_mod, cnode)
		citems := ast.ast_get_extra_slice(s.ast_mod, cd.a, cd.b)
		if len(citems) == 0 {
			continue
		}
		cname := map_ast_str(s, base.Str_Id(citems[0]))
		f_start := s.field_defs.count
		has_named := false
		for i := 1; i < len(citems); i += 1 {
			sub := base.Node_Id(citems[i])
			if ast.ast_get_kind(s.ast_mod, sub) == .Field_Decl {
				has_named = true
				fd := ast.ast_get_data(s.ast_mod, sub)
				fname := map_ast_str(s, base.Str_Id(fd.a))
				dup := false
				for fi := f_start; fi < s.field_defs.count; fi += 1 {
					if s.field_defs.items[fi].name == fname {
						emit_sema_error(
							s, .E0033_Duplicate_Definition, ast.ast_get_span(s.ast_mod, sub),
							"duplicate field name in constructor",
						)
						dup = true
						break
					}
				}
				if dup {
					continue
				}
				pair := ast.ast_get_extra_slice(s.ast_mod, fd.b, fd.b + 2)
				fty := lower_type_node(s, base.Node_Id(pair[0]), env)
				fa_start, fa_len := record_member_attrs_for_node(s, sub)
				_, _ = buf_push(&s.field_defs, s.comp_alloc, Field_Def{
					name = fname, sort_prefix = compute_sort_prefix(get_sym_text(s, fname)),
					type_id = fty, attrs_start = fa_start, attrs_len = fa_len,
				})
			} else {
				fty := lower_type_node(s, sub, env)
				_, _ = buf_push(&s.field_defs, s.comp_alloc, Field_Def{type_id = fty})
			}
		}
		ca_start, ca_len := record_member_attrs_for_node(s, cnode)
		c_idx, ok := buf_push(&s.ctor_defs, s.comp_alloc, Ctor_Def{
			owner_type = def_id, name = cname, tag = u16(tag_idx),
			fields_start = f_start, fields_len = u16(s.field_defs.count - f_start),
			has_named_fields = has_named, span = cspan,
			attrs_start = ca_start, attrs_len = ca_len,
		})
		if ok {
			s.ctor_defs.items[c_idx].id = Ctor_Def_Id(c_idx)
		}
	}
	td := &s.type_defs.items[u32(def_id)]
	td.ctors_start = c_start
	td.ctors_len = u16(s.ctor_defs.count - c_start)
	if td.ctors_len == 1 {
		only := s.ctor_defs.items[c_start]
		if only.has_named_fields && only.fields_len > 0 {
			td.is_single_ctor_rec = true
		}
	}
}

@(private = "file")
populate_ability_body :: proc(s: ^Sema, abil_id: Abil_Def_Id) {
	ad := &s.abil_defs.items[u32(abil_id)]
	if ad.is_builtin || ad.is_imported || ad.ast_node == base.INVALID_NODE {
		return
	}
	data := ast.ast_get_data(s.ast_mod, ad.ast_node)
	extra := ast.ast_get_extra_slice(s.ast_mod, data.a, data.b)
	body := base.Node_Id(extra[1])
	bd := ast.ast_get_data(s.ast_mod, body)
	sigs := ast.ast_get_extra_slice(s.ast_mod, bd.a, bd.b)
	self_gen, _ := tp_new_gen(&s.tp, 0)
	m_start := s.abil_methods.count
	for raw in sigs {
		sig := base.Node_Id(raw)
		sd := ast.ast_get_data(s.ast_mod, sig)
		se := ast.ast_get_extra_slice(s.ast_mod, sd.a, sd.b)
		if len(se) < 6 {
			continue
		}
		mname := map_ast_str(s, base.Str_Id(se[0]))
		ret_node := base.Node_Id(se[1])
		tp_cnt := se[3]
		p_cnt := se[4]
		env := Ty_Env{level = 1, self_ty = self_gen}
		ps_start := s.abil_method_ps.count
		p_base := 6 + tp_cnt
		for i := u32(0); i < p_cnt; i += 1 {
			pn := base.Node_Id(se[p_base + i])
			pd := ast.ast_get_data(s.ast_mod, pn)
			psym := map_ast_str(s, base.Str_Id(pd.a))
			pt := self_gen if psym == s.prelude.s_self else lower_type_node(s, base.Node_Id(pd.b), &env)
			_, _ = buf_push(&s.abil_method_ps, s.comp_alloc, pt)
		}
		ret_ty := TY_UNIT if ret_node == base.INVALID_NODE else lower_type_node(s, ret_node, &env)
		_, _ = buf_push(&s.abil_methods, s.comp_alloc, Abil_Method_Def{
			name = mname, params_start = ps_start, params_len = u16(p_cnt), ret_type = ret_ty,
		})
	}
	ad.methods_start = m_start
	ad.methods_len = u16(s.abil_methods.count - m_start)
}

@(private = "file")
resolve_method_receiver_type :: proc(s: ^Sema, recv_sym: base.Str_Id) -> (Type_Def_Id, bool) {
	txt := get_sym_text(s, recv_sym)
	dot_idx := -1
	for i := 0; i < len(txt); i += 1 {
		if txt[i] == '.' {
			dot_idx = i
			break
		}
	}
	if dot_idx > 0 {
		mod_alias, _ := base.intern_string(s.interner, txt[:dot_idx])
		type_name, _ := base.intern_string(s.interner, txt[dot_idx + 1:])
		if imp, ok := find_import_by_alias(s, mod_alias); ok {
			return find_imported_type(s, imp.module_id, type_name)
		}
		return INVALID_TYPE_DEF, false
	}
	return find_local_type_def(s, recv_sym)
}

@(private = "file")
resolve_methods_and_coherence :: proc(s: ^Sema) {
	for i := u32(1); i < s.fn_defs.count; i += 1 {
		fd := &s.fn_defs.items[i]
		if fd.is_imported || !fd.is_method {
			continue
		}
		r_def, r_ok := resolve_method_receiver_type(s, fd.recv_type_name)
		if !r_ok {
			emit_sema_error(s, .E0030_Unresolved_Type, fd.span, "unresolved receiver type for method")
			continue
		}
		fd.recv_type_def = r_def
		check_method_static_and_abilities(s, fd.id, r_def)
		if fd.is_method {
			link_type_method(s, r_def, fd.id)
		}
	}
}

@(private = "file")
check_method_static_and_abilities :: proc(s: ^Sema, fn_id: Fn_Def_Id, r_def: Type_Def_Id) {
	fd := &s.fn_defs.items[u32(fn_id)]
	r_td := &s.type_defs.items[u32(r_def)]
	data := ast.ast_get_data(s.ast_mod, fd.ast_node)
	extra := ast.ast_get_extra_slice(s.ast_mod, data.a, data.b)
	p_cnt := extra[7]
	is_instance := false
	if p_cnt > 0 {
		p_base := 9 + extra[5] + extra[6]
		p0 := base.Node_Id(extra[p_base])
		pd := ast.ast_get_data(s.ast_mod, p0)
		psym := map_ast_str(s, base.Str_Id(pd.a))
		if psym == s.prelude.s_self {
			is_instance = true
		} else if base.Node_Id(pd.b) != base.INVALID_NODE {
			pty := lower_type_node(s, base.Node_Id(pd.b), nil)
			rpty := resolve_type_root(&s.tp, pty)
			if rpty != base.INVALID_TYPE {
				pk := s.tp.kinds.items[u32(rpty)]
				if (pk == .Variant || pk == .Distinct || pk == .Opaque_Extern) &&
				   Type_Def_Id(s.tp.a.items[u32(rpty)]) == r_def {
					is_instance = true
				}
				if pk == .Record && Type_Def_Id(s.tp.b.items[u32(rpty)]) == r_def {
					is_instance = true
				}
			}
		} else {
			is_instance = true
		}
	}
	if !is_instance {
		fd.is_method = false
		fd.is_static_fn = true
	}
	if is_instance && fd.name == s.prelude.s_close && !(.Extern in fd.attrs) {
		r_td.is_affine = true
		r_td.close_fn = fn_id
	}
	abil_id, _, is_abil := find_abil_by_method(s, fd.name)
	if r_td.is_imported {
		local_abil := is_abil && !s.abil_defs.items[u32(abil_id)].is_imported &&
			!s.abil_defs.items[u32(abil_id)].is_builtin
		if !local_abil {
			emit_sema_error(
				s, .E0056_Ability_Orphan_Instance, fd.span,
				"orphan implementation: neither type nor trait is defined in this module",
			)
			return
		}
	}
	if is_abil && is_instance && !(.Extern in fd.attrs && r_td.kind == .Opaque_Extern) {
		for prev in buf_slice(&s.abil_impls) {
			if prev.abil_def == abil_id && prev.type_def == r_def && prev.method == fd.name {
				emit_sema_error(
					s, .E0057_Ability_Overlapping_Instance, fd.span,
					"overlapping trait implementation for type",
				)
				return
			}
		}
		_, _ = buf_push(&s.abil_impls, s.comp_alloc, Abil_Impl_Def{
			abil_def = abil_id, type_def = r_def, method = fd.name, fn_def = fn_id, span = fd.span,
		})
	}
}

@(private = "file")
Tarjan_State :: struct {
	fn_count:   u32,
	next_idx:   u32,
	index:      []u32,
	lowlink:    []u32,
	on_stack:   []bool,
	stack:      []u32,
	stack_len:  u32,
	adj_head:   []u32,
	adj_to:     Dyn_Buf(u32),
	adj_next:   Dyn_Buf(u32),
	scc_count:  u32,
}

@(private = "file")
scan_fn_body_calls :: proc(
	s: ^Sema,
	ts: ^Tarjan_State,
	from_fn: u32,
	root: base.Node_Id,
	stack: []base.Node_Id,
) {
	if root == base.INVALID_NODE || len(stack) == 0 {
		return
	}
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
			if callee, found := find_local_fn_def(s, sym); found {
				add_tarjan_edge(s, ts, from_fn, u32(callee))
			}
			continue
		}
		if k == .Field_Access {
			msym := map_ast_str(s, base.Str_Id(d.b))
			for i := u32(1); i < s.fn_defs.count; i += 1 {
				fd := s.fn_defs.items[i]
				if !fd.is_imported && (fd.is_method || fd.is_static_fn) && fd.name == msym {
					add_tarjan_edge(s, ts, from_fn, i)
				}
			}
		}
		push_ast_children_for_scan(s.ast_mod, cur, stack, &sp)
	}
}

@(private = "file")
add_tarjan_edge :: proc(s: ^Sema, ts: ^Tarjan_State, u: u32, v: u32) {
	if u == v || u == 0 || v == 0 {
		return
	}
	cur := ts.adj_head[u]
	for cur != NO_EDGE {
		if ts.adj_to.items[cur] == v {
			return
		}
		cur = ts.adj_next.items[cur]
	}
	e_idx, ok0 := buf_push(&ts.adj_to, s.scratch_alloc, v)
	_, ok1 := buf_push(&ts.adj_next, s.scratch_alloc, ts.adj_head[u])
	if ok0 && ok1 {
		ts.adj_head[u] = e_idx
	}
}

@(private = "file")
scan_push_one :: proc(
	node: base.Node_Id,
	stack: []base.Node_Id,
	sp: ^u32,
	overflow: ^bool,
) {
	if node == base.INVALID_NODE {
		return
	}
	if sp^ < u32(len(stack)) {
		stack[sp^] = node
		sp^ += 1
	} else if overflow != nil {
		overflow^ = true
	}
}

push_ast_children_for_scan :: proc(
	mod: ^ast.Ast_Module,
	node: base.Node_Id,
	stack: []base.Node_Id,
	sp: ^u32,
	overflow: ^bool = nil,
) {
	k := ast.ast_get_kind(mod, node)
	d := ast.ast_get_data(mod, node)
	switch k {
	case .Field_Access, .Return_Stmt, .Defer_Stmt, .Use_Expr, .Record_Spread, .Paren_Expr,
		.Loop_Expr, .Unary_Op, .Value_Clause, .Break_Stmt:
		scan_push_one(base.Node_Id(d.a), stack, sp, overflow)
	case .Named_Arg, .Record_Field, .Format_Part:
		scan_push_one(base.Node_Id(d.b), stack, sp, overflow)
	case .Assign, .Bind_Pattern, .Index_Access, .Map_Entry, .Range_Expr, .While_Expr, .Typed_Expr:
		scan_push_one(base.Node_Id(d.a), stack, sp, overflow)
		scan_push_one(base.Node_Id(d.b), stack, sp, overflow)
	case .Binary_Op:
		pair := ast.ast_get_extra_slice(mod, d.b, d.b + 2)
		scan_push_one(base.Node_Id(pair[0]), stack, sp, overflow)
		scan_push_one(base.Node_Id(pair[1]), stack, sp, overflow)
	case .If_Expr, .Match_Arm, .For_Expr:
		pair := ast.ast_get_extra_slice(mod, d.b, d.b + 2)
		scan_push_one(base.Node_Id(d.a), stack, sp, overflow)
		scan_push_one(base.Node_Id(pair[0]), stack, sp, overflow)
		scan_push_one(base.Node_Id(pair[1]), stack, sp, overflow)
	case .Block, .String_Interp, .Record_Lit, .Tuple_Lit, .List_Lit, .Map_Lit, .Match_Expr,
		.Call, .Lambda, .Do_Block, .Handle_Expr, .Use_Bind, .Use_Handle:
		for raw in ast.ast_get_extra_slice(mod, d.a, d.b) {
			scan_push_one(base.Node_Id(raw), stack, sp, overflow)
		}
	case .Handler_Clause:
		items := ast.ast_get_extra_slice(mod, d.a, d.b)
		if len(items) >= 4 {
			scan_push_one(base.Node_Id(items[3]), stack, sp, overflow)
		}
		if len(items) >= 5 {
			scan_push_one(base.Node_Id(items[4]), stack, sp, overflow)
		}
	case .Invalid, .Error, .Module, .Import_Decl, .Attr, .Macro_Invoke, .Fn_Decl, .Type_Decl,
		.Effect_Decl, .Handler_Decl, .Binding_Decl, .Field_Decl, .Ctor_Decl, .Fn_Sig, .Type_Alias,
		.Type_Distinct, .Type_Ability, .Type_Record, .Type_Struct, .Type_Variant, .Type_Opaque,
		.Lit_Int, .Lit_Float, .Lit_Bool, .Lit_String, .Lit_Unit, .Ident_Lower, .Ident_Upper,
		.Wildcard, .Field_Accessor, .Continue_Stmt, .Path_Expr, .Pat_Wildcard,
		.Pat_Ident, .Pat_Lit_Int, .Pat_Lit_Float, .Pat_Lit_Bool, .Pat_Lit_String, .Pat_Unit,
		.Pat_Ctor, .Pat_Record, .Pat_Record_Field, .Pat_Tuple, .Pat_List, .Pat_List_Rest, .Pat_Or,
		.Ty_Named, .Ty_Var, .Ty_Fn, .Ty_Tuple, .Ty_Unit, .Ty_Record, .Ty_Record_Field,
		.Ty_Effect_Row, .Ty_Effect_Entry, .Ty_Fail_Set, .Ty_Error_Union, .Ty_Constraint, .Param,
		.Type_Param:
	}
}

@(private = "file")
tarjan_dfs :: proc(s: ^Sema, ts: ^Tarjan_State, v: u32) {
	ts.next_idx += 1
	ts.index[v] = ts.next_idx
	ts.lowlink[v] = ts.next_idx
	ts.stack[ts.stack_len] = v
	ts.stack_len += 1
	ts.on_stack[v] = true
	edge := ts.adj_head[v]
	for edge != NO_EDGE {
		w := ts.adj_to.items[edge]
		if ts.index[w] == 0 {
			tarjan_dfs(s, ts, w)
			if ts.lowlink[w] < ts.lowlink[v] {
				ts.lowlink[v] = ts.lowlink[w]
			}
		} else if ts.on_stack[w] {
			if ts.index[w] < ts.lowlink[v] {
				ts.lowlink[v] = ts.index[w]
			}
		}
		edge = ts.adj_next.items[edge]
	}
	if ts.lowlink[v] == ts.index[v] {
		_, _ = buf_push(&s.scc_starts, s.comp_alloc, s.scc_order.count)
		scc_id := ts.scc_count
		ts.scc_count += 1
		for {
			ts.stack_len -= 1
			w := ts.stack[ts.stack_len]
			ts.on_stack[w] = false
			s.fn_defs.items[w].scc_id = scc_id
			_, _ = buf_push(&s.scc_order, s.comp_alloc, Fn_Def_Id(w))
			if w == v {
				break
			}
		}
	}
}

@(private = "file")
compute_fn_sccs :: proc(s: ^Sema) {
	n := s.fn_defs.count
	if n <= 1 {
		return
	}
	ts := Tarjan_State{fn_count = n}
	buf_init(&ts.adj_to)
	buf_init(&ts.adj_next)
	ok0, ok1, ok2, ok3, ok4: bool
	ts.index, ok0 = alloc_zero_slice(s.scratch_alloc, u32, n)
	ts.lowlink, ok1 = alloc_zero_slice(s.scratch_alloc, u32, n)
	ts.on_stack, ok2 = alloc_zero_slice(s.scratch_alloc, bool, n)
	ts.stack, ok3 = alloc_zero_slice(s.scratch_alloc, u32, n)
	ts.adj_head, ok4 = alloc_zero_slice(s.scratch_alloc, u32, n)
	scan_stack, ok5 := alloc_zero_slice(s.scratch_alloc, base.Node_Id, base.MAX_NESTING_DEPTH * 4)
	defer {
		free_typed_slice(s.scratch_alloc, ts.index)
		free_typed_slice(s.scratch_alloc, ts.lowlink)
		free_typed_slice(s.scratch_alloc, ts.on_stack)
		free_typed_slice(s.scratch_alloc, ts.stack)
		free_typed_slice(s.scratch_alloc, ts.adj_head)
		free_typed_slice(s.scratch_alloc, scan_stack)
		buf_destroy(&ts.adj_to, s.scratch_alloc)
		buf_destroy(&ts.adj_next, s.scratch_alloc)
	}
	if !(ok0 && ok1 && ok2 && ok3 && ok4 && ok5) {
		return
	}
	for i := u32(0); i < n; i += 1 {
		ts.adj_head[i] = NO_EDGE
	}
	for i := u32(1); i < n; i += 1 {
		fd := s.fn_defs.items[i]
		if fd.is_imported || fd.ast_node == base.INVALID_NODE {
			continue
		}
		d := ast.ast_get_data(s.ast_mod, fd.ast_node)
		ex := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
		if len(ex) >= 5 {
			scan_fn_body_calls(s, &ts, i, base.Node_Id(ex[4]), scan_stack)
		}
	}
	for i := u32(1); i < n; i += 1 {
		if s.fn_defs.items[i].is_imported {
			continue
		}
		if ts.index[i] == 0 {
			tarjan_dfs(s, &ts, i)
		}
	}
	_, _ = buf_push(&s.scc_starts, s.comp_alloc, s.scc_order.count)
}

find_eff_op :: proc(s: ^Sema, eff_id: Eff_Def_Id, op_name: base.Str_Id) -> (Eff_Op_Def, u16, bool) {
	if u32(eff_id) == 0 || u32(eff_id) >= s.eff_defs.count {
		return Eff_Op_Def{}, 0, false
	}
	ed := s.eff_defs.items[u32(eff_id)]
	for i := u32(0); i < u32(ed.ops_len); i += 1 {
		op := s.eff_ops.items[ed.ops_start + i]
		if op.name == op_name {
			return op, u16(i), true
		}
	}
	return Eff_Op_Def{}, 0, false
}

@(private = "file")
populate_single_effect_op :: proc(
	s: ^Sema,
	sig: base.Node_Id,
	oi: u32,
	tp_binds: []Ty_Param_Binding,
	op_binds: ^Dyn_Buf(Ty_Param_Binding),
	eff_tparams_len: u16,
) {
	sd := ast.ast_get_data(s.ast_mod, sig)
	se := ast.ast_get_extra_slice(s.ast_mod, sd.a, sd.b)
	if len(se) < 6 {
		return
	}
	buf_clear(op_binds)
	for b in tp_binds {
		_, _ = buf_push(op_binds, s.scratch_alloc, b)
	}
	op_env := Ty_Env{dyn_binds = op_binds, level = 1}
	op_name := map_ast_str(s, base.Str_Id(se[0]))
	ret_node := base.Node_Id(se[1])
	eff_node := base.Node_Id(se[2])
	sig_tp := se[3]
	p_cnt := se[4]
	ps_start := s.eff_op_params.count
	p_base := 6 + sig_tp
	for pi := u32(0); pi < p_cnt && int(p_base + pi) < len(se); pi += 1 {
		pn := base.Node_Id(se[p_base + pi])
		pd := ast.ast_get_data(s.ast_mod, pn)
		pname := map_ast_str(s, base.Str_Id(pd.a))
		pt := lower_type_node(s, base.Node_Id(pd.b), &op_env)
		_, _ = buf_push(&s.eff_op_params, s.comp_alloc, pt)
		_, _ = buf_push(&s.eff_op_param_names, s.comp_alloc, pname)
	}
	ret_ty := TY_UNIT if ret_node == base.INVALID_NODE else lower_type_node(s, ret_node, &op_env)
	eff_r, err_r := lower_effect_row_node(s, eff_node, &op_env, 0)
	generalize_eff_op(
		&s.uc, s.eff_op_params.items[ps_start:s.eff_op_params.count],
		ret_ty, eff_r, err_r, 1, u32(eff_tparams_len),
	)
	oa_start, oa_len := record_member_attrs_for_node(s, sig)
	_, _ = buf_push(&s.eff_ops, s.comp_alloc, Eff_Op_Def{
		name = op_name, op_index = u16(oi), params_start = ps_start, params_len = u16(p_cnt),
		ret_type = ret_ty, effect_row = eff_r, error_row = err_r,
		attrs_start = oa_start, attrs_len = oa_len,
	})
}

@(private = "file")
populate_effect_body :: proc(s: ^Sema, eff_id: Eff_Def_Id) {
	ed := &s.eff_defs.items[u32(eff_id)]
	if ed.is_builtin || ed.is_imported || ed.ast_node == base.INVALID_NODE {
		return
	}
	data := ast.ast_get_data(s.ast_mod, ed.ast_node)
	extra := ast.ast_get_extra_slice(s.ast_mod, data.a, data.b)
	if len(extra) < 4 {
		return
	}
	attr_cnt := extra[1]
	tp_cnt := extra[2]
	op_cnt := extra[3]
	tp_binds, op_binds: Dyn_Buf(Ty_Param_Binding)
	buf_init(&tp_binds, 16)
	buf_init(&op_binds, 16)
	defer {
		buf_destroy(&tp_binds, s.scratch_alloc)
		buf_destroy(&op_binds, s.scratch_alloc)
	}
	for i := u32(0); i < u32(ed.tparams_len); i += 1 {
		g, _ := tp_new_gen(&s.tp, i)
		sym := s.tparam_syms.items[ed.tparams_start + i]
		_, _ = buf_push(&tp_binds, s.scratch_alloc, Ty_Param_Binding{name = sym, type_id = g})
	}
	op_base := 4 + attr_cnt + tp_cnt
	ops_start := s.eff_ops.count
	for oi := u32(0); oi < op_cnt && int(op_base + oi) < len(extra); oi += 1 {
		populate_single_effect_op(
			s, base.Node_Id(extra[op_base + oi]), oi, buf_slice(&tp_binds), &op_binds, ed.tparams_len,
		)
	}
	ed = &s.eff_defs.items[u32(eff_id)]
	ed.ops_start = ops_start
	ed.ops_len = u16(s.eff_ops.count - ops_start)
}

@(private = "file")
populate_handler_target :: proc(s: ^Sema, hdl_id: Hdl_Def_Id, target_node: base.Node_Id) {
	if target_node == base.INVALID_NODE || ast.ast_get_kind(s.ast_mod, target_node) != .Ty_Named {
		return
	}
	td := ast.ast_get_data(s.ast_mod, target_node)
	titems := ast.ast_get_extra_slice(s.ast_mod, td.a, td.b)
	if len(titems) == 0 {
		return
	}
	h := base.Node_Id(titems[0])
	eid, _, ok := resolve_eff_head_node(s, h)
	if !ok {
		emit_sema_error(
			s, .E0031_Unresolved_Effect, ast.ast_get_span(s.ast_mod, target_node),
			"unresolved target effect in handler",
		)
		return
	}
	targs_start := s.hdl_target_args.count
	for i := 1; i < len(titems); i += 1 {
		at := lower_type_node(s, base.Node_Id(titems[i]), nil)
		_, _ = buf_push(&s.hdl_target_args, s.comp_alloc, at)
	}
	hd := &s.hdl_defs.items[u32(hdl_id)]
	hd.target_eff = eid
	hd.target_args_start = targs_start
	hd.target_args_len = u16(s.hdl_target_args.count - targs_start)
}

@(private = "file")
populate_handler_clauses :: proc(
	s: ^Sema,
	hdl_id: Hdl_Def_Id,
	extra: []u32,
	c_base: u32,
	clause_cnt: u32,
) {
	cl_start := s.hdl_clauses.count
	target_eff := s.hdl_defs.items[u32(hdl_id)].target_eff
	for ci := u32(0); ci < clause_cnt && int(c_base + ci) < len(extra); ci += 1 {
		cn := base.Node_Id(extra[c_base + ci])
		ck := ast.ast_get_kind(s.ast_mod, cn)
		if ck == .Value_Clause {
			hd := &s.hdl_defs.items[u32(hdl_id)]
			hd.value_clause_node = cn
			hd.has_value_clause = true
			continue
		}
		if ck != .Handler_Clause {
			continue
		}
		cd := ast.ast_get_data(s.ast_mod, cn)
		cf := ast.ast_get_flags(s.ast_mod, cn)
		cex := ast.ast_get_extra_slice(s.ast_mod, cd.a, cd.b)
		if len(cex) < 5 {
			continue
		}
		op_sym := map_ast_str(s, base.Str_Id(cex[1]))
		op_idx := u16(0)
		if _, oi, ok := find_eff_op(s, target_eff, op_sym); ok {
			op_idx = oi
		}
		_, _ = buf_push(&s.hdl_clauses, s.comp_alloc, Hdl_Clause_Def{
			ast_node   = cn,
			op_name    = op_sym,
			op_index   = op_idx,
			has_resume = .Has_Resume in cf,
			body_node  = base.Node_Id(cex[3]),
			guard_node = base.Node_Id(cex[4]),
		})
	}
	hd := &s.hdl_defs.items[u32(hdl_id)]
	hd.clauses_start = cl_start
	hd.clauses_len = u16(s.hdl_clauses.count - cl_start)
}

@(private = "file")
populate_handler_header :: proc(s: ^Sema, hdl_id: Hdl_Def_Id) {
	hd := &s.hdl_defs.items[u32(hdl_id)]
	if hd.is_imported || hd.ast_node == base.INVALID_NODE {
		return
	}
	data := ast.ast_get_data(s.ast_mod, hd.ast_node)
	extra := ast.ast_get_extra_slice(s.ast_mod, data.a, data.b)
	if len(extra) < 6 {
		return
	}
	populate_handler_target(s, hdl_id, base.Node_Id(extra[1]))
	attr_cnt := extra[2]
	param_cnt := extra[3]
	init_cnt := extra[4]
	clause_cnt := extra[5]
	p_base := 6 + attr_cnt
	i_base := p_base + param_cnt
	c_base := i_base + init_cnt
	hd = &s.hdl_defs.items[u32(hdl_id)]
	hd.params_len = u16(param_cnt)
	hd.init_start = data.a + i_base
	hd.init_len = u16(init_cnt)
	populate_handler_clauses(s, hdl_id, extra, c_base, clause_cnt)
	hd = &s.hdl_defs.items[u32(hdl_id)]
	if hd.target_eff != INVALID_EFF_DEF {
		s0 := hd.target_args_start
		targs := s.hdl_target_args.items[s0 : s0 + u32(hd.target_args_len)]
		hd.handler_type, _ = tp_new_handler(&s.tp, hd.target_eff, targs)
	}
}

@(private = "file")
type_contains_affine_def :: proc(s: ^Sema, raw_ty: base.Type_Id, depth: u32 = 0) -> bool {
	if raw_ty == base.INVALID_TYPE || depth >= 16 {
		return false
	}
	ty := resolve_type_root(&s.tp, raw_ty)
	idx := u32(ty)
	switch s.tp.kinds.items[idx] {
	case .Variant, .Distinct, .Opaque_Extern:
		return s.type_defs.items[s.tp.a.items[idx]].is_affine
	case .Record:
		if s.tp.b.items[idx] != 0 && s.type_defs.items[s.tp.b.items[idx]].is_affine {
			return true
		}
		row := resolve_row_root(&s.tp, base.Row_Id(s.tp.a.items[idx]))
		for e in get_row_entries(&s.tp, row) {
			if type_contains_affine_def(s, e.payload, depth + 1) {
				return true
			}
		}
	case .Tuple:
		for e in get_tuple_elems(&s.tp, ty) {
			if type_contains_affine_def(s, e, depth + 1) {
				return true
			}
		}
	case .Option, .List, .Vector:
		return type_contains_affine_def(s, base.Type_Id(s.tp.a.items[idx]), depth + 1)
	case .Invalid, .Prim_Unit, .Prim_Never, .Prim_Bool, .Prim_Int, .Prim_Float, .Prim_String,
		.Prim_Bytes, .Int_Lit_Poly, .Var, .Link, .Gen, .Rigid, .App, .Fn, .Map, .Ref, .Range,
		.Handler, .Error_Union, .Fail_Set, .Fiber, .Channel, .Semaphore:
	}
	return false
}

@(private = "file")
propagate_transitive_affine :: proc(s: ^Sema) {
	for iter := u32(0); iter < 16; iter += 1 {
		changed := false
		for i := u32(1); i < s.type_defs.count; i += 1 {
			td := &s.type_defs.items[i]
			if td.is_affine {
				continue
			}
			aff := false
			switch td.kind {
			case .Alias, .Distinct:
				aff = type_contains_affine_def(s, td.underlying_type)
			case .Record, .Struct:
				for f := u32(0); f < u32(td.fields_len); f += 1 {
					if type_contains_affine_def(s, s.field_defs.items[td.fields_start + f].type_id) {
						aff = true
						break
					}
				}
			case .Variant:
				for c := u32(0); c < u32(td.ctors_len) && !aff; c += 1 {
					cd := s.ctor_defs.items[td.ctors_start + c]
					for f := u32(0); f < u32(cd.fields_len); f += 1 {
						if type_contains_affine_def(s, s.field_defs.items[cd.fields_start + f].type_id) {
							aff = true
							break
						}
					}
				}
			case .Opaque_Extern:
				if td.super_type != INVALID_TYPE_DEF && u32(td.super_type) < s.type_defs.count {
					aff = s.type_defs.items[u32(td.super_type)].is_affine
				}
			case .Invalid:
			}
			if aff {
				td.is_affine = true
				changed = true
			}
		}
		if !changed {
			break
		}
	}
}

@(private = "file")
build_header_symbol_indices :: proc(s: ^Sema) {
	if sym_index_init(&s.local_type_idx, s.comp_alloc, s.type_defs.count) {
		for i := u32(1); i < s.type_defs.count; i += 1 {
			td := s.type_defs.items[i]
			if !td.is_imported && !td.is_builtin {
				sym_index_insert(&s.local_type_idx, td.name, i)
			}
		}
		for i := u32(1); i < s.type_defs.count; i += 1 {
			td := s.type_defs.items[i]
			if !td.is_imported && td.is_builtin {
				sym_index_insert(&s.local_type_idx, td.name, i)
			}
		}
	}
	if sym_index_init(&s.local_fn_idx, s.comp_alloc, s.fn_defs.count) {
		for i := u32(1); i < s.fn_defs.count; i += 1 {
			fd := s.fn_defs.items[i]
			if !fd.is_imported && !fd.is_method && !fd.is_static_fn {
				sym_index_insert(&s.local_fn_idx, fd.name, i)
			}
		}
	}
	if sym_index_init(&s.local_bind_idx, s.comp_alloc, s.bind_defs.count) {
		for i := u32(1); i < s.bind_defs.count; i += 1 {
			bd := s.bind_defs.items[i]
			if !bd.is_imported && bd.owner_type == base.INVALID_STR {
				sym_index_insert(&s.local_bind_idx, bd.name, i)
			}
		}
	}
}

@(private = "file")
build_post_body_indices :: proc(s: ^Sema) {
	if sym_index_init(&s.ctor_name_idx, s.comp_alloc, s.ctor_defs.count) {
		for i := u32(1); i < s.ctor_defs.count; i += 1 {
			sym_index_insert(&s.ctor_name_idx, s.ctor_defs.items[i].name, i, true)
		}
	}
	for i := u32(1); i < s.fn_defs.count; i += 1 {
		fd := s.fn_defs.items[i]
		if fd.is_method {
			s.has_any_methods = true
		}
		if fd.is_static_fn {
			s.has_any_statics = true
		}
	}
	s.indices_built = true
}

resolve_module_decls :: proc(s: ^Sema) {
	if s.ast_mod.root == base.INVALID_NODE {
		return
	}
	rd := ast.ast_get_data(s.ast_mod, s.ast_mod.root)
	items := ast.ast_get_extra_slice(s.ast_mod, rd.a, rd.b)
	for raw, idx in items {
		node := base.Node_Id(raw)
		k := ast.ast_get_kind(s.ast_mod, node)
		switch k {
		case .Import_Decl:
			collect_import_decl(s, node)
		case .Type_Decl:
			collect_type_decl_header(s, node)
		case .Effect_Decl, .Handler_Decl:
			collect_effect_and_handler_header(s, node, k)
		case .Fn_Decl:
			collect_fn_decl_header(s, node, u32(idx))
		case .Binding_Decl:
			collect_binding_decl_header(s, node, u32(idx))
		case .Invalid, .Error, .Module, .Attr, .Macro_Invoke, .Field_Decl, .Ctor_Decl, .Fn_Sig,
			.Type_Alias, .Type_Distinct, .Type_Ability, .Type_Record, .Type_Struct, .Type_Variant,
			.Type_Opaque,
		.Lit_Int,
			.Lit_Float, .Lit_Bool, .Lit_String, .Lit_Unit, .String_Interp, .Format_Part,
			.Ident_Lower, .Ident_Upper, .Wildcard, .Field_Accessor, .Unary_Op, .Binary_Op, .Assign,
			.Bind_Pattern, .Field_Access, .Index_Access, .Call, .Named_Arg, .Record_Lit,
			.Record_Field, .Record_Spread, .Tuple_Lit, .List_Lit, .Map_Lit, .Map_Entry,
			.Range_Expr, .Block, .If_Expr, .Match_Expr, .Match_Arm, .For_Expr, .While_Expr,
			.Loop_Expr, .Break_Stmt, .Continue_Stmt, .Return_Stmt, .Defer_Stmt, .Use_Bind,
			.Use_Expr, .Use_Handle, .Lambda, .Do_Block, .Handle_Expr, .Handler_Clause,
			.Value_Clause, .Path_Expr, .Typed_Expr, .Paren_Expr, .Pat_Wildcard, .Pat_Ident,
			.Pat_Lit_Int, .Pat_Lit_Float, .Pat_Lit_Bool, .Pat_Lit_String, .Pat_Unit, .Pat_Ctor,
			.Pat_Record, .Pat_Record_Field, .Pat_Tuple, .Pat_List, .Pat_List_Rest, .Pat_Or,
			.Ty_Named, .Ty_Var, .Ty_Fn, .Ty_Tuple, .Ty_Unit, .Ty_Record, .Ty_Record_Field,
			.Ty_Effect_Row, .Ty_Effect_Entry, .Ty_Fail_Set, .Ty_Error_Union, .Ty_Constraint,
			.Param, .Type_Param:
			_, _ = buf_push(&s.top_exprs, s.comp_alloc, node)
		}
	}
	build_header_symbol_indices(s)
	for i := u32(1); i < s.type_defs.count; i += 1 {
		populate_type_def_body(s, Type_Def_Id(i))
	}
	for i := u32(1); i < s.abil_defs.count; i += 1 {
		populate_ability_body(s, Abil_Def_Id(i))
	}
	for i := u32(1); i < s.eff_defs.count; i += 1 {
		populate_effect_body(s, Eff_Def_Id(i))
	}
	for i := u32(1); i < s.hdl_defs.count; i += 1 {
		populate_handler_header(s, Hdl_Def_Id(i))
	}
	resolve_methods_and_coherence(s)
	build_post_body_indices(s)
	propagate_transitive_affine(s)
	for i := u32(1); i < s.type_defs.count; i += 1 {
		if s.type_defs.items[i].is_affine {
			s.has_any_affine_type = true
			break
		}
	}
	compute_fn_sccs(s)
}
