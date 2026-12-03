package rpc_macros

import "core:strings"
import m "exp_sdk:exp_macro"

// ============================================================================
// WASM Macro Entry Points
// ============================================================================

@(export, link_name = "rpc_service")
entry_rpc_service :: proc "contextless" (req_ptr, req_len, out_len_ptr: u32) -> u32 {
	return m.wasm_dispatch_entry(req_ptr, req_len, out_len_ptr, handle_rpc_service)
}

@(export, link_name = "rpc_resolve_err_catch")
entry_rpc_resolve_err_catch :: proc "contextless" (req_ptr, req_len, out_len_ptr: u32) -> u32 {
	return m.wasm_dispatch_entry(req_ptr, req_len, out_len_ptr, handle_rpc_resolve_err_catch)
}

@(export, link_name = "rpc_validate_module")
entry_rpc_validate_module :: proc "contextless" (req_ptr, req_len, out_len_ptr: u32) -> u32 {
	return m.wasm_dispatch_entry(req_ptr, req_len, out_len_ptr, handle_rpc_validate_module)
}

// ============================================================================
// Data Structures
// ============================================================================

@(private = "file")
Rpc_Type_Kind :: enum u8 {
	String,
	Int,
	Float,
	Bool,
	Unit,
	JsonVal,
	Option,
	List,
	Map,
	Secret,
	Named,
}

@(private = "file")
Rpc_Type_Expr :: struct {
	kind:  Rpc_Type_Kind,
	name:  string,
	inner: ^Rpc_Type_Expr,
}

@(private = "file")
Rpc_Group_Spec :: struct {
	name:        string,   // "default", "admin", ...
	cap_name:    string,   // "Default", "Admin", ...
	error_types: []string, // e.g. ["AuthError"]
	span:        m.Span,
}

@(private = "file")
Rpc_Op_Param :: struct {
	name:      string,
	type_src:  string,
	type_expr: ^Rpc_Type_Expr,
	span:      m.Span,
}

@(private = "file")
Rpc_Op_Spec :: struct {
	name:          string,
	cap_name:      string,
	group:         string,
	group_span:    m.Span,
	is_stream:     bool,
	stream_span:   m.Span,
	is_idempotent: bool,
	key_required:  bool,
	params:        []Rpc_Op_Param, // non-emit params
	ret_type_src:  string,
	ret_type_expr: ^Rpc_Type_Expr,
	item_type_src: string,         // for #rpc.stream
	item_type:     ^Rpc_Type_Expr, // for #rpc.stream
	fail_types:    []string,       // all Fail<E> declared on this op
	cap_effects:   []string,       // non-Async, non-Fail effects (e.g. "Auth")
	span:          m.Span,
}

@(private = "file")
Local_Enum_Ctor :: struct {
	name:        string,
	field_count: int,
}

@(private = "file")
Local_Enum_Def :: struct {
	name:  string,
	ctors: []Local_Enum_Ctor,
}

// ============================================================================
// String & Name Helpers
// ============================================================================

@(private = "file")
attr_short_name :: proc(name: string) -> string {
	dot := strings.last_index_byte(name, '.')
	if dot >= 0 && dot + 1 < len(name) {
		return name[dot + 1:]
	}
	return name
}

@(private = "file")
short_type_name :: proc(name: string) -> string {
	return attr_short_name(strings.trim_space(name))
}

@(private = "file")
capitalize_first :: proc(ctx: ^m.Context, s: string) -> string {
	if len(s) == 0 {
		return s
	}
	buf := make([]u8, len(s), ctx.arena)
	copy(buf, s)
	if buf[0] >= 'a' && buf[0] <= 'z' {
		buf[0] -= 'a' - 'A'
	}
	return string(buf)
}

@(private = "file")
lowercase_first :: proc(ctx: ^m.Context, s: string) -> string {
	if len(s) == 0 {
		return s
	}
	buf := make([]u8, len(s), ctx.arena)
	copy(buf, s)
	if buf[0] >= 'A' && buf[0] <= 'Z' {
		buf[0] += 'a' - 'A'
	}
	return string(buf)
}

@(private = "file")
sanitize_ident :: proc(ctx: ^m.Context, s: string) -> string {
	out := make([dynamic]u8, 0, len(s), ctx.arena)
	for i := 0; i < len(s); i += 1 {
		c := s[i]
		if (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') {
			append(&out, c)
		} else {
			append(&out, '_')
		}
	}
	return string(out[:])
}

@(private = "file")
slice_contains :: proc(xs: []string, needle: string) -> bool {
	for x in xs {
		if x == needle {
			return true
		}
	}
	return false
}

@(private = "file")
append_unique :: proc(xs: ^[dynamic]string, val: string) {
	if len(val) == 0 {
		return
	}
	for x in xs^ {
		if x == val {
			return
		}
	}
	append(xs, val)
}

@(private = "file")
is_ident_char :: proc(c: u8) -> bool {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '.'
}

// ============================================================================
// Recursive Type Expression Parsing & Schema Codec Emission
// ============================================================================

@(private = "file")
split_generic_args :: proc(ctx: ^m.Context, inner: string) -> []string {
	parts := make([dynamic]string, ctx.arena)
	depth := 0
	start := 0
	for i := 0; i < len(inner); i += 1 {
		c := inner[i]
		if c == '<' || c == '(' || c == '[' || c == '{' {
			depth += 1
		} else if (c == '>' || c == ')' || c == ']' || c == '}') && depth > 0 {
			depth -= 1
		} else if c == ',' && depth == 0 {
			seg := strings.trim_space(inner[start:i])
			if len(seg) > 0 {
				append(&parts, seg)
			}
			start = i + 1
		}
	}
	if start < len(inner) {
		seg := strings.trim_space(inner[start:])
		if len(seg) > 0 {
			append(&parts, seg)
		}
	}
	return parts[:]
}

@(private = "file")
parse_rpc_type_expr :: proc(ctx: ^m.Context, raw_src: string) -> ^Rpc_Type_Expr {
	s := strings.trim_space(raw_src)
	te := new(Rpc_Type_Expr, ctx.arena)
	if len(s) == 0 || s == "Unit" || s == "()" {
		te.kind = .Unit
		te.name = "Unit"
		return te
	}
	if s == "String" {
		te.kind = .String
		te.name = "String"
		return te
	}
	if s == "Int" {
		te.kind = .Int
		te.name = "Int"
		return te
	}
	if s == "Float" {
		te.kind = .Float
		te.name = "Float"
		return te
	}
	if s == "Bool" {
		te.kind = .Bool
		te.name = "Bool"
		return te
	}
	if s == "JsonVal" || strings.has_suffix(s, ".JsonVal") {
		te.kind = .JsonVal
		te.name = s
		return te
	}
	if lt := strings.index_byte(s, '<'); lt >= 0 && strings.has_suffix(s, ">") {
		head := strings.trim_space(s[:lt])
		short_head := short_type_name(head)
		inner := s[lt + 1 : len(s) - 1]
		args := split_generic_args(ctx, inner)
		if short_head == "Option" && len(args) == 1 {
			te.kind = .Option
			te.name = s
			te.inner = parse_rpc_type_expr(ctx, args[0])
			return te
		}
		if short_head == "List" && len(args) == 1 {
			te.kind = .List
			te.name = s
			te.inner = parse_rpc_type_expr(ctx, args[0])
			return te
		}
		if short_head == "Map" && len(args) == 2 {
			te.kind = .Map
			te.name = s
			te.inner = parse_rpc_type_expr(ctx, args[1])
			return te
		}
		if short_head == "Secret" && len(args) == 1 {
			te.kind = .Secret
			te.name = s
			te.inner = parse_rpc_type_expr(ctx, args[0])
			return te
		}
	}
	te.kind = .Named
	te.name = s
	return te
}

@(private = "file")
depth_var :: proc(ctx: ^m.Context, prefix: string, depth: int) -> string {
	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, 16)
	m.cb_str(&cb, prefix)
	m.cb_i64(&cb, i64(depth))
	return m.cb_string(&cb)
}

@(private = "file")
emit_rpc_encode_expr :: proc(cb: ^m.Code_Builder, te: ^Rpc_Type_Expr, expr_src: string, depth := 0) {
	if te == nil {
		m.cb_str(cb, "\"null\"")
		return
	}
	switch te.kind {
	case .String:
		m.cb_str(cb, "exp_schema_rt.encodeStr(")
		m.cb_str(cb, expr_src)
		m.cb_str(cb, ")")
	case .Int:
		m.cb_str(cb, "show(")
		m.cb_str(cb, expr_src)
		m.cb_str(cb, ")")
	case .Float:
		m.cb_str(cb, "exp_schema_rt.encodeFloat(")
		m.cb_str(cb, expr_src)
		m.cb_str(cb, ")")
	case .Bool:
		m.cb_str(cb, "(if ")
		m.cb_str(cb, expr_src)
		m.cb_str(cb, " then \"true\" else \"false\" end)")
	case .Unit:
		m.cb_str(cb, "\"null\"")
	case .JsonVal:
		m.cb_str(cb, "exp_schema_rt.encodeJsonVal(")
		m.cb_str(cb, expr_src)
		m.cb_str(cb, ")")
	case .Secret:
		unwrapped := strings.concatenate({"(", expr_src, ").exposeForWire()"}, cb.ctx.arena)
		emit_rpc_encode_expr(cb, te.inner, unwrapped, depth + 1)
	case .Option:
		v := depth_var(cb.ctx, "ev", depth)
		m.cb_str(cb, "exp_schema_rt.encodeOption(")
		m.cb_str(cb, expr_src)
		m.cb_str(cb, ", ")
		m.cb_str(cb, v)
		m.cb_str(cb, " => ")
		emit_rpc_encode_expr(cb, te.inner, v, depth + 1)
		m.cb_str(cb, ")")
	case .List:
		v := depth_var(cb.ctx, "el", depth)
		m.cb_str(cb, "exp_schema_rt.encodeList(")
		m.cb_str(cb, expr_src)
		m.cb_str(cb, ", ")
		m.cb_str(cb, v)
		m.cb_str(cb, " => ")
		emit_rpc_encode_expr(cb, te.inner, v, depth + 1)
		m.cb_str(cb, ")")
	case .Map:
		v := depth_var(cb.ctx, "mv", depth)
		m.cb_str(cb, "exp_schema_rt.encodeMap(")
		m.cb_str(cb, expr_src)
		m.cb_str(cb, ", ")
		m.cb_str(cb, v)
		m.cb_str(cb, " => ")
		emit_rpc_encode_expr(cb, te.inner, v, depth + 1)
		m.cb_str(cb, ")")
	case .Named:
		m.cb_str(cb, "(")
		m.cb_str(cb, expr_src)
		m.cb_str(cb, ").encodeWireJson()")
	}
}

@(private = "file")
emit_rpc_decode_val_expr :: proc(
	cb: ^m.Code_Builder,
	te: ^Rpc_Type_Expr,
	val_expr: string,
	path_expr: string,
	opts_expr: string,
	depth := 0,
) {
	if te == nil || te.kind == .Unit {
		m.cb_str(cb, "()")
		return
	}
	switch te.kind {
	case .String:
		m.cb_str(cb, "exp_schema_rt.decodeStr(")
		m.cb_str(cb, val_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, path_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, opts_expr)
		m.cb_str(cb, ")")
	case .Int:
		m.cb_str(cb, "exp_schema_rt.decodeInt(")
		m.cb_str(cb, val_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, path_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, opts_expr)
		m.cb_str(cb, ")")
	case .Float:
		m.cb_str(cb, "exp_schema_rt.decodeFloat(")
		m.cb_str(cb, val_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, path_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, opts_expr)
		m.cb_str(cb, ")")
	case .Bool:
		m.cb_str(cb, "exp_schema_rt.decodeBool(")
		m.cb_str(cb, val_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, path_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, opts_expr)
		m.cb_str(cb, ")")
	case .Unit:
		m.cb_str(cb, "exp_schema_rt.decodeUnit(")
		m.cb_str(cb, val_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, path_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, opts_expr)
		m.cb_str(cb, ")")
	case .JsonVal:
		m.cb_str(cb, "exp_schema_rt.decodeJsonVal(")
		m.cb_str(cb, val_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, path_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, opts_expr)
		m.cb_str(cb, ")")
	case .Secret:
		m.cb_str(cb, "exp_schema_rt.Secret.fromWire(")
		emit_rpc_decode_val_expr(cb, te.inner, val_expr, path_expr, opts_expr, depth + 1)
		m.cb_str(cb, ")")
	case .Option:
		vr := depth_var(cb.ctx, "dr", depth)
		vp := depth_var(cb.ctx, "dp", depth)
		vo := depth_var(cb.ctx, "do", depth)
		m.cb_str(cb, "exp_schema_rt.decodeOption(")
		m.cb_str(cb, val_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, path_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, opts_expr)
		m.cb_str(cb, ", (")
		m.cb_str(cb, vr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, vp)
		m.cb_str(cb, ", ")
		m.cb_str(cb, vo)
		m.cb_str(cb, ") => ")
		emit_rpc_decode_val_expr(cb, te.inner, vr, vp, vo, depth + 1)
		m.cb_str(cb, ")")
	case .List:
		vr := depth_var(cb.ctx, "dr", depth)
		vp := depth_var(cb.ctx, "dp", depth)
		vo := depth_var(cb.ctx, "do", depth)
		m.cb_str(cb, "exp_schema_rt.decodeList(")
		m.cb_str(cb, val_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, path_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, opts_expr)
		m.cb_str(cb, ", (")
		m.cb_str(cb, vr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, vp)
		m.cb_str(cb, ", ")
		m.cb_str(cb, vo)
		m.cb_str(cb, ") => ")
		emit_rpc_decode_val_expr(cb, te.inner, vr, vp, vo, depth + 1)
		m.cb_str(cb, ")")
	case .Map:
		vr := depth_var(cb.ctx, "dr", depth)
		vp := depth_var(cb.ctx, "dp", depth)
		vo := depth_var(cb.ctx, "do", depth)
		m.cb_str(cb, "exp_schema_rt.decodeMap(")
		m.cb_str(cb, val_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, path_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, opts_expr)
		m.cb_str(cb, ", (")
		m.cb_str(cb, vr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, vp)
		m.cb_str(cb, ", ")
		m.cb_str(cb, vo)
		m.cb_str(cb, ") => ")
		emit_rpc_decode_val_expr(cb, te.inner, vr, vp, vo, depth + 1)
		m.cb_str(cb, ")")
	case .Named:
		m.cb_str(cb, te.name)
		m.cb_str(cb, ".decodeAt(")
		m.cb_str(cb, val_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, path_expr)
		m.cb_str(cb, ", ")
		m.cb_str(cb, opts_expr)
		m.cb_str(cb, ")")
	}
}

@(private = "file")
emit_rpc_decode_json_body :: proc(cb: ^m.Code_Builder, te: ^Rpc_Type_Expr, raw_var: string, indent: string) {
	if te == nil || te.kind == .Unit {
		m.cb_str(cb, indent)
		m.cb_line(cb, "()")
		return
	}
	if te.kind == .Named {
		m.cb_str(cb, indent)
		m.cb_str(cb, te.name)
		m.cb_str(cb, ".decodeJson(")
		m.cb_str(cb, raw_var)
		m.cb_line(cb, ")")
		return
	}
	m.cb_str(cb, indent)
	m.cb_str(cb, "jv = exp_schema_rt.parseJson(")
	m.cb_str(cb, raw_var)
	m.cb_line(cb, ")")
	m.cb_str(cb, indent)
	emit_rpc_decode_val_expr(cb, te, "jv", "\"\"", "exp_schema_rt.defaultDecodeOptions()")
	m.cb_byte(cb, '\n')
}

// ============================================================================
// Attribute & Groups Parsing Helpers
// ============================================================================

@(private = "file")
strip_attr_parens :: proc(raw: string) -> string {
	s := strings.trim_space(raw)
	if lp := strings.index_byte(s, '('); lp >= 0 {
		if rp := strings.last_index_byte(s, ')'); rp > lp {
			return strings.trim_space(s[lp + 1 : rp])
		}
	}
	return s
}

@(private = "file")
parse_groups_map :: proc(ctx: ^m.Context, raw_args: string, span: m.Span) -> []Rpc_Group_Spec {
	out := make([dynamic]Rpc_Group_Spec, ctx.arena)
	idx := strings.index(raw_args, "groups:")
	if idx < 0 {
		return nil
	}
	rest := raw_args[idx + 7:]
	lb := strings.index_byte(rest, '{')
	if lb < 0 {
		return nil
	}
	// Find matching '}'
	depth := 0
	rb := -1
	for i := lb; i < len(rest); i += 1 {
		if rest[i] == '{' {
			depth += 1
		} else if rest[i] == '}' {
			depth -= 1
			if depth == 0 {
				rb = i
				break
			}
		}
	}
	if rb < 0 {
		return nil
	}
	body := rest[lb + 1 : rb]
	// Split top-level entries `groupName: [ErrA, ErrB]`
	entries := make([dynamic]string, ctx.arena)
	start := 0
	bdepth := 0
	for i := 0; i < len(body); i += 1 {
		c := body[i]
		if c == '[' || c == '(' || c == '{' {
			bdepth += 1
		} else if (c == ']' || c == ')' || c == '}') && bdepth > 0 {
			bdepth -= 1
		} else if c == ',' && bdepth == 0 {
			seg := strings.trim_space(body[start:i])
			if len(seg) > 0 {
				append(&entries, seg)
			}
			start = i + 1
		}
	}
	if start < len(body) {
		seg := strings.trim_space(body[start:])
		if len(seg) > 0 {
			append(&entries, seg)
		}
	}
	for entry in entries {
		colon := strings.index_byte(entry, ':')
		if colon < 0 {
			continue
		}
		gname := strings.trim_space(entry[:colon])
		if len(gname) == 0 {
			continue
		}
		val := strings.trim_space(entry[colon + 1:])
		errs := make([dynamic]string, ctx.arena)
		if lbr := strings.index_byte(val, '['); lbr >= 0 {
			if rbr := strings.last_index_byte(val, ']'); rbr > lbr {
				list_body := val[lbr + 1 : rbr]
				parts := strings.split(list_body, ",", ctx.arena)
				for p in parts {
					et := strings.trim_space(p)
					if len(et) > 0 {
						append_unique(&errs, et)
					}
				}
			}
		}
		gcopy, _ := strings.clone(gname, ctx.arena)
		append(&out, Rpc_Group_Spec{
			name        = gcopy,
			cap_name    = capitalize_first(ctx, gcopy),
			error_types = errs[:],
			span        = span,
		})
	}
	return out[:]
}

@(private = "file")
attr_has_bool_true :: proc(raw_args: string, key: string) -> bool {
	s := strip_attr_parens(raw_args)
	needle := strings.concatenate({key, ":"}, context.temp_allocator)
	idx := strings.index(s, needle)
	if idx < 0 {
		return false
	}
	rest := strings.trim_space(s[idx + len(needle):])
	return strings.has_prefix(rest, "true")
}

@(private = "file")
extract_service_attr_info :: proc(
	ctx: ^m.Context,
	attrs: []m.Node_Ref,
) -> (svc_name: string, groups: []Rpc_Group_Spec, found: bool, attr_span: m.Span) {
	for a in attrs {
		if !m.ast_valid(ctx, a) || m.ast_kind(ctx, a) != .Attr {
			continue
		}
		if attr_short_name(m.ast_text(ctx, a)) != "service" {
			continue
		}
		found = true
		attr_span = m.ast_span(ctx, a)
		if nm, ok := m.attr_node_named_string(ctx, a, "name"); ok {
			svc_name = nm
		} else if nm2, ok2 := m.attr_node_pos_string(ctx, a, 0); ok2 {
			svc_name = nm2
		}
		raw := m.ast_node_source(ctx, a)
		groups = parse_groups_map(ctx, raw, attr_span)
		break
	}
	return
}

// ============================================================================
// AST Effect Row & Local Enum Inspection
// ============================================================================

@(private = "file")
type_ref_full_src :: proc(ctx: ^m.Context, ref: m.Node_Ref) -> string {
	if !m.ast_valid(ctx, ref) {
		return ""
	}
	src := strings.trim_space(m.ast_node_source(ctx, ref))
	if len(src) > 0 {
		return src
	}
	return m.ast_type_name(ctx, ref)
}

@(private = "file")
strip_fail_restrictions :: proc(raw: string) -> string {
	s := strings.trim_space(raw)
	if lb := strings.index_byte(s, '['); lb >= 0 {
		s = strings.trim_space(s[:lb])
	}
	return s
}

@(private = "file")
parse_op_effect_row :: proc(
	ctx: ^m.Context,
	eff_row: m.Node_Ref,
) -> (fail_types: []string, cap_effects: []string) {
	if !m.ast_valid(ctx, eff_row) {
		return nil, nil
	}
	fails := make([dynamic]string, ctx.arena)
	caps := make([dynamic]string, ctx.arena)
	for ch in m.ast_children(ctx, eff_row) {
		if !m.ast_valid(ctx, ch) {
			continue
		}
		ck := m.ast_kind(ctx, ch)
		entry := ch
		if ck == .Ty_Effect_Entry {
			ech := m.ast_children(ctx, ch)
			if len(ech) == 0 {
				continue
			}
			entry = ech[0]
		}
		if !m.ast_valid(ctx, entry) {
			continue
		}
		ek := m.ast_kind(ctx, entry)
		if ek == .Ty_Var {
			// Polymorphic row variable (| e) — ignore
			continue
		}
		if ek == .Ty_Named {
			nch := m.ast_children(ctx, entry)
			if len(nch) >= 2 && m.ast_type_name(ctx, nch[0]) == "Fail" {
				arg := nch[1]
				if m.ast_kind(ctx, arg) == .Ty_Fail_Set {
					fch := m.ast_children(ctx, arg)
					if len(fch) >= 1 {
						et := strip_fail_restrictions(type_ref_full_src(ctx, fch[0]))
						append_unique(&fails, et)
					}
				} else {
					et := strip_fail_restrictions(type_ref_full_src(ctx, arg))
					append_unique(&fails, et)
				}
				continue
			}
		}
		ename := strings.trim_space(type_ref_full_src(ctx, entry))
		if len(ename) == 0 || ename == "Async" || strings.has_prefix(ename, "Fail<") {
			continue
		}
		// Skip single lowercase row variables like "e"
		if len(ename) <= 2 && ename[0] >= 'a' && ename[0] <= 'z' && strings.index_byte(ename, '.') < 0 {
			continue
		}
		append_unique(&caps, ename)
	}
	return fails[:], caps[:]
}

@(private = "file")
collect_local_enums :: proc(ctx: ^m.Context) -> []Local_Enum_Def {
	out := make([dynamic]Local_Enum_Def, ctx.arena)
	for ref in m.ast_find_all_kind(ctx, .Type_Decl) {
		ev, ok := m.ast_enum_decl(ctx, ref)
		if !ok {
			continue
		}
		ctors := make([]Local_Enum_Ctor, len(ev.ctors), ctx.arena)
		for c, i in ev.ctors {
			ctors[i] = Local_Enum_Ctor{
				name        = c.name,
				field_count = len(c.payloads),
			}
		}
		append(&out, Local_Enum_Def{
			name  = ev.name,
			ctors = ctors,
		})
	}
	return out[:]
}

@(private = "file")
find_local_enum :: proc(local_enums: []Local_Enum_Def, type_name: string) -> (Local_Enum_Def, bool) {
	if strings.index_byte(type_name, '.') >= 0 {
		// Module-qualified type lives in an imported module -> resolve via semantic phase!
		return {}, false
	}
	for le in local_enums {
		if le.name == type_name {
			return le, true
		}
	}
	return {}, false
}

@(private = "file")
count_rpc_services_in_module :: proc(ctx: ^m.Context) -> int {
	cnt := 0
	for ref in m.ast_find_all_kind(ctx, .Effect_Decl) {
		ev, ok := m.ast_effect_decl(ctx, ref)
		if !ok {
			continue
		}
		for a in ev.attrs {
			if m.ast_valid(ctx, a) && m.ast_kind(ctx, a) == .Attr && attr_short_name(m.ast_text(ctx, a)) == "service" {
				cnt += 1
				break
			}
		}
	}
	return cnt
}

// Extract `(Item) -> Unit ! ...` from a `#rpc.stream` op's final `emit` parameter!
@(private = "file")
extract_stream_emit_item :: proc(
	ctx: ^m.Context,
	op: m.Effect_Op_View,
) -> (item_src: string, ok: bool, err_msg: string) {
	if len(op.params) == 0 {
		return "", false, "#rpc.stream operation must have a final callback parameter `emit: (Item) -> Unit ! {Async | e}`"
	}
	last := op.params[len(op.params) - 1]
	if !m.ast_valid(ctx, last.type_ref) || m.ast_kind(ctx, last.type_ref) != .Ty_Fn {
		return "", false, "#rpc.stream operation's final parameter must be a function callback `(Item) -> Unit ! {Async | e}`"
	}
	fch := m.ast_children(ctx, last.type_ref)
	// Ty_Fn children: [0] = ret_ty, [1] = eff_row, [2:] = param types
	if len(fch) != 3 {
		return "", false, "#rpc.stream `emit` callback must take exactly 1 item parameter: `(Item) -> Unit ! {Async | e}`"
	}
	ret_src := strings.trim_space(type_ref_full_src(ctx, fch[0]))
	if len(ret_src) > 0 && ret_src != "Unit" && ret_src != "()" {
		return "", false, "#rpc.stream `emit` callback must return `Unit`"
	}
	item_s := strings.trim_space(type_ref_full_src(ctx, fch[2]))
	if len(item_s) == 0 {
		return "", false, "#rpc.stream `emit` callback item type could not be determined"
	}
	return item_s, true, ""
}

@(private = "file")
parse_service_ops :: proc(
	ctx: ^m.Context,
	ev: m.Effect_Decl_View,
	groups: []Rpc_Group_Spec,
	emit_diags: bool,
) -> (ops: []Rpc_Op_Spec, had_error: bool) {
	out := make([dynamic]Rpc_Op_Spec, ctx.arena)
	seen_names := make([dynamic]string, ctx.arena)
	for op in ev.ops {
		if slice_contains(seen_names[:], op.name) {
			if emit_diags {
				msg := strings.concatenate({"duplicate RPC method name '", op.name, "' in service '", ev.name, "'"}, ctx.arena)
				m.emit_error(ctx, "rpc/duplicate-method", op.span, msg)
			}
			had_error = true
			continue
		}
		append(&seen_names, op.name)

		is_stream := false
		stream_span := op.span
		is_idempotent := true
		explicit_idem := false
		key_required := false
		group_name := "default"
		group_span := op.span

		for ma in op.member_attrs {
			short := attr_short_name(ma.attr_name)
			inner := strip_attr_parens(ma.args_src)
			if short == "stream" {
				is_stream = true
				stream_span = ma.span
			} else if short == "idempotent" {
				is_idempotent = true
				explicit_idem = true
			} else if short == "nonIdempotent" || short == "non_idempotent" {
				is_idempotent = false
				explicit_idem = true
				if attr_has_bool_true(inner, "keyRequired") {
					key_required = true
				}
			}
			// Any rpc op attribute may carry `group: "..."`, `idempotency: "required"`, `idempotent: true`, `keyRequired: true`
			if g, gok := m.attr_raw_named_string(ctx, inner, "group"); gok && len(g) > 0 {
				group_name = g
				group_span = ma.span
			}
			if idm, iok := m.attr_raw_named_string(ctx, inner, "idempotency"); iok {
				if idm == "required" {
					is_idempotent = false
					explicit_idem = true
					key_required = true
				} else if idm == "idempotent" {
					is_idempotent = true
					explicit_idem = true
				} else if idm == "nonIdempotent" {
					is_idempotent = false
					explicit_idem = true
				}
			}
			if attr_has_bool_true(inner, "keyRequired") {
				is_idempotent = false
				explicit_idem = true
				key_required = true
			}
			if attr_has_bool_true(inner, "idempotent") {
				if short == "unary" {
					// Keep idempotent: true as idempotent (or key-based if nonIdempotent)
					is_idempotent = true
					explicit_idem = true
				}
			}
		}
		_ = explicit_idem

		// Validate group reference
		if group_name != "default" {
			found_g := false
			for g in groups {
				if g.name == group_name {
					found_g = true
					break
				}
			}
			if !found_g {
				if emit_diags {
					msg := strings.concatenate(
						{"RPC operation '", op.name, "' references undeclared group '", group_name, "'"},
						ctx.arena,
					)
					m.emit_error(ctx, "rpc/unknown-group", group_span, msg)
				}
				had_error = true
			}
		}

		param_end := len(op.params)
		item_src := ""
		var_item_te: ^Rpc_Type_Expr = nil
		if is_stream {
			its, iok, emsg := extract_stream_emit_item(ctx, op)
			if !iok {
				if emit_diags {
					m.emit_error(ctx, "rpc/invalid-stream-signature", stream_span, emsg)
				}
				had_error = true
				continue
			}
			ret_s := strings.trim_space(type_ref_full_src(ctx, op.ret_type))
			if len(ret_s) > 0 && ret_s != "Unit" && ret_s != "()" {
				if emit_diags {
					m.emit_error(
						ctx,
						"rpc/invalid-stream-signature",
						op.span,
						"#rpc.stream operation must return `Unit`",
					)
				}
				had_error = true
				continue
			}
			item_src = its
			var_item_te = parse_rpc_type_expr(ctx, its)
			param_end = len(op.params) - 1
		}

		op_params := make([]Rpc_Op_Param, param_end, ctx.arena)
		for pi := 0; pi < param_end; pi += 1 {
			p := op.params[pi]
			tsrc := strings.trim_space(type_ref_full_src(ctx, p.type_ref))
			op_params[pi] = Rpc_Op_Param{
				name      = p.name,
				type_src  = tsrc,
				type_expr = parse_rpc_type_expr(ctx, tsrc),
				span      = p.span,
			}
		}

		ret_src := strings.trim_space(type_ref_full_src(ctx, op.ret_type))
		if len(ret_src) == 0 {
			ret_src = "Unit"
		}
		fails, caps := parse_op_effect_row(ctx, op.eff_row)

		append(&out, Rpc_Op_Spec{
			name          = op.name,
			cap_name      = capitalize_first(ctx, op.name),
			group         = group_name,
			group_span    = group_span,
			is_stream     = is_stream,
			stream_span   = stream_span,
			is_idempotent = is_idempotent,
			key_required  = key_required,
			params        = op_params,
			ret_type_src  = ret_src,
			ret_type_expr = parse_rpc_type_expr(ctx, ret_src),
			item_type_src = item_src,
			item_type     = var_item_te,
			fail_types    = fails,
			cap_effects   = caps,
			span          = op.span,
		})
	}
	return out[:], had_error
}

// ============================================================================
// Code Generation Helpers
// ============================================================================

@(private = "file")
catch_helper_name :: proc(ctx: ^m.Context, effect_name: string, err_type: string) -> string {
	return strings.concatenate(
		{"__rpc_catch_", sanitize_ident(ctx, effect_name), "_", sanitize_ident(ctx, err_type)},
		ctx.arena,
	)
}

@(private = "file")
resolve_rpc_alias :: proc(ctx: ^m.Context) -> string {
	needle := ".service"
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
	return "rpc"
}

@(private = "file")
emit_catch_helper :: proc(
	cb: ^m.Code_Builder,
	ctx: ^m.Context,
	rpc_alias: string,
	effect_name: string,
	err_type: string,
	local_enums: []Local_Enum_Def,
) {
	fn_name := catch_helper_name(ctx, effect_name, err_type)
	sname := short_type_name(err_type)
	le, is_local := find_local_enum(local_enums, err_type)

	if !is_local {
		// Resolve error enum constructors in `.Semantic_Transform` phase via `sema_type_info`!
		// Use the user's existing `exp/rpc` import alias so `lookup_catalog_entry` matches cleanly!
		m.cb_str(cb, "#")
		m.cb_str(cb, rpc_alias)
		m.cb_str(cb, ".__resolve_err_catch(")
		m.cb_quoted(cb, err_type)
		m.cb_str(cb, ", ")
		m.cb_quoted(cb, sname)
		m.cb_line(cb, ")")
	}

	m.cb_str(cb, "fn ")
	m.cb_str(cb, fn_name)
	m.cb_str(cb, "(body: () -> Unit ! {exp_rpc_rt.RpcSink, Async, Fail<")
	m.cb_str(cb, err_type)
	m.cb_line(cb, "> | e}) -> Unit ! {exp_rpc_rt.RpcSink, Async | e}")
	m.cb_line(cb, "    handle")
	m.cb_line(cb, "        body()")
	m.cb_line(cb, "    with")
	if is_local && len(le.ctors) > 0 {
		for c in le.ctors {
			m.cb_str(cb, "        fail(")
			m.cb_str(cb, err_type)
			m.cb_str(cb, ".")
			m.cb_str(cb, c.name)
			if c.field_count > 0 {
				m.cb_str(cb, "(")
				for fi := 0; fi < c.field_count; fi += 1 {
					if fi > 0 {
						m.cb_str(cb, ", ")
					}
					m.cb_str(cb, "p")
					m.cb_i64(cb, i64(fi))
				}
				m.cb_str(cb, ")")
			}
			m.cb_str(cb, ") => exp_rpc_rt.RpcSink.emitFrame(exp_rpc_rt.RpcFrame.DomainErr(")
			m.cb_quoted(cb, sname)
			m.cb_str(cb, ", (")
			m.cb_str(cb, err_type)
			m.cb_str(cb, ".")
			m.cb_str(cb, c.name)
			if c.field_count > 0 {
				m.cb_str(cb, "(")
				for fi := 0; fi < c.field_count; fi += 1 {
					if fi > 0 {
						m.cb_str(cb, ", ")
					}
					m.cb_str(cb, "p")
					m.cb_i64(cb, i64(fi))
				}
				m.cb_str(cb, ")")
			}
			m.cb_line(cb, ").encodeWireJson()))")
		}
	} else {
		// Placeholder refined in semantic phase via sema_type_info(ctx, err_type).ctors
		m.cb_str(cb, "        fail(_) => exp_rpc_rt.RpcSink.emitFrame(exp_rpc_rt.RpcFrame.DomainErr(")
		m.cb_quoted(cb, sname)
		m.cb_line(cb, ", \"{}\"))")
	}
	m.cb_line(cb, "    end")
	m.cb_line(cb, "end\n")
}

@(private = "file")
emit_params_payload_json :: proc(cb: ^m.Code_Builder, params: []Rpc_Op_Param) {
	if len(params) == 0 {
		m.cb_str(cb, "\"\\{\\}\"")
		return
	}
	m.cb_str(cb, "\"\\{")
	for p, idx in params {
		if idx > 0 {
			m.cb_str(cb, " ++ \",")
		}
		m.cb_str(cb, "\\\"")
		m.cb_str(cb, p.name)
		m.cb_str(cb, "\\\":\" ++ ")
		emit_rpc_encode_expr(cb, p.type_expr, p.name)
	}
	m.cb_str(cb, " ++ \"\\}\"")
}

@(private = "file")
emit_raise_domain_err_body :: proc(cb: ^m.Code_Builder, err_types: []string, indent: string) {
	if len(err_types) == 0 {
		m.cb_str(cb, indent)
		m.cb_line(cb, "fail(exp_rpc_rt.RemoteError.InvalidResponse(\"unexpected domain error \" ++ et ++ \": \" ++ ej))")
		return
	}
	for et, idx in err_types {
		sname := short_type_name(et)
		m.cb_str(cb, indent)
		if idx == 0 {
			m.cb_str(cb, "if et == ")
		} else {
			m.cb_str(cb, "else if et == ")
		}
		m.cb_quoted(cb, sname)
		m.cb_line(cb, " then")
		m.cb_str(cb, indent)
		m.cb_str(cb, "    de = exp_rpc_rt.decodeSchemaOrRemote(")
		m.cb_quoted(cb, sname)
		m.cb_line(cb, ", do")
		m.cb_str(cb, indent)
		m.cb_str(cb, "        ")
		m.cb_str(cb, et)
		m.cb_line(cb, ".decodeJson(ej)")
		m.cb_str(cb, indent)
		m.cb_line(cb, "    end)")
		m.cb_str(cb, indent)
		m.cb_line(cb, "    fail(de)")
	}
	m.cb_str(cb, indent)
	m.cb_line(cb, "else")
	m.cb_str(cb, indent)
	m.cb_line(cb, "    fail(exp_rpc_rt.RemoteError.InvalidResponse(\"unexpected domain error \" ++ et ++ \": \" ++ ej))")
	m.cb_str(cb, indent)
	m.cb_line(cb, "end")
}

@(private = "file")
emit_on_domain_err_closure :: proc(cb: ^m.Code_Builder, err_types: []string, indent: string) {
	m.cb_str(cb, indent)
	m.cb_line(cb, "do |et, ej|")
	inner_ind := strings.concatenate({indent, "    "}, cb.ctx.arena)
	emit_raise_domain_err_body(cb, err_types, inner_ind)
	m.cb_str(cb, indent)
	m.cb_str(cb, "end")
}

// ============================================================================
// Phase 1 (Syntax): `#rpc.service("name", groups: { ... })`
// ============================================================================

@(private = "file")
handle_rpc_service :: proc(ctx: ^m.Context) {
	if ctx.phase != .Syntax {
		return
	}
	ev, ok := m.ast_effect_decl(ctx, ctx.target_node)
	if !ok {
		m.emit_error(
			ctx,
			"rpc/invalid-target",
			ctx.call_span,
			"#rpc.service can only be applied to an `export effect` declaration",
		)
		return
	}

	svc_name, extra_groups, _, _ := extract_service_attr_info(ctx, ev.attrs)
	if len(svc_name) == 0 {
		raw_args := strip_attr_parens(ctx.invoke_args_src)
		if nm, nok := m.attr_raw_named_string(ctx, raw_args, "name"); nok {
			svc_name = nm
		} else if nm2, n2ok := m.attr_raw_pos_string(ctx, raw_args, 0); n2ok {
			svc_name = nm2
		}
		if len(extra_groups) == 0 {
			extra_groups = parse_groups_map(ctx, raw_args, ctx.call_span)
		}
	}
	if len(svc_name) == 0 {
		m.emit_error(
			ctx,
			"rpc/missing-service-name",
			ctx.call_span,
			"#rpc.service requires a non-empty service name string, e.g. #rpc.service(\"deployments\")",
		)
		return
	}

	ops, had_err := parse_service_ops(ctx, ev, extra_groups, true)
	if had_err {
		return
	}

	// Build full ordered list of active groups (default first if used or no extra groups)
	all_groups := make([dynamic]Rpc_Group_Spec, ctx.arena)
	has_default_ops := false
	for op in ops {
		if op.group == "default" {
			has_default_ops = true
			break
		}
	}
	if has_default_ops || len(extra_groups) == 0 {
		append(&all_groups, Rpc_Group_Spec{
			name     = "default",
			cap_name = "Default",
		})
	}
	for g in extra_groups {
		has_ops := false
		for op in ops {
			if op.group == g.name {
				has_ops = true
				break
			}
		}
		if has_ops {
			append(&all_groups, g)
		}
	}

	// Naming strategy:
	// - Default (dedicated contract module): crisp unprefixed names (`DefaultRoute`, `DefaultReply`, `dispatchDefault`, `rpcHandler`, `rpcClient`, `testClient`, `withLogs`)
	// - Explicit `prefix: true` (when placing multiple `#rpc.service` effects in a single file): `<EffectName>`-prefixed names so they never collide!
	raw_invoke_inner := strip_attr_parens(ctx.invoke_args_src)
	multi := attr_has_bool_true(raw_invoke_inner, "prefix") || count_rpc_services_in_module(ctx) > 1
	upper_pfx := ev.name if multi else ""
	lower_pfx := lowercase_first(ctx, ev.name) if multi else ""

	route_name :: proc(ctx: ^m.Context, pfx: string, g: Rpc_Group_Spec) -> string {
		return strings.concatenate({pfx, g.cap_name, "Route"}, ctx.arena)
	}
	reply_name :: proc(ctx: ^m.Context, pfx: string, g: Rpc_Group_Spec) -> string {
		return strings.concatenate({pfx, g.cap_name, "Reply"}, ctx.arena)
	}
	dispatch_name :: proc(ctx: ^m.Context, pfx: string, g: Rpc_Group_Spec) -> string {
		return strings.concatenate({"dispatch", pfx, g.cap_name}, ctx.arena)
	}

	handler_fn_name := strings.concatenate({lower_pfx, "RpcHandler"}, ctx.arena) if multi else "rpcHandler"
	open_handler_fn_name := strings.concatenate({lower_pfx, "RpcOpenHandler"}, ctx.arena) if multi else "rpcOpenHandler"
	rpc_eff_name := strings.concatenate({ev.name, "Rpc"}, ctx.arena)
	client_handler_name := strings.concatenate({ev.name, "RpcClient"}, ctx.arena)
	client_fn_name := strings.concatenate({lower_pfx, "RpcClient"}, ctx.arena) if multi else "rpcClient"
	test_client_fn_name := strings.concatenate({lower_pfx, "TestClient"}, ctx.arena) if multi else "testClient"
	test_client_with_fn_name := strings.concatenate({lower_pfx, "TestClientWith"}, ctx.arena) if multi else "testClientWith"

	m.add_hygienic_import(ctx, "exp_rpc_rt", "exp/rpc")
	m.add_hygienic_import(ctx, "exp_schema_rt", "exp/schema")

	local_enums := collect_local_enums(ctx)

	// Collect all distinct error types referenced anywhere in ops or groups
	all_err_types := make([dynamic]string, ctx.arena)
	for op in ops {
		for ft in op.fail_types {
			append_unique(&all_err_types, ft)
		}
	}
	for g in all_groups {
		for ge in g.error_types {
			append_unique(&all_err_types, ge)
		}
	}

	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, 8192)
	exp_kw := "export " if ev.is_exported else ""

	// ------------------------------------------------------------------------
	// 1. Per-Error-Type Catch Helpers (Local or Semantic-Resolved Imported)
	// ------------------------------------------------------------------------
	rpc_alias := resolve_rpc_alias(ctx)
	for et in all_err_types {
		emit_catch_helper(&cb, ctx, rpc_alias, ev.name, et, local_enums)
	}

	// ------------------------------------------------------------------------
	// 2. Route Enums & Branded Reply Structs per Group
	// ------------------------------------------------------------------------
	for g in all_groups {
		rname := route_name(ctx, upper_pfx, g)
		repname := reply_name(ctx, upper_pfx, g)

		m.cb_str(&cb, exp_kw)
		m.cb_str(&cb, "enum ")
		m.cb_line(&cb, rname)
		g_op_cnt := 0
		for op in ops {
			if op.group != g.name {
				continue
			}
			g_op_cnt += 1
			m.cb_str(&cb, "    ")
			m.cb_str(&cb, op.cap_name)
			if len(op.params) > 0 {
				m.cb_str(&cb, "(")
				for p, pi in op.params {
					if pi > 0 {
						m.cb_str(&cb, ", ")
					}
					m.cb_str(&cb, p.name)
					m.cb_str(&cb, ": ")
					m.cb_str(&cb, p.type_src)
				}
				m.cb_str(&cb, ")")
			}
			m.cb_byte(&cb, '\n')
		}
		if g_op_cnt == 0 {
			m.cb_line(&cb, "    __Empty")
		}
		m.cb_line(&cb, "end\n")

		m.cb_str(&cb, exp_kw)
		m.cb_str(&cb, "struct ")
		m.cb_line(&cb, repname)
		m.cb_line(&cb, "    done: Bool")
		m.cb_line(&cb, "end\n")
	}

	// ------------------------------------------------------------------------
	// 3. Group Dispatchers (`dispatchDefault(route)`, `dispatch<Group>(route)`)
	// ------------------------------------------------------------------------
	for g in all_groups {
		rname := route_name(ctx, upper_pfx, g)
		repname := reply_name(ctx, upper_pfx, g)
		dname := dispatch_name(ctx, upper_pfx, g)

		// Collect non-group domain errors (caught inside dispatch<Group>)
		// and op capability effects (required in dispatch<Group> signature)
		domain_errs := make([dynamic]string, ctx.arena)
		group_caps := make([dynamic]string, ctx.arena)
		group_ops := make([dynamic]Rpc_Op_Spec, ctx.arena)
		for op in ops {
			if op.group != g.name {
				continue
			}
			append(&group_ops, op)
			for ce in op.cap_effects {
				append_unique(&group_caps, ce)
			}
			for ft in op.fail_types {
				if !slice_contains(g.error_types, ft) {
					append_unique(&domain_errs, ft)
				}
			}
		}

		m.cb_str(&cb, exp_kw)
		m.cb_str(&cb, "fn ")
		m.cb_str(&cb, dname)
		m.cb_str(&cb, "(route: ")
		m.cb_str(&cb, rname)
		m.cb_str(&cb, ") -> ")
		m.cb_str(&cb, repname)
		m.cb_str(&cb, " ! {")
		m.cb_str(&cb, ev.name)
		for ce in group_caps {
			m.cb_str(&cb, ", ")
			m.cb_str(&cb, ce)
		}
		m.cb_str(&cb, ", exp_rpc_rt.RpcSink, Async")
		for ge in g.error_types {
			m.cb_str(&cb, ", Fail<")
			m.cb_str(&cb, ge)
			m.cb_str(&cb, ">")
		}
		m.cb_line(&cb, "}")

		// Open nested catch blocks for each non-group domain error type
		for de, di in domain_errs {
			for _ in 0 ..< di + 1 {
				m.cb_str(&cb, "    ")
			}
			m.cb_str(&cb, catch_helper_name(ctx, ev.name, de))
			m.cb_line(cb = &cb, s = " do")
		}

		base_indent_level := len(domain_errs) + 1
		emit_indent :: proc(cb: ^m.Code_Builder, lvl: int) {
			for _ in 0 ..< lvl {
				m.cb_str(cb, "    ")
			}
		}

		if len(group_ops) == 0 {
			emit_indent(&cb, base_indent_level)
			m.cb_line(&cb, "_ = route")
		} else {
			emit_indent(&cb, base_indent_level)
			m.cb_line(&cb, "match route with")
			for op in group_ops {
				emit_indent(&cb, base_indent_level + 1)
				m.cb_str(&cb, rname)
				m.cb_str(&cb, ".")
				m.cb_str(&cb, op.cap_name)
				if len(op.params) > 0 {
					m.cb_str(&cb, "(")
					for p, pi in op.params {
						if pi > 0 {
							m.cb_str(&cb, ", ")
						}
						m.cb_str(&cb, p.name)
					}
					m.cb_str(&cb, ")")
				}
				m.cb_line(&cb, " then")

				if op.is_stream {
					emit_indent(&cb, base_indent_level + 2)
					m.cb_str(&cb, ev.name)
					m.cb_str(&cb, ".")
					m.cb_str(&cb, op.name)
					m.cb_str(&cb, "(")
					for p, pi in op.params {
						if pi > 0 {
							m.cb_str(&cb, ", ")
						}
						m.cb_str(&cb, p.name)
					}
					if len(op.params) > 0 {
						m.cb_str(&cb, ", ")
					}
					m.cb_line(&cb, "do |item|")
					emit_indent(&cb, base_indent_level + 3)
					m.cb_str(&cb, "exp_rpc_rt.RpcSink.emitFrame(exp_rpc_rt.RpcFrame.Data(")
					emit_rpc_encode_expr(&cb, op.item_type, "item")
					m.cb_line(&cb, "))")
					emit_indent(&cb, base_indent_level + 2)
					m.cb_line(&cb, "end)")
					emit_indent(&cb, base_indent_level + 2)
					m.cb_line(&cb, "exp_rpc_rt.RpcSink.emitFrame(exp_rpc_rt.RpcFrame.End)")
				} else if op.ret_type_expr != nil && op.ret_type_expr.kind == .Unit {
					emit_indent(&cb, base_indent_level + 2)
					m.cb_str(&cb, "_ = ")
					m.cb_str(&cb, ev.name)
					m.cb_str(&cb, ".")
					m.cb_str(&cb, op.name)
					m.cb_str(&cb, "(")
					for p, pi in op.params {
						if pi > 0 {
							m.cb_str(&cb, ", ")
						}
						m.cb_str(&cb, p.name)
					}
					m.cb_line(&cb, ")")
					emit_indent(&cb, base_indent_level + 2)
					m.cb_line(&cb, "exp_rpc_rt.RpcSink.emitFrame(exp_rpc_rt.RpcFrame.Data(\"null\"))")
					emit_indent(&cb, base_indent_level + 2)
					m.cb_line(&cb, "exp_rpc_rt.RpcSink.emitFrame(exp_rpc_rt.RpcFrame.End)")
				} else {
					emit_indent(&cb, base_indent_level + 2)
					m.cb_str(&cb, "res = ")
					m.cb_str(&cb, ev.name)
					m.cb_str(&cb, ".")
					m.cb_str(&cb, op.name)
					m.cb_str(&cb, "(")
					for p, pi in op.params {
						if pi > 0 {
							m.cb_str(&cb, ", ")
						}
						m.cb_str(&cb, p.name)
					}
					m.cb_line(&cb, ")")
					emit_indent(&cb, base_indent_level + 2)
					m.cb_str(&cb, "exp_rpc_rt.RpcSink.emitFrame(exp_rpc_rt.RpcFrame.Data(")
					emit_rpc_encode_expr(&cb, op.ret_type_expr, "res")
					m.cb_line(&cb, "))")
					emit_indent(&cb, base_indent_level + 2)
					m.cb_line(&cb, "exp_rpc_rt.RpcSink.emitFrame(exp_rpc_rt.RpcFrame.End)")
				}
			}
			emit_indent(&cb, base_indent_level)
			m.cb_line(&cb, "end")
		}

		// Close nested catch blocks
		for di := len(domain_errs) - 1; di >= 0; di -= 1 {
			emit_indent(&cb, di + 1)
			m.cb_line(&cb, "end")
		}

		m.cb_str(&cb, "    ")
		m.cb_str(&cb, repname)
		m.cb_line(&cb, " { done: true }")
		m.cb_line(&cb, "end\n")
	}

	// ------------------------------------------------------------------------
	// 4. Static Method Dispatcher + Group Error Boundary (`rpcHandler` & `rpcOpenHandler`)
	// ------------------------------------------------------------------------
	emit_rpc_dispatcher_fn :: proc(
		cb: ^m.Code_Builder,
		ctx: ^m.Context,
		exp_kw: string,
		fn_name: string,
		svc_name: string,
		ev_name: string,
		upper_pfx: string,
		all_groups: []Rpc_Group_Spec,
		ops: []Rpc_Op_Spec,
		is_open_row: bool,
	) {
		m.cb_str(cb, exp_kw)
		m.cb_str(cb, "fn ")
		m.cb_str(cb, fn_name)
		m.cb_line(cb, "(groups: {")
		for g in all_groups {
			rname := strings.concatenate({upper_pfx, g.cap_name, "Route"}, ctx.arena)
			repname := strings.concatenate({upper_pfx, g.cap_name, "Reply"}, ctx.arena)
			m.cb_str(cb, "    ")
			m.cb_str(cb, g.name)
			m.cb_str(cb, ": (exp_rpc_rt.RpcRequest, ")
			m.cb_str(cb, rname)
			m.cb_str(cb, ") -> ")
			m.cb_str(cb, repname)
			m.cb_str(cb, " ! {exp_rpc_rt.RpcSink, Async")
			for ge in g.error_types {
				m.cb_str(cb, ", Fail<")
				m.cb_str(cb, ge)
				m.cb_str(cb, ">")
			}
			if is_open_row {
				m.cb_line(cb, " | e},")
			} else {
				m.cb_line(cb, "},")
			}
		}
		if is_open_row {
			m.cb_line(cb, "}) -> (exp_rpc_rt.RpcRequest, (exp_rpc_rt.RpcFrame) -> Unit ! {Async}) -> Unit ! {Async | e}")
			m.cb_line(cb, "    do |req: exp_rpc_rt.RpcRequest, sendFrame: (exp_rpc_rt.RpcFrame) -> Unit ! {Async}|")
		} else {
			m.cb_line(cb, "}) -> exp_rpc_rt.MountedRpcService")
			m.cb_line(cb, "    exp_rpc_rt.MountedRpcService {")
			m.cb_str(cb, "        service: ")
			m.cb_quoted(cb, svc_name)
			m.cb_line(cb, ",")
			m.cb_line(cb, "        handleFrame: do |req: exp_rpc_rt.RpcRequest, sendFrame: (exp_rpc_rt.RpcFrame) -> Unit ! {Async}|")
		}

		ind := "        " if is_open_row else "            "
		m.cb_str(cb, ind)
		m.cb_line(cb, "use handle exp_rpc_rt.FrameSink(sendFrame)")

		if len(ops) == 0 {
			m.cb_str(cb, ind)
			m.cb_line(cb, "exp_rpc_rt.RpcSink.emitFrame(exp_rpc_rt.RpcFrame.ProtocolErr(\"unknown_method\", \"unknown RPC method: \" ++ req.method))")
		} else {
			for op, idx in ops {
				// Find group spec for this op
				op_group := Rpc_Group_Spec{name = "default", cap_name = "Default"}
				for g in all_groups {
					if g.name == op.group {
						op_group = g
						break
					}
				}
				rname := strings.concatenate({upper_pfx, op_group.cap_name, "Route"}, ctx.arena)

				m.cb_str(cb, ind)
				if idx == 0 {
					m.cb_str(cb, "if req.method == ")
				} else {
					m.cb_str(cb, "else if req.method == ")
				}
				m.cb_quoted(cb, op.name)
				m.cb_line(cb, " then")

				if len(op.params) == 0 {
					m.cb_str(cb, ind)
					m.cb_str(cb, "    decoded: Option<")
					m.cb_str(cb, rname)
					m.cb_str(cb, "> = Some(")
					m.cb_str(cb, rname)
					m.cb_str(cb, ".")
					m.cb_str(cb, op.cap_name)
					m.cb_line(cb, ")")
				} else {
					m.cb_str(cb, ind)
					m.cb_line(cb, "    decoded = exp_rpc_rt.decodeParamsOrEmit(do")
					m.cb_str(cb, ind)
					m.cb_line(cb, "        opts = exp_schema_rt.defaultDecodeOptions()")
					m.cb_str(cb, ind)
					m.cb_line(cb, "        rawObj = exp_schema_rt.parseJson(req.payloadJson)")
					m.cb_str(cb, ind)
					m.cb_line(cb, "        entries = exp_schema_rt.expectObj(rawObj, \"\")")
					for p in op.params {
						m.cb_str(cb, ind)
						m.cb_str(cb, "        v_")
						m.cb_str(cb, p.name)
						m.cb_str(cb, " = match exp_schema_rt.lookupField1(entries, ")
						m.cb_quoted(cb, p.name)
						m.cb_line(cb, ") with")
						m.cb_str(cb, ind)
						m.cb_line(cb, "            Some(fv) then fv")
						if p.type_expr != nil && p.type_expr.kind == .Option {
							m.cb_str(cb, ind)
							m.cb_line(cb, "            None then exp_schema_rt.jNull()")
						} else {
							m.cb_str(cb, ind)
							m.cb_str(cb, "            None then fail(exp_schema_rt.SchemaError.MissingField(\"\", ")
							m.cb_quoted(cb, p.name)
							m.cb_line(cb, "))")
						}
						m.cb_str(cb, ind)
						m.cb_line(cb, "        end")
						m.cb_str(cb, ind)
						m.cb_str(cb, "        p_")
						m.cb_str(cb, p.name)
						m.cb_str(cb, " = ")
						v_expr := strings.concatenate({"v_", p.name}, ctx.arena)
						path_lit := strings.concatenate({"\"", p.name, "\""}, ctx.arena)
						emit_rpc_decode_val_expr(cb, p.type_expr, v_expr, path_lit, "opts")
						m.cb_byte(cb, '\n')
					}
					m.cb_str(cb, ind)
					m.cb_str(cb, "        ")
					m.cb_str(cb, rname)
					m.cb_str(cb, ".")
					m.cb_str(cb, op.cap_name)
					m.cb_str(cb, "(")
					for p, pi in op.params {
						if pi > 0 {
							m.cb_str(cb, ", ")
						}
						m.cb_str(cb, "p_")
						m.cb_str(cb, p.name)
					}
					m.cb_line(cb, ")")
					m.cb_str(cb, ind)
					m.cb_line(cb, "    end)")
				}

				m.cb_str(cb, ind)
				m.cb_line(cb, "    match decoded with")
				m.cb_str(cb, ind)
				m.cb_line(cb, "        Some(rt) then")
				for ge, gi in op_group.error_types {
					m.cb_str(cb, ind)
					m.cb_str(cb, "            ")
					for _ in 0 ..< gi {
						m.cb_str(cb, "    ")
					}
					m.cb_str(cb, catch_helper_name(ctx, ev_name, ge))
					m.cb_line(cb, " do")
				}
				m.cb_str(cb, ind)
				m.cb_str(cb, "            ")
				for _ in 0 ..< len(op_group.error_types) {
					m.cb_str(cb, "    ")
				}
				m.cb_str(cb, "_ = groups.")
				m.cb_str(cb, op_group.name)
				m.cb_line(cb, "(req, rt)")
				m.cb_str(cb, ind)
				m.cb_str(cb, "            ")
				for _ in 0 ..< len(op_group.error_types) {
					m.cb_str(cb, "    ")
				}
				m.cb_line(cb, "()")
				for gi := len(op_group.error_types) - 1; gi >= 0; gi -= 1 {
					m.cb_str(cb, ind)
					m.cb_str(cb, "            ")
					for _ in 0 ..< gi {
						m.cb_str(cb, "    ")
					}
					m.cb_line(cb, "end")
				}
				m.cb_str(cb, ind)
				m.cb_line(cb, "        None then ()")
				m.cb_str(cb, ind)
				m.cb_line(cb, "    end")
			}
			m.cb_str(cb, ind)
			m.cb_line(cb, "else")
			m.cb_str(cb, ind)
			m.cb_line(cb, "    exp_rpc_rt.RpcSink.emitFrame(exp_rpc_rt.RpcFrame.ProtocolErr(\"unknown_method\", \"unknown RPC method: \" ++ req.method))")
			m.cb_str(cb, ind)
			m.cb_line(cb, "end")
		}

		if is_open_row {
			m.cb_line(cb, "    end")
		} else {
			m.cb_line(cb, "        end,")
			m.cb_line(cb, "    }")
		}
		m.cb_line(cb, "end\n")
	}

	emit_rpc_dispatcher_fn(
		&cb, ctx, exp_kw, handler_fn_name, svc_name, ev.name, upper_pfx, all_groups[:], ops, false,
	)
	emit_rpc_dispatcher_fn(
		&cb, ctx, exp_kw, open_handler_fn_name, svc_name, ev.name, upper_pfx, all_groups[:], ops, true,
	)

	// ------------------------------------------------------------------------
	// 5. Generated Remote Client Effect `export effect <Name>Rpc`
	// ------------------------------------------------------------------------
	m.cb_str(&cb, exp_kw)
	m.cb_str(&cb, "effect ")
	m.cb_line(&cb, rpc_eff_name)
	for op in ops {
		// Effective errors = op.fail_types U group.error_types
		eff_errs := make([dynamic]string, ctx.arena)
		for ft in op.fail_types {
			append_unique(&eff_errs, ft)
		}
		for g in all_groups {
			if g.name == op.group {
				for ge in g.error_types {
					append_unique(&eff_errs, ge)
				}
				break
			}
		}

		if op.is_stream {
			// 5a. Callback form: `logs(id, emit: (Item) -> Unit ! {Async | e}) -> Unit ! {Async, Fail<...>, Fail<RemoteError> | e}`
			m.cb_str(&cb, "    ")
			m.cb_str(&cb, op.name)
			m.cb_str(&cb, "(")
			for p, pi in op.params {
				if pi > 0 {
					m.cb_str(&cb, ", ")
				}
				m.cb_str(&cb, p.name)
				m.cb_str(&cb, ": ")
				m.cb_str(&cb, p.type_src)
			}
			if len(op.params) > 0 {
				m.cb_str(&cb, ", ")
			}
			m.cb_str(&cb, "emit: (")
			m.cb_str(&cb, op.item_type_src)
			m.cb_str(&cb, ") -> Unit ! {Async | e}) -> Unit ! {Async")
			for et in eff_errs {
				m.cb_str(&cb, ", Fail<")
				m.cb_str(&cb, et)
				m.cb_str(&cb, ">")
			}
			m.cb_line(&cb, ", Fail<exp_rpc_rt.RemoteError> | e}")

			// 5b. Scoped pull form: `openLogs(id, body: (StreamReader<Item>) -> Unit ! {Async, Fail<RemoteError> | e}) -> Unit ! {... | e}`
			m.cb_str(&cb, "    open")
			m.cb_str(&cb, op.cap_name)
			m.cb_str(&cb, "(")
			for p, pi in op.params {
				if pi > 0 {
					m.cb_str(&cb, ", ")
				}
				m.cb_str(&cb, p.name)
				m.cb_str(&cb, ": ")
				m.cb_str(&cb, p.type_src)
			}
			if len(op.params) > 0 {
				m.cb_str(&cb, ", ")
			}
			m.cb_str(&cb, "body: (exp_rpc_rt.StreamReader<")
			m.cb_str(&cb, op.item_type_src)
			m.cb_str(&cb, ">) -> Unit ! {Async, Fail<exp_rpc_rt.RemoteError> | e}) -> Unit ! {Async")
			for et in eff_errs {
				m.cb_str(&cb, ", Fail<")
				m.cb_str(&cb, et)
				m.cb_str(&cb, ">")
			}
			m.cb_line(&cb, ", Fail<exp_rpc_rt.RemoteError> | e}")

			// 5c. Owned affine stream handle: `acquireLogs(id) -> Stream<Item> ! {Async, Fail<...>, Fail<RemoteError>}`
			m.cb_str(&cb, "    acquire")
			m.cb_str(&cb, op.cap_name)
			m.cb_str(&cb, "(")
			for p, pi in op.params {
				if pi > 0 {
					m.cb_str(&cb, ", ")
				}
				m.cb_str(&cb, p.name)
				m.cb_str(&cb, ": ")
				m.cb_str(&cb, p.type_src)
			}
			m.cb_str(&cb, ") -> exp_rpc_rt.Stream<")
			m.cb_str(&cb, op.item_type_src)
			m.cb_str(&cb, "> ! {Async")
			for et in eff_errs {
				m.cb_str(&cb, ", Fail<")
				m.cb_str(&cb, et)
				m.cb_str(&cb, ">")
			}
			m.cb_line(&cb, ", Fail<exp_rpc_rt.RemoteError>}")
		} else {
			// Unary remote op
			m.cb_str(&cb, "    ")
			m.cb_str(&cb, op.name)
			m.cb_str(&cb, "(")
			for p, pi in op.params {
				if pi > 0 {
					m.cb_str(&cb, ", ")
				}
				m.cb_str(&cb, p.name)
				m.cb_str(&cb, ": ")
				m.cb_str(&cb, p.type_src)
			}
			if op.key_required {
				if len(op.params) > 0 {
					m.cb_str(&cb, ", ")
				}
				m.cb_str(&cb, "key: exp_rpc_rt.IdempotencyKey")
			}
			m.cb_str(&cb, ") -> ")
			m.cb_str(&cb, op.ret_type_src)
			m.cb_str(&cb, " ! {Async")
			for et in eff_errs {
				m.cb_str(&cb, ", Fail<")
				m.cb_str(&cb, et)
				m.cb_str(&cb, ">")
			}
			m.cb_line(&cb, ", Fail<exp_rpc_rt.RemoteError>}")
		}
	}
	m.cb_line(&cb, "end\n")

	// ------------------------------------------------------------------------
	// 6. Generic Return-Polymorphic Scoped Helpers `with<OpCap><r>(...)`
	// ------------------------------------------------------------------------
	for op in ops {
		if !op.is_stream {
			continue
		}
		eff_errs := make([dynamic]string, ctx.arena)
		for ft in op.fail_types {
			append_unique(&eff_errs, ft)
		}
		for g in all_groups {
			if g.name == op.group {
				for ge in g.error_types {
					append_unique(&eff_errs, ge)
				}
				break
			}
		}
		with_name := strings.concatenate({"with", upper_pfx, op.cap_name}, ctx.arena)
		m.cb_str(&cb, exp_kw)
		m.cb_str(&cb, "fn ")
		m.cb_str(&cb, with_name)
		m.cb_str(&cb, "<r>(")
		for p, pi in op.params {
			if pi > 0 {
				m.cb_str(&cb, ", ")
			}
			m.cb_str(&cb, p.name)
			m.cb_str(&cb, ": ")
			m.cb_str(&cb, p.type_src)
		}
		if len(op.params) > 0 {
			m.cb_str(&cb, ", ")
		}
		m.cb_str(&cb, "body: (exp_rpc_rt.StreamReader<")
		m.cb_str(&cb, op.item_type_src)
		m.cb_str(&cb, ">) -> r ! {Async, Fail<exp_rpc_rt.RemoteError> | e}) -> r ! {")
		m.cb_str(&cb, rpc_eff_name)
		m.cb_str(&cb, ", Async")
		for et in eff_errs {
			m.cb_str(&cb, ", Fail<")
			m.cb_str(&cb, et)
			m.cb_str(&cb, ">")
		}
		m.cb_line(&cb, ", Fail<exp_rpc_rt.RemoteError> | e}")
		m.cb_str(&cb, "    stream = ")
		m.cb_str(&cb, rpc_eff_name)
		m.cb_str(&cb, ".acquire")
		m.cb_str(&cb, op.cap_name)
		m.cb_str(&cb, "(")
		for p, pi in op.params {
			if pi > 0 {
				m.cb_str(&cb, ", ")
			}
			m.cb_str(&cb, p.name)
		}
		m.cb_line(&cb, ")")
		m.cb_line(&cb, "    body(stream.reader())")
		m.cb_line(&cb, "end\n")
	}

	// ------------------------------------------------------------------------
	// 7. Generated Client Handler (`<Name>RpcClient`) & Factories (`rpcClient`, `testClient`, `testClientWith`)
	// ------------------------------------------------------------------------
	m.cb_str(&cb, exp_kw)
	m.cb_str(&cb, "handler ")
	m.cb_str(&cb, client_handler_name)
	m.cb_str(&cb, "(cfg: exp_rpc_rt.RpcClientConfig): ")
	m.cb_line(&cb, rpc_eff_name)
	m.cb_line(&cb, "    callCounter = Ref.new(0)")

	for op in ops {
		eff_errs := make([dynamic]string, ctx.arena)
		for ft in op.fail_types {
			append_unique(&eff_errs, ft)
		}
		for g in all_groups {
			if g.name == op.group {
				for ge in g.error_types {
					append_unique(&eff_errs, ge)
				}
				break
			}
		}

		if op.is_stream {
			// Callback stream handler
			m.cb_str(&cb, "    fn ")
			m.cb_str(&cb, op.name)
			m.cb_str(&cb, "(")
			for p, pi in op.params {
				if pi > 0 {
					m.cb_str(&cb, ", ")
				}
				m.cb_str(&cb, p.name)
			}
			if len(op.params) > 0 {
				m.cb_str(&cb, ", ")
			}
			m.cb_line(&cb, "emit)")
			m.cb_str(&cb, "        payloadJson = ")
			emit_params_payload_json(&cb, op.params)
			m.cb_byte(&cb, '\n')
			m.cb_line(&cb, "        domErr = exp_rpc_rt.invokeCallbackStream(")
			m.cb_line(&cb, "            cfg,")
			m.cb_line(&cb, "            callCounter,")
			m.cb_str(&cb, "            ")
			m.cb_quoted(&cb, svc_name)
			m.cb_line(&cb, ",")
			m.cb_str(&cb, "            ")
			m.cb_quoted(&cb, op.name)
			m.cb_line(&cb, ",")
			m.cb_line(&cb, "            payloadJson,")
			m.cb_line(&cb, "            do |raw|")
			m.cb_str(&cb, "                exp_rpc_rt.decodeSchemaOrRemote(")
			m.cb_quoted(&cb, strings.concatenate({ev.name, ".", op.name, " item"}, ctx.arena))
			m.cb_line(&cb, ", do")
			emit_rpc_decode_json_body(&cb, op.item_type, "raw", "                    ")
			m.cb_line(&cb, "                end)")
			m.cb_line(&cb, "            end,")
			m.cb_line(&cb, "            emit,")
			m.cb_line(&cb, "        )")
			m.cb_line(&cb, "        match domErr with")
			m.cb_line(&cb, "            Some((et, ej)) then")
			emit_raise_domain_err_body(&cb, eff_errs[:], "                ")
			m.cb_line(&cb, "            None then ()")
			m.cb_line(&cb, "        end")
			m.cb_line(&cb, "    end")

			// Scoped pull stream handler (`open<OpCap>`)
			m.cb_str(&cb, "    fn open")
			m.cb_str(&cb, op.cap_name)
			m.cb_str(&cb, "(")
			for p, pi in op.params {
				if pi > 0 {
					m.cb_str(&cb, ", ")
				}
				m.cb_str(&cb, p.name)
			}
			if len(op.params) > 0 {
				m.cb_str(&cb, ", ")
			}
			m.cb_line(&cb, "body)")
			m.cb_str(&cb, "        payloadJson = ")
			emit_params_payload_json(&cb, op.params)
			m.cb_byte(&cb, '\n')
			m.cb_line(&cb, "        outcome = exp_rpc_rt.invokeOpenStream(")
			m.cb_line(&cb, "            cfg,")
			m.cb_line(&cb, "            callCounter,")
			m.cb_str(&cb, "            ")
			m.cb_quoted(&cb, svc_name)
			m.cb_line(&cb, ",")
			m.cb_str(&cb, "            ")
			m.cb_quoted(&cb, op.name)
			m.cb_line(&cb, ",")
			m.cb_line(&cb, "            payloadJson,")
			m.cb_line(&cb, "            do |raw|")
			m.cb_str(&cb, "                exp_rpc_rt.decodeSchemaOrRemote(")
			m.cb_quoted(&cb, strings.concatenate({ev.name, ".", op.name, " item"}, ctx.arena))
			m.cb_line(&cb, ", do")
			emit_rpc_decode_json_body(&cb, op.item_type, "raw", "                    ")
			m.cb_line(&cb, "                end)")
			m.cb_line(&cb, "            end,")
			m.cb_line(&cb, "            body,")
			m.cb_line(&cb, "        )")
			m.cb_line(&cb, "        match outcome with")
			m.cb_line(&cb, "            exp_rpc_rt.RpcOpenOutcome.Ok(_) then ()")
			m.cb_line(&cb, "            exp_rpc_rt.RpcOpenOutcome.DomainErr(et, ej) then")
			emit_raise_domain_err_body(&cb, eff_errs[:], "                ")
			m.cb_line(&cb, "        end")
			m.cb_line(&cb, "    end")

			// Affine owned stream handler (`acquire<OpCap>`)
			m.cb_str(&cb, "    fn acquire")
			m.cb_str(&cb, op.cap_name)
			m.cb_str(&cb, "(")
			for p, pi in op.params {
				if pi > 0 {
					m.cb_str(&cb, ", ")
				}
				m.cb_str(&cb, p.name)
			}
			m.cb_line(&cb, ")")
			m.cb_str(&cb, "        payloadJson = ")
			emit_params_payload_json(&cb, op.params)
			m.cb_byte(&cb, '\n')
			m.cb_line(&cb, "        exp_rpc_rt.invokeAcquireStream(")
			m.cb_line(&cb, "            cfg,")
			m.cb_line(&cb, "            callCounter,")
			m.cb_str(&cb, "            ")
			m.cb_quoted(&cb, svc_name)
			m.cb_line(&cb, ",")
			m.cb_str(&cb, "            ")
			m.cb_quoted(&cb, op.name)
			m.cb_line(&cb, ",")
			m.cb_line(&cb, "            payloadJson,")
			m.cb_line(&cb, "            do |raw|")
			m.cb_str(&cb, "                exp_rpc_rt.decodeSchemaOrRemote(")
			m.cb_quoted(&cb, strings.concatenate({ev.name, ".", op.name, " item"}, ctx.arena))
			m.cb_line(&cb, ", do")
			emit_rpc_decode_json_body(&cb, op.item_type, "raw", "                    ")
			m.cb_line(&cb, "                end)")
			m.cb_line(&cb, "            end,")
			emit_on_domain_err_closure(&cb, eff_errs[:], "            ")
			m.cb_line(&cb, ",")
			m.cb_line(&cb, "        )")
			m.cb_line(&cb, "    end")
		} else {
			// Unary handler
			m.cb_str(&cb, "    fn ")
			m.cb_str(&cb, op.name)
			m.cb_str(&cb, "(")
			for p, pi in op.params {
				if pi > 0 {
					m.cb_str(&cb, ", ")
				}
				m.cb_str(&cb, p.name)
			}
			if op.key_required {
				if len(op.params) > 0 {
					m.cb_str(&cb, ", ")
				}
				m.cb_str(&cb, "key")
			}
			m.cb_line(&cb, ")")
			m.cb_str(&cb, "        payloadJson = ")
			emit_params_payload_json(&cb, op.params)
			m.cb_byte(&cb, '\n')
			m.cb_line(&cb, "        exp_rpc_rt.invokeUnary(")
			m.cb_line(&cb, "            cfg,")
			m.cb_line(&cb, "            callCounter,")
			m.cb_str(&cb, "            ")
			m.cb_quoted(&cb, svc_name)
			m.cb_line(&cb, ",")
			m.cb_str(&cb, "            ")
			m.cb_quoted(&cb, op.name)
			m.cb_line(&cb, ",")
			m.cb_line(&cb, "            payloadJson,")
			if op.is_idempotent {
				m.cb_line(&cb, "            exp_rpc_rt.RpcIdempotency.Idempotent,")
			} else {
				m.cb_line(&cb, "            exp_rpc_rt.RpcIdempotency.NonIdempotent,")
			}
			if op.key_required {
				m.cb_line(&cb, "            Some(key),")
			} else {
				m.cb_line(&cb, "            None,")
			}
			if op.ret_type_expr != nil && op.ret_type_expr.kind == .Unit {
				m.cb_line(&cb, "            do |_raw| () end,")
			} else {
				m.cb_line(&cb, "            do |raw|")
				m.cb_str(&cb, "                exp_rpc_rt.decodeSchemaOrRemote(")
				m.cb_quoted(&cb, strings.concatenate({ev.name, ".", op.name}, ctx.arena))
				m.cb_line(&cb, ", do")
				emit_rpc_decode_json_body(&cb, op.ret_type_expr, "raw", "                    ")
				m.cb_line(&cb, "                end)")
				m.cb_line(&cb, "            end,")
			}
			emit_on_domain_err_closure(&cb, eff_errs[:], "            ")
			m.cb_line(&cb, ",")
			m.cb_line(&cb, "        )")
			m.cb_line(&cb, "    end")
		}
	}
	m.cb_line(&cb, "end\n")

	// Factories: rpcClient(cfg), testClient(mounted), testClientWith(mounted, faults, retry)
	m.cb_str(&cb, exp_kw)
	m.cb_str(&cb, "fn ")
	m.cb_str(&cb, client_fn_name)
	m.cb_str(&cb, "(cfg: exp_rpc_rt.RpcClientConfig) -> Handler<")
	m.cb_str(&cb, rpc_eff_name)
	m.cb_line(&cb, ">")
	m.cb_str(&cb, "    ")
	m.cb_str(&cb, client_handler_name)
	m.cb_line(&cb, "(cfg)")
	m.cb_line(&cb, "end\n")

	m.cb_str(&cb, exp_kw)
	m.cb_str(&cb, "fn ")
	m.cb_str(&cb, test_client_fn_name)
	m.cb_str(&cb, "(mounted: exp_rpc_rt.MountedRpcService) -> Handler<")
	m.cb_str(&cb, rpc_eff_name)
	m.cb_line(&cb, ">")
	m.cb_str(&cb, "    ")
	m.cb_str(&cb, client_handler_name)
	m.cb_line(&cb, "(exp_rpc_rt.RpcClientConfig {")
	m.cb_str(&cb, "        url: ")
	m.cb_quoted(&cb, strings.concatenate({"inproc://", svc_name}, ctx.arena))
	m.cb_line(&cb, ",")
	m.cb_line(&cb, "        transport: Some(exp_rpc_rt.inProcessTransport(mounted)),")
	m.cb_line(&cb, "    })")
	m.cb_line(&cb, "end\n")

	m.cb_str(&cb, exp_kw)
	m.cb_str(&cb, "fn ")
	m.cb_str(&cb, test_client_with_fn_name)
	m.cb_str(&cb, "(mounted: exp_rpc_rt.MountedRpcService, faults: exp_rpc_rt.FaultInjector, retry: exp_rpc_rt.RetryConfig) -> Handler<")
	m.cb_str(&cb, rpc_eff_name)
	m.cb_line(&cb, ">")
	m.cb_str(&cb, "    ")
	m.cb_str(&cb, client_handler_name)
	m.cb_line(&cb, "(exp_rpc_rt.RpcClientConfig {")
	m.cb_str(&cb, "        url: ")
	m.cb_quoted(&cb, strings.concatenate({"inproc://", svc_name}, ctx.arena))
	m.cb_line(&cb, ",")
	m.cb_line(&cb, "        retry: retry,")
	m.cb_line(&cb, "        transport: Some(exp_rpc_rt.faultInjectingTransport(mounted, faults)),")
	m.cb_line(&cb, "    })")
	m.cb_line(&cb, "end")

	m.append_decl(ctx, m.cb_string(&cb))
}

// ============================================================================
// Phase 2 (Semantic): Resolve Imported Error Enum Constructors via `sema_type_info`
// ============================================================================

@(private = "file")
handle_rpc_resolve_err_catch :: proc(ctx: ^m.Context) {
	if ctx.phase != .Semantic_Transform {
		return
	}
	fv, ok := m.ast_fn_decl(ctx, ctx.target_node)
	if !ok {
		return
	}
	raw_args := strip_attr_parens(ctx.invoke_args_src)
	err_type, ok1 := m.attr_raw_pos_string(ctx, raw_args, 0)
	short_name, ok2 := m.attr_raw_pos_string(ctx, raw_args, 1)
	if !ok1 || len(err_type) == 0 {
		return
	}
	if !ok2 || len(short_name) == 0 {
		short_name = short_type_name(err_type)
	}

	ti, has_ti := m.sema_type_info(ctx, err_type)
	if !has_ti || len(ti.ctors) == 0 {
		m.emit_error(
			ctx,
			"rpc/unresolved-error-enum",
			fv.span,
			strings.concatenate(
				{"#rpc.service could not resolve enum constructors for imported error type '", err_type, "'"},
				ctx.arena,
			),
		)
		return
	}

	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, 512)
	m.cb_str(&cb, "fn ")
	m.cb_str(&cb, fv.name)
	m.cb_str(&cb, "(body: () -> Unit ! {exp_rpc_rt.RpcSink, Async, Fail<")
	m.cb_str(&cb, err_type)
	m.cb_line(&cb, "> | e}) -> Unit ! {exp_rpc_rt.RpcSink, Async | e}")
	m.cb_line(&cb, "    handle")
	m.cb_line(&cb, "        body()")
	m.cb_line(&cb, "    with")
	for c in ti.ctors {
		fcnt := len(c.fields)
		m.cb_str(&cb, "        fail(")
		m.cb_str(&cb, err_type)
		m.cb_str(&cb, ".")
		m.cb_str(&cb, c.name)
		if fcnt > 0 {
			m.cb_str(&cb, "(")
			for fi := 0; fi < fcnt; fi += 1 {
				if fi > 0 {
					m.cb_str(&cb, ", ")
				}
				m.cb_str(&cb, "p")
				m.cb_i64(&cb, i64(fi))
			}
			m.cb_str(&cb, ")")
		}
		m.cb_str(&cb, ") => exp_rpc_rt.RpcSink.emitFrame(exp_rpc_rt.RpcFrame.DomainErr(")
		m.cb_quoted(&cb, short_name)
		m.cb_str(&cb, ", (")
		m.cb_str(&cb, err_type)
		m.cb_str(&cb, ".")
		m.cb_str(&cb, c.name)
		if fcnt > 0 {
			m.cb_str(&cb, "(")
			for fi := 0; fi < fcnt; fi += 1 {
				if fi > 0 {
					m.cb_str(&cb, ", ")
				}
				m.cb_str(&cb, "p")
				m.cb_i64(&cb, i64(fi))
			}
			m.cb_str(&cb, ")")
		}
		m.cb_line(&cb, ").encodeWireJson()))")
	}
	m.cb_line(&cb, "    end")
	m.cb_line(&cb, "end")

	m.set_replacement(ctx, m.cb_string(&cb))
}

// ============================================================================
// Phase 3 (Validate): Module-Wide Compile-Time Diagnostics
// ============================================================================

@(private = "file")
handle_rpc_validate_module :: proc(ctx: ^m.Context) {
	seen_services := make([dynamic]string, ctx.arena)
	for eff_ref in m.ast_find_all_kind(ctx, .Effect_Decl) {
		ev, ok := m.ast_effect_decl(ctx, eff_ref)
		if !ok {
			continue
		}
		svc_name, groups, is_svc, attr_span := extract_service_attr_info(ctx, ev.attrs)
		if !is_svc {
			continue
		}
		if len(svc_name) == 0 {
			m.emit_error(
				ctx,
				"rpc/missing-service-name",
				attr_span,
				"#rpc.service requires a non-empty service name string",
			)
			continue
		}
		if slice_contains(seen_services[:], svc_name) {
			msg := strings.concatenate({"duplicate #rpc.service name '", svc_name, "' in module"}, ctx.arena)
			m.emit_error(ctx, "rpc/duplicate-service", attr_span, msg)
		} else {
			append(&seen_services, svc_name)
		}
		// Validate duplicate group names
		seen_groups := make([dynamic]string, ctx.arena)
		for g in groups {
			if g.name == "default" {
				m.emit_error(
					ctx,
					"rpc/reserved-group",
					g.span,
					"group name 'default' is reserved and always implicitly available",
				)
			} else if slice_contains(seen_groups[:], g.name) {
				msg := strings.concatenate({"duplicate group name '", g.name, "' in #rpc.service"}, ctx.arena)
				m.emit_error(ctx, "rpc/duplicate-group", g.span, msg)
			} else {
				append(&seen_groups, g.name)
			}
		}
		// Re-run op validation (catches invalid #rpc.stream signatures, duplicate methods, unknown groups)
		_, _ = parse_service_ops(ctx, ev, groups, true)
	}
}
