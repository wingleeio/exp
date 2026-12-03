package wasm_vm

import "core:mem"
import "exp:base"

@(private = "package")
Reader :: struct {
	bytes: []u8,
	pos:   u32,
	end:   u32,
	ok:    bool,
}

@(private = "package")
reader_init :: proc(r: ^Reader, bytes: []u8) {
	r^ = Reader{bytes = bytes, pos = 0, end = u32(len(bytes)), ok = true}
}

@(private = "package")
read_u8 :: proc(r: ^Reader) -> u8 {
	if !r.ok || r.pos >= r.end {
		r.ok = false
		return 0
	}
	b := r.bytes[r.pos]
	r.pos += 1
	return b
}

@(private = "package")
read_u32_le :: proc(r: ^Reader) -> u32 {
	if !r.ok || r.pos + 4 > r.end {
		r.ok = false
		return 0
	}
	p := r.pos
	r.pos += 4
	return u32(r.bytes[p]) | (u32(r.bytes[p + 1]) << 8) |
		(u32(r.bytes[p + 2]) << 16) | (u32(r.bytes[p + 3]) << 24)
}

@(private = "package")
read_u64_le :: proc(r: ^Reader) -> u64 {
	lo := u64(read_u32_le(r))
	hi := u64(read_u32_le(r))
	return lo | (hi << 32)
}

@(private = "package")
read_uleb32 :: proc(r: ^Reader) -> u32 {
	res: u32 = 0
	shift: u32 = 0
	for step := 0; step < 5; step += 1 {
		b := read_u8(r)
		if !r.ok {
			return 0
		}
		if step == 4 && (b & 0xF0) != 0 {
			r.ok = false
			return 0
		}
		res |= u32(b & 0x7F) << shift
		if (b & 0x80) == 0 {
			return res
		}
		shift += 7
	}
	r.ok = false
	return 0
}

@(private = "package")
read_sleb32 :: proc(r: ^Reader) -> i32 {
	res: u32 = 0
	shift: u32 = 0
	for step := 0; step < 5; step += 1 {
		b := read_u8(r)
		if !r.ok {
			return 0
		}
		res |= u32(b & 0x7F) << shift
		shift += 7
		if (b & 0x80) == 0 {
			if shift < 32 && (b & 0x40) != 0 {
				res |= (~u32(0)) << shift
			}
			return i32(res)
		}
	}
	r.ok = false
	return 0
}

@(private = "package")
read_sleb64 :: proc(r: ^Reader) -> i64 {
	res: u64 = 0
	shift: u32 = 0
	for step := 0; step < 10; step += 1 {
		b := read_u8(r)
		if !r.ok {
			return 0
		}
		res |= u64(b & 0x7F) << shift
		shift += 7
		if (b & 0x80) == 0 {
			if shift < 64 && (b & 0x40) != 0 {
				res |= (~u64(0)) << shift
			}
			return i64(res)
		}
	}
	r.ok = false
	return 0
}

@(private = "package")
read_val_type :: proc(r: ^Reader) -> Val_Type {
	b := read_u8(r)
	if b == 0x7F {
		return .I32
	}
	if b == 0x7E {
		return .I64
	}
	if b == 0x7D {
		return .F32
	}
	if b == 0x7C {
		return .F64
	}
	r.ok = false
	return .I32
}

@(private = "file")
read_str_into :: proc(r: ^Reader, sb: ^base.Byte_Builder) -> (u32, u32) {
	n := read_uleb32(r)
	if !r.ok || r.pos + n > r.end {
		r.ok = false
		return 0, 0
	}
	start := sb.len_bytes
	if !base.push_bytes(sb, r.bytes[r.pos : r.pos + n]) {
		r.ok = false
		return 0, 0
	}
	r.pos += n
	return start, n
}

@(private = "file")
read_const_expr :: proc(r: ^Reader) -> u64 {
	op := read_u8(r)
	val: u64 = 0
	if op == 0x41 {
		val = u64(u32(read_sleb32(r)))
	} else if op == 0x42 {
		val = u64(read_sleb64(r))
	} else if op == 0x43 {
		val = u64(read_u32_le(r))
	} else if op == 0x44 {
		val = read_u64_le(r)
	} else {
		r.ok = false
		return 0
	}
	if read_u8(r) != 0x0B {
		r.ok = false
		return 0
	}
	return val
}

@(private = "file")
read_limits :: proc(r: ^Reader) -> (u32, u32, bool) {
	flags := read_u8(r)
	min_v := read_uleb32(r)
	max_v: u32 = 0
	has_max := (flags & 1) != 0
	if has_max {
		max_v = read_uleb32(r)
	}
	return min_v, max_v, has_max
}

@(private = "file")
Str_Span :: struct {
	start: u32,
	len:   u32,
}

@(private = "package")
Decode_Ctx :: struct {
	mod:            ^Module,
	alloc:          mem.Allocator,
	scratch:        mem.Allocator,
	sb:             base.Byte_Builder,
	type_vals:      [dynamic]Val_Type,
	types:          [dynamic]Func_Type,
	imports:        [dynamic]Import_Desc,
	imp_mod_spans:  [dynamic]Str_Span,
	imp_name_spans: [dynamic]Str_Span,
	func_types:     [dynamic]u32,
	globals:        [dynamic]Global_Desc,
	exports:        [dynamic]Export_Desc,
	exp_name_spans: [dynamic]Str_Span,
	elems:          [dynamic]Elem_Segment,
	elem_funcs:     [dynamic]u32,
	data_segs:      [dynamic]Data_Segment,
	data_bytes:     [dynamic]u8,
	bodies:         [dynamic]Func_Body,
	insts:          [dynamic]Inst,
	br_targets:     [dynamic]Br_Target,
}

@(private = "file")
decode_type_section :: proc(dc: ^Decode_Ctx, r: ^Reader) {
	cnt := read_uleb32(r)
	if !r.ok || cnt > MAX_WASM_TYPES {
		r.ok = false
		return
	}
	for i := u32(0); i < cnt && r.ok; i += 1 {
		if read_u8(r) != 0x60 {
			r.ok = false
			return
		}
		pcnt := read_uleb32(r)
		pstart := u32(len(dc.type_vals))
		for p := u32(0); p < pcnt && r.ok; p += 1 {
			append(&dc.type_vals, read_val_type(r))
		}
		rcnt := read_uleb32(r)
		rstart := u32(len(dc.type_vals))
		for k := u32(0); k < rcnt && r.ok; k += 1 {
			append(&dc.type_vals, read_val_type(r))
		}
		append(&dc.types, Func_Type{
			params_start  = pstart,
			params_len    = u16(pcnt),
			results_start = rstart,
			results_len   = u16(rcnt),
		})
	}
}

@(private = "file")
decode_import_section :: proc(dc: ^Decode_Ctx, r: ^Reader) {
	cnt := read_uleb32(r)
	if !r.ok || cnt > MAX_WASM_FUNCS {
		r.ok = false
		return
	}
	for i := u32(0); i < cnt && r.ok; i += 1 {
		ms, ml := read_str_into(r, &dc.sb)
		ns, nl := read_str_into(r, &dc.sb)
		kind := read_u8(r)
		if kind != 0 {
			r.ok = false
			return
		}
		tidx := read_uleb32(r)
		if tidx >= u32(len(dc.types)) {
			r.ok = false
			return
		}
		append(&dc.imp_mod_spans, Str_Span{ms, ml})
		append(&dc.imp_name_spans, Str_Span{ns, nl})
		append(&dc.imports, Import_Desc{type_idx = tidx})
	}
}

@(private = "file")
decode_func_section :: proc(dc: ^Decode_Ctx, r: ^Reader) {
	cnt := read_uleb32(r)
	if !r.ok || cnt > MAX_WASM_FUNCS {
		r.ok = false
		return
	}
	for i := u32(0); i < cnt && r.ok; i += 1 {
		tidx := read_uleb32(r)
		if tidx >= u32(len(dc.types)) {
			r.ok = false
			return
		}
		append(&dc.func_types, tidx)
	}
}

@(private = "file")
decode_table_and_mem :: proc(dc: ^Decode_Ctx, r: ^Reader, sid: u8) {
	cnt := read_uleb32(r)
	if !r.ok {
		return
	}
	if sid == 4 {
		for i := u32(0); i < cnt && r.ok; i += 1 {
			_ = read_u8(r)
			min_t, _, _ := read_limits(r)
			if i == 0 {
				dc.mod.table_min = min_t
			}
		}
		return
	}
	if cnt > 1 {
		r.ok = false
		return
	}
	if cnt == 1 {
		min_p, max_p, has_max := read_limits(r)
		dc.mod.mem_min_pages = min_p
		dc.mod.mem_max_pages = max_p
		dc.mod.has_mem_max = has_max
		dc.mod.has_memory = true
	}
}

@(private = "file")
decode_global_and_export :: proc(dc: ^Decode_Ctx, r: ^Reader, sid: u8) {
	cnt := read_uleb32(r)
	if !r.ok || cnt > MAX_WASM_FUNCS {
		r.ok = false
		return
	}
	if sid == 6 {
		for i := u32(0); i < cnt && r.ok; i += 1 {
			vt := read_val_type(r)
			mut_b := read_u8(r)
			init_v := read_const_expr(r)
			append(&dc.globals, Global_Desc{val_type = vt, mutable = mut_b != 0, init_val = init_v})
		}
		return
	}
	for i := u32(0); i < cnt && r.ok; i += 1 {
		ns, nl := read_str_into(r, &dc.sb)
		kind := Export_Kind(read_u8(r))
		idx := read_uleb32(r)
		append(&dc.exp_name_spans, Str_Span{ns, nl})
		append(&dc.exports, Export_Desc{kind = kind, index = idx})
	}
}

@(private = "file")
decode_elem_section :: proc(dc: ^Decode_Ctx, r: ^Reader) {
	cnt := read_uleb32(r)
	if !r.ok {
		return
	}
	for i := u32(0); i < cnt && r.ok; i += 1 {
		flags := read_uleb32(r)
		if flags != 0 {
			r.ok = false
			return
		}
		off := u32(read_const_expr(r))
		fcnt := read_uleb32(r)
		start := u32(len(dc.elem_funcs))
		for f := u32(0); f < fcnt && r.ok; f += 1 {
			append(&dc.elem_funcs, read_uleb32(r))
		}
		append(&dc.elems, Elem_Segment{offset = off, funcs_start = start, funcs_len = fcnt})
	}
}

@(private = "file")
decode_data_section :: proc(dc: ^Decode_Ctx, r: ^Reader) {
	cnt := read_uleb32(r)
	if !r.ok {
		return
	}
	for i := u32(0); i < cnt && r.ok; i += 1 {
		flags := read_uleb32(r)
		off: u32 = 0
		passive := false
		if flags == 0 {
			off = u32(read_const_expr(r))
		} else if flags == 1 {
			passive = true
		} else {
			r.ok = false
			return
		}
		n := read_uleb32(r)
		if !r.ok || r.pos + n > r.end {
			r.ok = false
			return
		}
		dstart := u32(len(dc.data_bytes))
		append(&dc.data_bytes, ..r.bytes[r.pos : r.pos + n])
		r.pos += n
		append(&dc.data_segs, Data_Segment{
			offset = off, data_start = dstart, data_len = n, is_passive = passive,
		})
	}
}

@(private = "file")
clone_dyn :: proc(alloc: mem.Allocator, src: []$T) -> ([]T, bool) {
	if len(src) == 0 {
		return nil, true
	}
	out, err := make([]T, len(src), alloc)
	if err != nil {
		return nil, false
	}
	copy(out, src)
	return out, true
}

@(private = "file")
finalize_decoded_module :: proc(dc: ^Decode_Ctx) -> bool {
	m := dc.mod
	a := dc.alloc
	ok := true
	m.types, ok = clone_dyn(a, dc.types[:])
	if !ok { return false }
	m.type_vals, ok = clone_dyn(a, dc.type_vals[:])
	if !ok { return false }
	m.imports, ok = clone_dyn(a, dc.imports[:])
	if !ok { return false }
	m.func_type_idxs, ok = clone_dyn(a, dc.func_types[:])
	if !ok { return false }
	m.bodies, ok = clone_dyn(a, dc.bodies[:])
	if !ok { return false }
	m.insts, ok = clone_dyn(a, dc.insts[:])
	if !ok { return false }
	m.br_targets, ok = clone_dyn(a, dc.br_targets[:])
	if !ok { return false }
	m.globals, ok = clone_dyn(a, dc.globals[:])
	if !ok { return false }
	m.exports, ok = clone_dyn(a, dc.exports[:])
	if !ok { return false }
	m.elems, ok = clone_dyn(a, dc.elems[:])
	if !ok { return false }
	m.elem_funcs, ok = clone_dyn(a, dc.elem_funcs[:])
	if !ok { return false }
	m.data_segs, ok = clone_dyn(a, dc.data_segs[:])
	if !ok { return false }
	m.data_bytes, ok = clone_dyn(a, dc.data_bytes[:])
	if !ok { return false }
	m.str_pool, ok = clone_dyn(a, base.get_bytes(&dc.sb))
	if !ok { return false }
	pool_str := string(m.str_pool)
	for i := 0; i < len(m.imports); i += 1 {
		ms := dc.imp_mod_spans[i]
		ns := dc.imp_name_spans[i]
		m.imports[i].mod_name = pool_str[ms.start : ms.start + ms.len]
		m.imports[i].name = pool_str[ns.start : ns.start + ns.len]
	}
	for i := 0; i < len(m.exports); i += 1 {
		ns := dc.exp_name_spans[i]
		m.exports[i].name = pool_str[ns.start : ns.start + ns.len]
	}
	return true
}

@(private = "file")
decode_section :: proc(dc: ^Decode_Ctx, sid: u8, sr: ^Reader) {
	if sid == 0 || sid == 12 {
		sr.pos = sr.end
	} else if sid == 1 {
		decode_type_section(dc, sr)
	} else if sid == 2 {
		decode_import_section(dc, sr)
	} else if sid == 3 {
		decode_func_section(dc, sr)
	} else if sid == 4 || sid == 5 {
		decode_table_and_mem(dc, sr, sid)
	} else if sid == 6 || sid == 7 {
		decode_global_and_export(dc, sr, sid)
	} else if sid == 8 {
		dc.mod.start_func = read_uleb32(sr)
		dc.mod.has_start = true
	} else if sid == 9 {
		decode_elem_section(dc, sr)
	} else if sid == 10 {
		decode_code_section(dc, sr)
	} else if sid == 11 {
		decode_data_section(dc, sr)
	} else {
		sr.ok = false
	}
}

@(private = "file")
decode_ctx_init :: proc(dc: ^Decode_Ctx, mod: ^Module, alloc, scratch: mem.Allocator) {
	dc^ = Decode_Ctx{mod = mod, alloc = alloc, scratch = scratch}
	base.builder_init(&dc.sb, scratch)
	dc.type_vals = make([dynamic]Val_Type, scratch)
	dc.types = make([dynamic]Func_Type, scratch)
	dc.imports = make([dynamic]Import_Desc, scratch)
	dc.imp_mod_spans = make([dynamic]Str_Span, scratch)
	dc.imp_name_spans = make([dynamic]Str_Span, scratch)
	dc.func_types = make([dynamic]u32, scratch)
	dc.globals = make([dynamic]Global_Desc, scratch)
	dc.exports = make([dynamic]Export_Desc, scratch)
	dc.exp_name_spans = make([dynamic]Str_Span, scratch)
	dc.elems = make([dynamic]Elem_Segment, scratch)
	dc.elem_funcs = make([dynamic]u32, scratch)
	dc.data_segs = make([dynamic]Data_Segment, scratch)
	dc.data_bytes = make([dynamic]u8, scratch)
	dc.bodies = make([dynamic]Func_Body, scratch)
	dc.insts = make([dynamic]Inst, scratch)
	dc.br_targets = make([dynamic]Br_Target, scratch)
}

@(private = "file")
decode_ctx_destroy :: proc(dc: ^Decode_Ctx) {
	base.builder_destroy(&dc.sb)
	delete(dc.type_vals)
	delete(dc.types)
	delete(dc.imports)
	delete(dc.imp_mod_spans)
	delete(dc.imp_name_spans)
	delete(dc.func_types)
	delete(dc.globals)
	delete(dc.exports)
	delete(dc.exp_name_spans)
	delete(dc.elems)
	delete(dc.elem_funcs)
	delete(dc.data_segs)
	delete(dc.data_bytes)
	delete(dc.bodies)
	delete(dc.insts)
	delete(dc.br_targets)
}

wasm_module_decode :: proc(
	mod: ^Module,
	wasm_bytes: []u8,
	alloc: mem.Allocator,
	scratch: mem.Allocator,
) -> Trap_Kind {
	assert(mod != nil)
	mod^ = Module{alloc = alloc}
	if len(wasm_bytes) < 8 ||
		wasm_bytes[0] != 0x00 || wasm_bytes[1] != 0x61 ||
		wasm_bytes[2] != 0x73 || wasm_bytes[3] != 0x6D ||
		wasm_bytes[4] != 0x01 || wasm_bytes[5] != 0x00 ||
		wasm_bytes[6] != 0x00 || wasm_bytes[7] != 0x00 {
		return .Invalid_Module
	}
	dc: Decode_Ctx
	decode_ctx_init(&dc, mod, alloc, scratch)
	defer decode_ctx_destroy(&dc)
	r: Reader
	reader_init(&r, wasm_bytes)
	r.pos = 8
	for r.ok && r.pos < r.end {
		sid := read_u8(&r)
		slen := read_uleb32(&r)
		if !r.ok || r.pos + slen > r.end {
			return .Invalid_Module
		}
		sr := Reader{bytes = r.bytes, pos = r.pos, end = r.pos + slen, ok = true}
		decode_section(&dc, sid, &sr)
		if !sr.ok {
			return .Invalid_Module
		}
		r.pos += slen
	}
	if len(dc.bodies) != len(dc.func_types) {
		return .Invalid_Module
	}
	if !finalize_decoded_module(&dc) {
		wasm_module_destroy(mod)
		return .Invalid_Module
	}
	return .None
}

wasm_module_destroy :: proc(mod: ^Module) {
	assert(mod != nil)
	a := mod.alloc
	if a.procedure != nil {
		delete(mod.types, a)
		delete(mod.type_vals, a)
		delete(mod.imports, a)
		delete(mod.func_type_idxs, a)
		delete(mod.bodies, a)
		delete(mod.insts, a)
		delete(mod.br_targets, a)
		delete(mod.globals, a)
		delete(mod.exports, a)
		delete(mod.elems, a)
		delete(mod.elem_funcs, a)
		delete(mod.data_segs, a)
		delete(mod.data_bytes, a)
		delete(mod.str_pool, a)
	}
	mod^ = {}
}
