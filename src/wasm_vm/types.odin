package wasm_vm

import "core:mem"
import "exp:base"

WASM_PAGE_BYTES       :: u32(65536)
MAX_WASM_TYPES        :: u32(4096)
MAX_WASM_FUNCS        :: u32(16384)
MAX_WASM_GLOBALS      :: u32(4096)
MAX_WASM_TABLE_ELEMS  :: u32(16384)
MAX_WASM_CALL_DEPTH   :: u32(256)
MAX_WASM_VALUE_STACK  :: u32(16384)
MAX_WASM_LOCALS       :: u32(4096)
MAX_WASM_BLOCKS       :: u32(256)

Val_Type :: enum u8 {
	I32 = 0x7F,
	I64 = 0x7E,
	F32 = 0x7D,
	F64 = 0x7C,
}

Trap_Kind :: enum u8 {
	None,
	Invalid_Module,
	Unreachable,
	Fuel_Exceeded,
	Memory_OOB,
	Call_Stack_Overflow,
	Value_Stack_Overflow,
	Int_Div_By_Zero,
	Int_Overflow,
	Invalid_Conversion,
	Indirect_Call_OOB,
	Indirect_Call_Null,
	Indirect_Call_Type_Mismatch,
	Missing_Import,
	Missing_Export,
	Host_Error,
}

Inst_Op :: enum u8 {
	Unreachable,
	Nop,
	Block,
	Loop,
	If,
	Else,
	End,
	Br,
	Br_If,
	Br_Table,
	Return,
	Call,
	Call_Indirect,
	Drop,
	Select,
	Local_Get,
	Local_Set,
	Local_Tee,
	Global_Get,
	Global_Set,
	I32_Load,
	I64_Load,
	F32_Load,
	F64_Load,
	I32_Load8_S,
	I32_Load8_U,
	I32_Load16_S,
	I32_Load16_U,
	I64_Load8_S,
	I64_Load8_U,
	I64_Load16_S,
	I64_Load16_U,
	I64_Load32_S,
	I64_Load32_U,
	I32_Store,
	I64_Store,
	F32_Store,
	F64_Store,
	I32_Store8,
	I32_Store16,
	I64_Store8,
	I64_Store16,
	I64_Store32,
	Memory_Size,
	Memory_Grow,
	Memory_Copy,
	Memory_Fill,
	I32_Const,
	I64_Const,
	F32_Const,
	F64_Const,
	I32_Eqz,
	I32_Eq,
	I32_Ne,
	I32_Lt_S,
	I32_Lt_U,
	I32_Gt_S,
	I32_Gt_U,
	I32_Le_S,
	I32_Le_U,
	I32_Ge_S,
	I32_Ge_U,
	I64_Eqz,
	I64_Eq,
	I64_Ne,
	I64_Lt_S,
	I64_Lt_U,
	I64_Gt_S,
	I64_Gt_U,
	I64_Le_S,
	I64_Le_U,
	I64_Ge_S,
	I64_Ge_U,
	F32_Eq,
	F32_Ne,
	F32_Lt,
	F32_Gt,
	F32_Le,
	F32_Ge,
	F64_Eq,
	F64_Ne,
	F64_Lt,
	F64_Gt,
	F64_Le,
	F64_Ge,
	I32_Clz,
	I32_Ctz,
	I32_Popcnt,
	I32_Add,
	I32_Sub,
	I32_Mul,
	I32_Div_S,
	I32_Div_U,
	I32_Rem_S,
	I32_Rem_U,
	I32_And,
	I32_Or,
	I32_Xor,
	I32_Shl,
	I32_Shr_S,
	I32_Shr_U,
	I32_Rotl,
	I32_Rotr,
	I64_Clz,
	I64_Ctz,
	I64_Popcnt,
	I64_Add,
	I64_Sub,
	I64_Mul,
	I64_Div_S,
	I64_Div_U,
	I64_Rem_S,
	I64_Rem_U,
	I64_And,
	I64_Or,
	I64_Xor,
	I64_Shl,
	I64_Shr_S,
	I64_Shr_U,
	I64_Rotl,
	I64_Rotr,
	F32_Abs,
	F32_Neg,
	F32_Ceil,
	F32_Floor,
	F32_Trunc,
	F32_Nearest,
	F32_Sqrt,
	F32_Add,
	F32_Sub,
	F32_Mul,
	F32_Div,
	F32_Min,
	F32_Max,
	F32_Copysign,
	F64_Abs,
	F64_Neg,
	F64_Ceil,
	F64_Floor,
	F64_Trunc,
	F64_Nearest,
	F64_Sqrt,
	F64_Add,
	F64_Sub,
	F64_Mul,
	F64_Div,
	F64_Min,
	F64_Max,
	F64_Copysign,
	I32_Wrap_I64,
	I32_Trunc_F32_S,
	I32_Trunc_F32_U,
	I32_Trunc_F64_S,
	I32_Trunc_F64_U,
	I64_Extend_I32_S,
	I64_Extend_I32_U,
	I64_Trunc_F32_S,
	I64_Trunc_F32_U,
	I64_Trunc_F64_S,
	I64_Trunc_F64_U,
	F32_Convert_I32_S,
	F32_Convert_I32_U,
	F32_Convert_I64_S,
	F32_Convert_I64_U,
	F32_Demote_F64,
	F64_Convert_I32_S,
	F64_Convert_I32_U,
	F64_Convert_I64_S,
	F64_Convert_I64_U,
	F64_Promote_F32,
	I32_Reinterpret_F32,
	I64_Reinterpret_F64,
	F32_Reinterpret_I32,
	F64_Reinterpret_I64,
	I32_Extend8_S,
	I32_Extend16_S,
	I64_Extend8_S,
	I64_Extend16_S,
	I64_Extend32_S,
	I32_Trunc_Sat_F32_S,
	I32_Trunc_Sat_F32_U,
	I32_Trunc_Sat_F64_S,
	I32_Trunc_Sat_F64_U,
	I64_Trunc_Sat_F32_S,
	I64_Trunc_Sat_F32_U,
	I64_Trunc_Sat_F64_S,
	I64_Trunc_Sat_F64_U,
}

Inst :: struct {
	op:     Inst_Op,
	flags:  u8,
	arity:  u16,
	a:      u32,
	b:      u32,
	imm64:  u64,
}

Func_Type :: struct {
	params_start:  u32,
	params_len:    u16,
	results_start: u32,
	results_len:   u16,
}

Import_Desc :: struct {
	mod_name: string,
	name:     string,
	type_idx: u32,
}

Export_Kind :: enum u8 {
	Func   = 0,
	Table  = 1,
	Memory = 2,
	Global = 3,
}

Export_Desc :: struct {
	name:  string,
	kind:  Export_Kind,
	index: u32,
}

Global_Desc :: struct {
	val_type: Val_Type,
	mutable:  bool,
	init_val: u64,
}

Elem_Segment :: struct {
	offset:      u32,
	funcs_start: u32,
	funcs_len:   u32,
}

Data_Segment :: struct {
	offset:     u32,
	data_start: u32,
	data_len:   u32,
	is_passive: bool,
}

Func_Body :: struct {
	type_idx:     u32,
	locals_count: u32,
	insts_start:  u32,
	insts_len:    u32,
}

Br_Target :: struct {
	pc:    u32,
	arity: u16,
	drop:  u16,
}

Module :: struct {
	alloc:           mem.Allocator,
	types:           []Func_Type,
	type_vals:       []Val_Type,
	imports:         []Import_Desc,
	func_type_idxs:  []u32,
	bodies:          []Func_Body,
	insts:           []Inst,
	br_targets:      []Br_Target,
	globals:         []Global_Desc,
	exports:         []Export_Desc,
	elems:           []Elem_Segment,
	elem_funcs:      []u32,
	data_segs:       []Data_Segment,
	data_bytes:      []u8,
	str_pool:        []u8,
	mem_min_pages:   u32,
	mem_max_pages:   u32,
	has_mem_max:     bool,
	has_memory:      bool,
	table_min:       u32,
	start_func:      u32,
	has_start:       bool,
}

Host_Fn :: #type proc(
	inst: ^Instance,
	user_data: rawptr,
	args: []u64,
	results: []u64,
) -> Trap_Kind

Host_Import :: struct {
	mod_name: string,
	name:     string,
	fn:       Host_Fn,
}

Vm_Config :: struct {
	fuel_limit:        u64,
	memory_limit_bytes: u32,
}

Linear_Memory :: struct {
	arena:       base.Virtual_Arena,
	initialized: bool,
	data:        []u8,
	pages:       u32,
	max_pages:   u32,
	limit_pages: u32,
}

Call_Frame :: struct {
	func_idx:   u32,
	pc:         u32,
	insts_end:  u32,
	local_base: u32,
	stack_base: u32,
	ret_arity:  u16,
}

Instance :: struct {
	alloc:          mem.Allocator,
	mod:            ^Module,
	cfg:            Vm_Config,
	memory:         Linear_Memory,
	globals:        []u64,
	table:          []u32,
	host_fns:       []Host_Fn,
	user_data:      rawptr,
	val_stack:      []u64,
	locals_buf:     []u64,
	frames:         []Call_Frame,
	fuel_remaining: u64,
	fuel_used:      u64,
	last_trap:      Trap_Kind,
}

DEFAULT_VM_CONFIG :: Vm_Config{
	fuel_limit         = base.DEFAULT_MACRO_FUEL,
	memory_limit_bytes = base.DEFAULT_MACRO_MEMORY_BYTES,
}
