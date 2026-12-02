package js_backend

import "exp:base"
import "exp:core_ir"

@(private = "file")
next_cps_k :: proc(em: ^Js_Emitter) -> i32 {
	id := i32(em.cps_k_seq)
	em.cps_k_seq += 1
	return id
}

@(private = "file")
js_cps_k_name :: proc(em: ^Js_Emitter, kid: i32) -> bool {
	if kid < 0 {
		return js_str(em, "$k")
	}
	return js_str(em, "$k") && js_u64(em, u64(kid))
}

@(private = "file")
emit_cps_call_k_temp :: proc(em: ^Js_Emitter, kid: i32, val_t: u32) -> bool {
	return js_indent(em) && js_str(em, "return $d < 64 ? ") && js_cps_k_name(em, kid) &&
		js_byte(em, '(') && js_temp_name(em, val_t) &&
		js_str(em, ", $cf, $d + 1) : { $t: 1, cf: $cf, fn: () => ") && js_cps_k_name(em, kid) &&
		js_byte(em, '(') && js_temp_name(em, val_t) && js_str(em, ", $cf, 0) };\n")
}

@(private = "file")
emit_cps_call_k_lit :: proc(em: ^Js_Emitter, kid: i32, lit: string) -> bool {
	return js_indent(em) && js_str(em, "return $d < 64 ? ") && js_cps_k_name(em, kid) &&
		js_byte(em, '(') && js_str(em, lit) &&
		js_str(em, ", $cf, $d + 1) : { $t: 1, cf: $cf, fn: () => ") && js_cps_k_name(em, kid) &&
		js_byte(em, '(') && js_str(em, lit) && js_str(em, ", $cf, 0) };\n")
}

@(private = "file")
local_needs_cps_snap :: proc(em: ^Js_Emitter, loc_idx: u32) -> bool {
	if em.mod.locals[loc_idx].is_cap {
		return false
	}
	np_start := em.cur_fn.params_start + u32(em.cur_fn.params_len) + u32(em.cur_fn.cap_params_len)
	return loc_idx >= np_start || em.local_mutated[loc_idx]
}

@(private = "file")
emit_cps_wrap_k_with_snap :: proc(em: ^Js_Emitter, kid: i32) -> (i32, bool) {
	fn := em.cur_fn
	l_end := fn.locals_start + u32(fn.locals_len)
	cnt: u32 = 0
	for li := fn.locals_start; li < l_end; li += 1 {
		if local_needs_cps_snap(em, li) {
			cnt += 1
		}
	}
	if cnt == 0 {
		return kid, true
	}
	sid := next_cps_k(em)
	if !js_indent(em) || !js_str(em, "const ") {
		return 0, false
	}
	si: u32 = 0
	for li := fn.locals_start; li < l_end; li += 1 {
		if !local_needs_cps_snap(em, li) {
			continue
		}
		if si > 0 && !js_str(em, ", ") {
			return 0, false
		}
		if !js_str(em, "$s") || !js_u64(em, u64(sid)) || !js_byte(em, '_') ||
			!js_u64(em, u64(si)) || !js_str(em, " = ") || !js_local_name(em, core_ir.Local_Id(li)) {
			return 0, false
		}
		si += 1
	}
	if !js_str(em, ";\n") {
		return 0, false
	}
	wk := next_cps_k(em)
	if !js_indent(em) || !js_str(em, "const ") || !js_cps_k_name(em, wk) ||
		!js_str(em, " = ($v, $cf, $d) => { ") {
		return 0, false
	}
	si = 0
	for li := fn.locals_start; li < l_end; li += 1 {
		if !local_needs_cps_snap(em, li) {
			continue
		}
		if !js_local_name(em, core_ir.Local_Id(li)) || !js_str(em, " = $s") ||
			!js_u64(em, u64(sid)) || !js_byte(em, '_') || !js_u64(em, u64(si)) || !js_str(em, "; ") {
			return 0, false
		}
		si += 1
	}
	if !js_str(em, "return ") || !js_cps_k_name(em, kid) || !js_str(em, "($v, $cf, $d); };\n") {
		return 0, false
	}
	return wk, true
}

@(private = "file")
emit_cps_sync_into_temp :: proc(em: ^Js_Emitter, id: base.Core_Id) -> (u32, bool) {
	t := next_temp(em)
	if em.node_simple[u32(id)] {
		ok := js_indent(em) && js_str(em, "const ") && js_temp_name(em, t) &&
			js_str(em, " = ") && emit_simple_expr(em, id) && js_str(em, ";\n")
		return t, ok
	}
	if !js_indent(em) || !js_str(em, "let ") || !js_temp_name(em, t) || !js_str(em, ";\n") {
		return 0, false
	}
	return t, emit_stmt_tree(em, id, Emit_Dest{kind = .Assign_Temp, temp_id = t})
}

@(private = "file")
emit_cps_seq_from :: proc(
	em: ^Js_Emitter,
	base_off: u32,
	count: u32,
	idx: u32,
	cont_id: i32,
	fn_ret_k: i32,
	depth: u32,
) -> bool {
	if count == 0 {
		return emit_cps_call_k_lit(em, cont_id, "undefined")
	}
	for i := idx; i < count; i += 1 {
		ch := base.Core_Id(em.mod.extra[base_off + i])
		if i + 1 == count {
			return emit_cps_node(em, ch, cont_id, fn_ret_k, depth + 1)
		}
		if !em.node_suspends[u32(ch)] {
			if !emit_stmt_tree(em, ch, Emit_Dest{kind = .Discard}) {
				return false
			}
			continue
		}
		ck := next_cps_k(em)
		if !js_indent(em) || !js_str(em, "const ") || !js_cps_k_name(em, ck) ||
			!js_str(em, " = ($_, $cf, $d) => {\n") {
			return false
		}
		em.indent += 1
		if !emit_cps_seq_from(em, base_off, count, i + 1, cont_id, fn_ret_k, depth + 1) {
			return false
		}
		em.indent -= 1
		if !js_indent(em) || !js_str(em, "};\n") {
			return false
		}
		return emit_cps_node(em, ch, ck, fn_ret_k, depth + 1)
	}
	return true
}

@(private = "file")
emit_cps_bind_set :: proc(
	em: ^Js_Emitter,
	id: base.Core_Id,
	cont_id: i32,
	fn_ret_k: i32,
	depth: u32,
) -> bool {
	d := em.mod.data[u32(id)]
	loc := core_ir.Local_Id(d.a)
	rhs := base.Core_Id(d.b)
	vt := next_temp(em)
	ck := next_cps_k(em)
	if !js_indent(em) || !js_str(em, "const ") || !js_cps_k_name(em, ck) || !js_str(em, " = (") ||
		!js_temp_name(em, vt) || !js_str(em, ", $cf, $d) => {\n") {
		return false
	}
	em.indent += 1
	if !js_indent(em) || !js_local_name(em, loc) || !js_str(em, " = ") || !js_temp_name(em, vt) ||
		!js_str(em, ";\n") || !emit_cps_call_k_lit(em, cont_id, "undefined") {
		return false
	}
	em.indent -= 1
	if !js_indent(em) || !js_str(em, "};\n") {
		return false
	}
	return emit_cps_node(em, rhs, ck, fn_ret_k, depth + 1)
}

@(private = "file")
emit_cps_if_branches :: proc(
	em: ^Js_Emitter,
	cond_t: u32,
	then_id: base.Core_Id,
	else_id: base.Core_Id,
	cont_id: i32,
	fn_ret_k: i32,
	depth: u32,
) -> bool {
	if !js_indent(em) || !js_str(em, "if (") || !js_temp_name(em, cond_t) || !js_str(em, ") {\n") {
		return false
	}
	em.indent += 1
	if !emit_cps_node(em, then_id, cont_id, fn_ret_k, depth + 1) {
		return false
	}
	em.indent -= 1
	if !js_indent(em) || !js_str(em, "} else {\n") {
		return false
	}
	em.indent += 1
	if else_id != base.INVALID_CORE {
		if !emit_cps_node(em, else_id, cont_id, fn_ret_k, depth + 1) {
			return false
		}
	} else if !emit_cps_call_k_lit(em, cont_id, "undefined") {
		return false
	}
	em.indent -= 1
	return js_indent(em) && js_str(em, "}\n")
}

@(private = "file")
emit_cps_if :: proc(
	em: ^Js_Emitter,
	id: base.Core_Id,
	cont_id: i32,
	fn_ret_k: i32,
	depth: u32,
) -> bool {
	d := em.mod.data[u32(id)]
	cond_id := base.Core_Id(em.mod.extra[d.a])
	then_id := base.Core_Id(em.mod.extra[d.a + 1])
	else_id := base.Core_Id(em.mod.extra[d.a + 2])
	if !em.node_suspends[u32(cond_id)] {
		ct, ok := emit_cps_sync_into_temp(em, cond_id)
		if !ok {
			return false
		}
		return emit_cps_if_branches(em, ct, then_id, else_id, cont_id, fn_ret_k, depth)
	}
	ct := next_temp(em)
	ck := next_cps_k(em)
	if !js_indent(em) || !js_str(em, "const ") || !js_cps_k_name(em, ck) || !js_str(em, " = (") ||
		!js_temp_name(em, ct) || !js_str(em, ", $cf, $d) => {\n") {
		return false
	}
	em.indent += 1
	if !emit_cps_if_branches(em, ct, then_id, else_id, cont_id, fn_ret_k, depth + 1) {
		return false
	}
	em.indent -= 1
	if !js_indent(em) || !js_str(em, "};\n") {
		return false
	}
	return emit_cps_node(em, cond_id, ck, fn_ret_k, depth + 1)
}

@(private = "file")
emit_cps_short_circuit :: proc(
	em: ^Js_Emitter,
	id: base.Core_Id,
	cont_id: i32,
	fn_ret_k: i32,
	depth: u32,
) -> bool {
	d := em.mod.data[u32(id)]
	lhs := base.Core_Id(em.mod.extra[d.a])
	rhs := base.Core_Id(em.mod.extra[d.a + 1])
	is_and := core_ir.Core_Bin_Op(d.b) == .And_Bool
	lt := next_temp(em)
	ck := next_cps_k(em)
	if !js_indent(em) || !js_str(em, "const ") || !js_cps_k_name(em, ck) || !js_str(em, " = (") ||
		!js_temp_name(em, lt) || !js_str(em, ", $cf, $d) => {\n") {
		return false
	}
	em.indent += 1
	if !js_indent(em) || !js_str(em, "if (") || !js_temp_name(em, lt) || !js_str(em, ") {\n") {
		return false
	}
	em.indent += 1
	if is_and {
		if !emit_cps_node(em, rhs, cont_id, fn_ret_k, depth + 1) {
			return false
		}
	} else if !emit_cps_call_k_lit(em, cont_id, "true") {
		return false
	}
	em.indent -= 1
	if !js_indent(em) || !js_str(em, "} else {\n") {
		return false
	}
	em.indent += 1
	if is_and {
		if !emit_cps_call_k_lit(em, cont_id, "false") {
			return false
		}
	} else if !emit_cps_node(em, rhs, cont_id, fn_ret_k, depth + 1) {
		return false
	}
	em.indent -= 1
	if !js_indent(em) || !js_str(em, "}\n") {
		return false
	}
	em.indent -= 1
	if !js_indent(em) || !js_str(em, "};\n") {
		return false
	}
	return emit_cps_node(em, lhs, ck, fn_ret_k, depth + 1)
}

@(private = "file")
emit_cps_switch_case_val :: proc(
	em: ^Js_Emitter,
	op: core_ir.Core_Op,
	base_p: u32,
) -> bool {
	mod := em.mod
	if op == .Switch_Tag {
		return js_u64(em, u64(mod.extra[base_p]))
	}
	if op == .Switch_Int {
		return js_int_norm_const(em, mod.int_pool[mod.extra[base_p]])
	}
	off := mod.extra[base_p]
	slen := mod.extra[base_p + 1]
	return js_quoted_str(em, string(mod.str_pool[off : off + slen]))
}

@(private = "file")
emit_cps_switch_body :: proc(
	em: ^Js_Emitter,
	id: base.Core_Id,
	st: u32,
	cont_id: i32,
	fn_ret_k: i32,
	depth: u32,
) -> bool {
	mod := em.mod
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	scrut := base.Core_Id(mod.extra[d.a])
	def_id := base.Core_Id(mod.extra[d.a + 1])
	if !js_indent(em) || !js_str(em, "switch (") || !js_temp_name(em, st) {
		return false
	}
	if op == .Switch_Tag {
		td := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[u32(scrut)]))]
		layout, _ := get_variant_layout(mod, td)
		if layout != .Enum_Int && !js_str(em, ".$tag") {
			return false
		}
	}
	if !js_str(em, ") {\n") {
		return false
	}
	em.indent += 1
	stride: u32 = 3 if op == .Switch_Str else 2
	for i := u32(0); i < d.b; i += 1 {
		base_p := d.a + 2 + i * stride
		arm := base.Core_Id(mod.extra[base_p + stride - 1])
		if !js_indent(em) || !js_str(em, "case ") || !emit_cps_switch_case_val(em, op, base_p) ||
			!js_str(em, ": {\n") {
			return false
		}
		em.indent += 1
		if !emit_cps_node(em, arm, cont_id, fn_ret_k, depth + 1) {
			return false
		}
		em.indent -= 1
		if !js_indent(em) || !js_str(em, "}\n") {
			return false
		}
	}
	if !js_indent(em) || !js_str(em, "default: {\n") {
		return false
	}
	em.indent += 1
	if def_id != base.INVALID_CORE {
		if !emit_cps_node(em, def_id, cont_id, fn_ret_k, depth + 1) {
			return false
		}
	} else if !emit_cps_call_k_lit(em, cont_id, "undefined") {
		return false
	}
	em.indent -= 1
	if !js_indent(em) || !js_str(em, "}\n") {
		return false
	}
	em.indent -= 1
	return js_indent(em) && js_str(em, "}\n")
}

@(private = "file")
emit_cps_switch :: proc(
	em: ^Js_Emitter,
	id: base.Core_Id,
	cont_id: i32,
	fn_ret_k: i32,
	depth: u32,
) -> bool {
	d := em.mod.data[u32(id)]
	scrut := base.Core_Id(em.mod.extra[d.a])
	if !em.node_suspends[u32(scrut)] {
		st, ok := emit_cps_sync_into_temp(em, scrut)
		if !ok {
			return false
		}
		return emit_cps_switch_body(em, id, st, cont_id, fn_ret_k, depth)
	}
	st := next_temp(em)
	ck := next_cps_k(em)
	if !js_indent(em) || !js_str(em, "const ") || !js_cps_k_name(em, ck) || !js_str(em, " = (") ||
		!js_temp_name(em, st) || !js_str(em, ", $cf, $d) => {\n") {
		return false
	}
	em.indent += 1
	if !emit_cps_switch_body(em, id, st, cont_id, fn_ret_k, depth + 1) {
		return false
	}
	em.indent -= 1
	if !js_indent(em) || !js_str(em, "};\n") {
		return false
	}
	return emit_cps_node(em, scrut, ck, fn_ret_k, depth + 1)
}

@(private = "file")
emit_cps_cf_pop_k :: proc(
	em: ^Js_Emitter,
	target_k: i32,
	has_tf: bool,
	tf: u32,
	tp: u32,
) -> (i32, bool) {
	wk := next_cps_k(em)
	if !js_indent(em) || !js_str(em, "const ") || !js_cps_k_name(em, wk) ||
		!js_str(em, " = ($v, $c2, $d2) => { $cfC = ") || !js_temp_name(em, tp) || !js_str(em, "; ") {
		return 0, false
	}
	if has_tf && (!js_temp_name(em, tf) || !js_str(em, "(); ")) {
		return 0, false
	}
	ok := js_str(em, "return $d2 < 64 ? ") && js_cps_k_name(em, target_k) &&
		js_str(em, "($v, ") && js_temp_name(em, tp) &&
		js_str(em, ", $d2 + 1) : { $t: 1, cf: ") && js_temp_name(em, tp) &&
		js_str(em, ", fn: () => ") && js_cps_k_name(em, target_k) && js_str(em, "($v, ") &&
		js_temp_name(em, tp) && js_str(em, ", 0) }; };\n")
	return wk, ok
}

@(private = "file")
emit_cps_try_finally :: proc(
	em: ^Js_Emitter,
	id: base.Core_Id,
	cont_id: i32,
	fn_ret_k: i32,
	depth: u32,
) -> bool {
	d := em.mod.data[u32(id)]
	tp := next_temp(em)
	tf := next_temp(em)
	if !js_indent(em) || !js_str(em, "const ") || !js_temp_name(em, tp) || !js_str(em, " = $cf;\n") ||
		!js_indent(em) || !js_str(em, "const ") || !js_temp_name(em, tf) || !js_str(em, " = () => {\n") {
		return false
	}
	em.indent += 1
	if !emit_stmt_tree(em, base.Core_Id(d.b), Emit_Dest{kind = .Discard}) {
		return false
	}
	em.indent -= 1
	if !js_indent(em) || !js_str(em, "};\n") || !js_indent(em) ||
		!js_str(em, "$cfC = $cf = { fn: ") ||
		!js_temp_name(em, tf) || !js_str(em, ", prev: ") || !js_temp_name(em, tp) ||
		!js_str(em, " };\n") {
		return false
	}
	ktf, ok0 := emit_cps_cf_pop_k(em, cont_id, true, tf, tp)
	if !ok0 {
		return false
	}
	ret_k := ktf
	if fn_ret_k != cont_id {
		rk, ok1 := emit_cps_cf_pop_k(em, fn_ret_k, true, tf, tp)
		if !ok1 {
			return false
		}
		ret_k = rk
	}
	saved_bk := em.cps_break_k
	saved_ck := em.cps_cont_k
	defer {
		em.cps_break_k = saved_bk
		em.cps_cont_k = saved_ck
	}
	if saved_bk >= 0 {
		bk, ok2 := emit_cps_cf_pop_k(em, saved_bk, true, tf, tp)
		if !ok2 {
			return false
		}
		em.cps_break_k = bk
	}
	if saved_ck >= 0 {
		ck, ok3 := emit_cps_cf_pop_k(em, saved_ck, true, tf, tp)
		if !ok3 {
			return false
		}
		em.cps_cont_k = ck
	}
	return emit_cps_node(em, base.Core_Id(d.a), ktf, ret_k, depth + 1)
}

@(private = "file")
emit_cps_coll_to_arr :: proc(
	em: ^Js_Emitter,
	coll_id: base.Core_Id,
	coll_t: u32,
	arr_t: u32,
) -> bool {
	mod := em.mod
	ck := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[u32(coll_id)]))].kind
	if !js_indent(em) || !js_str(em, "const ") || !js_temp_name(em, arr_t) || !js_str(em, " = ") {
		return false
	}
	if ck == .List || ck == .Bytes {
		return js_temp_name(em, coll_t) && js_str(em, ";\n")
	}
	if ck == .String {
		return js_str(em, "Array.from(") && js_temp_name(em, coll_t) && js_str(em, ");\n")
	}
	if ck == .Vector {
		return js_str(em, "$vL(") && js_temp_name(em, coll_t) && js_str(em, ");\n")
	}
	if ck == .Map {
		return js_str(em, "$mE(") && js_temp_name(em, coll_t) && js_str(em, ");\n")
	}
	return js_str(em, "Array.from($iter(") && js_temp_name(em, coll_t) && js_str(em, "));\n")
}

@(private = "file")
emit_cps_loop_body_scoped :: proc(
	em: ^Js_Emitter,
	body_id: base.Core_Id,
	step_k: i32,
	break_k: i32,
	fn_ret_k: i32,
	depth: u32,
) -> bool {
	saved_bk := em.cps_break_k
	saved_ck := em.cps_cont_k
	em.cps_break_k = break_k
	em.cps_cont_k = step_k
	ok := emit_cps_node(em, body_id, step_k, fn_ret_k, depth + 1)
	em.cps_break_k = saved_bk
	em.cps_cont_k = saved_ck
	return ok
}

@(private = "file")
emit_cps_for_each_channel :: proc(
	em: ^Js_Emitter,
	loc: core_ir.Local_Id,
	coll_t: u32,
	body_id: base.Core_Id,
	cont_id: i32,
	fn_ret_k: i32,
	depth: u32,
) -> bool {
	lp_id := next_cps_k(em)
	recv_k := next_cps_k(em)
	msg_t := next_temp(em)
	step_k := next_cps_k(em)
	if !js_indent(em) || !js_str(em, "const $lp") || !js_u64(em, u64(lp_id)) ||
		!js_str(em, " = ($cf, $d) => {\n") {
		return false
	}
	em.indent += 1
	if !js_indent(em) || !js_str(em, "const ") || !js_cps_k_name(em, recv_k) ||
		!js_str(em, " = (") || !js_temp_name(em, msg_t) || !js_str(em, ", $cf, $d) => {\n") {
		return false
	}
	em.indent += 1
	if !js_indent(em) || !js_str(em, "if (") || !js_temp_name(em, msg_t) ||
		!js_str(em, " === undefined) {\n") {
		return false
	}
	em.indent += 1
	if !emit_cps_call_k_lit(em, cont_id, "undefined") {
		return false
	}
	em.indent -= 1
	if !js_indent(em) || !js_str(em, "}\n") || !js_indent(em) || !js_local_name(em, loc) ||
		!js_str(em, " = $val(") || !js_temp_name(em, msg_t) || !js_str(em, ");\n") ||
		!js_indent(em) || !js_str(em, "const ") || !js_cps_k_name(em, step_k) ||
		!js_str(em, " = ($_, $cf, $d) => $d < 64 ? $lp") || !js_u64(em, u64(lp_id)) ||
		!js_str(em, "($cf, $d + 1) : { $t: 1, cf: $cf, fn: () => $lp") ||
		!js_u64(em, u64(lp_id)) || !js_str(em, "($cf, 0) };\n") {
		return false
	}
	if !emit_cps_loop_body_scoped(em, body_id, step_k, cont_id, fn_ret_k, depth) {
		return false
	}
	em.indent -= 1
	if !js_indent(em) || !js_str(em, "};\n") || !js_indent(em) ||
		!js_str(em, "return { $t: 2, cf: $cf, p: $cTk($fiber, ") || !js_temp_name(em, coll_t) ||
		!js_str(em, "), cm: $cCm, k: ") || !js_cps_k_name(em, recv_k) || !js_str(em, " };\n") {
		return false
	}
	em.indent -= 1
	return js_indent(em) && js_str(em, "};\n") && js_indent(em) && js_str(em, "return $lp") &&
		js_u64(em, u64(lp_id)) && js_str(em, "($cf, 0);\n")
}

@(private = "file")
emit_cps_for_each_loop :: proc(
	em: ^Js_Emitter,
	loc: core_ir.Local_Id,
	coll_id: base.Core_Id,
	coll_t: u32,
	body_id: base.Core_Id,
	cont_id: i32,
	fn_ret_k: i32,
	depth: u32,
) -> bool {
	ct := unwrap_distinct_type(em.mod, em.mod.types[u32(coll_id)])
	if em.mod.types_table[u32(ct)].kind == .Channel {
		return emit_cps_for_each_channel(em, loc, coll_t, body_id, cont_id, fn_ret_k, depth)
	}
	arr_t := next_temp(em)
	if !emit_cps_coll_to_arr(em, coll_id, coll_t, arr_t) {
		return false
	}
	lp_id := next_cps_k(em)
	idx_t := next_temp(em)
	step_k := next_cps_k(em)
	if !js_indent(em) || !js_str(em, "const $lp") || !js_u64(em, u64(lp_id)) ||
		!js_str(em, " = (") || !js_temp_name(em, idx_t) || !js_str(em, ", $cf, $d) => {\n") {
		return false
	}
	em.indent += 1
	if !js_indent(em) || !js_str(em, "if (") || !js_temp_name(em, idx_t) || !js_str(em, " >= ") ||
		!js_temp_name(em, arr_t) || !js_str(em, ".length) {\n") {
		return false
	}
	em.indent += 1
	if !emit_cps_call_k_lit(em, cont_id, "undefined") {
		return false
	}
	em.indent -= 1
	if !js_indent(em) || !js_str(em, "}\n") || !js_indent(em) || !js_local_name(em, loc) ||
		!js_str(em, " = ") || !js_temp_name(em, arr_t) || !js_byte(em, '[') ||
		!js_temp_name(em, idx_t) || !js_str(em, "];\n") || !js_indent(em) || !js_str(em, "const ") ||
		!js_cps_k_name(em, step_k) || !js_str(em, " = ($_, $cf, $d) => $d < 64 ? $lp") ||
		!js_u64(em, u64(lp_id)) || !js_byte(em, '(') || !js_temp_name(em, idx_t) ||
		!js_str(em, " + 1, $cf, $d + 1) : { $t: 1, cf: $cf, fn: () => $lp") ||
		!js_u64(em, u64(lp_id)) || !js_byte(em, '(') || !js_temp_name(em, idx_t) ||
		!js_str(em, " + 1, $cf, 0) };\n") {
		return false
	}
	if !emit_cps_loop_body_scoped(em, body_id, step_k, cont_id, fn_ret_k, depth) {
		return false
	}
	em.indent -= 1
	return js_indent(em) && js_str(em, "};\n") && js_indent(em) && js_str(em, "return $lp") &&
		js_u64(em, u64(lp_id)) && js_str(em, "(0, $cf, $d + 1);\n")
}

@(private = "file")
emit_cps_for_range :: proc(
	em: ^Js_Emitter,
	id: base.Core_Id,
	cont_id: i32,
	fn_ret_k: i32,
	depth: u32,
) -> bool {
	mod := em.mod
	d := mod.data[u32(id)]
	loc := core_ir.Local_Id(mod.extra[d.a])
	st_id := base.Core_Id(mod.extra[d.a + 1])
	en_id := base.Core_Id(mod.extra[d.a + 2])
	body_id := base.Core_Id(mod.extra[d.a + 3])
	st_t, ok1 := emit_cps_sync_into_temp(em, st_id)
	en_t, ok2 := emit_cps_sync_into_temp(em, en_id)
	if !ok1 || !ok2 {
		return false
	}
	rs := get_node_range(em, st_id)
	re := get_node_range(em, en_id)
	safe := core_ir.is_range_safe_int53(rs) && core_ir.is_range_safe_int53(re) &&
		(d.b == 0 || re.max_i64 < core_ir.SAFE_INT53_MAX)
	cmp_op := " > " if d.b != 0 else " >= "
	lp_id := next_cps_k(em)
	cur_t := next_temp(em)
	step_k := next_cps_k(em)
	if !js_indent(em) || !js_str(em, "const $lp") || !js_u64(em, u64(lp_id)) || !js_str(em, " = (") ||
		!js_temp_name(em, cur_t) || !js_str(em, ", $cf, $d) => {\n") {
		return false
	}
	em.indent += 1
	if !js_indent(em) || !js_str(em, "if (") || !js_temp_name(em, cur_t) || !js_str(em, cmp_op) ||
		!js_temp_name(em, en_t) || !js_str(em, ") {\n") {
		return false
	}
	em.indent += 1
	if !emit_cps_call_k_lit(em, cont_id, "undefined") {
		return false
	}
	em.indent -= 1
	nxt_t := next_temp(em)
	if !js_indent(em) || !js_str(em, "}\n") || !js_indent(em) || !js_local_name(em, loc) ||
		!js_str(em, " = ") || !js_temp_name(em, cur_t) || !js_str(em, ";\n") || !js_indent(em) ||
		!js_str(em, "const ") || !js_temp_name(em, nxt_t) || !js_str(em, " = ") {
		return false
	}
	inc_ok := (js_temp_name(em, cur_t) && js_str(em, " + 1;\n")) if safe else
		(js_str(em, "$inc64(") && js_temp_name(em, cur_t) && js_str(em, ");\n"))
	if !inc_ok || !js_indent(em) || !js_str(em, "const ") || !js_cps_k_name(em, step_k) ||
		!js_str(em, " = ($_, $cf, $d) => $d < 64 ? $lp") || !js_u64(em, u64(lp_id)) ||
		!js_byte(em, '(') || !js_temp_name(em, nxt_t) ||
		!js_str(em, ", $cf, $d + 1) : { $t: 1, cf: $cf, fn: () => $lp") || !js_u64(em, u64(lp_id)) ||
		!js_byte(em, '(') || !js_temp_name(em, nxt_t) || !js_str(em, ", $cf, 0) };\n") {
		return false
	}
	if !emit_cps_loop_body_scoped(em, body_id, step_k, cont_id, fn_ret_k, depth) {
		return false
	}
	em.indent -= 1
	return js_indent(em) && js_str(em, "};\n") && js_indent(em) && js_str(em, "return $lp") &&
		js_u64(em, u64(lp_id)) && js_byte(em, '(') && js_temp_name(em, st_t) &&
		js_str(em, ", $cf, $d + 1);\n")
}

@(private = "file")
emit_cps_while_or_inf :: proc(
	em: ^Js_Emitter,
	id: base.Core_Id,
	cont_id: i32,
	fn_ret_k: i32,
	depth: u32,
) -> bool {
	op := em.mod.ops[u32(id)]
	d := em.mod.data[u32(id)]
	lp_k := next_cps_k(em)
	if !js_indent(em) || !js_str(em, "const ") || !js_cps_k_name(em, lp_k) ||
		!js_str(em, " = ($_, $cf, $d) => {\n") {
		return false
	}
	em.indent += 1
	saved_bk := em.cps_break_k
	saved_ck := em.cps_cont_k
	em.cps_break_k = cont_id
	em.cps_cont_k = lp_k
	ok: bool
	if op == .Loop_Infinite {
		ok = emit_cps_node(em, base.Core_Id(d.a), lp_k, fn_ret_k, depth + 1)
	} else {
		cond_id := base.Core_Id(d.a)
		body_id := base.Core_Id(d.b)
		ct := next_temp(em)
		ck := next_cps_k(em)
		ok = js_indent(em) && js_str(em, "const ") && js_cps_k_name(em, ck) && js_str(em, " = (") &&
			js_temp_name(em, ct) && js_str(em, ", $cf, $d) => {\n")
		if ok {
			em.indent += 1
			ok = js_indent(em) && js_str(em, "if (!") && js_temp_name(em, ct) && js_str(em, ") {\n")
			if ok {
				em.indent += 1
				ok = emit_cps_call_k_lit(em, cont_id, "undefined")
				em.indent -= 1
			}
			if ok {
				ok = js_indent(em) && js_str(em, "}\n") &&
					emit_cps_node(em, body_id, lp_k, fn_ret_k, depth + 1)
			}
			em.indent -= 1
			ok = ok && js_indent(em) && js_str(em, "};\n") &&
				emit_cps_node(em, cond_id, ck, fn_ret_k, depth + 1)
		}
	}
	em.cps_break_k = saved_bk
	em.cps_cont_k = saved_ck
	if !ok {
		return false
	}
	em.indent -= 1
	return js_indent(em) && js_str(em, "};\n") && emit_cps_call_k_lit(em, lp_k, "undefined")
}

@(private = "file")
emit_cps_loops :: proc(
	em: ^Js_Emitter,
	id: base.Core_Id,
	cont_id: i32,
	fn_ret_k: i32,
	depth: u32,
) -> bool {
	op := em.mod.ops[u32(id)]
	d := em.mod.data[u32(id)]
	if op == .Loop_For_Each {
		loc := core_ir.Local_Id(em.mod.extra[d.a])
		coll_id := base.Core_Id(em.mod.extra[d.a + 1])
		body_id := base.Core_Id(em.mod.extra[d.a + 2])
		if !em.node_suspends[u32(coll_id)] {
			ct, ok := emit_cps_sync_into_temp(em, coll_id)
			if !ok {
				return false
			}
			return emit_cps_for_each_loop(em, loc, coll_id, ct, body_id, cont_id, fn_ret_k, depth)
		}
		ct := next_temp(em)
		ck := next_cps_k(em)
		if !js_indent(em) || !js_str(em, "const ") || !js_cps_k_name(em, ck) ||
			!js_str(em, " = (") || !js_temp_name(em, ct) || !js_str(em, ", $cf, $d) => {\n") {
			return false
		}
		em.indent += 1
		if !emit_cps_for_each_loop(em, loc, coll_id, ct, body_id, cont_id, fn_ret_k, depth + 1) {
			return false
		}
		em.indent -= 1
		if !js_indent(em) || !js_str(em, "};\n") {
			return false
		}
		return emit_cps_node(em, coll_id, ck, fn_ret_k, depth + 1)
	}
	if op == .Loop_For_Range {
		return emit_cps_for_range(em, id, cont_id, fn_ret_k, depth)
	}
	return emit_cps_while_or_inf(em, id, cont_id, fn_ret_k, depth)
}

@(private = "file")
emit_cps_fail_clause_call :: proc(
	em: ^Js_Emitter,
	fail_cap: core_ir.Local_Id,
	ci: u32,
	cls_fn: core_ir.Core_Func,
	wrap_union: bool,
	ek_t: u32,
	ev_t: u32,
	cont_id: i32,
	tp: u32,
) -> bool {
	clr := "$fiber.errK = 0; $fiber.errV = undefined; " if is_cur_fn_async(em) else
		"$err.k = 0; $err.v = undefined; "
	if !js_str(em, clr) {
		return false
	}
	cabi := effective_fn_abi(em, cls_fn)
	is_as := cabi == .Async || cabi == .Async_Fail || cabi == .Async_Cps
	is_cps := cabi == .Cps || cabi == .Async_Cps
	skip := int(u32(fail_cap)) < len(em.local_hdl_skip_bind) && em.local_hdl_skip_bind[u32(fail_cap)]
	if is_cps {
		if !js_str(em, "return ") {
			return false
		}
	} else if is_as {
		if !js_str(em, "return { $t: 2, cf: ") || !js_temp_name(em, tp) || !js_str(em, ", p: ") {
			return false
		}
	} else if !js_str(em, "const $r = ") {
		return false
	}
	if skip {
		if !js_fn_name(em, cls_fn.id) || !js_byte(em, '(') {
			return false
		}
	} else if !js_local_name(em, fail_cap) || !js_str(em, ".cl") || !js_u64(em, u64(ci)) ||
		!js_byte(em, '(') {
		return false
	}
	if is_as && !js_str(em, "$fiber, ") {
		return false
	}
	if wrap_union {
		if !js_str(em, "{ $etag: ") || !js_temp_name(em, ek_t) || !js_str(em, ", $ev: ") ||
			!js_temp_name(em, ev_t) || !js_str(em, " }") {
			return false
		}
	} else if !js_temp_name(em, ev_t) {
		return false
	}
	if is_cps {
		return js_str(em, ", ") && js_cps_k_name(em, cont_id) && js_str(em, ", ") &&
			js_temp_name(em, tp) && js_str(em, ", 0); }\n")
	}
	if is_as {
		return js_str(em, "), k: ") && js_cps_k_name(em, cont_id) && js_str(em, " }; }\n")
	}
	if !js_str(em, "); ") {
		return false
	}
	if cabi == .Fail {
		if !js_str(em, "if ($r === $FAIL) return $failCps(") || !js_temp_name(em, tp) ||
			!js_str(em, "); ") {
			return false
		}
	}
	return js_str(em, "return ") && js_cps_k_name(em, cont_id) && js_str(em, "($r, ") &&
		js_temp_name(em, tp) && js_str(em, ", 0); }\n")
}

@(private = "file")
emit_cps_fail_pass :: proc(
	em: ^Js_Emitter,
	fail_cap: core_ir.Local_Id,
	hdl: core_ir.Core_Handler_Desc,
	ek_t: u32,
	ev_t: u32,
	cont_id: i32,
	tp: u32,
	ca_pass: bool,
	emitted_any: ^bool,
	emitted_uncond: ^bool,
) -> bool {
	mod := em.mod
	for ci := u32(0); ci < u32(hdl.clauses_len); ci += 1 {
		if emitted_uncond^ {
			break
		}
		cls := mod.handler_clauses[hdl.clauses_start + ci]
		cls_fn := mod.funcs[u32(cls.clause_fn)]
		p0_ty := mod.locals[cls_fn.params_start].type_id if cls_fn.params_len > 0 else base.INVALID_TYPE
		real_ty := unwrap_distinct_type(mod, p0_ty)
		td := core_ir.Core_Type_Desc{kind = .Poly_Var}
		if u32(real_ty) > 0 {
			td = mod.types_table[u32(real_ty)]
		}
		is_ca := cls.op_index == 0xffff || td.kind == .Error_Union || td.kind == .Poly_Var ||
			p0_ty == base.INVALID_TYPE
		if is_ca != ca_pass {
			continue
		}
		uncond := ca_pass &&
			(td.kind == .Error_Union || td.kind == .Poly_Var || p0_ty == base.INVALID_TYPE)
		if !js_indent(em) {
			return false
		}
		if emitted_any^ && !js_str(em, "else ") {
			return false
		}
		if !uncond {
			if !js_str(em, "if (") {
				return false
			}
			_, ok := emit_fail_clause_cond(em, cls, p0_ty, td, ek_t, ev_t, ca_pass)
			if !ok || !js_str(em, ") ") {
				return false
			}
		} else {
			emitted_uncond^ = true
		}
		emitted_any^ = true
		if !js_str(em, "{ ") || !emit_cps_fail_clause_call(
			em, fail_cap, ci, cls_fn, td.kind == .Error_Union, ek_t, ev_t, cont_id, tp,
		) {
			return false
		}
	}
	return true
}

@(private = "file")
emit_cps_fail_catch_frame :: proc(
	em: ^Js_Emitter,
	fail_cap: core_ir.Local_Id,
	fail_hid: base.Handler_Id,
	has_fail_bind: bool,
	cont_id: i32,
) -> (u32, bool) {
	tp := next_temp(em)
	fc := next_temp(em)
	if !js_indent(em) || !js_str(em, "const ") || !js_temp_name(em, tp) || !js_str(em, " = $cf;\n") ||
		!js_indent(em) || !js_str(em, "const ") || !js_temp_name(em, fc) || !js_str(em, " = () => {\n") {
		return 0, false
	}
	em.indent += 1
	as_mode := is_cur_fn_async(em)
	if as_mode {
		if !js_indent(em) || !js_str(em, "if ($fiber.errK === $CANCEL) return $failCps(") ||
			!js_temp_name(em, tp) || !js_str(em, ");\n") {
			return 0, false
		}
	}
	if !has_fail_bind {
		clr := "$fiber.errK = 0; $fiber.errV = undefined;\n" if as_mode else
			"$err.k = 0; $err.v = undefined;\n"
		if !js_indent(em) || !js_str(em, clr) || !js_indent(em) || !js_str(em, "return ") ||
			!js_cps_k_name(em, cont_id) || !js_str(em, "(undefined, ") || !js_temp_name(em, tp) ||
			!js_str(em, ", 0);\n") {
			return 0, false
		}
	} else {
		ek_t := next_temp(em)
		ev_t := next_temp(em)
		ek_src := " = $fiber.errK, " if as_mode else " = $err.k, "
		ev_src := " = $fiber.errV;\n" if as_mode else " = $err.v;\n"
		if !js_indent(em) || !js_str(em, "const ") || !js_temp_name(em, ek_t) || !js_str(em, ek_src) ||
			!js_temp_name(em, ev_t) || !js_str(em, ev_src) {
			return 0, false
		}
		hdl := em.mod.handlers[u32(fail_hid)]
		emitted_any, emitted_uncond := false, false
		if !emit_cps_fail_pass(
			em, fail_cap, hdl, ek_t, ev_t, cont_id, tp, false, &emitted_any, &emitted_uncond,
		) || !emit_cps_fail_pass(
			em, fail_cap, hdl, ek_t, ev_t, cont_id, tp, true, &emitted_any, &emitted_uncond,
		) {
			return 0, false
		}
		if !emitted_uncond {
			if !js_indent(em) || !js_str(em, "return $failCps(") || !js_temp_name(em, tp) ||
				!js_str(em, ");\n") {
				return 0, false
			}
		}
	}
	em.indent -= 1
	ok := js_indent(em) && js_str(em, "};\n") && js_indent(em) && js_str(em, "$cfC = $cf = { fc: ") &&
		js_temp_name(em, fc) && js_str(em, ", prev: ") && js_temp_name(em, tp) && js_str(em, " };\n")
	return tp, ok
}

@(private = "file")
emit_cps_handle_body_with_fail :: proc(
	em: ^Js_Emitter,
	body_id: base.Core_Id,
	fail_cap: core_ir.Local_Id,
	fail_hid: base.Handler_Id,
	has_fail_bind: bool,
	cont_id: i32,
	body_k: i32,
	fn_ret_k: i32,
	depth: u32,
) -> bool {
	tp, fc_ok := emit_cps_fail_catch_frame(em, fail_cap, fail_hid, has_fail_bind, cont_id)
	if !fc_ok {
		return false
	}
	pop_k, ok0 := emit_cps_cf_pop_k(em, body_k, false, 0, tp)
	if !ok0 {
		return false
	}
	pop_ret := pop_k
	if fn_ret_k != body_k {
		rk, ok1 := emit_cps_cf_pop_k(em, fn_ret_k, false, 0, tp)
		if !ok1 {
			return false
		}
		pop_ret = rk
	}
	saved_bk, saved_ck := em.cps_break_k, em.cps_cont_k
	defer {
		em.cps_break_k = saved_bk
		em.cps_cont_k = saved_ck
	}
	if saved_bk >= 0 {
		bk, ok2 := emit_cps_cf_pop_k(em, saved_bk, false, 0, tp)
		if !ok2 {
			return false
		}
		em.cps_break_k = bk
	}
	if saved_ck >= 0 {
		ck, ok3 := emit_cps_cf_pop_k(em, saved_ck, false, 0, tp)
		if !ok3 {
			return false
		}
		em.cps_cont_k = ck
	}
	return emit_cps_node(em, body_id, pop_k, pop_ret, depth + 1)
}

@(private = "file")
emit_cps_handle_scope :: proc(
	em: ^Js_Emitter,
	id: base.Core_Id,
	cont_id: i32,
	fn_ret_k: i32,
	depth: u32,
) -> bool {
	mod := em.mod
	d := mod.data[u32(id)]
	body_id := base.Core_Id(mod.extra[d.a])
	bc := mod.extra[d.a + 1]
	ret_fn := base.Func_Id(mod.extra[d.a + 2 + bc * 2])
	ret_cap, has_ret_cap := find_ret_fn_cap_loc(mod, d, bc, ret_fn)
	shape := core_ir.Handler_Shape(d.b)
	is_ctrl := shape == .One_Shot_Control || shape == .Multi_Shot_Control
	fail_cap, fail_hid, has_fail_bind := find_fail_binding_in_handle_scope(mod, d, bc)
	catches_fail := !is_ctrl && (has_fail_bind || (shape == .Service &&
		(.Fail in mod.eff_flags[u32(body_id)]) && !(.Fail in mod.eff_flags[u32(id)])))
	saved_pt := em.active_ctrl_prompt_t
	pt: u32 = 0
	if is_ctrl {
		pt = next_temp(em)
		em.active_ctrl_prompt_t = pt + 1
		if !js_indent(em) || !js_str(em, "const ") || !js_temp_name(em, pt) ||
			!js_str(em, " = { k: ") || !js_cps_k_name(em, cont_id) || !js_str(em, ", cf: $cf };\n") {
			return false
		}
	}
	for i := u32(0); i < bc; i += 1 {
		cap_loc := core_ir.Local_Id(mod.extra[d.a + 2 + i * 2])
		if int(u32(cap_loc)) < len(em.local_hdl_skip_bind) && em.local_hdl_skip_bind[u32(cap_loc)] {
			continue
		}
		hdl_expr := base.Core_Id(mod.extra[d.a + 2 + i * 2 + 1])
		if !emit_stmt_tree(em, hdl_expr, Emit_Dest{kind = .Assign_Local, local_id = cap_loc}) {
			em.active_ctrl_prompt_t = saved_pt
			return false
		}
	}
	em.active_ctrl_prompt_t = saved_pt
	if is_ctrl {
		kbt := next_cps_k(em)
		if !emit_cps_ret_fn_k(em, false, kbt, true, pt, 0, ret_fn, has_ret_cap, ret_cap) {
			return false
		}
		return emit_cps_node(em, body_id, kbt, fn_ret_k, depth + 1)
	}
	body_k := cont_id
	if ret_fn != base.INVALID_FUNC {
		body_k = next_cps_k(em)
		if !emit_cps_ret_fn_k(em, false, body_k, false, 0, cont_id, ret_fn, has_ret_cap, ret_cap) {
			return false
		}
	}
	if catches_fail {
		return emit_cps_handle_body_with_fail(
			em, body_id, fail_cap, fail_hid, has_fail_bind, cont_id, body_k, fn_ret_k, depth,
		)
	}
	return emit_cps_node(em, body_id, body_k, fn_ret_k, depth + 1)
}

@(private = "file")
emit_ret_k_forward :: proc(
	em: ^Js_Emitter,
	has_prompt: bool,
	pt: u32,
	cont_id: i32,
	val_s: string,
) -> bool {
	if has_prompt {
		return js_temp_name(em, pt) && js_str(em, ".k(") && js_str(em, val_s) &&
			js_str(em, ", $cf0, $d0)")
	}
	return js_str(em, "$d0 < 64 ? ") && js_cps_k_name(em, cont_id) && js_byte(em, '(') &&
		js_str(em, val_s) && js_str(em, ", $cf0, $d0 + 1) : { $t: 1, cf: $cf0, fn: () => ") &&
		js_cps_k_name(em, cont_id) && js_byte(em, '(') && js_str(em, val_s) &&
		js_str(em, ", $cf0, 0) }")
}

@(private = "file")
emit_ret_k_cont_expr :: proc(
	em: ^Js_Emitter,
	has_prompt: bool,
	pt: u32,
	cont_id: i32,
) -> bool {
	if has_prompt {
		return js_str(em, "($r, $c, $d) => ") && js_temp_name(em, pt) && js_str(em, ".k($r, $c, $d)")
	}
	return js_cps_k_name(em, cont_id)
}

@(private = "file")
emit_ret_fn_target :: proc(
	em: ^Js_Emitter,
	ret_fn: base.Func_Id,
	has_ret_cap: bool,
	ret_cap: core_ir.Local_Id,
) -> bool {
	if has_ret_cap {
		return js_local_name(em, ret_cap) && js_str(em, ".$val")
	}
	return js_fn_name(em, ret_fn)
}

@(private = "package")
emit_cps_ret_fn_k :: proc(
	em: ^Js_Emitter,
	use_temp_name: bool,
	k_id: i32,
	has_prompt: bool,
	pt: u32,
	cont_id: i32,
	ret_fn: base.Func_Id,
	has_ret_cap := false,
	ret_cap := core_ir.INVALID_LOCAL,
) -> bool {
	if !js_indent(em) || !js_str(em, "const ") {
		return false
	}
	if use_temp_name {
		if !js_temp_name(em, u32(k_id)) {
			return false
		}
	} else if !js_cps_k_name(em, k_id) {
		return false
	}
	if !js_str(em, " = ($v, $cf0, $d0) => ") {
		return false
	}
	if ret_fn == base.INVALID_FUNC {
		return emit_ret_k_forward(em, has_prompt, pt, cont_id, "$v") && js_str(em, ";\n")
	}
	rabi := effective_fn_abi(em, em.mod.funcs[u32(ret_fn)])
	if rabi == .Async || rabi == .Async_Fail {
		return js_str(em, "({ $t: 2, cf: $cf0, p: ") &&
			emit_ret_fn_target(em, ret_fn, has_ret_cap, ret_cap) &&
			js_str(em, "($fiber, $v), k: ") && emit_ret_k_cont_expr(em, has_prompt, pt, cont_id) &&
			js_str(em, " });\n")
	}
	if rabi == .Cps || rabi == .Async_Cps {
		farg := "$fiber, $v, " if rabi == .Async_Cps else "$v, "
		return js_str(em, "$d0 < 64 ? ") &&
			emit_ret_fn_target(em, ret_fn, has_ret_cap, ret_cap) && js_byte(em, '(') &&
			js_str(em, farg) && emit_ret_k_cont_expr(em, has_prompt, pt, cont_id) &&
			js_str(em, ", $cf0, $d0 + 1) : { $t: 1, cf: $cf0, fn: () => ") &&
			emit_ret_fn_target(em, ret_fn, has_ret_cap, ret_cap) && js_byte(em, '(') &&
			js_str(em, farg) && emit_ret_k_cont_expr(em, has_prompt, pt, cont_id) &&
			js_str(em, ", $cf0, 0) };\n")
	}
	if rabi == .Fail {
		bridge := "$fiber.errK = $err.k; $fiber.errV = $err.v; $err.k = 0; $err.v = undefined; " if
			is_cur_fn_async(em) else ""
		return js_str(em, "{ const $r = ") &&
			emit_ret_fn_target(em, ret_fn, has_ret_cap, ret_cap) &&
			js_str(em, "($v); if ($r === $FAIL) { ") && js_str(em, bridge) &&
			js_str(em, "return $failCps($cf0); } return ") &&
			emit_ret_k_forward(em, has_prompt, pt, cont_id, "$r") && js_str(em, "; };\n")
	}
	return js_str(em, "{ const $r = ") &&
		emit_ret_fn_target(em, ret_fn, has_ret_cap, ret_cap) && js_str(em, "($v); return ") &&
		emit_ret_k_forward(em, has_prompt, pt, cont_id, "$r") && js_str(em, "; };\n")
}

@(private = "file")
emit_cps_tail_call_bounce :: proc(
	em: ^Js_Emitter,
	ts: []u32,
	kid: i32,
	is_indirect: bool,
	is_perform: bool,
	pass_fiber: bool,
	fn_id: base.Func_Id,
	cap_loc: core_ir.Local_Id,
	op_idx: u32,
	callee_t: u32,
) -> bool {
	wk, ok := emit_cps_wrap_k_with_snap(em, kid)
	if !ok {
		return false
	}
	if !js_indent(em) || !js_str(em, "return $d < 64 ? ") {
		return false
	}
	if !emit_cps_call_expr(
		em, ts, wk, false, is_indirect, is_perform, pass_fiber, fn_id, cap_loc, op_idx, callee_t,
	) {
		return false
	}
	if !js_str(em, " : { $t: 1, cf: $cf, fn: () => ") {
		return false
	}
	if !emit_cps_call_expr(
		em, ts, wk, true, is_indirect, is_perform, pass_fiber, fn_id, cap_loc, op_idx, callee_t,
	) {
		return false
	}
	return js_str(em, " };\n")
}

@(private = "file")
emit_cps_call_expr :: proc(
	em: ^Js_Emitter,
	ts: []u32,
	kid: i32,
	reset_d: bool,
	is_indirect: bool,
	is_perform: bool,
	pass_fiber: bool,
	fn_id: base.Func_Id,
	cap_loc: core_ir.Local_Id,
	op_idx: u32,
	callee_t: u32,
) -> bool {
	if is_perform {
		if !js_local_name(em, cap_loc) || !js_str(em, ".op") || !js_u64(em, u64(op_idx)) ||
			!js_byte(em, '(') {
			return false
		}
	} else if is_indirect {
		if !js_temp_name(em, callee_t) || !js_byte(em, '(') {
			return false
		}
	} else if !js_fn_name(em, fn_id) || !js_byte(em, '(') {
		return false
	}
	if pass_fiber && !js_str(em, "$fiber, ") {
		return false
	}
	if len(ts) > 0 {
		if !emit_temp_list_args(em, ts) || !js_str(em, ", ") {
			return false
		}
	}
	d_str := ", $cf, 0)" if reset_d else ", $cf, $d + 1)"
	return js_cps_k_name(em, kid) && js_str(em, d_str)
}

@(private = "file")
emit_cps_async_extern_body :: proc(
	em: ^Js_Emitter,
	ext_id: core_ir.Extern_Id,
	meta: core_ir.Js_Extern_Meta,
	ret_ty: base.Type_Id,
	ts: []u32,
	cont_id: i32,
) -> bool {
	raw_t := next_temp(em)
	has_throws := meta.throws_fail_ty != base.INVALID_TYPE
	if !js_indent(em) || !js_str(em, "return { $t: 2, cf: $cf, p: (async () => {\n") {
		return false
	}
	em.indent += 1
	if !js_indent(em) || !js_str(em, "let ") || !js_temp_name(em, raw_t) || !js_str(em, ";\n") {
		return false
	}
	if has_throws {
		if !js_indent(em) || !js_str(em, "try {\n") {
			return false
		}
		em.indent += 1
	}
	if !emit_extern_invoke(em, ext_id, meta, raw_t, ts) {
		return false
	}
	if has_throws {
		em.indent -= 1
		if !js_indent(em) || !js_str(em, "} catch ($ex) {\n") {
			return false
		}
		em.indent += 1
		if !js_indent(em) || !js_str(em, "if ($cF($fiber)) return $FAIL;\n") ||
			!js_indent(em) || !js_str(em, "$fiber.errK = ") ||
			!js_u64(em, u64(meta.throws_fail_ty)) || !js_str(em, "; $fiber.errV = ") ||
			!emit_extern_throws_value(em, meta) || !js_str(em, "; return $FAIL;\n") {
			return false
		}
		em.indent -= 1
		if !js_indent(em) || !js_str(em, "}\n") {
			return false
		}
	}
	if !js_indent(em) || !js_str(em, "if ($cF($fiber)) return $FAIL;\n") || !js_indent(em) ||
		!js_str(em, "return ") {
		return false
	}
	if meta.is_raw {
		if !emit_raw_extern_ret_temp(em, ret_ty, raw_t) || !js_str(em, ";\n") {
			return false
		}
	} else if !emit_extern_validate_val(em, ret_ty, raw_t, 0) || !js_str(em, ";\n") {
		return false
	}
	em.indent -= 1
	return js_indent(em) && js_str(em, "})(), k: ") && js_cps_k_name(em, cont_id) &&
		js_str(em, " };\n")
}

@(private = "file")
emit_cps_extern_call :: proc(
	em: ^Js_Emitter,
	id: base.Core_Id,
	ext_id: core_ir.Extern_Id,
	raw_ts: []u32,
	cont_id: i32,
) -> bool {
	mod := em.mod
	ext := mod.externs[u32(ext_id)]
	ret_ty := mod.types[u32(id)]
	ts := raw_ts
	if meta, is_js := ext.target_meta.(core_ir.Js_Extern_Meta); is_js {
		d := mod.data[u32(id)]
		arg_base := d.a + 1 if mod.ops[u32(id)] == .Call_Extern else d.a + 2
		eff_cnt := effective_extern_arg_count(mod, meta, arg_base, u32(len(raw_ts)))
		ts = raw_ts[:eff_cnt]
		if meta.is_async_bridge && em.cur_fn.abi_mode == .Async_Cps {
			return emit_cps_async_extern_body(em, ext_id, meta, ret_ty, ts, cont_id)
		}
	}
	rt := next_temp(em)
	dest := Emit_Dest{kind = .Assign_Temp, temp_id = rt}
	return js_indent(em) && js_str(em, "let ") && js_temp_name(em, rt) && js_str(em, ";\n") &&
		emit_extern_call_body(em, ext_id, ts, dest, ret_ty) && emit_cps_call_k_temp(em, cont_id, rt)
}

@(private = "file")
emit_cps_async_call_step :: proc(
	em: ^Js_Emitter,
	fn_id: base.Func_Id,
	is_indirect: bool,
	callee_t: u32,
	m_idx: u32,
	abi: core_ir.Abi_Mode,
	ts: []u32,
	cont_id: i32,
) -> bool {
	if em.cur_fn.abi_mode == .Async_Cps && (abi == .Async || abi == .Async_Fail) {
		return js_indent(em) && js_str(em, "return { $t: 2, cf: $cf, p: ") &&
			emit_call_target_and_args(em, fn_id, is_indirect, callee_t, m_idx, abi, ts) &&
			js_str(em, ", k: ") && js_cps_k_name(em, cont_id) && js_str(em, " };\n")
	}
	rt := next_temp(em)
	dest := Emit_Dest{kind = .Assign_Temp, temp_id = rt}
	return js_indent(em) && js_str(em, "let ") && js_temp_name(em, rt) && js_str(em, ";\n") &&
		emit_call_with_abi(em, fn_id, is_indirect, callee_t, m_idx, abi, ts, dest) &&
		emit_cps_call_k_temp(em, cont_id, rt)
}

@(private = "file")
emit_cps_finish_ctrl_call :: proc(
	em: ^Js_Emitter,
	id: base.Core_Id,
	ts: []u32,
	cont_id: i32,
) -> bool {
	mod := em.mod
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	if op == .Perform_Control {
		cap_loc := core_ir.Local_Id(mod.extra[d.a])
		if .One_Shot in mod.eff_flags[u32(id)] || .Multi_Shot in mod.eff_flags[u32(id)] {
			return emit_cps_tail_call_bounce(
				em, ts, cont_id, false, true, false, base.INVALID_FUNC, cap_loc, d.b, 0,
			)
		}
		return emit_perform_body(em, id, op, cap_loc, d.b, ts, Emit_Dest{kind = .Discard})
	}
	if op == .Resume_Cont {
		wk, ok := emit_cps_wrap_k_with_snap(em, cont_id)
		if !ok {
			return false
		}
		rloc := core_ir.Local_Id(d.a)
		return js_indent(em) && js_str(em, "return $d < 64 ? ") && js_local_name(em, rloc) &&
			js_byte(em, '(') && js_temp_name(em, ts[0]) && js_str(em, ", ") &&
			js_cps_k_name(em, wk) && js_str(em, ", $cf, $d + 1) : { $t: 1, cf: $cf, fn: () => ") &&
			js_local_name(em, rloc) && js_byte(em, '(') && js_temp_name(em, ts[0]) &&
			js_str(em, ", ") && js_cps_k_name(em, wk) && js_str(em, ", $cf, 0) };\n")
	}
	if op == .Call_Direct {
		callee := mod.funcs[d.b]
		if callee.abi_mode == .Cps || callee.abi_mode == .Async_Cps {
			return emit_cps_tail_call_bounce(
				em, ts, cont_id, false, false, callee.abi_mode == .Async_Cps,
				callee.id, core_ir.INVALID_LOCAL, 0, 0,
			)
		}
		if .Is_Extern in callee.flags {
			return emit_cps_extern_call(em, id, core_ir.Extern_Id(callee.extern_idx), ts, cont_id)
		}
		return emit_cps_async_call_step(
			em, callee.id, false, 0, 0, effective_fn_abi(em, callee), ts, cont_id,
		)
	}
	abi := effective_node_abi(em, id)
	if op == .Call_Indirect && (abi == .Cps || abi == .Async_Cps) {
		return emit_cps_tail_call_bounce(
			em, ts[1:], cont_id, true, false, abi == .Async_Cps,
			base.INVALID_FUNC, core_ir.INVALID_LOCAL, 0, ts[0],
		)
	}
	m_idx := max(u32) if op == .Call_Indirect else d.b
	return emit_cps_async_call_step(em, base.INVALID_FUNC, true, ts[0], m_idx, abi, ts[1:], cont_id)
}

@(private = "file")
emit_cps_async_prim :: proc(
	em: ^Js_Emitter,
	kind: core_ir.Async_Prim_Kind,
	ts: []u32,
	cont_id: i32,
) -> bool {
	fn_nm, is_await, needs_fiber := get_async_prim_js_info(kind)
	if is_await && em.cur_fn.abi_mode == .Async_Cps {
		cm := ", cm: $cCm" if kind == .Chan_Recv else ""
		if !js_indent(em) || !js_str(em, "return { $t: 2, cf: $cf, p: ") ||
			!js_str(em, fn_nm) || !js_byte(em, '(') {
			return false
		}
		if needs_fiber && (!js_str(em, "$fiber") || (len(ts) > 0 && !js_str(em, ", "))) {
			return false
		}
		return emit_temp_list_args(em, ts) && js_byte(em, ')') && js_str(em, cm) &&
			js_str(em, ", k: ") && js_cps_k_name(em, cont_id) && js_str(em, " };\n")
	}
	rt := next_temp(em)
	if !js_indent(em) || !js_str(em, "const ") || !js_temp_name(em, rt) || !js_str(em, " = ") ||
		!js_str(em, fn_nm) || !js_byte(em, '(') {
		return false
	}
	if needs_fiber && (!js_str(em, "$fiber") || (len(ts) > 0 && !js_str(em, ", "))) {
		return false
	}
	return emit_temp_list_args(em, ts) && js_str(em, ");\n") && emit_cps_call_k_temp(em, cont_id, rt)
}

@(private = "file")
emit_cps_perform_service :: proc(
	em: ^Js_Emitter,
	id: base.Core_Id,
	d: core_ir.Core_Node_Data,
	ts: []u32,
	cont_id: i32,
) -> bool {
	cap_loc := core_ir.Local_Id(em.mod.extra[d.a])
	abi := em.mod.abi_modes[u32(id)]
	if em.cur_fn.abi_mode == .Async_Cps &&
		(abi == .Async || abi == .Async_Fail || abi == .Async_Cps) {
		cls_fn_id, extra_off, in_cap, devirt := find_devirt_service_clause(em, id, cap_loc, d.b)
		if devirt {
			cls_abi := em.mod.funcs[u32(cls_fn_id)].abi_mode
			if cls_abi == .Async || cls_abi == .Async_Fail {
				return js_indent(em) && js_str(em, "return { $t: 2, cf: $cf, p: ") &&
					js_fn_name(em, cls_fn_id) && js_str(em, "($fiber") &&
					emit_devirt_service_args(em, ts, extra_off, in_cap, true) &&
					js_str(em, "), k: ") && js_cps_k_name(em, cont_id) && js_str(em, " };\n")
			}
		} else {
			return js_indent(em) && js_str(em, "return { $t: 2, cf: $cf, p: ") &&
				js_local_name(em, cap_loc) && js_str(em, ".op") && js_u64(em, u64(d.b)) &&
				js_str(em, "($fiber") && (js_str(em, ", ") if len(ts) > 0 else true) &&
				emit_temp_list_args(em, ts) && js_str(em, "), k: ") &&
				js_cps_k_name(em, cont_id) && js_str(em, " };\n")
		}
	}
	rt := next_temp(em)
	dest := Emit_Dest{kind = .Assign_Temp, temp_id = rt}
	return js_indent(em) && js_str(em, "let ") && js_temp_name(em, rt) && js_str(em, ";\n") &&
		emit_perform_body(em, id, .Perform_Service, cap_loc, d.b, ts, dest) &&
		emit_cps_call_k_temp(em, cont_id, rt)
}

@(private = "file")
emit_cps_finish_side_eff :: proc(
	em: ^Js_Emitter,
	id: base.Core_Id,
	ts: []u32,
	cont_id: i32,
) -> bool {
	mod := em.mod
	op := mod.ops[u32(id)]
	d := mod.data[u32(id)]
	if op == .Perform_Service {
		return emit_cps_perform_service(em, id, d, ts, cont_id)
	}
	if op == .Async_Prim {
		return emit_cps_async_prim(em, core_ir.Async_Prim_Kind(d.b), ts, cont_id)
	}
	if op == .Call_Extern {
		return emit_cps_extern_call(em, id, core_ir.Extern_Id(d.b), ts, cont_id)
	}
	if op == .Closure_New {
		rt := next_temp(em)
		fn_id := base.Func_Id(d.b)
		in_cap := closure_caps_in_cap_params(mod, id, mod.funcs[u32(fn_id)], u32(len(ts)))
		return js_indent(em) && js_str(em, "const ") && js_temp_name(em, rt) && js_str(em, " = ") &&
			emit_bound_fn_arrow(em, fn_id, ts, in_cap) && js_str(em, ";\n") &&
			emit_cps_call_k_temp(em, cont_id, rt)
	}
	if op == .Handler_New {
		rt := next_temp(em)
		return emit_handler_object(em, base.Handler_Id(d.b), ts, rt) &&
			emit_cps_call_k_temp(em, cont_id, rt)
	}
	if op == .Record_Update {
		rt := next_temp(em)
		td := mod.types_table[u32(unwrap_distinct_type(mod, mod.types[u32(id)]))]
		return emit_record_copy_literal(em, id, td, ts[0], ts[1:], rt) &&
			emit_cps_call_k_temp(em, cont_id, rt)
	}
	if op == .List_Set {
		rt := next_temp(em)
		return js_indent(em) && js_str(em, "const ") && js_temp_name(em, rt) &&
			js_str(em, " = $listSet(") && emit_temp_list_args(em, ts) && js_str(em, ");\n") &&
			emit_cps_call_k_temp(em, cont_id, rt)
	}
	if op == .Ref_Set || op == .Variant_Field_Set {
		return emit_cps_ref_or_field_set(em, op, d, ts, cont_id)
	}
	if op == .Print_Val {
		return emit_print_arg(em, mod.types[d.a], base.Core_Id(d.a), true, ts[0]) &&
			emit_cps_call_k_lit(em, cont_id, "undefined")
	}
	err_ty := unwrap_distinct_type(mod, base.Type_Id(d.b))
	is_eu := u32(err_ty) > 0 && mod.types_table[u32(err_ty)].kind == .Error_Union
	k_lhs := "$fiber.errK = " if is_cur_fn_async(em) else "$err.k = "
	v_lhs := "; $fiber.errV = " if is_cur_fn_async(em) else "; $err.v = "
	if is_eu {
		return js_indent(em) && js_str(em, k_lhs) && js_temp_name(em, ts[0]) &&
			js_str(em, ".$etag") && js_str(em, v_lhs) && js_temp_name(em, ts[0]) &&
			js_str(em, ".$ev; return $failCps($cf);\n")
	}
	return js_indent(em) && js_str(em, k_lhs) && js_u64(em, u64(d.b)) &&
		js_str(em, v_lhs) && js_temp_name(em, ts[0]) &&
		js_str(em, "; return $failCps($cf);\n")
}

@(private = "file")
emit_cps_ref_or_field_set :: proc(
	em: ^Js_Emitter,
	op: core_ir.Core_Op,
	d: core_ir.Core_Node_Data,
	ts: []u32,
	cont_id: i32,
) -> bool {
	if !js_indent(em) || !js_temp_name(em, ts[0]) {
		return false
	}
	if op == .Ref_Set {
		if !js_str(em, ".v = ") {
			return false
		}
	} else {
		var_id := base.Core_Id(em.mod.extra[d.a])
		if !emit_variant_field_prop(em, var_id, 0, d.b) || !js_str(em, " = ") {
			return false
		}
	}
	return js_temp_name(em, ts[1]) && js_str(em, ";\n") &&
		emit_cps_call_k_lit(em, cont_id, "undefined")
}

@(private = "file")
emit_cps_finish_assert_defect :: proc(
	em: ^Js_Emitter,
	id: base.Core_Id,
	ts: []u32,
	cont_id: i32,
) -> bool {
	op := em.mod.ops[u32(id)]
	if op == .Defect_Trap {
		kind_s := core_ir.get_defect_kind_name(core_ir.Defect_Kind(em.mod.data[u32(id)].a))
		if !js_indent(em) || !js_str(em, "$defect(") || !js_quoted_str(em, kind_s) {
			return false
		}
		if len(ts) > 0 && (!js_str(em, ", ") || !js_temp_name(em, ts[0])) {
			return false
		}
		return js_str(em, ");\n")
	}
	if op == .Assert_Cond {
		if !js_indent(em) || !js_str(em, "if (!") || !js_temp_name(em, ts[0]) ||
			!js_str(em, ") $defect(\"Assert_Fail\"") {
			return false
		}
		if len(ts) > 1 && (!js_str(em, ", ") || !js_temp_name(em, ts[1])) {
			return false
		}
		return js_str(em, ");\n") && emit_cps_call_k_lit(em, cont_id, "undefined")
	}
	lhs_id := base.Core_Id(em.mod.extra[em.mod.data[u32(id)].a])
	prim := is_primitive_eq_type(em.mod, em.mod.types[u32(lhs_id)])
	if !js_indent(em) || !js_str(em, "if (!(") {
		return false
	}
	if prim {
		if !js_temp_name(em, ts[0]) || !js_str(em, " === ") || !js_temp_name(em, ts[1]) {
			return false
		}
	} else if !js_str(em, "$eq(") || !js_temp_name(em, ts[0]) || !js_str(em, ", ") ||
		!js_temp_name(em, ts[1]) || !js_byte(em, ')') {
		return false
	}
	if !js_str(em, ")) $defect(\"Assert_Eq_Fail\"") {
		return false
	}
	if len(ts) > 2 && (!js_str(em, ", ") || !js_temp_name(em, ts[2])) {
		return false
	}
	return js_str(em, ");\n") && emit_cps_call_k_lit(em, cont_id, "undefined")
}

@(private = "file")
emit_cps_finish_op :: proc(
	em: ^Js_Emitter,
	id: base.Core_Id,
	ts: []u32,
	cont_id: i32,
) -> bool {
	op := em.mod.ops[u32(id)]
	switch op {
	case .Perform_Control, .Resume_Cont, .Call_Direct, .Call_Indirect, .Dict_Call:
		return emit_cps_finish_ctrl_call(em, id, ts, cont_id)
	case .Perform_Service, .Call_Extern, .Closure_New, .Handler_New, .Record_Update, .List_Set,
		.Ref_Set, .Variant_Field_Set, .Print_Val, .Perform_Fail, .Async_Prim:
		return emit_cps_finish_side_eff(em, id, ts, cont_id)
	case .Unary_Op, .Binary_Op, .String_Concat, .String_Format, .Show_Value, .Eq_Value,
		.Compare_Value:
		rt := next_temp(em)
		return js_indent(em) && js_str(em, "const ") && js_temp_name(em, rt) && js_str(em, " = ") &&
			emit_op_from_temps_prim(em, id, ts) && js_str(em, ";\n") &&
			emit_cps_call_k_temp(em, cont_id, rt)
	case .Record_New, .Record_Get, .Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get,
		.Variant_New, .Variant_Tag, .Variant_Field:
		rt := next_temp(em)
		return js_indent(em) && js_str(em, "const ") && js_temp_name(em, rt) && js_str(em, " = ") &&
			emit_op_from_temps_agg(em, id, ts) && js_str(em, ";\n") &&
			emit_cps_call_k_temp(em, cont_id, rt)
	case .Option_Some, .Option_Is_Some, .Option_Unwrap, .List_New, .List_Get, .List_Len,
		.List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_New, .Map_Get, .Map_Set,
		.Map_Op, .String_Op, .Bytes_Op, .Ref_New, .Ref_Get, .Range_New, .Error_Wrap,
		.Error_Unwrap, .Error_Match_Tag:
		rt := next_temp(em)
		return js_indent(em) && js_str(em, "const ") && js_temp_name(em, rt) && js_str(em, " = ") &&
			emit_op_from_temps_coll(em, id, ts) && js_str(em, ";\n") &&
			emit_cps_call_k_temp(em, cont_id, rt)
	case .Defect_Trap, .Assert_Cond, .Assert_Eq:
		return emit_cps_finish_assert_defect(em, id, ts, cont_id)
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Option_None, .Seq,
		.Let_Bind, .If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str, .Loop_While,
		.Loop_For_Range, .Loop_For_Each, .Loop_Infinite, .Break_Loop, .Continue_Loop,
		.Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally, .Drop_Affine, .Dict_Make,
		.Handle_Scope:
		unreachable()
	}
	unreachable()
}

@(private = "file")
emit_cps_eval_child_loop :: proc(
	em: ^Js_Emitter,
	id: base.Core_Id,
	start_idx: u32,
	cnt: u32,
	temp_base: u32,
	cont_id: i32,
	fn_ret_k: i32,
	depth: u32,
) -> bool {
	for i := start_idx; i < cnt; i += 1 {
		child, _ := get_node_child_at(em.mod, id, i)
		if !em.node_suspends[u32(child)] {
			t, ok := emit_cps_sync_into_temp(em, child)
			if !ok {
				return false
			}
			em.temp_pool[temp_base + i] = t
			continue
		}
		vt := next_temp(em)
		ck := next_cps_k(em)
		em.temp_pool[temp_base + i] = vt
		if !js_indent(em) || !js_str(em, "const ") || !js_cps_k_name(em, ck) ||
			!js_str(em, " = (") || !js_temp_name(em, vt) || !js_str(em, ", $cf, $d) => {\n") {
			return false
		}
		em.indent += 1
		if !emit_cps_eval_child_loop(em, id, i + 1, cnt, temp_base, cont_id, fn_ret_k, depth + 1) {
			return false
		}
		em.indent -= 1
		if !js_indent(em) || !js_str(em, "};\n") {
			return false
		}
		return emit_cps_node(em, child, ck, fn_ret_k, depth + 1)
	}
	ts := em.temp_pool[temp_base : temp_base + cnt]
	return emit_cps_finish_op(em, id, ts, cont_id)
}

@(private = "file")
emit_cps_compound_op :: proc(
	em: ^Js_Emitter,
	id: base.Core_Id,
	cont_id: i32,
	fn_ret_k: i32,
	depth: u32,
) -> bool {
	cnt: u32 = 0
	for {
		_, has := get_node_child_at(em.mod, id, cnt)
		if !has {
			break
		}
		cnt += 1
	}
	tb, ok := alloc_temp_slots(em, cnt)
	if !ok {
		return false
	}
	res := emit_cps_eval_child_loop(em, id, 0, cnt, tb, cont_id, fn_ret_k, depth)
	em.temp_pool_len = tb
	return res
}

@(private = "file")
emit_cps_node_ctrl :: proc(
	em: ^Js_Emitter,
	id: base.Core_Id,
	cont_id: i32,
	fn_ret_k: i32,
	depth: u32,
) -> bool {
	op := em.mod.ops[u32(id)]
	d := em.mod.data[u32(id)]
	switch op {
	case .Seq:
		return emit_cps_seq_from(em, d.a, d.b, 0, cont_id, fn_ret_k, depth)
	case .Let_Bind, .Local_Set:
		return emit_cps_bind_set(em, id, cont_id, fn_ret_k, depth)
	case .If_Branch:
		return emit_cps_if(em, id, cont_id, fn_ret_k, depth)
	case .Switch_Tag, .Switch_Int, .Switch_Str:
		return emit_cps_switch(em, id, cont_id, fn_ret_k, depth)
	case .Try_Finally:
		return emit_cps_try_finally(em, id, cont_id, fn_ret_k, depth)
	case .Loop_For_Each, .Loop_For_Range, .Loop_While, .Loop_Infinite:
		return emit_cps_loops(em, id, cont_id, fn_ret_k, depth)
	case .Break_Loop:
		if base.Core_Id(d.a) != base.INVALID_CORE {
			return emit_cps_node(em, base.Core_Id(d.a), em.cps_break_k, fn_ret_k, depth + 1)
		}
		return emit_cps_call_k_lit(em, em.cps_break_k, "undefined")
	case .Continue_Loop:
		return emit_cps_call_k_lit(em, em.cps_cont_k, "undefined")
	case .Return_Val:
		return emit_cps_node(em, base.Core_Id(d.a), fn_ret_k, fn_ret_k, depth + 1)
	case .Labeled_Block, .Labeled_Break:
		return emit_cps_node(em, base.Core_Id(d.b), cont_id, fn_ret_k, depth + 1)
	case .Handle_Scope:
		return emit_cps_handle_scope(em, id, cont_id, fn_ret_k, depth)
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op, .String_Concat,
		.String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New, .Record_Get,
		.Record_Update, .Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get, .Variant_New,
		.Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_None, .Option_Some,
		.Option_Is_Some,
		.Option_Unwrap, .List_New, .List_Get, .List_Set, .List_Len, .List_Concat, .List_Slice,
		.List_Op, .Vector_Op, .Map_New, .Map_Get, .Map_Set, .Map_Op, .String_Op, .Bytes_Op,
		.Ref_New, .Ref_Get, .Ref_Set, .Range_New, .Drop_Affine, .Defect_Trap, .Closure_New,
		.Call_Direct, .Call_Indirect, .Call_Extern, .Dict_Make, .Dict_Call, .Handler_New,
		.Perform_Service, .Perform_Fail, .Perform_Control, .Resume_Cont, .Error_Wrap,
		.Error_Unwrap, .Error_Match_Tag, .Async_Prim, .Print_Val, .Assert_Cond, .Assert_Eq:
		unreachable()
	}
	unreachable()
}

@(private = "file")
emit_cps_node :: proc(
	em: ^Js_Emitter,
	id: base.Core_Id,
	cont_id: i32,
	fn_ret_k: i32,
	depth: u32,
) -> bool {
	if depth >= core_ir.MAX_IR_DEPTH {
		em.err = .Max_Depth_Exceeded
		return false
	}
	if id == base.INVALID_CORE {
		return emit_cps_call_k_lit(em, cont_id, "undefined")
	}
	sm_record_origin(&em.sm, em.mod.origins[u32(id)])
	if !em.node_suspends[u32(id)] {
		t, ok := emit_cps_sync_into_temp(em, id)
		if !ok {
			return false
		}
		return emit_cps_call_k_temp(em, cont_id, t)
	}
	op := em.mod.ops[u32(id)]
	d := em.mod.data[u32(id)]
	switch op {
	case .Seq, .Let_Bind, .Local_Set, .If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str,
		.Try_Finally, .Loop_For_Each, .Loop_For_Range, .Loop_While, .Loop_Infinite, .Break_Loop,
		.Continue_Loop, .Return_Val, .Labeled_Block, .Labeled_Break, .Handle_Scope:
		return emit_cps_node_ctrl(em, id, cont_id, fn_ret_k, depth)
	case .Binary_Op:
		bop := core_ir.Core_Bin_Op(d.b)
		if bop == .And_Bool || bop == .Or_Bool {
			return emit_cps_short_circuit(em, id, cont_id, fn_ret_k, depth)
		}
		return emit_cps_compound_op(em, id, cont_id, fn_ret_k, depth)
	case .Unary_Op, .String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value,
		.Record_New, .Record_Get, .Record_Update, .Record_Extend, .Record_Restrict, .Tuple_New,
		.Tuple_Get, .Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_Some,
		.Option_Is_Some,
		.Option_Unwrap, .List_New, .List_Get, .List_Set, .List_Len, .List_Concat, .List_Slice,
		.List_Op, .Vector_Op, .Map_New, .Map_Get, .Map_Set, .Map_Op, .String_Op, .Bytes_Op,
		.Ref_New, .Ref_Get, .Ref_Set, .Range_New, .Defect_Trap, .Closure_New, .Call_Direct,
		.Call_Indirect, .Call_Extern, .Dict_Call, .Handler_New, .Perform_Service, .Perform_Fail,
		.Perform_Control, .Resume_Cont, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag,
		.Async_Prim, .Print_Val, .Assert_Cond, .Assert_Eq:
		return emit_cps_compound_op(em, id, cont_id, fn_ret_k, depth)
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Global_Ref, .Fn_Ref, .Option_None, .Drop_Affine, .Dict_Make:
		t, ok := emit_cps_sync_into_temp(em, id)
		if !ok {
			return false
		}
		return emit_cps_call_k_temp(em, cont_id, t)
	}
	unreachable()
}

@(private = "package")
emit_cps_func_body :: proc(em: ^Js_Emitter, fn: core_ir.Core_Func) -> bool {
	return emit_cps_node(em, fn.body, -1, -1, 0)
}
