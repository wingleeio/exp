package ui_macros

import "core:strings"
import m "exp_sdk:exp_macro"

Sync_Action :: struct {
	sig_mask: u64,
	code:     string,
}

Web_Emit_Ctx :: struct {
	ctx:          ^m.Context,
	ir:           ^Ui_Comp_IR,
	ui_debug:     bool,
	sync_actions: [dynamic]Sync_Action,
	deferred_ev:  [dynamic]string,
}

emit_web_component :: proc(ctx: ^m.Context, ir: ^Ui_Comp_IR, ui_debug: bool) {
	m.add_hygienic_import(ctx, "m_web", "exp/ui/web_dom")
	if ir.uses_reconcile {
		m.add_hygienic_import(ctx, "m_rec", "exp/ui/reconcile")
	}
	if ir.uses_ui_effect || ir.uses_style_fmt {
		m.add_hygienic_import(ctx, "m_ui", "exp/ui")
	}
	if ui_debug {
		m.add_hygienic_import(ctx, "m_dbg", "exp/ui/debug")
		m.add_hygienic_import(ctx, "m_dbgw", "exp/ui/debug_web")
	}

	wctx := Web_Emit_Ctx{
		ctx          = ctx,
		ir           = ir,
		ui_debug     = ui_debug,
		sync_actions = make([dynamic]Sync_Action, ctx.arena),
		deferred_ev  = make([dynamic]string, ctx.arena),
	}

	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, 1024)
	emit_fn_header(&cb, ctx, ir.fv)

	if ui_debug {
		m.cb_str(&cb, "    m_dbgw.ensureBrowserBridge()\n")
	}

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
			m.cb_str(&cb, ls.init_src)
			m.cb_str(&cb, ")\n")
		} else {
			m.cb_str(&cb, " = ui.signal(")
			m.cb_str(&cb, ls.init_src)
			m.cb_str(&cb, ")\n")
		}
		if ui_debug {
			sig_path := strings.concatenate({ir.fv.name, "/", ls.name}, ctx.arena)
			m.cb_str(&cb, "    m_dbg.registerSignal(")
			m.cb_quoted(&cb, sig_path)
			m.cb_str(&cb, ", ")
			m.cb_quoted(&cb, ls.src_loc)
			m.cb_str(&cb, ", do show(")
			m.cb_str(&cb, ls.name)
			m.cb_str(&cb, ".get()) end, None)\n")
		}
	}

	for sh in ir.service_hoists {
		m.cb_str(&cb, "    ")
		m.cb_str(&cb, sh.var_name)
		m.cb_str(&cb, " = ")
		m.cb_str(&cb, sh.call_src)
		m.cb_byte(&cb, '\n')
	}

	for root in ir.roots {
		if root.kind == .Element {
			tpl_var := hoist_web_template(&wctx, root)
			r_var := m.ident_hygienic(ctx, "root")
			m.cb_str(&cb, "    ")
			m.cb_str(&cb, r_var)
			m.cb_str(&cb, " = ")
			m.cb_str(&cb, tpl_var)
			m.cb_str(&cb, ".clone()\n")
			emit_web_el_bindings(&wctx, &cb, root, r_var, "0", "    ", false, "", {})
			for ev_line in wctx.deferred_ev {
				m.cb_str(&cb, ev_line)
			}
			clear(&wctx.deferred_ev)
			m.cb_str(&cb, "    m_web.attachNode(")
			m.cb_str(&cb, r_var)
			m.cb_str(&cb, ")\n")
		} else if root.kind == .Text {
			t_var := m.ident_hygienic(ctx, "rt")
			m.cb_str(&cb, "    ")
			m.cb_str(&cb, t_var)
			if root.text_is_stat {
				m.cb_str(&cb, " = m_web.createText(")
				m.cb_quoted(&cb, root.text_static)
				m.cb_str(&cb, ")\n")
			} else {
				m.cb_str(&cb, " = m_web.createText(\"\")\n")
				emit_web_text_binding(&wctx, &cb, root, t_var, "0", "    ", false)
			}
			m.cb_str(&cb, "    m_web.attachNode(")
			m.cb_str(&cb, t_var)
			m.cb_str(&cb, ")\n")
		} else if root.kind == .Comp_Call {
			m.cb_str(&cb, "    ")
			m.cb_str(&cb, root.raw_src)
			m.cb_byte(&cb, '\n')
		}
	}
	m.cb_str(&cb, "end")
	m.set_replacement(ctx, m.cb_string(&cb), .Mixed_Site)
}

sanitize_ident_part :: proc(ctx: ^m.Context, name: string) -> string {
	if len(name) == 0 {
		return "comp"
	}
	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, len(name))
	for i := 0; i < len(name); i += 1 {
		c := name[i]
		if (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' {
			m.cb_byte(&cb, c)
		} else {
			m.cb_byte(&cb, '_')
		}
	}
	return m.cb_string(&cb)
}

hoist_web_template :: proc(wctx: ^Web_Emit_Ctx, root: ^Ui_Node) -> string {
	ctx := wctx.ctx
	fn_part := sanitize_ident_part(ctx, wctx.ir.fv.name)
	tpl_prefix := strings.concatenate({"tpl_", fn_part}, ctx.arena)
	tpl_var := m.ident_hygienic(ctx, tpl_prefix)
	html_cb: m.Code_Builder
	m.code_builder_init(&html_cb, ctx, 256)
	serialize_web_tpl_node(&html_cb, root, wctx.ui_debug)
	decl_cb: m.Code_Builder
	m.code_builder_init(&decl_cb, ctx, 256)
	m.cb_str(&decl_cb, tpl_var)
	m.cb_str(&decl_cb, " = m_web.createTemplate(")
	m.cb_quoted(&decl_cb, m.cb_string(&html_cb))
	m.cb_byte(&decl_cb, ')')
	m.append_decl(ctx, m.cb_string(&decl_cb), .Mixed_Site)
	return tpl_var
}

emit_tpl_static_attr :: proc(cb: ^m.Code_Builder, name: string, p: Ui_Prop) {
	if !p.present || !p.is_static || len(p.static_val) == 0 {
		return
	}
	m.cb_byte(cb, ' ')
	m.cb_str(cb, name)
	m.cb_str(cb, "=\"")
	html_escape_into(cb, p.static_val)
	m.cb_byte(cb, '"')
}

serialize_web_tpl_node :: proc(cb: ^m.Code_Builder, nd: ^Ui_Node, ui_debug: bool) {
	if nd.kind == .Text {
		if nd.text_is_stat {
			html_escape_into(cb, nd.text_static)
		} else {
			m.cb_byte(cb, ' ')
		}
		return
	}
	if nd.kind == .If_Branch {
		m.cb_str(cb, "<!--exp:if-->")
		return
	}
	if nd.kind == .Match_Branch {
		m.cb_str(cb, "<!--exp:match-->")
		return
	}
	if nd.kind != .Element {
		return
	}
	m.cb_byte(cb, '<')
	m.cb_str(cb, nd.html_tag)
	emit_tpl_static_attr(cb, "id", nd.id_prop)
	emit_tpl_static_attr(cb, "class", nd.class_prop)
	emit_tpl_static_attr(cb, "role", nd.role_prop)
	emit_tpl_static_attr(cb, "aria-label", nd.aria_prop)
	emit_tpl_static_attr(cb, "data-testid", nd.testid_prop)
	emit_tpl_static_attr(cb, "data-id", nd.dataid_prop)
	emit_tpl_static_attr(cb, "href", nd.href_prop)
	emit_tpl_static_attr(cb, "src", nd.src_prop)
	emit_tpl_static_attr(cb, "alt", nd.alt_prop)
	emit_tpl_static_attr(cb, "type", nd.type_prop)
	emit_tpl_static_attr(cb, "placeholder", nd.ph_prop)
	if len(nd.styles) > 0 {
		has_stat_style := false
		for se in nd.styles {
			if se.prop.present && se.prop.is_static && len(se.prop.static_val) > 0 {
				has_stat_style = true
				break
			}
		}
		if has_stat_style {
			m.cb_str(cb, " style=\"")
			for se in nd.styles {
				if se.prop.present && se.prop.is_static && len(se.prop.static_val) > 0 {
					if se.is_css_vars {
						html_escape_into(cb, se.prop.static_val)
						if se.prop.static_val[len(se.prop.static_val) - 1] != ';' {
							m.cb_byte(cb, ';')
						}
					} else {
						html_escape_into(cb, se.css_name)
						m.cb_byte(cb, ':')
						html_escape_into(cb, se.prop.static_val)
						m.cb_byte(cb, ';')
					}
				}
			}
			m.cb_byte(cb, '"')
		}
	}
	if nd.disabled_prop.present && nd.disabled_prop.is_static && nd.disabled_prop.static_val == "true" {
		m.cb_str(cb, " disabled")
	}
	if nd.ec_idx >= 0 {
		m.cb_str(cb, " data-ec=\"")
		m.cb_i64(cb, i64(nd.ec_idx))
		m.cb_byte(cb, '"')
	}
	if ui_debug {
		m.cb_str(cb, " data-exp-path=\"")
		html_escape_into(cb, nd.debug_path)
		m.cb_str(cb, "\" data-exp-src=\"")
		html_escape_into(cb, nd.src_loc)
		m.cb_byte(cb, '"')
	}
	m.cb_byte(cb, '>')
	if nd.is_void {
		return
	}
	prev_tpl_was_text := false
	for ch in nd.children {
		if node_in_tpl_dom(ch) {
			if ch.kind == .Text {
				if prev_tpl_was_text {
					m.cb_str(cb, "<!---->")
				}
				serialize_web_tpl_node(cb, ch, ui_debug)
				prev_tpl_was_text = true
			} else {
				serialize_web_tpl_node(cb, ch, ui_debug)
				prev_tpl_was_text = false
			}
		} else {
			serialize_web_tpl_node(cb, ch, ui_debug)
		}
	}
	m.cb_str(cb, "</")
	m.cb_str(cb, nd.html_tag)
	m.cb_byte(cb, '>')
}

node_in_tpl_dom :: proc(nd: ^Ui_Node) -> bool {
	if nd.kind == .Element || nd.kind == .If_Branch || nd.kind == .Match_Branch {
		return true
	}
	if nd.kind == .Text {
		return !nd.text_is_stat || len(nd.text_static) > 0
	}
	return false
}

node_needs_web_work :: proc(nd: ^Ui_Node, in_row: bool, ui_debug: bool) -> bool {
	if nd.kind == .Text {
		return !nd.text_is_stat
	}
	if ui_debug && nd.kind == .Element {
		return true
	}
	if nd.kind == .If_Branch || nd.kind == .Match_Branch || nd.kind == .For_Loop || nd.kind == .Comp_Call {
		return true
	}
	if nd.kind != .Element {
		return false
	}
	for se in nd.styles {
		if se.prop.present && !se.prop.is_static {
			return true
		}
	}
	if (nd.style_prop.present && len(nd.styles) == 0) ||
		(nd.class_prop.present && !nd.class_prop.is_static) ||
		(nd.id_prop.present && !nd.id_prop.is_static) ||
		(nd.role_prop.present && !nd.role_prop.is_static) ||
		(nd.aria_prop.present && !nd.aria_prop.is_static) ||
		(nd.testid_prop.present && !nd.testid_prop.is_static) ||
		(nd.dataid_prop.present && !nd.dataid_prop.is_static) ||
		(nd.href_prop.present && !nd.href_prop.is_static) ||
		(nd.src_prop.present && !nd.src_prop.is_static) ||
		(nd.value_prop.present && !nd.value_prop.is_static) ||
		(nd.disabled_prop.present && !nd.disabled_prop.is_static) ||
		nd.oninput_prop.present ||
		(nd.onclick_prop.present && !in_row) {
		return true
	}
	for ch in nd.children {
		if node_needs_web_work(ch, in_row, ui_debug) {
			return true
		}
	}
	return false
}

emit_web_el_bindings :: proc(
	wctx: ^Web_Emit_Ctx,
	cb: ^m.Code_Builder,
	nd: ^Ui_Node,
	el_var: string,
	parent_dbg: string,
	ind: string,
	in_row: bool,
	row_item: string,
	sel: Selector_Bind,
) {
	ctx := wctx.ctx
	dbg_nid := ""
	if wctx.ui_debug && !in_row {
		needs_dbg_id := nd.onclick_prop.present
		for ch in nd.children {
			if ch.kind == .Element || (ch.kind == .Text && !ch.text_is_stat) {
				needs_dbg_id = true
				break
			}
		}
		init_txt := ""
		if len(nd.children) == 1 && nd.children[0].kind == .Text && nd.children[0].text_is_stat {
			init_txt = nd.children[0].text_static
		}
		m.cb_str(cb, ind)
		if needs_dbg_id {
			dbg_nid = m.ident_hygienic(ctx, "dn")
			m.cb_str(cb, dbg_nid)
		} else {
			m.cb_str(cb, "_")
		}
		m.cb_str(cb, " = m_dbg.allocNodeIn(")
		m.cb_str(cb, parent_dbg)
		m.cb_str(cb, ", ")
		m.cb_quoted(cb, nd.tag)
		m.cb_str(cb, ", ")
		m.cb_quoted(cb, nd.debug_path)
		m.cb_str(cb, ", ")
		m.cb_quoted(cb, nd.src_loc)
		m.cb_str(cb, ", ")
		m.cb_quoted(cb, nd.role_prop.static_val if nd.role_prop.is_static else "")
		m.cb_str(cb, ", ")
		m.cb_quoted(cb, nd.testid_prop.static_val if nd.testid_prop.is_static else "")
		m.cb_str(cb, ", ")
		m.cb_quoted(cb, nd.id_prop.static_val if nd.id_prop.is_static else "")
		m.cb_str(cb, ", ")
		m.cb_quoted(cb, nd.class_prop.static_val if nd.class_prop.is_static else "")
		m.cb_str(cb, ", ")
		m.cb_quoted(cb, nd.aria_prop.static_val if nd.aria_prop.is_static else "")
		m.cb_str(cb, ", \"\", ")
		m.cb_quoted(cb, init_txt)
		m.cb_str(cb, ")\n")
	}

	emit_web_dynamic_props(wctx, cb, nd, el_var, dbg_nid, ind, in_row, sel)

	last_needed := -1
	for ch, i in nd.children {
		if node_in_tpl_dom(ch) && node_needs_web_work(ch, in_row, wctx.ui_debug) {
			last_needed = i
		}
	}

	cur_dom := ""
	prev_tpl_was_text := false
	for ch, i in nd.children {
		if ch.kind == .For_Loop {
			emit_web_for_loop(wctx, cb, ch, el_var, ind)
			continue
		}
		if ch.kind == .Comp_Call {
			m.cb_str(cb, ind)
			m.cb_str(cb, "m_web.mountInto(")
			m.cb_str(cb, el_var)
			m.cb_str(cb, ", do ")
			m.cb_str(cb, ch.raw_src)
			m.cb_str(cb, " end)\n")
			continue
		}
		if !node_in_tpl_dom(ch) || i > last_needed {
			continue
		}
		c_var := m.ident_hygienic(ctx, "n")
		m.cb_str(cb, ind)
		m.cb_str(cb, c_var)
		if len(cur_dom) == 0 {
			m.cb_str(cb, " = m_web.firstChild(")
			m.cb_str(cb, el_var)
			m.cb_str(cb, ")\n")
		} else if ch.kind == .Text && prev_tpl_was_text {
			m.cb_str(cb, " = m_web.nextSibling(m_web.nextSibling(")
			m.cb_str(cb, cur_dom)
			m.cb_str(cb, "))\n")
		} else {
			m.cb_str(cb, " = m_web.nextSibling(")
			m.cb_str(cb, cur_dom)
			m.cb_str(cb, ")\n")
		}
		cur_dom = c_var
		prev_tpl_was_text = (ch.kind == .Text)

		if !node_needs_web_work(ch, in_row, wctx.ui_debug) {
			continue
		}
		if ch.kind == .Element {
			next_dbg := dbg_nid if len(dbg_nid) > 0 else "0"
			emit_web_el_bindings(wctx, cb, ch, c_var, next_dbg, ind, in_row, row_item, sel)
		} else if ch.kind == .Text {
			emit_web_text_binding(wctx, cb, ch, c_var, dbg_nid, ind, in_row)
		} else if ch.kind == .If_Branch {
			emit_web_if_branch(wctx, cb, ch, el_var, c_var, ind)
		} else if ch.kind == .Match_Branch {
			emit_web_match_branch(wctx, cb, ch, el_var, c_var, ind)
		}
	}
}

emit_web_opt_attr :: proc(
	wctx: ^Web_Emit_Ctx,
	cb: ^m.Code_Builder,
	el_var: string,
	attr_name: string,
	p: Ui_Prop,
	ind: string,
) {
	if !p.present || p.is_static {
		return
	}
	ctx := wctx.ctx
	expr := apply_service_hoists(wctx.ir, p.raw_src, ctx.arena)
	if p.is_reactive {
		m.cb_str(cb, ind)
		m.cb_str(cb, "m_rec.bindAttr(")
		m.cb_str(cb, el_var)
		m.cb_str(cb, ", ")
		m.cb_quoted(cb, attr_name)
		m.cb_str(cb, ", do ")
		m.cb_str(cb, expr)
		m.cb_str(cb, " end)\n")
		return
	}
	av := m.ident_hygienic(ctx, "av")
	m.cb_str(cb, ind)
	m.cb_str(cb, av)
	m.cb_str(cb, " = ")
	m.cb_str(cb, expr)
	m.cb_byte(cb, '\n')
	m.cb_str(cb, ind)
	m.cb_str(cb, "if ")
	m.cb_str(cb, av)
	m.cb_str(cb, ".len() > 0 then m_web.setAttr(")
	m.cb_str(cb, el_var)
	m.cb_str(cb, ", ")
	m.cb_quoted(cb, attr_name)
	m.cb_str(cb, ", ")
	m.cb_str(cb, av)
	m.cb_str(cb, ") end\n")
	if p.erased_mask != 0 {
		sc := strings.concatenate(
			{"m_web.setAttr(", el_var, ", \"", attr_name, "\", ", expr, ")"},
			ctx.arena,
		)
		append(&wctx.sync_actions, Sync_Action{sig_mask = p.erased_mask, code = sc})
	}
}

emit_web_css_vars_apply :: proc(
	ctx: ^m.Context,
	cb: ^m.Code_Builder,
	el_var: string,
	expr: string,
	ind: string,
) {
	cvp := m.ident_hygienic(ctx, "cvp")
	ci := m.ident_hygienic(ctx, "ci")
	ck := m.ident_hygienic(ctx, "ck")
	cv := m.ident_hygienic(ctx, "cv")
	m.cb_str(cb, ind)
	m.cb_str(cb, "for ")
	m.cb_str(cb, cvp)
	m.cb_str(cb, " in (")
	m.cb_str(cb, expr)
	m.cb_str(cb, ").split(\";\") do\n")
	m.cb_str(cb, ind)
	m.cb_str(cb, "    match ")
	m.cb_str(cb, cvp)
	m.cb_str(cb, ".indexOf(\":\") with\n")
	m.cb_str(cb, ind)
	m.cb_str(cb, "        Some(")
	m.cb_str(cb, ci)
	m.cb_str(cb, ") then\n")
	m.cb_str(cb, ind)
	m.cb_str(cb, "            ")
	m.cb_str(cb, ck)
	m.cb_str(cb, " = ")
	m.cb_str(cb, cvp)
	m.cb_str(cb, ".slice(0, ")
	m.cb_str(cb, ci)
	m.cb_str(cb, ").trim()\n")
	m.cb_str(cb, ind)
	m.cb_str(cb, "            ")
	m.cb_str(cb, cv)
	m.cb_str(cb, " = ")
	m.cb_str(cb, cvp)
	m.cb_str(cb, ".slice(")
	m.cb_str(cb, ci)
	m.cb_str(cb, " + 1, ")
	m.cb_str(cb, cvp)
	m.cb_str(cb, ".len()).trim()\n")
	m.cb_str(cb, ind)
	m.cb_str(cb, "            if ")
	m.cb_str(cb, ck)
	m.cb_str(cb, ".len() > 0 then m_web.setCssVar(m_web.asEl(")
	m.cb_str(cb, el_var)
	m.cb_str(cb, "), ")
	m.cb_str(cb, ck)
	m.cb_str(cb, ", ")
	m.cb_str(cb, cv)
	m.cb_str(cb, ") end\n")
	m.cb_str(cb, ind)
	m.cb_str(cb, "        None then ()\n")
	m.cb_str(cb, ind)
	m.cb_str(cb, "    end\n")
	m.cb_str(cb, ind)
	m.cb_str(cb, "end\n")
}

emit_web_dynamic_props :: proc(
	wctx: ^Web_Emit_Ctx,
	cb: ^m.Code_Builder,
	nd: ^Ui_Node,
	el_var: string,
	dbg_nid: string,
	ind: string,
	in_row: bool,
	sel: Selector_Bind,
) {
	ctx := wctx.ctx
	if nd.class_prop.present && !nd.class_prop.is_static {
		expr := apply_service_hoists(wctx.ir, nd.class_prop.raw_src, ctx.arena)
		if sel.present && expr_mentions_ident(expr, sel.local_name) {
			m.cb_str(cb, ind)
			m.cb_str(cb, sel.sel_var)
			m.cb_str(cb, ".bind(")
			m.cb_str(cb, sel.key_src)
			m.cb_str(cb, ", do |")
			m.cb_str(cb, sel.local_name)
			m.cb_str(cb, ": Bool| m_web.setClassName(")
			m.cb_str(cb, el_var)
			m.cb_str(cb, ", ")
			m.cb_str(cb, expr)
			m.cb_str(cb, ") end)\n")
		} else if nd.class_prop.is_reactive {
			m.cb_str(cb, ind)
			m.cb_str(cb, "m_rec.bindClassName(")
			m.cb_str(cb, el_var)
			m.cb_str(cb, ", do ")
			m.cb_str(cb, expr)
			m.cb_str(cb, " end)\n")
		} else {
			m.cb_str(cb, ind)
			m.cb_str(cb, "m_web.setClassName(")
			m.cb_str(cb, el_var)
			m.cb_str(cb, ", ")
			m.cb_str(cb, expr)
			m.cb_str(cb, ")\n")
			if nd.class_prop.erased_mask != 0 {
				sc := strings.concatenate({"m_web.setClassName(", el_var, ", ", expr, ")"}, ctx.arena)
				append(&wctx.sync_actions, Sync_Action{sig_mask = nd.class_prop.erased_mask, code = sc})
			}
		}
	}
	emit_web_opt_attr(wctx, cb, el_var, "id", nd.id_prop, ind)
	emit_web_opt_attr(wctx, cb, el_var, "role", nd.role_prop, ind)
	emit_web_opt_attr(wctx, cb, el_var, "aria-label", nd.aria_prop, ind)
	emit_web_opt_attr(wctx, cb, el_var, "data-testid", nd.testid_prop, ind)
	if nd.dataid_prop.present && !nd.dataid_prop.is_static {
		expr := apply_service_hoists(wctx.ir, nd.dataid_prop.raw_src, ctx.arena)
		m.cb_str(cb, ind)
		m.cb_str(cb, "m_web.setAttr(")
		m.cb_str(cb, el_var)
		m.cb_str(cb, ", \"data-id\", ")
		m.cb_str(cb, expr)
		m.cb_str(cb, ")\n")
	}
	if nd.disabled_prop.present && !nd.disabled_prop.is_static {
		expr := apply_service_hoists(wctx.ir, nd.disabled_prop.raw_src, ctx.arena)
		if nd.disabled_prop.is_reactive {
			m.cb_str(cb, ind)
			m.cb_str(cb, "m_rec.bindDisabled(")
			m.cb_str(cb, el_var)
			m.cb_str(cb, ", do ")
			m.cb_str(cb, expr)
			m.cb_str(cb, " end)\n")
		} else {
			m.cb_str(cb, ind)
			m.cb_str(cb, "m_web.setDisabled(")
			m.cb_str(cb, el_var)
			m.cb_str(cb, ", ")
			m.cb_str(cb, expr)
			m.cb_str(cb, ")\n")
			if nd.disabled_prop.erased_mask != 0 {
				sc := strings.concatenate({"m_web.setDisabled(", el_var, ", ", expr, ")"}, ctx.arena)
				append(&wctx.sync_actions, Sync_Action{sig_mask = nd.disabled_prop.erased_mask, code = sc})
			}
		}
	}
	if nd.value_prop.present && !nd.value_prop.is_static {
		expr := apply_service_hoists(wctx.ir, nd.value_prop.raw_src, ctx.arena)
		m.cb_str(cb, ind)
		m.cb_str(cb, "m_web.setInputValue(")
		m.cb_str(cb, el_var)
		m.cb_str(cb, ", ")
		m.cb_str(cb, expr)
		m.cb_str(cb, ")\n")
	}
	for se in nd.styles {
		if !se.prop.present || se.prop.is_static {
			continue
		}
		expr := apply_service_hoists(wctx.ir, se.prop.raw_src, ctx.arena)
		if se.is_css_vars {
			if len(nd.styles) == 1 {
				if se.prop.is_reactive {
					m.cb_str(cb, ind)
					m.cb_str(cb, "_ = m_ui.createRenderEffect(do m_web.setAttr(")
					m.cb_str(cb, el_var)
					m.cb_str(cb, ", \"style\", ")
					m.cb_str(cb, expr)
					m.cb_str(cb, ") end)\n")
				} else {
					m.cb_str(cb, ind)
					m.cb_str(cb, "m_web.setAttr(")
					m.cb_str(cb, el_var)
					m.cb_str(cb, ", \"style\", ")
					m.cb_str(cb, expr)
					m.cb_str(cb, ")\n")
					if se.prop.erased_mask != 0 {
						sc := strings.concatenate({"m_web.setAttr(", el_var, ", \"style\", ", expr, ")"}, ctx.arena)
						append(&wctx.sync_actions, Sync_Action{sig_mask = se.prop.erased_mask, code = sc})
					}
				}
			} else if se.prop.is_reactive {
				m.cb_str(cb, ind)
				m.cb_str(cb, "_ = m_ui.createRenderEffect(do\n")
				emit_web_css_vars_apply(ctx, cb, el_var, expr, strings.concatenate({ind, "    "}, ctx.arena))
				m.cb_str(cb, ind)
				m.cb_str(cb, "end)\n")
			} else {
				emit_web_css_vars_apply(ctx, cb, el_var, expr, ind)
				if se.prop.erased_mask != 0 {
					sc_cb: m.Code_Builder
					m.code_builder_init(&sc_cb, ctx, 128)
					emit_web_css_vars_apply(ctx, &sc_cb, el_var, expr, "")
					append(&wctx.sync_actions, Sync_Action{sig_mask = se.prop.erased_mask, code = strings.trim_space(m.cb_string(&sc_cb))})
				}
			}
			continue
		}
		val_str := expr if se.is_string else strings.concatenate({"\"{", expr, "}\""}, ctx.arena)
		if se.prop.is_reactive {
			m.cb_str(cb, ind)
			m.cb_str(cb, "_ = m_ui.createRenderEffect(do m_web.setCssVar(m_web.asEl(")
			m.cb_str(cb, el_var)
			m.cb_str(cb, "), ")
			m.cb_quoted(cb, se.css_name)
			m.cb_str(cb, ", ")
			m.cb_str(cb, val_str)
			m.cb_str(cb, ") end)\n")
		} else {
			m.cb_str(cb, ind)
			m.cb_str(cb, "m_web.setCssVar(m_web.asEl(")
			m.cb_str(cb, el_var)
			m.cb_str(cb, "), ")
			m.cb_quoted(cb, se.css_name)
			m.cb_str(cb, ", ")
			m.cb_str(cb, val_str)
			m.cb_str(cb, ")\n")
			if se.prop.erased_mask != 0 {
				sc := strings.concatenate(
					{"m_web.setCssVar(m_web.asEl(", el_var, "), \"", se.css_name, "\", ", val_str, ")"},
					ctx.arena,
				)
				append(&wctx.sync_actions, Sync_Action{sig_mask = se.prop.erased_mask, code = sc})
			}
		}
	}
	if nd.style_prop.present && len(nd.styles) == 0 {
		expr := apply_service_hoists(wctx.ir, nd.style_prop.raw_src, ctx.arena)
		if nd.style_prop.is_reactive {
			m.cb_str(cb, ind)
			m.cb_str(cb, "_ = m_ui.createRenderEffect(do m_web.setAttr(")
			m.cb_str(cb, el_var)
			m.cb_str(cb, ", \"style\", m_ui.formatInlineStyle(")
			m.cb_str(cb, expr)
			m.cb_str(cb, ")) end)\n")
		} else {
			stv := m.ident_hygienic(ctx, "st")
			m.cb_str(cb, ind)
			m.cb_str(cb, stv)
			m.cb_str(cb, " = m_ui.formatInlineStyle(")
			m.cb_str(cb, expr)
			m.cb_str(cb, ")\n")
			m.cb_str(cb, ind)
			m.cb_str(cb, "if ")
			m.cb_str(cb, stv)
			m.cb_str(cb, ".len() > 0 then m_web.setAttr(")
			m.cb_str(cb, el_var)
			m.cb_str(cb, ", \"style\", ")
			m.cb_str(cb, stv)
			m.cb_str(cb, ") end\n")
			if nd.style_prop.erased_mask != 0 {
				sc := strings.concatenate({"m_web.setAttr(", el_var, ", \"style\", m_ui.formatInlineStyle(", expr, "))"}, ctx.arena)
				append(&wctx.sync_actions, Sync_Action{sig_mask = nd.style_prop.erased_mask, code = sc})
			}
		}
	}
	if nd.oninput_prop.present {
		m.cb_str(cb, ind)
		m.cb_str(cb, "m_web.setOnInput(")
		m.cb_str(cb, el_var)
		m.cb_str(cb, ", ")
		m.cb_str(cb, nd.oninput_prop.raw_src)
		m.cb_str(cb, ")\n")
	}
	if nd.onclick_prop.present && !in_row {
		ev_cb: m.Code_Builder
		m.code_builder_init(&ev_cb, ctx, 128)
		emit_web_click_handler(wctx, &ev_cb, nd, el_var, dbg_nid, ind)
		append(&wctx.deferred_ev, m.cb_string(&ev_cb))
	}
}

emit_web_text_binding :: proc(
	wctx: ^Web_Emit_Ctx,
	cb: ^m.Code_Builder,
	nd: ^Ui_Node,
	txt_var: string,
	parent_dbg_nid: string,
	ind: string,
	in_row: bool,
) {
	ctx := wctx.ctx
	if nd.text_is_stat {
		return
	}
	expr := apply_service_hoists(wctx.ir, nd.text_src, ctx.arena)
	if nd.text_reactive {
		m.cb_str(cb, ind)
		m.cb_str(cb, "m_rec.bindText(")
		m.cb_str(cb, txt_var)
		m.cb_str(cb, ", do ")
		if wctx.ui_debug && len(parent_dbg_nid) > 0 && !in_row {
			tv := m.ident_hygienic(ctx, "tv")
			m.cb_str(cb, tv)
			m.cb_str(cb, " = ")
			m.cb_str(cb, expr)
			m.cb_str(cb, "\n")
			m.cb_str(cb, ind)
			m.cb_str(cb, "    m_dbg.setNodeText(")
			m.cb_str(cb, parent_dbg_nid)
			m.cb_str(cb, ", ")
			m.cb_str(cb, tv)
			m.cb_str(cb, ")\n")
			m.cb_str(cb, ind)
			m.cb_str(cb, "    ")
			m.cb_str(cb, tv)
			m.cb_str(cb, " ")
		} else {
			m.cb_str(cb, expr)
			m.cb_byte(cb, ' ')
		}
		m.cb_str(cb, "end)\n")
		return
	}
	if wctx.ui_debug && len(parent_dbg_nid) > 0 && !in_row {
		tv := m.ident_hygienic(ctx, "tv")
		m.cb_str(cb, ind)
		m.cb_str(cb, tv)
		m.cb_str(cb, " = ")
		m.cb_str(cb, expr)
		m.cb_byte(cb, '\n')
		m.cb_str(cb, ind)
		m.cb_str(cb, "m_web.setTextData(")
		m.cb_str(cb, txt_var)
		m.cb_str(cb, ", ")
		m.cb_str(cb, tv)
		m.cb_str(cb, ")\n")
		m.cb_str(cb, ind)
		m.cb_str(cb, "m_dbg.setNodeText(")
		m.cb_str(cb, parent_dbg_nid)
		m.cb_str(cb, ", ")
		m.cb_str(cb, tv)
		m.cb_str(cb, ")\n")
	} else {
		m.cb_str(cb, ind)
		m.cb_str(cb, "m_web.setTextData(")
		m.cb_str(cb, txt_var)
		m.cb_str(cb, ", ")
		m.cb_str(cb, expr)
		m.cb_str(cb, ")\n")
	}
	if nd.erased_mask != 0 {
		sc: m.Code_Builder
		m.code_builder_init(&sc, ctx, 96)
		if wctx.ui_debug && len(parent_dbg_nid) > 0 && !in_row {
			tv2 := m.ident_hygienic(ctx, "tv")
			m.cb_str(&sc, tv2)
			m.cb_str(&sc, " = ")
			m.cb_str(&sc, expr)
			m.cb_str(&sc, "\n        m_web.setTextData(")
			m.cb_str(&sc, txt_var)
			m.cb_str(&sc, ", ")
			m.cb_str(&sc, tv2)
			m.cb_str(&sc, ")\n        m_dbg.setNodeText(")
			m.cb_str(&sc, parent_dbg_nid)
			m.cb_str(&sc, ", ")
			m.cb_str(&sc, tv2)
			m.cb_byte(&sc, ')')
		} else {
			m.cb_str(&sc, "m_web.setTextData(")
			m.cb_str(&sc, txt_var)
			m.cb_str(&sc, ", ")
			m.cb_str(&sc, expr)
			m.cb_byte(&sc, ')')
		}
		append(&wctx.sync_actions, Sync_Action{sig_mask = nd.erased_mask, code = m.cb_string(&sc)})
	}
}

emit_web_click_handler :: proc(
	wctx: ^Web_Emit_Ctx,
	cb: ^m.Code_Builder,
	nd: ^Ui_Node,
	el_var: string,
	dbg_nid: string,
	ind: string,
) {
	ctx := wctx.ctx
	m.cb_str(cb, ind)
	m.cb_str(cb, "m_web.setOnClick(")
	m.cb_str(cb, el_var)
	m.cb_str(cb, ", do\n")
	sub_ind := strings.concatenate({ind, "    "}, ctx.arena)
	if wctx.ui_debug {
		m.cb_str(cb, sub_ind)
		m.cb_str(cb, "m_dbg.recordEvent(\"event:click\", ")
		m.cb_quoted(cb, nd.debug_path)
		m.cb_str(cb, ", ")
		m.cb_quoted(cb, nd.src_loc)
		m.cb_str(cb, ", ")
		m.cb_quoted(cb, nd.tag)
		m.cb_str(cb, ", \"\", \"\")\n")
	}
	emit_rewritten_callback_body(wctx, cb, nd.onclick_prop.ref, sub_ind)
	m.cb_str(cb, ind)
	m.cb_str(cb, "end)\n")
	if wctx.ui_debug && len(dbg_nid) > 0 {
		m.cb_str(cb, ind)
		m.cb_str(cb, "m_dbgw.setNodeClickEff(")
		m.cb_str(cb, dbg_nid)
		m.cb_str(cb, ", do\n")
		emit_rewritten_callback_body(wctx, cb, nd.onclick_prop.ref, sub_ind)
		m.cb_str(cb, ind)
		m.cb_str(cb, "end)\n")
	}
}

emit_rewritten_callback_body :: proc(
	wctx: ^Web_Emit_Ctx,
	cb: ^m.Code_Builder,
	cb_ref: m.Node_Ref,
	ind: string,
) {
	ctx := wctx.ctx
	body, is_cb := unwrap_callback_body(ctx, cb_ref)
	if !is_cb {
		m.cb_str(cb, ind)
		m.cb_str(cb, "(")
		m.cb_str(cb, m.ast_node_source(ctx, cb_ref))
		m.cb_str(cb, ")()\n")
		return
	}
	if m.ast_kind(ctx, body) == .Block {
		for s in m.ast_children(ctx, body) {
			emit_rewritten_stmt(wctx, cb, s, ind)
		}
	} else {
		emit_rewritten_stmt(wctx, cb, body, ind)
	}
}

emit_rewritten_stmt :: proc(
	wctx: ^Web_Emit_Ctx,
	cb: ^m.Code_Builder,
	stmt: m.Node_Ref,
	ind: string,
) {
	ctx := wctx.ctx
	if m.ast_kind(ctx, stmt) == .Call {
		ch := m.ast_children(ctx, stmt)
		if len(ch) >= 2 && m.ast_kind(ctx, ch[0]) == .Field_Access {
			mname := m.ast_text(ctx, ch[0])
			fch := m.ast_children(ctx, ch[0])
			if len(fch) >= 1 && m.ast_kind(ctx, fch[0]) == .Ident_Lower {
				sname := m.ast_text(ctx, fch[0])
				sidx := find_local_sig_idx(wctx.ir, sname)
				if sidx >= 0 && wctx.ir.local_sigs[sidx].erased {
					if mname == "set" || mname == "setForce" {
						arg_s := m.ast_node_source(ctx, ch[1])
						m.cb_str(cb, ind)
						m.cb_str(cb, sname)
						m.cb_str(cb, ".set(")
						m.cb_str(cb, arg_s)
						m.cb_str(cb, ")\n")
						emit_sync_actions_for(wctx, cb, sidx, ind)
						return
					}
					if mname == "update" || mname == "updateForce" {
						emit_erased_sig_update(wctx, cb, sname, sidx, ch[1], ind)
						return
					}
				}
			}
		}
	}
	m.cb_str(cb, ind)
	m.cb_str(cb, m.ast_node_source(ctx, stmt))
	m.cb_byte(cb, '\n')
}

emit_erased_sig_update :: proc(
	wctx: ^Web_Emit_Ctx,
	cb: ^m.Code_Builder,
	sname: string,
	sidx: int,
	fn_ref: m.Node_Ref,
	ind: string,
) {
	ctx := wctx.ctx
	if m.ast_kind(ctx, fn_ref) == .Lambda {
		lch := m.ast_children(ctx, fn_ref)
		if len(lch) == 2 {
			p_name := m.ast_text(ctx, lch[1])
			if len(p_name) == 0 {
				p_name = m.ast_node_source(ctx, lch[1])
			}
			body_s := m.ast_node_source(ctx, lch[0])
			get_expr := strings.concatenate({sname, ".get()"}, ctx.arena)
			inlined := replace_ident_in_expr(body_s, p_name, get_expr, ctx.arena)
			m.cb_str(cb, ind)
			m.cb_str(cb, sname)
			m.cb_str(cb, ".set(")
			m.cb_str(cb, inlined)
			m.cb_str(cb, ")\n")
			emit_sync_actions_for(wctx, cb, sidx, ind)
			return
		}
	}
	fvar := m.ident_hygienic(ctx, "uf")
	m.cb_str(cb, ind)
	m.cb_str(cb, fvar)
	m.cb_str(cb, " = ")
	m.cb_str(cb, m.ast_node_source(ctx, fn_ref))
	m.cb_byte(cb, '\n')
	m.cb_str(cb, ind)
	m.cb_str(cb, sname)
	m.cb_str(cb, ".set(")
	m.cb_str(cb, fvar)
	m.cb_str(cb, "(")
	m.cb_str(cb, sname)
	m.cb_str(cb, ".get()))\n")
	emit_sync_actions_for(wctx, cb, sidx, ind)
}

emit_sync_actions_for :: proc(wctx: ^Web_Emit_Ctx, cb: ^m.Code_Builder, sidx: int, ind: string) {
	if sidx < 0 || sidx >= 64 {
		return
	}
	bit := u64(1) << u64(sidx)
	for sa in wctx.sync_actions {
		if (sa.sig_mask & bit) != 0 {
			m.cb_str(cb, ind)
			m.cb_str(cb, sa.code)
			m.cb_byte(cb, '\n')
		}
	}
}

emit_web_if_branch :: proc(
	wctx: ^Web_Emit_Ctx,
	cb: ^m.Code_Builder,
	nd: ^Ui_Node,
	parent_var: string,
	anchor_var: string,
	ind: string,
) {
	ctx := wctx.ctx
	cond := apply_service_hoists(wctx.ir, nd.cond_src, ctx.arena)
	if nd.cond_reactive {
		m.cb_str(cb, ind)
		m.cb_str(cb, "m_rec.bindBranch(")
		m.cb_str(cb, parent_var)
		m.cb_str(cb, ", ")
		m.cb_str(cb, anchor_var)
		m.cb_str(cb, ", do ")
		m.cb_str(cb, cond)
		m.cb_str(cb, " end, do\n")
		emit_branch_render_node(wctx, cb, nd.then_nodes, strings.concatenate({ind, "    "}, ctx.arena))
		m.cb_str(cb, ind)
		m.cb_str(cb, "end, do\n")
		if len(nd.else_nodes) > 0 {
			m.cb_str(cb, ind)
			m.cb_str(cb, "    Some(do\n")
			emit_branch_render_node(wctx, cb, nd.else_nodes, strings.concatenate({ind, "        "}, ctx.arena))
			m.cb_str(cb, ind)
			m.cb_str(cb, "    end())\n")
		} else {
			m.cb_str(cb, ind)
			m.cb_str(cb, "    None\n")
		}
		m.cb_str(cb, ind)
		m.cb_str(cb, "end)\n")
		return
	}
	m.cb_str(cb, ind)
	m.cb_str(cb, "if ")
	m.cb_str(cb, cond)
	m.cb_str(cb, " then\n")
	if len(nd.then_nodes) > 0 {
		sub := strings.concatenate({ind, "    "}, ctx.arena)
		emit_web_insert_nodes(wctx, cb, nd.then_nodes, parent_var, anchor_var, sub)
	}
	if len(nd.else_nodes) > 0 {
		m.cb_str(cb, ind)
		m.cb_str(cb, "else\n")
		sub := strings.concatenate({ind, "    "}, ctx.arena)
		emit_web_insert_nodes(wctx, cb, nd.else_nodes, parent_var, anchor_var, sub)
	}
	m.cb_str(cb, ind)
	m.cb_str(cb, "end\n")
}

emit_web_insert_nodes :: proc(
	wctx: ^Web_Emit_Ctx,
	cb: ^m.Code_Builder,
	nodes: []^Ui_Node,
	parent_var: string,
	anchor_var: string,
	ind: string,
) {
	ctx := wctx.ctx
	for n in nodes {
		if n.kind == .Element {
			tv := hoist_web_template(wctx, n)
			nv := m.ident_hygienic(ctx, "bn")
			m.cb_str(cb, ind)
			m.cb_str(cb, nv)
			m.cb_str(cb, " = ")
			m.cb_str(cb, tv)
			m.cb_str(cb, ".clone()\n")
			emit_web_el_bindings(wctx, cb, n, nv, "0", ind, false, "", {})
			m.cb_str(cb, ind)
			m.cb_str(cb, "_ = m_web.insertBeforeRaw(")
			m.cb_str(cb, parent_var)
			m.cb_str(cb, ", ")
			m.cb_str(cb, nv)
			m.cb_str(cb, ", Some(")
			m.cb_str(cb, anchor_var)
			m.cb_str(cb, "))\n")
		} else if n.kind == .Text {
			nv := m.ident_hygienic(ctx, "bt")
			m.cb_str(cb, ind)
			m.cb_str(cb, nv)
			if n.text_is_stat {
				m.cb_str(cb, " = m_web.createText(")
				m.cb_quoted(cb, n.text_static)
				m.cb_str(cb, ")\n")
			} else {
				m.cb_str(cb, " = m_web.createText(\"\")\n")
				emit_web_text_binding(wctx, cb, n, nv, "0", ind, false)
			}
			m.cb_str(cb, ind)
			m.cb_str(cb, "_ = m_web.insertBeforeRaw(")
			m.cb_str(cb, parent_var)
			m.cb_str(cb, ", ")
			m.cb_str(cb, nv)
			m.cb_str(cb, ", Some(")
			m.cb_str(cb, anchor_var)
			m.cb_str(cb, "))\n")
		} else if n.kind == .Comp_Call {
			nv := m.ident_hygienic(ctx, "bc")
			m.cb_str(cb, ind)
			m.cb_str(cb, nv)
			m.cb_str(cb, " = m_web.captureNode(do ")
			m.cb_str(cb, n.raw_src)
			m.cb_str(cb, " end)\n")
			m.cb_str(cb, ind)
			m.cb_str(cb, "_ = m_web.insertBeforeRaw(")
			m.cb_str(cb, parent_var)
			m.cb_str(cb, ", ")
			m.cb_str(cb, nv)
			m.cb_str(cb, ", Some(")
			m.cb_str(cb, anchor_var)
			m.cb_str(cb, "))\n")
		}
	}
}

emit_web_match_branch :: proc(
	wctx: ^Web_Emit_Ctx,
	cb: ^m.Code_Builder,
	nd: ^Ui_Node,
	parent_var: string,
	anchor_var: string,
	ind: string,
) {
	ctx := wctx.ctx
	scrut := apply_service_hoists(wctx.ir, nd.match_scrut, ctx.arena)
	if nd.match_rx {
		cur_n := m.ident_hygienic(ctx, "mn")
		cur_d := m.ident_hygienic(ctx, "md")
		m.cb_str(cb, ind)
		m.cb_str(cb, cur_n)
		m.cb_str(cb, " = Ref.new(None)\n")
		m.cb_str(cb, ind)
		m.cb_str(cb, cur_d)
		m.cb_str(cb, " = Ref.new(None)\n")
		m.cb_str(cb, ind)
		m.cb_str(cb, "_ = m_ui.createRenderEffect(do\n")
		sub := strings.concatenate({ind, "    "}, ctx.arena)
		m.cb_str(cb, sub)
		m.cb_str(cb, "match ")
		m.cb_str(cb, cur_d)
		m.cb_str(cb, ".get() with Some(d) then d() None then () end\n")
		m.cb_str(cb, sub)
		m.cb_str(cb, "match ")
		m.cb_str(cb, cur_n)
		m.cb_str(cb, ".get() with Some(old) then m_web.removeNode(old) None then () end\n")
		m.cb_str(cb, sub)
		m.cb_str(cb, "m_ui.createRoot(do |disp: () -> Unit|\n")
		sub2 := strings.concatenate({sub, "    "}, ctx.arena)
		nv := m.ident_hygienic(ctx, "mv")
		m.cb_str(cb, sub2)
		m.cb_str(cb, nv)
		m.cb_str(cb, " = match ")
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
			emit_branch_render_node(wctx, cb, arm.nodes, sub4)
		}
		m.cb_str(cb, sub2)
		m.cb_str(cb, "end\n")
		m.cb_str(cb, sub2)
		m.cb_str(cb, "_ = m_web.insertBeforeRaw(")
		m.cb_str(cb, parent_var)
		m.cb_str(cb, ", ")
		m.cb_str(cb, nv)
		m.cb_str(cb, ", Some(")
		m.cb_str(cb, anchor_var)
		m.cb_str(cb, "))\n")
		m.cb_str(cb, sub2)
		m.cb_str(cb, cur_n)
		m.cb_str(cb, ".set(Some(")
		m.cb_str(cb, nv)
		m.cb_str(cb, "))\n")
		m.cb_str(cb, sub2)
		m.cb_str(cb, cur_d)
		m.cb_str(cb, ".set(Some(disp))\n")
		m.cb_str(cb, sub)
		m.cb_str(cb, "end)\n")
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
			emit_web_insert_nodes(wctx, cb, arm.nodes, parent_var, anchor_var, sub2)
		}
	}
	m.cb_str(cb, ind)
	m.cb_str(cb, "end\n")
}

emit_branch_render_node :: proc(wctx: ^Web_Emit_Ctx, cb: ^m.Code_Builder, nodes: []^Ui_Node, ind: string) {
	ctx := wctx.ctx
	if len(nodes) == 0 {
		m.cb_str(cb, ind)
		m.cb_str(cb, "m_web.createComment(\"exp:empty\")\n")
		return
	}
	first := nodes[0]
	if first.kind == .Element {
		tv := hoist_web_template(wctx, first)
		nv := m.ident_hygienic(ctx, "bn")
		m.cb_str(cb, ind)
		m.cb_str(cb, nv)
		m.cb_str(cb, " = ")
		m.cb_str(cb, tv)
		m.cb_str(cb, ".clone()\n")
		emit_web_el_bindings(wctx, cb, first, nv, "0", ind, false, "", {})
		m.cb_str(cb, ind)
		m.cb_str(cb, nv)
		m.cb_byte(cb, '\n')
	} else if first.kind == .Text {
		if first.text_is_stat {
			m.cb_str(cb, ind)
			m.cb_str(cb, "m_web.createText(")
			m.cb_quoted(cb, first.text_static)
			m.cb_str(cb, ")\n")
		} else {
			nv := m.ident_hygienic(ctx, "bt")
			m.cb_str(cb, ind)
			m.cb_str(cb, nv)
			m.cb_str(cb, " = m_web.createText(\"\")\n")
			emit_web_text_binding(wctx, cb, first, nv, "0", ind, false)
			m.cb_str(cb, ind)
			m.cb_str(cb, nv)
			m.cb_byte(cb, '\n')
		}
	} else if first.kind == .Comp_Call {
		m.cb_str(cb, ind)
		m.cb_str(cb, "m_web.captureNode(do ")
		m.cb_str(cb, first.raw_src)
		m.cb_str(cb, " end)\n")
	} else {
		m.cb_str(cb, ind)
		m.cb_str(cb, "m_web.createComment(\"exp:branch\")\n")
	}
}

emit_web_for_row_build :: proc(
	wctx: ^Web_Emit_Ctx,
	cb: ^m.Code_Builder,
	nd: ^Ui_Node,
	row_tpl: string,
	rv: string,
	sub: string,
) {
	rn := nd.row_node
	if rn.kind == .Element {
		m.cb_str(cb, sub)
		m.cb_str(cb, rv)
		m.cb_str(cb, " = ")
		m.cb_str(cb, row_tpl)
		m.cb_str(cb, ".clone()\n")
		if len(nd.del_clicks) > 0 {
			m.cb_str(cb, sub)
			m.cb_str(cb, "m_rec.setRowItem(")
			m.cb_str(cb, rv)
			m.cb_str(cb, ", ")
			m.cb_str(cb, nd.item_name)
			m.cb_str(cb, ")\n")
		}
		emit_web_el_bindings(wctx, cb, rn, rv, "0", sub, true, nd.item_name, nd.selector)
	} else if rn.kind == .Text {
		m.cb_str(cb, sub)
		m.cb_str(cb, rv)
		if rn.text_is_stat {
			m.cb_str(cb, " = m_web.createText(")
			m.cb_quoted(cb, rn.text_static)
			m.cb_str(cb, ")\n")
		} else {
			m.cb_str(cb, " = m_web.createText(\"\")\n")
			emit_web_text_binding(wctx, cb, rn, rv, "0", sub, true)
		}
	} else if rn.kind == .Comp_Call {
		m.cb_str(cb, sub)
		m.cb_str(cb, rv)
		m.cb_str(cb, " = m_web.captureNode(do ")
		m.cb_str(cb, rn.raw_src)
		m.cb_str(cb, " end)\n")
	} else {
		m.cb_str(cb, sub)
		m.cb_str(cb, rv)
		m.cb_str(cb, " = m_web.createComment(\"exp:row\")\n")
	}
}

emit_web_for_loop :: proc(
	wctx: ^Web_Emit_Ctx,
	cb: ^m.Code_Builder,
	nd: ^Ui_Node,
	parent_var: string,
	ind: string,
) {
	ctx := wctx.ctx
	if nd.row_node == nil {
		return
	}
	row_tpl := hoist_web_template(wctx, nd.row_node) if nd.row_node.kind == .Element else ""
	iter_s := apply_service_hoists(wctx.ir, nd.iter_src, ctx.arena)

	if nd.selector.present {
		m.cb_str(cb, ind)
		m.cb_str(cb, nd.selector.sel_var)
		m.cb_str(cb, " = m_rec.createSelector(do ")
		m.cb_str(cb, nd.selector.read_src)
		m.cb_str(cb, " end)\n")
	}

	if len(nd.del_clicks) > 0 {
		ec_v := m.ident_hygienic(ctx, "ec")
		m.cb_str(cb, ind)
		m.cb_str(cb, "m_rec.bindDelegatedClick(")
		m.cb_str(cb, parent_var)
		m.cb_str(cb, ", do |")
		m.cb_str(cb, ec_v)
		m.cb_str(cb, ": Int, ")
		m.cb_str(cb, nd.item_name)
		if len(nd.item_type) > 0 {
			m.cb_str(cb, ": ")
			m.cb_str(cb, nd.item_type)
		}
		m.cb_str(cb, "|\n")
		for dc, i in nd.del_clicks {
			m.cb_str(cb, ind)
			if i == 0 {
				m.cb_str(cb, "    if ")
			} else {
				m.cb_str(cb, "    else if ")
			}
			m.cb_str(cb, ec_v)
			m.cb_str(cb, " == ")
			m.cb_i64(cb, i64(dc.ec_idx))
			m.cb_str(cb, " then\n")
			sub_ind := strings.concatenate({ind, "        "}, ctx.arena)
			emit_rewritten_callback_body(wctx, cb, dc.handler_ref, sub_ind)
		}
		m.cb_str(cb, ind)
		m.cb_str(cb, "    end\n")
		m.cb_str(cb, ind)
		m.cb_str(cb, "end)\n")
	}

	if nd.iter_reactive {
		key_s := nd.key_expr if nd.has_key else nd.item_name
		m.cb_str(cb, ind)
		m.cb_str(cb, "m_rec.reconcileKeyed(\n")
		m.cb_str(cb, ind)
		m.cb_str(cb, "    ")
		m.cb_str(cb, parent_var)
		m.cb_str(cb, ",\n")
		m.cb_str(cb, ind)
		m.cb_str(cb, "    do ")
		m.cb_str(cb, iter_s)
		m.cb_str(cb, " end,\n")
		m.cb_str(cb, ind)
		m.cb_str(cb, "    do |")
		m.cb_str(cb, nd.item_name)
		m.cb_str(cb, "| ")
		m.cb_str(cb, key_s)
		m.cb_str(cb, " end,\n")
		m.cb_str(cb, ind)
		m.cb_str(cb, "    do |")
		m.cb_str(cb, nd.item_name)
		m.cb_str(cb, "|\n")
		sub := strings.concatenate({ind, "        "}, ctx.arena)
		for ls in nd.loop_stmts {
			m.cb_str(cb, sub)
			m.cb_str(cb, ls)
			m.cb_byte(cb, '\n')
		}
		rv := m.ident_hygienic(ctx, "row")
		emit_web_for_row_build(wctx, cb, nd, row_tpl, rv, sub)
		m.cb_str(cb, sub)
		m.cb_str(cb, rv)
		m.cb_byte(cb, '\n')
		m.cb_str(cb, ind)
		m.cb_str(cb, "    end,\n")
		m.cb_str(cb, ind)
		m.cb_str(cb, ")\n")
		return
	}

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
	rv := m.ident_hygienic(ctx, "row")
	emit_web_for_row_build(wctx, cb, nd, row_tpl, rv, sub)
	m.cb_str(cb, sub)
	m.cb_str(cb, "_ = m_web.appendRaw(")
	m.cb_str(cb, parent_var)
	m.cb_str(cb, ", ")
	m.cb_str(cb, rv)
	m.cb_str(cb, ")\n")
	m.cb_str(cb, ind)
	m.cb_str(cb, "end\n")
}
