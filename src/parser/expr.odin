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
parse_postfix_record_call :: proc(p: ^Parser, callee: base.Node_Id) -> base.Node_Id {
	start := node_span(p, callee).start_bytes
	saved_lhs := p.in_lhs_cover
	p.in_lhs_cover = saved_lhs && is_ctor_callee_node(p, callee)
	rec := parse_record_lit(p)
	p.in_lhs_cover = saved_lhs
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
