package js_backend

import "exp:base"
import "exp:core_ir"

@(private = "package")
MARSHAL_OUT :: u8(1)

@(private = "package")
MARSHAL_IN :: u8(2)

@(private = "package")
Bound_Val_Kind :: enum u8 {
	Var_Name,
	Param_Idx,
	Global_Ref,
}

@(private = "package")
Bound_Val :: struct {
	kind:      Bound_Val_Kind,
	var_name:  string,
	param_idx: u32,
	global_id: core_ir.Global_Id,
}

@(private = "file")
Marshal_Work_Item :: struct {
	ty_id: base.Type_Id,
	dir:   u8,
}

@(private = "package")
emit_bound_val :: proc(em: ^Js_Emitter, bv: Bound_Val) -> bool {
	switch bv.kind {
	case .Var_Name:
		return js_str(em, bv.var_name)
	case .Param_Idx:
		return js_str(em, "$p") && js_u64(em, u64(bv.param_idx))
	case .Global_Ref:
		return js_global_name(em, bv.global_id)
	}
	unreachable()
}

@(private = "package")
alloc_marshal_tables :: proc(em: ^Js_Emitter, ty_n: u32) -> bool {
	s := em.scratch
	words := u32((u64(ty_n) + 63) / 64)
	ok := true
	em.ty_needs_marshal, ok = alloc_scratch_slice(s, u8, ty_n)
	if !ok {
		return false
	}
	em.marshal_visit_bits, ok = alloc_scratch_slice(s, u64, words)
	if !ok {
		return false
	}
	em.marshal_work_stack, ok = alloc_scratch_slice(s, base.Type_Id, ty_n)
	if !ok {
		return false
	}
	em.marshal_dir, ok = alloc_scratch_slice(s, u8, ty_n)
	if !ok {
		return false
	}
	em.fail_err_types, ok = alloc_scratch_slice(s, bool, ty_n)
	if !ok {
		return false
	}
	em.fail_err_needs_marshal, ok = alloc_scratch_slice(s, bool, ty_n)
	return ok
}

@(private = "package")
destroy_marshal_tables :: proc(em: ^Js_Emitter) {
	s := em.scratch
	free_scratch_slice(s, em.ty_needs_marshal)
	free_scratch_slice(s, em.marshal_visit_bits)
	free_scratch_slice(s, em.marshal_work_stack)
	free_scratch_slice(s, em.marshal_dir)
	free_scratch_slice(s, em.fail_err_types)
	free_scratch_slice(s, em.fail_err_needs_marshal)
}

@(private = "file")
marshal_push_ty :: proc(
	mod: ^core_ir.Core_Module,
	visited: []u64,
	stack: []base.Type_Id,
	top: ^u32,
	raw: base.Type_Id,
) -> bool {
	real := unwrap_distinct_type(mod, raw)
	idx := u32(real)
	if idx == 0 || int(idx) >= len(mod.types_table) {
		return true
	}
	word := idx >> 6
	if int(word) >= len(visited) {
		return false
	}
	bit := u64(1) << (idx & 63)
	if (visited[word] & bit) != 0 {
		return true
	}
	if int(top^) >= len(stack) {
		return false
	}
	visited[word] |= bit
	stack[top^] = real
	top^ += 1
	return true
}

@(private = "file")
marshal_push_ctor_fields :: proc(
	mod: ^core_ir.Core_Module,
	td: core_ir.Core_Type_Desc,
	visited: []u64,
	stack: []base.Type_Id,
	top: ^u32,
) -> bool {
	c_end, c_ok := base.checked_add_u32(td.ctors_start, u32(td.ctors_len))
	if !c_ok || int(c_end) > len(mod.ctors_table) {
		return true
	}
	for ci := td.ctors_start; ci < c_end; ci += 1 {
		c := mod.ctors_table[ci]
		f_end, f_ok := base.checked_add_u32(c.fields_start, u32(c.fields_len))
		if !f_ok || int(f_end) > len(mod.fields_table) {
			continue
		}
		for fi := c.fields_start; fi < f_end; fi += 1 {
			if !marshal_push_ty(mod, visited, stack, top, mod.fields_table[fi].type_id) {
				return false
			}
		}
	}
	return true
}

@(private = "file")
marshal_push_children :: proc(
	mod: ^core_ir.Core_Module,
	td: core_ir.Core_Type_Desc,
	visited: []u64,
	stack: []base.Type_Id,
	top: ^u32,
) -> (bool, bool) {
	switch td.kind {
	case .Int, .Map:
		return true, true
	case .Option:
		if option_needs_box(mod, td.elem_type) {
			return true, true
		}
		return false, marshal_push_ty(mod, visited, stack, top, td.elem_type)
	case .List, .Vector, .Ref:
		return false, marshal_push_ty(mod, visited, stack, top, td.elem_type)
	case .Record, .Tuple:
		end, ok := base.checked_add_u32(td.fields_start, u32(td.fields_len))
		if ok && int(end) <= len(mod.fields_table) {
			for i := td.fields_start; i < end; i += 1 {
				if !marshal_push_ty(mod, visited, stack, top, mod.fields_table[i].type_id) {
					return false, false
				}
			}
		}
		return false, true
	case .Variant, .Error_Union:
		return false, marshal_push_ctor_fields(mod, td, visited, stack, top)
	case .Fn:
		if td.fn_abi_mode != .Pure {
			return true, true
		}
		if !marshal_push_ty(mod, visited, stack, top, td.fn_ret) {
			return false, false
		}
		p_end, p_ok := base.checked_add_u32(td.fn_params_start, u32(td.fn_params_len))
		if p_ok && int(p_end) <= len(mod.extra) {
			for i := td.fn_params_start; i < p_end; i += 1 {
				p_ty := base.Type_Id(mod.extra[i])
				if !marshal_push_ty(mod, visited, stack, top, p_ty) {
					return false, false
				}
			}
		}
		return false, true
	case .Unit, .Never, .Bool, .Float, .String, .Bytes, .Handler, .Fiber, .Channel, .Semaphore,
		.Opaque_Extern, .Poly_Var:
		return false, true
	}
	unreachable()
}

@(private = "package")
type_needs_boundary_marshal_with_buf :: proc(
	mod: ^core_ir.Core_Module,
	root: base.Type_Id,
	visited: []u64,
	stack: []base.Type_Id,
) -> bool {
	for &w in visited {
		w = 0
	}
	top: u32 = 0
	if !marshal_push_ty(mod, visited, stack, &top, root) {
		return true
	}
	for top > 0 {
		top -= 1
		td := mod.types_table[u32(stack[top])]
		needs_now, ok := marshal_push_children(mod, td, visited, stack, &top)
		if needs_now || !ok {
			return true
		}
	}
	return false
}

@(private = "package")
type_needs_boundary_marshal :: proc(mod: ^core_ir.Core_Module, root: base.Type_Id) -> bool {
	visited: [256]u64
	stack: [256]base.Type_Id
	return type_needs_boundary_marshal_with_buf(mod, root, visited[:], stack[:])
}

@(private = "package")
em_type_needs_marshal :: proc(em: ^Js_Emitter, root: base.Type_Id) -> bool {
	real := unwrap_distinct_type(em.mod, root)
	idx := u32(real)
	if idx == 0 || int(idx) >= len(em.ty_needs_marshal) {
		return false
	}
	cached := em.ty_needs_marshal[idx]
	if cached != 0 {
		return cached == 2
	}
	res := type_needs_boundary_marshal_with_buf(
		em.mod, real, em.marshal_visit_bits, em.marshal_work_stack,
	)
	em.ty_needs_marshal[idx] = 2 if res else 1
	return res
}

@(private = "package")
em_type_contains_boxed_option :: proc(em: ^Js_Emitter, root: base.Type_Id) -> bool {
	mod := em.mod
	visited := em.marshal_visit_bits
	stack := em.marshal_work_stack
	for &w in visited {
		w = 0
	}
	top: u32 = 0
	if !marshal_push_ty(mod, visited, stack, &top, root) {
		return true
	}
	for top > 0 {
		top -= 1
		td := mod.types_table[u32(stack[top])]
		if td.kind == .Option && option_needs_box(mod, td.elem_type) {
			return true
		}
		if td.kind == .Map {
			_ = marshal_push_ty(mod, visited, stack, &top, td.elem_type)
			_ = marshal_push_ty(mod, visited, stack, &top, td.value_type)
			continue
		}
		_, ok := marshal_push_children(mod, td, visited, stack, &top)
		if !ok {
			return true
		}
	}
	return false
}

@(private = "package")
em_type_contains_nonempty_record :: proc(em: ^Js_Emitter, root: base.Type_Id) -> bool {
	mod := em.mod
	visited := em.marshal_visit_bits
	stack := em.marshal_work_stack
	for &w in visited {
		w = 0
	}
	top: u32 = 0
	if !marshal_push_ty(mod, visited, stack, &top, root) {
		return true
	}
	for top > 0 {
		top -= 1
		td := mod.types_table[u32(stack[top])]
		switch td.kind {
		case .Record:
			if td.fields_len > 0 {
				return true
			}
		case .Option, .List:
			if !marshal_push_ty(mod, visited, stack, &top, td.elem_type) {
				return true
			}
		case .Tuple:
			end_f := td.fields_start + u32(td.fields_len)
			for i := td.fields_start; i < end_f; i += 1 {
				if !marshal_push_ty(mod, visited, stack, &top, mod.fields_table[i].type_id) {
					return true
				}
			}
		case .Unit, .Never, .Bool, .Int, .Float, .String, .Bytes, .Variant, .Vector, .Map, .Ref,
			.Fn, .Handler, .Error_Union, .Fiber, .Channel, .Semaphore, .Opaque_Extern, .Poly_Var:
		}
	}
	return false
}

@(private = "package")
seed_marshal_type :: proc(em: ^Js_Emitter, raw_ty: base.Type_Id, dir: u8) {
	real := unwrap_distinct_type(em.mod, raw_ty)
	idx := u32(real)
	if idx == 0 || int(idx) >= len(em.marshal_dir) {
		return
	}
	if !em_type_needs_marshal(em, real) {
		return
	}
	em.marshal_dir[idx] |= dir
}

@(private = "file")
enqueue_marshal_item :: proc(
	em: ^Js_Emitter,
	queue: []Marshal_Work_Item,
	tail: ^u32,
	raw_ty: base.Type_Id,
	dir: u8,
) {
	real := unwrap_distinct_type(em.mod, raw_ty)
	idx := u32(real)
	if idx == 0 || int(idx) >= len(em.marshal_dir) || !em_type_needs_marshal(em, real) {
		return
	}
	if (em.marshal_dir[idx] & dir) != 0 {
		return
	}
	em.marshal_dir[idx] |= dir
	assert(int(tail^) < len(queue))
	queue[tail^] = Marshal_Work_Item{ty_id = real, dir = dir}
	tail^ += 1
}

@(private = "file")
seed_fail_err_marshal_queue :: proc(
	em: ^Js_Emitter,
	queue: []Marshal_Work_Item,
	tail: ^u32,
	seeded_fail: ^bool,
) {
	if seeded_fail^ {
		return
	}
	seeded_fail^ = true
	for i := 1; i < len(em.fail_err_types); i += 1 {
		if !em.fail_err_types[i] {
			continue
		}
		ty_id := base.Type_Id(i)
		if em_type_needs_marshal(em, ty_id) {
			em.fail_err_needs_marshal[i] = true
			em.has_fail_err_marshal = true
			enqueue_marshal_item(em, queue, tail, ty_id, MARSHAL_OUT)
		}
	}
}

@(private = "file")
plan_marshal_fn_item :: proc(
	em: ^Js_Emitter,
	td: core_ir.Core_Type_Desc,
	dir: u8,
	queue: []Marshal_Work_Item,
	tail: ^u32,
	seeded_fail: ^bool,
) {
	mod := em.mod
	if dir == MARSHAL_IN {
		em.needs += {.Defect}
	}
	p_dir := MARSHAL_OUT if dir == MARSHAL_IN else MARSHAL_IN
	p_end, p_ok := base.checked_add_u32(td.fn_params_start, u32(td.fn_params_len))
	if p_ok && int(p_end) <= len(mod.extra) {
		for i := td.fn_params_start; i < p_end; i += 1 {
			enqueue_marshal_item(em, queue, tail, base.Type_Id(mod.extra[i]), p_dir)
		}
	}
	enqueue_marshal_item(em, queue, tail, td.fn_ret, dir)
	if dir == MARSHAL_IN {
		if td.fn_abi_mode == .Async || td.fn_abi_mode == .Async_Fail ||
			td.fn_abi_mode == .Async_Cps {
			em.needs += {.Async_Rt, .Fail_Sync}
		}
	} else if dir == MARSHAL_OUT {
		switch td.fn_abi_mode {
		case .Pure:
		case .Fail:
			em.needs += {.Fail_Sync}
			seed_fail_err_marshal_queue(em, queue, tail, seeded_fail)
		case .Async:
			em.needs += {.Async_Rt}
		case .Async_Fail:
			em.needs += {.Async_Rt}
			seed_fail_err_marshal_queue(em, queue, tail, seeded_fail)
		case .Cps:
			em.needs += {.Cps_Rt}
		case .Async_Cps:
			em.needs += {.Async_Cps_Rt}
		}
	}
}

@(private = "file")
plan_marshal_item_step :: proc(
	em: ^Js_Emitter,
	item: Marshal_Work_Item,
	queue: []Marshal_Work_Item,
	tail: ^u32,
	seeded_fail: ^bool,
) {
	mod := em.mod
	td := mod.types_table[u32(item.ty_id)]
	switch td.kind {
	case .Int:
		if item.dir == MARSHAL_IN {
			em.needs += {.Int_In}
		} else {
			em.needs += {.Int_Out}
		}
	case .Map:
		em.needs += {.Map_Boundary}
		enqueue_marshal_item(em, queue, tail, td.elem_type, item.dir)
		enqueue_marshal_item(em, queue, tail, td.value_type, item.dir)
	case .Vector:
		em.needs += {.Vector_Rt}
		enqueue_marshal_item(em, queue, tail, td.elem_type, item.dir)
	case .Option:
		if option_needs_box(mod, td.elem_type) {
			em.needs += {.Option_Nested}
		}
		enqueue_marshal_item(em, queue, tail, td.elem_type, item.dir)
	case .List, .Ref:
		if item.dir == MARSHAL_IN {
			em.needs += {.Defect}
		}
		enqueue_marshal_item(em, queue, tail, td.elem_type, item.dir)
	case .Record, .Tuple:
		if item.dir == MARSHAL_IN {
			em.needs += {.Defect}
		}
		end, ok := base.checked_add_u32(td.fields_start, u32(td.fields_len))
		if ok && int(end) <= len(mod.fields_table) {
			for i := td.fields_start; i < end; i += 1 {
				enqueue_marshal_item(em, queue, tail, mod.fields_table[i].type_id, item.dir)
			}
		}
	case .Variant, .Error_Union:
		if item.dir == MARSHAL_IN {
			em.needs += {.Defect}
		}
		c_end, c_ok := base.checked_add_u32(td.ctors_start, u32(td.ctors_len))
		if c_ok && int(c_end) <= len(mod.ctors_table) {
			for ci := td.ctors_start; ci < c_end; ci += 1 {
				c := mod.ctors_table[ci]
				f_end, f_ok := base.checked_add_u32(c.fields_start, u32(c.fields_len))
				if f_ok && int(f_end) <= len(mod.fields_table) {
					for fi := c.fields_start; fi < f_end; fi += 1 {
						enqueue_marshal_item(em, queue, tail, mod.fields_table[fi].type_id, item.dir)
					}
				}
			}
		}
	case .Fn:
		plan_marshal_fn_item(em, td, item.dir, queue, tail, seeded_fail)
	case .Unit, .Never, .Bool, .Float, .String, .Bytes, .Handler, .Fiber, .Channel, .Semaphore,
		.Opaque_Extern, .Poly_Var:
	}
}

@(private = "package")
finalize_marshal_plan :: proc(em: ^Js_Emitter) -> bool {
	ty_n, ok_n := base.int_to_u32(len(em.mod.types_table))
	if !ok_n {
		em.err = .Invalid_Module
		return false
	}
	cap_q, mul_ok := base.checked_mul_u32(ty_n, 2)
	if !mul_ok {
		em.err = .Scratch_Alloc_Failed
		return false
	}
	queue, q_ok := alloc_scratch_slice(em.scratch, Marshal_Work_Item, cap_q)
	if !q_ok {
		em.err = .Scratch_Alloc_Failed
		return false
	}
	defer free_scratch_slice(em.scratch, queue)
	tail: u32 = 0
	for i := u32(1); i < ty_n; i += 1 {
		d := em.marshal_dir[i]
		if (d & MARSHAL_OUT) != 0 {
			queue[tail] = Marshal_Work_Item{ty_id = base.Type_Id(i), dir = MARSHAL_OUT}
			tail += 1
		}
		if (d & MARSHAL_IN) != 0 {
			queue[tail] = Marshal_Work_Item{ty_id = base.Type_Id(i), dir = MARSHAL_IN}
			tail += 1
		}
	}
	seeded_fail := false
	if em.has_exported_fail_fn {
		seed_fail_err_marshal_queue(em, queue, &tail, &seeded_fail)
	}
	head: u32 = 0
	for head < tail {
		item := queue[head]
		head += 1
		plan_marshal_item_step(em, item, queue, &tail, &seeded_fail)
	}
	return true
}

@(private = "package")
emit_marshal_fn_name :: proc(em: ^Js_Emitter, raw_ty: base.Type_Id, is_in: bool) -> bool {
	real := unwrap_distinct_type(em.mod, raw_ty)
	td := em.mod.types_table[u32(real)]
	if td.kind == .Int {
		return js_str(em, "$inInt" if is_in else "$outInt")
	}
	return js_str(em, "$mI" if is_in else "$mO") && js_u64(em, u64(real))
}

@(private = "package")
emit_marshal_call_expr :: proc(
	em: ^Js_Emitter,
	ty_id: base.Type_Id,
	is_in: bool,
	bv: Bound_Val,
) -> bool {
	if !em_type_needs_marshal(em, ty_id) {
		return emit_bound_val(em, bv)
	}
	return emit_marshal_fn_name(em, ty_id, is_in) && js_byte(em, '(') &&
		emit_bound_val(em, bv) && js_byte(em, ')')
}

@(private = "file")
emit_marshal_prop_val :: proc(
	em: ^Js_Emitter,
	ty_id: base.Type_Id,
	is_in: bool,
	is_pos: bool,
	pos_idx: u32,
	fld: core_ir.Core_Type_Field,
) -> bool {
	needs := em_type_needs_marshal(em, ty_id)
	if needs && (!emit_marshal_fn_name(em, ty_id, is_in) || !js_byte(em, '(')) {
		return false
	}
	if !js_byte(em, 'v') {
		return false
	}
	if is_pos {
		if !js_str(em, "._") || !js_u64(em, u64(pos_idx)) {
			return false
		}
	} else if !js_prop_access_field(em, fld) {
		return false
	}
	return !needs || js_byte(em, ')')
}

@(private = "file")
emit_marshal_rec_tuple_body :: proc(
	em: ^Js_Emitter,
	td: core_ir.Core_Type_Desc,
	is_in: bool,
) -> bool {
	mod := em.mod
	if is_in {
		tag := "Tuple" if td.kind == .Tuple else "Record"
		if !js_str(em, "  if (!v || typeof v !== \"object\") $defect(\"Extern_Contract\", \"") ||
			!js_str(em, tag) || !js_str(em, "\");\n") {
			return false
		}
	}
	if !js_str(em, "  return { ") {
		return false
	}
	cnt := u32(td.fields_len)
	for i := u32(0); i < cnt; i += 1 {
		if i > 0 && !js_str(em, ", ") {
			return false
		}
		if td.kind == .Tuple {
			fld := mod.fields_table[td.fields_start + i]
			if !js_byte(em, '_') || !js_u64(em, u64(i)) || !js_str(em, ": ") ||
				!emit_marshal_prop_val(em, fld.type_id, is_in, true, i, fld) {
				return false
			}
		} else {
			f_idx := em_sorted_field_idx(em, td.fields_start, cnt, i)
			fld := mod.fields_table[td.fields_start + f_idx]
			if !js_field_key(em, fld) || !js_str(em, ": ") ||
				!emit_marshal_prop_val(em, fld.type_id, is_in, false, f_idx, fld) {
				return false
			}
		}
	}
	return js_str(em, " };\n")
}

@(private = "file")
emit_marshal_variant_ctor :: proc(
	em: ^Js_Emitter,
	c: core_ir.Core_Ctor_Desc,
	layout: Variant_Layout_Kind,
	max_arity: u16,
	is_in: bool,
) -> bool {
	mod := em.mod
	if !js_str(em, "    case ") || !js_u64(em, u64(c.tag)) || !js_str(em, ": return ") {
		return false
	}
	if !is_in && c.fields_len == 0 && layout == .Named_Small {
		return js_str(em, "v;\n")
	}
	if !js_str(em, "{ $tag: ") || !js_u64(em, u64(c.tag)) {
		return false
	}
	for fi := u32(0); fi < u32(c.fields_len); fi += 1 {
		fld := mod.fields_table[c.fields_start + fi]
		if !js_str(em, ", ") {
			return false
		}
		named := layout == .Named_Small && c.has_named_fields
		if named {
			if !js_field_key(em, fld) {
				return false
			}
		} else if !js_byte(em, '_') || !js_u64(em, u64(fi)) {
			return false
		}
		if !js_str(em, ": ") || !emit_marshal_prop_val(em, fld.type_id, is_in, !named, fi, fld) {
			return false
		}
	}
	if layout == .Positional_Wide && max_arity <= 4 {
		for pad := u32(c.fields_len); pad < u32(max_arity); pad += 1 {
			if !js_str(em, ", _") || !js_u64(em, u64(pad)) || !js_str(em, ": undefined") {
				return false
			}
		}
	}
	return js_str(em, " };\n")
}

@(private = "file")
emit_marshal_variant_body :: proc(
	em: ^Js_Emitter,
	td: core_ir.Core_Type_Desc,
	is_in: bool,
) -> bool {
	mod := em.mod
	if td.ctors_len == 0 {
		return js_str(em, "  return v;\n")
	}
	layout, max_arity := get_variant_layout(mod, td)
	if layout == .Enum_Int {
		if is_in {
			if !js_str(em, "  if (typeof v !== \"number\" || !Number.isInteger(v)) ") ||
				!js_str(em, "$defect(\"Extern_Contract\", \"Variant\");\n") {
				return false
			}
		}
		return js_str(em, "  return v;\n")
	}
	if is_in {
		if !js_str(em, "  if (!v || typeof v !== \"object\") ") ||
			!js_str(em, "$defect(\"Extern_Contract\", \"Variant\");\n") {
			return false
		}
	}
	if layout == .Struct_Plain {
		c := mod.ctors_table[td.ctors_start]
		if !js_str(em, "  if ($ms.has(v)) return $ms.get(v);\n  const $o = {};\n") ||
			!js_str(em, "  $ms.set(v, $o);\n  try {\n") {
			return false
		}
		for fi := u32(0); fi < u32(c.fields_len); fi += 1 {
			fld := mod.fields_table[c.fields_start + fi]
			named := c.has_named_fields
			if !js_str(em, "    $o") {
				return false
			}
			if named {
				fnm := get_str_from_mod(mod, fld.name)
				if !emit_extern_prop_access(em, fnm) {
					return false
				}
			} else if !js_str(em, "._") || !js_u64(em, u64(fi)) {
				return false
			}
			if !js_str(em, " = ") || !emit_marshal_prop_val(em, fld.type_id, is_in, !named, fi, fld) ||
				!js_str(em, ";\n") {
				return false
			}
		}
		return js_str(em, "    return $o;\n  } finally { $ms.delete(v); }\n")
	}
	if !js_str(em, "  switch (v.$tag) {\n") {
		return false
	}
	c_end := td.ctors_start + u32(td.ctors_len)
	for ci := td.ctors_start; ci < c_end; ci += 1 {
		if !emit_marshal_variant_ctor(em, mod.ctors_table[ci], layout, max_arity, is_in) {
			return false
		}
	}
	if is_in {
		return js_str(em, "    default: $defect(\"Extern_Contract\", \"Variant\");\n  }\n")
	}
	return js_str(em, "    default: return v;\n  }\n")
}

@(private = "file")
emit_marshal_map_body :: proc(
	em: ^Js_Emitter,
	td: core_ir.Core_Type_Desc,
	is_in: bool,
) -> bool {
	kn := em_type_needs_marshal(em, td.elem_type)
	vn := em_type_needs_marshal(em, td.value_type)
	if !js_str(em, "  return $inMap(v" if is_in else "  return $outMap(v") {
		return false
	}
	if kn || vn {
		if !js_str(em, ", ") {
			return false
		}
		if kn {
			if !emit_marshal_fn_name(em, td.elem_type, is_in) {
				return false
			}
		} else if !js_byte(em, '0') {
			return false
		}
		if vn {
			if !js_str(em, ", ") || !emit_marshal_fn_name(em, td.value_type, is_in) {
				return false
			}
		}
	}
	return js_str(em, ");\n")
}

@(private = "file")
emit_marshal_container_body :: proc(
	em: ^Js_Emitter,
	td: core_ir.Core_Type_Desc,
	is_in: bool,
) -> bool {
	switch td.kind {
	case .Option:
		elem_needs := em_type_needs_marshal(em, td.elem_type)
		if !option_needs_box(em.mod, td.elem_type) {
			return js_str(em, "  return v === undefined ? undefined : ") &&
				emit_marshal_fn_name(em, td.elem_type, is_in) && js_str(em, "(v);\n")
		}
		if !is_in {
			if !elem_needs {
				return js_str(em, "  return v;\n")
			}
			return js_str(em, "  return v === undefined || v instanceof $Opt ? v : ") &&
				emit_marshal_fn_name(em, td.elem_type, false) && js_str(em, "(v);\n")
		}
		if !js_str(em, "  if (v === undefined || v instanceof $Opt) return v;\n") ||
			!js_str(em, "  if (v && typeof v === \"object\" && typeof v.d === \"number\" && ") ||
			!js_str(em, "Object.keys(v).length === 1) return new $Opt(v.d);\n") {
			return false
		}
		if !elem_needs {
			return js_str(em, "  return v;\n")
		}
		return js_str(em, "  return ") && emit_marshal_fn_name(em, td.elem_type, true) &&
			js_str(em, "(v);\n")
	case .List:
		if is_in && !js_str(em, "  if (!Array.isArray(v)) $defect(\"Extern_Contract\", \"List\");\n") {
			return false
		}
		return js_str(em, "  const $o = new Array(v.length);\n") &&
			js_str(em, "  for (let $i = 0; $i < v.length; $i++) $o[$i] = ") &&
			emit_marshal_fn_name(em, td.elem_type, is_in) && js_str(em, "(v[$i]);\n  return $o;\n")
	case .Map:
		return emit_marshal_map_body(em, td, is_in)
	case .Vector:
		if is_in && !js_str(em, "  if (!v || !v.$vec) $defect(\"Extern_Contract\", \"Vector\");\n") {
			return false
		}
		return js_str(em, "  const $a = $vL(v), $o = new Array($a.length);\n") &&
			js_str(em, "  for (let $i = 0; $i < $a.length; $i++) $o[$i] = ") &&
			emit_marshal_fn_name(em, td.elem_type, is_in) &&
			js_str(em, "($a[$i]);\n  return $vF($o);\n")
	case .Ref:
		if is_in &&
			!js_str(em, "  if (!v || typeof v !== \"object\") $defect(\"Extern_Contract\", \"Ref\");\n") {
			return false
		}
		return js_str(em, "  return { v: ") && emit_marshal_fn_name(em, td.elem_type, is_in) &&
			js_str(em, "(v.v) };\n")
	case .Unit, .Never, .Bool, .Int, .Float, .String, .Bytes, .Record, .Tuple, .Variant, .Fn,
		.Handler, .Error_Union, .Fiber, .Channel, .Semaphore, .Opaque_Extern, .Poly_Var:
		unreachable()
	}
	unreachable()
}

@(private = "file")
emit_marshal_fn_args :: proc(
	em: ^Js_Emitter,
	td: core_ir.Core_Type_Desc,
	p_is_in: bool,
	has_prev: bool,
) -> bool {
	for i := u32(0); i < u32(td.fn_params_len); i += 1 {
		if (has_prev || i > 0) && !js_str(em, ", ") {
			return false
		}
		p_ty := base.Type_Id(em.mod.extra[td.fn_params_start + i])
		if em_type_needs_marshal(em, p_ty) {
			if !emit_marshal_fn_name(em, p_ty, p_is_in) || !js_str(em, "($a") ||
				!js_u64(em, u64(i)) || !js_byte(em, ')') {
				return false
			}
		} else if !js_str(em, "$a") || !js_u64(em, u64(i)) {
			return false
		}
	}
	return true
}

@(private = "file")
emit_marshal_fn_out_abi :: proc(em: ^Js_Emitter, td: core_ir.Core_Type_Desc) -> bool {
	is_as := td.fn_abi_mode == .Async || td.fn_abi_mode == .Async_Fail
	if !js_str(em, " { ") {
		return false
	}
	if is_as && !js_str(em, "const $f = $rootFiber(null); ") {
		return false
	}
	if !js_str(em, "const $r = ") || (is_as && !js_str(em, "await ")) || !js_str(em, "v(") ||
		(is_as && !js_str(em, "$f")) || !emit_marshal_fn_args(em, td, true, is_as) ||
		!js_str(em, "); ") {
		return false
	}
	rbv := Bound_Val{kind = .Var_Name, var_name = "$r"}
	if td.fn_abi_mode == .Fail {
		err_e := "$mErr($k, $e)" if em.has_fail_err_marshal else "$e"
		return js_str(em, "if ($r === $FAIL) { const $k = $err.k, $e = $err.v; $err.k = 0; ") &&
			js_str(em, "$err.v = undefined; return { $ok: false, error: ") &&
			js_str(em, err_e) && js_str(em, " }; } return { $ok: true, value: ") &&
			emit_marshal_call_expr(em, td.fn_ret, false, rbv) && js_str(em, " }; };\n")
	}
	if td.fn_abi_mode == .Async_Fail {
		err_e := "$mErr($f.errK, $f.errV)" if em.has_fail_err_marshal else "$f.errV"
		return js_str(em, "if ($r === $FAIL) { if ($f.errK === $CANCEL) ") &&
			js_str(em, "$defect(\"Panic\", \"cancelled\"); return { $ok: false, error: ") &&
			js_str(em, err_e) && js_str(em, " }; } return { $ok: true, value: ") &&
			emit_marshal_call_expr(em, td.fn_ret, false, rbv) && js_str(em, " }; };\n")
	}
	return js_str(em, "if ($r === $FAIL) $defect(\"Panic\", \"cancelled\"); return ") &&
		emit_marshal_call_expr(em, td.fn_ret, false, rbv) && js_str(em, "; };\n")
}

@(private = "file")
emit_marshal_fn_body :: proc(em: ^Js_Emitter, td: core_ir.Core_Type_Desc, is_in: bool) -> bool {
	if is_in {
		if !js_str(em, "  if (typeof v !== \"function\") $defect(\"Extern_Contract\", \"Fn\");\n") {
			return false
		}
	}
	is_as := td.fn_abi_mode == .Async || td.fn_abi_mode == .Async_Fail
	if !js_str(em, "  return ") || (is_as && !js_str(em, "async ")) || !js_byte(em, '(') {
		return false
	}
	if is_in && is_as && !js_str(em, "$f") {
		return false
	}
	for i := u32(0); i < u32(td.fn_params_len); i += 1 {
		if ((is_in && is_as) || i > 0) && !js_str(em, ", ") {
			return false
		}
		if !js_str(em, "$a") || !js_u64(em, u64(i)) {
			return false
		}
	}
	if !js_str(em, ") =>") {
		return false
	}
	if !is_in && td.fn_abi_mode != .Pure && td.fn_abi_mode != .Cps && td.fn_abi_mode != .Async_Cps {
		return emit_marshal_fn_out_abi(em, td)
	}
	ret_needs := em_type_needs_marshal(em, td.fn_ret)
	if is_in && is_as {
		if !js_str(em, " { const $r = await v(") || !emit_marshal_fn_args(em, td, !is_in, false) ||
			!js_str(em, "); if ($cF($f)) return $FAIL; return ") {
			return false
		}
		if ret_needs && (!emit_marshal_fn_name(em, td.fn_ret, is_in) || !js_byte(em, '(')) {
			return false
		}
		if !js_str(em, "$r") || (ret_needs && !js_byte(em, ')')) {
			return false
		}
		return js_str(em, "; };\n")
	}
	if !js_byte(em, ' ') {
		return false
	}
	if ret_needs && (!emit_marshal_fn_name(em, td.fn_ret, is_in) || !js_byte(em, '(')) {
		return false
	}
	if !js_str(em, "v(") || !emit_marshal_fn_args(em, td, !is_in, false) || !js_byte(em, ')') {
		return false
	}
	if ret_needs && !js_byte(em, ')') {
		return false
	}
	return js_str(em, ";\n")
}

@(private = "file")
emit_one_marshal_helper :: proc(em: ^Js_Emitter, ty_id: base.Type_Id, is_in: bool) -> bool {
	td := em.mod.types_table[u32(ty_id)]
	if td.kind == .Int {
		return true
	}
	if !js_str(em, "function ") || !emit_marshal_fn_name(em, ty_id, is_in) ||
		!js_str(em, "(v) {\n") {
		return false
	}
	ok: bool
	switch td.kind {
	case .Record, .Tuple:
		ok = emit_marshal_rec_tuple_body(em, td, is_in)
	case .Variant, .Error_Union:
		ok = emit_marshal_variant_body(em, td, is_in)
	case .Option, .List, .Map, .Vector, .Ref:
		ok = emit_marshal_container_body(em, td, is_in)
	case .Fn:
		ok = emit_marshal_fn_body(em, td, is_in)
	case .Unit, .Never, .Bool, .Int, .Float, .String, .Bytes, .Handler, .Fiber, .Channel,
		.Semaphore, .Opaque_Extern, .Poly_Var:
		ok = js_str(em, "  return v;\n")
	}
	return ok && js_str(em, "}\n")
}

@(private = "file")
emit_fail_err_marshal_helper :: proc(em: ^Js_Emitter) -> bool {
	if !em.has_fail_err_marshal {
		return true
	}
	if !js_str(em, "function $mErr(k, v) {\n") ||
		!js_str(em, "  if (v && typeof v === \"object\" && \"$etag\" in v && \"$ev\" in v) ") ||
		!js_str(em, "return $mErr(v.$etag, v.$ev);\n  switch (k) {\n") {
		return false
	}
	for i := 1; i < len(em.fail_err_needs_marshal); i += 1 {
		if !em.fail_err_needs_marshal[i] {
			continue
		}
		if !js_str(em, "    case ") || !js_u64(em, u64(i)) || !js_str(em, ": return ") ||
			!emit_marshal_fn_name(em, base.Type_Id(i), false) || !js_str(em, "(v);\n") {
			return false
		}
	}
	return js_str(em, "    default: return v;\n  }\n}\n")
}

@(private = "package")
emit_marshal_helpers :: proc(em: ^Js_Emitter) -> bool {
	needs_ms := false
	for i := 1; i < len(em.marshal_dir); i += 1 {
		if em.marshal_dir[i] == 0 {
			continue
		}
		td := em.mod.types_table[i]
		if td.kind == .Variant {
			layout, _ := get_variant_layout(em.mod, td)
			if layout == .Struct_Plain {
				needs_ms = true
				break
			}
		}
	}
	if needs_ms && !js_str(em, "const $ms = new Map();\n") {
		return false
	}
	for i := 1; i < len(em.marshal_dir); i += 1 {
		d := em.marshal_dir[i]
		if (d & MARSHAL_OUT) != 0 && !emit_one_marshal_helper(em, base.Type_Id(i), false) {
			return false
		}
		if (d & MARSHAL_IN) != 0 && !emit_one_marshal_helper(em, base.Type_Id(i), true) {
			return false
		}
	}
	return emit_fail_err_marshal_helper(em)
}
