package exp_macro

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

Escape_Mode :: enum u8 {
	No_Escape   = 0,
	Arg_Escape  = 1,
	Global_Heap = 2,
}

Cap_Class :: enum u8 {
	Pure   = 0,
	Sync   = 1,
	Async  = 2,
}

Type_View :: struct {
	type_id:    u32,
	name:       string,
	is_affine:  bool,
	is_second:  bool,
	is_numeric: bool,
	is_string:  bool,
	is_bool:    bool,
}

Fn_Sig_View :: struct {
	name:           string,
	ret_type:       string,
	effects:        []string,
	is_pure:        bool,
	is_async:       bool,
	param_names:    []string,
	param_types:    []string,
}

Local_View :: struct {
	name:        string,
	type_name:   string,
	escape_mode: Escape_Mode,
	is_affine:   bool,
	is_mutated:  bool,
}

Const_Val :: struct {
	kind:     u8,
	int_val:  i64,
	bool_val: bool,
	str_val:  string,
}

Static_Handler_View :: struct {
	effect_name:  string,
	handler_name: string,
	is_static:    bool,
	is_inline:    bool,
}

Attr_Info :: struct {
	name:     string,
	raw_args: string,
}

Field_Info :: struct {
	name:        string,
	type_name:   string,
	has_default: bool,
	is_mut:      bool,
	attrs:       []Attr_Info,
}

Ctor_Info :: struct {
	name:             string,
	tag:              u32,
	has_named_fields: bool,
	attrs:            []Attr_Info,
	fields:           []Field_Info,
}

Type_Info_View :: struct {
	type_name: string,
	kind:      string,
	base_type: string,
	attrs:     []Attr_Info,
	fields:    []Field_Info,
	ctors:     []Ctor_Info,
}

Effect_Op_Param_Info :: struct {
	name:      string,
	type_name: string,
}

Effect_Op_Info :: struct {
	name:       string,
	ret_type:   string,
	effect_row: string,
	attrs:      []Attr_Info,
	params:     []Effect_Op_Param_Info,
}

Effect_Info_View :: struct {
	effect_name: string,
	attrs:       []Attr_Info,
	ops:         []Effect_Op_Info,
}

sema_node_type :: proc(ctx: ^Context, node: Node_Ref) -> (Type_View, bool) {
	if ctx.phase == .Syntax || !ast_valid(ctx, node) {
		return {}, false
	}
	w: Wire_Writer
	wire_writer_init(&w, ctx.arena)
	wr_u8(&w, u8(Sema_Query_Kind.Node_Type))
	wr_u32(&w, ctx.nodes[node].node_id)
	st, payload := host_call_sema(ctx, w.buf[:])
	if st != .Ok || len(payload) == 0 {
		return {}, false
	}
	r := Wire_Reader{bytes = payload, pos = 0, ok = true}
	tv := Type_View{
		type_id = rd_u32(&r),
		name    = rd_str(&r),
	}
	flags := rd_u8(&r)
	tv.is_affine = (flags & 1) != 0
	tv.is_second = (flags & 2) != 0
	tv.is_numeric = (flags & 4) != 0
	tv.is_string = (flags & 8) != 0
	tv.is_bool = (flags & 16) != 0
	return tv, r.ok
}

sema_fn_signature :: proc(ctx: ^Context, fn_name: string) -> (Fn_Sig_View, bool) {
	if ctx.phase == .Syntax || len(fn_name) == 0 {
		return {}, false
	}
	w: Wire_Writer
	wire_writer_init(&w, ctx.arena)
	wr_u8(&w, u8(Sema_Query_Kind.Fn_Signature))
	wr_str(&w, fn_name)
	st, payload := host_call_sema(ctx, w.buf[:])
	if st != .Ok || len(payload) == 0 {
		return {}, false
	}
	r := Wire_Reader{bytes = payload, pos = 0, ok = true}
	sv := Fn_Sig_View{
		name     = rd_str(&r),
		ret_type = rd_str(&r),
	}
	flags := rd_u8(&r)
	sv.is_pure = (flags & 1) != 0
	sv.is_async = (flags & 2) != 0
	ecnt := rd_u32(&r)
	if ecnt > 0 && r.ok {
		effs := make([]string, int(ecnt), ctx.arena)
		for i := u32(0); i < ecnt && r.ok; i += 1 {
			effs[i] = rd_str(&r)
		}
		sv.effects = effs
	}
	pcnt := rd_u32(&r)
	if pcnt > 0 && r.ok {
		pnames := make([]string, int(pcnt), ctx.arena)
		ptypes := make([]string, int(pcnt), ctx.arena)
		for i := u32(0); i < pcnt && r.ok; i += 1 {
			pnames[i] = rd_str(&r)
			ptypes[i] = rd_str(&r)
		}
		sv.param_names = pnames
		sv.param_types = ptypes
	}
	return sv, r.ok
}

sema_escape_mode :: proc(ctx: ^Context, node: Node_Ref) -> (Escape_Mode, bool) {
	if ctx.phase == .Syntax || !ast_valid(ctx, node) {
		return .Global_Heap, false
	}
	w: Wire_Writer
	wire_writer_init(&w, ctx.arena)
	wr_u8(&w, u8(Sema_Query_Kind.Escape_Mode))
	wr_u32(&w, ctx.nodes[node].node_id)
	st, payload := host_call_sema(ctx, w.buf[:])
	if st != .Ok || len(payload) < 1 {
		return .Global_Heap, false
	}
	return Escape_Mode(payload[0]), true
}

sema_local_info :: proc(ctx: ^Context, node: Node_Ref) -> (Local_View, bool) {
	if ctx.phase == .Syntax || !ast_valid(ctx, node) {
		return {}, false
	}
	w: Wire_Writer
	wire_writer_init(&w, ctx.arena)
	wr_u8(&w, u8(Sema_Query_Kind.Local_Info))
	wr_u32(&w, ctx.nodes[node].node_id)
	st, payload := host_call_sema(ctx, w.buf[:])
	if st != .Ok || len(payload) == 0 {
		return {}, false
	}
	r := Wire_Reader{bytes = payload, pos = 0, ok = true}
	lv := Local_View{
		name        = rd_str(&r),
		type_name   = rd_str(&r),
		escape_mode = Escape_Mode(rd_u8(&r)),
	}
	flags := rd_u8(&r)
	lv.is_affine = (flags & 1) != 0
	lv.is_mutated = (flags & 2) != 0
	return lv, r.ok
}

sema_implements :: proc(ctx: ^Context, type_name: string, trait_name: string) -> bool {
	if ctx.phase == .Syntax {
		return false
	}
	w: Wire_Writer
	wire_writer_init(&w, ctx.arena)
	wr_u8(&w, u8(Sema_Query_Kind.Implements_Trait))
	wr_str(&w, type_name)
	wr_str(&w, trait_name)
	st, payload := host_call_sema(ctx, w.buf[:])
	return st == .Ok && len(payload) >= 1 && payload[0] != 0
}

sema_is_const_expr :: proc(ctx: ^Context, node: Node_Ref) -> (Const_Val, bool) {
	if ctx.phase == .Syntax || !ast_valid(ctx, node) {
		return {}, false
	}
	w: Wire_Writer
	wire_writer_init(&w, ctx.arena)
	wr_u8(&w, u8(Sema_Query_Kind.Const_Expr))
	wr_u32(&w, ctx.nodes[node].node_id)
	st, payload := host_call_sema(ctx, w.buf[:])
	if st != .Ok || len(payload) == 0 {
		return {}, false
	}
	r := Wire_Reader{bytes = payload, pos = 0, ok = true}
	cv := Const_Val{kind = rd_u8(&r)}
	if cv.kind == 1 {
		cv.int_val = transmute(i64)rd_u64(&r)
	} else if cv.kind == 2 {
		cv.bool_val = rd_u8(&r) != 0
	} else if cv.kind == 3 {
		cv.str_val = rd_str(&r)
	}
	return cv, r.ok
}

sema_static_handler :: proc(ctx: ^Context, effect_name: string) -> (Static_Handler_View, bool) {
	if ctx.phase != .Specialize && ctx.phase != .Semantic_Transform {
		return {}, false
	}
	w: Wire_Writer
	wire_writer_init(&w, ctx.arena)
	wr_u8(&w, u8(Sema_Query_Kind.Static_Handler))
	wr_str(&w, effect_name)
	st, payload := host_call_sema(ctx, w.buf[:])
	if st != .Ok || len(payload) == 0 {
		return {}, false
	}
	r := Wire_Reader{bytes = payload, pos = 0, ok = true}
	sv := Static_Handler_View{
		effect_name  = rd_str(&r),
		handler_name = rd_str(&r),
	}
	flags := rd_u8(&r)
	sv.is_static = (flags & 1) != 0
	sv.is_inline = (flags & 2) != 0
	return sv, r.ok
}

@(private = "file")
rd_attr_info_slice :: proc(ctx: ^Context, r: ^Wire_Reader) -> []Attr_Info {
	cnt := rd_u32(r)
	if cnt == 0 || !r.ok {
		return nil
	}
	out := make([]Attr_Info, int(cnt), ctx.arena)
	for i := u32(0); i < cnt && r.ok; i += 1 {
		out[i] = Attr_Info{
			name     = rd_str(r),
			raw_args = rd_str(r),
		}
	}
	return out
}

@(private = "file")
rd_field_info_slice :: proc(ctx: ^Context, r: ^Wire_Reader) -> []Field_Info {
	fcnt := rd_u32(r)
	if fcnt == 0 || !r.ok {
		return nil
	}
	fields := make([]Field_Info, int(fcnt), ctx.arena)
	for i := u32(0); i < fcnt && r.ok; i += 1 {
		fname := rd_str(r)
		ftname := rd_str(r)
		flags := rd_u8(r)
		fattrs := rd_attr_info_slice(ctx, r)
		fields[i] = Field_Info{
			name        = fname,
			type_name   = ftname,
			has_default = (flags & 1) != 0,
			is_mut      = (flags & 2) != 0,
			attrs       = fattrs,
		}
	}
	return fields
}

sema_type_info :: proc(ctx: ^Context, type_name: string) -> (Type_Info_View, bool) {
	if ctx.phase == .Syntax || len(type_name) == 0 {
		return {}, false
	}
	w: Wire_Writer
	wire_writer_init(&w, ctx.arena)
	wr_u8(&w, u8(Sema_Query_Kind.Type_Info))
	wr_str(&w, type_name)
	st, payload := host_call_sema(ctx, w.buf[:])
	if st != .Ok || len(payload) == 0 {
		return {}, false
	}
	r := Wire_Reader{bytes = payload, pos = 0, ok = true}
	tv := Type_Info_View{
		type_name = rd_str(&r),
		kind      = rd_str(&r),
		base_type = rd_str(&r),
		attrs     = rd_attr_info_slice(ctx, &r),
		fields    = rd_field_info_slice(ctx, &r),
	}
	if r.ok && int(r.pos) < len(r.bytes) {
		ccnt := rd_u32(&r)
		if ccnt > 0 && r.ok {
			ctors := make([]Ctor_Info, int(ccnt), ctx.arena)
			for i := u32(0); i < ccnt && r.ok; i += 1 {
				cname := rd_str(&r)
				ctag := rd_u32(&r)
				cflags := rd_u8(&r)
				cattrs := rd_attr_info_slice(ctx, &r)
				cfields := rd_field_info_slice(ctx, &r)
				ctors[i] = Ctor_Info{
					name             = cname,
					tag              = ctag,
					has_named_fields = (cflags & 1) != 0,
					attrs            = cattrs,
					fields           = cfields,
				}
			}
			tv.ctors = ctors
		}
	}
	return tv, r.ok
}

sema_effect_info :: proc(ctx: ^Context, effect_name: string) -> (Effect_Info_View, bool) {
	if ctx.phase == .Syntax || len(effect_name) == 0 {
		return {}, false
	}
	w: Wire_Writer
	wire_writer_init(&w, ctx.arena)
	wr_u8(&w, u8(Sema_Query_Kind.Effect_Info))
	wr_str(&w, effect_name)
	st, payload := host_call_sema(ctx, w.buf[:])
	if st != .Ok || len(payload) == 0 {
		return {}, false
	}
	r := Wire_Reader{bytes = payload, pos = 0, ok = true}
	ev := Effect_Info_View{
		effect_name = rd_str(&r),
		attrs       = rd_attr_info_slice(ctx, &r),
	}
	ocnt := rd_u32(&r)
	if ocnt > 0 && r.ok {
		ops := make([]Effect_Op_Info, int(ocnt), ctx.arena)
		for i := u32(0); i < ocnt && r.ok; i += 1 {
			oname := rd_str(&r)
			oret := rd_str(&r)
			oeff := rd_str(&r)
			oattrs := rd_attr_info_slice(ctx, &r)
			pcnt := rd_u32(&r)
			params: []Effect_Op_Param_Info
			if pcnt > 0 && r.ok {
				params = make([]Effect_Op_Param_Info, int(pcnt), ctx.arena)
				for pi := u32(0); pi < pcnt && r.ok; pi += 1 {
					params[pi] = Effect_Op_Param_Info{
						name      = rd_str(&r),
						type_name = rd_str(&r),
					}
				}
			}
			ops[i] = Effect_Op_Info{
				name       = oname,
				ret_type   = oret,
				effect_row = oeff,
				attrs      = oattrs,
				params     = params,
			}
		}
		ev.ops = ops
	}
	return ev, r.ok
}
