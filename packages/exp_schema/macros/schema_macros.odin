package schema_macros

import "core:strconv"
import "core:strings"
import m "exp_sdk:exp_macro"

// ============================================================================
// Wasm Entry Points
// ============================================================================

@(export, link_name = "schema_derive_codec")
entry_schema_derive_codec :: proc "contextless" (req_ptr, req_len, out_len_ptr: u32) -> u32 {
	return m.wasm_dispatch_entry(req_ptr, req_len, out_len_ptr, handle_schema_derive_codec)
}

@(export, link_name = "schema_model")
entry_schema_model :: proc "contextless" (req_ptr, req_len, out_len_ptr: u32) -> u32 {
	return m.wasm_dispatch_entry(req_ptr, req_len, out_len_ptr, handle_schema_model)
}

@(export, link_name = "schema_validate_module")
entry_schema_validate_module :: proc "contextless" (req_ptr, req_len, out_len_ptr: u32) -> u32 {
	return m.wasm_dispatch_entry(req_ptr, req_len, out_len_ptr, handle_schema_validate_module)
}

// ============================================================================
// Shared Types & Attribute Parsing
// ============================================================================

GENERATED_MARKER :: "-- @exp_schema_generated"

Refine_Spec :: struct {
	fn_name: string,
	message: string,
	span:    m.Span,
}

Migrate_Spec :: struct {
	from_version: i64,
	fn_name:      string,
	span:         m.Span,
}

Schema_Attrs :: struct {
	has_min_len:         bool,
	min_len:             i64,
	min_len_span:        m.Span,

	has_max_len:         bool,
	max_len:             i64,
	max_len_span:        m.Span,

	has_min:             bool,
	min_is_float:        bool,
	min_int:             i64,
	min_float:           f64,
	min_span:            m.Span,

	has_max:             bool,
	max_is_float:        bool,
	max_int:             i64,
	max_float:           f64,
	max_span:            m.Span,

	non_empty:           bool,
	non_empty_span:      m.Span,

	has_pattern:         bool,
	pattern:             string,
	pattern_span:        m.Span,

	is_email:            bool,
	email_span:          m.Span,

	is_uuid_v4:          bool,
	uuid_span:           m.Span,

	refinements:         [dynamic]Refine_Spec,
	migrations:          [dynamic]Migrate_Spec,

	has_rename:          bool,
	rename:              string,

	aliases:             [dynamic]string,
	only_variants:       [dynamic]string,
	only_span:           m.Span,
	except_variants:     [dynamic]string,

	is_generated:        bool,
	gen_uuid_v4:         bool,
	gen_now:             bool,

	has_http_status:     bool,
	http_status:         i64,
	http_status_span:    m.Span,

	has_version:         bool,
	version:             i64,

	is_secret:           bool,
	secret_span:         m.Span,
	allow_public_secret: bool,
	is_preserve:         bool,
}

Type_Expr_Kind :: enum u8 {
	String,
	Int,
	Float,
	Bool,
	Unit,
	JsonVal,
	Option,
	Patch,
	List,
	Map,
	Secret,
	Named,
}

Type_Expr :: struct {
	kind:     Type_Expr_Kind,
	name:     string,
	raw_src:  string,
	inner:    ^Type_Expr,
}

Encode_Policy :: enum u8 {
	Public,
	Private,
	Database,
	Wire,
}

init_schema_attrs :: proc(ctx: ^m.Context) -> Schema_Attrs {
	return Schema_Attrs{
		refinements     = make([dynamic]Refine_Spec, ctx.arena),
		migrations      = make([dynamic]Migrate_Spec, ctx.arena),
		aliases         = make([dynamic]string, ctx.arena),
		only_variants   = make([dynamic]string, ctx.arena),
		except_variants = make([dynamic]string, ctx.arena),
	}
}

has_any_refinement_attr :: proc(sa: ^Schema_Attrs) -> bool {
	return sa.has_min_len || sa.has_max_len || sa.has_min || sa.has_max ||
		sa.non_empty || sa.has_pattern || sa.is_email || sa.is_uuid_v4 ||
		len(sa.refinements) > 0
}

attr_short_name :: proc(raw_name: string) -> string {
	idx := strings.last_index_byte(raw_name, '.')
	if idx >= 0 && idx + 1 < len(raw_name) {
		return raw_name[idx + 1:]
	}
	return raw_name
}

// Extract the user's import alias for exp/schema from invoke_args_src (e.g. "#derive(s.Codec)" -> "s")
// avoiding prepending a hygienic import whenever the user already has an alias, so user source spans never shift!
resolve_schema_alias :: proc(ctx: ^m.Context, macro_suffix: string) -> string {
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
	mod_path := ctx.macro_module_path if len(ctx.macro_module_path) > 0 else "exp/schema"
	m.add_hygienic_import(ctx, "m_schema", mod_path)
	return "m_schema"
}

// Extract substring inside outermost '(' ... ')' of an attribute invocation source like `#schema.minLen(3)`
extract_paren_inner :: proc(raw: string) -> string {
	lp := strings.index_byte(raw, '(')
	if lp < 0 {
		return strings.trim_space(raw)
	}
	rp := strings.last_index_byte(raw, ')')
	if rp <= lp {
		return ""
	}
	return strings.trim_space(raw[lp + 1 : rp])
}

// Unescape a quoted EXP string literal starting at first '"'
extract_quoted_str :: proc(ctx: ^m.Context, raw: string) -> (string, bool) {
	first := strings.index_byte(raw, '"')
	if first < 0 || first + 1 >= len(raw) {
		return "", false
	}
	buf := make([dynamic]u8, 0, len(raw), ctx.arena)
	i := first + 1
	for i < len(raw) {
		c := raw[i]
		if c == '"' {
			return string(buf[:]), true
		}
		if c == '\\' && i + 1 < len(raw) {
			nx := raw[i + 1]
			switch nx {
			case '"':  append(&buf, '"')
			case '\\': append(&buf, '\\')
			case 'n':  append(&buf, '\n')
			case 'r':  append(&buf, '\r')
			case 't':  append(&buf, '\t')
			case '{':  append(&buf, '{')
			case '}':  append(&buf, '}')
			case '$':  append(&buf, '$')
			case:
				append(&buf, '\\')
				append(&buf, nx)
			}
			i += 2
			continue
		}
		append(&buf, c)
		i += 1
	}
	return "", false
}

extract_string_list :: proc(ctx: ^m.Context, raw: string, out: ^[dynamic]string) {
	i := 0
	for i < len(raw) {
		if raw[i] == '"' {
			buf := make([dynamic]u8, 0, 32, ctx.arena)
			i += 1
			for i < len(raw) && raw[i] != '"' {
				if raw[i] == '\\' && i + 1 < len(raw) {
					append(&buf, raw[i + 1])
					i += 2
				} else {
					append(&buf, raw[i])
					i += 1
				}
			}
			if i < len(raw) && raw[i] == '"' {
				i += 1
			}
			append(out, string(buf[:]))
		} else {
			i += 1
		}
	}
}

parse_single_num :: proc(raw: string) -> (iv: i64, fv: f64, is_float: bool, ok: bool) {
	inner := strings.trim_space(raw)
	if len(inner) == 0 {
		return 0, 0, false, false
	}
	if strings.contains_any(inner, ".eE") {
		if f, fok := strconv.parse_f64(inner); fok {
			return i64(f), f, true, true
		}
		return 0, 0, false, false
	}
	if v, iok := strconv.parse_i64(inner); iok {
		return v, f64(v), false, true
	}
	return 0, 0, false, false
}

parse_num_arg :: proc(raw: string) -> (iv: i64, fv: f64, is_float: bool, ok: bool) {
	inner := extract_paren_inner(raw)
	if colon := strings.index_byte(inner, ':'); colon >= 0 {
		inner = strings.trim_space(inner[colon + 1:])
	}
	return parse_single_num(inner)
}

split_top_level_args :: proc(ctx: ^m.Context, inner: string) -> []string {
	out := make([dynamic]string, ctx.arena)
	depth := 0
	in_str := false
	start := 0
	for i := 0; i < len(inner); i += 1 {
		c := inner[i]
		if in_str {
			if c == '\\' && i + 1 < len(inner) {
				i += 1
				continue
			}
			if c == '"' {
				in_str = false
			}
			continue
		}
		if c == '"' {
			in_str = true
		} else if c == '(' || c == '[' || c == '{' || c == '<' {
			depth += 1
		} else if c == ')' || c == ']' || c == '}' || c == '>' {
			depth -= 1
		} else if c == ',' && depth == 0 {
			part := strings.trim_space(inner[start:i])
			if len(part) > 0 {
				append(&out, part)
			}
			start = i + 1
		}
	}
	tail := strings.trim_space(inner[start:])
	if len(tail) > 0 {
		append(&out, tail)
	}
	return out[:]
}

split_named_arg :: proc(arg: string) -> (key: string, val: string, is_named: bool) {
	in_str := false
	for i := 0; i < len(arg); i += 1 {
		c := arg[i]
		if c == '"' {
			in_str = !in_str
		} else if !in_str && c == ':' {
			k := strings.trim_space(arg[:i])
			v := strings.trim_space(arg[i + 1:])
			if len(k) > 0 {
				return k, v, true
			}
		}
	}
	return "", strings.trim_space(arg), false
}

strip_ident_or_quoted :: proc(ctx: ^m.Context, raw: string) -> string {
	s := strings.trim_space(raw)
	if len(s) >= 2 && s[0] == '"' {
		if unq, ok := extract_quoted_str(ctx, s); ok {
			return unq
		}
	}
	return s
}

apply_single_attr :: proc(ctx: ^m.Context, sa: ^Schema_Attrs, name: string, raw_args: string, span: m.Span) {
	short := attr_short_name(name)
	inner := extract_paren_inner(raw_args)
	switch short {
	case "minLen":
		if iv, _, _, ok := parse_num_arg(raw_args); ok {
			sa.has_min_len = true
			sa.min_len = iv
			sa.min_len_span = span
		}
	case "maxLen":
		if iv, _, _, ok := parse_num_arg(raw_args); ok {
			sa.has_max_len = true
			sa.max_len = iv
			sa.max_len_span = span
		}
	case "length":
		args := split_top_level_args(ctx, inner)
		pos_idx := 0
		for a in args {
			k, v, named := split_named_arg(a)
			if iv, _, _, ok := parse_single_num(v); ok {
				if (named && k == "min") || (!named && pos_idx == 0) {
					sa.has_min_len = true
					sa.min_len = iv
					sa.min_len_span = span
				} else if (named && k == "max") || (!named && pos_idx == 1) {
					sa.has_max_len = true
					sa.max_len = iv
					sa.max_len_span = span
				}
			}
			if !named {
				pos_idx += 1
			}
		}
	case "min":
		if iv, fv, is_f, ok := parse_num_arg(raw_args); ok {
			sa.has_min = true
			sa.min_is_float = is_f
			sa.min_int = iv
			sa.min_float = fv
			sa.min_span = span
		}
	case "max":
		if iv, fv, is_f, ok := parse_num_arg(raw_args); ok {
			sa.has_max = true
			sa.max_is_float = is_f
			sa.max_int = iv
			sa.max_float = fv
			sa.max_span = span
		}
	case "range":
		args := split_top_level_args(ctx, inner)
		pos_idx := 0
		for a in args {
			k, v, named := split_named_arg(a)
			if iv, fv, is_f, ok := parse_single_num(v); ok {
				if (named && k == "min") || (!named && pos_idx == 0) {
					sa.has_min = true
					sa.min_is_float = is_f
					sa.min_int = iv
					sa.min_float = fv
					sa.min_span = span
				} else if (named && k == "max") || (!named && pos_idx == 1) {
					sa.has_max = true
					sa.max_is_float = is_f
					sa.max_int = iv
					sa.max_float = fv
					sa.max_span = span
				}
			}
			if !named {
				pos_idx += 1
			}
		}
	case "nonEmpty":
		sa.non_empty = true
		sa.non_empty_span = span
	case "pattern":
		if pat, ok := extract_quoted_str(ctx, inner); ok {
			sa.has_pattern = true
			sa.pattern = pat
			sa.pattern_span = span
		}
	case "email":
		sa.is_email = true
		sa.email_span = span
	case "uuidV4":
		sa.is_uuid_v4 = true
		sa.uuid_span = span
	case "refine":
		args := split_top_level_args(ctx, inner)
		fn_name := ""
		msg := ""
		pos_idx := 0
		for a in args {
			k, v, named := split_named_arg(a)
			if (named && (k == "fn" || k == "predicate" || k == "check")) || (!named && pos_idx == 0) {
				fn_name = strip_ident_or_quoted(ctx, v)
			} else if (named && (k == "message" || k == "msg")) || (!named && pos_idx == 1) {
				msg = strip_ident_or_quoted(ctx, v)
			}
			if !named {
				pos_idx += 1
			}
		}
		if len(fn_name) > 0 {
			append(&sa.refinements, Refine_Spec{fn_name = fn_name, message = msg, span = span})
		}
	case "migrate":
		args := split_top_level_args(ctx, inner)
		from_ver := i64(0)
		has_from := false
		fn_name := ""
		pos_idx := 0
		for a in args {
			k, v, named := split_named_arg(a)
			if (named && k == "from") || (!named && pos_idx == 0) {
				if iv, _, _, ok := parse_single_num(v); ok {
					from_ver = iv
					has_from = true
				}
			} else if (named && (k == "fn" || k == "migrator" || k == "via")) || (!named && pos_idx == 1) {
				fn_name = strip_ident_or_quoted(ctx, v)
			}
			if !named {
				pos_idx += 1
			}
		}
		if has_from && len(fn_name) > 0 {
			append(&sa.migrations, Migrate_Spec{from_version = from_ver, fn_name = fn_name, span = span})
		}
	case "rename":
		if rn, ok := extract_quoted_str(ctx, inner); ok && len(rn) > 0 {
			sa.has_rename = true
			sa.rename = rn
		}
	case "alias":
		if al, ok := extract_quoted_str(ctx, inner); ok && len(al) > 0 {
			append(&sa.aliases, al)
		}
	case "only":
		sa.only_span = span
		extract_string_list(ctx, inner, &sa.only_variants)
	case "except":
		extract_string_list(ctx, inner, &sa.except_variants)
	case "generated":
		sa.is_generated = true
		if strings.contains(inner, "uuidV4") && strings.contains(inner, "true") {
			sa.gen_uuid_v4 = true
		}
		if strings.contains(inner, "now") && strings.contains(inner, "true") {
			sa.gen_now = true
		}
	case "httpStatus":
		if iv, _, _, ok := parse_num_arg(raw_args); ok {
			sa.has_http_status = true
			sa.http_status = iv
			sa.http_status_span = span
		}
	case "version":
		if iv, _, _, ok := parse_num_arg(raw_args); ok {
			sa.has_version = true
			sa.version = iv
		}
	case "secret":
		sa.is_secret = true
		sa.secret_span = span
	case "allowPublicSecret":
		sa.allow_public_secret = true
	case "preserve":
		sa.is_preserve = true
	}
}

parse_member_schema_attrs :: proc(ctx: ^m.Context, mattrs: []m.Member_Attr) -> Schema_Attrs {
	sa := init_schema_attrs(ctx)
	for ma in mattrs {
		apply_single_attr(ctx, &sa, ma.attr_name, ma.args_src, ma.span)
	}
	return sa
}

parse_decl_schema_attrs :: proc(ctx: ^m.Context, attr_refs: []m.Node_Ref) -> Schema_Attrs {
	sa := init_schema_attrs(ctx)
	for ar in attr_refs {
		if !m.ast_valid(ctx, ar) {
			continue
		}
		aname := m.ast_text(ctx, ar)
		asrc := m.ast_node_source(ctx, ar)
		apply_single_attr(ctx, &sa, aname, asrc, m.ast_span(ctx, ar))
	}
	return sa
}

parse_sema_schema_attrs :: proc(ctx: ^m.Context, infos: []m.Attr_Info, fallback_span: m.Span) -> Schema_Attrs {
	sa := init_schema_attrs(ctx)
	for ai in infos {
		apply_single_attr(ctx, &sa, ai.name, ai.raw_args, fallback_span)
	}
	return sa
}

// ============================================================================
// Type Expression Parser (from EXP type source string)
// ============================================================================

split_top_level_comma :: proc(s: string) -> int {
	depth := 0
	for i := 0; i < len(s); i += 1 {
		c := s[i]
		if c == '<' || c == '(' || c == '[' || c == '{' {
			depth += 1
		} else if c == '>' || c == ')' || c == ']' || c == '}' {
			depth -= 1
		} else if c == ',' && depth == 0 {
			return i
		}
	}
	return -1
}

parse_type_expr_str :: proc(ctx: ^m.Context, raw: string) -> ^Type_Expr {
	s := strings.trim_space(raw)
	te := new(Type_Expr, ctx.arena)
	te.raw_src = s
	if len(s) == 0 {
		te.kind = .Named
		te.name = ""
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
	if s == "Unit" {
		te.kind = .Unit
		te.name = "Unit"
		return te
	}
	if s == "JsonVal" || strings.has_suffix(s, ".JsonVal") {
		te.kind = .JsonVal
		te.name = s
		return te
	}
	lt := strings.index_byte(s, '<')
	gt := strings.last_index_byte(s, '>')
	if lt > 0 && gt == len(s) - 1 {
		base := strings.trim_space(s[:lt])
		inner_src := strings.trim_space(s[lt + 1 : gt])
		short_base := attr_short_name(base)
		if short_base == "Option" {
			te.kind = .Option
			te.name = "Option"
			te.inner = parse_type_expr_str(ctx, inner_src)
			return te
		}
		if short_base == "Patch" {
			te.kind = .Patch
			te.name = base
			te.inner = parse_type_expr_str(ctx, inner_src)
			return te
		}
		if short_base == "List" {
			te.kind = .List
			te.name = "List"
			te.inner = parse_type_expr_str(ctx, inner_src)
			return te
		}
		if short_base == "Secret" {
			te.kind = .Secret
			te.name = base
			te.inner = parse_type_expr_str(ctx, inner_src)
			return te
		}
		if short_base == "Map" {
			comma := split_top_level_comma(inner_src)
			if comma >= 0 {
				val_src := strings.trim_space(inner_src[comma + 1:])
				te.kind = .Map
				te.name = "Map"
				te.inner = parse_type_expr_str(ctx, val_src)
				return te
			}
		}
	}
	te.kind = .Named
	te.name = s
	return te
}

parse_field_type_expr :: proc(ctx: ^m.Context, type_ref: m.Node_Ref) -> ^Type_Expr {
	src := strings.trim_space(m.ast_node_source(ctx, type_ref))
	if len(src) == 0 {
		src = m.ast_type_name(ctx, type_ref)
	}
	return parse_type_expr_str(ctx, src)
}

type_is_secret :: proc(te: ^Type_Expr, sa: ^Schema_Attrs) -> bool {
	if sa.is_secret {
		return true
	}
	if te == nil {
		return false
	}
	if te.kind == .Secret {
		return true
	}
	if (te.kind == .Option || te.kind == .Patch) && te.inner != nil && te.inner.kind == .Secret {
		return true
	}
	return false
}

type_is_json_map :: proc(te: ^Type_Expr) -> bool {
	return te != nil && te.kind == .Map && te.inner != nil && te.inner.kind == .JsonVal
}

type_is_instant :: proc(te: ^Type_Expr) -> bool {
	return te != nil && te.kind == .Named && (te.name == "Instant" || strings.has_suffix(te.name, ".Instant"))
}

unwrap_option_and_secret :: proc(te: ^Type_Expr) -> ^Type_Expr {
	cur := te
	for step := 0; step < 4 && cur != nil; step += 1 {
		if (cur.kind == .Option || cur.kind == .Patch || cur.kind == .Secret) && cur.inner != nil {
			cur = cur.inner
		} else {
			break
		}
	}
	return cur
}

variant_matches_name :: proc(list_item: string, variant: string) -> bool {
	if list_item == variant {
		return true
	}
	if (list_item == "public" && variant == "json") || (list_item == "json" && variant == "public") {
		return true
	}
	return false
}

variant_in_list :: proc(list: []string, variant: string) -> bool {
	for item in list {
		if variant_matches_name(item, variant) {
			return true
		}
	}
	return false
}

has_secret_in_public_violation :: proc(sa: ^Schema_Attrs, is_sec: bool) -> bool {
	if !is_sec || sa.allow_public_secret {
		return false
	}
	return variant_in_list(sa.only_variants[:], "public")
}

// Helper for distinct type declaration AST view
Distinct_Decl_View :: struct {
	ref:         m.Node_Ref,
	name:        string,
	is_exported: bool,
	attrs:       []m.Node_Ref,
	base_ref:    m.Node_Ref,
	span:        m.Span,
}

ast_distinct_decl :: proc(ctx: ^m.Context, ref: m.Node_Ref) -> (Distinct_Decl_View, bool) {
	if !m.ast_valid(ctx, ref) || ctx.nodes[ref].kind != .Type_Decl {
		return {}, false
	}
	n := ctx.nodes[ref]
	ch := m.ast_children(ctx, ref)
	if len(ch) < 1 || m.ast_kind(ctx, ch[0]) != .Type_Distinct {
		return {}, false
	}
	dch := m.ast_children(ctx, ch[0])
	base_ref := dch[0] if len(dch) >= 1 else m.INVALID_NODE_REF
	attr_cnt := n.aux_u32 & 0xFF
	view := Distinct_Decl_View{
		ref         = ref,
		name        = n.text,
		is_exported = (n.flags & m.NODE_FLAG_EXPORTED) != 0,
		base_ref    = base_ref,
		span        = n.span,
	}
	if 1 + attr_cnt <= u32(len(ch)) {
		view.attrs = ch[1 : 1 + attr_cnt]
	}
	return view, true
}

cb_f64 :: proc(cb: ^m.Code_Builder, v: f64) {
	tmp: [64]u8
	s := strconv.write_float(tmp[:], v, 'f', 6, 64)
	if len(s) > 0 && s[0] == '+' {
		s = s[1:]
	}
	// Trim trailing zeros after decimal point while keeping at least one digit after '.'
	if strings.index_byte(s, '.') >= 0 {
		end := len(s)
		for end > 2 && s[end - 1] == '0' && s[end - 2] != '.' {
			end -= 1
		}
		s = s[:end]
	}
	m.cb_str(cb, s)
}

cb_exp_f64_or_i64 :: proc(cb: ^m.Code_Builder, is_float: bool, iv: i64, fv: f64) {
	if is_float {
		cb_f64(cb, fv)
	} else {
		m.cb_i64(cb, iv)
	}
}
