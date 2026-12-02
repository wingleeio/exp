package core_ir

import "exp:base"

@(private = "file")
Print_Frame :: struct {
	node_id:   base.Core_Id,
	child_idx: u32,
	indent:    u16,
}

@(private = "file")
CORE_TYPE_KIND_NAMES := [Core_Type_Kind]string{
	.Unit          = "Unit",
	.Never         = "Never",
	.Bool          = "Bool",
	.Int           = "Int",
	.Float         = "Float",
	.String        = "String",
	.Bytes         = "Bytes",
	.Record        = "Record",
	.Tuple         = "Tuple",
	.Variant       = "Variant",
	.Option        = "Option",
	.List          = "List",
	.Vector        = "Vector",
	.Map           = "Map",
	.Ref           = "Ref",
	.Fn            = "Fn",
	.Handler       = "Handler",
	.Error_Union   = "Error_Union",
	.Fiber         = "Fiber",
	.Channel       = "Channel",
	.Semaphore     = "Semaphore",
	.Opaque_Extern = "Opaque_Extern",
	.Poly_Var      = "Poly_Var",
}

@(private = "file")
ABI_MODE_NAMES := [Abi_Mode]string{
	.Pure       = "Pure",
	.Fail       = "Fail",
	.Async      = "Async",
	.Async_Fail = "Async_Fail",
	.Cps        = "Cps",
	.Async_Cps  = "Async_Cps",
}

@(private = "file")
HANDLER_SHAPE_NAMES := [Handler_Shape]string{
	.Service            = "Service",
	.Abortive           = "Abortive",
	.One_Shot_Control   = "One_Shot_Control",
	.Multi_Shot_Control = "Multi_Shot_Control",
}

@(private = "file")
EFFECT_FLAG_NAMES := [Effect_Flag]string{
	.Service    = "service",
	.Fail       = "fail",
	.Async      = "async",
	.Abortive   = "abortive",
	.One_Shot   = "one_shot",
	.Multi_Shot = "multi_shot",
}

@(private = "file")
CORE_FLAG_NAMES := [Core_Flag]string{
	.Is_Tail_Call        = "tail_call",
	.Unique_In_Place     = "unique_in_place",
	.Is_Affine_Drop      = "affine_drop",
	.Is_Elided_Check     = "elided_check",
	.Is_Inlined_Block    = "inlined_block",
	.Is_Exported         = "exported",
	.Is_Extern           = "extern",
	.Is_Method           = "method",
	.May_Touch_Sync_Fail = "may_touch_sync_fail",
	.Is_Async_Cleanup    = "async_cleanup",
	.Is_Unique_Return    = "unique_return",
	.Is_Intra_Proc       = "intra_proc",
}

@(private = "file")
print_indent :: proc(out: ^base.Byte_Builder, level: u16) -> bool {
	for i := u16(0); i < level; i += 1 {
		if !base.push_string(out, "  ") {
			return false
		}
	}
	return true
}

@(private = "file")
print_str_id :: proc(mod: ^Core_Module, id: base.Str_Id, out: ^base.Byte_Builder) -> bool {
	if id == base.INVALID_STR {
		return base.push_string(out, "<anon>")
	}
	if mod.interner != nil && u32(id) <= mod.interner.entry_count {
		return base.push_string(out, base.get_interned_string(mod.interner, id))
	}
	return base.push_byte(out, 's') && base.push_u64(out, u64(id))
}

@(private = "file")
print_type_ref :: proc(ty: base.Type_Id, out: ^base.Byte_Builder) -> bool {
	return base.push_byte(out, 't') && base.push_u64(out, u64(ty))
}

@(private = "file")
print_effect_flags :: proc(eff: Effect_Flags, out: ^base.Byte_Builder) -> bool {
	if eff == {} {
		return true
	}
	if !base.push_string(out, " eff{") {
		return false
	}
	first := true
	for flag in Effect_Flag {
		if flag in eff {
			if !first && !base.push_byte(out, ',') {
				return false
			}
			first = false
			if !base.push_string(out, EFFECT_FLAG_NAMES[flag]) {
				return false
			}
		}
	}
	return base.push_byte(out, '}')
}

@(private = "file")
print_core_flags :: proc(flags: Core_Flags, out: ^base.Byte_Builder) -> bool {
	if flags == {} {
		return true
	}
	if !base.push_string(out, " [") {
		return false
	}
	first := true
	for flag in Core_Flag {
		if flag in flags {
			if !first && !base.push_byte(out, ',') {
				return false
			}
			first = false
			if !base.push_string(out, CORE_FLAG_NAMES[flag]) {
				return false
			}
		}
	}
	return base.push_byte(out, ']')
}

@(private = "file")
print_type_fields :: proc(
	mod: ^Core_Module,
	start: u32,
	count: u16,
	out: ^base.Byte_Builder,
) -> bool {
	end, ok := base.checked_add_u32(start, u32(count))
	if !ok || int(end) > len(mod.fields_table) {
		return base.push_string(out, "{?}")
	}
	if !base.push_byte(out, '{') {
		return false
	}
	for i := start; i < end; i += 1 {
		if i > start && !base.push_string(out, ", ") {
			return false
		}
		f := mod.fields_table[i]
		if !print_str_id(mod, f.name, out) || !base.push_byte(out, ':') ||
			!print_type_ref(f.type_id, out) {
			return false
		}
		if f.occ_index > 0 {
			if !base.push_byte(out, '#') || !base.push_u64(out, u64(f.occ_index)) {
				return false
			}
		}
	}
	return base.push_byte(out, '}')
}

@(private = "file")
print_type_ctors :: proc(
	mod: ^Core_Module,
	start: u32,
	count: u16,
	out: ^base.Byte_Builder,
) -> bool {
	end, ok := base.checked_add_u32(start, u32(count))
	if !ok || int(end) > len(mod.ctors_table) {
		return base.push_string(out, "{?}")
	}
	if !base.push_byte(out, '{') {
		return false
	}
	for i := start; i < end; i += 1 {
		if i > start && !base.push_string(out, " | ") {
			return false
		}
		c := mod.ctors_table[i]
		if !print_str_id(mod, c.name, out) || !base.push_byte(out, '#') ||
			!base.push_u64(out, u64(c.tag)) {
			return false
		}
		if c.fields_len > 0 && !print_type_fields(mod, c.fields_start, c.fields_len, out) {
			return false
		}
	}
	return base.push_byte(out, '}')
}

@(private = "file")
print_type_id_list :: proc(
	mod: ^Core_Module,
	start: u32,
	count: u16,
	out: ^base.Byte_Builder,
) -> bool {
	if !check_extra_range(mod, start, u32(count)) {
		return base.push_string(out, "(?)")
	}
	if !base.push_byte(out, '(') {
		return false
	}
	for i := u32(0); i < u32(count); i += 1 {
		if i > 0 && !base.push_string(out, ", ") {
			return false
		}
		if !print_type_ref(base.Type_Id(mod.extra[start + i]), out) {
			return false
		}
	}
	return base.push_byte(out, ')')
}

@(private = "file")
print_type_desc :: proc(mod: ^Core_Module, idx: u32, out: ^base.Byte_Builder) -> bool {
	td := mod.types_table[idx]
	if !base.push_string(out, "type t") || !base.push_u64(out, u64(idx)) ||
		!base.push_string(out, " = ") || !base.push_string(out, CORE_TYPE_KIND_NAMES[td.kind]) {
		return false
	}
	if td.name != base.INVALID_STR {
		if !base.push_byte(out, ' ') || !print_str_id(mod, td.name, out) {
			return false
		}
	}
	switch td.kind {
	case .Record, .Tuple:
		if !base.push_byte(out, ' ') || !print_type_fields(mod, td.fields_start, td.fields_len, out) {
			return false
		}
	case .Variant, .Error_Union:
		if !base.push_byte(out, ' ') || !print_type_ctors(mod, td.ctors_start, td.ctors_len, out) {
			return false
		}
	case .Option, .List, .Vector, .Ref, .Fiber, .Channel:
		if td.elem_type != base.INVALID_TYPE {
			if !base.push_byte(out, '<') || !print_type_ref(td.elem_type, out) ||
				!base.push_byte(out, '>') {
				return false
			}
		}
	case .Map:
		if !base.push_byte(out, '<') || !print_type_ref(td.elem_type, out) ||
			!base.push_string(out, ", ") || !print_type_ref(td.value_type, out) ||
			!base.push_byte(out, '>') {
			return false
		}
	case .Fn:
		if !base.push_byte(out, ' ') ||
			!print_type_id_list(mod, td.fn_params_start, td.fn_params_len, out) ||
			!base.push_string(out, " -> ") || !print_type_ref(td.fn_ret, out) ||
			!print_effect_flags(td.fn_effects, out) || !base.push_string(out, " abi=") ||
			!base.push_string(out, ABI_MODE_NAMES[td.fn_abi_mode]) {
			return false
		}
	case .Handler:
		if !base.push_string(out, " e") || !base.push_u64(out, u64(td.handler_effect_id)) ||
			!base.push_byte(out, ' ') || !base.push_string(out, HANDLER_SHAPE_NAMES[td.handler_shape]) {
			return false
		}
	case .Poly_Var:
		if !base.push_byte(out, '#') || !base.push_u64(out, u64(td.poly_var_index)) {
			return false
		}
	case .Unit, .Never, .Bool, .Int, .Float, .String, .Bytes, .Semaphore, .Opaque_Extern:
	}
	if td.is_affine && !base.push_string(out, " affine") {
		return false
	}
	if td.is_erased_distinct && !base.push_string(out, " distinct") {
		return false
	}
	if td.is_host_handle && !base.push_string(out, " host_handle") {
		return false
	}
	return base.push_byte(out, '\n')
}

@(private = "file")
print_effects_and_handlers :: proc(mod: ^Core_Module, out: ^base.Byte_Builder) -> bool {
	for i := 1; i < len(mod.effects); i += 1 {
		eff := mod.effects[i]
		if !base.push_string(out, "effect e") || !base.push_u64(out, u64(eff.id)) ||
			!base.push_byte(out, ' ') || !print_str_id(mod, eff.name, out) ||
			!base.push_string(out, " shape=") ||
			!base.push_string(out, HANDLER_SHAPE_NAMES[eff.default_shape]) ||
			!base.push_string(out, " ops=") || !base.push_u64(out, u64(eff.ops_len)) ||
			!base.push_byte(out, '\n') {
			return false
		}
	}
	for i := 1; i < len(mod.handlers); i += 1 {
		hdl := mod.handlers[i]
		if !base.push_string(out, "handler h") || !base.push_u64(out, u64(hdl.id)) ||
			!base.push_byte(out, ' ') || !print_str_id(mod, hdl.name, out) ||
			!base.push_string(out, " for e") || !base.push_u64(out, u64(hdl.effect_id)) ||
			!base.push_string(out, " shape=") ||
			!base.push_string(out, HANDLER_SHAPE_NAMES[hdl.shape]) ||
			!base.push_string(out, " clauses=") || !base.push_u64(out, u64(hdl.clauses_len)) {
			return false
		}
		if hdl.return_fn != base.INVALID_FUNC {
			if !base.push_string(out, " return=f") || !base.push_u64(out, u64(hdl.return_fn)) {
				return false
			}
		}
		if !base.push_byte(out, '\n') {
			return false
		}
	}
	return true
}

@(private = "file")
js_binding_kind_str :: proc(k: Js_Binding_Kind) -> string {
	switch k {
	case .Module:           return "module"
	case .Module_Default:   return "module_default"
	case .Module_Namespace: return "module_namespace"
	case .Side_Effect:      return "side_effect"
	case .Dynamic_Import:   return "dynamic_import"
	case .Global:           return "global"
	case .Val:              return "val"
	case .Method:           return "method"
	case .Get:              return "get"
	case .Set:              return "set"
	case .New:              return "new"
	case .Index_Get:        return "index_get"
	case .Index_Set:        return "index_set"
	case .Instanceof:       return "instanceof"
	case .Identity:         return "identity"
	}
	unreachable()
}

@(private = "file")
print_extern_target_meta :: proc(
	mod: ^Core_Module,
	meta: Extern_Target_Meta,
	out: ^base.Byte_Builder,
) -> bool {
	switch m in meta {
	case Js_Extern_Meta:
		kind_str := js_binding_kind_str(m.binding_kind)
		if !base.push_string(out, " js(") || !base.push_string(out, kind_str) ||
			!base.push_string(out, " mod=") || !print_str_id(mod, m.module_name, out) ||
			!base.push_string(out, " name=") || !print_str_id(mod, m.foreign_name, out) {
			return false
		}
		if m.is_async_bridge && !base.push_string(out, " async_bridge") {
			return false
		}
		if m.throws_fail_ty != base.INVALID_TYPE {
			if !base.push_string(out, " throws=") || !print_type_ref(m.throws_fail_ty, out) {
				return false
			}
		}
		return base.push_byte(out, ')')
	case Wasm_Extern_Meta:
		return base.push_string(out, " wasm(mod=") &&
			print_str_id(mod, m.import_module, out) &&
			base.push_string(out, " name=") &&
			print_str_id(mod, m.import_name, out) &&
			base.push_byte(out, ')')
	case Native_Extern_Meta:
		abi_str := "c" if m.abi_kind == .C_Abi else "system"
		return base.push_string(out, " native(lib=") &&
			print_str_id(mod, m.library_name, out) &&
			base.push_string(out, " sym=") &&
			print_str_id(mod, m.symbol_name, out) &&
			base.push_string(out, " abi=") &&
			base.push_string(out, abi_str) &&
			base.push_byte(out, ')')
	}
	return true
}

@(private = "file")
print_externs :: proc(mod: ^Core_Module, out: ^base.Byte_Builder) -> bool {
	for i := 1; i < len(mod.externs); i += 1 {
		ext := mod.externs[i]
		if !base.push_string(out, "extern x") || !base.push_u64(out, u64(ext.id)) ||
			!base.push_byte(out, ' ') || !print_str_id(mod, ext.name, out) ||
			!print_type_id_list(mod, ext.params_start, ext.params_len, out) ||
			!base.push_string(out, " -> ") || !print_type_ref(ext.ret_type, out) ||
			!print_effect_flags(ext.effect_flags, out) || !base.push_string(out, " abi=") ||
			!base.push_string(out, ABI_MODE_NAMES[ext.abi_mode]) ||
			!print_extern_target_meta(mod, ext.target_meta, out) || !base.push_byte(out, '\n') {
			return false
		}
	}
	return true
}

@(private = "file")
print_node_payload_consts :: proc(
	mod: ^Core_Module,
	op: Core_Op,
	d: Core_Node_Data,
	out: ^base.Byte_Builder,
) -> bool {
	switch op {
	case .Const_Bool:
		return base.push_string(out, " true" if d.a != 0 else " false")
	case .Const_Int:
		if int(d.a) < len(mod.int_pool) {
			return base.push_byte(out, ' ') && base.push_i64(out, mod.int_pool[d.a])
		}
		return base.push_string(out, " <oob_int>")
	case .Const_Float:
		if int(d.a) < len(mod.float_pool) {
			return base.push_byte(out, ' ') && base.push_f64(out, mod.float_pool[d.a])
		}
		return base.push_string(out, " <oob_float>")
	case .Const_String, .Const_Bytes:
		end, ok := base.checked_add_u32(d.a, d.b)
		if ok && int(end) <= len(mod.str_pool) {
			return base.push_byte(out, ' ') &&
				base.push_json_string(out, string(mod.str_pool[d.a:end]))
		}
		return base.push_string(out, " <oob_str>")
	case .Local_Get, .Local_Set, .Let_Bind, .Resume_Cont:
		return base.push_string(out, " l") && base.push_u64(out, u64(d.a))
	case .Global_Ref:
		return base.push_string(out, " g") && base.push_u64(out, u64(d.a))
	case .Fn_Ref:
		return base.push_string(out, " f") && base.push_u64(out, u64(d.a))
	case .Unary_Op:
		return base.push_byte(out, ' ') && base.push_string(out, get_unary_op_name(Core_Unary_Op(d.a)))
	case .Binary_Op:
		return base.push_byte(out, ' ') && base.push_string(out, get_bin_op_name(Core_Bin_Op(d.b)))
	case .Invalid, .Const_Unit, .String_Concat, .String_Format, .Show_Value, .Eq_Value,
		.Compare_Value, .Record_New, .Record_Get, .Record_Update, .Record_Extend,
		.Record_Restrict, .Tuple_New, .Tuple_Get, .Variant_New, .Variant_Tag, .Variant_Field,
		.Variant_Field_Set,
		.Option_None, .Option_Some, .Option_Is_Some, .Option_Unwrap, .List_New, .List_Get,
		.List_Set, .List_Len, .List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_New,
		.Map_Get, .Map_Set, .Map_Op, .String_Op, .Bytes_Op, .Ref_New, .Ref_Get, .Ref_Set,
		.Range_New, .Seq, .If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str, .Loop_While,
		.Loop_For_Range, .Loop_For_Each, .Loop_Infinite, .Break_Loop, .Continue_Loop,
		.Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally, .Drop_Affine, .Defect_Trap,
		.Closure_New, .Call_Direct, .Call_Indirect, .Call_Extern, .Dict_Make, .Dict_Call,
		.Handler_New, .Handle_Scope, .Perform_Service, .Perform_Fail, .Perform_Control,
		.Error_Wrap, .Error_Unwrap, .Error_Match_Tag, .Async_Prim, .Print_Val, .Assert_Cond,
		.Assert_Eq:
		return true
	}
	unreachable()
}

@(private = "file")
print_node_payload_prims :: proc(
	mod: ^Core_Module,
	op: Core_Op,
	d: Core_Node_Data,
	out: ^base.Byte_Builder,
) -> bool {
	switch op {
	case .Record_Get:
		if check_extra_range(mod, d.a, 2) {
			return base.push_byte(out, ' ') &&
				print_str_id(mod, base.Str_Id(mod.extra[d.a + 1]), out) &&
				base.push_byte(out, '#') && base.push_u64(out, u64(d.b))
		}
	case .Tuple_Get, .Variant_New, .Variant_Field, .Variant_Field_Set:
		return base.push_string(out, " #") && base.push_u64(out, u64(d.b))
	case .List_Op:
		return base.push_byte(out, ' ') &&
			base.push_string(out, get_list_prim_name(List_Prim_Kind(d.b)))
	case .Vector_Op:
		return base.push_byte(out, ' ') &&
			base.push_string(out, get_vector_prim_name(Vector_Prim_Kind(d.b)))
	case .Map_Op:
		return base.push_byte(out, ' ') &&
			base.push_string(out, get_map_prim_name(Map_Prim_Kind(d.b)))
	case .String_Op:
		return base.push_byte(out, ' ') &&
			base.push_string(out, get_string_prim_name(String_Prim_Kind(d.b)))
	case .Bytes_Op:
		return base.push_byte(out, ' ') &&
			base.push_string(out, get_bytes_prim_name(Bytes_Prim_Kind(d.b)))
	case .Async_Prim:
		return base.push_byte(out, ' ') &&
			base.push_string(out, get_async_prim_name(Async_Prim_Kind(d.b)))
	case .Defect_Trap:
		return base.push_byte(out, ' ') &&
			base.push_string(out, get_defect_kind_name(Defect_Kind(d.a)))
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New,
		.Record_Update, .Record_Extend, .Record_Restrict, .Tuple_New, .Variant_Tag, .Option_None,
		.Option_Some, .Option_Is_Some, .Option_Unwrap, .List_New, .List_Get, .List_Set,
		.List_Len, .List_Concat, .List_Slice, .Map_New, .Map_Get, .Map_Set, .Ref_New, .Ref_Get,
		.Ref_Set, .Range_New, .Seq, .Let_Bind, .If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str,
		.Loop_While, .Loop_For_Range, .Loop_For_Each, .Loop_Infinite, .Break_Loop,
		.Continue_Loop, .Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally, .Drop_Affine,
		.Closure_New, .Call_Direct, .Call_Indirect, .Call_Extern, .Dict_Make, .Dict_Call,
		.Handler_New, .Handle_Scope, .Perform_Service, .Perform_Fail, .Perform_Control,
		.Resume_Cont, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag, .Print_Val, .Assert_Cond,
		.Assert_Eq:
		return true
	}
	return true
}

@(private = "file")
print_node_payload_ops :: proc(
	mod: ^Core_Module,
	op: Core_Op,
	d: Core_Node_Data,
	out: ^base.Byte_Builder,
) -> bool {
	if !print_node_payload_prims(mod, op, d, out) {
		return false
	}
	switch op {
	case .Labeled_Block, .Labeled_Break:
		return base.push_string(out, " lbl") && base.push_u64(out, u64(d.a))
	case .Loop_For_Range:
		if check_extra_range(mod, d.a, 4) {
			inc := " inc" if d.b != 0 else " exc"
			return base.push_string(out, " l") && base.push_u64(out, u64(mod.extra[d.a])) &&
				base.push_string(out, inc)
		}
	case .Loop_For_Each:
		if check_extra_range(mod, d.a, 3) {
			return base.push_string(out, " l") && base.push_u64(out, u64(mod.extra[d.a]))
		}
	case .Drop_Affine:
		if check_extra_range(mod, d.a, 2) {
			return base.push_string(out, " l") && base.push_u64(out, u64(mod.extra[d.a])) &&
				base.push_string(out, " guard=l") && base.push_u64(out, u64(mod.extra[d.a + 1])) &&
				base.push_string(out, " close=f") && base.push_u64(out, u64(d.b))
		}
	case .Closure_New, .Call_Direct:
		return base.push_string(out, " f") && base.push_u64(out, u64(d.b))
	case .Call_Extern:
		return base.push_string(out, " x") && base.push_u64(out, u64(d.b))
	case .Handler_New:
		return base.push_string(out, " h") && base.push_u64(out, u64(d.b))
	case .Handle_Scope:
		return base.push_byte(out, ' ') &&
			base.push_string(out, HANDLER_SHAPE_NAMES[Handler_Shape(d.b)])
	case .Perform_Service, .Perform_Control:
		if check_extra_range(mod, d.a, 2) {
			return base.push_string(out, " cap=l") && base.push_u64(out, u64(mod.extra[d.a])) &&
				base.push_string(out, " op=") && base.push_u64(out, u64(d.b))
		}
	case .Perform_Fail:
		return base.push_string(out, " err=") && print_type_ref(base.Type_Id(d.b), out)
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New,
		.Record_Get, .Record_Update, .Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get,
		.Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_None,
		.Option_Some, .Option_Is_Some,
		.Option_Unwrap, .List_New, .List_Get, .List_Set, .List_Len, .List_Concat, .List_Slice,
		.List_Op, .Vector_Op, .Map_New, .Map_Get, .Map_Set, .Map_Op, .String_Op, .Bytes_Op,
		.Ref_New, .Ref_Get, .Ref_Set, .Range_New, .Seq, .Let_Bind, .If_Branch, .Switch_Tag,
		.Switch_Int, .Switch_Str, .Loop_While, .Loop_Infinite, .Break_Loop, .Continue_Loop,
		.Return_Val, .Try_Finally, .Defect_Trap, .Call_Indirect, .Dict_Make, .Dict_Call,
		.Resume_Cont, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag, .Async_Prim, .Print_Val,
		.Assert_Cond, .Assert_Eq:
		return true
	}
	return true
}

@(private = "file")
print_node_header :: proc(mod: ^Core_Module, id: base.Core_Id, out: ^base.Byte_Builder) -> bool {
	idx := u32(id)
	op := mod.ops[idx]
	d := mod.data[idx]
	if !base.push_byte(out, '(') || !base.push_string(out, get_op_name(op)) ||
		!base.push_string(out, " #") || !base.push_u64(out, u64(idx)) {
		return false
	}
	if !print_node_payload_consts(mod, op, d, out) || !print_node_payload_ops(mod, op, d, out) {
		return false
	}
	if !base.push_string(out, " :") || !print_type_ref(mod.types[idx], out) {
		return false
	}
	if !print_core_flags(mod.flags[idx], out) || !print_effect_flags(mod.eff_flags[idx], out) {
		return false
	}
	if mod.abi_modes[idx] != .Pure {
		if !base.push_string(out, " abi=") ||
			!base.push_string(out, ABI_MODE_NAMES[mod.abi_modes[idx]]) {
			return false
		}
	}
	return true
}

@(private = "file")
print_child_label :: proc(
	mod: ^Core_Module,
	parent: base.Core_Id,
	child_idx: u32,
	out: ^base.Byte_Builder,
) -> bool {
	op := mod.ops[u32(parent)]
	d := mod.data[u32(parent)]
	switch op {
	case .If_Branch:
		if child_idx == 0 {
			return base.push_string(out, "cond: ")
		}
		if child_idx == 1 {
			return base.push_string(out, "then: ")
		}
		return base.push_string(out, "else: ")
	case .Try_Finally:
		return base.push_string(out, "body: " if child_idx == 0 else "cleanup: ")
	case .Loop_While:
		return base.push_string(out, "cond: " if child_idx == 0 else "body: ")
	case .Loop_For_Range:
		if child_idx == 0 {
			return base.push_string(out, "start: ")
		}
		if child_idx == 1 {
			return base.push_string(out, "end: ")
		}
		return base.push_string(out, "body: ")
	case .Loop_For_Each:
		return base.push_string(out, "coll: " if child_idx == 0 else "body: ")
	case .Switch_Tag, .Switch_Int, .Switch_Str:
		if child_idx == 0 {
			return base.push_string(out, "scrut: ")
		}
		if child_idx - 1 < d.b {
			return base.push_string(out, "arm[") &&
				base.push_u64(out, u64(child_idx - 1)) && base.push_string(out, "]: ")
		}
		return base.push_string(out, "default: ")
	case .Handle_Scope:
		if check_extra_range(mod, d.a, 2) {
			bc := mod.extra[d.a + 1]
			if child_idx < bc {
				return base.push_string(out, "bind[") &&
					base.push_u64(out, u64(child_idx)) && base.push_string(out, "]: ")
			}
			return base.push_string(out, "body: ")
		}
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New,
		.Record_Get, .Record_Update, .Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get,
		.Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_None, .Option_Some,
		.Option_Is_Some, .Option_Unwrap, .List_New, .List_Get, .List_Set, .List_Len,
		.List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_New, .Map_Get, .Map_Set,
		.Map_Op, .String_Op, .Bytes_Op, .Ref_New, .Ref_Get, .Ref_Set, .Range_New, .Seq,
		.Let_Bind, .Loop_Infinite, .Break_Loop, .Continue_Loop, .Return_Val, .Labeled_Block,
		.Labeled_Break, .Drop_Affine, .Defect_Trap, .Closure_New, .Call_Direct, .Call_Indirect,
		.Call_Extern, .Dict_Make, .Dict_Call, .Handler_New, .Perform_Service, .Perform_Fail,
		.Perform_Control, .Resume_Cont, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag,
		.Async_Prim, .Print_Val, .Assert_Cond, .Assert_Eq:
	}
	return true
}

@(private = "file")
print_expr_tree :: proc(
	mod: ^Core_Module,
	root: base.Core_Id,
	base_indent: u16,
	out: ^base.Byte_Builder,
) -> bool {
	if !is_valid_core_id(mod, root) {
		return base.push_string(out, "<invalid>")
	}
	stack: [MAX_IR_DEPTH]Print_Frame
	stack[0] = Print_Frame{node_id = root, child_idx = 0, indent = base_indent}
	stack_len: u32 = 1
	for stack_len > 0 {
		frame := &stack[stack_len - 1]
		cur := frame.node_id
		if frame.child_idx == 0 {
			if !print_node_header(mod, cur, out) {
				return false
			}
		}
		child, has_child := get_next_child_for_scan(mod, cur, frame.child_idx)
		if has_child {
			c_idx := frame.child_idx
			frame.child_idx += 1
			child_indent := frame.indent + 1
			if !base.push_byte(out, '\n') || !print_indent(out, child_indent) ||
				!print_child_label(mod, cur, c_idx, out) {
				return false
			}
			if !is_valid_core_id(mod, child) {
				if !base.push_string(out, "<invalid>") {
					return false
				}
				continue
			}
			if stack_len >= MAX_IR_DEPTH {
				return false
			}
			stack[stack_len] = Print_Frame{node_id = child, child_idx = 0, indent = child_indent}
			stack_len += 1
		} else {
			if !base.push_byte(out, ')') {
				return false
			}
			stack_len -= 1
		}
	}
	return true
}

@(private = "file")
print_local_decl :: proc(mod: ^Core_Module, loc_idx: u32, out: ^base.Byte_Builder) -> bool {
	if int(loc_idx) >= len(mod.locals) {
		return base.push_string(out, "l?")
	}
	loc := mod.locals[loc_idx]
	if !base.push_byte(out, 'l') || !base.push_u64(out, u64(loc_idx)) ||
		!base.push_byte(out, ' ') || !print_str_id(mod, loc.name, out) ||
		!base.push_byte(out, ':') || !print_type_ref(loc.type_id, out) {
		return false
	}
	if loc.ownership == .Sink && !base.push_string(out, " sink") {
		return false
	}
	if loc.escape == .First_Class && !base.push_string(out, " first_class") {
		return false
	}
	if loc.is_affine && !base.push_string(out, " affine") {
		return false
	}
	return true
}

@(private = "file")
print_func_header :: proc(mod: ^Core_Module, fn: Core_Func, out: ^base.Byte_Builder) -> bool {
	if !base.push_string(out, "fn f") || !base.push_u64(out, u64(fn.id)) ||
		!base.push_byte(out, ' ') || !print_str_id(mod, fn.name, out) ||
		!base.push_byte(out, '(') {
		return false
	}
	for i := u32(0); i < u32(fn.params_len); i += 1 {
		if i > 0 && !base.push_string(out, ", ") {
			return false
		}
		if !print_local_decl(mod, fn.params_start + i, out) {
			return false
		}
	}
	if !base.push_byte(out, ')') {
		return false
	}
	if fn.cap_params_len > 0 {
		if !base.push_string(out, " caps(") {
			return false
		}
		for i := u32(0); i < u32(fn.cap_params_len); i += 1 {
			if i > 0 && !base.push_string(out, ", ") {
				return false
			}
			if !print_local_decl(mod, fn.cap_params_start + i, out) {
				return false
			}
		}
		if !base.push_byte(out, ')') {
			return false
		}
	}
	return base.push_string(out, " -> ") &&
		print_type_ref(fn.ret_type, out) &&
		print_effect_flags(fn.effect_flags, out) &&
		base.push_string(out, " abi=") &&
		base.push_string(out, ABI_MODE_NAMES[fn.abi_mode]) &&
		print_core_flags(fn.flags, out)
}

@(private = "file")
print_func :: proc(mod: ^Core_Module, fn: Core_Func, out: ^base.Byte_Builder) -> bool {
	if !print_func_header(mod, fn, out) {
		return false
	}
	if .Is_Extern in fn.flags {
		return base.push_string(out, " = extern x") &&
			base.push_u64(out, u64(fn.extern_idx)) && base.push_byte(out, '\n')
	}
	if !base.push_string(out, " {\n") {
		return false
	}
	non_param_start := fn.params_start + u32(fn.params_len) + u32(fn.cap_params_len)
	locals_end := fn.locals_start + u32(fn.locals_len)
	for loc_idx := non_param_start; loc_idx < locals_end; loc_idx += 1 {
		if !print_indent(out, 1) || !base.push_string(out, "local ") ||
			!print_local_decl(mod, loc_idx, out) || !base.push_byte(out, '\n') {
			return false
		}
	}
	if fn.body != base.INVALID_CORE {
		if !print_indent(out, 1) || !print_expr_tree(mod, fn.body, 1, out) ||
			!base.push_byte(out, '\n') {
			return false
		}
	}
	return base.push_string(out, "}\n")
}

@(private = "file")
print_tests_and_exports :: proc(mod: ^Core_Module, out: ^base.Byte_Builder) -> bool {
	for td in mod.tests {
		if !base.push_string(out, "test ") || !print_str_id(mod, td.name, out) ||
			!base.push_string(out, " -> f") || !base.push_u64(out, u64(td.fn_id)) ||
			!base.push_byte(out, '\n') {
			return false
		}
	}
	for ex in mod.exports {
		if !base.push_string(out, "export ") {
			return false
		}
		switch ex.kind {
		case .Func:
			if !base.push_string(out, "fn ") || !print_str_id(mod, ex.name, out) ||
				!base.push_string(out, " -> f") || !base.push_u64(out, u64(ex.func_id)) {
				return false
			}
		case .Global:
			if !base.push_string(out, "global ") || !print_str_id(mod, ex.name, out) ||
				!base.push_string(out, " -> g") || !base.push_u64(out, u64(ex.global_id)) {
				return false
			}
		case .Type:
			if !base.push_string(out, "type ") || !print_str_id(mod, ex.name, out) ||
				!base.push_string(out, " -> ") || !print_type_ref(ex.type_id, out) {
				return false
			}
		}
		if !base.push_byte(out, '\n') {
			return false
		}
	}
	return true
}

print_core_module :: proc(mod: ^Core_Module, out: ^base.Byte_Builder) -> bool {
	assert(mod != nil)
	assert(out != nil)
	if !base.push_string(out, "module ") || !print_str_id(mod, mod.name, out) ||
		!base.push_string(out, " (id=") || !base.push_u64(out, u64(mod.module_id)) ||
		!base.push_string(out, ")\n") {
		return false
	}
	for i := 1; i < len(mod.types_table); i += 1 {
		if !print_type_desc(mod, u32(i), out) {
			return false
		}
	}
	if !print_effects_and_handlers(mod, out) || !print_externs(mod, out) {
		return false
	}
	for i := 1; i < len(mod.globals); i += 1 {
		glb := mod.globals[i]
		if !base.push_string(out, "global g") || !base.push_u64(out, u64(glb.id)) ||
			!base.push_byte(out, ' ') || !print_str_id(mod, glb.name, out) ||
			!base.push_string(out, ": ") || !print_type_ref(glb.type_id, out) ||
			!print_core_flags(glb.flags, out) || !base.push_string(out, " = ") ||
			!print_expr_tree(mod, glb.init, 1, out) || !base.push_byte(out, '\n') {
			return false
		}
	}
	for i := 1; i < len(mod.funcs); i += 1 {
		if !print_func(mod, mod.funcs[i], out) {
			return false
		}
	}
	return print_tests_and_exports(mod, out)
}
