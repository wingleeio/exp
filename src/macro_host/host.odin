package macro_host

import "core:mem"
import "core:os"
import "core:strings"
import "exp:ast"
import "exp:base"
import "exp:lexer"
import "exp:parser"
import "exp:wasm_vm"

HOST_IMPORT_MOD :: "exp_macro_abi_v1"

Sema_Query_Fn :: proc(
	user_data: rawptr,
	req_bytes: []u8,
	out_buf: ^base.Byte_Builder,
) -> Host_Reply_Status

Read_File_Dep :: struct {
	rel_path:   string,
	sha256:     [32]u8,
	size_bytes: u32,
}

Loaded_Macro_Module :: struct {
	module_name:   string,
	artifact_path: string,
	sha256:        [32]u8,
	wasm_mod:      wasm_vm.Module,
	inst:          wasm_vm.Instance,
	inst_ready:    bool,
	abi_version:   u32,
}

Macro_Host_Engine :: struct {
	alloc:     mem.Allocator,
	scratch:   mem.Allocator,
	policy:    Project_Policy,
	modules:   [dynamic]^Loaded_Macro_Module,
	counters:  ^base.Work_Counters,
}

Invocation_Outcome :: struct {
	ok:               bool,
	trap:             wasm_vm.Trap_Kind,
	cap_denied:       bool,
	integrity_failed: bool,
	error_msg:        string,
	fuel_used:        u64,
	sema_deps_hash:   u64,
	cap_inputs_hash:  u64,
	read_files:       []Read_File_Dep,
	response:         Macro_Response,
}

@(private = "file")
Invoke_Bridge :: struct {
	engine:          ^Macro_Host_Engine,
	module_name:     string,
	sema_fn:         Sema_Query_Fn,
	sema_user_data:  rawptr,
	sema_deps_hash:  u64,
	cap_inputs_hash: u64,
	cap_denied:      bool,
	denied_msg:      string,
	read_files:      [dynamic]Read_File_Dep,
	scratch:         mem.Allocator,
}

macro_host_init :: proc(
	eng: ^Macro_Host_Engine,
	policy: Project_Policy,
	counters: ^base.Work_Counters,
	alloc: mem.Allocator,
	scratch: mem.Allocator,
) {
	assert(eng != nil)
	eng^ = Macro_Host_Engine{
		alloc    = alloc,
		scratch  = scratch,
		policy   = policy,
		modules  = make([dynamic]^Loaded_Macro_Module, alloc),
		counters = counters,
	}
}

macro_host_destroy :: proc(eng: ^Macro_Host_Engine) {
	assert(eng != nil)
	for m in eng.modules {
		if m.inst_ready {
			wasm_vm.wasm_instance_destroy(&m.inst)
		}
		wasm_vm.wasm_module_destroy(&m.wasm_mod)
		delete(m.module_name, eng.alloc)
		delete(m.artifact_path, eng.alloc)
		free(m, eng.alloc)
	}
	delete(eng.modules)
	eng^ = {}
}

macro_host_decommit_idle :: proc(eng: ^Macro_Host_Engine) {
	assert(eng != nil)
	for m in eng.modules {
		if m.inst_ready {
			_ = wasm_vm.wasm_instance_reset(&m.inst, true)
		}
	}
}

@(private = "file")
bridge_write_reply :: proc(
	inst: ^wasm_vm.Instance,
	out_ptr: u32,
	out_cap: u32,
	status: Host_Reply_Status,
	payload: []u8,
) -> i32 {
	needed := u32(1 + len(payload))
	if needed > out_cap {
		return -i32(needed)
	}
	hdr := [1]u8{u8(status)}
	if !wasm_vm.mem_write_slice(&inst.memory, out_ptr, hdr[:]) {
		return -1
	}
	if len(payload) > 0 && !wasm_vm.mem_write_slice(&inst.memory, out_ptr + 1, payload) {
		return -1
	}
	return i32(needed)
}

@(private = "file")
host_cb_query_sema :: proc(
	inst: ^wasm_vm.Instance,
	user_data: rawptr,
	args: []u64,
	results: []u64,
) -> wasm_vm.Trap_Kind {
	br := (^Invoke_Bridge)(user_data)
	req_ptr, req_len := u32(args[0]), u32(args[1])
	out_ptr, out_cap := u32(args[2]), u32(args[3])
	req_bytes, ok := wasm_vm.mem_read_slice(&inst.memory, req_ptr, req_len)
	if !ok {
		return .Memory_OOB
	}
	if br.sema_fn == nil {
		results[0] = u64(u32(bridge_write_reply(inst, out_ptr, out_cap, .Not_Found, nil)))
		return .None
	}
	buf: base.Byte_Builder
	base.builder_init(&buf, br.scratch)
	defer base.builder_destroy(&buf)
	st := br.sema_fn(br.sema_user_data, req_bytes, &buf)
	payload := base.get_bytes(&buf)
	br.sema_deps_hash = fnv64_update(br.sema_deps_hash, req_bytes)
	st_b := [1]u8{u8(st)}
	br.sema_deps_hash = fnv64_update(br.sema_deps_hash, st_b[:])
	br.sema_deps_hash = fnv64_update(br.sema_deps_hash, payload)
	results[0] = u64(u32(bridge_write_reply(inst, out_ptr, out_cap, st, payload)))
	return .None
}

@(private = "file")
host_cb_read_file :: proc(
	inst: ^wasm_vm.Instance,
	user_data: rawptr,
	args: []u64,
	results: []u64,
) -> wasm_vm.Trap_Kind {
	br := (^Invoke_Bridge)(user_data)
	path_ptr, path_len := u32(args[0]), u32(args[1])
	out_ptr, out_cap := u32(args[2]), u32(args[3])
	raw, ok := wasm_vm.mem_read_slice(&inst.memory, path_ptr, path_len)
	if !ok {
		return .Memory_OOB
	}
	rel := string(raw)
	abs_path, st := check_read_file_policy(&br.engine.policy, br.module_name, rel, br.scratch)
	if st != .Ok {
		if st == .Denied {
			br.cap_denied = true
			br.denied_msg = "macro read_workspace_file denied by exp.toml policy"
		}
		results[0] = u64(u32(bridge_write_reply(inst, out_ptr, out_cap, st, nil)))
		return .None
	}
	when ODIN_ARCH == .wasm32 {
		results[0] = u64(u32(bridge_write_reply(inst, out_ptr, out_cap, .Denied, nil)))
		return .None
	} else {
		data, rerr := os.read_entire_file(abs_path, br.scratch)
		if rerr != nil {
			results[0] = u64(u32(bridge_write_reply(inst, out_ptr, out_cap, .Not_Found, nil)))
			return .None
		}
		digest := sha256_bytes(data)
		br.cap_inputs_hash = fnv64_str(br.cap_inputs_hash, rel)
		br.cap_inputs_hash = fnv64_update(br.cap_inputs_hash, digest[:])
		rel_copy, _ := strings.clone(rel, br.engine.alloc)
		append(&br.read_files, Read_File_Dep{
			rel_path   = rel_copy,
			sha256     = digest,
			size_bytes = u32(len(data)),
		})
		results[0] = u64(u32(bridge_write_reply(inst, out_ptr, out_cap, .Ok, data)))
		return .None
	}
}

@(private = "file")
host_cb_read_env :: proc(
	inst: ^wasm_vm.Instance,
	user_data: rawptr,
	args: []u64,
	results: []u64,
) -> wasm_vm.Trap_Kind {
	br := (^Invoke_Bridge)(user_data)
	name_ptr, name_len := u32(args[0]), u32(args[1])
	out_ptr, out_cap := u32(args[2]), u32(args[3])
	raw, ok := wasm_vm.mem_read_slice(&inst.memory, name_ptr, name_len)
	if !ok {
		return .Memory_OOB
	}
	var_name := string(raw)
	st := check_read_env_policy(&br.engine.policy, br.module_name, var_name)
	if st != .Ok {
		br.cap_denied = true
		br.denied_msg = "macro read_env_var denied by exp.toml policy"
		results[0] = u64(u32(bridge_write_reply(inst, out_ptr, out_cap, .Denied, nil)))
		return .None
	}
	when ODIN_ARCH == .wasm32 {
		results[0] = u64(u32(bridge_write_reply(inst, out_ptr, out_cap, .Not_Found, nil)))
		return .None
	} else {
		val, found := os.lookup_env(var_name, br.scratch)
		br.cap_inputs_hash = fnv64_str(br.cap_inputs_hash, var_name)
		if !found {
			results[0] = u64(u32(bridge_write_reply(inst, out_ptr, out_cap, .Not_Found, nil)))
			return .None
		}
		br.cap_inputs_hash = fnv64_str(br.cap_inputs_hash, val)
		results[0] = u64(u32(bridge_write_reply(inst, out_ptr, out_cap, .Ok, transmute([]u8)val)))
		return .None
	}
}

@(private = "file")
host_cb_parse_fragment :: proc(
	inst: ^wasm_vm.Instance,
	user_data: rawptr,
	args: []u64,
	results: []u64,
) -> wasm_vm.Trap_Kind {
	br := (^Invoke_Bridge)(user_data)
	kind := u32(args[0])
	src_ptr, src_len := u32(args[1]), u32(args[2])
	out_ptr, out_cap := u32(args[3]), u32(args[4])
	raw, ok := wasm_vm.mem_read_slice(&inst.memory, src_ptr, src_len)
	if !ok {
		return .Memory_OOB
	}
	frag := string(raw)
	wrapped := frag
	if kind == 0 {
		wrapped = strings.concatenate({"fn __q() do\n", frag, "\nend\n"}, br.scratch)
	} else if kind == 2 {
		wrapped = strings.concatenate({"type __Q = ", frag, "\n"}, br.scratch)
	}
	ast_mod: ast.Ast_Module
	if ast.ast_module_init(&ast_mod, u32(len(wrapped)), false) != nil {
		results[0] = u64(u32(bridge_write_reply(inst, out_ptr, out_cap, .Parse_Error, nil)))
		return .None
	}
	defer ast.ast_module_destroy(&ast_mod)
	interner: lexer.Local_Interner
	lexer.local_interner_init(&interner, br.scratch)
	defer lexer.local_interner_destroy(&interner)
	str_buf: base.Byte_Builder
	base.builder_init(&str_buf, br.scratch)
	defer base.builder_destroy(&str_buf)
	diags: base.Diag_List
	base.diag_list_init(&diags, br.scratch)
	defer base.diag_list_destroy(&diags)
	parsed := parser.parse_module(wrapped, &ast_mod, &interner, &str_buf, &diags, nil, br.scratch)
	if !parsed || diags.error_count > 0 {
		msg := diags.items[0].message if len(diags.items) > 0 else "fragment syntax error"
		results[0] = u64(u32(
			bridge_write_reply(inst, out_ptr, out_cap, .Parse_Error, transmute([]u8)msg),
		))
		return .None
	}
	results[0] = u64(u32(bridge_write_reply(inst, out_ptr, out_cap, .Ok, raw)))
	return .None
}

@(private = "file")
make_host_imports :: proc() -> [4]wasm_vm.Host_Import {
	return [4]wasm_vm.Host_Import{
		{mod_name = HOST_IMPORT_MOD, name = "host_query_sema", fn = host_cb_query_sema},
		{mod_name = HOST_IMPORT_MOD, name = "host_read_file", fn = host_cb_read_file},
		{mod_name = HOST_IMPORT_MOD, name = "host_read_env", fn = host_cb_read_env},
		{mod_name = HOST_IMPORT_MOD, name = "host_parse_fragment", fn = host_cb_parse_fragment},
	}
}

macro_host_load_bytes :: proc(
	eng: ^Macro_Host_Engine,
	module_name: string,
	artifact_rel: string,
	wasm_bytes: []u8,
) -> (u32, bool, bool, string) {
	assert(eng != nil)
	if eng.policy.safe_mode {
		return 0, false, false, "macro execution disabled in --safe mode"
	}
	valid, digest, int_err := verify_artifact_integrity(
		&eng.policy, module_name, artifact_rel, wasm_bytes, eng.scratch,
	)
	if !valid {
		return 0, false, true, int_err
	}
	for m, i in eng.modules {
		if m.sha256 == digest && m.module_name == module_name {
			return u32(i), true, false, ""
		}
	}
	lm, aerr := new(Loaded_Macro_Module, eng.alloc)
	if aerr != nil {
		return 0, false, false, "out of memory allocating macro module"
	}
	lm^ = Loaded_Macro_Module{
		module_name   = strings.clone(module_name, eng.alloc),
		artifact_path = strings.clone(artifact_rel, eng.alloc),
		sha256        = digest,
	}
	if trap := wasm_vm.wasm_module_decode(&lm.wasm_mod, wasm_bytes, eng.alloc, eng.scratch);
		trap != .None {
		delete(lm.module_name, eng.alloc)
		delete(lm.artifact_path, eng.alloc)
		free(lm, eng.alloc)
		return 0, false, false, "failed to decode macro .wasm module"
	}
	imps := make_host_imports()
	cfg := wasm_vm.Vm_Config{
		fuel_limit         = eng.policy.fuel_limit,
		memory_limit_bytes = eng.policy.memory_limit_bytes,
	}
	if trap := wasm_vm.wasm_instance_init(&lm.inst, &lm.wasm_mod, imps[:], nil, cfg, eng.alloc);
		trap != .None {
		wasm_vm.wasm_module_destroy(&lm.wasm_mod)
		delete(lm.module_name, eng.alloc)
		delete(lm.artifact_path, eng.alloc)
		free(lm, eng.alloc)
		return 0, false, false, "macro .wasm module has unsupported imports or memory limits"
	}
	lm.inst_ready = true
	ver: [1]u64
	if trap := wasm_vm.wasm_call_export(&lm.inst, "exp_macro_abi_version", nil, ver[:]);
		trap != .None || u32(ver[0]) != MACRO_ABI_VERSION {
		wasm_vm.wasm_instance_destroy(&lm.inst)
		wasm_vm.wasm_module_destroy(&lm.wasm_mod)
		delete(lm.module_name, eng.alloc)
		delete(lm.artifact_path, eng.alloc)
		free(lm, eng.alloc)
		return 0, false, false, "incompatible macro ABI version (expected exp_macro_abi_v1)"
	}
	lm.abi_version = u32(ver[0])
	idx := u32(len(eng.modules))
	append(&eng.modules, lm)
	return idx, true, false, ""
}

@(private = "file")
resolve_macro_export_name :: proc(mod: ^wasm_vm.Module, entry_name: string) -> string {
	if len(entry_name) > 0 {
		for ex in mod.exports {
			if ex.kind == .Func && ex.name == entry_name {
				return entry_name
			}
		}
	}
	return "exp_macro_run"
}

macro_host_invoke :: proc(
	eng: ^Macro_Host_Engine,
	mod_idx: u32,
	req: ^Macro_Request,
	sema_fn: Sema_Query_Fn,
	sema_user_data: rawptr,
	resp_alloc: mem.Allocator,
) -> Invocation_Outcome {
	assert(eng != nil && req != nil && int(mod_idx) < len(eng.modules))
	out: Invocation_Outcome
	lm := eng.modules[mod_idx]
	if trap := wasm_vm.wasm_instance_reset(&lm.inst, false); trap != .None {
		out.trap = trap
		out.error_msg = "failed to reset macro Wasm instance"
		return out
	}
	br := Invoke_Bridge{
		engine         = eng,
		module_name    = lm.module_name,
		sema_fn        = sema_fn,
		sema_user_data = sema_user_data,
		read_files     = make([dynamic]Read_File_Dep, resp_alloc),
		scratch        = eng.scratch,
	}
	lm.inst.user_data = &br
	defer { lm.inst.user_data = nil }

	req_buf: base.Byte_Builder
	base.builder_init(&req_buf, eng.scratch)
	defer base.builder_destroy(&req_buf)
	encode_macro_request(req, &req_buf)
	req_bytes := base.get_bytes(&req_buf)

	alloc_args := [1]u64{u64(len(req_bytes) + 8)}
	alloc_res: [1]u64
	if trap := wasm_vm.wasm_call_export(&lm.inst, "exp_macro_alloc", alloc_args[:], alloc_res[:]);
		trap != .None || u32(alloc_res[0]) == 0 {
		out.trap = trap if trap != .None else .Memory_OOB
		out.fuel_used = lm.inst.fuel_used
		out.error_msg = "macro guest failed to allocate request buffer"
		return out
	}
	req_ptr := u32(alloc_res[0])
	out_len_ptr := req_ptr + ((u32(len(req_bytes)) + 3) & ~u32(3))
	if !wasm_vm.mem_write_slice(&lm.inst.memory, req_ptr, req_bytes) {
		out.trap = .Memory_OOB
		out.error_msg = "request buffer out of macro Wasm memory bounds"
		return out
	}
	run_args := [3]u64{u64(req_ptr), u64(len(req_bytes)), u64(out_len_ptr)}
	run_res: [1]u64
	export_name := resolve_macro_export_name(&lm.wasm_mod, req.entry_name)
	trap := wasm_vm.wasm_call_export(&lm.inst, export_name, run_args[:], run_res[:])
	out.fuel_used = lm.inst.fuel_used
	out.sema_deps_hash = br.sema_deps_hash
	out.cap_inputs_hash = br.cap_inputs_hash
	out.cap_denied = br.cap_denied
	out.read_files = br.read_files[:]
	if eng.counters != nil {
		eng.counters.macro_invocations += 1
		eng.counters.macro_wasm_fuel_used += out.fuel_used
	}
	if trap != .None {
		out.trap = trap
		out.error_msg = "macro trapped during execution"
		return out
	}
	return finish_invocation_decode(&lm.inst, u32(run_res[0]), out_len_ptr, out, resp_alloc)
}

@(private = "file")
finish_invocation_decode :: proc(
	inst: ^wasm_vm.Instance,
	resp_ptr: u32,
	out_len_ptr: u32,
	out_in: Invocation_Outcome,
	resp_alloc: mem.Allocator,
) -> Invocation_Outcome {
	out := out_in
	len_bytes, lok := wasm_vm.mem_read_slice(&inst.memory, out_len_ptr, 4)
	if !lok {
		out.trap = .Memory_OOB
		out.error_msg = "macro response length pointer out of bounds"
		return out
	}
	resp_len := u32(len_bytes[0]) | (u32(len_bytes[1]) << 8) |
		(u32(len_bytes[2]) << 16) | (u32(len_bytes[3]) << 24)
	resp_bytes, rok := wasm_vm.mem_read_slice(&inst.memory, resp_ptr, resp_len)
	if !rok {
		out.trap = .Memory_OOB
		out.error_msg = "macro response slice out of bounds"
		return out
	}
	resp, dok := decode_macro_response(resp_bytes, resp_alloc)
	if !dok {
		out.trap = .Invalid_Module
		out.error_msg = "malformed macro response payload"
		return out
	}
	out.response = resp
	out.ok = true
	return out
}
