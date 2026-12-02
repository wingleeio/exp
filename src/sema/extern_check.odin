package sema

import "exp:ast"
import "exp:base"
import "exp:core_ir"

@(private = "file")
Js_Extern_Parse :: struct {
	has_module:      bool,
	has_name:        bool,
	has_global:      bool,
	has_method:      bool,
	has_async:       bool,
	has_throws:      bool,
	is_async:        bool,
	module_sym:      base.Str_Id,
	name_sym:        base.Str_Id,
	global_sym:      base.Str_Id,
	method_sym:      base.Str_Id,
	throws_ty:       base.Type_Id,
	throws_ctor_tag: i32,
}

@(private = "file")
row_has_error_label :: proc(s: ^Sema, raw_row: base.Row_Id, lbl: base.Str_Id) -> bool {
	if raw_row == base.INVALID_ROW || lbl == base.INVALID_STR {
		return false
	}
	entries: Dyn_Buf(Row_Entry)
	buf_init(&entries, u32(MAX_ROW_LEN))
	defer buf_destroy(&entries, s.scratch_alloc)
	_, _, err := flatten_row(&s.uc, raw_row, &entries)
	if err != .Ok {
		return false
	}
	for e in buf_slice(&entries) {
		if e.label_sym == lbl {
			return true
		}
	}
	return false
}

@(private = "file")
resolve_extern_throws_ctor :: proc(
	s: ^Sema,
	td_id: Type_Def_Id,
	ctor_sym: base.Str_Id,
	sp: base.Byte_Span,
) -> (base.Type_Id, i32, bool) {
	if cid, cok := find_ctor_in_type(s, td_id, ctor_sym); cok {
		tag := i32(s.ctor_defs.items[u32(cid)].tag)
		return instantiate_type_def(s, td_id, nil, sp), tag, true
	}
	return base.INVALID_TYPE, -1, false
}

@(private = "file")
resolve_extern_throws_field :: proc(
	s: ^Sema,
	obj: base.Node_Id,
	member_sym: base.Str_Id,
	sp: base.Byte_Span,
) -> (base.Type_Id, i32, bool) {
	ok_k := ast.ast_get_kind(s.ast_mod, obj)
	od := ast.ast_get_data(s.ast_mod, obj)
	if ok_k == .Ident_Lower {
		asym := map_ast_str(s, base.Str_Id(od.a))
		if imp, ok := find_import_by_alias(s, asym); ok {
			if td_id, tok := find_imported_type(s, imp.module_id, member_sym); tok {
				return instantiate_type_def(s, td_id, nil, sp), -1, true
			}
		}
		return base.INVALID_TYPE, -1, false
	}
	if ok_k == .Ident_Upper {
		tsym := map_ast_str(s, base.Str_Id(od.a))
		if td_id, ok := find_local_type_def(s, tsym); ok {
			return resolve_extern_throws_ctor(s, td_id, member_sym, sp)
		}
		return base.INVALID_TYPE, -1, false
	}
	if ok_k == .Field_Access {
		inner := base.Node_Id(od.a)
		if ast.ast_get_kind(s.ast_mod, inner) == .Ident_Lower {
			asym := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, inner).a))
			tsym := map_ast_str(s, base.Str_Id(od.b))
			if imp, ok := find_import_by_alias(s, asym); ok {
				if td_id, tok := find_imported_type(s, imp.module_id, tsym); tok {
					return resolve_extern_throws_ctor(s, td_id, member_sym, sp)
				}
			}
		}
	}
	return base.INVALID_TYPE, -1, false
}

@(private = "file")
resolve_extern_throws_path :: proc(
	s: ^Sema,
	segs: []u32,
	sp: base.Byte_Span,
) -> (base.Type_Id, i32, bool) {
	if len(segs) == 2 {
		s0 := map_ast_str(s, base.Str_Id(segs[0]))
		s1 := map_ast_str(s, base.Str_Id(segs[1]))
		if imp, ok := find_import_by_alias(s, s0); ok {
			if td_id, tok := find_imported_type(s, imp.module_id, s1); tok {
				return instantiate_type_def(s, td_id, nil, sp), -1, true
			}
		}
		if td_id, ok := find_local_type_def(s, s0); ok {
			return resolve_extern_throws_ctor(s, td_id, s1, sp)
		}
		return base.INVALID_TYPE, -1, false
	}
	if len(segs) == 3 {
		asym := map_ast_str(s, base.Str_Id(segs[0]))
		tsym := map_ast_str(s, base.Str_Id(segs[1]))
		csym := map_ast_str(s, base.Str_Id(segs[2]))
		if imp, ok := find_import_by_alias(s, asym); ok {
			if td_id, tok := find_imported_type(s, imp.module_id, tsym); tok {
				return resolve_extern_throws_ctor(s, td_id, csym, sp)
			}
		}
	}
	return base.INVALID_TYPE, -1, false
}

@(private = "file")
resolve_extern_throws_type :: proc(
	s: ^Sema,
	val_node: base.Node_Id,
) -> (base.Type_Id, i32, bool) {
	k := ast.ast_get_kind(s.ast_mod, val_node)
	d := ast.ast_get_data(s.ast_mod, val_node)
	sp := ast.ast_get_span(s.ast_mod, val_node)
	if k == .Ident_Upper {
		tsym := map_ast_str(s, base.Str_Id(d.a))
		if tsym == s.prelude.s_string {
			return TY_STRING, -1, true
		}
		if td_id, ok := find_local_type_def(s, tsym); ok {
			return instantiate_type_def(s, td_id, nil, sp), -1, true
		}
		return base.INVALID_TYPE, -1, false
	}
	if k == .Field_Access {
		return resolve_extern_throws_field(s, base.Node_Id(d.a), map_ast_str(s, base.Str_Id(d.b)), sp)
	}
	if k == .Path_Expr {
		return resolve_extern_throws_path(s, ast.ast_get_extra_slice(s.ast_mod, d.a, d.b), sp)
	}
	return base.INVALID_TYPE, -1, false
}

@(private = "file")
parse_extern_str_arg :: proc(
	s: ^Sema,
	val_node: base.Node_Id,
	seen: ^bool,
	out_sym: ^base.Str_Id,
	sp: base.Byte_Span,
) -> bool {
	if seen^ || ast.ast_get_kind(s.ast_mod, val_node) != .Lit_String {
		emit_sema_error(s, .E0055_Invalid_Extern_Declaration, sp, "expected string in #extern")
		return false
	}
	sym, ok := base.intern_string(s.interner, get_ast_string_lit(s, val_node))
	if !ok {
		return false
	}
	seen^ = true
	out_sym^ = sym
	return true
}

@(private = "file")
parse_js_extern_arg :: proc(
	s: ^Sema,
	arg_node: base.Node_Id,
	p: ^Js_Extern_Parse,
) -> bool {
	sp := ast.ast_get_span(s.ast_mod, arg_node)
	if ast.ast_get_kind(s.ast_mod, arg_node) != .Named_Arg {
		emit_sema_error(s, .E0055_Invalid_Extern_Declaration, sp, "expected named arg in #extern")
		return false
	}
	nd := ast.ast_get_data(s.ast_mod, arg_node)
	key := map_ast_str(s, base.Str_Id(nd.a))
	val := base.Node_Id(nd.b)
	ps := &s.prelude
	if key == ps.s_module {
		return parse_extern_str_arg(s, val, &p.has_module, &p.module_sym, sp)
	}
	if key == ps.s_name {
		return parse_extern_str_arg(s, val, &p.has_name, &p.name_sym, sp)
	}
	if key == ps.s_global {
		return parse_extern_str_arg(s, val, &p.has_global, &p.global_sym, sp)
	}
	if key == ps.s_method {
		return parse_extern_str_arg(s, val, &p.has_method, &p.method_sym, sp)
	}
	if key == ps.s_async_key {
		if p.has_async || ast.ast_get_kind(s.ast_mod, val) != .Lit_Bool {
			emit_sema_error(s, .E0055_Invalid_Extern_Declaration, sp, "async: requires Bool")
			return false
		}
		p.has_async = true
		p.is_async = ast.ast_get_data(s.ast_mod, val).a != 0
		return true
	}
	if key == ps.s_throws {
		ty, ctor_tag, ok := resolve_extern_throws_type(s, val)
		if p.has_throws || !ok {
			emit_sema_error(s, .E0055_Invalid_Extern_Declaration, sp, "invalid throws: error type")
			return false
		}
		p.has_throws = true
		p.throws_ty = ty
		p.throws_ctor_tag = ctor_tag
		return true
	}
	emit_sema_error(s, .E0055_Invalid_Extern_Declaration, sp, "unknown option in #extern(js, ...)")
	return false
}

@(private = "file")
build_js_extern_meta :: proc(p: Js_Extern_Parse) -> core_ir.Js_Extern_Meta {
	meta := core_ir.Js_Extern_Meta{
		is_async_bridge = p.is_async,
		throws_ctor_tag = p.throws_ctor_tag,
	}
	if p.has_module {
		meta.binding_kind = .Module
		meta.module_name = p.module_sym
		meta.foreign_name = p.name_sym
	} else if p.has_global {
		meta.binding_kind = .Global
		meta.foreign_name = p.global_sym
	} else {
		meta.binding_kind = .Method
		meta.foreign_name = p.method_sym
	}
	return meta
}

@(private = "file")
validate_js_extern_parsed :: proc(
	s: ^Sema,
	fd: ^Fn_Def,
	p: Js_Extern_Parse,
	attr_sp: base.Byte_Span,
) {
	kinds := (1 if p.has_module else 0) + (1 if p.has_global else 0) + (1 if p.has_method else 0)
	if kinds != 1 {
		emit_sema_error(
			s, .E0055_Invalid_Extern_Declaration, attr_sp,
			"#extern(js, ...) requires exactly one of module:, global:, or method:",
		)
		return
	}
	if p.has_module && !p.has_name {
		emit_sema_error(
			s, .E0055_Invalid_Extern_Declaration, attr_sp, "#extern(js, module: ...) requires name:",
		)
		return
	}
	if !p.has_module && p.has_name {
		emit_sema_error(
			s, .E0055_Invalid_Extern_Declaration, attr_sp, "#extern(js, name: ...) requires module:",
		)
		return
	}
	if p.has_method && fd.params_len < 1 {
		emit_sema_error(
			s, .E0055_Invalid_Extern_Declaration, attr_sp,
			"#extern(js, method: ...) requires receiver parameter",
		)
		return
	}
	rfn := resolve_type_root(&s.tp, fd.fn_type)
	if rfn == base.INVALID_TYPE || s.tp.kinds.items[u32(rfn)] != .Fn {
		return
	}
	fdesc := get_fn_desc(&s.tp, rfn)
	if p.is_async && !row_has_effect_sym(s, fdesc.effect_row, s.prelude.s_async_eff) {
		emit_sema_error(
			s, .E0055_Invalid_Extern_Declaration, attr_sp,
			"#extern async: true requires Async in declared effect row",
		)
		return
	}
	if p.has_throws {
		lbl := get_error_type_label(s, p.throws_ty)
		if !row_has_error_label(s, fdesc.error_row, lbl) {
			emit_sema_error(
				s, .E0055_Invalid_Extern_Declaration, attr_sp,
				"#extern throws: requires matching Fail<E> in declared effect row",
			)
			return
		}
		fd.throws_sema_ty = p.throws_ty
		fd.throws_ctor_tag = p.throws_ctor_tag
	}
	fd.ext_meta = build_js_extern_meta(p)
}

validate_extern_fn_decl :: proc(s: ^Sema, fn_id: Fn_Def_Id) {
	fd := &s.fn_defs.items[u32(fn_id)]
	if fd.ast_node == base.INVALID_NODE || !(.Extern in fd.attrs) {
		return
	}
	d := ast.ast_get_data(s.ast_mod, fd.ast_node)
	ex := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	if len(ex) < 9 {
		return
	}
	body := base.Node_Id(ex[4])
	if body != base.INVALID_NODE && ast.ast_get_kind(s.ast_mod, body) == .Block {
		bd := ast.ast_get_data(s.ast_mod, body)
		if bd.b > bd.a {
			emit_sema_error(
				s, .E0055_Invalid_Extern_Declaration, ast.ast_get_span(s.ast_mod, body),
				"#extern function must have an empty body",
			)
			return
		}
	}
	attr_cnt := ex[5]
	for i := u32(0); i < attr_cnt; i += 1 {
		an := base.Node_Id(ex[9 + i])
		ad := ast.ast_get_data(s.ast_mod, an)
		aitems := ast.ast_get_extra_slice(s.ast_mod, ad.a, ad.b)
		if len(aitems) == 0 || map_ast_str(s, base.Str_Id(aitems[0])) != s.prelude.s_extern {
			continue
		}
		sp := ast.ast_get_span(s.ast_mod, an)
		if len(aitems) < 2 {
			emit_sema_error(s, .E0055_Invalid_Extern_Declaration, sp, "#extern requires target")
			return
		}
		tnode := base.Node_Id(aitems[1])
		if ast.ast_get_kind(s.ast_mod, tnode) != .Ident_Lower {
			emit_sema_error(s, .E0055_Invalid_Extern_Declaration, sp, "invalid #extern target")
			return
		}
		tsym := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, tnode).a))
		ps := &s.prelude
		if tsym == ps.s_wasm || tsym == ps.s_native {
			return
		}
		if tsym != ps.s_js {
			emit_sema_error(s, .E0055_Invalid_Extern_Declaration, sp, "unsupported #extern target")
			return
		}
		parsed := Js_Extern_Parse{throws_ctor_tag = -1}
		for raw in aitems[2:] {
			if !parse_js_extern_arg(s, base.Node_Id(raw), &parsed) {
				return
			}
		}
		validate_js_extern_parsed(s, fd, parsed, sp)
		return
	}
}
