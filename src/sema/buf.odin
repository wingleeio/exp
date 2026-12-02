package sema

import "core:mem"
import "exp:base"

MAX_TYPE_LEVEL         :: u16(1_024)
MAX_UNIFY_STEPS        :: u32(65_536)
MAX_TYPE_DEPTH         :: u32(128)
MAX_ROW_LEN            :: u16(256)
MAX_CTORS_PER_TYPE     :: u32(1_024)
MAX_HANDLERS_PER_BLOCK :: u32(64)
MAX_MATCH_MATRIX_CELLS :: u32(65_536)
MAX_DECISION_NODES     :: u32(16_384)
MAX_UNIFY_CHAIN        :: u32(4_096)
MAX_ROW_MAP_STEPS      :: u32(4_096)
MAX_SEMA_POOL_ITEMS    :: u32(4 * 1024 * 1024)

Ctor_Set_Id :: distinct u32
Lin_Id      :: distinct u32
Region_Id   :: distinct u32
Type_Def_Id :: distinct u32
Fn_Def_Id   :: distinct u32
Bind_Def_Id :: distinct u32
Ctor_Def_Id :: distinct u32
Abil_Def_Id :: distinct u32
Eff_Def_Id  :: distinct u32
Hdl_Def_Id  :: distinct u32
Local_Sym   :: distinct u32
Esc_Node_Id :: distinct u32

INVALID_CTOR_SET :: Ctor_Set_Id(0)
INVALID_LIN      :: Lin_Id(0)
INVALID_TYPE_DEF :: Type_Def_Id(0)
INVALID_FN_DEF   :: Fn_Def_Id(0)
INVALID_BIND_DEF :: Bind_Def_Id(0)
INVALID_CTOR_DEF :: Ctor_Def_Id(0)
INVALID_ABIL_DEF :: Abil_Def_Id(0)
INVALID_EFF_DEF  :: Eff_Def_Id(0)
INVALID_HDL_DEF  :: Hdl_Def_Id(0)
INVALID_LOCAL    :: Local_Sym(0)
INVALID_ESC_NODE :: Esc_Node_Id(0)

NO_EDGE :: u32(max(u32))

Dyn_Buf :: struct($T: typeid) {
	items: []T,
	count: u32,
	max:   u32,
}

buf_init :: proc(buf: ^Dyn_Buf($T), max_items: u32 = MAX_SEMA_POOL_ITEMS) {
	assert(buf != nil)
	buf^ = Dyn_Buf(T){max = max_items}
}

buf_destroy :: proc(buf: ^Dyn_Buf($T), alloc: mem.Allocator) {
	assert(buf != nil)
	if len(buf.items) > 0 && alloc.procedure != nil {
		mem.free_with_size(raw_data(buf.items), len(buf.items) * size_of(T), alloc)
	}
	buf^ = {}
}

buf_clear :: proc(buf: ^Dyn_Buf($T)) {
	assert(buf != nil)
	buf.count = 0
}

buf_slice :: proc(buf: ^Dyn_Buf($T)) -> []T {
	assert(buf != nil)
	assert(buf.count <= u32(len(buf.items)))
	return buf.items[:buf.count]
}

@(private = "file")
buf_next_cap :: proc(cur_cap: u32, needed: u32, max_cap: u32) -> (u32, bool) {
	if needed > max_cap {
		return 0, false
	}
	if needed <= cur_cap {
		return cur_cap, true
	}
	next_cap := max(u32(16), cur_cap)
	if next_cap > max_cap {
		next_cap = max_cap
	}
	for next_cap < needed {
		if next_cap > max_cap / 2 {
			next_cap = max_cap
			break
		}
		next_cap *= 2
	}
	assert(next_cap >= needed && next_cap <= max_cap)
	return next_cap, true
}

buf_pre_size :: proc(buf: ^Dyn_Buf($T), alloc: mem.Allocator, target: u32) -> bool {
	assert(buf != nil)
	assert(alloc.procedure != nil)
	if target <= u32(len(buf.items)) {
		return true
	}
	max_cap := buf.max if buf.max > 0 else MAX_SEMA_POOL_ITEMS
	capped := min(target, max_cap)
	new_bytes, mul_ok := base.checked_mul_u32(capped, u32(size_of(T)))
	if !mul_ok {
		return false
	}
	raw: []byte
	err: mem.Allocator_Error
	if len(buf.items) == 0 {
		raw, err = alloc.procedure(
			alloc.data, .Alloc_Non_Zeroed, int(new_bytes), align_of(T), nil, 0,
		)
	} else {
		raw, err = alloc.procedure(
			alloc.data, .Resize_Non_Zeroed, int(new_bytes), align_of(T),
			raw_data(buf.items), len(buf.items) * size_of(T),
		)
	}
	if err != nil {
		return false
	}
	buf.items = ([^]T)(raw_data(raw))[:capped]
	return true
}

buf_ensure :: proc(buf: ^Dyn_Buf($T), alloc: mem.Allocator, needed: u32) -> bool {
	assert(buf != nil)
	assert(alloc.procedure != nil)
	max_cap := buf.max if buf.max > 0 else MAX_SEMA_POOL_ITEMS
	if needed <= u32(len(buf.items)) {
		return true
	}
	next_cap, cap_ok := buf_next_cap(u32(len(buf.items)), needed, max_cap)
	if !cap_ok {
		return false
	}
	new_bytes, mul_ok := base.checked_mul_u32(next_cap, u32(size_of(T)))
	if !mul_ok {
		return false
	}
	raw: []byte
	err: mem.Allocator_Error
	if len(buf.items) == 0 {
		raw, err = alloc.procedure(
			alloc.data, .Alloc_Non_Zeroed, int(new_bytes), align_of(T), nil, 0,
		)
	} else {
		raw, err = alloc.procedure(
			alloc.data,
			.Resize_Non_Zeroed,
			int(new_bytes),
			align_of(T),
			raw_data(buf.items),
			len(buf.items) * size_of(T),
		)
	}
	if err != nil {
		return false
	}
	buf.items = ([^]T)(raw_data(raw))[:next_cap]
	return true
}

buf_reserve :: proc(buf: ^Dyn_Buf($T), alloc: mem.Allocator, add_count: u32) -> (u32, bool) {
	assert(buf != nil)
	needed, ok := base.checked_add_u32(buf.count, add_count)
	if !ok || !buf_ensure(buf, alloc, needed) {
		return 0, false
	}
	start := buf.count
	buf.count = needed
	return start, true
}

buf_push :: proc(buf: ^Dyn_Buf($T), alloc: mem.Allocator, val: T) -> (u32, bool) {
	idx, ok := buf_reserve(buf, alloc, 1)
	if !ok {
		return 0, false
	}
	buf.items[idx] = val
	return idx, true
}

buf_push_slice :: proc(buf: ^Dyn_Buf($T), alloc: mem.Allocator, vals: []T) -> (u32, bool) {
	cnt, cnt_ok := base.int_to_u32(len(vals))
	if !cnt_ok {
		return 0, false
	}
	if cnt == 0 {
		return buf.count, true
	}
	start, ok := buf_reserve(buf, alloc, cnt)
	if !ok {
		return 0, false
	}
	copy(buf.items[start:start + cnt], vals)
	return start, true
}

buf_resize_zeroed :: proc(buf: ^Dyn_Buf($T), alloc: mem.Allocator, count: u32) -> bool {
	assert(buf != nil)
	if !buf_ensure(buf, alloc, count) {
		return false
	}
	if count > buf.count {
		mem.zero_slice(buf.items[buf.count:count])
	}
	buf.count = count
	return true
}

alloc_zero_slice :: proc(alloc: mem.Allocator, $T: typeid, count: u32) -> ([]T, bool) {
	assert(alloc.procedure != nil)
	if count == 0 {
		return nil, true
	}
	bytes, ok := base.checked_mul_u32(count, u32(size_of(T)))
	if !ok {
		return nil, false
	}
	raw, err := alloc.procedure(alloc.data, .Alloc, int(bytes), align_of(T), nil, 0)
	if err != nil {
		return nil, false
	}
	return ([^]T)(raw_data(raw))[:count], true
}

free_typed_slice :: proc(alloc: mem.Allocator, s: []$T) {
	if len(s) > 0 && alloc.procedure != nil {
		mem.free_with_size(raw_data(s), len(s) * size_of(T), alloc)
	}
}

compute_sort_prefix :: proc(text: string) -> u64 {
	raw := transmute([]byte)text
	n := min(len(raw), 8)
	prefix: u64 = 0
	for i := 0; i < n; i += 1 {
		prefix |= u64(raw[i]) << u32((7 - i) * 8)
	}
	return prefix
}

compare_label_syms :: proc(
	interner: ^base.String_Interner,
	a: base.Str_Id,
	a_prefix: u64,
	b: base.Str_Id,
	b_prefix: u64,
) -> int {
	if a == b {
		return 0
	}
	if a_prefix < b_prefix {
		return -1
	}
	if a_prefix > b_prefix {
		return 1
	}
	sa := base.get_interned_string(interner, a)
	sb := base.get_interned_string(interner, b)
	if sa < sb {
		return -1
	}
	if sa > sb {
		return 1
	}
	return 0
}
