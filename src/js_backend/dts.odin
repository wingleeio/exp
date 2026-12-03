package js_backend

import "core:mem"
import "exp:base"
import "exp:core_ir"

@(private = "file")
MAX_DTS_DEPTH :: u32(64)

@(private = "file")
Dts_Need :: enum u8 {
	Result,
	Option,
	Vector,
	Fiber,
	Channel,
	Semaphore,
}

@(private = "file")
Dts_Needs :: bit_set[Dts_Need; u8]

@(private = "file")
Dts_State :: struct {
	mod:                  ^core_ir.Core_Module,
	out:                  ^base.Byte_Builder,
	exported_names:       []base.Str_Id,
	sorted_field_indices: []u32,
	visiting:             []bool,
	needs:                Dts_Needs,
	poly_seen:            [64]bool,
	poly_max:             u16,
	has_poly:             bool,
	allow_poly:           bool,
}

@(private = "file")
dts_sorted_field_idx :: proc(st: ^Dts_State, start: u32, cnt: u32, rank: u32) -> u32 {
	if int(start + rank) < len(st.sorted_field_indices) {
		return st.sorted_field_indices[start + rank]
	}
	return get_nth_sorted_field_idx(st.mod, start, cnt, rank)
}

@(private = "file")
dts_field_key :: proc(
	mod: ^core_ir.Core_Module,
	f: core_ir.Core_Type_Field,
	out: ^base.Byte_Builder,
) -> bool {
	name := get_str_from_mod(mod, f.name)
	if f.occ_index == 0 {
		if is_valid_js_ident(name) {
			return base.push_string(out, name)
		}
		return base.push_json_string(out, name)
	}
	if is_valid_js_ident(name) {
		return base.push_string(out, name) && base.push_byte(out, '$') &&
			base.push_u64(out, u64(f.occ_index))
	}
	return base.push_byte(out, '"') && base.push_string(out, name) && base.push_byte(out, '$') &&
		base.push_u64(out, u64(f.occ_index)) && base.push_byte(out, '"')
}

@(private = "file")
dts_push_ty :: proc(stack: ^[MAX_DTS_DEPTH]base.Type_Id, top: ^u32, id: base.Type_Id) {
	if id != base.INVALID_TYPE && top^ < MAX_DTS_DEPTH {
		stack[top^] = id
		top^ += 1
	}
}

@(private = "file")
dts_mark_poly :: proc(st: ^Dts_State, idx: u16) {
	if idx < 64 {
		st.poly_seen[idx] = true
		st.has_poly = true
		if idx > st.poly_max {
			st.poly_max = idx
		}
	}
}

@(private = "file")
dts_scan_type_step :: proc(
	st: ^Dts_State,
	td: core_ir.Core_Type_Desc,
	collect_poly: bool,
	stack: ^[MAX_DTS_DEPTH]base.Type_Id,
	top: ^u32,
) {
	mod := st.mod
	switch td.kind {
	case .Option:
		if option_needs_box(mod, td.elem_type) {
			st.needs += {.Option}
		}
		dts_push_ty(stack, top, td.elem_type)
	case .Vector:
		st.needs += {.Vector}
		dts_push_ty(stack, top, td.elem_type)
	case .Fiber:
		st.needs += {.Fiber}
		dts_push_ty(stack, top, td.elem_type)
	case .Channel:
		st.needs += {.Channel}
		dts_push_ty(stack, top, td.elem_type)
	case .Semaphore:
		st.needs += {.Semaphore}
	case .List, .Ref:
		dts_push_ty(stack, top, td.elem_type)
	case .Map:
		dts_push_ty(stack, top, td.elem_type)
		dts_push_ty(stack, top, td.value_type)
	case .Record, .Tuple:
		end := td.fields_start + u32(td.fields_len)
		if int(end) <= len(mod.fields_table) {
			for i := td.fields_start; i < end; i += 1 {
				dts_push_ty(stack, top, mod.fields_table[i].type_id)
			}
		}
	case .Variant, .Error_Union:
		dts_scan_ctors_push(mod, td, stack, top)
	case .Fn:
		if td.fn_abi_mode == .Fail || td.fn_abi_mode == .Async_Fail {
			st.needs += {.Result}
		}
		dts_push_ty(stack, top, td.fn_ret)
		if int(td.fn_params_start + u32(td.fn_params_len)) <= len(mod.extra) {
			for i := u32(0); i < u32(td.fn_params_len); i += 1 {
				dts_push_ty(stack, top, base.Type_Id(mod.extra[td.fn_params_start + i]))
			}
		}
	case .Poly_Var:
		if collect_poly {
			dts_mark_poly(st, td.poly_var_index)
		}
	case .Opaque_Extern:
		if td.generic_base != base.INVALID_TYPE &&
			int(td.generic_args_start + u32(td.generic_args_len)) <= len(mod.extra) {
			for i := u32(0); i < u32(td.generic_args_len); i += 1 {
				dts_push_ty(stack, top, base.Type_Id(mod.extra[td.generic_args_start + i]))
			}
		} else if collect_poly && td.generic_base == base.INVALID_TYPE && td.generic_args_len > 0 {
			for i := u16(0); i < td.generic_args_len; i += 1 {
				dts_mark_poly(st, i)
			}
		}
	case .Unit, .Never, .Bool, .Int, .Float, .String, .Bytes, .Handler:
	}
}

@(private = "file")
dts_scan_type_needs :: proc(st: ^Dts_State, root: base.Type_Id, collect_poly: bool) {
	mod := st.mod
	stack: [MAX_DTS_DEPTH]base.Type_Id
	visited: [256]u64
	top: u32 = 0
	dts_push_ty(&stack, &top, root)
	steps: u32 = 0
	for top > 0 && steps < 2048 {
		steps += 1
		top -= 1
		idx := u32(stack[top])
		if idx == 0 || int(idx) >= len(mod.types_table) {
			continue
		}
		word := idx >> 6
		if int(word) < len(visited) {
			bit := u64(1) << (idx & 63)
			if (visited[word] & bit) != 0 {
				continue
			}
			visited[word] |= bit
		}
		td := mod.types_table[idx]
		if td.is_erased_distinct && td.underlying_type != base.INVALID_TYPE {
			dts_push_ty(&stack, &top, td.underlying_type)
			continue
		}
		if td.generic_base != base.INVALID_TYPE &&
			st.exported_names[u32(td.generic_base)] != base.INVALID_STR &&
			int(td.generic_args_start + u32(td.generic_args_len)) <= len(mod.extra) {
			for i := u32(0); i < u32(td.generic_args_len); i += 1 {
				dts_push_ty(&stack, &top, base.Type_Id(mod.extra[td.generic_args_start + i]))
			}
			continue
		}
		dts_scan_type_step(st, td, collect_poly, &stack, &top)
	}
}

@(private = "file")
dts_scan_ctors_push :: proc(
	mod: ^core_ir.Core_Module,
	td: core_ir.Core_Type_Desc,
	stack: ^[MAX_DTS_DEPTH]base.Type_Id,
	top: ^u32,
) {
	c_end := td.ctors_start + u32(td.ctors_len)
	if int(c_end) > len(mod.ctors_table) {
		return
	}
	for ci := td.ctors_start; ci < c_end; ci += 1 {
		c := mod.ctors_table[ci]
		f_end := c.fields_start + u32(c.fields_len)
		if int(f_end) <= len(mod.fields_table) {
			for fi := c.fields_start; fi < f_end && top^ < MAX_DTS_DEPTH; fi += 1 {
				stack[top^] = mod.fields_table[fi].type_id
				top^ += 1
			}
		}
	}
}

@(private = "file")
dts_type_needs_parens_in_array :: proc(mod: ^core_ir.Core_Module, ty_id: base.Type_Id) -> bool {
	idx := u32(ty_id)
	if idx == 0 || int(idx) >= len(mod.types_table) {
		return false
	}
	td := mod.types_table[idx]
	if td.is_erased_distinct {
		return true
	}
	return td.kind == .Option || td.kind == .Fn || td.kind == .Variant || td.kind == .Error_Union
}

@(private = "file")
dts_emit_distinct_type :: proc(
	st: ^Dts_State,
	ty_id: base.Type_Id,
	td: core_ir.Core_Type_Desc,
	is_ret: bool,
	depth: u32,
) -> bool {
	out := st.out
	base_ty := unwrap_distinct_type(st.mod, ty_id)
	brand := get_str_from_mod(st.mod, td.name)
	if len(brand) == 0 {
		brand = "Distinct"
	}
	ok: bool
	if base_ty == ty_id {
		ok = dts_emit_prim_kind(out, td.kind, is_ret)
	} else {
		ok = dts_emit_type(st, base_ty, false, ty_id, depth + 1)
	}
	return ok && base.push_string(out, " & { readonly __exp_brand: ") &&
		base.push_json_string(out, brand) && base.push_string(out, " }")
}

@(private = "file")
dts_emit_container_type :: proc(
	st: ^Dts_State,
	td: core_ir.Core_Type_Desc,
	depth: u32,
) -> bool {
	mod := st.mod
	out := st.out
	switch td.kind {
	case .Option:
		if option_needs_box(mod, td.elem_type) {
			return base.push_string(out, "ExpOption<") &&
				dts_emit_type(st, td.elem_type, false, base.INVALID_TYPE, depth + 1) &&
				base.push_byte(out, '>')
		}
		eidx := u32(td.elem_type)
		wrap_fn := eidx > 0 && int(eidx) < len(mod.types_table) &&
			mod.types_table[eidx].kind == .Fn &&
			st.exported_names[eidx] == base.INVALID_STR
		return (!wrap_fn || base.push_byte(out, '(')) &&
			dts_emit_type(st, td.elem_type, false, base.INVALID_TYPE, depth + 1) &&
			(!wrap_fn || base.push_byte(out, ')')) &&
			base.push_string(out, " | undefined")
	case .List:
		etd := mod.types_table[u32(td.elem_type)]
		is_named_gen := etd.generic_base != base.INVALID_TYPE &&
			st.exported_names[u32(etd.generic_base)] != base.INVALID_STR
		wrap := dts_type_needs_parens_in_array(mod, td.elem_type) &&
			st.exported_names[u32(td.elem_type)] == base.INVALID_STR && !is_named_gen
		return base.push_string(out, "readonly (" if wrap else "readonly ") &&
			dts_emit_type(st, td.elem_type, false, base.INVALID_TYPE, depth + 1) &&
			base.push_string(out, ")[]" if wrap else "[]")
	case .Vector:
		return base.push_string(out, "ExpVector<") &&
			dts_emit_type(st, td.elem_type, false, base.INVALID_TYPE, depth + 1) &&
			base.push_byte(out, '>')
	case .Map:
		return base.push_string(out, "ReadonlyMap<") &&
			dts_emit_type(st, td.elem_type, false, base.INVALID_TYPE, depth + 1) &&
			base.push_string(out, ", ") &&
			dts_emit_type(st, td.value_type, false, base.INVALID_TYPE, depth + 1) &&
			base.push_byte(out, '>')
	case .Ref:
		return base.push_string(out, "{ v: ") &&
			dts_emit_type(st, td.elem_type, false, base.INVALID_TYPE, depth + 1) &&
			base.push_string(out, " }")
	case .Fiber:
		return base.push_string(out, "ExpFiber<") &&
			dts_emit_type(st, td.elem_type, false, base.INVALID_TYPE, depth + 1) &&
			base.push_byte(out, '>')
	case .Channel:
		return base.push_string(out, "ExpChannel<") &&
			dts_emit_type(st, td.elem_type, false, base.INVALID_TYPE, depth + 1) &&
			base.push_byte(out, '>')
	case .Unit, .Never, .Bool, .Int, .Float, .String, .Bytes, .Record, .Tuple, .Variant, .Fn,
		.Handler, .Error_Union, .Semaphore, .Opaque_Extern, .Poly_Var:
		unreachable()
	}
	unreachable()
}

@(private = "file")
dts_emit_generic_ref :: proc(
	st: ^Dts_State,
	name: string,
	td: core_ir.Core_Type_Desc,
	depth: u32,
) -> bool {
	out := st.out
	if !base.push_string(out, name) {
		return false
	}
	if td.generic_args_len == 0 {
		return true
	}
	if !base.push_byte(out, '<') {
		return false
	}
	for i := u32(0); i < u32(td.generic_args_len); i += 1 {
		if i > 0 && !base.push_string(out, ", ") {
			return false
		}
		if td.generic_base == base.INVALID_TYPE {
			if !st.allow_poly {
				if !base.push_string(out, "unknown") {
					return false
				}
			} else if !base.push_byte(out, 'T') || !base.push_u64(out, u64(i)) {
				return false
			}
		} else if int(td.generic_args_start + i) < len(st.mod.extra) {
			arg_ty := base.Type_Id(st.mod.extra[td.generic_args_start + i])
			if !dts_emit_type(st, arg_ty, false, base.INVALID_TYPE, depth + 1) {
				return false
			}
		} else if !base.push_string(out, "unknown") {
			return false
		}
	}
	return base.push_byte(out, '>')
}

@(private = "file")
dts_emit_type :: proc(
	st: ^Dts_State,
	ty_id: base.Type_Id,
	is_ret: bool,
	skip_alias_ty: base.Type_Id,
	depth: u32,
) -> bool {
	mod := st.mod
	out := st.out
	if depth >= MAX_DTS_DEPTH {
		return base.push_string(out, "unknown")
	}
	idx := u32(ty_id)
	if idx == 0 || int(idx) >= len(mod.types_table) {
		return base.push_string(out, "unknown")
	}
	td := mod.types_table[idx]
	if ty_id != skip_alias_ty && st.exported_names[idx] != base.INVALID_STR {
		return dts_emit_generic_ref(st, get_str_from_mod(mod, st.exported_names[idx]), td, depth)
	}
	if td.generic_base != base.INVALID_TYPE &&
		st.exported_names[u32(td.generic_base)] != base.INVALID_STR {
		gname := get_str_from_mod(mod, st.exported_names[u32(td.generic_base)])
		return dts_emit_generic_ref(st, gname, td, depth)
	}
	if td.is_erased_distinct {
		return dts_emit_distinct_type(st, ty_id, td, is_ret, depth)
	}
	switch td.kind {
	case .Unit, .Never, .Bool, .Int, .Float, .String, .Bytes, .Semaphore:
		return dts_emit_prim_kind(out, td.kind, is_ret)
	case .Opaque_Extern:
		return dts_emit_opaque_extern(st, td, depth)
	case .Poly_Var:
		if !st.allow_poly {
			return base.push_string(out, "unknown")
		}
		return base.push_byte(out, 'T') && base.push_u64(out, u64(td.poly_var_index))
	case .Option, .List, .Vector, .Map, .Ref, .Fiber, .Channel:
		return dts_emit_container_type(st, td, depth)
	case .Record, .Tuple, .Variant, .Error_Union:
		if int(idx) < len(st.visiting) && st.visiting[idx] {
			return base.push_string(out, "unknown")
		}
		if int(idx) < len(st.visiting) {
			st.visiting[idx] = true
		}
		ok_cv := dts_emit_record_or_tuple(st, td, depth) if (td.kind == .Record ||
			td.kind == .Tuple) else dts_emit_variant(st, td, depth)
		if int(idx) < len(st.visiting) {
			st.visiting[idx] = false
		}
		return ok_cv
	case .Fn:
		return dts_emit_fn_type(st, td, depth)
	case .Handler:
		return dts_emit_handler_type(st, td, depth)
	}
	unreachable()
}

@(private = "file")
dts_emit_opaque_extern :: proc(
	st: ^Dts_State,
	td: core_ir.Core_Type_Desc,
	depth: u32,
) -> bool {
	out := st.out
	ts_name := get_str_from_mod(st.mod, td.extern_ts_name)
	if len(ts_name) == 0 {
		ts_name = get_str_from_mod(st.mod, td.name)
	}
	if len(ts_name) == 0 {
		return base.push_string(out, "unknown")
	}
	if (ts_name == "Union2" || ts_name == "Union3" || ts_name == "Union4") &&
		td.generic_base != base.INVALID_TYPE && td.generic_args_len > 0 &&
		int(td.generic_args_start + u32(td.generic_args_len)) <= len(st.mod.extra) {
		if !base.push_byte(out, '(') {
			return false
		}
		for i := u32(0); i < u32(td.generic_args_len); i += 1 {
			if i > 0 && !base.push_string(out, " | ") {
				return false
			}
			arg_ty := base.Type_Id(st.mod.extra[td.generic_args_start + i])
			if !dts_emit_type(st, arg_ty, false, base.INVALID_TYPE, depth + 1) {
				return false
			}
		}
		return base.push_byte(out, ')')
	}
	return dts_emit_generic_ref(st, ts_name, td, depth)
}

@(private = "file")
dts_emit_prim_kind :: proc(
	out: ^base.Byte_Builder,
	kind: core_ir.Core_Type_Kind,
	is_ret: bool,
) -> bool {
	switch kind {
	case .Unit:
		return base.push_string(out, "void" if is_ret else "undefined")
	case .Never:
		return base.push_string(out, "never")
	case .Bool:
		return base.push_string(out, "boolean")
	case .Int:
		return base.push_string(out, "bigint")
	case .Float:
		return base.push_string(out, "number")
	case .String:
		return base.push_string(out, "string")
	case .Bytes:
		return base.push_string(out, "Uint8Array")
	case .Semaphore:
		return base.push_string(out, "ExpSemaphore")
	case .Opaque_Extern:
		return base.push_string(out, "unknown")
	case .Record, .Tuple, .Variant, .Option, .List, .Vector, .Map, .Ref, .Fn, .Handler,
		.Error_Union, .Fiber, .Channel, .Poly_Var:
		return base.push_string(out, "unknown")
	}
	unreachable()
}

@(private = "file")
dts_emit_record_or_tuple :: proc(
	st: ^Dts_State,
	td: core_ir.Core_Type_Desc,
	depth: u32,
) -> bool {
	mod := st.mod
	out := st.out
	if !base.push_string(out, "{ ") {
		return false
	}
	cnt := u32(td.fields_len)
	for i := u32(0); i < cnt; i += 1 {
		if i > 0 && !base.push_string(out, "; ") {
			return false
		}
		if td.kind == .Tuple {
			fld := mod.fields_table[td.fields_start + i]
			if !base.push_string(out, "readonly _") || !base.push_u64(out, u64(i)) ||
				!base.push_string(out, ": ") ||
				!dts_emit_type(st, fld.type_id, false, base.INVALID_TYPE, depth + 1) {
				return false
			}
		} else {
			f_idx := dts_sorted_field_idx(st, td.fields_start, cnt, i)
			fld := mod.fields_table[td.fields_start + f_idx]
			if !base.push_string(out, "readonly ") || !dts_field_key(mod, fld, out) ||
				!base.push_string(out, ": ") ||
				!dts_emit_type(st, fld.type_id, false, base.INVALID_TYPE, depth + 1) {
				return false
			}
		}
	}
	return base.push_string(out, " }")
}

@(private = "file")
dts_emit_struct_plain :: proc(
	st: ^Dts_State,
	c: core_ir.Core_Ctor_Desc,
	depth: u32,
) -> bool {
	mod := st.mod
	out := st.out
	if !base.push_string(out, "{ ") {
		return false
	}
	for fi := u32(0); fi < u32(c.fields_len); fi += 1 {
		fld := mod.fields_table[c.fields_start + fi]
		if fi > 0 && !base.push_string(out, "; ") {
			return false
		}
		if !fld.is_mut && !base.push_string(out, "readonly ") {
			return false
		}
		if c.has_named_fields {
			if !dts_field_key(mod, fld, out) {
				return false
			}
		} else if !base.push_byte(out, '_') || !base.push_u64(out, u64(fi)) {
			return false
		}
		if !base.push_string(out, ": ") ||
			!dts_emit_type(st, fld.type_id, false, base.INVALID_TYPE, depth + 1) {
			return false
		}
	}
	return base.push_string(out, " }")
}

@(private = "file")
dts_emit_variant :: proc(st: ^Dts_State, td: core_ir.Core_Type_Desc, depth: u32) -> bool {
	mod := st.mod
	out := st.out
	layout, max_arity := get_variant_layout(mod, td)
	if td.ctors_len == 0 {
		return base.push_string(out, "never")
	}
	c_end := td.ctors_start + u32(td.ctors_len)
	for ci := td.ctors_start; ci < c_end; ci += 1 {
		c := mod.ctors_table[ci]
		if ci > td.ctors_start && !base.push_string(out, " | ") {
			return false
		}
		if layout == .Enum_Int {
			if !base.push_u64(out, u64(c.tag)) {
				return false
			}
			continue
		}
		if layout == .Struct_Plain {
			if !dts_emit_struct_plain(st, c, depth) {
				return false
			}
			continue
		}
		if !base.push_string(out, "{ readonly $tag: ") || !base.push_u64(out, u64(c.tag)) {
			return false
		}
		for fi := u32(0); fi < u32(c.fields_len); fi += 1 {
			fld := mod.fields_table[c.fields_start + fi]
			if !base.push_string(out, "; readonly ") {
				return false
			}
			if layout == .Named_Small && c.has_named_fields {
				if !dts_field_key(mod, fld, out) {
					return false
				}
			} else if !base.push_byte(out, '_') || !base.push_u64(out, u64(fi)) {
				return false
			}
			if !base.push_string(out, ": ") ||
				!dts_emit_type(st, fld.type_id, false, base.INVALID_TYPE, depth + 1) {
				return false
			}
		}
		if layout == .Positional_Wide && max_arity <= 4 {
			for pad := u32(c.fields_len); pad < u32(max_arity); pad += 1 {
				if !base.push_string(out, "; readonly _") || !base.push_u64(out, u64(pad)) ||
					!base.push_string(out, ": undefined") {
					return false
				}
			}
		}
		if !base.push_string(out, " }") {
			return false
		}
	}
	return true
}

@(private = "file")
dts_emit_fn_type :: proc(st: ^Dts_State, td: core_ir.Core_Type_Desc, depth: u32) -> bool {
	mod := st.mod
	out := st.out
	if !base.push_byte(out, '(') {
		return false
	}
	for i := u32(0); i < u32(td.fn_params_len); i += 1 {
		if i > 0 && !base.push_string(out, ", ") {
			return false
		}
		p_ty := base.Type_Id(mod.extra[td.fn_params_start + i])
		if !base.push_byte(out, 'p') || !base.push_u64(out, u64(i)) ||
			!base.push_string(out, ": ") ||
			!dts_emit_type(st, p_ty, false, base.INVALID_TYPE, depth + 1) {
			return false
		}
	}
	if !base.push_string(out, ") => ") {
		return false
	}
	return dts_emit_return_abi(st, td.fn_ret, td.fn_abi_mode, depth + 1)
}

@(private = "file")
dts_emit_handler_type :: proc(st: ^Dts_State, td: core_ir.Core_Type_Desc, depth: u32) -> bool {
	mod := st.mod
	out := st.out
	eid := u32(td.handler_effect_id)
	if eid == 0 || int(eid) >= len(mod.effects) {
		return base.push_string(out, "Record<string, unknown>")
	}
	eff := mod.effects[eid]
	if !base.push_string(out, "{ ") {
		return false
	}
	for i := u32(0); i < u32(eff.ops_len); i += 1 {
		op_d := mod.effect_ops[eff.ops_start + i]
		if i > 0 && !base.push_string(out, "; ") {
			return false
		}
		if !base.push_string(out, "readonly op") || !base.push_u64(out, u64(i)) ||
			!base.push_string(out, ": (") {
			return false
		}
		for p := u32(0); p < u32(op_d.params_len); p += 1 {
			if p > 0 && !base.push_string(out, ", ") {
				return false
			}
			p_ty := base.Type_Id(mod.extra[op_d.params_start + p])
			if !base.push_byte(out, 'a') || !base.push_u64(out, u64(p)) ||
				!base.push_string(out, ": ") ||
				!dts_emit_type(st, p_ty, false, base.INVALID_TYPE, depth + 1) {
				return false
			}
		}
		if !base.push_string(out, ") => ") ||
			!dts_emit_type(st, op_d.ret_type, true, base.INVALID_TYPE, depth + 1) {
			return false
		}
	}
	return base.push_string(out, " }")
}

@(private = "file")
dts_emit_return_abi :: proc(
	st: ^Dts_State,
	ret_ty: base.Type_Id,
	abi: core_ir.Abi_Mode,
	depth: u32,
) -> bool {
	out := st.out
	switch abi {
	case .Pure, .Cps:
		return dts_emit_type(st, ret_ty, true, base.INVALID_TYPE, depth)
	case .Fail:
		return base.push_string(out, "ExpResult<") &&
			dts_emit_type(st, ret_ty, true, base.INVALID_TYPE, depth) &&
			base.push_string(out, ", unknown>")
	case .Async, .Async_Cps:
		return base.push_string(out, "Promise<") &&
			dts_emit_type(st, ret_ty, true, base.INVALID_TYPE, depth) &&
			base.push_byte(out, '>')
	case .Async_Fail:
		return base.push_string(out, "Promise<ExpResult<") &&
			dts_emit_type(st, ret_ty, true, base.INVALID_TYPE, depth) &&
			base.push_string(out, ", unknown>>")
	}
	unreachable()
}

@(private = "file")
dts_emit_prelude :: proc(st: ^Dts_State) -> bool {
	out := st.out
	if .Result in st.needs {
		if !base.push_string(out, "export type ExpResult<T, E> = ") ||
			!base.push_string(out, "{ readonly $ok: true; readonly value: T } | ") ||
			!base.push_string(out, "{ readonly $ok: false; readonly error: E };\n") {
			return false
		}
	}
	if .Option in st.needs {
		if !base.push_string(
			out,
			"export type ExpOption<T> = T | undefined | { readonly d: number };\n",
		) {
			return false
		}
	}
	if .Vector in st.needs {
		if !base.push_string(out, "export interface ExpVector<T> { readonly len: number; }\n") {
			return false
		}
	}
	if .Fiber in st.needs {
		if !base.push_string(out, "export interface ExpFiber<T> { readonly status: number; }\n") {
			return false
		}
	}
	if .Channel in st.needs {
		if !base.push_string(out, "export interface ExpChannel<T> { readonly closed: boolean; }\n") {
			return false
		}
	}
	if .Semaphore in st.needs {
		if !base.push_string(out, "export interface ExpSemaphore { readonly p: number; }\n") {
			return false
		}
	}
	return true
}

@(private = "file")
dts_emit_poly_params :: proc(st: ^Dts_State, with_default := false) -> bool {
	if !st.has_poly {
		return true
	}
	if !base.push_byte(st.out, '<') {
		return false
	}
	first := true
	for i := u16(0); i <= st.poly_max && i < 64; i += 1 {
		if !st.poly_seen[i] {
			continue
		}
		if !first && !base.push_string(st.out, ", ") {
			return false
		}
		first = false
		if !base.push_byte(st.out, 'T') || !base.push_u64(st.out, u64(i)) {
			return false
		}
		if with_default && !base.push_string(st.out, " = unknown") {
			return false
		}
	}
	return base.push_byte(st.out, '>')
}

@(private = "file")
dts_emit_exported_type :: proc(st: ^Dts_State, ex: core_ir.Core_Export_Desc) -> bool {
	mod := st.mod
	out := st.out
	name := get_str_from_mod(mod, ex.name)
	if len(name) == 0 || name[0] == '$' {
		return true
	}
	st.poly_seen = {}
	st.poly_max = 0
	st.has_poly = false
	dts_scan_type_needs(st, ex.type_id, true)
	td := mod.types_table[u32(ex.type_id)]
	if td.generic_base == base.INVALID_TYPE && td.generic_args_len > 0 {
		for i := u16(0); i < td.generic_args_len; i += 1 {
			dts_mark_poly(st, i)
		}
	}
	prev_allow := st.allow_poly
	st.allow_poly = true
	defer st.allow_poly = prev_allow
	if td.kind == .Record && !td.is_erased_distinct {
		if !base.push_string(out, "export interface ") || !base.push_string(out, name) ||
			!dts_emit_poly_params(st, true) || !base.push_string(out, " {\n") {
			return false
		}
		cnt := u32(td.fields_len)
		for i := u32(0); i < cnt; i += 1 {
			f_idx := dts_sorted_field_idx(st, td.fields_start, cnt, i)
			fld := mod.fields_table[td.fields_start + f_idx]
			if !base.push_string(out, "  readonly ") || !dts_field_key(mod, fld, out) ||
				!base.push_string(out, ": ") ||
				!dts_emit_type(st, fld.type_id, false, ex.type_id, 0) ||
				!base.push_string(out, ";\n") {
				return false
			}
		}
		return base.push_string(out, "}\n")
	}
	return base.push_string(out, "export type ") && base.push_string(out, name) &&
		dts_emit_poly_params(st, true) && base.push_string(out, " = ") &&
		dts_emit_type(st, ex.type_id, false, ex.type_id, 0) && base.push_string(out, ";\n")
}

@(private = "file")
dts_emit_exported_func :: proc(st: ^Dts_State, ex: core_ir.Core_Export_Desc) -> bool {
	mod := st.mod
	out := st.out
	name := get_str_from_mod(mod, ex.name)
	if len(name) == 0 || name[0] == '$' {
		return true
	}
	fn := mod.funcs[u32(ex.func_id)]
	st.poly_seen = {}
	st.poly_max = 0
	st.has_poly = false
	tot := u32(fn.params_len) + u32(fn.cap_params_len)
	for i := u32(0); i < tot; i += 1 {
		dts_scan_type_needs(st, mod.locals[fn.params_start + i].type_id, true)
	}
	dts_scan_type_needs(st, fn.ret_type, true)
	prev_allow := st.allow_poly
	st.allow_poly = true
	defer st.allow_poly = prev_allow
	if !base.push_string(out, "export declare function ") || !base.push_string(out, name) ||
		!dts_emit_poly_params(st) || !base.push_byte(out, '(') {
		return false
	}
	for i := u32(0); i < tot; i += 1 {
		if i > 0 && !base.push_string(out, ", ") {
			return false
		}
		loc := mod.locals[fn.params_start + i]
		pname := get_str_from_mod(mod, loc.name)
		if is_valid_js_ident(pname) && !is_js_reserved_word(pname) && pname[0] != '$' {
			if !base.push_string(out, pname) {
				return false
			}
		} else if !base.push_byte(out, 'p') || !base.push_u64(out, u64(i)) {
			return false
		}
		if !base.push_string(out, ": ") ||
			!dts_emit_type(st, loc.type_id, false, base.INVALID_TYPE, 0) {
			return false
		}
	}
	ret_abi := fn.abi_mode
	if ret_abi == .Cps && .Fail in fn.effect_flags {
		ret_abi = .Fail
	} else if ret_abi == .Async_Cps && .Fail in fn.effect_flags {
		ret_abi = .Async_Fail
	}
	return base.push_string(out, "): ") && dts_emit_return_abi(st, fn.ret_type, ret_abi, 0) &&
		base.push_string(out, ";\n")
}

@(private = "file")
dts_scan_class_needs :: proc(st: ^Dts_State, fn: core_ir.Core_Func) {
	mod := st.mod
	fields, ok := class_desc_fields(mod, fn.ret_type)
	if !ok {
		return
	}
	for fld in fields {
		ftd := mod.types_table[u32(unwrap_distinct_type(mod, fld.type_id))]
		if ftd.kind != .Fn {
			continue
		}
		is_init := get_str_from_mod(mod, fld.name) == "__init"
		start_p := u32(0) if is_init else u32(1)
		for pi := start_p; pi < u32(ftd.fn_params_len); pi += 1 {
			if int(ftd.fn_params_start + pi) < len(mod.extra) {
				dts_scan_type_needs(st, base.Type_Id(mod.extra[ftd.fn_params_start + pi]), false)
			}
		}
		if !is_init {
			if ftd.fn_abi_mode == .Fail || ftd.fn_abi_mode == .Async_Fail ||
				.Fail in ftd.fn_effects {
				st.needs += {.Result}
			}
			dts_scan_type_needs(st, ftd.fn_ret, false)
		}
	}
}

@(private = "file")
dts_emit_class_params :: proc(
	st: ^Dts_State,
	ftd: core_ir.Core_Type_Desc,
	start_p: u32,
) -> bool {
	mod := st.mod
	out := st.out
	for pi := start_p; pi < u32(ftd.fn_params_len); pi += 1 {
		if pi > start_p && !base.push_string(out, ", ") {
			return false
		}
		p_ty := base.Type_Id(mod.extra[ftd.fn_params_start + pi])
		if !base.push_byte(out, 'p') || !base.push_u64(out, u64(pi - start_p)) ||
			!base.push_string(out, ": ") ||
			!dts_emit_type(st, p_ty, false, base.INVALID_TYPE, 0) {
			return false
		}
	}
	return true
}

@(private = "file")
dts_emit_class_ctor :: proc(st: ^Dts_State, fields: []core_ir.Core_Type_Field) -> bool {
	mod := st.mod
	out := st.out
	if !base.push_string(out, " {\n  constructor(") {
		return false
	}
	has_init := false
	for fld in fields {
		if get_str_from_mod(mod, fld.name) != "__init" {
			continue
		}
		ftd := mod.types_table[u32(unwrap_distinct_type(mod, fld.type_id))]
		if ftd.kind != .Fn {
			continue
		}
		has_init = true
		if !dts_emit_class_params(st, ftd, 0) {
			return false
		}
		break
	}
	if !has_init && !base.push_string(out, "...args: unknown[]") {
		return false
	}
	return base.push_string(out, ");\n")
}

@(private = "file")
dts_emit_class_method :: proc(
	st: ^Dts_State,
	mname: string,
	ftd: core_ir.Core_Type_Desc,
) -> bool {
	mod := st.mod
	out := st.out
	st.poly_seen = {}
	st.poly_max = 0
	st.has_poly = false
	for pi := u32(1); pi < u32(ftd.fn_params_len); pi += 1 {
		if int(ftd.fn_params_start + pi) < len(mod.extra) {
			dts_scan_type_needs(st, base.Type_Id(mod.extra[ftd.fn_params_start + pi]), true)
		}
	}
	dts_scan_type_needs(st, ftd.fn_ret, true)
	prev_allow := st.allow_poly
	st.allow_poly = true
	defer st.allow_poly = prev_allow
	ret_abi := ftd.fn_abi_mode
	if ret_abi == .Cps && .Fail in ftd.fn_effects {
		ret_abi = .Fail
	} else if ret_abi == .Async_Cps && .Fail in ftd.fn_effects {
		ret_abi = .Async_Fail
	}
	return base.push_string(out, "  ") && base.push_string(out, mname) &&
		dts_emit_poly_params(st) && base.push_byte(out, '(') &&
		dts_emit_class_params(st, ftd, 1) && base.push_string(out, "): ") &&
		dts_emit_return_abi(st, ftd.fn_ret, ret_abi, 0) && base.push_string(out, ";\n")
}

@(private = "file")
dts_emit_exported_class :: proc(st: ^Dts_State, ex_idx: int) -> bool {
	mod := st.mod
	out := st.out
	ex := mod.exports[ex_idx]
	cls_name := get_str_from_mod(mod, ex.js_export.class_name)
	fn := mod.funcs[u32(ex.func_id)]
	fields, ok := class_desc_fields(mod, fn.ret_type)
	if !ok {
		return true
	}
	if !base.push_string(out, "export declare class ") || !base.push_string(out, cls_name) {
		return false
	}
	if ex.js_export.extends_name != base.INVALID_STR {
		if ex.js_export.extends_module != base.INVALID_STR {
			alias, _ := class_extends_import_alias(mod, ex_idx)
			if !base.push_string(out, " extends $__ext_cls_") || !base.push_u64(out, u64(alias)) {
				return false
			}
		} else if !base.push_string(out, " extends ") ||
			!base.push_string(out, get_str_from_mod(mod, ex.js_export.extends_name)) {
			return false
		}
	}
	if !dts_emit_class_ctor(st, fields) {
		return false
	}
	for fld in fields {
		mname := get_str_from_mod(mod, fld.name)
		if mname == "__init" {
			continue
		}
		ftd := mod.types_table[u32(unwrap_distinct_type(mod, fld.type_id))]
		if ftd.kind != .Fn {
			continue
		}
		if !dts_emit_class_method(st, mname, ftd) {
			return false
		}
	}
	return base.push_string(out, "}\n")
}

@(private = "file")
dts_emit_class_extends_imports :: proc(st: ^Dts_State) -> bool {
	mod := st.mod
	dts_out := st.out
	for ex, ei in mod.exports {
		alias, is_first := class_extends_import_alias(mod, ei)
		if !is_first {
			continue
		}
		ename := get_str_from_mod(mod, ex.js_export.extends_name)
		emod := get_str_from_mod(mod, ex.js_export.extends_module)
		if !base.push_string(dts_out, "import type { ") || !base.push_string(dts_out, ename) ||
			!base.push_string(dts_out, " as $__ext_cls_") || !base.push_u64(dts_out, u64(alias)) ||
			!base.push_string(dts_out, " } from ") || !base.push_json_string(dts_out, emod) ||
			!base.push_string(dts_out, ";\n") {
			return false
		}
	}
	return true
}

@(private = "file")
dts_emit_default_exports :: proc(st: ^Dts_State) -> bool {
	mod := st.mod
	dts_out := st.out
	for ex in mod.exports {
		if !ex.js_export.export_default {
			continue
		}
		sym := ex.js_export.class_name if ex.js_export.class_name != base.INVALID_STR else ex.name
		dname := get_str_from_mod(mod, sym)
		if len(dname) > 0 && (!base.push_string(dts_out, "export default ") ||
			!base.push_string(dts_out, dname) || !base.push_string(dts_out, ";\n")) {
			return false
		}
	}
	return true
}

@(private = "file")
dts_scan_exports_needs :: proc(st: ^Dts_State) {
	mod := st.mod
	for ex in mod.exports {
		switch ex.kind {
		case .Type:
			dts_scan_type_needs(st, ex.type_id, false)
		case .Global:
			dts_scan_type_needs(st, mod.globals[u32(ex.global_id)].type_id, false)
		case .Func:
			fn := mod.funcs[u32(ex.func_id)]
			if ex.js_export.class_name != base.INVALID_STR {
				dts_scan_class_needs(st, fn)
				if ex.name == ex.js_export.class_name {
					continue
				}
			}
			if fn.abi_mode == .Fail || fn.abi_mode == .Async_Fail || .Fail in fn.effect_flags {
				st.needs += {.Result}
			}
			for i := u32(0); i < u32(fn.params_len) + u32(fn.cap_params_len); i += 1 {
				dts_scan_type_needs(st, mod.locals[fn.params_start + i].type_id, false)
			}
			dts_scan_type_needs(st, fn.ret_type, false)
		}
	}
}

@(private = "file")
dts_emit_all_exports :: proc(st: ^Dts_State) -> bool {
	mod := st.mod
	dts_out := st.out
	for ex, ei in mod.exports {
		switch ex.kind {
		case .Type:
			if !dts_emit_exported_type(st, ex) {
				return false
			}
		case .Global:
			gname := get_str_from_mod(mod, ex.name)
			if len(gname) > 0 && gname[0] != '$' {
				glb := mod.globals[u32(ex.global_id)]
				if !base.push_string(dts_out, "export declare const ") ||
					!base.push_string(dts_out, gname) || !base.push_string(dts_out, ": ") ||
					!dts_emit_type(st, glb.type_id, false, base.INVALID_TYPE, 0) ||
					!base.push_string(dts_out, ";\n") {
					return false
				}
			}
		case .Func:
			if ex.js_export.class_name != base.INVALID_STR {
				if ex.name != ex.js_export.class_name && !dts_emit_exported_func(st, ex) {
					return false
				}
				if !dts_emit_exported_class(st, ei) {
					return false
				}
			} else if !dts_emit_exported_func(st, ex) {
				return false
			}
		}
	}
	return dts_emit_default_exports(st)
}

@(private = "package")
emit_dts_module :: proc(
	mod: ^core_ir.Core_Module,
	dts_out: ^base.Byte_Builder,
	scratch: mem.Allocator,
	sorted_fields: []u32 = nil,
) -> bool {
	assert(mod != nil)
	assert(dts_out != nil)
	ty_n, ok_t := base.int_to_u32(len(mod.types_table))
	if !ok_t {
		return false
	}
	exp_names, alloc_ok := alloc_scratch_slice(scratch, base.Str_Id, ty_n)
	visiting, vis_ok := alloc_scratch_slice(scratch, bool, ty_n)
	defer {
		free_scratch_slice(scratch, exp_names)
		free_scratch_slice(scratch, visiting)
	}
	if !alloc_ok || !vis_ok {
		return false
	}
	st := Dts_State{
		mod = mod, out = dts_out, exported_names = exp_names,
		sorted_field_indices = sorted_fields, visiting = visiting,
	}
	for ex in mod.exports {
		if ex.kind == .Type {
			idx := u32(ex.type_id)
			if idx > 0 && idx < ty_n {
				etd := mod.types_table[idx]
				if etd.is_erased_distinct || etd.kind == .Record || etd.kind == .Variant ||
					etd.kind == .Opaque_Extern {
					exp_names[idx] = ex.name
				}
			}
		}
	}
	dts_scan_exports_needs(&st)
	start_bytes := dts_out.len_bytes
	if !dts_emit_class_extends_imports(&st) || !dts_emit_prelude(&st) ||
		!dts_emit_all_exports(&st) {
		return false
	}
	if dts_out.len_bytes == start_bytes {
		return base.push_string(dts_out, "export {};\n")
	}
	return true
}
