package macro_host

import "core:mem"
import "core:strconv"
import "exp:ast"
import "exp:base"
import "exp:lexer"

MACRO_ABI_VERSION :: u32(1)

Macro_Phase :: enum u8 {
	Syntax             = 0,
	Semantic_Transform = 1,
	Semantic_Validate  = 2,
	Specialize         = 3,
}

Target_Backend :: enum u8 {
	Js = 0,
	C  = 1,
}

Target_Profile :: enum u8 {
	Debug   = 0,
	Release = 1,
}

Response_Action :: enum u8 {
	Keep           = 0,
	Replace_Target = 1,
	Remove_Target  = 2,
}

Hygiene_Mode :: enum u8 {
	Mixed_Site = 0,
	Call_Site  = 1,
	Def_Site   = 2,
}

Host_Reply_Status :: enum u8 {
	Ok          = 0,
	Not_Found   = 1,
	Denied      = 2,
	Invalid_Arg = 3,
	Parse_Error = 4,
}

Sema_Query_Kind :: enum u8 {
	Node_Type        = 0,
	Node_Res         = 1,
	Fn_Signature     = 2,
	Type_Info        = 3,
	Effect_Info      = 4,
	Escape_Mode      = 5,
	Local_Info       = 6,
	Implements_Trait = 7,
	Is_Subtype       = 8,
	Const_Expr       = 9,
	Static_Handler   = 10,
	Module_Decls     = 11,
}

Config_KV :: struct {
	key: string,
	val: string,
}

Target_Config :: struct {
	backend: Target_Backend,
	profile: Target_Profile,
	cfg:     []Config_KV,
}

Wire_Node :: struct {
	node_id:     u32,
	kind:        u8,
	flags:       u16,
	span_start:  u32,
	span_end:    u32,
	aux_u32:     u32,
	int_val:     i64,
	float_val:   f64,
	text:        string,
	child_start: u32,
	child_len:   u32,
}

Wire_Member_Attr :: struct {
	owner_node_id: u32,
	attr_name:     string,
	args_src:      string,
	span_start:    u32,
	span_end:      u32,
}

Macro_Request :: struct {
	abi_version:        u32,
	phase:              Macro_Phase,
	entry_name:         string,
	macro_module_path:  string,
	target_module_path: string,
	call_span_start:    u32,
	call_span_end:      u32,
	target:             Target_Config,
	invoke_args_src:    string,
	target_source:      string,
	invoke_node_idx:    u32,
	target_node_idx:    u32,
	nodes:              []Wire_Node,
	children:           []u32,
	member_attrs:       []Wire_Member_Attr,
}

Wire_Text_Edit :: struct {
	span_start:  u32,
	span_end:    u32,
	replacement: string,
}

Wire_Diag :: struct {
	severity:   u8,
	code:       string,
	span_start: u32,
	span_end:   u32,
	msg:        string,
	fixes:      []Wire_Text_Edit,
}

Wire_Emitted_Decl :: struct {
	source:           string,
	hygiene:          Hygiene_Mode,
	def_site_idents:  []string,
	call_site_idents: []string,
}

Macro_Response :: struct {
	action:           Response_Action,
	hygiene:          Hygiene_Mode,
	replacement_src:  string,
	def_site_idents:  []string,
	call_site_idents: []string,
	hygienic_imports: []string,
	appended_decls:   []Wire_Emitted_Decl,
	diagnostics:      []Wire_Diag,
}

Wire_Reader :: struct {
	bytes: []u8,
	pos:   u32,
	ok:    bool,
}

wr_u8 :: proc(b: ^base.Byte_Builder, v: u8) {
	base.push_byte(b, v)
}

wr_u16 :: proc(b: ^base.Byte_Builder, v: u16) {
	buf := [2]u8{u8(v), u8(v >> 8)}
	base.push_bytes(b, buf[:])
}

wr_u32 :: proc(b: ^base.Byte_Builder, v: u32) {
	buf := [4]u8{u8(v), u8(v >> 8), u8(v >> 16), u8(v >> 24)}
	base.push_bytes(b, buf[:])
}

wr_u64 :: proc(b: ^base.Byte_Builder, v: u64) {
	wr_u32(b, u32(v))
	wr_u32(b, u32(v >> 32))
}

wr_str :: proc(b: ^base.Byte_Builder, s: string) {
	wr_u32(b, u32(len(s)))
	if len(s) > 0 {
		base.push_string(b, s)
	}
}

rd_u8 :: proc(r: ^Wire_Reader) -> u8 {
	if !r.ok || r.pos >= u32(len(r.bytes)) {
		r.ok = false
		return 0
	}
	v := r.bytes[r.pos]
	r.pos += 1
	return v
}

rd_u16 :: proc(r: ^Wire_Reader) -> u16 {
	lo := u16(rd_u8(r))
	hi := u16(rd_u8(r))
	return lo | (hi << 8)
}

rd_u32 :: proc(r: ^Wire_Reader) -> u32 {
	if !r.ok || r.pos + 4 > u32(len(r.bytes)) {
		r.ok = false
		return 0
	}
	p := r.pos
	r.pos += 4
	return u32(r.bytes[p]) | (u32(r.bytes[p + 1]) << 8) |
		(u32(r.bytes[p + 2]) << 16) | (u32(r.bytes[p + 3]) << 24)
}

rd_u64 :: proc(r: ^Wire_Reader) -> u64 {
	lo := u64(rd_u32(r))
	hi := u64(rd_u32(r))
	return lo | (hi << 32)
}

rd_str_clone :: proc(r: ^Wire_Reader, alloc: mem.Allocator) -> string {
	n := rd_u32(r)
	if !r.ok || r.pos + n > u32(len(r.bytes)) {
		r.ok = false
		return ""
	}
	if n == 0 {
		return ""
	}
	buf, err := make([]u8, int(n), alloc)
	if err != nil {
		r.ok = false
		return ""
	}
	copy(buf, r.bytes[r.pos : r.pos + n])
	r.pos += n
	return string(buf)
}

encode_macro_request :: proc(req: ^Macro_Request, out: ^base.Byte_Builder) {
	assert(req != nil && out != nil)
	wr_u32(out, req.abi_version)
	wr_u8(out, u8(req.phase))
	wr_str(out, req.entry_name)
	wr_str(out, req.macro_module_path)
	wr_str(out, req.target_module_path)
	wr_u32(out, req.call_span_start)
	wr_u32(out, req.call_span_end)
	wr_u8(out, u8(req.target.backend))
	wr_u8(out, u8(req.target.profile))
	wr_u32(out, u32(len(req.target.cfg)))
	for kv in req.target.cfg {
		wr_str(out, kv.key)
		wr_str(out, kv.val)
	}
	wr_str(out, req.invoke_args_src)
	wr_str(out, req.target_source)
	wr_u32(out, req.invoke_node_idx)
	wr_u32(out, req.target_node_idx)
	wr_u32(out, u32(len(req.nodes)))
	for n in req.nodes {
		wr_u32(out, n.node_id)
		wr_u8(out, n.kind)
		wr_u16(out, n.flags)
		wr_u32(out, n.span_start)
		wr_u32(out, n.span_end)
		wr_u32(out, n.aux_u32)
		wr_u64(out, transmute(u64)n.int_val)
		wr_u64(out, transmute(u64)n.float_val)
		wr_str(out, n.text)
		wr_u32(out, n.child_start)
		wr_u32(out, n.child_len)
	}
	wr_u32(out, u32(len(req.children)))
	for ch in req.children {
		wr_u32(out, ch)
	}
	wr_u32(out, u32(len(req.member_attrs)))
	for ma in req.member_attrs {
		wr_u32(out, ma.owner_node_id)
		wr_str(out, ma.attr_name)
		wr_str(out, ma.args_src)
		wr_u32(out, ma.span_start)
		wr_u32(out, ma.span_end)
	}
}

@(private = "file")
rd_str_list :: proc(r: ^Wire_Reader, alloc: mem.Allocator) -> []string {
	cnt := rd_u32(r)
	if !r.ok || cnt > 65536 {
		r.ok = false
		return nil
	}
	if cnt == 0 {
		return nil
	}
	out, err := make([]string, int(cnt), alloc)
	if err != nil {
		r.ok = false
		return nil
	}
	for i := u32(0); i < cnt && r.ok; i += 1 {
		out[i] = rd_str_clone(r, alloc)
	}
	return out
}

decode_macro_response :: proc(
	bytes: []u8,
	alloc: mem.Allocator,
) -> (Macro_Response, bool) {
	r := Wire_Reader{bytes = bytes, pos = 0, ok = true}
	resp: Macro_Response
	act := rd_u8(&r)
	hyg := rd_u8(&r)
	if !r.ok || act > u8(Response_Action.Remove_Target) || hyg > u8(Hygiene_Mode.Def_Site) {
		return {}, false
	}
	resp.action = Response_Action(act)
	resp.hygiene = Hygiene_Mode(hyg)
	resp.replacement_src = rd_str_clone(&r, alloc)
	resp.def_site_idents = rd_str_list(&r, alloc)
	resp.call_site_idents = rd_str_list(&r, alloc)
	resp.hygienic_imports = rd_str_list(&r, alloc)
	dcnt := rd_u32(&r)
	if !r.ok || dcnt > 4096 {
		return {}, false
	}
	if dcnt > 0 {
		decls, err := make([]Wire_Emitted_Decl, int(dcnt), alloc)
		if err != nil { return {}, false }
		for i := u32(0); i < dcnt && r.ok; i += 1 {
			dh := rd_u8(&r)
			if dh > u8(Hygiene_Mode.Def_Site) { r.ok = false; break }
			decls[i] = Wire_Emitted_Decl{
				hygiene          = Hygiene_Mode(dh),
				source           = rd_str_clone(&r, alloc),
				def_site_idents  = rd_str_list(&r, alloc),
				call_site_idents = rd_str_list(&r, alloc),
			}
		}
		resp.appended_decls = decls
	}
	ecnt := rd_u32(&r)
	if !r.ok || ecnt > 4096 {
		return {}, false
	}
	if ecnt > 0 {
		diags, err := make([]Wire_Diag, int(ecnt), alloc)
		if err != nil { return {}, false }
		for i := u32(0); i < ecnt && r.ok; i += 1 {
			diags[i] = decode_wire_diag(&r, alloc)
		}
		resp.diagnostics = diags
	}
	return resp, r.ok
}

@(private = "file")
decode_wire_diag :: proc(r: ^Wire_Reader, alloc: mem.Allocator) -> Wire_Diag {
	d: Wire_Diag
	d.severity = rd_u8(r)
	d.code = rd_str_clone(r, alloc)
	d.span_start = rd_u32(r)
	d.span_end = rd_u32(r)
	d.msg = rd_str_clone(r, alloc)
	fcnt := rd_u32(r)
	if !r.ok || fcnt > 64 {
		r.ok = false
		return {}
	}
	if fcnt > 0 {
		fixes, err := make([]Wire_Text_Edit, int(fcnt), alloc)
		if err != nil { r.ok = false; return {} }
		for i := u32(0); i < fcnt && r.ok; i += 1 {
			fixes[i] = Wire_Text_Edit{
				span_start  = rd_u32(r),
				span_end    = rd_u32(r),
				replacement = rd_str_clone(r, alloc),
			}
		}
		d.fixes = fixes
	}
	return d
}

Ast_Snapshot_Builder :: struct {
	mod:      ^ast.Ast_Module,
	interner: ^lexer.Local_Interner,
	source:   string,
	nodes:    [dynamic]Wire_Node,
	children: [dynamic]u32,
	mattrs:   [dynamic]Wire_Member_Attr,
	alloc:    mem.Allocator,
}

@(private = "file")
snap_sym_text :: proc(sb: ^Ast_Snapshot_Builder, raw: u32) -> string {
	sym := base.Str_Id(raw)
	if sym == base.INVALID_STR {
		return ""
	}
	return lexer.get_interned_slice(sb.interner, sym)
}

@(private = "file")
snap_source_slice :: proc(src: string, span: base.Byte_Span) -> string {
	if int(span.start_bytes) <= int(span.end_bytes) && int(span.end_bytes) <= len(src) {
		return src[span.start_bytes:span.end_bytes]
	}
	return ""
}

@(private = "file")
snap_record_member_attrs :: proc(sb: ^Ast_Snapshot_Builder, nid: base.Node_Id) {
	entries := ast.ast_get_member_attrs(sb.mod)
	for entry in entries {
		if entry.owner_node != nid {
			continue
		}
		ad := ast.ast_get_data(sb.mod, entry.attr_node)
		ex := ast.ast_get_extra_slice(sb.mod, ad.a, ad.b)
		name := snap_sym_text(sb, ex[0]) if len(ex) > 0 else ""
		aspan := ast.ast_get_span(sb.mod, entry.attr_node)
		append(&sb.mattrs, Wire_Member_Attr{
			owner_node_id = u32(nid),
			attr_name     = name,
			args_src      = snap_source_slice(sb.source, aspan),
			span_start    = aspan.start_bytes,
			span_end      = aspan.end_bytes,
		})
	}
}

@(private = "file")
snap_collect_children :: proc(
	sb: ^Ast_Snapshot_Builder,
	nid: base.Node_Id,
	wn: ^Wire_Node,
	out_ids: ^[dynamic]base.Node_Id,
) {
	kind := ast.ast_get_kind(sb.mod, nid)
	data := ast.ast_get_data(sb.mod, nid)
	flags := ast.ast_get_flags(sb.mod, nid)
	if kind == .Ident_Lower || kind == .Ident_Upper || kind == .Field_Accessor ||
		kind == .Pat_Ident || kind == .Ty_Var || kind == .Type_Param {
		wn.text = snap_sym_text(sb, data.a)
		return
	}
	if kind == .Lit_Int || kind == .Pat_Lit_Int {
		wn.int_val = ast.ast_get_i64(sb.mod, data.a) if .Out_Of_Line_Pool in flags else i64(i32(data.a))
		return
	}
	if kind == .Lit_Float || kind == .Pat_Lit_Float {
		wn.float_val = ast.ast_get_f64(sb.mod, data.a)
		return
	}
	if kind == .Lit_Bool || kind == .Pat_Lit_Bool {
		wn.int_val = i64(data.a)
		return
	}
	if kind == .Lit_String || kind == .Pat_Lit_String {
		if .In_Str_Arena in flags {
			wn.text = ast.ast_get_str(sb.mod, base.make_byte_span(data.a, data.b))
		} else {
			wn.text = snap_source_slice(sb.source, base.make_byte_span(data.a, data.b))
		}
		return
	}
	if kind == .Unary_Op {
		wn.aux_u32 = data.b
		append(out_ids, base.Node_Id(data.a))
		return
	}
	if kind == .Binary_Op {
		wn.aux_u32 = data.a
		ex := ast.ast_get_extra_slice(sb.mod, data.b, data.b + 2)
		append(out_ids, base.Node_Id(ex[0]), base.Node_Id(ex[1]))
		return
	}
	snap_collect_children_ext(sb, kind, data, wn, out_ids)
}

@(private = "file")
snap_collect_children_ext :: proc(
	sb: ^Ast_Snapshot_Builder,
	kind: ast.Ast_Kind,
	data: ast.Ast_Data,
	wn: ^Wire_Node,
	out_ids: ^[dynamic]base.Node_Id,
) {
	if kind == .Field_Access {
		wn.text = snap_sym_text(sb, data.b)
		append(out_ids, base.Node_Id(data.a))
		return
	}
	if kind == .Format_Part {
		wn.aux_u32 = data.a
		append(out_ids, base.Node_Id(data.b))
		return
	}
	if kind == .Return_Stmt || kind == .Defer_Stmt || kind == .Use_Expr ||
		kind == .Record_Spread || kind == .Pat_List_Rest || kind == .Type_Alias ||
		kind == .Type_Distinct || kind == .Ty_Effect_Entry || kind == .Paren_Expr ||
		kind == .Loop_Expr {
		append(out_ids, base.Node_Id(data.a))
		return
	}
	if kind == .Import_Decl || kind == .Named_Arg || kind == .Record_Field ||
		kind == .Pat_Record_Field || kind == .Ty_Record_Field || kind == .Param ||
		kind == .Ty_Constraint {
		wn.text = snap_sym_text(sb, data.a)
		append(out_ids, base.Node_Id(data.b))
		return
	}
	if kind == .Field_Decl {
		wn.text = snap_sym_text(sb, data.a)
		ex := ast.ast_get_extra_slice(sb.mod, data.b, data.b + 2)
		append(out_ids, base.Node_Id(ex[0]), base.Node_Id(ex[1]))
		return
	}
	if kind == .Assign || kind == .Bind_Pattern || kind == .Index_Access ||
		kind == .Map_Entry || kind == .Range_Expr || kind == .While_Expr ||
		kind == .Typed_Expr || kind == .Pat_Or || kind == .Value_Clause {
		append(out_ids, base.Node_Id(data.a), base.Node_Id(data.b))
		return
	}
	if kind == .If_Expr || kind == .Match_Arm || kind == .For_Expr {
		ex := ast.ast_get_extra_slice(sb.mod, data.b, data.b + 2)
		append(out_ids, base.Node_Id(data.a), base.Node_Id(ex[0]), base.Node_Id(ex[1]))
		return
	}
	snap_collect_children_extra(sb, kind, data, wn, out_ids)
}

@(private = "file")
snap_collect_children_extra :: proc(
	sb: ^Ast_Snapshot_Builder,
	kind: ast.Ast_Kind,
	data: ast.Ast_Data,
	wn: ^Wire_Node,
	out_ids: ^[dynamic]base.Node_Id,
) {
	if kind == .Path_Expr {
		ex := ast.ast_get_extra_slice(sb.mod, data.a, data.b)
		if len(ex) > 0 {
			wn.text = snap_sym_text(sb, ex[len(ex) - 1])
			wn.aux_u32 = u32(len(ex))
		}
		return
	}
	if kind == .Attr || kind == .Ctor_Decl || kind == .Macro_Invoke {
		ex := ast.ast_get_extra_slice(sb.mod, data.a, data.b)
		if len(ex) > 0 {
			wn.text = snap_sym_text(sb, ex[0])
			for i := 1; i < len(ex); i += 1 {
				append(out_ids, base.Node_Id(ex[i]))
			}
		}
		return
	}
	if kind == .Fn_Decl || kind == .Fn_Sig || kind == .Type_Decl ||
		kind == .Effect_Decl || kind == .Handler_Decl || kind == .Handler_Clause {
		snap_collect_structured(sb, kind, data, wn, out_ids)
		return
	}
	if kind == .Module || kind == .Block || kind == .String_Interp || kind == .Record_Lit ||
		kind == .Tuple_Lit || kind == .List_Lit || kind == .Map_Lit || kind == .Type_Ability ||
		kind == .Type_Record || kind == .Type_Struct || kind == .Type_Variant ||
		kind == .Pat_Record || kind == .Pat_Tuple || kind == .Pat_List || kind == .Ty_Tuple ||
		kind == .Ty_Error_Union || kind == .Use_Handle || kind == .Match_Expr || kind == .Call ||
		kind == .Lambda || kind == .Do_Block || kind == .Handle_Expr || kind == .Use_Bind ||
		kind == .Pat_Ctor || kind == .Ty_Named || kind == .Ty_Fail_Set || kind == .Ty_Record ||
		kind == .Ty_Effect_Row || kind == .Ty_Fn || kind == .Binding_Decl {
		ex := ast.ast_get_extra_slice(sb.mod, data.a, data.b)
		for v in ex {
			append(out_ids, base.Node_Id(v))
		}
	}
}

@(private = "file")
snap_collect_structured :: proc(
	sb: ^Ast_Snapshot_Builder,
	kind: ast.Ast_Kind,
	data: ast.Ast_Data,
	wn: ^Wire_Node,
	out_ids: ^[dynamic]base.Node_Id,
) {
	ex := ast.ast_get_extra_slice(sb.mod, data.a, data.b)
	if len(ex) == 0 {
		return
	}
	sym_count, fixed_count, sec_count: u32 = 1, 0, 0
	if kind == .Fn_Decl {
		sym_count, fixed_count, sec_count = 2, 3, 4
	} else if kind == .Fn_Sig {
		sym_count, fixed_count, sec_count = 1, 2, 3
	} else if kind == .Type_Decl {
		sym_count, fixed_count, sec_count = 1, 1, 2
	} else if kind == .Effect_Decl {
		sym_count, fixed_count, sec_count = 1, 0, 3
	} else if kind == .Handler_Decl {
		sym_count, fixed_count, sec_count = 1, 1, 4
	} else if kind == .Handler_Clause {
		sym_count, fixed_count, sec_count = 3, 2, 0
	}
	wn.text = snap_sym_text(sb, ex[0])
	if u32(len(ex)) < sym_count + fixed_count + sec_count {
		return
	}
	packed: u32 = 0
	for s := u32(0); s < sec_count && s < 4; s += 1 {
		packed |= (ex[sym_count + fixed_count + s] & 0xFF) << (s * 8)
	}
	wn.aux_u32 = packed
	for i := sym_count; i < sym_count + fixed_count; i += 1 {
		append(out_ids, base.Node_Id(ex[i]))
	}
	tail_start := sym_count + fixed_count + sec_count
	for i := tail_start; i < u32(len(ex)); i += 1 {
		append(out_ids, base.Node_Id(ex[i]))
	}
}

snapshot_ast_subtree :: proc(
	sb: ^Ast_Snapshot_Builder,
	nid: base.Node_Id,
	depth: u32 = 0,
) -> u32 {
	if nid == base.INVALID_NODE || depth > 128 {
		return max(u32)
	}
	snap_record_member_attrs(sb, nid)
	span := ast.ast_get_span(sb.mod, nid)
	idx := u32(len(sb.nodes))
	wn := Wire_Node{
		node_id    = u32(nid),
		kind       = u8(ast.ast_get_kind(sb.mod, nid)),
		flags      = transmute(u16)ast.ast_get_flags(sb.mod, nid),
		span_start = span.start_bytes,
		span_end   = span.end_bytes,
	}
	raw_children := make([dynamic]base.Node_Id, sb.alloc)
	defer delete(raw_children)
	snap_collect_children(sb, nid, &wn, &raw_children)
	if wn.text == "" && (ast.ast_get_kind(sb.mod, nid) == .Ty_Named ||
		ast.ast_get_kind(sb.mod, nid) == .Path_Expr ||
		ast.ast_get_kind(sb.mod, nid) == .Format_Part) {
		wn.text = snap_source_slice(sb.source, span)
	}
	append(&sb.nodes, wn)
	child_idxs := make([dynamic]u32, sb.alloc)
	defer delete(child_idxs)
	for cid in raw_children {
		append(&child_idxs, snapshot_ast_subtree(sb, cid, depth + 1))
	}
	cstart := u32(len(sb.children))
	for ci in child_idxs {
		append(&sb.children, ci)
	}
	sb.nodes[idx].child_start = cstart
	sb.nodes[idx].child_len = u32(len(child_idxs))
	return idx
}

format_u32_buf :: proc(v: u32, buf: []u8) -> string {
	return strconv.write_uint(buf, u64(v), 10)
}
