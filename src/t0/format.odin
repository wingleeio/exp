package t0

import "core:math"
import "core:mem"
import "core:strconv"
import "core:unicode/utf8"
import "exp:base"
import "exp:core_ir"

Fmt_Align :: enum u8 {
	None,
	Left,
	Center,
	Right,
}

Fmt_Sign :: enum u8 {
	None,
	Plus,
	Minus,
	Space,
}

Fmt_Kind :: enum u8 {
	None,
	Lower_Hex,
	Upper_Hex,
	Lower_Bin,
	Upper_Bin,
	Lower_Oct,
	Upper_Oct,
	Lower_Exp,
	Upper_Exp,
	Lower_Fixed,
	Upper_Fixed,
	Lower_General,
	Upper_General,
	Debug,
}

Fmt_Spec :: struct {
	fill:          rune,
	has_fill:      bool,
	align:         Fmt_Align,
	sign:          Fmt_Sign,
	alternate:     bool,
	zero_pad:      bool,
	has_width:     bool,
	width:         u16,
	has_precision: bool,
	precision:     u16,
	kind:          Fmt_Kind,
}

@(private = "file")
is_neg_zero_f64 :: proc(v: f64) -> bool {
	return transmute(u64)v == u64(0x8000_0000_0000_0000)
}

@(private = "file")
is_sign_bit_set_f64 :: proc(v: f64) -> bool {
	return (transmute(u64)v & u64(0x8000_0000_0000_0000)) != 0
}

@(private = "file")
parse_sci_parts :: proc(sci: string, digits_buf: []u8) -> (int, int) {
	digit_len := 0
	exp_pos := len(sci)
	for i := 0; i < len(sci); i += 1 {
		ch := sci[i]
		if ch == 'e' || ch == 'E' {
			exp_pos = i
			break
		}
		if ch >= '0' && ch <= '9' {
			if digit_len < len(digits_buf) {
				digits_buf[digit_len] = ch
				digit_len += 1
			}
		}
	}
	for digit_len > 1 && digits_buf[digit_len - 1] == '0' {
		digit_len -= 1
	}
	exp_val := 0
	if exp_pos + 1 < len(sci) {
		p := exp_pos + 1
		neg := false
		if sci[p] == '-' {
			neg = true
			p += 1
		} else if sci[p] == '+' {
			p += 1
		}
		for p < len(sci) {
			exp_val = exp_val * 10 + int(sci[p] - '0')
			p += 1
		}
		if neg {
			exp_val = -exp_val
		}
	}
	return digit_len, exp_val
}

@(private = "file")
push_repeat_byte :: proc(out: ^base.Byte_Builder, ch: u8, count: int) -> bool {
	for i := 0; i < count; i += 1 {
		if !base.push_byte(out, ch) {
			return false
		}
	}
	return true
}

@(private = "file")
push_repeat_rune :: proc(out: ^base.Byte_Builder, r: rune, count: int) -> bool {
	if count <= 0 {
		return true
	}
	enc, width := utf8.encode_rune(r)
	bytes := enc[:width]
	for i := 0; i < count; i += 1 {
		if !base.push_bytes(out, bytes) {
			return false
		}
	}
	return true
}

write_float_canonical :: proc(out: ^base.Byte_Builder, raw_v: f64) -> bool {
	v := base.canonicalize_f64(raw_v)
	if math.is_nan(v) {
		return base.push_string(out, "NaN")
	}
	if math.is_inf(v, 1) {
		return base.push_string(out, "Infinity")
	}
	if math.is_inf(v, -1) {
		return base.push_string(out, "-Infinity")
	}
	if is_neg_zero_f64(v) {
		return base.push_string(out, "-0")
	}
	if v == 0.0 {
		return base.push_byte(out, '0')
	}
	abs_v := v
	if v < 0.0 {
		if !base.push_byte(out, '-') {
			return false
		}
		abs_v = -v
	}
	sci_buf: [64]u8
	sci, ok := strconv.write_float(sci_buf[:], abs_v, 'e', -1, 64, {})
	assert(ok)
	digits_buf: [64]u8
	k, exp_val := parse_sci_parts(sci, digits_buf[:])
	digits := digits_buf[:k]
	n := exp_val + 1
	if k <= n && n <= 21 {
		return base.push_bytes(out, digits) && push_repeat_byte(out, '0', n - k)
	}
	if 0 < n && n <= 21 {
		return base.push_bytes(out, digits[:n]) &&
			base.push_byte(out, '.') &&
			base.push_bytes(out, digits[n:])
	}
	if -6 < n && n <= 0 {
		return base.push_string(out, "0.") &&
			push_repeat_byte(out, '0', -n) &&
			base.push_bytes(out, digits)
	}
	if !base.push_byte(out, digits[0]) {
		return false
	}
	if k > 1 {
		if !base.push_byte(out, '.') || !base.push_bytes(out, digits[1:]) {
			return false
		}
	}
	e_val := n - 1
	sign_ch: u8 = '+' if e_val >= 0 else '-'
	abs_e := u64(e_val if e_val >= 0 else -e_val)
	return base.push_byte(out, 'e') && base.push_byte(out, sign_ch) && base.push_u64(out, abs_e)
}

@(private = "file")
write_quoted_string :: proc(out: ^base.Byte_Builder, s: string) -> bool {
	if !base.push_byte(out, '"') {
		return false
	}
	raw := transmute([]u8)s
	for ch in raw {
		ok: bool
		if ch == '"' {
			ok = base.push_string(out, "\\\"")
		} else if ch == '\\' {
			ok = base.push_string(out, "\\\\")
		} else if ch == '\n' {
			ok = base.push_string(out, "\\n")
		} else if ch == '\r' {
			ok = base.push_string(out, "\\r")
		} else if ch == '\t' {
			ok = base.push_string(out, "\\t")
		} else if ch == 0 {
			ok = base.push_string(out, "\\0")
		} else {
			ok = base.push_byte(out, ch)
		}
		if !ok {
			return false
		}
	}
	return base.push_byte(out, '"')
}

@(private = "file")
write_variant_show :: proc(
	mod: ^core_ir.Core_Module,
	vr: ^Val_Variant,
	out: ^base.Byte_Builder,
	depth: u32,
) -> bool {
	if vr == nil {
		return base.push_string(out, "<nil-variant>")
	}
	ctor_name := ""
	has_named := false
	fields_start: u32 = 0
	fields_len: u16 = 0
	if mod != nil && u32(vr.type_id) > 0 && int(vr.type_id) < len(mod.types_table) {
		td := mod.types_table[u32(vr.type_id)]
		for i := u32(0); i < u32(td.ctors_len); i += 1 {
			if int(td.ctors_start + i) >= len(mod.ctors_table) {
				break
			}
			c := mod.ctors_table[td.ctors_start + i]
			if u32(c.tag) == vr.tag {
				ctor_name = get_interned_name(mod, c.name)
				has_named = c.has_named_fields
				fields_start = c.fields_start
				fields_len = c.fields_len
				break
			}
		}
	}
	if len(ctor_name) > 0 {
		if !base.push_string(out, ctor_name) {
			return false
		}
	} else {
		if !base.push_string(out, "Tag#") || !base.push_u64(out, u64(vr.tag)) {
			return false
		}
	}
	if len(vr.fields) == 0 {
		return true
	}
	if !base.push_byte(out, '(') {
		return false
	}
	for f, idx in vr.fields {
		if idx > 0 && !base.push_string(out, ", ") {
			return false
		}
		if has_named && idx < int(fields_len) && mod != nil &&
			int(fields_start + u32(idx)) < len(mod.fields_table) {
			fname := get_interned_name(mod, mod.fields_table[fields_start + u32(idx)].name)
			if !base.push_string(out, fname) || !base.push_string(out, ": ") {
				return false
			}
		}
		if !write_val_show_depth(mod, f, out, true, depth + 1) {
			return false
		}
	}
	return base.push_byte(out, ')')
}

@(private = "file")
write_record_show :: proc(
	mod: ^core_ir.Core_Module,
	rec: ^Val_Record,
	out: ^base.Byte_Builder,
	depth: u32,
) -> bool {
	if rec == nil || len(rec.fields) == 0 {
		return base.push_string(out, "{}")
	}
	if !base.push_string(out, "{ ") {
		return false
	}
	for f, idx in rec.fields {
		if idx > 0 && !base.push_string(out, ", ") {
			return false
		}
		fname := get_interned_name(mod, f.name)
		if !base.push_string(out, fname) {
			return false
		}
		if f.occ_index > 0 {
			if !base.push_byte(out, '$') || !base.push_u64(out, u64(f.occ_index)) {
				return false
			}
		}
		if !base.push_string(out, ": ") ||
			!write_val_show_depth(mod, f.val, out, true, depth + 1) {
			return false
		}
	}
	return base.push_string(out, " }")
}

@(private = "file")
write_val_slice_show :: proc(
	mod: ^core_ir.Core_Module,
	elems: []Val,
	open_str: string,
	close_str: string,
	out: ^base.Byte_Builder,
	depth: u32,
) -> bool {
	if !base.push_string(out, open_str) {
		return false
	}
	for el, idx in elems {
		if idx > 0 && !base.push_string(out, ", ") {
			return false
		}
		if !write_val_show_depth(mod, el, out, true, depth + 1) {
			return false
		}
	}
	return base.push_string(out, close_str)
}

@(private = "file")
write_map_show :: proc(
	mod: ^core_ir.Core_Module,
	mp: ^Val_Map,
	out: ^base.Byte_Builder,
	depth: u32,
) -> bool {
	if mp == nil || len(mp.entries) == 0 {
		return base.push_string(out, "[:]")
	}
	if !base.push_byte(out, '[') {
		return false
	}
	for e, idx in mp.entries {
		if idx > 0 && !base.push_string(out, ", ") {
			return false
		}
		if !write_val_show_depth(mod, e.key, out, true, depth + 1) ||
			!base.push_string(out, ": ") ||
			!write_val_show_depth(mod, e.val, out, true, depth + 1) {
			return false
		}
	}
	return base.push_byte(out, ']')
}

@(private = "file")
write_bytes_show :: proc(b: []u8, out: ^base.Byte_Builder) -> bool {
	if !base.push_string(out, "Bytes([") {
		return false
	}
	for v, idx in b {
		if idx > 0 && !base.push_string(out, ", ") {
			return false
		}
		if !base.push_u64(out, u64(v)) {
			return false
		}
	}
	return base.push_string(out, "])")
}

@(private = "file")
write_val_handles_show :: proc(v: Val, out: ^base.Byte_Builder) -> bool {
	switch v.kind {
	case .Ref:
		return base.push_string(out, "Ref(#") &&
			base.push_u64(out, u64(v.data.ref_id)) &&
			base.push_byte(out, ')')
	case .Range:
		r := v.data.range_val
		if r == nil {
			return base.push_string(out, "<range>")
		}
		sep := "..=" if r.inclusive else ".."
		return base.push_i64(out, r.start) &&
			base.push_string(out, sep) &&
			base.push_i64(out, r.end)
	case .Closure:
		return base.push_string(out, "<fn>")
	case .Handler:
		return base.push_string(out, "<handler>")
	case .Fiber:
		return base.push_string(out, "<fiber#") &&
			base.push_u64(out, u64(v.data.fiber_id)) &&
			base.push_byte(out, '>')
	case .Channel:
		return base.push_string(out, "<channel#") &&
			base.push_u64(out, u64(v.data.chan_id)) &&
			base.push_byte(out, '>')
	case .Semaphore:
		return base.push_string(out, "<semaphore#") &&
			base.push_u64(out, u64(v.data.sem_id)) &&
			base.push_byte(out, '>')
	case .Cont:
		return base.push_string(out, "<cont#") &&
			base.push_u64(out, u64(v.data.cont_id)) &&
			base.push_byte(out, '>')
	case .Dict:
		return base.push_string(out, "<dict>")
	case .Unit, .Bool, .Int, .Float, .String, .Bytes, .Record, .Tuple, .Variant, .Option_None,
		.Option_Some, .List, .Vector, .Map, .Error_Val:
		unreachable()
	}
	unreachable()
}

@(private = "file")
write_val_show_depth :: proc(
	mod: ^core_ir.Core_Module,
	v: Val,
	out: ^base.Byte_Builder,
	quote_str: bool,
	depth: u32,
) -> bool {
	if depth >= MAX_VAL_DEPTH {
		return base.push_string(out, "...")
	}
	switch v.kind {
	case .Unit:
		return base.push_string(out, "()")
	case .Bool:
		return base.push_string(out, "true" if v.data.bool_val else "false")
	case .Int:
		return base.push_i64(out, v.data.int_val)
	case .Float:
		return write_float_canonical(out, v.data.float_val)
	case .String:
		if quote_str {
			return write_quoted_string(out, v.data.str_val)
		}
		return base.push_string(out, v.data.str_val)
	case .Bytes:
		return write_bytes_show(v.data.bytes_val, out)
	case .Record:
		return write_record_show(mod, v.data.record_val, out, depth)
	case .Tuple:
		elems := v.data.tuple_val.elems if v.data.tuple_val != nil else nil
		return write_val_slice_show(mod, elems, "(", ")", out, depth)
	case .Variant:
		return write_variant_show(mod, v.data.variant_val, out, depth)
	case .Option_None:
		return base.push_string(out, "None")
	case .Option_Some:
		if v.data.opt_val == nil {
			return base.push_string(out, "Some(())")
		}
		return base.push_string(out, "Some(") &&
			write_val_show_depth(mod, v.data.opt_val^, out, true, depth + 1) &&
			base.push_byte(out, ')')
	case .List:
		elems := v.data.list_val.elems if v.data.list_val != nil else nil
		return write_val_slice_show(mod, elems, "[", "]", out, depth)
	case .Vector:
		elems := v.data.vec_val.elems if v.data.vec_val != nil else nil
		return write_val_slice_show(mod, elems, "Vector([", "])", out, depth)
	case .Map:
		return write_map_show(mod, v.data.map_val, out, depth)
	case .Error_Val:
		if v.data.error_val == nil {
			return base.push_string(out, "Error(())")
		}
		return base.push_string(out, "Error(") &&
			write_val_show_depth(mod, v.data.error_val.payload, out, true, depth + 1) &&
			base.push_byte(out, ')')
	case .Ref, .Range, .Closure, .Handler, .Fiber, .Channel, .Semaphore, .Cont, .Dict:
		return write_val_handles_show(v, out)
	}
	unreachable()
}

write_val_show :: proc(mod: ^core_ir.Core_Module, v: Val, out: ^base.Byte_Builder) -> bool {
	return write_val_show_depth(mod, v, out, false, 0)
}

write_val_debug :: proc(mod: ^core_ir.Core_Module, v: Val, out: ^base.Byte_Builder) -> bool {
	return write_val_show_depth(mod, v, out, true, 0)
}

@(private = "file")
parse_align_char :: proc(ch: u8) -> (Fmt_Align, bool) {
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
parse_fmt_kind_char :: proc(ch: u8) -> (Fmt_Kind, bool) {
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
parse_fmt_u15 :: proc(text: string, start: int) -> (u16, int, bool, bool) {
	pos := start
	val: u32 = 0
	has_digits := false
	for pos < len(text) && text[pos] >= '0' && text[pos] <= '9' {
		has_digits = true
		val = val * 10 + u32(text[pos] - '0')
		if val > 32767 {
			return 0, pos, false, false
		}
		pos += 1
	}
	return u16(val), pos, has_digits, true
}

@(private = "file")
parse_fmt_fill_align_t0 :: proc(text: string, spec: ^Fmt_Spec) -> int {
	n := len(text)
	if n == 0 {
		return 0
	}
	r0, w0 := utf8.decode_rune_in_string(text)
	if w0 < n {
		if al, ok := parse_align_char(text[w0]); ok {
			spec.fill = r0
			spec.has_fill = true
			spec.align = al
			return w0 + 1
		}
	}
	if w0 == 1 {
		if al, ok := parse_align_char(text[0]); ok {
			spec.align = al
			return 1
		}
	}
	return 0
}

parse_t0_format_spec :: proc(text: string) -> (Fmt_Spec, bool) {
	spec := Fmt_Spec{fill = ' '}
	n := len(text)
	pos := parse_fmt_fill_align_t0(text, &spec)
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
		spec.alternate = true
		pos += 1
	}
	if pos < n && text[pos] == '0' {
		spec.zero_pad = true
		pos += 1
	}
	w, after_w, has_w, w_ok := parse_fmt_u15(text, pos)
	if !w_ok {
		return {}, false
	}
	if has_w {
		spec.has_width = true
		spec.width = w
	}
	pos = after_w
	if pos < n && text[pos] == '.' {
		pos += 1
		p, after_p, has_p, p_ok := parse_fmt_u15(text, pos)
		if !p_ok || !has_p {
			return {}, false
		}
		spec.has_precision = true
		spec.precision = p
		pos = after_p
	}
	if pos < n {
		k, k_ok := parse_fmt_kind_char(text[pos])
		if !k_ok {
			return {}, false
		}
		spec.kind = k
		pos += 1
	}
	return spec, pos == n
}

@(private = "file")
write_int_radix :: proc(
	out: ^base.Byte_Builder,
	mag: u64,
	radix: u64,
	upper: bool,
) -> bool {
	digits := "0123456789ABCDEF" if upper else "0123456789abcdef"
	buf: [64]u8
	pos := 64
	rem := mag
	if rem == 0 {
		return base.push_byte(out, '0')
	}
	for rem > 0 {
		pos -= 1
		buf[pos] = digits[rem % radix]
		rem /= radix
	}
	return base.push_bytes(out, buf[pos:])
}

@(private = "file")
format_int_parts :: proc(
	val: i64,
	spec: Fmt_Spec,
	body_out: ^base.Byte_Builder,
) -> (string, string, bool) {
	is_neg := val < 0
	sign_str := ""
	if is_neg {
		sign_str = "-"
	} else if spec.sign == .Plus {
		sign_str = "+"
	} else if spec.sign == .Space {
		sign_str = " "
	}
	mag := (u64(0) - u64(val)) if is_neg else u64(val)
	prefix := ""
	radix: u64 = 10
	upper := false
	switch spec.kind {
	case .Lower_Hex:
		radix = 16
		prefix = "0x" if spec.alternate else ""
	case .Upper_Hex:
		radix = 16
		upper = true
		prefix = "0X" if spec.alternate else ""
	case .Lower_Bin:
		radix = 2
		prefix = "0b" if spec.alternate else ""
	case .Upper_Bin:
		radix = 2
		prefix = "0B" if spec.alternate else ""
	case .Lower_Oct:
		radix = 8
		prefix = "0o" if spec.alternate else ""
	case .Upper_Oct:
		radix = 8
		prefix = "0O" if spec.alternate else ""
	case .None, .Debug, .Lower_Exp, .Upper_Exp, .Lower_Fixed, .Upper_Fixed, .Lower_General,
		.Upper_General:
		radix = 10
	}
	ok := write_int_radix(body_out, mag, radix, upper)
	return sign_str, prefix, ok
}

@(private = "file")
mul_limbs_u32 :: proc(limbs: []u32, n: ^int, factor: u64) {
	BASE :: u64(1_000_000_000)
	assert(factor > 0 && factor <= u64(1_220_703_125))
	carry: u64 = 0
	cnt := n^
	for i := 0; i < cnt; i += 1 {
		prod := u64(limbs[i]) * factor + carry
		limbs[i] = u32(prod % BASE)
		carry = prod / BASE
	}
	for carry > 0 {
		assert(cnt < len(limbs))
		limbs[cnt] = u32(carry % BASE)
		carry /= BASE
		cnt += 1
	}
	n^ = cnt
}

@(private = "file")
f64_to_exact_decimal :: proc(abs_v: f64, digits_out: []u8) -> (int, int) {
	assert(abs_v > 0.0 && !math.is_nan(abs_v) && !math.is_inf(abs_v, 0))
	BASE :: u64(1_000_000_000)
	bits := transmute(u64)abs_v
	raw_exp := int((bits >> 52) & 0x7ff)
	frac := bits & ((u64(1) << 52) - 1)
	mant := frac if raw_exp == 0 else ((u64(1) << 52) | frac)
	exp2 := -1074 if raw_exp == 0 else (raw_exp - 1075)
	for (mant & 1) == 0 {
		mant >>= 1
		exp2 += 1
	}
	limbs: [96]u32
	n_limbs := 0
	rem := mant
	for rem > 0 {
		limbs[n_limbs] = u32(rem % BASE)
		rem /= BASE
		n_limbs += 1
	}
	dp_shift := 0
	if exp2 > 0 {
		e := exp2
		for e > 0 {
			step := min(e, 29)
			mul_limbs_u32(limbs[:], &n_limbs, u64(1) << u32(step))
			e -= step
		}
	} else if exp2 < 0 {
		e := -exp2
		dp_shift = exp2
		for e > 0 {
			step := min(e, 13)
			f: u64 = 1
			for k := 0; k < step; k += 1 {
				f *= 5
			}
			mul_limbs_u32(limbs[:], &n_limbs, f)
			e -= step
		}
	}
	nd := 0
	top_buf: [12]u8
	top_len := 0
	top_v := limbs[n_limbs - 1]
	for top_v > 0 {
		top_buf[top_len] = u8('0' + (top_v % 10))
		top_v /= 10
		top_len += 1
	}
	for i := top_len - 1; i >= 0; i -= 1 {
		digits_out[nd] = top_buf[i]
		nd += 1
	}
	for li := n_limbs - 2; li >= 0; li -= 1 {
		v := limbs[li]
		for pos := 8; pos >= 0; pos -= 1 {
			digits_out[nd + pos] = u8('0' + (v % 10))
			v /= 10
		}
		nd += 9
	}
	dp := nd + dp_shift
	for nd > 1 && digits_out[nd - 1] == '0' {
		nd -= 1
	}
	return nd, dp
}

@(private = "file")
round_decimal_half_away :: proc(digits: []u8, nd: int, dp: ^int, keep: int) -> int {
	if keep < 0 {
		return 0
	}
	if keep == 0 {
		if nd > 0 && digits[0] >= '5' {
			digits[0] = '1'
			dp^ += 1
			return 1
		}
		return 0
	}
	if keep >= nd {
		return nd
	}
	if digits[keep] < '5' {
		return keep
	}
	for i := keep - 1; i >= 0; i -= 1 {
		if digits[i] < '9' {
			digits[i] += 1
			return keep
		}
		digits[i] = '0'
	}
	digits[0] = '1'
	dp^ += 1
	return 1
}

@(private = "file")
write_float_fixed_js :: proc(out: ^base.Byte_Builder, abs_v: f64, prec: int) -> bool {
	if abs_v == 0.0 {
		if !base.push_byte(out, '0') {
			return false
		}
		if prec > 0 {
			return base.push_byte(out, '.') && push_repeat_byte(out, '0', prec)
		}
		return true
	}
	digits: [1024]u8
	nd, dp := f64_to_exact_decimal(abs_v, digits[:])
	rd := round_decimal_half_away(digits[:], nd, &dp, dp + prec)
	if rd == 0 {
		if !base.push_byte(out, '0') {
			return false
		}
		if prec > 0 {
			return base.push_byte(out, '.') && push_repeat_byte(out, '0', prec)
		}
		return true
	}
	if dp <= 0 {
		if !base.push_string(out, "0.") || !push_repeat_byte(out, '0', -dp) ||
			!base.push_bytes(out, digits[:rd]) {
			return false
		}
		trail := prec - (-dp) - rd
		return push_repeat_byte(out, '0', trail) if trail > 0 else true
	}
	if dp <= rd {
		if !base.push_bytes(out, digits[:dp]) {
			return false
		}
	} else if !base.push_bytes(out, digits[:rd]) || !push_repeat_byte(out, '0', dp - rd) {
		return false
	}
	if prec == 0 {
		return true
	}
	if !base.push_byte(out, '.') {
		return false
	}
	if dp < rd {
		frac_n := rd - dp
		if !base.push_bytes(out, digits[dp:rd]) {
			return false
		}
		return push_repeat_byte(out, '0', prec - frac_n) if prec > frac_n else true
	}
	return push_repeat_byte(out, '0', prec)
}

@(private = "file")
write_float_exp_js :: proc(
	out: ^base.Byte_Builder,
	abs_v: f64,
	prec: int,
	upper: bool,
) -> bool {
	exp_ch: u8 = 'E' if upper else 'e'
	if abs_v == 0.0 {
		if !base.push_byte(out, '0') {
			return false
		}
		if prec > 0 && (!base.push_byte(out, '.') || !push_repeat_byte(out, '0', prec)) {
			return false
		}
		return base.push_byte(out, exp_ch) && base.push_string(out, "+0")
	}
	digits: [1024]u8
	nd, dp := f64_to_exact_decimal(abs_v, digits[:])
	rd := round_decimal_half_away(digits[:], nd, &dp, prec + 1)
	if !base.push_byte(out, digits[0]) {
		return false
	}
	if prec > 0 {
		if !base.push_byte(out, '.') || !base.push_bytes(out, digits[1:rd]) {
			return false
		}
		if trail := prec - (rd - 1); trail > 0 && !push_repeat_byte(out, '0', trail) {
			return false
		}
	}
	e_val := dp - 1
	sign_ch: u8 = '+' if e_val >= 0 else '-'
	abs_e := u64(e_val if e_val >= 0 else -e_val)
	return base.push_byte(out, exp_ch) && base.push_byte(out, sign_ch) && base.push_u64(out, abs_e)
}

@(private = "file")
format_float_parts :: proc(
	raw_v: f64,
	spec: Fmt_Spec,
	body_out: ^base.Byte_Builder,
) -> (string, bool, bool) {
	v := base.canonicalize_f64(raw_v)
	if math.is_nan(v) {
		return "", false, base.push_string(body_out, "NaN")
	}
	if math.is_inf(v, 1) {
		s := "+" if spec.sign == .Plus else (" " if spec.sign == .Space else "")
		return s, false, base.push_string(body_out, "Infinity")
	}
	if math.is_inf(v, -1) {
		return "-", false, base.push_string(body_out, "Infinity")
	}
	is_neg := is_sign_bit_set_f64(v)
	sign_str := ""
	if is_neg {
		sign_str = "-"
	} else if spec.sign == .Plus {
		sign_str = "+"
	} else if spec.sign == .Space {
		sign_str = " "
	}
	abs_v := math.abs(v)
	if spec.kind == .None && !spec.has_precision {
		return sign_str, true, write_float_canonical(body_out, abs_v)
	}
	prec := int(spec.precision) if spec.has_precision else 6
	switch spec.kind {
	case .None, .Lower_Fixed, .Upper_Fixed:
		return sign_str, true, write_float_fixed_js(body_out, abs_v, prec)
	case .Lower_Exp:
		return sign_str, true, write_float_exp_js(body_out, abs_v, prec, false)
	case .Upper_Exp:
		return sign_str, true, write_float_exp_js(body_out, abs_v, prec, true)
	case .Lower_General, .Upper_General:
		if spec.has_precision {
			return sign_str, true, write_float_fixed_js(body_out, abs_v, prec)
		}
		return sign_str, true, write_float_canonical(body_out, abs_v)
	case .Debug, .Lower_Hex, .Upper_Hex, .Lower_Bin, .Upper_Bin, .Lower_Oct, .Upper_Oct:
		return sign_str, true, write_float_canonical(body_out, abs_v)
	}
	unreachable()
}

@(private = "file")
truncate_runes :: proc(text: string, max_runes: int) -> string {
	if max_runes <= 0 {
		return ""
	}
	pos := 0
	count := 0
	for pos < len(text) && count < max_runes {
		_, w := utf8.decode_rune_in_string(text[pos:])
		step := w if w > 0 else 1
		pos += step
		count += 1
	}
	return text[:pos]
}

@(private = "file")
apply_fmt_padding :: proc(
	out: ^base.Byte_Builder,
	spec: Fmt_Spec,
	sign_str: string,
	prefix_str: string,
	body_str: string,
	is_numeric: bool,
	can_zero_pad: bool,
) -> bool {
	content_runes := len(sign_str) + len(prefix_str) + utf8.rune_count_in_string(body_str)
	if !spec.has_width || content_runes >= int(spec.width) {
		return base.push_string(out, sign_str) &&
			base.push_string(out, prefix_str) &&
			base.push_string(out, body_str)
	}
	pad := int(spec.width) - content_runes
	if spec.zero_pad && spec.align == .None && !spec.has_fill && can_zero_pad {
		return base.push_string(out, sign_str) &&
			base.push_string(out, prefix_str) &&
			push_repeat_byte(out, '0', pad) &&
			base.push_string(out, body_str)
	}
	eff_align := spec.align
	if eff_align == .None {
		eff_align = .Right if is_numeric else .Left
	}
	fill_r := spec.fill if spec.has_fill else ' '
	switch eff_align {
	case .Left:
		return base.push_string(out, sign_str) &&
			base.push_string(out, prefix_str) &&
			base.push_string(out, body_str) &&
			push_repeat_rune(out, fill_r, pad)
	case .Right, .None:
		return push_repeat_rune(out, fill_r, pad) &&
			base.push_string(out, sign_str) &&
			base.push_string(out, prefix_str) &&
			base.push_string(out, body_str)
	case .Center:
		left_pad := pad / 2
		right_pad := pad - left_pad
		return push_repeat_rune(out, fill_r, left_pad) &&
			base.push_string(out, sign_str) &&
			base.push_string(out, prefix_str) &&
			base.push_string(out, body_str) &&
			push_repeat_rune(out, fill_r, right_pad)
	}
	unreachable()
}

format_val_with_spec :: proc(
	mod: ^core_ir.Core_Module,
	v: Val,
	spec_text: string,
	scratch: mem.Allocator,
	out: ^base.Byte_Builder,
) -> bool {
	if len(spec_text) == 0 {
		return write_val_show(mod, v, out)
	}
	spec, spec_ok := parse_t0_format_spec(spec_text)
	if !spec_ok {
		return write_val_show(mod, v, out)
	}
	body_buf: base.Byte_Builder
	base.builder_init(&body_buf, scratch)
	defer base.builder_destroy(&body_buf)

	sign_str := ""
	prefix_str := ""
	is_numeric := false
	can_zero_pad := false
	ok := true
	if spec.kind == .Debug {
		ok = write_val_debug(mod, v, &body_buf)
	} else if v.kind == .Int {
		is_numeric = true
		can_zero_pad = true
		sign_str, prefix_str, ok = format_int_parts(v.data.int_val, spec, &body_buf)
	} else if v.kind == .Float {
		is_numeric = true
		sign_str, can_zero_pad, ok = format_float_parts(v.data.float_val, spec, &body_buf)
	} else {
		ok = write_val_show(mod, v, &body_buf)
	}
	if !ok {
		return false
	}
	body_str := base.get_builder_string(&body_buf)
	if !is_numeric && spec.has_precision {
		body_str = truncate_runes(body_str, int(spec.precision))
	}
	return apply_fmt_padding(out, spec, sign_str, prefix_str, body_str, is_numeric, can_zero_pad)
}
