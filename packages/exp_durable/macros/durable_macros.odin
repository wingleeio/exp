package durable_macros

import "core:strings"
import m "exp_sdk:exp_macro"

@(export, link_name = "durable_export_class")
entry_durable_export_class :: proc "contextless" (req_ptr, req_len, out_len_ptr: u32) -> u32 {
	return m.wasm_dispatch_entry(req_ptr, req_len, out_len_ptr, handle_durable_export_class)
}

@(private = "file")
extract_quoted :: proc(ctx: ^m.Context, raw: string) -> (string, bool) {
	first := strings.index_byte(raw, '"')
	if first < 0 || first + 1 >= len(raw) {
		return "", false
	}
	rest := raw[first + 1:]
	second := strings.index_byte(rest, '"')
	if second < 0 {
		return "", false
	}
	s, _ := strings.clone(rest[:second], ctx.arena)
	return s, true
}

@(private = "file")
extract_class_name :: proc(ctx: ^m.Context) -> (string, bool) {
	if idx := strings.index(ctx.invoke_args_src, "name:"); idx >= 0 {
		return extract_quoted(ctx, ctx.invoke_args_src[idx + 5:])
	}
	return extract_quoted(ctx, ctx.invoke_args_src)
}

@(private = "file")
is_valid_js_ident :: proc(name: string) -> bool {
	if len(name) == 0 {
		return false
	}
	c0 := name[0]
	if !((c0 >= 'A' && c0 <= 'Z') || (c0 >= 'a' && c0 <= 'z') || c0 == '_' || c0 == '$') {
		return false
	}
	for i := 1; i < len(name); i += 1 {
		c := name[i]
		ok := (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') ||
			(c >= '0' && c <= '9') || c == '_' || c == '$'
		if !ok {
			return false
		}
	}
	return true
}

@(private = "file")
resolve_durable_alias :: proc(ctx: ^m.Context, macro_suffix: string) -> string {
	needle := strings.concatenate({".", macro_suffix}, ctx.arena)
	idx := strings.index(ctx.invoke_args_src, needle)
	if idx > 0 {
		end := idx
		start := end
		for start > 0 {
			c := ctx.invoke_args_src[start - 1]
			if (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' {
				start -= 1
			} else {
				break
			}
		}
		if start < end {
			return ctx.invoke_args_src[start:end]
		}
	}
	mod_path := ctx.macro_module_path if len(ctx.macro_module_path) > 0 else "exp/durable"
	m.add_hygienic_import(ctx, "m_durable", mod_path)
	return "m_durable"
}

@(private = "file")
handle_durable_export_class :: proc(ctx: ^m.Context) {
	if ctx.phase != .Syntax {
		return
	}
	fv, ok := m.ast_fn_decl(ctx, ctx.target_node)
	if !ok {
		m.emit_error(
			ctx,
			"durable/invalid-target",
			ctx.call_span,
			"#durable.export_class must be applied to a top-level export fn returning a Durable Object descriptor record",
		)
		return
	}
	if !fv.is_exported {
		m.emit_error(
			ctx,
			"durable/must-be-exported",
			fv.span,
			"#durable.export_class target function must be marked 'export fn'",
		)
		return
	}
	if len(fv.params) != 0 {
		m.emit_error(
			ctx,
			"durable/nonzero-params",
			fv.span,
			"#durable.export_class descriptor factory must take 0 parameters",
		)
		return
	}
	cls_name, nok := extract_class_name(ctx)
	if !nok || !is_valid_js_ident(cls_name) {
		m.emit_error(
			ctx,
			"durable/invalid-class-name",
			ctx.call_span,
			"#durable.export_class requires a valid JS class identifier name: \"ClassName\"",
		)
		return
	}
	body_src := m.ast_node_source(ctx, fv.body)
	if len(body_src) == 0 {
		m.emit_error(
			ctx,
			"durable/empty-body",
			fv.span,
			"#durable.export_class function must return a descriptor record",
		)
		return
	}

	// Reuse the user's existing import alias for exp/durable (zero span shift, no duplicate imports).
	d_mod := resolve_durable_alias(ctx, "export_class")

	// 1. Replace target fn with Phase A1's general-purpose #extern(js, export_class: ...)
	rep: m.Code_Builder
	m.code_builder_init(&rep, ctx, len(body_src) + 256)
	m.cb_str(&rep, "#extern(js, export_class: ")
	m.cb_quoted(&rep, cls_name)
	m.cb_line(&rep, ", extends_module: \"cloudflare:workers\", extends_name: \"DurableObject\")")
	m.cb_str(&rep, "export fn ")
	m.cb_str(&rep, fv.name)
	m.cb_str(&rep, "()")
	if m.ast_valid(ctx, fv.ret_type) {
		rt := strings.trim_space(m.ast_node_source(ctx, fv.ret_type))
		if len(rt) > 0 {
			m.cb_str(&rep, " -> ")
			m.cb_str(&rep, rt)
		}
	}
	m.cb_byte(&rep, '\n')
	m.cb_line(&rep, body_src)
	m.cb_line(&rep, "end")
	m.set_replacement(ctx, m.cb_string(&rep))

	// 2. Append typed <ClassName>Stub with wire-safe { ok: true, v } / { ok: false, e } envelopes
	stub_name := strings.concatenate({cls_name, "Stub"}, ctx.arena)
	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, 1024)

	m.cb_str(&cb, "export struct ")
	m.cb_line(&cb, stub_name)
	m.cb_str(&cb, "    raw: ")
	m.cb_str(&cb, d_mod)
	m.cb_line(&cb, ".DoStub")
	m.cb_line(&cb, "end\n")

	m.cb_str(&cb, "export fn ")
	m.cb_str(&cb, stub_name)
	m.cb_str(&cb, ".fromNamespace(ns: ")
	m.cb_str(&cb, d_mod)
	m.cb_str(&cb, ".DoNamespace, name: String) -> ")
	m.cb_line(&cb, stub_name)
	m.cb_line(&cb, "    id = ns.idFromName(name)")
	m.cb_str(&cb, "    ")
	m.cb_str(&cb, stub_name)
	m.cb_line(&cb, " { raw: ns.get(id) }")
	m.cb_line(&cb, "end\n")

	m.cb_str(&cb, "export fn ")
	m.cb_str(&cb, stub_name)
	m.cb_str(&cb, ".fromRaw(raw: ")
	m.cb_str(&cb, d_mod)
	m.cb_str(&cb, ".DoStub) -> ")
	m.cb_line(&cb, stub_name)
	m.cb_str(&cb, "    ")
	m.cb_str(&cb, stub_name)
	m.cb_line(&cb, " { raw: raw }")
	m.cb_line(&cb, "end\n")

	m.cb_str(&cb, "export fn ")
	m.cb_str(&cb, stub_name)
	m.cb_str(&cb, ".rpcTransport(self: ")
	m.cb_str(&cb, stub_name)
	m.cb_str(&cb, ") -> ")
	m.cb_str(&cb, d_mod)
	m.cb_line(&cb, ".RpcTransport")
	m.cb_str(&cb, "    ")
	m.cb_str(&cb, d_mod)
	m.cb_line(&cb, ".doStubTransport(self.raw)")
	m.cb_line(&cb, "end\n")

	m.cb_str(&cb, "export fn ")
	m.cb_str(&cb, stub_name)
	m.cb_line(&cb, ".callJson<req, res, err>(")
	m.cb_str(&cb, "    self: ")
	m.cb_str(&cb, stub_name)
	m.cb_line(&cb, ",")
	m.cb_line(&cb, "    method: String,")
	m.cb_line(&cb, "    payload: req,")
	m.cb_str(&cb, "    reqCodec: ")
	m.cb_str(&cb, d_mod)
	m.cb_line(&cb, ".JsonCodec<req>,")
	m.cb_str(&cb, "    resCodec: ")
	m.cb_str(&cb, d_mod)
	m.cb_line(&cb, ".JsonCodec<res>,")
	m.cb_str(&cb, "    errCodec: ")
	m.cb_str(&cb, d_mod)
	m.cb_line(&cb, ".JsonCodec<err>,")
	m.cb_str(&cb, ") -> ")
	m.cb_str(&cb, d_mod)
	m.cb_str(&cb, ".RpcEnvelope<res, err> ! {Async, Fail<")
	m.cb_str(&cb, d_mod)
	m.cb_line(&cb, ".TransportError>}")
	m.cb_str(&cb, "    ")
	m.cb_str(&cb, d_mod)
	m.cb_line(&cb, ".callCfStub(self.raw, method, payload, reqCodec, resCodec, errCodec)")
	m.cb_line(&cb, "end\n")

	m.cb_str(&cb, "export fn ")
	m.cb_str(&cb, stub_name)
	m.cb_line(&cb, ".callJsonWithKey<req, res, err>(")
	m.cb_str(&cb, "    self: ")
	m.cb_str(&cb, stub_name)
	m.cb_line(&cb, ",")
	m.cb_line(&cb, "    method: String,")
	m.cb_line(&cb, "    payload: req,")
	m.cb_str(&cb, "    key: ")
	m.cb_str(&cb, d_mod)
	m.cb_line(&cb, ".IdempotencyKey,")
	m.cb_str(&cb, "    policy: ")
	m.cb_str(&cb, d_mod)
	m.cb_line(&cb, ".RetryPolicy,")
	m.cb_str(&cb, "    reqCodec: ")
	m.cb_str(&cb, d_mod)
	m.cb_line(&cb, ".JsonCodec<req>,")
	m.cb_str(&cb, "    resCodec: ")
	m.cb_str(&cb, d_mod)
	m.cb_line(&cb, ".JsonCodec<res>,")
	m.cb_str(&cb, "    errCodec: ")
	m.cb_str(&cb, d_mod)
	m.cb_line(&cb, ".JsonCodec<err>,")
	m.cb_str(&cb, ") -> ")
	m.cb_str(&cb, d_mod)
	m.cb_str(&cb, ".RpcEnvelope<res, err> ! {Async, Fail<")
	m.cb_str(&cb, d_mod)
	m.cb_line(&cb, ".TransportError>}")
	m.cb_str(&cb, "    ")
	m.cb_str(&cb, d_mod)
	m.cb_line(&cb, ".callCfStubWithKey(self.raw, method, payload, key, policy, reqCodec, resCodec, errCodec)")
	m.cb_line(&cb, "end")

	m.append_decl(ctx, m.cb_string(&cb))
}
