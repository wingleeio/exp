package wasm_vm

import "core:mem"

@(private = "file")
INVALID_TABLE_FUNC :: max(u32)

@(private = "file")
read_le_u16 :: proc(d: []u8, a: u32) -> u16 {
	return u16(d[a]) | (u16(d[a + 1]) << 8)
}

@(private = "file")
read_le_u32 :: proc(d: []u8, a: u32) -> u32 {
	return u32(d[a]) | (u32(d[a + 1]) << 8) | (u32(d[a + 2]) << 16) | (u32(d[a + 3]) << 24)
}

@(private = "file")
read_le_u64 :: proc(d: []u8, a: u32) -> u64 {
	return u64(read_le_u32(d, a)) | (u64(read_le_u32(d, a + 4)) << 32)
}

@(private = "file")
write_le_u16 :: proc(d: []u8, a: u32, v: u16) {
	d[a] = u8(v)
	d[a + 1] = u8(v >> 8)
}

@(private = "file")
write_le_u32 :: proc(d: []u8, a: u32, v: u32) {
	d[a] = u8(v)
	d[a + 1] = u8(v >> 8)
	d[a + 2] = u8(v >> 16)
	d[a + 3] = u8(v >> 24)
}

@(private = "file")
write_le_u64 :: proc(d: []u8, a: u32, v: u64) {
	write_le_u32(d, a, u32(v))
	write_le_u32(d, a + 4, u32(v >> 32))
}

@(private = "file")
exec_load_op :: proc(lm: ^Linear_Memory, ins: Inst, stack: []u64, sp: u32) -> Trap_Kind {
	base_addr := u32(stack[sp - 1])
	op := ins.op
	width: u32 = 4
	if op == .I32_Load8_S || op == .I32_Load8_U || op == .I64_Load8_S || op == .I64_Load8_U {
		width = 1
	} else if op == .I32_Load16_S || op == .I32_Load16_U ||
		op == .I64_Load16_S || op == .I64_Load16_U {
		width = 2
	} else if op == .I64_Load || op == .F64_Load {
		width = 8
	}
	addr, ok := mem_check_bounds(lm, base_addr, ins.a, width)
	if !ok {
		return .Memory_OOB
	}
	d := lm.data
	val: u64 = 0
	if op == .I32_Load || op == .F32_Load || op == .I64_Load32_U {
		val = u64(read_le_u32(d, addr))
	} else if op == .I64_Load || op == .F64_Load {
		val = read_le_u64(d, addr)
	} else if op == .I32_Load8_S {
		val = u64(u32(i32(i8(d[addr]))))
	} else if op == .I32_Load8_U || op == .I64_Load8_U {
		val = u64(d[addr])
	} else if op == .I32_Load16_S {
		val = u64(u32(i32(i16(read_le_u16(d, addr)))))
	} else if op == .I32_Load16_U || op == .I64_Load16_U {
		val = u64(read_le_u16(d, addr))
	} else if op == .I64_Load8_S {
		val = u64(i64(i8(d[addr])))
	} else if op == .I64_Load16_S {
		val = u64(i64(i16(read_le_u16(d, addr))))
	} else if op == .I64_Load32_S {
		val = u64(i64(i32(read_le_u32(d, addr))))
	}
	stack[sp - 1] = val
	return .None
}

@(private = "file")
exec_store_op :: proc(lm: ^Linear_Memory, ins: Inst, stack: []u64, sp: ^u32) -> Trap_Kind {
	s := sp^
	val := stack[s - 1]
	base_addr := u32(stack[s - 2])
	sp^ = s - 2
	op := ins.op
	width: u32 = 4
	if op == .I32_Store8 || op == .I64_Store8 {
		width = 1
	} else if op == .I32_Store16 || op == .I64_Store16 {
		width = 2
	} else if op == .I64_Store || op == .F64_Store {
		width = 8
	}
	addr, ok := mem_check_bounds(lm, base_addr, ins.a, width)
	if !ok {
		return .Memory_OOB
	}
	if width == 1 {
		lm.data[addr] = u8(val)
	} else if width == 2 {
		write_le_u16(lm.data, addr, u16(val))
	} else if width == 4 {
		write_le_u32(lm.data, addr, u32(val))
	} else {
		write_le_u64(lm.data, addr, val)
	}
	return .None
}

@(private = "file")
Vm_Exec_State :: struct {
	inst:     ^Instance,
	sp:       u32,
	fp:       u32,
	lp:       u32,
	bp:       u32,
	blk_sp:   [MAX_WASM_CALL_DEPTH * 8]u32,
	blk_base: [MAX_WASM_CALL_DEPTH]u32,
}

@(private = "file")
vm_enter_func :: proc(st: ^Vm_Exec_State, func_idx: u32) -> Trap_Kind {
	vm := st.inst
	m := vm.mod
	if vm.fuel_remaining == 0 {
		return .Fuel_Exceeded
	}
	vm.fuel_remaining -= 1
	vm.fuel_used += 1
	imp_cnt := u32(len(m.imports))
	if func_idx < imp_cnt {
		hfn := vm.host_fns[func_idx]
		if hfn == nil {
			return .Missing_Import
		}
		ft := m.types[m.imports[func_idx].type_idx]
		p_len := u32(ft.params_len)
		r_len := u32(ft.results_len)
		arg_base := st.sp - p_len
		res_buf: [8]u64
		trap := hfn(vm, vm.user_data, vm.val_stack[arg_base : arg_base + p_len], res_buf[:r_len])
		if trap != .None {
			return trap
		}
		st.sp = arg_base
		for i := u32(0); i < r_len; i += 1 {
			vm.val_stack[st.sp] = res_buf[i]
			st.sp += 1
		}
		return .None
	}
	local_fn := func_idx - imp_cnt
	if local_fn >= u32(len(m.bodies)) {
		return .Invalid_Module
	}
	body := m.bodies[local_fn]
	ft := m.types[body.type_idx]
	if st.fp >= MAX_WASM_CALL_DEPTH || st.bp + 1 >= u32(len(st.blk_sp)) {
		return .Call_Stack_Overflow
	}
	if st.lp + body.locals_count > u32(len(vm.locals_buf)) {
		return .Call_Stack_Overflow
	}
	lbase := st.lp
	p_len := u32(ft.params_len)
	arg_base := st.sp - p_len
	for i := u32(0); i < p_len; i += 1 {
		vm.locals_buf[lbase + i] = vm.val_stack[arg_base + i]
	}
	for i := p_len; i < body.locals_count; i += 1 {
		vm.locals_buf[lbase + i] = 0
	}
	st.sp = arg_base
	st.lp = lbase + body.locals_count
	st.blk_base[st.fp] = st.bp
	st.blk_sp[st.bp] = st.sp
	st.bp += 1
	vm.frames[st.fp] = Call_Frame{
		func_idx   = func_idx,
		pc         = body.insts_start,
		insts_end  = body.insts_start + body.insts_len,
		local_base = lbase,
		stack_base = st.sp,
		ret_arity  = ft.results_len,
	}
	st.fp += 1
	return .None
}

@(private = "file")
vm_return_frame :: proc(st: ^Vm_Exec_State) {
	vm := st.inst
	st.fp -= 1
	fr := vm.frames[st.fp]
	rlen := u32(fr.ret_arity)
	src := st.sp - rlen
	dst := fr.stack_base
	if src != dst {
		for i := u32(0); i < rlen; i += 1 {
			vm.val_stack[dst + i] = vm.val_stack[src + i]
		}
	}
	st.sp = dst + rlen
	st.lp = fr.local_base
	st.bp = st.blk_base[st.fp]
}

@(private = "file")
vm_do_branch :: proc(
	st: ^Vm_Exec_State,
	fr: ^Call_Frame,
	target_pc: u32,
	depth: u32,
	arity: u16,
	is_loop: bool,
) -> Trap_Kind {
	vm := st.inst
	if is_loop {
		if vm.fuel_remaining == 0 {
			return .Fuel_Exceeded
		}
		vm.fuel_remaining -= 1
		vm.fuel_used += 1
	}
	target_bidx := st.bp - 1 - depth
	if target_bidx == st.blk_base[st.fp - 1] && !is_loop {
		vm_return_frame(st)
		return .None
	}
	dst := st.blk_sp[target_bidx]
	al := u32(arity)
	src := st.sp - al
	if src != dst {
		for i := u32(0); i < al; i += 1 {
			vm.val_stack[dst + i] = vm.val_stack[src + i]
		}
	}
	st.sp = dst + al
	st.bp = (target_bidx + 1) if is_loop else target_bidx
	fr.pc = target_pc
	return .None
}

@(private = "file")
vm_step_call_indirect :: proc(st: ^Vm_Exec_State, type_idx: u32) -> Trap_Kind {
	vm := st.inst
	st.sp -= 1
	elem_i := u32(vm.val_stack[st.sp])
	if elem_i >= u32(len(vm.table)) {
		return .Indirect_Call_OOB
	}
	fidx := vm.table[elem_i]
	if fidx == INVALID_TABLE_FUNC {
		return .Indirect_Call_Null
	}
	imp_cnt := u32(len(vm.mod.imports))
	actual_tidx := vm.mod.imports[fidx].type_idx if fidx < imp_cnt else
		vm.mod.func_type_idxs[fidx - imp_cnt]
	if actual_tidx != type_idx {
		return .Indirect_Call_Type_Mismatch
	}
	return vm_enter_func(st, fidx)
}

@(private = "file")
vm_step_ctrl :: proc(st: ^Vm_Exec_State, fr: ^Call_Frame, ins: Inst) -> (bool, Trap_Kind) {
	vm := st.inst
	op := ins.op
	if op == .Nop { return true, .None }
	if op == .Unreachable { return true, .Unreachable }
	if op == .Block || op == .Loop {
		if st.bp >= u32(len(st.blk_sp)) { return true, .Call_Stack_Overflow }
		st.blk_sp[st.bp] = st.sp - u32(ins.arity)
		st.bp += 1
		return true, .None
	}
	if op == .If {
		st.sp -= 1
		if u32(vm.val_stack[st.sp]) != 0 {
			st.blk_sp[st.bp] = st.sp - u32(ins.arity)
			st.bp += 1
		} else if ins.flags != 0 {
			st.blk_sp[st.bp] = st.sp - u32(ins.arity)
			st.bp += 1
			fr.pc = ins.a + 1
		} else {
			fr.pc = ins.b + 1
		}
		return true, .None
	}
	if op == .Else {
		st.bp -= 1
		fr.pc = ins.a + 1
		return true, .None
	}
	if op == .End {
		if st.bp - 1 == st.blk_base[st.fp - 1] { vm_return_frame(st) } else { st.bp -= 1 }
		return true, .None
	}
	if op == .Br {
		return true, vm_do_branch(st, fr, ins.a, ins.b, ins.arity, ins.flags != 0)
	}
	if op == .Br_If {
		st.sp -= 1
		if u32(vm.val_stack[st.sp]) != 0 {
			return true, vm_do_branch(st, fr, ins.a, ins.b, ins.arity, ins.flags != 0)
		}
		return true, .None
	}
	if op == .Br_Table {
		st.sp -= 1
		idx := u32(vm.val_stack[st.sp])
		chosen := ins.b if idx >= ins.b else idx
		tgt := vm.mod.br_targets[ins.a + chosen]
		drop := u32(tgt.drop & 0x7FFF)
		return true, vm_do_branch(st, fr, tgt.pc, drop, tgt.arity, (tgt.drop & 0x8000) != 0)
	}
	if op == .Return { vm_return_frame(st); return true, .None }
	if op == .Call { return true, vm_enter_func(st, ins.a) }
	if op == .Call_Indirect { return true, vm_step_call_indirect(st, ins.a) }
	return false, .None
}

@(private = "file")
vm_step_var_mem :: proc(st: ^Vm_Exec_State, fr: ^Call_Frame, ins: Inst) -> (bool, Trap_Kind) {
	vm := st.inst
	op := ins.op
	if op == .Drop { st.sp -= 1; return true, .None }
	if op == .Select {
		cond := u32(vm.val_stack[st.sp - 1])
		v2, v1 := vm.val_stack[st.sp - 2], vm.val_stack[st.sp - 3]
		st.sp -= 2
		vm.val_stack[st.sp - 1] = v1 if cond != 0 else v2
		return true, .None
	}
	if op == .Local_Get {
		vm.val_stack[st.sp] = vm.locals_buf[fr.local_base + ins.a]
		st.sp += 1
		return true, .None
	}
	if op == .Local_Set {
		st.sp -= 1
		vm.locals_buf[fr.local_base + ins.a] = vm.val_stack[st.sp]
		return true, .None
	}
	if op == .Local_Tee {
		vm.locals_buf[fr.local_base + ins.a] = vm.val_stack[st.sp - 1]
		return true, .None
	}
	if op == .Global_Get {
		vm.val_stack[st.sp] = vm.globals[ins.a]
		st.sp += 1
		return true, .None
	}
	if op == .Global_Set {
		st.sp -= 1
		vm.globals[ins.a] = vm.val_stack[st.sp]
		return true, .None
	}
	if op >= .I32_Const && op <= .F64_Const {
		vm.val_stack[st.sp] = ins.imm64
		st.sp += 1
		return true, .None
	}
	if op >= .I32_Load && op <= .I64_Load32_U {
		return true, exec_load_op(&vm.memory, ins, vm.val_stack, st.sp)
	}
	if op >= .I32_Store && op <= .I64_Store32 {
		return true, exec_store_op(&vm.memory, ins, vm.val_stack, &st.sp)
	}
	if op == .Memory_Size {
		vm.val_stack[st.sp] = u64(vm.memory.pages)
		st.sp += 1
		return true, .None
	}
	if op == .Memory_Grow {
		delta := u32(vm.val_stack[st.sp - 1])
		vm.val_stack[st.sp - 1] = u64(u32(linear_memory_grow(&vm.memory, delta)))
		return true, .None
	}
	if op == .Memory_Copy {
		vs := vm.val_stack
		st.sp -= 3
		return true, mem_copy(&vm.memory, u32(vs[st.sp]), u32(vs[st.sp + 1]), u32(vs[st.sp + 2]))
	}
	if op == .Memory_Fill {
		vs := vm.val_stack
		st.sp -= 3
		return true, mem_fill(&vm.memory, u32(vs[st.sp]), u8(vs[st.sp + 1]), u32(vs[st.sp + 2]))
	}
	return false, .None
}

@(private = "file")
vm_step_misc :: proc(st: ^Vm_Exec_State, fr: ^Call_Frame, ins: Inst) -> Trap_Kind {
	if handled, trap := vm_step_var_mem(st, fr, ins); handled {
		return trap
	}
	vm := st.inst
	op := ins.op
	if (op >= .I32_Eqz && op <= .I32_Ge_U) || (op >= .I32_Clz && op <= .I32_Rotr) ||
		op == .I32_Extend8_S || op == .I32_Extend16_S {
		return exec_i32_op(op, vm.val_stack, &st.sp)
	}
	if (op >= .I64_Eqz && op <= .I64_Ge_U) || (op >= .I64_Clz && op <= .I64_Rotr) ||
		(op >= .I64_Extend8_S && op <= .I64_Extend32_S) {
		return exec_i64_op(op, vm.val_stack, &st.sp)
	}
	if (op >= .F32_Eq && op <= .F32_Ge) || (op >= .F32_Abs && op <= .F32_Copysign) {
		return exec_f32_op(op, vm.val_stack, &st.sp)
	}
	if (op >= .F64_Eq && op <= .F64_Ge) || (op >= .F64_Abs && op <= .F64_Copysign) {
		return exec_f64_op(op, vm.val_stack, &st.sp)
	}
	return exec_conv_op(op, vm.val_stack, st.sp)
}

@(private = "file")
vm_run_loop :: proc(st: ^Vm_Exec_State) -> Trap_Kind {
	vm := st.inst
	insts := vm.mod.insts
	for st.fp > 0 {
		if vm.fuel_remaining == 0 {
			return .Fuel_Exceeded
		}
		vm.fuel_remaining -= 1
		vm.fuel_used += 1
		if st.sp + 8 >= u32(len(vm.val_stack)) {
			return .Value_Stack_Overflow
		}
		fr := &vm.frames[st.fp - 1]
		ins := insts[fr.pc]
		fr.pc += 1
		if handled, trap := vm_step_ctrl(st, fr, ins); handled {
			if trap != .None {
				return trap
			}
			continue
		}
		if trap := vm_step_misc(st, fr, ins); trap != .None {
			return trap
		}
	}
	return .None
}

wasm_instance_init :: proc(
	inst: ^Instance,
	mod: ^Module,
	host_imports: []Host_Import,
	user_data: rawptr,
	cfg: Vm_Config,
	alloc: mem.Allocator,
) -> Trap_Kind {
	assert(inst != nil && mod != nil)
	inst^ = Instance{alloc = alloc, mod = mod, cfg = cfg, user_data = user_data}
	if mod.has_memory {
		if !linear_memory_init(
			&inst.memory, mod.mem_min_pages, mod.mem_max_pages,
			mod.has_mem_max, cfg.memory_limit_bytes,
		) {
			return .Memory_OOB
		}
	}
	err: mem.Allocator_Error
	if len(mod.globals) > 0 {
		inst.globals, err = make([]u64, len(mod.globals), alloc)
		if err != nil { wasm_instance_destroy(inst); return .Memory_OOB }
	}
	tlen := mod.table_min
	for el in mod.elems {
		end := el.offset + el.funcs_len
		if end > tlen { tlen = end }
	}
	if tlen > MAX_WASM_TABLE_ELEMS { wasm_instance_destroy(inst); return .Invalid_Module }
	if tlen > 0 {
		inst.table, err = make([]u32, tlen, alloc)
		if err != nil { wasm_instance_destroy(inst); return .Memory_OOB }
	}
	if len(mod.imports) > 0 {
		inst.host_fns, err = make([]Host_Fn, len(mod.imports), alloc)
		if err != nil { wasm_instance_destroy(inst); return .Memory_OOB }
		for imp, i in mod.imports {
			found := false
			for hi in host_imports {
				if hi.mod_name == imp.mod_name && hi.name == imp.name {
					inst.host_fns[i] = hi.fn
					found = true
					break
				}
			}
			if !found {
				wasm_instance_destroy(inst)
				return .Missing_Import
			}
		}
	}
	inst.val_stack, err = make([]u64, MAX_WASM_VALUE_STACK, alloc)
	if err != nil { wasm_instance_destroy(inst); return .Memory_OOB }
	inst.locals_buf, err = make([]u64, MAX_WASM_LOCALS * 4, alloc)
	if err != nil { wasm_instance_destroy(inst); return .Memory_OOB }
	inst.frames, err = make([]Call_Frame, MAX_WASM_CALL_DEPTH, alloc)
	if err != nil { wasm_instance_destroy(inst); return .Memory_OOB }
	return wasm_instance_reset(inst, false)
}

wasm_instance_reset :: proc(inst: ^Instance, decommit := false) -> Trap_Kind {
	assert(inst != nil && inst.mod != nil)
	m := inst.mod
	if m.has_memory {
		if trap := linear_memory_reset(&inst.memory, m, decommit); trap != .None {
			inst.last_trap = trap
			return trap
		}
	}
	for g, i in m.globals {
		inst.globals[i] = g.init_val
	}
	for i := 0; i < len(inst.table); i += 1 {
		inst.table[i] = INVALID_TABLE_FUNC
	}
	for el in m.elems {
		for j := u32(0); j < el.funcs_len; j += 1 {
			inst.table[el.offset + j] = m.elem_funcs[el.funcs_start + j]
		}
	}
	inst.fuel_remaining = inst.cfg.fuel_limit
	inst.fuel_used = 0
	inst.last_trap = .None
	if m.has_start {
		return wasm_call_func(inst, m.start_func, nil, nil)
	}
	return .None
}

wasm_instance_destroy :: proc(inst: ^Instance) {
	assert(inst != nil)
	linear_memory_destroy(&inst.memory)
	a := inst.alloc
	if a.procedure != nil {
		delete(inst.globals, a)
		delete(inst.table, a)
		delete(inst.host_fns, a)
		delete(inst.val_stack, a)
		delete(inst.locals_buf, a)
		delete(inst.frames, a)
	}
	inst^ = {}
}

find_export_func :: proc(mod: ^Module, name: string) -> (u32, bool) {
	assert(mod != nil)
	for ex in mod.exports {
		if ex.kind == .Func && ex.name == name {
			return ex.index, true
		}
	}
	return 0, false
}

wasm_call_func :: proc(
	inst: ^Instance,
	func_idx: u32,
	args: []u64,
	results: []u64,
) -> Trap_Kind {
	assert(inst != nil && inst.mod != nil)
	st := Vm_Exec_State{inst = inst}
	for a in args {
		inst.val_stack[st.sp] = a
		st.sp += 1
	}
	if trap := vm_enter_func(&st, func_idx); trap != .None {
		inst.last_trap = trap
		return trap
	}
	if trap := vm_run_loop(&st); trap != .None {
		inst.last_trap = trap
		return trap
	}
	for i := 0; i < len(results) && u32(i) < st.sp; i += 1 {
		results[i] = inst.val_stack[i]
	}
	return .None
}

wasm_call_export :: proc(
	inst: ^Instance,
	name: string,
	args: []u64,
	results: []u64,
) -> Trap_Kind {
	fidx, ok := find_export_func(inst.mod, name)
	if !ok {
		inst.last_trap = .Missing_Export
		return .Missing_Export
	}
	return wasm_call_func(inst, fidx, args, results)
}
