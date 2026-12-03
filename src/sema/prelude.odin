package sema

import "exp:base"

ABIL_SHOW :: Abil_Def_Id(1)
ABIL_EQ   :: Abil_Def_Id(2)
ABIL_ORD  :: Abil_Def_Id(3)
ABIL_ADD  :: Abil_Def_Id(4)
ABIL_SUB  :: Abil_Def_Id(5)
ABIL_MUL  :: Abil_Def_Id(6)
ABIL_DIV  :: Abil_Def_Id(7)
ABIL_REM  :: Abil_Def_Id(8)
ABIL_NEG  :: Abil_Def_Id(9)

BUILTIN_ABIL_COUNT :: u32(9)

Prelude_Fn_Kind :: enum u8 {
	None,
	Print,
	Show,
	Panic,
	Assert,
	Assert_Eq,
	Test,
	Fail,
	Escape,
	Ref_Eq,
}

Prelude_Static_Kind :: enum u8 {
	None,
	Float_Pi,
	Ref_New,
	Vector_New,
	Vector_From_List,
	Bytes_New,
	Map_From_List,
	String_From_Bytes,
	Row_Map,
	Row_Fold,
	Async_Scope,
	Async_Spawn,
	Async_All,
	Async_Race,
	Async_Timeout,
	Async_Retry,
	Async_Parallel,
	Async_Sleep,
	Async_Now,
	Async_Yield,
	Async_Signal,
	Async_On_Cancel,
	Channel_New,
	Channel_Bounded,
	Semaphore_New,
}

Prelude_Method_Kind :: enum u8 {
	None,
	Int_Abs,
	Int_To_Float,
	Int_Ms,
	Int_S,
	Float_Abs,
	Distinct_Value,
	Opt_Unwrap,
	Opt_Is_Some,
	Opt_Is_None,
	Opt_Unwrap_Or,
	Ref_Get,
	Ref_Set,
	List_Len,
	List_Is_Empty,
	List_Get,
	List_Set,
	List_Push,
	List_Pop,
	List_Append,
	List_Reverse,
	List_Contains,
	List_Index_Of,
	List_Slice,
	List_Map,
	List_Filter,
	List_Fold,
	List_Each,
	List_Any,
	List_All,
	List_Flat_Map,
	List_Sort,
	List_Zip,
	List_Join,
	Vec_Len,
	Vec_Is_Empty,
	Vec_Get,
	Vec_Set,
	Vec_Push,
	Vec_Pop,
	Vec_Slice,
	Vec_To_List,
	Map_Len,
	Map_Is_Empty,
	Map_Get,
	Map_Set,
	Map_Delete,
	Map_Contains,
	Map_Keys,
	Map_Values,
	Map_Entries,
	Map_Merge,
	Str_Len,
	Str_Len_Bytes,
	Str_Len_Chars,
	Str_Is_Empty,
	Str_Contains,
	Str_Starts_With,
	Str_Ends_With,
	Str_Index_Of,
	Str_Slice,
	Str_Trim,
	Str_To_Upper,
	Str_To_Lower,
	Str_Split,
	Str_Replace,
	Str_To_Int,
	Str_To_Float,
	Str_To_Bytes,
	Bytes_Len,
	Bytes_Get,
	Bytes_Set,
	Bytes_Slice,
	Bytes_Concat,
	Bytes_To_String,
	Chan_Send,
	Chan_Receive,
	Chan_Close,
	Chan_Each,
	Sem_Hold,
	Fiber_Join,
	Fiber_Cancel,
	Fiber_Status,
}

Prelude_Syms :: struct {
	s_unit:          base.Str_Id,
	s_never:         base.Str_Id,
	s_bool:          base.Str_Id,
	s_int:           base.Str_Id,
	s_float:         base.Str_Id,
	s_string:        base.Str_Id,
	s_bytes:         base.Str_Id,
	s_range:         base.Str_Id,
	s_option:        base.Str_Id,
	s_some:          base.Str_Id,
	s_none:          base.Str_Id,
	s_list:          base.Str_Id,
	s_vector:        base.Str_Id,
	s_map:           base.Str_Id,
	s_ref:           base.Str_Id,
	s_handler:       base.Str_Id,
	s_error:         base.Str_Id,
	s_fail_eff:      base.Str_Id,
	s_async_eff:     base.Str_Id,
	s_spawn_eff:     base.Str_Id,
	s_fiber:         base.Str_Id,
	s_channel:       base.Str_Id,
	s_semaphore:     base.Str_Id,
	s_row:           base.Str_Id,
	s_show_abil:     base.Str_Id,
	s_eq_abil:       base.Str_Id,
	s_ord_abil:      base.Str_Id,
	s_add_abil:      base.Str_Id,
	s_sub_abil:      base.Str_Id,
	s_mul_abil:      base.Str_Id,
	s_div_abil:      base.Str_Id,
	s_rem_abil:      base.Str_Id,
	s_neg_abil:      base.Str_Id,
	s_show:          base.Str_Id,
	s_eq:            base.Str_Id,
	s_compare:       base.Str_Id,
	s_add:           base.Str_Id,
	s_sub:           base.Str_Id,
	s_mul:           base.Str_Id,
	s_div:           base.Str_Id,
	s_rem:           base.Str_Id,
	s_neg:           base.Str_Id,
	s_print:         base.Str_Id,
	s_panic:         base.Str_Id,
	s_assert:        base.Str_Id,
	s_assert_eq:     base.Str_Id,
	s_test:          base.Str_Id,
	s_fail:          base.Str_Id,
	s_escape:        base.Str_Id,
	s_pi:            base.Str_Id,
	s_new:           base.Str_Id,
	s_from_list:     base.Str_Id,
	s_from_bytes:    base.Str_Id,
	s_map_fn:        base.Str_Id,
	s_fold:          base.Str_Id,
	s_filter:        base.Str_Id,
	s_each:          base.Str_Id,
	s_any:           base.Str_Id,
	s_all:           base.Str_Id,
	s_flat_map:      base.Str_Id,
	s_sort:          base.Str_Id,
	s_zip:           base.Str_Id,
	s_join:          base.Str_Id,
	s_abs:           base.Str_Id,
	s_to_float:      base.Str_Id,
	s_ms:            base.Str_Id,
	s_value:         base.Str_Id,
	s_unwrap:        base.Str_Id,
	s_is_some:       base.Str_Id,
	s_is_none:       base.Str_Id,
	s_unwrap_or:     base.Str_Id,
	s_get:           base.Str_Id,
	s_set:           base.Str_Id,
	s_len:           base.Str_Id,
	s_is_empty:      base.Str_Id,
	s_push:          base.Str_Id,
	s_pop:           base.Str_Id,
	s_append:        base.Str_Id,
	s_reverse:       base.Str_Id,
	s_contains:      base.Str_Id,
	s_index_of:      base.Str_Id,
	s_slice:         base.Str_Id,
	s_to_list:       base.Str_Id,
	s_delete:        base.Str_Id,
	s_keys:          base.Str_Id,
	s_values:        base.Str_Id,
	s_entries:       base.Str_Id,
	s_merge:         base.Str_Id,
	s_len_bytes:     base.Str_Id,
	s_len_chars:     base.Str_Id,
	s_starts_with:   base.Str_Id,
	s_ends_with:     base.Str_Id,
	s_trim:          base.Str_Id,
	s_to_upper:      base.Str_Id,
	s_to_lower:      base.Str_Id,
	s_split:         base.Str_Id,
	s_replace:       base.Str_Id,
	s_to_int:        base.Str_Id,
	s_to_bytes:      base.Str_Id,
	s_concat:        base.Str_Id,
	s_to_string:     base.Str_Id,
	s_scope:         base.Str_Id,
	s_race:          base.Str_Id,
	s_timeout:       base.Str_Id,
	s_retry:         base.Str_Id,
	s_parallel:      base.Str_Id,
	s_sleep:         base.Str_Id,
	s_now:           base.Str_Id,
	s_yield:         base.Str_Id,
	s_bounded:       base.Str_Id,
	s_send:          base.Str_Id,
	s_receive:       base.Str_Id,
	s_close:         base.Str_Id,
	s_hold:          base.Str_Id,
	s_cancel:        base.Str_Id,
	s_status:        base.Str_Id,
	s_self:          base.Str_Id,
	s_wildcard:      base.Str_Id,
	s_tail:          base.Str_Id,
	s_inline_blocks: base.Str_Id,
	s_extern:        base.Str_Id,
	s_macro:         base.Str_Id,
	s_js:            base.Str_Id,
	s_module:        base.Str_Id,
	s_global:        base.Str_Id,
	s_name:          base.Str_Id,
	s_async_key:     base.Str_Id,
	s_throws:        base.Str_Id,
	s_raise:         base.Str_Id,
	s_spawn:         base.Str_Id,
	s_s:             base.Str_Id,
	s_fiber_status:  base.Str_Id,
	s_running:       base.Str_Id,
	s_completed:     base.Str_Id,
	s_cancelled:     base.Str_Id,
	s_failed:        base.Str_Id,
	s_wasm:          base.Str_Id,
	s_native:        base.Str_Id,
	s_method:        base.Str_Id,
	s_attempts:       base.Str_Id,
	s_limit:          base.Str_Id,
	s_delay:          base.Str_Id,
	s_val:            base.Str_Id,
	s_index_get:      base.Str_Id,
	s_index_set:      base.Str_Id,
	s_instanceof:     base.Str_Id,
	s_raw:            base.Str_Id,
	s_null_none:      base.Str_Id,
	s_variadic:       base.Str_Id,
	s_omit_undefined: base.Str_Id,
	s_default:        base.Str_Id,
	s_namespace:      base.Str_Id,
	s_side_effect:    base.Str_Id,
	s_dynamic_import: base.Str_Id,
	s_type_key:       base.Str_Id,
	s_extends:        base.Str_Id,
	s_signal:         base.Str_Id,
	s_on_cancel:      base.Str_Id,
	s_abort_signal:   base.Str_Id,
	s_ref_eq:         base.Str_Id,
	s_range_key:      base.Str_Id,
	s_union2:         base.Str_Id,
	s_union3:         base.Str_Id,
	s_union4:         base.Str_Id,
	s_identity:       base.Str_Id,
	s_export_default: base.Str_Id,
	s_export_class:   base.Str_Id,
	s_extends_module: base.Str_Id,
	s_extends_name:   base.Str_Id,
	s_init_field:     base.Str_Id,
}

@(private = "file")
intern_req :: proc(it: ^base.String_Interner, text: string, ok_all: ^bool) -> base.Str_Id {
	id, ok := base.intern_string(it, text)
	if !ok {
		ok_all^ = false
	}
	return id
}

@(private = "file")
prelude_syms_init_types :: proc(ps: ^Prelude_Syms, it: ^base.String_Interner, ok: ^bool) {
	ps.s_unit = intern_req(it, "Unit", ok)
	ps.s_never = intern_req(it, "Never", ok)
	ps.s_bool = intern_req(it, "Bool", ok)
	ps.s_int = intern_req(it, "Int", ok)
	ps.s_float = intern_req(it, "Float", ok)
	ps.s_string = intern_req(it, "String", ok)
	ps.s_bytes = intern_req(it, "Bytes", ok)
	ps.s_range = intern_req(it, "Range", ok)
	ps.s_option = intern_req(it, "Option", ok)
	ps.s_some = intern_req(it, "Some", ok)
	ps.s_none = intern_req(it, "None", ok)
	ps.s_list = intern_req(it, "List", ok)
	ps.s_vector = intern_req(it, "Vector", ok)
	ps.s_map = intern_req(it, "Map", ok)
	ps.s_ref = intern_req(it, "Ref", ok)
	ps.s_handler = intern_req(it, "Handler", ok)
	ps.s_error = intern_req(it, "Error", ok)
	ps.s_fail_eff = intern_req(it, "Fail", ok)
	ps.s_async_eff = intern_req(it, "Async", ok)
	ps.s_spawn_eff = intern_req(it, "Spawn", ok)
	ps.s_fiber = intern_req(it, "Fiber", ok)
	ps.s_channel = intern_req(it, "Channel", ok)
	ps.s_semaphore = intern_req(it, "Semaphore", ok)
	ps.s_row = intern_req(it, "Row", ok)
	ps.s_show_abil = intern_req(it, "Show", ok)
	ps.s_eq_abil = intern_req(it, "Eq", ok)
	ps.s_ord_abil = intern_req(it, "Ord", ok)
	ps.s_add_abil = intern_req(it, "Add", ok)
	ps.s_sub_abil = intern_req(it, "Sub", ok)
	ps.s_mul_abil = intern_req(it, "Mul", ok)
	ps.s_div_abil = intern_req(it, "Div", ok)
	ps.s_rem_abil = intern_req(it, "Rem", ok)
	ps.s_neg_abil = intern_req(it, "Neg", ok)
}

@(private = "file")
prelude_syms_init_methods_a :: proc(ps: ^Prelude_Syms, it: ^base.String_Interner, ok: ^bool) {
	ps.s_show = intern_req(it, "show", ok)
	ps.s_eq = intern_req(it, "eq", ok)
	ps.s_compare = intern_req(it, "compare", ok)
	ps.s_add = intern_req(it, "add", ok)
	ps.s_sub = intern_req(it, "sub", ok)
	ps.s_mul = intern_req(it, "mul", ok)
	ps.s_div = intern_req(it, "div", ok)
	ps.s_rem = intern_req(it, "rem", ok)
	ps.s_neg = intern_req(it, "neg", ok)
	ps.s_print = intern_req(it, "print", ok)
	ps.s_panic = intern_req(it, "panic", ok)
	ps.s_assert = intern_req(it, "assert", ok)
	ps.s_assert_eq = intern_req(it, "assertEq", ok)
	ps.s_test = intern_req(it, "test", ok)
	ps.s_fail = intern_req(it, "fail", ok)
	ps.s_escape = intern_req(it, "escape", ok)
	ps.s_pi = intern_req(it, "pi", ok)
	ps.s_new = intern_req(it, "new", ok)
	ps.s_from_list = intern_req(it, "fromList", ok)
	ps.s_from_bytes = intern_req(it, "fromBytes", ok)
	ps.s_map_fn = intern_req(it, "map", ok)
	ps.s_fold = intern_req(it, "fold", ok)
	ps.s_filter = intern_req(it, "filter", ok)
	ps.s_each = intern_req(it, "each", ok)
	ps.s_any = intern_req(it, "any", ok)
	ps.s_all = intern_req(it, "all", ok)
	ps.s_flat_map = intern_req(it, "flatMap", ok)
	ps.s_sort = intern_req(it, "sort", ok)
	ps.s_zip = intern_req(it, "zip", ok)
	ps.s_join = intern_req(it, "join", ok)
	ps.s_abs = intern_req(it, "abs", ok)
	ps.s_to_float = intern_req(it, "toFloat", ok)
	ps.s_ms = intern_req(it, "ms", ok)
	ps.s_value = intern_req(it, "value", ok)
	ps.s_unwrap = intern_req(it, "unwrap", ok)
	ps.s_is_some = intern_req(it, "isSome", ok)
	ps.s_is_none = intern_req(it, "isNone", ok)
	ps.s_unwrap_or = intern_req(it, "unwrapOr", ok)
	ps.s_get = intern_req(it, "get", ok)
	ps.s_set = intern_req(it, "set", ok)
	ps.s_len = intern_req(it, "len", ok)
	ps.s_is_empty = intern_req(it, "isEmpty", ok)
	ps.s_push = intern_req(it, "push", ok)
	ps.s_pop = intern_req(it, "pop", ok)
	ps.s_append = intern_req(it, "append", ok)
	ps.s_reverse = intern_req(it, "reverse", ok)
}

@(private = "file")
prelude_syms_init_methods_b :: proc(ps: ^Prelude_Syms, it: ^base.String_Interner, ok: ^bool) {
	ps.s_contains = intern_req(it, "contains", ok)
	ps.s_index_of = intern_req(it, "indexOf", ok)
	ps.s_slice = intern_req(it, "slice", ok)
	ps.s_to_list = intern_req(it, "toList", ok)
	ps.s_delete = intern_req(it, "delete", ok)
	ps.s_keys = intern_req(it, "keys", ok)
	ps.s_values = intern_req(it, "values", ok)
	ps.s_entries = intern_req(it, "entries", ok)
	ps.s_merge = intern_req(it, "merge", ok)
	ps.s_len_bytes = intern_req(it, "lenBytes", ok)
	ps.s_len_chars = intern_req(it, "lenChars", ok)
	ps.s_starts_with = intern_req(it, "startsWith", ok)
	ps.s_ends_with = intern_req(it, "endsWith", ok)
	ps.s_trim = intern_req(it, "trim", ok)
	ps.s_to_upper = intern_req(it, "toUpper", ok)
	ps.s_to_lower = intern_req(it, "toLower", ok)
	ps.s_split = intern_req(it, "split", ok)
	ps.s_replace = intern_req(it, "replace", ok)
	ps.s_to_int = intern_req(it, "toInt", ok)
	ps.s_to_bytes = intern_req(it, "toBytes", ok)
	ps.s_concat = intern_req(it, "concat", ok)
	ps.s_to_string = intern_req(it, "toString", ok)
	ps.s_scope = intern_req(it, "scope", ok)
	ps.s_race = intern_req(it, "race", ok)
	ps.s_timeout = intern_req(it, "timeout", ok)
	ps.s_retry = intern_req(it, "retry", ok)
	ps.s_parallel = intern_req(it, "parallel", ok)
	ps.s_sleep = intern_req(it, "sleep", ok)
	ps.s_now = intern_req(it, "now", ok)
	ps.s_yield = intern_req(it, "yield", ok)
	ps.s_bounded = intern_req(it, "bounded", ok)
	ps.s_send = intern_req(it, "send", ok)
	ps.s_receive = intern_req(it, "receive", ok)
	ps.s_close = intern_req(it, "close", ok)
	ps.s_hold = intern_req(it, "hold", ok)
	ps.s_cancel = intern_req(it, "cancel", ok)
	ps.s_status = intern_req(it, "status", ok)
	ps.s_self = intern_req(it, "self", ok)
	ps.s_wildcard = intern_req(it, "_", ok)
	ps.s_tail = intern_req(it, "tail", ok)
	ps.s_inline_blocks = intern_req(it, "inline_blocks", ok)
	ps.s_extern = intern_req(it, "extern", ok)
	ps.s_macro = intern_req(it, "macro", ok)
	ps.s_js = intern_req(it, "js", ok)
	ps.s_module = intern_req(it, "module", ok)
	ps.s_global = intern_req(it, "global", ok)
	ps.s_name = intern_req(it, "name", ok)
	ps.s_async_key = intern_req(it, "async", ok)
	ps.s_throws = intern_req(it, "throws", ok)
	ps.s_raise = intern_req(it, "raise", ok)
	ps.s_spawn = intern_req(it, "spawn", ok)
	ps.s_s = intern_req(it, "s", ok)
	ps.s_fiber_status = intern_req(it, "FiberStatus", ok)
	ps.s_running = intern_req(it, "Running", ok)
	ps.s_completed = intern_req(it, "Completed", ok)
	ps.s_cancelled = intern_req(it, "Cancelled", ok)
	ps.s_failed = intern_req(it, "Failed", ok)
	ps.s_wasm = intern_req(it, "wasm", ok)
	ps.s_native = intern_req(it, "native", ok)
	ps.s_method = intern_req(it, "method", ok)
	ps.s_attempts = intern_req(it, "attempts", ok)
	ps.s_limit = intern_req(it, "limit", ok)
	ps.s_delay = intern_req(it, "delay", ok)
}

@(private = "file")
prelude_syms_init_web :: proc(ps: ^Prelude_Syms, it: ^base.String_Interner, ok: ^bool) {
	ps.s_val = intern_req(it, "val", ok)
	ps.s_index_get = intern_req(it, "index_get", ok)
	ps.s_index_set = intern_req(it, "index_set", ok)
	ps.s_instanceof = intern_req(it, "instanceof", ok)
	ps.s_raw = intern_req(it, "raw", ok)
	ps.s_null_none = intern_req(it, "null_none", ok)
	ps.s_variadic = intern_req(it, "variadic", ok)
	ps.s_omit_undefined = intern_req(it, "omit_undefined", ok)
	ps.s_default = intern_req(it, "default", ok)
	ps.s_namespace = intern_req(it, "namespace", ok)
	ps.s_side_effect = intern_req(it, "side_effect", ok)
	ps.s_dynamic_import = intern_req(it, "dynamic_import", ok)
	ps.s_type_key = intern_req(it, "type", ok)
	ps.s_extends = intern_req(it, "extends", ok)
	ps.s_signal = intern_req(it, "signal", ok)
	ps.s_on_cancel = intern_req(it, "onCancel", ok)
	ps.s_abort_signal = intern_req(it, "AbortSignal", ok)
	ps.s_ref_eq = intern_req(it, "refEq", ok)
	ps.s_range_key = intern_req(it, "range", ok)
	ps.s_union2 = intern_req(it, "Union2", ok)
	ps.s_union3 = intern_req(it, "Union3", ok)
	ps.s_union4 = intern_req(it, "Union4", ok)
	ps.s_identity = intern_req(it, "identity", ok)
	ps.s_export_default = intern_req(it, "export_default", ok)
	ps.s_export_class = intern_req(it, "export_class", ok)
	ps.s_extends_module = intern_req(it, "extends_module", ok)
	ps.s_extends_name = intern_req(it, "extends_name", ok)
	ps.s_init_field = intern_req(it, "__init", ok)
}

prelude_syms_init :: proc(ps: ^Prelude_Syms, it: ^base.String_Interner) -> bool {
	ok := true
	prelude_syms_init_types(ps, it, &ok)
	prelude_syms_init_methods_a(ps, it, &ok)
	prelude_syms_init_methods_b(ps, it, &ok)
	prelude_syms_init_web(ps, it, &ok)
	return ok
}

find_prelude_fn :: proc(ps: ^Prelude_Syms, name: base.Str_Id) -> Prelude_Fn_Kind {
	if name == ps.s_print {
		return .Print
	}
	if name == ps.s_show {
		return .Show
	}
	if name == ps.s_panic {
		return .Panic
	}
	if name == ps.s_assert {
		return .Assert
	}
	if name == ps.s_assert_eq {
		return .Assert_Eq
	}
	if name == ps.s_test {
		return .Test
	}
	if name == ps.s_fail {
		return .Fail
	}
	if name == ps.s_escape {
		return .Escape
	}
	if name == ps.s_ref_eq {
		return .Ref_Eq
	}
	return .None
}

find_prelude_static :: proc(
	ps: ^Prelude_Syms,
	type_name: base.Str_Id,
	member: base.Str_Id,
) -> Prelude_Static_Kind {
	if type_name == ps.s_float && member == ps.s_pi {
		return .Float_Pi
	}
	if type_name == ps.s_ref && member == ps.s_new {
		return .Ref_New
	}
	if type_name == ps.s_vector {
		if member == ps.s_new {
			return .Vector_New
		}
		if member == ps.s_from_list {
			return .Vector_From_List
		}
	}
	if type_name == ps.s_bytes && member == ps.s_new {
		return .Bytes_New
	}
	if type_name == ps.s_map && member == ps.s_from_list {
		return .Map_From_List
	}
	if type_name == ps.s_string && member == ps.s_from_bytes {
		return .String_From_Bytes
	}
	if type_name == ps.s_row {
		if member == ps.s_map_fn {
			return .Row_Map
		}
		if member == ps.s_fold {
			return .Row_Fold
		}
	}
	if type_name == ps.s_async_eff {
		return find_prelude_async_static(ps, member)
	}
	if type_name == ps.s_channel {
		if member == ps.s_new {
			return .Channel_New
		}
		if member == ps.s_bounded {
			return .Channel_Bounded
		}
	}
	if type_name == ps.s_semaphore && member == ps.s_new {
		return .Semaphore_New
	}
	return .None
}

@(private = "file")
find_prelude_async_static :: proc(ps: ^Prelude_Syms, member: base.Str_Id) -> Prelude_Static_Kind {
	if member == ps.s_scope {
		return .Async_Scope
	}
	if member == ps.s_spawn {
		return .Async_Spawn
	}
	if member == ps.s_all {
		return .Async_All
	}
	if member == ps.s_race {
		return .Async_Race
	}
	if member == ps.s_timeout {
		return .Async_Timeout
	}
	if member == ps.s_retry {
		return .Async_Retry
	}
	if member == ps.s_parallel {
		return .Async_Parallel
	}
	if member == ps.s_sleep {
		return .Async_Sleep
	}
	if member == ps.s_now {
		return .Async_Now
	}
	if member == ps.s_yield {
		return .Async_Yield
	}
	if member == ps.s_signal {
		return .Async_Signal
	}
	if member == ps.s_on_cancel {
		return .Async_On_Cancel
	}
	return .None
}

@(private = "file")
find_list_method :: proc(ps: ^Prelude_Syms, name: base.Str_Id) -> Prelude_Method_Kind {
	if name == ps.s_len {
		return .List_Len
	}
	if name == ps.s_is_empty {
		return .List_Is_Empty
	}
	if name == ps.s_get {
		return .List_Get
	}
	if name == ps.s_set {
		return .List_Set
	}
	if name == ps.s_push {
		return .List_Push
	}
	if name == ps.s_pop {
		return .List_Pop
	}
	if name == ps.s_append {
		return .List_Append
	}
	if name == ps.s_reverse {
		return .List_Reverse
	}
	if name == ps.s_contains {
		return .List_Contains
	}
	if name == ps.s_index_of {
		return .List_Index_Of
	}
	if name == ps.s_slice {
		return .List_Slice
	}
	if name == ps.s_map_fn {
		return .List_Map
	}
	if name == ps.s_filter {
		return .List_Filter
	}
	if name == ps.s_fold {
		return .List_Fold
	}
	if name == ps.s_each {
		return .List_Each
	}
	if name == ps.s_any {
		return .List_Any
	}
	if name == ps.s_all {
		return .List_All
	}
	if name == ps.s_flat_map {
		return .List_Flat_Map
	}
	if name == ps.s_sort {
		return .List_Sort
	}
	if name == ps.s_zip {
		return .List_Zip
	}
	if name == ps.s_join {
		return .List_Join
	}
	return .None
}

@(private = "file")
find_string_method :: proc(ps: ^Prelude_Syms, name: base.Str_Id) -> Prelude_Method_Kind {
	if name == ps.s_len {
		return .Str_Len
	}
	if name == ps.s_len_bytes {
		return .Str_Len_Bytes
	}
	if name == ps.s_len_chars {
		return .Str_Len_Chars
	}
	if name == ps.s_is_empty {
		return .Str_Is_Empty
	}
	if name == ps.s_contains {
		return .Str_Contains
	}
	if name == ps.s_starts_with {
		return .Str_Starts_With
	}
	if name == ps.s_ends_with {
		return .Str_Ends_With
	}
	if name == ps.s_index_of {
		return .Str_Index_Of
	}
	if name == ps.s_slice {
		return .Str_Slice
	}
	if name == ps.s_trim {
		return .Str_Trim
	}
	if name == ps.s_to_upper {
		return .Str_To_Upper
	}
	if name == ps.s_to_lower {
		return .Str_To_Lower
	}
	if name == ps.s_split {
		return .Str_Split
	}
	if name == ps.s_replace {
		return .Str_Replace
	}
	if name == ps.s_to_int {
		return .Str_To_Int
	}
	if name == ps.s_to_float {
		return .Str_To_Float
	}
	if name == ps.s_to_bytes {
		return .Str_To_Bytes
	}
	return .None
}

@(private = "file")
find_vector_method :: proc(ps: ^Prelude_Syms, name: base.Str_Id) -> Prelude_Method_Kind {
	if name == ps.s_len {
		return .Vec_Len
	}
	if name == ps.s_is_empty {
		return .Vec_Is_Empty
	}
	if name == ps.s_get {
		return .Vec_Get
	}
	if name == ps.s_set {
		return .Vec_Set
	}
	if name == ps.s_push {
		return .Vec_Push
	}
	if name == ps.s_pop {
		return .Vec_Pop
	}
	if name == ps.s_slice {
		return .Vec_Slice
	}
	if name == ps.s_to_list {
		return .Vec_To_List
	}
	return .None
}

@(private = "file")
find_map_method :: proc(ps: ^Prelude_Syms, name: base.Str_Id) -> Prelude_Method_Kind {
	if name == ps.s_len {
		return .Map_Len
	}
	if name == ps.s_is_empty {
		return .Map_Is_Empty
	}
	if name == ps.s_get {
		return .Map_Get
	}
	if name == ps.s_set {
		return .Map_Set
	}
	if name == ps.s_delete {
		return .Map_Delete
	}
	if name == ps.s_contains {
		return .Map_Contains
	}
	if name == ps.s_keys {
		return .Map_Keys
	}
	if name == ps.s_values {
		return .Map_Values
	}
	if name == ps.s_entries {
		return .Map_Entries
	}
	if name == ps.s_merge {
		return .Map_Merge
	}
	return .None
}

@(private = "file")
find_bytes_method :: proc(ps: ^Prelude_Syms, name: base.Str_Id) -> Prelude_Method_Kind {
	if name == ps.s_len {
		return .Bytes_Len
	}
	if name == ps.s_get {
		return .Bytes_Get
	}
	if name == ps.s_set {
		return .Bytes_Set
	}
	if name == ps.s_slice {
		return .Bytes_Slice
	}
	if name == ps.s_concat {
		return .Bytes_Concat
	}
	if name == ps.s_to_string {
		return .Bytes_To_String
	}
	return .None
}

@(private = "file")
find_conc_method :: proc(
	ps: ^Prelude_Syms,
	kind: Type_Kind,
	name: base.Str_Id,
) -> Prelude_Method_Kind {
	if kind == .Channel {
		if name == ps.s_send {
			return .Chan_Send
		}
		if name == ps.s_receive {
			return .Chan_Receive
		}
		if name == ps.s_close {
			return .Chan_Close
		}
		if name == ps.s_each {
			return .Chan_Each
		}
	}
	if kind == .Semaphore {
		return .Sem_Hold if name == ps.s_hold else .None
	}
	if kind == .Fiber {
		if name == ps.s_join {
			return .Fiber_Join
		}
		if name == ps.s_cancel {
			return .Fiber_Cancel
		}
		if name == ps.s_status {
			return .Fiber_Status
		}
	}
	return .None
}

@(private = "file")
find_prim_or_conc_method :: proc(
	ps: ^Prelude_Syms,
	kind: Type_Kind,
	name: base.Str_Id,
) -> Prelude_Method_Kind {
	switch kind {
	case .Prim_Int, .Int_Lit_Poly:
		if name == ps.s_abs {
			return .Int_Abs
		}
		if name == ps.s_to_float {
			return .Int_To_Float
		}
		if name == ps.s_ms {
			return .Int_Ms
		}
		if name == ps.s_s {
			return .Int_S
		}
	case .Prim_Float:
		return .Float_Abs if name == ps.s_abs else .None
	case .Distinct:
		return .Distinct_Value if name == ps.s_value else .None
	case .Option:
		if name == ps.s_unwrap {
			return .Opt_Unwrap
		}
		if name == ps.s_is_some {
			return .Opt_Is_Some
		}
		if name == ps.s_is_none {
			return .Opt_Is_None
		}
		if name == ps.s_unwrap_or {
			return .Opt_Unwrap_Or
		}
	case .Ref:
		if name == ps.s_get {
			return .Ref_Get
		}
		if name == ps.s_set {
			return .Ref_Set
		}
	case .Channel, .Semaphore, .Fiber:
		return find_conc_method(ps, kind, name)
	case .Invalid, .Prim_Unit, .Prim_Never, .Prim_Bool, .Prim_String, .Prim_Bytes, .Var, .Link,
		.Gen, .Rigid, .App, .Fn, .Tuple, .Record, .Variant, .List, .Vector, .Map, .Range,
		.Handler, .Error_Union, .Fail_Set, .Opaque_Extern:
	}
	return .None
}

find_prelude_method :: proc(
	ps: ^Prelude_Syms,
	kind: Type_Kind,
	name: base.Str_Id,
) -> Prelude_Method_Kind {
	switch kind {
	case .List:
		return find_list_method(ps, name)
	case .Prim_String:
		return find_string_method(ps, name)
	case .Vector:
		return find_vector_method(ps, name)
	case .Map:
		return find_map_method(ps, name)
	case .Prim_Bytes:
		return find_bytes_method(ps, name)
	case .Prim_Int, .Int_Lit_Poly, .Prim_Float, .Distinct, .Option, .Ref, .Channel, .Semaphore,
		.Fiber:
		return find_prim_or_conc_method(ps, kind, name)
	case .Invalid, .Prim_Unit, .Prim_Never, .Prim_Bool, .Var, .Link, .Gen, .Rigid, .App, .Fn,
		.Tuple, .Record, .Variant, .Range, .Handler, .Error_Union, .Fail_Set, .Opaque_Extern:
		return .None
	}
	unreachable()
}
