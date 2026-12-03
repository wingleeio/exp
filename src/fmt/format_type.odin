package exp_fmt

import "exp:ast"
import "exp:base"
import "exp:lexer"

is_valid_shorthand_sym :: proc(sym: base.Str_Id) -> bool {
	if sym == base.INVALID_STR || sym == lexer.SYM_WILDCARD {
		return false
	}
	raw := u32(sym)
	return raw >= u32(lexer.FIRST_LOCAL_STR_ID) || raw >= u32(lexer.SYM_VALUE)
}

compute_type_pat_flat_width :: proc(f: ^Formatter, id: base.Node_Id, kind: ast.Ast_Kind) -> u32 {
	switch kind {
	case .Ty_Named, .Ty_Var, .Ty_Fn, .Ty_Tuple, .Ty_Unit, .Ty_Record, .Ty_Record_Field,
		.Ty_Effect_Row, .Ty_Effect_Entry, .Ty_Fail_Set, .Ty_Error_Union, .Ty_Constraint:
		return compute_type_flat_width(f, id, kind)
	case .Pat_Wildcard, .Pat_Ident, .Pat_Lit_Int, .Pat_Lit_Float, .Pat_Lit_Bool, .Pat_Lit_String,
		.Pat_Unit, .Pat_Ctor, .Pat_Record, .Pat_Record_Field, .Pat_Tuple, .Pat_List,
		.Pat_List_Rest, .Pat_Or:
		return compute_pat_flat_width(f, id, kind)
	case .Invalid, .Error, .Module, .Import_Decl, .Attr, .Macro_Invoke, .Fn_Decl, .Type_Decl,
		.Effect_Decl, .Handler_Decl, .Binding_Decl, .Field_Decl, .Ctor_Decl, .Fn_Sig, .Type_Alias,
		.Type_Distinct, .Type_Ability, .Type_Record, .Type_Struct, .Type_Variant, .Type_Opaque,
		.Lit_Int, .Lit_Float,
		.Lit_Bool, .Lit_String, .Lit_Unit, .String_Interp, .Format_Part, .Ident_Lower,
		.Ident_Upper, .Wildcard, .Field_Accessor, .Unary_Op, .Binary_Op, .Assign, .Bind_Pattern,
		.Field_Access, .Index_Access, .Call, .Named_Arg, .Record_Lit, .Record_Field,
		.Record_Spread, .Tuple_Lit, .List_Lit, .Map_Lit, .Map_Entry, .Range_Expr, .Block,
		.If_Expr, .Match_Expr, .Match_Arm, .For_Expr, .While_Expr, .Loop_Expr, .Break_Stmt,
		.Continue_Stmt, .Return_Stmt, .Defer_Stmt, .Use_Bind, .Use_Expr, .Use_Handle, .Lambda,
		.Do_Block, .Handle_Expr, .Handler_Clause, .Value_Clause, .Path_Expr, .Typed_Expr,
		.Paren_Expr, .Param, .Type_Param:
		return FLAT_MULTILINE
	}
	unreachable()
}

@(private = "file")
sum_comma_widths :: proc(f: ^Formatter, items: []u32, sep_len: u32) -> u32 {
	w: u32 = 0
	for raw, i in items {
		if i > 0 {
			w = add_width(w, sep_len)
		}
		w = add_width(w, get_flat_width(f, base.Node_Id(raw)))
	}
	return w
}

@(private = "file")
compute_type_flat_width :: proc(f: ^Formatter, id: base.Node_Id, kind: ast.Ast_Kind) -> u32 {
	d := ast.ast_get_data(f.ast_mod, id)
	if kind == .Ty_Var {
		return u32(len(get_sym_text(f, base.Str_Id(d.a))))
	}
	if kind == .Ty_Unit {
		return 2
	}
	if kind == .Ty_Record_Field || kind == .Ty_Constraint {
		name_len := u32(len(get_sym_text(f, base.Str_Id(d.a))))
		return add_width(name_len + 2, get_flat_width(f, base.Node_Id(d.b)))
	}
	if kind == .Ty_Effect_Entry {
		extra := u32(1) if .Is_Linear_One in ast.ast_get_flags(f.ast_mod, id) else u32(0)
		return add_width(get_flat_width(f, base.Node_Id(d.a)), extra)
	}
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	if kind == .Ty_Named {
		if len(items) == 0 {
			return 0
		}
		w := get_flat_width(f, base.Node_Id(items[0]))
		if len(items) > 1 {
			w = add_width(w, add_width(2, sum_comma_widths(f, items[1:], 2)))
		}
		return w
	}
	if kind == .Ty_Tuple {
		return add_width(2, sum_comma_widths(f, items, 2))
	}
	if kind == .Ty_Error_Union {
		return sum_comma_widths(f, items, 3)
	}
	if kind == .Ty_Fail_Set {
		if len(items) == 0 {
			return 0
		}
		base_w := get_flat_width(f, base.Node_Id(items[0]))
		return add_width(base_w, add_width(2, sum_comma_widths(f, items[1:], 3)))
	}
	if kind == .Ty_Record {
		return compute_ty_record_width(f, items)
	}
	if kind == .Ty_Effect_Row {
		return compute_ty_effect_row_width(f, items)
	}
	if kind == .Ty_Fn {
		return compute_ty_fn_width(f, items)
	}
	return FLAT_MULTILINE
}

@(private = "file")
compute_ty_record_width :: proc(f: ^Formatter, items: []u32) -> u32 {
	if len(items) == 0 {
		return 2
	}
	tail := base.Node_Id(items[0])
	fields := items[1:]
	if len(fields) == 0 {
		if tail == base.INVALID_NODE {
			return 2
		}
		return add_width(6, get_flat_width(f, tail))
	}
	w := add_width(4, sum_comma_widths(f, fields, 2))
	if tail != base.INVALID_NODE {
		w = add_width(w, add_width(3, get_flat_width(f, tail)))
	}
	return w
}

@(private = "file")
compute_ty_effect_row_width :: proc(f: ^Formatter, items: []u32) -> u32 {
	if len(items) == 0 {
		return 2
	}
	tail := base.Node_Id(items[0])
	entries := items[1:]
	if len(entries) == 0 {
		if tail != base.INVALID_NODE {
			return get_flat_width(f, tail)
		}
		return 2
	}
	w := add_width(2, sum_comma_widths(f, entries, 2))
	if tail != base.INVALID_NODE {
		w = add_width(w, add_width(3, get_flat_width(f, tail)))
	}
	return w
}

@(private = "file")
compute_ty_fn_width :: proc(f: ^Formatter, items: []u32) -> u32 {
	if len(items) < 2 {
		return 6
	}
	ret_ty := base.Node_Id(items[0])
	eff_row := base.Node_Id(items[1])
	params := items[2:]
	w := add_width(2, sum_comma_widths(f, params, 2))
	w = add_width(w, add_width(4, get_flat_width(f, ret_ty)))
	if eff_row != base.INVALID_NODE {
		w = add_width(w, add_width(3, get_flat_width(f, eff_row)))
	}
	return w
}

@(private = "file")
compute_pat_flat_width :: proc(f: ^Formatter, id: base.Node_Id, kind: ast.Ast_Kind) -> u32 {
	d := ast.ast_get_data(f.ast_mod, id)
	if kind == .Pat_Wildcard {
		return 1
	}
	if kind == .Pat_Unit {
		return 2
	}
	if kind == .Pat_Ident {
		return u32(len(get_sym_text(f, base.Str_Id(d.a))))
	}
	if kind == .Pat_Lit_Bool {
		return 4 if d.a != 0 else 5
	}
	if kind == .Pat_Lit_Int || kind == .Pat_Lit_Float || kind == .Pat_Lit_String {
		return compute_lit_flat_width(f, id, kind)
	}
	if kind == .Pat_List_Rest {
		inner := base.Node_Id(d.a)
		return add_width(3, get_flat_width(f, inner))
	}
	if kind == .Pat_Or {
		lw := get_flat_width(f, base.Node_Id(d.a))
		rw := get_flat_width(f, base.Node_Id(d.b))
		return add_width(add_width(lw, 3), rw)
	}
	if kind == .Pat_Record_Field {
		sym := base.Str_Id(d.a)
		sub := base.Node_Id(d.b)
		name_len := u32(len(get_sym_text(f, sym)))
		if sub != base.INVALID_NODE && ast.ast_get_kind(f.ast_mod, sub) == .Pat_Ident &&
		   base.Str_Id(ast.ast_get_data(f.ast_mod, sub).a) == sym && is_valid_shorthand_sym(sym) {
			return name_len
		}
		return add_width(name_len + 2, get_flat_width(f, sub))
	}
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	if kind == .Pat_Ctor {
		if len(items) == 0 {
			return 0
		}
		w := get_flat_width(f, base.Node_Id(items[0]))
		if ast.CALL_FLAG_RECORD_CALL in ast.ast_get_flags(f.ast_mod, id) && len(items) == 2 {
			return add_width(w, add_width(1, get_flat_width(f, base.Node_Id(items[1]))))
		}
		if len(items) > 1 {
			w = add_width(w, add_width(2, sum_comma_widths(f, items[1:], 2)))
		}
		return w
	}
	if kind == .Pat_Record {
		if len(items) == 0 {
			return 2
		}
		return add_width(4, sum_comma_widths(f, items, 2))
	}
	if kind == .Pat_Tuple {
		if len(items) == 1 {
			return add_width(3, get_flat_width(f, base.Node_Id(items[0])))
		}
		return add_width(2, sum_comma_widths(f, items, 2))
	}
	if kind == .Pat_List {
		return add_width(2, sum_comma_widths(f, items, 2))
	}
	return FLAT_MULTILINE
}

format_type :: proc(f: ^Formatter, id: base.Node_Id) {
	if id == base.INVALID_NODE || !enter_depth(f) {
		return
	}
	defer leave_depth(f)
	kind := ast.ast_get_kind(f.ast_mod, id)
	d := ast.ast_get_data(f.ast_mod, id)
	switch kind {
	case .Ty_Var:
		emit_sym(f, base.Str_Id(d.a))
	case .Ty_Unit:
		emit_str(f, "()")
	case .Ty_Named:
		format_ty_named(f, id)
	case .Ty_Fn:
		format_ty_fn(f, id)
	case .Ty_Tuple:
		format_ty_tuple(f, id)
	case .Ty_Record:
		format_ty_record(f, id)
	case .Ty_Record_Field:
		emit_sym(f, base.Str_Id(d.a))
		emit_str(f, ": ")
		format_type(f, base.Node_Id(d.b))
	case .Field_Decl:
		format_field_decl(f, id)
	case .Ty_Effect_Row:
		format_ty_effect_row(f, id)
	case .Ty_Effect_Entry:
		format_type(f, base.Node_Id(d.a))
		if .Is_Linear_One in ast.ast_get_flags(f.ast_mod, id) {
			emit_str(f, "¹")
		}
	case .Ty_Fail_Set:
		format_ty_fail_set(f, id)
	case .Ty_Error_Union:
		format_ty_error_union(f, id)
	case .Ty_Constraint:
		emit_sym(f, base.Str_Id(d.a))
		emit_str(f, ": ")
		format_type(f, base.Node_Id(d.b))
	case .Ident_Upper:
		emit_sym(f, base.Str_Id(d.a))
	case .Path_Expr:
		format_path_expr(f, id)
	case .Invalid, .Error, .Module, .Import_Decl, .Attr, .Macro_Invoke, .Fn_Decl, .Type_Decl,
		.Effect_Decl, .Handler_Decl, .Binding_Decl, .Ctor_Decl, .Fn_Sig, .Type_Alias,
		.Type_Distinct, .Type_Ability, .Type_Record, .Type_Struct, .Type_Variant, .Type_Opaque,
		.Lit_Int, .Lit_Float,
		.Lit_Bool, .Lit_String, .Lit_Unit, .String_Interp, .Format_Part, .Ident_Lower, .Wildcard,
		.Field_Accessor, .Unary_Op, .Binary_Op, .Assign, .Bind_Pattern, .Field_Access,
		.Index_Access, .Call, .Named_Arg, .Record_Lit, .Record_Field, .Record_Spread, .Tuple_Lit,
		.List_Lit, .Map_Lit, .Map_Entry, .Range_Expr, .Block, .If_Expr, .Match_Expr, .Match_Arm,
		.For_Expr, .While_Expr, .Loop_Expr, .Break_Stmt, .Continue_Stmt, .Return_Stmt,
		.Defer_Stmt, .Use_Bind, .Use_Expr, .Use_Handle, .Lambda, .Do_Block, .Handle_Expr,
		.Handler_Clause, .Value_Clause, .Typed_Expr, .Paren_Expr, .Pat_Wildcard, .Pat_Ident,
		.Pat_Lit_Int, .Pat_Lit_Float, .Pat_Lit_Bool, .Pat_Lit_String, .Pat_Unit, .Pat_Ctor,
		.Pat_Record, .Pat_Record_Field, .Pat_Tuple, .Pat_List, .Pat_List_Rest, .Pat_Or, .Param,
		.Type_Param:
		f.failed = true
	}
}

@(private = "file")
format_ty_named :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	if len(items) == 0 {
		return
	}
	format_expr(f, base.Node_Id(items[0]))
	if len(items) == 1 {
		return
	}
	emit_byte(f, '<')
	for raw_arg, i in items[1:] {
		if i > 0 {
			emit_str(f, ", ")
		}
		format_type(f, base.Node_Id(raw_arg))
	}
	emit_byte(f, '>')
}

@(private = "file")
format_ty_fn :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	if len(items) < 2 {
		return
	}
	ret_ty := base.Node_Id(items[0])
	eff_row := base.Node_Id(items[1])
	params := items[2:]
	emit_byte(f, '(')
	for raw_p, i in params {
		if i > 0 {
			emit_str(f, ", ")
		}
		format_type(f, base.Node_Id(raw_p))
	}
	emit_str(f, ") -> ")
	format_type(f, ret_ty)
	if eff_row != base.INVALID_NODE {
		emit_str(f, " ! ")
		format_type(f, eff_row)
	}
}

@(private = "file")
format_ty_tuple :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	emit_byte(f, '(')
	for raw_el, i in items {
		if i > 0 {
			emit_str(f, ", ")
		}
		format_type(f, base.Node_Id(raw_el))
	}
	emit_byte(f, ')')
}

@(private = "file")
format_ty_record :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	if len(items) == 0 {
		emit_str(f, "{}")
		return
	}
	tail := base.Node_Id(items[0])
	fields := items[1:]
	if len(fields) == 0 && tail == base.INVALID_NODE {
		emit_str(f, "{}")
		return
	}
	emit_str(f, "{ ")
	for raw_fl, i in fields {
		if i > 0 {
			emit_str(f, ", ")
		}
		format_type(f, base.Node_Id(raw_fl))
	}
	if tail != base.INVALID_NODE {
		if len(fields) > 0 {
			emit_str(f, " | ")
		} else {
			emit_str(f, "| ")
		}
		format_type(f, tail)
	}
	emit_str(f, " }")
}

@(private = "file")
format_ty_effect_row :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	if len(items) == 0 {
		emit_str(f, "{}")
		return
	}
	tail := base.Node_Id(items[0])
	entries := items[1:]
	if len(entries) == 0 {
		if tail != base.INVALID_NODE {
			format_type(f, tail)
		} else {
			emit_str(f, "{}")
		}
		return
	}
	emit_byte(f, '{')
	for raw_e, i in entries {
		if i > 0 {
			emit_str(f, ", ")
		}
		format_type(f, base.Node_Id(raw_e))
	}
	if tail != base.INVALID_NODE {
		emit_str(f, " | ")
		format_type(f, tail)
	}
	emit_byte(f, '}')
}

@(private = "file")
format_ty_fail_set :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	if len(items) == 0 {
		return
	}
	format_type(f, base.Node_Id(items[0]))
	emit_byte(f, '[')
	for raw_c, i in items[1:] {
		if i > 0 {
			emit_str(f, " | ")
		}
		format_expr(f, base.Node_Id(raw_c))
	}
	emit_byte(f, ']')
}

@(private = "file")
format_ty_error_union :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	for raw_m, i in items {
		if i > 0 {
			emit_str(f, " | ")
		}
		format_type(f, base.Node_Id(raw_m))
	}
}

format_pattern :: proc(f: ^Formatter, id: base.Node_Id) {
	if id == base.INVALID_NODE || !enter_depth(f) {
		return
	}
	defer leave_depth(f)
	kind := ast.ast_get_kind(f.ast_mod, id)
	d := ast.ast_get_data(f.ast_mod, id)
	switch kind {
	case .Pat_Wildcard:
		emit_byte(f, '_')
	case .Pat_Ident:
		emit_sym(f, base.Str_Id(d.a))
	case .Pat_Lit_Int:
		format_lit_int(f, id)
	case .Pat_Lit_Float:
		format_lit_float(f, id)
	case .Pat_Lit_Bool:
		emit_str(f, "true" if d.a != 0 else "false")
	case .Pat_Lit_String:
		format_lit_string(f, id)
	case .Pat_Unit:
		emit_str(f, "()")
	case .Pat_Ctor:
		format_pat_ctor(f, id)
	case .Pat_Record:
		format_pat_record(f, id)
	case .Pat_Record_Field:
		format_pat_record_field(f, id, false)
	case .Pat_Tuple:
		format_pat_tuple(f, id)
	case .Pat_List:
		format_pat_list(f, id)
	case .Pat_List_Rest:
		emit_str(f, "...")
		if base.Node_Id(d.a) != base.INVALID_NODE {
			format_pattern(f, base.Node_Id(d.a))
		}
	case .Pat_Or:
		format_pat_or(f, id)
	case .Typed_Expr:
		format_pattern(f, base.Node_Id(d.a))
		emit_str(f, ": ")
		format_type(f, base.Node_Id(d.b))
	case .Invalid, .Error, .Module, .Import_Decl, .Attr, .Macro_Invoke, .Fn_Decl, .Type_Decl,
		.Effect_Decl, .Handler_Decl, .Binding_Decl, .Field_Decl, .Ctor_Decl, .Fn_Sig, .Type_Alias,
		.Type_Distinct, .Type_Ability, .Type_Record, .Type_Struct, .Type_Variant, .Type_Opaque,
		.Lit_Int, .Lit_Float,
		.Lit_Bool, .Lit_String, .Lit_Unit, .String_Interp, .Format_Part, .Ident_Lower,
		.Ident_Upper, .Wildcard, .Field_Accessor, .Unary_Op, .Binary_Op, .Assign, .Bind_Pattern,
		.Field_Access, .Index_Access, .Call, .Named_Arg, .Record_Lit, .Record_Field,
		.Record_Spread, .Tuple_Lit, .List_Lit, .Map_Lit, .Map_Entry, .Range_Expr, .Block,
		.If_Expr, .Match_Expr, .Match_Arm, .For_Expr, .While_Expr, .Loop_Expr, .Break_Stmt,
		.Continue_Stmt, .Return_Stmt, .Defer_Stmt, .Use_Bind, .Use_Expr, .Use_Handle, .Lambda,
		.Do_Block, .Handle_Expr, .Handler_Clause, .Value_Clause, .Path_Expr, .Paren_Expr,
		.Ty_Named, .Ty_Var, .Ty_Fn, .Ty_Tuple, .Ty_Unit, .Ty_Record, .Ty_Record_Field,
		.Ty_Effect_Row, .Ty_Effect_Entry, .Ty_Fail_Set, .Ty_Error_Union, .Ty_Constraint, .Param,
		.Type_Param:
		f.failed = true
	}
}

@(private = "file")
format_pat_ctor :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	if len(items) == 0 {
		return
	}
	format_expr(f, base.Node_Id(items[0]))
	if len(items) == 1 {
		return
	}
	if ast.CALL_FLAG_RECORD_CALL in ast.ast_get_flags(f.ast_mod, id) && len(items) == 2 {
		emit_byte(f, ' ')
		format_pattern(f, base.Node_Id(items[1]))
		return
	}
	emit_byte(f, '(')
	for raw_arg, i in items[1:] {
		if i > 0 {
			emit_str(f, ", ")
		}
		arg := base.Node_Id(raw_arg)
		if ast.ast_get_kind(f.ast_mod, arg) == .Pat_Record_Field {
			format_pat_record_field(f, arg, true)
		} else {
			format_pattern(f, arg)
		}
	}
	emit_byte(f, ')')
}

@(private = "file")
format_pat_record :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	if len(items) == 0 {
		emit_str(f, "{}")
		return
	}
	emit_str(f, "{ ")
	for raw_fl, i in items {
		if i > 0 {
			emit_str(f, ", ")
		}
		format_pat_record_field(f, base.Node_Id(raw_fl), false)
	}
	emit_str(f, " }")
}

@(private = "file")
format_pat_record_field :: proc(f: ^Formatter, id: base.Node_Id, force_explicit: bool) {
	d := ast.ast_get_data(f.ast_mod, id)
	sym := base.Str_Id(d.a)
	sub := base.Node_Id(d.b)
	emit_sym(f, sym)
	if !force_explicit && sub != base.INVALID_NODE &&
	   ast.ast_get_kind(f.ast_mod, sub) == .Pat_Ident &&
	   base.Str_Id(ast.ast_get_data(f.ast_mod, sub).a) == sym && is_valid_shorthand_sym(sym) {
		return
	}
	emit_str(f, ": ")
	format_pattern(f, sub)
}

@(private = "file")
format_pat_tuple :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	emit_byte(f, '(')
	for raw_el, i in items {
		if i > 0 {
			emit_str(f, ", ")
		}
		format_pattern(f, base.Node_Id(raw_el))
	}
	if len(items) == 1 {
		emit_byte(f, ',')
	}
	emit_byte(f, ')')
}

@(private = "file")
format_pat_list :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	emit_byte(f, '[')
	for raw_el, i in items {
		if i > 0 {
			emit_str(f, ", ")
		}
		format_pattern(f, base.Node_Id(raw_el))
	}
	emit_byte(f, ']')
}

@(private = "file")
format_pat_or :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	lhs := base.Node_Id(d.a)
	rhs := base.Node_Id(d.b)
	format_pattern(f, lhs)
	emit_str(f, " | ")
	if rhs != base.INVALID_NODE && ast.ast_get_kind(f.ast_mod, rhs) == .Pat_Or {
		emit_byte(f, '(')
		format_pattern(f, rhs)
		emit_byte(f, ')')
		return
	}
	format_pattern(f, rhs)
}
