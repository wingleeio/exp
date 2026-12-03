package schema_macros

import "core:strings"
import "core:unicode/utf8"
import m "exp_sdk:exp_macro"

// ============================================================================
// Phase 2B: Live LSP & CLI validate_module Macro (schema_validate_module)
// Single-pass, cached sema_type_info lookups, zero wasted fuel on generated code!
// ============================================================================

@(private = "file")
Type_Info_Cache_Entry :: struct {
	name:  string,
	found: bool,
	info:  m.Type_Info_View,
}

@(private = "file")
Validate_State :: struct {
	ctx:              ^m.Context,
	user_end:         u32,
	ti_cache:         [dynamic]Type_Info_Cache_Entry,
	visited_rec_lits: [dynamic]m.Node_Ref,
}

@(private = "file")
cached_sema_type_info :: proc(vs: ^Validate_State, name: string) -> (m.Type_Info_View, bool) {
	for entry in vs.ti_cache {
		if entry.name == name {
			return entry.info, entry.found
		}
	}
	info, ok := m.sema_type_info(vs.ctx, name)
	append(&vs.ti_cache, Type_Info_Cache_Entry{name = name, found = ok, info = info})
	return info, ok
}

@(private = "file")
callee_is_type_name :: proc(name: string) -> bool {
	if len(name) == 0 {
		return false
	}
	seg := name
	if dot := strings.last_index_byte(name, '.'); dot >= 0 && dot + 1 < len(name) {
		seg = name[dot + 1:]
	}
	return len(seg) > 0 && seg[0] >= 'A' && seg[0] <= 'Z'
}

@(private = "file")
truncate_utf8_runes :: proc(s: string, max_runes: i64) -> string {
	if max_runes <= 0 {
		return ""
	}
	count := i64(0)
	byte_pos := 0
	for byte_pos < len(s) {
		if count >= max_runes {
			return s[:byte_pos]
		}
		_, width := utf8.decode_rune_in_string(s[byte_pos:])
		if width <= 0 {
			width = 1
		}
		byte_pos += width
		count += 1
	}
	return s
}

@(private = "file")
quote_exp_string :: proc(ctx: ^m.Context, s: string) -> string {
	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, len(s) + 8)
	m.cb_quoted(&cb, s)
	return m.cb_string(&cb)
}

@(private = "file")
format_int_bound :: proc(ctx: ^m.Context, v: i64) -> string {
	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, 32)
	m.cb_i64(&cb, v)
	return m.cb_string(&cb)
}

@(private = "file")
format_float_bound :: proc(ctx: ^m.Context, v: f64) -> string {
	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, 32)
	cb_f64(&cb, v)
	return m.cb_string(&cb)
}

@(private = "file")
resolve_underlying_kind :: proc(vs: ^Validate_State, te: ^Type_Expr) -> Type_Expr_Kind {
	eff := unwrap_option_and_secret(te)
	if eff == nil {
		return .Named
	}
	if eff.kind == .Named && len(eff.name) > 0 {
		if ti, ok := cached_sema_type_info(vs, eff.name); ok && ti.kind == "distinct" && len(ti.base_type) > 0 {
			bt := parse_type_expr_str(vs.ctx, ti.base_type)
			return bt.kind
		}
	}
	return eff.kind
}

@(private = "file")
validate_decl_constraints :: proc(
	vs: ^Validate_State,
	sa: ^Schema_Attrs,
	te: ^Type_Expr,
	fallback_span: m.Span,
	is_secret: bool,
) {
	ctx := vs.ctx
	// 1. Contradictory bounds
	if sa.has_min_len && sa.has_max_len && sa.min_len > sa.max_len {
		sp := sa.min_len_span if (sa.min_len_span.start != 0 || sa.min_len_span.end != 0) else fallback_span
		m.emit_error(
			ctx,
			"schema/contradictory-bounds",
			sp,
			strings.concatenate(
				{"contradictory length bounds: minLen(", format_int_bound(ctx, sa.min_len), ") > maxLen(", format_int_bound(ctx, sa.max_len), ")"},
				ctx.arena,
			),
		)
	}
	if sa.has_min && sa.has_max && sa.min_float > sa.max_float {
		sp := sa.min_span if (sa.min_span.start != 0 || sa.min_span.end != 0) else fallback_span
		min_s := format_float_bound(ctx, sa.min_float) if sa.min_is_float else format_int_bound(ctx, sa.min_int)
		max_s := format_float_bound(ctx, sa.max_float) if sa.max_is_float else format_int_bound(ctx, sa.max_int)
		m.emit_error(
			ctx,
			"schema/contradictory-bounds",
			sp,
			strings.concatenate(
				{"contradictory numeric bounds: min(", min_s, ") > max(", max_s, ")"},
				ctx.arena,
			),
		)
	}

	// 2. Malformed regex in #schema.pattern("...")
	if sa.has_pattern {
		if pok, perr := validate_regex_syntax(sa.pattern); !pok {
			sp := sa.pattern_span if (sa.pattern_span.start != 0 || sa.pattern_span.end != 0) else fallback_span
			m.emit_error(
				ctx,
				"schema/invalid-pattern",
				sp,
				strings.concatenate({"invalid regex pattern: ", perr}, ctx.arena),
			)
		}
	}

	// 3. Constraint-vs-type mismatch
	has_len_c := sa.has_min_len || sa.has_max_len || sa.non_empty
	has_str_only_c := sa.has_pattern || sa.is_email || sa.is_uuid_v4
	has_num_c := sa.has_min || sa.has_max
	if has_len_c || has_str_only_c || has_num_c {
		uk := resolve_underlying_kind(vs, te)
		if uk == .Int || uk == .Float || uk == .Bool {
			if sa.has_min_len {
				sp := sa.min_len_span if (sa.min_len_span.start != 0 || sa.min_len_span.end != 0) else fallback_span
				m.emit_error(ctx, "schema/invalid-constraint-type", sp, "#schema.minLen / #schema.length can only be applied to String, List, or Map types")
			}
			if sa.has_max_len {
				sp := sa.max_len_span if (sa.max_len_span.start != 0 || sa.max_len_span.end != 0) else fallback_span
				m.emit_error(ctx, "schema/invalid-constraint-type", sp, "#schema.maxLen / #schema.length can only be applied to String, List, or Map types")
			}
			if sa.non_empty {
				sp := sa.non_empty_span if (sa.non_empty_span.start != 0 || sa.non_empty_span.end != 0) else fallback_span
				m.emit_error(ctx, "schema/invalid-constraint-type", sp, "#schema.nonEmpty can only be applied to String, List, or Map types")
			}
		}
		if uk == .Int || uk == .Float || uk == .Bool || uk == .List || uk == .Map {
			if sa.has_pattern {
				sp := sa.pattern_span if (sa.pattern_span.start != 0 || sa.pattern_span.end != 0) else fallback_span
				m.emit_error(ctx, "schema/invalid-constraint-type", sp, "#schema.pattern can only be applied to String types")
			}
			if sa.is_email {
				sp := sa.email_span if (sa.email_span.start != 0 || sa.email_span.end != 0) else fallback_span
				m.emit_error(ctx, "schema/invalid-constraint-type", sp, "#schema.email can only be applied to String types")
			}
			if sa.is_uuid_v4 {
				sp := sa.uuid_span if (sa.uuid_span.start != 0 || sa.uuid_span.end != 0) else fallback_span
				m.emit_error(ctx, "schema/invalid-constraint-type", sp, "#schema.uuidV4 can only be applied to String types")
			}
		}
		if uk == .String || uk == .Bool || uk == .List || uk == .Map {
			if sa.has_min {
				sp := sa.min_span if (sa.min_span.start != 0 || sa.min_span.end != 0) else fallback_span
				m.emit_error(ctx, "schema/invalid-constraint-type", sp, "#schema.min / #schema.range can only be applied to Int or Float types")
			}
			if sa.has_max {
				sp := sa.max_span if (sa.max_span.start != 0 || sa.max_span.end != 0) else fallback_span
				m.emit_error(ctx, "schema/invalid-constraint-type", sp, "#schema.max / #schema.range can only be applied to Int or Float types")
			}
		}
	}

	// 4. Secret in public view without explicit #schema.allowPublicSecret opt-in
	if has_secret_in_public_violation(sa, is_secret) {
		sp := sa.only_span if (sa.only_span.start != 0 || sa.only_span.end != 0) else fallback_span
		m.emit_error(
			ctx,
			"schema/secret-in-public",
			sp,
			"secret field cannot be included in public/json view without #schema.allowPublicSecret",
		)
	}
}

@(private = "file")
unwrap_literal_wrappers :: proc(ctx: ^m.Context, ref: m.Node_Ref) -> m.Node_Ref {
	cur := ref
	for step := 0; step < 4; step += 1 {
		if !m.ast_valid(ctx, cur) || ctx.nodes[cur].kind != .Call {
			break
		}
		cv, ok := m.ast_call(ctx, cur)
		if !ok || cv.is_record_call || len(cv.args) != 1 {
			break
		}
		cn := cv.callee_name
		if cn == "Some" || strings.has_suffix(cn, ".Some") ||
			cn == "Patch.Set" || strings.has_suffix(cn, ".Patch.Set") ||
			cn == "Secret.wrap" || strings.has_suffix(cn, ".Secret.wrap") ||
			cn == "Secret.fromDb" || strings.has_suffix(cn, ".Secret.fromDb") ||
			cn == "Secret.fromPrivate" || strings.has_suffix(cn, ".Secret.fromPrivate") ||
			cn == "Secret.fromWire" || strings.has_suffix(cn, ".Secret.fromWire") {
			cur = cv.args[0].value
			continue
		}
		break
	}
	return cur
}

@(private = "file")
validate_literal_against_attrs :: proc(
	vs: ^Validate_State,
	raw_val_ref: m.Node_Ref,
	sa: ^Schema_Attrs,
	label: string,
) {
	ctx := vs.ctx
	val_ref := unwrap_literal_wrappers(ctx, raw_val_ref)
	if !m.ast_valid(ctx, val_ref) {
		return
	}
	sp := m.ast_span(ctx, val_ref)
	if sp.start >= vs.user_end {
		return
	}

	// String literal checks
	if s, sok := m.ast_lit_string(ctx, val_ref); sok {
		rcount := i64(utf8.rune_count_in_string(s))
		if sa.has_max_len && rcount > sa.max_len {
			trunc := truncate_utf8_runes(s, sa.max_len)
			rep := quote_exp_string(ctx, trunc)
			m.emit_error(
				ctx,
				"schema/max-len",
				sp,
				strings.concatenate(
					{label, " length ", format_int_bound(ctx, rcount), " exceeds #schema.maxLen(", format_int_bound(ctx, sa.max_len), ")"},
					ctx.arena,
				),
				m.Fix_Edit{span = sp, replacement = rep},
			)
		}
		if sa.has_min_len && rcount < sa.min_len {
			m.emit_error(
				ctx,
				"schema/min-len",
				sp,
				strings.concatenate(
					{label, " length ", format_int_bound(ctx, rcount), " is shorter than #schema.minLen(", format_int_bound(ctx, sa.min_len), ")"},
					ctx.arena,
				),
			)
		}
		if sa.non_empty && len(strings.trim_space(s)) == 0 {
			m.emit_error(
				ctx,
				"schema/min-len",
				sp,
				strings.concatenate({label, " violates #schema.nonEmpty"}, ctx.arena),
			)
		}
		if sa.has_pattern {
			if pok, _ := validate_regex_syntax(sa.pattern); pok && !regex_match(sa.pattern, s) {
				m.emit_error(
					ctx,
					"schema/pattern",
					sp,
					strings.concatenate({label, " does not match #schema.pattern(\"", sa.pattern, "\")"}, ctx.arena),
				)
			}
		}
		if sa.is_email && !is_valid_email(s) {
			m.emit_error(
				ctx,
				"schema/email",
				sp,
				strings.concatenate({label, " is not a valid email address (#schema.email)"}, ctx.arena),
			)
		}
		if sa.is_uuid_v4 && !is_valid_uuid_v4(s) {
			m.emit_error(
				ctx,
				"schema/uuid-v4",
				sp,
				strings.concatenate({label, " is not a valid UUID v4 (#schema.uuidV4)"}, ctx.arena),
			)
		}
		return
	}

	// Int literal checks
	if iv, iok := m.ast_lit_int(ctx, val_ref); iok {
		if sa.has_min {
			too_low := f64(iv) < sa.min_float if sa.min_is_float else iv < sa.min_int
			if too_low {
				bound_str := format_float_bound(ctx, sa.min_float) if sa.min_is_float else format_int_bound(ctx, sa.min_int)
				m.emit_error(
					ctx,
					"schema/min",
					sp,
					strings.concatenate({label, " value ", format_int_bound(ctx, iv), " is less than #schema.min(", bound_str, ")"}, ctx.arena),
					m.Fix_Edit{span = sp, replacement = bound_str},
				)
			}
		}
		if sa.has_max {
			too_high := f64(iv) > sa.max_float if sa.max_is_float else iv > sa.max_int
			if too_high {
				bound_str := format_float_bound(ctx, sa.max_float) if sa.max_is_float else format_int_bound(ctx, sa.max_int)
				m.emit_error(
					ctx,
					"schema/max",
					sp,
					strings.concatenate({label, " value ", format_int_bound(ctx, iv), " exceeds #schema.max(", bound_str, ")"}, ctx.arena),
					m.Fix_Edit{span = sp, replacement = bound_str},
				)
			}
		}
		return
	}

	// Float literal checks
	if fv, fok := m.ast_lit_float(ctx, val_ref); fok {
		if sa.has_min && fv < sa.min_float {
			bound_str := format_float_bound(ctx, sa.min_float)
			m.emit_error(
				ctx,
				"schema/min",
				sp,
				strings.concatenate({label, " value ", format_float_bound(ctx, fv), " is less than #schema.min(", bound_str, ")"}, ctx.arena),
				m.Fix_Edit{span = sp, replacement = bound_str},
			)
		}
		if sa.has_max && fv > sa.max_float {
			bound_str := format_float_bound(ctx, sa.max_float)
			m.emit_error(
				ctx,
				"schema/max",
				sp,
				strings.concatenate({label, " value ", format_float_bound(ctx, fv), " exceeds #schema.max(", bound_str, ")"}, ctx.arena),
				m.Fix_Edit{span = sp, replacement = bound_str},
			)
		}
		return
	}

	// List / Map literal collection length checks
	vk := m.ast_kind(ctx, val_ref)
	if vk == .List_Lit || vk == .Map_Lit {
		cnt := i64(len(m.ast_children(ctx, val_ref)))
		if sa.non_empty && cnt == 0 {
			m.emit_error(
				ctx,
				"schema/min-len",
				sp,
				strings.concatenate({label, " violates #schema.nonEmpty"}, ctx.arena),
			)
		}
		if sa.has_min_len && cnt < sa.min_len {
			m.emit_error(
				ctx,
				"schema/min-len",
				sp,
				strings.concatenate(
					{label, " has ", format_int_bound(ctx, cnt), " entries, fewer than #schema.minLen(", format_int_bound(ctx, sa.min_len), ")"},
					ctx.arena,
				),
			)
		}
		if sa.has_max_len && cnt > sa.max_len {
			m.emit_error(
				ctx,
				"schema/max-len",
				sp,
				strings.concatenate(
					{label, " has ", format_int_bound(ctx, cnt), " entries, exceeding #schema.maxLen(", format_int_bound(ctx, sa.max_len), ")"},
					ctx.arena,
				),
			)
		}
	}
}

@(private = "file")
validate_struct_args :: proc(
	vs: ^Validate_State,
	ti: ^m.Type_Info_View,
	args: []m.Call_Arg_View,
) {
	ctx := vs.ctx
	for arg, idx in args {
		matched_idx := -1
		if arg.is_named {
			for fld, fi in ti.fields {
				if fld.name == arg.name {
					matched_idx = fi
					break
				}
			}
		} else if idx < len(ti.fields) {
			matched_idx = idx
		}
		if matched_idx < 0 {
			continue
		}
		fld := ti.fields[matched_idx]
		if len(fld.attrs) == 0 {
			continue
		}
		fa := parse_sema_schema_attrs(ctx, fld.attrs, arg.span)
		lbl := strings.concatenate({ti.type_name, ".", fld.name}, ctx.arena)
		validate_literal_against_attrs(vs, arg.value, &fa, lbl)
	}
}

@(private = "file")
validate_single_type_decl :: proc(vs: ^Validate_State, td_ref: m.Node_Ref) {
	ctx := vs.ctx
	if sv, ok := m.ast_struct_decl(ctx, td_ref); ok {
		for f in sv.fields {
			if len(f.member_attrs) == 0 {
				continue
			}
			fa := parse_member_schema_attrs(ctx, f.member_attrs)
			te := parse_field_type_expr(ctx, f.type_ref)
			is_sec := type_is_secret(te, &fa)
			validate_decl_constraints(vs, &fa, te, f.span, is_sec)
		}
		return
	}
	if ev, ok := m.ast_enum_decl(ctx, td_ref); ok {
		for c in ev.ctors {
			if len(c.member_attrs) > 0 {
				ca := parse_member_schema_attrs(ctx, c.member_attrs)
				if ca.has_http_status && (ca.http_status < 100 || ca.http_status > 599) {
					hsp := ca.http_status_span if (ca.http_status_span.start != 0 || ca.http_status_span.end != 0) else c.span
					m.emit_error(
						ctx,
						"schema/invalid-http-status",
						hsp,
						strings.concatenate(
							{"#schema.httpStatus(", format_int_bound(ctx, ca.http_status), ") must be between 100 and 599"},
							ctx.arena,
						),
					)
				}
				if len(c.payloads) == 1 && has_any_refinement_attr(&ca) {
					pref := c.payloads[0]
					ty_ref := pref
					if m.ast_kind(ctx, pref) == .Field_Decl {
						fch := m.ast_children(ctx, pref)
						if len(fch) >= 1 { ty_ref = fch[0] }
					}
					te := parse_field_type_expr(ctx, ty_ref)
					validate_decl_constraints(vs, &ca, te, c.span, type_is_secret(te, &ca))
				}
			}
			for pref in c.payloads {
				if m.ast_kind(ctx, pref) != .Field_Decl {
					continue
				}
				pma := m.ast_member_attrs(ctx, pref)
				if len(pma) == 0 {
					continue
				}
				pa := parse_member_schema_attrs(ctx, pma)
				fch := m.ast_children(ctx, pref)
				ty_ref := fch[0] if len(fch) >= 1 else m.INVALID_NODE_REF
				te := parse_field_type_expr(ctx, ty_ref)
				is_sec := type_is_secret(te, &pa)
				validate_decl_constraints(vs, &pa, te, m.ast_span(ctx, pref), is_sec)
			}
		}
		return
	}
	if dv, ok := ast_distinct_decl(ctx, td_ref); ok {
		if len(dv.attrs) == 0 {
			return
		}
		da := parse_decl_schema_attrs(ctx, dv.attrs)
		bte := parse_field_type_expr(ctx, dv.base_ref)
		validate_decl_constraints(vs, &da, bte, dv.span, false)
	}
}

@(private = "file")
Pending_Distinct_Call :: struct {
	call_span:   m.Span,
	callee_name: string,
	arg_ref:     m.Node_Ref,
	ti:          m.Type_Info_View,
}

@(private = "file")
is_static_literal_expr :: proc(ctx: ^m.Context, raw_ref: m.Node_Ref) -> bool {
	val_ref := unwrap_literal_wrappers(ctx, raw_ref)
	if !m.ast_valid(ctx, val_ref) {
		return false
	}
	vk := m.ast_kind(ctx, val_ref)
	if vk == .Lit_String || vk == .Lit_Int || vk == .Lit_Float || vk == .Lit_Bool || vk == .List_Lit || vk == .Map_Lit {
		return true
	}
	if _, ok := m.sema_is_const_expr(ctx, val_ref); ok {
		return true
	}
	return false
}

handle_schema_validate_module :: proc(ctx: ^m.Context) {
	user_end := u32(len(ctx.target_source))
	if marker_idx := strings.index(ctx.target_source, GENERATED_MARKER); marker_idx >= 0 {
		user_end = u32(marker_idx)
	}
	is_schema_pkg := strings.contains(ctx.target_module_path, "exp_schema") ||
		(len(ctx.macro_module_path) > 0 && ctx.target_module_path == ctx.macro_module_path)
	vs := Validate_State{
		ctx              = ctx,
		user_end         = user_end,
		ti_cache         = make([dynamic]Type_Info_Cache_Entry, 0, 32, ctx.arena),
		visited_rec_lits = make([dynamic]m.Node_Ref, 0, 32, ctx.arena),
	}

	// Single linear pass collecting user-range Type_Decl, Call, Record_Lit, and Field_Access nodes
	rec_lits := make([dynamic]m.Node_Ref, 0, 32, ctx.arena)
	local_distinct_names := make([dynamic]string, 0, 16, ctx.arena)
	pending_distinct_calls := make([dynamic]Pending_Distinct_Call, 0, 16, ctx.arena)
	for n, idx in ctx.nodes {
		if n.span.start >= user_end {
			continue
		}
		ref := m.Node_Ref(idx)
		if n.kind == .Type_Decl {
			if dv, dok := ast_distinct_decl(ctx, ref); dok {
				append(&local_distinct_names, dv.name)
			}
			validate_single_type_decl(&vs, ref)
		} else if !is_schema_pkg && (n.kind == .Field_Access || n.kind == .Field_Accessor || n.kind == .Pat_Record_Field) && n.text == "secretPayload" {
			m.emit_error(
				ctx,
				"schema/direct-secret-access",
				n.span,
				"direct access to .secretPayload is forbidden; use .exposePrivate(), .exposeForDb(), or .exposeForWire() instead",
			)
		} else if n.kind == .Call {
			cv, cok := m.ast_call(ctx, ref)
			if !cok {
				continue
			}
			if cv.is_record_call && m.ast_valid(ctx, cv.record_ref) {
				append(&vs.visited_rec_lits, cv.record_ref)
			}
			if !callee_is_type_name(cv.callee_name) {
				continue
			}
			ti, tok := cached_sema_type_info(&vs, cv.callee_name)
			if !tok {
				continue
			}
			if ti.kind == "struct" {
				validate_struct_args(&vs, &ti, cv.args)
			} else if ti.kind == "distinct" && len(cv.args) == 1 && !cv.is_record_call {
				if len(ti.attrs) > 0 {
					da := parse_sema_schema_attrs(ctx, ti.attrs, cv.args[0].span)
					validate_literal_against_attrs(&vs, cv.args[0].value, &da, ti.type_name)
				}
				if !is_schema_pkg {
					append(&pending_distinct_calls, Pending_Distinct_Call{
						call_span   = n.span,
						callee_name = cv.callee_name,
						arg_ref     = cv.args[0].value,
						ti          = ti,
					})
				}
			}
		} else if n.kind == .Record_Lit {
			append(&rec_lits, ref)
		}
	}

	// Check non-literal calls to refined distinct constructors outside their defining module
	for pc in pending_distinct_calls {
		is_local := false
		if !strings.contains(pc.callee_name, ".") {
			for ln in local_distinct_names {
				if ln == pc.callee_name {
					is_local = true
					break
				}
			}
		}
		if is_local {
			continue
		}
		is_refined := pc.ti.type_name == "Instant" || strings.has_suffix(pc.ti.type_name, ".Instant")
		if !is_refined && len(pc.ti.attrs) > 0 {
			da := parse_sema_schema_attrs(ctx, pc.ti.attrs, pc.call_span)
			is_refined = has_any_refinement_attr(&da)
		}
		if !is_refined {
			continue
		}
		if is_static_literal_expr(ctx, pc.arg_ref) {
			continue
		}
		arg_src := strings.trim_space(m.ast_node_source(ctx, pc.arg_ref))
		rep := strings.concatenate({pc.callee_name, ".parse(", arg_src, ")"}, ctx.arena)
		m.emit_warning(
			ctx,
			"schema/unchecked-refined-ctor",
			pc.call_span,
			strings.concatenate(
				{"calling refined distinct constructor '", pc.callee_name, "(...)' on a non-literal expression bypasses validation; use '", pc.callee_name, ".parse(...)' or '", pc.callee_name, ".validate(...)' instead"},
				ctx.arena,
			),
			m.Fix_Edit{span = pc.call_span, replacement = rep},
		)
	}

	// Check standalone Record_Lit expressions unified with schema-annotated structs/records
	for rec_ref in rec_lits {
		already := false
		for vr in vs.visited_rec_lits {
			if vr == rec_ref {
				already = true
				break
			}
		}
		if already {
			continue
		}
		tv, tvok := m.sema_node_type(ctx, rec_ref)
		if !tvok || !callee_is_type_name(tv.name) {
			continue
		}
		ti, tok := cached_sema_type_info(&vs, tv.name)
		if !tok || ti.kind != "struct" {
			continue
		}
		rv, rok := m.ast_record_lit(ctx, rec_ref)
		if !rok {
			continue
		}
		for rf in rv.fields {
			for fld in ti.fields {
				if fld.name != rf.name || len(fld.attrs) == 0 {
					continue
				}
				fa := parse_sema_schema_attrs(ctx, fld.attrs, rf.span)
				lbl := strings.concatenate({ti.type_name, ".", fld.name}, ctx.arena)
				validate_literal_against_attrs(&vs, rf.value, &fa, lbl)
				break
			}
		}
	}
}
