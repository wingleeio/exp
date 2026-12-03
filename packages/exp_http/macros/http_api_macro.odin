package api_macros

import "core:strconv"
import "core:strings"
import m "exp_sdk:exp_macro"

// ============================================================================
// Wasm Entry Points for Idiomatic `#http.api` Macro
// ============================================================================

@(export, link_name = "http_api")
entry_http_api :: proc "contextless" (req_ptr, req_len, out_len_ptr: u32) -> u32 {
	return m.wasm_dispatch_entry(req_ptr, req_len, out_len_ptr, handle_http_api)
}

@(export, link_name = "http_api_expand")
entry_http_api_expand :: proc "contextless" (req_ptr, req_len, out_len_ptr: u32) -> u32 {
	return m.wasm_dispatch_entry(req_ptr, req_len, out_len_ptr, handle_http_api_expand)
}

// ============================================================================
// Data Model for `#http.api`
// ============================================================================

@(private = "package")
Param_Loc :: enum u8 {
	Path   = 0,
	Query  = 1,
	Body   = 2,
	Header = 3,
}

@(private = "package")
Idem_Mode :: enum u8 {
	Idempotent     = 0,
	Key_Required   = 1,
	Non_Idempotent = 2,
}

@(private = "package")
Path_Seg_Kind :: enum u8 {
	Literal  = 0,
	Param    = 1,
	Wildcard = 2,
}

@(private = "package")
Path_Seg :: struct {
	kind: Path_Seg_Kind,
	text: string,
}

@(private = "package")
Api_Group_Def :: struct {
	name:      string,
	err_types: []string,
}

@(private = "package")
Api_Param_Def :: struct {
	name:     string,
	type_src: string,
	loc:      Param_Loc,
	span:     m.Span,
}

@(private = "package")
Api_Fail_Def :: struct {
	type_src:   string,
	restricted: []string,
	span:       m.Span,
}

@(private = "package")
Api_Op_Def :: struct {
	name:            string,
	method:          string, // "GET", "POST", "PUT", "PATCH", "DELETE"
	path:            string,
	group:           string,
	status:          i64,
	has_status:      bool,
	status_span:     m.Span,
	idem:            Idem_Mode,
	ret_type:        string,
	params:          []Api_Param_Def,
	cap_effects:     []string,
	has_async:       bool,
	fails:           []Api_Fail_Def,
	rel_segs:        []Path_Seg,
	span:            m.Span,
	route_attr_span: m.Span,
}

@(private = "package")
Http_Api_Spec :: struct {
	effect_name: string,
	is_exported: bool,
	prefix:      string,
	name_prefix: string,
	groups:      []Api_Group_Def,
	ops:         []Api_Op_Def,
	span:        m.Span,
}

@(private = "file")
Error_Ctor_Status :: struct {
	name:        string,
	field_count: int,
	has_status:  bool,
	status:      i64,
}

@(private = "file")
Resolved_Error_Enum :: struct {
	type_src:   string,
	restricted: []string,
	ctors:      []Error_Ctor_Status,
}

// ============================================================================
// String / Type / Naming Helpers
// ============================================================================

@(private = "package")
node_source_any :: proc(ctx: ^m.Context, ref: m.Node_Ref) -> string {
	if !m.ast_valid(ctx, ref) {
		return ""
	}
	if s := strings.trim_space(m.ast_node_source(ctx, ref)); len(s) > 0 {
		return s
	}
	if m.ast_valid(ctx, ctx.invoke_node) && len(ctx.invoke_args_src) > 0 {
		inv_sp := ctx.nodes[ctx.invoke_node].span
		ns := ctx.nodes[ref].span
		if ns.start >= inv_sp.start && ns.end <= inv_sp.end {
			rel_s := ns.start - inv_sp.start
			rel_e := ns.end - inv_sp.start
			if int(rel_e) <= len(ctx.invoke_args_src) {
				if s := strings.trim_space(ctx.invoke_args_src[rel_s:rel_e]); len(s) > 0 {
					return s
				}
			}
		}
	}
	if tn := m.ast_type_name(ctx, ref); len(tn) > 0 {
		return tn
	}
	return m.ast_text(ctx, ref)
}

@(private = "package")
capitalize_first :: proc(ctx: ^m.Context, s: string) -> string {
	if len(s) == 0 {
		return ""
	}
	buf := make([]u8, len(s), ctx.arena)
	copy(buf, transmute([]u8)s)
	if buf[0] >= 'a' && buf[0] <= 'z' {
		buf[0] = buf[0] - 'a' + 'A'
	}
	return string(buf)
}

@(private = "package")
lowercase_first :: proc(ctx: ^m.Context, s: string) -> string {
	if len(s) == 0 {
		return ""
	}
	buf := make([]u8, len(s), ctx.arena)
	copy(buf, transmute([]u8)s)
	if buf[0] >= 'A' && buf[0] <= 'Z' {
		buf[0] = buf[0] - 'A' + 'a'
	}
	return string(buf)
}

@(private = "package")
normalize_api_prefix :: proc(ctx: ^m.Context, raw: string) -> string {
	s := strings.trim_space(raw)
	if len(s) == 0 || s == "/" {
		return "/"
	}
	parts := strings.split(s, "/", ctx.arena)
	segs := make([dynamic]string, ctx.arena)
	for p in parts {
		if len(p) > 0 {
			append(&segs, p)
		}
	}
	if len(segs) == 0 {
		return "/"
	}
	return strings.concatenate({"/", strings.join(segs[:], "/", ctx.arena)}, ctx.arena)
}

@(private = "package")
parse_path_segments :: proc(ctx: ^m.Context, raw_path: string) -> []Path_Seg {
	s := strings.trim_space(raw_path)
	if q := strings.index_byte(s, '?'); q >= 0 {
		s = s[:q]
	}
	parts := strings.split(s, "/", ctx.arena)
	out := make([dynamic]Path_Seg, ctx.arena)
	for p in parts {
		if len(p) == 0 {
			continue
		}
		if len(p) >= 3 && p[0] == '{' && p[len(p) - 1] == '}' {
			inner := p[1 : len(p) - 1]
			if len(inner) > 1 && inner[0] == '*' {
				append(&out, Path_Seg{kind = .Wildcard, text = inner[1:]})
			} else {
				append(&out, Path_Seg{kind = .Param, text = inner})
			}
		} else if len(p) >= 2 && p[0] == ':' {
			append(&out, Path_Seg{kind = .Param, text = p[1:]})
		} else if len(p) >= 2 && p[0] == '*' {
			append(&out, Path_Seg{kind = .Wildcard, text = p[1:]})
		} else {
			append(&out, Path_Seg{kind = .Literal, text = p})
		}
	}
	return out[:]
}

@(private = "package")
segments_to_openapi_path :: proc(ctx: ^m.Context, prefix: string, rel_segs: []Path_Seg) -> string {
	parts := make([dynamic]string, ctx.arena)
	for seg in parse_path_segments(ctx, prefix) {
		switch seg.kind {
		case .Literal:
			append(&parts, seg.text)
		case .Param, .Wildcard:
			append(&parts, strings.concatenate({"{", seg.text, "}"}, ctx.arena))
		}
	}
	for seg in rel_segs {
		switch seg.kind {
		case .Literal:
			append(&parts, seg.text)
		case .Param, .Wildcard:
			append(&parts, strings.concatenate({"{", seg.text, "}"}, ctx.arena))
		}
	}
	if len(parts) == 0 {
		return "/"
	}
	return strings.concatenate({"/", strings.join(parts[:], "/", ctx.arena)}, ctx.arena)
}

@(private = "file")
segments_normalized_key :: proc(ctx: ^m.Context, segs: []Path_Seg) -> string {
	if len(segs) == 0 {
		return "/"
	}
	parts := make([dynamic]string, ctx.arena)
	for seg in segs {
		switch seg.kind {
		case .Literal:
			append(&parts, seg.text)
		case .Param:
			append(&parts, "{}")
		case .Wildcard:
			append(&parts, "{*}")
		}
	}
	return strings.concatenate({"/", strings.join(parts[:], "/", ctx.arena)}, ctx.arena)
}

@(private = "file")
api_type_name :: proc(ctx: ^m.Context, spec: ^Http_Api_Spec, base_upper: string) -> string {
	if len(spec.name_prefix) == 0 {
		return base_upper
	}
	return strings.concatenate({capitalize_first(ctx, spec.name_prefix), base_upper}, ctx.arena)
}

@(private = "file")
api_fn_name :: proc(ctx: ^m.Context, spec: ^Http_Api_Spec, base_lower: string) -> string {
	if len(spec.name_prefix) == 0 {
		return base_lower
	}
	return strings.concatenate({lowercase_first(ctx, spec.name_prefix), capitalize_first(ctx, base_lower)}, ctx.arena)
}

@(private = "file")
group_route_type_name :: proc(ctx: ^m.Context, spec: ^Http_Api_Spec, group: string) -> string {
	base := strings.concatenate({capitalize_first(ctx, group), "Route"}, ctx.arena)
	return api_type_name(ctx, spec, base)
}

@(private = "file")
group_reply_type_name :: proc(ctx: ^m.Context, spec: ^Http_Api_Spec, group: string) -> string {
	base := strings.concatenate({capitalize_first(ctx, group), "Reply"}, ctx.arena)
	return api_type_name(ctx, spec, base)
}

@(private = "file")
group_dispatch_fn_name :: proc(ctx: ^m.Context, spec: ^Http_Api_Spec, group: string) -> string {
	base := strings.concatenate({"dispatch", capitalize_first(ctx, group)}, ctx.arena)
	return api_fn_name(ctx, spec, base)
}

@(private = "file")
op_ctor_name :: proc(ctx: ^m.Context, op_name: string) -> string {
	return capitalize_first(ctx, op_name)
}

@(private = "file")
client_effect_name :: proc(ctx: ^m.Context, spec: ^Http_Api_Spec) -> string {
	return strings.concatenate({spec.effect_name, "Http"}, ctx.arena)
}

@(private = "file")
client_handler_name :: proc(ctx: ^m.Context, spec: ^Http_Api_Spec) -> string {
	return strings.concatenate({spec.effect_name, "HttpClient"}, ctx.arena)
}

@(private = "file")
extract_invoke_alias :: proc(ctx: ^m.Context) -> string {
	if m.ast_valid(ctx, ctx.invoke_node) {
		txt := m.ast_text(ctx, ctx.invoke_node)
		if dot := strings.last_index_byte(txt, '.'); dot > 0 {
			return txt[:dot]
		}
	}
	if len(ctx.invoke_args_src) > 1 && ctx.invoke_args_src[0] == '#' {
		rest := ctx.invoke_args_src[1:]
		end := 0
		for end < len(rest) && rest[end] != '(' && rest[end] != ' ' && rest[end] != '\n' && rest[end] != '\r' {
			end += 1
		}
		head := rest[:end]
		if dot := strings.last_index_byte(head, '.'); dot > 0 {
			return head[:dot]
		}
	}
	return ""
}

// ============================================================================
// Type Expression Splitting (`List<T>`, `Option<T>`, `Map<String, T>`)
// ============================================================================

@(private = "file")
split_generic_1 :: proc(ty: string, head: string) -> (inner: string, ok: bool) {
	t := strings.trim_space(ty)
	if !strings.has_prefix(t, head) || len(t) <= len(head) + 2 {
		return "", false
	}
	if t[len(head)] != '<' || t[len(t) - 1] != '>' {
		return "", false
	}
	return strings.trim_space(t[len(head) + 1 : len(t) - 1]), true
}

@(private = "file")
split_map_value_type :: proc(ty: string) -> (val_ty: string, ok: bool) {
	inner, gok := split_generic_1(ty, "Map")
	if !gok {
		return "", false
	}
	depth := 0
	for i := 0; i < len(inner); i += 1 {
		c := inner[i]
		if c == '<' || c == '(' || c == '[' {
			depth += 1
		} else if c == '>' || c == ')' || c == ']' {
			depth -= 1
		} else if c == ',' && depth == 0 {
			return strings.trim_space(inner[i + 1:]), true
		}
	}
	return "", false
}

@(private = "file")
is_primitive_type :: proc(ty: string) -> bool {
	t := strings.trim_space(ty)
	return t == "String" || t == "Int" || t == "Float" || t == "Bool" || t == "Unit"
}

@(private = "file")
short_type_name :: proc(ty: string) -> string {
	t := strings.trim_space(ty)
	if lt := strings.index_byte(t, '<'); lt >= 0 {
		t = t[:lt]
	}
	if dot := strings.last_index_byte(t, '.'); dot >= 0 && dot + 1 < len(t) {
		return t[dot + 1:]
	}
	return t
}

// ============================================================================
// Attribute Parsing for `#http.api(...)` and Op Attributes
// ============================================================================

@(private = "file")
extract_named_bool :: proc(ctx: ^m.Context, raw: string, key: string) -> (val: bool, ok: bool) {
	needle := strings.concatenate({key, ":"}, ctx.arena)
	idx := strings.index(raw, needle)
	if idx < 0 {
		return false, false
	}
	rest := strings.trim_left_space(raw[idx + len(needle):])
	if strings.has_prefix(rest, "true") {
		return true, true
	}
	if strings.has_prefix(rest, "false") {
		return false, true
	}
	return false, false
}

@(private = "file")
parse_api_effect_attr :: proc(
	ctx: ^m.Context,
	attr_ref: m.Node_Ref,
) -> (
	prefix: string,
	name_prefix: string,
	groups: []Api_Group_Def,
	is_http_api: bool,
) {
	if !m.ast_valid(ctx, attr_ref) || m.ast_kind(ctx, attr_ref) != .Attr {
		return "", "", nil, false
	}
	if attr_short_name(m.ast_text(ctx, attr_ref)) != "api" {
		return "", "", nil, false
	}
	is_http_api = true
	grp_list := make([dynamic]Api_Group_Def, ctx.arena)
	has_default := false
	prefix_names_flag := false

	ch := m.ast_children(ctx, attr_ref)
	for arg in ch {
		ak := m.ast_kind(ctx, arg)
		if ak == .Named_Arg {
			kname := m.ast_text(ctx, arg)
			ach := m.ast_children(ctx, arg)
			if len(ach) == 0 {
				continue
			}
			val := ach[0]
			if kname == "prefix" {
				if sv, sok := m.ast_lit_string(ctx, val); sok {
					prefix = sv
				}
			} else if kname == "namespace" {
				if sv, sok := m.ast_lit_string(ctx, val); sok {
					name_prefix = sv
				}
			} else if kname == "prefixNames" {
				if bv, bok := m.ast_lit_bool(ctx, val); bok {
					prefix_names_flag = bv
				}
			} else if kname == "groups" {
				if m.ast_kind(ctx, val) == .Record_Lit {
					for fld in m.ast_children(ctx, val) {
						if m.ast_kind(ctx, fld) != .Record_Field {
							continue
						}
						gname := m.ast_text(ctx, fld)
						fch := m.ast_children(ctx, fld)
						errs := make([dynamic]string, ctx.arena)
						if len(fch) > 0 {
							vref := fch[0]
							if m.ast_kind(ctx, vref) == .List_Lit {
								for elem in m.ast_children(ctx, vref) {
									es := node_source_any(ctx, elem)
									if len(es) > 0 && !slice_contains_str(errs[:], es) {
										append(&errs, es)
									}
								}
							} else {
								es := node_source_any(ctx, vref)
								if len(es) > 0 {
									append(&errs, es)
								}
							}
						}
						if gname == "default" {
							has_default = true
						}
						append(&grp_list, Api_Group_Def{name = gname, err_types = errs[:]})
					}
				}
			}
		} else if len(prefix) == 0 {
			if sv, sok := m.ast_lit_string(ctx, arg); sok {
				prefix = sv
			}
		}
	}

	if prefix_names_flag && len(name_prefix) == 0 {
		name_prefix = "__USE_EFFECT__"
	}

	final_groups := make([dynamic]Api_Group_Def, ctx.arena)
	if !has_default {
		append(&final_groups, Api_Group_Def{name = "default", err_types = nil})
	}
	for g in grp_list {
		append(&final_groups, g)
	}
	return normalize_api_prefix(ctx, prefix), name_prefix, final_groups[:], true
}

@(private = "file")
parse_op_effect_row :: proc(
	ctx: ^m.Context,
	eff_row: m.Node_Ref,
) -> (
	has_async: bool,
	cap_effects: []string,
	fails: []Api_Fail_Def,
) {
	if !m.ast_valid(ctx, eff_row) {
		return false, nil, nil
	}
	caps := make([dynamic]string, ctx.arena)
	fail_list := make([dynamic]Api_Fail_Def, ctx.arena)

	for entry in m.ast_children(ctx, eff_row) {
		ek := m.ast_kind(ctx, entry)
		item := entry
		if ek == .Ty_Effect_Entry {
			ech := m.ast_children(ctx, entry)
			if len(ech) == 0 {
				continue
			}
			item = ech[0]
		}
		ik := m.ast_kind(ctx, item)
		if ik != .Ty_Named {
			continue
		}
		ich := m.ast_children(ctx, item)
		if len(ich) == 0 {
			continue
		}
		head := m.ast_type_name(ctx, ich[0])
		if head == "Async" {
			has_async = true
			continue
		}
		if head == "Fail" && len(ich) >= 2 {
			arg := ich[1]
			if m.ast_kind(ctx, arg) == .Ty_Fail_Set {
				fch := m.ast_children(ctx, arg)
				if len(fch) >= 1 {
					tsrc := type_ref_full_name(ctx, fch[0])
					ctors := make([dynamic]string, ctx.arena)
					for ci := 1; ci < len(fch); ci += 1 {
						cn := m.ast_type_name(ctx, fch[ci])
						if len(cn) > 0 {
							append(&ctors, cn)
						}
					}
					append(&fail_list, Api_Fail_Def{
						type_src   = tsrc,
						restricted = ctors[:],
						span       = m.ast_span(ctx, arg),
					})
				}
			} else {
				tsrc := type_ref_full_name(ctx, arg)
				if len(tsrc) > 0 {
					append(&fail_list, Api_Fail_Def{
						type_src = tsrc,
						span     = m.ast_span(ctx, arg),
					})
				}
			}
			continue
		}
		cap_src := node_source_any(ctx, item)
		if len(cap_src) > 0 && !slice_contains_str(caps[:], cap_src) {
			append(&caps, cap_src)
		}
	}
	return has_async, caps[:], fail_list[:]
}

@(private = "package")
parse_http_api_effect :: proc(
	ctx: ^m.Context,
	eff_ref: m.Node_Ref,
	emit_diags: bool,
) -> (Http_Api_Spec, bool) {
	ev, ok := parse_effect_decl(ctx, eff_ref)
	if !ok {
		return {}, false
	}
	found_api := false
	prefix := "/"
	name_prefix := ""
	groups: []Api_Group_Def
	for a in ev.attrs {
		p, np, grps, is_api := parse_api_effect_attr(ctx, a)
		if is_api {
			found_api = true
			prefix = p
			name_prefix = np
			groups = grps
			break
		}
	}
	if !found_api {
		return {}, false
	}
	if name_prefix == "__USE_EFFECT__" {
		name_prefix = lowercase_first(ctx, ev.name)
	}

	group_names := make([dynamic]string, ctx.arena)
	for g in groups {
		append(&group_names, g.name)
	}

	ops := make([dynamic]Api_Op_Def, ctx.arena)
	seen_routes := make([dynamic]string, ctx.arena)

	for op in ev.ops {
		rinfo: Route_Attr_Info
		op_group := "default"
		has_explicit_idem := false
		idem_mode := Idem_Mode.Idempotent
		explicit_query_param := ""
		explicit_body_param := ""
		explicit_header_param := ""

		for ma in op.member_attrs {
			if !rinfo.found {
				cand := parse_route_member_attr(ctx, ma)
				if cand.found {
					rinfo = cand
					if len(rinfo.path) == 0 {
						rinfo.path = "/"
					}
					if grp, gok := extract_named_quoted(ctx, ma.args_src, "group"); gok && len(grp) > 0 {
						op_group = grp
					}
					if idem_str, iok := extract_named_quoted(ctx, ma.args_src, "idempotency"); iok {
						has_explicit_idem = true
						if idem_str == "required" {
							idem_mode = .Key_Required
						} else if idem_str == "idempotent" {
							idem_mode = .Idempotent
						} else {
							idem_mode = .Non_Idempotent
						}
					} else if ib, bok := extract_named_bool(ctx, ma.args_src, "idempotent"); bok {
						has_explicit_idem = true
						if ib {
							if rinfo.method == "POST" || rinfo.method == "PATCH" {
								idem_mode = .Key_Required
							} else {
								idem_mode = .Idempotent
							}
						} else {
							idem_mode = .Non_Idempotent
						}
					}
					if qp, qok := extract_named_quoted(ctx, ma.args_src, "query"); qok {
						explicit_query_param = qp
					}
					if bp, bok := extract_named_quoted(ctx, ma.args_src, "body"); bok {
						explicit_body_param = bp
					}
					if hp, hok := extract_named_quoted(ctx, ma.args_src, "header"); hok {
						explicit_header_param = hp
					}
					continue
				}
			}
			short := attr_short_name(ma.attr_name)
			if short == "idempotent" {
				has_explicit_idem = true
				idem_mode = .Key_Required if (rinfo.method == "POST" || rinfo.method == "PATCH") else .Idempotent
			} else if short == "nonIdempotent" || short == "non_idempotent" {
				has_explicit_idem = true
				idem_mode = .Non_Idempotent
			} else if short == "query" {
				if qp, qok := extract_first_quoted(ctx, ma.args_src); qok {
					explicit_query_param = qp
				}
			} else if short == "body" {
				if bp, bok := extract_first_quoted(ctx, ma.args_src); bok {
					explicit_body_param = bp
				}
			} else if short == "header" {
				if hp, hok := extract_first_quoted(ctx, ma.args_src); hok {
					explicit_header_param = hp
				}
			}
		}

		if !rinfo.found {
			continue
		}

		if emit_diags && !slice_contains_str(group_names[:], op_group) {
			msg := strings.concatenate(
				{"unknown group '", op_group, "' on operation '", op.name, "' (declare it in #http.api(..., groups: { ", op_group, ": [...] }))"},
				ctx.arena,
			)
			m.emit_error(ctx, "api/unknown-group", rinfo.span, msg)
		}

		ret_src := node_source_any(ctx, op.ret_type)
		if len(ret_src) == 0 {
			ret_src = "Unit"
		}

		status_code := rinfo.status
		if !rinfo.has_status {
			if rinfo.method == "POST" {
				status_code = 204 if ret_src == "Unit" else 201
			} else if rinfo.method == "DELETE" {
				status_code = 204 if ret_src == "Unit" else 200
			} else {
				status_code = 200
			}
		} else if emit_diags {
			validate_status_range(ctx, status_code, rinfo.status_span)
		}

		if !has_explicit_idem {
			if rinfo.method == "POST" || rinfo.method == "PATCH" {
				idem_mode = .Non_Idempotent
			} else {
				idem_mode = .Idempotent
			}
		}

		rel_segs := parse_path_segments(ctx, rinfo.path)
		if emit_diags {
			norm_rel := segments_normalized_key(ctx, rel_segs)
			route_key := strings.concatenate({rinfo.method, " ", norm_rel}, ctx.arena)
			if slice_contains_str(seen_routes[:], route_key) {
				msg := strings.concatenate(
					{"duplicate/conflicting HTTP route ", route_key, " on operation '", op.name, "'"},
					ctx.arena,
				)
				m.emit_error(ctx, "api/duplicate-route", rinfo.span, msg)
			} else {
				append(&seen_routes, route_key)
			}
		}

		// Collect path placeholders
		path_param_names := make([dynamic]string, ctx.arena)
		for seg in rel_segs {
			if seg.kind == .Param || seg.kind == .Wildcard {
				if emit_diags && slice_contains_str(path_param_names[:], seg.text) {
					msg := strings.concatenate(
						{"duplicate path placeholder '", seg.text, "' in route '", rinfo.path, "'"},
						ctx.arena,
					)
					m.emit_error(ctx, "api/param-mismatch", rinfo.span, msg)
				}
				append(&path_param_names, seg.text)
			}
		}

		op_param_names := make([dynamic]string, ctx.arena)
		for p in op.params {
			append(&op_param_names, p.name)
		}
		if emit_diags {
			for pp in path_param_names {
				if !slice_contains_str(op_param_names[:], pp) {
					msg := strings.concatenate(
						{"path placeholder '", pp, "' does not match any parameter of operation '", op.name, "'"},
						ctx.arena,
					)
					m.emit_error(ctx, "api/param-mismatch", rinfo.span, msg)
				}
			}
		}

		// Bind parameters deterministically
		bound_params := make([dynamic]Api_Param_Def, ctx.arena)
		unbound_indices := make([dynamic]int, ctx.arena)
		for p in op.params {
			tsrc := node_source_any(ctx, p.type_ref)
			if len(tsrc) == 0 {
				tsrc = "String"
			}
			loc := Param_Loc.Body
			is_bound := false
			if slice_contains_str(path_param_names[:], p.name) {
				loc = .Path
				is_bound = true
			} else if len(explicit_query_param) > 0 && p.name == explicit_query_param {
				loc = .Query
				is_bound = true
			} else if len(explicit_body_param) > 0 && p.name == explicit_body_param {
				loc = .Body
				is_bound = true
			} else if len(explicit_header_param) > 0 && p.name == explicit_header_param {
				loc = .Header
				is_bound = true
			}
			idx := len(bound_params)
			append(&bound_params, Api_Param_Def{
				name     = p.name,
				type_src = tsrc,
				loc      = loc,
				span     = p.span,
			})
			if !is_bound {
				append(&unbound_indices, idx)
			}
		}

		is_bodyless := rinfo.method == "GET" || rinfo.method == "DELETE"
		if is_bodyless {
			if len(unbound_indices) == 1 {
				bound_params[unbound_indices[0]].loc = .Query
			} else if len(unbound_indices) > 1 && emit_diags {
				for ui := 1; ui < len(unbound_indices); ui += 1 {
					bp := bound_params[unbound_indices[ui]]
					msg := strings.concatenate(
						{"ambiguous parameter '", bp.name, "' on ", rinfo.method, " operation '", op.name, "' (at most one query parameter allowed without explicit binding)"},
						ctx.arena,
					)
					m.emit_error(ctx, "api/ambiguous-params", bp.span, msg)
				}
			}
		} else {
			if len(unbound_indices) == 1 {
				if bound_params[unbound_indices[0]].name == "query" {
					bound_params[unbound_indices[0]].loc = .Query
				} else {
					bound_params[unbound_indices[0]].loc = .Body
				}
			} else if len(unbound_indices) == 2 {
				u0 := unbound_indices[0]
				u1 := unbound_indices[1]
				if bound_params[u0].name == "query" && bound_params[u1].name != "query" {
					bound_params[u0].loc = .Query
					bound_params[u1].loc = .Body
				} else if bound_params[u1].name == "query" && bound_params[u0].name != "query" {
					bound_params[u0].loc = .Body
					bound_params[u1].loc = .Query
				} else if emit_diags {
					bp := bound_params[u1]
					msg := strings.concatenate(
						{"ambiguous parameter '", bp.name, "' on ", rinfo.method, " operation '", op.name, "' (specify query:/body: or pass a single request body)"},
						ctx.arena,
					)
					m.emit_error(ctx, "api/ambiguous-params", bp.span, msg)
				}
			} else if len(unbound_indices) > 2 && emit_diags {
				for ui := 1; ui < len(unbound_indices); ui += 1 {
					bp := bound_params[unbound_indices[ui]]
					msg := strings.concatenate(
						{"ambiguous parameter '", bp.name, "' on ", rinfo.method, " operation '", op.name, "'"},
						ctx.arena,
					)
					m.emit_error(ctx, "api/ambiguous-params", bp.span, msg)
				}
			}
		}

		has_async, cap_effs, op_fails := parse_op_effect_row(ctx, op.eff_row)

		append(&ops, Api_Op_Def{
			name            = op.name,
			method          = rinfo.method,
			path            = rinfo.path,
			group           = op_group,
			status          = status_code,
			has_status      = rinfo.has_status,
			status_span     = rinfo.status_span,
			idem            = idem_mode,
			ret_type        = ret_src,
			params          = bound_params[:],
			cap_effects     = cap_effs,
			has_async       = has_async,
			fails           = op_fails,
			rel_segs        = rel_segs,
			span            = op.span,
			route_attr_span = rinfo.span,
		})
	}

	return Http_Api_Spec{
		effect_name = ev.name,
		is_exported = ev.is_exported,
		prefix      = prefix,
		name_prefix = name_prefix,
		groups      = groups,
		ops         = ops[:],
		span        = ev.span,
	}, true
}

// ============================================================================
// Compact Spec Codec (Syntax -> Semantic_Transform via `#_apiExpand`)
// Uses length-prefixed decimal fields (`len:bytes`) for 100% lossless round-trip!
// ============================================================================

@(private = "file")
Spec_Enc :: struct {
	buf: [dynamic]u8,
}

@(private = "file")
senc_str :: proc(e: ^Spec_Enc, s: string) {
	tmp: [32]u8
	ls := strconv.write_int(tmp[:], i64(len(s)), 10)
	append(&e.buf, ..transmute([]u8)ls)
	append(&e.buf, ':')
	if len(s) > 0 {
		append(&e.buf, ..transmute([]u8)s)
	}
	append(&e.buf, ';')
}

@(private = "file")
senc_int :: proc(e: ^Spec_Enc, v: i64) {
	tmp: [32]u8
	s := strconv.write_int(tmp[:], v, 10)
	senc_str(e, s)
}

@(private = "file")
Spec_Dec :: struct {
	src: string,
	pos: int,
	ok:  bool,
}

@(private = "file")
sdec_str :: proc(d: ^Spec_Dec) -> string {
	if !d.ok || d.pos >= len(d.src) {
		d.ok = false
		return ""
	}
	col := strings.index_byte(d.src[d.pos:], ':')
	if col < 0 {
		d.ok = false
		return ""
	}
	n, pok := strconv.parse_int(d.src[d.pos : d.pos + col], 10)
	if !pok || n < 0 {
		d.ok = false
		return ""
	}
	start := d.pos + col + 1
	end := start + n
	if end > len(d.src) {
		d.ok = false
		return ""
	}
	s := d.src[start:end]
	d.pos = end
	if d.pos < len(d.src) && d.src[d.pos] == ';' {
		d.pos += 1
	}
	return s
}

@(private = "file")
sdec_int :: proc(d: ^Spec_Dec) -> i64 {
	s := sdec_str(d)
	if !d.ok {
		return 0
	}
	v, ok := strconv.parse_i64_of_base(s, 10)
	if !ok {
		d.ok = false
		return 0
	}
	return v
}

@(private = "file")
encode_expand_payload :: proc(ctx: ^m.Context, role: string, target_group: string, spec: ^Http_Api_Spec) -> string {
	e := Spec_Enc{buf = make([dynamic]u8, 0, 512, ctx.arena)}
	senc_str(&e, role)
	senc_str(&e, target_group)
	senc_str(&e, spec.effect_name)
	senc_int(&e, 1 if spec.is_exported else 0)
	senc_str(&e, spec.prefix)
	senc_str(&e, spec.name_prefix)
	senc_int(&e, i64(len(spec.groups)))
	for g in spec.groups {
		senc_str(&e, g.name)
		senc_int(&e, i64(len(g.err_types)))
		for et in g.err_types {
			senc_str(&e, et)
		}
	}
	senc_int(&e, i64(len(spec.ops)))
	for op in spec.ops {
		senc_str(&e, op.name)
		senc_str(&e, op.method)
		senc_str(&e, op.path)
		senc_str(&e, op.group)
		senc_int(&e, op.status)
		senc_int(&e, i64(op.idem))
		senc_str(&e, op.ret_type)
		senc_int(&e, 1 if op.has_async else 0)
		senc_int(&e, i64(len(op.params)))
		for p in op.params {
			senc_str(&e, p.name)
			senc_str(&e, p.type_src)
			senc_int(&e, i64(p.loc))
		}
		senc_int(&e, i64(len(op.cap_effects)))
		for ce in op.cap_effects {
			senc_str(&e, ce)
		}
		senc_int(&e, i64(len(op.fails)))
		for f in op.fails {
			senc_str(&e, f.type_src)
			senc_int(&e, i64(len(f.restricted)))
			for r in f.restricted {
				senc_str(&e, r)
			}
		}
	}
	return string(e.buf[:])
}

@(private = "file")
decode_expand_payload :: proc(ctx: ^m.Context, raw: string) -> (role: string, target_group: string, spec: Http_Api_Spec, ok: bool) {
	d := Spec_Dec{src = raw, pos = 0, ok = true}
	role = sdec_str(&d)
	target_group = sdec_str(&d)
	spec.effect_name = sdec_str(&d)
	spec.is_exported = sdec_int(&d) != 0
	spec.prefix = sdec_str(&d)
	spec.name_prefix = sdec_str(&d)
	gcnt := int(sdec_int(&d))
	if !d.ok || gcnt < 0 || gcnt > 64 {
		return "", "", {}, false
	}
	groups := make([]Api_Group_Def, gcnt, ctx.arena)
	for gi := 0; gi < gcnt && d.ok; gi += 1 {
		gname := sdec_str(&d)
		ecnt := int(sdec_int(&d))
		if !d.ok || ecnt < 0 || ecnt > 64 {
			return "", "", {}, false
		}
		errs := make([]string, ecnt, ctx.arena)
		for ei := 0; ei < ecnt && d.ok; ei += 1 {
			errs[ei] = sdec_str(&d)
		}
		groups[gi] = Api_Group_Def{name = gname, err_types = errs}
	}
	spec.groups = groups
	ocnt := int(sdec_int(&d))
	if !d.ok || ocnt < 0 || ocnt > 256 {
		return "", "", {}, false
	}
	ops := make([]Api_Op_Def, ocnt, ctx.arena)
	for oi := 0; oi < ocnt && d.ok; oi += 1 {
		op: Api_Op_Def
		op.name = sdec_str(&d)
		op.method = sdec_str(&d)
		op.path = sdec_str(&d)
		op.group = sdec_str(&d)
		op.status = sdec_int(&d)
		op.idem = Idem_Mode(sdec_int(&d))
		op.ret_type = sdec_str(&d)
		op.has_async = sdec_int(&d) != 0
		op.rel_segs = parse_path_segments(ctx, op.path)
		pcnt := int(sdec_int(&d))
		if !d.ok || pcnt < 0 || pcnt > 64 {
			return "", "", {}, false
		}
		params := make([]Api_Param_Def, pcnt, ctx.arena)
		for pi := 0; pi < pcnt && d.ok; pi += 1 {
			params[pi] = Api_Param_Def{
				name     = sdec_str(&d),
				type_src = sdec_str(&d),
				loc      = Param_Loc(sdec_int(&d)),
			}
		}
		op.params = params
		ccnt := int(sdec_int(&d))
		if !d.ok || ccnt < 0 || ccnt > 64 {
			return "", "", {}, false
		}
		caps := make([]string, ccnt, ctx.arena)
		for ci := 0; ci < ccnt && d.ok; ci += 1 {
			caps[ci] = sdec_str(&d)
		}
		op.cap_effects = caps
		fcnt := int(sdec_int(&d))
		if !d.ok || fcnt < 0 || fcnt > 64 {
			return "", "", {}, false
		}
		fails := make([]Api_Fail_Def, fcnt, ctx.arena)
		for fi := 0; fi < fcnt && d.ok; fi += 1 {
			tsrc := sdec_str(&d)
			rcnt := int(sdec_int(&d))
			if !d.ok || rcnt < 0 || rcnt > 64 {
				return "", "", {}, false
			}
			restr := make([]string, rcnt, ctx.arena)
			for ri := 0; ri < rcnt && d.ok; ri += 1 {
				restr[ri] = sdec_str(&d)
			}
			fails[fi] = Api_Fail_Def{type_src = tsrc, restricted = restr}
		}
		op.fails = fails
		ops[oi] = op
	}
	spec.ops = ops
	return role, target_group, spec, d.ok
}

// ============================================================================
// Querying `sema_type_info` for Cross-Module `#schema.httpStatus`
// ============================================================================

@(private = "package")
extract_http_status_from_attrs :: proc(ctx: ^m.Context, attrs: []m.Attr_Info) -> (i64, bool) {
	for a in attrs {
		short := attr_short_name(a.name)
		if short == "httpStatus" || short == "status" {
			if v, vok := extract_named_int(ctx, a.raw_args, "code"); vok {
				return v, true
			}
			if v, vok := extract_named_int(ctx, a.raw_args, "status"); vok {
				return v, true
			}
			if v, vok := parse_leading_int(strings.trim_space(a.raw_args)); vok {
				return v, true
			}
		}
	}
	return 0, false
}

@(private = "file")
resolve_error_enum :: proc(
	ctx: ^m.Context,
	type_src: string,
	restricted: []string,
) -> (Resolved_Error_Enum, bool) {
	ti, ok := m.sema_type_info(ctx, type_src)
	if !ok || ti.kind != "enum" {
		return {}, false
	}
	enum_default_st, has_enum_default := extract_http_status_from_attrs(ctx, ti.attrs)
	ctors := make([dynamic]Error_Ctor_Status, ctx.arena)
	for c in ti.ctors {
		if len(restricted) > 0 && !slice_contains_str(restricted, c.name) {
			continue
		}
		st, has_st := extract_http_status_from_attrs(ctx, c.attrs)
		if !has_st && has_enum_default {
			st = enum_default_st
			has_st = true
		}
		append(&ctors, Error_Ctor_Status{
			name        = c.name,
			field_count = len(c.fields),
			has_status  = has_st,
			status      = st if has_st else 500,
		})
	}
	return Resolved_Error_Enum{
		type_src   = type_src,
		restricted = restricted,
		ctors      = ctors[:],
	}, true
}

// ============================================================================
// Group & Effect Row Helpers
// ============================================================================

@(private = "file")
group_has_ops :: proc(spec: ^Http_Api_Spec, gname: string) -> bool {
	for op in spec.ops {
		if op.group == gname {
			return true
		}
	}
	return false
}

@(private = "file")
find_group_def :: proc(spec: ^Http_Api_Spec, gname: string) -> (Api_Group_Def, bool) {
	for g in spec.groups {
		if g.name == gname {
			return g, true
		}
	}
	return {}, false
}

@(private = "file")
group_collect_dispatch_effects :: proc(ctx: ^m.Context, spec: ^Http_Api_Spec, g: Api_Group_Def) -> []string {
	effs := make([dynamic]string, ctx.arena)
	append(&effs, spec.effect_name)
	append(&effs, "Async")
	for op in spec.ops {
		if op.group != g.name {
			continue
		}
		for ce in op.cap_effects {
			if !slice_contains_str(effs[:], ce) {
				append(&effs, ce)
			}
		}
	}
	for et in g.err_types {
		fe := strings.concatenate({"Fail<", et, ">"}, ctx.arena)
		if !slice_contains_str(effs[:], fe) {
			append(&effs, fe)
		}
	}
	return effs[:]
}

@(private = "file")
group_collect_handled_domain_fails :: proc(ctx: ^m.Context, spec: ^Http_Api_Spec, g: Api_Group_Def) -> []Api_Fail_Def {
	// Collect domain Fail<E> from ops in group `g`, EXCLUDING error types owned by `g.err_types`
	// (because group errors propagate out of dispatch<Group> to httpHandler's group boundary!).
	out := make([dynamic]Api_Fail_Def, ctx.arena)
	for op in spec.ops {
		if op.group != g.name {
			continue
		}
		for f in op.fails {
			if slice_contains_str(g.err_types, f.type_src) {
				continue
			}
			// Merge by type_src
			merged := false
			for &ex in out {
				if ex.type_src == f.type_src {
					merged = true
					if len(ex.restricted) == 0 || len(f.restricted) == 0 {
						ex.restricted = nil
					} else {
						comb := make([dynamic]string, ctx.arena)
						for r in ex.restricted {
							append(&comb, r)
						}
						for r in f.restricted {
							if !slice_contains_str(comb[:], r) {
								append(&comb, r)
							}
						}
						ex.restricted = comb[:]
					}
					break
				}
			}
			if !merged {
				append(&out, f)
			}
		}
	}
	return out[:]
}

@(private = "file")
emit_export_kw_api :: proc(cb: ^m.Code_Builder, is_exported: bool) {
	if is_exported {
		m.cb_str(cb, "export ")
	}
}

@(private = "file")
emit_expand_attr :: proc(cb: ^m.Code_Builder, alias: string, payload: string) {
	m.cb_byte(cb, '#')
	if len(alias) > 0 {
		m.cb_str(cb, alias)
		m.cb_byte(cb, '.')
	}
	m.cb_str(cb, "_apiExpand(")
	m.cb_quoted(cb, payload)
	m.cb_line(cb, ")")
}

// ============================================================================
// Signature Emitters (Shared between Phase 1 Stubs & Phase 2 Replacements)
// ============================================================================

@(private = "file")
emit_dispatch_sig :: proc(cb: ^m.Code_Builder, ctx: ^m.Context, spec: ^Http_Api_Spec, g: Api_Group_Def) {
	emit_export_kw_api(cb, spec.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, group_dispatch_fn_name(ctx, spec, g.name))
	m.cb_str(cb, "(route: ")
	m.cb_str(cb, group_route_type_name(ctx, spec, g.name))
	m.cb_str(cb, ") -> ")
	m.cb_str(cb, group_reply_type_name(ctx, spec, g.name))
	m.cb_str(cb, " ! {")
	effs := group_collect_dispatch_effects(ctx, spec, g)
	for e, i in effs {
		if i > 0 {
			m.cb_str(cb, ", ")
		}
		m.cb_str(cb, e)
	}
	m.cb_line(cb, "}")
}

@(private = "file")
emit_http_handler_sig :: proc(cb: ^m.Code_Builder, ctx: ^m.Context, spec: ^Http_Api_Spec) {
	emit_export_kw_api(cb, spec.is_exported)
	m.cb_str(cb, "fn ")
	m.cb_str(cb, api_fn_name(ctx, spec, "httpHandler"))
	m.cb_line(cb, "(groups: {")
	for g in spec.groups {
		if !group_has_ops(spec, g.name) {
			continue
		}
		m.cb_str(cb, "    ")
		m.cb_str(cb, g.name)
		m.cb_str(cb, ": (exp_http_rt.HttpRequest, ")
		m.cb_str(cb, group_route_type_name(ctx, spec, g.name))
		m.cb_str(cb, ") -> ")
		m.cb_str(cb, group_reply_type_name(ctx, spec, g.name))
		m.cb_str(cb, " ! {Async")
		for et in g.err_types {
			m.cb_str(cb, ", Fail<")
			m.cb_str(cb, et)
			m.cb_byte(cb, '>')
		}
		m.cb_line(cb, " | e},")
	}
	m.cb_line(cb, "}) -> { prefix: String, handle: (exp_http_rt.HttpRequest) -> exp_http_rt.HttpResponse ! {Async | e} }")
}

// ============================================================================
// Phase 1 (Syntax): Emit Full Types/Client Effect + Type-Exact Stubs
// ============================================================================

@(private = "file")
handle_http_api :: proc(ctx: ^m.Context) {
	if ctx.phase != .Syntax {
		return
	}
	spec, ok := parse_http_api_effect(ctx, ctx.target_node, true)
	if !ok {
		m.emit_error(
			ctx,
			"api/invalid-target",
			ctx.call_span,
			"#http.api can only be applied to an effect declaration",
		)
		return
	}
	if len(spec.ops) == 0 {
		m.emit_error(
			ctx,
			"api/empty-api",
			ctx.call_span,
			"#http.api effect must declare at least one HTTP route operation (#http.get/#http.post/#http.put/#http.patch/#http.delete)",
		)
		return
	}

	alias := extract_invoke_alias(ctx)
	m.add_hygienic_import(ctx, "exp_http_rt", "exp/http")
	m.add_hygienic_import(ctx, "exp_schema_rt", "exp/schema")

	// 1. Group Route Enums + Group Reply Structs
	{
		cb: m.Code_Builder
		m.code_builder_init(&cb, ctx, 1024)
		for g in spec.groups {
			if !group_has_ops(&spec, g.name) {
				continue
			}
			emit_export_kw_api(&cb, spec.is_exported)
			m.cb_str(&cb, "enum ")
			m.cb_line(&cb, group_route_type_name(ctx, &spec, g.name))
			for op in spec.ops {
				if op.group != g.name {
					continue
				}
				m.cb_str(&cb, "    ")
				m.cb_str(&cb, op_ctor_name(ctx, op.name))
				if len(op.params) > 0 {
					m.cb_byte(&cb, '(')
					for p, pi in op.params {
						if pi > 0 {
							m.cb_str(&cb, ", ")
						}
						m.cb_str(&cb, p.name)
						m.cb_str(&cb, ": ")
						m.cb_str(&cb, p.type_src)
					}
					m.cb_byte(&cb, ')')
				}
				m.cb_byte(&cb, '\n')
			}
			m.cb_line(&cb, "end\n")

			emit_export_kw_api(&cb, spec.is_exported)
			m.cb_str(&cb, "struct ")
			m.cb_line(&cb, group_reply_type_name(ctx, &spec, g.name))
			m.cb_line(&cb, "    resp: exp_http_rt.HttpResponse")
			m.cb_line(&cb, "end\n")
		}
		m.append_decl(ctx, m.cb_string(&cb))
	}

	// 2. Generated Client Effect `<Name>Http`
	{
		cb: m.Code_Builder
		m.code_builder_init(&cb, ctx, 1024)
		emit_export_kw_api(&cb, spec.is_exported)
		m.cb_str(&cb, "effect ")
		m.cb_line(&cb, client_effect_name(ctx, &spec))
		for op in spec.ops {
			m.cb_str(&cb, "    ")
			m.cb_str(&cb, op.name)
			m.cb_byte(&cb, '(')
			pidx := 0
			for p in op.params {
				if pidx > 0 {
					m.cb_str(&cb, ", ")
				}
				m.cb_str(&cb, p.name)
				m.cb_str(&cb, ": ")
				m.cb_str(&cb, p.type_src)
				pidx += 1
			}
			if op.idem == .Key_Required {
				if pidx > 0 {
					m.cb_str(&cb, ", ")
				}
				m.cb_str(&cb, "key: exp_http_rt.IdempotencyKey")
			}
			m.cb_str(&cb, ") -> ")
			m.cb_str(&cb, op.ret_type)
			m.cb_str(&cb, " ! {Async")

			seen_err_types := make([dynamic]string, ctx.arena)
			for f in op.fails {
				m.cb_str(&cb, ", Fail<")
				m.cb_str(&cb, f.type_src)
				if len(f.restricted) > 0 {
					m.cb_byte(&cb, '[')
					for r, ri in f.restricted {
						if ri > 0 {
							m.cb_str(&cb, ", ")
						}
						m.cb_str(&cb, r)
					}
					m.cb_byte(&cb, ']')
				}
				m.cb_byte(&cb, '>')
				append(&seen_err_types, f.type_src)
			}
			if gd, gok := find_group_def(&spec, op.group); gok {
				for et in gd.err_types {
					if !slice_contains_str(seen_err_types[:], et) {
						m.cb_str(&cb, ", Fail<")
						m.cb_str(&cb, et)
						m.cb_byte(&cb, '>')
						append(&seen_err_types, et)
					}
				}
			}
			m.cb_line(&cb, ", Fail<exp_http_rt.RemoteError>}")
		}
		m.cb_line(&cb, "end\n")
		m.append_decl(ctx, m.cb_string(&cb))
	}

	// 3. Group Dispatcher Stubs (`dispatchDefault`, `dispatchMember`, ...)
	for g in spec.groups {
		if !group_has_ops(&spec, g.name) {
			continue
		}
		cb: m.Code_Builder
		m.code_builder_init(&cb, ctx, 512)
		payload := encode_expand_payload(ctx, "dispatch", g.name, &spec)
		emit_expand_attr(&cb, alias, payload)
		emit_dispatch_sig(&cb, ctx, &spec, g)
		m.cb_line(&cb, "    _ = route")
		m.cb_line(&cb, "    panic(\"__exp_http_api_unexpanded\")")
		m.cb_line(&cb, "end\n")
		m.append_decl(ctx, m.cb_string(&cb))
	}

	// 4. `httpHandler` Stub
	{
		cb: m.Code_Builder
		m.code_builder_init(&cb, ctx, 512)
		payload := encode_expand_payload(ctx, "httpHandler", "", &spec)
		emit_expand_attr(&cb, alias, payload)
		emit_http_handler_sig(&cb, ctx, &spec)
		m.cb_line(&cb, "    _ = groups")
		m.cb_line(&cb, "    panic(\"__exp_http_api_unexpanded\")")
		m.cb_line(&cb, "end\n")
		m.append_decl(ctx, m.cb_string(&cb))
	}

	// 5. Client Handler Stub (`ProjectsHttpClient`) + Final `httpClient` / `testClient` / `testClientWith`
	{
		cb: m.Code_Builder
		m.code_builder_init(&cb, ctx, 1024)
		payload := encode_expand_payload(ctx, "httpClientHandler", "", &spec)
		emit_expand_attr(&cb, alias, payload)
		emit_export_kw_api(&cb, spec.is_exported)
		m.cb_str(&cb, "handler ")
		m.cb_str(&cb, client_handler_name(ctx, &spec))
		m.cb_str(&cb, "(cfg: exp_http_rt.HttpClientConfig): ")
		m.cb_line(&cb, client_effect_name(ctx, &spec))
		for op in spec.ops {
			m.cb_str(&cb, "    fn ")
			m.cb_str(&cb, op.name)
			m.cb_byte(&cb, '(')
			pidx := 0
			for p in op.params {
				if pidx > 0 {
					m.cb_str(&cb, ", ")
				}
				m.cb_str(&cb, p.name)
				pidx += 1
			}
			if op.idem == .Key_Required {
				if pidx > 0 {
					m.cb_str(&cb, ", ")
				}
				m.cb_str(&cb, "key")
			}
			m.cb_line(&cb, ")")
			m.cb_line(&cb, "        _ = cfg")
			for p in op.params {
				m.cb_str(&cb, "        _ = ")
				m.cb_line(&cb, p.name)
			}
			if op.idem == .Key_Required {
				m.cb_line(&cb, "        _ = key")
			}
			m.cb_line(&cb, "        panic(\"__exp_http_api_unexpanded\")")
			m.cb_line(&cb, "    end")
		}
		m.cb_line(&cb, "end\n")
		m.append_decl(ctx, m.cb_string(&cb))
	}

	{
		cb: m.Code_Builder
		m.code_builder_init(&cb, ctx, 512)
		eff_ty := client_effect_name(ctx, &spec)
		hdl_name := client_handler_name(ctx, &spec)

		emit_export_kw_api(&cb, spec.is_exported)
		m.cb_str(&cb, "fn ")
		m.cb_str(&cb, api_fn_name(ctx, &spec, "httpClient"))
		m.cb_str(&cb, "(cfg: exp_http_rt.HttpClientConfig) -> Handler<")
		m.cb_str(&cb, eff_ty)
		m.cb_line(&cb, ">")
		m.cb_str(&cb, "    ")
		m.cb_str(&cb, hdl_name)
		m.cb_line(&cb, "(cfg)")
		m.cb_line(&cb, "end\n")

		emit_export_kw_api(&cb, spec.is_exported)
		m.cb_str(&cb, "fn ")
		m.cb_str(&cb, api_fn_name(ctx, &spec, "testClient"))
		m.cb_str(&cb, "(mounted: exp_http_rt.MountedHandler) -> Handler<")
		m.cb_str(&cb, eff_ty)
		m.cb_line(&cb, ">")
		m.cb_str(&cb, "    ")
		m.cb_str(&cb, hdl_name)
		m.cb_line(&cb, "({")
		m.cb_line(&cb, "        baseUrl: \"\",")
		m.cb_line(&cb, "        prepare: exp_http_rt.identityRequest,")
		m.cb_line(&cb, "        retry: exp_http_rt.defaultRetryConfig(),")
		m.cb_line(&cb, "        send: Some(exp_http_rt.mountedTransport(mounted)),")
		m.cb_line(&cb, "        faults: None,")
		m.cb_line(&cb, "    })")
		m.cb_line(&cb, "end\n")

		emit_export_kw_api(&cb, spec.is_exported)
		m.cb_str(&cb, "fn ")
		m.cb_str(&cb, api_fn_name(ctx, &spec, "testClientWith"))
		m.cb_str(&cb, "(mounted: exp_http_rt.MountedHandler, cfg: exp_http_rt.HttpClientConfig) -> Handler<")
		m.cb_str(&cb, eff_ty)
		m.cb_line(&cb, ">")
		m.cb_str(&cb, "    ")
		m.cb_str(&cb, hdl_name)
		m.cb_line(&cb, "({ ...cfg, send: Some(exp_http_rt.mountedTransport(mounted)) })")
		m.cb_line(&cb, "end\n")

		m.append_decl(ctx, m.cb_string(&cb))
	}

	// 6. `openApi` Stub
	{
		cb: m.Code_Builder
		m.code_builder_init(&cb, ctx, 256)
		payload := encode_expand_payload(ctx, "openApi", "", &spec)
		emit_expand_attr(&cb, alias, payload)
		emit_export_kw_api(&cb, spec.is_exported)
		m.cb_str(&cb, "fn ")
		m.cb_str(&cb, api_fn_name(ctx, &spec, "openApi"))
		m.cb_line(&cb, "(title: String, version: String) -> String")
		m.cb_line(&cb, "    _ = title")
		m.cb_line(&cb, "    _ = version")
		m.cb_line(&cb, "    \"\"")
		m.cb_line(&cb, "end\n")
		m.append_decl(ctx, m.cb_string(&cb))
	}
}

// ============================================================================
// Phase 2 (Semantic_Transform): Full Specialized Code Generation
// ============================================================================

@(private = "file")
handle_http_api_expand :: proc(ctx: ^m.Context) {
	if ctx.phase != .Semantic_Transform {
		return
	}
	if !m.ast_valid(ctx, ctx.invoke_node) {
		return
	}
	ch := m.ast_children(ctx, ctx.invoke_node)
	if len(ch) == 0 {
		return
	}
	raw_payload, sok := m.ast_lit_string(ctx, ch[0])
	if !sok || len(raw_payload) == 0 {
		return
	}
	role, target_group, spec, dok := decode_expand_payload(ctx, raw_payload)
	if !dok {
		return
	}

	if role == "dispatch" {
		if g, gok := find_group_def(&spec, target_group); gok {
			m.set_replacement(ctx, gen_dispatch_fn(ctx, &spec, g))
		}
	} else if role == "httpHandler" {
		m.set_replacement(ctx, gen_http_handler_fn(ctx, &spec))
	} else if role == "httpClientHandler" {
		m.set_replacement(ctx, gen_client_handler(ctx, &spec))
	} else if role == "openApi" {
		m.set_replacement(ctx, gen_openapi_fn(ctx, &spec))
	}
}

// ============================================================================
// Codegen Helpers: Direct Schema Encode / Decode (ZERO `JsonCodec` Records!)
// ============================================================================

@(private = "file")
emit_json_encode_expr :: proc(cb: ^m.Code_Builder, ty: string, val_expr: string, is_wire: bool, depth: int) {
	t := strings.trim_space(ty)
	if t == "Unit" {
		m.cb_str(cb, "\"null\"")
		return
	}
	if t == "String" {
		m.cb_str(cb, "exp_schema_rt.encodeStr(")
		m.cb_str(cb, val_expr)
		m.cb_byte(cb, ')')
		return
	}
	if t == "Int" {
		m.cb_str(cb, "exp_schema_rt.encodeInt(")
		m.cb_str(cb, val_expr)
		m.cb_byte(cb, ')')
		return
	}
	if t == "Float" {
		m.cb_str(cb, "exp_schema_rt.encodeFloat(")
		m.cb_str(cb, val_expr)
		m.cb_byte(cb, ')')
		return
	}
	if t == "Bool" {
		m.cb_str(cb, "exp_schema_rt.encodeBool(")
		m.cb_str(cb, val_expr)
		m.cb_byte(cb, ')')
		return
	}
	if inner, ok := split_generic_1(t, "List"); ok {
		vname := "hx_e0" if depth == 0 else ("hx_e1" if depth == 1 else "hx_e2")
		m.cb_str(cb, "exp_schema_rt.encodeList(")
		m.cb_str(cb, val_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, vname)
		m.cb_str(cb, " => ")
		emit_json_encode_expr(cb, inner, vname, is_wire, depth + 1)
		m.cb_byte(cb, ')')
		return
	}
	if inner, ok := split_generic_1(t, "Option"); ok {
		vname := "hx_o0" if depth == 0 else ("hx_o1" if depth == 1 else "hx_o2")
		m.cb_str(cb, "exp_schema_rt.encodeOption(")
		m.cb_str(cb, val_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, vname)
		m.cb_str(cb, " => ")
		emit_json_encode_expr(cb, inner, vname, is_wire, depth + 1)
		m.cb_byte(cb, ')')
		return
	}
	if vty, ok := split_map_value_type(t); ok {
		vname := "hx_m0" if depth == 0 else ("hx_m1" if depth == 1 else "hx_m2")
		m.cb_str(cb, "exp_schema_rt.encodeMap(")
		m.cb_str(cb, val_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, vname)
		m.cb_str(cb, " => ")
		emit_json_encode_expr(cb, vty, vname, is_wire, depth + 1)
		m.cb_byte(cb, ')')
		return
	}
	m.cb_byte(cb, '(')
	m.cb_str(cb, val_expr)
	m.cb_str(cb, ").encodeWireJson()" if is_wire else ").encodePublicJson()")
}

@(private = "file")
emit_json_decode_at_expr :: proc(cb: ^m.Code_Builder, ty: string, jval: string, path_expr: string, opts_expr: string, depth: int) {
	t := strings.trim_space(ty)
	if t == "Unit" {
		m.cb_str(cb, "exp_schema_rt.decodeUnit(")
		m.cb_str(cb, jval)
		m.cb_str(cb, ", ")
		m.cb_str(cb, path_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, opts_expr)
		m.cb_byte(cb, ')')
		return
	}
	if t == "String" {
		m.cb_str(cb, "exp_schema_rt.decodeStr(")
		m.cb_str(cb, jval)
		m.cb_str(cb, ", ")
		m.cb_str(cb, path_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, opts_expr)
		m.cb_byte(cb, ')')
		return
	}
	if t == "Int" {
		m.cb_str(cb, "exp_schema_rt.decodeInt(")
		m.cb_str(cb, jval)
		m.cb_str(cb, ", ")
		m.cb_str(cb, path_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, opts_expr)
		m.cb_byte(cb, ')')
		return
	}
	if t == "Float" {
		m.cb_str(cb, "exp_schema_rt.decodeFloat(")
		m.cb_str(cb, jval)
		m.cb_str(cb, ", ")
		m.cb_str(cb, path_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, opts_expr)
		m.cb_byte(cb, ')')
		return
	}
	if t == "Bool" {
		m.cb_str(cb, "exp_schema_rt.decodeBool(")
		m.cb_str(cb, jval)
		m.cb_str(cb, ", ")
		m.cb_str(cb, path_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, opts_expr)
		m.cb_byte(cb, ')')
		return
	}
	if inner, ok := split_generic_1(t, "List"); ok {
		vn := "hx_lv0" if depth == 0 else "hx_lv1"
		pn := "hx_lp0" if depth == 0 else "hx_lp1"
		on := "hx_lo0" if depth == 0 else "hx_lo1"
		m.cb_str(cb, "exp_schema_rt.decodeList(")
		m.cb_str(cb, jval)
		m.cb_str(cb, ", ")
		m.cb_str(cb, path_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, opts_expr)
		m.cb_str(cb, ", (")
		m.cb_str(cb, vn)
		m.cb_str(cb, ", ")
		m.cb_str(cb, pn)
		m.cb_str(cb, ", ")
		m.cb_str(cb, on)
		m.cb_str(cb, ") => ")
		emit_json_decode_at_expr(cb, inner, vn, pn, on, depth + 1)
		m.cb_byte(cb, ')')
		return
	}
	if inner, ok := split_generic_1(t, "Option"); ok {
		vn := "hx_ov0" if depth == 0 else "hx_ov1"
		pn := "hx_op0" if depth == 0 else "hx_op1"
		on := "hx_oo0" if depth == 0 else "hx_oo1"
		m.cb_str(cb, "exp_schema_rt.decodeOption(")
		m.cb_str(cb, jval)
		m.cb_str(cb, ", ")
		m.cb_str(cb, path_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, opts_expr)
		m.cb_str(cb, ", (")
		m.cb_str(cb, vn)
		m.cb_str(cb, ", ")
		m.cb_str(cb, pn)
		m.cb_str(cb, ", ")
		m.cb_str(cb, on)
		m.cb_str(cb, ") => ")
		emit_json_decode_at_expr(cb, inner, vn, pn, on, depth + 1)
		m.cb_byte(cb, ')')
		return
	}
	if vty, ok := split_map_value_type(t); ok {
		vn := "hx_mv0" if depth == 0 else "hx_mv1"
		pn := "hx_mp0" if depth == 0 else "hx_mp1"
		on := "hx_mo0" if depth == 0 else "hx_mo1"
		m.cb_str(cb, "exp_schema_rt.decodeMap(")
		m.cb_str(cb, jval)
		m.cb_str(cb, ", ")
		m.cb_str(cb, path_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, opts_expr)
		m.cb_str(cb, ", (")
		m.cb_str(cb, vn)
		m.cb_str(cb, ", ")
		m.cb_str(cb, pn)
		m.cb_str(cb, ", ")
		m.cb_str(cb, on)
		m.cb_str(cb, ") => ")
		emit_json_decode_at_expr(cb, vty, vn, pn, on, depth + 1)
		m.cb_byte(cb, ')')
		return
	}
	m.cb_str(cb, t)
	m.cb_str(cb, ".decodeAt(")
	m.cb_str(cb, jval)
	m.cb_str(cb, ", ")
	m.cb_str(cb, path_expr)
	m.cb_str(cb, ", ")
	m.cb_str(cb, opts_expr)
	m.cb_byte(cb, ')')
}

@(private = "file")
emit_json_decode_str_expr :: proc(cb: ^m.Code_Builder, ty: string, raw_expr: string) {
	t := strings.trim_space(ty)
	if t == "Unit" {
		m.cb_str(cb, "()")
		return
	}
	if is_primitive_type(t) ||
	   strings.has_prefix(t, "List<") ||
	   strings.has_prefix(t, "Option<") ||
	   strings.has_prefix(t, "Map<") {
		parsed := strings.concatenate({"exp_schema_rt.parseJson(", raw_expr, ")"}, cb.ctx.arena)
		emit_json_decode_at_expr(cb, t, parsed, "\"\"", "exp_schema_rt.defaultDecodeOptions()", 0)
		return
	}
	m.cb_str(cb, t)
	m.cb_str(cb, ".decodeJson(")
	m.cb_str(cb, raw_expr)
	m.cb_byte(cb, ')')
}

@(private = "file")
emit_str_param_decode_expr :: proc(cb: ^m.Code_Builder, ty: string, raw_expr: string, pname: string) {
	t := strings.trim_space(ty)
	if t == "String" {
		m.cb_str(cb, raw_expr)
		return
	}
	if t == "Int" {
		m.cb_str(cb, "exp_schema_rt.decodeIntFromStr(")
		m.cb_str(cb, raw_expr)
		m.cb_str(cb, ", ")
		m.cb_quoted(cb, pname)
		m.cb_byte(cb, ')')
		return
	}
	if t == "Float" {
		m.cb_str(cb, "exp_schema_rt.decodeFloatFromStr(")
		m.cb_str(cb, raw_expr)
		m.cb_str(cb, ", ")
		m.cb_quoted(cb, pname)
		m.cb_byte(cb, ')')
		return
	}
	if t == "Bool" {
		m.cb_str(cb, "exp_schema_rt.decodeBoolFromStr(")
		m.cb_str(cb, raw_expr)
		m.cb_str(cb, ", ")
		m.cb_quoted(cb, pname)
		m.cb_byte(cb, ')')
		return
	}
	m.cb_str(cb, t)
	m.cb_str(cb, ".decodeStr(")
	m.cb_str(cb, raw_expr)
	m.cb_byte(cb, ')')
}

@(private = "file")
emit_str_param_encode_expr :: proc(cb: ^m.Code_Builder, ty: string, val_expr: string) {
	t := strings.trim_space(ty)
	if t == "String" {
		m.cb_str(cb, val_expr)
		return
	}
	if t == "Int" || t == "Float" {
		m.cb_str(cb, "show(")
		m.cb_str(cb, val_expr)
		m.cb_byte(cb, ')')
		return
	}
	if t == "Bool" {
		m.cb_str(cb, "if ")
		m.cb_str(cb, val_expr)
		m.cb_str(cb, " then \"true\" else \"false\" end")
		return
	}
	m.cb_byte(cb, '(')
	m.cb_str(cb, val_expr)
	m.cb_str(cb, ").encodeStr()")
}

@(private = "file")
emit_fail_catch_clauses :: proc(cb: ^m.Code_Builder, indent: string, enums: []Resolved_Error_Enum) {
	for re in enums {
		for c in re.ctors {
			m.cb_str(cb, indent)
			m.cb_str(cb, "fail(")
			m.cb_str(cb, re.type_src)
			m.cb_byte(cb, '.')
			m.cb_str(cb, c.name)
			if c.field_count > 0 {
				m.cb_byte(cb, '(')
				for fi := 0; fi < c.field_count; fi += 1 {
					if fi > 0 {
						m.cb_str(cb, ", ")
					}
					m.cb_str(cb, "hx_ef")
					m.cb_i64(cb, i64(fi))
				}
				m.cb_byte(cb, ')')
			}
			m.cb_str(cb, ") => exp_http_rt.jsonResponse(")
			m.cb_i64(cb, c.status)
			m.cb_str(cb, ", ")
			m.cb_str(cb, re.type_src)
			m.cb_byte(cb, '.')
			m.cb_str(cb, c.name)
			if c.field_count > 0 {
				m.cb_byte(cb, '(')
				for fi := 0; fi < c.field_count; fi += 1 {
					if fi > 0 {
						m.cb_str(cb, ", ")
					}
					m.cb_str(cb, "hx_ef")
					m.cb_i64(cb, i64(fi))
				}
				m.cb_byte(cb, ')')
			}
			m.cb_line(cb, ".encodePublicJson())")
		}
	}
}

// ============================================================================
// Phase 2 Generator 1: `dispatch<Group>`
// ============================================================================

@(private = "file")
gen_dispatch_fn :: proc(ctx: ^m.Context, spec: ^Http_Api_Spec, g: Api_Group_Def) -> string {
	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, 1024)

	handled_fails := group_collect_handled_domain_fails(ctx, spec, g)
	resolved := make([dynamic]Resolved_Error_Enum, ctx.arena)
	for hf in handled_fails {
		if re, ok := resolve_error_enum(ctx, hf.type_src, hf.restricted); ok && len(re.ctors) > 0 {
			append(&resolved, re)
		}
	}

	emit_dispatch_sig(&cb, ctx, spec, g)
	if len(resolved) > 0 {
		m.cb_line(&cb, "    hx_resp = handle")
		m.cb_line(&cb, "        match route with")
	} else {
		m.cb_line(&cb, "    hx_resp = match route with")
	}

	arm_ind := "            " if len(resolved) > 0 else "        "
	body_ind := "                " if len(resolved) > 0 else "            "
	route_ty := group_route_type_name(ctx, spec, g.name)

	for op in spec.ops {
		if op.group != g.name {
			continue
		}
		m.cb_str(&cb, arm_ind)
		m.cb_str(&cb, route_ty)
		m.cb_byte(&cb, '.')
		m.cb_str(&cb, op_ctor_name(ctx, op.name))
		if len(op.params) > 0 {
			m.cb_byte(&cb, '(')
			for p, pi in op.params {
				if pi > 0 {
					m.cb_str(&cb, ", ")
				}
				m.cb_str(&cb, "hx_p_")
				m.cb_str(&cb, p.name)
			}
			m.cb_byte(&cb, ')')
		}
		m.cb_line(&cb, " then")

		m.cb_str(&cb, body_ind)
		if op.ret_type == "Unit" {
			m.cb_str(&cb, spec.effect_name)
			m.cb_byte(&cb, '.')
			m.cb_str(&cb, op.name)
			m.cb_byte(&cb, '(')
			for p, pi in op.params {
				if pi > 0 {
					m.cb_str(&cb, ", ")
				}
				m.cb_str(&cb, "hx_p_")
				m.cb_str(&cb, p.name)
			}
			m.cb_line(&cb, ")")
			m.cb_str(&cb, body_ind)
			if op.status == 204 {
				m.cb_line(&cb, "exp_http_rt.noContent()")
			} else {
				m.cb_str(&cb, "exp_http_rt.jsonResponse(")
				m.cb_i64(&cb, op.status)
				m.cb_line(&cb, ", \"\")")
			}
		} else {
			m.cb_str(&cb, "hx_out = ")
			m.cb_str(&cb, spec.effect_name)
			m.cb_byte(&cb, '.')
			m.cb_str(&cb, op.name)
			m.cb_byte(&cb, '(')
			for p, pi in op.params {
				if pi > 0 {
					m.cb_str(&cb, ", ")
				}
				m.cb_str(&cb, "hx_p_")
				m.cb_str(&cb, p.name)
			}
			m.cb_line(&cb, ")")
			m.cb_str(&cb, body_ind)
			m.cb_str(&cb, "exp_http_rt.jsonResponse(")
			m.cb_i64(&cb, op.status)
			m.cb_str(&cb, ", ")
			emit_json_encode_expr(&cb, op.ret_type, "hx_out", false, 0)
			m.cb_line(&cb, ")")
		}
	}

	if len(resolved) > 0 {
		m.cb_line(&cb, "        end")
		m.cb_line(&cb, "    with")
		emit_fail_catch_clauses(&cb, "        ", resolved[:])
		m.cb_line(&cb, "    end")
	} else {
		m.cb_line(&cb, "    end")
	}

	m.cb_str(&cb, "    ")
	m.cb_str(&cb, group_reply_type_name(ctx, spec, g.name))
	m.cb_line(&cb, " { resp: hx_resp }")
	m.cb_line(&cb, "end")
	return m.cb_string(&cb)
}

// ============================================================================
// Phase 2 Generator 2: Static Prefix + Method + Segment `httpHandler`
// ============================================================================

@(private = "file")
Route_Bucket :: struct {
	norm_key:    string,
	segs:        []Path_Seg,
	is_static:   bool,
	has_wild:    bool,
	ops:         [dynamic]int, // indices into spec.ops
}

@(private = "file")
Group_Resolved_Entry :: struct {
	name:  string,
	enums: []Resolved_Error_Enum,
}

@(private = "file")
Param_Var_Entry :: struct {
	name:     string,
	var_name: string,
}

@(private = "file")
lookup_group_resolved :: proc(entries: []Group_Resolved_Entry, gname: string) -> []Resolved_Error_Enum {
	for e in entries {
		if e.name == gname {
			return e.enums
		}
	}
	return nil
}

@(private = "file")
lookup_param_var :: proc(entries: []Param_Var_Entry, pname: string) -> string {
	for e in entries {
		if e.name == pname {
			return e.var_name
		}
	}
	return ""
}

@(private = "file")
emit_op_invocation_in_handler :: proc(
	cb: ^m.Code_Builder,
	ctx: ^m.Context,
	spec: ^Http_Api_Spec,
	op: Api_Op_Def,
	group_resolved: []Group_Resolved_Entry,
	ind: string,
	raw_param_vars: []Param_Var_Entry,
) {
	// Emit step-by-step decoding of path/query/header/body params using tryDecode
	emit_inner_dispatch := proc(
		cb: ^m.Code_Builder,
		ctx: ^m.Context,
		spec: ^Http_Api_Spec,
		op: Api_Op_Def,
		group_resolved: []Group_Resolved_Entry,
		ind: string,
	) {
		g_errs := lookup_group_resolved(group_resolved, op.group)
		route_ty := group_route_type_name(ctx, spec, op.group)

		emit_call_expr := proc(cb: ^m.Code_Builder, ctx: ^m.Context, op: Api_Op_Def, route_ty: string) {
			m.cb_str(cb, "(groups.")
			m.cb_str(cb, op.group)
			m.cb_str(cb, ")(req, ")
			m.cb_str(cb, route_ty)
			m.cb_byte(cb, '.')
			m.cb_str(cb, op_ctor_name(ctx, op.name))
			if len(op.params) > 0 {
				m.cb_byte(cb, '(')
				for p, pi in op.params {
					if pi > 0 {
						m.cb_str(cb, ", ")
					}
					m.cb_str(cb, "hx_v_")
					m.cb_str(cb, p.name)
				}
				m.cb_byte(cb, ')')
			}
			m.cb_str(cb, ").resp")
		}

		if op.idem == .Key_Required {
			if len(g_errs) > 0 {
				m.cb_str(cb, ind)
				m.cb_line(cb, "hx_liveResp = handle")
				m.cb_str(cb, ind)
				m.cb_str(cb, "    ")
				emit_call_expr(cb, ctx, op, route_ty)
				m.cb_byte(cb, '\n')
				m.cb_str(cb, ind)
				m.cb_line(cb, "with")
				emit_fail_catch_clauses(cb, strings.concatenate({ind, "    "}, ctx.arena), g_errs)
				m.cb_str(cb, ind)
				m.cb_line(cb, "end")
			} else {
				m.cb_str(cb, ind)
				m.cb_str(cb, "hx_liveResp = ")
				emit_call_expr(cb, ctx, op, route_ty)
				m.cb_byte(cb, '\n')
			}
			m.cb_str(cb, ind)
			m.cb_line(cb, "match hx_idemKeyOpt with")
			m.cb_str(cb, ind)
			m.cb_line(cb, "    Some(hx_ik) then")
			m.cb_str(cb, ind)
			m.cb_line(cb, "        if hx_liveResp.status >= 200 and hx_liveResp.status < 300 then")
			m.cb_str(cb, ind)
			m.cb_line(cb, "            hx_idemCache.set(hx_idemCache.get().set(hx_ik.value(), hx_liveResp))")
			m.cb_str(cb, ind)
			m.cb_line(cb, "        end")
			m.cb_str(cb, ind)
			m.cb_line(cb, "    None then ()")
			m.cb_str(cb, ind)
			m.cb_line(cb, "end")
			m.cb_str(cb, ind)
			m.cb_line(cb, "hx_liveResp")
		} else if len(g_errs) > 0 {
			m.cb_str(cb, ind)
			m.cb_line(cb, "handle")
			m.cb_str(cb, ind)
			m.cb_str(cb, "    ")
			emit_call_expr(cb, ctx, op, route_ty)
			m.cb_byte(cb, '\n')
			m.cb_str(cb, ind)
			m.cb_line(cb, "with")
			emit_fail_catch_clauses(cb, strings.concatenate({ind, "    "}, ctx.arena), g_errs)
			m.cb_str(cb, ind)
			m.cb_line(cb, "end")
		} else {
			m.cb_str(cb, ind)
			emit_call_expr(cb, ctx, op, route_ty)
			m.cb_byte(cb, '\n')
		}
	}

	// Recursive param decoder nesting (clean, avoids early-return inside `do` block!)
	emit_param_chain :: proc(
		cb: ^m.Code_Builder,
		ctx: ^m.Context,
		spec: ^Http_Api_Spec,
		op: Api_Op_Def,
		pidx: int,
		group_resolved: []Group_Resolved_Entry,
		ind: string,
		raw_param_vars: []Param_Var_Entry,
		inner_fn: proc(^m.Code_Builder, ^m.Context, ^Http_Api_Spec, Api_Op_Def, []Group_Resolved_Entry, string),
	) {
		if pidx >= len(op.params) {
			inner_fn(cb, ctx, spec, op, group_resolved, ind)
			return
		}
		p := op.params[pidx]
		next_ind := strings.concatenate({ind, "    "}, ctx.arena)
		if p.loc == .Path {
			raw_var := lookup_param_var(raw_param_vars, p.name)
			if p.type_src == "String" {
				m.cb_str(cb, ind)
				m.cb_str(cb, "hx_v_")
				m.cb_str(cb, p.name)
				m.cb_str(cb, " = ")
				m.cb_line(cb, raw_var)
				emit_param_chain(cb, ctx, spec, op, pidx + 1, group_resolved, ind, raw_param_vars, inner_fn)
			} else {
				m.cb_str(cb, ind)
				m.cb_str(cb, "match exp_schema_rt.tryDecode(=> ")
				emit_str_param_decode_expr(cb, p.type_src, raw_var, p.name)
				m.cb_line(cb, ") with")
				m.cb_str(cb, next_ind)
				m.cb_line(cb, "exp_schema_rt.DecodeStep.ErrVal(hx_derr) then exp_http_rt.errorResponse(400, \"validation_failed\", hx_derr.format())")
				m.cb_str(cb, next_ind)
				m.cb_str(cb, "exp_schema_rt.DecodeStep.OkVal(hx_v_")
				m.cb_str(cb, p.name)
				m.cb_line(cb, ") then")
				emit_param_chain(cb, ctx, spec, op, pidx + 1, group_resolved, strings.concatenate({next_ind, "    "}, ctx.arena), raw_param_vars, inner_fn)
				m.cb_str(cb, ind)
				m.cb_line(cb, "end")
			}
		} else if p.loc == .Query {
			if p.type_src == "Map<String, String>" {
				m.cb_str(cb, ind)
				m.cb_str(cb, "hx_v_")
				m.cb_str(cb, p.name)
				m.cb_line(cb, " = req.query.toMap()")
				emit_param_chain(cb, ctx, spec, op, pidx + 1, group_resolved, ind, raw_param_vars, inner_fn)
			} else if strings.has_suffix(p.type_src, "QueryParams") {
				m.cb_str(cb, ind)
				m.cb_str(cb, "hx_v_")
				m.cb_str(cb, p.name)
				m.cb_line(cb, " = req.query")
				emit_param_chain(cb, ctx, spec, op, pidx + 1, group_resolved, ind, raw_param_vars, inner_fn)
			} else if inner, ok := split_generic_1(p.type_src, "Option"); ok {
				m.cb_str(cb, ind)
				m.cb_str(cb, "match req.query.get(")
				m.cb_quoted(cb, p.name)
				m.cb_line(cb, ") with")
				m.cb_str(cb, next_ind)
				m.cb_line(cb, "None then")
				m.cb_str(cb, next_ind)
				m.cb_str(cb, "    hx_v_")
				m.cb_str(cb, p.name)
				m.cb_str(cb, ": ")
				m.cb_str(cb, p.type_src)
				m.cb_line(cb, " = None")
				emit_param_chain(cb, ctx, spec, op, pidx + 1, group_resolved, strings.concatenate({next_ind, "    "}, ctx.arena), raw_param_vars, inner_fn)
				m.cb_str(cb, next_ind)
				m.cb_line(cb, "Some(hx_qraw) then")
				m.cb_str(cb, next_ind)
				m.cb_str(cb, "    match exp_schema_rt.tryDecode(=> ")
				emit_str_param_decode_expr(cb, inner, "hx_qraw", p.name)
				m.cb_line(cb, ") with")
				m.cb_str(cb, next_ind)
				m.cb_line(cb, "        exp_schema_rt.DecodeStep.ErrVal(hx_derr) then exp_http_rt.errorResponse(400, \"validation_failed\", hx_derr.format())")
				m.cb_str(cb, next_ind)
				m.cb_line(cb, "        exp_schema_rt.DecodeStep.OkVal(hx_qdec) then")
				m.cb_str(cb, next_ind)
				m.cb_str(cb, "            hx_v_")
				m.cb_str(cb, p.name)
				m.cb_line(cb, " = Some(hx_qdec)")
				emit_param_chain(cb, ctx, spec, op, pidx + 1, group_resolved, strings.concatenate({next_ind, "            "}, ctx.arena), raw_param_vars, inner_fn)
				m.cb_str(cb, next_ind)
				m.cb_line(cb, "    end")
				m.cb_str(cb, ind)
				m.cb_line(cb, "end")
			} else if is_primitive_type(p.type_src) {
				m.cb_str(cb, ind)
				m.cb_str(cb, "hx_qraw_")
				m.cb_str(cb, p.name)
				m.cb_str(cb, " = req.query.get(")
				m.cb_quoted(cb, p.name)
				m.cb_line(cb, ").unwrapOr(\"\")")
				m.cb_str(cb, ind)
				m.cb_str(cb, "match exp_schema_rt.tryDecode(=> ")
				emit_str_param_decode_expr(cb, p.type_src, strings.concatenate({"hx_qraw_", p.name}, ctx.arena), p.name)
				m.cb_line(cb, ") with")
				m.cb_str(cb, next_ind)
				m.cb_line(cb, "exp_schema_rt.DecodeStep.ErrVal(hx_derr) then exp_http_rt.errorResponse(400, \"validation_failed\", hx_derr.format())")
				m.cb_str(cb, next_ind)
				m.cb_str(cb, "exp_schema_rt.DecodeStep.OkVal(hx_v_")
				m.cb_str(cb, p.name)
				m.cb_line(cb, ") then")
				emit_param_chain(cb, ctx, spec, op, pidx + 1, group_resolved, strings.concatenate({next_ind, "    "}, ctx.arena), raw_param_vars, inner_fn)
				m.cb_str(cb, ind)
				m.cb_line(cb, "end")
			} else {
				m.cb_str(cb, ind)
				m.cb_str(cb, "match exp_schema_rt.tryDecode(=> ")
				m.cb_str(cb, p.type_src)
				m.cb_line(cb, ".decodeStringTree(req.query.toMap())) with")
				m.cb_str(cb, next_ind)
				m.cb_line(cb, "exp_schema_rt.DecodeStep.ErrVal(hx_derr) then exp_http_rt.errorResponse(400, \"validation_failed\", hx_derr.format())")
				m.cb_str(cb, next_ind)
				m.cb_str(cb, "exp_schema_rt.DecodeStep.OkVal(hx_v_")
				m.cb_str(cb, p.name)
				m.cb_line(cb, ") then")
				emit_param_chain(cb, ctx, spec, op, pidx + 1, group_resolved, strings.concatenate({next_ind, "    "}, ctx.arena), raw_param_vars, inner_fn)
				m.cb_str(cb, ind)
				m.cb_line(cb, "end")
			}
		} else if p.loc == .Header {
			m.cb_str(cb, ind)
			m.cb_str(cb, "hx_v_")
			m.cb_str(cb, p.name)
			m.cb_str(cb, " = req.header(")
			m.cb_quoted(cb, p.name)
			m.cb_line(cb, ").unwrapOr(\"\")")
			emit_param_chain(cb, ctx, spec, op, pidx + 1, group_resolved, ind, raw_param_vars, inner_fn)
		} else {
			// Body
			m.cb_str(cb, ind)
			m.cb_str(cb, "match exp_schema_rt.tryDecode(=> ")
			emit_json_decode_str_expr(cb, p.type_src, "req.body")
			m.cb_line(cb, ") with")
			m.cb_str(cb, next_ind)
			m.cb_line(cb, "exp_schema_rt.DecodeStep.ErrVal(hx_derr) then exp_http_rt.errorResponse(400, \"validation_failed\", hx_derr.format())")
			m.cb_str(cb, next_ind)
			m.cb_str(cb, "exp_schema_rt.DecodeStep.OkVal(hx_v_")
			m.cb_str(cb, p.name)
			m.cb_line(cb, ") then")
			emit_param_chain(cb, ctx, spec, op, pidx + 1, group_resolved, strings.concatenate({next_ind, "    "}, ctx.arena), raw_param_vars, inner_fn)
			m.cb_str(cb, ind)
			m.cb_line(cb, "end")
		}
	}

	if op.idem == .Key_Required {
		m.cb_str(cb, ind)
		m.cb_line(cb, "hx_idemKeyOpt = req.idempotencyKey()")
		m.cb_str(cb, ind)
		m.cb_line(cb, "hx_cachedRespOpt = match hx_idemKeyOpt with")
		m.cb_str(cb, ind)
		m.cb_line(cb, "    Some(hx_ik) then hx_idemCache.get().get(hx_ik.value())")
		m.cb_str(cb, ind)
		m.cb_line(cb, "    None then None")
		m.cb_str(cb, ind)
		m.cb_line(cb, "end")
		m.cb_str(cb, ind)
		m.cb_line(cb, "match hx_cachedRespOpt with")
		m.cb_str(cb, ind)
		m.cb_line(cb, "    Some(hx_cachedResp) then hx_cachedResp")
		m.cb_str(cb, ind)
		m.cb_line(cb, "    None then")
		emit_param_chain(cb, ctx, spec, op, 0, group_resolved, strings.concatenate({ind, "        "}, ctx.arena), raw_param_vars, emit_inner_dispatch)
		m.cb_str(cb, ind)
		m.cb_line(cb, "end")
	} else {
		emit_param_chain(cb, ctx, spec, op, 0, group_resolved, ind, raw_param_vars, emit_inner_dispatch)
	}
}

@(private = "file")
emit_bucket_method_match :: proc(
	cb: ^m.Code_Builder,
	ctx: ^m.Context,
	spec: ^Http_Api_Spec,
	bucket: ^Route_Bucket,
	group_resolved: []Group_Resolved_Entry,
	ind: string,
	raw_param_vars: []Param_Var_Entry,
) {
	m.cb_str(cb, ind)
	m.cb_line(cb, "match req.method with")
	for op_idx in bucket.ops {
		op := spec.ops[op_idx]
		m.cb_str(cb, ind)
		m.cb_str(cb, "    ")
		m.cb_str(cb, method_exp_ctor(op.method))
		m.cb_line(cb, " then")
		emit_op_invocation_in_handler(
			cb, ctx, spec, op, group_resolved,
			strings.concatenate({ind, "        "}, ctx.arena),
			raw_param_vars,
		)
	}
	m.cb_str(cb, ind)
	m.cb_line(cb, "    _ then exp_http_rt.errorResponse(405, \"method_not_allowed\", \"Method \" ++ req.method.asString() ++ \" not allowed\")")
	m.cb_str(cb, ind)
	m.cb_line(cb, "end")
}

@(private = "file")
gen_http_handler_fn :: proc(ctx: ^m.Context, spec: ^Http_Api_Spec) -> string {
	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, 2048)

	// Resolve group errors via sema_type_info (flat slice — zero wasm32 map overhead!)
	group_resolved_dyn := make([dynamic]Group_Resolved_Entry, ctx.arena)
	for g in spec.groups {
		glist := make([dynamic]Resolved_Error_Enum, ctx.arena)
		for et in g.err_types {
			if re, ok := resolve_error_enum(ctx, et, nil); ok && len(re.ctors) > 0 {
				append(&glist, re)
			}
		}
		append(&group_resolved_dyn, Group_Resolved_Entry{name = g.name, enums = glist[:]})
	}
	group_resolved := group_resolved_dyn[:]

	needs_idem_cache := false
	for op in spec.ops {
		if op.idem == .Key_Required {
			needs_idem_cache = true
			break
		}
	}

	// Group endpoints by normalized relative path
	buckets := make([dynamic]Route_Bucket, ctx.arena)
	for op, oi in spec.ops {
		nkey := segments_normalized_key(ctx, op.rel_segs)
		bidx := -1
		for b, bi in buckets {
			if b.norm_key == nkey {
				bidx = bi
				break
			}
		}
		if bidx < 0 {
			is_stat := true
			has_w := false
			for seg in op.rel_segs {
				if seg.kind == .Param {
					is_stat = false
				} else if seg.kind == .Wildcard {
					is_stat = false
					has_w = true
				}
			}
			b := Route_Bucket{
				norm_key  = nkey,
				segs      = op.rel_segs,
				is_static = is_stat,
				has_wild  = has_w,
				ops       = make([dynamic]int, ctx.arena),
			}
			append(&b.ops, oi)
			append(&buckets, b)
		} else {
			append(&buckets[bidx].ops, oi)
		}
	}

	// Partition buckets: root (0 segs), 1-seg static, 1-seg param, multi-seg static, multi-seg param/wildcard
	root_bucket_idx := -1
	one_static := make([dynamic]int, ctx.arena)
	one_param := make([dynamic]int, ctx.arena)
	multi_static := make([dynamic]int, ctx.arena)
	multi_dyn := make([dynamic]int, ctx.arena)

	for b, bi in buckets {
		if len(b.segs) == 0 {
			root_bucket_idx = bi
		} else if len(b.segs) == 1 && b.is_static {
			append(&one_static, bi)
		} else if len(b.segs) == 1 && !b.has_wild {
			append(&one_param, bi)
		} else if b.is_static {
			append(&multi_static, bi)
		} else {
			append(&multi_dyn, bi)
		}
	}

	has_sub_routes := len(one_static) > 0 || len(one_param) > 0 || len(multi_static) > 0 || len(multi_dyn) > 0
	has_multi_routes := len(multi_static) > 0 || len(multi_dyn) > 0

	emit_http_handler_sig(&cb, ctx, spec)
	if needs_idem_cache {
		m.cb_line(&cb, "    hx_idemCache: Ref<Map<String, exp_http_rt.HttpResponse>> = Ref.new([:])")
	}
	m.cb_line(&cb, "    {")
	m.cb_str(&cb, "        prefix: ")
	m.cb_quoted(&cb, spec.prefix)
	m.cb_line(&cb, ",")
	m.cb_line(&cb, "        handle: do |req: exp_http_rt.HttpRequest|")
	m.cb_line(&cb, "            hx_path = req.path")

	prefix := spec.prefix
	prefix_slash := "/" if prefix == "/" else strings.concatenate({prefix, "/"}, ctx.arena)
	prefix_slash_len := len(prefix_slash)

	if prefix == "/" {
		m.cb_line(&cb, "            if hx_path == \"\" or hx_path == \"/\" then")
	} else {
		m.cb_str(&cb, "            if hx_path == ")
		m.cb_quoted(&cb, prefix)
		m.cb_str(&cb, " or hx_path == ")
		m.cb_quoted(&cb, prefix_slash)
		m.cb_line(&cb, " then")
	}

	if root_bucket_idx >= 0 {
		emit_bucket_method_match(&cb, ctx, spec, &buckets[root_bucket_idx], group_resolved, "                ", nil)
	} else {
		m.cb_line(&cb, "                exp_http_rt.errorResponse(404, \"not_found\", \"No route matched \" ++ hx_path)")
	}

	if has_sub_routes {
		if prefix == "/" {
			m.cb_line(&cb, "            else if hx_path.startsWith(\"/\") then")
			m.cb_line(&cb, "                hx_rel0 = hx_path.slice(1, hx_path.len())")
		} else {
			m.cb_str(&cb, "            else if hx_path.len() > ")
			m.cb_i64(&cb, i64(prefix_slash_len))
			m.cb_str(&cb, " and hx_path.startsWith(")
			m.cb_quoted(&cb, prefix_slash)
			m.cb_line(&cb, ") then")
			m.cb_str(&cb, "                hx_rel0 = hx_path.slice(")
			m.cb_i64(&cb, i64(prefix_slash_len))
			m.cb_line(&cb, ", hx_path.len())")
		}
		m.cb_line(&cb, "                hx_rel = if hx_rel0.endsWith(\"/\") then hx_rel0.slice(0, hx_rel0.len() - 1) else hx_rel0 end")

		opened_if := false
		// 1-segment static routes (zero-allocation direct equality!)
		for bi in one_static {
			b := &buckets[bi]
			m.cb_str(&cb, "                else if hx_rel == " if opened_if else "                if hx_rel == ")
			m.cb_quoted(&cb, b.segs[0].text)
			m.cb_line(&cb, " then")
			opened_if = true
			emit_bucket_method_match(&cb, ctx, spec, b, group_resolved, "                    ", nil)
		}

		// 1-segment param route (zero-allocation direct slice — NO split, NO Map!)
		for bi in one_param {
			b := &buckets[bi]
			m.cb_line(&cb, "                else if hx_rel.len() > 0 and not hx_rel.contains(\"/\") then" if opened_if else "                if hx_rel.len() > 0 and not hx_rel.contains(\"/\") then")
			opened_if = true
			pvars := [1]Param_Var_Entry{{name = b.segs[0].text, var_name = "hx_rel"}}
			emit_bucket_method_match(&cb, ctx, spec, b, group_resolved, "                    ", pvars[:])
		}

		if has_multi_routes {
			if opened_if {
				m.cb_line(&cb, "                else")
			}
			m_ind := "                    " if opened_if else "                "
			m.cb_str(&cb, m_ind)
			m.cb_line(&cb, "hx_segs = hx_rel.split(\"/\")")
			m.cb_str(&cb, m_ind)
			m.cb_line(&cb, "hx_slen = hx_segs.len()")

			m_open := false
			// Static multi-segment routes first
			for bi in multi_static {
				b := &buckets[bi]
				m.cb_str(&cb, m_ind)
				m.cb_str(&cb, "else if hx_slen == " if m_open else "if hx_slen == ")
				m.cb_i64(&cb, i64(len(b.segs)))
				for seg, si in b.segs {
					m.cb_str(&cb, " and hx_segs[")
					m.cb_i64(&cb, i64(si))
					m.cb_str(&cb, "] == ")
					m.cb_quoted(&cb, seg.text)
				}
				m.cb_line(&cb, " then")
				m_open = true
				emit_bucket_method_match(&cb, ctx, spec, b, group_resolved, strings.concatenate({m_ind, "    "}, ctx.arena), nil)
			}

			// Dynamic multi-segment & wildcard routes
			for bi in multi_dyn {
				b := &buckets[bi]
				m.cb_str(&cb, m_ind)
				if b.has_wild {
					m.cb_str(&cb, "else if hx_slen >= " if m_open else "if hx_slen >= ")
					m.cb_i64(&cb, i64(len(b.segs) - 1))
				} else {
					m.cb_str(&cb, "else if hx_slen == " if m_open else "if hx_slen == ")
					m.cb_i64(&cb, i64(len(b.segs)))
				}
				for seg, si in b.segs {
					if seg.kind == .Literal {
						m.cb_str(&cb, " and hx_segs[")
						m.cb_i64(&cb, i64(si))
						m.cb_str(&cb, "] == ")
						m.cb_quoted(&cb, seg.text)
					}
				}
				m.cb_line(&cb, " then")
				m_open = true
				pvars := make([dynamic]Param_Var_Entry, ctx.arena)
				b_ind := strings.concatenate({m_ind, "    "}, ctx.arena)
				for seg, si in b.segs {
					if seg.kind == .Param {
						vname := strings.concatenate({"hx_seg_", seg.text}, ctx.arena)
						m.cb_str(&cb, b_ind)
						m.cb_str(&cb, vname)
						m.cb_str(&cb, " = hx_segs[")
						m.cb_i64(&cb, i64(si))
						m.cb_line(&cb, "]")
						append(&pvars, Param_Var_Entry{name = seg.text, var_name = vname})
					} else if seg.kind == .Wildcard {
						vname := strings.concatenate({"hx_seg_", seg.text}, ctx.arena)
						m.cb_str(&cb, b_ind)
						m.cb_str(&cb, vname)
						m.cb_str(&cb, " = if hx_slen > ")
						m.cb_i64(&cb, i64(si))
						m.cb_str(&cb, " then hx_segs.slice(")
						m.cb_i64(&cb, i64(si))
						m.cb_line(&cb, ", hx_slen).join(\"/\") else \"\" end")
						append(&pvars, Param_Var_Entry{name = seg.text, var_name = vname})
					}
				}
				emit_bucket_method_match(&cb, ctx, spec, b, group_resolved, b_ind, pvars[:])
			}

			if m_open {
				m.cb_str(&cb, m_ind)
				m.cb_line(&cb, "else")
				m.cb_str(&cb, m_ind)
				m.cb_line(&cb, "    exp_http_rt.errorResponse(404, \"not_found\", \"No route matched \" ++ hx_path)")
				m.cb_str(&cb, m_ind)
				m.cb_line(&cb, "end")
			}
			if opened_if {
				m.cb_line(&cb, "                end")
			}
		} else if opened_if {
			m.cb_line(&cb, "                else")
			m.cb_line(&cb, "                    exp_http_rt.errorResponse(404, \"not_found\", \"No route matched \" ++ hx_path)")
			m.cb_line(&cb, "                end")
		}
	}

	m.cb_line(&cb, "            else")
	m.cb_line(&cb, "                exp_http_rt.errorResponse(404, \"not_found\", \"No route matched \" ++ hx_path)")
	m.cb_line(&cb, "            end")
	m.cb_line(&cb, "        end,")
	m.cb_line(&cb, "    }")
	m.cb_line(&cb, "end")
	return m.cb_string(&cb)
}

// ============================================================================
// Phase 2 Generator 3: Client Handler (`<Name>HttpClient`)
// ============================================================================

@(private = "file")
Status_Enum_Candidate :: struct {
	enum_info: Resolved_Error_Enum,
}

@(private = "file")
emit_client_error_decoder :: proc(
	cb: ^m.Code_Builder,
	ctx: ^m.Context,
	op: Api_Op_Def,
	group_def: Api_Group_Def,
	has_group: bool,
	ind: string,
) {
	// Collect all error enums raiseable by this client op (op.fails + group.err_types)
	all_enums := make([dynamic]Resolved_Error_Enum, ctx.arena)
	seen_src := make([dynamic]string, ctx.arena)
	for f in op.fails {
		if re, ok := resolve_error_enum(ctx, f.type_src, f.restricted); ok && len(re.ctors) > 0 {
			append(&all_enums, re)
			append(&seen_src, f.type_src)
		}
	}
	if has_group {
		for et in group_def.err_types {
			if slice_contains_str(seen_src[:], et) {
				continue
			}
			if re, ok := resolve_error_enum(ctx, et, nil); ok && len(re.ctors) > 0 {
				append(&all_enums, re)
				append(&seen_src, et)
			}
		}
	}

	// Collect distinct mapped HTTP status codes
	statuses := make([dynamic]i64, ctx.arena)
	for re in all_enums {
		for c in re.ctors {
			found := false
			for s in statuses {
				if s == c.status {
					found = true
					break
				}
			}
			if !found {
				append(&statuses, c.status)
			}
		}
	}

	emit_fail_from_decoded :: proc(cb: ^m.Code_Builder, re: Resolved_Error_Enum, var_name: string, ind: string) {
		if len(re.restricted) == 0 {
			m.cb_str(cb, ind)
			m.cb_str(cb, "fail(")
			m.cb_str(cb, var_name)
			m.cb_line(cb, ")")
		} else {
			m.cb_str(cb, ind)
			m.cb_str(cb, "match ")
			m.cb_str(cb, var_name)
			m.cb_line(cb, " with")
			for c in re.ctors {
				m.cb_str(cb, ind)
				m.cb_str(cb, "    ")
				m.cb_str(cb, re.type_src)
				m.cb_byte(cb, '.')
				m.cb_str(cb, c.name)
				if c.field_count > 0 {
					m.cb_byte(cb, '(')
					for fi := 0; fi < c.field_count; fi += 1 {
						if fi > 0 { m.cb_str(cb, ", ") }
						m.cb_str(cb, "hx_cv")
						m.cb_i64(cb, i64(fi))
					}
					m.cb_byte(cb, ')')
				}
				m.cb_str(cb, " then fail(")
				m.cb_str(cb, re.type_src)
				m.cb_byte(cb, '.')
				m.cb_str(cb, c.name)
				if c.field_count > 0 {
					m.cb_byte(cb, '(')
					for fi := 0; fi < c.field_count; fi += 1 {
						if fi > 0 { m.cb_str(cb, ", ") }
						m.cb_str(cb, "hx_cv")
						m.cb_i64(cb, i64(fi))
					}
					m.cb_byte(cb, ')')
				}
				m.cb_line(cb, ")")
			}
			m.cb_str(cb, ind)
			m.cb_line(cb, "    _ then fail(exp_http_rt.RemoteError.ProtocolIncompatible(\"unexpected error variant in HTTP response\"))")
			m.cb_str(cb, ind)
			m.cb_line(cb, "end")
		}
	}

	emit_candidate_chain :: proc(
		cb: ^m.Code_Builder,
		ctx: ^m.Context,
		cands: []Resolved_Error_Enum,
		cidx: int,
		ind: string,
		fail_fn: proc(^m.Code_Builder, Resolved_Error_Enum, string, string),
	) {
		if cidx >= len(cands) {
			m.cb_str(cb, ind)
			m.cb_line(cb, "fail(exp_http_rt.RemoteError.InvalidResponse(\"failed to decode error body for HTTP \" ++ show(hx_resp.status) ++ \": \" ++ hx_resp.body))")
			return
		}
		re := cands[cidx]
		m.cb_str(cb, ind)
		m.cb_str(cb, "match exp_schema_rt.tryDecode(=> ")
		m.cb_str(cb, re.type_src)
		m.cb_line(cb, ".decodeJson(hx_resp.body)) with")
		m.cb_str(cb, ind)
		m.cb_line(cb, "    exp_schema_rt.DecodeStep.OkVal(hx_derr) then")
		fail_fn(cb, re, "hx_derr", strings.concatenate({ind, "        "}, ctx.arena))
		m.cb_str(cb, ind)
		m.cb_line(cb, "    exp_schema_rt.DecodeStep.ErrVal(_) then")
		emit_candidate_chain(cb, ctx, cands, cidx + 1, strings.concatenate({ind, "        "}, ctx.arena), fail_fn)
		m.cb_str(cb, ind)
		m.cb_line(cb, "end")
	}

	has_429 := false
	for st in statuses {
		if st == 429 {
			has_429 = true
		}
		cands := make([dynamic]Resolved_Error_Enum, ctx.arena)
		for re in all_enums {
			has_st := false
			for c in re.ctors {
				if c.status == st {
					has_st = true
					break
				}
			}
			if has_st {
				append(&cands, re)
			}
		}
		m.cb_str(cb, ind)
		m.cb_str(cb, "else if hx_resp.status == ")
		m.cb_i64(cb, st)
		m.cb_line(cb, " then")
		emit_candidate_chain(cb, ctx, cands[:], 0, strings.concatenate({ind, "    "}, ctx.arena), emit_fail_from_decoded)
	}

	// Fallback transport/protocol status handling (continues outer `if _resp.status == okStatus` chain!)
	if !has_429 {
		m.cb_str(cb, ind)
		m.cb_line(cb, "else if hx_resp.status == 429 then")
		m.cb_str(cb, ind)
		m.cb_line(cb, "    fail(exp_http_rt.RemoteError.Overloaded(1000))")
	}
	m.cb_str(cb, ind)
	m.cb_line(cb, "else if hx_resp.status >= 400 and hx_resp.status < 500 then")
	m.cb_str(cb, ind)
	m.cb_line(cb, "    fail(exp_http_rt.RemoteError.ValidationFailed(hx_resp.status, hx_resp.body))")
	m.cb_str(cb, ind)
	m.cb_line(cb, "else if hx_resp.status >= 500 then")
	m.cb_str(cb, ind)
	m.cb_line(cb, "    fail(exp_http_rt.RemoteError.ServerError(hx_resp.status, hx_resp.body))")
	m.cb_str(cb, ind)
	m.cb_line(cb, "else")
	m.cb_str(cb, ind)
	m.cb_line(cb, "    fail(exp_http_rt.RemoteError.ProtocolIncompatible(\"unexpected HTTP status \" ++ show(hx_resp.status)))")
	m.cb_str(cb, ind)
	m.cb_line(cb, "end")
}

@(private = "file")
emit_client_query_encoding :: proc(cb: ^m.Code_Builder, ctx: ^m.Context, p: Api_Param_Def, ind: string) {
	if p.type_src == "Map<String, String>" {
		m.cb_str(cb, ind)
		m.cb_str(cb, "hx_q = exp_http_rt.QueryParams.fromMap(")
		m.cb_str(cb, p.name)
		m.cb_line(cb, ")")
		return
	}
	if strings.has_suffix(p.type_src, "QueryParams") {
		m.cb_str(cb, ind)
		m.cb_str(cb, "hx_q = ")
		m.cb_line(cb, p.name)
		return
	}
	if inner, ok := split_generic_1(p.type_src, "Option"); ok {
		m.cb_str(cb, ind)
		m.cb_str(cb, "match ")
		m.cb_str(cb, p.name)
		m.cb_line(cb, " with")
		m.cb_str(cb, ind)
		m.cb_str(cb, "    Some(hx_qv) then hx_q = hx_q.set(")
		m.cb_quoted(cb, p.name)
		m.cb_str(cb, ", ")
		emit_str_param_encode_expr(cb, inner, "hx_qv")
		m.cb_line(cb, ")")
		m.cb_str(cb, ind)
		m.cb_line(cb, "    None then ()")
		m.cb_str(cb, ind)
		m.cb_line(cb, "end")
		return
	}
	if is_primitive_type(p.type_src) {
		m.cb_str(cb, ind)
		m.cb_str(cb, "hx_q = hx_q.set(")
		m.cb_quoted(cb, p.name)
		m.cb_str(cb, ", ")
		emit_str_param_encode_expr(cb, p.type_src, p.name)
		m.cb_line(cb, ")")
		return
	}
	// Struct query parameter: inspect fields via sema_type_info!
	ti, ok := m.sema_type_info(ctx, p.type_src)
	if !ok || len(ti.fields) == 0 {
		m.cb_str(cb, ind)
		m.cb_str(cb, "_ = ")
		m.cb_line(cb, p.name)
		return
	}
	for f in ti.fields {
		wire_name := f.name
		for fa in f.attrs {
			if attr_short_name(fa.name) == "rename" {
				if rn, rok := extract_first_quoted(ctx, fa.raw_args); rok && len(rn) > 0 {
					wire_name = rn
				}
			}
		}
		fexpr := strings.concatenate({p.name, ".", f.name}, ctx.arena)
		if inner, is_opt := split_generic_1(f.type_name, "Option"); is_opt {
			m.cb_str(cb, ind)
			m.cb_str(cb, "match ")
			m.cb_str(cb, fexpr)
			m.cb_line(cb, " with")
			m.cb_str(cb, ind)
			m.cb_str(cb, "    Some(hx_qv) then hx_q = hx_q.set(")
			m.cb_quoted(cb, wire_name)
			m.cb_str(cb, ", ")
			emit_str_param_encode_expr(cb, inner, "hx_qv")
			m.cb_line(cb, ")")
			m.cb_str(cb, ind)
			m.cb_line(cb, "    None then ()")
			m.cb_str(cb, ind)
			m.cb_line(cb, "end")
		} else {
			m.cb_str(cb, ind)
			m.cb_str(cb, "hx_q = hx_q.set(")
			m.cb_quoted(cb, wire_name)
			m.cb_str(cb, ", ")
			emit_str_param_encode_expr(cb, f.type_name, fexpr)
			m.cb_line(cb, ")")
		}
	}
}

@(private = "file")
gen_client_handler :: proc(ctx: ^m.Context, spec: ^Http_Api_Spec) -> string {
	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, 2048)

	emit_export_kw_api(&cb, spec.is_exported)
	m.cb_str(&cb, "handler ")
	m.cb_str(&cb, client_handler_name(ctx, spec))
	m.cb_str(&cb, "(cfg: exp_http_rt.HttpClientConfig): ")
	m.cb_line(&cb, client_effect_name(ctx, spec))

	for op in spec.ops {
		m.cb_str(&cb, "    fn ")
		m.cb_str(&cb, op.name)
		m.cb_byte(&cb, '(')
		pidx := 0
		for p in op.params {
			if pidx > 0 {
				m.cb_str(&cb, ", ")
			}
			m.cb_str(&cb, p.name)
			pidx += 1
		}
		if op.idem == .Key_Required {
			if pidx > 0 {
				m.cb_str(&cb, ", ")
			}
			m.cb_str(&cb, "key")
		}
		m.cb_line(&cb, ")")

		// Build request path directly by concatenating prefix + segments
		m.cb_str(&cb, "        hx_reqPath = ")
		if len(op.rel_segs) == 0 {
			m.cb_quoted(&cb, spec.prefix)
		} else {
			base_p := "" if spec.prefix == "/" else spec.prefix
			m.cb_quoted(&cb, base_p)
			for seg in op.rel_segs {
				if seg.kind == .Literal {
					m.cb_str(&cb, " ++ ")
					m.cb_quoted(&cb, strings.concatenate({"/", seg.text}, ctx.arena))
				} else {
					pty := "String"
					for p in op.params {
						if p.name == seg.text {
							pty = p.type_src
							break
						}
					}
					m.cb_str(&cb, " ++ \"/\" ++ ")
					emit_str_param_encode_expr(&cb, pty, seg.text)
				}
			}
		}
		m.cb_byte(&cb, '\n')

		// Query params
		has_query := false
		for p in op.params {
			if p.loc == .Query {
				has_query = true
				break
			}
		}
		if has_query {
			m.cb_line(&cb, "        hx_q = exp_http_rt.QueryParams.empty()")
			for p in op.params {
				if p.loc == .Query {
					emit_client_query_encoding(&cb, ctx, p, "        ")
				}
			}
		}

		// Headers
		has_headers := false
		for p in op.params {
			if p.loc == .Header {
				has_headers = true
				break
			}
		}
		if has_headers {
			m.cb_line(&cb, "        hx_hdrs = exp_http_rt.Headers.empty()")
			for p in op.params {
				if p.loc == .Header {
					m.cb_str(&cb, "        hx_hdrs = hx_hdrs.set(")
					m.cb_quoted(&cb, p.name)
					m.cb_str(&cb, ", ")
					emit_str_param_encode_expr(&cb, p.type_src, p.name)
					m.cb_line(&cb, ")")
				}
			}
		}

		// Body
		has_body := false
		body_param: Api_Param_Def
		for p in op.params {
			if p.loc == .Body {
				has_body = true
				body_param = p
				break
			}
		}
		if has_body {
			m.cb_str(&cb, "        hx_body = ")
			emit_json_encode_expr(&cb, body_param.type_src, body_param.name, true, 0)
			m.cb_byte(&cb, '\n')
		}

		m.cb_line(&cb, "        hx_req = exp_http_rt.HttpRequest {")
		m.cb_str(&cb, "            method: ")
		m.cb_str(&cb, method_exp_ctor(op.method))
		m.cb_line(&cb, ",")
		m.cb_line(&cb, "            path: hx_reqPath,")
		if has_query {
			m.cb_line(&cb, "            query: hx_q,")
		}
		if has_headers {
			m.cb_line(&cb, "            headers: hx_hdrs.set(\"Accept\", \"application/json\"),")
		} else if has_body {
			m.cb_line(&cb, "            headers: exp_http_rt.Headers.empty().set(\"Accept\", \"application/json\").set(\"Content-Type\", \"application/json\"),")
		} else {
			m.cb_line(&cb, "            headers: exp_http_rt.Headers.empty().set(\"Accept\", \"application/json\"),")
		}
		if has_body {
			m.cb_line(&cb, "            body: hx_body,")
		}
		m.cb_line(&cb, "        }")

		// Retry discipline:
		//   - Idempotent ops: use cfg.retry
		//   - Key_Required ops: pass Some(key) with RetrySafety.NonIdempotent (safe keyed replay!)
		//   - Non_Idempotent (unkeyed mutation): NEVER auto-retry (cap attempts to 1!)
		if op.idem == .Idempotent {
			m.cb_line(&cb, "        hx_resp = exp_http_rt.sendWithRetry(cfg, hx_req, exp_http_rt.RetrySafety.Idempotent, None)")
		} else if op.idem == .Key_Required {
			m.cb_line(&cb, "        hx_resp = exp_http_rt.sendWithRetry(cfg, hx_req, exp_http_rt.RetrySafety.NonIdempotent, Some(key))")
		} else {
			m.cb_line(&cb, "        hx_noRetryCfg: exp_http_rt.HttpClientConfig = { ...cfg, retry: { ...cfg.retry, attempts: 1 } }")
			m.cb_line(&cb, "        hx_resp = exp_http_rt.sendWithRetry(hx_noRetryCfg, hx_req, exp_http_rt.RetrySafety.NonIdempotent, None)")
		}

		m.cb_str(&cb, "        if hx_resp.status == ")
		m.cb_i64(&cb, op.status)
		m.cb_line(&cb, " then")
		if op.ret_type == "Unit" {
			m.cb_line(&cb, "            ()")
		} else {
			m.cb_str(&cb, "            match exp_schema_rt.tryDecode(=> ")
			emit_json_decode_str_expr(&cb, op.ret_type, "hx_resp.body")
			m.cb_line(&cb, ") with")
			m.cb_line(&cb, "                exp_schema_rt.DecodeStep.OkVal(hx_val) then hx_val")
			m.cb_line(&cb, "                exp_schema_rt.DecodeStep.ErrVal(hx_err) then fail(exp_http_rt.RemoteError.InvalidResponse(hx_err.format()))")
			m.cb_line(&cb, "            end")
		}
		gd, has_g := find_group_def(spec, op.group)
		emit_client_error_decoder(&cb, ctx, op, gd, has_g, "        ")
		m.cb_line(&cb, "    end")
	}

	m.cb_line(&cb, "end")
	return m.cb_string(&cb)
}

// ============================================================================
// Phase 2 Generator 4: Real OpenAPI 3.1 Generator (`openApi(title, version)`)
// ============================================================================

@(private = "file")
Schema_Reg_Entry :: struct {
	short_name: string,
	type_src:   string,
}

@(private = "file")
register_schema_type :: proc(ctx: ^m.Context, reg: ^[dynamic]Schema_Reg_Entry, ty: string) {
	t := strings.trim_space(ty)
	if len(t) == 0 || is_primitive_type(t) || t == "JsonVal" || strings.has_suffix(t, ".JsonVal") || strings.has_suffix(t, "QueryParams") {
		return
	}
	if inner, ok := split_generic_1(t, "List"); ok {
		register_schema_type(ctx, reg, inner)
		return
	}
	if inner, ok := split_generic_1(t, "Option"); ok {
		register_schema_type(ctx, reg, inner)
		return
	}
	if vty, ok := split_map_value_type(t); ok {
		register_schema_type(ctx, reg, vty)
		return
	}
	sn := short_type_name(t)
	for ex in reg^ {
		if ex.short_name == sn {
			return
		}
	}
	append(reg, Schema_Reg_Entry{short_name = sn, type_src = t})
}

@(private = "file")
openapi_schema_json_lit :: proc(ctx: ^m.Context, ty: string) -> string {
	t := strings.trim_space(ty)
	if t == "String" {
		return `{"type":"string"}`
	}
	if t == "Int" {
		return `{"type":"integer"}`
	}
	if t == "Float" {
		return `{"type":"number"}`
	}
	if t == "Bool" {
		return `{"type":"boolean"}`
	}
	if t == "Unit" {
		return `{"type":"null"}`
	}
	if inner, ok := split_generic_1(t, "List"); ok {
		return strings.concatenate({`{"type":"array","items":`, openapi_schema_json_lit(ctx, inner), "}"}, ctx.arena)
	}
	if inner, ok := split_generic_1(t, "Option"); ok {
		return strings.concatenate({`{"anyOf":[`, openapi_schema_json_lit(ctx, inner), `,{"type":"null"}]}`}, ctx.arena)
	}
	if vty, ok := split_map_value_type(t); ok {
		return strings.concatenate({`{"type":"object","additionalProperties":`, openapi_schema_json_lit(ctx, vty), "}"}, ctx.arena)
	}
	sn := short_type_name(t)
	return strings.concatenate({`{"$ref":"#/components/schemas/`, sn, `"}`}, ctx.arena)
}

@(private = "file")
gen_openapi_fn :: proc(ctx: ^m.Context, spec: ^Http_Api_Spec) -> string {
	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, 2048)

	// 1. Register all named schema types referenced across ops & groups
	schemas := make([dynamic]Schema_Reg_Entry, ctx.arena)
	for op in spec.ops {
		for p in op.params {
			register_schema_type(ctx, &schemas, p.type_src)
		}
		register_schema_type(ctx, &schemas, op.ret_type)
		for f in op.fails {
			register_schema_type(ctx, &schemas, f.type_src)
		}
	}
	for g in spec.groups {
		for et in g.err_types {
			register_schema_type(ctx, &schemas, et)
		}
	}

	// 2. Group ops by OpenAPI path
	OpenApi_Path_Bucket :: struct {
		oa_path: string,
		ops:     [dynamic]int,
	}
	oa_paths := make([dynamic]OpenApi_Path_Bucket, ctx.arena)
	for op, oi in spec.ops {
		oap := segments_to_openapi_path(ctx, spec.prefix, op.rel_segs)
		idx := -1
		for pb, pi in oa_paths {
			if pb.oa_path == oap {
				idx = pi
				break
			}
		}
		if idx < 0 {
			b := OpenApi_Path_Bucket{oa_path = oap, ops = make([dynamic]int, ctx.arena)}
			append(&b.ops, oi)
			append(&oa_paths, b)
		} else {
			append(&oa_paths[idx].ops, oi)
		}
	}

	// 3. Build static JSON for `"paths":{...}` at compile time!
	pb_json: strings.Builder
	strings.builder_init(&pb_json, ctx.arena)
	strings.write_byte(&pb_json, '{')
	for pb, pi in oa_paths {
		if pi > 0 {
			strings.write_byte(&pb_json, ',')
		}
		strings.write_byte(&pb_json, '"')
		strings.write_string(&pb_json, pb.oa_path)
		strings.write_string(&pb_json, `":{`)
		for oi, oidx in pb.ops {
			if oidx > 0 {
				strings.write_byte(&pb_json, ',')
			}
			op := spec.ops[oi]
			mlow := strings.to_lower(op.method, ctx.arena)
			strings.write_byte(&pb_json, '"')
			strings.write_string(&pb_json, mlow)
			strings.write_string(&pb_json, `":{"operationId":"`)
			strings.write_string(&pb_json, op.name)
			strings.write_string(&pb_json, `","x-exp-group":"`)
			strings.write_string(&pb_json, op.group)
			strings.write_string(&pb_json, `","x-idempotent":`)
			strings.write_string(&pb_json, "true" if op.idem != .Non_Idempotent else "false")
			if op.idem == .Key_Required {
				strings.write_string(&pb_json, `,"x-idempotency-key-required":true`)
			}

			// Parameters (path, query, header, idempotency key)
			param_items := make([dynamic]string, ctx.arena)
			for p in op.params {
				if p.loc == .Path {
					ps := strings.concatenate(
						{`{"name":"`, p.name, `","in":"path","required":true,"schema":`, openapi_schema_json_lit(ctx, p.type_src), "}"},
						ctx.arena,
					)
					append(&param_items, ps)
				} else if p.loc == .Query {
					if ti, ok := m.sema_type_info(ctx, p.type_src); ok && ti.kind == "struct" && len(ti.fields) > 0 {
						for f in ti.fields {
							wname := f.name
							for fa in f.attrs {
								if attr_short_name(fa.name) == "rename" {
									if rn, rok := extract_first_quoted(ctx, fa.raw_args); rok && len(rn) > 0 {
										wname = rn
									}
								}
							}
							is_opt := strings.has_prefix(strings.trim_space(f.type_name), "Option<")
							req_str := "false" if (is_opt || f.has_default) else "true"
							ps := strings.concatenate(
								{`{"name":"`, wname, `","in":"query","required":`, req_str, `,"schema":`, openapi_schema_json_lit(ctx, f.type_name), "}"},
								ctx.arena,
							)
							append(&param_items, ps)
						}
					} else {
						is_opt := strings.has_prefix(strings.trim_space(p.type_src), "Option<")
						req_str := "false" if is_opt else "true"
						ps := strings.concatenate(
							{`{"name":"`, p.name, `","in":"query","required":`, req_str, `,"schema":`, openapi_schema_json_lit(ctx, p.type_src), "}"},
							ctx.arena,
						)
						append(&param_items, ps)
					}
				} else if p.loc == .Header {
					ps := strings.concatenate(
						{`{"name":"`, p.name, `","in":"header","required":true,"schema":`, openapi_schema_json_lit(ctx, p.type_src), "}"},
						ctx.arena,
					)
					append(&param_items, ps)
				}
			}
			if op.idem == .Key_Required {
				append(&param_items, `{"name":"Idempotency-Key","in":"header","required":true,"schema":{"type":"string"}}`)
			}
			if len(param_items) > 0 {
				strings.write_string(&pb_json, `,"parameters":[`)
				strings.write_string(&pb_json, strings.join(param_items[:], ",", ctx.arena))
				strings.write_byte(&pb_json, ']')
			}

			// Request body
			for p in op.params {
				if p.loc == .Body {
					strings.write_string(&pb_json, `,"requestBody":{"required":true,"content":{"application/json":{"schema":`)
					strings.write_string(&pb_json, openapi_schema_json_lit(ctx, p.type_src))
					strings.write_string(&pb_json, `}}}`)
					break
				}
			}

			// Responses: success + domain errors + group errors + 400 validation
			strings.write_string(&pb_json, `,"responses":{`)
			st_buf: [32]u8
			ok_st := strconv.write_int(st_buf[:], op.status, 10)
			strings.write_byte(&pb_json, '"')
			strings.write_string(&pb_json, ok_st)
			if op.ret_type == "Unit" || op.status == 204 {
				strings.write_string(&pb_json, `":{"description":"No Content"}`)
			} else {
				strings.write_string(&pb_json, `":{"description":"Success","content":{"application/json":{"schema":`)
				strings.write_string(&pb_json, openapi_schema_json_lit(ctx, op.ret_type))
				strings.write_string(&pb_json, `}}}`)
			}

			seen_st := make([dynamic]i64, ctx.arena)
			append(&seen_st, op.status)

			// Domain & group error status responses
			op_err_enums := make([dynamic]Resolved_Error_Enum, ctx.arena)
			for f in op.fails {
				if re, ok := resolve_error_enum(ctx, f.type_src, f.restricted); ok {
					append(&op_err_enums, re)
				}
			}
			if gd, gok := find_group_def(spec, op.group); gok {
				for et in gd.err_types {
					if re, ok := resolve_error_enum(ctx, et, nil); ok {
						append(&op_err_enums, re)
					}
				}
			}
			for re in op_err_enums {
				for c in re.ctors {
					already := false
					for s in seen_st {
						if s == c.status {
							already = true
							break
						}
					}
					if already {
						continue
					}
					append(&seen_st, c.status)
					ebuf: [32]u8
					est := strconv.write_int(ebuf[:], c.status, 10)
					strings.write_string(&pb_json, `,"`)
					strings.write_string(&pb_json, est)
					strings.write_string(&pb_json, `":{"description":"`)
					strings.write_string(&pb_json, short_type_name(re.type_src))
					strings.write_byte(&pb_json, '.')
					strings.write_string(&pb_json, c.name)
					strings.write_string(&pb_json, `","content":{"application/json":{"schema":`)
					strings.write_string(&pb_json, openapi_schema_json_lit(ctx, re.type_src))
					strings.write_string(&pb_json, `}}}`)
				}
			}
			if len(op.params) > 0 {
				has_400 := false
				for s in seen_st {
					if s == 400 {
						has_400 = true
						break
					}
				}
				if !has_400 {
					strings.write_string(&pb_json, `,"400":{"description":"Validation Failed"}`)
				}
			}
			strings.write_string(&pb_json, `}}`)
		}
		strings.write_byte(&pb_json, '}')
	}
	strings.write_byte(&pb_json, '}')
	paths_json := strings.to_string(pb_json)

	// 4. Emit `openApi(title, version)` calling real `T.jsonSchema()` into `components.schemas`!
	emit_export_kw_api(&cb, spec.is_exported)
	m.cb_str(&cb, "fn ")
	m.cb_str(&cb, api_fn_name(ctx, spec, "openApi"))
	m.cb_line(&cb, "(title: String, version: String) -> String")
	m.cb_line(&cb, "    hx_schemaEntries: List<String> = [")
	for sc in schemas {
		m.cb_str(&cb, "        ")
		m.cb_quoted(&cb, strings.concatenate({`"`, sc.short_name, `":`}, ctx.arena))
		m.cb_str(&cb, " ++ ")
		m.cb_str(&cb, sc.type_src)
		m.cb_line(&cb, ".jsonSchema(),")
	}
	m.cb_line(&cb, "    ]")
	m.cb_str(&cb, "    \"\\{\\\"openapi\\\":\\\"3.1.0\\\",\\\"info\\\":\\{\\\"title\\\":\" ++ exp_http_rt.jsonQuote(title) ++ \",\\\"version\\\":\" ++ exp_http_rt.jsonQuote(version) ++ \"\\},\\\"paths\\\":\" ++ ")
	m.cb_quoted(&cb, paths_json)
	m.cb_line(&cb, " ++ \",\\\"components\\\":\\{\\\"schemas\\\":\\{\" ++ hx_schemaEntries.join(\",\") ++ \"\\}\\}\\}\"")
	m.cb_line(&cb, "end")
	return m.cb_string(&cb)
}
