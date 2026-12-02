package lexer

import "core:mem"
import "core:unicode/utf8"
import "exp:base"

RING_CAP               :: u32(512)
RING_MASK              :: u32(511)
LEX_BATCH_SIZE         :: u32(128)
RING_REFILL_THRESHOLD  :: u32(64)
MAX_LOOKAHEAD_TOKENS   :: u32(4096)
MAX_LONG_TOKENS        :: u32(256)
MAX_INTERP_DEPTH       :: u32(32)
MAX_INTERP_DELIM_DEPTH :: u16(4096)
MAX_TRIVIA_COUNT       :: u32(1_048_576)

Interp_Frame :: struct {
	brace_depth:   u16,
	paren_depth:   u16,
	bracket_depth: u16,
}

Lexer :: struct {
	source:               string,
	source_len:           u32,
	pos:                  u32,
	interner:             ^Local_Interner,
	str_buf:              ^base.Byte_Builder,
	diags:                ^base.Diag_List,
	counters:             ^base.Work_Counters,
	scratch_alloc:        mem.Allocator,
	capture_trivia:       bool,
	eof_reached:          bool,
	token_limit_reported: bool,
	lookahead_reported:   bool,
	trivia_truncated:     bool,
	total_tokens_lexed:   u32,

	ring:                 [RING_CAP]Stream_Token,
	ring_head:            u32,
	ring_count:           u32,

	spill:                []Stream_Token,
	spill_head:           u32,
	spill_count:          u32,

	long_lens:            [MAX_LONG_TOKENS]u32,
	long_len_count:       u32,

	interp_stack:         [MAX_INTERP_DEPTH]Interp_Frame,
	interp_depth:         u32,

	trivia:               []Trivia_Raw,
	trivia_count:         u32,
}

lexer_emit_error :: proc(lx: ^Lexer, code: base.Diag_Code, span: base.Byte_Span, message: string) {
	if lx.diags == nil {
		return
	}
	base.push_diag(
		lx.diags,
		base.Diagnostic{
			code     = code,
			severity = .Error,
			span     = span,
			message  = message,
		},
	)
}

@(private = "file")
lexer_grow_trivia :: proc(lx: ^Lexer) -> bool {
	if lx.trivia_count < u32(len(lx.trivia)) {
		return true
	}
	if lx.trivia_count >= MAX_TRIVIA_COUNT {
		lx.trivia_truncated = true
		return false
	}
	new_cap := max(u32(64), u32(len(lx.trivia)))
	if new_cap > MAX_TRIVIA_COUNT {
		new_cap = MAX_TRIVIA_COUNT
	}
	if new_cap <= lx.trivia_count {
		if new_cap > MAX_TRIVIA_COUNT / 2 {
			new_cap = MAX_TRIVIA_COUNT
		} else {
			new_cap *= 2
		}
	}
	new_bytes, mul_ok := base.checked_mul_u32(new_cap, u32(size_of(Trivia_Raw)))
	if !mul_ok {
		lx.trivia_truncated = true
		return false
	}
	raw_buf: []byte
	err: mem.Allocator_Error
	if len(lx.trivia) == 0 {
		raw_buf, err = lx.scratch_alloc.procedure(
			lx.scratch_alloc.data,
			.Alloc_Non_Zeroed,
			int(new_bytes),
			align_of(Trivia_Raw),
			nil,
			0,
		)
	} else {
		raw_buf, err = lx.scratch_alloc.procedure(
			lx.scratch_alloc.data,
			.Resize_Non_Zeroed,
			int(new_bytes),
			align_of(Trivia_Raw),
			raw_data(lx.trivia),
			len(lx.trivia) * size_of(Trivia_Raw),
		)
	}
	if err != nil {
		lx.trivia_truncated = true
		return false
	}
	lx.trivia = ([^]Trivia_Raw)(raw_data(raw_buf))[:new_cap]
	return true
}

@(private = "file")
lexer_push_trivia :: proc(lx: ^Lexer, kind: Trivia_Kind, start_bytes: u32, end_bytes: u32) {
	if !lx.capture_trivia {
		return
	}
	if !lexer_grow_trivia(lx) {
		return
	}
	lx.trivia[lx.trivia_count] = Trivia_Raw{
		kind = kind,
		span = base.make_byte_span(start_bytes, end_bytes),
	}
	lx.trivia_count += 1
}

lexer_init :: proc(
	lx: ^Lexer,
	source: string,
	interner: ^Local_Interner,
	str_buf: ^base.Byte_Builder,
	diags: ^base.Diag_List,
	counters: ^base.Work_Counters,
	scratch_alloc: mem.Allocator,
	capture_trivia := false,
) {
	assert(lx != nil)
	assert(interner != nil)
	assert(scratch_alloc.procedure != nil)
	lx^ = Lexer{
		interner       = interner,
		str_buf        = str_buf,
		diags          = diags,
		counters       = counters,
		scratch_alloc  = scratch_alloc,
		capture_trivia = capture_trivia,
	}
	if len(source) > int(base.MAX_SOURCE_BYTES) {
		lexer_emit_error(
			lx,
			.E0023_Max_Source_Size_Exceeded,
			base.make_byte_span(0, 0),
			"source file exceeds maximum size limit",
		)
		lx.eof_reached = true
		return
	}
	lx.source = source
	lx.source_len = u32(len(source))
	if lx.source_len >= 2 && source[0] == '#' && source[1] == '!' {
		p := u32(2)
		for p < lx.source_len && source[p] != '\n' {
			p += 1
		}
		lexer_push_trivia(lx, .Shebang, 0, p)
		lx.pos = p
	}
}

lexer_destroy :: proc(lx: ^Lexer) {
	assert(lx != nil)
	if len(lx.spill) > 0 {
		mem.free_with_size(
			raw_data(lx.spill),
			len(lx.spill) * size_of(Stream_Token),
			lx.scratch_alloc,
		)
	}
	if len(lx.trivia) > 0 {
		mem.free_with_size(
			raw_data(lx.trivia),
			len(lx.trivia) * size_of(Trivia_Raw),
			lx.scratch_alloc,
		)
	}
	lx^ = {}
}

make_stream_token :: proc(
	lx: ^Lexer,
	kind: Token_Kind,
	flags: Token_Flags,
	start_bytes: u32,
	end_bytes: u32,
	payload: u64 = 0,
) -> Stream_Token {
	assert(start_bytes <= end_bytes)
	assert(end_bytes <= lx.source_len)
	length := end_bytes - start_bytes
	tok_flags := flags
	encoded_len: u16
	if length <= u32(max(u16)) {
		encoded_len = u16(length)
	} else if lx.long_len_count < MAX_LONG_TOKENS {
		idx := lx.long_len_count
		lx.long_lens[idx] = length
		lx.long_len_count += 1
		tok_flags += {.Long_Length}
		encoded_len = u16(idx)
	} else {
		lexer_emit_error(
			lx,
			.E0028_Max_Capacity_Exceeded,
			base.make_byte_span(start_bytes, end_bytes),
			"maximum number of long tokens exceeded",
		)
		encoded_len = max(u16)
	}
	return Stream_Token{
		kind        = kind,
		flags       = tok_flags,
		len_bytes   = encoded_len,
		start_bytes = start_bytes,
		payload     = payload,
	}
}

@(private = "file")
make_eof_token :: proc(lx: ^Lexer, flags: Token_Flags = {}) -> Stream_Token {
	return Stream_Token{
		kind        = .Eof,
		flags       = flags,
		len_bytes   = 0,
		start_bytes = lx.source_len,
		payload     = 0,
	}
}

@(private = "file")
skip_whitespace_and_trivia :: proc(lx: ^Lexer) -> bool {
	src := lx.source
	n := lx.source_len
	pos := lx.pos
	seen_newline := false
	nl_count: u32 = 0
	line_start := pos
	for pos < n {
		ch := src[pos]
		if ch == ' ' || ch == '\t' || ch == '\r' {
			pos += 1
			continue
		}
		if ch == '\n' {
			if nl_count >= 1 && lx.capture_trivia {
				lexer_push_trivia(lx, .Blank_Line, line_start, pos)
			}
			seen_newline = true
			nl_count += 1
			pos += 1
			line_start = pos
			continue
		}
		if ch == '-' && pos + 1 < n && src[pos + 1] == '-' {
			comment_start := pos
			is_doc := pos + 2 < n && src[pos + 2] == '-'
			pos += 3 if is_doc else 2
			for pos < n && src[pos] != '\n' {
				pos += 1
			}
			if lx.capture_trivia {
				kind := Trivia_Kind.Doc_Comment if is_doc else Trivia_Kind.Line_Comment
				lexer_push_trivia(lx, kind, comment_start, pos)
			}
			nl_count = 0
			continue
		}
		break
	}
	lx.pos = pos
	return seen_newline
}

@(private = "file")
scan_ident_token :: proc(lx: ^Lexer, flags: Token_Flags, is_upper: bool) -> Stream_Token {
	src := lx.source
	n := lx.source_len
	start := lx.pos
	pos := start
	hash := base.FNV1A_OFFSET_BASIS_64
	for pos < n && is_ascii_ident_continue(src[pos]) {
		hash ~= u64(src[pos])
		hash *= base.FNV1A_PRIME_64
		pos += 1
	}
	lx.pos = pos
	text := src[start:pos]
	if !is_upper {
		if len(text) == 1 && text[0] == '_' {
			return make_stream_token(lx, .Wildcard, flags, start, pos, u64(SYM_WILDCARD))
		}
		if kw_kind, kw_id, is_kw := lookup_keyword(text); is_kw {
			return make_stream_token(lx, kw_kind, flags, start, pos, u64(kw_id))
		}
		if ctx_id, is_ctx := lookup_contextual_ident(text); is_ctx {
			return make_stream_token(lx, .Ident_Lower, flags, start, pos, u64(ctx_id))
		}
	} else if len(text) == 4 && text == "Fail" {
		return make_stream_token(lx, .Ident_Upper, flags, start, pos, u64(SYM_FAIL_EFF))
	}
	id, ok := intern_slice_local_only(lx.interner, src, start, pos - start, fold_hash_u32(hash))
	if !ok {
		lexer_emit_error(
			lx,
			.E0028_Max_Capacity_Exceeded,
			base.make_byte_span(start, pos),
			"identifier interner capacity exceeded",
		)
	}
	kind := Token_Kind.Ident_Upper if is_upper else Token_Kind.Ident_Lower
	return make_stream_token(lx, kind, flags, start, pos, u64(id))
}

@(private = "file")
lookup_contextual_ident :: proc(text: string) -> (base.Str_Id, bool) {
	switch len(text) {
	case 4:
		if text == "self" {
			return SYM_SELF, true
		}
		if text == "fail" {
			return SYM_FAIL, true
		}
	case 5:
		if text == "value" {
			return SYM_VALUE, true
		}
		if text == "where" {
			return SYM_WHERE, true
		}
		if text == "raise" {
			return SYM_RAISE, true
		}
	case 8:
		if text == "distinct" {
			return SYM_DISTINCT, true
		}
	}
	return base.INVALID_STR, false
}

@(private = "file")
guard_inc_interp_depth :: proc(lx: ^Lexer, depth: ^u16, start: u32) {
	if depth^ < MAX_INTERP_DELIM_DEPTH {
		depth^ += 1
		return
	}
	lexer_emit_error(
		lx,
		.E0026_Max_Nesting_Depth_Exceeded,
		base.make_byte_span(start, start + 1),
		"delimiter nesting depth inside string interpolation exceeded",
	)
}

@(private = "file")
scan_delim_or_colon :: proc(
	lx: ^Lexer,
	start: u32,
	ch: byte,
	flags: Token_Flags,
) -> (Stream_Token, bool) {
	if ch == '(' {
		if lx.interp_depth > 0 {
			guard_inc_interp_depth(lx, &lx.interp_stack[lx.interp_depth - 1].paren_depth, start)
		}
		lx.pos = start + 1
		return make_stream_token(lx, .LParen, flags, start, start + 1), true
	}
	if ch == ')' {
		if lx.interp_depth > 0 && lx.interp_stack[lx.interp_depth - 1].paren_depth > 0 {
			lx.interp_stack[lx.interp_depth - 1].paren_depth -= 1
		}
		lx.pos = start + 1
		return make_stream_token(lx, .RParen, flags, start, start + 1), true
	}
	if ch == '[' {
		if lx.interp_depth > 0 {
			guard_inc_interp_depth(lx, &lx.interp_stack[lx.interp_depth - 1].bracket_depth, start)
		}
		lx.pos = start + 1
		return make_stream_token(lx, .LBracket, flags, start, start + 1), true
	}
	if ch == ']' {
		if lx.interp_depth > 0 && lx.interp_stack[lx.interp_depth - 1].bracket_depth > 0 {
			lx.interp_stack[lx.interp_depth - 1].bracket_depth -= 1
		}
		lx.pos = start + 1
		return make_stream_token(lx, .RBracket, flags, start, start + 1), true
	}
	if ch == '{' {
		if lx.interp_depth > 0 {
			guard_inc_interp_depth(lx, &lx.interp_stack[lx.interp_depth - 1].brace_depth, start)
		}
		lx.pos = start + 1
		return make_stream_token(lx, .LBrace, flags, start, start + 1), true
	}
	if ch == '}' {
		if lx.interp_depth > 0 {
			frame := &lx.interp_stack[lx.interp_depth - 1]
			if frame.brace_depth > 0 {
				frame.brace_depth -= 1
				lx.pos = start + 1
				return make_stream_token(lx, .RBrace, flags, start, start + 1), true
			}
			lx.interp_depth -= 1
			return scan_string_segment(lx, start, false, flags), true
		}
		lx.pos = start + 1
		return make_stream_token(lx, .RBrace, flags, start, start + 1), true
	}
	if ch == ':' {
		if lx.interp_depth > 0 {
			frame := lx.interp_stack[lx.interp_depth - 1]
			if frame.brace_depth == 0 && frame.paren_depth == 0 && frame.bracket_depth == 0 {
				return scan_format_spec(lx, flags), true
			}
		}
		lx.pos = start + 1
		return make_stream_token(lx, .Colon, flags, start, start + 1), true
	}
	return Stream_Token{}, false
}

@(private = "file")
emit_op_token :: proc(
	lx: ^Lexer,
	kind: Token_Kind,
	flags: Token_Flags,
	start: u32,
	width: u32,
) -> (Stream_Token, bool) {
	lx.pos = start + width
	return make_stream_token(lx, kind, flags, start, start + width), true
}

@(private = "file")
scan_multi_char_op :: proc(
	lx: ^Lexer,
	start: u32,
	ch: byte,
	flags: Token_Flags,
) -> (Stream_Token, bool) {
	src := lx.source
	n := lx.source_len
	next := src[start + 1] if start + 1 < n else byte(0)
	if ch == '.' {
		if next == '.' {
			if start + 2 < n && src[start + 2] == '.' {
				return emit_op_token(lx, .Dot_Dot_Dot, flags, start, 3)
			}
			if start + 2 < n && src[start + 2] == '=' {
				return emit_op_token(lx, .Dot_Dot_Eq, flags, start, 3)
			}
			return emit_op_token(lx, .Dot_Dot, flags, start, 2)
		}
		return emit_op_token(lx, .Dot, flags, start, 1)
	}
	if ch == '-' {
		if next == '>' {
			return emit_op_token(lx, .Arrow, flags, start, 2)
		}
		if next == '%' {
			return emit_op_token(lx, .Minus_Percent, flags, start, 2)
		}
		return emit_op_token(lx, .Minus, flags, start, 1)
	}
	if ch == '+' {
		if next == '+' {
			return emit_op_token(lx, .Plus_Plus, flags, start, 2)
		}
		if next == '%' {
			return emit_op_token(lx, .Plus_Percent, flags, start, 2)
		}
		return emit_op_token(lx, .Plus, flags, start, 1)
	}
	if ch == '*' {
		if next == '%' {
			return emit_op_token(lx, .Star_Percent, flags, start, 2)
		}
		return emit_op_token(lx, .Star, flags, start, 1)
	}
	if ch == '=' {
		if next == '=' {
			return emit_op_token(lx, .Eq_Eq, flags, start, 2)
		}
		if next == '>' {
			return emit_op_token(lx, .Fat_Arrow, flags, start, 2)
		}
		return emit_op_token(lx, .Eq, flags, start, 1)
	}
	return Stream_Token{}, false
}

@(private = "file")
scan_cmp_and_single_op :: proc(
	lx: ^Lexer,
	start: u32,
	ch: byte,
	flags: Token_Flags,
) -> (Stream_Token, bool) {
	src := lx.source
	n := lx.source_len
	next := src[start + 1] if start + 1 < n else byte(0)
	if ch == '!' {
		if next == '=' {
			return emit_op_token(lx, .Bang_Eq, flags, start, 2)
		}
		return emit_op_token(lx, .Bang, flags, start, 1)
	}
	if ch == '<' {
		if next == '<' {
			return emit_op_token(lx, .Shl, flags, start, 2)
		}
		if next == '=' {
			return emit_op_token(lx, .Lt_Eq, flags, start, 2)
		}
		return emit_op_token(lx, .Lt, flags, start, 1)
	}
	if ch == '>' {
		if next == '>' {
			if start + 2 < n && src[start + 2] == '>' {
				return emit_op_token(lx, .Ushr, flags, start, 3)
			}
			return emit_op_token(lx, .Shr, flags, start, 2)
		}
		if next == '=' {
			return emit_op_token(lx, .Gt_Eq, flags, start, 2)
		}
		return emit_op_token(lx, .Gt, flags, start, 1)
	}
	if ch == ',' {
		return emit_op_token(lx, .Comma, flags, start, 1)
	}
	if ch == '#' {
		return emit_op_token(lx, .Hash, flags, start, 1)
	}
	if ch == '/' {
		return emit_op_token(lx, .Slash, flags, start, 1)
	}
	if ch == '%' {
		return emit_op_token(lx, .Percent, flags, start, 1)
	}
	if ch == '|' {
		return emit_op_token(lx, .Pipe, flags, start, 1)
	}
	if ch == '^' {
		return emit_op_token(lx, .Caret, flags, start, 1)
	}
	if ch == '&' {
		return emit_op_token(lx, .Amp, flags, start, 1)
	}
	if ch == '~' {
		return emit_op_token(lx, .Tilde, flags, start, 1)
	}
	return Stream_Token{}, false
}

@(private = "file")
scan_non_ascii_token :: proc(lx: ^Lexer, start: u32, flags: Token_Flags) -> Stream_Token {
	src := lx.source
	n := lx.source_len
	if src[start] == 0xc2 && start + 1 < n && src[start + 1] == 0xb9 {
		lx.pos = start + 2
		return make_stream_token(lx, .Sup_One, flags, start, start + 2)
	}
	r, width := utf8.decode_rune_in_string(src[start:])
	if r == utf8.RUNE_ERROR && width == 1 {
		lx.pos = start + 1
		lexer_emit_error(
			lx,
			.E0010_Invalid_Utf8_Sequence,
			base.make_byte_span(start, start + 1),
			"invalid UTF-8 byte sequence",
		)
		return make_stream_token(lx, .Invalid, flags, start, start + 1)
	}
	end := min(start + u32(width), n)
	lx.pos = end
	lexer_emit_error(
		lx,
		.E0001_Invalid_Character,
		base.make_byte_span(start, end),
		"unexpected character",
	)
	return make_stream_token(lx, .Invalid, flags, start, end)
}

@(private = "file")
scan_eof_or_limit :: proc(lx: ^Lexer, flags: Token_Flags) -> (Stream_Token, bool) {
	if lx.pos >= lx.source_len {
		if lx.interp_depth > 0 {
			lx.interp_depth = 0
			lexer_emit_error(
				lx,
				.E0002_Unterminated_String,
				base.make_byte_span(lx.source_len, lx.source_len),
				"unterminated string interpolation",
			)
		}
		lx.eof_reached = true
		return make_eof_token(lx, flags), true
	}
	if lx.total_tokens_lexed >= base.MAX_TOKENS {
		if !lx.token_limit_reported {
			lx.token_limit_reported = true
			lexer_emit_error(
				lx,
				.E0024_Max_Tokens_Exceeded,
				base.make_byte_span(lx.pos, lx.pos),
				"maximum token count exceeded",
			)
		}
		lx.eof_reached = true
		return make_eof_token(lx, flags), true
	}
	return Stream_Token{}, false
}

@(private = "file")
scan_next_token :: proc(lx: ^Lexer) -> Stream_Token {
	seen_newline := skip_whitespace_and_trivia(lx)
	flags: Token_Flags = {.Leading_Newline} if seen_newline else {}
	if eof_tok, done := scan_eof_or_limit(lx, flags); done {
		return eof_tok
	}
	lx.total_tokens_lexed += 1
	if lx.counters != nil {
		lx.counters.tokens_lexed += 1
	}
	start := lx.pos
	ch := lx.source[start]
	if is_ascii_ident_start_lower(ch) {
		return scan_ident_token(lx, flags, false)
	}
	if is_ascii_ident_start_upper(ch) {
		return scan_ident_token(lx, flags, true)
	}
	if is_ascii_digit(ch) {
		return scan_number_token(lx, flags)
	}
	if ch == '"' {
		return scan_string_segment(lx, start, true, flags)
	}
	if ch == '\'' && start + 2 < lx.source_len &&
		lx.source[start + 1] == '\'' && lx.source[start + 2] == '\'' {
		return scan_raw_string(lx, flags)
	}
	if tok, ok := scan_delim_or_colon(lx, start, ch, flags); ok {
		return tok
	}
	if tok, ok := scan_multi_char_op(lx, start, ch, flags); ok {
		return tok
	}
	if tok, ok := scan_cmp_and_single_op(lx, start, ch, flags); ok {
		return tok
	}
	if ch >= 0x80 {
		return scan_non_ascii_token(lx, start, flags)
	}
	lx.pos = start + 1
	lexer_emit_error(
		lx,
		.E0001_Invalid_Character,
		base.make_byte_span(start, start + 1),
		"unexpected character",
	)
	return make_stream_token(lx, .Invalid, flags, start, start + 1)
}

@(private = "file")
ring_push_batch :: proc(lx: ^Lexer, max_add: u32) {
	assert(lx.ring_count <= RING_CAP)
	count := min(max_add, RING_CAP - lx.ring_count)
	for i := u32(0); i < count && !lx.eof_reached; i += 1 {
		tok := scan_next_token(lx)
		tail := (lx.ring_head + lx.ring_count) & RING_MASK
		lx.ring[tail] = tok
		lx.ring_count += 1
	}
}

@(private = "file")
spill_ensure_capacity :: proc(lx: ^Lexer, needed: u32) -> bool {
	if needed > MAX_LOOKAHEAD_TOKENS {
		return false
	}
	if needed <= u32(len(lx.spill)) {
		return true
	}
	new_cap := max(u32(1024), u32(len(lx.spill)))
	for new_cap < needed {
		if new_cap > MAX_LOOKAHEAD_TOKENS / 2 {
			new_cap = MAX_LOOKAHEAD_TOKENS
			break
		}
		new_cap *= 2
	}
	new_bytes, mul_ok := base.checked_mul_u32(new_cap, u32(size_of(Stream_Token)))
	if !mul_ok {
		return false
	}
	raw_buf, err := lx.scratch_alloc.procedure(
		lx.scratch_alloc.data,
		.Alloc_Non_Zeroed,
		int(new_bytes),
		align_of(Stream_Token),
		nil,
		0,
	)
	if err != nil {
		return false
	}
	new_spill := ([^]Stream_Token)(raw_data(raw_buf))[:new_cap]
	if lx.spill_count > 0 {
		old_mask := u32(len(lx.spill)) - 1
		for i := u32(0); i < lx.spill_count; i += 1 {
			new_spill[i] = lx.spill[(lx.spill_head + i) & old_mask]
		}
	}
	if len(lx.spill) > 0 {
		mem.free_with_size(
			raw_data(lx.spill),
			len(lx.spill) * size_of(Stream_Token),
			lx.scratch_alloc,
		)
	}
	lx.spill = new_spill
	lx.spill_head = 0
	return true
}

@(private = "file")
lexer_peek_spill :: proc(lx: ^Lexer, ahead: u32) -> Stream_Token {
	if ahead >= MAX_LOOKAHEAD_TOKENS {
		if !lx.lookahead_reported {
			lx.lookahead_reported = true
			lexer_emit_error(
				lx,
				.E0028_Max_Capacity_Exceeded,
				base.make_byte_span(lx.pos, lx.pos),
				"lookahead buffer capacity exceeded",
			)
		}
		return make_eof_token(lx)
	}
	needed := ahead + 1
	if lx.spill_count == 0 {
		if !spill_ensure_capacity(lx, needed) {
			lexer_emit_error(
				lx,
				.E0028_Max_Capacity_Exceeded,
				base.make_byte_span(lx.pos, lx.pos),
				"failed to allocate lookahead spill buffer",
			)
			return make_eof_token(lx)
		}
		for i := u32(0); i < lx.ring_count; i += 1 {
			lx.spill[i] = lx.ring[(lx.ring_head + i) & RING_MASK]
		}
		lx.spill_head = 0
		lx.spill_count = lx.ring_count
		lx.ring_head = 0
		lx.ring_count = 0
	} else if needed > u32(len(lx.spill)) {
		if !spill_ensure_capacity(lx, needed) {
			lexer_emit_error(
				lx,
				.E0028_Max_Capacity_Exceeded,
				base.make_byte_span(lx.pos, lx.pos),
				"failed to grow lookahead spill buffer",
			)
			return make_eof_token(lx)
		}
	}
	mask := u32(len(lx.spill)) - 1
	for lx.spill_count <= ahead && !lx.eof_reached {
		tok := scan_next_token(lx)
		tail := (lx.spill_head + lx.spill_count) & mask
		lx.spill[tail] = tok
		lx.spill_count += 1
	}
	if ahead < lx.spill_count {
		return lx.spill[(lx.spill_head + ahead) & mask]
	}
	return make_eof_token(lx)
}

lexer_peek :: proc(lx: ^Lexer, ahead: u32 = 0) -> Stream_Token {
	assert(lx != nil)
	if lx.spill_count == 0 {
		if ahead < RING_CAP {
			if ahead >= lx.ring_count && !lx.eof_reached {
				needed := ahead + 1 - lx.ring_count
				ring_push_batch(lx, max(LEX_BATCH_SIZE, needed))
			}
			if ahead < lx.ring_count {
				return lx.ring[(lx.ring_head + ahead) & RING_MASK]
			}
			return make_eof_token(lx)
		}
		if lx.eof_reached {
			return make_eof_token(lx)
		}
	}
	return lexer_peek_spill(lx, ahead)
}

lexer_next :: proc(lx: ^Lexer) -> Stream_Token {
	assert(lx != nil)
	if lx.spill_count > 0 {
		mask := u32(len(lx.spill)) - 1
		tok := lx.spill[lx.spill_head]
		lx.spill_head = (lx.spill_head + 1) & mask
		lx.spill_count -= 1
		return tok
	}
	if lx.ring_count < RING_REFILL_THRESHOLD && !lx.eof_reached {
		ring_push_batch(lx, LEX_BATCH_SIZE)
	}
	if lx.ring_count == 0 {
		return make_eof_token(lx)
	}
	tok := lx.ring[lx.ring_head]
	lx.ring_head = (lx.ring_head + 1) & RING_MASK
	lx.ring_count -= 1
	return tok
}

lexer_split_head_gt :: proc(lx: ^Lexer) -> (Stream_Token, bool) {
	assert(lx != nil)
	head := lexer_peek(lx, 0)
	if head.kind == .Gt {
		return lexer_next(lx), true
	}
	rep_kind: Token_Kind
	rep_len: u16
	if head.kind == .Shr {
		rep_kind = .Gt
		rep_len = 1
	} else if head.kind == .Ushr {
		rep_kind = .Shr
		rep_len = 2
	} else if head.kind == .Gt_Eq {
		rep_kind = .Eq
		rep_len = 1
	} else {
		return Stream_Token{}, false
	}
	consumed := Stream_Token{
		kind        = .Gt,
		flags       = head.flags,
		len_bytes   = 1,
		start_bytes = head.start_bytes,
		payload     = 0,
	}
	remainder := Stream_Token{
		kind        = rep_kind,
		flags       = {},
		len_bytes   = rep_len,
		start_bytes = head.start_bytes + 1,
		payload     = 0,
	}
	if lx.spill_count > 0 {
		lx.spill[lx.spill_head] = remainder
	} else {
		assert(lx.ring_count > 0)
		lx.ring[lx.ring_head] = remainder
	}
	return consumed, true
}

lexer_get_token_len_bytes :: proc(lx: ^Lexer, tok: Stream_Token) -> u32 {
	assert(lx != nil)
	if .Long_Length in tok.flags {
		idx := u32(tok.len_bytes)
		assert(idx < lx.long_len_count)
		return lx.long_lens[idx]
	}
	return u32(tok.len_bytes)
}

lexer_get_token_span :: proc(lx: ^Lexer, tok: Stream_Token) -> base.Byte_Span {
	assert(lx != nil)
	length := lexer_get_token_len_bytes(lx, tok)
	end_bytes, ok := base.checked_add_u32(tok.start_bytes, length)
	assert(ok)
	assert(end_bytes <= lx.source_len)
	return base.make_byte_span(tok.start_bytes, end_bytes)
}

lexer_get_token_text :: proc(lx: ^Lexer, tok: Stream_Token) -> string {
	span := lexer_get_token_span(lx, tok)
	return lx.source[span.start_bytes:span.end_bytes]
}

lexer_get_decoded_string :: proc(lx: ^Lexer, tok: Stream_Token) -> string {
	assert(lx != nil)
	assert(
		tok.kind == .String_Lit ||
		tok.kind == .Raw_String_Lit ||
		tok.kind == .String_Start ||
		tok.kind == .String_Mid ||
		tok.kind == .String_End,
	)
	offset := u32(tok.payload >> 32)
	length := u32(tok.payload & 0xffff_ffff)
	if length == 0 {
		return ""
	}
	end_bytes, ok := base.checked_add_u32(offset, length)
	assert(ok)
	if .Has_Escapes in tok.flags || .Is_Raw in tok.flags {
		assert(lx.str_buf != nil)
		assert(end_bytes <= lx.str_buf.len_bytes)
		return string(lx.str_buf.data[offset:end_bytes])
	}
	assert(end_bytes <= lx.source_len)
	return lx.source[offset:end_bytes]
}

lexer_get_trivia :: proc(lx: ^Lexer) -> []Trivia_Raw {
	assert(lx != nil)
	assert(lx.trivia_count <= u32(len(lx.trivia)))
	return lx.trivia[:lx.trivia_count]
}
