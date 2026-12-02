package ast

import "core:mem"
import "core:mem/virtual"
import "exp:base"

RESERVED_POISON_BYTE :: byte(0xAA)

when ODIN_ARCH == .wasm32 {
	MAX_COMMIT_QUANTUM_BYTES      :: uint(64 * 1024)
	MAX_WASM_RESERVED_ARRAY_BYTES :: uint(2 * 1024 * 1024)
} else {
	MAX_COMMIT_QUANTUM_BYTES :: uint(256 * 1024)
}

Reserved_Array :: struct($T: typeid) {
	data:            [^]T,
	len_count:       u32,
	committed_count: u32,
	max_count:       u32,
	reserved_bytes:  uint,
	committed_bytes: uint,
	page_size_bytes: uint,
	poison_uninit:   bool,
}

@(private = "file")
checked_mul_uint :: proc(a: uint, b: uint) -> (uint, bool) {
	if a == 0 || b == 0 {
		return 0, true
	}
	if a > max(uint) / b {
		return 0, false
	}
	return a * b, true
}

@(private = "file")
reserved_assert_invariants :: proc(arr: ^Reserved_Array($T)) {
	when ODIN_DEBUG || ODIN_TEST {
		assert(arr != nil)
		assert(arr.len_count <= arr.committed_count)
		assert(arr.committed_count <= arr.max_count)
		assert(arr.committed_bytes <= arr.reserved_bytes)
	}
}

@(private = "file")
reserved_commit_to_bytes :: proc(
	arr: ^Reserved_Array($T),
	target_bytes: uint,
) -> mem.Allocator_Error {
	reserved_assert_invariants(arr)
	assert(target_bytes <= arr.reserved_bytes)
	if target_bytes <= arr.committed_bytes {
		return nil
	}
	commit_len_bytes := target_bytes - arr.committed_bytes
	base_bytes := ([^]byte)(arr.data)
	commit_ptr := rawptr(&base_bytes[arr.committed_bytes])
	err := virtual.commit(commit_ptr, commit_len_bytes)
	if err != nil {
		return err
	}
	if arr.poison_uninit {
		assert(commit_len_bytes <= uint(max(int)))
		mem.set(commit_ptr, RESERVED_POISON_BYTE, int(commit_len_bytes))
	}
	arr.committed_bytes = target_bytes
	capacity_elems := arr.committed_bytes / uint(size_of(T))
	arr.committed_count = u32(min(uint(arr.max_count), capacity_elems))
	return nil
}

reserved_init :: proc(
	arr: ^Reserved_Array($T),
	max_count: u32,
	initial_hint: u32 = 0,
	poison_uninit := false,
) -> mem.Allocator_Error {
	assert(arr != nil)
	assert(size_of(T) > 0)
	page_size_bytes := uint(mem.PAGE_SIZE)
	assert(page_size_bytes > 0 && (page_size_bytes & (page_size_bytes - 1)) == 0)
	assert(uint(align_of(T)) <= page_size_bytes)
	arr^ = {}
	if max_count == 0 {
		arr.page_size_bytes = page_size_bytes
		arr.poison_uninit = poison_uninit
		return nil
	}
	raw_reserve_bytes, mul_ok := checked_mul_uint(uint(max_count), uint(size_of(T)))
	if !mul_ok {
		return .Invalid_Argument
	}
	aligned_reserve_bytes, align_ok := base.checked_align_up_uint(
		raw_reserve_bytes,
		page_size_bytes,
	)
	if !align_ok || aligned_reserve_bytes == 0 {
		return .Invalid_Argument
	}
	when ODIN_ARCH == .wasm32 {
		if aligned_reserve_bytes > MAX_WASM_RESERVED_ARRAY_BYTES {
			return .Out_Of_Memory
		}
	}
	reserved, err := virtual.reserve(aligned_reserve_bytes)
	if err != nil {
		return err
	}
	arr^ = Reserved_Array(T){
		data            = ([^]T)(raw_data(reserved)),
		max_count       = max_count,
		reserved_bytes  = uint(len(reserved)),
		page_size_bytes = page_size_bytes,
		poison_uninit   = poison_uninit,
	}
	clamped_hint := min(initial_hint, max_count)
	if clamped_hint > 0 {
		hint_bytes := uint(clamped_hint) * uint(size_of(T))
		commit_bytes, hint_ok := base.checked_align_up_uint(hint_bytes, page_size_bytes)
		assert(hint_ok && commit_bytes <= arr.reserved_bytes)
		commit_err := reserved_commit_to_bytes(arr, commit_bytes)
		if commit_err != nil {
			reserved_destroy(arr)
			return commit_err
		}
		assert(arr.committed_count >= clamped_hint)
	}
	return nil
}

reserved_ensure_capacity :: proc(arr: ^Reserved_Array($T), add_count: u32) -> bool {
	reserved_assert_invariants(arr)
	if add_count == 0 {
		return true
	}
	if add_count > arr.max_count - arr.len_count {
		return false
	}
	needed_count := arr.len_count + add_count
	if needed_count <= arr.committed_count {
		return true
	}
	needed_bytes := uint(needed_count) * uint(size_of(T))
	min_commit_bytes, align_ok := base.checked_align_up_uint(needed_bytes, arr.page_size_bytes)
	if !align_ok || min_commit_bytes > arr.reserved_bytes {
		return false
	}
	target_bytes := min_commit_bytes
	if arr.committed_bytes > 0 {
		quantum := min(arr.committed_bytes, MAX_COMMIT_QUANTUM_BYTES)
		quantum = max(quantum, arr.page_size_bytes)
		grown_bytes, add_ok := base.checked_add_uint(arr.committed_bytes, quantum)
		if !add_ok || grown_bytes > arr.reserved_bytes {
			grown_bytes = arr.reserved_bytes
		}
		target_bytes = max(min_commit_bytes, grown_bytes)
	}
	target_aligned, target_ok := base.checked_align_up_uint(target_bytes, arr.page_size_bytes)
	if !target_ok || target_aligned > arr.reserved_bytes {
		target_aligned = arr.reserved_bytes
	}
	if err := reserved_commit_to_bytes(arr, target_aligned); err != nil {
		return false
	}
	assert(arr.committed_count >= needed_count)
	return true
}

reserved_push :: proc(arr: ^Reserved_Array($T), value: T) -> (u32, bool) {
	reserved_assert_invariants(arr)
	if !reserved_ensure_capacity(arr, 1) {
		return 0, false
	}
	index := arr.len_count
	arr.data[index] = value
	arr.len_count += 1
	return index, true
}

reserved_reserve_slice :: proc(arr: ^Reserved_Array($T), count: u32) -> (u32, []T, bool) {
	reserved_assert_invariants(arr)
	if count == 0 {
		return arr.len_count, nil, true
	}
	if !reserved_ensure_capacity(arr, count) {
		return 0, nil, false
	}
	start_index := arr.len_count
	arr.len_count += count
	return start_index, arr.data[start_index : start_index + count], true
}

reserved_push_slice :: proc(arr: ^Reserved_Array($T), items: []T) -> (u32, bool) {
	reserved_assert_invariants(arr)
	count, count_ok := base.int_to_u32(len(items))
	if !count_ok {
		return 0, false
	}
	start_index, dst, ok := reserved_reserve_slice(arr, count)
	if !ok {
		return 0, false
	}
	if count > 0 {
		copy(dst, items)
	}
	return start_index, true
}

reserved_get :: proc(arr: ^Reserved_Array($T), index: u32) -> T {
	reserved_assert_invariants(arr)
	assert(index < arr.len_count)
	return arr.data[index]
}

reserved_get_ptr :: proc(arr: ^Reserved_Array($T), index: u32) -> ^T {
	reserved_assert_invariants(arr)
	assert(index < arr.len_count)
	return &arr.data[index]
}

reserved_slice :: proc(arr: ^Reserved_Array($T)) -> []T {
	reserved_assert_invariants(arr)
	if arr.len_count == 0 {
		return nil
	}
	return arr.data[:arr.len_count]
}

reserved_subslice :: proc(arr: ^Reserved_Array($T), start: u32, end: u32) -> []T {
	reserved_assert_invariants(arr)
	assert(start <= end)
	assert(end <= arr.len_count)
	if start == end {
		return nil
	}
	return arr.data[start:end]
}

reserved_truncate :: proc(arr: ^Reserved_Array($T), new_len: u32) {
	reserved_assert_invariants(arr)
	assert(new_len <= arr.len_count)
	if arr.poison_uninit && new_len < arr.len_count {
		byte_offset := uint(new_len) * uint(size_of(T))
		poison_bytes := uint(arr.len_count - new_len) * uint(size_of(T))
		assert(poison_bytes <= uint(max(int)))
		base_bytes := ([^]byte)(arr.data)
		mem.set(rawptr(&base_bytes[byte_offset]), RESERVED_POISON_BYTE, int(poison_bytes))
	}
	arr.len_count = new_len
}

reserved_poison_unused :: proc(arr: ^Reserved_Array($T)) {
	reserved_assert_invariants(arr)
	if arr.data == nil || arr.committed_bytes == 0 {
		return
	}
	live_bytes := uint(arr.len_count) * uint(size_of(T))
	assert(live_bytes <= arr.committed_bytes)
	unused_bytes := arr.committed_bytes - live_bytes
	if unused_bytes > 0 {
		assert(unused_bytes <= uint(max(int)))
		base_bytes := ([^]byte)(arr.data)
		mem.set(rawptr(&base_bytes[live_bytes]), RESERVED_POISON_BYTE, int(unused_bytes))
	}
}

reserved_reset_and_decommit :: proc(arr: ^Reserved_Array($T)) {
	reserved_assert_invariants(arr)
	arr.len_count = 0
	if arr.data != nil && arr.committed_bytes > 0 {
		virtual.decommit(arr.data, arr.committed_bytes)
		arr.committed_bytes = 0
		arr.committed_count = 0
	}
}

reserved_destroy :: proc(arr: ^Reserved_Array($T)) {
	reserved_assert_invariants(arr)
	if arr.data != nil && arr.reserved_bytes > 0 {
		virtual.release(arr.data, arr.reserved_bytes)
	}
	arr^ = {}
}

reserved_stats :: proc(arr: ^Reserved_Array($T)) -> base.Memory_Stats {
	reserved_assert_invariants(arr)
	live_bytes := uint(arr.len_count) * uint(size_of(T))
	assert(live_bytes <= arr.committed_bytes)
	reclaimable_bytes: uint = 0
	if arr.committed_bytes > 0 && arr.page_size_bytes > 0 {
		keep_bytes, ok := base.checked_align_up_uint(live_bytes, arr.page_size_bytes)
		assert(ok && keep_bytes <= arr.committed_bytes)
		reclaimable_bytes = arr.committed_bytes - keep_bytes
	}
	return base.Memory_Stats{
		live_bytes            = live_bytes,
		reserved_bytes        = arr.reserved_bytes,
		committed_bytes       = arr.committed_bytes,
		unused_retained_bytes = arr.committed_bytes - live_bytes,
		reclaimable_bytes     = reclaimable_bytes,
	}
}
