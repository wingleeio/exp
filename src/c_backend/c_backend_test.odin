#+build !wasm32
package c_backend

import "core:mem"
import "core:os"
import "core:strings"
import "core:testing"
import "exp:ast"
import "exp:base"
import "exp:core_ir"
import "exp:lexer"
import "exp:parser"
import "exp:sema"
import "exp:t0"

@(private = "file")
Compiled_Program :: struct {
	lifetimes: base.Lifetime_Allocators,
	interner:  base.String_Interner,
	ast_mod:   ast.Ast_Module,
	has_ast:   bool,
	core_mod:  core_ir.Core_Module,
	entry_fn:  base.Func_Id,
	has_entry: bool,
	counters:  base.Work_Counters,
}

@(private = "file")
Native_Run_Result :: struct {
	compiled_ok: bool,
	exit_code:   int,
	stdout_text: string,
	stderr_text: string,
}

@(private = "file")
destroy_compiled :: proc(cp: ^Compiled_Program) {
	if cp.has_ast {
		ast.ast_module_destroy(&cp.ast_mod)
		cp.has_ast = false
	}
	base.interner_destroy(&cp.interner)
	base.lifetimes_destroy(&cp.lifetimes)
	cp^ = {}
}

@(private = "file")
find_entry_func :: proc(mod: ^core_ir.Core_Module) -> (base.Func_Id, bool) {
	cands := [3]string{"__exp_main", "main", "__module_main"}
	for name in cands {
		sym, ok := base.find_string(mod.interner, name)
		if !ok {
			continue
		}
		for f := len(mod.funcs) - 1; f >= 1; f -= 1 {
			fn := mod.funcs[f]
			if !(.Is_Extern in fn.flags) && fn.params_len == 0 && fn.cap_params_len == 0 &&
				fn.name == sym {
				return fn.id, true
			}
		}
	}
	return base.INVALID_FUNC, false
}

@(private = "file")
compile_exp_source :: proc(t: ^testing.T, source: string, cp: ^Compiled_Program) -> bool {
	cp^ = {}
	if err := base.lifetimes_init(&cp.lifetimes); err != nil {
		testing.expect(t, false)
		return false
	}
	base.interner_init(&cp.interner, cp.lifetimes.persistent)
	comp := cp.lifetimes.compilation
	scratch := cp.lifetimes.pass_scratch
	if err := ast.ast_module_init(&cp.ast_mod, u32(len(source)), false, false); err != nil {
		testing.expect(t, false)
		return false
	}
	cp.has_ast = true
	local_intr: lexer.Local_Interner
	str_buf: base.Byte_Builder
	diags: base.Diag_List
	lexer.local_interner_init(&local_intr, comp)
	base.builder_init(&str_buf, comp)
	base.diag_list_init(&diags, comp)
	_ = parser.parse_module(
		source, &cp.ast_mod, &local_intr, &str_buf, &diags, &cp.counters, scratch, false,
	)
	base.lifetimes_reset_scratch(&cp.lifetimes, false)
	if diags.error_count > 0 {
		testing.expect_value(t, diags.error_count, u32(0))
		return false
	}
	s: sema.Sema
	sema.sema_init(
		&s, &cp.ast_mod, source, &local_intr, &cp.interner, &diags, &cp.counters,
		comp, scratch, base.Module_Id(1),
	)
	_ = sema.check_module(&s)
	base.lifetimes_reset_scratch(&cp.lifetimes, false)
	if diags.error_count > 0 {
		testing.expect_value(t, diags.error_count, u32(0))
		return false
	}
	mod_sym, _ := base.intern_string(&cp.interner, "test_mod")
	cb: core_ir.Core_Builder
	b_ok := core_ir.builder_init(&cb, comp, &cp.interner, base.Module_Id(1), mod_sym, &cp.counters)
	testing.expect(t, b_ok)
	core_mod, vres, l_ok := sema.lower_to_core_ir(&s, &cb, scratch)
	base.lifetimes_reset_scratch(&cp.lifetimes, false)
	testing.expect(t, l_ok && vres.ok)
	if !l_ok || !vres.ok {
		return false
	}
	cp.core_mod = core_mod
	cp.entry_fn, cp.has_entry = find_entry_func(&cp.core_mod)
	return true
}

@(private = "file")
compile_and_run_c :: proc(
	t: ^testing.T,
	tag: string,
	c_bytes: []u8,
	out_alloc: mem.Allocator,
) -> Native_Run_Result {
	res := Native_Run_Result{}
	dir_parts := [2]string{"/tmp", tag}
	tmp_dir, j_err := os.join_path(dir_parts[:], out_alloc)
	if j_err != nil {
		testing.expect(t, false)
		return res
	}
	_ = os.remove_all(tmp_dir)
	if mk_err := os.make_directory_all(tmp_dir); mk_err != nil {
		testing.expect(t, false)
		return res
	}
	defer _ = os.remove_all(tmp_dir)
	c_parts := [2]string{tmp_dir, "prog.c"}
	bin_parts := [2]string{tmp_dir, "prog"}
	c_path, _ := os.join_path(c_parts[:], out_alloc)
	bin_path, _ := os.join_path(bin_parts[:], out_alloc)
	if w_err := os.write_entire_file(c_path, c_bytes); w_err != nil {
		testing.expect(t, false)
		return res
	}
	cc_cmd := [11]string{
		"/usr/bin/cc", "-std=c99", "-O1", "-Wall", "-Wextra",
		"-Wno-unused-function", "-Wno-unused-parameter",
		"-Wno-unused-variable", "-Wno-unused-but-set-variable",
		c_path, "-lm",
	}
	cc_full := [13]string{
		cc_cmd[0], cc_cmd[1], cc_cmd[2], cc_cmd[3], cc_cmd[4], cc_cmd[5],
		cc_cmd[6], cc_cmd[7], cc_cmd[8], cc_cmd[9], "-o", bin_path, cc_cmd[10],
	}
	cc_st, cc_out, cc_err, exec_err := os.process_exec(
		os.Process_Desc{command = cc_full[:]}, out_alloc,
	)
	if exec_err != nil || !cc_st.exited || cc_st.exit_code != 0 {
		testing.expectf(t, false, "cc failed (%s): %s %s", tag, string(cc_out), string(cc_err))
		return res
	}
	res.compiled_ok = true
	run_cmd := [1]string{bin_path}
	st, run_out, run_err, r_err := os.process_exec(os.Process_Desc{command = run_cmd[:]}, out_alloc)
	if r_err != nil || !st.exited {
		testing.expectf(t, false, "native run failed (%s)", tag)
		return res
	}
	res.exit_code = st.exit_code
	res.stdout_text = string(run_out)
	res.stderr_text = string(run_err)
	return res
}

@(private = "file")
t0_exit_code :: proc(o: t0.T0_Outcome) -> int {
	switch o {
	case .Ok:
		return 0
	case .Defect, .Fuel_Exhausted, .Stack_Overflow:
		return 2
	case .Fail:
		return 3
	}
	unreachable()
}

@(private = "file")
run_parity_source :: proc(
	t: ^testing.T,
	tag: string,
	source: string,
	expect_rc: int,
	expect_err_substr: string = "",
) {
	cp: Compiled_Program
	if !compile_exp_source(t, source, &cp) {
		destroy_compiled(&cp)
		return
	}
	defer destroy_compiled(&cp)
	testing.expect(t, cp.has_entry)
	c_buf: base.Byte_Builder
	base.builder_init(&c_buf, cp.lifetimes.compilation)
	emit_res := emit_c_module(
		&cp.core_mod, Emit_Options{source_name = tag}, &c_buf, &cp.counters,
		cp.lifetimes.pass_scratch,
	)
	base.lifetimes_reset_scratch(&cp.lifetimes, false)
	testing.expect(t, emit_res.ok)
	if !emit_res.ok {
		return
	}
	t0_out: base.Byte_Builder
	base.builder_init(&t0_out, cp.lifetimes.workspace)
	t0_res := t0.t0_eval_module(
		&cp.core_mod, cp.entry_fn, cp.lifetimes.workspace, &t0_out, cp.lifetimes.pass_scratch,
	)
	base.lifetimes_reset_scratch(&cp.lifetimes, false)
	t0_rc := t0_exit_code(t0_res.outcome)
	t0_stdout := base.get_builder_string(&t0_out)
	nat := compile_and_run_c(t, tag, base.get_bytes(&c_buf), cp.lifetimes.workspace)
	testing.expect(t, nat.compiled_ok)
	testing.expect_value(t, t0_rc, expect_rc)
	testing.expect_value(t, nat.exit_code, t0_rc)
	testing.expect_value(t, nat.stdout_text, t0_stdout)
	if len(expect_err_substr) > 0 {
		testing.expectf(
			t, strings.contains(nat.stderr_text, expect_err_substr),
			"expected %q in stderr %q", expect_err_substr, nat.stderr_text,
		)
	}
}

@(private = "file")
run_parity_file :: proc(
	t: ^testing.T,
	tag: string,
	rel_path: string,
	expect_rc: int,
	expect_err_substr: string = "",
) {
	va: base.Virtual_Arena
	err := base.virtual_arena_init(&va, 4 * 1024 * 1024, true)
	testing.expect(t, err == nil)
	defer base.virtual_arena_destroy(&va)
	alloc := base.virtual_arena_allocator(&va)
	parts := [6]string{#directory, "..", "..", "tests", "conformance", rel_path}
	joined, j_err := os.join_path(parts[:], alloc)
	testing.expectf(t, j_err == nil, "failed to join path %s", rel_path)
	if j_err != nil {
		return
	}
	cleaned, c_err := os.clean_path(joined, alloc)
	full_path := cleaned if c_err == nil else joined
	raw, r_err := os.read_entire_file(full_path, alloc)
	testing.expectf(t, r_err == nil, "failed to read %s", rel_path)
	if r_err != nil {
		return
	}
	run_parity_source(t, tag, string(raw), expect_rc, expect_err_substr)
}

@(test)
test_c_backend_trap_allocator_and_zero_leaks :: proc(t: ^testing.T) {
	src := `enum Err
    Bad(Int)
end
effect Counter
    inc() -> Int
end
handler LiveCounter: Counter
    n = Ref.new(0)
    fn inc()
        v = n.get() + 1
        n.set(v)
        v
    end
end
export fn main()
    xs = [1, 2, 3].map(x => x * 2)
    m = ["b": 2, "a": 1]
    r = handle
        defer print("done")
        Counter.inc() + m["a"] + xs[2]
    with
        LiveCounter
    end
    print("{r}")
end
`
	cp: Compiled_Program
	if !compile_exp_source(t, src, &cp) {
		destroy_compiled(&cp)
		return
	}
	defer destroy_compiled(&cp)
	saved_alloc := context.allocator
	trap: base.Trap_Allocator
	out_cnt: base.Counting_Allocator
	scratch_cnt: base.Counting_Allocator
	base.counting_allocator_init(&out_cnt, saved_alloc, true)
	base.counting_allocator_init(&scratch_cnt, saved_alloc, true)
	scratch_va: base.Virtual_Arena
	va_err := base.virtual_arena_init(&scratch_va, 8 * 1024 * 1024, true)
	testing.expect(t, va_err == nil)
	c_buf: base.Byte_Builder
	base.builder_init(&c_buf, base.counting_allocator(&out_cnt))
	context.allocator = base.trap_allocator(&trap)
	emit_res := emit_c_module(
		&cp.core_mod, Emit_Options{source_name = "trap.exp"}, &c_buf, &cp.counters,
		base.virtual_arena_allocator(&scratch_va),
	)
	context.allocator = saved_alloc
	testing.expect(t, emit_res.ok)
	testing.expect(t, len(base.get_bytes(&c_buf)) > 1024)
	testing.expect_value(t, trap.attempt_count, u64(0))
	base.builder_destroy(&c_buf)
	base.virtual_arena_destroy(&scratch_va)
	testing.expect_value(t, out_cnt.live_bytes, u64(0))
	testing.expect_value(t, scratch_cnt.live_bytes, u64(0))
}

@(test)
test_c_backend_int64_float_utf8_maps_records_parity :: proc(t: ^testing.T) {
	run_parity_file(t, "exp_c_test_zero_js", "p5_backend_zero_js_leakage.exp", 0)
}

@(test)
test_c_backend_interface_contract_tco_abilities_parity :: proc(t: ^testing.T) {
	run_parity_file(t, "exp_c_test_iface", "p5_backend_interface_contract.exp", 0)
}

@(test)
test_c_backend_effects_fail_escape_lifo_parity :: proc(t: ^testing.T) {
	run_parity_file(t, "exp_c_test_effects", "p5_backend_effects_cleanup_lowering.exp", 0)
}

@(test)
test_c_backend_differential_parity_full_app :: proc(t: ^testing.T) {
	run_parity_file(t, "exp_c_test_diff", "p5_backend_differential_parity.exp", 0)
}

@(test)
test_c_backend_defects_and_unhandled_fail_exit_codes :: proc(t: ^testing.T) {
	run_parity_file(
		t, "exp_c_test_def_ovf", "defects/p5_defect_int_overflow_c.exp", 2, "DEFECT(int_overflow)",
	)
	run_parity_file(
		t, "exp_c_test_def_div0", "defects/p1_defect_int_div_zero.exp", 2, "DEFECT(div_by_zero)",
	)
	run_parity_file(
		t, "exp_c_test_def_min1", "defects/p1_defect_int_div_min_neg1.exp", 2,
		"DEFECT(int_overflow)",
	)
	run_parity_file(
		t, "exp_c_test_def_oob", "defects/p1_defect_list_oob.exp", 2, "DEFECT(index_bounds)",
	)
	run_parity_file(
		t, "exp_c_test_def_mkey", "defects/p1_defect_map_missing_key.exp", 2,
		"DEFECT(missing_key)",
	)
	unhandled_fail_src := `enum AppErr
    Boom(String)
end
export fn main() -> Unit ! {Fail<AppErr[Boom]>}
    print("before_fail")
    fail(Boom("kaboom"))
end
`
	run_parity_source(t, "exp_c_test_unhandled_fail", unhandled_fail_src, 3, "FAIL:")
	self_tco_src := `#tail
fn sumTail(n: Int, acc: Int) -> Int
    if n <= 0 then acc else sumTail(n - 1, acc + n) end
end
export fn main()
    print("{sumTail(50000, 0)}")
end
`
	run_parity_source(t, "exp_c_test_self_tco", self_tco_src, 0)
}

@(test)
test_core_ir_static_zero_js_leakage_audit :: proc(t: ^testing.T) {
	forbidden := [7]string{"js", "promise", "bigint", "undefined", "prototype", "esm", "mjs"}
	for op in core_ir.Core_Op {
		name := core_ir.CORE_OP_NAMES[op]
		for bad in forbidden {
			testing.expectf(
				t, !strings.contains(name, bad),
				"Core_Op %v name %q leaks JS term %q", op, name, bad,
			)
		}
	}
	js_meta: core_ir.Extern_Target_Meta = core_ir.Js_Extern_Meta{}
	wasm_meta: core_ir.Extern_Target_Meta = core_ir.Wasm_Extern_Meta{}
	native_meta: core_ir.Extern_Target_Meta = core_ir.Native_Extern_Meta{}
	_, is_js := js_meta.(core_ir.Js_Extern_Meta)
	_, is_wasm := wasm_meta.(core_ir.Wasm_Extern_Meta)
	_, is_native := native_meta.(core_ir.Native_Extern_Meta)
	testing.expect(t, is_js && is_wasm && is_native)
	testing.expect(t, core_ir.Target_Kind.Js_Es2022 != core_ir.Target_Kind.Native_C)
	testing.expect(t, core_ir.Target_Kind.Wasm_Gc != core_ir.Target_Kind.Native_C)

	cp: Compiled_Program
	if !compile_exp_source(t, "export fn main()\n    print(\"{1 + 2}\")\nend\n", &cp) {
		destroy_compiled(&cp)
		return
	}
	defer destroy_compiled(&cp)
	ops_before := len(cp.core_mod.ops)
	funcs_before := len(cp.core_mod.funcs)
	exports_before := len(cp.core_mod.exports)
	c_buf: base.Byte_Builder
	base.builder_init(&c_buf, cp.lifetimes.compilation)
	res := emit_c_module(
		&cp.core_mod, Emit_Options{}, &c_buf, &cp.counters, cp.lifetimes.pass_scratch,
	)
	testing.expect(t, res.ok)
	testing.expect_value(t, len(cp.core_mod.ops), ops_before)
	testing.expect_value(t, len(cp.core_mod.funcs), funcs_before)
	testing.expect_value(t, len(cp.core_mod.exports), exports_before)
}
