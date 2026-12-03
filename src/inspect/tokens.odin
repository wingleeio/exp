package inspect

import "core:mem"
import "exp:ast"
import "exp:base"
import "exp:lexer"
import "exp:sema"

Tok_Kind :: enum u8 {
	Kw,
	Kw_Ctrl,
	Kw_Op,
	Type,
	Ctor,
	Effect,
	Fn,
	Method,
	Field,
	Var,
	Param,
	Str,
	Fmt_Spec,
	Num,
	Bool,
	Comment,
	Doc,
	Attr,
	Op,
	Punct,
}

@(rodata)
TOK_KIND_NAMES := [Tok_Kind]string{
	.Kw       = "kw",
	.Kw_Ctrl  = "kw_ctrl",
	.Kw_Op    = "kw_op",
	.Type     = "type",
	.Ctor     = "ctor",
	.Effect   = "effect",
	.Fn       = "fn",
	.Method   = "method",
	.Field    = "field",
	.Var      = "var",
	.Param    = "param",
	.Str      = "str",
	.Fmt_Spec = "fmt_spec",
	.Num      = "num",
	.Bool     = "bool",
	.Comment  = "comment",
	.Doc      = "doc",
	.Attr     = "attr",
	.Op       = "op",
	.Punct    = "punct",
}

@(private = "package")
Raw_Lex_Tok :: struct {
	kind:        lexer.Token_Kind,
	start_bytes: u32,
	end_bytes:   u32,
}

@(private = "package")
Tok_Annot :: struct {
	kind:      Tok_Kind,
	hover_id:  i32,
	priority:  u8,
	has_annot: bool,
}

@(private = "package")
Emit_Token :: struct {
	start_bytes: u32,
	end_bytes:   u32,
	kind:        Tok_Kind,
	hover_id:    i32,
}

@(private = "file")
Token_Ctx :: struct {
	source:   string,
	ast_mod:  ^ast.Ast_Module,
	s:        ^sema.Sema,
	has_sema: bool,
	ht:       ^Hover_Table,
	raw_toks: []Raw_Lex_Tok,
	annots:   []Tok_Annot,
	trivia:   []lexer.Trivia_Raw,
	scratch:  mem.Allocator,
}

@(private = "file")
set_tok_annot :: proc(annots: []Tok_Annot, idx: u32, kind: Tok_Kind, hover_id: i32, prio: u8) {
	if int(idx) >= len(annots) {
		return
	}
	cur := &annots[idx]
	if !cur.has_annot || prio > cur.priority ||
	   (prio == cur.priority && cur.hover_id < 0 && hover_id >= 0) {
		cur^ = Tok_Annot{kind = kind, hover_id = hover_id, priority = prio, has_annot = true}
	}
}

@(private = "file")
find_tok_at_start :: proc(toks: []Raw_Lex_Tok, start_bytes: u32) -> (u32, bool) {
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
	if lo < len(toks) && toks[lo].start_bytes == start_bytes {
		return u32(lo), true
	}
	return 0, false
}

@(private = "file")
find_first_tok_in_span :: proc(toks: []Raw_Lex_Tok, span: base.Byte_Span) -> (u32, bool) {
	lo := 0
	hi := len(toks)
	for lo < hi {
		mid := lo + (hi - lo) / 2
		if toks[mid].start_bytes < span.start_bytes {
			lo = mid + 1
		} else {
			hi = mid
		}
	}
	if lo < len(toks) && toks[lo].end_bytes <= span.end_bytes {
		return u32(lo), true
	}
	return 0, false
}

@(private = "file")
find_last_tok_in_span :: proc(toks: []Raw_Lex_Tok, span: base.Byte_Span) -> (u32, bool) {
	lo := 0
	hi := len(toks)
	for lo < hi {
		mid := lo + (hi - lo) / 2
		if toks[mid].end_bytes <= span.end_bytes {
			lo = mid + 1
		} else {
			hi = mid
		}
	}
	if lo > 0 && toks[lo - 1].start_bytes >= span.start_bytes {
		return u32(lo - 1), true
	}
	return 0, false
}

@(private = "file")
find_kind_in_span :: proc(
	toks: []Raw_Lex_Tok,
	span: base.Byte_Span,
	kind: lexer.Token_Kind,
) -> (u32, bool) {
	start_idx, ok := find_first_tok_in_span(toks, span)
	if !ok {
		return 0, false
	}
	for i := start_idx; int(i) < len(toks) && toks[i].end_bytes <= span.end_bytes; i += 1 {
		if toks[i].kind == kind {
			return i, true
		}
	}
	return 0, false
}

@(private = "file")
raw_tok_text :: proc(source: string, tok: Raw_Lex_Tok) -> string {
	if tok.start_bytes <= tok.end_bytes && int(tok.end_bytes) <= len(source) {
		return source[tok.start_bytes:tok.end_bytes]
	}
	return ""
}

@(private = "file")
lex_all_raw_tokens :: proc(
	source: string,
	scratch: mem.Allocator,
) -> ([]Raw_Lex_Tok, []lexer.Trivia_Raw) {
	intr: lexer.Local_Interner
	lexer.local_interner_init(&intr, scratch)
	defer lexer.local_interner_destroy(&intr)
	str_buf: base.Byte_Builder
	base.builder_init(&str_buf, scratch)
	defer base.builder_destroy(&str_buf)
	lx: lexer.Lexer
	lexer.lexer_init(&lx, source, &intr, &str_buf, nil, nil, scratch, true)
	defer lexer.lexer_destroy(&lx)
	buf: sema.Dyn_Buf(Raw_Lex_Tok)
	sema.buf_init(&buf, base.MAX_TOKENS)
	for step := u32(0); step < base.MAX_TOKENS; step += 1 {
		tok := lexer.lexer_next(&lx)
		if tok.kind == .Eof {
			break
		}
		sp := lexer.lexer_get_token_span(&lx, tok)
		_, ok := sema.buf_push(&buf, scratch, Raw_Lex_Tok{
			kind = tok.kind, start_bytes = sp.start_bytes, end_bytes = sp.end_bytes,
		})
		if !ok {
			break
		}
	}
	raw_tr := lexer.lexer_get_trivia(&lx)
	cnt: u32 = 0
	for tr in raw_tr {
		if tr.kind != .Blank_Line {
			cnt += 1
		}
	}
	tr_out: []lexer.Trivia_Raw
	if cnt > 0 {
		arr, err := make([]lexer.Trivia_Raw, int(cnt), scratch)
		if err == nil {
			pos: u32 = 0
			for tr in raw_tr {
				if tr.kind != .Blank_Line {
					arr[pos] = tr
					pos += 1
				}
			}
			tr_out = arr[:pos]
		}
	}
	return sema.buf_slice(&buf), tr_out
}

@(private = "file")
prelude_fn_name :: proc(kind: sema.Prelude_Fn_Kind) -> string {
	switch kind {
	case .None:
		return ""
	case .Print:
		return "print"
	case .Show:
		return "show"
	case .Panic:
		return "panic"
	case .Assert:
		return "assert"
	case .Assert_Eq:
		return "assertEq"
	case .Test:
		return "test"
	case .Fail:
		return "fail"
	case .Escape:
		return "escape"
	case .Ref_Eq:
		return "refEq"
	}
	unreachable()
}

@(private = "file")
prelude_static_names :: proc(kind: sema.Prelude_Static_Kind) -> (string, string) {
	switch kind {
	case .None:
		return "", ""
	case .Float_Pi:
		return "Float", "Float.pi"
	case .Ref_New:
		return "Ref", "Ref.new"
	case .Vector_New:
		return "Vector", "Vector.new"
	case .Vector_From_List:
		return "Vector", "Vector.fromList"
	case .Bytes_New:
		return "Bytes", "Bytes.new"
	case .Map_From_List:
		return "Map", "Map.fromList"
	case .String_From_Bytes:
		return "String", "String.fromBytes"
	case .Row_Map:
		return "Row", "Row.map"
	case .Row_Fold:
		return "Row", "Row.fold"
	case .Async_Scope:
		return "Async", "Async.scope"
	case .Async_Spawn:
		return "Async", "Async.spawn"
	case .Async_All:
		return "Async", "Async.all"
	case .Async_Race:
		return "Async", "Async.race"
	case .Async_Timeout:
		return "Async", "Async.timeout"
	case .Async_Retry:
		return "Async", "Async.retry"
	case .Async_Parallel:
		return "Async", "Async.parallel"
	case .Async_Sleep:
		return "Async", "Async.sleep"
	case .Async_Now:
		return "Async", "Async.now"
	case .Async_Yield:
		return "Async", "Async.yield"
	case .Async_Signal:
		return "Async", "Async.signal"
	case .Async_On_Cancel:
		return "Async", "Async.onCancel"
	case .Channel_New:
		return "Channel", "Channel.new"
	case .Channel_Bounded:
		return "Channel", "Channel.bounded"
	case .Semaphore_New:
		return "Semaphore", "Semaphore.new"
	}
	unreachable()
}

@(private = "file")
annotate_sema_fn_decls :: proc(tc: ^Token_Ctx) {
	s := tc.s
	for i := u32(1); i < s.fn_defs.count; i += 1 {
		fd := s.fn_defs.items[i]
		if fd.is_imported || fd.is_synth_default || fd.ast_node == base.INVALID_NODE {
			continue
		}
		fn_idx, ok := find_kind_in_span(tc.raw_toks, fd.span, .Kw_Fn)
		if !ok || int(fn_idx + 1) >= len(tc.raw_toks) {
			continue
		}
		hid := intern_hover_fn(tc.ht, fd.id)
		n_idx := fn_idx + 1
		if fd.is_method || fd.is_static_fn {
			if int(n_idx + 2) < len(tc.raw_toks) && tc.raw_toks[n_idx + 1].kind == .Dot {
				if fd.recv_type_def != sema.INVALID_TYPE_DEF {
					thid := intern_hover_type(tc.ht, fd.recv_type_def)
					set_tok_annot(tc.annots, n_idx, .Type, thid, 7)
				} else {
					rtxt := raw_tok_text(tc.source, tc.raw_toks[n_idx])
					bhid := intern_hover_builtin(tc.ht, rtxt)
					set_tok_annot(tc.annots, n_idx, .Type, bhid, 7)
				}
				set_tok_annot(tc.annots, n_idx + 2, .Method, hid, 7)
				continue
			}
		}
		set_tok_annot(tc.annots, n_idx, .Fn, hid, 7)
	}
}

@(private = "file")
type_decl_kw_kind :: proc(kind: sema.Type_Def_Kind) -> lexer.Token_Kind {
	if kind == .Struct {
		return .Kw_Struct
	}
	if kind == .Variant {
		return .Kw_Enum
	}
	return .Kw_Type
}

@(private = "file")
annotate_sema_type_and_abil_decls :: proc(tc: ^Token_Ctx) {
	s := tc.s
	for i := u32(1); i < s.type_defs.count; i += 1 {
		td := s.type_defs.items[i]
		if td.is_imported || td.is_builtin || td.ast_node == base.INVALID_NODE {
			continue
		}
		kw_idx, ok := find_kind_in_span(tc.raw_toks, td.span, type_decl_kw_kind(td.kind))
		if ok && int(kw_idx + 1) < len(tc.raw_toks) {
			set_tok_annot(tc.annots, kw_idx + 1, .Type, intern_hover_type(tc.ht, td.id), 7)
		}
		if td.kind == .Variant {
			for c := u32(0); c < u32(td.ctors_len); c += 1 {
				cd := s.ctor_defs.items[td.ctors_start + c]
				if ci, cok := find_tok_at_start(tc.raw_toks, cd.span.start_bytes); cok {
					set_tok_annot(tc.annots, ci, .Ctor, intern_hover_ctor(tc.ht, cd.id), 7)
				}
			}
		}
		if td.kind == .Record || td.kind == .Struct {
			data := ast.ast_get_data(tc.ast_mod, td.ast_node)
			ex := ast.ast_get_extra_slice(tc.ast_mod, data.a, data.b)
			if len(ex) >= 2 && base.Node_Id(ex[1]) != base.INVALID_NODE {
				bd := ast.ast_get_data(tc.ast_mod, base.Node_Id(ex[1]))
				items := ast.ast_get_extra_slice(tc.ast_mod, bd.a, bd.b)
				for raw, fi in items {
					fsp := ast.ast_get_span(tc.ast_mod, base.Node_Id(raw))
					if fti, fok := find_tok_at_start(tc.raw_toks, fsp.start_bytes); fok {
						fhid := intern_hover_type_field(tc.ht, td.id, u32(fi), fsp)
						set_tok_annot(tc.annots, fti, .Field, fhid, 7)
					}
				}
			}
		}
	}
	for i := u32(1); i < s.abil_defs.count; i += 1 {
		ad := s.abil_defs.items[i]
		if ad.is_imported || ad.is_builtin || ad.ast_node == base.INVALID_NODE {
			continue
		}
		if kw_idx, ok := find_kind_in_span(tc.raw_toks, ad.span, .Kw_Trait); ok &&
		   int(kw_idx + 1) < len(tc.raw_toks) {
			set_tok_annot(tc.annots, kw_idx + 1, .Type, intern_hover_abil(tc.ht, ad.id), 7)
		}
	}
}

@(private = "file")
annotate_sema_eff_decls :: proc(tc: ^Token_Ctx) {
	s := tc.s
	for i := u32(1); i < s.eff_defs.count; i += 1 {
		ed := s.eff_defs.items[i]
		if ed.is_imported || ed.is_builtin || ed.ast_node == base.INVALID_NODE {
			continue
		}
		if kw_idx, ok := find_kind_in_span(tc.raw_toks, ed.span, .Kw_Effect); ok &&
		   int(kw_idx + 1) < len(tc.raw_toks) {
			set_tok_annot(tc.annots, kw_idx + 1, .Effect, intern_hover_eff(tc.ht, ed.id), 7)
		}
		data := ast.ast_get_data(tc.ast_mod, ed.ast_node)
		ex := ast.ast_get_extra_slice(tc.ast_mod, data.a, data.b)
		if len(ex) >= 4 {
			op_base := 4 + ex[1] + ex[2]
			for oi := u32(0); oi < ex[3] && int(op_base + oi) < len(ex); oi += 1 {
				osp := ast.ast_get_span(tc.ast_mod, base.Node_Id(ex[op_base + oi]))
				if oti, ook := find_tok_at_start(tc.raw_toks, osp.start_bytes); ook {
					if tc.raw_toks[oti].kind == .Kw_Fn && int(oti + 1) < len(tc.raw_toks) {
						oti += 1
					}
					ohid := intern_hover_eff_op(tc.ht, ed.id, oi)
					set_tok_annot(tc.annots, oti, .Method, ohid, 7)
				}
			}
		}
	}
}

@(private = "file")
annotate_sema_hdl_decls :: proc(tc: ^Token_Ctx) {
	s := tc.s
	for i := u32(1); i < s.hdl_defs.count; i += 1 {
		hd := s.hdl_defs.items[i]
		if hd.is_imported || hd.ast_node == base.INVALID_NODE {
			continue
		}
		if kw_idx, ok := find_kind_in_span(tc.raw_toks, hd.span, .Kw_Handler); ok &&
		   int(kw_idx + 1) < len(tc.raw_toks) {
			set_tok_annot(tc.annots, kw_idx + 1, .Ctor, intern_hover_hdl(tc.ht, hd.id), 7)
		}
		data := ast.ast_get_data(tc.ast_mod, hd.ast_node)
		ex := ast.ast_get_extra_slice(tc.ast_mod, data.a, data.b)
		if len(ex) >= 2 && base.Node_Id(ex[1]) != base.INVALID_NODE &&
		   hd.target_eff != sema.INVALID_EFF_DEF {
			tsp := ast.ast_get_span(tc.ast_mod, base.Node_Id(ex[1]))
			if ti, tok := find_tok_at_start(tc.raw_toks, tsp.start_bytes); tok {
				set_tok_annot(tc.annots, ti, .Effect, intern_hover_eff(tc.ht, hd.target_eff), 8)
			}
		}
		for ci := u32(0); ci < u32(hd.clauses_len); ci += 1 {
			cl := s.hdl_clauses.items[hd.clauses_start + ci]
			csp := ast.ast_get_span(tc.ast_mod, cl.ast_node)
			if fk, fok := find_kind_in_span(tc.raw_toks, csp, .Kw_Fn); fok &&
			   int(fk + 1) < len(tc.raw_toks) {
				ohid := intern_hover_eff_op(tc.ht, hd.target_eff, u32(cl.op_index))
				set_tok_annot(tc.annots, fk + 1, .Method, ohid, 7)
			}
		}
	}
}

@(private = "file")
annotate_sema_bind_and_local_decls :: proc(tc: ^Token_Ctx) {
	s := tc.s
	for i := u32(1); i < s.bind_defs.count; i += 1 {
		bd := s.bind_defs.items[i]
		if bd.is_imported || bd.ast_node == base.INVALID_NODE {
			continue
		}
		data := ast.ast_get_data(tc.ast_mod, bd.ast_node)
		ex := ast.ast_get_extra_slice(tc.ast_mod, data.a, data.b)
		if len(ex) > 0 {
			tsp := ast.ast_get_span(tc.ast_mod, base.Node_Id(ex[0]))
			if ti, tok := find_last_tok_in_span(tc.raw_toks, tsp); tok {
				set_tok_annot(tc.annots, ti, .Var, intern_hover_bind(tc.ht, bd.id), 7)
			}
		}
	}
	for i := u32(1); i < s.locals.count; i += 1 {
		loc := s.locals.items[i]
		if loc.span.end_bytes > loc.span.start_bytes {
			if ti, tok := find_tok_at_start(tc.raw_toks, loc.span.start_bytes); tok {
				if tc.raw_toks[ti].kind == .Ident_Lower {
					tk := Tok_Kind.Param if loc.is_param else Tok_Kind.Var
					set_tok_annot(tc.annots, ti, tk, intern_hover_local(tc.ht, loc.id), 6)
				}
			}
		}
	}
}

@(private = "file")
annotate_by_node_res :: proc(
	tc: ^Token_Ctx,
	tok_idx: u32,
	res: sema.Node_Res,
	node_ty: base.Type_Id,
	prio: u8,
) {
	s := tc.s
	switch res.kind {
	case .None:
		return
	case .Local:
		lsym := sema.Local_Sym(res.id)
		if res.id > 0 && res.id < s.locals.count {
			tk := Tok_Kind.Param if s.locals.items[res.id].is_param else Tok_Kind.Var
			set_tok_annot(tc.annots, tok_idx, tk, intern_hover_local(tc.ht, lsym), prio)
		}
	case .Fn:
		set_tok_annot(tc.annots, tok_idx, .Fn, intern_hover_fn(tc.ht, sema.Fn_Def_Id(res.id)), prio)
	case .Method_Fn, .Ufcs_Fn:
		set_tok_annot(tc.annots, tok_idx, .Method, intern_hover_fn(tc.ht, sema.Fn_Def_Id(res.id)), prio)
	case .Bind:
		set_tok_annot(tc.annots, tok_idx, .Var, intern_hover_bind(tc.ht, sema.Bind_Def_Id(res.id)), prio)
	case .Ctor:
		set_tok_annot(tc.annots, tok_idx, .Ctor, intern_hover_ctor(tc.ht, sema.Ctor_Def_Id(res.id)), prio)
	case .Option_Some:
		set_tok_annot(tc.annots, tok_idx, .Ctor, intern_hover_builtin(tc.ht, "Some"), prio)
	case .Option_None:
		set_tok_annot(tc.annots, tok_idx, .Ctor, intern_hover_builtin(tc.ht, "None"), prio)
	case .Distinct_Ctor, .Named_Record_Ctor, .Type_Ref:
		set_tok_annot(tc.annots, tok_idx, .Type, intern_hover_type(tc.ht, sema.Type_Def_Id(res.id)), prio)
	case .Handler_Ctor:
		set_tok_annot(tc.annots, tok_idx, .Ctor, intern_hover_hdl(tc.ht, sema.Hdl_Def_Id(res.id)), prio)
	case .Effect_Op:
		ohid := intern_hover_eff_op(tc.ht, sema.Eff_Def_Id(res.id), res.aux)
		set_tok_annot(tc.annots, tok_idx, .Method, ohid, prio)
	case .Ability_Method:
		ahid := intern_hover_abil(tc.ht, sema.Abil_Def_Id(res.id))
		set_tok_annot(tc.annots, tok_idx, .Method, ahid, prio)
	case .Prelude_Fn:
		pname := prelude_fn_name(sema.Prelude_Fn_Kind(res.id))
		set_tok_annot(tc.annots, tok_idx, .Fn, intern_hover_builtin(tc.ht, pname), prio)
	case .Prelude_Static:
		_, full_name := prelude_static_names(sema.Prelude_Static_Kind(res.id))
		tk := Tok_Kind.Field if sema.Prelude_Static_Kind(res.id) == .Float_Pi else Tok_Kind.Method
		set_tok_annot(tc.annots, tok_idx, tk, intern_hover_builtin(tc.ht, full_name), prio)
	case .Prelude_Method:
		mname := raw_tok_text(tc.source, tc.raw_toks[tok_idx])
		mhid := intern_hover_prelude_method(tc.ht, sema.Prelude_Method_Kind(res.id), mname, node_ty)
		set_tok_annot(tc.annots, tok_idx, .Method, mhid, prio)
	case .Nominal_Field:
		fhid := intern_hover_type_field(tc.ht, sema.Type_Def_Id(res.id), res.aux, {})
		set_tok_annot(tc.annots, tok_idx, .Field, fhid, prio)
	case .Record_Field, .Tuple_Field:
		fname := raw_tok_text(tc.source, tc.raw_toks[tok_idx])
		fhid := intern_hover_struct_field(tc.ht, fname, node_ty, 0)
		set_tok_annot(tc.annots, tok_idx, .Field, fhid, prio)
	case .Import_Module:
		set_tok_annot(tc.annots, tok_idx, .Var, -1, prio)
	}
}

@(private = "file")
annotate_call_node :: proc(tc: ^Token_Ctx, nid: base.Node_Id) {
	if !tc.has_sema {
		return
	}
	res := tc.s.node_res[u32(nid)]
	if res.kind == .None {
		return
	}
	d := ast.ast_get_data(tc.ast_mod, nid)
	items := ast.ast_get_extra_slice(tc.ast_mod, d.a, d.b)
	if len(items) == 0 {
		return
	}
	callee := base.Node_Id(items[0])
	ck := ast.ast_get_kind(tc.ast_mod, callee)
	csp := ast.ast_get_span(tc.ast_mod, callee)
	node_ty := tc.s.node_types[u32(nid)]
	if ck == .Ident_Lower || ck == .Ident_Upper {
		if ti, ok := find_tok_at_start(tc.raw_toks, csp.start_bytes); ok {
			annotate_by_node_res(tc, ti, res, node_ty, 7)
		}
		return
	}
	if ck == .Field_Access {
		if mi, mok := find_last_tok_in_span(tc.raw_toks, csp); mok {
			annotate_by_node_res(tc, mi, res, node_ty, 7)
		}
		recv := base.Node_Id(ast.ast_get_data(tc.ast_mod, callee).a)
		if ast.ast_get_kind(tc.ast_mod, recv) == .Ident_Upper {
			rsp := ast.ast_get_span(tc.ast_mod, recv)
			if ri, rok := find_tok_at_start(tc.raw_toks, rsp.start_bytes); rok {
				if res.kind == .Effect_Op {
					ehid := intern_hover_eff(tc.ht, sema.Eff_Def_Id(res.id))
					set_tok_annot(tc.annots, ri, .Effect, ehid, 7)
				} else if res.kind == .Prelude_Static {
					owner, _ := prelude_static_names(sema.Prelude_Static_Kind(res.id))
					tk := Tok_Kind.Effect if owner == "Async" else Tok_Kind.Type
					set_tok_annot(tc.annots, ri, tk, intern_hover_builtin(tc.ht, owner), 7)
				} else if res.kind == .Ctor {
					cd := tc.s.ctor_defs.items[res.id]
					set_tok_annot(tc.annots, ri, .Type, intern_hover_type(tc.ht, cd.owner_type), 7)
				} else if res.kind == .Fn {
					fd := tc.s.fn_defs.items[res.id]
					if fd.recv_type_def != sema.INVALID_TYPE_DEF {
						set_tok_annot(tc.annots, ri, .Type, intern_hover_type(tc.ht, fd.recv_type_def), 7)
					}
				}
			}
		}
	}
}

@(private = "file")
annotate_field_access_node :: proc(tc: ^Token_Ctx, nid: base.Node_Id) {
	sp := ast.ast_get_span(tc.ast_mod, nid)
	mi, mok := find_last_tok_in_span(tc.raw_toks, sp)
	if !mok {
		return
	}
	if tc.has_sema && tc.s.node_res[u32(nid)].kind != .None {
		annotate_by_node_res(tc, mi, tc.s.node_res[u32(nid)], tc.s.node_types[u32(nid)], 6)
		if tc.s.node_res[u32(nid)].kind == .Prelude_Static {
			recv := base.Node_Id(ast.ast_get_data(tc.ast_mod, nid).a)
			if ast.ast_get_kind(tc.ast_mod, recv) == .Ident_Upper {
				rsp := ast.ast_get_span(tc.ast_mod, recv)
				if ri, rok := find_tok_at_start(tc.raw_toks, rsp.start_bytes); rok {
					owner, _ := prelude_static_names(sema.Prelude_Static_Kind(tc.s.node_res[u32(nid)].id))
					tk := Tok_Kind.Effect if owner == "Async" else Tok_Kind.Type
					set_tok_annot(tc.annots, ri, tk, intern_hover_builtin(tc.ht, owner), 6)
				}
			}
		}
		return
	}
	if tc.raw_toks[mi].kind == .Ident_Lower {
		fname := raw_tok_text(tc.source, tc.raw_toks[mi])
		ty := tc.s.node_types[u32(nid)] if tc.has_sema else base.INVALID_TYPE
		set_tok_annot(tc.annots, mi, .Field, intern_hover_struct_field(tc.ht, fname, ty, 0), 3)
	}
}

@(private = "file")
annotate_handler_clause_node :: proc(tc: ^Token_Ctx, nid: base.Node_Id) {
	sp := ast.ast_get_span(tc.ast_mod, nid)
	head_i, ok := find_first_tok_in_span(tc.raw_toks, sp)
	if !ok {
		return
	}
	if tc.raw_toks[head_i].kind == .Kw_Fn {
		if int(head_i + 1) >= len(tc.raw_toks) {
			return
		}
		head_i += 1
	}
	if tc.raw_toks[head_i].kind == .Ident_Upper && int(head_i + 2) < len(tc.raw_toks) &&
	   tc.raw_toks[head_i + 1].kind == .Dot {
		ename := raw_tok_text(tc.source, tc.raw_toks[head_i])
		oname := raw_tok_text(tc.source, tc.raw_toks[head_i + 2])
		ehid := intern_hover_builtin(tc.ht, ename)
		ohid := i32(-1)
		if ename == "Fail" && oname == "raise" {
			ohid = intern_hover_builtin(tc.ht, "Fail.raise")
		} else if tc.has_sema {
			if esym, fok := base.find_string(tc.s.interner, ename); fok {
				if eid, eok := sema.find_eff_def(tc.s, esym); eok {
					ehid = intern_hover_eff(tc.ht, eid)
					if osym, ook := base.find_string(tc.s.interner, oname); ook {
						if _, oidx, opok := sema.find_eff_op(tc.s, eid, osym); opok {
							ohid = intern_hover_eff_op(tc.ht, eid, u32(oidx))
						}
					}
				}
			}
		}
		set_tok_annot(tc.annots, head_i, .Effect, ehid, 7)
		set_tok_annot(tc.annots, head_i + 2, .Method, ohid, 7)
	} else if raw_tok_text(tc.source, tc.raw_toks[head_i]) == "fail" {
		set_tok_annot(tc.annots, head_i, .Method, intern_hover_builtin(tc.ht, "Fail.raise"), 7)
	} else {
		set_tok_annot(tc.annots, head_i, .Method, -1, 5)
	}
	flags := ast.ast_get_flags(tc.ast_mod, nid)
	if .Has_Resume in flags {
		if wk, wok := find_kind_in_span(tc.raw_toks, sp, .Kw_With); wok &&
		   int(wk + 1) < len(tc.raw_toks) && tc.raw_toks[wk + 1].kind == .Ident_Lower {
			set_tok_annot(tc.annots, wk + 1, .Param, -1, 5)
		}
	}
}

@(private = "file")
annotate_fail_set_type_node :: proc(tc: ^Token_Ctx, d: ast.Ast_Data) {
	items := ast.ast_get_extra_slice(tc.ast_mod, d.a, d.b)
	if len(items) == 0 {
		return
	}
	base_td := sema.INVALID_TYPE_DEF
	bsp := ast.ast_get_span(tc.ast_mod, base.Node_Id(items[0]))
	if bi, bok := find_last_tok_in_span(tc.raw_toks, bsp); bok {
		bname := raw_tok_text(tc.source, tc.raw_toks[bi])
		if tc.has_sema {
			if sym, fok := base.find_string(tc.s.interner, bname); fok {
				if td_id, tok := sema.find_local_type_def(tc.s, sym); tok {
					base_td = td_id
				}
			}
		}
		set_tok_annot(tc.annots, bi, .Type, resolve_type_or_builtin_hover(tc, bname), 6)
	}
	for raw in items[1:] {
		csp := ast.ast_get_span(tc.ast_mod, base.Node_Id(raw))
		if ci, cok := find_tok_at_start(tc.raw_toks, csp.start_bytes); cok {
			cname := raw_tok_text(tc.source, tc.raw_toks[ci])
			chid := resolve_ctor_hover_by_name(tc, base_td, cname)
			set_tok_annot(tc.annots, ci, .Ctor, chid, 7)
		}
	}
}

@(private = "file")
annotate_constraint_type_node :: proc(tc: ^Token_Ctx, d: ast.Ast_Data, sp: base.Byte_Span) {
	if ti, ok := find_tok_at_start(tc.raw_toks, sp.start_bytes); ok {
		set_tok_annot(tc.annots, ti, .Type, -1, 5)
		if ti > 0 && raw_tok_text(tc.source, tc.raw_toks[ti - 1]) == "where" {
			set_tok_annot(tc.annots, ti - 1, .Kw, -1, 7)
		}
	}
	ab_node := base.Node_Id(d.b)
	if ab_node != base.INVALID_NODE {
		asp := ast.ast_get_span(tc.ast_mod, ab_node)
		if ai, aok := find_tok_at_start(tc.raw_toks, asp.start_bytes); aok {
			aname := raw_tok_text(tc.source, tc.raw_toks[ai])
			ah := resolve_abil_or_builtin_hover(tc, aname)
			set_tok_annot(tc.annots, ai, .Type, ah, 6)
		}
	}
}

@(private = "file")
annotate_type_node :: proc(tc: ^Token_Ctx, nid: base.Node_Id, kind: ast.Ast_Kind) {
	d := ast.ast_get_data(tc.ast_mod, nid)
	sp := ast.ast_get_span(tc.ast_mod, nid)
	if kind == .Ty_Var || kind == .Type_Param {
		if ti, ok := find_tok_at_start(tc.raw_toks, sp.start_bytes); ok {
			set_tok_annot(tc.annots, ti, .Type, -1, 4)
		}
		return
	}
	if kind == .Ty_Named {
		items := ast.ast_get_extra_slice(tc.ast_mod, d.a, d.b)
		if len(items) == 0 {
			return
		}
		hsp := ast.ast_get_span(tc.ast_mod, base.Node_Id(items[0]))
		if ti, ok := find_last_tok_in_span(tc.raw_toks, hsp); ok {
			tname := raw_tok_text(tc.source, tc.raw_toks[ti])
			hid := resolve_type_or_builtin_hover(tc, tname)
			set_tok_annot(tc.annots, ti, .Type, hid, 4)
		}
		return
	}
	if kind == .Ty_Effect_Entry {
		etn := base.Node_Id(d.a)
		if etn != base.INVALID_NODE && ast.ast_get_kind(tc.ast_mod, etn) == .Ty_Named {
			ed := ast.ast_get_data(tc.ast_mod, etn)
			eitems := ast.ast_get_extra_slice(tc.ast_mod, ed.a, ed.b)
			if len(eitems) > 0 {
				hsp := ast.ast_get_span(tc.ast_mod, base.Node_Id(eitems[0]))
				if ti, ok := find_last_tok_in_span(tc.raw_toks, hsp); ok {
					ename := raw_tok_text(tc.source, tc.raw_toks[ti])
					hid := resolve_eff_or_builtin_hover(tc, ename)
					set_tok_annot(tc.annots, ti, .Effect, hid, 7)
				}
			}
		}
		return
	}
	if kind == .Ty_Fail_Set {
		annotate_fail_set_type_node(tc, d)
		return
	}
	if kind == .Ty_Constraint {
		annotate_constraint_type_node(tc, d, sp)
	}
}

@(private = "file")
resolve_type_or_builtin_hover :: proc(tc: ^Token_Ctx, name: string) -> i32 {
	if tc.has_sema {
		if sym, ok := base.find_string(tc.s.interner, name); ok {
			if td_id, tok := sema.find_local_type_def(tc.s, sym); tok {
				return intern_hover_type(tc.ht, td_id)
			}
			if ad_id, aok := sema.find_abil_def(tc.s, sym); aok {
				return intern_hover_abil(tc.ht, ad_id)
			}
		}
	}
	return intern_hover_builtin(tc.ht, name)
}

@(private = "file")
resolve_eff_or_builtin_hover :: proc(tc: ^Token_Ctx, name: string) -> i32 {
	if tc.has_sema {
		if sym, ok := base.find_string(tc.s.interner, name); ok {
			if eid, eok := sema.find_eff_def(tc.s, sym); eok {
				return intern_hover_eff(tc.ht, eid)
			}
		}
	}
	return intern_hover_builtin(tc.ht, name)
}

@(private = "file")
resolve_abil_or_builtin_hover :: proc(tc: ^Token_Ctx, name: string) -> i32 {
	if tc.has_sema {
		if sym, ok := base.find_string(tc.s.interner, name); ok {
			if ad_id, aok := sema.find_abil_def(tc.s, sym); aok {
				return intern_hover_abil(tc.ht, ad_id)
			}
		}
	}
	return intern_hover_builtin(tc.ht, name)
}

@(private = "file")
resolve_ctor_hover_by_name :: proc(
	tc: ^Token_Ctx,
	owner_td: sema.Type_Def_Id,
	name: string,
) -> i32 {
	if name == "Some" || name == "None" {
		return intern_hover_builtin(tc.ht, name)
	}
	if !tc.has_sema {
		return -1
	}
	sym, ok := base.find_string(tc.s.interner, name)
	if !ok {
		return -1
	}
	if owner_td != sema.INVALID_TYPE_DEF {
		if cid, cok := sema.find_ctor_in_type(tc.s, owner_td, sym); cok {
			return intern_hover_ctor(tc.ht, cid)
		}
	}
	for i := u32(1); i < tc.s.ctor_defs.count; i += 1 {
		if tc.s.ctor_defs.items[i].name == sym {
			return intern_hover_ctor(tc.ht, sema.Ctor_Def_Id(i))
		}
	}
	return -1
}

@(private = "file")
annotate_pat_ctor_node :: proc(tc: ^Token_Ctx, nid: base.Node_Id) {
	d := ast.ast_get_data(tc.ast_mod, nid)
	items := ast.ast_get_extra_slice(tc.ast_mod, d.a, d.b)
	if len(items) == 0 {
		return
	}
	head := base.Node_Id(items[0])
	hsp := ast.ast_get_span(tc.ast_mod, head)
	ti, ok := find_last_tok_in_span(tc.raw_toks, hsp)
	if !ok {
		return
	}
	if tc.has_sema && tc.s.node_res[u32(nid)].kind != .None {
		annotate_by_node_res(tc, ti, tc.s.node_res[u32(nid)], tc.s.node_types[u32(nid)], 7)
	} else {
		cname := raw_tok_text(tc.source, tc.raw_toks[ti])
		chid := resolve_ctor_hover_by_name(tc, sema.INVALID_TYPE_DEF, cname)
		set_tok_annot(tc.annots, ti, .Ctor, chid, 6)
	}
	if ast.ast_get_kind(tc.ast_mod, head) == .Path_Expr && ti >= 2 &&
	   tc.raw_toks[ti - 1].kind == .Dot {
		tname := raw_tok_text(tc.source, tc.raw_toks[ti - 2])
		set_tok_annot(tc.annots, ti - 2, .Type, resolve_type_or_builtin_hover(tc, tname), 6)
	}
}

@(private = "file")
annotate_field_label_node :: proc(tc: ^Token_Ctx, nid: base.Node_Id, kind: ast.Ast_Kind) {
	sp := ast.ast_get_span(tc.ast_mod, nid)
	ti, ok := find_tok_at_start(tc.raw_toks, sp.start_bytes)
	if !ok {
		return
	}
	fname := raw_tok_text(tc.source, tc.raw_toks[ti])
	val_ty := base.INVALID_TYPE
	if tc.has_sema {
		if kind == .Record_Field || kind == .Named_Arg || kind == .Pat_Record_Field {
			val_n := base.Node_Id(ast.ast_get_data(tc.ast_mod, nid).b)
			if val_n != base.INVALID_NODE && int(u32(val_n)) < len(tc.s.node_types) {
				val_ty = tc.s.node_types[u32(val_n)]
			}
		} else {
			val_ty = tc.s.node_types[u32(nid)]
		}
	}
	fhid := intern_hover_struct_field(tc.ht, fname, val_ty, 0)
	set_tok_annot(tc.annots, ti, .Field, fhid, 5)
}

@(private = "file")
annotate_single_ast_node :: proc(tc: ^Token_Ctx, nid: base.Node_Id) {
	k := ast.ast_get_kind(tc.ast_mod, nid)
	sp := ast.ast_get_span(tc.ast_mod, nid)
	switch k {
	case .Ident_Lower, .Ident_Upper, .Pat_Ident:
		if ti, ok := find_tok_at_start(tc.raw_toks, sp.start_bytes); ok && tc.has_sema {
			annotate_by_node_res(tc, ti, tc.s.node_res[u32(nid)], tc.s.node_types[u32(nid)], 6)
		}
	case .Call:
		annotate_call_node(tc, nid)
	case .Field_Access:
		annotate_field_access_node(tc, nid)
	case .Field_Accessor:
		if ti, ok := find_last_tok_in_span(tc.raw_toks, sp); ok {
			fname := raw_tok_text(tc.source, tc.raw_toks[ti])
			ty := tc.s.node_types[u32(nid)] if tc.has_sema else base.INVALID_TYPE
			set_tok_annot(tc.annots, ti, .Field, intern_hover_struct_field(tc.ht, fname, ty, 0), 5)
		}
	case .Record_Field, .Pat_Record_Field, .Named_Arg, .Ty_Record_Field, .Field_Decl:
		annotate_field_label_node(tc, nid, k)
	case .Pat_Ctor:
		annotate_pat_ctor_node(tc, nid)
	case .Handler_Clause:
		annotate_handler_clause_node(tc, nid)
	case .Value_Clause:
		if fi, fok := find_first_tok_in_span(tc.raw_toks, sp); fok {
			vi := fi + 1 if tc.raw_toks[fi].kind == .Kw_Fn else fi
			if int(vi) < len(tc.raw_toks) && raw_tok_text(tc.source, tc.raw_toks[vi]) == "value" {
				set_tok_annot(tc.annots, vi, .Kw, -1, 7)
			}
		}
	case .Type_Distinct:
		if ti, ok := find_first_tok_in_span(tc.raw_toks, sp); ok &&
		   raw_tok_text(tc.source, tc.raw_toks[ti]) == "distinct" {
			set_tok_annot(tc.annots, ti, .Kw, -1, 7)
		}
	case .Ty_Named, .Ty_Var, .Type_Param, .Ty_Effect_Entry, .Ty_Fail_Set, .Ty_Constraint:
		annotate_type_node(tc, nid, k)
	case .Param:
		if ti, ok := find_tok_at_start(tc.raw_toks, sp.start_bytes); ok {
			if tc.has_sema && tc.s.node_res[u32(nid)].kind != .None {
				annotate_by_node_res(tc, ti, tc.s.node_res[u32(nid)], tc.s.node_types[u32(nid)], 6)
			} else if tc.raw_toks[ti].kind == .Ident_Lower {
				set_tok_annot(tc.annots, ti, .Param, -1, 4)
			}
		}
	case .Attr, .Macro_Invoke:
		if ti, ok := find_tok_at_start(tc.raw_toks, sp.start_bytes); ok {
			set_tok_annot(tc.annots, ti, .Attr, -1, 8)
			if int(ti + 1) < len(tc.raw_toks) && tc.raw_toks[ti + 1].end_bytes <= sp.end_bytes {
				set_tok_annot(tc.annots, ti + 1, .Attr, -1, 8)
			}
		}
	case .Invalid, .Error, .Module, .Import_Decl, .Fn_Decl, .Type_Decl, .Effect_Decl,
		.Handler_Decl, .Binding_Decl, .Ctor_Decl, .Fn_Sig, .Type_Alias, .Type_Ability,
		.Type_Record, .Type_Struct, .Type_Variant, .Type_Opaque, .Lit_Int, .Lit_Float,
		.Lit_Bool, .Lit_String,
		.Lit_Unit, .String_Interp, .Format_Part, .Wildcard, .Unary_Op, .Binary_Op, .Assign,
		.Bind_Pattern, .Index_Access, .Record_Lit, .Record_Spread, .Tuple_Lit, .List_Lit,
		.Map_Lit, .Map_Entry, .Range_Expr, .Block, .If_Expr, .Match_Expr, .Match_Arm, .For_Expr,
		.While_Expr, .Loop_Expr, .Break_Stmt, .Continue_Stmt, .Return_Stmt, .Defer_Stmt,
		.Use_Bind, .Use_Expr, .Use_Handle, .Lambda, .Do_Block, .Handle_Expr, .Path_Expr,
		.Typed_Expr, .Paren_Expr, .Pat_Wildcard, .Pat_Lit_Int, .Pat_Lit_Float, .Pat_Lit_Bool,
		.Pat_Lit_String, .Pat_Unit, .Pat_Record, .Pat_Tuple, .Pat_List, .Pat_List_Rest, .Pat_Or,
		.Ty_Fn, .Ty_Tuple, .Ty_Unit, .Ty_Record, .Ty_Effect_Row, .Ty_Error_Union:
	}
}

@(private = "file")
default_token_kind :: proc(kind: lexer.Token_Kind) -> Tok_Kind {
	switch kind {
	case .Kw_Fn, .Kw_Do, .Kw_End, .Kw_With, .Kw_Type, .Kw_Struct, .Kw_Enum, .Kw_Trait,
		.Kw_Effect, .Kw_Handler, .Kw_Use, .Kw_In, .Kw_Import, .Kw_Export:
		return .Kw
	case .Kw_If, .Kw_Then, .Kw_Else, .Kw_Match, .Kw_Handle, .Kw_For, .Kw_While, .Kw_Loop,
		.Kw_Break, .Kw_Continue, .Kw_Return, .Kw_Defer:
		return .Kw_Ctrl
	case .Kw_And, .Kw_Or, .Kw_Not:
		return .Kw_Op
	case .Kw_True, .Kw_False:
		return .Bool
	case .Int_Lit, .Float_Lit:
		return .Num
	case .String_Lit, .Raw_String_Lit, .String_Start, .String_Mid, .String_End:
		return .Str
	case .Fmt_Spec:
		return .Fmt_Spec
	case .Hash:
		return .Attr
	case .Dot_Dot, .Dot_Dot_Eq, .Dot_Dot_Dot, .Arrow, .Fat_Arrow, .Eq, .Eq_Eq, .Bang_Eq, .Lt,
		.Lt_Eq, .Gt, .Gt_Eq, .Bang, .Plus, .Minus, .Star, .Slash, .Percent, .Plus_Percent,
		.Minus_Percent, .Star_Percent, .Plus_Plus, .Pipe, .Caret, .Amp, .Tilde, .Shl, .Shr,
		.Ushr, .Sup_One:
		return .Op
	case .LParen, .RParen, .LBracket, .RBracket, .LBrace, .RBrace, .Comma, .Colon, .Dot,
		.Wildcard, .Eof, .Invalid:
		return .Punct
	case .Ident_Upper:
		return .Type
	case .Ident_Lower:
		return .Var
	}
	unreachable()
}

@(private = "file")
fallback_ident_annot :: proc(tc: ^Token_Ctx, idx: u32) -> (Tok_Kind, i32) {
	tok := tc.raw_toks[idx]
	txt := raw_tok_text(tc.source, tok)
	if tok.kind == .Ident_Lower && (txt == "where" || txt == "distinct") {
		return .Kw, -1
	}
	if bhid := intern_hover_builtin(tc.ht, txt); bhid >= 0 {
		h := tc.ht.entries.items[bhid]
		if h.kind == "effect" {
			return .Effect, bhid
		}
		if h.kind == "ctor" {
			return .Ctor, bhid
		}
		if h.kind == "fn" {
			return .Fn, bhid
		}
		if h.kind == "method" {
			return .Method, bhid
		}
		return .Type, bhid
	}
	if tok.kind == .Ident_Upper {
		if hid := resolve_eff_or_builtin_hover(tc, txt); hid >= 0 {
			return .Effect, hid
		}
		if hid := resolve_type_or_builtin_hover(tc, txt); hid >= 0 {
			return .Type, hid
		}
		if hid := resolve_ctor_hover_by_name(tc, sema.INVALID_TYPE_DEF, txt); hid >= 0 {
			return .Ctor, hid
		}
		return .Type, -1
	}
	if idx > 0 && tc.raw_toks[idx - 1].kind == .Dot {
		if int(idx + 1) < len(tc.raw_toks) && tc.raw_toks[idx + 1].kind == .LParen {
			return .Method, -1
		}
		return .Field, -1
	}
	if int(idx + 1) < len(tc.raw_toks) && tc.raw_toks[idx + 1].kind == .LParen {
		return .Fn, -1
	}
	return .Var, -1
}

@(private = "file")
push_emit_tok :: proc(
	out: ^sema.Dyn_Buf(Emit_Token),
	scratch: mem.Allocator,
	start: u32,
	end: u32,
	kind: Tok_Kind,
	hover_id: i32,
) {
	if end <= start {
		return
	}
	if out.count > 0 && start < out.items[out.count - 1].end_bytes {
		return
	}
	_, _ = sema.buf_push(out, scratch, Emit_Token{
		start_bytes = start, end_bytes = end, kind = kind, hover_id = hover_id,
	})
}

@(private = "file")
emit_string_interp_tok :: proc(
	source: string,
	tok: Raw_Lex_Tok,
	out: ^sema.Dyn_Buf(Emit_Token),
	scratch: mem.Allocator,
) {
	s := tok.start_bytes
	e := tok.end_bytes
	if e <= s {
		return
	}
	if tok.kind == .String_Start {
		if source[e - 1] == '{' {
			push_emit_tok(out, scratch, s, e - 1, .Str, -1)
			push_emit_tok(out, scratch, e - 1, e, .Punct, -1)
			return
		}
	} else if tok.kind == .String_Mid {
		has_l := source[s] == '}'
		has_r := e > s + 1 && source[e - 1] == '{'
		mid_s := s + 1 if has_l else s
		mid_e := e - 1 if has_r else e
		if has_l {
			push_emit_tok(out, scratch, s, s + 1, .Punct, -1)
		}
		push_emit_tok(out, scratch, mid_s, mid_e, .Str, -1)
		if has_r {
			push_emit_tok(out, scratch, e - 1, e, .Punct, -1)
		}
		return
	} else if tok.kind == .String_End {
		if source[s] == '}' {
			push_emit_tok(out, scratch, s, s + 1, .Punct, -1)
			push_emit_tok(out, scratch, s + 1, e, .Str, -1)
			return
		}
	}
	push_emit_tok(out, scratch, s, e, .Str, -1)
}

@(private = "file")
merge_tokens_and_trivia :: proc(tc: ^Token_Ctx) -> []Emit_Token {
	out: sema.Dyn_Buf(Emit_Token)
	sema.buf_init(&out, base.MAX_TOKENS)
	ti: u32 = 0
	tri: u32 = 0
	t_len := u32(len(tc.raw_toks))
	tr_len := u32(len(tc.trivia))
	for ti < t_len || tri < tr_len {
		take_tr := tri < tr_len &&
			(ti >= t_len || tc.trivia[tri].span.start_bytes < tc.raw_toks[ti].start_bytes)
		if take_tr {
			tr := tc.trivia[tri]
			tri += 1
			tk := Tok_Kind.Doc if tr.kind == .Doc_Comment else Tok_Kind.Comment
			push_emit_tok(&out, tc.scratch, tr.span.start_bytes, tr.span.end_bytes, tk, -1)
			continue
		}
		tok := tc.raw_toks[ti]
		if tok.kind == .Hash && ti + 1 < t_len &&
		   tc.raw_toks[ti + 1].start_bytes == tok.end_bytes &&
		   (tc.raw_toks[ti + 1].kind == .Ident_Lower || tc.raw_toks[ti + 1].kind == .Ident_Upper ||
			lexer.is_keyword_token(tc.raw_toks[ti + 1].kind)) {
			push_emit_tok(&out, tc.scratch, tok.start_bytes, tc.raw_toks[ti + 1].end_bytes, .Attr, -1)
			ti += 2
			continue
		}
		if tok.kind == .String_Start || tok.kind == .String_Mid || tok.kind == .String_End {
			emit_string_interp_tok(tc.source, tok, &out, tc.scratch)
			ti += 1
			continue
		}
		ann := tc.annots[ti]
		tk := default_token_kind(tok.kind)
		hid := i32(-1)
		if ann.has_annot {
			tk = ann.kind
			hid = ann.hover_id
		} else if tok.kind == .Ident_Lower || tok.kind == .Ident_Upper {
			tk, hid = fallback_ident_annot(tc, ti)
		}
		push_emit_tok(&out, tc.scratch, tok.start_bytes, tok.end_bytes, tk, hid)
		ti += 1
	}
	return sema.buf_slice(&out)
}

@(private = "package")
build_semantic_tokens :: proc(
	source: string,
	ast_mod: ^ast.Ast_Module,
	s: ^sema.Sema,
	has_sema: bool,
	ht: ^Hover_Table,
	scratch: mem.Allocator,
) -> []Emit_Token {
	raw_toks, trivia := lex_all_raw_tokens(source, scratch)
	if len(raw_toks) == 0 && len(trivia) == 0 {
		return nil
	}
	annots, a_err := make([]Tok_Annot, len(raw_toks), scratch)
	if a_err != nil && len(raw_toks) > 0 {
		return nil
	}
	tc := Token_Ctx{
		source = source, ast_mod = ast_mod, s = s, has_sema = has_sema,
		ht = ht, raw_toks = raw_toks, annots = annots, trivia = trivia, scratch = scratch,
	}
	if has_sema {
		annotate_sema_fn_decls(&tc)
		annotate_sema_type_and_abil_decls(&tc)
		annotate_sema_eff_decls(&tc)
		annotate_sema_hdl_decls(&tc)
		annotate_sema_bind_and_local_decls(&tc)
	}
	if ast_mod != nil && ast_mod.root != base.INVALID_NODE {
		nc := ast.ast_node_count(ast_mod)
		for idx := u32(1); idx < nc; idx += 1 {
			annotate_single_ast_node(&tc, base.Node_Id(idx))
		}
	}
	return merge_tokens_and_trivia(&tc)
}

@(private = "package")
write_tokens_json :: proc(tokens: []Emit_Token, out: ^base.Byte_Builder) -> bool {
	if !base.push_byte(out, '[') {
		return false
	}
	names := TOK_KIND_NAMES
	for tok, i in tokens {
		if i > 0 && !base.push_byte(out, ',') {
			return false
		}
		ok := base.push_byte(out, '[') && base.push_u64(out, u64(tok.start_bytes))
		ok = ok && base.push_byte(out, ',') && base.push_u64(out, u64(tok.end_bytes))
		ok = ok && base.push_byte(out, ',') && base.push_json_string(out, names[tok.kind])
		ok = ok && base.push_byte(out, ',') && base.push_i64(out, i64(tok.hover_id))
		ok = ok && base.push_byte(out, ']')
		if !ok {
			return false
		}
	}
	return base.push_byte(out, ']')
}
