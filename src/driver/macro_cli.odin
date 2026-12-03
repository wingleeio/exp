package driver

import "core:mem"
import "core:os"
import "core:strings"
import "exp:base"
import exp_fmt "exp:fmt"
import "exp:macro_host"

@(private = "file")
locate_wasm_ld_dir :: proc(alloc: mem.Allocator) -> string {
	rust_sys := "/usr/local/rustup/toolchains/stable-x86_64-unknown-linux-gnu/" +
		"lib/rustlib/x86_64-unknown-linux-gnu/bin/gcc-ld"
	candidates := [?]string{
		rust_sys,
		"/usr/lib/llvm-20/bin",
		"/usr/lib/llvm-19/bin",
		"/usr/lib/llvm-18/bin",
		"/usr/lib/llvm-17/bin",
		"/usr/bin",
	}
	for dir in candidates {
		full := strings.concatenate({dir, "/wasm-ld"}, alloc)
		if os.exists(full) {
			return dir
		}
	}
	if home, ok := os.lookup_env("HOME", alloc); ok && len(home) > 0 {
		suffix := "/.rustup/toolchains/stable-x86_64-unknown-linux-gnu/" +
			"lib/rustlib/x86_64-unknown-linux-gnu/bin/gcc-ld"
		rust_dir := strings.concatenate({home, suffix}, alloc)
		if os.exists(strings.concatenate({rust_dir, "/wasm-ld"}, alloc)) {
			return rust_dir
		}
	}
	return ""
}

@(private = "file")
locate_exp_sdk_dir :: proc(alloc: mem.Allocator) -> string {
	if os.exists("sdk/odin/exp_macro/abi.odin") {
		abs, err := os.get_absolute_path("sdk/odin", alloc)
		if err == nil {
			return abs
		}
		return "sdk/odin"
	}
	if exe, err := os.get_executable_path(alloc); err == nil {
		dir := os.dir(exe)
		for i := 0; i < 4; i += 1 {
			cand := strings.concatenate({dir, "/sdk/odin"}, alloc)
			if os.exists(strings.concatenate({cand, "/exp_macro/abi.odin"}, alloc)) {
				return cand
			}
			parent := os.dir(dir)
			if parent == dir || len(parent) == 0 {
				break
			}
			dir = parent
		}
	}
	return "sdk/odin"
}

@(private = "file")
build_child_env_with_path :: proc(extra_dir: string, alloc: mem.Allocator) -> []string {
	cur_env, err := os.environ(alloc)
	if err != nil || len(extra_dir) == 0 {
		return nil
	}
	out := make([dynamic]string, 0, len(cur_env) + 1, alloc)
	found_path := false
	for kv in cur_env {
		if strings.has_prefix(kv, "PATH=") {
			old_val := kv[len("PATH="):]
			append(&out, strings.concatenate({"PATH=", extra_dir, ":", old_val}, alloc))
			found_path = true
		} else {
			append(&out, kv)
		}
	}
	if !found_path {
		append(&out, strings.concatenate({"PATH=", extra_dir}, alloc))
	}
	return out[:]
}

@(private = "file")
update_macro_lock_file :: proc(
	lock_path: string,
	mod_name: string,
	artifact_rel: string,
	sha_hex: string,
	alloc: mem.Allocator,
) {
	pol := macro_host.default_project_policy("")
	if existing, err := os.read_entire_file(lock_path, alloc); err == nil {
		macro_host.parse_macro_lock(&pol, string(existing), alloc)
	}
	entries := make([dynamic]macro_host.Lock_Entry, 0, len(pol.lock_entries) + 1, alloc)
	replaced := false
	for e in pol.lock_entries {
		if e.module_name == mod_name || e.artifact == artifact_rel {
			append(&entries, macro_host.Lock_Entry{
				module_name = mod_name,
				artifact    = artifact_rel,
				sha256_hex  = sha_hex,
				abi_version = macro_host.MACRO_ABI_VERSION,
				caps        = e.caps,
			})
			replaced = true
		} else {
			append(&entries, e)
		}
	}
	if !replaced {
		append(&entries, macro_host.Lock_Entry{
			module_name = mod_name,
			artifact    = artifact_rel,
			sha256_hex  = sha_hex,
			abi_version = macro_host.MACRO_ABI_VERSION,
		})
	}
	sb: base.Byte_Builder
	base.builder_init(&sb, alloc)
	macro_host.format_macro_lock(entries[:], &sb)
	_ = os.write_entire_file(lock_path, base.get_bytes(&sb))
}

@(private = "file")
cmd_macro_build_verify :: proc(
	sess: ^Compile_Session,
	out_wasm: string,
	mod_name: string,
	update_lock: bool,
) -> int {
	comp := sess.lifetimes.compilation
	scratch := sess.lifetimes.pass_scratch
	wasm_bytes, rerr := os.read_entire_file(out_wasm, comp)
	if rerr != nil {
		_, _ = os.write_string(os.stderr, "error: failed to read compiled .wasm artifact\n")
		return 1
	}
	eng: macro_host.Macro_Host_Engine
	macro_host.macro_host_init(
		&eng, macro_host.default_project_policy(""), nil, comp, scratch,
	)
	defer macro_host.macro_host_destroy(&eng)
	_, ok, _, lerr := macro_host.macro_host_load_bytes(&eng, mod_name, out_wasm, wasm_bytes)
	if !ok {
		_, _ = os.write_string(os.stderr, "error: compiled macro failed ABI verification: ")
		_, _ = os.write_string(os.stderr, lerr)
		_, _ = os.write_string(os.stderr, "\n")
		return 1
	}
	hex := macro_host.sha256_hex(macro_host.sha256_bytes(wasm_bytes), comp)
	if update_lock {
		update_macro_lock_file("exp.macros.lock", mod_name, out_wasm, hex, comp)
	}
	_, _ = os.write_string(os.stdout, "built macro ")
	_, _ = os.write_string(os.stdout, out_wasm)
	_, _ = os.write_string(os.stdout, " sha256=")
	_, _ = os.write_string(os.stdout, hex)
	_, _ = os.write_string(os.stdout, "\n")
	return 0
}

cmd_macro_build :: proc(sess: ^Compile_Session, parsed: Cli_Args) -> int {
	comp := sess.lifetimes.compilation
	src_dir := parsed.file_path
	if len(src_dir) == 0 {
		_, _ = os.write_string(os.stderr, "error: usage: exp macro build <dir> [--out=file.wasm]\n")
		return 1
	}
	out_wasm := parsed.out_dir
	if len(out_wasm) == 0 {
		base_name := os.base(strings.trim_right(src_dir, "/"))
		out_wasm = strings.concatenate({src_dir, "/", base_name, ".wasm"}, comp)
	}
	sdk_dir := locate_exp_sdk_dir(comp)
	ld_dir := locate_wasm_ld_dir(comp)
	env := build_child_env_with_path(ld_dir, comp)
	col_flag := strings.concatenate({"-collection:exp_sdk=", sdk_dir}, comp)
	out_flag := strings.concatenate({"-out:", out_wasm}, comp)
	cmd := [?]string{
		"odin", "build", src_dir, col_flag,
		"-target:freestanding_wasm32", "-no-entry-point", "-o:size", out_flag,
	}
	state, stdout, stderr, err := os.process_exec(
		os.Process_Desc{command = cmd[:], env = env}, comp,
	)
	if err != nil || state.exit_code != 0 {
		if len(stderr) > 0 {
			_, _ = os.write(os.stderr, stderr)
		}
		if len(stdout) > 0 {
			_, _ = os.write(os.stderr, stdout)
		}
		_, _ = os.write_string(os.stderr, "error: odin macro build failed\n")
		return 1
	}
	mod_name := parsed.entry_name if len(parsed.entry_name) > 0 else os.base(src_dir)
	return cmd_macro_build_verify(sess, out_wasm, mod_name, parsed.write_in_place)
}

cmd_expand :: proc(sess: ^Compile_Session, parsed: Cli_Args) -> int {
	p := parsed
	comp := sess.lifetimes.compilation
	opts := Compile_Options{
		target        = p.target,
		cfg_entries   = p.cfg_entries[:p.cfg_count],
		safe_mode     = p.safe_mode,
		emit_expanded = true,
	}
	res := compile_file(sess, p.file_path, opts)
	if len(res.expanded_source) > 0 {
		if formatted, ok := exp_fmt.format_source(
			res.expanded_source, comp, sess.lifetimes.pass_scratch,
		); ok {
			write_all_stdout(transmute([]u8)formatted)
		} else {
			write_all_stdout(transmute([]u8)res.expanded_source)
		}
	} else if len(res.root_source) > 0 {
		write_all_stdout(transmute([]u8)res.root_source)
	}
	if !res.ok {
		print_human_diags_stderr(res.diags, sess.lifetimes.pass_scratch)
		return 1
	}
	return 0
}
