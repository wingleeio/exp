#+build !wasm32
package t0

import "core:math"
import "core:mem"
import "core:testing"
import "exp:base"
import "exp:core_ir"

@(private = "package")
Test_Env :: struct {
	saved_alloc: mem.Allocator,
	trap:        base.Trap_Allocator,
	build_cnt:   base.Counting_Allocator,
	intern_cnt:  base.Counting_Allocator,
	out_cnt:     base.Counting_Allocator,
	eval_va:     base.Virtual_Arena,
	scratch_va:  base.Virtual_Arena,
	interner:    base.String_Interner,
	build_alloc: mem.Allocator,
	eval_alloc:  mem.Allocator,
	scratch:     mem.Allocator,
	out_alloc:   mem.Allocator,
}

@(private = "package")
Test_Types :: struct {
	unit_ty:  base.Type_Id,
	never_ty: base.Type_Id,
	bool_ty:  base.Type_Id,
	int_ty:   base.Type_Id,
	float_ty: base.Type_Id,
	str_ty:   base.Type_Id,
	bytes_ty: base.Type_Id,
	opt_int:  base.Type_Id,
	opt_str:  base.Type_Id,
	list_int: base.Type_Id,
	list_str: base.Type_Id,
	vec_int:  base.Type_Id,
	map_si:   base.Type_Id,
	ref_int:  base.Type_Id,
	err_a:    base.Type_Id,
	err_b:    base.Type_Id,
	err_u:    base.Type_Id,
	chan_int: base.Type_Id,
	sem_ty:   base.Type_Id,
	fib_int:  base.Type_Id,
}

@(private = "package")
env_init :: proc(t: ^testing.T, env: ^Test_Env) {
	env^ = Test_Env{saved_alloc = context.allocator}
	base.counting_allocator_init(&env.build_cnt, env.saved_alloc, true)
	base.counting_allocator_init(&env.intern_cnt, env.saved_alloc, true)
	base.counting_allocator_init(&env.out_cnt, env.saved_alloc, true)
	e1 := base.virtual_arena_init(&env.eval_va, 16 * 1024 * 1024, true)
	e2 := base.virtual_arena_init(&env.scratch_va, 4 * 1024 * 1024, true)
	testing.expect(t, e1 == nil && e2 == nil)
	env.build_alloc = base.counting_allocator(&env.build_cnt)
	env.eval_alloc = base.virtual_arena_allocator(&env.eval_va)
	env.scratch = base.virtual_arena_allocator(&env.scratch_va)
	env.out_alloc = base.counting_allocator(&env.out_cnt)
	base.interner_init(&env.interner, base.counting_allocator(&env.intern_cnt))
}

@(private = "package")
env_destroy :: proc(t: ^testing.T, env: ^Test_Env) {
	context.allocator = env.saved_alloc
	base.interner_destroy(&env.interner)
	base.virtual_arena_destroy(&env.scratch_va)
	base.virtual_arena_destroy(&env.eval_va)
	testing.expect_value(t, env.trap.attempt_count, u64(0))
	testing.expect_value(t, env.build_cnt.live_bytes, u64(0))
	testing.expect_value(t, env.intern_cnt.live_bytes, u64(0))
	testing.expect_value(t, env.out_cnt.live_bytes, u64(0))
}

@(private = "package")
env_trap :: proc(env: ^Test_Env) {
	context.allocator = base.trap_allocator(&env.trap)
}

@(private = "package")
env_untrap :: proc(env: ^Test_Env) {
	context.allocator = env.saved_alloc
}

@(private = "package")
s_id :: proc(env: ^Test_Env, text: string) -> base.Str_Id {
	id, ok := base.intern_string(&env.interner, text)
	assert(ok)
	return id
}

@(private = "package")
must :: proc(v: $T, ok: bool) -> T {
	assert(ok)
	return v
}

@(private = "package")
t_add_ty :: proc(b: ^core_ir.Core_Builder, desc: core_ir.Core_Type_Desc) -> base.Type_Id {
	return must(core_ir.add_type(b, desc))
}

@(private = "package")
t_param :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	fn_id: base.Func_Id,
	name: string,
	ty: base.Type_Id,
) -> core_ir.Local_Id {
	return must(core_ir.add_func_param(b, fn_id, core_ir.Core_Local{
		name = s_id(env, name), type_id = ty,
	}))
}

@(private = "package")
t_local :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	fn_id: base.Func_Id,
	name: string,
	ty: base.Type_Id,
) -> core_ir.Local_Id {
	return must(core_ir.add_func_local(b, fn_id, core_ir.Core_Local{
		name = s_id(env, name), type_id = ty,
	}))
}

@(private = "package")
t_ci :: proc(b: ^core_ir.Core_Builder, tt: Test_Types, v: i64) -> base.Core_Id {
	return must(core_ir.emit_const_int(b, tt.int_ty, v))
}

@(private = "package")
t_cs :: proc(b: ^core_ir.Core_Builder, tt: Test_Types, s: string) -> base.Core_Id {
	return must(core_ir.emit_const_string(b, tt.str_ty, s))
}

@(private = "package")
t_cb :: proc(b: ^core_ir.Core_Builder, tt: Test_Types, v: bool) -> base.Core_Id {
	return must(core_ir.emit_const_bool(b, tt.bool_ty, v))
}

@(private = "package")
t_cu :: proc(b: ^core_ir.Core_Builder, tt: Test_Types) -> base.Core_Id {
	return must(core_ir.emit_const_unit(b, tt.unit_ty))
}

@(private = "package")
t_lg :: proc(b: ^core_ir.Core_Builder, loc: core_ir.Local_Id, ty: base.Type_Id) -> base.Core_Id {
	return must(core_ir.emit_local_get(b, loc, ty))
}

@(private = "package")
t_fn_ref :: proc(b: ^core_ir.Core_Builder, tt: Test_Types, fn_id: base.Func_Id) -> base.Core_Id {
	return must(core_ir.emit_node(b, .Fn_Ref, tt.int_ty, core_ir.Core_Node_Data{a = u32(fn_id)}))
}

@(private = "package")
init_mod :: proc(env: ^Test_Env, b: ^core_ir.Core_Builder, name: string) -> Test_Types {
	ok := core_ir.builder_init(
		b, env.build_alloc, &env.interner, base.Module_Id(1), s_id(env, name),
	)
	assert(ok)
	tt: Test_Types
	tt.unit_ty = must(core_ir.add_prim_type(b, .Unit, s_id(env, "Unit")))
	tt.never_ty = must(core_ir.add_prim_type(b, .Never, s_id(env, "Never")))
	tt.bool_ty = must(core_ir.add_prim_type(b, .Bool, s_id(env, "Bool")))
	tt.int_ty = must(core_ir.add_prim_type(b, .Int, s_id(env, "Int")))
	tt.float_ty = must(core_ir.add_prim_type(b, .Float, s_id(env, "Float")))
	tt.str_ty = must(core_ir.add_prim_type(b, .String, s_id(env, "String")))
	tt.bytes_ty = must(core_ir.add_prim_type(b, .Bytes, s_id(env, "Bytes")))
	tt.opt_int = t_add_ty(b, core_ir.Core_Type_Desc{kind = .Option, elem_type = tt.int_ty})
	tt.opt_str = t_add_ty(b, core_ir.Core_Type_Desc{kind = .Option, elem_type = tt.str_ty})
	tt.list_int = t_add_ty(b, core_ir.Core_Type_Desc{kind = .List, elem_type = tt.int_ty})
	tt.list_str = t_add_ty(b, core_ir.Core_Type_Desc{kind = .List, elem_type = tt.str_ty})
	tt.vec_int = t_add_ty(b, core_ir.Core_Type_Desc{kind = .Vector, elem_type = tt.int_ty})
	tt.map_si = t_add_ty(b, core_ir.Core_Type_Desc{
		kind = .Map, elem_type = tt.str_ty, value_type = tt.int_ty,
	})
	tt.ref_int = t_add_ty(b, core_ir.Core_Type_Desc{kind = .Ref, elem_type = tt.int_ty})
	c_a := [2]core_ir.Core_Ctor_Desc{
		{name = s_id(env, "NotFound"), tag = 0},
		{name = s_id(env, "Bad"), tag = 1},
	}
	cs_a, cl_a, ok_a := core_ir.add_type_ctors(b, c_a[:])
	assert(ok_a)
	tt.err_a = t_add_ty(b, core_ir.Core_Type_Desc{
		kind = .Variant, name = s_id(env, "ErrA"), ctors_start = cs_a, ctors_len = cl_a,
	})
	tt.err_b = t_add_ty(b, core_ir.Core_Type_Desc{
		kind = .Variant, name = s_id(env, "ErrB"), ctors_start = cs_a, ctors_len = cl_a,
	})
	tt.err_u = t_add_ty(b, core_ir.Core_Type_Desc{kind = .Error_Union, name = s_id(env, "Error")})
	tt.chan_int = t_add_ty(b, core_ir.Core_Type_Desc{kind = .Channel, elem_type = tt.int_ty})
	tt.sem_ty = must(core_ir.add_prim_type(b, .Semaphore, s_id(env, "Semaphore")))
	tt.fib_int = t_add_ty(b, core_ir.Core_Type_Desc{kind = .Fiber, elem_type = tt.int_ty})
	return tt
}

@(private = "package")
emit_print :: proc(b: ^core_ir.Core_Builder, tt: Test_Types, expr: base.Core_Id) -> base.Core_Id {
	return must(core_ir.emit_node(b, .Print_Val, tt.unit_ty, core_ir.Core_Node_Data{a = u32(expr)}))
}

@(private = "package")
emit_print_str :: proc(b: ^core_ir.Core_Builder, tt: Test_Types, text: string) -> base.Core_Id {
	return emit_print(b, tt, t_cs(b, tt, text))
}

@(private = "package")
emit_fmt :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	tt: Test_Types,
	expr: base.Core_Id,
	spec: string,
) -> base.Core_Id {
	spec_id := s_id(env, spec) if len(spec) > 0 else base.INVALID_STR
	return must(core_ir.emit_node(
		b, .String_Format, tt.str_ty, core_ir.Core_Node_Data{a = u32(expr), b = u32(spec_id)},
	))
}

@(private = "package")
emit_extra_op :: proc(
	b: ^core_ir.Core_Builder,
	op: core_ir.Core_Op,
	kind_u32: u32,
	args: []base.Core_Id,
	ret_ty: base.Type_Id,
) -> base.Core_Id {
	buf: [16]u32
	assert(len(args) + 1 <= len(buf))
	buf[0] = u32(len(args))
	for a, i in args {
		buf[i + 1] = u32(a)
	}
	st := must(core_ir.push_extra(b, buf[:len(args) + 1]))
	return must(core_ir.emit_node(b, op, ret_ty, core_ir.Core_Node_Data{a = st, b = kind_u32}))
}

@(private = "package")
run_verified_fn :: proc(
	t: ^testing.T,
	env: ^Test_Env,
	mod: ^core_ir.Core_Module,
	fn_id: base.Func_Id,
	args: []Val = nil,
	cfg: T0_Config = DEFAULT_T0_CONFIG,
) -> T0_Result {
	vr := core_ir.verify_module(mod, env.scratch)
	if !vr.ok {
		env_untrap(env)
		testing.expectf(
			t, vr.ok, "verify failed: %v fn=%v node=%v", vr.reason, vr.func_id, vr.node_id,
		)
		env_trap(env)
		return T0_Result{outcome = .Defect}
	}
	out: base.Byte_Builder
	base.builder_init(&out, env.out_alloc)
	defer base.builder_destroy(&out)
	res := t0_eval_func_with_args(mod, fn_id, args, env.eval_alloc, &out, env.scratch, cfg)
	cloned_stdout, _ := t0_clone_string(env.eval_alloc, res.stdout)
	res.stdout = cloned_stdout
	_ = t
	return res
}

@(private = "file")
build_int64_test_funcs :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	tt: Test_Types,
) -> (base.Func_Id, base.Func_Id, base.Func_Id, base.Func_Id) {
	g2 := must(core_ir.add_global(b, s_id(env, "G2"), tt.int_ty, t_ci(b, tt, 100)))
	g2_ref := must(core_ir.emit_node(b, .Global_Ref, tt.int_ty, core_ir.Core_Node_Data{a = u32(g2)}))
	g1_init := must(core_ir.emit_binary(b, .Add_Int, g2_ref, t_ci(b, tt, 23), tt.int_ty))
	g1 := must(core_ir.add_global(b, s_id(env, "G1"), tt.int_ty, g1_init))

	fn_ok := must(core_ir.reserve_func(b, s_id(env, "ok_arith"), tt.int_ty))
	core_ir.begin_func_locals(b, fn_ok)
	cmax := t_ci(b, tt, max(i64))
	cmin := t_ci(b, tt, min(i64))
	c1 := t_ci(b, tt, 1)
	cm1 := t_ci(b, tt, -1)
	w_add := must(core_ir.emit_binary(b, .Add_Wrap, cmax, c1, tt.int_ty))
	w_sub := must(core_ir.emit_binary(b, .Sub_Wrap, cmin, c1, tt.int_ty))
	ushr := must(core_ir.emit_binary(b, .Ushr, cm1, c1, tt.int_ty))
	ashr := must(core_ir.emit_binary(b, .Shr, cm1, c1, tt.int_ty))
	trap_n := must(core_ir.emit_node(
		b, .Defect_Trap, tt.bool_ty, core_ir.Core_Node_Data{a = u32(core_ir.Defect_Kind.Panic)},
	))
	sc_and := must(core_ir.emit_binary(b, .And_Bool, t_cb(b, tt, false), trap_n, tt.bool_ty))
	sc_or := must(core_ir.emit_binary(b, .Or_Bool, t_cb(b, tt, true), trap_n, tt.bool_ty))
	g1_ref := must(core_ir.emit_node(b, .Global_Ref, tt.int_ty, core_ir.Core_Node_Data{a = u32(g1)}))
	stmts := [7]base.Core_Id{
		emit_print(b, tt, w_add), emit_print(b, tt, w_sub), emit_print(b, tt, ushr),
		emit_print(b, tt, ashr), emit_print(b, tt, sc_and), emit_print(b, tt, sc_or), g1_ref,
	}
	core_ir.set_func_body(b, fn_ok, must(core_ir.emit_seq(b, stmts[:], tt.int_ty)))

	fn_ovf := must(core_ir.reserve_func(b, s_id(env, "ovf"), tt.int_ty))
	core_ir.set_func_body(b, fn_ovf, must(core_ir.emit_binary(b, .Add_Int, cmax, c1, tt.int_ty)))

	fn_div0 := must(core_ir.reserve_func(b, s_id(env, "div0"), tt.int_ty))
	div0_e := must(core_ir.emit_binary(b, .Div_Int, c1, t_ci(b, tt, 0), tt.int_ty))
	core_ir.set_func_body(b, fn_div0, div0_e)

	fn_min_div := must(core_ir.reserve_func(b, s_id(env, "min_div"), tt.int_ty))
	core_ir.set_func_body(b, fn_min_div, must(core_ir.emit_binary(b, .Div_Int, cmin, cm1, tt.int_ty)))
	return fn_ok, fn_ovf, fn_div0, fn_min_div
}

@(test)
test_int64_arithmetic_traps_wrapping_and_globals :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	env_trap(&env)
	b: core_ir.Core_Builder
	tt := init_mod(&env, &b, "int_mod")
	defer core_ir.builder_destroy(&b)
	fn_ok, fn_ovf, fn_div0, fn_min_div := build_int64_test_funcs(&env, &b, tt)
	mod := core_ir.builder_finish(&b)

	r_ok := run_verified_fn(t, &env, &mod, fn_ok)
	r_ovf := run_verified_fn(t, &env, &mod, fn_ovf)
	r_div0 := run_verified_fn(t, &env, &mod, fn_div0)
	r_mdiv := run_verified_fn(t, &env, &mod, fn_min_div)
	env_untrap(&env)

	testing.expect_value(t, r_ok.outcome, T0_Outcome.Ok)
	testing.expect_value(t, r_ok.value.data.int_val, i64(123))
	expected := "-9223372036854775808\n9223372036854775807\n9223372036854775807\n-1\nfalse\ntrue\n"
	testing.expect_value(t, r_ok.stdout, expected)
	testing.expect_value(t, r_ovf.outcome, T0_Outcome.Defect)
	testing.expect_value(t, r_ovf.defect_kind, core_ir.Defect_Kind.Int_Overflow)
	testing.expect_value(t, r_div0.outcome, T0_Outcome.Defect)
	testing.expect_value(t, r_div0.defect_kind, core_ir.Defect_Kind.Div_By_Zero)
	testing.expect_value(t, r_mdiv.outcome, T0_Outcome.Defect)
	testing.expect_value(t, r_mdiv.defect_kind, core_ir.Defect_Kind.Int_Overflow)
}

@(test)
test_float_canonical_nan_negzero_and_format_specs :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	env_trap(&env)
	b: core_ir.Core_Builder
	tt := init_mod(&env, &b, "fmt_mod")
	defer core_ir.builder_destroy(&b)

	fn_id := must(core_ir.reserve_func(&b, s_id(&env, "main"), tt.unit_ty))
	c0 := must(core_ir.emit_const_float(&b, tt.float_ty, 0.0))
	nan_e := must(core_ir.emit_binary(&b, .Div_Float, c0, c0, tt.float_ty))
	nz_e := must(core_ir.emit_unary(&b, .Neg_Float, c0, tt.float_ty))
	nan_eq := must(core_ir.emit_binary(&b, .Eq_Prim, nan_e, nan_e, tt.bool_ty))
	nan_neq := must(core_ir.emit_binary(&b, .Neq_Prim, nan_e, nan_e, tt.bool_ty))
	nz_eq := must(core_ir.emit_binary(&b, .Eq_Prim, nz_e, c0, tt.bool_ty))
	price := must(core_ir.emit_const_float(&b, tt.float_ty, 19.5))
	small := must(core_ir.emit_const_float(&b, tt.float_ty, 2.0e-3))
	n255 := t_ci(&b, tt, 255)
	s_exp := t_cs(&b, tt, "exp")
	s_hi := t_cs(&b, tt, "hi")
	v42 := t_ci(&b, tt, 42)
	stmts := [14]base.Core_Id{
		emit_print(&b, tt, nan_e),
		emit_print(&b, tt, nan_neq),
		emit_print(&b, tt, nan_eq),
		emit_print(&b, tt, nz_e),
		emit_print(&b, tt, emit_fmt(&env, &b, tt, nz_e, ".2")),
		emit_print(&b, tt, nz_eq),
		emit_print(&b, tt, emit_fmt(&env, &b, tt, small, ".4")),
		emit_print(&b, tt, emit_fmt(&env, &b, tt, price, ".2")),
		emit_print(&b, tt, emit_fmt(&env, &b, tt, n255, "08x")),
		emit_print(&b, tt, emit_fmt(&env, &b, tt, s_exp, ">10")),
		emit_print(&b, tt, emit_fmt(&env, &b, tt, s_hi, "<6")),
		emit_print(&b, tt, emit_fmt(&env, &b, tt, v42, "?")),
		emit_print(&b, tt, emit_fmt(&env, &b, tt, s_hi, "?")),
		t_cu(&b, tt),
	}
	core_ir.set_func_body(&b, fn_id, must(core_ir.emit_seq(&b, stmts[:], tt.unit_ty)))
	mod := core_ir.builder_finish(&b)
	res := run_verified_fn(t, &env, &mod, fn_id)

	nan_val := val_float(math.nan_f64())
	nan_bits := transmute(u64)nan_val.data.float_val
	env_untrap(&env)

	testing.expect_value(t, res.outcome, T0_Outcome.Ok)
	testing.expect_value(t, nan_bits, base.CANONICAL_NAN_BITS)
	expected := "NaN\ntrue\nfalse\n-0\n-0.00\ntrue\n" +
		"0.0020\n19.50\n000000ff\n       exp\nhi    \n42\n\"hi\"\n"
	testing.expect_value(t, res.stdout, expected)
}

@(private = "file")
build_records_maps_body :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	tt: Test_Types,
	fn_id: base.Func_Id,
) {
	fa := s_id(env, "a")
	fb := s_id(env, "b")
	flds := [2]core_ir.Core_Type_Field{
		{name = fa, type_id = tt.int_ty},
		{name = fb, type_id = tt.int_ty},
	}
	fs, fl, f_ok := core_ir.add_type_fields(b, flds[:])
	assert(f_ok)
	rec_ty := t_add_ty(b, core_ir.Core_Type_Desc{
		kind = .Record, fields_start = fs, fields_len = fl,
	})
	l_r := t_local(env, b, fn_id, "r", rec_ty)
	l_r2 := t_local(env, b, fn_id, "r2", rec_ty)
	l_kv := t_local(env, b, fn_id, "kv", tt.unit_ty)
	r_args := [2]base.Core_Id{t_ci(b, tt, 1), t_ci(b, tt, 2)}
	r_new := must(core_ir.emit_record_new(b, r_args[:], rec_ty))
	b_r := must(core_ir.emit_let_bind(b, l_r, r_new, tt.unit_ty))
	ext_ex := must(core_ir.push_extra(b, []u32{u32(t_lg(b, l_r, rec_ty)), u32(t_ci(b, tt, 99))}))
	r_ext := must(core_ir.emit_node(
		b, .Record_Extend, rec_ty, core_ir.Core_Node_Data{a = ext_ex, b = u32(fa)},
	))
	b_r2 := must(core_ir.emit_let_bind(b, l_r2, r_ext, tt.unit_ty))
	r2_a := must(core_ir.emit_record_get(
		b, t_lg(b, l_r2, rec_ty), fa, core_ir.OPEN_FIELD_INDEX, tt.int_ty,
	))
	r_rest := must(core_ir.emit_node(b, .Record_Restrict, rec_ty, core_ir.Core_Node_Data{
		a = u32(t_lg(b, l_r2, rec_ty)), b = u32(fa),
	}))
	rest_a := must(core_ir.emit_record_get(b, r_rest, fa, core_ir.OPEN_FIELD_INDEX, tt.int_ty))
	m_ex := must(core_ir.push_extra(b, []u32{
		u32(base.INVALID_FUNC),
		u32(t_cs(b, tt, "c")), u32(t_ci(b, tt, 3)),
		u32(t_cs(b, tt, "a")), u32(t_ci(b, tt, 1)),
		u32(t_cs(b, tt, "b")), u32(t_ci(b, tt, 2)),
	}))
	m_new := must(core_ir.emit_node(b, .Map_New, tt.map_si, core_ir.Core_Node_Data{a = m_ex, b = 3}))
	lp_m := must(core_ir.emit_loop_for_each(
		b, l_kv, m_new, emit_print(b, tt, t_lg(b, l_kv, tt.unit_ty)), tt.unit_ty,
	))
	stmts := [6]base.Core_Id{
		b_r, b_r2, emit_print(b, tt, r2_a), emit_print(b, tt, rest_a), lp_m, t_cu(b, tt),
	}
	core_ir.set_func_body(b, fn_id, must(core_ir.emit_seq(b, stmts[:], tt.unit_ty)))
}

@(test)
test_records_scoped_labels_and_sorted_maps :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	env_trap(&env)
	b: core_ir.Core_Builder
	tt := init_mod(&env, &b, "rec_map_mod")
	defer core_ir.builder_destroy(&b)
	fn_id := must(core_ir.reserve_func(&b, s_id(&env, "main"), tt.unit_ty))
	core_ir.begin_func_locals(&b, fn_id)
	build_records_maps_body(&env, &b, tt, fn_id)
	mod := core_ir.builder_finish(&b)
	res := run_verified_fn(t, &env, &mod, fn_id)
	env_untrap(&env)

	testing.expect_value(t, res.outcome, T0_Outcome.Ok)
	testing.expect_value(t, res.stdout, "99\n1\n(\"a\", 1)\n(\"b\", 2)\n(\"c\", 3)\n")
}

@(private = "file")
build_tail_sum_func :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	tt: Test_Types,
) -> base.Func_Id {
	fn_sum := must(core_ir.reserve_func(b, s_id(env, "sumDown"), tt.int_ty))
	core_ir.begin_func_locals(b, fn_sum)
	pn := t_param(env, b, fn_sum, "n", tt.int_ty)
	pacc := t_param(env, b, fn_sum, "acc", tt.int_ty)
	cond := must(core_ir.emit_binary(b, .Lte_Int, t_lg(b, pn, tt.int_ty), t_ci(b, tt, 0), tt.bool_ty))
	next_n := must(core_ir.emit_binary(b, .Sub_Int, t_lg(b, pn, tt.int_ty), t_ci(b, tt, 1), tt.int_ty))
	next_a := must(core_ir.emit_binary(
		b, .Add_Int, t_lg(b, pacc, tt.int_ty), t_lg(b, pn, tt.int_ty), tt.int_ty,
	))
	rec_args := [2]base.Core_Id{next_n, next_a}
	tail_call := must(core_ir.emit_call_direct(
		b, fn_sum, rec_args[:], nil, tt.int_ty, {.Is_Tail_Call},
	))
	body := must(core_ir.emit_if(b, cond, t_lg(b, pacc, tt.int_ty), tail_call, tt.int_ty))
	core_ir.set_func_body(b, fn_sum, body)
	return fn_sum
}

@(test)
test_25k_tail_recursion_o1_stack_and_limits :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	env_trap(&env)
	b: core_ir.Core_Builder
	tt := init_mod(&env, &b, "tail_mod")
	defer core_ir.builder_destroy(&b)

	fn_sum := build_tail_sum_func(&env, &b, tt)
	fn_nontail := must(core_ir.reserve_func(&b, s_id(&env, "boom"), tt.int_ty))
	core_ir.begin_func_locals(&b, fn_nontail)
	pn := t_param(&env, &b, fn_nontail, "n", tt.int_ty)
	args1 := [1]base.Core_Id{t_lg(&b, pn, tt.int_ty)}
	nt_call := must(core_ir.emit_call_direct(&b, fn_nontail, args1[:], nil, tt.int_ty))
	core_ir.set_func_body(&b, fn_nontail, nt_call)

	fn_inf := must(core_ir.reserve_func(&b, s_id(&env, "inf"), tt.unit_ty))
	inf_n := must(core_ir.emit_node(
		&b, .Loop_Infinite, tt.unit_ty, core_ir.Core_Node_Data{a = u32(t_cu(&b, tt))},
	))
	core_ir.set_func_body(&b, fn_inf, inf_n)

	mod := core_ir.builder_finish(&b)
	small_cfg := T0_Config{max_frames = 16, max_steps = MAX_T0_STEPS}
	sum_args := [2]Val{val_int(25_000), val_int(0)}
	r_tail := run_verified_fn(t, &env, &mod, fn_sum, sum_args[:], small_cfg)
	boom_args := [1]Val{val_int(1)}
	r_so := run_verified_fn(t, &env, &mod, fn_nontail, boom_args[:], small_cfg)
	fuel_cfg := T0_Config{max_frames = 64, max_steps = 500}
	r_fuel := run_verified_fn(t, &env, &mod, fn_inf, nil, fuel_cfg)
	env_untrap(&env)

	testing.expect_value(t, r_tail.outcome, T0_Outcome.Ok)
	testing.expect_value(t, r_tail.value.data.int_val, i64(312_512_500))
	testing.expect_value(t, r_so.outcome, T0_Outcome.Stack_Overflow)
	testing.expect_value(t, r_fuel.outcome, T0_Outcome.Fuel_Exhausted)
}

@(private = "file")
build_try_finally_cases :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	tt: Test_Types,
) -> (base.Func_Id, base.Func_Id, base.Func_Id) {
	fn_ret := must(core_ir.reserve_func(b, s_id(env, "tf_ret"), tt.int_ty))
	ret_42 := must(core_ir.emit_node(
		b, .Return_Val, tt.never_ty, core_ir.Core_Node_Data{a = u32(t_ci(b, tt, 42))},
	))
	in_tf := must(core_ir.emit_try_finally(b, ret_42, emit_print_str(b, tt, "inner"), tt.int_ty))
	out_tf := must(core_ir.emit_try_finally(b, in_tf, emit_print_str(b, tt, "outer"), tt.int_ty))
	core_ir.set_func_body(b, fn_ret, out_tf)

	fn_brk := must(core_ir.reserve_func(b, s_id(env, "tf_brk"), tt.unit_ty))
	brk := must(core_ir.emit_node(b, .Break_Loop, tt.unit_ty))
	tf_b := must(core_ir.emit_try_finally(b, brk, emit_print_str(b, tt, "loop_clean"), tt.unit_ty))
	lp := must(core_ir.emit_node(b, .Loop_Infinite, tt.unit_ty, core_ir.Core_Node_Data{a = u32(tf_b)}))
	core_ir.set_func_body(b, fn_brk, lp)

	fn_def := must(core_ir.reserve_func(b, s_id(env, "tf_def"), tt.int_ty))
	panic_n := must(core_ir.emit_node(b, .Defect_Trap, tt.never_ty, core_ir.Core_Node_Data{
		a = u32(core_ir.Defect_Kind.Panic), b = u32(t_cs(b, tt, "boom")),
	}))
	in_d := must(core_ir.emit_try_finally(b, panic_n, emit_print_str(b, tt, "def_in"), tt.int_ty))
	out_d := must(core_ir.emit_try_finally(b, in_d, emit_print_str(b, tt, "def_out"), tt.int_ty))
	core_ir.set_func_body(b, fn_def, out_d)
	return fn_ret, fn_brk, fn_def
}

@(test)
test_try_finally_lifo_across_exits :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	env_trap(&env)
	b: core_ir.Core_Builder
	tt := init_mod(&env, &b, "tf_mod")
	defer core_ir.builder_destroy(&b)
	fn_ret, fn_brk, fn_def := build_try_finally_cases(&env, &b, tt)
	mod := core_ir.builder_finish(&b)

	r_ret := run_verified_fn(t, &env, &mod, fn_ret)
	r_brk := run_verified_fn(t, &env, &mod, fn_brk)
	r_def := run_verified_fn(t, &env, &mod, fn_def)
	env_untrap(&env)

	testing.expect_value(t, r_ret.outcome, T0_Outcome.Ok)
	testing.expect_value(t, r_ret.value.data.int_val, i64(42))
	testing.expect_value(t, r_ret.stdout, "inner\nouter\n")
	testing.expect_value(t, r_brk.outcome, T0_Outcome.Ok)
	testing.expect_value(t, r_brk.stdout, "loop_clean\n")
	testing.expect_value(t, r_def.outcome, T0_Outcome.Defect)
	testing.expect_value(t, r_def.defect_kind, core_ir.Defect_Kind.Panic)
	testing.expect_value(t, r_def.defect_msg, "boom")
	testing.expect_value(t, r_def.stdout, "def_in\ndef_out\n")
}

@(private = "file")
build_fail_and_error_union_mod :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	tt: Test_Types,
) -> base.Func_Id {
	eff_ops := [1]core_ir.Core_Effect_Op_Desc{{
		name = s_id(env, "raise"), ret_type = tt.never_ty, is_abortive = true,
	}}
	eff_fail := must(core_ir.add_effect(b, s_id(env, "Fail"), eff_ops[:], .Abortive))
	hdl_ty := t_add_ty(b, core_ir.Core_Type_Desc{
		kind = .Handler, handler_effect_id = eff_fail, handler_shape = .Abortive,
	})

	cl_all := must(core_ir.reserve_func(b, s_id(env, "catch_all"), tt.int_ty, {.Fail}, .Fail))
	core_ir.begin_func_locals(b, cl_all)
	p_eu := t_param(env, b, cl_all, "e", tt.err_u)
	is_t1 := must(core_ir.emit_node(b, .Error_Match_Tag, tt.bool_ty, core_ir.Core_Node_Data{
		a = u32(t_lg(b, p_eu, tt.err_u)), b = 1,
	}))
	reraise := must(core_ir.emit_perform_fail(b, t_lg(b, p_eu, tt.err_u), tt.err_u, tt.never_ty))
	cl_body := must(core_ir.emit_if(b, is_t1, t_ci(b, tt, 777), reraise, tt.int_ty))
	core_ir.set_func_body(b, cl_all, cl_body)

	cl_a := must(core_ir.reserve_func(b, s_id(env, "catch_a"), tt.int_ty))
	core_ir.begin_func_locals(b, cl_a)
	_ = t_param(env, b, cl_a, "e", tt.err_a)
	core_ir.set_func_body(b, cl_a, t_ci(b, tt, 999))

	cls1 := [1]core_ir.Core_Handler_Clause{{op_index = 0, clause_fn = cl_all}}
	h_all := must(core_ir.add_handler(b, s_id(env, "HAll"), eff_fail, .Abortive, cls1[:]))
	cls2 := [1]core_ir.Core_Handler_Clause{{op_index = 0, clause_fn = cl_a}}
	h_a := must(core_ir.add_handler(b, s_id(env, "HA"), eff_fail, .Abortive, cls2[:]))

	fn_main := must(core_ir.reserve_func(b, s_id(env, "main"), tt.int_ty))
	core_ir.begin_func_locals(b, fn_main)
	l_c1 := t_local(env, b, fn_main, "c1", hdl_ty)
	l_c2 := t_local(env, b, fn_main, "c2", hdl_ty)
	v_a0 := must(core_ir.emit_variant_new(b, 0, nil, tt.err_a))
	raise_a0 := must(core_ir.emit_perform_fail(b, v_a0, tt.err_a, tt.never_ty))
	tf_b := must(core_ir.emit_try_finally(b, raise_a0, emit_print_str(b, tt, "fail_clean"), tt.int_ty))
	h1_e := must(core_ir.emit_handler_new(b, h_all, nil, hdl_ty))
	b_in := [1]core_ir.Handle_Binding{{cap_local = l_c1, handler_expr = h1_e}}
	hs_in := must(core_ir.emit_handle_scope(
		b, .Abortive, tf_b, b_in[:], base.INVALID_FUNC, tt.int_ty, {.Fail}, .Fail,
	))
	h2_e := must(core_ir.emit_handler_new(b, h_a, nil, hdl_ty))
	b_out := [1]core_ir.Handle_Binding{{cap_local = l_c2, handler_expr = h2_e}}
	hs_out := must(core_ir.emit_handle_scope(
		b, .Abortive, hs_in, b_out[:], base.INVALID_FUNC, tt.int_ty,
	))
	core_ir.set_func_body(b, fn_main, hs_out)
	return fn_main
}

@(test)
test_fail_error_union_catch_all_and_reraise :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	env_trap(&env)
	b: core_ir.Core_Builder
	tt := init_mod(&env, &b, "fail_mod")
	defer core_ir.builder_destroy(&b)
	fn_main := build_fail_and_error_union_mod(&env, &b, tt)
	mod := core_ir.builder_finish(&b)
	res := run_verified_fn(t, &env, &mod, fn_main)
	env_untrap(&env)

	testing.expect_value(t, res.outcome, T0_Outcome.Ok)
	testing.expect_value(t, res.value.data.int_val, i64(999))
	testing.expect_value(t, res.stdout, "fail_clean\n")
}

@(private = "file")
build_multishot_choose_mod :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	tt: Test_Types,
) -> base.Func_Id {
	eff_ops := [1]core_ir.Core_Effect_Op_Desc{{
		name = s_id(env, "pick"), ret_type = tt.int_ty, is_resumable = true, is_multi_shot = true,
	}}
	eff_ch := must(core_ir.add_effect(b, s_id(env, "Choose"), eff_ops[:], .Multi_Shot_Control))
	hdl_ty := t_add_ty(b, core_ir.Core_Type_Desc{
		kind = .Handler, handler_effect_id = eff_ch, handler_shape = .Multi_Shot_Control,
	})

	ret_fn := must(core_ir.reserve_func(b, s_id(env, "wrap_list"), tt.list_int))
	core_ir.begin_func_locals(b, ret_fn)
	pv := t_param(env, b, ret_fn, "v", tt.int_ty)
	l_el := [1]base.Core_Id{t_lg(b, pv, tt.int_ty)}
	core_ir.set_func_body(b, ret_fn, must(core_ir.emit_list_new(b, l_el[:], tt.list_int)))

	cl_fn := must(core_ir.reserve_func(b, s_id(env, "on_pick"), tt.list_int, {.Multi_Shot}, .Cps))
	core_ir.begin_func_locals(b, cl_fn)
	px := t_param(env, b, cl_fn, "x", tt.int_ty)
	py := t_param(env, b, cl_fn, "y", tt.int_ty)
	pk := t_param(env, b, cl_fn, "k", tt.int_ty)
	r1 := must(core_ir.emit_resume_cont(
		b, pk, t_lg(b, px, tt.int_ty), tt.list_int, {.Multi_Shot}, .Cps,
	))
	r2 := must(core_ir.emit_resume_cont(
		b, pk, t_lg(b, py, tt.int_ty), tt.list_int, {.Multi_Shot}, .Cps,
	))
	cat := must(core_ir.emit_node(
		b, .List_Concat, tt.list_int, core_ir.Core_Node_Data{a = u32(r1), b = u32(r2)},
	))
	core_ir.set_func_body(b, cl_fn, cat)

	cls := [1]core_ir.Core_Handler_Clause{{
		op_index = 0, clause_fn = cl_fn, uses_resume = true, is_multi_shot = true,
	}}
	hdl_id := must(core_ir.add_handler(
		b, s_id(env, "AllChoices"), eff_ch, .Multi_Shot_Control, cls[:], ret_fn,
	))

	fn_main := must(core_ir.reserve_func(b, s_id(env, "main"), tt.list_int, {.Multi_Shot}, .Cps))
	core_ir.begin_func_locals(b, fn_main)
	l_cap := t_local(env, b, fn_main, "cap", hdl_ty)
	l_a := t_local(env, b, fn_main, "a", tt.int_ty)
	l_b := t_local(env, b, fn_main, "b", tt.int_ty)
	a_args := [2]base.Core_Id{t_ci(b, tt, 10), t_ci(b, tt, 20)}
	b_args := [2]base.Core_Id{t_ci(b, tt, 1), t_ci(b, tt, 2)}
	p1 := must(core_ir.emit_perform_control(b, l_cap, 0, a_args[:], tt.int_ty, {.Multi_Shot}, .Cps))
	p2 := must(core_ir.emit_perform_control(b, l_cap, 0, b_args[:], tt.int_ty, {.Multi_Shot}, .Cps))
	bind_a := must(core_ir.emit_let_bind(b, l_a, p1, tt.unit_ty))
	bind_b := must(core_ir.emit_let_bind(b, l_b, p2, tt.unit_ty))
	sum := must(core_ir.emit_binary(
		b, .Add_Int, t_lg(b, l_a, tt.int_ty), t_lg(b, l_b, tt.int_ty), tt.int_ty,
	))
	body := must(core_ir.emit_seq(b, []base.Core_Id{bind_a, bind_b, sum}, tt.int_ty))
	h_new := must(core_ir.emit_handler_new(b, hdl_id, nil, hdl_ty))
	binds := [1]core_ir.Handle_Binding{{cap_local = l_cap, handler_expr = h_new}}
	hs := must(core_ir.emit_handle_scope(b, .Multi_Shot_Control, body, binds[:], ret_fn, tt.list_int))
	core_ir.set_func_body(b, fn_main, hs)
	return fn_main
}

@(test)
test_multishot_choose_continuation :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	env_trap(&env)
	b: core_ir.Core_Builder
	tt := init_mod(&env, &b, "choose_mod")
	defer core_ir.builder_destroy(&b)
	fn_main := build_multishot_choose_mod(&env, &b, tt)
	mod := core_ir.builder_finish(&b)
	res := run_verified_fn(t, &env, &mod, fn_main)
	env_untrap(&env)

	testing.expect_value(t, res.outcome, T0_Outcome.Ok)
	testing.expect_value(t, res.value.kind, Val_Kind.List)
	elems := res.value.data.list_val.elems
	testing.expect_value(t, len(elems), 4)
	testing.expect_value(t, elems[0].data.int_val, i64(11))
	testing.expect_value(t, elems[1].data.int_val, i64(12))
	testing.expect_value(t, elems[2].data.int_val, i64(21))
	testing.expect_value(t, elems[3].data.int_val, i64(22))
}

@(private = "file")
build_async_timeout_and_scope_mod :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	tt: Test_Types,
) -> (base.Func_Id, base.Func_Id) {
	fn_slow := must(core_ir.reserve_func(b, s_id(env, "slow"), tt.int_ty, {.Async}, .Async))
	slp500 := must(core_ir.emit_async_prim(b, .Sleep, []base.Core_Id{t_ci(b, tt, 500)}, tt.unit_ty))
	s_seq := must(core_ir.emit_seq(b, []base.Core_Id{slp500, t_ci(b, tt, 42)}, tt.int_ty))
	s_tf := must(core_ir.emit_try_finally(b, s_seq, emit_print_str(b, tt, "slow_clean"), tt.int_ty))
	core_ir.set_func_body(b, fn_slow, s_tf)

	fn_to := must(core_ir.reserve_func(b, s_id(env, "test_timeout"), tt.int_ty, {.Async}, .Async))
	to_args := [2]base.Core_Id{t_ci(b, tt, 100), t_fn_ref(b, tt, fn_slow)}
	to_n := must(core_ir.emit_async_prim(b, .Timeout, to_args[:], tt.opt_int))
	now_n := must(core_ir.emit_async_prim(b, .Now, nil, tt.int_ty))
	to_seq := must(core_ir.emit_seq(b, []base.Core_Id{emit_print(b, tt, to_n), now_n}, tt.int_ty))
	core_ir.set_func_body(b, fn_to, to_seq)

	fn_c1 := must(core_ir.reserve_func(b, s_id(env, "c1"), tt.unit_ty, {.Async}, .Async))
	slp50_1 := must(core_ir.emit_async_prim(b, .Sleep, []base.Core_Id{t_ci(b, tt, 50)}, tt.unit_ty))
	c1_tf := must(core_ir.emit_try_finally(b, slp50_1, emit_print_str(b, tt, "c1_clean"), tt.unit_ty))
	core_ir.set_func_body(b, fn_c1, c1_tf)

	fn_c2 := must(core_ir.reserve_func(b, s_id(env, "c2"), tt.unit_ty, {.Async}, .Async))
	slp50_2 := must(core_ir.emit_async_prim(b, .Sleep, []base.Core_Id{t_ci(b, tt, 50)}, tt.unit_ty))
	c2_tf := must(core_ir.emit_try_finally(b, slp50_2, emit_print_str(b, tt, "c2_clean"), tt.unit_ty))
	core_ir.set_func_body(b, fn_c2, c2_tf)

	fn_c3 := must(core_ir.reserve_func(b, s_id(env, "c3"), tt.unit_ty, {.Async, .Fail}, .Async_Fail))
	slp10 := must(core_ir.emit_async_prim(b, .Sleep, []base.Core_Id{t_ci(b, tt, 10)}, tt.unit_ty))
	v_a1 := must(core_ir.emit_variant_new(b, 1, nil, tt.err_a))
	f_err := must(core_ir.emit_perform_fail(b, v_a1, tt.err_a, tt.never_ty))
	c3_seq := must(core_ir.emit_seq(b, []base.Core_Id{slp10, f_err}, tt.unit_ty))
	core_ir.set_func_body(b, fn_c3, c3_seq)

	fn_sb := must(core_ir.reserve_func(b, s_id(env, "scope_body"), tt.unit_ty, {.Async}, .Async))
	sp1 := must(core_ir.emit_async_prim(b, .Spawn, []base.Core_Id{t_fn_ref(b, tt, fn_c1)}, tt.fib_int))
	sp2 := must(core_ir.emit_async_prim(b, .Spawn, []base.Core_Id{t_fn_ref(b, tt, fn_c2)}, tt.fib_int))
	sp3 := must(core_ir.emit_async_prim(b, .Spawn, []base.Core_Id{t_fn_ref(b, tt, fn_c3)}, tt.fib_int))
	sb_seq := must(core_ir.emit_seq(b, []base.Core_Id{sp1, sp2, sp3, t_cu(b, tt)}, tt.unit_ty))
	core_ir.set_func_body(b, fn_sb, sb_seq)

	fn_sc := must(core_ir.reserve_func(
		b, s_id(env, "test_scope"), tt.unit_ty, {.Async, .Fail}, .Async_Fail,
	))
	sc_n := must(core_ir.emit_async_prim(
		b, .Scope, []base.Core_Id{t_fn_ref(b, tt, fn_sb)}, tt.unit_ty, .Async_Fail,
	))
	core_ir.set_func_body(b, fn_sc, sc_n)
	return fn_to, fn_sc
}

@(test)
test_async_virtual_clock_timeout_and_scope_lifo_cancel :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	env_trap(&env)
	b: core_ir.Core_Builder
	tt := init_mod(&env, &b, "async_mod")
	defer core_ir.builder_destroy(&b)
	fn_to, fn_sc := build_async_timeout_and_scope_mod(&env, &b, tt)
	mod := core_ir.builder_finish(&b)

	r_to := run_verified_fn(t, &env, &mod, fn_to)
	r_sc := run_verified_fn(t, &env, &mod, fn_sc)
	env_untrap(&env)

	testing.expect_value(t, r_to.outcome, T0_Outcome.Ok)
	testing.expect_value(t, r_to.value.data.int_val, i64(100))
	testing.expect_value(t, r_to.stdout, "slow_clean\nNone\n")
	testing.expect_value(t, r_sc.outcome, T0_Outcome.Fail)
	testing.expect_value(t, r_sc.error_tag, u32(1))
	testing.expect_value(t, r_sc.stdout, "c2_clean\nc1_clean\n")
}

@(private = "file")
build_stdlib_ho_and_chan_mod :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	tt: Test_Types,
) -> base.Func_Id {
	fn_gt1 := must(core_ir.reserve_func(b, s_id(env, "gt1"), tt.bool_ty))
	core_ir.begin_func_locals(b, fn_gt1)
	px1 := t_param(env, b, fn_gt1, "x", tt.int_ty)
	gt1_b := must(core_ir.emit_binary(b, .Gt_Int, t_lg(b, px1, tt.int_ty), t_ci(b, tt, 1), tt.bool_ty))
	core_ir.set_func_body(b, fn_gt1, gt1_b)

	fn_sq := must(core_ir.reserve_func(b, s_id(env, "sq"), tt.int_ty))
	core_ir.begin_func_locals(b, fn_sq)
	px2 := t_param(env, b, fn_sq, "x", tt.int_ty)
	sq_b := must(core_ir.emit_binary(
		b, .Mul_Int, t_lg(b, px2, tt.int_ty), t_lg(b, px2, tt.int_ty), tt.int_ty,
	))
	core_ir.set_func_body(b, fn_sq, sq_b)

	fn_add := must(core_ir.reserve_func(b, s_id(env, "add"), tt.int_ty))
	core_ir.begin_func_locals(b, fn_add)
	pa := t_param(env, b, fn_add, "a", tt.int_ty)
	pb := t_param(env, b, fn_add, "b", tt.int_ty)
	add_b := must(core_ir.emit_binary(
		b, .Add_Int, t_lg(b, pa, tt.int_ty), t_lg(b, pb, tt.int_ty), tt.int_ty,
	))
	core_ir.set_func_body(b, fn_add, add_b)

	fn_main := must(core_ir.reserve_func(b, s_id(env, "main"), tt.int_ty))
	core_ir.begin_func_locals(b, fn_main)
	l_ch := t_local(env, b, fn_main, "ch", tt.str_ty)
	xs := must(core_ir.emit_list_new(b, []base.Core_Id{
		t_ci(b, tt, 1), t_ci(b, tt, 2), t_ci(b, tt, 3), t_ci(b, tt, 4),
	}, tt.list_int))
	flt := emit_extra_op(b, .List_Op, u32(core_ir.List_Prim_Kind.Filter), []base.Core_Id{
		xs, t_fn_ref(b, tt, fn_gt1),
	}, tt.list_int)
	mpd := emit_extra_op(b, .List_Op, u32(core_ir.List_Prim_Kind.Map), []base.Core_Id{
		flt, t_fn_ref(b, tt, fn_sq),
	}, tt.list_int)
	fld := emit_extra_op(b, .List_Op, u32(core_ir.List_Prim_Kind.Fold), []base.Core_Id{
		mpd, t_ci(b, tt, 0), t_fn_ref(b, tt, fn_add),
	}, tt.int_ty)
	utf_lp := must(core_ir.emit_loop_for_each(
		b, l_ch, t_cs(b, tt, "aé😀"), emit_print(b, tt, t_lg(b, l_ch, tt.str_ty)), tt.unit_ty,
	))
	m_seq := must(core_ir.emit_seq(b, []base.Core_Id{utf_lp, fld}, tt.int_ty))
	core_ir.set_func_body(b, fn_main, m_seq)
	return fn_main
}

@(test)
test_list_higher_order_and_utf8_scalar_iteration :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	env_trap(&env)
	b: core_ir.Core_Builder
	tt := init_mod(&env, &b, "ho_mod")
	defer core_ir.builder_destroy(&b)
	_ = build_stdlib_ho_and_chan_mod(&env, &b, tt)
	mod := core_ir.builder_finish(&b)
	out: base.Byte_Builder
	base.builder_init(&out, env.out_alloc)
	defer base.builder_destroy(&out)
	res := t0_eval_func_by_name(&mod, "main", env.eval_alloc, &out, env.scratch)
	env_untrap(&env)

	testing.expect_value(t, res.outcome, T0_Outcome.Ok)
	testing.expect_value(t, res.value.data.int_val, i64(29))
	testing.expect_value(t, res.stdout, "a\né\n😀\n")
}

@(private = "file")
build_unbound_list_defect_funcs :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	tt: Test_Types,
) -> [5]base.Func_Id {
	fns: [5]base.Func_Id
	names := [5]string{"ub_llen", "ub_lget", "ub_lset", "ub_lslice", "ub_lpush"}
	for idx := 0; idx < 5; idx += 1 {
		fn_id := must(core_ir.reserve_func(b, s_id(env, names[idx]), tt.int_ty))
		core_ir.begin_func_locals(b, fn_id)
		loc := t_local(env, b, fn_id, "t", tt.list_int)
		lg := t_lg(b, loc, tt.list_int)
		body: base.Core_Id
		if idx == 0 {
			body = must(core_ir.emit_node(b, .List_Len, tt.int_ty, core_ir.Core_Node_Data{a = u32(lg)}))
		} else if idx == 1 {
			body = must(core_ir.emit_node(
				b, .List_Get, tt.int_ty, core_ir.Core_Node_Data{a = u32(lg), b = u32(t_ci(b, tt, 0))},
			))
		} else if idx == 2 {
			body = must(core_ir.emit_list_set(b, lg, t_ci(b, tt, 0), t_ci(b, tt, 1), tt.list_int))
		} else if idx == 3 {
			ex := must(core_ir.push_extra(b, []u32{u32(lg), u32(t_ci(b, tt, 0)), u32(t_ci(b, tt, 1))}))
			body = must(core_ir.emit_node(b, .List_Slice, tt.list_int, core_ir.Core_Node_Data{a = ex}))
		} else {
			body = emit_extra_op(
				b, .List_Op, u32(core_ir.List_Prim_Kind.Push),
				[]base.Core_Id{lg, t_ci(b, tt, 1)}, tt.list_int,
			)
		}
		core_ir.set_func_body(b, fn_id, body)
		fns[idx] = fn_id
	}
	return fns
}

@(private = "file")
build_unbound_agg_defect_funcs :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	tt: Test_Types,
) -> [6]base.Func_Id {
	fns: [6]base.Func_Id
	names := [6]string{"ub_rec", "ub_tup", "ub_vtag", "ub_map", "ub_vec", "ub_scope"}
	for idx := 0; idx < 6; idx += 1 {
		fn_id := must(core_ir.reserve_func(b, s_id(env, names[idx]), tt.int_ty))
		core_ir.begin_func_locals(b, fn_id)
		loc := t_local(env, b, fn_id, "u", tt.unit_ty)
		lg := t_lg(b, loc, tt.unit_ty)
		body: base.Core_Id
		if idx == 0 {
			body = must(core_ir.emit_record_get(
				b, lg, s_id(env, "x"), core_ir.OPEN_FIELD_INDEX, tt.int_ty,
			))
		} else if idx == 1 {
			body = must(core_ir.emit_node(
				b, .Tuple_Get, tt.int_ty, core_ir.Core_Node_Data{a = u32(lg), b = 0},
			))
		} else if idx == 2 {
			body = must(core_ir.emit_node(
				b, .Variant_Tag, tt.int_ty, core_ir.Core_Node_Data{a = u32(lg)},
			))
		} else if idx == 3 {
			body = must(core_ir.emit_node(
				b, .Map_Get, tt.int_ty, core_ir.Core_Node_Data{a = u32(lg), b = u32(t_cs(b, tt, "k"))},
			))
		} else if idx == 4 {
			body = emit_extra_op(
				b, .Vector_Op, u32(core_ir.Vector_Prim_Kind.Get),
				[]base.Core_Id{lg, t_ci(b, tt, 0)}, tt.int_ty,
			)
		} else {
			body = must(core_ir.emit_async_prim(b, .Scope, nil, tt.int_ty))
		}
		core_ir.set_func_body(b, fn_id, body)
		fns[idx] = fn_id
	}
	return fns
}

@(test)
test_unbound_local_and_nil_payload_never_segfault :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	env_trap(&env)
	b: core_ir.Core_Builder
	tt := init_mod(&env, &b, "nil_guard_mod")
	defer core_ir.builder_destroy(&b)
	list_fns := build_unbound_list_defect_funcs(&env, &b, tt)
	agg_fns := build_unbound_agg_defect_funcs(&env, &b, tt)
	mod := core_ir.builder_finish(&b)

	out: base.Byte_Builder
	base.builder_init(&out, env.out_alloc)
	defer base.builder_destroy(&out)
	list_res: [5]T0_Result
	for fn_id, i in list_fns {
		list_res[i] = t0_eval_func_with_args(&mod, fn_id, nil, env.eval_alloc, &out, env.scratch)
	}
	agg_res: [6]T0_Result
	for fn_id, i in agg_fns {
		agg_res[i] = t0_eval_func_with_args(&mod, fn_id, nil, env.eval_alloc, &out, env.scratch)
	}
	env_untrap(&env)

	for r in list_res {
		testing.expect_value(t, r.outcome, T0_Outcome.Defect)
		testing.expect_value(t, r.defect_kind, core_ir.Defect_Kind.Unreachable)
	}
	for r in agg_res {
		testing.expect_value(t, r.outcome, T0_Outcome.Defect)
		testing.expect_value(t, r.defect_kind, core_ir.Defect_Kind.Unreachable)
	}
}

@(private = "file")
build_conformance_fmt_func :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	tt: Test_Types,
) -> base.Func_Id {
	fn_id := must(core_ir.reserve_func(b, s_id(env, "fmt_all"), tt.unit_ty))
	pi_v := must(core_ir.emit_const_float(b, tt.float_ty, math.PI))
	a_cir := must(core_ir.emit_const_float(b, tt.float_ty, math.PI * 4.0))
	a_tot := must(core_ir.emit_const_float(b, tt.float_ty, math.PI * 4.0 + 19.0))
	f_18 := must(core_ir.emit_const_float(b, tt.float_ty, 18.0))
	f_1 := must(core_ir.emit_const_float(b, tt.float_ty, 1.0))
	f_2 := must(core_ir.emit_const_float(b, tt.float_ty, 2.0))
	f_9 := must(core_ir.emit_const_float(b, tt.float_ty, 9.0))
	f_85 := must(core_ir.emit_const_float(b, tt.float_ty, 85.0))
	f_big := must(core_ir.emit_const_float(b, tt.float_ty, 1.0e150))
	f_nz := must(core_ir.emit_unary(
		b, .Neg_Float, must(core_ir.emit_const_float(b, tt.float_ty, 0.0)), tt.float_ty,
	))
	stmts := [11]base.Core_Id{
		emit_print(b, tt, emit_fmt(env, b, tt, a_cir, ".2")),
		emit_print(b, tt, emit_fmt(env, b, tt, a_tot, ".2")),
		emit_print(b, tt, emit_fmt(env, b, tt, f_18, ".1")),
		emit_print(b, tt, emit_fmt(env, b, tt, pi_v, ".2")),
		emit_print(b, tt, emit_fmt(env, b, tt, f_1, ".1")),
		emit_print(b, tt, emit_fmt(env, b, tt, f_2, ".1")),
		emit_print(b, tt, emit_fmt(env, b, tt, f_9, ".1")),
		emit_print(b, tt, emit_fmt(env, b, tt, f_85, ".1")),
		emit_print(b, tt, emit_fmt(env, b, tt, f_nz, ".1")),
		emit_print(b, tt, emit_fmt(env, b, tt, f_big, ".2")),
		t_cu(b, tt),
	}
	core_ir.set_func_body(b, fn_id, must(core_ir.emit_seq(b, stmts[:], tt.unit_ty)))
	return fn_id
}

@(test)
test_format_specs_conformance_outputs :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	env_trap(&env)
	b: core_ir.Core_Builder
	tt := init_mod(&env, &b, "fmt_conf_mod")
	defer core_ir.builder_destroy(&b)
	fn_id := build_conformance_fmt_func(&env, &b, tt)
	mod := core_ir.builder_finish(&b)
	res := run_verified_fn(t, &env, &mod, fn_id)
	env_untrap(&env)

	testing.expect_value(t, res.outcome, T0_Outcome.Ok)
	testing.expect(t, len(res.stdout) > 150)
	prefix := "12.57\n31.57\n18.0\n3.14\n1.0\n2.0\n9.0\n85.0\n-0.0\n"
	testing.expect_value(t, res.stdout[:len(prefix)], prefix)
	testing.expect_value(t, res.stdout[len(res.stdout) - 4:], ".00\n")
}

@(private = "file")
build_safe_get_print_fn :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	tt: Test_Types,
	xs: base.Core_Id,
	v0: base.Core_Id,
	m0: base.Core_Id,
	lo: base.Core_Id,
	opt_opt_int: base.Type_Id,
) -> base.Func_Id {
	fn_safe := must(core_ir.reserve_func(b, s_id(env, "safe_gets"), tt.unit_ty))
	lg_ok := must(core_ir.emit_node(
		b, .List_Get, tt.opt_int, core_ir.Core_Node_Data{a = u32(xs), b = u32(t_ci(b, tt, 1))},
	))
	lg_neg := must(core_ir.emit_node(
		b, .List_Get, tt.opt_int, core_ir.Core_Node_Data{a = u32(xs), b = u32(t_ci(b, tt, -1))},
	))
	lg_hi := must(core_ir.emit_node(
		b, .List_Get, tt.opt_int, core_ir.Core_Node_Data{a = u32(xs), b = u32(t_ci(b, tt, 9))},
	))
	vg_ok := emit_extra_op(b, .Vector_Op, u32(core_ir.Vector_Prim_Kind.Get), []base.Core_Id{
		v0, t_ci(b, tt, 1),
	}, tt.opt_int)
	vg_neg := emit_extra_op(b, .Vector_Op, u32(core_ir.Vector_Prim_Kind.Get), []base.Core_Id{
		v0, t_ci(b, tt, -1),
	}, tt.opt_int)
	vg_hi := emit_extra_op(b, .Vector_Op, u32(core_ir.Vector_Prim_Kind.Get), []base.Core_Id{
		v0, t_ci(b, tt, 5),
	}, tt.opt_int)
	mg_ok := must(core_ir.emit_node(
		b, .Map_Get, tt.opt_int, core_ir.Core_Node_Data{a = u32(m0), b = u32(t_cs(b, tt, "a"))},
	))
	mg_miss := must(core_ir.emit_node(
		b, .Map_Get, tt.opt_int, core_ir.Core_Node_Data{a = u32(m0), b = u32(t_cs(b, tt, "z"))},
	))
	lo_idx := must(core_ir.emit_node(
		b, .List_Get, tt.opt_int, core_ir.Core_Node_Data{a = u32(lo), b = u32(t_ci(b, tt, 0))},
	))
	lo_get := must(core_ir.emit_node(
		b, .List_Get, opt_opt_int, core_ir.Core_Node_Data{a = u32(lo), b = u32(t_ci(b, tt, 0))},
	))
	lo_oob := must(core_ir.emit_node(
		b, .List_Get, opt_opt_int, core_ir.Core_Node_Data{a = u32(lo), b = u32(t_ci(b, tt, -1))},
	))
	stmts := [12]base.Core_Id{
		emit_print(b, tt, lg_ok), emit_print(b, tt, lg_neg), emit_print(b, tt, lg_hi),
		emit_print(b, tt, vg_ok), emit_print(b, tt, vg_neg), emit_print(b, tt, vg_hi),
		emit_print(b, tt, mg_ok), emit_print(b, tt, mg_miss), emit_print(b, tt, lo_idx),
		emit_print(b, tt, lo_get), emit_print(b, tt, lo_oob), t_cu(b, tt),
	}
	core_ir.set_func_body(b, fn_safe, must(core_ir.emit_seq(b, stmts[:], tt.unit_ty)))
	return fn_safe
}

@(private = "file")
build_safe_get_funcs :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	tt: Test_Types,
) -> (base.Func_Id, base.Func_Id, base.Func_Id, base.Func_Id) {
	opt_opt_int := t_add_ty(b, core_ir.Core_Type_Desc{kind = .Option, elem_type = tt.opt_int})
	list_opt_int := t_add_ty(b, core_ir.Core_Type_Desc{kind = .List, elem_type = tt.opt_int})
	xs := must(core_ir.emit_list_new(b, []base.Core_Id{
		t_ci(b, tt, 10), t_ci(b, tt, 20), t_ci(b, tt, 30),
	}, tt.list_int))
	v0 := emit_extra_op(b, .Vector_Op, u32(core_ir.Vector_Prim_Kind.New), []base.Core_Id{
		t_ci(b, tt, 10), t_ci(b, tt, 20),
	}, tt.vec_int)
	m_ex := must(core_ir.push_extra(b, []u32{
		u32(base.INVALID_FUNC), u32(t_cs(b, tt, "a")), u32(t_ci(b, tt, 1)),
	}))
	m0 := must(core_ir.emit_node(b, .Map_New, tt.map_si, core_ir.Core_Node_Data{a = m_ex, b = 1}))
	some7 := must(core_ir.emit_node(
		b, .Option_Some, tt.opt_int, core_ir.Core_Node_Data{a = u32(t_ci(b, tt, 7))},
	))
	lo := must(core_ir.emit_list_new(b, []base.Core_Id{some7}, list_opt_int))
	fn_safe := build_safe_get_print_fn(env, b, tt, xs, v0, m0, lo, opt_opt_int)

	fn_lneg := must(core_ir.reserve_func(b, s_id(env, "trap_lneg"), tt.int_ty))
	core_ir.set_func_body(b, fn_lneg, must(core_ir.emit_node(
		b, .List_Get, tt.int_ty, core_ir.Core_Node_Data{a = u32(xs), b = u32(t_ci(b, tt, -1))},
	)))
	fn_vneg := must(core_ir.reserve_func(b, s_id(env, "trap_vneg"), tt.int_ty))
	core_ir.set_func_body(b, fn_vneg, emit_extra_op(
		b, .Vector_Op, u32(core_ir.Vector_Prim_Kind.Get),
		[]base.Core_Id{v0, t_ci(b, tt, -1)}, tt.int_ty,
	))
	fn_lo_trap := must(core_ir.reserve_func(b, s_id(env, "trap_lo_idx"), tt.opt_int))
	core_ir.set_func_body(b, fn_lo_trap, must(core_ir.emit_node(
		b, .List_Get, tt.opt_int, core_ir.Core_Node_Data{a = u32(lo), b = u32(t_ci(b, tt, 2))},
	)))
	return fn_safe, fn_lneg, fn_vneg, fn_lo_trap
}

@(test)
test_collection_safe_get_vs_trapping_index :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	env_trap(&env)
	b: core_ir.Core_Builder
	tt := init_mod(&env, &b, "safe_get_mod")
	defer core_ir.builder_destroy(&b)
	fn_safe, fn_lneg, fn_vneg, fn_lo_trap := build_safe_get_funcs(&env, &b, tt)
	mod := core_ir.builder_finish(&b)

	r_safe := run_verified_fn(t, &env, &mod, fn_safe)
	r_lneg := run_verified_fn(t, &env, &mod, fn_lneg)
	r_vneg := run_verified_fn(t, &env, &mod, fn_vneg)
	r_lotrap := run_verified_fn(t, &env, &mod, fn_lo_trap)
	env_untrap(&env)

	testing.expect_value(t, r_safe.outcome, T0_Outcome.Ok)
	expected := "Some(20)\nNone\nNone\nSome(20)\nNone\nNone\n" +
		"Some(1)\nNone\nSome(7)\nSome(Some(7))\nNone\n"
	testing.expect_value(t, r_safe.stdout, expected)
	testing.expect_value(t, r_lneg.outcome, T0_Outcome.Defect)
	testing.expect_value(t, r_lneg.defect_kind, core_ir.Defect_Kind.Index_Bounds)
	testing.expect_value(t, r_vneg.outcome, T0_Outcome.Defect)
	testing.expect_value(t, r_vneg.defect_kind, core_ir.Defect_Kind.Index_Bounds)
	testing.expect_value(t, r_lotrap.outcome, T0_Outcome.Defect)
	testing.expect_value(t, r_lotrap.defect_kind, core_ir.Defect_Kind.Index_Bounds)
}
