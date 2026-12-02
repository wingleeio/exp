package core_ir

Core_Op :: enum u8 {
	Invalid,
	Const_Unit,
	Const_Bool,
	Const_Int,
	Const_Float,
	Const_String,
	Const_Bytes,
	Local_Get,
	Local_Set,
	Global_Ref,
	Fn_Ref,
	Unary_Op,
	Binary_Op,
	String_Concat,
	String_Format,
	Show_Value,
	Eq_Value,
	Compare_Value,
	Record_New,
	Record_Get,
	Record_Update,
	Record_Extend,
	Record_Restrict,
	Tuple_New,
	Tuple_Get,
	Variant_New,
	Variant_Tag,
	Variant_Field,
	Variant_Field_Set,
	Option_None,
	Option_Some,
	Option_Is_Some,
	Option_Unwrap,
	List_New,
	List_Get,
	List_Set,
	List_Len,
	List_Concat,
	List_Slice,
	List_Op,
	Vector_Op,
	Map_New,
	Map_Get,
	Map_Set,
	Map_Op,
	String_Op,
	Bytes_Op,
	Ref_New,
	Ref_Get,
	Ref_Set,
	Range_New,
	Seq,
	Let_Bind,
	If_Branch,
	Switch_Tag,
	Switch_Int,
	Switch_Str,
	Loop_While,
	Loop_For_Range,
	Loop_For_Each,
	Loop_Infinite,
	Break_Loop,
	Continue_Loop,
	Return_Val,
	Labeled_Block,
	Labeled_Break,
	Try_Finally,
	Drop_Affine,
	Defect_Trap,
	Closure_New,
	Call_Direct,
	Call_Indirect,
	Call_Extern,
	Dict_Make,
	Dict_Call,
	Handler_New,
	Handle_Scope,
	Perform_Service,
	Perform_Fail,
	Perform_Control,
	Resume_Cont,
	Error_Wrap,
	Error_Unwrap,
	Error_Match_Tag,
	Async_Prim,
	Print_Val,
	Assert_Cond,
	Assert_Eq,
}

Core_Unary_Op :: enum u8 {
	Neg_Int,
	Neg_Float,
	Not_Bool,
	Bit_Not,
	Int_To_Float,
}

Core_Bin_Op :: enum u8 {
	Add_Int,
	Sub_Int,
	Mul_Int,
	Div_Int,
	Rem_Int,
	Add_Wrap,
	Sub_Wrap,
	Mul_Wrap,
	Add_Float,
	Sub_Float,
	Mul_Float,
	Div_Float,
	Rem_Float,
	Bit_Or,
	Bit_Xor,
	Bit_And,
	Shl,
	Shr,
	Ushr,
	Eq_Prim,
	Neq_Prim,
	Ref_Eq,
	Lt_Int,
	Lte_Int,
	Gt_Int,
	Gte_Int,
	Lt_Float,
	Lte_Float,
	Gt_Float,
	Gte_Float,
	Lt_Str,
	Lte_Str,
	Gt_Str,
	Gte_Str,
	And_Bool,
	Or_Bool,
}

Async_Prim_Kind :: enum u8 {
	Scope,
	Spawn,
	Join,
	Cancel,
	Status,
	All_List,
	All_Record,
	Race,
	Timeout,
	Retry,
	Parallel,
	Sleep,
	Now,
	Yield,
	Sem_New,
	Sem_Hold,
	Chan_New,
	Chan_Bounded,
	Chan_Send,
	Chan_Recv,
	Chan_Close,
	Signal,
	On_Cancel,
}

Defect_Kind :: enum u8 {
	Panic,
	Assert_Fail,
	Assert_Eq_Fail,
	Int_Overflow,
	Div_By_Zero,
	Index_Bounds,
	Missing_Key,
	Unwrap_None,
	Capacity_Exceeded,
	Extern_Contract,
	Unreachable,
}

List_Prim_Kind :: enum u8 {
	Push,
	Pop,
	Append,
	Reverse,
	Contains,
	Index_Of,
	Map,
	Filter,
	Fold,
	Each,
	Any,
	All,
	Flat_Map,
	Sort,
	Zip,
	Is_Empty,
}

Map_Prim_Kind :: enum u8 {
	Len,
	Is_Empty,
	Contains,
	Delete,
	Keys,
	Values,
	Entries,
	Merge,
	From_List,
}

Vector_Prim_Kind :: enum u8 {
	New,
	Get,
	Set,
	Push,
	Pop,
	Len,
	Is_Empty,
	Slice,
	To_List,
	From_List,
}

String_Prim_Kind :: enum u8 {
	Len_Bytes,
	Len_Chars,
	Is_Empty,
	Contains,
	Starts_With,
	Ends_With,
	Index_Of,
	Slice,
	Trim,
	To_Upper,
	To_Lower,
	Split,
	Join,
	Replace,
	To_Int,
	To_Float,
	From_Bytes,
	To_Bytes,
}

Bytes_Prim_Kind :: enum u8 {
	New,
	Len,
	Get,
	Set,
	Slice,
	Concat,
	To_String,
}

@(rodata)
CORE_OP_NAMES := [Core_Op]string{
	.Invalid         = "invalid",
	.Const_Unit      = "const_unit",
	.Const_Bool      = "const_bool",
	.Const_Int       = "const_int",
	.Const_Float     = "const_float",
	.Const_String    = "const_string",
	.Const_Bytes     = "const_bytes",
	.Local_Get       = "local_get",
	.Local_Set       = "local_set",
	.Global_Ref      = "global_ref",
	.Fn_Ref          = "fn_ref",
	.Unary_Op        = "unary_op",
	.Binary_Op       = "binary_op",
	.String_Concat   = "string_concat",
	.String_Format   = "string_format",
	.Show_Value      = "show_value",
	.Eq_Value        = "eq_value",
	.Compare_Value   = "compare_value",
	.Record_New      = "record_new",
	.Record_Get      = "record_get",
	.Record_Update   = "record_update",
	.Record_Extend   = "record_extend",
	.Record_Restrict = "record_restrict",
	.Tuple_New       = "tuple_new",
	.Tuple_Get       = "tuple_get",
	.Variant_New       = "variant_new",
	.Variant_Tag       = "variant_tag",
	.Variant_Field     = "variant_field",
	.Variant_Field_Set = "variant_field_set",
	.Option_None       = "option_none",
	.Option_Some     = "option_some",
	.Option_Is_Some  = "option_is_some",
	.Option_Unwrap   = "option_unwrap",
	.List_New        = "list_new",
	.List_Get        = "list_get",
	.List_Set        = "list_set",
	.List_Len        = "list_len",
	.List_Concat     = "list_concat",
	.List_Slice      = "list_slice",
	.List_Op         = "list_op",
	.Vector_Op       = "vector_op",
	.Map_New         = "map_new",
	.Map_Get         = "map_get",
	.Map_Set         = "map_set",
	.Map_Op          = "map_op",
	.String_Op       = "string_op",
	.Bytes_Op        = "bytes_op",
	.Ref_New         = "ref_new",
	.Ref_Get         = "ref_get",
	.Ref_Set         = "ref_set",
	.Range_New       = "range_new",
	.Seq             = "seq",
	.Let_Bind        = "let_bind",
	.If_Branch       = "if_branch",
	.Switch_Tag      = "switch_tag",
	.Switch_Int      = "switch_int",
	.Switch_Str      = "switch_str",
	.Loop_While      = "loop_while",
	.Loop_For_Range  = "loop_for_range",
	.Loop_For_Each   = "loop_for_each",
	.Loop_Infinite   = "loop_infinite",
	.Break_Loop      = "break_loop",
	.Continue_Loop   = "continue_loop",
	.Return_Val      = "return_val",
	.Labeled_Block   = "labeled_block",
	.Labeled_Break   = "labeled_break",
	.Try_Finally     = "try_finally",
	.Drop_Affine     = "drop_affine",
	.Defect_Trap     = "defect_trap",
	.Closure_New     = "closure_new",
	.Call_Direct     = "call_direct",
	.Call_Indirect   = "call_indirect",
	.Call_Extern     = "call_extern",
	.Dict_Make       = "dict_make",
	.Dict_Call       = "dict_call",
	.Handler_New     = "handler_new",
	.Handle_Scope    = "handle_scope",
	.Perform_Service = "perform_service",
	.Perform_Fail    = "perform_fail",
	.Perform_Control = "perform_control",
	.Resume_Cont     = "resume_cont",
	.Error_Wrap      = "error_wrap",
	.Error_Unwrap    = "error_unwrap",
	.Error_Match_Tag = "error_match_tag",
	.Async_Prim      = "async_prim",
	.Print_Val       = "print_val",
	.Assert_Cond     = "assert_cond",
	.Assert_Eq       = "assert_eq",
}

@(rodata)
CORE_UNARY_OP_NAMES := [Core_Unary_Op]string{
	.Neg_Int      = "neg_int",
	.Neg_Float    = "neg_float",
	.Not_Bool     = "not_bool",
	.Bit_Not      = "bit_not",
	.Int_To_Float = "int_to_float",
}

@(rodata)
CORE_BIN_OP_NAMES := [Core_Bin_Op]string{
	.Add_Int   = "add_int",
	.Sub_Int   = "sub_int",
	.Mul_Int   = "mul_int",
	.Div_Int   = "div_int",
	.Rem_Int   = "rem_int",
	.Add_Wrap  = "add_wrap",
	.Sub_Wrap  = "sub_wrap",
	.Mul_Wrap  = "mul_wrap",
	.Add_Float = "add_float",
	.Sub_Float = "sub_float",
	.Mul_Float = "mul_float",
	.Div_Float = "div_float",
	.Rem_Float = "rem_float",
	.Bit_Or    = "bit_or",
	.Bit_Xor   = "bit_xor",
	.Bit_And   = "bit_and",
	.Shl       = "shl",
	.Shr       = "shr",
	.Ushr      = "ushr",
	.Eq_Prim   = "eq_prim",
	.Neq_Prim  = "neq_prim",
	.Ref_Eq    = "ref_eq",
	.Lt_Int    = "lt_int",
	.Lte_Int   = "lte_int",
	.Gt_Int    = "gt_int",
	.Gte_Int   = "gte_int",
	.Lt_Float  = "lt_float",
	.Lte_Float = "lte_float",
	.Gt_Float  = "gt_float",
	.Gte_Float = "gte_float",
	.Lt_Str    = "lt_str",
	.Lte_Str   = "lte_str",
	.Gt_Str    = "gt_str",
	.Gte_Str   = "gte_str",
	.And_Bool  = "and_bool",
	.Or_Bool   = "or_bool",
}

@(rodata)
ASYNC_PRIM_NAMES := [Async_Prim_Kind]string{
	.Scope        = "scope",
	.Spawn        = "spawn",
	.Join         = "join",
	.Cancel       = "cancel",
	.Status       = "status",
	.All_List     = "all_list",
	.All_Record   = "all_record",
	.Race         = "race",
	.Timeout      = "timeout",
	.Retry        = "retry",
	.Parallel     = "parallel",
	.Sleep        = "sleep",
	.Now          = "now",
	.Yield        = "yield",
	.Sem_New      = "sem_new",
	.Sem_Hold     = "sem_hold",
	.Chan_New     = "chan_new",
	.Chan_Bounded = "chan_bounded",
	.Chan_Send    = "chan_send",
	.Chan_Recv    = "chan_recv",
	.Chan_Close   = "chan_close",
	.Signal       = "signal",
	.On_Cancel    = "on_cancel",
}

@(rodata)
DEFECT_KIND_NAMES := [Defect_Kind]string{
	.Panic             = "panic",
	.Assert_Fail       = "assert_fail",
	.Assert_Eq_Fail    = "assert_eq_fail",
	.Int_Overflow      = "int_overflow",
	.Div_By_Zero       = "div_by_zero",
	.Index_Bounds      = "index_bounds",
	.Missing_Key       = "missing_key",
	.Unwrap_None       = "unwrap_none",
	.Capacity_Exceeded = "capacity_exceeded",
	.Extern_Contract   = "extern_contract",
	.Unreachable       = "unreachable",
}

@(rodata)
LIST_PRIM_NAMES := [List_Prim_Kind]string{
	.Push     = "push",
	.Pop      = "pop",
	.Append   = "append",
	.Reverse  = "reverse",
	.Contains = "contains",
	.Index_Of = "index_of",
	.Map      = "map",
	.Filter   = "filter",
	.Fold     = "fold",
	.Each     = "each",
	.Any      = "any",
	.All      = "all",
	.Flat_Map = "flat_map",
	.Sort     = "sort",
	.Zip      = "zip",
	.Is_Empty = "is_empty",
}

@(rodata)
MAP_PRIM_NAMES := [Map_Prim_Kind]string{
	.Len       = "len",
	.Is_Empty  = "is_empty",
	.Contains  = "contains",
	.Delete    = "delete",
	.Keys      = "keys",
	.Values    = "values",
	.Entries   = "entries",
	.Merge     = "merge",
	.From_List = "from_list",
}

@(rodata)
VECTOR_PRIM_NAMES := [Vector_Prim_Kind]string{
	.New       = "new",
	.Get       = "get",
	.Set       = "set",
	.Push      = "push",
	.Pop       = "pop",
	.Len       = "len",
	.Is_Empty  = "is_empty",
	.Slice     = "slice",
	.To_List   = "to_list",
	.From_List = "from_list",
}

@(rodata)
STRING_PRIM_NAMES := [String_Prim_Kind]string{
	.Len_Bytes   = "len_bytes",
	.Len_Chars   = "len_chars",
	.Is_Empty    = "is_empty",
	.Contains    = "contains",
	.Starts_With = "starts_with",
	.Ends_With   = "ends_with",
	.Index_Of    = "index_of",
	.Slice       = "slice",
	.Trim        = "trim",
	.To_Upper    = "to_upper",
	.To_Lower    = "to_lower",
	.Split       = "split",
	.Join        = "join",
	.Replace     = "replace",
	.To_Int      = "to_int",
	.To_Float    = "to_float",
	.From_Bytes  = "from_bytes",
	.To_Bytes    = "to_bytes",
}

@(rodata)
BYTES_PRIM_NAMES := [Bytes_Prim_Kind]string{
	.New       = "new",
	.Len       = "len",
	.Get       = "get",
	.Set       = "set",
	.Slice     = "slice",
	.Concat    = "concat",
	.To_String = "to_string",
}

get_op_name :: proc(op: Core_Op) -> string {
	return CORE_OP_NAMES[op]
}

get_unary_op_name :: proc(op: Core_Unary_Op) -> string {
	return CORE_UNARY_OP_NAMES[op]
}

get_bin_op_name :: proc(op: Core_Bin_Op) -> string {
	return CORE_BIN_OP_NAMES[op]
}

get_async_prim_name :: proc(kind: Async_Prim_Kind) -> string {
	return ASYNC_PRIM_NAMES[kind]
}

get_defect_kind_name :: proc(kind: Defect_Kind) -> string {
	return DEFECT_KIND_NAMES[kind]
}

get_list_prim_name :: proc(kind: List_Prim_Kind) -> string {
	return LIST_PRIM_NAMES[kind]
}

get_map_prim_name :: proc(kind: Map_Prim_Kind) -> string {
	return MAP_PRIM_NAMES[kind]
}

get_vector_prim_name :: proc(kind: Vector_Prim_Kind) -> string {
	return VECTOR_PRIM_NAMES[kind]
}

get_string_prim_name :: proc(kind: String_Prim_Kind) -> string {
	return STRING_PRIM_NAMES[kind]
}

get_bytes_prim_name :: proc(kind: Bytes_Prim_Kind) -> string {
	return BYTES_PRIM_NAMES[kind]
}
