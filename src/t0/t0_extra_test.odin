#+build !wasm32
package t0

import "core:mem"
import "core:testing"
import "exp:base"
import "exp:core_ir"

@(private = "file")
t_clo :: proc(
	b: ^core_ir.Core_Builder,
	tt: Test_Types,
	fn_id: base.Func_Id,
	cap: base.Core_Id,
) -> base.Core_Id {
	ex := must(core_ir.push_extra(b, []u32{0, 1, u32(cap)}))
	return must(core_ir.emit_node(
		b, .Closure_New, tt.int_ty, core_ir.Core_Node_Data{a = ex, b = u32(fn_id)},
	))
}

@(private = "file")
build_mutual_tail_and_closure_mod :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	tt: Test_Types,
) -> (base.Func_Id, base.Func_Id, base.Func_Id) {
	fn_even := must(core_ir.reserve_func(b, s_id(env, "isEven"), tt.bool_ty))
	fn_odd := must(core_ir.reserve_func(b, s_id(env, "isOdd"), tt.bool_ty))

	core_ir.begin_func_locals(b, fn_even)
	pe := t_param(env, b, fn_even, "n", tt.int_ty)
	e_eq := must(core_ir.emit_binary(b, .Eq_Prim, t_lg(b, pe, tt.int_ty), t_ci(b, tt, 0), tt.bool_ty))
	e_dec := must(core_ir.emit_binary(b, .Sub_Int, t_lg(b, pe, tt.int_ty), t_ci(b, tt, 1), tt.int_ty))
	e_tail := must(core_ir.emit_call_direct(
		b, fn_odd, []base.Core_Id{e_dec}, nil, tt.bool_ty, {.Is_Tail_Call},
	))
	e_body := must(core_ir.emit_if(b, e_eq, t_cb(b, tt, true), e_tail, tt.bool_ty))
	core_ir.set_func_body(b, fn_even, e_body)

	core_ir.begin_func_locals(b, fn_odd)
	po := t_param(env, b, fn_odd, "n", tt.int_ty)
	o_eq := must(core_ir.emit_binary(b, .Eq_Prim, t_lg(b, po, tt.int_ty), t_ci(b, tt, 0), tt.bool_ty))
	o_dec := must(core_ir.emit_binary(b, .Sub_Int, t_lg(b, po, tt.int_ty), t_ci(b, tt, 1), tt.int_ty))
	o_tail := must(core_ir.emit_call_direct(
		b, fn_even, []base.Core_Id{o_dec}, nil, tt.bool_ty, {.Is_Tail_Call},
	))
	o_body := must(core_ir.emit_if(b, o_eq, t_cb(b, tt, false), o_tail, tt.bool_ty))
	core_ir.set_func_body(b, fn_odd, o_body)

	fn_adder := must(core_ir.reserve_func(b, s_id(env, "adder_impl"), tt.int_ty))
	core_ir.begin_func_locals(b, fn_adder)
	pbase := t_param(env, b, fn_adder, "base", tt.int_ty)
	pa := t_param(env, b, fn_adder, "x", tt.int_ty)
	add_b := must(core_ir.emit_binary(
		b, .Add_Int, t_lg(b, pbase, tt.int_ty), t_lg(b, pa, tt.int_ty), tt.int_ty,
	))
	core_ir.set_func_body(b, fn_adder, add_b)

	fn_clo := must(core_ir.reserve_func(b, s_id(env, "test_closure"), tt.int_ty))
	core_ir.begin_func_locals(b, fn_clo)
	l_f := t_local(env, b, fn_clo, "f", tt.int_ty)
	b_f := must(core_ir.emit_let_bind(b, l_f, t_clo(b, tt, fn_adder, t_ci(b, tt, 100)), tt.unit_ty))
	call_f := must(core_ir.emit_call_indirect(
		b, t_lg(b, l_f, tt.int_ty), []base.Core_Id{t_ci(b, tt, 23)}, nil, tt.int_ty, {.Is_Tail_Call},
	))
	core_ir.set_func_body(b, fn_clo, must(core_ir.emit_seq(b, []base.Core_Id{b_f, call_f}, tt.int_ty)))
	return fn_even, fn_odd, fn_clo
}

@(test)
test_mutual_tail_recursion_and_closures :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	env_trap(&env)
	b: core_ir.Core_Builder
	tt := init_mod(&env, &b, "mutual_mod")
	defer core_ir.builder_destroy(&b)
	fn_even, fn_odd, fn_clo := build_mutual_tail_and_closure_mod(&env, &b, tt)
	mod := core_ir.builder_finish(&b)

	cfg := T0_Config{max_frames = 16, max_steps = MAX_T0_STEPS}
	a25k := [1]Val{val_int(25_000)}
	a25k1 := [1]Val{val_int(25_001)}
	r_ev := run_verified_fn(t, &env, &mod, fn_even, a25k[:], cfg)
	r_od0 := run_verified_fn(t, &env, &mod, fn_odd, a25k[:], cfg)
	r_od1 := run_verified_fn(t, &env, &mod, fn_odd, a25k1[:], cfg)
	r_clo := run_verified_fn(t, &env, &mod, fn_clo, nil, cfg)
	env_untrap(&env)

	testing.expect_value(t, r_ev.outcome, T0_Outcome.Ok)
	testing.expect_value(t, r_ev.value.data.bool_val, true)
	testing.expect_value(t, r_od0.outcome, T0_Outcome.Ok)
	testing.expect_value(t, r_od0.value.data.bool_val, false)
	testing.expect_value(t, r_od1.outcome, T0_Outcome.Ok)
	testing.expect_value(t, r_od1.value.data.bool_val, true)
	testing.expect_value(t, r_clo.outcome, T0_Outcome.Ok)
	testing.expect_value(t, r_clo.value.data.int_val, i64(123))
}

@(private = "file")
build_counter_handler :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	tt: Test_Types,
) -> (base.Handler_Id, base.Type_Id) {
	ops := [2]core_ir.Core_Effect_Op_Desc{
		{name = s_id(env, "inc"), ret_type = tt.unit_ty},
		{name = s_id(env, "get"), ret_type = tt.int_ty},
	}
	eff_cnt := must(core_ir.add_effect(b, s_id(env, "Counter"), ops[:], .Service))
	hdl_ty := t_add_ty(b, core_ir.Core_Type_Desc{
		kind = .Handler, handler_effect_id = eff_cnt, handler_shape = .Service,
	})

	cl_inc := must(core_ir.reserve_func(b, s_id(env, "on_inc"), tt.unit_ty))
	core_ir.begin_func_locals(b, cl_inc)
	ps1 := t_param(env, b, cl_inc, "st", tt.ref_int)
	pd := t_param(env, b, cl_inc, "delta", tt.int_ty)
	cur_v := must(core_ir.emit_node(
		b, .Ref_Get, tt.int_ty, core_ir.Core_Node_Data{a = u32(t_lg(b, ps1, tt.ref_int))},
	))
	nxt_v := must(core_ir.emit_binary(b, .Add_Int, cur_v, t_lg(b, pd, tt.int_ty), tt.int_ty))
	set_v := must(core_ir.emit_node(b, .Ref_Set, tt.unit_ty, core_ir.Core_Node_Data{
		a = u32(t_lg(b, ps1, tt.ref_int)), b = u32(nxt_v),
	}))
	core_ir.set_func_body(b, cl_inc, set_v)

	cl_get := must(core_ir.reserve_func(b, s_id(env, "on_get"), tt.int_ty))
	core_ir.begin_func_locals(b, cl_get)
	ps2 := t_param(env, b, cl_get, "st", tt.ref_int)
	core_ir.set_func_body(b, cl_get, must(core_ir.emit_node(
		b, .Ref_Get, tt.int_ty, core_ir.Core_Node_Data{a = u32(t_lg(b, ps2, tt.ref_int))},
	)))

	cls := [2]core_ir.Core_Handler_Clause{
		{op_index = 0, clause_fn = cl_inc},
		{op_index = 1, clause_fn = cl_get},
	}
	h_id := must(core_ir.add_handler(b, s_id(env, "RefCounter"), eff_cnt, .Service, cls[:]))
	return h_id, hdl_ty
}

@(private = "file")
build_service_and_dict_mod :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	tt: Test_Types,
) -> base.Func_Id {
	h_id, hdl_ty := build_counter_handler(env, b, tt)
	dict_ty := t_add_ty(b, core_ir.Core_Type_Desc{
		kind = .Opaque_Extern, name = s_id(env, "Doubler"),
	})
	fn_dbl := must(core_ir.reserve_func(b, s_id(env, "dbl"), tt.int_ty))
	core_ir.begin_func_locals(b, fn_dbl)
	px := t_param(env, b, fn_dbl, "x", tt.int_ty)
	core_ir.set_func_body(b, fn_dbl, must(core_ir.emit_binary(
		b, .Mul_Int, t_lg(b, px, tt.int_ty), t_ci(b, tt, 2), tt.int_ty,
	)))

	fn_main := must(core_ir.reserve_func(b, s_id(env, "main"), tt.int_ty))
	core_ir.begin_func_locals(b, fn_main)
	l_cap := t_local(env, b, fn_main, "cap", hdl_ty)
	l_d := t_local(env, b, fn_main, "d", dict_ty)
	ref0 := must(core_ir.emit_node(
		b, .Ref_New, tt.ref_int, core_ir.Core_Node_Data{a = u32(t_ci(b, tt, 0))},
	))
	h_new := must(core_ir.emit_handler_new(b, h_id, []base.Core_Id{ref0}, hdl_ty))
	a5 := [1]base.Core_Id{t_ci(b, tt, 5)}
	a7 := [1]base.Core_Id{t_ci(b, tt, 7)}
	p_inc1 := must(core_ir.emit_perform_service(b, l_cap, 0, a5[:], tt.unit_ty))
	p_inc2 := must(core_ir.emit_perform_service(b, l_cap, 0, a7[:], tt.unit_ty))
	p_get := must(core_ir.emit_perform_service(b, l_cap, 1, nil, tt.int_ty))
	dm_ex := must(core_ir.push_extra(b, []u32{u32(fn_dbl)}))
	d_mk := must(core_ir.emit_node(b, .Dict_Make, dict_ty, core_ir.Core_Node_Data{a = dm_ex, b = 1}))
	b_d := must(core_ir.emit_let_bind(b, l_d, d_mk, tt.unit_ty))
	dc_ex := must(core_ir.push_extra(b, []u32{u32(t_lg(b, l_d, dict_ty)), 1, u32(p_get)}))
	d_call := must(core_ir.emit_node(b, .Dict_Call, tt.int_ty, core_ir.Core_Node_Data{a = dc_ex}))
	eq_n := must(core_ir.emit_node(b, .Eq_Value, tt.bool_ty, core_ir.Core_Node_Data{
		a = u32(t_ci(b, tt, 3)), b = u32(t_ci(b, tt, 3)),
	}))
	cmp_n := must(core_ir.emit_node(b, .Compare_Value, tt.int_ty, core_ir.Core_Node_Data{
		a = u32(t_cs(b, tt, "a")), b = u32(t_cs(b, tt, "b")),
	}))
	sh_n := must(core_ir.emit_node(
		b, .Show_Value, tt.str_ty, core_ir.Core_Node_Data{a = u32(t_ci(b, tt, 24))},
	))
	body := must(core_ir.emit_seq(b, []base.Core_Id{
		p_inc1, p_inc2, b_d, emit_print(b, tt, eq_n),
		emit_print(b, tt, cmp_n), emit_print(b, tt, sh_n), d_call,
	}, tt.int_ty))
	binds := [1]core_ir.Handle_Binding{{cap_local = l_cap, handler_expr = h_new}}
	hs := must(core_ir.emit_handle_scope(b, .Service, body, binds[:], base.INVALID_FUNC, tt.int_ty))
	core_ir.set_func_body(b, fn_main, hs)
	return fn_main
}

@(test)
test_service_handler_state_and_dict_ability :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	env_trap(&env)
	b: core_ir.Core_Builder
	tt := init_mod(&env, &b, "svc_mod")
	defer core_ir.builder_destroy(&b)
	fn_main := build_service_and_dict_mod(&env, &b, tt)
	mod := core_ir.builder_finish(&b)
	res := run_verified_fn(t, &env, &mod, fn_main)
	env_untrap(&env)

	testing.expect_value(t, res.outcome, T0_Outcome.Ok)
	testing.expect_value(t, res.value.data.int_val, i64(24))
	testing.expect_value(t, res.stdout, "true\n-1\n24\n")
}

@(private = "file")
build_cont_edge_handlers :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	tt: Test_Types,
) -> (base.Handler_Id, base.Handler_Id, base.Handler_Id, base.Type_Id) {
	ops := [1]core_ir.Core_Effect_Op_Desc{{
		name = s_id(env, "ask"), ret_type = tt.int_ty, is_resumable = true,
	}}
	eff_ask := must(core_ir.add_effect(b, s_id(env, "Ask"), ops[:], .One_Shot_Control))
	hdl_ty := t_add_ty(b, core_ir.Core_Type_Desc{
		kind = .Handler, handler_effect_id = eff_ask, handler_shape = .One_Shot_Control,
	})
	cl_twice := must(core_ir.reserve_func(b, s_id(env, "on_twice"), tt.int_ty, {.One_Shot}, .Cps))
	core_ir.begin_func_locals(b, cl_twice)
	pk1 := t_param(env, b, cl_twice, "k", tt.int_ty)
	r1 := must(core_ir.emit_resume_cont(b, pk1, t_ci(b, tt, 1), tt.int_ty, {.One_Shot}, .Cps))
	r2 := must(core_ir.emit_resume_cont(b, pk1, t_ci(b, tt, 2), tt.int_ty, {.One_Shot}, .Cps))
	core_ir.set_func_body(b, cl_twice, must(core_ir.emit_binary(b, .Add_Int, r1, r2, tt.int_ty)))

	cl_drop := must(core_ir.reserve_func(b, s_id(env, "on_drop"), tt.int_ty, {.One_Shot}, .Cps))
	core_ir.begin_func_locals(b, cl_drop)
	_ = t_param(env, b, cl_drop, "k", tt.int_ty)
	core_ir.set_func_body(b, cl_drop, t_ci(b, tt, 555))

	cl_abort := must(core_ir.reserve_func(b, s_id(env, "on_abort"), tt.int_ty))
	core_ir.begin_func_locals(b, cl_abort)
	core_ir.set_func_body(b, cl_abort, t_ci(b, tt, 333))

	c1 := [1]core_ir.Core_Handler_Clause{{op_index = 0, clause_fn = cl_twice, uses_resume = true}}
	h_twice := must(core_ir.add_handler(b, s_id(env, "HTwice"), eff_ask, .One_Shot_Control, c1[:]))
	c2 := [1]core_ir.Core_Handler_Clause{{op_index = 0, clause_fn = cl_drop, uses_resume = true}}
	h_drop := must(core_ir.add_handler(b, s_id(env, "HDrop"), eff_ask, .One_Shot_Control, c2[:]))
	c3 := [1]core_ir.Core_Handler_Clause{{op_index = 0, clause_fn = cl_abort}}
	h_abort := must(core_ir.add_handler(b, s_id(env, "HAbort"), eff_ask, .Abortive, c3[:]))
	return h_twice, h_drop, h_abort, hdl_ty
}

@(private = "file")
build_cont_edge_cases_mod :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	tt: Test_Types,
) -> (base.Func_Id, base.Func_Id, base.Func_Id) {
	h_twice, h_drop, h_abort, hdl_ty := build_cont_edge_handlers(env, b, tt)

	fn_twice := must(core_ir.reserve_func(b, s_id(env, "f_twice"), tt.int_ty, {.One_Shot}, .Cps))
	core_ir.begin_func_locals(b, fn_twice)
	lc1 := t_local(env, b, fn_twice, "c", hdl_ty)
	p_ask1 := must(core_ir.emit_perform_control(b, lc1, 0, nil, tt.int_ty, {.One_Shot}, .Cps))
	b1 := [1]core_ir.Handle_Binding{{
		cap_local = lc1, handler_expr = must(core_ir.emit_handler_new(b, h_twice, nil, hdl_ty)),
	}}
	hs1 := must(core_ir.emit_handle_scope(
		b, .One_Shot_Control, p_ask1, b1[:], base.INVALID_FUNC, tt.int_ty,
	))
	core_ir.set_func_body(b, fn_twice, hs1)

	fn_drop := must(core_ir.reserve_func(b, s_id(env, "f_drop"), tt.int_ty, {.One_Shot}, .Cps))
	core_ir.begin_func_locals(b, fn_drop)
	lc2 := t_local(env, b, fn_drop, "c", hdl_ty)
	l_msg := t_local(env, b, fn_drop, "msg", tt.str_ty)
	b_msg := must(core_ir.emit_let_bind(b, l_msg, t_cs(b, tt, "drop_inner"), tt.unit_ty))
	p_ask2 := must(core_ir.emit_perform_control(b, lc2, 0, nil, tt.int_ty, {.One_Shot}, .Cps))
	pr_msg := emit_print(b, tt, t_lg(b, l_msg, tt.str_ty))
	tf_in := must(core_ir.emit_try_finally(b, p_ask2, pr_msg, tt.int_ty))
	tf_out := must(core_ir.emit_try_finally(b, tf_in, emit_print_str(b, tt, "drop_outer"), tt.int_ty))
	b2 := [1]core_ir.Handle_Binding{{
		cap_local = lc2, handler_expr = must(core_ir.emit_handler_new(b, h_drop, nil, hdl_ty)),
	}}
	hs2 := must(core_ir.emit_handle_scope(
		b, .One_Shot_Control, tf_out, b2[:], base.INVALID_FUNC, tt.int_ty,
	))
	core_ir.set_func_body(b, fn_drop, must(core_ir.emit_seq(b, []base.Core_Id{b_msg, hs2}, tt.int_ty)))

	fn_abort := must(core_ir.reserve_func(b, s_id(env, "f_abort"), tt.int_ty, {.Abortive}, .Pure))
	core_ir.begin_func_locals(b, fn_abort)
	lc3 := t_local(env, b, fn_abort, "c", hdl_ty)
	p_ask3 := must(core_ir.emit_perform_control(b, lc3, 0, nil, tt.int_ty, {.Abortive}, .Pure))
	tf_ab := must(core_ir.emit_try_finally(b, p_ask3, emit_print_str(b, tt, "abort_clean"), tt.int_ty))
	b3 := [1]core_ir.Handle_Binding{{
		cap_local = lc3, handler_expr = must(core_ir.emit_handler_new(b, h_abort, nil, hdl_ty)),
	}}
	hs3 := must(core_ir.emit_handle_scope(b, .Abortive, tf_ab, b3[:], base.INVALID_FUNC, tt.int_ty))
	core_ir.set_func_body(b, fn_abort, hs3)
	return fn_twice, fn_drop, fn_abort
}

@(test)
test_one_shot_abort_and_dropped_resume_cleanup :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	env_trap(&env)
	b: core_ir.Core_Builder
	tt := init_mod(&env, &b, "cont_edge_mod")
	defer core_ir.builder_destroy(&b)
	fn_twice, fn_drop, fn_abort := build_cont_edge_cases_mod(&env, &b, tt)
	mod := core_ir.builder_finish(&b)

	r_twice := run_verified_fn(t, &env, &mod, fn_twice)
	r_drop := run_verified_fn(t, &env, &mod, fn_drop)
	r_abort := run_verified_fn(t, &env, &mod, fn_abort)
	env_untrap(&env)

	testing.expect_value(t, r_twice.outcome, T0_Outcome.Defect)
	testing.expect_value(t, r_twice.defect_kind, core_ir.Defect_Kind.Panic)
	testing.expect_value(t, r_drop.outcome, T0_Outcome.Ok)
	testing.expect_value(t, r_drop.value.data.int_val, i64(555))
	testing.expect_value(t, r_drop.stdout, "drop_inner\ndrop_outer\n")
	testing.expect_value(t, r_abort.outcome, T0_Outcome.Ok)
	testing.expect_value(t, r_abort.value.data.int_val, i64(333))
	testing.expect_value(t, r_abort.stdout, "abort_clean\n")
}

@(private = "file")
build_switches_sum :: proc(
	b: ^core_ir.Core_Builder,
	tt: Test_Types,
) -> base.Core_Id {
	lbrk := must(core_ir.emit_node(
		b, .Labeled_Break, tt.never_ty, core_ir.Core_Node_Data{a = 7, b = u32(t_ci(b, tt, 100))},
	))
	lblk := must(core_ir.emit_node(
		b, .Labeled_Block, tt.int_ty, core_ir.Core_Node_Data{a = 7, b = u32(lbrk)},
	))
	s_arm0 := must(core_ir.emit_switch_tag(
		b, must(core_ir.emit_variant_new(b, 1, nil, tt.err_a)),
		[]core_ir.Switch_Tag_Arm{{tag = 0, body = t_ci(b, tt, 1)}, {tag = 1, body = t_ci(b, tt, 5)}},
		t_ci(b, tt, 0), tt.int_ty,
	))
	p_idx := must(core_ir.push_int(b, 2))
	si_ex := must(core_ir.push_extra(b, []u32{
		u32(t_ci(b, tt, 2)), u32(t_ci(b, tt, 0)), p_idx, u32(t_ci(b, tt, 7)),
	}))
	sw_i := must(core_ir.emit_node(
		b, .Switch_Int, tt.int_ty, core_ir.Core_Node_Data{a = si_ex, b = 1},
	))
	hi_off, hi_len, hi_ok := core_ir.push_str_bytes(b, transmute([]u8)string("hi"))
	assert(hi_ok)
	ss_ex := must(core_ir.push_extra(b, []u32{
		u32(t_cs(b, tt, "hi")), u32(t_ci(b, tt, 0)), hi_off, hi_len, u32(t_ci(b, tt, 3)),
	}))
	sw_s := must(core_ir.emit_node(
		b, .Switch_Str, tt.int_ty, core_ir.Core_Node_Data{a = ss_ex, b = 1},
	))
	t1 := must(core_ir.emit_binary(b, .Add_Int, lblk, s_arm0, tt.int_ty))
	t2 := must(core_ir.emit_binary(b, .Add_Int, t1, sw_i, tt.int_ty))
	return must(core_ir.emit_binary(b, .Add_Int, t2, sw_s, tt.int_ty))
}

@(private = "file")
build_ctrl_switches_and_affine_mod :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	tt: Test_Types,
) -> base.Func_Id {
	fn_close := must(core_ir.reserve_func(b, s_id(env, "close_res"), tt.unit_ty))
	core_ir.begin_func_locals(b, fn_close)
	pr := t_param(env, b, fn_close, "r", tt.int_ty)
	core_ir.set_func_body(b, fn_close, emit_print(b, tt, t_lg(b, pr, tt.int_ty)))

	fn_main := must(core_ir.reserve_func(b, s_id(env, "main"), tt.int_ty))
	core_ir.begin_func_locals(b, fn_main)
	l_sum := t_local(env, b, fn_main, "sum", tt.int_ty)
	l_i := t_local(env, b, fn_main, "i", tt.int_ty)
	l_res1 := t_local(env, b, fn_main, "r1", tt.int_ty)
	l_g1 := t_local(env, b, fn_main, "g1", tt.bool_ty)
	l_res2 := t_local(env, b, fn_main, "r2", tt.int_ty)
	l_g2 := t_local(env, b, fn_main, "g2", tt.bool_ty)

	b_sum := must(core_ir.emit_let_bind(b, l_sum, t_ci(b, tt, 0), tt.unit_ty))
	add_i := must(core_ir.emit_binary(
		b, .Add_Int, t_lg(b, l_sum, tt.int_ty), t_lg(b, l_i, tt.int_ty), tt.int_ty,
	))
	is_2 := must(core_ir.emit_binary(
		b, .Eq_Prim, t_lg(b, l_i, tt.int_ty), t_ci(b, tt, 2), tt.bool_ty,
	))
	cont_n := must(core_ir.emit_node(b, .Continue_Loop, tt.unit_ty))
	set_sum := must(core_ir.emit_local_set(b, l_sum, add_i, tt.unit_ty))
	lp_body := must(core_ir.emit_if(b, is_2, cont_n, set_sum, tt.unit_ty))
	lp_r1 := must(core_ir.emit_loop_for_range(
		b, l_i, t_ci(b, tt, 0), t_ci(b, tt, 4), lp_body, true, tt.unit_ty,
	))
	sum_p1 := must(core_ir.emit_binary(
		b, .Add_Int, t_lg(b, l_sum, tt.int_ty), t_ci(b, tt, 1), tt.int_ty,
	))
	inc_1 := must(core_ir.emit_local_set(b, l_sum, sum_p1, tt.unit_ty))
	lp_max := must(core_ir.emit_loop_for_range(
		b, l_i, t_ci(b, tt, max(i64) - 1), t_ci(b, tt, max(i64)), inc_1, true, tt.unit_ty,
	))
	br1 := must(core_ir.emit_let_bind(b, l_res1, t_ci(b, tt, 111), tt.unit_ty))
	bg1 := must(core_ir.emit_let_bind(b, l_g1, t_cb(b, tt, false), tt.unit_ty))
	dr1 := must(core_ir.emit_drop_affine(b, l_res1, l_g1, fn_close, tt.unit_ty))
	br2 := must(core_ir.emit_let_bind(b, l_res2, t_ci(b, tt, 222), tt.unit_ty))
	bg2 := must(core_ir.emit_let_bind(b, l_g2, t_cb(b, tt, true), tt.unit_ty))
	dr2 := must(core_ir.emit_drop_affine(b, l_res2, l_g2, fn_close, tt.unit_ty))
	sw_sum := build_switches_sum(b, tt)
	tot := must(core_ir.emit_binary(b, .Add_Int, t_lg(b, l_sum, tt.int_ty), sw_sum, tt.int_ty))
	stmts := [10]base.Core_Id{b_sum, lp_r1, lp_max, br1, bg1, dr1, br2, bg2, dr2, tot}
	core_ir.set_func_body(b, fn_main, must(core_ir.emit_seq(b, stmts[:], tt.int_ty)))
	return fn_main
}

@(test)
test_control_flow_loops_switches_labels_and_drop_affine :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	env_trap(&env)
	b: core_ir.Core_Builder
	tt := init_mod(&env, &b, "ctrl_mod")
	defer core_ir.builder_destroy(&b)
	fn_main := build_ctrl_switches_and_affine_mod(&env, &b, tt)
	mod := core_ir.builder_finish(&b)
	res := run_verified_fn(t, &env, &mod, fn_main)
	env_untrap(&env)

	testing.expect_value(t, res.outcome, T0_Outcome.Ok)
	testing.expect_value(t, res.value.data.int_val, i64(125))
	testing.expect_value(t, res.stdout, "222\n")
}

@(private = "file")
test_custom_extern_hook :: proc(
	user_data: rawptr,
	mod: ^core_ir.Core_Module,
	ext: core_ir.Core_Extern_Desc,
	args: []Val,
	eval_alloc: mem.Allocator,
) -> Extern_Hook_Result {
	_ = user_data
	_ = eval_alloc
	if get_interned_name(mod, ext.name) == "custom_mul10" && len(args) == 1 {
		return Extern_Hook_Result{handled = true, value = val_int(args[0].data.int_val * 10)}
	}
	return Extern_Hook_Result{handled = false}
}

@(private = "file")
build_trap_funcs :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	tt: Test_Types,
	l_uns: base.Core_Id,
) -> (base.Func_Id, base.Func_Id, base.Func_Id) {
	fn_oob := must(core_ir.reserve_func(b, s_id(env, "oob"), tt.int_ty))
	core_ir.set_func_body(b, fn_oob, must(core_ir.emit_node(
		b, .List_Get, tt.int_ty, core_ir.Core_Node_Data{a = u32(l_uns), b = u32(t_ci(b, tt, 9))},
	)))
	fn_mkey := must(core_ir.reserve_func(b, s_id(env, "mkey"), tt.int_ty))
	m_ex := must(core_ir.push_extra(b, []u32{u32(base.INVALID_FUNC)}))
	m_emp := must(core_ir.emit_node(b, .Map_New, tt.map_si, core_ir.Core_Node_Data{a = m_ex, b = 0}))
	core_ir.set_func_body(b, fn_mkey, must(core_ir.emit_node(
		b, .Map_Get, tt.int_ty, core_ir.Core_Node_Data{a = u32(m_emp), b = u32(t_cs(b, tt, "x"))},
	)))
	fn_unw := must(core_ir.reserve_func(b, s_id(env, "unw"), tt.int_ty))
	opt_n := must(core_ir.emit_node(b, .Option_None, tt.opt_int))
	core_ir.set_func_body(b, fn_unw, must(core_ir.emit_node(
		b, .Option_Unwrap, tt.int_ty, core_ir.Core_Node_Data{a = u32(opt_n)},
	)))
	return fn_oob, fn_mkey, fn_unw
}

@(private = "file")
build_collections_strings_bytes_mod :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	tt: Test_Types,
) -> (base.Func_Id, base.Func_Id, base.Func_Id, base.Func_Id) {
	ext_sqrt := must(core_ir.add_extern(
		b, s_id(env, "Float.sqrt"), []base.Type_Id{tt.float_ty}, tt.float_ty, {}, .Pure, {},
	))
	ext_cust := must(core_ir.add_extern(
		b, s_id(env, "custom_mul10"), []base.Type_Id{tt.int_ty}, tt.int_ty, {}, .Pure, {},
	))
	fn_desc := must(core_ir.reserve_func(b, s_id(env, "desc"), tt.int_ty))
	core_ir.begin_func_locals(b, fn_desc)
	pa := t_param(env, b, fn_desc, "a", tt.int_ty)
	pb := t_param(env, b, fn_desc, "b", tt.int_ty)
	core_ir.set_func_body(b, fn_desc, must(core_ir.emit_binary(
		b, .Sub_Int, t_lg(b, pb, tt.int_ty), t_lg(b, pa, tt.int_ty), tt.int_ty,
	)))

	fn_ok := must(core_ir.reserve_func(b, s_id(env, "main_ok"), tt.int_ty))
	v_init := must(core_ir.emit_list_new(b, []base.Core_Id{t_ci(b, tt, 10)}, tt.vec_int))
	v0 := emit_extra_op(b, .Vector_Op, u32(core_ir.Vector_Prim_Kind.Push), []base.Core_Id{
		v_init, t_ci(b, tt, 20),
	}, tt.vec_int)
	v_len := emit_extra_op(
		b, .Vector_Op, u32(core_ir.Vector_Prim_Kind.Len), []base.Core_Id{v0}, tt.int_ty,
	)
	l_uns := must(core_ir.emit_list_new(b, []base.Core_Id{
		t_ci(b, tt, 3), t_ci(b, tt, 1), t_ci(b, tt, 2),
	}, tt.list_int))
	l_srt := emit_extra_op(b, .List_Op, u32(core_ir.List_Prim_Kind.Sort), []base.Core_Id{
		l_uns, t_fn_ref(b, tt, fn_desc),
	}, tt.list_int)
	s_trm := emit_extra_op(b, .String_Op, u32(core_ir.String_Prim_Kind.Trim), []base.Core_Id{
		t_cs(b, tt, "  hi  "),
	}, tt.str_ty)
	s_up := emit_extra_op(
		b, .String_Op, u32(core_ir.String_Prim_Kind.To_Upper), []base.Core_Id{s_trm}, tt.str_ty,
	)
	s_pi := emit_extra_op(b, .String_Op, u32(core_ir.String_Prim_Kind.To_Int), []base.Core_Id{
		t_cs(b, tt, "42"),
	}, tt.opt_int)
	boff, blen, b_ok := core_ir.push_str_bytes(b, transmute([]u8)string("ok"))
	assert(b_ok)
	b_raw := must(core_ir.emit_node(
		b, .Const_Bytes, tt.bytes_ty, core_ir.Core_Node_Data{a = boff, b = blen},
	))
	b_str := emit_extra_op(
		b, .Bytes_Op, u32(core_ir.Bytes_Prim_Kind.To_String), []base.Core_Id{b_raw}, tt.str_ty,
	)
	f9 := must(core_ir.emit_const_float(b, tt.float_ty, 9.0))
	c_sq := must(core_ir.emit_call_extern(b, ext_sqrt, []base.Core_Id{f9}, tt.float_ty))
	c_cu := must(core_ir.emit_call_extern(b, ext_cust, []base.Core_Id{v_len}, tt.int_ty))
	ae_ex := must(core_ir.push_extra(b, []u32{u32(t_ci(b, tt, 7)), u32(t_ci(b, tt, 7)), 0}))
	eq_a := must(core_ir.emit_node(b, .Assert_Eq, tt.unit_ty, core_ir.Core_Node_Data{a = ae_ex}))
	stmts := [7]base.Core_Id{
		emit_print(b, tt, l_srt), emit_print(b, tt, s_up), emit_print(b, tt, s_pi),
		emit_print(b, tt, b_str), emit_print(b, tt, c_sq), eq_a, c_cu,
	}
	core_ir.set_func_body(b, fn_ok, must(core_ir.emit_seq(b, stmts[:], tt.int_ty)))
	fn_oob, fn_mkey, fn_unw := build_trap_funcs(env, b, tt, l_uns)
	return fn_ok, fn_oob, fn_mkey, fn_unw
}

@(test)
test_collections_strings_bytes_externs_and_traps :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	env_trap(&env)
	b: core_ir.Core_Builder
	tt := init_mod(&env, &b, "coll_mod")
	defer core_ir.builder_destroy(&b)
	fn_ok, fn_oob, fn_mkey, fn_unw := build_collections_strings_bytes_mod(&env, &b, tt)
	mod := core_ir.builder_finish(&b)

	cfg := T0_Config{
		max_frames = MAX_T0_FRAMES, max_steps = MAX_T0_STEPS, extern_hook = test_custom_extern_hook,
	}
	r_ok := run_verified_fn(t, &env, &mod, fn_ok, nil, cfg)
	r_oob := run_verified_fn(t, &env, &mod, fn_oob)
	r_mkey := run_verified_fn(t, &env, &mod, fn_mkey)
	r_unw := run_verified_fn(t, &env, &mod, fn_unw)
	env_untrap(&env)

	testing.expect_value(t, r_ok.outcome, T0_Outcome.Ok)
	testing.expect_value(t, r_ok.value.data.int_val, i64(20))
	testing.expect_value(t, r_ok.stdout, "[3, 2, 1]\nHI\nSome(42)\nok\n3\n")
	testing.expect_value(t, r_oob.outcome, T0_Outcome.Defect)
	testing.expect_value(t, r_oob.defect_kind, core_ir.Defect_Kind.Index_Bounds)
	testing.expect_value(t, r_mkey.outcome, T0_Outcome.Defect)
	testing.expect_value(t, r_mkey.defect_kind, core_ir.Defect_Kind.Missing_Key)
	testing.expect_value(t, r_unw.outcome, T0_Outcome.Defect)
	testing.expect_value(t, r_unw.defect_kind, core_ir.Defect_Kind.Unwrap_None)
}

@(private = "file")
build_async_race_func :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	tt: Test_Types,
) -> base.Func_Id {
	fn_fast := must(core_ir.reserve_func(b, s_id(env, "fast"), tt.int_ty, {.Async}, .Async))
	slp5 := must(core_ir.emit_async_prim(b, .Sleep, []base.Core_Id{t_ci(b, tt, 5)}, tt.unit_ty))
	f_seq := must(core_ir.emit_seq(b, []base.Core_Id{slp5, t_ci(b, tt, 42)}, tt.int_ty))
	core_ir.set_func_body(b, fn_fast, f_seq)

	fn_slow := must(core_ir.reserve_func(b, s_id(env, "slow"), tt.int_ty, {.Async}, .Async))
	slp50 := must(core_ir.emit_async_prim(b, .Sleep, []base.Core_Id{t_ci(b, tt, 50)}, tt.unit_ty))
	sl_s := must(core_ir.emit_seq(b, []base.Core_Id{slp50, t_ci(b, tt, 99)}, tt.int_ty))
	core_ir.set_func_body(b, fn_slow, must(core_ir.emit_try_finally(
		b, sl_s, emit_print_str(b, tt, "loser_clean"), tt.int_ty,
	)))

	fn_race := must(core_ir.reserve_func(b, s_id(env, "f_race"), tt.int_ty, {.Async}, .Async))
	thunks := must(core_ir.emit_list_new(b, []base.Core_Id{
		t_fn_ref(b, tt, fn_slow), t_fn_ref(b, tt, fn_fast),
	}, tt.list_int))
	race_n := must(core_ir.emit_async_prim(b, .Race, []base.Core_Id{thunks}, tt.int_ty))
	to_ok := must(core_ir.emit_async_prim(
		b, .Timeout, []base.Core_Id{t_ci(b, tt, 100), t_fn_ref(b, tt, fn_fast)}, tt.opt_int,
	))
	all_n := must(core_ir.emit_async_prim(b, .All_List, []base.Core_Id{thunks}, tt.list_int))
	core_ir.set_func_body(b, fn_race, must(core_ir.emit_seq(b, []base.Core_Id{
		emit_print(b, tt, to_ok), emit_print(b, tt, all_n), race_n,
	}, tt.int_ty)))
	return fn_race
}

@(private = "file")
build_async_chan_func :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	tt: Test_Types,
) -> base.Func_Id {
	fn_prod := must(core_ir.reserve_func(b, s_id(env, "prod"), tt.unit_ty, {.Async}, .Async))
	core_ir.begin_func_locals(b, fn_prod)
	pc := t_param(env, b, fn_prod, "ch", tt.chan_int)
	s1 := must(core_ir.emit_async_prim(
		b, .Chan_Send, []base.Core_Id{t_lg(b, pc, tt.chan_int), t_ci(b, tt, 10)}, tt.unit_ty,
	))
	s2 := must(core_ir.emit_async_prim(
		b, .Chan_Send, []base.Core_Id{t_lg(b, pc, tt.chan_int), t_ci(b, tt, 20)}, tt.unit_ty,
	))
	s3 := must(core_ir.emit_async_prim(
		b, .Chan_Send, []base.Core_Id{t_lg(b, pc, tt.chan_int), t_ci(b, tt, 30)}, tt.unit_ty,
	))
	cl := must(core_ir.emit_async_prim(
		b, .Chan_Close, []base.Core_Id{t_lg(b, pc, tt.chan_int)}, tt.unit_ty,
	))
	p_seq := must(core_ir.emit_seq(b, []base.Core_Id{s1, s2, s3, cl}, tt.unit_ty))
	core_ir.set_func_body(b, fn_prod, p_seq)

	fn_chan := must(core_ir.reserve_func(b, s_id(env, "f_chan"), tt.int_ty, {.Async}, .Async))
	core_ir.begin_func_locals(b, fn_chan)
	l_ch := t_local(env, b, fn_chan, "ch", tt.chan_int)
	l_s := t_local(env, b, fn_chan, "sum", tt.int_ty)
	l_x := t_local(env, b, fn_chan, "x", tt.int_ty)
	ch_e := must(core_ir.emit_async_prim(
		b, .Chan_Bounded, []base.Core_Id{t_ci(b, tt, 1)}, tt.chan_int,
	))
	b_ch := must(core_ir.emit_let_bind(b, l_ch, ch_e, tt.unit_ty))
	b_s := must(core_ir.emit_let_bind(b, l_s, t_ci(b, tt, 0), tt.unit_ty))
	p_clo := t_clo(b, tt, fn_prod, t_lg(b, l_ch, tt.chan_int))
	sp_p := must(core_ir.emit_async_prim(b, .Spawn, []base.Core_Id{p_clo}, tt.fib_int))
	add_sx := must(core_ir.emit_binary(
		b, .Add_Int, t_lg(b, l_s, tt.int_ty), t_lg(b, l_x, tt.int_ty), tt.int_ty,
	))
	acc_n := must(core_ir.emit_local_set(b, l_s, add_sx, tt.unit_ty))
	lp_c := must(core_ir.emit_loop_for_each(b, l_x, t_lg(b, l_ch, tt.chan_int), acc_n, tt.unit_ty))
	core_ir.set_func_body(b, fn_chan, must(core_ir.emit_seq(b, []base.Core_Id{
		b_ch, b_s, sp_p, lp_c, t_lg(b, l_s, tt.int_ty),
	}, tt.int_ty)))
	return fn_chan
}

@(private = "file")
build_async_retry_and_tiebreak_funcs :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	tt: Test_Types,
) -> (base.Func_Id, base.Func_Id) {
	fn_flaky := must(core_ir.reserve_func(
		b, s_id(env, "flaky"), tt.int_ty, {.Async, .Fail}, .Async_Fail,
	))
	core_ir.begin_func_locals(b, fn_flaky)
	pr := t_param(env, b, fn_flaky, "r", tt.ref_int)
	cur := must(core_ir.emit_node(
		b, .Ref_Get, tt.int_ty, core_ir.Core_Node_Data{a = u32(t_lg(b, pr, tt.ref_int))},
	))
	nxt := must(core_ir.emit_binary(b, .Add_Int, cur, t_ci(b, tt, 1), tt.int_ty))
	upd := must(core_ir.emit_node(b, .Ref_Set, tt.unit_ty, core_ir.Core_Node_Data{
		a = u32(t_lg(b, pr, tt.ref_int)), b = u32(nxt),
	}))
	cur2 := must(core_ir.emit_node(
		b, .Ref_Get, tt.int_ty, core_ir.Core_Node_Data{a = u32(t_lg(b, pr, tt.ref_int))},
	))
	is_lt3 := must(core_ir.emit_binary(b, .Lt_Int, cur2, t_ci(b, tt, 3), tt.bool_ty))
	f_fail := must(core_ir.emit_perform_fail(
		b, must(core_ir.emit_variant_new(b, 0, nil, tt.err_a)), tt.err_a, tt.never_ty,
	))
	br := must(core_ir.emit_if(b, is_lt3, f_fail, t_ci(b, tt, 77), tt.int_ty))
	core_ir.set_func_body(b, fn_flaky, must(core_ir.emit_seq(b, []base.Core_Id{upd, br}, tt.int_ty)))

	fn_retry := must(core_ir.reserve_func(
		b, s_id(env, "f_retry"), tt.int_ty, {.Async, .Fail}, .Async_Fail,
	))
	core_ir.begin_func_locals(b, fn_retry)
	l_r := t_local(env, b, fn_retry, "r", tt.ref_int)
	ref_e := must(core_ir.emit_node(
		b, .Ref_New, tt.ref_int, core_ir.Core_Node_Data{a = u32(t_ci(b, tt, 0))},
	))
	b_r := must(core_ir.emit_let_bind(b, l_r, ref_e, tt.unit_ty))
	clo := t_clo(b, tt, fn_flaky, t_lg(b, l_r, tt.ref_int))
	rt_n := must(core_ir.emit_async_prim(
		b, .Retry, []base.Core_Id{t_ci(b, tt, 3), t_ci(b, tt, 10), clo}, tt.int_ty, .Async_Fail,
	))
	now_n := must(core_ir.emit_async_prim(b, .Now, nil, tt.int_ty))
	core_ir.set_func_body(b, fn_retry, must(core_ir.emit_seq(
		b, []base.Core_Id{b_r, emit_print(b, tt, rt_n), now_n}, tt.int_ty,
	)))

	fn_t1 := must(core_ir.reserve_func(b, s_id(env, "t1"), tt.unit_ty, {.Async}, .Async))
	s10_1 := must(core_ir.emit_async_prim(b, .Sleep, []base.Core_Id{t_ci(b, tt, 10)}, tt.unit_ty))
	p1 := emit_print_str(b, tt, "first")
	core_ir.set_func_body(b, fn_t1, must(core_ir.emit_seq(b, []base.Core_Id{s10_1, p1}, tt.unit_ty)))

	fn_t2 := must(core_ir.reserve_func(b, s_id(env, "t2"), tt.unit_ty, {.Async}, .Async))
	s10_2 := must(core_ir.emit_async_prim(b, .Sleep, []base.Core_Id{t_ci(b, tt, 10)}, tt.unit_ty))
	p2 := emit_print_str(b, tt, "second")
	core_ir.set_func_body(b, fn_t2, must(core_ir.emit_seq(b, []base.Core_Id{s10_2, p2}, tt.unit_ty)))

	fn_tie := must(core_ir.reserve_func(b, s_id(env, "f_tie"), tt.unit_ty, {.Async}, .Async))
	sp1 := must(core_ir.emit_async_prim(b, .Spawn, []base.Core_Id{t_fn_ref(b, tt, fn_t1)}, tt.fib_int))
	sp2 := must(core_ir.emit_async_prim(b, .Spawn, []base.Core_Id{t_fn_ref(b, tt, fn_t2)}, tt.fib_int))
	tie_seq := must(core_ir.emit_seq(b, []base.Core_Id{sp1, sp2, t_cu(b, tt)}, tt.unit_ty))
	core_ir.set_func_body(b, fn_tie, tie_seq)
	fn_tie_sc := must(core_ir.reserve_func(b, s_id(env, "f_tie_sc"), tt.unit_ty, {.Async}, .Async))
	core_ir.set_func_body(b, fn_tie_sc, must(core_ir.emit_async_prim(
		b, .Scope, []base.Core_Id{t_fn_ref(b, tt, fn_tie)}, tt.unit_ty,
	)))
	return fn_retry, fn_tie_sc
}

@(private = "file")
build_async_sem_and_parallel_funcs :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	tt: Test_Types,
) -> (base.Func_Id, base.Func_Id) {
	fn_crit := must(core_ir.reserve_func(b, s_id(env, "crit"), tt.unit_ty, {.Async}, .Async))
	slp10 := must(core_ir.emit_async_prim(b, .Sleep, []base.Core_Id{t_ci(b, tt, 10)}, tt.unit_ty))
	now_c := must(core_ir.emit_async_prim(b, .Now, nil, tt.int_ty))
	core_ir.set_func_body(b, fn_crit, must(core_ir.emit_seq(
		b, []base.Core_Id{slp10, emit_print(b, tt, now_c), t_cu(b, tt)}, tt.unit_ty,
	)))

	fn_worker := must(core_ir.reserve_func(b, s_id(env, "worker"), tt.unit_ty, {.Async}, .Async))
	core_ir.begin_func_locals(b, fn_worker)
	p_sem := t_param(env, b, fn_worker, "s", tt.sem_ty)
	hold_n := must(core_ir.emit_async_prim(
		b, .Sem_Hold, []base.Core_Id{t_lg(b, p_sem, tt.sem_ty), t_fn_ref(b, tt, fn_crit)}, tt.unit_ty,
	))
	core_ir.set_func_body(b, fn_worker, hold_n)

	fn_sem_body := must(core_ir.reserve_func(b, s_id(env, "sem_b"), tt.unit_ty, {.Async}, .Async))
	core_ir.begin_func_locals(b, fn_sem_body)
	l_s := t_local(env, b, fn_sem_body, "s", tt.sem_ty)
	sem_e := must(core_ir.emit_async_prim(b, .Sem_New, []base.Core_Id{t_ci(b, tt, 1)}, tt.sem_ty))
	b_s := must(core_ir.emit_let_bind(b, l_s, sem_e, tt.unit_ty))
	w1 := t_clo(b, tt, fn_worker, t_lg(b, l_s, tt.sem_ty))
	w2 := t_clo(b, tt, fn_worker, t_lg(b, l_s, tt.sem_ty))
	sp1 := must(core_ir.emit_async_prim(b, .Spawn, []base.Core_Id{w1}, tt.fib_int))
	sp2 := must(core_ir.emit_async_prim(b, .Spawn, []base.Core_Id{w2}, tt.fib_int))
	core_ir.set_func_body(b, fn_sem_body, must(core_ir.emit_seq(
		b, []base.Core_Id{b_s, sp1, sp2, t_cu(b, tt)}, tt.unit_ty,
	)))
	fn_sem := must(core_ir.reserve_func(b, s_id(env, "f_sem"), tt.unit_ty, {.Async}, .Async))
	core_ir.set_func_body(b, fn_sem, must(core_ir.emit_async_prim(
		b, .Scope, []base.Core_Id{t_fn_ref(b, tt, fn_sem_body)}, tt.unit_ty,
	)))

	fn_inc := must(core_ir.reserve_func(b, s_id(env, "inc10"), tt.int_ty, {.Async}, .Async))
	core_ir.begin_func_locals(b, fn_inc)
	px := t_param(env, b, fn_inc, "x", tt.int_ty)
	core_ir.set_func_body(b, fn_inc, must(core_ir.emit_binary(
		b, .Add_Int, t_lg(b, px, tt.int_ty), t_ci(b, tt, 10), tt.int_ty,
	)))
	fn_par := must(core_ir.reserve_func(b, s_id(env, "f_par"), tt.list_int, {.Async}, .Async))
	xs := must(core_ir.emit_list_new(b, []base.Core_Id{
		t_ci(b, tt, 1), t_ci(b, tt, 2), t_ci(b, tt, 3),
	}, tt.list_int))
	par_n := must(core_ir.emit_async_prim(
		b, .Parallel, []base.Core_Id{xs, t_ci(b, tt, 2), t_fn_ref(b, tt, fn_inc)}, tt.list_int,
	))
	core_ir.set_func_body(b, fn_par, par_n)
	return fn_sem, fn_par
}

@(test)
test_async_race_all_chan_retry_sem_parallel_and_tiebreak :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	env_trap(&env)
	b: core_ir.Core_Builder
	tt := init_mod(&env, &b, "async2_mod")
	defer core_ir.builder_destroy(&b)
	fn_race := build_async_race_func(&env, &b, tt)
	fn_chan := build_async_chan_func(&env, &b, tt)
	fn_retry, fn_tie := build_async_retry_and_tiebreak_funcs(&env, &b, tt)
	fn_sem, fn_par := build_async_sem_and_parallel_funcs(&env, &b, tt)
	mod := core_ir.builder_finish(&b)

	r_race := run_verified_fn(t, &env, &mod, fn_race)
	r_chan := run_verified_fn(t, &env, &mod, fn_chan)
	r_retry := run_verified_fn(t, &env, &mod, fn_retry)
	r_tie := run_verified_fn(t, &env, &mod, fn_tie)
	r_sem := run_verified_fn(t, &env, &mod, fn_sem)
	r_par := run_verified_fn(t, &env, &mod, fn_par)
	env_untrap(&env)

	testing.expect_value(t, r_race.outcome, T0_Outcome.Ok)
	testing.expect_value(t, r_race.value.data.int_val, i64(42))
	testing.expect_value(t, r_race.stdout, "Some(42)\nloser_clean\n[99, 42]\nloser_clean\n")
	testing.expect_value(t, r_chan.outcome, T0_Outcome.Ok)
	testing.expect_value(t, r_chan.value.data.int_val, i64(60))
	testing.expect_value(t, r_retry.outcome, T0_Outcome.Ok)
	testing.expect_value(t, r_retry.value.data.int_val, i64(20))
	testing.expect_value(t, r_retry.stdout, "77\n")
	testing.expect_value(t, r_tie.outcome, T0_Outcome.Ok)
	testing.expect_value(t, r_tie.stdout, "first\nsecond\n")
	testing.expect_value(t, r_sem.outcome, T0_Outcome.Ok)
	testing.expect_value(t, r_sem.stdout, "10\n20\n")
	testing.expect_value(t, r_par.outcome, T0_Outcome.Ok)
	testing.expect_value(t, len(r_par.value.data.list_val.elems), 3)
	testing.expect_value(t, r_par.value.data.list_val.elems[0].data.int_val, i64(11))
	testing.expect_value(t, r_par.value.data.list_val.elems[1].data.int_val, i64(12))
	testing.expect_value(t, r_par.value.data.list_val.elems[2].data.int_val, i64(13))
}

@(test)
test_float_midpoint_format_rounding :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	Case :: struct {
		val:  f64,
		spec: string,
		want: string,
	}
	cases := [?]Case{
		{0.125, ".2", "0.13"},
		{0.375, ".2", "0.38"},
		{0.625, ".2", "0.63"},
		{0.875, ".2", "0.88"},
		{-0.125, ".2", "-0.13"},
		{0.5, ".0", "1"},
		{2.5, ".0", "3"},
		{-2.5, ".0", "-3"},
		{1.005, ".2", "1.00"},
		{0.005, ".2", "0.01"},
		{1.25, ".1", "1.3"},
		{2.25, ".1", "2.3"},
		{0.0, ".2", "0.00"},
	}

	env_trap(&env)
	out: base.Byte_Builder
	base.builder_init(&out, env.out_alloc)
	defer base.builder_destroy(&out)
	for c in cases {
		out.len_bytes = 0
		ok := format_val_with_spec(nil, val_float(c.val), c.spec, env.scratch, &out)
		got := base.get_builder_string(&out)
		env_untrap(&env)
		testing.expect(t, ok)
		testing.expect_value(t, got, c.want)
		env_trap(&env)
	}
	env_untrap(&env)
}
