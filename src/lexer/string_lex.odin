package lexer

import "core:unicode/utf8"
import "exp:base"

is_literal_lbrace :: proc(src: string, n: u32, brace_pos: u32) -> bool {
	p := brace_pos + 1
	if p >= n {
		return true
	}
	ch := src[p]
	if ch == '\\' || ch == '}' || ch == '\n' || ch == '\r' {
		return true
	}
	if !is_ascii_digit(ch) {
		return false
	}
	for p < n && is_ascii_digit(src[p]) {
		p += 1
	}
	if p >= n {
		return false
	}
	if src[p] == '}' {
		return true
	}
	if src[p] == ',' {
		p += 1
		for p < n && is_ascii_digit(src[p]) {
			p += 1
		}
		if p < n && src[p] == '}' {
			return true
		}
	}
	return false
}

@(private = "file")
push_str_buf_byte :: proc(lx: ^Lexer, b: byte, span: base.Byte_Span, buf_ok: ^bool) {
	if !buf_ok^ || lx.str_buf == nil {
		buf_ok^ = false
		return
	}
	if !base.push_byte(lx.str_buf, b) {
		buf_ok^ = false
		lexer_emit_error(lx, .E0028_Max_Capacity_Exceeded, span, "string buffer capacity exceeded")
	}
}

@(private = "file")
push_str_buf_bytes :: proc(lx: ^Lexer, bytes: []byte, span: base.Byte_Span, buf_ok: ^bool) {
	if len(bytes) == 0 {
		return
	}
	if !buf_ok^ || lx.str_buf == nil {
		buf_ok^ = false
		return
	}
	if !base.push_bytes(lx.str_buf, bytes) {
		buf_ok^ = false
		lexer_emit_error(lx, .E0028_Max_Capacity_Exceeded, span, "string buffer capacity exceeded")
	}
}

@(private = "file")
parse_unicode_escape :: proc(lx: ^Lexer, esc_start: u32) -> (u32, rune, bool) {
	src := lx.source
	n := lx.source_len
	pos := esc_start + 2
	if pos >= n || src[pos] != '{' {
		lexer_emit_error(
			lx,
			.E0005_Invalid_Unicode_Escape,
			base.make_byte_span(esc_start, pos),
			"expected '{' after \\u escape",
		)
		return pos, 0, false
	}
	pos += 1
	codepoint: u32 = 0
	digit_count: u32 = 0
	invalid_char := false
	found_close := false
	for pos < n {
		ch := src[pos]
		if ch == '}' {
			found_close = true
			pos += 1
			break
		}
		if ch == '"' || ch == '\n' || ch == '\r' {
			break
		}
		if d, ok := hex_digit_value(ch); ok {
			if digit_count < 6 {
				codepoint = (codepoint << 4) | u32(d)
			}
			digit_count += 1
		} else {
			invalid_char = true
		}
		pos += 1
	}
	valid_scalar := codepoint <= 0x10_ffff && !(codepoint >= 0xd800 && codepoint <= 0xdfff)
	if !found_close || invalid_char || digit_count == 0 || digit_count > 6 || !valid_scalar {
		lexer_emit_error(
			lx,
			.E0005_Invalid_Unicode_Escape,
			base.make_byte_span(esc_start, pos),
			"invalid unicode escape sequence",
		)
		return pos, 0, false
	}
	return pos, rune(codepoint), true
}

@(private = "file")
decode_simple_escape :: proc(ch: byte) -> (byte, bool) {
	if ch == 'n' {
		return '\n', true
	}
	if ch == 't' {
		return '\t', true
	}
	if ch == 'r' {
		return '\r', true
	}
	if ch == '0' {
		return 0, true
	}
	if ch == '\\' || ch == '"' || ch == '{' || ch == '}' || ch == '$' {
		return ch, true
	}
	return 0, false
}

@(private = "file")
decode_escape_into_buf :: proc(lx: ^Lexer, esc_start: u32, buf_ok: ^bool) -> u32 {
	src := lx.source
	n := lx.source_len
	if esc_start + 1 >= n {
		lexer_emit_error(
			lx,
			.E0004_Invalid_Escape_Sequence,
			base.make_byte_span(esc_start, n),
			"unterminated escape sequence",
		)
		return n
	}
	next := src[esc_start + 1]
	if next == 'u' {
		next_pos, r, ok := parse_unicode_escape(lx, esc_start)
		if ok {
			encoded, width := utf8.encode_rune(r)
			span := base.make_byte_span(esc_start, next_pos)
			push_str_buf_bytes(lx, encoded[:width], span, buf_ok)
		}
		return next_pos
	}
	if decoded, ok := decode_simple_escape(next); ok {
		span := base.make_byte_span(esc_start, esc_start + 2)
		push_str_buf_byte(lx, decoded, span, buf_ok)
		return esc_start + 2
	}
	step := u32(1)
	if next >= 0x80 {
		_, width := utf8.decode_rune_in_string(src[esc_start + 1:])
		if width > 1 {
			step = u32(width)
		}
	}
	end_pos := min(esc_start + 1 + step, n)
	lexer_emit_error(
		lx,
		.E0004_Invalid_Escape_Sequence,
		base.make_byte_span(esc_start, end_pos),
		"invalid escape sequence",
	)
	return end_pos
}

@(private = "file")
finish_string_token :: proc(
	lx: ^Lexer,
	kind: Token_Kind,
	flags: Token_Flags,
	start: u32,
	end: u32,
	content_start: u32,
	content_end: u32,
	has_escapes: bool,
	buf_start: u32,
	buf_ok: bool,
) -> Stream_Token {
	if has_escapes {
		if !buf_ok || lx.str_buf == nil {
			if lx.str_buf != nil {
				lx.str_buf.len_bytes = buf_start
			}
			return make_stream_token(lx, kind, flags, start, end, 0)
		}
		decoded_len := lx.str_buf.len_bytes - buf_start
		payload := (u64(buf_start) << 32) | u64(decoded_len)
		return make_stream_token(lx, kind, flags + {.Has_Escapes}, start, end, payload)
	}
	content_len := content_end - content_start
	payload := (u64(content_start) << 32) | u64(content_len)
	return make_stream_token(lx, kind, flags, start, end, payload)
}

@(private = "file")
flush_string_chunk :: proc(
	lx: ^Lexer,
	chunk_start: u32,
	chunk_end: u32,
	buf_ok: ^bool,
) {
	if chunk_end > chunk_start {
		chunk := transmute([]byte)lx.source[chunk_start:chunk_end]
		push_str_buf_bytes(lx, chunk, base.make_byte_span(chunk_start, chunk_end), buf_ok)
	}
}

@(private = "file")
scan_string_utf8_step :: proc(lx: ^Lexer, pos: u32) -> u32 {
	r, width := utf8.decode_rune_in_string(lx.source[pos:])
	if r == utf8.RUNE_ERROR && width == 1 {
		lexer_emit_error(
			lx,
			.E0010_Invalid_Utf8_Sequence,
			base.make_byte_span(pos, pos + 1),
			"invalid UTF-8 byte sequence in string",
		)
		return pos + 1
	}
	return pos + u32(width)
}

@(private = "file")
begin_string_interp :: proc(
	lx: ^Lexer,
	start: u32,
	pos: u32,
	is_start: bool,
	flags: Token_Flags,
	content_start: u32,
	chunk_start: u32,
	has_escapes: bool,
	buf_start: u32,
	buf_ok: ^bool,
) -> Stream_Token {
	if has_escapes {
		flush_string_chunk(lx, chunk_start, pos, buf_ok)
	}
	lx.interp_stack[lx.interp_depth] = Interp_Frame{}
	lx.interp_depth += 1
	lx.pos = pos + 1
	kind := Token_Kind.String_Start if is_start else Token_Kind.String_Mid
	return finish_string_token(
		lx, kind, flags, start, pos + 1, content_start, pos, has_escapes, buf_start, buf_ok^,
	)
}

scan_string_segment :: proc(
	lx: ^Lexer,
	start: u32,
	is_start: bool,
	flags: Token_Flags,
) -> Stream_Token {
	src := lx.source
	n := lx.source_len
	content_start := start + 1
	pos := content_start
	chunk_start := content_start
	has_escapes := false
	buf_start: u32 = 0
	buf_ok := true
	for pos < n {
		ch := src[pos]
		if ch == '"' {
			if has_escapes {
				flush_string_chunk(lx, chunk_start, pos, &buf_ok)
			}
			lx.pos = pos + 1
			kind := Token_Kind.String_Lit if is_start else Token_Kind.String_End
			return finish_string_token(
				lx, kind, flags, start, pos + 1, content_start, pos, has_escapes, buf_start, buf_ok,
			)
		}
		if ch == '\\' {
			if !has_escapes {
				has_escapes = true
				buf_start = lx.str_buf.len_bytes if lx.str_buf != nil else 0
			}
			flush_string_chunk(lx, chunk_start, pos, &buf_ok)
			pos = decode_escape_into_buf(lx, pos, &buf_ok)
			chunk_start = pos
			continue
		}
		if ch == '{' && !is_literal_lbrace(src, n, pos) {
			if lx.interp_depth < MAX_INTERP_DEPTH {
				return begin_string_interp(
					lx, start, pos, is_start, flags, content_start,
					chunk_start, has_escapes, buf_start, &buf_ok,
				)
			}
			lexer_emit_error(
				lx,
				.E0026_Max_Nesting_Depth_Exceeded,
				base.make_byte_span(pos, pos + 1),
				"string interpolation nesting depth exceeded",
			)
		}
		pos = scan_string_utf8_step(lx, pos) if ch >= 0x80 else pos + 1
	}
	if has_escapes {
		flush_string_chunk(lx, chunk_start, n, &buf_ok)
	}
	lx.pos = n
	lexer_emit_error(
		lx,
		.E0002_Unterminated_String,
		base.make_byte_span(start, n),
		"unterminated string literal",
	)
	kind := Token_Kind.String_Lit if is_start else Token_Kind.String_End
	return finish_string_token(
		lx, kind, flags, start, n, content_start, n, has_escapes, buf_start, buf_ok,
	)
}

@(private = "file")
parse_fmt_align_byte :: proc(ch: byte) -> (Fmt_Align, bool) {
	if ch == '<' {
		return .Left, true
	}
	if ch == '^' {
		return .Center, true
	}
	if ch == '>' {
		return .Right, true
	}
	return .None, false
}

@(private = "file")
parse_fmt_type_byte :: proc(ch: byte) -> (Fmt_Type, bool) {
	if ch == 'x' {
		return .Lower_Hex, true
	}
	if ch == 'X' {
		return .Upper_Hex, true
	}
	if ch == 'b' {
		return .Lower_Bin, true
	}
	if ch == 'B' {
		return .Upper_Bin, true
	}
	if ch == 'o' {
		return .Lower_Oct, true
	}
	if ch == 'O' {
		return .Upper_Oct, true
	}
	if ch == 'e' {
		return .Lower_Exp, true
	}
	if ch == 'E' {
		return .Upper_Exp, true
	}
	if ch == 'f' {
		return .Lower_Fixed, true
	}
	if ch == 'F' {
		return .Upper_Fixed, true
	}
	if ch == 'g' {
		return .Lower_General, true
	}
	if ch == 'G' {
		return .Upper_General, true
	}
	if ch == '?' {
		return .Debug, true
	}
	return .None, false
}

@(private = "file")
parse_fmt_u15 :: proc(text: string, pos_in: int, max_val: u16) -> (u16, int, bool, bool) {
	pos := pos_in
	n := len(text)
	val: u32 = 0
	has_digits := false
	for pos < n && is_ascii_digit(text[pos]) {
		has_digits = true
		val = val * 10 + u32(text[pos] - '0')
		if val > u32(max_val) {
			return 0, pos, true, false
		}
		pos += 1
	}
	return u16(val), pos, has_digits, true
}

@(private = "file")
parse_fmt_fill_align :: proc(text: string, spec: ^Format_Spec) -> (int, bool) {
	n := len(text)
	if n == 0 {
		return 0, true
	}
	r0, w0 := utf8.decode_rune_in_string(text)
	if r0 == utf8.RUNE_ERROR && w0 == 1 {
		return 0, false
	}
	if w0 < n {
		if align, ok := parse_fmt_align_byte(text[w0]); ok {
			if r0 == '{' || r0 == '}' {
				return 0, false
			}
			spec.fill = r0
			spec.flags += {.Has_Fill}
			spec.align = align
			return w0 + 1, true
		}
	}
	if w0 == 1 {
		if align, ok := parse_fmt_align_byte(text[0]); ok {
			spec.align = align
			return 1, true
		}
	}
	return 0, true
}

parse_format_spec :: proc(text: string) -> (Format_Spec, bool) {
	spec := Format_Spec{}
	n := len(text)
	pos, fa_ok := parse_fmt_fill_align(text, &spec)
	if !fa_ok {
		return {}, false
	}
	if pos < n {
		if text[pos] == '+' {
			spec.sign = .Plus
			pos += 1
		} else if text[pos] == '-' {
			spec.sign = .Minus
			pos += 1
		} else if text[pos] == ' ' {
			spec.sign = .Space
			pos += 1
		}
	}
	if pos < n && text[pos] == '#' {
		spec.flags += {.Alternate}
		pos += 1
	}
	if pos < n && text[pos] == '0' {
		spec.flags += {.Zero_Pad}
		pos += 1
	}
	width, after_w, has_w, w_ok := parse_fmt_u15(text, pos, MAX_FMT_WIDTH)
	if !w_ok {
		return {}, false
	}
	if has_w {
		spec.width = width
		spec.flags += {.Has_Width}
	}
	pos = after_w
	if pos < n && text[pos] == '.' {
		pos += 1
		prec, after_p, has_p, p_ok := parse_fmt_u15(text, pos, MAX_FMT_PRECISION)
		if !p_ok || !has_p {
			return {}, false
		}
		spec.precision = prec
		spec.flags += {.Has_Precision}
		pos = after_p
	}
	if pos < n {
		kind, kind_ok := parse_fmt_type_byte(text[pos])
		if !kind_ok {
			return {}, false
		}
		spec.kind = kind
		pos += 1
	}
	if pos != n {
		return {}, false
	}
	return spec, true
}

scan_format_spec :: proc(lx: ^Lexer, flags: Token_Flags) -> Stream_Token {
	start := lx.pos
	src := lx.source
	n := lx.source_len
	assert(start < n && src[start] == ':')
	pos := start + 1
	for pos < n {
		ch := src[pos]
		if ch == '}' || ch == '\n' || ch == '\r' || ch == '"' {
			break
		}
		pos += 1
	}
	lx.pos = pos
	spec_text := src[start + 1 : pos]
	spec, ok := parse_format_spec(spec_text)
	if !ok || pos >= n || src[pos] != '}' {
		lexer_emit_error(
			lx,
			.E0009_Invalid_Format_Spec,
			base.make_byte_span(start, pos),
			"invalid format specifier in string interpolation",
		)
		return make_stream_token(lx, .Fmt_Spec, flags, start, pos, 0)
	}
	return make_stream_token(lx, .Fmt_Spec, flags, start, pos, pack_format_spec(spec))
}

@(private = "file")
find_raw_string_end :: proc(lx: ^Lexer, body_start: u32) -> (u32, bool, bool) {
	src := lx.source
	n := lx.source_len
	pos := body_start
	has_newline := false
	for pos < n {
		ch := src[pos]
		if ch == '\'' && pos + 2 < n && src[pos + 1] == '\'' && src[pos + 2] == '\'' {
			return pos, has_newline, true
		}
		if ch == '\n' {
			has_newline = true
			pos += 1
			continue
		}
		if ch >= 0x80 {
			r, width := utf8.decode_rune_in_string(src[pos:])
			if r == utf8.RUNE_ERROR && width == 1 {
				lexer_emit_error(
					lx,
					.E0010_Invalid_Utf8_Sequence,
					base.make_byte_span(pos, pos + 1),
					"invalid UTF-8 byte sequence in raw string",
				)
				pos += 1
			} else {
				pos += u32(width)
			}
			continue
		}
		pos += 1
	}
	return n, has_newline, false
}

@(private = "file")
is_line_blank :: proc(src: string, start: u32, end: u32) -> bool {
	for i := start; i < end; i += 1 {
		if src[i] != ' ' && src[i] != '\t' {
			return false
		}
	}
	return true
}

@(private = "file")
dedent_raw_lines_into_buf :: proc(
	lx: ^Lexer,
	content_start: u32,
	content_end: u32,
	indent_prefix: string,
	buf_ok: ^bool,
) {
	src := lx.source
	indent_len := u32(len(indent_prefix))
	pos := content_start
	for pos < content_end {
		line_start := pos
		for pos < content_end && src[pos] != '\n' {
			pos += 1
		}
		line_end := pos
		has_lf := pos < content_end && src[pos] == '\n'
		if has_lf {
			pos += 1
		}
		trimmed_end := line_end
		if trimmed_end > line_start && src[trimmed_end - 1] == '\r' {
			trimmed_end -= 1
		}
		if !is_line_blank(src, line_start, trimmed_end) {
			strip: u32 = 0
			avail := trimmed_end - line_start
			limit := min(indent_len, avail)
			for strip < limit && src[line_start + strip] == indent_prefix[strip] {
				strip += 1
			}
			out_start := line_start + strip
			if trimmed_end > out_start {
				chunk := transmute([]byte)src[out_start:trimmed_end]
				push_str_buf_bytes(lx, chunk, base.make_byte_span(out_start, trimmed_end), buf_ok)
			}
		}
		if has_lf {
			push_str_buf_byte(lx, '\n', base.make_byte_span(line_end, line_end + 1), buf_ok)
		}
	}
}

@(private = "file")
compute_raw_content_bounds :: proc(
	src: string,
	body_start: u32,
	close_pos: u32,
) -> (u32, u32, string) {
	content_start := body_start
	if content_start < close_pos && src[content_start] == '\n' {
		content_start += 1
	} else if content_start + 1 < close_pos &&
		src[content_start] == '\r' &&
		src[content_start + 1] == '\n' {
		content_start += 2
	}
	close_line_start := close_pos
	for close_line_start > content_start && src[close_line_start - 1] != '\n' {
		close_line_start -= 1
	}
	indent_end := close_line_start
	for indent_end < close_pos && (src[indent_end] == ' ' || src[indent_end] == '\t') {
		indent_end += 1
	}
	indent_prefix := src[close_line_start:indent_end]
	content_end := close_pos
	if indent_end == close_pos {
		content_end = close_line_start
		if content_end > content_start && src[content_end - 1] == '\n' {
			content_end -= 1
			if content_end > content_start && src[content_end - 1] == '\r' {
				content_end -= 1
			}
		}
	}
	return content_start, content_end, indent_prefix
}

scan_raw_string :: proc(lx: ^Lexer, flags: Token_Flags) -> Stream_Token {
	start := lx.pos
	src := lx.source
	body_start := start + 3
	close_pos, has_newline, found := find_raw_string_end(lx, body_start)
	if !found {
		lx.pos = lx.source_len
		lexer_emit_error(
			lx,
			.E0003_Unterminated_Raw_String,
			base.make_byte_span(start, lx.source_len),
			"unterminated raw string literal",
		)
		return make_stream_token(lx, .Raw_String_Lit, flags, start, lx.source_len, 0)
	}
	end := close_pos + 3
	lx.pos = end
	buf_start := lx.str_buf.len_bytes if lx.str_buf != nil else 0
	buf_ok := true
	if !has_newline {
		if close_pos > body_start {
			chunk := transmute([]byte)src[body_start:close_pos]
			push_str_buf_bytes(lx, chunk, base.make_byte_span(body_start, close_pos), &buf_ok)
		}
	} else {
		content_start, content_end, indent_prefix := compute_raw_content_bounds(
			src,
			body_start,
			close_pos,
		)
		dedent_raw_lines_into_buf(lx, content_start, content_end, indent_prefix, &buf_ok)
	}
	if !buf_ok || lx.str_buf == nil {
		if lx.str_buf != nil {
			lx.str_buf.len_bytes = buf_start
		}
		return make_stream_token(lx, .Raw_String_Lit, flags, start, end, 0)
	}
	decoded_len := lx.str_buf.len_bytes - buf_start
	payload := (u64(buf_start) << 32) | u64(decoded_len)
	return make_stream_token(lx, .Raw_String_Lit, flags + {.Is_Raw}, start, end, payload)
}
