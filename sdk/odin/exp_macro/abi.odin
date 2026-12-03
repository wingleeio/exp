package exp_macro

import "base:intrinsics"
import "base:runtime"
import "core:mem"

ABI_VERSION :: u32(1)

Phase :: enum u8 {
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

Host_Status :: enum u8 {
	Ok          = 0,
	Not_Found   = 1,
	Denied      = 2,
	Invalid_Arg = 3,
	Parse_Error = 4,
}

Diag_Severity :: enum u8 {
	Error   = 0,
	Warning = 1,
	Note    = 2,
}

Span :: struct {
	start: u32,
	end:   u32,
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

Node_Ref :: distinct u32
INVALID_NODE_REF :: Node_Ref(max(u32))

Ast_Node :: struct {
	node_id:     u32,
	kind:        Ast_Kind,
	flags:       u16,
	span:        Span,
	aux_u32:     u32,
	int_val:     i64,
	float_val:   f64,
	text:        string,
	child_start: u32,
	child_len:   u32,
}

Member_Attr :: struct {
	owner_node_id: u32,
	attr_name:     string,
	args_src:      string,
	span:          Span,
}

Text_Edit :: struct {
	span:        Span,
	replacement: string,
}

Fix_Edit :: Text_Edit

Diagnostic :: struct {
	severity: Diag_Severity,
	code:     string,
	span:     Span,
	msg:      string,
	fixes:    []Text_Edit,
}

Emitted_Decl :: struct {
	source:           string,
	hygiene:          Hygiene_Mode,
	def_site_idents:  []string,
	call_site_idents: []string,
}

Mock_Host_Callbacks :: struct {
	user_data:      rawptr,
	query_sema:     proc(ud: rawptr, req: []u8, alloc: mem.Allocator) -> (Host_Status, []u8),
	read_file:      proc(ud: rawptr, path: string, alloc: mem.Allocator) -> (Host_Status, []u8),
	read_env:       proc(ud: rawptr, name: string, alloc: mem.Allocator) -> (Host_Status, string),
	parse_fragment: proc(ud: rawptr, kind: u32, src: string, alloc: mem.Allocator) -> (Host_Status, string),
}

Context :: struct {
	arena:              mem.Allocator,
	phase:              Phase,
	entry_name:         string,
	macro_module_path:  string,
	target_module_path: string,
	call_span:          Span,
	target:             Target_Config,
	invoke_args_src:    string,
	target_source:      string,
	invoke_node:        Node_Ref,
	target_node:        Node_Ref,
	nodes:              []Ast_Node,
	children:           []u32,
	member_attrs:       []Member_Attr,

	action:             Response_Action,
	hygiene:            Hygiene_Mode,
	replacement_src:    string,
	def_site_idents:    [dynamic]string,
	call_site_idents:   [dynamic]string,
	hygienic_imports:   [dynamic]string,
	appended_decls:     [dynamic]Emitted_Decl,
	diagnostics:        [dynamic]Diagnostic,
	hygiene_counter:    u32,
	mock_host:          ^Mock_Host_Callbacks,
}

Macro_Handler_Fn :: proc(ctx: ^Context)

when ODIN_ARCH == .wasm32 {
	@(private = "file")
	wasm_heap_base: [262144]u8

	@(private = "file")
	wasm_heap_off: uint

	@(private = "file")
	wasm_grown_base: uintptr

	@(private = "file")
	wasm_grown_off: uint

	@(private = "file")
	wasm_grown_cap: uint

	@(private = "file")
	wasm_bump_alloc_bytes :: proc "contextless" (
		size: int,
		align: int,
	) -> ([]u8, runtime.Allocator_Error) {
		a := uint(align) if align > 8 else uint(8)
		sz := uint(size) if size > 0 else uint(0)
		if sz == 0 {
			return nil, nil
		}
		if wasm_grown_base == 0 {
			off := (wasm_heap_off + a - 1) & ~(a - 1)
			if off + sz <= uint(len(wasm_heap_base)) {
				wasm_heap_off = off + sz
				return wasm_heap_base[off : off + sz], nil
			}
		}
		off := (wasm_grown_off + a - 1) & ~(a - 1)
		if off + sz > wasm_grown_cap {
			need := off + sz - wasm_grown_cap
			pages := (need + 65535) / 65536
			prev := intrinsics.wasm_memory_grow(0, uintptr(pages))
			if prev < 0 {
				return nil, .Out_Of_Memory
			}
			if wasm_grown_base == 0 {
				wasm_grown_base = uintptr(prev) * 65536
				wasm_grown_off = 0
				wasm_grown_cap = pages * 65536
				off = 0
			} else {
				wasm_grown_cap += pages * 65536
			}
		}
		ptr := ([^]u8)(wasm_grown_base + uintptr(off))
		wasm_grown_off = off + sz
		return ptr[:sz], nil
	}

	@(private = "file")
	wasm_bump_proc :: proc(
		allocator_data: rawptr,
		mode: runtime.Allocator_Mode,
		size: int,
		alignment: int,
		old_memory: rawptr,
		old_size: int,
		loc := #caller_location,
	) -> ([]byte, runtime.Allocator_Error) {
		_ = allocator_data
		_ = loc
		switch mode {
		case .Alloc, .Alloc_Non_Zeroed:
			buf, err := wasm_bump_alloc_bytes(size, alignment)
			if err == nil && mode == .Alloc && len(buf) > 0 {
				mem.zero_slice(buf)
			}
			return buf, err
		case .Resize, .Resize_Non_Zeroed:
			buf, err := wasm_bump_alloc_bytes(size, alignment)
			if err != nil {
				return nil, err
			}
			if old_memory != nil && old_size > 0 {
				copy(buf, ([^]u8)(old_memory)[:min(old_size, size)])
			}
			if mode == .Resize && size > old_size {
				mem.zero_slice(buf[old_size:size])
			}
			return buf, nil
		case .Free, .Free_All, .Query_Features, .Query_Info:
			return nil, nil
		}
		return nil, nil
	}

	wasm_arena_allocator :: proc() -> mem.Allocator {
		return mem.Allocator{procedure = wasm_bump_proc, data = nil}
	}

	@(export)
	exp_macro_abi_version :: proc "c" () -> u32 {
		return ABI_VERSION
	}

	@(export)
	exp_macro_alloc :: proc "c" (size: u32) -> u32 {
		buf, err := wasm_bump_alloc_bytes(int(size), 8)
		if err != nil || len(buf) == 0 {
			return 0
		}
		return u32(uintptr(raw_data(buf)))
	}
}

Wire_Reader :: struct {
	bytes: []u8,
	pos:   u32,
	ok:    bool,
}

Wire_Writer :: struct {
	buf: [dynamic]u8,
}

wire_writer_init :: proc(w: ^Wire_Writer, alloc: mem.Allocator) {
	w.buf = make([dynamic]u8, 0, 256, alloc)
}

wr_u8 :: proc(w: ^Wire_Writer, v: u8) {
	append(&w.buf, v)
}

wr_u16 :: proc(w: ^Wire_Writer, v: u16) {
	append(&w.buf, u8(v), u8(v >> 8))
}

wr_u32 :: proc(w: ^Wire_Writer, v: u32) {
	append(&w.buf, u8(v), u8(v >> 8), u8(v >> 16), u8(v >> 24))
}

wr_u64 :: proc(w: ^Wire_Writer, v: u64) {
	wr_u32(w, u32(v))
	wr_u32(w, u32(v >> 32))
}

wr_str :: proc(w: ^Wire_Writer, s: string) {
	wr_u32(w, u32(len(s)))
	if len(s) > 0 {
		append(&w.buf, ..transmute([]u8)s)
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

rd_str :: proc(r: ^Wire_Reader) -> string {
	n := rd_u32(r)
	if !r.ok || r.pos + n > u32(len(r.bytes)) {
		r.ok = false
		return ""
	}
	if n == 0 {
		return ""
	}
	s := string(r.bytes[r.pos : r.pos + n])
	r.pos += n
	return s
}

decode_request :: proc(bytes: []u8, ctx: ^Context, alloc: mem.Allocator) -> bool {
	ctx^ = Context{
		arena            = alloc,
		def_site_idents  = make([dynamic]string, alloc),
		call_site_idents = make([dynamic]string, alloc),
		hygienic_imports = make([dynamic]string, alloc),
		appended_decls   = make([dynamic]Emitted_Decl, alloc),
		diagnostics      = make([dynamic]Diagnostic, alloc),
	}
	r := Wire_Reader{bytes = bytes, pos = 0, ok = true}
	ver := rd_u32(&r)
	if !r.ok || ver != ABI_VERSION {
		return false
	}
	ctx.phase = Phase(rd_u8(&r))
	ctx.entry_name = rd_str(&r)
	ctx.macro_module_path = rd_str(&r)
	ctx.target_module_path = rd_str(&r)
	ctx.call_span = Span{start = rd_u32(&r), end = rd_u32(&r)}
	ctx.target.backend = Target_Backend(rd_u8(&r))
	ctx.target.profile = Target_Profile(rd_u8(&r))
	cfg_cnt := rd_u32(&r)
	if !r.ok { return false }
	if cfg_cnt > 0 {
		cfgs := make([]Config_KV, int(cfg_cnt), alloc)
		for i := u32(0); i < cfg_cnt && r.ok; i += 1 {
			cfgs[i] = Config_KV{key = rd_str(&r), val = rd_str(&r)}
		}
		ctx.target.cfg = cfgs
	}
	ctx.invoke_args_src = rd_str(&r)
	ctx.target_source = rd_str(&r)
	ctx.invoke_node = Node_Ref(rd_u32(&r))
	ctx.target_node = Node_Ref(rd_u32(&r))
	return decode_request_ast(&r, ctx, alloc)
}

@(private = "file")
decode_request_ast :: proc(r: ^Wire_Reader, ctx: ^Context, alloc: mem.Allocator) -> bool {
	ncnt := rd_u32(r)
	if !r.ok { return false }
	if ncnt > 0 {
		nodes := make([]Ast_Node, int(ncnt), alloc)
		for i := u32(0); i < ncnt && r.ok; i += 1 {
			nodes[i] = Ast_Node{
				node_id     = rd_u32(r),
				kind        = Ast_Kind(rd_u8(r)),
				flags       = rd_u16(r),
				span        = Span{start = rd_u32(r), end = rd_u32(r)},
				aux_u32     = rd_u32(r),
				int_val     = transmute(i64)rd_u64(r),
				float_val   = transmute(f64)rd_u64(r),
				text        = rd_str(r),
				child_start = rd_u32(r),
				child_len   = rd_u32(r),
			}
		}
		ctx.nodes = nodes
	}
	ccnt := rd_u32(r)
	if !r.ok { return false }
	if ccnt > 0 {
		ch := make([]u32, int(ccnt), alloc)
		for i := u32(0); i < ccnt && r.ok; i += 1 {
			ch[i] = rd_u32(r)
		}
		ctx.children = ch
	}
	mcnt := rd_u32(r)
	if !r.ok { return false }
	if mcnt > 0 {
		ma := make([]Member_Attr, int(mcnt), alloc)
		for i := u32(0); i < mcnt && r.ok; i += 1 {
			ma[i] = Member_Attr{
				owner_node_id = rd_u32(r),
				attr_name     = rd_str(r),
				args_src      = rd_str(r),
				span          = Span{start = rd_u32(r), end = rd_u32(r)},
			}
		}
		ctx.member_attrs = ma
	}
	return r.ok
}

@(private = "file")
wr_str_slice :: proc(w: ^Wire_Writer, items: []string) {
	wr_u32(w, u32(len(items)))
	for s in items {
		wr_str(w, s)
	}
}

encode_response :: proc(ctx: ^Context) -> []u8 {
	w: Wire_Writer
	wire_writer_init(&w, ctx.arena)
	wr_u8(&w, u8(ctx.action))
	wr_u8(&w, u8(ctx.hygiene))
	wr_str(&w, ctx.replacement_src)
	wr_str_slice(&w, ctx.def_site_idents[:])
	wr_str_slice(&w, ctx.call_site_idents[:])
	wr_str_slice(&w, ctx.hygienic_imports[:])
	wr_u32(&w, u32(len(ctx.appended_decls)))
	for d in ctx.appended_decls {
		wr_u8(&w, u8(d.hygiene))
		wr_str(&w, d.source)
		wr_str_slice(&w, d.def_site_idents)
		wr_str_slice(&w, d.call_site_idents)
	}
	wr_u32(&w, u32(len(ctx.diagnostics)))
	for d in ctx.diagnostics {
		wr_u8(&w, u8(d.severity))
		wr_str(&w, d.code)
		wr_u32(&w, d.span.start)
		wr_u32(&w, d.span.end)
		wr_str(&w, d.msg)
		wr_u32(&w, u32(len(d.fixes)))
		for f in d.fixes {
			wr_u32(&w, f.span.start)
			wr_u32(&w, f.span.end)
			wr_str(&w, f.replacement)
		}
	}
	return w.buf[:]
}

when ODIN_ARCH == .wasm32 {
	wasm_dispatch_entry :: proc "contextless" (
		req_ptr: u32,
		req_len: u32,
		out_len_ptr: u32,
		handler: Macro_Handler_Fn,
	) -> u32 {
		context = runtime.default_context()
		alloc := wasm_arena_allocator()
		context.allocator = alloc
		context.temp_allocator = alloc
		req_bytes := ([^]u8)(uintptr(req_ptr))[:req_len]
		ctx: Context
		if !decode_request(req_bytes, &ctx, alloc) {
			(^u32)(uintptr(out_len_ptr))^ = 0
			return 0
		}
		handler(&ctx)
		resp := encode_response(&ctx)
		(^u32)(uintptr(out_len_ptr))^ = u32(len(resp))
		return u32(uintptr(raw_data(resp)))
	}
}
