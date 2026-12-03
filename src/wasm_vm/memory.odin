package wasm_vm

import "core:mem"
import "exp:base"

linear_memory_init :: proc(
	lm: ^Linear_Memory,
	min_pages: u32,
	mod_max_pages: u32,
	has_mod_max: bool,
	limit_bytes: u32,
) -> bool {
	assert(lm != nil)
	lm^ = {}
	cap_bytes := min(limit_bytes, base.MAX_MACRO_MEMORY_BYTES)
	limit_pages := cap_bytes / WASM_PAGE_BYTES
	max_p := limit_pages
	if has_mod_max && mod_max_pages < max_p {
		max_p = mod_max_pages
	}
	if min_pages > max_p {
		return false
	}
	reserve_bytes := max(uint(max_p) * uint(WASM_PAGE_BYTES), uint(WASM_PAGE_BYTES))
	if base.virtual_arena_init(&lm.arena, reserve_bytes) != nil {
		return false
	}
	lm.initialized = true
	lm.max_pages = max_p
	lm.limit_pages = limit_pages
	if min_pages > 0 {
		init_bytes := int(min_pages) * int(WASM_PAGE_BYTES)
		alloc := base.virtual_arena_allocator(&lm.arena)
		buf, err := mem.alloc_bytes(init_bytes, 16, alloc)
		if err != nil {
			linear_memory_destroy(lm)
			return false
		}
		lm.data = buf
		lm.pages = min_pages
	}
	return true
}

linear_memory_destroy :: proc(lm: ^Linear_Memory) {
	assert(lm != nil)
	if lm.initialized {
		base.virtual_arena_destroy(&lm.arena)
	}
	lm^ = {}
}

linear_memory_reset :: proc(lm: ^Linear_Memory, mod: ^Module, decommit := false) -> Trap_Kind {
	assert(lm != nil && mod != nil)
	if !lm.initialized {
		return .None
	}
	min_pages := mod.mem_min_pages
	if decommit || lm.pages > min_pages {
		base.virtual_arena_reset(&lm.arena)
		if decommit {
			base.virtual_arena_decommit_unused(&lm.arena)
		}
		lm.data = nil
		lm.pages = 0
		if min_pages > 0 {
			init_bytes := int(min_pages) * int(WASM_PAGE_BYTES)
			alloc := base.virtual_arena_allocator(&lm.arena)
			buf, err := mem.alloc_bytes(init_bytes, 16, alloc)
			if err != nil {
				return .Memory_OOB
			}
			lm.data = buf
			lm.pages = min_pages
		}
	} else if len(lm.data) > 0 {
		mem.zero_slice(lm.data)
	}
	for seg in mod.data_segs {
		if seg.is_passive {
			continue
		}
		end, ok := base.checked_add_u32(seg.offset, seg.data_len)
		if !ok || int(end) > len(lm.data) {
			return .Memory_OOB
		}
		if seg.data_len > 0 {
			src := mod.data_bytes[seg.data_start : seg.data_start + seg.data_len]
			copy(lm.data[seg.offset:end], src)
		}
	}
	return .None
}

linear_memory_grow :: proc(lm: ^Linear_Memory, delta_pages: u32) -> i32 {
	assert(lm != nil)
	if !lm.initialized {
		return -1
	}
	old_pages := lm.pages
	new_pages, add_ok := base.checked_add_u32(old_pages, delta_pages)
	if !add_ok || new_pages > lm.max_pages {
		return -1
	}
	if delta_pages == 0 {
		return i32(old_pages)
	}
	add_bytes := int(delta_pages) * int(WASM_PAGE_BYTES)
	alloc := base.virtual_arena_allocator(&lm.arena)
	_, err := mem.alloc_bytes(add_bytes, 1, alloc)
	if err != nil {
		return -1
	}
	total_bytes := int(new_pages) * int(WASM_PAGE_BYTES)
	// INVARIANT: Virtual_Arena allocates contiguously from base_ptr after linear_memory_reset.
	lm.data = ([^]u8)(lm.arena.base_ptr)[:total_bytes]
	lm.pages = new_pages
	return i32(old_pages)
}

mem_check_bounds :: proc(
	lm: ^Linear_Memory,
	base_addr: u32,
	offset: u32,
	width: u32,
) -> (u32, bool) {
	addr := u64(base_addr) + u64(offset)
	end := addr + u64(width)
	if end > u64(len(lm.data)) {
		return 0, false
	}
	return u32(addr), true
}

mem_copy :: proc(lm: ^Linear_Memory, dst: u32, src: u32, n: u32) -> Trap_Kind {
	d_end := u64(dst) + u64(n)
	s_end := u64(src) + u64(n)
	if d_end > u64(len(lm.data)) || s_end > u64(len(lm.data)) {
		return .Memory_OOB
	}
	if n > 0 {
		mem.copy(raw_data(lm.data[dst:]), raw_data(lm.data[src:]), int(n))
	}
	return .None
}

mem_fill :: proc(lm: ^Linear_Memory, dst: u32, val: u8, n: u32) -> Trap_Kind {
	d_end := u64(dst) + u64(n)
	if d_end > u64(len(lm.data)) {
		return .Memory_OOB
	}
	if n > 0 {
		mem.set(raw_data(lm.data[dst:]), val, int(n))
	}
	return .None
}

mem_read_slice :: proc(lm: ^Linear_Memory, ptr: u32, length: u32) -> ([]u8, bool) {
	end := u64(ptr) + u64(length)
	if end > u64(len(lm.data)) {
		return nil, false
	}
	if length == 0 {
		return nil, true
	}
	return lm.data[ptr : ptr + length], true
}

mem_write_slice :: proc(lm: ^Linear_Memory, ptr: u32, bytes: []u8) -> bool {
	end := u64(ptr) + u64(len(bytes))
	if end > u64(len(lm.data)) {
		return false
	}
	if len(bytes) > 0 {
		copy(lm.data[ptr:ptr + u32(len(bytes))], bytes)
	}
	return true
}
