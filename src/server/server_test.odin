package server

import "core:mem"
import "core:os"
import "core:strings"
import "core:testing"
import "exp:base"

@(private = "file")
Srv_Test_Env :: struct {
	persistent_ca: base.Counting_Allocator,
	workspace_ca:  base.Counting_Allocator,
	out_ca:        base.Counting_Allocator,
	trap:          base.Trap_Allocator,
	base_alloc:    mem.Allocator,
}

@(private = "file")
srv_test_env_init :: proc(env: ^Srv_Test_Env) {
	env^ = {}
	env.base_alloc = context.allocator
	base.counting_allocator_init(&env.persistent_ca, env.base_alloc)
	base.counting_allocator_init(&env.workspace_ca, env.base_alloc)
	base.counting_allocator_init(&env.out_ca, env.base_alloc)
}

@(private = "file")
srv_test_env_check_leaks :: proc(t: ^testing.T, env: ^Srv_Test_Env) {
	testing.expect_value(t, env.trap.attempt_count, u64(0))
	testing.expect_value(t, env.persistent_ca.live_bytes, u64(0))
	testing.expect_value(t, env.workspace_ca.live_bytes, u64(0))
	testing.expect_value(t, env.out_ca.live_bytes, u64(0))
}

@(private = "file")
build_json_rpc_msg :: proc(
	bb: ^base.Byte_Builder,
	method: string,
	params_json: string,
	id_opt: i64 = -1,
) -> string {
	base.reset(bb)
	_ = base.push_string(bb, "{\"jsonrpc\":\"2.0\"")
	if id_opt >= 0 {
		_ = base.push_string(bb, ",\"id\":")
		_ = base.push_i64(bb, id_opt)
	}
	_ = base.push_string(bb, ",\"method\":")
	_ = base.push_json_string(bb, method)
	if len(params_json) > 0 {
		_ = base.push_string(bb, ",\"params\":")
		_ = base.push_string(bb, params_json)
	}
	_ = base.push_byte(bb, '}')
	return base.get_builder_string(bb)
}

@(private = "file")
build_did_open_params :: proc(bb: ^base.Byte_Builder, uri: string, text: string) -> string {
	base.reset(bb)
	_ = base.push_string(bb, "{\"textDocument\":{\"uri\":")
	_ = base.push_json_string(bb, uri)
	_ = base.push_string(bb, ",\"languageId\":\"exp\",\"version\":1,\"text\":")
	_ = base.push_json_string(bb, text)
	_ = base.push_string(bb, "}}")
	return base.get_builder_string(bb)
}

@(private = "file")
build_did_change_params :: proc(
	bb: ^base.Byte_Builder,
	uri: string,
	version: u32,
	text: string,
) -> string {
	base.reset(bb)
	_ = base.push_string(bb, "{\"textDocument\":{\"uri\":")
	_ = base.push_json_string(bb, uri)
	_ = base.push_string(bb, ",\"version\":")
	_ = base.push_u64(bb, u64(version))
	_ = base.push_string(bb, "},\"contentChanges\":[{\"text\":")
	_ = base.push_json_string(bb, text)
	_ = base.push_string(bb, "}]}")
	return base.get_builder_string(bb)
}

@(private = "file")
build_pos_params :: proc(bb: ^base.Byte_Builder, uri: string, line: u32, ch: u32) -> string {
	base.reset(bb)
	_ = base.push_string(bb, "{\"textDocument\":{\"uri\":")
	_ = base.push_json_string(bb, uri)
	_ = base.push_string(bb, "},\"position\":{\"line\":")
	_ = base.push_u64(bb, u64(line))
	_ = base.push_string(bb, ",\"character\":")
	_ = base.push_u64(bb, u64(ch))
	_ = base.push_string(bb, "}}")
	return base.get_builder_string(bb)
}

@(test)
test_rpc_framing_utf16_and_errors :: proc(t: ^testing.T) {
	env: Srv_Test_Env
	srv_test_env_init(&env)
	defer srv_test_env_check_leaks(t, &env)
	alloc := base.counting_allocator(&env.out_ca)

	tmp_path := "/tmp/exp_server_rpc_framing_test.dat"
	defer _ = os.remove(tmp_path)

	wire: base.Byte_Builder
	base.builder_init(&wire, alloc)
	defer base.builder_destroy(&wire)
	m1 := `{"jsonrpc":"2.0","id":1,"method":"ping"}`
	m2 := `{"jsonrpc":"2.0","id":"two","method":"tools/list"}`
	testing.expect(t, rpc_frame_content_length(transmute([]u8)m1, &wire))
	testing.expect(t, base.push_string(&wire, m2))
	testing.expect(t, base.push_byte(&wire, '\n'))
	testing.expect(t, os.write_entire_file(tmp_path, base.get_bytes(&wire)) == nil)

	f, f_err := os.open(tmp_path)
	testing.expect(t, f_err == nil)
	defer _ = os.close(f)

	reader: Stdio_Reader
	stdio_reader_init(&reader, f)
	in_buf: base.Byte_Builder
	base.builder_init(&in_buf, alloc)
	defer base.builder_destroy(&in_buf)

	fr1, ok1 := stdio_read_message(&reader, &in_buf)
	testing.expect(t, ok1 && fr1 == .Content_Length && base.get_builder_string(&in_buf) == m1)
	fr2, ok2 := stdio_read_message(&reader, &in_buf)
	testing.expect(t, ok2 && fr2 == .Newline && base.get_builder_string(&in_buf) == m2)
	_, ok3 := stdio_read_message(&reader, &in_buf)
	testing.expect(t, !ok3)

	sample := "a = \"λ😀x\"\n"
	off := utf16_pos_to_byte_offset(sample, 0, 8)
	testing.expect_value(t, sample[off], byte('x'))
	line, _, u16_c := base.compute_line_col_utf16(sample, off)
	testing.expect_value(t, line, u32(1))
	testing.expect_value(t, u16_c - 1, u32(8))
}

@(private = "file")
lsp_sample_program :: proc() -> string {
	return "export effect Telemetry\n" +
		"    metric(val: Int) -> Int\n" +
		"end\n\n" +
		"export fn emitMetric(val: Int) -> Int ! {Telemetry}\n" +
		"    Telemetry.metric(val)\n" +
		"end\n\n" +
		"export fn doubleIt(x)\n" +
		"    x + x\n" +
		"end\n\n" +
		"export fn main() -> Int\n" +
		"    doubleIt(21)\n" +
		"end\n"
}

@(private = "file")
run_lsp_send :: proc(
	srv: ^Lsp_Server,
	env: ^Srv_Test_Env,
	msg: string,
	out: ^Rpc_Message_List,
) -> bool {
	rpc_message_list_reset(out)
	saved_a := context.allocator
	saved_t := context.temp_allocator
	context.allocator = base.trap_allocator(&env.trap)
	context.temp_allocator = base.trap_allocator(&env.trap)
	ok := lsp_handle_message(srv, msg, out)
	context.allocator = saved_a
	context.temp_allocator = saved_t
	return ok
}

@(private = "file")
verify_lsp_hover_def_comp_fmt :: proc(
	t: ^testing.T,
	srv: ^Lsp_Server,
	env: ^Srv_Test_Env,
	uri: string,
	msg_bb: ^base.Byte_Builder,
	p_bb: ^base.Byte_Builder,
	out: ^Rpc_Message_List,
) {
	hp := build_pos_params(p_bb, uri, 13, 6)
	m_h := build_json_rpc_msg(msg_bb, "textDocument/hover", hp, 2)
	testing.expect(t, run_lsp_send(srv, env, m_h, out))
	testing.expect_value(t, out.count, u32(1))
	testing.expect(t, strings.contains(out.items[0], "fn doubleIt : (a) -> a where a: Add"))

	hp2 := build_pos_params(p_bb, uri, 4, 12)
	m_h2 := build_json_rpc_msg(msg_bb, "textDocument/hover", hp2, 20)
	testing.expect(t, run_lsp_send(srv, env, m_h2, out))
	testing.expect_value(t, out.count, u32(1))
	testing.expect(t, strings.contains(out.items[0], "fn emitMetric : (Int) -> Int ! {Telemetry}"))

	dp := build_pos_params(p_bb, uri, 13, 6)
	m_d := build_json_rpc_msg(msg_bb, "textDocument/definition", dp, 3)
	testing.expect(t, run_lsp_send(srv, env, m_d, out))
	testing.expect_value(t, out.count, u32(1))
	testing.expect(t, strings.contains(out.items[0], uri))
	testing.expect(t, strings.contains(out.items[0], "\"line\":8"))

	cp := build_pos_params(p_bb, uri, 13, 8)
	m_c := build_json_rpc_msg(msg_bb, "textDocument/completion", cp, 4)
	testing.expect(t, run_lsp_send(srv, env, m_c, out))
	testing.expect_value(t, out.count, u32(1))
	testing.expect(t, strings.contains(out.items[0], "\"label\":\"doubleIt\""))

	cp_all := build_pos_params(p_bb, uri, 13, 0)
	m_ca := build_json_rpc_msg(msg_bb, "textDocument/completion", cp_all, 5)
	testing.expect(t, run_lsp_send(srv, env, m_ca, out))
	testing.expect(t, strings.contains(out.items[0], "\"label\":\"export\""))
	testing.expect(t, strings.contains(out.items[0], "\"label\":\"print\""))

	messy := "export fn add(a:Int,b:Int)->Int\na+b\nend\n"
	dc_m := build_did_change_params(p_bb, uri, 2, messy)
	m_dc := build_json_rpc_msg(msg_bb, "textDocument/didChange", dc_m)
	testing.expect(t, run_lsp_send(srv, env, m_dc, out))
	fp := "{\"textDocument\":{\"uri\":\"file:///tmp/demo.exp\"}}"
	m_fp := build_json_rpc_msg(msg_bb, "textDocument/formatting", fp, 6)
	testing.expect(t, run_lsp_send(srv, env, m_fp, out))
	testing.expect_value(t, out.count, u32(1))
	testing.expect(t, strings.contains(out.items[0], "export fn add(a: Int, b: Int) -> Int"))
}

@(test)
test_lsp_full_session_features :: proc(t: ^testing.T) {
	env: Srv_Test_Env
	srv_test_env_init(&env)
	defer srv_test_env_check_leaks(t, &env)
	p_alloc := base.counting_allocator(&env.persistent_ca)
	w_alloc := base.counting_allocator(&env.workspace_ca)
	o_alloc := base.counting_allocator(&env.out_ca)
	srv: Lsp_Server
	testing.expect(t, lsp_server_init(&srv, p_alloc, w_alloc))
	defer lsp_server_destroy(&srv)
	out: Rpc_Message_List
	rpc_message_list_init(&out, o_alloc)
	defer rpc_message_list_destroy(&out)
	msg_bb, p_bb: base.Byte_Builder
	base.builder_init(&msg_bb, o_alloc)
	base.builder_init(&p_bb, o_alloc)
	defer base.builder_destroy(&msg_bb)
	defer base.builder_destroy(&p_bb)

	m_init := build_json_rpc_msg(&msg_bb, "initialize", "{}", 1)
	testing.expect(t, run_lsp_send(&srv, &env, m_init, &out))
	testing.expect_value(t, out.count, u32(1))
	testing.expect(t, strings.contains(out.items[0], "\"hoverProvider\":true"))
	testing.expect(t, strings.contains(out.items[0], "\"codeActionProvider\":true"))

	m_inited := build_json_rpc_msg(&msg_bb, "initialized", "{}")
	testing.expect(t, run_lsp_send(&srv, &env, m_inited, &out))
	testing.expect_value(t, out.count, u32(0))

	uri := "file:///tmp/demo.exp"
	do_p := build_did_open_params(&p_bb, uri, lsp_sample_program())
	m_do := build_json_rpc_msg(&msg_bb, "textDocument/didOpen", do_p)
	testing.expect(t, run_lsp_send(&srv, &env, m_do, &out))
	testing.expect_value(t, out.count, u32(1))
	testing.expect(t, strings.contains(out.items[0], "textDocument/publishDiagnostics"))
	testing.expect(t, strings.contains(out.items[0], "\"diagnostics\":[]"))

	verify_lsp_hover_def_comp_fmt(t, &srv, &env, uri, &msg_bb, &p_bb, &out)

	unused_src := "export fn f() -> Int\n    unusedVal = 10\n    42\nend\n"
	dc_u := build_did_change_params(&p_bb, uri, 3, unused_src)
	m_dcu := build_json_rpc_msg(&msg_bb, "textDocument/didChange", dc_u)
	testing.expect(t, run_lsp_send(&srv, &env, m_dcu, &out))
	testing.expect(t, strings.contains(out.items[0], "\"code\":\"E0035\""))

	ca_p := "{\"textDocument\":{\"uri\":\"file:///tmp/demo.exp\"}}"
	m_ca1 := build_json_rpc_msg(&msg_bb, "textDocument/codeAction", ca_p, 7)
	testing.expect(t, run_lsp_send(&srv, &env, m_ca1, &out))
	testing.expect(t, strings.contains(out.items[0], "\"newText\":\"_\""))

	foreign_src := "export fn g() -> Unit\n    const x = 1;\n    console.log(x);\nend\n"
	dc_f := build_did_change_params(&p_bb, uri, 4, foreign_src)
	m_dcf := build_json_rpc_msg(&msg_bb, "textDocument/didChange", dc_f)
	testing.expect(t, run_lsp_send(&srv, &env, m_dcf, &out))
	m_ca2 := build_json_rpc_msg(&msg_bb, "textDocument/codeAction", ca_p, 8)
	testing.expect(t, run_lsp_send(&srv, &env, m_ca2, &out))
	testing.expect(t, strings.contains(out.items[0], "\"newText\":\"print\""))

	close_p := "{\"textDocument\":{\"uri\":\"file:///tmp/demo.exp\"}}"
	m_cl := build_json_rpc_msg(&msg_bb, "textDocument/didClose", close_p)
	testing.expect(t, run_lsp_send(&srv, &env, m_cl, &out))
	testing.expect(t, strings.contains(out.items[0], "\"diagnostics\":[]"))

	m_sd := build_json_rpc_msg(&msg_bb, "shutdown", "", 9)
	testing.expect(t, run_lsp_send(&srv, &env, m_sd, &out))
	testing.expect(t, strings.contains(out.items[0], "\"result\":null"))
	testing.expect(t, run_lsp_send(&srv, &env, build_json_rpc_msg(&msg_bb, "exit", ""), &out))
	testing.expect(t, srv.should_exit && srv.exit_code == 0)
}

@(private = "file")
build_lsp_small_src :: proc(bb: ^base.Byte_Builder, iter: u32) -> string {
	base.reset(bb)
	_ = base.push_string(bb, "export fn work(x: Int) -> Int\n    x + ")
	_ = base.push_u64(bb, u64(iter % 97))
	_ = base.push_string(bb, "\nend\n")
	return base.get_builder_string(bb)
}

@(private = "file")
build_lsp_peak_src :: proc(bb: ^base.Byte_Builder, iter: u32) -> string {
	base.reset(bb)
	for k := u32(0); k < 300; k += 1 {
		_ = base.push_string(bb, "fn h_")
		_ = base.push_u64(bb, u64(k))
		if k == 0 {
			_ = base.push_string(bb, "(x: Int) -> Int\n    x + ")
			_ = base.push_u64(bb, u64(iter))
			_ = base.push_string(bb, "\nend\n")
		} else {
			_ = base.push_string(bb, "(x: Int) -> Int\n    h_")
			_ = base.push_u64(bb, u64(k - 1))
			_ = base.push_string(bb, "(x) + 1\nend\n")
		}
	}
	_ = base.push_string(bb, "export fn work(x: Int) -> Int\n    h_299(x)\nend\n")
	return base.get_builder_string(bb)
}

@(test)
test_lsp_b12_200_edits_memory_stability :: proc(t: ^testing.T) {
	env: Srv_Test_Env
	srv_test_env_init(&env)
	defer srv_test_env_check_leaks(t, &env)
	p_alloc := base.counting_allocator(&env.persistent_ca)
	w_alloc := base.counting_allocator(&env.workspace_ca)
	o_alloc := base.counting_allocator(&env.out_ca)

	srv: Lsp_Server
	testing.expect(t, lsp_server_init(&srv, p_alloc, w_alloc))
	defer lsp_server_destroy(&srv)

	out: Rpc_Message_List
	rpc_message_list_init(&out, o_alloc)
	defer rpc_message_list_destroy(&out)
	src_bb, p_bb, msg_bb: base.Byte_Builder
	base.builder_init(&src_bb, o_alloc)
	base.builder_init(&p_bb, o_alloc)
	base.builder_init(&msg_bb, o_alloc)
	defer base.builder_destroy(&src_bb)
	defer base.builder_destroy(&p_bb)
	defer base.builder_destroy(&msg_bb)

	uri := "file:///tmp/b12_worker.exp"
	do_p := build_did_open_params(&p_bb, uri, build_lsp_small_src(&src_bb, 0))
	m_do := build_json_rpc_msg(&msg_bb, "textDocument/didOpen", do_p)
	testing.expect(t, run_lsp_send(&srv, &env, m_do, &out))
	baseline := lsp_memory_stats(&srv)
	peak_live: uint = 0
	for i := u32(1); i <= 200; i += 1 {
		src := build_lsp_peak_src(&src_bb, i) if (i >= 95 && i <= 105) else
			build_lsp_small_src(&src_bb, i)
		dc_p := build_did_change_params(&p_bb, uri, i + 1, src)
		m_dc := build_json_rpc_msg(&msg_bb, "textDocument/didChange", dc_p)
		testing.expect(t, run_lsp_send(&srv, &env, m_dc, &out))
		st := lsp_memory_stats(&srv)
		if st.total_live_bytes > peak_live {
			peak_live = st.total_live_bytes
		}
	}
	post := lsp_memory_stats(&srv)
	testing.expect(t, peak_live > baseline.total_live_bytes * 2)
	testing.expect_value(t, post.req.committed_bytes, uint(0))
	testing.expect_value(t, post.req_comp.committed_bytes, uint(0))
	testing.expect_value(t, post.req_scratch.committed_bytes, uint(0))
	testing.expect_value(t, post.ws.compilation.committed_bytes, uint(0))
	testing.expect_value(t, post.ws.pass_scratch.committed_bytes, uint(0))
	testing.expect(t, post.total_live_bytes * 100 <= baseline.total_live_bytes * 125)
	testing.expect(t, post.total_committed_bytes * 100 <= baseline.total_committed_bytes * 125)
}

@(test)
test_lsp_hover_struct_and_nominal_fields :: proc(t: ^testing.T) {
	env: Srv_Test_Env
	srv_test_env_init(&env)
	defer srv_test_env_check_leaks(t, &env)
	p_alloc := base.counting_allocator(&env.persistent_ca)
	w_alloc := base.counting_allocator(&env.workspace_ca)
	o_alloc := base.counting_allocator(&env.out_ca)
	srv: Lsp_Server
	testing.expect(t, lsp_server_init(&srv, p_alloc, w_alloc))
	defer lsp_server_destroy(&srv)
	out: Rpc_Message_List
	rpc_message_list_init(&out, o_alloc)
	defer rpc_message_list_destroy(&out)
	msg_bb, p_bb: base.Byte_Builder
	base.builder_init(&msg_bb, o_alloc)
	base.builder_init(&p_bb, o_alloc)
	defer base.builder_destroy(&msg_bb)
	defer base.builder_destroy(&p_bb)

	src := "struct Metric\n" +
		"    name: String\n" +
		"    value: Float\n" +
		"end\n" +
		"trait Printable\n" +
		"    fn format(self) -> String\n" +
		"end\n" +
		"fn Metric.format(m: Metric) -> String\n" +
		"    \"{m.name}={m.value:.2}\"\n" +
		"end\n"
	uri := "file:///tmp/metric_hover.exp"
	do_p := build_did_open_params(&p_bb, uri, src)
	m_do := build_json_rpc_msg(&msg_bb, "textDocument/didOpen", do_p)
	testing.expect(t, run_lsp_send(&srv, &env, m_do, &out))

	h_metric := build_pos_params(&p_bb, uri, 0, 8)
	m_hm := build_json_rpc_msg(&msg_bb, "textDocument/hover", h_metric, 1)
	testing.expect(t, run_lsp_send(&srv, &env, m_hm, &out))
	want_m := "struct Metric { name: String, value: Float }"
	testing.expect(t, out.count == 1 && strings.contains(out.items[0], want_m))

	h_name := build_pos_params(&p_bb, uri, 8, 9)
	m_hn := build_json_rpc_msg(&msg_bb, "textDocument/hover", h_name, 2)
	testing.expect(t, run_lsp_send(&srv, &env, m_hn, &out))
	testing.expect(t, out.count == 1 && strings.contains(out.items[0], "Metric.name : String"))

	h_val := build_pos_params(&p_bb, uri, 8, 18)
	m_hv := build_json_rpc_msg(&msg_bb, "textDocument/hover", h_val, 3)
	testing.expect(t, run_lsp_send(&srv, &env, m_hv, &out))
	testing.expect(t, out.count == 1 && strings.contains(out.items[0], "Metric.value : Float"))

	h_trait := build_pos_params(&p_bb, uri, 4, 8)
	m_ht := build_json_rpc_msg(&msg_bb, "textDocument/hover", h_trait, 4)
	testing.expect(t, run_lsp_send(&srv, &env, m_ht, &out))
	testing.expect(t, out.count == 1 && strings.contains(out.items[0], "trait Printable"))
}

@(private = "file")
run_mcp_send :: proc(
	srv: ^Mcp_Server,
	env: ^Srv_Test_Env,
	msg: string,
	out: ^base.Byte_Builder,
) -> bool {
	saved_a := context.allocator
	saved_t := context.temp_allocator
	context.allocator = base.trap_allocator(&env.trap)
	context.temp_allocator = base.trap_allocator(&env.trap)
	has_reply := mcp_handle_message(srv, msg, out)
	context.allocator = saved_a
	context.temp_allocator = saved_t
	return has_reply
}

@(private = "file")
build_mcp_call :: proc(
	bb: ^base.Byte_Builder,
	id: i64,
	tool_name: string,
	args_json: string,
) -> string {
	base.reset(bb)
	_ = base.push_string(bb, "{\"jsonrpc\":\"2.0\",\"id\":")
	_ = base.push_i64(bb, id)
	_ = base.push_string(bb, ",\"method\":\"tools/call\",\"params\":{\"name\":")
	_ = base.push_json_string(bb, tool_name)
	_ = base.push_string(bb, ",\"arguments\":")
	_ = base.push_string(bb, args_json)
	_ = base.push_string(bb, "}}")
	return base.get_builder_string(bb)
}

@(private = "file")
verify_mcp_check_sig_diff :: proc(
	t: ^testing.T,
	srv: ^Mcp_Server,
	env: ^Srv_Test_Env,
	req_bb: ^base.Byte_Builder,
	out_bb: ^base.Byte_Builder,
) {
	chk_args := `{"source":"export fn f() -> Int\n    x = 1\n    2\nend\n"}`
	c1 := build_mcp_call(req_bb, 10, "exp_check", chk_args)
	testing.expect(t, run_mcp_send(srv, env, c1, out_bb))
	testing.expect(t, strings.contains(base.get_builder_string(out_bb), "E0035"))
	testing.expect(t, strings.contains(base.get_builder_string(out_bb), "edits"))

	c2 := build_mcp_call(req_bb, 11, "exp_sig", `{"source":"export fn id(x)\n    x\nend\n"}`)
	testing.expect(t, run_mcp_send(srv, env, c2, out_bb))
	testing.expect(t, strings.contains(base.get_builder_string(out_bb), "fn id : (a) -> a"))

	diff_args := `{"old_source":"export fn run() -> Int\n    1\nend\n",` +
		`"new_source":"export fn run() -> Int ! {Async}\n    Async.yield()\n    1\nend\n"}`
	c3 := build_mcp_call(req_bb, 12, "exp_diff", diff_args)
	testing.expect(t, run_mcp_send(srv, env, c3, out_bb))
	testing.expect(t, strings.contains(base.get_builder_string(out_bb), "+ effect"))
	testing.expect(t, strings.contains(base.get_builder_string(out_bb), "Async"))
}

@(private = "file")
verify_mcp_fmt_fix_test_explain :: proc(
	t: ^testing.T,
	srv: ^Mcp_Server,
	env: ^Srv_Test_Env,
	req_bb: ^base.Byte_Builder,
	out_bb: ^base.Byte_Builder,
) {
	fmt_args := `{"source":"export fn add(a:Int,b:Int)->Int\na+b\nend\n"}`
	c4 := build_mcp_call(req_bb, 13, "exp_fmt", fmt_args)
	testing.expect(t, run_mcp_send(srv, env, c4, out_bb))
	fmt_reply := base.get_builder_string(out_bb)
	testing.expect(t, strings.contains(fmt_reply, "export fn add(a: Int, b: Int) -> Int"))

	c5 := build_mcp_call(
		req_bb, 14, "exp_fix",
		`{"source":"export fn main()\n    const x = 1;\n    console.log(x);\nend\n"}`,
	)
	testing.expect(t, run_mcp_send(srv, env, c5, out_bb))
	testing.expect(t, strings.contains(base.get_builder_string(out_bb), "print(x)"))
	testing.expect(t, !strings.contains(base.get_builder_string(out_bb), "console.log"))

	test_args := `{"source":"test(\"math\") do\n    assertEq(2 + 3, 5)\nend\n` +
		`test(\"vclock\") do\n    r = Async.timeout(50.ms(), =>\n` +
		`        Async.sleep(1000.ms())\n        1\n    )\n    assertEq(r, None)\nend\n"}`
	c6 := build_mcp_call(req_bb, 15, "exp_test", test_args)
	testing.expect(t, run_mcp_send(srv, env, c6, out_bb))
	t_reply := base.get_builder_string(out_bb)
	testing.expect(t, strings.contains(t_reply, "PASS math"))
	testing.expect(t, strings.contains(t_reply, "PASS vclock"))
	testing.expect(t, strings.contains(t_reply, "2 passed, 0 failed (2 total)"))
	testing.expect(t, strings.contains(t_reply, "\"isError\":false"))

	c7 := build_mcp_call(req_bb, 16, "exp_explain", `{"code":"E0046"}`)
	testing.expect(t, run_mcp_send(srv, env, c7, out_bb))
	testing.expect(t, strings.contains(base.get_builder_string(out_bb), "E0046:"))
	testing.expect(t, strings.contains(base.get_builder_string(out_bb), "effect"))
}

@(test)
test_mcp_full_session_all_tools :: proc(t: ^testing.T) {
	env: Srv_Test_Env
	srv_test_env_init(&env)
	defer srv_test_env_check_leaks(t, &env)
	o_alloc := base.counting_allocator(&env.out_ca)

	srv: Mcp_Server
	testing.expect(t, mcp_server_init(&srv))
	defer mcp_server_destroy(&srv)

	req_bb, out_bb: base.Byte_Builder
	base.builder_init(&req_bb, o_alloc)
	base.builder_init(&out_bb, o_alloc)
	defer base.builder_destroy(&req_bb)
	defer base.builder_destroy(&out_bb)

	init_m := build_json_rpc_msg(&req_bb, "initialize", "{}", 1)
	testing.expect(t, run_mcp_send(&srv, &env, init_m, &out_bb))
	testing.expect(t, strings.contains(base.get_builder_string(&out_bb), "exp-mcp"))

	notif_m := build_json_rpc_msg(&req_bb, "notifications/initialized", "{}")
	testing.expect(t, !run_mcp_send(&srv, &env, notif_m, &out_bb))

	list_m := build_json_rpc_msg(&req_bb, "tools/list", "{}", 2)
	testing.expect(t, run_mcp_send(&srv, &env, list_m, &out_bb))
	list_s := base.get_builder_string(&out_bb)
	for tname in ([7]string{
		"exp_check", "exp_sig", "exp_diff", "exp_fmt", "exp_fix", "exp_test", "exp_explain",
	}) {
		testing.expect(t, strings.contains(list_s, tname))
	}

	verify_mcp_check_sig_diff(t, &srv, &env, &req_bb, &out_bb)
	verify_mcp_fmt_fix_test_explain(t, &srv, &env, &req_bb, &out_bb)

	testing.expect_value(t, base.virtual_arena_stats(&srv.req_arena).committed_bytes, uint(0))
	testing.expect_value(t, base.virtual_arena_stats(&srv.comp_arena).committed_bytes, uint(0))
	testing.expect_value(t, base.virtual_arena_stats(&srv.scratch_arena).committed_bytes, uint(0))
	testing.expect_value(t, base.virtual_arena_stats(&srv.eval_arena).committed_bytes, uint(0))
}

@(private = "file")
Mock_Macro_Cb_State :: struct {
	calls: u32,
}

@(private = "file")
mock_macro_diag_cb :: proc(
	ud: rawptr,
	path: string,
	source: string,
	out_diags: ^base.Diag_List,
	alloc: mem.Allocator,
) {
	_ = path
	st := (^Mock_Macro_Cb_State)(ud)
	st.calls += 1
	idx := strings.index(source, "bad_val")
	if idx < 0 {
		return
	}
	sp := base.make_byte_span(u32(idx), u32(idx + len("bad_val")))
	edits, ok := srv_alloc_zero_slice(alloc, base.Text_Edit, 1)
	if !ok {
		return
	}
	edits[0] = base.Text_Edit{span = sp, replacement = "good_val"}
	_ = base.push_diag(out_diags, base.Diagnostic{
		code       = .E0078_Macro_Diagnostic,
		severity   = .Error,
		span       = sp,
		message    = "value violates schema range",
		macro_code = "schema/range",
		edits      = edits,
	})
}

@(test)
test_lsp_and_mcp_live_macro_diagnostics_and_quick_fixes :: proc(t: ^testing.T) {
	env: Srv_Test_Env
	srv_test_env_init(&env)
	defer srv_test_env_check_leaks(t, &env)
	p_alloc := base.counting_allocator(&env.persistent_ca)
	w_alloc := base.counting_allocator(&env.workspace_ca)
	o_alloc := base.counting_allocator(&env.out_ca)

	srv: Lsp_Server
	testing.expect(t, lsp_server_init(&srv, p_alloc, w_alloc))
	defer lsp_server_destroy(&srv)
	cb_st := Mock_Macro_Cb_State{}
	lsp_server_set_macro_callback(&srv, mock_macro_diag_cb, &cb_st)

	p_bb, req_bb: base.Byte_Builder
	base.builder_init(&p_bb, o_alloc)
	base.builder_init(&req_bb, o_alloc)
	defer base.builder_destroy(&p_bb)
	defer base.builder_destroy(&req_bb)
	msgs: Rpc_Message_List
	rpc_message_list_init(&msgs, o_alloc)
	defer rpc_message_list_destroy(&msgs)

	bad_src := "export fn f() -> String\n    \"bad_val\"\nend\n"
	open_p := build_did_open_params(&p_bb, "file:///app.exp", bad_src)
	open_m := build_json_rpc_msg(&req_bb, "textDocument/didOpen", open_p)
	testing.expect(t, run_lsp_send(&srv, &env, open_m, &msgs))
	testing.expect_value(t, cb_st.calls, u32(1))
	found_pub := false
	for m in rpc_message_list_slice(&msgs) {
		if strings.contains(m, "publishDiagnostics") &&
			strings.contains(m, "schema/range") &&
			strings.contains(m, "value violates schema range") {
			found_pub = true
		}
	}
	testing.expect(t, found_pub)

	ca_p := `{"textDocument":{"uri":"file:///app.exp"},` +
		`"range":{"start":{"line":1,"character":0},"end":{"line":1,"character":12}}}`
	ca_m := build_json_rpc_msg(&req_bb, "textDocument/codeAction", ca_p, 20)
	testing.expect(t, run_lsp_send(&srv, &env, ca_m, &msgs))
	testing.expect_value(t, cb_st.calls, u32(1))
	ca_reply := rpc_message_list_slice(&msgs)[0]
	testing.expect(t, strings.contains(ca_reply, "good_val"))

	good_src := "export fn f() -> String\n    \"good_val\"\nend\n"
	chg_p := build_did_change_params(&p_bb, "file:///app.exp", 2, good_src)
	chg_m := build_json_rpc_msg(&req_bb, "textDocument/didChange", chg_p)
	testing.expect(t, run_lsp_send(&srv, &env, chg_m, &msgs))
	testing.expect_value(t, cb_st.calls, u32(2))
	testing.expect(t, !strings.contains(rpc_message_list_slice(&msgs)[0], "schema/range"))

	msrv: Mcp_Server
	testing.expect(t, mcp_server_init(&msrv))
	defer mcp_server_destroy(&msrv)
	mcp_server_set_macro_callback(&msrv, mock_macro_diag_cb, &cb_st)
	out_bb: base.Byte_Builder
	base.builder_init(&out_bb, o_alloc)
	defer base.builder_destroy(&out_bb)
	chk := build_mcp_call(
		&req_bb, 30, "exp_check",
		`{"source":"export fn f() -> String\n    \"bad_val\"\nend\n"}`,
	)
	testing.expect(t, run_mcp_send(&msrv, &env, chk, &out_bb))
	mrep := base.get_builder_string(&out_bb)
	testing.expect(t, strings.contains(mrep, "schema/range"))
	testing.expect(t, strings.contains(mrep, "good_val"))
}
