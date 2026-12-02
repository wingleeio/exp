#+build !wasm32
package core_ir

import "core:mem"
import "core:strings"
import "core:testing"
import "exp:base"

@(private = "file")
Test_Env :: struct {
	saved_alloc: mem.Allocator,
	trap:        base.Trap_Allocator,
	arena_cnt:   base.Counting_Allocator,
	intern_cnt:  base.Counting_Allocator,
	out_cnt:     base.Counting_Allocator,
	scratch_va:  base.Virtual_Arena,
	interner:    base.String_Interner,
	counters:    base.Work_Counters,
	arena:       mem.Allocator,
	scratch:     mem.Allocator,
	out_alloc:   mem.Allocator,
}

@(private = "file")
Common_Types :: struct {
	unit_ty:  base.Type_Id,
	never_ty: base.Type_Id,
	bool_ty:  base.Type_Id,
	int_ty:   base.Type_Id,
	float_ty: base.Type_Id,
	str_ty:   base.Type_Id,
	rec_ty:   base.Type_Id,
	var_ty:   base.Type_Id,
	list_ty:  base.Type_Id,
	ref_ty:   base.Type_Id,
	err_ty:   base.Type_Id,
	field_a:  base.Str_Id,
	field_b:  base.Str_Id,
}

@(private = "file")
env_init :: proc(t: ^testing.T, env: ^Test_Env) {
	env^ = Test_Env{saved_alloc = context.allocator}
	base.counting_allocator_init(&env.arena_cnt, env.saved_alloc, true)
	base.counting_allocator_init(&env.intern_cnt, env.saved_alloc, true)
	base.counting_allocator_init(&env.out_cnt, env.saved_alloc, true)
	va_err := base.virtual_arena_init(&env.scratch_va, 4 * 1024 * 1024, true)
	testing.expect(t, va_err == nil)
	env.arena = base.counting_allocator(&env.arena_cnt)
	env.scratch = base.virtual_arena_allocator(&env.scratch_va)
	env.out_alloc = base.counting_allocator(&env.out_cnt)
	base.interner_init(&env.interner, base.counting_allocator(&env.intern_cnt))
}

@(private = "file")
env_destroy :: proc(t: ^testing.T, env: ^Test_Env) {
	context.allocator = env.saved_alloc
	base.interner_destroy(&env.interner)
	base.virtual_arena_destroy(&env.scratch_va)
	testing.expect_value(t, env.trap.attempt_count, u64(0))
	testing.expect_value(t, env.arena_cnt.live_bytes, u64(0))
	testing.expect_value(t, env.intern_cnt.live_bytes, u64(0))
	testing.expect_value(t, env.out_cnt.live_bytes, u64(0))
}

@(private = "file")
env_begin_trapped :: proc(env: ^Test_Env) {
	context.allocator = base.trap_allocator(&env.trap)
}

@(private = "file")
env_end_trapped :: proc(env: ^Test_Env) {
	context.allocator = env.saved_alloc
}

@(private = "file")
intern_req :: proc(env: ^Test_Env, text: string) -> base.Str_Id {
	id, ok := base.intern_string(&env.interner, text)
	assert(ok)
	return id
}

@(private = "file")
must_id :: proc(id: $T, ok: bool) -> T {
	assert(ok)
	return id
}

@(private = "file")
add_param_req :: proc(
	env: ^Test_Env,
	b: ^Core_Builder,
	fn_id: base.Func_Id,
	name: string,
	ty: base.Type_Id,
	own: Ownership_Mode = .Lent,
) -> Local_Id {
	return must_id(add_func_param(b, fn_id, Core_Local{
		name      = intern_req(env, name),
		type_id   = ty,
		ownership = own,
	}))
}

@(private = "file")
add_cap_req :: proc(
	env: ^Test_Env,
	b: ^Core_Builder,
	fn_id: base.Func_Id,
	name: string,
	ty: base.Type_Id,
) -> Local_Id {
	return must_id(add_func_cap_param(b, fn_id, Core_Local{
		name    = intern_req(env, name),
		type_id = ty,
	}))
}

@(private = "file")
add_local_req :: proc(
	env: ^Test_Env,
	b: ^Core_Builder,
	fn_id: base.Func_Id,
	name: string,
	ty: base.Type_Id,
	affine: bool = false,
) -> Local_Id {
	return must_id(add_func_local(b, fn_id, Core_Local{
		name      = intern_req(env, name),
		type_id   = ty,
		is_affine = affine,
	}))
}

@(private = "file")
init_builder_and_types :: proc(
	env: ^Test_Env,
	b: ^Core_Builder,
	mod_name: string,
) -> Common_Types {
	name_id := intern_req(env, mod_name)
	ok := builder_init(b, env.arena, &env.interner, base.Module_Id(1), name_id, &env.counters)
	assert(ok)
	ct: Common_Types
	ct.unit_ty = must_id(add_prim_type(b, .Unit, intern_req(env, "Unit")))
	ct.never_ty = must_id(add_prim_type(b, .Never, intern_req(env, "Never")))
	ct.bool_ty = must_id(add_prim_type(b, .Bool, intern_req(env, "Bool")))
	ct.int_ty = must_id(add_prim_type(b, .Int, intern_req(env, "Int")))
	ct.float_ty = must_id(add_prim_type(b, .Float, intern_req(env, "Float")))
	ct.str_ty = must_id(add_prim_type(b, .String, intern_req(env, "String")))
	ct.field_a = intern_req(env, "a")
	ct.field_b = intern_req(env, "b")
	rec_fields := [2]Core_Type_Field{
		{name = ct.field_a, type_id = ct.int_ty},
		{name = ct.field_b, type_id = ct.int_ty},
	}
	fs, fl, f_ok := add_type_fields(b, rec_fields[:])
	assert(f_ok)
	ct.rec_ty = must_id(add_type(b, Core_Type_Desc{
		kind         = .Record,
		name         = intern_req(env, "Pair"),
		fields_start = fs,
		fields_len   = fl,
	}))
	ctors := [2]Core_Ctor_Desc{
		{name = intern_req(env, "Zero"), tag = 0},
		{name = intern_req(env, "One"), tag = 1, fields_start = fs, fields_len = 1},
	}
	cs, cl, c_ok := add_type_ctors(b, ctors[:])
	assert(c_ok)
	ct.var_ty = must_id(add_type(b, Core_Type_Desc{
		kind        = .Variant,
		name        = intern_req(env, "Num"),
		ctors_start = cs,
		ctors_len   = cl,
	}))
	ct.list_ty = must_id(add_type(b, Core_Type_Desc{kind = .List, elem_type = ct.int_ty}))
	ct.ref_ty = must_id(add_type(b, Core_Type_Desc{kind = .Ref, elem_type = ct.rec_ty}))
	ct.err_ty = must_id(add_type(b, Core_Type_Desc{
		kind        = .Error_Union,
		name        = intern_req(env, "AppErr"),
		ctors_start = cs,
		ctors_len   = cl,
	}))
	return ct
}

@(private = "file")
build_pure_loop_body :: proc(
	b: ^Core_Builder,
	ct: Common_Types,
	p_n: Local_Id,
	l_sum: Local_Id,
	l_i: Local_Id,
	l_rec: Local_Id,
	l_var: Local_Id,
) -> base.Core_Id {
	c0 := must_id(emit_const_int(b, ct.int_ty, 0))
	c1 := must_id(emit_const_int(b, ct.int_ty, 1))
	c10 := must_id(emit_const_int(b, ct.int_ty, 10))
	rec_args := [2]base.Core_Id{c0, c1}
	r_new := must_id(emit_record_new(b, rec_args[:], ct.rec_ty))
	bind_r := must_id(emit_let_bind(b, l_rec, r_new, ct.unit_ty))
	get_r := must_id(emit_local_get(b, l_rec, ct.rec_ty))
	upds := [1]Record_Field_Update{{name = ct.field_a, field_index = 0, value = c10}}
	r_upd := must_id(emit_record_update(b, get_r, upds[:], ct.rec_ty))
	set_r := must_id(emit_local_set(b, l_rec, r_upd, ct.unit_ty))
	get_r2 := must_id(emit_local_get(b, l_rec, ct.rec_ty))
	r_get := must_id(emit_record_get(b, get_r2, ct.field_a, 0, ct.int_ty))
	var_args := [1]base.Core_Id{r_get}
	v_new := must_id(emit_variant_new(b, 1, var_args[:], ct.var_ty))
	bind_v := must_id(emit_let_bind(b, l_var, v_new, ct.unit_ty))
	get_v := must_id(emit_local_get(b, l_var, ct.var_ty))
	v_tag := must_id(emit_node(b, .Variant_Tag, ct.int_ty, Core_Node_Data{a = u32(get_v)}))
	get_v2 := must_id(emit_local_get(b, l_var, ct.var_ty))
	v_fld := must_id(emit_variant_field(b, get_v2, 1, 0, ct.int_ty))
	arms := [2]Switch_Tag_Arm{{tag = 0, body = c0}, {tag = 1, body = v_fld}}
	sw := must_id(emit_switch_tag(b, v_tag, arms[:], c0, ct.int_ty))
	bind_s := must_id(emit_let_bind(b, l_sum, sw, ct.unit_ty))
	get_s := must_id(emit_local_get(b, l_sum, ct.int_ty))
	get_i := must_id(emit_local_get(b, l_i, ct.int_ty))
	add_si := must_id(emit_binary(b, .Add_Int, get_s, get_i, ct.int_ty))
	set_s := must_id(emit_local_set(b, l_sum, add_si, ct.unit_ty))
	get_n := must_id(emit_local_get(b, p_n, ct.int_ty))
	loop_n := must_id(emit_loop_for_range(b, l_i, c0, get_n, set_s, false, ct.unit_ty))
	ret_s := must_id(emit_local_get(b, l_sum, ct.int_ty))
	stmts := [6]base.Core_Id{bind_r, set_r, bind_v, bind_s, loop_n, ret_s}
	return must_id(emit_seq(b, stmts[:], ct.int_ty))
}

@(test)
test_build_pure_records_variants_loops :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	env_begin_trapped(&env)
	b: Core_Builder
	ct := init_builder_and_types(&env, &b, "pure_mod")
	defer builder_destroy(&b)

	g_init := must_id(emit_const_int(&b, ct.int_ty, 7))
	g_name := intern_req(&env, "ANSWER")
	gid := must_id(add_global(&b, g_name, ct.int_ty, g_init))

	fn_name := intern_req(&env, "compute")
	fn_id := must_id(reserve_func(&b, fn_name, ct.int_ty))
	begin_func_locals(&b, fn_id)
	p_n := add_param_req(&env, &b, fn_id, "n", ct.int_ty)
	l_sum := add_local_req(&env, &b, fn_id, "sum", ct.int_ty)
	l_i := add_local_req(&env, &b, fn_id, "i", ct.int_ty)
	l_rec := add_local_req(&env, &b, fn_id, "rec", ct.rec_ty)
	l_var := add_local_req(&env, &b, fn_id, "v", ct.var_ty)

	set_func_body(&b, fn_id, build_pure_loop_body(&b, ct, p_n, l_sum, l_i, l_rec, l_var))
	mod := builder_finish(&b)
	res := verify_module(&mod, env.scratch)
	found_fn, fn_found := find_func_by_name(&mod, fn_name)
	found_g, g_found := find_global_by_name(&mod, g_name)
	env_end_trapped(&env)

	testing.expect(t, res.ok)
	testing.expect_value(t, res.reason, Verify_Error_Kind.Ok)
	testing.expect(t, fn_found)
	testing.expect_value(t, found_fn, fn_id)
	testing.expect(t, g_found)
	testing.expect_value(t, found_g, gid)
	testing.expect(t, env.counters.core_ir_nodes > 0)
}

@(private = "file")
add_three_target_externs :: proc(
	env: ^Test_Env,
	b: ^Core_Builder,
	ct: Common_Types,
) -> (Extern_Id, Extern_Id, Extern_Id) {
	params := [1]base.Type_Id{ct.str_ty}
	js_meta := Js_Extern_Meta{
		binding_kind    = .Module,
		is_async_bridge = true,
		module_name     = intern_req(env, "node:fs/promises"),
		foreign_name    = intern_req(env, "readFile"),
		throws_fail_ty  = ct.err_ty,
	}
	js_ext := must_id(add_extern(
		b,
		intern_req(env, "js_read"),
		params[:],
		ct.str_ty,
		{.Async, .Fail},
		.Async_Fail,
		js_meta,
	))
	wasm_meta := Wasm_Extern_Meta{
		import_module = intern_req(env, "env"),
		import_name   = intern_req(env, "log_str"),
	}
	wasm_ext := must_id(add_extern(
		b,
		intern_req(env, "wasm_log"),
		params[:],
		ct.unit_ty,
		{},
		.Pure,
		wasm_meta,
	))
	native_meta := Native_Extern_Meta{
		library_name = intern_req(env, "libc"),
		symbol_name  = intern_req(env, "puts"),
		abi_kind     = .C_Abi,
	}
	nat_ext := must_id(add_extern(
		b,
		intern_req(env, "native_puts"),
		params[:],
		ct.int_ty,
		{},
		.Pure,
		native_meta,
	))
	return js_ext, wasm_ext, nat_ext
}

@(private = "file")
build_effects_and_externs_module :: proc(
	env: ^Test_Env,
	b: ^Core_Builder,
	ct: Common_Types,
) -> Core_Module {
	js_ext, wasm_ext, nat_ext := add_three_target_externs(env, b, ct)
	eff_ops := [1]Core_Effect_Op_Desc{{name = intern_req(env, "log"), ret_type = ct.unit_ty}}
	eff_id := must_id(add_effect(b, intern_req(env, "Logger"), eff_ops[:], .Service))
	hdl_ty := must_id(add_type(b, Core_Type_Desc{
		kind              = .Handler,
		handler_effect_id = eff_id,
		handler_shape     = .Service,
	}))
	close_fn := must_id(reserve_func(b, intern_req(env, "close_res"), ct.unit_ty))
	begin_func_locals(b, close_fn)
	_ = add_param_req(env, b, close_fn, "r", ct.int_ty)
	set_func_body(b, close_fn, must_id(emit_const_unit(b, ct.unit_ty)))
	cls := [1]Core_Handler_Clause{{op_index = 0, clause_fn = close_fn, is_tail_resumptive = true}}
	hdl_id := must_id(add_handler(b, intern_req(env, "ConsoleLog"), eff_id, .Service, cls[:]))

	main_fn := must_id(reserve_func(b, intern_req(env, "run"), ct.int_ty, {.Fail, .Service}, .Fail))
	begin_func_locals(b, main_fn)
	l_cap := add_local_req(env, b, main_fn, "cap", hdl_ty)
	l_res := add_local_req(env, b, main_fn, "res", ct.int_ty, true)
	l_grd := add_local_req(env, b, main_fn, "grd", ct.bool_ty)

	h_new := must_id(emit_handler_new(b, hdl_id, nil, hdl_ty))
	perf_svc := must_id(emit_perform_service(b, l_cap, 0, nil, ct.unit_ty))
	s_lit := must_id(emit_const_string(b, ct.str_ty, "hi"))
	ext_args := [1]base.Core_Id{s_lit}
	call_w := must_id(emit_call_extern(b, wasm_ext, ext_args[:], ct.unit_ty))
	call_n := must_id(emit_call_extern(b, nat_ext, ext_args[:], ct.int_ty))
	fail_v := must_id(emit_variant_new(b, 0, nil, ct.err_ty))
	perf_fail := must_id(emit_perform_fail(b, fail_v, ct.err_ty, ct.never_ty))
	cond_f := must_id(emit_const_bool(b, ct.bool_ty, false))
	if_fail := must_id(emit_if(b, cond_f, perf_fail, call_n, ct.int_ty))
	drop_n := must_id(emit_drop_affine(b, l_res, l_grd, close_fn, ct.unit_ty))

	inner := [3]base.Core_Id{perf_svc, call_w, if_fail}
	inner_seq := must_id(emit_seq(b, inner[:], ct.int_ty))
	tf_node := must_id(emit_try_finally(b, inner_seq, drop_n, ct.int_ty))
	binds := [1]Handle_Binding{{cap_local = l_cap, handler_expr = h_new}}
	hs := must_id(emit_handle_scope(
		b, .Service, tf_node, binds[:], base.INVALID_FUNC, ct.int_ty, {.Fail}, .Fail,
	))
	set_func_body(b, main_fn, hs)

	ext_fn := must_id(reserve_func(
		b, intern_req(env, "read_async"), ct.str_ty, {.Async, .Fail}, .Async_Fail,
	))
	set_func_extern(b, ext_fn, js_ext)
	assert(add_test(b, intern_req(env, "smoke"), main_fn))
	assert(add_export(b, Core_Export_Desc{
		name    = intern_req(env, "run"),
		kind    = .Func,
		func_id = main_fn,
	}))
	return builder_finish(b)
}

@(test)
test_build_effects_fail_try_finally_handle_externs :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	env_begin_trapped(&env)
	b: Core_Builder
	ct := init_builder_and_types(&env, &b, "eff_mod")
	defer builder_destroy(&b)
	mod := build_effects_and_externs_module(&env, &b, ct)
	res := verify_module(&mod, env.scratch)
	env_end_trapped(&env)

	testing.expect(t, res.ok)
	testing.expect_value(t, compute_abi_mode({}), Abi_Mode.Pure)
	testing.expect_value(t, compute_abi_mode({.Fail}), Abi_Mode.Fail)
	testing.expect_value(t, compute_abi_mode({.Async}), Abi_Mode.Async)
	testing.expect_value(t, compute_abi_mode({.Async, .Fail}), Abi_Mode.Async_Fail)
	testing.expect_value(t, compute_abi_mode({.One_Shot}), Abi_Mode.Cps)
	testing.expect_value(t, compute_abi_mode({.Async, .Multi_Shot}), Abi_Mode.Async_Cps)
	testing.expect(t, is_control_effects({.Abortive}))
	testing.expect(t, is_resumable_effects({.Multi_Shot}))
}

@(test)
test_verifier_rejects_bad_ids_arity_loops_cleanup :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	env_begin_trapped(&env)
	b: Core_Builder
	ct := init_builder_and_types(&env, &b, "neg_mod")
	defer builder_destroy(&b)

	callee := must_id(reserve_func(&b, intern_req(&env, "callee"), ct.int_ty))
	begin_func_locals(&b, callee)
	_ = add_param_req(&env, &b, callee, "x", ct.int_ty)
	c1 := must_id(emit_const_int(&b, ct.int_ty, 1))
	set_func_body(&b, callee, c1)

	main_fn := must_id(reserve_func(&b, intern_req(&env, "main"), ct.int_ty))
	begin_func_locals(&b, main_fn)

	set_func_body(&b, main_fn, base.Core_Id(9999))
	m1 := builder_finish(&b)
	r1 := verify_module(&m1, env.scratch)

	set_func_body(&b, main_fn, must_id(emit_local_get(&b, Local_Id(99), ct.int_ty)))
	m2 := builder_finish(&b)
	r2 := verify_module(&m2, env.scratch)

	set_func_body(&b, main_fn, must_id(emit_call_direct(&b, callee, nil, nil, ct.int_ty)))
	m3 := builder_finish(&b)
	r3 := verify_module(&m3, env.scratch)

	set_func_body(&b, main_fn, must_id(emit_node(&b, .Break_Loop, ct.unit_ty)))
	m4 := builder_finish(&b)
	r4 := verify_module(&m4, env.scratch)

	async_n := must_id(emit_async_prim(&b, .Yield, nil, ct.unit_ty))
	set_func_body(&b, main_fn, must_id(emit_try_finally(&b, c1, async_n, ct.int_ty)))
	m5 := builder_finish(&b)
	r5 := verify_module(&m5, env.scratch)

	tf_ok := must_id(emit_try_finally(&b, c1, async_n, ct.int_ty, {.Is_Async_Cleanup}))
	set_func_body(&b, main_fn, tf_ok)
	m6 := builder_finish(&b)
	r6 := verify_module(&m6, env.scratch)

	args1 := [1]base.Core_Id{c1}
	tail_call := must_id(emit_call_direct(&b, callee, args1[:], nil, ct.int_ty, {.Is_Tail_Call}))
	c_u := must_id(emit_const_unit(&b, ct.unit_ty))
	set_func_body(&b, main_fn, must_id(emit_try_finally(&b, tail_call, c_u, ct.int_ty)))
	m7 := builder_finish(&b)
	r7 := verify_module(&m7, env.scratch)
	env_end_trapped(&env)

	testing.expect_value(t, r1.reason, Verify_Error_Kind.Invalid_Core_Id)
	testing.expect_value(t, r2.reason, Verify_Error_Kind.Invalid_Local_Id)
	testing.expect_value(t, r3.reason, Verify_Error_Kind.Call_Arity_Mismatch)
	testing.expect_value(t, r4.reason, Verify_Error_Kind.Break_Outside_Loop)
	testing.expect_value(t, r5.reason, Verify_Error_Kind.Async_In_Cleanup)
	testing.expect(t, r6.ok)
	testing.expect_value(t, r7.reason, Verify_Error_Kind.Tail_Call_Inside_Cleanup_Or_Handler)
}

@(private = "file")
build_uip_lent_reject_case :: proc(
	env: ^Test_Env,
	b: ^Core_Builder,
	ct: Common_Types,
) -> Verify_Result {
	fn_id := must_id(reserve_func(b, intern_req(env, "bad_lent"), ct.rec_ty))
	begin_func_locals(b, fn_id)
	p_lent := add_param_req(env, b, fn_id, "r", ct.rec_ty, .Lent)
	get_p := must_id(emit_local_get(b, p_lent, ct.rec_ty))
	c5 := must_id(emit_const_int(b, ct.int_ty, 5))
	upds := [1]Record_Field_Update{{name = ct.field_a, field_index = 0, value = c5}}
	upd := must_id(emit_record_update(b, get_p, upds[:], ct.rec_ty, {.Unique_In_Place}))
	set_func_body(b, fn_id, upd)
	mod := builder_finish(b)
	return verify_module(&mod, env.scratch)
}

@(private = "file")
build_uip_multishot_reject_case :: proc(
	env: ^Test_Env,
	b: ^Core_Builder,
	ct: Common_Types,
) -> Verify_Result {
	fn_id := must_id(reserve_func(b, intern_req(env, "bad_ms"), ct.rec_ty, {.Multi_Shot}, .Cps))
	begin_func_locals(b, fn_id)
	p_cap := add_cap_req(env, b, fn_id, "cap", ct.int_ty)
	l_r := add_local_req(env, b, fn_id, "r", ct.rec_ty)
	c1 := must_id(emit_const_int(b, ct.int_ty, 1))
	c2 := must_id(emit_const_int(b, ct.int_ty, 2))
	flds := [2]base.Core_Id{c1, c2}
	rn := must_id(emit_record_new(b, flds[:], ct.rec_ty))
	bind_r := must_id(emit_let_bind(b, l_r, rn, ct.unit_ty))
	ms_op := must_id(emit_perform_control(b, p_cap, 0, nil, ct.unit_ty, {.Multi_Shot}, .Cps))
	get_r := must_id(emit_local_get(b, l_r, ct.rec_ty))
	upds := [1]Record_Field_Update{{name = ct.field_a, field_index = 0, value = c2}}
	upd := must_id(emit_record_update(b, get_r, upds[:], ct.rec_ty, {.Unique_In_Place}))
	stmts := [3]base.Core_Id{bind_r, ms_op, upd}
	set_func_body(b, fn_id, must_id(emit_seq(b, stmts[:], ct.rec_ty)))
	mod := builder_finish(b)
	return verify_module(&mod, env.scratch)
}

@(private = "file")
build_uip_half_branch_reject_case :: proc(
	env: ^Test_Env,
	b: ^Core_Builder,
	ct: Common_Types,
) -> Verify_Result {
	fn_id := must_id(reserve_func(b, intern_req(env, "bad_branch_upgrade"), ct.rec_ty))
	begin_func_locals(b, fn_id)
	p_lent := add_param_req(env, b, fn_id, "p", ct.rec_ty, .Lent)
	l_r := add_local_req(env, b, fn_id, "r", ct.rec_ty)
	c1 := must_id(emit_const_int(b, ct.int_ty, 1))
	cb := must_id(emit_const_bool(b, ct.bool_ty, true))
	cu := must_id(emit_const_unit(b, ct.unit_ty))
	get_p := must_id(emit_local_get(b, p_lent, ct.rec_ty))
	b_shared := must_id(emit_let_bind(b, l_r, get_p, ct.unit_ty))
	flds := [2]base.Core_Id{c1, c1}
	rn := must_id(emit_record_new(b, flds[:], ct.rec_ty))
	set_fresh := must_id(emit_local_set(b, l_r, rn, ct.unit_ty))
	if_n := must_id(emit_if(b, cb, set_fresh, cu, ct.unit_ty))
	get_r := must_id(emit_local_get(b, l_r, ct.rec_ty))
	upds := [1]Record_Field_Update{{name = ct.field_a, field_index = 0, value = c1}}
	upd := must_id(emit_record_update(b, get_r, upds[:], ct.rec_ty, {.Unique_In_Place}))
	stmts := [3]base.Core_Id{b_shared, if_n, upd}
	set_func_body(b, fn_id, must_id(emit_seq(b, stmts[:], ct.rec_ty)))
	mod := builder_finish(b)
	return verify_module(&mod, env.scratch)
}

@(test)
test_verifier_rejects_invalid_uip_and_accepts_valid_uip :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	env_begin_trapped(&env)
	b1, b2, b3, b4: Core_Builder
	ct1 := init_builder_and_types(&env, &b1, "uip_lent")
	defer builder_destroy(&b1)
	r_lent := build_uip_lent_reject_case(&env, &b1, ct1)

	ct2 := init_builder_and_types(&env, &b2, "uip_ms")
	defer builder_destroy(&b2)
	r_ms := build_uip_multishot_reject_case(&env, &b2, ct2)

	ct3 := init_builder_and_types(&env, &b3, "uip_branch_bad")
	defer builder_destroy(&b3)
	r_branch_bad := build_uip_half_branch_reject_case(&env, &b3, ct3)

	ct4 := init_builder_and_types(&env, &b4, "uip_ok_branch")
	defer builder_destroy(&b4)
	fn_ok := must_id(reserve_func(&b4, intern_req(&env, "ok_if"), ct4.rec_ty))
	begin_func_locals(&b4, fn_ok)
	p_sink := add_param_req(&env, &b4, fn_ok, "r", ct4.rec_ty, .Sink)
	cb := must_id(emit_const_bool(&b4, ct4.bool_ty, true))
	c9 := must_id(emit_const_int(&b4, ct4.int_ty, 9))
	get_p1 := must_id(emit_local_get(&b4, p_sink, ct4.rec_ty))
	upds := [1]Record_Field_Update{{name = ct4.field_a, field_index = 0, value = c9}}
	upd_p := must_id(emit_record_update(&b4, get_p1, upds[:], ct4.rec_ty, {.Unique_In_Place}))
	set_p := must_id(emit_local_set(&b4, p_sink, upd_p, ct4.unit_ty))
	if_n := must_id(emit_if(&b4, cb, set_p, must_id(emit_const_unit(&b4, ct4.unit_ty)), ct4.unit_ty))
	stmts := [2]base.Core_Id{if_n, must_id(emit_local_get(&b4, p_sink, ct4.rec_ty))}
	set_func_body(&b4, fn_ok, must_id(emit_seq(&b4, stmts[:], ct4.rec_ty)))
	mod4 := builder_finish(&b4)
	r_ok := verify_module(&mod4, env.scratch)
	env_end_trapped(&env)

	testing.expect_value(t, r_lent.reason, Verify_Error_Kind.Unique_In_Place_Non_Sink_Param)
	testing.expect_value(t, r_ms.reason, Verify_Error_Kind.Unique_In_Place_Across_Multi_Shot)
	testing.expect_value(t, r_branch_bad.reason, Verify_Error_Kind.Unique_In_Place_Shared_Source)
	testing.expect(t, r_ok.ok)
}

@(test)
test_pass_may_touch_sync_fail :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	env_begin_trapped(&env)
	b: Core_Builder
	ct := init_builder_and_types(&env, &b, "sync_fail_mod")
	defer builder_destroy(&b)

	pure_fn := must_id(reserve_func(&b, intern_req(&env, "pure_clean"), ct.unit_ty))
	fail_leaf := must_id(reserve_func(&b, intern_req(&env, "fail_leaf"), ct.never_ty, {.Fail}, .Fail))
	mid_fn := must_id(reserve_func(&b, intern_req(&env, "mid_clean"), ct.unit_ty))
	abort_fn := must_id(reserve_func(
		&b, intern_req(&env, "abort_clean"), ct.unit_ty, {.Abortive}, .Pure,
	))
	main_fn := must_id(reserve_func(&b, intern_req(&env, "main"), ct.unit_ty, {.Fail}, .Fail))

	cu := must_id(emit_const_unit(&b, ct.unit_ty))
	set_func_body(&b, pure_fn, cu)
	ev := must_id(emit_variant_new(&b, 0, nil, ct.err_ty))
	pf := must_id(emit_perform_fail(&b, ev, ct.err_ty, ct.never_ty))
	set_func_body(&b, fail_leaf, pf)
	call_leaf := must_id(emit_call_direct(&b, fail_leaf, nil, nil, ct.never_ty, {}, {.Fail}, .Fail))
	handled := must_id(emit_handle_scope(&b, .Service, call_leaf, nil, base.INVALID_FUNC, ct.unit_ty))
	set_func_body(&b, mid_fn, handled)

	begin_func_locals(&b, abort_fn)
	ab_cap := add_cap_req(&env, &b, abort_fn, "ab", ct.int_ty)
	ab_op := must_id(emit_perform_control(&b, ab_cap, 0, nil, ct.unit_ty, {.Abortive}, .Pure))
	set_func_body(&b, abort_fn, ab_op)

	begin_func_locals(&b, main_fn)
	m_cap := add_cap_req(&env, &b, main_fn, "ab", ct.int_ty)
	call_pure := must_id(emit_call_direct(&b, pure_fn, nil, nil, ct.unit_ty))
	call_mid := must_id(emit_call_direct(&b, mid_fn, nil, nil, ct.unit_ty))
	cap_args := [1]base.Core_Id{must_id(emit_local_get(&b, m_cap, ct.int_ty))}
	call_ab := must_id(emit_call_direct(
		&b, abort_fn, nil, cap_args[:], ct.unit_ty, {}, {.Abortive}, .Pure,
	))
	tf_pure := must_id(emit_try_finally(&b, pf, call_pure, ct.unit_ty))
	tf_trans := must_id(emit_try_finally(&b, cu, call_mid, ct.unit_ty))
	tf_abort := must_id(emit_try_finally(&b, cu, call_ab, ct.unit_ty))
	stmts := [3]base.Core_Id{tf_pure, tf_trans, tf_abort}
	set_func_body(&b, main_fn, must_id(emit_seq(&b, stmts[:], ct.unit_ty)))

	mod := builder_finish(&b)
	pass_ok := compute_may_touch_sync_fail(&mod, env.scratch)
	vr := verify_module(&mod, env.scratch)
	env_end_trapped(&env)

	testing.expect(t, pass_ok)
	testing.expect(t, vr.ok)
	testing.expect(t, !(.May_Touch_Sync_Fail in mod.flags[u32(tf_pure)]))
	testing.expect(t, .May_Touch_Sync_Fail in mod.flags[u32(tf_trans)])
	testing.expect(t, .May_Touch_Sync_Fail in mod.flags[u32(tf_abort)])
	testing.expect(t, !(.May_Touch_Sync_Fail in mod.funcs[u32(pure_fn)].flags))
	testing.expect(t, .May_Touch_Sync_Fail in mod.funcs[u32(mid_fn)].flags)
	testing.expect(t, .May_Touch_Sync_Fail in mod.funcs[u32(abort_fn)].flags)
}

@(private = "file")
Uip_Test_Nodes :: struct {
	upd_fresh:  base.Core_Id,
	upd_sink:   base.Core_Id,
	upd_lent:   base.Core_Id,
	upd_copy:   base.Core_Id,
	upd_ref:    base.Core_Id,
	upd_proj:   base.Core_Id,
	upd_ms:     base.Core_Id,
	upd_live:   base.Core_Id,
	list_loop:  base.Core_Id,
	list_alias: base.Core_Id,
}

@(private = "file")
build_uip_cases_part1 :: proc(
	env: ^Test_Env,
	b: ^Core_Builder,
	ct: Common_Types,
	out_nodes: ^Uip_Test_Nodes,
) {
	c1 := must_id(emit_const_int(b, ct.int_ty, 1))
	c2 := must_id(emit_const_int(b, ct.int_ty, 2))
	upds := [1]Record_Field_Update{{name = ct.field_a, field_index = 0, value = c2}}

	fn1 := must_id(reserve_func(b, intern_req(env, "f_fresh_sink_copy"), ct.rec_ty))
	begin_func_locals(b, fn1)
	p_sink := add_param_req(env, b, fn1, "ps", ct.rec_ty, .Sink)
	p_lent := add_param_req(env, b, fn1, "pl", ct.rec_ty, .Lent)
	p_ref := add_param_req(env, b, fn1, "pr", ct.ref_ty, .Lent)
	l_f := add_local_req(env, b, fn1, "lf", ct.rec_ty)
	l_c := add_local_req(env, b, fn1, "lc", ct.rec_ty)
	l_live := add_local_req(env, b, fn1, "ll", ct.rec_ty)

	flds := [2]base.Core_Id{c1, c1}
	bf := must_id(emit_let_bind(b, l_f, must_id(emit_record_new(b, flds[:], ct.rec_ty)), ct.unit_ty))
	out_nodes.upd_fresh = must_id(emit_record_update(
		b, must_id(emit_local_get(b, l_f, ct.rec_ty)), upds[:], ct.rec_ty,
	))
	sf := must_id(emit_local_set(b, l_f, out_nodes.upd_fresh, ct.unit_ty))
	out_nodes.upd_sink = must_id(emit_record_update(
		b, must_id(emit_local_get(b, p_sink, ct.rec_ty)), upds[:], ct.rec_ty,
	))
	out_nodes.upd_lent = must_id(emit_record_update(
		b, must_id(emit_local_get(b, p_lent, ct.rec_ty)), upds[:], ct.rec_ty,
	))
	bc := must_id(emit_let_bind(b, l_c, out_nodes.upd_lent, ct.unit_ty))
	out_nodes.upd_copy = must_id(emit_record_update(
		b, must_id(emit_local_get(b, l_c, ct.rec_ty)), upds[:], ct.rec_ty,
	))
	gr := must_id(emit_local_get(b, p_ref, ct.ref_ty))
	rg := must_id(emit_node(b, .Ref_Get, ct.rec_ty, Core_Node_Data{a = u32(gr)}))
	out_nodes.upd_ref = must_id(emit_record_update(b, rg, upds[:], ct.rec_ty))
	proj := must_id(emit_record_get(
		b, must_id(emit_local_get(b, p_lent, ct.rec_ty)), ct.field_a, 0, ct.rec_ty,
	))
	out_nodes.upd_proj = must_id(emit_record_update(b, proj, upds[:], ct.rec_ty))
	rn2 := must_id(emit_record_new(b, flds[:], ct.rec_ty))
	blv := must_id(emit_let_bind(b, l_live, rn2, ct.unit_ty))
	out_nodes.upd_live = must_id(emit_record_update(
		b, must_id(emit_local_get(b, l_live, ct.rec_ty)), upds[:], ct.rec_ty,
	))
	glv2 := must_id(emit_local_get(b, l_live, ct.rec_ty))
	stmts := [10]base.Core_Id{
		bf, sf, out_nodes.upd_sink, bc, out_nodes.upd_copy,
		out_nodes.upd_ref, out_nodes.upd_proj, blv, out_nodes.upd_live, glv2,
	}
	set_func_body(b, fn1, must_id(emit_seq(b, stmts[:], ct.rec_ty)))
}

@(private = "file")
build_uip_cases_part2 :: proc(
	env: ^Test_Env,
	b: ^Core_Builder,
	ct: Common_Types,
	out_nodes: ^Uip_Test_Nodes,
) {
	c0 := must_id(emit_const_int(b, ct.int_ty, 0))
	c3 := must_id(emit_const_int(b, ct.int_ty, 3))

	fn_ms := must_id(reserve_func(b, intern_req(env, "f_ms"), ct.rec_ty, {.Multi_Shot}, .Cps))
	begin_func_locals(b, fn_ms)
	p_cap := add_cap_req(env, b, fn_ms, "c", ct.int_ty)
	l_r := add_local_req(env, b, fn_ms, "r", ct.rec_ty)
	flds := [2]base.Core_Id{c0, c3}
	br := must_id(emit_let_bind(b, l_r, must_id(emit_record_new(b, flds[:], ct.rec_ty)), ct.unit_ty))
	ms := must_id(emit_perform_control(b, p_cap, 0, nil, ct.unit_ty, {.Multi_Shot}, .Cps))
	upds := [1]Record_Field_Update{{name = ct.field_a, field_index = 0, value = c3}}
	out_nodes.upd_ms = must_id(emit_record_update(
		b, must_id(emit_local_get(b, l_r, ct.rec_ty)), upds[:], ct.rec_ty,
	))
	s_ms := [3]base.Core_Id{br, ms, out_nodes.upd_ms}
	set_func_body(b, fn_ms, must_id(emit_seq(b, s_ms[:], ct.rec_ty)))

	fn_lp := must_id(reserve_func(b, intern_req(env, "f_loops"), ct.list_ty))
	begin_func_locals(b, fn_lp)
	l_xs := add_local_req(env, b, fn_lp, "xs", ct.list_ty)
	l_ys := add_local_req(env, b, fn_lp, "ys", ct.list_ty)
	l_sv := add_local_req(env, b, fn_lp, "sv", ct.list_ty)
	l_i := add_local_req(env, b, fn_lp, "i", ct.int_ty)
	elems := [2]base.Core_Id{c0, c3}
	bxs := must_id(emit_let_bind(b, l_xs, must_id(emit_list_new(b, elems[:], ct.list_ty)), ct.unit_ty))
	out_nodes.list_loop = must_id(emit_list_set(
		b,
		must_id(emit_local_get(b, l_xs, ct.list_ty)),
		must_id(emit_local_get(b, l_i, ct.int_ty)),
		c3,
		ct.list_ty,
	))
	sxs := must_id(emit_local_set(b, l_xs, out_nodes.list_loop, ct.unit_ty))
	lp1 := must_id(emit_loop_for_range(b, l_i, c0, c3, sxs, false, ct.unit_ty))
	bys := must_id(emit_let_bind(b, l_ys, must_id(emit_list_new(b, elems[:], ct.list_ty)), ct.unit_ty))
	out_nodes.list_alias = must_id(emit_list_set(
		b,
		must_id(emit_local_get(b, l_ys, ct.list_ty)),
		must_id(emit_local_get(b, l_i, ct.int_ty)),
		c3,
		ct.list_ty,
	))
	sys := must_id(emit_local_set(b, l_ys, out_nodes.list_alias, ct.unit_ty))
	ssv := must_id(emit_local_set(b, l_sv, must_id(emit_local_get(b, l_ys, ct.list_ty)), ct.unit_ty))
	lp2_stmts := [2]base.Core_Id{sys, ssv}
	lp2 := must_id(emit_loop_for_range(
		b, l_i, c0, c3, must_id(emit_seq(b, lp2_stmts[:], ct.unit_ty)), false, ct.unit_ty,
	))
	all_stmts := [5]base.Core_Id{bxs, lp1, bys, lp2, must_id(emit_local_get(b, l_xs, ct.list_ty))}
	set_func_body(b, fn_lp, must_id(emit_seq(b, all_stmts[:], ct.list_ty)))
}

@(test)
test_pass_uniqueness_flags :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	env_begin_trapped(&env)
	b: Core_Builder
	ct := init_builder_and_types(&env, &b, "uip_pass_mod")
	defer builder_destroy(&b)

	nodes: Uip_Test_Nodes
	build_uip_cases_part1(&env, &b, ct, &nodes)
	build_uip_cases_part2(&env, &b, ct, &nodes)

	mod := builder_finish(&b)
	pass_ok := compute_uniqueness_flags(&mod, env.scratch)
	vr := verify_module(&mod, env.scratch)
	env_end_trapped(&env)

	testing.expect(t, pass_ok)
	testing.expect(t, vr.ok)
	testing.expect(t, .Unique_In_Place in mod.flags[u32(nodes.upd_fresh)])
	testing.expect(t, .Unique_In_Place in mod.flags[u32(nodes.upd_sink)])
	testing.expect(t, !(.Unique_In_Place in mod.flags[u32(nodes.upd_lent)]))
	testing.expect(t, .Unique_In_Place in mod.flags[u32(nodes.upd_copy)])
	testing.expect(t, !(.Unique_In_Place in mod.flags[u32(nodes.upd_ref)]))
	testing.expect(t, !(.Unique_In_Place in mod.flags[u32(nodes.upd_proj)]))
	testing.expect(t, !(.Unique_In_Place in mod.flags[u32(nodes.upd_ms)]))
	testing.expect(t, !(.Unique_In_Place in mod.flags[u32(nodes.upd_live)]))
	testing.expect(t, .Unique_In_Place in mod.flags[u32(nodes.list_loop)])
	testing.expect(t, !(.Unique_In_Place in mod.flags[u32(nodes.list_alias)]))
}

@(private = "file")
Range_Test_Nodes :: struct {
	add_const:   base.Core_Id,
	mask_param:  base.Core_Id,
	list_len:    base.Core_Id,
	if_join:     base.Core_Id,
	for_i_get:   base.Core_Id,
	while_x_get: base.Core_Id,
	while_step:  base.Core_Id,
	widen_sum:   base.Core_Id,
	ovf_add:     base.Core_Id,
}

@(private = "file")
build_int_range_test_fn :: proc(
	env: ^Test_Env,
	b: ^Core_Builder,
	ct: Common_Types,
	out_n: ^Range_Test_Nodes,
) {
	fn_id := must_id(reserve_func(b, intern_req(env, "ranges_fn"), ct.int_ty))
	begin_func_locals(b, fn_id)
	p_x := add_param_req(env, b, fn_id, "px", ct.int_ty)
	p_xs := add_param_req(env, b, fn_id, "xs", ct.list_ty)
	l_i := add_local_req(env, b, fn_id, "i", ct.int_ty)
	l_w := add_local_req(env, b, fn_id, "w", ct.int_ty)
	l_s := add_local_req(env, b, fn_id, "s", ct.int_ty)

	c0 := must_id(emit_const_int(b, ct.int_ty, 0))
	c1 := must_id(emit_const_int(b, ct.int_ty, 1))
	c10 := must_id(emit_const_int(b, ct.int_ty, 10))
	c20 := must_id(emit_const_int(b, ct.int_ty, 20))
	c255 := must_id(emit_const_int(b, ct.int_ty, 255))
	cmax := must_id(emit_const_int(b, ct.int_ty, max(i64)))
	cb := must_id(emit_const_bool(b, ct.bool_ty, true))
	out_n.add_const = must_id(emit_binary(b, .Add_Int, c10, c20, ct.int_ty))
	gpx := must_id(emit_local_get(b, p_x, ct.int_ty))
	out_n.mask_param = must_id(emit_binary(b, .Bit_And, gpx, c255, ct.int_ty))
	gxs := must_id(emit_local_get(b, p_xs, ct.list_ty))
	out_n.list_len = must_id(emit_node(b, .List_Len, ct.int_ty, Core_Node_Data{a = u32(gxs)}))
	out_n.if_join = must_id(emit_if(b, cb, c1, c20, ct.int_ty))
	out_n.ovf_add = must_id(emit_binary(b, .Add_Int, cmax, c1, ct.int_ty))

	bind_s := must_id(emit_let_bind(b, l_s, c0, ct.unit_ty))
	gs := must_id(emit_local_get(b, l_s, ct.int_ty))
	out_n.for_i_get = must_id(emit_local_get(b, l_i, ct.int_ty))
	add_s := must_id(emit_binary(b, .Add_Int, gs, out_n.for_i_get, ct.int_ty))
	set_s := must_id(emit_local_set(b, l_s, add_s, ct.unit_ty))
	lp_for := must_id(emit_loop_for_range(b, l_i, c0, c10, set_s, false, ct.unit_ty))
	out_n.widen_sum = must_id(emit_local_get(b, l_s, ct.int_ty))

	bind_w := must_id(emit_let_bind(b, l_w, c0, ct.unit_ty))
	gw_c := must_id(emit_local_get(b, l_w, ct.int_ty))
	cond_w := must_id(emit_binary(b, .Lt_Int, gw_c, c10, ct.bool_ty))
	out_n.while_x_get = must_id(emit_local_get(b, l_w, ct.int_ty))
	out_n.while_step = must_id(emit_binary(b, .Add_Int, out_n.while_x_get, c1, ct.int_ty))
	set_w := must_id(emit_local_set(b, l_w, out_n.while_step, ct.unit_ty))
	lp_while := must_id(emit_loop_while(b, cond_w, set_w, ct.unit_ty))

	stmts := [10]base.Core_Id{
		out_n.add_const, out_n.mask_param, out_n.list_len, out_n.if_join,
		out_n.ovf_add, bind_s, lp_for, bind_w, lp_while, out_n.widen_sum,
	}
	set_func_body(b, fn_id, must_id(emit_seq(b, stmts[:], ct.int_ty)))
}

@(test)
test_pass_int_ranges :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	env_begin_trapped(&env)
	b: Core_Builder
	ct := init_builder_and_types(&env, &b, "ranges_mod")
	defer builder_destroy(&b)

	n: Range_Test_Nodes
	build_int_range_test_fn(&env, &b, ct, &n)
	mod := builder_finish(&b)
	vr := verify_module(&mod, env.scratch)
	ranges, ok := compute_int_ranges(&mod, env.scratch)
	env_end_trapped(&env)

	testing.expect(t, vr.ok)
	testing.expect(t, ok)
	testing.expect_value(t, ranges[u32(n.add_const)], Int_Range{30, 30})
	testing.expect_value(t, ranges[u32(n.mask_param)], Int_Range{0, 255})
	testing.expect(t, is_range_int32(ranges[u32(n.mask_param)]))
	testing.expect_value(t, ranges[u32(n.list_len)], Int_Range{0, i64(MAX_COLLECTION_LEN)})
	testing.expect(t, is_range_safe_int53(ranges[u32(n.list_len)]))
	testing.expect(t, !is_range_int32(ranges[u32(n.list_len)]))
	testing.expect_value(t, ranges[u32(n.if_join)], Int_Range{1, 20})
	testing.expect_value(t, ranges[u32(n.for_i_get)], Int_Range{0, 9})
	testing.expect_value(t, ranges[u32(n.while_x_get)], Int_Range{0, 9})
	testing.expect_value(t, ranges[u32(n.while_step)], Int_Range{1, 10})
	testing.expect_value(t, ranges[u32(n.widen_sum)], Int_Range{0, 90})
	testing.expect_value(t, ranges[u32(n.ovf_add)], int_range_full())
}

@(test)
test_printer_determinism_and_depth_limit :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	env_begin_trapped(&env)
	b: Core_Builder
	ct := init_builder_and_types(&env, &b, "print_mod")
	defer builder_destroy(&b)

	_, _, _ = add_three_target_externs(&env, &b, ct)
	fn_id := must_id(reserve_func(&b, intern_req(&env, "demo"), ct.int_ty))
	begin_func_locals(&b, fn_id)
	p_n := add_param_req(&env, &b, fn_id, "n", ct.int_ty)
	l_s := add_local_req(&env, &b, fn_id, "s", ct.int_ty)
	l_i := add_local_req(&env, &b, fn_id, "i", ct.int_ty)
	l_r := add_local_req(&env, &b, fn_id, "r", ct.rec_ty)
	l_v := add_local_req(&env, &b, fn_id, "v", ct.var_ty)
	set_func_body(&b, fn_id, build_pure_loop_body(&b, ct, p_n, l_s, l_i, l_r, l_v))
	mod := builder_finish(&b)
	uip_ok := compute_uniqueness_flags(&mod, env.scratch)

	out1, out2: base.Byte_Builder
	base.builder_init(&out1, env.out_alloc)
	base.builder_init(&out2, env.out_alloc)
	defer base.builder_destroy(&out1)
	defer base.builder_destroy(&out2)

	ok_p1 := print_core_module(&mod, &out1)
	ok_p2 := print_core_module(&mod, &out2)
	text1 := base.get_builder_string(&out1)
	text2 := base.get_builder_string(&out2)

	b_deep: Core_Builder
	ct_d := init_builder_and_types(&env, &b_deep, "deep_mod")
	defer builder_destroy(&b_deep)
	deep_fn := must_id(reserve_func(&b_deep, intern_req(&env, "deep"), ct_d.int_ty))
	cur := must_id(emit_const_int(&b_deep, ct_d.int_ty, 1))
	for i := u32(0); i < MAX_IR_DEPTH + 4; i += 1 {
		cur = must_id(emit_unary(&b_deep, .Neg_Int, cur, ct_d.int_ty))
	}
	set_func_body(&b_deep, deep_fn, cur)
	deep_mod := builder_finish(&b_deep)
	deep_vr := verify_module(&deep_mod, env.scratch)
	out_deep: base.Byte_Builder
	base.builder_init(&out_deep, env.out_alloc)
	defer base.builder_destroy(&out_deep)
	deep_print_ok := print_core_module(&deep_mod, &out_deep)
	env_end_trapped(&env)

	testing.expect(t, uip_ok)
	testing.expect(t, ok_p1)
	testing.expect(t, ok_p2)
	testing.expect_value(t, text1, text2)
	testing.expect(t, strings.contains(text1, "module print_mod"))
	testing.expect(t, strings.contains(text1, "js(module"))
	testing.expect(t, strings.contains(text1, "wasm(mod="))
	testing.expect(t, strings.contains(text1, "native(lib="))
	testing.expect(t, strings.contains(text1, "unique_in_place"))
	testing.expect_value(t, deep_vr.reason, Verify_Error_Kind.Max_Depth_Exceeded)
	testing.expect(t, !deep_print_ok)
}

@(test)
test_verifier_more_negative_cases :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	env_begin_trapped(&env)
	b: Core_Builder
	ct := init_builder_and_types(&env, &b, "more_neg")
	defer builder_destroy(&b)

	main_fn := must_id(reserve_func(&b, intern_req(&env, "main"), ct.int_ty))
	begin_func_locals(&b, main_fn)
	p_ref := add_param_req(&env, &b, main_fn, "pr", ct.ref_ty, .Lent)
	l_r := add_local_req(&env, &b, main_fn, "r", ct.rec_ty)
	l_cap := add_local_req(&env, &b, main_fn, "c", ct.int_ty)
	c1 := must_id(emit_const_int(&b, ct.int_ty, 1))

	set_func_body(&b, main_fn, must_id(emit_node(&b, .Continue_Loop, ct.unit_ty)))
	m1 := builder_finish(&b)
	r1 := verify_module(&m1, env.scratch)

	bad_lbl := must_id(emit_node(&b, .Labeled_Break, ct.unit_ty, Core_Node_Data{a = 7}))
	set_func_body(&b, main_fn, bad_lbl)
	m2 := builder_finish(&b)
	r2 := verify_module(&m2, env.scratch)

	bad_ctrl := must_id(emit_perform_control(&b, l_cap, 0, nil, ct.int_ty, {.One_Shot}, .Cps))
	set_func_body(&b, main_fn, bad_ctrl)
	m3 := builder_finish(&b)
	r3 := verify_module(&m3, env.scratch)

	ref_get_arg := must_id(emit_local_get(&b, p_ref, ct.ref_ty))
	rg := must_id(emit_node(&b, .Ref_Get, ct.rec_ty, Core_Node_Data{a = u32(ref_get_arg)}))
	upds := [1]Record_Field_Update{{name = ct.field_a, field_index = 0, value = c1}}
	uip_rg := must_id(emit_record_update(&b, rg, upds[:], ct.rec_ty, {.Unique_In_Place}))
	set_func_body(&b, main_fn, uip_rg)
	m4 := builder_finish(&b)
	r4 := verify_module(&m4, env.scratch)

	flds := [2]base.Core_Id{c1, c1}
	rn := must_id(emit_record_new(&b, flds[:], ct.rec_ty))
	br := must_id(emit_let_bind(&b, l_r, rn, ct.unit_ty))
	gr1 := must_id(emit_local_get(&b, l_r, ct.rec_ty))
	uip1 := must_id(emit_record_update(&b, gr1, upds[:], ct.rec_ty, {.Unique_In_Place}))
	gr2 := must_id(emit_local_get(&b, l_r, ct.rec_ty))
	stmts := [3]base.Core_Id{br, uip1, gr2}
	set_func_body(&b, main_fn, must_id(emit_seq(&b, stmts[:], ct.rec_ty)))
	m5 := builder_finish(&b)
	r5 := verify_module(&m5, env.scratch)

	cps_bad := must_id(reserve_func(&b, intern_req(&env, "bad_abi"), ct.int_ty, {.One_Shot}, .Pure))
	begin_func_locals(&b, cps_bad)
	ccap := add_cap_req(&env, &b, cps_bad, "cc", ct.int_ty)
	set_func_body(&b, main_fn, c1)
	ctrl_bad := must_id(emit_perform_control(&b, ccap, 0, nil, ct.int_ty, {.One_Shot}, .Cps))
	set_func_body(&b, cps_bad, ctrl_bad)
	m6 := builder_finish(&b)
	r6 := verify_module(&m6, env.scratch)
	env_end_trapped(&env)

	testing.expect_value(t, r1.reason, Verify_Error_Kind.Continue_Outside_Loop)
	testing.expect_value(t, r2.reason, Verify_Error_Kind.Labeled_Break_Unbound)
	testing.expect_value(t, r3.reason, Verify_Error_Kind.Control_Op_Without_Control_Effect)
	testing.expect_value(t, r4.reason, Verify_Error_Kind.Unique_In_Place_Shared_Source)
	testing.expect_value(t, r5.reason, Verify_Error_Kind.Unique_In_Place_Use_After_Consume)
	testing.expect_value(t, r6.reason, Verify_Error_Kind.Control_Op_Invalid_Abi_Mode)
}

@(test)
test_passes_drop_affine_refinement_and_oom :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	env_begin_trapped(&env)
	b: Core_Builder
	ct := init_builder_and_types(&env, &b, "edge_mod")
	defer builder_destroy(&b)

	bad_close := must_id(reserve_func(&b, intern_req(&env, "bad_close"), ct.unit_ty, {.Fail}, .Fail))
	begin_func_locals(&b, bad_close)
	_ = add_param_req(&env, &b, bad_close, "h", ct.int_ty)
	ev := must_id(emit_variant_new(&b, 0, nil, ct.err_ty))
	set_func_body(&b, bad_close, must_id(emit_perform_fail(&b, ev, ct.err_ty, ct.never_ty)))

	fn_id := must_id(reserve_func(&b, intern_req(&env, "check_edges"), ct.int_ty))
	begin_func_locals(&b, fn_id)
	px := add_param_req(&env, &b, fn_id, "px", ct.int_ty)
	l_h := add_local_req(&env, &b, fn_id, "h", ct.int_ty, true)
	l_g := add_local_req(&env, &b, fn_id, "g", ct.bool_ty)
	l_i := add_local_req(&env, &b, fn_id, "i", ct.int_ty)

	c0 := must_id(emit_const_int(&b, ct.int_ty, 0))
	c10 := must_id(emit_const_int(&b, ct.int_ty, 10))
	gpx1 := must_id(emit_local_get(&b, px, ct.int_ty))
	c_ge := must_id(emit_binary(&b, .Gte_Int, gpx1, c0, ct.bool_ty))
	gpx2 := must_id(emit_local_get(&b, px, ct.int_ty))
	c_lt := must_id(emit_binary(&b, .Lt_Int, gpx2, c10, ct.bool_ty))
	refined_get := must_id(emit_local_get(&b, px, ct.int_ty))
	inner_if := must_id(emit_if(&b, c_lt, refined_get, c0, ct.int_ty))
	outer_if := must_id(emit_if(&b, c_ge, inner_if, c0, ct.int_ty))
	inc_i_get := must_id(emit_local_get(&b, l_i, ct.int_ty))
	lp_inc := must_id(emit_loop_for_range(&b, l_i, c0, c10, inc_i_get, true, ct.unit_ty))
	drop_n := must_id(emit_drop_affine(&b, l_h, l_g, bad_close, ct.unit_ty))
	body_s := [2]base.Core_Id{lp_inc, outer_if}
	body_seq := must_id(emit_seq(&b, body_s[:], ct.int_ty))
	tf_drop := must_id(emit_try_finally(&b, body_seq, drop_n, ct.int_ty))
	set_func_body(&b, fn_id, tf_drop)

	mod := builder_finish(&b)
	vr := verify_module(&mod, env.scratch)
	sf_ok := compute_may_touch_sync_fail(&mod, env.scratch)
	ranges, rng_ok := compute_int_ranges(&mod, env.scratch)

	oom_cnt: base.Counting_Allocator
	base.counting_allocator_init(&oom_cnt, env.saved_alloc, true, 0)
	oom_alloc := base.counting_allocator(&oom_cnt)
	oom_vr := verify_module(&mod, oom_alloc)
	oom_sf := compute_may_touch_sync_fail(&mod, oom_alloc)
	oom_uip := compute_uniqueness_flags(&mod, oom_alloc)
	_, oom_rng := compute_int_ranges(&mod, oom_alloc)
	env_end_trapped(&env)

	testing.expect(t, vr.ok)
	testing.expect(t, sf_ok)
	testing.expect(t, rng_ok)
	testing.expect(t, .May_Touch_Sync_Fail in mod.flags[u32(tf_drop)])
	testing.expect_value(t, ranges[u32(refined_get)], Int_Range{0, 9})
	testing.expect_value(t, ranges[u32(inc_i_get)], Int_Range{0, 10})
	testing.expect_value(t, oom_vr.reason, Verify_Error_Kind.Scratch_Alloc_Failed)
	testing.expect(t, !oom_sf)
	testing.expect(t, !oom_uip)
	testing.expect(t, !oom_rng)
	testing.expect_value(t, oom_cnt.live_bytes, u64(0))
}

@(test)
test_interproc_private_param_and_exact_loop_ranges :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	env_begin_trapped(&env)
	b: Core_Builder
	ct := init_builder_and_types(&env, &b, "interproc_rng")
	defer builder_destroy(&b)

	priv_fn := must_id(reserve_func(&b, intern_req(&env, "fib_small"), ct.int_ty))
	begin_func_locals(&b, priv_fn)
	pn := add_param_req(&env, &b, priv_fn, "n", ct.int_ty)
	l_k := add_local_req(&env, &b, priv_fn, "k", ct.int_ty)
	l_a := add_local_req(&env, &b, priv_fn, "a", ct.int_ty)
	l_b := add_local_req(&env, &b, priv_fn, "b", ct.int_ty)
	l_nx := add_local_req(&env, &b, priv_fn, "nx", ct.int_ty)
	b_a := must_id(emit_let_bind(&b, l_a, must_id(emit_const_int(&b, ct.int_ty, 0)), ct.unit_ty))
	b_b := must_id(emit_let_bind(&b, l_b, must_id(emit_const_int(&b, ct.int_ty, 1)), ct.unit_ty))
	add_ab := must_id(emit_binary(
		&b, .Add_Int,
		must_id(emit_local_get(&b, l_a, ct.int_ty)),
		must_id(emit_local_get(&b, l_b, ct.int_ty)),
		ct.int_ty,
	))
	b_nx := must_id(emit_let_bind(&b, l_nx, add_ab, ct.unit_ty))
	s_a := must_id(emit_local_set(&b, l_a, must_id(emit_local_get(&b, l_b, ct.int_ty)), ct.unit_ty))
	s_b := must_id(emit_local_set(&b, l_b, must_id(emit_local_get(&b, l_nx, ct.int_ty)), ct.unit_ty))
	lp_body := must_id(emit_seq(&b, []base.Core_Id{b_nx, s_a, s_b}, ct.unit_ty))
	lp := must_id(emit_loop_for_range(
		&b, l_k,
		must_id(emit_const_int(&b, ct.int_ty, 0)),
		must_id(emit_local_get(&b, pn, ct.int_ty)),
		lp_body, false, ct.unit_ty,
	))
	ret_a := must_id(emit_local_get(&b, l_a, ct.int_ty))
	set_func_body(&b, priv_fn, must_id(emit_seq(&b, []base.Core_Id{b_a, b_b, lp, ret_a}, ct.int_ty)))

	exp_fn := must_id(reserve_func(
		&b, intern_req(&env, "entry"), ct.int_ty, {}, .Pure, {.Is_Exported},
	))
	begin_func_locals(&b, exp_fn)
	c_args := [1]base.Core_Id{must_id(emit_const_int(&b, ct.int_ty, 10))}
	call_n := must_id(emit_call_direct(&b, priv_fn, c_args[:], nil, ct.int_ty))
	set_func_body(&b, exp_fn, call_n)

	mod := builder_finish(&b)
	vr := verify_module(&mod, env.scratch)
	ranges, rng_ok := compute_int_ranges(&mod, env.scratch)
	env_end_trapped(&env)

	testing.expect(t, vr.ok)
	testing.expect(t, rng_ok)
	testing.expect(t, is_range_int32(ranges[u32(add_ab)]))
	testing.expect(t, is_range_int32(ranges[u32(ret_a)]))
	testing.expect_value(t, ranges[u32(ret_a)], Int_Range{0, 55})
}
