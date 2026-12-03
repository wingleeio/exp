package base

Work_Counters :: struct {
	tokens_lexed:                u64,
	ast_nodes_allocated:         u64,
	type_vars_created:           u64,
	unification_steps:           u64,
	scc_passes:                  u64,
	core_ir_nodes:               u64,
	modules_checked:             u64,
	modules_reparsed:            u64,
	modules_reemitted:           u64,
	compiler_heap_allocs:        u64,
	emitted_js_bytes:            u64,
	emitted_runtime_helpers:     u64,
	specialized_handler_calls:   u64,
	unspecialized_handler_calls: u64,
	macro_invocations:           u64,
	macro_cache_hits:            u64,
	macro_wasm_fuel_used:        u64,
	macro_ast_nodes_emitted:     u64,
	macro_rechecks:              u64,
	macro_wasm_bytes_loaded:     u64,
}

work_counters_reset :: proc(counters: ^Work_Counters) {
	assert(counters != nil)
	counters^ = {}
}

work_counters_is_zero :: proc(counters: ^Work_Counters) -> bool {
	assert(counters != nil)
	return counters^ == Work_Counters{}
}

work_counters_add :: proc(dst: ^Work_Counters, src: Work_Counters) {
	assert(dst != nil)
	dst.tokens_lexed += src.tokens_lexed
	dst.ast_nodes_allocated += src.ast_nodes_allocated
	dst.type_vars_created += src.type_vars_created
	dst.unification_steps += src.unification_steps
	dst.scc_passes += src.scc_passes
	dst.core_ir_nodes += src.core_ir_nodes
	dst.modules_checked += src.modules_checked
	dst.modules_reparsed += src.modules_reparsed
	dst.modules_reemitted += src.modules_reemitted
	dst.compiler_heap_allocs += src.compiler_heap_allocs
	dst.emitted_js_bytes += src.emitted_js_bytes
	dst.emitted_runtime_helpers += src.emitted_runtime_helpers
	dst.specialized_handler_calls += src.specialized_handler_calls
	dst.unspecialized_handler_calls += src.unspecialized_handler_calls
	dst.macro_invocations += src.macro_invocations
	dst.macro_cache_hits += src.macro_cache_hits
	dst.macro_wasm_fuel_used += src.macro_wasm_fuel_used
	dst.macro_ast_nodes_emitted += src.macro_ast_nodes_emitted
	dst.macro_rechecks += src.macro_rechecks
	dst.macro_wasm_bytes_loaded += src.macro_wasm_bytes_loaded
}
