package driver

import "core:mem"
import "core:os"
import "core:strings"
import "exp:base"
import "exp:core_ir"
import exp_fmt "exp:fmt"
import "exp:incremental"
import "exp:inspect"
import "exp:macro_host"
import "exp:server"
import "exp:t0"

Cli_Command :: enum u8 {
	None,
	Help,
	Version,
	Check,
	Build,
	Eval,
	Sig,
	Test,
	Explain,
	Stats,
	Fmt,
	Fix,
	Diff,
	Inspect,
	Expand,
	Macro_Build,
	Lsp,
	Mcp,
}

MAX_CLI_CFGS :: 32

Cli_Args :: struct {
	cmd:            Cli_Command,
	target:         Backend_Target,
	file_path:      string,
	file_path_2:    string,
	out_dir:        string,
	entry_name:     string,
	explain_target: string,
	cfg_entries:    [MAX_CLI_CFGS]macro_host.Config_KV,
	cfg_count:      int,
	json_output:    bool,
	virtual_clock:  bool,
	run_t0:         bool,
	no_c:           bool,
	core_ir:        bool,
	print_stats:    bool,
	check_only:     bool,
	write_in_place: bool,
	no_cache:       bool,
	incremental:    bool,
	safe_mode:      bool,
	parse_error:    string,
}

@(private = "file")
parse_subcommand :: proc(cmd_str: string) -> Cli_Command {
	if cmd_str == "-h" || cmd_str == "--help" || cmd_str == "help" {
		return .Help
	}
	if cmd_str == "-v" || cmd_str == "--version" || cmd_str == "version" {
		return .Version
	}
	if cmd_str == "check" {
		return .Check
	}
	if cmd_str == "build" {
		return .Build
	}
	if cmd_str == "eval" {
		return .Eval
	}
	if cmd_str == "sig" {
		return .Sig
	}
	if cmd_str == "test" {
		return .Test
	}
	if cmd_str == "explain" {
		return .Explain
	}
	if cmd_str == "stats" {
		return .Stats
	}
	if cmd_str == "fmt" {
		return .Fmt
	}
	if cmd_str == "fix" {
		return .Fix
	}
	if cmd_str == "diff" {
		return .Diff
	}
	if cmd_str == "inspect" {
		return .Inspect
	}
	if cmd_str == "expand" {
		return .Expand
	}
	if cmd_str == "macro" {
		return .Macro_Build
	}
	if cmd_str == "lsp" {
		return .Lsp
	}
	if cmd_str == "mcp" {
		return .Mcp
	}
	return .None
}

@(private = "file")
parse_cfg_flag :: proc(out: ^Cli_Args, raw: string) -> bool {
	eq := strings.index_byte(raw, '=')
	if eq <= 0 {
		out.parse_error = "invalid --cfg value (expected key=value)"
		return false
	}
	if out.cfg_count >= MAX_CLI_CFGS {
		out.parse_error = "too many --cfg flags"
		return false
	}
	out.cfg_entries[out.cfg_count] = macro_host.Config_KV{
		key = raw[:eq],
		val = raw[eq + 1:],
	}
	out.cfg_count += 1
	return true
}

@(private = "file")
parse_target_value :: proc(out: ^Cli_Args, raw: string) -> bool {
	if raw == "js" {
		out.target = .Js
		return true
	}
	if raw == "c" {
		out.target = .C
		return true
	}
	out.parse_error = "invalid --target value (expected js or c)"
	return false
}

@(private = "file")
parse_value_flag :: proc(out: ^Cli_Args, rest: []string, idx: ^int) -> (handled: bool, ok: bool) {
	arg := rest[idx^]
	allow_out := out.cmd == .Build || out.cmd == .Stats
	if allow_out && strings.has_prefix(arg, "--out-dir=") {
		out.out_dir = arg[len("--out-dir="):]
		return true, true
	}
	if allow_out && arg == "--out-dir" {
		if idx^ + 1 >= len(rest) {
			out.parse_error = "missing argument for --out-dir"
			return true, false
		}
		idx^ += 1
		out.out_dir = rest[idx^]
		return true, true
	}
	if (out.cmd == .Build || out.cmd == .Expand) && strings.has_prefix(arg, "--target=") {
		return true, parse_target_value(out, arg[len("--target="):])
	}
	if (out.cmd == .Build || out.cmd == .Expand) && arg == "--target" {
		if idx^ + 1 >= len(rest) {
			out.parse_error = "missing argument for --target"
			return true, false
		}
		idx^ += 1
		return true, parse_target_value(out, rest[idx^])
	}
	if strings.has_prefix(arg, "--cfg=") {
		return true, parse_cfg_flag(out, arg[len("--cfg="):])
	}
	if arg == "--cfg" {
		if idx^ + 1 >= len(rest) {
			out.parse_error = "missing argument for --cfg"
			return true, false
		}
		idx^ += 1
		return true, parse_cfg_flag(out, rest[idx^])
	}
	if out.cmd == .Macro_Build && strings.has_prefix(arg, "--out=") {
		out.out_dir = arg[len("--out="):]
		return true, true
	}
	if out.cmd == .Macro_Build && strings.has_prefix(arg, "--module=") {
		out.entry_name = arg[len("--module="):]
		return true, true
	}
	if out.cmd == .Eval && strings.has_prefix(arg, "--entry=") {
		out.entry_name = arg[len("--entry="):]
		return true, true
	}
	if out.cmd == .Eval && arg == "--entry" {
		if idx^ + 1 >= len(rest) {
			out.parse_error = "missing argument for --entry"
			return true, false
		}
		idx^ += 1
		out.entry_name = rest[idx^]
		return true, true
	}
	return false, true
}

@(private = "file")
parse_cmd_flag :: proc(out: ^Cli_Args, rest: []string, idx: ^int) -> bool {
	if handled, ok := parse_value_flag(out, rest, idx); handled {
		return ok
	}
	arg := rest[idx^]
	if arg == "--json" && (out.cmd == .Check || out.cmd == .Diff) {
		out.json_output = true
		return true
	}
	if arg == "--emit-c" && out.cmd == .Build {
		out.target = .C
		return true
	}
	if arg == "--virtual-clock" && (out.cmd == .Build || out.cmd == .Inspect) {
		out.virtual_clock = true
		return true
	}
	if arg == "--run-t0" && out.cmd == .Inspect {
		out.run_t0 = true
		return true
	}
	if arg == "--no-c" && out.cmd == .Inspect {
		out.no_c = true
		return true
	}
	if arg == "--core-ir" && out.cmd == .Inspect {
		out.core_ir = true
		return true
	}
	if arg == "--stats" && out.cmd == .Build {
		out.print_stats = true
		return true
	}
	if arg == "--no-cache" && out.cmd == .Build {
		out.no_cache = true
		return true
	}
	if arg == "--incremental" && out.cmd == .Stats {
		out.incremental = true
		return true
	}
	if arg == "--check" && (out.cmd == .Fmt || out.cmd == .Fix) {
		out.check_only = true
		return true
	}
	if arg == "--write" && (out.cmd == .Fmt || out.cmd == .Fix) {
		out.write_in_place = true
		return true
	}
	if arg == "--update-lock" && out.cmd == .Macro_Build {
		out.write_in_place = true
		return true
	}
	if arg == "--safe" {
		out.safe_mode = true
		return true
	}
	out.parse_error = "unknown flag"
	return false
}

@(private = "file")
assign_positional_arg :: proc(out: ^Cli_Args, arg: string) -> bool {
	if out.cmd == .Lsp || out.cmd == .Mcp {
		out.parse_error = "unexpected positional argument"
		return false
	}
	if out.cmd == .Explain {
		if len(out.explain_target) == 0 {
			out.explain_target = arg
			return true
		}
		out.parse_error = "unexpected extra positional argument"
		return false
	}
	if out.cmd == .Diff {
		if len(out.file_path) == 0 {
			out.file_path = arg
			return true
		}
		if len(out.file_path_2) == 0 {
			out.file_path_2 = arg
			return true
		}
		out.parse_error = "unexpected extra positional argument"
		return false
	}
	if len(out.file_path) == 0 {
		out.file_path = arg
		return true
	}
	out.parse_error = "unexpected extra positional argument"
	return false
}

@(private = "file")
validate_parsed_args :: proc(out: ^Cli_Args) {
	if (out.cmd == .Fmt || out.cmd == .Fix) && out.check_only && out.write_in_place {
		out.parse_error = "cannot combine --check and --write"
		return
	}
	if out.cmd == .Lsp || out.cmd == .Mcp {
		return
	}
	if out.cmd == .Explain {
		if len(out.explain_target) == 0 {
			out.parse_error = "missing diagnostic code or file path"
		}
		return
	}
	if out.cmd == .Diff {
		if len(out.file_path) == 0 || len(out.file_path_2) == 0 {
			out.parse_error = "diff requires two file paths: <old.exp> <new.exp>"
		}
		return
	}
	if len(out.file_path) == 0 {
		out.parse_error = "missing input file path"
	}
}

parse_cli_args :: proc(args: []string) -> Cli_Args {
	if len(args) <= 1 {
		return Cli_Args{cmd = .Help}
	}
	cmd := parse_subcommand(args[1])
	if cmd == .None {
		return Cli_Args{cmd = .None, parse_error = "unknown subcommand"}
	}
	out := Cli_Args{cmd = cmd}
	if cmd == .Help || cmd == .Version {
		return out
	}
	rest := args[2:]
	if cmd == .Macro_Build {
		if len(rest) == 0 || rest[0] != "build" {
			return Cli_Args{cmd = .None, parse_error = "usage: exp macro build <dir>"}
		}
		rest = rest[1:]
	}
	for i := 0; i < len(rest); i += 1 {
		arg := rest[i]
		if len(arg) > 0 && arg[0] == '-' {
			if !parse_cmd_flag(&out, rest, &i) {
				return out
			}
			continue
		}
		if !assign_positional_arg(&out, arg) {
			return out
		}
	}
	validate_parsed_args(&out)
	return out
}

@(private = "package")
write_all_stdout :: proc(data: []u8) {
	if len(data) > 0 {
		_, _ = os.write(os.stdout, data)
	}
}

@(private = "file")
write_all_stderr :: proc(data: []u8) {
	if len(data) > 0 {
		_, _ = os.write(os.stderr, data)
	}
}

@(private = "file")
write_help_text :: proc() {
	_, _ = os.write_string(
		os.stdout,
		"Usage: exp <command> [options] [args]\n\n" +
		"Commands:\n" +
		"  check [--json] [--cfg k=v] [--safe] <file>      Typecheck and report diagnostics\n" +
		"  build <file> [--target=js|c] [--out-dir <dir>] [--cfg k=v] [--safe]\n" +
		"        [--virtual-clock] [--stats] [--no-cache]  Compile to JS or C99 (.c)\n" +
		"  eval <file> [--entry <name>] [--cfg k=v]        Evaluate via T0 Core IR oracle\n" +
		"  expand <file> [--target=js|c] [--cfg k=v]       Print macro-expanded EXP source\n" +
		"  macro build <dir> [--out=f.wasm] [--write]      Compile Odin macro package to .wasm\n" +
		"  sig <file>                                      Print top-level function signatures\n" +
		"  diff [--json] <old> <new>                       Diff signatures, effects, or macro locks\n" +
		"  fmt [--check | --write] <file>                  Format source canonically\n" +
		"  fix [--check | --write] <file>                  Apply safe & macro fixes and format\n" +
		"  test <file>                                     Run test(...) blocks via T0\n" +
		"  explain <code_or_file>                          Explain diagnostic code(s)\n" +
		"  stats [--incremental] [--out-dir <dir>] <file>  Print JSON work & memory counters\n" +
		"  inspect [--run-t0] [--virtual-clock] [--no-c] [--core-ir] <file>\n" +
		"                                                  Print JSON tokens, hovers & outputs\n" +
		"  lsp [--safe]                                    Run Language Server over stdio\n" +
		"  mcp [--safe]                                    Run MCP tool server over stdio\n" +
		"  --version | --help                              Show version or help\n",
	)
}

@(private = "file")
push_edits_json :: proc(bb: ^base.Byte_Builder, edits: []base.Text_Edit) -> bool {
	ok := base.push_byte(bb, '[')
	for ed, i in edits {
		if i > 0 {
			ok = ok && base.push_byte(bb, ',')
		}
		ok = ok && base.push_string(bb, "{\"start_bytes\":")
		ok = ok && base.push_u64(bb, u64(ed.span.start_bytes))
		ok = ok && base.push_string(bb, ",\"end_bytes\":")
		ok = ok && base.push_u64(bb, u64(ed.span.end_bytes))
		ok = ok && base.push_string(bb, ",\"replacement\":")
		ok = ok && base.push_json_string(bb, ed.replacement)
		ok = ok && base.push_byte(bb, '}')
	}
	return ok && base.push_byte(bb, ']')
}

@(private = "file")
push_one_diag_json :: proc(bb: ^base.Byte_Builder, md: Module_Diag) -> bool {
	sl, sc, su := base.compute_line_col_utf16(md.source, md.diag.span.start_bytes)
	el, ec, eu := base.compute_line_col_utf16(md.source, md.diag.span.end_bytes)
	ok := base.push_string(bb, "{\"code\":")
	ok = ok && base.push_json_string(bb, base.get_diag_code_string(md.diag.code))
	ok = ok && base.push_string(bb, ",\"severity\":")
	ok = ok && base.push_json_string(bb, base.get_severity_string(md.diag.severity))
	ok = ok && base.push_string(bb, ",\"file\":")
	ok = ok && base.push_json_string(bb, md.file_path)
	ok = ok && base.push_string(bb, ",\"line\":")
	ok = ok && base.push_u64(bb, u64(sl))
	ok = ok && base.push_string(bb, ",\"col\":")
	ok = ok && base.push_u64(bb, u64(sc))
	ok = ok && base.push_string(bb, ",\"utf16_col\":")
	ok = ok && base.push_u64(bb, u64(su))
	ok = ok && base.push_string(bb, ",\"span\":{\"start_bytes\":")
	ok = ok && base.push_u64(bb, u64(md.diag.span.start_bytes))
	ok = ok && base.push_string(bb, ",\"end_bytes\":")
	ok = ok && base.push_u64(bb, u64(md.diag.span.end_bytes))
	ok = ok && base.push_string(bb, ",\"start_line\":")
	ok = ok && base.push_u64(bb, u64(sl))
	ok = ok && base.push_string(bb, ",\"start_col\":")
	ok = ok && base.push_u64(bb, u64(sc))
	ok = ok && base.push_string(bb, ",\"start_utf16_col\":")
	ok = ok && base.push_u64(bb, u64(su))
	ok = ok && base.push_string(bb, ",\"end_line\":")
	ok = ok && base.push_u64(bb, u64(el))
	ok = ok && base.push_string(bb, ",\"end_col\":")
	ok = ok && base.push_u64(bb, u64(ec))
	ok = ok && base.push_string(bb, ",\"end_utf16_col\":")
	ok = ok && base.push_u64(bb, u64(eu))
	ok = ok && base.push_string(bb, "},\"message\":")
	ok = ok && base.push_json_string(bb, md.diag.message)
	ok = ok && base.push_string(bb, ",\"edits\":")
	ok = ok && push_edits_json(bb, md.diag.edits)
	return ok && base.push_byte(bb, '}')
}

format_diags_json :: proc(diags: []Module_Diag, out: ^base.Byte_Builder) -> bool {
	ok := base.push_byte(out, '[')
	for md, i in diags {
		if i > 0 {
			ok = ok && base.push_byte(out, ',')
		}
		ok = ok && push_one_diag_json(out, md)
	}
	return ok && base.push_string(out, "]\n")
}

format_diags_human :: proc(diags: []Module_Diag, out: ^base.Byte_Builder) -> bool {
	ok := true
	for md in diags {
		line, col, _ := base.compute_line_col_utf16(md.source, md.diag.span.start_bytes)
		ok = ok && base.push_string(out, md.file_path)
		ok = ok && base.push_byte(out, ':')
		ok = ok && base.push_u64(out, u64(line))
		ok = ok && base.push_byte(out, ':')
		ok = ok && base.push_u64(out, u64(col))
		ok = ok && base.push_string(out, ": ")
		ok = ok && base.push_string(out, base.get_severity_string(md.diag.severity))
		ok = ok && base.push_byte(out, '[')
		ok = ok && base.push_string(out, base.get_diag_code_string(md.diag.code))
		ok = ok && base.push_string(out, "]: ")
		ok = ok && base.push_string(out, md.diag.message)
		ok = ok && base.push_byte(out, '\n')
	}
	return ok
}

@(private = "package")
print_human_diags_stderr :: proc(diags: []Module_Diag, scratch: mem.Allocator) {
	if len(diags) == 0 {
		return
	}
	bb: base.Byte_Builder
	base.builder_init(&bb, scratch)
	_ = format_diags_human(diags, &bb)
	write_all_stderr(base.get_bytes(&bb))
}

@(private = "file")
push_mem_stats_json :: proc(bb: ^base.Byte_Builder, st: base.Memory_Stats) -> bool {
	ok := base.push_string(bb, "{\"live_bytes\":")
	ok = ok && base.push_u64(bb, u64(st.live_bytes))
	ok = ok && base.push_string(bb, ",\"reserved_bytes\":")
	ok = ok && base.push_u64(bb, u64(st.reserved_bytes))
	ok = ok && base.push_string(bb, ",\"committed_bytes\":")
	ok = ok && base.push_u64(bb, u64(st.committed_bytes))
	ok = ok && base.push_string(bb, ",\"unused_retained_bytes\":")
	ok = ok && base.push_u64(bb, u64(st.unused_retained_bytes))
	ok = ok && base.push_string(bb, ",\"reclaimable_bytes\":")
	ok = ok && base.push_u64(bb, u64(st.reclaimable_bytes))
	return ok && base.push_byte(bb, '}')
}

@(private = "file")
push_counters_json :: proc(bb: ^base.Byte_Builder, c: base.Work_Counters) -> bool {
	ok := base.push_string(bb, "{\"tokens_lexed\":")
	ok = ok && base.push_u64(bb, c.tokens_lexed)
	ok = ok && base.push_string(bb, ",\"ast_nodes_allocated\":")
	ok = ok && base.push_u64(bb, c.ast_nodes_allocated)
	ok = ok && base.push_string(bb, ",\"type_vars_created\":")
	ok = ok && base.push_u64(bb, c.type_vars_created)
	ok = ok && base.push_string(bb, ",\"unification_steps\":")
	ok = ok && base.push_u64(bb, c.unification_steps)
	ok = ok && base.push_string(bb, ",\"scc_passes\":")
	ok = ok && base.push_u64(bb, c.scc_passes)
	ok = ok && base.push_string(bb, ",\"core_ir_nodes\":")
	ok = ok && base.push_u64(bb, c.core_ir_nodes)
	ok = ok && base.push_string(bb, ",\"modules_checked\":")
	ok = ok && base.push_u64(bb, c.modules_checked)
	ok = ok && base.push_string(bb, ",\"modules_reparsed\":")
	ok = ok && base.push_u64(bb, c.modules_reparsed)
	ok = ok && base.push_string(bb, ",\"modules_reemitted\":")
	ok = ok && base.push_u64(bb, c.modules_reemitted)
	ok = ok && base.push_string(bb, ",\"compiler_heap_allocs\":")
	ok = ok && base.push_u64(bb, c.compiler_heap_allocs)
	ok = ok && base.push_string(bb, ",\"emitted_js_bytes\":")
	ok = ok && base.push_u64(bb, c.emitted_js_bytes)
	ok = ok && base.push_string(bb, ",\"emitted_runtime_helpers\":")
	ok = ok && base.push_u64(bb, c.emitted_runtime_helpers)
	ok = ok && base.push_string(bb, ",\"specialized_handler_calls\":")
	ok = ok && base.push_u64(bb, c.specialized_handler_calls)
	ok = ok && base.push_string(bb, ",\"unspecialized_handler_calls\":")
	ok = ok && base.push_u64(bb, c.unspecialized_handler_calls)
	ok = ok && base.push_string(bb, ",\"macro_invocations\":")
	ok = ok && base.push_u64(bb, c.macro_invocations)
	ok = ok && base.push_string(bb, ",\"macro_cache_hits\":")
	ok = ok && base.push_u64(bb, c.macro_cache_hits)
	ok = ok && base.push_string(bb, ",\"macro_rechecks\":")
	ok = ok && base.push_u64(bb, c.macro_rechecks)
	ok = ok && base.push_string(bb, ",\"macro_wasm_fuel_used\":")
	ok = ok && base.push_u64(bb, c.macro_wasm_fuel_used)
	ok = ok && base.push_string(bb, ",\"macro_ast_nodes_emitted\":")
	ok = ok && base.push_u64(bb, c.macro_ast_nodes_emitted)
	ok = ok && base.push_string(bb, ",\"macro_wasm_bytes_loaded\":")
	ok = ok && base.push_u64(bb, c.macro_wasm_bytes_loaded)
	return ok && base.push_byte(bb, '}')
}

format_stats_json :: proc(res: ^Compile_Result, out: ^base.Byte_Builder) -> bool {
	ok := base.push_string(out, "{\"ok\":")
	ok = ok && base.push_string(out, "true" if res.ok else "false")
	ok = ok && base.push_string(out, ",\"error_count\":")
	ok = ok && base.push_u64(out, u64(res.error_count))
	ok = ok && base.push_string(out, ",\"runtime_helpers\":")
	ok = ok && base.push_u64(out, u64(res.runtime_helpers))
	ok = ok && base.push_string(out, ",\"runtime_bytes\":")
	ok = ok && base.push_u64(out, u64(res.runtime_bytes))
	ok = ok && base.push_string(out, ",\"counters\":")
	ok = ok && push_counters_json(out, res.counters)
	ok = ok && base.push_string(out, ",\"memory\":{\"persistent\":")
	ok = ok && push_mem_stats_json(out, res.mem_stats.persistent)
	ok = ok && base.push_string(out, ",\"workspace\":")
	ok = ok && push_mem_stats_json(out, res.mem_stats.workspace)
	ok = ok && base.push_string(out, ",\"compilation\":")
	ok = ok && push_mem_stats_json(out, res.mem_stats.compilation)
	ok = ok && base.push_string(out, ",\"pass_scratch\":")
	ok = ok && push_mem_stats_json(out, res.mem_stats.pass_scratch)
	return ok && base.push_string(out, "}}\n")
}

find_diag_code_by_string :: proc(raw: string) -> (base.Diag_Code, bool) {
	return server.find_diag_code_by_string(raw)
}

get_diag_explanation :: proc(code: base.Diag_Code) -> string {
	return server.get_diag_explanation(code)
}

@(private = "file")
write_build_artifact :: proc(dir: string, name: string, data: []u8, alloc: mem.Allocator) -> bool {
	parts := [2]string{dir, name}
	full_path, j_err := os.join_path(parts[:], alloc)
	if j_err != nil {
		return false
	}
	if w_err := os.write_entire_file(full_path, data); w_err != nil {
		return false
	}
	return true
}

@(private = "file")
cmd_check :: proc(sess: ^Compile_Session, parsed: Cli_Args) -> int {
	p := parsed
	opts := Compile_Options{
		collect_edits = true,
		cfg_entries   = p.cfg_entries[:p.cfg_count],
		safe_mode     = p.safe_mode,
	}
	res := compile_file(sess, p.file_path, opts)
	if parsed.json_output {
		bb: base.Byte_Builder
		base.builder_init(&bb, sess.lifetimes.pass_scratch)
		_ = format_diags_json(res.diags, &bb)
		write_all_stdout(base.get_bytes(&bb))
	} else {
		print_human_diags_stderr(res.diags, sess.lifetimes.pass_scratch)
	}
	return 0 if (res.ok && res.error_count == 0) else 1
}

@(private = "file")
resolve_build_out_dir_and_stem :: proc(parsed: Cli_Args) -> (out_dir: string, stem: string) {
	out_dir = parsed.out_dir
	if len(out_dir) == 0 {
		out_dir = os.dir(parsed.file_path)
		if len(out_dir) == 0 {
			out_dir = "."
		}
	}
	stem = os.stem(parsed.file_path)
	if len(stem) == 0 {
		stem = "out"
	}
	return out_dir, stem
}

@(private = "file")
compute_cli_cfg_hash :: proc(p: ^Cli_Args) -> u64 {
	h := u64(14695981039346656037)
	if p.safe_mode {
		h = macro_host.fnv64_str(h, "safe=1;")
	}
	for kv in p.cfg_entries[:p.cfg_count] {
		h = macro_host.fnv64_str(h, kv.key)
		h = macro_host.fnv64_str(h, "=")
		h = macro_host.fnv64_str(h, kv.val)
		h = macro_host.fnv64_str(h, ";")
	}
	return h
}

@(private = "file")
build_js_target :: proc(
	sess: ^Compile_Session,
	parsed: Cli_Args,
	out_dir: string,
	stem: string,
) -> (res: Compile_Result, cache_hit: bool, exit_code: int) {
	p := parsed
	cfg_h := compute_cli_cfg_hash(&p)
	comp := sess.lifetimes.compilation
	js_name := fmt_concat2(comp, stem, ".mjs")
	map_name := fmt_concat2(comp, stem, ".mjs.map")
	dts_name := fmt_concat2(comp, stem, ".d.ts")
	dmts_name := fmt_concat2(comp, stem, ".d.mts")
	if !p.no_cache && build_cache_is_hit(
		sess, out_dir, stem, js_name, map_name, dts_name, dmts_name,
		p.file_path, p.virtual_clock, cfg_h,
	) {
		hit_res := Compile_Result{
			ok        = true,
			root_path = p.file_path,
			mem_stats = snapshot_mem_stats(sess),
		}
		return hit_res, true, 0
	}
	opts := Compile_Options{
		target          = .Js,
		emit_js         = true,
		emit_source_map = true,
		emit_dts        = true,
		need_core_ir    = true,
		virtual_clock   = p.virtual_clock,
		cfg_entries     = p.cfg_entries[:p.cfg_count],
		safe_mode       = p.safe_mode,
		js_file_name    = js_name,
	}
	res = compile_file(sess, p.file_path, opts)
	if !res.ok {
		return res, false, 1
	}
	if !os.is_directory(out_dir) {
		if m_err := os.make_directory_all(out_dir); m_err != nil {
			_, _ = os.write_string(os.stderr, "error: failed to create output directory\n")
			return res, false, 1
		}
	}
	scratch := sess.lifetimes.pass_scratch
	if !write_build_artifact(out_dir, js_name, res.js_bytes, scratch) ||
		!write_build_artifact(out_dir, map_name, res.map_bytes, scratch) ||
		!write_build_artifact(out_dir, dts_name, res.dts_bytes, scratch) ||
		!write_build_artifact(out_dir, dmts_name, res.dts_bytes, scratch) {
		_, _ = os.write_string(os.stderr, "error: failed to write build output file\n")
		return res, false, 1
	}
	if !p.no_cache {
		base.lifetimes_reset_scratch(&sess.lifetimes, false)
		_ = build_cache_write(
			out_dir, stem, p.file_path, p.virtual_clock, res.inputs, scratch, cfg_h,
		)
	}
	return res, false, 0
}

@(private = "file")
build_c_target :: proc(
	sess: ^Compile_Session,
	parsed: Cli_Args,
	out_dir: string,
	stem: string,
) -> (res: Compile_Result, cache_hit: bool, exit_code: int) {
	comp := sess.lifetimes.compilation
	c_name := fmt_concat2(comp, stem, ".c")
	p := parsed
	opts := Compile_Options{
		target       = .C,
		emit_c       = true,
		need_core_ir = true,
		cfg_entries  = p.cfg_entries[:p.cfg_count],
		safe_mode    = p.safe_mode,
		c_file_name  = c_name,
	}
	res = compile_file(sess, parsed.file_path, opts)
	if !res.ok {
		return res, false, 1
	}
	if !os.is_directory(out_dir) {
		if m_err := os.make_directory_all(out_dir); m_err != nil {
			_, _ = os.write_string(os.stderr, "error: failed to create output directory\n")
			return res, false, 1
		}
	}
	scratch := sess.lifetimes.pass_scratch
	if !write_build_artifact(out_dir, c_name, res.c_bytes, scratch) {
		_, _ = os.write_string(os.stderr, "error: failed to write build output file\n")
		return res, false, 1
	}
	return res, false, 0
}

build_with_cache :: proc(
	sess: ^Compile_Session,
	parsed: Cli_Args,
) -> (res: Compile_Result, cache_hit: bool, exit_code: int) {
	out_dir, stem := resolve_build_out_dir_and_stem(parsed)
	switch parsed.target {
	case .Js:
		return build_js_target(sess, parsed, out_dir, stem)
	case .C:
		return build_c_target(sess, parsed, out_dir, stem)
	}
	unreachable()
}

@(private = "file")
cmd_build :: proc(sess: ^Compile_Session, parsed: Cli_Args) -> int {
	res, _, rc := build_with_cache(sess, parsed)
	if rc != 0 {
		print_human_diags_stderr(res.diags, sess.lifetimes.pass_scratch)
		return rc
	}
	if parsed.print_stats {
		base.lifetimes_reset_scratch(&sess.lifetimes, false)
		sb: base.Byte_Builder
		base.builder_init(&sb, sess.lifetimes.pass_scratch)
		_ = format_stats_json(&res, &sb)
		write_all_stdout(base.get_bytes(&sb))
	}
	return 0
}

@(private = "file")
report_t0_outcome :: proc(
	mod: ^core_ir.Core_Module,
	t0_res: t0.T0_Result,
	scratch: mem.Allocator,
) -> int {
	switch t0_res.outcome {
	case .Ok:
		return 0
	case .Defect:
		bb: base.Byte_Builder
		base.builder_init(&bb, scratch)
		_ = base.push_string(&bb, "DEFECT(")
		_ = base.push_string(&bb, core_ir.DEFECT_KIND_NAMES[t0_res.defect_kind])
		_ = base.push_string(&bb, "): ")
		_ = base.push_string(&bb, t0_res.defect_msg)
		_ = base.push_byte(&bb, '\n')
		write_all_stderr(base.get_bytes(&bb))
		return 2
	case .Fuel_Exhausted:
		_, _ = os.write_string(os.stderr, "DEFECT(fuel_exhausted): evaluation fuel exhausted\n")
		return 2
	case .Stack_Overflow:
		_, _ = os.write_string(os.stderr, "DEFECT(stack_overflow): evaluation stack overflow\n")
		return 2
	case .Fail:
		bb: base.Byte_Builder
		base.builder_init(&bb, scratch)
		_ = base.push_string(&bb, "FAIL: ")
		_ = t0.write_val_show(mod, t0_res.error_val, &bb)
		_ = base.push_byte(&bb, '\n')
		write_all_stderr(base.get_bytes(&bb))
		return 3
	}
	unreachable()
}

@(private = "file")
resolve_eval_entry :: proc(res: ^Compile_Result, requested: string) -> (base.Func_Id, bool) {
	if len(requested) > 0 {
		return find_root_func_by_name(res, requested)
	}
	if fn_id, ok := find_root_func_by_name(res, "__exp_main"); ok {
		return fn_id, true
	}
	if fn_id, ok := find_root_func_by_name(res, "main"); ok {
		return fn_id, true
	}
	if fn_id, ok := find_root_func_by_name(res, "__module_main"); ok {
		return fn_id, true
	}
	return base.INVALID_FUNC, false
}

@(private = "file")
cmd_eval :: proc(sess: ^Compile_Session, parsed: Cli_Args) -> int {
	p := parsed
	opts := Compile_Options{
		need_core_ir = true,
		cfg_entries  = p.cfg_entries[:p.cfg_count],
		safe_mode    = p.safe_mode,
	}
	res := compile_file(sess, p.file_path, opts)
	if !res.ok {
		print_human_diags_stderr(res.diags, sess.lifetimes.pass_scratch)
		return 1
	}
	entry_fn, found := resolve_eval_entry(&res, parsed.entry_name)
	if !found {
		if len(parsed.entry_name) > 0 {
			_, _ = os.write_string(os.stderr, "error: entry function not found: ")
			_, _ = os.write_string(os.stderr, parsed.entry_name)
			_, _ = os.write_string(os.stderr, "\n")
			return 1
		}
		for td in res.core_mod.tests {
			base.virtual_arena_reset(&sess.lifetimes.workspace_arena)
			base.lifetimes_reset_scratch(&sess.lifetimes, false)
			out_buf: base.Byte_Builder
			base.builder_init(&out_buf, sess.lifetimes.workspace)
			t_res := t0.t0_eval_module(
				&res.core_mod, td.fn_id, sess.lifetimes.workspace,
				&out_buf, sess.lifetimes.pass_scratch,
			)
			write_all_stdout(base.get_bytes(&out_buf))
			if code := report_t0_outcome(&res.core_mod, t_res, sess.lifetimes.pass_scratch); code != 0 {
				return code
			}
		}
		return 0
	}
	out_buf: base.Byte_Builder
	base.builder_init(&out_buf, sess.lifetimes.workspace)
	t0_res := t0.t0_eval_module(
		&res.core_mod, entry_fn, sess.lifetimes.workspace,
		&out_buf, sess.lifetimes.pass_scratch,
	)
	write_all_stdout(base.get_bytes(&out_buf))
	return report_t0_outcome(&res.core_mod, t0_res, sess.lifetimes.pass_scratch)
}

@(private = "file")
cmd_sig :: proc(sess: ^Compile_Session, parsed: Cli_Args) -> int {
	res := compile_file(sess, parsed.file_path, Compile_Options{emit_sig = true})
	if !res.ok {
		print_human_diags_stderr(res.diags, sess.lifetimes.pass_scratch)
		return 1
	}
	if len(res.sig_text) > 0 {
		_, _ = os.write_string(os.stdout, res.sig_text)
	}
	return 0
}

@(private = "file")
cmd_fmt :: proc(sess: ^Compile_Session, parsed: Cli_Args) -> int {
	comp := sess.lifetimes.compilation
	scratch := sess.lifetimes.pass_scratch
	raw, r_err := os.read_entire_file(parsed.file_path, comp)
	if r_err != nil {
		_, _ = os.write_string(os.stderr, "error: cannot read source file\n")
		return 1
	}
	src := string(raw)
	formatted, fmt_ok := exp_fmt.format_source(src, comp, scratch)
	if !fmt_ok {
		_, _ = os.write_string(os.stderr, "error: cannot format file with syntax errors\n")
		return 1
	}
	if parsed.check_only {
		if formatted == src {
			return 0
		}
		_, _ = os.write_string(os.stderr, parsed.file_path)
		_, _ = os.write_string(os.stderr, ": not formatted\n")
		return 1
	}
	if parsed.write_in_place {
		if formatted != src {
			if w_err := os.write_entire_file(parsed.file_path, transmute([]u8)formatted); w_err != nil {
				_, _ = os.write_string(os.stderr, "error: failed to write formatted file\n")
				return 1
			}
		}
		return 0
	}
	_, _ = os.write_string(os.stdout, formatted)
	return 0
}

@(private = "file")
apply_macro_diag_edits :: proc(
	sess: ^Compile_Session,
	parsed: ^Cli_Args,
	src: string,
	alloc: mem.Allocator,
) -> string {
	opts := Compile_Options{
		collect_edits = true,
		cfg_entries   = parsed.cfg_entries[:parsed.cfg_count],
		safe_mode     = parsed.safe_mode,
	}
	res := compile_file(sess, parsed.file_path, opts)
	edits := make([dynamic]base.Text_Edit, alloc)
	for md in res.diags {
		if md.diag.code != .E0078_Macro_Diagnostic && md.diag.code != .W0011_Macro_Warning {
			continue
		}
		for ed in md.diag.edits {
			if int(ed.span.end_bytes) <= len(src) && ed.span.start_bytes <= ed.span.end_bytes {
				append(&edits, ed)
			}
		}
	}
	if len(edits) == 0 {
		return src
	}
	for i := 1; i < len(edits); i += 1 {
		cur := edits[i]
		j := i - 1
		for j >= 0 && edits[j].span.start_bytes > cur.span.start_bytes {
			edits[j + 1] = edits[j]
			j -= 1
		}
		edits[j + 1] = cur
	}
	sb: base.Byte_Builder
	base.builder_init(&sb, alloc)
	cursor: u32 = 0
	for ed in edits {
		if ed.span.start_bytes < cursor {
			continue
		}
		_ = base.push_string(&sb, src[cursor:ed.span.start_bytes])
		_ = base.push_string(&sb, ed.replacement)
		cursor = ed.span.end_bytes
	}
	if int(cursor) < len(src) {
		_ = base.push_string(&sb, src[cursor:])
	}
	return base.get_builder_string(&sb)
}

@(private = "package")
cmd_fix :: proc(sess: ^Compile_Session, parsed: Cli_Args) -> int {
	p := parsed
	comp := sess.lifetimes.compilation
	scratch := sess.lifetimes.pass_scratch
	raw, r_err := os.read_entire_file(p.file_path, comp)
	if r_err != nil {
		_, _ = os.write_string(os.stderr, "error: cannot read source file\n")
		return 1
	}
	src := string(raw)
	pre_fixed := apply_macro_diag_edits(sess, &p, src, comp)
	fixed, _, ok_f := server.fix_source_with_sema(pre_fixed, comp, comp, scratch)
	if !ok_f {
		_, _ = os.write_string(os.stderr, "error: cannot fix file with syntax errors\n")
		return 1
	}
	if parsed.check_only {
		if fixed == src {
			return 0
		}
		_, _ = os.write_string(os.stderr, parsed.file_path)
		_, _ = os.write_string(os.stderr, ": requires fixes\n")
		return 1
	}
	if parsed.write_in_place {
		if fixed != src {
			if w_err := os.write_entire_file(parsed.file_path, transmute([]u8)fixed); w_err != nil {
				_, _ = os.write_string(os.stderr, "error: failed to write fixed file\n")
				return 1
			}
		}
		return 0
	}
	_, _ = os.write_string(os.stdout, fixed)
	return 0
}

@(private = "file")
diff_macro_lock_files :: proc(
	old_text: string,
	new_text: string,
	json_out: bool,
	alloc: mem.Allocator,
) -> int {
	old_pol := macro_host.default_project_policy("")
	new_pol := macro_host.default_project_policy("")
	macro_host.parse_macro_lock(&old_pol, old_text, alloc)
	macro_host.parse_macro_lock(&new_pol, new_text, alloc)
	bb: base.Byte_Builder
	base.builder_init(&bb, alloc)
	if json_out {
		_ = base.push_byte(&bb, '[')
	}
	first := true
	for ne in new_pol.lock_entries {
		found := false
		for oe in old_pol.lock_entries {
			if oe.module_name == ne.module_name {
				found = true
				if oe.sha256_hex != ne.sha256_hex {
					if json_out {
						if !first { _ = base.push_byte(&bb, ',') }
						first = false
						_ = base.push_string(&bb, "{\"module\":")
						_ = base.push_json_string(&bb, ne.module_name)
						_ = base.push_string(&bb, ",\"kind\":\"macro_hash_changed\"}")
					} else {
						_ = base.push_string(&bb, "~ macro ")
						_ = base.push_string(&bb, ne.module_name)
						_ = base.push_string(&bb, ": sha256 changed\n")
					}
				}
				break
			}
		}
		if !found {
			if json_out {
				if !first { _ = base.push_byte(&bb, ',') }
				first = false
				_ = base.push_string(&bb, "{\"module\":")
				_ = base.push_json_string(&bb, ne.module_name)
				_ = base.push_string(&bb, ",\"kind\":\"macro_added\"}")
			} else {
				_ = base.push_string(&bb, "+ macro ")
				_ = base.push_string(&bb, ne.module_name)
				_ = base.push_byte(&bb, '\n')
			}
		}
	}
	if json_out {
		_ = base.push_string(&bb, "]\n")
	}
	write_all_stdout(base.get_bytes(&bb))
	return 0
}

@(private = "file")
cmd_diff :: proc(sess: ^Compile_Session, parsed: Cli_Args) -> int {
	comp := sess.lifetimes.compilation
	scratch := sess.lifetimes.pass_scratch
	old_raw, err1 := os.read_entire_file(parsed.file_path, comp)
	if err1 != nil {
		_, _ = os.write_string(os.stderr, "error: cannot read old file\n")
		return 1
	}
	new_raw, err2 := os.read_entire_file(parsed.file_path_2, comp)
	if err2 != nil {
		_, _ = os.write_string(os.stderr, "error: cannot read new file\n")
		return 1
	}
	if strings.has_suffix(parsed.file_path, ".lock") ||
		strings.has_suffix(parsed.file_path_2, ".lock") {
		return diff_macro_lock_files(string(old_raw), string(new_raw), parsed.json_output, comp)
	}
	diffs, ok_d := incremental.diff_sources(string(old_raw), string(new_raw), comp, scratch)
	if !ok_d {
		_, _ = os.write_string(os.stderr, "error: failed to typecheck input files for diff\n")
		return 1
	}
	bb: base.Byte_Builder
	base.builder_init(&bb, scratch)
	if !incremental.format_authority_diff(diffs, &bb, parsed.json_output) {
		return 1
	}
	if parsed.json_output {
		_ = base.push_byte(&bb, '\n')
	}
	write_all_stdout(base.get_bytes(&bb))
	return 0
}

@(private = "file")
cmd_test :: proc(sess: ^Compile_Session, parsed: Cli_Args) -> int {
	res := compile_file(sess, parsed.file_path, Compile_Options{need_core_ir = true})
	if !res.ok {
		print_human_diags_stderr(res.diags, sess.lifetimes.pass_scratch)
		return 1
	}
	passed: u32 = 0
	failed: u32 = 0
	for td in res.core_mod.tests {
		base.virtual_arena_reset(&sess.lifetimes.workspace_arena)
		base.lifetimes_reset_scratch(&sess.lifetimes, false)
		out_buf: base.Byte_Builder
		base.builder_init(&out_buf, sess.lifetimes.workspace)
		t_res := t0.t0_eval_module(
			&res.core_mod, td.fn_id, sess.lifetimes.workspace,
			&out_buf, sess.lifetimes.pass_scratch,
		)
		tname := base.get_interned_string(&sess.interner, td.name)
		line_buf: base.Byte_Builder
		base.builder_init(&line_buf, sess.lifetimes.pass_scratch)
		if t_res.outcome == .Ok {
			passed += 1
			_ = base.push_string(&line_buf, "PASS ")
			_ = base.push_string(&line_buf, tname)
			_ = base.push_byte(&line_buf, '\n')
			write_all_stdout(base.get_bytes(&line_buf))
		} else {
			failed += 1
			_ = base.push_string(&line_buf, "FAIL ")
			_ = base.push_string(&line_buf, tname)
			_ = base.push_byte(&line_buf, '\n')
			write_all_stdout(base.get_bytes(&line_buf))
			_ = report_t0_outcome(&res.core_mod, t_res, sess.lifetimes.pass_scratch)
		}
	}
	sum_buf: base.Byte_Builder
	base.builder_init(&sum_buf, sess.lifetimes.pass_scratch)
	_ = base.push_u64(&sum_buf, u64(passed))
	_ = base.push_string(&sum_buf, " passed, ")
	_ = base.push_u64(&sum_buf, u64(failed))
	_ = base.push_string(&sum_buf, " failed (")
	_ = base.push_u64(&sum_buf, u64(passed + failed))
	_ = base.push_string(&sum_buf, " total)\n")
	write_all_stdout(base.get_bytes(&sum_buf))
	return 0 if failed == 0 else 1
}

@(private = "file")
write_one_explanation :: proc(code: base.Diag_Code) {
	_, _ = os.write_string(os.stdout, base.get_diag_code_string(code))
	_, _ = os.write_string(os.stdout, ": ")
	_, _ = os.write_string(os.stdout, get_diag_explanation(code))
	_, _ = os.write_string(os.stdout, "\n")
}

@(private = "file")
cmd_explain :: proc(sess: ^Compile_Session, parsed: Cli_Args) -> int {
	if code, ok := find_diag_code_by_string(parsed.explain_target); ok {
		write_one_explanation(code)
		return 0
	}
	if os.is_file(parsed.explain_target) {
		res := compile_file(sess, parsed.explain_target, Compile_Options{collect_edits = true})
		if len(res.diags) == 0 {
			_, _ = os.write_string(os.stdout, "No diagnostics reported.\n")
			return 0
		}
		seen: [base.Diag_Code]bool
		for md in res.diags {
			if !seen[md.diag.code] {
				seen[md.diag.code] = true
				write_one_explanation(md.diag.code)
			}
		}
		return 0
	}
	_, _ = os.write_string(os.stderr, "error: unknown diagnostic code or file: ")
	_, _ = os.write_string(os.stderr, parsed.explain_target)
	_, _ = os.write_string(os.stderr, "\n")
	return 1
}

@(private = "file")
cmd_stats :: proc(sess: ^Compile_Session, parsed: Cli_Args) -> int {
	p := parsed
	cfg_h := compute_cli_cfg_hash(&p)
	out_dir, stem := resolve_build_out_dir_and_stem(p)
	comp := sess.lifetimes.compilation
	js_name := fmt_concat2(comp, stem, ".mjs")
	map_name := fmt_concat2(comp, stem, ".mjs.map")
	dts_name := fmt_concat2(comp, stem, ".d.ts")
	dmts_name := fmt_concat2(comp, stem, ".d.mts")
	res: Compile_Result
	if p.incremental && build_cache_is_hit(
		sess, out_dir, stem, js_name, map_name, dts_name, dmts_name, p.file_path, false, cfg_h,
	) {
		res = Compile_Result{
			ok        = true,
			root_path = p.file_path,
			mem_stats = snapshot_mem_stats(sess),
		}
	} else {
		opts := Compile_Options{
			emit_js         = true,
			emit_source_map = true,
			emit_dts        = true,
			need_core_ir    = true,
			cfg_entries     = p.cfg_entries[:p.cfg_count],
			safe_mode       = p.safe_mode,
			js_file_name    = js_name,
		}
		res = compile_file(sess, p.file_path, opts)
	}
	sb: base.Byte_Builder
	base.builder_init(&sb, sess.lifetimes.pass_scratch)
	_ = format_stats_json(&res, &sb)
	write_all_stdout(base.get_bytes(&sb))
	return 0 if res.ok else 1
}

@(private = "file")
cmd_inspect :: proc(sess: ^Compile_Session, parsed: Cli_Args) -> int {
	comp := sess.lifetimes.compilation
	scratch := sess.lifetimes.pass_scratch
	raw, r_err := os.read_entire_file(parsed.file_path, comp)
	if r_err != nil {
		_, _ = os.write_string(os.stderr, "error: cannot read source file\n")
		return 1
	}
	opts := inspect.Inspect_Options{
		virtual_clock = parsed.virtual_clock,
		run_t0        = parsed.run_t0,
		emit_c        = !parsed.no_c,
		emit_core_ir  = parsed.core_ir,
	}
	out_buf: base.Byte_Builder
	base.builder_init(&out_buf, sess.lifetimes.workspace)
	if !inspect.inspect_source_json(string(raw), opts, &out_buf, comp, scratch) {
		_, _ = os.write_string(os.stderr, "error: failed to inspect source file\n")
		return 1
	}
	_ = base.push_byte(&out_buf, '\n')
	write_all_stdout(base.get_bytes(&out_buf))
	return 0
}

@(private = "file")
cmd_run_server :: proc(is_mcp: bool, safe_mode: bool) -> int {
	bridge: Lsp_Macro_Bridge
	if lsp_macro_bridge_init(&bridge, safe_mode) {
		defer lsp_macro_bridge_destroy(&bridge)
		if is_mcp {
			return server.run_mcp_stdio(collect_lsp_macro_diagnostics, &bridge)
		}
		return server.run_lsp_stdio(collect_lsp_macro_diagnostics, &bridge)
	}
	return server.run_mcp_stdio() if is_mcp else server.run_lsp_stdio()
}

run_cli :: proc(args: []string) -> int {
	parsed := parse_cli_args(args)
	if len(parsed.parse_error) > 0 {
		_, _ = os.write_string(os.stderr, "error: ")
		_, _ = os.write_string(os.stderr, parsed.parse_error)
		_, _ = os.write_string(os.stderr, "\n")
		return 1
	}
	if parsed.cmd == .Help {
		write_help_text()
		return 0
	}
	if parsed.cmd == .Version {
		_, _ = os.write_string(os.stdout, "exp ")
		_, _ = os.write_string(os.stdout, EXP_VERSION)
		_, _ = os.write_string(os.stdout, "\n")
		return 0
	}
	if parsed.cmd == .Lsp || parsed.cmd == .Mcp {
		return cmd_run_server(parsed.cmd == .Mcp, parsed.safe_mode)
	}
	sess: Compile_Session
	if !session_init(&sess) {
		_, _ = os.write_string(os.stderr, "error: failed to initialize compiler session\n")
		return 1
	}
	defer session_destroy(&sess)
	rc: int = 1
	switch parsed.cmd {
	case .Check:
		rc = cmd_check(&sess, parsed)
	case .Build:
		rc = cmd_build(&sess, parsed)
	case .Eval:
		rc = cmd_eval(&sess, parsed)
	case .Sig:
		rc = cmd_sig(&sess, parsed)
	case .Test:
		rc = cmd_test(&sess, parsed)
	case .Explain:
		rc = cmd_explain(&sess, parsed)
	case .Stats:
		rc = cmd_stats(&sess, parsed)
	case .Fmt:
		rc = cmd_fmt(&sess, parsed)
	case .Fix:
		rc = cmd_fix(&sess, parsed)
	case .Diff:
		rc = cmd_diff(&sess, parsed)
	case .Inspect:
		rc = cmd_inspect(&sess, parsed)
	case .Expand:
		rc = cmd_expand(&sess, parsed)
	case .Macro_Build:
		rc = cmd_macro_build(&sess, parsed)
	case .None, .Help, .Version, .Lsp, .Mcp:
		rc = 1
	}
	return rc
}
