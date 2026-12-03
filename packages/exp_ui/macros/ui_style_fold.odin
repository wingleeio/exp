package ui_macros

import "core:mem"
import "core:strings"
import m "exp_sdk:exp_macro"

// ============================================================================
// Compile-Time Style Merge Folding for #ui.component Templates
// Exact 1-for-1 conflict-resolution semantics matching:
//   - packages/exp_ui/style/merge.exp
//   - packages/exp_ui/style/macros/style_merge.odin
// ============================================================================

@(private = "file")
Ui_Parsed_Token :: struct {
	raw:   string,
	scope: string,
	util:  string,
}

@(private = "file")
ui_is_ascii_space :: proc(b: u8) -> bool {
	return b == ' ' || b == '\t' || b == '\n' || b == '\r'
}

@(private = "file")
ui_split_whitespace :: proc(s: string, alloc: mem.Allocator) -> []string {
	out := make([dynamic]string, 0, 8, alloc)
	n := len(s)
	i := 0
	for i < n {
		for i < n && ui_is_ascii_space(s[i]) {
			i += 1
		}
		start := i
		for i < n && !ui_is_ascii_space(s[i]) {
			i += 1
		}
		if i > start {
			append(&out, s[start:i])
		}
	}
	return out[:]
}

@(private = "file")
ui_sort_unique_strings :: proc(items: []string, alloc: mem.Allocator) -> []string {
	if len(items) <= 1 {
		return items
	}
	sorted := make([dynamic]string, 0, len(items), alloc)
	for item in items {
		inserted := false
		for j := 0; j < len(sorted); j += 1 {
			if item == sorted[j] {
				inserted = true
				break
			}
			if item < sorted[j] {
				inject_at(&sorted, j, item)
				inserted = true
				break
			}
		}
		if !inserted {
			append(&sorted, item)
		}
	}
	return sorted[:]
}

@(private = "file")
ui_parse_style_token :: proc(raw_tok: string, alloc: mem.Allocator) -> Ui_Parsed_Token {
	mods := make([dynamic]string, 0, 4, alloc)
	n := len(raw_tok)
	depth := 0
	seg_start := 0
	for i := 0; i < n; i += 1 {
		b := raw_tok[i]
		if b == '[' || b == '(' {
			depth += 1
		} else if (b == ']' || b == ')') && depth > 0 {
			depth -= 1
		} else if b == ':' && depth == 0 {
			if i > seg_start {
				append(&mods, raw_tok[seg_start:i])
			}
			seg_start = i + 1
		}
	}
	base := raw_tok[seg_start:] if seg_start > 0 else raw_tok
	important := false
	if strings.has_prefix(base, "!") {
		important = true
		base = base[1:]
	} else if strings.has_suffix(base, "!") && !strings.has_suffix(base, "]") {
		important = true
		base = base[:len(base) - 1]
	}
	if strings.has_prefix(base, "-") {
		base = base[1:]
	}
	norm := ui_sort_unique_strings(mods[:], alloc)
	mod_key := strings.join(norm, ":", alloc) if len(norm) > 0 else ""
	scope := strings.concatenate({mod_key, "|!" if important else "|"}, alloc)
	return Ui_Parsed_Token{raw = raw_tok, scope = scope, util = base}
}

@(private = "file")
ui_is_all_digits :: proc(s: string) -> bool {
	if len(s) == 0 {
		return false
	}
	for i := 0; i < len(s); i += 1 {
		if s[i] < '0' || s[i] > '9' {
			return false
		}
	}
	return true
}

@(private = "file")
ui_is_arbitrary :: proc(s: string) -> bool {
	return len(s) >= 3 && s[0] == '[' && s[len(s) - 1] == ']'
}

@(private = "file")
ui_arb_inner :: proc(s: string) -> string {
	if ui_is_arbitrary(s) {
		return s[1 : len(s) - 1]
	}
	return ""
}

@(private = "file")
ui_is_arbitrary_color :: proc(s: string) -> bool {
	if !ui_is_arbitrary(s) {
		return false
	}
	inner := ui_arb_inner(s)
	return strings.has_prefix(inner, "#") ||
		strings.has_prefix(inner, "rgb(") || strings.has_prefix(inner, "rgba(") ||
		strings.has_prefix(inner, "hsl(") || strings.has_prefix(inner, "hsla(") ||
		strings.has_prefix(inner, "oklch(") || strings.has_prefix(inner, "oklab(") ||
		strings.has_prefix(inner, "lab(") || strings.has_prefix(inner, "lch(") ||
		strings.has_prefix(inner, "color:") || strings.has_prefix(inner, "color(")
}

@(private = "file")
ui_is_arbitrary_length :: proc(s: string) -> bool {
	if !ui_is_arbitrary(s) {
		return false
	}
	inner := ui_arb_inner(s)
	if strings.has_prefix(inner, "length:") || strings.has_prefix(inner, "percentage:") ||
		strings.has_prefix(inner, "calc(") || strings.has_prefix(inner, "clamp(") ||
		strings.has_prefix(inner, "min(") || strings.has_prefix(inner, "max(") {
		return true
	}
	if strings.has_suffix(inner, "px") || strings.has_suffix(inner, "rem") ||
		strings.has_suffix(inner, "em") || strings.has_suffix(inner, "vw") ||
		strings.has_suffix(inner, "vh") || strings.has_suffix(inner, "%") ||
		strings.has_suffix(inner, "pt") || strings.has_suffix(inner, "ch") ||
		strings.has_suffix(inner, "ex") || strings.has_suffix(inner, "svh") ||
		strings.has_suffix(inner, "dvh") || strings.has_suffix(inner, "lvh") ||
		strings.has_suffix(inner, "cqw") || strings.has_suffix(inner, "cqh") {
		return true
	}
	return inner == "0"
}

@(private = "file")
ui_is_border_width_val :: proc(v: string) -> bool {
	return v == "0" || v == "1" || v == "2" || v == "4" || v == "8" || ui_is_arbitrary_length(v)
}

@(private = "file")
ui_is_ring_width_val :: proc(v: string) -> bool {
	return v == "0" || v == "1" || v == "2" || v == "4" || v == "8" || ui_is_arbitrary_length(v)
}

@(private = "file")
ui_is_text_size_val :: proc(v: string) -> bool {
	base := v
	if idx := strings.index_byte(v, '/'); idx >= 0 {
		base = v[:idx]
	}
	switch base {
	case "xs", "sm", "base", "lg", "xl", "2xl", "3xl", "4xl", "5xl", "6xl", "7xl", "8xl", "9xl":
		return true
	}
	return ui_is_arbitrary_length(base)
}

@(private = "file")
ui_is_font_weight_val :: proc(v: string) -> bool {
	switch v {
	case "thin", "extralight", "light", "normal", "medium", "semibold", "bold", "extrabold", "black":
		return true
	}
	if ui_is_arbitrary(v) {
		inner := ui_arb_inner(v)
		return ui_is_all_digits(inner) || strings.has_prefix(inner, "number:")
	}
	return false
}

@(private = "file")
ui_is_font_family_val :: proc(v: string) -> bool {
	switch v {
	case "sans", "serif", "mono", "display", "body":
		return true
	}
	if ui_is_arbitrary(v) {
		inner := ui_arb_inner(v)
		return strings.has_prefix(inner, "family-name:") || !ui_is_all_digits(inner)
	}
	return false
}

@(private = "file")
ui_is_shadow_size_val :: proc(v: string) -> bool {
	switch v {
	case "none", "2xs", "xs", "sm", "md", "lg", "xl", "2xl", "inner":
		return true
	}
	if ui_is_arbitrary(v) {
		return !ui_is_arbitrary_color(v)
	}
	return false
}

@(private = "file")
ui_is_rounded_dir :: proc(d: string) -> bool {
	switch d {
	case "t", "r", "b", "l", "s", "e", "tl", "tr", "br", "bl", "ss", "se", "ee", "es":
		return true
	}
	return false
}

@(private = "file")
ui_classify_text_util :: proc(rest: string) -> string {
	switch rest {
	case "left", "center", "right", "justify", "start", "end":
		return "text-align"
	case "wrap", "nowrap", "balance", "pretty":
		return "text-wrap"
	case "ellipsis", "clip":
		return "text-overflow"
	}
	if ui_is_text_size_val(rest) {
		return "font-size"
	}
	return "text-color"
}

@(private = "file")
ui_classify_border_util :: proc(rest: string, alloc: mem.Allocator) -> string {
	switch rest {
	case "solid", "dashed", "dotted", "double", "hidden", "none":
		return "border-style"
	case "collapse", "separate":
		return "border-collapse"
	}
	if strings.has_prefix(rest, "spacing-x-") { return "border-spacing-x" }
	if strings.has_prefix(rest, "spacing-y-") { return "border-spacing-y" }
	if strings.has_prefix(rest, "spacing-") { return "border-spacing" }
	switch rest {
	case "x", "y", "t", "r", "b", "l", "s", "e":
		return strings.concatenate({"border-w-", rest}, alloc)
	}
	if len(rest) > 2 && rest[1] == '-' {
		dir := rest[:1]
		switch dir {
		case "x", "y", "t", "r", "b", "l", "s", "e":
			val := rest[2:]
			if ui_is_border_width_val(val) {
				return strings.concatenate({"border-w-", dir}, alloc)
			}
			return strings.concatenate({"border-color-", dir}, alloc)
		}
	}
	if ui_is_border_width_val(rest) {
		return "border-w"
	}
	return "border-color"
}

@(private = "file")
ui_classify_bg_util :: proc(rest: string) -> string {
	switch rest {
	case "fixed", "local", "scroll":
		return "bg-attachment"
	case "bottom", "center", "left", "left-bottom", "left-top",
		"right", "right-bottom", "right-top", "top":
		return "bg-position"
	case "repeat", "no-repeat", "repeat-x", "repeat-y", "repeat-round", "repeat-space":
		return "bg-repeat"
	case "auto", "cover", "contain":
		return "bg-size"
	case "none":
		return "bg-image"
	}
	if strings.has_prefix(rest, "clip-") { return "bg-clip" }
	if strings.has_prefix(rest, "origin-") { return "bg-origin" }
	if strings.has_prefix(rest, "gradient-to-") || strings.has_prefix(rest, "linear-") ||
		strings.has_prefix(rest, "radial-") || strings.has_prefix(rest, "conic-") ||
		strings.has_prefix(rest, "[url(") {
		return "bg-image"
	}
	return "bg-color"
}

@(private = "file")
ui_classify_rounded_util :: proc(rest: string, alloc: mem.Allocator) -> string {
	if ui_is_rounded_dir(rest) {
		return strings.concatenate({"rounded-", rest}, alloc)
	}
	if idx := strings.index_byte(rest, '-'); idx >= 0 {
		head := rest[:idx]
		if ui_is_rounded_dir(head) {
			return strings.concatenate({"rounded-", head}, alloc)
		}
	}
	return "rounded"
}

@(private = "file")
ui_classify_exact_util :: proc(u: string) -> string {
	switch u {
	case "block", "inline-block", "inline", "flex", "inline-flex", "table", "inline-table",
		"table-caption", "table-cell", "table-column", "table-column-group",
		"table-footer-group", "table-header-group", "table-row-group", "table-row",
		"flow-root", "grid", "inline-grid", "contents", "list-item", "hidden":
		return "display"
	case "static", "fixed", "absolute", "relative", "sticky":
		return "position"
	case "visible", "invisible", "collapse":
		return "visibility"
	case "isolate", "isolation-auto":
		return "isolation"
	case "box-border", "box-content":
		return "box-sizing"
	case "italic", "not-italic":
		return "font-style"
	case "underline", "overline", "line-through", "no-underline":
		return "text-decoration"
	case "uppercase", "lowercase", "capitalize", "normal-case":
		return "text-transform"
	case "truncate":
		return "text-overflow"
	case "sr-only", "not-sr-only":
		return "sr-only"
	case "rounded":
		return "rounded"
	case "border":
		return "border-w"
	case "ring":
		return "ring-w"
	case "ring-inset":
		return "ring-inset"
	case "outline", "outline-none", "outline-dashed", "outline-dotted", "outline-double":
		return "outline-style"
	case "shadow":
		return "shadow"
	case "transition":
		return "transition"
	case "grow", "flex-grow":
		return "grow"
	case "shrink", "flex-shrink":
		return "shrink"
	case "resize", "resize-none", "resize-y", "resize-x":
		return "resize"
	case "blur":
		return "blur"
	case "backdrop-blur":
		return "backdrop-blur"
	case "normal-nums", "lining-nums", "oldstyle-nums", "proportional-nums", "tabular-nums":
		return "fvn"
	}
	return ""
}

@(private = "file")
ui_classify_utility :: proc(u: string, alloc: mem.Allocator) -> string {
	if ex := ui_classify_exact_util(u); len(ex) > 0 {
		return ex
	}
	// Spacing
	if strings.has_prefix(u, "p-") { return "p" }
	if strings.has_prefix(u, "px-") { return "px" }
	if strings.has_prefix(u, "py-") { return "py" }
	if strings.has_prefix(u, "pt-") { return "pt" }
	if strings.has_prefix(u, "pr-") { return "pr" }
	if strings.has_prefix(u, "pb-") { return "pb" }
	if strings.has_prefix(u, "pl-") { return "pl" }
	if strings.has_prefix(u, "ps-") { return "ps" }
	if strings.has_prefix(u, "pe-") { return "pe" }
	if strings.has_prefix(u, "m-") { return "m" }
	if strings.has_prefix(u, "mx-") { return "mx" }
	if strings.has_prefix(u, "my-") { return "my" }
	if strings.has_prefix(u, "mt-") { return "mt" }
	if strings.has_prefix(u, "mr-") { return "mr" }
	if strings.has_prefix(u, "mb-") { return "mb" }
	if strings.has_prefix(u, "ml-") { return "ml" }
	if strings.has_prefix(u, "ms-") { return "ms" }
	if strings.has_prefix(u, "me-") { return "me" }
	// Space between
	if u == "space-x-reverse" { return "space-x-reverse" }
	if u == "space-y-reverse" { return "space-y-reverse" }
	if strings.has_prefix(u, "space-x-") { return "space-x" }
	if strings.has_prefix(u, "space-y-") { return "space-y" }
	// Gap
	if strings.has_prefix(u, "gap-x-") { return "gap-x" }
	if strings.has_prefix(u, "gap-y-") { return "gap-y" }
	if strings.has_prefix(u, "gap-") { return "gap" }
	// Sizing
	if strings.has_prefix(u, "size-") { return "size" }
	if strings.has_prefix(u, "w-") { return "w" }
	if strings.has_prefix(u, "min-w-") { return "min-w" }
	if strings.has_prefix(u, "max-w-") { return "max-w" }
	if strings.has_prefix(u, "h-") { return "h" }
	if strings.has_prefix(u, "min-h-") { return "min-h" }
	if strings.has_prefix(u, "max-h-") { return "max-h" }
	// Inset & offsets
	if strings.has_prefix(u, "inset-x-") { return "inset-x" }
	if strings.has_prefix(u, "inset-y-") { return "inset-y" }
	if strings.has_prefix(u, "inset-") { return "inset" }
	if strings.has_prefix(u, "top-") { return "top" }
	if strings.has_prefix(u, "right-") { return "right" }
	if strings.has_prefix(u, "bottom-") { return "bottom" }
	if strings.has_prefix(u, "left-") { return "left" }
	if strings.has_prefix(u, "start-") { return "start" }
	if strings.has_prefix(u, "end-") { return "end" }
	if strings.has_prefix(u, "z-") { return "z" }
	// Overflow & overscroll
	if strings.has_prefix(u, "overflow-x-") { return "overflow-x" }
	if strings.has_prefix(u, "overflow-y-") { return "overflow-y" }
	if strings.has_prefix(u, "overflow-") { return "overflow" }
	if strings.has_prefix(u, "overscroll-x-") { return "overscroll-x" }
	if strings.has_prefix(u, "overscroll-y-") { return "overscroll-y" }
	if strings.has_prefix(u, "overscroll-") { return "overscroll" }
	// Flex & Grid
	switch u {
	case "flex-row", "flex-row-reverse", "flex-col", "flex-col-reverse":
		return "flex-direction"
	case "flex-wrap", "flex-wrap-reverse", "flex-nowrap":
		return "flex-wrap"
	case "content-normal", "content-center", "content-start", "content-end",
		"content-between", "content-around", "content-evenly", "content-baseline", "content-stretch":
		return "align-content"
	}
	if strings.has_prefix(u, "flex-grow-") || strings.has_prefix(u, "grow-") { return "grow" }
	if strings.has_prefix(u, "flex-shrink-") || strings.has_prefix(u, "shrink-") { return "shrink" }
	if strings.has_prefix(u, "flex-") { return "flex" }
	if strings.has_prefix(u, "basis-") { return "basis" }
	if strings.has_prefix(u, "order-") { return "order" }
	if strings.has_prefix(u, "grid-cols-") { return "grid-cols" }
	if strings.has_prefix(u, "grid-rows-") { return "grid-rows" }
	if strings.has_prefix(u, "grid-flow-") { return "grid-flow" }
	if strings.has_prefix(u, "col-start-") { return "col-start" }
	if strings.has_prefix(u, "col-end-") { return "col-end" }
	if u == "col-auto" || strings.has_prefix(u, "col-span-") { return "col-span" }
	if strings.has_prefix(u, "row-start-") { return "row-start" }
	if strings.has_prefix(u, "row-end-") { return "row-end" }
	if u == "row-auto" || strings.has_prefix(u, "row-span-") { return "row-span" }
	if strings.has_prefix(u, "auto-cols-") { return "auto-cols" }
	if strings.has_prefix(u, "auto-rows-") { return "auto-rows" }
	if strings.has_prefix(u, "justify-items-") { return "justify-items" }
	if strings.has_prefix(u, "justify-self-") { return "justify-self" }
	if strings.has_prefix(u, "justify-") { return "justify-content" }
	if strings.has_prefix(u, "items-") { return "align-items" }
	if strings.has_prefix(u, "self-") { return "align-self" }
	if strings.has_prefix(u, "place-content-") { return "place-content" }
	if strings.has_prefix(u, "place-items-") { return "place-items" }
	if strings.has_prefix(u, "place-self-") { return "place-self" }
	// Typography
	if strings.has_prefix(u, "text-") {
		return ui_classify_text_util(u[5:])
	}
	if strings.has_prefix(u, "font-") {
		rest := u[5:]
		if ui_is_font_weight_val(rest) { return "font-weight" }
		if ui_is_font_family_val(rest) { return "font-family" }
		return "font-family"
	}
	if strings.has_prefix(u, "leading-") { return "leading" }
	if strings.has_prefix(u, "tracking-") { return "tracking" }
	if strings.has_prefix(u, "whitespace-") { return "whitespace" }
	if u == "break-normal" || u == "break-words" || u == "break-all" || u == "break-keep" {
		return "word-break"
	}
	if strings.has_prefix(u, "underline-offset-") { return "underline-offset" }
	if strings.has_prefix(u, "decoration-") {
		rest := u[11:]
		switch rest {
		case "solid", "double", "dotted", "dashed", "wavy":
			return "decoration-style"
		case "auto", "from-font", "0", "1", "2", "4", "8":
			return "decoration-thickness"
		}
		if ui_is_arbitrary_length(rest) { return "decoration-thickness" }
		return "decoration-color"
	}
	if strings.has_prefix(u, "align-") { return "vertical-align" }
	// Background
	if strings.has_prefix(u, "bg-") {
		return ui_classify_bg_util(u[3:])
	}
	if strings.has_prefix(u, "from-") { return "grad-from" }
	if strings.has_prefix(u, "via-") { return "grad-via" }
	if strings.has_prefix(u, "to-") { return "grad-to" }
	// Rounded
	if strings.has_prefix(u, "rounded-") {
		return ui_classify_rounded_util(u[8:], alloc)
	}
	// Border
	if strings.has_prefix(u, "border-") {
		return ui_classify_border_util(u[7:], alloc)
	}
	// Ring
	if strings.has_prefix(u, "ring-offset-") {
		if ui_is_ring_width_val(u[12:]) { return "ring-offset-w" }
		return "ring-offset-color"
	}
	if strings.has_prefix(u, "ring-") {
		if ui_is_ring_width_val(u[5:]) { return "ring-w" }
		return "ring-color"
	}
	// Outline
	if strings.has_prefix(u, "outline-offset-") { return "outline-offset" }
	if strings.has_prefix(u, "outline-") {
		if ui_is_ring_width_val(u[8:]) { return "outline-w" }
		return "outline-color"
	}
	// Shadow
	if strings.has_prefix(u, "shadow-") {
		if ui_is_shadow_size_val(u[7:]) { return "shadow" }
		return "shadow-color"
	}
	// Effects, Transitions, Transforms, Interactivity
	if strings.has_prefix(u, "opacity-") { return "opacity" }
	if strings.has_prefix(u, "transition-") { return "transition" }
	if strings.has_prefix(u, "duration-") { return "duration" }
	if strings.has_prefix(u, "ease-") { return "ease" }
	if strings.has_prefix(u, "delay-") { return "delay" }
	if strings.has_prefix(u, "animate-") { return "animate" }
	if strings.has_prefix(u, "scale-x-") { return "scale-x" }
	if strings.has_prefix(u, "scale-y-") { return "scale-y" }
	if strings.has_prefix(u, "scale-") { return "scale" }
	if strings.has_prefix(u, "rotate-") { return "rotate" }
	if strings.has_prefix(u, "translate-x-") { return "translate-x" }
	if strings.has_prefix(u, "translate-y-") { return "translate-y" }
	if strings.has_prefix(u, "skew-x-") { return "skew-x" }
	if strings.has_prefix(u, "skew-y-") { return "skew-y" }
	if strings.has_prefix(u, "origin-") { return "origin" }
	if strings.has_prefix(u, "cursor-") { return "cursor" }
	if strings.has_prefix(u, "pointer-events-") { return "pointer-events" }
	if u == "select-none" || u == "select-text" || u == "select-all" || u == "select-auto" {
		return "user-select"
	}
	if strings.has_prefix(u, "appearance-") { return "appearance" }
	if strings.has_prefix(u, "backdrop-blur-") { return "backdrop-blur" }
	if strings.has_prefix(u, "blur-") { return "blur" }
	if strings.has_prefix(u, "aspect-") { return "aspect" }
	if u == "object-contain" || u == "object-cover" || u == "object-fill" ||
		u == "object-none" || u == "object-scale-down" {
		return "object-fit"
	}
	if strings.has_prefix(u, "object-") { return "object-pos" }
	switch u {
	case "divide-x", "divide-x-0", "divide-x-2", "divide-x-4", "divide-x-8":
		return "divide-x"
	case "divide-y", "divide-y-0", "divide-y-2", "divide-y-4", "divide-y-8":
		return "divide-y"
	case "divide-solid", "divide-dashed", "divide-dotted", "divide-double", "divide-none":
		return "divide-style"
	}
	if strings.has_prefix(u, "divide-") { return "divide-color" }
	if strings.has_prefix(u, "fill-") { return "fill" }
	if u == "stroke-0" || u == "stroke-1" || u == "stroke-2" { return "stroke-w" }
	if strings.has_prefix(u, "stroke-") { return "stroke-color" }
	if strings.has_prefix(u, "accent-") { return "accent" }
	if strings.has_prefix(u, "caret-") { return "caret" }
	if u == "scroll-auto" || u == "scroll-smooth" { return "scroll-behavior" }
	if strings.has_prefix(u, "will-change-") { return "will-change" }
	return ""
}

@(private = "file")
ui_overridden_groups :: proc(grp: string, out: ^[dynamic]string) {
	clear(out)
	switch grp {
	case "p":
		append(out, "p", "px", "py", "pt", "pr", "pb", "pl", "ps", "pe")
	case "px":
		append(out, "px", "pl", "pr")
	case "py":
		append(out, "py", "pt", "pb")
	case "m":
		append(out, "m", "mx", "my", "mt", "mr", "mb", "ml", "ms", "me")
	case "mx":
		append(out, "mx", "ml", "mr")
	case "my":
		append(out, "my", "mt", "mb")
	case "gap":
		append(out, "gap", "gap-x", "gap-y")
	case "size":
		append(out, "size", "w", "h")
	case "inset":
		append(out, "inset", "inset-x", "inset-y", "top", "right", "bottom", "left", "start", "end")
	case "inset-x":
		append(out, "inset-x", "left", "right")
	case "inset-y":
		append(out, "inset-y", "top", "bottom")
	case "overflow":
		append(out, "overflow", "overflow-x", "overflow-y")
	case "overscroll":
		append(out, "overscroll", "overscroll-x", "overscroll-y")
	case "rounded":
		append(
			out, "rounded", "rounded-t", "rounded-r", "rounded-b", "rounded-l",
			"rounded-s", "rounded-e", "rounded-tl", "rounded-tr", "rounded-br",
			"rounded-bl", "rounded-ss", "rounded-se", "rounded-ee", "rounded-es",
		)
	case "rounded-t":
		append(out, "rounded-t", "rounded-tl", "rounded-tr")
	case "rounded-r":
		append(out, "rounded-r", "rounded-tr", "rounded-br")
	case "rounded-b":
		append(out, "rounded-b", "rounded-bl", "rounded-br")
	case "rounded-l":
		append(out, "rounded-l", "rounded-tl", "rounded-bl")
	case "rounded-s":
		append(out, "rounded-s", "rounded-ss", "rounded-es")
	case "rounded-e":
		append(out, "rounded-e", "rounded-se", "rounded-ee")
	case "border-w":
		append(
			out, "border-w", "border-w-x", "border-w-y", "border-w-t", "border-w-r",
			"border-w-b", "border-w-l", "border-w-s", "border-w-e",
		)
	case "border-w-x":
		append(out, "border-w-x", "border-w-l", "border-w-r")
	case "border-w-y":
		append(out, "border-w-y", "border-w-t", "border-w-b")
	case "border-color":
		append(
			out, "border-color", "border-color-x", "border-color-y", "border-color-t",
			"border-color-r", "border-color-b", "border-color-l", "border-color-s",
			"border-color-e",
		)
	case "border-color-x":
		append(out, "border-color-x", "border-color-l", "border-color-r")
	case "border-color-y":
		append(out, "border-color-y", "border-color-t", "border-color-b")
	case "border-spacing":
		append(out, "border-spacing", "border-spacing-x", "border-spacing-y")
	case "scale":
		append(out, "scale", "scale-x", "scale-y")
	case:
		append(out, grp)
	}
}

@(private = "file")
ui_slice_contains_str :: proc(list: []string, target: string) -> bool {
	for s in list {
		if s == target {
			return true
		}
	}
	return false
}

ui_merge_class_strings :: proc(chunks: []string, alloc: mem.Allocator) -> string {
	tokens := make([dynamic]string, 0, 16, alloc)
	for chunk in chunks {
		if len(chunk) == 0 {
			continue
		}
		parts := ui_split_whitespace(chunk, alloc)
		for p in parts {
			append(&tokens, p)
		}
	}
	n := len(tokens)
	if n == 0 {
		return ""
	}
	if n == 1 {
		return tokens[0]
	}
	blocked := make([dynamic]string, 0, n * 2, alloc)
	seen_custom := make([dynamic]string, 0, 8, alloc)
	kept_rev := make([dynamic]string, 0, n, alloc)
	og_buf := make([dynamic]string, 0, 16, alloc)

	for i := n - 1; i >= 0; i -= 1 {
		raw_tok := tokens[i]
		pt := ui_parse_style_token(raw_tok, alloc)
		grp := ui_classify_utility(pt.util, alloc)
		if len(grp) == 0 {
			if !ui_slice_contains_str(seen_custom[:], raw_tok) {
				append(&seen_custom, raw_tok)
				append(&kept_rev, raw_tok)
			}
		} else {
			key := strings.concatenate({pt.scope, grp}, alloc)
			if !ui_slice_contains_str(blocked[:], key) {
				append(&kept_rev, raw_tok)
				ui_overridden_groups(grp, &og_buf)
				for og in og_buf {
					okey := strings.concatenate({pt.scope, og}, alloc)
					if !ui_slice_contains_str(blocked[:], okey) {
						append(&blocked, okey)
					}
				}
			}
		}
	}
	m_len := len(kept_rev)
	for i := 0; i < m_len / 2; i += 1 {
		kept_rev[i], kept_rev[m_len - 1 - i] = kept_rev[m_len - 1 - i], kept_rev[i]
	}
	return strings.join(kept_rev[:], " ", alloc)
}

ui_merge_two :: proc(a, b: string, alloc: mem.Allocator) -> string {
	if len(a) == 0 {
		return ui_merge_class_strings({b}, alloc)
	}
	if len(b) == 0 {
		return ui_merge_class_strings({a}, alloc)
	}
	return ui_merge_class_strings({a, b}, alloc)
}

// ============================================================================
// AST Pattern Matching & Compile-Time Folding for style.merge([...])
// ============================================================================

@(private = "file")
ui_is_style_merge_callee :: proc(name: string) -> bool {
	return name == "merge" || strings.has_suffix(name, ".merge")
}

@(private = "file")
ui_is_style_merge2_callee :: proc(name: string) -> bool {
	return name == "merge2" || strings.has_suffix(name, ".merge2")
}

@(private = "file")
ui_is_style_raw_callee :: proc(name: string) -> bool {
	return name == "raw" || strings.has_suffix(name, ".raw")
}

@(private = "file")
ui_unwrap_paren :: proc(ctx: ^m.Context, ref: m.Node_Ref) -> m.Node_Ref {
	cur := ref
	for step := 0; step < 16 && m.ast_valid(ctx, cur) && m.ast_kind(ctx, cur) == .Paren_Expr; step += 1 {
		ch := m.ast_children(ctx, cur)
		if len(ch) == 0 {
			break
		}
		cur = ch[0]
	}
	return cur
}

ui_quote_str :: proc(ctx: ^m.Context, s: string) -> string {
	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, len(s) + 4)
	m.cb_quoted(&cb, s)
	return m.cb_string(&cb)
}

Ui_Style_Fold_Result :: struct {
	matched:       bool,
	changed:       bool,
	all_static:    bool,
	static_val:    string,
	rewritten_src: string,
}

@(private = "file")
Fold_List_Item :: struct {
	is_static: bool,
	text:      string,
}

ui_extract_static_class_str :: proc(ctx: ^m.Context, ref: m.Node_Ref) -> (val: string, ok: bool) {
	u := ui_unwrap_paren(ctx, ref)
	if !m.ast_valid(ctx, u) {
		return "", false
	}
	n := m.ast_get(ctx, u)
	#partial switch n.kind {
	case .Lit_String:
		return n.text, true
	case .Block:
		ch := m.ast_children(ctx, u)
		if len(ch) == 1 {
			return ui_extract_static_class_str(ctx, ch[0])
		}
	case .Binary_Op:
		if m.Op_Kind(n.aux_u32) == .Concat {
			ch := m.ast_children(ctx, u)
			if len(ch) == 2 {
				l, lok := ui_extract_static_class_str(ctx, ch[0])
				r, rok := ui_extract_static_class_str(ctx, ch[1])
				if lok && rok {
					return strings.concatenate({l, r}, ctx.arena), true
				}
			}
		}
	case .Call:
		if cv, cok := m.ast_call(ctx, u); cok {
			if len(cv.args) == 1 && ui_is_style_raw_callee(cv.callee_name) {
				return ui_extract_static_class_str(ctx, cv.args[0].value)
			}
			if (len(cv.args) == 1 && ui_is_style_merge_callee(cv.callee_name)) ||
				(len(cv.args) == 2 && ui_is_style_merge2_callee(cv.callee_name)) {
				fr := try_fold_style_merge_call(ctx, u)
				if fr.matched && fr.all_static {
					return fr.static_val, true
				}
			}
		}
	}
	return "", false
}

try_fold_style_merge_call :: proc(ctx: ^m.Context, ref: m.Node_Ref) -> Ui_Style_Fold_Result {
	u := ui_unwrap_paren(ctx, ref)
	if !m.ast_valid(ctx, u) || m.ast_kind(ctx, u) != .Call {
		return {}
	}
	cv, ok := m.ast_call(ctx, u)
	if !ok {
		return {}
	}
	is_m1 := len(cv.args) == 1 && ui_is_style_merge_callee(cv.callee_name)
	is_m2 := len(cv.args) == 2 && ui_is_style_merge2_callee(cv.callee_name)
	if !is_m1 && !is_m2 {
		return {}
	}
	// Safety check: only fold calls returning String when semantic type is known
	if tv, tok := m.sema_node_type(ctx, u); tok && len(tv.name) > 0 {
		if !tv.is_string && tv.name != "String" && !strings.has_prefix(tv.name, "'") {
			return {}
		}
	}
	elems: []m.Node_Ref
	if is_m2 {
		pair := make([]m.Node_Ref, 2, ctx.arena)
		pair[0] = cv.args[0].value
		pair[1] = cv.args[1].value
		elems = pair
	} else {
		arg := ui_unwrap_paren(ctx, cv.args[0].value)
		if !m.ast_valid(ctx, arg) || m.ast_kind(ctx, arg) != .List_Lit {
			return {}
		}
		elems = m.ast_children(ctx, arg)
	}

	coal := make([dynamic]Fold_List_Item, 0, len(elems), ctx.arena)
	any_changed := false

	for el in elems {
		if s_val, is_stat := ui_extract_static_class_str(ctx, el); is_stat {
			norm := ui_merge_class_strings({s_val}, ctx.arena)
			if len(norm) == 0 {
				any_changed = true
				continue
			}
			if norm != s_val || m.ast_kind(ctx, el) != .Lit_String {
				any_changed = true
			}
			if len(coal) > 0 && coal[len(coal) - 1].is_static {
				coal[len(coal) - 1].text = ui_merge_two(coal[len(coal) - 1].text, norm, ctx.arena)
				any_changed = true
			} else {
				append(&coal, Fold_List_Item{is_static = true, text = norm})
			}
		} else {
			dyn_src := fold_style_merges_in_subtree_src(ctx, el)
			orig_src := strings.trim_space(m.ast_node_source(ctx, el))
			if dyn_src != orig_src {
				any_changed = true
			}
			append(&coal, Fold_List_Item{is_static = false, text = dyn_src})
		}
	}

	if len(coal) == 0 {
		return Ui_Style_Fold_Result{
			matched       = true,
			changed       = true,
			all_static    = true,
			static_val    = "",
			rewritten_src = "\"\"",
		}
	}
	if len(coal) == 1 && coal[0].is_static {
		return Ui_Style_Fold_Result{
			matched       = true,
			changed       = true,
			all_static    = true,
			static_val    = coal[0].text,
			rewritten_src = ui_quote_str(ctx, coal[0].text),
		}
	}
	if !any_changed && len(coal) == len(elems) {
		return Ui_Style_Fold_Result{
			matched       = true,
			changed       = false,
			all_static    = false,
			rewritten_src = strings.trim_space(m.ast_node_source(ctx, u)),
		}
	}

	// Emit reduced style.merge2(a, b) or style.merge([...]) with pre-merged static runs
	ch := m.ast_children(ctx, u)
	callee_src := strings.trim_space(m.ast_node_source(ctx, ch[0])) if len(ch) >= 1 else cv.callee_name
	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, 128)
	if is_m2 && len(coal) == 2 {
		m.cb_str(&cb, callee_src)
		m.cb_byte(&cb, '(')
		if coal[0].is_static { m.cb_quoted(&cb, coal[0].text) } else { m.cb_str(&cb, coal[0].text) }
		m.cb_str(&cb, ", ")
		if coal[1].is_static { m.cb_quoted(&cb, coal[1].text) } else { m.cb_str(&cb, coal[1].text) }
		m.cb_byte(&cb, ')')
	} else if is_m2 && len(coal) == 1 {
		// One side was empty static "": keep normalizing the dynamic side via merge2("", dyn)
		m.cb_str(&cb, callee_src)
		m.cb_str(&cb, "(\"\", ")
		m.cb_str(&cb, coal[0].text)
		m.cb_byte(&cb, ')')
	} else {
		m.cb_str(&cb, callee_src)
		m.cb_str(&cb, "([")
		for it, i in coal {
			if i > 0 {
				m.cb_str(&cb, ", ")
			}
			if it.is_static {
				m.cb_quoted(&cb, it.text)
			} else {
				m.cb_str(&cb, it.text)
			}
		}
		m.cb_str(&cb, "])")
	}
	return Ui_Style_Fold_Result{
		matched       = true,
		changed       = true,
		all_static    = false,
		rewritten_src = m.cb_string(&cb),
	}
}

@(private = "file")
collect_subtree_style_fold_edits :: proc(
	ctx: ^m.Context,
	root_start: u32,
	root_end: u32,
	ref: m.Node_Ref,
	edits: ^[dynamic]Src_Edit,
) {
	if !m.ast_valid(ctx, ref) {
		return
	}
	if m.ast_kind(ctx, ref) == .Call {
		fr := try_fold_style_merge_call(ctx, ref)
		if fr.matched {
			if fr.changed {
				sp := m.ast_span(ctx, ref)
				if sp.start >= root_start && sp.end <= root_end && sp.start <= sp.end {
					append(edits, Src_Edit{
						rel_start   = sp.start - root_start,
						rel_end     = sp.end - root_start,
						replacement = fr.rewritten_src,
					})
				}
			}
			return
		}
		// Unwrap standalone style.raw("static") inside class props/subtrees
		if cv, cok := m.ast_call(ctx, ref); cok && len(cv.args) == 1 && ui_is_style_raw_callee(cv.callee_name) {
			if s_val, is_stat := ui_extract_static_class_str(ctx, cv.args[0].value); is_stat {
				sp := m.ast_span(ctx, ref)
				if sp.start >= root_start && sp.end <= root_end && sp.start <= sp.end {
					append(edits, Src_Edit{
						rel_start   = sp.start - root_start,
						rel_end     = sp.end - root_start,
						replacement = ui_quote_str(ctx, s_val),
					})
					return
				}
			}
		}
	}
	for c in m.ast_children(ctx, ref) {
		collect_subtree_style_fold_edits(ctx, root_start, root_end, c, edits)
	}
}

fold_style_merges_in_subtree_src :: proc(ctx: ^m.Context, ref: m.Node_Ref) -> string {
	orig := m.ast_node_source(ctx, ref)
	if !m.ast_valid(ctx, ref) || (!strings.contains(orig, "merge") && !strings.contains(orig, ".raw(")) {
		return orig
	}
	sp := m.ast_span(ctx, ref)
	if sp.end < sp.start || int(sp.end - sp.start) != len(orig) {
		return orig
	}
	edits := make([dynamic]Src_Edit, ctx.arena)
	collect_subtree_style_fold_edits(ctx, sp.start, sp.end, ref, &edits)
	if len(edits) == 0 {
		return orig
	}
	return apply_src_edits(ctx, orig, 0, edits[:])
}
