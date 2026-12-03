package parser

import "exp:ast"
import "exp:base"
import "exp:lexer"

Block_Stop :: enum u8 {
	End,
	End_Or_Else,
	With,
	Match_Arm,
	Handle_Clause,
	Delim,
	Handler_Init,
}

@(private = "file")
is_expr_terminator :: proc(kind: lexer.Token_Kind) -> bool {
	switch kind {
	case .Eof, .Kw_End, .Kw_Else, .Kw_Then, .Kw_With, .RParen, .RBracket, .RBrace, .Comma:
		return true
	case .Invalid, .Kw_Fn, .Kw_Do, .Kw_If, .Kw_Match, .Kw_Type, .Kw_Struct, .Kw_Enum, .Kw_Trait,
		.Kw_Effect, .Kw_Handler, .Kw_Handle, .Kw_Use, .Kw_For, .Kw_In, .Kw_While, .Kw_Loop,
		.Kw_Break, .Kw_Continue, .Kw_Return, .Kw_Defer, .Kw_Import, .Kw_Export, .Kw_True,
		.Kw_False, .Kw_And, .Kw_Or, .Kw_Not, .Ident_Lower, .Ident_Upper, .Wildcard, .Int_Lit,
		.Float_Lit, .String_Lit, .Raw_String_Lit, .String_Start, .String_Mid, .String_End,
		.Fmt_Spec, .LParen, .LBracket, .LBrace, .Colon, .Dot, .Dot_Dot, .Dot_Dot_Eq,
		.Dot_Dot_Dot, .Arrow, .Fat_Arrow, .Eq, .Eq_Eq, .Bang_Eq, .Lt, .Lt_Eq, .Gt, .Gt_Eq, .Bang,
		.Hash, .Plus, .Minus, .Star, .Slash, .Percent, .Plus_Percent, .Minus_Percent,
		.Star_Percent, .Plus_Plus, .Pipe, .Caret, .Amp, .Tilde, .Shl, .Shr, .Ushr, .Sup_One:
		return false
	}
	unreachable()
}

@(private = "file")
should_stop_block :: proc(p: ^Parser, stop: Block_Stop, stmt_count: u32) -> bool {
	k := peek_tok(p, 0).kind
	if k == .Eof || p.depth_exceeded || p.node_limit_hit {
		return true
	}
	switch stop {
	case .End:
		return k == .Kw_End
	case .End_Or_Else:
		return k == .Kw_End || k == .Kw_Else
	case .With:
		return k == .Kw_With || k == .Kw_End
	case .Match_Arm:
		if k == .Kw_End {
			return true
		}
		return stmt_count > 0 && peek_is_match_arm_start(p)
	case .Handle_Clause:
		return k == .Kw_End || peek_is_inline_clause_start(p)
	case .Delim:
		return k == .RParen || k == .RBracket || k == .RBrace || k == .Comma
	case .Handler_Init:
		return k == .Kw_Fn || k == .Kw_End
	}
	unreachable()
}

parse_block :: proc(p: ^Parser, stop: Block_Stop) -> base.Node_Id {
	if !enter_depth(p, cur_span(p)) {
		return emit_error_node(p, cur_span(p))
	}
	defer leave_depth(p)
	start := cur_span(p).start_bytes
	mark := scratch_list_mark(&p.scratch)
	count: u32 = 0
	for !should_stop_block(p, stop, count) {
		before := peek_tok(p, 0)
		stmt := parse_stmt(p)
		if stmt != base.INVALID_NODE && scratch_push(p, u32(stmt)) {
			count += 1
		}
		after := peek_tok(p, 0)
		if after.kind != .Eof && after.start_bytes == before.start_bytes &&
		   after.kind == before.kind {
			_ = next_tok(p)
		}
	}
	end := p.last_end_bytes if count > 0 else start
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE
	}
	return emit_node(p, .Block, {}, ast.Ast_Data{a = rng.start, b = rng.end}, make_span(start, end))
}

parse_delim_block :: proc(p: ^Parser) -> base.Node_Id {
	return parse_block(p, .Delim)
}

@(private = "file")
scan_use_bind_pat_end :: proc(p: ^Parser, start: u32) -> (u32, bool) {
	lim := lexer.MAX_LOOKAHEAD_TOKENS - 2
	if start >= lim {
		return start, false
	}
	t0 := peek_tok(p, start)
	if t0.kind == .Ident_Lower || t0.kind == .Wildcard {
		return start + 1, true
	}
	if t0.kind == .Ident_Upper {
		nxt := peek_tok(p, start + 1)
		if nxt.kind == .LParen {
			return scan_delimited_pat_end(p, start + 1, .LParen, .RParen)
		}
		if nxt.kind == .LBrace && !tok_has_newline(nxt) {
			return scan_delimited_pat_end(p, start + 1, .LBrace, .RBrace)
		}
		return start + 1, true
	}
	if t0.kind == .LParen {
		return scan_delimited_pat_end(p, start, .LParen, .RParen)
	}
	if t0.kind == .LBrace {
		return scan_delimited_pat_end(p, start, .LBrace, .RBrace)
	}
	return start, false
}

@(private = "file")
scan_delimited_pat_end :: proc(
	p: ^Parser,
	start: u32,
	open_k, close_k: lexer.Token_Kind,
) -> (u32, bool) {
	lim := lexer.MAX_LOOKAHEAD_TOKENS - 2
	depth: u32 = 1
	idx := start + 1
	for idx < lim && depth > 0 {
		k := peek_tok(p, idx).kind
		if k == .Eof {
			return idx, false
		}
		if k == open_k {
			depth += 1
		} else if k == close_k {
			depth -= 1
		}
		idx += 1
	}
	return idx, depth == 0
}

@(private = "file")
peek_is_use_bind :: proc(p: ^Parser) -> bool {
	lim := lexer.MAX_LOOKAHEAD_TOKENS - 2
	idx, ok := scan_use_bind_pat_end(p, 0)
	for ok && idx < lim {
		t := peek_tok(p, idx)
		if t.kind == .Eq && !tok_has_newline(t) {
			return true
		}
		if t.kind != .Comma {
			return false
		}
		idx, ok = scan_use_bind_pat_end(p, idx + 1)
	}
	return false
}

@(private = "file")
parse_handle_block_items :: proc(p: ^Parser) {
	for !at(p, .Kw_End) && !at(p, .Eof) && !p.depth_exceeded && !p.node_limit_hit {
		before := peek_tok(p, 0)
		item: base.Node_Id
		if at(p, .Kw_Fn) {
			emit_error(
				p,
				.E0011_Unexpected_Token,
				cur_span(p),
				"inline handle clauses use 'Effect.op(...) => ...' or 'fail(...) => ...'",
			)
			item = parse_handler_clause(p)
		} else if peek_is_inline_clause_start(p) {
			item = parse_inline_handler_clause(p, false)
		} else {
			item = parse_expr_rvalue(p)
		}
		_ = scratch_push(p, u32(item))
		_ = eat(p, .Comma)
		after := peek_tok(p, 0)
		if after.kind != .Eof && after.start_bytes == before.start_bytes &&
		   after.kind == before.kind {
			_ = next_tok(p)
		}
	}
	_, _ = expect_end(p)
}

@(private = "file")
parse_use_handle :: proc(p: ^Parser, start: u32) -> base.Node_Id {
	_ = next_tok(p)
	mark := scratch_list_mark(&p.scratch)
	flags := ast.Node_Flags{}
	if tok_has_newline(peek_tok(p, 0)) {
		parse_handle_block_items(p)
	} else {
		flags += {.Is_Single_Line}
		if at(p, .Kw_Fn) {
			emit_error(
				p,
				.E0011_Unexpected_Token,
				cur_span(p),
				"inline handle clauses use 'Effect.op(...) => ...' or 'fail(...) => ...'",
			)
			_ = scratch_push(p, u32(parse_handler_clause(p)))
		} else if peek_is_inline_clause_start(p) {
			_ = scratch_push(p, u32(parse_inline_handler_clause(p, true)))
		} else {
			for !at(p, .Eof) && !p.depth_exceeded {
				expr := parse_expr_rvalue(p)
				_ = scratch_push(p, u32(expr))
				if !eat(p, .Comma) || at(p, .Kw_End) || at(p, .Eof) {
					break
				}
			}
		}
	}
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE
	}
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .Use_Handle, flags, ast.Ast_Data{a = rng.start, b = rng.end}, sp)
}

@(private = "file")
parse_use_stmt :: proc(p: ^Parser) -> base.Node_Id {
	use_tok := next_tok(p)
	start := use_tok.start_bytes
	if at(p, .Kw_Handle) {
		return parse_use_handle(p, start)
	}
	if peek_is_use_bind(p) {
		mark := scratch_list_mark(&p.scratch)
		_ = scratch_push(p, u32(base.INVALID_NODE))
		for !at(p, .Eq) && !at(p, .Eof) && !p.depth_exceeded {
			pat := parse_pattern(p)
			_ = scratch_push(p, u32(pat))
			if !eat(p, .Comma) {
				break
			}
		}
		_, _ = expect_tok(p, .Eq, .E0011_Unexpected_Token, "expected '=' in use binding")
		rhs := parse_expr_rvalue(p)
		p.scratch.data[mark] = u32(rhs)
		rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
		scratch_list_pop(&p.scratch, mark)
		if !ok {
			return base.INVALID_NODE
		}
		sp := make_span(start, p.last_end_bytes)
		return emit_node(p, .Use_Bind, {}, ast.Ast_Data{a = rng.start, b = rng.end}, sp)
	}
	expr := parse_expr_rvalue(p)
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .Use_Expr, {}, ast.Ast_Data{a = u32(expr)}, sp)
}

@(private = "file")
parse_defer_stmt :: proc(p: ^Parser) -> base.Node_Id {
	def_tok := next_tok(p)
	start := def_tok.start_bytes
	body: base.Node_Id
	if at(p, .Kw_Do) {
		_ = next_tok(p)
		body = parse_block(p, .End)
		_, _ = expect_end(p)
	} else {
		body = parse_expr_rvalue(p)
	}
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .Defer_Stmt, {}, ast.Ast_Data{a = u32(body)}, sp)
}

@(private = "file")
is_direct_assign_lhs :: proc(p: ^Parser, id: base.Node_Id) -> bool {
	if id == base.INVALID_NODE {
		return false
	}
	k := ast.ast_get_kind(p.ast_mod, id)
	return k == .Ident_Lower || k == .Field_Access || k == .Index_Access
}

parse_stmt :: proc(p: ^Parser) -> base.Node_Id {
	if at(p, .Kw_Defer) {
		return parse_defer_stmt(p)
	}
	if at(p, .Kw_Use) {
		return parse_use_stmt(p)
	}
	saved_wc := p.has_cover_wildcard
	saved_wc_sp := p.cover_wildcard_span
	saved_kw := p.has_bad_kw_shorthand
	saved_kw_sp := p.bad_kw_shorthand_span
	p.has_cover_wildcard = false
	p.has_bad_kw_shorthand = false
	defer {
		p.has_cover_wildcard = saved_wc
		p.cover_wildcard_span = saved_wc_sp
		p.has_bad_kw_shorthand = saved_kw
		p.bad_kw_shorthand_span = saved_kw_sp
	}
	lhs := parse_expr_with_cover(p, true)
	lhs_start := node_span(p, lhs).start_bytes
	if !tok_has_newline(peek_tok(p, 0)) && eat(p, .Colon) {
		ty := parse_type(p)
		_, _ = expect_tok(p, .Eq, .E0011_Unexpected_Token, "expected '=' after type annotation")
		rhs := parse_expr_rvalue(p)
		if is_direct_assign_lhs(p, lhs) {
			typed := emit_node(
				p,
				.Typed_Expr,
				{},
				ast.Ast_Data{a = u32(lhs), b = u32(ty)},
				make_span(lhs_start, node_span(p, ty).end_bytes),
			)
			sp := make_span(lhs_start, p.last_end_bytes)
			return emit_node(p, .Assign, {}, ast.Ast_Data{a = u32(typed), b = u32(rhs)}, sp)
		}
		pat, _ := convert_expr_to_lhs_pattern(p, lhs)
		typed := emit_node(
			p,
			.Typed_Expr,
			{},
			ast.Ast_Data{a = u32(pat), b = u32(ty)},
			make_span(lhs_start, node_span(p, ty).end_bytes),
		)
		sp := make_span(lhs_start, p.last_end_bytes)
		return emit_node(p, .Bind_Pattern, {}, ast.Ast_Data{a = u32(typed), b = u32(rhs)}, sp)
	}
	if !tok_has_newline(peek_tok(p, 0)) && eat(p, .Eq) {
		rhs := parse_expr_rvalue(p)
		sp := make_span(lhs_start, p.last_end_bytes)
		if is_direct_assign_lhs(p, lhs) {
			return emit_node(p, .Assign, {}, ast.Ast_Data{a = u32(lhs), b = u32(rhs)}, sp)
		}
		pat, _ := convert_expr_to_lhs_pattern(p, lhs)
		return emit_node(p, .Bind_Pattern, {}, ast.Ast_Data{a = u32(pat), b = u32(rhs)}, sp)
	}
	if p.has_cover_wildcard {
		emit_error(p, .E0012_Expected_Expression, p.cover_wildcard_span, "invalid '_' expression")
	}
	if p.has_bad_kw_shorthand {
		emit_error(
			p, .E0012_Expected_Expression, p.bad_kw_shorthand_span, "keyword requires ': value'",
		)
	}
	return lhs
}

parse_if_expr :: proc(p: ^Parser) -> base.Node_Id {
	if_tok := next_tok(p)
	mark := scratch_list_mark(&p.scratch)
	cond := parse_expr_no_do(p)
	_, _ = expect_tok(p, .Kw_Then, .E0011_Unexpected_Token, "expected 'then' after if condition")
	then_b := parse_block(p, .End_Or_Else)
	_ = scratch_push(p, if_tok.start_bytes)
	_ = scratch_push(p, u32(cond))
	_ = scratch_push(p, u32(then_b))
	branch_count: u32 = 1
	for at(p, .Kw_Else) && peek_tok(p, 1).kind == .Kw_If && !p.depth_exceeded {
		_ = next_tok(p)
		elif_tok := next_tok(p)
		e_cond := parse_expr_no_do(p)
		_, _ = expect_tok(p, .Kw_Then, .E0011_Unexpected_Token, "expected 'then' after else if")
		e_then := parse_block(p, .End_Or_Else)
		_ = scratch_push(p, elif_tok.start_bytes)
		_ = scratch_push(p, u32(e_cond))
		_ = scratch_push(p, u32(e_then))
		branch_count += 1
	}
	else_node := base.INVALID_NODE
	if eat(p, .Kw_Else) {
		else_node = parse_block(p, .End)
	}
	_, _ = expect_end(p)
	end_bytes := p.last_end_bytes
	cur_else := else_node
	for i := int(branch_count) - 1; i >= 0; i -= 1 {
		base_idx := mark + u32(i) * 3
		b_start := p.scratch.data[base_idx]
		b_cond := base.Node_Id(p.scratch.data[base_idx + 1])
		b_then := base.Node_Id(p.scratch.data[base_idx + 2])
		pair_idx, ok := emit_extra_pair(p, u32(b_then), u32(cur_else))
		if !ok {
			scratch_list_pop(&p.scratch, mark)
			return base.INVALID_NODE
		}
		flags := ast.Node_Flags{.Has_Else} if cur_else != base.INVALID_NODE else {}
		cur_else = emit_node(
			p, .If_Expr, flags, ast.Ast_Data{a = u32(b_cond), b = pair_idx},
			make_span(b_start, end_bytes),
		)
	}
	scratch_list_pop(&p.scratch, mark)
	return cur_else
}

@(private = "file")
Pat_Scan_Step :: enum u8 {
	Expect_Atom,
	After_Atom,
}

@(private = "file")
scan_pat_ctor_tail :: proc(
	p: ^Parser,
	idx: ^u32,
	delims: []lexer.Token_Kind,
	delim_depth: ^u32,
) -> (Pat_Scan_Step, bool) {
	for peek_tok(p, idx^).kind == .Dot && peek_tok(p, idx^ + 1).kind == .Ident_Upper {
		idx^ += 2
	}
	nxt := peek_tok(p, idx^)
	if nxt.kind == .LParen || (nxt.kind == .LBrace && !tok_has_newline(nxt)) {
		close_k: lexer.Token_Kind = .RParen if nxt.kind == .LParen else .RBrace
		if peek_tok(p, idx^ + 1).kind == close_k {
			idx^ += 2
			return .After_Atom, true
		}
		if delim_depth^ >= u32(len(delims)) {
			return .Expect_Atom, false
		}
		delims[delim_depth^] = close_k
		delim_depth^ += 1
		idx^ += 1
		return .Expect_Atom, true
	}
	return .After_Atom, true
}

@(private = "file")
scan_pat_expect_atom :: proc(
	p: ^Parser,
	idx: ^u32,
	delims: []lexer.Token_Kind,
	delim_depth: ^u32,
) -> (Pat_Scan_Step, bool) {
	t := peek_tok(p, idx^)
	if delim_depth^ > 0 {
		top := delims[delim_depth^ - 1]
		if (top == .RBrace || top == .RParen) && lexer.is_field_name_token(t.kind) {
			if peek_tok(p, idx^ + 1).kind == .Colon {
				idx^ += 2
				return .Expect_Atom, true
			}
			if top == .RBrace && lexer.is_keyword_token(t.kind) {
				nxt := peek_tok(p, idx^ + 1).kind
				if nxt == .Comma || nxt == .RBrace {
					idx^ += 1
					return .After_Atom, true
				}
			}
		}
	}
	if t.kind == .Ident_Lower && peek_tok(p, idx^ + 1).kind == .Dot &&
	   peek_tok(p, idx^ + 2).kind == .Ident_Upper {
		idx^ += 3
		return scan_pat_ctor_tail(p, idx, delims, delim_depth)
	}
	if t.kind == .Ident_Upper {
		idx^ += 1
		return scan_pat_ctor_tail(p, idx, delims, delim_depth)
	}
	return scan_pat_expect_simple(p, t.kind, idx, delims, delim_depth)
}

@(private = "file")
scan_pat_expect_simple :: proc(
	p: ^Parser,
	kind: lexer.Token_Kind,
	idx: ^u32,
	delims: []lexer.Token_Kind,
	delim_depth: ^u32,
) -> (Pat_Scan_Step, bool) {
	if kind == .Wildcard || kind == .Ident_Lower || kind == .Int_Lit || kind == .Float_Lit ||
	   kind == .String_Lit || kind == .Raw_String_Lit || kind == .Kw_True || kind == .Kw_False {
		idx^ += 1
		return .After_Atom, true
	}
	if kind == .Minus {
		nxt := peek_tok(p, idx^ + 1).kind
		if nxt == .Int_Lit || nxt == .Float_Lit {
			idx^ += 2
			return .After_Atom, true
		}
		return .Expect_Atom, false
	}
	if kind == .LParen || kind == .LBracket || kind == .LBrace {
		close_k := lexer.Token_Kind.RParen
		if kind == .LBracket {
			close_k = .RBracket
		} else if kind == .LBrace {
			close_k = .RBrace
		}
		if peek_tok(p, idx^ + 1).kind == close_k {
			idx^ += 2
			return .After_Atom, true
		}
		if delim_depth^ >= u32(len(delims)) {
			return .Expect_Atom, false
		}
		delims[delim_depth^] = close_k
		delim_depth^ += 1
		idx^ += 1
		return .Expect_Atom, true
	}
	if kind == .Dot_Dot_Dot && delim_depth^ > 0 && delims[delim_depth^ - 1] == .RBracket {
		idx^ += 1
		nxt := peek_tok(p, idx^).kind
		if nxt == .Ident_Lower || nxt == .Wildcard {
			idx^ += 1
		}
		return .After_Atom, true
	}
	return .Expect_Atom, false
}

peek_is_match_arm_start :: proc(p: ^Parser) -> bool {
	delims: [base.MAX_NESTING_DEPTH]lexer.Token_Kind
	delim_depth: u32 = 0
	idx: u32 = 0
	state := Pat_Scan_Step.Expect_Atom
	limit := lexer.MAX_LOOKAHEAD_TOKENS - 4
	for idx < limit {
		switch state {
		case .Expect_Atom:
			next_state, ok := scan_pat_expect_atom(p, &idx, delims[:], &delim_depth)
			if !ok {
				return false
			}
			state = next_state
		case .After_Atom:
			t := peek_tok(p, idx)
			if delim_depth == 0 {
				if t.kind == .Pipe {
					idx += 1
					state = .Expect_Atom
					continue
				}
				if t.kind == .Kw_Then {
					return true
				}
				return t.kind == .Kw_If && !tok_has_newline(t)
			}
			expected_close := delims[delim_depth - 1]
			if t.kind == .Pipe {
				idx += 1
				state = .Expect_Atom
				continue
			}
			if t.kind == .Comma {
				idx += 1
				if peek_tok(p, idx).kind == expected_close {
					idx += 1
					delim_depth -= 1
					continue
				}
				state = .Expect_Atom
				continue
			}
			if t.kind == expected_close {
				idx += 1
				delim_depth -= 1
				continue
			}
			return false
		}
	}
	return false
}

parse_match_expr :: proc(p: ^Parser) -> base.Node_Id {
	m_tok := next_tok(p)
	start := m_tok.start_bytes
	if at(p, .Eq) {
		emit_error(p, .E0011_Unexpected_Token, cur_span(p), "unexpected '=' after 'match'")
		return emit_error_node(p, make_span(start, p.last_end_bytes))
	}
	scrutinee := parse_expr_rvalue(p)
	_, _ = expect_tok(p, .Kw_With, .E0011_Unexpected_Token, "expected 'with' in match expression")
	mark := scratch_list_mark(&p.scratch)
	_ = scratch_push(p, u32(scrutinee))
	for !at(p, .Kw_End) && !at(p, .Eof) && !p.depth_exceeded && !p.node_limit_hit {
		before := peek_tok(p, 0)
		arm_start := before.start_bytes
		pat := parse_pattern(p)
		guard := base.INVALID_NODE
		flags := ast.Node_Flags{}
		if eat(p, .Kw_If) {
			guard = parse_expr_no_do(p)
			flags += {.Has_Guard}
		}
		_, _ = expect_tok(p, .Kw_Then, .E0011_Unexpected_Token, "expected 'then' in match arm")
		body := parse_block(p, .Match_Arm)
		pair_idx, ok := emit_extra_pair(p, u32(guard), u32(body))
		if !ok {
			scratch_list_pop(&p.scratch, mark)
			return base.INVALID_NODE
		}
		arm_sp := make_span(arm_start, p.last_end_bytes)
		arm := emit_node(p, .Match_Arm, flags, ast.Ast_Data{a = u32(pat), b = pair_idx}, arm_sp)
		_ = scratch_push(p, u32(arm))
		after := peek_tok(p, 0)
		if after.kind != .Eof && after.start_bytes == before.start_bytes &&
		   after.kind == before.kind {
			_ = next_tok(p)
		}
	}
	_, _ = expect_end(p)
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE
	}
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .Match_Expr, {}, ast.Ast_Data{a = rng.start, b = rng.end}, sp)
}

parse_for_expr :: proc(p: ^Parser) -> base.Node_Id {
	f_tok := next_tok(p)
	start := f_tok.start_bytes
	pat := parse_pattern(p)
	_, _ = expect_tok(p, .Kw_In, .E0011_Unexpected_Token, "expected 'in' in for loop")
	iter := parse_expr_no_do(p)
	_, _ = expect_tok(p, .Kw_Do, .E0011_Unexpected_Token, "expected 'do' in for loop")
	body := parse_block(p, .End)
	_, _ = expect_end(p)
	pair_idx, ok := emit_extra_pair(p, u32(iter), u32(body))
	if !ok {
		return base.INVALID_NODE
	}
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .For_Expr, {}, ast.Ast_Data{a = u32(pat), b = pair_idx}, sp)
}

parse_while_expr :: proc(p: ^Parser) -> base.Node_Id {
	w_tok := next_tok(p)
	start := w_tok.start_bytes
	cond := parse_expr_no_do(p)
	_, _ = expect_tok(p, .Kw_Do, .E0011_Unexpected_Token, "expected 'do' in while loop")
	body := parse_block(p, .End)
	_, _ = expect_end(p)
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .While_Expr, {}, ast.Ast_Data{a = u32(cond), b = u32(body)}, sp)
}

parse_loop_expr :: proc(p: ^Parser) -> base.Node_Id {
	l_tok := next_tok(p)
	start := l_tok.start_bytes
	_, _ = expect_tok(p, .Kw_Do, .E0011_Unexpected_Token, "expected 'do' after 'loop'")
	body := parse_block(p, .End)
	_, _ = expect_end(p)
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .Loop_Expr, {}, ast.Ast_Data{a = u32(body)}, sp)
}

parse_return_stmt :: proc(p: ^Parser) -> base.Node_Id {
	r_tok := next_tok(p)
	start := r_tok.start_bytes
	val := base.INVALID_NODE
	nxt := peek_tok(p, 0)
	if !tok_has_newline(nxt) && !is_expr_terminator(nxt.kind) {
		val = parse_expr_rvalue(p)
	}
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .Return_Stmt, {}, ast.Ast_Data{a = u32(val)}, sp)
}

parse_do_block :: proc(p: ^Parser) -> base.Node_Id {
	do_tok := next_tok(p)
	start := do_tok.start_bytes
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
	mark := scratch_list_mark(&p.scratch)
	_ = scratch_push(p, u32(base.INVALID_NODE))
	if eat(p, .Pipe) {
		for !at(p, .Pipe) && !at(p, .Eof) && !p.depth_exceeded {
			ptok := peek_tok(p, 0)
			if ptok.kind != .Ident_Lower && ptok.kind != .Wildcard {
				emit_error(p, .E0015_Expected_Identifier, cur_span(p), "expected do parameter")
				break
			}
			_ = next_tok(p)
			ty := base.INVALID_NODE
			if eat(p, .Colon) {
				ty = parse_type(p)
			}
			psp := make_span(ptok.start_bytes, p.last_end_bytes)
			pn := emit_node(
				p, .Param, {}, ast.Ast_Data{a = u32(lexer.get_token_str_id(ptok)), b = u32(ty)}, psp,
			)
			_ = scratch_push(p, u32(pn))
			if !eat(p, .Comma) {
				break
			}
		}
		_, _ = expect_tok(p, .Pipe, .E0017_Expected_Closing_Delimiter, "expected '|' after params")
	}
	body := parse_block(p, .End)
	_, _ = expect_end(p)
	p.scratch.data[mark] = u32(body)
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE
	}
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .Do_Block, {}, ast.Ast_Data{a = rng.start, b = rng.end}, sp)
}

@(private = "file")
scan_balanced_paren :: proc(p: ^Parser, idx: ^u32) -> bool {
	open := peek_tok(p, idx^)
	if open.kind != .LParen || tok_has_newline(open) {
		return false
	}
	idx^ += 1
	depth: u32 = 1
	limit := lexer.MAX_LOOKAHEAD_TOKENS - 4
	for idx^ < limit && depth > 0 {
		k := peek_tok(p, idx^).kind
		if k == .Eof {
			return false
		}
		if k == .LParen || k == .LBracket || k == .LBrace {
			depth += 1
		} else if k == .RParen || k == .RBracket || k == .RBrace {
			depth -= 1
		}
		idx^ += 1
	}
	return depth == 0
}

@(private = "file")
scan_clause_guard_to_arrow :: proc(p: ^Parser, idx: ^u32) -> (bool, bool) {
	depth: u32 = 0
	nested_blocks: u32 = 0
	limit := lexer.MAX_LOOKAHEAD_TOKENS - 4
	for idx^ < limit {
		t := peek_tok(p, idx^)
		k := t.kind
		if k == .Eof {
			return false, false
		}
		if k == .LParen || k == .LBracket || k == .LBrace {
			depth += 1
		} else if k == .RParen || k == .RBracket || k == .RBrace {
			if depth == 0 {
				return false, false
			}
			depth -= 1
		} else if depth == 0 {
			if k == .Kw_If || k == .Kw_Match || k == .Kw_Do || k == .Kw_For || k == .Kw_While ||
			   k == .Kw_Loop {
				nested_blocks += 1
			} else if k == .Kw_End {
				if nested_blocks == 0 {
					return false, false
				}
				nested_blocks -= 1
			} else if nested_blocks == 0 {
				if k == .Fat_Arrow {
					return true, true
				}
				if k == .Kw_With {
					return false, true
				}
				if k == .Kw_Then {
					return false, false
				}
			}
		}
		idx^ += 1
	}
	return false, false
}

peek_is_inline_clause_start :: proc(p: ^Parser) -> bool {
	t0 := peek_tok(p, 0)
	t1 := peek_tok(p, 1)
	t2 := peek_tok(p, 2)
	idx: u32 = 0
	is_val := false
	if t0.kind == .Ident_Upper && t1.kind == .Dot && lexer.is_field_name_token(t2.kind) {
		idx = 3
	} else if is_contextual_word(t0, lexer.SYM_FAIL) {
		idx = 1
	} else if is_contextual_word(t0, lexer.SYM_VALUE) {
		idx = 1
		is_val = true
	} else {
		return false
	}
	if !scan_balanced_paren(p, &idx) {
		return false
	}
	if !is_val {
		nt := peek_tok(p, idx)
		if nt.kind == .Kw_If && !tok_has_newline(nt) {
			idx += 1
			arr, ok := scan_clause_guard_to_arrow(p, &idx)
			if !ok {
				return false
			}
			if arr {
				return true
			}
		}
		wt := peek_tok(p, idx)
		if wt.kind == .Kw_With && !tok_has_newline(wt) {
			rt := peek_tok(p, idx + 1)
			if rt.kind != .Ident_Lower || tok_has_newline(rt) {
				return false
			}
			idx += 2
		}
	}
	at_tok := peek_tok(p, idx)
	return at_tok.kind == .Fat_Arrow && !tok_has_newline(at_tok)
}

@(private = "file")
parse_clause_single_expr :: proc(p: ^Parser) -> base.Node_Id {
	saved_lhs := p.in_lhs_cover
	p.in_lhs_cover = false
	defer p.in_lhs_cover = saved_lhs
	return parse_expr_bp(p, 1)
}

@(private = "file")
wrap_single_expr_block :: proc(p: ^Parser, expr: base.Node_Id) -> base.Node_Id {
	esp := node_span(p, expr)
	arr := [1]u32{u32(expr)}
	rng, ok := emit_extra_slice(p, arr[:])
	if !ok {
		return base.INVALID_NODE
	}
	return emit_node(p, .Block, {}, ast.Ast_Data{a = rng.start, b = rng.end}, esp)
}

@(private = "file")
parse_inline_arrow_body :: proc(p: ^Parser, single_line: bool) -> (base.Node_Id, ast.Node_Flags) {
	if !single_line && tok_has_newline(peek_tok(p, 0)) {
		return parse_block(p, .Handle_Clause), {}
	}
	return wrap_single_expr_block(p, parse_clause_single_expr(p)), {.Is_Single_Line}
}

@(private = "file")
parse_named_clause_body :: proc(p: ^Parser) -> (base.Node_Id, ast.Node_Flags) {
	if !tok_has_newline(peek_tok(p, 0)) && eat(p, .Fat_Arrow) {
		return wrap_single_expr_block(p, parse_clause_single_expr(p)), {.Is_Single_Line}
	}
	if tok_has_newline(peek_tok(p, 0)) {
		body := parse_block(p, .End)
		_, _ = expect_end(p)
		return body, {}
	}
	body := wrap_single_expr_block(p, parse_expr_rvalue(p))
	nxt := peek_tok(p, 0)
	if nxt.kind == .Kw_End && !tok_has_newline(nxt) {
		_ = next_tok(p)
	} else if tok_has_newline(nxt) && (nxt.kind == .Kw_Fn || nxt.kind == .Kw_End) {
		return body, {.Is_Single_Line}
	} else if nxt.kind != .Eof {
		emit_error(p, .E0016_Expected_End_Keyword, cur_span(p), "expected 'end' to close clause")
	}
	return body, {.Is_Single_Line}
}

@(private = "file")
parse_clause_pats_and_mods :: proc(p: ^Parser, mark: u32) -> ast.Node_Flags {
	if eat(p, .LParen) {
		for !at(p, .RParen) && !at(p, .Eof) && !p.depth_exceeded {
			pat := parse_pattern(p)
			_ = scratch_push(p, u32(pat))
			if !eat(p, .Comma) {
				break
			}
		}
		_, _ = expect_close_delim(p, .RParen)
	}
	flags := ast.Node_Flags{}
	if !tok_has_newline(peek_tok(p, 0)) && eat(p, .Kw_If) {
		guard := parse_expr_no_do(p)
		p.scratch.data[mark + 4] = u32(guard)
		flags += {.Has_Guard}
	}
	if !tok_has_newline(peek_tok(p, 0)) && eat(p, .Kw_With) {
		res_tok, res_ok := expect_tok(
			p, .Ident_Lower, .E0015_Expected_Identifier, "expected resume name after 'with'",
		)
		if res_ok {
			p.scratch.data[mark + 2] = u32(lexer.get_token_str_id(res_tok))
			flags += {.Has_Resume}
		}
	}
	return flags
}

@(private = "file")
parse_inline_value_clause :: proc(p: ^Parser, start: u32, single_line: bool) -> base.Node_Id {
	_ = next_tok(p)
	_, _ = expect_tok(p, .LParen, .E0011_Unexpected_Token, "expected '(' in value clause")
	pat := parse_pattern(p)
	_, _ = expect_close_delim(p, .RParen)
	_, _ = expect_tok(p, .Fat_Arrow, .E0011_Unexpected_Token, "expected '=>' in value clause")
	body, flags := parse_inline_arrow_body(p, single_line)
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .Value_Clause, flags, ast.Ast_Data{a = u32(body), b = u32(pat)}, sp)
}

@(private = "file")
parse_inline_handler_clause :: proc(p: ^Parser, single_line: bool) -> base.Node_Id {
	p0 := peek_tok(p, 0)
	start := p0.start_bytes
	if is_contextual_word(p0, lexer.SYM_VALUE) {
		return parse_inline_value_clause(p, start, single_line)
	}
	eff_sym := base.INVALID_STR
	op_sym := base.INVALID_STR
	if is_contextual_word(p0, lexer.SYM_FAIL) {
		_ = next_tok(p)
		eff_sym = lexer.SYM_FAIL_EFF
		op_sym = lexer.SYM_RAISE
	} else {
		_ = next_tok(p)
		eff_sym = lexer.get_token_str_id(p0)
		_ = next_tok(p)
		op_tok := next_tok(p)
		op_sym = lexer.get_token_str_id(op_tok)
	}
	mark := scratch_list_mark(&p.scratch)
	_ = scratch_push(p, u32(eff_sym))
	_ = scratch_push(p, u32(op_sym))
	_ = scratch_push(p, 0)
	_ = scratch_push(p, u32(base.INVALID_NODE))
	_ = scratch_push(p, u32(base.INVALID_NODE))
	flags := parse_clause_pats_and_mods(p, mark)
	_, _ = expect_tok(p, .Fat_Arrow, .E0011_Unexpected_Token, "expected '=>' in handler clause")
	body, body_flags := parse_inline_arrow_body(p, single_line)
	flags += body_flags
	p.scratch.data[mark + 3] = u32(body)
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE
	}
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .Handler_Clause, flags, ast.Ast_Data{a = rng.start, b = rng.end}, sp)
}

@(private = "file")
parse_value_clause :: proc(p: ^Parser, start: u32) -> base.Node_Id {
	_ = next_tok(p)
	_, _ = expect_tok(p, .LParen, .E0011_Unexpected_Token, "expected '(' in value clause")
	pat := parse_pattern(p)
	_, _ = expect_close_delim(p, .RParen)
	body, flags := parse_named_clause_body(p)
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .Value_Clause, flags, ast.Ast_Data{a = u32(body), b = u32(pat)}, sp)
}

parse_handler_clause :: proc(p: ^Parser) -> base.Node_Id {
	fn_tok := next_tok(p)
	start := fn_tok.start_bytes
	p0 := peek_tok(p, 0)
	if is_contextual_word(p0, lexer.SYM_VALUE) && peek_tok(p, 1).kind == .LParen {
		return parse_value_clause(p, start)
	}
	eff_sym := base.INVALID_STR
	op_sym := base.INVALID_STR
	if p0.kind == .Ident_Upper && peek_tok(p, 1).kind == .Dot {
		_ = next_tok(p)
		eff_sym = lexer.get_token_str_id(p0)
		_ = next_tok(p)
	}
	op_tok := peek_tok(p, 0)
	if lexer.is_field_name_token(op_tok.kind) {
		_ = next_tok(p)
		op_sym = lexer.get_token_str_id(op_tok)
	} else {
		emit_error(p, .E0015_Expected_Identifier, cur_span(p), "expected operation name in clause")
	}
	mark := scratch_list_mark(&p.scratch)
	_ = scratch_push(p, u32(eff_sym))
	_ = scratch_push(p, u32(op_sym))
	_ = scratch_push(p, 0)
	_ = scratch_push(p, u32(base.INVALID_NODE))
	_ = scratch_push(p, u32(base.INVALID_NODE))
	flags := parse_clause_pats_and_mods(p, mark)
	body, body_flags := parse_named_clause_body(p)
	flags += body_flags
	p.scratch.data[mark + 3] = u32(body)
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE
	}
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .Handler_Clause, flags, ast.Ast_Data{a = rng.start, b = rng.end}, sp)
}

parse_handle_expr :: proc(p: ^Parser) -> base.Node_Id {
	h_tok := next_tok(p)
	start := h_tok.start_bytes
	body: base.Node_Id
	if tok_has_newline(peek_tok(p, 0)) {
		body = parse_block(p, .With)
	} else {
		body = parse_expr_rvalue(p)
	}
	_, _ = expect_tok(p, .Kw_With, .E0011_Unexpected_Token, "expected 'with' in handle expression")
	mark := scratch_list_mark(&p.scratch)
	_ = scratch_push(p, u32(body))
	flags := ast.Node_Flags{}
	if !tok_has_newline(peek_tok(p, 0)) {
		flags += {.Is_Single_Line}
		if at(p, .Kw_Fn) {
			emit_error(
				p,
				.E0011_Unexpected_Token,
				cur_span(p),
				"inline handle clauses use 'Effect.op(...) => ...' or 'fail(...) => ...'",
			)
			_ = scratch_push(p, u32(parse_handler_clause(p)))
		} else if peek_is_inline_clause_start(p) {
			_ = scratch_push(p, u32(parse_inline_handler_clause(p, true)))
		} else {
			_ = scratch_push(p, u32(parse_clause_single_expr(p)))
		}
	} else {
		parse_handle_block_items(p)
	}
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE
	}
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .Handle_Expr, flags, ast.Ast_Data{a = rng.start, b = rng.end}, sp)
}
