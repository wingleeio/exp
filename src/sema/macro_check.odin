package sema

import "exp:ast"
import "exp:base"

Macro_Kind :: enum u8 {
	Invalid,
	Attribute,
	Derive,
	Item,
	Expr,
	Inert,
	Validate_Module,
}

Macro_Phase_Flag :: enum u8 {
	Syntax,
	Semantic_Transform,
	Semantic_Validate,
	Specialize,
}

Macro_Phase_Flags :: bit_set[Macro_Phase_Flag; u8]

Macro_Target_Flag :: enum u8 {
	Fn,
	Struct,
	Enum,
	Type,
	Trait,
	Effect,
	Handler,
	Binding,
	Field,
	Ctor,
	Effect_Op,
	Trait_Method,
	Module,
}

Macro_Target_Flags :: bit_set[Macro_Target_Flag; u16]

Macro_Cap_Flag :: enum u8 {
	Read_Files,
	Read_Env,
	Target_Info,
}

Macro_Cap_Flags :: bit_set[Macro_Cap_Flag; u8]

Macro_Def :: struct {
	id:            base.Macro_Def_Id,
	fn_id:         Fn_Def_Id,
	name:          base.Str_Id,
	origin_module: base.Module_Id,
	is_exported:   bool,
	is_imported:   bool,
	kind:          Macro_Kind,
	phases:        Macro_Phase_Flags,
	targets:       Macro_Target_Flags,
	caps:          Macro_Cap_Flags,
	package_path:  base.Str_Id,
	entry_name:    base.Str_Id,
	ast_node:      base.Node_Id,
	span:          base.Byte_Span,
}

@(private = "file")
parse_macro_kind_str :: proc(txt: string) -> Macro_Kind {
	if txt == "attribute" {
		return .Attribute
	}
	if txt == "derive" {
		return .Derive
	}
	if txt == "item" {
		return .Item
	}
	if txt == "expr" {
		return .Expr
	}
	if txt == "inert" {
		return .Inert
	}
	if txt == "validate_module" {
		return .Validate_Module
	}
	return .Invalid
}

@(private = "file")
parse_macro_phase_list :: proc(s: ^Sema, list_node: base.Node_Id) -> (Macro_Phase_Flags, bool) {
	if ast.ast_get_kind(s.ast_mod, list_node) != .List_Lit {
		return {}, false
	}
	d := ast.ast_get_data(s.ast_mod, list_node)
	elems := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	flags: Macro_Phase_Flags
	for raw in elems {
		en := base.Node_Id(raw)
		if ast.ast_get_kind(s.ast_mod, en) != .Lit_String {
			return {}, false
		}
		txt := get_ast_string_lit(s, en)
		if txt == "syntax" {
			flags += {.Syntax}
		} else if txt == "semantic" || txt == "semantic_transform" {
			flags += {.Semantic_Transform}
		} else if txt == "validate" || txt == "semantic_validate" {
			flags += {.Semantic_Validate}
		} else if txt == "specialize" || txt == "lower" {
			flags += {.Specialize}
		} else {
			return {}, false
		}
	}
	return flags, true
}

@(private = "file")
parse_macro_target_list :: proc(s: ^Sema, list_node: base.Node_Id) -> (Macro_Target_Flags, bool) {
	if ast.ast_get_kind(s.ast_mod, list_node) != .List_Lit {
		return {}, false
	}
	d := ast.ast_get_data(s.ast_mod, list_node)
	elems := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	flags: Macro_Target_Flags
	for raw in elems {
		en := base.Node_Id(raw)
		if ast.ast_get_kind(s.ast_mod, en) != .Lit_String {
			return {}, false
		}
		if flag, ok := parse_single_macro_target(get_ast_string_lit(s, en)); ok {
			flags += {flag}
		} else {
			return {}, false
		}
	}
	return flags, true
}

@(private = "file")
parse_single_macro_target :: proc(txt: string) -> (Macro_Target_Flag, bool) {
	if txt == "fn" {
		return .Fn, true
	}
	if txt == "struct" {
		return .Struct, true
	}
	if txt == "enum" {
		return .Enum, true
	}
	if txt == "type" {
		return .Type, true
	}
	if txt == "trait" {
		return .Trait, true
	}
	if txt == "effect" {
		return .Effect, true
	}
	if txt == "handler" {
		return .Handler, true
	}
	if txt == "binding" {
		return .Binding, true
	}
	if txt == "field" {
		return .Field, true
	}
	if txt == "ctor" {
		return .Ctor, true
	}
	if txt == "effect_op" {
		return .Effect_Op, true
	}
	if txt == "trait_method" {
		return .Trait_Method, true
	}
	if txt == "module" {
		return .Module, true
	}
	return .Fn, false
}

@(private = "file")
parse_macro_cap_list :: proc(s: ^Sema, list_node: base.Node_Id) -> (Macro_Cap_Flags, bool) {
	if ast.ast_get_kind(s.ast_mod, list_node) != .List_Lit {
		return {}, false
	}
	d := ast.ast_get_data(s.ast_mod, list_node)
	elems := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	flags: Macro_Cap_Flags
	for raw in elems {
		en := base.Node_Id(raw)
		if ast.ast_get_kind(s.ast_mod, en) != .Lit_String {
			return {}, false
		}
		txt := get_ast_string_lit(s, en)
		if txt == "read_files" {
			flags += {.Read_Files}
		} else if txt == "read_env" {
			flags += {.Read_Env}
		} else if txt == "target_info" {
			flags += {.Target_Info}
		} else {
			return {}, false
		}
	}
	return flags, true
}

@(private = "file")
parse_macro_str_arg :: proc(
	s: ^Sema,
	val: base.Node_Id,
	sp: base.Byte_Span,
	msg: string,
) -> (base.Str_Id, bool) {
	if ast.ast_get_kind(s.ast_mod, val) != .Lit_String {
		emit_sema_error(s, .E0019_Invalid_Attribute, sp, msg)
		return base.INVALID_STR, false
	}
	sym, _ := base.intern_string(s.interner, get_ast_string_lit(s, val))
	return sym, true
}

@(private = "file")
parse_macro_attr_arg :: proc(s: ^Sema, arg: base.Node_Id, md: ^Macro_Def) -> bool {
	sp := ast.ast_get_span(s.ast_mod, arg)
	if ast.ast_get_kind(s.ast_mod, arg) != .Named_Arg {
		emit_sema_error(s, .E0019_Invalid_Attribute, sp, "#macro requires named arguments")
		return false
	}
	ad := ast.ast_get_data(s.ast_mod, arg)
	ktxt := get_sym_text(s, map_ast_str(s, base.Str_Id(ad.a)))
	val := base.Node_Id(ad.b)
	if ktxt == "package" || ktxt == "odin" || ktxt == "wasm" {
		sym, ok := parse_macro_str_arg(s, val, sp, "#macro package must be a string")
		md.package_path = sym
		return ok
	}
	if ktxt == "entry" {
		sym, ok := parse_macro_str_arg(s, val, sp, "#macro entry must be a string")
		md.entry_name = sym
		return ok
	}
	if ktxt == "kind" {
		if ast.ast_get_kind(s.ast_mod, val) != .Lit_String {
			emit_sema_error(s, .E0019_Invalid_Attribute, sp, "#macro kind must be a string")
			return false
		}
		md.kind = parse_macro_kind_str(get_ast_string_lit(s, val))
		if md.kind == .Invalid {
			emit_sema_error(s, .E0019_Invalid_Attribute, sp, "unknown #macro kind")
			return false
		}
		return true
	}
	if ktxt == "phases" {
		pf, ok := parse_macro_phase_list(s, val)
		if !ok {
			emit_sema_error(s, .E0019_Invalid_Attribute, sp, "invalid #macro phases list")
			return false
		}
		md.phases = pf
		return true
	}
	if ktxt == "targets" {
		tf, ok := parse_macro_target_list(s, val)
		if !ok {
			emit_sema_error(s, .E0019_Invalid_Attribute, sp, "invalid #macro targets list")
			return false
		}
		md.targets = tf
		return true
	}
	if ktxt == "caps" || ktxt == "capabilities" {
		cf, ok := parse_macro_cap_list(s, val)
		if !ok {
			emit_sema_error(s, .E0019_Invalid_Attribute, sp, "invalid #macro capabilities list")
			return false
		}
		md.caps = cf
		return true
	}
	emit_sema_error(s, .E0019_Invalid_Attribute, sp, "unknown #macro argument")
	return false
}

validate_macro_fn_decl :: proc(s: ^Sema, fn_id: Fn_Def_Id) {
	fd := s.fn_defs.items[u32(fn_id)]
	if fd.ast_node == base.INVALID_NODE || !(.Macro in fd.attrs) {
		return
	}
	d := ast.ast_get_data(s.ast_mod, fd.ast_node)
	ex := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	body := base.Node_Id(ex[4])
	if body != base.INVALID_NODE {
		bd := ast.ast_get_data(s.ast_mod, body)
		if len(ast.ast_get_extra_slice(s.ast_mod, bd.a, bd.b)) > 0 {
			emit_sema_error(
				s, .E0019_Invalid_Attribute, fd.span, "#macro declaration must have an empty body",
			)
		}
	}
	md := Macro_Def{
		fn_id         = fn_id,
		name          = fd.name,
		origin_module = s.module_id,
		is_exported   = fd.is_exported,
		kind          = .Attribute,
		phases        = {.Syntax},
		ast_node      = fd.ast_node,
		span          = fd.span,
	}
	attr_cnt := ex[5]
	has_phases := false
	for i := u32(0); i < attr_cnt; i += 1 {
		an := base.Node_Id(ex[9 + i])
		ad := ast.ast_get_data(s.ast_mod, an)
		aitems := ast.ast_get_extra_slice(s.ast_mod, ad.a, ad.b)
		if len(aitems) == 0 || map_ast_str(s, base.Str_Id(aitems[0])) != s.prelude.s_macro {
			continue
		}
		for raw_arg in aitems[1:] {
			arg := base.Node_Id(raw_arg)
			if ast.ast_get_kind(s.ast_mod, arg) == .Named_Arg {
				ad2 := ast.ast_get_data(s.ast_mod, arg)
				if get_sym_text(s, map_ast_str(s, base.Str_Id(ad2.a))) == "phases" {
					has_phases = true
				}
			}
			_ = parse_macro_attr_arg(s, arg, &md)
		}
	}
	if md.kind == .Validate_Module {
		if !has_phases {
			md.phases = {.Semantic_Validate}
		}
		if md.targets == {} {
			md.targets = {.Module}
		}
	}
	if md.kind != .Inert && md.entry_name == base.INVALID_STR {
		md.entry_name = fd.name
	}
	idx, ok := buf_push(&s.macro_defs, s.comp_alloc, md)
	if ok {
		s.macro_defs.items[idx].id = base.Macro_Def_Id(idx)
	}
}

find_macro_def :: proc(
	s: ^Sema,
	mod_id: base.Module_Id,
	name: base.Str_Id,
) -> (Macro_Def, bool) {
	for i := u32(1); i < s.macro_defs.count; i += 1 {
		md := s.macro_defs.items[i]
		if md.origin_module == mod_id && md.name == name {
			return md, true
		}
	}
	return Macro_Def{}, false
}

import_exported_macros :: proc(dst: ^Sema, src: ^Sema, mod_id: base.Module_Id) {
	for i := u32(1); i < src.macro_defs.count; i += 1 {
		sm := src.macro_defs.items[i]
		if !sm.is_exported || sm.is_imported {
			continue
		}
		nm := sm
		nm.origin_module = mod_id
		nm.is_imported = true
		nm.is_exported = false
		idx, ok := buf_push(&dst.macro_defs, dst.comp_alloc, nm)
		if ok {
			dst.macro_defs.items[idx].id = base.Macro_Def_Id(idx)
		}
	}
}
