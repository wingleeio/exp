package ui_macros

import "core:strings"
import m "exp_sdk:exp_macro"

handle_ui_store :: proc(ctx: ^m.Context) {
	st, ok := m.ast_struct_decl(ctx, ctx.target_node)
	if !ok {
		m.emit_error(
			ctx, "ui/store-target", m.ast_span(ctx, ctx.target_node),
			"#ui.store can only be applied to struct declarations",
		)
		return
	}
	m.add_hygienic_import(ctx, "m_ui", "exp/ui")
	eff_cb: m.Code_Builder
	m.code_builder_init(&eff_cb, ctx, 512)
	if st.is_exported {
		m.cb_str(&eff_cb, "export ")
	}
	m.cb_str(&eff_cb, "effect ")
	m.cb_str(&eff_cb, st.name)
	m.cb_byte(&eff_cb, '\n')
	for f in st.fields {
		fty := m.ast_node_source(ctx, f.type_ref)
		if len(fty) == 0 {
			fty = m.ast_type_name(ctx, f.type_ref)
		}
		cap_name := cap_first(f.name, ctx.arena)
		m.cb_str(&eff_cb, "    ")
		m.cb_str(&eff_cb, f.name)
		m.cb_str(&eff_cb, "() -> m_ui.ReadSignal<")
		m.cb_str(&eff_cb, fty)
		m.cb_str(&eff_cb, ">\n")

		m.cb_str(&eff_cb, "    set")
		m.cb_str(&eff_cb, cap_name)
		m.cb_str(&eff_cb, "(v: ")
		m.cb_str(&eff_cb, fty)
		m.cb_str(&eff_cb, ") -> Unit\n")

		m.cb_str(&eff_cb, "    update")
		m.cb_str(&eff_cb, cap_name)
		m.cb_str(&eff_cb, "(f: (")
		m.cb_str(&eff_cb, fty)
		m.cb_str(&eff_cb, ") -> ")
		m.cb_str(&eff_cb, fty)
		m.cb_str(&eff_cb, ") -> Unit\n")
	}
	m.cb_str(&eff_cb, "end")
	m.set_replacement(ctx, m.cb_string(&eff_cb), .Mixed_Site)

	emit_store_handler(ctx, st, true)
	emit_store_handler(ctx, st, false)
}

emit_store_handler :: proc(ctx: ^m.Context, st: m.Struct_Decl_View, is_live: bool) {
	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, 512)
	if st.is_exported {
		m.cb_str(&cb, "export ")
	}
	prefix := "Live" if is_live else "Static"
	m.cb_str(&cb, "handler ")
	m.cb_str(&cb, prefix)
	m.cb_str(&cb, st.name)
	if len(st.fields) > 0 {
		m.cb_byte(&cb, '(')
		for f, i in st.fields {
			if i > 0 {
				m.cb_str(&cb, ", ")
			}
			fty := m.ast_node_source(ctx, f.type_ref)
			if len(fty) == 0 {
				fty = m.ast_type_name(ctx, f.type_ref)
			}
			m.cb_str(&cb, f.name)
			m.cb_str(&cb, "_init: ")
			m.cb_str(&cb, fty)
		}
		m.cb_byte(&cb, ')')
	}
	m.cb_str(&cb, ": ")
	m.cb_str(&cb, st.name)
	m.cb_byte(&cb, '\n')
	for f in st.fields {
		m.cb_str(&cb, "    s_")
		m.cb_str(&cb, f.name)
		m.cb_str(&cb, " = m_ui.signal(")
		m.cb_str(&cb, f.name)
		m.cb_str(&cb, "_init)\n")
	}
	for f in st.fields {
		cap_name := cap_first(f.name, ctx.arena)
		m.cb_str(&cb, "    fn ")
		m.cb_str(&cb, f.name)
		m.cb_str(&cb, "() => s_")
		m.cb_str(&cb, f.name)
		m.cb_str(&cb, ".readOnly()\n")
		if is_live {
			m.cb_str(&cb, "    fn set")
			m.cb_str(&cb, cap_name)
			m.cb_str(&cb, "(v) => s_")
			m.cb_str(&cb, f.name)
			m.cb_str(&cb, ".setForce(v)\n")
			m.cb_str(&cb, "    fn update")
			m.cb_str(&cb, cap_name)
			m.cb_str(&cb, "(f) => s_")
			m.cb_str(&cb, f.name)
			m.cb_str(&cb, ".updateForce(f)\n")
		} else {
			m.cb_str(&cb, "    fn set")
			m.cb_str(&cb, cap_name)
			m.cb_str(&cb, "(_v) => ()\n")
			m.cb_str(&cb, "    fn update")
			m.cb_str(&cb, cap_name)
			m.cb_str(&cb, "(_f) => ()\n")
		}
	}
	m.cb_str(&cb, "end")
	m.append_decl(ctx, m.cb_string(&cb), .Mixed_Site)

	fcb: m.Code_Builder
	m.code_builder_init(&fcb, ctx, 256)
	if st.is_exported {
		m.cb_str(&fcb, "export ")
	}
	fn_pref := "live" if is_live else "static"
	m.cb_str(&fcb, "fn ")
	m.cb_str(&fcb, fn_pref)
	m.cb_str(&fcb, st.name)
	m.cb_byte(&fcb, '(')
	for f, i in st.fields {
		if i > 0 {
			m.cb_str(&fcb, ", ")
		}
		fty := m.ast_node_source(ctx, f.type_ref)
		if len(fty) == 0 {
			fty = m.ast_type_name(ctx, f.type_ref)
		}
		m.cb_str(&fcb, f.name)
		m.cb_str(&fcb, "_init: ")
		m.cb_str(&fcb, fty)
	}
	m.cb_str(&fcb, ") -> Handler<")
	m.cb_str(&fcb, st.name)
	m.cb_str(&fcb, ">\n    ")
	m.cb_str(&fcb, prefix)
	m.cb_str(&fcb, st.name)
	if len(st.fields) > 0 {
		m.cb_byte(&fcb, '(')
		for f, i in st.fields {
			if i > 0 {
				m.cb_str(&fcb, ", ")
			}
			m.cb_str(&fcb, f.name)
			m.cb_str(&fcb, "_init")
		}
		m.cb_byte(&fcb, ')')
	}
	m.cb_str(&fcb, "\nend")
	m.append_decl(ctx, m.cb_string(&fcb), .Mixed_Site)
}
