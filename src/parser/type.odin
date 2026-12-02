package parser

import "exp:ast"
import "exp:base"
import "exp:lexer"

is_gt_split_kind :: proc(kind: lexer.Token_Kind) -> bool {
	return kind == .Gt || kind == .Shr || kind == .Ushr || kind == .Gt_Eq
}

consume_type_gt :: proc(p: ^Parser) -> (lexer.Stream_Token, bool) {
	tok, ok := lexer.lexer_split_head_gt(&p.lx)
	if ok {
		sp := tok_span(p, tok)
		p.last_end_bytes = sp.end_bytes
		return tok, true
	}
	if !p.depth_exceeded {
		emit_error(p, .E0017_Expected_Closing_Delimiter, cur_span(p), "expected '>' to close type args")
	}
	return lexer.Stream_Token{}, false
}

parse_type_params :: proc(p: ^Parser) -> u32 {
	if !eat(p, .Lt) {
		return 0
	}
	count: u32 = 0
	for !is_gt_split_kind(peek_tok(p, 0).kind) && !at(p, .Eof) && !p.depth_exceeded {
		tok := peek_tok(p, 0)
		if tok.kind == .Ident_Lower || tok.kind == .Ident_Upper {
			_ = next_tok(p)
			sym := lexer.get_token_str_id(tok)
			tp := emit_node(p, .Type_Param, {}, ast.Ast_Data{a = u32(sym)}, tok_span(p, tok))
			if tp != base.INVALID_NODE && scratch_push(p, u32(tp)) {
				count += 1
			}
		} else {
			emit_error(p, .E0015_Expected_Identifier, cur_span(p), "expected type parameter name")
			break
		}
		if !eat(p, .Comma) {
			break
		}
	}
	_, _ = consume_type_gt(p)
	return count
}

parse_where_constraints :: proc(p: ^Parser) -> u32 {
	p0 := peek_tok(p, 0)
	if !is_contextual_word(p0, lexer.SYM_WHERE) {
		return 0
	}
	if peek_tok(p, 1).kind != .Ident_Lower || peek_tok(p, 2).kind != .Colon {
		return 0
	}
	_ = next_tok(p)
	count: u32 = 0
	for !at(p, .Eof) && !p.depth_exceeded {
		var_tok, var_ok := expect_tok(
			p, .Ident_Lower, .E0015_Expected_Identifier, "expected type variable in where clause",
		)
		if !var_ok {
			break
		}
		if _, col_ok := expect_tok(
			p, .Colon, .E0011_Unexpected_Token, "expected ':' in where constraint",
		); !col_ok {
			break
		}
		ability_ty := parse_type(p)
		sp := make_span(var_tok.start_bytes, p.last_end_bytes)
		c_node := emit_node(
			p,
			.Ty_Constraint,
			{},
			ast.Ast_Data{a = u32(lexer.get_token_str_id(var_tok)), b = u32(ability_ty)},
			sp,
		)
		if c_node != base.INVALID_NODE && scratch_push(p, u32(c_node)) {
			count += 1
		}
		if !eat(p, .Comma) {
			break
		}
	}
	return count
}

@(private = "file")
parse_ctor_ref_node :: proc(p: ^Parser) -> base.Node_Id {
	first := peek_tok(p, 0)
	if first.kind != .Ident_Upper {
		emit_error(p, .E0014_Expected_Type, cur_span(p), "expected constructor name")
		return emit_error_node(p, cur_span(p))
	}
	_ = next_tok(p)
	if peek_tok(p, 0).kind != .Dot || peek_tok(p, 1).kind != .Ident_Upper {
		return emit_node(
			p,
			.Ident_Upper,
			{},
			ast.Ast_Data{a = u32(lexer.get_token_str_id(first))},
			tok_span(p, first),
		)
	}
	mark := scratch_list_mark(&p.scratch)
	_ = scratch_push(p, u32(lexer.get_token_str_id(first)))
	for peek_tok(p, 0).kind == .Dot && peek_tok(p, 1).kind == .Ident_Upper {
		_ = next_tok(p)
		seg := next_tok(p)
		_ = scratch_push(p, u32(lexer.get_token_str_id(seg)))
	}
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE
	}
	sp := make_span(first.start_bytes, p.last_end_bytes)
	return emit_node(p, .Path_Expr, {}, ast.Ast_Data{a = rng.start, b = rng.end}, sp)
}

@(private = "file")
parse_type_path_head :: proc(p: ^Parser) -> (base.Node_Id, u32) {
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
	path_node := emit_node(
		p, .Path_Expr, {}, ast.Ast_Data{a = rng.start, b = rng.end}, make_span(start, p.last_end_bytes),
	)
	return path_node, start
}

@(private = "file")
parse_type_arg :: proc(p: ^Parser) -> base.Node_Id {
	first := parse_type(p)
	if !at(p, .Pipe) {
		return first
	}
	start := node_span(p, first).start_bytes
	mark := scratch_list_mark(&p.scratch)
	_ = scratch_push(p, u32(first))
	for eat(p, .Pipe) && !p.depth_exceeded {
		member := parse_type(p)
		_ = scratch_push(p, u32(member))
	}
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE
	}
	return emit_node(
		p,
		.Ty_Error_Union,
		{},
		ast.Ast_Data{a = rng.start, b = rng.end},
		make_span(start, p.last_end_bytes),
	)
}

@(private = "file")
parse_type_fail_set :: proc(p: ^Parser, base_ty: base.Node_Id, start: u32) -> base.Node_Id {
	_ = next_tok(p)
	mark := scratch_list_mark(&p.scratch)
	_ = scratch_push(p, u32(base_ty))
	for !at(p, .RBracket) && !at(p, .Eof) && !p.depth_exceeded {
		ctor := parse_ctor_ref_node(p)
		_ = scratch_push(p, u32(ctor))
		if !eat(p, .Pipe) {
			break
		}
	}
	_, _ = expect_close_delim(p, .RBracket)
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE
	}
	return emit_node(
		p, .Ty_Fail_Set, {}, ast.Ast_Data{a = rng.start, b = rng.end}, make_span(start, p.last_end_bytes),
	)
}

@(private = "file")
parse_type_named :: proc(p: ^Parser) -> base.Node_Id {
	path_node, start := parse_type_path_head(p)
	mark := scratch_list_mark(&p.scratch)
	_ = scratch_push(p, u32(path_node))
	if eat(p, .Lt) {
		for !is_gt_split_kind(peek_tok(p, 0).kind) && !at(p, .Eof) && !p.depth_exceeded {
			arg := parse_type_arg(p)
			_ = scratch_push(p, u32(arg))
			if !eat(p, .Comma) {
				break
			}
		}
		_, _ = consume_type_gt(p)
	}
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE
	}
	ty_named := emit_node(
		p, .Ty_Named, {}, ast.Ast_Data{a = rng.start, b = rng.end}, make_span(start, p.last_end_bytes),
	)
	if !tok_has_newline(peek_tok(p, 0)) && at(p, .LBracket) {
		return parse_type_fail_set(p, ty_named, start)
	}
	return ty_named
}

@(private = "file")
parse_ty_record_field :: proc(p: ^Parser) -> (base.Node_Id, bool) {
	field_tok := peek_tok(p, 0)
	if !lexer.is_field_name_token(field_tok.kind) {
		emit_error(p, .E0015_Expected_Identifier, cur_span(p), "expected record field name")
		return base.INVALID_NODE, false
	}
	_ = next_tok(p)
	if _, ok := expect_tok(
		p, .Colon, .E0011_Unexpected_Token, "expected ':' after record field name",
	); !ok {
		return base.INVALID_NODE, false
	}
	ft := parse_type(p)
	if !tok_has_newline(peek_tok(p, 0)) && eat(p, .Eq) {
		def_expr := parse_expr_rvalue(p)
		pair_idx, pok := emit_extra_pair(p, u32(ft), u32(def_expr))
		if !pok {
			return base.INVALID_NODE, false
		}
		return emit_node(
			p,
			.Field_Decl,
			{},
			ast.Ast_Data{a = u32(lexer.get_token_str_id(field_tok)), b = pair_idx},
			make_span(field_tok.start_bytes, p.last_end_bytes),
		), true
	}
	return emit_node(
		p,
		.Ty_Record_Field,
		{},
		ast.Ast_Data{a = u32(lexer.get_token_str_id(field_tok)), b = u32(ft)},
		make_span(field_tok.start_bytes, p.last_end_bytes),
	), true
}

@(private = "file")
parse_type_record :: proc(p: ^Parser) -> base.Node_Id {
	lbrace := next_tok(p)
	start := lbrace.start_bytes
	p.in_delim_depth += 1
	defer p.in_delim_depth -= 1
	mark := scratch_list_mark(&p.scratch)
	_ = scratch_push(p, u32(base.INVALID_NODE))
	for !at(p, .RBrace) && !at(p, .Pipe) && !at(p, .Eof) && !p.depth_exceeded {
		f_node, ok := parse_ty_record_field(p)
		if !ok {
			break
		}
		_ = scratch_push(p, u32(f_node))
		if !eat(p, .Comma) && !tok_has_newline(peek_tok(p, 0)) {
			break
		}
	}
	if eat(p, .Pipe) {
		tail_tok, tail_ok := expect_tok(
			p, .Ident_Lower, .E0015_Expected_Identifier, "expected row variable after '|'",
		)
		if tail_ok {
			tail := emit_node(
				p,
				.Ty_Var,
				{},
				ast.Ast_Data{a = u32(lexer.get_token_str_id(tail_tok))},
				tok_span(p, tail_tok),
			)
			p.scratch.data[mark] = u32(tail)
		}
	}
	_, _ = expect_close_delim(p, .RBrace)
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE
	}
	return emit_node(
		p, .Ty_Record, {}, ast.Ast_Data{a = rng.start, b = rng.end}, make_span(start, p.last_end_bytes),
	)
}

@(private = "file")
parse_type_fn_tail :: proc(
	p: ^Parser,
	start: u32,
	param_mark: u32,
) -> base.Node_Id {
	ret_ty := parse_type(p)
	eff_row := base.INVALID_NODE
	if eat(p, .Bang) {
		eff_row = parse_effect_row(p)
	}
	p.scratch.data[param_mark] = u32(ret_ty)
	p.scratch.data[param_mark + 1] = u32(eff_row)
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, param_mark))
	scratch_list_pop(&p.scratch, param_mark)
	if !ok {
		return base.INVALID_NODE
	}
	return emit_node(
		p, .Ty_Fn, {}, ast.Ast_Data{a = rng.start, b = rng.end}, make_span(start, p.last_end_bytes),
	)
}

@(private = "file")
parse_type_paren_cover :: proc(p: ^Parser) -> base.Node_Id {
	lparen := next_tok(p)
	start := lparen.start_bytes
	mark := scratch_list_mark(&p.scratch)
	_ = scratch_push(p, u32(base.INVALID_NODE))
	_ = scratch_push(p, u32(base.INVALID_NODE))
	item_count: u32 = 0
	for !at(p, .RParen) && !at(p, .Eof) && !p.depth_exceeded {
		item := parse_type(p)
		if scratch_push(p, u32(item)) {
			item_count += 1
		}
		if !eat(p, .Comma) {
			break
		}
	}
	_, _ = expect_close_delim(p, .RParen)
	if eat(p, .Arrow) {
		return parse_type_fn_tail(p, start, mark)
	}
	if item_count == 0 {
		scratch_list_pop(&p.scratch, mark)
		return emit_node(p, .Ty_Unit, {}, {}, make_span(start, p.last_end_bytes))
	}
	if item_count == 1 {
		inner := base.Node_Id(p.scratch.data[mark + 2])
		scratch_list_pop(&p.scratch, mark)
		return inner
	}
	items := scratch_list_slice(&p.scratch, mark + 2)
	rng, ok := emit_extra_slice(p, items)
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE
	}
	return emit_node(
		p, .Ty_Tuple, {}, ast.Ast_Data{a = rng.start, b = rng.end}, make_span(start, p.last_end_bytes),
	)
}

parse_effect_row :: proc(p: ^Parser) -> base.Node_Id {
	if !enter_depth(p, cur_span(p)) {
		return emit_error_node(p, cur_span(p))
	}
	defer leave_depth(p)
	tok := peek_tok(p, 0)
	if tok.kind == .Ident_Lower {
		_ = next_tok(p)
		tv := emit_node(
			p,
			.Ty_Var,
			{},
			ast.Ast_Data{a = u32(lexer.get_token_str_id(tok))},
			tok_span(p, tok),
		)
		arr := [1]u32{u32(tv)}
		rng, ok := emit_extra_slice(p, arr[:])
		if !ok {
			return base.INVALID_NODE
		}
		sp := tok_span(p, tok)
		return emit_node(p, .Ty_Effect_Row, {}, ast.Ast_Data{a = rng.start, b = rng.end}, sp)
	}
	lbrace, lb_ok := expect_tok(p, .LBrace, .E0014_Expected_Type, "expected '{' or row var after '!'")
	if !lb_ok {
		return emit_error_node(p, cur_span(p))
	}
	start := lbrace.start_bytes
	mark := scratch_list_mark(&p.scratch)
	_ = scratch_push(p, u32(base.INVALID_NODE))
	for !at(p, .RBrace) && !at(p, .Pipe) && !at(p, .Eof) && !p.depth_exceeded {
		eff_ty := parse_type(p)
		is_lin := eat(p, .Sup_One)
		flags := ast.Node_Flags{.Is_Linear_One} if is_lin else ast.Node_Flags{}
		e_sp := make_span(node_span(p, eff_ty).start_bytes, p.last_end_bytes)
		entry := emit_node(p, .Ty_Effect_Entry, flags, ast.Ast_Data{a = u32(eff_ty)}, e_sp)
		_ = scratch_push(p, u32(entry))
		if !eat(p, .Comma) {
			break
		}
	}
	if eat(p, .Pipe) {
		tail_tok, tail_ok := expect_tok(
			p, .Ident_Lower, .E0015_Expected_Identifier, "expected row variable after '|'",
		)
		if tail_ok {
			tail := emit_node(
				p,
				.Ty_Var,
				{},
				ast.Ast_Data{a = u32(lexer.get_token_str_id(tail_tok))},
				tok_span(p, tail_tok),
			)
			p.scratch.data[mark] = u32(tail)
		}
	}
	_, _ = expect_close_delim(p, .RBrace)
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE
	}
	return emit_node(
		p,
		.Ty_Effect_Row,
		{},
		ast.Ast_Data{a = rng.start, b = rng.end},
		make_span(start, p.last_end_bytes),
	)
}

parse_type :: proc(p: ^Parser) -> base.Node_Id {
	if !enter_depth(p, cur_span(p)) {
		return emit_error_node(p, cur_span(p))
	}
	defer leave_depth(p)
	tok := peek_tok(p, 0)
	if tok.kind == .LParen {
		return parse_type_paren_cover(p)
	}
	if tok.kind == .LBrace {
		return parse_type_record(p)
	}
	if tok.kind == .Ident_Upper {
		return parse_type_named(p)
	}
	if tok.kind == .Ident_Lower {
		if peek_tok(p, 1).kind == .Dot && peek_tok(p, 2).kind == .Ident_Upper {
			return parse_type_named(p)
		}
		_ = next_tok(p)
		return emit_node(
			p,
			.Ty_Var,
			{},
			ast.Ast_Data{a = u32(lexer.get_token_str_id(tok))},
			tok_span(p, tok),
		)
	}
	emit_error(p, .E0014_Expected_Type, cur_span(p), "expected type expression")
	return emit_error_node(p, cur_span(p))
}
