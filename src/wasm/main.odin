#+build wasm32
package exp_wasm

import "base:runtime"
import "core:mem"
import "exp:base"
import "exp:inspect"

WASM_COMP_ARENA_BYTES    :: uint(2 * 1024 * 1024)
WASM_SCRATCH_ARENA_BYTES :: uint(2 * 1024 * 1024)
WASM_OUT_ARENA_BYTES     :: uint(2 * 1024 * 1024)

@(private = "file")
Wasm_State :: struct {
	initialized:   bool,
	comp_arena:    base.Virtual_Arena,
	scratch_arena: base.Virtual_Arena,
	out_arena:     base.Virtual_Arena,
	result_ptr:    rawptr,
	result_len:    u32,
}

@(private = "file")
g_state: Wasm_State

@(private = "file")
ensure_wasm_state :: proc() -> bool {
	if g_state.initialized {
		return true
	}
	if base.virtual_arena_init(&g_state.comp_arena, WASM_COMP_ARENA_BYTES) != nil {
		return false
	}
	if base.virtual_arena_init(&g_state.scratch_arena, WASM_SCRATCH_ARENA_BYTES) != nil {
		base.virtual_arena_destroy(&g_state.comp_arena)
		return false
	}
	if base.virtual_arena_init(&g_state.out_arena, WASM_OUT_ARENA_BYTES) != nil {
		base.virtual_arena_destroy(&g_state.scratch_arena)
		base.virtual_arena_destroy(&g_state.comp_arena)
		return false
	}
	g_state.initialized = true
	return true
}

@(private = "file")
begin_wasm_call :: proc() -> (
	comp: mem.Allocator,
	scratch: mem.Allocator,
	out_buf: base.Byte_Builder,
) {
	base.virtual_arena_reset(&g_state.comp_arena)
	base.virtual_arena_reset(&g_state.scratch_arena)
	base.virtual_arena_reset(&g_state.out_arena)
	g_state.result_ptr = nil
	g_state.result_len = 0
	comp = base.virtual_arena_allocator(&g_state.comp_arena)
	scratch = base.virtual_arena_allocator(&g_state.scratch_arena)
	base.builder_init(&out_buf, base.virtual_arena_allocator(&g_state.out_arena))
	return comp, scratch, out_buf
}

@(private = "file")
finish_wasm_call :: proc(out_buf: ^base.Byte_Builder, ok: bool) -> u32 {
	base.virtual_arena_reset(&g_state.comp_arena)
	base.virtual_arena_reset(&g_state.scratch_arena)
	if !ok {
		base.virtual_arena_reset(&g_state.out_arena)
		return 0
	}
	bytes := base.get_bytes(out_buf)
	if len(bytes) == 0 {
		return 0
	}
	g_state.result_ptr = raw_data(bytes)
	g_state.result_len = u32(len(bytes))
	return g_state.result_len
}

@(private = "file")
source_from_raw :: proc(src_ptr: rawptr, src_len: u32) -> string {
	if src_ptr == nil || src_len == 0 {
		return ""
	}
	return string((([^]byte)(src_ptr))[:src_len])
}

@(export)
exp_alloc :: proc "c" (size: u32) -> rawptr {
	if size > base.MAX_SOURCE_BYTES {
		return nil
	}
	context = runtime.default_context()
	alloc_size := int(size) if size > 0 else 1
	bytes, err := mem.alloc_bytes(alloc_size, 8, runtime.default_wasm_allocator())
	if err != nil {
		return nil
	}
	return raw_data(bytes)
}

@(export)
exp_free :: proc "c" (ptr: rawptr, size: u32) {
	if ptr == nil {
		return
	}
	_ = size
	context = runtime.default_context()
	_ = mem.free(ptr, runtime.default_wasm_allocator())
}

@(export)
exp_result_ptr :: proc "c" () -> rawptr {
	return g_state.result_ptr
}

@(export)
exp_inspect :: proc "c" (src_ptr: rawptr, src_len: u32, flags: u32) -> u32 {
	context = runtime.default_context()
	if !ensure_wasm_state() {
		return 0
	}
	comp, scratch, out_buf := begin_wasm_call()
	source := source_from_raw(src_ptr, src_len)
	opts := inspect.Inspect_Options{
		virtual_clock = (flags & 1) != 0,
		run_t0        = (flags & 2) != 0,
		emit_c        = (flags & 4) != 0,
		emit_core_ir  = (flags & 8) != 0,
	}
	ok := inspect.inspect_source_json(source, opts, &out_buf, comp, scratch)
	return finish_wasm_call(&out_buf, ok)
}

@(export)
exp_format :: proc "c" (src_ptr: rawptr, src_len: u32) -> u32 {
	context = runtime.default_context()
	if !ensure_wasm_state() {
		return 0
	}
	comp, scratch, out_buf := begin_wasm_call()
	source := source_from_raw(src_ptr, src_len)
	ok := inspect.format_source_json(source, &out_buf, comp, scratch)
	return finish_wasm_call(&out_buf, ok)
}

@(export)
exp_fix :: proc "c" (src_ptr: rawptr, src_len: u32) -> u32 {
	context = runtime.default_context()
	if !ensure_wasm_state() {
		return 0
	}
	comp, scratch, out_buf := begin_wasm_call()
	source := source_from_raw(src_ptr, src_len)
	ok := inspect.fix_source_json(source, &out_buf, comp, scratch)
	return finish_wasm_call(&out_buf, ok)
}
