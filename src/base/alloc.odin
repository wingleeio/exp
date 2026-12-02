package base

import "base:runtime"
import "core:mem"
import "core:mem/virtual"

POISON_UNINIT_BYTE :: byte(0xCD)
POISON_FREED_BYTE  :: byte(0xDD)

Counting_Allocator :: struct {
	backing:           mem.Allocator,
	live_bytes:        u64,
	peak_bytes:        u64,
	total_alloc_count: u64,
	total_free_count:  u64,
	fail_after_count:  i64,
	poison_uninit:     bool,
}

Trap_Allocator :: struct {
	attempt_count: u64,
}

Memory_Stats :: struct {
	live_bytes:            uint,
	reserved_bytes:        uint,
	committed_bytes:       uint,
	unused_retained_bytes: uint,
	reclaimable_bytes:     uint,
}

Virtual_Arena :: struct {
	base_ptr:             [^]byte,
	reserved_bytes:       uint,
	committed_bytes:      uint,
	used_bytes:           uint,
	high_water_bytes:     uint,
	page_size_bytes:      uint,
	commit_quantum_bytes: uint,
	poison_uninit:        bool,
}

Scratch_Mark :: struct {
	arena:      ^Virtual_Arena,
	used_bytes: uint,
}

scratch_mark_save :: proc(alloc: mem.Allocator) -> Scratch_Mark {
	if alloc.procedure == virtual_arena_allocator_proc && alloc.data != nil {
		arena := (^Virtual_Arena)(alloc.data)
		return Scratch_Mark{arena = arena, used_bytes = arena.used_bytes}
	}
	return {}
}

scratch_mark_restore :: proc(mark: Scratch_Mark) {
	if mark.arena != nil && mark.used_bytes <= mark.arena.used_bytes {
		mark.arena.used_bytes = mark.used_bytes
	}
}

Lifetime_Allocators :: struct {
	persistent_arena:   Virtual_Arena,
	workspace_arena:    Virtual_Arena,
	compilation_arena:  Virtual_Arena,
	pass_scratch_arena: Virtual_Arena,
	persistent:         mem.Allocator,
	workspace:          mem.Allocator,
	compilation:        mem.Allocator,
	pass_scratch:       mem.Allocator,
}

counting_allocator_init :: proc(
	state: ^Counting_Allocator,
	backing: mem.Allocator,
	poison_uninit := false,
	fail_after_count: i64 = -1,
) {
	assert(state != nil)
	assert(backing.procedure != nil)
	state^ = Counting_Allocator{
		backing          = backing,
		fail_after_count = fail_after_count,
		poison_uninit    = poison_uninit,
	}
}

counting_allocator :: proc(state: ^Counting_Allocator) -> mem.Allocator {
	assert(state != nil)
	assert(state.backing.procedure != nil)
	return mem.Allocator{procedure = counting_allocator_proc, data = state}
}

@(private = "file")
counting_check_inject_failure :: proc(state: ^Counting_Allocator) -> bool {
	if state.fail_after_count == 0 {
		return true
	}
	if state.fail_after_count > 0 {
		state.fail_after_count -= 1
	}
	return false
}

@(private = "file")
counting_alloc :: proc(
	state: ^Counting_Allocator,
	mode: mem.Allocator_Mode,
	size: int,
	alignment: int,
	location: runtime.Source_Code_Location,
) -> ([]byte, mem.Allocator_Error) {
	if size < 0 {
		return nil, .Invalid_Argument
	}
	if size == 0 {
		return nil, nil
	}
	if counting_check_inject_failure(state) {
		return nil, .Out_Of_Memory
	}
	data, err := state.backing.procedure(
		state.backing.data,
		mode,
		size,
		alignment,
		nil,
		0,
		location,
	)
	if err != nil {
		return nil, err
	}
	assert(len(data) >= size)
	state.total_alloc_count += 1
	state.live_bytes += u64(size)
	if state.live_bytes > state.peak_bytes {
		state.peak_bytes = state.live_bytes
	}
	if mode == .Alloc_Non_Zeroed && state.poison_uninit {
		mem.set(raw_data(data), POISON_UNINIT_BYTE, size)
	}
	return data, nil
}

@(private = "file")
counting_free :: proc(
	state: ^Counting_Allocator,
	old_memory: rawptr,
	old_size: int,
	alignment: int,
	location: runtime.Source_Code_Location,
) -> ([]byte, mem.Allocator_Error) {
	if old_memory == nil {
		return nil, nil
	}
	if old_size < 0 {
		return nil, .Invalid_Argument
	}
	if state.poison_uninit && old_size > 0 {
		mem.set(old_memory, POISON_FREED_BYTE, old_size)
	}
	data, err := state.backing.procedure(
		state.backing.data,
		.Free,
		0,
		alignment,
		old_memory,
		old_size,
		location,
	)
	if err != nil {
		return data, err
	}
	state.total_free_count += 1
	if old_size > 0 {
		assert(u64(old_size) <= state.live_bytes)
		state.live_bytes -= u64(old_size)
	}
	return data, nil
}

@(private = "file")
counting_resize :: proc(
	state: ^Counting_Allocator,
	mode: mem.Allocator_Mode,
	size: int,
	alignment: int,
	old_memory: rawptr,
	old_size: int,
	location: runtime.Source_Code_Location,
) -> ([]byte, mem.Allocator_Error) {
	if size < 0 || old_size < 0 {
		return nil, .Invalid_Argument
	}
	if old_memory == nil {
		alloc_mode: mem.Allocator_Mode = .Alloc if mode == .Resize else .Alloc_Non_Zeroed
		return counting_alloc(state, alloc_mode, size, alignment, location)
	}
	if size == 0 {
		return counting_free(state, old_memory, old_size, alignment, location)
	}
	if counting_check_inject_failure(state) {
		return nil, .Out_Of_Memory
	}
	data, err := state.backing.procedure(
		state.backing.data,
		mode,
		size,
		alignment,
		old_memory,
		old_size,
		location,
	)
	if err != nil {
		return nil, err
	}
	assert(len(data) >= size)
	assert(u64(old_size) <= state.live_bytes)
	state.total_alloc_count += 1
	state.live_bytes = state.live_bytes - u64(old_size) + u64(size)
	if state.live_bytes > state.peak_bytes {
		state.peak_bytes = state.live_bytes
	}
	if mode == .Resize_Non_Zeroed && state.poison_uninit && size > old_size {
		mem.set(rawptr(&data[old_size]), POISON_UNINIT_BYTE, size - old_size)
	}
	return data, nil
}

@(private = "file")
counting_allocator_proc :: proc(
	allocator_data: rawptr,
	mode: mem.Allocator_Mode,
	size: int,
	alignment: int,
	old_memory: rawptr,
	old_size: int,
	location := #caller_location,
) -> ([]byte, mem.Allocator_Error) {
	state := (^Counting_Allocator)(allocator_data)
	assert(state != nil)
	assert(state.backing.procedure != nil)
	switch mode {
	case .Alloc, .Alloc_Non_Zeroed:
		return counting_alloc(state, mode, size, alignment, location)
	case .Free:
		return counting_free(state, old_memory, old_size, alignment, location)
	case .Free_All:
		data, err := state.backing.procedure(
			state.backing.data,
			.Free_All,
			0,
			alignment,
			nil,
			0,
			location,
		)
		if err == nil {
			state.live_bytes = 0
			state.total_free_count += 1
		}
		return data, err
	case .Resize, .Resize_Non_Zeroed:
		return counting_resize(state, mode, size, alignment, old_memory, old_size, location)
	case .Query_Features, .Query_Info:
		return state.backing.procedure(
			state.backing.data,
			mode,
			size,
			alignment,
			old_memory,
			old_size,
			location,
		)
	}
	unreachable()
}

trap_allocator :: proc(state: ^Trap_Allocator = nil) -> mem.Allocator {
	return mem.Allocator{procedure = trap_allocator_proc, data = state}
}

@(private = "file")
trap_allocator_proc :: proc(
	allocator_data: rawptr,
	mode: mem.Allocator_Mode,
	size: int,
	alignment: int,
	old_memory: rawptr,
	old_size: int,
	location := #caller_location,
) -> ([]byte, mem.Allocator_Error) {
	switch mode {
	case .Alloc, .Alloc_Non_Zeroed, .Resize, .Resize_Non_Zeroed, .Free, .Free_All:
		if allocator_data != nil {
			state := (^Trap_Allocator)(allocator_data)
			state.attempt_count += 1
		}
		panic("forbidden allocation through Trap_Allocator", location)
	case .Query_Features:
		if old_memory != nil {
			(^mem.Allocator_Mode_Set)(old_memory)^ = {}
		}
		return nil, nil
	case .Query_Info:
		return nil, .Mode_Not_Implemented
	}
	unreachable()
}

virtual_arena_init :: proc(
	arena: ^Virtual_Arena,
	reserve_bytes: uint = DEFAULT_ARENA_RESERVE_BYTES,
	poison_uninit := false,
) -> mem.Allocator_Error {
	assert(arena != nil)
	if reserve_bytes == 0 {
		return .Invalid_Argument
	}
	eff_reserve_bytes := reserve_bytes
	when ODIN_ARCH == .wasm32 {
		if eff_reserve_bytes > MAX_WASM_ARENA_RESERVE_BYTES {
			eff_reserve_bytes = MAX_WASM_ARENA_RESERVE_BYTES
		}
	}
	page_size_bytes := uint(mem.PAGE_SIZE)
	assert(page_size_bytes > 0 && (page_size_bytes & (page_size_bytes - 1)) == 0)
	aligned_reserve_bytes, ok := checked_align_up_uint(eff_reserve_bytes, page_size_bytes)
	if !ok || aligned_reserve_bytes == 0 {
		return .Invalid_Argument
	}
	reserved, err := virtual.reserve(aligned_reserve_bytes)
	if err != nil {
		return err
	}
	arena^ = Virtual_Arena{
		base_ptr         = raw_data(reserved),
		reserved_bytes   = uint(len(reserved)),
		committed_bytes  = 0,
		used_bytes       = 0,
		high_water_bytes = 0,
		page_size_bytes  = page_size_bytes,
		poison_uninit    = poison_uninit,
	}
	return nil
}

virtual_arena_allocator :: proc(arena: ^Virtual_Arena) -> mem.Allocator {
	assert(arena != nil)
	return mem.Allocator{procedure = virtual_arena_allocator_proc, data = arena}
}

virtual_arena_reset :: proc(arena: ^Virtual_Arena) {
	assert(arena != nil)
	assert(arena.used_bytes <= arena.committed_bytes)
	assert(arena.committed_bytes <= arena.reserved_bytes)
	arena.used_bytes = 0
}

virtual_arena_decommit_unused :: proc(arena: ^Virtual_Arena) {
	assert(arena != nil)
	assert(arena.used_bytes <= arena.committed_bytes)
	assert(arena.committed_bytes <= arena.reserved_bytes)
	if arena.base_ptr == nil || arena.committed_bytes == 0 {
		return
	}
	keep_bytes, ok := checked_align_up_uint(arena.used_bytes, arena.page_size_bytes)
	assert(ok)
	assert(keep_bytes <= arena.committed_bytes)
	if keep_bytes < arena.committed_bytes {
		decommit_len_bytes := arena.committed_bytes - keep_bytes
		virtual.decommit(rawptr(&arena.base_ptr[keep_bytes]), decommit_len_bytes)
		arena.committed_bytes = keep_bytes
	}
}

virtual_arena_destroy :: proc(arena: ^Virtual_Arena) {
	assert(arena != nil)
	assert(arena.used_bytes <= arena.committed_bytes)
	assert(arena.committed_bytes <= arena.reserved_bytes)
	if arena.base_ptr != nil && arena.reserved_bytes > 0 {
		virtual.release(arena.base_ptr, arena.reserved_bytes)
	}
	arena^ = {}
}

virtual_arena_stats :: proc(arena: ^Virtual_Arena) -> Memory_Stats {
	assert(arena != nil)
	assert(arena.used_bytes <= arena.committed_bytes)
	assert(arena.committed_bytes <= arena.reserved_bytes)
	reclaimable_bytes: uint = 0
	if arena.committed_bytes > 0 && arena.page_size_bytes > 0 {
		keep_bytes, ok := checked_align_up_uint(arena.used_bytes, arena.page_size_bytes)
		assert(ok)
		assert(keep_bytes <= arena.committed_bytes)
		reclaimable_bytes = arena.committed_bytes - keep_bytes
	}
	return Memory_Stats{
		live_bytes            = arena.used_bytes,
		reserved_bytes        = arena.reserved_bytes,
		committed_bytes       = arena.committed_bytes,
		unused_retained_bytes = arena.committed_bytes - arena.used_bytes,
		reclaimable_bytes     = reclaimable_bytes,
	}
}

@(private = "file")
virtual_arena_commit_to :: proc(
	arena: ^Virtual_Arena,
	target_end_bytes: uint,
) -> mem.Allocator_Error {
	if target_end_bytes <= arena.committed_bytes {
		return nil
	}
	gran := arena.commit_quantum_bytes if arena.commit_quantum_bytes > arena.page_size_bytes else
		arena.page_size_bytes
	new_committed_bytes, align_ok := checked_align_up_uint(target_end_bytes, gran)
	if !align_ok || new_committed_bytes > arena.reserved_bytes {
		new_committed_bytes, align_ok = checked_align_up_uint(
			target_end_bytes, arena.page_size_bytes,
		)
	}
	if !align_ok || new_committed_bytes > arena.reserved_bytes {
		return .Out_Of_Memory
	}
	commit_len_bytes := new_committed_bytes - arena.committed_bytes
	err := virtual.commit(rawptr(&arena.base_ptr[arena.committed_bytes]), commit_len_bytes)
	if err != nil {
		return err
	}
	arena.committed_bytes = new_committed_bytes
	return nil
}

@(private = "file")
virtual_arena_alloc :: proc(
	arena: ^Virtual_Arena,
	size: int,
	alignment: int,
	zeroed: bool,
) -> ([]byte, mem.Allocator_Error) {
	assert(arena.used_bytes <= arena.committed_bytes)
	assert(arena.committed_bytes <= arena.reserved_bytes)
	if size < 0 || alignment < 0 {
		return nil, .Invalid_Argument
	}
	if size == 0 {
		return nil, nil
	}
	if arena.base_ptr == nil {
		return nil, .Out_Of_Memory
	}
	align := uint(alignment) if alignment > 0 else uint(1)
	if (align & (align - 1)) != 0 {
		return nil, .Invalid_Argument
	}
	base_addr := uint(uintptr(arena.base_ptr))
	curr_addr, curr_ok := checked_add_uint(base_addr, arena.used_bytes)
	if !curr_ok {
		return nil, .Out_Of_Memory
	}
	aligned_addr, align_ok := checked_align_up_uint(curr_addr, align)
	if !align_ok {
		return nil, .Out_Of_Memory
	}
	start_offset_bytes := aligned_addr - base_addr
	end_offset_bytes, end_ok := checked_add_uint(start_offset_bytes, uint(size))
	if !end_ok || end_offset_bytes > arena.reserved_bytes {
		return nil, .Out_Of_Memory
	}
	if err := virtual_arena_commit_to(arena, end_offset_bytes); err != nil {
		return nil, err
	}
	prev_high := arena.high_water_bytes
	arena.used_bytes = end_offset_bytes
	if arena.used_bytes > arena.high_water_bytes {
		arena.high_water_bytes = arena.used_bytes
	}
	result := arena.base_ptr[start_offset_bytes:end_offset_bytes]
	if zeroed {
		if start_offset_bytes < prev_high {
			dirty_end := min(end_offset_bytes, prev_high) - start_offset_bytes
			mem.zero_slice(result[:dirty_end])
		}
	} else if arena.poison_uninit {
		mem.set(raw_data(result), POISON_UNINIT_BYTE, len(result))
	}
	return result, nil
}

@(private = "file")
virtual_arena_resize_in_place :: proc(
	arena: ^Virtual_Arena,
	old_memory: rawptr,
	old_size: int,
	size: int,
	zeroed: bool,
) -> ([]byte, mem.Allocator_Error, bool) {
	base_addr := uintptr(arena.base_ptr)
	old_addr := uintptr(old_memory)
	top_addr := base_addr + uintptr(arena.used_bytes)
	if old_addr < base_addr || old_addr + uintptr(old_size) != top_addr {
		return nil, nil, false
	}
	start_offset_bytes := uint(old_addr - base_addr)
	end_offset_bytes, end_ok := checked_add_uint(start_offset_bytes, uint(size))
	if !end_ok || end_offset_bytes > arena.reserved_bytes {
		return nil, .Out_Of_Memory, true
	}
	if err := virtual_arena_commit_to(arena, end_offset_bytes); err != nil {
		return nil, err, true
	}
	prev_high := arena.high_water_bytes
	arena.used_bytes = end_offset_bytes
	if arena.used_bytes > arena.high_water_bytes {
		arena.high_water_bytes = arena.used_bytes
	}
	result := arena.base_ptr[start_offset_bytes:end_offset_bytes]
	if size > old_size {
		if zeroed {
			tail_start := start_offset_bytes + uint(old_size)
			if tail_start < prev_high {
				dirty_end := min(end_offset_bytes, prev_high) - start_offset_bytes
				mem.zero_slice(result[old_size:dirty_end])
			}
		} else if arena.poison_uninit {
			mem.set(rawptr(&result[old_size]), POISON_UNINIT_BYTE, size - old_size)
		}
	}
	return result, nil, true
}

@(private = "file")
virtual_arena_resize :: proc(
	arena: ^Virtual_Arena,
	size: int,
	alignment: int,
	old_memory: rawptr,
	old_size: int,
	zeroed: bool,
) -> ([]byte, mem.Allocator_Error) {
	if size < 0 || old_size < 0 || alignment < 0 {
		return nil, .Invalid_Argument
	}
	if old_memory == nil {
		return virtual_arena_alloc(arena, size, alignment, zeroed)
	}
	if size == 0 {
		return nil, nil
	}
	align := uint(alignment) if alignment > 0 else uint(1)
	if (align & (align - 1)) != 0 {
		return nil, .Invalid_Argument
	}
	if uintptr(old_memory) % uintptr(align) == 0 {
		res, err, handled := virtual_arena_resize_in_place(
			arena,
			old_memory,
			old_size,
			size,
			zeroed,
		)
		if handled {
			return res, err
		}
		if size <= old_size {
			return (([^]byte)(old_memory))[:size], nil
		}
	}
	prev_high := arena.high_water_bytes
	fresh, err := virtual_arena_alloc(arena, size, alignment, false)
	if err != nil {
		return nil, err
	}
	copy_bytes := min(old_size, size)
	if copy_bytes > 0 {
		mem.copy(raw_data(fresh), old_memory, copy_bytes)
	}
	if size > copy_bytes {
		if zeroed {
			fresh_off := uint(uintptr(raw_data(fresh)) - uintptr(arena.base_ptr))
			tail_off := fresh_off + uint(copy_bytes)
			if arena.poison_uninit {
				mem.zero_slice(fresh[copy_bytes:size])
			} else if tail_off < prev_high {
				dirty_end := min(fresh_off + uint(size), prev_high) - fresh_off
				mem.zero_slice(fresh[copy_bytes:dirty_end])
			}
		} else if arena.poison_uninit {
			mem.set(rawptr(&fresh[copy_bytes]), POISON_UNINIT_BYTE, size - copy_bytes)
		}
	}
	return fresh, nil
}

@(private = "file")
virtual_arena_allocator_proc :: proc(
	allocator_data: rawptr,
	mode: mem.Allocator_Mode,
	size: int,
	alignment: int,
	old_memory: rawptr,
	old_size: int,
	location := #caller_location,
) -> ([]byte, mem.Allocator_Error) {
	arena := (^Virtual_Arena)(allocator_data)
	assert(arena != nil)
	switch mode {
	case .Alloc:
		return virtual_arena_alloc(arena, size, alignment, true)
	case .Alloc_Non_Zeroed:
		return virtual_arena_alloc(arena, size, alignment, false)
	case .Free:
		return nil, nil
	case .Free_All:
		virtual_arena_reset(arena)
		return nil, nil
	case .Resize:
		return virtual_arena_resize(arena, size, alignment, old_memory, old_size, true)
	case .Resize_Non_Zeroed:
		return virtual_arena_resize(arena, size, alignment, old_memory, old_size, false)
	case .Query_Features:
		if old_memory != nil {
			(^mem.Allocator_Mode_Set)(old_memory)^ = {
				.Alloc,
				.Alloc_Non_Zeroed,
				.Free_All,
				.Resize,
				.Resize_Non_Zeroed,
				.Query_Features,
			}
		}
		return nil, nil
	case .Query_Info:
		return nil, .Mode_Not_Implemented
	}
	unreachable()
}

lifetimes_init :: proc(
	lifetimes: ^Lifetime_Allocators,
	persistent_reserve_bytes: uint = DEFAULT_ARENA_RESERVE_BYTES,
	workspace_reserve_bytes: uint = DEFAULT_ARENA_RESERVE_BYTES,
	compilation_reserve_bytes: uint = DEFAULT_ARENA_RESERVE_BYTES,
	scratch_reserve_bytes: uint = DEFAULT_ARENA_RESERVE_BYTES,
) -> mem.Allocator_Error {
	assert(lifetimes != nil)
	lifetimes^ = {}
	err := virtual_arena_init(&lifetimes.persistent_arena, persistent_reserve_bytes)
	if err != nil {
		return err
	}
	err = virtual_arena_init(&lifetimes.workspace_arena, workspace_reserve_bytes)
	if err != nil {
		virtual_arena_destroy(&lifetimes.persistent_arena)
		return err
	}
	err = virtual_arena_init(&lifetimes.compilation_arena, compilation_reserve_bytes)
	if err != nil {
		virtual_arena_destroy(&lifetimes.workspace_arena)
		virtual_arena_destroy(&lifetimes.persistent_arena)
		return err
	}
	err = virtual_arena_init(&lifetimes.pass_scratch_arena, scratch_reserve_bytes)
	if err != nil {
		virtual_arena_destroy(&lifetimes.compilation_arena)
		virtual_arena_destroy(&lifetimes.workspace_arena)
		virtual_arena_destroy(&lifetimes.persistent_arena)
		return err
	}
	if persistent_reserve_bytes >= 1024 * 1024 {
		lifetimes.persistent_arena.commit_quantum_bytes = 256 * 1024
	}
	if workspace_reserve_bytes >= 1024 * 1024 {
		lifetimes.workspace_arena.commit_quantum_bytes = 256 * 1024
	}
	if compilation_reserve_bytes >= 1024 * 1024 {
		lifetimes.compilation_arena.commit_quantum_bytes = 256 * 1024
	}
	if scratch_reserve_bytes >= 1024 * 1024 {
		lifetimes.pass_scratch_arena.commit_quantum_bytes = 256 * 1024
	}
	lifetimes.persistent = virtual_arena_allocator(&lifetimes.persistent_arena)
	lifetimes.workspace = virtual_arena_allocator(&lifetimes.workspace_arena)
	lifetimes.compilation = virtual_arena_allocator(&lifetimes.compilation_arena)
	lifetimes.pass_scratch = virtual_arena_allocator(&lifetimes.pass_scratch_arena)
	return nil
}

lifetimes_reset_compilation :: proc(lifetimes: ^Lifetime_Allocators, decommit := true) {
	assert(lifetimes != nil)
	virtual_arena_reset(&lifetimes.pass_scratch_arena)
	virtual_arena_reset(&lifetimes.compilation_arena)
	if decommit {
		virtual_arena_decommit_unused(&lifetimes.pass_scratch_arena)
		virtual_arena_decommit_unused(&lifetimes.compilation_arena)
	}
}

lifetimes_reset_scratch :: proc(lifetimes: ^Lifetime_Allocators, decommit := false) {
	assert(lifetimes != nil)
	virtual_arena_reset(&lifetimes.pass_scratch_arena)
	if decommit {
		virtual_arena_decommit_unused(&lifetimes.pass_scratch_arena)
	}
}

lifetimes_destroy :: proc(lifetimes: ^Lifetime_Allocators) {
	assert(lifetimes != nil)
	virtual_arena_destroy(&lifetimes.pass_scratch_arena)
	virtual_arena_destroy(&lifetimes.compilation_arena)
	virtual_arena_destroy(&lifetimes.workspace_arena)
	virtual_arena_destroy(&lifetimes.persistent_arena)
	lifetimes^ = {}
}
