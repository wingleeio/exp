#+build !wasm32
package inspect

import "core:encoding/json"
import "core:mem"
import "core:strings"
import "core:testing"
import "exp:base"

@(private = "file")
Inspect_Test_Env :: struct {
	saved_alloc: mem.Allocator,
	saved_temp:  mem.Allocator,
	trap:        base.Trap_Allocator,
	alloc_ca:    base.Counting_Allocator,
	out_ca:      base.Counting_Allocator,
	scratch_va:  base.Virtual_Arena,
	out_buf:     base.Byte_Builder,
}

@(private = "file")
env_init :: proc(t: ^testing.T, env: ^Inspect_Test_Env) {
	env^ = Inspect_Test_Env{
		saved_alloc = context.allocator,
		saved_temp  = context.temp_allocator,
	}
	base.counting_allocator_init(&env.alloc_ca, env.saved_alloc, true)
	base.counting_allocator_init(&env.out_ca, env.saved_alloc, true)
	va_err := base.virtual_arena_init(&env.scratch_va, 8 * 1024 * 1024, true)
	testing.expect(t, va_err == nil)
	base.builder_init(&env.out_buf, base.counting_allocator(&env.out_ca))
}

@(private = "file")
env_destroy :: proc(t: ^testing.T, env: ^Inspect_Test_Env) {
	context.allocator = env.saved_alloc
	context.temp_allocator = env.saved_temp
	base.builder_destroy(&env.out_buf)
	base.virtual_arena_destroy(&env.scratch_va)
	testing.expect_value(t, env.trap.attempt_count, u64(0))
	testing.expect_value(t, env.alloc_ca.live_bytes, u64(0))
	testing.expect_value(t, env.out_ca.live_bytes, u64(0))
}

@(private = "file")
run_inspect_trapped :: proc(
	t: ^testing.T,
	env: ^Inspect_Test_Env,
	source: string,
	opts: Inspect_Options,
) -> string {
	base.reset(&env.out_buf)
	base.virtual_arena_reset(&env.scratch_va)
	context.allocator = base.trap_allocator(&env.trap)
	context.temp_allocator = base.trap_allocator(&env.trap)
	ok := inspect_source_json(
		source, opts, &env.out_buf,
		base.counting_allocator(&env.alloc_ca),
		base.virtual_arena_allocator(&env.scratch_va),
	)
	context.allocator = env.saved_alloc
	context.temp_allocator = env.saved_temp
	testing.expect(t, ok)
	return base.get_builder_string(&env.out_buf)
}

@(private = "file")
find_hover_by_name :: proc(hovers: json.Array, name: string) -> (json.Object, bool) {
	for item in hovers {
		obj, is_obj := item.(json.Object)
		if !is_obj {
			continue
		}
		n, is_str := obj["name"].(json.String)
		if is_str && n == name {
			return obj, true
		}
	}
	return nil, false
}

@(private = "file")
array_has_str :: proc(arr: json.Array, target: string) -> bool {
	for item in arr {
		s, ok := item.(json.String)
		if ok && s == target {
			return true
		}
	}
	return false
}

@(private = "file")
verify_tokens_bounds :: proc(
	t: ^testing.T,
	tokens: json.Array,
	src_len: int,
	hover_count: int,
) {
	testing.expect(t, len(tokens) > 0)
	prev_end: i64 = 0
	for item in tokens {
		tup, is_arr := item.(json.Array)
		testing.expect(t, is_arr && len(tup) == 4)
		if !is_arr || len(tup) != 4 {
			continue
		}
		s_val, s_ok := tup[0].(json.Integer)
		e_val, e_ok := tup[1].(json.Integer)
		_, k_ok := tup[2].(json.String)
		h_val, h_ok := tup[3].(json.Integer)
		testing.expect(t, s_ok && e_ok && k_ok && h_ok)
		testing.expect(t, s_val >= prev_end && e_val > s_val && int(e_val) <= src_len)
		testing.expect(t, h_val >= -1 && int(h_val) < hover_count)
		prev_end = e_val
	}
}

@(test)
test_inspect_pure_shape_zero_runtime :: proc(t: ^testing.T) {
	env: Inspect_Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)
	src := `enum Shape
    Circle(Float)
    Rect(Float, Float)
end

--- Computes geometric area.
fn area(s: Shape) -> Float
    match s with
        Circle(r) then 3.14 * r * r
        Rect(w, h) then w * h
    end
end

fn main()
    a = area(Rect(3.0, 4.0))
    print("{a}")
end
`
	opts := Inspect_Options{run_t0 = true, emit_c = true, emit_core_ir = true}
	raw := run_inspect_trapped(t, &env, src, opts)
	val, err := json.parse(transmute([]u8)raw, parse_integers = true)
	testing.expect(t, err == .None)
	defer json.destroy_value(val)
	root := val.(json.Object)
	testing.expect_value(t, root["ok"].(json.Boolean), true)
	stats := root["stats"].(json.Object)
	testing.expect_value(t, stats["runtime_bytes"].(json.Integer), i64(0))
	testing.expect_value(t, stats["runtime_helpers"].(json.Integer), i64(0))
	testing.expect(t, stats["js_bytes"].(json.Integer) > 0)
	testing.expect(t, stats["tokens_lexed"].(json.Integer) > 0)
	testing.expect(t, stats["ast_nodes"].(json.Integer) > 0)
	js_str := root["js"].(json.String)
	testing.expect(t, strings.contains(js_str, "export function main("))
	testing.expect(t, len(root["dts"].(json.String)) > 0)
	testing.expect(t, len(root["c"].(json.String)) > 0)
	testing.expect(t, len(root["core_ir"].(json.String)) > 0)
	t0_obj := root["t0"].(json.Object)
	testing.expect_value(t, t0_obj["ok"].(json.Boolean), true)
	testing.expect_value(t, t0_obj["stdout"].(json.String), "12\n")
	testing.expect(t, "defect" not_in t0_obj && "error" not_in t0_obj)
	hovers := root["hovers"].(json.Array)
	verify_tokens_bounds(t, root["tokens"].(json.Array), len(src), len(hovers))
	area_h, found := find_hover_by_name(hovers, "area")
	testing.expect(t, found)
	testing.expect_value(t, area_h["capability"].(json.String), "Pure")
	testing.expect_value(t, len(area_h["effects"].(json.Array)), 0)
	testing.expect_value(t, len(area_h["errors"].(json.Array)), 0)
	testing.expect_value(t, area_h["doc"].(json.String), "Computes geometric area.")
}

@(private = "file")
verify_subtraction_hovers :: proc(t: ^testing.T, hovers: json.Array) {
	lp, ok1 := find_hover_by_name(hovers, "loadProfile")
	testing.expect(t, ok1)
	testing.expect(t, array_has_str(lp["effects"].(json.Array), "Users"))
	testing.expect(t, array_has_str(
		lp["errors"].(json.Array), "Fail<UserError[InvalidId | NotFound | Banned]>",
	))
	testing.expect_value(t, lp["capability"].(json.String), "Service")

	s1, ok2 := find_hover_by_name(hovers, "stageMinusInvalid")
	testing.expect(t, ok2)
	testing.expect_value(t, len(s1["effects"].(json.Array)), 0)
	testing.expect(t, array_has_str(
		s1["errors"].(json.Array), "Fail<UserError[NotFound | Banned]>",
	))
	testing.expect_value(t, s1["capability"].(json.String), "Scoped Control")

	s2, ok3 := find_hover_by_name(hovers, "stageMinusUser")
	testing.expect(t, ok3)
	s2_errs := s2["errors"].(json.Array)
	testing.expect_value(t, len(s2_errs), 1)
	testing.expect(t, array_has_str(s2_errs, "Fail<DbError[Timeout | Disconnected]>"))
	testing.expect_value(t, s2["capability"].(json.String), "Scoped Control")

	sp, ok4 := find_hover_by_name(hovers, "stagePure")
	testing.expect(t, ok4)
	testing.expect_value(t, len(sp["effects"].(json.Array)), 0)
	testing.expect_value(t, len(sp["errors"].(json.Array)), 0)
	testing.expect_value(t, sp["capability"].(json.String), "Pure")
}

@(test)
test_inspect_effects_and_fail_subtraction_hovers :: proc(t: ^testing.T) {
	env: Inspect_Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)
	src := "enum UserError\n    InvalidId(Int)\n    NotFound(Int)\n    Banned(String)\nend\n" +
		"enum DbError\n    Timeout\n    Disconnected\nend\n" +
		"effect Users\n" +
		"    find(id: Int) -> String ! {Fail<UserError[NotFound | Banned]>, Fail<DbError>}\n" +
		"end\n" +
		"fn loadProfile(id: Int)\n" +
		"    if id <= 0 then fail(InvalidId(id)) end\n" +
		"    Users.find(id)\n" +
		"end\n" +
		"fn stageAll(code: Int) -> String ! {\n" +
		"    Fail<UserError[InvalidId | NotFound | Banned]>,\n" +
		"    Fail<DbError[Timeout | Disconnected]>\n" +
		"}\n" +
		"    if code == 1 then fail(InvalidId(1)) end\n" +
		"    if code == 2 then fail(NotFound(2)) end\n" +
		"    if code == 3 then fail(Banned(\"b\")) end\n" +
		"    if code == 4 then fail(Timeout) end\n" +
		"    if code == 5 then fail(Disconnected) end\n" +
		"    \"ok\"\n" +
		"end\n" +
		"fn stageMinusInvalid(code: Int) -> String ! {\n" +
		"    Fail<UserError[NotFound | Banned]>,\n" +
		"    Fail<DbError[Timeout | Disconnected]>\n" +
		"}\n" +
		"    handle stageAll(code) with\n" +
		"        fail(InvalidId(_)) => \"id\"\n" +
		"    end\n" +
		"end\n" +
		"fn stageMinusUser(code: Int) -> String ! {Fail<DbError[Timeout | Disconnected]>}\n" +
		"    handle stageMinusInvalid(code) with\n" +
		"        fail(NotFound(_)) => \"nf\"\n" +
		"        fail(Banned(_)) => \"ban\"\n" +
		"    end\n" +
		"end\n" +
		"fn stagePure(code: Int) -> String\n" +
		"    handle stageMinusUser(code) with\n" +
		"        fail(Timeout) => \"to\"\n" +
		"        fail(Disconnected) => \"disc\"\n" +
		"    end\n" +
		"end\n" +
		"export fn main()\n" +
		"    print(\"{stagePure(1)}|{stagePure(4)}|{stagePure(0)}\")\n" +
		"end\n"
	raw := run_inspect_trapped(t, &env, src, Inspect_Options{run_t0 = true, virtual_clock = true})
	val, err := json.parse(transmute([]u8)raw, parse_integers = true)
	testing.expect(t, err == .None)
	defer json.destroy_value(val)
	root := val.(json.Object)
	testing.expect_value(t, root["ok"].(json.Boolean), true)
	t0_obj := root["t0"].(json.Object)
	testing.expect_value(t, t0_obj["ok"].(json.Boolean), true)
	testing.expect_value(t, t0_obj["stdout"].(json.String), "id|to|ok\n")
	verify_subtraction_hovers(t, root["hovers"].(json.Array))
}

@(test)
test_inspect_entry_exports_toplevel_and_tests :: proc(t: ^testing.T) {
	env: Inspect_Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	top_raw := run_inspect_trapped(t, &env, "print(\"top\")\n", Inspect_Options{run_t0 = true})
	top_val, err1 := json.parse(transmute([]u8)top_raw, parse_integers = true)
	testing.expect(t, err1 == .None)
	defer json.destroy_value(top_val)
	top_root := top_val.(json.Object)
	testing.expect_value(t, top_root["ok"].(json.Boolean), true)
	testing.expect(t, strings.contains(top_root["js"].(json.String), "export function __exp_main("))
	testing.expect_value(t, top_root["t0"].(json.Object)["stdout"].(json.String), "top\n")

	test_src := "test(\"math\") do\n    print(\"ran\")\n    assertEq(2 + 2, 4)\nend\n"
	test_raw := run_inspect_trapped(t, &env, test_src, Inspect_Options{run_t0 = true})
	test_val, err2 := json.parse(transmute([]u8)test_raw, parse_integers = true)
	testing.expect(t, err2 == .None)
	defer json.destroy_value(test_val)
	test_root := test_val.(json.Object)
	testing.expect_value(t, test_root["ok"].(json.Boolean), true)
	testing.expect(
		t,
		strings.contains(test_root["js"].(json.String), "export function __exp_main("),
	)
	testing.expect_value(t, test_root["t0"].(json.Object)["stdout"].(json.String), "ran\n")

	lib_src := "export fn scale(x: Float, k: Float) -> Float\n    x * k\nend\n"
	lib_raw := run_inspect_trapped(t, &env, lib_src, Inspect_Options{run_t0 = true})
	lib_val, err3 := json.parse(transmute([]u8)lib_raw, parse_integers = true)
	testing.expect(t, err3 == .None)
	defer json.destroy_value(lib_val)
	lib_root := lib_val.(json.Object)
	testing.expect_value(t, lib_root["ok"].(json.Boolean), true)
	_, t0_is_null := lib_root["t0"].(json.Null)
	testing.expect(t, t0_is_null)
	testing.expect_value(t, lib_root["stats"].(json.Object)["runtime_bytes"].(json.Integer), i64(0))
}

@(test)
test_inspect_diagnostics_on_invalid_code :: proc(t: ^testing.T) {
	env: Inspect_Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)
	bad_src := "fn broken(x: Int) -> Int\n    x + \"oops\"\nend\n"
	raw := run_inspect_trapped(t, &env, bad_src, Inspect_Options{run_t0 = true, emit_c = true})
	val, err := json.parse(transmute([]u8)raw, parse_integers = true)
	testing.expect(t, err == .None)
	defer json.destroy_value(val)
	root := val.(json.Object)
	testing.expect_value(t, root["ok"].(json.Boolean), false)
	diags := root["diagnostics"].(json.Array)
	testing.expect(t, len(diags) > 0)
	dg := diags[0].(json.Object)
	testing.expect_value(t, dg["severity"].(json.String), "error")
	testing.expect(t, len(dg["code"].(json.String)) > 0)
	testing.expect(t, dg["line"].(json.Integer) == 2)
	testing.expect(t, len(root["tokens"].(json.Array)) > 0)
}

@(test)
test_format_and_fix_source_json_zero_leaks :: proc(t: ^testing.T) {
	env: Inspect_Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)

	messy := "fn   add(a:Int,b:Int)->Int\n  a+b\nend\n"
	base.reset(&env.out_buf)
	base.virtual_arena_reset(&env.scratch_va)
	context.allocator = base.trap_allocator(&env.trap)
	context.temp_allocator = base.trap_allocator(&env.trap)
	f_ok := format_source_json(
		messy, &env.out_buf,
		base.counting_allocator(&env.alloc_ca),
		base.virtual_arena_allocator(&env.scratch_va),
	)
	context.allocator = env.saved_alloc
	context.temp_allocator = env.saved_temp
	testing.expect(t, f_ok)
	fval, ferr := json.parse(base.get_bytes(&env.out_buf), parse_integers = true)
	testing.expect(t, ferr == .None)
	defer json.destroy_value(fval)
	fobj := fval.(json.Object)
	testing.expect_value(t, fobj["ok"].(json.Boolean), true)
	testing.expect(t, strings.contains(fobj["formatted"].(json.String), "fn add(a: Int, b: Int)"))

	js_src := "const x = 1;\nconsole.log(x)\n"
	base.reset(&env.out_buf)
	base.virtual_arena_reset(&env.scratch_va)
	context.allocator = base.trap_allocator(&env.trap)
	context.temp_allocator = base.trap_allocator(&env.trap)
	x_ok := fix_source_json(
		js_src, &env.out_buf,
		base.counting_allocator(&env.alloc_ca),
		base.virtual_arena_allocator(&env.scratch_va),
	)
	context.allocator = env.saved_alloc
	context.temp_allocator = env.saved_temp
	testing.expect(t, x_ok)
	xval, xerr := json.parse(base.get_bytes(&env.out_buf), parse_integers = true)
	testing.expect(t, xerr == .None)
	defer json.destroy_value(xval)
	xobj := xval.(json.Object)
	testing.expect_value(t, xobj["ok"].(json.Boolean), true)
	testing.expect_value(t, xobj["changed"].(json.Boolean), true)
	fixed := xobj["fixed"].(json.String)
	testing.expect(t, strings.contains(fixed, "x = 1"))
	testing.expect(t, strings.contains(fixed, "print(x)"))
}

@(private = "file")
find_token_hover_at :: proc(
	tokens: json.Array,
	hovers: json.Array,
	src: string,
	offset: int,
) -> (json.Object, bool) {
	for tv in tokens {
		arr := tv.(json.Array)
		st := int(arr[0].(json.Integer))
		en := int(arr[1].(json.Integer))
		hid := int(arr[3].(json.Integer))
		if offset >= st && offset < en && hid >= 0 && hid < len(hovers) {
			return hovers[hid].(json.Object), true
		}
	}
	return nil, false
}

@(test)
test_inspect_struct_enum_trait_and_nominal_field_hovers :: proc(t: ^testing.T) {
	env: Inspect_Test_Env
	env_init(t, &env)
	defer env_destroy(t, &env)
	src := `type Opts = { retries: Int = 2 }
struct Metric
    name: String
    value: Float
end
enum Status
    Ok
    Err(String)
end
trait Printable
    fn format(self) -> String
end
fn Metric.format(m: Metric) -> String
    "{m.name}={m.value:.2}"
end
fn main()
    m = Metric("p99_ms", 1.62)
    print(m.format())
end
`
	raw := run_inspect_trapped(t, &env, src, Inspect_Options{})
	val, err := json.parse(transmute([]u8)raw, parse_integers = true)
	testing.expect(t, err == .None)
	defer json.destroy_value(val)
	root := val.(json.Object)
	testing.expect_value(t, root["ok"].(json.Boolean), true)
	toks := root["tokens"].(json.Array)
	hovers := root["hovers"].(json.Array)
	verify_tokens_bounds(t, toks, len(src), len(hovers))

	m_h, ok_m := find_hover_by_name(hovers, "Metric")
	testing.expect(t, ok_m)
	testing.expect_value(t, m_h["kind"].(json.String), "struct")
	testing.expect_value(
		t, m_h["signature"].(json.String), "struct Metric { name: String, value: Float }",
	)

	st_h, ok_st := find_hover_by_name(hovers, "Status")
	testing.expect(t, ok_st)
	testing.expect_value(t, st_h["kind"].(json.String), "enum")
	testing.expect(t, strings.contains(st_h["signature"].(json.String), "enum Status"))

	tr_h, ok_tr := find_hover_by_name(hovers, "Printable")
	testing.expect(t, ok_tr)
	testing.expect_value(t, tr_h["kind"].(json.String), "trait")
	testing.expect(t, strings.contains(tr_h["signature"].(json.String), "trait Printable"))

	op_h, ok_op := find_hover_by_name(hovers, "Opts")
	testing.expect(t, ok_op)
	testing.expect_value(t, op_h["signature"].(json.String), "type Opts = { retries: Int }")

	name_off := strings.index(src, "m.name") + 2
	val_off := strings.index(src, "m.value") + 2
	nf_h, ok_nf := find_token_hover_at(toks, hovers, src, name_off)
	vf_h, ok_vf := find_token_hover_at(toks, hovers, src, val_off)
	testing.expect(t, ok_nf && ok_vf)
	testing.expect_value(t, nf_h["signature"].(json.String), "Metric.name : String")
	testing.expect_value(t, vf_h["signature"].(json.String), "Metric.value : Float")
}
