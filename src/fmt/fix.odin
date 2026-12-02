package exp_fmt

import "core:mem"
import "exp:ast"
import "exp:base"
import "exp:lexer"
import "exp:parser"

MAX_FIX_TOKENS :: u32(1024 * 1024)
MAX_FIX_EDITS  :: u32(256 * 1024)

@(private = "file")
Fix_Tok_Kind :: enum u8 {
	Ident,
	Number,
	String,
	LParen,
	RParen,
	LBracket,
	RBracket,
	LBrace,
	RBrace,
	Dot,
	Comma,
	Colon,
	Semicolon,
	Eq,
	Eq_Eq,
	Eq_Eq_Eq,
	Bang_Eq,
	Bang_Eq_Eq,
	Amp_Amp,
	Pipe_Pipe,
	Other,
}

@(private = "file")
Fix_Tok :: struct {
	kind:        Fix_Tok_Kind,
	line_start:  bool,
	start_bytes: u32,
	end_bytes:   u32,
}

@(private = "file")
Indexed_Edit :: struct {
	edit:     base.Text_Edit,
	orig_idx: u32,
}

@(private = "file")
Edit_Buf :: struct {
	allocator: mem.Allocator,
	items:     []base.Text_Edit,
	count:     u32,
}

@(private = "file")
Diag_Edit_Link :: struct {
	diag_idx:   u32,
	edit_start: u32,
	edit_end:   u32,
}

@(private = "file")
Link_Buf :: struct {
	allocator: mem.Allocator,
	items:     []Diag_Edit_Link,
	count:     u32,
}

@(private = "file")
Tok_Buf :: struct {
	allocator: mem.Allocator,
	items:     []Fix_Tok,
	count:     u32,
}

@(private = "file")
indexed_edit_less :: proc(a: Indexed_Edit, b: Indexed_Edit) -> bool {
	if a.edit.span.start_bytes != b.edit.span.start_bytes {
		return a.edit.span.start_bytes < b.edit.span.start_bytes
	}
	if a.edit.span.end_bytes != b.edit.span.end_bytes {
		return a.edit.span.end_bytes < b.edit.span.end_bytes
	}
	return a.orig_idx < b.orig_idx
}

@(private = "file")
sift_down_edits :: proc(items: []Indexed_Edit, start_in: int, end: int) {
	root := start_in
	for {
		child := root * 2 + 1
		if child >= end {
			break
		}
		swap_idx := root
		if indexed_edit_less(items[swap_idx], items[child]) {
			swap_idx = child
		}
		if child + 1 < end && indexed_edit_less(items[swap_idx], items[child + 1]) {
			swap_idx = child + 1
		}
		if swap_idx == root {
			break
		}
		items[root], items[swap_idx] = items[swap_idx], items[root]
		root = swap_idx
	}
}

@(private = "file")
heapsort_edits :: proc(items: []Indexed_Edit) {
	n := len(items)
	if n <= 1 {
		return
	}
	for start := (n - 2) / 2; start >= 0; start -= 1 {
		sift_down_edits(items, start, n)
	}
	for end := n - 1; end > 0; end -= 1 {
		items[0], items[end] = items[end], items[0]
		sift_down_edits(items, 0, end)
	}
}

@(private = "file")
dup_string_exact :: proc(text: string, alloc: mem.Allocator) -> (string, bool) {
	if len(text) == 0 {
		return "", true
	}
	raw, err := mem.alloc_bytes_non_zeroed(len(text), align_of(byte), alloc)
	if err != nil {
		return "", false
	}
	copy(raw, transmute([]byte)text)
	return string(raw), true
}

apply_text_edits :: proc(
	source: string,
	edits: []base.Text_Edit,
	alloc: mem.Allocator,
) -> (string, bool) {
	assert(alloc.procedure != nil)
	src_len, src_ok := base.int_to_u32(len(source))
	if !src_ok {
		return "", false
	}
	if len(edits) == 0 {
		return dup_string_exact(source, alloc)
	}
	sorted, s_err := make([]Indexed_Edit, len(edits), alloc)
	if s_err != nil {
		return "", false
	}
	defer delete(sorted, alloc)
	for edit, idx in edits {
		if edit.span.start_bytes > edit.span.end_bytes || edit.span.end_bytes > src_len {
			return "", false
		}
		sorted[idx] = Indexed_Edit{edit = edit, orig_idx = u32(idx)}
	}
	heapsort_edits(sorted)
	for i := 1; i < len(sorted); i += 1 {
		if sorted[i].edit.span.start_bytes < sorted[i - 1].edit.span.end_bytes {
			return "", false
		}
	}
	total_bytes, calc_ok := compute_edited_len_bytes(src_len, sorted)
	if !calc_ok {
		return "", false
	}
	if total_bytes == 0 {
		return "", true
	}
	out, out_err := mem.alloc_bytes_non_zeroed(int(total_bytes), align_of(byte), alloc)
	if out_err != nil {
		return "", false
	}
	write_edited_bytes(out, source, sorted)
	return string(out), true
}

@(private = "file")
compute_edited_len_bytes :: proc(src_len: u32, sorted: []Indexed_Edit) -> (u32, bool) {
	total: u32 = 0
	cursor: u32 = 0
	for item in sorted {
		e := item.edit
		gap := e.span.start_bytes - cursor
		rep_len, rep_ok := base.int_to_u32(len(e.replacement))
		if !rep_ok {
			return 0, false
		}
		t1, ok1 := base.checked_add_u32(total, gap)
		t2, ok2 := base.checked_add_u32(t1, rep_len)
		if !ok1 || !ok2 {
			return 0, false
		}
		total = t2
		cursor = e.span.end_bytes
	}
	tail := src_len - cursor
	return base.checked_add_u32(total, tail)
}

@(private = "file")
write_edited_bytes :: proc(out: []byte, source: string, sorted: []Indexed_Edit) {
	src_bytes := transmute([]byte)source
	dst_pos: u32 = 0
	src_pos: u32 = 0
	for item in sorted {
		e := item.edit
		if e.span.start_bytes > src_pos {
			gap := e.span.start_bytes - src_pos
			copy(out[dst_pos : dst_pos + gap], src_bytes[src_pos:e.span.start_bytes])
			dst_pos += gap
		}
		if len(e.replacement) > 0 {
			rep_len := u32(len(e.replacement))
			copy(out[dst_pos : dst_pos + rep_len], transmute([]byte)e.replacement)
			dst_pos += rep_len
		}
		src_pos = e.span.end_bytes
	}
	if int(src_pos) < len(src_bytes) {
		tail := u32(len(src_bytes)) - src_pos
		copy(out[dst_pos : dst_pos + tail], src_bytes[src_pos:])
	}
}

@(private = "file")
tok_buf_push :: proc(buf: ^Tok_Buf, tok: Fix_Tok) -> bool {
	if buf.count >= MAX_FIX_TOKENS {
		return false
	}
	if buf.count >= u32(len(buf.items)) {
		new_cap := max(u32(64), u32(len(buf.items)) * 2)
		new_cap = min(new_cap, MAX_FIX_TOKENS)
		fresh, err := make([]Fix_Tok, int(new_cap), buf.allocator)
		if err != nil {
			return false
		}
		if buf.count > 0 {
			copy(fresh[:buf.count], buf.items[:buf.count])
		}
		if len(buf.items) > 0 {
			delete(buf.items, buf.allocator)
		}
		buf.items = fresh
	}
	buf.items[buf.count] = tok
	buf.count += 1
	return true
}

@(private = "file")
edit_buf_push :: proc(buf: ^Edit_Buf, edit: base.Text_Edit) -> bool {
	if buf.count >= MAX_FIX_EDITS {
		return false
	}
	if buf.count >= u32(len(buf.items)) {
		new_cap := max(u32(32), u32(len(buf.items)) * 2)
		new_cap = min(new_cap, MAX_FIX_EDITS)
		fresh, err := make([]base.Text_Edit, int(new_cap), buf.allocator)
		if err != nil {
			return false
		}
		if buf.count > 0 {
			copy(fresh[:buf.count], buf.items[:buf.count])
		}
		if len(buf.items) > 0 {
			delete(buf.items, buf.allocator)
		}
		buf.items = fresh
	}
	buf.items[buf.count] = edit
	buf.count += 1
	return true
}

@(private = "file")
link_buf_push :: proc(buf: ^Link_Buf, link: Diag_Edit_Link) -> bool {
	if buf.count >= MAX_FIX_EDITS {
		return false
	}
	if buf.count >= u32(len(buf.items)) {
		new_cap := max(u32(32), u32(len(buf.items)) * 2)
		new_cap = min(new_cap, MAX_FIX_EDITS)
		fresh, err := make([]Diag_Edit_Link, int(new_cap), buf.allocator)
		if err != nil {
			return false
		}
		if buf.count > 0 {
			copy(fresh[:buf.count], buf.items[:buf.count])
		}
		if len(buf.items) > 0 {
			delete(buf.items, buf.allocator)
		}
		buf.items = fresh
	}
	buf.items[buf.count] = link
	buf.count += 1
	return true
}

@(private = "file")
Interp_Delim :: struct {
	brace_depth:   u16,
	paren_depth:   u16,
	bracket_depth: u16,
}

@(private = "file")
scan_string_part :: proc(
	src: string,
	n: u32,
	pos_in: u32,
	interp_stack: []Interp_Delim,
	interp_depth: ^u32,
) -> u32 {
	pos := pos_in
	for pos < n {
		ch := src[pos]
		if ch == '\\' {
			pos = min(pos + 2, n)
			continue
		}
		if ch == '"' {
			return pos + 1
		}
		if ch == '{' && !lexer.is_literal_lbrace(src, n, pos) {
			if interp_depth^ < u32(len(interp_stack)) {
				interp_stack[interp_depth^] = Interp_Delim{}
				interp_depth^ += 1
				return pos + 1
			}
		}
		pos += 1
	}
	return n
}

@(private = "file")
scan_fix_single_delim :: proc(ch: byte) -> (Fix_Tok_Kind, bool) {
	if ch == '(' {
		return .LParen, true
	}
	if ch == ')' {
		return .RParen, true
	}
	if ch == '[' {
		return .LBracket, true
	}
	if ch == ']' {
		return .RBracket, true
	}
	if ch == '{' {
		return .LBrace, true
	}
	if ch == '}' {
		return .RBrace, true
	}
	if ch == ',' {
		return .Comma, true
	}
	if ch == ':' {
		return .Colon, true
	}
	if ch == ';' {
		return .Semicolon, true
	}
	return .Other, false
}

@(private = "file")
scan_fix_punct :: proc(src: string, n: u32, start: u32) -> (Fix_Tok_Kind, u32) {
	ch := src[start]
	if delim_k, ok := scan_fix_single_delim(ch); ok {
		return delim_k, start + 1
	}
	next := src[start + 1] if start + 1 < n else byte(0)
	next2 := src[start + 2] if start + 2 < n else byte(0)
	if ch == '=' {
		if next == '=' && next2 == '=' {
			return .Eq_Eq_Eq, start + 3
		}
		if next == '=' {
			return .Eq_Eq, start + 2
		}
		if next == '>' {
			return .Other, start + 2
		}
		return .Eq, start + 1
	}
	if ch == '!' {
		if next == '=' && next2 == '=' {
			return .Bang_Eq_Eq, start + 3
		}
		if next == '=' {
			return .Bang_Eq, start + 2
		}
		return .Other, start + 1
	}
	if ch == '&' && next == '&' {
		return .Amp_Amp, start + 2
	}
	if ch == '|' && next == '|' {
		return .Pipe_Pipe, start + 2
	}
	if ch == '.' {
		if next == '.' {
			return .Other, start + (3 if (next2 == '.' || next2 == '=') else 2)
		}
		return .Dot, start + 1
	}
	if (ch == '<' || ch == '>') && (next == '=' || next == ch) {
		return .Other, start + (3 if (ch == '>' && next == '>' && next2 == '>') else 2)
	}
	if (ch == '+' || ch == '-' || ch == '*') && (next == '%' || next == '>' || next == '+') {
		return .Other, start + 2
	}
	return .Other, start + 1
}

@(private = "file")
skip_raw_string_end :: proc(source: string, n: u32, start: u32) -> u32 {
	pos := start + 3
	for pos < n {
		if source[pos] == '\'' && pos + 2 < n &&
		   source[pos + 1] == '\'' && source[pos + 2] == '\'' {
			return pos + 3
		}
		pos += 1
	}
	return n
}

@(private = "file")
update_interp_delims :: proc(
	source: string,
	n: u32,
	pos: u32,
	ch: byte,
	interp_stack: []Interp_Delim,
	interp_depth: ^u32,
	line_start: bool,
	buf: ^Tok_Buf,
) -> (u32, bool) {
	if interp_depth^ == 0 {
		return pos, false
	}
	top := &interp_stack[interp_depth^ - 1]
	if ch == '(' {
		top.paren_depth += 1
	} else if ch == ')' && top.paren_depth > 0 {
		top.paren_depth -= 1
	} else if ch == '[' {
		top.bracket_depth += 1
	} else if ch == ']' && top.bracket_depth > 0 {
		top.bracket_depth -= 1
	} else if ch == '{' {
		top.brace_depth += 1
	} else if ch == '}' {
		if top.brace_depth == 0 {
			interp_depth^ -= 1
			end := scan_string_part(source, n, pos + 1, interp_stack, interp_depth)
			_ = tok_buf_push(buf, Fix_Tok{.String, line_start, pos, end})
			return end, true
		}
		top.brace_depth -= 1
	} else if ch == ':' && top.brace_depth == 0 && top.paren_depth == 0 && top.bracket_depth == 0 {
		end := pos + 1
		for end < n && source[end] != '}' && source[end] != '\n' && source[end] != '"' {
			end += 1
		}
		_ = tok_buf_push(buf, Fix_Tok{.Other, line_start, pos, end})
		return end, true
	}
	return pos, false
}

@(private = "file")
scan_one_fix_token :: proc(
	source: string,
	n: u32,
	pos_in: u32,
	line_start: bool,
	interp_stack: []Interp_Delim,
	interp_depth: ^u32,
	buf: ^Tok_Buf,
) -> u32 {
	pos := pos_in
	ch := source[pos]
	if ch == '\'' && pos + 2 < n && source[pos + 1] == '\'' && source[pos + 2] == '\'' {
		end := skip_raw_string_end(source, n, pos)
		_ = tok_buf_push(buf, Fix_Tok{.String, line_start, pos, end})
		return end
	}
	if ch == '"' {
		end := scan_string_part(source, n, pos + 1, interp_stack, interp_depth)
		_ = tok_buf_push(buf, Fix_Tok{.String, line_start, pos, end})
		return end
	}
	if next_p, handled := update_interp_delims(
		source, n, pos, ch, interp_stack, interp_depth, line_start, buf,
	); handled {
		return next_p
	}
	if lexer.is_ascii_ident_start_lower(ch) || lexer.is_ascii_ident_start_upper(ch) {
		end := pos + 1
		for end < n && lexer.is_ascii_ident_continue(source[end]) {
			end += 1
		}
		_ = tok_buf_push(buf, Fix_Tok{.Ident, line_start, pos, end})
		return end
	}
	if lexer.is_ascii_digit(ch) {
		end := pos + 1
		for end < n && lexer.is_ascii_ident_continue(source[end]) {
			end += 1
		}
		_ = tok_buf_push(buf, Fix_Tok{.Number, line_start, pos, end})
		return end
	}
	kind, next_pos := scan_fix_punct(source, n, pos)
	_ = tok_buf_push(buf, Fix_Tok{kind, line_start, pos, next_pos})
	return next_pos
}

@(private = "file")
scan_fix_tokens :: proc(source: string, alloc: mem.Allocator) -> (Tok_Buf, bool) {
	buf := Tok_Buf{allocator = alloc}
	n, len_ok := base.int_to_u32(len(source))
	if !len_ok {
		return buf, false
	}
	pos: u32 = 0
	if n >= 2 && source[0] == '#' && source[1] == '!' {
		for pos < n && source[pos] != '\n' {
			pos += 1
		}
	}
	interp_stack: [32]Interp_Delim
	interp_depth: u32 = 0
	seen_nl := true
	for pos < n {
		ch := source[pos]
		if ch == ' ' || ch == '\t' || ch == '\r' {
			pos += 1
			continue
		}
		if ch == '\n' {
			seen_nl = true
			pos += 1
			continue
		}
		if ch == '-' && pos + 1 < n && source[pos + 1] == '-' {
			for pos < n && source[pos] != '\n' {
				pos += 1
			}
			continue
		}
		pos = scan_one_fix_token(source, n, pos, seen_nl, interp_stack[:], &interp_depth, &buf)
		seen_nl = false
	}
	return buf, true
}

@(private = "file")
tok_text :: proc(source: string, tok: Fix_Tok) -> string {
	return source[tok.start_bytes:tok.end_bytes]
}

@(private = "file")
is_word_char :: proc(ch: byte) -> bool {
	return lexer.is_ascii_ident_continue(ch)
}

@(private = "file")
word_op_replacement :: proc(source: string, start: u32, end: u32, is_and: bool) -> string {
	need_left := start > 0 && is_word_char(source[start - 1])
	need_right := int(end) < len(source) && is_word_char(source[end])
	if is_and {
		if need_left && need_right {
			return " and "
		}
		if need_left {
			return " and"
		}
		if need_right {
			return "and "
		}
		return "and"
	}
	if need_left && need_right {
		return " or "
	}
	if need_left {
		return " or"
	}
	if need_right {
		return "or "
	}
	return "or"
}

@(private = "file")
find_matching_delim :: proc(toks: []Fix_Tok, open_idx: int) -> (int, bool) {
	open_k := toks[open_idx].kind
	close_k := Fix_Tok_Kind.RParen
	if open_k == .LBracket {
		close_k = .RBracket
	} else if open_k == .LBrace {
		close_k = .RBrace
	}
	depth := 1
	for j := open_idx + 1; j < len(toks); j += 1 {
		if toks[j].kind == open_k {
			depth += 1
		} else if toks[j].kind == close_k {
			depth -= 1
			if depth == 0 {
				return j, true
			}
		}
	}
	return -1, false
}

@(private = "file")
is_stmt_start_context :: proc(source: string, toks: []Fix_Tok, i: int) -> bool {
	if i == 0 || toks[i].line_start {
		return true
	}
	prev := toks[i - 1]
	if prev.kind == .Semicolon {
		return true
	}
	if prev.kind == .Ident {
		pt := tok_text(source, prev)
		return pt == "then" || pt == "else" || pt == "do" || pt == "export"
	}
	return false
}

@(private = "file")
matches_js_binding_decl :: proc(toks: []Fix_Tok, i: int) -> bool {
	if i + 2 >= len(toks) || toks[i + 1].line_start {
		return false
	}
	nxt := toks[i + 1]
	if nxt.kind == .Ident {
		t2 := toks[i + 2]
		return !t2.line_start && (t2.kind == .Eq || t2.kind == .Colon)
	}
	if nxt.kind == .LParen || nxt.kind == .LBrace {
		close_idx, ok := find_matching_delim(toks, i + 1)
		if !ok || close_idx + 1 >= len(toks) {
			return false
		}
		after := toks[close_idx + 1]
		return !after.line_start && (after.kind == .Eq || after.kind == .Colon)
	}
	return false
}

@(private = "file")
is_await_operand_start :: proc(source: string, tok: Fix_Tok) -> bool {
	if tok.kind == .Number || tok.kind == .String || tok.kind == .LParen ||
	   tok.kind == .LBracket || tok.kind == .LBrace {
		return true
	}
	if tok.kind == .Other {
		txt := tok_text(source, tok)
		return txt == "~" || txt == "-"
	}
	if tok.kind != .Ident {
		return false
	}
	txt := tok_text(source, tok)
	if txt == "end" || txt == "then" || txt == "else" || txt == "with" || txt == "in" ||
	   txt == "and" || txt == "or" || txt == "fn" || txt == "type" || txt == "effect" ||
	   txt == "handler" || txt == "import" || txt == "export" || txt == "defer" ||
	   txt == "use" || txt == "break" || txt == "continue" || txt == "return" {
		return false
	}
	return true
}

@(private = "file")
is_decl_introducer :: proc(source: string, toks: []Fix_Tok, i: int) -> bool {
	if i <= 0 {
		return false
	}
	prev := toks[i - 1]
	if prev.kind == .Dot {
		return true
	}
	if prev.kind != .Ident {
		return false
	}
	pt := tok_text(source, prev)
	return pt == "fn" || pt == "function" || pt == "type" || pt == "effect" ||
		pt == "handler" || pt == "import" || pt == "for"
}

@(private = "file")
push_foreign_diag_edit :: proc(
	edits: ^Edit_Buf,
	links: ^Link_Buf,
	diags: ^base.Diag_List,
	edit: base.Text_Edit,
	diag_span: base.Byte_Span,
	msg: string,
) {
	start_idx := edits.count
	if !edit_buf_push(edits, edit) {
		return
	}
	if diags != nil {
		diag_idx := diags.count
		if base.push_diag(
			diags,
			base.Diagnostic{
				code     = .W0010_Foreign_Idiom_Rewrite,
				severity = .Warning,
				span     = diag_span,
				message  = msg,
			},
		) {
			_ = link_buf_push(links, Diag_Edit_Link{diag_idx, start_idx, edits.count})
		}
	}
}

@(private = "file")
try_match_effect_succeed :: proc(
	source: string,
	toks: []Fix_Tok,
	i: int,
	edits: ^Edit_Buf,
	links: ^Link_Buf,
	diags: ^base.Diag_List,
) -> bool {
	close_idx, ok := find_matching_delim(toks, i + 3)
	if !ok {
		return false
	}
	full_span := base.make_byte_span(toks[i].start_bytes, toks[close_idx].end_bytes)
	if close_idx == i + 4 {
		push_foreign_diag_edit(
			edits,
			links,
			diags,
			base.Text_Edit{span = full_span, replacement = "()"},
			full_span,
			"replace 'Effect.succeed()' with '()'",
		)
		return true
	}
	depth := 0
	for j := i + 4; j < close_idx; j += 1 {
		k := toks[j].kind
		if k == .LParen || k == .LBracket || k == .LBrace {
			depth += 1
		} else if k == .RParen || k == .RBracket || k == .RBrace {
			depth -= 1
		} else if depth == 0 && k == .Comma {
			return false
		}
	}
	start_idx := edits.count
	keep_parens := needs_succeed_parens(source, toks, i, close_idx)
	if keep_parens {
		del_span := base.make_byte_span(toks[i].start_bytes, toks[i + 3].start_bytes)
		_ = edit_buf_push(edits, base.Text_Edit{span = del_span, replacement = ""})
	} else {
		open_span := base.make_byte_span(toks[i].start_bytes, toks[i + 4].start_bytes)
		close_span := base.make_byte_span(toks[close_idx].start_bytes, toks[close_idx].end_bytes)
		_ = edit_buf_push(edits, base.Text_Edit{span = open_span, replacement = ""})
		_ = edit_buf_push(edits, base.Text_Edit{span = close_span, replacement = ""})
	}
	if diags != nil && edits.count > start_idx {
		diag_idx := diags.count
		if base.push_diag(
			diags,
			base.Diagnostic{
				code     = .W0010_Foreign_Idiom_Rewrite,
				severity = .Warning,
				span     = full_span,
				message  = "remove 'Effect.succeed(...)'; Exp values need no wrapper",
			},
		) {
			_ = link_buf_push(links, Diag_Edit_Link{diag_idx, start_idx, edits.count})
		}
	}
	return true
}

@(private = "file")
is_op_context_tok :: proc(source: string, tok: Fix_Tok, is_left: bool) -> bool {
	if tok.kind == .Other || tok.kind == .Dot || tok.kind == .Eq_Eq || tok.kind == .Eq_Eq_Eq ||
	   tok.kind == .Bang_Eq || tok.kind == .Bang_Eq_Eq || tok.kind == .Amp_Amp ||
	   tok.kind == .Pipe_Pipe {
		return true
	}
	if !is_left && (tok.kind == .LParen || tok.kind == .LBracket) {
		return true
	}
	if tok.kind == .Ident {
		t := tok_text(source, tok)
		if t == "and" || t == "or" {
			return true
		}
		if is_left && t == "not" {
			return true
		}
	}
	return false
}

@(private = "file")
needs_succeed_parens :: proc(source: string, toks: []Fix_Tok, i: int, close_idx: int) -> bool {
	if close_idx == i + 5 {
		return false
	}
	if i > 0 && !toks[i].line_start && is_op_context_tok(source, toks[i - 1], true) {
		return true
	}
	if close_idx + 1 < len(toks) && !toks[close_idx + 1].line_start &&
	   is_op_context_tok(source, toks[close_idx + 1], false) {
		return true
	}
	return false
}

@(private = "file")
scan_foreign_dotted_call :: proc(
	source: string,
	toks: []Fix_Tok,
	i: int,
	txt: string,
	edits: ^Edit_Buf,
	links: ^Link_Buf,
	diags: ^base.Diag_List,
) -> (int, bool) {
	if i + 3 >= len(toks) || toks[i + 1].kind != .Dot || toks[i + 2].kind != .Ident ||
	   toks[i + 3].kind != .LParen || toks[i + 3].line_start {
		return i + 1, false
	}
	tok := toks[i]
	op := tok_text(source, toks[i + 2])
	if txt == "Effect" && !is_decl_introducer(source, toks, i) {
		if op == "fail" {
			del := base.make_byte_span(tok.start_bytes, toks[i + 2].start_bytes)
			sp := base.make_byte_span(tok.start_bytes, toks[i + 2].end_bytes)
			push_foreign_diag_edit(
				edits, links, diags, base.Text_Edit{del, ""}, sp,
				"use 'fail(...)' instead of 'Effect.fail(...)'",
			)
			return i + 3, true
		}
		if op == "succeed" && try_match_effect_succeed(source, toks, i, edits, links, diags) {
			return i + 4, true
		}
	}
	if txt == "console" && op == "log" {
		sp := base.make_byte_span(tok.start_bytes, toks[i + 2].end_bytes)
		push_foreign_diag_edit(
			edits, links, diags, base.Text_Edit{sp, "print"}, sp,
			"use 'print(...)' instead of 'console.log(...)'",
		)
		return i + 3, true
	}
	return i + 1, false
}

@(private = "file")
scan_foreign_ident :: proc(
	source: string,
	toks: []Fix_Tok,
	i: int,
	edits: ^Edit_Buf,
	links: ^Link_Buf,
	diags: ^base.Diag_List,
) -> int {
	if i > 0 && toks[i - 1].kind == .Dot {
		return i + 1
	}
	tok := toks[i]
	txt := tok_text(source, tok)
	if (txt == "const" || txt == "let" || txt == "var") &&
	   is_stmt_start_context(source, toks, i) && matches_js_binding_decl(toks, i) {
		del := base.make_byte_span(tok.start_bytes, toks[i + 1].start_bytes)
		push_foreign_diag_edit(
			edits, links, diags, base.Text_Edit{del, ""}, del,
			"remove JS binding keyword; Exp declares locals with '='",
		)
		return i + 1
	}
	if txt == "function" && i + 2 < len(toks) && !toks[i + 1].line_start &&
	   toks[i + 1].kind == .Ident &&
	   (toks[i + 2].kind == .LParen || toks[i + 2].kind == .Dot || toks[i + 2].kind == .Other) {
		sp := base.make_byte_span(tok.start_bytes, tok.end_bytes)
		push_foreign_diag_edit(
			edits, links, diags, base.Text_Edit{sp, "fn"}, sp,
			"use 'fn' instead of 'function'",
		)
		return i + 1
	}
	if txt == "async" && i + 1 < len(toks) && !toks[i + 1].line_start &&
	   toks[i + 1].kind == .Ident {
		nt := tok_text(source, toks[i + 1])
		if nt == "fn" || nt == "function" {
			del := base.make_byte_span(tok.start_bytes, toks[i + 1].start_bytes)
			push_foreign_diag_edit(
				edits, links, diags, base.Text_Edit{del, ""}, del,
				"remove 'async'; Exp concurrency is colorless",
			)
			return i + 1
		}
	}
	if txt == "await" && !is_decl_introducer(source, toks, i) && i + 1 < len(toks) &&
	   !toks[i + 1].line_start && is_await_operand_start(source, toks[i + 1]) &&
	   !(toks[i + 1].kind == .LParen && toks[i + 1].start_bytes == tok.end_bytes) {
		del := base.make_byte_span(tok.start_bytes, toks[i + 1].start_bytes)
		push_foreign_diag_edit(
			edits, links, diags, base.Text_Edit{del, ""}, del,
			"remove 'await'; Exp concurrency is colorless",
		)
		return i + 1
	}
	if txt == "Effect" || txt == "console" {
		next_i, _ := scan_foreign_dotted_call(source, toks, i, txt, edits, links, diags)
		return next_i
	}
	return i + 1
}

@(private = "file")
is_record_shorthand_at :: proc(toks: []Fix_Tok, start_bytes: u32) -> bool {
	lo := 0
	hi := len(toks)
	for lo < hi {
		mid := lo + (hi - lo) / 2
		if toks[mid].start_bytes < start_bytes {
			lo = mid + 1
		} else {
			hi = mid
		}
	}
	if lo >= len(toks) || toks[lo].start_bytes != start_bytes {
		return false
	}
	if lo == 0 || lo + 1 >= len(toks) {
		return false
	}
	prev_k := toks[lo - 1].kind
	next_k := toks[lo + 1].kind
	if (prev_k != .LBrace && prev_k != .Comma) || (next_k != .RBrace && next_k != .Comma) {
		return false
	}
	brace_depth := 0
	for j := lo - 1; j >= 0; j -= 1 {
		k := toks[j].kind
		if k == .RBrace || k == .RParen || k == .RBracket {
			brace_depth += 1
		} else if k == .LBrace {
			if brace_depth == 0 {
				return true
			}
			brace_depth -= 1
		} else if k == .LParen || k == .LBracket {
			if brace_depth == 0 {
				return false
			}
			brace_depth -= 1
		}
	}
	return false
}

@(private = "file")
edit_overlaps_existing :: proc(edits: []base.Text_Edit, cand: base.Byte_Span) -> bool {
	for e in edits {
		if cand.start_bytes < e.span.end_bytes && e.span.start_bytes < cand.end_bytes {
			return true
		}
		if cand.start_bytes == cand.end_bytes &&
		   e.span.start_bytes <= cand.start_bytes && cand.start_bytes < e.span.end_bytes {
			return true
		}
	}
	return false
}

@(private = "file")
collect_unused_var_edits :: proc(
	source: string,
	toks: []Fix_Tok,
	diags: ^base.Diag_List,
	initial_count: u32,
	edits: ^Edit_Buf,
	links: ^Link_Buf,
) {
	if diags == nil || initial_count == 0 {
		return
	}
	src_len := u32(len(source))
	for idx := u32(0); idx < initial_count; idx += 1 {
		d := diags.items[idx]
		if d.code != .E0035_Unused_Variable {
			continue
		}
		if d.span.start_bytes >= d.span.end_bytes || d.span.end_bytes > src_len {
			continue
		}
		ident := source[d.span.start_bytes:d.span.end_bytes]
		if len(ident) == 0 || ident[0] < 'a' || ident[0] > 'z' {
			continue
		}
		if is_record_shorthand_at(toks, d.span.start_bytes) {
			continue
		}
		ins := base.make_byte_span(d.span.start_bytes, d.span.start_bytes)
		if edit_overlaps_existing(edits.items[:edits.count], ins) {
			continue
		}
		start_idx := edits.count
		if edit_buf_push(edits, base.Text_Edit{span = ins, replacement = "_"}) {
			_ = link_buf_push(links, Diag_Edit_Link{idx, start_idx, edits.count})
		}
	}
}

@(private = "file")
scan_foreign_tokens_loop :: proc(
	source: string,
	toks: []Fix_Tok,
	edits: ^Edit_Buf,
	links: ^Link_Buf,
	diags: ^base.Diag_List,
) {
	i := 0
	for i < len(toks) {
		tok := toks[i]
		sp := base.make_byte_span(tok.start_bytes, tok.end_bytes)
		if tok.kind == .Eq_Eq_Eq {
			push_foreign_diag_edit(
				edits, links, diags, base.Text_Edit{sp, "=="}, sp,
				"use '==' instead of '==='",
			)
			i += 1
		} else if tok.kind == .Bang_Eq_Eq {
			push_foreign_diag_edit(
				edits, links, diags, base.Text_Edit{sp, "!="}, sp,
				"use '!=' instead of '!=='",
			)
			i += 1
		} else if tok.kind == .Amp_Amp {
			rep := word_op_replacement(source, tok.start_bytes, tok.end_bytes, true)
			push_foreign_diag_edit(
				edits, links, diags, base.Text_Edit{sp, rep}, sp,
				"use 'and' instead of '&&'",
			)
			i += 1
		} else if tok.kind == .Pipe_Pipe {
			rep := word_op_replacement(source, tok.start_bytes, tok.end_bytes, false)
			push_foreign_diag_edit(
				edits, links, diags, base.Text_Edit{sp, rep}, sp,
				"use 'or' instead of '||'",
			)
			i += 1
		} else if tok.kind == .Semicolon {
			push_foreign_diag_edit(
				edits, links, diags, base.Text_Edit{sp, ""}, sp,
				"remove unnecessary semicolon",
			)
			i += 1
		} else if tok.kind == .Ident {
			i = scan_foreign_ident(source, toks, i, edits, links, diags)
		} else {
			i += 1
		}
	}
}

@(private = "file")
Legacy_Block_Kind :: enum u8 {
	Other,
	Handler_Decl,
	Handle_Body,
	Handle_With,
}

@(private = "file")
scan_fix_paren_end :: proc(toks: []Fix_Tok, lparen_idx: int) -> (int, bool) {
	if lparen_idx >= len(toks) || toks[lparen_idx].kind != .LParen {
		return lparen_idx, false
	}
	depth := 1
	j := lparen_idx + 1
	for j < len(toks) && depth > 0 {
		k := toks[j].kind
		if k == .LParen || k == .LBracket || k == .LBrace {
			depth += 1
		} else if k == .RParen || k == .RBracket || k == .RBrace {
			depth -= 1
		}
		j += 1
	}
	return j - 1, depth == 0
}

@(private = "file")
is_fix_block_opener :: proc(source: string, toks: []Fix_Tok, i: int) -> bool {
	if toks[i].kind != .Ident {
		return false
	}
	if i > 0 && toks[i - 1].kind == .Dot {
		return false
	}
	if i + 1 < len(toks) && toks[i + 1].kind == .Other && tok_text(source, toks[i + 1]) == ":" {
		return false
	}
	txt := tok_text(source, toks[i])
	if txt == "if" || txt == "match" || txt == "do" || txt == "for" || txt == "while" ||
	   txt == "loop" || txt == "fn" || txt == "effect" || txt == "handler" ||
	   txt == "struct" || txt == "enum" || txt == "trait" {
		return true
	}
	if txt == "handle" {
		if i > 0 && toks[i - 1].kind == .Ident && tok_text(source, toks[i - 1]) == "use" {
			return i + 1 < len(toks) && toks[i + 1].line_start
		}
		return true
	}
	return false
}

@(private = "file")
find_matching_clause_end :: proc(source: string, toks: []Fix_Tok, start: int) -> (int, bool) {
	depth := 1
	j := start
	for j < len(toks) && depth > 0 {
		if toks[j].kind == .Ident {
			t := tok_text(source, toks[j])
			if t == "end" {
				depth -= 1
				if depth == 0 {
					return j, true
				}
			} else if t == "if" && j > start && !toks[j].line_start &&
			          toks[j - 1].kind == .Ident && tok_text(source, toks[j - 1]) == "else" {
			} else if is_fix_block_opener(source, toks, j) {
				depth += 1
			}
		}
		j += 1
	}
	return -1, false
}

@(private = "file")
try_rewrite_legacy_inline_clause :: proc(
	source: string,
	toks: []Fix_Tok,
	i: int,
	edits: ^Edit_Buf,
	links: ^Link_Buf,
	diags: ^base.Diag_List,
) -> (int, bool) {
	if i + 2 >= len(toks) || toks[i + 1].kind != .Ident {
		return i, false
	}
	head := tok_text(source, toks[i + 1])
	is_fail := false
	lp := -1
	if head == "value" && toks[i + 2].kind == .LParen {
		lp = i + 2
	} else if len(head) > 0 && head[0] >= 'A' && head[0] <= 'Z' &&
	          i + 4 < len(toks) && toks[i + 2].kind == .Dot &&
	          toks[i + 3].kind == .Ident && toks[i + 4].kind == .LParen {
		op := tok_text(source, toks[i + 3])
		is_fail = head == "Fail" && op == "raise"
		lp = i + 4
	}
	if lp < 0 {
		return i, false
	}
	rp, ok := scan_fix_paren_end(toks, lp)
	if !ok {
		return i, false
	}
	hdr_end_idx := rp
	if hdr_end_idx + 2 < len(toks) && !toks[hdr_end_idx + 1].line_start &&
	   toks[hdr_end_idx + 1].kind == .Ident && tok_text(source, toks[hdr_end_idx + 1]) == "with" &&
	   toks[hdr_end_idx + 2].kind == .Ident {
		hdr_end_idx += 2
	}
	end_i, end_ok := find_matching_clause_end(source, toks, hdr_end_idx + 1)
	if !end_ok {
		return i, false
	}
	head_sp := base.make_byte_span(toks[i].start_bytes, toks[i + 1].start_bytes)
	head_rep := ""
	if is_fail {
		head_sp = base.make_byte_span(toks[i].start_bytes, toks[lp].start_bytes)
		head_rep = "fail"
	}
	arrow_pos := toks[hdr_end_idx].end_bytes
	arrow_sp := base.make_byte_span(arrow_pos, arrow_pos)
	end_start := toks[end_i].start_bytes
	if !toks[end_i].line_start && end_start > 0 && source[end_start - 1] == ' ' {
		end_start -= 1
	}
	end_sp := base.make_byte_span(end_start, toks[end_i].end_bytes)
	if edit_overlaps_existing(edits.items[:edits.count], head_sp) ||
	   edit_overlaps_existing(edits.items[:edits.count], arrow_sp) ||
	   edit_overlaps_existing(edits.items[:edits.count], end_sp) {
		return i, false
	}
	push_foreign_diag_edit(
		edits, links, diags, base.Text_Edit{head_sp, head_rep}, head_sp,
		"use inline '=>' clause syntax instead of 'fn ... end'",
	)
	_ = edit_buf_push(edits, base.Text_Edit{arrow_sp, " =>"})
	_ = edit_buf_push(edits, base.Text_Edit{end_sp, ""})
	return hdr_end_idx + 1, true
}

@(private = "file")
try_rewrite_legacy_single_line_handle :: proc(
	source: string,
	toks: []Fix_Tok,
	with_i: int,
	edits: ^Edit_Buf,
	links: ^Link_Buf,
	diags: ^base.Diag_List,
) {
	depth := 0
	has_comma := false
	end_i := -1
	for j := with_i + 1; j < len(toks); j += 1 {
		if toks[j].line_start {
			break
		}
		k := toks[j].kind
		if k == .LParen || k == .LBracket || k == .LBrace {
			depth += 1
		} else if k == .RParen || k == .RBracket || k == .RBrace {
			if depth == 0 {
				break
			}
			depth -= 1
		} else if depth == 0 {
			if k == .Comma {
				has_comma = true
			} else if k == .Ident && tok_text(source, toks[j]) == "end" {
				end_i = j
				break
			}
		}
	}
	if end_i < 0 {
		return
	}
	if has_comma {
		pos := toks[with_i].end_bytes
		sp := base.make_byte_span(pos, pos)
		if !edit_overlaps_existing(edits.items[:edits.count], sp) {
			push_foreign_diag_edit(
				edits, links, diags, base.Text_Edit{sp, "\n"}, sp,
				"multi-handler 'handle ... with' uses a multi-line block",
			)
		}
		return
	}
	end_start := toks[end_i].start_bytes
	if end_start > 0 && source[end_start - 1] == ' ' {
		end_start -= 1
	}
	sp := base.make_byte_span(end_start, toks[end_i].end_bytes)
	if !edit_overlaps_existing(edits.items[:edits.count], sp) {
		push_foreign_diag_edit(
			edits, links, diags, base.Text_Edit{sp, ""}, sp,
			"single-line 'handle ... with' does not use 'end'",
		)
	}
}

@(private = "file")
collect_legacy_handle_edits :: proc(
	source: string,
	toks: []Fix_Tok,
	edits: ^Edit_Buf,
	links: ^Link_Buf,
	diags: ^base.Diag_List,
) {
	stack: [128]Legacy_Block_Kind
	sp := 0
	for i := 0; i < len(toks); i += 1 {
		if toks[i].kind != .Ident {
			continue
		}
		txt := tok_text(source, toks[i])
		if txt == "fn" && sp > 0 && stack[sp - 1] == .Handle_With {
			if next_i, ok := try_rewrite_legacy_inline_clause(source, toks, i, edits, links, diags); ok {
				if sp < len(stack) {
					stack[sp] = .Other
					sp += 1
				}
				i = next_i - 1
				continue
			}
		}
		if txt == "handle" {
			is_use := i > 0 && toks[i - 1].kind == .Ident && tok_text(source, toks[i - 1]) == "use"
			if is_use {
				if i + 1 < len(toks) && toks[i + 1].line_start && sp < len(stack) {
					stack[sp] = .Handle_With
					sp += 1
				}
			} else if sp < len(stack) {
				stack[sp] = .Handle_Body
				sp += 1
			}
		} else if txt == "with" && sp > 0 && stack[sp - 1] == .Handle_Body {
			if i + 1 < len(toks) && toks[i + 1].line_start {
				stack[sp - 1] = .Handle_With
			} else {
				try_rewrite_legacy_single_line_handle(source, toks, i, edits, links, diags)
				sp -= 1
			}
		} else if txt == "handler" && sp < len(stack) {
			stack[sp] = .Handler_Decl
			sp += 1
		} else if txt == "end" {
			if sp > 0 {
				sp -= 1
			}
		} else if txt == "if" && i > 0 && !toks[i].line_start &&
		          toks[i - 1].kind == .Ident && tok_text(source, toks[i - 1]) == "else" {
		} else if is_fix_block_opener(source, toks, i) && sp < len(stack) {
			stack[sp] = .Other
			sp += 1
		}
	}
}

@(private = "file")
skip_fix_type_params :: proc(source: string, toks: []Fix_Tok, start: int) -> int {
	j := start
	if j >= len(toks) || toks[j].line_start || tok_text(source, toks[j]) != "<" {
		return j
	}
	depth := 1
	j += 1
	for j < len(toks) && depth > 0 && !toks[j].line_start {
		t := tok_text(source, toks[j])
		if t == "<" {
			depth += 1
		} else if t == ">" {
			depth -= 1
		}
		j += 1
	}
	return j
}

@(private = "file")
find_legacy_type_end :: proc(source: string, toks: []Fix_Tok, start: int) -> (int, bool) {
	depth := 1
	j := start
	for j < len(toks) && depth > 0 {
		if toks[j].kind == .Ident {
			t := tok_text(source, toks[j])
			if t == "end" {
				depth -= 1
				if depth == 0 {
					return j, true
				}
			} else if t == "fn" && depth == 1 && toks[j].line_start {
			} else if t == "if" && j > start && !toks[j].line_start &&
			          toks[j - 1].kind == .Ident && tok_text(source, toks[j - 1]) == "else" {
			} else if is_fix_block_opener(source, toks, j) {
				depth += 1
			}
		}
		j += 1
	}
	return -1, false
}

@(private = "file")
has_preceding_extern_attr :: proc(source: string, toks: []Fix_Tok, i: int) -> bool {
	j := i - 1
	if j >= 0 && toks[j].kind == .Ident && tok_text(source, toks[j]) == "export" {
		j -= 1
	}
	if j < 0 || toks[j].kind != .RParen {
		return false
	}
	depth := 0
	for k := j; k >= 0; k -= 1 {
		if toks[k].kind == .RParen {
			depth += 1
		} else if toks[k].kind == .LParen {
			depth -= 1
			if depth == 0 {
				return k >= 2 && toks[k - 1].kind == .Ident &&
					tok_text(source, toks[k - 1]) == "extern" &&
					tok_text(source, toks[k - 2]) == "#"
			}
		}
	}
	return false
}

@(private = "file")
try_rewrite_legacy_type_decl :: proc(
	source: string,
	toks: []Fix_Tok,
	i: int,
	edits: ^Edit_Buf,
	links: ^Link_Buf,
	diags: ^base.Diag_List,
) -> int {
	if has_preceding_extern_attr(source, toks, i) {
		return i + 1
	}
	if i + 2 >= len(toks) || toks[i + 1].line_start || toks[i + 1].kind != .Ident {
		return i + 1
	}
	name := tok_text(source, toks[i + 1])
	if len(name) == 0 || name[0] < 'A' || name[0] > 'Z' {
		return i + 1
	}
	after_hdr := skip_fix_type_params(source, toks, i + 2)
	if after_hdr >= len(toks) || !toks[after_hdr].line_start {
		return i + 1
	}
	end_i, end_ok := find_legacy_type_end(source, toks, after_hdr)
	if !end_ok || after_hdr >= end_i || toks[after_hdr].kind != .Ident {
		return i + 1
	}
	first := tok_text(source, toks[after_hdr])
	kw_sp := base.make_byte_span(toks[i].start_bytes, toks[i].end_bytes)
	if first == "fn" {
		if !edit_overlaps_existing(edits.items[:edits.count], kw_sp) {
			push_foreign_diag_edit(
				edits, links, diags, base.Text_Edit{kw_sp, "trait"}, kw_sp,
				"use 'trait' instead of 'type ... end' for traits",
			)
		}
		return end_i + 1
	}
	if len(first) > 0 && first[0] >= 'A' && first[0] <= 'Z' {
		if !edit_overlaps_existing(edits.items[:edits.count], kw_sp) {
			push_foreign_diag_edit(
				edits, links, diags, base.Text_Edit{kw_sp, "enum"}, kw_sp,
				"use 'enum' instead of 'type ... end' for variants",
			)
		}
		return end_i + 1
	}
	if after_hdr + 1 < end_i && toks[after_hdr + 1].kind == .Colon {
		ins_pos := toks[after_hdr - 1].end_bytes
		ins_sp := base.make_byte_span(ins_pos, ins_pos)
		end_sp := base.make_byte_span(toks[end_i].start_bytes, toks[end_i].end_bytes)
		if !edit_overlaps_existing(edits.items[:edits.count], ins_sp) &&
		   !edit_overlaps_existing(edits.items[:edits.count], end_sp) {
			push_foreign_diag_edit(
				edits, links, diags, base.Text_Edit{ins_sp, " = {"}, ins_sp,
				"use 'type Name = { ... }' instead of 'type ... end' for structural records",
			)
			_ = edit_buf_push(edits, base.Text_Edit{end_sp, "}"})
		}
		return end_i + 1
	}
	return i + 1
}

@(private = "file")
collect_legacy_type_edits :: proc(
	source: string,
	toks: []Fix_Tok,
	edits: ^Edit_Buf,
	links: ^Link_Buf,
	diags: ^base.Diag_List,
) {
	i := 0
	for i < len(toks) {
		if toks[i].kind != .Ident || tok_text(source, toks[i]) != "type" {
			i += 1
			continue
		}
		at_decl := toks[i].line_start ||
			(i > 0 && toks[i - 1].line_start && toks[i - 1].kind == .Ident &&
			tok_text(source, toks[i - 1]) == "export")
		if !at_decl {
			i += 1
			continue
		}
		i = try_rewrite_legacy_type_decl(source, toks, i, edits, links, diags)
	}
}

collect_foreign_idiom_edits :: proc(
	source: string,
	diags: ^base.Diag_List,
	alloc: mem.Allocator,
) -> []base.Text_Edit {
	assert(alloc.procedure != nil)
	tok_buf, scan_ok := scan_fix_tokens(source, alloc)
	defer if len(tok_buf.items) > 0 {
		delete(tok_buf.items, alloc)
	}
	if !scan_ok {
		return nil
	}
	toks := tok_buf.items[:tok_buf.count]
	initial_diag_count := diags.count if diags != nil else u32(0)
	edits := Edit_Buf{allocator = alloc}
	defer if len(edits.items) > 0 {
		delete(edits.items, alloc)
	}
	links := Link_Buf{allocator = alloc}
	defer if len(links.items) > 0 {
		delete(links.items, alloc)
	}
	scan_foreign_tokens_loop(source, toks, &edits, &links, diags)
	collect_legacy_handle_edits(source, toks, &edits, &links, diags)
	collect_legacy_type_edits(source, toks, &edits, &links, diags)
	collect_unused_var_edits(source, toks, diags, initial_diag_count, &edits, &links)
	if edits.count == 0 {
		return nil
	}
	result, err := make([]base.Text_Edit, int(edits.count), alloc)
	if err != nil {
		return nil
	}
	copy(result, edits.items[:edits.count])
	if diags != nil {
		for lk in links.items[:links.count] {
			if lk.diag_idx < diags.count && lk.edit_end <= u32(len(result)) {
				diags.items[lk.diag_idx].edits = result[lk.edit_start:lk.edit_end]
			}
		}
	}
	return result
}

@(private = "file")
source_parses_cleanly :: proc(source: string, scratch_alloc: mem.Allocator) -> bool {
	src_len, len_ok := base.int_to_u32(len(source))
	if !len_ok {
		return false
	}
	ast_mod: ast.Ast_Module
	if err := ast.ast_module_init(&ast_mod, src_len, false); err != nil {
		return false
	}
	defer ast.ast_module_destroy(&ast_mod)
	interner: lexer.Local_Interner
	lexer.local_interner_init(&interner, scratch_alloc)
	defer lexer.local_interner_destroy(&interner)
	str_buf: base.Byte_Builder
	base.builder_init(&str_buf, scratch_alloc)
	defer base.builder_destroy(&str_buf)
	diags: base.Diag_List
	base.diag_list_init(&diags, scratch_alloc)
	defer base.diag_list_destroy(&diags)
	ok := parser.parse_module(
		source, &ast_mod, &interner, &str_buf, &diags, nil, scratch_alloc, false,
	)
	return ok && !base.has_errors(&diags)
}

@(private = "file")
merge_edits :: proc(
	extra_edits: []base.Text_Edit,
	foreign_edits: []base.Text_Edit,
	scratch_alloc: mem.Allocator,
) -> ([]base.Text_Edit, bool) {
	total_cap := len(extra_edits) + len(foreign_edits)
	if total_cap == 0 {
		return nil, true
	}
	merged, err := make([]base.Text_Edit, total_cap, scratch_alloc)
	if err != nil {
		return nil, false
	}
	count := 0
	for e in extra_edits {
		merged[count] = e
		count += 1
	}
	for fe in foreign_edits {
		if !edit_overlaps_existing(merged[:count], fe.span) {
			merged[count] = fe
			count += 1
		}
	}
	if count == total_cap {
		return merged, true
	}
	trimmed, t_err := make([]base.Text_Edit, count, scratch_alloc)
	if t_err != nil {
		delete(merged, scratch_alloc)
		return nil, false
	}
	copy(trimmed, merged[:count])
	delete(merged, scratch_alloc)
	return trimmed, true
}

fix_source :: proc(
	source: string,
	extra_edits: []base.Text_Edit,
	alloc: mem.Allocator,
	scratch_alloc: mem.Allocator,
) -> (fixed: string, changed: bool, ok: bool) {
	assert(alloc.procedure != nil)
	assert(scratch_alloc.procedure != nil)
	was_valid := source_parses_cleanly(source, scratch_alloc)
	foreign_edits := collect_foreign_idiom_edits(source, nil, scratch_alloc)
	defer if len(foreign_edits) > 0 {
		delete(foreign_edits, scratch_alloc)
	}
	merged, m_ok := merge_edits(extra_edits, foreign_edits, scratch_alloc)
	if !m_ok {
		return "", false, false
	}
	defer if len(merged) > 0 {
		delete(merged, scratch_alloc)
	}
	candidate := source
	edited_scratch := ""
	if len(merged) > 0 {
		var_edited, edit_ok := apply_text_edits(source, merged, scratch_alloc)
		if !edit_ok {
			return "", false, false
		}
		edited_scratch = var_edited
		candidate = edited_scratch
	}
	defer if len(edited_scratch) > 0 {
		delete(edited_scratch, scratch_alloc)
	}
	formatted, fmt_ok := format_source(candidate, alloc, scratch_alloc)
	if fmt_ok {
		return formatted, formatted != source, true
	}
	if was_valid {
		return "", false, false
	}
	if len(merged) == 0 {
		return "", false, false
	}
	copied, cp_ok := dup_string_exact(candidate, alloc)
	if !cp_ok {
		return "", false, false
	}
	return copied, copied != source, true
}
