#+build !wasm32
package incremental

import "core:mem"
import "core:strings"
import "core:testing"
import "exp:ast"
import "exp:base"
import "exp:core_ir"
import "exp:js_backend"
import "exp:lexer"
import "exp:parser"
import "exp:sema"

@(private = "file")
Test_Env :: struct {
	persistent_ca: base.Counting_Allocator,
	workspace_ca:  base.Counting_Allocator,
	scratch_ca:    base.Counting_Allocator,
	trap:          base.Trap_Allocator,
	base_alloc:    mem.Allocator,
}

@(private = "file")
test_env_init :: proc(env: ^Test_Env) {
	env^ = {}
	env.base_alloc = context.allocator
	base.counting_allocator_init(&env.persistent_ca, env.base_alloc)
	base.counting_allocator_init(&env.workspace_ca, env.base_alloc)
	base.counting_allocator_init(&env.scratch_ca, env.base_alloc)
}

@(private = "file")
test_env_check_leaks :: proc(t: ^testing.T, env: ^Test_Env) {
	testing.expect_value(t, env.trap.attempt_count, u64(0))
	testing.expect_value(t, env.persistent_ca.live_bytes, u64(0))
	testing.expect_value(t, env.workspace_ca.live_bytes, u64(0))
	testing.expect_value(t, env.scratch_ca.live_bytes, u64(0))
}

@(private = "file")
trap_enter :: proc(env: ^Test_Env) -> mem.Allocator {
	prev := context.allocator
	context.allocator = base.trap_allocator(&env.trap)
	return prev
}

@(private = "file")
trap_leave :: proc(prev: mem.Allocator) {
	context.allocator = prev
}

@(private = "file")
make_indexed_path :: proc(bb: ^base.Byte_Builder, prefix: string, idx: u32) -> string {
	base.reset(bb)
	_ = base.push_string(bb, prefix)
	_ = base.push_u64(bb, u64(idx))
	_ = base.push_string(bb, ".exp")
	return base.get_builder_string(bb)
}

@(private = "file")
make_chain_module_src :: proc(bb: ^base.Byte_Builder, idx: u32) -> string {
	base.reset(bb)
	if idx == 0 {
		_ = base.push_string(bb, "export fn step(x: Int) -> Int\n    x + 1\nend\n")
		return base.get_builder_string(bb)
	}
	_ = base.push_string(bb, "import prev = \"mod")
	_ = base.push_u64(bb, u64(idx - 1))
	_ = base.push_string(bb, "\"\nexport fn step(x: Int) -> Int\n    prev.step(x) + ")
	_ = base.push_u64(bb, u64(idx))
	_ = base.push_string(bb, "\nend\n")
	return base.get_builder_string(bb)
}

@(test)
test_b10_noop_rebuild :: proc(t: ^testing.T) {
	env: Test_Env
	test_env_init(&env)
	defer test_env_check_leaks(t, &env)
	p_alloc := base.counting_allocator(&env.persistent_ca)
	w_alloc := base.counting_allocator(&env.workspace_ca)
	s_alloc := base.counting_allocator(&env.scratch_ca)
	ws: Workspace
	testing.expect(t, workspace_init(&ws, p_alloc, w_alloc))
	defer workspace_destroy(&ws)
	path_bb, src_bb: base.Byte_Builder
	base.builder_init(&path_bb, s_alloc)
	base.builder_init(&src_bb, s_alloc)
	defer base.builder_destroy(&path_bb)
	defer base.builder_destroy(&src_bb)
	for i := u32(0); i < 10; i += 1 {
		p := make_indexed_path(&path_bb, "mod", i)
		src := make_chain_module_src(&src_bb, i)
		testing.expect(t, workspace_set_source(&ws, p, src))
	}
	saved := trap_enter(&env)
	ok1, c1 := workspace_check_all(&ws, s_alloc)
	ok2, c2 := workspace_check_all(&ws, s_alloc)
	same_src := make_chain_module_src(&src_bb, 0)
	ok_same := workspace_set_source(&ws, "mod0.exp", same_src)
	ok3, c3 := workspace_check_all(&ws, s_alloc)
	trap_leave(saved)
	testing.expect(t, ok1)
	testing.expect_value(t, c1.modules_checked, u64(10))
	testing.expect_value(t, c1.modules_reparsed, u64(10))
	testing.expect_value(t, c1.modules_reemitted, u64(10))
	testing.expect(t, ok2)
	testing.expect(t, base.work_counters_is_zero(&c2))
	testing.expect(t, ok_same)
	testing.expect(t, ok3)
	testing.expect(t, base.work_counters_is_zero(&c3))
}

@(private = "file")
populate_fanout_workspace :: proc(
	ws: ^Workspace,
	total_modules: u32,
	leaf_src: string,
	s_alloc: mem.Allocator,
) -> bool {
	if !workspace_set_source(ws, "leaf.exp", leaf_src) {
		return false
	}
	path_bb, src_bb: base.Byte_Builder
	base.builder_init(&path_bb, s_alloc)
	base.builder_init(&src_bb, s_alloc)
	defer base.builder_destroy(&path_bb)
	defer base.builder_destroy(&src_bb)
	for i := u32(1); i < total_modules; i += 1 {
		p := make_indexed_path(&path_bb, "dep", i)
		base.reset(&src_bb)
		if i == 1 || i % 2 == 1 {
			_ = base.push_string(&src_bb, "import \"leaf\"\n")
			_ = base.push_string(&src_bb, "export fn useLeaf(v: Int) -> Int\n")
			_ = base.push_string(&src_bb, "    leaf.compute(v) + ")
			_ = base.push_u64(&src_bb, u64(i))
			_ = base.push_string(&src_bb, "\nend\n")
		} else {
			_ = base.push_string(&src_bb, "import d1 = \"dep1\"\n")
			_ = base.push_string(&src_bb, "export fn useDep(v: Int) -> Int\n")
			_ = base.push_string(&src_bb, "    d1.useLeaf(v) + ")
			_ = base.push_u64(&src_bb, u64(i))
			_ = base.push_string(&src_bb, "\nend\n")
		}
		if !workspace_set_source(ws, p, base.get_builder_string(&src_bb)) {
			return false
		}
	}
	return true
}

@(test)
test_b9_early_cutoff_n_vs_10n :: proc(t: ^testing.T) {
	env: Test_Env
	test_env_init(&env)
	defer test_env_check_leaks(t, &env)
	p_alloc := base.counting_allocator(&env.persistent_ca)
	w_alloc := base.counting_allocator(&env.workspace_ca)
	s_alloc := base.counting_allocator(&env.scratch_ca)
	ws5, ws50: Workspace
	testing.expect(t, workspace_init(&ws5, p_alloc, w_alloc))
	defer workspace_destroy(&ws5)
	testing.expect(t, workspace_init(&ws50, p_alloc, w_alloc))
	defer workspace_destroy(&ws50)
	leaf_v1 := "export fn compute(x: Int) -> Int\n    x + 1\nend\n"
	leaf_v2 := "export fn compute(x: Int) -> Int\n    y = x * 2\n    y - x + 42\nend\n"
	testing.expect(t, populate_fanout_workspace(&ws5, 5, leaf_v1, s_alloc))
	testing.expect(t, populate_fanout_workspace(&ws50, 50, leaf_v1, s_alloc))
	saved := trap_enter(&env)
	ok5_a, c5_a := workspace_check_all(&ws5, s_alloc)
	ok50_a, c50_a := workspace_check_all(&ws50, s_alloc)
	set5 := workspace_set_source(&ws5, "leaf.exp", leaf_v2)
	set50 := workspace_set_source(&ws50, "leaf.exp", leaf_v2)
	ok5_b, c5_b := workspace_check_all(&ws5, s_alloc)
	ok50_b, c50_b := workspace_check_all(&ws50, s_alloc)
	trap_leave(saved)
	testing.expect(t, ok5_a && ok50_a && set5 && set50 && ok5_b && ok50_b)
	testing.expect_value(t, c5_a.modules_checked, u64(5))
	testing.expect_value(t, c50_a.modules_checked, u64(50))
	testing.expect_value(t, c5_b.modules_checked, u64(1))
	testing.expect_value(t, c5_b.modules_reparsed, u64(1))
	testing.expect_value(t, c5_b.modules_reemitted, u64(1))
	testing.expect_value(t, c5_b, c50_b)
	leaf_idx, ok_li := find_workspace_module(&ws50, "leaf.exp")
	testing.expect(t, ok_li)
	testing.expect(t, get_module_was_checked_last_run(&ws50, leaf_idx))
	for i := u32(0); i < ws50.module_count; i += 1 {
		if i != leaf_idx {
			testing.expect(t, !get_module_was_checked_last_run(&ws50, i))
		}
	}
	js_str := string(get_module_js(&ws50, leaf_idx))
	testing.expect(t, strings.contains(js_str, "42"))
}

@(private = "file")
setup_propagation_workspace :: proc(ws: ^Workspace) -> bool {
	leaf_src := "export fn compute(x: Int) -> Int\n    x + 1\nend\n"
	mid_src := "import \"leaf\"\nexport fn wrap(x: Int) -> Int\n    leaf.compute(x) + 10\nend\n"
	top_src := "import \"mid\"\nexport fn entry(x: Int) -> Int\n    mid.wrap(x)\nend\n"
	sib_src := "export fn unrelated(x: Int) -> Int\n    x * 3\nend\n"
	return workspace_set_source(ws, "leaf.exp", leaf_src) &&
		workspace_set_source(ws, "mid.exp", mid_src) &&
		workspace_set_source(ws, "top.exp", top_src) &&
		workspace_set_source(ws, "sibling.exp", sib_src)
}

@(test)
test_sig_propagation_and_atomic_rollback :: proc(t: ^testing.T) {
	env: Test_Env
	test_env_init(&env)
	defer test_env_check_leaks(t, &env)
	p_alloc := base.counting_allocator(&env.persistent_ca)
	w_alloc := base.counting_allocator(&env.workspace_ca)
	s_alloc := base.counting_allocator(&env.scratch_ca)
	ws: Workspace
	testing.expect(t, workspace_init(&ws, p_alloc, w_alloc))
	defer workspace_destroy(&ws)
	testing.expect(t, setup_propagation_workspace(&ws))
	saved := trap_enter(&env)
	ok1, c1 := workspace_check_all(&ws, s_alloc)
	trap_leave(saved)
	testing.expect(t, ok1)
	testing.expect_value(t, c1.modules_checked, u64(4))
	leaf_i, _ := find_workspace_module(&ws, "leaf.exp")
	mid_i, _ := find_workspace_module(&ws, "mid.exp")
	top_i, _ := find_workspace_module(&ws, "top.exp")
	sib_i, _ := find_workspace_module(&ws, "sibling.exp")
	saved_mid_hash := get_module_export_hash(&ws, mid_i)
	saved_mid_js := strings.clone(string(get_module_js(&ws, mid_i)), s_alloc)
	defer delete(saved_mid_js, s_alloc)
	leaf_eff := "export fn compute(x: Int) -> Int ! {Async}\n    x + 1\nend\n"
	saved = trap_enter(&env)
	_ = workspace_set_source(&ws, "leaf.exp", leaf_eff)
	ok2, c2 := workspace_check_all(&ws, s_alloc)
	trap_leave(saved)
	testing.expect(t, !ok2)
	testing.expect_value(t, c2.modules_checked, u64(2))
	testing.expect(t, get_module_was_checked_last_run(&ws, leaf_i))
	testing.expect(t, get_module_was_checked_last_run(&ws, mid_i))
	testing.expect(t, !get_module_was_checked_last_run(&ws, sib_i))
	testing.expect(t, !get_module_was_checked_last_run(&ws, top_i))
	testing.expect(t, len(get_module_diagnostics(&ws, mid_i)) > 0)
	testing.expect_value(t, get_module_export_hash(&ws, mid_i), saved_mid_hash)
	testing.expect_value(t, string(get_module_js(&ws, mid_i)), saved_mid_js)
	mid_fixed := "import \"leaf\"\n" +
		"export fn wrap(x: Int) -> Int ! {Async}\n    leaf.compute(x) + 10\nend\n"
	top_fixed := "import \"mid\"\n" +
		"export fn entry(x: Int) -> Int ! {Async}\n    mid.wrap(x)\nend\n"
	saved = trap_enter(&env)
	_ = workspace_set_source(&ws, "mid.exp", mid_fixed)
	_ = workspace_set_source(&ws, "top.exp", top_fixed)
	ok3, _ := workspace_check_all(&ws, s_alloc)
	trap_leave(saved)
	testing.expect(t, ok3)
	testing.expect(t, !get_module_was_checked_last_run(&ws, sib_i))
	testing.expect_value(t, len(get_module_diagnostics(&ws, mid_i)), 0)
}

@(private = "file")
build_small_worker_src :: proc(bb: ^base.Byte_Builder, iter: u32) -> string {
	base.reset(bb)
	_ = base.push_string(bb, "import \"util\"\n")
	_ = base.push_string(bb, "export fn work(x: Int) -> Int\n")
	_ = base.push_string(bb, "    a = util.baseVal(x)\n")
	_ = base.push_string(bb, "    a + ")
	_ = base.push_u64(bb, u64(iter % 97))
	_ = base.push_string(bb, "\nend\n")
	return base.get_builder_string(bb)
}

@(private = "file")
build_peak_2000_loc_worker_src :: proc(bb: ^base.Byte_Builder, iter: u32) -> string {
	base.reset(bb)
	_ = base.push_string(bb, "import \"util\"\n")
	for k := u32(0); k < 400; k += 1 {
		_ = base.push_string(bb, "fn helper_")
		_ = base.push_u64(bb, u64(k))
		if k == 0 {
			_ = base.push_string(bb, "(x: Int) -> Int\n    a = x + ")
			_ = base.push_u64(bb, u64(iter))
			_ = base.push_string(bb, "\n    b = a + 1\n    b\nend\n")
		} else {
			_ = base.push_string(bb, "(x: Int) -> Int\n    a = helper_")
			_ = base.push_u64(bb, u64(k - 1))
			_ = base.push_string(bb, "(x)\n    b = a + ")
			_ = base.push_u64(bb, u64(k))
			_ = base.push_string(bb, "\n    b\nend\n")
		}
	}
	_ = base.push_string(bb, "export fn work(x: Int) -> Int\n")
	_ = base.push_string(bb, "    util.baseVal(x) + helper_399(x)\nend\n")
	return base.get_builder_string(bb)
}

@(test)
test_b12_200_edits_memory_retention :: proc(t: ^testing.T) {
	env: Test_Env
	test_env_init(&env)
	defer test_env_check_leaks(t, &env)
	p_alloc := base.counting_allocator(&env.persistent_ca)
	w_alloc := base.counting_allocator(&env.workspace_ca)
	s_alloc := base.counting_allocator(&env.scratch_ca)
	ws: Workspace
	testing.expect(t, workspace_init(&ws, p_alloc, w_alloc))
	defer workspace_destroy(&ws)
	src_bb: base.Byte_Builder
	base.builder_init(&src_bb, s_alloc)
	defer base.builder_destroy(&src_bb)
	testing.expect(t, workspace_set_source(
		&ws, "util.exp", "export fn baseVal(x: Int) -> Int\n    x * 2\nend\n",
	))
	testing.expect(t, workspace_set_source(&ws, "worker.exp", build_small_worker_src(&src_bb, 0)))
	testing.expect(t, workspace_set_source(
		&ws, "app.exp", "import \"worker\"\nexport fn main() -> Int\n    worker.work(10)\nend\n",
	))
	saved := trap_enter(&env)
	ok0, _ := workspace_check_all(&ws, s_alloc)
	trap_leave(saved)
	testing.expect(t, ok0)
	baseline := workspace_memory_stats(&ws)
	peak_live: uint = 0
	peak_committed: uint = 0
	for i := u32(1); i <= 200; i += 1 {
		src := build_peak_2000_loc_worker_src(&src_bb, i) if (i >= 95 && i <= 105) else
			build_small_worker_src(&src_bb, i)
		saved = trap_enter(&env)
		ok_set := workspace_set_source(&ws, "worker.exp", src)
		ok_chk, _ := workspace_check_all(&ws, s_alloc)
		trap_leave(saved)
		testing.expect(t, ok_set && ok_chk)
		st := workspace_memory_stats(&ws)
		if st.total_live_bytes > peak_live {
			peak_live = st.total_live_bytes
		}
		if st.total_committed_bytes > peak_committed {
			peak_committed = st.total_committed_bytes
		}
	}
	post := workspace_memory_stats(&ws)
	testing.expect(t, peak_live > baseline.total_live_bytes * 2)
	testing.expect(t, peak_committed > baseline.total_committed_bytes)
	testing.expect_value(t, post.compilation.committed_bytes, uint(0))
	testing.expect_value(t, post.pass_scratch.committed_bytes, uint(0))
	testing.expect(t, post.total_live_bytes * 100 <= baseline.total_live_bytes * 125)
	testing.expect(t, post.total_committed_bytes * 100 <= baseline.total_committed_bytes * 125)
}

@(private = "file")
has_diff_match :: proc(
	diffs: []Authority_Diff,
	sym: string,
	kind: Authority_Change_Kind,
	needle: string,
) -> bool {
	for d in diffs {
		if d.symbol != sym || d.kind != kind {
			continue
		}
		if len(needle) == 0 {
			return true
		}
		if strings.contains(d.new_sig, needle) || strings.contains(d.old_sig, needle) {
			return true
		}
	}
	return false
}

@(private = "file")
diff_test_old_src :: proc() -> string {
	return "export effect Users\n    get(id: Int) -> String\nend\n" +
		"export effect Logger\n    info(msg: String) -> Unit\nend\n" +
		"export enum UserError\n    InvalidId(Int)\n    NotFound(Int)\n    Banned(String)\nend\n" +
		"export fn load(id: Int) -> String ! {Users, Fail<UserError[NotFound]>}\n" +
		"    if id == 0 then fail(NotFound(id)) end\n    Users.get(id)\nend\n" +
		"export fn check(id: Int) -> Int ! {Fail<UserError[InvalidId | NotFound]>}\n" +
		"    if id < 0 then fail(InvalidId(id)) end\n" +
		"    if id == 0 then fail(NotFound(id)) end\n    id\nend\n" +
		"export fn calc(x: Int) -> Int\n    x + 1\nend\n" +
		"export fn legacy() -> Int\n    1\nend\n"
}

@(private = "file")
diff_test_new_src :: proc() -> string {
	return "export effect Users\n    get(id: Int) -> String\nend\n" +
		"export effect Logger\n    info(msg: String) -> Unit\nend\n" +
		"export enum UserError\n    InvalidId(Int)\n    NotFound(Int)\n    Banned(String)\nend\n" +
		"export fn load(id: Int) -> String ! {Logger, Fail<UserError[NotFound | Banned]>}\n" +
		"    Logger.info(\"load\")\n    if id == 0 then fail(NotFound(id)) end\n" +
		"    if id == 1 then fail(Banned(\"nope\")) end\n    \"ok\"\nend\n" +
		"export fn check(id: Int) -> Int ! {Fail<UserError[NotFound]>}\n" +
		"    if id == 0 then fail(NotFound(id)) end\n    id\nend\n" +
		"export fn calc(x: Int) -> String\n    \"{x}\"\nend\n" +
		"export fn addedFn(x: Int) -> Int\n    x * 2\nend\n"
}

@(test)
test_diff_sources_and_formatting :: proc(t: ^testing.T) {
	env: Test_Env
	test_env_init(&env)
	defer test_env_check_leaks(t, &env)
	w_alloc := base.counting_allocator(&env.workspace_ca)
	s_alloc := base.counting_allocator(&env.scratch_ca)
	body_a := "export fn f(x: Int) -> Int\n    x + 1\nend\n"
	body_b := "export fn f(x: Int) -> Int\n    y = x * 2\n    y - x + 99\nend\n"
	saved := trap_enter(&env)
	body_diffs, ok_body := diff_sources(body_a, body_b, w_alloc, s_alloc)
	diffs, ok_diff := diff_sources(diff_test_old_src(), diff_test_new_src(), w_alloc, s_alloc)
	txt_bb, json_bb: base.Byte_Builder
	base.builder_init(&txt_bb, s_alloc)
	base.builder_init(&json_bb, s_alloc)
	ok_txt := format_authority_diff(diffs, &txt_bb, false)
	ok_json := format_authority_diff(diffs, &json_bb, true)
	trap_leave(saved)
	defer diff_list_destroy(body_diffs, w_alloc)
	defer diff_list_destroy(diffs, w_alloc)
	defer base.builder_destroy(&txt_bb)
	defer base.builder_destroy(&json_bb)
	testing.expect(t, ok_body && len(body_diffs) == 0)
	testing.expect(t, ok_diff && ok_txt && ok_json)
	testing.expect(t, has_diff_match(diffs, "load", .Effect_Added, "Logger"))
	testing.expect(t, has_diff_match(diffs, "load", .Effect_Removed, "Users"))
	testing.expect(t, has_diff_match(diffs, "load", .Error_Added, "Banned"))
	testing.expect(t, has_diff_match(diffs, "check", .Error_Removed, "InvalidId"))
	testing.expect(t, has_diff_match(diffs, "calc", .Signature_Changed, "String"))
	testing.expect(t, has_diff_match(diffs, "legacy", .Removed, ""))
	testing.expect(t, has_diff_match(diffs, "addedFn", .Added, ""))
	txt := base.get_builder_string(&txt_bb)
	jsn := base.get_builder_string(&json_bb)
	testing.expect(t, strings.contains(txt, "+ effect") && strings.contains(txt, "+ error"))
	testing.expect(t, strings.contains(jsn, "\"effect_added\"") && strings.contains(jsn, "Banned"))
}

@(private = "file")
dce_test_source :: proc() -> string {
	return "effect LiveEff\n    ping() -> Int\nend\n" +
		"effect DeadEff\n    unusedOp() -> Int\nend\n" +
		"handler LiveHdl: LiveEff\n    fn ping() => 1\nend\n" +
		"handler DeadHdl: DeadEff\n    fn unusedOp() => 999\nend\n" +
		"liveGlobal: Int = 40\n" +
		"deadGlobal: Int = 999\n" +
		"fn liveHelper(x: Int) -> Int\n    x + liveGlobal\nend\n" +
		"fn deadHelperB(x: Int) -> Int\n    x * 7\nend\n" +
		"fn deadHelperA(x: Int) -> Int\n    deadHelperB(x) + deadGlobal\nend\n" +
		"export fn main() -> Int\n" +
		"    v = handle LiveEff.ping() with LiveHdl\n" +
		"    liveHelper(v)\nend\n"
}

@(private = "file")
compile_for_dce_test :: proc(
	src: string,
	interner: ^base.String_Interner,
	comp: mem.Allocator,
	scratch: mem.Allocator,
) -> (core_ir.Core_Module, bool) {
	ast_mod: ast.Ast_Module
	if ast.ast_module_init(&ast_mod, u32(len(src)), false, false) != nil {
		return {}, false
	}
	defer ast.ast_module_destroy(&ast_mod)
	local_intr: lexer.Local_Interner
	lexer.local_interner_init(&local_intr, comp)
	str_bb: base.Byte_Builder
	base.builder_init(&str_bb, comp)
	diags: base.Diag_List
	base.diag_list_init(&diags, comp)
	counters: base.Work_Counters
	if !parser.parse_module(src, &ast_mod, &local_intr, &str_bb, &diags, &counters, scratch, false) {
		return {}, false
	}
	s: sema.Sema
	if !sema.sema_init(
		&s, &ast_mod, src, &local_intr, interner, &diags, &counters, comp, scratch,
		base.Module_Id(1), "dce_mod", nil,
	) {
		return {}, false
	}
	if !sema.check_module(&s) {
		return {}, false
	}
	mname, ok_mn := base.intern_string(interner, "dce_mod")
	if !ok_mn {
		return {}, false
	}
	cb: core_ir.Core_Builder
	if !core_ir.builder_init(&cb, comp, interner, base.Module_Id(1), mname, &counters) {
		return {}, false
	}
	core_mod, vres, ok_l := sema.lower_to_core_ir(&s, &cb, scratch)
	return core_mod, ok_l && vres.ok
}

@(test)
test_dce_prune_unreachable_core :: proc(t: ^testing.T) {
	env: Test_Env
	test_env_init(&env)
	defer test_env_check_leaks(t, &env)
	p_alloc := base.counting_allocator(&env.persistent_ca)
	s_alloc := base.counting_allocator(&env.scratch_ca)
	interner: base.String_Interner
	base.interner_init(&interner, p_alloc)
	defer base.interner_destroy(&interner)
	comp_arena, pass_arena: base.Virtual_Arena
	testing.expect(t, base.virtual_arena_init(&comp_arena, COMPILATION_ARENA_RESERVE_BYTES) == nil)
	defer base.virtual_arena_destroy(&comp_arena)
	testing.expect(t, base.virtual_arena_init(&pass_arena, PASS_SCRATCH_RESERVE_BYTES) == nil)
	defer base.virtual_arena_destroy(&pass_arena)
	comp := base.virtual_arena_allocator(&comp_arena)
	pass := base.virtual_arena_allocator(&pass_arena)
	src := dce_test_source()
	saved := trap_enter(&env)
	core_mod, ok_c := compile_for_dce_test(src, &interner, comp, pass)
	base.virtual_arena_reset(&pass_arena)
	ok_pre := ok_c && core_ir.verify_module(&core_mod, pass).ok
	base.virtual_arena_reset(&pass_arena)
	pruned := prune_unreachable_core(&core_mod, s_alloc)
	ok_post := ok_pre && core_ir.verify_module(&core_mod, pass).ok
	base.virtual_arena_reset(&pass_arena)
	js_bb, map_bb, dts_bb: base.Byte_Builder
	base.builder_init(&js_bb, comp)
	base.builder_init(&map_bb, comp)
	base.builder_init(&dts_bb, comp)
	counters: base.Work_Counters
	opts := js_backend.Emit_Options{source_name = "dce.exp", js_file_name = "dce.exp"}
	em := js_backend.emit_js_module_ex(
		&core_mod, src, opts, &js_bb, &map_bb, &dts_bb, &counters, pass,
	)
	trap_leave(saved)
	testing.expect(t, ok_c && ok_pre && ok_post && em.ok)
	testing.expect(t, pruned >= 4)
	js_str := base.get_builder_string(&js_bb)
	testing.expect(t, strings.contains(js_str, "liveHelper") && strings.contains(js_str, "main"))
	testing.expect(t, !strings.contains(js_str, "deadHelperA"))
	testing.expect(t, !strings.contains(js_str, "deadHelperB"))
	testing.expect(t, !strings.contains(js_str, "deadGlobal"))
	testing.expect(t, !strings.contains(js_str, "DeadHdl"))
}

@(test)
test_self_rollback_and_import_cycle :: proc(t: ^testing.T) {
	env: Test_Env
	test_env_init(&env)
	defer test_env_check_leaks(t, &env)
	p_alloc := base.counting_allocator(&env.persistent_ca)
	w_alloc := base.counting_allocator(&env.workspace_ca)
	s_alloc := base.counting_allocator(&env.scratch_ca)
	ws: Workspace
	testing.expect(t, workspace_init(&ws, p_alloc, w_alloc))
	defer workspace_destroy(&ws)
	good_src := "export fn answer() -> Int\n    42\nend\n"
	bad_src := "export fn answer() -> Int\n    \"broken\"\nend\n"
	testing.expect(t, workspace_update_file(&ws, "mod.exp", good_src))
	saved := trap_enter(&env)
	ok1, _ := workspace_check_all(&ws, s_alloc)
	trap_leave(saved)
	testing.expect(t, ok1)
	mi, ok_m := find_workspace_module(&ws, "mod.exp")
	testing.expect(t, ok_m)
	saved_hash := get_module_export_hash(&ws, mi)
	saved_js := strings.clone(string(get_module_js(&ws, mi)), s_alloc)
	defer delete(saved_js, s_alloc)
	saved = trap_enter(&env)
	_ = workspace_update_file(&ws, "mod.exp", bad_src)
	ok2, _ := workspace_check_all(&ws, s_alloc)
	trap_leave(saved)
	testing.expect(t, !ok2)
	testing.expect(t, len(get_module_diagnostics(&ws, mi)) > 0)
	testing.expect_value(t, get_module_export_hash(&ws, mi), saved_hash)
	testing.expect_value(t, string(get_module_js(&ws, mi)), saved_js)
	testing.expect(t, len(get_module_exports(&ws, mi)) == 1)
	saved = trap_enter(&env)
	_ = workspace_update_file(&ws, "mod.exp", good_src)
	ok3, _ := workspace_check_all(&ws, s_alloc)
	_ = workspace_set_source(&ws, "cyc_a.exp", "import \"cyc_b\"\nexport fn a() -> Int\n    1\nend\n")
	_ = workspace_set_source(&ws, "cyc_b.exp", "import \"cyc_a\"\nexport fn b() -> Int\n    2\nend\n")
	ok4, _ := workspace_check_all(&ws, s_alloc)
	trap_leave(saved)
	testing.expect(t, ok3 && !ok4)
	testing.expect_value(t, len(get_module_diagnostics(&ws, mi)), 0)
	ca, _ := find_workspace_module(&ws, "cyc_a.exp")
	cb, _ := find_workspace_module(&ws, "cyc_b.exp")
	da := get_module_diagnostics(&ws, ca)
	db := get_module_diagnostics(&ws, cb)
	testing.expect(t, len(da) > 0 && da[0].code == .E0020_Invalid_Import_Declaration)
	testing.expect(t, len(db) > 0 && db[0].code == .E0020_Invalid_Import_Declaration)
}

@(test)
test_diff_error_handling_and_empty_format :: proc(t: ^testing.T) {
	env: Test_Env
	test_env_init(&env)
	defer test_env_check_leaks(t, &env)
	w_alloc := base.counting_allocator(&env.workspace_ca)
	s_alloc := base.counting_allocator(&env.scratch_ca)
	good := "export fn id(x: Int) -> Int\n    x\nend\n"
	bad := "export fn id(x: Int) -> Int\n    \"oops\"\nend\n"
	txt_bb, json_bb: base.Byte_Builder
	base.builder_init(&txt_bb, s_alloc)
	base.builder_init(&json_bb, s_alloc)
	defer base.builder_destroy(&txt_bb)
	defer base.builder_destroy(&json_bb)
	saved := trap_enter(&env)
	d_bad, ok_bad := diff_sources(good, bad, w_alloc, s_alloc)
	ok_t := format_authority_diff(nil, &txt_bb, false)
	ok_j := format_authority_diff(nil, &json_bb, true)
	trap_leave(saved)
	defer diff_list_destroy(d_bad, w_alloc)
	testing.expect(t, !ok_bad && len(d_bad) == 0)
	testing.expect(t, ok_t && ok_j)
	testing.expect_value(t, base.get_builder_string(&txt_bb), "no exported authority changes\n")
	testing.expect_value(t, base.get_builder_string(&json_bb), "[]")
}

@(test)
test_nested_exp_and_web_package_resolution :: proc(t: ^testing.T) {
	env: Test_Env
	test_env_init(&env)
	defer test_env_check_leaks(t, &env)
	p_alloc := base.counting_allocator(&env.persistent_ca)
	w_alloc := base.counting_allocator(&env.workspace_ca)
	s_alloc := base.counting_allocator(&env.scratch_ca)
	ws: Workspace
	testing.expect(t, workspace_init(&ws, p_alloc, w_alloc))
	defer workspace_destroy(&ws)

	testing.expect(t, workspace_set_source(
		&ws, "/repo/packages/exp_schema/mod.exp",
		"export fn schemaTag() -> Int\n    1\nend\n",
	))
	testing.expect(t, workspace_set_source(
		&ws, "/repo/packages/exp_runtime/bun.exp",
		"export fn bunTag() -> Int\n    2\nend\n",
	))
	testing.expect(t, workspace_set_source(
		&ws, "/repo/packages/exp_ui/behaviors/mod.exp",
		"export fn behaviorTag() -> Int\n    4\nend\n",
	))
	testing.expect(t, workspace_set_source(
		&ws, "/repo/packages/exp_ui/kit/dialog.exp",
		"export fn dialogTag() -> Int\n    8\nend\n",
	))
	testing.expect(t, workspace_set_source(
		&ws, "/repo/stdlib/web/dom.exp",
		"export fn domTag() -> Int\n    16\nend\n",
	))
	app_src := "import sch = \"exp/schema\"\n" +
		"import bun = \"exp/runtime/bun\"\n" +
		"import beh = \"exp/ui/behaviors\"\n" +
		"import dlg = \"exp/ui/kit/dialog\"\n" +
		"import dom = \"web/dom\"\n" +
		"export fn total() -> Int\n" +
		"    sch.schemaTag() + bun.bunTag() + beh.behaviorTag() + dlg.dialogTag() + dom.domTag()\n" +
		"end\n"
	testing.expect(t, workspace_set_source(&ws, "/repo/apps/web/app.exp", app_src))

	saved := trap_enter(&env)
	ok, _ := workspace_check_all(&ws, s_alloc)
	trap_leave(saved)
	testing.expect(t, ok)
	app_idx, found := find_workspace_module(&ws, "/repo/apps/web/app.exp")
	testing.expect(t, found)
	testing.expect_value(t, len(get_module_diagnostics(&ws, app_idx)), 0)
}
