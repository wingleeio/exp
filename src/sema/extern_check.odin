package sema

import "exp:ast"
import "exp:base"
import "exp:core_ir"

@(private = "file")
Js_Extern_Parse :: struct {
	has_module:      bool,
	has_name:        bool,
	has_default:     bool,
	has_namespace:   bool,
	has_side_effect: bool,
	has_dyn_import:  bool,
	has_global:      bool,
	has_val_str:     bool,
	has_val_flag:    bool,
	has_method:      bool,
	has_get:         bool,
	has_set:         bool,
	has_new:         bool,
	has_index_get:   bool,
	has_index_set:   bool,
	has_instanceof:  bool,
	has_identity:    bool,
	has_async:       bool,
	has_throws:      bool,
	has_raw:         bool,
	has_null_none:   bool,
	has_variadic:    bool,
	has_omit_undef:  bool,
	has_range:       bool,
	is_async:        bool,
	is_raw:          bool,
	null_none:       bool,
	is_variadic:     bool,
	omit_undefined:  bool,
	is_val_mod:      bool,
	int_range_kind:  u8,
	module_sym:      base.Str_Id,
	name_sym:        base.Str_Id,
	target_sym:      base.Str_Id,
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
resolve_extern_type_ref :: proc(s: ^Sema, val_node: base.Node_Id) -> (Type_Def_Id, bool) {
	k := ast.ast_get_kind(s.ast_mod, val_node)
	d := ast.ast_get_data(s.ast_mod, val_node)
	if k == .Ident_Upper {
		return find_local_type_def(s, map_ast_str(s, base.Str_Id(d.a)))
	}
	if k == .Field_Access {
		obj := base.Node_Id(d.a)
		if ast.ast_get_kind(s.ast_mod, obj) == .Ident_Lower {
			asym := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, obj).a))
			if imp, ok := find_import_by_alias(s, asym); ok {
				return find_imported_type(s, imp.module_id, map_ast_str(s, base.Str_Id(d.b)))
			}
		}
	}
	if k == .Path_Expr {
		segs := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
		if len(segs) == 2 {
			s0 := map_ast_str(s, base.Str_Id(segs[0]))
			s1 := map_ast_str(s, base.Str_Id(segs[1]))
			if imp, ok := find_import_by_alias(s, s0); ok {
				return find_imported_type(s, imp.module_id, s1)
			}
		}
	}
	return INVALID_TYPE_DEF, false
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
parse_extern_bool_arg :: proc(
	s: ^Sema,
	val_node: base.Node_Id,
	seen: ^bool,
	out_val: ^bool,
	sp: base.Byte_Span,
) -> bool {
	if seen^ || ast.ast_get_kind(s.ast_mod, val_node) != .Lit_Bool {
		emit_sema_error(s, .E0055_Invalid_Extern_Declaration, sp, "expected Bool in #extern")
		return false
	}
	seen^ = true
	out_val^ = ast.ast_get_data(s.ast_mod, val_node).a != 0
	return true
}

@(private = "file")
parse_extern_range_arg :: proc(
	s: ^Sema,
	val: base.Node_Id,
	p: ^Js_Extern_Parse,
	sp: base.Byte_Span,
) -> bool {
	rsym := base.INVALID_STR
	if !parse_extern_str_arg(s, val, &p.has_range, &rsym, sp) {
		return false
	}
	rt := get_sym_text(s, rsym)
	if rt == "u32" {
		p.int_range_kind = 1
		return true
	}
	if rt == "i32" {
		p.int_range_kind = 2
		return true
	}
	emit_sema_error(s, .E0055_Invalid_Extern_Declaration, sp, "range: expects \"u32\" or \"i32\"")
	return false
}

@(private = "file")
parse_extern_true_flag :: proc(
	s: ^Sema,
	val: base.Node_Id,
	seen: ^bool,
	sp: base.Byte_Span,
) -> bool {
	ok_v := false
	if !parse_extern_bool_arg(s, val, seen, &ok_v, sp) {
		return false
	}
	if !ok_v {
		emit_sema_error(s, .E0055_Invalid_Extern_Declaration, sp, "flag option in #extern must be true")
		return false
	}
	return true
}

@(private = "file")
parse_js_extern_arg_b :: proc(
	s: ^Sema,
	key: base.Str_Id,
	val: base.Node_Id,
	p: ^Js_Extern_Parse,
	sp: base.Byte_Span,
) -> bool {
	ps := &s.prelude
	if key == ps.s_index_get {
		return parse_extern_true_flag(s, val, &p.has_index_get, sp)
	}
	if key == ps.s_index_set {
		return parse_extern_true_flag(s, val, &p.has_index_set, sp)
	}
	if key == ps.s_default {
		return parse_extern_true_flag(s, val, &p.has_default, sp)
	}
	if key == ps.s_namespace {
		return parse_extern_true_flag(s, val, &p.has_namespace, sp)
	}
	if key == ps.s_dynamic_import {
		return parse_extern_true_flag(s, val, &p.has_dyn_import, sp)
	}
	if key == ps.s_identity {
		return parse_extern_true_flag(s, val, &p.has_identity, sp)
	}
	if key == ps.s_raw {
		return parse_extern_bool_arg(s, val, &p.has_raw, &p.is_raw, sp)
	}
	if key == ps.s_null_none {
		return parse_extern_bool_arg(s, val, &p.has_null_none, &p.null_none, sp)
	}
	if key == ps.s_variadic {
		return parse_extern_bool_arg(s, val, &p.has_variadic, &p.is_variadic, sp)
	}
	if key == ps.s_omit_undefined {
		return parse_extern_bool_arg(s, val, &p.has_omit_undef, &p.omit_undefined, sp)
	}
	if key == ps.s_range_key {
		return parse_extern_range_arg(s, val, p, sp)
	}
	if key == ps.s_async_key {
		return parse_extern_bool_arg(s, val, &p.has_async, &p.is_async, sp)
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
	if key == ps.s_side_effect {
		return parse_extern_str_arg(s, val, &p.has_side_effect, &p.module_sym, sp)
	}
	if key == ps.s_global {
		return parse_extern_str_arg(s, val, &p.has_global, &p.target_sym, sp)
	}
	if key == ps.s_val {
		if ast.ast_get_kind(s.ast_mod, val) == .Lit_Bool {
			return parse_extern_bool_arg(s, val, &p.has_val_flag, &p.is_val_mod, sp)
		}
		return parse_extern_str_arg(s, val, &p.has_val_str, &p.target_sym, sp)
	}
	if key == ps.s_method {
		return parse_extern_str_arg(s, val, &p.has_method, &p.target_sym, sp)
	}
	if key == ps.s_get {
		return parse_extern_str_arg(s, val, &p.has_get, &p.target_sym, sp)
	}
	if key == ps.s_set {
		return parse_extern_str_arg(s, val, &p.has_set, &p.target_sym, sp)
	}
	if key == ps.s_new {
		return parse_extern_str_arg(s, val, &p.has_new, &p.target_sym, sp)
	}
	if key == ps.s_instanceof {
		return parse_extern_str_arg(s, val, &p.has_instanceof, &p.target_sym, sp)
	}
	return parse_js_extern_arg_b(s, key, val, p, sp)
}

@(private = "file")
build_js_extern_meta :: proc(p: Js_Extern_Parse) -> core_ir.Js_Extern_Meta {
	meta := core_ir.Js_Extern_Meta{
		is_async_bridge = p.is_async,
		is_raw          = p.is_raw,
		null_none       = p.null_none,
		is_variadic     = p.is_variadic,
		omit_undefined  = p.omit_undefined,
		is_val          = p.is_val_mod,
		int_range_kind  = p.int_range_kind,
		throws_ctor_tag = p.throws_ctor_tag,
	}
	if p.has_module {
		meta.module_name = p.module_sym
		if p.has_default {
			meta.binding_kind = .Module_Default
		} else if p.has_namespace {
			meta.binding_kind = .Module_Namespace
			meta.is_val = true
		} else {
			meta.binding_kind = .Module
			meta.foreign_name = p.name_sym
		}
	} else if p.has_side_effect {
		meta.binding_kind = .Side_Effect
		meta.module_name = p.module_sym
	} else if p.has_dyn_import {
		meta.binding_kind = .Dynamic_Import
	} else if p.has_global {
		meta.binding_kind = .Global
		meta.foreign_name = p.target_sym
	} else if p.has_val_str {
		meta.binding_kind = .Val
		meta.foreign_name = p.target_sym
	} else if p.has_method {
		meta.binding_kind = .Method
		meta.foreign_name = p.target_sym
	} else if p.has_get {
		meta.binding_kind = .Get
		meta.foreign_name = p.target_sym
	} else if p.has_set {
		meta.binding_kind = .Set
		meta.foreign_name = p.target_sym
	} else if p.has_new {
		meta.binding_kind = .New
		meta.foreign_name = p.target_sym
	} else if p.has_index_get {
		meta.binding_kind = .Index_Get
	} else if p.has_index_set {
		meta.binding_kind = .Index_Set
	} else if p.has_identity {
		meta.binding_kind = .Identity
	} else {
		meta.binding_kind = .Instanceof
		meta.foreign_name = p.target_sym
	}
	return meta
}

@(private = "file")
validate_js_extern_variadic :: proc(
	s: ^Sema,
	fd: ^Fn_Def,
	p: Js_Extern_Parse,
	attr_sp: base.Byte_Span,
) -> bool {
	if !p.is_variadic {
		return true
	}
	min_p: u16 = 2 if p.has_method else 1
	if fd.params_len < min_p {
		emit_sema_error(
			s, .E0055_Invalid_Extern_Declaration, attr_sp, "variadic: requires array parameter",
		)
		return false
	}
	rfn := resolve_type_root(&s.tp, fd.fn_type)
	if rfn == base.INVALID_TYPE || s.tp.kinds.items[u32(rfn)] != .Fn {
		return true
	}
	ps := get_fn_params(&s.tp, get_fn_desc(&s.tp, rfn))
	if len(ps) > 0 {
		lk := s.tp.kinds.items[u32(resolve_type_root(&s.tp, ps[len(ps) - 1]))]
		if lk != .List && lk != .Opaque_Extern && lk != .Vector {
			emit_sema_error(
				s, .E0055_Invalid_Extern_Declaration, attr_sp,
				"variadic: last parameter must be List, Vector, or MutArray",
			)
			return false
		}
	}
	return true
}

@(private = "file")
validate_js_extern_arity :: proc(
	s: ^Sema,
	fd: ^Fn_Def,
	p: Js_Extern_Parse,
	attr_sp: base.Byte_Span,
) -> bool {
	if (p.has_method || p.has_get || p.has_instanceof) && fd.params_len < 1 {
		emit_sema_error(
			s, .E0055_Invalid_Extern_Declaration, attr_sp,
			"#extern(js, ...) requires receiver parameter",
		)
		return false
	}
	if p.has_get && fd.params_len != 1 {
		emit_sema_error(s, .E0055_Invalid_Extern_Declaration, attr_sp, "get: expects 1 parameter")
		return false
	}
	if p.has_instanceof && fd.params_len != 1 {
		emit_sema_error(s, .E0055_Invalid_Extern_Declaration, attr_sp, "instanceof: expects 1 param")
		return false
	}
	if p.has_identity && fd.params_len != 1 {
		emit_sema_error(s, .E0055_Invalid_Extern_Declaration, attr_sp, "identity: expects 1 param")
		return false
	}
	if p.has_set && fd.params_len != 2 {
		emit_sema_error(s, .E0055_Invalid_Extern_Declaration, attr_sp, "set: expects 2 parameters")
		return false
	}
	if p.has_index_get && fd.params_len != 2 {
		emit_sema_error(s, .E0055_Invalid_Extern_Declaration, attr_sp, "index_get: expects 2 params")
		return false
	}
	if p.has_index_set && fd.params_len != 3 {
		emit_sema_error(s, .E0055_Invalid_Extern_Declaration, attr_sp, "index_set: expects 3 params")
		return false
	}
	if (p.has_val_str || p.is_val_mod || p.has_side_effect || p.has_namespace) &&
		fd.params_len != 0 {
		emit_sema_error(s, .E0055_Invalid_Extern_Declaration, attr_sp, "binding expects 0 params")
		return false
	}
	if p.has_dyn_import && (fd.params_len != 1 || !p.is_async) {
		emit_sema_error(
			s, .E0055_Invalid_Extern_Declaration, attr_sp,
			"dynamic_import: requires 1 specifier param and async: true",
		)
		return false
	}
	return validate_js_extern_variadic(s, fd, p, attr_sp)
}

@(private = "file")
validate_js_extern_parsed :: proc(
	s: ^Sema,
	fd: ^Fn_Def,
	p: Js_Extern_Parse,
	attr_sp: base.Byte_Span,
) {
	kinds := (1 if p.has_module else 0) + (1 if p.has_side_effect else 0) +
		(1 if p.has_dyn_import else 0) + (1 if p.has_global else 0) +
		(1 if p.has_val_str else 0) + (1 if p.has_method else 0) +
		(1 if p.has_get else 0) + (1 if p.has_set else 0) + (1 if p.has_new else 0) +
		(1 if p.has_index_get else 0) + (1 if p.has_index_set else 0) +
		(1 if p.has_instanceof else 0) + (1 if p.has_identity else 0)
	if kinds != 1 {
		emit_sema_error(
			s, .E0055_Invalid_Extern_Declaration, attr_sp,
			"#extern(js, ...) requires exactly one binding kind",
		)
		return
	}
	mod_forms := (1 if p.has_name else 0) + (1 if p.has_default else 0) +
		(1 if p.has_namespace else 0)
	if p.has_module && mod_forms != 1 {
		emit_sema_error(
			s, .E0055_Invalid_Extern_Declaration, attr_sp,
			"#extern(js, module: ...) requires exactly one of name:, default:, or namespace:",
		)
		return
	}
	if !p.has_module && mod_forms > 0 {
		emit_sema_error(
			s, .E0055_Invalid_Extern_Declaration, attr_sp,
			"name:/default:/namespace: requires module:",
		)
		return
	}
	if !validate_js_extern_arity(s, fd, p, attr_sp) {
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

@(private = "file")
check_opaque_extends_cycle :: proc(
	s: ^Sema,
	def_id: Type_Def_Id,
	super_id: Type_Def_Id,
	sp: base.Byte_Span,
) -> bool {
	cur := super_id
	for step := u32(0); step < 32 && cur != INVALID_TYPE_DEF; step += 1 {
		if cur == def_id {
			emit_sema_error(
				s, .E0055_Invalid_Extern_Declaration, sp, "cyclic #extern opaque type inheritance",
			)
			return false
		}
		cur = s.type_defs.items[u32(cur)].super_type
	}
	return true
}

@(private = "file")
parse_opaque_extern_args :: proc(
	s: ^Sema,
	def_id: Type_Def_Id,
	args: []u32,
	attr_sp: base.Byte_Span,
) {
	ps := &s.prelude
	has_type := false
	has_ext := false
	ts_sym := s.type_defs.items[u32(def_id)].name
	super_id := INVALID_TYPE_DEF
	for raw in args {
		an := base.Node_Id(raw)
		sp := ast.ast_get_span(s.ast_mod, an)
		if ast.ast_get_kind(s.ast_mod, an) != .Named_Arg {
			emit_sema_error(s, .E0055_Invalid_Extern_Declaration, sp, "expected named arg")
			return
		}
		nd := ast.ast_get_data(s.ast_mod, an)
		key := map_ast_str(s, base.Str_Id(nd.a))
		val := base.Node_Id(nd.b)
		if key == ps.s_type_key {
			if !parse_extern_str_arg(s, val, &has_type, &ts_sym, sp) {
				return
			}
		} else if key == ps.s_extends {
			if has_ext {
				emit_sema_error(s, .E0055_Invalid_Extern_Declaration, sp, "duplicate extends:")
				return
			}
			sid, ok := resolve_extern_type_ref(s, val)
			if !ok || s.type_defs.items[u32(sid)].kind != .Opaque_Extern {
				emit_sema_error(
					s, .E0055_Invalid_Extern_Declaration, sp,
					"extends: must name an #extern opaque type",
				)
				return
			}
			if !check_opaque_extends_cycle(s, def_id, sid, sp) {
				return
			}
			has_ext = true
			super_id = sid
		} else {
			emit_sema_error(
				s, .E0055_Invalid_Extern_Declaration, sp, "unknown option on #extern type",
			)
			return
		}
	}
	_ = attr_sp
	s.type_defs.items[u32(def_id)].extern_ts_name = ts_sym
	s.type_defs.items[u32(def_id)].super_type = super_id
}

populate_opaque_extern_type :: proc(s: ^Sema, def_id: Type_Def_Id) {
	td := &s.type_defs.items[u32(def_id)]
	if td.is_imported || td.ast_node == base.INVALID_NODE {
		return
	}
	td.extern_ts_name = td.name
	d := ast.ast_get_data(s.ast_mod, td.ast_node)
	ex := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	if len(ex) < 4 {
		return
	}
	attr_cnt := ex[2]
	found_extern := false
	for i := u32(0); i < attr_cnt; i += 1 {
		an := base.Node_Id(ex[4 + i])
		ad := ast.ast_get_data(s.ast_mod, an)
		aitems := ast.ast_get_extra_slice(s.ast_mod, ad.a, ad.b)
		if len(aitems) == 0 || map_ast_str(s, base.Str_Id(aitems[0])) != s.prelude.s_extern {
			continue
		}
		found_extern = true
		sp := ast.ast_get_span(s.ast_mod, an)
		if len(aitems) < 2 || ast.ast_get_kind(s.ast_mod, base.Node_Id(aitems[1])) != .Ident_Lower {
			emit_sema_error(s, .E0055_Invalid_Extern_Declaration, sp, "#extern type requires target")
			return
		}
		tsym := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, base.Node_Id(aitems[1])).a))
		ps := &s.prelude
		if tsym == ps.s_wasm || tsym == ps.s_native {
			return
		}
		if tsym != ps.s_js {
			emit_sema_error(s, .E0055_Invalid_Extern_Declaration, sp, "unsupported #extern target")
			return
		}
		parse_opaque_extern_args(s, def_id, aitems[2:], sp)
		return
	}
	if !found_extern {
		emit_sema_error(
			s, .E0055_Invalid_Extern_Declaration, td.span,
			"opaque 'type' without '=' requires #extern attribute",
		)
	}
}

find_extern_setter_on_type :: proc(
	s: ^Sema,
	type_def: Type_Def_Id,
	prop_sym: base.Str_Id,
) -> (Fn_Def_Id, bool) {
	if s.indices_built && !s.has_any_methods {
		return INVALID_FN_DEF, false
	}
	cur := type_def
	for step := u32(0); step < 32 && cur != INVALID_TYPE_DEF; step += 1 {
		cur_fn := s.type_defs.items[u32(cur)].first_method_fn
		for cur_fn != INVALID_FN_DEF {
			fd := s.fn_defs.items[u32(cur_fn)]
			if fd.is_method && (.Extern in fd.attrs) {
				if jm, is_js := fd.ext_meta.(core_ir.Js_Extern_Meta);
				   is_js && jm.binding_kind == .Set && jm.foreign_name == prop_sym {
					return fd.id, true
				}
			}
			cur_fn = fd.next_type_method
		}
		cur = s.type_defs.items[u32(cur)].super_type
	}
	return INVALID_FN_DEF, false
}

find_extern_index_fn_on_type :: proc(
	s: ^Sema,
	type_def: Type_Def_Id,
	is_set: bool,
) -> (Fn_Def_Id, bool) {
	if s.indices_built && !s.has_any_methods {
		return INVALID_FN_DEF, false
	}
	want: core_ir.Js_Binding_Kind = .Index_Set if is_set else .Index_Get
	cur := type_def
	for step := u32(0); step < 32 && cur != INVALID_TYPE_DEF; step += 1 {
		cur_fn := s.type_defs.items[u32(cur)].first_method_fn
		for cur_fn != INVALID_FN_DEF {
			fd := s.fn_defs.items[u32(cur_fn)]
			if fd.is_method && (.Extern in fd.attrs) {
				if jm, is_js := fd.ext_meta.(core_ir.Js_Extern_Meta);
				   is_js && jm.binding_kind == want {
					return fd.id, true
				}
			}
			cur_fn = fd.next_type_method
		}
		cur = s.type_defs.items[u32(cur)].super_type
	}
	return INVALID_FN_DEF, false
}

is_extern_val_fn :: proc(s: ^Sema, fn_id: Fn_Def_Id) -> bool {
	fd := s.fn_defs.items[u32(fn_id)]
	if !(.Extern in fd.attrs) || fd.params_len != 0 {
		return false
	}
	jm, is_js := fd.ext_meta.(core_ir.Js_Extern_Meta)
	if !is_js {
		return false
	}
	return jm.binding_kind == .Val || jm.binding_kind == .Module_Namespace || jm.is_val
}

is_extern_get_method :: proc(s: ^Sema, fn_id: Fn_Def_Id) -> bool {
	fd := s.fn_defs.items[u32(fn_id)]
	if !(.Extern in fd.attrs) || !fd.is_method || fd.params_len != 1 {
		return false
	}
	jm, is_js := fd.ext_meta.(core_ir.Js_Extern_Meta)
	return is_js && jm.binding_kind == .Get
}

@(private = "file")
is_valid_js_export_ident :: proc(name: string) -> bool {
	if len(name) == 0 {
		return false
	}
	for i := 0; i < len(name); i += 1 {
		c := name[i]
		ok := (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_' || c == '$' ||
			(i > 0 && c >= '0' && c <= '9')
		if !ok {
			return false
		}
	}
	return true
}

@(private = "file")
parse_js_export_args :: proc(
	s: ^Sema,
	args: []u32,
	is_fn: bool,
	attr_sp: base.Byte_Span,
) -> (core_ir.Js_Export_Meta, bool) {
	ps := &s.prelude
	meta: core_ir.Js_Export_Meta
	has_def, has_cls, has_em, has_en: bool
	for raw in args {
		an := base.Node_Id(raw)
		sp := ast.ast_get_span(s.ast_mod, an)
		if ast.ast_get_kind(s.ast_mod, an) != .Named_Arg {
			emit_sema_error(s, .E0055_Invalid_Extern_Declaration, sp, "expected named arg")
			return {}, false
		}
		nd := ast.ast_get_data(s.ast_mod, an)
		key := map_ast_str(s, base.Str_Id(nd.a))
		val := base.Node_Id(nd.b)
		if key == ps.s_export_default {
			if !parse_extern_bool_arg(s, val, &has_def, &meta.export_default, sp) {
				return {}, false
			}
		} else if key == ps.s_export_class {
			if !is_fn {
				emit_sema_error(
					s, .E0055_Invalid_Extern_Declaration, sp,
					"export_class: is only supported on top-level export fn",
				)
				return {}, false
			}
			if !parse_extern_str_arg(s, val, &has_cls, &meta.class_name, sp) {
				return {}, false
			}
		} else if key == ps.s_extends_module {
			if !parse_extern_str_arg(s, val, &has_em, &meta.extends_module, sp) {
				return {}, false
			}
		} else if key == ps.s_extends_name {
			if !parse_extern_str_arg(s, val, &has_en, &meta.extends_name, sp) {
				return {}, false
			}
		} else {
			emit_sema_error(
				s, .E0055_Invalid_Extern_Declaration, sp, "unknown option on #extern(js, export_*)",
			)
			return {}, false
		}
	}
	if has_cls && !is_valid_js_export_ident(get_sym_text(s, meta.class_name)) {
		emit_sema_error(
			s, .E0055_Invalid_Extern_Declaration, attr_sp, "export_class: must be a JS identifier",
		)
		return {}, false
	}
	if (has_em || has_en) && !has_cls {
		emit_sema_error(
			s, .E0055_Invalid_Extern_Declaration, attr_sp,
			"extends_module:/extends_name: require export_class:",
		)
		return {}, false
	}
	if has_em && !has_en {
		emit_sema_error(
			s, .E0055_Invalid_Extern_Declaration, attr_sp, "extends_module: requires extends_name:",
		)
		return {}, false
	}
	return meta, true
}

@(private = "file")
validate_js_export_class_field :: proc(
	s: ^Sema,
	fname: base.Str_Id,
	raw_ty: base.Type_Id,
	sp: base.Byte_Span,
) -> bool {
	ft := resolve_type_root(&s.tp, raw_ty)
	if ft == base.INVALID_TYPE || s.tp.kinds.items[u32(ft)] != .Fn {
		emit_sema_error(
			s, .E0055_Invalid_Extern_Declaration, sp,
			"export_class: descriptor record fields must be functions",
		)
		return false
	}
	if fname == s.prelude.s_init_field {
		fdesc := get_fn_desc(&s.tp, ft)
		if row_has_effect_sym(s, fdesc.effect_row, s.prelude.s_async_eff) {
			emit_sema_error(
				s, .E0055_Invalid_Extern_Declaration, sp,
				"export_class: __init cannot perform Async",
			)
			return false
		}
	}
	return true
}

@(private = "file")
validate_js_export_class_fn :: proc(s: ^Sema, fd: ^Fn_Def, attr_sp: base.Byte_Span) -> bool {
	if fd.params_len != 0 {
		emit_sema_error(
			s, .E0055_Invalid_Extern_Declaration, attr_sp,
			"export_class: descriptor factory must take 0 parameters",
		)
		return false
	}
	if fd.abi_mode != .Pure {
		emit_sema_error(
			s, .E0055_Invalid_Extern_Declaration, attr_sp,
			"export_class: descriptor factory must be pure",
		)
		return false
	}
	rfn := resolve_type_root(&s.tp, fd.fn_type)
	if rfn == base.INVALID_TYPE || s.tp.kinds.items[u32(rfn)] != .Fn {
		return false
	}
	ret_ty := resolve_type_root(&s.tp, get_fn_desc(&s.tp, rfn).ret_type)
	for step := 0; step < 16 && ret_ty != base.INVALID_TYPE &&
		s.tp.kinds.items[u32(ret_ty)] == .Distinct; step += 1 {
		td_id := s.tp.a.items[u32(ret_ty)]
		ret_ty = resolve_type_root(&s.tp, s.type_defs.items[td_id].underlying_type)
	}
	if ret_ty == base.INVALID_TYPE {
		return false
	}
	rk := s.tp.kinds.items[u32(ret_ty)]
	if rk == .Record {
		row_id := resolve_row_root(&s.tp, base.Row_Id(s.tp.a.items[u32(ret_ty)]))
		entries: Dyn_Buf(Row_Entry)
		buf_init(&entries, 64)
		defer buf_destroy(&entries, s.scratch_alloc)
		_, _, _ = flatten_row(&s.uc, row_id, &entries)
		for e in buf_slice(&entries) {
			if !validate_js_export_class_field(s, e.label_sym, e.payload, attr_sp) {
				return false
			}
		}
		return true
	}
	if rk == .Variant {
		td := s.type_defs.items[s.tp.a.items[u32(ret_ty)]]
		if td.kind == .Struct && td.ctors_len == 1 {
			cd := s.ctor_defs.items[td.ctors_start]
			for fi := cd.fields_start; fi < cd.fields_start + u32(cd.fields_len); fi += 1 {
				fld := s.field_defs.items[fi]
				if !validate_js_export_class_field(s, fld.name, fld.type_id, attr_sp) {
					return false
				}
			}
			return true
		}
	}
	emit_sema_error(
		s, .E0055_Invalid_Extern_Declaration, attr_sp,
		"export_class: function must return a record or struct of functions",
	)
	return false
}

@(private = "file")
validate_js_export_attr_slice :: proc(
	s: ^Sema,
	attr_nodes: []u32,
	is_fn: bool,
	is_exported: bool,
	decl_span: base.Byte_Span,
	has_default: ^bool,
) -> (core_ir.Js_Export_Meta, base.Byte_Span, bool) {
	ps := &s.prelude
	for raw_an in attr_nodes {
		an := base.Node_Id(raw_an)
		ad := ast.ast_get_data(s.ast_mod, an)
		aitems := ast.ast_get_extra_slice(s.ast_mod, ad.a, ad.b)
		if len(aitems) < 3 || map_ast_str(s, base.Str_Id(aitems[0])) != ps.s_extern {
			continue
		}
		tnode := base.Node_Id(aitems[1])
		if ast.ast_get_kind(s.ast_mod, tnode) != .Ident_Lower ||
			map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, tnode).a)) != ps.s_js {
			continue
		}
		sp := ast.ast_get_span(s.ast_mod, an)
		if !is_exported {
			emit_sema_error(
				s, .E0055_Invalid_Extern_Declaration, decl_span,
				"#extern(js, export_*) requires an 'export' declaration",
			)
			return {}, sp, false
		}
		meta, ok := parse_js_export_args(s, aitems[2:], is_fn, sp)
		if !ok {
			return {}, sp, false
		}
		if meta.export_default {
			if has_default^ {
				emit_sema_error(
					s, .E0055_Invalid_Extern_Declaration, sp,
					"duplicate #extern(js, export_default: true) in module",
				)
				return {}, sp, false
			}
			has_default^ = true
		}
		return meta, sp, true
	}
	return {}, decl_span, false
}

validate_js_export_decls :: proc(s: ^Sema) {
	has_default := false
	for i := u32(1); i < s.fn_defs.count; i += 1 {
		fd := &s.fn_defs.items[i]
		if fd.is_imported || !(.Js_Export in fd.attrs) || fd.ast_node == base.INVALID_NODE {
			continue
		}
		if fd.is_method || (.Extern in fd.attrs) {
			emit_sema_error(
				s, .E0055_Invalid_Extern_Declaration, fd.span,
				"#extern(js, export_*) is only valid on top-level non-extern functions",
			)
			continue
		}
		d := ast.ast_get_data(s.ast_mod, fd.ast_node)
		ex := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
		if len(ex) < 9 || len(ex) < int(9 + ex[5]) {
			continue
		}
		meta, sp, ok := validate_js_export_attr_slice(
			s, ex[9 : 9 + ex[5]], true, fd.is_exported, fd.span, &has_default,
		)
		if !ok {
			continue
		}
		if meta.class_name != base.INVALID_STR && !validate_js_export_class_fn(s, fd, sp) {
			continue
		}
		fd.js_export = meta
	}
	for i := u32(1); i < s.bind_defs.count; i += 1 {
		bd := &s.bind_defs.items[i]
		if bd.is_imported || bd.ast_node == base.INVALID_NODE {
			continue
		}
		d := ast.ast_get_data(s.ast_mod, bd.ast_node)
		ex := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
		if len(ex) <= 3 {
			continue
		}
		meta, _, ok := validate_js_export_attr_slice(
			s, ex[3:], false, bd.is_exported, bd.span, &has_default,
		)
		if ok {
			bd.js_export = meta
		}
	}
}
