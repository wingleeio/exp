package parser

import "exp:ast"
import "exp:base"
import "exp:lexer"

@(private = "file")
parse_import_decl :: proc(p: ^Parser) -> base.Node_Id {
	imp := next_tok(p)
	start := imp.start_bytes
	alias_sym := base.INVALID_STR
	if at(p, .Ident_Lower) {
		alias_tok := next_tok(p)
		alias_sym = lexer.get_token_str_id(alias_tok)
		if !eat(p, .Eq) {
			emit_error(
				p, .E0020_Invalid_Import_Declaration, cur_span(p), "expected '=' after import alias",
			)
			sync_to_top_level(p)
			return emit_error_node(p, make_span(start, p.last_end_bytes))
		}
	}
	if !at(p, .String_Lit) {
		emit_error(
			p,
			.E0020_Invalid_Import_Declaration,
			cur_span(p),
			"expected module path string in import",
		)
		sync_to_top_level(p)
		return emit_error_node(p, make_span(start, p.last_end_bytes))
	}
	str_tok := next_tok(p)
	str_node := emit_string_token_node(p, .Lit_String, str_tok)
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .Import_Decl, {}, ast.Ast_Data{a = u32(alias_sym), b = u32(str_node)}, sp)
}

@(private = "file")
parse_attr_path :: proc(p: ^Parser) -> (base.Str_Id, bool) {
	first := peek_tok(p, 0)
	if !lexer.is_field_name_token(first.kind) && first.kind != .Ident_Upper {
		emit_error(p, .E0019_Invalid_Attribute, cur_span(p), "expected attribute name after '#'")
		return base.INVALID_STR, false
	}
	_ = next_tok(p)
	path_start := first.start_bytes
	path_end := tok_span(p, first).end_bytes
	segments: u32 = 1
	for segments < 8 && !tok_has_newline(peek_tok(p, 0)) && eat(p, .Dot) {
		seg := peek_tok(p, 0)
		if !lexer.is_field_name_token(seg.kind) && seg.kind != .Ident_Upper {
			emit_error(p, .E0019_Invalid_Attribute, cur_span(p), "expected segment after '.'")
			break
		}
		_ = next_tok(p)
		path_end = tok_span(p, seg).end_bytes
		segments += 1
	}
	if segments == 1 {
		return lexer.get_token_str_id(first), true
	}
	sym, ok := lexer.intern_slice(p.interner, p.lx.source, path_start, path_end - path_start)
	if !ok {
		emit_error(p, .E0028_Max_Capacity_Exceeded, make_span(path_start, path_end), "interner full")
	}
	return sym, true
}

@(private = "file")
parse_attr_args :: proc(p: ^Parser) {
	if tok_has_newline(peek_tok(p, 0)) || !eat(p, .LParen) {
		return
	}
	p.in_delim_depth += 1
	for !at(p, .RParen) && !at(p, .Eof) && !p.depth_exceeded {
		p0 := peek_tok(p, 0)
		if lexer.is_field_name_token(p0.kind) && peek_tok(p, 1).kind == .Colon {
			_ = next_tok(p)
			_ = next_tok(p)
			val := parse_expr_rvalue(p)
			nsp := make_span(p0.start_bytes, p.last_end_bytes)
			na := emit_node(
				p, .Named_Arg, {}, ast.Ast_Data{a = u32(lexer.get_token_str_id(p0)), b = u32(val)},
				nsp,
			)
			_ = scratch_push(p, u32(na))
		} else {
			arg := parse_expr_rvalue(p)
			_ = scratch_push(p, u32(arg))
		}
		if !eat(p, .Comma) {
			break
		}
	}
	_, _ = expect_close_delim(p, .RParen)
	p.in_delim_depth -= 1
}

@(private = "file")
finish_macro_invoke :: proc(p: ^Parser, start: u32, path_sym: base.Str_Id) -> base.Node_Id {
	mark := scratch_list_mark(&p.scratch)
	_ = scratch_push(p, u32(path_sym))
	_ = scratch_push(p, u32(base.INVALID_NODE))
	parse_attr_args(p)
	if p.allow_trailing_do && !tok_has_newline(peek_tok(p, 0)) && at(p, .Kw_Do) {
		blk := parse_do_block(p)
		p.scratch.data[mark + 1] = u32(blk)
	}
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE
	}
	return emit_node(
		p, .Macro_Invoke, {}, ast.Ast_Data{a = rng.start, b = rng.end},
		make_span(start, p.last_end_bytes),
	)
}

@(private = "file")
parse_single_attr_or_invoke :: proc(p: ^Parser, allow_invoke: bool) -> (base.Node_Id, bool) {
	hash := next_tok(p)
	start := hash.start_bytes
	path_sym, ok_path := parse_attr_path(p)
	if !ok_path {
		return emit_error_node(p, tok_span(p, hash)), false
	}
	if !tok_has_newline(peek_tok(p, 0)) && eat(p, .Bang) {
		if !allow_invoke {
			emit_error(
				p, .E0019_Invalid_Attribute, make_span(start, p.last_end_bytes),
				"freestanding macro invocation '!' cannot attach to a declaration",
			)
		}
		return finish_macro_invoke(p, start, path_sym), true
	}
	mark := scratch_list_mark(&p.scratch)
	_ = scratch_push(p, u32(path_sym))
	parse_attr_args(p)
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE, false
	}
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .Attr, {}, ast.Ast_Data{a = rng.start, b = rng.end}, sp), false
}

@(private = "package")
parse_macro_invoke_expr :: proc(p: ^Parser) -> base.Node_Id {
	hash := next_tok(p)
	start := hash.start_bytes
	path_sym, ok_path := parse_attr_path(p)
	if !ok_path {
		return emit_error_node(p, tok_span(p, hash))
	}
	if tok_has_newline(peek_tok(p, 0)) || !eat(p, .Bang) {
		emit_error(
			p, .E0019_Invalid_Attribute, make_span(start, p.last_end_bytes),
			"expression macro invocation requires '!' after macro path",
		)
		return emit_error_node(p, make_span(start, p.last_end_bytes))
	}
	return finish_macro_invoke(p, start, path_sym)
}

@(private = "file")
parse_member_attrs :: proc(p: ^Parser, out_attrs: ^[16]base.Node_Id) -> u32 {
	count: u32 = 0
	for at(p, .Hash) && !p.depth_exceeded {
		attr, _ := parse_single_attr_or_invoke(p, false)
		if attr != base.INVALID_NODE && count < 16 {
			out_attrs[count] = attr
			count += 1
		}
	}
	return count
}

@(private = "file")
attach_member_attrs :: proc(p: ^Parser, owner: base.Node_Id, attrs: []base.Node_Id) {
	if owner == base.INVALID_NODE {
		return
	}
	for a in attrs {
		_ = ast.ast_push_member_attr(p.ast_mod, owner, a)
	}
}

@(private = "file")
parse_param_list :: proc(p: ^Parser, allow_bare_type: bool) -> u32 {
	if _, ok := expect_tok(p, .LParen, .E0011_Unexpected_Token, "expected '('"); !ok {
		return 0
	}
	count: u32 = 0
	for !at(p, .RParen) && !at(p, .Eof) && !p.depth_exceeded {
		p0 := peek_tok(p, 0)
		p1 := peek_tok(p, 1)
		pn: base.Node_Id
		if allow_bare_type && is_contextual_word(p0, lexer.SYM_SELF) && p1.kind != .Colon {
			_ = next_tok(p)
			pn = emit_node(p, .Param, {}, ast.Ast_Data{a = u32(lexer.SYM_SELF)}, tok_span(p, p0))
		} else if (p0.kind == .Ident_Lower || p0.kind == .Wildcard) &&
		          (!allow_bare_type || p1.kind == .Colon) {
			_ = next_tok(p)
			ty := base.INVALID_NODE
			if eat(p, .Colon) {
				ty = parse_type(p)
			}
			psp := make_span(p0.start_bytes, p.last_end_bytes)
			pn = emit_node(
				p, .Param, {}, ast.Ast_Data{a = u32(lexer.get_token_str_id(p0)), b = u32(ty)}, psp,
			)
		} else if allow_bare_type {
			ty := parse_type(p)
			pn = emit_node(p, .Param, {}, ast.Ast_Data{a = 0, b = u32(ty)}, node_span(p, ty))
		} else {
			emit_error(p, .E0015_Expected_Identifier, cur_span(p), "expected parameter name")
			break
		}
		if pn != base.INVALID_NODE && scratch_push(p, u32(pn)) {
			count += 1
		}
		if !eat(p, .Comma) {
			break
		}
	}
	_, _ = expect_close_delim(p, .RParen)
	return count
}

@(private = "file")
parse_fn_decl_name :: proc(p: ^Parser) -> (base.Str_Id, base.Str_Id, bool) {
	p0 := peek_tok(p, 0)
	p1 := peek_tok(p, 1)
	if p0.kind == .Ident_Lower && p1.kind == .Dot && peek_tok(p, 2).kind == .Ident_Upper &&
	   peek_tok(p, 3).kind == .Dot {
		_ = next_tok(p)
		_ = next_tok(p)
		ty_tok := next_tok(p)
		_ = next_tok(p)
		ty_end := tok_span(p, ty_tok).end_bytes
		recv_sym, ok := lexer.intern_slice(
			p.interner, p.lx.source, p0.start_bytes, ty_end - p0.start_bytes,
		)
		if !ok {
			emit_error(p, .E0028_Max_Capacity_Exceeded, tok_span(p, p0), "interner full")
		}
		m_tok := peek_tok(p, 0)
		if lexer.is_field_name_token(m_tok.kind) || m_tok.kind == .Ident_Upper {
			_ = next_tok(p)
			return lexer.get_token_str_id(m_tok), recv_sym, true
		}
		emit_error(p, .E0015_Expected_Identifier, cur_span(p), "expected method name after '.'")
		return base.INVALID_STR, recv_sym, true
	}
	if p0.kind == .Ident_Upper && p1.kind == .Dot {
		_ = next_tok(p)
		_ = next_tok(p)
		recv_sym := lexer.get_token_str_id(p0)
		m_tok := peek_tok(p, 0)
		if lexer.is_field_name_token(m_tok.kind) || m_tok.kind == .Ident_Upper {
			_ = next_tok(p)
			return lexer.get_token_str_id(m_tok), recv_sym, true
		}
		emit_error(p, .E0015_Expected_Identifier, cur_span(p), "expected method name after '.'")
		return base.INVALID_STR, recv_sym, true
	}
	if p0.kind == .Ident_Lower || p0.kind == .Ident_Upper {
		_ = next_tok(p)
		return lexer.get_token_str_id(p0), base.INVALID_STR, false
	}
	emit_error(p, .E0015_Expected_Identifier, cur_span(p), "expected function name")
	return base.INVALID_STR, base.INVALID_STR, false
}

@(private = "file")
parse_fn_decl :: proc(
	p: ^Parser,
	start: u32,
	flags_in: ast.Node_Flags,
	attr_mark: u32,
	attr_count: u32,
) -> base.Node_Id {
	_ = next_tok(p)
	fn_sym, recv_sym, is_method := parse_fn_decl_name(p)
	flags := flags_in
	if is_method {
		flags += {.Is_Method}
	}
	tp_count := parse_type_params(p)
	param_count := parse_param_list(p, false)
	ret_ty := base.INVALID_NODE
	if eat(p, .Arrow) {
		ret_ty = parse_type(p)
	}
	eff_row := base.INVALID_NODE
	if eat(p, .Bang) {
		eff_row = parse_effect_row(p)
	}
	constraint_count := parse_where_constraints(p)
	body := parse_block(p, .End)
	_, _ = expect_end(p)
	hdr := [9]u32{
		u32(fn_sym),
		u32(recv_sym),
		u32(ret_ty),
		u32(eff_row),
		u32(body),
		attr_count,
		tp_count,
		param_count,
		constraint_count,
	}
	hdr_rng, ok1 := emit_extra_slice(p, hdr[:])
	tail_rng, ok2 := emit_extra_slice(p, scratch_list_slice(&p.scratch, attr_mark))
	scratch_list_pop(&p.scratch, attr_mark)
	if !ok1 || !ok2 {
		return base.INVALID_NODE
	}
	assert(hdr_rng.end == tail_rng.start)
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .Fn_Decl, flags, ast.Ast_Data{a = hdr_rng.start, b = tail_rng.end}, sp)
}

@(private = "file")
parse_fn_sig_item :: proc(p: ^Parser, has_fn_kw: bool) -> base.Node_Id {
	start := cur_span(p).start_bytes
	if has_fn_kw {
		_ = next_tok(p)
	}
	name_tok := peek_tok(p, 0)
	name_sym := base.INVALID_STR
	if lexer.is_field_name_token(name_tok.kind) || name_tok.kind == .Ident_Upper {
		_ = next_tok(p)
		name_sym = lexer.get_token_str_id(name_tok)
	} else {
		emit_error(p, .E0015_Expected_Identifier, cur_span(p), "expected signature name")
	}
	mark := scratch_list_mark(&p.scratch)
	tp_count := parse_type_params(p)
	param_count := parse_param_list(p, true)
	ret_ty := base.INVALID_NODE
	if eat(p, .Arrow) {
		ret_ty = parse_type(p)
	}
	eff_row := base.INVALID_NODE
	if eat(p, .Bang) {
		eff_row = parse_effect_row(p)
	}
	constraint_count := parse_where_constraints(p)
	hdr := [6]u32{u32(name_sym), u32(ret_ty), u32(eff_row), tp_count, param_count, constraint_count}
	hdr_rng, ok1 := emit_extra_slice(p, hdr[:])
	tail_rng, ok2 := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok1 || !ok2 {
		return base.INVALID_NODE
	}
	assert(hdr_rng.end == tail_rng.start)
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .Fn_Sig, {}, ast.Ast_Data{a = hdr_rng.start, b = tail_rng.end}, sp)
}

@(private = "file")
parse_ctor_decl :: proc(p: ^Parser) -> base.Node_Id {
	ctor_tok := next_tok(p)
	start := ctor_tok.start_bytes
	mark := scratch_list_mark(&p.scratch)
	_ = scratch_push(p, u32(lexer.get_token_str_id(ctor_tok)))
	if !tok_has_newline(peek_tok(p, 0)) && eat(p, .LParen) {
		for !at(p, .RParen) && !at(p, .Eof) && !p.depth_exceeded {
			p0 := peek_tok(p, 0)
			if lexer.is_field_name_token(p0.kind) && peek_tok(p, 1).kind == .Colon {
				_ = next_tok(p)
				_ = next_tok(p)
				ft := parse_type(p)
				pair_idx, ok := emit_extra_pair(p, u32(ft), u32(base.INVALID_NODE))
				if ok {
					fsp := make_span(p0.start_bytes, p.last_end_bytes)
					fd := emit_node(
						p,
						.Field_Decl,
						{},
						ast.Ast_Data{a = u32(lexer.get_token_str_id(p0)), b = pair_idx},
						fsp,
					)
					_ = scratch_push(p, u32(fd))
				}
			} else {
				ty := parse_type(p)
				_ = scratch_push(p, u32(ty))
			}
			if !eat(p, .Comma) {
				break
			}
		}
		_, _ = expect_close_delim(p, .RParen)
	}
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE
	}
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .Ctor_Decl, {}, ast.Ast_Data{a = rng.start, b = rng.end}, sp)
}

@(private = "file")
parse_field_decl :: proc(p: ^Parser, is_mut := false, mut_start: u32 = 0) -> base.Node_Id {
	ftok := next_tok(p)
	start := mut_start if is_mut else ftok.start_bytes
	_, _ = expect_tok(p, .Colon, .E0011_Unexpected_Token, "expected ':' in field declaration")
	ty := parse_type(p)
	def_expr := base.INVALID_NODE
	if !tok_has_newline(peek_tok(p, 0)) && eat(p, .Eq) {
		def_expr = parse_expr_rvalue(p)
	}
	pair_idx, ok := emit_extra_pair(p, u32(ty), u32(def_expr))
	if !ok {
		return base.INVALID_NODE
	}
	sp := make_span(start, p.last_end_bytes)
	fl := ast.Node_Flags{ast.FIELD_FLAG_MUT} if is_mut else ast.Node_Flags{}
	return emit_node(
		p, .Field_Decl, fl, ast.Ast_Data{a = u32(lexer.get_token_str_id(ftok)), b = pair_idx}, sp,
	)
}

@(private = "file")
emit_type_decl_node :: proc(
	p: ^Parser,
	start: u32,
	flags: ast.Node_Flags,
	name_sym: base.Str_Id,
	body_node: base.Node_Id,
	attr_mark: u32,
	attr_count: u32,
	tp_count: u32,
) -> base.Node_Id {
	hdr := [4]u32{u32(name_sym), u32(body_node), attr_count, tp_count}
	hdr_rng, ok1 := emit_extra_slice(p, hdr[:])
	tail_rng, ok2 := emit_extra_slice(p, scratch_list_slice(&p.scratch, attr_mark))
	scratch_list_pop(&p.scratch, attr_mark)
	if !ok1 || !ok2 {
		return base.INVALID_NODE
	}
	assert(hdr_rng.end == tail_rng.start)
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .Type_Decl, flags, ast.Ast_Data{a = hdr_rng.start, b = tail_rng.end}, sp)
}

@(private = "file")
parse_record_alias_rhs :: proc(p: ^Parser, eq_start: u32) -> base.Node_Id {
	_ = next_tok(p)
	p.in_delim_depth += 1
	defer p.in_delim_depth -= 1
	mark := scratch_list_mark(&p.scratch)
	_ = scratch_push(p, u32(base.INVALID_NODE))
	for !at(p, .RBrace) && !at(p, .Pipe) && !at(p, .Eof) && !p.depth_exceeded {
		mattrs: [16]base.Node_Id
		mc := parse_member_attrs(p, &mattrs)
		p0 := peek_tok(p, 0)
		if !lexer.is_field_name_token(p0.kind) {
			emit_error(p, .E0015_Expected_Identifier, cur_span(p), "expected record field name")
			break
		}
		fld := parse_field_decl(p)
		attach_member_attrs(p, fld, mattrs[:mc])
		_ = scratch_push(p, u32(fld))
		if !eat(p, .Comma) && !tok_has_newline(peek_tok(p, 0)) {
			break
		}
	}
	tail := base.INVALID_NODE
	if eat(p, .Pipe) {
		tail_tok, tail_ok := expect_tok(
			p, .Ident_Lower, .E0015_Expected_Identifier, "expected row variable after '|'",
		)
		if tail_ok {
			tail = emit_node(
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
	if tail != base.INVALID_NODE {
		rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
		scratch_list_pop(&p.scratch, mark)
		if !ok {
			return base.INVALID_NODE
		}
		sp := make_span(eq_start, p.last_end_bytes)
		rec := emit_node(p, .Ty_Record, {}, ast.Ast_Data{a = rng.start, b = rng.end}, sp)
		return emit_node(p, .Type_Alias, {}, ast.Ast_Data{a = u32(rec)}, sp)
	}
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark + 1))
	scratch_list_pop(&p.scratch, mark)
	if !ok {
		return base.INVALID_NODE
	}
	sp := make_span(eq_start, p.last_end_bytes)
	return emit_node(p, .Type_Record, {}, ast.Ast_Data{a = rng.start, b = rng.end}, sp)
}

@(private = "file")
recover_legacy_type_block :: proc(p: ^Parser) {
	for !(at(p, .Kw_End) && peek_tok(p, 1).kind != .Colon) && !at(p, .Eof) && !p.depth_exceeded {
		p0 := peek_tok(p, 0)
		p1 := peek_tok(p, 1)
		if p0.kind == .Ident_Upper {
			_ = parse_ctor_decl(p)
		} else if p0.kind == .Kw_Fn && p1.kind != .Colon {
			_ = parse_fn_sig_item(p, true)
		} else if lexer.is_field_name_token(p0.kind) && p1.kind == .Colon {
			_ = parse_field_decl(p)
		} else {
			break
		}
	}
	_ = eat(p, .Kw_End)
}

@(private = "file")
parse_type_decl :: proc(
	p: ^Parser,
	start: u32,
	flags: ast.Node_Flags,
	attr_mark: u32,
	attr_count: u32,
) -> base.Node_Id {
	_ = next_tok(p)
	name_tok, name_ok := expect_tok(
		p, .Ident_Upper, .E0015_Expected_Identifier, "expected capitalized type name",
	)
	name_sym := lexer.get_token_str_id(name_tok) if name_ok else base.INVALID_STR
	tp_count := parse_type_params(p)
	body_node: base.Node_Id
	if eat(p, .Eq) {
		eq_start := cur_span(p).start_bytes
		if is_contextual_word(peek_tok(p, 0), lexer.SYM_DISTINCT) {
			_ = next_tok(p)
			ty := parse_type(p)
			body_node = emit_node(
				p,
				.Type_Distinct,
				{.Is_Distinct},
				ast.Ast_Data{a = u32(ty)},
				make_span(eq_start, p.last_end_bytes),
			)
		} else if at(p, .LBrace) {
			body_node = parse_record_alias_rhs(p, eq_start)
		} else {
			ty := parse_type(p)
			body_node = emit_node(
				p, .Type_Alias, {}, ast.Ast_Data{a = u32(ty)}, make_span(eq_start, p.last_end_bytes),
			)
		}
	} else if attr_count > 0 {
		body_node = emit_node(
			p, .Type_Opaque, {}, {}, make_span(start, p.last_end_bytes),
		)
	} else {
		emit_error(
			p,
			.E0011_Unexpected_Token,
			cur_span(p),
			"expected '=' in 'type'; use 'struct', 'enum', or 'trait' for block declarations",
		)
		err_sp := cur_span(p)
		recover_legacy_type_block(p)
		body_node = emit_error_node(p, err_sp)
	}
	return emit_type_decl_node(p, start, flags, name_sym, body_node, attr_mark, attr_count, tp_count)
}

@(private = "file")
parse_struct_decl :: proc(
	p: ^Parser,
	start: u32,
	flags: ast.Node_Flags,
	attr_mark: u32,
	attr_count: u32,
) -> base.Node_Id {
	_ = next_tok(p)
	name_tok, name_ok := expect_tok(
		p, .Ident_Upper, .E0015_Expected_Identifier, "expected capitalized struct name",
	)
	name_sym := lexer.get_token_str_id(name_tok) if name_ok else base.INVALID_STR
	tp_count := parse_type_params(p)
	body_start := cur_span(p).start_bytes
	mark := scratch_list_mark(&p.scratch)
	for !(at(p, .Kw_End) && peek_tok(p, 1).kind != .Colon) && !at(p, .Eof) && !p.depth_exceeded {
		mattrs: [16]base.Node_Id
		mc := parse_member_attrs(p, &mattrs)
		p0 := peek_tok(p, 0)
		p1 := peek_tok(p, 1)
		if p0.kind == .Ident_Lower && lexer.lexer_get_token_text(&p.lx, p0) == "mut" &&
		   lexer.is_field_name_token(p1.kind) && peek_tok(p, 2).kind == .Colon {
			_ = next_tok(p)
			fld := parse_field_decl(p, true, p0.start_bytes)
			attach_member_attrs(p, fld, mattrs[:mc])
			_ = scratch_push(p, u32(fld))
		} else if lexer.is_field_name_token(p0.kind) && p1.kind == .Colon {
			fld := parse_field_decl(p)
			attach_member_attrs(p, fld, mattrs[:mc])
			_ = scratch_push(p, u32(fld))
		} else if p0.kind == .Ident_Upper {
			emit_error(
				p, .E0011_Unexpected_Token, cur_span(p),
				"variant constructors are not allowed in 'struct'; use 'enum'",
			)
			_ = parse_ctor_decl(p)
		} else if p0.kind == .Kw_Fn && p1.kind != .Colon {
			emit_error(
				p, .E0011_Unexpected_Token, cur_span(p),
				"methods are not allowed inside 'struct'; declare 'fn Type.method(...)' outside",
			)
			_ = parse_fn_sig_item(p, true)
		} else {
			emit_error(p, .E0011_Unexpected_Token, cur_span(p), "expected field in struct body")
			_ = next_tok(p)
		}
	}
	_, _ = expect_end(p)
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	body_node := base.INVALID_NODE
	if ok {
		body_node = emit_node(
			p, .Type_Struct, {}, ast.Ast_Data{a = rng.start, b = rng.end},
			make_span(body_start, p.last_end_bytes),
		)
	}
	return emit_type_decl_node(p, start, flags, name_sym, body_node, attr_mark, attr_count, tp_count)
}

@(private = "file")
parse_enum_decl :: proc(
	p: ^Parser,
	start: u32,
	flags: ast.Node_Flags,
	attr_mark: u32,
	attr_count: u32,
) -> base.Node_Id {
	_ = next_tok(p)
	name_tok, name_ok := expect_tok(
		p, .Ident_Upper, .E0015_Expected_Identifier, "expected capitalized enum name",
	)
	name_sym := lexer.get_token_str_id(name_tok) if name_ok else base.INVALID_STR
	tp_count := parse_type_params(p)
	body_start := cur_span(p).start_bytes
	mark := scratch_list_mark(&p.scratch)
	for !at(p, .Kw_End) && !at(p, .Eof) && !p.depth_exceeded {
		mattrs: [16]base.Node_Id
		mc := parse_member_attrs(p, &mattrs)
		p0 := peek_tok(p, 0)
		p1 := peek_tok(p, 1)
		if p0.kind == .Ident_Upper {
			ct := parse_ctor_decl(p)
			attach_member_attrs(p, ct, mattrs[:mc])
			_ = scratch_push(p, u32(ct))
		} else if lexer.is_field_name_token(p0.kind) && p1.kind == .Colon {
			emit_error(
				p, .E0011_Unexpected_Token, cur_span(p),
				"fields are not allowed in 'enum'; use 'struct' for nominal records",
			)
			_ = parse_field_decl(p)
		} else if p0.kind == .Kw_Fn {
			emit_error(
				p, .E0011_Unexpected_Token, cur_span(p),
				"methods are not allowed inside 'enum'; declare 'fn Type.method(...)' outside",
			)
			_ = parse_fn_sig_item(p, true)
		} else {
			emit_error(p, .E0011_Unexpected_Token, cur_span(p), "expected variant ctor in enum body")
			_ = next_tok(p)
		}
	}
	_, _ = expect_end(p)
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	body_node := base.INVALID_NODE
	if ok {
		body_node = emit_node(
			p, .Type_Variant, {}, ast.Ast_Data{a = rng.start, b = rng.end},
			make_span(body_start, p.last_end_bytes),
		)
	}
	return emit_type_decl_node(p, start, flags, name_sym, body_node, attr_mark, attr_count, tp_count)
}

@(private = "file")
parse_trait_decl :: proc(
	p: ^Parser,
	start: u32,
	flags: ast.Node_Flags,
	attr_mark: u32,
	attr_count: u32,
) -> base.Node_Id {
	_ = next_tok(p)
	name_tok, name_ok := expect_tok(
		p, .Ident_Upper, .E0015_Expected_Identifier, "expected capitalized trait name",
	)
	name_sym := lexer.get_token_str_id(name_tok) if name_ok else base.INVALID_STR
	tp_count := parse_type_params(p)
	body_start := cur_span(p).start_bytes
	mark := scratch_list_mark(&p.scratch)
	for !at(p, .Kw_End) && !at(p, .Eof) && !p.depth_exceeded {
		mattrs: [16]base.Node_Id
		mc := parse_member_attrs(p, &mattrs)
		if at(p, .Kw_Fn) {
			sig := parse_fn_sig_item(p, true)
			attach_member_attrs(p, sig, mattrs[:mc])
			_ = scratch_push(p, u32(sig))
		} else {
			emit_error(p, .E0011_Unexpected_Token, cur_span(p), "expected 'fn' signature in trait")
			_ = next_tok(p)
		}
	}
	_, _ = expect_end(p)
	rng, ok := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	body_node := base.INVALID_NODE
	if ok {
		body_node = emit_node(
			p, .Type_Ability, {}, ast.Ast_Data{a = rng.start, b = rng.end},
			make_span(body_start, p.last_end_bytes),
		)
	}
	return emit_type_decl_node(p, start, flags, name_sym, body_node, attr_mark, attr_count, tp_count)
}

@(private = "file")
parse_effect_decl :: proc(
	p: ^Parser,
	start: u32,
	flags: ast.Node_Flags,
	attr_mark: u32,
	attr_count: u32,
) -> base.Node_Id {
	_ = next_tok(p)
	name_tok, name_ok := expect_tok(
		p, .Ident_Upper, .E0015_Expected_Identifier, "expected capitalized effect name",
	)
	name_sym := lexer.get_token_str_id(name_tok) if name_ok else base.INVALID_STR
	tp_count := parse_type_params(p)
	op_count: u32 = 0
	for !at(p, .Kw_End) && !at(p, .Eof) && !p.depth_exceeded {
		before := peek_tok(p, 0)
		mattrs: [16]base.Node_Id
		mc := parse_member_attrs(p, &mattrs)
		op := parse_fn_sig_item(p, false)
		attach_member_attrs(p, op, mattrs[:mc])
		if op != base.INVALID_NODE && scratch_push(p, u32(op)) {
			op_count += 1
		}
		after := peek_tok(p, 0)
		if after.kind != .Eof && after.start_bytes == before.start_bytes &&
		   after.kind == before.kind {
			_ = next_tok(p)
		}
	}
	_, _ = expect_end(p)
	hdr := [4]u32{u32(name_sym), attr_count, tp_count, op_count}
	hdr_rng, ok1 := emit_extra_slice(p, hdr[:])
	tail_rng, ok2 := emit_extra_slice(p, scratch_list_slice(&p.scratch, attr_mark))
	scratch_list_pop(&p.scratch, attr_mark)
	if !ok1 || !ok2 {
		return base.INVALID_NODE
	}
	assert(hdr_rng.end == tail_rng.start)
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .Effect_Decl, flags, ast.Ast_Data{a = hdr_rng.start, b = tail_rng.end}, sp)
}

@(private = "file")
parse_handler_decl :: proc(
	p: ^Parser,
	start: u32,
	flags: ast.Node_Flags,
	attr_mark: u32,
	attr_count: u32,
) -> base.Node_Id {
	_ = next_tok(p)
	name_tok, name_ok := expect_tok(
		p, .Ident_Upper, .E0015_Expected_Identifier, "expected capitalized handler name",
	)
	name_sym := lexer.get_token_str_id(name_tok) if name_ok else base.INVALID_STR
	param_count: u32 = 0
	if !tok_has_newline(peek_tok(p, 0)) && at(p, .LParen) {
		param_count = parse_param_list(p, false)
	}
	target_ty := base.INVALID_NODE
	if eat(p, .Colon) {
		target_ty = parse_type(p)
	} else {
		emit_error(
			p, .E0022_Missing_Handler_Target, cur_span(p), "expected ': EffectType' in handler",
		)
	}
	init_count: u32 = 0
	for !at(p, .Kw_Fn) && !at(p, .Kw_End) && !at(p, .Eof) && !p.depth_exceeded {
		before := peek_tok(p, 0)
		st := parse_stmt(p)
		if st != base.INVALID_NODE && scratch_push(p, u32(st)) {
			init_count += 1
		}
		after := peek_tok(p, 0)
		if after.kind != .Eof && after.start_bytes == before.start_bytes &&
		   after.kind == before.kind {
			_ = next_tok(p)
		}
	}
	clause_count: u32 = 0
	for at(p, .Kw_Fn) && !p.depth_exceeded {
		cl := parse_handler_clause(p)
		if cl != base.INVALID_NODE && scratch_push(p, u32(cl)) {
			clause_count += 1
		}
	}
	_, _ = expect_end(p)
	hdr := [6]u32{u32(name_sym), u32(target_ty), attr_count, param_count, init_count, clause_count}
	hdr_rng, ok1 := emit_extra_slice(p, hdr[:])
	tail_rng, ok2 := emit_extra_slice(p, scratch_list_slice(&p.scratch, attr_mark))
	scratch_list_pop(&p.scratch, attr_mark)
	if !ok1 || !ok2 {
		return base.INVALID_NODE
	}
	assert(hdr_rng.end == tail_rng.start)
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .Handler_Decl, flags, ast.Ast_Data{a = hdr_rng.start, b = tail_rng.end}, sp)
}

@(private = "file")
parse_binding_decl :: proc(
	p: ^Parser,
	start: u32,
	flags: ast.Node_Flags,
	attr_mark: u32,
) -> base.Node_Id {
	target: base.Node_Id
	p0 := peek_tok(p, 0)
	if p0.kind == .Ident_Upper && peek_tok(p, 1).kind == .Dot &&
	   peek_tok(p, 2).kind == .Ident_Lower {
		_ = next_tok(p)
		_ = next_tok(p)
		id_tok := next_tok(p)
		syms := [2]u32{u32(lexer.get_token_str_id(p0)), u32(lexer.get_token_str_id(id_tok))}
		prng, pok := emit_extra_slice(p, syms[:])
		if pok {
			target = emit_node(
				p,
				.Path_Expr,
				{},
				ast.Ast_Data{a = prng.start, b = prng.end},
				make_span(p0.start_bytes, p.last_end_bytes),
			)
		}
	} else if p0.kind == .Ident_Lower {
		_ = next_tok(p)
		target = emit_node(
			p, .Ident_Lower, {}, ast.Ast_Data{a = u32(lexer.get_token_str_id(p0))}, tok_span(p, p0),
		)
	} else {
		scratch_list_pop(&p.scratch, attr_mark)
		emit_error(p, .E0021_Invalid_Top_Level_Item, cur_span(p), "expected declaration or binding")
		return emit_error_node(p, cur_span(p))
	}
	ty := base.INVALID_NODE
	if !tok_has_newline(peek_tok(p, 0)) && eat(p, .Colon) {
		ty = parse_type(p)
	}
	_, _ = expect_tok(p, .Eq, .E0011_Unexpected_Token, "expected '=' in top-level binding")
	init_expr := parse_expr_rvalue(p)
	hdr := [3]u32{u32(target), u32(ty), u32(init_expr)}
	hdr_rng, ok1 := emit_extra_slice(p, hdr[:])
	tail_rng, ok2 := emit_extra_slice(p, scratch_list_slice(&p.scratch, attr_mark))
	scratch_list_pop(&p.scratch, attr_mark)
	if !ok1 || !ok2 {
		return base.INVALID_NODE
	}
	assert(hdr_rng.end == tail_rng.start)
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .Binding_Decl, flags, ast.Ast_Data{a = hdr_rng.start, b = tail_rng.end}, sp)
}

@(private = "file")
peek_is_top_level_binding :: proc(p: ^Parser) -> bool {
	p0 := peek_tok(p, 0)
	p1 := peek_tok(p, 1)
	if p0.kind == .Ident_Lower && !tok_has_newline(p1) && (p1.kind == .Colon || p1.kind == .Eq) {
		return true
	}
	if p0.kind == .Ident_Upper && p1.kind == .Dot && peek_tok(p, 2).kind == .Ident_Lower {
		p3 := peek_tok(p, 3)
		return !tok_has_newline(p3) && (p3.kind == .Colon || p3.kind == .Eq)
	}
	return false
}

parse_module_item :: proc(p: ^Parser) -> base.Node_Id {
	if at(p, .Kw_Import) {
		return parse_import_decl(p)
	}
	start := cur_span(p).start_bytes
	attr_mark := scratch_list_mark(&p.scratch)
	attr_count: u32 = 0
	for at(p, .Hash) && !p.depth_exceeded {
		node, is_invoke := parse_single_attr_or_invoke(p, attr_count == 0)
		if is_invoke {
			scratch_list_pop(&p.scratch, attr_mark)
			return node
		}
		if node != base.INVALID_NODE && scratch_push(p, u32(node)) {
			attr_count += 1
		}
	}
	flags := ast.Node_Flags{}
	is_exported := eat(p, .Kw_Export)
	if is_exported {
		flags += {.Exported}
	}
	if at(p, .Kw_Fn) {
		return parse_fn_decl(p, start, flags, attr_mark, attr_count)
	}
	if at(p, .Kw_Type) {
		return parse_type_decl(p, start, flags, attr_mark, attr_count)
	}
	if at(p, .Kw_Struct) {
		return parse_struct_decl(p, start, flags, attr_mark, attr_count)
	}
	if at(p, .Kw_Enum) {
		return parse_enum_decl(p, start, flags, attr_mark, attr_count)
	}
	if at(p, .Kw_Trait) {
		return parse_trait_decl(p, start, flags, attr_mark, attr_count)
	}
	if at(p, .Kw_Effect) {
		return parse_effect_decl(p, start, flags, attr_mark, attr_count)
	}
	if at(p, .Kw_Handler) {
		return parse_handler_decl(p, start, flags, attr_mark, attr_count)
	}
	if is_exported || attr_count > 0 {
		if at(p, .Kw_Import) {
			scratch_list_pop(&p.scratch, attr_mark)
			emit_error(
				p,
				.E0019_Invalid_Attribute,
				cur_span(p),
				"attributes and 'export' cannot be applied to 'import'",
			)
			return parse_import_decl(p)
		}
		return parse_binding_decl(p, start, flags, attr_mark)
	}
	scratch_list_pop(&p.scratch, attr_mark)
	if peek_is_top_level_binding(p) {
		return parse_binding_decl(p, start, flags, attr_mark)
	}
	return parse_stmt(p)
}

parse_standalone_signature :: proc(p: ^Parser) -> base.Node_Id {
	start := cur_span(p).start_bytes
	flags := ast.Node_Flags{.Exported} if eat(p, .Kw_Export) else {}
	if _, ok := expect_tok(p, .Kw_Fn, .E0011_Unexpected_Token, "expected 'fn' in signature"); !ok {
		return emit_error_node(p, cur_span(p))
	}
	fn_sym, _, _ := parse_fn_decl_name(p)
	mark := scratch_list_mark(&p.scratch)
	tp_count := parse_type_params(p)
	param_count: u32 = 0
	ret_ty := base.INVALID_NODE
	eff_row := base.INVALID_NODE
	if eat(p, .Colon) {
		param_count = parse_param_list(p, true)
		if _, arrow_ok := expect_tok(
			p, .Arrow, .E0011_Unexpected_Token, "expected '->' in signature",
		); arrow_ok {
			ret_ty = parse_type(p)
		}
		if eat(p, .Bang) {
			eff_row = parse_effect_row(p)
		}
	} else {
		param_count = parse_param_list(p, true)
		if eat(p, .Arrow) {
			ret_ty = parse_type(p)
		}
		if eat(p, .Bang) {
			eff_row = parse_effect_row(p)
		}
	}
	constraint_count := parse_where_constraints(p)
	hdr := [6]u32{u32(fn_sym), u32(ret_ty), u32(eff_row), tp_count, param_count, constraint_count}
	hdr_rng, ok1 := emit_extra_slice(p, hdr[:])
	tail_rng, ok2 := emit_extra_slice(p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if !ok1 || !ok2 {
		return base.INVALID_NODE
	}
	assert(hdr_rng.end == tail_rng.start)
	sp := make_span(start, p.last_end_bytes)
	return emit_node(p, .Fn_Sig, flags, ast.Ast_Data{a = hdr_rng.start, b = tail_rng.end}, sp)
}
