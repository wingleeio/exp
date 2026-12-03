package exp_fmt

import "exp:ast"
import "exp:base"

is_raw_multiline_lit :: proc(f: ^Formatter, id: base.Node_Id) -> bool {
	sp := ast.ast_get_span(f.ast_mod, id)
	if sp.end_bytes - sp.start_bytes < 6 {
		return false
	}
	raw := f.source[sp.start_bytes:sp.end_bytes]
	if raw[0] != '\'' || raw[1] != '\'' || raw[2] != '\'' {
		return false
	}
	return has_newline_between(f.source, sp.start_bytes, sp.end_bytes)
}

compute_lit_flat_width :: proc(f: ^Formatter, id: base.Node_Id, kind: ast.Ast_Kind) -> u32 {
	sp := ast.ast_get_span(f.ast_mod, id)
	if kind == .Lit_String || kind == .Pat_Lit_String {
		if is_raw_multiline_lit(f, id) {
			return FLAT_MULTILINE
		}
		if has_newline_between(f.source, sp.start_bytes, sp.end_bytes) {
			return FLAT_MULTILINE
		}
		return sp.end_bytes - sp.start_bytes
	}
	flags := ast.ast_get_flags(f.ast_mod, id)
	if .Is_Negative_Lit in flags {
		raw := f.source[sp.start_bytes:sp.end_bytes]
		pos := 1
		for pos < len(raw) && (raw[pos] == ' ' || raw[pos] == '\t') {
			pos += 1
		}
		return u32(1 + len(raw) - pos)
	}
	return sp.end_bytes - sp.start_bytes
}

find_fmt_spec_colon :: proc(source: string, expr_end: u32, part_end: u32) -> (u32, bool) {
	pos := expr_end
	limit := min(part_end, u32(len(source)))
	for pos < limit {
		ch := source[pos]
		if ch == ':' {
			return pos, true
		}
		if ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n' {
			pos += 1
			continue
		}
		if ch == '-' && pos + 1 < limit && source[pos + 1] == '-' {
			for pos < limit && source[pos] != '\n' {
				pos += 1
			}
			continue
		}
		break
	}
	return 0, false
}

compute_expr_flat_width :: proc(f: ^Formatter, id: base.Node_Id, kind: ast.Ast_Kind) -> u32 {
	d := ast.ast_get_data(f.ast_mod, id)
	switch kind {
	case .Lit_Int, .Lit_Float, .Lit_String:
		return compute_lit_flat_width(f, id, kind)
	case .Lit_Bool:
		return 4 if d.a != 0 else 5
	case .Lit_Unit:
		return 2
	case .Wildcard:
		return 1
	case .Ident_Lower, .Ident_Upper:
		return u32(len(get_sym_text(f, base.Str_Id(d.a))))
	case .Field_Accessor:
		return 1 + u32(len(get_sym_text(f, base.Str_Id(d.a))))
	case .Unary_Op:
		return compute_unary_width(f, id)
	case .Binary_Op:
		pair := ast.ast_get_extra_slice(f.ast_mod, d.b, d.b + 2)
		op_len := u32(len(ast.op_kind_symbol(ast.Op_Kind(d.a))))
		w := add_width(get_flat_width(f, base.Node_Id(pair[0])), op_len + 2)
		return add_width(w, get_flat_width(f, base.Node_Id(pair[1])))
	case .Range_Expr:
		op_len := u32(3) if .Is_Inclusive in ast.ast_get_flags(f.ast_mod, id) else u32(2)
		w := add_width(get_flat_width(f, base.Node_Id(d.a)), op_len)
		return add_width(w, get_flat_width(f, base.Node_Id(d.b)))
	case .Field_Access:
		name_len := u32(len(get_sym_text(f, base.Str_Id(d.b))))
		return add_width(get_flat_width(f, base.Node_Id(d.a)), 1 + name_len)
	case .Index_Access:
		w := add_width(get_flat_width(f, base.Node_Id(d.a)), 2)
		return add_width(w, get_flat_width(f, base.Node_Id(d.b)))
	case .Paren_Expr:
		return add_width(2, get_flat_width(f, base.Node_Id(d.a)))
	case .Typed_Expr:
		w := add_width(get_flat_width(f, base.Node_Id(d.a)), 2)
		return add_width(w, get_flat_width(f, base.Node_Id(d.b)))
	case .Named_Arg:
		name_len := u32(len(get_sym_text(f, base.Str_Id(d.a))))
		return add_width(name_len + 2, get_flat_width(f, base.Node_Id(d.b)))
	case .Record_Spread:
		return add_width(3, get_flat_width(f, base.Node_Id(d.a)))
	case .Record_Field:
		return compute_record_field_width(f, id)
	case .Map_Entry:
		w := add_width(get_flat_width(f, base.Node_Id(d.a)), 2)
		return add_width(w, get_flat_width(f, base.Node_Id(d.b)))
	case .Format_Part, .String_Interp, .Call, .Record_Lit, .Tuple_Lit, .List_Lit, .Map_Lit,
		.Lambda, .Path_Expr:
		return compute_compound_expr_width(f, id, kind)
	case .Invalid, .Error, .Module, .Import_Decl, .Attr, .Macro_Invoke, .Fn_Decl, .Type_Decl,
		.Effect_Decl, .Handler_Decl, .Binding_Decl, .Field_Decl, .Ctor_Decl, .Fn_Sig, .Type_Alias,
		.Type_Distinct, .Type_Ability, .Type_Record, .Type_Struct, .Type_Variant, .Type_Opaque,
		.Assign, .Bind_Pattern,
		.Block, .If_Expr, .Match_Expr, .Match_Arm, .For_Expr, .While_Expr, .Loop_Expr,
		.Break_Stmt, .Continue_Stmt, .Return_Stmt, .Defer_Stmt, .Use_Bind, .Use_Expr,
		.Use_Handle, .Do_Block, .Handle_Expr, .Handler_Clause, .Value_Clause, .Pat_Wildcard,
		.Pat_Ident, .Pat_Lit_Int, .Pat_Lit_Float, .Pat_Lit_Bool, .Pat_Lit_String, .Pat_Unit,
		.Pat_Ctor, .Pat_Record, .Pat_Record_Field, .Pat_Tuple, .Pat_List, .Pat_List_Rest,
		.Pat_Or, .Ty_Named, .Ty_Var, .Ty_Fn, .Ty_Tuple, .Ty_Unit, .Ty_Record, .Ty_Record_Field,
		.Ty_Effect_Row, .Ty_Effect_Entry, .Ty_Fail_Set, .Ty_Error_Union, .Ty_Constraint, .Param,
		.Type_Param:
		return FLAT_MULTILINE
	}
	unreachable()
}

@(private = "file")
compute_unary_width :: proc(f: ^Formatter, id: base.Node_Id) -> u32 {
	d := ast.ast_get_data(f.ast_mod, id)
	op := ast.Op_Kind(d.b)
	operand := base.Node_Id(d.a)
	prefix_len: u32 = 1
	if op == .Not {
		prefix_len = 4
	} else if op == .Neg && needs_neg_space(f, operand) {
		prefix_len = 2
	}
	return add_width(prefix_len, get_flat_width(f, operand))
}

@(private = "file")
compute_record_field_width :: proc(f: ^Formatter, id: base.Node_Id) -> u32 {
	d := ast.ast_get_data(f.ast_mod, id)
	sym := base.Str_Id(d.a)
	val := base.Node_Id(d.b)
	name_len := u32(len(get_sym_text(f, sym)))
	if is_record_field_shorthand(f, sym, val) {
		return name_len
	}
	return add_width(name_len + 2, get_flat_width(f, val))
}

@(private = "file")
compute_compound_expr_width :: proc(f: ^Formatter, id: base.Node_Id, kind: ast.Ast_Kind) -> u32 {
	d := ast.ast_get_data(f.ast_mod, id)
	if kind == .Format_Part {
		expr := base.Node_Id(d.b)
		w := add_width(2, get_flat_width(f, expr))
		if d.a != ast.EXTRA_NONE {
			expr_end := ast.ast_get_span(f.ast_mod, expr).end_bytes
			part_end := ast.ast_get_span(f.ast_mod, id).end_bytes
			if colon, ok := find_fmt_spec_colon(f.source, expr_end, part_end); ok {
				w = add_width(w, part_end - colon)
			}
		}
		return w
	}
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	if kind == .Path_Expr {
		w: u32 = 0
		for raw_s, i in items {
			if i > 0 {
				w = add_width(w, 1)
			}
			w = add_width(w, u32(len(get_sym_text(f, base.Str_Id(raw_s)))))
		}
		return w
	}
	if kind == .String_Interp {
		return compute_interp_width(f, items)
	}
	if kind == .Call {
		return compute_call_width(f, id, items)
	}
	if kind == .Lambda {
		return compute_lambda_width(f, items)
	}
	if kind == .Record_Lit {
		if len(items) == 0 {
			return 2
		}
		return add_width(4, sum_expr_items_width(f, items))
	}
	if kind == .List_Lit {
		return add_width(2, sum_expr_items_width(f, items))
	}
	if kind == .Map_Lit {
		if len(items) == 0 {
			return 3
		}
		return add_width(2, sum_expr_items_width(f, items))
	}
	if kind == .Tuple_Lit {
		if len(items) == 1 {
			return add_width(3, get_flat_width(f, base.Node_Id(items[0])))
		}
		return add_width(2, sum_expr_items_width(f, items))
	}
	return FLAT_MULTILINE
}

@(private = "file")
sum_expr_items_width :: proc(f: ^Formatter, items: []u32) -> u32 {
	w: u32 = 0
	for raw, i in items {
		if i > 0 {
			w = add_width(w, 2)
		}
		w = add_width(w, get_flat_width(f, base.Node_Id(raw)))
	}
	return w
}

@(private = "file")
compute_interp_width :: proc(f: ^Formatter, items: []u32) -> u32 {
	w: u32 = 2
	for raw_item, i in items {
		node := base.Node_Id(raw_item)
		if i % 2 == 0 {
			sp := ast.ast_get_span(f.ast_mod, node)
			if sp.end_bytes < sp.start_bytes + 2 {
				return FLAT_MULTILINE
			}
			if has_newline_between(f.source, sp.start_bytes + 1, sp.end_bytes - 1) {
				return FLAT_MULTILINE
			}
			w = add_width(w, sp.end_bytes - sp.start_bytes - 2)
		} else {
			w = add_width(w, get_flat_width(f, node))
		}
	}
	return w
}

@(private = "file")
compute_record_field_explicit_width :: proc(f: ^Formatter, id: base.Node_Id) -> u32 {
	d := ast.ast_get_data(f.ast_mod, id)
	name_len := u32(len(get_sym_text(f, base.Str_Id(d.a))))
	return add_width(name_len + 2, get_flat_width(f, base.Node_Id(d.b)))
}

@(private = "file")
compute_record_call_item_width :: proc(f: ^Formatter, id: base.Node_Id) -> u32 {
	if id != base.INVALID_NODE && ast.ast_get_kind(f.ast_mod, id) == .Record_Field {
		return compute_record_field_explicit_width(f, id)
	}
	return get_flat_width(f, id)
}

@(private = "file")
compute_record_lit_call_width :: proc(f: ^Formatter, rec_id: base.Node_Id) -> u32 {
	if rec_id == base.INVALID_NODE || ast.ast_get_kind(f.ast_mod, rec_id) != .Record_Lit {
		return get_flat_width(f, rec_id)
	}
	sp := ast.ast_get_span(f.ast_mod, rec_id)
	if has_comment_in_range(f, sp.start_bytes, sp.end_bytes) {
		return FLAT_MULTILINE
	}
	d := ast.ast_get_data(f.ast_mod, rec_id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	if len(items) == 0 {
		return 2
	}
	w: u32 = 4
	for raw, i in items {
		if i > 0 {
			w = add_width(w, 2)
		}
		w = add_width(w, compute_record_call_item_width(f, base.Node_Id(raw)))
	}
	return w
}

@(private = "file")
extract_mixed_brace_parts :: proc(
	mod: ^ast.Ast_Module,
	rec_id: base.Node_Id,
	do_id: base.Node_Id,
) -> ([]u32, []u32, bool) {
	if rec_id == base.INVALID_NODE || ast.ast_get_kind(mod, rec_id) != .Record_Lit {
		return nil, nil, false
	}
	if do_id == base.INVALID_NODE || ast.ast_get_kind(mod, do_id) != .Do_Block {
		return nil, nil, false
	}
	rd := ast.ast_get_data(mod, rec_id)
	named_items := ast.ast_get_extra_slice(mod, rd.a, rd.b)
	dd := ast.ast_get_data(mod, do_id)
	do_items := ast.ast_get_extra_slice(mod, dd.a, dd.b)
	if len(do_items) != 1 {
		return nil, nil, false
	}
	blk := base.Node_Id(do_items[0])
	if blk == base.INVALID_NODE || ast.ast_get_kind(mod, blk) != .Block {
		return nil, nil, false
	}
	bd := ast.ast_get_data(mod, blk)
	body_stmts := ast.ast_get_extra_slice(mod, bd.a, bd.b)
	return named_items, body_stmts, len(body_stmts) > 0
}

@(private = "file")
is_inline_brace_body_entry :: proc(mod: ^ast.Ast_Module, id: base.Node_Id) -> bool {
	if is_simple_rvalue_expr(mod, id) {
		return true
	}
	return id != base.INVALID_NODE && ast.ast_get_kind(mod, id) == .If_Expr
}

@(private = "file")
compute_mixed_brace_tail_width :: proc(
	f: ^Formatter,
	rec_id: base.Node_Id,
	do_id: base.Node_Id,
) -> u32 {
	named_items, body_stmts, ok := extract_mixed_brace_parts(f.ast_mod, rec_id, do_id)
	if !ok {
		return FLAT_MULTILINE
	}
	for raw_s in body_stmts {
		if !is_inline_brace_body_entry(f.ast_mod, base.Node_Id(raw_s)) {
			return FLAT_MULTILINE
		}
	}
	w: u32 = 5
	entry_idx := 0
	for raw_n in named_items {
		if entry_idx > 0 {
			w = add_width(w, 2)
		}
		w = add_width(w, compute_record_call_item_width(f, base.Node_Id(raw_n)))
		entry_idx += 1
	}
	for raw_s in body_stmts {
		if entry_idx > 0 {
			w = add_width(w, 2)
		}
		w = add_width(w, get_flat_width(f, base.Node_Id(raw_s)))
		entry_idx += 1
	}
	return w
}

@(private = "file")
compute_call_width :: proc(f: ^Formatter, id: base.Node_Id, items: []u32) -> u32 {
	if len(items) == 0 {
		return 0
	}
	flags := ast.ast_get_flags(f.ast_mod, id)
	w := get_flat_width(f, base.Node_Id(items[0]))
	if ast.CALL_FLAG_RECORD_CALL in flags && .Is_Trailing_Do in flags && len(items) == 3 {
		tail_w := compute_mixed_brace_tail_width(
			f, base.Node_Id(items[1]), base.Node_Id(items[2]),
		)
		return add_width(w, tail_w)
	}
	if ast.CALL_FLAG_RECORD_CALL in flags && len(items) == 2 {
		return add_width(w, add_width(1, compute_record_lit_call_width(f, base.Node_Id(items[1]))))
	}
	if .Is_Trailing_Do in flags && len(items) >= 2 {
		paren_args := items[1 : len(items) - 1]
		do_node := base.Node_Id(items[len(items) - 1])
		if len(paren_args) > 0 {
			w = add_width(w, add_width(2, sum_expr_items_width(f, paren_args)))
		}
		return add_width(w, add_width(1, get_flat_width(f, do_node)))
	}
	return add_width(w, add_width(2, sum_expr_items_width(f, items[1:])))
}

@(private = "file")
compute_lambda_width :: proc(f: ^Formatter, items: []u32) -> u32 {
	if len(items) == 0 {
		return FLAT_MULTILINE
	}
	body := base.Node_Id(items[0])
	if body != base.INVALID_NODE && ast.ast_get_kind(f.ast_mod, body) == .Block {
		return FLAT_MULTILINE
	}
	params := items[1:]
	w: u32 = 0
	if len(params) == 0 {
		w = 3
	} else if len(params) == 1 &&
	          base.Node_Id(ast.ast_get_data(f.ast_mod, base.Node_Id(params[0])).b) ==
	          base.INVALID_NODE {
		w = add_width(get_flat_width(f, base.Node_Id(params[0])), 4)
	} else {
		w = add_width(add_width(2, sum_expr_items_width(f, params)), 4)
	}
	return add_width(w, get_flat_width(f, body))
}

needs_neg_space :: proc(f: ^Formatter, operand: base.Node_Id) -> bool {
	if operand == base.INVALID_NODE {
		return false
	}
	okind := ast.ast_get_kind(f.ast_mod, operand)
	if okind == .Unary_Op {
		return ast.Op_Kind(ast.ast_get_data(f.ast_mod, operand).b) == .Neg
	}
	if okind == .Lit_Int || okind == .Lit_Float {
		return .Is_Negative_Lit in ast.ast_get_flags(f.ast_mod, operand)
	}
	return false
}

is_record_field_shorthand :: proc(f: ^Formatter, sym: base.Str_Id, val: base.Node_Id) -> bool {
	if val == base.INVALID_NODE || !is_valid_shorthand_sym(sym) {
		return false
	}
	if ast.ast_get_kind(f.ast_mod, val) != .Ident_Lower {
		return false
	}
	return base.Str_Id(ast.ast_get_data(f.ast_mod, val).a) == sym
}

format_lit_int :: proc(f: ^Formatter, id: base.Node_Id) {
	sp := ast.ast_get_span(f.ast_mod, id)
	raw := f.source[sp.start_bytes:sp.end_bytes]
	if .Is_Negative_Lit in ast.ast_get_flags(f.ast_mod, id) && len(raw) > 0 && raw[0] == '-' {
		pos := 1
		for pos < len(raw) && (raw[pos] == ' ' || raw[pos] == '\t') {
			pos += 1
		}
		emit_byte(f, '-')
		emit_str(f, raw[pos:])
		return
	}
	emit_str(f, raw)
}

format_lit_float :: proc(f: ^Formatter, id: base.Node_Id) {
	sp := ast.ast_get_span(f.ast_mod, id)
	raw := f.source[sp.start_bytes:sp.end_bytes]
	if .Is_Negative_Lit in ast.ast_get_flags(f.ast_mod, id) && len(raw) > 0 && raw[0] == '-' {
		pos := 1
		for pos < len(raw) && (raw[pos] == ' ' || raw[pos] == '\t') {
			pos += 1
		}
		emit_byte(f, '-')
		emit_str(f, raw[pos:])
		return
	}
	emit_str(f, raw)
}

format_lit_string :: proc(f: ^Formatter, id: base.Node_Id) {
	if is_raw_multiline_lit(f, id) {
		format_raw_string_multiline(f, id)
		return
	}
	sp := ast.ast_get_span(f.ast_mod, id)
	emit_str(f, f.source[sp.start_bytes:sp.end_bytes])
}

@(private = "file")
format_raw_string_multiline :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	decoded := ast.ast_get_str(f.ast_mod, base.make_byte_span(d.a, d.b))
	emit_str(f, "'''\n")
	f.indent += 1
	if len(decoded) > 0 {
		pos := 0
		for pos <= len(decoded) {
			line_start := pos
			for pos < len(decoded) && decoded[pos] != '\n' {
				pos += 1
			}
			line := decoded[line_start:pos]
			if len(line) > 0 {
				emit_indent(f)
				emit_str(f, line)
			}
			emit_newline(f)
			if pos >= len(decoded) {
				break
			}
			pos += 1
		}
	}
	emit_indent(f)
	emit_str(f, "'''")
	f.indent -= 1
}

format_path_expr :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	syms := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	for raw_s, i in syms {
		if i > 0 {
			emit_byte(f, '.')
		}
		emit_sym(f, base.Str_Id(raw_s))
	}
}

@(private = "file")
format_expr_compound :: proc(f: ^Formatter, id: base.Node_Id, kind: ast.Ast_Kind) {
	d := ast.ast_get_data(f.ast_mod, id)
	if kind == .Field_Access {
		format_field_access(f, id)
	} else if kind == .Index_Access {
		format_expr(f, base.Node_Id(d.a))
		emit_byte(f, '[')
		format_expr(f, base.Node_Id(d.b))
		emit_byte(f, ']')
	} else if kind == .Call {
		format_call(f, id)
	} else if kind == .Named_Arg {
		emit_sym(f, base.Str_Id(d.a))
		emit_str(f, ": ")
		format_expr(f, base.Node_Id(d.b))
	} else if kind == .Record_Lit {
		format_record_lit(f, id)
	} else if kind == .Record_Field {
		format_record_field(f, id)
	} else if kind == .Record_Spread {
		emit_str(f, "...")
		format_expr(f, base.Node_Id(d.a))
	} else if kind == .Tuple_Lit {
		format_tuple_lit(f, id)
	} else if kind == .List_Lit {
		format_list_lit(f, id)
	} else if kind == .Map_Lit {
		format_map_lit(f, id)
	} else if kind == .Map_Entry {
		format_expr(f, base.Node_Id(d.a))
		emit_str(f, ": ")
		format_expr(f, base.Node_Id(d.b))
	} else if kind == .Lambda {
		format_lambda(f, id)
	} else if kind == .Typed_Expr {
		format_expr(f, base.Node_Id(d.a))
		emit_str(f, ": ")
		format_type(f, base.Node_Id(d.b))
	} else if kind == .Paren_Expr {
		emit_byte(f, '(')
		format_expr(f, base.Node_Id(d.a))
		emit_byte(f, ')')
	}
}

format_expr :: proc(f: ^Formatter, id: base.Node_Id) {
	if id == base.INVALID_NODE || !enter_depth(f) {
		return
	}
	defer leave_depth(f)
	kind := ast.ast_get_kind(f.ast_mod, id)
	d := ast.ast_get_data(f.ast_mod, id)
	switch kind {
	case .Lit_Int:
		format_lit_int(f, id)
	case .Lit_Float:
		format_lit_float(f, id)
	case .Lit_Bool:
		emit_str(f, "true" if d.a != 0 else "false")
	case .Lit_String:
		format_lit_string(f, id)
	case .Lit_Unit:
		emit_str(f, "()")
	case .String_Interp:
		format_string_interp(f, id)
	case .Ident_Lower, .Ident_Upper:
		emit_sym(f, base.Str_Id(d.a))
	case .Wildcard:
		emit_byte(f, '_')
	case .Field_Accessor:
		emit_byte(f, '.')
		emit_sym(f, base.Str_Id(d.a))
	case .Path_Expr:
		format_path_expr(f, id)
	case .Unary_Op:
		format_unary_op(f, id)
	case .Binary_Op:
		format_binary_op(f, id)
	case .Range_Expr:
		format_expr(f, base.Node_Id(d.a))
		emit_str(f, "..=" if .Is_Inclusive in ast.ast_get_flags(f.ast_mod, id) else "..")
		format_expr(f, base.Node_Id(d.b))
	case .Field_Access, .Index_Access, .Call, .Named_Arg, .Record_Lit, .Record_Field,
		.Record_Spread, .Tuple_Lit, .List_Lit, .Map_Lit, .Map_Entry, .Lambda, .Typed_Expr,
		.Paren_Expr:
		format_expr_compound(f, id, kind)
	case .Macro_Invoke:
		format_macro_invoke(f, id)
	case .If_Expr, .Match_Expr, .For_Expr, .While_Expr, .Loop_Expr, .Break_Stmt, .Continue_Stmt,
		.Return_Stmt, .Do_Block, .Handle_Expr:
		format_stmt(f, id)
	case .Invalid, .Error, .Module, .Import_Decl, .Attr, .Fn_Decl, .Type_Decl,
		.Effect_Decl, .Handler_Decl, .Binding_Decl, .Field_Decl, .Ctor_Decl, .Fn_Sig, .Type_Alias,
		.Type_Distinct, .Type_Ability, .Type_Record, .Type_Struct, .Type_Variant, .Type_Opaque,
		.Format_Part, .Assign,
		.Bind_Pattern, .Block, .Match_Arm, .Defer_Stmt, .Use_Bind, .Use_Expr, .Use_Handle,
		.Handler_Clause, .Value_Clause, .Pat_Wildcard, .Pat_Ident, .Pat_Lit_Int, .Pat_Lit_Float,
		.Pat_Lit_Bool, .Pat_Lit_String, .Pat_Unit, .Pat_Ctor, .Pat_Record, .Pat_Record_Field,
		.Pat_Tuple, .Pat_List, .Pat_List_Rest, .Pat_Or, .Ty_Named, .Ty_Var, .Ty_Fn, .Ty_Tuple,
		.Ty_Unit, .Ty_Record, .Ty_Record_Field, .Ty_Effect_Row, .Ty_Effect_Entry, .Ty_Fail_Set,
		.Ty_Error_Union, .Ty_Constraint, .Param, .Type_Param:
		f.failed = true
	}
}

@(private = "file")
format_string_interp :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	emit_byte(f, '"')
	for raw_item, i in items {
		node := base.Node_Id(raw_item)
		if i % 2 == 0 {
			sp := ast.ast_get_span(f.ast_mod, node)
			if sp.end_bytes >= sp.start_bytes + 2 {
				emit_str(f, f.source[sp.start_bytes + 1 : sp.end_bytes - 1])
			}
		} else {
			pd := ast.ast_get_data(f.ast_mod, node)
			expr := base.Node_Id(pd.b)
			emit_byte(f, '{')
			format_expr(f, expr)
			if pd.a != ast.EXTRA_NONE {
				expr_end := ast.ast_get_span(f.ast_mod, expr).end_bytes
				part_end := ast.ast_get_span(f.ast_mod, node).end_bytes
				if colon, ok := find_fmt_spec_colon(f.source, expr_end, part_end); ok {
					emit_str(f, f.source[colon:part_end])
				}
			}
			emit_byte(f, '}')
		}
	}
	emit_byte(f, '"')
}

@(private = "file")
format_unary_op :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	op := ast.Op_Kind(d.b)
	operand := base.Node_Id(d.a)
	if op == .Not {
		emit_str(f, "not ")
		format_expr(f, operand)
		return
	}
	if op == .Bit_Not {
		emit_byte(f, '~')
		format_expr(f, operand)
		return
	}
	emit_byte(f, '-')
	if needs_neg_space(f, operand) {
		emit_byte(f, ' ')
	}
	format_expr(f, operand)
}

@(private = "file")
format_binary_op :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	op := ast.Op_Kind(d.a)
	op_sym := ast.op_kind_symbol(op)
	if fits_on_line(f, id) {
		pair := ast.ast_get_extra_slice(f.ast_mod, d.b, d.b + 2)
		format_expr(f, base.Node_Id(pair[0]))
		emit_byte(f, ' ')
		emit_str(f, op_sym)
		emit_byte(f, ' ')
		format_expr(f, base.Node_Id(pair[1]))
		return
	}
	chain_rhs: [base.MAX_NESTING_DEPTH]base.Node_Id
	chain_len: u32 = 0
	cur := id
	for chain_len < base.MAX_NESTING_DEPTH {
		if ast.ast_get_kind(f.ast_mod, cur) != .Binary_Op {
			break
		}
		cd := ast.ast_get_data(f.ast_mod, cur)
		if ast.Op_Kind(cd.a) != op {
			break
		}
		pair := ast.ast_get_extra_slice(f.ast_mod, cd.b, cd.b + 2)
		chain_rhs[chain_len] = base.Node_Id(pair[1])
		chain_len += 1
		cur = base.Node_Id(pair[0])
	}
	format_expr(f, cur)
	prev_end := ast.ast_get_span(f.ast_mod, cur).end_bytes
	f.indent += 1
	for i := int(chain_len) - 1; i >= 0; i -= 1 {
		rhs := chain_rhs[i]
		emit_byte(f, ' ')
		emit_str(f, op_sym)
		emit_trailing_comment(f, prev_end)
		emit_newline(f)
		_ = emit_comments_before(f, ast.ast_get_span(f.ast_mod, rhs).start_bytes, true, false)
		emit_indent(f)
		format_expr(f, rhs)
		prev_end = ast.ast_get_span(f.ast_mod, rhs).end_bytes
	}
	f.indent -= 1
}

@(private = "file")
count_method_chain_steps :: proc(f: ^Formatter, id: base.Node_Id) -> u32 {
	steps: u32 = 0
	cur := id
	for steps < base.MAX_NESTING_DEPTH {
		k := ast.ast_get_kind(f.ast_mod, cur)
		if k == .Field_Access {
			steps += 1
			cur = base.Node_Id(ast.ast_get_data(f.ast_mod, cur).a)
			continue
		}
		if k == .Call {
			d := ast.ast_get_data(f.ast_mod, cur)
			items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
			if len(items) > 0 && ast.ast_get_kind(f.ast_mod, base.Node_Id(items[0])) == .Field_Access {
				steps += 1
				fa := base.Node_Id(items[0])
				cur = base.Node_Id(ast.ast_get_data(f.ast_mod, fa).a)
				continue
			}
		}
		break
	}
	return steps
}

@(private = "file")
find_dot_offset :: proc(source: string, start_bytes: u32, end_bytes: u32) -> u32 {
	pos := start_bytes
	limit := min(end_bytes, u32(len(source)))
	for pos < limit {
		ch := source[pos]
		if ch == '.' {
			return pos
		}
		if ch == '-' && pos + 1 < limit && source[pos + 1] == '-' {
			for pos < limit && source[pos] != '\n' {
				pos += 1
			}
			continue
		}
		pos += 1
	}
	return limit
}

@(private = "file")
format_method_chain :: proc(f: ^Formatter, id: base.Node_Id) {
	links: [base.MAX_NESTING_DEPTH]base.Node_Id
	link_len: u32 = 0
	cur := id
	for link_len < base.MAX_NESTING_DEPTH {
		k := ast.ast_get_kind(f.ast_mod, cur)
		if k == .Field_Access {
			links[link_len] = cur
			link_len += 1
			cur = base.Node_Id(ast.ast_get_data(f.ast_mod, cur).a)
			continue
		}
		if k == .Call {
			d := ast.ast_get_data(f.ast_mod, cur)
			items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
			if len(items) > 0 && ast.ast_get_kind(f.ast_mod, base.Node_Id(items[0])) == .Field_Access {
				links[link_len] = cur
				link_len += 1
				fa := base.Node_Id(items[0])
				cur = base.Node_Id(ast.ast_get_data(f.ast_mod, fa).a)
				continue
			}
		}
		break
	}
	format_expr(f, cur)
	prev_end := ast.ast_get_span(f.ast_mod, cur).end_bytes
	f.indent += 1
	for i := int(link_len) - 1; i >= 0; i -= 1 {
		link := links[i]
		lk := ast.ast_get_kind(f.ast_mod, link)
		link_end := ast.ast_get_span(f.ast_mod, link).end_bytes
		dot_pos := find_dot_offset(f.source, prev_end, link_end)
		emit_trailing_comment(f, prev_end)
		emit_newline(f)
		_ = emit_comments_before(f, dot_pos, true, false)
		emit_indent(f)
		if lk == .Field_Access {
			ld := ast.ast_get_data(f.ast_mod, link)
			emit_byte(f, '.')
			emit_sym(f, base.Str_Id(ld.b))
		} else {
			ld := ast.ast_get_data(f.ast_mod, link)
			items := ast.ast_get_extra_slice(f.ast_mod, ld.a, ld.b)
			fa := base.Node_Id(items[0])
			fad := ast.ast_get_data(f.ast_mod, fa)
			emit_byte(f, '.')
			emit_sym(f, base.Str_Id(fad.b))
			format_call_tail(f, link, items)
		}
		prev_end = link_end
	}
	f.indent -= 1
}

@(private = "file")
format_field_access :: proc(f: ^Formatter, id: base.Node_Id) {
	if !fits_on_line(f, id) && count_method_chain_steps(f, id) >= 2 {
		format_method_chain(f, id)
		return
	}
	d := ast.ast_get_data(f.ast_mod, id)
	format_expr(f, base.Node_Id(d.a))
	emit_byte(f, '.')
	emit_sym(f, base.Str_Id(d.b))
}

@(private = "file")
ends_with_lambda_block :: proc(f: ^Formatter, id: base.Node_Id) -> bool {
	if id == base.INVALID_NODE {
		return false
	}
	k := ast.ast_get_kind(f.ast_mod, id)
	if k == .Lambda {
		d := ast.ast_get_data(f.ast_mod, id)
		items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
		return len(items) > 0 && base.Node_Id(items[0]) != base.INVALID_NODE &&
			ast.ast_get_kind(f.ast_mod, base.Node_Id(items[0])) == .Block
	}
	if k == .Named_Arg || k == .Record_Field || k == .Map_Entry {
		return ends_with_lambda_block(f, base.Node_Id(ast.ast_get_data(f.ast_mod, id).b))
	}
	return false
}

@(private = "file")
format_delim_items_multiline :: proc(
	f: ^Formatter,
	items: []u32,
	open_ch: byte,
	close_ch: byte,
	close_limit: u32,
	require_single_comma := false,
) {
	emit_byte(f, open_ch)
	emit_newline(f)
	f.indent += 1
	for raw_item, i in items {
		item := base.Node_Id(raw_item)
		sp := ast.ast_get_span(f.ast_mod, item)
		_ = emit_comments_before(f, sp.start_bytes, i > 0, false)
		emit_indent(f)
		format_expr(f, item)
		if ends_with_lambda_block(f, item) {
			if i + 1 < len(items) || (require_single_comma && len(items) == 1) {
				emit_indent(f)
				emit_byte(f, ',')
				emit_newline(f)
			}
			continue
		}
		emit_byte(f, ',')
		emit_trailing_comment(f, sp.end_bytes)
		emit_newline(f)
	}
	_ = emit_comments_before(f, close_limit, len(items) > 0, false)
	f.indent -= 1
	emit_indent(f)
	emit_byte(f, close_ch)
}

@(private = "file")
expr_starts_with_dot :: proc(mod: ^ast.Ast_Module, id: base.Node_Id) -> bool {
	cur := id
	for step := u32(0); step < base.MAX_NESTING_DEPTH && cur != base.INVALID_NODE; step += 1 {
		k := ast.ast_get_kind(mod, cur)
		if k == .Field_Accessor {
			return true
		}
		d := ast.ast_get_data(mod, cur)
		if k == .Field_Access || k == .Index_Access || k == .Range_Expr ||
		   k == .Typed_Expr || k == .Assign {
			cur = base.Node_Id(d.a)
			continue
		}
		if k == .Binary_Op {
			pair := ast.ast_get_extra_slice(mod, d.b, d.b + 2)
			cur = base.Node_Id(pair[0])
			continue
		}
		if k == .Call {
			items := ast.ast_get_extra_slice(mod, d.a, d.b)
			if len(items) > 0 {
				cur = base.Node_Id(items[0])
				continue
			}
		}
		break
	}
	return false
}

@(private = "file")
format_record_call_item :: proc(f: ^Formatter, id: base.Node_Id) {
	if id != base.INVALID_NODE && ast.ast_get_kind(f.ast_mod, id) == .Record_Field {
		d := ast.ast_get_data(f.ast_mod, id)
		emit_sym(f, base.Str_Id(d.a))
		emit_str(f, ": ")
		format_expr(f, base.Node_Id(d.b))
		return
	}
	format_expr(f, id)
}

@(private = "file")
format_record_call_named_lines :: proc(
	f: ^Formatter,
	items: []u32,
	always_comma_after_lambda: bool,
) {
	for raw_item, i in items {
		item := base.Node_Id(raw_item)
		sp := ast.ast_get_span(f.ast_mod, item)
		_ = emit_comments_before(f, sp.start_bytes, i > 0, false)
		emit_indent(f)
		format_record_call_item(f, item)
		if ends_with_lambda_block(f, item) {
			if always_comma_after_lambda || i + 1 < len(items) {
				emit_indent(f)
				emit_byte(f, ',')
				emit_newline(f)
			}
			continue
		}
		emit_byte(f, ',')
		emit_trailing_comment(f, sp.end_bytes)
		emit_newline(f)
	}
}

@(private = "file")
format_record_lit_call :: proc(f: ^Formatter, id: base.Node_Id) {
	if id == base.INVALID_NODE || ast.ast_get_kind(f.ast_mod, id) != .Record_Lit {
		format_expr(f, id)
		return
	}
	d := ast.ast_get_data(f.ast_mod, id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	if len(items) == 0 {
		emit_str(f, "{}")
		return
	}
	rec_w := compute_record_lit_call_width(f, id)
	if rec_w != FLAT_MULTILINE && f.col + rec_w <= MAX_LINE_COLS {
		emit_str(f, "{ ")
		for raw_it, i in items {
			if i > 0 {
				emit_str(f, ", ")
			}
			format_record_call_item(f, base.Node_Id(raw_it))
		}
		emit_str(f, " }")
		return
	}
	csp := ast.ast_get_span(f.ast_mod, id)
	emit_byte(f, '{')
	emit_newline(f)
	f.indent += 1
	format_record_call_named_lines(f, items, false)
	_ = emit_comments_before(f, max(csp.start_bytes, csp.end_bytes - 1), len(items) > 0, false)
	f.indent -= 1
	emit_indent(f)
	emit_byte(f, '}')
}

@(private = "file")
format_mixed_brace_call_tail :: proc(f: ^Formatter, id: base.Node_Id, items: []u32) {
	rec_id := base.Node_Id(items[1])
	do_id := base.Node_Id(items[2])
	named_items, body_stmts, ok := extract_mixed_brace_parts(f.ast_mod, rec_id, do_id)
	if !ok {
		f.failed = true
		return
	}
	callee_end := ast.ast_get_span(f.ast_mod, base.Node_Id(items[0])).end_bytes
	csp := ast.ast_get_span(f.ast_mod, id)
	has_cm := has_comment_in_range(f, callee_end, csp.end_bytes)
	tail_w := compute_mixed_brace_tail_width(f, rec_id, do_id)
	if !has_cm && tail_w != FLAT_MULTILINE && f.col + tail_w <= MAX_LINE_COLS {
		emit_str(f, " { ")
		emitted := 0
		for raw_n in named_items {
			if emitted > 0 {
				emit_str(f, ", ")
			}
			format_record_call_item(f, base.Node_Id(raw_n))
			emitted += 1
		}
		for raw_s in body_stmts {
			if emitted > 0 {
				emit_str(f, ", ")
			}
			format_stmt(f, base.Node_Id(raw_s))
			emitted += 1
		}
		emit_str(f, " }")
		return
	}
	emit_str(f, " {\n")
	f.indent += 1
	format_record_call_named_lines(f, named_items, true)
	had_prev := len(named_items) > 0
	for raw_s, i in body_stmts {
		st := base.Node_Id(raw_s)
		sp := ast.ast_get_span(f.ast_mod, st)
		want_blank := emit_comments_before(f, sp.start_bytes, had_prev, false)
		if want_blank {
			emit_newline(f)
		}
		emit_indent(f)
		format_stmt(f, st)
		if i + 1 < len(body_stmts) &&
		   expr_starts_with_dot(f.ast_mod, base.Node_Id(body_stmts[i + 1])) {
			emit_byte(f, ',')
		}
		emit_trailing_comment(f, sp.end_bytes)
		emit_newline(f)
		had_prev = true
	}
	_ = emit_comments_before(f, max(csp.start_bytes, csp.end_bytes - 1), had_prev, false)
	f.indent -= 1
	emit_indent(f)
	emit_byte(f, '}')
}

@(private = "file")
format_call_tail :: proc(f: ^Formatter, id: base.Node_Id, items: []u32) {
	flags := ast.ast_get_flags(f.ast_mod, id)
	if ast.CALL_FLAG_RECORD_CALL in flags && .Is_Trailing_Do in flags && len(items) == 3 {
		format_mixed_brace_call_tail(f, id, items)
		return
	}
	if ast.CALL_FLAG_RECORD_CALL in flags && len(items) == 2 {
		emit_byte(f, ' ')
		format_record_lit_call(f, base.Node_Id(items[1]))
		return
	}
	if .Is_Trailing_Do in flags && len(items) >= 2 {
		paren_args := items[1 : len(items) - 1]
		do_node := base.Node_Id(items[len(items) - 1])
		if len(paren_args) > 0 {
			do_start := ast.ast_get_span(f.ast_mod, do_node).start_bytes
			callee_end := ast.ast_get_span(f.ast_mod, base.Node_Id(items[0])).end_bytes
			has_cm := has_comment_in_range(f, callee_end, do_start)
			args_w := add_width(2, sum_expr_items_width(f, paren_args))
			if !has_cm && args_w != FLAT_MULTILINE && f.col + args_w <= MAX_LINE_COLS {
				emit_byte(f, '(')
				for raw_a, i in paren_args {
					if i > 0 {
						emit_str(f, ", ")
					}
					format_expr(f, base.Node_Id(raw_a))
				}
				emit_byte(f, ')')
			} else {
				format_delim_items_multiline(f, paren_args, '(', ')', do_start)
			}
		}
		emit_byte(f, ' ')
		format_do_block(f, do_node)
		return
	}
	args := items[1:]
	if len(args) == 0 {
		emit_str(f, "()")
		return
	}
	args_w := add_width(2, sum_expr_items_width(f, args))
	callee_end := ast.ast_get_span(f.ast_mod, base.Node_Id(items[0])).end_bytes
	csp := ast.ast_get_span(f.ast_mod, id)
	has_cm := has_comment_in_range(f, callee_end, csp.end_bytes)
	if !has_cm && args_w != FLAT_MULTILINE && f.col + args_w <= MAX_LINE_COLS {
		emit_byte(f, '(')
		for raw_a, i in args {
			if i > 0 {
				emit_str(f, ", ")
			}
			format_expr(f, base.Node_Id(raw_a))
		}
		emit_byte(f, ')')
		return
	}
	close_limit := max(csp.start_bytes, csp.end_bytes - 1)
	format_delim_items_multiline(f, args, '(', ')', close_limit)
}

@(private = "file")
format_call :: proc(f: ^Formatter, id: base.Node_Id) {
	if !fits_on_line(f, id) && count_method_chain_steps(f, id) >= 2 {
		format_method_chain(f, id)
		return
	}
	d := ast.ast_get_data(f.ast_mod, id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	if len(items) == 0 {
		return
	}
	format_expr(f, base.Node_Id(items[0]))
	format_call_tail(f, id, items)
}

@(private = "file")
format_record_lit :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	if len(items) == 0 {
		emit_str(f, "{}")
		return
	}
	if fits_on_line(f, id) {
		emit_str(f, "{ ")
		for raw_it, i in items {
			if i > 0 {
				emit_str(f, ", ")
			}
			format_expr(f, base.Node_Id(raw_it))
		}
		emit_str(f, " }")
		return
	}
	csp := ast.ast_get_span(f.ast_mod, id)
	format_delim_items_multiline(f, items, '{', '}', max(csp.start_bytes, csp.end_bytes - 1))
}

@(private = "file")
format_record_field :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	sym := base.Str_Id(d.a)
	val := base.Node_Id(d.b)
	emit_sym(f, sym)
	if is_record_field_shorthand(f, sym, val) {
		return
	}
	emit_str(f, ": ")
	format_expr(f, val)
}

@(private = "file")
format_tuple_lit :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	if fits_on_line(f, id) {
		emit_byte(f, '(')
		for raw_el, i in items {
			if i > 0 {
				emit_str(f, ", ")
			}
			format_expr(f, base.Node_Id(raw_el))
		}
		if len(items) == 1 {
			emit_byte(f, ',')
		}
		emit_byte(f, ')')
		return
	}
	csp := ast.ast_get_span(f.ast_mod, id)
	format_delim_items_multiline(f, items, '(', ')', max(csp.start_bytes, csp.end_bytes - 1), true)
}

@(private = "file")
format_list_lit :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	if len(items) == 0 {
		emit_str(f, "[]")
		return
	}
	if fits_on_line(f, id) {
		emit_byte(f, '[')
		for raw_el, i in items {
			if i > 0 {
				emit_str(f, ", ")
			}
			format_expr(f, base.Node_Id(raw_el))
		}
		emit_byte(f, ']')
		return
	}
	csp := ast.ast_get_span(f.ast_mod, id)
	format_delim_items_multiline(f, items, '[', ']', max(csp.start_bytes, csp.end_bytes - 1))
}

@(private = "file")
format_map_lit :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	if len(items) == 0 {
		emit_str(f, "[:]")
		return
	}
	if fits_on_line(f, id) {
		emit_byte(f, '[')
		for raw_el, i in items {
			if i > 0 {
				emit_str(f, ", ")
			}
			format_expr(f, base.Node_Id(raw_el))
		}
		emit_byte(f, ']')
		return
	}
	csp := ast.ast_get_span(f.ast_mod, id)
	format_delim_items_multiline(f, items, '[', ']', max(csp.start_bytes, csp.end_bytes - 1))
}

@(private = "file")
format_lambda :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	if len(items) == 0 {
		return
	}
	body := base.Node_Id(items[0])
	params := items[1:]
	if len(params) == 0 {
		emit_str(f, "=>")
	} else if len(params) == 1 &&
	          base.Node_Id(ast.ast_get_data(f.ast_mod, base.Node_Id(params[0])).b) ==
	          base.INVALID_NODE {
		format_param(f, base.Node_Id(params[0]))
		emit_str(f, " =>")
	} else {
		emit_byte(f, '(')
		for raw_p, i in params {
			if i > 0 {
				emit_str(f, ", ")
			}
			format_param(f, base.Node_Id(raw_p))
		}
		emit_str(f, ") =>")
	}
	if body != base.INVALID_NODE && ast.ast_get_kind(f.ast_mod, body) == .Block {
		emit_newline(f)
		f.indent += 1
		format_block_lines(f, body, ast.ast_get_span(f.ast_mod, id).end_bytes)
		f.indent -= 1
		return
	}
	emit_byte(f, ' ')
	format_expr(f, body)
}
