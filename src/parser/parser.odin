package parser

import "core:mem"
import "exp:ast"
import "exp:base"
import "exp:lexer"

MAX_LIST_SCRATCH_U32 :: u32(4 * 1024 * 1024)

Scratch_List :: struct {
	allocator: mem.Allocator,
	data:      []u32,
	len_count: u32,
}

Parser :: struct {
	lx:                    lexer.Lexer,
	ast_mod:               ^ast.Ast_Module,
	interner:              ^lexer.Local_Interner,
	diags:                 ^base.Diag_List,
	counters:              ^base.Work_Counters,
	scratch_alloc:         mem.Allocator,
	scratch:               Scratch_List,
	depth:                 u32,
	in_delim_depth:        u32,
	last_end_bytes:        u32,
	allow_trailing_do:     bool,
	in_lhs_cover:          bool,
	has_cover_wildcard:    bool,
	cover_wildcard_span:   base.Byte_Span,
	has_bad_kw_shorthand:  bool,
	bad_kw_shorthand_span: base.Byte_Span,
	capture_trivia:        bool,
	depth_exceeded:        bool,
	node_limit_hit:        bool,
	scratch_limit_hit:     bool,
	error_occurred:        bool,
}

scratch_list_init :: proc(sl: ^Scratch_List, allocator: mem.Allocator) {
	assert(sl != nil)
	assert(allocator.procedure != nil)
	sl^ = Scratch_List{allocator = allocator}
}

scratch_list_destroy :: proc(sl: ^Scratch_List) {
	assert(sl != nil)
	if len(sl.data) > 0 {
		mem.free_with_size(raw_data(sl.data), len(sl.data) * size_of(u32), sl.allocator)
	}
	sl^ = {}
}

scratch_list_mark :: proc(sl: ^Scratch_List) -> u32 {
	assert(sl != nil)
	return sl.len_count
}

scratch_list_pop :: proc(sl: ^Scratch_List, mark: u32) {
	assert(sl != nil)
	assert(mark <= sl.len_count)
	sl.len_count = mark
}

scratch_list_slice :: proc(sl: ^Scratch_List, mark: u32) -> []u32 {
	assert(sl != nil)
	assert(mark <= sl.len_count)
	if mark == sl.len_count {
		return nil
	}
	return sl.data[mark:sl.len_count]
}

@(private = "file")
scratch_list_grow :: proc(sl: ^Scratch_List, needed: u32) -> bool {
	if needed > MAX_LIST_SCRATCH_U32 {
		return false
	}
	if needed <= u32(len(sl.data)) {
		return true
	}
	new_cap := max(u32(64), u32(len(sl.data)))
	if new_cap > MAX_LIST_SCRATCH_U32 {
		new_cap = MAX_LIST_SCRATCH_U32
	}
	for new_cap < needed {
		if new_cap > MAX_LIST_SCRATCH_U32 / 2 {
			new_cap = MAX_LIST_SCRATCH_U32
			break
		}
		new_cap *= 2
	}
	new_bytes, mul_ok := base.checked_mul_u32(new_cap, u32(size_of(u32)))
	if !mul_ok {
		return false
	}
	raw_buf: []byte
	err: mem.Allocator_Error
	if len(sl.data) == 0 {
		raw_buf, err = sl.allocator.procedure(
			sl.allocator.data, .Alloc_Non_Zeroed, int(new_bytes), align_of(u32), nil, 0,
		)
	} else {
		raw_buf, err = sl.allocator.procedure(
			sl.allocator.data,
			.Resize_Non_Zeroed,
			int(new_bytes),
			align_of(u32),
			raw_data(sl.data),
			len(sl.data) * size_of(u32),
		)
	}
	if err != nil {
		return false
	}
	sl.data = ([^]u32)(raw_data(raw_buf))[:new_cap]
	return true
}

scratch_push :: proc(p: ^Parser, value: u32) -> bool {
	needed, ok := base.checked_add_u32(p.scratch.len_count, 1)
	if !ok || !scratch_list_grow(&p.scratch, needed) {
		if !p.scratch_limit_hit {
			p.scratch_limit_hit = true
			emit_error(p, .E0028_Max_Capacity_Exceeded, cur_span(p), "parser scratch limit exceeded")
		}
		return false
	}
	p.scratch.data[p.scratch.len_count] = value
	p.scratch.len_count = needed
	return true
}

parser_init :: proc(
	p: ^Parser,
	source: string,
	ast_mod: ^ast.Ast_Module,
	interner: ^lexer.Local_Interner,
	str_buf: ^base.Byte_Builder,
	diags: ^base.Diag_List,
	counters: ^base.Work_Counters,
	scratch_alloc: mem.Allocator,
	capture_trivia: bool,
) {
	assert(p != nil)
	assert(ast_mod != nil)
	assert(interner != nil)
	assert(scratch_alloc.procedure != nil)
	p^ = Parser{
		ast_mod           = ast_mod,
		interner          = interner,
		diags             = diags,
		counters          = counters,
		scratch_alloc     = scratch_alloc,
		allow_trailing_do = true,
		capture_trivia    = capture_trivia,
	}
	scratch_list_init(&p.scratch, scratch_alloc)
	lexer.lexer_init(
		&p.lx,
		source,
		interner,
		str_buf,
		diags,
		counters,
		scratch_alloc,
		capture_trivia,
	)
}

parser_destroy :: proc(p: ^Parser) {
	assert(p != nil)
	lexer.lexer_destroy(&p.lx)
	scratch_list_destroy(&p.scratch)
	p^ = {}
}

peek_tok :: proc(p: ^Parser, ahead: u32 = 0) -> lexer.Stream_Token {
	return lexer.lexer_peek(&p.lx, ahead)
}

next_tok :: proc(p: ^Parser) -> lexer.Stream_Token {
	tok := lexer.lexer_next(&p.lx)
	sp := lexer.lexer_get_token_span(&p.lx, tok)
	p.last_end_bytes = sp.end_bytes
	return tok
}

at :: proc(p: ^Parser, kind: lexer.Token_Kind) -> bool {
	return peek_tok(p, 0).kind == kind
}

eat :: proc(p: ^Parser, kind: lexer.Token_Kind) -> bool {
	if peek_tok(p, 0).kind == kind {
		_ = next_tok(p)
		return true
	}
	return false
}

tok_span :: proc(p: ^Parser, tok: lexer.Stream_Token) -> base.Byte_Span {
	return lexer.lexer_get_token_span(&p.lx, tok)
}

cur_span :: proc(p: ^Parser) -> base.Byte_Span {
	return tok_span(p, peek_tok(p, 0))
}

make_span :: proc(start_bytes: u32, end_bytes: u32) -> base.Byte_Span {
	return base.make_byte_span(start_bytes, max(start_bytes, end_bytes))
}

node_span :: proc(p: ^Parser, id: base.Node_Id) -> base.Byte_Span {
	if id == base.INVALID_NODE {
		return cur_span(p)
	}
	return ast.ast_get_span(p.ast_mod, id)
}

tok_has_newline :: proc(tok: lexer.Stream_Token) -> bool {
	return .Leading_Newline in tok.flags
}

is_contextual_word :: proc(tok: lexer.Stream_Token, sym: base.Str_Id) -> bool {
	return tok.kind == .Ident_Lower && lexer.get_token_str_id(tok) == sym
}

emit_error :: proc(p: ^Parser, code: base.Diag_Code, span: base.Byte_Span, message: string) {
	p.error_occurred = true
	if p.diags == nil {
		return
	}
	base.push_diag(
		p.diags,
		base.Diagnostic{
			code     = code,
			severity = .Error,
			span     = span,
			message  = message,
		},
	)
}

enter_depth :: proc(p: ^Parser, span: base.Byte_Span) -> bool {
	if p.depth_exceeded {
		return false
	}
	if p.depth >= base.MAX_NESTING_DEPTH {
		p.depth_exceeded = true
		emit_error(p, .E0026_Max_Nesting_Depth_Exceeded, span, "maximum nesting depth exceeded")
		return false
	}
	p.depth += 1
	return true
}

leave_depth :: proc(p: ^Parser) {
	assert(p.depth > 0)
	p.depth -= 1
}

emit_node :: proc(
	p: ^Parser,
	kind: ast.Ast_Kind,
	flags: ast.Node_Flags,
	data: ast.Ast_Data,
	span: base.Byte_Span,
) -> base.Node_Id {
	if ast.ast_node_count(p.ast_mod) >= base.MAX_AST_NODES {
		if !p.node_limit_hit {
			p.node_limit_hit = true
			emit_error(p, .E0025_Max_Ast_Nodes_Exceeded, span, "maximum AST node limit exceeded")
		}
		return base.INVALID_NODE
	}
	id, ok := ast.ast_push_node(p.ast_mod, kind, flags, data, span)
	if !ok {
		if !p.node_limit_hit {
			p.node_limit_hit = true
			emit_error(p, .E0025_Max_Ast_Nodes_Exceeded, span, "AST node pool capacity exceeded")
		}
		return base.INVALID_NODE
	}
	if p.counters != nil {
		p.counters.ast_nodes_allocated += 1
	}
	return id
}

emit_error_node :: proc(p: ^Parser, span: base.Byte_Span) -> base.Node_Id {
	return emit_node(p, .Error, {}, {}, span)
}

emit_extra_slice :: proc(p: ^Parser, items: []u32) -> (ast.Extra_Range, bool) {
	rng, ok := ast.ast_push_extra_slice(p.ast_mod, items)
	if !ok {
		if !p.node_limit_hit {
			p.node_limit_hit = true
			emit_error(p, .E0028_Max_Capacity_Exceeded, cur_span(p), "AST extra pool exceeded")
		}
		return ast.Extra_Range{}, false
	}
	return rng, true
}

emit_extra_pair :: proc(p: ^Parser, first: u32, second: u32) -> (u32, bool) {
	pair := [2]u32{first, second}
	rng, ok := emit_extra_slice(p, pair[:])
	return rng.start, ok
}

emit_int_node :: proc(
	p: ^Parser,
	kind: ast.Ast_Kind,
	val: i64,
	flags_in: ast.Node_Flags,
	span: base.Byte_Span,
) -> base.Node_Id {
	assert(kind == .Lit_Int || kind == .Pat_Lit_Int)
	flags := flags_in
	if val >= i64(min(i32)) && val <= i64(max(i32)) {
		return emit_node(p, kind, flags, ast.Ast_Data{a = u32(i32(val))}, span)
	}
	idx, ok := ast.ast_push_i64(p.ast_mod, val)
	if !ok {
		if !p.node_limit_hit {
			p.node_limit_hit = true
			emit_error(p, .E0028_Max_Capacity_Exceeded, span, "AST integer pool capacity exceeded")
		}
		return base.INVALID_NODE
	}
	flags += {.Out_Of_Line_Pool}
	return emit_node(p, kind, flags, ast.Ast_Data{a = idx}, span)
}

emit_float_node :: proc(
	p: ^Parser,
	kind: ast.Ast_Kind,
	val: f64,
	flags_in: ast.Node_Flags,
	span: base.Byte_Span,
) -> base.Node_Id {
	assert(kind == .Lit_Float || kind == .Pat_Lit_Float)
	idx, ok := ast.ast_push_f64(p.ast_mod, val)
	if !ok {
		if !p.node_limit_hit {
			p.node_limit_hit = true
			emit_error(p, .E0028_Max_Capacity_Exceeded, span, "AST float pool capacity exceeded")
		}
		return base.INVALID_NODE
	}
	return emit_node(p, kind, flags_in + {.Out_Of_Line_Pool}, ast.Ast_Data{a = idx}, span)
}

emit_string_token_node :: proc(
	p: ^Parser,
	kind: ast.Ast_Kind,
	tok: lexer.Stream_Token,
) -> base.Node_Id {
	assert(kind == .Lit_String || kind == .Pat_Lit_String)
	span := tok_span(p, tok)
	if .Has_Escapes in tok.flags || .Is_Raw in tok.flags {
		decoded := lexer.lexer_get_decoded_string(&p.lx, tok)
		arena_span, ok := ast.ast_push_str_bytes(p.ast_mod, transmute([]u8)decoded)
		if !ok {
			if !p.node_limit_hit {
				p.node_limit_hit = true
				emit_error(p, .E0028_Max_Capacity_Exceeded, span, "AST string arena exceeded")
			}
			return base.INVALID_NODE
		}
		return emit_node(
			p,
			kind,
			{.In_Str_Arena},
			ast.Ast_Data{a = arena_span.start_bytes, b = arena_span.end_bytes},
			span,
		)
	}
	offset := u32(tok.payload >> 32)
	length := u32(tok.payload & 0xffff_ffff)
	return emit_node(p, kind, {}, ast.Ast_Data{a = offset, b = offset + length}, span)
}

expect_tok :: proc(
	p: ^Parser,
	kind: lexer.Token_Kind,
	code: base.Diag_Code,
	message: string,
) -> (lexer.Stream_Token, bool) {
	if peek_tok(p, 0).kind == kind {
		return next_tok(p), true
	}
	if !p.depth_exceeded {
		emit_error(p, code, cur_span(p), message)
	}
	return lexer.Stream_Token{}, false
}

expect_end :: proc(p: ^Parser) -> (lexer.Stream_Token, bool) {
	return expect_tok(p, .Kw_End, .E0016_Expected_End_Keyword, "expected 'end'")
}

expect_close_delim :: proc(p: ^Parser, kind: lexer.Token_Kind) -> (lexer.Stream_Token, bool) {
	return expect_tok(p, kind, .E0017_Expected_Closing_Delimiter, "expected closing delimiter")
}

is_top_level_sync :: proc(kind: lexer.Token_Kind) -> bool {
	switch kind {
	case .Eof, .Kw_Import, .Kw_Export, .Kw_Fn, .Kw_Type, .Kw_Struct, .Kw_Enum, .Kw_Trait,
		.Kw_Effect, .Kw_Handler, .Hash:
		return true
	case .Invalid, .Kw_Do, .Kw_End, .Kw_If, .Kw_Then, .Kw_Else, .Kw_Match, .Kw_With, .Kw_Handle,
		.Kw_Use, .Kw_For, .Kw_In, .Kw_While, .Kw_Loop, .Kw_Break, .Kw_Continue, .Kw_Return,
		.Kw_Defer, .Kw_True, .Kw_False, .Kw_And, .Kw_Or, .Kw_Not, .Ident_Lower, .Ident_Upper,
		.Wildcard, .Int_Lit, .Float_Lit, .String_Lit, .Raw_String_Lit, .String_Start, .String_Mid,
		.String_End, .Fmt_Spec, .LParen, .RParen, .LBracket, .RBracket, .LBrace, .RBrace, .Comma,
		.Colon, .Dot, .Dot_Dot, .Dot_Dot_Eq, .Dot_Dot_Dot, .Arrow, .Fat_Arrow, .Eq, .Eq_Eq,
		.Bang_Eq, .Lt, .Lt_Eq, .Gt, .Gt_Eq, .Bang, .Plus, .Minus, .Star, .Slash, .Percent,
		.Plus_Percent, .Minus_Percent, .Star_Percent, .Plus_Plus, .Pipe, .Caret, .Amp, .Tilde,
		.Shl, .Shr, .Ushr, .Sup_One:
		return false
	}
	unreachable()
}

sync_to_top_level :: proc(p: ^Parser) {
	for !at(p, .Eof) {
		tok := peek_tok(p, 0)
		if is_top_level_sync(tok.kind) && tok_has_newline(tok) {
			return
		}
		_ = next_tok(p)
	}
}

parse_module :: proc(
	source: string,
	ast_mod: ^ast.Ast_Module,
	interner: ^lexer.Local_Interner,
	str_buf: ^base.Byte_Builder,
	diags: ^base.Diag_List,
	counters: ^base.Work_Counters,
	scratch_alloc: mem.Allocator,
	capture_trivia := false,
) -> bool {
	assert(ast_mod != nil)
	assert(interner != nil)
	assert(scratch_alloc.procedure != nil)
	initial_errors := diags.error_count if diags != nil else u32(0)
	p: Parser
	parser_init(
		&p,
		source,
		ast_mod,
		interner,
		str_buf,
		diags,
		counters,
		scratch_alloc,
		capture_trivia,
	)
	defer parser_destroy(&p)
	if counters != nil {
		counters.modules_reparsed += 1
	}
	mark := scratch_list_mark(&p.scratch)
	for !at(&p, .Eof) && !p.node_limit_hit {
		before_pos := peek_tok(&p, 0).start_bytes
		before_kind := peek_tok(&p, 0).kind
		item := parse_module_item(&p)
		if item != base.INVALID_NODE {
			_ = scratch_push(&p, u32(item))
		}
		if p.depth_exceeded {
			sync_to_top_level(&p)
			p.depth_exceeded = false
			continue
		}
		after := peek_tok(&p, 0)
		if after.kind != .Eof && after.start_bytes == before_pos && after.kind == before_kind {
			_ = next_tok(&p)
		}
	}
	rng, rng_ok := emit_extra_slice(&p, scratch_list_slice(&p.scratch, mark))
	scratch_list_pop(&p.scratch, mark)
	if rng_ok {
		src_len := p.lx.source_len
		root := emit_node(
			&p, .Module, {}, ast.Ast_Data{a = rng.start, b = rng.end}, make_span(0, src_len),
		)
		ast_mod.root = root
	}
	if capture_trivia && ast_mod.root != base.INVALID_NODE {
		attach_trivia_to_ast(&p)
	}
	final_errors := diags.error_count if diags != nil else u32(0)
	return final_errors == initial_errors && !p.error_occurred && !p.node_limit_hit
}

parse_signature :: proc(
	source: string,
	ast_mod: ^ast.Ast_Module,
	interner: ^lexer.Local_Interner,
	str_buf: ^base.Byte_Builder,
	diags: ^base.Diag_List,
	counters: ^base.Work_Counters,
	scratch_alloc: mem.Allocator,
) -> (base.Node_Id, bool) {
	assert(ast_mod != nil)
	assert(interner != nil)
	assert(scratch_alloc.procedure != nil)
	initial_errors := diags.error_count if diags != nil else u32(0)
	p: Parser
	parser_init(&p, source, ast_mod, interner, str_buf, diags, counters, scratch_alloc, false)
	defer parser_destroy(&p)
	sig_node := parse_standalone_signature(&p)
	if !at(&p, .Eof) && !p.depth_exceeded {
		emit_error(&p, .E0011_Unexpected_Token, cur_span(&p), "unexpected trailing tokens in sig")
	}
	ast_mod.root = sig_node
	final_errors := diags.error_count if diags != nil else u32(0)
	ok := sig_node != base.INVALID_NODE && final_errors == initial_errors && !p.error_occurred
	return sig_node, ok
}
