package c_backend

import "core:mem"
import "exp:base"
import "exp:core_ir"

Emit_Options :: struct {
	source_name:   string,
	c_file_name:   string,
	include_tests: bool,
	no_main:       bool,
}

Emit_Error_Kind :: enum u8 {
	None,
	Invalid_Module,
	Max_Depth_Exceeded,
	Output_Capacity_Exceeded,
	Scratch_Alloc_Failed,
}

Emit_Result :: struct {
	ok:              bool,
	error:           Emit_Error_Kind,
	runtime_helpers: u32,
	runtime_bytes:   u32,
}

@(private = "package")
Emit_Dest_Kind :: enum u8 {
	Discard,
	Return,
	Assign_Local,
	Assign_Temp,
}

@(private = "package")
Emit_Dest :: struct {
	kind:     Emit_Dest_Kind,
	local_id: core_ir.Local_Id,
	temp_id:  u32,
}

@(private = "package")
Scope_Kind :: enum u8 {
	Try_Finally,
	Fail_Scope,
	Abort_Scope,
	Loop,
	Labeled_Block,
}

@(private = "package")
Scope_Entry :: struct {
	kind:     Scope_Kind,
	id:       u32,
	label_id: core_ir.Label_Id,
	has_res:  bool,
	res_temp: u32,
}

@(private = "package")
Scan_Frame :: struct {
	node_id:   base.Core_Id,
	child_idx: u32,
}

@(private = "package")
Stmt_Frame :: struct {
	node_id:    base.Core_Id,
	dest:       Emit_Dest,
	step:       u32,
	aux_a:      u32,
	aux_b:      u32,
	aux_c:      u32,
	temp_base:  u32,
	temp_count: u32,
}

@(private = "package")
C_Emitter :: struct {
	mod:                ^core_ir.Core_Module,
	opts:               Emit_Options,
	out:                ^base.Byte_Builder,
	counters:           ^base.Work_Counters,
	scratch:            mem.Allocator,
	fn_needs_wrap:      []bool,
	fn_uses_setjmp:     []bool,
	fn_has_try_finally: []bool,
	fn_is_self_tco:     []bool,
	glob_uses_setjmp:   []bool,
	glob_has_tf:        []bool,
	scan_stack:         []Scan_Frame,
	stmt_stack:         []Stmt_Frame,
	scope_stack:        []Scope_Entry,
	scope_len:          u32,
	temp_pool:          []u32,
	temp_pool_len:      u32,
	cur_fn:             core_ir.Core_Func,
	has_cur_fn:         bool,
	cur_uses_setjmp:    bool,
	cur_has_tf:         bool,
	cur_self_tco:       bool,
	indent:             u16,
	temp_seq:           u32,
	scope_seq:          u32,
	err:                Emit_Error_Kind,
}

@(private = "package")
alloc_scratch_slice :: proc(
	scratch: mem.Allocator,
	$T: typeid,
	count: u32,
) -> ([]T, bool) {
	if count == 0 {
		return nil, true
	}
	bytes, mul_ok := base.checked_mul_u32(count, u32(size_of(T)))
	if !mul_ok {
		return nil, false
	}
	raw, err := scratch.procedure(scratch.data, .Alloc, int(bytes), align_of(T), nil, 0)
	if err != nil {
		return nil, false
	}
	return ([^]T)(raw_data(raw))[:count], true
}

@(private = "package")
get_str_from_mod :: proc(mod: ^core_ir.Core_Module, id: base.Str_Id) -> string {
	if mod == nil || mod.interner == nil || id == base.INVALID_STR {
		return ""
	}
	if u32(id) > mod.interner.entry_count {
		return ""
	}
	return base.get_interned_string(mod.interner, id)
}

@(private = "package")
unwrap_distinct_type :: proc(mod: ^core_ir.Core_Module, ty_id: base.Type_Id) -> base.Type_Id {
	cur := ty_id
	for step := u32(0); step < 32; step += 1 {
		idx := u32(cur)
		if idx == 0 || int(idx) >= len(mod.types_table) {
			return cur
		}
		td := mod.types_table[idx]
		if !td.is_erased_distinct || td.underlying_type == base.INVALID_TYPE {
			return cur
		}
		cur = td.underlying_type
	}
	return cur
}

@(private = "package")
option_nesting_depth :: proc(mod: ^core_ir.Core_Module, ty: base.Type_Id) -> u32 {
	if mod == nil {
		return 0
	}
	depth: u32 = 0
	cur := ty
	for step := u32(0); step < 32; step += 1 {
		if u32(cur) == 0 || int(cur) >= len(mod.types_table) {
			return depth
		}
		td := mod.types_table[u32(cur)]
		if td.is_erased_distinct && td.underlying_type != base.INVALID_TYPE {
			cur = td.underlying_type
			continue
		}
		if td.kind != .Option {
			return depth
		}
		depth += 1
		cur = td.elem_type
	}
	return depth
}

@(private = "package")
is_opt_get_result :: proc(
	mod: ^core_ir.Core_Module,
	node_id: base.Core_Id,
	coll_node_id: base.Core_Id,
	is_map: bool,
) -> bool {
	if mod == nil || int(node_id) >= len(mod.types) {
		return false
	}
	node_ty := mod.types[u32(node_id)]
	node_depth := option_nesting_depth(mod, node_ty)
	if node_depth == 0 {
		return false
	}
	elem_ty := base.INVALID_TYPE
	if u32(coll_node_id) > 0 && int(coll_node_id) < len(mod.types) {
		coll_ty := mod.types[u32(coll_node_id)]
		if u32(coll_ty) > 0 && int(coll_ty) < len(mod.types_table) {
			cd := mod.types_table[u32(coll_ty)]
			elem_ty = cd.value_type if is_map else cd.elem_type
		}
	}
	return node_depth > option_nesting_depth(mod, elem_ty)
}

@(private = "package")
c_str :: proc(em: ^C_Emitter, s: string) -> bool {
	if !base.push_string(em.out, s) {
		em.err = .Output_Capacity_Exceeded
		return false
	}
	return true
}

@(private = "package")
c_byte :: proc(em: ^C_Emitter, ch: byte) -> bool {
	if !base.push_byte(em.out, ch) {
		em.err = .Output_Capacity_Exceeded
		return false
	}
	return true
}

@(private = "package")
c_u64 :: proc(em: ^C_Emitter, v: u64) -> bool {
	if !base.push_u64(em.out, v) {
		em.err = .Output_Capacity_Exceeded
		return false
	}
	return true
}

@(private = "package")
c_i64_lit :: proc(em: ^C_Emitter, v: i64) -> bool {
	if v == min(i64) {
		return c_str(em, "INT64_MIN")
	}
	if !base.push_i64(em.out, v) {
		em.err = .Output_Capacity_Exceeded
		return false
	}
	return c_str(em, "LL")
}

@(private = "package")
c_u64_hex :: proc(em: ^C_Emitter, v: u64) -> bool {
	hex := base.HEX_DIGITS_LOWER
	buf: [21]byte
	buf[0] = '0'
	buf[1] = 'x'
	for i := 0; i < 16; i += 1 {
		shift := uint((15 - i) * 4)
		buf[2 + i] = hex[(v >> shift) & 0x0f]
	}
	buf[18] = 'U'
	buf[19] = 'L'
	buf[20] = 'L'
	if !base.push_bytes(em.out, buf[:]) {
		em.err = .Output_Capacity_Exceeded
		return false
	}
	return true
}

@(private = "package")
c_indent :: proc(em: ^C_Emitter) -> bool {
	for i := u16(0); i < em.indent; i += 1 {
		if !c_str(em, "  ") {
			return false
		}
	}
	return true
}

@(private = "package")
c_cstr_lit :: proc(em: ^C_Emitter, raw: []u8) -> bool {
	if !c_byte(em, '"') {
		return false
	}
	for ch in raw {
		ok: bool
		if ch == '"' {
			ok = c_str(em, "\\\"")
		} else if ch == '\\' {
			ok = c_str(em, "\\\\")
		} else if ch == '\n' {
			ok = c_str(em, "\\n")
		} else if ch == '\r' {
			ok = c_str(em, "\\r")
		} else if ch == '\t' {
			ok = c_str(em, "\\t")
		} else if ch >= 0x20 && ch <= 0x7e {
			ok = c_byte(em, ch)
		} else {
			oct := [4]byte{
				'\\',
				'0' + ((ch >> 6) & 7),
				'0' + ((ch >> 3) & 7),
				'0' + (ch & 7),
			}
			ok = base.push_bytes(em.out, oct[:])
			if !ok {
				em.err = .Output_Capacity_Exceeded
			}
		}
		if !ok {
			return false
		}
	}
	return c_byte(em, '"')
}

@(private = "package")
c_temp_name :: proc(em: ^C_Emitter, tid: u32) -> bool {
	return c_str(em, "_t") && c_u64(em, u64(tid))
}

@(private = "package")
c_local_ref :: proc(em: ^C_Emitter, loc_id: core_ir.Local_Id) -> bool {
	assert(em.has_cur_fn)
	assert(u32(loc_id) >= em.cur_fn.locals_start)
	rel := u32(loc_id) - em.cur_fn.locals_start
	assert(rel < u32(em.cur_fn.locals_len))
	if em.cur_uses_setjmp {
		return c_str(em, "_L[") && c_u64(em, u64(rel)) && c_byte(em, ']')
	}
	return c_str(em, "_l") && c_u64(em, u64(rel))
}

@(private = "package")
next_temp :: proc(em: ^C_Emitter) -> u32 {
	tid := em.temp_seq
	em.temp_seq += 1
	return tid
}

@(private = "package")
next_scope_id :: proc(em: ^C_Emitter) -> u32 {
	sid := em.scope_seq
	em.scope_seq += 1
	return sid
}

@(private = "file")
scan_child_data_ops :: proc(
	mod: ^core_ir.Core_Module,
	op: core_ir.Core_Op,
	d: core_ir.Core_Node_Data,
	idx: u32,
) -> (base.Core_Id, bool) {
	switch op {
	case .Record_Get, .Variant_Field:
		if idx == 0 {
			return base.Core_Id(mod.extra[d.a]), true
		}
	case .Binary_Op, .Record_Extend, .Range_New, .Variant_Field_Set:
		if idx < 2 {
			return base.Core_Id(mod.extra[d.a + idx]), true
		}
	case .List_Set, .List_Slice, .Map_Set:
		if idx < 3 {
			return base.Core_Id(mod.extra[d.a + idx]), true
		}
	case .If_Branch, .Assert_Eq:
		if idx < 3 {
			c := base.Core_Id(mod.extra[d.a + idx])
			return c, !(idx == 2 && c == base.INVALID_CORE)
		}
	case .String_Concat, .Record_New, .Tuple_New, .List_New, .Seq:
		if idx < d.b {
			return base.Core_Id(mod.extra[d.a + idx]), true
		}
	case .Record_Update:
		if idx == 0 {
			return base.Core_Id(mod.extra[d.a]), true
		}
		if idx - 1 < d.b {
			return base.Core_Id(mod.extra[d.a + 1 + (idx - 1) * 3 + 2]), true
		}
	case .Variant_New, .List_Op, .Vector_Op, .Map_Op, .String_Op, .Bytes_Op:
		if idx < mod.extra[d.a] {
			return base.Core_Id(mod.extra[d.a + 1 + idx]), true
		}
	case .Map_New:
		if idx < d.b * 2 {
			return base.Core_Id(mod.extra[d.a + 1 + idx]), true
		}
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .String_Format,
		.Show_Value, .Eq_Value, .Compare_Value, .Record_Restrict, .Tuple_Get, .Variant_Tag,
		.Option_None, .Option_Some, .Option_Is_Some, .Option_Unwrap, .List_Get, .List_Len,
		.List_Concat, .Map_Get, .Ref_New, .Ref_Get, .Ref_Set, .Let_Bind, .Switch_Tag,
		.Switch_Int, .Switch_Str, .Loop_While, .Loop_For_Range, .Loop_For_Each, .Loop_Infinite,
		.Break_Loop, .Continue_Loop, .Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally,
		.Drop_Affine, .Defect_Trap, .Closure_New, .Call_Direct, .Call_Indirect, .Call_Extern,
		.Dict_Make, .Dict_Call, .Handler_New, .Handle_Scope, .Perform_Service, .Perform_Fail,
		.Perform_Control, .Resume_Cont, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag,
		.Async_Prim, .Print_Val, .Assert_Cond:
		return base.INVALID_CORE, false
	}
	return base.INVALID_CORE, false
}

@(private = "file")
scan_child_ctrl_ops :: proc(
	mod: ^core_ir.Core_Module,
	op: core_ir.Core_Op,
	d: core_ir.Core_Node_Data,
	idx: u32,
) -> (base.Core_Id, bool) {
	switch op {
	case .Switch_Tag, .Switch_Int, .Switch_Str:
		stride: u32 = 3 if op == .Switch_Str else 2
		if idx == 0 {
			return base.Core_Id(mod.extra[d.a]), true
		}
		if idx - 1 < d.b {
			return base.Core_Id(mod.extra[d.a + 2 + (idx - 1) * stride + stride - 1]), true
		}
		if idx - 1 == d.b {
			def_id := base.Core_Id(mod.extra[d.a + 1])
			return def_id, def_id != base.INVALID_CORE
		}
	case .Handle_Scope:
		bc := mod.extra[d.a + 1]
		if idx < bc {
			return base.Core_Id(mod.extra[d.a + 2 + idx * 2 + 1]), true
		}
		if idx == bc {
			return base.Core_Id(mod.extra[d.a]), true
		}
	case .Loop_For_Range, .Loop_For_Each:
		lim: u32 = 3 if op == .Loop_For_Range else 2
		if idx < lim {
			return base.Core_Id(mod.extra[d.a + 1 + idx]), true
		}
	case .Call_Extern, .Handler_New, .Async_Prim:
		if idx < mod.extra[d.a] {
			return base.Core_Id(mod.extra[d.a + 1 + idx]), true
		}
	case .Closure_New, .Perform_Service, .Perform_Control:
		if idx < mod.extra[d.a + 1] {
			return base.Core_Id(mod.extra[d.a + 2 + idx]), true
		}
	case .Call_Direct:
		if idx < mod.extra[d.a] + mod.extra[d.a + 1] {
			return base.Core_Id(mod.extra[d.a + 2 + idx]), true
		}
	case .Call_Indirect, .Dict_Call:
		if idx == 0 {
			return base.Core_Id(mod.extra[d.a]), true
		}
		cnt := mod.extra[d.a + 1] + (d.b if op == .Call_Indirect else 0)
		if idx - 1 < cnt {
			return base.Core_Id(mod.extra[d.a + 2 + idx - 1]), true
		}
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New,
		.Record_Get, .Record_Update, .Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get,
		.Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_None,
		.Option_Some,
		.Option_Is_Some, .Option_Unwrap, .List_New, .List_Get, .List_Set, .List_Len,
		.List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_New, .Map_Get, .Map_Set,
		.Map_Op, .String_Op, .Bytes_Op, .Ref_New, .Ref_Get, .Ref_Set, .Range_New, .Seq,
		.Let_Bind, .If_Branch, .Loop_While, .Loop_Infinite, .Break_Loop, .Continue_Loop,
		.Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally, .Drop_Affine, .Defect_Trap,
		.Dict_Make, .Perform_Fail, .Resume_Cont, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag,
		.Print_Val, .Assert_Cond, .Assert_Eq:
		return base.INVALID_CORE, false
	}
	return base.INVALID_CORE, false
}

@(private = "file")
get_scan_child :: proc(
	mod: ^core_ir.Core_Module,
	id: base.Core_Id,
	idx: u32,
) -> (base.Core_Id, bool) {
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	switch op {
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Global_Ref, .Fn_Ref, .Option_None, .Continue_Loop,
		.Drop_Affine, .Dict_Make:
		return base.INVALID_CORE, false
	case .Local_Set, .Let_Bind, .Unary_Op, .Labeled_Block, .Resume_Cont:
		return base.Core_Id(d.b), idx == 0
	case .String_Format, .Show_Value, .Record_Restrict, .Tuple_Get, .Variant_Tag, .Option_Some,
		.Option_Is_Some, .Option_Unwrap, .List_Len, .Ref_New, .Ref_Get, .Loop_Infinite,
		.Return_Val, .Perform_Fail, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag, .Print_Val:
		return base.Core_Id(d.a), idx == 0
	case .Break_Loop:
		return base.Core_Id(d.a), idx == 0 && base.Core_Id(d.a) != base.INVALID_CORE
	case .Labeled_Break, .Defect_Trap:
		return base.Core_Id(d.b), idx == 0 && base.Core_Id(d.b) != base.INVALID_CORE
	case .Eq_Value, .Compare_Value, .List_Get, .List_Concat, .Map_Get, .Ref_Set, .Loop_While,
		.Try_Finally:
		return (base.Core_Id(d.a) if idx == 0 else base.Core_Id(d.b)), idx < 2
	case .Assert_Cond:
		if idx == 0 {
			return base.Core_Id(d.a), true
		}
		return base.Core_Id(d.b), idx == 1 && base.Core_Id(d.b) != base.INVALID_CORE
	case .Binary_Op, .Record_Extend, .Range_New, .Record_Get, .Variant_Field, .Variant_Field_Set,
		.Record_Update,
		.String_Concat, .Record_New, .Tuple_New, .List_New, .Seq, .Variant_New, .List_Op,
		.Vector_Op, .Map_Op, .String_Op, .Bytes_Op, .List_Set, .List_Slice, .Map_Set,
		.Map_New, .If_Branch, .Assert_Eq:
		return scan_child_data_ops(mod, op, d, idx)
	case .Switch_Tag, .Switch_Int, .Switch_Str, .Loop_For_Range, .Loop_For_Each, .Closure_New,
		.Call_Direct, .Call_Indirect, .Call_Extern, .Dict_Call, .Handler_New, .Handle_Scope,
		.Perform_Service, .Perform_Control, .Async_Prim:
		return scan_child_ctrl_ops(mod, op, d, idx)
	}
	unreachable()
}

@(private = "file")
mark_fn_wrap :: proc(em: ^C_Emitter, fn_id: base.Func_Id) {
	idx := u32(fn_id)
	if idx > 0 && int(idx) < len(em.fn_needs_wrap) {
		em.fn_needs_wrap[idx] = true
	}
}

@(private = "file")
scan_tree_flags :: proc(
	em: ^C_Emitter,
	root: base.Core_Id,
	cur_fn_idx: u32,
	uses_sj: ^bool,
	has_tf: ^bool,
	self_tco: ^bool,
) -> bool {
	if root == base.INVALID_CORE {
		return true
	}
	mod := em.mod
	em.scan_stack[0] = Scan_Frame{node_id = root, child_idx = 0}
	top: u32 = 1
	for top > 0 {
		fr := &em.scan_stack[top - 1]
		nid := fr.node_id
		if fr.child_idx == 0 {
			op := mod.ops[u32(nid)]
			d := mod.data[u32(nid)]
			if op == .Fn_Ref {
				mark_fn_wrap(em, base.Func_Id(d.a))
			} else if op == .Closure_New {
				mark_fn_wrap(em, base.Func_Id(d.b))
			} else if op == .Dict_Make {
				for i := u32(0); i < d.b; i += 1 {
					mark_fn_wrap(em, base.Func_Id(mod.extra[d.a + i]))
				}
			} else if op == .Try_Finally {
				uses_sj^ = true
				has_tf^ = true
			} else if op == .Handle_Scope {
				bc := mod.extra[d.a + 1]
				mark_fn_wrap(em, base.Func_Id(mod.extra[d.a + 2 + bc * 2]))
				if core_ir.Handler_Shape(d.b) == .Abortive {
					uses_sj^ = true
				}
			} else if op == .Call_Direct && cur_fn_idx > 0 && d.b == cur_fn_idx &&
				.Is_Tail_Call in mod.flags[u32(nid)] {
				self_tco^ = true
			}
		}
		child, has := get_scan_child(mod, nid, fr.child_idx)
		if has {
			fr.child_idx += 1
			if child == base.INVALID_CORE {
				continue
			}
			if top >= core_ir.MAX_IR_DEPTH {
				em.err = .Max_Depth_Exceeded
				return false
			}
			em.scan_stack[top] = Scan_Frame{node_id = child, child_idx = 0}
			top += 1
		} else {
			top -= 1
		}
	}
	return true
}

@(private = "file")
analyze_module :: proc(em: ^C_Emitter) -> bool {
	mod := em.mod
	for h := 1; h < len(mod.handlers); h += 1 {
		hd := mod.handlers[h]
		mark_fn_wrap(em, hd.return_fn)
		for i := u32(0); i < u32(hd.clauses_len); i += 1 {
			mark_fn_wrap(em, mod.handler_clauses[hd.clauses_start + i].clause_fn)
		}
	}
	for g := 1; g < len(mod.globals); g += 1 {
		dummy_tco := false
		if !scan_tree_flags(
			em, mod.globals[g].init, 0, &em.glob_uses_setjmp[g], &em.glob_has_tf[g], &dummy_tco,
		) {
			return false
		}
	}
	for f := 1; f < len(mod.funcs); f += 1 {
		fn := mod.funcs[f]
		if .Is_Extern in fn.flags {
			continue
		}
		if !scan_tree_flags(
			em, fn.body, u32(f),
			&em.fn_uses_setjmp[f], &em.fn_has_try_finally[f], &em.fn_is_self_tco[f],
		) {
			return false
		}
	}
	return true
}

@(private = "file")
scan_global_deps :: proc(
	em: ^C_Emitter,
	root: base.Core_Id,
	src_g: u32,
	g_count: u32,
	adj: []bool,
	visited_fn: []bool,
) {
	if root == base.INVALID_CORE {
		return
	}
	mod := em.mod
	for i := 0; i < len(visited_fn); i += 1 {
		visited_fn[i] = false
	}
	em.scan_stack[0] = Scan_Frame{node_id = root, child_idx = 0}
	top: u32 = 1
	for top > 0 {
		cur := &em.scan_stack[top - 1]
		nid := cur.node_id
		if cur.child_idx == 0 {
			op := mod.ops[u32(nid)]
			d := mod.data[u32(nid)]
			if op == .Global_Ref && d.a > 0 && d.a < g_count && d.a != src_g {
				adj[d.a * g_count + src_g] = true
			} else if op == .Call_Direct || op == .Fn_Ref || op == .Closure_New {
				fn_idx := d.a if op == .Fn_Ref else d.b
				if fn_idx > 0 && int(fn_idx) < len(mod.funcs) && !visited_fn[fn_idx] {
					visited_fn[fn_idx] = true
					body := mod.funcs[fn_idx].body
					if body != base.INVALID_CORE && top < core_ir.MAX_IR_DEPTH {
						em.scan_stack[top] = Scan_Frame{node_id = body, child_idx = 0}
						top += 1
						continue
					}
				}
			}
		}
		child, ok := get_scan_child(mod, nid, cur.child_idx)
		if ok {
			cur.child_idx += 1
			if child != base.INVALID_CORE && top < core_ir.MAX_IR_DEPTH {
				em.scan_stack[top] = Scan_Frame{node_id = child, child_idx = 0}
				top += 1
			}
		} else {
			top -= 1
		}
	}
}

@(private = "file")
compute_global_topo_order :: proc(em: ^C_Emitter) -> ([]u32, bool) {
	mod := em.mod
	g_count, g_ok := base.int_to_u32(len(mod.globals))
	if !g_ok || g_count <= 1 {
		return nil, true
	}
	adj_len, m_ok := base.checked_mul_u32(g_count, g_count)
	if !m_ok {
		em.err = .Scratch_Alloc_Failed
		return nil, false
	}
	adj, ok1 := alloc_scratch_slice(em.scratch, bool, adj_len)
	indeg, ok2 := alloc_scratch_slice(em.scratch, u32, g_count)
	done, ok3 := alloc_scratch_slice(em.scratch, bool, g_count)
	order, ok4 := alloc_scratch_slice(em.scratch, u32, g_count - 1)
	vis_fn, ok5 := alloc_scratch_slice(em.scratch, bool, u32(len(mod.funcs)))
	if !ok1 || !ok2 || !ok3 || !ok4 || !ok5 {
		em.err = .Scratch_Alloc_Failed
		return nil, false
	}
	for g := u32(1); g < g_count; g += 1 {
		scan_global_deps(em, mod.globals[g].init, g, g_count, adj, vis_fn)
	}
	for dep := u32(1); dep < g_count; dep += 1 {
		for usr := u32(1); usr < g_count; usr += 1 {
			if adj[dep * g_count + usr] {
				indeg[usr] += 1
			}
		}
	}
	for out_n := u32(0); out_n < g_count - 1; out_n += 1 {
		picked: u32 = 0
		for g := u32(1); g < g_count; g += 1 {
			if !done[g] && indeg[g] == 0 {
				picked = g
				break
			}
		}
		if picked == 0 {
			for g := u32(1); g < g_count; g += 1 {
				if !done[g] {
					picked = g
					break
				}
			}
		}
		done[picked] = true
		order[out_n] = picked
		for usr := u32(1); usr < g_count; usr += 1 {
			if adj[picked * g_count + usr] && indeg[usr] > 0 {
				indeg[usr] -= 1
			}
		}
	}
	return order, true
}

@(private = "file")
emit_ctor_field_name_arrays :: proc(em: ^C_Emitter) -> (u32, bool) {
	mod := em.mod
	total_ctors: u32 = 0
	for ti := 1; ti < len(mod.types_table); ti += 1 {
		td := mod.types_table[ti]
		if td.kind != .Variant || td.ctors_len == 0 {
			continue
		}
		for ci := u32(0); ci < u32(td.ctors_len); ci += 1 {
			c := mod.ctors_table[td.ctors_start + ci]
			total_ctors += 1
			if !c.has_named_fields || c.fields_len == 0 {
				continue
			}
			if !c_str(em, "static const char *const exp_cf_") || !c_u64(em, u64(ti)) ||
				!c_byte(em, '_') || !c_u64(em, u64(ci)) || !c_str(em, "[] = {") {
				return 0, false
			}
			for fi := u32(0); fi < u32(c.fields_len); fi += 1 {
				if fi > 0 && !c_str(em, ", ") {
					return 0, false
				}
				fnm := get_str_from_mod(mod, mod.fields_table[c.fields_start + fi].name)
				if !c_cstr_lit(em, transmute([]u8)fnm) {
					return 0, false
				}
			}
			if !c_str(em, "};\n") {
				return 0, false
			}
		}
	}
	return total_ctors, true
}

@(private = "file")
emit_ctor_meta_table :: proc(em: ^C_Emitter) -> bool {
	mod := em.mod
	total_ctors, ok := emit_ctor_field_name_arrays(em)
	if !ok {
		return false
	}
	if total_ctors == 0 {
		return c_str(em, "static const ExpCtorMeta *exp_find_ctor_meta(uint32_t t, uint32_t g) { " +
			"(void)t; (void)g; return NULL; }\n")
	}
	if !c_str(em, "static const ExpCtorMeta exp_ctor_meta_tbl[] = {\n") {
		return false
	}
	for ti := 1; ti < len(mod.types_table); ti += 1 {
		td := mod.types_table[ti]
		if td.kind != .Variant || td.ctors_len == 0 {
			continue
		}
		for ci := u32(0); ci < u32(td.ctors_len); ci += 1 {
			c := mod.ctors_table[td.ctors_start + ci]
			cname := get_str_from_mod(mod, c.name)
			if !c_str(em, "  {") || !c_u64(em, u64(ti)) || !c_str(em, "u, ") ||
				!c_u64(em, u64(c.tag)) || !c_str(em, "u, ") ||
				!c_cstr_lit(em, transmute([]u8)cname) || !c_str(em, ", ") ||
				!c_str(em, "true, " if c.has_named_fields else "false, ") ||
				!c_u64(em, u64(c.fields_len)) || !c_str(em, "u, ") {
				return false
			}
			if c.has_named_fields && c.fields_len > 0 {
				if !c_str(em, "exp_cf_") || !c_u64(em, u64(ti)) || !c_byte(em, '_') ||
					!c_u64(em, u64(ci)) {
					return false
				}
			} else if !c_str(em, "NULL") {
				return false
			}
			if !c_str(em, "},\n") {
				return false
			}
		}
	}
	return c_str(em, "};\nstatic const ExpCtorMeta *exp_find_ctor_meta(uint32_t t, uint32_t g) {\n" +
		"  size_t n = sizeof(exp_ctor_meta_tbl) / sizeof(exp_ctor_meta_tbl[0]);\n" +
		"  for (size_t i = 0; i < n; i++) {\n" +
		"    if (exp_ctor_meta_tbl[i].type_id == t && exp_ctor_meta_tbl[i].tag == g) " +
		"return &exp_ctor_meta_tbl[i];\n" +
		"  }\n  return NULL;\n}\n")
}

@(private = "file")
emit_func_sig_params :: proc(em: ^C_Emitter, fn: core_ir.Core_Func) -> bool {
	total := u32(fn.params_len) + u32(fn.cap_params_len)
	if total == 0 {
		return c_str(em, "(void)")
	}
	if !c_byte(em, '(') {
		return false
	}
	for i := u32(0); i < total; i += 1 {
		if i > 0 && !c_str(em, ", ") {
			return false
		}
		if !c_str(em, "ExpVal _p") || !c_u64(em, u64(i)) {
			return false
		}
	}
	return c_byte(em, ')')
}

@(private = "file")
emit_forward_decls :: proc(em: ^C_Emitter) -> bool {
	mod := em.mod
	for g := 1; g < len(mod.globals); g += 1 {
		if !c_str(em, "static ExpVal exp_glob_") || !c_u64(em, u64(g)) || !c_str(em, ";\n") {
			return false
		}
	}
	for f := 1; f < len(mod.funcs); f += 1 {
		fn := mod.funcs[f]
		if !(.Is_Extern in fn.flags) {
			if !c_str(em, "static ExpVal exp_fn_") || !c_u64(em, u64(f)) ||
				!emit_func_sig_params(em, fn) || !c_str(em, ";\n") {
				return false
			}
		}
		if em.fn_needs_wrap[f] {
			if !c_str(em, "static ExpVal exp_wrap_") || !c_u64(em, u64(f)) ||
				!c_str(em, "(const ExpVal *env, size_t nenv, const ExpVal *args, size_t nargs, " +
					"const ExpVal *caps, size_t ncaps);\n") {
				return false
			}
		}
	}
	return true
}

@(private = "file")
emit_one_handler_clause_meta :: proc(
	em: ^C_Emitter,
	cl: core_ir.Core_Handler_Clause,
) -> bool {
	mod := em.mod
	cls_fn := mod.funcs[u32(cl.clause_fn)]
	is_wrap := false
	is_any := false
	err_ty_u32: u32 = 0
	if cls_fn.params_len == 0 {
		is_any = true
	} else {
		ep_ty := mod.locals[cls_fn.params_start + u32(cls_fn.params_len - 1)].type_id
		if ep_ty == base.INVALID_TYPE {
			is_any = true
		} else {
			td := mod.types_table[u32(ep_ty)]
			is_wrap = td.kind == .Error_Union
			is_any = td.kind == .Error_Union || td.kind == .Poly_Var
			err_ty_u32 = u32(ep_ty)
		}
	}
	return c_str(em, "  {") && c_u64(em, u64(cl.op_index)) && c_str(em, "u, exp_wrap_") &&
		c_u64(em, u64(cl.clause_fn)) && c_str(em, ", ") &&
		c_str(em, "true, " if cl.uses_resume else "false, ") &&
		c_str(em, "true, " if is_wrap else "false, ") &&
		c_str(em, "true, " if is_any else "false, ") &&
		c_u64(em, u64(err_ty_u32)) && c_str(em, "u},\n")
}

@(private = "file")
emit_handler_tables :: proc(em: ^C_Emitter) -> bool {
	mod := em.mod
	for h := 1; h < len(mod.handlers); h += 1 {
		hd := mod.handlers[h]
		is_fail := false
		has_tagged := false
		if u32(hd.effect_id) > 0 && int(hd.effect_id) < len(mod.effects) {
			eff := mod.effects[u32(hd.effect_id)]
			is_fail = get_str_from_mod(mod, eff.name) == "Fail"
			has_tagged = eff.ops_len > 1
		}
		for i := u32(0); i < u32(hd.clauses_len); i += 1 {
			op_i := mod.handler_clauses[hd.clauses_start + i].op_index
			if op_i != 0 && op_i != 0xffff {
				has_tagged = true
			}
		}
		if hd.clauses_len > 0 {
			if !c_str(em, "static const ExpHandlerClause exp_hdl_cls_") || !c_u64(em, u64(h)) ||
				!c_str(em, "[] = {\n") {
				return false
			}
			for i := u32(0); i < u32(hd.clauses_len); i += 1 {
				if !emit_one_handler_clause_meta(em, mod.handler_clauses[hd.clauses_start + i]) {
					return false
				}
			}
			if !c_str(em, "};\n") {
				return false
			}
		}
		if !c_str(em, "static const ExpHandlerDesc exp_hdl_desc_") || !c_u64(em, u64(h)) ||
			!c_str(em, " = {") || !c_u64(em, u64(h)) || !c_str(em, "u, ") ||
			!c_u64(em, u64(hd.shape)) || !c_str(em, "u, ") ||
			!c_str(em, "true, " if is_fail else "false, ") ||
			!c_str(em, "true, " if has_tagged else "false, ") ||
			!c_u64(em, u64(hd.clauses_len)) || !c_str(em, "u, ") {
			return false
		}
		if hd.clauses_len > 0 {
			if !c_str(em, "exp_hdl_cls_") || !c_u64(em, u64(h)) {
				return false
			}
		} else if !c_str(em, "NULL") {
			return false
		}
		if !c_str(em, ", ") {
			return false
		}
		if hd.return_fn != base.INVALID_FUNC {
			if !c_str(em, "exp_wrap_") || !c_u64(em, u64(hd.return_fn)) {
				return false
			}
		} else if !c_str(em, "NULL") {
			return false
		}
		if !c_str(em, "};\n") {
			return false
		}
	}
	return true
}

@(private = "file")
emit_func_wrapper :: proc(em: ^C_Emitter, f_idx: u32) -> bool {
	fn := em.mod.funcs[f_idx]
	if !c_str(em, "static ExpVal exp_wrap_") || !c_u64(em, u64(f_idx)) ||
		!c_str(em, "(const ExpVal *env, size_t nenv, const ExpVal *args, size_t nargs, " +
			"const ExpVal *caps, size_t ncaps) {\n") {
		return false
	}
	if .Is_Extern in fn.flags {
		if !c_str(em, "  (void)env; (void)nenv; (void)caps; (void)ncaps;\n  return ") ||
			!emit_extern_expr_from_slice(em, core_ir.Extern_Id(fn.extern_idx), "args", "nargs") ||
			!c_str(em, ";\n}\n") {
			return false
		}
		return true
	}
	p_cnt := u32(fn.params_len)
	k_cnt := u32(fn.cap_params_len)
	if p_cnt == 0 && k_cnt == 0 {
		return c_str(em, "  (void)env; (void)nenv; (void)args; (void)nargs; " +
			"(void)caps; (void)ncaps;\n  return exp_fn_") &&
			c_u64(em, u64(f_idx)) && c_str(em, "();\n}\n")
	}
	p_sz := p_cnt if p_cnt > 0 else 1
	k_sz := k_cnt if k_cnt > 0 else 1
	if !c_str(em, "  ExpVal p[") || !c_u64(em, u64(p_sz)) || !c_str(em, "]; ExpVal k[") ||
		!c_u64(em, u64(k_sz)) || !c_str(em, "];\n  exp_dispatch_wrap(") ||
		!c_u64(em, u64(p_cnt)) || !c_str(em, ", ") || !c_u64(em, u64(k_cnt)) ||
		!c_str(em, ", env, nenv, args, nargs, caps, ncaps, p, k);\n  return exp_fn_") ||
		!c_u64(em, u64(f_idx)) || !c_byte(em, '(') {
		return false
	}
	for i := u32(0); i < p_cnt; i += 1 {
		if i > 0 && !c_str(em, ", ") {
			return false
		}
		if !c_str(em, "p[") || !c_u64(em, u64(i)) || !c_byte(em, ']') {
			return false
		}
	}
	for i := u32(0); i < k_cnt; i += 1 {
		if (p_cnt > 0 || i > 0) && !c_str(em, ", ") {
			return false
		}
		if !c_str(em, "k[") || !c_u64(em, u64(i)) || !c_byte(em, ']') {
			return false
		}
	}
	return c_str(em, ");\n}\n")
}

@(private = "file")
emit_func_prologue :: proc(em: ^C_Emitter, fn: core_ir.Core_Func, f_idx: u32) -> bool {
	if !c_str(em, "static ExpVal exp_fn_") || !c_u64(em, u64(f_idx)) ||
		!emit_func_sig_params(em, fn) || !c_str(em, " {\n") {
		return false
	}
	em.indent = 1
	if em.cur_has_tf {
		if !c_str(em, "  ExpUw *_uw = (ExpUw *)exp_xcalloc(1, sizeof(ExpUw));\n") {
			return false
		}
	}
	loc_cnt := u32(fn.locals_len)
	if loc_cnt > 0 {
		if em.cur_uses_setjmp {
			if !c_str(em, "  ExpVal *_L = (ExpVal *)exp_xcalloc(") || !c_u64(em, u64(loc_cnt)) ||
				!c_str(em, ", sizeof(ExpVal));\n") {
				return false
			}
		} else {
			for i := u32(0); i < loc_cnt; i += 1 {
				if !c_str(em, "  ExpVal _l") || !c_u64(em, u64(i)) ||
					!c_str(em, " = exp_unit();\n") {
					return false
				}
			}
		}
	}
	p_off := fn.params_start - fn.locals_start
	for i := u32(0); i < u32(fn.params_len); i += 1 {
		loc := core_ir.Local_Id(fn.locals_start + p_off + i)
		if !c_indent(em) || !c_local_ref(em, loc) || !c_str(em, " = _p") ||
			!c_u64(em, u64(i)) || !c_str(em, ";\n") {
			return false
		}
	}
	c_off := fn.cap_params_start - fn.locals_start
	for i := u32(0); i < u32(fn.cap_params_len); i += 1 {
		loc := core_ir.Local_Id(fn.locals_start + c_off + i)
		if !c_indent(em) || !c_local_ref(em, loc) || !c_str(em, " = _p") ||
			!c_u64(em, u64(u32(fn.params_len) + i)) || !c_str(em, ";\n") {
			return false
		}
	}
	if em.cur_self_tco {
		if !c_str(em, "_tco_entry: ;\n") {
			return false
		}
	}
	return true
}

@(private = "file")
emit_all_funcs :: proc(em: ^C_Emitter) -> bool {
	mod := em.mod
	for f := u32(1); int(f) < len(mod.funcs); f += 1 {
		fn := mod.funcs[f]
		if !(.Is_Extern in fn.flags) {
			em.cur_fn = fn
			em.has_cur_fn = true
			em.cur_uses_setjmp = em.fn_uses_setjmp[f]
			em.cur_has_tf = em.fn_has_try_finally[f]
			em.cur_self_tco = em.fn_is_self_tco[f]
			em.temp_seq = 0
			em.scope_seq = 0
			em.scope_len = 0
			em.temp_pool_len = 0
			if !emit_func_prologue(em, fn, f) {
				return false
			}
			if fn.body != base.INVALID_CORE && !emit_stmt_tree(em, fn.body, Emit_Dest{kind = .Return}) {
				return false
			}
			em.indent = 0
			em.has_cur_fn = false
			if !c_str(em, "  return exp_unit();\n}\n") {
				return false
			}
		}
		if em.fn_needs_wrap[f] && !emit_func_wrapper(em, f) {
			return false
		}
	}
	return true
}

@(private = "file")
emit_all_globals :: proc(em: ^C_Emitter) -> bool {
	mod := em.mod
	order, ok := compute_global_topo_order(em)
	if !ok {
		return false
	}
	for gid in order {
		g := mod.globals[gid]
		if g.init == base.INVALID_CORE {
			continue
		}
		em.cur_fn = {}
		em.has_cur_fn = false
		em.cur_uses_setjmp = em.glob_uses_setjmp[gid]
		em.cur_has_tf = em.glob_has_tf[gid]
		em.cur_self_tco = false
		em.temp_seq = 0
		em.scope_seq = 0
		em.scope_len = 0
		em.temp_pool_len = 0
		if !c_str(em, "static ExpVal exp_init_g_") || !c_u64(em, u64(gid)) ||
			!c_str(em, "(void) {\n") {
			return false
		}
		em.indent = 1
		if em.cur_has_tf {
			if !c_str(em, "  ExpUw *_uw = (ExpUw *)exp_xcalloc(1, sizeof(ExpUw));\n") {
				return false
			}
		}
		if !emit_stmt_tree(em, g.init, Emit_Dest{kind = .Return}) {
			return false
		}
		em.indent = 0
		if !c_str(em, "  return exp_unit();\n}\n") {
			return false
		}
	}
	if !c_str(em, "static void exp_init_globals(void) {\n") {
		return false
	}
	for gid in order {
		g := mod.globals[gid]
		if g.init == base.INVALID_CORE {
			if !c_str(em, "  exp_glob_") || !c_u64(em, u64(gid)) || !c_str(em, " = exp_unit();\n") {
				return false
			}
		} else {
			if !c_str(em, "  exp_glob_") || !c_u64(em, u64(gid)) || !c_str(em, " = exp_init_g_") ||
				!c_u64(em, u64(gid)) || !c_str(em, "();\n  if (exp_fail_active) return;\n") {
				return false
			}
		}
	}
	return c_str(em, "}\n")
}

@(private = "file")
find_c_entry_func :: proc(mod: ^core_ir.Core_Module) -> (base.Func_Id, bool) {
	candidates := [3]string{"__exp_main", "main", "__module_main"}
	for cand in candidates {
		for ex in mod.exports {
			if ex.kind == .Func && get_str_from_mod(mod, ex.name) == cand {
				if u32(ex.func_id) > 0 && int(ex.func_id) < len(mod.funcs) {
					fn := mod.funcs[u32(ex.func_id)]
					if !(.Is_Extern in fn.flags) && fn.params_len == 0 && fn.cap_params_len == 0 {
						return ex.func_id, true
					}
				}
			}
		}
	}
	for cand in candidates {
		for f := len(mod.funcs) - 1; f >= 1; f -= 1 {
			fn := mod.funcs[f]
			if !(.Is_Extern in fn.flags) && fn.params_len == 0 && fn.cap_params_len == 0 &&
				get_str_from_mod(mod, fn.name) == cand {
				return fn.id, true
			}
		}
	}
	return base.INVALID_FUNC, false
}

@(private = "file")
emit_main_call_and_fail_check :: proc(em: ^C_Emitter, fn_id: base.Func_Id) -> bool {
	return c_str(em, "  (void)exp_fn_") && c_u64(em, u64(fn_id)) && c_str(em, "();\n" +
		"  if (exp_fail_active) {\n" +
		"    ExpVal fs = exp_val_show_str(exp_fail_val);\n" +
		"    ExpStr *s = (ExpStr *)fs.v.p;\n" +
		"    fprintf(stderr, \"FAIL: %.*s\\n\", (int)s->len, s->data);\n" +
		"    return 3;\n  }\n")
}

@(private = "file")
emit_c_main :: proc(em: ^C_Emitter) -> bool {
	if em.opts.no_main {
		return true
	}
	entry_fn, found := find_c_entry_func(em.mod)
	if !c_str(em, "int main(void) {\n  exp_init_globals();\n  if (exp_fail_active) {\n" +
		"    ExpVal fs = exp_val_show_str(exp_fail_val);\n" +
		"    ExpStr *s = (ExpStr *)fs.v.p;\n" +
		"    fprintf(stderr, \"FAIL: %.*s\\n\", (int)s->len, s->data);\n" +
		"    return 3;\n  }\n") {
		return false
	}
	if found {
		if !emit_main_call_and_fail_check(em, entry_fn) {
			return false
		}
	} else if em.opts.include_tests {
		for td in em.mod.tests {
			if !emit_main_call_and_fail_check(em, td.fn_id) {
				return false
			}
		}
	}
	return c_str(em, "  return 0;\n}\n")
}

@(private = "file")
init_emitter :: proc(
	em: ^C_Emitter,
	mod: ^core_ir.Core_Module,
	opts: Emit_Options,
	out: ^base.Byte_Builder,
	counters: ^base.Work_Counters,
	scratch: mem.Allocator,
) -> bool {
	fn_cnt, f_ok := base.int_to_u32(len(mod.funcs))
	gl_cnt, g_ok := base.int_to_u32(len(mod.globals))
	if !f_ok || !g_ok || len(mod.ops) == 0 {
		em.err = .Invalid_Module
		return false
	}
	em^ = C_Emitter{mod = mod, opts = opts, out = out, counters = counters, scratch = scratch}
	ok1, ok2, ok3, ok4, ok5, ok6, ok7, ok8, ok9, ok10: bool
	em.fn_needs_wrap, ok1 = alloc_scratch_slice(scratch, bool, fn_cnt)
	em.fn_uses_setjmp, ok2 = alloc_scratch_slice(scratch, bool, fn_cnt)
	em.fn_has_try_finally, ok3 = alloc_scratch_slice(scratch, bool, fn_cnt)
	em.fn_is_self_tco, ok4 = alloc_scratch_slice(scratch, bool, fn_cnt)
	em.glob_uses_setjmp, ok5 = alloc_scratch_slice(scratch, bool, gl_cnt)
	em.glob_has_tf, ok6 = alloc_scratch_slice(scratch, bool, gl_cnt)
	em.scan_stack, ok7 = alloc_scratch_slice(scratch, Scan_Frame, core_ir.MAX_IR_DEPTH)
	em.stmt_stack, ok8 = alloc_scratch_slice(scratch, Stmt_Frame, core_ir.MAX_IR_DEPTH)
	em.scope_stack, ok9 = alloc_scratch_slice(scratch, Scope_Entry, core_ir.MAX_IR_DEPTH)
	em.temp_pool, ok10 = alloc_scratch_slice(scratch, u32, core_ir.MAX_IR_DEPTH * 8)
	if !(ok1 && ok2 && ok3 && ok4 && ok5 && ok6 && ok7 && ok8 && ok9 && ok10) {
		em.err = .Scratch_Alloc_Failed
		return false
	}
	return true
}

emit_c_module :: proc(
	mod: ^core_ir.Core_Module,
	opts: Emit_Options,
	out: ^base.Byte_Builder,
	counters: ^base.Work_Counters,
	scratch: mem.Allocator,
) -> Emit_Result {
	assert(mod != nil && out != nil && scratch.procedure != nil)
	em: C_Emitter
	if !init_emitter(&em, mod, opts, out, counters, scratch) {
		return Emit_Result{ok = false, error = em.err}
	}
	if !analyze_module(&em) {
		return Emit_Result{ok = false, error = em.err}
	}
	node_bytes, mul_ok := base.checked_mul_u32(u32(len(mod.ops)), 48)
	if mul_ok {
		hint, add_ok := base.checked_add_u32(node_bytes, 32768)
		if add_ok && hint <= out.max_capacity_bytes {
			_ = base.pre_size(out, hint)
		}
	}
	rt_helpers, rt_bytes, rt_ok := emit_full_c_runtime(out)
	if !rt_ok {
		return Emit_Result{ok = false, error = .Output_Capacity_Exceeded}
	}
	if !emit_ctor_meta_table(&em) || !emit_forward_decls(&em) || !emit_handler_tables(&em) ||
		!emit_all_funcs(&em) || !emit_all_globals(&em) || !emit_c_main(&em) {
		return Emit_Result{ok = false, error = em.err}
	}
	if counters != nil {
		counters.emitted_runtime_helpers += u64(rt_helpers)
	}
	return Emit_Result{
		ok              = true,
		error           = .None,
		runtime_helpers = rt_helpers,
		runtime_bytes   = rt_bytes,
	}
}
