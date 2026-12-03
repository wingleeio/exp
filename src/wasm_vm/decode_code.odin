package wasm_vm

import "exp:base"

@(private = "file")
Ctrl_Frame :: struct {
	start_pc:    u32,
	else_pc:     u32,
	param_arity: u16,
	res_arity:   u16,
	is_loop:     bool,
	is_if:       bool,
	has_else:    bool,
}

@(private = "file")
Br_Patch :: struct {
	inst_idx: u32,
	blk_idx:  u32,
	is_table: bool,
	tbl_idx:  u32,
}

@(private = "file")
read_block_arity :: proc(dc: ^Decode_Ctx, r: ^Reader) -> (u16, u16) {
	b := read_u8(r)
	if !r.ok {
		return 0, 0
	}
	if b == 0x40 {
		return 0, 0
	}
	if b == 0x7F || b == 0x7E || b == 0x7D || b == 0x7C {
		return 0, 1
	}
	r.pos -= 1
	tidx := read_sleb32(r)
	if !r.ok || tidx < 0 || u32(tidx) >= u32(len(dc.types)) {
		r.ok = false
		return 0, 0
	}
	ft := dc.types[u32(tidx)]
	return ft.params_len, ft.results_len
}

@(private = "file")
decode_simple_op :: proc(b: u8) -> (Inst_Op, bool) {
	if b == 0x00 { return .Unreachable, true }
	if b == 0x01 { return .Nop, true }
	if b == 0x0F { return .Return, true }
	if b == 0x1A { return .Drop, true }
	if b == 0x1B { return .Select, true }
	if b >= 0x45 && b <= 0x66 {
		return Inst_Op(u8(Inst_Op.I32_Eqz) + (b - 0x45)), true
	}
	if b >= 0x67 && b <= 0xBF {
		return Inst_Op(u8(Inst_Op.I32_Clz) + (b - 0x67)), true
	}
	if b >= 0xC0 && b <= 0xC4 {
		return Inst_Op(u8(Inst_Op.I32_Extend8_S) + (b - 0xC0)), true
	}
	return .Unreachable, false
}

@(private = "file")
decode_mem_op :: proc(b: u8) -> (Inst_Op, bool) {
	if b >= 0x28 && b <= 0x3E {
		return Inst_Op(u8(Inst_Op.I32_Load) + (b - 0x28)), true
	}
	return .Unreachable, false
}

@(private = "file")
decode_fc_op :: proc(dc: ^Decode_Ctx, r: ^Reader) {
	sub := read_uleb32(r)
	if !r.ok {
		return
	}
	if sub <= 7 {
		append(&dc.insts, Inst{op = Inst_Op(u8(Inst_Op.I32_Trunc_Sat_F32_S) + u8(sub))})
		return
	}
	if sub == 10 {
		d_mem := read_u8(r)
		s_mem := read_u8(r)
		if d_mem != 0 || s_mem != 0 {
			r.ok = false
			return
		}
		append(&dc.insts, Inst{op = .Memory_Copy})
		return
	}
	if sub == 11 {
		if read_u8(r) != 0 {
			r.ok = false
			return
		}
		append(&dc.insts, Inst{op = .Memory_Fill})
		return
	}
	r.ok = false
}

@(private = "file")
make_br_inst :: proc(
	op: Inst_Op,
	depth: u32,
	ctrls: []Ctrl_Frame,
	patches: ^[dynamic]Br_Patch,
	inst_idx: u32,
) -> (Inst, bool) {
	if depth >= u32(len(ctrls)) {
		return {}, false
	}
	blk_idx := u32(len(ctrls)) - 1 - depth
	cf := ctrls[blk_idx]
	if cf.is_loop {
		return Inst{op = op, flags = 1, arity = cf.param_arity, a = cf.start_pc + 1, b = depth}, true
	}
	append(patches, Br_Patch{inst_idx = inst_idx, blk_idx = blk_idx})
	return Inst{op = op, flags = 0, arity = cf.res_arity, a = 0, b = depth}, true
}

@(private = "file")
decode_br_table :: proc(
	dc: ^Decode_Ctx,
	r: ^Reader,
	ctrls: []Ctrl_Frame,
	patches: ^[dynamic]Br_Patch,
) {
	cnt := read_uleb32(r)
	if !r.ok || cnt > 4096 {
		r.ok = false
		return
	}
	tstart := u32(len(dc.br_targets))
	total := cnt + 1
	for i := u32(0); i < total && r.ok; i += 1 {
		depth := read_uleb32(r)
		if !r.ok || depth >= u32(len(ctrls)) {
			r.ok = false
			return
		}
		blk_idx := u32(len(ctrls)) - 1 - depth
		cf := ctrls[blk_idx]
		tbl_idx := u32(len(dc.br_targets))
		if cf.is_loop {
			append(&dc.br_targets, Br_Target{
				pc = cf.start_pc + 1, arity = cf.param_arity, drop = u16(depth) | 0x8000,
			})
		} else {
			append(patches, Br_Patch{blk_idx = blk_idx, is_table = true, tbl_idx = tbl_idx})
			append(&dc.br_targets, Br_Target{pc = 0, arity = cf.res_arity, drop = u16(depth)})
		}
	}
	append(&dc.insts, Inst{op = .Br_Table, a = tstart, b = cnt})
}

@(private = "file")
patch_block_end :: proc(
	dc: ^Decode_Ctx,
	ctrls: []Ctrl_Frame,
	patches: ^[dynamic]Br_Patch,
	blk_idx: u32,
	end_pc: u32,
) {
	cf := ctrls[blk_idx]
	if cf.is_if {
		dc.insts[cf.start_pc].b = end_pc
		if cf.has_else {
			dc.insts[cf.start_pc].a = cf.else_pc
			dc.insts[cf.start_pc].flags = 1
			dc.insts[cf.else_pc].a = end_pc
		}
	}
	i := 0
	for i < len(patches) {
		pt := patches[i]
		if pt.blk_idx == blk_idx {
			if pt.is_table {
				dc.br_targets[pt.tbl_idx].pc = end_pc + 1
			} else {
				dc.insts[pt.inst_idx].a = end_pc + 1
			}
			unordered_remove(patches, i)
		} else {
			i += 1
		}
	}
}

@(private = "file")
decode_ctrl_op :: proc(
	dc: ^Decode_Ctx,
	r: ^Reader,
	b: u8,
	ctrls: ^[dynamic]Ctrl_Frame,
	patches: ^[dynamic]Br_Patch,
) -> bool {
	if b == 0x02 || b == 0x03 || b == 0x04 {
		if u32(len(ctrls)) >= MAX_WASM_BLOCKS {
			r.ok = false
			return true
		}
		pa, ra := read_block_arity(dc, r)
		pc := u32(len(dc.insts))
		op := Inst_Op.Block if b == 0x02 else (Inst_Op.Loop if b == 0x03 else Inst_Op.If)
		append(&dc.insts, Inst{op = op, arity = pa})
		append(ctrls, Ctrl_Frame{
			start_pc = pc, param_arity = pa, res_arity = ra, is_loop = b == 0x03, is_if = b == 0x04,
		})
		return true
	}
	if b == 0x05 {
		if len(ctrls) == 0 || !ctrls[len(ctrls) - 1].is_if {
			r.ok = false
			return true
		}
		ctrls[len(ctrls) - 1].else_pc = u32(len(dc.insts))
		ctrls[len(ctrls) - 1].has_else = true
		append(&dc.insts, Inst{op = .Else})
		return true
	}
	if b == 0x0B {
		if len(ctrls) == 0 {
			r.ok = false
			return true
		}
		end_pc := u32(len(dc.insts))
		blk_idx := u32(len(ctrls) - 1)
		append(&dc.insts, Inst{op = .End})
		patch_block_end(dc, ctrls[:], patches, blk_idx, end_pc)
		pop(ctrls)
		return true
	}
	if b == 0x0C || b == 0x0D {
		depth := read_uleb32(r)
		op := Inst_Op.Br if b == 0x0C else Inst_Op.Br_If
		inst, ok := make_br_inst(op, depth, ctrls[:], patches, u32(len(dc.insts)))
		if !ok {
			r.ok = false
			return true
		}
		append(&dc.insts, inst)
		return true
	}
	if b == 0x0E {
		decode_br_table(dc, r, ctrls[:], patches)
		return true
	}
	return false
}

@(private = "file")
decode_other_op :: proc(dc: ^Decode_Ctx, r: ^Reader, b: u8) {
	if op, ok := decode_simple_op(b); ok {
		append(&dc.insts, Inst{op = op})
		return
	}
	if op, ok := decode_mem_op(b); ok {
		align := read_uleb32(r)
		off := read_uleb32(r)
		append(&dc.insts, Inst{op = op, a = off, b = align})
		return
	}
	if b == 0x10 {
		append(&dc.insts, Inst{op = .Call, a = read_uleb32(r)})
	} else if b == 0x11 {
		tidx := read_uleb32(r)
		tbl := read_uleb32(r)
		if tbl != 0 { r.ok = false }
		append(&dc.insts, Inst{op = .Call_Indirect, a = tidx, b = tbl})
	} else if b == 0x1C {
		n := read_uleb32(r)
		for i := u32(0); i < n && r.ok; i += 1 { _ = read_val_type(r) }
		append(&dc.insts, Inst{op = .Select})
	} else if b >= 0x20 && b <= 0x24 {
		op := Inst_Op(u8(Inst_Op.Local_Get) + (b - 0x20))
		append(&dc.insts, Inst{op = op, a = read_uleb32(r)})
	} else if b == 0x3F || b == 0x40 {
		if read_u8(r) != 0 { r.ok = false }
		append(&dc.insts, Inst{op = .Memory_Size if b == 0x3F else .Memory_Grow})
	} else if b == 0x41 {
		append(&dc.insts, Inst{op = .I32_Const, imm64 = u64(u32(read_sleb32(r)))})
	} else if b == 0x42 {
		append(&dc.insts, Inst{op = .I64_Const, imm64 = u64(read_sleb64(r))})
	} else if b == 0x43 {
		append(&dc.insts, Inst{op = .F32_Const, imm64 = u64(read_u32_le(r))})
	} else if b == 0x44 {
		append(&dc.insts, Inst{op = .F64_Const, imm64 = read_u64_le(r)})
	} else if b == 0xFC {
		decode_fc_op(dc, r)
	} else {
		r.ok = false
	}
}

@(private = "file")
decode_single_func_body :: proc(dc: ^Decode_Ctx, br: ^Reader, func_local_idx: u32) {
	tidx := dc.func_types[func_local_idx]
	ft := dc.types[tidx]
	decl_cnt := read_uleb32(br)
	total_locals := u32(ft.params_len)
	for i := u32(0); i < decl_cnt && br.ok; i += 1 {
		n := read_uleb32(br)
		_ = read_val_type(br)
		next_l, ok_add := base.checked_add_u32(total_locals, n)
		if !ok_add || next_l > MAX_WASM_LOCALS {
			br.ok = false
			return
		}
		total_locals = next_l
	}
	insts_start := u32(len(dc.insts))
	ctrls := make([dynamic]Ctrl_Frame, dc.scratch)
	patches := make([dynamic]Br_Patch, dc.scratch)
	defer {
		delete(ctrls)
		delete(patches)
	}
	append(&ctrls, Ctrl_Frame{
		start_pc = insts_start, param_arity = ft.params_len, res_arity = ft.results_len,
	})
	for br.ok && br.pos < br.end && len(ctrls) > 0 {
		op := read_u8(br)
		if !br.ok {
			break
		}
		if !decode_ctrl_op(dc, br, op, &ctrls, &patches) {
			decode_other_op(dc, br, op)
		}
	}
	if !br.ok || len(ctrls) != 0 || len(patches) != 0 || br.pos != br.end {
		br.ok = false
		return
	}
	append(&dc.bodies, Func_Body{
		type_idx     = tidx,
		locals_count = total_locals,
		insts_start  = insts_start,
		insts_len    = u32(len(dc.insts)) - insts_start,
	})
}

@(private = "package")
decode_code_section :: proc(dc: ^Decode_Ctx, r: ^Reader) {
	cnt := read_uleb32(r)
	if !r.ok || cnt != u32(len(dc.func_types)) {
		r.ok = false
		return
	}
	for i := u32(0); i < cnt && r.ok; i += 1 {
		bsize := read_uleb32(r)
		if !r.ok || r.pos + bsize > r.end {
			r.ok = false
			return
		}
		br := Reader{bytes = r.bytes, pos = r.pos, end = r.pos + bsize, ok = true}
		decode_single_func_body(dc, &br, i)
		if !br.ok {
			r.ok = false
			return
		}
		r.pos += bsize
	}
}
