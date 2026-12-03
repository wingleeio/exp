package exp_fmt

import "core:mem"
import "exp:ast"
import "exp:base"
import "exp:lexer"
import "exp:parser"

INDENT_SPACES  :: "    "
MAX_LINE_COLS  :: u32(100)
FLAT_MULTILINE :: max(u32)

Formatter :: struct {
	source:        string,
	ast_mod:       ^ast.Ast_Module,
	interner:      ^lexer.Local_Interner,
	out:           ^base.Byte_Builder,
	scratch_alloc: mem.Allocator,
	flat_width:    []u32,
	comments:      []ast.Trivia_Entry,
	trivia:        []ast.Trivia_Entry,
	trivia_idx:    u32,
	indent:        u32,
	col:           u32,
	depth:         u32,
	failed:        bool,
}

format_source :: proc(
	source: string,
	alloc: mem.Allocator,
	scratch_alloc: mem.Allocator,
) -> (formatted: string, ok: bool) {
	assert(alloc.procedure != nil)
	assert(scratch_alloc.procedure != nil)
	src_len, len_ok := base.int_to_u32(len(source))
	if !len_ok {
		return "", false
	}
	ast_mod: ast.Ast_Module
	if err := ast.ast_module_init(&ast_mod, src_len, true); err != nil {
		return "", false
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
	parse_ok := parser.parse_module(
		source, &ast_mod, &interner, &str_buf, &diags, nil, scratch_alloc, true,
	)
	if !parse_ok || base.has_errors(&diags) || ast_mod.root == base.INVALID_NODE {
		return "", false
	}
	out_buf: base.Byte_Builder
	base.builder_init(&out_buf, scratch_alloc)
	defer base.builder_destroy(&out_buf)
	_ = base.pre_size(&out_buf, min(max(u32(64), src_len + src_len / 4), base.MAX_EMIT_BYTES))
	if !run_formatter(source, &ast_mod, &interner, &out_buf, scratch_alloc) {
		return "", false
	}
	return copy_builder_to_string(&out_buf, alloc)
}

@(private = "file")
copy_builder_to_string :: proc(
	builder: ^base.Byte_Builder,
	alloc: mem.Allocator,
) -> (string, bool) {
	if builder.len_bytes == 0 {
		return "", true
	}
	raw, err := mem.alloc_bytes_non_zeroed(int(builder.len_bytes), align_of(byte), alloc)
	if err != nil {
		return "", false
	}
	copy(raw, base.get_bytes(builder))
	return string(raw), true
}

@(private = "file")
run_formatter :: proc(
	source: string,
	ast_mod: ^ast.Ast_Module,
	interner: ^lexer.Local_Interner,
	out: ^base.Byte_Builder,
	scratch_alloc: mem.Allocator,
) -> bool {
	node_count := ast.ast_node_count(ast_mod)
	flat_width, fw_err := make([]u32, int(node_count), scratch_alloc)
	if fw_err != nil {
		return false
	}
	defer delete(flat_width, scratch_alloc)
	all_trivia := ast.ast_get_trivia(ast_mod)
	comments, cm_ok := extract_comment_trivia(all_trivia, scratch_alloc)
	if !cm_ok {
		return false
	}
	defer if len(comments) > 0 {
		delete(comments, scratch_alloc)
	}
	f := Formatter{
		source        = source,
		ast_mod       = ast_mod,
		interner      = interner,
		out           = out,
		scratch_alloc = scratch_alloc,
		flat_width    = flat_width,
		comments      = comments,
		trivia        = all_trivia,
	}
	compute_all_flat_widths(&f)
	format_module(&f, ast_mod.root)
	return !f.failed
}

@(private = "file")
extract_comment_trivia :: proc(
	all_trivia: []ast.Trivia_Entry,
	alloc: mem.Allocator,
) -> ([]ast.Trivia_Entry, bool) {
	count := 0
	for tr in all_trivia {
		if tr.kind != .Blank_Line {
			count += 1
		}
	}
	if count == 0 {
		return nil, true
	}
	res, err := make([]ast.Trivia_Entry, count, alloc)
	if err != nil {
		return nil, false
	}
	pos := 0
	for tr in all_trivia {
		if tr.kind != .Blank_Line {
			res[pos] = tr
			pos += 1
		}
	}
	return res, true
}

enter_depth :: proc(f: ^Formatter) -> bool {
	if f.failed || f.depth >= base.MAX_NESTING_DEPTH {
		f.failed = true
		return false
	}
	f.depth += 1
	return true
}

leave_depth :: proc(f: ^Formatter) {
	assert(f.depth > 0)
	f.depth -= 1
}

emit_byte :: proc(f: ^Formatter, ch: byte) {
	if f.failed {
		return
	}
	if !base.push_byte(f.out, ch) {
		f.failed = true
		return
	}
	if ch == '\n' {
		f.col = 0
	} else {
		f.col += 1
	}
}

emit_str :: proc(f: ^Formatter, text: string) {
	if f.failed || len(text) == 0 {
		return
	}
	if !base.push_string(f.out, text) {
		f.failed = true
		return
	}
	last_nl := -1
	for i := len(text) - 1; i >= 0; i -= 1 {
		if text[i] == '\n' {
			last_nl = i
			break
		}
	}
	if last_nl >= 0 {
		f.col = u32(len(text) - last_nl - 1)
	} else {
		f.col += u32(len(text))
	}
}

emit_newline :: proc(f: ^Formatter) {
	emit_byte(f, '\n')
}

emit_indent :: proc(f: ^Formatter) {
	for i := u32(0); i < f.indent; i += 1 {
		emit_str(f, INDENT_SPACES)
	}
}

emit_sym :: proc(f: ^Formatter, id: base.Str_Id) {
	if id == base.INVALID_STR {
		return
	}
	emit_str(f, lexer.get_interned_slice(f.interner, id))
}

get_sym_text :: proc(f: ^Formatter, id: base.Str_Id) -> string {
	if id == base.INVALID_STR {
		return ""
	}
	return lexer.get_interned_slice(f.interner, id)
}

add_width :: proc(a: u32, b: u32) -> u32 {
	if a == FLAT_MULTILINE || b == FLAT_MULTILINE {
		return FLAT_MULTILINE
	}
	sum, ok := base.checked_add_u32(a, b)
	if !ok || sum > MAX_LINE_COLS {
		return FLAT_MULTILINE
	}
	return sum
}

get_flat_width :: proc(f: ^Formatter, id: base.Node_Id) -> u32 {
	if id == base.INVALID_NODE {
		return 0
	}
	return f.flat_width[u32(id)]
}

fits_from_col :: proc(
	f: ^Formatter,
	id: base.Node_Id,
	start_col: u32,
	extra_cols: u32 = 0,
) -> bool {
	w := get_flat_width(f, id)
	if w == FLAT_MULTILINE {
		return false
	}
	total, ok1 := base.checked_add_u32(start_col, w)
	if !ok1 {
		return false
	}
	total2, ok2 := base.checked_add_u32(total, extra_cols)
	return ok2 && total2 <= MAX_LINE_COLS
}

fits_on_line :: proc(f: ^Formatter, id: base.Node_Id, extra_cols: u32 = 0) -> bool {
	return fits_from_col(f, id, f.col, extra_cols)
}

has_comment_in_range :: proc(f: ^Formatter, start_bytes: u32, end_bytes: u32) -> bool {
	if len(f.comments) == 0 || end_bytes <= start_bytes {
		return false
	}
	lo := 0
	hi := len(f.comments)
	for lo < hi {
		mid := lo + (hi - lo) / 2
		if f.comments[mid].span.start_bytes < start_bytes {
			lo = mid + 1
		} else {
			hi = mid
		}
	}
	if lo >= len(f.comments) {
		return false
	}
	return f.comments[lo].span.end_bytes <= end_bytes
}

trim_right_ws :: proc(text: string) -> string {
	end := len(text)
	for end > 0 {
		ch := text[end - 1]
		if ch == ' ' || ch == '\t' || ch == '\r' {
			end -= 1
		} else {
			break
		}
	}
	return text[:end]
}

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

peek_has_blank_before :: proc(f: ^Formatter, limit_bytes: u32) -> bool {
	i := f.trivia_idx
	for i < u32(len(f.trivia)) && f.trivia[i].span.end_bytes <= limit_bytes {
		if f.trivia[i].kind == .Blank_Line {
			return true
		}
		if f.trivia[i].kind == .Line_Comment || f.trivia[i].kind == .Doc_Comment {
			return false
		}
		i += 1
	}
	return false
}

emit_comments_before :: proc(
	f: ^Formatter,
	limit_bytes: u32,
	had_prev_content: bool,
	force_leading_blank := false,
) -> bool {
	pending_blank := force_leading_blank
	emitted_any := false
	for f.trivia_idx < u32(len(f.trivia)) {
		tr := f.trivia[f.trivia_idx]
		if tr.span.end_bytes > limit_bytes {
			break
		}
		f.trivia_idx += 1
		if tr.kind == .Blank_Line {
			if had_prev_content || emitted_any {
				pending_blank = true
			}
			continue
		}
		if pending_blank && (had_prev_content || emitted_any) {
			emit_newline(f)
			pending_blank = false
		}
		if tr.kind == .Shebang {
			emit_str(f, trim_right_ws(f.source[tr.span.start_bytes:tr.span.end_bytes]))
			emit_newline(f)
			emitted_any = true
			continue
		}
		emit_indent(f)
		emit_str(f, trim_right_ws(f.source[tr.span.start_bytes:tr.span.end_bytes]))
		emit_newline(f)
		emitted_any = true
	}
	return pending_blank && (had_prev_content || emitted_any)
}

emit_trailing_comment :: proc(f: ^Formatter, after_bytes: u32) {
	if f.trivia_idx >= u32(len(f.trivia)) {
		return
	}
	tr := f.trivia[f.trivia_idx]
	if tr.kind != .Line_Comment && tr.kind != .Doc_Comment {
		return
	}
	if tr.span.start_bytes < after_bytes {
		return
	}
	if has_newline_between(f.source, after_bytes, tr.span.start_bytes) {
		return
	}
	f.trivia_idx += 1
	emit_byte(f, ' ')
	emit_str(f, trim_right_ws(f.source[tr.span.start_bytes:tr.span.end_bytes]))
}

find_keyword_offset :: proc(
	source: string,
	start_bytes: u32,
	end_bytes: u32,
	kw: string,
) -> u32 {
	limit := min(end_bytes, u32(len(source)))
	kw_len := u32(len(kw))
	pos := start_bytes
	for pos < limit {
		ch := source[pos]
		if ch == '-' && pos + 1 < limit && source[pos + 1] == '-' {
			for pos < limit && source[pos] != '\n' {
				pos += 1
			}
			continue
		}
		if pos + kw_len <= limit && source[pos : pos + kw_len] == kw {
			before_ok := pos == 0 || !lexer.is_ascii_ident_continue(source[pos - 1])
			after_pos := pos + kw_len
			after_ok := after_pos >= u32(len(source)) ||
				!lexer.is_ascii_ident_continue(source[after_pos])
			if before_ok && after_ok {
				return pos
			}
		}
		pos += 1
	}
	return limit
}

get_end_kw_offset :: proc(f: ^Formatter, span: base.Byte_Span) -> u32 {
	if span.end_bytes >= 3 && f.source[span.end_bytes - 3 : span.end_bytes] == "end" {
		return span.end_bytes - 3
	}
	return span.end_bytes
}

is_multiline_top_decl :: proc(f: ^Formatter, id: base.Node_Id) -> bool {
	mod := f.ast_mod
	kind := ast.ast_get_kind(mod, id)
	if kind == .Fn_Decl || kind == .Effect_Decl || kind == .Handler_Decl {
		return true
	}
	if kind == .Type_Decl {
		d := ast.ast_get_data(mod, id)
		items := ast.ast_get_extra_slice(mod, d.a, d.b)
		if len(items) >= 2 {
			body := base.Node_Id(items[1])
			bk := ast.ast_get_kind(mod, body)
			if bk == .Type_Struct || bk == .Type_Variant || bk == .Type_Ability {
				return true
			}
			if bk == .Type_Record {
				return get_flat_width(f, body) == FLAT_MULTILINE
			}
		}
	}
	return false
}

@(private = "file")
compute_all_flat_widths :: proc(f: ^Formatter) {
	node_count := ast.ast_node_count(f.ast_mod)
	f.flat_width[0] = 0
	for idx := u32(1); idx < node_count; idx += 1 {
		id := base.Node_Id(idx)
		sp := ast.ast_get_span(f.ast_mod, id)
		if has_comment_in_range(f, sp.start_bytes, sp.end_bytes) {
			f.flat_width[idx] = FLAT_MULTILINE
			continue
		}
		f.flat_width[idx] = compute_node_flat_width(f, id)
	}
}

@(private = "file")
compute_node_flat_width :: proc(f: ^Formatter, id: base.Node_Id) -> u32 {
	kind := ast.ast_get_kind(f.ast_mod, id)
	switch kind {
	case .Invalid, .Error, .Module, .Fn_Decl, .Effect_Decl, .Handler_Decl, .Type_Ability,
		.Type_Struct, .Type_Variant:
		return FLAT_MULTILINE
	case .Import_Decl, .Attr, .Macro_Invoke, .Type_Decl, .Binding_Decl, .Field_Decl, .Ctor_Decl,
		.Fn_Sig, .Type_Alias, .Type_Distinct, .Type_Record, .Type_Opaque, .Param, .Type_Param:
		return compute_decl_flat_width(f, id, kind)
	case .Lit_Int, .Lit_Float, .Lit_Bool, .Lit_String, .Lit_Unit, .String_Interp, .Format_Part,
		.Ident_Lower, .Ident_Upper, .Wildcard, .Field_Accessor, .Unary_Op, .Binary_Op,
		.Field_Access, .Index_Access, .Call, .Named_Arg, .Record_Lit, .Record_Field,
		.Record_Spread, .Tuple_Lit, .List_Lit, .Map_Lit, .Map_Entry, .Range_Expr, .Lambda,
		.Path_Expr, .Typed_Expr, .Paren_Expr:
		return compute_expr_flat_width(f, id, kind)
	case .Block, .Assign, .Bind_Pattern, .If_Expr, .Match_Expr, .Match_Arm, .For_Expr,
		.While_Expr, .Loop_Expr, .Break_Stmt, .Continue_Stmt, .Return_Stmt, .Defer_Stmt,
		.Use_Bind, .Use_Expr, .Use_Handle, .Do_Block, .Handle_Expr, .Handler_Clause,
		.Value_Clause:
		return compute_stmt_flat_width(f, id, kind)
	case .Pat_Wildcard, .Pat_Ident, .Pat_Lit_Int, .Pat_Lit_Float, .Pat_Lit_Bool, .Pat_Lit_String,
		.Pat_Unit, .Pat_Ctor, .Pat_Record, .Pat_Record_Field, .Pat_Tuple, .Pat_List,
		.Pat_List_Rest, .Pat_Or, .Ty_Named, .Ty_Var, .Ty_Fn, .Ty_Tuple, .Ty_Unit, .Ty_Record,
		.Ty_Record_Field, .Ty_Effect_Row, .Ty_Effect_Entry, .Ty_Fail_Set, .Ty_Error_Union,
		.Ty_Constraint:
		return compute_type_pat_flat_width(f, id, kind)
	}
	unreachable()
}

@(private = "file")
compute_decl_flat_width :: proc(f: ^Formatter, id: base.Node_Id, kind: ast.Ast_Kind) -> u32 {
	d := ast.ast_get_data(f.ast_mod, id)
	if kind == .Param {
		name := get_sym_text(f, base.Str_Id(d.a))
		ty := base.Node_Id(d.b)
		if len(name) > 0 && ty != base.INVALID_NODE {
			return add_width(u32(len(name)) + 2, get_flat_width(f, ty))
		}
		if len(name) > 0 {
			return u32(len(name))
		}
		return get_flat_width(f, ty)
	}
	if kind == .Type_Param {
		return u32(len(get_sym_text(f, base.Str_Id(d.a))))
	}
	if kind == .Field_Decl {
		pair := ast.ast_get_extra_slice(f.ast_mod, d.b, d.b + 2)
		mut_w := u32(4) if ast.FIELD_FLAG_MUT in ast.ast_get_flags(f.ast_mod, id) else u32(0)
		name_w := mut_w + u32(len(get_sym_text(f, base.Str_Id(d.a)))) + 2
		w := add_width(name_w, get_flat_width(f, base.Node_Id(pair[0])))
		def_expr := base.Node_Id(pair[1])
		if def_expr != base.INVALID_NODE {
			w = add_width(w, add_width(3, get_flat_width(f, def_expr)))
		}
		return w
	}
	if kind == .Type_Record {
		return compute_type_record_flat_width(f, id)
	}
	if kind == .Attr {
		items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
		if len(items) == 0 {
			return 1
		}
		w := u32(1) + u32(len(get_sym_text(f, base.Str_Id(items[0]))))
		if len(items) > 1 {
			w = add_width(w, 2)
			for i := 1; i < len(items); i += 1 {
				if i > 1 {
					w = add_width(w, 2)
				}
				w = add_width(w, get_flat_width(f, base.Node_Id(items[i])))
			}
		}
		return w
	}
	if kind == .Macro_Invoke {
		items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
		if len(items) < 2 || base.Node_Id(items[1]) != base.INVALID_NODE {
			return FLAT_MULTILINE
		}
		w := u32(2) + u32(len(get_sym_text(f, base.Str_Id(items[0]))))
		if len(items) > 2 {
			w = add_width(w, 2)
			for i := 2; i < len(items); i += 1 {
				if i > 2 {
					w = add_width(w, 2)
				}
				w = add_width(w, get_flat_width(f, base.Node_Id(items[i])))
			}
		}
		return w
	}
	return FLAT_MULTILINE
}

@(private = "file")
compute_type_record_flat_width :: proc(f: ^Formatter, id: base.Node_Id) -> u32 {
	d := ast.ast_get_data(f.ast_mod, id)
	members := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	if len(members) == 0 {
		return 2
	}
	if len(members) > 3 {
		return FLAT_MULTILINE
	}
	w: u32 = 4
	for raw_m, i in members {
		m := base.Node_Id(raw_m)
		if i > 0 {
			w = add_width(w, 2)
		}
		if len(members) >= 2 && ast.ast_get_kind(f.ast_mod, m) == .Field_Decl {
			md := ast.ast_get_data(f.ast_mod, m)
			pair := ast.ast_get_extra_slice(f.ast_mod, md.b, md.b + 2)
			if base.Node_Id(pair[1]) != base.INVALID_NODE {
				return FLAT_MULTILINE
			}
		}
		w = add_width(w, get_flat_width(f, m))
	}
	return w
}

@(private = "file")
format_module :: proc(f: ^Formatter, root: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, root)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	had_output := false
	if f.trivia_idx < u32(len(f.trivia)) && f.trivia[f.trivia_idx].kind == .Shebang {
		tr := f.trivia[f.trivia_idx]
		f.trivia_idx += 1
		emit_str(f, trim_right_ws(f.source[tr.span.start_bytes:tr.span.end_bytes]))
		emit_newline(f)
		had_output = true
	}
	prev_kind := ast.Ast_Kind.Invalid
	prev_multiline := false
	for raw_id, idx in items {
		item := base.Node_Id(raw_id)
		sp := ast.ast_get_span(f.ast_mod, item)
		cur_kind := ast.ast_get_kind(f.ast_mod, item)
		cur_multiline := is_multiline_top_decl(f, item)
		need_blank := false
		if idx > 0 {
			if prev_multiline || cur_multiline {
				need_blank = true
			} else if prev_kind == .Import_Decl && cur_kind != .Import_Decl {
				need_blank = true
			} else if prev_kind != .Import_Decl && cur_kind == .Import_Decl {
				need_blank = true
			}
		}
		want_blank := emit_comments_before(f, sp.start_bytes, had_output, need_blank)
		if want_blank && had_output {
			emit_newline(f)
		}
		format_top_item(f, item)
		emit_trailing_comment(f, sp.end_bytes)
		emit_newline(f)
		had_output = true
		prev_kind = cur_kind
		prev_multiline = cur_multiline
	}
	_ = emit_comments_before(f, u32(len(f.source)), had_output, false)
}

@(private = "file")
format_top_item :: proc(f: ^Formatter, id: base.Node_Id) {
	kind := ast.ast_get_kind(f.ast_mod, id)
	if kind == .Import_Decl {
		format_import_decl(f, id)
		return
	}
	if kind == .Fn_Decl {
		format_fn_decl(f, id)
		return
	}
	if kind == .Type_Decl {
		format_type_decl(f, id)
		return
	}
	if kind == .Effect_Decl {
		format_effect_decl(f, id)
		return
	}
	if kind == .Handler_Decl {
		format_handler_decl(f, id)
		return
	}
	if kind == .Binding_Decl {
		format_binding_decl(f, id)
		return
	}
	emit_indent(f)
	format_stmt(f, id)
}

@(private = "file")
format_import_decl :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	emit_indent(f)
	emit_str(f, "import ")
	alias_sym := base.Str_Id(d.a)
	if alias_sym != base.INVALID_STR {
		emit_sym(f, alias_sym)
		emit_str(f, " = ")
	}
	format_expr(f, base.Node_Id(d.b))
}

@(private = "file")
format_member_attrs :: proc(f: ^Formatter, owner: base.Node_Id) {
	entries := ast.ast_get_member_attrs(f.ast_mod)
	if len(entries) == 0 {
		return
	}
	for entry in entries {
		if entry.owner_node != owner {
			continue
		}
		sp := ast.ast_get_span(f.ast_mod, entry.attr_node)
		_ = emit_comments_before(f, sp.start_bytes, true, false)
		emit_indent(f)
		format_attr(f, entry.attr_node)
		emit_trailing_comment(f, sp.end_bytes)
		emit_newline(f)
	}
}

format_macro_invoke :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	if len(items) < 2 {
		return
	}
	emit_byte(f, '#')
	emit_sym(f, base.Str_Id(items[0]))
	emit_byte(f, '!')
	do_blk := base.Node_Id(items[1])
	args := items[2:]
	if len(args) > 0 {
		emit_byte(f, '(')
		for raw_arg, i in args {
			if i > 0 {
				emit_str(f, ", ")
			}
			format_expr(f, base.Node_Id(raw_arg))
		}
		emit_byte(f, ')')
	}
	if do_blk != base.INVALID_NODE {
		emit_byte(f, ' ')
		format_stmt(f, do_blk)
	}
}

@(private = "file")
format_attrs :: proc(f: ^Formatter, attrs: []u32) {
	for raw_id in attrs {
		attr := base.Node_Id(raw_id)
		sp := ast.ast_get_span(f.ast_mod, attr)
		_ = emit_comments_before(f, sp.start_bytes, true, false)
		emit_indent(f)
		format_attr(f, attr)
		emit_trailing_comment(f, sp.end_bytes)
		emit_newline(f)
	}
}

@(private = "file")
format_attr :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	if len(items) == 0 {
		return
	}
	start_col := f.col
	emit_byte(f, '#')
	emit_sym(f, base.Str_Id(items[0]))
	args := items[1:]
	if len(args) == 0 {
		return
	}
	if fits_from_col(f, id, start_col) {
		emit_byte(f, '(')
		for raw_arg, i in args {
			if i > 0 {
				emit_str(f, ", ")
			}
			format_expr(f, base.Node_Id(raw_arg))
		}
		emit_byte(f, ')')
		return
	}
	emit_str(f, "(\n")
	f.indent += 1
	for raw_arg in args {
		arg := base.Node_Id(raw_arg)
		sp := ast.ast_get_span(f.ast_mod, arg)
		_ = emit_comments_before(f, sp.start_bytes, true, false)
		emit_indent(f)
		format_expr(f, arg)
		emit_byte(f, ',')
		emit_trailing_comment(f, sp.end_bytes)
		emit_newline(f)
	}
	attr_sp := ast.ast_get_span(f.ast_mod, id)
	_ = emit_comments_before(f, max(attr_sp.start_bytes, attr_sp.end_bytes - 1), true, false)
	f.indent -= 1
	emit_indent(f)
	emit_byte(f, ')')
}

format_type_params :: proc(f: ^Formatter, tps: []u32) {
	if len(tps) == 0 {
		return
	}
	emit_byte(f, '<')
	for raw_tp, i in tps {
		if i > 0 {
			emit_str(f, ", ")
		}
		tp := base.Node_Id(raw_tp)
		emit_sym(f, base.Str_Id(ast.ast_get_data(f.ast_mod, tp).a))
	}
	emit_byte(f, '>')
}

format_param :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	name := base.Str_Id(d.a)
	ty := base.Node_Id(d.b)
	if name != base.INVALID_STR {
		emit_sym(f, name)
		if ty != base.INVALID_NODE {
			emit_str(f, ": ")
			format_type(f, ty)
		}
	} else if ty != base.INVALID_NODE {
		format_type(f, ty)
	}
}

format_param_list :: proc(f: ^Formatter, params: []u32, suffix_cols: u32) {
	if len(params) == 0 {
		emit_str(f, "()")
		return
	}
	total_w: u32 = 2
	for raw_p, i in params {
		if i > 0 {
			total_w = add_width(total_w, 2)
		}
		total_w = add_width(total_w, get_flat_width(f, base.Node_Id(raw_p)))
	}
	fits := total_w != FLAT_MULTILINE && f.col + total_w + suffix_cols <= MAX_LINE_COLS
	if fits {
		emit_byte(f, '(')
		for raw_p, i in params {
			if i > 0 {
				emit_str(f, ", ")
			}
			format_param(f, base.Node_Id(raw_p))
		}
		emit_byte(f, ')')
		return
	}
	emit_str(f, "(\n")
	f.indent += 1
	for raw_p in params {
		p_node := base.Node_Id(raw_p)
		sp := ast.ast_get_span(f.ast_mod, p_node)
		_ = emit_comments_before(f, sp.start_bytes, true, false)
		emit_indent(f)
		format_param(f, p_node)
		emit_byte(f, ',')
		emit_trailing_comment(f, sp.end_bytes)
		emit_newline(f)
	}
	f.indent -= 1
	emit_indent(f)
	emit_byte(f, ')')
}

format_where_constraints :: proc(f: ^Formatter, constraints: []u32) {
	if len(constraints) == 0 {
		return
	}
	emit_str(f, " where ")
	for raw_c, i in constraints {
		if i > 0 {
			emit_str(f, ", ")
		}
		c := base.Node_Id(raw_c)
		cd := ast.ast_get_data(f.ast_mod, c)
		emit_sym(f, base.Str_Id(cd.a))
		emit_str(f, ": ")
		format_type(f, base.Node_Id(cd.b))
	}
}

@(private = "file")
estimate_sig_suffix_cols :: proc(
	f: ^Formatter,
	ret_ty: base.Node_Id,
	eff_row: base.Node_Id,
	constraints: []u32,
) -> u32 {
	w: u32 = 0
	if ret_ty != base.INVALID_NODE {
		rw := get_flat_width(f, ret_ty)
		w += (4 + rw) if rw != FLAT_MULTILINE else 40
	}
	if eff_row != base.INVALID_NODE {
		ew := get_flat_width(f, eff_row)
		w += (3 + ew) if ew != FLAT_MULTILINE else 30
	}
	if len(constraints) > 0 {
		w += 7
		for raw_c, i in constraints {
			if i > 0 {
				w += 2
			}
			cw := get_flat_width(f, base.Node_Id(raw_c))
			w += cw if cw != FLAT_MULTILINE else 20
		}
	}
	return w
}

@(private = "file")
format_fn_decl :: proc(f: ^Formatter, id: base.Node_Id) {
	flags := ast.ast_get_flags(f.ast_mod, id)
	d := ast.ast_get_data(f.ast_mod, id)
	raw := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	fn_sym := base.Str_Id(raw[0])
	recv_sym := base.Str_Id(raw[1])
	ret_ty := base.Node_Id(raw[2])
	eff_row := base.Node_Id(raw[3])
	body := base.Node_Id(raw[4])
	attr_count := raw[5]
	tp_count := raw[6]
	param_count := raw[7]
	c_count := raw[8]
	pos := u32(9)
	attrs := raw[pos : pos + attr_count]
	pos += attr_count
	tps := raw[pos : pos + tp_count]
	pos += tp_count
	params := raw[pos : pos + param_count]
	pos += param_count
	constraints := raw[pos : pos + c_count]
	format_attrs(f, attrs)
	emit_indent(f)
	if .Exported in flags {
		emit_str(f, "export ")
	}
	emit_str(f, "fn ")
	if .Is_Method in flags && recv_sym != base.INVALID_STR {
		emit_sym(f, recv_sym)
		emit_byte(f, '.')
	}
	emit_sym(f, fn_sym)
	format_type_params(f, tps)
	suffix_cols := estimate_sig_suffix_cols(f, ret_ty, eff_row, constraints)
	format_param_list(f, params, suffix_cols)
	if ret_ty != base.INVALID_NODE {
		emit_str(f, " -> ")
		format_type(f, ret_ty)
	}
	if eff_row != base.INVALID_NODE {
		emit_str(f, " ! ")
		format_type(f, eff_row)
	}
	format_where_constraints(f, constraints)
	header_end := find_fn_header_end(f, id, attrs, ret_ty, eff_row, constraints, params)
	emit_trailing_comment(f, header_end)
	emit_newline(f)
	f.indent += 1
	format_block_lines(f, body, get_end_kw_offset(f, ast.ast_get_span(f.ast_mod, id)))
	f.indent -= 1
	emit_indent(f)
	emit_str(f, "end")
}

@(private = "file")
find_line_anchor_after_attrs :: proc(f: ^Formatter, id: base.Node_Id, attrs: []u32) -> u32 {
	anchor := ast.ast_get_span(f.ast_mod, id).start_bytes
	if len(attrs) > 0 {
		last_attr := base.Node_Id(attrs[len(attrs) - 1])
		pos := ast.ast_get_span(f.ast_mod, last_attr).end_bytes
		n := u32(len(f.source))
		for pos < n {
			ch := f.source[pos]
			if ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n' {
				pos += 1
				continue
			}
			if ch == '-' && pos + 1 < n && f.source[pos + 1] == '-' {
				for pos < n && f.source[pos] != '\n' {
					pos += 1
				}
				continue
			}
			return pos
		}
	}
	return anchor
}

@(private = "file")
find_fn_header_end :: proc(
	f: ^Formatter,
	fn_id: base.Node_Id,
	attrs: []u32,
	ret_ty: base.Node_Id,
	eff_row: base.Node_Id,
	constraints: []u32,
	params: []u32,
) -> u32 {
	if len(constraints) > 0 {
		last := base.Node_Id(constraints[len(constraints) - 1])
		return ast.ast_get_span(f.ast_mod, last).end_bytes
	}
	if eff_row != base.INVALID_NODE {
		return ast.ast_get_span(f.ast_mod, eff_row).end_bytes
	}
	if ret_ty != base.INVALID_NODE {
		return ast.ast_get_span(f.ast_mod, ret_ty).end_bytes
	}
	start := find_line_anchor_after_attrs(f, fn_id, attrs)
	if len(params) > 0 {
		start = ast.ast_get_span(f.ast_mod, base.Node_Id(params[len(params) - 1])).end_bytes
	}
	fn_end := ast.ast_get_span(f.ast_mod, fn_id).end_bytes
	pos := start
	for pos < fn_end {
		ch := f.source[pos]
		if ch == ')' {
			return pos + 1
		}
		if ch == '-' && pos + 1 < fn_end && f.source[pos + 1] == '-' {
			for pos < fn_end && f.source[pos] != '\n' {
				pos += 1
			}
			continue
		}
		pos += 1
	}
	return start
}

@(private = "file")
format_fn_sig :: proc(f: ^Formatter, id: base.Node_Id, with_fn_kw: bool) {
	d := ast.ast_get_data(f.ast_mod, id)
	raw := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	name_sym := base.Str_Id(raw[0])
	ret_ty := base.Node_Id(raw[1])
	eff_row := base.Node_Id(raw[2])
	tp_count := raw[3]
	param_count := raw[4]
	c_count := raw[5]
	pos := u32(6)
	tps := raw[pos : pos + tp_count]
	pos += tp_count
	params := raw[pos : pos + param_count]
	pos += param_count
	constraints := raw[pos : pos + c_count]
	if with_fn_kw {
		emit_str(f, "fn ")
	}
	emit_sym(f, name_sym)
	format_type_params(f, tps)
	suffix_cols := estimate_sig_suffix_cols(f, ret_ty, eff_row, constraints)
	format_param_list(f, params, suffix_cols)
	if ret_ty != base.INVALID_NODE {
		emit_str(f, " -> ")
		format_type(f, ret_ty)
	}
	if eff_row != base.INVALID_NODE {
		emit_str(f, " ! ")
		format_type(f, eff_row)
	}
	format_where_constraints(f, constraints)
}

format_field_decl :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	pair := ast.ast_get_extra_slice(f.ast_mod, d.b, d.b + 2)
	if ast.FIELD_FLAG_MUT in ast.ast_get_flags(f.ast_mod, id) {
		emit_str(f, "mut ")
	}
	emit_sym(f, base.Str_Id(d.a))
	emit_str(f, ": ")
	format_type(f, base.Node_Id(pair[0]))
	def_expr := base.Node_Id(pair[1])
	if def_expr != base.INVALID_NODE {
		emit_str(f, " = ")
		format_expr(f, def_expr)
	}
}

@(private = "file")
format_ctor_decl :: proc(f: ^Formatter, id: base.Node_Id) {
	d := ast.ast_get_data(f.ast_mod, id)
	items := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	if len(items) == 0 {
		return
	}
	emit_sym(f, base.Str_Id(items[0]))
	args := items[1:]
	if len(args) == 0 {
		return
	}
	emit_byte(f, '(')
	for raw_a, i in args {
		if i > 0 {
			emit_str(f, ", ")
		}
		a := base.Node_Id(raw_a)
		if ast.ast_get_kind(f.ast_mod, a) == .Field_Decl {
			format_field_decl(f, a)
		} else {
			format_type(f, a)
		}
	}
	emit_byte(f, ')')
}

@(private = "file")
format_type_record_body :: proc(f: ^Formatter, body: base.Node_Id) {
	bd := ast.ast_get_data(f.ast_mod, body)
	members := ast.ast_get_extra_slice(f.ast_mod, bd.a, bd.b)
	if len(members) == 0 {
		emit_str(f, " = {}")
		return
	}
	if fits_on_line(f, body, 3) && len(ast.ast_get_member_attrs(f.ast_mod)) == 0 {
		emit_str(f, " = { ")
		for raw_m, i in members {
			if i > 0 {
				emit_str(f, ", ")
			}
			format_field_decl(f, base.Node_Id(raw_m))
		}
		emit_str(f, " }")
		return
	}
	bsp := ast.ast_get_span(f.ast_mod, body)
	emit_str(f, " = {")
	emit_trailing_comment(f, bsp.start_bytes)
	emit_newline(f)
	f.indent += 1
	for raw_m, i in members {
		m := base.Node_Id(raw_m)
		msp := ast.ast_get_span(f.ast_mod, m)
		want_blank := emit_comments_before(f, msp.start_bytes, i > 0, false)
		if want_blank {
			emit_newline(f)
		}
		format_member_attrs(f, m)
		emit_indent(f)
		format_field_decl(f, m)
		emit_trailing_comment(f, msp.end_bytes)
		emit_newline(f)
	}
	close_brace := max(bsp.start_bytes, bsp.end_bytes - 1)
	_ = emit_comments_before(f, close_brace, len(members) > 0, false)
	f.indent -= 1
	emit_indent(f)
	emit_byte(f, '}')
}

@(private = "file")
format_type_block_body :: proc(
	f: ^Formatter,
	id: base.Node_Id,
	body: base.Node_Id,
	attrs: []u32,
) {
	bd := ast.ast_get_data(f.ast_mod, body)
	emit_trailing_comment(f, find_line_anchor_after_attrs(f, id, attrs))
	emit_newline(f)
	f.indent += 1
	members := ast.ast_get_extra_slice(f.ast_mod, bd.a, bd.b)
	for raw_m, i in members {
		m := base.Node_Id(raw_m)
		msp := ast.ast_get_span(f.ast_mod, m)
		want_blank := emit_comments_before(f, msp.start_bytes, i > 0, false)
		if want_blank {
			emit_newline(f)
		}
		format_member_attrs(f, m)
		emit_indent(f)
		mk := ast.ast_get_kind(f.ast_mod, m)
		if mk == .Ctor_Decl {
			format_ctor_decl(f, m)
		} else if mk == .Field_Decl {
			format_field_decl(f, m)
		} else if mk == .Fn_Sig {
			format_fn_sig(f, m, true)
		}
		emit_trailing_comment(f, msp.end_bytes)
		emit_newline(f)
	}
	end_kw := get_end_kw_offset(f, ast.ast_get_span(f.ast_mod, id))
	_ = emit_comments_before(f, end_kw, len(members) > 0, false)
	f.indent -= 1
	emit_indent(f)
	emit_str(f, "end")
}

@(private = "file")
format_type_decl :: proc(f: ^Formatter, id: base.Node_Id) {
	flags := ast.ast_get_flags(f.ast_mod, id)
	d := ast.ast_get_data(f.ast_mod, id)
	raw := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	name_sym := base.Str_Id(raw[0])
	body := base.Node_Id(raw[1])
	attr_count := raw[2]
	tp_count := raw[3]
	attrs := raw[4 : 4 + attr_count]
	tps := raw[4 + attr_count : 4 + attr_count + tp_count]
	bk := ast.ast_get_kind(f.ast_mod, body)
	bd := ast.ast_get_data(f.ast_mod, body)
	format_attrs(f, attrs)
	emit_indent(f)
	if .Exported in flags {
		emit_str(f, "export ")
	}
	if bk == .Type_Struct {
		emit_str(f, "struct ")
	} else if bk == .Type_Variant {
		emit_str(f, "enum ")
	} else if bk == .Type_Ability {
		emit_str(f, "trait ")
	} else {
		emit_str(f, "type ")
	}
	emit_sym(f, name_sym)
	format_type_params(f, tps)
	if bk == .Type_Alias {
		emit_str(f, " = ")
		format_type(f, base.Node_Id(bd.a))
		return
	}
	if bk == .Type_Distinct {
		emit_str(f, " = distinct ")
		format_type(f, base.Node_Id(bd.a))
		return
	}
	if bk == .Type_Record {
		format_type_record_body(f, body)
		return
	}
	if bk == .Type_Opaque {
		return
	}
	format_type_block_body(f, id, body, attrs)
}

@(private = "file")
format_effect_decl :: proc(f: ^Formatter, id: base.Node_Id) {
	flags := ast.ast_get_flags(f.ast_mod, id)
	d := ast.ast_get_data(f.ast_mod, id)
	raw := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	name_sym := base.Str_Id(raw[0])
	attr_count := raw[1]
	tp_count := raw[2]
	op_count := raw[3]
	pos := u32(4)
	attrs := raw[pos : pos + attr_count]
	pos += attr_count
	tps := raw[pos : pos + tp_count]
	pos += tp_count
	ops := raw[pos : pos + op_count]
	format_attrs(f, attrs)
	emit_indent(f)
	if .Exported in flags {
		emit_str(f, "export ")
	}
	emit_str(f, "effect ")
	emit_sym(f, name_sym)
	format_type_params(f, tps)
	emit_trailing_comment(f, find_line_anchor_after_attrs(f, id, attrs))
	emit_newline(f)
	f.indent += 1
	for raw_op, i in ops {
		op := base.Node_Id(raw_op)
		osp := ast.ast_get_span(f.ast_mod, op)
		want_blank := emit_comments_before(f, osp.start_bytes, i > 0, false)
		if want_blank {
			emit_newline(f)
		}
		format_member_attrs(f, op)
		emit_indent(f)
		format_fn_sig(f, op, false)
		emit_trailing_comment(f, osp.end_bytes)
		emit_newline(f)
	}
	end_kw := get_end_kw_offset(f, ast.ast_get_span(f.ast_mod, id))
	_ = emit_comments_before(f, end_kw, len(ops) > 0, false)
	f.indent -= 1
	emit_indent(f)
	emit_str(f, "end")
}

@(private = "file")
format_handler_decl :: proc(f: ^Formatter, id: base.Node_Id) {
	flags := ast.ast_get_flags(f.ast_mod, id)
	d := ast.ast_get_data(f.ast_mod, id)
	raw := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	name_sym := base.Str_Id(raw[0])
	target_ty := base.Node_Id(raw[1])
	attr_count := raw[2]
	param_count := raw[3]
	init_count := raw[4]
	clause_count := raw[5]
	pos := u32(6)
	attrs := raw[pos : pos + attr_count]
	pos += attr_count
	params := raw[pos : pos + param_count]
	pos += param_count
	inits := raw[pos : pos + init_count]
	pos += init_count
	clauses := raw[pos : pos + clause_count]
	format_attrs(f, attrs)
	emit_indent(f)
	if .Exported in flags {
		emit_str(f, "export ")
	}
	emit_str(f, "handler ")
	emit_sym(f, name_sym)
	if len(params) > 0 {
		tw := get_flat_width(f, target_ty)
		suffix := (2 + tw) if tw != FLAT_MULTILINE else 20
		format_param_list(f, params, suffix)
	}
	emit_str(f, ": ")
	format_type(f, target_ty)
	emit_trailing_comment(f, ast.ast_get_span(f.ast_mod, target_ty).end_bytes)
	emit_newline(f)
	f.indent += 1
	had_item := false
	for raw_st in inits {
		st := base.Node_Id(raw_st)
		ssp := ast.ast_get_span(f.ast_mod, st)
		want_blank := emit_comments_before(f, ssp.start_bytes, had_item, false)
		if want_blank {
			emit_newline(f)
		}
		emit_indent(f)
		format_stmt(f, st)
		emit_trailing_comment(f, ssp.end_bytes)
		emit_newline(f)
		had_item = true
	}
	for raw_cl in clauses {
		cl := base.Node_Id(raw_cl)
		csp := ast.ast_get_span(f.ast_mod, cl)
		want_blank := emit_comments_before(f, csp.start_bytes, had_item, false)
		if want_blank {
			emit_newline(f)
		}
		emit_indent(f)
		format_named_decl_clause(f, cl)
		emit_trailing_comment(f, csp.end_bytes)
		emit_newline(f)
		had_item = true
	}
	_ = emit_comments_before(f, get_end_kw_offset(f, ast.ast_get_span(f.ast_mod, id)), had_item, false)
	f.indent -= 1
	emit_indent(f)
	emit_str(f, "end")
}

@(private = "file")
format_binding_decl :: proc(f: ^Formatter, id: base.Node_Id) {
	flags := ast.ast_get_flags(f.ast_mod, id)
	d := ast.ast_get_data(f.ast_mod, id)
	raw := ast.ast_get_extra_slice(f.ast_mod, d.a, d.b)
	target := base.Node_Id(raw[0])
	ty := base.Node_Id(raw[1])
	init_expr := base.Node_Id(raw[2])
	attrs := raw[3:]
	format_attrs(f, attrs)
	emit_indent(f)
	if .Exported in flags {
		emit_str(f, "export ")
	}
	format_expr(f, target)
	if ty != base.INVALID_NODE {
		emit_str(f, ": ")
		format_type(f, ty)
	}
	emit_str(f, " = ")
	format_expr(f, init_expr)
}
