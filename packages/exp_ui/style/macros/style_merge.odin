package style_macros

import "core:mem"
import "core:strconv"
import "core:strings"

// ============================================================================
// Exact 1-for-1 Odin Port of packages/exp_ui/style/merge.exp
// Compile-time merge == Runtime merge on every single input!
// ============================================================================

Parsed_Token :: struct {
	raw:   string,
	scope: string,
	util:  string,
}

@(private = "file")
is_ascii_space :: proc(b: u8) -> bool {
	return b == ' ' || b == '\t' || b == '\n' || b == '\r'
}

split_whitespace :: proc(s: string, alloc: mem.Allocator) -> []string {
	out := make([dynamic]string, 0, 8, alloc)
	n := len(s)
	i := 0
	for i < n {
		for i < n && is_ascii_space(s[i]) {
			i += 1
		}
		start := i
		for i < n && !is_ascii_space(s[i]) {
			i += 1
		}
		if i > start {
			append(&out, s[start:i])
		}
	}
	return out[:]
}

@(private = "file")
sort_unique_strings :: proc(items: []string, alloc: mem.Allocator) -> []string {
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

parse_token :: proc(raw_tok: string, alloc: mem.Allocator) -> Parsed_Token {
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
	norm := sort_unique_strings(mods[:], alloc)
	mod_key := strings.join(norm, ":", alloc) if len(norm) > 0 else ""
	scope := strings.concatenate({mod_key, "|!" if important else "|"}, alloc)
	return Parsed_Token{raw = raw_tok, scope = scope, util = base}
}

split_mods_and_raw_base :: proc(raw_tok: string, alloc: mem.Allocator) -> (mods: []string, mod_prefix: string, base: string) {
	m_out := make([dynamic]string, 0, 4, alloc)
	n := len(raw_tok)
	depth := 0
	seg_start := 0
	last_colon := -1
	for i := 0; i < n; i += 1 {
		b := raw_tok[i]
		if b == '[' || b == '(' {
			depth += 1
		} else if (b == ']' || b == ')') && depth > 0 {
			depth -= 1
		} else if b == ':' && depth == 0 {
			if i > seg_start {
				append(&m_out, raw_tok[seg_start:i])
			}
			last_colon = i
			seg_start = i + 1
		}
	}
	pref := raw_tok[:last_colon + 1] if last_colon >= 0 else ""
	b := raw_tok[last_colon + 1:] if last_colon >= 0 else raw_tok
	if strings.has_prefix(b, "!") {
		pref = strings.concatenate({pref, "!"}, alloc)
		b = b[1:]
	}
	if strings.has_prefix(b, "-") {
		pref = strings.concatenate({pref, "-"}, alloc)
		b = b[1:]
	}
	return m_out[:], pref, b
}

@(private = "file")
is_all_digits :: proc(s: string) -> bool {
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

is_arbitrary :: proc(s: string) -> bool {
	return len(s) >= 3 && s[0] == '[' && s[len(s) - 1] == ']'
}

arb_inner :: proc(s: string) -> string {
	if is_arbitrary(s) {
		return s[1 : len(s) - 1]
	}
	return ""
}

is_arbitrary_color :: proc(s: string) -> bool {
	if !is_arbitrary(s) {
		return false
	}
	inner := arb_inner(s)
	return strings.has_prefix(inner, "#") ||
		strings.has_prefix(inner, "rgb(") || strings.has_prefix(inner, "rgba(") ||
		strings.has_prefix(inner, "hsl(") || strings.has_prefix(inner, "hsla(") ||
		strings.has_prefix(inner, "oklch(") || strings.has_prefix(inner, "oklab(") ||
		strings.has_prefix(inner, "lab(") || strings.has_prefix(inner, "lch(") ||
		strings.has_prefix(inner, "color:") || strings.has_prefix(inner, "color(")
}

is_arbitrary_length :: proc(s: string) -> bool {
	if !is_arbitrary(s) {
		return false
	}
	inner := arb_inner(s)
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
is_border_width_val :: proc(v: string) -> bool {
	return v == "0" || v == "1" || v == "2" || v == "4" || v == "8" || is_arbitrary_length(v)
}

@(private = "file")
is_ring_width_val :: proc(v: string) -> bool {
	return v == "0" || v == "1" || v == "2" || v == "4" || v == "8" || is_arbitrary_length(v)
}

is_text_size_val :: proc(v: string) -> bool {
	base := v
	if idx := strings.index_byte(v, '/'); idx >= 0 {
		base = v[:idx]
	}
	switch base {
	case "xs", "sm", "base", "lg", "xl", "2xl", "3xl", "4xl", "5xl", "6xl", "7xl", "8xl", "9xl":
		return true
	}
	return is_arbitrary_length(base)
}

@(private = "file")
is_font_weight_val :: proc(v: string) -> bool {
	switch v {
	case "thin", "extralight", "light", "normal", "medium", "semibold", "bold", "extrabold", "black":
		return true
	}
	if is_arbitrary(v) {
		inner := arb_inner(v)
		return is_all_digits(inner) || strings.has_prefix(inner, "number:")
	}
	return false
}

@(private = "file")
is_font_family_val :: proc(v: string) -> bool {
	switch v {
	case "sans", "serif", "mono", "display", "body":
		return true
	}
	if is_arbitrary(v) {
		inner := arb_inner(v)
		return strings.has_prefix(inner, "family-name:") || !is_all_digits(inner)
	}
	return false
}

@(private = "file")
is_shadow_size_val :: proc(v: string) -> bool {
	switch v {
	case "none", "2xs", "xs", "sm", "md", "lg", "xl", "2xl", "inner":
		return true
	}
	if is_arbitrary(v) {
		return !is_arbitrary_color(v)
	}
	return false
}

@(private = "file")
is_rounded_dir :: proc(d: string) -> bool {
	switch d {
	case "t", "r", "b", "l", "s", "e", "tl", "tr", "br", "bl", "ss", "se", "ee", "es":
		return true
	}
	return false
}

@(private = "file")
classify_text_util :: proc(rest: string) -> string {
	switch rest {
	case "left", "center", "right", "justify", "start", "end":
		return "text-align"
	case "wrap", "nowrap", "balance", "pretty":
		return "text-wrap"
	case "ellipsis", "clip":
		return "text-overflow"
	}
	if is_text_size_val(rest) {
		return "font-size"
	}
	return "text-color"
}

@(private = "file")
classify_border_util :: proc(rest: string, alloc: mem.Allocator) -> string {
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
			if is_border_width_val(val) {
				return strings.concatenate({"border-w-", dir}, alloc)
			}
			return strings.concatenate({"border-color-", dir}, alloc)
		}
	}
	if is_border_width_val(rest) {
		return "border-w"
	}
	return "border-color"
}

@(private = "file")
classify_bg_util :: proc(rest: string) -> string {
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
classify_rounded_util :: proc(rest: string, alloc: mem.Allocator) -> string {
	if is_rounded_dir(rest) {
		return strings.concatenate({"rounded-", rest}, alloc)
	}
	if idx := strings.index_byte(rest, '-'); idx >= 0 {
		head := rest[:idx]
		if is_rounded_dir(head) {
			return strings.concatenate({"rounded-", head}, alloc)
		}
	}
	return "rounded"
}

@(private = "file")
classify_exact_util :: proc(u: string) -> string {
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

classify_utility :: proc(u: string, alloc: mem.Allocator) -> string {
	if ex := classify_exact_util(u); len(ex) > 0 {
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
		return classify_text_util(u[5:])
	}
	if strings.has_prefix(u, "font-") {
		rest := u[5:]
		if is_font_weight_val(rest) { return "font-weight" }
		if is_font_family_val(rest) { return "font-family" }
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
		if is_arbitrary_length(rest) { return "decoration-thickness" }
		return "decoration-color"
	}
	if strings.has_prefix(u, "align-") { return "vertical-align" }
	// Background
	if strings.has_prefix(u, "bg-") {
		return classify_bg_util(u[3:])
	}
	if strings.has_prefix(u, "from-") { return "grad-from" }
	if strings.has_prefix(u, "via-") { return "grad-via" }
	if strings.has_prefix(u, "to-") { return "grad-to" }
	// Rounded
	if strings.has_prefix(u, "rounded-") {
		return classify_rounded_util(u[8:], alloc)
	}
	// Border
	if strings.has_prefix(u, "border-") {
		return classify_border_util(u[7:], alloc)
	}
	// Ring
	if strings.has_prefix(u, "ring-offset-") {
		if is_ring_width_val(u[12:]) { return "ring-offset-w" }
		return "ring-offset-color"
	}
	if strings.has_prefix(u, "ring-") {
		if is_ring_width_val(u[5:]) { return "ring-w" }
		return "ring-color"
	}
	// Outline
	if strings.has_prefix(u, "outline-offset-") { return "outline-offset" }
	if strings.has_prefix(u, "outline-") {
		if is_ring_width_val(u[8:]) { return "outline-w" }
		return "outline-color"
	}
	// Shadow
	if strings.has_prefix(u, "shadow-") {
		if is_shadow_size_val(u[7:]) { return "shadow" }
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
overridden_groups :: proc(grp: string, out: ^[dynamic]string) {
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
slice_contains_str :: proc(list: []string, target: string) -> bool {
	for s in list {
		if s == target {
			return true
		}
	}
	return false
}

merge_class_strings :: proc(chunks: []string, alloc: mem.Allocator) -> string {
	tokens := make([dynamic]string, 0, 16, alloc)
	for chunk in chunks {
		if len(chunk) == 0 {
			continue
		}
		parts := split_whitespace(chunk, alloc)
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
		pt := parse_token(raw_tok, alloc)
		grp := classify_utility(pt.util, alloc)
		if len(grp) == 0 {
			if !slice_contains_str(seen_custom[:], raw_tok) {
				append(&seen_custom, raw_tok)
				append(&kept_rev, raw_tok)
			}
		} else {
			key := strings.concatenate({pt.scope, grp}, alloc)
			if !slice_contains_str(blocked[:], key) {
				append(&kept_rev, raw_tok)
				overridden_groups(grp, &og_buf)
				for og in og_buf {
					okey := strings.concatenate({pt.scope, og}, alloc)
					if !slice_contains_str(blocked[:], okey) {
						append(&blocked, okey)
					}
				}
			}
		}
	}
	// Reverse kept_rev
	m := len(kept_rev)
	for i := 0; i < m / 2; i += 1 {
		kept_rev[i], kept_rev[m - 1 - i] = kept_rev[m - 1 - i], kept_rev[i]
	}
	return strings.join(kept_rev[:], " ", alloc)
}

merge_two :: proc(a, b: string, alloc: mem.Allocator) -> string {
	if len(a) == 0 {
		return merge_class_strings({b}, alloc)
	}
	if len(b) == 0 {
		return merge_class_strings({a}, alloc)
	}
	return merge_class_strings({a, b}, alloc)
}

// ============================================================================
// Portable Native Subset Check (for --cfg ui=aether validation)
// ============================================================================

@(private = "file")
is_portable_state_mod :: proc(mod_name: string) -> bool {
	switch mod_name {
	case "hover", "focus", "focus-visible", "active", "disabled",
		"data-selected", "data-checked", "data-pressed", "data-hovered",
		"data-focused", "data-focus-visible", "data-disabled", "data-open",
		"data-closed", "data-starting-style", "data-ending-style",
		"data-highlighted", "data-invalid", "data-readonly", "data-loading",
		"aria-selected", "aria-checked", "aria-disabled", "aria-expanded",
		"aria-invalid", "aria-pressed":
		return true
	}
	// Custom data-* state modifiers are portable via defineState
	return strings.has_prefix(mod_name, "data-")
}

is_portable_native_token :: proc(raw_tok: string, alloc: mem.Allocator) -> bool {
	mods, _, u := split_mods_and_raw_base(raw_tok, alloc)
	for mod_name in mods {
		if !is_portable_state_mod(mod_name) {
			return false
		}
	}
	// Explicitly CSS-only utilities rejected on --cfg ui=aether unless wrapped in style.raw(...)
	if strings.has_prefix(u, "backdrop-") || strings.has_prefix(u, "mix-blend-") ||
		strings.has_prefix(u, "bg-gradient-") || strings.has_prefix(u, "bg-linear-") ||
		strings.has_prefix(u, "bg-radial-") || strings.has_prefix(u, "bg-[url(") ||
		strings.has_prefix(u, "grid-cols-") || strings.has_prefix(u, "grid-rows-") ||
		strings.has_prefix(u, "animate-") || strings.has_prefix(u, "columns-") ||
		strings.has_prefix(u, "float-") || strings.has_prefix(u, "clear-") ||
		strings.has_prefix(u, "filter") || strings.has_prefix(u, "blur") ||
		u == "prose" || u == "grid" || u == "inline-grid" || u == "table" ||
		u == "sr-only" {
		return false
	}
	// Check known portable groups
	grp := classify_utility(u, alloc)
	if len(grp) == 0 {
		return false
	}
	switch grp {
	case "display", "position", "flex-direction", "flex-wrap", "flex", "grow", "shrink",
		"align-items", "justify-content", "gap", "p", "px", "py", "pt", "pr", "pb", "pl",
		"m", "mx", "my", "mt", "mr", "mb", "ml", "size", "w", "h", "max-w", "min-w",
		"min-h", "max-h", "inset", "inset-x", "inset-y", "top", "right", "bottom", "left",
		"z", "overflow", "overflow-x", "overflow-y", "rounded", "rounded-t", "rounded-r",
		"rounded-b", "rounded-l", "rounded-tl", "rounded-tr", "rounded-br", "rounded-bl",
		"border-w", "border-style", "border-color", "ring-w", "ring-color", "ring-offset-w",
		"ring-offset-color", "outline-style", "bg-color", "text-color", "font-size",
		"font-weight", "font-family", "text-align", "text-overflow", "opacity", "shadow",
		"transition", "duration", "ease", "delay", "scale", "cursor", "pointer-events",
		"user-select":
		return true
	}
	return false
}

// ============================================================================
// Length & Millisecond Parsers (shared by policy & validator)
// ============================================================================

parse_px_value :: proc(raw: string) -> (f64, bool) {
	s := strings.trim_space(raw)
	if len(s) == 0 {
		return 0, false
	}
	if s == "0" {
		return 0, true
	}
	if strings.has_suffix(s, "px") {
		v, ok := strconv.parse_f64(strings.trim_space(s[:len(s) - 2]))
		return v, ok
	}
	if strings.has_suffix(s, "rem") {
		v, ok := strconv.parse_f64(strings.trim_space(s[:len(s) - 3]))
		return v * 16.0, ok
	}
	if strings.has_suffix(s, "em") {
		v, ok := strconv.parse_f64(strings.trim_space(s[:len(s) - 2]))
		return v * 16.0, ok
	}
	if strings.has_suffix(s, "pt") {
		v, ok := strconv.parse_f64(strings.trim_space(s[:len(s) - 2]))
		return v * (4.0 / 3.0), ok
	}
	if strings.has_suffix(s, "%") {
		v, ok := strconv.parse_f64(strings.trim_space(s[:len(s) - 1]))
		return v, ok
	}
	if strings.has_suffix(s, "vw") || strings.has_suffix(s, "vh") ||
		strings.has_suffix(s, "ch") || strings.has_suffix(s, "ex") {
		v, ok := strconv.parse_f64(strings.trim_space(s[:len(s) - 2]))
		return v, ok
	}
	return 0, false
}

parse_ms_value :: proc(raw: string) -> (f64, bool) {
	s := strings.trim_space(raw)
	if strings.has_suffix(s, "ms") {
		return strconv.parse_f64(strings.trim_space(s[:len(s) - 2]))
	}
	if strings.has_suffix(s, "s") {
		v, ok := strconv.parse_f64(strings.trim_space(s[:len(s) - 1]))
		return v * 1000.0, ok
	}
	return strconv.parse_f64(s)
}
