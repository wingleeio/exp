package driver

import "core:os"
import "core:strings"
import "core:testing"
import "exp:base"
import "exp:server"
import "exp:t0"

@(private = "file")
make_conformance_path :: proc(sess: ^Compile_Session, rel: string) -> string {
	parts := [5]string{#directory, "..", "..", "tests", "conformance"}
	base_dir, err1 := os.join_path(parts[:], sess.lifetimes.workspace)
	assert(err1 == nil)
	full_parts := [2]string{base_dir, rel}
	joined, err2 := os.join_path(full_parts[:], sess.lifetimes.workspace)
	assert(err2 == nil)
	cleaned, err3 := os.clean_path(joined, sess.lifetimes.workspace)
	if err3 == nil {
		return cleaned
	}
	return joined
}

@(test)
test_cli_arg_parsing_valid :: proc(t: ^testing.T) {
	a0 := parse_cli_args([]string{"exp"})
	testing.expect(t, a0.cmd == .Help && len(a0.parse_error) == 0)

	a1 := parse_cli_args([]string{"exp", "--version"})
	testing.expect(t, a1.cmd == .Version && len(a1.parse_error) == 0)

	a2 := parse_cli_args([]string{"exp", "check", "--json", "foo.exp"})
	testing.expect(t, a2.cmd == .Check && a2.json_output && a2.file_path == "foo.exp")

	a3 := parse_cli_args([]string{"exp", "check", "bar.exp", "--json"})
	testing.expect(t, a3.cmd == .Check && a3.json_output && a3.file_path == "bar.exp")

	a4 := parse_cli_args([]string{
		"exp", "build", "app.exp", "--out-dir", "/tmp/o", "--virtual-clock", "--stats",
	})
	testing.expect(t, a4.cmd == .Build && a4.file_path == "app.exp")
	testing.expect(t, a4.out_dir == "/tmp/o" && a4.virtual_clock && a4.print_stats)

	a5 := parse_cli_args([]string{"exp", "build", "--out-dir=/tmp/o2", "app.exp"})
	testing.expect(t, a5.cmd == .Build && a5.out_dir == "/tmp/o2" && a5.file_path == "app.exp")

	a6 := parse_cli_args([]string{"exp", "eval", "app.exp", "--entry", "run"})
	testing.expect(t, a6.cmd == .Eval && a6.entry_name == "run" && a6.file_path == "app.exp")

	a7 := parse_cli_args([]string{"exp", "eval", "--entry=run2", "app.exp"})
	testing.expect(t, a7.cmd == .Eval && a7.entry_name == "run2")

	a8 := parse_cli_args([]string{"exp", "sig", "a.exp"})
	testing.expect(t, a8.cmd == .Sig && a8.file_path == "a.exp")

	a9 := parse_cli_args([]string{"exp", "test", "a.exp"})
	testing.expect(t, a9.cmd == .Test && a9.file_path == "a.exp")

	a10 := parse_cli_args([]string{"exp", "explain", "E0046"})
	testing.expect(t, a10.cmd == .Explain && a10.explain_target == "E0046")

	a11 := parse_cli_args([]string{"exp", "stats", "a.exp"})
	testing.expect(t, a11.cmd == .Stats && a11.file_path == "a.exp")
}

@(test)
test_cli_arg_parsing_errors :: proc(t: ^testing.T) {
	e0 := parse_cli_args([]string{"exp", "bogus", "a.exp"})
	testing.expect(t, len(e0.parse_error) > 0)

	e1 := parse_cli_args([]string{"exp", "check"})
	testing.expect(t, len(e1.parse_error) > 0)

	e2 := parse_cli_args([]string{"exp", "build", "a.exp", "--out-dir"})
	testing.expect(t, len(e2.parse_error) > 0)

	e3 := parse_cli_args([]string{"exp", "eval", "a.exp", "--entry"})
	testing.expect(t, len(e3.parse_error) > 0)

	e4 := parse_cli_args([]string{"exp", "check", "--unknown", "a.exp"})
	testing.expect(t, len(e4.parse_error) > 0)

	e5 := parse_cli_args([]string{"exp", "sig", "a.exp", "b.exp"})
	testing.expect(t, len(e5.parse_error) > 0)

	e6 := parse_cli_args([]string{"exp", "explain"})
	testing.expect(t, len(e6.parse_error) > 0)
}

@(test)
test_check_sig_and_eval_tier0 :: proc(t: ^testing.T) {
	sess: Compile_Session
	testing.expect(t, session_init(&sess))
	defer session_destroy(&sess)

	path := make_conformance_path(&sess, "p1_js_tier0_zero_runtime.exp")
	res := compile_file(&sess, path, Compile_Options{emit_sig = true, need_core_ir = true})
	testing.expect(t, res.ok)
	testing.expect(t, res.error_count == 0)
	testing.expect(t, res.counters.modules_checked == 1)
	testing.expect(t, res.counters.tokens_lexed > 0)
	testing.expect(t, strings.contains(res.sig_text, "fn area : (Shape) -> Float"))
	testing.expect(t, strings.contains(res.sig_text, "fn sumSquares : (Int) -> Int"))
	testing.expect(t, strings.contains(res.sig_text, "fn main : () -> Unit"))

	main_fn, found := find_root_func_by_name(&res, "main")
	testing.expect(t, found)
	out_buf: base.Byte_Builder
	base.builder_init(&out_buf, sess.lifetimes.workspace)
	t0_res := t0.t0_eval_module(
		&res.core_mod, main_fn, sess.lifetimes.workspace,
		&out_buf, sess.lifetimes.pass_scratch,
	)
	testing.expect(t, t0_res.outcome == .Ok)
	stdout := base.get_builder_string(&out_buf)
	testing.expect(t, strings.contains(stdout, "285"))
}

@(test)
test_build_and_stats_tier0 :: proc(t: ^testing.T) {
	sess: Compile_Session
	testing.expect(t, session_init(&sess))
	defer session_destroy(&sess)

	path := make_conformance_path(&sess, "p1_js_tier0_zero_runtime.exp")
	opts := Compile_Options{
		emit_js         = true,
		emit_source_map = true,
		emit_dts        = true,
		need_core_ir    = true,
		js_file_name    = "p1_js_tier0_zero_runtime.mjs",
	}
	res := compile_file(&sess, path, opts)
	testing.expect(t, res.ok)
	js_txt := string(res.js_bytes)
	map_txt := string(res.map_bytes)
	dts_txt := string(res.dts_bytes)
	testing.expect(t, len(js_txt) > 0 && len(map_txt) > 0 && len(dts_txt) > 0)
	testing.expect(t, strings.contains(js_txt, "export function main()"))
	testing.expect(t, strings.contains(js_txt, "export function area("))
	testing.expect(
		t,
		strings.contains(js_txt, "//# sourceMappingURL=p1_js_tier0_zero_runtime.mjs.map"),
	)
	testing.expect(t, !strings.contains(js_txt, "import "))
	testing.expect(t, !strings.contains(js_txt, "__exp_rt"))
	testing.expect(t, strings.contains(dts_txt, "export declare function area("))
	testing.expect(t, strings.contains(dts_txt, "export type Shape"))

	sb: base.Byte_Builder
	base.builder_init(&sb, sess.lifetimes.pass_scratch)
	testing.expect(t, format_stats_json(&res, &sb))
	stats_txt := base.get_builder_string(&sb)
	testing.expect(t, strings.contains(stats_txt, "\"counters\":"))
	testing.expect(t, strings.contains(stats_txt, "\"memory\":"))
	testing.expect(t, strings.contains(stats_txt, "\"committed_bytes\":"))
}

@(test)
test_multi_module_compile_eval_and_build :: proc(t: ^testing.T) {
	sess: Compile_Session
	testing.expect(t, session_init(&sess))
	defer session_destroy(&sess)

	path := make_conformance_path(&sess, "p1_mod_import_export.exp")
	opts := Compile_Options{
		emit_js         = true,
		emit_source_map = true,
		emit_dts        = true,
		need_core_ir    = true,
		js_file_name    = "p1_mod_import_export.mjs",
	}
	res := compile_file(&sess, path, opts)
	testing.expect(t, res.ok)
	testing.expect(t, res.error_count == 0)
	testing.expect(t, res.counters.modules_checked == 3)
	testing.expect(t, res.root_func_start > 1)

	main_fn, found := find_root_func_by_name(&res, "main")
	testing.expect(t, found)
	out_buf: base.Byte_Builder
	base.builder_init(&out_buf, sess.lifetimes.workspace)
	t0_res := t0.t0_eval_module(
		&res.core_mod, main_fn, sess.lifetimes.workspace,
		&out_buf, sess.lifetimes.pass_scratch,
	)
	testing.expect(t, t0_res.outcome == .Ok)
	stdout := base.get_builder_string(&out_buf)
	testing.expect(t, strings.contains(stdout, "#ff6b6b,#1e293b"))
	testing.expect(t, strings.contains(stdout, "custom:42"))

	js_txt := string(res.js_bytes)
	dts_txt := string(res.dts_bytes)
	testing.expect(t, strings.contains(js_txt, "export function area("))
	testing.expect(t, strings.contains(js_txt, "export function boundsArea("))
	testing.expect(t, strings.contains(js_txt, "export function main()"))
	testing.expect(t, !strings.contains(js_txt, "import "))
	testing.expect(t, !strings.contains(js_txt, "$ext_"))
	testing.expect(t, strings.contains(dts_txt, "export interface Bounds"))
}

@(test)
test_negative_json_and_explain_catalog :: proc(t: ^testing.T) {
	sess: Compile_Session
	testing.expect(t, session_init(&sess))
	defer session_destroy(&sess)

	path := make_conformance_path(&sess, "neg/p1_neg_import_invalid.exp")
	res := compile_file(&sess, path, Compile_Options{})
	testing.expect(t, !res.ok && res.error_count > 0)

	jb: base.Byte_Builder
	base.builder_init(&jb, sess.lifetimes.pass_scratch)
	testing.expect(t, format_diags_json(res.diags, &jb))
	jtxt := base.get_builder_string(&jb)
	testing.expect(t, strings.contains(jtxt, "\"code\":\"E0020\""))
	testing.expect(t, strings.contains(jtxt, "\"line\":"))
	testing.expect(t, strings.contains(jtxt, "\"col\":"))
	testing.expect(t, strings.contains(jtxt, "\"utf16_col\":"))
	testing.expect(t, strings.contains(jtxt, "\"edits\":"))

	c1, ok1 := find_diag_code_by_string("e0046")
	testing.expect(t, ok1 && c1 == .E0046_Unhandled_Effect)
	c2, ok2 := find_diag_code_by_string("W0010")
	testing.expect(t, ok2 && c2 == .W0010_Foreign_Idiom_Rewrite)
	_, ok3 := find_diag_code_by_string("E9999")
	testing.expect(t, !ok3)

	for code in base.Diag_Code {
		testing.expect(t, len(get_diag_explanation(code)) > 0)
	}
}

@(test)
test_import_cycle_and_missing_file :: proc(t: ^testing.T) {
	tmp_dir := "/tmp/exp_driver_test_cycle"
	_ = os.remove_all(tmp_dir)
	defer _ = os.remove_all(tmp_dir)
	testing.expect(t, os.make_directory_all(tmp_dir) == nil)

	a_path := "/tmp/exp_driver_test_cycle/a.exp"
	b_path := "/tmp/exp_driver_test_cycle/b.exp"
	testing.expect(t, os.write_entire_file(a_path, transmute([]u8)string(
		"import \"b\"\nexport fn fa() -> Int\n    1\nend\n",
	)) == nil)
	testing.expect(t, os.write_entire_file(b_path, transmute([]u8)string(
		"import \"a\"\nexport fn fb() -> Int\n    2\nend\n",
	)) == nil)

	sess: Compile_Session
	testing.expect(t, session_init(&sess))
	defer session_destroy(&sess)

	res := compile_file(&sess, a_path, Compile_Options{})
	testing.expect(t, !res.ok && res.error_count > 0)
	found_cycle := false
	for md in res.diags {
		if md.diag.code == .E0020_Invalid_Import_Declaration &&
			strings.contains(md.diag.message, "cycle") {
			found_cycle = true
		}
	}
	testing.expect(t, found_cycle)

	session_reset_compilation(&sess, true)
	res2 := compile_file(&sess, "/tmp/exp_driver_test_cycle/missing.exp", Compile_Options{})
	testing.expect(t, !res2.ok && res2.error_count > 0)
	testing.expect(t, res2.diags[0].diag.code == .E0020_Invalid_Import_Declaration)
}

@(test)
test_tests_entry_top_level_and_arena_reset :: proc(t: ^testing.T) {
	tmp_dir := "/tmp/exp_driver_test_entries"
	_ = os.remove_all(tmp_dir)
	defer _ = os.remove_all(tmp_dir)
	testing.expect(t, os.make_directory_all(tmp_dir) == nil)

	t_path := "/tmp/exp_driver_test_entries/unit_tests.exp"
	top_path := "/tmp/exp_driver_test_entries/top_level.exp"
	testing.expect(t, os.write_entire_file(t_path, transmute([]u8)string(
		"test(\"add\") do\n    assertEq(2 + 3, 5)\nend\n",
	)) == nil)
	testing.expect(t, os.write_entire_file(top_path, transmute([]u8)string(
		"print(\"top_ok\")\n",
	)) == nil)

	sess: Compile_Session
	testing.expect(t, session_init(&sess))
	defer session_destroy(&sess)

	res1 := compile_file(&sess, t_path, Compile_Options{emit_js = true, need_core_ir = true})
	testing.expect(t, res1.ok)
	testing.expect(t, len(res1.core_mod.tests) == 1)
	testing.expect(t, strings.contains(string(res1.js_bytes), "export function __exp_main()"))
	t_out: base.Byte_Builder
	base.builder_init(&t_out, sess.lifetimes.workspace)
	tr := t0.t0_eval_module(
		&res1.core_mod, res1.core_mod.tests[0].fn_id,
		sess.lifetimes.workspace, &t_out, sess.lifetimes.pass_scratch,
	)
	testing.expect(t, tr.outcome == .Ok)

	session_reset_compilation(&sess, true)
	after_reset := snapshot_mem_stats(&sess)
	testing.expect(t, after_reset.compilation.live_bytes == 0)
	testing.expect(t, after_reset.pass_scratch.live_bytes == 0)

	res2 := compile_file(&sess, top_path, Compile_Options{emit_js = true, need_core_ir = true})
	testing.expect(t, res2.ok)
	testing.expect(t, strings.contains(string(res2.js_bytes), "export function __exp_main()"))
	top_fn, has_top := find_root_func_by_name(&res2, "__module_main")
	testing.expect(t, has_top)
	top_out: base.Byte_Builder
	base.builder_init(&top_out, sess.lifetimes.workspace)
	tr2 := t0.t0_eval_module(
		&res2.core_mod, top_fn, sess.lifetimes.workspace, &top_out, sess.lifetimes.pass_scratch,
	)
	testing.expect(t, tr2.outcome == .Ok)
	testing.expect(t, base.get_builder_string(&top_out) == "top_ok\n")
}

@(test)
test_cli_end_to_end_build_and_test :: proc(t: ^testing.T) {
	tmp_dir := "/tmp/exp_driver_test_cli_out"
	_ = os.remove_all(tmp_dir)
	defer _ = os.remove_all(tmp_dir)
	testing.expect(t, os.make_directory_all(tmp_dir) == nil)

	src_path := "/tmp/exp_driver_test_cli_out/sample.exp"
	testing.expect(t, os.write_entire_file(src_path, transmute([]u8)string(
		"export fn add(a: Int, b: Int) -> Int\n    a + b\nend\n" +
		"test(\"sum\") do\n    assertEq(add(4, 6), 10)\nend\n",
	)) == nil)

	out_dir := "/tmp/exp_driver_test_cli_out/dist"
	rc_b := run_cli([]string{"exp", "build", src_path, "--out-dir", out_dir})
	testing.expect(t, rc_b == 0)
	testing.expect(t, os.is_file("/tmp/exp_driver_test_cli_out/dist/sample.mjs"))
	testing.expect(t, os.is_file("/tmp/exp_driver_test_cli_out/dist/sample.mjs.map"))
	testing.expect(t, os.is_file("/tmp/exp_driver_test_cli_out/dist/sample.d.ts"))
	testing.expect(t, os.is_file("/tmp/exp_driver_test_cli_out/dist/sample.d.mts"))

	rc_c := run_cli([]string{"exp", "check", src_path})
	testing.expect(t, rc_c == 0)

	rc_t := run_cli([]string{"exp", "test", src_path})
	testing.expect(t, rc_t == 0)
}

@(test)
test_cli_phase4_arg_parsing :: proc(t: ^testing.T) {
	f1 := parse_cli_args([]string{"exp", "fmt", "--check", "a.exp"})
	testing.expect(t, f1.cmd == .Fmt && f1.check_only && f1.file_path == "a.exp")
	f2 := parse_cli_args([]string{"exp", "fmt", "--write", "a.exp"})
	testing.expect(t, f2.cmd == .Fmt && f2.write_in_place && len(f2.parse_error) == 0)
	f3 := parse_cli_args([]string{"exp", "fmt", "--check", "--write", "a.exp"})
	testing.expect(t, len(f3.parse_error) > 0)

	x1 := parse_cli_args([]string{"exp", "fix", "--write", "a.exp"})
	testing.expect(t, x1.cmd == .Fix && x1.write_in_place && len(x1.parse_error) == 0)
	x2 := parse_cli_args([]string{"exp", "fix", "--check", "a.exp"})
	testing.expect(t, x2.cmd == .Fix && x2.check_only && len(x2.parse_error) == 0)

	d1 := parse_cli_args([]string{"exp", "diff", "--json", "old.exp", "new.exp"})
	testing.expect(t, d1.cmd == .Diff && d1.json_output && d1.file_path == "old.exp")
	testing.expect(t, d1.file_path_2 == "new.exp" && len(d1.parse_error) == 0)
	d2 := parse_cli_args([]string{"exp", "diff", "only_one.exp"})
	testing.expect(t, len(d2.parse_error) > 0)

	l1 := parse_cli_args([]string{"exp", "lsp"})
	testing.expect(t, l1.cmd == .Lsp && len(l1.parse_error) == 0)
	l2 := parse_cli_args([]string{"exp", "lsp", "extra.exp"})
	testing.expect(t, len(l2.parse_error) > 0)

	m1 := parse_cli_args([]string{"exp", "mcp"})
	testing.expect(t, m1.cmd == .Mcp && len(m1.parse_error) == 0)

	b1 := parse_cli_args([]string{"exp", "build", "--no-cache", "a.exp"})
	testing.expect(t, b1.cmd == .Build && b1.no_cache && len(b1.parse_error) == 0)

	s1 := parse_cli_args([]string{"exp", "stats", "--incremental", "--out-dir", "/tmp/d", "a.exp"})
	testing.expect(t, s1.cmd == .Stats && s1.incremental && s1.out_dir == "/tmp/d")
}

@(test)
test_build_dce_prunes_unreachable_code :: proc(t: ^testing.T) {
	sess: Compile_Session
	testing.expect(t, session_init(&sess))
	defer session_destroy(&sess)

	path := make_conformance_path(&sess, "p4_inc_reachability_dce.exp")
	opts := Compile_Options{
		emit_js         = true,
		emit_source_map = true,
		emit_dts        = true,
		need_core_ir    = true,
		js_file_name    = "p4_inc_reachability_dce.mjs",
	}
	res := compile_file(&sess, path, opts)
	testing.expect(t, res.ok && res.error_count == 0)
	js_txt := string(res.js_bytes)
	testing.expect(t, strings.contains(js_txt, "liveCompute"))
	testing.expect(t, strings.contains(js_txt, "export function main()"))
	testing.expect(t, !strings.contains(js_txt, "deadUnusedHelper"))
	testing.expect(t, !strings.contains(js_txt, "deadSecondaryHelper"))
	testing.expect(t, !strings.contains(js_txt, "DeadTelemetryHandler"))

	main_fn, found := find_root_func_by_name(&res, "main")
	testing.expect(t, found)
	out_buf: base.Byte_Builder
	base.builder_init(&out_buf, sess.lifetimes.workspace)
	t0_res := t0.t0_eval_module(
		&res.core_mod, main_fn, sess.lifetimes.workspace,
		&out_buf, sess.lifetimes.pass_scratch,
	)
	testing.expect(t, t0_res.outcome == .Ok)
	testing.expect(t, strings.contains(base.get_builder_string(&out_buf), "dce_live:45"))
}

@(test)
test_check_json_foreign_idiom_and_unused_edits :: proc(t: ^testing.T) {
	tmp_dir := "/tmp/exp_driver_test_check_edits"
	_ = os.remove_all(tmp_dir)
	defer _ = os.remove_all(tmp_dir)
	testing.expect(t, os.make_directory_all(tmp_dir) == nil)

	f_path := "/tmp/exp_driver_test_check_edits/foreign.exp"
	testing.expect(t, os.write_entire_file(f_path, transmute([]u8)string(
		"export fn main()\n    const x = 1;\n    console.log(x);\nend\n",
	)) == nil)

	sess: Compile_Session
	testing.expect(t, session_init(&sess))
	defer session_destroy(&sess)

	res := compile_file(&sess, f_path, Compile_Options{collect_edits = true})
	testing.expect(t, !res.ok && res.error_count > 0)
	jb: base.Byte_Builder
	base.builder_init(&jb, sess.lifetimes.pass_scratch)
	testing.expect(t, format_diags_json(res.diags, &jb))
	jtxt := base.get_builder_string(&jb)
	testing.expect(t, strings.contains(jtxt, "\"code\":\"W0010\""))
	testing.expect(t, strings.contains(jtxt, "\"replacement\":\"print\""))

	session_reset_compilation(&sess, true)
	u_path := make_conformance_path(&sess, "neg/p1_neg_unused_var.exp")
	res2 := compile_file(&sess, u_path, Compile_Options{collect_edits = true})
	testing.expect(t, !res2.ok && res2.error_count > 0)
	jb2: base.Byte_Builder
	base.builder_init(&jb2, sess.lifetimes.pass_scratch)
	testing.expect(t, format_diags_json(res2.diags, &jb2))
	jtxt2 := base.get_builder_string(&jb2)
	testing.expect(t, strings.contains(jtxt2, "\"code\":\"E0035\""))
	testing.expect(t, strings.contains(jtxt2, "\"replacement\":\"_\""))
}

@(test)
test_cli_fmt_fix_and_diff :: proc(t: ^testing.T) {
	tmp_dir := "/tmp/exp_driver_test_fmt_fix_diff"
	_ = os.remove_all(tmp_dir)
	defer _ = os.remove_all(tmp_dir)
	testing.expect(t, os.make_directory_all(tmp_dir) == nil)

	messy_path := "/tmp/exp_driver_test_fmt_fix_diff/messy.exp"
	testing.expect(t, os.write_entire_file(messy_path, transmute([]u8)string(
		"export fn add(a:Int,b:Int)->Int\na+b\nend\n",
	)) == nil)
	testing.expect_value(t, run_cli([]string{"exp", "fmt", "--check", messy_path}), 1)
	testing.expect_value(t, run_cli([]string{"exp", "fmt", "--write", messy_path}), 0)
	testing.expect_value(t, run_cli([]string{"exp", "fmt", "--check", messy_path}), 0)

	bad_path := "/tmp/exp_driver_test_fmt_fix_diff/bad.exp"
	bad_src := "export fn broken(\n"
	testing.expect(t, os.write_entire_file(bad_path, transmute([]u8)bad_src) == nil)
	testing.expect_value(t, run_cli([]string{"exp", "fmt", "--write", bad_path}), 1)
	raw_bad, err_b := os.read_entire_file(bad_path, context.allocator)
	testing.expect(t, err_b == nil && string(raw_bad) == bad_src)
	delete(raw_bad)

	fix_path := "/tmp/exp_driver_test_fmt_fix_diff/fixme.exp"
	fix_src := "export fn run() -> Int\n    const unused = 9;\n" +
		"    const x = 1;\n    console.log(x);\n    x\nend\n"
	testing.expect(t, os.write_entire_file(fix_path, transmute([]u8)fix_src) == nil)
	testing.expect_value(t, run_cli([]string{"exp", "fix", "--write", fix_path}), 0)
	testing.expect_value(t, run_cli([]string{"exp", "fix", "--check", fix_path}), 0)
	testing.expect_value(t, run_cli([]string{"exp", "check", fix_path}), 0)

	old_p := "/tmp/exp_driver_test_fmt_fix_diff/old.exp"
	new_p := "/tmp/exp_driver_test_fmt_fix_diff/new.exp"
	testing.expect(t, os.write_entire_file(old_p, transmute([]u8)string(
		"export fn work() -> Int\n    1\nend\n",
	)) == nil)
	testing.expect(t, os.write_entire_file(new_p, transmute([]u8)string(
		"export fn work() -> Int ! {Async}\n    Async.yield()\n    1\nend\n",
	)) == nil)
	testing.expect_value(t, run_cli([]string{"exp", "diff", old_p, new_p}), 0)
	testing.expect_value(t, run_cli([]string{"exp", "diff", "--json", old_p, new_p}), 0)
}

@(test)
test_cli_b10_cached_noop_rebuild :: proc(t: ^testing.T) {
	tmp_dir := "/tmp/exp_driver_test_b10_cache"
	_ = os.remove_all(tmp_dir)
	defer _ = os.remove_all(tmp_dir)
	testing.expect(t, os.make_directory_all(tmp_dir) == nil)

	helper_p := "/tmp/exp_driver_test_b10_cache/helper.exp"
	main_p := "/tmp/exp_driver_test_b10_cache/app.exp"
	out_dir := "/tmp/exp_driver_test_b10_cache/dist"
	testing.expect(t, os.write_entire_file(helper_p, transmute([]u8)string(
		"export fn bump(x: Int) -> Int\n    x + 1\nend\n",
	)) == nil)
	testing.expect(t, os.write_entire_file(main_p, transmute([]u8)string(
		"import \"helper\"\nexport fn main() -> Int\n    helper.bump(41)\nend\n",
	)) == nil)

	sess: Compile_Session
	testing.expect(t, session_init(&sess))
	defer session_destroy(&sess)

	args := Cli_Args{cmd = .Build, file_path = main_p, out_dir = out_dir}
	res1, hit1, rc1 := build_with_cache(&sess, args)
	testing.expect(t, rc1 == 0 && !hit1 && res1.counters.modules_checked == 2)
	testing.expect(t, os.is_file("/tmp/exp_driver_test_b10_cache/dist/.exp-build-cache"))

	session_reset_compilation(&sess, true)
	res2, hit2, rc2 := build_with_cache(&sess, args)
	testing.expect(t, rc2 == 0 && hit2 && base.work_counters_is_zero(&res2.counters))

	session_reset_compilation(&sess, true)
	args_nc := Cli_Args{cmd = .Build, file_path = main_p, out_dir = out_dir, no_cache = true}
	res3, hit3, rc3 := build_with_cache(&sess, args_nc)
	testing.expect(t, rc3 == 0 && !hit3 && res3.counters.modules_checked == 2)

	testing.expect(t, os.write_entire_file(helper_p, transmute([]u8)string(
		"export fn bump(x: Int) -> Int\n    x + 2\nend\n",
	)) == nil)
	session_reset_compilation(&sess, true)
	res4, hit4, rc4 := build_with_cache(&sess, args)
	testing.expect(t, rc4 == 0 && !hit4 && res4.counters.modules_checked == 2)

	session_reset_compilation(&sess, true)
	res5, hit5, rc5 := build_with_cache(&sess, args)
	testing.expect(t, rc5 == 0 && hit5 && base.work_counters_is_zero(&res5.counters))
}

@(test)
test_cli_lsp_and_mcp_server_smoke :: proc(t: ^testing.T) {
	lsp_srv: server.Lsp_Server
	testing.expect(t, server.lsp_server_init(&lsp_srv, context.allocator, context.allocator))
	defer server.lsp_server_destroy(&lsp_srv)
	out_msgs: server.Rpc_Message_List
	server.rpc_message_list_init(&out_msgs, context.allocator)
	defer server.rpc_message_list_destroy(&out_msgs)
	testing.expect(t, server.lsp_handle_message(
		&lsp_srv, `{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}`, &out_msgs,
	))
	testing.expect_value(t, out_msgs.count, u32(1))
	testing.expect(t, strings.contains(out_msgs.items[0], "exp-lsp"))

	mcp_srv: server.Mcp_Server
	testing.expect(t, server.mcp_server_init(&mcp_srv))
	defer server.mcp_server_destroy(&mcp_srv)
	mcp_out: base.Byte_Builder
	base.builder_init(&mcp_out, context.allocator)
	defer base.builder_destroy(&mcp_out)
	mcp_req := `{"jsonrpc":"2.0","id":1,"method":"tools/call",` +
		`"params":{"name":"exp_explain","arguments":{"code":"E0046"}}}`
	testing.expect(t, server.mcp_handle_message(&mcp_srv, mcp_req, &mcp_out))
	testing.expect(t, strings.contains(base.get_builder_string(&mcp_out), "E0046:"))
}

@(test)
test_cli_build_target_c_dispatch :: proc(t: ^testing.T) {
	p_def := parse_cli_args([]string{"exp", "build", "foo.exp"})
	testing.expect(t, len(p_def.parse_error) == 0 && p_def.target == .Js)
	p_js := parse_cli_args([]string{"exp", "build", "--target=js", "foo.exp"})
	testing.expect(t, len(p_js.parse_error) == 0 && p_js.target == .Js)
	p_c1 := parse_cli_args([]string{"exp", "build", "--target=c", "foo.exp"})
	testing.expect(t, len(p_c1.parse_error) == 0 && p_c1.target == .C)
	p_c2 := parse_cli_args([]string{"exp", "build", "--target", "c", "foo.exp"})
	testing.expect(t, len(p_c2.parse_error) == 0 && p_c2.target == .C)
	p_c3 := parse_cli_args([]string{"exp", "build", "--emit-c", "foo.exp"})
	testing.expect(t, len(p_c3.parse_error) == 0 && p_c3.target == .C)
	p_bad := parse_cli_args([]string{"exp", "build", "--target=bogus", "foo.exp"})
	testing.expect(t, len(p_bad.parse_error) > 0)
	p_miss := parse_cli_args([]string{"exp", "build", "--target"})
	testing.expect(t, len(p_miss.parse_error) > 0)

	tmp_dir := "/tmp/exp_driver_test_target_c"
	_ = os.remove_all(tmp_dir)
	defer _ = os.remove_all(tmp_dir)
	testing.expect(t, os.make_directory_all(tmp_dir) == nil)

	app_p := "/tmp/exp_driver_test_target_c/app.exp"
	out_c := "/tmp/exp_driver_test_target_c/out_c"
	out_js := "/tmp/exp_driver_test_target_c/out_js"
	testing.expect(t, os.write_entire_file(app_p, transmute([]u8)string(
		"export fn main()\n    print(\"{20 + 22}\")\nend\n",
	)) == nil)
	rc_c := run_cli([]string{"exp", "build", "--target=c", app_p, "--out-dir", out_c})
	testing.expect_value(t, rc_c, 0)
	c_path := "/tmp/exp_driver_test_target_c/out_c/app.c"
	bin_path := "/tmp/exp_driver_test_target_c/out_c/app_bin"
	testing.expect(t, os.is_file(c_path))
	testing.expect(t, !os.is_file("/tmp/exp_driver_test_target_c/out_c/app.mjs"))

	cc_cmd := [7]string{"/usr/bin/cc", "-std=c99", "-O1", c_path, "-o", bin_path, "-lm"}
	cc_st, cc_out, cc_err, cc_e := os.process_exec(
		os.Process_Desc{command = cc_cmd[:]}, context.allocator,
	)
	defer delete(cc_out)
	defer delete(cc_err)
	testing.expect(t, cc_e == nil && cc_st.exited && cc_st.exit_code == 0)
	run_cmd := [1]string{bin_path}
	r_st, r_out, r_err, r_e := os.process_exec(
		os.Process_Desc{command = run_cmd[:]}, context.allocator,
	)
	defer delete(r_out)
	defer delete(r_err)
	testing.expect(t, r_e == nil && r_st.exited && r_st.exit_code == 0)
	testing.expect_value(t, string(r_out), "42\n")

	rc_js := run_cli([]string{"exp", "build", app_p, "--out-dir", out_js})
	testing.expect_value(t, rc_js, 0)
	testing.expect(t, os.is_file("/tmp/exp_driver_test_target_c/out_js/app.mjs"))
	testing.expect(t, os.is_file("/tmp/exp_driver_test_target_c/out_js/app.mjs.map"))
	testing.expect(t, os.is_file("/tmp/exp_driver_test_target_c/out_js/app.d.ts"))
	testing.expect(t, os.is_file("/tmp/exp_driver_test_target_c/out_js/app.d.mts"))
}

@(test)
test_build_emits_dmts_and_cache_validates_dmts :: proc(t: ^testing.T) {
	tmp_dir := "/tmp/exp_driver_test_dmts"
	_ = os.remove_all(tmp_dir)
	defer _ = os.remove_all(tmp_dir)
	testing.expect(t, os.make_directory_all(tmp_dir) == nil)

	src_path := "/tmp/exp_driver_test_dmts/invoice.exp"
	out_dir := "/tmp/exp_driver_test_dmts/dist"
	testing.expect(t, os.write_entire_file(src_path, transmute([]u8)string(
		"export type Invoice = {\n    id: Int\n    total: Int\n}\n" +
		"export fn makeInvoice(id: Int, total: Int) -> Invoice\n" +
		"    { id: id, total: total }\nend\n",
	)) == nil)

	sess: Compile_Session
	testing.expect(t, session_init(&sess))
	defer session_destroy(&sess)

	args := Cli_Args{cmd = .Build, file_path = src_path, out_dir = out_dir}
	res1, hit1, rc1 := build_with_cache(&sess, args)
	testing.expect(t, rc1 == 0 && !hit1 && res1.counters.modules_checked == 1)

	mjs_p := "/tmp/exp_driver_test_dmts/dist/invoice.mjs"
	map_p := "/tmp/exp_driver_test_dmts/dist/invoice.mjs.map"
	dts_p := "/tmp/exp_driver_test_dmts/dist/invoice.d.ts"
	dmts_p := "/tmp/exp_driver_test_dmts/dist/invoice.d.mts"
	testing.expect(t, os.is_file(mjs_p) && os.is_file(map_p))
	testing.expect(t, os.is_file(dts_p) && os.is_file(dmts_p))

	dts_raw, err1 := os.read_entire_file(dts_p, context.allocator)
	defer delete(dts_raw)
	dmts_raw, err2 := os.read_entire_file(dmts_p, context.allocator)
	defer delete(dmts_raw)
	testing.expect(t, err1 == nil && err2 == nil && len(dts_raw) > 0)
	testing.expect_value(t, string(dmts_raw), string(dts_raw))
	testing.expect(t, strings.contains(string(dmts_raw), "export interface Invoice"))
	testing.expect(t, strings.contains(string(dmts_raw), "export declare function makeInvoice("))

	session_reset_compilation(&sess, true)
	res2, hit2, rc2 := build_with_cache(&sess, args)
	testing.expect(t, rc2 == 0 && hit2 && base.work_counters_is_zero(&res2.counters))

	testing.expect(t, os.remove(dmts_p) == nil)
	session_reset_compilation(&sess, true)
	res3, hit3, rc3 := build_with_cache(&sess, args)
	testing.expect(t, rc3 == 0 && !hit3 && res3.counters.modules_checked == 1)
	testing.expect(t, os.is_file(dmts_p))

	dmts_raw2, err3 := os.read_entire_file(dmts_p, context.allocator)
	defer delete(dmts_raw2)
	testing.expect(t, err3 == nil)
	testing.expect_value(t, string(dmts_raw2), string(dts_raw))
}

@(private = "file")
verify_js_and_c_stdout :: proc(
	t: ^testing.T,
	tmp_dir: string,
	checkout_path: string,
	js_bytes: []u8,
	want_stdout: string,
) {
	mjs_path := fmt_concat2(context.allocator, tmp_dir, "/checkout.mjs")
	defer delete(mjs_path)
	runner_path := fmt_concat2(context.allocator, tmp_dir, "/run.mjs")
	defer delete(runner_path)
	testing.expect(t, os.write_entire_file(mjs_path, js_bytes) == nil)
	testing.expect(t, os.write_entire_file(runner_path, transmute([]u8)string(
		"import { main } from \"./checkout.mjs\";\nmain();\n",
	)) == nil)

	js_cmd := [2]string{"node", runner_path}
	js_st, js_out, js_err, js_e := os.process_exec(
		os.Process_Desc{command = js_cmd[:]}, context.allocator,
	)
	defer delete(js_out)
	defer delete(js_err)
	testing.expectf(
		t, js_e == nil && js_st.exited && js_st.exit_code == 0,
		"node failed: %s", string(js_err),
	)
	testing.expect_value(t, string(js_out), want_stdout)

	out_c := fmt_concat2(context.allocator, tmp_dir, "/out_c")
	defer delete(out_c)
	c_path := fmt_concat2(context.allocator, tmp_dir, "/out_c/checkout.c")
	defer delete(c_path)
	bin_path := fmt_concat2(context.allocator, tmp_dir, "/out_c/checkout_bin")
	defer delete(bin_path)
	testing.expect_value(
		t, run_cli([]string{"exp", "build", "--target=c", checkout_path, "--out-dir", out_c}), 0,
	)
	cc_cmd := [7]string{"/usr/bin/cc", "-std=c99", "-O1", c_path, "-o", bin_path, "-lm"}
	cc_st, cc_out, cc_err, cc_e := os.process_exec(
		os.Process_Desc{command = cc_cmd[:]}, context.allocator,
	)
	defer delete(cc_out)
	defer delete(cc_err)
	testing.expect(t, cc_e == nil && cc_st.exited && cc_st.exit_code == 0)
	run_cmd := [1]string{bin_path}
	c_st, c_out, c_err, c_e := os.process_exec(
		os.Process_Desc{command = run_cmd[:]}, context.allocator,
	)
	defer delete(c_out)
	defer delete(c_err)
	testing.expect(t, c_e == nil && c_st.exited && c_st.exit_code == 0)
	testing.expect_value(t, string(c_out), want_stdout)
}

@(private = "file")
count_named_variant_types :: proc(res: ^Compile_Result, name: string) -> u32 {
	sym, ok := base.find_string(res.core_mod.interner, name)
	if !ok {
		return 0
	}
	count: u32 = 0
	for i := 1; i < len(res.core_mod.types_table); i += 1 {
		td := res.core_mod.types_table[i]
		if td.kind == .Variant && td.name == sym {
			count += 1
		}
	}
	return count
}

@(test)
test_cross_module_fail_named_handler_t0_and_js :: proc(t: ^testing.T) {
	tmp_dir := "/tmp/exp_driver_test_cross_mod_fail"
	_ = os.remove_all(tmp_dir)
	defer _ = os.remove_all(tmp_dir)
	testing.expect(t, os.make_directory_all(tmp_dir) == nil)

	err_src := `export enum BillingError
    Declined(String)
    Timeout
end
export fn charge(amount: Int) -> Int ! {Fail<BillingError>}
    if amount < 0 then
        fail(BillingError.Declined("negative"))
    end
    if amount > 1000 then
        fail(BillingError.Timeout)
    end
    amount
end
`
	chk_src := `import errors = "errors"
fn runCharge(amount: Int) -> String
    handle
        ok = errors.charge(amount)
        "ok:{ok}"
    with
        fail(errors.BillingError.Declined(reason)) => "declined:{reason}"
        fail(errors.BillingError.Timeout) => "timeout"
    end
end
export fn main()
    print(runCharge(50))
    print(runCharge(-1))
    print(runCharge(2000))
end
`
	err_path := "/tmp/exp_driver_test_cross_mod_fail/errors.exp"
	chk_path := "/tmp/exp_driver_test_cross_mod_fail/checkout.exp"
	testing.expect(t, os.write_entire_file(err_path, transmute([]u8)err_src) == nil)
	testing.expect(t, os.write_entire_file(chk_path, transmute([]u8)chk_src) == nil)

	sess: Compile_Session
	testing.expect(t, session_init(&sess))
	defer session_destroy(&sess)

	opts := Compile_Options{
		emit_js = true, emit_source_map = true, emit_dts = true,
		need_core_ir = true, js_file_name = "checkout.mjs",
	}
	res := compile_file(&sess, chk_path, opts)
	testing.expect(t, res.ok && res.error_count == 0)
	if !res.ok {
		return
	}
	testing.expect_value(t, count_named_variant_types(&res, "BillingError"), u32(1))
	main_fn, found := find_root_func_by_name(&res, "main")
	testing.expect(t, found)
	out_buf: base.Byte_Builder
	base.builder_init(&out_buf, sess.lifetimes.workspace)
	t0_res := t0.t0_eval_module(
		&res.core_mod, main_fn, sess.lifetimes.workspace,
		&out_buf, sess.lifetimes.pass_scratch,
	)
	want := "ok:50\ndeclined:negative\ntimeout\n"
	testing.expect_value(t, t0_res.outcome, t0.T0_Outcome.Ok)
	testing.expect_value(t, base.get_builder_string(&out_buf), want)
	verify_js_and_c_stdout(t, tmp_dir, chk_path, res.js_bytes, want)
}

@(test)
test_cli_inspect_arg_parsing :: proc(t: ^testing.T) {
	a := parse_cli_args([]string{
		"exp", "inspect", "--run-t0", "--virtual-clock", "--no-c", "--core-ir", "demo.exp",
	})
	testing.expect(t, a.cmd == .Inspect && len(a.parse_error) == 0)
	testing.expect(t, a.run_t0 && a.virtual_clock && a.no_c && a.core_ir)
	testing.expect_value(t, a.file_path, "demo.exp")

	b := parse_cli_args([]string{"exp", "inspect", "demo.exp"})
	testing.expect(t, b.cmd == .Inspect && len(b.parse_error) == 0)
	testing.expect(t, !b.run_t0 && !b.virtual_clock && !b.no_c && !b.core_ir)

	e := parse_cli_args([]string{"exp", "inspect"})
	testing.expect(t, len(e.parse_error) > 0)
}

@(test)
test_macro_end_to_end_cache_fix_and_security :: proc(t: ^testing.T) {
	tmp_dir := "/tmp/exp_driver_test_macro_e2e"
	_ = os.make_directory_all(tmp_dir)
	defer _ = os.remove_all(tmp_dir)
	app_path := "/tmp/exp_driver_test_macro_e2e/app.exp"
	cwd, cerr := os.get_working_directory(context.allocator)
	testing.expect(t, cerr == nil)
	defer delete(cwd)
	json_mod := strings.concatenate({cwd, "/packages/exp_json/mod.exp"}, context.allocator)
	defer delete(json_mod)

	src1 := strings.concatenate({
		"import json = \"", json_mod, "\"\n\n",
		"#derive(json.Encode, json.Decode)\n",
		"struct Item\n",
		"    id: Int\n",
		"    name: String\n",
		"end\n\n",
		"export fn main()\n",
		"    it = Item { id: 3, name: \"ok\" }\n",
		"    assertEq(it.toJson(), \"\\{\\\"id\\\":3,\\\"name\\\":\\\"ok\\\"\\}\")\n",
		"    d = Item.fromJson(it.toJson())\n",
		"    assertEq(d.id, 3)\n",
		"    assertEq(d.name, \"ok\")\n",
		"    print(\"macro-ok\")\n",
		"end\n",
	}, context.allocator)
	defer delete(src1)
	testing.expect(t, os.write_entire_file(app_path, transmute([]u8)src1) == nil)

	sess: Compile_Session
	testing.expect(t, session_init(&sess))
	defer session_destroy(&sess)

	opts := Compile_Options{emit_js = true, need_core_ir = true, js_file_name = "app.mjs"}
	res1 := compile_file(&sess, app_path, opts)
	testing.expect(t, res1.ok && res1.error_count == 0)
	testing.expect(t, res1.counters.macro_invocations >= 2)
	testing.expect(t, res1.counters.macro_wasm_fuel_used > 0)

	src2 := strings.concatenate({"-- leading comment shifting spans\n\n", src1}, context.allocator)
	defer delete(src2)
	testing.expect(t, os.write_entire_file(app_path, transmute([]u8)src2) == nil)
	res2 := compile_file(&sess, app_path, opts)
	testing.expect(t, res2.ok && res2.error_count == 0)
	testing.expect(t, res2.counters.macro_cache_hits >= 2)
	testing.expect_value(t, res2.counters.macro_wasm_fuel_used, u64(0))

	sess_safe: Compile_Session
	testing.expect(t, session_init(&sess_safe))
	defer session_destroy(&sess_safe)
	res_safe := compile_file(&sess_safe, app_path, Compile_Options{safe_mode = true})
	testing.expect(t, !res_safe.ok && res_safe.error_count > 0)
}

@(test)
test_macro_phase2b_validate_and_fix_and_lock_diff :: proc(t: ^testing.T) {
	tmp_dir := "/tmp/exp_driver_test_macro_fix"
	_ = os.make_directory_all(tmp_dir)
	defer _ = os.remove_all(tmp_dir)
	app_path := "/tmp/exp_driver_test_macro_fix/warn.exp"
	cwd, cerr := os.get_working_directory(context.allocator)
	testing.expect(t, cerr == nil)
	defer delete(cwd)
	json_mod := strings.concatenate({cwd, "/packages/exp_json/mod.exp"}, context.allocator)
	defer delete(json_mod)

	src := strings.concatenate({
		"import json = \"", json_mod, "\"\n\n",
		"#json.check_schema\n",
		"struct Account\n",
		"    id: Int\n",
		"    password: String = \"\"\n",
		"end\n",
	}, context.allocator)
	defer delete(src)
	testing.expect(t, os.write_entire_file(app_path, transmute([]u8)src) == nil)

	sess: Compile_Session
	testing.expect(t, session_init(&sess))
	defer session_destroy(&sess)

	res := compile_file(&sess, app_path, Compile_Options{collect_edits = true})
	testing.expect(t, res.ok)
	found_warn := false
	for md in res.diags {
		if md.diag.code == .W0011_Macro_Warning && len(md.diag.edits) == 1 {
			found_warn = true
			break
		}
	}
	testing.expect(t, found_warn)

	parsed := Cli_Args{cmd = .Fix, file_path = app_path, write_in_place = true}
	testing.expect_value(t, cmd_fix(&sess, parsed), 0)
	after, rerr := os.read_entire_file(app_path, context.allocator)
	testing.expect(t, rerr == nil)
	defer delete(after)
	testing.expect(t, strings.contains(string(after), "#json.skip"))
}

@(test)
test_macro_lockfile_tamper_and_bare_attr_ambiguity :: proc(t: ^testing.T) {
	tmp_dir := "/tmp/exp_driver_test_macro_sec"
	_ = os.make_directory_all(tmp_dir)
	defer _ = os.remove_all(tmp_dir)
	cwd, cerr := os.get_working_directory(context.allocator)
	testing.expect(t, cerr == nil)
	defer delete(cwd)
	json_mod := strings.concatenate({cwd, "/packages/exp_json/mod.exp"}, context.allocator)
	defer delete(json_mod)

	bad_lock := strings.concatenate({
		"[[macro_package]]\nmodule = \"",
		json_mod, "\"\nartifact = \"",
		cwd, "/packages/exp_json/macros/macros.wasm\"\n",
		"sha256 = \"0000000000000000000000000000000000000000000000000000000000000000\"\n",
		"abi_version = 1\n",
		"capabilities = []\n",
	}, context.allocator)
	defer delete(bad_lock)
	lock_path := "/tmp/exp_driver_test_macro_sec/exp.macros.lock"
	testing.expect(t, os.write_entire_file(lock_path, transmute([]u8)bad_lock) == nil)
	app_path := "/tmp/exp_driver_test_macro_sec/app.exp"
	app_src := strings.concatenate({
		"import json = \"", json_mod, "\"\n",
		"#derive(json.Encode)\nstruct S\n    x: Int\nend\n",
	}, context.allocator)
	defer delete(app_src)
	testing.expect(t, os.write_entire_file(app_path, transmute([]u8)app_src) == nil)

	sess: Compile_Session
	testing.expect(t, session_init(&sess))
	defer session_destroy(&sess)
	res := compile_file(&sess, app_path, Compile_Options{})
	testing.expect(t, !res.ok)
	found_lock := false
	for md in res.diags {
		if md.diag.code == .E0080_Macro_Artifact_Integrity {
			found_lock = true
			break
		}
	}
	testing.expect(t, found_lock)

	_ = os.remove(lock_path)
	amb_src := strings.concatenate({
		"import j1 = \"", json_mod, "\"\n",
		"import j2 = \"", json_mod, "\"\n",
		"#trace\nfn f(x: Int) -> Int\n    x\nend\n",
	}, context.allocator)
	defer delete(amb_src)
	amb_path := "/tmp/exp_driver_test_macro_sec/amb.exp"
	testing.expect(t, os.write_entire_file(amb_path, transmute([]u8)amb_src) == nil)

	sess2: Compile_Session
	testing.expect(t, session_init(&sess2))
	defer session_destroy(&sess2)
	res2 := compile_file(&sess2, amb_path, Compile_Options{})
	testing.expect(t, !res2.ok)
	found_amb := false
	for md in res2.diags {
		if md.diag.code == .E0032_Ambiguous_Constructor &&
			strings.contains(md.diag.message, "ambiguous") {
			found_amb = true
			break
		}
	}
	testing.expect(t, found_amb)
}

@(test)
test_nested_exp_package_resolution_driver :: proc(t: ^testing.T) {
	tmp := "/tmp/exp_driver_test_nested_pkg"
	_ = os.remove_all(tmp)
	_ = os.make_directory_all("/tmp/exp_driver_test_nested_pkg/packages/exp_schema")
	_ = os.make_directory_all("/tmp/exp_driver_test_nested_pkg/packages/exp_runtime")
	_ = os.make_directory_all("/tmp/exp_driver_test_nested_pkg/packages/exp_ui/behaviors")
	_ = os.make_directory_all("/tmp/exp_driver_test_nested_pkg/packages/exp_ui/kit")
	_ = os.make_directory_all("/tmp/exp_driver_test_nested_pkg/apps")
	defer _ = os.remove_all(tmp)

	testing.expect(t, os.write_entire_file(
		"/tmp/exp_driver_test_nested_pkg/packages/exp_schema/mod.exp",
		transmute([]u8)string("export fn s() -> Int\n    1\nend\n"),
	) == nil)
	testing.expect(t, os.write_entire_file(
		"/tmp/exp_driver_test_nested_pkg/packages/exp_runtime/bun.exp",
		transmute([]u8)string("export fn b() -> Int\n    2\nend\n"),
	) == nil)
	testing.expect(t, os.write_entire_file(
		"/tmp/exp_driver_test_nested_pkg/packages/exp_ui/behaviors/mod.exp",
		transmute([]u8)string("export fn h() -> Int\n    4\nend\n"),
	) == nil)
	testing.expect(t, os.write_entire_file(
		"/tmp/exp_driver_test_nested_pkg/packages/exp_ui/kit/dialog.exp",
		transmute([]u8)string("export fn d() -> Int\n    8\nend\n"),
	) == nil)
	app_path := "/tmp/exp_driver_test_nested_pkg/apps/app.exp"
	app_src := "import sch = \"exp/schema\"\n" +
		"import bun = \"exp/runtime/bun\"\n" +
		"import beh = \"exp/ui/behaviors\"\n" +
		"import dlg = \"exp/ui/kit/dialog\"\n" +
		"export fn sum() -> Int\n" +
		"    sch.s() + bun.b() + beh.h() + dlg.d()\n" +
		"end\n"
	testing.expect(t, os.write_entire_file(app_path, transmute([]u8)app_src) == nil)

	sess: Compile_Session
	testing.expect(t, session_init(&sess))
	defer session_destroy(&sess)
	res := compile_file(&sess, app_path, Compile_Options{emit_js = true})
	testing.expect(t, res.ok && res.error_count == 0)
	testing.expect(t, len(res.js_bytes) > 0)
}

@(private = "file")
export_class_test_exp_src :: proc() -> string {
	return "fn c_init(initial: Int) -> Ref<Int>\n" +
		"    Ref.new(initial)\n" +
		"end\n\n" +
		"fn c_inc(state: Ref<Int>, delta: Int) -> Int\n" +
		"    next = state.get() + delta\n" +
		"    state.set(next)\n" +
		"    next\n" +
		"end\n\n" +
		"fn c_add_async(state: Ref<Int>, delta: Int) -> Int ! {Async}\n" +
		"    Async.yield()\n" +
		"    next = state.get() + delta\n" +
		"    state.set(next)\n" +
		"    next\n" +
		"end\n\n" +
		"#extern(js, export_class: \"Counter\")\n" +
		"export fn counter_class()\n" +
		"    { __init: c_init, inc: c_inc, addAsync: c_add_async }\n" +
		"end\n\n" +
		"fn box_shout(state: String, suffix: String) -> String ! {Async}\n" +
		"    Async.yield()\n" +
		"    state.toUpper() ++ suffix\n" +
		"end\n\n" +
		"#extern(js, export_class: \"SubBox\", extends_module: \"./base.mjs\", " +
		"extends_name: \"BaseBox\")\n" +
		"export fn sub_box_class()\n" +
		"    { __init: (prefix: String) => prefix, shoutAsync: box_shout }\n" +
		"end\n\n" +
		"#extern(js, export_default: true)\n" +
		"export fn greet(name: String) -> String\n" +
		"    \"hi \" ++ name\n" +
		"end\n"
}

@(test)
test_js_export_default_and_export_class_node_exec :: proc(t: ^testing.T) {
	tmp := "/tmp/exp_driver_test_export_class"
	_ = os.remove_all(tmp)
	_ = os.make_directory_all(tmp)
	defer _ = os.remove_all(tmp)

	exp_path := "/tmp/exp_driver_test_export_class/worker.exp"
	testing.expect(t, os.write_entire_file(
		exp_path, transmute([]u8)export_class_test_exp_src(),
	) == nil)

	sess: Compile_Session
	testing.expect(t, session_init(&sess))
	defer session_destroy(&sess)
	res := compile_file(&sess, exp_path, Compile_Options{emit_js = true, emit_dts = true})
	testing.expect(t, res.ok && res.error_count == 0)
	dts := string(res.dts_bytes)
	testing.expect(t, strings.contains(dts, "export declare class Counter"))
	testing.expect(t, strings.contains(dts, "export declare class SubBox extends $__ext_cls_1"))
	testing.expect(t, strings.contains(dts, "export default greet;"))

	base_js := "export class BaseBox { constructor(v) { this.baseVal = v; } }\n"
	testing.expect(t, os.write_entire_file(
		"/tmp/exp_driver_test_export_class/base.mjs", transmute([]u8)base_js,
	) == nil)
	testing.expect(t, os.write_entire_file(
		"/tmp/exp_driver_test_export_class/worker.mjs", res.js_bytes,
	) == nil)
	run_js := "import greet, { Counter, SubBox } from './worker.mjs';\n" +
		"import { BaseBox } from './base.mjs';\n" +
		"const c = new Counter(10n);\n" +
		"if (c.inc(5n) !== 15n) throw new Error('inc failed');\n" +
		"const a = await c.addAsync(7n);\n" +
		"if (a !== 22n) throw new Error('addAsync failed: ' + a);\n" +
		"const b = new SubBox('hello');\n" +
		"if (!(b instanceof BaseBox) || b.baseVal !== 'hello') throw new Error('extends failed');\n" +
		"const s = await b.shoutAsync('!');\n" +
		"if (s !== 'HELLO!') throw new Error('shoutAsync failed: ' + s);\n" +
		"if (greet('world') !== 'hi world') throw new Error('default export failed');\n" +
		"console.log('NODE_CLASS_OK');\n"
	run_path := "/tmp/exp_driver_test_export_class/run.mjs"
	testing.expect(t, os.write_entire_file(run_path, transmute([]u8)run_js) == nil)
	cmd := [?]string{"node", run_path}
	state, stdout, stderr, err := os.process_exec(
		os.Process_Desc{command = cmd[:]}, context.allocator,
	)
	defer delete(stdout)
	defer delete(stderr)
	testing.expect(t, err == nil && state.exit_code == 0)
	testing.expect(t, strings.contains(string(stdout), "NODE_CLASS_OK"))
}

@(private = "file")
val_macro_odin_src :: proc() -> string {
	return "package val_macros\n\n" +
		"import \"core:strings\"\n" +
		"import m \"exp_sdk:exp_macro\"\n\n" +
		"@(export, link_name = \"validate_all\")\n" +
		"entry_validate_all :: proc \"contextless\" (req_ptr, req_len, out_len_ptr: u32) -> u32 {\n" +
		"    return m.wasm_dispatch_entry(req_ptr, req_len, out_len_ptr, handle_validate)\n" +
		"}\n\n" +
		"handle_validate :: proc(ctx: ^m.Context) {\n" +
		"    cfg, ok_cfg := m.cap_read_file(ctx, \"./config.json\")\n" +
		"    if !ok_cfg || !strings.contains(cfg, \"enabled\") {\n" +
		"        m.emit_error(ctx, \"val/config\", ctx.call_span, \"missing config\")\n" +
		"        return\n" +
		"    }\n" +
		"    for call_ref in m.ast_find_all_kind(ctx, .Call) {\n" +
		"        cv, cok := m.ast_call(ctx, call_ref)\n" +
		"        if !cok || !cv.is_record_call { continue }\n" +
		"        ti, tok := m.sema_type_info(ctx, cv.callee_name)\n" +
		"        if !tok || ti.kind != \"struct\" { continue }\n" +
		"        for arg in cv.args {\n" +
		"            iv, iok := m.ast_lit_int(ctx, arg.value)\n" +
		"            if !iok { continue }\n" +
		"            for fld in ti.fields {\n" +
		"                if fld.name != arg.name { continue }\n" +
		"                for a in fld.attrs {\n" +
		"                    if strings.contains(a.name, \"range\") && iv < 0 {\n" +
		"                        sp := m.ast_span(ctx, arg.value)\n" +
		"                        m.emit_error(\n" +
		"                            ctx, \"val/range\", sp, \"value must be >= 0\",\n" +
		"                            m.Fix_Edit{span = sp, replacement = \"0\"},\n" +
		"                        )\n" +
		"                    }\n" +
		"                }\n" +
		"            }\n" +
		"        }\n" +
		"    }\n" +
		"}\n"
}

@(private = "file")
write_validate_module_macro_fixture :: proc(t: ^testing.T, root: string) {
	ta := context.temp_allocator
	_ = os.make_directory_all(strings.concatenate({root, "/packages/exp_val/macros"}, ta))
	testing.expect(t, os.write_entire_file(
		strings.concatenate({root, "/packages/exp_val/macros/main.odin"}, ta),
		transmute([]u8)val_macro_odin_src(),
	) == nil)
	mod_exp := "#macro(kind: \"inert\", targets: [\"field\"])\n" +
		"export fn range(min: Int, max: Int)\nend\n\n" +
		"#macro(package: \"./macros\", entry: \"validate_all\", kind: \"validate_module\", " +
		"targets: [\"module\"], phases: [\"validate\"], caps: [\"read_files\"])\n" +
		"export fn validate_all()\nend\n"
	testing.expect(t, os.write_entire_file(
		strings.concatenate({root, "/packages/exp_val/mod.exp"}, ta),
		transmute([]u8)mod_exp,
	) == nil)
	toml_s := "[macros.permissions.\"exp/val\"]\n" +
		"capabilities = [\"read_files\"]\n" +
		"read_files = [\"config.json\"]\n"
	testing.expect(t, os.write_entire_file(
		strings.concatenate({root, "/exp.toml"}, ta), transmute([]u8)toml_s,
	) == nil)
	testing.expect(t, os.write_entire_file(
		strings.concatenate({root, "/config.json"}, ta),
		transmute([]u8)string("{\"enabled\":true}\n"),
	) == nil)
	api_src := "import val = \"exp/val\"\n\n" +
		"export struct User\n" +
		"    name: String\n" +
		"    #val.range(min: 0, max: 120)\n" +
		"    age: Int\n" +
		"end\n"
	testing.expect(t, os.write_entire_file(
		strings.concatenate({root, "/api.exp"}, ta), transmute([]u8)api_src,
	) == nil)
}

@(private = "file")
verify_lsp_live_macro_bridge :: proc(t: ^testing.T, app_path: string, bad_src: string) {
	bridge: Lsp_Macro_Bridge
	testing.expect(t, lsp_macro_bridge_init(&bridge))
	defer lsp_macro_bridge_destroy(&bridge)

	lsp: server.Lsp_Server
	testing.expect(t, server.lsp_server_init(&lsp, context.allocator, context.allocator))
	defer server.lsp_server_destroy(&lsp)
	server.lsp_server_set_macro_callback(&lsp, collect_lsp_macro_diagnostics, &bridge)

	uri := strings.concatenate({"file://", app_path}, context.temp_allocator)
	msgs: server.Rpc_Message_List
	server.rpc_message_list_init(&msgs, context.allocator)
	defer server.rpc_message_list_destroy(&msgs)

	open_bb: base.Byte_Builder
	base.builder_init(&open_bb, context.allocator)
	defer base.builder_destroy(&open_bb)
	_ = base.push_string(&open_bb, `{"jsonrpc":"2.0","method":"textDocument/didOpen",`)
	_ = base.push_string(&open_bb, `"params":{"textDocument":{"uri":`)
	_ = base.push_json_string(&open_bb, uri)
	_ = base.push_string(&open_bb, `,"languageId":"exp","version":1,"text":`)
	_ = base.push_json_string(&open_bb, bad_src)
	_ = base.push_string(&open_bb, `}}}`)
	testing.expect(t, server.lsp_handle_message(&lsp, base.get_builder_string(&open_bb), &msgs))
	got_diag := false
	for m in server.rpc_message_list_slice(&msgs) {
		if strings.contains(m, "val/range") && strings.contains(m, "value must be >= 0") {
			got_diag = true
		}
	}
	testing.expect(t, got_diag)

	server.rpc_message_list_reset(&msgs)
	base.reset(&open_bb)
	_ = base.push_string(&open_bb, `{"jsonrpc":"2.0","id":7,"method":"textDocument/codeAction",`)
	_ = base.push_string(&open_bb, `"params":{"textDocument":{"uri":`)
	_ = base.push_json_string(&open_bb, uri)
	_ = base.push_string(&open_bb, `},"range":{"start":{"line":0,"character":0},`)
	_ = base.push_string(&open_bb, `"end":{"line":10,"character":0}}}}`)
	testing.expect(t, server.lsp_handle_message(&lsp, base.get_builder_string(&open_bb), &msgs))
	got_fix := false
	for m in server.rpc_message_list_slice(&msgs) {
		if strings.contains(m, `"newText":"0"`) {
			got_fix = true
		}
	}
	testing.expect(t, got_fix)

	good_src, _ := strings.replace_all(bad_src, "-5", "25", context.temp_allocator)
	server.rpc_message_list_reset(&msgs)
	base.reset(&open_bb)
	_ = base.push_string(&open_bb, `{"jsonrpc":"2.0","method":"textDocument/didChange",`)
	_ = base.push_string(&open_bb, `"params":{"textDocument":{"uri":`)
	_ = base.push_json_string(&open_bb, uri)
	_ = base.push_string(&open_bb, `,"version":2},"contentChanges":[{"text":`)
	_ = base.push_json_string(&open_bb, good_src)
	_ = base.push_string(&open_bb, `}]}}`)
	testing.expect(t, server.lsp_handle_message(&lsp, base.get_builder_string(&open_bb), &msgs))
	for m in server.rpc_message_list_slice(&msgs) {
		testing.expect(t, !strings.contains(m, "val/range"))
	}
}

@(test)
test_validate_module_macro_sema_type_info_and_lsp_bridge :: proc(t: ^testing.T) {
	root := "/tmp/exp_driver_test_val_mod"
	_ = os.remove_all(root)
	defer _ = os.remove_all(root)
	write_validate_module_macro_fixture(t, root)

	build_sess: Compile_Session
	testing.expect(t, session_init(&build_sess))
	defer session_destroy(&build_sess)
	macro_dir := strings.concatenate({root, "/packages/exp_val/macros"}, context.temp_allocator)
	rc := cmd_macro_build(&build_sess, Cli_Args{cmd = .Macro_Build, file_path = macro_dir})
	testing.expect_value(t, rc, 0)

	app_path := strings.concatenate({root, "/app.exp"}, context.temp_allocator)
	bad_src := "import api = \"./api\"\n\n" +
		"export fn makeUser() -> api.User\n" +
		"    api.User { name: \"Ada\", age: -5 }\n" +
		"end\n"
	testing.expect(t, os.write_entire_file(app_path, transmute([]u8)bad_src) == nil)

	sess: Compile_Session
	testing.expect(t, session_init(&sess))
	defer session_destroy(&sess)
	res := compile_file(&sess, app_path, Compile_Options{})
	testing.expect(t, !res.ok && res.error_count > 0)
	found_err := false
	neg_idx := u32(strings.index(bad_src, "-5"))
	for md in res.diags {
		if md.diag.macro_code == "val/range" && md.diag.span.start_bytes == neg_idx &&
			md.diag.span.end_bytes == neg_idx + 2 && len(md.diag.edits) == 1 &&
			md.diag.edits[0].replacement == "0" {
			found_err = true
			break
		}
	}
	testing.expect(t, found_err)

	verify_lsp_live_macro_bridge(t, app_path, bad_src)
}

@(test)
test_js_export_default_binding_async_record_node_exec :: proc(t: ^testing.T) {
	tmp := "/tmp/exp_driver_test_default_bind"
	_ = os.remove_all(tmp)
	_ = os.make_directory_all(tmp)
	defer _ = os.remove_all(tmp)

	exp_path := "/tmp/exp_driver_test_default_bind/worker.exp"
	exp_src := "fn handle_fetch(url: String) -> String ! {Async}\n" +
		"    Async.yield()\n" +
		"    \"ok:\" ++ url\n" +
		"end\n\n" +
		"#extern(js, export_default: true)\n" +
		"export app = { fetch: handle_fetch }\n"
	testing.expect(t, os.write_entire_file(exp_path, transmute([]u8)exp_src) == nil)

	sess: Compile_Session
	testing.expect(t, session_init(&sess))
	defer session_destroy(&sess)
	res := compile_file(&sess, exp_path, Compile_Options{emit_js = true, emit_dts = true})
	testing.expect(t, res.ok && res.error_count == 0)
	testing.expect(t, strings.contains(string(res.js_bytes), "export default app;"))
	testing.expect(t, strings.contains(string(res.dts_bytes), "export default app;"))

	testing.expect(t, os.write_entire_file(
		"/tmp/exp_driver_test_default_bind/worker.mjs", res.js_bytes,
	) == nil)
	run_js := "import worker from './worker.mjs';\n" +
		"const out = await worker.fetch('/hello');\n" +
		"if (out !== 'ok:/hello') throw new Error('got: ' + out);\n" +
		"console.log('DEFAULT_BIND_OK');\n"
	run_path := "/tmp/exp_driver_test_default_bind/run.mjs"
	testing.expect(t, os.write_entire_file(run_path, transmute([]u8)run_js) == nil)
	cmd := [?]string{"node", run_path}
	state, stdout, stderr, err := os.process_exec(
		os.Process_Desc{command = cmd[:]}, context.allocator,
	)
	defer delete(stdout)
	defer delete(stderr)
	testing.expect(t, err == nil && state.exit_code == 0)
	testing.expect(t, strings.contains(string(stdout), "DEFAULT_BIND_OK"))
}

@(private = "file")
run_node_script_expect :: proc(
	t: ^testing.T,
	dir: string,
	run_js: string,
	want_stdout: string,
) {
	run_path := strings.concatenate({dir, "/run.mjs"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(run_path, transmute([]u8)run_js) == nil)
	cmd := [?]string{"node", run_path}
	state, stdout, stderr, err := os.process_exec(
		os.Process_Desc{command = cmd[:]}, context.allocator,
	)
	defer delete(stdout)
	defer delete(stderr)
	testing.expectf(
		t, err == nil && state.exit_code == 0,
		"node failed (exit=%v): stdout=%s stderr=%s", state.exit_code, string(stdout), string(stderr),
	)
	testing.expect(t, strings.contains(string(stdout), want_stdout))
}

@(private = "file")
FIELD_FN_FAIL_SRC :: `export enum AuthError
    Unauthorized(String)
    Expired
end

export struct Guard
    verifier: (String) -> String ! {Fail<AuthError>}
    asyncVerifier: (String) -> String ! {Async, Fail<AuthError>}
end

export type RecGuard = {
    verify: (String) -> String ! {Fail<AuthError>}
    withAuth: (String, (String) -> String) -> String ! {Fail<AuthError>}
}

fn runWithAuth(tok: String, k: (String) -> String) -> String ! {Fail<AuthError>}
    p = checkSync(tok)
    k(p)
end

fn checkSync(tok: String) -> String ! {Fail<AuthError>}
    if tok == "bad" then fail(Unauthorized("nope")) end
    if tok == "old" then fail(Expired) end
    "user:" ++ tok
end

fn checkAsync(tok: String) -> String ! {Async, Fail<AuthError>}
    Async.yield()
    if tok == "bad" then fail(Unauthorized("async-nope")) end
    "async:" ++ tok
end

export fn runStructGuard(tok: String) -> String
    guard = Guard { verifier: checkSync, asyncVerifier: checkAsync }
    handle
        p = guard.verifier(tok)
        "ok:" ++ p
    with
        fail(Unauthorized(msg)) => "err:" ++ msg
        fail(Expired) => "err:expired"
    end
end

export fn runStructAsyncGuard(tok: String) -> String ! {Async}
    guard = Guard { verifier: checkSync, asyncVerifier: checkAsync }
    handle
        p = guard.asyncVerifier(tok)
        "ok:" ++ p
    with
        fail(Unauthorized(msg)) => "err:" ++ msg
        fail(Expired) => "err:expired"
    end
end

export fn runRecordGuard(tok: String) -> String
    rg: RecGuard = { verify: checkSync, withAuth: runWithAuth }
    handle
        p = rg.verify(tok)
        "ok:" ++ p
    with
        fail(Unauthorized(msg)) => "err:" ++ msg
        fail(Expired) => "err:expired"
    end
end

export fn runUseRecordGuard(tok: String) -> String
    rg: RecGuard = { verify: checkSync, withAuth: runWithAuth }
    handle
        use p = rg.withAuth(tok)
        "use:" ++ p
    with
        fail(Unauthorized(msg)) => "err:" ++ msg
        fail(Expired) => "err:expired"
    end
end
`

@(test)
test_struct_and_record_field_fn_fail_async_propagation_node_exec :: proc(t: ^testing.T) {
	tmp := "/tmp/exp_driver_test_field_fn_fail"
	_ = os.remove_all(tmp)
	_ = os.make_directory_all(tmp)
	defer _ = os.remove_all(tmp)

	exp_path := "/tmp/exp_driver_test_field_fn_fail/auth.exp"
	testing.expect(t, os.write_entire_file(exp_path, transmute([]u8)string(FIELD_FN_FAIL_SRC)) == nil)
	sess: Compile_Session
	testing.expect(t, session_init(&sess))
	defer session_destroy(&sess)
	res := compile_file(&sess, exp_path, Compile_Options{emit_js = true})
	testing.expect(t, res.ok && res.error_count == 0)
	testing.expect(t, strings.contains(string(res.js_bytes), "=== $FAIL"))
	testing.expect(t, os.write_entire_file(
		"/tmp/exp_driver_test_field_fn_fail/auth.mjs", res.js_bytes,
	) == nil)
	run_js := "import { runStructGuard, runStructAsyncGuard, runRecordGuard, " +
		"runUseRecordGuard } from './auth.mjs';\n" +
		"const chk = (a, b) => { if (a !== b) throw new Error(a + ' !== ' + b); };\n" +
		"chk(runStructGuard('ada'), 'ok:user:ada');\n" +
		"chk(runStructGuard('bad'), 'err:nope');\n" +
		"chk(runStructGuard('old'), 'err:expired');\n" +
		"chk(await runStructAsyncGuard('ada'), 'ok:async:ada');\n" +
		"chk(await runStructAsyncGuard('bad'), 'err:async-nope');\n" +
		"chk(runRecordGuard('ada'), 'ok:user:ada');\n" +
		"chk(runRecordGuard('bad'), 'err:nope');\n" +
		"chk(runUseRecordGuard('ada'), 'use:user:ada');\n" +
		"chk(runUseRecordGuard('bad'), 'err:nope');\n" +
		"console.log('FIELD_FAIL_OK');\n"
	run_node_script_expect(t, tmp, run_js, "FIELD_FAIL_OK")
}

@(test)
test_multi_module_dts_generic_worker_and_call_json :: proc(t: ^testing.T) {
	tmp := "/tmp/exp_driver_test_dts_gen"
	_ = os.remove_all(tmp)
	_ = os.make_directory_all(tmp)
	defer _ = os.remove_all(tmp)

	rt_src := "export type Worker<env> = {\n" +
		"    fetch: (String, env) -> String ! {Async}\n" +
		"    scheduled: Option<(String, env) -> Unit ! {Async}> = None\n" +
		"}\n" +
		"export fn worker<env>(cfg: Worker<env>) -> Worker<env>\n    cfg\nend\n" +
		"export type JsonCodec<t> = {\n" +
		"    encodeJson: (t) -> String\n" +
		"    decodeJson: (String) -> t\n" +
		"}\n" +
		"export enum RpcEnvelope<res, err>\n    RpcOk(res)\n    RpcErr(err)\nend\n"
	app_src := "import rt = \"./rt\"\n" +
		"export struct Env\n    name: String\nend\n" +
		"export enum TransportErr\n    NetFail\nend\n" +
		"export workerApp = rt.worker {\n" +
		"    fetch: do |req, env: Env|\n" +
		"        Async.yield()\n" +
		"        env.name ++ req\n" +
		"    end,\n" +
		"}\n" +
		"export fn callJson<req, res, err>(\n" +
		"    payload: req,\n" +
		"    reqC: rt.JsonCodec<req>,\n" +
		"    resC: rt.JsonCodec<res>,\n" +
		"    errC: rt.JsonCodec<err>,\n" +
		") -> rt.RpcEnvelope<res, err> ! {Async, Fail<TransportErr>}\n" +
		"    Async.yield()\n" +
		"    raw = reqC.encodeJson(payload)\n" +
		"    if raw == \"\" then\n" +
		"        fail(NetFail)\n" +
		"    end\n" +
		"    if raw == \"err\" then\n" +
		"        rt.RpcEnvelope.RpcErr(errC.decodeJson(raw))\n" +
		"    else\n" +
		"        rt.RpcEnvelope.RpcOk(resC.decodeJson(raw))\n" +
		"    end\n" +
		"end\n"
	rt_path := "/tmp/exp_driver_test_dts_gen/rt.exp"
	testing.expect(t, os.write_entire_file(rt_path, transmute([]u8)rt_src) == nil)
	app_path := "/tmp/exp_driver_test_dts_gen/app.exp"
	testing.expect(t, os.write_entire_file(app_path, transmute([]u8)app_src) == nil)

	sess: Compile_Session
	testing.expect(t, session_init(&sess))
	defer session_destroy(&sess)
	res := compile_file(&sess, app_path, Compile_Options{emit_js = true, emit_dts = true})
	testing.expect(t, res.ok && res.error_count == 0)
	dts := string(res.dts_bytes)
	want_app := "export declare const workerApp: { readonly fetch: (p0: string, p1: Env) => " +
		"Promise<string>; readonly scheduled: ((p0: string, p1: Env) => Promise<void>) | undefined };"
	testing.expect(t, strings.contains(dts, want_app))
	want_cj := "export declare function callJson<T0, T1, T2>(payload: T0, " +
		"reqC: { readonly decodeJson: (p0: string) => T0; readonly encodeJson: (p0: T0) => string }, " +
		"resC: { readonly decodeJson: (p0: string) => T1; readonly encodeJson: (p0: T1) => string }, " +
		"errC: { readonly decodeJson: (p0: string) => T2; readonly encodeJson: (p0: T2) => string }): " +
		"Promise<ExpResult<{ readonly $tag: 0; readonly _0: T1 } | " +
		"{ readonly $tag: 1; readonly _0: T2 }, unknown>>;"
	testing.expect(t, strings.contains(dts, want_cj))
}

@(private = "file")
STR_RT_TEST_SRC :: `export fn isEmptyCheck(s: String) -> Bool
    s.len() == 0
end

export fn nonEmptyCheck(s: String) -> Bool
    s.len() > 0
end

export fn checkUnicode() -> Bool
    s = "a😀b🚀c"
    assertEq(s.len(), 5)
    assertEq(s.lenBytes(), 11)
    assertEq(s.slice(0, 1), "a")
    assertEq(s.slice(1, 2), "😀")
    assertEq(s.slice(2, 3), "b")
    assertEq(s.slice(3, 4), "🚀")
    assertEq(s.slice(4, 5), "c")
    assertEq(s.slice(1, 4), "😀b🚀")
    assertEq(s.slice(-5, 99), "a😀b🚀c")
    assertEq(s.slice(0, 9007199254740993), "a😀b🚀c")
    assertEq(s.slice(3, 1), "")
    assertEq(s.indexOf("🚀"), Some(3))
    assertEq(s.indexOf("z"), None)
    bmp = "héllo世界"
    assertEq(bmp.len(), 7)
    assertEq(bmp.lenBytes(), 12)
    assertEq(bmp.slice(5, 7), "世界")
    assertEq(bmp.indexOf("世"), Some(5))
    assertEq("".len(), 0)
    assertEq("x".slice(0, 1), "x")
    assertEq("x".slice(1, 2), "")
    b_ok = String.fromBytes(bmp.toBytes())
    assertEq(b_ok, "héllo世界")
    assertEq("ok".toBytes().toString(), "ok")
    true
end

export fn scanInterleaved(a: String, b: String) -> Int
    n = a.len()
    hits = 0
    for i in 0..n do
        if a.slice(i, i + 1) == b.slice(i, i + 1) then
            hits = hits + 1
        end
    end
    hits
end
`

@(test)
test_js_string_runtime_unicode_and_linear_perf_node_exec :: proc(t: ^testing.T) {
	tmp := "/tmp/exp_driver_test_str_rt"
	_ = os.remove_all(tmp)
	_ = os.make_directory_all(tmp)
	defer _ = os.remove_all(tmp)

	exp_path := "/tmp/exp_driver_test_str_rt/strtest.exp"
	testing.expect(t, os.write_entire_file(exp_path, transmute([]u8)string(STR_RT_TEST_SRC)) == nil)
	sess: Compile_Session
	testing.expect(t, session_init(&sess))
	defer session_destroy(&sess)
	res := compile_file(&sess, exp_path, Compile_Options{emit_js = true})
	testing.expect(t, res.ok && res.error_count == 0)
	js := string(res.js_bytes)
	testing.expect(t, !strings.contains(js, "Array.from(s)"))
	testing.expect(t, strings.contains(js, ".length === 0"))
	testing.expect(t, os.write_entire_file(
		"/tmp/exp_driver_test_str_rt/strtest.mjs", res.js_bytes,
	) == nil)
	run_js := "import { isEmptyCheck, nonEmptyCheck, checkUnicode, scanInterleaved } " +
		"from './strtest.mjs';\n" +
		"if (!isEmptyCheck('') || isEmptyCheck('a')) throw new Error('empty');\n" +
		"if (nonEmptyCheck('') || !nonEmptyCheck('😀')) throw new Error('nonempty');\n" +
		"if (!checkUnicode()) throw new Error('unicode');\n" +
		"const bigA = 'abcdefghij'.repeat(2000);\n" +
		"const bigB = 'abcdeXghij'.repeat(2000);\n" +
		"const h = scanInterleaved(bigA, bigB);\n" +
		"if (h !== 18000n && h !== 18000) throw new Error('hits=' + h);\n" +
		"const emA = 'a😀b🚀c'.repeat(2000);\n" +
		"const emB = 'a😀X🚀c'.repeat(2000);\n" +
		"const eh = scanInterleaved(emA, emB);\n" +
		"if (eh !== 8000n && eh !== 8000) throw new Error('ehits=' + eh);\n" +
		"console.log('STR_PERF_OK');\n"
	run_node_script_expect(t, tmp, run_js, "STR_PERF_OK")
}
