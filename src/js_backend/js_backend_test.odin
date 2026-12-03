#+build !wasm32
package js_backend

import "core:mem"
import "core:strings"
import "core:testing"
import "exp:base"
import "exp:core_ir"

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
Emit_Out_Bufs :: struct {
	js_buf:  base.Byte_Builder,
	map_buf: base.Byte_Builder,
	dts_buf: base.Byte_Builder,
}

@(private = "file")
Prim_Types :: struct {
	unit_ty:  base.Type_Id,
	never_ty: base.Type_Id,
	bool_ty:  base.Type_Id,
	int_ty:   base.Type_Id,
	float_ty: base.Type_Id,
	str_ty:   base.Type_Id,
}

@(private = "file")
env_init :: proc(t: ^testing.T, env: ^Test_Env) {
	env^ = Test_Env{saved_alloc = context.allocator}
	base.counting_allocator_init(&env.arena_cnt, env.saved_alloc, true)
	base.counting_allocator_init(&env.intern_cnt, env.saved_alloc, true)
	base.counting_allocator_init(&env.out_cnt, env.saved_alloc, true)
	va_err := base.virtual_arena_init(&env.scratch_va, 8 * 1024 * 1024, true)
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
bufs_init :: proc(env: ^Test_Env, bufs: ^Emit_Out_Bufs) {
	base.builder_init(&bufs.js_buf, env.out_alloc, 65536)
	base.builder_init(&bufs.map_buf, env.out_alloc, 32768)
	base.builder_init(&bufs.dts_buf, env.out_alloc, 32768)
}

@(private = "file")
bufs_destroy :: proc(bufs: ^Emit_Out_Bufs) {
	base.builder_destroy(&bufs.js_buf)
	base.builder_destroy(&bufs.map_buf)
	base.builder_destroy(&bufs.dts_buf)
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
init_builder :: proc(t: ^testing.T, env: ^Test_Env, b: ^core_ir.Core_Builder, name: string) {
	ok := core_ir.builder_init(b, env.arena, &env.interner, base.Module_Id(1), intern_req(env, name))
	testing.expect(t, ok)
}

@(private = "file")
init_prim_types :: proc(b: ^core_ir.Core_Builder) -> Prim_Types {
	return Prim_Types{
		unit_ty = must_id(core_ir.add_prim_type(b, .Unit)),
		never_ty = must_id(core_ir.add_prim_type(b, .Never)),
		bool_ty = must_id(core_ir.add_prim_type(b, .Bool)),
		int_ty = must_id(core_ir.add_prim_type(b, .Int)),
		float_ty = must_id(core_ir.add_prim_type(b, .Float)),
		str_ty = must_id(core_ir.add_prim_type(b, .String)),
	}
}

@(private = "file")
add_param_req :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	fn_id: base.Func_Id,
	name: string,
	ty: base.Type_Id,
) -> core_ir.Local_Id {
	return must_id(core_ir.add_func_param(b, fn_id, core_ir.Core_Local{
		name      = intern_req(env, name),
		type_id   = ty,
		ownership = .Lent,
	}))
}

@(private = "file")
add_local_req :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	fn_id: base.Func_Id,
	name: string,
	ty: base.Type_Id,
	mut: bool = false,
) -> core_ir.Local_Id {
	return must_id(core_ir.add_func_local(b, fn_id, core_ir.Core_Local{
		name       = intern_req(env, name),
		type_id    = ty,
		is_mutated = mut,
	}))
}

@(private = "file")
verify_and_emit :: proc(
	t: ^testing.T,
	env: ^Test_Env,
	mod: ^core_ir.Core_Module,
	src: string,
	opts: Emit_Options,
	bufs: ^Emit_Out_Bufs,
	verify: bool = true,
) -> Emit_Result {
	context.allocator = base.trap_allocator(&env.trap)
	if verify {
		v_res := core_ir.verify_module(mod, env.scratch)
		testing.expect(t, v_res.ok)
		base.virtual_arena_reset(&env.scratch_va)
	}
	res := emit_js_module_ex(
		mod, src, opts, &bufs.js_buf, &bufs.map_buf, &bufs.dts_buf, &env.counters, env.scratch,
	)
	context.allocator = env.saved_alloc
	return res
}

@(private = "file")
build_tier0_shape_module :: proc(env: ^Test_Env, b: ^core_ir.Core_Builder) {
	pt := init_prim_types(b)
	c_fs, c_fl, _ := core_ir.add_type_fields(b, []core_ir.Core_Type_Field{
		{name = intern_req(env, "radius"), type_id = pt.float_ty},
	})
	r_fs, r_fl, _ := core_ir.add_type_fields(b, []core_ir.Core_Type_Field{
		{name = intern_req(env, "w"), type_id = pt.float_ty},
		{name = intern_req(env, "h"), type_id = pt.float_ty},
	})
	cs, cl, _ := core_ir.add_type_ctors(b, []core_ir.Core_Ctor_Desc{
		{name = intern_req(env, "Circle"), tag = 0, fields_start = c_fs, fields_len = c_fl,
			has_named_fields = true},
		{name = intern_req(env, "Rect"), tag = 1, fields_start = r_fs, fields_len = r_fl,
			has_named_fields = true},
	})
	shape_ty := must_id(core_ir.add_type(b, {
		kind = .Variant, name = intern_req(env, "Shape"), ctors_start = cs, ctors_len = cl,
	}))
	list_ty := must_id(core_ir.add_type(b, {kind = .List, elem_type = shape_ty}))
	area_fn := must_id(core_ir.reserve_func(b, intern_req(env, "area"), pt.float_ty, {}, .Pure))
	core_ir.begin_func_locals(b, area_fn)
	p_s := add_param_req(env, b, area_fn, "shape", shape_ty)
	s_get := must_id(core_ir.emit_local_get(b, p_s, shape_ty))
	r_f := must_id(core_ir.emit_variant_field(b, s_get, 0, 0, pt.float_ty))
	pi := must_id(core_ir.emit_const_float(b, pt.float_ty, 3.141592653589793))
	rr := must_id(core_ir.emit_binary(b, .Mul_Float, r_f, r_f, pt.float_ty))
	c_area := must_id(core_ir.emit_binary(b, .Mul_Float, pi, rr, pt.float_ty))
	w_f := must_id(core_ir.emit_variant_field(b, s_get, 1, 0, pt.float_ty))
	h_f := must_id(core_ir.emit_variant_field(b, s_get, 1, 1, pt.float_ty))
	r_area := must_id(core_ir.emit_binary(b, .Mul_Float, w_f, h_f, pt.float_ty))
	sw := must_id(core_ir.emit_switch_tag(b, s_get, []core_ir.Switch_Tag_Arm{
		{tag = 0, body = c_area},
		{tag = 1, body = r_area},
	}, base.INVALID_CORE, pt.float_ty, base.Byte_Span{start_bytes = 0, end_bytes = 10}))
	core_ir.set_func_body(b, area_fn, sw)

	tot_fn := must_id(core_ir.reserve_func(b, intern_req(env, "totalArea"), pt.float_ty, {}, .Pure))
	core_ir.begin_func_locals(b, tot_fn)
	p_ls := add_param_req(env, b, tot_fn, "shapes", list_ty)
	l_sum := add_local_req(env, b, tot_fn, "sum", pt.float_ty, true)
	l_it := add_local_req(env, b, tot_fn, "s", shape_ty)
	z0 := must_id(core_ir.emit_const_float(b, pt.float_ty, 0.0))
	bind_sum := must_id(core_ir.emit_let_bind(b, l_sum, z0, pt.unit_ty))
	it_g := must_id(core_ir.emit_local_get(b, l_it, shape_ty))
	call_a := must_id(core_ir.emit_call_direct(b, area_fn, []base.Core_Id{it_g}, nil, pt.float_ty))
	sum_g := must_id(core_ir.emit_local_get(b, l_sum, pt.float_ty))
	add_s := must_id(core_ir.emit_binary(b, .Add_Float, sum_g, call_a, pt.float_ty))
	set_s := must_id(core_ir.emit_local_set(b, l_sum, add_s, pt.unit_ty))
	ls_g := must_id(core_ir.emit_local_get(b, p_ls, list_ty))
	lp := must_id(core_ir.emit_loop_for_each(b, l_it, ls_g, set_s, pt.unit_ty))
	ret_g := must_id(core_ir.emit_local_get(b, l_sum, pt.float_ty))
	seq := must_id(core_ir.emit_seq(b, []base.Core_Id{bind_sum, lp, ret_g}, pt.float_ty))
	core_ir.set_func_body(b, tot_fn, seq)

	assert(core_ir.add_export(b, {name = intern_req(env, "Shape"), kind = .Type, type_id = shape_ty}))
	assert(core_ir.add_export(b, {name = intern_req(env, "area"), kind = .Func, func_id = area_fn}))
	assert(core_ir.add_export(b, {
		name = intern_req(env, "totalArea"), kind = .Func, func_id = tot_fn,
	}))
}

@(test)
test_tier0_zero_runtime :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)
	b: core_ir.Core_Builder
	init_builder(t, &env, &b, "shapes")
	defer core_ir.builder_destroy(&b)
	build_tier0_shape_module(&env, &b)
	mod := core_ir.builder_finish(&b)
	bufs: Emit_Out_Bufs
	bufs_init(&env, &bufs)
	defer bufs_destroy(&bufs)
	opts := Emit_Options{
		emit_source_map = true, emit_dts = true,
		source_name = "shapes.exp", js_file_name = "shapes.mjs",
	}
	res := verify_and_emit(t, &env, &mod, "export fn area(shape)\nend\n", opts, &bufs)
	testing.expect(t, res.ok)
	testing.expect_value(t, res.runtime_helpers, u32(0))
	testing.expect_value(t, res.runtime_bytes, u32(0))
	testing.expect_value(t, env.counters.emitted_runtime_helpers, u64(0))
	js := base.get_builder_string(&bufs.js_buf)
	dts := base.get_builder_string(&bufs.dts_buf)
	testing.expect(t, !strings.contains(js, "import "))
	testing.expect(t, !strings.contains(js, "$FAIL"))
	testing.expect(t, !strings.contains(js, "async "))
	testing.expect(t, !strings.contains(js, "Promise"))
	testing.expect(t, !strings.contains(js, "new Error"))
	testing.expect(t, strings.contains(js, "export function area(shape)"))
	testing.expect(t, strings.contains(js, "export function totalArea(shapes)"))
	testing.expect(t, strings.contains(js, "switch (shape.$tag)"))
	testing.expect(t, strings.contains(js, "for (let "))
	testing.expect(t, strings.contains(dts, "export type Shape ="))
	testing.expect(t, strings.contains(dts, "export declare function area(shape: Shape): number;"))
	want_tot := "export declare function totalArea(shapes: readonly Shape[]): number;"
	testing.expect(t, strings.contains(dts, want_tot))
	testing.expect(t, !strings.contains(dts, "$f"))
}

@(private = "file")
build_int64_test_module :: proc(env: ^Test_Env, b: ^core_ir.Core_Builder) {
	pt := init_prim_types(b)
	fast_fn := must_id(core_ir.reserve_func(b, intern_req(env, "fast_const"), pt.int_ty, {}, .Pure))
	core_ir.begin_func_locals(b, fast_fn)
	c100 := must_id(core_ir.emit_const_int(b, pt.int_ty, 100))
	c7 := must_id(core_ir.emit_const_int(b, pt.int_ty, 7))
	c20 := must_id(core_ir.emit_const_int(b, pt.int_ty, 20))
	m := must_id(core_ir.emit_binary(b, .Mul_Int, c100, c20, pt.int_ty))
	q := must_id(core_ir.emit_binary(b, .Div_Int, m, c7, pt.int_ty))
	core_ir.set_func_body(b, fast_fn, q)

	guard_fn := must_id(core_ir.reserve_func(b, intern_req(env, "min_div"), pt.int_ty, {}, .Pure))
	core_ir.begin_func_locals(b, guard_fn)
	cmin := must_id(core_ir.emit_const_int(b, pt.int_ty, i64(min(i32))))
	cn1 := must_id(core_ir.emit_const_int(b, pt.int_ty, -1))
	gq := must_id(core_ir.emit_binary(b, .Div_Int, cmin, cn1, pt.int_ty))
	core_ir.set_func_body(b, guard_fn, gq)

	dyn_fn := must_id(core_ir.reserve_func(b, intern_req(env, "dynOps"), pt.int_ty, {}, .Pure))
	core_ir.begin_func_locals(b, dyn_fn)
	pa := add_param_req(env, b, dyn_fn, "a", pt.int_ty)
	pb := add_param_req(env, b, dyn_fn, "b", pt.int_ty)
	ga := must_id(core_ir.emit_local_get(b, pa, pt.int_ty))
	gb := must_id(core_ir.emit_local_get(b, pb, pt.int_ty))
	s1 := must_id(core_ir.emit_binary(b, .Add_Int, ga, gb, pt.int_ty))
	s2 := must_id(core_ir.emit_binary(b, .Div_Int, s1, gb, pt.int_ty))
	s3 := must_id(core_ir.emit_binary(b, .Add_Wrap, s2, ga, pt.int_ty))
	s4 := must_id(core_ir.emit_binary(b, .Ushr, s3, gb, pt.int_ty))
	c_fast := must_id(core_ir.emit_call_direct(b, fast_fn, nil, nil, pt.int_ty))
	s5 := must_id(core_ir.emit_binary(b, .Add_Int, s4, c_fast, pt.int_ty))
	core_ir.set_func_body(b, dyn_fn, s5)
	assert(core_ir.add_export(b, {name = intern_req(env, "dynOps"), kind = .Func, func_id = dyn_fn}))
}

@(test)
test_int64_fast_and_slow_paths :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)
	b: core_ir.Core_Builder
	init_builder(t, &env, &b, "i64")
	defer core_ir.builder_destroy(&b)
	build_int64_test_module(&env, &b)
	mod := core_ir.builder_finish(&b)
	bufs: Emit_Out_Bufs
	bufs_init(&env, &bufs)
	defer bufs_destroy(&bufs)
	res := verify_and_emit(t, &env, &mod, "", Emit_Options{emit_dts = true}, &bufs)
	testing.expect(t, res.ok)
	js := base.get_builder_string(&bufs.js_buf)
	testing.expect(t, strings.contains(js, "Math.imul(100, 20)"))
	testing.expect(t, strings.contains(js, " / 7) | 0)"))
	testing.expect(t, strings.contains(js, "Math.trunc((-2147483648) / (-1))"))
	testing.expect(t, strings.contains(js, "$add64("))
	testing.expect(t, strings.contains(js, "$div64("))
	testing.expect(t, strings.contains(js, "$addw64("))
	testing.expect(t, strings.contains(js, "$ushr64("))
	testing.expect(t, strings.contains(js, "export function dynOps($p0, $p1)"))
	testing.expect(t, strings.contains(js, "$inInt($p0)"))
	testing.expect(t, strings.contains(js, "$outInt($r)"))
	testing.expect(t, strings.contains(base.get_builder_string(&bufs.dts_buf), "bigint"))
}

@(private = "file")
Shape_Test_Types :: struct {
	pt:      Prim_Types,
	rec_ty:  base.Type_Id,
	enum_ty: base.Type_Id,
	wide_ty: base.Type_Id,
	dist_ty: base.Type_Id,
	opt_f:   base.Type_Id,
	opt_opt: base.Type_Id,
	list_f:  base.Type_Id,
}

@(private = "file")
init_shape_test_types :: proc(env: ^Test_Env, b: ^core_ir.Core_Builder) -> Shape_Test_Types {
	pt := init_prim_types(b)
	rec_fs, rec_fl, _ := core_ir.add_type_fields(b, []core_ir.Core_Type_Field{
		{name = intern_req(env, "z"), type_id = pt.float_ty, occ_index = 0},
		{name = intern_req(env, "x"), type_id = pt.float_ty, occ_index = 1},
		{name = intern_req(env, "a"), type_id = pt.float_ty, occ_index = 0},
		{name = intern_req(env, "x"), type_id = pt.float_ty, occ_index = 0},
	})
	rec_ty := must_id(core_ir.add_type(b, {
		kind = .Record, fields_start = rec_fs, fields_len = rec_fl,
	}))
	ecs, ecl, _ := core_ir.add_type_ctors(b, []core_ir.Core_Ctor_Desc{
		{name = intern_req(env, "Red"), tag = 0},
		{name = intern_req(env, "Green"), tag = 1},
	})
	enum_ty := must_id(core_ir.add_type(b, {
		kind = .Variant, name = intern_req(env, "Color"), ctors_start = ecs, ctors_len = ecl,
	}))
	wf1, wl1, _ := core_ir.add_type_fields(b, []core_ir.Core_Type_Field{{type_id = pt.float_ty}})
	wf2, wl2, _ := core_ir.add_type_fields(b, []core_ir.Core_Type_Field{
		{type_id = pt.float_ty}, {type_id = pt.float_ty},
	})
	wcs, wcl, _ := core_ir.add_type_ctors(b, []core_ir.Core_Ctor_Desc{
		{name = intern_req(env, "C0"), tag = 0, fields_start = wf1, fields_len = wl1},
		{name = intern_req(env, "C1"), tag = 1, fields_start = wf2, fields_len = wl2},
		{name = intern_req(env, "C2"), tag = 2, fields_start = wf1, fields_len = wl1},
		{name = intern_req(env, "C3"), tag = 3, fields_start = wf1, fields_len = wl1},
		{name = intern_req(env, "C4"), tag = 4, fields_start = wf1, fields_len = wl1},
	})
	wide_ty := must_id(core_ir.add_type(b, {
		kind = .Variant, name = intern_req(env, "Wide"), ctors_start = wcs, ctors_len = wcl,
	}))
	dist_ty := must_id(core_ir.add_type(b, {
		kind = .Float, name = intern_req(env, "Meters"), underlying_type = pt.float_ty,
		is_erased_distinct = true,
	}))
	opt_f := must_id(core_ir.add_type(b, {kind = .Option, elem_type = pt.float_ty}))
	opt_opt := must_id(core_ir.add_type(b, {kind = .Option, elem_type = opt_f}))
	list_f := must_id(core_ir.add_type(b, {kind = .List, elem_type = pt.float_ty}))
	return {pt, rec_ty, enum_ty, wide_ty, dist_ty, opt_f, opt_opt, list_f}
}

@(private = "file")
build_shapes_and_opts_module :: proc(env: ^Test_Env, b: ^core_ir.Core_Builder) {
	st := init_shape_test_types(env, b)
	pt := st.pt
	fn := must_id(core_ir.reserve_func(b, intern_req(env, "demo"), pt.unit_ty, {}, .Pure))
	core_ir.begin_func_locals(b, fn)
	p_m := add_param_req(env, b, fn, "m", st.dist_ty)
	p_l := must_id(core_ir.add_func_param(b, fn, {
		name = intern_req(env, "ls"), type_id = st.list_f, ownership = .Sink,
	}))
	p_l2 := add_param_req(env, b, fn, "ls2", st.list_f)
	f1 := must_id(core_ir.emit_const_float(b, pt.float_ty, 1.0))
	f2 := must_id(core_ir.emit_const_float(b, pt.float_ty, 2.0))
	f3 := must_id(core_ir.emit_const_float(b, pt.float_ty, 3.0))
	f4 := must_id(core_ir.emit_const_float(b, pt.float_ty, 4.0))
	rn1 := must_id(core_ir.emit_record_new(b, []base.Core_Id{f1, f2, f3, f4}, st.rec_ty))
	rn2 := must_id(core_ir.emit_record_new(b, []base.Core_Id{f1, f2, f3, f4}, st.rec_ty))
	upd_a := []core_ir.Record_Field_Update{{name = intern_req(env, "a"), field_index = 2, value = f1}}
	upd_z := []core_ir.Record_Field_Update{{name = intern_req(env, "z"), field_index = 0, value = f2}}
	ru_mut := must_id(core_ir.emit_record_update(b, rn1, upd_a, st.rec_ty, {.Unique_In_Place}))
	ru_cp := must_id(core_ir.emit_record_update(b, rn2, upd_z, st.rec_ty, {}))
	en := must_id(core_ir.emit_variant_new(b, 1, nil, st.enum_ty))
	wn := must_id(core_ir.emit_variant_new(b, 0, []base.Core_Id{f1}, st.wide_ty))
	mg := must_id(core_ir.emit_local_get(b, p_m, st.dist_ty))
	o_none := must_id(core_ir.emit_node(b, .Option_None, st.opt_f, {}, {}, {}, .Pure))
	o_nest := must_id(core_ir.emit_node(b, .Option_Some, st.opt_opt, {a = u32(o_none)}, {}, {}, .Pure))
	lg := must_id(core_ir.emit_local_get(b, p_l, st.list_f))
	lg2 := must_id(core_ir.emit_local_get(b, p_l2, st.list_f))
	i0 := must_id(core_ir.emit_const_int(b, pt.int_ty, 0))
	uip_flags := core_ir.Core_Flags{.Unique_In_Place, .Is_Elided_Check}
	ls_mut := must_id(core_ir.emit_list_set(b, lg, i0, f1, st.list_f, uip_flags))
	ls_cp := must_id(core_ir.emit_list_set(b, lg2, i0, f2, st.list_f, {}))
	u0 := must_id(core_ir.emit_const_unit(b, pt.unit_ty))
	nodes := []base.Core_Id{ru_mut, ru_cp, en, wn, mg, o_nest, ls_mut, ls_cp, u0}
	core_ir.set_func_body(b, fn, must_id(core_ir.emit_seq(b, nodes, pt.unit_ty)))
	assert(core_ir.add_export(b, {name = intern_req(env, "demo"), kind = .Func, func_id = fn}))
}

@(test)
test_monomorphic_shapes_distinct_option :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)
	b: core_ir.Core_Builder
	init_builder(t, &env, &b, "shapes2")
	defer core_ir.builder_destroy(&b)
	build_shapes_and_opts_module(&env, &b)
	mod := core_ir.builder_finish(&b)
	bufs: Emit_Out_Bufs
	bufs_init(&env, &bufs)
	defer bufs_destroy(&bufs)
	res := verify_and_emit(t, &env, &mod, "", Emit_Options{}, &bufs)
	testing.expect(t, res.ok)
	js := base.get_builder_string(&bufs.js_buf)
	testing.expect(t, strings.contains(js, "{ a: 3, x: 4, x$1: 2, z: 1 }"))
	testing.expect(t, strings.contains(js, ".a = "))
	testing.expect(t, strings.contains(js, "{ $tag: 0, _0: 1, _1: undefined }"))
	testing.expect(t, strings.contains(js, "class $Opt"))
	testing.expect(t, strings.contains(js, "$some(undefined)"))
	testing.expect(t, strings.contains(js, "] = "))
	testing.expect(t, strings.contains(js, "$listSet("))
}

@(private = "file")
build_loops_and_tco_module :: proc(env: ^Test_Env, b: ^core_ir.Core_Builder) {
	pt := init_prim_types(b)
	self_fn := must_id(core_ir.reserve_func(b, intern_req(env, "countDown"), pt.float_ty, {}, .Pure))
	core_ir.begin_func_locals(b, self_fn)
	pn := add_param_req(env, b, self_fn, "n", pt.float_ty)
	pacc := add_param_req(env, b, self_fn, "acc", pt.float_ty)
	gn := must_id(core_ir.emit_local_get(b, pn, pt.float_ty))
	gacc := must_id(core_ir.emit_local_get(b, pacc, pt.float_ty))
	f0 := must_id(core_ir.emit_const_float(b, pt.float_ty, 0.0))
	f1 := must_id(core_ir.emit_const_float(b, pt.float_ty, 1.0))
	cond := must_id(core_ir.emit_binary(b, .Lte_Float, gn, f0, pt.bool_ty))
	nm1 := must_id(core_ir.emit_binary(b, .Sub_Float, gn, f1, pt.float_ty))
	accp := must_id(core_ir.emit_binary(b, .Add_Float, gacc, gn, pt.float_ty))
	tcall := must_id(core_ir.emit_call_direct(
		b, self_fn, []base.Core_Id{nm1, accp}, nil, pt.float_ty, {.Is_Tail_Call},
	))
	core_ir.set_func_body(b, self_fn, must_id(core_ir.emit_if(b, cond, gacc, tcall, pt.float_ty)))

	ev_fn := must_id(core_ir.reserve_func(b, intern_req(env, "isEven"), pt.bool_ty, {}, .Pure))
	od_fn := must_id(core_ir.reserve_func(b, intern_req(env, "isOdd"), pt.bool_ty, {}, .Pure))
	core_ir.begin_func_locals(b, ev_fn)
	pe := add_param_req(env, b, ev_fn, "n", pt.float_ty)
	ge := must_id(core_ir.emit_local_get(b, pe, pt.float_ty))
	ez := must_id(core_ir.emit_binary(b, .Eq_Prim, ge, f0, pt.bool_ty))
	t_lit := must_id(core_ir.emit_const_bool(b, pt.bool_ty, true))
	em1 := must_id(core_ir.emit_binary(b, .Sub_Float, ge, f1, pt.float_ty))
	call_od := must_id(core_ir.emit_call_direct(
		b, od_fn, []base.Core_Id{em1}, nil, pt.bool_ty, {.Is_Tail_Call},
	))
	core_ir.set_func_body(b, ev_fn, must_id(core_ir.emit_if(b, ez, t_lit, call_od, pt.bool_ty)))

	core_ir.begin_func_locals(b, od_fn)
	po := add_param_req(env, b, od_fn, "n", pt.float_ty)
	go_ := must_id(core_ir.emit_local_get(b, po, pt.float_ty))
	oz := must_id(core_ir.emit_binary(b, .Eq_Prim, go_, f0, pt.bool_ty))
	f_lit := must_id(core_ir.emit_const_bool(b, pt.bool_ty, false))
	om1 := must_id(core_ir.emit_binary(b, .Sub_Float, go_, f1, pt.float_ty))
	call_ev := must_id(core_ir.emit_call_direct(
		b, ev_fn, []base.Core_Id{om1}, nil, pt.bool_ty, {.Is_Tail_Call},
	))
	core_ir.set_func_body(b, od_fn, must_id(core_ir.emit_if(b, oz, f_lit, call_ev, pt.bool_ty)))
	assert(core_ir.add_export(b, {
		name = intern_req(env, "countDown"), kind = .Func, func_id = self_fn,
	}))
	assert(core_ir.add_export(b, {name = intern_req(env, "isEven"), kind = .Func, func_id = ev_fn}))
}

@(test)
test_native_loops_and_tco :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)
	b: core_ir.Core_Builder
	init_builder(t, &env, &b, "tco")
	defer core_ir.builder_destroy(&b)
	build_loops_and_tco_module(&env, &b)
	mod := core_ir.builder_finish(&b)
	bufs: Emit_Out_Bufs
	bufs_init(&env, &bufs)
	defer bufs_destroy(&bufs)
	res := verify_and_emit(t, &env, &mod, "", Emit_Options{}, &bufs)
	testing.expect(t, res.ok)
	js := base.get_builder_string(&bufs.js_buf)
	testing.expect(t, strings.contains(js, "export function countDown(n, acc)"))
	testing.expect(t, strings.contains(js, "while (true)"))
	testing.expect(t, strings.contains(js, "continue;"))
	testing.expect(t, strings.contains(js, "const $TCO=Symbol()"))
	testing.expect(t, strings.contains(js, "while ($r === $TCO)"))
	testing.expect(t, strings.contains(js, "return $TCO;"))
}

@(private = "file")
build_effects_module :: proc(env: ^Test_Env, b: ^core_ir.Core_Builder) {
	pt := init_prim_types(b)
	fail_fn := must_id(core_ir.reserve_func(
		b, intern_req(env, "mayFail"), pt.float_ty, {.Fail}, .Fail,
	))
	core_ir.begin_func_locals(b, fail_fn)
	p_ok := add_param_req(env, b, fail_fn, "ok", pt.bool_ty)
	g_ok := must_id(core_ir.emit_local_get(b, p_ok, pt.bool_ty))
	f1 := must_id(core_ir.emit_const_float(b, pt.float_ty, 1.0))
	msg := must_id(core_ir.emit_const_string(b, pt.str_ty, "bad"))
	pf := must_id(core_ir.emit_perform_fail(b, msg, pt.str_ty, pt.never_ty))
	core_ir.set_func_body(b, fail_fn, must_id(core_ir.emit_if(b, g_ok, f1, pf, pt.float_ty)))

	mid_fn := must_id(core_ir.reserve_func(b, intern_req(env, "catchFail"), pt.float_ty, {}, .Pure))
	core_ir.begin_func_locals(b, mid_fn)
	l_gd := add_local_req(env, b, mid_fn, "g", pt.bool_ty)
	c_t := must_id(core_ir.emit_const_bool(b, pt.bool_ty, true))
	cf := must_id(core_ir.emit_call_direct(
		b, fail_fn, []base.Core_Id{c_t}, nil, pt.float_ty, {}, {.Fail}, .Fail,
	))
	close_fn := must_id(core_ir.reserve_func(b, intern_req(env, "closeR"), pt.unit_ty, {}, .Pure))
	core_ir.begin_func_locals(b, close_fn)
	_ = add_param_req(env, b, close_fn, "x", pt.bool_ty)
	core_ir.set_func_body(b, close_fn, must_id(core_ir.emit_const_unit(b, pt.unit_ty)))
	drop := must_id(core_ir.emit_drop_affine(b, l_gd, l_gd, close_fn, pt.unit_ty))
	tf := must_id(core_ir.emit_try_finally(b, cf, drop, pt.float_ty, {.May_Touch_Sync_Fail}))
	hs := must_id(core_ir.emit_handle_scope(
		b, .Service, tf, nil, base.INVALID_FUNC, pt.float_ty, {}, .Pure,
	))
	core_ir.set_func_body(b, mid_fn, hs)

	as_fn := must_id(core_ir.reserve_func(
		b, intern_req(env, "runAsync"), pt.float_ty, {.Async, .Fail}, .Async_Fail,
	))
	core_ir.begin_func_locals(b, as_fn)
	c_ms := must_id(core_ir.emit_const_int(b, pt.int_ty, 10))
	slp := must_id(core_ir.emit_async_prim(b, .Sleep, []base.Core_Id{c_ms}, pt.unit_ty, .Async_Fail))
	cf2 := must_id(core_ir.emit_call_direct(
		b, fail_fn, []base.Core_Id{c_t}, nil, pt.float_ty, {}, {.Fail}, .Fail,
	))
	seq2 := must_id(core_ir.emit_seq(b, []base.Core_Id{slp, cf2}, pt.float_ty))
	core_ir.set_func_body(b, as_fn, seq2)

	cps_fn := must_id(core_ir.reserve_func(
		b, intern_req(env, "runCps"), pt.float_ty, {.One_Shot}, .Cps,
	))
	core_ir.begin_func_locals(b, cps_fn)
	u0 := must_id(core_ir.emit_const_unit(b, pt.unit_ty))
	core_ir.set_func_body(b, cps_fn, must_id(core_ir.emit_try_finally(b, f1, u0, pt.float_ty)))

	assert(core_ir.add_export(b, {name = intern_req(env, "mayFail"), kind = .Func, func_id = fail_fn}))
	assert(core_ir.add_export(b, {
		name = intern_req(env, "catchFail"), kind = .Func, func_id = mid_fn,
	}))
	assert(core_ir.add_export(b, {name = intern_req(env, "runAsync"), kind = .Func, func_id = as_fn}))
	assert(core_ir.add_export(b, {name = intern_req(env, "runCps"), kind = .Func, func_id = cps_fn}))
}

@(test)
test_effects_fail_try_finally_async_cps :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)
	b: core_ir.Core_Builder
	init_builder(t, &env, &b, "eff")
	defer core_ir.builder_destroy(&b)
	build_effects_module(&env, &b)
	mod := core_ir.builder_finish(&b)
	bufs: Emit_Out_Bufs
	bufs_init(&env, &bufs)
	defer bufs_destroy(&bufs)
	res := verify_and_emit(t, &env, &mod, "", Emit_Options{virtual_clock = true}, &bufs, false)
	testing.expect(t, res.ok)
	js := base.get_builder_string(&bufs.js_buf)
	testing.expect(t, !strings.contains(js, "new Error"))
	testing.expect(t, strings.contains(js, "Symbol.for(\"exp.fail.v1\")"))
	testing.expect(t, strings.contains(js, "$err.k = 0; $err.v = undefined;"))
	testing.expect(t, strings.contains(js, "$fiber.errK = $err.k; $fiber.errV = $err.v;"))
	testing.expect(t, strings.contains(js, "$makeVClock()"))
	testing.expect(t, strings.contains(js, "$run=(g,c=0)=>"))
	testing.expect(t, strings.contains(js, "$cf = { fn: "))
	testing.expect(t, strings.contains(js, "return { $ok: false, error:"))
}

@(test)
test_abortive_and_service_handlers :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)
	b: core_ir.Core_Builder
	init_builder(t, &env, &b, "hdl")
	defer core_ir.builder_destroy(&b)
	pt := init_prim_types(&b)
	ps, pl, _ := core_ir.add_type_id_list(&b, []base.Type_Id{pt.float_ty})
	eff_id := must_id(core_ir.add_effect(&b, intern_req(&env, "Abort"), []core_ir.Core_Effect_Op_Desc{{
		name = intern_req(&env, "stop"), params_start = ps, params_len = pl,
		ret_type = pt.never_ty, is_abortive = true,
	}}, .Abortive))
	cl_fn := must_id(core_ir.reserve_func(&b, intern_req(&env, "stop_cl"), pt.float_ty, {}, .Pure))
	core_ir.begin_func_locals(&b, cl_fn)
	px := add_param_req(&env, &b, cl_fn, "x", pt.float_ty)
	core_ir.set_func_body(&b, cl_fn, must_id(core_ir.emit_local_get(&b, px, pt.float_ty)))
	hid := must_id(core_ir.add_handler(
		&b, intern_req(&env, "HAbort"), eff_id, .Abortive,
		[]core_ir.Core_Handler_Clause{{op_index = 0, clause_fn = cl_fn}},
	))
	hty := must_id(core_ir.add_type(&b, {kind = .Handler, handler_effect_id = eff_id}))
	fn := must_id(core_ir.reserve_func(&b, intern_req(&env, "runAbort"), pt.float_ty, {}, .Pure))
	core_ir.begin_func_locals(&b, fn)
	cap_l := add_local_req(&env, &b, fn, "cap", hty)
	hnew := must_id(core_ir.emit_handler_new(&b, hid, nil, hty))
	v42 := must_id(core_ir.emit_const_float(&b, pt.float_ty, 42.0))
	perf := must_id(core_ir.emit_perform_control(
		&b, cap_l, 0, []base.Core_Id{v42}, pt.float_ty, {.Abortive}, .Pure,
	))
	hs := must_id(core_ir.emit_handle_scope(
		&b, .Abortive, perf, []core_ir.Handle_Binding{{cap_local = cap_l, handler_expr = hnew}},
		base.INVALID_FUNC, pt.float_ty, {}, .Pure,
	))
	core_ir.set_func_body(&b, fn, hs)
	assert(core_ir.add_export(&b, {name = intern_req(&env, "runAbort"), kind = .Func, func_id = fn}))
	mod := core_ir.builder_finish(&b)
	bufs: Emit_Out_Bufs
	bufs_init(&env, &bufs)
	defer bufs_destroy(&bufs)
	res := verify_and_emit(t, &env, &mod, "", Emit_Options{}, &bufs, false)
	testing.expect(t, res.ok)
	js := base.get_builder_string(&bufs.js_buf)
	testing.expect(t, strings.contains(js, "const $ABORT=Object.freeze"))
	testing.expect(t, strings.contains(js, "let cap;"))
	testing.expect(t, strings.contains(js, "++$abortSeq"))
	testing.expect(t, strings.contains(js, "throw $ABORT;"))
	testing.expect(t, strings.contains(js, "$ex === $ABORT"))
}

@(test)
test_extern_js_bindings_and_validation :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)
	b: core_ir.Core_Builder
	init_builder(t, &env, &b, "ext")
	defer core_ir.builder_destroy(&b)
	pt := init_prim_types(&b)
	eff := core_ir.Effect_Flags{.Async, .Fail}
	meta := core_ir.Js_Extern_Meta{
		binding_kind    = .Module,
		module_name     = intern_req(&env, "node:fs/promises"),
		foreign_name    = intern_req(&env, "readFile"),
		is_async_bridge = true,
		throws_fail_ty  = pt.str_ty,
	}
	ext_id := must_id(core_ir.add_extern(
		&b, intern_req(&env, "readText"), []base.Type_Id{pt.str_ty}, pt.str_ty, eff, .Async_Fail, meta,
	))
	fn := must_id(core_ir.reserve_func(&b, intern_req(&env, "load"), pt.str_ty, eff, .Async_Fail))
	core_ir.begin_func_locals(&b, fn)
	p := add_param_req(&env, &b, fn, "path", pt.str_ty)
	gp := must_id(core_ir.emit_local_get(&b, p, pt.str_ty))
	ce := must_id(core_ir.emit_call_extern(
		&b, ext_id, []base.Core_Id{gp}, pt.str_ty, eff, .Async_Fail,
	))
	core_ir.set_func_body(&b, fn, ce)
	assert(core_ir.add_export(&b, {name = intern_req(&env, "load"), kind = .Func, func_id = fn}))
	mod := core_ir.builder_finish(&b)
	bufs: Emit_Out_Bufs
	bufs_init(&env, &bufs)
	defer bufs_destroy(&bufs)
	res := verify_and_emit(t, &env, &mod, "", Emit_Options{}, &bufs)
	testing.expect(t, res.ok)
	js := base.get_builder_string(&bufs.js_buf)
	want_imp := "import { readFile as $ext_1 } from \"node:fs/promises\";"
	testing.expect(t, strings.contains(js, want_imp))
	testing.expect(t, strings.contains(js, "await $ext_1("))
	testing.expect(t, strings.contains(js, "} catch ($ex) {"))
	testing.expect(t, strings.contains(js, "$eS("))
}

@(test)
test_sourcemap_v3_and_vlq :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)
	vb: base.Byte_Builder
	base.builder_init(&vb, env.out_alloc, 64)
	defer base.builder_destroy(&vb)
	vals := [?]i64{0, 1, -1, 15, 16, -16, 1000}
	want := [?]string{"A", "C", "D", "e", "gB", "hB", "w+B"}
	for i := 0; i < len(vals); i += 1 {
		base.reset(&vb)
		testing.expect(t, encode_vlq_into(&vb, vals[i]))
		testing.expect_value(t, base.get_builder_string(&vb), want[i])
	}
	src := "line0\n\xF0\x9F\x98\x80abc\nline2"
	sm: Source_Map_Writer
	testing.expect(t, sm_init(&sm, true, src, "app.exp", "app.mjs", env.scratch))
	defer sm_destroy(&sm, env.scratch)
	testing.expect_value(t, find_line_for_offset(&sm, 0), u32(0))
	testing.expect_value(t, find_line_for_offset(&sm, 10), u32(1))
	testing.expect_value(t, find_line_for_offset(&sm, 14), u32(2))
	testing.expect_value(t, find_line_for_offset(&sm, 2), u32(0))
	sm_record_span(&sm, base.Byte_Span{start_bytes = 10, end_bytes = 13})
	sm_advance_string(&sm, "const x = 1;\n")
	sm_record_span(&sm, base.Byte_Span{start_bytes = 14, end_bytes = 19})
	map_out: base.Byte_Builder
	base.builder_init(&map_out, env.out_alloc, 512)
	defer base.builder_destroy(&map_out)
	testing.expect(t, sm_finish(&sm, &map_out))
	s := base.get_builder_string(&map_out)
	testing.expect(t, strings.contains(s, "\"version\":3"))
	testing.expect(t, strings.contains(s, "\"file\":\"app.mjs\""))
	testing.expect(t, strings.contains(s, "\"sources\":[\"app.exp\"]"))
	testing.expect(t, strings.contains(s, "\"names\":[]"))
	testing.expect(t, strings.contains(s, "\"mappings\":\"AACE;AACF\""))
}

@(test)
test_dts_strict_declarations :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)
	b: core_ir.Core_Builder
	init_builder(t, &env, &b, "dtsmod")
	defer core_ir.builder_destroy(&b)
	pt := init_prim_types(&b)
	uid_ty := must_id(core_ir.add_type(&b, {
		kind = .Int, name = intern_req(&env, "UserId"), underlying_type = pt.int_ty,
		is_erased_distinct = true,
	}))
	map_ty := must_id(core_ir.add_type(&b, {
		kind = .Map, elem_type = pt.str_ty, value_type = uid_ty,
	}))
	opt_ty := must_id(core_ir.add_type(&b, {kind = .Option, elem_type = pt.str_ty}))
	r_fs, r_fl, _ := core_ir.add_type_fields(&b, []core_ir.Core_Type_Field{
		{name = intern_req(&env, "tags"), type_id = map_ty},
		{name = intern_req(&env, "id"), type_id = uid_ty},
	})
	user_ty := must_id(core_ir.add_type(&b, {
		kind = .Record, name = intern_req(&env, "User"), fields_start = r_fs, fields_len = r_fl,
	}))
	eff := core_ir.Effect_Flags{.Async, .Fail}
	fn := must_id(core_ir.reserve_func(&b, intern_req(&env, "lookup"), opt_ty, eff, .Async_Fail))
	core_ir.begin_func_locals(&b, fn)
	_ = add_param_req(&env, &b, fn, "u", user_ty)
	none_n := must_id(core_ir.emit_node(&b, .Option_None, opt_ty, {}, {}, {}, .Pure))
	core_ir.set_func_body(&b, fn, none_n)
	assert(core_ir.add_export(&b, {name = intern_req(&env, "UserId"), kind = .Type, type_id = uid_ty}))
	assert(core_ir.add_export(&b, {name = intern_req(&env, "User"), kind = .Type, type_id = user_ty}))
	assert(core_ir.add_export(&b, {name = intern_req(&env, "lookup"), kind = .Func, func_id = fn}))
	mod := core_ir.builder_finish(&b)
	bufs: Emit_Out_Bufs
	bufs_init(&env, &bufs)
	defer bufs_destroy(&bufs)
	res := verify_and_emit(t, &env, &mod, "", Emit_Options{emit_dts = true}, &bufs, false)
	testing.expect(t, res.ok)
	dts := base.get_builder_string(&bufs.dts_buf)
	want_uid := "export type UserId = bigint & { readonly __exp_brand: \"UserId\" };"
	testing.expect(t, strings.contains(dts, want_uid))
	testing.expect(t, strings.contains(dts, "export interface User {"))
	testing.expect(t, strings.contains(dts, "readonly id: UserId;"))
	testing.expect(t, strings.contains(dts, "readonly tags: ReadonlyMap<string, UserId>;"))
	testing.expect(t, strings.contains(dts, "Promise<ExpResult<string | undefined, unknown>>"))
	testing.expect(t, !strings.contains(dts, "$f"))
}

@(test)
test_depth_limit_determinism_and_runtime_budget :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)
	b: core_ir.Core_Builder
	init_builder(t, &env, &b, "deep")
	defer core_ir.builder_destroy(&b)
	pt := init_prim_types(&b)
	fn := must_id(core_ir.reserve_func(&b, intern_req(&env, "deep"), pt.float_ty, {}, .Pure))
	core_ir.begin_func_locals(&b, fn)
	cur := must_id(core_ir.emit_const_float(&b, pt.float_ty, 1.0))
	for i := u32(0); i < core_ir.MAX_IR_DEPTH + 4; i += 1 {
		cur = must_id(core_ir.emit_unary(&b, .Neg_Float, cur, pt.float_ty))
	}
	core_ir.set_func_body(&b, fn, cur)
	mod := core_ir.builder_finish(&b)
	bufs: Emit_Out_Bufs
	bufs_init(&env, &bufs)
	defer bufs_destroy(&bufs)
	res := verify_and_emit(t, &env, &mod, "", Emit_Options{}, &bufs, false)
	testing.expect(t, !res.ok)
	testing.expect_value(t, res.error, Emit_Error_Kind.Max_Depth_Exceeded)

	base.virtual_arena_reset(&env.scratch_va)
	b2: core_ir.Core_Builder
	init_builder(t, &env, &b2, "det")
	defer core_ir.builder_destroy(&b2)
	build_tier0_shape_module(&env, &b2)
	mod2 := core_ir.builder_finish(&b2)
	out_a, out_b: Emit_Out_Bufs
	bufs_init(&env, &out_a)
	defer bufs_destroy(&out_a)
	bufs_init(&env, &out_b)
	defer bufs_destroy(&out_b)
	opts := Emit_Options{emit_source_map = true, emit_dts = true}
	r1 := verify_and_emit(t, &env, &mod2, "export fn area(x)\n", opts, &out_a)
	base.virtual_arena_reset(&env.scratch_va)
	r2 := verify_and_emit(t, &env, &mod2, "export fn area(x)\n", opts, &out_b)
	testing.expect(t, r1.ok && r2.ok)
	js_a, js_b := base.get_builder_string(&out_a.js_buf), base.get_builder_string(&out_b.js_buf)
	mp_a, mp_b := base.get_builder_string(&out_a.map_buf), base.get_builder_string(&out_b.map_buf)
	dt_a, dt_b := base.get_builder_string(&out_a.dts_buf), base.get_builder_string(&out_b.dts_buf)
	testing.expect_value(t, js_a, js_b)
	testing.expect_value(t, mp_a, mp_b)
	testing.expect_value(t, dt_a, dt_b)

	rt_buf: base.Byte_Builder
	base.builder_init(&rt_buf, env.out_alloc, 32768)
	defer base.builder_destroy(&rt_buf)
	core_rt := Runtime_Needs{
		.Defect, .Fail_Sync, .Abort_Sync, .Option_Nested, .Rec_Open, .Extern_Validate,
		.Fmt_Show, .Fmt_Spec, .Eq_Deep, .Cmp_Deep, .Vector_Rt, .Map_Rt, .Async_Rt,
		.Cps_Rt, .Async_Cps_Rt,
	}
	em := Js_Emitter{js_out = &rt_buf, needs = core_rt}
	cnt, nbytes, ok := emit_runtime_helpers(&em)
	testing.expect(t, ok)
	testing.expect(t, cnt > 0)
	testing.expect(t, nbytes == rt_buf.len_bytes)
	testing.expect(t, rt_buf.len_bytes <= 8192)
	base.reset(&rt_buf)
	all_flags: Runtime_Needs
	for f in Runtime_Flag {
		all_flags += {f}
	}
	em_all := Js_Emitter{js_out = &rt_buf, needs = all_flags}
	cnt_all, _, ok_all := emit_runtime_helpers(&em_all)
	testing.expect(t, ok_all && cnt_all > cnt)
}

@(test)
test_short_circuit_and_or_lazy_rhs :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)
	b: core_ir.Core_Builder
	init_builder(t, &env, &b, "sc")
	defer core_ir.builder_destroy(&b)
	pt := init_prim_types(&b)
	fn := must_id(core_ir.reserve_func(&b, intern_req(&env, "checkSc"), pt.bool_ty, {}, .Pure))
	core_ir.begin_func_locals(&b, fn)
	l_a := add_local_req(&env, &b, fn, "a", pt.bool_ty)
	l_b := add_local_req(&env, &b, fn, "b", pt.bool_ty)
	msg := must_id(core_ir.emit_const_string(&b, pt.str_ty, "nope"))
	trap_d := core_ir.Core_Node_Data{a = u32(core_ir.Defect_Kind.Panic), b = u32(msg)}
	trap1 := must_id(core_ir.emit_node(&b, .Defect_Trap, pt.bool_ty, trap_d, {}, {}, .Pure))
	trap2 := must_id(core_ir.emit_node(&b, .Defect_Trap, pt.bool_ty, trap_d, {}, {}, .Pure))
	cf := must_id(core_ir.emit_const_bool(&b, pt.bool_ty, false))
	ct := must_id(core_ir.emit_const_bool(&b, pt.bool_ty, true))
	and_n := must_id(core_ir.emit_binary(&b, .And_Bool, cf, trap1, pt.bool_ty))
	or_n := must_id(core_ir.emit_binary(&b, .Or_Bool, ct, trap2, pt.bool_ty))
	b1 := must_id(core_ir.emit_let_bind(&b, l_a, and_n, pt.unit_ty))
	b2 := must_id(core_ir.emit_let_bind(&b, l_b, or_n, pt.unit_ty))
	ga := must_id(core_ir.emit_local_get(&b, l_a, pt.bool_ty))
	gb := must_id(core_ir.emit_local_get(&b, l_b, pt.bool_ty))
	ret := must_id(core_ir.emit_binary(&b, .Or_Bool, ga, gb, pt.bool_ty))
	seq_n := must_id(core_ir.emit_seq(&b, []base.Core_Id{b1, b2, ret}, pt.bool_ty))
	core_ir.set_func_body(&b, fn, seq_n)
	assert(core_ir.add_export(&b, {name = intern_req(&env, "checkSc"), kind = .Func, func_id = fn}))
	mod := core_ir.builder_finish(&b)
	bufs: Emit_Out_Bufs
	bufs_init(&env, &bufs)
	defer bufs_destroy(&bufs)
	res := verify_and_emit(t, &env, &mod, "", Emit_Options{}, &bufs)
	testing.expect(t, res.ok)
	js := base.get_builder_string(&bufs.js_buf)
	testing.expect(t, strings.contains(js, "let $t0 = false;\n  if ($t0) {\n"))
	testing.expect(t, strings.contains(js, "let $t1 = true;\n  if (!$t1) {\n"))
	testing.expect(t, !strings.contains(js, "($t0 &&"))
	testing.expect(t, !strings.contains(js, "($t1 ||"))
}

@(private = "file")
build_closure_capture_order_module :: proc(env: ^Test_Env, b: ^core_ir.Core_Builder) {
	pt := init_prim_types(b)
	fn_cap := must_id(core_ir.reserve_func(b, intern_req(env, "clos_cap"), pt.float_ty, {}, .Pure))
	core_ir.begin_func_locals(b, fn_cap)
	pa := add_param_req(env, b, fn_cap, "a", pt.float_ty)
	pc := must_id(core_ir.add_func_cap_param(b, fn_cap, {
		name = intern_req(env, "c"), type_id = pt.float_ty, ownership = .Lent,
	}))
	ga := must_id(core_ir.emit_local_get(b, pa, pt.float_ty))
	gc := must_id(core_ir.emit_local_get(b, pc, pt.float_ty))
	core_ir.set_func_body(b, fn_cap, must_id(core_ir.emit_binary(b, .Add_Float, ga, gc, pt.float_ty)))

	fn_par := must_id(core_ir.reserve_func(b, intern_req(env, "clos_par"), pt.float_ty, {}, .Pure))
	core_ir.begin_func_locals(b, fn_par)
	pp0 := add_param_req(env, b, fn_par, "c", pt.float_ty)
	pp1 := add_param_req(env, b, fn_par, "a", pt.float_ty)
	gp0 := must_id(core_ir.emit_local_get(b, pp0, pt.float_ty))
	gp1 := must_id(core_ir.emit_local_get(b, pp1, pt.float_ty))
	sub_n := must_id(core_ir.emit_binary(b, .Sub_Float, gp0, gp1, pt.float_ty))
	core_ir.set_func_body(b, fn_par, sub_n)

	ps, pl, _ := core_ir.add_type_id_list(b, []base.Type_Id{pt.float_ty})
	fn_ty := must_id(core_ir.add_type(b, {
		kind = .Fn, fn_params_start = ps, fn_params_len = pl, fn_ret = pt.float_ty,
	}))
	mk := must_id(core_ir.reserve_func(b, intern_req(env, "makeClos"), pt.float_ty, {}, .Pure))
	core_ir.begin_func_locals(b, mk)
	px := add_param_req(env, b, mk, "x", pt.float_ty)
	gx := must_id(core_ir.emit_local_get(b, px, pt.float_ty))
	f1 := must_id(core_ir.emit_const_float(b, pt.float_ty, 1.0))
	ex1, _ := core_ir.push_extra(b, []u32{0, 1, u32(gx)})
	c1 := must_id(core_ir.emit_node(b, .Closure_New, fn_ty, {a = ex1, b = u32(fn_cap)}, {}, {}, .Pure))
	ex2, _ := core_ir.push_extra(b, []u32{0, 1, u32(gx)})
	c2 := must_id(core_ir.emit_node(b, .Closure_New, fn_ty, {a = ex2, b = u32(fn_par)}, {}, {}, .Pure))
	r1 := must_id(core_ir.emit_call_indirect(b, c1, []base.Core_Id{f1}, nil, pt.float_ty))
	r2 := must_id(core_ir.emit_call_indirect(b, c2, []base.Core_Id{f1}, nil, pt.float_ty))
	core_ir.set_func_body(b, mk, must_id(core_ir.emit_binary(b, .Add_Float, r1, r2, pt.float_ty)))
	assert(core_ir.add_export(b, {name = intern_req(env, "makeClos"), kind = .Func, func_id = mk}))
}

@(test)
test_closure_capture_argument_order :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)
	b: core_ir.Core_Builder
	init_builder(t, &env, &b, "clos")
	defer core_ir.builder_destroy(&b)
	build_closure_capture_order_module(&env, &b)
	mod := core_ir.builder_finish(&b)
	bufs: Emit_Out_Bufs
	bufs_init(&env, &bufs)
	defer bufs_destroy(&bufs)
	res := verify_and_emit(t, &env, &mod, "", Emit_Options{}, &bufs)
	testing.expect(t, res.ok)
	js := base.get_builder_string(&bufs.js_buf)
	testing.expect(t, strings.contains(js, "($a0) => $f1_clos_cap($a0, x)"))
	testing.expect(t, !strings.contains(js, "$f1_clos_cap(x,"))
	testing.expect(t, strings.contains(js, "(...$a) => $f2_clos_par(x, ...$a)"))
}

@(private = "file")
build_show_fmt_opt_list_module :: proc(env: ^Test_Env, b: ^core_ir.Core_Builder) {
	pt := init_prim_types(b)
	opt_i := must_id(core_ir.add_type(b, {kind = .Option, elem_type = pt.int_ty}))
	opt_opt_i := must_id(core_ir.add_type(b, {kind = .Option, elem_type = opt_i}))
	list_i := must_id(core_ir.add_type(b, {kind = .List, elem_type = pt.int_ty}))
	cust_fn := must_id(core_ir.reserve_func(b, intern_req(env, "myShow"), pt.str_ty, {}, .Pure))
	core_ir.begin_func_locals(b, cust_fn)
	_ = add_param_req(env, b, cust_fn, "v", pt.float_ty)
	core_ir.set_func_body(b, cust_fn, must_id(core_ir.emit_const_string(b, pt.str_ty, "custom")))

	fn := must_id(core_ir.reserve_func(b, intern_req(env, "fmtDemo"), pt.str_ty, {}, .Pure))
	core_ir.begin_func_locals(b, fn)
	po := add_param_req(env, b, fn, "o", opt_i)
	poo := add_param_req(env, b, fn, "oo", opt_opt_i)
	pl := add_param_req(env, b, fn, "xs", list_i)
	go1 := must_id(core_ir.emit_local_get(b, po, opt_i))
	go2 := must_id(core_ir.emit_local_get(b, poo, opt_opt_i))
	gl := must_id(core_ir.emit_local_get(b, pl, list_i))
	i0 := must_id(core_ir.emit_const_int(b, pt.int_ty, 0))
	f1 := must_id(core_ir.emit_const_float(b, pt.float_ty, 1.0))
	s_opt := must_id(core_ir.emit_node(b, .Show_Value, pt.str_ty, {a = u32(go1)}, {}, {}, .Pure))
	s_nest := must_id(core_ir.emit_node(b, .Show_Value, pt.str_ty, {a = u32(go2)}, {}, {}, .Pure))
	s_cust := must_id(core_ir.emit_node(
		b, .Show_Value, pt.str_ty, {a = u32(f1), b = u32(cust_fn)}, {}, {}, .Pure,
	))
	sp_id := intern_req(env, ">10")
	f_opt := must_id(core_ir.emit_node(
		b, .String_Format, pt.str_ty, {a = u32(go1), b = u32(sp_id)}, {}, {}, .Pure,
	))
	lg_opt := must_id(core_ir.emit_node(
		b, .List_Get, opt_i, {a = u32(gl), b = u32(i0)}, {}, {}, .Pure,
	))
	s_lg := must_id(core_ir.emit_node(b, .Show_Value, pt.str_ty, {a = u32(lg_opt)}, {}, {}, .Pure))
	cat_parts := []u32{u32(s_opt), u32(s_nest), u32(s_cust), u32(f_opt), u32(s_lg)}
	cat_ex, _ := core_ir.push_extra(b, cat_parts)
	cat := must_id(core_ir.emit_node(
		b, .String_Concat, pt.str_ty, {a = cat_ex, b = 5}, {}, {}, .Pure,
	))
	core_ir.set_func_body(b, fn, cat)
	assert(core_ir.add_export(b, {name = intern_req(env, "fmtDemo"), kind = .Func, func_id = fn}))
}

@(test)
test_show_fmt_option_custom_and_list_get_opt :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)
	b: core_ir.Core_Builder
	init_builder(t, &env, &b, "fmt")
	defer core_ir.builder_destroy(&b)
	build_show_fmt_opt_list_module(&env, &b)
	mod := core_ir.builder_finish(&b)
	bufs: Emit_Out_Bufs
	bufs_init(&env, &bufs)
	defer bufs_destroy(&bufs)
	res := verify_and_emit(t, &env, &mod, "", Emit_Options{}, &bufs)
	testing.expect(t, res.ok)
	js := base.get_builder_string(&bufs.js_buf)
	testing.expect(t, strings.contains(js, "$sO(o, 0)"))
	testing.expect(t, strings.contains(js, "$sO(oo, 2)"))
	testing.expect(t, strings.contains(js, "$f1_myShow(1)"))
	testing.expect(t, strings.contains(js, "$fmt(o, \">10\", 1)"))
	testing.expect(t, strings.contains(js, "$listGetOpt(xs, 0)"))
}

@(private = "file")
Marshal_Test_Types :: struct {
	pt:         Prim_Types,
	invoice_ty: base.Type_Id,
	pay_ty:     base.Type_Id,
	tree_ty:    base.Type_Id,
	opt_opt_i:  base.Type_Id,
	map_si:     base.Type_Id,
	err_ty:     base.Type_Id,
}

@(private = "file")
init_marshal_test_types :: proc(env: ^Test_Env, b: ^core_ir.Core_Builder) -> Marshal_Test_Types {
	pt := init_prim_types(b)
	inv_fs, inv_fl, _ := core_ir.add_type_fields(b, []core_ir.Core_Type_Field{
		{name = intern_req(env, "id"), type_id = pt.int_ty},
		{name = intern_req(env, "note"), type_id = pt.str_ty},
	})
	inv_cs, inv_cl, _ := core_ir.add_type_ctors(b, []core_ir.Core_Ctor_Desc{{
		name = intern_req(env, "Invoice"), tag = 0, fields_start = inv_fs, fields_len = inv_fl,
		has_named_fields = true,
	}})
	inv_ty := must_id(core_ir.add_type(b, {
		kind = .Variant, name = intern_req(env, "Invoice"), ctors_start = inv_cs, ctors_len = inv_cl,
	}))
	p0_fs, p0_fl, _ := core_ir.add_type_fields(b, []core_ir.Core_Type_Field{{type_id = pt.int_ty}})
	p1_fs, p1_fl, _ := core_ir.add_type_fields(b, []core_ir.Core_Type_Field{
		{type_id = pt.int_ty}, {type_id = pt.str_ty},
	})
	pay_cs, pay_cl, _ := core_ir.add_type_ctors(b, []core_ir.Core_Ctor_Desc{
		{name = intern_req(env, "Cash"), tag = 0, fields_start = p0_fs, fields_len = p0_fl},
		{name = intern_req(env, "Card"), tag = 1, fields_start = p1_fs, fields_len = p1_fl},
		{name = intern_req(env, "Free"), tag = 2},
	})
	pay_ty := must_id(core_ir.add_type(b, {
		kind = .Variant, name = intern_req(env, "Payment"), ctors_start = pay_cs, ctors_len = pay_cl,
	}))
	lf_fs, lf_fl, _ := core_ir.add_type_fields(b, []core_ir.Core_Type_Field{{type_id = pt.int_ty}})
	nd_fs, nd_fl, _ := core_ir.add_type_fields(b, []core_ir.Core_Type_Field{
		{type_id = pt.unit_ty}, {type_id = pt.unit_ty},
	})
	tr_cs, tr_cl, _ := core_ir.add_type_ctors(b, []core_ir.Core_Ctor_Desc{
		{name = intern_req(env, "Leaf"), tag = 0, fields_start = lf_fs, fields_len = lf_fl},
		{name = intern_req(env, "Node"), tag = 1, fields_start = nd_fs, fields_len = nd_fl},
	})
	tree_ty := must_id(core_ir.add_type(b, {
		kind = .Variant, name = intern_req(env, "Tree"), ctors_start = tr_cs, ctors_len = tr_cl,
	}))
	b.fields_table.items[nd_fs].type_id = tree_ty
	b.fields_table.items[nd_fs + 1].type_id = tree_ty
	opt_i := must_id(core_ir.add_type(b, {kind = .Option, elem_type = pt.int_ty}))
	opt_opt_i := must_id(core_ir.add_type(b, {kind = .Option, elem_type = opt_i}))
	map_si := must_id(core_ir.add_type(b, {
		kind = .Map, elem_type = pt.str_ty, value_type = pt.int_ty,
	}))
	e_fs, e_fl, _ := core_ir.add_type_fields(b, []core_ir.Core_Type_Field{{type_id = pt.int_ty}})
	e_cs, e_cl, _ := core_ir.add_type_ctors(b, []core_ir.Core_Ctor_Desc{
		{name = intern_req(env, "BadCode"), tag = 0, fields_start = e_fs, fields_len = e_fl},
	})
	err_ty := must_id(core_ir.add_type(b, {
		kind = .Variant, name = intern_req(env, "ApiErr"), ctors_start = e_cs, ctors_len = e_cl,
	}))
	return {pt, inv_ty, pay_ty, tree_ty, opt_opt_i, map_si, err_ty}
}

@(private = "file")
add_echo_export :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	name: string,
	ty: base.Type_Id,
) {
	fn := must_id(core_ir.reserve_func(b, intern_req(env, name), ty, {}, .Pure))
	core_ir.begin_func_locals(b, fn)
	p := add_param_req(env, b, fn, "v", ty)
	core_ir.set_func_body(b, fn, must_id(core_ir.emit_local_get(b, p, ty)))
	assert(core_ir.add_export(b, {name = intern_req(env, name), kind = .Func, func_id = fn}))
}

@(private = "file")
build_marshal_boundary_module :: proc(env: ^Test_Env, b: ^core_ir.Core_Builder) {
	mt := init_marshal_test_types(env, b)
	add_echo_export(env, b, "echoInvoice", mt.invoice_ty)
	add_echo_export(env, b, "echoPayment", mt.pay_ty)
	add_echo_export(env, b, "echoTree", mt.tree_ty)
	add_echo_export(env, b, "echoNestedOpt", mt.opt_opt_i)
	add_echo_export(env, b, "echoMap", mt.map_si)
	fail_fn := must_id(core_ir.reserve_func(
		b, intern_req(env, "failWithCode"), mt.pt.int_ty, {.Fail}, .Fail,
	))
	core_ir.begin_func_locals(b, fail_fn)
	pn := add_param_req(env, b, fail_fn, "n", mt.pt.int_ty)
	gn := must_id(core_ir.emit_local_get(b, pn, mt.pt.int_ty))
	ev := must_id(core_ir.emit_variant_new(b, 0, []base.Core_Id{gn}, mt.err_ty))
	raise_n := must_id(core_ir.emit_perform_fail(b, ev, mt.err_ty, mt.pt.never_ty))
	core_ir.set_func_body(b, fail_fn, raise_n)
	assert(core_ir.add_export(b, {
		name = intern_req(env, "Invoice"), kind = .Type, type_id = mt.invoice_ty,
	}))
	assert(core_ir.add_export(b, {
		name = intern_req(env, "Payment"), kind = .Type, type_id = mt.pay_ty,
	}))
	assert(core_ir.add_export(b, {
		name = intern_req(env, "Tree"), kind = .Type, type_id = mt.tree_ty,
	}))
	assert(core_ir.add_export(b, {
		name = intern_req(env, "ApiErr"), kind = .Type, type_id = mt.err_ty,
	}))
	assert(core_ir.add_export(b, {
		name = intern_req(env, "failWithCode"), kind = .Func, func_id = fail_fn,
	}))
}

@(test)
test_marshal_variants_recursive_option_map_fail :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)
	b: core_ir.Core_Builder
	init_builder(t, &env, &b, "marshal_all")
	defer core_ir.builder_destroy(&b)
	build_marshal_boundary_module(&env, &b)
	mod := core_ir.builder_finish(&b)
	bufs: Emit_Out_Bufs
	bufs_init(&env, &bufs)
	defer bufs_destroy(&bufs)
	res := verify_and_emit(t, &env, &mod, "", Emit_Options{emit_dts = true}, &bufs, false)
	testing.expect(t, res.ok)
	js := base.get_builder_string(&bufs.js_buf)
	dts := base.get_builder_string(&bufs.dts_buf)
	testing.expect(t, strings.contains(js, "export function echoInvoice($p0)"))
	testing.expect(t, strings.contains(js, "id: $inInt(v.id), note: v.note"))
	testing.expect(t, strings.contains(js, "id: $outInt(v.id), note: v.note"))
	testing.expect(t, strings.contains(js, "case 2: return v;"))
	testing.expect(t, strings.contains(js, "function $mO9(v)"))
	testing.expect(t, strings.contains(js, "_0: $mO9(v._0), _1: $mO9(v._1)"))
	testing.expect(t, strings.contains(js, "return new $Opt(v.d);"))
	testing.expect(t, strings.contains(js, "$inMap(v, 0, $inInt)"))
	testing.expect(t, strings.contains(js, "$outMap(v, 0, $outInt)"))
	testing.expect(t, strings.contains(js, "function $mErr(k, v)"))
	testing.expect(t, strings.contains(js, "error: $mErr($k, $e)"))
	testing.expect(t, strings.contains(dts, "export type Invoice ="))
	testing.expect(t, strings.contains(dts, "Map<string, bigint>"))
	testing.expect(t, strings.contains(dts, "Result<bigint, unknown>"))
}

@(private = "file")
build_extern_throws_and_dot_global_module :: proc(env: ^Test_Env, b: ^core_ir.Core_Builder) {
	pt := init_prim_types(b)
	fs_fs, fs_fl, _ := core_ir.add_type_fields(b, []core_ir.Core_Type_Field{{type_id = pt.str_ty}})
	fs_cs, fs_cl, _ := core_ir.add_type_ctors(b, []core_ir.Core_Ctor_Desc{
		{name = intern_req(env, "FsFailed"), tag = 0, fields_start = fs_fs, fields_len = fs_fl},
	})
	fs_err_ty := must_id(core_ir.add_type(b, {
		kind = .Variant, name = intern_req(env, "FsError"), ctors_start = fs_cs, ctors_len = fs_cl,
	}))
	st_fs, st_fl, _ := core_ir.add_type_fields(b, []core_ir.Core_Type_Field{
		{name = intern_req(env, "size"), type_id = pt.int_ty},
	})
	stats_ty := must_id(core_ir.add_type(b, {
		kind = .Record, name = intern_req(env, "JsStats"), fields_start = st_fs, fields_len = st_fl,
	}))
	stat_meta := core_ir.Js_Extern_Meta{
		binding_kind    = .Module,
		module_name     = intern_req(env, "node:fs/promises"),
		foreign_name    = intern_req(env, "stat"),
		is_async_bridge = true,
		throws_fail_ty  = fs_err_ty,
		throws_ctor_tag = -1,
	}
	stat_ext := must_id(core_ir.add_extern(
		b, intern_req(env, "jsStat"), []base.Type_Id{pt.str_ty}, stats_ty,
		{.Async, .Fail}, .Async_Fail, stat_meta,
	))
	json_meta := core_ir.Js_Extern_Meta{
		binding_kind    = .Global,
		foreign_name    = intern_req(env, "JSON.parse"),
		throws_fail_ty  = fs_err_ty,
		throws_ctor_tag = -1,
	}
	json_ext := must_id(core_ir.add_extern(
		b, intern_req(env, "jsJsonParse"), []base.Type_Id{pt.str_ty}, stats_ty,
		{.Fail}, .Fail, json_meta,
	))
	fn1 := must_id(core_ir.reserve_func(
		b, intern_req(env, "statFile"), stats_ty, {.Async, .Fail}, .Async_Fail,
	))
	core_ir.begin_func_locals(b, fn1)
	p1 := add_param_req(env, b, fn1, "path", pt.str_ty)
	g1 := must_id(core_ir.emit_local_get(b, p1, pt.str_ty))
	c1 := must_id(core_ir.emit_call_extern(
		b, stat_ext, []base.Core_Id{g1}, stats_ty, {.Async, .Fail}, .Async_Fail,
	))
	core_ir.set_func_body(b, fn1, c1)

	fn2 := must_id(core_ir.reserve_func(
		b, intern_req(env, "parseStats"), stats_ty, {.Fail}, .Fail,
	))
	core_ir.begin_func_locals(b, fn2)
	p2 := add_param_req(env, b, fn2, "raw", pt.str_ty)
	g2 := must_id(core_ir.emit_local_get(b, p2, pt.str_ty))
	c2 := must_id(core_ir.emit_call_extern(
		b, json_ext, []base.Core_Id{g2}, stats_ty, {.Fail}, .Fail,
	))
	core_ir.set_func_body(b, fn2, c2)
	assert(core_ir.add_export(b, {name = intern_req(env, "statFile"), kind = .Func, func_id = fn1}))
	assert(core_ir.add_export(b, {name = intern_req(env, "parseStats"), kind = .Func, func_id = fn2}))
}

@(test)
test_extern_throws_variant_and_dot_global :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)
	b: core_ir.Core_Builder
	init_builder(t, &env, &b, "ext_dot")
	defer core_ir.builder_destroy(&b)
	build_extern_throws_and_dot_global_module(&env, &b)
	mod := core_ir.builder_finish(&b)
	bufs: Emit_Out_Bufs
	bufs_init(&env, &bufs)
	defer bufs_destroy(&bufs)
	res := verify_and_emit(t, &env, &mod, "", Emit_Options{emit_dts = true}, &bufs)
	testing.expect(t, res.ok)
	js := base.get_builder_string(&bufs.js_buf)
	testing.expect(t, strings.contains(js, "globalThis.JSON.parse("))
	testing.expect(t, !strings.contains(js, "globalThis[\"JSON.parse\"]"))
	testing.expect(t, strings.contains(js, "{ $tag: 0, _0: $exM($ex) }"))
	testing.expect(t, strings.contains(js, "$eR("))
}

@(test)
test_dts_empty_exports_emits_module_marker :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)
	b: core_ir.Core_Builder
	init_builder(t, &env, &b, "empty_exp")
	defer core_ir.builder_destroy(&b)
	pt := init_prim_types(&b)
	fn := must_id(core_ir.reserve_func(&b, intern_req(&env, "helper"), pt.int_ty, {}, .Pure))
	core_ir.begin_func_locals(&b, fn)
	core_ir.set_func_body(&b, fn, must_id(core_ir.emit_const_int(&b, pt.int_ty, 1)))
	mod := core_ir.builder_finish(&b)
	bufs: Emit_Out_Bufs
	bufs_init(&env, &bufs)
	defer bufs_destroy(&bufs)
	res := verify_and_emit(t, &env, &mod, "", Emit_Options{emit_dts = true}, &bufs)
	testing.expect(t, res.ok)
	testing.expect_value(t, base.get_builder_string(&bufs.dts_buf), "export {};\n")
}

@(private = "file")
build_export_class_test_module :: proc(env: ^Test_Env, b: ^core_ir.Core_Builder) {
	pt := init_prim_types(b)
	init_ps, init_pl, _ := core_ir.add_type_id_list(b, []base.Type_Id{pt.int_ty})
	init_ty := must_id(core_ir.add_type(b, {
		kind = .Fn, fn_params_start = init_ps, fn_params_len = init_pl,
		fn_ret = pt.int_ty, fn_abi_mode = .Pure,
	}))
	inc_ps, inc_pl, _ := core_ir.add_type_id_list(b, []base.Type_Id{pt.int_ty, pt.int_ty})
	inc_ty := must_id(core_ir.add_type(b, {
		kind = .Fn, fn_params_start = inc_ps, fn_params_len = inc_pl,
		fn_ret = pt.int_ty, fn_abi_mode = .Pure,
	}))
	ping_ps, ping_pl, _ := core_ir.add_type_id_list(b, []base.Type_Id{pt.int_ty, pt.str_ty})
	ping_ty := must_id(core_ir.add_type(b, {
		kind = .Fn, fn_params_start = ping_ps, fn_params_len = ping_pl,
		fn_ret = pt.str_ty, fn_effects = {.Async}, fn_abi_mode = .Async,
	}))
	fs, fl, _ := core_ir.add_type_fields(b, []core_ir.Core_Type_Field{
		{name = intern_req(env, "__init"), type_id = init_ty},
		{name = intern_req(env, "inc"), type_id = inc_ty},
		{name = intern_req(env, "asyncPing"), type_id = ping_ty},
	})
	rec_ty := must_id(core_ir.add_type(b, {kind = .Record, fields_start = fs, fields_len = fl}))

	f_init := must_id(core_ir.reserve_func(b, intern_req(env, "c_init"), pt.int_ty, {}, .Pure))
	core_ir.begin_func_locals(b, f_init)
	p0 := add_param_req(env, b, f_init, "x", pt.int_ty)
	core_ir.set_func_body(b, f_init, must_id(core_ir.emit_local_get(b, p0, pt.int_ty)))

	f_inc := must_id(core_ir.reserve_func(b, intern_req(env, "c_inc"), pt.int_ty, {}, .Pure))
	core_ir.begin_func_locals(b, f_inc)
	ls := add_param_req(env, b, f_inc, "s", pt.int_ty)
	ld := add_param_req(env, b, f_inc, "d", pt.int_ty)
	gs := must_id(core_ir.emit_local_get(b, ls, pt.int_ty))
	gd := must_id(core_ir.emit_local_get(b, ld, pt.int_ty))
	core_ir.set_func_body(b, f_inc, must_id(core_ir.emit_binary(b, .Add_Int, gs, gd, pt.int_ty)))

	f_ping := must_id(core_ir.reserve_func(
		b, intern_req(env, "c_ping"), pt.str_ty, {.Async}, .Async,
	))
	core_ir.begin_func_locals(b, f_ping)
	_ = add_param_req(env, b, f_ping, "s", pt.int_ty)
	lm := add_param_req(env, b, f_ping, "msg", pt.str_ty)
	core_ir.set_func_body(b, f_ping, must_id(core_ir.emit_local_get(b, lm, pt.str_ty)))

	fac := must_id(core_ir.reserve_func(b, intern_req(env, "makeCounter"), rec_ty, {}, .Pure))
	core_ir.begin_func_locals(b, fac)
	r0 := must_id(core_ir.emit_node(b, .Fn_Ref, init_ty, {a = u32(f_init)}, {}, {}, .Pure))
	r1 := must_id(core_ir.emit_node(b, .Fn_Ref, inc_ty, {a = u32(f_inc)}, {}, {}, .Pure))
	r2 := must_id(core_ir.emit_node(b, .Fn_Ref, ping_ty, {a = u32(f_ping)}, {}, {}, .Pure))
	rec_n := must_id(core_ir.emit_record_new(b, []base.Core_Id{r0, r1, r2}, rec_ty))
	core_ir.set_func_body(b, fac, rec_n)

	assert(core_ir.add_export(b, core_ir.Core_Export_Desc{
		name = intern_req(env, "makeCounter"), kind = .Func, func_id = fac,
		js_export = core_ir.Js_Export_Meta{
			export_default = true,
			class_name     = intern_req(env, "Counter"),
			extends_module = intern_req(env, "cloudflare:workers"),
			extends_name   = intern_req(env, "DurableObject"),
		},
	}))
}

@(test)
test_js_export_default_and_export_class_dts :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)
	b: core_ir.Core_Builder
	init_builder(t, &env, &b, "cls_mod")
	defer core_ir.builder_destroy(&b)
	build_export_class_test_module(&env, &b)
	mod := core_ir.builder_finish(&b)
	bufs: Emit_Out_Bufs
	bufs_init(&env, &bufs)
	defer bufs_destroy(&bufs)
	res := verify_and_emit(t, &env, &mod, "", Emit_Options{emit_dts = true}, &bufs)
	testing.expect(t, res.ok)
	js := base.get_builder_string(&bufs.js_buf)
	dts := base.get_builder_string(&bufs.dts_buf)
	testing.expect(t, strings.contains(
		js, "import { DurableObject as $__ext_cls_1 } from \"cloudflare:workers\";",
	))
	testing.expect(t, strings.contains(js, "const $__cls_desc_Counter = "))
	testing.expect(t, strings.contains(js, "export class Counter extends $__ext_cls_1 {"))
	testing.expect(t, strings.contains(js, "super(...args);"))
	testing.expect(t, strings.contains(js, "this.__exp_state = $__cls_desc_Counter.__init ?"))
	testing.expect(t, strings.contains(js, "async asyncPing(...args) {"))
	testing.expect(t, strings.contains(js, "const $fiber = $rootFiber(null);"))
	testing.expect(t, strings.contains(js, "export default Counter;"))
	testing.expect(t, strings.contains(
		dts, "import type { DurableObject as $__ext_cls_1 } from \"cloudflare:workers\";",
	))
	testing.expect(t, strings.contains(dts, "export declare class Counter extends $__ext_cls_1 {"))
	testing.expect(t, strings.contains(dts, "constructor(p0: bigint);"))
	testing.expect(t, strings.contains(dts, "inc(p0: bigint): bigint;"))
	testing.expect(t, strings.contains(dts, "asyncPing(p0: string): Promise<string>;"))
	testing.expect(t, strings.contains(dts, "export default Counter;"))
}

@(private = "file")
build_dts_codec_fn :: proc(
	env: ^Test_Env,
	b: ^core_ir.Core_Builder,
	pt: Prim_Types,
	t0, t1, t2: base.Type_Id,
) {
	p0s, p0l, _ := core_ir.add_type_id_list(b, []base.Type_Id{t0})
	enc0 := must_id(core_ir.add_type(b, {
		kind = .Fn, fn_params_start = p0s, fn_params_len = p0l, fn_ret = pt.str_ty,
	}))
	ps_str, pl_str, _ := core_ir.add_type_id_list(b, []base.Type_Id{pt.str_ty})
	dec1 := must_id(core_ir.add_type(b, {
		kind = .Fn, fn_params_start = ps_str, fn_params_len = pl_str, fn_ret = t1,
	}))
	dec2 := must_id(core_ir.add_type(b, {
		kind = .Fn, fn_params_start = ps_str, fn_params_len = pl_str, fn_ret = t2,
	}))
	cf0s, cf0l, _ := core_ir.add_type_fields(b, []core_ir.Core_Type_Field{
		{name = intern_req(env, "encode"), type_id = enc0},
	})
	cf1s, cf1l, _ := core_ir.add_type_fields(b, []core_ir.Core_Type_Field{
		{name = intern_req(env, "decode"), type_id = dec1},
	})
	cf2s, cf2l, _ := core_ir.add_type_fields(b, []core_ir.Core_Type_Field{
		{name = intern_req(env, "decode"), type_id = dec2},
	})
	c0_ty := must_id(core_ir.add_type(b, {kind = .Record, fields_start = cf0s, fields_len = cf0l}))
	c1_ty := must_id(core_ir.add_type(b, {kind = .Record, fields_start = cf1s, fields_len = cf1l}))
	c2_ty := must_id(core_ir.add_type(b, {kind = .Record, fields_start = cf2s, fields_len = cf2l}))
	vf1s, vf1l, _ := core_ir.add_type_fields(b, []core_ir.Core_Type_Field{{type_id = t1}})
	vf2s, vf2l, _ := core_ir.add_type_fields(b, []core_ir.Core_Type_Field{{type_id = t2}})
	cs, cl, _ := core_ir.add_type_ctors(b, []core_ir.Core_Ctor_Desc{
		{name = intern_req(env, "Ok"), tag = 0, fields_start = vf1s, fields_len = vf1l},
		{name = intern_req(env, "Err"), tag = 1, fields_start = vf2s, fields_len = vf2l},
	})
	env_ret := must_id(core_ir.add_type(b, {kind = .Variant, ctors_start = cs, ctors_len = cl}))
	fn_cj := must_id(core_ir.reserve_func(
		b, intern_req(env, "callJson"), env_ret, {.Async, .Fail}, .Async_Fail, {.Is_Exported},
	))
	core_ir.begin_func_locals(b, fn_cj)
	_ = add_param_req(env, b, fn_cj, "payload", t0)
	_ = add_param_req(env, b, fn_cj, "reqCodec", c0_ty)
	_ = add_param_req(env, b, fn_cj, "resCodec", c1_ty)
	_ = add_param_req(env, b, fn_cj, "errCodec", c2_ty)
	core_ir.set_func_body(b, fn_cj, must_id(core_ir.emit_node(
		b, .Defect_Trap, pt.never_ty, {a = u32(core_ir.Defect_Kind.Panic)},
	)))
	assert(core_ir.add_export(b, {name = intern_req(env, "callJson"), kind = .Func, func_id = fn_cj}))
}

@(private = "file")
build_dts_generic_and_codec_test_module :: proc(env: ^Test_Env, b: ^core_ir.Core_Builder) {
	pt := init_prim_types(b)
	t0 := must_id(core_ir.add_type(b, {kind = .Poly_Var, poly_var_index = 0}))
	t1 := must_id(core_ir.add_type(b, {kind = .Poly_Var, poly_var_index = 1}))
	t2 := must_id(core_ir.add_type(b, {kind = .Poly_Var, poly_var_index = 2}))
	ef_s, ef_l, _ := core_ir.add_type_fields(b, []core_ir.Core_Type_Field{
		{name = intern_req(env, "db"), type_id = pt.str_ty},
	})
	env_ty := must_id(core_ir.add_type(b, {
		kind = .Record, name = intern_req(env, "Env"), fields_start = ef_s, fields_len = ef_l,
	}))
	assert(core_ir.add_export(b, {name = intern_req(env, "Env"), kind = .Type, type_id = env_ty}))
	fp_s, fp_l, _ := core_ir.add_type_id_list(b, []base.Type_Id{pt.str_ty, env_ty})
	fetch_ty := must_id(core_ir.add_type(b, {
		kind = .Fn, fn_params_start = fp_s, fn_params_len = fp_l,
		fn_ret = pt.str_ty, fn_abi_mode = .Async,
	}))
	sched_ty := must_id(core_ir.add_type(b, {
		kind = .Fn, fn_params_start = fp_s, fn_params_len = fp_l,
		fn_ret = pt.unit_ty, fn_abi_mode = .Async,
	}))
	opt_sched := must_id(core_ir.add_type(b, {kind = .Option, elem_type = sched_ty}))
	wf_s, wf_l, _ := core_ir.add_type_fields(b, []core_ir.Core_Type_Field{
		{name = intern_req(env, "fetch"), type_id = fetch_ty},
		{name = intern_req(env, "scheduled"), type_id = opt_sched},
	})
	w_ty := must_id(core_ir.add_type(b, {kind = .Record, fields_start = wf_s, fields_len = wf_l}))
	f_w := must_id(core_ir.reserve_func(b, intern_req(env, "w_fetch"), pt.str_ty, {.Async}, .Async))
	core_ir.begin_func_locals(b, f_w)
	lr := add_param_req(env, b, f_w, "req", pt.str_ty)
	_ = add_param_req(env, b, f_w, "env", env_ty)
	core_ir.set_func_body(b, f_w, must_id(core_ir.emit_local_get(b, lr, pt.str_ty)))
	fn_r := must_id(core_ir.emit_node(b, .Fn_Ref, fetch_ty, {a = u32(f_w)}))
	none_s := must_id(core_ir.emit_node(b, .Option_None, opt_sched, {}))
	w_init := must_id(core_ir.emit_record_new(b, []base.Core_Id{fn_r, none_s}, w_ty))
	g_app := must_id(core_ir.add_global(
		b, intern_req(env, "workerApp"), w_ty, w_init, {.Is_Exported},
	))
	assert(core_ir.add_export(b, {
		name = intern_req(env, "workerApp"), kind = .Global, global_id = g_app,
	}))
	list_t0 := must_id(core_ir.add_type(b, {kind = .List, elem_type = t0}))
	g_u := must_id(core_ir.add_global(
		b, intern_req(env, "unboundList"), list_t0, must_id(core_ir.emit_list_new(b, nil, list_t0)),
		{.Is_Exported},
	))
	assert(core_ir.add_export(b, {
		name = intern_req(env, "unboundList"), kind = .Global, global_id = g_u,
	}))
	build_dts_codec_fn(env, b, pt, t0, t1, t2)
}

@(test)
test_dts_generic_instantiation_and_multi_tparams :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)
	b: core_ir.Core_Builder
	init_builder(t, &env, &b, "dts_gen")
	defer core_ir.builder_destroy(&b)
	build_dts_generic_and_codec_test_module(&env, &b)
	mod := core_ir.builder_finish(&b)
	bufs: Emit_Out_Bufs
	bufs_init(&env, &bufs)
	defer bufs_destroy(&bufs)
	res := verify_and_emit(t, &env, &mod, "", Emit_Options{emit_dts = true}, &bufs)
	testing.expect(t, res.ok)
	dts := base.get_builder_string(&bufs.dts_buf)
	want_app := "export declare const workerApp: { readonly fetch: (p0: string, p1: Env) => " +
		"Promise<string>; readonly scheduled: ((p0: string, p1: Env) => Promise<void>) | undefined };"
	testing.expect(t, strings.contains(dts, want_app))
	testing.expect(t, strings.contains(dts, "export declare const unboundList: readonly unknown[];"))
	want_cj := "export declare function callJson<T0, T1, T2>(payload: T0, " +
		"reqCodec: { readonly encode: (p0: T0) => string }, " +
		"resCodec: { readonly decode: (p0: string) => T1 }, " +
		"errCodec: { readonly decode: (p0: string) => T2 }): " +
		"Promise<ExpResult<{ readonly $tag: 0; readonly _0: T1 } | " +
		"{ readonly $tag: 1; readonly _0: T2 }, unknown>>;"
	testing.expect(t, strings.contains(dts, want_cj))
}

@(test)
test_str_helpers_zero_alloc_runtime :: proc(t: ^testing.T) {
	env: Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)
	b: core_ir.Core_Builder
	init_builder(t, &env, &b, "str_perf")
	defer core_ir.builder_destroy(&b)
	pt := init_prim_types(&b)
	fn := must_id(core_ir.reserve_func(
		&b, intern_req(&env, "sliceLen"), pt.int_ty, {}, .Pure, {.Is_Exported},
	))
	core_ir.begin_func_locals(&b, fn)
	ls := add_param_req(&env, &b, fn, "s", pt.str_ty)
	gs := must_id(core_ir.emit_local_get(&b, ls, pt.str_ty))
	c0 := must_id(core_ir.emit_const_int(&b, pt.int_ty, 0))
	c1 := must_id(core_ir.emit_const_int(&b, pt.int_ty, 1))
	ex_sl, _ := core_ir.push_extra(&b, []u32{3, u32(gs), u32(c0), u32(c1)})
	sl := must_id(core_ir.emit_node(
		&b, .String_Op, pt.str_ty, {a = ex_sl, b = u32(core_ir.String_Prim_Kind.Slice)},
	))
	ex_ln, _ := core_ir.push_extra(&b, []u32{1, u32(sl)})
	ln := must_id(core_ir.emit_node(
		&b, .String_Op, pt.int_ty, {a = ex_ln, b = u32(core_ir.String_Prim_Kind.Len_Chars)},
	))
	core_ir.set_func_body(&b, fn, ln)
	assert(core_ir.add_export(&b, {name = intern_req(&env, "sliceLen"), kind = .Func, func_id = fn}))
	mod := core_ir.builder_finish(&b)
	bufs: Emit_Out_Bufs
	bufs_init(&env, &bufs)
	defer bufs_destroy(&bufs)
	res := verify_and_emit(t, &env, &mod, "", Emit_Options{}, &bufs)
	testing.expect(t, res.ok)
	js := base.get_builder_string(&bufs.js_buf)
	testing.expect(t, strings.contains(js, "$scInit"))
	testing.expect(t, !strings.contains(js, "Array.from(s)"))
	testing.expect(t, !strings.contains(js, "[...s"))
}
