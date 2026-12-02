package server

import "core:mem"
import "core:strings"
import "exp:ast"
import "exp:base"
import "exp:incremental"
import "exp:lexer"
import "exp:parser"
import "exp:sema"

@(private = "package")
Lsp_Query_Ctx :: struct {
	source:     string,
	mod_idx:    u32,
	ast_mod:    ast.Ast_Module,
	has_ast:    bool,
	local_intr: lexer.Local_Interner,
	str_buf:    base.Byte_Builder,
	diags:      base.Diag_List,
	s:          sema.Sema,
	has_sema:   bool,
}

@(private = "package")
Lsp_Def_Target :: struct {
	found:     bool,
	origin_id: base.Module_Id,
	span:      base.Byte_Span,
	sym_name:  string,
}

@(private = "file")
MAX_COMPLETION_ITEMS :: u32(256)

@(private = "file")
Completion_Item :: struct {
	label:  string,
	kind:   u32,
	detail: string,
}

@(rodata)
EXP_KEYWORDS := [?]string{
	"fn", "export", "type", "struct", "enum", "trait", "effect", "handler", "import", "if",
	"then", "else", "match", "with", "for", "in", "while", "loop", "do", "end", "return",
	"break", "continue", "defer", "use", "handle", "where", "distinct", "and", "or", "not",
	"true", "false", "test",
}

@(rodata)
EXP_PRELUDE_FNS := [?]string{
	"print", "fail", "panic", "assert", "assertEq", "escape", "Some", "None",
}

@(rodata)
EXP_PRELUDE_TYPES := [?]string{
	"Int", "Float", "Bool", "String", "Bytes", "Unit", "Never", "Option", "List",
	"Vector", "Map", "Ref", "Range", "Fail", "Async", "Show", "Eq", "Ord", "Hash",
	"Default",
}

@(private = "package")
lsp_query_destroy :: proc(q: ^Lsp_Query_Ctx) {
	if q.has_ast {
		ast.ast_module_destroy(&q.ast_mod)
		q.has_ast = false
	}
}

@(private = "file")
build_query_imports :: proc(
	ws: ^incremental.Workspace,
	mod_idx: u32,
	comp: mem.Allocator,
) -> []sema.Imported_Module {
	if mod_idx >= ws.module_count {
		return nil
	}
	m := ws.modules[mod_idx]
	if m.dep_len == 0 || int(m.dep_start + m.dep_len) > len(ws.dep_edges) {
		return nil
	}
	edges := ws.dep_edges[m.dep_start : m.dep_start + m.dep_len]
	imps, ok := srv_alloc_zero_slice(comp, sema.Imported_Module, m.dep_len)
	if !ok {
		return nil
	}
	pos: u32 = 0
	for e in edges {
		if e.target_idx == incremental.INVALID_WORKSPACE_MOD || e.target_idx >= ws.module_count {
			continue
		}
		dep := &ws.modules[e.target_idx]
		if !dep.has_valid_slab || !dep.slab.has_export_sema {
			continue
		}
		imps[pos] = sema.Imported_Module{
			path      = e.raw_path,
			module_id = dep.module_id,
			sema_ctx  = &dep.slab.export_sema,
		}
		pos += 1
	}
	return imps[:pos]
}

@(private = "package")
lsp_query_analyze :: proc(
	ws: ^incremental.Workspace,
	mod_idx: u32,
	comp: mem.Allocator,
	scratch: mem.Allocator,
	q: ^Lsp_Query_Ctx,
) -> bool {
	assert(ws != nil && q != nil)
	q^ = {}
	if mod_idx >= ws.module_count {
		return false
	}
	m := &ws.modules[mod_idx]
	q.source = m.source
	q.mod_idx = mod_idx
	src_len, ok_len := base.int_to_u32(len(m.source))
	if !ok_len || ast.ast_module_init(&q.ast_mod, src_len, false, false) != nil {
		return false
	}
	q.has_ast = true
	lexer.local_interner_init(&q.local_intr, comp)
	base.builder_init(&q.str_buf, comp)
	base.diag_list_init(&q.diags, comp)
	parse_ok := parser.parse_module(
		m.source, &q.ast_mod, &q.local_intr, &q.str_buf, &q.diags, nil, scratch, false,
	)
	if !parse_ok || q.ast_mod.root == base.INVALID_NODE {
		return false
	}
	imps := build_query_imports(ws, mod_idx, comp)
	mod_name := base.get_interned_string(&ws.interner, m.module_name)
	if !sema.sema_init(
		&q.s, &q.ast_mod, m.source, &q.local_intr, &ws.interner, &q.diags, nil,
		comp, scratch, m.module_id, mod_name, imps,
	) {
		return false
	}
	q.has_sema = true
	_ = sema.check_module(&q.s)
	return true
}

@(private = "package")
extract_word_at :: proc(source: string, offset_bytes: u32) -> (string, base.Byte_Span) {
	n, ok := base.int_to_u32(len(source))
	if !ok || n == 0 {
		return "", {}
	}
	pos := min(offset_bytes, n)
	if pos == n || !lexer.is_ascii_ident_continue(source[pos]) {
		if pos > 0 && lexer.is_ascii_ident_continue(source[pos - 1]) {
			pos -= 1
		} else {
			return "", {}
		}
	}
	start := pos
	for start > 0 && lexer.is_ascii_ident_continue(source[start - 1]) {
		start -= 1
	}
	end := pos + 1
	for end < n && lexer.is_ascii_ident_continue(source[end]) {
		end += 1
	}
	return source[start:end], base.make_byte_span(start, end)
}

@(private = "file")
find_tightest_node :: proc(q: ^Lsp_Query_Ctx, offset_bytes: u32) -> base.Node_Id {
	if !q.has_ast {
		return base.INVALID_NODE
	}
	node_count := ast.ast_node_count(&q.ast_mod)
	best := base.INVALID_NODE
	best_len := max(u32)
	for i := u32(1); i < node_count; i += 1 {
		nid := base.Node_Id(i)
		k := ast.ast_get_kind(&q.ast_mod, nid)
		if k == .Invalid || k == .Module || k == .Block || k == .Format_Part || k == .String_Interp {
			continue
		}
		sp := ast.ast_get_span(&q.ast_mod, nid)
		if sp.start_bytes > sp.end_bytes {
			continue
		}
		if offset_bytes < sp.start_bytes || offset_bytes > sp.end_bytes {
			continue
		}
		span_len := sp.end_bytes - sp.start_bytes
		strict_inside := offset_bytes < sp.end_bytes
		if best == base.INVALID_NODE || span_len < best_len ||
		   (span_len == best_len && strict_inside) {
			best = nid
			best_len = span_len
		}
	}
	return best
}

@(private = "file")
find_enclosing_callee_res :: proc(q: ^Lsp_Query_Ctx, nid: base.Node_Id) -> sema.Node_Res {
	if nid == base.INVALID_NODE || !q.has_sema {
		return {}
	}
	if int(u32(nid)) < len(q.s.node_res) && q.s.node_res[u32(nid)].kind != .None {
		return q.s.node_res[u32(nid)]
	}
	node_count := ast.ast_node_count(&q.ast_mod)
	for i := u32(1); i < node_count; i += 1 {
		cid := base.Node_Id(i)
		if ast.ast_get_kind(&q.ast_mod, cid) != .Call {
			continue
		}
		cd := ast.ast_get_data(&q.ast_mod, cid)
		citems := ast.ast_get_extra_slice(&q.ast_mod, cd.a, cd.b)
		if len(citems) > 0 && base.Node_Id(citems[0]) == nid {
			if int(i) < len(q.s.node_res) && q.s.node_res[i].kind != .None {
				return q.s.node_res[i]
			}
		}
	}
	return {}
}

@(private = "file")
format_type_def_summary :: proc(
	s: ^sema.Sema,
	tid: sema.Type_Def_Id,
	out: ^base.Byte_Builder,
) -> bool {
	if u32(tid) == 0 || u32(tid) >= s.type_defs.count {
		return false
	}
	td := s.type_defs.items[u32(tid)]
	prefix := "type "
	if td.kind == .Struct {
		prefix = "struct "
	} else if td.kind == .Variant {
		prefix = "enum "
	}
	ok := base.push_string(out, prefix) && base.push_string(out, sema.get_sym_text(s, td.name))
	if td.tparams_len > 0 {
		ok = ok && base.push_byte(out, '<')
		for pi := u32(0); pi < u32(td.tparams_len); pi += 1 {
			if pi > 0 {
				ok = ok && base.push_string(out, ", ")
			}
			tp_sym := s.tparam_syms.items[td.tparams_start + pi]
			ok = ok && base.push_string(out, sema.get_sym_text(s, tp_sym))
		}
		ok = ok && base.push_byte(out, '>')
	}
	switch td.kind {
	case .Alias:
		ok = ok && base.push_string(out, " = ") &&
			sema.format_type_canonical(s, td.underlying_type, out)
	case .Distinct:
		ok = ok && base.push_string(out, " = distinct ") &&
			sema.format_type_canonical(s, td.underlying_type, out)
	case .Record, .Struct:
		ok = ok && base.push_string(out, " = { " if td.kind == .Record else " { ")
		for i := u32(0); i < u32(td.fields_len); i += 1 {
			if i > 0 {
				ok = ok && base.push_string(out, ", ")
			}
			f := s.field_defs.items[td.fields_start + i]
			ok = ok && base.push_string(out, sema.get_sym_text(s, f.name)) &&
				base.push_string(out, ": ") && sema.format_type_canonical(s, f.type_id, out)
		}
		ok = ok && base.push_string(out, " }")
	case .Variant:
		ok = ok && base.push_string(out, " { ")
		for i := u32(0); i < u32(td.ctors_len); i += 1 {
			if i > 0 {
				ok = ok && base.push_string(out, " | ")
			}
			c := s.ctor_defs.items[td.ctors_start + i]
			ok = ok && base.push_string(out, sema.get_sym_text(s, c.name))
		}
		ok = ok && base.push_string(out, " }")
	case .Opaque_Extern, .Invalid:
	}
	return ok
}

@(private = "file")
format_effect_op_summary :: proc(
	s: ^sema.Sema,
	eid: sema.Eff_Def_Id,
	op_idx: u32,
	out: ^base.Byte_Builder,
) -> bool {
	if u32(eid) == 0 || u32(eid) >= s.eff_defs.count {
		return false
	}
	ed := s.eff_defs.items[u32(eid)]
	if op_idx >= u32(ed.ops_len) {
		return base.push_string(out, "effect ") && base.push_string(out, sema.get_sym_text(s, ed.name))
	}
	op := s.eff_ops.items[ed.ops_start + op_idx]
	ok := base.push_string(out, sema.get_sym_text(s, ed.name)) && base.push_byte(out, '.') &&
		base.push_string(out, sema.get_sym_text(s, op.name)) && base.push_byte(out, '(')
	for i := u32(0); i < u32(op.params_len); i += 1 {
		if i > 0 {
			ok = ok && base.push_string(out, ", ")
		}
		ok = ok && sema.format_type_canonical(s, s.eff_op_params.items[op.params_start + i], out)
	}
	return ok && base.push_string(out, ") -> ") && sema.format_type_canonical(s, op.ret_type, out)
}

@(private = "file")
format_handler_summary :: proc(
	s: ^sema.Sema,
	hid: sema.Hdl_Def_Id,
	out: ^base.Byte_Builder,
) -> bool {
	if u32(hid) == 0 || u32(hid) >= s.hdl_defs.count {
		return false
	}
	hd := s.hdl_defs.items[u32(hid)]
	ok := base.push_string(out, "handler ") &&
		base.push_string(out, sema.get_sym_text(s, hd.name))
	if u32(hd.target_eff) > 0 && u32(hd.target_eff) < s.eff_defs.count {
		ed := s.eff_defs.items[u32(hd.target_eff)]
		ok = ok && base.push_string(out, ": ") &&
			base.push_string(out, sema.get_sym_text(s, ed.name))
	}
	return ok
}

@(private = "file")
format_nominal_field_hover :: proc(
	s: ^sema.Sema,
	res: sema.Node_Res,
	out: ^base.Byte_Builder,
) -> bool {
	if res.id == 0 || res.id >= s.type_defs.count {
		return false
	}
	td := s.type_defs.items[res.id]
	f_start, f_len := td.fields_start, u32(td.fields_len)
	if f_len == 0 && td.is_single_ctor_rec && td.ctors_len == 1 {
		cd := s.ctor_defs.items[td.ctors_start]
		f_start, f_len = cd.fields_start, u32(cd.fields_len)
	}
	if res.aux >= f_len {
		return false
	}
	f := s.field_defs.items[f_start + res.aux]
	return base.push_string(out, sema.get_sym_text(s, td.name)) && base.push_byte(out, '.') &&
		base.push_string(out, sema.get_sym_text(s, f.name)) &&
		base.push_string(out, " : ") && sema.format_type_canonical(s, f.type_id, out)
}

@(private = "file")
format_node_res_hover :: proc(
	s: ^sema.Sema,
	res: sema.Node_Res,
	node_ty: base.Type_Id,
	out: ^base.Byte_Builder,
) -> bool {
	switch res.kind {
	case .Fn, .Method_Fn, .Ufcs_Fn:
		return sema.format_fn_signature(s, sema.Fn_Def_Id(res.id), out)
	case .Local:
		if res.id == 0 || res.id >= s.locals.count {
			return false
		}
		loc := s.locals.items[res.id]
		return base.push_string(out, sema.get_sym_text(s, loc.name)) &&
			base.push_string(out, " : ") && sema.format_type_canonical(s, loc.type_id, out)
	case .Bind:
		if res.id == 0 || res.id >= s.bind_defs.count {
			return false
		}
		bd := s.bind_defs.items[res.id]
		return base.push_string(out, "val ") && base.push_string(out, sema.get_sym_text(s, bd.name)) &&
			base.push_string(out, " : ") && sema.format_type_canonical(s, bd.type_id, out)
	case .Ctor:
		if res.id == 0 || res.id >= s.ctor_defs.count {
			return false
		}
		cd := s.ctor_defs.items[res.id]
		owner := s.type_defs.items[u32(cd.owner_type)]
		if owner.kind == .Struct {
			return format_type_def_summary(s, cd.owner_type, out)
		}
		return base.push_string(out, sema.get_sym_text(s, owner.name)) && base.push_byte(out, '.') &&
			base.push_string(out, sema.get_sym_text(s, cd.name))
	case .Type_Ref, .Distinct_Ctor, .Named_Record_Ctor:
		return format_type_def_summary(s, sema.Type_Def_Id(res.id), out)
	case .Effect_Op:
		return format_effect_op_summary(s, sema.Eff_Def_Id(res.id), res.aux, out)
	case .Handler_Ctor:
		return format_handler_summary(s, sema.Hdl_Def_Id(res.id), out)
	case .Ability_Method:
		if res.id == 0 || res.id >= s.abil_defs.count {
			return false
		}
		ad := s.abil_defs.items[res.id]
		return base.push_string(out, "trait ") && base.push_string(out, sema.get_sym_text(s, ad.name))
	case .Nominal_Field:
		return format_nominal_field_hover(s, res, out)
	case .Option_Some:
		return base.push_string(out, "Some : (a) -> Option<a>")
	case .Option_None:
		return base.push_string(out, "None : Option<a>")
	case .Import_Module:
		if res.id >= s.imports.count {
			return false
		}
		return base.push_string(out, "import \"") &&
			base.push_string(out, s.imports.items[res.id].path) && base.push_byte(out, '"')
	case .None, .Prelude_Fn, .Prelude_Static, .Prelude_Method, .Record_Field, .Tuple_Field:
		if node_ty != base.INVALID_TYPE {
			return sema.format_type_canonical(s, node_ty, out)
		}
		return false
	}
	unreachable()
}

@(private = "file")
format_decl_by_word :: proc(
	s: ^sema.Sema,
	word: string,
	offset_bytes: u32,
	out: ^base.Byte_Builder,
) -> bool {
	if len(word) == 0 {
		return false
	}
	for i := u32(1); i < s.fn_defs.count; i += 1 {
		fd := s.fn_defs.items[i]
		if !fd.is_imported && sema.get_sym_text(s, fd.name) == word {
			if offset_bytes >= fd.span.start_bytes && offset_bytes <= fd.span.end_bytes {
				return sema.format_fn_signature(s, fd.id, out)
			}
		}
	}
	for i := u32(1); i < s.locals.count; i += 1 {
		loc := s.locals.items[i]
		if sema.get_sym_text(s, loc.name) == word &&
		   offset_bytes >= loc.span.start_bytes && offset_bytes <= loc.span.end_bytes {
			return base.push_string(out, word) && base.push_string(out, " : ") &&
				sema.format_type_canonical(s, loc.type_id, out)
		}
	}
	for i := u32(1); i < s.fn_defs.count; i += 1 {
		fd := s.fn_defs.items[i]
		if !fd.is_imported && sema.get_sym_text(s, fd.name) == word {
			return sema.format_fn_signature(s, fd.id, out)
		}
	}
	for i := u32(1); i < s.type_defs.count; i += 1 {
		td := s.type_defs.items[i]
		if !td.is_builtin && sema.get_sym_text(s, td.name) == word {
			return format_type_def_summary(s, td.id, out)
		}
	}
	for i := u32(1); i < s.abil_defs.count; i += 1 {
		ad := s.abil_defs.items[i]
		if !ad.is_builtin && sema.get_sym_text(s, ad.name) == word {
			return base.push_string(out, "trait ") && base.push_string(out, word)
		}
	}
	for i := u32(1); i < s.eff_defs.count; i += 1 {
		ed := s.eff_defs.items[i]
		if !ed.is_builtin && sema.get_sym_text(s, ed.name) == word {
			return base.push_string(out, "effect ") && base.push_string(out, word)
		}
	}
	for i := u32(1); i < s.hdl_defs.count; i += 1 {
		hd := s.hdl_defs.items[i]
		if sema.get_sym_text(s, hd.name) == word {
			return format_handler_summary(s, hd.id, out)
		}
	}
	for i := u32(1); i < s.bind_defs.count; i += 1 {
		bd := s.bind_defs.items[i]
		if !bd.is_imported && sema.get_sym_text(s, bd.name) == word {
			return base.push_string(out, "val ") && base.push_string(out, word) &&
				base.push_string(out, " : ") && sema.format_type_canonical(s, bd.type_id, out)
		}
	}
	return false
}

@(private = "package")
lsp_query_hover :: proc(
	ws: ^incremental.Workspace,
	mod_idx: u32,
	offset_bytes: u32,
	comp: mem.Allocator,
	scratch: mem.Allocator,
	out_text: ^base.Byte_Builder,
) -> (base.Byte_Span, bool) {
	q: Lsp_Query_Ctx
	ok_a := lsp_query_analyze(ws, mod_idx, comp, scratch, &q)
	defer lsp_query_destroy(&q)
	word, word_span := extract_word_at(ws.modules[mod_idx].source, offset_bytes)
	if ok_a && q.has_sema {
		nid := find_tightest_node(&q, offset_bytes)
		if nid != base.INVALID_NODE {
			res := find_enclosing_callee_res(&q, nid)
			node_ty := q.s.node_types[u32(nid)] if int(u32(nid)) < len(q.s.node_types) else base.INVALID_TYPE
			if res.kind != .None && format_node_res_hover(&q.s, res, node_ty, out_text) {
				sp := word_span if word_span.end_bytes > word_span.start_bytes else
					ast.ast_get_span(&q.ast_mod, nid)
				return sp, true
			}
		}
		if format_decl_by_word(&q.s, word, offset_bytes, out_text) {
			return word_span, true
		}
		if nid != base.INVALID_NODE && int(u32(nid)) < len(q.s.node_types) &&
		   q.s.node_types[u32(nid)] != base.INVALID_TYPE {
			if sema.format_type_canonical(&q.s, q.s.node_types[u32(nid)], out_text) {
				return ast.ast_get_span(&q.ast_mod, nid), true
			}
		}
	}
	if len(word) > 0 {
		for ex in incremental.get_module_exports(ws, mod_idx) {
			if ex.name == word {
				return word_span, base.push_string(out_text, ex.sig_text)
			}
		}
	}
	return {}, false
}

@(private = "file")
resolve_type_or_eff_res_def :: proc(s: ^sema.Sema, res: sema.Node_Res) -> Lsp_Def_Target {
	switch res.kind {
	case .Type_Ref, .Distinct_Ctor, .Named_Record_Ctor:
		if res.id == 0 || res.id >= s.type_defs.count || s.type_defs.items[res.id].is_builtin {
			return {}
		}
		td := s.type_defs.items[res.id]
		return Lsp_Def_Target{true, td.origin_module, td.span, sema.get_sym_text(s, td.name)}
	case .Effect_Op:
		if res.id == 0 || res.id >= s.eff_defs.count || s.eff_defs.items[res.id].is_builtin {
			return {}
		}
		ed := s.eff_defs.items[res.id]
		return Lsp_Def_Target{true, ed.origin_module, ed.span, sema.get_sym_text(s, ed.name)}
	case .Handler_Ctor:
		if res.id == 0 || res.id >= s.hdl_defs.count {
			return {}
		}
		hd := s.hdl_defs.items[res.id]
		return Lsp_Def_Target{true, hd.origin_module, hd.span, sema.get_sym_text(s, hd.name)}
	case .Ability_Method:
		if res.id == 0 || res.id >= s.abil_defs.count || s.abil_defs.items[res.id].is_builtin {
			return {}
		}
		ad := s.abil_defs.items[res.id]
		return Lsp_Def_Target{true, ad.origin_module, ad.span, sema.get_sym_text(s, ad.name)}
	case .None, .Local, .Fn, .Bind, .Ctor, .Option_Some, .Option_None, .Prelude_Fn,
		.Prelude_Static, .Prelude_Method, .Record_Field, .Tuple_Field, .Nominal_Field,
		.Method_Fn, .Ufcs_Fn, .Import_Module:
		return {}
	}
	unreachable()
}

@(private = "file")
resolve_node_res_def :: proc(s: ^sema.Sema, res: sema.Node_Res) -> Lsp_Def_Target {
	switch res.kind {
	case .Fn, .Method_Fn, .Ufcs_Fn:
		if res.id == 0 || res.id >= s.fn_defs.count {
			return {}
		}
		fd := s.fn_defs.items[res.id]
		return Lsp_Def_Target{true, fd.origin_module, fd.span, sema.get_sym_text(s, fd.name)}
	case .Local:
		if res.id == 0 || res.id >= s.locals.count {
			return {}
		}
		loc := s.locals.items[res.id]
		return Lsp_Def_Target{true, s.module_id, loc.span, sema.get_sym_text(s, loc.name)}
	case .Bind:
		if res.id == 0 || res.id >= s.bind_defs.count {
			return {}
		}
		bd := s.bind_defs.items[res.id]
		return Lsp_Def_Target{true, bd.origin_module, bd.span, sema.get_sym_text(s, bd.name)}
	case .Ctor:
		if res.id == 0 || res.id >= s.ctor_defs.count {
			return {}
		}
		cd := s.ctor_defs.items[res.id]
		owner := s.type_defs.items[u32(cd.owner_type)]
		return Lsp_Def_Target{true, owner.origin_module, cd.span, sema.get_sym_text(s, cd.name)}
	case .Type_Ref, .Distinct_Ctor, .Named_Record_Ctor, .Effect_Op, .Handler_Ctor, .Ability_Method:
		return resolve_type_or_eff_res_def(s, res)
	case .Import_Module:
		if res.id >= s.imports.count {
			return {}
		}
		return Lsp_Def_Target{true, s.imports.items[res.id].module_id, {}, ""}
	case .Nominal_Field:
		if res.id == 0 || res.id >= s.type_defs.count {
			return {}
		}
		td := s.type_defs.items[res.id]
		return Lsp_Def_Target{true, td.origin_module, td.span, sema.get_sym_text(s, td.name)}
	case .None, .Option_Some, .Option_None, .Prelude_Fn, .Prelude_Static, .Prelude_Method,
		.Record_Field, .Tuple_Field:
		return {}
	}
	unreachable()
}

@(private = "file")
resolve_word_def :: proc(s: ^sema.Sema, word: string) -> Lsp_Def_Target {
	if len(word) == 0 {
		return {}
	}
	for i := u32(1); i < s.fn_defs.count; i += 1 {
		fd := s.fn_defs.items[i]
		if sema.get_sym_text(s, fd.name) == word {
			return Lsp_Def_Target{true, fd.origin_module, fd.span, word}
		}
	}
	for i := u32(1); i < s.type_defs.count; i += 1 {
		td := s.type_defs.items[i]
		if !td.is_builtin && sema.get_sym_text(s, td.name) == word {
			return Lsp_Def_Target{true, td.origin_module, td.span, word}
		}
	}
	for i := u32(1); i < s.abil_defs.count; i += 1 {
		ad := s.abil_defs.items[i]
		if !ad.is_builtin && sema.get_sym_text(s, ad.name) == word {
			return Lsp_Def_Target{true, ad.origin_module, ad.span, word}
		}
	}
	for i := u32(1); i < s.eff_defs.count; i += 1 {
		ed := s.eff_defs.items[i]
		if !ed.is_builtin && sema.get_sym_text(s, ed.name) == word {
			return Lsp_Def_Target{true, ed.origin_module, ed.span, word}
		}
	}
	for i := u32(1); i < s.hdl_defs.count; i += 1 {
		hd := s.hdl_defs.items[i]
		if sema.get_sym_text(s, hd.name) == word {
			return Lsp_Def_Target{true, hd.origin_module, hd.span, word}
		}
	}
	for i := u32(1); i < s.bind_defs.count; i += 1 {
		bd := s.bind_defs.items[i]
		if sema.get_sym_text(s, bd.name) == word {
			return Lsp_Def_Target{true, bd.origin_module, bd.span, word}
		}
	}
	for i := u32(1); i < s.ctor_defs.count; i += 1 {
		cd := s.ctor_defs.items[i]
		owner := s.type_defs.items[u32(cd.owner_type)]
		if !owner.is_builtin && sema.get_sym_text(s, cd.name) == word {
			return Lsp_Def_Target{true, owner.origin_module, cd.span, word}
		}
	}
	return {}
}

@(private = "package")
lsp_query_definition :: proc(
	ws: ^incremental.Workspace,
	mod_idx: u32,
	offset_bytes: u32,
	comp: mem.Allocator,
	scratch: mem.Allocator,
) -> Lsp_Def_Target {
	q: Lsp_Query_Ctx
	ok_a := lsp_query_analyze(ws, mod_idx, comp, scratch, &q)
	defer lsp_query_destroy(&q)
	if !ok_a || !q.has_sema {
		return {}
	}
	nid := find_tightest_node(&q, offset_bytes)
	if nid != base.INVALID_NODE {
		res := find_enclosing_callee_res(&q, nid)
		if res.kind != .None {
			tgt := resolve_node_res_def(&q.s, res)
			if tgt.found {
				return tgt
			}
		}
	}
	word, _ := extract_word_at(q.source, offset_bytes)
	return resolve_word_def(&q.s, word)
}

@(private = "file")
push_completion_unique :: proc(
	items: []Completion_Item,
	count: ^u32,
	prefix: string,
	label: string,
	kind: u32,
	detail: string,
) {
	if count^ >= u32(len(items)) || len(label) == 0 {
		return
	}
	if len(prefix) > 0 && !strings.has_prefix(label, prefix) {
		return
	}
	for i := u32(0); i < count^; i += 1 {
		if items[i].label == label {
			return
		}
	}
	items[count^] = Completion_Item{label = label, kind = kind, detail = detail}
	count^ += 1
}

@(private = "file")
collect_sema_completions :: proc(
	s: ^sema.Sema,
	prefix: string,
	items: []Completion_Item,
	count: ^u32,
	comp: mem.Allocator,
) {
	bb: base.Byte_Builder
	base.builder_init(&bb, comp)
	for i := u32(1); i < s.fn_defs.count; i += 1 {
		fd := s.fn_defs.items[i]
		if fd.is_imported || fd.is_method || fd.is_synth_default {
			continue
		}
		base.reset(&bb)
		_ = sema.format_fn_signature(s, fd.id, &bb)
		det, _ := srv_clone_str(comp, base.get_builder_string(&bb))
		push_completion_unique(items, count, prefix, sema.get_sym_text(s, fd.name), 3, det)
	}
	for i := u32(1); i < s.bind_defs.count; i += 1 {
		bd := s.bind_defs.items[i]
		if !bd.is_imported {
			push_completion_unique(items, count, prefix, sema.get_sym_text(s, bd.name), 6, "binding")
		}
	}
	for i := u32(1); i < s.type_defs.count; i += 1 {
		td := s.type_defs.items[i]
		if !td.is_builtin {
			push_completion_unique(items, count, prefix, sema.get_sym_text(s, td.name), 7, "type")
		}
	}
	for i := u32(1); i < s.eff_defs.count; i += 1 {
		ed := s.eff_defs.items[i]
		if !ed.is_builtin {
			push_completion_unique(items, count, prefix, sema.get_sym_text(s, ed.name), 8, "effect")
		}
	}
	for i := u32(1); i < s.hdl_defs.count; i += 1 {
		hd := s.hdl_defs.items[i]
		push_completion_unique(items, count, prefix, sema.get_sym_text(s, hd.name), 7, "handler")
	}
}

@(private = "file")
extract_prefix_and_dot_recv :: proc(
	source: string,
	offset_bytes: u32,
) -> (prefix: string, recv: string, has_dot: bool) {
	n, ok := base.int_to_u32(len(source))
	if !ok || n == 0 {
		return "", "", false
	}
	end := min(offset_bytes, n)
	start := end
	for start > 0 && lexer.is_ascii_ident_continue(source[start - 1]) {
		start -= 1
	}
	prefix = source[start:end]
	if start > 0 && source[start - 1] == '.' {
		r_end := start - 1
		r_start := r_end
		for r_start > 0 && lexer.is_ascii_ident_continue(source[r_start - 1]) {
			r_start -= 1
		}
		if r_end > r_start {
			return prefix, source[r_start:r_end], true
		}
	}
	return prefix, "", false
}

@(private = "file")
collect_dot_completions :: proc(
	s: ^sema.Sema,
	recv: string,
	prefix: string,
	items: []Completion_Item,
	count: ^u32,
) -> bool {
	for i := u32(1); i < s.eff_defs.count; i += 1 {
		ed := s.eff_defs.items[i]
		if sema.get_sym_text(s, ed.name) != recv {
			continue
		}
		for oi := u32(0); oi < u32(ed.ops_len); oi += 1 {
			op := s.eff_ops.items[ed.ops_start + oi]
			push_completion_unique(items, count, prefix, sema.get_sym_text(s, op.name), 3, "effect op")
		}
		return count^ > 0
	}
	for i := u32(1); i < s.type_defs.count; i += 1 {
		td := s.type_defs.items[i]
		if sema.get_sym_text(s, td.name) != recv {
			continue
		}
		for ci := u32(0); ci < u32(td.ctors_len); ci += 1 {
			cd := s.ctor_defs.items[td.ctors_start + ci]
			push_completion_unique(items, count, prefix, sema.get_sym_text(s, cd.name), 4, "constructor")
		}
		for fi := u32(1); fi < s.fn_defs.count; fi += 1 {
			fd := s.fn_defs.items[fi]
			if fd.recv_type_name == td.name {
				push_completion_unique(items, count, prefix, sema.get_sym_text(s, fd.name), 2, "method")
			}
		}
		return count^ > 0
	}
	return false
}

@(private = "package")
lsp_query_completion_json :: proc(
	ws: ^incremental.Workspace,
	mod_idx: u32,
	offset_bytes: u32,
	comp: mem.Allocator,
	scratch: mem.Allocator,
	out: ^base.Byte_Builder,
) -> bool {
	items: [MAX_COMPLETION_ITEMS]Completion_Item
	count: u32 = 0
	prefix, recv, has_dot := extract_prefix_and_dot_recv(ws.modules[mod_idx].source, offset_bytes)
	q: Lsp_Query_Ctx
	ok_a := lsp_query_analyze(ws, mod_idx, comp, scratch, &q)
	defer lsp_query_destroy(&q)
	dot_matched := false
	if has_dot && ok_a && q.has_sema {
		dot_matched = collect_dot_completions(&q.s, recv, prefix, items[:], &count)
	}
	if !dot_matched {
		if ok_a && q.has_sema {
			collect_sema_completions(&q.s, prefix, items[:], &count, comp)
		} else {
			for ex in incremental.get_module_exports(ws, mod_idx) {
				push_completion_unique(items[:], &count, prefix, ex.name, 3, ex.sig_text)
			}
		}
		for fn_name in EXP_PRELUDE_FNS {
			push_completion_unique(items[:], &count, prefix, fn_name, 3, "prelude")
		}
		for ty_name in EXP_PRELUDE_TYPES {
			push_completion_unique(items[:], &count, prefix, ty_name, 7, "prelude type")
		}
		for kw in EXP_KEYWORDS {
			push_completion_unique(items[:], &count, prefix, kw, 14, "keyword")
		}
	}
	ok := base.push_string(out, "{\"isIncomplete\":false,\"items\":[")
	for i := u32(0); i < count; i += 1 {
		if i > 0 {
			ok = ok && base.push_byte(out, ',')
		}
		it := items[i]
		ok = ok && base.push_string(out, "{\"label\":") && base.push_json_string(out, it.label)
		ok = ok && base.push_string(out, ",\"kind\":") && base.push_u64(out, u64(it.kind))
		if len(it.detail) > 0 {
			ok = ok && base.push_string(out, ",\"detail\":") && base.push_json_string(out, it.detail)
		}
		ok = ok && base.push_byte(out, '}')
	}
	return ok && base.push_string(out, "]}")
}
