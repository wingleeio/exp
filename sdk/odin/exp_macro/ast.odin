package exp_macro

import "core:mem"
import "core:strconv"
import "core:strings"

Ast_Kind :: enum u8 {
	Invalid,
	Error,
	Module,
	Import_Decl,
	Attr,
	Macro_Invoke,
	Fn_Decl,
	Type_Decl,
	Effect_Decl,
	Handler_Decl,
	Binding_Decl,
	Field_Decl,
	Ctor_Decl,
	Fn_Sig,
	Type_Alias,
	Type_Distinct,
	Type_Ability,
	Type_Record,
	Type_Struct,
	Type_Variant,
	Type_Opaque,
	Lit_Int,
	Lit_Float,
	Lit_Bool,
	Lit_String,
	Lit_Unit,
	String_Interp,
	Format_Part,
	Ident_Lower,
	Ident_Upper,
	Wildcard,
	Field_Accessor,
	Unary_Op,
	Binary_Op,
	Assign,
	Bind_Pattern,
	Field_Access,
	Index_Access,
	Call,
	Named_Arg,
	Record_Lit,
	Record_Field,
	Record_Spread,
	Tuple_Lit,
	List_Lit,
	Map_Lit,
	Map_Entry,
	Range_Expr,
	Block,
	If_Expr,
	Match_Expr,
	Match_Arm,
	For_Expr,
	While_Expr,
	Loop_Expr,
	Break_Stmt,
	Continue_Stmt,
	Return_Stmt,
	Defer_Stmt,
	Use_Bind,
	Use_Expr,
	Use_Handle,
	Lambda,
	Do_Block,
	Handle_Expr,
	Handler_Clause,
	Value_Clause,
	Path_Expr,
	Typed_Expr,
	Paren_Expr,
	Pat_Wildcard,
	Pat_Ident,
	Pat_Lit_Int,
	Pat_Lit_Float,
	Pat_Lit_Bool,
	Pat_Lit_String,
	Pat_Unit,
	Pat_Ctor,
	Pat_Record,
	Pat_Record_Field,
	Pat_Tuple,
	Pat_List,
	Pat_List_Rest,
	Pat_Or,
	Ty_Named,
	Ty_Var,
	Ty_Fn,
	Ty_Tuple,
	Ty_Unit,
	Ty_Record,
	Ty_Record_Field,
	Ty_Effect_Row,
	Ty_Effect_Entry,
	Ty_Fail_Set,
	Ty_Error_Union,
	Ty_Constraint,
	Param,
	Type_Param,
}

NODE_FLAG_EXPORTED     :: u16(1 << 0)
NODE_FLAG_RECORD_CALL  :: u16(1 << 6)
NODE_FLAG_IS_METHOD    :: u16(1 << 10)
NODE_FLAG_NEGATIVE_LIT :: u16(1 << 11)
NODE_FLAG_FIELD_MUT    :: u16(1 << 13)

Op_Kind :: enum u8 {
	Or,
	And,
	Not,
	Eq,
	Neq,
	Lt,
	Lte,
	Gt,
	Gte,
	Concat,
	Range_Half,
	Range_Closed,
	Bit_Or,
	Bit_Xor,
	Bit_And,
	Shl,
	Shr,
	Ushr,
	Add,
	Sub,
	Add_Wrap,
	Sub_Wrap,
	Mul,
	Div,
	Mod,
	Mul_Wrap,
	Neg,
	Bit_Not,
}

ast_valid :: proc(ctx: ^Context, ref: Node_Ref) -> bool {
	return u32(ref) < u32(len(ctx.nodes))
}

ast_get :: proc(ctx: ^Context, ref: Node_Ref) -> Ast_Node {
	if !ast_valid(ctx, ref) {
		return {}
	}
	return ctx.nodes[ref]
}

ast_kind :: proc(ctx: ^Context, ref: Node_Ref) -> Ast_Kind {
	return ast_get(ctx, ref).kind
}

ast_span :: proc(ctx: ^Context, ref: Node_Ref) -> Span {
	return ast_get(ctx, ref).span
}

ast_text :: proc(ctx: ^Context, ref: Node_Ref) -> string {
	return ast_get(ctx, ref).text
}

ast_node_id :: proc(ctx: ^Context, ref: Node_Ref) -> u32 {
	return ast_get(ctx, ref).node_id
}

ast_is_exported :: proc(ctx: ^Context, ref: Node_Ref) -> bool {
	return (ast_get(ctx, ref).flags & NODE_FLAG_EXPORTED) != 0
}

ast_children :: proc(ctx: ^Context, ref: Node_Ref) -> []Node_Ref {
	if !ast_valid(ctx, ref) {
		return nil
	}
	n := ctx.nodes[ref]
	if n.child_len == 0 || n.child_start + n.child_len > u32(len(ctx.children)) {
		return nil
	}
	raw := ctx.children[n.child_start : n.child_start + n.child_len]
	return transmute([]Node_Ref)raw
}

ast_member_attrs :: proc(ctx: ^Context, ref: Node_Ref) -> []Member_Attr {
	if !ast_valid(ctx, ref) {
		return nil
	}
	nid := ctx.nodes[ref].node_id
	out := make([dynamic]Member_Attr, ctx.arena)
	for ma in ctx.member_attrs {
		if ma.owner_node_id == nid {
			append(&out, ma)
		}
	}
	return out[:]
}

Field_View :: struct {
	ref:          Node_Ref,
	name:         string,
	type_ref:     Node_Ref,
	default_ref:  Node_Ref,
	is_mut:       bool,
	span:         Span,
	member_attrs: []Member_Attr,
}

Struct_Decl_View :: struct {
	ref:         Node_Ref,
	name:        string,
	is_exported: bool,
	attrs:       []Node_Ref,
	type_params: []Node_Ref,
	fields:      []Field_View,
	span:        Span,
}

Ctor_View :: struct {
	ref:          Node_Ref,
	name:         string,
	payloads:     []Node_Ref,
	span:         Span,
	member_attrs: []Member_Attr,
}

Enum_Decl_View :: struct {
	ref:         Node_Ref,
	name:        string,
	is_exported: bool,
	attrs:       []Node_Ref,
	type_params: []Node_Ref,
	ctors:       []Ctor_View,
	span:        Span,
}

Param_View :: struct {
	ref:      Node_Ref,
	name:     string,
	type_ref: Node_Ref,
	span:     Span,
}

Fn_Decl_View :: struct {
	ref:         Node_Ref,
	name:        string,
	is_exported: bool,
	is_method:   bool,
	ret_type:    Node_Ref,
	eff_row:     Node_Ref,
	body:        Node_Ref,
	attrs:       []Node_Ref,
	type_params: []Node_Ref,
	params:      []Param_View,
	constraints: []Node_Ref,
	span:        Span,
}

ast_struct_decl :: proc(ctx: ^Context, ref: Node_Ref) -> (Struct_Decl_View, bool) {
	if !ast_valid(ctx, ref) || ctx.nodes[ref].kind != .Type_Decl {
		return {}, false
	}
	n := ctx.nodes[ref]
	ch := ast_children(ctx, ref)
	if len(ch) < 1 {
		return {}, false
	}
	body := ch[0]
	bk := ast_kind(ctx, body)
	if bk != .Type_Struct && bk != .Type_Record {
		return {}, false
	}
	attr_cnt := n.aux_u32 & 0xFF
	tp_cnt := (n.aux_u32 >> 8) & 0xFF
	view := Struct_Decl_View{
		ref         = ref,
		name        = n.text,
		is_exported = (n.flags & NODE_FLAG_EXPORTED) != 0,
		span        = n.span,
	}
	off := u32(1)
	if off + attr_cnt <= u32(len(ch)) {
		view.attrs = ch[off : off + attr_cnt]
		off += attr_cnt
	}
	if off + tp_cnt <= u32(len(ch)) {
		view.type_params = ch[off : off + tp_cnt]
	}
	frefs := ast_children(ctx, body)
	fields := make([dynamic]Field_View, ctx.arena)
	for fr in frefs {
		if !ast_valid(ctx, fr) {
			continue
		}
		fn := ctx.nodes[fr]
		if fn.kind != .Field_Decl && fn.kind != .Ty_Record_Field {
			continue
		}
		fch := ast_children(ctx, fr)
		ty_ref := fch[0] if len(fch) >= 1 else INVALID_NODE_REF
		def_ref := fch[1] if len(fch) >= 2 else INVALID_NODE_REF
		append(&fields, Field_View{
			ref          = fr,
			name         = fn.text,
			type_ref     = ty_ref,
			default_ref  = def_ref,
			is_mut       = (fn.flags & NODE_FLAG_FIELD_MUT) != 0,
			span         = fn.span,
			member_attrs = ast_member_attrs(ctx, fr),
		})
	}
	view.fields = fields[:]
	return view, true
}

ast_enum_decl :: proc(ctx: ^Context, ref: Node_Ref) -> (Enum_Decl_View, bool) {
	if !ast_valid(ctx, ref) || ctx.nodes[ref].kind != .Type_Decl {
		return {}, false
	}
	n := ctx.nodes[ref]
	ch := ast_children(ctx, ref)
	if len(ch) < 1 || ast_kind(ctx, ch[0]) != .Type_Variant {
		return {}, false
	}
	attr_cnt := n.aux_u32 & 0xFF
	tp_cnt := (n.aux_u32 >> 8) & 0xFF
	view := Enum_Decl_View{
		ref         = ref,
		name        = n.text,
		is_exported = (n.flags & NODE_FLAG_EXPORTED) != 0,
		span        = n.span,
	}
	off := u32(1)
	if off + attr_cnt <= u32(len(ch)) {
		view.attrs = ch[off : off + attr_cnt]
		off += attr_cnt
	}
	if off + tp_cnt <= u32(len(ch)) {
		view.type_params = ch[off : off + tp_cnt]
	}
	crefs := ast_children(ctx, ch[0])
	ctors := make([dynamic]Ctor_View, ctx.arena)
	for cr in crefs {
		if !ast_valid(ctx, cr) || ctx.nodes[cr].kind != .Ctor_Decl {
			continue
		}
		cn := ctx.nodes[cr]
		append(&ctors, Ctor_View{
			ref          = cr,
			name         = cn.text,
			payloads     = ast_children(ctx, cr),
			span         = cn.span,
			member_attrs = ast_member_attrs(ctx, cr),
		})
	}
	view.ctors = ctors[:]
	return view, true
}

ast_fn_decl :: proc(ctx: ^Context, ref: Node_Ref) -> (Fn_Decl_View, bool) {
	if !ast_valid(ctx, ref) || ctx.nodes[ref].kind != .Fn_Decl {
		return {}, false
	}
	n := ctx.nodes[ref]
	ch := ast_children(ctx, ref)
	if len(ch) < 3 {
		return {}, false
	}
	attr_cnt := n.aux_u32 & 0xFF
	tp_cnt := (n.aux_u32 >> 8) & 0xFF
	param_cnt := (n.aux_u32 >> 16) & 0xFF
	cons_cnt := (n.aux_u32 >> 24) & 0xFF
	view := Fn_Decl_View{
		ref         = ref,
		name        = n.text,
		is_exported = (n.flags & NODE_FLAG_EXPORTED) != 0,
		is_method   = (n.flags & NODE_FLAG_IS_METHOD) != 0,
		ret_type    = ch[0],
		eff_row     = ch[1],
		body        = ch[2],
		span        = n.span,
	}
	off := u32(3)
	if off + attr_cnt <= u32(len(ch)) {
		view.attrs = ch[off : off + attr_cnt]
		off += attr_cnt
	}
	if off + tp_cnt <= u32(len(ch)) {
		view.type_params = ch[off : off + tp_cnt]
		off += tp_cnt
	}
	params := make([dynamic]Param_View, ctx.arena)
	for i := u32(0); i < param_cnt && off < u32(len(ch)); i += 1 {
		pr := ch[off]
		off += 1
		if ast_valid(ctx, pr) {
			pn := ctx.nodes[pr]
			pch := ast_children(ctx, pr)
			ty := pch[0] if len(pch) >= 1 else INVALID_NODE_REF
			append(&params, Param_View{ref = pr, name = pn.text, type_ref = ty, span = pn.span})
		}
	}
	view.params = params[:]
	if off + cons_cnt <= u32(len(ch)) {
		view.constraints = ch[off : off + cons_cnt]
	}
	return view, true
}

Distinct_Decl_View :: struct {
	ref:         Node_Ref,
	name:        string,
	is_exported: bool,
	attrs:       []Node_Ref,
	type_params: []Node_Ref,
	base_ref:    Node_Ref,
	span:        Span,
}

ast_distinct_decl :: proc(ctx: ^Context, ref: Node_Ref) -> (Distinct_Decl_View, bool) {
	if !ast_valid(ctx, ref) || ctx.nodes[ref].kind != .Type_Decl {
		return {}, false
	}
	n := ctx.nodes[ref]
	ch := ast_children(ctx, ref)
	if len(ch) < 1 || ast_kind(ctx, ch[0]) != .Type_Distinct {
		return {}, false
	}
	dch := ast_children(ctx, ch[0])
	base_ref := dch[0] if len(dch) >= 1 else INVALID_NODE_REF
	attr_cnt := n.aux_u32 & 0xFF
	tp_cnt := (n.aux_u32 >> 8) & 0xFF
	view := Distinct_Decl_View{
		ref         = ref,
		name        = n.text,
		is_exported = (n.flags & NODE_FLAG_EXPORTED) != 0,
		base_ref    = base_ref,
		span        = n.span,
	}
	off := u32(1)
	if off + attr_cnt <= u32(len(ch)) {
		view.attrs = ch[off : off + attr_cnt]
		off += attr_cnt
	}
	if off + tp_cnt <= u32(len(ch)) {
		view.type_params = ch[off : off + tp_cnt]
	}
	return view, true
}

Effect_Op_View :: struct {
	ref:          Node_Ref,
	name:         string,
	ret_type:     Node_Ref,
	eff_row:      Node_Ref,
	type_params:  []Node_Ref,
	params:       []Param_View,
	member_attrs: []Member_Attr,
	span:         Span,
}

Effect_Decl_View :: struct {
	ref:         Node_Ref,
	name:        string,
	is_exported: bool,
	attrs:       []Node_Ref,
	type_params: []Node_Ref,
	ops:         []Effect_Op_View,
	span:        Span,
}

ast_effect_decl :: proc(ctx: ^Context, ref: Node_Ref) -> (Effect_Decl_View, bool) {
	if !ast_valid(ctx, ref) || ctx.nodes[ref].kind != .Effect_Decl {
		return {}, false
	}
	n := ctx.nodes[ref]
	ch := ast_children(ctx, ref)
	attr_cnt := n.aux_u32 & 0xFF
	tp_cnt := (n.aux_u32 >> 8) & 0xFF
	op_cnt := (n.aux_u32 >> 16) & 0xFF
	view := Effect_Decl_View{
		ref         = ref,
		name        = n.text,
		is_exported = (n.flags & NODE_FLAG_EXPORTED) != 0,
		span        = n.span,
	}
	off := u32(0)
	if off + attr_cnt <= u32(len(ch)) {
		view.attrs = ch[off : off + attr_cnt]
		off += attr_cnt
	}
	if off + tp_cnt <= u32(len(ch)) {
		view.type_params = ch[off : off + tp_cnt]
		off += tp_cnt
	}
	ops := make([dynamic]Effect_Op_View, ctx.arena)
	for i := u32(0); i < op_cnt && off < u32(len(ch)); i += 1 {
		op_ref := ch[off]
		off += 1
		if !ast_valid(ctx, op_ref) || ctx.nodes[op_ref].kind != .Fn_Sig {
			continue
		}
		on := ctx.nodes[op_ref]
		och := ast_children(ctx, op_ref)
		ret_ty := och[0] if len(och) >= 1 else INVALID_NODE_REF
		eff_rw := och[1] if len(och) >= 2 else INVALID_NODE_REF
		otp_cnt := on.aux_u32 & 0xFF
		oparam_cnt := (on.aux_u32 >> 8) & 0xFF
		poff := u32(2)
		otps: []Node_Ref
		if poff + otp_cnt <= u32(len(och)) {
			otps = och[poff : poff + otp_cnt]
			poff += otp_cnt
		}
		params := make([dynamic]Param_View, ctx.arena)
		for pi := u32(0); pi < oparam_cnt && poff < u32(len(och)); pi += 1 {
			pr := och[poff]
			poff += 1
			if ast_valid(ctx, pr) {
				pn := ctx.nodes[pr]
				pch := ast_children(ctx, pr)
				pty := pch[0] if len(pch) >= 1 else INVALID_NODE_REF
				append(&params, Param_View{
					ref = pr, name = pn.text, type_ref = pty, span = pn.span,
				})
			}
		}
		append(&ops, Effect_Op_View{
			ref          = op_ref,
			name         = on.text,
			ret_type     = ret_ty,
			eff_row      = eff_rw,
			type_params  = otps,
			params       = params[:],
			member_attrs = ast_member_attrs(ctx, op_ref),
			span         = on.span,
		})
	}
	view.ops = ops[:]
	return view, true
}

@(private = "file")
attr_split_top_level_args :: proc(ctx: ^Context, raw: string) -> []string {
	trimmed := strings.trim_space(raw)
	if len(trimmed) == 0 {
		return nil
	}
	parts := make([dynamic]string, ctx.arena)
	start := 0
	depth := 0
	i := 0
	for i < len(trimmed) {
		c := trimmed[i]
		if c == '\'' && i + 2 < len(trimmed) && trimmed[i + 1] == '\'' && trimmed[i + 2] == '\'' {
			i += 3
			for i + 2 < len(trimmed) {
				if trimmed[i] == '\'' && trimmed[i + 1] == '\'' && trimmed[i + 2] == '\'' {
					i += 3
					break
				}
				i += 1
			}
			continue
		}
		if c == '"' {
			i += 1
			for i < len(trimmed) {
				if trimmed[i] == '\\' && i + 1 < len(trimmed) {
					i += 2
					continue
				}
				if trimmed[i] == '"' {
					i += 1
					break
				}
				i += 1
			}
			continue
		}
		if c == '(' || c == '[' || c == '{' {
			depth += 1
		} else if (c == ')' || c == ']' || c == '}') && depth > 0 {
			depth -= 1
		} else if c == ',' && depth == 0 {
			seg := strings.trim_space(trimmed[start:i])
			if len(seg) > 0 {
				append(&parts, seg)
			}
			start = i + 1
		}
		i += 1
	}
	if start < len(trimmed) {
		seg := strings.trim_space(trimmed[start:])
		if len(seg) > 0 {
			append(&parts, seg)
		}
	}
	return parts[:]
}

@(private = "file")
attr_split_named_arg :: proc(seg: string) -> (key: string, val: string, is_named: bool) {
	i := 0
	for i < len(seg) {
		c := seg[i]
		if (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_' ||
			(i > 0 && c >= '0' && c <= '9') {
			i += 1
			continue
		}
		break
	}
	if i == 0 || i >= len(seg) {
		return "", seg, false
	}
	key_end := i
	for i < len(seg) && (seg[i] == ' ' || seg[i] == '\t') {
		i += 1
	}
	if i < len(seg) && (seg[i] == ':' || seg[i] == '=') {
		return seg[:key_end], strings.trim_space(seg[i + 1:]), true
	}
	return "", seg, false
}

@(private = "file")
attr_parse_string_val :: proc(ctx: ^Context, val: string) -> (string, bool) {
	s := strings.trim_space(val)
	if len(s) >= 6 && strings.has_prefix(s, "'''") && strings.has_suffix(s, "'''") {
		copied, _ := strings.clone(s[3 : len(s) - 3], ctx.arena)
		return copied, true
	}
	if len(s) < 2 || s[0] != '"' || s[len(s) - 1] != '"' {
		return "", false
	}
	inner := s[1 : len(s) - 1]
	out := make([dynamic]u8, 0, len(inner), ctx.arena)
	i := 0
	for i < len(inner) {
		if inner[i] == '\\' && i + 1 < len(inner) {
			nxt := inner[i + 1]
			if nxt == '"' || nxt == '\\' || nxt == '{' || nxt == '}' || nxt == '$' {
				append(&out, nxt)
				i += 2
				continue
			}
			if nxt == 'n' {
				append(&out, '\n')
				i += 2
				continue
			}
			if nxt == 't' {
				append(&out, '\t')
				i += 2
				continue
			}
			if nxt == 'r' {
				append(&out, '\r')
				i += 2
				continue
			}
		}
		append(&out, inner[i])
		i += 1
	}
	return string(out[:]), true
}

@(private = "file")
attr_parse_int_val :: proc(val: string) -> (i64, bool) {
	s := strings.trim_space(val)
	if len(s) == 0 {
		return 0, false
	}
	return strconv.parse_i64_of_base(s, 10)
}

attr_node_named_string :: proc(ctx: ^Context, attr_ref: Node_Ref, key: string) -> (string, bool) {
	if !ast_valid(ctx, attr_ref) {
		return "", false
	}
	for ch in ast_children(ctx, attr_ref) {
		if ast_valid(ctx, ch) && ctx.nodes[ch].kind == .Named_Arg && ctx.nodes[ch].text == key {
			ach := ast_children(ctx, ch)
			if len(ach) > 0 {
				return ast_lit_string(ctx, ach[0])
			}
		}
	}
	return "", false
}

attr_raw_named_string :: proc(ctx: ^Context, raw_args: string, key: string) -> (string, bool) {
	for seg in attr_split_top_level_args(ctx, raw_args) {
		k, v, named := attr_split_named_arg(seg)
		if named && k == key {
			return attr_parse_string_val(ctx, v)
		}
	}
	return "", false
}

attr_node_named_int :: proc(ctx: ^Context, attr_ref: Node_Ref, key: string) -> (i64, bool) {
	if !ast_valid(ctx, attr_ref) {
		return 0, false
	}
	for ch in ast_children(ctx, attr_ref) {
		if ast_valid(ctx, ch) && ctx.nodes[ch].kind == .Named_Arg && ctx.nodes[ch].text == key {
			ach := ast_children(ctx, ch)
			if len(ach) > 0 {
				return ast_lit_int(ctx, ach[0])
			}
		}
	}
	return 0, false
}

attr_raw_named_int :: proc(ctx: ^Context, raw_args: string, key: string) -> (i64, bool) {
	for seg in attr_split_top_level_args(ctx, raw_args) {
		k, v, named := attr_split_named_arg(seg)
		if named && k == key {
			return attr_parse_int_val(v)
		}
	}
	return 0, false
}

attr_node_pos_string :: proc(ctx: ^Context, attr_ref: Node_Ref, index := 0) -> (string, bool) {
	if !ast_valid(ctx, attr_ref) || index < 0 {
		return "", false
	}
	pos := 0
	for ch in ast_children(ctx, attr_ref) {
		if !ast_valid(ctx, ch) || ctx.nodes[ch].kind == .Named_Arg {
			continue
		}
		if pos == index {
			return ast_lit_string(ctx, ch)
		}
		pos += 1
	}
	return "", false
}

attr_raw_pos_string :: proc(ctx: ^Context, raw_args: string, index := 0) -> (string, bool) {
	if index < 0 {
		return "", false
	}
	pos := 0
	for seg in attr_split_top_level_args(ctx, raw_args) {
		_, _, named := attr_split_named_arg(seg)
		if named {
			continue
		}
		if pos == index {
			return attr_parse_string_val(ctx, seg)
		}
		pos += 1
	}
	return "", false
}

attr_node_pos_int :: proc(ctx: ^Context, attr_ref: Node_Ref, index := 0) -> (i64, bool) {
	if !ast_valid(ctx, attr_ref) || index < 0 {
		return 0, false
	}
	pos := 0
	for ch in ast_children(ctx, attr_ref) {
		if !ast_valid(ctx, ch) || ctx.nodes[ch].kind == .Named_Arg {
			continue
		}
		if pos == index {
			return ast_lit_int(ctx, ch)
		}
		pos += 1
	}
	return 0, false
}

attr_raw_pos_int :: proc(ctx: ^Context, raw_args: string, index := 0) -> (i64, bool) {
	if index < 0 {
		return 0, false
	}
	pos := 0
	for seg in attr_split_top_level_args(ctx, raw_args) {
		_, _, named := attr_split_named_arg(seg)
		if named {
			continue
		}
		if pos == index {
			return attr_parse_int_val(seg)
		}
		pos += 1
	}
	return 0, false
}

attr_named_string :: proc {
	attr_node_named_string,
	attr_raw_named_string,
}

attr_named_int :: proc {
	attr_node_named_int,
	attr_raw_named_int,
}

attr_pos_string :: proc {
	attr_node_pos_string,
	attr_raw_pos_string,
}

attr_pos_int :: proc {
	attr_node_pos_int,
	attr_raw_pos_int,
}

ast_type_name :: proc(ctx: ^Context, ref: Node_Ref) -> string {
	if !ast_valid(ctx, ref) {
		return ""
	}
	n := ctx.nodes[ref]
	if len(n.text) > 0 {
		return n.text
	}
	ch := ast_children(ctx, ref)
	if len(ch) > 0 {
		return ast_type_name(ctx, ch[0])
	}
	return ""
}

ast_node_source :: proc(ctx: ^Context, ref: Node_Ref) -> string {
	if !ast_valid(ctx, ref) || !ast_valid(ctx, ctx.target_node) {
		return ""
	}
	root_span := ctx.nodes[ctx.target_node].span
	ns := ctx.nodes[ref].span
	if ns.start < root_span.start || ns.end > root_span.end {
		return ""
	}
	rel_s := ns.start - root_span.start
	rel_e := ns.end - root_span.start
	if int(rel_e) <= len(ctx.target_source) {
		return ctx.target_source[rel_s:rel_e]
	}
	return ""
}

Record_Field_View :: struct {
	ref:   Node_Ref,
	name:  string,
	value: Node_Ref,
	span:  Span,
}

Record_Lit_View :: struct {
	ref:     Node_Ref,
	fields:  []Record_Field_View,
	spreads: []Node_Ref,
	span:    Span,
}

Call_Arg_View :: struct {
	ref:      Node_Ref,
	name:     string,
	is_named: bool,
	value:    Node_Ref,
	span:     Span,
}

Call_View :: struct {
	ref:            Node_Ref,
	callee:         Node_Ref,
	callee_name:    string,
	is_record_call: bool,
	record_ref:     Node_Ref,
	args:           []Call_Arg_View,
	span:           Span,
}

ast_record_lit :: proc(ctx: ^Context, ref: Node_Ref) -> (Record_Lit_View, bool) {
	if !ast_valid(ctx, ref) || ctx.nodes[ref].kind != .Record_Lit {
		return {}, false
	}
	ch := ast_children(ctx, ref)
	f_out := make([dynamic]Record_Field_View, 0, len(ch), ctx.arena)
	s_out := make([dynamic]Node_Ref, ctx.arena)
	for c in ch {
		if !ast_valid(ctx, c) {
			continue
		}
		ck := ctx.nodes[c].kind
		if ck == .Record_Field {
			fch := ast_children(ctx, c)
			val := fch[0] if len(fch) > 0 else INVALID_NODE_REF
			append(&f_out, Record_Field_View{
				ref   = c,
				name  = ctx.nodes[c].text,
				value = val,
				span  = ctx.nodes[c].span,
			})
		} else if ck == .Record_Spread {
			sch := ast_children(ctx, c)
			if len(sch) > 0 {
				append(&s_out, sch[0])
			}
		}
	}
	return Record_Lit_View{
		ref     = ref,
		fields  = f_out[:],
		spreads = s_out[:],
		span    = ctx.nodes[ref].span,
	}, true
}

ast_call :: proc(ctx: ^Context, ref: Node_Ref) -> (Call_View, bool) {
	if !ast_valid(ctx, ref) || ctx.nodes[ref].kind != .Call {
		return {}, false
	}
	n := ctx.nodes[ref]
	ch := ast_children(ctx, ref)
	if len(ch) < 1 {
		return {}, false
	}
	callee := ch[0]
	cname := strings.trim_space(ast_node_source(ctx, callee))
	if len(cname) == 0 {
		cname = ast_text(ctx, callee)
	}
	is_rec := (n.flags & NODE_FLAG_RECORD_CALL) != 0
	view := Call_View{
		ref            = ref,
		callee         = callee,
		callee_name    = cname,
		is_record_call = is_rec,
		record_ref     = INVALID_NODE_REF,
		span           = n.span,
	}
	if is_rec && len(ch) >= 2 && ast_valid(ctx, ch[1]) && ctx.nodes[ch[1]].kind == .Record_Lit {
		view.record_ref = ch[1]
		if rv, rok := ast_record_lit(ctx, ch[1]); rok && len(rv.fields) > 0 {
			args := make([]Call_Arg_View, len(rv.fields), ctx.arena)
			for f, i in rv.fields {
				args[i] = Call_Arg_View{
					ref      = f.ref,
					name     = f.name,
					is_named = true,
					value    = f.value,
					span     = f.span,
				}
			}
			view.args = args
		}
		return view, true
	}
	if len(ch) > 1 {
		args := make([]Call_Arg_View, len(ch) - 1, ctx.arena)
		for i := 1; i < len(ch); i += 1 {
			a := ch[i]
			if ast_valid(ctx, a) && ctx.nodes[a].kind == .Named_Arg {
				ach := ast_children(ctx, a)
				val := ach[0] if len(ach) > 0 else INVALID_NODE_REF
				args[i - 1] = Call_Arg_View{
					ref      = a,
					name     = ctx.nodes[a].text,
					is_named = true,
					value    = val,
					span     = ctx.nodes[a].span,
				}
			} else {
				args[i - 1] = Call_Arg_View{
					ref      = a,
					is_named = false,
					value    = a,
					span     = ast_span(ctx, a),
				}
			}
		}
		view.args = args
	}
	return view, true
}

@(private = "file")
ast_unwrap_paren :: proc(ctx: ^Context, ref: Node_Ref) -> Node_Ref {
	cur := ref
	for step := 0; step < 16 && ast_valid(ctx, cur) && ctx.nodes[cur].kind == .Paren_Expr; step += 1 {
		ch := ast_children(ctx, cur)
		if len(ch) == 0 {
			break
		}
		cur = ch[0]
	}
	return cur
}

ast_unary_op :: proc(ctx: ^Context, ref: Node_Ref) -> (op: Op_Kind, operand: Node_Ref, ok: bool) {
	u := ast_unwrap_paren(ctx, ref)
	if !ast_valid(ctx, u) || ctx.nodes[u].kind != .Unary_Op {
		return .Or, INVALID_NODE_REF, false
	}
	ch := ast_children(ctx, u)
	if len(ch) < 1 {
		return .Or, INVALID_NODE_REF, false
	}
	return Op_Kind(ctx.nodes[u].aux_u32), ch[0], true
}

ast_lit_int :: proc(ctx: ^Context, ref: Node_Ref) -> (i64, bool) {
	u := ast_unwrap_paren(ctx, ref)
	if !ast_valid(ctx, u) {
		return 0, false
	}
	k := ctx.nodes[u].kind
	if k == .Lit_Int || k == .Pat_Lit_Int {
		return ctx.nodes[u].int_val, true
	}
	if k == .Unary_Op && Op_Kind(ctx.nodes[u].aux_u32) == .Neg {
		ch := ast_children(ctx, u)
		if len(ch) >= 1 {
			if iv, ok := ast_lit_int(ctx, ch[0]); ok {
				return -iv, true
			}
		}
	}
	return 0, false
}

ast_lit_float :: proc(ctx: ^Context, ref: Node_Ref) -> (f64, bool) {
	u := ast_unwrap_paren(ctx, ref)
	if !ast_valid(ctx, u) {
		return 0, false
	}
	k := ctx.nodes[u].kind
	if k == .Lit_Float || k == .Pat_Lit_Float {
		return ctx.nodes[u].float_val, true
	}
	if k == .Unary_Op && Op_Kind(ctx.nodes[u].aux_u32) == .Neg {
		ch := ast_children(ctx, u)
		if len(ch) >= 1 {
			if fv, ok := ast_lit_float(ctx, ch[0]); ok {
				return -fv, true
			}
		}
	}
	return 0, false
}

ast_lit_bool :: proc(ctx: ^Context, ref: Node_Ref) -> (bool, bool) {
	u := ast_unwrap_paren(ctx, ref)
	if !ast_valid(ctx, u) {
		return false, false
	}
	k := ctx.nodes[u].kind
	if k == .Lit_Bool || k == .Pat_Lit_Bool {
		return ctx.nodes[u].int_val != 0, true
	}
	return false, false
}

ast_lit_string :: proc(ctx: ^Context, ref: Node_Ref) -> (string, bool) {
	u := ast_unwrap_paren(ctx, ref)
	if !ast_valid(ctx, u) {
		return "", false
	}
	k := ctx.nodes[u].kind
	if k == .Lit_String || k == .Pat_Lit_String {
		return ctx.nodes[u].text, true
	}
	return "", false
}

ast_node_count :: proc(ctx: ^Context) -> u32 {
	return u32(len(ctx.nodes))
}

ast_walk :: proc(
	ctx: ^Context,
	root: Node_Ref,
	visit: proc(ctx: ^Context, ref: Node_Ref, ud: rawptr),
	ud: rawptr = nil,
) {
	if !ast_valid(ctx, root) || visit == nil {
		return
	}
	stack := make([dynamic]Node_Ref, 0, 64, ctx.arena)
	append(&stack, root)
	for len(stack) > 0 {
		cur := stack[len(stack) - 1]
		pop(&stack)
		if !ast_valid(ctx, cur) {
			continue
		}
		visit(ctx, cur, ud)
		ch := ast_children(ctx, cur)
		for i := len(ch) - 1; i >= 0; i -= 1 {
			if ast_valid(ctx, ch[i]) {
				append(&stack, ch[i])
			}
		}
	}
}

ast_find_all_kind :: proc(ctx: ^Context, kind: Ast_Kind) -> []Node_Ref {
	out := make([dynamic]Node_Ref, ctx.arena)
	for n, idx in ctx.nodes {
		if n.kind == kind {
			append(&out, Node_Ref(idx))
		}
	}
	return out[:]
}

Code_Builder :: struct {
	ctx: ^Context,
	buf: [dynamic]u8,
}

code_builder_init :: proc(cb: ^Code_Builder, ctx: ^Context, cap_hint := 256) {
	cb^ = Code_Builder{
		ctx = ctx,
		buf = make([dynamic]u8, 0, cap_hint, ctx.arena),
	}
}

cb_str :: proc(cb: ^Code_Builder, s: string) {
	if len(s) > 0 {
		append(&cb.buf, ..transmute([]u8)s)
	}
}

cb_byte :: proc(cb: ^Code_Builder, b: u8) {
	append(&cb.buf, b)
}

cb_line :: proc(cb: ^Code_Builder, s: string) {
	cb_str(cb, s)
	cb_byte(cb, '\n')
}

cb_i64 :: proc(cb: ^Code_Builder, v: i64) {
	tmp: [32]u8
	s := strconv.write_int(tmp[:], v, 10)
	cb_str(cb, s)
}

cb_u32 :: proc(cb: ^Code_Builder, v: u32) {
	tmp: [32]u8
	s := strconv.write_uint(tmp[:], u64(v), 10)
	cb_str(cb, s)
}

cb_quoted :: proc(cb: ^Code_Builder, s: string) {
	cb_byte(cb, '"')
	for i := 0; i < len(s); i += 1 {
		c := s[i]
		if c == '"' {
			cb_str(cb, "\\\"")
		} else if c == '\\' {
			cb_str(cb, "\\\\")
		} else if c == '\n' {
			cb_str(cb, "\\n")
		} else if c == '\r' {
			cb_str(cb, "\\r")
		} else if c == '\t' {
			cb_str(cb, "\\t")
		} else if c == '{' {
			cb_str(cb, "\\{")
		} else if c == '}' {
			cb_str(cb, "\\}")
		} else {
			cb_byte(cb, c)
		}
	}
	cb_byte(cb, '"')
}

cb_string :: proc(cb: ^Code_Builder) -> string {
	return string(cb.buf[:])
}

ident_hygienic :: proc(ctx: ^Context, base_name: string) -> string {
	ctx.hygiene_counter += 1
	tmp: [32]u8
	num := strconv.write_uint(tmp[:], u64(ctx.hygiene_counter), 10)
	name := strings.concatenate({"m_", base_name, "_", num}, ctx.arena)
	append(&ctx.def_site_idents, name)
	return name
}

ident_call_site :: proc(ctx: ^Context, name: string) -> string {
	copied, _ := strings.clone(name, ctx.arena)
	append(&ctx.call_site_idents, copied)
	return copied
}

add_hygienic_import :: proc(ctx: ^Context, alias: string, module_path: string) {
	if len(module_path) == 0 {
		return
	}
	entry := module_path
	if len(alias) > 0 {
		entry = strings.concatenate({alias, "=", module_path}, ctx.arena)
	}
	for imp in ctx.hygienic_imports {
		if imp == entry {
			return
		}
	}
	append(&ctx.hygienic_imports, entry)
}

ref_self_module :: proc(ctx: ^Context, export_name: string) -> string {
	if len(ctx.macro_module_path) > 0 {
		found := false
		for imp in ctx.hygienic_imports {
			if imp == ctx.macro_module_path {
				found = true
				break
			}
		}
		if !found {
			append(&ctx.hygienic_imports, ctx.macro_module_path)
		}
	}
	copied, _ := strings.clone(export_name, ctx.arena)
	append(&ctx.def_site_idents, copied)
	return copied
}

set_replacement :: proc(ctx: ^Context, src: string, hygiene: Hygiene_Mode = .Mixed_Site) {
	ctx.action = .Replace_Target
	ctx.hygiene = hygiene
	ctx.replacement_src, _ = strings.clone(src, ctx.arena)
}

remove_target :: proc(ctx: ^Context) {
	ctx.action = .Remove_Target
}

append_decl :: proc(
	ctx: ^Context,
	src: string,
	hygiene: Hygiene_Mode = .Mixed_Site,
	def_idents: []string = nil,
	call_idents: []string = nil,
) {
	copied, _ := strings.clone(src, ctx.arena)
	append(&ctx.appended_decls, Emitted_Decl{
		source           = copied,
		hygiene          = hygiene,
		def_site_idents  = def_idents,
		call_site_idents = call_idents,
	})
}

Splice :: struct {
	placeholder: string,
	value:       string,
}

quote_apply_splices :: proc(ctx: ^Context, tmpl: string, splices: []Splice) -> string {
	out := make([dynamic]u8, 0, len(tmpl) + 64, ctx.arena)
	i := 0
	for i < len(tmpl) {
		matched := false
		if tmpl[i] == '$' {
			for sp in splices {
				key := sp.placeholder
				if len(key) > 0 && i + 1 + len(key) <= len(tmpl) &&
					tmpl[i + 1 : i + 1 + len(key)] == key {
					append(&out, ..transmute([]u8)sp.value)
					i += 1 + len(key)
					matched = true
					break
				}
			}
		}
		if !matched {
			append(&out, tmpl[i])
			i += 1
		}
	}
	return string(out[:])
}

quote_expr :: proc(ctx: ^Context, tmpl: string, splices: ..Splice) -> (string, bool) {
	expanded := quote_apply_splices(ctx, tmpl, splices)
	st, _ := host_parse_checked(ctx, 0, expanded)
	return expanded, st == .Ok
}

quote_decls :: proc(ctx: ^Context, tmpl: string, splices: ..Splice) -> (string, bool) {
	expanded := quote_apply_splices(ctx, tmpl, splices)
	st, _ := host_parse_checked(ctx, 1, expanded)
	return expanded, st == .Ok
}

_keep_mem_import :: proc() {
	_ = mem.zero_slice
}
