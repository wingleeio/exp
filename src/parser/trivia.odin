package parser

import "exp:ast"
import "exp:base"
import "exp:lexer"

@(private = "file")
map_trivia_kind :: proc(kind: lexer.Trivia_Kind) -> ast.Trivia_Kind {
	switch kind {
	case .Line_Comment:
		return .Line_Comment
	case .Doc_Comment:
		return .Doc_Comment
	case .Shebang:
		return .Shebang
	case .Blank_Line:
		return .Blank_Line
	}
	unreachable()
}

@(private = "file")
has_newline_between :: proc(source: string, start_bytes: u32, end_bytes: u32) -> bool {
	if end_bytes <= start_bytes {
		return false
	}
	limit := min(end_bytes, u32(len(source)))
	for i := start_bytes; i < limit; i += 1 {
		if source[i] == '\n' {
			return true
		}
	}
	return false
}

@(private = "file")
only_whitespace_between :: proc(source: string, start_bytes: u32, end_bytes: u32) -> bool {
	if end_bytes <= start_bytes {
		return true
	}
	limit := min(end_bytes, u32(len(source)))
	for i := start_bytes; i < limit; i += 1 {
		ch := source[i]
		if ch != ' ' && ch != '\t' && ch != '\r' && ch != '\n' {
			return false
		}
	}
	return true
}

@(private = "file")
find_first_trivia_at_or_after :: proc(entries: []ast.Trivia_Entry, offset_bytes: u32) -> int {
	lo := 0
	hi := len(entries)
	for lo < hi {
		mid := lo + (hi - lo) / 2
		if entries[mid].span.start_bytes < offset_bytes {
			lo = mid + 1
		} else {
			hi = mid
		}
	}
	return lo
}

@(private = "file")
find_last_trivia_ending_before :: proc(entries: []ast.Trivia_Entry, offset_bytes: u32) -> int {
	lo := 0
	hi := len(entries)
	for lo < hi {
		mid := lo + (hi - lo) / 2
		if entries[mid].span.end_bytes <= offset_bytes {
			lo = mid + 1
		} else {
			hi = mid
		}
	}
	return lo - 1
}

@(private = "file")
attach_node_to_trivia :: proc(
	p: ^Parser,
	entries: []ast.Trivia_Entry,
	id: base.Node_Id,
	root: base.Node_Id,
) {
	sp := ast.ast_get_span(p.ast_mod, id)
	j := find_first_trivia_at_or_after(entries, sp.end_bytes)
	if j < len(entries) && entries[j].kind == .Line_Comment {
		if !has_newline_between(p.lx.source, sp.end_bytes, entries[j].span.start_bytes) {
			if entries[j].attach != .Trailing {
				entries[j].attach = .Trailing
				entries[j].owner_node = id
			} else {
				cur_sp := ast.ast_get_span(p.ast_mod, entries[j].owner_node)
				if sp.end_bytes > cur_sp.end_bytes ||
				   (sp.end_bytes == cur_sp.end_bytes && u32(id) < u32(entries[j].owner_node)) {
					entries[j].owner_node = id
				}
			}
		}
	}
	k := find_last_trivia_ending_before(entries, sp.start_bytes)
	if k >= 0 && entries[k].kind != .Shebang && entries[k].attach != .Trailing {
		if only_whitespace_between(p.lx.source, entries[k].span.end_bytes, sp.start_bytes) {
			if entries[k].attach != .Leading {
				entries[k].attach = .Leading
				entries[k].owner_node = id
			} else {
				cur_sp := ast.ast_get_span(p.ast_mod, entries[k].owner_node)
				if sp.start_bytes < cur_sp.start_bytes ||
				   (sp.start_bytes == cur_sp.start_bytes && u32(id) > u32(entries[k].owner_node)) {
					entries[k].owner_node = id
				}
			}
		}
	}
	_ = root
}

attach_trivia_to_ast :: proc(p: ^Parser) {
	raw_trivia := lexer.lexer_get_trivia(&p.lx)
	if len(raw_trivia) == 0 {
		return
	}
	root := p.ast_mod.root
	for tr in raw_trivia {
		kind := map_trivia_kind(tr.kind)
		attach := ast.Trivia_Attach.Leading if kind == .Shebang else ast.Trivia_Attach.Dangling
		_, ok := ast.ast_push_trivia(
			p.ast_mod,
			ast.Trivia_Entry{
				kind       = kind,
				attach     = attach,
				owner_node = root,
				span       = tr.span,
			},
		)
		if !ok {
			break
		}
	}
	entries := ast.ast_get_trivia(p.ast_mod)
	if len(entries) == 0 {
		return
	}
	node_count := ast.ast_node_count(p.ast_mod)
	for idx := u32(1); idx < node_count; idx += 1 {
		id := base.Node_Id(idx)
		if id == root {
			continue
		}
		attach_node_to_trivia(p, entries, id, root)
	}
	for i := len(entries) - 2; i >= 0; i -= 1 {
		if entries[i].attach == .Dangling && entries[i + 1].attach == .Leading {
			if only_whitespace_between(
				p.lx.source,
				entries[i].span.end_bytes,
				entries[i + 1].span.start_bytes,
			) {
				entries[i].attach = .Leading
				entries[i].owner_node = entries[i + 1].owner_node
			}
		}
	}
}
