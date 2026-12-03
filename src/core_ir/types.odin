package core_ir

import "exp:base"

MAX_CORE_NODES_PER_MODULE :: u32(4_194_304)
MAX_IR_DEPTH              :: u32(1_024)
MAX_ABI_MODES_PER_FN      :: u32(6)
MAX_DEVIRT_DEPTH          :: u32(16)
MAX_DEVIRT_CLONES         :: u32(4_096)
MAX_INTERVAL_WIDEN_ITERS  :: u32(4)
MAX_COLLECTION_LEN        :: u32(max(u32))
MAX_CORE_EXTRA            :: u32(16_777_216)
MAX_CORE_FUNCS            :: u32(262_144)
MAX_CORE_LOCALS           :: u32(1_048_576)
MAX_CORE_TYPES            :: u32(262_144)
MAX_CORE_CTORS            :: u32(524_288)
MAX_CORE_FIELDS           :: u32(1_048_576)
MAX_CORE_POOL_ITEMS       :: u32(1_048_576)
MAX_CORE_STR_BYTES        :: u32(64 * 1024 * 1024)
OPEN_FIELD_INDEX          :: u32(max(u32))
SAFE_INT53_MIN            :: i64(-9_007_199_254_740_991)
SAFE_INT53_MAX            :: i64(9_007_199_254_740_991)

Local_Id  :: distinct u32
Global_Id :: distinct u32
Extern_Id :: distinct u32
Label_Id  :: distinct u32

INVALID_LOCAL  :: Local_Id(0)
INVALID_GLOBAL :: Global_Id(0)
INVALID_EXTERN :: Extern_Id(0)
INVALID_LABEL  :: Label_Id(0)

Core_Type_Kind :: enum u8 {
	Unit,
	Never,
	Bool,
	Int,
	Float,
	String,
	Bytes,
	Record,
	Tuple,
	Variant,
	Option,
	List,
	Vector,
	Map,
	Ref,
	Fn,
	Handler,
	Error_Union,
	Fiber,
	Channel,
	Semaphore,
	Opaque_Extern,
	Poly_Var,
}

Core_Type_Field :: struct {
	name:      base.Str_Id,
	type_id:   base.Type_Id,
	occ_index: u16,
	is_mut:    bool,
}

Core_Ctor_Desc :: struct {
	name:             base.Str_Id,
	tag:              u16,
	fields_start:     u32,
	fields_len:       u16,
	has_named_fields: bool,
}

Effect_Flag :: enum u8 {
	Service,
	Fail,
	Async,
	Abortive,
	One_Shot,
	Multi_Shot,
}

Effect_Flags :: bit_set[Effect_Flag; u8]

Abi_Mode :: enum u8 {
	Pure,
	Fail,
	Async,
	Async_Fail,
	Cps,
	Async_Cps,
}

Handler_Shape :: enum u8 {
	Service,
	Abortive,
	One_Shot_Control,
	Multi_Shot_Control,
}

Ownership_Mode :: enum u8 {
	Lent,
	Sink,
}

Escape_Mode :: enum u8 {
	Second_Class,
	First_Class,
}

Core_Flag :: enum u16 {
	Is_Tail_Call,
	Unique_In_Place,
	Is_Affine_Drop,
	Is_Elided_Check,
	Is_Inlined_Block,
	Is_Exported,
	Is_Extern,
	Is_Method,
	May_Touch_Sync_Fail,
	Is_Async_Cleanup,
	Is_Unique_Return,
	Is_Intra_Proc,
}

Core_Flags :: bit_set[Core_Flag; u16]

Core_Type_Desc :: struct {
	kind:               Core_Type_Kind,
	name:               base.Str_Id,
	elem_type:          base.Type_Id,
	value_type:         base.Type_Id,
	fields_start:       u32,
	fields_len:         u16,
	ctors_start:        u32,
	ctors_len:          u16,
	fn_params_start:    u32,
	fn_params_len:      u16,
	fn_ret:             base.Type_Id,
	fn_effects:         Effect_Flags,
	fn_abi_mode:        Abi_Mode,
	handler_effect_id:  base.Effect_Id,
	handler_shape:      Handler_Shape,
	underlying_type:    base.Type_Id,
	generic_base:       base.Type_Id,
	generic_args_start: u32,
	generic_args_len:   u16,
	poly_var_index:     u16,
	is_affine:          bool,
	close_fn:           base.Func_Id,
	is_erased_distinct: bool,
	is_host_handle:     bool,
	has_mut_fields:     bool,
	extern_ts_name:     base.Str_Id,
}

Js_Binding_Kind :: enum u8 {
	Module,
	Module_Default,
	Module_Namespace,
	Side_Effect,
	Dynamic_Import,
	Global,
	Val,
	Method,
	Get,
	Set,
	New,
	Index_Get,
	Index_Set,
	Instanceof,
	Identity,
}

Js_Extern_Meta :: struct {
	binding_kind:    Js_Binding_Kind,
	is_async_bridge: bool,
	is_raw:          bool,
	null_none:       bool,
	is_variadic:     bool,
	omit_undefined:  bool,
	is_val:          bool,
	int_range_kind:  u8,
	module_name:     base.Str_Id,
	foreign_name:    base.Str_Id,
	throws_fail_ty:  base.Type_Id,
	throws_ctor_tag: i32,
}

Js_Export_Meta :: struct {
	export_default: bool,
	class_name:     base.Str_Id,
	extends_module: base.Str_Id,
	extends_name:   base.Str_Id,
}

Wasm_Extern_Meta :: struct {
	import_module: base.Str_Id,
	import_name:   base.Str_Id,
}

Native_Abi_Kind :: enum u8 {
	C_Abi,
	System_Abi,
}

Native_Extern_Meta :: struct {
	library_name: base.Str_Id,
	symbol_name:  base.Str_Id,
	abi_kind:     Native_Abi_Kind,
}

Extern_Target_Meta :: union {
	Js_Extern_Meta,
	Wasm_Extern_Meta,
	Native_Extern_Meta,
}

Target_Kind :: enum u8 {
	Js_Es2022,
	Wasm_Gc,
	Native_C,
}

Target_Caps :: struct {
	target:                Target_Kind,
	has_native_async:      bool,
	has_native_tail_calls: bool,
	has_gc:                bool,
	safe_fast_int_bits:    u8,
}

Core_Export_Kind :: enum u8 {
	Func,
	Global,
	Type,
}

Int_Range :: struct {
	min_i64: i64,
	max_i64: i64,
}

INT_RANGE_UNSET :: Int_Range{min_i64 = 1, max_i64 = 0}

is_range_known :: proc(r: Int_Range) -> bool {
	return r.min_i64 <= r.max_i64
}

compute_abi_mode :: proc(effects: Effect_Flags) -> Abi_Mode {
	if .One_Shot in effects || .Multi_Shot in effects {
		return .Async_Cps if .Async in effects else .Cps
	}
	if .Async in effects {
		return .Async_Fail if .Fail in effects else .Async
	}
	if .Fail in effects {
		return .Fail
	}
	return .Pure
}

is_control_effects :: proc(effects: Effect_Flags) -> bool {
	return .Abortive in effects || .One_Shot in effects || .Multi_Shot in effects
}

is_resumable_effects :: proc(effects: Effect_Flags) -> bool {
	return .One_Shot in effects || .Multi_Shot in effects
}

int_range_full :: proc() -> Int_Range {
	return Int_Range{min_i64 = min(i64), max_i64 = max(i64)}
}

int_range_const :: proc(value: i64) -> Int_Range {
	return Int_Range{min_i64 = value, max_i64 = value}
}

int_range_join :: proc(a: Int_Range, b: Int_Range) -> Int_Range {
	if !is_range_known(a) {
		return b
	}
	if !is_range_known(b) {
		return a
	}
	return Int_Range{
		min_i64 = min(a.min_i64, b.min_i64),
		max_i64 = max(a.max_i64, b.max_i64),
	}
}

is_range_int32 :: proc(r: Int_Range) -> bool {
	if !is_range_known(r) {
		return false
	}
	return r.min_i64 >= i64(min(i32)) && r.max_i64 <= i64(max(i32))
}

is_range_safe_int53 :: proc(r: Int_Range) -> bool {
	if !is_range_known(r) {
		return false
	}
	return r.min_i64 >= SAFE_INT53_MIN && r.max_i64 <= SAFE_INT53_MAX
}
