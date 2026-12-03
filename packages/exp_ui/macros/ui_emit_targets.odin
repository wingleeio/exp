package ui_macros

import "core:strings"
import m "exp_sdk:exp_macro"

// =========================================================================
// 1. SSR Emitter (--cfg ui=ssr): 0 DOM, 0 signals, 0 closures, linear buffer
// =========================================================================

emit_ssr_component :: proc(ctx: ^m.Context, ir: ^Ui_Comp_IR) {
	m.add_hygienic_import(ctx, "m_ssr", "exp/ui/ssr")
	if ir.uses_style_fmt {
		m.add_hygienic_import(ctx, "m_ui", "exp/ui")
	}
	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, 512)
	emit_fn_header(&cb, ctx, ir.fv)

	for st in ir.setup_stmts {
		m.cb_str(&cb, "    ")
		m.cb_str(&cb, st)
		m.cb_byte(&cb, '\n')
	}
	for ls in ir.local_sigs {
		m.cb_str(&cb, "    ")
		m.cb_str(&cb, ls.name)
		m.cb_str(&cb, " = Ref.new(")
		m.cb_str(&cb, ls.init_src)
		m.cb_str(&cb, ")\n")
	}
	for sh in ir.service_hoists {
		m.cb_str(&cb, "    ")
		m.cb_str(&cb, sh.var_name)
		m.cb_str(&cb, " = ")
		m.cb_str(&cb, sh.call_src)
		m.cb_byte(&cb, '\n')
	}

	raw_acc: m.Code_Builder
	m.code_builder_init(&raw_acc, ctx, 256)
	for root in ir.roots {
		emit_ssr_node(ctx, ir, &cb, &raw_acc, root, "    ")
	}
	flush_ssr_raw(&cb, &raw_acc, "    ")
	m.cb_str(&cb, "end")
	m.set_replacement(ctx, m.cb_string(&cb), .Mixed_Site)
}

flush_ssr_raw :: proc(cb: ^m.Code_Builder, raw_acc: ^m.Code_Builder, ind: string) {
	s := m.cb_string(raw_acc)
	if len(s) == 0 {
		return
	}
	m.cb_str(cb, ind)
	m.cb_str(cb, "m_ssr.writeRaw(")
	m.cb_quoted(cb, s)
	m.cb_str(cb, ")\n")
	clear(&raw_acc.buf)
}

emit_ssr_prop :: proc(
	ctx: ^m.Context,
	ir: ^Ui_Comp_IR,
	cb: ^m.Code_Builder,
	raw_acc: ^m.Code_Builder,
	name: string,
	p: Ui_Prop,
	ind: string,
) {
	if !p.present {
		return
	}
	if p.is_static {
		if len(p.static_val) == 0 {
			return
		}
		m.cb_byte(raw_acc, ' ')
		m.cb_str(raw_acc, name)
		m.cb_str(raw_acc, "=\"")
		html_escape_into(raw_acc, p.static_val)
		m.cb_byte(raw_acc, '"')
		return
	}
	flush_ssr_raw(cb, raw_acc, ind)
	av := m.ident_hygienic(ctx, "av")
	m.cb_str(cb, ind)
	m.cb_str(cb, av)
	m.cb_str(cb, " = ")
	m.cb_str(cb, apply_service_hoists(ir, p.raw_src, ctx.arena))
	m.cb_byte(cb, '\n')
	m.cb_str(cb, ind)
	m.cb_str(cb, "if ")
	m.cb_str(cb, av)
	m.cb_str(cb, ".len() > 0 then\n")
	m.cb_str(cb, ind)
	m.cb_str(cb, "    m_ssr.writeRaw(\" ")
	m.cb_str(cb, name)
	m.cb_str(cb, "=\\\"\")\n")
	m.cb_str(cb, ind)
	m.cb_str(cb, "    m_ssr.writeEscaped(")
	m.cb_str(cb, av)
	m.cb_str(cb, ")\n")
	m.cb_str(cb, ind)
	m.cb_str(cb, "    m_ssr.writeRaw(\"\\\"\")\n")
	m.cb_str(cb, ind)
	m.cb_str(cb, "end\n")
}

emit_ssr_node :: proc(
	ctx: ^m.Context,
	ir: ^Ui_Comp_IR,
	cb: ^m.Code_Builder,
	raw_acc: ^m.Code_Builder,
	nd: ^Ui_Node,
	ind: string,
) {
	if nd.kind == .Text {
		if nd.text_is_stat {
			html_escape_into(raw_acc, nd.text_static)
		} else {
			flush_ssr_raw(cb, raw_acc, ind)
			m.cb_str(cb, ind)
			m.cb_str(cb, "m_ssr.writeEscaped(")
			m.cb_str(cb, apply_service_hoists(ir, nd.text_src, ctx.arena))
			m.cb_str(cb, ")\n")
		}
		return
	}
	if nd.kind == .Comp_Call || nd.kind == .Raw_Stmt {
		flush_ssr_raw(cb, raw_acc, ind)
		m.cb_str(cb, ind)
		m.cb_str(cb, nd.raw_src)
		m.cb_byte(cb, '\n')
		return
	}
	if nd.kind == .If_Branch {
		flush_ssr_raw(cb, raw_acc, ind)
		m.cb_str(cb, ind)
		m.cb_str(cb, "if ")
		m.cb_str(cb, apply_service_hoists(ir, nd.cond_src, ctx.arena))
		m.cb_str(cb, " then\n")
		sub := strings.concatenate({ind, "    "}, ctx.arena)
		for tn in nd.then_nodes {
			emit_ssr_node(ctx, ir, cb, raw_acc, tn, sub)
		}
		flush_ssr_raw(cb, raw_acc, sub)
		if len(nd.else_nodes) > 0 {
			m.cb_str(cb, ind)
			m.cb_str(cb, "else\n")
			for en in nd.else_nodes {
				emit_ssr_node(ctx, ir, cb, raw_acc, en, sub)
			}
			flush_ssr_raw(cb, raw_acc, sub)
		}
		m.cb_str(cb, ind)
		m.cb_str(cb, "end\n")
		return
	}
	if nd.kind == .Match_Branch {
		flush_ssr_raw(cb, raw_acc, ind)
		m.cb_str(cb, ind)
		m.cb_str(cb, "match ")
		m.cb_str(cb, apply_service_hoists(ir, nd.match_scrut, ctx.arena))
		m.cb_str(cb, " with\n")
		sub := strings.concatenate({ind, "    "}, ctx.arena)
		sub2 := strings.concatenate({sub, "    "}, ctx.arena)
		for arm in nd.match_arms {
			m.cb_str(cb, sub)
			m.cb_str(cb, arm.pat_src)
			if len(arm.guard_src) > 0 {
				m.cb_str(cb, " if ")
				m.cb_str(cb, apply_service_hoists(ir, arm.guard_src, ctx.arena))
			}
			m.cb_str(cb, " then\n")
			if len(arm.nodes) == 0 {
				m.cb_str(cb, sub2)
				m.cb_str(cb, "()\n")
			} else {
				for an in arm.nodes {
					emit_ssr_node(ctx, ir, cb, raw_acc, an, sub2)
				}
				flush_ssr_raw(cb, raw_acc, sub2)
			}
		}
		m.cb_str(cb, ind)
		m.cb_str(cb, "end\n")
		return
	}
	if nd.kind == .For_Loop {
		flush_ssr_raw(cb, raw_acc, ind)
		m.cb_str(cb, ind)
		m.cb_str(cb, "for ")
		m.cb_str(cb, nd.item_name)
		m.cb_str(cb, " in ")
		m.cb_str(cb, apply_service_hoists(ir, nd.iter_src, ctx.arena))
		m.cb_str(cb, " do\n")
		sub := strings.concatenate({ind, "    "}, ctx.arena)
		if nd.selector.present {
			m.cb_str(cb, sub)
			m.cb_str(cb, nd.selector.local_name)
			m.cb_str(cb, " = ")
			m.cb_str(cb, nd.selector.read_src)
			m.cb_str(cb, " == ")
			m.cb_str(cb, nd.selector.key_src)
			m.cb_byte(cb, '\n')
		}
		for ls in nd.loop_stmts {
			m.cb_str(cb, sub)
			m.cb_str(cb, ls)
			m.cb_byte(cb, '\n')
		}
		if nd.row_node != nil {
			emit_ssr_node(ctx, ir, cb, raw_acc, nd.row_node, sub)
		}
		flush_ssr_raw(cb, raw_acc, sub)
		m.cb_str(cb, ind)
		m.cb_str(cb, "end\n")
		return
	}
	m.cb_byte(raw_acc, '<')
	m.cb_str(raw_acc, nd.html_tag)
	emit_ssr_prop(ctx, ir, cb, raw_acc, "id", nd.id_prop, ind)
	emit_ssr_prop(ctx, ir, cb, raw_acc, "class", nd.class_prop, ind)
	emit_ssr_prop(ctx, ir, cb, raw_acc, "role", nd.role_prop, ind)
	emit_ssr_prop(ctx, ir, cb, raw_acc, "aria-label", nd.aria_prop, ind)
	emit_ssr_prop(ctx, ir, cb, raw_acc, "data-testid", nd.testid_prop, ind)
	emit_ssr_prop(ctx, ir, cb, raw_acc, "data-id", nd.dataid_prop, ind)
	emit_ssr_prop(ctx, ir, cb, raw_acc, "href", nd.href_prop, ind)
	emit_ssr_prop(ctx, ir, cb, raw_acc, "src", nd.src_prop, ind)
	emit_ssr_prop(ctx, ir, cb, raw_acc, "alt", nd.alt_prop, ind)
	emit_ssr_prop(ctx, ir, cb, raw_acc, "type", nd.type_prop, ind)
	emit_ssr_prop(ctx, ir, cb, raw_acc, "placeholder", nd.ph_prop, ind)
	if len(nd.styles) > 0 {
		m.cb_str(raw_acc, " style=\"")
		for se in nd.styles {
			if !se.prop.present {
				continue
			}
			if se.is_css_vars {
				if se.prop.is_static {
					if len(se.prop.static_val) == 0 {
						continue
					}
					html_escape_into(raw_acc, se.prop.static_val)
					if se.prop.static_val[len(se.prop.static_val) - 1] != ';' {
						m.cb_byte(raw_acc, ';')
					}
				} else {
					flush_ssr_raw(cb, raw_acc, ind)
					expr := apply_service_hoists(ir, se.prop.raw_src, ctx.arena)
					m.cb_str(cb, ind)
					m.cb_str(cb, "m_ssr.writeEscaped(")
					m.cb_str(cb, expr)
					m.cb_str(cb, ")\n")
				}
				continue
			}
			if se.prop.is_static {
				if len(se.prop.static_val) == 0 {
					continue
				}
				html_escape_into(raw_acc, se.css_name)
				m.cb_byte(raw_acc, ':')
				html_escape_into(raw_acc, se.prop.static_val)
				m.cb_byte(raw_acc, ';')
			} else {
				html_escape_into(raw_acc, se.css_name)
				m.cb_byte(raw_acc, ':')
				flush_ssr_raw(cb, raw_acc, ind)
				expr := apply_service_hoists(ir, se.prop.raw_src, ctx.arena)
				val_s := expr if se.is_string else strings.concatenate({"\"{", expr, "}\""}, ctx.arena)
				m.cb_str(cb, ind)
				m.cb_str(cb, "m_ssr.writeEscaped(")
				m.cb_str(cb, val_s)
				m.cb_str(cb, ")\n")
				m.cb_byte(raw_acc, ';')
			}
		}
		m.cb_byte(raw_acc, '"')
	} else if nd.style_prop.present {
		flush_ssr_raw(cb, raw_acc, ind)
		stv := m.ident_hygienic(ctx, "st")
		m.cb_str(cb, ind)
		m.cb_str(cb, stv)
		m.cb_str(cb, " = m_ui.formatInlineStyle(")
		m.cb_str(cb, apply_service_hoists(ir, nd.style_prop.raw_src, ctx.arena))
		m.cb_str(cb, ")\n")
		m.cb_str(cb, ind)
		m.cb_str(cb, "if ")
		m.cb_str(cb, stv)
		m.cb_str(cb, ".len() > 0 then\n")
		m.cb_str(cb, ind)
		m.cb_str(cb, "    m_ssr.writeRaw(\" style=\\\"\")\n")
		m.cb_str(cb, ind)
		m.cb_str(cb, "    m_ssr.writeEscaped(")
		m.cb_str(cb, stv)
		m.cb_str(cb, ")\n")
		m.cb_str(cb, ind)
		m.cb_str(cb, "    m_ssr.writeRaw(\"\\\"\")\n")
		m.cb_str(cb, ind)
		m.cb_str(cb, "end\n")
	}
	if nd.disabled_prop.present {
		if nd.disabled_prop.is_static {
			if nd.disabled_prop.static_val == "true" {
				m.cb_str(raw_acc, " disabled")
			}
		} else {
			flush_ssr_raw(cb, raw_acc, ind)
			m.cb_str(cb, ind)
			m.cb_str(cb, "if ")
			m.cb_str(cb, apply_service_hoists(ir, nd.disabled_prop.raw_src, ctx.arena))
			m.cb_str(cb, " then m_ssr.writeRaw(\" disabled\") end\n")
		}
	}
	m.cb_byte(raw_acc, '>')
	if nd.is_void {
		return
	}
	for ch in nd.children {
		emit_ssr_node(ctx, ir, cb, raw_acc, ch, ind)
	}
	m.cb_str(raw_acc, "</")
	m.cb_str(raw_acc, nd.html_tag)
	m.cb_byte(raw_acc, '>')
}

// =========================================================================
// 2. Aether Native C99 Emitter (--cfg ui=aether): 0 HTML, 0 CSS, 0 DOM, 0 JS
// =========================================================================

resolve_aether_style :: proc(ctx: ^m.Context, cls: string) -> string {
	dir := 0
	gap := 0
	pad := 0
	align_center := false
	font_size := 14
	bold := false
	variant := 0
	rest := cls
	for len(rest) > 0 {
		sp := strings.index_byte(rest, ' ')
		tok := rest
		if sp >= 0 {
			tok = rest[:sp]
			rest = rest[sp + 1:]
		} else {
			rest = ""
		}
		if tok == "flex-col" {
			dir = 1
		} else if tok == "flex-row" {
			dir = 0
		} else if tok == "gap-1" {
			gap = 4
		} else if tok == "gap-2" {
			gap = 8
		} else if tok == "gap-3" {
			gap = 12
		} else if tok == "gap-4" {
			gap = 16
		} else if tok == "gap-6" {
			gap = 24
		} else if tok == "p-1" {
			pad = 4
		} else if tok == "p-2" {
			pad = 8
		} else if tok == "p-3" {
			pad = 12
		} else if tok == "p-4" {
			pad = 16
		} else if tok == "p-6" {
			pad = 24
		} else if tok == "items-center" {
			align_center = true
		} else if tok == "text-xs" {
			font_size = 12
		} else if tok == "text-sm" {
			font_size = 14
		} else if tok == "text-base" {
			font_size = 16
		} else if tok == "text-lg" {
			font_size = 18
		} else if tok == "text-xl" {
			font_size = 20
		} else if tok == "font-medium" || tok == "font-semibold" || tok == "font-bold" {
			bold = true
		} else if tok == "btn-primary" || tok == "bg-primary" {
			variant = 1
		} else if tok == "btn-secondary" || tok == "bg-secondary" {
			variant = 2
		} else if tok == "btn-danger" || tok == "bg-destructive" {
			variant = 3
		}
	}
	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, 128)
	m.cb_str(&cb, "m_ae.AetherLayoutStyle { dir: ")
	m.cb_i64(&cb, i64(dir))
	m.cb_str(&cb, ", gap: ")
	m.cb_i64(&cb, i64(gap))
	m.cb_str(&cb, ", pad: ")
	m.cb_i64(&cb, i64(pad))
	m.cb_str(&cb, ", alignCenter: ")
	m.cb_str(&cb, "true" if align_center else "false")
	m.cb_str(&cb, ", fontSize: ")
	m.cb_i64(&cb, i64(font_size))
	m.cb_str(&cb, ", bold: ")
	m.cb_str(&cb, "true" if bold else "false")
	m.cb_str(&cb, ", variant: ")
	m.cb_i64(&cb, i64(variant))
	m.cb_str(&cb, " }")
	return m.cb_string(&cb)
}

emit_aether_component :: proc(ctx: ^m.Context, ir: ^Ui_Comp_IR) {
	m.add_hygienic_import(ctx, "m_ae", "exp/ui/aether")
	if ir.uses_reactive {
		m.add_hygienic_import(ctx, "m_ui", "exp/ui")
	}
	wctx := Web_Emit_Ctx{
		ctx          = ctx,
		ir           = ir,
		sync_actions = make([dynamic]Sync_Action, ctx.arena),
		deferred_ev  = make([dynamic]string, ctx.arena),
	}
	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, 512)
	emit_fn_header(&cb, ctx, ir.fv)
	for st in ir.setup_stmts {
		m.cb_str(&cb, "    ")
		m.cb_str(&cb, st)
		m.cb_byte(&cb, '\n')
	}
	for ls in ir.local_sigs {
		m.cb_str(&cb, "    ")
		m.cb_str(&cb, ls.name)
		if ls.erased {
			m.cb_str(&cb, " = Ref.new(")
		} else {
			m.cb_str(&cb, " = m_ui.signal(")
		}
		m.cb_str(&cb, ls.init_src)
		m.cb_str(&cb, ")\n")
	}
	for sh in ir.service_hoists {
		m.cb_str(&cb, "    ")
		m.cb_str(&cb, sh.var_name)
		m.cb_str(&cb, " = ")
		m.cb_str(&cb, sh.call_src)
		m.cb_byte(&cb, '\n')
	}
	pvar := m.ident_hygienic(ctx, "ap")
	m.cb_str(&cb, "    ")
	m.cb_str(&cb, pvar)
	m.cb_str(&cb, " = m_ae.currentParent()\n")
	for root in ir.roots {
		emit_aether_node(&wctx, &cb, root, pvar, "    ")
	}
	for ev in wctx.deferred_ev {
		m.cb_str(&cb, ev)
	}
	m.cb_str(&cb, "end")
	m.set_replacement(ctx, m.cb_string(&cb), .Mixed_Site)
}

join_aether_text_children :: proc(wctx: ^Web_Emit_Ctx, children: []^Ui_Node) -> (string, u64, bool) {
	ctx := wctx.ctx
	if len(children) == 0 {
		return "\"\"", 0, true
	}
	if len(children) == 1 {
		if children[0].kind == .Text {
			return apply_service_hoists(wctx.ir, children[0].text_src, ctx.arena), children[0].erased_mask, true
		}
		return "", 0, false
	}
	for ch in children {
		if ch.kind != .Text {
			return "", 0, false
		}
	}
	tcb: m.Code_Builder
	m.code_builder_init(&tcb, ctx, 64)
	emask: u64 = 0
	for ch, i in children {
		if i > 0 {
			m.cb_str(&tcb, " ++ ")
		}
		m.cb_byte(&tcb, '(')
		m.cb_str(&tcb, apply_service_hoists(wctx.ir, ch.text_src, ctx.arena))
		m.cb_byte(&tcb, ')')
		emask |= ch.erased_mask
	}
	return m.cb_string(&tcb), emask, true
}

emit_aether_node_extras :: proc(
	wctx: ^Web_Emit_Ctx,
	cb: ^m.Code_Builder,
	nd: ^Ui_Node,
	nvar: string,
	ind: string,
) {
	ctx := wctx.ctx
	if nd.style_prop.present {
		sexpr := apply_service_hoists(wctx.ir, nd.style_prop.raw_src, ctx.arena)
		if nd.style_prop.is_reactive {
			m.cb_str(cb, ind)
			m.cb_str(cb, "_ = m_ui.createRenderEffect(do m_ae.setInlineStyle(")
			m.cb_str(cb, nvar)
			m.cb_str(cb, ", ")
			m.cb_str(cb, sexpr)
			m.cb_str(cb, ") end)\n")
		} else {
			m.cb_str(cb, ind)
			m.cb_str(cb, "m_ae.setInlineStyle(")
			m.cb_str(cb, nvar)
			m.cb_str(cb, ", ")
			m.cb_str(cb, sexpr)
			m.cb_str(cb, ")\n")
			if nd.style_prop.erased_mask != 0 {
				sc := strings.concatenate({"m_ae.setInlineStyle(", nvar, ", ", sexpr, ")"}, ctx.arena)
				append(&wctx.sync_actions, Sync_Action{sig_mask = nd.style_prop.erased_mask, code = sc})
			}
		}
	}
	if nd.disabled_prop.present {
		if nd.disabled_prop.is_static {
			if nd.disabled_prop.static_val == "true" {
				m.cb_str(cb, ind)
				m.cb_str(cb, "m_ae.setStateMask(")
				m.cb_str(cb, nvar)
				m.cb_str(cb, ", 64)\n")
			}
		} else {
			dexpr := apply_service_hoists(wctx.ir, nd.disabled_prop.raw_src, ctx.arena)
			mexpr := strings.concatenate({"if ", dexpr, " then 64 else 0 end"}, ctx.arena)
			if nd.disabled_prop.is_reactive {
				m.cb_str(cb, ind)
				m.cb_str(cb, "_ = m_ui.createRenderEffect(do m_ae.setStateMask(")
				m.cb_str(cb, nvar)
				m.cb_str(cb, ", ")
				m.cb_str(cb, mexpr)
				m.cb_str(cb, ") end)\n")
			} else {
				m.cb_str(cb, ind)
				m.cb_str(cb, "m_ae.setStateMask(")
				m.cb_str(cb, nvar)
				m.cb_str(cb, ", ")
				m.cb_str(cb, mexpr)
				m.cb_str(cb, ")\n")
				if nd.disabled_prop.erased_mask != 0 {
					sc := strings.concatenate({"m_ae.setStateMask(", nvar, ", ", mexpr, ")"}, ctx.arena)
					append(&wctx.sync_actions, Sync_Action{sig_mask = nd.disabled_prop.erased_mask, code = sc})
				}
			}
		}
	}
}

emit_aether_node :: proc(
	wctx: ^Web_Emit_Ctx,
	cb: ^m.Code_Builder,
	nd: ^Ui_Node,
	parent_var: string,
	ind: string,
) {
	ctx := wctx.ctx
	if nd.kind == .Comp_Call {
		m.cb_str(cb, ind)
		m.cb_str(cb, "m_ae.withParent(")
		m.cb_str(cb, parent_var)
		m.cb_str(cb, ", do ")
		m.cb_str(cb, nd.raw_src)
		m.cb_str(cb, " end)\n")
		return
	}
	if nd.kind == .Text {
		txt_expr := apply_service_hoists(wctx.ir, nd.text_src, ctx.arena)
		m.cb_str(cb, ind)
		if nd.erased_mask != 0 {
			nvar := m.ident_hygienic(ctx, "an")
			m.cb_str(cb, nvar)
			m.cb_str(cb, " = m_ae.allocText(")
			m.cb_str(cb, parent_var)
			m.cb_str(cb, ", m_ae.defaultStyle(), ")
			m.cb_str(cb, txt_expr)
			m.cb_str(cb, ")\n")
			sc := strings.concatenate({"m_ae.setText(", nvar, ", ", txt_expr, ")"}, ctx.arena)
			append(&wctx.sync_actions, Sync_Action{sig_mask = nd.erased_mask, code = sc})
		} else {
			m.cb_str(cb, "_ = m_ae.allocText(")
			m.cb_str(cb, parent_var)
			m.cb_str(cb, ", m_ae.defaultStyle(), ")
			m.cb_str(cb, txt_expr)
			m.cb_str(cb, ")\n")
		}
		return
	}
	if nd.kind == .If_Branch {
		cond := apply_service_hoists(wctx.ir, nd.cond_src, ctx.arena)
		m.cb_str(cb, ind)
		m.cb_str(cb, "if ")
		m.cb_str(cb, cond)
		m.cb_str(cb, " then\n")
		sub := strings.concatenate({ind, "    "}, ctx.arena)
		for tn in nd.then_nodes {
			emit_aether_node(wctx, cb, tn, parent_var, sub)
		}
		if len(nd.else_nodes) > 0 {
			m.cb_str(cb, ind)
			m.cb_str(cb, "else\n")
			for en in nd.else_nodes {
				emit_aether_node(wctx, cb, en, parent_var, sub)
			}
		}
		m.cb_str(cb, ind)
		m.cb_str(cb, "end\n")
		return
	}
	if nd.kind == .Match_Branch {
		scrut := apply_service_hoists(wctx.ir, nd.match_scrut, ctx.arena)
		m.cb_str(cb, ind)
		m.cb_str(cb, "match ")
		m.cb_str(cb, scrut)
		m.cb_str(cb, " with\n")
		sub := strings.concatenate({ind, "    "}, ctx.arena)
		sub2 := strings.concatenate({sub, "    "}, ctx.arena)
		for arm in nd.match_arms {
			m.cb_str(cb, sub)
			m.cb_str(cb, arm.pat_src)
			if len(arm.guard_src) > 0 {
				m.cb_str(cb, " if ")
				m.cb_str(cb, apply_service_hoists(wctx.ir, arm.guard_src, ctx.arena))
			}
			m.cb_str(cb, " then\n")
			if len(arm.nodes) == 0 {
				m.cb_str(cb, sub2)
				m.cb_str(cb, "()\n")
			} else {
				for an in arm.nodes {
					emit_aether_node(wctx, cb, an, parent_var, sub2)
				}
			}
		}
		m.cb_str(cb, ind)
		m.cb_str(cb, "end\n")
		return
	}
	if nd.kind == .For_Loop {
		iter_s := apply_service_hoists(wctx.ir, nd.iter_src, ctx.arena)
		m.cb_str(cb, ind)
		m.cb_str(cb, "for ")
		m.cb_str(cb, nd.item_name)
		m.cb_str(cb, " in ")
		m.cb_str(cb, iter_s)
		m.cb_str(cb, " do\n")
		sub := strings.concatenate({ind, "    "}, ctx.arena)
		for ls in nd.loop_stmts {
			m.cb_str(cb, sub)
			m.cb_str(cb, ls)
			m.cb_byte(cb, '\n')
		}
		if nd.row_node != nil {
			emit_aether_node(wctx, cb, nd.row_node, parent_var, sub)
		}
		m.cb_str(cb, ind)
		m.cb_str(cb, "end\n")
		return
	}
	if nd.kind != .Element {
		return
	}
	if nd.class_prop.present && !nd.class_prop.is_static && !nd.class_prop.is_reactive {
		m.cb_str(cb, ind)
		m.cb_str(cb, "_ = ")
		m.cb_str(cb, apply_service_hoists(wctx.ir, nd.class_prop.raw_src, ctx.arena))
		m.cb_byte(cb, '\n')
	}
	needs_extras := nd.style_prop.present ||
		(nd.disabled_prop.present && (!nd.disabled_prop.is_static || nd.disabled_prop.static_val == "true"))
	style_s := resolve_aether_style(ctx, nd.class_prop.static_val if nd.class_prop.is_static else "")
	if nd.tag == "text" || nd.tag == "span" || nd.tag == "h1" || nd.tag == "h2" ||
		nd.tag == "h3" || nd.tag == "h4" || nd.tag == "h5" || nd.tag == "h6" || nd.tag == "p" {
		txt_expr, emask, all_text := join_aether_text_children(wctx, nd.children[:])
		if all_text {
			m.cb_str(cb, ind)
			if emask != 0 || needs_extras {
				nvar := m.ident_hygienic(ctx, "an")
				m.cb_str(cb, nvar)
				m.cb_str(cb, " = m_ae.allocText(")
				m.cb_str(cb, parent_var)
				m.cb_str(cb, ", ")
				m.cb_str(cb, style_s)
				m.cb_str(cb, ", ")
				m.cb_str(cb, txt_expr)
				m.cb_str(cb, ")\n")
				if emask != 0 {
					sc := strings.concatenate({"m_ae.setText(", nvar, ", ", txt_expr, ")"}, ctx.arena)
					append(&wctx.sync_actions, Sync_Action{sig_mask = emask, code = sc})
				}
				if needs_extras {
					emit_aether_node_extras(wctx, cb, nd, nvar, ind)
				}
			} else {
				m.cb_str(cb, "_ = m_ae.allocText(")
				m.cb_str(cb, parent_var)
				m.cb_str(cb, ", ")
				m.cb_str(cb, style_s)
				m.cb_str(cb, ", ")
				m.cb_str(cb, txt_expr)
				m.cb_str(cb, ")\n")
			}
			return
		}
	}
	if nd.tag == "button" || nd.tag == "a" {
		lbl := "\"\""
		tcount := 0
		has_non_text := false
		lcb: m.Code_Builder
		m.code_builder_init(&lcb, ctx, 64)
		for ch in nd.children {
			if ch.kind == .Text {
				if tcount == 0 {
					lbl = apply_service_hoists(wctx.ir, ch.text_src, ctx.arena)
					m.cb_byte(&lcb, '(')
					m.cb_str(&lcb, lbl)
					m.cb_byte(&lcb, ')')
				} else {
					m.cb_str(&lcb, " ++ (")
					m.cb_str(&lcb, apply_service_hoists(wctx.ir, ch.text_src, ctx.arena))
					m.cb_byte(&lcb, ')')
				}
				tcount += 1
			} else {
				has_non_text = true
			}
		}
		if tcount > 1 {
			lbl = m.cb_string(&lcb)
		}
		m.cb_str(cb, ind)
		if nd.onclick_prop.present || needs_extras || has_non_text {
			nvar := m.ident_hygienic(ctx, "an")
			m.cb_str(cb, nvar)
			m.cb_str(cb, " = m_ae.allocButton(")
			m.cb_str(cb, parent_var)
			m.cb_str(cb, ", ")
			m.cb_str(cb, style_s)
			m.cb_str(cb, ", ")
			m.cb_str(cb, lbl)
			m.cb_str(cb, ")\n")
			if needs_extras {
				emit_aether_node_extras(wctx, cb, nd, nvar, ind)
			}
			if has_non_text {
				for ch in nd.children {
					if ch.kind != .Text {
						emit_aether_node(wctx, cb, ch, nvar, ind)
					}
				}
			}
			if nd.onclick_prop.present {
				ev_cb: m.Code_Builder
				m.code_builder_init(&ev_cb, ctx, 128)
				m.cb_str(&ev_cb, ind)
				m.cb_str(&ev_cb, "m_ae.onPress(")
				m.cb_str(&ev_cb, nvar)
				m.cb_str(&ev_cb, ", do\n")
				emit_rewritten_callback_body(wctx, &ev_cb, nd.onclick_prop.ref, strings.concatenate({ind, "    "}, ctx.arena))
				m.cb_str(&ev_cb, ind)
				m.cb_str(&ev_cb, "end)\n")
				append(&wctx.deferred_ev, m.cb_string(&ev_cb))
			}
		} else {
			m.cb_str(cb, "_ = m_ae.allocButton(")
			m.cb_str(cb, parent_var)
			m.cb_str(cb, ", ")
			m.cb_str(cb, style_s)
			m.cb_str(cb, ", ")
			m.cb_str(cb, lbl)
			m.cb_str(cb, ")\n")
		}
		return
	}
	m.cb_str(cb, ind)
	if len(nd.children) > 0 || needs_extras {
		nvar := m.ident_hygienic(ctx, "an")
		m.cb_str(cb, nvar)
		m.cb_str(cb, " = m_ae.allocContainer(")
		m.cb_str(cb, parent_var)
		m.cb_str(cb, ", ")
		m.cb_str(cb, style_s)
		m.cb_str(cb, ")\n")
		if needs_extras {
			emit_aether_node_extras(wctx, cb, nd, nvar, ind)
		}
		for ch in nd.children {
			emit_aether_node(wctx, cb, ch, nvar, ind)
		}
	} else {
		m.cb_str(cb, "_ = m_ae.allocContainer(")
		m.cb_str(cb, parent_var)
		m.cb_str(cb, ", ")
		m.cb_str(cb, style_s)
		m.cb_str(cb, ")\n")
	}
}

// =========================================================================
// 3. Headless AI TestHost Emitter (--cfg ui=headless): runs on T0 and Node!
// =========================================================================

emit_headless_component :: proc(ctx: ^m.Context, ir: ^Ui_Comp_IR) {
	m.add_hygienic_import(ctx, "m_dbg", "exp/ui/debug")
	m.add_hygienic_import(ctx, "m_ui", "exp/ui")
	wctx := Web_Emit_Ctx{
		ctx          = ctx,
		ir           = ir,
		ui_debug     = true,
		sync_actions = make([dynamic]Sync_Action, ctx.arena),
		deferred_ev  = make([dynamic]string, ctx.arena),
	}
	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, 1024)
	emit_fn_header(&cb, ctx, ir.fv)

	for st in ir.setup_stmts {
		m.cb_str(&cb, "    ")
		m.cb_str(&cb, st)
		m.cb_byte(&cb, '\n')
	}
	for ls in ir.local_sigs {
		m.cb_str(&cb, "    ")
		m.cb_str(&cb, ls.name)
		if ls.erased {
			m.cb_str(&cb, " = Ref.new(")
		} else {
			m.cb_str(&cb, " = m_ui.signal(")
		}
		m.cb_str(&cb, ls.init_src)
		m.cb_str(&cb, ")\n")
		sig_path := strings.concatenate({ir.fv.name, "/", ls.name}, ctx.arena)
		m.cb_str(&cb, "    m_dbg.registerSignal(")
		m.cb_quoted(&cb, sig_path)
		m.cb_str(&cb, ", ")
		m.cb_quoted(&cb, ls.src_loc)
		m.cb_str(&cb, ", do show(")
		m.cb_str(&cb, ls.name)
		m.cb_str(&cb, ".get()) end, None)\n")
	}
	for sh in ir.service_hoists {
		m.cb_str(&cb, "    ")
		m.cb_str(&cb, sh.var_name)
		m.cb_str(&cb, " = ")
		m.cb_str(&cb, sh.call_src)
		m.cb_byte(&cb, '\n')
	}

	hp_root := m.ident_hygienic(ctx, "hp")
	m.cb_str(&cb, "    ")
	m.cb_str(&cb, hp_root)
	m.cb_str(&cb, " = m_dbg.currentParent()\n")
	for root in ir.roots {
		emit_headless_node(&wctx, &cb, root, hp_root, "    ")
	}
	for ev in wctx.deferred_ev {
		m.cb_str(&cb, ev)
	}
	m.cb_str(&cb, "end")
	m.set_replacement(ctx, m.cb_string(&cb), .Mixed_Site)
}

emit_headless_node :: proc(
	wctx: ^Web_Emit_Ctx,
	cb: ^m.Code_Builder,
	nd: ^Ui_Node,
	parent_id: string,
	ind: string,
) {
	ctx := wctx.ctx
	if nd.kind == .Comp_Call {
		m.cb_str(cb, ind)
		m.cb_str(cb, "m_dbg.withParent(")
		m.cb_str(cb, parent_id)
		m.cb_str(cb, ", do ")
		m.cb_str(cb, nd.raw_src)
		m.cb_str(cb, " end)\n")
		return
	}
	if nd.kind == .Raw_Stmt {
		m.cb_str(cb, ind)
		m.cb_str(cb, nd.raw_src)
		m.cb_byte(cb, '\n')
		return
	}
	if nd.kind == .Text {
		texpr := apply_service_hoists(wctx.ir, nd.text_src, ctx.arena)
		if nd.text_is_stat {
			m.cb_str(cb, ind)
			m.cb_str(cb, "_ = m_dbg.allocNodeIn(")
			m.cb_str(cb, parent_id)
			m.cb_str(cb, ", \"text\", ")
			m.cb_quoted(cb, nd.debug_path)
			m.cb_str(cb, ", ")
			m.cb_quoted(cb, nd.src_loc)
			m.cb_str(cb, ", \"\", \"\", \"\", \"\", \"\", \"\", ")
			m.cb_quoted(cb, nd.text_static)
			m.cb_str(cb, ")\n")
		} else {
			tnv := m.ident_hygienic(ctx, "ht")
			m.cb_str(cb, ind)
			m.cb_str(cb, tnv)
			m.cb_str(cb, " = m_dbg.allocNodeIn(")
			m.cb_str(cb, parent_id)
			m.cb_str(cb, ", \"text\", ")
			m.cb_quoted(cb, nd.debug_path)
			m.cb_str(cb, ", ")
			m.cb_quoted(cb, nd.src_loc)
			m.cb_str(cb, ", \"\", \"\", \"\", \"\", \"\", \"\", \"\")\n")
			if nd.text_reactive {
				m.cb_str(cb, ind)
				m.cb_str(cb, "_ = m_ui.createRenderEffect(do m_dbg.setNodeText(")
				m.cb_str(cb, tnv)
				m.cb_str(cb, ", ")
				m.cb_str(cb, texpr)
				m.cb_str(cb, ") end)\n")
			} else {
				m.cb_str(cb, ind)
				m.cb_str(cb, "m_dbg.setNodeText(")
				m.cb_str(cb, tnv)
				m.cb_str(cb, ", ")
				m.cb_str(cb, texpr)
				m.cb_str(cb, ")\n")
				if nd.erased_mask != 0 {
					sc := strings.concatenate({"m_dbg.setNodeText(", tnv, ", ", texpr, ")"}, ctx.arena)
					append(&wctx.sync_actions, Sync_Action{sig_mask = nd.erased_mask, code = sc})
				}
			}
		}
		return
	}
	if nd.kind == .Match_Branch {
		scrut := apply_service_hoists(wctx.ir, nd.match_scrut, ctx.arena)
		if nd.match_rx {
			slot := m.ident_hygienic(ctx, "hm")
			m.cb_str(cb, ind)
			m.cb_str(cb, slot)
			m.cb_str(cb, " = m_dbg.allocNodeIn(")
			m.cb_str(cb, parent_id)
			m.cb_str(cb, ", \"fragment\", ")
			m.cb_quoted(cb, nd.debug_path)
			m.cb_str(cb, ", ")
			m.cb_quoted(cb, nd.src_loc)
			m.cb_str(cb, ", \"\", \"\", \"\", \"\", \"\", \"\", \"\")\n")
			m.cb_str(cb, ind)
			m.cb_str(cb, "_ = m_ui.createRenderEffect(do\n")
			sub2 := strings.concatenate({ind, "    "}, ctx.arena)
			m.cb_str(cb, sub2)
			m.cb_str(cb, "m_dbg.clearChildren(")
			m.cb_str(cb, slot)
			m.cb_str(cb, ")\n")
			m.cb_str(cb, sub2)
			m.cb_str(cb, "match ")
			m.cb_str(cb, scrut)
			m.cb_str(cb, " with\n")
			sub3 := strings.concatenate({sub2, "    "}, ctx.arena)
			sub4 := strings.concatenate({sub3, "    "}, ctx.arena)
			for arm in nd.match_arms {
				m.cb_str(cb, sub3)
				m.cb_str(cb, arm.pat_src)
				if len(arm.guard_src) > 0 {
					m.cb_str(cb, " if ")
					m.cb_str(cb, apply_service_hoists(wctx.ir, arm.guard_src, ctx.arena))
				}
				m.cb_str(cb, " then\n")
				if len(arm.nodes) == 0 {
					m.cb_str(cb, sub4)
					m.cb_str(cb, "()\n")
				} else {
					for an in arm.nodes {
						emit_headless_node(wctx, cb, an, slot, sub4)
					}
				}
			}
			m.cb_str(cb, sub2)
			m.cb_str(cb, "end\n")
			m.cb_str(cb, ind)
			m.cb_str(cb, "end)\n")
			return
		}
		m.cb_str(cb, ind)
		m.cb_str(cb, "match ")
		m.cb_str(cb, scrut)
		m.cb_str(cb, " with\n")
		sub := strings.concatenate({ind, "    "}, ctx.arena)
		sub2 := strings.concatenate({sub, "    "}, ctx.arena)
		for arm in nd.match_arms {
			m.cb_str(cb, sub)
			m.cb_str(cb, arm.pat_src)
			if len(arm.guard_src) > 0 {
				m.cb_str(cb, " if ")
				m.cb_str(cb, apply_service_hoists(wctx.ir, arm.guard_src, ctx.arena))
			}
			m.cb_str(cb, " then\n")
			if len(arm.nodes) == 0 {
				m.cb_str(cb, sub2)
				m.cb_str(cb, "()\n")
			} else {
				for an in arm.nodes {
					emit_headless_node(wctx, cb, an, parent_id, sub2)
				}
			}
		}
		m.cb_str(cb, ind)
		m.cb_str(cb, "end\n")
		return
	}
	if nd.kind == .If_Branch {
		cond := apply_service_hoists(wctx.ir, nd.cond_src, ctx.arena)
		if nd.cond_reactive {
			slot := m.ident_hygienic(ctx, "hi")
			m.cb_str(cb, ind)
			m.cb_str(cb, slot)
			m.cb_str(cb, " = m_dbg.allocNodeIn(")
			m.cb_str(cb, parent_id)
			m.cb_str(cb, ", \"fragment\", ")
			m.cb_quoted(cb, nd.debug_path)
			m.cb_str(cb, ", ")
			m.cb_quoted(cb, nd.src_loc)
			m.cb_str(cb, ", \"\", \"\", \"\", \"\", \"\", \"\", \"\")\n")
			m.cb_str(cb, ind)
			m.cb_str(cb, "_ = m_ui.createRenderEffect(do\n")
			m.cb_str(cb, ind)
			m.cb_str(cb, "    m_dbg.clearChildren(")
			m.cb_str(cb, slot)
			m.cb_str(cb, ")\n")
			sub2 := strings.concatenate({ind, "    "}, ctx.arena)
			m.cb_str(cb, sub2)
			m.cb_str(cb, "if ")
			m.cb_str(cb, cond)
			m.cb_str(cb, " then\n")
			sub3 := strings.concatenate({sub2, "    "}, ctx.arena)
			for tn in nd.then_nodes {
				emit_headless_node(wctx, cb, tn, slot, sub3)
			}
			if len(nd.else_nodes) > 0 {
				m.cb_str(cb, sub2)
				m.cb_str(cb, "else\n")
				for en in nd.else_nodes {
					emit_headless_node(wctx, cb, en, slot, sub3)
				}
			}
			m.cb_str(cb, sub2)
			m.cb_str(cb, "end\n")
			m.cb_str(cb, ind)
			m.cb_str(cb, "end)\n")
			return
		}
		m.cb_str(cb, ind)
		m.cb_str(cb, "if ")
		m.cb_str(cb, cond)
		m.cb_str(cb, " then\n")
		sub := strings.concatenate({ind, "    "}, ctx.arena)
		for tn in nd.then_nodes {
			emit_headless_node(wctx, cb, tn, parent_id, sub)
		}
		if len(nd.else_nodes) > 0 {
			m.cb_str(cb, ind)
			m.cb_str(cb, "else\n")
			for en in nd.else_nodes {
				emit_headless_node(wctx, cb, en, parent_id, sub)
			}
		}
		m.cb_str(cb, ind)
		m.cb_str(cb, "end\n")
		return
	}
	if nd.kind == .For_Loop {
		iter_s := apply_service_hoists(wctx.ir, nd.iter_src, ctx.arena)
		emit_loop_body := proc(
			wctx: ^Web_Emit_Ctx,
			cb: ^m.Code_Builder,
			nd: ^Ui_Node,
			iter_s: string,
			pid: string,
			ind: string,
		) {
			m.cb_str(cb, ind)
			m.cb_str(cb, "for ")
			m.cb_str(cb, nd.item_name)
			m.cb_str(cb, " in ")
			m.cb_str(cb, iter_s)
			m.cb_str(cb, " do\n")
			sub := strings.concatenate({ind, "    "}, wctx.ctx.arena)
			if nd.selector.present {
				m.cb_str(cb, sub)
				m.cb_str(cb, nd.selector.local_name)
				m.cb_str(cb, " = ")
				m.cb_str(cb, nd.selector.read_src)
				m.cb_str(cb, " == ")
				m.cb_str(cb, nd.selector.key_src)
				m.cb_byte(cb, '\n')
			}
			for ls in nd.loop_stmts {
				m.cb_str(cb, sub)
				m.cb_str(cb, ls)
				m.cb_byte(cb, '\n')
			}
			if nd.row_node != nil {
				emit_headless_node(wctx, cb, nd.row_node, pid, sub)
			}
			m.cb_str(cb, ind)
			m.cb_str(cb, "end\n")
		}
		if nd.iter_reactive {
			m.cb_str(cb, ind)
			m.cb_str(cb, "_ = m_ui.createRenderEffect(do\n")
			m.cb_str(cb, ind)
			m.cb_str(cb, "    m_dbg.clearChildren(")
			m.cb_str(cb, parent_id)
			m.cb_str(cb, ")\n")
			emit_loop_body(wctx, cb, nd, iter_s, parent_id, strings.concatenate({ind, "    "}, ctx.arena))
			m.cb_str(cb, ind)
			m.cb_str(cb, "end)\n")
		} else {
			emit_loop_body(wctx, cb, nd, iter_s, parent_id, ind)
		}
		return
	}
	if nd.kind != .Element {
		return
	}
	init_txt := ""
	has_single_txt := len(nd.children) == 1 && nd.children[0].kind == .Text
	if has_single_txt && nd.children[0].text_is_stat {
		init_txt = nd.children[0].text_static
	}
	needs_id := nd.onclick_prop.present || nd.oninput_prop.present || nd.disabled_prop.present ||
		(nd.class_prop.present && !nd.class_prop.is_static) ||
		(has_single_txt && !nd.children[0].text_is_stat) ||
		(len(nd.children) > 0 && !has_single_txt)
	nid_v := m.ident_hygienic(ctx, "hn") if needs_id else "_"
	emit_headless_str_arg :: proc(cb: ^m.Code_Builder, ir: ^Ui_Comp_IR, p: Ui_Prop, alloc := context.allocator) {
		if !p.present {
			m.cb_str(cb, "\"\"")
		} else if p.is_static {
			m.cb_quoted(cb, p.static_val)
		} else if !p.is_reactive {
			m.cb_str(cb, apply_service_hoists(ir, p.raw_src, alloc))
		} else {
			m.cb_str(cb, "\"\"")
		}
	}
	m.cb_str(cb, ind)
	m.cb_str(cb, nid_v)
	m.cb_str(cb, " = m_dbg.allocNodeIn(")
	m.cb_str(cb, parent_id)
	m.cb_str(cb, ", ")
	m.cb_quoted(cb, nd.tag)
	m.cb_str(cb, ", ")
	m.cb_quoted(cb, nd.debug_path)
	m.cb_str(cb, ", ")
	m.cb_quoted(cb, nd.src_loc)
	m.cb_str(cb, ", ")
	emit_headless_str_arg(cb, wctx.ir, nd.role_prop, ctx.arena)
	m.cb_str(cb, ", ")
	emit_headless_str_arg(cb, wctx.ir, nd.testid_prop, ctx.arena)
	m.cb_str(cb, ", ")
	emit_headless_str_arg(cb, wctx.ir, nd.id_prop, ctx.arena)
	m.cb_str(cb, ", ")
	m.cb_quoted(cb, nd.class_prop.static_val if nd.class_prop.is_static else "")
	m.cb_str(cb, ", ")
	emit_headless_str_arg(cb, wctx.ir, nd.aria_prop, ctx.arena)
	m.cb_str(cb, ", ")
	emit_headless_str_arg(cb, wctx.ir, nd.key_prop, ctx.arena)
	m.cb_str(cb, ", ")
	m.cb_quoted(cb, init_txt)
	m.cb_str(cb, ")\n")

	if nd.class_prop.present && !nd.class_prop.is_static {
		cexpr := apply_service_hoists(wctx.ir, nd.class_prop.raw_src, ctx.arena)
		if nd.class_prop.is_reactive {
			m.cb_str(cb, ind)
			m.cb_str(cb, "_ = m_ui.createRenderEffect(do m_dbg.setNodeClass(")
			m.cb_str(cb, nid_v)
			m.cb_str(cb, ", ")
			m.cb_str(cb, cexpr)
			m.cb_str(cb, ") end)\n")
		} else {
			m.cb_str(cb, ind)
			m.cb_str(cb, "m_dbg.setNodeClass(")
			m.cb_str(cb, nid_v)
			m.cb_str(cb, ", ")
			m.cb_str(cb, cexpr)
			m.cb_str(cb, ")\n")
			if nd.class_prop.erased_mask != 0 {
				sc := strings.concatenate({"m_dbg.setNodeClass(", nid_v, ", ", cexpr, ")"}, ctx.arena)
				append(&wctx.sync_actions, Sync_Action{sig_mask = nd.class_prop.erased_mask, code = sc})
			}
		}
	}
	if nd.disabled_prop.present {
		if nd.disabled_prop.is_static {
			if nd.disabled_prop.static_val == "true" {
				m.cb_str(cb, ind)
				m.cb_str(cb, "m_dbg.setNodeDisabled(")
				m.cb_str(cb, nid_v)
				m.cb_str(cb, ", true)\n")
			}
		} else {
			dexpr := apply_service_hoists(wctx.ir, nd.disabled_prop.raw_src, ctx.arena)
			if nd.disabled_prop.is_reactive {
				m.cb_str(cb, ind)
				m.cb_str(cb, "_ = m_ui.createRenderEffect(do m_dbg.setNodeDisabled(")
				m.cb_str(cb, nid_v)
				m.cb_str(cb, ", ")
				m.cb_str(cb, dexpr)
				m.cb_str(cb, ") end)\n")
			} else {
				m.cb_str(cb, ind)
				m.cb_str(cb, "m_dbg.setNodeDisabled(")
				m.cb_str(cb, nid_v)
				m.cb_str(cb, ", ")
				m.cb_str(cb, dexpr)
				m.cb_str(cb, ")\n")
				if nd.disabled_prop.erased_mask != 0 {
					sc := strings.concatenate({"m_dbg.setNodeDisabled(", nid_v, ", ", dexpr, ")"}, ctx.arena)
					append(&wctx.sync_actions, Sync_Action{sig_mask = nd.disabled_prop.erased_mask, code = sc})
				}
			}
		}
	}
	for se in nd.styles {
		if !se.prop.present {
			continue
		}
		val_s := ""
		if se.prop.is_static {
			val_s = ui_quote_str(ctx, se.prop.static_val)
		} else {
			expr := apply_service_hoists(wctx.ir, se.prop.raw_src, ctx.arena)
			val_s = expr if se.is_string else strings.concatenate({"\"{", expr, "}\""}, ctx.arena)
		}
		if se.prop.is_reactive {
			m.cb_str(cb, ind)
			m.cb_str(cb, "_ = m_ui.createRenderEffect(do m_dbg.recordEvent(\"dom:style\", ")
			m.cb_quoted(cb, nd.debug_path)
			m.cb_str(cb, ", ")
			m.cb_quoted(cb, nd.src_loc)
			m.cb_str(cb, ", ")
			m.cb_quoted(cb, se.css_name)
			m.cb_str(cb, ", \"\", ")
			m.cb_str(cb, val_s)
			m.cb_str(cb, ") end)\n")
		} else {
			m.cb_str(cb, ind)
			m.cb_str(cb, "m_dbg.recordEvent(\"dom:style\", ")
			m.cb_quoted(cb, nd.debug_path)
			m.cb_str(cb, ", ")
			m.cb_quoted(cb, nd.src_loc)
			m.cb_str(cb, ", ")
			m.cb_quoted(cb, se.css_name)
			m.cb_str(cb, ", \"\", ")
			m.cb_str(cb, val_s)
			m.cb_str(cb, ")\n")
			if se.prop.erased_mask != 0 {
				sc_cb: m.Code_Builder
				m.code_builder_init(&sc_cb, ctx, 96)
				m.cb_str(&sc_cb, "m_dbg.recordEvent(\"dom:style\", ")
				m.cb_quoted(&sc_cb, nd.debug_path)
				m.cb_str(&sc_cb, ", ")
				m.cb_quoted(&sc_cb, nd.src_loc)
				m.cb_str(&sc_cb, ", ")
				m.cb_quoted(&sc_cb, se.css_name)
				m.cb_str(&sc_cb, ", \"\", ")
				m.cb_str(&sc_cb, val_s)
				m.cb_byte(&sc_cb, ')')
				append(&wctx.sync_actions, Sync_Action{sig_mask = se.prop.erased_mask, code = m.cb_string(&sc_cb)})
			}
		}
	}
	if nd.style_prop.present && len(nd.styles) == 0 {
		expr := apply_service_hoists(wctx.ir, nd.style_prop.raw_src, ctx.arena)
		if nd.style_prop.is_reactive {
			m.cb_str(cb, ind)
			m.cb_str(cb, "_ = m_ui.createRenderEffect(do m_dbg.recordEvent(\"dom:style\", ")
			m.cb_quoted(cb, nd.debug_path)
			m.cb_str(cb, ", ")
			m.cb_quoted(cb, nd.src_loc)
			m.cb_str(cb, ", \"style\", \"\", m_ui.formatInlineStyle(")
			m.cb_str(cb, expr)
			m.cb_str(cb, ")) end)\n")
		} else {
			m.cb_str(cb, ind)
			m.cb_str(cb, "m_dbg.recordEvent(\"dom:style\", ")
			m.cb_quoted(cb, nd.debug_path)
			m.cb_str(cb, ", ")
			m.cb_quoted(cb, nd.src_loc)
			m.cb_str(cb, ", \"style\", \"\", m_ui.formatInlineStyle(")
			m.cb_str(cb, expr)
			m.cb_str(cb, "))\n")
		}
	}
	if has_single_txt && !nd.children[0].text_is_stat {
		c0 := nd.children[0]
		texpr := apply_service_hoists(wctx.ir, c0.text_src, ctx.arena)
		if c0.text_reactive {
			m.cb_str(cb, ind)
			m.cb_str(cb, "_ = m_ui.createRenderEffect(do m_dbg.setNodeText(")
			m.cb_str(cb, nid_v)
			m.cb_str(cb, ", ")
			m.cb_str(cb, texpr)
			m.cb_str(cb, ") end)\n")
		} else {
			m.cb_str(cb, ind)
			m.cb_str(cb, "m_dbg.setNodeText(")
			m.cb_str(cb, nid_v)
			m.cb_str(cb, ", ")
			m.cb_str(cb, texpr)
			m.cb_str(cb, ")\n")
			if c0.erased_mask != 0 {
				sc := strings.concatenate({"m_dbg.setNodeText(", nid_v, ", ", texpr, ")"}, ctx.arena)
				append(&wctx.sync_actions, Sync_Action{sig_mask = c0.erased_mask, code = sc})
			}
		}
	} else if len(nd.children) > 0 && !has_single_txt {
		for ch in nd.children {
			emit_headless_node(wctx, cb, ch, nid_v, ind)
		}
	}
	if nd.onclick_prop.present {
		ev_cb: m.Code_Builder
		m.code_builder_init(&ev_cb, ctx, 128)
		m.cb_str(&ev_cb, ind)
		m.cb_str(&ev_cb, "m_dbg.setNodeClick(")
		m.cb_str(&ev_cb, nid_v)
		m.cb_str(&ev_cb, ", do\n")
		emit_rewritten_callback_body(wctx, &ev_cb, nd.onclick_prop.ref, strings.concatenate({ind, "    "}, ctx.arena))
		m.cb_str(&ev_cb, ind)
		m.cb_str(&ev_cb, "end)\n")
		append(&wctx.deferred_ev, m.cb_string(&ev_cb))
	}
	if nd.oninput_prop.present {
		m.cb_str(cb, ind)
		m.cb_str(cb, "m_dbg.setNodeInput(")
		m.cb_str(cb, nid_v)
		m.cb_str(cb, ", ")
		m.cb_str(cb, nd.oninput_prop.raw_src)
		m.cb_str(cb, ")\n")
	}
}
