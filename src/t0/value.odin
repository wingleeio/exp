package t0

import "core:math"
import "core:mem"
import "exp:base"
import "exp:core_ir"

MAX_VAL_DEPTH :: u32(256)

Ref_Id   :: distinct u32
Fiber_Id :: distinct u32
Chan_Id  :: distinct u32
Sem_Id   :: distinct u32
Cont_Id  :: distinct u32

INVALID_REF   :: Ref_Id(0)
INVALID_FIBER :: Fiber_Id(0)
INVALID_CHAN  :: Chan_Id(0)
INVALID_SEM   :: Sem_Id(0)
INVALID_CONT  :: Cont_Id(0)

Val_Kind :: enum u8 {
	Unit,
	Bool,
	Int,
	Float,
	String,
	Bytes,
	Record,
	Tuple,
	Variant,
	Option_None,
	Option_Some,
	List,
	Vector,
	Map,
	Ref,
	Range,
	Closure,
	Handler,
	Error_Val,
	Fiber,
	Channel,
	Semaphore,
	Cont,
	Dict,
}

Val_Record_Field :: struct {
	name:      base.Str_Id,
	occ_index: u16,
	val:       Val,
}

Val_Record :: struct {
	type_id: base.Type_Id,
	fields:  []Val_Record_Field,
}

Val_Tuple :: struct {
	elems: []Val,
}

Val_Variant :: struct {
	type_id: base.Type_Id,
	tag:     u32,
	fields:  []Val,
}

Val_List :: struct {
	elems: []Val,
}

Val_Vector :: struct {
	elems: []Val,
}

Val_Map_Entry :: struct {
	key: Val,
	val: Val,
}

Val_Map :: struct {
	cmp_fn:  base.Func_Id,
	entries: []Val_Map_Entry,
}

Val_Range :: struct {
	start:     i64,
	end:       i64,
	inclusive: bool,
}

Val_Closure :: struct {
	fn_id:    base.Func_Id,
	captures: []Val,
}

Val_Dict :: struct {
	methods: []base.Func_Id,
}

Val_Handler :: struct {
	handler_id: base.Handler_Id,
	scope_id:   u64,
	state:      []Val,
}

Val_Error :: struct {
	err_type:  base.Type_Id,
	tag:       u32,
	payload:   Val,
	from_wrap: bool,
}

Val_Payload :: struct #raw_union {
	bool_val:    bool,
	int_val:     i64,
	float_val:   f64,
	str_val:     string,
	bytes_val:   []u8,
	record_val:  ^Val_Record,
	tuple_val:   ^Val_Tuple,
	variant_val: ^Val_Variant,
	opt_val:     ^Val,
	list_val:    ^Val_List,
	vec_val:     ^Val_Vector,
	map_val:     ^Val_Map,
	ref_id:      Ref_Id,
	range_val:   ^Val_Range,
	closure_val: ^Val_Closure,
	handler_val: ^Val_Handler,
	error_val:   ^Val_Error,
	fiber_id:    Fiber_Id,
	chan_id:     Chan_Id,
	sem_id:      Sem_Id,
	cont_id:     Cont_Id,
	dict_val:    ^Val_Dict,
}

Val :: struct {
	kind: Val_Kind,
	data: Val_Payload,
}

@(private = "package")
t0_alloc_slice :: proc(alloc: mem.Allocator, $T: typeid, count: u32) -> ([]T, bool) {
	assert(alloc.procedure != nil)
	if count == 0 {
		return nil, true
	}
	bytes, mul_ok := base.checked_mul_u32(count, u32(size_of(T)))
	if !mul_ok {
		return nil, false
	}
	raw, err := alloc.procedure(alloc.data, .Alloc, int(bytes), align_of(T), nil, 0)
	if err != nil {
		return nil, false
	}
	return ([^]T)(raw_data(raw))[:count], true
}

@(private = "package")
t0_alloc_one :: proc(alloc: mem.Allocator, $T: typeid) -> (^T, bool) {
	assert(alloc.procedure != nil)
	raw, err := alloc.procedure(alloc.data, .Alloc, size_of(T), align_of(T), nil, 0)
	if err != nil {
		return nil, false
	}
	return (^T)(raw_data(raw)), true
}

@(private = "package")
t0_free_slice :: proc(alloc: mem.Allocator, slice: []$T) {
	if len(slice) > 0 && alloc.procedure != nil {
		mem.free_with_size(raw_data(slice), len(slice) * size_of(T), alloc)
	}
}

@(private = "package")
t0_grow_slice :: proc(alloc: mem.Allocator, old: []$T, new_cap: u32) -> ([]T, bool) {
	assert(alloc.procedure != nil)
	assert(new_cap > u32(len(old)))
	bytes, mul_ok := base.checked_mul_u32(new_cap, u32(size_of(T)))
	if !mul_ok {
		return nil, false
	}
	raw: []byte
	err: mem.Allocator_Error
	if len(old) == 0 {
		raw, err = alloc.procedure(alloc.data, .Alloc, int(bytes), align_of(T), nil, 0)
	} else {
		raw, err = alloc.procedure(
			alloc.data,
			.Resize,
			int(bytes),
			align_of(T),
			raw_data(old),
			len(old) * size_of(T),
		)
	}
	if err != nil {
		return nil, false
	}
	return ([^]T)(raw_data(raw))[:new_cap], true
}

@(private = "package")
t0_clone_string :: proc(alloc: mem.Allocator, text: string) -> (string, bool) {
	if len(text) == 0 {
		return "", true
	}
	count, ok := base.int_to_u32(len(text))
	if !ok {
		return "", false
	}
	buf, a_ok := t0_alloc_slice(alloc, u8, count)
	if !a_ok {
		return "", false
	}
	copy(buf, transmute([]u8)text)
	return string(buf), true
}

@(private = "package")
t0_clone_bytes :: proc(alloc: mem.Allocator, src: []u8) -> ([]u8, bool) {
	if len(src) == 0 {
		return nil, true
	}
	count, ok := base.int_to_u32(len(src))
	if !ok {
		return nil, false
	}
	buf, a_ok := t0_alloc_slice(alloc, u8, count)
	if !a_ok {
		return nil, false
	}
	copy(buf, src)
	return buf, true
}

val_unit :: proc() -> Val {
	return Val{kind = .Unit}
}

val_bool :: proc(b: bool) -> Val {
	v := Val{kind = .Bool}
	v.data.bool_val = b
	return v
}

val_int :: proc(n: i64) -> Val {
	v := Val{kind = .Int}
	v.data.int_val = n
	return v
}

val_float :: proc(f: f64) -> Val {
	v := Val{kind = .Float}
	v.data.float_val = base.canonicalize_f64(f)
	return v
}

val_string :: proc(s: string) -> Val {
	v := Val{kind = .String}
	v.data.str_val = s
	return v
}

val_bytes :: proc(b: []u8) -> Val {
	v := Val{kind = .Bytes}
	v.data.bytes_val = b
	return v
}

val_option_none :: proc() -> Val {
	return Val{kind = .Option_None}
}

val_option_some :: proc(alloc: mem.Allocator, inner: Val) -> (Val, bool) {
	box, ok := t0_alloc_one(alloc, Val)
	if !ok {
		return val_unit(), false
	}
	box^ = inner
	v := Val{kind = .Option_Some}
	v.data.opt_val = box
	return v, true
}

val_ref :: proc(id: Ref_Id) -> Val {
	v := Val{kind = .Ref}
	v.data.ref_id = id
	return v
}

val_fiber :: proc(id: Fiber_Id) -> Val {
	v := Val{kind = .Fiber}
	v.data.fiber_id = id
	return v
}

val_channel :: proc(id: Chan_Id) -> Val {
	v := Val{kind = .Channel}
	v.data.chan_id = id
	return v
}

val_semaphore :: proc(id: Sem_Id) -> Val {
	v := Val{kind = .Semaphore}
	v.data.sem_id = id
	return v
}

val_cont :: proc(id: Cont_Id) -> Val {
	v := Val{kind = .Cont}
	v.data.cont_id = id
	return v
}

val_make_record :: proc(
	alloc: mem.Allocator,
	type_id: base.Type_Id,
	fields: []Val_Record_Field,
) -> (Val, bool) {
	rec, ok := t0_alloc_one(alloc, Val_Record)
	if !ok {
		return val_unit(), false
	}
	rec.type_id = type_id
	rec.fields = fields
	v := Val{kind = .Record}
	v.data.record_val = rec
	return v, true
}

val_make_tuple :: proc(alloc: mem.Allocator, elems: []Val) -> (Val, bool) {
	tup, ok := t0_alloc_one(alloc, Val_Tuple)
	if !ok {
		return val_unit(), false
	}
	tup.elems = elems
	v := Val{kind = .Tuple}
	v.data.tuple_val = tup
	return v, true
}

val_make_variant :: proc(
	alloc: mem.Allocator,
	type_id: base.Type_Id,
	tag: u32,
	fields: []Val,
) -> (Val, bool) {
	vr, ok := t0_alloc_one(alloc, Val_Variant)
	if !ok {
		return val_unit(), false
	}
	vr.type_id = type_id
	vr.tag = tag
	vr.fields = fields
	v := Val{kind = .Variant}
	v.data.variant_val = vr
	return v, true
}

val_make_list :: proc(alloc: mem.Allocator, elems: []Val) -> (Val, bool) {
	lst, ok := t0_alloc_one(alloc, Val_List)
	if !ok {
		return val_unit(), false
	}
	lst.elems = elems
	v := Val{kind = .List}
	v.data.list_val = lst
	return v, true
}

val_make_vector :: proc(alloc: mem.Allocator, elems: []Val) -> (Val, bool) {
	vec, ok := t0_alloc_one(alloc, Val_Vector)
	if !ok {
		return val_unit(), false
	}
	vec.elems = elems
	v := Val{kind = .Vector}
	v.data.vec_val = vec
	return v, true
}

val_make_map :: proc(
	alloc: mem.Allocator,
	cmp_fn: base.Func_Id,
	entries: []Val_Map_Entry,
) -> (Val, bool) {
	mp, ok := t0_alloc_one(alloc, Val_Map)
	if !ok {
		return val_unit(), false
	}
	mp.cmp_fn = cmp_fn
	mp.entries = entries
	v := Val{kind = .Map}
	v.data.map_val = mp
	return v, true
}

val_make_range :: proc(alloc: mem.Allocator, start: i64, end: i64, inc: bool) -> (Val, bool) {
	rng, ok := t0_alloc_one(alloc, Val_Range)
	if !ok {
		return val_unit(), false
	}
	rng^ = Val_Range{start = start, end = end, inclusive = inc}
	v := Val{kind = .Range}
	v.data.range_val = rng
	return v, true
}

val_make_closure :: proc(
	alloc: mem.Allocator,
	fn_id: base.Func_Id,
	captures: []Val,
) -> (Val, bool) {
	cls, ok := t0_alloc_one(alloc, Val_Closure)
	if !ok {
		return val_unit(), false
	}
	cls^ = Val_Closure{fn_id = fn_id, captures = captures}
	v := Val{kind = .Closure}
	v.data.closure_val = cls
	return v, true
}

val_make_dict :: proc(alloc: mem.Allocator, methods: []base.Func_Id) -> (Val, bool) {
	d, ok := t0_alloc_one(alloc, Val_Dict)
	if !ok {
		return val_unit(), false
	}
	d^ = Val_Dict{methods = methods}
	v := Val{kind = .Dict}
	v.data.dict_val = d
	return v, true
}

val_make_handler :: proc(
	alloc: mem.Allocator,
	handler_id: base.Handler_Id,
	scope_id: u64,
	state: []Val,
) -> (Val, bool) {
	h, ok := t0_alloc_one(alloc, Val_Handler)
	if !ok {
		return val_unit(), false
	}
	h^ = Val_Handler{handler_id = handler_id, scope_id = scope_id, state = state}
	v := Val{kind = .Handler}
	v.data.handler_val = h
	return v, true
}

val_make_error :: proc(
	alloc: mem.Allocator,
	err_type: base.Type_Id,
	tag: u32,
	payload: Val,
	from_wrap: bool,
) -> (Val, bool) {
	e, ok := t0_alloc_one(alloc, Val_Error)
	if !ok {
		return val_unit(), false
	}
	e^ = Val_Error{err_type = err_type, tag = tag, payload = payload, from_wrap = from_wrap}
	v := Val{kind = .Error_Val}
	v.data.error_val = e
	return v, true
}

@(private = "package")
as_list_elems :: proc(v: Val) -> ([]Val, bool) {
	if v.kind == .List && v.data.list_val != nil {
		return v.data.list_val.elems, true
	}
	return nil, false
}

@(private = "package")
as_vec_elems :: proc(v: Val) -> ([]Val, bool) {
	if v.kind == .Vector && v.data.vec_val != nil {
		return v.data.vec_val.elems, true
	}
	if v.kind == .List && v.data.list_val != nil {
		return v.data.list_val.elems, true
	}
	return nil, false
}

@(private = "package")
as_record_val :: proc(v: Val) -> (^Val_Record, bool) {
	if v.kind == .Record && v.data.record_val != nil {
		return v.data.record_val, true
	}
	return nil, false
}

@(private = "package")
as_tuple_elems :: proc(v: Val) -> ([]Val, bool) {
	if v.kind == .Tuple && v.data.tuple_val != nil {
		return v.data.tuple_val.elems, true
	}
	return nil, false
}

@(private = "package")
as_variant_val :: proc(v: Val) -> (^Val_Variant, bool) {
	if v.kind == .Variant && v.data.variant_val != nil {
		return v.data.variant_val, true
	}
	return nil, false
}

@(private = "package")
as_map_val :: proc(v: Val) -> (^Val_Map, bool) {
	if v.kind == .Map && v.data.map_val != nil {
		return v.data.map_val, true
	}
	return nil, false
}

@(private = "package")
as_dict_val :: proc(v: Val) -> (^Val_Dict, bool) {
	if v.kind == .Dict && v.data.dict_val != nil {
		return v.data.dict_val, true
	}
	return nil, false
}

@(private = "package")
as_handler_val :: proc(v: Val) -> (^Val_Handler, bool) {
	if v.kind == .Handler && v.data.handler_val != nil {
		return v.data.handler_val, true
	}
	return nil, false
}

@(private = "package")
as_range_val :: proc(v: Val) -> (^Val_Range, bool) {
	if v.kind == .Range && v.data.range_val != nil {
		return v.data.range_val, true
	}
	return nil, false
}

@(private = "package")
as_error_val :: proc(v: Val) -> (^Val_Error, bool) {
	if v.kind == .Error_Val && v.data.error_val != nil {
		return v.data.error_val, true
	}
	return nil, false
}

@(private = "package")
option_nesting_depth :: proc(mod: ^core_ir.Core_Module, ty: base.Type_Id) -> u32 {
	if mod == nil {
		return 0
	}
	depth: u32 = 0
	cur := ty
	for step := u32(0); step < 32; step += 1 {
		if u32(cur) == 0 || int(cur) >= len(mod.types_table) {
			return depth
		}
		td := mod.types_table[u32(cur)]
		if td.is_erased_distinct && td.underlying_type != base.INVALID_TYPE {
			cur = td.underlying_type
			continue
		}
		if td.kind != .Option {
			return depth
		}
		depth += 1
		cur = td.elem_type
	}
	return depth
}

@(private = "package")
is_opt_get_result :: proc(
	mod: ^core_ir.Core_Module,
	node_id: base.Core_Id,
	coll_node_id: base.Core_Id,
	is_map: bool,
) -> bool {
	if mod == nil || int(node_id) >= len(mod.types) {
		return false
	}
	node_ty := mod.types[u32(node_id)]
	node_depth := option_nesting_depth(mod, node_ty)
	if node_depth == 0 {
		return false
	}
	elem_ty := base.INVALID_TYPE
	if u32(coll_node_id) > 0 && int(coll_node_id) < len(mod.types) {
		coll_ty := mod.types[u32(coll_node_id)]
		if u32(coll_ty) > 0 && int(coll_ty) < len(mod.types_table) {
			cd := mod.types_table[u32(coll_ty)]
			elem_ty = cd.value_type if is_map else cd.elem_type
		}
	}
	return node_depth > option_nesting_depth(mod, elem_ty)
}

@(private = "package")
get_interned_name :: proc(mod: ^core_ir.Core_Module, id: base.Str_Id) -> string {
	if mod == nil || mod.interner == nil || id == base.INVALID_STR {
		return ""
	}
	if u32(id) > mod.interner.entry_count {
		return ""
	}
	return base.get_interned_string(mod.interner, id)
}

@(private = "package")
cmp_str_bytes :: proc(a: string, b: string) -> i64 {
	if a < b {
		return -1
	}
	if a > b {
		return 1
	}
	return 0
}

@(private = "package")
cmp_record_field_key :: proc(
	mod: ^core_ir.Core_Module,
	a: Val_Record_Field,
	b: Val_Record_Field,
) -> i64 {
	if a.name != b.name {
		sa := get_interned_name(mod, a.name)
		sb := get_interned_name(mod, b.name)
		c := cmp_str_bytes(sa, sb)
		if c != 0 {
			return c
		}
		if u32(a.name) < u32(b.name) {
			return -1
		}
		return 1
	}
	if a.occ_index < b.occ_index {
		return -1
	}
	if a.occ_index > b.occ_index {
		return 1
	}
	return 0
}

@(private = "package")
sort_record_fields :: proc(mod: ^core_ir.Core_Module, fields: []Val_Record_Field) {
	n := len(fields)
	if n <= 1 {
		return
	}
	for i := n / 2 - 1; i >= 0; i -= 1 {
		sift_down_fields(mod, fields, i, n)
	}
	for end := n - 1; end > 0; end -= 1 {
		fields[0], fields[end] = fields[end], fields[0]
		sift_down_fields(mod, fields, 0, end)
	}
}

@(private = "file")
sift_down_fields :: proc(
	mod: ^core_ir.Core_Module,
	fields: []Val_Record_Field,
	start: int,
	end: int,
) {
	root := start
	for root * 2 + 1 < end {
		child := root * 2 + 1
		swap_idx := root
		if cmp_record_field_key(mod, fields[swap_idx], fields[child]) < 0 {
			swap_idx = child
		}
		if child + 1 < end && cmp_record_field_key(mod, fields[swap_idx], fields[child + 1]) < 0 {
			swap_idx = child + 1
		}
		if swap_idx == root {
			return
		}
		fields[root], fields[swap_idx] = fields[swap_idx], fields[root]
		root = swap_idx
	}
}

@(private = "file")
cmp_bytes_slice :: proc(a: []u8, b: []u8) -> i64 {
	n := min(len(a), len(b))
	for i := 0; i < n; i += 1 {
		if a[i] < b[i] {
			return -1
		}
		if a[i] > b[i] {
			return 1
		}
	}
	if len(a) < len(b) {
		return -1
	}
	if len(a) > len(b) {
		return 1
	}
	return 0
}

@(private = "file")
cmp_f64_total :: proc(a: f64, b: f64) -> i64 {
	ca := base.canonicalize_f64(a)
	cb := base.canonicalize_f64(b)
	a_nan := math.is_nan(ca)
	b_nan := math.is_nan(cb)
	if a_nan && b_nan {
		return 0
	}
	if a_nan {
		return 1
	}
	if b_nan {
		return -1
	}
	if ca < cb {
		return -1
	}
	if ca > cb {
		return 1
	}
	return 0
}

@(private = "file")
cmp_val_slice :: proc(
	mod: ^core_ir.Core_Module,
	a: []Val,
	b: []Val,
	depth: u32,
) -> i64 {
	n := min(len(a), len(b))
	for i := 0; i < n; i += 1 {
		c := val_compare_depth(mod, a[i], b[i], depth + 1)
		if c != 0 {
			return c
		}
	}
	if len(a) < len(b) {
		return -1
	}
	if len(a) > len(b) {
		return 1
	}
	return 0
}

@(private = "file")
eq_val_slice :: proc(
	mod: ^core_ir.Core_Module,
	a: []Val,
	b: []Val,
	depth: u32,
) -> bool {
	if len(a) != len(b) {
		return false
	}
	for i := 0; i < len(a); i += 1 {
		if !val_eq_depth(mod, a[i], b[i], depth + 1) {
			return false
		}
	}
	return true
}

@(private = "file")
eq_record_fields :: proc(
	mod: ^core_ir.Core_Module,
	fa: []Val_Record_Field,
	fb: []Val_Record_Field,
	depth: u32,
) -> bool {
	if len(fa) != len(fb) {
		return false
	}
	for i := 0; i < len(fa); i += 1 {
		if cmp_record_field_key(mod, fa[i], fb[i]) != 0 {
			return false
		}
		if !val_eq_depth(mod, fa[i].val, fb[i].val, depth + 1) {
			return false
		}
	}
	return true
}

@(private = "file")
eq_map_entries :: proc(
	mod: ^core_ir.Core_Module,
	ea: []Val_Map_Entry,
	eb: []Val_Map_Entry,
	depth: u32,
) -> bool {
	if len(ea) != len(eb) {
		return false
	}
	for i := 0; i < len(ea); i += 1 {
		if !val_eq_depth(mod, ea[i].key, eb[i].key, depth + 1) {
			return false
		}
		if !val_eq_depth(mod, ea[i].val, eb[i].val, depth + 1) {
			return false
		}
	}
	return true
}

@(private = "file")
val_eq_aggregates :: proc(
	mod: ^core_ir.Core_Module,
	a: Val,
	b: Val,
	depth: u32,
) -> bool {
	switch a.kind {
	case .Record:
		ra, rb := a.data.record_val, b.data.record_val
		if ra == nil || rb == nil {
			return ra == rb
		}
		return eq_record_fields(mod, ra.fields, rb.fields, depth)
	case .Tuple:
		ta, tb := a.data.tuple_val, b.data.tuple_val
		if ta == nil || tb == nil {
			return ta == tb
		}
		return eq_val_slice(mod, ta.elems, tb.elems, depth)
	case .Variant:
		va, vb := a.data.variant_val, b.data.variant_val
		if va == nil || vb == nil {
			return va == vb
		}
		return va.tag == vb.tag && eq_val_slice(mod, va.fields, vb.fields, depth)
	case .Option_Some:
		oa, ob := a.data.opt_val, b.data.opt_val
		if oa == nil || ob == nil {
			return oa == ob
		}
		return val_eq_depth(mod, oa^, ob^, depth + 1)
	case .List:
		la, lb := a.data.list_val, b.data.list_val
		if la == nil || lb == nil {
			return la == lb
		}
		return eq_val_slice(mod, la.elems, lb.elems, depth)
	case .Vector:
		va, vb := a.data.vec_val, b.data.vec_val
		if va == nil || vb == nil {
			return va == vb
		}
		return eq_val_slice(mod, va.elems, vb.elems, depth)
	case .Map:
		ma, mb := a.data.map_val, b.data.map_val
		if ma == nil || mb == nil {
			return ma == mb
		}
		return eq_map_entries(mod, ma.entries, mb.entries, depth)
	case .Error_Val:
		ea, eb := a.data.error_val, b.data.error_val
		if ea == nil || eb == nil {
			return ea == eb
		}
		return ea.tag == eb.tag && val_eq_depth(mod, ea.payload, eb.payload, depth + 1)
	case .Unit, .Bool, .Int, .Float, .String, .Bytes, .Option_None, .Ref, .Range, .Closure,
		.Handler, .Fiber, .Channel, .Semaphore, .Cont, .Dict:
		unreachable()
	}
	unreachable()
}

@(private = "file")
val_eq_depth :: proc(mod: ^core_ir.Core_Module, a: Val, b: Val, depth: u32) -> bool {
	if depth >= MAX_VAL_DEPTH || a.kind != b.kind {
		return false
	}
	switch a.kind {
	case .Unit, .Option_None:
		return true
	case .Bool:
		return a.data.bool_val == b.data.bool_val
	case .Int:
		return a.data.int_val == b.data.int_val
	case .Float:
		return a.data.float_val == b.data.float_val
	case .String:
		return a.data.str_val == b.data.str_val
	case .Bytes:
		return cmp_bytes_slice(a.data.bytes_val, b.data.bytes_val) == 0
	case .Record, .Tuple, .Variant, .Option_Some, .List, .Vector, .Map, .Error_Val:
		return val_eq_aggregates(mod, a, b, depth)
	case .Ref:
		return a.data.ref_id == b.data.ref_id
	case .Range:
		ra, rb := a.data.range_val, b.data.range_val
		if ra == nil || rb == nil {
			return ra == rb
		}
		return ra.start == rb.start && ra.end == rb.end && ra.inclusive == rb.inclusive
	case .Closure:
		return a.data.closure_val == b.data.closure_val
	case .Handler:
		return a.data.handler_val == b.data.handler_val
	case .Fiber:
		return a.data.fiber_id == b.data.fiber_id
	case .Channel:
		return a.data.chan_id == b.data.chan_id
	case .Semaphore:
		return a.data.sem_id == b.data.sem_id
	case .Cont:
		return a.data.cont_id == b.data.cont_id
	case .Dict:
		return a.data.dict_val == b.data.dict_val
	}
	unreachable()
}

val_eq :: proc(mod: ^core_ir.Core_Module, a: Val, b: Val) -> bool {
	return val_eq_depth(mod, a, b, 0)
}

val_ref_eq :: proc(a: Val, b: Val) -> bool {
	if a.kind != b.kind {
		return false
	}
	switch a.kind {
	case .Unit, .Option_None:
		return true
	case .Bool:
		return a.data.bool_val == b.data.bool_val
	case .Int:
		return a.data.int_val == b.data.int_val
	case .Float:
		return a.data.float_val == b.data.float_val
	case .String:
		return a.data.str_val == b.data.str_val
	case .Bytes:
		return raw_data(a.data.bytes_val) == raw_data(b.data.bytes_val) &&
			len(a.data.bytes_val) == len(b.data.bytes_val)
	case .Record:
		return a.data.record_val == b.data.record_val
	case .Tuple:
		return a.data.tuple_val == b.data.tuple_val
	case .Variant:
		return a.data.variant_val == b.data.variant_val
	case .Option_Some:
		return a.data.opt_val == b.data.opt_val
	case .List:
		return a.data.list_val == b.data.list_val
	case .Vector:
		return a.data.vec_val == b.data.vec_val
	case .Map:
		return a.data.map_val == b.data.map_val
	case .Ref:
		return a.data.ref_id == b.data.ref_id
	case .Range:
		return a.data.range_val == b.data.range_val
	case .Closure:
		return a.data.closure_val == b.data.closure_val
	case .Handler:
		return a.data.handler_val == b.data.handler_val
	case .Error_Val:
		return a.data.error_val == b.data.error_val
	case .Fiber:
		return a.data.fiber_id == b.data.fiber_id
	case .Channel:
		return a.data.chan_id == b.data.chan_id
	case .Semaphore:
		return a.data.sem_id == b.data.sem_id
	case .Cont:
		return a.data.cont_id == b.data.cont_id
	case .Dict:
		return a.data.dict_val == b.data.dict_val
	}
	unreachable()
}

@(private = "file")
cmp_ptr_order :: proc(pa: rawptr, pb: rawptr) -> i64 {
	ua, ub := uintptr(pa), uintptr(pb)
	return -1 if ua < ub else (1 if ua > ub else 0)
}

@(private = "file")
cmp_record_fields :: proc(
	mod: ^core_ir.Core_Module,
	fa: []Val_Record_Field,
	fb: []Val_Record_Field,
	depth: u32,
) -> i64 {
	n := min(len(fa), len(fb))
	for i := 0; i < n; i += 1 {
		kc := cmp_record_field_key(mod, fa[i], fb[i])
		if kc != 0 {
			return kc
		}
		vc := val_compare_depth(mod, fa[i].val, fb[i].val, depth + 1)
		if vc != 0 {
			return vc
		}
	}
	return -1 if len(fa) < len(fb) else (1 if len(fa) > len(fb) else 0)
}

@(private = "file")
cmp_map_entries :: proc(
	mod: ^core_ir.Core_Module,
	ea: []Val_Map_Entry,
	eb: []Val_Map_Entry,
	depth: u32,
) -> i64 {
	n := min(len(ea), len(eb))
	for i := 0; i < n; i += 1 {
		kc := val_compare_depth(mod, ea[i].key, eb[i].key, depth + 1)
		if kc != 0 {
			return kc
		}
		vc := val_compare_depth(mod, ea[i].val, eb[i].val, depth + 1)
		if vc != 0 {
			return vc
		}
	}
	return -1 if len(ea) < len(eb) else (1 if len(ea) > len(eb) else 0)
}

@(private = "file")
val_compare_aggregates :: proc(
	mod: ^core_ir.Core_Module,
	a: Val,
	b: Val,
	depth: u32,
) -> i64 {
	switch a.kind {
	case .Record:
		ra, rb := a.data.record_val, b.data.record_val
		if ra == nil || rb == nil {
			return cmp_ptr_order(ra, rb)
		}
		return cmp_record_fields(mod, ra.fields, rb.fields, depth)
	case .Tuple:
		ta, tb := a.data.tuple_val, b.data.tuple_val
		if ta == nil || tb == nil {
			return cmp_ptr_order(ta, tb)
		}
		return cmp_val_slice(mod, ta.elems, tb.elems, depth)
	case .Variant:
		va, vb := a.data.variant_val, b.data.variant_val
		if va == nil || vb == nil {
			return cmp_ptr_order(va, vb)
		}
		if va.tag != vb.tag {
			return -1 if va.tag < vb.tag else 1
		}
		return cmp_val_slice(mod, va.fields, vb.fields, depth)
	case .Option_Some:
		oa, ob := a.data.opt_val, b.data.opt_val
		if oa == nil || ob == nil {
			return cmp_ptr_order(oa, ob)
		}
		return val_compare_depth(mod, oa^, ob^, depth + 1)
	case .List:
		la, lb := a.data.list_val, b.data.list_val
		if la == nil || lb == nil {
			return cmp_ptr_order(la, lb)
		}
		return cmp_val_slice(mod, la.elems, lb.elems, depth)
	case .Vector:
		va, vb := a.data.vec_val, b.data.vec_val
		if va == nil || vb == nil {
			return cmp_ptr_order(va, vb)
		}
		return cmp_val_slice(mod, va.elems, vb.elems, depth)
	case .Map:
		ma, mb := a.data.map_val, b.data.map_val
		if ma == nil || mb == nil {
			return cmp_ptr_order(ma, mb)
		}
		return cmp_map_entries(mod, ma.entries, mb.entries, depth)
	case .Error_Val:
		ea, eb := a.data.error_val, b.data.error_val
		if ea == nil || eb == nil {
			return cmp_ptr_order(ea, eb)
		}
		if ea.tag != eb.tag {
			return -1 if ea.tag < eb.tag else 1
		}
		return val_compare_depth(mod, ea.payload, eb.payload, depth + 1)
	case .Unit, .Bool, .Int, .Float, .String, .Bytes, .Option_None, .Ref, .Range, .Closure,
		.Handler, .Fiber, .Channel, .Semaphore, .Cont, .Dict:
		unreachable()
	}
	unreachable()
}

@(private = "file")
val_compare_handles :: proc(a: Val, b: Val) -> i64 {
	switch a.kind {
	case .Ref:
		return -1 if a.data.ref_id < b.data.ref_id else (1 if a.data.ref_id > b.data.ref_id else 0)
	case .Range:
		ra, rb := a.data.range_val, b.data.range_val
		if ra == nil || rb == nil {
			return cmp_ptr_order(ra, rb)
		}
		if ra.start != rb.start {
			return -1 if ra.start < rb.start else 1
		}
		if ra.end != rb.end {
			return -1 if ra.end < rb.end else 1
		}
		if ra.inclusive != rb.inclusive {
			return -1 if !ra.inclusive else 1
		}
		return 0
	case .Fiber:
		fa := a.data.fiber_id
		fb := b.data.fiber_id
		return -1 if fa < fb else (1 if fa > fb else 0)
	case .Channel:
		return -1 if a.data.chan_id < b.data.chan_id else (1 if a.data.chan_id > b.data.chan_id else 0)
	case .Semaphore:
		return -1 if a.data.sem_id < b.data.sem_id else (1 if a.data.sem_id > b.data.sem_id else 0)
	case .Cont:
		return -1 if a.data.cont_id < b.data.cont_id else (1 if a.data.cont_id > b.data.cont_id else 0)
	case .Closure:
		return cmp_ptr_order(a.data.closure_val, b.data.closure_val)
	case .Handler:
		return cmp_ptr_order(a.data.handler_val, b.data.handler_val)
	case .Dict:
		return cmp_ptr_order(a.data.dict_val, b.data.dict_val)
	case .Unit, .Bool, .Int, .Float, .String, .Bytes, .Record, .Tuple, .Variant, .Option_None,
		.Option_Some, .List, .Vector, .Map, .Error_Val:
		unreachable()
	}
	unreachable()
}

@(private = "file")
val_compare_depth :: proc(mod: ^core_ir.Core_Module, a: Val, b: Val, depth: u32) -> i64 {
	if depth >= MAX_VAL_DEPTH {
		return 0
	}
	if a.kind != b.kind {
		return -1 if u8(a.kind) < u8(b.kind) else 1
	}
	switch a.kind {
	case .Unit, .Option_None:
		return 0
	case .Bool:
		if a.data.bool_val == b.data.bool_val {
			return 0
		}
		return -1 if !a.data.bool_val else 1
	case .Int:
		ai := a.data.int_val
		bi := b.data.int_val
		return -1 if ai < bi else (1 if ai > bi else 0)
	case .Float:
		return cmp_f64_total(a.data.float_val, b.data.float_val)
	case .String:
		return cmp_str_bytes(a.data.str_val, b.data.str_val)
	case .Bytes:
		return cmp_bytes_slice(a.data.bytes_val, b.data.bytes_val)
	case .Record, .Tuple, .Variant, .Option_Some, .List, .Vector, .Map, .Error_Val:
		return val_compare_aggregates(mod, a, b, depth)
	case .Ref, .Range, .Closure, .Handler, .Fiber, .Channel, .Semaphore, .Cont, .Dict:
		return val_compare_handles(a, b)
	}
	unreachable()
}

val_compare :: proc(mod: ^core_ir.Core_Module, a: Val, b: Val) -> i64 {
	return val_compare_depth(mod, a, b, 0)
}
