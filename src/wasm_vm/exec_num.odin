package wasm_vm

import "core:math"
import "core:math/bits"

@(private = "file")
f32_from_u64 :: proc(v: u64) -> f32 {
	u := u32(v)
	return transmute(f32)u
}

@(private = "file")
u64_from_f32 :: proc(v: f32) -> u64 {
	return u64(transmute(u32)v)
}

@(private = "file")
f64_from_u64 :: proc(v: u64) -> f64 {
	return transmute(f64)v
}

@(private = "file")
u64_from_f64 :: proc(v: f64) -> u64 {
	return transmute(u64)v
}

@(private = "file")
wasm_min_f32 :: proc(a, b: f32) -> f32 {
	if math.is_nan(a) || math.is_nan(b) {
		return transmute(f32)u32(0x7FC0_0000)
	}
	if a == 0 && b == 0 {
		return a if (transmute(u32)a & 0x8000_0000) != 0 else b
	}
	return a if a < b else b
}

@(private = "file")
wasm_max_f32 :: proc(a, b: f32) -> f32 {
	if math.is_nan(a) || math.is_nan(b) {
		return transmute(f32)u32(0x7FC0_0000)
	}
	if a == 0 && b == 0 {
		return a if (transmute(u32)a & 0x8000_0000) == 0 else b
	}
	return a if a > b else b
}

@(private = "file")
wasm_min_f64 :: proc(a, b: f64) -> f64 {
	if math.is_nan(a) || math.is_nan(b) {
		return transmute(f64)u64(0x7FF8_0000_0000_0000)
	}
	if a == 0 && b == 0 {
		return a if (transmute(u64)a & 0x8000_0000_0000_0000) != 0 else b
	}
	return a if a < b else b
}

@(private = "file")
wasm_max_f64 :: proc(a, b: f64) -> f64 {
	if math.is_nan(a) || math.is_nan(b) {
		return transmute(f64)u64(0x7FF8_0000_0000_0000)
	}
	if a == 0 && b == 0 {
		return a if (transmute(u64)a & 0x8000_0000_0000_0000) == 0 else b
	}
	return a if a > b else b
}

@(private = "package")
exec_i32_op :: proc(op: Inst_Op, stack: []u64, sp: ^u32) -> Trap_Kind {
	s := sp^
	if op == .I32_Eqz {
		stack[s - 1] = 1 if u32(stack[s - 1]) == 0 else 0
		return .None
	}
	if op == .I32_Clz {
		stack[s - 1] = u64(bits.count_leading_zeros(u32(stack[s - 1])))
		return .None
	}
	if op == .I32_Ctz {
		stack[s - 1] = u64(bits.count_trailing_zeros(u32(stack[s - 1])))
		return .None
	}
	if op == .I32_Popcnt {
		stack[s - 1] = u64(bits.count_ones(u32(stack[s - 1])))
		return .None
	}
	if op == .I32_Extend8_S {
		stack[s - 1] = u64(u32(i32(i8(u8(stack[s - 1])))))
		return .None
	}
	if op == .I32_Extend16_S {
		stack[s - 1] = u64(u32(i32(i16(u16(stack[s - 1])))))
		return .None
	}
	b := u32(stack[s - 1])
	a := u32(stack[s - 2])
	sp^ = s - 1
	res: u32 = 0
	if op == .I32_Eq { res = 1 if a == b else 0 }
	else if op == .I32_Ne { res = 1 if a != b else 0 }
	else if op == .I32_Lt_S { res = 1 if i32(a) < i32(b) else 0 }
	else if op == .I32_Lt_U { res = 1 if a < b else 0 }
	else if op == .I32_Gt_S { res = 1 if i32(a) > i32(b) else 0 }
	else if op == .I32_Gt_U { res = 1 if a > b else 0 }
	else if op == .I32_Le_S { res = 1 if i32(a) <= i32(b) else 0 }
	else if op == .I32_Le_U { res = 1 if a <= b else 0 }
	else if op == .I32_Ge_S { res = 1 if i32(a) >= i32(b) else 0 }
	else if op == .I32_Ge_U { res = 1 if a >= b else 0 }
	else if op == .I32_Add { res = a + b }
	else if op == .I32_Sub { res = a - b }
	else if op == .I32_Mul { res = a * b }
	else if op == .I32_Div_S {
		if b == 0 { return .Int_Div_By_Zero }
		if i32(a) == min(i32) && i32(b) == -1 { return .Int_Overflow }
		res = u32(i32(a) / i32(b))
	} else if op == .I32_Div_U {
		if b == 0 { return .Int_Div_By_Zero }
		res = a / b
	} else if op == .I32_Rem_S {
		if b == 0 { return .Int_Div_By_Zero }
		res = 0 if (i32(a) == min(i32) && i32(b) == -1) else u32(i32(a) % i32(b))
	} else if op == .I32_Rem_U {
		if b == 0 { return .Int_Div_By_Zero }
		res = a % b
	} else if op == .I32_And { res = a & b }
	else if op == .I32_Or { res = a | b }
	else if op == .I32_Xor { res = a ~ b }
	else if op == .I32_Shl { res = a << (b & 31) }
	else if op == .I32_Shr_S { res = u32(i32(a) >> (b & 31)) }
	else if op == .I32_Shr_U { res = a >> (b & 31) }
	else if op == .I32_Rotl { res = bits.rotate_left32(a, int(b & 31)) }
	else if op == .I32_Rotr { res = bits.rotate_left32(a, int((32 - (b & 31)) & 31)) }
	stack[s - 2] = u64(res)
	return .None
}

@(private = "file")
exec_i64_unary :: proc(op: Inst_Op, v: u64) -> (u64, bool) {
	if op == .I64_Eqz { return 1 if v == 0 else 0, true }
	if op == .I64_Clz { return u64(bits.count_leading_zeros(v)), true }
	if op == .I64_Ctz { return u64(bits.count_trailing_zeros(v)), true }
	if op == .I64_Popcnt { return u64(bits.count_ones(v)), true }
	if op == .I64_Extend8_S { return u64(i64(i8(u8(v)))), true }
	if op == .I64_Extend16_S { return u64(i64(i16(u16(v)))), true }
	if op == .I64_Extend32_S { return u64(i64(i32(u32(v)))), true }
	return 0, false
}

@(private = "package")
exec_i64_op :: proc(op: Inst_Op, stack: []u64, sp: ^u32) -> Trap_Kind {
	s := sp^
	if ures, is_un := exec_i64_unary(op, stack[s - 1]); is_un {
		stack[s - 1] = ures
		return .None
	}
	b := stack[s - 1]
	a := stack[s - 2]
	sp^ = s - 1
	res: u64 = 0
	if op == .I64_Eq { res = 1 if a == b else 0 }
	else if op == .I64_Ne { res = 1 if a != b else 0 }
	else if op == .I64_Lt_S { res = 1 if i64(a) < i64(b) else 0 }
	else if op == .I64_Lt_U { res = 1 if a < b else 0 }
	else if op == .I64_Gt_S { res = 1 if i64(a) > i64(b) else 0 }
	else if op == .I64_Gt_U { res = 1 if a > b else 0 }
	else if op == .I64_Le_S { res = 1 if i64(a) <= i64(b) else 0 }
	else if op == .I64_Le_U { res = 1 if a <= b else 0 }
	else if op == .I64_Ge_S { res = 1 if i64(a) >= i64(b) else 0 }
	else if op == .I64_Ge_U { res = 1 if a >= b else 0 }
	else if op == .I64_Add { res = a + b }
	else if op == .I64_Sub { res = a - b }
	else if op == .I64_Mul { res = a * b }
	else if op == .I64_Div_S {
		if b == 0 { return .Int_Div_By_Zero }
		if i64(a) == min(i64) && i64(b) == -1 { return .Int_Overflow }
		res = u64(i64(a) / i64(b))
	} else if op == .I64_Div_U {
		if b == 0 { return .Int_Div_By_Zero }
		res = a / b
	} else if op == .I64_Rem_S {
		if b == 0 { return .Int_Div_By_Zero }
		res = 0 if (i64(a) == min(i64) && i64(b) == -1) else u64(i64(a) % i64(b))
	} else if op == .I64_Rem_U {
		if b == 0 { return .Int_Div_By_Zero }
		res = a % b
	} else if op == .I64_And { res = a & b }
	else if op == .I64_Or { res = a | b }
	else if op == .I64_Xor { res = a ~ b }
	else if op == .I64_Shl { res = a << (b & 63) }
	else if op == .I64_Shr_S { res = u64(i64(a) >> (b & 63)) }
	else if op == .I64_Shr_U { res = a >> (b & 63) }
	else if op == .I64_Rotl { res = bits.rotate_left64(a, int(b & 63)) }
	else if op == .I64_Rotr { res = bits.rotate_left64(a, int((64 - (b & 63)) & 63)) }
	stack[s - 2] = res
	return .None
}

@(private = "package")
exec_f32_op :: proc(op: Inst_Op, stack: []u64, sp: ^u32) -> Trap_Kind {
	s := sp^
	if op >= .F32_Abs && op <= .F32_Sqrt {
		a := f32_from_u64(stack[s - 1])
		r: f32 = a
		if op == .F32_Abs { r = abs(a) }
		else if op == .F32_Neg { r = -a }
		else if op == .F32_Ceil { r = math.ceil_f32(a) }
		else if op == .F32_Floor { r = math.floor_f32(a) }
		else if op == .F32_Trunc { r = math.trunc_f32(a) }
		else if op == .F32_Nearest { r = math.round_f32(a) }
		else if op == .F32_Sqrt { r = math.sqrt_f32(a) }
		stack[s - 1] = u64_from_f32(r)
		return .None
	}
	b := f32_from_u64(stack[s - 1])
	a := f32_from_u64(stack[s - 2])
	sp^ = s - 1
	if op >= .F32_Eq && op <= .F32_Ge {
		ok := false
		if op == .F32_Eq { ok = a == b }
		else if op == .F32_Ne { ok = a != b }
		else if op == .F32_Lt { ok = a < b }
		else if op == .F32_Gt { ok = a > b }
		else if op == .F32_Le { ok = a <= b }
		else if op == .F32_Ge { ok = a >= b }
		stack[s - 2] = 1 if ok else 0
		return .None
	}
	r: f32 = 0
	if op == .F32_Add { r = a + b }
	else if op == .F32_Sub { r = a - b }
	else if op == .F32_Mul { r = a * b }
	else if op == .F32_Div { r = a / b }
	else if op == .F32_Min { r = wasm_min_f32(a, b) }
	else if op == .F32_Max { r = wasm_max_f32(a, b) }
	else if op == .F32_Copysign { r = math.copy_sign_f32(a, b) }
	stack[s - 2] = u64_from_f32(r)
	return .None
}

@(private = "package")
exec_f64_op :: proc(op: Inst_Op, stack: []u64, sp: ^u32) -> Trap_Kind {
	s := sp^
	if op >= .F64_Abs && op <= .F64_Sqrt {
		a := f64_from_u64(stack[s - 1])
		r: f64 = a
		if op == .F64_Abs { r = abs(a) }
		else if op == .F64_Neg { r = -a }
		else if op == .F64_Ceil { r = math.ceil_f64(a) }
		else if op == .F64_Floor { r = math.floor_f64(a) }
		else if op == .F64_Trunc { r = math.trunc_f64(a) }
		else if op == .F64_Nearest { r = math.round_f64(a) }
		else if op == .F64_Sqrt { r = math.sqrt_f64(a) }
		stack[s - 1] = u64_from_f64(r)
		return .None
	}
	b := f64_from_u64(stack[s - 1])
	a := f64_from_u64(stack[s - 2])
	sp^ = s - 1
	if op >= .F64_Eq && op <= .F64_Ge {
		ok := false
		if op == .F64_Eq { ok = a == b }
		else if op == .F64_Ne { ok = a != b }
		else if op == .F64_Lt { ok = a < b }
		else if op == .F64_Gt { ok = a > b }
		else if op == .F64_Le { ok = a <= b }
		else if op == .F64_Ge { ok = a >= b }
		stack[s - 2] = 1 if ok else 0
		return .None
	}
	r: f64 = 0
	if op == .F64_Add { r = a + b }
	else if op == .F64_Sub { r = a - b }
	else if op == .F64_Mul { r = a * b }
	else if op == .F64_Div { r = a / b }
	else if op == .F64_Min { r = wasm_min_f64(a, b) }
	else if op == .F64_Max { r = wasm_max_f64(a, b) }
	else if op == .F64_Copysign { r = math.copy_sign_f64(a, b) }
	stack[s - 2] = u64_from_f64(r)
	return .None
}

@(private = "file")
exec_trunc_sat_op :: proc(op: Inst_Op, v: u64) -> u64 {
	if op == .I32_Trunc_Sat_F32_S {
		f := f32_from_u64(v)
		if math.is_nan(f) { return 0 }
		if f >= 2147483648.0 { return 0x7FFF_FFFF }
		if f <= -2147483648.0 { return 0x8000_0000 }
		return u64(u32(i32(f)))
	}
	if op == .I32_Trunc_Sat_F32_U {
		f := f32_from_u64(v)
		if math.is_nan(f) || f <= 0.0 { return 0 }
		if f >= 4294967296.0 { return 0xFFFF_FFFF }
		return u64(u32(f))
	}
	if op == .I32_Trunc_Sat_F64_S {
		f := f64_from_u64(v)
		if math.is_nan(f) { return 0 }
		if f >= 2147483648.0 { return 0x7FFF_FFFF }
		if f <= -2147483648.0 { return 0x8000_0000 }
		return u64(u32(i32(f)))
	}
	if op == .I32_Trunc_Sat_F64_U {
		f := f64_from_u64(v)
		if math.is_nan(f) || f <= 0.0 { return 0 }
		if f >= 4294967296.0 { return 0xFFFF_FFFF }
		return u64(u32(f))
	}
	if op == .I64_Trunc_Sat_F32_S {
		f := f32_from_u64(v)
		if math.is_nan(f) { return 0 }
		if f >= 9223372036854775808.0 { return 0x7FFF_FFFF_FFFF_FFFF }
		if f <= -9223372036854775808.0 { return 0x8000_0000_0000_0000 }
		return u64(i64(f))
	}
	if op == .I64_Trunc_Sat_F32_U {
		f := f32_from_u64(v)
		if math.is_nan(f) || f <= 0.0 { return 0 }
		if f >= 18446744073709551616.0 { return 0xFFFF_FFFF_FFFF_FFFF }
		return u64(f)
	}
	if op == .I64_Trunc_Sat_F64_S {
		f := f64_from_u64(v)
		if math.is_nan(f) { return 0 }
		if f >= 9223372036854775808.0 { return 0x7FFF_FFFF_FFFF_FFFF }
		if f <= -9223372036854775808.0 { return 0x8000_0000_0000_0000 }
		return u64(i64(f))
	}
	f := f64_from_u64(v)
	if math.is_nan(f) || f <= 0.0 { return 0 }
	if f >= 18446744073709551616.0 { return 0xFFFF_FFFF_FFFF_FFFF }
	return u64(f)
}

@(private = "file")
exec_trunc_trap_op :: proc(op: Inst_Op, v: u64) -> (u64, Trap_Kind) {
	if op == .I32_Trunc_F32_S {
		f := f32_from_u64(v)
		if math.is_nan(f) { return 0, .Invalid_Conversion }
		if f >= 2147483648.0 || f < -2147483648.0 { return 0, .Int_Overflow }
		return u64(u32(i32(f))), .None
	}
	if op == .I32_Trunc_F32_U {
		f := f32_from_u64(v)
		if math.is_nan(f) { return 0, .Invalid_Conversion }
		if f >= 4294967296.0 || f <= -1.0 { return 0, .Int_Overflow }
		return u64(u32(f)), .None
	}
	if op == .I32_Trunc_F64_S {
		f := f64_from_u64(v)
		if math.is_nan(f) { return 0, .Invalid_Conversion }
		if f >= 2147483648.0 || f <= -2147483649.0 { return 0, .Int_Overflow }
		return u64(u32(i32(f))), .None
	}
	if op == .I32_Trunc_F64_U {
		f := f64_from_u64(v)
		if math.is_nan(f) { return 0, .Invalid_Conversion }
		if f >= 4294967296.0 || f <= -1.0 { return 0, .Int_Overflow }
		return u64(u32(f)), .None
	}
	if op == .I64_Trunc_F32_S {
		f := f32_from_u64(v)
		if math.is_nan(f) { return 0, .Invalid_Conversion }
		if f >= 9223372036854775808.0 || f < -9223372036854775808.0 { return 0, .Int_Overflow }
		return u64(i64(f)), .None
	}
	if op == .I64_Trunc_F32_U {
		f := f32_from_u64(v)
		if math.is_nan(f) { return 0, .Invalid_Conversion }
		if f >= 18446744073709551616.0 || f <= -1.0 { return 0, .Int_Overflow }
		return u64(f), .None
	}
	if op == .I64_Trunc_F64_S {
		f := f64_from_u64(v)
		if math.is_nan(f) { return 0, .Invalid_Conversion }
		if f >= 9223372036854775808.0 || f < -9223372036854775808.0 { return 0, .Int_Overflow }
		return u64(i64(f)), .None
	}
	f := f64_from_u64(v)
	if math.is_nan(f) { return 0, .Invalid_Conversion }
	if f >= 18446744073709551616.0 || f <= -1.0 { return 0, .Int_Overflow }
	return u64(f), .None
}

@(private = "package")
exec_conv_op :: proc(op: Inst_Op, stack: []u64, sp: u32) -> Trap_Kind {
	v := stack[sp - 1]
	if op >= .I32_Trunc_Sat_F32_S && op <= .I64_Trunc_Sat_F64_U {
		stack[sp - 1] = exec_trunc_sat_op(op, v)
		return .None
	}
	if op == .I32_Wrap_I64 { stack[sp - 1] = u64(u32(v)); return .None }
	if op == .I64_Extend_I32_S { stack[sp - 1] = u64(i64(i32(u32(v)))); return .None }
	if op == .I64_Extend_I32_U { stack[sp - 1] = u64(u32(v)); return .None }
	if op == .F32_Convert_I32_S { stack[sp - 1] = u64_from_f32(f32(i32(u32(v)))); return .None }
	if op == .F32_Convert_I32_U { stack[sp - 1] = u64_from_f32(f32(u32(v))); return .None }
	if op == .F32_Convert_I64_S { stack[sp - 1] = u64_from_f32(f32(i64(v))); return .None }
	if op == .F32_Convert_I64_U { stack[sp - 1] = u64_from_f32(f32(v)); return .None }
	if op == .F32_Demote_F64 { stack[sp - 1] = u64_from_f32(f32(f64_from_u64(v))); return .None }
	if op == .F64_Convert_I32_S { stack[sp - 1] = u64_from_f64(f64(i32(u32(v)))); return .None }
	if op == .F64_Convert_I32_U { stack[sp - 1] = u64_from_f64(f64(u32(v))); return .None }
	if op == .F64_Convert_I64_S { stack[sp - 1] = u64_from_f64(f64(i64(v))); return .None }
	if op == .F64_Convert_I64_U { stack[sp - 1] = u64_from_f64(f64(v)); return .None }
	if op == .F64_Promote_F32 { stack[sp - 1] = u64_from_f64(f64(f32_from_u64(v))); return .None }
	if op == .I32_Reinterpret_F32 || op == .F32_Reinterpret_I32 {
		stack[sp - 1] = u64(u32(v))
		return .None
	}
	if op == .I64_Reinterpret_F64 || op == .F64_Reinterpret_I64 {
		return .None
	}
	res, trap := exec_trunc_trap_op(op, v)
	if trap != .None {
		return trap
	}
	stack[sp - 1] = res
	return .None
}
