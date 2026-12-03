package base

Node_Id    :: distinct u32
Type_Id    :: distinct u32
Row_Id     :: distinct u32
Sym_Id     :: distinct u32
Module_Id  :: distinct u32
Core_Id    :: distinct u32
Span_Id    :: distinct u32
Str_Id     :: distinct u32
Diag_Id    :: distinct u32
Func_Id    :: distinct u32
Handler_Id :: distinct u32
Effect_Id  :: distinct u32
Token_Id      :: distinct u32
Var_Id        :: distinct u32
Expansion_Id  :: distinct u32
Syntax_Ctx_Id :: distinct u32
Macro_Def_Id  :: distinct u32

INVALID_NODE       :: Node_Id(0)
INVALID_TYPE       :: Type_Id(0)
INVALID_ROW        :: Row_Id(0)
INVALID_SYM        :: Sym_Id(0)
INVALID_MODULE     :: Module_Id(0)
INVALID_CORE       :: Core_Id(0)
INVALID_SPAN       :: Span_Id(0)
INVALID_STR        :: Str_Id(0)
INVALID_DIAG       :: Diag_Id(0)
INVALID_FUNC       :: Func_Id(0)
INVALID_HANDLER    :: Handler_Id(0)
INVALID_EFFECT     :: Effect_Id(0)
INVALID_TOKEN      :: Token_Id(0)
INVALID_VAR        :: Var_Id(0)
INVALID_EXPANSION  :: Expansion_Id(0)
SYNTAX_CTX_ROOT    :: Syntax_Ctx_Id(0)
INVALID_MACRO_DEF  :: Macro_Def_Id(0)

CANONICAL_NAN_BITS :: u64(0x7ff8_0000_0000_0000)

Byte_Span :: struct {
	start_bytes: u32,
	end_bytes:   u32,
}

Pool_Cursor :: struct {
	used_count:     u32,
	capacity_count: u32,
}

make_byte_span :: proc(start_bytes: u32, end_bytes: u32) -> Byte_Span {
	assert(start_bytes <= end_bytes)
	return Byte_Span{start_bytes = start_bytes, end_bytes = end_bytes}
}

get_span_len_bytes :: proc(span: Byte_Span) -> u32 {
	assert(span.start_bytes <= span.end_bytes)
	return span.end_bytes - span.start_bytes
}

span_merge :: proc(left: Byte_Span, right: Byte_Span) -> Byte_Span {
	assert(left.start_bytes <= left.end_bytes)
	assert(right.start_bytes <= right.end_bytes)
	return Byte_Span{
		start_bytes = min(left.start_bytes, right.start_bytes),
		end_bytes   = max(left.end_bytes, right.end_bytes),
	}
}

pool_cursor_init :: proc(capacity_count: u32, reserve_zero_slot := false) -> (Pool_Cursor, bool) {
	if reserve_zero_slot {
		if capacity_count == 0 {
			return Pool_Cursor{}, false
		}
		return Pool_Cursor{used_count = 1, capacity_count = capacity_count}, true
	}
	return Pool_Cursor{used_count = 0, capacity_count = capacity_count}, true
}

reserve_slots :: proc(cursor: ^Pool_Cursor, add_count: u32) -> (u32, bool) {
	assert(cursor != nil)
	assert(cursor.used_count <= cursor.capacity_count)
	if add_count > cursor.capacity_count - cursor.used_count {
		return 0, false
	}
	first_index := cursor.used_count
	cursor.used_count += add_count
	return first_index, true
}

checked_add_u32 :: proc(a: u32, b: u32) -> (u32, bool) {
	if b > max(u32) - a {
		return 0, false
	}
	return a + b, true
}

checked_sub_u32 :: proc(a: u32, b: u32) -> (u32, bool) {
	if b > a {
		return 0, false
	}
	return a - b, true
}

checked_mul_u32 :: proc(a: u32, b: u32) -> (u32, bool) {
	if a == 0 || b == 0 {
		return 0, true
	}
	if a > max(u32) / b {
		return 0, false
	}
	return a * b, true
}

checked_add_uint :: proc(a: uint, b: uint) -> (uint, bool) {
	if b > max(uint) - a {
		return 0, false
	}
	return a + b, true
}

checked_align_up_uint :: proc(value: uint, alignment: uint) -> (uint, bool) {
	assert(alignment > 0 && (alignment & (alignment - 1)) == 0)
	mask := alignment - 1
	if value > max(uint) - mask {
		return 0, false
	}
	return (value + mask) & ~mask, true
}

checked_add_i64 :: proc(a: i64, b: i64) -> (i64, bool) {
	if b > 0 && a > max(i64) - b {
		return 0, false
	}
	if b < 0 && a < min(i64) - b {
		return 0, false
	}
	return a + b, true
}

checked_sub_i64 :: proc(a: i64, b: i64) -> (i64, bool) {
	if b < 0 && a > max(i64) + b {
		return 0, false
	}
	if b > 0 && a < min(i64) + b {
		return 0, false
	}
	return a - b, true
}

checked_mul_i64 :: proc(a: i64, b: i64) -> (i64, bool) {
	if a == 0 || b == 0 {
		return 0, true
	}
	if a > 0 {
		if b > 0 {
			if a > max(i64) / b {
				return 0, false
			}
		} else {
			if b < min(i64) / a {
				return 0, false
			}
		}
	} else {
		if b > 0 {
			if a < min(i64) / b {
				return 0, false
			}
		} else {
			if a < max(i64) / b {
				return 0, false
			}
		}
	}
	return a * b, true
}

checked_div_i64 :: proc(a: i64, b: i64) -> (i64, bool) {
	if b == 0 {
		return 0, false
	}
	if a == min(i64) && b == -1 {
		return 0, false
	}
	return a / b, true
}

checked_rem_i64 :: proc(a: i64, b: i64) -> (i64, bool) {
	if b == 0 {
		return 0, false
	}
	if a == min(i64) && b == -1 {
		return 0, false
	}
	return a % b, true
}

checked_neg_i64 :: proc(a: i64) -> (i64, bool) {
	if a == min(i64) {
		return 0, false
	}
	return -a, true
}

wrapping_add_i64 :: proc(a: i64, b: i64) -> i64 {
	return i64(u64(a) + u64(b))
}

wrapping_sub_i64 :: proc(a: i64, b: i64) -> i64 {
	return i64(u64(a) - u64(b))
}

wrapping_mul_i64 :: proc(a: i64, b: i64) -> i64 {
	return i64(u64(a) * u64(b))
}

i64_to_u32 :: proc(value: i64) -> (u32, bool) {
	if value < 0 || value > i64(max(u32)) {
		return 0, false
	}
	return u32(value), true
}

int_to_u32 :: proc(value: int) -> (u32, bool) {
	if value < 0 || i64(value) > i64(max(u32)) {
		return 0, false
	}
	return u32(value), true
}

canonicalize_f64 :: proc(value: f64) -> f64 {
	bits := transmute(u64)value
	exponent_bits := bits & 0x7ff0_0000_0000_0000
	mantissa_bits := bits & 0x000f_ffff_ffff_ffff
	if exponent_bits == 0x7ff0_0000_0000_0000 && mantissa_bits != 0 {
		return transmute(f64)CANONICAL_NAN_BITS
	}
	return value
}
