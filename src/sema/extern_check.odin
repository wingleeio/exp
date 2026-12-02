package sema

import "exp:ast"
import "exp:base"
import "exp:core_ir"

@(private = "file")
Js_Extern_Parse :: struct {
	has_module:  bool,
	has_name:    bool,
	has_global:  bool,
	has_method:  bool,
	has_async:   bool,
	has_throws:  bool,
	is_async:    bool,
	module_sym:  base.Str_Id,
	name_sym:    base.Str_Id,
	global_sym:  base.Str_Id,
	method_sym:  base.Str_Id,
	throws_ty:   base.Type_Id,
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
resolve_extern_throws_type :: proc(s: ^Sema, val_node: base.Node_Id) -> (base.Type_Id, bool) {
	k := ast.ast_get_kind(s.ast_mod, val_node)
	d := ast.ast_get_data(s.ast_mod, val_node)
	sp := ast.ast_get_span(s.ast_mod, val_node)
	if k == .Ident_Upper {
		tsym := map_ast_str(s, base.Str_Id(d.a))
		if td_id, ok := find_local_type_def(s, tsym); ok {
			return instantiate_type_def(s, td_id, nil, sp), true
		}
		return base.INVALID_TYPE, false
	}
	if k == .Field_Access {
		obj := base.Node_Id(d.a)
		if ast.ast_get_kind(s.ast_mod, obj) == .Ident_Lower {
			asym := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, obj).a))
			tsym := map_ast_str(s, base.Str_Id(d.b))
			if imp, ok := find_import_by_alias(s, asym); ok {
				if td_id, tok := find_imported_type(s, imp.module_id, tsym); tok {
					return instantiate_type_def(s, td_id, nil, sp), true
				}
			}
		}
	}
	return base.INVALID_TYPE, false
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
		ty, ok := resolve_extern_throws_type(s, val)
		if p.has_throws || !ok {
			emit_sema_error(s, .E0055_Invalid_Extern_Declaration, sp, "invalid throws: error type")
			return false
		}
		p.has_throws = true
		p.throws_ty = ty
		return true
	}
	emit_sema_error(s, .E0055_Invalid_Extern_Declaration, sp, "unknown option in #extern(js, ...)")
	return false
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
	}
	meta := core_ir.Js_Extern_Meta{is_async_bridge = p.is_async}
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
	fd.ext_meta = meta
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
		parsed: Js_Extern_Parse
		for raw in aitems[2:] {
			if !parse_js_extern_arg(s, base.Node_Id(raw), &parsed) {
				return
			}
		}
		validate_js_extern_parsed(s, fd, parsed, sp)
		return
	}
}
