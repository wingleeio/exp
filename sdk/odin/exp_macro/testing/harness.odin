#+build !wasm32
package exp_macro_testing

import "core:mem"
import em ".."

Harness :: struct {
	ctx:  em.Context,
	mock: em.Mock_Host_Callbacks,
}

harness_init :: proc(
	h: ^Harness,
	phase: em.Phase,
	entry_name: string,
	target_source: string,
	nodes: []em.Ast_Node,
	children: []u32,
	alloc: mem.Allocator,
) {
	h^ = Harness{}
	h.ctx = em.Context{
		arena            = alloc,
		phase            = phase,
		entry_name       = entry_name,
		target_source    = target_source,
		target_node      = em.Node_Ref(0) if len(nodes) > 0 else em.INVALID_NODE_REF,
		invoke_node      = em.INVALID_NODE_REF,
		nodes            = nodes,
		children         = children,
		def_site_idents  = make([dynamic]string, alloc),
		call_site_idents = make([dynamic]string, alloc),
		hygienic_imports = make([dynamic]string, alloc),
		appended_decls   = make([dynamic]em.Emitted_Decl, alloc),
		diagnostics      = make([dynamic]em.Diagnostic, alloc),
		mock_host        = &h.mock,
	}
}

harness_set_cfg :: proc(h: ^Harness, cfg: []em.Config_KV, backend: em.Target_Backend = .Js) {
	h.ctx.target.backend = backend
	h.ctx.target.cfg = cfg
}

harness_run :: proc(h: ^Harness, fn: em.Macro_Handler_Fn) -> []u8 {
	fn(&h.ctx)
	return em.encode_response(&h.ctx)
}
