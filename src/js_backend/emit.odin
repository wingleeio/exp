package js_backend

import "core:math"
import "core:mem"
import "core:strconv"
import "exp:base"
import "exp:core_ir"

Source_File_Info :: struct {
	module_id:   base.Module_Id,
	source_name: string,
	source:      string,
}

Emit_Options :: struct {
	source_name:     string,
	js_file_name:    string,
	emit_source_map: bool,
	emit_dts:        bool,
	virtual_clock:   bool,
	include_tests:   bool,
	extra_sources:   []Source_File_Info,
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
Variant_Layout_Kind :: enum u8 {
	Enum_Int,
	Named_Small,
	Positional_Wide,
	Struct_Plain,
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
Active_Label :: struct {
	label_id: core_ir.Label_Id,
	dest:     Emit_Dest,
}

@(private = "package")
Active_Fail_Target :: struct {
	is_local_catch: bool,
	catch_label_id: u32,
	failed_temp_id: u32,
	is_async:       bool,
}

@(private = "package")
Scan_Frame :: struct {
	node_id:     base.Core_Id,
	child_idx:   u32,
	block_depth: u32,
}

@(private = "package")
Expr_Frame :: struct {
	node_id:   base.Core_Id,
	step:      u32,
	aux_a:     u32,
	aux_b:     u32,
}

@(private = "package")
Stmt_Frame :: struct {
	node_id:     base.Core_Id,
	dest:        Emit_Dest,
	step:        u32,
	aux_a:       u32,
	aux_b:       u32,
	aux_c:       u32,
	temp_base:   u32,
	temp_count:  u32,
}

@(private = "package")
Js_Emitter :: struct {
	mod:                   ^core_ir.Core_Module,
	ranges:                []core_ir.Int_Range,
	opts:                  Emit_Options,
	js_out:                ^base.Byte_Builder,
	sm:                    Source_Map_Writer,
	counters:              ^base.Work_Counters,
	scratch:               mem.Allocator,
	needs:                 Runtime_Needs,
	node_simple:           []bool,
	node_suspends:         []bool,
	fn_is_exported:        []bool,
	fn_export_name:        []base.Str_Id,
	fn_needs_wrapper:      []bool,
	fn_direct_ident:       []bool,
	fn_is_self_tco:        []bool,
	fn_is_mutual_tco:      []bool,
	fn_extern_ref:         []bool,
	global_is_exported:    []bool,
	global_export_name:    []base.Str_Id,
	global_needs_wrapper:  []bool,
	extern_used:           []bool,
	extern_import_alias:   []u32,
	local_hoisted:         []bool,
	local_declared:        []bool,
	local_mutated:         []bool,
	local_name_mode:       []u8,
	local_inline_rhs:      []base.Core_Id,
	local_hdl_state:       []u8,
	local_hdl_id:          []base.Handler_Id,
	local_hdl_extra:       []u32,
	local_hdl_skip_bind:   []bool,
	handler_hoisted:       []bool,
	hoisted_nullary_tags:  u64,
	dict_hoist_id:         []u32,
	dict_hoist_nodes:      []base.Core_Id,
	dict_hoist_count:      u32,
	exported_name_set:     []base.Str_Id,
	scan_stack:            []Scan_Frame,
	expr_stack:            []Expr_Frame,
	stmt_stack:            []Stmt_Frame,
	label_stack:           []Active_Label,
	label_len:             u32,
	fail_stack:            []Active_Fail_Target,
	fail_len:              u32,
	temp_pool:             []u32,
	temp_pool_len:         u32,
	sort_buf:              []u32,
	cur_fn:                core_ir.Core_Func,
	has_cur_fn:            bool,
	cur_fn_self_tco:       bool,
	cur_fn_in_tco_step:    bool,
	indent:                u16,
	temp_seq:              u32,
	label_seq:             u32,
	cps_k_seq:             u32,
	active_ctrl_prompt_t:  u32,
	active_ctrl_body_k_t:  u32,
	cps_break_k:              i32,
	cps_cont_k:               i32,
	ty_needs_marshal:         []u8,
	marshal_visit_bits:       []u64,
	marshal_work_stack:       []base.Type_Id,
	marshal_dir:              []u8,
	fail_err_types:           []bool,
	fail_err_needs_marshal:   []bool,
	has_exported_fail_fn:     bool,
	has_fail_err_marshal:     bool,
	sync_fail_elided:         bool,
	sorted_field_indices:     []u32,
	err:                      Emit_Error_Kind,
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
	raw, err := scratch.procedure(
		scratch.data,
		.Alloc,
		int(bytes),
		align_of(T),
		nil,
		0,
	)
	if err != nil {
		return nil, false
	}
	return ([^]T)(raw_data(raw))[:count], true
}

@(private = "package")
free_scratch_slice :: proc(scratch: mem.Allocator, slice: []$T) {
	if len(slice) > 0 && scratch.procedure != nil {
		mem.free_with_size(raw_data(slice), len(slice) * size_of(T), scratch)
	}
}

@(private = "package")
get_str_from_mod :: proc(mod: ^core_ir.Core_Module, id: base.Str_Id) -> string {
	if id == base.INVALID_STR || mod.interner == nil {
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
get_variant_layout :: proc(
	mod: ^core_ir.Core_Module,
	td: core_ir.Core_Type_Desc,
) -> (Variant_Layout_Kind, u16) {
	payload_ctors: u32 = 0
	max_arity: u16 = 0
	end, ok := base.checked_add_u32(td.ctors_start, u32(td.ctors_len))
	if !ok || int(end) > len(mod.ctors_table) {
		return .Enum_Int, 0
	}
	for i := td.ctors_start; i < end; i += 1 {
		c := mod.ctors_table[i]
		if c.fields_len > 0 {
			payload_ctors += 1
			if c.fields_len > max_arity {
				max_arity = c.fields_len
			}
		}
	}
	if payload_ctors == 0 {
		return .Enum_Int, 0
	}
	if td.kind == .Variant && td.ctors_len == 1 && td.has_mut_fields && payload_ctors == 1 {
		return .Struct_Plain, max_arity
	}
	if payload_ctors > 4 {
		return .Positional_Wide, max_arity
	}
	return .Named_Small, max_arity
}

@(private = "package")
option_needs_box :: proc(mod: ^core_ir.Core_Module, elem_ty: base.Type_Id) -> bool {
	real_ty := unwrap_distinct_type(mod, elem_ty)
	idx := u32(real_ty)
	if idx == 0 || int(idx) >= len(mod.types_table) {
		return true
	}
	kind := mod.types_table[idx].kind
	switch kind {
	case .Unit, .Option, .Poly_Var:
		return true
	case .Never, .Bool, .Int, .Float, .String, .Bytes, .Record, .Tuple, .Variant, .List,
		.Vector, .Map, .Ref, .Fn, .Handler, .Error_Union, .Fiber, .Channel, .Semaphore,
		.Opaque_Extern:
		return false
	}
	unreachable()
}

@(private = "package")
get_option_nesting_depth :: proc(mod: ^core_ir.Core_Module, ty_id: base.Type_Id) -> u32 {
	cur := ty_id
	depth: u32 = 0
	for step := u32(0); step < 16; step += 1 {
		real := unwrap_distinct_type(mod, cur)
		idx := u32(real)
		if idx == 0 || int(idx) >= len(mod.types_table) {
			break
		}
		td := mod.types_table[idx]
		if td.kind != .Option {
			break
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
	coll_id: base.Core_Id,
	is_map: bool,
) -> bool {
	node_depth := get_option_nesting_depth(mod, mod.types[u32(node_id)])
	if node_depth == 0 {
		return false
	}
	elem_ty := base.INVALID_TYPE
	if u32(coll_id) > 0 && int(u32(coll_id)) < len(mod.types) {
		coll_ty := unwrap_distinct_type(mod, mod.types[u32(coll_id)])
		if u32(coll_ty) > 0 && int(u32(coll_ty)) < len(mod.types_table) {
			cd := mod.types_table[u32(coll_ty)]
			elem_ty = cd.value_type if is_map else cd.elem_type
		}
	}
	return node_depth > get_option_nesting_depth(mod, elem_ty)
}

@(private = "package")
get_option_show_mode :: proc(mod: ^core_ir.Core_Module, ty_id: base.Type_Id) -> (bool, u32) {
	real := unwrap_distinct_type(mod, ty_id)
	idx := u32(real)
	if idx == 0 || int(idx) >= len(mod.types_table) {
		return false, 0
	}
	td := mod.types_table[idx]
	if td.kind != .Option {
		return false, 0
	}
	if !option_needs_box(mod, td.elem_type) {
		return true, 0
	}
	return true, get_option_nesting_depth(mod, real)
}

@(private = "package")
find_custom_show_fn :: proc(mod: ^core_ir.Core_Module, id: base.Core_Id) -> (base.Func_Id, bool) {
	idx := u32(id)
	if mod.ops[idx] != .Show_Value {
		return base.INVALID_FUNC, false
	}
	fn_idx := mod.data[idx].b
	if fn_idx == 0 || int(fn_idx) >= len(mod.funcs) {
		return base.INVALID_FUNC, false
	}
	return base.Func_Id(fn_idx), true
}

@(private = "package")
is_primitive_eq_type :: proc(mod: ^core_ir.Core_Module, ty_id: base.Type_Id) -> bool {
	real_ty := unwrap_distinct_type(mod, ty_id)
	idx := u32(real_ty)
	if idx == 0 || int(idx) >= len(mod.types_table) {
		return false
	}
	td := mod.types_table[idx]
	switch td.kind {
	case .Unit, .Never, .Bool, .Int, .Float, .String, .Opaque_Extern:
		return true
	case .Variant, .Error_Union:
		layout, _ := get_variant_layout(mod, td)
		return layout == .Enum_Int
	case .Bytes, .Record, .Tuple, .Option, .List, .Vector, .Map, .Ref, .Fn, .Handler,
		.Fiber, .Channel, .Semaphore, .Poly_Var:
		return false
	}
	unreachable()
}

@(private = "package")
is_js_reserved_word :: proc(s: string) -> bool {
	switch s {
	case "arguments", "async", "await", "break", "case", "catch", "class", "const",
		"continue", "debugger", "default", "delete", "do", "else", "enum", "eval", "export",
		"extends", "false", "finally", "for", "function", "if", "implements", "import", "in",
		"instanceof", "interface", "let", "new", "null", "package", "private", "protected",
		"public", "return", "static", "super", "switch", "this", "throw", "true", "try",
		"typeof", "undefined", "var", "void", "while", "with", "yield":
		return true
	}
	return false
}

@(private = "package")
is_valid_js_ident :: proc(s: string) -> bool {
	if len(s) == 0 {
		return false
	}
	for i := 0; i < len(s); i += 1 {
		ch := s[i]
		is_alpha := (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') || ch == '_' || ch == '$'
		is_digit := ch >= '0' && ch <= '9'
		if i == 0 {
			if !is_alpha {
				return false
			}
		} else if !is_alpha && !is_digit {
			return false
		}
	}
	return true
}

@(private = "file")
INDENT_SPACES :: "                                                                "

@(private = "package")
js_byte :: proc(em: ^Js_Emitter, ch: byte) -> bool {
	if !base.push_byte(em.js_out, ch) {
		em.err = .Output_Capacity_Exceeded
		return false
	}
	if em.sm.enabled {
		if ch != '\n' {
			em.sm.gen_col += 1
		} else {
			sm_advance_byte(&em.sm, ch)
		}
	}
	return true
}

@(private = "package")
js_str :: proc(em: ^Js_Emitter, text: string) -> bool {
	if !base.push_string(em.js_out, text) {
		em.err = .Output_Capacity_Exceeded
		return false
	}
	if em.sm.enabled {
		raw := transmute([]byte)text
		n := len(raw)
		i := 0
		for i < n {
			ch := raw[i]
			if ch == '\n' || ch >= 0x80 {
				em.sm.gen_col += u32(i)
				sm_advance_string(&em.sm, text[i:])
				return true
			}
			i += 1
		}
		em.sm.gen_col += u32(n)
	}
	return true
}

@(private = "package")
js_nl :: proc(em: ^Js_Emitter) -> bool {
	return js_byte(em, '\n')
}

@(private = "package")
js_indent :: proc(em: ^Js_Emitter) -> bool {
	spaces := u32(em.indent) * 2
	if spaces == 0 {
		return true
	}
	pad := INDENT_SPACES
	for spaces > 0 {
		chunk := min(spaces, u32(len(pad)))
		if !base.push_string(em.js_out, pad[:chunk]) {
			em.err = .Output_Capacity_Exceeded
			return false
		}
		if em.sm.enabled {
			em.sm.gen_col += chunk
		}
		spaces -= chunk
	}
	return true
}

@(private = "package")
js_i64 :: proc(em: ^Js_Emitter, v: i64) -> bool {
	start := em.js_out.len_bytes
	if !base.push_i64(em.js_out, v) {
		em.err = .Output_Capacity_Exceeded
		return false
	}
	if em.sm.enabled {
		em.sm.gen_col += em.js_out.len_bytes - start
	}
	return true
}

@(private = "package")
js_u64 :: proc(em: ^Js_Emitter, v: u64) -> bool {
	start := em.js_out.len_bytes
	if !base.push_u64(em.js_out, v) {
		em.err = .Output_Capacity_Exceeded
		return false
	}
	if em.sm.enabled {
		em.sm.gen_col += em.js_out.len_bytes - start
	}
	return true
}

@(private = "package")
js_f64 :: proc(em: ^Js_Emitter, v: f64) -> bool {
	if math.is_nan(v) {
		return js_str(em, "NaN")
	}
	if math.is_inf(v, 1) {
		return js_str(em, "Infinity")
	}
	if math.is_inf(v, -1) {
		return js_str(em, "(-Infinity)")
	}
	bits := transmute(u64)v
	if bits == 0x8000_0000_0000_0000 {
		return js_str(em, "(-0)")
	}
	if v >= -999999.0 && v <= 999999.0 {
		iv := i64(v)
		if f64(iv) == v {
			return js_i64(em, iv)
		}
	}
	start := em.js_out.len_bytes
	if !base.push_f64(em.js_out, v) {
		em.err = .Output_Capacity_Exceeded
		return false
	}
	if em.sm.enabled {
		em.sm.gen_col += em.js_out.len_bytes - start
	}
	return true
}

@(private = "package")
js_int_norm_const :: proc(em: ^Js_Emitter, v: i64) -> bool {
	if v >= core_ir.SAFE_INT53_MIN && v <= core_ir.SAFE_INT53_MAX {
		if v < 0 {
			return js_byte(em, '(') && js_i64(em, v) && js_byte(em, ')')
		}
		return js_i64(em, v)
	}
	if v < 0 {
		return js_byte(em, '(') && js_i64(em, v) && js_str(em, "n)")
	}
	return js_i64(em, v) && js_byte(em, 'n')
}

@(private = "package")
js_quoted_str :: proc(em: ^Js_Emitter, text: string) -> bool {
	start := em.js_out.len_bytes
	if !base.push_json_string(em.js_out, text) {
		em.err = .Output_Capacity_Exceeded
		return false
	}
	sm_advance_string(&em.sm, string(em.js_out.data[start:em.js_out.len_bytes]))
	return true
}

@(private = "package")
js_ascii_str :: proc(em: ^Js_Emitter, text: string) -> bool {
	if !base.push_string(em.js_out, text) {
		em.err = .Output_Capacity_Exceeded
		return false
	}
	if em.sm.enabled {
		em.sm.gen_col += u32(len(text))
	}
	return true
}

@(private = "package")
ARG_IS_NODE :: u32(1) << 31

@(private = "package")
effective_fn_abi :: proc(em: ^Js_Emitter, fn: core_ir.Core_Func) -> core_ir.Abi_Mode {
	if fn.abi_mode == .Fail && em.sync_fail_elided {
		return .Pure
	}
	return fn.abi_mode
}

@(private = "package")
effective_node_abi :: proc(em: ^Js_Emitter, id: base.Core_Id) -> core_ir.Abi_Mode {
	abi := em.mod.abi_modes[u32(id)]
	if abi == .Fail && em.sync_fail_elided {
		return .Pure
	}
	return abi
}

@(private = "file")
emit_atomic_leaf :: proc(em: ^Js_Emitter, id: base.Core_Id) -> bool {
	mod := em.mod
	idx := u32(id)
	d := mod.data[idx]
	switch mod.ops[idx] {
	case .Local_Get:
		return js_local_name(em, core_ir.Local_Id(d.a))
	case .Const_Unit, .Option_None:
		return js_ascii_str(em, "undefined")
	case .Const_Bool:
		return js_ascii_str(em, "true" if d.a != 0 else "false")
	case .Const_Int:
		return js_int_norm_const(em, mod.int_pool[d.a])
	case .Const_Float:
		fv := mod.float_pool[d.a]
		if fv < 0 && !math.is_inf(fv, -1) && !math.is_nan(fv) {
			return js_byte(em, '(') && js_f64(em, fv) && js_byte(em, ')')
		}
		return js_f64(em, fv)
	case .Const_String:
		return js_quoted_str(em, string(core_ir.get_str_bytes(mod, d.a, d.b)))
	case .Global_Ref:
		return js_global_name(em, core_ir.Global_Id(d.a))
	case .Fn_Ref:
		return js_fn_name(em, base.Func_Id(d.a))
	case .Closure_New:
		return js_fn_name(em, base.Func_Id(d.b))
	case .Call_Extern:
		if jm, is_js := mod.externs[d.b].target_meta.(core_ir.Js_Extern_Meta); is_js {
			return emit_extern_raw_path(em, get_str_from_mod(mod, jm.foreign_name))
		}
		return js_ascii_str(em, "undefined")
	case .Invalid, .Const_Bytes, .Local_Set,
		.Unary_Op, .Binary_Op, .String_Concat, .String_Format, .Show_Value, .Eq_Value,
		.Compare_Value, .Record_New, .Record_Get, .Record_Update, .Record_Extend,
		.Record_Restrict, .Tuple_New, .Tuple_Get, .Variant_New, .Variant_Tag, .Variant_Field,
		.Variant_Field_Set,
		.Option_Some, .Option_Is_Some, .Option_Unwrap, .List_New, .List_Get,
		.List_Len, .List_Set, .List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_New,
		.Map_Get, .Map_Set, .Map_Op, .String_Op, .Bytes_Op, .Ref_New, .Ref_Get, .Ref_Set,
		.Range_New, .Seq, .Let_Bind, .If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str,
		.Loop_While, .Loop_For_Range, .Loop_For_Each, .Loop_Infinite, .Break_Loop,
		.Continue_Loop, .Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally,
		.Drop_Affine, .Defect_Trap, .Call_Direct, .Call_Indirect, .Dict_Make,
		.Dict_Call, .Handler_New, .Handle_Scope, .Perform_Service, .Perform_Fail,
		.Perform_Control, .Resume_Cont, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag,
		.Async_Prim, .Print_Val, .Assert_Cond, .Assert_Eq:
		unreachable()
	}
	unreachable()
}

@(private = "package")
js_temp_name :: proc(em: ^Js_Emitter, temp_id: u32) -> bool {
	if temp_id & ARG_IS_NODE != 0 {
		return emit_atomic_leaf(em, base.Core_Id(temp_id & ~ARG_IS_NODE))
	}
	return js_ascii_str(em, "$t") && js_u64(em, u64(temp_id))
}

@(private = "package")
js_sanitized_ident :: proc(em: ^Js_Emitter, raw: string) -> bool {
	for i := 0; i < len(raw); i += 1 {
		ch := raw[i]
		ok_ch := (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') ||
			(ch >= '0' && ch <= '9') || ch == '_'
		if !js_byte(em, ch if ok_ch else '_') {
			return false
		}
	}
	return true
}

@(private = "package")
js_fn_name :: proc(em: ^Js_Emitter, fn_id: base.Func_Id) -> bool {
	idx := u32(fn_id)
	assert(idx > 0 && int(idx) < len(em.mod.funcs))
	if em.fn_direct_ident[idx] {
		return js_ascii_str(em, get_str_from_mod(em.mod, em.fn_export_name[idx]))
	}
	fn := em.mod.funcs[idx]
	name := get_str_from_mod(em.mod, fn.name)
	if len(name) == 0 {
		return js_str(em, "$f") && js_u64(em, u64(idx))
	}
	if !js_str(em, "$f") || !js_u64(em, u64(idx)) || !js_byte(em, '_') {
		return false
	}
	return js_sanitized_ident(em, name)
}

@(private = "package")
js_global_name :: proc(em: ^Js_Emitter, gid: core_ir.Global_Id) -> bool {
	idx := u32(gid)
	assert(idx > 0 && int(idx) < len(em.mod.globals))
	glb := em.mod.globals[idx]
	if em.global_is_exported[idx] && !em.global_needs_wrapper[idx] {
		exp_name := get_str_from_mod(em.mod, em.global_export_name[idx])
		if is_valid_js_ident(exp_name) && !is_js_reserved_word(exp_name) {
			return js_str(em, exp_name)
		}
	}
	name := get_str_from_mod(em.mod, glb.name)
	if !js_str(em, "$g") || !js_u64(em, u64(idx)) || !js_byte(em, '_') {
		return false
	}
	return js_sanitized_ident(em, name)
}

@(private = "package")
js_local_name :: proc(em: ^Js_Emitter, loc_id: core_ir.Local_Id) -> bool {
	idx := u32(loc_id)
	assert(idx > 0 && int(idx) < len(em.mod.locals))
	loc := em.mod.locals[idx]
	name := get_str_from_mod(em.mod, loc.name)
	mode := em.local_name_mode[idx]
	if mode == 0 {
		valid := is_valid_js_ident(name) && name[0] != '$'
		if em.has_cur_fn && valid && !is_js_reserved_word(name) {
			unique := true
			l_end := em.cur_fn.locals_start + u32(em.cur_fn.locals_len)
			for i := em.cur_fn.locals_start; i < l_end; i += 1 {
				if i != idx && em.mod.locals[i].name == loc.name {
					unique = false
					break
				}
			}
			if unique && !name_collides_with_module(em, loc.name) {
				mode = 1
			}
		}
		if mode == 0 {
			mode = 2 if valid else 3
		}
		em.local_name_mode[idx] = mode
	}
	if mode == 1 {
		return js_ascii_str(em, name)
	}
	if mode == 2 {
		return js_ascii_str(em, name) && js_byte(em, '$') && js_u64(em, u64(idx))
	}
	return js_ascii_str(em, "$l") && js_u64(em, u64(idx))
}

@(private = "file")
is_js_runtime_global :: proc(s: string) -> bool {
	switch s {
	case "Array", "ArrayBuffer", "BigInt", "Date", "Infinity", "JSON", "Math", "NaN", "Number",
		"Object", "Promise", "String", "Symbol", "TextDecoder", "TextEncoder", "Uint8Array",
		"console", "globalThis", "isFinite", "queueMicrotask", "setTimeout":
		return true
	}
	return false
}

@(private = "file")
insert_exported_name :: proc(set: []base.Str_Id, name: base.Str_Id) {
	if name == base.INVALID_STR || len(set) == 0 {
		return
	}
	mask := u32(len(set)) - 1
	slot := (u32(name) * 2654435761) & mask
	for {
		cur := set[slot]
		if cur == base.INVALID_STR || cur == name {
			set[slot] = name
			return
		}
		slot = (slot + 1) & mask
	}
}

@(private = "file")
build_exported_name_set :: proc(em: ^Js_Emitter) -> bool {
	cnt := u32(0)
	for i := 1; i < len(em.mod.funcs); i += 1 {
		if em.fn_is_exported[i] && !em.fn_needs_wrapper[i] {
			cnt += 1
		}
	}
	for i := 1; i < len(em.mod.globals); i += 1 {
		if em.global_is_exported[i] && !em.global_needs_wrapper[i] {
			cnt += 1
		}
	}
	for ex in em.mod.exports {
		if ex.kind == .Func && ex.js_export.class_name != base.INVALID_STR {
			cnt += 1
		}
	}
	if cnt == 0 {
		return true
	}
	cap_n := u32(16)
	for cap_n < cnt * 2 + 4 {
		cap_n *= 2
	}
	set, ok := alloc_scratch_slice(em.scratch, base.Str_Id, cap_n)
	if !ok {
		em.err = .Scratch_Alloc_Failed
		return false
	}
	em.exported_name_set = set
	for i := 1; i < len(em.mod.funcs); i += 1 {
		if em.fn_is_exported[i] && !em.fn_needs_wrapper[i] {
			insert_exported_name(set, em.fn_export_name[i])
		}
	}
	for i := 1; i < len(em.mod.globals); i += 1 {
		if em.global_is_exported[i] && !em.global_needs_wrapper[i] {
			insert_exported_name(set, em.global_export_name[i])
		}
	}
	for ex in em.mod.exports {
		if ex.kind == .Func && ex.js_export.class_name != base.INVALID_STR {
			insert_exported_name(set, ex.js_export.class_name)
		}
	}
	return true
}

@(private = "file")
name_collides_with_module :: proc(em: ^Js_Emitter, name: base.Str_Id) -> bool {
	if name == base.INVALID_STR {
		return false
	}
	if is_js_runtime_global(get_str_from_mod(em.mod, name)) {
		return true
	}
	n := u32(len(em.exported_name_set))
	if n == 0 {
		return false
	}
	mask := n - 1
	slot := (u32(name) * 2654435761) & mask
	for {
		cur := em.exported_name_set[slot]
		if cur == base.INVALID_STR {
			return false
		}
		if cur == name {
			return true
		}
		slot = (slot + 1) & mask
	}
}

@(private = "package")
compare_type_fields :: proc(
	mod: ^core_ir.Core_Module,
	a: core_ir.Core_Type_Field,
	b: core_ir.Core_Type_Field,
) -> int {
	na := get_str_from_mod(mod, a.name)
	nb := get_str_from_mod(mod, b.name)
	if na < nb {
		return -1
	}
	if na > nb {
		return 1
	}
	if a.occ_index < b.occ_index {
		return -1
	}
	if a.occ_index > b.occ_index {
		return 1
	}
	return 0
}

@(private = "package")
sort_field_indices :: proc(
	em: ^Js_Emitter,
	start: u32,
	count: u16,
) -> ([]u32, bool) {
	n := u32(count)
	if int(n) > len(em.sort_buf) {
		return nil, false
	}
	for i := u32(0); i < n; i += 1 {
		em.sort_buf[i] = i
	}
	for i := u32(1); i < n; i += 1 {
		key := em.sort_buf[i]
		key_f := em.mod.fields_table[start + key]
		j := i
		for j > 0 {
			prev := em.sort_buf[j - 1]
			if compare_type_fields(em.mod, em.mod.fields_table[start + prev], key_f) <= 0 {
				break
			}
			em.sort_buf[j] = prev
			j -= 1
		}
		em.sort_buf[j] = key
	}
	return em.sort_buf[:n], true
}

@(private = "package")
js_field_key :: proc(em: ^Js_Emitter, f: core_ir.Core_Type_Field) -> bool {
	name := get_str_from_mod(em.mod, f.name)
	if f.occ_index == 0 {
		if is_valid_js_ident(name) {
			return js_str(em, name)
		}
		return js_quoted_str(em, name)
	}
	if is_valid_js_ident(name) {
		return js_str(em, name) && js_byte(em, '$') && js_u64(em, u64(f.occ_index))
	}
	return js_byte(em, '"') && js_str(em, name) && js_byte(em, '$') &&
		js_u64(em, u64(f.occ_index)) && js_byte(em, '"')
}

@(private = "package")
js_prop_access_field :: proc(em: ^Js_Emitter, f: core_ir.Core_Type_Field) -> bool {
	name := get_str_from_mod(em.mod, f.name)
	if f.occ_index == 0 && is_valid_js_ident(name) {
		return js_byte(em, '.') && js_str(em, name)
	}
	if f.occ_index > 0 && is_valid_js_ident(name) {
		return js_byte(em, '.') && js_str(em, name) && js_byte(em, '$') &&
			js_u64(em, u64(f.occ_index))
	}
	if !js_byte(em, '[') {
		return false
	}
	if f.occ_index == 0 {
		return js_quoted_str(em, name) && js_byte(em, ']')
	}
	return js_byte(em, '"') && js_str(em, name) && js_byte(em, '$') &&
		js_u64(em, u64(f.occ_index)) && js_str(em, "\"]")
}

@(private = "package")
get_node_range :: proc(em: ^Js_Emitter, id: base.Core_Id) -> core_ir.Int_Range {
	idx := u32(id)
	if int(idx) < len(em.ranges) {
		return em.ranges[idx]
	}
	return core_ir.INT_RANGE_UNSET
}

@(private = "package")
is_div_int32_safe :: proc(a: core_ir.Int_Range, b: core_ir.Int_Range) -> bool {
	if !core_ir.is_range_int32(a) || !core_ir.is_range_int32(b) {
		return false
	}
	b_nonzero := b.min_i64 > 0 || b.max_i64 < 0
	if !b_nonzero {
		return false
	}
	not_min_div_neg1 := a.min_i64 > i64(min(i32)) || b.min_i64 > -1 || b.max_i64 < -1
	return not_min_div_neg1
}

@(private = "package")
is_div_int53_safe :: proc(a: core_ir.Int_Range, b: core_ir.Int_Range) -> bool {
	if !core_ir.is_range_safe_int53(a) || !core_ir.is_range_safe_int53(b) {
		return false
	}
	return b.min_i64 > 0 || b.max_i64 < 0
}

@(private = "package")
is_simple_float_prec_spec :: proc(spec: string) -> (u32, bool) {
	if len(spec) < 2 || spec[0] != '.' {
		return 0, false
	}
	prec: u32 = 0
	for i := 1; i < len(spec); i += 1 {
		ch := spec[i]
		if ch < '0' || ch > '9' {
			return 0, false
		}
		prec = prec * 10 + u32(ch - '0')
		if prec > 20 {
			return 0, false
		}
	}
	return prec, true
}

@(private = "file")
scan_mark_bin_op_need :: proc(em: ^Js_Emitter, id: base.Core_Id) {
	mod := em.mod
	d := mod.data[u32(id)]
	if int(d.a + 2) > len(mod.extra) {
		return
	}
	lhs := base.Core_Id(mod.extra[d.a])
	rhs := base.Core_Id(mod.extra[d.a + 1])
	ra := get_node_range(em, lhs)
	rb := get_node_range(em, rhs)
	rr := get_node_range(em, id)
	bin_op := core_ir.Core_Bin_Op(d.b)
	switch bin_op {
	case .Add_Int, .Sub_Int, .Mul_Int:
		if !(core_ir.is_range_safe_int53(ra) && core_ir.is_range_safe_int53(rb) &&
			core_ir.is_range_safe_int53(rr)) {
			em.needs += {.Int64_Arith}
		}
	case .Div_Int, .Rem_Int:
		if !is_div_int53_safe(ra, rb) {
			em.needs += {.Int64_Div}
		}
	case .Add_Wrap, .Sub_Wrap, .Mul_Wrap:
		if !(core_ir.is_range_safe_int53(ra) && core_ir.is_range_safe_int53(rb) &&
			core_ir.is_range_safe_int53(rr)) {
			em.needs += {.Int64_Wrap}
		}
	case .Bit_And, .Bit_Or, .Bit_Xor:
		if !(core_ir.is_range_int32(ra) && core_ir.is_range_int32(rb)) {
			em.needs += {.Int64_Bit}
		}
	case .Shl:
		const_s := rb.min_i64 == rb.max_i64 && rb.min_i64 >= 0 && rb.min_i64 <= 31
		if !(const_s && core_ir.is_range_int32(ra) && core_ir.is_range_int32(rr)) {
			em.needs += {.Int64_Bit}
		}
	case .Shr:
		const_s := rb.min_i64 == rb.max_i64 && rb.min_i64 >= 0 && rb.min_i64 <= 31
		if !(const_s && core_ir.is_range_int32(ra)) {
			em.needs += {.Int64_Bit}
		}
	case .Ushr:
		const_s := rb.min_i64 == rb.max_i64 && rb.min_i64 >= 0 && rb.min_i64 <= 31
		if !(const_s && core_ir.is_range_int32(ra) && ra.min_i64 >= 0) {
			em.needs += {.Int64_Bit}
		}
	case .Add_Float, .Sub_Float, .Mul_Float, .Div_Float, .Rem_Float, .Eq_Prim, .Neq_Prim, .Ref_Eq,
		.Lt_Int, .Lte_Int, .Gt_Int, .Gte_Int, .Lt_Float, .Lte_Float, .Gt_Float, .Gte_Float,
		.Lt_Str, .Lte_Str, .Gt_Str, .Gte_Str, .And_Bool, .Or_Bool:
	}
}

@(private = "file")
scan_mark_show_fmt_needs :: proc(em: ^Js_Emitter, id: base.Core_Id) {
	mod := em.mod
	idx := u32(id)
	op := mod.ops[idx]
	d := mod.data[idx]
	if op == .Show_Value {
		if _, has_custom := find_custom_show_fn(mod, id); has_custom {
			return
		}
	}
	arg_raw_ty := mod.types[d.a]
	is_opt, opt_d := get_option_show_mode(mod, arg_raw_ty)
	if is_opt && opt_d > 0 {
		em.needs += {.Option_Nested}
	}
	arg_kind := mod.types_table[u32(unwrap_distinct_type(mod, arg_raw_ty))].kind
	if op == .String_Format {
		spec := get_str_from_mod(mod, base.Str_Id(d.b))
		if len(spec) > 0 {
			_, is_fp := is_simple_float_prec_spec(spec)
			if !(arg_kind == .Float && is_fp) {
				em.needs += {.Fmt_Spec}
			}
			return
		}
	}
	if is_opt || (arg_kind != .String && arg_kind != .Int && arg_kind != .Bool &&
		arg_kind != .Float) {
		em.needs += {.Fmt_Show}
	}
}

@(private = "file")
scan_mark_prim_needs :: proc(em: ^Js_Emitter, id: base.Core_Id) {
	mod := em.mod
	idx := u32(id)
	op := mod.ops[idx]
	d := mod.data[idx]
	switch op {
	case .Unary_Op:
		uop := core_ir.Core_Unary_Op(d.a)
		r := get_node_range(em, base.Core_Id(d.b))
		if uop == .Neg_Int && !core_ir.is_range_safe_int53(r) {
			em.needs += {.Int64_Arith}
		} else if uop == .Bit_Not && !core_ir.is_range_int32(r) {
			em.needs += {.Int64_Bit}
		}
	case .Binary_Op:
		scan_mark_bin_op_need(em, id)
	case .String_Format, .Show_Value, .Print_Val:
		scan_mark_show_fmt_needs(em, id)
	case .Eq_Value:
		if !is_primitive_eq_type(mod, mod.types[d.a]) {
			em.needs += {.Eq_Deep}
		}
	case .Compare_Value:
		em.needs += {.Cmp_Deep}
	case .Assert_Eq:
		em.needs += {.Defect}
		if int(d.a + 2) <= len(mod.extra) {
			lhs := mod.extra[d.a]
			if !is_primitive_eq_type(mod, mod.types[lhs]) {
				em.needs += {.Eq_Deep}
			}
		}
	case .Assert_Cond, .Defect_Trap:
		em.needs += {.Defect}
	case .Fn_Ref:
		if d.a > 0 && int(d.a) < len(mod.funcs) {
			fn := mod.funcs[d.a]
			if .Is_Extern in fn.flags {
				scan_mark_extern_usage(em, u32(fn.extern_idx))
				em.fn_extern_ref[d.a] = true
			}
		}
	case .Drop_Affine:
		if d.b > 0 && int(d.b) < len(mod.funcs) {
			fn := mod.funcs[d.b]
			if .Is_Extern in fn.flags {
				scan_mark_extern_usage(em, u32(fn.extern_idx))
				em.fn_extern_ref[d.b] = true
			}
		}
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .String_Concat,
		.Record_New, .Record_Get, .Record_Update, .Record_Extend, .Record_Restrict,
		.Tuple_New, .Tuple_Get, .Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set,
		.Option_None,
		.Option_Some, .Option_Is_Some, .Option_Unwrap, .List_New, .List_Get, .List_Set,
		.List_Len, .List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_New, .Map_Get,
		.Map_Set, .Map_Op, .String_Op, .Bytes_Op, .Ref_New, .Ref_Get, .Ref_Set, .Range_New,
		.Seq, .Let_Bind, .If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str, .Loop_While,
		.Loop_For_Range, .Loop_For_Each, .Loop_Infinite, .Break_Loop, .Continue_Loop,
		.Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally, .Closure_New,
		.Call_Direct, .Call_Indirect, .Call_Extern, .Dict_Make, .Dict_Call, .Handler_New,
		.Handle_Scope, .Perform_Service, .Perform_Fail, .Perform_Control, .Resume_Cont,
		.Error_Wrap, .Error_Unwrap, .Error_Match_Tag, .Async_Prim:
	}
}

@(private = "file")
scan_mark_prim_coll_needs :: proc(em: ^Js_Emitter, op: core_ir.Core_Op, d: core_ir.Core_Node_Data) {
	if op == .List_Op {
		kind := core_ir.List_Prim_Kind(d.b)
		if kind != .Push && kind != .Pop && kind != .Append && kind != .Reverse &&
			kind != .Is_Empty {
			em.needs += {.List_Hofs}
		}
	} else if op == .Vector_Op {
		em.needs += {.Vector_Rt}
	} else if op == .Map_New || op == .Map_Get || op == .Map_Set || op == .Map_Op {
		em.needs += {.Map_Rt}
	} else if op == .String_Op {
		kind := core_ir.String_Prim_Kind(d.b)
		if kind == .Len_Bytes || kind == .Len_Chars || kind == .Index_Of || kind == .Slice ||
			kind == .Replace || kind == .To_Int || kind == .To_Float || kind == .From_Bytes {
			em.needs += {.Str_Helpers}
		}
	} else if op == .Bytes_Op {
		kind := core_ir.Bytes_Prim_Kind(d.b)
		if kind == .To_String {
			em.needs += {.Str_Helpers}
		} else if kind != .Len {
			em.needs += {.Bytes_Helpers}
		}
	}
}

@(private = "file")
scan_mark_coll_needs :: proc(em: ^Js_Emitter, id: base.Core_Id) {
	mod := em.mod
	idx := u32(id)
	op := mod.ops[idx]
	d := mod.data[idx]
	switch op {
	case .Option_Some:
		td := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[idx]))]
		if td.kind == .Option && option_needs_box(mod, td.elem_type) {
			em.needs += {.Option_Nested}
		}
	case .Option_Unwrap:
		td := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[d.a]))]
		nested := td.kind == .Option && option_needs_box(mod, td.elem_type)
		if nested {
			em.needs += {.Option_Nested}
		}
		if !(.Is_Elided_Check in mod.flags[idx]) {
			em.needs += {.Option_Unwrap}
		}
	case .Record_Extend, .Record_Restrict:
		em.needs += {.Rec_Open}
	case .Record_Update:
		td := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[idx]))]
		if !(.Unique_In_Place in mod.flags[idx]) && (td.kind != .Record || td.fields_len == 0) {
			em.needs += {.Rec_Open}
		}
	case .List_Get:
		if is_opt_get_result(mod, id, base.Core_Id(d.a), false) {
			em.needs += {.List_Bounds}
			td := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[idx]))]
			if td.kind == .Option && option_needs_box(mod, td.elem_type) {
				em.needs += {.Option_Nested}
			}
		} else if !(.Is_Elided_Check in mod.flags[idx]) {
			em.needs += {.List_Bounds}
		}
	case .List_Set:
		if !(.Unique_In_Place in mod.flags[idx]) || !(.Is_Elided_Check in mod.flags[idx]) {
			em.needs += {.List_Bounds}
		}
	case .List_Slice:
		em.needs += {.List_Bounds}
	case .List_Op, .Vector_Op, .Map_New, .Map_Get, .Map_Set, .Map_Op, .String_Op, .Bytes_Op:
		scan_mark_prim_coll_needs(em, op, d)
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New,
		.Record_Get, .Tuple_New, .Tuple_Get, .Variant_New, .Variant_Tag, .Variant_Field,
		.Variant_Field_Set,
		.Option_None, .Option_Is_Some, .List_New, .List_Len, .List_Concat, .Ref_New,
		.Ref_Get, .Ref_Set, .Range_New, .Seq, .Let_Bind, .If_Branch, .Switch_Tag,
		.Switch_Int, .Switch_Str, .Loop_While, .Loop_For_Range, .Loop_For_Each,
		.Loop_Infinite, .Break_Loop, .Continue_Loop, .Return_Val, .Labeled_Block,
		.Labeled_Break, .Try_Finally, .Drop_Affine, .Defect_Trap, .Closure_New, .Call_Direct,
		.Call_Indirect, .Call_Extern, .Dict_Make, .Dict_Call, .Handler_New, .Handle_Scope,
		.Perform_Service, .Perform_Fail, .Perform_Control, .Resume_Cont, .Error_Wrap,
		.Error_Unwrap, .Error_Match_Tag, .Async_Prim, .Print_Val, .Assert_Cond, .Assert_Eq:
	}
}

@(private = "file")
record_fail_err_type :: proc(em: ^Js_Emitter, ty_id: base.Type_Id) {
	idx := u32(ty_id)
	if idx > 0 && int(idx) < len(em.fail_err_types) {
		em.fail_err_types[idx] = true
	}
}

@(private = "file")
scan_mark_extern_usage :: proc(
	em: ^Js_Emitter,
	ext_idx: u32,
	call_ret_ty: base.Type_Id = base.INVALID_TYPE,
) {
	mod := em.mod
	if ext_idx == 0 || int(ext_idx) >= len(mod.externs) {
		return
	}
	em.extern_used[ext_idx] = true
	ext := mod.externs[ext_idx]
	eff_ret := call_ret_ty if call_ret_ty != base.INVALID_TYPE else ext.ret_type
	is_raw := false
	if meta, is_js := ext.target_meta.(core_ir.Js_Extern_Meta); is_js {
		is_raw = meta.is_raw
		if meta.throws_fail_ty != base.INVALID_TYPE {
			em.needs += {.Fail_Sync, .Extern_Throws}
			record_fail_err_type(em, meta.throws_fail_ty)
		}
		if meta.is_async_bridge {
			em.needs += {.Async_Rt}
		}
	}
	if !is_raw {
		em.needs += {.Extern_Validate}
		if em_type_contains_nonempty_record(em, eff_ret) {
			em.needs += {.Extern_Rec_Validate}
		}
	}
	if em_type_contains_boxed_option(em, eff_ret) {
		em.needs += {.Option_Nested}
	}
}

@(private = "file")
scan_mark_call_direct_needs :: proc(em: ^Js_Emitter, idx: u32, callee_idx: u32) {
	mod := em.mod
	if callee_idx == 0 || int(callee_idx) >= len(mod.funcs) {
		return
	}
	callee := mod.funcs[callee_idx]
	if .Is_Extern in callee.flags {
		scan_mark_extern_usage(em, u32(callee.extern_idx), mod.types[idx])
	}
	if .Is_Tail_Call in mod.flags[idx] && em.has_cur_fn {
		if callee.id == em.cur_fn.id {
			em.fn_is_self_tco[u32(em.cur_fn.id)] = true
		} else if (effective_fn_abi(em, em.cur_fn) == .Pure ||
			effective_fn_abi(em, em.cur_fn) == .Fail) &&
			effective_fn_abi(em, callee) == effective_fn_abi(em, em.cur_fn) &&
			!(.Is_Extern in callee.flags) {
			em.fn_is_mutual_tco[u32(em.cur_fn.id)] = true
			em.fn_is_mutual_tco[callee_idx] = true
			em.needs += {.Tco_Mutual}
		}
	}
}

@(private = "package")
is_fail_handler :: proc(mod: ^core_ir.Core_Module, hid: base.Handler_Id) -> bool {
	if u32(hid) == 0 || int(u32(hid)) >= len(mod.handlers) {
		return false
	}
	eff_id := mod.handlers[u32(hid)].effect_id
	if u32(eff_id) == 0 || int(u32(eff_id)) >= len(mod.effects) {
		return false
	}
	return get_str_from_mod(mod, mod.effects[u32(eff_id)].name) == "Fail"
}

@(private = "package")
find_fail_binding_in_handle_scope :: proc(
	mod: ^core_ir.Core_Module,
	d: core_ir.Core_Node_Data,
	bc: u32,
) -> (core_ir.Local_Id, base.Handler_Id, bool) {
	if int(d.a + 3 + bc * 2) > len(mod.extra) {
		return core_ir.INVALID_LOCAL, base.INVALID_HANDLER, false
	}
	for i := bc; i > 0; i -= 1 {
		cap_loc := core_ir.Local_Id(mod.extra[d.a + 2 + (i - 1) * 2])
		hdl_expr := base.Core_Id(mod.extra[d.a + 2 + (i - 1) * 2 + 1])
		if u32(hdl_expr) > 0 && int(u32(hdl_expr)) < len(mod.ops) &&
			mod.ops[u32(hdl_expr)] == .Handler_New {
			hid := base.Handler_Id(mod.data[u32(hdl_expr)].b)
			if is_fail_handler(mod, hid) {
				return cap_loc, hid, true
			}
		}
	}
	return core_ir.INVALID_LOCAL, base.INVALID_HANDLER, false
}

@(private = "file")
scan_mark_handle_scope_needs :: proc(em: ^Js_Emitter, idx: u32, d: core_ir.Core_Node_Data) {
	mod := em.mod
	if int(d.a + 2) <= len(mod.extra) {
		bc := mod.extra[d.a + 1]
		if int(d.a + 3 + bc * 2) <= len(mod.extra) {
			for i := u32(0); i < bc; i += 1 {
				cap_loc := mod.extra[d.a + 2 + i * 2]
				if cap_loc < u32(len(em.local_hoisted)) {
					em.local_hoisted[cap_loc] = true
				}
			}
		}
		_, _, has_fail_bind := find_fail_binding_in_handle_scope(mod, d, bc)
		body_id := base.Core_Id(mod.extra[d.a])
		catches_sync_fail := has_fail_bind || (core_ir.Handler_Shape(d.b) == .Service &&
			body_id != base.INVALID_CORE && int(u32(body_id)) < len(mod.eff_flags) &&
			(.Fail in mod.eff_flags[u32(body_id)]) && !(.Fail in mod.eff_flags[idx]))
		if catches_sync_fail && !(.Async in mod.eff_flags[idx]) && !em.sync_fail_elided {
			em.needs += {.Fail_Sync}
		}
	}
	shape := core_ir.Handler_Shape(d.b)
	if int(d.a + 2) <= len(mod.extra) {
		bc := mod.extra[d.a + 1]
		if int(d.a + 3 + bc * 2) <= len(mod.extra) {
			ret_fn := base.Func_Id(mod.extra[d.a + 2 + bc * 2])
			if ret_fn != base.INVALID_FUNC && int(u32(ret_fn)) < len(mod.funcs) {
				rabi := mod.funcs[u32(ret_fn)].abi_mode
				if rabi == .Async || rabi == .Async_Fail {
					em.needs += {.Async_Rt}
					if shape == .One_Shot_Control || shape == .Multi_Shot_Control {
						em.needs += {.Async_Cps_Rt}
					}
				} else if rabi == .Fail {
					if !em.sync_fail_elided {
						em.needs += {.Fail_Sync}
					}
				} else if rabi == .Cps {
					em.needs += {.Cps_Rt}
				} else if rabi == .Async_Cps {
					em.needs += {.Cps_Rt, .Async_Cps_Rt}
				}
			}
		}
	}
	if shape == .Abortive {
		em.needs += {.Abort_Sync}
	} else if shape == .One_Shot_Control || shape == .Multi_Shot_Control {
		em.needs += {.Cps_Rt, .Cps_Ctrl_Rt}
		if .Async in mod.eff_flags[idx] {
			em.needs += {.Async_Cps_Rt}
		}
	}
}

@(private = "file")
scan_mark_indirect_abi_needs :: proc(em: ^Js_Emitter, id: base.Core_Id) {
	switch effective_node_abi(em, id) {
	case .Pure:
	case .Fail:
		em.needs += {.Fail_Sync}
	case .Async, .Async_Fail:
		em.needs += {.Async_Rt}
	case .Cps:
		em.needs += {.Cps_Rt}
		if !em.sync_fail_elided {
			em.needs += {.Fail_Sync}
		}
	case .Async_Cps:
		em.needs += {.Async_Rt, .Async_Cps_Rt}
	}
}

@(private = "file")
scan_mark_call_eff_needs :: proc(em: ^Js_Emitter, id: base.Core_Id) {
	mod := em.mod
	idx := u32(id)
	op := mod.ops[idx]
	d := mod.data[idx]
	switch op {
	case .Call_Direct:
		scan_mark_call_direct_needs(em, idx, d.b)
	case .Call_Indirect, .Dict_Call, .Perform_Service:
		scan_mark_indirect_abi_needs(em, id)
	case .Call_Extern:
		scan_mark_extern_usage(em, d.b, mod.types[idx])
	case .Perform_Fail:
		em.needs += {.Fail_Sync}
		record_fail_err_type(em, base.Type_Id(d.b))
	case .Error_Wrap:
		record_fail_err_type(em, base.Type_Id(d.b))
		if d.a > 0 && int(d.a) < len(mod.types) {
			record_fail_err_type(em, mod.types[d.a])
		}
	case .Handle_Scope:
		scan_mark_handle_scope_needs(em, idx, d)
	case .Perform_Control:
		if .One_Shot in mod.eff_flags[idx] || .Multi_Shot in mod.eff_flags[idx] {
			em.needs += {.Cps_Rt}
		} else {
			em.needs += {.Abort_Sync}
		}
	case .Resume_Cont:
		em.needs += {.Cps_Rt}
	case .Async_Prim:
		em.needs += {.Async_Rt}
		switch core_ir.Async_Prim_Kind(d.b) {
		case .All_List, .All_Record, .Race, .Timeout, .Retry, .Parallel:
			em.needs += {.Async_Comb_Rt}
		case .Sem_New, .Sem_Hold:
			em.needs += {.Async_Sem_Rt}
		case .Chan_New, .Chan_Bounded, .Chan_Send, .Chan_Recv, .Chan_Close:
			em.needs += {.Async_Chan_Rt}
		case .Signal, .On_Cancel:
			em.needs += {.Async_Signal_Rt}
		case .Scope, .Spawn, .Join, .Cancel, .Status, .Sleep, .Now, .Yield:
		}
		if em.opts.virtual_clock {
			em.needs += {.Vclock_Rt}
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
		.Let_Bind, .If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str, .Loop_While,
		.Loop_For_Range, .Loop_For_Each, .Loop_Infinite, .Break_Loop, .Continue_Loop,
		.Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally, .Drop_Affine, .Defect_Trap,
		.Closure_New, .Dict_Make, .Handler_New,
		.Error_Unwrap, .Error_Match_Tag, .Print_Val, .Assert_Cond, .Assert_Eq:
	}
}

@(private = "file")
scan_mark_ctrl_needs :: proc(em: ^Js_Emitter, id: base.Core_Id, block_depth: u32) {
	mod := em.mod
	idx := u32(id)
	op := mod.ops[idx]
	d := mod.data[idx]
	switch op {
	case .Let_Bind:
		if block_depth > 0 && d.a < u32(len(em.local_hoisted)) {
			em.local_hoisted[d.a] = true
		}
	case .Local_Set:
		if d.a < u32(len(em.local_mutated)) {
			em.local_mutated[d.a] = true
		}
	case .Loop_For_Range:
		if int(d.a + 4) <= len(mod.extra) {
			loc := mod.extra[d.a]
			if loc < u32(len(em.local_hoisted)) {
				em.local_hoisted[loc] = true
			}
			rs := get_node_range(em, base.Core_Id(mod.extra[d.a + 1]))
			re := get_node_range(em, base.Core_Id(mod.extra[d.a + 2]))
			safe := core_ir.is_range_safe_int53(rs) && core_ir.is_range_safe_int53(re) &&
				(d.b == 0 || re.max_i64 < core_ir.SAFE_INT53_MAX)
			if !safe {
				em.needs += {.Int64_Inc}
			}
		}
	case .Loop_For_Each:
		if int(d.a + 3) <= len(mod.extra) {
			loc := mod.extra[d.a]
			if loc < u32(len(em.local_hoisted)) {
				em.local_hoisted[loc] = true
			}
			coll := base.Core_Id(mod.extra[d.a + 1])
			ck := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[u32(coll)]))].kind
			if ck == .Vector {
				em.needs += {.Vector_Rt}
			} else if ck == .Map {
				em.needs += {.Map_Rt}
			} else if ck == .Channel {
				em.needs += {.Async_Rt, .Async_Chan_Rt}
			} else if ck != .List && ck != .Bytes && ck != .String {
				em.needs += {.Generic_Iter}
			}
		}
	case .Try_Finally:
		if !em.sync_fail_elided && .May_Touch_Sync_Fail in mod.flags[idx] {
			em.needs += {.Fail_Sync}
		}
	case .Call_Direct, .Call_Indirect, .Dict_Call, .Perform_Service, .Call_Extern, .Perform_Fail,
		.Error_Wrap, .Handle_Scope, .Perform_Control, .Resume_Cont, .Async_Prim:
		scan_mark_call_eff_needs(em, id)
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New,
		.Record_Get, .Record_Update, .Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get,
		.Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_None,
		.Option_Some,
		.Option_Is_Some, .Option_Unwrap, .List_New, .List_Get, .List_Set, .List_Len,
		.List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_New, .Map_Get, .Map_Set,
		.Map_Op, .String_Op, .Bytes_Op, .Ref_New, .Ref_Get, .Ref_Set, .Range_New, .Seq,
		.If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str, .Loop_While, .Loop_Infinite,
		.Break_Loop, .Continue_Loop, .Return_Val, .Labeled_Block, .Labeled_Break,
		.Drop_Affine, .Defect_Trap, .Closure_New, .Dict_Make,
		.Handler_New, .Error_Unwrap, .Error_Match_Tag,
		.Print_Val, .Assert_Cond, .Assert_Eq:
	}
}

@(private = "file")
is_async_extern_idx :: proc(em: ^Js_Emitter, ext_idx: u32) -> bool {
	if em.cur_fn.abi_mode != .Async_Cps || ext_idx == 0 || int(ext_idx) >= len(em.mod.externs) {
		return false
	}
	meta, is_js := em.mod.externs[ext_idx].target_meta.(core_ir.Js_Extern_Meta)
	return is_js && meta.is_async_bridge
}

@(private = "file")
handle_scope_directly_suspends :: proc(em: ^Js_Emitter, idx: u32) -> bool {
	mod := em.mod
	d := mod.data[idx]
	sh := core_ir.Handler_Shape(d.b)
	if sh == .One_Shot_Control || sh == .Multi_Shot_Control {
		return true
	}
	if int(d.a + 2) > len(mod.extra) {
		return false
	}
	bc := mod.extra[d.a + 1]
	if int(d.a + 3 + bc * 2) > len(mod.extra) {
		return false
	}
	ret_fn := base.Func_Id(mod.extra[d.a + 2 + bc * 2])
	if ret_fn == base.INVALID_FUNC || int(u32(ret_fn)) >= len(mod.funcs) {
		return false
	}
	rabi := mod.funcs[u32(ret_fn)].abi_mode
	return rabi == .Cps || rabi == .Async_Cps ||
		(em.cur_fn.abi_mode == .Async_Cps && (rabi == .Async || rabi == .Async_Fail))
}

@(private = "file")
for_each_directly_suspends :: proc(em: ^Js_Emitter, idx: u32) -> bool {
	if em.cur_fn.abi_mode != .Async_Cps {
		return false
	}
	mod := em.mod
	d := mod.data[idx]
	if int(d.a + 3) > len(mod.extra) {
		return false
	}
	coll := base.Core_Id(mod.extra[d.a + 1])
	return mod.types_table[u32(unwrap_distinct_type(mod, mod.types[u32(coll)]))].kind == .Channel
}

@(private = "file")
node_op_directly_suspends :: proc(em: ^Js_Emitter, id: base.Core_Id) -> bool {
	if !em.has_cur_fn || (em.cur_fn.abi_mode != .Cps && em.cur_fn.abi_mode != .Async_Cps) {
		return false
	}
	mod := em.mod
	idx := u32(id)
	op := mod.ops[idx]
	switch op {
	case .Perform_Control:
		return .One_Shot in mod.eff_flags[idx] || .Multi_Shot in mod.eff_flags[idx]
	case .Resume_Cont, .Try_Finally, .Return_Val, .Break_Loop, .Continue_Loop:
		return true
	case .Call_Direct:
		fn_idx := mod.data[idx].b
		if fn_idx == 0 || int(fn_idx) >= len(mod.funcs) {
			return false
		}
		callee := mod.funcs[fn_idx]
		if .Is_Extern in callee.flags && is_async_extern_idx(em, callee.extern_idx) {
			return true
		}
		abi := callee.abi_mode
		return abi == .Cps || abi == .Async_Cps ||
			(em.cur_fn.abi_mode == .Async_Cps && (abi == .Async || abi == .Async_Fail))
	case .Call_Extern:
		return is_async_extern_idx(em, mod.data[idx].b)
	case .Call_Indirect, .Dict_Call, .Perform_Service:
		abi := mod.abi_modes[idx]
		if em.cur_fn.abi_mode == .Async_Cps &&
			(abi == .Async || abi == .Async_Fail || abi == .Async_Cps) {
			return true
		}
		return op == .Call_Indirect && (abi == .Cps || abi == .Async_Cps)
	case .Async_Prim:
		if em.cur_fn.abi_mode != .Async_Cps {
			return false
		}
		_, is_await, _ := get_async_prim_js_info(core_ir.Async_Prim_Kind(mod.data[idx].b))
		return is_await
	case .Handle_Scope:
		return handle_scope_directly_suspends(em, idx)
	case .Loop_For_Each:
		return for_each_directly_suspends(em, idx)
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New,
		.Record_Get, .Record_Update, .Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get,
		.Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_None,
		.Option_Some,
		.Option_Is_Some, .Option_Unwrap, .List_New, .List_Get, .List_Set, .List_Len,
		.List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_New, .Map_Get, .Map_Set,
		.Map_Op, .String_Op, .Bytes_Op, .Ref_New, .Ref_Get, .Ref_Set, .Range_New, .Seq,
		.Let_Bind, .If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str, .Loop_While,
		.Loop_For_Range, .Loop_Infinite, .Labeled_Block, .Labeled_Break,
		.Drop_Affine, .Defect_Trap, .Closure_New, .Dict_Make,
		.Handler_New, .Perform_Fail, .Error_Wrap, .Error_Unwrap,
		.Error_Match_Tag, .Print_Val, .Assert_Cond, .Assert_Eq:
		return false
	}
	unreachable()
}

@(private = "package")
is_simple_raw_extern :: proc(
	em: ^Js_Emitter,
	ext_idx: u32,
	call_ret_ty: base.Type_Id = base.INVALID_TYPE,
) -> bool {
	mod := em.mod
	if ext_idx == 0 || int(ext_idx) >= len(mod.externs) {
		return false
	}
	ext := mod.externs[ext_idx]
	meta, is_js := ext.target_meta.(core_ir.Js_Extern_Meta)
	if !is_js || !meta.is_raw || meta.is_async_bridge || meta.throws_fail_ty != base.INVALID_TYPE {
		return false
	}
	if meta.binding_kind == .Set || meta.binding_kind == .Index_Set ||
		meta.binding_kind == .Side_Effect || meta.binding_kind == .Dynamic_Import {
		return false
	}
	eff_ret := call_ret_ty if call_ret_ty != base.INVALID_TYPE else ext.ret_type
	rt := unwrap_distinct_type(mod, eff_ret)
	if u32(rt) > 0 && int(u32(rt)) < len(mod.types_table) {
		rtd := mod.types_table[u32(rt)]
		if rtd.kind == .Unit {
			return false
		}
		if rtd.kind == .Option && option_needs_box(mod, rtd.elem_type) {
			return false
		}
	}
	return true
}

@(private = "file")
node_op_allows_simple :: proc(em: ^Js_Emitter, id: base.Core_Id) -> bool {
	mod := em.mod
	idx := u32(id)
	op := mod.ops[idx]
	if effective_node_abi(em, id) != .Pure {
		return false
	}
	switch op {
	case .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String, .Const_Bytes,
		.Local_Get, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op, .String_Concat,
		.String_Format, .Eq_Value, .Compare_Value, .Record_New, .Record_Get,
		.Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get, .Variant_New, .Variant_Tag,
		.Variant_Field, .Option_None, .Option_Some, .Option_Is_Some, .Option_Unwrap,
		.List_New, .List_Get, .List_Len, .List_Concat, .List_Slice, .List_Op, .Vector_Op,
		.Map_New, .Map_Get, .Map_Set, .Map_Op, .String_Op, .Bytes_Op, .Ref_New, .Ref_Get,
		.Range_New, .Dict_Make, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag:
		return true
	case .Show_Value:
		if fn_id, has_custom := find_custom_show_fn(mod, id); has_custom {
			callee := mod.funcs[u32(fn_id)]
			return !(.Is_Extern in callee.flags) && effective_fn_abi(em, callee) == .Pure
		}
		return true
	case .Closure_New:
		d := mod.data[idx]
		return int(d.a + 2) <= len(mod.extra) && mod.extra[d.a + 1] == 0
	case .Call_Direct:
		if .Is_Tail_Call in mod.flags[idx] {
			return false
		}
		fn_idx := mod.data[idx].b
		if fn_idx == 0 || int(fn_idx) >= len(mod.funcs) {
			return false
		}
		callee := mod.funcs[fn_idx]
		if .Is_Extern in callee.flags {
			return is_simple_raw_extern(em, u32(callee.extern_idx), mod.types[idx])
		}
		return effective_fn_abi(em, callee) == .Pure
	case .Call_Extern:
		return is_simple_raw_extern(em, mod.data[idx].b, mod.types[idx])
	case .Call_Indirect, .Dict_Call, .Perform_Service:
		return !(.Is_Tail_Call in mod.flags[idx])
	case .If_Branch:
		d := mod.data[idx]
		if int(d.a + 3) > len(mod.extra) || base.Core_Id(mod.extra[d.a + 2]) == base.INVALID_CORE {
			return false
		}
		ty_k := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[idx]))].kind
		return ty_k != .Unit && ty_k != .Never
	case .Invalid, .Local_Set, .Record_Update, .List_Set, .Ref_Set, .Variant_Field_Set, .Seq,
		.Let_Bind,
		.Switch_Tag, .Switch_Int, .Switch_Str, .Loop_While, .Loop_For_Range, .Loop_For_Each,
		.Loop_Infinite, .Break_Loop, .Continue_Loop, .Return_Val, .Labeled_Block,
		.Labeled_Break, .Try_Finally, .Drop_Affine, .Defect_Trap, .Handler_New,
		.Handle_Scope, .Perform_Fail, .Perform_Control, .Resume_Cont, .Async_Prim, .Print_Val,
		.Assert_Cond, .Assert_Eq:
		return false
	}
	unreachable()
}

@(private = "file")
op_increases_block_depth :: proc(op: core_ir.Core_Op) -> bool {
	switch op {
	case .If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str, .Loop_While, .Loop_For_Range,
		.Loop_For_Each, .Loop_Infinite, .Labeled_Block, .Try_Finally, .Handle_Scope:
		return true
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New,
		.Record_Get, .Record_Update, .Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get,
		.Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_None,
		.Option_Some,
		.Option_Is_Some, .Option_Unwrap, .List_New, .List_Get, .List_Set, .List_Len,
		.List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_New, .Map_Get, .Map_Set,
		.Map_Op, .String_Op, .Bytes_Op, .Ref_New, .Ref_Get, .Ref_Set, .Range_New, .Seq,
		.Let_Bind, .Break_Loop, .Continue_Loop, .Return_Val, .Labeled_Break, .Drop_Affine,
		.Defect_Trap, .Closure_New, .Call_Direct, .Call_Indirect, .Call_Extern, .Dict_Make,
		.Dict_Call, .Handler_New, .Perform_Service, .Perform_Fail, .Perform_Control,
		.Resume_Cont, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag, .Async_Prim, .Print_Val,
		.Assert_Cond, .Assert_Eq:
		return false
	}
	unreachable()
}

@(private = "package")
get_node_child_at :: proc(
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
		if idx == 0 {
			return base.Core_Id(d.b), true
		}
		return base.INVALID_CORE, false
	case .String_Format, .Show_Value, .Record_Restrict, .Tuple_Get, .Variant_Tag,
		.Option_Some, .Option_Is_Some, .Option_Unwrap, .List_Len, .Ref_New, .Ref_Get,
		.Loop_Infinite, .Return_Val, .Perform_Fail, .Error_Wrap, .Error_Unwrap,
		.Error_Match_Tag, .Print_Val:
		if idx == 0 {
			return base.Core_Id(d.a), true
		}
		return base.INVALID_CORE, false
	case .Break_Loop:
		if idx == 0 && base.Core_Id(d.a) != base.INVALID_CORE {
			return base.Core_Id(d.a), true
		}
		return base.INVALID_CORE, false
	case .Labeled_Break, .Defect_Trap:
		if idx == 0 && base.Core_Id(d.b) != base.INVALID_CORE {
			return base.Core_Id(d.b), true
		}
		return base.INVALID_CORE, false
	case .Eq_Value, .Compare_Value, .List_Get, .List_Concat, .Map_Get, .Ref_Set,
		.Loop_While, .Try_Finally:
		if idx == 0 {
			return base.Core_Id(d.a), true
		}
		if idx == 1 {
			return base.Core_Id(d.b), true
		}
		return base.INVALID_CORE, false
	case .Assert_Cond:
		if idx == 0 {
			return base.Core_Id(d.a), true
		}
		if idx == 1 && base.Core_Id(d.b) != base.INVALID_CORE {
			return base.Core_Id(d.b), true
		}
		return base.INVALID_CORE, false
	case .Binary_Op, .Record_Extend, .Range_New, .Record_Get, .Variant_Field, .Variant_Field_Set,
		.Record_Update,
		.String_Concat, .Record_New, .Tuple_New, .List_New, .Seq, .Variant_New, .List_Op,
		.Vector_Op, .Map_Op, .String_Op, .Bytes_Op, .List_Set, .List_Slice, .Map_Set,
		.Map_New, .If_Branch, .Assert_Eq:
		return get_extra_data_child(mod, id, idx)
	case .Switch_Tag, .Switch_Int, .Switch_Str, .Loop_For_Range, .Loop_For_Each, .Closure_New,
		.Call_Direct, .Call_Indirect, .Call_Extern, .Dict_Call, .Handler_New, .Handle_Scope,
		.Perform_Service, .Perform_Control, .Async_Prim:
		return get_extra_ctrl_child(mod, id, idx)
	}
	unreachable()
}

@(private = "file")
get_extra_data_child :: proc(
	mod: ^core_ir.Core_Module,
	id: base.Core_Id,
	idx: u32,
) -> (base.Core_Id, bool) {
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	ex_len := u32(len(mod.extra))
	switch op {
	case .Record_Get, .Variant_Field:
		if idx == 0 && d.a + 2 <= ex_len {
			return base.Core_Id(mod.extra[d.a]), true
		}
	case .Binary_Op, .Record_Extend, .Range_New, .Variant_Field_Set:
		if idx < 2 && d.a + 2 <= ex_len {
			return base.Core_Id(mod.extra[d.a + idx]), true
		}
	case .List_Set, .List_Slice, .Map_Set:
		if idx < 3 && d.a + 3 <= ex_len {
			return base.Core_Id(mod.extra[d.a + idx]), true
		}
	case .If_Branch, .Assert_Eq:
		if idx < 3 && d.a + 3 <= ex_len {
			c := base.Core_Id(mod.extra[d.a + idx])
			if idx == 2 && c == base.INVALID_CORE {
				return base.INVALID_CORE, false
			}
			return c, true
		}
	case .String_Concat, .Record_New, .Tuple_New, .List_New, .Seq:
		if idx < d.b && d.a + d.b <= ex_len {
			return base.Core_Id(mod.extra[d.a + idx]), true
		}
	case .Record_Update:
		if d.a + 1 + d.b * 3 <= ex_len {
			if idx == 0 {
				return base.Core_Id(mod.extra[d.a]), true
			}
			if idx - 1 < d.b {
				return base.Core_Id(mod.extra[d.a + 1 + (idx - 1) * 3 + 2]), true
			}
		}
	case .Variant_New, .List_Op, .Vector_Op, .Map_Op, .String_Op, .Bytes_Op:
		if d.a + 1 <= ex_len {
			cnt := mod.extra[d.a]
			if idx < cnt && d.a + 1 + cnt <= ex_len {
				return base.Core_Id(mod.extra[d.a + 1 + idx]), true
			}
		}
	case .Map_New:
		tot := d.b * 2
		if idx < tot && d.a + 1 + tot <= ex_len {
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
	}
	return base.INVALID_CORE, false
}

@(private = "file")
get_extra_switch_handle_child :: proc(
	mod: ^core_ir.Core_Module,
	op: core_ir.Core_Op,
	d: core_ir.Core_Node_Data,
	idx: u32,
) -> (base.Core_Id, bool) {
	ex_len := u32(len(mod.extra))
	if op == .Handle_Scope {
		if d.a + 2 <= ex_len {
			bc := mod.extra[d.a + 1]
			if d.a + 3 + bc * 2 <= ex_len {
				if idx < bc {
					return base.Core_Id(mod.extra[d.a + 2 + idx * 2 + 1]), true
				}
				if idx == bc {
					return base.Core_Id(mod.extra[d.a]), true
				}
			}
		}
		return base.INVALID_CORE, false
	}
	stride: u32 = 3 if op == .Switch_Str else 2
	if d.a + 2 + d.b * stride <= ex_len {
		if idx == 0 {
			return base.Core_Id(mod.extra[d.a]), true
		}
		if idx - 1 < d.b {
			return base.Core_Id(mod.extra[d.a + 2 + (idx - 1) * stride + stride - 1]), true
		}
		if idx - 1 == d.b {
			def_id := base.Core_Id(mod.extra[d.a + 1])
			if def_id != base.INVALID_CORE {
				return def_id, true
			}
		}
	}
	return base.INVALID_CORE, false
}

@(private = "file")
get_extra_ctrl_child :: proc(
	mod: ^core_ir.Core_Module,
	id: base.Core_Id,
	idx: u32,
) -> (base.Core_Id, bool) {
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	ex_len := u32(len(mod.extra))
	switch op {
	case .Switch_Tag, .Switch_Int, .Switch_Str, .Handle_Scope:
		return get_extra_switch_handle_child(mod, op, d, idx)
	case .Loop_For_Range:
		if idx < 3 && d.a + 4 <= ex_len {
			return base.Core_Id(mod.extra[d.a + 1 + idx]), true
		}
	case .Loop_For_Each:
		if idx < 2 && d.a + 3 <= ex_len {
			return base.Core_Id(mod.extra[d.a + 1 + idx]), true
		}
	case .Call_Extern, .Handler_New, .Async_Prim:
		if d.a + 1 <= ex_len {
			cnt := mod.extra[d.a]
			if idx < cnt && d.a + 1 + cnt <= ex_len {
				return base.Core_Id(mod.extra[d.a + 1 + idx]), true
			}
		}
	case .Closure_New, .Perform_Service, .Perform_Control:
		if d.a + 2 <= ex_len {
			cnt := mod.extra[d.a + 1]
			if idx < cnt && d.a + 2 + cnt <= ex_len {
				return base.Core_Id(mod.extra[d.a + 2 + idx]), true
			}
		}
	case .Call_Direct:
		if d.a + 2 <= ex_len {
			sum := mod.extra[d.a] + mod.extra[d.a + 1]
			if idx < sum && d.a + 2 + sum <= ex_len {
				return base.Core_Id(mod.extra[d.a + 2 + idx]), true
			}
		}
	case .Call_Indirect, .Dict_Call:
		if d.a + 2 <= ex_len {
			cnt := mod.extra[d.a + 1] + (d.b if op == .Call_Indirect else 0)
			if idx == 0 {
				return base.Core_Id(mod.extra[d.a]), true
			}
			if idx - 1 < cnt && d.a + 2 + cnt <= ex_len {
				return base.Core_Id(mod.extra[d.a + 2 + idx - 1]), true
			}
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
	}
	return base.INVALID_CORE, false
}

@(private = "file")
scan_tree :: proc(em: ^Js_Emitter, root: base.Core_Id) -> bool {
	if root == base.INVALID_CORE {
		return true
	}
	em.scan_stack[0] = Scan_Frame{node_id = root, child_idx = 0, block_depth = 0}
	top: u32 = 1
	for top > 0 {
		frame := &em.scan_stack[top - 1]
		cur := frame.node_id
		if frame.child_idx == 0 {
			em.node_simple[u32(cur)] = node_op_allows_simple(em, cur)
			em.node_suspends[u32(cur)] = node_op_directly_suspends(em, cur)
			scan_mark_prim_needs(em, cur)
			scan_mark_coll_needs(em, cur)
			scan_mark_ctrl_needs(em, cur, frame.block_depth)
		}
		child, has_child := get_node_child_at(em.mod, cur, frame.child_idx)
		if has_child {
			frame.child_idx += 1
			if child == base.INVALID_CORE || int(u32(child)) >= len(em.mod.ops) {
				continue
			}
			if top >= core_ir.MAX_IR_DEPTH {
				em.err = .Max_Depth_Exceeded
				return false
			}
			next_bd := frame.block_depth
			cur_op := em.mod.ops[u32(cur)]
			if op_increases_block_depth(cur_op) ||
				(cur_op == .Binary_Op &&
					(core_ir.Core_Bin_Op(em.mod.data[u32(cur)].b) == .And_Bool ||
						core_ir.Core_Bin_Op(em.mod.data[u32(cur)].b) == .Or_Bool)) {
				next_bd += 1
			}
			em.scan_stack[top] = Scan_Frame{
				node_id     = child,
				child_idx   = 0,
				block_depth = next_bd,
			}
			top += 1
		} else {
			cur_simple := em.node_simple[u32(cur)]
			cur_susp := em.node_suspends[u32(cur)]
			top -= 1
			if top > 0 {
				parent := em.scan_stack[top - 1].node_id
				if !cur_simple {
					em.node_simple[u32(parent)] = false
				}
				if cur_susp {
					em.node_suspends[u32(parent)] = true
				}
			}
		}
	}
	return true
}

@(private = "file")
func_needs_export_wrapper :: proc(em: ^Js_Emitter, fn: core_ir.Core_Func) -> bool {
	if fn.abi_mode != .Pure || fn.cap_params_len > 0 {
		return true
	}
	if em_type_needs_marshal(em, fn.ret_type) {
		return true
	}
	for i := u32(0); i < u32(fn.params_len); i += 1 {
		if em_type_needs_marshal(em, em.mod.locals[fn.params_start + i].type_id) {
			return true
		}
	}
	return false
}

@(private = "file")
push_callable_visit :: proc(
	em: ^Js_Emitter,
	raw_ty: base.Type_Id,
	top: ^u32,
) {
	if raw_ty == base.INVALID_TYPE {
		return
	}
	ty := unwrap_distinct_type(em.mod, raw_ty)
	idx := u32(ty)
	if idx == 0 || int(idx) >= len(em.mod.types_table) {
		return
	}
	word := idx >> 6
	bit := u64(1) << (idx & 63)
	if (em.marshal_visit_bits[word] & bit) != 0 {
		return
	}
	em.marshal_visit_bits[word] |= bit
	if int(top^) < len(em.marshal_work_stack) {
		em.marshal_work_stack[top^] = ty
		top^ += 1
	}
}

@(private = "file")
roots_carry_foreign_callable :: proc(em: ^Js_Emitter, top: ^u32) -> bool {
	mod := em.mod
	for top^ > 0 {
		top^ -= 1
		td := mod.types_table[u32(em.marshal_work_stack[top^])]
		switch td.kind {
		case .Unit, .Never, .Bool, .Int, .Float, .String, .Bytes, .Semaphore:
		case .Opaque_Extern:
			for i := u32(0); i < u32(td.generic_args_len); i += 1 {
				push_callable_visit(em, base.Type_Id(mod.extra[td.generic_args_start + i]), top)
			}
		case .Fn, .Handler, .Poly_Var:
			return true
		case .Option, .List, .Vector, .Ref, .Fiber, .Channel:
			push_callable_visit(em, td.elem_type, top)
		case .Map:
			push_callable_visit(em, td.elem_type, top)
			push_callable_visit(em, td.value_type, top)
		case .Record, .Tuple, .Error_Union:
			for i := u32(0); i < u32(td.fields_len); i += 1 {
				push_callable_visit(em, mod.fields_table[td.fields_start + i].type_id, top)
			}
		case .Variant:
			for c := u32(0); c < u32(td.ctors_len); c += 1 {
				ct := mod.ctors_table[td.ctors_start + c]
				for f := u32(0); f < u32(ct.fields_len); f += 1 {
					push_callable_visit(em, mod.fields_table[ct.fields_start + f].type_id, top)
				}
			}
		}
	}
	return false
}

@(private = "file")
extern_blocks_sync_fail_elide :: proc(
	em: ^Js_Emitter,
	ext_idx: u32,
	call_ret_ty: base.Type_Id,
	top: ^u32,
) -> bool {
	mod := em.mod
	if ext_idx == 0 || int(ext_idx) >= len(mod.externs) {
		return false
	}
	ext := mod.externs[ext_idx]
	if .Fail in ext.effect_flags || .Abortive in ext.effect_flags || .Async in ext.effect_flags {
		return true
	}
	if meta, is_js := ext.target_meta.(core_ir.Js_Extern_Meta);
		is_js && meta.throws_fail_ty != base.INVALID_TYPE {
		return true
	}
	push_callable_visit(em, ext.ret_type, top)
	if call_ret_ty != base.INVALID_TYPE {
		push_callable_visit(em, call_ret_ty, top)
	}
	return false
}

@(private = "file")
fn_ref_blocks_sync_fail_elide :: proc(
	em: ^Js_Emitter,
	fn_idx: u32,
	call_ret_ty: base.Type_Id,
	top: ^u32,
) -> bool {
	mod := em.mod
	if fn_idx == 0 || int(fn_idx) >= len(mod.funcs) {
		return false
	}
	fn := mod.funcs[fn_idx]
	if !(.Is_Extern in fn.flags) {
		return false
	}
	if .Fail in fn.effect_flags || .Abortive in fn.effect_flags {
		return true
	}
	push_callable_visit(em, fn.ret_type, top)
	return extern_blocks_sync_fail_elide(em, u32(fn.extern_idx), call_ret_ty, top)
}

@(private = "file")
op_blocks_sync_fail_elide :: proc(em: ^Js_Emitter, idx: u32, top: ^u32) -> bool {
	mod := em.mod
	op := mod.ops[idx]
	if op == .Invalid {
		return false
	}
	if op == .Perform_Fail || op == .Async_Prim {
		return true
	}
	m := mod.abi_modes[idx]
	if m == .Async || m == .Async_Fail || m == .Async_Cps {
		return true
	}
	d := mod.data[idx]
	if op == .Handler_New {
		return is_fail_handler(mod, base.Handler_Id(d.b))
	}
	if op == .Call_Extern {
		return extern_blocks_sync_fail_elide(em, d.b, mod.types[idx], top)
	}
	if op == .Call_Direct {
		return fn_ref_blocks_sync_fail_elide(em, d.b, mod.types[idx], top)
	}
	if op == .Fn_Ref || op == .Closure_New {
		return fn_ref_blocks_sync_fail_elide(em, d.a, base.INVALID_TYPE, top)
	}
	if op == .Dict_Make {
		for k := u32(0); k < d.b && int(d.a + k) < len(mod.extra); k += 1 {
			if fn_ref_blocks_sync_fail_elide(em, mod.extra[d.a + k], base.INVALID_TYPE, top) {
				return true
			}
		}
	}
	return false
}

@(private = "file")
compute_sync_fail_elided :: proc(em: ^Js_Emitter) -> bool {
	mod := em.mod
	mem.zero_slice(em.marshal_visit_bits)
	top: u32 = 0
	for i := 1; i < len(mod.funcs); i += 1 {
		fn := mod.funcs[i]
		if fn.abi_mode == .Async || fn.abi_mode == .Async_Fail || fn.abi_mode == .Async_Cps {
			return false
		}
		if .Is_Extern in fn.flags {
			if em.fn_is_exported[i] &&
				fn_ref_blocks_sync_fail_elide(em, u32(i), base.INVALID_TYPE, &top) {
				return false
			}
			continue
		}
		if fn.body == base.INVALID_CORE && (.Fail in fn.effect_flags || fn.abi_mode == .Fail) {
			return false
		}
		if em.fn_is_exported[i] {
			for p := u32(0); p < u32(fn.params_len); p += 1 {
				push_callable_visit(em, mod.locals[fn.params_start + p].type_id, &top)
			}
			for c := u32(0); c < u32(fn.cap_params_len); c += 1 {
				push_callable_visit(em, mod.locals[fn.cap_params_start + c].type_id, &top)
			}
		}
	}
	for i := 1; i < len(mod.ops); i += 1 {
		if op_blocks_sync_fail_elide(em, u32(i), &top) {
			return false
		}
	}
	return !roots_carry_foreign_callable(em, &top)
}

@(private = "file")
mark_rebound_locals_mutated :: proc(em: ^Js_Emitter) {
	seen, ok := alloc_scratch_slice(em.scratch, bool, u32(len(em.mod.locals)))
	if !ok {
		return
	}
	defer free_scratch_slice(em.scratch, seen)
	for op, i in em.mod.ops {
		if op != .Let_Bind {
			continue
		}
		loc := em.mod.data[i].a
		if int(loc) < len(seen) {
			if seen[loc] {
				em.local_mutated[loc] = true
			} else {
				seen[loc] = true
			}
		}
	}
}

@(private = "package")
class_desc_fields :: proc(
	mod: ^core_ir.Core_Module,
	raw_ty: base.Type_Id,
) -> ([]core_ir.Core_Type_Field, bool) {
	real := unwrap_distinct_type(mod, raw_ty)
	idx := u32(real)
	if idx == 0 || int(idx) >= len(mod.types_table) {
		return nil, false
	}
	td := mod.types_table[idx]
	if td.kind == .Record {
		end := td.fields_start + u32(td.fields_len)
		if int(end) <= len(mod.fields_table) {
			return mod.fields_table[td.fields_start:end], true
		}
		return nil, false
	}
	if td.kind == .Variant && td.ctors_len == 1 && int(td.ctors_start) < len(mod.ctors_table) {
		c := mod.ctors_table[td.ctors_start]
		end := c.fields_start + u32(c.fields_len)
		if c.has_named_fields && int(end) <= len(mod.fields_table) {
			return mod.fields_table[c.fields_start:end], true
		}
	}
	return nil, false
}

@(private = "package")
class_extends_import_alias :: proc(mod: ^core_ir.Core_Module, ex_idx: int) -> (u32, bool) {
	ex := mod.exports[ex_idx]
	if ex.kind != .Func || ex.js_export.class_name == base.INVALID_STR ||
		ex.js_export.extends_module == base.INVALID_STR ||
		ex.js_export.extends_name == base.INVALID_STR {
		return 0, false
	}
	alias := u32(1)
	for j := 0; j < ex_idx; j += 1 {
		prev := mod.exports[j]
		if prev.kind != .Func || prev.js_export.class_name == base.INVALID_STR ||
			prev.js_export.extends_module == base.INVALID_STR ||
			prev.js_export.extends_name == base.INVALID_STR {
			continue
		}
		if prev.js_export.extends_module == ex.js_export.extends_module &&
			prev.js_export.extends_name == ex.js_export.extends_name {
			a, _ := class_extends_import_alias(mod, j)
			return a, false
		}
		is_dup := false
		for k := 0; k < j; k += 1 {
			pk := mod.exports[k]
			if pk.kind == .Func && pk.js_export.class_name != base.INVALID_STR &&
				pk.js_export.extends_module == prev.js_export.extends_module &&
				pk.js_export.extends_name == prev.js_export.extends_name {
				is_dup = true
				break
			}
		}
		if !is_dup {
			alias += 1
		}
	}
	return alias, true
}

@(private = "file")
scan_export_class_needs :: proc(em: ^Js_Emitter, fn: core_ir.Core_Func) {
	mod := em.mod
	fields, ok := class_desc_fields(mod, fn.ret_type)
	if !ok {
		return
	}
	for fld in fields {
		ftd := mod.types_table[u32(unwrap_distinct_type(mod, fld.type_id))]
		if ftd.kind != .Fn {
			continue
		}
		fname := get_str_from_mod(mod, fld.name)
		is_init := fname == "__init"
		start_p := u32(0) if is_init else u32(1)
		for pi := start_p; pi < u32(ftd.fn_params_len); pi += 1 {
			if int(ftd.fn_params_start + pi) < len(mod.extra) {
				seed_marshal_type(em, base.Type_Id(mod.extra[ftd.fn_params_start + pi]), MARSHAL_IN)
			}
		}
		if is_init {
			continue
		}
		seed_marshal_type(em, ftd.fn_ret, MARSHAL_OUT)
		switch ftd.fn_abi_mode {
		case .Pure:
		case .Fail:
			em.needs += {.Fail_Sync}
			em.has_exported_fail_fn = true
		case .Async:
			em.needs += {.Async_Rt, .Defect}
			if em.opts.virtual_clock {
				em.needs += {.Vclock_Rt}
			}
		case .Async_Fail:
			em.needs += {.Async_Rt, .Defect}
			em.has_exported_fail_fn = true
			if em.opts.virtual_clock {
				em.needs += {.Vclock_Rt}
			}
		case .Cps:
			em.needs += {.Cps_Rt}
			if .Fail in ftd.fn_effects {
				em.needs += {.Fail_Sync}
				em.has_exported_fail_fn = true
			}
		case .Async_Cps:
			em.needs += {.Async_Rt, .Async_Cps_Rt, .Defect}
			if .Fail in ftd.fn_effects {
				em.has_exported_fail_fn = true
			}
			if em.opts.virtual_clock {
				em.needs += {.Vclock_Rt}
			}
		}
	}
}

@(private = "file")
scan_exports_and_abi :: proc(em: ^Js_Emitter) {
	mark_rebound_locals_mutated(em)
	mod := em.mod
	for ex in mod.exports {
		switch ex.kind {
		case .Func:
			idx := u32(ex.func_id)
			if idx > 0 && int(idx) < len(mod.funcs) {
				fn := mod.funcs[idx]
				has_cls := ex.js_export.class_name != base.INVALID_STR
				if has_cls {
					scan_export_class_needs(em, fn)
				}
				if has_cls && ex.name == ex.js_export.class_name {
					continue
				}
				em.fn_is_exported[idx] = true
				em.fn_export_name[idx] = ex.name
				wrap := func_needs_export_wrapper(em, fn)
				em.fn_needs_wrapper[idx] = wrap
				if !wrap {
					exp_name := get_str_from_mod(mod, ex.name)
					em.fn_direct_ident[idx] = is_valid_js_ident(exp_name) &&
						!is_js_reserved_word(exp_name)
				} else {
					if fn.abi_mode == .Fail || fn.abi_mode == .Async_Fail ||
						.Fail in fn.effect_flags {
						em.has_exported_fail_fn = true
					}
					seed_marshal_type(em, fn.ret_type, MARSHAL_OUT)
					for i := u32(0); i < u32(fn.params_len); i += 1 {
						seed_marshal_type(em, mod.locals[fn.params_start + i].type_id, MARSHAL_IN)
					}
				}
			}
		case .Global:
			idx := u32(ex.global_id)
			if idx > 0 && int(idx) < len(mod.globals) {
				glb := mod.globals[idx]
				em.global_is_exported[idx] = true
				em.global_export_name[idx] = ex.name
				if em_type_needs_marshal(em, glb.type_id) {
					em.global_needs_wrapper[idx] = true
					seed_marshal_type(em, glb.type_id, MARSHAL_OUT)
				}
			}
		case .Type:
		}
	}
	em.sync_fail_elided = compute_sync_fail_elided(em)
	scan_func_abi_needs(em)
}

@(private = "file")
scan_func_abi_needs :: proc(em: ^Js_Emitter) {
	mod := em.mod
	for i := 1; i < len(mod.funcs); i += 1 {
		fn := mod.funcs[i]
		if .Is_Extern in fn.flags {
			continue
		}
		switch fn.abi_mode {
		case .Pure:
		case .Fail:
			if !em.sync_fail_elided || em.fn_is_exported[i] {
				em.needs += {.Fail_Sync}
			}
		case .Async, .Async_Fail:
			em.needs += {.Async_Rt}
			if em.opts.virtual_clock {
				em.needs += {.Vclock_Rt}
			}
		case .Cps:
			em.needs += {.Cps_Rt}
			if !em.sync_fail_elided || (em.fn_is_exported[i] && .Fail in fn.effect_flags) {
				em.needs += {.Fail_Sync}
			}
		case .Async_Cps:
			em.needs += {.Async_Rt, .Async_Cps_Rt}
			if em.opts.virtual_clock {
				em.needs += {.Vclock_Rt}
			}
		}
	}
	if .Async_Rt in em.needs && .Cps_Rt in em.needs {
		em.needs += {.Async_Cps_Rt}
	}
}

@(private = "file")
scan_module :: proc(em: ^Js_Emitter) -> bool {
	scan_exports_and_abi(em)
	if !build_exported_name_set(em) {
		return false
	}
	for g := 1; g < len(em.mod.globals); g += 1 {
		em.has_cur_fn = false
		em.cur_fn = {}
		if !scan_tree(em, em.mod.globals[g].init) {
			return false
		}
	}
	for f := 1; f < len(em.mod.funcs); f += 1 {
		fn := em.mod.funcs[f]
		if .Is_Extern in fn.flags {
			continue
		}
		if fn.abi_mode == .Cps || fn.abi_mode == .Async_Cps {
			np_start := fn.params_start + u32(fn.params_len) + u32(fn.cap_params_len)
			l_end := fn.locals_start + u32(fn.locals_len)
			for li := np_start; li < l_end && int(li) < len(em.local_hoisted); li += 1 {
				em.local_hoisted[li] = true
			}
		}
		em.has_cur_fn = true
		em.cur_fn = fn
		if !scan_tree(em, fn.body) {
			return false
		}
	}
	em.has_cur_fn = false
	em.cur_fn = {}
	return finalize_marshal_plan(em)
}

@(private = "file")
init_emitter :: proc(
	em: ^Js_Emitter,
	mod: ^core_ir.Core_Module,
	source: string,
	opts: Emit_Options,
	js_out: ^base.Byte_Builder,
	counters: ^base.Work_Counters,
	scratch: mem.Allocator,
) -> bool {
	node_n, ok_n := base.int_to_u32(len(mod.ops))
	fn_n, ok_f := base.int_to_u32(len(mod.funcs))
	glb_n, ok_g := base.int_to_u32(len(mod.globals))
	loc_n, ok_l := base.int_to_u32(len(mod.locals))
	ext_n, ok_e := base.int_to_u32(len(mod.externs))
	ty_n, ok_t := base.int_to_u32(len(mod.types_table))
	if !ok_n || !ok_f || !ok_g || !ok_l || !ok_e || !ok_t {
		return false
	}
	src_name := opts.source_name
	if len(src_name) == 0 {
		mname := get_str_from_mod(mod, mod.name)
		src_name = mname if len(mname) > 0 else "module.exp"
	}
	js_name := opts.js_file_name
	if len(js_name) == 0 {
		js_name = "module.mjs"
	}
	em^ = Js_Emitter{
		mod      = mod,
		opts     = opts,
		js_out   = js_out,
		counters = counters,
		scratch  = scratch,
	}
	if !sm_init_multi(
		&em.sm, opts.emit_source_map, mod.module_id, source, src_name, js_name,
		opts.extra_sources, scratch,
	) {
		return false
	}
	ranges, r_ok := core_ir.compute_int_ranges(mod, scratch)
	if r_ok {
		em.ranges = ranges
	}
	return init_type_caches(em, ty_n) &&
		alloc_marshal_tables(em, ty_n) &&
		alloc_emitter_tables(em, node_n, fn_n, glb_n, loc_n, ext_n)
}

@(private = "file")
init_type_caches :: proc(em: ^Js_Emitter, ty_n: u32) -> bool {
	mod := em.mod
	fld_n, ok_f := base.int_to_u32(len(mod.fields_table))
	if !ok_f {
		return false
	}
	ok := true
	em.sorted_field_indices, ok = alloc_scratch_slice(em.scratch, u32, max(u32(1), fld_n))
	if !ok {
		return false
	}
	for i := u32(1); i < ty_n; i += 1 {
		td := mod.types_table[i]
		cnt := u32(td.fields_len)
		if cnt > 0 && td.fields_start + cnt <= fld_n {
			dst := em.sorted_field_indices[td.fields_start : td.fields_start + cnt]
			for k := u32(0); k < cnt; k += 1 {
				dst[k] = k
			}
			for k := u32(1); k < cnt; k += 1 {
				key := dst[k]
				kf := mod.fields_table[td.fields_start + key]
				j := k
				for j > 0 && compare_type_fields(
					mod, mod.fields_table[td.fields_start + dst[j - 1]], kf,
				) > 0 {
					dst[j] = dst[j - 1]
					j -= 1
				}
				dst[j] = key
			}
		}
	}
	return true
}

@(private = "package")
em_sorted_field_idx :: proc(em: ^Js_Emitter, start: u32, count: u32, rank: u32) -> u32 {
	if int(start + rank) < len(em.sorted_field_indices) {
		return em.sorted_field_indices[start + rank]
	}
	return get_nth_sorted_field_idx(em.mod, start, count, rank)
}

@(private = "file")
alloc_emitter_tables :: proc(
	em: ^Js_Emitter,
	node_n: u32,
	fn_n: u32,
	glb_n: u32,
	loc_n: u32,
	ext_n: u32,
) -> bool {
	s := em.scratch
	ok := true
	em.node_simple, ok = alloc_scratch_slice(s, bool, node_n)
	if !ok {
		return false
	}
	em.fn_is_exported, ok = alloc_scratch_slice(s, bool, fn_n)
	if !ok {
		return false
	}
	em.fn_export_name, ok = alloc_scratch_slice(s, base.Str_Id, fn_n)
	if !ok {
		return false
	}
	em.fn_needs_wrapper, ok = alloc_scratch_slice(s, bool, fn_n)
	if !ok {
		return false
	}
	em.fn_direct_ident, ok = alloc_scratch_slice(s, bool, fn_n)
	if !ok {
		return false
	}
	em.fn_is_self_tco, ok = alloc_scratch_slice(s, bool, fn_n)
	if !ok {
		return false
	}
	em.fn_is_mutual_tco, ok = alloc_scratch_slice(s, bool, fn_n)
	if !ok {
		return false
	}
	em.fn_extern_ref, ok = alloc_scratch_slice(s, bool, fn_n)
	if !ok {
		return false
	}
	em.global_is_exported, ok = alloc_scratch_slice(s, bool, glb_n)
	if !ok {
		return false
	}
	em.global_export_name, ok = alloc_scratch_slice(s, base.Str_Id, glb_n)
	if !ok {
		return false
	}
	em.global_needs_wrapper, ok = alloc_scratch_slice(s, bool, glb_n)
	if !ok {
		return false
	}
	em.extern_used, ok = alloc_scratch_slice(s, bool, ext_n)
	if !ok {
		return false
	}
	em.extern_import_alias, ok = alloc_scratch_slice(s, u32, ext_n)
	if !ok {
		return false
	}
	return alloc_emitter_stacks(em, node_n, loc_n)
}

@(private = "file")
alloc_emitter_hdl_tables :: proc(em: ^Js_Emitter, loc_n: u32) -> bool {
	s := em.scratch
	hdl_n := u32(len(em.mod.handlers))
	if hdl_n <= 1 {
		return true
	}
	ok := true
	em.local_hdl_state, ok = alloc_scratch_slice(s, u8, loc_n)
	if !ok {
		return false
	}
	em.local_hdl_id, ok = alloc_scratch_slice(s, base.Handler_Id, loc_n)
	if !ok {
		return false
	}
	em.local_hdl_extra, ok = alloc_scratch_slice(s, u32, loc_n)
	if !ok {
		return false
	}
	em.local_hdl_skip_bind, ok = alloc_scratch_slice(s, bool, loc_n)
	if !ok {
		return false
	}
	em.handler_hoisted, ok = alloc_scratch_slice(s, bool, hdl_n)
	return ok
}

@(private = "file")
alloc_emitter_stacks :: proc(em: ^Js_Emitter, node_n: u32, loc_n: u32) -> bool {
	s := em.scratch
	ok := true
	em.local_hoisted, ok = alloc_scratch_slice(s, bool, loc_n)
	if !ok {
		return false
	}
	em.local_declared, ok = alloc_scratch_slice(s, bool, loc_n)
	if !ok {
		return false
	}
	em.node_suspends, ok = alloc_scratch_slice(s, bool, node_n)
	if !ok {
		return false
	}
	em.local_mutated, ok = alloc_scratch_slice(s, bool, loc_n)
	if !ok {
		return false
	}
	em.local_name_mode, ok = alloc_scratch_slice(s, u8, loc_n)
	if !ok {
		return false
	}
	em.local_inline_rhs, ok = alloc_scratch_slice(s, base.Core_Id, loc_n)
	if !ok || !alloc_emitter_hdl_tables(em, loc_n) {
		return false
	}
	em.scan_stack, ok = alloc_scratch_slice(s, Scan_Frame, core_ir.MAX_IR_DEPTH)
	if !ok {
		return false
	}
	em.expr_stack, ok = alloc_scratch_slice(s, Expr_Frame, core_ir.MAX_IR_DEPTH)
	if !ok {
		return false
	}
	em.stmt_stack, ok = alloc_scratch_slice(s, Stmt_Frame, core_ir.MAX_IR_DEPTH)
	if !ok {
		return false
	}
	em.label_stack, ok = alloc_scratch_slice(s, Active_Label, core_ir.MAX_IR_DEPTH)
	if !ok {
		return false
	}
	em.fail_stack, ok = alloc_scratch_slice(s, Active_Fail_Target, core_ir.MAX_IR_DEPTH)
	if !ok {
		return false
	}
	em.temp_pool, ok = alloc_scratch_slice(s, u32, core_ir.MAX_IR_DEPTH * 8)
	if !ok {
		return false
	}
	em.sort_buf, ok = alloc_scratch_slice(s, u32, base.MAX_ROW_LENGTH)
	return ok
}

@(private = "file")
destroy_emitter :: proc(em: ^Js_Emitter) {
	s := em.scratch
	sm_destroy(&em.sm, s)
	free_scratch_slice(s, em.ranges)
	free_scratch_slice(s, em.node_simple)
	free_scratch_slice(s, em.node_suspends)
	free_scratch_slice(s, em.fn_is_exported)
	free_scratch_slice(s, em.fn_export_name)
	free_scratch_slice(s, em.fn_needs_wrapper)
	free_scratch_slice(s, em.fn_direct_ident)
	free_scratch_slice(s, em.fn_is_self_tco)
	free_scratch_slice(s, em.fn_is_mutual_tco)
	free_scratch_slice(s, em.fn_extern_ref)
	free_scratch_slice(s, em.global_is_exported)
	free_scratch_slice(s, em.global_export_name)
	free_scratch_slice(s, em.global_needs_wrapper)
	free_scratch_slice(s, em.extern_used)
	free_scratch_slice(s, em.extern_import_alias)
	free_scratch_slice(s, em.local_hoisted)
	free_scratch_slice(s, em.local_declared)
	free_scratch_slice(s, em.local_mutated)
	free_scratch_slice(s, em.local_name_mode)
	free_scratch_slice(s, em.local_inline_rhs)
	free_scratch_slice(s, em.local_hdl_state)
	free_scratch_slice(s, em.local_hdl_id)
	free_scratch_slice(s, em.local_hdl_extra)
	free_scratch_slice(s, em.local_hdl_skip_bind)
	free_scratch_slice(s, em.handler_hoisted)
	free_scratch_slice(s, em.dict_hoist_id)
	free_scratch_slice(s, em.dict_hoist_nodes)
	free_scratch_slice(s, em.exported_name_set)
	free_scratch_slice(s, em.scan_stack)
	free_scratch_slice(s, em.expr_stack)
	free_scratch_slice(s, em.stmt_stack)
	free_scratch_slice(s, em.label_stack)
	free_scratch_slice(s, em.fail_stack)
	free_scratch_slice(s, em.temp_pool)
	free_scratch_slice(s, em.sort_buf)
	free_scratch_slice(s, em.sorted_field_indices)
	destroy_marshal_tables(em)
}

@(private = "package")
extern_import_id :: proc(em: ^Js_Emitter, ext_id: core_ir.Extern_Id) -> u32 {
	idx := u32(ext_id)
	if int(idx) < len(em.extern_import_alias) && em.extern_import_alias[idx] != 0 {
		return em.extern_import_alias[idx]
	}
	return idx
}

@(private = "file")
is_esm_import_kind :: proc(k: core_ir.Js_Binding_Kind) -> bool {
	return k == .Module || k == .Module_Default || k == .Module_Namespace || k == .Side_Effect
}

@(private = "file")
emit_single_esm_import :: proc(
	em: ^Js_Emitter,
	idx: u32,
	meta: core_ir.Js_Extern_Meta,
) -> bool {
	mname := get_str_from_mod(em.mod, meta.module_name)
	switch meta.binding_kind {
	case .Module:
		fname := get_str_from_mod(em.mod, meta.foreign_name)
		return js_str(em, "import { ") && js_str(em, fname) && js_str(em, " as $ext_") &&
			js_u64(em, u64(idx)) && js_str(em, " } from ") && js_quoted_str(em, mname) &&
			js_str(em, ";\n")
	case .Module_Default:
		return js_str(em, "import $ext_") && js_u64(em, u64(idx)) && js_str(em, " from ") &&
			js_quoted_str(em, mname) && js_str(em, ";\n")
	case .Module_Namespace:
		return js_str(em, "import * as $ext_") && js_u64(em, u64(idx)) && js_str(em, " from ") &&
			js_quoted_str(em, mname) && js_str(em, ";\n")
	case .Side_Effect:
		return js_str(em, "import ") && js_quoted_str(em, mname) && js_str(em, ";\n")
	case .Dynamic_Import, .Global, .Val, .Method, .Get, .Set, .New, .Index_Get, .Index_Set,
		.Instanceof, .Identity:
		return true
	}
	unreachable()
}

@(private = "file")
emit_extern_imports :: proc(em: ^Js_Emitter) -> bool {
	mod := em.mod
	for i := 1; i < len(mod.externs); i += 1 {
		if !em.extern_used[i] {
			continue
		}
		meta, is_js := mod.externs[i].target_meta.(core_ir.Js_Extern_Meta)
		if !is_js || !is_esm_import_kind(meta.binding_kind) {
			continue
		}
		dup := u32(0)
		for j := 1; j < i; j += 1 {
			if !em.extern_used[j] || em.extern_import_alias[j] == 0 {
				continue
			}
			jm, ok := mod.externs[j].target_meta.(core_ir.Js_Extern_Meta)
			if ok && jm.binding_kind == meta.binding_kind && jm.module_name == meta.module_name &&
				jm.foreign_name == meta.foreign_name {
				dup = em.extern_import_alias[j]
				break
			}
		}
		if dup != 0 {
			em.extern_import_alias[i] = dup
			continue
		}
		em.extern_import_alias[i] = u32(i)
		if !emit_single_esm_import(em, u32(i), meta) {
			return false
		}
	}
	for ex, ei in mod.exports {
		alias, is_first := class_extends_import_alias(mod, ei)
		if !is_first {
			continue
		}
		ename := get_str_from_mod(mod, ex.js_export.extends_name)
		emod := get_str_from_mod(mod, ex.js_export.extends_module)
		if !js_str(em, "import { ") || !js_str(em, ename) || !js_str(em, " as $__ext_cls_") ||
			!js_u64(em, u64(alias)) || !js_str(em, " } from ") || !js_quoted_str(em, emod) ||
			!js_str(em, ";\n") {
			return false
		}
	}
	return true
}

@(private = "file")
emit_class_args_slice :: proc(
	em: ^Js_Emitter,
	ftd: core_ir.Core_Type_Desc,
	start_param: u32,
	has_prev: bool,
) -> bool {
	mod := em.mod
	if u32(ftd.fn_params_len) <= start_param {
		return true
	}
	any_marshal := false
	for pi := start_param; pi < u32(ftd.fn_params_len); pi += 1 {
		if int(ftd.fn_params_start + pi) < len(mod.extra) &&
			em_type_needs_marshal(em, base.Type_Id(mod.extra[ftd.fn_params_start + pi])) {
			any_marshal = true
			break
		}
	}
	if !any_marshal {
		return (!has_prev || js_str(em, ", ")) && js_str(em, "...args")
	}
	arg_buf: [32]u8
	for pi := start_param; pi < u32(ftd.fn_params_len); pi += 1 {
		if (has_prev || pi > start_param) && !js_str(em, ", ") {
			return false
		}
		arg_idx := pi - start_param
		num_s := strconv.write_uint(arg_buf[5:], u64(arg_idx), 10)
		copy(arg_buf[:5], "args[")
		arg_buf[5 + len(num_s)] = ']'
		arg_expr := string(arg_buf[:5 + len(num_s) + 1])
		bv := Bound_Val{kind = .Var_Name, var_name = arg_expr}
		p_ty := base.Type_Id(mod.extra[ftd.fn_params_start + pi])
		if em_type_needs_marshal(em, p_ty) {
			if !emit_marshal_call_expr(em, p_ty, true, bv) {
				return false
			}
		} else if !js_str(em, arg_expr) {
			return false
		}
	}
	return true
}

@(private = "file")
emit_class_method_return :: proc(em: ^Js_Emitter, ftd: core_ir.Core_Type_Desc) -> bool {
	rbv := Bound_Val{kind = .Var_Name, var_name = "$r"}
	if ftd.fn_abi_mode == .Fail || (ftd.fn_abi_mode == .Cps && .Fail in ftd.fn_effects) {
		err_e := "$mErr($k, $e)" if em.has_fail_err_marshal else "$e"
		return js_str(em, "    if ($r === $FAIL) { const $k = $err.k, $e = $err.v; ") &&
			js_str(em, "$err.k = 0; $err.v = undefined; return { $ok: false, error: ") &&
			js_str(em, err_e) && js_str(em, " }; }\n    return { $ok: true, value: ") &&
			emit_marshal_call_expr(em, ftd.fn_ret, false, rbv) && js_str(em, " };\n  }\n")
	}
	if ftd.fn_abi_mode == .Async_Fail ||
		(ftd.fn_abi_mode == .Async_Cps && .Fail in ftd.fn_effects) {
		err_e := "$mErr($fiber.errK, $fiber.errV)" if em.has_fail_err_marshal else "$fiber.errV"
		return js_str(em, "    if ($r === $FAIL) { if ($fiber.errK === $CANCEL) ") &&
			js_str(em, "$defect(\"Panic\", \"cancelled\"); return { $ok: false, error: ") &&
			js_str(em, err_e) && js_str(em, " }; }\n    return { $ok: true, value: ") &&
			emit_marshal_call_expr(em, ftd.fn_ret, false, rbv) && js_str(em, " };\n  }\n")
	}
	if ftd.fn_abi_mode == .Async || ftd.fn_abi_mode == .Async_Cps {
		if !js_str(em, "    if ($r === $FAIL) $defect(\"Panic\", \"cancelled\");\n") {
			return false
		}
	}
	ret_k := em.mod.types_table[u32(unwrap_distinct_type(em.mod, ftd.fn_ret))].kind
	if ret_k == .Unit {
		return js_str(em, "  }\n")
	}
	return js_str(em, "    return ") &&
		emit_marshal_call_expr(em, ftd.fn_ret, false, rbv) && js_str(em, ";\n  }\n")
}

@(private = "file")
emit_class_method :: proc(
	em: ^Js_Emitter,
	cls_name: string,
	mname: string,
	ftd: core_ir.Core_Type_Desc,
) -> bool {
	is_as := ftd.fn_abi_mode == .Async || ftd.fn_abi_mode == .Async_Fail ||
		ftd.fn_abi_mode == .Async_Cps
	is_cps := ftd.fn_abi_mode == .Cps || ftd.fn_abi_mode == .Async_Cps
	if !js_str(em, "  ") || (is_as && !js_str(em, "async ")) || !js_str(em, mname) ||
		!js_str(em, "(...args) {\n") {
		return false
	}
	if is_as {
		clk := "$makeVClock()" if em.opts.virtual_clock else "null"
		if !js_str(em, "    const $fiber = $rootFiber(") || !js_str(em, clk) ||
			!js_str(em, ");\n") {
			return false
		}
	}
	if !js_str(em, "    const $r = ") || (is_as && !js_str(em, "await ")) {
		return false
	}
	if ftd.fn_abi_mode == .Cps && !js_str(em, "$run(() => ") {
		return false
	}
	if ftd.fn_abi_mode == .Async_Cps && !js_str(em, "$runAsync($fiber, () => ") {
		return false
	}
	if !js_str(em, "$__cls_desc_") || !js_str(em, cls_name) ||
		!emit_extern_prop_access(em, mname) || !js_byte(em, '(') {
		return false
	}
	has_prev := false
	if is_as {
		if !js_str(em, "$fiber") {
			return false
		}
		has_prev = true
	}
	if ftd.fn_params_len >= 1 {
		if has_prev && !js_str(em, ", ") {
			return false
		}
		if !js_str(em, "this.__exp_state") {
			return false
		}
		has_prev = true
		if !emit_class_args_slice(em, ftd, 1, has_prev) {
			return false
		}
	}
	if is_cps {
		if has_prev && !js_str(em, ", ") {
			return false
		}
		if !js_str(em, "($v) => $v, null, 0)") {
			return false
		}
	}
	if !js_str(em, ");\n") {
		return false
	}
	return emit_class_method_return(em, ftd)
}

@(private = "file")
emit_class_header_and_ctor :: proc(
	em: ^Js_Emitter,
	ex_idx: int,
	cls_name: string,
	fn: core_ir.Core_Func,
	fields: []core_ir.Core_Type_Field,
) -> bool {
	mod := em.mod
	ex := mod.exports[ex_idx]
	if !js_str(em, "const $__cls_desc_") || !js_str(em, cls_name) || !js_str(em, " = ") ||
		!js_fn_name(em, fn.id) || !js_str(em, "();\nexport class ") || !js_str(em, cls_name) {
		return false
	}
	has_ext := ex.js_export.extends_name != base.INVALID_STR
	if has_ext {
		if ex.js_export.extends_module != base.INVALID_STR {
			alias, _ := class_extends_import_alias(mod, ex_idx)
			if !js_str(em, " extends $__ext_cls_") || !js_u64(em, u64(alias)) {
				return false
			}
		} else {
			ename := get_str_from_mod(mod, ex.js_export.extends_name)
			if !js_str(em, " extends ") || !js_str(em, ename) {
				return false
			}
		}
	}
	if !js_str(em, " {\n  constructor(...args) {\n") {
		return false
	}
	if has_ext && !js_str(em, "    super(...args);\n") {
		return false
	}
	init_ftd := core_ir.Core_Type_Desc{}
	has_init := false
	for fld in fields {
		if get_str_from_mod(mod, fld.name) == "__init" {
			init_ftd = mod.types_table[u32(unwrap_distinct_type(mod, fld.type_id))]
			has_init = init_ftd.kind == .Fn
			break
		}
	}
	if !js_str(em, "    this.__exp_state = $__cls_desc_") || !js_str(em, cls_name) ||
		!js_str(em, ".__init ? $__cls_desc_") || !js_str(em, cls_name) || !js_str(em, ".__init(") {
		return false
	}
	if has_init {
		if !emit_class_args_slice(em, init_ftd, 0, false) {
			return false
		}
	} else if !js_str(em, "...args") {
		return false
	}
	return js_str(em, ") : args;\n  }\n")
}

@(private = "file")
emit_single_exported_class :: proc(em: ^Js_Emitter, ex_idx: int) -> bool {
	mod := em.mod
	ex := mod.exports[ex_idx]
	cls_name := get_str_from_mod(mod, ex.js_export.class_name)
	fn := mod.funcs[u32(ex.func_id)]
	fields, ok := class_desc_fields(mod, fn.ret_type)
	if !ok {
		return true
	}
	if !emit_class_header_and_ctor(em, ex_idx, cls_name, fn, fields) {
		return false
	}
	for fld in fields {
		mname := get_str_from_mod(mod, fld.name)
		if mname == "__init" {
			continue
		}
		ftd := mod.types_table[u32(unwrap_distinct_type(mod, fld.type_id))]
		if ftd.kind != .Fn {
			continue
		}
		if !emit_class_method(em, cls_name, mname, ftd) {
			return false
		}
	}
	return js_str(em, "}\n")
}

@(private = "file")
emit_js_export_directives :: proc(em: ^Js_Emitter) -> bool {
	mod := em.mod
	for ex, ei in mod.exports {
		if ex.kind == .Func && ex.js_export.class_name != base.INVALID_STR {
			if !emit_single_exported_class(em, ei) {
				return false
			}
		}
	}
	for ex in mod.exports {
		if !ex.js_export.export_default {
			continue
		}
		if !js_str(em, "export default ") {
			return false
		}
		switch ex.kind {
		case .Func:
			idx := u32(ex.func_id)
			if ex.js_export.class_name != base.INVALID_STR {
				if !js_str(em, get_str_from_mod(mod, ex.js_export.class_name)) {
					return false
				}
			} else if int(idx) < len(em.fn_needs_wrapper) &&
				(em.fn_needs_wrapper[idx] || em.fn_direct_ident[idx]) {
				if !js_str(em, get_str_from_mod(mod, ex.name)) {
					return false
				}
			} else if !js_fn_name(em, ex.func_id) {
				return false
			}
		case .Global:
			idx := u32(ex.global_id)
			if int(idx) < len(em.global_needs_wrapper) && em.global_needs_wrapper[idx] {
				if !js_str(em, get_str_from_mod(mod, ex.name)) {
					return false
				}
			} else if !js_global_name(em, ex.global_id) {
				return false
			}
		case .Type:
			if !js_str(em, get_str_from_mod(mod, ex.name)) {
				return false
			}
		}
		if !js_str(em, ";\n") {
			return false
		}
	}
	return true
}

@(private = "file")
emit_tests_manifest :: proc(em: ^Js_Emitter) -> bool {
	if !em.opts.include_tests || len(em.mod.tests) == 0 {
		return true
	}
	if !js_str(em, "export const __exp_tests = [") {
		return false
	}
	for td, i in em.mod.tests {
		if i > 0 && !js_str(em, ", ") {
			return false
		}
		tname := get_str_from_mod(em.mod, td.name)
		if !js_str(em, "{ fn: ") || !js_fn_name(em, td.fn_id) ||
			!js_str(em, ", name: ") || !js_quoted_str(em, tname) ||
			!js_str(em, " }") {
			return false
		}
	}
	return js_str(em, "];\n")
}

emit_js_module_ex :: proc(
	mod: ^core_ir.Core_Module,
	source: string,
	opts: Emit_Options,
	js_out: ^base.Byte_Builder,
	map_out: ^base.Byte_Builder,
	dts_out: ^base.Byte_Builder,
	counters: ^base.Work_Counters,
	scratch_alloc: mem.Allocator,
) -> Emit_Result {
	assert(mod != nil)
	assert(js_out != nil)
	assert(scratch_alloc.procedure != nil)
	if len(mod.ops) < 1 || len(mod.funcs) < 1 || len(mod.types_table) < 1 {
		return Emit_Result{ok = false, error = .Invalid_Module}
	}
	em: Js_Emitter
	if !init_emitter(&em, mod, source, opts, js_out, counters, scratch_alloc) {
		destroy_emitter(&em)
		return Emit_Result{ok = false, error = .Scratch_Alloc_Failed}
	}
	defer destroy_emitter(&em)
	if !scan_module(&em) || !analyze_handlers_and_consts(&em) {
		err := em.err if em.err != .None else .Max_Depth_Exceeded
		return Emit_Result{ok = false, error = err}
	}
	pre_bytes := max(u32(256), u32(len(mod.ops)) * 10)
	if !base.pre_size(js_out, pre_bytes) {
		return Emit_Result{ok = false, error = .Output_Capacity_Exceeded}
	}
	if !emit_extern_imports(&em) {
		return Emit_Result{ok = false, error = em.err}
	}
	rt_cnt, rt_bytes, rt_ok := emit_runtime_helpers(&em)
	if !rt_ok {
		return Emit_Result{ok = false, error = em.err}
	}
	if !emit_marshal_helpers(&em) || !emit_hoisted_module_consts(&em) || !emit_all_globals(&em) ||
		!emit_all_funcs(&em) || !emit_js_export_directives(&em) || !emit_tests_manifest(&em) {
		err := em.err if em.err != .None else .Output_Capacity_Exceeded
		return Emit_Result{ok = false, error = err}
	}
	if opts.emit_source_map && map_out != nil {
		if !js_str(&em, "//# sourceMappingURL=") || !js_str(&em, em.sm.js_file_name) ||
			!js_str(&em, ".map\n") {
			return Emit_Result{ok = false, error = .Output_Capacity_Exceeded}
		}
		if !sm_finish(&em.sm, map_out) {
			return Emit_Result{ok = false, error = .Output_Capacity_Exceeded}
		}
	}
	if opts.emit_dts && dts_out != nil {
		_ = base.pre_size(dts_out, max(u32(256), u32(len(mod.exports)) * 128))
		if !emit_dts_module(mod, dts_out, scratch_alloc, em.sorted_field_indices) {
			return Emit_Result{ok = false, error = .Output_Capacity_Exceeded}
		}
	}
	if counters != nil {
		counters.emitted_js_bytes += u64(js_out.len_bytes)
		counters.emitted_runtime_helpers += u64(rt_cnt)
		counters.modules_reemitted += 1
	}
	return Emit_Result{
		ok              = true,
		error           = .None,
		runtime_helpers = rt_cnt,
		runtime_bytes   = rt_bytes,
	}
}

emit_js_module :: proc(
	mod: ^core_ir.Core_Module,
	source: string,
	opts: Emit_Options,
	js_out: ^base.Byte_Builder,
	map_out: ^base.Byte_Builder,
	dts_out: ^base.Byte_Builder,
	counters: ^base.Work_Counters,
	scratch_alloc: mem.Allocator,
) -> bool {
	res := emit_js_module_ex(mod, source, opts, js_out, map_out, dts_out, counters, scratch_alloc)
	return res.ok
}
