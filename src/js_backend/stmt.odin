package js_backend

import "exp:base"
import "exp:core_ir"

@(private = "package")
next_temp :: proc(em: ^Js_Emitter) -> u32 {
	id := em.temp_seq
	em.temp_seq += 1
	return id
}

@(private = "file")
next_label :: proc(em: ^Js_Emitter) -> u32 {
	id := em.label_seq
	em.label_seq += 1
	return id
}

@(private = "package")
alloc_temp_slots :: proc(em: ^Js_Emitter, count: u32) -> (u32, bool) {
	if count == 0 {
		return em.temp_pool_len, true
	}
	end, ok := base.checked_add_u32(em.temp_pool_len, count)
	if !ok || int(end) > len(em.temp_pool) {
		em.err = .Max_Depth_Exceeded
		return 0, false
	}
	base_idx := em.temp_pool_len
	em.temp_pool_len = end
	return base_idx, true
}

@(private = "file")
stmt_push :: proc(
	em: ^Js_Emitter,
	top: ^u32,
	node_id: base.Core_Id,
	dest: Emit_Dest,
) -> bool {
	if top^ >= core_ir.MAX_IR_DEPTH {
		em.err = .Max_Depth_Exceeded
		return false
	}
	em.stmt_stack[top^] = Stmt_Frame{
		node_id = node_id,
		dest    = dest,
		step    = 0,
	}
	top^ += 1
	return true
}

@(private = "file")
emit_dest_prefix :: proc(em: ^Js_Emitter, dest: Emit_Dest) -> bool {
	if !js_indent(em) {
		return false
	}
	switch dest.kind {
	case .Discard:
		return true
	case .Return:
		if em.has_cur_fn && (em.cur_fn.abi_mode == .Cps || em.cur_fn.abi_mode == .Async_Cps) {
			return js_str(em, "return $d < 64 ? $k(")
		}
		return js_str(em, "return ")
	case .Assign_Local:
		return js_local_name(em, dest.local_id) && js_str(em, " = ")
	case .Assign_Temp:
		return js_temp_name(em, dest.temp_id) && js_str(em, " = ")
	}
	unreachable()
}

@(private = "file")
is_cur_fn_cps :: proc(em: ^Js_Emitter) -> bool {
	if !em.has_cur_fn {
		return false
	}
	return em.cur_fn.abi_mode == .Cps || em.cur_fn.abi_mode == .Async_Cps
}

@(private = "file")
emit_dest_value_temp :: proc(em: ^Js_Emitter, dest: Emit_Dest, temp_id: u32) -> bool {
	if dest.kind == .Discard {
		return true
	}
	if dest.kind == .Return && em.has_cur_fn &&
		(em.cur_fn.abi_mode == .Cps || em.cur_fn.abi_mode == .Async_Cps) {
		return js_indent(em) &&
			js_str(em, "return $d < 64 ? $k(") && js_temp_name(em, temp_id) &&
			js_str(em, ", $cf, $d + 1) : { $t: 1, cf: $cf, fn: () => $k(") &&
			js_temp_name(em, temp_id) && js_str(em, ", $cf, 0) };\n")
	}
	return emit_dest_prefix(em, dest) && js_temp_name(em, temp_id) && js_str(em, ";\n")
}

@(private = "file")
emit_dest_undef :: proc(em: ^Js_Emitter, dest: Emit_Dest) -> bool {
	if dest.kind == .Discard {
		return true
	}
	if dest.kind == .Return && em.has_cur_fn &&
		(em.cur_fn.abi_mode == .Cps || em.cur_fn.abi_mode == .Async_Cps) {
		return js_indent(em) &&
			js_str(em, "return $d < 64 ? $k(undefined, $cf, $d + 1) : ") &&
			js_str(em, "{ $t: 1, cf: $cf, fn: () => $k(undefined, $cf, 0) };\n")
	}
	if dest.kind == .Return {
		return js_indent(em) && js_str(em, "return;\n")
	}
	return emit_dest_prefix(em, dest) && js_str(em, "undefined;\n")
}

@(private = "file")
emit_fail_propagate :: proc(em: ^Js_Emitter, from_sync_to_async: bool) -> bool {
	if from_sync_to_async {
		if !js_str(em, "if (!$fiber.errK && $err.k) { $fiber.errK = $err.k; ") ||
			!js_str(em, "$fiber.errV = $err.v; $err.k = 0; $err.v = undefined; } ") {
			return false
		}
	}
	if em.fail_len > 0 {
		ft := em.fail_stack[em.fail_len - 1]
		if ft.is_local_catch {
			return js_temp_name(em, ft.failed_temp_id) && js_str(em, " = true; break $fh") &&
				js_u64(em, u64(ft.catch_label_id)) && js_byte(em, ';')
		}
	}
	if em.has_cur_fn && (em.cur_fn.abi_mode == .Cps || em.cur_fn.abi_mode == .Async_Cps) {
		return js_str(em, "return $failCps($cf);")
	}
	return js_str(em, "return $FAIL;")
}

@(private = "file")
emit_await_check :: proc(em: ^Js_Emitter, res_t: u32, check_cancel: bool, bridge: bool) -> bool {
	if !js_indent(em) || !js_str(em, "if (") || !js_temp_name(em, res_t) ||
		!js_str(em, " === $FAIL") {
		return false
	}
	if check_cancel && !js_str(em, " || $cF($fiber)") {
		return false
	}
	return js_str(em, ") { ") && emit_fail_propagate(em, bridge) && js_str(em, " }\n")
}

@(private = "package")
is_cur_fn_async :: proc(em: ^Js_Emitter) -> bool {
	if !em.has_cur_fn {
		return false
	}
	m := em.cur_fn.abi_mode
	return m == .Async || m == .Async_Fail || m == .Async_Cps
}

@(private = "file")
emit_simple_into_dest :: proc(em: ^Js_Emitter, id: base.Core_Id, dest: Emit_Dest) -> bool {
	if dest.kind == .Discard && em.mod.ops[u32(id)] == .Const_Unit {
		return true
	}
	if dest.kind == .Return && em.has_cur_fn &&
		(em.cur_fn.abi_mode == .Cps || em.cur_fn.abi_mode == .Async_Cps) {
		t := next_temp(em)
		return js_indent(em) && js_str(em, "const ") && js_temp_name(em, t) &&
			js_str(em, " = ") && emit_simple_expr(em, id) && js_str(em, ";\n") &&
			emit_dest_value_temp(em, dest, t)
	}
	if dest.kind == .Return && em.mod.ops[u32(id)] == .Const_Unit {
		return js_indent(em) && js_str(em, "return;\n")
	}
	return emit_dest_prefix(em, dest) && emit_simple_expr(em, id) && js_str(em, ";\n")
}

@(private = "file")
is_inlineable_raw_val_extern :: proc(em: ^Js_Emitter, id: base.Core_Id) -> bool {
	mod := em.mod
	d := mod.data[u32(id)]
	if d.b == 0 || int(d.b) >= len(mod.externs) || mod.extra[d.a] != 0 {
		return false
	}
	jm, is_js := mod.externs[d.b].target_meta.(core_ir.Js_Extern_Meta)
	return is_js && jm.binding_kind == .Val && jm.is_raw && !jm.is_async_bridge &&
		jm.throws_fail_ty == base.INVALID_TYPE
}

@(private = "file")
is_inlineable_atomic_leaf :: proc(em: ^Js_Emitter, id: base.Core_Id) -> bool {
	if id == base.INVALID_CORE || u32(id) >= ARG_IS_NODE {
		return false
	}
	mod := em.mod
	idx := u32(id)
	switch mod.ops[idx] {
	case .Local_Get:
		if em.cur_fn_self_tco || em.cur_fn_in_tco_step {
			return false
		}
		loc := mod.data[idx].a
		if int(loc) >= len(mod.locals) {
			return false
		}
		return !mod.locals[loc].is_mutated && !em.local_mutated[loc] &&
			!em.local_hoisted[loc] && em.local_inline_rhs[loc] == base.INVALID_CORE
	case .Const_Unit, .Const_Bool, .Const_Float, .Option_None, .Global_Ref, .Fn_Ref:
		return true
	case .Const_Int:
		v := mod.int_pool[mod.data[idx].a]
		return v >= core_ir.SAFE_INT53_MIN && v <= core_ir.SAFE_INT53_MAX
	case .Const_String:
		return mod.data[idx].b <= 128
	case .Closure_New:
		d := mod.data[idx]
		return int(d.a + 2) <= len(mod.extra) && mod.extra[d.a + 1] == 0
	case .Call_Extern:
		return is_inlineable_raw_val_extern(em, id)
	case .Invalid, .Const_Bytes, .Local_Set,
		.Unary_Op, .Binary_Op, .String_Concat, .String_Format, .Show_Value, .Eq_Value,
		.Compare_Value, .Record_New, .Record_Get, .Record_Update, .Record_Extend,
		.Record_Restrict, .Tuple_New, .Tuple_Get, .Variant_New, .Variant_Tag, .Variant_Field,
		.Variant_Field_Set,
		.Option_Some, .Option_Is_Some, .Option_Unwrap, .List_New, .List_Get,
		.List_Len, .List_Set, .List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_New,
		.Map_Get, .Map_Set, .Map_Op, .String_Op, .Bytes_Op, .Ref_New, .Ref_Get, .Ref_Set,
		.Range_New, .Seq, .Let_Bind, .If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str,
		.Loop_While, .Loop_For_Range, .Loop_For_Each, .Loop_Infinite, .Break_Loop,
		.Continue_Loop, .Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally,
		.Drop_Affine, .Defect_Trap, .Call_Direct, .Call_Indirect, .Dict_Make,
		.Dict_Call, .Handler_New, .Handle_Scope, .Perform_Service, .Perform_Fail,
		.Perform_Control, .Resume_Cont, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag,
		.Async_Prim, .Print_Val, .Assert_Cond, .Assert_Eq:
		return false
	}
	unreachable()
}

@(private = "file")
hoist_child_or_temp :: proc(
	em: ^Js_Emitter,
	top: ^u32,
	child: base.Core_Id,
) -> (u32, bool, bool) {
	if is_inlineable_atomic_leaf(em, child) {
		return u32(child) | ARG_IS_NODE, false, true
	}
	t := next_temp(em)
	if em.node_simple[u32(child)] {
		ok := js_indent(em) && js_str(em, "const ") && js_temp_name(em, t) &&
			js_str(em, " = ") && emit_simple_expr(em, child) && js_str(em, ";\n")
		return t, false, ok
	}
	if !js_indent(em) || !js_str(em, "let ") || !js_temp_name(em, t) || !js_str(em, ";\n") {
		return 0, false, false
	}
	if !stmt_push(em, top, child, Emit_Dest{kind = .Assign_Temp, temp_id = t}) {
		return 0, false, false
	}
	return t, true, true
}

@(private = "package")
emit_temp_list_args :: proc(em: ^Js_Emitter, temps: []u32) -> bool {
	for tid, i in temps {
		if i > 0 && !js_str(em, ", ") {
			return false
		}
		if !js_temp_name(em, tid) {
			return false
		}
	}
	return true
}

@(private = "file")
emit_unary_from_temp :: proc(em: ^Js_Emitter, d: core_ir.Core_Node_Data, tid: u32) -> bool {
	uop := core_ir.Core_Unary_Op(d.a)
	r := get_node_range(em, base.Core_Id(d.b))
	switch uop {
	case .Neg_Int:
		if core_ir.is_range_safe_int53(r) {
			return js_str(em, "((-") && js_temp_name(em, tid) && js_str(em, ") || 0)")
		}
		return js_str(em, "$neg64(") && js_temp_name(em, tid) && js_byte(em, ')')
	case .Neg_Float:
		return js_str(em, "(-") && js_temp_name(em, tid) && js_byte(em, ')')
	case .Not_Bool:
		return js_str(em, "(!") && js_temp_name(em, tid) && js_byte(em, ')')
	case .Bit_Not:
		if core_ir.is_range_int32(r) {
			return js_str(em, "(~") && js_temp_name(em, tid) && js_byte(em, ')')
		}
		return js_str(em, "$bnot64(") && js_temp_name(em, tid) && js_byte(em, ')')
	case .Int_To_Float:
		if core_ir.is_range_safe_int53(r) {
			return js_temp_name(em, tid)
		}
		return js_str(em, "Number(") && js_temp_name(em, tid) && js_byte(em, ')')
	}
	unreachable()
}

@(private = "package")
emit_op_from_temps_prim :: proc(
	em: ^Js_Emitter,
	id: base.Core_Id,
	ts: []u32,
) -> bool {
	mod := em.mod
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	switch op {
	case .Unary_Op:
		return emit_unary_from_temp(em, d, ts[0])
	case .Binary_Op:
		pre, sep, suf := bin_op_render_spec(em, id)
		return js_str(em, pre) && js_temp_name(em, ts[0]) && js_str(em, sep) &&
			js_temp_name(em, ts[1]) && js_str(em, suf)
	case .String_Concat:
		if len(ts) == 0 {
			return js_str(em, "\"\"")
		}
		if !js_byte(em, '(') {
			return false
		}
		for tid, i in ts {
			if i > 0 && !js_str(em, " + ") {
				return false
			}
			if !js_temp_name(em, tid) {
				return false
			}
		}
		return js_byte(em, ')')
	case .String_Format, .Show_Value:
		return emit_fmt_from_temp(em, id, ts[0])
	case .Eq_Value:
		if is_primitive_eq_type(mod, mod.types[d.a]) {
			return js_byte(em, '(') && js_temp_name(em, ts[0]) && js_str(em, " === ") &&
				js_temp_name(em, ts[1]) && js_byte(em, ')')
		}
		return js_str(em, "$eq(") && js_temp_name(em, ts[0]) && js_str(em, ", ") &&
			js_temp_name(em, ts[1]) && js_byte(em, ')')
	case .Compare_Value:
		rk := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[u32(id)]))].kind
		pre := "($cmp(" if rk == .Variant else "$cmp("
		suf := ") + 1)" if rk == .Variant else ")"
		return js_str(em, pre) && js_temp_name(em, ts[0]) && js_str(em, ", ") &&
			js_temp_name(em, ts[1]) && js_str(em, suf)
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Record_New, .Record_Get,
		.Record_Update, .Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get, .Variant_New,
		.Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_None, .Option_Some,
		.Option_Is_Some,
		.Option_Unwrap, .List_New, .List_Get, .List_Set, .List_Len, .List_Concat, .List_Slice,
		.List_Op, .Vector_Op, .Map_New, .Map_Get, .Map_Set, .Map_Op, .String_Op, .Bytes_Op,
		.Ref_New, .Ref_Get, .Ref_Set, .Range_New, .Seq, .Let_Bind, .If_Branch, .Switch_Tag,
		.Switch_Int, .Switch_Str, .Loop_While, .Loop_For_Range, .Loop_For_Each, .Loop_Infinite,
		.Break_Loop, .Continue_Loop, .Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally,
		.Drop_Affine, .Defect_Trap, .Closure_New, .Call_Direct, .Call_Indirect, .Call_Extern,
		.Dict_Make, .Dict_Call, .Handler_New, .Handle_Scope, .Perform_Service, .Perform_Fail,
		.Perform_Control, .Resume_Cont, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag,
		.Async_Prim, .Print_Val, .Assert_Cond, .Assert_Eq:
		unreachable()
	}
	unreachable()
}

@(private = "file")
emit_fmt_from_temp :: proc(em: ^Js_Emitter, id: base.Core_Id, tid: u32) -> bool {
	mod := em.mod
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	if fn_id, has_custom := find_custom_show_fn(mod, id); has_custom {
		return js_fn_name(em, fn_id) && js_byte(em, '(') && js_temp_name(em, tid) && js_byte(em, ')')
	}
	arg_k := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[d.a]))].kind
	is_opt, opt_d := get_option_show_mode(mod, mod.types[d.a])
	spec := get_str_from_mod(mod, base.Str_Id(d.b)) if op == .String_Format else ""
	if len(spec) > 0 {
		prec, is_fp := is_simple_float_prec_spec(spec)
		if arg_k == .Float && is_fp {
			return emit_float_prec_prefix(em, prec) && js_temp_name(em, tid) && js_byte(em, ')')
		}
		if !js_str(em, "$fmt(") || !js_temp_name(em, tid) || !js_str(em, ", ") ||
			!js_quoted_str(em, spec) {
			return false
		}
		if is_opt {
			return js_str(em, ", ") && js_u64(em, u64(opt_d + 1)) && js_byte(em, ')')
		}
		return js_byte(em, ')')
	}
	if is_opt {
		return js_str(em, "$sO(") && js_temp_name(em, tid) && js_str(em, ", ") &&
			js_u64(em, u64(opt_d)) && js_byte(em, ')')
	}
	if arg_k == .String {
		return js_temp_name(em, tid)
	}
	if arg_k == .Int || arg_k == .Bool {
		return js_str(em, "String(") && js_temp_name(em, tid) && js_byte(em, ')')
	}
	if arg_k == .Float {
		return js_str(em, "(($v) => Object.is($v, -0) ? \"-0\" : String($v))(") &&
			js_temp_name(em, tid) && js_byte(em, ')')
	}
	return js_str(em, "$show(") && js_temp_name(em, tid) && js_byte(em, ')')
}

@(private = "file")
emit_rec_new_from_temps :: proc(em: ^Js_Emitter, id: base.Core_Id, ts: []u32) -> bool {
	mod := em.mod
	d := mod.data[u32(id)]
	td := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[u32(id)]))]
	if !js_str(em, "{ ") {
		return false
	}
	for rank := u32(0); rank < d.b; rank += 1 {
		if rank > 0 && !js_str(em, ", ") {
			return false
		}
		f_idx := em_sorted_field_idx(em, td.fields_start, d.b, rank)
		if !js_field_key(em, mod.fields_table[td.fields_start + f_idx]) ||
			!js_str(em, ": ") || !js_temp_name(em, ts[f_idx]) {
			return false
		}
	}
	return js_str(em, " }")
}

@(private = "file")
emit_tuple_new_from_temps :: proc(em: ^Js_Emitter, ts: []u32) -> bool {
	if !js_str(em, "{ ") {
		return false
	}
	for tid, i in ts {
		if i > 0 && !js_str(em, ", ") {
			return false
		}
		if !js_byte(em, '_') || !js_u64(em, u64(i)) || !js_str(em, ": ") ||
			!js_temp_name(em, tid) {
			return false
		}
	}
	return js_str(em, " }")
}

@(private = "package")
emit_op_from_temps_agg :: proc(em: ^Js_Emitter, id: base.Core_Id, ts: []u32) -> bool {
	mod := em.mod
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	if op == .Record_New {
		return emit_rec_new_from_temps(em, id, ts)
	}
	if op == .Record_Get {
		rec_id := base.Core_Id(mod.extra[d.a])
		td := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[u32(rec_id)]))]
		if !js_temp_name(em, ts[0]) {
			return false
		}
		if d.b != core_ir.OPEN_FIELD_INDEX && td.kind == .Record && d.b < u32(td.fields_len) {
			return js_prop_access_field(em, mod.fields_table[td.fields_start + d.b])
		}
		return js_prop_access_field(
			em,
			core_ir.Core_Type_Field{name = base.Str_Id(mod.extra[d.a + 1])},
		)
	}
	if op == .Record_Extend {
		return js_str(em, "$rE(") && js_temp_name(em, ts[0]) && js_str(em, ", ") &&
			js_quoted_str(em, get_str_from_mod(mod, base.Str_Id(d.b))) && js_str(em, ", ") &&
			js_temp_name(em, ts[1]) && js_byte(em, ')')
	}
	if op == .Record_Restrict {
		return js_str(em, "$rR(") && js_temp_name(em, ts[0]) && js_str(em, ", ") &&
			js_quoted_str(em, get_str_from_mod(mod, base.Str_Id(d.b))) && js_byte(em, ')')
	}
	if op == .Tuple_New {
		return emit_tuple_new_from_temps(em, ts)
	}
	if op == .Tuple_Get {
		return js_temp_name(em, ts[0]) && js_str(em, "._") && js_u64(em, u64(d.b))
	}
	if op == .Variant_New {
		return emit_variant_new_from_temps(em, id, ts)
	}
	if op == .Variant_Tag {
		td := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[d.a]))]
		layout, _ := get_variant_layout(mod, td)
		if layout == .Struct_Plain {
			return js_byte(em, '0')
		}
		return js_temp_name(em, ts[0]) && (true if layout == .Enum_Int else js_str(em, ".$tag"))
	}
	var_id := base.Core_Id(mod.extra[d.a])
	return js_temp_name(em, ts[0]) && emit_variant_field_prop(em, var_id, mod.extra[d.a + 1], d.b)
}

@(private = "package")
emit_variant_field_prop :: proc(
	em: ^Js_Emitter,
	var_id: base.Core_Id,
	tag: u32,
	field_idx: u32,
) -> bool {
	mod := em.mod
	td := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[u32(var_id)]))]
	layout, _ := get_variant_layout(mod, td)
	if layout == .Named_Small || layout == .Struct_Plain {
		if ctor, ok := find_ctor_by_tag(mod, td, tag); ok {
			if ctor.has_named_fields && field_idx < u32(ctor.fields_len) {
				return js_prop_access_field(em, mod.fields_table[ctor.fields_start + field_idx])
			}
		}
	}
	return js_str(em, "._") && js_u64(em, u64(field_idx))
}

@(private = "file")
emit_variant_new_from_temps :: proc(em: ^Js_Emitter, id: base.Core_Id, ts: []u32) -> bool {
	mod := em.mod
	d := mod.data[u32(id)]
	td := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[u32(id)]))]
	layout, max_arity := get_variant_layout(mod, td)
	if layout == .Enum_Int {
		return js_u64(em, u64(d.b))
	}
	if len(ts) == 0 && layout == .Named_Small && d.b < 64 &&
		(em.hoisted_nullary_tags & (u64(1) << d.b)) != 0 {
		return js_str(em, "$T") && js_u64(em, u64(d.b))
	}
	if layout == .Struct_Plain {
		if !js_str(em, "{ ") {
			return false
		}
	} else if !js_str(em, "{ $tag: ") || !js_u64(em, u64(d.b)) {
		return false
	}
	for tid, i in ts {
		if (layout != .Struct_Plain || i > 0) && !js_str(em, ", ") {
			return false
		}
		named := false
		if layout == .Named_Small || layout == .Struct_Plain {
			if ctor, found := find_ctor_by_tag(mod, td, d.b); found {
				if ctor.has_named_fields && u32(i) < u32(ctor.fields_len) {
					named = true
					if !js_field_key(em, mod.fields_table[ctor.fields_start + u32(i)]) {
						return false
					}
				}
			}
		}
		if !named && (!js_byte(em, '_') || !js_u64(em, u64(i))) {
			return false
		}
		if !js_str(em, ": ") || !js_temp_name(em, tid) {
			return false
		}
	}
	if layout == .Positional_Wide && max_arity <= 4 {
		for pad := u32(len(ts)); pad < u32(max_arity); pad += 1 {
			if !js_str(em, ", _") || !js_u64(em, u64(pad)) || !js_str(em, ": undefined") {
				return false
			}
		}
	}
	return js_str(em, " }")
}

@(private = "file")
emit_map_new_from_temps :: proc(em: ^Js_Emitter, d: core_ir.Core_Node_Data, ts: []u32) -> bool {
	cmp_fn := base.Func_Id(em.mod.extra[d.a])
	if !js_str(em, "$mF(") {
		return false
	}
	if cmp_fn != base.INVALID_FUNC {
		if !js_fn_name(em, cmp_fn) {
			return false
		}
	} else if !js_str(em, "null") {
		return false
	}
	if !js_str(em, ", [") {
		return false
	}
	for i := 0; i + 1 < len(ts); i += 2 {
		if i > 0 && !js_str(em, ", ") {
			return false
		}
		if !js_byte(em, '[') || !js_temp_name(em, ts[i]) || !js_str(em, ", ") ||
			!js_temp_name(em, ts[i + 1]) || !js_byte(em, ']') {
			return false
		}
	}
	return js_str(em, "])")
}

@(private = "package")
emit_op_from_temps_coll :: proc(em: ^Js_Emitter, id: base.Core_Id, ts: []u32) -> bool {
	mod := em.mod
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	if op == .List_Op || op == .Vector_Op || op == .Map_Op || op == .String_Op || op == .Bytes_Op {
		return emit_prim_op_from_temps(em, id, ts)
	}
	if op == .Option_Some {
		td := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[u32(id)]))]
		if td.kind == .Option && option_needs_box(mod, td.elem_type) {
			return js_str(em, "$some(") && js_temp_name(em, ts[0]) && js_byte(em, ')')
		}
		return js_temp_name(em, ts[0])
	}
	if op == .Option_Is_Some {
		return js_byte(em, '(') && js_temp_name(em, ts[0]) && js_str(em, " !== undefined)")
	}
	if op == .Option_Unwrap {
		td := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[d.a]))]
		nested := td.kind == .Option && option_needs_box(mod, td.elem_type)
		elided := .Is_Elided_Check in mod.flags[u32(id)]
		if nested {
			return js_str(em, "$val(" if elided else "$uN(") &&
				js_temp_name(em, ts[0]) && js_byte(em, ')')
		}
		return js_temp_name(em, ts[0]) if elided else
			(js_str(em, "$uO(") && js_temp_name(em, ts[0]) && js_byte(em, ')'))
	}
	if op == .List_New {
		return js_byte(em, '[') && emit_temp_list_args(em, ts) && js_byte(em, ']')
	}
	if op == .List_Get {
		if is_opt_get_result(mod, id, base.Core_Id(d.a), false) {
			td := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[u32(id)]))]
			fn_nm := "$listGetOptN(" if (td.kind == .Option && option_needs_box(mod, td.elem_type)) else
				"$listGetOpt("
			return js_str(em, fn_nm) && emit_temp_list_args(em, ts) && js_byte(em, ')')
		}
		if .Is_Elided_Check in mod.flags[u32(id)] {
			return js_temp_name(em, ts[0]) && js_byte(em, '[') && js_temp_name(em, ts[1]) &&
				js_byte(em, ']')
		}
		return js_str(em, "$listGet(") && emit_temp_list_args(em, ts) && js_byte(em, ')')
	}
	if op == .List_Len {
		return js_temp_name(em, ts[0]) && js_str(em, ".length")
	}
	if op == .List_Concat {
		return js_temp_name(em, ts[0]) && js_str(em, ".concat(") && js_temp_name(em, ts[1]) &&
			js_byte(em, ')')
	}
	if op == .List_Slice {
		return js_str(em, "$listSlice(") && emit_temp_list_args(em, ts) && js_byte(em, ')')
	}
	return emit_map_ref_err_from_temps(em, id, op, d, ts)
}

@(private = "file")
emit_map_ref_err_from_temps :: proc(
	em: ^Js_Emitter,
	id: base.Core_Id,
	op: core_ir.Core_Op,
	d: core_ir.Core_Node_Data,
	ts: []u32,
) -> bool {
	if op == .Map_Get {
		fn_nm := "$mO(" if is_opt_get_result(em.mod, id, base.Core_Id(d.a), true) else "$mG("
		return js_str(em, fn_nm) && emit_temp_list_args(em, ts) && js_byte(em, ')')
	}
	if op == .Map_Set {
		return js_str(em, "$mS(") && emit_temp_list_args(em, ts) && js_byte(em, ')')
	}
	if op == .Map_New {
		return emit_map_new_from_temps(em, d, ts)
	}
	if op == .Ref_New {
		return js_str(em, "{ v: ") && js_temp_name(em, ts[0]) && js_str(em, " }")
	}
	if op == .Ref_Get {
		return js_temp_name(em, ts[0]) && js_str(em, ".v")
	}
	if op == .Range_New {
		inc := ", inc: true, start: " if d.b != 0 else ", inc: false, start: "
		return js_str(em, "{ end: ") && js_temp_name(em, ts[1]) && js_str(em, inc) &&
			js_temp_name(em, ts[0]) && js_str(em, " }")
	}
	if op == .Error_Wrap {
		return js_str(em, "{ $etag: ") && js_u64(em, u64(d.b)) && js_str(em, ", $ev: ") &&
			js_temp_name(em, ts[0]) && js_str(em, " }")
	}
	if op == .Error_Unwrap {
		return js_temp_name(em, ts[0]) && js_str(em, ".$ev")
	}
	return js_byte(em, '(') && js_temp_name(em, ts[0]) && js_str(em, ".$etag === ") &&
		js_u64(em, u64(d.b)) && js_byte(em, ')')
}

@(private = "file")
emit_prim_op_from_temps :: proc(em: ^Js_Emitter, id: base.Core_Id, ts: []u32) -> bool {
	mod := em.mod
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	switch op {
	case .List_Op:
		kind := core_ir.List_Prim_Kind(d.b)
		pre := get_list_prim_js_prefix(kind)
		if len(pre) > 0 {
			return js_str(em, pre) && emit_temp_list_args(em, ts) && js_byte(em, ')')
		}
		switch kind {
		case .Push:
			return js_str(em, "[...") && js_temp_name(em, ts[0]) && js_str(em, ", ") &&
				js_temp_name(em, ts[1]) && js_byte(em, ']')
		case .Pop:
			return js_byte(em, '(') && js_temp_name(em, ts[0]) &&
				js_str(em, ".length === 0 ? undefined : { _0: ") && js_temp_name(em, ts[0]) &&
				js_str(em, ".slice(0, -1), _1: ") && js_temp_name(em, ts[0]) && js_byte(em, '[') &&
				js_temp_name(em, ts[0]) && js_str(em, ".length - 1] })")
		case .Append:
			return js_temp_name(em, ts[0]) && js_str(em, ".concat(") && js_temp_name(em, ts[1]) &&
				js_byte(em, ')')
		case .Reverse:
			return js_temp_name(em, ts[0]) && js_str(em, ".slice().reverse()")
		case .Is_Empty:
			return js_byte(em, '(') && js_temp_name(em, ts[0]) && js_str(em, ".length === 0)")
		case .Contains, .Index_Of, .Map, .Filter, .Fold, .Each, .Any, .All, .Flat_Map, .Sort, .Zip:
			unreachable()
		}
	case .Vector_Op:
		return emit_vec_prim_from_temps(em, id, ts)
	case .Map_Op:
		return emit_map_prim_from_temps(em, core_ir.Map_Prim_Kind(d.b), ts)
	case .String_Op:
		return emit_str_prim_from_temps(em, core_ir.String_Prim_Kind(d.b), ts)
	case .Bytes_Op:
		return emit_bytes_prim_from_temps(em, id, ts)
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New,
		.Record_Get, .Record_Update, .Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get,
		.Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_None,
		.Option_Some,
		.Option_Is_Some, .Option_Unwrap, .List_New, .List_Get, .List_Set, .List_Len,
		.List_Concat, .List_Slice, .Map_New, .Map_Get, .Map_Set, .Ref_New, .Ref_Get, .Ref_Set,
		.Range_New, .Seq, .Let_Bind, .If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str,
		.Loop_While, .Loop_For_Range, .Loop_For_Each, .Loop_Infinite, .Break_Loop,
		.Continue_Loop, .Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally,
		.Drop_Affine, .Defect_Trap, .Closure_New, .Call_Direct, .Call_Indirect, .Call_Extern,
		.Dict_Make, .Dict_Call, .Handler_New, .Handle_Scope, .Perform_Service, .Perform_Fail,
		.Perform_Control, .Resume_Cont, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag,
		.Async_Prim, .Print_Val, .Assert_Cond, .Assert_Eq:
		unreachable()
	}
	unreachable()
}

@(private = "file")
emit_vec_prim_from_temps :: proc(em: ^Js_Emitter, id: base.Core_Id, ts: []u32) -> bool {
	kind := core_ir.Vector_Prim_Kind(em.mod.data[u32(id)].b)
	switch kind {
	case .New:
		return js_str(em, "$vN()")
	case .Get:
		coll := base.Core_Id(em.mod.extra[em.mod.data[u32(id)].a + 1])
		fn_nm := "$vO(" if is_opt_get_result(em.mod, id, coll, false) else "$vG("
		return js_str(em, fn_nm) && emit_temp_list_args(em, ts) && js_byte(em, ')')
	case .Set:
		return js_str(em, "$vT(") && emit_temp_list_args(em, ts) && js_byte(em, ')')
	case .Push:
		return js_str(em, "$vP(") && emit_temp_list_args(em, ts) && js_byte(em, ')')
	case .Pop:
		return js_str(em, "$vX(") && emit_temp_list_args(em, ts) && js_byte(em, ')')
	case .Len:
		return js_temp_name(em, ts[0]) && js_str(em, ".len")
	case .Is_Empty:
		return js_byte(em, '(') && js_temp_name(em, ts[0]) && js_str(em, ".len === 0)")
	case .Slice:
		return js_str(em, "$vC(") && emit_temp_list_args(em, ts) && js_byte(em, ')')
	case .To_List:
		return js_str(em, "$vL(") && emit_temp_list_args(em, ts) && js_byte(em, ')')
	case .From_List:
		return js_str(em, "$vF(") && emit_temp_list_args(em, ts) && js_byte(em, ')')
	}
	unreachable()
}

@(private = "file")
emit_map_prim_from_temps :: proc(em: ^Js_Emitter, kind: core_ir.Map_Prim_Kind, ts: []u32) -> bool {
	switch kind {
	case .Len:
		return js_temp_name(em, ts[0]) && js_str(em, ".n")
	case .Is_Empty:
		return js_byte(em, '(') && js_temp_name(em, ts[0]) && js_str(em, ".n === 0)")
	case .Contains:
		return js_str(em, "$mH(") && emit_temp_list_args(em, ts) && js_byte(em, ')')
	case .Delete:
		return js_str(em, "$mD(") && emit_temp_list_args(em, ts) && js_byte(em, ')')
	case .Keys:
		return js_str(em, "$mK(") && emit_temp_list_args(em, ts) && js_byte(em, ')')
	case .Values:
		return js_str(em, "$mV(") && emit_temp_list_args(em, ts) && js_byte(em, ')')
	case .Entries:
		return js_str(em, "$mE(") && emit_temp_list_args(em, ts) && js_byte(em, ')')
	case .Merge:
		return js_str(em, "$mM(") && emit_temp_list_args(em, ts) && js_byte(em, ')')
	case .From_List:
		return js_str(em, "$mF(null, ") && emit_temp_list_args(em, ts) && js_byte(em, ')')
	}
	unreachable()
}

@(private = "file")
emit_str_prim_from_temps :: proc(
	em: ^Js_Emitter,
	kind: core_ir.String_Prim_Kind,
	ts: []u32,
) -> bool {
	switch kind {
	case .Len_Bytes:
		return js_str(em, "$strLenBytes(") && emit_temp_list_args(em, ts) && js_byte(em, ')')
	case .Len_Chars:
		return js_str(em, "$strLenChars(") && emit_temp_list_args(em, ts) && js_byte(em, ')')
	case .Is_Empty:
		return js_byte(em, '(') && js_temp_name(em, ts[0]) && js_str(em, ".length === 0)")
	case .Contains:
		return js_temp_name(em, ts[0]) && js_str(em, ".includes(") && emit_temp_list_args(em, ts[1:]) &&
			js_byte(em, ')')
	case .Starts_With:
		return js_temp_name(em, ts[0]) && js_str(em, ".startsWith(") && emit_temp_list_args(em, ts[1:]) &&
			js_byte(em, ')')
	case .Ends_With:
		return js_temp_name(em, ts[0]) && js_str(em, ".endsWith(") && emit_temp_list_args(em, ts[1:]) &&
			js_byte(em, ')')
	case .Index_Of:
		return js_str(em, "$strIndexOf(") && emit_temp_list_args(em, ts) && js_byte(em, ')')
	case .Slice:
		return js_str(em, "$strSlice(") && emit_temp_list_args(em, ts) && js_byte(em, ')')
	case .Trim:
		return js_temp_name(em, ts[0]) && js_str(em, ".trim()")
	case .To_Upper:
		return js_temp_name(em, ts[0]) && js_str(em, ".toUpperCase()")
	case .To_Lower:
		return js_temp_name(em, ts[0]) && js_str(em, ".toLowerCase()")
	case .Split:
		return js_temp_name(em, ts[0]) && js_str(em, ".split(") && emit_temp_list_args(em, ts[1:]) &&
			js_byte(em, ')')
	case .Join:
		return js_temp_name(em, ts[0]) && js_str(em, ".join(") && emit_temp_list_args(em, ts[1:]) &&
			js_byte(em, ')')
	case .Replace:
		return js_str(em, "$strRep(") && emit_temp_list_args(em, ts) && js_byte(em, ')')
	case .To_Int:
		return js_str(em, "$strToInt(") && emit_temp_list_args(em, ts) && js_byte(em, ')')
	case .To_Float:
		return js_str(em, "$strToFloat(") && emit_temp_list_args(em, ts) && js_byte(em, ')')
	case .From_Bytes:
		return js_str(em, "$strFromBytes(") && emit_temp_list_args(em, ts) && js_byte(em, ')')
	case .To_Bytes:
		return js_str(em, "(new TextEncoder()).encode(") && emit_temp_list_args(em, ts) &&
			js_byte(em, ')')
	}
	unreachable()
}

@(private = "file")
emit_bytes_prim_from_temps :: proc(em: ^Js_Emitter, id: base.Core_Id, ts: []u32) -> bool {
	kind := core_ir.Bytes_Prim_Kind(em.mod.data[u32(id)].b)
	switch kind {
	case .New:
		return js_str(em, "$bytesNew(") && emit_temp_list_args(em, ts) && js_byte(em, ')')
	case .Len:
		return js_temp_name(em, ts[0]) && js_str(em, ".length")
	case .Get:
		coll := base.Core_Id(em.mod.extra[em.mod.data[u32(id)].a + 1])
		fn_nm := "$bytesGetOpt(" if is_opt_get_result(em.mod, id, coll, false) else "$bytesGet("
		return js_str(em, fn_nm) && emit_temp_list_args(em, ts) && js_byte(em, ')')
	case .Set:
		return js_str(em, "$bytesSet(") && emit_temp_list_args(em, ts) && js_byte(em, ')')
	case .Slice:
		return js_str(em, "$bytesSlice(") && emit_temp_list_args(em, ts) && js_byte(em, ')')
	case .Concat:
		return js_str(em, "$bytesConcat(") && emit_temp_list_args(em, ts) && js_byte(em, ')')
	case .To_String:
		return js_str(em, "$strFromBytes(") && emit_temp_list_args(em, ts) && js_byte(em, ')')
	}
	unreachable()
}

@(private = "file")
stmt_step_hoisted_expr :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	mod := em.mod
	id := frame.node_id
	if frame.step == 0 {
		cnt: u32 = 0
		for {
			_, has := get_node_child_at(mod, id, cnt)
			if !has {
				break
			}
			cnt += 1
		}
		tb, ok := alloc_temp_slots(em, cnt)
		if !ok {
			return false
		}
		frame.temp_base = tb
		frame.temp_count = cnt
	}
	if frame.step < frame.temp_count {
		c_idx := frame.step
		frame.step += 1
		child, _ := get_node_child_at(mod, id, c_idx)
		t, _, ok := hoist_child_or_temp(em, top, child)
		if !ok {
			return false
		}
		em.temp_pool[frame.temp_base + c_idx] = t
		return true
	}
	ts := em.temp_pool[frame.temp_base : frame.temp_base + frame.temp_count]
	res_t := next_temp(em)
	if !js_indent(em) || !js_str(em, "const ") || !js_temp_name(em, res_t) || !js_str(em, " = ") {
		return false
	}
	op := mod.ops[u32(id)]
	ok: bool
	switch op {
	case .Unary_Op, .Binary_Op, .String_Concat, .String_Format, .Show_Value, .Eq_Value,
		.Compare_Value:
		ok = emit_op_from_temps_prim(em, id, ts)
	case .Record_New, .Record_Get, .Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get,
		.Variant_New, .Variant_Tag, .Variant_Field:
		ok = emit_op_from_temps_agg(em, id, ts)
	case .Option_Some, .Option_Is_Some, .Option_Unwrap, .List_New, .List_Get, .List_Len,
		.List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_New, .Map_Get, .Map_Set,
		.Map_Op, .String_Op, .Bytes_Op, .Ref_New, .Ref_Get, .Range_New, .Error_Wrap,
		.Error_Unwrap, .Error_Match_Tag:
		ok = emit_op_from_temps_coll(em, id, ts)
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Record_Update,
		.Option_None, .List_Set, .Ref_Set, .Variant_Field_Set, .Seq, .Let_Bind, .If_Branch,
		.Switch_Tag,
		.Switch_Int, .Switch_Str, .Loop_While, .Loop_For_Range, .Loop_For_Each, .Loop_Infinite,
		.Break_Loop, .Continue_Loop, .Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally,
		.Drop_Affine, .Defect_Trap, .Closure_New, .Call_Direct, .Call_Indirect, .Call_Extern,
		.Dict_Make, .Dict_Call, .Handler_New, .Handle_Scope, .Perform_Service, .Perform_Fail,
		.Perform_Control, .Resume_Cont, .Async_Prim, .Print_Val, .Assert_Cond, .Assert_Eq:
		unreachable()
	}
	if !ok || !js_str(em, ";\n") {
		return false
	}
	em.temp_pool_len = frame.temp_base
	dest := frame.dest
	top^ -= 1
	return emit_dest_value_temp(em, dest, res_t)
}

@(private = "file")
stmt_step_seq :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	mod := em.mod
	d := mod.data[u32(frame.node_id)]
	if d.b == 0 {
		dest := frame.dest
		top^ -= 1
		return emit_dest_undef(em, dest)
	}
	if frame.step < d.b {
		i := frame.step
		frame.step += 1
		child := base.Core_Id(mod.extra[d.a + i])
		sub_dest := frame.dest if i + 1 == d.b else Emit_Dest{kind = .Discard}
		if i + 1 == d.b {
			top^ -= 1
		}
		return stmt_push(em, top, child, sub_dest)
	}
	top^ -= 1
	return true
}

@(private = "file")
is_uip_self_list_push :: proc(
	mod: ^core_ir.Core_Module,
	loc: core_ir.Local_Id,
	rhs: base.Core_Id,
) -> bool {
	if rhs == base.INVALID_CORE || mod.ops[u32(rhs)] != .List_Op {
		return false
	}
	d := mod.data[u32(rhs)]
	if core_ir.List_Prim_Kind(d.b) != .Push || !(.Unique_In_Place in mod.flags[u32(rhs)]) {
		return false
	}
	if int(d.a + 3) > len(mod.extra) || mod.extra[d.a] != 2 {
		return false
	}
	a0 := base.Core_Id(mod.extra[d.a + 1])
	return a0 != base.INVALID_CORE && mod.ops[u32(a0)] == .Local_Get &&
		core_ir.Local_Id(mod.data[u32(a0)].a) == loc
}

@(private = "file")
stmt_step_uip_list_push :: proc(
	em: ^Js_Emitter,
	frame: ^Stmt_Frame,
	top: ^u32,
	loc: core_ir.Local_Id,
	rhs: base.Core_Id,
) -> bool {
	elem := base.Core_Id(em.mod.extra[em.mod.data[u32(rhs)].a + 2])
	if frame.step == 0 && em.node_simple[u32(elem)] {
		dest := frame.dest
		top^ -= 1
		return js_indent(em) && js_local_name(em, loc) && js_str(em, ".push(") &&
			emit_simple_expr(em, elem) && js_str(em, ");\n") && emit_dest_undef(em, dest)
	}
	if frame.step == 0 {
		t, pushed, ok := hoist_child_or_temp(em, top, elem)
		if !ok {
			return false
		}
		frame.aux_a = t
		frame.step = 1
		if pushed {
			return true
		}
	}
	dest := frame.dest
	top^ -= 1
	return js_indent(em) && js_local_name(em, loc) && js_str(em, ".push(") &&
		js_temp_name(em, frame.aux_a) && js_str(em, ");\n") && emit_dest_undef(em, dest)
}

@(private = "file")
stmt_step_bind_set :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	mod := em.mod
	op := mod.ops[u32(frame.node_id)]
	d := mod.data[u32(frame.node_id)]
	loc := core_ir.Local_Id(d.a)
	rhs := base.Core_Id(d.b)
	if op == .Local_Set && is_uip_self_list_push(mod, loc, rhs) {
		return stmt_step_uip_list_push(em, frame, top, loc, rhs)
	}
	if frame.step == 0 {
		if op == .Let_Bind && int(d.a) < len(em.local_inline_rhs) &&
			em.local_inline_rhs[d.a] != base.INVALID_CORE {
			dest := frame.dest
			top^ -= 1
			return emit_dest_undef(em, dest)
		}
		frame.step = 1
		if op == .Let_Bind && !em.local_hoisted[u32(loc)] && !em.local_declared[u32(loc)] {
			em.local_declared[u32(loc)] = true
			if em.node_simple[u32(rhs)] {
				dest := frame.dest
				top^ -= 1
				return js_indent(em) && js_str(em, "let ") && js_local_name(em, loc) &&
					js_str(em, " = ") && emit_simple_expr(em, rhs) && js_str(em, ";\n") &&
					emit_dest_undef(em, dest)
			}
			if !js_indent(em) || !js_str(em, "let ") || !js_local_name(em, loc) ||
				!js_str(em, ";\n") {
				return false
			}
		}
		if em.node_simple[u32(rhs)] {
			dest := frame.dest
			top^ -= 1
			return js_indent(em) && js_local_name(em, loc) && js_str(em, " = ") &&
				emit_simple_expr(em, rhs) && js_str(em, ";\n") && emit_dest_undef(em, dest)
		}
		return stmt_push(em, top, rhs, Emit_Dest{kind = .Assign_Local, local_id = loc})
	}
	dest := frame.dest
	top^ -= 1
	return emit_dest_undef(em, dest)
}

@(private = "file")
stmt_step_seq_bind_set :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	if em.mod.ops[u32(frame.node_id)] == .Seq {
		return stmt_step_seq(em, frame, top)
	}
	return stmt_step_bind_set(em, frame, top)
}

@(private = "file")
stmt_step_if_branch :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	mod := em.mod
	d := mod.data[u32(frame.node_id)]
	cond_id := base.Core_Id(mod.extra[d.a])
	then_id := base.Core_Id(mod.extra[d.a + 1])
	else_id := base.Core_Id(mod.extra[d.a + 2])
	if frame.step == 0 {
		if em.node_simple[u32(cond_id)] {
			frame.step = 2
			if !js_indent(em) || !js_str(em, "if (") || !emit_simple_expr(em, cond_id) ||
				!js_str(em, ") {\n") {
				return false
			}
			em.indent += 1
			return stmt_push(em, top, then_id, frame.dest)
		}
		t := next_temp(em)
		frame.aux_a = t
		frame.step = 1
		if !js_indent(em) || !js_str(em, "let ") || !js_temp_name(em, t) || !js_str(em, ";\n") {
			return false
		}
		return stmt_push(em, top, cond_id, Emit_Dest{kind = .Assign_Temp, temp_id = t})
	}
	if frame.step == 1 {
		frame.step = 2
		if !js_indent(em) || !js_str(em, "if (") || !js_temp_name(em, frame.aux_a) ||
			!js_str(em, ") {\n") {
			return false
		}
		em.indent += 1
		return stmt_push(em, top, then_id, frame.dest)
	}
	if frame.step == 2 {
		em.indent -= 1
		if else_id != base.INVALID_CORE {
			frame.step = 3
			if !js_indent(em) || !js_str(em, "} else {\n") {
				return false
			}
			em.indent += 1
			return stmt_push(em, top, else_id, frame.dest)
		}
		if frame.dest.kind != .Discard {
			if !js_indent(em) || !js_str(em, "} else {\n") {
				return false
			}
			em.indent += 1
			ok := emit_dest_undef(em, frame.dest)
			em.indent -= 1
			top^ -= 1
			return ok && js_indent(em) && js_str(em, "}\n")
		}
		top^ -= 1
		return js_indent(em) && js_str(em, "}\n")
	}
	em.indent -= 1
	top^ -= 1
	return js_indent(em) && js_str(em, "}\n")
}

@(private = "file")
emit_switch_scrutinee :: proc(
	em: ^Js_Emitter,
	op: core_ir.Core_Op,
	scrut_id: base.Core_Id,
	has_temp: bool,
	temp_id: u32,
) -> bool {
	need_tag := false
	is_plain_struct := false
	if op == .Switch_Tag {
		td := em.mod.types_table[u32(unwrap_distinct_type(em.mod, em.mod.types[u32(scrut_id)]))]
		if td.kind == .Variant || td.kind == .Error_Union {
			layout, _ := get_variant_layout(em.mod, td)
			is_plain_struct = layout == .Struct_Plain
			need_tag = layout != .Enum_Int && !is_plain_struct
		}
	}
	if !js_indent(em) || !js_str(em, "switch (") {
		return false
	}
	if is_plain_struct {
		return js_str(em, "0) {\n")
	}
	if has_temp {
		if !js_temp_name(em, temp_id) {
			return false
		}
	} else {
		wrap_p := need_tag && em.mod.ops[u32(scrut_id)] != .Local_Get
		if wrap_p && !js_byte(em, '(') {
			return false
		}
		if !emit_simple_expr(em, scrut_id) {
			return false
		}
		if wrap_p && !js_byte(em, ')') {
			return false
		}
	}
	if need_tag && !js_str(em, ".$tag") {
		return false
	}
	return js_str(em, ") {\n")
}

@(private = "file")
emit_switch_case_label :: proc(em: ^Js_Emitter, op: core_ir.Core_Op, pos: u32) -> bool {
	mod := em.mod
	if !js_indent(em) || !js_str(em, "case ") {
		return false
	}
	switch op {
	case .Switch_Tag:
		if !js_u64(em, u64(mod.extra[pos])) {
			return false
		}
	case .Switch_Int:
		if !js_int_norm_const(em, mod.int_pool[mod.extra[pos]]) {
			return false
		}
	case .Switch_Str:
		raw := core_ir.get_str_bytes(mod, mod.extra[pos], mod.extra[pos + 1])
		if !js_quoted_str(em, string(raw)) {
			return false
		}
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New,
		.Record_Get, .Record_Update, .Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get,
		.Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_None,
		.Option_Some, .Option_Is_Some,
		.Option_Unwrap, .List_New, .List_Get, .List_Set, .List_Len, .List_Concat, .List_Slice,
		.List_Op, .Vector_Op, .Map_New, .Map_Get, .Map_Set, .Map_Op, .String_Op, .Bytes_Op,
		.Ref_New, .Ref_Get, .Ref_Set, .Range_New, .Seq, .Let_Bind, .If_Branch, .Loop_While,
		.Loop_For_Range, .Loop_For_Each, .Loop_Infinite, .Break_Loop, .Continue_Loop, .Return_Val,
		.Labeled_Block, .Labeled_Break, .Try_Finally, .Drop_Affine, .Defect_Trap, .Closure_New,
		.Call_Direct, .Call_Indirect, .Call_Extern, .Dict_Make, .Dict_Call, .Handler_New,
		.Handle_Scope, .Perform_Service, .Perform_Fail, .Perform_Control, .Resume_Cont,
		.Error_Wrap, .Error_Unwrap, .Error_Match_Tag, .Async_Prim, .Print_Val, .Assert_Cond,
		.Assert_Eq:
		unreachable()
	}
	return js_str(em, ": {\n")
}

@(private = "file")
stmt_step_switch :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	mod := em.mod
	id := frame.node_id
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	stride: u32 = 3 if op == .Switch_Str else 2
	scrut_id := base.Core_Id(mod.extra[d.a])
	def_id := base.Core_Id(mod.extra[d.a + 1])
	if frame.step == 0 {
		if em.node_simple[u32(scrut_id)] {
			frame.step = 2
			if !emit_switch_scrutinee(em, op, scrut_id, false, 0) {
				return false
			}
			em.indent += 1
		} else {
			t := next_temp(em)
			frame.aux_a = t
			frame.step = 1
			if !js_indent(em) || !js_str(em, "let ") || !js_temp_name(em, t) || !js_str(em, ";\n") {
				return false
			}
			return stmt_push(em, top, scrut_id, Emit_Dest{kind = .Assign_Temp, temp_id = t})
		}
	} else if frame.step == 1 {
		frame.step = 2
		if !emit_switch_scrutinee(em, op, scrut_id, true, frame.aux_a) {
			return false
		}
		em.indent += 1
	} else {
		if frame.dest.kind != .Return && (!js_indent(em) || !js_str(em, "break;\n")) {
			return false
		}
		em.indent -= 1
		if !js_indent(em) || !js_str(em, "}\n") {
			return false
		}
	}
	arm_idx := frame.step - 2
	if arm_idx < d.b {
		pos := d.a + 2 + arm_idx * stride
		frame.step += 1
		if !emit_switch_case_label(em, op, pos) {
			return false
		}
		em.indent += 1
		return stmt_push(em, top, base.Core_Id(mod.extra[pos + stride - 1]), frame.dest)
	}
	if arm_idx == d.b && def_id != base.INVALID_CORE {
		frame.step += 1
		if !js_indent(em) || !js_str(em, "default: {\n") {
			return false
		}
		em.indent += 1
		return stmt_push(em, top, def_id, frame.dest)
	}
	em.indent -= 1
	top^ -= 1
	return js_indent(em) && js_str(em, "}\n")
}

@(private = "file")
stmt_step_loop_while :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	d := em.mod.data[u32(frame.node_id)]
	cond_id := base.Core_Id(d.a)
	body_id := base.Core_Id(d.b)
	if frame.step == 0 {
		if em.node_simple[u32(cond_id)] {
			frame.step = 2
			if !js_indent(em) || !js_str(em, "while (") || !emit_simple_expr(em, cond_id) ||
				!js_str(em, ") {\n") {
				return false
			}
			em.indent += 1
			return stmt_push(em, top, body_id, Emit_Dest{kind = .Discard})
		}
		t := next_temp(em)
		frame.aux_a = t
		frame.step = 1
		if !js_indent(em) || !js_str(em, "while (true) {\n") {
			return false
		}
		em.indent += 1
		if !js_indent(em) || !js_str(em, "let ") || !js_temp_name(em, t) || !js_str(em, ";\n") {
			return false
		}
		return stmt_push(em, top, cond_id, Emit_Dest{kind = .Assign_Temp, temp_id = t})
	}
	if frame.step == 1 {
		frame.step = 2
		if !js_indent(em) || !js_str(em, "if (!") || !js_temp_name(em, frame.aux_a) ||
			!js_str(em, ") break;\n") {
			return false
		}
		return stmt_push(em, top, body_id, Emit_Dest{kind = .Discard})
	}
	em.indent -= 1
	dest := frame.dest
	top^ -= 1
	return js_indent(em) && js_str(em, "}\n") && emit_dest_undef(em, dest)
}

@(private = "file")
is_inline_loop_bound :: proc(
	em: ^Js_Emitter,
	id: base.Core_Id,
	iter_loc: core_ir.Local_Id,
) -> bool {
	op := em.mod.ops[u32(id)]
	if op == .Const_Int {
		return true
	}
	if op == .Local_Get {
		loc := core_ir.Local_Id(em.mod.data[u32(id)].a)
		return loc != iter_loc && !em.mod.locals[u32(loc)].is_mutated
	}
	return false
}

@(private = "file")
emit_loop_bound_or_temp :: proc(
	em: ^Js_Emitter,
	id: base.Core_Id,
	iter_loc: core_ir.Local_Id,
	temp_id: u32,
) -> bool {
	if is_inline_loop_bound(em, id, iter_loc) {
		return emit_simple_expr(em, id)
	}
	return js_temp_name(em, temp_id)
}

@(private = "file")
stmt_step_loop_for_range :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	mod := em.mod
	d := mod.data[u32(frame.node_id)]
	iter_loc := core_ir.Local_Id(mod.extra[d.a])
	s_id := base.Core_Id(mod.extra[d.a + 1])
	e_id := base.Core_Id(mod.extra[d.a + 2])
	body_id := base.Core_Id(mod.extra[d.a + 3])
	if frame.step == 0 {
		if !is_inline_loop_bound(em, s_id, iter_loc) {
			t_s, pushed, ok := hoist_child_or_temp(em, top, s_id)
			if !ok {
				return false
			}
			frame.aux_a = t_s
			frame.step = 1
			if pushed {
				return true
			}
		} else {
			frame.step = 1
		}
	}
	if frame.step == 1 {
		if !is_inline_loop_bound(em, e_id, iter_loc) {
			t_e, pushed, ok := hoist_child_or_temp(em, top, e_id)
			if !ok {
				return false
			}
			frame.aux_b = t_e
			frame.step = 2
			if pushed {
				return true
			}
		} else {
			frame.step = 2
		}
	}
	if frame.step == 2 {
		frame.step = 3
		rs := get_node_range(em, s_id)
		re := get_node_range(em, e_id)
		safe := core_ir.is_range_safe_int53(rs) && core_ir.is_range_safe_int53(re) &&
			(d.b == 0 || re.max_i64 < core_ir.SAFE_INT53_MAX)
		cmp := " <= " if d.b != 0 else " < "
		if !js_indent(em) || !js_str(em, "for (") || !js_local_name(em, iter_loc) ||
			!js_str(em, " = ") || !emit_loop_bound_or_temp(em, s_id, iter_loc, frame.aux_a) ||
			!js_str(em, "; ") || !js_local_name(em, iter_loc) || !js_str(em, cmp) ||
			!emit_loop_bound_or_temp(em, e_id, iter_loc, frame.aux_b) || !js_str(em, "; ") {
			return false
		}
		if safe {
			if !js_local_name(em, iter_loc) || !js_str(em, "++) {\n") {
				return false
			}
		} else if !js_local_name(em, iter_loc) || !js_str(em, " = $inc64(") ||
			!js_local_name(em, iter_loc) || !js_str(em, ")) {\n") {
			return false
		}
		em.indent += 1
		return stmt_push(em, top, body_id, Emit_Dest{kind = .Discard})
	}
	em.indent -= 1
	dest := frame.dest
	top^ -= 1
	return js_indent(em) && js_str(em, "}\n") && emit_dest_undef(em, dest)
}

@(private = "file")
can_inline_for_each_local :: proc(
	em: ^Js_Emitter,
	loc: core_ir.Local_Id,
	iter_loc: core_ir.Local_Id,
) -> bool {
	if loc == iter_loc || int(loc) >= len(em.mod.locals) {
		return false
	}
	if em.mod.locals[u32(loc)].is_mutated {
		return false
	}
	if int(loc) < len(em.local_mutated) && em.local_mutated[u32(loc)] {
		return false
	}
	if int(loc) < len(em.local_hoisted) && em.local_hoisted[u32(loc)] {
		return false
	}
	if int(loc) < len(em.local_inline_rhs) && em.local_inline_rhs[u32(loc)] != base.INVALID_CORE {
		return false
	}
	return true
}

@(private = "file")
emit_for_each_coll :: proc(
	em: ^Js_Emitter,
	coll_id: base.Core_Id,
	iter_loc: core_ir.Local_Id,
	coll_t: u32,
) -> bool {
	if em.mod.ops[u32(coll_id)] == .Local_Get {
		loc := core_ir.Local_Id(em.mod.data[u32(coll_id)].a)
		if can_inline_for_each_local(em, loc, iter_loc) {
			return js_local_name(em, loc)
		}
	}
	return js_temp_name(em, coll_t)
}

@(private = "file")
emit_for_each_header :: proc(
	em: ^Js_Emitter,
	ck: core_ir.Core_Type_Kind,
	iter_loc: core_ir.Local_Id,
	coll_id: base.Core_Id,
	coll_t: u32,
) -> bool {
	if ck == .List || ck == .Bytes {
		t_i := next_temp(em)
		if !js_indent(em) || !js_str(em, "for (let ") || !js_temp_name(em, t_i) ||
			!js_str(em, " = 0; ") || !js_temp_name(em, t_i) || !js_str(em, " < ") ||
			!emit_for_each_coll(em, coll_id, iter_loc, coll_t) || !js_str(em, ".length; ") ||
			!js_temp_name(em, t_i) || !js_str(em, "++) {\n") {
			return false
		}
		em.indent += 1
		return js_indent(em) && js_local_name(em, iter_loc) && js_str(em, " = ") &&
			emit_for_each_coll(em, coll_id, iter_loc, coll_t) && js_byte(em, '[') &&
			js_temp_name(em, t_i) && js_str(em, "];\n")
	}
	if ck == .Channel {
		t_m := next_temp(em)
		if !js_indent(em) || !js_str(em, "while (true) {\n") {
			return false
		}
		em.indent += 1
		return js_indent(em) && js_str(em, "const ") && js_temp_name(em, t_m) &&
			js_str(em, " = $cCm($fiber, await $cTk($fiber, ") &&
			emit_for_each_coll(em, coll_id, iter_loc, coll_t) &&
			js_str(em, "));\n") && emit_await_check(em, t_m, false, false) &&
			js_indent(em) && js_str(em, "if (") && js_temp_name(em, t_m) &&
			js_str(em, " === undefined) break;\n") && js_indent(em) &&
			js_local_name(em, iter_loc) && js_str(em, " = $val(") &&
			js_temp_name(em, t_m) && js_str(em, ");\n")
	}
	wrap := ""
	if ck == .Vector {
		wrap = "$vL"
	} else if ck == .Map {
		wrap = "$mE"
	} else if ck != .String {
		wrap = "$iter"
	}
	if !js_indent(em) || !js_str(em, "for (") || !js_local_name(em, iter_loc) ||
		!js_str(em, " of ") {
		return false
	}
	if len(wrap) > 0 {
		if !js_str(em, wrap) || !js_byte(em, '(') ||
			!emit_for_each_coll(em, coll_id, iter_loc, coll_t) || !js_str(em, ")) {\n") {
			return false
		}
	} else if !emit_for_each_coll(em, coll_id, iter_loc, coll_t) || !js_str(em, ") {\n") {
		return false
	}
	em.indent += 1
	return true
}

@(private = "file")
stmt_step_loop_for_each :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	mod := em.mod
	d := mod.data[u32(frame.node_id)]
	iter_loc := core_ir.Local_Id(mod.extra[d.a])
	coll_id := base.Core_Id(mod.extra[d.a + 1])
	body_id := base.Core_Id(mod.extra[d.a + 2])
	if frame.step == 0 {
		inline_coll := false
		if mod.ops[u32(coll_id)] == .Local_Get {
			loc := core_ir.Local_Id(mod.data[u32(coll_id)].a)
			inline_coll = can_inline_for_each_local(em, loc, iter_loc)
		}
		if !inline_coll {
			t_c, pushed, ok := hoist_child_or_temp(em, top, coll_id)
			if !ok {
				return false
			}
			frame.aux_a = t_c
			frame.step = 1
			if pushed {
				return true
			}
		} else {
			frame.step = 1
		}
	}
	if frame.step == 1 {
		frame.step = 2
		ck := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[u32(coll_id)]))].kind
		if !emit_for_each_header(em, ck, iter_loc, coll_id, frame.aux_a) {
			return false
		}
		return stmt_push(em, top, body_id, Emit_Dest{kind = .Discard})
	}
	em.indent -= 1
	dest := frame.dest
	top^ -= 1
	return js_indent(em) && js_str(em, "}\n") && emit_dest_undef(em, dest)
}

@(private = "file")
stmt_step_labeled_block :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	d := em.mod.data[u32(frame.node_id)]
	lbl := core_ir.Label_Id(d.a)
	if frame.step == 0 {
		if em.label_len >= core_ir.MAX_IR_DEPTH {
			em.err = .Max_Depth_Exceeded
			return false
		}
		lbl_dest := frame.dest
		if lbl_dest.kind == .Return {
			t := next_temp(em)
			frame.aux_a = t
			frame.aux_b = 1
			lbl_dest = Emit_Dest{kind = .Assign_Temp, temp_id = t}
			if !js_indent(em) || !js_str(em, "let ") || !js_temp_name(em, t) || !js_str(em, ";\n") {
				return false
			}
		}
		em.label_stack[em.label_len] = Active_Label{label_id = lbl, dest = lbl_dest}
		em.label_len += 1
		frame.step = 1
		if !js_indent(em) || !js_str(em, "$lbl") || !js_u64(em, u64(lbl)) || !js_str(em, ": {\n") {
			return false
		}
		em.indent += 1
		return stmt_push(em, top, base.Core_Id(d.b), lbl_dest)
	}
	em.label_len -= 1
	em.indent -= 1
	if !js_indent(em) || !js_str(em, "}\n") {
		return false
	}
	has_ret_t := frame.aux_b != 0
	ret_t := frame.aux_a
	dest := frame.dest
	top^ -= 1
	if has_ret_t {
		return emit_dest_value_temp(em, dest, ret_t)
	}
	return true
}

@(private = "file")
stmt_step_labeled_break :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	d := em.mod.data[u32(frame.node_id)]
	lbl := core_ir.Label_Id(d.a)
	val_id := base.Core_Id(d.b)
	if frame.step == 0 && val_id != base.INVALID_CORE {
		frame.step = 1
		lbl_dest := Emit_Dest{kind = .Discard}
		for i := em.label_len; i > 0; i -= 1 {
			if em.label_stack[i - 1].label_id == lbl {
				lbl_dest = em.label_stack[i - 1].dest
				break
			}
		}
		return stmt_push(em, top, val_id, lbl_dest)
	}
	top^ -= 1
	return js_indent(em) && js_str(em, "break $lbl") && js_u64(em, u64(lbl)) && js_str(em, ";\n")
}

@(private = "file")
stmt_step_ctrl_jumps :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	mod := em.mod
	id := frame.node_id
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	switch op {
	case .Loop_Infinite:
		if frame.step == 0 {
			frame.step = 1
			if !js_indent(em) || !js_str(em, "for (;;) {\n") {
				return false
			}
			em.indent += 1
			return stmt_push(em, top, base.Core_Id(d.a), Emit_Dest{kind = .Discard})
		}
		em.indent -= 1
		dest := frame.dest
		top^ -= 1
		return js_indent(em) && js_str(em, "}\n") && emit_dest_undef(em, dest)
	case .Break_Loop:
		top^ -= 1
		return js_indent(em) && js_str(em, "break;\n")
	case .Continue_Loop:
		top^ -= 1
		return js_indent(em) && js_str(em, "continue;\n")
	case .Return_Val:
		top^ -= 1
		return stmt_push(em, top, base.Core_Id(d.a), Emit_Dest{kind = .Return})
	case .Labeled_Block:
		return stmt_step_labeled_block(em, frame, top)
	case .Labeled_Break:
		return stmt_step_labeled_break(em, frame, top)
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New,
		.Record_Get, .Record_Update, .Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get,
		.Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_None,
		.Option_Some, .Option_Is_Some,
		.Option_Unwrap, .List_New, .List_Get, .List_Set, .List_Len, .List_Concat, .List_Slice,
		.List_Op, .Vector_Op, .Map_New, .Map_Get, .Map_Set, .Map_Op, .String_Op, .Bytes_Op,
		.Ref_New, .Ref_Get, .Ref_Set, .Range_New, .Seq, .Let_Bind, .If_Branch, .Switch_Tag,
		.Switch_Int, .Switch_Str, .Loop_While, .Loop_For_Range, .Loop_For_Each, .Try_Finally,
		.Drop_Affine, .Defect_Trap, .Closure_New, .Call_Direct, .Call_Indirect, .Call_Extern,
		.Dict_Make, .Dict_Call, .Handler_New, .Handle_Scope, .Perform_Service, .Perform_Fail,
		.Perform_Control, .Resume_Cont, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag,
		.Async_Prim, .Print_Val, .Assert_Cond, .Assert_Eq:
		unreachable()
	}
	unreachable()
}

@(private = "file")
emit_try_finally_save_err :: proc(
	em: ^Js_Emitter,
	async_mode: bool,
	tk: u32,
	tv: u32,
	tx: u32,
) -> bool {
	ok: bool
	if async_mode {
		ok = js_indent(em) && js_str(em, "const ") && js_temp_name(em, tk) &&
			js_str(em, " = $fiber.errK, ") && js_temp_name(em, tv) &&
			js_str(em, " = $fiber.errV; $fiber.errK = 0; $fiber.errV = undefined;\n")
	} else {
		ok = js_indent(em) && js_str(em, "const ") && js_temp_name(em, tk) &&
			js_str(em, " = $err.k, ") && js_temp_name(em, tv) &&
			js_str(em, " = $err.v; $err.k = 0; $err.v = undefined;\n")
	}
	return ok && js_indent(em) && js_str(em, "let ") && js_temp_name(em, tx) &&
		js_str(em, " = false;\n") && js_indent(em) && js_str(em, "try {\n")
}

@(private = "file")
emit_try_finally_restore_err :: proc(
	em: ^Js_Emitter,
	async_mode: bool,
	tk: u32,
	tv: u32,
	tx: u32,
) -> bool {
	if async_mode {
		return js_indent(em) && js_str(em, "} catch ($ce) { ") && js_temp_name(em, tx) &&
			js_str(em, " = true; $fiber.errK = 0; $fiber.errV = undefined; throw $ce; }\n") &&
			js_indent(em) && js_str(em, "finally { if (!") && js_temp_name(em, tx) &&
			js_str(em, " && $fiber.errK === 0) { $fiber.errK = ") &&
			js_temp_name(em, tk) && js_str(em, "; $fiber.errV = ") &&
			js_temp_name(em, tv) && js_str(em, "; } }\n")
	}
	return js_indent(em) && js_str(em, "} catch ($ce) { ") && js_temp_name(em, tx) &&
		js_str(em, " = true; $err.k = 0; $err.v = undefined; throw $ce; }\n") &&
		js_indent(em) && js_str(em, "finally { if (!") && js_temp_name(em, tx) &&
		js_str(em, " && $err.k === 0) { $err.k = ") && js_temp_name(em, tk) &&
		js_str(em, "; $err.v = ") && js_temp_name(em, tv) && js_str(em, "; } }\n")
}

@(private = "file")
stmt_step_try_finally_cps :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	d := em.mod.data[u32(frame.node_id)]
	if frame.step == 0 {
		tp := next_temp(em)
		tf := next_temp(em)
		frame.aux_a = tp
		frame.aux_b = tf
		frame.step = 1
		if !js_indent(em) || !js_str(em, "const ") || !js_temp_name(em, tp) ||
			!js_str(em, " = $cf;\n") || !js_indent(em) || !js_str(em, "const ") ||
			!js_temp_name(em, tf) || !js_str(em, " = () => {\n") {
			return false
		}
		em.indent += 1
		return stmt_push(em, top, base.Core_Id(d.b), Emit_Dest{kind = .Discard})
	}
	if frame.step == 1 {
		em.indent -= 1
		frame.step = 2
		if !js_indent(em) || !js_str(em, "};\n") || !js_indent(em) ||
			!js_str(em, "$cf = { fn: ") || !js_temp_name(em, frame.aux_b) ||
			!js_str(em, ", prev: ") || !js_temp_name(em, frame.aux_a) || !js_str(em, " };\n") {
			return false
		}
		if frame.dest.kind == .Return {
			tk := next_temp(em)
			if !js_indent(em) || !js_str(em, "const ") || !js_temp_name(em, tk) ||
				!js_str(em, " = $k; $k = ($v, $c, $d2) => { $cf = ") ||
				!js_temp_name(em, frame.aux_a) || !js_str(em, "; ") ||
				!js_temp_name(em, frame.aux_b) || !js_str(em, "(); return ") ||
				!js_temp_name(em, tk) || !js_str(em, "($v, ") ||
				!js_temp_name(em, frame.aux_a) || !js_str(em, ", $d2); };\n") {
				return false
			}
		}
		return stmt_push(em, top, base.Core_Id(d.a), frame.dest)
	}
	tp := frame.aux_a
	tf := frame.aux_b
	dest := frame.dest
	top^ -= 1
	if dest.kind != .Return {
		return js_indent(em) && js_str(em, "$cf = ") && js_temp_name(em, tp) &&
			js_str(em, "; ") && js_temp_name(em, tf) && js_str(em, "();\n")
	}
	return true
}

@(private = "file")
stmt_step_try_finally :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	if is_cur_fn_cps(em) {
		return stmt_step_try_finally_cps(em, frame, top)
	}
	mod := em.mod
	id := frame.node_id
	d := mod.data[u32(id)]
	save_fail := !em.sync_fail_elided && (.May_Touch_Sync_Fail in mod.flags[u32(id)])
	async_mode := is_cur_fn_async(em)
	if frame.step == 0 {
		frame.step = 1
		if !js_indent(em) || !js_str(em, "try {\n") {
			return false
		}
		em.indent += 1
		return stmt_push(em, top, base.Core_Id(d.a), frame.dest)
	}
	if frame.step == 1 {
		em.indent -= 1
		frame.step = 2
		if !js_indent(em) || !js_str(em, "} finally {\n") {
			return false
		}
		em.indent += 1
		if save_fail {
			tk := next_temp(em)
			tv := next_temp(em)
			tx := next_temp(em)
			frame.aux_a = tk
			frame.aux_b = tv
			frame.aux_c = tx
			if !emit_try_finally_save_err(em, async_mode, tk, tv, tx) {
				return false
			}
			em.indent += 1
		}
		return stmt_push(em, top, base.Core_Id(d.b), Emit_Dest{kind = .Discard})
	}
	if save_fail {
		em.indent -= 1
		if !emit_try_finally_restore_err(em, async_mode, frame.aux_a, frame.aux_b, frame.aux_c) {
			return false
		}
	}
	em.indent -= 1
	top^ -= 1
	return js_indent(em) && js_str(em, "}\n")
}

@(private = "file")
stmt_step_drop_affine :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	mod := em.mod
	d := mod.data[u32(frame.node_id)]
	dest := frame.dest
	top^ -= 1
	close_fn := base.Func_Id(d.b)
	if close_fn == base.INVALID_FUNC {
		return emit_dest_undef(em, dest)
	}
	target := core_ir.Local_Id(mod.extra[d.a])
	guard := core_ir.Local_Id(mod.extra[d.a + 1])
	if !js_indent(em) {
		return false
	}
	if guard != core_ir.INVALID_LOCAL {
		if !js_str(em, "if (") || !js_local_name(em, guard) || !js_str(em, ") ") {
			return false
		}
	}
	callee := mod.funcs[u32(close_fn)]
	if .Is_Extern in callee.flags && u32(callee.extern_idx) > 0 &&
	   int(callee.extern_idx) < len(mod.externs) {
		ext := mod.externs[callee.extern_idx]
		if meta, is_js := ext.target_meta.(core_ir.Js_Extern_Meta);
			is_js && meta.is_raw && !meta.is_async_bridge &&
			meta.throws_fail_ty == base.INVALID_TYPE && meta.binding_kind == .Method {
			fname := get_str_from_mod(mod, meta.foreign_name)
			if !js_local_name(em, target) || !emit_extern_prop_access(em, fname) ||
				!js_str(em, "();\n") {
				return false
			}
			return emit_dest_undef(em, dest)
		}
	}
	if !js_fn_name(em, close_fn) || !js_byte(em, '(') || !js_local_name(em, target) ||
		!js_str(em, ");\n") {
		return false
	}
	return emit_dest_undef(em, dest)
}

@(private = "file")
stmt_step_defect_trap :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	d := em.mod.data[u32(frame.node_id)]
	msg_id := base.Core_Id(d.b)
	if frame.step == 0 && msg_id != base.INVALID_CORE {
		t, pushed, ok := hoist_child_or_temp(em, top, msg_id)
		if !ok {
			return false
		}
		frame.aux_a = t
		frame.step = 1
		if pushed {
			return true
		}
	}
	top^ -= 1
	kind_s := core_ir.get_defect_kind_name(core_ir.Defect_Kind(d.a))
	if !js_indent(em) || !js_str(em, "$defect(") || !js_quoted_str(em, kind_s) {
		return false
	}
	if msg_id != base.INVALID_CORE {
		if !js_str(em, ", ") || !js_temp_name(em, frame.aux_a) {
			return false
		}
	}
	return js_str(em, ");\n")
}

@(private = "package")
emit_print_arg :: proc(
	em: ^Js_Emitter,
	val_ty: base.Type_Id,
	val_id: base.Core_Id,
	use_temp: bool,
	temp_id: u32,
) -> bool {
	mod := em.mod
	arg_k := mod.types_table[u32(unwrap_distinct_type(mod, val_ty))].kind
	is_opt, opt_d := get_option_show_mode(mod, val_ty)
	if !js_indent(em) || !js_str(em, "console.log(") {
		return false
	}
	if is_opt {
		if !js_str(em, "$sO(") {
			return false
		}
	} else if arg_k == .Int || arg_k == .Bool {
		if !js_str(em, "String(") {
			return false
		}
	} else if arg_k == .Float {
		if !js_str(em, "(($v) => Object.is($v, -0) ? \"-0\" : String($v))(") {
			return false
		}
	} else if arg_k != .String {
		if !js_str(em, "$show(") {
			return false
		}
	}
	if use_temp {
		if !js_temp_name(em, temp_id) {
			return false
		}
	} else if !emit_simple_expr(em, val_id) {
		return false
	}
	if is_opt {
		if !js_str(em, ", ") || !js_u64(em, u64(opt_d)) || !js_byte(em, ')') {
			return false
		}
	} else if arg_k != .String && !js_byte(em, ')') {
		return false
	}
	return js_str(em, ");\n")
}

@(private = "file")
stmt_step_print_val :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	mod := em.mod
	d := mod.data[u32(frame.node_id)]
	val_id := base.Core_Id(d.a)
	val_ty := mod.types[d.a]
	if frame.step == 0 {
		if em.node_simple[u32(val_id)] {
			dest := frame.dest
			top^ -= 1
			return emit_print_arg(em, val_ty, val_id, false, 0) && emit_dest_undef(em, dest)
		}
		t, pushed, ok := hoist_child_or_temp(em, top, val_id)
		if !ok {
			return false
		}
		frame.aux_a = t
		frame.step = 1
		if pushed {
			return true
		}
	}
	dest := frame.dest
	temp_id := frame.aux_a
	top^ -= 1
	return emit_print_arg(em, val_ty, val_id, true, temp_id) && emit_dest_undef(em, dest)
}

@(private = "file")
stmt_step_drop_defect_print :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	op := em.mod.ops[u32(frame.node_id)]
	if op == .Drop_Affine {
		return stmt_step_drop_affine(em, frame, top)
	}
	if op == .Defect_Trap {
		return stmt_step_defect_trap(em, frame, top)
	}
	return stmt_step_print_val(em, frame, top)
}

@(private = "file")
stmt_step_assert_cond :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	d := em.mod.data[u32(frame.node_id)]
	cond_id := base.Core_Id(d.a)
	msg_id := base.Core_Id(d.b)
	if frame.step == 0 {
		t, pushed, ok := hoist_child_or_temp(em, top, cond_id)
		if !ok {
			return false
		}
		frame.aux_a = t
		frame.step = 1
		if pushed {
			return true
		}
	}
	if frame.step == 1 && msg_id != base.INVALID_CORE {
		t, pushed, ok := hoist_child_or_temp(em, top, msg_id)
		if !ok {
			return false
		}
		frame.aux_b = t
		frame.step = 2
		if pushed {
			return true
		}
	}
	dest := frame.dest
	top^ -= 1
	if !js_indent(em) || !js_str(em, "if (!") || !js_temp_name(em, frame.aux_a) ||
		!js_str(em, ") $defect(\"Assert_Fail\"") {
		return false
	}
	if msg_id != base.INVALID_CORE {
		if !js_str(em, ", ") || !js_temp_name(em, frame.aux_b) {
			return false
		}
	}
	return js_str(em, ");\n") && emit_dest_undef(em, dest)
}

@(private = "file")
stmt_step_assert_eq :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	mod := em.mod
	d := mod.data[u32(frame.node_id)]
	lhs_id := base.Core_Id(mod.extra[d.a])
	rhs_id := base.Core_Id(mod.extra[d.a + 1])
	msg_id := base.Core_Id(mod.extra[d.a + 2])
	if frame.step == 0 {
		t, pushed, ok := hoist_child_or_temp(em, top, lhs_id)
		if !ok {
			return false
		}
		frame.aux_a = t
		frame.step = 1
		if pushed {
			return true
		}
	}
	if frame.step == 1 {
		t, pushed, ok := hoist_child_or_temp(em, top, rhs_id)
		if !ok {
			return false
		}
		frame.aux_b = t
		frame.step = 2
		if pushed {
			return true
		}
	}
	if frame.step == 2 && msg_id != base.INVALID_CORE {
		t, pushed, ok := hoist_child_or_temp(em, top, msg_id)
		if !ok {
			return false
		}
		frame.aux_c = t
		frame.step = 3
		if pushed {
			return true
		}
	}
	dest := frame.dest
	top^ -= 1
	prim := is_primitive_eq_type(mod, mod.types[u32(lhs_id)])
	if !js_indent(em) || !js_str(em, "if (!(") {
		return false
	}
	if prim {
		if !js_temp_name(em, frame.aux_a) || !js_str(em, " === ") || !js_temp_name(em, frame.aux_b) {
			return false
		}
	} else if !js_str(em, "$eq(") || !js_temp_name(em, frame.aux_a) || !js_str(em, ", ") ||
		!js_temp_name(em, frame.aux_b) || !js_byte(em, ')') {
		return false
	}
	if !js_str(em, ")) $defect(\"Assert_Eq_Fail\"") {
		return false
	}
	if msg_id != base.INVALID_CORE && (!js_str(em, ", ") || !js_temp_name(em, frame.aux_c)) {
		return false
	}
	return js_str(em, ");\n") && emit_dest_undef(em, dest)
}

@(private = "file")
stmt_step_asserts :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	if em.mod.ops[u32(frame.node_id)] == .Assert_Cond {
		return stmt_step_assert_cond(em, frame, top)
	}
	return stmt_step_assert_eq(em, frame, top)
}

@(private = "file")
stmt_step_record_update :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	mod := em.mod
	id := frame.node_id
	d := mod.data[u32(id)]
	cnt := d.b
	if frame.step == 0 {
		tb, ok := alloc_temp_slots(em, cnt + 1)
		if !ok {
			return false
		}
		frame.temp_base = tb
		frame.temp_count = cnt + 1
	}
	if frame.step < cnt + 1 {
		idx := frame.step
		frame.step += 1
		child := base.Core_Id(mod.extra[d.a]) if idx == 0 else
			base.Core_Id(mod.extra[d.a + 1 + (idx - 1) * 3 + 2])
		t, pushed, ok := hoist_child_or_temp(em, top, child)
		if !ok {
			return false
		}
		em.temp_pool[frame.temp_base + idx] = t
		if pushed {
			return true
		}
		return true
	}
	base_t := em.temp_pool[frame.temp_base]
	val_ts := em.temp_pool[frame.temp_base + 1 : frame.temp_base + 1 + cnt]
	td := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[u32(id)]))]
	uip := .Unique_In_Place in mod.flags[u32(id)]
	if uip {
		for i := u32(0); i < cnt; i += 1 {
			pos := d.a + 1 + i * 3
			f_idx := mod.extra[pos + 1]
			fld := core_ir.Core_Type_Field{name = base.Str_Id(mod.extra[pos])}
			if f_idx != core_ir.OPEN_FIELD_INDEX && td.kind == .Record && f_idx < u32(td.fields_len) {
				fld = mod.fields_table[td.fields_start + f_idx]
			}
			if !js_indent(em) || !js_temp_name(em, base_t) || !js_prop_access_field(em, fld) ||
				!js_str(em, " = ") || !js_temp_name(em, val_ts[i]) || !js_str(em, ";\n") {
				return false
			}
		}
		em.temp_pool_len = frame.temp_base
		dest := frame.dest
		top^ -= 1
		return emit_dest_value_temp(em, dest, base_t)
	}
	res_t := next_temp(em)
	if !emit_record_copy_literal(em, id, td, base_t, val_ts, res_t) {
		return false
	}
	em.temp_pool_len = frame.temp_base
	dest := frame.dest
	top^ -= 1
	return emit_dest_value_temp(em, dest, res_t)
}

@(private = "package")
emit_record_copy_literal :: proc(
	em: ^Js_Emitter,
	id: base.Core_Id,
	td: core_ir.Core_Type_Desc,
	base_t: u32,
	val_ts: []u32,
	res_t: u32,
) -> bool {
	mod := em.mod
	d := mod.data[u32(id)]
	if td.kind == .Record && td.fields_len > 0 {
		if !js_indent(em) || !js_str(em, "const ") || !js_temp_name(em, res_t) ||
			!js_str(em, " = { ") {
			return false
		}
		fcnt := u32(td.fields_len)
		for rank := u32(0); rank < fcnt; rank += 1 {
			if rank > 0 && !js_str(em, ", ") {
				return false
			}
			f_idx := em_sorted_field_idx(em, td.fields_start, fcnt, rank)
			fld := mod.fields_table[td.fields_start + f_idx]
			if !js_field_key(em, fld) || !js_str(em, ": ") {
				return false
			}
			upd_t: u32 = 0
			found := false
			for i := u32(0); i < d.b; i += 1 {
				pos := d.a + 1 + i * 3
				if mod.extra[pos + 1] == f_idx ||
					(mod.extra[pos + 1] == core_ir.OPEN_FIELD_INDEX &&
						fld.occ_index == 0 && base.Str_Id(mod.extra[pos]) == fld.name) {
					upd_t = val_ts[i]
					found = true
				}
			}
			if found {
				if !js_temp_name(em, upd_t) {
					return false
				}
			} else if !js_temp_name(em, base_t) || !js_prop_access_field(em, fld) {
				return false
			}
		}
		return js_str(em, " };\n")
	}
	if !js_indent(em) || !js_str(em, "const ") || !js_temp_name(em, res_t) ||
		!js_str(em, " = $rU(") || !js_temp_name(em, base_t) || !js_str(em, ", [") {
		return false
	}
	for i := u32(0); i < d.b; i += 1 {
		if i > 0 && !js_str(em, ", ") {
			return false
		}
		nm := get_str_from_mod(mod, base.Str_Id(mod.extra[d.a + 1 + i * 3]))
		if !js_byte(em, '[') || !js_quoted_str(em, nm) || !js_str(em, ", ") ||
			!js_temp_name(em, val_ts[i]) || !js_byte(em, ']') {
			return false
		}
	}
	return js_str(em, "]);\n")
}

@(private = "file")
stmt_step_variant_field_set :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	mod := em.mod
	d := mod.data[u32(frame.node_id)]
	var_id := base.Core_Id(mod.extra[d.a])
	val_id := base.Core_Id(mod.extra[d.a + 1])
	if frame.step == 0 && em.node_simple[u32(var_id)] && em.node_simple[u32(val_id)] {
		dest := frame.dest
		top^ -= 1
		wrap_v := mod.ops[u32(var_id)] != .Local_Get
		if !js_indent(em) || (wrap_v && !js_byte(em, '(')) || !emit_simple_expr(em, var_id) ||
			(wrap_v && !js_byte(em, ')')) || !emit_variant_field_prop(em, var_id, 0, d.b) ||
			!js_str(em, " = ") || !emit_simple_expr(em, val_id) || !js_str(em, ";\n") {
			return false
		}
		return emit_dest_undef(em, dest)
	}
	if frame.step == 0 {
		t, pushed, ok := hoist_child_or_temp(em, top, var_id)
		if !ok {
			return false
		}
		frame.aux_a = t
		frame.step = 1
		if pushed {
			return true
		}
	}
	if frame.step == 1 {
		t, pushed, ok := hoist_child_or_temp(em, top, val_id)
		if !ok {
			return false
		}
		frame.aux_b = t
		frame.step = 2
		if pushed {
			return true
		}
	}
	dest := frame.dest
	top^ -= 1
	return js_indent(em) && js_temp_name(em, frame.aux_a) &&
		emit_variant_field_prop(em, var_id, 0, d.b) && js_str(em, " = ") &&
		js_temp_name(em, frame.aux_b) && js_str(em, ";\n") && emit_dest_undef(em, dest)
}

@(private = "file")
stmt_step_list_set_and_ref_set :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	mod := em.mod
	id := frame.node_id
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	if op == .Ref_Set {
		if frame.step == 0 {
			t, pushed, ok := hoist_child_or_temp(em, top, base.Core_Id(d.a))
			if !ok {
				return false
			}
			frame.aux_a = t
			frame.step = 1
			if pushed {
				return true
			}
		}
		if frame.step == 1 {
			t, pushed, ok := hoist_child_or_temp(em, top, base.Core_Id(d.b))
			if !ok {
				return false
			}
			frame.aux_b = t
			frame.step = 2
			if pushed {
				return true
			}
		}
		dest := frame.dest
		top^ -= 1
		return js_indent(em) && js_temp_name(em, frame.aux_a) && js_str(em, ".v = ") &&
			js_temp_name(em, frame.aux_b) && js_str(em, ";\n") && emit_dest_undef(em, dest)
	}
	if frame.step < 3 {
		idx := frame.step
		frame.step += 1
		t, pushed, ok := hoist_child_or_temp(em, top, base.Core_Id(mod.extra[d.a + idx]))
		if !ok {
			return false
		}
		if idx == 0 {
			frame.aux_a = t
		} else if idx == 1 {
			frame.aux_b = t
		} else {
			frame.aux_c = t
		}
		if pushed {
			return true
		}
		return true
	}
	dest := frame.dest
	top^ -= 1
	uip := .Unique_In_Place in mod.flags[u32(id)]
	elided := .Is_Elided_Check in mod.flags[u32(id)]
	if uip && elided {
		return js_indent(em) && js_temp_name(em, frame.aux_a) && js_byte(em, '[') &&
			js_temp_name(em, frame.aux_b) && js_str(em, "] = ") &&
			js_temp_name(em, frame.aux_c) && js_str(em, ";\n") &&
			emit_dest_value_temp(em, dest, frame.aux_a)
	}
	res_t := next_temp(em)
	fn_nm := "$listSetMut(" if uip else "$listSet("
	return js_indent(em) && js_str(em, "const ") && js_temp_name(em, res_t) && js_str(em, " = ") &&
		js_str(em, fn_nm) && js_temp_name(em, frame.aux_a) && js_str(em, ", ") &&
		js_temp_name(em, frame.aux_b) && js_str(em, ", ") && js_temp_name(em, frame.aux_c) &&
		js_str(em, ");\n") && emit_dest_value_temp(em, dest, res_t)
}

@(private = "package")
closure_caps_in_cap_params :: proc(
	mod: ^core_ir.Core_Module,
	node_id: base.Core_Id,
	fn: core_ir.Core_Func,
	cap_cnt: u32,
) -> bool {
	in_cap := cap_cnt <= u32(fn.cap_params_len)
	ty_id := unwrap_distinct_type(mod, mod.types[u32(node_id)])
	idx := u32(ty_id)
	if idx > 0 && int(idx) < len(mod.types_table) {
		td := mod.types_table[idx]
		if td.kind == .Fn {
			if u32(fn.params_len) == u32(td.fn_params_len) + cap_cnt {
				return false
			}
			if u32(fn.params_len) == u32(td.fn_params_len) && cap_cnt <= u32(fn.cap_params_len) {
				return true
			}
		}
	}
	return in_cap
}

@(private = "file")
emit_arrow_param_list :: proc(
	em: ^Js_Emitter,
	is_as: bool,
	p_cnt: u32,
	has_rest: bool,
) -> bool {
	if !js_byte(em, '(') {
		return false
	}
	has_arg := false
	if is_as {
		if !js_str(em, "$f") {
			return false
		}
		has_arg = true
	}
	for i := u32(0); i < p_cnt; i += 1 {
		if has_arg && !js_str(em, ", ") {
			return false
		}
		has_arg = true
		if !js_str(em, "$a") || !js_u64(em, u64(i)) {
			return false
		}
	}
	if has_rest {
		if has_arg && !js_str(em, ", ") {
			return false
		}
		if !js_str(em, "...$a") {
			return false
		}
	}
	return js_str(em, ") => ")
}

@(private = "package")
emit_bound_fn_arrow :: proc(
	em: ^Js_Emitter,
	fn_id: base.Func_Id,
	ts: []u32,
	caps_in_cap_params: bool,
) -> bool {
	if len(ts) == 0 {
		return js_fn_name(em, fn_id)
	}
	fn := em.mod.funcs[u32(fn_id)]
	is_as := fn.abi_mode == .Async || fn.abi_mode == .Async_Fail || fn.abi_mode == .Async_Cps
	is_cps := fn.abi_mode == .Cps || fn.abi_mode == .Async_Cps
	if !caps_in_cap_params {
		if !emit_arrow_param_list(em, is_as, 0, true) || !js_fn_name(em, fn_id) ||
			!js_byte(em, '(') {
			return false
		}
		if is_as && !js_str(em, "$f, ") {
			return false
		}
		return emit_temp_list_args(em, ts) && js_str(em, ", ...$a)")
	}
	p_cnt := u32(fn.params_len)
	cap_cnt := u32(len(ts))
	assert(cap_cnt <= u32(fn.cap_params_len))
	has_rest := (u32(fn.cap_params_len) - cap_cnt > 0) || is_cps
	if !emit_arrow_param_list(em, is_as, p_cnt, has_rest) || !js_fn_name(em, fn_id) ||
		!js_byte(em, '(') {
		return false
	}
	has_arg := false
	if is_as {
		if !js_str(em, "$f") {
			return false
		}
		has_arg = true
	}
	for i := u32(0); i < p_cnt; i += 1 {
		if has_arg && !js_str(em, ", ") {
			return false
		}
		has_arg = true
		if !js_str(em, "$a") || !js_u64(em, u64(i)) {
			return false
		}
	}
	if has_arg && !js_str(em, ", ") {
		return false
	}
	if !emit_temp_list_args(em, ts) {
		return false
	}
	if has_rest && !js_str(em, ", ...$a") {
		return false
	}
	return js_byte(em, ')')
}

@(private = "file")
stmt_step_closure_and_handler :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	mod := em.mod
	id := frame.node_id
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	cnt := mod.extra[d.a + 1] if op == .Closure_New else mod.extra[d.a]
	base_off := d.a + 2 if op == .Closure_New else d.a + 1
	if frame.step == 0 {
		tb, ok := alloc_temp_slots(em, cnt)
		if !ok {
			return false
		}
		frame.temp_base = tb
		frame.temp_count = cnt
	}
	if frame.step < cnt {
		i := frame.step
		frame.step += 1
		t, _, ok := hoist_child_or_temp(em, top, base.Core_Id(mod.extra[base_off + i]))
		if !ok {
			return false
		}
		em.temp_pool[frame.temp_base + i] = t
		return true
	}
	ts := em.temp_pool[frame.temp_base : frame.temp_base + cnt]
	if op == .Handler_New && cnt == 0 && int(d.b) < len(em.handler_hoisted) &&
		em.handler_hoisted[d.b] {
		em.temp_pool_len = frame.temp_base
		dest := frame.dest
		top^ -= 1
		if dest.kind == .Discard {
			return true
		}
		return emit_dest_prefix(em, dest) && js_str(em, "$H") && js_u64(em, u64(d.b)) &&
			js_str(em, ";\n")
	}
	res_t := next_temp(em)
	if op == .Closure_New {
		fn_id := base.Func_Id(d.b)
		fn := mod.funcs[u32(fn_id)]
		in_cap := closure_caps_in_cap_params(mod, id, fn, cnt)
		if !js_indent(em) || !js_str(em, "const ") || !js_temp_name(em, res_t) ||
			!js_str(em, " = ") || !emit_bound_fn_arrow(em, fn_id, ts, in_cap) ||
			!js_str(em, ";\n") {
			return false
		}
	} else if !emit_handler_object(em, base.Handler_Id(d.b), ts, res_t) {
		return false
	}
	em.temp_pool_len = frame.temp_base
	dest := frame.dest
	top^ -= 1
	return emit_dest_value_temp(em, dest, res_t)
}

@(private = "package")
is_mixed_ctrl_service_hdl :: proc(
	mod: ^core_ir.Core_Module,
	hdl: core_ir.Core_Handler_Desc,
) -> bool {
	eid := u32(hdl.effect_id)
	if hdl.shape != .Service || eid == 0 || int(eid) >= len(mod.effects) {
		return false
	}
	sh := mod.effects[eid].default_shape
	return sh == .One_Shot_Control || sh == .Multi_Shot_Control
}

@(private = "file")
emit_cps_service_call_tail :: proc(em: ^Js_Emitter, cls_fn: core_ir.Core_Func) -> bool {
	cls_abi := effective_fn_abi(em, cls_fn)
	is_as := cls_abi == .Async || cls_abi == .Async_Fail
	op_arity := u32(cls_fn.params_len)
	if is_as {
		if is_cur_fn_async(em) {
			return js_str(em, "const $p = $a.length === ") && js_u64(em, u64(op_arity)) &&
				js_str(em, " ? $f($fiber, ...$a) : $f(...$a); return { $t: 2, cf: $cf, p: $p, k: $k };")
		}
		return js_str(em, "return { $t: 2, cf: $cf, p: $f(...$a), k: $k };")
	}
	if cls_abi == .Fail {
		return js_str(em, "const $r = $f(...$a); if ($r === $FAIL) return $failCps($cf); ") &&
			js_str(em, "return $d < 64 ? $k($r, $cf, $d + 1) : ") &&
			js_str(em, "{ $t: 1, cf: $cf, fn: () => $k($r, $cf, 0) };")
	}
	return js_str(em, "const $r = $f(...$a); return $d < 64 ? $k($r, $cf, $d + 1) : ") &&
		js_str(em, "{ $t: 1, cf: $cf, fn: () => $k($r, $cf, 0) };")
}

@(private = "package")
emit_dual_service_cps_clause :: proc(
	em: ^Js_Emitter,
	fn_id: base.Func_Id,
	state_ts: []u32,
	in_cap: bool,
) -> bool {
	cls_fn := em.mod.funcs[u32(fn_id)]
	arity := u32(cls_fn.params_len)
	if cls_fn.abi_mode == .Async || cls_fn.abi_mode == .Async_Fail {
		arity += 1
	}
	return js_str(em, "(...$a) => { const $f = ") &&
		emit_bound_fn_arrow(em, fn_id, state_ts, in_cap) &&
		js_str(em, "; if ($a.length > ") && js_u64(em, u64(arity)) &&
		js_str(em, ") { const $d = $a.pop(), $cf = $a.pop(), $k = $a.pop(); ") &&
		emit_cps_service_call_tail(em, cls_fn) && js_str(em, " } return $f(...$a); }")
}

@(private = "file")
emit_ctrl_clause_fn :: proc(
	em: ^Js_Emitter,
	cls_fn: core_ir.Core_Func,
	state_ts: []u32,
	in_cap: bool,
) -> bool {
	if cls_fn.abi_mode == .Async_Cps && is_cur_fn_async(em) {
		no_fib := u32(cls_fn.params_len) + 3
		return js_str(em, "((...$b) => ($b.length === ") && js_u64(em, u64(no_fib)) &&
			js_str(em, " ? (") && emit_bound_fn_arrow(em, cls_fn.id, state_ts, in_cap) &&
			js_str(em, ")($fiber, ...$b) : (") && emit_bound_fn_arrow(em, cls_fn.id, state_ts, in_cap) &&
			js_str(em, ")(...$b)))")
	}
	return emit_bound_fn_arrow(em, cls_fn.id, state_ts, in_cap)
}

@(private = "package")
emit_handler_object :: proc(
	em: ^Js_Emitter,
	hid: base.Handler_Id,
	state_ts: []u32,
	res_t: u32,
) -> bool {
	mod := em.mod
	hdl := mod.handlers[u32(hid)]
	is_fail := is_fail_handler(mod, hid)
	is_ctrl_wrap := em.active_ctrl_prompt_t > 0 &&
		(hdl.shape == .One_Shot_Control || hdl.shape == .Multi_Shot_Control)
	is_mixed_svc := !is_fail && is_mixed_ctrl_service_hdl(mod, hdl)
	if !js_indent(em) || !js_str(em, "const ") || !js_temp_name(em, res_t) || !js_str(em, " = { ") {
		return false
	}
	end := hdl.clauses_start + u32(hdl.clauses_len)
	for c := hdl.clauses_start; c < end; c += 1 {
		cls := mod.handler_clauses[c]
		if c > hdl.clauses_start && !js_str(em, ", ") {
			return false
		}
		if is_fail {
			if !js_str(em, "cl") || !js_u64(em, u64(c - hdl.clauses_start)) || !js_str(em, ": ") {
				return false
			}
		} else if !js_str(em, "op") || !js_u64(em, u64(cls.op_index)) || !js_str(em, ": ") {
			return false
		}
		cls_fn := mod.funcs[u32(cls.clause_fn)]
		in_cap := len(state_ts) > 0 && u32(len(state_ts)) <= u32(cls_fn.cap_params_len)
		if is_ctrl_wrap && cls.uses_resume {
			if !js_str(em, "$cH(") || !js_temp_name(em, em.active_ctrl_prompt_t - 1) ||
				!js_str(em, ", ") || !emit_ctrl_clause_fn(em, cls_fn, state_ts, in_cap) ||
				!js_byte(em, ')') {
				return false
			}
		} else if is_ctrl_wrap {
			if !js_str(em, "(...$a) => { const $d = $a.pop(), $cf = $a.pop(), $k = $a.pop(), $f = ") ||
				!emit_bound_fn_arrow(em, cls.clause_fn, state_ts, in_cap) || !js_str(em, "; ") ||
				!emit_cps_service_call_tail(em, cls_fn) || !js_str(em, " }") {
				return false
			}
		} else if is_mixed_svc {
			if !emit_dual_service_cps_clause(em, cls.clause_fn, state_ts, in_cap) {
				return false
			}
		} else if !emit_bound_fn_arrow(em, cls.clause_fn, state_ts, in_cap) {
			return false
		}
	}
	if hdl.return_fn != base.INVALID_FUNC && len(state_ts) > 0 {
		rfn := mod.funcs[u32(hdl.return_fn)]
		val_in_cap := u32(len(state_ts)) <= u32(rfn.cap_params_len)
		if (hdl.clauses_len > 0 && !js_str(em, ", ")) || !js_str(em, "$val: ") ||
			!emit_bound_fn_arrow(em, hdl.return_fn, state_ts, val_in_cap) {
			return false
		}
	}
	return js_str(em, " };\n")
}

@(private = "file")
emit_call_direct_tco :: proc(
	em: ^Js_Emitter,
	callee: core_ir.Core_Func,
	ts: []u32,
) -> bool {
	if callee.id == em.cur_fn.id && em.cur_fn_self_tco {
		p_cnt := u32(em.cur_fn.params_len)
		for i := u32(0); i < p_cnt && int(i) < len(ts); i += 1 {
			p_loc := core_ir.Local_Id(em.cur_fn.params_start + i)
			if !js_indent(em) || !js_local_name(em, p_loc) || !js_str(em, " = ") ||
				!js_temp_name(em, ts[i]) || !js_str(em, ";\n") {
				return false
			}
		}
		c_cnt := u32(em.cur_fn.cap_params_len)
		for i := u32(0); i < c_cnt && int(p_cnt + i) < len(ts); i += 1 {
			c_loc := core_ir.Local_Id(em.cur_fn.cap_params_start + i)
			if !js_indent(em) || !js_local_name(em, c_loc) || !js_str(em, " = ") ||
				!js_temp_name(em, ts[p_cnt + i]) || !js_str(em, ";\n") {
				return false
			}
		}
		return js_indent(em) && js_str(em, "continue;\n")
	}
	if em.cur_fn_in_tco_step && em.fn_is_mutual_tco[u32(callee.id)] {
		return js_indent(em) && js_str(em, "$tb.f = ") && js_fn_name(em, callee.id) &&
			js_str(em, "$t; $tb.a = [") && emit_temp_list_args(em, ts) &&
			js_str(em, "]; return $TCO;\n")
	}
	return false
}

@(private = "file")
stmt_step_call_direct :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	mod := em.mod
	id := frame.node_id
	d := mod.data[u32(id)]
	callee := mod.funcs[d.b]
	sum := mod.extra[d.a] + mod.extra[d.a + 1]
	if .Is_Extern in callee.flags {
		ext_id := core_ir.Extern_Id(callee.extern_idx)
		if meta, is_js := mod.externs[u32(ext_id)].target_meta.(core_ir.Js_Extern_Meta); is_js {
			sum = effective_extern_arg_count(mod, meta, d.a + 2, sum)
		}
	}
	if frame.step == 0 {
		tb, ok := alloc_temp_slots(em, sum)
		if !ok {
			return false
		}
		frame.temp_base = tb
		frame.temp_count = sum
	}
	if frame.step < sum {
		i := frame.step
		frame.step += 1
		t, _, ok := hoist_child_or_temp(em, top, base.Core_Id(mod.extra[d.a + 2 + i]))
		if !ok {
			return false
		}
		em.temp_pool[frame.temp_base + i] = t
		return true
	}
	ts := em.temp_pool[frame.temp_base : frame.temp_base + sum]
	dest := frame.dest
	if .Is_Extern in callee.flags {
		ok := emit_extern_call_body(
			em, core_ir.Extern_Id(callee.extern_idx), ts, dest, mod.types[u32(id)],
		)
		em.temp_pool_len = frame.temp_base
		top^ -= 1
		return ok
	}
	if .Is_Tail_Call in mod.flags[u32(id)] && em.has_cur_fn {
		if (callee.id == em.cur_fn.id && em.cur_fn_self_tco) ||
			(em.cur_fn_in_tco_step && em.fn_is_mutual_tco[u32(callee.id)]) {
			ok := emit_call_direct_tco(em, callee, ts)
			em.temp_pool_len = frame.temp_base
			top^ -= 1
			return ok
		}
	}
	ok := emit_call_with_abi(em, callee.id, false, 0, 0, effective_fn_abi(em, callee), ts, dest)
	em.temp_pool_len = frame.temp_base
	top^ -= 1
	return ok
}

@(private = "package")
emit_call_target_and_args :: proc(
	em: ^Js_Emitter,
	fn_id: base.Func_Id,
	is_indirect: bool,
	callee_t: u32,
	method_idx: u32,
	callee_abi: core_ir.Abi_Mode,
	ts: []u32,
) -> bool {
	if is_indirect {
		if !js_temp_name(em, callee_t) {
			return false
		}
		if method_idx != max(u32) {
			if !js_str(em, ".m") || !js_u64(em, u64(method_idx)) {
				return false
			}
		}
		if !js_byte(em, '(') {
			return false
		}
	} else if !js_fn_name(em, fn_id) || !js_byte(em, '(') {
		return false
	}
	has_arg := false
	if callee_abi == .Async || callee_abi == .Async_Fail || callee_abi == .Async_Cps {
		if !js_str(em, "$fiber") {
			return false
		}
		has_arg = true
	}
	if len(ts) > 0 {
		if has_arg && !js_str(em, ", ") {
			return false
		}
		if !emit_temp_list_args(em, ts) {
			return false
		}
		has_arg = true
	}
	if callee_abi == .Cps || callee_abi == .Async_Cps {
		if has_arg && !js_str(em, ", ") {
			return false
		}
		if em.active_ctrl_body_k_t > 0 {
			kt := em.active_ctrl_body_k_t - 1
			em.active_ctrl_body_k_t = 0
			if !js_temp_name(em, kt) || !js_str(em, ", null, 0") {
				return false
			}
		} else if !js_str(em, "($v) => $v, null, 0") {
			return false
		}
	}
	return js_byte(em, ')')
}

@(private = "package")
emit_call_with_abi :: proc(
	em: ^Js_Emitter,
	fn_id: base.Func_Id,
	is_indirect: bool,
	callee_t: u32,
	method_idx: u32,
	callee_abi: core_ir.Abi_Mode,
	ts: []u32,
	dest: Emit_Dest,
) -> bool {
	caller_async := is_cur_fn_async(em)
	caller_cps := is_cur_fn_cps(em)
	callee_async := callee_abi == .Async || callee_abi == .Async_Fail || callee_abi == .Async_Cps
	callee_cps := callee_abi == .Cps || callee_abi == .Async_Cps
	cps_as_async := callee_abi == .Cps && !caller_cps && caller_async
	res_t := next_temp(em)
	if !js_indent(em) || !js_str(em, "const ") || !js_temp_name(em, res_t) || !js_str(em, " = ") {
		return false
	}
	if (callee_async || cps_as_async) && !caller_cps && !js_str(em, "await ") {
		return false
	}
	if callee_abi == .Cps && !caller_cps && !cps_as_async && !js_str(em, "$run(() => ") {
		return false
	}
	if (callee_abi == .Async_Cps || cps_as_async) && !caller_cps &&
		!js_str(em, "$runAsync($fiber, () => ") {
		return false
	}
	if !emit_call_target_and_args(em, fn_id, is_indirect, callee_t, method_idx, callee_abi, ts) {
		return false
	}
	if callee_cps && !caller_cps && !js_byte(em, ')') {
		return false
	}
	if !js_str(em, ";\n") {
		return false
	}
	callee_sync_fail := !em.sync_fail_elided && callee_abi == .Fail
	callee_cps_fail := !em.sync_fail_elided && callee_abi == .Cps &&
		(is_indirect || fn_id == base.INVALID_FUNC || .Fail in em.mod.funcs[u32(fn_id)].effect_flags)
	if callee_sync_fail || callee_async || cps_as_async || callee_cps_fail {
		bridge := caller_async && (callee_sync_fail || (!em.sync_fail_elided && callee_abi == .Cps))
		check_cancel := (callee_async || cps_as_async) && !caller_cps && caller_async
		if !emit_await_check(em, res_t, check_cancel, bridge) {
			return false
		}
	}
	return emit_dest_value_temp(em, dest, res_t)
}

@(private = "file")
stmt_step_call_indirect_dict :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	mod := em.mod
	id := frame.node_id
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	cnt := mod.extra[d.a + 1] + (d.b if op == .Call_Indirect else 0)
	if frame.step == 0 {
		tb, ok := alloc_temp_slots(em, cnt + 1)
		if !ok {
			return false
		}
		frame.temp_base = tb
		frame.temp_count = cnt + 1
	}
	if frame.step < cnt + 1 {
		idx := frame.step
		frame.step += 1
		child := base.Core_Id(mod.extra[d.a]) if idx == 0 else
			base.Core_Id(mod.extra[d.a + 2 + idx - 1])
		t, _, ok := hoist_child_or_temp(em, top, child)
		if !ok {
			return false
		}
		em.temp_pool[frame.temp_base + idx] = t
		return true
	}
	callee_t := em.temp_pool[frame.temp_base]
	ts := em.temp_pool[frame.temp_base + 1 : frame.temp_base + 1 + cnt]
	m_idx := max(u32) if op == .Call_Indirect else d.b
	ok := emit_call_with_abi(
		em, base.INVALID_FUNC, true, callee_t, m_idx, effective_node_abi(em, id), ts, frame.dest,
	)
	em.temp_pool_len = frame.temp_base
	top^ -= 1
	return ok
}

@(private = "file")
Ext_Val_Ref :: struct {
	temp_id:  u32,
	is_field: bool,
	is_pos:   bool,
	pos_idx:  u32,
	fld:      core_ir.Core_Type_Field,
}

@(private = "file")
emit_ext_val_ref :: proc(em: ^Js_Emitter, vr: Ext_Val_Ref) -> bool {
	if !js_temp_name(em, vr.temp_id) {
		return false
	}
	if !vr.is_field {
		return true
	}
	if vr.is_pos {
		return js_str(em, "._") && js_u64(em, u64(vr.pos_idx))
	}
	return js_prop_access_field(em, vr.fld)
}

@(private = "file")
emit_extern_validate_record :: proc(
	em: ^Js_Emitter,
	td: core_ir.Core_Type_Desc,
	vr: Ext_Val_Ref,
	depth: u32,
) -> bool {
	mod := em.mod
	if td.fields_len == 0 {
		return js_str(em, "$eO(") && emit_ext_val_ref(em, vr) && js_byte(em, ')')
	}
	obj_t := next_temp(em)
	cnt := u32(td.fields_len)
	if !js_str(em, "((") || !js_temp_name(em, obj_t) || !js_str(em, ") => $eR(") ||
		!js_temp_name(em, obj_t) || !js_str(em, ", { ") {
		return false
	}
	for rank := u32(0); rank < cnt; rank += 1 {
		if rank > 0 && !js_str(em, ", ") {
			return false
		}
		f_idx := em_sorted_field_idx(em, td.fields_start, cnt, rank)
		fld := mod.fields_table[td.fields_start + f_idx]
		fvr := Ext_Val_Ref{temp_id = obj_t, is_field = true, fld = fld}
		if !js_field_key(em, fld) || !js_str(em, ": ") ||
			!emit_extern_validate_ref(em, fld.type_id, fvr, depth + 1) {
			return false
		}
	}
	return js_str(em, " }))($eO(") && emit_ext_val_ref(em, vr) && js_str(em, "))")
}

@(private = "file")
emit_extern_validate_tuple :: proc(
	em: ^Js_Emitter,
	td: core_ir.Core_Type_Desc,
	vr: Ext_Val_Ref,
	depth: u32,
) -> bool {
	mod := em.mod
	if td.fields_len == 0 {
		return js_str(em, "$eO(") && emit_ext_val_ref(em, vr) && js_byte(em, ')')
	}
	obj_t := next_temp(em)
	if !js_str(em, "((") || !js_temp_name(em, obj_t) || !js_str(em, ") => ({ ") {
		return false
	}
	cnt := u32(td.fields_len)
	for i := u32(0); i < cnt; i += 1 {
		if i > 0 && !js_str(em, ", ") {
			return false
		}
		fld := mod.fields_table[td.fields_start + i]
		fvr := Ext_Val_Ref{temp_id = obj_t, is_field = true, is_pos = true, pos_idx = i}
		if !js_byte(em, '_') || !js_u64(em, u64(i)) || !js_str(em, ": ") ||
			!emit_extern_validate_ref(em, fld.type_id, fvr, depth + 1) {
			return false
		}
	}
	return js_str(em, " }))($eO(") && emit_ext_val_ref(em, vr) && js_str(em, "))")
}

@(private = "file")
emit_extern_validate_option :: proc(
	em: ^Js_Emitter,
	td: core_ir.Core_Type_Desc,
	vr: Ext_Val_Ref,
	depth: u32,
) -> bool {
	nested := option_needs_box(em.mod, td.elem_type)
	if vr.is_field {
		ov_t := next_temp(em)
		ovr := Ext_Val_Ref{temp_id = ov_t}
		if !js_str(em, "((") || !js_temp_name(em, ov_t) || !js_str(em, ") => (") ||
			!js_temp_name(em, ov_t) || !js_str(em, " == null ? undefined : ") {
			return false
		}
		if nested && !js_str(em, "$some(") {
			return false
		}
		if !emit_extern_validate_ref(em, td.elem_type, ovr, depth + 1) {
			return false
		}
		if nested && !js_byte(em, ')') {
			return false
		}
		return js_str(em, "))(") && emit_ext_val_ref(em, vr) && js_byte(em, ')')
	}
	if !js_byte(em, '(') || !emit_ext_val_ref(em, vr) || !js_str(em, " == null ? undefined : ") {
		return false
	}
	if nested && !js_str(em, "$some(") {
		return false
	}
	if !emit_extern_validate_ref(em, td.elem_type, vr, depth + 1) {
		return false
	}
	return js_str(em, "))") if nested else js_byte(em, ')')
}

@(private = "file")
emit_extern_validate_ref :: proc(
	em: ^Js_Emitter,
	ty_id: base.Type_Id,
	vr: Ext_Val_Ref,
	depth: u32,
) -> bool {
	if depth > 16 {
		return emit_ext_val_ref(em, vr)
	}
	mod := em.mod
	real_ty := unwrap_distinct_type(mod, ty_id)
	td := mod.types_table[u32(real_ty)]
	switch td.kind {
	case .Unit:
		return js_str(em, "undefined")
	case .Bool:
		return js_str(em, "$eB(") && emit_ext_val_ref(em, vr) && js_byte(em, ')')
	case .Float:
		return js_str(em, "$eF(") && emit_ext_val_ref(em, vr) && js_byte(em, ')')
	case .String:
		return js_str(em, "$eS(") && emit_ext_val_ref(em, vr) && js_byte(em, ')')
	case .Bytes:
		return js_str(em, "$eY(") && emit_ext_val_ref(em, vr) && js_byte(em, ')')
	case .Int:
		return js_str(em, "$eI(") && emit_ext_val_ref(em, vr) && js_byte(em, ')')
	case .Option:
		return emit_extern_validate_option(em, td, vr, depth)
	case .List:
		el_t := next_temp(em)
		return js_str(em, "$eA(") && emit_ext_val_ref(em, vr) && js_str(em, ", (") &&
			js_temp_name(em, el_t) && js_str(em, ") => ") &&
			emit_extern_validate_ref(em, td.elem_type, Ext_Val_Ref{temp_id = el_t}, depth + 1) &&
			js_byte(em, ')')
	case .Record:
		return emit_extern_validate_record(em, td, vr, depth)
	case .Tuple:
		return emit_extern_validate_tuple(em, td, vr, depth)
	case .Variant, .Error_Union:
		if td.ctors_len > 0 {
			layout, _ := get_variant_layout(mod, td)
			if layout == .Enum_Int {
				return js_str(em, "$eI(") && emit_ext_val_ref(em, vr) && js_byte(em, ')')
			}
		}
		return js_str(em, "$eO(") && emit_ext_val_ref(em, vr) && js_byte(em, ')')
	case .Fn:
		return js_str(em, "$eC(") && emit_ext_val_ref(em, vr) && js_byte(em, ')')
	case .Never, .Vector, .Map, .Ref, .Handler, .Fiber, .Channel, .Semaphore, .Opaque_Extern,
		.Poly_Var:
		return emit_ext_val_ref(em, vr)
	}
	unreachable()
}

@(private = "package")
emit_extern_validate_val :: proc(
	em: ^Js_Emitter,
	ty_id: base.Type_Id,
	val_t: u32,
	depth: u32,
) -> bool {
	return emit_extern_validate_ref(em, ty_id, Ext_Val_Ref{temp_id = val_t}, depth)
}

@(private = "file")
emit_extern_global_path :: proc(em: ^Js_Emitter, fname: string) -> bool {
	if len(fname) == 0 {
		return js_str(em, "globalThis[\"\"]")
	}
	seg_start := 0
	for i := 0; i <= len(fname); i += 1 {
		if i == len(fname) || fname[i] == '.' {
			if i == seg_start {
				return js_str(em, "globalThis[") && js_quoted_str(em, fname) && js_byte(em, ']')
			}
			seg_start = i + 1
		}
	}
	if !js_str(em, "globalThis") {
		return false
	}
	seg_start = 0
	for i := 0; i <= len(fname); i += 1 {
		if i == len(fname) || fname[i] == '.' {
			seg := fname[seg_start:i]
			if is_valid_js_ident(seg) {
				if !js_byte(em, '.') || !js_str(em, seg) {
					return false
				}
			} else if !js_byte(em, '[') || !js_quoted_str(em, seg) || !js_byte(em, ']') {
				return false
			}
			seg_start = i + 1
		}
	}
	return true
}

@(private = "package")
ext_ret_is_unboxed_option :: proc(mod: ^core_ir.Core_Module, ret_ty: base.Type_Id) -> bool {
	rt := unwrap_distinct_type(mod, ret_ty)
	if u32(rt) == 0 || int(u32(rt)) >= len(mod.types_table) {
		return false
	}
	td := mod.types_table[u32(rt)]
	return td.kind == .Option && !option_needs_box(mod, td.elem_type)
}

@(private = "package")
ext_param_is_option :: proc(
	mod: ^core_ir.Core_Module,
	ext: core_ir.Core_Extern_Desc,
	arg_idx: u32,
) -> bool {
	if arg_idx >= u32(ext.params_len) || int(ext.params_start + arg_idx) >= len(mod.extra) {
		return false
	}
	pt := unwrap_distinct_type(mod, base.Type_Id(mod.extra[ext.params_start + arg_idx]))
	if u32(pt) == 0 || int(u32(pt)) >= len(mod.types_table) {
		return false
	}
	return mod.types_table[u32(pt)].kind == .Option
}

@(private = "package")
effective_extern_arg_count :: proc(
	mod: ^core_ir.Core_Module,
	meta: core_ir.Js_Extern_Meta,
	arg_base: u32,
	raw_cnt: u32,
) -> u32 {
	if !meta.omit_undefined {
		return raw_cnt
	}
	if meta.binding_kind == .Set || meta.binding_kind == .Index_Set ||
	   meta.binding_kind == .Instanceof || meta.binding_kind == .Identity {
		return raw_cnt
	}
	min_cnt: u32 = 2 if meta.binding_kind == .Index_Get else
		(1 if (meta.binding_kind == .Method || meta.binding_kind == .Get) else 0)
	cnt := raw_cnt
	for cnt > min_cnt {
		arg_id := base.Core_Id(mod.extra[arg_base + cnt - 1])
		if u32(arg_id) == 0 || int(u32(arg_id)) >= len(mod.ops) ||
			mod.ops[u32(arg_id)] != .Option_None {
			break
		}
		cnt -= 1
	}
	return cnt
}

@(private = "package")
emit_extern_prop_access :: proc(em: ^Js_Emitter, fname: string) -> bool {
	if is_valid_js_ident(fname) {
		return js_byte(em, '.') && js_str(em, fname)
	}
	return js_byte(em, '[') && js_quoted_str(em, fname) && js_byte(em, ']')
}

@(private = "package")
emit_extern_raw_path :: proc(em: ^Js_Emitter, fname: string) -> bool {
	if len(fname) == 0 {
		return emit_extern_global_path(em, fname)
	}
	seg_start := 0
	for i := 0; i <= len(fname); i += 1 {
		if i == len(fname) || fname[i] == '.' {
			seg := fname[seg_start:i]
			if !is_valid_js_ident(seg) || (seg_start == 0 && is_js_reserved_word(seg)) {
				return emit_extern_global_path(em, fname)
			}
			seg_start = i + 1
		}
	}
	return js_str(em, fname)
}

@(private = "package")
emit_raw_extern_ret_temp :: proc(
	em: ^Js_Emitter,
	ret_ty: base.Type_Id,
	raw_t: u32,
) -> bool {
	mod := em.mod
	rt := unwrap_distinct_type(mod, ret_ty)
	if u32(rt) == 0 || int(u32(rt)) >= len(mod.types_table) {
		return js_temp_name(em, raw_t)
	}
	td := mod.types_table[u32(rt)]
	if td.kind == .Unit {
		return js_str(em, "undefined")
	}
	if td.kind == .Option {
		if option_needs_box(mod, td.elem_type) {
			return js_byte(em, '(') && js_temp_name(em, raw_t) &&
				js_str(em, " == null ? undefined : $some(") && js_temp_name(em, raw_t) &&
				js_str(em, "))")
		}
		return js_byte(em, '(') && js_temp_name(em, raw_t) && js_str(em, " ?? undefined)")
	}
	return js_temp_name(em, raw_t)
}

@(private = "file")
emit_extern_args_temps :: proc(
	em: ^Js_Emitter,
	ext: core_ir.Core_Extern_Desc,
	meta: core_ir.Js_Extern_Meta,
	ts: []u32,
	first_idx: u32,
) -> bool {
	mod := em.mod
	for i := first_idx; i < u32(len(ts)); i += 1 {
		if i > first_idx && !js_str(em, ", ") {
			return false
		}
		if meta.is_variadic && i + 1 == u32(ext.params_len) {
			if !js_str(em, "...") || !js_temp_name(em, ts[i]) {
				return false
			}
		} else if meta.null_none && ext_param_is_option(mod, ext, i) {
			if !js_byte(em, '(') || !js_temp_name(em, ts[i]) || !js_str(em, " ?? null)") {
				return false
			}
		} else if !js_temp_name(em, ts[i]) {
			return false
		}
	}
	return true
}

@(private = "file")
emit_extern_path_by_mode :: proc(
	em: ^Js_Emitter,
	meta: core_ir.Js_Extern_Meta,
	fname: string,
) -> bool {
	if meta.is_raw {
		return emit_extern_raw_path(em, fname)
	}
	return emit_extern_global_path(em, fname)
}

@(private = "file")
emit_extern_recv_temp :: proc(em: ^Js_Emitter, tid: u32) -> bool {
	if (tid & ARG_IS_NODE) != 0 {
		nid := tid & ~ARG_IS_NODE
		op := em.mod.ops[nid]
		if op == .Const_Int || op == .Const_Float {
			return js_byte(em, '(') && js_temp_name(em, tid) && js_byte(em, ')')
		}
	}
	return js_temp_name(em, tid)
}

@(private = "file")
emit_extern_invoke_expr :: proc(
	em: ^Js_Emitter,
	ext_id: core_ir.Extern_Id,
	ext: core_ir.Core_Extern_Desc,
	meta: core_ir.Js_Extern_Meta,
	ts: []u32,
) -> bool {
	fname := get_str_from_mod(em.mod, meta.foreign_name)
	switch meta.binding_kind {
	case .Module, .Module_Default, .Module_Namespace:
		aid := extern_import_id(em, ext_id)
		if meta.binding_kind == .Module_Namespace || meta.is_val {
			return js_str(em, "$ext_") && js_u64(em, u64(aid))
		}
		return js_str(em, "$ext_") && js_u64(em, u64(aid)) && js_byte(em, '(') &&
			emit_extern_args_temps(em, ext, meta, ts, 0) && js_byte(em, ')')
	case .Side_Effect:
		return js_str(em, "undefined")
	case .Dynamic_Import:
		if len(ts) == 0 {
			mname := get_str_from_mod(em.mod, meta.module_name)
			return js_str(em, "import(") && js_quoted_str(em, mname) && js_byte(em, ')')
		}
		return js_str(em, "import(") && emit_extern_args_temps(em, ext, meta, ts, 0) && js_byte(em, ')')
	case .Global, .New:
		return (js_str(em, "new ") if meta.binding_kind == .New else true) &&
			emit_extern_path_by_mode(em, meta, fname) && js_byte(em, '(') &&
			emit_extern_args_temps(em, ext, meta, ts, 0) && js_byte(em, ')')
	case .Val:
		return emit_extern_path_by_mode(em, meta, fname)
	case .Method:
		return len(ts) > 0 && emit_extern_recv_temp(em, ts[0]) && emit_extern_prop_access(em, fname) &&
			js_byte(em, '(') && emit_extern_args_temps(em, ext, meta, ts, 1) && js_byte(em, ')')
	case .Get:
		return len(ts) > 0 && emit_extern_recv_temp(em, ts[0]) && emit_extern_prop_access(em, fname)
	case .Set:
		return len(ts) >= 2 && js_byte(em, '(') && emit_extern_recv_temp(em, ts[0]) &&
			emit_extern_prop_access(em, fname) && js_str(em, " = ") &&
			emit_extern_args_temps(em, ext, meta, ts, 1) && js_str(em, ", undefined)")
	case .Index_Get:
		return len(ts) >= 2 && js_temp_name(em, ts[0]) && js_byte(em, '[') &&
			js_temp_name(em, ts[1]) && js_byte(em, ']')
	case .Index_Set:
		return len(ts) >= 3 && js_byte(em, '(') && js_temp_name(em, ts[0]) && js_byte(em, '[') &&
			js_temp_name(em, ts[1]) && js_str(em, "] = ") &&
			emit_extern_args_temps(em, ext, meta, ts, 2) && js_str(em, ", undefined)")
	case .Instanceof:
		return len(ts) > 0 && js_byte(em, '(') && js_temp_name(em, ts[0]) &&
			js_str(em, " instanceof ") && emit_extern_path_by_mode(em, meta, fname) && js_byte(em, ')')
	case .Identity:
		return len(ts) > 0 && js_temp_name(em, ts[0])
	}
	unreachable()
}

@(private = "package")
emit_extern_invoke :: proc(
	em: ^Js_Emitter,
	ext_id: core_ir.Extern_Id,
	meta: core_ir.Js_Extern_Meta,
	raw_t: u32,
	ts: []u32,
) -> bool {
	ext := em.mod.externs[u32(ext_id)]
	if !js_indent(em) || !js_temp_name(em, raw_t) || !js_str(em, " = ") {
		return false
	}
	if meta.is_async_bridge && !js_str(em, "await ") {
		return false
	}
	return emit_extern_invoke_expr(em, ext_id, ext, meta, ts) && js_str(em, ";\n")
}

@(private = "file")
pick_throws_variant_ctor :: proc(
	mod: ^core_ir.Core_Module,
	td: core_ir.Core_Type_Desc,
	ctor_tag: i32,
) -> (core_ir.Core_Ctor_Desc, bool) {
	c_end, ok := base.checked_add_u32(td.ctors_start, u32(td.ctors_len))
	if !ok || td.ctors_len == 0 || int(c_end) > len(mod.ctors_table) {
		return {}, false
	}
	if ctor_tag >= 0 {
		for ci := td.ctors_start; ci < c_end; ci += 1 {
			c := mod.ctors_table[ci]
			if i32(c.tag) == ctor_tag {
				return c, true
			}
		}
	}
	for ci := td.ctors_start; ci < c_end; ci += 1 {
		c := mod.ctors_table[ci]
		f_end, f_ok := base.checked_add_u32(c.fields_start, u32(c.fields_len))
		if !f_ok || int(f_end) > len(mod.fields_table) {
			continue
		}
		for fi := c.fields_start; fi < f_end; fi += 1 {
			ft := unwrap_distinct_type(mod, mod.fields_table[fi].type_id)
			if u32(ft) > 0 && int(u32(ft)) < len(mod.types_table) &&
				mod.types_table[u32(ft)].kind == .String {
				return c, true
			}
		}
	}
	return mod.ctors_table[td.ctors_start], true
}

@(private = "file")
emit_extern_ex_field_val :: proc(em: ^Js_Emitter, fld: core_ir.Core_Type_Field) -> bool {
	mod := em.mod
	real_ty := unwrap_distinct_type(mod, fld.type_id)
	td := mod.types_table[u32(real_ty)]
	switch td.kind {
	case .String:
		fname := get_str_from_mod(mod, fld.name)
		if fname == "code" {
			return js_str(em, "$exC($ex)")
		}
		if fname == "name" {
			return js_str(
				em,
				"($ex && typeof $ex === \"object\" && typeof $ex.name === \"string\" ? $ex.name : \"Error\")",
			)
		}
		return js_str(em, "$exM($ex)")
	case .Int, .Float:
		return js_byte(em, '0')
	case .Bool:
		return js_str(em, "false")
	case .Option, .Unit:
		return js_str(em, "undefined")
	case .Bytes:
		return js_str(em, "new Uint8Array(0)")
	case .List:
		return js_str(em, "[]")
	case .Opaque_Extern:
		return js_str(em, "$ex")
	case .Variant, .Error_Union:
		if td.ctors_len > 0 {
			layout, _ := get_variant_layout(mod, td)
			return js_byte(em, '0') if layout == .Enum_Int else js_str(em, "{ $tag: 0 }")
		}
		return js_str(em, "$ex")
	case .Record, .Tuple:
		return js_str(em, "{}")
	case .Ref:
		return js_str(em, "{ v: undefined }")
	case .Never, .Vector, .Map, .Fn, .Handler, .Fiber, .Channel, .Semaphore, .Poly_Var:
		return js_str(em, "$ex")
	}
	unreachable()
}

@(private = "file")
is_js_error_ctor_name :: proc(name: string) -> bool {
	if len(name) < 5 {
		return false
	}
	return name[len(name) - 5:] == "Error"
}

@(private = "file")
emit_extern_throws_ctor :: proc(
	em: ^Js_Emitter,
	td: core_ir.Core_Type_Desc,
	ctor: core_ir.Core_Ctor_Desc,
) -> bool {
	mod := em.mod
	layout, max_arity := get_variant_layout(mod, td)
	if layout == .Enum_Int {
		return js_u64(em, u64(ctor.tag))
	}
	if layout == .Struct_Plain {
		if !js_str(em, "{ ") {
			return false
		}
		for fi := u32(0); fi < u32(ctor.fields_len); fi += 1 {
			fld := mod.fields_table[ctor.fields_start + fi]
			if fi > 0 && !js_str(em, ", ") {
				return false
			}
			if ctor.has_named_fields {
				if !js_field_key(em, fld) {
					return false
				}
			} else if !js_byte(em, '_') || !js_u64(em, u64(fi)) {
				return false
			}
			if !js_str(em, ": ") || !emit_extern_ex_field_val(em, fld) {
				return false
			}
		}
		return js_str(em, " }")
	}
	if !js_str(em, "{ $tag: ") || !js_u64(em, u64(ctor.tag)) {
		return false
	}
	for fi := u32(0); fi < u32(ctor.fields_len); fi += 1 {
		fld := mod.fields_table[ctor.fields_start + fi]
		if !js_str(em, ", ") {
			return false
		}
		if layout == .Named_Small && ctor.has_named_fields {
			if !js_field_key(em, fld) {
				return false
			}
		} else if !js_byte(em, '_') || !js_u64(em, u64(fi)) {
			return false
		}
		if !js_str(em, ": ") || !emit_extern_ex_field_val(em, fld) {
			return false
		}
	}
	if layout == .Positional_Wide && max_arity <= 4 {
		for pad := u32(ctor.fields_len); pad < u32(max_arity); pad += 1 {
			if !js_str(em, ", _") || !js_u64(em, u64(pad)) || !js_str(em, ": undefined") {
				return false
			}
		}
	}
	return js_str(em, " }")
}

@(private = "file")
emit_extern_throws_variant :: proc(
	em: ^Js_Emitter,
	td: core_ir.Core_Type_Desc,
	ctor_tag: i32,
) -> bool {
	mod := em.mod
	fallback, found := pick_throws_variant_ctor(mod, td, ctor_tag)
	if !found {
		return js_str(em, "$ex")
	}
	if ctor_tag < 0 && td.ctors_len > 1 {
		c_end := td.ctors_start + u32(td.ctors_len)
		err_ctors: u32 = 0
		for ci := td.ctors_start; ci < c_end; ci += 1 {
			cn := get_str_from_mod(mod, mod.ctors_table[ci].name)
			if is_js_error_ctor_name(cn) {
				err_ctors += 1
			}
		}
		if err_ctors > 0 {
			def_ctor := fallback
			for ci := td.ctors_start; ci < c_end; ci += 1 {
				c := mod.ctors_table[ci]
				cn := get_str_from_mod(mod, c.name)
				if !is_js_error_ctor_name(cn) {
					def_ctor = c
					break
				}
			}
			if !js_str(em, "(() => { switch ($ex?.name) { ") {
				return false
			}
			for ci := td.ctors_start; ci < c_end; ci += 1 {
				c := mod.ctors_table[ci]
				cn := get_str_from_mod(mod, c.name)
				if !is_js_error_ctor_name(cn) {
					continue
				}
				if !js_str(em, "case ") || !js_quoted_str(em, cn) || !js_str(em, ": return ") ||
					!emit_extern_throws_ctor(em, td, c) || !js_str(em, "; ") {
					return false
				}
			}
			return js_str(em, "default: return ") && emit_extern_throws_ctor(em, td, def_ctor) &&
				js_str(em, "; } })()")
		}
	}
	return emit_extern_throws_ctor(em, td, fallback)
}

@(private = "package")
emit_extern_throws_value :: proc(em: ^Js_Emitter, meta: core_ir.Js_Extern_Meta) -> bool {
	mod := em.mod
	real_ty := unwrap_distinct_type(mod, meta.throws_fail_ty)
	idx := u32(real_ty)
	if idx == 0 || int(idx) >= len(mod.types_table) {
		return js_str(em, "$ex")
	}
	td := mod.types_table[idx]
	switch td.kind {
	case .String:
		return js_str(em, "$exM($ex)")
	case .Variant, .Error_Union:
		return emit_extern_throws_variant(em, td, meta.throws_ctor_tag)
	case .Record:
		if !js_str(em, "{ ") {
			return false
		}
		cnt := u32(td.fields_len)
		for rank := u32(0); rank < cnt; rank += 1 {
			if rank > 0 && !js_str(em, ", ") {
				return false
			}
			f_idx := em_sorted_field_idx(em, td.fields_start, cnt, rank)
			fld := mod.fields_table[td.fields_start + f_idx]
			if !js_field_key(em, fld) || !js_str(em, ": ") || !emit_extern_ex_field_val(em, fld) {
				return false
			}
		}
		return js_str(em, " }")
	case .Opaque_Extern, .Unit, .Never, .Bool, .Int, .Float, .Bytes, .Tuple, .Option, .List,
		.Vector, .Map, .Ref, .Fn, .Handler, .Fiber, .Channel, .Semaphore, .Poly_Var:
		return js_str(em, "$ex")
	}
	unreachable()
}

@(private = "file")
emit_extern_throws_catch :: proc(em: ^Js_Emitter, meta: core_ir.Js_Extern_Meta) -> bool {
	em.indent -= 1
	if !js_indent(em) || !js_str(em, "} catch ($ex) {\n") {
		return false
	}
	em.indent += 1
	if meta.is_async_bridge && is_cur_fn_async(em) {
		if !js_indent(em) || !js_str(em, "if ($cF($fiber)) { ") ||
			!emit_fail_propagate(em, false) || !js_str(em, " }\n") {
			return false
		}
	}
	k_lhs := "$fiber.errK = " if is_cur_fn_async(em) else "$err.k = "
	v_lhs := "; $fiber.errV = " if is_cur_fn_async(em) else "; $err.v = "
	if !js_indent(em) || !js_str(em, k_lhs) || !js_u64(em, u64(meta.throws_fail_ty)) ||
		!js_str(em, v_lhs) || !emit_extern_throws_value(em, meta) || !js_str(em, ";\n") {
		return false
	}
	if !js_indent(em) || !emit_fail_propagate(em, false) || !js_nl(em) {
		return false
	}
	em.indent -= 1
	return js_indent(em) && js_str(em, "}\n")
}

@(private = "file")
emit_raw_extern_fast :: proc(
	em: ^Js_Emitter,
	ext_id: core_ir.Extern_Id,
	ext: core_ir.Core_Extern_Desc,
	meta: core_ir.Js_Extern_Meta,
	ts: []u32,
	eff_ret: base.Type_Id,
	dest: Emit_Dest,
) -> bool {
	fname := get_str_from_mod(em.mod, meta.foreign_name)
	if meta.binding_kind == .Side_Effect {
		return emit_dest_undef(em, dest)
	}
	if meta.binding_kind == .Set && len(ts) >= 2 {
		if !js_indent(em) || !js_temp_name(em, ts[0]) || !emit_extern_prop_access(em, fname) ||
			!js_str(em, " = ") || !emit_extern_args_temps(em, ext, meta, ts, 1) ||
			!js_str(em, ";\n") {
			return false
		}
		return emit_dest_undef(em, dest)
	}
	if meta.binding_kind == .Index_Set && len(ts) >= 3 {
		if !js_indent(em) || !js_temp_name(em, ts[0]) || !js_byte(em, '[') ||
			!js_temp_name(em, ts[1]) || !js_str(em, "] = ") ||
			!emit_extern_args_temps(em, ext, meta, ts, 2) || !js_str(em, ";\n") {
			return false
		}
		return emit_dest_undef(em, dest)
	}
	rt := unwrap_distinct_type(em.mod, eff_ret)
	is_unit := u32(rt) > 0 && int(u32(rt)) < len(em.mod.types_table) &&
		em.mod.types_table[u32(rt)].kind == .Unit
	if is_unit {
		if !js_indent(em) || !emit_extern_invoke_expr(em, ext_id, ext, meta, ts) || !js_str(em, ";\n") {
			return false
		}
		return emit_dest_undef(em, dest)
	}
	needs_opt := ext_ret_is_unboxed_option(em.mod, eff_ret)
	if !js_indent(em) {
		return false
	}
	switch dest.kind {
	case .Discard:
		return emit_extern_invoke_expr(em, ext_id, ext, meta, ts) && js_str(em, ";\n")
	case .Return:
		if !js_str(em, "return ") {
			return false
		}
	case .Assign_Local:
		if !js_local_name(em, dest.local_id) || !js_str(em, " = ") {
			return false
		}
	case .Assign_Temp:
		if !js_temp_name(em, dest.temp_id) || !js_str(em, " = ") {
			return false
		}
	}
	if needs_opt && !js_byte(em, '(') {
		return false
	}
	if !emit_extern_invoke_expr(em, ext_id, ext, meta, ts) {
		return false
	}
	return js_str(em, " ?? undefined);\n" if needs_opt else ";\n")
}

@(private = "package")
emit_extern_call_body :: proc(
	em: ^Js_Emitter,
	ext_id: core_ir.Extern_Id,
	ts: []u32,
	dest: Emit_Dest,
	call_ret_ty: base.Type_Id = base.INVALID_TYPE,
) -> bool {
	mod := em.mod
	ext := mod.externs[u32(ext_id)]
	eff_ret := call_ret_ty if call_ret_ty != base.INVALID_TYPE else ext.ret_type
	meta, is_js := ext.target_meta.(core_ir.Js_Extern_Meta)
	if !is_js {
		return js_indent(em) && js_str(em, "$defect(\"Extern_Contract\", \"non-JS extern\");\n")
	}
	has_throws := meta.throws_fail_ty != base.INVALID_TYPE
	rt := unwrap_distinct_type(mod, eff_ret)
	rtd := mod.types_table[u32(rt)] if u32(rt) > 0 && int(u32(rt)) < len(mod.types_table) else {}
	is_boxed_opt := rtd.kind == .Option && option_needs_box(mod, rtd.elem_type)
	if meta.is_raw && !has_throws && !meta.is_async_bridge && !is_boxed_opt {
		return emit_raw_extern_fast(em, ext_id, ext, meta, ts, eff_ret, dest)
	}
	raw_t := next_temp(em)
	if !js_indent(em) || !js_str(em, "let ") || !js_temp_name(em, raw_t) || !js_str(em, ";\n") {
		return false
	}
	if has_throws {
		if !js_indent(em) || !js_str(em, "try {\n") {
			return false
		}
		em.indent += 1
	}
	if !emit_extern_invoke(em, ext_id, meta, raw_t, ts) {
		return false
	}
	if has_throws && !emit_extern_throws_catch(em, meta) {
		return false
	}
	if meta.is_async_bridge && is_cur_fn_async(em) {
		if !js_indent(em) || !js_str(em, "if ($cF($fiber)) { ") ||
			!emit_fail_propagate(em, false) || !js_str(em, " }\n") {
			return false
		}
	}
	if meta.is_raw {
		if rtd.kind != .Unit && rtd.kind != .Option {
			return emit_dest_value_temp(em, dest, raw_t)
		}
		val_t := next_temp(em)
		if !js_indent(em) || !js_str(em, "const ") || !js_temp_name(em, val_t) || !js_str(em, " = ") ||
			!emit_raw_extern_ret_temp(em, eff_ret, raw_t) || !js_str(em, ";\n") {
			return false
		}
		return emit_dest_value_temp(em, dest, val_t)
	}
	val_t := next_temp(em)
	if !js_indent(em) || !js_str(em, "const ") || !js_temp_name(em, val_t) || !js_str(em, " = ") ||
		!emit_extern_validate_val(em, eff_ret, raw_t, 0) || !js_str(em, ";\n") {
		return false
	}
	return emit_dest_value_temp(em, dest, val_t)
}

@(private = "file")
emit_raw_simple_arg :: proc(
	em: ^Js_Emitter,
	ext: core_ir.Core_Extern_Desc,
	meta: core_ir.Js_Extern_Meta,
	arg_node: base.Core_Id,
	arg_idx: u32,
) -> bool {
	if meta.null_none && ext_param_is_option(em.mod, ext, arg_idx) {
		if em.mod.ops[u32(arg_node)] == .Option_None {
			return js_str(em, "null")
		}
		return js_byte(em, '(') && emit_simple_expr(em, arg_node) && js_str(em, " ?? null)")
	}
	return emit_simple_expr(em, arg_node)
}

@(private = "file")
try_emit_simple_raw_extern_set :: proc(
	em: ^Js_Emitter,
	ext_id: core_ir.Extern_Id,
	arg_base: u32,
	cnt: u32,
	dest: Emit_Dest,
) -> (bool, bool) {
	mod := em.mod
	ext := mod.externs[u32(ext_id)]
	meta, is_js := ext.target_meta.(core_ir.Js_Extern_Meta)
	if !is_js || !meta.is_raw || meta.is_async_bridge || meta.throws_fail_ty != base.INVALID_TYPE {
		return false, true
	}
	if meta.binding_kind == .Side_Effect {
		return true, emit_dest_undef(em, dest)
	}
	if meta.binding_kind == .Set && cnt == 2 {
		a0 := base.Core_Id(mod.extra[arg_base])
		a1 := base.Core_Id(mod.extra[arg_base + 1])
		if em.node_simple[u32(a0)] && em.node_simple[u32(a1)] {
			fname := get_str_from_mod(mod, meta.foreign_name)
			ok := js_indent(em) && emit_simple_expr(em, a0) && emit_extern_prop_access(em, fname) &&
				js_str(em, " = ") && emit_raw_simple_arg(em, ext, meta, a1, 1) &&
				js_str(em, ";\n") && emit_dest_undef(em, dest)
			return true, ok
		}
	}
	if meta.binding_kind == .Index_Set && cnt == 3 {
		a0 := base.Core_Id(mod.extra[arg_base])
		a1 := base.Core_Id(mod.extra[arg_base + 1])
		a2 := base.Core_Id(mod.extra[arg_base + 2])
		if em.node_simple[u32(a0)] && em.node_simple[u32(a1)] && em.node_simple[u32(a2)] {
			ok := js_indent(em) && emit_simple_expr(em, a0) && js_byte(em, '[') &&
				emit_simple_expr(em, a1) && js_str(em, "] = ") &&
				emit_raw_simple_arg(em, ext, meta, a2, 2) &&
				js_str(em, ";\n") && emit_dest_undef(em, dest)
			return true, ok
		}
	}
	return false, true
}

@(private = "file")
stmt_step_call_extern :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	mod := em.mod
	d := mod.data[u32(frame.node_id)]
	ext_id := core_ir.Extern_Id(d.b)
	raw_cnt := mod.extra[d.a]
	cnt := raw_cnt
	if meta, is_js := mod.externs[u32(ext_id)].target_meta.(core_ir.Js_Extern_Meta); is_js {
		cnt = effective_extern_arg_count(mod, meta, d.a + 1, raw_cnt)
	}
	if frame.step == 0 {
		if handled, ok := try_emit_simple_raw_extern_set(em, ext_id, d.a + 1, cnt, frame.dest); handled {
			top^ -= 1
			return ok
		}
		tb, ok := alloc_temp_slots(em, cnt)
		if !ok {
			return false
		}
		frame.temp_base = tb
		frame.temp_count = cnt
	}
	if frame.step < cnt {
		i := frame.step
		frame.step += 1
		t, _, ok := hoist_child_or_temp(em, top, base.Core_Id(mod.extra[d.a + 1 + i]))
		if !ok {
			return false
		}
		em.temp_pool[frame.temp_base + i] = t
		return true
	}
	ts := em.temp_pool[frame.temp_base : frame.temp_base + cnt]
	ok := emit_extern_call_body(em, ext_id, ts, frame.dest, mod.types[u32(frame.node_id)])
	em.temp_pool_len = frame.temp_base
	top^ -= 1
	return ok
}

@(private = "file")
emit_handle_scope_enter :: proc(
	em: ^Js_Emitter,
	frame: ^Stmt_Frame,
	d: core_ir.Core_Node_Data,
	bc: u32,
	shape: core_ir.Handler_Shape,
	catches_fail: bool,
) -> bool {
	if shape == .Abortive {
		aid_t := next_temp(em)
		frame.aux_a = aid_t
		if !js_indent(em) || !js_str(em, "const ") || !js_temp_name(em, aid_t) ||
			!js_str(em, " = ++$abortSeq;\n") {
			return false
		}
		for i := u32(0); i < bc; i += 1 {
			cap_loc := core_ir.Local_Id(em.mod.extra[d.a + 2 + i * 2])
			if !js_indent(em) || !js_local_name(em, cap_loc) || !js_str(em, ".$aid = ") ||
				!js_temp_name(em, aid_t) || !js_str(em, ";\n") {
				return false
			}
		}
		if !js_indent(em) || !js_str(em, "try {\n") {
			return false
		}
		em.indent += 1
		return true
	}
	if catches_fail {
		if em.fail_len >= core_ir.MAX_IR_DEPTH {
			em.err = .Max_Depth_Exceeded
			return false
		}
		lbl_id := next_label(em)
		ft := next_temp(em)
		frame.aux_a = lbl_id
		frame.aux_b = ft
		em.fail_stack[em.fail_len] = Active_Fail_Target{
			is_local_catch = true,
			catch_label_id = lbl_id,
			failed_temp_id = ft,
			is_async       = is_cur_fn_async(em),
		}
		em.fail_len += 1
		if !js_indent(em) || !js_str(em, "let ") || !js_temp_name(em, ft) ||
			!js_str(em, " = false;\n") || !js_indent(em) || !js_str(em, "$fh") ||
			!js_u64(em, u64(lbl_id)) || !js_str(em, ": {\n") {
			return false
		}
		em.indent += 1
	}
	return true
}

@(private = "file")
is_direct_fail_call_scope :: proc(
	em: ^Js_Emitter,
	body_id: base.Core_Id,
	shape: core_ir.Handler_Shape,
	catches_fail: bool,
	has_fail_bind: bool,
	ret_fn: base.Func_Id,
) -> bool {
	if shape != .Service || !catches_fail || !has_fail_bind || ret_fn != base.INVALID_FUNC ||
		is_cur_fn_async(em) ||
		(em.has_cur_fn && (em.cur_fn.abi_mode == .Cps || em.cur_fn.abi_mode == .Async_Cps)) {
		return false
	}
	mod := em.mod
	if mod.ops[u32(body_id)] != .Call_Direct {
		return false
	}
	bd := mod.data[u32(body_id)]
	callee := mod.funcs[bd.b]
	if callee.abi_mode != .Fail || (callee.id == em.cur_fn.id && em.cur_fn_self_tco) ||
		(em.cur_fn_in_tco_step && em.fn_is_mutual_tco[u32(callee.id)]) {
		return false
	}
	sum := mod.extra[bd.a] + mod.extra[bd.a + 1]
	for i := u32(0); i < sum; i += 1 {
		if !em.node_simple[mod.extra[bd.a + 2 + i]] {
			return false
		}
	}
	return true
}

@(private = "file")
emit_direct_fail_call_scope :: proc(
	em: ^Js_Emitter,
	body_id: base.Core_Id,
	fail_cap: core_ir.Local_Id,
	fail_hid: base.Handler_Id,
	dest: Emit_Dest,
) -> bool {
	mod := em.mod
	bd := mod.data[u32(body_id)]
	callee := mod.funcs[bd.b]
	sum := mod.extra[bd.a] + mod.extra[bd.a + 1]
	res_t := next_temp(em)
	if !js_indent(em) || !js_str(em, "const ") || !js_temp_name(em, res_t) ||
		!js_str(em, " = ") || !js_fn_name(em, callee.id) || !js_byte(em, '(') {
		return false
	}
	for i := u32(0); i < sum; i += 1 {
		if i > 0 && !js_str(em, ", ") {
			return false
		}
		if !emit_simple_expr(em, base.Core_Id(mod.extra[bd.a + 2 + i])) {
			return false
		}
	}
	if !js_str(em, ");\n") {
		return false
	}
	if dest.kind == .Return {
		if !js_indent(em) || !js_str(em, "if (") || !js_temp_name(em, res_t) ||
			!js_str(em, " !== $FAIL) { return ") || !js_temp_name(em, res_t) ||
			!js_str(em, "; }\n") {
			return false
		}
		return emit_handle_fail_dispatch_body(em, fail_cap, fail_hid, dest)
	}
	if !js_indent(em) || !js_str(em, "if (") || !js_temp_name(em, res_t) ||
		!js_str(em, " === $FAIL) {\n") {
		return false
	}
	em.indent += 1
	if !emit_handle_fail_dispatch_body(em, fail_cap, fail_hid, dest) {
		return false
	}
	em.indent -= 1
	if !js_indent(em) || !js_str(em, "} else {\n") {
		return false
	}
	em.indent += 1
	if !emit_dest_value_temp(em, dest, res_t) {
		return false
	}
	em.indent -= 1
	return js_indent(em) && js_str(em, "}\n")
}

@(private = "file")
stmt_step_handle_scope :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	mod := em.mod
	id := frame.node_id
	d := mod.data[u32(id)]
	body_id := base.Core_Id(mod.extra[d.a])
	bc := mod.extra[d.a + 1]
	ret_fn := base.Func_Id(mod.extra[d.a + 2 + bc * 2])
	shape := core_ir.Handler_Shape(d.b)
	is_ctrl := shape == .One_Shot_Control || shape == .Multi_Shot_Control
	fail_cap, fail_hid, has_fail_bind := find_fail_binding_in_handle_scope(mod, d, bc)
	catches_fail := has_fail_bind || (shape == .Service && (.Fail in mod.eff_flags[u32(body_id)]) &&
		!(.Fail in mod.eff_flags[u32(id)]))
	if is_ctrl && frame.step == 0 {
		pt := next_temp(em)
		frame.aux_a = pt
		frame.aux_b = em.active_ctrl_prompt_t
		em.active_ctrl_prompt_t = pt + 1
		if !js_indent(em) || !js_str(em, "const ") || !js_temp_name(em, pt) ||
			!js_str(em, " = { k: ($v) => $v, cf: null };\n") {
			return false
		}
	}
	for frame.step < bc {
		i := frame.step
		frame.step += 1
		cap_loc := core_ir.Local_Id(mod.extra[d.a + 2 + i * 2])
		if int(u32(cap_loc)) < len(em.local_hdl_skip_bind) && em.local_hdl_skip_bind[u32(cap_loc)] {
			continue
		}
		hdl_expr := base.Core_Id(mod.extra[d.a + 2 + i * 2 + 1])
		return stmt_push(em, top, hdl_expr, Emit_Dest{kind = .Assign_Local, local_id = cap_loc})
	}
	if frame.step == bc {
		if is_direct_fail_call_scope(em, body_id, shape, catches_fail, has_fail_bind, ret_fn) {
			dest := frame.dest
			top^ -= 1
			return emit_direct_fail_call_scope(em, body_id, fail_cap, fail_hid, dest)
		}
		frame.step += 1
		if is_ctrl {
			em.active_ctrl_prompt_t = frame.aux_b
			kbt := next_temp(em)
			frame.aux_c = em.active_ctrl_body_k_t
			em.active_ctrl_body_k_t = kbt + 1
			ret_cap, has_ret_cap := find_ret_fn_cap_loc(mod, d, bc, ret_fn)
			if !emit_ctrl_body_k(em, kbt, frame.aux_a, ret_fn, has_ret_cap, ret_cap) {
				return false
			}
			return stmt_push(em, top, body_id, frame.dest)
		}
		body_dest := frame.dest
		if ret_fn != base.INVALID_FUNC {
			rt := next_temp(em)
			frame.aux_c = rt
			body_dest = Emit_Dest{kind = .Assign_Temp, temp_id = rt}
			if !js_indent(em) || !js_str(em, "let ") || !js_temp_name(em, rt) || !js_str(em, ";\n") {
				return false
			}
		}
		if !emit_handle_scope_enter(em, frame, d, bc, shape, catches_fail) {
			return false
		}
		return stmt_push(em, top, body_id, body_dest)
	}
	ret_cap, has_ret_cap := find_ret_fn_cap_loc(mod, d, bc, ret_fn)
	return stmt_finish_handle_scope(
		em, frame, top, shape, catches_fail, fail_cap, fail_hid, has_fail_bind, ret_fn,
		has_ret_cap, ret_cap,
	)
}

@(private = "package")
find_ret_fn_cap_loc :: proc(
	mod: ^core_ir.Core_Module,
	d: core_ir.Core_Node_Data,
	bc: u32,
	ret_fn: base.Func_Id,
) -> (core_ir.Local_Id, bool) {
	if ret_fn == base.INVALID_FUNC || int(u32(ret_fn)) >= len(mod.funcs) {
		return core_ir.INVALID_LOCAL, false
	}
	rf := mod.funcs[u32(ret_fn)]
	if rf.params_len <= 1 && rf.cap_params_len == 0 {
		return core_ir.INVALID_LOCAL, false
	}
	for i := u32(0); i < bc; i += 1 {
		cap_loc := core_ir.Local_Id(mod.extra[d.a + 2 + i * 2])
		expr := base.Core_Id(mod.extra[d.a + 2 + i * 2 + 1])
		for expr != base.INVALID_CORE && mod.ops[u32(expr)] == .Seq {
			ed := mod.data[u32(expr)]
			cnt := mod.extra[ed.a]
			if cnt == 0 {
				break
			}
			expr = base.Core_Id(mod.extra[ed.a + cnt])
		}
		if expr != base.INVALID_CORE && mod.ops[u32(expr)] == .Handler_New {
			hid := mod.data[u32(expr)].b
			if hid > 0 && int(hid) < len(mod.handlers) && mod.handlers[hid].return_fn == ret_fn {
				return cap_loc, true
			}
		}
	}
	for i := u32(0); i < bc; i += 1 {
		cap_loc := core_ir.Local_Id(mod.extra[d.a + 2 + i * 2])
		if cap_loc != core_ir.INVALID_LOCAL && int(u32(cap_loc)) < len(mod.locals) {
			td := mod.types_table[u32(mod.locals[u32(cap_loc)].type_id)]
			if td.kind == .Handler {
				for h in mod.handlers {
					if h.effect_id == td.handler_effect_id && h.return_fn == ret_fn {
						return cap_loc, true
					}
				}
			}
		}
	}
	return core_ir.INVALID_LOCAL, false
}

@(private = "package")
emit_ctrl_body_k :: proc(
	em: ^Js_Emitter,
	kbt: u32,
	pt: u32,
	ret_fn: base.Func_Id,
	has_ret_cap: bool,
	ret_cap: core_ir.Local_Id,
) -> bool {
	return emit_cps_ret_fn_k(em, true, i32(kbt), true, pt, 0, ret_fn, has_ret_cap, ret_cap)
}

@(private = "file")
emit_handle_abort_catch :: proc(em: ^Js_Emitter, aid_t: u32, dest: Emit_Dest) -> bool {
	em.indent -= 1
	av_t := next_temp(em)
	slot := "$fiber" if is_cur_fn_async(em) else "$abortSlot"
	id_fld := "abortId" if is_cur_fn_async(em) else "id"
	v_fld := "abortV" if is_cur_fn_async(em) else "v"
	if !js_indent(em) || !js_str(em, "} catch ($ex) {\n") {
		return false
	}
	em.indent += 1
	if !js_indent(em) || !js_str(em, "if ($ex === $ABORT && ") || !js_str(em, slot) ||
		!js_byte(em, '.') || !js_str(em, id_fld) || !js_str(em, " === ") ||
		!js_temp_name(em, aid_t) || !js_str(em, ") {\n") {
		return false
	}
	em.indent += 1
	if !js_indent(em) || !js_str(em, "const ") || !js_temp_name(em, av_t) ||
		!js_str(em, " = ") || !js_str(em, slot) || !js_byte(em, '.') || !js_str(em, v_fld) ||
		!js_str(em, "; ") || !js_str(em, slot) || !js_byte(em, '.') || !js_str(em, id_fld) ||
		!js_str(em, " = 0; ") || !js_str(em, slot) || !js_byte(em, '.') || !js_str(em, v_fld) ||
		!js_str(em, " = undefined;\n") || !emit_dest_value_temp(em, dest, av_t) {
		return false
	}
	em.indent -= 1
	if !js_indent(em) || !js_str(em, "} else { throw $ex; }\n") {
		return false
	}
	em.indent -= 1
	return js_indent(em) && js_str(em, "}\n")
}

@(private = "file")
find_inline_fail_clause_root :: proc(
	em: ^Js_Emitter,
	cls_fn: core_ir.Core_Func,
) -> (base.Core_Id, bool) {
	mod := em.mod
	if (cls_fn.abi_mode != .Pure && cls_fn.abi_mode != .Fail) ||
		.Is_Extern in cls_fn.flags ||
		cls_fn.params_len != 1 || cls_fn.cap_params_len != 0 ||
		cls_fn.body == base.INVALID_CORE {
		return base.INVALID_CORE, false
	}
	if em.fn_is_self_tco[u32(cls_fn.id)] || em.fn_is_mutual_tco[u32(cls_fn.id)] {
		return base.INVALID_CORE, false
	}
	body := cls_fn.body
	if em.node_simple[u32(body)] {
		return body, true
	}
	if mod.ops[u32(body)] != .Seq {
		return base.INVALID_CORE, false
	}
	bd := mod.data[u32(body)]
	if bd.b == 0 || int(bd.a + bd.b) > len(mod.extra) {
		return base.INVALID_CORE, false
	}
	for k := u32(0); k + 1 < bd.b; k += 1 {
		st := base.Core_Id(mod.extra[bd.a + k])
		if mod.ops[u32(st)] != .Let_Bind {
			return base.INVALID_CORE, false
		}
		loc := mod.data[u32(st)].a
		if int(loc) >= len(em.local_inline_rhs) || em.local_inline_rhs[loc] == base.INVALID_CORE {
			return base.INVALID_CORE, false
		}
	}
	last := base.Core_Id(mod.extra[bd.a + bd.b - 1])
	if !em.node_simple[u32(last)] {
		return base.INVALID_CORE, false
	}
	return last, true
}

@(private = "file")
find_inline_fail_clause_expr :: proc(
	em: ^Js_Emitter,
	fail_cap: core_ir.Local_Id,
	cls_fn: core_ir.Core_Func,
	wrap_union: bool,
) -> (base.Core_Id, bool, bool) {
	if int(u32(fail_cap)) >= len(em.local_hdl_skip_bind) || !em.local_hdl_skip_bind[u32(fail_cap)] {
		return base.INVALID_CORE, false, false
	}
	expr_id, ok := find_inline_fail_clause_root(em, cls_fn)
	if !ok {
		return base.INVALID_CORE, false, false
	}
	mod := em.mod
	p0 := cls_fn.params_start
	uses_param := false
	em.scan_stack[0] = Scan_Frame{node_id = expr_id, child_idx = 0}
	top: u32 = 1
	nodes: u32 = 0
	for top > 0 {
		fr := &em.scan_stack[top - 1]
		cur := fr.node_id
		if fr.child_idx == 0 {
			nodes += 1
			if nodes > 32 || em.node_suspends[u32(cur)] || node_may_fail_direct(mod, cur) {
				return base.INVALID_CORE, false, false
			}
			op := mod.ops[u32(cur)]
			if op == .Local_Get {
				loc := mod.data[u32(cur)].a
				if loc == p0 {
					uses_param = true
				} else if int(loc) < len(em.local_inline_rhs) &&
					em.local_inline_rhs[loc] != base.INVALID_CORE {
					vf := em.local_inline_rhs[loc]
					tgt := base.Core_Id(mod.extra[mod.data[u32(vf)].a])
					if mod.ops[u32(tgt)] != .Local_Get || mod.data[u32(tgt)].a != p0 {
						return base.INVALID_CORE, false, false
					}
					uses_param = true
				} else {
					return base.INVALID_CORE, false, false
				}
			}
		}
		child, has := get_node_child_at(mod, cur, fr.child_idx)
		if has {
			fr.child_idx += 1
			if child == base.INVALID_CORE || int(u32(child)) >= len(mod.ops) {
				continue
			}
			if top >= core_ir.MAX_IR_DEPTH {
				return base.INVALID_CORE, false, false
			}
			em.scan_stack[top] = Scan_Frame{node_id = child, child_idx = 0}
			top += 1
		} else {
			top -= 1
		}
	}
	if wrap_union && uses_param {
		return base.INVALID_CORE, false, false
	}
	return expr_id, uses_param, true
}

@(private = "file")
emit_fail_clause_dest_assign :: proc(
	em: ^Js_Emitter,
	direct_dest: bool,
	dest: Emit_Dest,
	res_t: u32,
) -> bool {
	if !direct_dest {
		return js_temp_name(em, res_t) && js_str(em, " = ")
	}
	switch dest.kind {
	case .Discard:
		return true
	case .Return:
		return js_str(em, "return ")
	case .Assign_Local:
		return js_local_name(em, dest.local_id) && js_str(em, " = ")
	case .Assign_Temp:
		return js_temp_name(em, dest.temp_id) && js_str(em, " = ")
	}
	unreachable()
}

@(private = "file")
emit_fail_clause_inline_body :: proc(
	em: ^Js_Emitter,
	cls_fn: core_ir.Core_Func,
	expr_id: base.Core_Id,
	uses_param: bool,
	ev_t: u32,
	direct_dest: bool,
	dest: Emit_Dest,
	res_t: u32,
) -> bool {
	p0 := cls_fn.params_start
	assert(p0 > 0 && int(p0) < len(em.local_name_mode))
	if direct_dest && dest.kind == .Discard && em.mod.ops[u32(expr_id)] == .Const_Unit {
		return js_str(em, "}\n")
	}
	if direct_dest && dest.kind == .Return && em.mod.ops[u32(expr_id)] == .Const_Unit {
		return js_str(em, "return; }\n")
	}
	if uses_param {
		if !js_str(em, "const $l") || !js_u64(em, u64(p0)) || !js_str(em, " = ") ||
			!js_temp_name(em, ev_t) || !js_str(em, "; ") {
			return false
		}
	}
	if !emit_fail_clause_dest_assign(em, direct_dest, dest, res_t) {
		return false
	}
	prev_mode := em.local_name_mode[p0]
	if uses_param {
		em.local_name_mode[p0] = 3
	}
	ok := emit_simple_expr(em, expr_id)
	if uses_param {
		em.local_name_mode[p0] = prev_mode
	}
	return ok && js_str(em, "; }\n")
}

@(private = "file")
emit_fail_clause_call :: proc(
	em: ^Js_Emitter,
	fail_cap: core_ir.Local_Id,
	ci: u32,
	cls_fn: core_ir.Core_Func,
	direct_dest: bool,
	dest: Emit_Dest,
	res_t: u32,
	ek_t: u32,
	ev_t: u32,
	wrap_union: bool,
	has_cond: bool,
) -> bool {
	if has_cond && !js_str(em, ") ") {
		return false
	}
	err_clear := "$fiber.errK = 0; $fiber.errV = undefined; " if is_cur_fn_async(em) else
		"$err.k = 0; $err.v = undefined; "
	if !js_str(em, "{ ") || !js_str(em, err_clear) {
		return false
	}
	if expr_id, uses_param, can_inline := find_inline_fail_clause_expr(
		em, fail_cap, cls_fn, wrap_union,
	); can_inline {
		return emit_fail_clause_inline_body(
			em, cls_fn, expr_id, uses_param, ev_t, direct_dest, dest, res_t,
		)
	}
	is_as := cls_fn.abi_mode == .Async || cls_fn.abi_mode == .Async_Fail
	if !emit_fail_clause_dest_assign(em, direct_dest, dest, res_t) {
		return false
	}
	if is_as && !js_str(em, "await ") {
		return false
	}
	if int(u32(fail_cap)) < len(em.local_hdl_skip_bind) && em.local_hdl_skip_bind[u32(fail_cap)] {
		if !js_fn_name(em, cls_fn.id) || !js_byte(em, '(') {
			return false
		}
	} else if !js_local_name(em, fail_cap) || !js_str(em, ".cl") || !js_u64(em, u64(ci)) ||
		!js_byte(em, '(') {
		return false
	}
	if is_as && !js_str(em, "$fiber, ") {
		return false
	}
	if wrap_union {
		if !js_str(em, "{ $etag: ") || !js_temp_name(em, ek_t) || !js_str(em, ", $ev: ") ||
			!js_temp_name(em, ev_t) || !js_str(em, " }") {
			return false
		}
	} else if !js_temp_name(em, ev_t) {
		return false
	}
	return js_str(em, "); }\n")
}

@(private = "package")
emit_fail_clause_cond :: proc(
	em: ^Js_Emitter,
	cls: core_ir.Core_Handler_Clause,
	p0_ty: base.Type_Id,
	td: core_ir.Core_Type_Desc,
	ek_t: u32,
	ev_t: u32,
	catch_all_pass: bool,
) -> (bool, bool) {
	if !catch_all_pass {
		if !js_temp_name(em, ek_t) || !js_str(em, " === ") || !js_u64(em, u64(p0_ty)) {
			return false, false
		}
		if td.kind == .Variant {
			layout, _ := get_variant_layout(em.mod, td)
			if layout == .Struct_Plain {
				return true, true
			}
			if layout == .Enum_Int {
				if !js_str(em, " && ") || !js_temp_name(em, ev_t) || !js_str(em, " === ") ||
					!js_u64(em, u64(cls.op_index)) {
					return false, false
				}
			} else if !js_str(em, " && ") || !js_temp_name(em, ev_t) ||
				!js_str(em, ".$tag === ") || !js_u64(em, u64(cls.op_index)) {
				return false, false
			}
		}
		return true, true
	}
	if td.kind != .Error_Union && td.kind != .Poly_Var && p0_ty != base.INVALID_TYPE {
		if !js_temp_name(em, ek_t) || !js_str(em, " === ") || !js_u64(em, u64(p0_ty)) {
			return false, false
		}
		return true, true
	}
	return false, true
}

@(private = "file")
emit_fail_clause_dispatch_pass :: proc(
	em: ^Js_Emitter,
	fail_cap: core_ir.Local_Id,
	hdl: core_ir.Core_Handler_Desc,
	direct_dest: bool,
	dest: Emit_Dest,
	ek_t: u32,
	ev_t: u32,
	res_t: u32,
	catch_all_pass: bool,
	emitted_any: ^bool,
	emitted_uncond: ^bool,
) -> bool {
	mod := em.mod
	for ci := u32(0); ci < u32(hdl.clauses_len); ci += 1 {
		if emitted_uncond^ {
			break
		}
		cls := mod.handler_clauses[hdl.clauses_start + ci]
		cls_fn := mod.funcs[u32(cls.clause_fn)]
		p0_ty := mod.locals[cls_fn.params_start].type_id if cls_fn.params_len > 0 else base.INVALID_TYPE
		real_ty := unwrap_distinct_type(mod, p0_ty)
		td := core_ir.Core_Type_Desc{kind = .Poly_Var}
		if u32(real_ty) > 0 {
			td = mod.types_table[u32(real_ty)]
		}
		is_ca := cls.op_index == 0xffff || td.kind == .Error_Union || td.kind == .Poly_Var ||
			p0_ty == base.INVALID_TYPE
		if is_ca != catch_all_pass {
			continue
		}
		uncond := catch_all_pass &&
			(td.kind == .Error_Union || td.kind == .Poly_Var || p0_ty == base.INVALID_TYPE)
		if !js_indent(em) {
			return false
		}
		if uncond {
			if emitted_any^ && !js_str(em, "else ") {
				return false
			}
			emitted_uncond^ = true
		} else {
			if !js_str(em, "else if (" if emitted_any^ else "if (") {
				return false
			}
			_, ok := emit_fail_clause_cond(em, cls, p0_ty, td, ek_t, ev_t, catch_all_pass)
			if !ok {
				return false
			}
		}
		emitted_any^ = true
		if !emit_fail_clause_call(
			em, fail_cap, ci, cls_fn, direct_dest, dest, res_t, ek_t, ev_t,
			td.kind == .Error_Union, !uncond,
		) {
			return false
		}
	}
	return true
}

@(private = "file")
node_may_fail_direct :: proc(mod: ^core_ir.Core_Module, id: base.Core_Id) -> bool {
	idx := u32(id)
	op := mod.ops[idx]
	if .May_Touch_Sync_Fail in mod.flags[idx] || .Fail in mod.eff_flags[idx] ||
		.Async in mod.eff_flags[idx] {
		return true
	}
	if op == .Perform_Fail || op == .Call_Indirect || op == .Dict_Call ||
		op == .Perform_Service || op == .Call_Extern || op == .Perform_Control ||
		op == .Async_Prim || op == .Handle_Scope {
		return true
	}
	if op == .Call_Direct {
		cid := mod.data[idx].b
		if cid == 0 || int(cid) >= len(mod.funcs) || mod.funcs[cid].abi_mode != .Pure {
			return true
		}
	}
	return false
}

@(private = "file")
fail_clause_fn_may_fail :: proc(em: ^Js_Emitter, cls_fn: core_ir.Core_Func) -> bool {
	if cls_fn.abi_mode == .Pure {
		return false
	}
	if cls_fn.abi_mode == .Async || cls_fn.abi_mode == .Async_Fail ||
		cls_fn.body == base.INVALID_CORE {
		return true
	}
	mod := em.mod
	em.scan_stack[0] = Scan_Frame{node_id = cls_fn.body, child_idx = 0}
	top: u32 = 1
	for top > 0 {
		fr := &em.scan_stack[top - 1]
		cur := fr.node_id
		if fr.child_idx == 0 && node_may_fail_direct(mod, cur) {
			return true
		}
		child, has := get_node_child_at(mod, cur, fr.child_idx)
		if has {
			fr.child_idx += 1
			if child == base.INVALID_CORE || int(u32(child)) >= len(mod.ops) {
				continue
			}
			if top >= core_ir.MAX_IR_DEPTH {
				return true
			}
			em.scan_stack[top] = Scan_Frame{node_id = child, child_idx = 0}
			top += 1
		} else {
			top -= 1
		}
	}
	return false
}

@(private = "file")
emit_handle_fail_dispatch_body :: proc(
	em: ^Js_Emitter,
	fail_cap: core_ir.Local_Id,
	fail_hid: base.Handler_Id,
	dest: Emit_Dest,
) -> bool {
	as_mode := is_cur_fn_async(em)
	ek_t := next_temp(em)
	ev_t := next_temp(em)
	if as_mode {
		if !js_indent(em) || !js_str(em, "if ($fiber.errK === $CANCEL) { ") ||
			!emit_fail_propagate(em, false) || !js_str(em, " }\n") || !js_indent(em) ||
			!js_str(em, "const ") || !js_temp_name(em, ek_t) || !js_str(em, " = $fiber.errK, ") ||
			!js_temp_name(em, ev_t) || !js_str(em, " = $fiber.errV;\n") {
			return false
		}
	} else if !js_indent(em) || !js_str(em, "const ") || !js_temp_name(em, ek_t) ||
		!js_str(em, " = $err.k, ") || !js_temp_name(em, ev_t) || !js_str(em, " = $err.v;\n") {
		return false
	}
	hdl := em.mod.handlers[u32(fail_hid)]
	any_fail := false
	any_async := false
	for ci := u32(0); ci < u32(hdl.clauses_len); ci += 1 {
		cls_fn := em.mod.funcs[u32(em.mod.handler_clauses[hdl.clauses_start + ci].clause_fn)]
		if cls_fn.abi_mode == .Async || cls_fn.abi_mode == .Async_Fail {
			any_async = true
		}
		if fail_clause_fn_may_fail(em, cls_fn) {
			any_fail = true
		}
	}
	direct_dest := !any_fail && !is_cur_fn_cps(em)
	r_t: u32 = 0
	if !direct_dest {
		r_t = next_temp(em)
		if !js_indent(em) || !js_str(em, "let ") || !js_temp_name(em, r_t) || !js_str(em, ";\n") {
			return false
		}
	}
	emitted_any := false
	emitted_uncond := false
	if !emit_fail_clause_dispatch_pass(
		em, fail_cap, hdl, direct_dest, dest, ek_t, ev_t, r_t, false, &emitted_any, &emitted_uncond,
	) || !emit_fail_clause_dispatch_pass(
		em, fail_cap, hdl, direct_dest, dest, ek_t, ev_t, r_t, true, &emitted_any, &emitted_uncond,
	) {
		return false
	}
	if !emitted_uncond {
		if !js_indent(em) || (emitted_any && !js_str(em, "else ")) || !js_str(em, "{ ") ||
			!emit_fail_propagate(em, false) || !js_str(em, " }\n") {
			return false
		}
	}
	if direct_dest {
		return true
	}
	if any_fail && !emit_await_check(em, r_t, as_mode && any_async, false) {
		return false
	}
	return emit_dest_value_temp(em, dest, r_t)
}

@(private = "file")
emit_ret_fn_call_with_abi :: proc(
	em: ^Js_Emitter,
	ret_fn: base.Func_Id,
	has_ret_cap: bool,
	ret_cap: core_ir.Local_Id,
	rt: u32,
	dest: Emit_Dest,
) -> bool {
	rf := em.mod.funcs[u32(ret_fn)]
	rabi := effective_fn_abi(em, rf)
	arg := [1]u32{rt}
	if !has_ret_cap {
		return emit_call_with_abi(em, ret_fn, false, 0, 0, rabi, arg[:], dest)
	}
	caller_async := is_cur_fn_async(em)
	callee_async := rabi == .Async || rabi == .Async_Fail || rabi == .Async_Cps
	callee_cps := rabi == .Cps || rabi == .Async_Cps
	cps_as_async := rabi == .Cps && caller_async
	res_t := next_temp(em)
	if !js_indent(em) || !js_str(em, "const ") || !js_temp_name(em, res_t) || !js_str(em, " = ") ||
		((callee_async || cps_as_async) && !js_str(em, "await ")) ||
		(rabi == .Cps && !cps_as_async && !js_str(em, "$run(() => ")) ||
		((rabi == .Async_Cps || cps_as_async) && !js_str(em, "$runAsync($fiber, () => ")) ||
		!js_local_name(em, ret_cap) || !js_str(em, ".$val(") ||
		(callee_async && !js_str(em, "$fiber, ")) || !js_temp_name(em, rt) ||
		(callee_cps && !js_str(em, ", ($v) => $v, null, 0")) || !js_byte(em, ')') ||
		(callee_cps && !js_byte(em, ')')) || !js_str(em, ";\n") {
		return false
	}
	if rabi == .Fail || callee_async || cps_as_async ||
		(!em.sync_fail_elided && rabi == .Cps && .Fail in rf.effect_flags) {
		bridge := caller_async && (rabi == .Fail || (!em.sync_fail_elided && rabi == .Cps))
		if !emit_await_check(em, res_t, (callee_async || cps_as_async) && caller_async, bridge) {
			return false
		}
	}
	return emit_dest_value_temp(em, dest, res_t)
}

@(private = "file")
emit_handle_fail_catch :: proc(
	em: ^Js_Emitter,
	fail_t: u32,
	fail_cap: core_ir.Local_Id,
	fail_hid: base.Handler_Id,
	has_fail_bind: bool,
	dest: Emit_Dest,
	ret_fn: base.Func_Id,
	has_ret_cap: bool,
	ret_cap: core_ir.Local_Id,
	rt: u32,
) -> bool {
	em.fail_len -= 1
	em.indent -= 1
	if !js_indent(em) || !js_str(em, "}\n") || !js_indent(em) || !js_str(em, "if (") ||
		!js_temp_name(em, fail_t) || !js_str(em, ") {\n") {
		return false
	}
	em.indent += 1
	if has_fail_bind {
		if !emit_handle_fail_dispatch_body(em, fail_cap, fail_hid, dest) {
			return false
		}
	} else {
		if is_cur_fn_async(em) {
			if !js_indent(em) || !js_str(em, "if ($fiber.errK === $CANCEL) { ") ||
				!emit_fail_propagate(em, false) || !js_str(em, " }\n") || !js_indent(em) ||
				!js_str(em, "$fiber.errK = 0; $fiber.errV = undefined;\n") {
				return false
			}
		} else if !js_indent(em) || !js_str(em, "$err.k = 0; $err.v = undefined;\n") {
			return false
		}
		if !emit_dest_undef(em, dest) {
			return false
		}
	}
	em.indent -= 1
	if ret_fn != base.INVALID_FUNC {
		if !js_indent(em) || !js_str(em, "} else {\n") {
			return false
		}
		em.indent += 1
		if !emit_ret_fn_call_with_abi(em, ret_fn, has_ret_cap, ret_cap, rt, dest) {
			return false
		}
		em.indent -= 1
	}
	return js_indent(em) && js_str(em, "}\n")
}

@(private = "file")
stmt_finish_handle_scope :: proc(
	em: ^Js_Emitter,
	frame: ^Stmt_Frame,
	top: ^u32,
	shape: core_ir.Handler_Shape,
	catches_fail: bool,
	fail_cap: core_ir.Local_Id,
	fail_hid: base.Handler_Id,
	has_fail_bind: bool,
	ret_fn: base.Func_Id,
	has_ret_cap: bool,
	ret_cap: core_ir.Local_Id,
) -> bool {
	if shape == .One_Shot_Control || shape == .Multi_Shot_Control {
		em.active_ctrl_body_k_t = frame.aux_c
		top^ -= 1
		return true
	}
	if shape == .Abortive {
		if !emit_handle_abort_catch(em, frame.aux_a, frame.dest) {
			return false
		}
	} else if catches_fail {
		if !emit_handle_fail_catch(
			em, frame.aux_b, fail_cap, fail_hid, has_fail_bind, frame.dest,
			ret_fn, has_ret_cap, ret_cap, frame.aux_c,
		) {
			return false
		}
	}
	dest := frame.dest
	rt := frame.aux_c
	top^ -= 1
	if !catches_fail && ret_fn != base.INVALID_FUNC {
		return emit_ret_fn_call_with_abi(em, ret_fn, has_ret_cap, ret_cap, rt, dest)
	}
	return true
}

@(private = "file")
stmt_step_perform_fail :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	d := em.mod.data[u32(frame.node_id)]
	val_id := base.Core_Id(d.a)
	err_ty := unwrap_distinct_type(em.mod, base.Type_Id(d.b))
	is_eu := u32(err_ty) > 0 && int(u32(err_ty)) < len(em.mod.types_table) &&
		em.mod.types_table[u32(err_ty)].kind == .Error_Union
	k_lhs := "$fiber.errK = " if is_cur_fn_async(em) else "$err.k = "
	v_lhs := "$fiber.errV = " if is_cur_fn_async(em) else "$err.v = "
	if frame.step == 0 {
		if !is_eu && em.node_simple[u32(val_id)] {
			top^ -= 1
			return js_indent(em) && js_str(em, v_lhs) && emit_simple_expr(em, val_id) &&
				js_str(em, "; ") && js_str(em, k_lhs) && js_u64(em, u64(d.b)) &&
				js_str(em, "; ") && emit_fail_propagate(em, false) && js_nl(em)
		}
		t, pushed, ok := hoist_child_or_temp(em, top, val_id)
		if !ok {
			return false
		}
		frame.aux_a = t
		frame.step = 1
		if pushed {
			return true
		}
	}
	top^ -= 1
	if is_eu {
		return js_indent(em) && js_str(em, k_lhs) && js_temp_name(em, frame.aux_a) &&
			js_str(em, ".$etag; ") && js_str(em, v_lhs) && js_temp_name(em, frame.aux_a) &&
			js_str(em, ".$ev; ") && emit_fail_propagate(em, false) && js_nl(em)
	}
	return js_indent(em) && js_str(em, k_lhs) && js_u64(em, u64(d.b)) && js_str(em, "; ") &&
		js_str(em, v_lhs) && js_temp_name(em, frame.aux_a) && js_str(em, "; ") &&
		emit_fail_propagate(em, false) && js_nl(em)
}

@(private = "file")
stmt_step_resume_cont :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	d := em.mod.data[u32(frame.node_id)]
	if frame.step == 0 {
		t, pushed, ok := hoist_child_or_temp(em, top, base.Core_Id(d.b))
		if !ok {
			return false
		}
		frame.aux_a = t
		frame.step = 1
		if pushed {
			return true
		}
	}
	res_t := next_temp(em)
	dest := frame.dest
	top^ -= 1
	return js_indent(em) && js_str(em, "const ") && js_temp_name(em, res_t) &&
		js_str(em, " = ") && js_local_name(em, core_ir.Local_Id(d.a)) && js_byte(em, '(') &&
		js_temp_name(em, frame.aux_a) && js_str(em, ", $k, $cf, $d + 1);\n") &&
		emit_dest_value_temp(em, dest, res_t)
}

@(private = "file")
stmt_step_perform_and_resume :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	mod := em.mod
	id := frame.node_id
	op := mod.ops[u32(id)]
	if op == .Perform_Fail {
		return stmt_step_perform_fail(em, frame, top)
	}
	if op == .Resume_Cont {
		return stmt_step_resume_cont(em, frame, top)
	}
	d := mod.data[u32(id)]
	cap_loc := core_ir.Local_Id(mod.extra[d.a])
	cnt := mod.extra[d.a + 1]
	if frame.step == 0 {
		tb, ok := alloc_temp_slots(em, cnt)
		if !ok {
			return false
		}
		frame.temp_base = tb
		frame.temp_count = cnt
	}
	if frame.step < cnt {
		i := frame.step
		frame.step += 1
		t, _, ok := hoist_child_or_temp(em, top, base.Core_Id(mod.extra[d.a + 2 + i]))
		if !ok {
			return false
		}
		em.temp_pool[frame.temp_base + i] = t
		return true
	}
	ts := em.temp_pool[frame.temp_base : frame.temp_base + cnt]
	ok := emit_perform_body(em, id, op, cap_loc, d.b, ts, frame.dest)
	em.temp_pool_len = frame.temp_base
	top^ -= 1
	return ok
}

@(private = "package")
emit_devirt_service_args :: proc(
	em: ^Js_Emitter,
	ts: []u32,
	extra_off: u32,
	in_cap: bool,
	has_prev: bool,
) -> bool {
	mod := em.mod
	scnt := mod.extra[extra_off] if extra_off != 0 else 0
	prev := has_prev
	if !in_cap && scnt > 0 {
		for i := u32(0); i < scnt; i += 1 {
			if prev && !js_str(em, ", ") {
				return false
			}
			prev = true
			arg := base.Core_Id(mod.extra[extra_off + 1 + i])
			if !js_local_name(em, core_ir.Local_Id(mod.data[u32(arg)].a)) {
				return false
			}
		}
	}
	if len(ts) > 0 {
		if prev && !js_str(em, ", ") {
			return false
		}
		prev = true
		if !emit_temp_list_args(em, ts) {
			return false
		}
	}
	if in_cap && scnt > 0 {
		for i := u32(0); i < scnt; i += 1 {
			if prev && !js_str(em, ", ") {
				return false
			}
			prev = true
			arg := base.Core_Id(mod.extra[extra_off + 1 + i])
			if !js_local_name(em, core_ir.Local_Id(mod.data[u32(arg)].a)) {
				return false
			}
		}
	}
	return true
}

@(private = "file")
emit_perform_service_body :: proc(
	em: ^Js_Emitter,
	id: base.Core_Id,
	cap_loc: core_ir.Local_Id,
	op_idx: u32,
	ts: []u32,
	dest: Emit_Dest,
) -> bool {
	cls_fn_id, extra_off, in_cap, devirt := find_devirt_service_clause(em, id, cap_loc, op_idx)
	res_t := next_temp(em)
	if !devirt {
		if em.counters != nil {
			em.counters.unspecialized_handler_calls += 1
		}
		abi := effective_node_abi(em, id)
		is_as := abi == .Async || abi == .Async_Fail
		if !js_indent(em) || !js_str(em, "const ") || !js_temp_name(em, res_t) ||
			!js_str(em, " = ") || (is_as && !js_str(em, "await ")) ||
			!js_local_name(em, cap_loc) || !js_str(em, ".op") || !js_u64(em, u64(op_idx)) ||
			!js_byte(em, '(') {
			return false
		}
		if is_as && (!js_str(em, "$fiber") || (len(ts) > 0 && !js_str(em, ", "))) {
			return false
		}
		if !emit_temp_list_args(em, ts) || !js_str(em, ");\n") {
			return false
		}
		if abi == .Fail || abi == .Async || abi == .Async_Fail {
			bridge := is_cur_fn_async(em) && abi == .Fail
			if !emit_await_check(em, res_t, is_as && is_cur_fn_async(em), bridge) {
				return false
			}
		}
		return emit_dest_value_temp(em, dest, res_t)
	}
	if em.counters != nil {
		em.counters.specialized_handler_calls += 1
	}
	cls_fn := em.mod.funcs[u32(cls_fn_id)]
	cls_as := cls_fn.abi_mode == .Async || cls_fn.abi_mode == .Async_Fail
	if !js_indent(em) || !js_str(em, "const ") || !js_temp_name(em, res_t) || !js_str(em, " = ") ||
		(cls_as && !js_str(em, "await ")) || !js_fn_name(em, cls_fn_id) || !js_byte(em, '(') {
		return false
	}
	if cls_as && !js_str(em, "$fiber") {
		return false
	}
	if !emit_devirt_service_args(em, ts, extra_off, in_cap, cls_as) || !js_str(em, ");\n") {
		return false
	}
	cls_abi := effective_fn_abi(em, cls_fn)
	if cls_abi == .Fail || cls_abi == .Async || cls_abi == .Async_Fail {
		bridge := is_cur_fn_async(em) && cls_abi == .Fail
		if !emit_await_check(em, res_t, cls_as && is_cur_fn_async(em), bridge) {
			return false
		}
	}
	return emit_dest_value_temp(em, dest, res_t)
}

@(private = "package")
emit_perform_body :: proc(
	em: ^Js_Emitter,
	id: base.Core_Id,
	op: core_ir.Core_Op,
	cap_loc: core_ir.Local_Id,
	op_idx: u32,
	ts: []u32,
	dest: Emit_Dest,
) -> bool {
	if op == .Perform_Service {
		return emit_perform_service_body(em, id, cap_loc, op_idx, ts, dest)
	}
	is_resumable := .One_Shot in em.mod.eff_flags[u32(id)] ||
		.Multi_Shot in em.mod.eff_flags[u32(id)]
	if is_resumable {
		res_t := next_temp(em)
		return js_indent(em) && js_str(em, "const ") && js_temp_name(em, res_t) &&
			js_str(em, " = ") && js_local_name(em, cap_loc) && js_str(em, ".op") &&
			js_u64(em, u64(op_idx)) && js_byte(em, '(') && emit_temp_list_args(em, ts) &&
			(js_str(em, ", ") if len(ts) > 0 else true) &&
			js_str(em, "$k, $cf, $d + 1);\n") && emit_dest_value_temp(em, dest, res_t)
	}
	slot := "$fiber" if is_cur_fn_async(em) else "$abortSlot"
	id_fld := "abortId" if is_cur_fn_async(em) else "id"
	v_fld := "abortV" if is_cur_fn_async(em) else "v"
	if !js_indent(em) || !js_str(em, slot) || !js_byte(em, '.') || !js_str(em, id_fld) ||
		!js_str(em, " = ") || !js_local_name(em, cap_loc) || !js_str(em, ".$aid; ") ||
		!js_str(em, slot) || !js_byte(em, '.') || !js_str(em, v_fld) || !js_str(em, " = ") {
		return false
	}
	if len(ts) > 0 {
		if !js_temp_name(em, ts[0]) {
			return false
		}
	} else if !js_str(em, "undefined") {
		return false
	}
	return js_str(em, "; throw $ABORT;\n")
}

@(private = "package")
get_async_prim_js_info :: proc(kind: core_ir.Async_Prim_Kind) -> (string, bool, bool) {
	switch kind {
	case .Scope:
		return "$aSc", true, true
	case .Spawn:
		return "$aSp", false, true
	case .Join:
		return "$aJn", true, true
	case .Cancel:
		return "$aCn", false, false
	case .Status:
		return "$aSt", false, false
	case .All_List:
		return "$aAl", true, true
	case .All_Record:
		return "$aAr", true, true
	case .Race:
		return "$aRc", true, true
	case .Timeout:
		return "$aTo", true, true
	case .Retry:
		return "$aRt", true, true
	case .Parallel:
		return "$aPr", true, true
	case .Sleep:
		return "$aSl", true, true
	case .Now:
		return "$aNw", false, true
	case .Yield:
		return "$aYd", true, true
	case .Sem_New:
		return "$sNw", false, false
	case .Sem_Hold:
		return "$sHd", true, true
	case .Chan_New, .Chan_Bounded:
		return "$cNw", false, false
	case .Chan_Send:
		return "$cSd", true, true
	case .Chan_Recv:
		return "$cTk", true, true
	case .Chan_Close:
		return "$cCl", false, false
	case .Signal:
		return "$aSg", false, true
	case .On_Cancel:
		return "$aOc", false, true
	}
	unreachable()
}

@(private = "file")
stmt_step_async_prim :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	mod := em.mod
	d := mod.data[u32(frame.node_id)]
	cnt := mod.extra[d.a]
	if frame.step == 0 {
		tb, ok := alloc_temp_slots(em, cnt)
		if !ok {
			return false
		}
		frame.temp_base = tb
		frame.temp_count = cnt
	}
	if frame.step < cnt {
		i := frame.step
		frame.step += 1
		t, _, ok := hoist_child_or_temp(em, top, base.Core_Id(mod.extra[d.a + 1 + i]))
		if !ok {
			return false
		}
		em.temp_pool[frame.temp_base + i] = t
		return true
	}
	ts := em.temp_pool[frame.temp_base : frame.temp_base + cnt]
	kind := core_ir.Async_Prim_Kind(d.b)
	fn_nm, is_await, needs_fiber := get_async_prim_js_info(kind)
	is_crecv := kind == .Chan_Recv
	res_t := next_temp(em)
	if !js_indent(em) || !js_str(em, "const ") || !js_temp_name(em, res_t) || !js_str(em, " = ") {
		return false
	}
	if is_crecv && !js_str(em, "$cCm($fiber, ") {
		return false
	}
	if is_await && !js_str(em, "await ") {
		return false
	}
	if !js_str(em, fn_nm) || !js_byte(em, '(') {
		return false
	}
	if needs_fiber {
		if !js_str(em, "$fiber") || (len(ts) > 0 && !js_str(em, ", ")) {
			return false
		}
	}
	if !emit_temp_list_args(em, ts) || !js_str(em, "));\n" if is_crecv else ");\n") {
		return false
	}
	if is_await && !emit_await_check(em, res_t, !is_crecv && is_cur_fn_async(em), false) {
		return false
	}
	em.temp_pool_len = frame.temp_base
	dest := frame.dest
	top^ -= 1
	return emit_dest_value_temp(em, dest, res_t)
}

@(private = "file")
stmt_step_short_circuit :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	mod := em.mod
	d := mod.data[u32(frame.node_id)]
	lhs_id := base.Core_Id(mod.extra[d.a])
	rhs_id := base.Core_Id(mod.extra[d.a + 1])
	is_and := core_ir.Core_Bin_Op(d.b) == .And_Bool
	if frame.step == 0 {
		t := next_temp(em)
		frame.aux_a = t
		frame.step = 1
		if em.node_simple[u32(lhs_id)] {
			if !js_indent(em) || !js_str(em, "let ") || !js_temp_name(em, t) ||
				!js_str(em, " = ") || !emit_simple_expr(em, lhs_id) || !js_str(em, ";\n") {
				return false
			}
		} else {
			if !js_indent(em) || !js_str(em, "let ") || !js_temp_name(em, t) || !js_str(em, ";\n") {
				return false
			}
			return stmt_push(em, top, lhs_id, Emit_Dest{kind = .Assign_Temp, temp_id = t})
		}
	}
	if frame.step == 1 {
		frame.step = 2
		if !js_indent(em) || !js_str(em, "if (" if is_and else "if (!") ||
			!js_temp_name(em, frame.aux_a) || !js_str(em, ") {\n") {
			return false
		}
		em.indent += 1
		rhs_dest := Emit_Dest{kind = .Discard} if frame.dest.kind == .Discard else
			Emit_Dest{kind = .Assign_Temp, temp_id = frame.aux_a}
		return stmt_push(em, top, rhs_id, rhs_dest)
	}
	em.indent -= 1
	dest := frame.dest
	res_t := frame.aux_a
	top^ -= 1
	return js_indent(em) && js_str(em, "}\n") && emit_dest_value_temp(em, dest, res_t)
}

@(private = "file")
stmt_dispatch_frame :: proc(em: ^Js_Emitter, frame: ^Stmt_Frame, top: ^u32) -> bool {
	id := frame.node_id
	switch em.mod.ops[u32(id)] {
	case .Seq, .Let_Bind, .Local_Set:
		return stmt_step_seq_bind_set(em, frame, top)
	case .If_Branch:
		return stmt_step_if_branch(em, frame, top)
	case .Switch_Tag, .Switch_Int, .Switch_Str:
		return stmt_step_switch(em, frame, top)
	case .Loop_While:
		return stmt_step_loop_while(em, frame, top)
	case .Loop_For_Range:
		return stmt_step_loop_for_range(em, frame, top)
	case .Loop_For_Each:
		return stmt_step_loop_for_each(em, frame, top)
	case .Loop_Infinite, .Break_Loop, .Continue_Loop, .Return_Val, .Labeled_Block, .Labeled_Break:
		return stmt_step_ctrl_jumps(em, frame, top)
	case .Try_Finally:
		return stmt_step_try_finally(em, frame, top)
	case .Drop_Affine, .Defect_Trap, .Print_Val:
		return stmt_step_drop_defect_print(em, frame, top)
	case .Assert_Cond, .Assert_Eq:
		return stmt_step_asserts(em, frame, top)
	case .Record_Update:
		return stmt_step_record_update(em, frame, top)
	case .List_Set, .Ref_Set:
		return stmt_step_list_set_and_ref_set(em, frame, top)
	case .Variant_Field_Set:
		return stmt_step_variant_field_set(em, frame, top)
	case .Closure_New, .Handler_New:
		return stmt_step_closure_and_handler(em, frame, top)
	case .Call_Direct:
		return stmt_step_call_direct(em, frame, top)
	case .Call_Indirect, .Dict_Call:
		return stmt_step_call_indirect_dict(em, frame, top)
	case .Call_Extern:
		return stmt_step_call_extern(em, frame, top)
	case .Handle_Scope:
		return stmt_step_handle_scope(em, frame, top)
	case .Perform_Service, .Perform_Fail, .Perform_Control, .Resume_Cont:
		return stmt_step_perform_and_resume(em, frame, top)
	case .Async_Prim:
		return stmt_step_async_prim(em, frame, top)
	case .Binary_Op:
		bop := core_ir.Core_Bin_Op(em.mod.data[u32(id)].b)
		if bop == .And_Bool || bop == .Or_Bool {
			return stmt_step_short_circuit(em, frame, top)
		}
		return stmt_step_hoisted_expr(em, frame, top)
	case .Unary_Op, .String_Concat, .String_Format, .Show_Value, .Eq_Value,
		.Compare_Value, .Record_New, .Record_Get, .Record_Extend, .Record_Restrict, .Tuple_New,
		.Tuple_Get, .Variant_New, .Variant_Tag, .Variant_Field, .Option_Some, .Option_Is_Some,
		.Option_Unwrap, .List_New, .List_Get, .List_Len, .List_Concat, .List_Slice, .List_Op,
		.Vector_Op, .Map_New, .Map_Get, .Map_Set, .Map_Op, .String_Op, .Bytes_Op, .Ref_New,
		.Ref_Get, .Range_New, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag:
		return stmt_step_hoisted_expr(em, frame, top)
	case .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String, .Const_Bytes,
		.Local_Get, .Global_Ref, .Fn_Ref, .Option_None, .Dict_Make:
		d := frame.dest
		top^ -= 1
		return emit_simple_into_dest(em, id, d)
	case .Invalid:
		unreachable()
	}
	unreachable()
}

@(private = "package")
emit_stmt_tree :: proc(em: ^Js_Emitter, root: base.Core_Id, dest: Emit_Dest) -> bool {
	if root == base.INVALID_CORE {
		return emit_dest_undef(em, dest)
	}
	top: u32 = 0
	if !stmt_push(em, &top, root, dest) {
		return false
	}
	for top > 0 {
		frame := &em.stmt_stack[top - 1]
		id := frame.node_id
		op := em.mod.ops[u32(id)]
		if frame.step == 0 {
			sm_record_origin(&em.sm, em.mod.origins[u32(id)])
			if em.node_simple[u32(id)] && op != .If_Branch {
				d := frame.dest
				top -= 1
				if !emit_simple_into_dest(em, id, d) {
					return false
				}
				continue
			}
		}
		if !stmt_dispatch_frame(em, frame, &top) {
			return false
		}
	}
	return true
}

@(private = "file")
sm_record_decl_span :: proc(em: ^Js_Emitter, body_id: base.Core_Id, span: base.Byte_Span) {
	if body_id != base.INVALID_CORE && u32(body_id) < u32(len(em.mod.origins)) {
		sm_record_origin(&em.sm, core_ir.Core_Origin{
			module_id = em.mod.origins[u32(body_id)].module_id, span = span,
		})
	} else {
		sm_record_span(&em.sm, span)
	}
}

@(private = "package")
emit_all_globals :: proc(em: ^Js_Emitter) -> bool {
	mod := em.mod
	for i := 1; i < len(mod.globals); i += 1 {
		glb := mod.globals[i]
		em.has_cur_fn = false
		em.cur_fn = {}
		em.indent = 0
		sm_record_decl_span(em, glb.init, glb.span)
		direct_export := em.global_is_exported[i] && !em.global_needs_wrapper[i]
		if direct_export && !js_str(em, "export ") {
			return false
		}
		if !js_str(em, "const ") || !js_global_name(em, glb.id) || !js_str(em, " = ") {
			return false
		}
		if glb.init != base.INVALID_CORE && em.node_simple[u32(glb.init)] {
			is_ext := mod.ops[u32(glb.init)] == .Call_Extern
			if !is_ext && !js_str(em, "/*#__PURE__*/ ") {
				return false
			}
			if !emit_simple_expr(em, glb.init) || !js_str(em, ";\n") {
				return false
			}
		} else {
			if !js_str(em, "(() => {\n") {
				return false
			}
			em.indent = 1
			if !emit_stmt_tree(em, glb.init, Emit_Dest{kind = .Return}) {
				return false
			}
			em.indent = 0
			if !js_str(em, "})();\n") {
				return false
			}
		}
		if em.global_is_exported[i] && em.global_needs_wrapper[i] {
			exp_name := get_str_from_mod(mod, em.global_export_name[i])
			bv := Bound_Val{kind = .Global_Ref, global_id = glb.id}
			if !js_str(em, "export const ") || !js_str(em, exp_name) || !js_str(em, " = ") ||
				!emit_marshal_call_expr(em, glb.type_id, false, bv) || !js_str(em, ";\n") {
				return false
			}
		}
	}
	return true
}

@(private = "file")
emit_func_param_list :: proc(em: ^Js_Emitter, fn: core_ir.Core_Func) -> bool {
	has_arg := false
	if fn.abi_mode == .Async || fn.abi_mode == .Async_Fail || fn.abi_mode == .Async_Cps {
		if !js_str(em, "$fiber") {
			return false
		}
		has_arg = true
	}
	for i := u32(0); i < u32(fn.params_len); i += 1 {
		if has_arg && !js_str(em, ", ") {
			return false
		}
		has_arg = true
		if !js_local_name(em, core_ir.Local_Id(fn.params_start + i)) {
			return false
		}
	}
	for i := u32(0); i < u32(fn.cap_params_len); i += 1 {
		if has_arg && !js_str(em, ", ") {
			return false
		}
		has_arg = true
		if !js_local_name(em, core_ir.Local_Id(fn.cap_params_start + i)) {
			return false
		}
	}
	if fn.abi_mode == .Cps || fn.abi_mode == .Async_Cps {
		if has_arg && !js_str(em, ", ") {
			return false
		}
		return js_str(em, "$k, $cf, $d")
	}
	return true
}

@(private = "file")
emit_func_hoisted_locals :: proc(em: ^Js_Emitter, fn: core_ir.Core_Func) -> bool {
	non_param_start := fn.params_start + u32(fn.params_len) + u32(fn.cap_params_len)
	locals_end := fn.locals_start + u32(fn.locals_len)
	first := true
	for loc_idx := non_param_start; loc_idx < locals_end; loc_idx += 1 {
		em.local_declared[loc_idx] = false
		if !em.local_hoisted[loc_idx] ||
			(int(loc_idx) < len(em.local_hdl_skip_bind) && em.local_hdl_skip_bind[loc_idx]) {
			continue
		}
		if first {
			if !js_indent(em) || !js_str(em, "let ") {
				return false
			}
			first = false
		} else if !js_str(em, ", ") {
			return false
		}
		if !js_local_name(em, core_ir.Local_Id(loc_idx)) {
			return false
		}
	}
	if !first && !js_str(em, ";\n") {
		return false
	}
	return true
}

@(private = "file")
emit_func_impl :: proc(em: ^Js_Emitter, fn: core_ir.Core_Func, is_tco_step: bool) -> bool {
	idx := u32(fn.id)
	em.has_cur_fn = true
	em.cur_fn = fn
	em.cur_fn_self_tco = em.fn_is_self_tco[idx]
	em.cur_fn_in_tco_step = is_tco_step
	em.indent = 0
	em.temp_seq = 0
	em.label_len = 0
	em.fail_len = 0
	em.temp_pool_len = 0
	em.cps_k_seq = 0
	em.active_ctrl_prompt_t = 0
	em.active_ctrl_body_k_t = 0
	em.cps_break_k = -2
	em.cps_cont_k = -2
	sm_record_decl_span(em, fn.body, fn.span)
	direct_export := !is_tco_step && em.fn_is_exported[idx] && !em.fn_needs_wrapper[idx]
	if direct_export && !js_str(em, "export ") {
		return false
	}
	if (fn.abi_mode == .Async || fn.abi_mode == .Async_Fail) && !js_str(em, "async ") {
		return false
	}
	if !js_str(em, "function ") || !js_fn_name(em, fn.id) {
		return false
	}
	if is_tco_step && !js_str(em, "$t") {
		return false
	}
	if !js_byte(em, '(') || !emit_func_param_list(em, fn) || !js_str(em, ") {\n") {
		return false
	}
	em.indent = 1
	if !emit_func_hoisted_locals(em, fn) {
		return false
	}
	if fn.abi_mode == .Cps || fn.abi_mode == .Async_Cps {
		if !emit_cps_func_body(em, fn) {
			return false
		}
		em.indent = 0
		return js_str(em, "}\n")
	}
	if em.cur_fn_self_tco {
		if !js_indent(em) || !js_str(em, "while (true) {\n") {
			return false
		}
		em.indent += 1
	}
	ret_k := em.mod.types_table[u32(unwrap_distinct_type(em.mod, fn.ret_type))].kind
	body_dest := Emit_Dest{kind = .Return}
	if ret_k == .Unit && !em.cur_fn_self_tco && fn.abi_mode != .Cps && fn.abi_mode != .Async_Cps {
		body_dest = Emit_Dest{kind = .Discard}
	}
	if !emit_stmt_tree(em, fn.body, body_dest) {
		return false
	}
	if em.cur_fn_self_tco {
		em.indent -= 1
		if !js_indent(em) || !js_str(em, "}\n") {
			return false
		}
	}
	em.indent = 0
	return js_str(em, "}\n")
}

@(private = "file")
emit_mutual_tco_driver :: proc(em: ^Js_Emitter, fn: core_ir.Core_Func) -> bool {
	idx := u32(fn.id)
	em.has_cur_fn = true
	em.cur_fn = fn
	direct_export := em.fn_is_exported[idx] && !em.fn_needs_wrapper[idx]
	if direct_export && !js_str(em, "export ") {
		return false
	}
	if !js_str(em, "function ") || !js_fn_name(em, fn.id) || !js_byte(em, '(') ||
		!emit_func_param_list(em, fn) || !js_str(em, ") {\n  let $r = ") ||
		!js_fn_name(em, fn.id) || !js_str(em, "$t(") || !emit_func_param_list(em, fn) ||
		!js_str(em, ");\n  while ($r === $TCO) $r = $tb.f(...$tb.a);\n  return $r;\n}\n") {
		return false
	}
	return true
}

@(private = "file")
emit_wrapper_call_args :: proc(em: ^Js_Emitter, fn: core_ir.Core_Func, is_as: bool) -> bool {
	mod := em.mod
	has_arg := false
	if is_as {
		if !js_str(em, "$fiber") {
			return false
		}
		has_arg = true
	}
	tot := u32(fn.params_len) + u32(fn.cap_params_len)
	for i := u32(0); i < tot; i += 1 {
		if has_arg && !js_str(em, ", ") {
			return false
		}
		has_arg = true
		p_ty := mod.locals[fn.params_start + i].type_id
		bv := Bound_Val{kind = .Param_Idx, param_idx = i}
		if i < u32(fn.params_len) && em_type_needs_marshal(em, p_ty) {
			if !emit_marshal_call_expr(em, p_ty, true, bv) {
				return false
			}
		} else if !emit_bound_val(em, bv) {
			return false
		}
	}
	if fn.abi_mode == .Cps || fn.abi_mode == .Async_Cps {
		if has_arg && !js_str(em, ", ") {
			return false
		}
		return js_str(em, "($v) => $v, null, 0)")
	}
	return true
}

@(private = "file")
emit_func_export_wrapper :: proc(em: ^Js_Emitter, fn: core_ir.Core_Func) -> bool {
	idx := u32(fn.id)
	exp_name := get_str_from_mod(em.mod, em.fn_export_name[idx])
	is_as := fn.abi_mode == .Async || fn.abi_mode == .Async_Fail || fn.abi_mode == .Async_Cps
	if !js_str(em, "export ") || (is_as && !js_str(em, "async ")) || !js_str(em, "function ") ||
		!js_str(em, exp_name) || !js_byte(em, '(') {
		return false
	}
	tot := u32(fn.params_len) + u32(fn.cap_params_len)
	for i := u32(0); i < tot; i += 1 {
		if i > 0 && !js_str(em, ", ") {
			return false
		}
		if !js_str(em, "$p") || !js_u64(em, u64(i)) {
			return false
		}
	}
	if !js_str(em, ") {\n") {
		return false
	}
	if is_as {
		clk := "$makeVClock()" if em.opts.virtual_clock else "null"
		if !js_str(em, "  const $fiber = $rootFiber(") || !js_str(em, clk) || !js_str(em, ");\n") {
			return false
		}
	}
	if !js_str(em, "  const $r = ") || (is_as && !js_str(em, "await ")) {
		return false
	}
	if fn.abi_mode == .Cps && !js_str(em, "$run(() => ") {
		return false
	}
	if fn.abi_mode == .Async_Cps && !js_str(em, "$runAsync($fiber, () => ") {
		return false
	}
	if !js_fn_name(em, fn.id) || !js_byte(em, '(') || !emit_wrapper_call_args(em, fn, is_as) ||
		!js_str(em, ");\n") {
		return false
	}
	return emit_wrapper_return(em, fn)
}

@(private = "file")
emit_wrapper_return :: proc(em: ^Js_Emitter, fn: core_ir.Core_Func) -> bool {
	rbv := Bound_Val{kind = .Var_Name, var_name = "$r"}
	if fn.abi_mode == .Fail || (fn.abi_mode == .Cps && .Fail in fn.effect_flags) {
		if em.has_fail_err_marshal {
			return js_str(em, "  if ($r === $FAIL) { const $k = $err.k, $e = $err.v; ") &&
				js_str(em, "$err.k = 0; $err.v = undefined; ") &&
				js_str(em, "return { $ok: false, error: $mErr($k, $e) }; }\n") &&
				js_str(em, "  return { $ok: true, value: ") &&
				emit_marshal_call_expr(em, fn.ret_type, false, rbv) && js_str(em, " };\n}\n")
		}
		return js_str(em, "  if ($r === $FAIL) { const $e = $err.v; $err.k = 0; $err.v = undefined; ") &&
			js_str(em, "return { $ok: false, error: $e }; }\n") &&
			js_str(em, "  return { $ok: true, value: ") &&
			emit_marshal_call_expr(em, fn.ret_type, false, rbv) && js_str(em, " };\n}\n")
	}
	if fn.abi_mode == .Async_Fail || (fn.abi_mode == .Async_Cps && .Fail in fn.effect_flags) {
		err_expr := "$mErr($fiber.errK, $fiber.errV)" if em.has_fail_err_marshal else "$fiber.errV"
		return js_str(em, "  if ($r === $FAIL) { if ($fiber.errK === $CANCEL) ") &&
			js_str(em, "$defect(\"Panic\", \"cancelled\"); ") &&
			js_str(em, "return { $ok: false, error: ") && js_str(em, err_expr) &&
			js_str(em, " }; }\n  return { $ok: true, value: ") &&
			emit_marshal_call_expr(em, fn.ret_type, false, rbv) && js_str(em, " };\n}\n")
	}
	if fn.abi_mode == .Async || fn.abi_mode == .Async_Cps {
		if !js_str(em, "  if ($r === $FAIL) $defect(\"Panic\", \"cancelled\");\n") {
			return false
		}
	}
	ret_k := em.mod.types_table[u32(unwrap_distinct_type(em.mod, fn.ret_type))].kind
	if ret_k == .Unit {
		return js_str(em, "}\n")
	}
	return js_str(em, "  return ") &&
		emit_marshal_call_expr(em, fn.ret_type, false, rbv) && js_str(em, ";\n}\n")
}

@(private = "file")
emit_extern_fn_ref_wrapper :: proc(em: ^Js_Emitter, fn: core_ir.Core_Func) -> bool {
	em.cur_fn = fn
	em.has_cur_fn = true
	em.temp_seq = u32(fn.params_len)
	em.indent = 0
	is_as := fn.abi_mode == .Async || fn.abi_mode == .Async_Fail
	if (is_as && !js_str(em, "async ")) || !js_str(em, "function ") ||
		!js_fn_name(em, fn.id) || !js_byte(em, '(') {
		return false
	}
	has_arg := false
	if is_as {
		if !js_str(em, "$fiber") {
			return false
		}
		has_arg = true
	}
	tb, ok := alloc_temp_slots(em, u32(fn.params_len))
	if !ok {
		return false
	}
	defer em.temp_pool_len = tb
	for p := u32(0); p < u32(fn.params_len); p += 1 {
		if has_arg && !js_str(em, ", ") {
			return false
		}
		em.temp_pool[tb + p] = p
		if !js_temp_name(em, p) {
			return false
		}
		has_arg = true
	}
	if !js_str(em, ") {\n") {
		return false
	}
	em.indent = 1
	ts := em.temp_pool[tb : tb + u32(fn.params_len)]
	if !emit_extern_call_body(
		em, core_ir.Extern_Id(fn.extern_idx), ts, Emit_Dest{kind = .Return},
	) {
		return false
	}
	em.indent = 0
	em.has_cur_fn = false
	return js_str(em, "}\n")
}

@(private = "package")
emit_all_funcs :: proc(em: ^Js_Emitter) -> bool {
	mod := em.mod
	for i := 1; i < len(mod.funcs); i += 1 {
		fn := mod.funcs[i]
		if .Is_Extern in fn.flags {
			if em.fn_extern_ref[i] && !emit_extern_fn_ref_wrapper(em, fn) {
				return false
			}
			continue
		}
		if em.fn_is_mutual_tco[i] {
			if !emit_func_impl(em, fn, true) || !emit_mutual_tco_driver(em, fn) {
				return false
			}
		} else if !emit_func_impl(em, fn, false) {
			return false
		}
		if em.fn_is_exported[i] && em.fn_needs_wrapper[i] {
			if !emit_func_export_wrapper(em, fn) {
				return false
			}
		}
	}
	return true
}
