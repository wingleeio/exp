package exp_fmt

import "exp:ast"
import "exp:base"
import "exp:lexer"

is_simple_rvalue_expr :: proc(mod: ^ast.Ast_Module, id: base.Node_Id) -> bool {
	if id == base.INVALID_NODE {
		return false
	}
	kind := ast.ast_get_kind(mod, id)
	switch kind {
	case .Lit_Int, .Lit_Float, .Lit_Bool, .Lit_String, .Lit_Unit, .String_Interp, .Ident_Lower,
		.Ident_Upper, .Field_Accessor, .Unary_Op, .Binary_Op, .Field_Access, .Index_Access,
		.Call, .Record_Lit, .Tuple_Lit, .List_Lit, .Map_Lit, .Range_Expr, .Lambda, .Path_Expr,
		.Paren_Expr, .Macro_Invoke:
		return true
	case .Invalid, .Error, .Module, .Import_Decl, .Attr, .Fn_Decl, .Type_Decl, .Effect_Decl,
		.Handler_Decl, .Binding_Decl, .Field_Decl, .Ctor_Decl, .Fn_Sig, .Type_Alias,
		.Type_Distinct, .Type_Ability, .Type_Record, .Type_Struct, .Type_Variant, .Type_Opaque,
		.Format_Part, .Wildcard,
		.Assign, .Bind_Pattern, .Named_Arg, .Record_Field, .Record_Spread, .Map_Entry, .Block,
		.If_Expr, .Match_Expr, .Match_Arm, .For_Expr, .While_Expr, .Loop_Expr, .Break_Stmt,
		.Continue_Stmt, .Return_Stmt, .Defer_Stmt, .Use_Bind, .Use_Expr, .Use_Handle, .Do_Block,
		.Handle_Expr, .Handler_Clause, .Value_Clause, .Typed_Expr, .Pat_Wildcard, .Pat_Ident,
		.Pat_Lit_Int, .Pat_Lit_Float, .Pat_Lit_Bool, .Pat_Lit_String, .Pat_Unit, .Pat_Ctor,
		.Pat_Record, .Pat_Record_Field, .Pat_Tuple, .Pat_List, .Pat_List_Rest, .Pat_Or,
		.Ty_Named, .Ty_Var, .Ty_Fn, .Ty_Tuple, .Ty_Unit, .Ty_Record, .Ty_Record_Field,
		.Ty_Effect_Row, .Ty_Effect_Entry, .Ty_Fail_Set, .Ty_Error_Union, .Ty_Constraint, .Param,
		.Type_Param:
		return false
	}
	unreachable()
}

is_inline_branch_stmt :: proc(mod: ^ast.Ast_Module, id: base.Node_Id) -> bool {
	if is_simple_rvalue_expr(mod, id) {
		return true
	}
	if id == base.INVALID_NODE {
		return false
	}
	kind := ast.ast_get_kind(mod, id)
	return kind == .Break_Stmt || kind == .Continue_Stmt || kind == .Return_Stmt ||
		kind == .Assign || kind == .Bind_Pattern
}

get_single_block_stmt :: proc(
	mod: ^ast.Ast_Module,
	block_id: base.Node_Id,
) -> (base.Node_Id, bool) {
	if block_id == base.INVALID_NODE || ast.ast_get_kind(mod, block_id) != .Block {
		return base.INVALID_NODE, false
	}
	d := ast.ast_get_data(mod, block_id)
	stmts := ast.ast_get_extra_slice(mod, d.a, d.b)
	if len(stmts) != 1 {
		return base.INVALID_NODE, false
	}
	return base.Node_Id(stmts[0]), true
}

compute_stmt_flat_width :: proc(f: ^Formatter, id: base.Node_Id, kind: ast.Ast_Kind) -> u32 {
	d := ast.ast_get_data(f.ast_mod, id)
	switch kind {
	case .Break_Stmt:
		return 5
	case .Continue_Stmt:
		return 8
	case .Return_Stmt:
		val := base.Node_Id(d.a)
		if val == base.INVALID_NODE {
			return 6
		}
		return add_width(7, get_flat_width(f, val))
	case .Defer_Stmt:
		body := base.Node_Id(d.a)
		if body != base.INVALID_NODE && ast.ast_get_kind(f.ast_mod, body) == .Block {
			return FLAT_MULTILINE
		}
		return add_width(6, get_flat_width(f, body))
	case .Assign, .Bind_Pattern:
		lw := get_flat_width(f, base.Node_Id(d.a))
		rw := get_flat_width(f, base.Node_Id(d.b))
		return add_width(add_width(lw, 3), rw)
	case .Block:
		if st, ok := get_single_block_stmt(f.ast_mod, id); ok {
			return get_flat_width(f, st)
		}
		return FLAT_MULTILINE
	case .If_Expr:
		return compute_if_flat_width(f, id)
	case .Do_Block:
		return compute_do_flat_width(f, id)
	case .Handle_Expr:
		return compute_handle_flat_width(f, id)
	case .Handler_Clause:
		return compute_handler_clause_width(f, id)
	case .Value_Clause:
		return compute_value_clause_width(f, id)
	case .Use_Expr:
		return add_width(4, get_flat_width(f, base.Node_Id(d.a)))
	case .Use_Bind, .Use_Handle:
		return compute_use_flat_width(f, id, kind)
	case .Match_Expr, .Match_Arm, .For_Expr, .While_Expr, .Loop_Expr:
		return FLAT_MULTILINE
	case .Invalid, .Error, .Module, .Import_Decl, .Attr, .Macro_Invoke, .Fn_Decl, .Type_Decl,
		.Effect_Decl, .Handler_Decl, .Binding_Decl, .Field_Decl, .Ctor_Decl, .Fn_Sig, .Type_Alias,
		.Type_Distinct, .Type_Ability, .Type_Record, .Type_Struct, .Type_Variant, .Type_Opaque,
		.Lit_Int, .Lit_Float,
		.Lit_Bool, .Lit_String, .Lit_Unit, .String_Interp, .Format_Part, .Ident_Lower,
		.Ident_Upper, .Wildcard, .Field_Accessor, .Unary_Op, .Binary_Op, .Field_Access,
		.Index_Access, .Call, .Named_Arg, .Record_Lit, .Record_Field, .Record_Spread, .Tuple_Lit,
		.List_Lit, .Map_Lit, .Map_Entry, .Range_Expr, .Lambda, .Path_Expr, .Typed_Expr,
		.Paren_Expr, .Pat_Wildcard, .Pat_Ident, .Pat_Lit_Int, .Pat_Lit_Float, .Pat_Lit_Bool,
		.Pat_Lit_String, .Pat_Unit, .Pat_Ctor, .Pat_Record, .Pat_Record_Field, .Pat_Tuple,
		.Pat_List, .Pat_List_Rest, .Pat_Or, .Ty_Named, .Ty_Var, .Ty_Fn, .Ty_Tuple, .Ty_Unit,
		.Ty_Record, .Ty_Record_Field, .Ty_Effect_Row, .Ty_Effect_Entry, .Ty_Fail_Set,
		.Ty_Error_Union, .Ty_Constraint, .Param, .Type_Param:
		return FLAT_MULTILINE
	}
	unreachable()
}

@(private = "file")
compute_if_flat_width :: proc(f: ^Formatter, id: base.Node_Id) -> u32 {
	d := ast.ast_get_data(f.ast_mod, id)
	pair := ast.ast_get_extra_slice(f.ast_mod, d.b, d.b + 2)
	cond := base.Node_Id(d.a)
	then_b := base.Node_Id(pair[0])
	else_n := base.Node_Id(pair[1])
	then_st, then_ok := get_single_block_stmt(f.ast_mod, then_b)
	if !then_ok || !is_inline_branch_stmt(f.ast_mod, then_st) {
		return FLAT_MULTILINE
	}
	w := add_width(3, get_flat_width(f, cond))
	w = add_width(w, add_width(6, get_flat_width(f, then_st)))
	if else_n != base.INVALID_NODE {
		if ast.ast_get_kind(f.ast_mod, else_n) != .Block {
			return FLAT_MULTILINE
		}
		else_st, else_ok := get_single_block_stmt(f.ast_mod, else_n)
		if !else_ok || !is_inline_branch_stmt(f.ast_mod, else_st) {
			return FLAT_MULTILINE
		}
		w = add_width(w, add_width(6, get_flat_width(f, else_st)))
	}
	return add_width(w, 4)
}

@(private = "file")
compute_do_flat_width :: proc(f: ^Formatter, id: base.Node_Id) -> u32 {
	d := ast.ast_get_data(f.ast_mod, id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	if len(items) == 0 {
		return FLAT_MULTILINE
	}
	body := base.Node_Id(items[0])
	st, ok := get_single_block_stmt(f.ast_mod, body)
	if !ok || !is_simple_rvalue_expr(f.ast_mod, st) {
		return FLAT_MULTILINE
	}
	w := u32(2)
	params := items[1:]
	if len(params) > 0 {
		w = add_width(w, 3)
		for raw_p, i in params {
			if i > 0 {
				w = add_width(w, 2)
			}
			w = add_width(w, get_flat_width(f, base.Node_Id(raw_p)))
		}
	}
	w = add_width(w, add_width(1, get_flat_width(f, st)))
	return add_width(w, 4)
}

@(private = "file")
compute_handle_flat_width :: proc(f: ^Formatter, id: base.Node_Id) -> u32 {
	d := ast.ast_get_data(f.ast_mod, id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	if len(items) != 2 {
		return FLAT_MULTILINE
	}
	body := base.Node_Id(items[0])
	if body == base.INVALID_NODE || ast.ast_get_kind(f.ast_mod, body) == .Block {
		return FLAT_MULTILINE
	}
	w := add_width(7, get_flat_width(f, body))
	w = add_width(w, 6)
	return add_width(w, get_flat_width(f, base.Node_Id(items[1])))
}

@(private = "file")
compute_handler_clause_width :: proc(f: ^Formatter, id: base.Node_Id) -> u32 {
	flags := ast.ast_get_flags(f.ast_mod, id)
	d := ast.ast_get_data(f.ast_mod, id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	if len(items) < 5 {
		return FLAT_MULTILINE
	}
	eff_sym := base.Str_Id(items[0])
	op_sym := base.Str_Id(items[1])
	res_sym := base.Str_Id(items[2])
	body := base.Node_Id(items[3])
	guard := base.Node_Id(items[4])
	pats := items[5:]
	st, ok := get_single_block_stmt(f.ast_mod, body)
	if !ok || !is_simple_rvalue_expr(f.ast_mod, st) {
		return FLAT_MULTILINE
	}
	w := u32(2)
	if eff_sym == base.INVALID_STR {
		w = add_width(w, 3 + u32(len(get_sym_text(f, op_sym))))
	} else if eff_sym == lexer.SYM_FAIL_EFF && op_sym == lexer.SYM_RAISE {
		w = add_width(w, 4)
	} else {
		w = add_width(w, u32(len(get_sym_text(f, eff_sym))) + 1 + u32(len(get_sym_text(f, op_sym))))
	}
	for raw_p, i in pats {
		if i > 0 {
			w = add_width(w, 2)
		}
		w = add_width(w, get_flat_width(f, base.Node_Id(raw_p)))
	}
	if guard != base.INVALID_NODE {
		w = add_width(w, add_width(4, get_flat_width(f, guard)))
	}
	if .Has_Resume in flags && res_sym != base.INVALID_STR {
		w = add_width(w, 6 + u32(len(get_sym_text(f, res_sym))))
	}
	return add_width(w, add_width(4, get_flat_width(f, st)))
}

@(private = "file")
compute_value_clause_width :: proc(f: ^Formatter, id: base.Node_Id) -> u32 {
	d := ast.ast_get_data(f.ast_mod, id)
	body := base.Node_Id(d.a)
	pat := base.Node_Id(d.b)
	st, ok := get_single_block_stmt(f.ast_mod, body)
	if !ok || !is_simple_rvalue_expr(f.ast_mod, st) {
		return FLAT_MULTILINE
	}
	w := add_width(14, get_flat_width(f, pat))
	return add_width(w, get_flat_width(f, st))
}

@(private = "file")
compute_use_flat_width :: proc(f: ^Formatter, id: base.Node_Id, kind: ast.Ast_Kind) -> u32 {
	d := ast.ast_get_data(f.ast_mod, id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	if kind == .Use_Handle {
		if len(items) == 0 {
			return FLAT_MULTILINE
		}
		has_clause := false
		for raw_h in items {
			hk := ast.ast_get_kind(f.ast_mod, base.Node_Id(raw_h))
			if hk == .Handler_Clause || hk == .Value_Clause {
				has_clause = true
			}
		}
		if has_clause && len(items) > 1 {
			return FLAT_MULTILINE
		}
		w := u32(11)
		for raw_h, i in items {
			if i > 0 {
				w = add_width(w, 2)
			}
			w = add_width(w, get_flat_width(f, base.Node_Id(raw_h)))
		}
		return w
	}
	if len(items) == 0 {
		return 4
	}
	w := u32(4)
	for raw_p, i in items[1:] {
		if i > 0 {
			w = add_width(w, 2)
		}
		w = add_width(w, get_flat_width(f, base.Node_Id(raw_p)))
	}
	return add_width(w, add_width(3, get_flat_width(f, base.Node_Id(items[0]))))
}

format_block_lines :: proc(f: ^Formatter, block_id: base.Node_Id, end_limit_bytes: u32) {
	if block_id == base.INVALID_NODE || !enter_depth(f) {
		return
	}
	defer leave_depth(f)
	d := ast.ast_get_data(f.ast_mod, block_id)
	stmts := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	had_stmt := false
	for raw_st in stmts {
		st := base.Node_Id(raw_st)
		sp := ast.ast_get_span(f.ast_mod, st)
		want_blank := emit_comments_before(f, sp.start_bytes, had_stmt, false)
		if want_blank {
			emit_newline(f)
		}
		emit_indent(f)
		format_stmt(f, st)
		emit_trailing_comment(f, sp.end_bytes)
		emit_newline(f)
		had_stmt = true
	}
	_ = emit_comments_before(f, end_limit_bytes, had_stmt, false)
}

format_stmt :: proc(f: ^Formatter, id: base.Node_Id) {
	if id == base.INVALID_NODE || !enter_depth(f) {
		return
	}
	defer leave_depth(f)
	kind := ast.ast_get_kind(f.ast_mod, id)
	d := ast.ast_get_data(f.ast_mod, id)
	switch kind {
	case .Assign:
		format_expr(f, base.Node_Id(d.a))
		emit_str(f, " = ")
		format_expr(f, base.Node_Id(d.b))
	case .Bind_Pattern:
		format_pattern(f, base.Node_Id(d.a))
		emit_str(f, " = ")
		format_expr(f, base.Node_Id(d.b))
	case .Break_Stmt:
		emit_str(f, "break")
	case .Continue_Stmt:
		emit_str(f, "continue")
	case .Return_Stmt:
		emit_str(f, "return")
		if base.Node_Id(d.a) != base.INVALID_NODE {
			emit_byte(f, ' ')
			format_expr(f, base.Node_Id(d.a))
		}
	case .Defer_Stmt:
		format_defer_stmt(f, id)
	case .Use_Expr, .Use_Bind, .Use_Handle:
		format_use_stmt(f, id, kind)
	case .If_Expr:
		format_if_expr(f, id)
	case .Match_Expr:
		format_match_expr(f, id)
	case .For_Expr:
		format_for_expr(f, id)
	case .While_Expr:
		format_while_expr(f, id)
	case .Loop_Expr:
		format_loop_expr(f, id)
	case .Do_Block:
		format_do_block(f, id)
	case .Handle_Expr:
		format_handle_expr(f, id)
	case .Handler_Clause:
		format_handler_clause(f, id)
	case .Value_Clause:
		format_value_clause(f, id)
	case .Block:
		format_block_lines(f, id, ast.ast_get_span(f.ast_mod, id).end_bytes)
	case .Lit_Int, .Lit_Float, .Lit_Bool, .Lit_String, .Lit_Unit, .String_Interp, .Format_Part,
		.Ident_Lower, .Ident_Upper, .Wildcard, .Field_Accessor, .Unary_Op, .Binary_Op,
		.Field_Access, .Index_Access, .Call, .Named_Arg, .Record_Lit, .Record_Field,
		.Record_Spread, .Tuple_Lit, .List_Lit, .Map_Lit, .Map_Entry, .Range_Expr, .Lambda,
		.Path_Expr, .Typed_Expr, .Paren_Expr, .Macro_Invoke:
		format_expr(f, id)
	case .Invalid, .Error, .Module, .Import_Decl, .Attr, .Fn_Decl, .Type_Decl, .Effect_Decl,
		.Handler_Decl, .Binding_Decl, .Field_Decl, .Ctor_Decl, .Fn_Sig, .Type_Alias,
		.Type_Distinct, .Type_Ability, .Type_Record, .Type_Struct, .Type_Variant, .Type_Opaque,
		.Match_Arm, .Pat_Wildcard,
		.Pat_Ident, .Pat_Lit_Int, .Pat_Lit_Float, .Pat_Lit_Bool, .Pat_Lit_String, .Pat_Unit,
		.Pat_Ctor, .Pat_Record, .Pat_Record_Field, .Pat_Tuple, .Pat_List, .Pat_List_Rest,
		.Pat_Or, .Ty_Named, .Ty_Var, .Ty_Fn, .Ty_Tuple, .Ty_Unit, .Ty_Record, .Ty_Record_Field,
		.Ty_Effect_Row, .Ty_Effect_Entry, .Ty_Fail_Set, .Ty_Error_Union, .Ty_Constraint, .Param,
		.Type_Param:
		f.failed = true
	}
}

@(private = "file")
format_defer_stmt :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	body := base.Node_Id(d.a)
	if body != base.INVALID_NODE && ast.ast_get_kind(f.ast_mod, body) == .Block {
		emit_str(f, "defer do")
		emit_trailing_comment(f, ast.ast_get_span(f.ast_mod, id).start_bytes)
		emit_newline(f)
		f.indent += 1
		format_block_lines(f, body, get_end_kw_offset(f, ast.ast_get_span(f.ast_mod, id)))
		f.indent -= 1
		emit_indent(f)
		emit_str(f, "end")
		return
	}
	emit_str(f, "defer ")
	format_expr(f, body)
}

@(private = "file")
format_use_stmt :: proc(f: ^Formatter, id: base.Node_Id, kind: ast.Ast_Kind) {
	d := ast.ast_get_data(f.ast_mod, id)
	if kind == .Use_Expr {
		emit_str(f, "use ")
		format_expr(f, base.Node_Id(d.a))
		return
	}
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	if kind == .Use_Handle {
		if fits_on_line(f, id) {
			emit_str(f, "use handle ")
			for raw_h, i in items {
				if i > 0 {
					emit_str(f, ", ")
				}
				format_stmt(f, base.Node_Id(raw_h))
			}
			return
		}
		sp := ast.ast_get_span(f.ast_mod, id)
		flags := ast.ast_get_flags(f.ast_mod, id)
		end_kw := sp.end_bytes if .Is_Single_Line in flags else get_end_kw_offset(f, sp)
		emit_str(f, "use handle")
		emit_trailing_comment(f, sp.start_bytes + 10)
		emit_newline(f)
		f.indent += 1
		for raw_h, i in items {
			h := base.Node_Id(raw_h)
			hsp := ast.ast_get_span(f.ast_mod, h)
			want_blank := emit_comments_before(f, hsp.start_bytes, i > 0, false)
			if want_blank {
				emit_newline(f)
			}
			emit_indent(f)
			format_stmt(f, h)
			if f.col > 0 {
				emit_trailing_comment(f, hsp.end_bytes)
				emit_newline(f)
			}
		}
		_ = emit_comments_before(f, end_kw, len(items) > 0, false)
		f.indent -= 1
		emit_indent(f)
		emit_str(f, "end")
		return
	}
	if len(items) == 0 {
		return
	}
	emit_str(f, "use ")
	for raw_p, i in items[1:] {
		if i > 0 {
			emit_str(f, ", ")
		}
		format_pattern(f, base.Node_Id(raw_p))
	}
	emit_str(f, " = ")
	format_expr(f, base.Node_Id(items[0]))
}

format_if_expr :: proc(f: ^Formatter, id: base.Node_Id) {
	if fits_on_line(f, id) {
		format_if_inline(f, id)
		return
	}
	end_kw := get_end_kw_offset(f, ast.ast_get_span(f.ast_mod, id))
	cur := id
	is_first := true
	steps: u32 = 0
	for cur != base.INVALID_NODE && steps <= base.MAX_NESTING_DEPTH {
		steps += 1
		d := ast.ast_get_data(f.ast_mod, cur)
		pair := ast.ast_get_extra_slice(f.ast_mod, d.b, d.b + 2)
		cond := base.Node_Id(d.a)
		then_b := base.Node_Id(pair[0])
		else_n := base.Node_Id(pair[1])
		if is_first {
			emit_str(f, "if ")
			is_first = false
		} else {
			emit_indent(f)
			emit_str(f, "else if ")
		}
		format_expr(f, cond)
		emit_str(f, " then")
		emit_trailing_comment(f, ast.ast_get_span(f.ast_mod, cond).end_bytes)
		emit_newline(f)
		if else_n == base.INVALID_NODE {
			f.indent += 1
			format_block_lines(f, then_b, end_kw)
			f.indent -= 1
			break
		}
		then_end := ast.ast_get_span(f.ast_mod, then_b).end_bytes
		else_start := ast.ast_get_span(f.ast_mod, else_n).start_bytes
		else_kw := find_keyword_offset(f.source, then_end, else_start, "else")
		f.indent += 1
		format_block_lines(f, then_b, else_kw)
		f.indent -= 1
		if ast.ast_get_kind(f.ast_mod, else_n) == .If_Expr {
			cur = else_n
			continue
		}
		emit_indent(f)
		emit_str(f, "else")
		emit_trailing_comment(f, else_kw + 4)
		emit_newline(f)
		f.indent += 1
		format_block_lines(f, else_n, end_kw)
		f.indent -= 1
		break
	}
	emit_indent(f)
	emit_str(f, "end")
}

@(private = "file")
format_if_inline :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	pair := ast.ast_get_extra_slice(f.ast_mod, d.b, d.b + 2)
	cond := base.Node_Id(d.a)
	then_st, _ := get_single_block_stmt(f.ast_mod, base.Node_Id(pair[0]))
	else_n := base.Node_Id(pair[1])
	emit_str(f, "if ")
	format_expr(f, cond)
	emit_str(f, " then ")
	format_stmt(f, then_st)
	if else_n != base.INVALID_NODE {
		else_st, _ := get_single_block_stmt(f.ast_mod, else_n)
		emit_str(f, " else ")
		format_stmt(f, else_st)
	}
	emit_str(f, " end")
}

format_match_expr :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	if len(items) == 0 {
		return
	}
	scrut := base.Node_Id(items[0])
	arms := items[1:]
	emit_str(f, "match ")
	format_expr(f, scrut)
	emit_str(f, " with")
	emit_trailing_comment(f, ast.ast_get_span(f.ast_mod, scrut).end_bytes)
	emit_newline(f)
	end_kw := get_end_kw_offset(f, ast.ast_get_span(f.ast_mod, id))
	f.indent += 1
	for raw_arm, i in arms {
		arm := base.Node_Id(raw_arm)
		asp := ast.ast_get_span(f.ast_mod, arm)
		next_limit := end_kw
		if i + 1 < len(arms) {
			next_limit = ast.ast_get_span(f.ast_mod, base.Node_Id(arms[i + 1])).start_bytes
		}
		want_blank := emit_comments_before(f, asp.start_bytes, i > 0, false)
		if want_blank {
			emit_newline(f)
		}
		format_match_arm(f, arm, next_limit)
	}
	_ = emit_comments_before(f, end_kw, len(arms) > 0, false)
	f.indent -= 1
	emit_indent(f)
	emit_str(f, "end")
}

@(private = "file")
format_match_arm :: proc(f: ^Formatter, arm: base.Node_Id, next_limit_bytes: u32) {
	d := ast.ast_get_data(f.ast_mod, arm)
	pair := ast.ast_get_extra_slice(f.ast_mod, d.b, d.b + 2)
	pat := base.Node_Id(d.a)
	guard := base.Node_Id(pair[0])
	body := base.Node_Id(pair[1])
	arm_sp := ast.ast_get_span(f.ast_mod, arm)
	emit_indent(f)
	format_pattern(f, pat)
	header_end := ast.ast_get_span(f.ast_mod, pat).end_bytes
	if guard != base.INVALID_NODE {
		emit_str(f, " if ")
		format_expr(f, guard)
		header_end = ast.ast_get_span(f.ast_mod, guard).end_bytes
	}
	emit_str(f, " then")
	st, single_ok := get_single_block_stmt(f.ast_mod, body)
	can_inline := single_ok && is_inline_branch_stmt(f.ast_mod, st) &&
		fits_on_line(f, st, 1) && !has_comment_in_range(f, header_end, arm_sp.end_bytes)
	if can_inline {
		emit_byte(f, ' ')
		format_stmt(f, st)
		emit_trailing_comment(f, arm_sp.end_bytes)
		emit_newline(f)
		return
	}
	emit_trailing_comment(f, header_end)
	emit_newline(f)
	f.indent += 1
	body_limit := min(next_limit_bytes, arm_sp.end_bytes)
	format_block_lines(f, body, body_limit)
	f.indent -= 1
}

format_for_expr :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	pair := ast.ast_get_extra_slice(f.ast_mod, d.b, d.b + 2)
	pat := base.Node_Id(d.a)
	iter := base.Node_Id(pair[0])
	body := base.Node_Id(pair[1])
	emit_str(f, "for ")
	format_pattern(f, pat)
	emit_str(f, " in ")
	format_expr(f, iter)
	emit_str(f, " do")
	emit_trailing_comment(f, ast.ast_get_span(f.ast_mod, iter).end_bytes)
	emit_newline(f)
	f.indent += 1
	format_block_lines(f, body, get_end_kw_offset(f, ast.ast_get_span(f.ast_mod, id)))
	f.indent -= 1
	emit_indent(f)
	emit_str(f, "end")
}

format_while_expr :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	cond := base.Node_Id(d.a)
	body := base.Node_Id(d.b)
	emit_str(f, "while ")
	format_expr(f, cond)
	emit_str(f, " do")
	emit_trailing_comment(f, ast.ast_get_span(f.ast_mod, cond).end_bytes)
	emit_newline(f)
	f.indent += 1
	format_block_lines(f, body, get_end_kw_offset(f, ast.ast_get_span(f.ast_mod, id)))
	f.indent -= 1
	emit_indent(f)
	emit_str(f, "end")
}

format_loop_expr :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	body := base.Node_Id(d.a)
	emit_str(f, "loop do")
	emit_trailing_comment(f, ast.ast_get_span(f.ast_mod, id).start_bytes)
	emit_newline(f)
	f.indent += 1
	format_block_lines(f, body, get_end_kw_offset(f, ast.ast_get_span(f.ast_mod, id)))
	f.indent -= 1
	emit_indent(f)
	emit_str(f, "end")
}

format_do_block :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	if len(items) == 0 {
		emit_str(f, "do end")
		return
	}
	start_col := f.col
	body := base.Node_Id(items[0])
	params := items[1:]
	emit_str(f, "do")
	header_end := ast.ast_get_span(f.ast_mod, id).start_bytes + 2
	if len(params) > 0 {
		emit_str(f, " |")
		for raw_p, i in params {
			if i > 0 {
				emit_str(f, ", ")
			}
			format_param(f, base.Node_Id(raw_p))
		}
		emit_byte(f, '|')
		header_end = ast.ast_get_span(f.ast_mod, base.Node_Id(params[len(params) - 1])).end_bytes
	}
	if fits_from_col(f, id, start_col) {
		st, _ := get_single_block_stmt(f.ast_mod, body)
		emit_byte(f, ' ')
		format_expr(f, st)
		emit_str(f, " end")
		return
	}
	emit_trailing_comment(f, header_end)
	emit_newline(f)
	f.indent += 1
	format_block_lines(f, body, get_end_kw_offset(f, ast.ast_get_span(f.ast_mod, id)))
	f.indent -= 1
	emit_indent(f)
	emit_str(f, "end")
}

format_handle_expr :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	if len(items) == 0 {
		return
	}
	body := base.Node_Id(items[0])
	handlers := items[1:]
	if len(handlers) == 1 && fits_on_line(f, id) {
		emit_str(f, "handle ")
		format_expr(f, body)
		emit_str(f, " with ")
		format_stmt(f, base.Node_Id(handlers[0]))
		return
	}
	sp := ast.ast_get_span(f.ast_mod, id)
	flags := ast.ast_get_flags(f.ast_mod, id)
	end_kw := sp.end_bytes if .Is_Single_Line in flags else get_end_kw_offset(f, sp)
	if body != base.INVALID_NODE && ast.ast_get_kind(f.ast_mod, body) == .Block {
		emit_str(f, "handle")
		emit_trailing_comment(f, sp.start_bytes + 6)
		emit_newline(f)
		body_end := ast.ast_get_span(f.ast_mod, body).end_bytes
		with_limit := end_kw
		if len(handlers) > 0 {
			with_limit = ast.ast_get_span(f.ast_mod, base.Node_Id(handlers[0])).start_bytes
		}
		with_kw := find_keyword_offset(f.source, body_end, with_limit, "with")
		f.indent += 1
		format_block_lines(f, body, with_kw)
		f.indent -= 1
		emit_indent(f)
		emit_str(f, "with")
		emit_trailing_comment(f, with_kw + 4)
		emit_newline(f)
	} else {
		emit_str(f, "handle ")
		format_expr(f, body)
		emit_str(f, " with")
		emit_trailing_comment(f, ast.ast_get_span(f.ast_mod, body).end_bytes)
		emit_newline(f)
	}
	f.indent += 1
	for raw_h, i in handlers {
		h := base.Node_Id(raw_h)
		hsp := ast.ast_get_span(f.ast_mod, h)
		want_blank := emit_comments_before(f, hsp.start_bytes, i > 0, false)
		if want_blank {
			emit_newline(f)
		}
		emit_indent(f)
		format_stmt(f, h)
		if f.col > 0 {
			emit_trailing_comment(f, hsp.end_bytes)
			emit_newline(f)
		}
	}
	_ = emit_comments_before(f, end_kw, len(handlers) > 0, false)
	f.indent -= 1
	emit_indent(f)
	emit_str(f, "end")
}

@(private = "file")
format_handler_clause_head :: proc(
	f: ^Formatter,
	id: base.Node_Id,
	is_named: bool,
) -> (base.Node_Id, u32) {
	flags := ast.ast_get_flags(f.ast_mod, id)
	d := ast.ast_get_data(f.ast_mod, id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	eff_sym := base.Str_Id(items[0])
	op_sym := base.Str_Id(items[1])
	res_sym := base.Str_Id(items[2])
	body := base.Node_Id(items[3])
	guard := base.Node_Id(items[4])
	pats := items[5:]
	if is_named {
		emit_str(f, "fn ")
		if eff_sym != base.INVALID_STR {
			emit_sym(f, eff_sym)
			emit_byte(f, '.')
		}
		emit_sym(f, op_sym)
	} else if eff_sym == lexer.SYM_FAIL_EFF && op_sym == lexer.SYM_RAISE {
		emit_str(f, "fail")
	} else {
		if eff_sym != base.INVALID_STR {
			emit_sym(f, eff_sym)
			emit_byte(f, '.')
		}
		emit_sym(f, op_sym)
	}
	emit_byte(f, '(')
	for raw_p, i in pats {
		if i > 0 {
			emit_str(f, ", ")
		}
		format_pattern(f, base.Node_Id(raw_p))
	}
	emit_byte(f, ')')
	if guard != base.INVALID_NODE {
		emit_str(f, " if ")
		format_expr(f, guard)
	}
	if .Has_Resume in flags && res_sym != base.INVALID_STR {
		emit_str(f, " with ")
		emit_sym(f, res_sym)
	}
	header_end := ast.ast_get_span(f.ast_mod, id).start_bytes
	if guard != base.INVALID_NODE {
		header_end = ast.ast_get_span(f.ast_mod, guard).end_bytes
	} else if len(pats) > 0 {
		header_end = ast.ast_get_span(f.ast_mod, base.Node_Id(pats[len(pats) - 1])).end_bytes
	}
	return body, header_end
}

format_named_decl_clause :: proc(f: ^Formatter, id: base.Node_Id) {
	kind := ast.ast_get_kind(f.ast_mod, id)
	if kind == .Value_Clause {
		format_value_clause_impl(f, id, true)
		return
	}
	format_handler_clause_impl(f, id, true)
}

format_handler_clause :: proc(f: ^Formatter, id: base.Node_Id) {
	format_handler_clause_impl(f, id, false)
}

@(private = "file")
format_handler_clause_impl :: proc(f: ^Formatter, id: base.Node_Id, is_named: bool) {
	d := ast.ast_get_data(f.ast_mod, id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	if len(items) < 5 {
		return
	}
	start_col := f.col
	body, header_end := format_handler_clause_head(f, id, is_named)
	if fits_from_col(f, id, start_col) {
		st, _ := get_single_block_stmt(f.ast_mod, body)
		emit_str(f, " => ")
		format_expr(f, st)
		return
	}
	sp := ast.ast_get_span(f.ast_mod, id)
	flags := ast.ast_get_flags(f.ast_mod, id)
	if !is_named {
		emit_str(f, " =>")
	}
	emit_trailing_comment(f, header_end)
	emit_newline(f)
	f.indent += 1
	end_lim := sp.end_bytes if (!is_named || .Is_Single_Line in flags) else get_end_kw_offset(f, sp)
	format_block_lines(f, body, end_lim)
	f.indent -= 1
	if is_named {
		emit_indent(f)
		emit_str(f, "end")
	}
}

format_value_clause :: proc(f: ^Formatter, id: base.Node_Id) {
	format_value_clause_impl(f, id, false)
}

@(private = "file")
format_value_clause_impl :: proc(f: ^Formatter, id: base.Node_Id, is_named: bool) {
	d := ast.ast_get_data(f.ast_mod, id)
	body := base.Node_Id(d.a)
	pat := base.Node_Id(d.b)
	start_col := f.col
	if is_named {
		emit_str(f, "fn ")
	}
	emit_str(f, "value(")
	format_pattern(f, pat)
	emit_byte(f, ')')
	if fits_from_col(f, id, start_col) {
		st, _ := get_single_block_stmt(f.ast_mod, body)
		emit_str(f, " => ")
		format_expr(f, st)
		return
	}
	sp := ast.ast_get_span(f.ast_mod, id)
	flags := ast.ast_get_flags(f.ast_mod, id)
	if !is_named {
		emit_str(f, " =>")
	}
	emit_trailing_comment(f, ast.ast_get_span(f.ast_mod, pat).end_bytes)
	emit_newline(f)
	f.indent += 1
	end_lim := sp.end_bytes if (!is_named || .Is_Single_Line in flags) else get_end_kw_offset(f, sp)
	format_block_lines(f, body, end_lim)
	f.indent -= 1
	if is_named {
		emit_indent(f)
		emit_str(f, "end")
	}
}
