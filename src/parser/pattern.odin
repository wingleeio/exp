package parser

import "exp:ast"
import "exp:base"
import "exp:lexer"

@(private = "file")
parse_pat_ctor_path :: proc(p: ^Parser) -> (base.Node_Id, u32) {
	first := next_tok(p)
	start := first.start_bytes
	if first.kind == .Ident_Upper && !(at(p, .Dot) && peek_tok(p, 1).kind == .Ident_Upper) {
		node := emit_node(
			p,
			.Ident_Upper,
			{},
			ast.Ast_Data{a = u32(lexer.get_token_str_id(first))},
			tok_span(p, first),
		)
		return node, start
	}
	mark := scratch_list_mark(&p.scratch)
	_ = scratch_push(p, u32(lexer.get_token_str_id(first)))
	for at(p, .Dot) && peek_tok(p, 1).kind == .Ident_Upper {
		_ = next_tok(p)
		seg := next_tok(p)
		_ = scratch_push(p, u32(lexer.get_token_str_id(seg)))
	}
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE, start
	}
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .Path_Expr, {}, ast.Ast_Data{a = rng.start, b = rng.end}, sp), start
}

@(private = "file")
parse_pat_ctor :: proc(p: ^Parser) -> base.Node_Id {
	path_node, start := parse_pat_ctor_path(p)
	mark := scratch_list_mark(&p.scratch)
	_ = scratch_push(p, u32(path_node))
	flags := ast.Node_Flags{}
	if eat(p, .LParen) {
		for !at(p, .RParen) && !at(p, .Eof) && !p.depth_exceeded {
			p0 := peek_tok(p, 0)
			if lexer.is_field_name_token(p0.kind) && peek_tok(p, 1).kind == .Colon {
				_ = next_tok(p)
				_ = next_tok(p)
				sub := parse_pattern(p)
				sp := make_span(p0.start_bytes, p.last_end_bytes)
				f_node := emit_node(
					p,
					.Pat_Record_Field,
					{},
					ast.Ast_Data{a = u32(lexer.get_token_str_id(p0)), b = u32(sub)},
					sp,
				)
				_ = scratch_push(p, u32(f_node))
			} else {
				arg := parse_pattern(p)
				_ = scratch_push(p, u32(arg))
			}
			if !eat(p, .Comma) {
				break
			}
		}
		_, _ = expect_close_delim(p, .RParen)
	} else if at(p, .LBrace) && !tok_has_newline(peek_tok(p, 0)) {
		rec_pat := parse_pat_record(p)
		_ = scratch_push(p, u32(rec_pat))
		flags += {ast.CALL_FLAG_RECORD_CALL}
	}
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE
	}
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .Pat_Ctor, flags, ast.Ast_Data{a = rng.start, b = rng.end}, sp)
}

@(private = "file")
parse_pat_paren :: proc(p: ^Parser) -> base.Node_Id {
	lparen := next_tok(p)
	start := lparen.start_bytes
	if eat(p, .RParen) {
		return emit_node(p, .Pat_Unit, {}, {}, make_span(start, p.last_end_bytes))
	}
	mark := scratch_list_mark(&p.scratch)
	count: u32 = 0
	has_comma := false
	for !at(p, .RParen) && !at(p, .Eof) && !p.depth_exceeded {
		elem := parse_pattern(p)
		if scratch_push(p, u32(elem)) {
			count += 1
		}
		if eat(p, .Comma) {
			has_comma = true
			continue
		}
		break
	}
	_, _ = expect_close_delim(p, .RParen)
	if count == 1 && !has_comma {
		inner := base.Node_Id(p.scratch.data[mark])
		scratch_list_pop(&p.scratch, mark)
		return inner
	}
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE
	}
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .Pat_Tuple, {}, ast.Ast_Data{a = rng.start, b = rng.end}, sp)
}

@(private = "file")
parse_pat_list :: proc(p: ^Parser) -> base.Node_Id {
	lbr := next_tok(p)
	start := lbr.start_bytes
	mark := scratch_list_mark(&p.scratch)
	for !at(p, .RBracket) && !at(p, .Eof) && !p.depth_exceeded {
		if at(p, .Dot_Dot_Dot) {
			dots := next_tok(p)
			inner := base.INVALID_NODE
			if at(p, .Ident_Lower) {
				id_tok := next_tok(p)
				inner = emit_node(
					p,
					.Pat_Ident,
					{},
					ast.Ast_Data{a = u32(lexer.get_token_str_id(id_tok))},
					tok_span(p, id_tok),
				)
			} else if at(p, .Wildcard) {
				wc := next_tok(p)
				inner = emit_node(p, .Pat_Wildcard, {}, {}, tok_span(p, wc))
			}
			sp := make_span(dots.start_bytes, p.last_end_bytes)
			rest := emit_node(p, .Pat_List_Rest, {}, ast.Ast_Data{a = u32(inner)}, sp)
			_ = scratch_push(p, u32(rest))
		} else {
			elem := parse_pattern(p)
			_ = scratch_push(p, u32(elem))
		}
		if !eat(p, .Comma) {
			break
		}
	}
	_, _ = expect_close_delim(p, .RBracket)
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE
	}
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .Pat_List, {}, ast.Ast_Data{a = rng.start, b = rng.end}, sp)
}

@(private = "file")
parse_pat_record :: proc(p: ^Parser) -> base.Node_Id {
	lbrace := next_tok(p)
	start := lbrace.start_bytes
	mark := scratch_list_mark(&p.scratch)
	for !at(p, .RBrace) && !at(p, .Eof) && !p.depth_exceeded {
		ftok := peek_tok(p, 0)
		if !lexer.is_field_name_token(ftok.kind) {
			emit_error(p, .E0013_Expected_Pattern, cur_span(p), "expected record pattern field")
			break
		}
		_ = next_tok(p)
		sym := lexer.get_token_str_id(ftok)
		sub_pat: base.Node_Id
		if eat(p, .Colon) {
			sub_pat = parse_pattern(p)
		} else if ftok.kind == .Ident_Lower {
			sub_pat = emit_node(p, .Pat_Ident, {}, ast.Ast_Data{a = u32(sym)}, tok_span(p, ftok))
		} else {
			emit_error(
				p,
				.E0013_Expected_Pattern,
				tok_span(p, ftok),
				"keyword cannot be used as shorthand pattern binding",
			)
			sub_pat = emit_error_node(p, tok_span(p, ftok))
		}
		sp := make_span(ftok.start_bytes, p.last_end_bytes)
		f_node := emit_node(
			p, .Pat_Record_Field, {}, ast.Ast_Data{a = u32(sym), b = u32(sub_pat)}, sp,
		)
		_ = scratch_push(p, u32(f_node))
		if !eat(p, .Comma) {
			break
		}
	}
	_, _ = expect_close_delim(p, .RBrace)
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE
	}
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .Pat_Record, {}, ast.Ast_Data{a = rng.start, b = rng.end}, sp)
}

@(private = "file")
parse_pat_neg_lit :: proc(p: ^Parser) -> base.Node_Id {
	minus := next_tok(p)
	tok := peek_tok(p, 0)
	if tok.kind == .Int_Lit {
		_ = next_tok(p)
		sp := make_span(minus.start_bytes, p.last_end_bytes)
		flags := ast.Node_Flags{.Is_Negative_Lit}
		if .Is_Bit_Pattern in tok.flags {
			flags += {.Is_Radix_Lit}
		}
		if .Max_I64_Plus_One in tok.flags {
			return emit_int_node(p, .Pat_Lit_Int, min(i64), flags, sp)
		}
		raw_val := i64(tok.payload)
		neg_val, ok := base.checked_neg_i64(raw_val)
		if !ok {
			emit_error(p, .E0007_Integer_Literal_Overflow, sp, "negated integer overflows i64")
			return emit_int_node(p, .Pat_Lit_Int, 0, flags, sp)
		}
		return emit_int_node(p, .Pat_Lit_Int, neg_val, flags, sp)
	}
	if tok.kind == .Float_Lit {
		_ = next_tok(p)
		sp := make_span(minus.start_bytes, p.last_end_bytes)
		val := -lexer.get_token_f64(tok)
		return emit_float_node(p, .Pat_Lit_Float, val, {.Is_Negative_Lit}, sp)
	}
	emit_error(p, .E0013_Expected_Pattern, cur_span(p), "expected numeric literal after '-'")
	return emit_error_node(p, tok_span(p, minus))
}

@(private = "file")
parse_pattern_atom :: proc(p: ^Parser) -> base.Node_Id {
	tok := peek_tok(p, 0)
	if tok.kind == .Wildcard {
		_ = next_tok(p)
		return emit_node(p, .Pat_Wildcard, {}, {}, tok_span(p, tok))
	}
	if tok.kind == .Ident_Lower {
		if peek_tok(p, 1).kind == .Dot && peek_tok(p, 2).kind == .Ident_Upper {
			return parse_pat_ctor(p)
		}
		_ = next_tok(p)
		sym := lexer.get_token_str_id(tok)
		return emit_node(p, .Pat_Ident, {}, ast.Ast_Data{a = u32(sym)}, tok_span(p, tok))
	}
	if tok.kind == .Ident_Upper {
		return parse_pat_ctor(p)
	}
	if tok.kind == .LParen {
		return parse_pat_paren(p)
	}
	if tok.kind == .LBracket {
		return parse_pat_list(p)
	}
	if tok.kind == .LBrace {
		return parse_pat_record(p)
	}
	if tok.kind == .Minus {
		return parse_pat_neg_lit(p)
	}
	if tok.kind == .Int_Lit {
		_ = next_tok(p)
		sp := tok_span(p, tok)
		if .Max_I64_Plus_One in tok.flags {
			emit_error(p, .E0007_Integer_Literal_Overflow, sp, "integer literal exceeds i64 max")
			return emit_int_node(p, .Pat_Lit_Int, 0, {}, sp)
		}
		flags := ast.Node_Flags{.Is_Radix_Lit} if .Is_Bit_Pattern in tok.flags else {}
		return emit_int_node(p, .Pat_Lit_Int, i64(tok.payload), flags, sp)
	}
	if tok.kind == .Float_Lit {
		_ = next_tok(p)
		return emit_float_node(p, .Pat_Lit_Float, lexer.get_token_f64(tok), {}, tok_span(p, tok))
	}
	if tok.kind == .Kw_True || tok.kind == .Kw_False {
		_ = next_tok(p)
		val := u32(1) if tok.kind == .Kw_True else u32(0)
		return emit_node(p, .Pat_Lit_Bool, {}, ast.Ast_Data{a = val}, tok_span(p, tok))
	}
	if tok.kind == .String_Lit || tok.kind == .Raw_String_Lit {
		_ = next_tok(p)
		return emit_string_token_node(p, .Pat_Lit_String, tok)
	}
	emit_error(p, .E0013_Expected_Pattern, cur_span(p), "expected pattern")
	return emit_error_node(p, cur_span(p))
}

parse_pattern :: proc(p: ^Parser) -> base.Node_Id {
	if !enter_depth(p, cur_span(p)) {
		return emit_error_node(p, cur_span(p))
	}
	defer leave_depth(p)
	lhs := parse_pattern_atom(p)
	for eat(p, .Pipe) && !p.depth_exceeded {
		rhs := parse_pattern_atom(p)
		sp := make_span(node_span(p, lhs).start_bytes, node_span(p, rhs).end_bytes)
		lhs = emit_node(p, .Pat_Or, {}, ast.Ast_Data{a = u32(lhs), b = u32(rhs)}, sp)
	}
	return lhs
}

@(private = "file")
str_starts_upper :: proc(it: ^lexer.Local_Interner, id: base.Str_Id) -> bool {
	if id == base.INVALID_STR {
		return false
	}
	s := lexer.get_interned_slice(it, id)
	return len(s) > 0 && s[0] >= 'A' && s[0] <= 'Z'
}

@(private = "file")
extract_ctor_path_from_expr :: proc(p: ^Parser, expr: base.Node_Id) -> (base.Node_Id, bool) {
	if expr == base.INVALID_NODE {
		return base.INVALID_NODE, false
	}
	kind := ast.ast_get_kind(p.ast_mod, expr)
	if kind == .Ident_Upper {
		return expr, true
	}
	if kind == .Path_Expr {
		data := ast.ast_get_data(p.ast_mod, expr)
		segs := ast.ast_get_extra_slice(p.ast_mod, data.a, data.b)
		if len(segs) > 0 && str_starts_upper(p.interner, base.Str_Id(segs[len(segs) - 1])) {
			return expr, true
		}
		return base.INVALID_NODE, false
	}
	if kind == .Field_Access {
		data := ast.ast_get_data(p.ast_mod, expr)
		field_sym := base.Str_Id(data.b)
		if !str_starts_upper(p.interner, field_sym) {
			return base.INVALID_NODE, false
		}
		mark := scratch_list_mark(&p.scratch)
		cur := expr
		depth: u32 = 0
		for cur != base.INVALID_NODE && depth < base.MAX_NESTING_DEPTH {
			k := ast.ast_get_kind(p.ast_mod, cur)
			d := ast.ast_get_data(p.ast_mod, cur)
			if k == .Field_Access {
				_ = scratch_push(p, d.b)
				cur = base.Node_Id(d.a)
			} else if k == .Ident_Upper || k == .Ident_Lower {
				_ = scratch_push(p, d.a)
				cur = base.INVALID_NODE
				break
			} else {
				scratch_list_pop(&p.scratch, mark)
				return base.INVALID_NODE, false
			}
			depth += 1
		}
		sl := scratch_list_slice(&p.scratch, mark)
		for i := 0; i < len(sl) / 2; i += 1 {
			sl[i], sl[len(sl) - 1 - i] = sl[len(sl) - 1 - i], sl[i]
		}
		rng, ok := emit_extra_slice(p, sl)
		scratch_list_pop(&p.scratch, mark)
		if !ok {
			return base.INVALID_NODE, false
		}
		path := emit_node(
			p, .Path_Expr, {}, ast.Ast_Data{a = rng.start, b = rng.end}, node_span(p, expr),
		)
		return path, true
	}
	return base.INVALID_NODE, false
}

@(private = "file")
convert_record_lhs_to_pattern :: proc(p: ^Parser, expr: base.Node_Id) -> (base.Node_Id, bool) {
	data := ast.ast_get_data(p.ast_mod, expr)
	field_count := data.b - data.a
	mark := scratch_list_mark(&p.scratch)
	all_ok := true
	for i := u32(0); i < field_count; i += 1 {
		item := base.Node_Id(p.ast_mod.extra.data[data.a + i])
		ik := ast.ast_get_kind(p.ast_mod, item)
		if ik != .Record_Field {
			emit_error(
				p,
				.E0018_Invalid_Assignment_Target,
				node_span(p, item),
				"spread not allowed in pattern assignment",
			)
			all_ok = false
			continue
		}
		fd := ast.ast_get_data(p.ast_mod, item)
		if base.Node_Id(fd.b) == base.INVALID_NODE {
			emit_error(
				p,
				.E0013_Expected_Pattern,
				node_span(p, item),
				"keyword cannot be used as shorthand pattern binding",
			)
			all_ok = false
			continue
		}
		sub_pat, sub_ok := convert_expr_to_lhs_pattern(p, base.Node_Id(fd.b))
		if !sub_ok {
			all_ok = false
		}
		pf := emit_node(
			p,
			.Pat_Record_Field,
			{},
			ast.Ast_Data{a = fd.a, b = u32(sub_pat)},
			node_span(p, item),
		)
		_ = scratch_push(p, u32(pf))
	}
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE, false
	}
	pat := emit_node(
		p, .Pat_Record, {}, ast.Ast_Data{a = rng.start, b = rng.end}, node_span(p, expr),
	)
	return pat, all_ok
}

@(private = "file")
convert_call_lhs_to_pattern :: proc(p: ^Parser, expr: base.Node_Id) -> (base.Node_Id, bool) {
	data := ast.ast_get_data(p.ast_mod, expr)
	if data.b <= data.a || .Is_Trailing_Do in ast.ast_get_flags(p.ast_mod, expr) {
		emit_error(p, .E0018_Invalid_Assignment_Target, node_span(p, expr), "invalid assignment target")
		return emit_error_node(p, node_span(p, expr)), false
	}
	callee := base.Node_Id(p.ast_mod.extra.data[data.a])
	ctor_path, is_ctor := extract_ctor_path_from_expr(p, callee)
	if !is_ctor {
		emit_error(p, .E0018_Invalid_Assignment_Target, node_span(p, expr), "invalid assignment target")
		return emit_error_node(p, node_span(p, expr)), false
	}
	arg_count := data.b - data.a - 1
	mark := scratch_list_mark(&p.scratch)
	_ = scratch_push(p, u32(ctor_path))
	all_ok := true
	for i := u32(0); i < arg_count; i += 1 {
		arg := base.Node_Id(p.ast_mod.extra.data[data.a + 1 + i])
		if ast.ast_get_kind(p.ast_mod, arg) == .Named_Arg {
			ad := ast.ast_get_data(p.ast_mod, arg)
			sub, sub_ok := convert_expr_to_lhs_pattern(p, base.Node_Id(ad.b))
			if !sub_ok {
				all_ok = false
			}
			pf := emit_node(
				p, .Pat_Record_Field, {}, ast.Ast_Data{a = ad.a, b = u32(sub)}, node_span(p, arg),
			)
			_ = scratch_push(p, u32(pf))
		} else {
			sub, sub_ok := convert_expr_to_lhs_pattern(p, arg)
			if !sub_ok {
				all_ok = false
			}
			_ = scratch_push(p, u32(sub))
		}
	}
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE, false
	}
	flags := ast.Node_Flags{}
	if ast.CALL_FLAG_RECORD_CALL in ast.ast_get_flags(p.ast_mod, expr) {
		flags += {ast.CALL_FLAG_RECORD_CALL}
	}
	pat := emit_node(
		p, .Pat_Ctor, flags, ast.Ast_Data{a = rng.start, b = rng.end}, node_span(p, expr),
	)
	return pat, all_ok
}

convert_expr_to_lhs_pattern :: proc(p: ^Parser, expr: base.Node_Id) -> (base.Node_Id, bool) {
	if expr == base.INVALID_NODE {
		return base.INVALID_NODE, false
	}
	if !enter_depth(p, node_span(p, expr)) {
		return emit_error_node(p, node_span(p, expr)), false
	}
	defer leave_depth(p)
	kind := ast.ast_get_kind(p.ast_mod, expr)
	data := ast.ast_get_data(p.ast_mod, expr)
	sp := node_span(p, expr)
	if kind == .Wildcard {
		return emit_node(p, .Pat_Wildcard, {}, {}, sp), true
	}
	if kind == .Ident_Lower {
		return emit_node(p, .Pat_Ident, {}, ast.Ast_Data{a = data.a}, sp), true
	}
	if kind == .Lit_Unit {
		return emit_node(p, .Pat_Unit, {}, {}, sp), true
	}
	if kind == .Paren_Expr {
		return convert_expr_to_lhs_pattern(p, base.Node_Id(data.a))
	}
	if kind == .Tuple_Lit {
		elem_count := data.b - data.a
		mark := scratch_list_mark(&p.scratch)
		all_ok := true
		for i := u32(0); i < elem_count; i += 1 {
			elem := base.Node_Id(p.ast_mod.extra.data[data.a + i])
			sub, sub_ok := convert_expr_to_lhs_pattern(p, elem)
			if !sub_ok {
				all_ok = false
			}
			_ = scratch_push(p, u32(sub))
		}
		rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
		scratch_list_pop(&p.scratch, mark)
		if !ok {
			return base.INVALID_NODE, false
		}
		return emit_node(p, .Pat_Tuple, {}, ast.Ast_Data{a = rng.start, b = rng.end}, sp), all_ok
	}
	if kind == .Record_Lit {
		return convert_record_lhs_to_pattern(p, expr)
	}
	if kind == .Call {
		return convert_call_lhs_to_pattern(p, expr)
	}
	emit_error(p, .E0018_Invalid_Assignment_Target, sp, "invalid assignment target")
	return emit_error_node(p, sp), false
}
