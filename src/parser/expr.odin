package parser

import "exp:ast"
import "exp:base"
import "exp:lexer"

Infix_Info :: struct {
	op:           ast.Op_Kind,
	l_bp:         u8,
	r_bp:         u8,
	is_range:     bool,
	is_inclusive: bool,
	continues_nl: bool,
	valid:        bool,
}

@(private = "file", rodata)
INFIX_TABLE := #partial [lexer.Token_Kind]Infix_Info{
	.Kw_Or         = {op = .Or, l_bp = 4, r_bp = 5, continues_nl = true, valid = true},
	.Kw_And        = {op = .And, l_bp = 6, r_bp = 7, continues_nl = true, valid = true},
	.Eq_Eq         = {op = .Eq, l_bp = 10, r_bp = 11, continues_nl = true, valid = true},
	.Bang_Eq       = {op = .Neq, l_bp = 10, r_bp = 11, continues_nl = true, valid = true},
	.Lt            = {op = .Lt, l_bp = 10, r_bp = 11, continues_nl = true, valid = true},
	.Lt_Eq         = {op = .Lte, l_bp = 10, r_bp = 11, continues_nl = true, valid = true},
	.Gt            = {op = .Gt, l_bp = 10, r_bp = 11, continues_nl = true, valid = true},
	.Gt_Eq         = {op = .Gte, l_bp = 10, r_bp = 11, continues_nl = true, valid = true},
	.Plus_Plus     = {op = .Concat, l_bp = 12, r_bp = 13, continues_nl = true, valid = true},
	.Dot_Dot       = {
		op = .Range_Half, l_bp = 14, r_bp = 15, is_range = true, continues_nl = true, valid = true,
	},
	.Dot_Dot_Eq    = {
		op = .Range_Closed, l_bp = 14, r_bp = 15, is_range = true, is_inclusive = true,
		continues_nl = true, valid = true,
	},
	.Pipe          = {op = .Bit_Or, l_bp = 16, r_bp = 17, continues_nl = true, valid = true},
	.Caret         = {op = .Bit_Xor, l_bp = 18, r_bp = 19, continues_nl = true, valid = true},
	.Amp           = {op = .Bit_And, l_bp = 20, r_bp = 21, continues_nl = true, valid = true},
	.Shl           = {op = .Shl, l_bp = 22, r_bp = 23, continues_nl = true, valid = true},
	.Shr           = {op = .Shr, l_bp = 22, r_bp = 23, continues_nl = true, valid = true},
	.Ushr          = {op = .Ushr, l_bp = 22, r_bp = 23, continues_nl = true, valid = true},
	.Plus          = {op = .Add, l_bp = 24, r_bp = 25, continues_nl = true, valid = true},
	.Minus         = {op = .Sub, l_bp = 24, r_bp = 25, continues_nl = false, valid = true},
	.Plus_Percent  = {op = .Add_Wrap, l_bp = 24, r_bp = 25, continues_nl = true, valid = true},
	.Minus_Percent = {op = .Sub_Wrap, l_bp = 24, r_bp = 25, continues_nl = true, valid = true},
	.Star          = {op = .Mul, l_bp = 26, r_bp = 27, continues_nl = true, valid = true},
	.Slash         = {op = .Div, l_bp = 26, r_bp = 27, continues_nl = true, valid = true},
	.Percent       = {op = .Mod, l_bp = 26, r_bp = 27, continues_nl = true, valid = true},
	.Star_Percent  = {op = .Mul_Wrap, l_bp = 26, r_bp = 27, continues_nl = true, valid = true},
}

@(private = "file")
get_infix_info :: proc(kind: lexer.Token_Kind) -> Infix_Info {
	return INFIX_TABLE[kind]
}

@(private = "file")
map_fmt_align :: proc(a: lexer.Fmt_Align) -> u8 {
	switch a {
	case .None:
		return 0
	case .Left:
		return '<'
	case .Center:
		return '^'
	case .Right:
		return '>'
	}
	unreachable()
}

@(private = "file")
map_fmt_sign :: proc(s: lexer.Fmt_Sign) -> u8 {
	switch s {
	case .None:
		return 0
	case .Plus:
		return '+'
	case .Minus:
		return '-'
	case .Space:
		return ' '
	}
	unreachable()
}

@(private = "file")
map_fmt_type :: proc(t: lexer.Fmt_Type) -> u8 {
	switch t {
	case .None:
		return 0
	case .Lower_Hex:
		return 'x'
	case .Upper_Hex:
		return 'X'
	case .Lower_Bin:
		return 'b'
	case .Upper_Bin:
		return 'B'
	case .Lower_Oct:
		return 'o'
	case .Upper_Oct:
		return 'O'
	case .Lower_Exp:
		return 'e'
	case .Upper_Exp:
		return 'E'
	case .Lower_Fixed:
		return 'f'
	case .Upper_Fixed:
		return 'F'
	case .Lower_General:
		return 'g'
	case .Upper_General:
		return 'G'
	case .Debug:
		return '?'
	}
	unreachable()
}

@(private = "file")
convert_format_spec :: proc(spec: lexer.Format_Spec) -> ast.Format_Spec {
	fill := u8(0)
	if .Has_Fill in spec.flags && spec.fill >= 0 && spec.fill <= 0x7f {
		fill = u8(spec.fill)
	} else if .Zero_Pad in spec.flags {
		fill = '0'
	}
	return ast.Format_Spec{
		fill      = fill,
		align     = map_fmt_align(spec.align),
		sign      = map_fmt_sign(spec.sign),
		kind      = map_fmt_type(spec.kind),
		width     = spec.width if .Has_Width in spec.flags else 0,
		precision = spec.precision if .Has_Precision in spec.flags else ast.FORMAT_PRECISION_NONE,
	}
}

@(private = "file")
parse_string_interp :: proc(p: ^Parser) -> base.Node_Id {
	start_tok := next_tok(p)
	start := start_tok.start_bytes
	mark := scratch_list_mark(&p.scratch)
	head_node := emit_string_token_node(p, .Lit_String, start_tok)
	_ = scratch_push(p, u32(head_node))
	for !at(p, .Eof) && !p.depth_exceeded {
		expr := parse_expr_rvalue(p)
		spec_idx := ast.EXTRA_NONE
		if at(p, .Fmt_Spec) {
			ftok := next_tok(p)
			lspec := lexer.unpack_format_spec(ftok.payload)
			aspec := convert_format_spec(lspec)
			idx, ok := ast.ast_push_fmt_spec(p.ast_mod, aspec)
			if ok {
				spec_idx = idx
			} else if !p.node_limit_hit {
				p.node_limit_hit = true
				emit_error(p, .E0028_Max_Capacity_Exceeded, tok_span(p, ftok), "fmt spec pool full")
			}
		}
		fsp := make_span(node_span(p, expr).start_bytes, p.last_end_bytes)
		part := emit_node(p, .Format_Part, {}, ast.Ast_Data{a = spec_idx, b = u32(expr)}, fsp)
		_ = scratch_push(p, u32(part))
		if at(p, .String_Mid) {
			mid := next_tok(p)
			mid_node := emit_string_token_node(p, .Lit_String, mid)
			_ = scratch_push(p, u32(mid_node))
			continue
		}
		if at(p, .String_End) {
			end_tok := next_tok(p)
			end_node := emit_string_token_node(p, .Lit_String, end_tok)
			_ = scratch_push(p, u32(end_node))
			break
		}
		emit_error(p, .E0017_Expected_Closing_Delimiter, cur_span(p), "expected '}' in string")
		break
	}
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE
	}
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .String_Interp, {}, ast.Ast_Data{a = rng.start, b = rng.end}, sp)
}

@(private = "file")
parse_map_tail :: proc(
	p: ^Parser,
	start: u32,
	first_key: base.Node_Id,
) -> base.Node_Id {
	_ = next_tok(p)
	mark := scratch_list_mark(&p.scratch)
	first_val := parse_expr_rvalue(p)
	e0_sp := make_span(node_span(p, first_key).start_bytes, p.last_end_bytes)
	e0 := emit_node(p, .Map_Entry, {}, ast.Ast_Data{a = u32(first_key), b = u32(first_val)}, e0_sp)
	_ = scratch_push(p, u32(e0))
	for eat(p, .Comma) && !at(p, .RBracket) && !at(p, .Eof) && !p.depth_exceeded {
		k := parse_expr_rvalue(p)
		if _, col_ok := expect_tok(
			p, .Colon, .E0011_Unexpected_Token, "expected ':' in map literal entry",
		); !col_ok {
			break
		}
		v := parse_expr_rvalue(p)
		esp := make_span(node_span(p, k).start_bytes, p.last_end_bytes)
		en := emit_node(p, .Map_Entry, {}, ast.Ast_Data{a = u32(k), b = u32(v)}, esp)
		_ = scratch_push(p, u32(en))
	}
	_, _ = expect_close_delim(p, .RBracket)
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE
	}
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .Map_Lit, {}, ast.Ast_Data{a = rng.start, b = rng.end}, sp)
}

@(private = "file")
parse_list_or_map_lit :: proc(p: ^Parser) -> base.Node_Id {
	lbr := next_tok(p)
	start := lbr.start_bytes
	p.in_delim_depth += 1
	defer p.in_delim_depth -= 1
	if eat(p, .RBracket) {
		return emit_node(p, .List_Lit, {}, {}, make_span(start, p.last_end_bytes))
	}
	if eat(p, .Colon) {
		_, _ = expect_close_delim(p, .RBracket)
		return emit_node(p, .Map_Lit, {}, {}, make_span(start, p.last_end_bytes))
	}
	first := parse_expr_rvalue(p)
	if at(p, .Colon) {
		return parse_map_tail(p, start, first)
	}
	mark := scratch_list_mark(&p.scratch)
	_ = scratch_push(p, u32(first))
	for eat(p, .Comma) && !at(p, .RBracket) && !at(p, .Eof) && !p.depth_exceeded {
		elem := parse_expr_rvalue(p)
		_ = scratch_push(p, u32(elem))
	}
	_, _ = expect_close_delim(p, .RBracket)
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE
	}
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .List_Lit, {}, ast.Ast_Data{a = rng.start, b = rng.end}, sp)
}

@(private = "file")
parse_record_item :: proc(p: ^Parser, allow_lhs: bool) -> (base.Node_Id, bool) {
	if at(p, .Dot_Dot_Dot) {
		dots := next_tok(p)
		val := parse_expr_rvalue(p)
		sp := make_span(dots.start_bytes, p.last_end_bytes)
		return emit_node(p, .Record_Spread, {}, ast.Ast_Data{a = u32(val)}, sp), true
	}
	ftok := peek_tok(p, 0)
	if !lexer.is_field_name_token(ftok.kind) {
		emit_error(p, .E0015_Expected_Identifier, cur_span(p), "expected record field name")
		return emit_error_node(p, cur_span(p)), false
	}
	_ = next_tok(p)
	sym := lexer.get_token_str_id(ftok)
	if eat(p, .Colon) {
		val := parse_expr_with_cover(p, allow_lhs)
		sp := make_span(ftok.start_bytes, p.last_end_bytes)
		return emit_node(
			p, .Record_Field, {}, ast.Ast_Data{a = u32(sym), b = u32(val)}, sp,
		), true
	}
	if ftok.kind == .Ident_Lower {
		val := emit_node(p, .Ident_Lower, {}, ast.Ast_Data{a = u32(sym)}, tok_span(p, ftok))
		return emit_node(
			p, .Record_Field, {}, ast.Ast_Data{a = u32(sym), b = u32(val)}, tok_span(p, ftok),
		), true
	}
	fsp := tok_span(p, ftok)
	if allow_lhs {
		p.has_bad_kw_shorthand = true
		p.bad_kw_shorthand_span = fsp
		return emit_node(
			p, .Record_Field, {}, ast.Ast_Data{a = u32(sym), b = u32(base.INVALID_NODE)}, fsp,
		), true
	}
	emit_error(p, .E0012_Expected_Expression, fsp, "keyword requires ': value' in record literal")
	return emit_error_node(p, fsp), true
}

@(private = "file")
parse_record_lit :: proc(p: ^Parser) -> base.Node_Id {
	lbrace := next_tok(p)
	start := lbrace.start_bytes
	allow_lhs := p.in_lhs_cover
	saved_do := p.allow_trailing_do
	p.allow_trailing_do = true
	p.in_delim_depth += 1
	defer {
		p.in_delim_depth -= 1
		p.allow_trailing_do = saved_do
	}
	mark := scratch_list_mark(&p.scratch)
	for !at(p, .RBrace) && !at(p, .Eof) && !p.depth_exceeded {
		item, ok := parse_record_item(p, allow_lhs)
		_ = scratch_push(p, u32(item))
		if !ok {
			break
		}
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
	return emit_node(p, .Record_Lit, {}, ast.Ast_Data{a = rng.start, b = rng.end}, sp)
}

parse_lambda_body :: proc(p: ^Parser) -> base.Node_Id {
	saved_lhs := p.in_lhs_cover
	saved_do := p.allow_trailing_do
	p.in_lhs_cover = false
	p.allow_trailing_do = true
	defer {
		p.in_lhs_cover = saved_lhs
		p.allow_trailing_do = saved_do
	}
	if p.in_delim_depth > 0 && tok_has_newline(peek_tok(p, 0)) {
		return parse_delim_block(p)
	}
	return parse_expr_bp(p, 1)
}

@(private = "file")
convert_paren_items_to_params :: proc(p: ^Parser, items: []u32) {
	for raw_id in items {
		id := base.Node_Id(raw_id)
		if id == base.INVALID_NODE {
			continue
		}
		kind := ast.ast_get_kind(p.ast_mod, id)
		if kind == .Param {
			continue
		}
		if kind == .Ident_Lower {
			p.ast_mod.kinds.data[u32(id)] = .Param
			p.ast_mod.data.data[u32(id)].b = u32(base.INVALID_NODE)
			continue
		}
		if kind == .Wildcard {
			p.ast_mod.kinds.data[u32(id)] = .Param
			p.ast_mod.data.data[u32(id)] = ast.Ast_Data{a = u32(lexer.SYM_WILDCARD), b = 0}
			continue
		}
		emit_error(p, .E0015_Expected_Identifier, node_span(p, id), "invalid lambda parameter")
	}
}

@(private = "file")
finish_paren_lambda :: proc(p: ^Parser, start: u32, mark: u32) -> base.Node_Id {
	param_slice := scratch_list_slice(&p.scratch, mark + 1)
	convert_paren_items_to_params(p, param_slice)
	body := parse_lambda_body(p)
	p.scratch.data[mark] = u32(body)
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE
	}
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .Lambda, {}, ast.Ast_Data{a = rng.start, b = rng.end}, sp)
}

@(private = "file")
parse_paren_cover_item :: proc(
	p: ^Parser,
	allow_lhs: bool,
	has_typed_param: ^bool,
) -> base.Node_Id {
	p0 := peek_tok(p, 0)
	p1 := peek_tok(p, 1)
	if (p0.kind == .Ident_Lower || p0.kind == .Wildcard) && p1.kind == .Colon {
		_ = next_tok(p)
		_ = next_tok(p)
		ty := parse_type(p)
		has_typed_param^ = true
		sp := make_span(p0.start_bytes, p.last_end_bytes)
		return emit_node(
			p, .Param, {}, ast.Ast_Data{a = u32(lexer.get_token_str_id(p0)), b = u32(ty)}, sp,
		)
	}
	if p0.kind == .Wildcard && (p1.kind == .Comma || p1.kind == .RParen) {
		_ = next_tok(p)
		return emit_node(p, .Wildcard, {}, {}, tok_span(p, p0))
	}
	return parse_expr_with_cover(p, allow_lhs)
}

@(private = "file")
parse_paren_cover :: proc(p: ^Parser) -> base.Node_Id {
	lparen := next_tok(p)
	start := lparen.start_bytes
	allow_lhs := p.in_lhs_cover
	if eat(p, .RParen) {
		if !tok_has_newline(peek_tok(p, 0)) && eat(p, .Fat_Arrow) {
			body := parse_lambda_body(p)
			arr := [1]u32{u32(body)}
			rng, ok := emit_extra_slice(p, arr[:])
			if !ok {
				return base.INVALID_NODE
			}
			sp := make_span(start, p.last_end_bytes)
			return emit_node(p, .Lambda, {}, ast.Ast_Data{a = rng.start, b = rng.end}, sp)
		}
		return emit_node(p, .Lit_Unit, {}, {}, make_span(start, p.last_end_bytes))
	}
	mark := scratch_list_mark(&p.scratch)
	_ = scratch_push(p, u32(base.INVALID_NODE))
	has_typed_param := false
	has_comma := false
	count: u32 = 0
	p.in_delim_depth += 1
	saved_do := p.allow_trailing_do
	p.allow_trailing_do = true
	for !at(p, .RParen) && !at(p, .Eof) && !p.depth_exceeded {
		item := parse_paren_cover_item(p, allow_lhs, &has_typed_param)
		if scratch_push(p, u32(item)) {
			count += 1
		}
		if eat(p, .Comma) {
			has_comma = true
			continue
		}
		break
	}
	_, _ = expect_close_delim(p, .RParen)
	p.allow_trailing_do = saved_do
	p.in_delim_depth -= 1
	if !tok_has_newline(peek_tok(p, 0)) && eat(p, .Fat_Arrow) {
		return finish_paren_lambda(p, start, mark)
	}
	items := scratch_list_slice(&p.scratch, mark + 1)
	if has_typed_param {
		emit_error(p, .E0011_Unexpected_Token, make_span(start, p.last_end_bytes), "expected '=>'")
	}
	if !allow_lhs {
		for raw_id in items {
			id := base.Node_Id(raw_id)
			if id != base.INVALID_NODE && ast.ast_get_kind(p.ast_mod, id) == .Wildcard {
				emit_error(p, .E0012_Expected_Expression, node_span(p, id), "invalid '_' expr")
			}
		}
	}
	if count == 1 && !has_comma {
		inner := base.Node_Id(items[0])
		scratch_list_pop(&p.scratch, mark)
		sp := make_span(start, p.last_end_bytes)
		return emit_node(p, .Paren_Expr, {}, ast.Ast_Data{a = u32(inner)}, sp)
	}
	rng, ok := emit_extra_slice(p, items)
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE
	}
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .Tuple_Lit, {}, ast.Ast_Data{a = rng.start, b = rng.end}, sp)
}

@(private = "file")
parse_prefix_minus :: proc(p: ^Parser) -> base.Node_Id {
	minus := next_tok(p)
	p0 := peek_tok(p, 0)
	if p0.kind == .Int_Lit && (.Max_I64_Plus_One in p0.flags) {
		p1 := peek_tok(p, 1)
		has_postfix := p1.kind == .Dot ||
			(!tok_has_newline(p1) && (p1.kind == .LParen || p1.kind == .LBracket || p1.kind == .LBrace))
		if !has_postfix {
			_ = next_tok(p)
			sp := make_span(minus.start_bytes, p.last_end_bytes)
			return emit_int_node(p, .Lit_Int, min(i64), {.Is_Negative_Lit}, sp)
		}
	}
	operand := parse_expr_bp_rvalue(p, 28)
	sp := make_span(minus.start_bytes, p.last_end_bytes)
	return emit_node(
		p, .Unary_Op, {}, ast.Ast_Data{a = u32(operand), b = u32(ast.Op_Kind.Neg)}, sp,
	)
}

@(private = "file")
parse_prefix_ident_or_lambda :: proc(p: ^Parser, tok: lexer.Stream_Token) -> base.Node_Id {
	p1 := peek_tok(p, 1)
	if !tok_has_newline(p1) && p1.kind == .Fat_Arrow {
		_ = next_tok(p)
		_ = next_tok(p)
		sym := lexer.get_token_str_id(tok)
		param := emit_node(p, .Param, {}, ast.Ast_Data{a = u32(sym)}, tok_span(p, tok))
		body := parse_lambda_body(p)
		arr := [2]u32{u32(body), u32(param)}
		rng, ok := emit_extra_slice(p, arr[:])
		if !ok {
			return base.INVALID_NODE
		}
		sp := make_span(tok.start_bytes, p.last_end_bytes)
		return emit_node(p, .Lambda, {}, ast.Ast_Data{a = rng.start, b = rng.end}, sp)
	}
	_ = next_tok(p)
	if tok.kind == .Wildcard {
		sp := tok_span(p, tok)
		if p.in_lhs_cover {
			p.has_cover_wildcard = true
			p.cover_wildcard_span = sp
			return emit_node(p, .Wildcard, {}, {}, sp)
		}
		emit_error(p, .E0012_Expected_Expression, sp, "'_' cannot be used as a value expression")
		return emit_error_node(p, sp)
	}
	sym := lexer.get_token_str_id(tok)
	return emit_node(p, .Ident_Lower, {}, ast.Ast_Data{a = u32(sym)}, tok_span(p, tok))
}

@(private = "file")
parse_prefix_dot :: proc(p: ^Parser) -> base.Node_Id {
	dot := next_tok(p)
	nxt := peek_tok(p, 0)
	if !tok_has_newline(nxt) && nxt.kind == .Int_Lit {
		_ = next_tok(p)
		sp := make_span(dot.start_bytes, p.last_end_bytes)
		emit_error(p, .E0008_Invalid_Float_Literal, sp, "float literal requires leading digit")
		return emit_error_node(p, sp)
	}
	if lexer.is_field_name_token(nxt.kind) {
		_ = next_tok(p)
		sp := make_span(dot.start_bytes, p.last_end_bytes)
		sym := lexer.get_token_str_id(nxt)
		return emit_node(p, .Field_Accessor, {}, ast.Ast_Data{a = u32(sym)}, sp)
	}
	emit_error(p, .E0015_Expected_Identifier, cur_span(p), "expected field name after '.'")
	return emit_error_node(p, tok_span(p, dot))
}

@(private = "file")
parse_prefix_ctrl :: proc(p: ^Parser, tok: lexer.Stream_Token) -> (base.Node_Id, bool) {
	if tok.kind == .Kw_If {
		return parse_if_expr(p), true
	}
	if tok.kind == .Kw_Match {
		return parse_match_expr(p), true
	}
	if tok.kind == .Kw_Handle {
		return parse_handle_expr(p), true
	}
	if tok.kind == .Kw_For {
		return parse_for_expr(p), true
	}
	if tok.kind == .Kw_While {
		return parse_while_expr(p), true
	}
	if tok.kind == .Kw_Loop {
		return parse_loop_expr(p), true
	}
	if tok.kind == .Kw_Return {
		return parse_return_stmt(p), true
	}
	if tok.kind == .Kw_Break {
		_ = next_tok(p)
		return emit_node(p, .Break_Stmt, {}, {}, tok_span(p, tok)), true
	}
	if tok.kind == .Kw_Continue {
		_ = next_tok(p)
		return emit_node(p, .Continue_Stmt, {}, {}, tok_span(p, tok)), true
	}
	if tok.kind == .Kw_Do {
		return parse_do_block(p), true
	}
	return base.INVALID_NODE, false
}

@(private = "file")
parse_prefix_lit :: proc(p: ^Parser, tok: lexer.Stream_Token) -> (base.Node_Id, bool) {
	if tok.kind == .Int_Lit {
		_ = next_tok(p)
		sp := tok_span(p, tok)
		if .Max_I64_Plus_One in tok.flags {
			emit_error(p, .E0007_Integer_Literal_Overflow, sp, "integer literal exceeds i64 max")
			return emit_int_node(p, .Lit_Int, 0, {}, sp), true
		}
		flags := ast.Node_Flags{.Is_Radix_Lit} if .Is_Bit_Pattern in tok.flags else {}
		return emit_int_node(p, .Lit_Int, i64(tok.payload), flags, sp), true
	}
	if tok.kind == .Float_Lit {
		_ = next_tok(p)
		return emit_float_node(
			p, .Lit_Float, lexer.get_token_f64(tok), {}, tok_span(p, tok),
		), true
	}
	if tok.kind == .Kw_True || tok.kind == .Kw_False {
		_ = next_tok(p)
		val := u32(1) if tok.kind == .Kw_True else u32(0)
		return emit_node(p, .Lit_Bool, {}, ast.Ast_Data{a = val}, tok_span(p, tok)), true
	}
	if tok.kind == .String_Lit || tok.kind == .Raw_String_Lit {
		_ = next_tok(p)
		return emit_string_token_node(p, .Lit_String, tok), true
	}
	if tok.kind == .String_Start {
		return parse_string_interp(p), true
	}
	return base.INVALID_NODE, false
}

@(private = "file")
parse_prefix :: proc(p: ^Parser) -> base.Node_Id {
	tok := peek_tok(p, 0)
	if lit, ok := parse_prefix_lit(p, tok); ok {
		return lit
	}
	if ctrl, ok := parse_prefix_ctrl(p, tok); ok {
		return ctrl
	}
	if tok.kind == .Ident_Lower || tok.kind == .Wildcard {
		return parse_prefix_ident_or_lambda(p, tok)
	}
	if tok.kind == .Ident_Upper {
		_ = next_tok(p)
		sym := lexer.get_token_str_id(tok)
		return emit_node(p, .Ident_Upper, {}, ast.Ast_Data{a = u32(sym)}, tok_span(p, tok))
	}
	if tok.kind == .LParen {
		return parse_paren_cover(p)
	}
	if tok.kind == .LBracket {
		return parse_list_or_map_lit(p)
	}
	if tok.kind == .LBrace {
		return parse_record_lit(p)
	}
	if tok.kind == .Dot {
		return parse_prefix_dot(p)
	}
	if tok.kind == .Hash {
		return parse_macro_invoke_expr(p)
	}
	if tok.kind == .Fat_Arrow {
		_ = next_tok(p)
		body := parse_lambda_body(p)
		arr := [1]u32{u32(body)}
		rng, ok := emit_extra_slice(p, arr[:])
		if !ok {
			return base.INVALID_NODE
		}
		sp := make_span(tok.start_bytes, p.last_end_bytes)
		return emit_node(p, .Lambda, {}, ast.Ast_Data{a = rng.start, b = rng.end}, sp)
	}
	if tok.kind == .Minus {
		return parse_prefix_minus(p)
	}
	if tok.kind == .Tilde {
		_ = next_tok(p)
		operand := parse_expr_bp_rvalue(p, 28)
		sp := make_span(tok.start_bytes, p.last_end_bytes)
		return emit_node(
			p, .Unary_Op, {}, ast.Ast_Data{a = u32(operand), b = u32(ast.Op_Kind.Bit_Not)}, sp,
		)
	}
	if tok.kind == .Kw_Not {
		_ = next_tok(p)
		operand := parse_expr_bp_rvalue(p, 8)
		sp := make_span(tok.start_bytes, p.last_end_bytes)
		return emit_node(
			p, .Unary_Op, {}, ast.Ast_Data{a = u32(operand), b = u32(ast.Op_Kind.Not)}, sp,
		)
	}
	if tok.kind == .Eq {
		emit_error(p, .E0011_Unexpected_Token, tok_span(p, tok), "unexpected '='")
	} else if !p.depth_exceeded {
		emit_error(p, .E0012_Expected_Expression, cur_span(p), "expected expression")
	}
	return emit_error_node(p, cur_span(p))
}

@(private = "file")
is_ctor_callee_node :: proc(p: ^Parser, callee: base.Node_Id) -> bool {
	if callee == base.INVALID_NODE {
		return false
	}
	kind := ast.ast_get_kind(p.ast_mod, callee)
	if kind == .Ident_Upper {
		return true
	}
	if kind == .Field_Access {
		sym := base.Str_Id(ast.ast_get_data(p.ast_mod, callee).b)
		if sym == base.INVALID_STR {
			return false
		}
		s := lexer.get_interned_slice(p.interner, sym)
		return len(s) > 0 && s[0] >= 'A' && s[0] <= 'Z'
	}
	return false
}

@(private = "file")
parse_postfix_dot :: proc(p: ^Parser, lhs: base.Node_Id) -> base.Node_Id {
	dot := next_tok(p)
	nxt := peek_tok(p, 0)
	lhs_sp := node_span(p, lhs)
	lhs_is_int := lhs != base.INVALID_NODE && ast.ast_get_kind(p.ast_mod, lhs) == .Lit_Int
	if lhs_is_int && !tok_has_newline(dot) {
		if tok_has_newline(nxt) || !lexer.is_field_name_token(nxt.kind) {
			sp := make_span(lhs_sp.start_bytes, tok_span(p, dot).end_bytes)
			emit_error(p, .E0008_Invalid_Float_Literal, sp, "float literal requires digits after '.'")
			return emit_error_node(p, sp)
		}
	}
	if lexer.is_field_name_token(nxt.kind) || nxt.kind == .Ident_Upper {
		_ = next_tok(p)
		sym := lexer.get_token_str_id(nxt)
		sp := make_span(lhs_sp.start_bytes, p.last_end_bytes)
		return emit_node(p, .Field_Access, {}, ast.Ast_Data{a = u32(lhs), b = u32(sym)}, sp)
	}
	if nxt.kind == .Int_Lit {
		_ = next_tok(p)
		nsp := tok_span(p, nxt)
		sym, ok := lexer.intern_slice(
			p.interner, p.lx.source, nsp.start_bytes, nsp.end_bytes - nsp.start_bytes,
		)
		if !ok {
			emit_error(p, .E0028_Max_Capacity_Exceeded, nsp, "interner capacity exceeded")
		}
		sp := make_span(lhs_sp.start_bytes, p.last_end_bytes)
		return emit_node(p, .Field_Access, {}, ast.Ast_Data{a = u32(lhs), b = u32(sym)}, sp)
	}
	emit_error(p, .E0015_Expected_Identifier, cur_span(p), "expected field or method name after '.'")
	return emit_error_node(p, make_span(lhs_sp.start_bytes, p.last_end_bytes))
}

@(private = "file")
parse_postfix_call :: proc(p: ^Parser, callee: base.Node_Id) -> base.Node_Id {
	_ = next_tok(p)
	start := node_span(p, callee).start_bytes
	arg_lhs_cover := p.in_lhs_cover && is_ctor_callee_node(p, callee)
	mark := scratch_list_mark(&p.scratch)
	_ = scratch_push(p, u32(callee))
	p.in_delim_depth += 1
	for !at(p, .RParen) && !at(p, .Eof) && !p.depth_exceeded {
		p0 := peek_tok(p, 0)
		if lexer.is_field_name_token(p0.kind) && peek_tok(p, 1).kind == .Colon {
			_ = next_tok(p)
			_ = next_tok(p)
			val := parse_expr_with_cover(p, arg_lhs_cover)
			nsp := make_span(p0.start_bytes, p.last_end_bytes)
			na := emit_node(
				p,
				.Named_Arg,
				{},
				ast.Ast_Data{a = u32(lexer.get_token_str_id(p0)), b = u32(val)},
				nsp,
			)
			_ = scratch_push(p, u32(na))
		} else {
			arg := parse_expr_with_cover(p, arg_lhs_cover)
			_ = scratch_push(p, u32(arg))
		}
		if !eat(p, .Comma) {
			break
		}
	}
	_, _ = expect_close_delim(p, .RParen)
	p.in_delim_depth -= 1
	flags := ast.Node_Flags{}
	if p.allow_trailing_do && !tok_has_newline(peek_tok(p, 0)) && at(p, .Kw_Do) {
		db := parse_do_block(p)
		_ = scratch_push(p, u32(db))
		flags += {.Is_Trailing_Do}
	}
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE
	}
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .Call, flags, ast.Ast_Data{a = rng.start, b = rng.end}, sp)
}

@(private = "file")
scan_balanced_delims :: proc(
	p: ^Parser,
	idx: ^u32,
	open_k: lexer.Token_Kind,
	close_k: lexer.Token_Kind,
) -> bool {
	if peek_tok(p, idx^).kind != open_k {
		return false
	}
	idx^ += 1
	depth: u32 = 1
	limit := lexer.MAX_LOOKAHEAD_TOKENS - 4
	for idx^ < limit && depth > 0 {
		k := peek_tok(p, idx^).kind
		if k == .Eof || k == .Kw_End {
			return false
		}
		if k == .LParen || k == .LBracket || k == .LBrace {
			depth += 1
		} else if k == .RParen || k == .RBracket || k == .RBrace {
			depth -= 1
			if depth == 0 && k != close_k {
				return false
			}
		}
		idx^ += 1
	}
	return depth == 0
}

@(private = "file")
scan_type_angles :: proc(p: ^Parser, idx: ^u32) -> (ok: bool, trailing_eq: bool) {
	idx^ += 1
	angle_depth := i32(1)
	delim_depth := i32(0)
	limit := lexer.MAX_LOOKAHEAD_TOKENS - 4
	for idx^ < limit && angle_depth > 0 {
		k := peek_tok(p, idx^).kind
		if k == .Eof || k == .Kw_End || k == .Kw_Do || k == .Kw_If || k == .Kw_For ||
		   k == .Kw_While || k == .Kw_Match || k == .Kw_Loop || k == .Fat_Arrow {
			return false, false
		}
		if k == .LParen || k == .LBracket || k == .LBrace {
			delim_depth += 1
		} else if k == .RParen || k == .RBracket || k == .RBrace {
			if delim_depth == 0 {
				return false, false
			}
			delim_depth -= 1
		} else if delim_depth == 0 {
			if k == .Eq || k == .Colon {
				return false, false
			}
			if k == .Lt {
				angle_depth += 1
			} else if k == .Gt {
				angle_depth -= 1
			} else if k == .Shr {
				angle_depth -= 2
				if angle_depth < 0 {
					return false, false
				}
			} else if k == .Ushr {
				angle_depth -= 3
				if angle_depth < 0 {
					return false, false
				}
			} else if k == .Gt_Eq {
				angle_depth -= 1
				if angle_depth == 0 {
					idx^ += 1
					return true, true
				}
				return false, false
			}
		}
		idx^ += 1
	}
	return angle_depth == 0, false
}

@(private = "file")
scan_type_head :: proc(p: ^Parser, idx: ^u32, depth: u32) -> (ok: bool, trailing_eq: bool) {
	if depth >= base.MAX_NESTING_DEPTH || idx^ >= lexer.MAX_LOOKAHEAD_TOKENS - 4 {
		return false, false
	}
	t := peek_tok(p, idx^)
	if t.kind == .LParen {
		if !scan_balanced_delims(p, idx, .LParen, .RParen) {
			return false, false
		}
		if peek_tok(p, idx^).kind == .Arrow {
			idx^ += 1
			ret_ok, ret_eq := scan_type_head(p, idx, depth + 1)
			if !ret_ok || ret_eq {
				return ret_ok, ret_eq
			}
			if peek_tok(p, idx^).kind == .Bang {
				idx^ += 1
				et := peek_tok(p, idx^)
				if et.kind == .Ident_Lower {
					idx^ += 1
				} else if et.kind == .LBrace {
					if !scan_balanced_delims(p, idx, .LBrace, .RBrace) {
						return false, false
					}
				} else {
					return false, false
				}
			}
		}
		return true, false
	}
	if t.kind == .LBrace {
		return scan_balanced_delims(p, idx, .LBrace, .RBrace), false
	}
	if t.kind == .Ident_Upper ||
	   (t.kind == .Ident_Lower && peek_tok(p, idx^ + 1).kind == .Dot &&
		   peek_tok(p, idx^ + 2).kind == .Ident_Upper) {
		idx^ += 1
		for peek_tok(p, idx^).kind == .Dot && peek_tok(p, idx^ + 1).kind == .Ident_Upper {
			idx^ += 2
		}
		if peek_tok(p, idx^).kind == .Lt {
			ang_ok, ang_eq := scan_type_angles(p, idx)
			if !ang_ok || ang_eq {
				return ang_ok, ang_eq
			}
		}
		nt := peek_tok(p, idx^)
		if !tok_has_newline(nt) && nt.kind == .LBracket {
			if !scan_balanced_delims(p, idx, .LBracket, .RBracket) {
				return false, false
			}
		}
		return true, false
	}
	if t.kind == .Ident_Lower {
		idx^ += 1
		return true, false
	}
	return false, false
}

@(private = "file")
scan_type_then_eq :: proc(p: ^Parser, start_idx: u32) -> bool {
	idx := start_idx
	ok, trailing_eq := scan_type_head(p, &idx, 0)
	if !ok {
		return false
	}
	if trailing_eq {
		return true
	}
	nxt := peek_tok(p, idx)
	return nxt.kind == .Eq && !tok_has_newline(nxt)
}

@(private = "file")
is_named_brace_entry :: proc(p: ^Parser) -> bool {
	p0 := peek_tok(p, 0)
	p1 := peek_tok(p, 1)
	if p1.kind != .Colon || tok_has_newline(p1) {
		return false
	}
	if lexer.is_keyword_token(p0.kind) {
		return true
	}
	if p0.kind != .Ident_Lower {
		return false
	}
	return !scan_type_then_eq(p, 2)
}

@(private = "file")
is_non_pattern_val_kw :: proc(kind: lexer.Token_Kind) -> bool {
	return kind == .Kw_Do || kind == .Kw_If || kind == .Kw_For || kind == .Kw_While ||
		kind == .Kw_Match || kind == .Kw_Loop || kind == .Kw_Handle || kind == .Kw_Return ||
		kind == .Kw_Defer || kind == .Kw_Use
}

@(private = "file")
scan_ctor_pat_field_val :: proc(p: ^Parser, idx: ^u32) -> bool {
	depth: u32 = 0
	tokens: u32 = 0
	limit := lexer.MAX_LOOKAHEAD_TOKENS - 4
	for idx^ < limit {
		k := peek_tok(p, idx^).kind
		if k == .Eof || k == .Kw_End || k == .Fat_Arrow || k == .Eq {
			return false
		}
		if is_non_pattern_val_kw(k) && peek_tok(p, idx^ + 1).kind != .Colon {
			return false
		}
		if depth == 0 && (k == .Comma || k == .RBrace) {
			return tokens > 0
		}
		if k == .LParen || k == .LBracket || k == .LBrace {
			depth += 1
		} else if k == .RParen || k == .RBracket || k == .RBrace {
			if depth == 0 {
				return false
			}
			depth -= 1
		}
		idx^ += 1
		tokens += 1
	}
	return false
}

@(private = "file")
scan_ctor_record_pat_body :: proc(p: ^Parser, idx: ^u32) -> bool {
	if peek_tok(p, idx^).kind != .LBrace {
		return false
	}
	idx^ += 1
	limit := lexer.MAX_LOOKAHEAD_TOKENS - 4
	for idx^ < limit {
		t0 := peek_tok(p, idx^)
		if t0.kind == .RBrace {
			idx^ += 1
			return true
		}
		if !lexer.is_field_name_token(t0.kind) {
			return false
		}
		t1 := peek_tok(p, idx^ + 1)
		if t1.kind == .Colon {
			idx^ += 2
			if !scan_ctor_pat_field_val(p, idx) {
				return false
			}
		} else if t1.kind == .Comma || t1.kind == .RBrace {
			idx^ += 1
		} else {
			return false
		}
		sep := peek_tok(p, idx^)
		if sep.kind == .Comma {
			idx^ += 1
			continue
		}
		if sep.kind == .RBrace {
			idx^ += 1
			return true
		}
		return false
	}
	return false
}

@(private = "file")
peek_is_ctor_record_pattern :: proc(p: ^Parser) -> bool {
	idx: u32 = 0
	if !scan_ctor_record_pat_body(p, &idx) {
		return false
	}
	closed: u32 = 0
	inner_depth: u32 = 0
	expect_sep := true
	limit := lexer.MAX_LOOKAHEAD_TOKENS - 4
	for idx < limit {
		t := peek_tok(p, idx)
		if inner_depth > 0 {
			if t.kind == .Eof || t.kind == .Kw_End || t.kind == .Fat_Arrow {
				return false
			}
			if t.kind == .LParen || t.kind == .LBrace || t.kind == .LBracket {
				inner_depth += 1
			} else if t.kind == .RParen || t.kind == .RBrace || t.kind == .RBracket {
				inner_depth -= 1
			}
			idx += 1
			continue
		}
		if !tok_has_newline(t) {
			if t.kind == .Eq {
				return true
			}
			if t.kind == .Colon && expect_sep {
				return scan_type_then_eq(p, idx + 1)
			}
		}
		if closed >= p.in_delim_depth {
			return false
		}
		if t.kind == .RParen || t.kind == .RBrace {
			closed += 1
			expect_sep = true
			idx += 1
			continue
		}
		if t.kind == .Comma {
			expect_sep = false
			idx += 1
			continue
		}
		if expect_sep {
			return false
		}
		if t.kind == .LParen || t.kind == .LBrace || t.kind == .LBracket {
			inner_depth += 1
			idx += 1
			continue
		}
		if t.kind == .Eof || t.kind == .Kw_End || t.kind == .Kw_Do || t.kind == .Fat_Arrow ||
		   t.kind == .Eq {
			return false
		}
		idx += 1
	}
	return false
}

@(private = "file")
parse_brace_named_entry :: proc(p: ^Parser) -> base.Node_Id {
	if at(p, .Dot_Dot_Dot) {
		dots := next_tok(p)
		val := parse_expr_rvalue(p)
		sp := make_span(dots.start_bytes, p.last_end_bytes)
		return emit_node(p, .Record_Spread, {}, ast.Ast_Data{a = u32(val)}, sp)
	}
	ftok := next_tok(p)
	_ = next_tok(p)
	sym := lexer.get_token_str_id(ftok)
	val := parse_expr_rvalue(p)
	sp := make_span(ftok.start_bytes, p.last_end_bytes)
	return emit_node(p, .Record_Field, {}, ast.Ast_Data{a = u32(sym), b = u32(val)}, sp)
}

@(private = "file")
parse_brace_call_do_block :: proc(p: ^Parser) -> base.Node_Id {
	saved_delim := p.in_delim_depth
	saved_lhs := p.in_lhs_cover
	saved_do := p.allow_trailing_do
	p.in_delim_depth = 0
	p.in_lhs_cover = false
	p.allow_trailing_do = true
	defer {
		p.in_delim_depth = saved_delim
		p.in_lhs_cover = saved_lhs
		p.allow_trailing_do = saved_do
	}
	body_start := cur_span(p).start_bytes
	mark := scratch_list_mark(&p.scratch)
	last_stmt_end := body_start
	for !at(p, .RBrace) && !at(p, .Eof) && !p.depth_exceeded && !p.node_limit_hit {
		before := peek_tok(p, 0)
		if at(p, .Dot_Dot_Dot) || is_named_brace_entry(p) {
			emit_error(
				p,
				.E0011_Unexpected_Token,
				cur_span(p),
				"named arguments must precede body statements in '{ ... }' call",
			)
			_ = parse_brace_named_entry(p)
		} else {
			stmt := parse_stmt(p)
			if stmt != base.INVALID_NODE && scratch_push(p, u32(stmt)) {
				last_stmt_end = p.last_end_bytes
			}
		}
		had_comma := eat(p, .Comma)
		if at(p, .RBrace) {
			break
		}
		if !had_comma && !tok_has_newline(peek_tok(p, 0)) {
			break
		}
		after := peek_tok(p, 0)
		if after.kind != .Eof && after.start_bytes == before.start_bytes &&
		   after.kind == before.kind {
			_ = next_tok(p)
		}
	}
	_, _ = expect_close_delim(p, .RBrace)
	rbrace_end := p.last_end_bytes
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE
	}
	blk := emit_node(
		p, .Block, {}, ast.Ast_Data{a = rng.start, b = rng.end},
		make_span(body_start, last_stmt_end),
	)
	do_arr := [1]u32{u32(blk)}
	do_rng, do_ok := emit_extra_slice(p, do_arr[:])
	if !do_ok {
		return base.INVALID_NODE
	}
	return emit_node(
		p, .Do_Block, {}, ast.Ast_Data{a = do_rng.start, b = do_rng.end},
		make_span(body_start, rbrace_end),
	)
}

@(private = "file")
emit_record_call_node :: proc(
	p: ^Parser,
	start: u32,
	callee: base.Node_Id,
	rec: base.Node_Id,
	do_node: base.Node_Id,
) -> base.Node_Id {
	if do_node != base.INVALID_NODE {
		arr := [3]u32{u32(callee), u32(rec), u32(do_node)}
		rng, ok := emit_extra_slice(p, arr[:])
		if !ok {
			return base.INVALID_NODE
		}
		sp := make_span(start, p.last_end_bytes)
		return emit_node(
			p,
			.Call,
			{ast.CALL_FLAG_RECORD_CALL, .Is_Trailing_Do},
			ast.Ast_Data{a = rng.start, b = rng.end},
			sp,
		)
	}
	arr := [2]u32{u32(callee), u32(rec)}
	rng, ok := emit_extra_slice(p, arr[:])
	if !ok {
		return base.INVALID_NODE
	}
	sp := make_span(start, p.last_end_bytes)
	return emit_node(
		p, .Call, {ast.CALL_FLAG_RECORD_CALL}, ast.Ast_Data{a = rng.start, b = rng.end}, sp,
	)
}

@(private = "file")
parse_postfix_record_call :: proc(p: ^Parser, callee: base.Node_Id) -> base.Node_Id {
	start := node_span(p, callee).start_bytes
	if p.in_lhs_cover && is_ctor_callee_node(p, callee) && peek_is_ctor_record_pattern(p) {
		rec := parse_record_lit(p)
		return emit_record_call_node(p, start, callee, rec, base.INVALID_NODE)
	}
	lbrace := next_tok(p)
	lbrace_start := lbrace.start_bytes
	lbrace_end := p.last_end_bytes
	saved_do := p.allow_trailing_do
	p.allow_trailing_do = true
	p.in_delim_depth += 1
	defer {
		p.in_delim_depth -= 1
		p.allow_trailing_do = saved_do
	}
	mark := scratch_list_mark(&p.scratch)
	last_named_end := lbrace_end
	has_body := false
	for !at(p, .RBrace) && !at(p, .Eof) && !p.depth_exceeded && !p.node_limit_hit {
		if !at(p, .Dot_Dot_Dot) && !is_named_brace_entry(p) {
			has_body = true
			break
		}
		item := parse_brace_named_entry(p)
		_ = scratch_push(p, u32(item))
		last_named_end = p.last_end_bytes
		if eat(p, .Comma) || at(p, .RBrace) || tok_has_newline(peek_tok(p, 0)) {
			continue
		}
		break
	}
	if !has_body {
		_, _ = expect_close_delim(p, .RBrace)
		rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
		scratch_list_pop(&p.scratch, mark)
		if !ok {
			return base.INVALID_NODE
		}
		rec := emit_node(
			p, .Record_Lit, {}, ast.Ast_Data{a = rng.start, b = rng.end},
			make_span(lbrace_start, p.last_end_bytes),
		)
		return emit_record_call_node(p, start, callee, rec, base.INVALID_NODE)
	}
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE
	}
	rec := emit_node(
		p, .Record_Lit, {}, ast.Ast_Data{a = rng.start, b = rng.end},
		make_span(lbrace_start, last_named_end),
	)
	do_node := parse_brace_call_do_block(p)
	if do_node == base.INVALID_NODE {
		return base.INVALID_NODE
	}
	return emit_record_call_node(p, start, callee, rec, do_node)
}

@(private = "file")
parse_postfix_loop :: proc(p: ^Parser, lhs_in: base.Node_Id) -> base.Node_Id {
	lhs := lhs_in
	last_was_record_call := false
	for !p.depth_exceeded {
		tok := peek_tok(p, 0)
		if tok.kind == .Dot {
			lhs = parse_postfix_dot(p, lhs)
			last_was_record_call = false
			continue
		}
		if tok.kind == .LParen && !tok_has_newline(tok) {
			lhs = parse_postfix_call(p, lhs)
			last_was_record_call = false
			continue
		}
		if tok.kind == .LBrace && !tok_has_newline(tok) {
			lhs = parse_postfix_record_call(p, lhs)
			last_was_record_call = true
			continue
		}
		if tok.kind == .LBracket && !tok_has_newline(tok) {
			_ = next_tok(p)
			p.in_delim_depth += 1
			idx_expr := parse_expr_rvalue(p)
			_, _ = expect_close_delim(p, .RBracket)
			p.in_delim_depth -= 1
			sp := make_span(node_span(p, lhs).start_bytes, p.last_end_bytes)
			lhs = emit_node(
				p, .Index_Access, {}, ast.Ast_Data{a = u32(lhs), b = u32(idx_expr)}, sp,
			)
			last_was_record_call = false
			continue
		}
		if tok.kind == .Kw_Do && p.allow_trailing_do && !tok_has_newline(tok) {
			if last_was_record_call {
				emit_error(
					p,
					.E0011_Unexpected_Token,
					tok_span(p, tok),
					"trailing 'do' cannot follow record call; pass a 'do ... end' field inside '{ ... }'",
				)
				break
			}
			db := parse_do_block(p)
			arr := [2]u32{u32(lhs), u32(db)}
			rng, ok := emit_extra_slice(p, arr[:])
			if !ok {
				return base.INVALID_NODE
			}
			sp := make_span(node_span(p, lhs).start_bytes, p.last_end_bytes)
			lhs = emit_node(p, .Call, {.Is_Trailing_Do}, ast.Ast_Data{a = rng.start, b = rng.end}, sp)
			last_was_record_call = false
			continue
		}
		break
	}
	return lhs
}

@(private = "file")
is_cmp_expr :: proc(p: ^Parser, id: base.Node_Id) -> bool {
	if id == base.INVALID_NODE {
		return false
	}
	if ast.ast_get_kind(p.ast_mod, id) != .Binary_Op {
		return false
	}
	op := ast.Op_Kind(ast.ast_get_data(p.ast_mod, id).a)
	return ast.op_kind_is_comparison(op)
}

parse_expr_bp :: proc(p: ^Parser, min_bp: u8) -> base.Node_Id {
	if !enter_depth(p, cur_span(p)) {
		return emit_error_node(p, cur_span(p))
	}
	defer leave_depth(p)
	lhs := parse_prefix(p)
	lhs = parse_postfix_loop(p, lhs)
	for !p.depth_exceeded {
		op_tok := peek_tok(p, 0)
		info := get_infix_info(op_tok.kind)
		if !info.valid || info.l_bp < min_bp {
			break
		}
		if tok_has_newline(op_tok) && !info.continues_nl {
			break
		}
		if ast.op_kind_is_comparison(info.op) && is_cmp_expr(p, lhs) {
			emit_error(
				p, .E0011_Unexpected_Token, tok_span(p, op_tok), "comparisons cannot be chained",
			)
		}
		if info.is_range && lhs != base.INVALID_NODE &&
		   ast.ast_get_kind(p.ast_mod, lhs) == .Range_Expr {
			emit_error(p, .E0011_Unexpected_Token, tok_span(p, op_tok), "ranges cannot be chained")
		}
		_ = next_tok(p)
		rhs := parse_expr_bp_rvalue(p, info.r_bp)
		sp := make_span(node_span(p, lhs).start_bytes, p.last_end_bytes)
		if info.is_range {
			flags := ast.Node_Flags{.Is_Inclusive} if info.is_inclusive else {}
			lhs = emit_node(p, .Range_Expr, flags, ast.Ast_Data{a = u32(lhs), b = u32(rhs)}, sp)
		} else {
			pair_idx, ok := emit_extra_pair(p, u32(lhs), u32(rhs))
			if !ok {
				return base.INVALID_NODE
			}
			lhs = emit_node(
				p, .Binary_Op, {}, ast.Ast_Data{a = u32(info.op), b = pair_idx}, sp,
			)
		}
	}
	return lhs
}

parse_expr_bp_rvalue :: proc(p: ^Parser, min_bp: u8) -> base.Node_Id {
	saved := p.in_lhs_cover
	p.in_lhs_cover = false
	defer p.in_lhs_cover = saved
	return parse_expr_bp(p, min_bp)
}

parse_expr_rvalue :: proc(p: ^Parser) -> base.Node_Id {
	saved_lhs := p.in_lhs_cover
	saved_do := p.allow_trailing_do
	p.in_lhs_cover = false
	p.allow_trailing_do = true
	defer {
		p.in_lhs_cover = saved_lhs
		p.allow_trailing_do = saved_do
	}
	return parse_expr_bp(p, 0)
}

parse_expr_no_do :: proc(p: ^Parser) -> base.Node_Id {
	saved_lhs := p.in_lhs_cover
	saved_do := p.allow_trailing_do
	p.in_lhs_cover = false
	p.allow_trailing_do = false
	defer {
		p.in_lhs_cover = saved_lhs
		p.allow_trailing_do = saved_do
	}
	return parse_expr_bp(p, 0)
}

parse_expr_with_cover :: proc(p: ^Parser, allow_lhs: bool) -> base.Node_Id {
	saved_lhs := p.in_lhs_cover
	p.in_lhs_cover = allow_lhs
	defer p.in_lhs_cover = saved_lhs
	return parse_expr_bp(p, 0)
}
