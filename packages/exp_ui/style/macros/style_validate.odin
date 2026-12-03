package style_macros

import "core:math"
import "core:strconv"
import "core:strings"
import m "exp_sdk:exp_macro"

// ============================================================================
// validate_module Macro (style_validate_module):
//   1. Validates static style.color("...") / length literals across the module
//   2. Validates #style.tokens struct constructions (color/length + WCAG AA contrast)
//   3. Enforces opt-in #style.strict / #style.policy on functions, structs, bindings,
//      or module-wide strict opt-in (while allowing explicit style.raw(...) escapes!)
// ============================================================================

Hex_Field_Val :: struct {
	name: string,
	hex:  string,
	span: m.Span,
}

// ============================================================================
// Color, Length & WCAG 2.1 Contrast Verification
// ============================================================================

@(private = "file")
hex_digit_val :: proc(b: u8) -> int {
	if b >= '0' && b <= '9' { return int(b - '0') }
	if b >= 'A' && b <= 'F' { return int(b - 'A' + 10) }
	if b >= 'a' && b <= 'f' { return int(b - 'a' + 10) }
	return -1
}

parse_hex_rgb :: proc(raw: string) -> (r, g, b: int, ok: bool) {
	s := strings.trim_space(raw)
	if len(s) < 4 || s[0] != '#' {
		return 0, 0, 0, false
	}
	body := s[1:]
	if len(body) == 3 || len(body) == 4 {
		d0 := hex_digit_val(body[0])
		d1 := hex_digit_val(body[1])
		d2 := hex_digit_val(body[2])
		if d0 < 0 || d1 < 0 || d2 < 0 {
			return 0, 0, 0, false
		}
		if len(body) == 4 && hex_digit_val(body[3]) < 0 {
			return 0, 0, 0, false
		}
		return d0 * 17, d1 * 17, d2 * 17, true
	}
	if len(body) == 6 || len(body) == 8 {
		r0 := hex_digit_val(body[0])
		r1 := hex_digit_val(body[1])
		g0 := hex_digit_val(body[2])
		g1 := hex_digit_val(body[3])
		b0 := hex_digit_val(body[4])
		b1 := hex_digit_val(body[5])
		if r0 < 0 || r1 < 0 || g0 < 0 || g1 < 0 || b0 < 0 || b1 < 0 {
			return 0, 0, 0, false
		}
		if len(body) == 8 {
			if hex_digit_val(body[6]) < 0 || hex_digit_val(body[7]) < 0 {
				return 0, 0, 0, false
			}
		}
		return r0 * 16 + r1, g0 * 16 + g1, b0 * 16 + b1, true
	}
	return 0, 0, 0, false
}

is_valid_css_color :: proc(raw: string) -> bool {
	s := strings.trim_space(raw)
	if len(s) == 0 {
		return false
	}
	if s[0] == '#' {
		_, _, _, ok := parse_hex_rgb(s)
		return ok
	}
	if strings.has_suffix(s, ")") {
		if strings.has_prefix(s, "rgb(") || strings.has_prefix(s, "rgba(") ||
			strings.has_prefix(s, "hsl(") || strings.has_prefix(s, "hsla(") ||
			strings.has_prefix(s, "oklch(") || strings.has_prefix(s, "oklab(") ||
			strings.has_prefix(s, "lab(") || strings.has_prefix(s, "lch(") ||
			strings.has_prefix(s, "color(") || strings.has_prefix(s, "color-mix(") ||
			strings.has_prefix(s, "var(--") {
			return true
		}
	}
	switch s {
	case "transparent", "currentColor", "currentcolor", "inherit", "initial",
		"white", "black", "red", "green", "blue", "yellow", "orange", "purple",
		"pink", "gray", "grey", "cyan", "magenta", "silver", "maroon", "navy",
		"teal", "olive", "lime", "aqua", "fuchsia":
		return true
	}
	return false
}

is_valid_css_length :: proc(raw: string) -> bool {
	s := strings.trim_space(raw)
	if len(s) == 0 {
		return false
	}
	if s == "0" || s == "auto" || s == "none" || strings.has_prefix(s, "var(--") ||
		strings.has_prefix(s, "calc(") || strings.has_prefix(s, "clamp(") ||
		strings.has_prefix(s, "min(") || strings.has_prefix(s, "max(") {
		return true
	}
	_, ok := parse_px_value(s)
	return ok
}

@(private = "file")
pow24 :: proc(x: f64) -> f64 {
	if x <= 0.0 { return 0.0 }
	if x >= 1.0 { return 1.0 }
	x2 := x * x
	y := 1.0
	for i := 0; i < 18; i += 1 {
		y2 := y * y
		y4 := y2 * y2
		y = (4.0 * y + x2 / y4) / 5.0
	}
	return x2 * y
}

@(private = "file")
srgb_linear :: proc(c255: int) -> f64 {
	c := f64(c255) / 255.0
	if c <= 0.03928 {
		return c / 12.92
	}
	return pow24((c + 0.055) / 1.055)
}

wcag_contrast_ratio :: proc(fg_hex, bg_hex: string) -> (f64, bool) {
	fr, fg, fb, ok1 := parse_hex_rgb(fg_hex)
	br, bg, bb, ok2 := parse_hex_rgb(bg_hex)
	if !ok1 || !ok2 {
		return 0, false
	}
	lf := 0.2126 * srgb_linear(fr) + 0.7152 * srgb_linear(fg) + 0.0722 * srgb_linear(fb)
	lb := 0.2126 * srgb_linear(br) + 0.7152 * srgb_linear(bg) + 0.0722 * srgb_linear(bb)
	hi := lf if lf >= lb else lb
	lo := lb if lf >= lb else lf
	return (hi + 0.05) / (lo + 0.05), true
}

check_hex_contrast_pairs :: proc(ctx: ^m.Context, fields: []Hex_Field_Val, strict: bool) {
	for fg in fields {
		base_name := ""
		if fg.name == "foreground" {
			base_name = "background"
		} else if strings.has_suffix(fg.name, "Foreground") && len(fg.name) > len("Foreground") {
			base_name = fg.name[:len(fg.name) - len("Foreground")]
		} else {
			continue
		}
		for bg in fields {
			if bg.name != base_name {
				continue
			}
			ratio, ok := wcag_contrast_ratio(fg.hex, bg.hex)
			if !ok || ratio >= 4.5 {
				continue
			}
			ratio_str := fmt_f64_2dec(ratio, ctx.arena)
			msg := strings.concatenate(
				{
					"WCAG AA contrast violation: '", fg.name, "' (", fg.hex,
					") on '", bg.name, "' (", bg.hex, ") has contrast ratio ",
					ratio_str, ":1 (minimum 4.50:1 required)",
				},
				ctx.arena,
			)
			if strict {
				m.emit_error(ctx, "style/low-contrast", fg.span, msg)
			} else {
				m.emit_warning(ctx, "style/low-contrast", fg.span, msg)
			}
		}
	}
}

extract_static_string_expr :: proc(ctx: ^m.Context, ref: m.Node_Ref) -> (string, m.Span, bool) {
	u := unwrap_paren(ctx, ref)
	if !m.ast_valid(ctx, u) {
		return "", {}, false
	}
	if s, ok := m.ast_lit_string(ctx, u); ok {
		return s, m.ast_span(ctx, u), true
	}
	return "", {}, false
}

extract_static_color_value :: proc(ctx: ^m.Context, ref: m.Node_Ref) -> (string, m.Span, bool) {
	u := unwrap_paren(ctx, ref)
	if !m.ast_valid(ctx, u) {
		return "", {}, false
	}
	if s, ok := m.ast_lit_string(ctx, u); ok {
		return s, m.ast_span(ctx, u), true
	}
	if m.ast_kind(ctx, u) == .Call {
		if cv, ok := m.ast_call(ctx, u); ok && is_style_color_callee(cv.callee_name) && len(cv.args) == 1 {
			return extract_static_string_expr(ctx, cv.args[0].value)
		}
	}
	return "", {}, false
}

// ============================================================================
// Strict Design-System Policy Enforcement (Nearest Scale + Quick-Fix Edits)
// ============================================================================

@(private = "file")
nearest_spacing_step :: proc(px_val: f64) -> string {
	Step :: struct { v: f64, lbl: string }
	steps := [?]Step{
		{0, "0"}, {2, "0.5"}, {4, "1"}, {6, "1.5"}, {8, "2"},
		{10, "2.5"}, {12, "3"}, {14, "3.5"}, {16, "4"}, {20, "5"},
		{24, "6"}, {28, "7"}, {32, "8"}, {36, "9"}, {40, "10"},
		{48, "12"}, {64, "16"},
	}
	best := "4"
	best_d := f64(1e9)
	for st in steps {
		d := math.abs(px_val - st.v)
		if d < best_d {
			best_d = d
			best = st.lbl
		}
	}
	return best
}

@(private = "file")
nearest_typography_step :: proc(px_val: f64) -> string {
	Step :: struct { v: f64, lbl: string }
	steps := [?]Step{
		{12, "xs"}, {14, "sm"}, {16, "base"}, {18, "lg"},
		{20, "xl"}, {24, "2xl"}, {30, "3xl"}, {36, "4xl"},
	}
	best := "base"
	best_d := f64(1e9)
	for st in steps {
		d := math.abs(px_val - st.v)
		if d < best_d {
			best_d = d
			best = st.lbl
		}
	}
	return best
}

@(private = "file")
nearest_radius_step :: proc(px_val: f64) -> string {
	if px_val <= 1.0 { return "none" }
	if px_val <= 3.0 { return "sm" }
	if px_val <= 7.0 { return "md" }
	if px_val <= 10.0 { return "lg" }
	if px_val <= 14.0 { return "xl" }
	return "2xl"
}

@(private = "file")
nearest_motion_step :: proc(ms_val: f64) -> string {
	Step :: struct { v: f64, lbl: string }
	steps := [?]Step{
		{75, "75"}, {100, "100"}, {150, "150"}, {200, "200"},
		{300, "300"}, {500, "500"}, {700, "700"}, {1000, "1000"},
	}
	best := "150"
	best_d := f64(1e9)
	for st in steps {
		d := math.abs(ms_val - st.v)
		if d < best_d {
			best_d = d
			best = st.lbl
		}
	}
	return best
}

@(private = "file")
spacing_prefix_of :: proc(u: string) -> (pref: string, val: string, ok: bool) {
	prefixes := [?]string{
		"gap-x-", "gap-y-", "gap-", "space-x-", "space-y-",
		"px-", "py-", "pt-", "pr-", "pb-", "pl-", "ps-", "pe-", "p-",
		"mx-", "my-", "mt-", "mr-", "mb-", "ml-", "ms-", "me-", "m-",
	}
	for p in prefixes {
		if strings.has_prefix(u, p) {
			return p, u[len(p):], true
		}
	}
	return "", "", false
}

@(private = "file")
color_prefix_of :: proc(u: string) -> (pref: string, val: string, ok: bool) {
	prefixes := [?]string{
		"bg-", "text-", "border-", "ring-offset-", "ring-", "outline-",
		"shadow-", "fill-", "stroke-", "accent-",
	}
	for p in prefixes {
		if strings.has_prefix(u, p) {
			return p, u[len(p):], true
		}
	}
	return "", "", false
}

@(private = "file")
quote_replacement :: proc(ctx: ^m.Context, full_str: string, old_tok: string, new_tok: string) -> string {
	replaced, _ := strings.replace_all(full_str, old_tok, new_tok, ctx.arena)
	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, len(replaced) + 4)
	m.cb_quoted(&cb, replaced)
	return m.cb_string(&cb)
}

@(private = "file")
validate_strict_class_literal :: proc(ctx: ^m.Context, lit_str: string, span: m.Span) {
	for tok in split_whitespace(lit_str, ctx.arena) {
		_, mod_pref, u := split_mods_and_raw_base(tok, ctx.arena)

		// 1. Arbitrary spacing (e.g. gap-[13px], p-[13px])
		if pref, val, ok := spacing_prefix_of(u); ok && is_arbitrary(val) {
			px_v, _ := parse_px_value(arb_inner(val))
			step := nearest_spacing_step(px_v)
			sug := strings.concatenate({mod_pref, pref, step}, ctx.arena)
			msg := strings.concatenate(
				{"arbitrary spacing '", tok, "' violates #style.strict design-system scale; use '", sug, "' or style.raw(...)"},
				ctx.arena,
			)
			m.emit_error(
				ctx, "style/arbitrary-spacing", span, msg,
				m.Fix_Edit{span = span, replacement = quote_replacement(ctx, lit_str, tok, sug)},
			)
			continue
		}

		// 2. Arbitrary typography (e.g. text-[17px], leading-[19px], tracking-[0.03em])
		if strings.has_prefix(u, "text-[") && strings.has_suffix(u, "]") && !is_arbitrary_color(u[5:]) {
			px_v, _ := parse_px_value(arb_inner(u[5:]))
			step := nearest_typography_step(px_v)
			sug := strings.concatenate({mod_pref, "text-", step}, ctx.arena)
			msg := strings.concatenate(
				{"arbitrary typography '", tok, "' violates #style.strict design-system scale; use '", sug, "' or style.raw(...)"},
				ctx.arena,
			)
			m.emit_error(
				ctx, "style/arbitrary-typography", span, msg,
				m.Fix_Edit{span = span, replacement = quote_replacement(ctx, lit_str, tok, sug)},
			)
			continue
		}
		if (strings.has_prefix(u, "leading-[") || strings.has_prefix(u, "tracking-[")) && strings.has_suffix(u, "]") {
			sug := strings.concatenate({mod_pref, "leading-normal" if strings.has_prefix(u, "leading-") else "tracking-normal"}, ctx.arena)
			msg := strings.concatenate(
				{"arbitrary typography '", tok, "' violates #style.strict design-system scale; use '", sug, "' or style.raw(...)"},
				ctx.arena,
			)
			m.emit_error(
				ctx, "style/arbitrary-typography", span, msg,
				m.Fix_Edit{span = span, replacement = quote_replacement(ctx, lit_str, tok, sug)},
			)
			continue
		}

		// 3. Hardcoded colors (e.g. bg-[#aabbcc], text-[#112233], bg-[rgb(...)], bg-[oklch(...)])
		if pref, val, ok := color_prefix_of(u); ok && is_arbitrary_color(val) {
			sug_tok := "primary"
			if pref == "text-" {
				sug_tok = "foreground"
			} else if pref == "border-" {
				sug_tok = "border"
			}
			sug := strings.concatenate({mod_pref, pref, sug_tok}, ctx.arena)
			msg := strings.concatenate(
				{"hardcoded color '", tok, "' violates #style.strict semantic token policy; use semantic token like '", sug, "' or style.raw(...)"},
				ctx.arena,
			)
			m.emit_error(
				ctx, "style/hardcoded-color", span, msg,
				m.Fix_Edit{span = span, replacement = quote_replacement(ctx, lit_str, tok, sug)},
			)
			continue
		}

		// 4. Arbitrary radius (e.g. rounded-[7px])
		if strings.has_prefix(u, "rounded-") && strings.has_suffix(u, "]") {
			if lb := strings.index_byte(u, '['); lb >= 0 {
				pref := u[:lb]
				px_v, _ := parse_px_value(u[lb + 1 : len(u) - 1])
				step := nearest_radius_step(px_v)
				sug := strings.concatenate({mod_pref, pref, step}, ctx.arena)
				msg := strings.concatenate(
					{"arbitrary radius '", tok, "' violates #style.strict design-system scale; use '", sug, "' or style.raw(...)"},
					ctx.arena,
				)
				m.emit_error(
					ctx, "style/arbitrary-radius", span, msg,
					m.Fix_Edit{span = span, replacement = quote_replacement(ctx, lit_str, tok, sug)},
				)
				continue
			}
		}

		// 5. Arbitrary motion (e.g. duration-[137ms], delay-[137ms], ease-[...])
		if (strings.has_prefix(u, "duration-[") || strings.has_prefix(u, "delay-[")) && strings.has_suffix(u, "]") {
			pref := "duration-" if strings.has_prefix(u, "duration-") else "delay-"
			ms_v, _ := parse_ms_value(u[len(pref) + 1 : len(u) - 1])
			step := nearest_motion_step(ms_v)
			sug := strings.concatenate({mod_pref, pref, step}, ctx.arena)
			msg := strings.concatenate(
				{"arbitrary motion '", tok, "' violates #style.strict design-system scale; use '", sug, "' or style.raw(...)"},
				ctx.arena,
			)
			m.emit_error(
				ctx, "style/arbitrary-motion", span, msg,
				m.Fix_Edit{span = span, replacement = quote_replacement(ctx, lit_str, tok, sug)},
			)
			continue
		}
		if strings.has_prefix(u, "ease-[") && strings.has_suffix(u, "]") {
			sug := strings.concatenate({mod_pref, "ease-in-out"}, ctx.arena)
			msg := strings.concatenate(
				{"arbitrary easing '", tok, "' violates #style.strict design-system scale; use '", sug, "' or style.raw(...)"},
				ctx.arena,
			)
			m.emit_error(
				ctx, "style/arbitrary-motion", span, msg,
				m.Fix_Edit{span = span, replacement = quote_replacement(ctx, lit_str, tok, sug)},
			)
			continue
		}
	}
}

@(private = "file")
validate_strict_subtree :: proc(ctx: ^m.Context, ref: m.Node_Ref) {
	if !m.ast_valid(ctx, ref) {
		return
	}
	n := m.ast_get(ctx, ref)
	#partial switch n.kind {
	case .Lit_String:
		validate_strict_class_literal(ctx, n.text, n.span)
	case .Call:
		if cv, ok := m.ast_call(ctx, ref); ok {
			// Explicit escape hatch: style.raw(...) exempts its argument!
			if is_style_raw_callee(cv.callee_name) {
				return
			}
			// Token constructors like style.color("#2563eb") are NOT utility classes!
			short := callee_short_name(cv.callee_name)
			if short == "color" || short == "shadow" || short == "font" || short == "varRef" {
				return
			}
			for a in cv.args {
				validate_strict_subtree(ctx, a.value)
			}
		}
	case .Binary_Op:
		// Only inspect string concat (++), skip comparisons like class == ""
		if m.Op_Kind(n.aux_u32) == .Concat {
			for c in m.ast_children(ctx, ref) {
				validate_strict_subtree(ctx, c)
			}
		}
	case .If_Expr:
		ch := m.ast_children(ctx, ref)
		if len(ch) >= 2 { validate_strict_subtree(ctx, ch[1]) }
		if len(ch) >= 3 { validate_strict_subtree(ctx, ch[2]) }
	case .Match_Expr:
		ch := m.ast_children(ctx, ref)
		for i := 1; i < len(ch); i += 1 {
			arm := ch[i]
			if m.ast_valid(ctx, arm) && m.ast_kind(ctx, arm) == .Match_Arm {
				ach := m.ast_children(ctx, arm)
				if len(ach) >= 3 {
					validate_strict_subtree(ctx, ach[2])
				}
			}
		}
	case:
		for c in m.ast_children(ctx, ref) {
			validate_strict_subtree(ctx, c)
		}
	}
}

// ============================================================================
// Module-Wide Validator Entry Point
// ============================================================================

@(private = "file")
Token_Struct_Meta :: struct {
	name:      string,
	is_strict: bool,
	fields:    []m.Field_View,
}

@(private = "file")
has_strict_or_policy_attr :: proc(ctx: ^m.Context, attrs: []m.Node_Ref) -> (strict: bool, module_wide: bool) {
	for ar in attrs {
		if !m.ast_valid(ctx, ar) || m.ast_kind(ctx, ar) != .Attr {
			continue
		}
		sh := attr_short_name(m.ast_text(ctx, ar))
		if sh == "strict" {
			strict = true
		} else if sh == "policy" {
			strict = true
			asrc := m.ast_node_source(ctx, ar)
			if strings.contains(asrc, "module:") && strings.contains(asrc, "true") {
				module_wide = true
			}
		}
	}
	return strict, module_wide
}

@(private = "file")
has_tokens_attr :: proc(ctx: ^m.Context, attrs: []m.Node_Ref) -> bool {
	for ar in attrs {
		if m.ast_valid(ctx, ar) && m.ast_kind(ctx, ar) == .Attr && attr_short_name(m.ast_text(ctx, ar)) == "tokens" {
			return true
		}
	}
	return false
}

@(private = "file")
binding_decl_attrs :: proc(ctx: ^m.Context, ref: m.Node_Ref) -> ([]m.Node_Ref, m.Node_Ref) {
	ch := m.ast_children(ctx, ref)
	attrs := make([dynamic]m.Node_Ref, 0, 2, ctx.arena)
	inner := m.INVALID_NODE_REF
	for c in ch {
		if !m.ast_valid(ctx, c) {
			continue
		}
		if m.ast_kind(ctx, c) == .Attr {
			append(&attrs, c)
		} else if !m.ast_valid(ctx, inner) {
			inner = c
		}
	}
	return attrs[:], inner
}

@(private = "file")
span_in_ranges :: proc(sp: m.Span, ranges: []m.Span) -> bool {
	for r in ranges {
		if sp.start >= r.start && sp.end <= r.end {
			return true
		}
	}
	return false
}

handle_style_validate_module :: proc(ctx: ^m.Context) {
	if ctx.phase != .Semantic_Validate {
		return
	}
	// Skip validating the exp/ui/style package's own internal implementation files
	if strings.contains(ctx.target_module_path, "exp_ui/style/") ||
		(len(ctx.macro_module_path) > 0 && ctx.target_module_path == ctx.macro_module_path) {
		return
	}
	user_end := u32(len(ctx.target_source))
	if marker_idx := strings.index(ctx.target_source, GENERATED_MARKER); marker_idx >= 0 {
		user_end = u32(marker_idx)
	}

	token_structs := make([dynamic]Token_Struct_Meta, 0, 8, ctx.arena)
	strict_spans := make([dynamic]m.Span, 0, 16, ctx.arena)
	module_strict := false

	// Pass 1: Collect #style.tokens structs & strict policy scopes
	for n, idx in ctx.nodes {
		if n.span.start >= user_end {
			continue
		}
		ref := m.Node_Ref(idx)
		#partial switch n.kind {
		case .Type_Decl:
			if sv, ok := m.ast_struct_decl(ctx, ref); ok {
				s_strict, m_wide := has_strict_or_policy_attr(ctx, sv.attrs)
				if m_wide {
					module_strict = true
				}
				if s_strict {
					append(&strict_spans, sv.span)
				}
				if has_tokens_attr(ctx, sv.attrs) {
					append(&token_structs, Token_Struct_Meta{
						name      = sv.name,
						is_strict = s_strict,
						fields    = sv.fields,
					})
				}
			}
		case .Fn_Decl:
			if fv, ok := m.ast_fn_decl(ctx, ref); ok {
				f_strict, m_wide := has_strict_or_policy_attr(ctx, fv.attrs)
				if m_wide {
					module_strict = true
				}
				if f_strict {
					append(&strict_spans, fv.span)
					validate_strict_subtree(ctx, fv.body)
				}
			}
		case .Binding_Decl:
			battrs, inner := binding_decl_attrs(ctx, ref)
			b_strict, m_wide := has_strict_or_policy_attr(ctx, battrs)
			if m_wide {
				module_strict = true
			}
			if b_strict {
				append(&strict_spans, n.span)
				if m.ast_valid(ctx, inner) {
					isrc := m.ast_node_source(ctx, inner)
					if strings.contains(isrc, "strictPolicy(") {
						module_strict = true
					}
					validate_strict_subtree(ctx, inner)
				}
			}
		}
	}

	// If module-wide strictness opted in, validate all user Fn_Decl bodies not already covered
	if module_strict {
		for n, idx in ctx.nodes {
			if n.span.start >= user_end {
				continue
			}
			if n.kind == .Fn_Decl {
				ref := m.Node_Ref(idx)
				if fv, ok := m.ast_fn_decl(ctx, ref); ok && !span_in_ranges(fv.span, strict_spans[:]) {
					validate_strict_subtree(ctx, fv.body)
				}
			}
		}
	}

	// Pass 2: Validate all style.color(...) / style.ms(...) calls & #style.tokens struct constructions
	for n, idx in ctx.nodes {
		if n.span.start >= user_end {
			continue
		}
		if n.kind != .Call {
			continue
		}
		ref := m.Node_Ref(idx)
		cv, cok := m.ast_call(ctx, ref)
		if !cok {
			continue
		}
		// 2a. Validate style.color("...") static literal syntax everywhere
		if !cv.is_record_call && is_style_color_callee(cv.callee_name) && len(cv.args) == 1 {
			if col, sp, ok := extract_static_string_expr(ctx, cv.args[0].value); ok {
				if !is_valid_css_color(col) {
					m.emit_error(
						ctx, "style/invalid-color", sp,
						strings.concatenate(
							{"invalid CSS color literal '", col, "' in style.color(...); expected #hex, rgb(), hsl(), oklch(), var(--...), or CSS color keyword"},
							ctx.arena,
						),
					)
				}
			}
			continue
		}
		// 2b. Validate style.ms(n) negative durations
		if !cv.is_record_call && is_style_ms_callee(cv.callee_name) && len(cv.args) == 1 {
			if iv, ok := m.ast_lit_int(ctx, cv.args[0].value); ok && iv < 0 {
				m.emit_error(
					ctx, "style/invalid-length", cv.args[0].span,
					"motion duration in style.ms(...) must be non-negative",
				)
			}
			continue
		}
		// 2c. Validate #style.tokens struct constructions (field values + WCAG AA contrast!)
		if cv.is_record_call {
			short_ty := callee_short_name(cv.callee_name)
			for ts in token_structs {
				if ts.name != short_ty {
					continue
				}
				is_strict := module_strict || ts.is_strict || span_in_ranges(n.span, strict_spans[:])
				hex_fields := make([dynamic]Hex_Field_Val, 0, len(cv.args), ctx.arena)
				for arg in cv.args {
					if !arg.is_named {
						continue
					}
					for f in ts.fields {
						if f.name != arg.name {
							continue
						}
						fkind, _ := classify_token_field_type(m.ast_node_source(ctx, f.type_ref))
						if fkind == .Color {
							if col, sp, ok := extract_static_color_value(ctx, arg.value); ok {
								// Note: style.color("bad") already emitted by 2a; catch bare string "bad" here
								if !is_valid_css_color(col) && m.ast_kind(ctx, unwrap_paren(ctx, arg.value)) == .Lit_String {
									m.emit_error(
										ctx, "style/invalid-color", sp,
										strings.concatenate({"invalid CSS color literal '", col, "' for token '", ts.name, ".", f.name, "'"}, ctx.arena),
									)
								} else if _, _, _, hok := parse_hex_rgb(col); hok {
									append(&hex_fields, Hex_Field_Val{name = f.name, hex = col, span = sp})
								}
							}
						} else if fkind == .Length {
							if ls, sp, ok := extract_static_string_expr(ctx, arg.value); ok {
								if !is_valid_css_length(ls) {
									m.emit_error(
										ctx, "style/invalid-length", sp,
										strings.concatenate({"invalid CSS length literal '", ls, "' for token '", ts.name, ".", f.name, "'"}, ctx.arena),
									)
								}
							}
						}
						break
					}
				}
				check_hex_contrast_pairs(ctx, hex_fields[:], is_strict)
				break
			}
		}
	}
}
