package server

import "core:encoding/json"
import "core:mem"
import "core:os"
import "exp:ast"
import "exp:base"
import "exp:core_ir"
import exp_fmt "exp:fmt"
import "exp:incremental"
import "exp:lexer"
import "exp:parser"
import "exp:sema"
import "exp:t0"

MCP_REQ_ARENA_RESERVE     :: uint(8 * 1024 * 1024)
MCP_COMP_ARENA_RESERVE    :: uint(32 * 1024 * 1024)
MCP_SCRATCH_ARENA_RESERVE :: uint(16 * 1024 * 1024)
MCP_EVAL_ARENA_RESERVE    :: uint(32 * 1024 * 1024)
MCP_IO_ARENA_RESERVE      :: uint(16 * 1024 * 1024)

Mcp_Server :: struct {
	req_arena:     base.Virtual_Arena,
	comp_arena:    base.Virtual_Arena,
	scratch_arena: base.Virtual_Arena,
	eval_arena:    base.Virtual_Arena,
	macro_diag_cb: Macro_Diag_Callback,
	macro_diag_ud: rawptr,
	initialized:   bool,
	shutdown_seen: bool,
	should_exit:   bool,
	exit_code:     int,
	ready:         bool,
}

@(private = "file")
Single_Check_Env :: struct {
	source:     string,
	ast_mod:    ast.Ast_Module,
	has_ast:    bool,
	local_intr: lexer.Local_Interner,
	str_buf:    base.Byte_Builder,
	interner:   base.String_Interner,
	diags:      base.Diag_List,
	s:          sema.Sema,
	has_sema:   bool,
}

mcp_server_init :: proc(srv: ^Mcp_Server) -> bool {
	assert(srv != nil)
	srv^ = {}
	if base.virtual_arena_init(&srv.req_arena, MCP_REQ_ARENA_RESERVE) != nil {
		return false
	}
	if base.virtual_arena_init(&srv.comp_arena, MCP_COMP_ARENA_RESERVE) != nil {
		base.virtual_arena_destroy(&srv.req_arena)
		return false
	}
	if base.virtual_arena_init(&srv.scratch_arena, MCP_SCRATCH_ARENA_RESERVE) != nil {
		base.virtual_arena_destroy(&srv.comp_arena)
		base.virtual_arena_destroy(&srv.req_arena)
		return false
	}
	if base.virtual_arena_init(&srv.eval_arena, MCP_EVAL_ARENA_RESERVE) != nil {
		base.virtual_arena_destroy(&srv.scratch_arena)
		base.virtual_arena_destroy(&srv.comp_arena)
		base.virtual_arena_destroy(&srv.req_arena)
		return false
	}
	srv.ready = true
	return true
}

mcp_server_set_macro_callback :: proc(
	srv: ^Mcp_Server,
	cb: Macro_Diag_Callback,
	ud: rawptr,
) {
	assert(srv != nil)
	srv.macro_diag_cb = cb
	srv.macro_diag_ud = ud
}

mcp_server_destroy :: proc(srv: ^Mcp_Server) {
	assert(srv != nil)
	if !srv.ready {
		return
	}
	base.virtual_arena_destroy(&srv.eval_arena)
	base.virtual_arena_destroy(&srv.scratch_arena)
	base.virtual_arena_destroy(&srv.comp_arena)
	base.virtual_arena_destroy(&srv.req_arena)
	srv^ = {}
}

@(private = "file")
single_check_destroy :: proc(env: ^Single_Check_Env) {
	if env.has_ast {
		ast.ast_module_destroy(&env.ast_mod)
		env.has_ast = false
	}
}

@(private = "file")
run_single_check :: proc(
	env: ^Single_Check_Env,
	source: string,
	comp: mem.Allocator,
	scratch: mem.Allocator,
) -> bool {
	env^ = Single_Check_Env{source = source}
	base.diag_list_init(&env.diags, comp)
	src_len, len_ok := base.int_to_u32(len(source))
	if !len_ok {
		_ = base.push_diag(&env.diags, base.Diagnostic{
			code     = .E0023_Max_Source_Size_Exceeded,
			severity = .Error,
			message  = "source exceeds maximum supported size",
		})
		return false
	}
	if ast.ast_module_init(&env.ast_mod, src_len, false, false) != nil {
		return false
	}
	env.has_ast = true
	lexer.local_interner_init(&env.local_intr, comp)
	base.builder_init(&env.str_buf, comp)
	base.interner_init(&env.interner, comp)
	parse_ok := parser.parse_module(
		source, &env.ast_mod, &env.local_intr, &env.str_buf, &env.diags, nil, scratch, false,
	)
	if !parse_ok || base.has_errors(&env.diags) {
		return false
	}
	if !sema.sema_init(
		&env.s, &env.ast_mod, source, &env.local_intr, &env.interner, &env.diags, nil,
		comp, scratch, base.Module_Id(1), "mcp_mod", nil,
	) {
		return false
	}
	env.has_sema = true
	return sema.check_module(&env.s) && !base.has_errors(&env.diags)
}

@(private = "file")
collect_unused_var_extra_edits :: proc(
	source: string,
	comp: mem.Allocator,
	scratch: mem.Allocator,
) -> []base.Text_Edit {
	env: Single_Check_Env
	_ = run_single_check(&env, source, comp, scratch)
	defer single_check_destroy(&env)
	if env.diags.count == 0 {
		return nil
	}
	_ = exp_fmt.collect_foreign_idiom_edits(source, &env.diags, scratch)
	total: u32 = 0
	for dg in base.get_diagnostics(&env.diags) {
		if dg.code == .E0035_Unused_Variable {
			total += u32(len(dg.edits))
		}
	}
	if total == 0 {
		return nil
	}
	out, ok := srv_alloc_zero_slice(scratch, base.Text_Edit, total)
	if !ok {
		return nil
	}
	pos: u32 = 0
	for dg in base.get_diagnostics(&env.diags) {
		if dg.code != .E0035_Unused_Variable {
			continue
		}
		for ed in dg.edits {
			out[pos] = ed
			pos += 1
		}
	}
	return out[:pos]
}

fix_source_with_sema :: proc(
	source: string,
	out_alloc: mem.Allocator,
	comp: mem.Allocator,
	scratch: mem.Allocator,
) -> (fixed: string, changed: bool, ok: bool) {
	assert(out_alloc.procedure != nil)
	assert(comp.procedure != nil)
	assert(scratch.procedure != nil)
	extra1 := collect_unused_var_extra_edits(source, comp, scratch)
	pass1, ch1, ok1 := exp_fmt.fix_source(source, extra1, comp, scratch)
	if !ok1 {
		return "", false, false
	}
	final_src := pass1
	if ch1 {
		extra2 := collect_unused_var_extra_edits(pass1, comp, scratch)
		if len(extra2) > 0 {
			pass2, _, ok2 := exp_fmt.fix_source(pass1, extra2, comp, scratch)
			if ok2 {
				final_src = pass2
			}
		}
	}
	cloned, c_ok := srv_clone_str(out_alloc, final_src)
	if !c_ok {
		return "", false, false
	}
	return cloned, cloned != source, true
}

@(private = "file")
read_tool_source_arg :: proc(
	args: json.Object,
	comp: mem.Allocator,
) -> (source: string, label: string, ok: bool) {
	if src, has_src := json_obj_str(args, "source"); has_src {
		p, has_p := json_obj_str(args, "path")
		return src, p if has_p else "<memory>", true
	}
	if path, has_p := json_obj_str(args, "path"); has_p && len(path) > 0 {
		raw, err := os.read_entire_file(path, comp)
		if err != nil {
			return "", path, false
		}
		return string(raw), path, true
	}
	return "", "", false
}

@(private = "file")
write_mcp_tool_result :: proc(
	out: ^base.Byte_Builder,
	id: Rpc_Id,
	text: string,
	is_error: bool,
	scratch: mem.Allocator,
) -> bool {
	res_bb: base.Byte_Builder
	base.builder_init(&res_bb, scratch)
	ok := base.push_string(&res_bb, "{\"content\":[{\"type\":\"text\",\"text\":")
	ok = ok && base.push_json_string(&res_bb, text)
	ok = ok && base.push_string(&res_bb, "}],\"isError\":")
	ok = ok && base.push_string(&res_bb, "true" if is_error else "false")
	ok = ok && base.push_byte(&res_bb, '}')
	return ok && rpc_write_result(out, id, base.get_builder_string(&res_bb))
}

@(private = "file")
mcp_tool_check :: proc(
	srv: ^Mcp_Server,
	id: Rpc_Id,
	args: json.Object,
	out: ^base.Byte_Builder,
) -> bool {
	comp := base.virtual_arena_allocator(&srv.comp_arena)
	scratch := base.virtual_arena_allocator(&srv.scratch_arena)
	src, label, ok_s := read_tool_source_arg(args, comp)
	if !ok_s {
		return write_mcp_tool_result(out, id, "missing 'source' or readable 'path'", true, scratch)
	}
	env: Single_Check_Env
	check_ok := run_single_check(&env, src, comp, scratch)
	defer single_check_destroy(&env)
	_ = exp_fmt.collect_foreign_idiom_edits(src, &env.diags, comp)
	if srv.macro_diag_cb != nil {
		m_diags: base.Diag_List
		base.diag_list_init(&m_diags, comp)
		srv.macro_diag_cb(srv.macro_diag_ud, label, src, &m_diags, comp)
		for dg in base.get_diagnostics(&m_diags) {
			push_diag_dedup(&env.diags, dg)
		}
	}
	jb: base.Byte_Builder
	base.builder_init(&jb, scratch)
	_ = base.push_string(&jb, "{\"ok\":")
	_ = base.push_string(&jb, "true" if (check_ok && env.diags.error_count == 0) else "false")
	_ = base.push_string(&jb, ",\"error_count\":")
	_ = base.push_u64(&jb, u64(env.diags.error_count))
	_ = base.push_string(&jb, ",\"diagnostics\":[")
	for dg, i in base.get_diagnostics(&env.diags) {
		if i > 0 {
			_ = base.push_byte(&jb, ',')
		}
		_ = base.format_diag_json(&jb, dg, src, label)
	}
	_ = base.push_string(&jb, "]}")
	return write_mcp_tool_result(out, id, base.get_builder_string(&jb), false, scratch)
}

@(private = "file")
mcp_tool_sig :: proc(
	srv: ^Mcp_Server,
	id: Rpc_Id,
	args: json.Object,
	out: ^base.Byte_Builder,
) -> bool {
	comp := base.virtual_arena_allocator(&srv.comp_arena)
	scratch := base.virtual_arena_allocator(&srv.scratch_arena)
	src, _, ok_s := read_tool_source_arg(args, comp)
	if !ok_s {
		return write_mcp_tool_result(out, id, "missing 'source' or readable 'path'", true, scratch)
	}
	env: Single_Check_Env
	check_ok := run_single_check(&env, src, comp, scratch)
	defer single_check_destroy(&env)
	if !check_ok || !env.has_sema {
		return write_mcp_tool_result(
			out, id, "typecheck failed; run exp_check for details", true, scratch,
		)
	}
	bb: base.Byte_Builder
	base.builder_init(&bb, scratch)
	for i := u32(1); i < env.s.fn_defs.count; i += 1 {
		fd := env.s.fn_defs.items[i]
		if fd.is_imported || fd.is_synth_default {
			continue
		}
		if sema.format_fn_signature(&env.s, fd.id, &bb) {
			_ = base.push_byte(&bb, '\n')
		}
	}
	return write_mcp_tool_result(out, id, base.get_builder_string(&bb), false, scratch)
}

@(private = "file")
mcp_tool_diff :: proc(
	srv: ^Mcp_Server,
	id: Rpc_Id,
	args: json.Object,
	out: ^base.Byte_Builder,
) -> bool {
	comp := base.virtual_arena_allocator(&srv.comp_arena)
	scratch := base.virtual_arena_allocator(&srv.scratch_arena)
	old_src, ok_o := json_obj_str(args, "old_source")
	new_src, ok_n := json_obj_str(args, "new_source")
	if !(ok_o && ok_n) {
		return write_mcp_tool_result(
			out, id, "exp_diff requires 'old_source' and 'new_source'", true, scratch,
		)
	}
	json_mode, _ := json_obj_bool(args, "json")
	diffs, ok_d := incremental.diff_sources(old_src, new_src, comp, scratch)
	if !ok_d {
		return write_mcp_tool_result(out, id, "failed to check old_source or new_source", true, scratch)
	}
	bb: base.Byte_Builder
	base.builder_init(&bb, scratch)
	_ = incremental.format_authority_diff(diffs, &bb, json_mode)
	return write_mcp_tool_result(out, id, base.get_builder_string(&bb), false, scratch)
}

@(private = "file")
mcp_tool_fmt :: proc(
	srv: ^Mcp_Server,
	id: Rpc_Id,
	args: json.Object,
	out: ^base.Byte_Builder,
) -> bool {
	comp := base.virtual_arena_allocator(&srv.comp_arena)
	scratch := base.virtual_arena_allocator(&srv.scratch_arena)
	src, _, ok_s := read_tool_source_arg(args, comp)
	if !ok_s {
		return write_mcp_tool_result(out, id, "missing 'source' or readable 'path'", true, scratch)
	}
	formatted, fmt_ok := exp_fmt.format_source(src, comp, scratch)
	if !fmt_ok {
		return write_mcp_tool_result(out, id, "cannot format source with syntax errors", true, scratch)
	}
	return write_mcp_tool_result(out, id, formatted, false, scratch)
}

@(private = "file")
mcp_tool_fix :: proc(
	srv: ^Mcp_Server,
	id: Rpc_Id,
	args: json.Object,
	out: ^base.Byte_Builder,
) -> bool {
	comp := base.virtual_arena_allocator(&srv.comp_arena)
	scratch := base.virtual_arena_allocator(&srv.scratch_arena)
	src, _, ok_s := read_tool_source_arg(args, comp)
	if !ok_s {
		return write_mcp_tool_result(out, id, "missing 'source' or readable 'path'", true, scratch)
	}
	fixed, _, ok_f := fix_source_with_sema(src, comp, comp, scratch)
	if !ok_f {
		return write_mcp_tool_result(
			out, id, "cannot fix source with unrecoverable syntax errors", true, scratch,
		)
	}
	return write_mcp_tool_result(out, id, fixed, false, scratch)
}

@(private = "file")
format_t0_failure_line :: proc(
	mod: ^core_ir.Core_Module,
	t_res: t0.T0_Result,
	out: ^base.Byte_Builder,
) {
	switch t_res.outcome {
	case .Ok:
	case .Defect:
		_ = base.push_string(out, "  DEFECT(")
		_ = base.push_string(out, core_ir.DEFECT_KIND_NAMES[t_res.defect_kind])
		_ = base.push_string(out, "): ")
		_ = base.push_string(out, t_res.defect_msg)
		_ = base.push_byte(out, '\n')
	case .Fuel_Exhausted:
		_ = base.push_string(out, "  DEFECT(fuel_exhausted)\n")
	case .Stack_Overflow:
		_ = base.push_string(out, "  DEFECT(stack_overflow)\n")
	case .Fail:
		_ = base.push_string(out, "  FAIL: ")
		_ = t0.write_val_show(mod, t_res.error_val, out)
		_ = base.push_byte(out, '\n')
	}
}

@(private = "file")
mcp_tool_test :: proc(
	srv: ^Mcp_Server,
	id: Rpc_Id,
	args: json.Object,
	out: ^base.Byte_Builder,
) -> bool {
	comp := base.virtual_arena_allocator(&srv.comp_arena)
	scratch := base.virtual_arena_allocator(&srv.scratch_arena)
	eval_alloc := base.virtual_arena_allocator(&srv.eval_arena)
	src, _, ok_s := read_tool_source_arg(args, comp)
	if !ok_s {
		return write_mcp_tool_result(out, id, "missing 'source' or readable 'path'", true, scratch)
	}
	env: Single_Check_Env
	check_ok := run_single_check(&env, src, comp, scratch)
	defer single_check_destroy(&env)
	if !check_ok || !env.has_sema {
		return write_mcp_tool_result(
			out, id, "typecheck failed; run exp_check for details", true, scratch,
		)
	}
	cb: core_ir.Core_Builder
	mod_name, _ := base.intern_string(&env.interner, "mcp_test")
	if !core_ir.builder_init(&cb, comp, &env.interner, base.Module_Id(1), mod_name, nil) {
		return write_mcp_tool_result(out, id, "failed to initialize Core IR builder", true, scratch)
	}
	cmod, vres, l_ok := sema.lower_to_core_ir(&env.s, &cb, scratch)
	if !l_ok || !vres.ok {
		return write_mcp_tool_result(out, id, "Core IR lowering failed", true, scratch)
	}
	rep: base.Byte_Builder
	base.builder_init(&rep, comp)
	passed, failed: u32 = 0, 0
	for td in cmod.tests {
		base.virtual_arena_reset(&srv.eval_arena)
		base.virtual_arena_reset(&srv.scratch_arena)
		t_out: base.Byte_Builder
		base.builder_init(&t_out, eval_alloc)
		t_res := t0.t0_eval_module(&cmod, td.fn_id, eval_alloc, &t_out, scratch)
		tname := base.get_interned_string(&env.interner, td.name)
		if t_res.outcome == .Ok {
			passed += 1
			_ = base.push_string(&rep, "PASS ")
			_ = base.push_string(&rep, tname)
			_ = base.push_byte(&rep, '\n')
		} else {
			failed += 1
			_ = base.push_string(&rep, "FAIL ")
			_ = base.push_string(&rep, tname)
			_ = base.push_byte(&rep, '\n')
			format_t0_failure_line(&cmod, t_res, &rep)
		}
	}
	_ = base.push_u64(&rep, u64(passed))
	_ = base.push_string(&rep, " passed, ")
	_ = base.push_u64(&rep, u64(failed))
	_ = base.push_string(&rep, " failed (")
	_ = base.push_u64(&rep, u64(passed + failed))
	_ = base.push_string(&rep, " total)\n")
	return write_mcp_tool_result(out, id, base.get_builder_string(&rep), failed > 0, scratch)
}

@(private = "file")
mcp_tool_explain :: proc(
	srv: ^Mcp_Server,
	id: Rpc_Id,
	args: json.Object,
	out: ^base.Byte_Builder,
) -> bool {
	scratch := base.virtual_arena_allocator(&srv.scratch_arena)
	code_str, ok_c := json_obj_str(args, "code")
	if !ok_c || len(code_str) == 0 {
		return write_mcp_tool_result(out, id, "exp_explain requires 'code'", true, scratch)
	}
	code, found := find_diag_code_by_string(code_str)
	if !found {
		bb: base.Byte_Builder
		base.builder_init(&bb, scratch)
		_ = base.push_string(&bb, "unknown diagnostic code: ")
		_ = base.push_string(&bb, code_str)
		return write_mcp_tool_result(out, id, base.get_builder_string(&bb), true, scratch)
	}
	bb: base.Byte_Builder
	base.builder_init(&bb, scratch)
	_ = base.push_string(&bb, base.get_diag_code_string(code))
	_ = base.push_string(&bb, ": ")
	_ = base.push_string(&bb, get_diag_explanation(code))
	return write_mcp_tool_result(out, id, base.get_builder_string(&bb), false, scratch)
}

@(private = "file")
handle_mcp_tools_list :: proc(id: Rpc_Id, out: ^base.Byte_Builder) -> bool {
	src_schema :: `{"type":"object","properties":{"source":{"type":"string"},` +
		`"path":{"type":"string"}}}`
	diff_schema :: `{"type":"object","properties":{"old_source":{"type":"string"},` +
		`"new_source":{"type":"string"},"json":{"type":"boolean"}},` +
		`"required":["old_source","new_source"]}`
	exp_schema :: `{"type":"object","properties":{"code":{"type":"string"}},` +
		`"required":["code"]}`
	res := `{"tools":[` +
		`{"name":"exp_check","description":"Typecheck Exp source and return diagnostics",` +
		`"inputSchema":` + src_schema + `},` +
		`{"name":"exp_sig","description":"Return inferred Exp function signatures",` +
		`"inputSchema":` + src_schema + `},` +
		`{"name":"exp_diff","description":"Diff exported signatures, effects, and errors",` +
		`"inputSchema":` + diff_schema + `},` +
		`{"name":"exp_fmt","description":"Return canonically formatted Exp source",` +
		`"inputSchema":` + src_schema + `},` +
		`{"name":"exp_fix","description":"Apply safe machine fixes and format Exp source",` +
		`"inputSchema":` + src_schema + `},` +
		`{"name":"exp_test","description":"Run Exp test(...) blocks with virtual clock",` +
		`"inputSchema":` + src_schema + `},` +
		`{"name":"exp_explain","description":"Explain an Exp diagnostic code",` +
		`"inputSchema":` + exp_schema + `}]}`
	return rpc_write_result(out, id, res)
}

@(private = "file")
handle_mcp_tools_call :: proc(srv: ^Mcp_Server, req: Rpc_Request, out: ^base.Byte_Builder) -> bool {
	params, ok_p := req.params.(json.Object)
	if !ok_p {
		return rpc_write_error(out, req.id, RPC_ERR_INVALID_PARAMS, "invalid tools/call params")
	}
	name, ok_n := json_obj_str(params, "name")
	if !ok_n {
		return rpc_write_error(out, req.id, RPC_ERR_INVALID_PARAMS, "missing tool name")
	}
	args, has_args := json_obj_obj(params, "arguments")
	if !has_args {
		args = nil
	}
	if name == "exp_check" {
		return mcp_tool_check(srv, req.id, args, out)
	}
	if name == "exp_sig" {
		return mcp_tool_sig(srv, req.id, args, out)
	}
	if name == "exp_diff" {
		return mcp_tool_diff(srv, req.id, args, out)
	}
	if name == "exp_fmt" {
		return mcp_tool_fmt(srv, req.id, args, out)
	}
	if name == "exp_fix" {
		return mcp_tool_fix(srv, req.id, args, out)
	}
	if name == "exp_test" {
		return mcp_tool_test(srv, req.id, args, out)
	}
	if name == "exp_explain" {
		return mcp_tool_explain(srv, req.id, args, out)
	}
	return rpc_write_error(out, req.id, RPC_ERR_METHOD_NOT_FOUND, "unknown MCP tool")
}

mcp_handle_message :: proc(
	srv: ^Mcp_Server,
	msg_json: string,
	out: ^base.Byte_Builder,
) -> bool {
	assert(srv != nil && srv.ready)
	assert(out != nil)
	base.reset(out)
	defer {
		base.virtual_arena_reset(&srv.eval_arena)
		base.virtual_arena_reset(&srv.scratch_arena)
		base.virtual_arena_reset(&srv.comp_arena)
		base.virtual_arena_reset(&srv.req_arena)
		base.virtual_arena_decommit_unused(&srv.eval_arena)
		base.virtual_arena_decommit_unused(&srv.scratch_arena)
		base.virtual_arena_decommit_unused(&srv.comp_arena)
		base.virtual_arena_decommit_unused(&srv.req_arena)
	}
	req_alloc := base.virtual_arena_allocator(&srv.req_arena)
	req, err_code, err_msg := rpc_parse_request(msg_json, req_alloc)
	if err_code != 0 {
		_ = rpc_write_error(out, req.id, err_code, err_msg)
		return true
	}
	m := req.method
	if m == "initialize" {
		init_res := `{"protocolVersion":"2024-11-05","capabilities":{"tools":{}},` +
			`"serverInfo":{"name":"exp-mcp","version":"` + SERVER_VERSION + `"}}`
		return rpc_write_result(out, req.id, init_res)
	}
	if m == "notifications/initialized" || m == "initialized" {
		srv.initialized = true
		return false
	}
	if m == "ping" {
		return rpc_write_result(out, req.id, "{}")
	}
	if m == "tools/list" {
		return handle_mcp_tools_list(req.id, out)
	}
	if m == "tools/call" {
		return handle_mcp_tools_call(srv, req, out)
	}
	if m == "shutdown" {
		srv.shutdown_seen = true
		return rpc_write_result(out, req.id, "null")
	}
	if m == "exit" {
		srv.should_exit = true
		srv.exit_code = 0 if srv.shutdown_seen else 1
		return false
	}
	if req.has_id {
		return rpc_write_error(out, req.id, RPC_ERR_METHOD_NOT_FOUND, "method not found")
	}
	return false
}

run_mcp_stdio :: proc(macro_cb: Macro_Diag_Callback = nil, macro_ud: rawptr = nil) -> int {
	io_arena: base.Virtual_Arena
	if base.virtual_arena_init(&io_arena, MCP_IO_ARENA_RESERVE) != nil {
		return 1
	}
	defer base.virtual_arena_destroy(&io_arena)

	srv: Mcp_Server
	if !mcp_server_init(&srv) {
		return 1
	}
	defer mcp_server_destroy(&srv)
	if macro_cb != nil {
		mcp_server_set_macro_callback(&srv, macro_cb, macro_ud)
	}

	reader: Stdio_Reader
	stdio_reader_init(&reader, os.stdin)
	io_alloc := base.virtual_arena_allocator(&io_arena)
	for !srv.should_exit {
		base.virtual_arena_reset(&io_arena)
		base.virtual_arena_decommit_unused(&io_arena)
		in_buf, out_buf: base.Byte_Builder
		base.builder_init(&in_buf, io_alloc, MAX_RPC_FRAME_BYTES)
		base.builder_init(&out_buf, io_alloc, MAX_RPC_FRAME_BYTES)
		framing, got_msg := stdio_read_message(&reader, &in_buf)
		if !got_msg {
			break
		}
		if mcp_handle_message(&srv, base.get_builder_string(&in_buf), &out_buf) &&
		   out_buf.len_bytes > 0 {
			if !stdio_write_message(os.stdout, base.get_bytes(&out_buf), framing, io_alloc) {
				return 1
			}
		}
	}
	return srv.exit_code
}
