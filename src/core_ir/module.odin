package core_ir

import "core:mem"
import "exp:base"

Core_Node_Data :: struct {
	a: u32,
	b: u32,
}

Core_Origin :: struct {
	module_id: base.Module_Id,
	span:      base.Byte_Span,
}

Core_Local :: struct {
	name:       base.Str_Id,
	type_id:    base.Type_Id,
	ownership:  Ownership_Mode,
	escape:     Escape_Mode,
	is_affine:  bool,
	is_mutated: bool,
	is_cap:     bool,
}

Core_Func :: struct {
	id:               base.Func_Id,
	name:             base.Str_Id,
	params_start:     u32,
	cap_params_start: u32,
	locals_start:     u32,
	ret_type:         base.Type_Id,
	body:             base.Core_Id,
	span:             base.Byte_Span,
	extern_idx:       u32,
	source_fn_id:     base.Func_Id,
	params_len:       u16,
	cap_params_len:   u16,
	locals_len:       u16,
	effect_flags:     Effect_Flags,
	abi_mode:         Abi_Mode,
	flags:            Core_Flags,
	no_uip_ops:       bool,
}

Core_Global :: struct {
	id:      Global_Id,
	name:    base.Str_Id,
	type_id: base.Type_Id,
	init:    base.Core_Id,
	span:    base.Byte_Span,
	flags:   Core_Flags,
}

Core_Effect_Op_Desc :: struct {
	name:          base.Str_Id,
	params_start:  u32,
	params_len:    u16,
	ret_type:      base.Type_Id,
	is_abortive:   bool,
	is_resumable:  bool,
	is_multi_shot: bool,
}

Core_Effect_Desc :: struct {
	id:            base.Effect_Id,
	name:          base.Str_Id,
	ops_start:     u32,
	ops_len:       u16,
	default_shape: Handler_Shape,
	span:          base.Byte_Span,
}

Core_Handler_Clause :: struct {
	op_index:           u16,
	clause_fn:          base.Func_Id,
	is_tail_resumptive: bool,
	uses_resume:        bool,
	is_multi_shot:      bool,
}

Core_Handler_Desc :: struct {
	id:            base.Handler_Id,
	name:          base.Str_Id,
	effect_id:     base.Effect_Id,
	shape:         Handler_Shape,
	clauses_start: u32,
	clauses_len:   u16,
	return_fn:     base.Func_Id,
	span:          base.Byte_Span,
}

Core_Extern_Desc :: struct {
	id:           Extern_Id,
	name:         base.Str_Id,
	params_start: u32,
	params_len:   u16,
	ret_type:     base.Type_Id,
	effect_flags: Effect_Flags,
	abi_mode:     Abi_Mode,
	target_meta:  Extern_Target_Meta,
	span:         base.Byte_Span,
}

Core_Test_Desc :: struct {
	name:  base.Str_Id,
	fn_id: base.Func_Id,
	span:  base.Byte_Span,
}

Core_Export_Desc :: struct {
	name:      base.Str_Id,
	kind:      Core_Export_Kind,
	func_id:   base.Func_Id,
	global_id: Global_Id,
	type_id:   base.Type_Id,
	js_export: Js_Export_Meta,
	span:      base.Byte_Span,
}

Record_Field_Update :: struct {
	name:        base.Str_Id,
	field_index: u32,
	value:       base.Core_Id,
}

Switch_Tag_Arm :: struct {
	tag:  u32,
	body: base.Core_Id,
}

Handle_Binding :: struct {
	cap_local:    Local_Id,
	handler_expr: base.Core_Id,
}

Core_Module :: struct {
	ops:             []Core_Op,
	flags:           []Core_Flags,
	eff_flags:       []Effect_Flags,
	abi_modes:       []Abi_Mode,
	types:           []base.Type_Id,
	data:            []Core_Node_Data,
	spans:           []base.Byte_Span,
	origins:         []Core_Origin,
	extra:           []u32,
	int_pool:        []i64,
	float_pool:      []f64,
	str_pool:        []u8,
	funcs:           []Core_Func,
	locals:          []Core_Local,
	globals:         []Core_Global,
	types_table:     []Core_Type_Desc,
	ctors_table:     []Core_Ctor_Desc,
	fields_table:    []Core_Type_Field,
	effects:         []Core_Effect_Desc,
	effect_ops:      []Core_Effect_Op_Desc,
	handlers:        []Core_Handler_Desc,
	handler_clauses: []Core_Handler_Clause,
	externs:         []Core_Extern_Desc,
	tests:           []Core_Test_Desc,
	exports:         []Core_Export_Desc,
	interner:        ^base.String_Interner,
	module_id:       base.Module_Id,
	name:            base.Str_Id,
}

Pool_Buf :: struct($T: typeid) {
	items: []T,
	count: u32,
	max:   u32,
}

Core_Builder :: struct {
	arena:           mem.Allocator,
	interner:        ^base.String_Interner,
	counters:        ^base.Work_Counters,
	module_id:       base.Module_Id,
	name:            base.Str_Id,
	node_count:      u32,
	node_cap:        u32,
	max_nodes:       u32,
	ops:             []Core_Op,
	flags:           []Core_Flags,
	eff_flags:       []Effect_Flags,
	abi_modes:       []Abi_Mode,
	types:           []base.Type_Id,
	data:            []Core_Node_Data,
	spans:           []base.Byte_Span,
	origins:         []Core_Origin,
	extra:           Pool_Buf(u32),
	int_pool:        Pool_Buf(i64),
	float_pool:      Pool_Buf(f64),
	str_pool:        Pool_Buf(u8),
	funcs:           Pool_Buf(Core_Func),
	locals:          Pool_Buf(Core_Local),
	globals:         Pool_Buf(Core_Global),
	types_table:     Pool_Buf(Core_Type_Desc),
	ctors_table:     Pool_Buf(Core_Ctor_Desc),
	fields_table:    Pool_Buf(Core_Type_Field),
	effects:         Pool_Buf(Core_Effect_Desc),
	effect_ops:      Pool_Buf(Core_Effect_Op_Desc),
	handlers:        Pool_Buf(Core_Handler_Desc),
	handler_clauses: Pool_Buf(Core_Handler_Clause),
	externs:         Pool_Buf(Core_Extern_Desc),
	tests:           Pool_Buf(Core_Test_Desc),
	exports:         Pool_Buf(Core_Export_Desc),
}

@(private = "file")
grow_slice :: proc(
	alloc: mem.Allocator,
	old_slice: []$T,
	new_cap: u32,
) -> ([]T, bool) {
	assert(alloc.procedure != nil)
	assert(new_cap > u32(len(old_slice)))
	new_bytes, mul_ok := base.checked_mul_u32(new_cap, u32(size_of(T)))
	if !mul_ok {
		return nil, false
	}
	raw_buf: []byte
	err: mem.Allocator_Error
	if len(old_slice) == 0 {
		raw_buf, err = alloc.procedure(
			alloc.data,
			.Alloc_Non_Zeroed,
			int(new_bytes),
			align_of(T),
			nil,
			0,
		)
	} else {
		raw_buf, err = alloc.procedure(
			alloc.data,
			.Resize_Non_Zeroed,
			int(new_bytes),
			align_of(T),
			raw_data(old_slice),
			len(old_slice) * size_of(T),
		)
	}
	if err != nil {
		return nil, false
	}
	return ([^]T)(raw_data(raw_buf))[:new_cap], true
}

@(private = "file")
free_slice :: proc(alloc: mem.Allocator, slice: []$T) {
	if len(slice) > 0 && alloc.procedure != nil {
		mem.free_with_size(raw_data(slice), len(slice) * size_of(T), alloc)
	}
}

@(private = "file")
compute_next_cap :: proc(cur_cap: u32, needed: u32, max_cap: u32, min_cap: u32) -> (u32, bool) {
	if needed > max_cap {
		return 0, false
	}
	if needed <= cur_cap {
		return cur_cap, true
	}
	next_cap := max(min_cap, cur_cap)
	if next_cap > max_cap {
		next_cap = max_cap
	}
	for next_cap < needed {
		factor := u32(4) if next_cap <= 8192 else u32(2)
		if next_cap > max_cap / factor {
			next_cap = max_cap
			break
		}
		next_cap *= factor
	}
	assert(next_cap >= needed && next_cap <= max_cap)
	return next_cap, true
}

@(private = "file")
pool_buf_reserve :: proc(
	buf: ^Pool_Buf($T),
	alloc: mem.Allocator,
	add_count: u32,
) -> (u32, bool) {
	assert(buf != nil)
	assert(buf.count <= u32(len(buf.items)))
	needed, add_ok := base.checked_add_u32(buf.count, add_count)
	if !add_ok || needed > buf.max {
		return 0, false
	}
	if needed > u32(len(buf.items)) {
		next_cap, cap_ok := compute_next_cap(u32(len(buf.items)), needed, buf.max, 16)
		if !cap_ok {
			return 0, false
		}
		grown, grow_ok := grow_slice(alloc, buf.items, next_cap)
		if !grow_ok {
			return 0, false
		}
		buf.items = grown
	}
	start := buf.count
	buf.count = needed
	return start, true
}

@(private = "file")
pool_buf_push :: proc(buf: ^Pool_Buf($T), alloc: mem.Allocator, value: T) -> (u32, bool) {
	idx, ok := pool_buf_reserve(buf, alloc, 1)
	if !ok {
		return 0, false
	}
	buf.items[idx] = value
	return idx, true
}

@(private = "file")
pool_buf_push_slice :: proc(
	buf: ^Pool_Buf($T),
	alloc: mem.Allocator,
	values: []T,
) -> (u32, bool) {
	count, count_ok := base.int_to_u32(len(values))
	if !count_ok {
		return 0, false
	}
	if count == 0 {
		return buf.count, true
	}
	start, ok := pool_buf_reserve(buf, alloc, count)
	if !ok {
		return 0, false
	}
	copy(buf.items[start:start + count], values)
	return start, true
}

@(private = "file")
pool_buf_destroy :: proc(buf: ^Pool_Buf($T), alloc: mem.Allocator) {
	free_slice(alloc, buf.items)
	buf.items = nil
	buf.count = 0
}

@(private = "file")
builder_ensure_node_capacity :: proc(
	b: ^Core_Builder,
	needed: u32,
	exact := false,
) -> bool {
	if needed <= b.node_cap {
		return true
	}
	next_cap := needed
	if !exact {
		cap_ok: bool
		next_cap, cap_ok = compute_next_cap(b.node_cap, needed, b.max_nodes, 32)
		if !cap_ok {
			return false
		}
	} else if next_cap > b.max_nodes {
		return false
	}
	new_ops, ok0 := grow_slice(b.arena, b.ops, next_cap)
	if !ok0 {
		return false
	}
	b.ops = new_ops
	new_flags, ok1 := grow_slice(b.arena, b.flags, next_cap)
	if !ok1 {
		return false
	}
	b.flags = new_flags
	new_eff, ok2 := grow_slice(b.arena, b.eff_flags, next_cap)
	if !ok2 {
		return false
	}
	b.eff_flags = new_eff
	new_abi, ok3 := grow_slice(b.arena, b.abi_modes, next_cap)
	if !ok3 {
		return false
	}
	b.abi_modes = new_abi
	new_types, ok4 := grow_slice(b.arena, b.types, next_cap)
	if !ok4 {
		return false
	}
	b.types = new_types
	new_data, ok5 := grow_slice(b.arena, b.data, next_cap)
	if !ok5 {
		return false
	}
	b.data = new_data
	new_spans, ok6 := grow_slice(b.arena, b.spans, next_cap)
	if !ok6 {
		return false
	}
	b.spans = new_spans
	new_origins, ok7 := grow_slice(b.arena, b.origins, next_cap)
	if !ok7 {
		return false
	}
	b.origins = new_origins
	b.node_cap = next_cap
	return true
}

@(private = "file")
builder_init_sentinels :: proc(b: ^Core_Builder) -> bool {
	if !builder_ensure_node_capacity(b, 1) {
		return false
	}
	b.ops[0] = .Invalid
	b.flags[0] = {}
	b.eff_flags[0] = {}
	b.abi_modes[0] = .Pure
	b.types[0] = base.INVALID_TYPE
	b.data[0] = {}
	b.spans[0] = {}
	b.origins[0] = {}
	b.node_count = 1
	ok := true
	_, ok_fn := pool_buf_push(&b.funcs, b.arena, Core_Func{})
	ok = ok && ok_fn
	_, ok_loc := pool_buf_push(&b.locals, b.arena, Core_Local{})
	ok = ok && ok_loc
	_, ok_glb := pool_buf_push(&b.globals, b.arena, Core_Global{})
	ok = ok && ok_glb
	_, ok_ty := pool_buf_push(&b.types_table, b.arena, Core_Type_Desc{})
	ok = ok && ok_ty
	_, ok_eff := pool_buf_push(&b.effects, b.arena, Core_Effect_Desc{})
	ok = ok && ok_eff
	_, ok_hdl := pool_buf_push(&b.handlers, b.arena, Core_Handler_Desc{})
	ok = ok && ok_hdl
	_, ok_ext := pool_buf_push(&b.externs, b.arena, Core_Extern_Desc{})
	ok = ok && ok_ext
	return ok
}

builder_init :: proc(
	b: ^Core_Builder,
	arena: mem.Allocator,
	interner: ^base.String_Interner,
	module_id: base.Module_Id = base.Module_Id(1),
	name: base.Str_Id = base.INVALID_STR,
	counters: ^base.Work_Counters = nil,
	max_nodes: u32 = MAX_CORE_NODES_PER_MODULE,
) -> bool {
	assert(b != nil)
	assert(arena.procedure != nil)
	b^ = Core_Builder{
		arena           = arena,
		interner        = interner,
		counters        = counters,
		module_id       = module_id,
		name            = name,
		max_nodes       = max_nodes,
		extra           = Pool_Buf(u32){max = MAX_CORE_EXTRA},
		int_pool        = Pool_Buf(i64){max = MAX_CORE_POOL_ITEMS},
		float_pool      = Pool_Buf(f64){max = MAX_CORE_POOL_ITEMS},
		str_pool        = Pool_Buf(u8){max = MAX_CORE_STR_BYTES},
		funcs           = Pool_Buf(Core_Func){max = MAX_CORE_FUNCS},
		locals          = Pool_Buf(Core_Local){max = MAX_CORE_LOCALS},
		globals         = Pool_Buf(Core_Global){max = MAX_CORE_FUNCS},
		types_table     = Pool_Buf(Core_Type_Desc){max = MAX_CORE_TYPES},
		ctors_table     = Pool_Buf(Core_Ctor_Desc){max = MAX_CORE_CTORS},
		fields_table    = Pool_Buf(Core_Type_Field){max = MAX_CORE_FIELDS},
		effects         = Pool_Buf(Core_Effect_Desc){max = MAX_CORE_TYPES},
		effect_ops      = Pool_Buf(Core_Effect_Op_Desc){max = MAX_CORE_CTORS},
		handlers        = Pool_Buf(Core_Handler_Desc){max = MAX_CORE_TYPES},
		handler_clauses = Pool_Buf(Core_Handler_Clause){max = MAX_CORE_CTORS},
		externs         = Pool_Buf(Core_Extern_Desc){max = MAX_CORE_FUNCS},
		tests           = Pool_Buf(Core_Test_Desc){max = MAX_CORE_FUNCS},
		exports         = Pool_Buf(Core_Export_Desc){max = MAX_CORE_FUNCS},
	}
	if !builder_init_sentinels(b) {
		builder_destroy(b)
		return false
	}
	return true
}

@(private = "file")
pool_buf_pre_size :: proc(buf: ^Pool_Buf($T), alloc: mem.Allocator, target: u32) -> bool {
	if target <= u32(len(buf.items)) {
		return true
	}
	capped := min(target, buf.max)
	grown, ok := grow_slice(alloc, buf.items, capped)
	if !ok {
		return false
	}
	buf.items = grown
	return true
}

builder_pre_size :: proc(
	b: ^Core_Builder,
	node_hint: u32,
	extra_hint: u32,
	local_hint: u32,
	fn_hint: u32,
	type_hint: u32,
) -> bool {
	assert(b != nil)
	if node_hint > b.node_cap {
		if !builder_ensure_node_capacity(b, min(node_hint, b.max_nodes), true) {
			return false
		}
	}
	return pool_buf_pre_size(&b.extra, b.arena, extra_hint) &&
		pool_buf_pre_size(&b.locals, b.arena, local_hint) &&
		pool_buf_pre_size(&b.funcs, b.arena, fn_hint) &&
		pool_buf_pre_size(&b.types_table, b.arena, type_hint)
}

builder_destroy :: proc(b: ^Core_Builder) {
	assert(b != nil)
	alloc := b.arena
	free_slice(alloc, b.ops)
	free_slice(alloc, b.flags)
	free_slice(alloc, b.eff_flags)
	free_slice(alloc, b.abi_modes)
	free_slice(alloc, b.types)
	free_slice(alloc, b.data)
	free_slice(alloc, b.spans)
	free_slice(alloc, b.origins)
	pool_buf_destroy(&b.extra, alloc)
	pool_buf_destroy(&b.int_pool, alloc)
	pool_buf_destroy(&b.float_pool, alloc)
	pool_buf_destroy(&b.str_pool, alloc)
	pool_buf_destroy(&b.funcs, alloc)
	pool_buf_destroy(&b.locals, alloc)
	pool_buf_destroy(&b.globals, alloc)
	pool_buf_destroy(&b.types_table, alloc)
	pool_buf_destroy(&b.ctors_table, alloc)
	pool_buf_destroy(&b.fields_table, alloc)
	pool_buf_destroy(&b.effects, alloc)
	pool_buf_destroy(&b.effect_ops, alloc)
	pool_buf_destroy(&b.handlers, alloc)
	pool_buf_destroy(&b.handler_clauses, alloc)
	pool_buf_destroy(&b.externs, alloc)
	pool_buf_destroy(&b.tests, alloc)
	pool_buf_destroy(&b.exports, alloc)
	b^ = {}
}

builder_finish :: proc(b: ^Core_Builder) -> Core_Module {
	assert(b != nil)
	assert(b.node_count >= 1 && b.node_count <= b.node_cap)
	if b.counters != nil {
		b.counters.core_ir_nodes += u64(b.node_count - 1)
	}
	n := b.node_count
	return Core_Module{
		ops             = b.ops[:n],
		flags           = b.flags[:n],
		eff_flags       = b.eff_flags[:n],
		abi_modes       = b.abi_modes[:n],
		types           = b.types[:n],
		data            = b.data[:n],
		spans           = b.spans[:n],
		origins         = b.origins[:n],
		extra           = b.extra.items[:b.extra.count],
		int_pool        = b.int_pool.items[:b.int_pool.count],
		float_pool      = b.float_pool.items[:b.float_pool.count],
		str_pool        = b.str_pool.items[:b.str_pool.count],
		funcs           = b.funcs.items[:b.funcs.count],
		locals          = b.locals.items[:b.locals.count],
		globals         = b.globals.items[:b.globals.count],
		types_table     = b.types_table.items[:b.types_table.count],
		ctors_table     = b.ctors_table.items[:b.ctors_table.count],
		fields_table    = b.fields_table.items[:b.fields_table.count],
		effects         = b.effects.items[:b.effects.count],
		effect_ops      = b.effect_ops.items[:b.effect_ops.count],
		handlers        = b.handlers.items[:b.handlers.count],
		handler_clauses = b.handler_clauses.items[:b.handler_clauses.count],
		externs         = b.externs.items[:b.externs.count],
		tests           = b.tests.items[:b.tests.count],
		exports         = b.exports.items[:b.exports.count],
		interner        = b.interner,
		module_id       = b.module_id,
		name            = b.name,
	}
}

add_type :: proc(b: ^Core_Builder, desc: Core_Type_Desc) -> (base.Type_Id, bool) {
	assert(b != nil)
	idx, ok := pool_buf_push(&b.types_table, b.arena, desc)
	if !ok {
		return base.INVALID_TYPE, false
	}
	return base.Type_Id(idx), true
}

add_prim_type :: proc(
	b: ^Core_Builder,
	kind: Core_Type_Kind,
	name: base.Str_Id = base.INVALID_STR,
) -> (base.Type_Id, bool) {
	return add_type(b, Core_Type_Desc{kind = kind, name = name})
}

add_type_fields :: proc(
	b: ^Core_Builder,
	fields: []Core_Type_Field,
) -> (u32, u16, bool) {
	assert(b != nil)
	if len(fields) > int(max(u16)) {
		return 0, 0, false
	}
	start, ok := pool_buf_push_slice(&b.fields_table, b.arena, fields)
	if !ok {
		return 0, 0, false
	}
	return start, u16(len(fields)), true
}

add_type_ctors :: proc(
	b: ^Core_Builder,
	ctors: []Core_Ctor_Desc,
) -> (u32, u16, bool) {
	assert(b != nil)
	if len(ctors) > int(max(u16)) {
		return 0, 0, false
	}
	start, ok := pool_buf_push_slice(&b.ctors_table, b.arena, ctors)
	if !ok {
		return 0, 0, false
	}
	return start, u16(len(ctors)), true
}

add_type_id_list :: proc(b: ^Core_Builder, ids: []base.Type_Id) -> (u32, u16, bool) {
	assert(b != nil)
	if len(ids) > int(max(u16)) {
		return 0, 0, false
	}
	count := u32(len(ids))
	start, ok := pool_buf_reserve(&b.extra, b.arena, count)
	if !ok {
		return 0, 0, false
	}
	for id, i in ids {
		b.extra.items[start + u32(i)] = u32(id)
	}
	return start, u16(count), true
}

add_effect :: proc(
	b: ^Core_Builder,
	name: base.Str_Id,
	ops: []Core_Effect_Op_Desc,
	default_shape: Handler_Shape,
	span: base.Byte_Span = {},
) -> (base.Effect_Id, bool) {
	assert(b != nil)
	if len(ops) > int(max(u16)) {
		return base.INVALID_EFFECT, false
	}
	ops_start, ops_ok := pool_buf_push_slice(&b.effect_ops, b.arena, ops)
	if !ops_ok {
		return base.INVALID_EFFECT, false
	}
	idx, ok := pool_buf_reserve(&b.effects, b.arena, 1)
	if !ok {
		return base.INVALID_EFFECT, false
	}
	eff_id := base.Effect_Id(idx)
	b.effects.items[idx] = Core_Effect_Desc{
		id            = eff_id,
		name          = name,
		ops_start     = ops_start,
		ops_len       = u16(len(ops)),
		default_shape = default_shape,
		span          = span,
	}
	return eff_id, true
}

add_handler :: proc(
	b: ^Core_Builder,
	name: base.Str_Id,
	effect_id: base.Effect_Id,
	shape: Handler_Shape,
	clauses: []Core_Handler_Clause,
	return_fn: base.Func_Id = base.INVALID_FUNC,
	span: base.Byte_Span = {},
) -> (base.Handler_Id, bool) {
	assert(b != nil)
	if len(clauses) > int(max(u16)) {
		return base.INVALID_HANDLER, false
	}
	clauses_start, cls_ok := pool_buf_push_slice(&b.handler_clauses, b.arena, clauses)
	if !cls_ok {
		return base.INVALID_HANDLER, false
	}
	idx, ok := pool_buf_reserve(&b.handlers, b.arena, 1)
	if !ok {
		return base.INVALID_HANDLER, false
	}
	hdl_id := base.Handler_Id(idx)
	b.handlers.items[idx] = Core_Handler_Desc{
		id            = hdl_id,
		name          = name,
		effect_id     = effect_id,
		shape         = shape,
		clauses_start = clauses_start,
		clauses_len   = u16(len(clauses)),
		return_fn     = return_fn,
		span          = span,
	}
	return hdl_id, true
}

add_extern :: proc(
	b: ^Core_Builder,
	name: base.Str_Id,
	param_types: []base.Type_Id,
	ret_type: base.Type_Id,
	effect_flags: Effect_Flags,
	abi_mode: Abi_Mode,
	target_meta: Extern_Target_Meta,
	span: base.Byte_Span = {},
) -> (Extern_Id, bool) {
	assert(b != nil)
	params_start, params_len, p_ok := add_type_id_list(b, param_types)
	if !p_ok {
		return INVALID_EXTERN, false
	}
	idx, ok := pool_buf_reserve(&b.externs, b.arena, 1)
	if !ok {
		return INVALID_EXTERN, false
	}
	ext_id := Extern_Id(idx)
	b.externs.items[idx] = Core_Extern_Desc{
		id           = ext_id,
		name         = name,
		params_start = params_start,
		params_len   = params_len,
		ret_type     = ret_type,
		effect_flags = effect_flags,
		abi_mode     = abi_mode,
		target_meta  = target_meta,
		span         = span,
	}
	return ext_id, true
}

add_global :: proc(
	b: ^Core_Builder,
	name: base.Str_Id,
	type_id: base.Type_Id,
	init: base.Core_Id,
	flags: Core_Flags = {},
	span: base.Byte_Span = {},
) -> (Global_Id, bool) {
	assert(b != nil)
	idx, ok := pool_buf_reserve(&b.globals, b.arena, 1)
	if !ok {
		return INVALID_GLOBAL, false
	}
	gid := Global_Id(idx)
	b.globals.items[idx] = Core_Global{
		id      = gid,
		name    = name,
		type_id = type_id,
		init    = init,
		span    = span,
		flags   = flags,
	}
	return gid, true
}

add_test :: proc(
	b: ^Core_Builder,
	name: base.Str_Id,
	fn_id: base.Func_Id,
	span: base.Byte_Span = {},
) -> bool {
	assert(b != nil)
	_, ok := pool_buf_push(&b.tests, b.arena, Core_Test_Desc{
		name  = name,
		fn_id = fn_id,
		span  = span,
	})
	return ok
}

add_export :: proc(b: ^Core_Builder, desc: Core_Export_Desc) -> bool {
	assert(b != nil)
	_, ok := pool_buf_push(&b.exports, b.arena, desc)
	return ok
}

reserve_func :: proc(
	b: ^Core_Builder,
	name: base.Str_Id,
	ret_type: base.Type_Id,
	effect_flags: Effect_Flags = {},
	abi_mode: Abi_Mode = .Pure,
	flags: Core_Flags = {},
	span: base.Byte_Span = {},
) -> (base.Func_Id, bool) {
	assert(b != nil)
	idx, ok := pool_buf_reserve(&b.funcs, b.arena, 1)
	if !ok {
		return base.INVALID_FUNC, false
	}
	fn_id := base.Func_Id(idx)
	b.funcs.items[idx] = Core_Func{
		id           = fn_id,
		name         = name,
		ret_type     = ret_type,
		effect_flags = effect_flags,
		abi_mode     = abi_mode,
		body         = base.INVALID_CORE,
		span         = span,
		flags        = flags,
	}
	return fn_id, true
}

begin_func_locals :: proc(b: ^Core_Builder, fn_id: base.Func_Id) {
	assert(b != nil)
	idx := u32(fn_id)
	assert(idx > 0 && idx < b.funcs.count)
	start := b.locals.count
	fn := &b.funcs.items[idx]
	assert(fn.locals_len == 0)
	fn.params_start = start
	fn.cap_params_start = start
	fn.locals_start = start
}

add_func_param :: proc(
	b: ^Core_Builder,
	fn_id: base.Func_Id,
	local: Core_Local,
) -> (Local_Id, bool) {
	assert(b != nil)
	idx := u32(fn_id)
	assert(idx > 0 && idx < b.funcs.count)
	fn := &b.funcs.items[idx]
	assert(fn.cap_params_len == 0)
	assert(fn.locals_len == fn.params_len)
	assert(fn.locals_start + u32(fn.locals_len) == b.locals.count)
	if fn.locals_len == max(u16) {
		return INVALID_LOCAL, false
	}
	loc_idx, ok := pool_buf_push(&b.locals, b.arena, local)
	if !ok {
		return INVALID_LOCAL, false
	}
	fn.params_len += 1
	fn.cap_params_start = b.locals.count
	fn.locals_len += 1
	return Local_Id(loc_idx), true
}

add_func_cap_param :: proc(
	b: ^Core_Builder,
	fn_id: base.Func_Id,
	local: Core_Local,
) -> (Local_Id, bool) {
	assert(b != nil)
	idx := u32(fn_id)
	assert(idx > 0 && idx < b.funcs.count)
	fn := &b.funcs.items[idx]
	assert(u32(fn.locals_len) == u32(fn.params_len) + u32(fn.cap_params_len))
	assert(fn.locals_start + u32(fn.locals_len) == b.locals.count)
	if fn.locals_len == max(u16) {
		return INVALID_LOCAL, false
	}
	cap_local := local
	cap_local.is_cap = true
	loc_idx, ok := pool_buf_push(&b.locals, b.arena, cap_local)
	if !ok {
		return INVALID_LOCAL, false
	}
	fn.cap_params_len += 1
	fn.locals_len += 1
	return Local_Id(loc_idx), true
}

add_func_local :: proc(
	b: ^Core_Builder,
	fn_id: base.Func_Id,
	local: Core_Local,
) -> (Local_Id, bool) {
	assert(b != nil)
	idx := u32(fn_id)
	assert(idx > 0 && idx < b.funcs.count)
	fn := &b.funcs.items[idx]
	assert(fn.locals_start + u32(fn.locals_len) == b.locals.count)
	if fn.locals_len == max(u16) {
		return INVALID_LOCAL, false
	}
	loc_idx, ok := pool_buf_push(&b.locals, b.arena, local)
	if !ok {
		return INVALID_LOCAL, false
	}
	fn.locals_len += 1
	return Local_Id(loc_idx), true
}

set_func_body :: proc(b: ^Core_Builder, fn_id: base.Func_Id, body: base.Core_Id) {
	assert(b != nil)
	idx := u32(fn_id)
	assert(idx > 0 && idx < b.funcs.count)
	b.funcs.items[idx].body = body
}

set_func_extern :: proc(b: ^Core_Builder, fn_id: base.Func_Id, extern_id: Extern_Id) {
	assert(b != nil)
	idx := u32(fn_id)
	assert(idx > 0 && idx < b.funcs.count)
	b.funcs.items[idx].extern_idx = u32(extern_id)
	b.funcs.items[idx].flags += {.Is_Extern}
}

set_func_source :: proc(b: ^Core_Builder, fn_id: base.Func_Id, source_fn_id: base.Func_Id) {
	assert(b != nil)
	idx := u32(fn_id)
	assert(idx > 0 && idx < b.funcs.count)
	b.funcs.items[idx].source_fn_id = source_fn_id
}

push_extra :: proc(b: ^Core_Builder, values: []u32) -> (u32, bool) {
	assert(b != nil)
	return pool_buf_push_slice(&b.extra, b.arena, values)
}

push_int :: proc(b: ^Core_Builder, value: i64) -> (u32, bool) {
	assert(b != nil)
	return pool_buf_push(&b.int_pool, b.arena, value)
}

push_float :: proc(b: ^Core_Builder, value: f64) -> (u32, bool) {
	assert(b != nil)
	return pool_buf_push(&b.float_pool, b.arena, base.canonicalize_f64(value))
}

push_str_bytes :: proc(b: ^Core_Builder, raw: []u8) -> (u32, u32, bool) {
	assert(b != nil)
	count, count_ok := base.int_to_u32(len(raw))
	if !count_ok {
		return 0, 0, false
	}
	offset, ok := pool_buf_push_slice(&b.str_pool, b.arena, raw)
	if !ok {
		return 0, 0, false
	}
	return offset, count, true
}

emit_node :: proc(
	b: ^Core_Builder,
	op: Core_Op,
	type_id: base.Type_Id,
	data: Core_Node_Data = {},
	flags: Core_Flags = {},
	eff_flags: Effect_Flags = {},
	abi_mode: Abi_Mode = .Pure,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	assert(b != nil)
	assert(op != .Invalid)
	assert(span.start_bytes <= span.end_bytes)
	needed, add_ok := base.checked_add_u32(b.node_count, 1)
	if !add_ok || !builder_ensure_node_capacity(b, needed) {
		return base.INVALID_CORE, false
	}
	idx := b.node_count
	b.ops[idx] = op
	b.flags[idx] = flags
	b.eff_flags[idx] = eff_flags
	b.abi_modes[idx] = abi_mode
	b.types[idx] = type_id
	b.data[idx] = data
	b.spans[idx] = span
	b.origins[idx] = Core_Origin{module_id = b.module_id, span = span}
	b.node_count = needed
	return base.Core_Id(idx), true
}

emit_const_unit :: proc(
	b: ^Core_Builder,
	unit_ty: base.Type_Id,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	return emit_node(b, .Const_Unit, unit_ty, {}, {}, {}, .Pure, span)
}

emit_const_bool :: proc(
	b: ^Core_Builder,
	bool_ty: base.Type_Id,
	value: bool,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	raw: u32 = 1 if value else 0
	return emit_node(b, .Const_Bool, bool_ty, Core_Node_Data{a = raw}, {}, {}, .Pure, span)
}

emit_const_int :: proc(
	b: ^Core_Builder,
	int_ty: base.Type_Id,
	value: i64,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	pool_idx, ok := push_int(b, value)
	if !ok {
		return base.INVALID_CORE, false
	}
	return emit_node(b, .Const_Int, int_ty, Core_Node_Data{a = pool_idx}, {}, {}, .Pure, span)
}

emit_const_float :: proc(
	b: ^Core_Builder,
	float_ty: base.Type_Id,
	value: f64,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	pool_idx, ok := push_float(b, value)
	if !ok {
		return base.INVALID_CORE, false
	}
	return emit_node(b, .Const_Float, float_ty, Core_Node_Data{a = pool_idx}, {}, {}, .Pure, span)
}

emit_const_string :: proc(
	b: ^Core_Builder,
	str_ty: base.Type_Id,
	text: string,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	offset, count, ok := push_str_bytes(b, transmute([]u8)text)
	if !ok {
		return base.INVALID_CORE, false
	}
	return emit_node(
		b,
		.Const_String,
		str_ty,
		Core_Node_Data{a = offset, b = count},
		{},
		{},
		.Pure,
		span,
	)
}

emit_local_get :: proc(
	b: ^Core_Builder,
	local_id: Local_Id,
	type_id: base.Type_Id,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	return emit_node(
		b,
		.Local_Get,
		type_id,
		Core_Node_Data{a = u32(local_id)},
		{},
		{},
		.Pure,
		span,
	)
}

emit_local_set :: proc(
	b: ^Core_Builder,
	local_id: Local_Id,
	value: base.Core_Id,
	unit_ty: base.Type_Id,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	return emit_node(
		b,
		.Local_Set,
		unit_ty,
		Core_Node_Data{a = u32(local_id), b = u32(value)},
		{},
		{},
		.Pure,
		span,
	)
}

emit_let_bind :: proc(
	b: ^Core_Builder,
	local_id: Local_Id,
	init: base.Core_Id,
	unit_ty: base.Type_Id,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	return emit_node(
		b,
		.Let_Bind,
		unit_ty,
		Core_Node_Data{a = u32(local_id), b = u32(init)},
		{},
		{},
		.Pure,
		span,
	)
}

emit_unary :: proc(
	b: ^Core_Builder,
	op: Core_Unary_Op,
	operand: base.Core_Id,
	type_id: base.Type_Id,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	return emit_node(
		b,
		.Unary_Op,
		type_id,
		Core_Node_Data{a = u32(op), b = u32(operand)},
		{},
		{},
		.Pure,
		span,
	)
}

emit_binary :: proc(
	b: ^Core_Builder,
	op: Core_Bin_Op,
	lhs: base.Core_Id,
	rhs: base.Core_Id,
	type_id: base.Type_Id,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	start, ok := pool_buf_reserve(&b.extra, b.arena, 2)
	if !ok {
		return base.INVALID_CORE, false
	}
	b.extra.items[start] = u32(lhs)
	b.extra.items[start + 1] = u32(rhs)
	return emit_node(
		b,
		.Binary_Op,
		type_id,
		Core_Node_Data{a = start, b = u32(op)},
		{},
		{},
		.Pure,
		span,
	)
}

emit_record_new :: proc(
	b: ^Core_Builder,
	fields: []base.Core_Id,
	record_ty: base.Type_Id,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	count, count_ok := base.int_to_u32(len(fields))
	if !count_ok {
		return base.INVALID_CORE, false
	}
	start, ok := pool_buf_reserve(&b.extra, b.arena, count)
	if !ok {
		return base.INVALID_CORE, false
	}
	for val, i in fields {
		b.extra.items[start + u32(i)] = u32(val)
	}
	return emit_node(
		b,
		.Record_New,
		record_ty,
		Core_Node_Data{a = start, b = count},
		{},
		{},
		.Pure,
		span,
	)
}

emit_record_get :: proc(
	b: ^Core_Builder,
	record: base.Core_Id,
	field_name: base.Str_Id,
	field_index: u32,
	field_ty: base.Type_Id,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	start, ok := pool_buf_reserve(&b.extra, b.arena, 2)
	if !ok {
		return base.INVALID_CORE, false
	}
	b.extra.items[start] = u32(record)
	b.extra.items[start + 1] = u32(field_name)
	return emit_node(
		b,
		.Record_Get,
		field_ty,
		Core_Node_Data{a = start, b = field_index},
		{},
		{},
		.Pure,
		span,
	)
}

emit_record_update :: proc(
	b: ^Core_Builder,
	base_record: base.Core_Id,
	updates: []Record_Field_Update,
	record_ty: base.Type_Id,
	flags: Core_Flags = {},
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	upd_count, count_ok := base.int_to_u32(len(updates))
	if !count_ok {
		return base.INVALID_CORE, false
	}
	mul_slots, mul_ok := base.checked_mul_u32(upd_count, 3)
	if !mul_ok {
		return base.INVALID_CORE, false
	}
	total_slots, add_ok := base.checked_add_u32(1, mul_slots)
	if !add_ok {
		return base.INVALID_CORE, false
	}
	start, ok := pool_buf_reserve(&b.extra, b.arena, total_slots)
	if !ok {
		return base.INVALID_CORE, false
	}
	b.extra.items[start] = u32(base_record)
	for upd, i in updates {
		pos := start + 1 + u32(i) * 3
		b.extra.items[pos] = u32(upd.name)
		b.extra.items[pos + 1] = upd.field_index
		b.extra.items[pos + 2] = u32(upd.value)
	}
	return emit_node(
		b,
		.Record_Update,
		record_ty,
		Core_Node_Data{a = start, b = upd_count},
		flags,
		{},
		.Pure,
		span,
	)
}

emit_tuple_new :: proc(
	b: ^Core_Builder,
	elems: []base.Core_Id,
	tuple_ty: base.Type_Id,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	count, count_ok := base.int_to_u32(len(elems))
	if !count_ok {
		return base.INVALID_CORE, false
	}
	start, ok := pool_buf_reserve(&b.extra, b.arena, count)
	if !ok {
		return base.INVALID_CORE, false
	}
	for elem, i in elems {
		b.extra.items[start + u32(i)] = u32(elem)
	}
	return emit_node(
		b,
		.Tuple_New,
		tuple_ty,
		Core_Node_Data{a = start, b = count},
		{},
		{},
		.Pure,
		span,
	)
}

emit_variant_new :: proc(
	b: ^Core_Builder,
	ctor_tag: u32,
	args: []base.Core_Id,
	variant_ty: base.Type_Id,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	arg_count, count_ok := base.int_to_u32(len(args))
	if !count_ok {
		return base.INVALID_CORE, false
	}
	total, add_ok := base.checked_add_u32(1, arg_count)
	if !add_ok {
		return base.INVALID_CORE, false
	}
	start, ok := pool_buf_reserve(&b.extra, b.arena, total)
	if !ok {
		return base.INVALID_CORE, false
	}
	b.extra.items[start] = arg_count
	for arg, i in args {
		b.extra.items[start + 1 + u32(i)] = u32(arg)
	}
	return emit_node(
		b,
		.Variant_New,
		variant_ty,
		Core_Node_Data{a = start, b = ctor_tag},
		{},
		{},
		.Pure,
		span,
	)
}

emit_variant_field :: proc(
	b: ^Core_Builder,
	variant: base.Core_Id,
	ctor_tag: u32,
	field_index: u32,
	field_ty: base.Type_Id,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	start, ok := pool_buf_reserve(&b.extra, b.arena, 2)
	if !ok {
		return base.INVALID_CORE, false
	}
	b.extra.items[start] = u32(variant)
	b.extra.items[start + 1] = ctor_tag
	return emit_node(
		b,
		.Variant_Field,
		field_ty,
		Core_Node_Data{a = start, b = field_index},
		{},
		{},
		.Pure,
		span,
	)
}

emit_variant_field_set :: proc(
	b: ^Core_Builder,
	variant: base.Core_Id,
	field_index: u32,
	val: base.Core_Id,
	unit_ty: base.Type_Id,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	start, ok := pool_buf_reserve(&b.extra, b.arena, 2)
	if !ok {
		return base.INVALID_CORE, false
	}
	b.extra.items[start] = u32(variant)
	b.extra.items[start + 1] = u32(val)
	return emit_node(
		b,
		.Variant_Field_Set,
		unit_ty,
		Core_Node_Data{a = start, b = field_index},
		{},
		{},
		.Pure,
		span,
	)
}

emit_list_new :: proc(
	b: ^Core_Builder,
	elems: []base.Core_Id,
	list_ty: base.Type_Id,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	count, count_ok := base.int_to_u32(len(elems))
	if !count_ok {
		return base.INVALID_CORE, false
	}
	start, ok := pool_buf_reserve(&b.extra, b.arena, count)
	if !ok {
		return base.INVALID_CORE, false
	}
	for elem, i in elems {
		b.extra.items[start + u32(i)] = u32(elem)
	}
	return emit_node(
		b,
		.List_New,
		list_ty,
		Core_Node_Data{a = start, b = count},
		{},
		{},
		.Pure,
		span,
	)
}

emit_list_set :: proc(
	b: ^Core_Builder,
	list_expr: base.Core_Id,
	index_expr: base.Core_Id,
	val_expr: base.Core_Id,
	list_ty: base.Type_Id,
	flags: Core_Flags = {},
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	start, ok := pool_buf_reserve(&b.extra, b.arena, 3)
	if !ok {
		return base.INVALID_CORE, false
	}
	b.extra.items[start] = u32(list_expr)
	b.extra.items[start + 1] = u32(index_expr)
	b.extra.items[start + 2] = u32(val_expr)
	return emit_node(
		b,
		.List_Set,
		list_ty,
		Core_Node_Data{a = start},
		flags,
		{},
		.Pure,
		span,
	)
}

emit_seq :: proc(
	b: ^Core_Builder,
	stmts: []base.Core_Id,
	result_ty: base.Type_Id,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	count, count_ok := base.int_to_u32(len(stmts))
	if !count_ok {
		return base.INVALID_CORE, false
	}
	start, ok := pool_buf_reserve(&b.extra, b.arena, count)
	if !ok {
		return base.INVALID_CORE, false
	}
	for stmt, i in stmts {
		b.extra.items[start + u32(i)] = u32(stmt)
	}
	return emit_node(b, .Seq, result_ty, Core_Node_Data{a = start, b = count}, {}, {}, .Pure, span)
}

emit_if :: proc(
	b: ^Core_Builder,
	cond: base.Core_Id,
	then_branch: base.Core_Id,
	else_branch: base.Core_Id,
	result_ty: base.Type_Id,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	start, ok := pool_buf_reserve(&b.extra, b.arena, 3)
	if !ok {
		return base.INVALID_CORE, false
	}
	b.extra.items[start] = u32(cond)
	b.extra.items[start + 1] = u32(then_branch)
	b.extra.items[start + 2] = u32(else_branch)
	return emit_node(b, .If_Branch, result_ty, Core_Node_Data{a = start}, {}, {}, .Pure, span)
}

emit_switch_tag :: proc(
	b: ^Core_Builder,
	scrutinee: base.Core_Id,
	arms: []Switch_Tag_Arm,
	default_arm: base.Core_Id,
	result_ty: base.Type_Id,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	arm_count, count_ok := base.int_to_u32(len(arms))
	if !count_ok {
		return base.INVALID_CORE, false
	}
	mul_slots, mul_ok := base.checked_mul_u32(arm_count, 2)
	if !mul_ok {
		return base.INVALID_CORE, false
	}
	total, add_ok := base.checked_add_u32(2, mul_slots)
	if !add_ok {
		return base.INVALID_CORE, false
	}
	start, ok := pool_buf_reserve(&b.extra, b.arena, total)
	if !ok {
		return base.INVALID_CORE, false
	}
	b.extra.items[start] = u32(scrutinee)
	b.extra.items[start + 1] = u32(default_arm)
	for arm, i in arms {
		pos := start + 2 + u32(i) * 2
		b.extra.items[pos] = arm.tag
		b.extra.items[pos + 1] = u32(arm.body)
	}
	return emit_node(
		b,
		.Switch_Tag,
		result_ty,
		Core_Node_Data{a = start, b = arm_count},
		{},
		{},
		.Pure,
		span,
	)
}

emit_loop_while :: proc(
	b: ^Core_Builder,
	cond: base.Core_Id,
	body: base.Core_Id,
	unit_ty: base.Type_Id,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	return emit_node(
		b,
		.Loop_While,
		unit_ty,
		Core_Node_Data{a = u32(cond), b = u32(body)},
		{},
		{},
		.Pure,
		span,
	)
}

emit_loop_for_range :: proc(
	b: ^Core_Builder,
	iter_local: Local_Id,
	start_expr: base.Core_Id,
	end_expr: base.Core_Id,
	body: base.Core_Id,
	inclusive: bool,
	unit_ty: base.Type_Id,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	start, ok := pool_buf_reserve(&b.extra, b.arena, 4)
	if !ok {
		return base.INVALID_CORE, false
	}
	b.extra.items[start] = u32(iter_local)
	b.extra.items[start + 1] = u32(start_expr)
	b.extra.items[start + 2] = u32(end_expr)
	b.extra.items[start + 3] = u32(body)
	inc_flag: u32 = 1 if inclusive else 0
	return emit_node(
		b,
		.Loop_For_Range,
		unit_ty,
		Core_Node_Data{a = start, b = inc_flag},
		{},
		{},
		.Pure,
		span,
	)
}

emit_loop_for_each :: proc(
	b: ^Core_Builder,
	iter_local: Local_Id,
	collection: base.Core_Id,
	body: base.Core_Id,
	unit_ty: base.Type_Id,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	start, ok := pool_buf_reserve(&b.extra, b.arena, 3)
	if !ok {
		return base.INVALID_CORE, false
	}
	b.extra.items[start] = u32(iter_local)
	b.extra.items[start + 1] = u32(collection)
	b.extra.items[start + 2] = u32(body)
	return emit_node(
		b,
		.Loop_For_Each,
		unit_ty,
		Core_Node_Data{a = start},
		{},
		{},
		.Pure,
		span,
	)
}

emit_try_finally :: proc(
	b: ^Core_Builder,
	body: base.Core_Id,
	cleanup: base.Core_Id,
	result_ty: base.Type_Id,
	flags: Core_Flags = {},
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	return emit_node(
		b,
		.Try_Finally,
		result_ty,
		Core_Node_Data{a = u32(body), b = u32(cleanup)},
		flags,
		{},
		.Pure,
		span,
	)
}

emit_drop_affine :: proc(
	b: ^Core_Builder,
	target_local: Local_Id,
	guard_local: Local_Id,
	close_fn: base.Func_Id,
	unit_ty: base.Type_Id,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	start, ok := pool_buf_reserve(&b.extra, b.arena, 2)
	if !ok {
		return base.INVALID_CORE, false
	}
	b.extra.items[start] = u32(target_local)
	b.extra.items[start + 1] = u32(guard_local)
	return emit_node(
		b,
		.Drop_Affine,
		unit_ty,
		Core_Node_Data{a = start, b = u32(close_fn)},
		{.Is_Affine_Drop},
		{},
		.Pure,
		span,
	)
}

emit_call_direct :: proc(
	b: ^Core_Builder,
	fn_id: base.Func_Id,
	args: []base.Core_Id,
	cap_args: []base.Core_Id,
	ret_ty: base.Type_Id,
	flags: Core_Flags = {},
	eff_flags: Effect_Flags = {},
	abi_mode: Abi_Mode = .Pure,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	arg_count, a_ok := base.int_to_u32(len(args))
	cap_count, c_ok := base.int_to_u32(len(cap_args))
	if !a_ok || !c_ok {
		return base.INVALID_CORE, false
	}
	sum_args, s_ok := base.checked_add_u32(arg_count, cap_count)
	if !s_ok {
		return base.INVALID_CORE, false
	}
	total, t_ok := base.checked_add_u32(2, sum_args)
	if !t_ok {
		return base.INVALID_CORE, false
	}
	start, ok := pool_buf_reserve(&b.extra, b.arena, total)
	if !ok {
		return base.INVALID_CORE, false
	}
	b.extra.items[start] = arg_count
	b.extra.items[start + 1] = cap_count
	for arg, i in args {
		b.extra.items[start + 2 + u32(i)] = u32(arg)
	}
	for cap_arg, i in cap_args {
		b.extra.items[start + 2 + arg_count + u32(i)] = u32(cap_arg)
	}
	return emit_node(
		b,
		.Call_Direct,
		ret_ty,
		Core_Node_Data{a = start, b = u32(fn_id)},
		flags,
		eff_flags,
		abi_mode,
		span,
	)
}

emit_call_indirect :: proc(
	b: ^Core_Builder,
	callee: base.Core_Id,
	args: []base.Core_Id,
	cap_args: []base.Core_Id,
	ret_ty: base.Type_Id,
	flags: Core_Flags = {},
	eff_flags: Effect_Flags = {},
	abi_mode: Abi_Mode = .Pure,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	arg_count, a_ok := base.int_to_u32(len(args))
	cap_count, c_ok := base.int_to_u32(len(cap_args))
	if !a_ok || !c_ok {
		return base.INVALID_CORE, false
	}
	sum_args, s_ok := base.checked_add_u32(arg_count, cap_count)
	if !s_ok {
		return base.INVALID_CORE, false
	}
	total, t_ok := base.checked_add_u32(2, sum_args)
	if !t_ok {
		return base.INVALID_CORE, false
	}
	start, ok := pool_buf_reserve(&b.extra, b.arena, total)
	if !ok {
		return base.INVALID_CORE, false
	}
	b.extra.items[start] = u32(callee)
	b.extra.items[start + 1] = cap_count
	for arg, i in args {
		b.extra.items[start + 2 + u32(i)] = u32(arg)
	}
	for cap_arg, i in cap_args {
		b.extra.items[start + 2 + arg_count + u32(i)] = u32(cap_arg)
	}
	return emit_node(
		b,
		.Call_Indirect,
		ret_ty,
		Core_Node_Data{a = start, b = arg_count},
		flags,
		eff_flags,
		abi_mode,
		span,
	)
}

emit_call_extern :: proc(
	b: ^Core_Builder,
	extern_id: Extern_Id,
	args: []base.Core_Id,
	ret_ty: base.Type_Id,
	eff_flags: Effect_Flags = {},
	abi_mode: Abi_Mode = .Pure,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	arg_count, a_ok := base.int_to_u32(len(args))
	if !a_ok {
		return base.INVALID_CORE, false
	}
	total, t_ok := base.checked_add_u32(1, arg_count)
	if !t_ok {
		return base.INVALID_CORE, false
	}
	start, ok := pool_buf_reserve(&b.extra, b.arena, total)
	if !ok {
		return base.INVALID_CORE, false
	}
	b.extra.items[start] = arg_count
	for arg, i in args {
		b.extra.items[start + 1 + u32(i)] = u32(arg)
	}
	return emit_node(
		b,
		.Call_Extern,
		ret_ty,
		Core_Node_Data{a = start, b = u32(extern_id)},
		{.Is_Extern},
		eff_flags,
		abi_mode,
		span,
	)
}

emit_handler_new :: proc(
	b: ^Core_Builder,
	handler_id: base.Handler_Id,
	state_inits: []base.Core_Id,
	handler_ty: base.Type_Id,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	count, c_ok := base.int_to_u32(len(state_inits))
	if !c_ok {
		return base.INVALID_CORE, false
	}
	total, t_ok := base.checked_add_u32(1, count)
	if !t_ok {
		return base.INVALID_CORE, false
	}
	start, ok := pool_buf_reserve(&b.extra, b.arena, total)
	if !ok {
		return base.INVALID_CORE, false
	}
	b.extra.items[start] = count
	for st, i in state_inits {
		b.extra.items[start + 1 + u32(i)] = u32(st)
	}
	return emit_node(
		b,
		.Handler_New,
		handler_ty,
		Core_Node_Data{a = start, b = u32(handler_id)},
		{},
		{},
		.Pure,
		span,
	)
}

emit_handle_scope :: proc(
	b: ^Core_Builder,
	shape: Handler_Shape,
	body: base.Core_Id,
	bindings: []Handle_Binding,
	return_fn: base.Func_Id,
	result_ty: base.Type_Id,
	eff_flags: Effect_Flags = {},
	abi_mode: Abi_Mode = .Pure,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	bind_count, c_ok := base.int_to_u32(len(bindings))
	if !c_ok {
		return base.INVALID_CORE, false
	}
	mul_slots, m_ok := base.checked_mul_u32(bind_count, 2)
	if !m_ok {
		return base.INVALID_CORE, false
	}
	total, t_ok := base.checked_add_u32(3, mul_slots)
	if !t_ok {
		return base.INVALID_CORE, false
	}
	start, ok := pool_buf_reserve(&b.extra, b.arena, total)
	if !ok {
		return base.INVALID_CORE, false
	}
	b.extra.items[start] = u32(body)
	b.extra.items[start + 1] = bind_count
	for binding, i in bindings {
		pos := start + 2 + u32(i) * 2
		b.extra.items[pos] = u32(binding.cap_local)
		b.extra.items[pos + 1] = u32(binding.handler_expr)
	}
	b.extra.items[start + 2 + mul_slots] = u32(return_fn)
	return emit_node(
		b,
		.Handle_Scope,
		result_ty,
		Core_Node_Data{a = start, b = u32(shape)},
		{},
		eff_flags,
		abi_mode,
		span,
	)
}

emit_perform_service :: proc(
	b: ^Core_Builder,
	cap_local: Local_Id,
	op_idx: u32,
	args: []base.Core_Id,
	ret_ty: base.Type_Id,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	arg_count, a_ok := base.int_to_u32(len(args))
	if !a_ok {
		return base.INVALID_CORE, false
	}
	total, t_ok := base.checked_add_u32(2, arg_count)
	if !t_ok {
		return base.INVALID_CORE, false
	}
	start, ok := pool_buf_reserve(&b.extra, b.arena, total)
	if !ok {
		return base.INVALID_CORE, false
	}
	b.extra.items[start] = u32(cap_local)
	b.extra.items[start + 1] = arg_count
	for arg, i in args {
		b.extra.items[start + 2 + u32(i)] = u32(arg)
	}
	return emit_node(
		b,
		.Perform_Service,
		ret_ty,
		Core_Node_Data{a = start, b = op_idx},
		{},
		{.Service},
		.Pure,
		span,
	)
}

emit_perform_fail :: proc(
	b: ^Core_Builder,
	payload: base.Core_Id,
	err_type: base.Type_Id,
	never_ty: base.Type_Id,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	return emit_node(
		b,
		.Perform_Fail,
		never_ty,
		Core_Node_Data{a = u32(payload), b = u32(err_type)},
		{},
		{.Fail},
		.Fail,
		span,
	)
}

emit_perform_control :: proc(
	b: ^Core_Builder,
	cap_local: Local_Id,
	op_idx: u32,
	args: []base.Core_Id,
	ret_ty: base.Type_Id,
	eff_flags: Effect_Flags,
	abi_mode: Abi_Mode,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	arg_count, a_ok := base.int_to_u32(len(args))
	if !a_ok {
		return base.INVALID_CORE, false
	}
	total, t_ok := base.checked_add_u32(2, arg_count)
	if !t_ok {
		return base.INVALID_CORE, false
	}
	start, ok := pool_buf_reserve(&b.extra, b.arena, total)
	if !ok {
		return base.INVALID_CORE, false
	}
	b.extra.items[start] = u32(cap_local)
	b.extra.items[start + 1] = arg_count
	for arg, i in args {
		b.extra.items[start + 2 + u32(i)] = u32(arg)
	}
	return emit_node(
		b,
		.Perform_Control,
		ret_ty,
		Core_Node_Data{a = start, b = op_idx},
		{},
		eff_flags,
		abi_mode,
		span,
	)
}

emit_resume_cont :: proc(
	b: ^Core_Builder,
	cont_local: Local_Id,
	value: base.Core_Id,
	ret_ty: base.Type_Id,
	eff_flags: Effect_Flags,
	abi_mode: Abi_Mode,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	return emit_node(
		b,
		.Resume_Cont,
		ret_ty,
		Core_Node_Data{a = u32(cont_local), b = u32(value)},
		{},
		eff_flags,
		abi_mode,
		span,
	)
}

emit_async_prim :: proc(
	b: ^Core_Builder,
	kind: Async_Prim_Kind,
	args: []base.Core_Id,
	ret_ty: base.Type_Id,
	abi_mode: Abi_Mode = .Async,
	span: base.Byte_Span = {},
) -> (base.Core_Id, bool) {
	arg_count, a_ok := base.int_to_u32(len(args))
	if !a_ok {
		return base.INVALID_CORE, false
	}
	total, t_ok := base.checked_add_u32(1, arg_count)
	if !t_ok {
		return base.INVALID_CORE, false
	}
	start, ok := pool_buf_reserve(&b.extra, b.arena, total)
	if !ok {
		return base.INVALID_CORE, false
	}
	b.extra.items[start] = arg_count
	for arg, i in args {
		b.extra.items[start + 1 + u32(i)] = u32(arg)
	}
	return emit_node(
		b,
		.Async_Prim,
		ret_ty,
		Core_Node_Data{a = start, b = u32(kind)},
		{},
		{.Async},
		abi_mode,
		span,
	)
}

get_node_op :: proc(mod: ^Core_Module, id: base.Core_Id) -> Core_Op {
	assert(mod != nil)
	idx := u32(id)
	assert(idx > 0 && int(idx) < len(mod.ops))
	return mod.ops[idx]
}

get_node_type :: proc(mod: ^Core_Module, id: base.Core_Id) -> base.Type_Id {
	assert(mod != nil)
	idx := u32(id)
	assert(idx > 0 && int(idx) < len(mod.types))
	return mod.types[idx]
}

get_node_flags :: proc(mod: ^Core_Module, id: base.Core_Id) -> Core_Flags {
	assert(mod != nil)
	idx := u32(id)
	assert(idx > 0 && int(idx) < len(mod.flags))
	return mod.flags[idx]
}

get_node_data :: proc(mod: ^Core_Module, id: base.Core_Id) -> Core_Node_Data {
	assert(mod != nil)
	idx := u32(id)
	assert(idx > 0 && int(idx) < len(mod.data))
	return mod.data[idx]
}

get_node_eff_flags :: proc(mod: ^Core_Module, id: base.Core_Id) -> Effect_Flags {
	assert(mod != nil)
	idx := u32(id)
	assert(idx > 0 && int(idx) < len(mod.eff_flags))
	return mod.eff_flags[idx]
}

get_node_abi_mode :: proc(mod: ^Core_Module, id: base.Core_Id) -> Abi_Mode {
	assert(mod != nil)
	idx := u32(id)
	assert(idx > 0 && int(idx) < len(mod.abi_modes))
	return mod.abi_modes[idx]
}

get_func :: proc(mod: ^Core_Module, id: base.Func_Id) -> Core_Func {
	assert(mod != nil)
	idx := u32(id)
	assert(idx > 0 && int(idx) < len(mod.funcs))
	return mod.funcs[idx]
}

get_local :: proc(mod: ^Core_Module, id: Local_Id) -> Core_Local {
	assert(mod != nil)
	idx := u32(id)
	assert(idx > 0 && int(idx) < len(mod.locals))
	return mod.locals[idx]
}

get_type_desc :: proc(mod: ^Core_Module, id: base.Type_Id) -> Core_Type_Desc {
	assert(mod != nil)
	idx := u32(id)
	assert(idx > 0 && int(idx) < len(mod.types_table))
	return mod.types_table[idx]
}

get_extern :: proc(mod: ^Core_Module, id: Extern_Id) -> Core_Extern_Desc {
	assert(mod != nil)
	idx := u32(id)
	assert(idx > 0 && int(idx) < len(mod.externs))
	return mod.externs[idx]
}

get_int_const :: proc(mod: ^Core_Module, pool_idx: u32) -> i64 {
	assert(mod != nil)
	assert(int(pool_idx) < len(mod.int_pool))
	return mod.int_pool[pool_idx]
}

get_float_const :: proc(mod: ^Core_Module, pool_idx: u32) -> f64 {
	assert(mod != nil)
	assert(int(pool_idx) < len(mod.float_pool))
	return mod.float_pool[pool_idx]
}

get_str_bytes :: proc(mod: ^Core_Module, offset: u32, length: u32) -> []u8 {
	assert(mod != nil)
	end, ok := base.checked_add_u32(offset, length)
	assert(ok && int(end) <= len(mod.str_pool))
	return mod.str_pool[offset:end]
}

find_func_by_name :: proc(mod: ^Core_Module, name: base.Str_Id) -> (base.Func_Id, bool) {
	assert(mod != nil)
	if name == base.INVALID_STR {
		return base.INVALID_FUNC, false
	}
	for idx := 1; idx < len(mod.funcs); idx += 1 {
		if mod.funcs[idx].name == name {
			return mod.funcs[idx].id, true
		}
	}
	return base.INVALID_FUNC, false
}

find_global_by_name :: proc(mod: ^Core_Module, name: base.Str_Id) -> (Global_Id, bool) {
	assert(mod != nil)
	if name == base.INVALID_STR {
		return INVALID_GLOBAL, false
	}
	for idx := 1; idx < len(mod.globals); idx += 1 {
		if mod.globals[idx].name == name {
			return mod.globals[idx].id, true
		}
	}
	return INVALID_GLOBAL, false
}
