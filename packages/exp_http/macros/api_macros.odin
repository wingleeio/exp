package api_macros

import "core:strconv"
import "core:strings"
import m "exp_sdk:exp_macro"

@(export, link_name = "api_group")
entry_api_group :: proc "contextless" (req_ptr, req_len, out_len_ptr: u32) -> u32 {
	return m.wasm_dispatch_entry(req_ptr, req_len, out_len_ptr, handle_api_group)
}

@(export, link_name = "api_server")
entry_api_server :: proc "contextless" (req_ptr, req_len, out_len_ptr: u32) -> u32 {
	return m.wasm_dispatch_entry(req_ptr, req_len, out_len_ptr, handle_api_server)
}

@(export, link_name = "api_validate_module")
entry_api_validate_module :: proc "contextless" (req_ptr, req_len, out_len_ptr: u32) -> u32 {
	return m.wasm_dispatch_entry(req_ptr, req_len, out_len_ptr, handle_api_validate_module)
}

// ============================================================================
// Attribute & Path Parsing Helpers
// ============================================================================

@(private = "package")
Route_Attr_Info :: struct {
	found:       bool,
	method:      string, // "GET", "POST", "PUT", "PATCH", "DELETE"
	path:        string,
	has_status:  bool,
	status:      i64,
	status_span: m.Span,
	span:        m.Span,
	raw_src:     string,
}

@(private = "file")
Error_Status_Map :: struct {
	variant: string,
	status:  i64,
	span:    m.Span,
}

@(private = "file")
Fail_Ref :: struct {
	type_name:  string,
	restricted: []string,
	span:       m.Span,
}

@(private = "package")
Effect_Op_View :: struct {
	ref:          m.Node_Ref,
	name:         string,
	ret_type:     m.Node_Ref,
	eff_row:      m.Node_Ref,
	params:       []m.Param_View,
	member_attrs: []m.Member_Attr,
	span:         m.Span,
}

@(private = "package")
Effect_Decl_View :: struct {
	ref:         m.Node_Ref,
	name:        string,
	is_exported: bool,
	attrs:       []m.Node_Ref,
	ops:         []Effect_Op_View,
	span:        m.Span,
}

@(private = "package")
parse_effect_decl :: proc(ctx: ^m.Context, ref: m.Node_Ref) -> (Effect_Decl_View, bool) {
	if !m.ast_valid(ctx, ref) || m.ast_kind(ctx, ref) != .Effect_Decl {
		return {}, false
	}
	n := m.ast_get(ctx, ref)
	ch := m.ast_children(ctx, ref)
	attr_cnt := n.aux_u32 & 0xFF
	tp_cnt := (n.aux_u32 >> 8) & 0xFF
	op_cnt := (n.aux_u32 >> 16) & 0xFF
	view := Effect_Decl_View{
		ref         = ref,
		name        = n.text,
		is_exported = (n.flags & m.NODE_FLAG_EXPORTED) != 0,
		span        = n.span,
	}
	off := u32(0)
	if off + attr_cnt <= u32(len(ch)) {
		view.attrs = ch[off : off + attr_cnt]
		off += attr_cnt
	}
	off += tp_cnt
	ops := make([dynamic]Effect_Op_View, ctx.arena)
	for i := u32(0); i < op_cnt && off < u32(len(ch)); i += 1 {
		op_ref := ch[off]
		off += 1
		if !m.ast_valid(ctx, op_ref) || m.ast_kind(ctx, op_ref) != .Fn_Sig {
			continue
		}
		on := m.ast_get(ctx, op_ref)
		och := m.ast_children(ctx, op_ref)
		ret_ty := och[0] if len(och) >= 1 else m.INVALID_NODE_REF
		eff_rw := och[1] if len(och) >= 2 else m.INVALID_NODE_REF
		otp_cnt := on.aux_u32 & 0xFF
		oparam_cnt := (on.aux_u32 >> 8) & 0xFF
		poff := u32(2) + otp_cnt
		params := make([dynamic]m.Param_View, ctx.arena)
		for pi := u32(0); pi < oparam_cnt && poff < u32(len(och)); pi += 1 {
			pr := och[poff]
			poff += 1
			if m.ast_valid(ctx, pr) {
				pn := m.ast_get(ctx, pr)
				pch := m.ast_children(ctx, pr)
				pty := pch[0] if len(pch) >= 1 else m.INVALID_NODE_REF
				append(&params, m.Param_View{
					ref      = pr,
					name     = pn.text,
					type_ref = pty,
					span     = pn.span,
				})
			}
		}
		append(&ops, Effect_Op_View{
			ref          = op_ref,
			name         = on.text,
			ret_type     = ret_ty,
			eff_row      = eff_rw,
			params       = params[:],
			member_attrs = m.ast_member_attrs(ctx, op_ref),
			span         = on.span,
		})
	}
	view.ops = ops[:]
	return view, true
}

@(private = "file")
unescape_exp_str :: proc(raw: string, alloc := context.allocator) -> string {
	out := make([dynamic]u8, 0, len(raw), alloc)
	i := 0
	for i < len(raw) {
		if raw[i] == '\\' && i + 1 < len(raw) {
			nxt := raw[i + 1]
			if nxt == '{' || nxt == '}' || nxt == '"' || nxt == '\\' || nxt == '$' {
				append(&out, nxt)
				i += 2
				continue
			} else if nxt == 'n' {
				append(&out, '\n')
				i += 2
				continue
			} else if nxt == 't' {
				append(&out, '\t')
				i += 2
				continue
			}
		}
		append(&out, raw[i])
		i += 1
	}
	return string(out[:])
}

@(private = "package")
extract_first_quoted :: proc(ctx: ^m.Context, raw: string) -> (string, bool) {
	// Support triple-single-quote raw strings '''...''' or normal "..."
	if idx := strings.index(raw, "'''"); idx >= 0 {
		rest := raw[idx + 3:]
		if end_i := strings.index(rest, "'''"); end_i >= 0 {
			s, _ := strings.clone(rest[:end_i], ctx.arena)
			return s, true
		}
	}
	i := 0
	for i < len(raw) && raw[i] != '"' {
		i += 1
	}
	if i >= len(raw) {
		return "", false
	}
	i += 1
	start := i
	for i < len(raw) {
		if raw[i] == '\\' && i + 1 < len(raw) {
			i += 2
			continue
		}
		if raw[i] == '"' {
			return unescape_exp_str(raw[start:i], ctx.arena), true
		}
		i += 1
	}
	return "", false
}

@(private = "package")
extract_named_quoted :: proc(ctx: ^m.Context, raw: string, key: string) -> (string, bool) {
	needle := strings.concatenate({key, ":"}, ctx.arena)
	idx := strings.index(raw, needle)
	if idx < 0 {
		return "", false
	}
	return extract_first_quoted(ctx, raw[idx + len(needle):])
}

@(private = "package")
extract_named_int_with_span :: proc(
	ctx: ^m.Context,
	raw: string,
	base_span: m.Span,
	key: string,
) -> (val: i64, val_span: m.Span, ok: bool) {
	needle := strings.concatenate({key, ":"}, ctx.arena)
	idx := strings.index(raw, needle)
	if idx < 0 {
		return 0, base_span, false
	}
	pos := idx + len(needle)
	for pos < len(raw) && (raw[pos] == ' ' || raw[pos] == '\t' || raw[pos] == '\n' || raw[pos] == '\r') {
		pos += 1
	}
	start_off := pos
	if pos < len(raw) && raw[pos] == '-' {
		pos += 1
	}
	digits_start := pos
	for pos < len(raw) && raw[pos] >= '0' && raw[pos] <= '9' {
		pos += 1
	}
	if pos == digits_start {
		return 0, base_span, false
	}
	v, pok := strconv.parse_i64_of_base(raw[start_off:pos], 10)
	if !pok {
		return 0, base_span, false
	}
	sp := m.Span{
		start = base_span.start + u32(start_off),
		end   = base_span.start + u32(pos),
	}
	return v, sp, true
}

@(private = "package")
extract_named_int :: proc(ctx: ^m.Context, raw: string, key: string) -> (i64, bool) {
	v, _, ok := extract_named_int_with_span(ctx, raw, {}, key)
	return v, ok
}

@(private = "package")
parse_leading_int :: proc(s: string) -> (i64, bool) {
	i := 0
	if i < len(s) && s[i] == '-' {
		i += 1
	}
	start_digits := i
	for i < len(s) && s[i] >= '0' && s[i] <= '9' {
		i += 1
	}
	if i == start_digits {
		return 0, false
	}
	v, ok := strconv.parse_i64_of_base(s[:i], 10)
	return v, ok
}

@(private = "package")
extract_first_int :: proc(raw: string) -> (i64, bool) {
	// Skip attr name up to '('
	p := strings.index_byte(raw, '(')
	if p < 0 {
		return 0, false
	}
	rest := raw[p + 1:]
	for i := 0; i < len(rest); i += 1 {
		c := rest[i]
		if c == '-' || (c >= '0' && c <= '9') {
			return parse_leading_int(rest[i:])
		}
	}
	return 0, false
}

@(private = "package")
attr_short_name :: proc(name: string) -> string {
	dot := strings.last_index_byte(name, '.')
	if dot >= 0 && dot + 1 < len(name) {
		return name[dot + 1:]
	}
	return name
}

@(private = "package")
method_from_attr_name :: proc(name: string) -> (string, bool) {
	short := attr_short_name(name)
	if short == "get" {
		return "GET", true
	}
	if short == "post" {
		return "POST", true
	}
	if short == "put" {
		return "PUT", true
	}
	if short == "patch" {
		return "PATCH", true
	}
	if short == "delete" {
		return "DELETE", true
	}
	return "", false
}

@(private = "package")
method_exp_ctor :: proc(method: string) -> string {
	if method == "GET" {
		return "exp_http_rt.Method.Get"
	}
	if method == "POST" {
		return "exp_http_rt.Method.Post"
	}
	if method == "PUT" {
		return "exp_http_rt.Method.Put"
	}
	if method == "PATCH" {
		return "exp_http_rt.Method.Patch"
	}
	return "exp_http_rt.Method.Delete"
}

@(private = "package")
parse_route_member_attr :: proc(ctx: ^m.Context, ma: m.Member_Attr) -> Route_Attr_Info {
	meth, ok := method_from_attr_name(ma.attr_name)
	if !ok {
		return {}
	}
	path, pok := extract_named_quoted(ctx, ma.args_src, "path")
	if !pok {
		path, _ = extract_first_quoted(ctx, ma.args_src)
	}
	status, st_span, sok := extract_named_int_with_span(ctx, ma.args_src, ma.span, "status")
	return Route_Attr_Info{
		found       = true,
		method      = meth,
		path        = path,
		has_status  = sok,
		status      = status,
		status_span = st_span,
		span        = ma.span,
		raw_src     = ma.args_src,
	}
}

@(private = "file")
parse_route_ast_attr :: proc(ctx: ^m.Context, attr_ref: m.Node_Ref) -> Route_Attr_Info {
	if !m.ast_valid(ctx, attr_ref) || m.ast_kind(ctx, attr_ref) != .Attr {
		return {}
	}
	an := m.ast_get(ctx, attr_ref)
	meth, ok := method_from_attr_name(an.text)
	if !ok {
		return {}
	}
	info := Route_Attr_Info{
		found  = true,
		method = meth,
		span   = an.span,
	}
	ch := m.ast_children(ctx, attr_ref)
	for arg in ch {
		ak := m.ast_kind(ctx, arg)
		if ak == .Named_Arg {
			kname := m.ast_text(ctx, arg)
			ach := m.ast_children(ctx, arg)
			if len(ach) == 0 {
				continue
			}
			if kname == "path" {
				if sv, sok := m.ast_lit_string(ctx, ach[0]); sok {
					info.path = sv
				}
			} else if kname == "status" {
				if iv, iok := m.ast_lit_int(ctx, ach[0]); iok {
					info.has_status = true
					info.status = iv
					info.status_span = m.ast_span(ctx, ach[0])
				}
			}
		} else if len(info.path) == 0 {
			if sv, sok := m.ast_lit_string(ctx, arg); sok {
				info.path = sv
			}
		} else if !info.has_status {
			if iv, iok := m.ast_lit_int(ctx, arg); iok {
				info.has_status = true
				info.status = iv
				info.status_span = m.ast_span(ctx, arg)
			}
		}
	}
	return info
}

@(private = "file")
extract_group_prefix :: proc(ctx: ^m.Context, attrs: []m.Node_Ref) -> (prefix: string, has_group: bool, group_auth: bool) {
	for a in attrs {
		if !m.ast_valid(ctx, a) || m.ast_kind(ctx, a) != .Attr {
			continue
		}
		short := attr_short_name(m.ast_text(ctx, a))
		if short == "group" || short == "server" {
			has_group = true
			ch := m.ast_children(ctx, a)
			for arg in ch {
				if m.ast_kind(ctx, arg) == .Named_Arg && m.ast_text(ctx, arg) == "prefix" {
					ach := m.ast_children(ctx, arg)
					if len(ach) > 0 {
						if sv, sok := m.ast_lit_string(ctx, ach[0]); sok {
							prefix = sv
						}
					}
				} else if len(prefix) == 0 {
					if sv, sok := m.ast_lit_string(ctx, arg); sok {
						prefix = sv
					}
				}
			}
		} else if short == "auth" {
			group_auth = true
		}
	}
	return prefix, has_group, group_auth
}

@(private = "package")
join_and_normalize_path :: proc(ctx: ^m.Context, prefix: string, path: string) -> (joined: string, normalized: string) {
	segs := make([dynamic]string, ctx.arena)
	norm := make([dynamic]string, ctx.arena)
	for raw in ([2]string{prefix, path}) {
		s := strings.trim_space(raw)
		if q := strings.index_byte(s, '?'); q >= 0 {
			s = s[:q]
		}
		parts := strings.split(s, "/", ctx.arena)
		for p in parts {
			if len(p) == 0 {
				continue
			}
			append(&segs, p)
			if len(p) >= 3 && p[0] == '{' && p[len(p) - 1] == '}' {
				inner := p[1 : len(p) - 1]
				if len(inner) > 1 && inner[0] == '*' {
					append(&norm, "{*}")
				} else {
					append(&norm, "{}")
				}
			} else if len(p) >= 2 && p[0] == ':' {
				append(&norm, "{}")
			} else if len(p) >= 2 && p[0] == '*' {
				append(&norm, "{*}")
			} else {
				append(&norm, p)
			}
		}
	}
	if len(segs) == 0 {
		return "/", "/"
	}
	j := strings.concatenate({"/", strings.join(segs[:], "/", ctx.arena)}, ctx.arena)
	n := strings.concatenate({"/", strings.join(norm[:], "/", ctx.arena)}, ctx.arena)
	return j, n
}

@(private = "package")
extract_path_params :: proc(ctx: ^m.Context, path: string) -> []string {
	out := make([dynamic]string, ctx.arena)
	for seg in parse_path_segments(ctx, path) {
		if seg.kind == .Param || seg.kind == .Wildcard {
			copied, _ := strings.clone(seg.text, ctx.arena)
			append(&out, copied)
		}
	}
	return out[:]
}

@(private = "package")
slice_contains_str :: proc(xs: []string, needle: string) -> bool {
	for x in xs {
		if x == needle {
			return true
		}
	}
	return false
}

// ============================================================================
// Fail<ErrType> Extraction from Effect Row AST
// ============================================================================

@(private = "package")
type_ref_full_name :: proc(ctx: ^m.Context, ref: m.Node_Ref) -> string {
	if !m.ast_valid(ctx, ref) {
		return ""
	}
	src := strings.trim_space(m.ast_node_source(ctx, ref))
	if len(src) > 0 && len(src) < 128 && !strings.contains_any(src, " \n\r\t{") {
		if lt := strings.index_byte(src, '<'); lt >= 0 {
			return src[:lt]
		}
		if lb := strings.index_byte(src, '['); lb >= 0 {
			return src[:lb]
		}
		return src
	}
	return m.ast_type_name(ctx, ref)
}

@(private = "file")
collect_fail_refs_walk :: proc(ctx: ^m.Context, ref: m.Node_Ref, ud: rawptr) {
	out := (^[dynamic]Fail_Ref)(ud)
	if !m.ast_valid(ctx, ref) {
		return
	}
	k := m.ast_kind(ctx, ref)
	if k != .Ty_Named {
		return
	}
	ch := m.ast_children(ctx, ref)
	if len(ch) < 2 {
		return
	}
	head := m.ast_type_name(ctx, ch[0])
	if head != "Fail" {
		return
	}
	arg := ch[1]
	ak := m.ast_kind(ctx, arg)
	if ak == .Ty_Fail_Set {
		fch := m.ast_children(ctx, arg)
		if len(fch) >= 1 {
			tname := type_ref_full_name(ctx, fch[0])
			ctors := make([dynamic]string, ctx.arena)
			for ci := 1; ci < len(fch); ci += 1 {
				cn := m.ast_type_name(ctx, fch[ci])
				if len(cn) > 0 {
					append(&ctors, cn)
				}
			}
			append(out, Fail_Ref{
				type_name  = tname,
				restricted = ctors[:],
				span       = m.ast_span(ctx, arg),
			})
		}
	} else {
		tname := type_ref_full_name(ctx, arg)
		if len(tname) > 0 {
			append(out, Fail_Ref{
				type_name = tname,
				span      = m.ast_span(ctx, arg),
			})
		}
	}
}

@(private = "file")
extract_fail_refs :: proc(ctx: ^m.Context, eff_row: m.Node_Ref) -> []Fail_Ref {
	if !m.ast_valid(ctx, eff_row) {
		return nil
	}
	out := make([dynamic]Fail_Ref, ctx.arena)
	m.ast_walk(ctx, eff_row, collect_fail_refs_walk, &out)
	return out[:]
}

// ============================================================================
// #api.group & #api.server (Syntax Phase: Generate GroupSpec Helpers)
// ============================================================================

@(private = "file")
handle_api_group :: proc(ctx: ^m.Context) {
	if ctx.phase != .Syntax {
		return
	}
	ev, ok := parse_effect_decl(ctx, ctx.target_node)
	if !ok {
		if sv, sok := m.ast_struct_decl(ctx, ctx.target_node); sok {
			_ = sv
			return
		}
		m.emit_error(
			ctx,
			"api/invalid-target",
			ctx.call_span,
			"#api.group can only be applied to effect or struct declarations",
		)
		return
	}
	prefix, _, group_auth := extract_group_prefix(ctx, ev.attrs)
	if len(prefix) == 0 {
		p, pok := extract_named_quoted(ctx, ctx.invoke_args_src, "prefix")
		if pok {
			prefix = p
		} else if p2, p2ok := extract_first_quoted(ctx, ctx.invoke_args_src); p2ok {
			prefix = p2
		}
	}

	m.add_hygienic_import(ctx, "exp_http_rt", "exp/http")
	m.add_hygienic_import(ctx, "exp_api_rt", "exp/http/api")

	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, 1024)
	if ev.is_exported {
		m.cb_str(&cb, "export ")
	}
	m.cb_str(&cb, "fn ")
	m.cb_str(&cb, ev.name)
	m.cb_line(&cb, "_spec() -> exp_api_rt.GroupSpec")
	m.cb_line(&cb, "    exp_api_rt.GroupSpec {")
	m.cb_str(&cb, "        name: ")
	m.cb_quoted(&cb, ev.name)
	m.cb_line(&cb, ",")
	m.cb_str(&cb, "        prefix: ")
	m.cb_quoted(&cb, prefix)
	m.cb_line(&cb, ",")
	m.cb_str(&cb, "        requiresAuth: ")
	m.cb_line(&cb, "true," if group_auth else "false,")
	m.cb_line(&cb, "        endpoints: [")

	for op in ev.ops {
		rinfo: Route_Attr_Info
		op_auth := group_auth
		scopes := make([dynamic]string, ctx.arena)
		is_non_idem := false
		explicit_idem := false
		op_err_specs := make([dynamic]Error_Status_Map, ctx.arena)

		for ma in op.member_attrs {
			if !rinfo.found {
				cand := parse_route_member_attr(ctx, ma)
				if cand.found {
					rinfo = cand
					continue
				}
			}
			short := attr_short_name(ma.attr_name)
			if short == "auth" {
				op_auth = true
				if sc, scok := extract_named_quoted(ctx, ma.args_src, "scope"); scok && len(sc) > 0 {
					append(&scopes, sc)
				} else if sc2, sc2ok := extract_first_quoted(ctx, ma.args_src); sc2ok && len(sc2) > 0 {
					append(&scopes, sc2)
				}
			} else if short == "non_idempotent" {
				is_non_idem = true
			} else if short == "idempotent" {
				explicit_idem = true
			} else if short == "error_status" {
				vname, vok := extract_named_quoted(ctx, ma.args_src, "variant")
				if !vok {
					vname, vok = extract_first_quoted(ctx, ma.args_src)
				}
				st, stok := extract_named_int(ctx, ma.args_src, "status")
				if vok && stok {
					append(&op_err_specs, Error_Status_Map{variant = vname, status = st, span = ma.span})
				}
			}
		}
		if !rinfo.found {
			continue
		}
		status_code := rinfo.status if rinfo.has_status else i64(200)
		idem_val := "exp_http_rt.RetrySafety.Idempotent"
		if is_non_idem || (!explicit_idem && (rinfo.method == "POST" || rinfo.method == "PATCH")) {
			idem_val = "exp_http_rt.RetrySafety.NonIdempotent"
		}
		path_params := extract_path_params(ctx, rinfo.path)
		ret_name := m.ast_type_name(ctx, op.ret_type)
		if len(ret_name) == 0 {
			ret_name = "Unit"
		}
		req_type := ""
		for p in op.params {
			if !slice_contains_str(path_params, p.name) {
				req_type = m.ast_type_name(ctx, p.type_ref)
			}
		}

		m.cb_line(&cb, "            exp_api_rt.EndpointSpec {")
		m.cb_str(&cb, "                name: ")
		m.cb_quoted(&cb, op.name)
		m.cb_line(&cb, ",")
		m.cb_str(&cb, "                method: ")
		m.cb_str(&cb, method_exp_ctor(rinfo.method))
		m.cb_line(&cb, ",")
		m.cb_str(&cb, "                path: ")
		m.cb_quoted(&cb, rinfo.path)
		m.cb_line(&cb, ",")
		m.cb_str(&cb, "                successStatus: ")
		m.cb_i64(&cb, status_code)
		m.cb_line(&cb, ",")
		m.cb_str(&cb, "                idempotency: ")
		m.cb_str(&cb, idem_val)
		m.cb_line(&cb, ",")
		m.cb_str(&cb, "                requiresAuth: ")
		m.cb_line(&cb, "true," if op_auth else "false,")
		m.cb_str(&cb, "                requiredScopes: [")
		for sc, si in scopes {
			if si > 0 {
				m.cb_str(&cb, ", ")
			}
			m.cb_quoted(&cb, sc)
		}
		m.cb_line(&cb, "],")
		m.cb_str(&cb, "                params: [")
		for pp, pi in path_params {
			if pi > 0 {
				m.cb_str(&cb, ", ")
			}
			ptype := "String"
			for p in op.params {
				if p.name == pp {
					tn := m.ast_type_name(ctx, p.type_ref)
					if len(tn) > 0 {
						ptype = tn
					}
				}
			}
			m.cb_str(&cb, "exp_api_rt.ParamSchema { name: ")
			m.cb_quoted(&cb, pp)
			m.cb_str(&cb, ", location: \"path\", typeName: ")
			m.cb_quoted(&cb, ptype)
			m.cb_str(&cb, " }")
		}
		m.cb_line(&cb, "],")
		if len(req_type) > 0 {
			m.cb_str(&cb, "                requestType: Some(")
			m.cb_quoted(&cb, req_type)
			m.cb_line(&cb, "),")
		}
		m.cb_str(&cb, "                responseType: ")
		m.cb_quoted(&cb, ret_name)
		m.cb_line(&cb, ",")
		m.cb_str(&cb, "                errors: [")
		for es, ei in op_err_specs {
			if ei > 0 {
				m.cb_str(&cb, ", ")
			}
			m.cb_str(&cb, "exp_api_rt.ErrorStatusSpec { variantName: ")
			m.cb_quoted(&cb, es.variant)
			m.cb_str(&cb, ", status: ")
			m.cb_i64(&cb, es.status)
			m.cb_str(&cb, ", code: ")
			m.cb_quoted(&cb, es.variant)
			m.cb_str(&cb, " }")
		}
		m.cb_line(&cb, "],")
		m.cb_line(&cb, "            },")
	}

	m.cb_line(&cb, "        ],")
	m.cb_line(&cb, "    }")
	m.cb_line(&cb, "end")
	m.append_decl(ctx, m.cb_string(&cb))
}

@(private = "file")
handle_api_server :: proc(ctx: ^m.Context) {
	if ctx.phase != .Syntax {
		return
	}
	if _, ok := parse_effect_decl(ctx, ctx.target_node); ok {
		handle_api_group(ctx)
	}
}

// ============================================================================
// Module-Wide Compile-Time & Live LSP Validator (validate_module)
// Checks:
//   - api/param-mismatch
//   - api/duplicate-route
//   - api/invalid-status
//   - api/missing-error-status
// ============================================================================

@(private = "file")
Local_Enum_Info :: struct {
	name:            string,
	ctors:           []string,
	mapped_variants: []string,
	span:            m.Span,
}

@(private = "file")
collect_local_enums :: proc(ctx: ^m.Context) -> []Local_Enum_Info {
	out := make([dynamic]Local_Enum_Info, ctx.arena)
	for td_ref in m.ast_find_all_kind(ctx, .Type_Decl) {
		ev, ok := m.ast_enum_decl(ctx, td_ref)
		if !ok {
			continue
		}
		ctors := make([dynamic]string, ctx.arena)
		mapped := make([dynamic]string, ctx.arena)

		// Enum-level #api.error_status(variant: "...", status: N) or #api.status(N)
		enum_default_status := false
		for a in ev.attrs {
			if !m.ast_valid(ctx, a) || m.ast_kind(ctx, a) != .Attr {
				continue
			}
			short := attr_short_name(m.ast_text(ctx, a))
			if short == "status" {
				ch := m.ast_children(ctx, a)
				for arg in ch {
					val_ref := arg
					if m.ast_kind(ctx, arg) == .Named_Arg {
						ach := m.ast_children(ctx, arg)
						if len(ach) > 0 {
							val_ref = ach[0]
						}
					}
					if iv, iok := m.ast_lit_int(ctx, val_ref); iok {
						validate_status_range(ctx, iv, m.ast_span(ctx, val_ref))
						enum_default_status = true
					}
				}
			} else if short == "error_status" {
				vname := ""
				ch := m.ast_children(ctx, a)
				for arg in ch {
					if m.ast_kind(ctx, arg) == .Named_Arg {
						k := m.ast_text(ctx, arg)
						ach := m.ast_children(ctx, arg)
						if len(ach) == 0 {
							continue
						}
						if k == "variant" {
							if sv, sok := m.ast_lit_string(ctx, ach[0]); sok {
								vname = sv
							}
						} else if k == "status" {
							if iv, iok := m.ast_lit_int(ctx, ach[0]); iok {
								validate_status_range(ctx, iv, m.ast_span(ctx, ach[0]))
							}
						}
					} else if len(vname) == 0 {
						if sv, sok := m.ast_lit_string(ctx, arg); sok {
							vname = sv
						}
					} else if iv, iok := m.ast_lit_int(ctx, arg); iok {
						validate_status_range(ctx, iv, m.ast_span(ctx, arg))
					}
				}
				if len(vname) > 0 {
					append(&mapped, vname)
				}
			}
		}

		for c in ev.ctors {
			append(&ctors, c.name)
			if enum_default_status {
				append(&mapped, c.name)
			}
			for ma in c.member_attrs {
				short := attr_short_name(ma.attr_name)
				if short == "status" {
					code, cok := extract_named_int(ctx, ma.args_src, "code")
					if !cok {
						code, cok = extract_first_int(ma.args_src)
					}
					if cok {
						validate_status_range(ctx, code, ma.span)
					}
					append(&mapped, c.name)
				}
			}
		}
		append(&out, Local_Enum_Info{
			name            = ev.name,
			ctors           = ctors[:],
			mapped_variants = mapped[:],
			span            = ev.span,
		})
	}
	return out[:]
}

@(private = "package")
validate_status_range :: proc(ctx: ^m.Context, status: i64, sp: m.Span) {
	if status < 100 || status > 599 {
		tmp: [32]u8
		s_str := strconv.write_int(tmp[:], status, 10)
		msg := strings.concatenate(
			{"HTTP status code ", s_str, " is out of valid range 100..=599"},
			ctx.arena,
		)
		m.emit_error(
			ctx,
			"api/invalid-status",
			sp,
			msg,
			m.Fix_Edit{span = sp, replacement = "200"},
		)
	}
}

@(private = "file")
validate_op_params :: proc(
	ctx: ^m.Context,
	op_name: string,
	rinfo: Route_Attr_Info,
	params: []m.Param_View,
) {
	path_params := extract_path_params(ctx, rinfo.path)
	param_names := make([dynamic]string, 0, len(params), ctx.arena)
	for p in params {
		append(&param_names, p.name)
	}
	// 1. Every {param} in path template must match an operation parameter
	for pp in path_params {
		if !slice_contains_str(param_names[:], pp) {
			msg := strings.concatenate(
				{
					"path template parameter '{",
					pp,
					"}' does not match any parameter of operation '",
					op_name,
					"'",
				},
				ctx.arena,
			)
			m.emit_error(ctx, "api/param-mismatch", rinfo.span, msg)
		}
	}
	// 2. Unused non-body parameters on GET/DELETE, or >1 unbound params on POST/PUT/PATCH
	unbound := make([dynamic]m.Param_View, ctx.arena)
	for p in params {
		if !slice_contains_str(path_params, p.name) {
			if p.name == "query" || p.name == "headers" {
				continue
			}
			append(&unbound, p)
		}
	}
	if rinfo.method == "GET" || rinfo.method == "DELETE" {
		for p in unbound {
			msg := strings.concatenate(
				{
					"parameter '",
					p.name,
					"' of ",
					rinfo.method,
					" operation '",
					op_name,
					"' is not referenced in path template '",
					rinfo.path,
					"'",
				},
				ctx.arena,
			)
			m.emit_error(ctx, "api/param-mismatch", p.span, msg)
		}
	} else if len(unbound) > 1 {
		for ui := 1; ui < len(unbound); ui += 1 {
			p := unbound[ui]
			msg := strings.concatenate(
				{
					"parameter '",
					p.name,
					"' of ",
					rinfo.method,
					" operation '",
					op_name,
					"' is neither a path parameter nor the single request body",
				},
				ctx.arena,
			)
			m.emit_error(ctx, "api/param-mismatch", p.span, msg)
		}
	}
}

@(private = "file")
validate_op_error_statuses :: proc(
	ctx: ^m.Context,
	op_name: string,
	eff_row: m.Node_Ref,
	op_mapped: []string,
	local_enums: []Local_Enum_Info,
) {
	fails := extract_fail_refs(ctx, eff_row)
	for fr in fails {
		if len(fr.type_name) == 0 || fr.type_name == "TransportError" || fr.type_name == "AuthError" {
			continue
		}
		// Check via sema_type_info first!
		ti, has_ti := m.sema_type_info(ctx, fr.type_name)
		if has_ti && ti.kind != "enum" {
			continue
		}
		// Collect type-level AND ctor-level status mappings from sema_type_info (works cross-module!)
		ti_default_status := false
		ti_mapped := make([dynamic]string, ctx.arena)
		if has_ti {
			for a in ti.attrs {
				short := attr_short_name(a.name)
				if short == "status" || short == "httpStatus" {
					ti_default_status = true
				} else if short == "error_status" {
					if vn, vok := extract_named_quoted(ctx, a.raw_args, "variant"); vok {
						append(&ti_mapped, vn)
					} else if vn2, v2ok := extract_first_quoted(ctx, a.raw_args); v2ok {
						append(&ti_mapped, vn2)
					}
				}
			}
			for c in ti.ctors {
				if st, ok := extract_http_status_from_attrs(ctx, c.attrs); ok {
					validate_status_range(ctx, st, fr.span)
					append(&ti_mapped, c.name)
				}
			}
		}

		// Match against local enum declaration for per-variant checks
		base_name := attr_short_name(fr.type_name)
		found_local := false
		for le in local_enums {
			if le.name != base_name {
				continue
			}
			found_local = true
			to_check := fr.restricted if len(fr.restricted) > 0 else le.ctors
			for ctor in to_check {
				is_mapped := ti_default_status ||
					slice_contains_str(le.mapped_variants, ctor) ||
					slice_contains_str(ti_mapped[:], ctor) ||
					slice_contains_str(op_mapped, ctor)
				if !is_mapped {
					msg := strings.concatenate(
						{
							"error variant '",
							le.name,
							".",
							ctor,
							"' raised by '",
							op_name,
							"' has no HTTP status mapping (add #api.status(code) or #api.error_status)",
						},
						ctx.arena,
					)
					m.emit_error(ctx, "api/missing-error-status", fr.span, msg)
				}
			}
			break
		}

		// Imported enum with restricted variants or no type-level mapping via sema_type_info
		if !found_local && has_ti && ti.kind == "enum" && !ti_default_status {
			if len(fr.restricted) > 0 {
				for ctor in fr.restricted {
					if !slice_contains_str(ti_mapped[:], ctor) && !slice_contains_str(op_mapped, ctor) {
						msg := strings.concatenate(
							{
								"error variant '",
								fr.type_name,
								".",
								ctor,
								"' raised by '",
								op_name,
								"' has no HTTP status mapping",
							},
							ctx.arena,
						)
						m.emit_error(ctx, "api/missing-error-status", fr.span, msg)
					}
				}
			} else if len(ti_mapped) == 0 && len(op_mapped) == 0 {
				msg := strings.concatenate(
					{
						"error enum '",
						fr.type_name,
						"' raised by '",
						op_name,
						"' has no HTTP status mapping",
					},
					ctx.arena,
				)
				m.emit_error(ctx, "api/missing-error-status", fr.span, msg)
			}
		}
	}
}

@(private = "file")
validate_endpoint_spec_calls :: proc(ctx: ^m.Context) {
	for call_ref in m.ast_find_all_kind(ctx, .Call) {
		cv, ok := m.ast_call(ctx, call_ref)
		if !ok {
			continue
		}
		if strings.has_prefix(cv.callee_name, "exp_api_rt.") {
			continue
		}
		short := attr_short_name(cv.callee_name)
		if cv.is_record_call && short == "EndpointSpec" {
			path_str := ""
			path_span := cv.span
			has_params_arg := false
			declared_path_params := make([dynamic]string, ctx.arena)
			for arg in cv.args {
				if arg.name == "successStatus" {
					if iv, iok := m.ast_lit_int(ctx, arg.value); iok {
						validate_status_range(ctx, iv, m.ast_span(ctx, arg.value))
					}
				} else if arg.name == "path" {
					if sv, sok := m.ast_lit_string(ctx, arg.value); sok {
						path_str = sv
						path_span = m.ast_span(ctx, arg.value)
					}
				} else if arg.name == "params" {
					has_params_arg = true
					for elem in m.ast_children(ctx, arg.value) {
						if pcv, pcok := m.ast_call(ctx, elem); pcok {
							pname := ""
							ploc := "path"
							if pcv.is_record_call {
								for pa in pcv.args {
									if pa.name == "name" {
										if sv, sok := m.ast_lit_string(ctx, pa.value); sok {
											pname = sv
										}
									} else if pa.name == "location" {
										if sv, sok := m.ast_lit_string(ctx, pa.value); sok {
											ploc = sv
										}
									}
								}
							} else {
								// Support positional & named calls like api.paramSchema("id", "path", "String")
								pos_idx := 0
								for pa in pcv.args {
									if pa.is_named {
										if pa.name == "name" {
											if sv, sok := m.ast_lit_string(ctx, pa.value); sok {
												pname = sv
											}
										} else if pa.name == "location" {
											if sv, sok := m.ast_lit_string(ctx, pa.value); sok {
												ploc = sv
											}
										}
									} else {
										if pos_idx == 0 {
											if sv, sok := m.ast_lit_string(ctx, pa.value); sok {
												pname = sv
											}
										} else if pos_idx == 1 {
											if sv, sok := m.ast_lit_string(ctx, pa.value); sok {
												ploc = sv
											}
										}
										pos_idx += 1
									}
								}
							}
							if ploc == "path" && len(pname) > 0 {
								append(&declared_path_params, pname)
							}
						}
					}
				}
			}
			if has_params_arg && len(path_str) > 0 {
				tmpl_params := extract_path_params(ctx, path_str)
				for tp in tmpl_params {
					if !slice_contains_str(declared_path_params[:], tp) {
						msg := strings.concatenate(
							{"EndpointSpec path parameter '{", tp, "}' is missing from params"},
							ctx.arena,
						)
						m.emit_error(ctx, "api/param-mismatch", path_span, msg)
					}
				}
				for dp in declared_path_params {
					if !slice_contains_str(tmpl_params, dp) {
						msg := strings.concatenate(
							{"EndpointSpec declares unused path param '", dp, "' not present in '", path_str, "'"},
							ctx.arena,
						)
						m.emit_error(ctx, "api/param-mismatch", path_span, msg)
					}
				}
			}
		} else if cv.is_record_call && short == "ErrorStatusSpec" {
			for arg in cv.args {
				if arg.name == "status" {
					if iv, iok := m.ast_lit_int(ctx, arg.value); iok {
						validate_status_range(ctx, iv, m.ast_span(ctx, arg.value))
					}
				}
			}
		} else if !cv.is_record_call && short == "errorStatusSpec" {
			pos_idx := 0
			for arg in cv.args {
				if arg.is_named {
					if arg.name == "status" {
						if iv, iok := m.ast_lit_int(ctx, arg.value); iok {
							validate_status_range(ctx, iv, m.ast_span(ctx, arg.value))
						}
					}
				} else {
					if pos_idx == 1 {
						if iv, iok := m.ast_lit_int(ctx, arg.value); iok {
							validate_status_range(ctx, iv, m.ast_span(ctx, arg.value))
						}
					}
					pos_idx += 1
				}
			}
		}
	}
}

@(private = "file")
validate_error_enum_http_statuses :: proc(
	ctx: ^m.Context,
	owner_label: string,
	err_type_src: string,
	restricted: []string,
	sp: m.Span,
) {
	if len(err_type_src) == 0 ||
	   err_type_src == "TransportError" ||
	   err_type_src == "RemoteError" ||
	   strings.has_suffix(err_type_src, ".RemoteError") ||
	   strings.has_suffix(err_type_src, ".TransportError") {
		return
	}
	ti, has_ti := m.sema_type_info(ctx, err_type_src)
	if !has_ti || ti.kind != "enum" {
		return
	}
	enum_st, has_enum_default := extract_http_status_from_attrs(ctx, ti.attrs)
	if has_enum_default {
		validate_status_range(ctx, enum_st, sp)
		return
	}
	for c in ti.ctors {
		if len(restricted) > 0 && !slice_contains_str(restricted, c.name) {
			continue
		}
		if st, ok := extract_http_status_from_attrs(ctx, c.attrs); ok {
			validate_status_range(ctx, st, sp)
		} else {
			msg := strings.concatenate(
				{
					"error variant '",
					err_type_src,
					".",
					c.name,
					"' referenced by ",
					owner_label,
					" has no #schema.httpStatus(code) annotation",
				},
				ctx.arena,
			)
			m.emit_error(ctx, "api/missing-error-status", sp, msg)
		}
	}
}

@(private = "file")
handle_api_validate_module :: proc(ctx: ^m.Context) {
	local_enums := collect_local_enums(ctx)
	seen_routes := make([dynamic]string, ctx.arena)

	// 0. Validate all new `#http.api(...)` effects (cross-module `#schema.httpStatus`,
	//    cross-effect route collisions, group error enums)
	for eff_ref in m.ast_find_all_kind(ctx, .Effect_Decl) {
		spec, is_new_api := parse_http_api_effect(ctx, eff_ref, false)
		if !is_new_api {
			continue
		}
		// Validate every group's declared error enums have `#schema.httpStatus` on all ctors
		for g in spec.groups {
			for et in g.err_types {
				label := strings.concatenate({"group '", g.name, "' of #http.api '", spec.effect_name, "'"}, ctx.arena)
				validate_error_enum_http_statuses(ctx, label, et, nil, spec.span)
			}
		}
		// Validate every op's cross-effect route uniqueness & `#schema.httpStatus` on Fail<E>
		for op in spec.ops {
			_, norm := join_and_normalize_path(ctx, spec.prefix, op.path)
			route_key := strings.concatenate({op.method, " ", norm}, ctx.arena)
			if slice_contains_str(seen_routes[:], route_key) {
				msg := strings.concatenate(
					{"duplicate route registration for ", route_key, " on operation '", op.name, "'"},
					ctx.arena,
				)
				m.emit_error(ctx, "api/duplicate-route", op.route_attr_span, msg)
			} else {
				append(&seen_routes, route_key)
			}
			for f in op.fails {
				label := strings.concatenate({"operation '", spec.effect_name, ".", op.name, "'"}, ctx.arena)
				validate_error_enum_http_statuses(ctx, label, f.type_src, f.restricted, f.span)
			}
		}
	}

	// 1. Validate all legacy #api.group / #api.server effects and their operations
	for eff_ref in m.ast_find_all_kind(ctx, .Effect_Decl) {
		ev, ok := parse_effect_decl(ctx, eff_ref)
		if !ok {
			continue
		}
		prefix, has_group, _ := extract_group_prefix(ctx, ev.attrs)
		if !has_group {
			continue
		}
		group_seen := make([dynamic]string, ctx.arena)
		for op in ev.ops {
			rinfo: Route_Attr_Info
			op_mapped := make([dynamic]string, ctx.arena)
			for ma in op.member_attrs {
				if !rinfo.found {
					cand := parse_route_member_attr(ctx, ma)
					if cand.found {
						rinfo = cand
						continue
					}
				}
				short := attr_short_name(ma.attr_name)
				if short == "error_status" {
					vname, vok := extract_named_quoted(ctx, ma.args_src, "variant")
					if !vok {
						vname, vok = extract_first_quoted(ctx, ma.args_src)
					}
					if st, stok := extract_named_int(ctx, ma.args_src, "status"); stok {
						validate_status_range(ctx, st, ma.span)
					}
					if vok && len(vname) > 0 {
						append(&op_mapped, vname)
					}
				}
			}
			if !rinfo.found {
				continue
			}
			if rinfo.has_status {
				validate_status_range(ctx, rinfo.status, rinfo.status_span)
			}
			validate_op_params(ctx, op.name, rinfo, op.params)

			_, norm := join_and_normalize_path(ctx, prefix, rinfo.path)
			route_key := strings.concatenate({rinfo.method, " ", norm}, ctx.arena)
			if slice_contains_str(group_seen[:], route_key) || slice_contains_str(seen_routes[:], route_key) {
				msg := strings.concatenate(
					{"duplicate route registration for ", route_key, " on operation '", op.name, "'"},
					ctx.arena,
				)
				m.emit_error(ctx, "api/duplicate-route", rinfo.span, msg)
			} else {
				append(&group_seen, route_key)
				append(&seen_routes, route_key)
			}

			validate_op_error_statuses(ctx, op.name, op.eff_row, op_mapped[:], local_enums)
		}
	}

	// 2. Validate standalone #api.get/post/put/patch/delete functions in the module
	for fn_ref in m.ast_find_all_kind(ctx, .Fn_Decl) {
		fv, ok := m.ast_fn_decl(ctx, fn_ref)
		if !ok {
			continue
		}
		rinfo: Route_Attr_Info
		fn_mapped := make([dynamic]string, ctx.arena)
		for a in fv.attrs {
			if !rinfo.found {
				cand := parse_route_ast_attr(ctx, a)
				if cand.found {
					rinfo = cand
					continue
				}
			}
			if m.ast_valid(ctx, a) && m.ast_kind(ctx, a) == .Attr {
				short := attr_short_name(m.ast_text(ctx, a))
				if short == "error_status" {
					vname := ""
					for arg in m.ast_children(ctx, a) {
						if m.ast_kind(ctx, arg) == .Named_Arg {
							k := m.ast_text(ctx, arg)
							ach := m.ast_children(ctx, arg)
							if len(ach) == 0 {
								continue
							}
							if k == "variant" {
								if sv, sok := m.ast_lit_string(ctx, ach[0]); sok {
									vname = sv
								}
							} else if k == "status" {
								if iv, iok := m.ast_lit_int(ctx, ach[0]); iok {
									validate_status_range(ctx, iv, m.ast_span(ctx, ach[0]))
								}
							}
						} else if len(vname) == 0 {
							if sv, sok := m.ast_lit_string(ctx, arg); sok {
								vname = sv
							}
						} else if iv, iok := m.ast_lit_int(ctx, arg); iok {
							validate_status_range(ctx, iv, m.ast_span(ctx, arg))
						}
					}
					if len(vname) > 0 {
						append(&fn_mapped, vname)
					}
				}
			}
		}
		if !rinfo.found {
			continue
		}
		if rinfo.has_status {
			validate_status_range(ctx, rinfo.status, rinfo.status_span)
		}
		validate_op_params(ctx, fv.name, rinfo, fv.params)
		_, norm := join_and_normalize_path(ctx, "", rinfo.path)
		route_key := strings.concatenate({rinfo.method, " ", norm}, ctx.arena)
		if slice_contains_str(seen_routes[:], route_key) {
			msg := strings.concatenate(
				{"duplicate route registration for ", route_key, " on function '", fv.name, "'"},
				ctx.arena,
			)
			m.emit_error(ctx, "api/duplicate-route", rinfo.span, msg)
		} else {
			append(&seen_routes, route_key)
		}
		validate_op_error_statuses(ctx, fv.name, fv.eff_row, fn_mapped[:], local_enums)
	}

	// 3. Validate EndpointSpec / ErrorStatusSpec record calls in the module
	validate_endpoint_spec_calls(ctx)
}
