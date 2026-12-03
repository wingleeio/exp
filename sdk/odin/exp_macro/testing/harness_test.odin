#+build !wasm32
package exp_macro_testing

import "base:runtime"
import "core:strings"
import "core:testing"
import em ".."

@(private = "file")
sample_derive :: proc(ctx: ^em.Context) {
	sv, ok := em.ast_struct_decl(ctx, ctx.target_node)
	if !ok {
		em.emit_error(ctx, "SAMPLE_001", ctx.call_span, "expected struct declaration")
		return
	}
	cb: em.Code_Builder
	em.code_builder_init(&cb, ctx)
	em.cb_str(&cb, "pub fn ")
	em.cb_str(&cb, sv.name)
	em.cb_str(&cb, ".count(self: ")
	em.cb_str(&cb, sv.name)
	em.cb_line(&cb, ") -> Int do")
	tmp := em.ident_hygienic(ctx, "n")
	em.cb_str(&cb, "  ")
	em.cb_str(&cb, tmp)
	em.cb_str(&cb, " = ")
	em.cb_u32(&cb, u32(len(sv.fields)))
	em.cb_line(&cb, "")
	em.cb_str(&cb, "  ")
	em.cb_line(&cb, tmp)
	em.cb_line(&cb, "end")
	em.append_decl(ctx, em.cb_string(&cb))
}

@(test)
test_sdk_native_harness_derive_and_cfg :: proc(t: ^testing.T) {
	alloc := runtime.default_allocator()
	nodes := [?]em.Ast_Node{
		{node_id = 10, kind = .Type_Decl, text = "Point", child_start = 0, child_len = 1},
		{node_id = 11, kind = .Type_Struct, child_start = 1, child_len = 2},
		{node_id = 12, kind = .Field_Decl, text = "x", child_start = 3, child_len = 1},
		{node_id = 13, kind = .Field_Decl, text = "y", child_start = 4, child_len = 1},
		{node_id = 14, kind = .Ty_Named, text = "Int"},
		{node_id = 15, kind = .Ty_Named, text = "Int"},
	}
	children := [?]u32{1, 2, 3, 4, 5}
	h: Harness
	harness_init(&h, .Syntax, "sample", "struct Point\n  x: Int\n  y: Int\nend", nodes[:], children[:], alloc)
	cfgs := [1]em.Config_KV{{key = "ui", val = "web"}}
	harness_set_cfg(&h, cfgs[:], .Js)
	testing.expect_value(t, em.target_cfg(&h.ctx, "ui"), "web")

	resp := harness_run(&h, sample_derive)
	testing.expect(t, len(resp) > 0)
	testing.expect_value(t, len(h.ctx.diagnostics), 0)
	testing.expect_value(t, len(h.ctx.appended_decls), 1)
	testing.expect(t, strings.contains(h.ctx.appended_decls[0].source, "Point.count"))
	testing.expect(t, strings.contains(h.ctx.appended_decls[0].source, "m_n_1 = 2"))

	delete(h.ctx.def_site_idents)
	delete(h.ctx.call_site_idents)
	delete(h.ctx.hygienic_imports)
	delete(h.ctx.appended_decls)
	delete(h.ctx.diagnostics)
}
