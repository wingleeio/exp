package lexer

import "core:strconv"
import "exp:base"

MAX_I64_PLUS_ONE_U64 :: u64(0x8000_0000_0000_0000)
FLOAT_SCRATCH_CAP    :: 1024

is_ascii_digit :: proc(ch: byte) -> bool {
	return ch >= '0' && ch <= '9'
}

is_ascii_ident_start_lower :: proc(ch: byte) -> bool {
	return (ch >= 'a' && ch <= 'z') || ch == '_'
}

is_ascii_ident_start_upper :: proc(ch: byte) -> bool {
	return ch >= 'A' && ch <= 'Z'
}

is_ascii_ident_continue :: proc(ch: byte) -> bool {
	return (ch >= 'a' && ch <= 'z') ||
		(ch >= 'A' && ch <= 'Z') ||
		(ch >= '0' && ch <= '9') ||
		ch == '_'
}

hex_digit_value :: proc(ch: byte) -> (u8, bool) {
	if ch >= '0' && ch <= '9' {
		return ch - '0', true
	}
	if ch >= 'a' && ch <= 'f' {
		return ch - 'a' + 10, true
	}
	if ch >= 'A' && ch <= 'F' {
		return ch - 'A' + 10, true
	}
	return 0, false
}

@(private = "file")
radix_digit_value :: proc(ch: byte, radix: u8) -> (u8, bool) {
	if radix == 16 {
		return hex_digit_value(ch)
	}
	if ch >= '0' && ch < '0' + radix {
		return ch - '0', true
	}
	return 0, false
}

@(private = "file")
scan_radix_int :: proc(lx: ^Lexer, start: u32, flags: Token_Flags, radix: u8) -> Stream_Token {
	assert(radix == 2 || radix == 8 || radix == 16)
	pos := start + 2
	src := lx.source
	n := lx.source_len
	shift: uint = 4 if radix == 16 else (3 if radix == 8 else 1)
	max_before_shift := max(u64) >> shift
	value: u64 = 0
	digit_count: u32 = 0
	prev_us := false
	bad_syntax := false
	overflow := false
	for pos < n && is_ascii_ident_continue(src[pos]) {
		ch := src[pos]
		if ch == '_' {
			if digit_count == 0 || prev_us {
				bad_syntax = true
			}
			prev_us = true
		} else if digit, ok := radix_digit_value(ch, radix); ok {
			digit_count += 1
			prev_us = false
			if !overflow {
				if value > max_before_shift {
					overflow = true
				} else {
					value = (value << shift) | u64(digit)
				}
			}
		} else {
			bad_syntax = true
		}
		pos += 1
	}
	if digit_count == 0 || prev_us {
		bad_syntax = true
	}
	lx.pos = pos
	tok_flags := flags + {.Is_Bit_Pattern}
	span := base.make_byte_span(start, pos)
	if bad_syntax {
		lexer_emit_error(lx, .E0006_Invalid_Number_Literal, span, "invalid integer literal")
		return make_stream_token(lx, .Int_Lit, tok_flags, start, pos, 0)
	}
	if overflow {
		lexer_emit_error(
			lx,
			.E0007_Integer_Literal_Overflow,
			span,
			"integer literal exceeds 64-bit range",
		)
		return make_stream_token(lx, .Int_Lit, tok_flags, start, pos, 0)
	}
	return make_stream_token(lx, .Int_Lit, tok_flags, start, pos, value)
}

@(private = "file", rodata)
POW10_EXACT := [23]f64{
	1e0, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10, 1e11,
	1e12, 1e13, 1e14, 1e15, 1e16, 1e17, 1e18, 1e19, 1e20, 1e21, 1e22,
}

@(private = "file")
try_parse_float_fast :: proc(text: string) -> (f64, bool) {
	raw := transmute([]byte)text
	mant: u64 = 0
	sig_digits: u32 = 0
	frac_digits: u32 = 0
	seen_dot := false
	seen_nonzero := false
	for ch in raw {
		if ch == '.' {
			if seen_dot {
				return 0, false
			}
			seen_dot = true
			continue
		}
		if ch < '0' || ch > '9' {
			return 0, false
		}
		if seen_dot {
			frac_digits += 1
		}
		if ch != '0' || seen_nonzero {
			seen_nonzero = true
			sig_digits += 1
			if sig_digits > 15 {
				return 0, false
			}
		}
		mant = mant * 10 + u64(ch - '0')
	}
	if !seen_dot || frac_digits > 22 {
		return 0, false
	}
	val := f64(mant) / POW10_EXACT[frac_digits]
	return base.canonicalize_f64(val), true
}

@(private = "file")
parse_float_exact :: proc(text: string, has_underscore: bool) -> (f64, bool) {
	if !has_underscore {
		if fast_v, fast_ok := try_parse_float_fast(text); fast_ok {
			return fast_v, true
		}
		val, ok := strconv.parse_f64(text)
		if !ok {
			return 0, false
		}
		return base.canonicalize_f64(val), true
	}
	buf: [FLOAT_SCRATCH_CAP]byte
	out_len := 0
	raw := transmute([]byte)text
	for ch in raw {
		if ch == '_' {
			continue
		}
		if out_len >= FLOAT_SCRATCH_CAP {
			return 0, false
		}
		buf[out_len] = ch
		out_len += 1
	}
	val, ok := strconv.parse_f64(string(buf[:out_len]))
	if !ok {
		return 0, false
	}
	return base.canonicalize_f64(val), true
}

@(private = "file")
scan_float_exp :: proc(src: string, n: u32, pos_in: u32) -> (u32, bool, bool) {
	pos := pos_in
	bad := false
	has_us := false
	if pos < n && (src[pos] == 'e' || src[pos] == 'E') {
		pos += 1
		if pos < n && (src[pos] == '+' || src[pos] == '-') {
			pos += 1
		}
		exp_digits: u32 = 0
		prev_us := false
		for pos < n {
			ch := src[pos]
			if is_ascii_digit(ch) {
				exp_digits += 1
				prev_us = false
				pos += 1
			} else if ch == '_' {
				if exp_digits == 0 || prev_us {
					bad = true
				}
				prev_us = true
				has_us = true
				pos += 1
			} else {
				break
			}
		}
		if exp_digits == 0 || prev_us {
			bad = true
		}
	}
	return pos, bad, has_us
}

@(private = "file")
scan_float_tail :: proc(
	lx: ^Lexer,
	start: u32,
	pos_in: u32,
	flags: Token_Flags,
	bad_in: bool,
	has_us_in: bool,
) -> Stream_Token {
	pos := pos_in
	src := lx.source
	n := lx.source_len
	bad := bad_in
	has_us := has_us_in
	if pos < n && src[pos] == '.' {
		pos += 1
		prev_us := false
		for pos < n {
			ch := src[pos]
			if is_ascii_digit(ch) {
				prev_us = false
				pos += 1
			} else if ch == '_' {
				if prev_us {
					bad = true
				}
				prev_us = true
				has_us = true
				pos += 1
			} else {
				break
			}
		}
		if prev_us {
			bad = true
		}
	}
	exp_end, exp_bad, exp_us := scan_float_exp(src, n, pos)
	pos = exp_end
	bad = bad || exp_bad
	has_us = has_us || exp_us
	if pos < n && is_ascii_ident_continue(src[pos]) {
		bad = true
		for pos < n && is_ascii_ident_continue(src[pos]) {
			pos += 1
		}
	}
	lx.pos = pos
	span := base.make_byte_span(start, pos)
	if bad {
		lexer_emit_error(lx, .E0008_Invalid_Float_Literal, span, "invalid float literal")
		return make_stream_token(lx, .Float_Lit, flags, start, pos, 0)
	}
	val, ok := parse_float_exact(src[start:pos], has_us)
	if !ok {
		lexer_emit_error(lx, .E0008_Invalid_Float_Literal, span, "float literal out of range")
		return make_stream_token(lx, .Float_Lit, flags, start, pos, 0)
	}
	return make_stream_token(lx, .Float_Lit, flags, start, pos, transmute(u64)val)
}

@(private = "file")
scan_decimal_or_float :: proc(lx: ^Lexer, start: u32, flags: Token_Flags) -> Stream_Token {
	pos := start
	src := lx.source
	n := lx.source_len
	value: u64 = 0
	prev_us := false
	has_us := false
	bad_us := false
	overflow := false
	for pos < n {
		ch := src[pos]
		if is_ascii_digit(ch) {
			digit := u64(ch - '0')
			prev_us = false
			if !overflow {
				if value > (MAX_I64_PLUS_ONE_U64 - digit) / 10 {
					overflow = true
				} else {
					value = value * 10 + digit
				}
			}
			pos += 1
		} else if ch == '_' {
			if prev_us {
				bad_us = true
			}
			prev_us = true
			has_us = true
			pos += 1
		} else {
			break
		}
	}
	has_frac := pos + 1 < n && src[pos] == '.' && is_ascii_digit(src[pos + 1])
	has_exp := !has_frac && pos < n && (src[pos] == 'e' || src[pos] == 'E')
	if has_frac || has_exp {
		return scan_float_tail(lx, start, pos, flags, bad_us || prev_us, has_us)
	}
	bad_suffix := false
	if pos < n && is_ascii_ident_continue(src[pos]) {
		bad_suffix = true
		for pos < n && is_ascii_ident_continue(src[pos]) {
			pos += 1
		}
	}
	lx.pos = pos
	span := base.make_byte_span(start, pos)
	if bad_us || prev_us || bad_suffix {
		lexer_emit_error(lx, .E0006_Invalid_Number_Literal, span, "invalid integer literal")
		return make_stream_token(lx, .Int_Lit, flags, start, pos, 0)
	}
	if overflow {
		lexer_emit_error(
			lx,
			.E0007_Integer_Literal_Overflow,
			span,
			"integer literal exceeds 64-bit signed range",
		)
		return make_stream_token(lx, .Int_Lit, flags, start, pos, 0)
	}
	tok_flags := flags
	if value == MAX_I64_PLUS_ONE_U64 {
		tok_flags += {.Max_I64_Plus_One}
	}
	return make_stream_token(lx, .Int_Lit, tok_flags, start, pos, value)
}

scan_number_token :: proc(lx: ^Lexer, flags: Token_Flags) -> Stream_Token {
	start := lx.pos
	src := lx.source
	n := lx.source_len
	assert(start < n && is_ascii_digit(src[start]))
	if src[start] == '0' && start + 1 < n {
		next := src[start + 1]
		if next == 'x' || next == 'X' {
			return scan_radix_int(lx, start, flags, 16)
		}
		if next == 'b' || next == 'B' {
			return scan_radix_int(lx, start, flags, 2)
		}
		if next == 'o' || next == 'O' {
			return scan_radix_int(lx, start, flags, 8)
		}
	}
	return scan_decimal_or_float(lx, start, flags)
}
