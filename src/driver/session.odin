package driver

import "core:hash/xxhash"
import "core:mem"
import "core:os"
import "core:strings"
import "exp:ast"
import "exp:base"
import "exp:c_backend"
import "exp:core_ir"
import exp_fmt "exp:fmt"
import "exp:incremental"
import "exp:js_backend"
import "exp:lexer"
import "exp:macro_host"
import "exp:parser"
import "exp:sema"

EXP_VERSION        :: "0.1.0"
MAX_IMPORT_MODULES :: u32(1024)
MAX_IMPORT_DEPTH   :: u32(128)
INVALID_MOD_IDX    :: u32(max(u32))

Backend_Target :: enum u8 {
	Js,
	C,
}

Compile_Options :: struct {
	target:              Backend_Target,
	emit_js:             bool,
	emit_c:              bool,
	emit_source_map:     bool,
	emit_dts:            bool,
	emit_sig:            bool,
	emit_expanded:       bool,
	need_core_ir:        bool,
	virtual_clock:       bool,
	include_tests:       bool,
	collect_edits:       bool,
	safe_mode:           bool,
	cfg_entries:         []macro_host.Config_KV,
	js_file_name:        string,
	c_file_name:         string,
	override_abs_path:   string,
	override_source:     string,
	has_source_override: bool,
}

Build_Input_Hash :: struct {
	abs_path:     string,
	content_hash: u64,
}

Module_Diag :: struct {
	file_path: string,
	source:    string,
	diag:      base.Diagnostic,
}

Session_Mem_Stats :: struct {
	persistent:   base.Memory_Stats,
	workspace:    base.Memory_Stats,
	compilation:  base.Memory_Stats,
	pass_scratch: base.Memory_Stats,
}

Compile_Result :: struct {
	ok:              bool,
	diags:           []Module_Diag,
	error_count:     u32,
	counters:        base.Work_Counters,
	mem_stats:       Session_Mem_Stats,
	core_mod:        core_ir.Core_Module,
	has_core_mod:    bool,
	root_func_start: u32,
	root_source:     string,
	root_path:       string,
	expanded_source: string,
	inputs:          []Build_Input_Hash,
	sig_text:        string,
	js_bytes:        []u8,
	c_bytes:         []u8,
	map_bytes:       []u8,
	dts_bytes:       []u8,
	runtime_helpers: u32,
	runtime_bytes:   u32,
}

Compile_Session :: struct {
	lifetimes:      base.Lifetime_Allocators,
	interner:       base.String_Interner,
	macro_engine:   macro_host.Macro_Host_Engine,
	macro_cache:    macro_host.Macro_Cache,
	macro_deps:     [dynamic]string,
	has_macro_host: bool,
	initialized:    bool,
}

@(private = "package")
Import_Edge :: struct {
	raw_path:   string,
	alias_name: string,
	span:       base.Byte_Span,
	target_idx: u32,
}

@(private = "package")
Loaded_Module :: struct {
	module_id:    base.Module_Id,
	abs_path:     string,
	display_path: string,
	module_name:     base.Str_Id,
	source:          string,
	raw_source_hash: u64,
	ast_mod:         ast.Ast_Module,
	has_ast:      bool,
	local_intr:   lexer.Local_Interner,
	str_buf:      base.Byte_Builder,
	diags:        base.Diag_List,
	imports:      []Import_Edge,
	visit_state:  u8,
	sema_ctx:     sema.Sema,
	has_sema:     bool,
	core_builder: core_ir.Core_Builder,
	core_mod:     core_ir.Core_Module,
	has_core:     bool,
}

@(private = "file")
Load_Frame :: struct {
	mod_idx:   u32,
	next_edge: u32,
}

@(private = "file")
Link_Mod_Maps :: struct {
	type_base:    u32,
	fields_base:  u32,
	ctors_base:   u32,
	effect_base:  u32,
	handler_base: u32,
	node_base:    u32,
	int_base:     u32,
	float_base:   u32,
	str_base:     u32,
	func_start:   u32,
	type_remap:   []base.Type_Id,
	func_map:     []base.Func_Id,
	global_map:   []core_ir.Global_Id,
	local_map:    []core_ir.Local_Id,
	ext_map:      []core_ir.Extern_Id,
	ext_to_fn:    []base.Func_Id,
}

session_init :: proc(sess: ^Compile_Session) -> bool {
	assert(sess != nil)
	sess^ = {}
	if err := base.lifetimes_init(&sess.lifetimes); err != nil {
		return false
	}
	base.interner_init(&sess.interner, sess.lifetimes.persistent)
	sess.initialized = true
	return true
}

session_reset_compilation :: proc(sess: ^Compile_Session, decommit := true) {
	assert(sess != nil)
	if !sess.initialized {
		return
	}
	if decommit && sess.has_macro_host {
		macro_host.macro_host_decommit_idle(&sess.macro_engine)
	}
	base.lifetimes_reset_compilation(&sess.lifetimes, decommit)
}

session_destroy :: proc(sess: ^Compile_Session) {
	assert(sess != nil)
	if !sess.initialized {
		return
	}
	if sess.has_macro_host {
		macro_host.macro_cache_destroy(&sess.macro_cache)
		macro_host.macro_host_destroy(&sess.macro_engine)
	}
	base.interner_destroy(&sess.interner)
	base.lifetimes_destroy(&sess.lifetimes)
	sess^ = {}
}

snapshot_mem_stats :: proc(sess: ^Compile_Session) -> Session_Mem_Stats {
	assert(sess != nil)
	if !sess.initialized {
		return {}
	}
	return Session_Mem_Stats{
		persistent   = base.virtual_arena_stats(&sess.lifetimes.persistent_arena),
		workspace    = base.virtual_arena_stats(&sess.lifetimes.workspace_arena),
		compilation  = base.virtual_arena_stats(&sess.lifetimes.compilation_arena),
		pass_scratch = base.virtual_arena_stats(&sess.lifetimes.pass_scratch_arena),
	}
}

find_root_func_by_name :: proc(res: ^Compile_Result, name: string) -> (base.Func_Id, bool) {
	assert(res != nil)
	if !res.has_core_mod || res.core_mod.interner == nil {
		return base.INVALID_FUNC, false
	}
	sym, ok := base.find_string(res.core_mod.interner, name)
	if !ok {
		return base.INVALID_FUNC, false
	}
	start := res.root_func_start
	if start == 0 {
		start = 1
	}
	for i := start; int(i) < len(res.core_mod.funcs); i += 1 {
		if res.core_mod.funcs[i].name == sym {
			return res.core_mod.funcs[i].id, true
		}
	}
	return base.INVALID_FUNC, false
}

@(private = "package")
alloc_zero_slice :: proc(
	alloc: mem.Allocator,
	$T: typeid,
	count: u32,
) -> ([]T, bool) {
	if count == 0 {
		return nil, true
	}
	bytes, ok := base.checked_mul_u32(count, u32(size_of(T)))
	if !ok {
		return nil, false
	}
	raw, err := alloc.procedure(alloc.data, .Alloc, int(bytes), align_of(T), nil, 0)
	if err != nil {
		return nil, false
	}
	return ([^]T)(raw_data(raw))[:count], true
}

@(private = "package")
clone_str_in :: proc(alloc: mem.Allocator, s: string) -> (string, bool) {
	if len(s) == 0 {
		return "", true
	}
	buf, ok := alloc_zero_slice(alloc, u8, u32(len(s)))
	if !ok {
		return "", false
	}
	copy(buf, s)
	return string(buf), true
}

@(private = "package")
fmt_concat2 :: proc(alloc: mem.Allocator, a: string, b: string) -> string {
	bb: base.Byte_Builder
	base.builder_init(&bb, alloc)
	_ = base.push_string(&bb, a)
	_ = base.push_string(&bb, b)
	return base.get_builder_string(&bb)
}

@(private = "package")
resolve_abs_path :: proc(raw_path: string, alloc: mem.Allocator) -> (string, bool) {
	abs_p, err := os.get_absolute_path(raw_path, alloc)
	if err != nil {
		return raw_path, false
	}
	cleaned, c_err := os.clean_path(abs_p, alloc)
	if c_err != nil {
		return abs_p, true
	}
	return cleaned, true
}

@(private = "file")
locate_candidate_in_ancestors :: proc(
	importer_abs: string,
	cands: []string,
	alloc: mem.Allocator,
) -> (string, bool) {
	cur := os.dir(importer_abs)
	if len(cur) == 0 {
		cur = "."
	}
	for step := 0; step < 12; step += 1 {
		for sub in cands {
			parts := [2]string{cur, sub}
			if cand, err := os.join_path(parts[:], alloc); err == nil {
				if abs_c, ok := resolve_abs_path(cand, alloc);
					ok && os.exists(abs_c) && !os.is_directory(abs_c) {
					return abs_c, true
				}
			}
		}
		parent := os.dir(cur)
		if len(parent) == 0 || parent == cur {
			break
		}
		cur = parent
	}
	if exe_p, e_err := os.get_executable_path(alloc); e_err == nil {
		exe_root := os.dir(os.dir(exe_p))
		for sub in cands {
			parts := [2]string{exe_root, sub}
			if cand, err := os.join_path(parts[:], alloc); err == nil {
				if abs_c, ok := resolve_abs_path(cand, alloc);
					ok && os.exists(abs_c) && !os.is_directory(abs_c) {
					return abs_c, true
				}
			}
		}
	}
	return "", false
}

@(private = "file")
resolve_stdlib_import :: proc(
	importer_abs: string,
	raw_import: string,
	alloc: mem.Allocator,
) -> (string, bool) {
	rel := ""
	if strings.has_prefix(raw_import, "web/") {
		rel = raw_import
	} else if strings.has_prefix(raw_import, "stdlib/") {
		rel = raw_import[len("stdlib/"):]
	} else if strings.has_prefix(raw_import, "std/") {
		rel = raw_import[len("std/"):]
	} else {
		return "", false
	}
	rel = strings.trim_right(rel, "/")
	if len(rel) == 0 {
		return "", false
	}
	cands: [2]string
	ncands := 0
	if strings.has_suffix(rel, ".exp") {
		cands[0] = strings.concatenate({"stdlib/", rel}, alloc)
		ncands = 1
	} else {
		cands[0] = strings.concatenate({"stdlib/", rel, ".exp"}, alloc)
		cands[1] = strings.concatenate({"stdlib/", rel, "/mod.exp"}, alloc)
		ncands = 2
	}
	return locate_candidate_in_ancestors(importer_abs, cands[:ncands], alloc)
}

@(private = "file")
resolve_package_import :: proc(
	importer_abs: string,
	raw_import: string,
	alloc: mem.Allocator,
) -> (string, bool) {
	cands: [2]string
	ncands := 0
	if strings.has_prefix(raw_import, "exp/") {
		pkg := strings.trim_right(strings.trim_left(raw_import[len("exp/"):], "/"), "/")
		if len(pkg) == 0 {
			return "", false
		}
		if strings.has_suffix(pkg, ".exp") {
			cands[0] = strings.concatenate({"packages/exp_", pkg}, alloc)
			ncands = 1
		} else if !strings.contains(pkg, "/") {
			cands[0] = strings.concatenate({"packages/exp_", pkg, "/mod.exp"}, alloc)
			cands[1] = strings.concatenate({"packages/exp_", pkg, ".exp"}, alloc)
			ncands = 2
		} else {
			cands[0] = strings.concatenate({"packages/exp_", pkg, ".exp"}, alloc)
			cands[1] = strings.concatenate({"packages/exp_", pkg, "/mod.exp"}, alloc)
			ncands = 2
		}
	} else if strings.has_prefix(raw_import, "packages/") {
		pkg := strings.trim_right(raw_import, "/")
		after := pkg[len("packages/"):]
		if len(after) == 0 {
			return "", false
		}
		if strings.has_suffix(pkg, ".exp") {
			cands[0] = pkg
			ncands = 1
		} else if strings.contains(after, "/") {
			cands[0] = strings.concatenate({pkg, ".exp"}, alloc)
			cands[1] = strings.concatenate({pkg, "/mod.exp"}, alloc)
			ncands = 2
		} else {
			cands[0] = strings.concatenate({pkg, "/mod.exp"}, alloc)
			cands[1] = strings.concatenate({pkg, ".exp"}, alloc)
			ncands = 2
		}
	} else {
		return "", false
	}
	return locate_candidate_in_ancestors(importer_abs, cands[:ncands], alloc)
}

@(private = "file")
resolve_import_path :: proc(
	importer_abs: string,
	raw_import: string,
	alloc: mem.Allocator,
) -> (string, bool) {
	with_ext := raw_import
	if !strings.has_suffix(raw_import, ".exp") {
		with_ext = fmt_concat2(alloc, raw_import, ".exp")
	}
	joined := with_ext
	is_abs := len(with_ext) > 0 && (with_ext[0] == '/' || with_ext[0] == '\\')
	if !is_abs {
		base_dir := os.dir(importer_abs)
		if len(base_dir) == 0 {
			base_dir = "."
		}
		parts := [2]string{base_dir, with_ext}
		j, j_err := os.join_path(parts[:], alloc)
		if j_err != nil {
			return "", false
		}
		joined = j
	}
	res, ok := resolve_abs_path(joined, alloc)
	if ok && os.exists(res) && !os.is_directory(res) {
		return res, true
	}
	if !is_abs {
		if std_res, std_ok := resolve_stdlib_import(importer_abs, raw_import, alloc); std_ok {
			return std_res, true
		}
		if pkg_res, pkg_ok := resolve_package_import(importer_abs, raw_import, alloc); pkg_ok {
			return pkg_res, true
		}
	}
	return res, ok
}

@(private = "file")
decode_import_str :: proc(m: ^Loaded_Module, str_node: base.Node_Id) -> string {
	if str_node == base.INVALID_NODE {
		return ""
	}
	if ast.ast_get_kind(&m.ast_mod, str_node) != .Lit_String {
		return ""
	}
	sd := ast.ast_get_data(&m.ast_mod, str_node)
	sf := ast.ast_get_flags(&m.ast_mod, str_node)
	if .In_Str_Arena in sf {
		return ast.ast_get_str(&m.ast_mod, base.make_byte_span(sd.a, sd.b))
	}
	if int(sd.a) <= len(m.source) && int(sd.b) <= len(m.source) && sd.a <= sd.b {
		return m.source[sd.a:sd.b]
	}
	return ""
}

@(private = "file")
extract_module_imports :: proc(m: ^Loaded_Module, comp_alloc: mem.Allocator) {
	if !m.has_ast || m.ast_mod.root == base.INVALID_NODE {
		return
	}
	rd := ast.ast_get_data(&m.ast_mod, m.ast_mod.root)
	items := ast.ast_get_extra_slice(&m.ast_mod, rd.a, rd.b)
	count: u32 = 0
	for raw in items {
		nid := base.Node_Id(raw)
		if ast.ast_get_kind(&m.ast_mod, nid) == .Import_Decl {
			count += 1
		}
	}
	if count == 0 {
		return
	}
	edges, ok := alloc_zero_slice(comp_alloc, Import_Edge, count)
	if !ok {
		return
	}
	out_idx: u32 = 0
	for raw in items {
		nid := base.Node_Id(raw)
		if ast.ast_get_kind(&m.ast_mod, nid) != .Import_Decl {
			continue
		}
		id := ast.ast_get_data(&m.ast_mod, nid)
		raw_txt := decode_import_str(m, base.Node_Id(id.b))
		if len(raw_txt) == 0 {
			continue
		}
		alias_txt := ""
		if base.Str_Id(id.a) != base.INVALID_STR {
			raw_al := lexer.get_interned_slice(&m.local_intr, base.Str_Id(id.a))
			if copied, aok := clone_str_in(comp_alloc, raw_al); aok {
				alias_txt = copied
			}
		}
		edges[out_idx] = Import_Edge{
			raw_path   = raw_txt,
			alias_name = alias_txt,
			span       = ast.ast_get_span(&m.ast_mod, nid),
			target_idx = INVALID_MOD_IDX,
		}
		out_idx += 1
	}
	m.imports = edges[:out_idx]
}

@(private = "file")
load_and_parse_module :: proc(
	sess: ^Compile_Session,
	m: ^Loaded_Module,
	abs_path: string,
	display_path: string,
	mod_id: base.Module_Id,
	opts: Compile_Options,
	counters: ^base.Work_Counters,
) -> bool {
	comp := sess.lifetimes.compilation
	m^ = Loaded_Module{
		module_id    = mod_id,
		abs_path     = abs_path,
		display_path = display_path,
	}
	base.diag_list_init(&m.diags, comp)
	stem := os.stem(display_path)
	if len(stem) == 0 {
		stem = "main"
	}
	m.module_name, _ = base.intern_string(&sess.interner, stem)
	raw_bytes: []u8
	if opts.has_source_override && abs_path == opts.override_abs_path {
		cloned, ok_c := clone_str_in(comp, opts.override_source)
		if !ok_c {
			return false
		}
		raw_bytes = transmute([]u8)cloned
	} else {
		rb, r_err := os.read_entire_file(abs_path, comp)
		if r_err != nil {
			return false
		}
		raw_bytes = rb
	}
	if len(raw_bytes) > int(base.MAX_SOURCE_BYTES) {
		_ = base.push_diag(&m.diags, base.Diagnostic{
			code     = .E0023_Max_Source_Size_Exceeded,
			severity = .Error,
			message  = "source file exceeds maximum supported size",
		})
		return true
	}
	m.source = string(raw_bytes)
	m.raw_source_hash = xxhash.XXH3_64(raw_bytes) if len(raw_bytes) > 0 else 0
	if err := ast.ast_module_init(&m.ast_mod, u32(len(m.source)), false, false); err != nil {
		_ = base.push_diag(&m.diags, base.Diagnostic{
			code     = .E0028_Max_Capacity_Exceeded,
			severity = .Error,
			message  = "failed to allocate AST module",
		})
		return true
	}
	m.has_ast = true
	lexer.local_interner_init(&m.local_intr, comp)
	base.builder_init(&m.str_buf, comp)
	_ = parser.parse_module(
		m.source, &m.ast_mod, &m.local_intr, &m.str_buf,
		&m.diags, counters, sess.lifetimes.pass_scratch, false,
	)
	base.lifetimes_reset_scratch(&sess.lifetimes, false)
	extract_module_imports(m, comp)
	return true
}

@(private = "file")
find_loaded_module_by_path :: proc(mods: []Loaded_Module, abs_path: string) -> (u32, bool) {
	for i := u32(0); int(i) < len(mods); i += 1 {
		if mods[i].abs_path == abs_path {
			return i, true
		}
	}
	return INVALID_MOD_IDX, false
}

@(private = "file")
step_load_import_edge :: proc(
	sess: ^Compile_Session,
	mods: []Loaded_Module,
	mod_count: ^u32,
	stack: []Load_Frame,
	stack_len: ^u32,
	cur_idx: u32,
	edge: ^Import_Edge,
	opts: Compile_Options,
	counters: ^base.Work_Counters,
) {
	comp := sess.lifetimes.compilation
	cur := &mods[cur_idx]
	dep_abs, p_ok := resolve_import_path(cur.abs_path, edge.raw_path, comp)
	if !p_ok {
		_ = base.push_diag(&cur.diags, base.Diagnostic{
			code     = .E0020_Invalid_Import_Declaration,
			severity = .Error,
			span     = edge.span,
			message  = fmt_concat2(comp, "invalid import path: ", edge.raw_path),
		})
		return
	}
	if existing, found := find_loaded_module_by_path(mods[:mod_count^], dep_abs); found {
		if mods[existing].visit_state == 1 {
			_ = base.push_diag(&cur.diags, base.Diagnostic{
				code     = .E0020_Invalid_Import_Declaration,
				severity = .Error,
				span     = edge.span,
				message  = fmt_concat2(comp, "import cycle detected for: ", edge.raw_path),
			})
			return
		}
		edge.target_idx = existing
		return
	}
	if mod_count^ >= MAX_IMPORT_MODULES {
		_ = base.push_diag(&cur.diags, base.Diagnostic{
			code = .E0028_Max_Capacity_Exceeded, severity = .Error, span = edge.span,
			message = "maximum imported module count exceeded",
		})
		return
	}
	if stack_len^ >= MAX_IMPORT_DEPTH {
		_ = base.push_diag(&cur.diags, base.Diagnostic{
			code = .E0026_Max_Nesting_Depth_Exceeded, severity = .Error, span = edge.span,
			message = "maximum import nesting depth exceeded",
		})
		return
	}
	dep_idx := mod_count^
	dep_id := base.Module_Id(dep_idx + 1)
	if !load_and_parse_module(sess, &mods[dep_idx], dep_abs, dep_abs, dep_id, opts, counters) {
		_ = base.push_diag(&cur.diags, base.Diagnostic{
			code     = .E0020_Invalid_Import_Declaration,
			severity = .Error,
			span     = edge.span,
			message  = fmt_concat2(comp, "cannot load imported module: ", edge.raw_path),
		})
		return
	}
	mod_count^ += 1
	edge.target_idx = dep_idx
	mods[dep_idx].visit_state = 1
	stack[stack_len^] = Load_Frame{mod_idx = dep_idx, next_edge = 0}
	stack_len^ += 1
}

@(private = "package")
Module_Graph :: struct {
	mods:       []Loaded_Module,
	mod_count:  u32,
	topo:       []u32,
	topo_count: u32,
}

@(private = "file")
load_module_graph :: proc(
	sess: ^Compile_Session,
	entry_path: string,
	opts: Compile_Options,
	counters: ^base.Work_Counters,
) -> (Module_Graph, bool) {
	comp := sess.lifetimes.compilation
	first_mod, fm_ok := alloc_zero_slice(comp, Loaded_Module, 1)
	first_topo, ft_ok := alloc_zero_slice(comp, u32, 1)
	if !fm_ok || !ft_ok {
		return {}, false
	}
	abs_entry, _ := resolve_abs_path(entry_path, comp)
	disp_entry, _ := clone_str_in(comp, entry_path)
	if !load_and_parse_module(
		sess, &first_mod[0], abs_entry, disp_entry, base.Module_Id(1), opts, counters,
	) {
		_ = base.push_diag(&first_mod[0].diags, base.Diagnostic{
			code     = .E0020_Invalid_Import_Declaration,
			severity = .Error,
			message  = fmt_concat2(comp, "cannot read source file: ", entry_path),
		})
		first_topo[0] = 0
		return Module_Graph{mods = first_mod, mod_count = 1, topo = first_topo, topo_count = 1}, false
	}
	if len(first_mod[0].imports) == 0 {
		first_mod[0].visit_state = 2
		first_topo[0] = 0
		return Module_Graph{mods = first_mod, mod_count = 1, topo = first_topo, topo_count = 1}, true
	}
	mods, m_ok := alloc_zero_slice(comp, Loaded_Module, MAX_IMPORT_MODULES)
	topo, t_ok := alloc_zero_slice(comp, u32, MAX_IMPORT_MODULES)
	stack, s_ok := alloc_zero_slice(comp, Load_Frame, MAX_IMPORT_DEPTH)
	if !m_ok || !t_ok || !s_ok {
		return {}, false
	}
	mods[0] = first_mod[0]
	mod_count: u32 = 1
	topo_count: u32 = 0
	mods[0].visit_state = 1
	stack[0] = Load_Frame{mod_idx = 0, next_edge = 0}
	stack_len: u32 = 1
	max_steps := MAX_IMPORT_MODULES * 64
	for steps := u32(0); stack_len > 0 && steps < max_steps; steps += 1 {
		frame := &stack[stack_len - 1]
		cur := &mods[frame.mod_idx]
		if frame.next_edge < u32(len(cur.imports)) {
			e_idx := frame.next_edge
			frame.next_edge += 1
			step_load_import_edge(
				sess, mods, &mod_count, stack, &stack_len,
				frame.mod_idx, &cur.imports[e_idx], opts, counters,
			)
			continue
		}
		cur.visit_state = 2
		topo[topo_count] = frame.mod_idx
		topo_count += 1
		stack_len -= 1
	}
	return Module_Graph{mods = mods, mod_count = mod_count, topo = topo, topo_count = topo_count}, true
}

@(private = "file")
destroy_all_asts :: proc(mods: []Loaded_Module) {
	for i := 0; i < len(mods); i += 1 {
		if mods[i].has_ast {
			ast.ast_module_destroy(&mods[i].ast_mod)
			mods[i].has_ast = false
		}
	}
}

@(private = "file")
collect_all_diags :: proc(
	mods: []Loaded_Module,
	topo: []u32,
	comp_alloc: mem.Allocator,
) -> ([]Module_Diag, u32) {
	total: u32 = 0
	err_cnt: u32 = 0
	for idx in topo {
		total += mods[idx].diags.count
		err_cnt += mods[idx].diags.error_count
	}
	if total == 0 {
		return nil, err_cnt
	}
	out, ok := alloc_zero_slice(comp_alloc, Module_Diag, total)
	if !ok {
		return nil, err_cnt
	}
	pos: u32 = 0
	for idx in topo {
		m := &mods[idx]
		for d in base.get_diagnostics(&m.diags) {
			out[pos] = Module_Diag{
				file_path = m.display_path,
				source    = m.source,
				diag      = d,
			}
			pos += 1
		}
	}
	return out[:pos], err_cnt
}

@(private = "file")
has_any_errors :: proc(mods: []Loaded_Module, topo: []u32) -> bool {
	for idx in topo {
		if base.has_errors(&mods[idx].diags) {
			return true
		}
	}
	return false
}

@(private = "file")
build_sema_imports :: proc(
	mods: []Loaded_Module,
	m: ^Loaded_Module,
	comp: mem.Allocator,
) -> ([]sema.Imported_Module, bool) {
	imp_count: u32 = 0
	for e in m.imports {
		if e.target_idx != INVALID_MOD_IDX && mods[e.target_idx].has_sema {
			imp_count += 1
		}
	}
	imps, i_ok := alloc_zero_slice(comp, sema.Imported_Module, imp_count)
	if !i_ok {
		return nil, false
	}
	pos: u32 = 0
	for e in m.imports {
		if e.target_idx != INVALID_MOD_IDX && mods[e.target_idx].has_sema {
			dep := &mods[e.target_idx]
			imps[pos] = sema.Imported_Module{
				path      = e.raw_path,
				module_id = dep.module_id,
				sema_ctx  = &dep.sema_ctx,
			}
			pos += 1
		}
	}
	return imps[:pos], true
}

@(private = "file")
insert_topo_before :: proc(g: ^Module_Graph, target_idx: u32, new_ids: []u32) {
	if len(new_ids) == 0 || g.topo_count + u32(len(new_ids)) > u32(len(g.topo)) {
		return
	}
	ins := g.topo_count
	for i := u32(0); i < g.topo_count; i += 1 {
		if g.topo[i] == target_idx {
			ins = i
			break
		}
	}
	n := u32(len(new_ids))
	for i := g.topo_count; i > ins; i -= 1 {
		g.topo[i + n - 1] = g.topo[i - 1]
	}
	for id, k in new_ids {
		g.topo[ins + u32(k)] = id
	}
	g.topo_count += n
}

@(private = "package")
load_macro_generated_imports :: proc(
	sess: ^Compile_Session,
	g: ^Module_Graph,
	cur_idx: u32,
	opts: Compile_Options,
	counters: ^base.Work_Counters,
) -> ([]sema.Imported_Module, bool) {
	comp := sess.lifetimes.compilation
	cur := &g.mods[cur_idx]
	extract_module_imports(cur, comp)
	new_topo := make([dynamic]u32, comp)
	stack, s_ok := alloc_zero_slice(comp, Load_Frame, MAX_IMPORT_DEPTH)
	if !s_ok {
		return nil, false
	}
	for i := 0; i < len(cur.imports); i += 1 {
		stack_len: u32 = 0
		step_load_import_edge(
			sess, g.mods, &g.mod_count, stack, &stack_len, cur_idx, &cur.imports[i], opts, counters,
		)
		for steps := u32(0); stack_len > 0 && steps < MAX_IMPORT_MODULES * 64; steps += 1 {
			fr := &stack[stack_len - 1]
			fm := &g.mods[fr.mod_idx]
			if fr.next_edge < u32(len(fm.imports)) {
				ei := fr.next_edge
				fr.next_edge += 1
				step_load_import_edge(
					sess, g.mods, &g.mod_count, stack, &stack_len,
					fr.mod_idx, &fm.imports[ei], opts, counters,
				)
				continue
			}
			fm.visit_state = 2
			append(&new_topo, fr.mod_idx)
			stack_len -= 1
		}
	}
	for dep_idx in new_topo {
		dep := &g.mods[dep_idx]
		if dep.has_sema {
			continue
		}
		dimps, dok := build_sema_imports(g.mods[:g.mod_count], dep, comp)
		if !dok {
			return nil, false
		}
		dname := base.get_interned_string(&sess.interner, dep.module_name)
		if !sema.sema_init(
			&dep.sema_ctx, &dep.ast_mod, dep.source, &dep.local_intr, &sess.interner,
			&dep.diags, counters, comp, sess.lifetimes.pass_scratch,
			dep.module_id, dname, dimps,
		) {
			return nil, false
		}
		dep.has_sema = true
		_ = sema.check_module(&dep.sema_ctx, false)
		base.lifetimes_reset_scratch(&sess.lifetimes, false)
		if base.has_errors(&dep.diags) {
			return nil, false
		}
	}
	insert_topo_before(g, cur_idx, new_topo[:])
	return build_sema_imports(g.mods[:g.mod_count], cur, comp)
}

@(private = "file")
check_all_modules :: proc(
	sess: ^Compile_Session,
	g: ^Module_Graph,
	opts: Compile_Options,
	counters: ^base.Work_Counters,
) -> bool {
	comp := sess.lifetimes.compilation
	for tpos := u32(0); tpos < g.topo_count; tpos += 1 {
		idx := g.topo[tpos]
		m := &g.mods[idx]
		if m.has_sema {
			continue
		}
		imps, i_ok := build_sema_imports(g.mods[:g.mod_count], m, comp)
		if !i_ok {
			return false
		}
		mod_name_str := base.get_interned_string(&sess.interner, m.module_name)
		if module_has_imported_macros(g.mods[:g.mod_count], m) {
			if !run_module_macro_pipeline(sess, g, idx, imps, mod_name_str, opts, counters) {
				return false
			}
			for tpos < g.topo_count && g.topo[tpos] != idx {
				tpos += 1
			}
			continue
		}
		init_ok := sema.sema_init(
			&m.sema_ctx, &m.ast_mod, m.source, &m.local_intr, &sess.interner,
			&m.diags, counters, comp, sess.lifetimes.pass_scratch,
			m.module_id, mod_name_str, imps,
		)
		if !init_ok {
			return false
		}
		m.has_sema = true
		_ = sema.check_module(&m.sema_ctx, false)
		base.lifetimes_reset_scratch(&sess.lifetimes, false)
		if base.has_errors(&m.diags) {
			return false
		}
	}
	return true
}

@(private = "file")
collect_root_signatures :: proc(
	root_sema: ^sema.Sema,
	comp_alloc: mem.Allocator,
) -> string {
	bb: base.Byte_Builder
	base.builder_init(&bb, comp_alloc)
	for i := u32(1); i < root_sema.fn_defs.count; i += 1 {
		fd := root_sema.fn_defs.items[i]
		if fd.is_imported || fd.is_synth_default {
			continue
		}
		if sema.format_fn_signature(root_sema, fd.id, &bb) {
			_ = base.push_byte(&bb, '\n')
		}
	}
	return base.get_builder_string(&bb)
}

@(private = "file")
lower_all_modules :: proc(
	sess: ^Compile_Session,
	mods: []Loaded_Module,
	topo: []u32,
	counters: ^base.Work_Counters,
) -> bool {
	comp := sess.lifetimes.compilation
	for idx in topo {
		m := &mods[idx]
		if !core_ir.builder_init(
			&m.core_builder, comp, &sess.interner, m.module_id, m.module_name, counters,
		) {
			return false
		}
		cmod, vres, ok := sema.lower_to_core_ir(
			&m.sema_ctx, &m.core_builder, sess.lifetimes.pass_scratch, len(topo) == 1,
		)
		base.lifetimes_reset_scratch(&sess.lifetimes, false)
		if !ok || !vres.ok {
			_ = base.push_diag(&m.diags, base.Diagnostic{
				code     = .E0028_Max_Capacity_Exceeded,
				severity = .Error,
				message  = "internal Core IR verification failed",
			})
			return false
		}
		m.core_mod = cmod
		m.has_core = true
	}
	return true
}

@(private = "file")
remap_core_id :: proc(id: base.Core_Id, node_base: u32) -> base.Core_Id {
	if id == base.INVALID_CORE {
		return base.INVALID_CORE
	}
	return base.Core_Id(node_base + u32(id) - 1)
}

@(private = "file")
remap_type_via :: proc(type_remap: []base.Type_Id, id: base.Type_Id) -> base.Type_Id {
	idx := u32(id)
	if idx == 0 || int(idx) >= len(type_remap) {
		return base.INVALID_TYPE
	}
	return type_remap[idx]
}

@(private = "file")
remap_effect_id :: proc(id: base.Effect_Id, effect_base: u32) -> base.Effect_Id {
	if id == base.INVALID_EFFECT {
		return base.INVALID_EFFECT
	}
	return base.Effect_Id(effect_base + u32(id) - 1)
}

@(private = "file")
remap_handler_id :: proc(id: base.Handler_Id, handler_base: u32) -> base.Handler_Id {
	if id == base.INVALID_HANDLER {
		return base.INVALID_HANDLER
	}
	return base.Handler_Id(handler_base + u32(id) - 1)
}

@(private = "file")
remap_func_id :: proc(id: base.Func_Id, func_map: []base.Func_Id) -> base.Func_Id {
	idx := u32(id)
	if idx == 0 || int(idx) >= len(func_map) {
		return base.INVALID_FUNC
	}
	return func_map[idx]
}

@(private = "file")
remap_local_id :: proc(id: core_ir.Local_Id, local_map: []core_ir.Local_Id) -> core_ir.Local_Id {
	idx := u32(id)
	if idx == 0 || int(idx) >= len(local_map) {
		return core_ir.INVALID_LOCAL
	}
	return local_map[idx]
}

@(private = "file")
remap_global_id :: proc(
	id: core_ir.Global_Id,
	global_map: []core_ir.Global_Id,
) -> core_ir.Global_Id {
	idx := u32(id)
	if idx == 0 || int(idx) >= len(global_map) {
		return core_ir.INVALID_GLOBAL
	}
	return global_map[idx]
}

@(private = "file")
find_origin_mod_index :: proc(
	mods: []Loaded_Module,
	topo: []u32,
	origin_id: base.Module_Id,
) -> (u32, bool) {
	for ti := u32(0); int(ti) < len(topo); ti += 1 {
		if mods[topo[ti]].module_id == origin_id {
			return ti, true
		}
	}
	return INVALID_MOD_IDX, false
}

@(private = "file")
find_fn_def_for_core_fn :: proc(s: ^sema.Sema, cid: base.Func_Id) -> (sema.Fn_Def, bool) {
	if cid == base.INVALID_FUNC {
		return {}, false
	}
	if u32(cid) < s.fn_defs.count && s.fn_defs.items[u32(cid)].core_fn_id == cid {
		return s.fn_defs.items[u32(cid)], true
	}
	for i := u32(1); i < s.fn_defs.count; i += 1 {
		if s.fn_defs.items[i].core_fn_id == cid {
			return s.fn_defs.items[i], true
		}
	}
	return {}, false
}

@(private = "file")
find_linked_origin_fn :: proc(
	mods: []Loaded_Module,
	topo: []u32,
	maps: []Link_Mod_Maps,
	fd: sema.Fn_Def,
) -> (base.Func_Id, bool) {
	orig_ti, ok := find_origin_mod_index(mods, topo, fd.origin_module)
	if !ok {
		return base.INVALID_FUNC, false
	}
	orig_s := &mods[topo[orig_ti]].sema_ctx
	orig_fmap := maps[orig_ti].func_map
	for i := u32(1); i < orig_s.fn_defs.count; i += 1 {
		cand := orig_s.fn_defs.items[i]
		if cand.is_imported || !cand.is_exported || .Macro in cand.attrs {
			continue
		}
		if cand.name == fd.name && cand.is_method == fd.is_method &&
			cand.is_static_fn == fd.is_static_fn && cand.recv_type_name == fd.recv_type_name {
			cf := u32(cand.core_fn_id)
			if cf > 0 && int(cf) < len(orig_fmap) && orig_fmap[cf] != base.INVALID_FUNC {
				return orig_fmap[cf], true
			}
		}
	}
	return base.INVALID_FUNC, false
}

@(private = "file")
find_linked_origin_global :: proc(
	mods: []Loaded_Module,
	topo: []u32,
	maps: []Link_Mod_Maps,
	bd: sema.Bind_Def,
) -> (core_ir.Global_Id, bool) {
	orig_ti, ok := find_origin_mod_index(mods, topo, bd.origin_module)
	if !ok {
		return core_ir.INVALID_GLOBAL, false
	}
	orig_s := &mods[topo[orig_ti]].sema_ctx
	orig_gmap := maps[orig_ti].global_map
	for i := u32(1); i < orig_s.bind_defs.count; i += 1 {
		cand := orig_s.bind_defs.items[i]
		if cand.is_imported || !cand.is_exported {
			continue
		}
		if cand.name == bd.name && cand.owner_type == bd.owner_type {
			if int(i) < len(orig_gmap) && orig_gmap[i] != core_ir.INVALID_GLOBAL {
				return orig_gmap[i], true
			}
		}
	}
	return core_ir.INVALID_GLOBAL, false
}

@(private = "file")
link_copy_pools :: proc(
	dst: ^core_ir.Core_Builder,
	src: ^core_ir.Core_Module,
	m: ^Link_Mod_Maps,
) -> bool {
	m.int_base = dst.int_pool.count
	for v in src.int_pool {
		if _, ok := core_ir.push_int(dst, v); !ok {
			return false
		}
	}
	m.float_base = dst.float_pool.count
	for v in src.float_pool {
		if _, ok := core_ir.push_float(dst, v); !ok {
			return false
		}
	}
	m.str_base = dst.str_pool.count
	if len(src.str_pool) > 0 {
		if _, _, ok := core_ir.push_str_bytes(dst, src.str_pool); !ok {
			return false
		}
	}
	return true
}

@(private = "file")
is_local_only_nominal_type :: proc(s: ^sema.Sema, name: base.Str_Id) -> bool {
	if name == base.INVALID_STR || name == s.prelude.s_range {
		return false
	}
	has_local := false
	for i := u32(1); i < s.type_defs.count; i += 1 {
		td := s.type_defs.items[i]
		if td.name != name {
			continue
		}
		if td.is_imported || td.is_builtin {
			return false
		}
		has_local = true
	}
	return has_local
}

@(private = "file")
record_field_names_match :: proc(
	dst: ^core_ir.Core_Builder,
	cand: core_ir.Core_Type_Desc,
	src: ^core_ir.Core_Module,
	td: core_ir.Core_Type_Desc,
) -> bool {
	if cand.fields_len != td.fields_len {
		return false
	}
	for k := u32(0); k < u32(td.fields_len); k += 1 {
		df := dst.fields_table.items[cand.fields_start + k]
		sf := src.fields_table[td.fields_start + k]
		if df.name != sf.name || df.occ_index != sf.occ_index {
			return false
		}
	}
	return true
}

@(private = "file")
variant_ctors_match :: proc(
	dst: ^core_ir.Core_Builder,
	cand: core_ir.Core_Type_Desc,
	src: ^core_ir.Core_Module,
	td: core_ir.Core_Type_Desc,
) -> bool {
	if cand.ctors_len != td.ctors_len {
		return false
	}
	for k := u32(0); k < u32(td.ctors_len); k += 1 {
		dc := dst.ctors_table.items[cand.ctors_start + k]
		sc := src.ctors_table[td.ctors_start + k]
		if dc.name != sc.name || dc.tag != sc.tag ||
			dc.fields_len != sc.fields_len || dc.has_named_fields != sc.has_named_fields {
			return false
		}
		for f := u32(0); f < u32(sc.fields_len); f += 1 {
			df := dst.fields_table.items[dc.fields_start + f]
			sf := src.fields_table[sc.fields_start + f]
			if df.name != sf.name {
				return false
			}
		}
	}
	return true
}

@(private = "file")
canonical_type_matches :: proc(
	dst: ^core_ir.Core_Builder,
	cand: core_ir.Core_Type_Desc,
	src: ^core_ir.Core_Module,
	td: core_ir.Core_Type_Desc,
) -> bool {
	if cand.kind != td.kind || cand.is_erased_distinct != td.is_erased_distinct ||
		cand.is_affine != td.is_affine || cand.has_mut_fields != td.has_mut_fields {
		return false
	}
	if td.is_erased_distinct {
		if cand.name != td.name {
			return false
		}
		if td.kind == .Record {
			return record_field_names_match(dst, cand, src, td)
		}
		if td.kind == .Variant {
			return variant_ctors_match(dst, cand, src, td)
		}
		return true
	}
	switch td.kind {
	case .Unit, .Never, .Bool, .Int, .Float, .String, .Bytes, .Error_Union, .Semaphore:
		return true
	case .Variant:
		return cand.name == td.name &&
			cand.generic_base == base.INVALID_TYPE && td.generic_base == base.INVALID_TYPE &&
			cand.generic_args_len == td.generic_args_len &&
			variant_ctors_match(dst, cand, src, td)
	case .Record:
		return cand.name == td.name &&
			cand.generic_base == base.INVALID_TYPE && td.generic_base == base.INVALID_TYPE &&
			cand.generic_args_len == td.generic_args_len &&
			record_field_names_match(dst, cand, src, td)
	case .Opaque_Extern:
		return cand.name == td.name && cand.is_host_handle == td.is_host_handle &&
			cand.extern_ts_name == td.extern_ts_name &&
			cand.generic_base == base.INVALID_TYPE && td.generic_base == base.INVALID_TYPE &&
			cand.generic_args_len == td.generic_args_len
	case .Tuple, .Option, .List, .Vector, .Map, .Ref, .Fn, .Handler, .Fiber, .Channel, .Poly_Var:
		return false
	}
	unreachable()
}

@(private = "file")
find_canonical_type_in_dst :: proc(
	dst: ^core_ir.Core_Builder,
	prior_types: u32,
	lm: ^Loaded_Module,
	src: ^core_ir.Core_Module,
	td: core_ir.Core_Type_Desc,
) -> (base.Type_Id, bool) {
	if prior_types <= 1 {
		return base.INVALID_TYPE, false
	}
	need_name := td.is_erased_distinct
	if !need_name {
		switch td.kind {
		case .Unit, .Never, .Bool, .Int, .Float, .String, .Bytes, .Error_Union, .Semaphore:
		case .Variant, .Record, .Opaque_Extern:
			need_name = true
		case .Tuple, .Option, .List, .Vector, .Map, .Ref, .Fn, .Handler, .Fiber, .Channel,
			.Poly_Var:
			return base.INVALID_TYPE, false
		}
	}
	if need_name {
		if td.name == base.INVALID_STR || is_local_only_nominal_type(&lm.sema_ctx, td.name) {
			return base.INVALID_TYPE, false
		}
	}
	for ci := u32(1); ci < prior_types; ci += 1 {
		if canonical_type_matches(dst, dst.types_table.items[ci], src, td) {
			return base.Type_Id(ci), true
		}
	}
	return base.INVALID_TYPE, false
}

@(private = "file")
link_copy_type_fields_and_ctors :: proc(
	dst: ^core_ir.Core_Builder,
	src: ^core_ir.Core_Module,
	m: ^Link_Mod_Maps,
	scratch: mem.Allocator,
) -> bool {
	if len(src.fields_table) > 0 {
		f_copy, f_ok := alloc_zero_slice(scratch, core_ir.Core_Type_Field, u32(len(src.fields_table)))
		if !f_ok {
			return false
		}
		for f, i in src.fields_table {
			f_copy[i] = core_ir.Core_Type_Field{
				name      = f.name,
				type_id   = remap_type_via(m.type_remap, f.type_id),
				occ_index = f.occ_index,
				is_mut    = f.is_mut,
			}
		}
		if _, _, ok := core_ir.add_type_fields(dst, f_copy); !ok {
			return false
		}
	}
	if len(src.ctors_table) > 0 {
		c_copy, c_ok := alloc_zero_slice(scratch, core_ir.Core_Ctor_Desc, u32(len(src.ctors_table)))
		if !c_ok {
			return false
		}
		for c, i in src.ctors_table {
			nc := c
			nc.fields_start = c.fields_start + m.fields_base
			c_copy[i] = nc
		}
		if _, _, ok := core_ir.add_type_ctors(dst, c_copy); !ok {
			return false
		}
	}
	return true
}

@(private = "file")
remap_type_id_slice :: proc(
	dst: ^core_ir.Core_Builder,
	src: ^core_ir.Core_Module,
	type_remap: []base.Type_Id,
	start: u32,
	count: u16,
	scratch: mem.Allocator,
) -> (u32, u16, bool) {
	if count == 0 {
		return 0, 0, true
	}
	ps, p_ok := alloc_zero_slice(scratch, base.Type_Id, u32(count))
	if !p_ok {
		return 0, 0, false
	}
	for j := u32(0); j < u32(count); j += 1 {
		ps[j] = remap_type_via(type_remap, base.Type_Id(src.extra[start + j]))
	}
	return core_ir.add_type_id_list(dst, ps)
}

@(private = "file")
link_copy_types :: proc(
	dst: ^core_ir.Core_Builder,
	lm: ^Loaded_Module,
	m: ^Link_Mod_Maps,
	scratch: mem.Allocator,
) -> bool {
	src := &lm.core_mod
	prior_types := dst.types_table.count
	m.type_base = prior_types
	m.fields_base = dst.fields_table.count
	m.ctors_base = dst.ctors_table.count
	next_dst_tid := prior_types
	for i := u32(1); int(i) < len(src.types_table); i += 1 {
		if canon, found := find_canonical_type_in_dst(
			dst, prior_types, lm, src, src.types_table[i],
		); found {
			m.type_remap[i] = canon
		} else {
			m.type_remap[i] = base.Type_Id(next_dst_tid)
			next_dst_tid += 1
		}
	}
	if !link_copy_type_fields_and_ctors(dst, src, m, scratch) {
		return false
	}
	for i := u32(1); int(i) < len(src.types_table); i += 1 {
		if u32(m.type_remap[i]) < prior_types {
			continue
		}
		td := src.types_table[i]
		td.elem_type = remap_type_via(m.type_remap, td.elem_type)
		td.value_type = remap_type_via(m.type_remap, td.value_type)
		td.fn_ret = remap_type_via(m.type_remap, td.fn_ret)
		td.underlying_type = remap_type_via(m.type_remap, td.underlying_type)
		td.generic_base = remap_type_via(m.type_remap, td.generic_base)
		td.fields_start = (td.fields_start + m.fields_base) if td.fields_len > 0 else 0
		td.ctors_start = (td.ctors_start + m.ctors_base) if td.ctors_len > 0 else 0
		if td.generic_base != base.INVALID_TYPE && td.generic_args_len > 0 {
			n_gs, n_gl, g_ok := remap_type_id_slice(
				dst, src, m.type_remap, td.generic_args_start, td.generic_args_len, scratch,
			)
			if !g_ok {
				return false
			}
			td.generic_args_start, td.generic_args_len = n_gs, n_gl
		} else {
			td.generic_args_start = 0
		}
		n_ps, n_pl, p_ok := remap_type_id_slice(
			dst, src, m.type_remap, td.fn_params_start, td.fn_params_len, scratch,
		)
		if !p_ok {
			return false
		}
		td.fn_params_start, td.fn_params_len = n_ps, n_pl
		added_tid, ok := core_ir.add_type(dst, td)
		if !ok {
			return false
		}
		assert(added_tid == m.type_remap[i])
	}
	return true
}

@(private = "file")
link_copy_effects :: proc(
	dst: ^core_ir.Core_Builder,
	src: ^core_ir.Core_Module,
	m: ^Link_Mod_Maps,
	scratch: mem.Allocator,
) -> bool {
	m.effect_base = dst.effects.count
	for i := 1; i < len(src.effects); i += 1 {
		ed := src.effects[i]
		ops_buf, o_ok := alloc_zero_slice(scratch, core_ir.Core_Effect_Op_Desc, u32(ed.ops_len))
		if !o_ok {
			return false
		}
		for k := u32(0); k < u32(ed.ops_len); k += 1 {
			opd := src.effect_ops[ed.ops_start + k]
			opd.ret_type = remap_type_via(m.type_remap, opd.ret_type)
			if opd.params_len > 0 {
				ps, p_ok := alloc_zero_slice(scratch, base.Type_Id, u32(opd.params_len))
				if !p_ok {
					return false
				}
				for j := u32(0); j < u32(opd.params_len); j += 1 {
					raw_t := base.Type_Id(src.extra[opd.params_start + j])
					ps[j] = remap_type_via(m.type_remap, raw_t)
				}
				ns, nl, add_ok := core_ir.add_type_id_list(dst, ps)
				if !add_ok {
					return false
				}
				opd.params_start = ns
				opd.params_len = nl
			}
			ops_buf[k] = opd
		}
		if _, ok := core_ir.add_effect(dst, ed.name, ops_buf, ed.default_shape, ed.span); !ok {
			return false
		}
	}
	return true
}

@(private = "file")
link_copy_fn_locals :: proc(
	dst: ^core_ir.Core_Builder,
	src: ^core_ir.Core_Module,
	fn: core_ir.Core_Func,
	new_fn: base.Func_Id,
	m: ^Link_Mod_Maps,
) -> bool {
	core_ir.begin_func_locals(dst, new_fn)
	p_end := fn.params_start + u32(fn.params_len)
	c_end := fn.cap_params_start + u32(fn.cap_params_len)
	l_end := fn.locals_start + u32(fn.locals_len)
	for li := fn.params_start; li < p_end; li += 1 {
		loc := src.locals[li]
		loc.type_id = remap_type_via(m.type_remap, loc.type_id)
		nl, ok := core_ir.add_func_param(dst, new_fn, loc)
		if !ok {
			return false
		}
		m.local_map[li] = nl
	}
	for li := fn.cap_params_start; li < c_end; li += 1 {
		loc := src.locals[li]
		loc.type_id = remap_type_via(m.type_remap, loc.type_id)
		nl, ok := core_ir.add_func_cap_param(dst, new_fn, loc)
		if !ok {
			return false
		}
		m.local_map[li] = nl
	}
	for li := c_end; li < l_end; li += 1 {
		loc := src.locals[li]
		loc.type_id = remap_type_via(m.type_remap, loc.type_id)
		nl, ok := core_ir.add_func_local(dst, new_fn, loc)
		if !ok {
			return false
		}
		m.local_map[li] = nl
	}
	return true
}

@(private = "file")
link_copy_externs :: proc(
	dst: ^core_ir.Core_Builder,
	lm: ^Loaded_Module,
	m: ^Link_Mod_Maps,
	scratch: mem.Allocator,
) -> bool {
	src := &lm.core_mod
	s := &lm.sema_ctx
	for i := u32(1); int(i) < len(src.externs); i += 1 {
		if m.ext_to_fn[i] != base.INVALID_FUNC {
			continue
		}
		ext := src.externs[i]
		ps, p_ok := alloc_zero_slice(scratch, base.Type_Id, u32(ext.params_len))
		if !p_ok {
			return false
		}
		for j := u32(0); j < u32(ext.params_len); j += 1 {
			ps[j] = remap_type_via(m.type_remap, base.Type_Id(src.extra[ext.params_start + j]))
		}
		meta := ext.target_meta
		if jm, is_js := meta.(core_ir.Js_Extern_Meta); is_js {
			jm.throws_fail_ty = remap_type_via(m.type_remap, jm.throws_fail_ty)
			meta = jm
		}
		ne, e_ok := core_ir.add_extern(
			dst, ext.name, ps, remap_type_via(m.type_remap, ext.ret_type),
			ext.effect_flags, ext.abi_mode, meta, ext.span,
		)
		if !e_ok {
			return false
		}
		m.ext_map[i] = ne
	}
	for i := u32(1); int(i) < len(src.funcs); i += 1 {
		fn := src.funcs[i]
		if fd, fok := find_fn_def_for_core_fn(s, base.Func_Id(i)); fok && fd.is_imported {
			continue
		}
		if .Is_Extern in fn.flags && fn.extern_idx > 0 && int(fn.extern_idx) < len(m.ext_map) {
			core_ir.set_func_extern(dst, m.func_map[i], m.ext_map[fn.extern_idx])
		}
	}
	return true
}

@(private = "file")
link_reserve_funcs_and_externs :: proc(
	dst: ^core_ir.Core_Builder,
	mods: []Loaded_Module,
	topo: []u32,
	maps: []Link_Mod_Maps,
	ti: u32,
	is_root: bool,
	scratch: mem.Allocator,
) -> bool {
	lm := &mods[topo[ti]]
	src := &lm.core_mod
	s := &lm.sema_ctx
	m := &maps[ti]
	m.func_start = dst.funcs.count
	for i := u32(1); int(i) < len(src.funcs); i += 1 {
		fn := src.funcs[i]
		if fd, fok := find_fn_def_for_core_fn(s, base.Func_Id(i)); fok && fd.is_imported {
			target, ok := find_linked_origin_fn(mods, topo, maps, fd)
			if !ok {
				return false
			}
			m.func_map[i] = target
			if fn.extern_idx > 0 && int(fn.extern_idx) < len(m.ext_to_fn) {
				m.ext_to_fn[fn.extern_idx] = target
			}
			continue
		}
		flags := fn.flags
		if !is_root {
			flags -= {.Is_Exported}
		}
		flags -= {.Is_Extern}
		ret_ty := remap_type_via(m.type_remap, fn.ret_type)
		nfn, r_ok := core_ir.reserve_func(
			dst, fn.name, ret_ty, fn.effect_flags, fn.abi_mode, flags, fn.span,
		)
		if !r_ok {
			return false
		}
		dst.funcs.items[u32(nfn)].no_uip_ops = fn.no_uip_ops
		m.func_map[i] = nfn
		if !link_copy_fn_locals(dst, src, fn, nfn, m) {
			return false
		}
	}
	return link_copy_externs(dst, lm, m, scratch)
}

@(private = "file")
link_copy_handlers_and_globals :: proc(
	dst: ^core_ir.Core_Builder,
	mods: []Loaded_Module,
	topo: []u32,
	maps: []Link_Mod_Maps,
	ti: u32,
	is_root: bool,
	scratch: mem.Allocator,
) -> bool {
	lm := &mods[topo[ti]]
	src := &lm.core_mod
	s := &lm.sema_ctx
	m := &maps[ti]
	m.handler_base = dst.handlers.count
	for i := 1; i < len(src.handlers); i += 1 {
		hd := src.handlers[i]
		cls, c_ok := alloc_zero_slice(scratch, core_ir.Core_Handler_Clause, u32(hd.clauses_len))
		if !c_ok {
			return false
		}
		for k := u32(0); k < u32(hd.clauses_len); k += 1 {
			cl := src.handler_clauses[hd.clauses_start + k]
			cl.clause_fn = remap_func_id(cl.clause_fn, m.func_map)
			cls[k] = cl
		}
		eid := remap_effect_id(hd.effect_id, m.effect_base)
		rfn := remap_func_id(hd.return_fn, m.func_map)
		if _, ok := core_ir.add_handler(dst, hd.name, eid, hd.shape, cls, rfn, hd.span); !ok {
			return false
		}
	}
	for i := u32(1); int(i) < len(src.types_table); i += 1 {
		dst_tid := m.type_remap[i]
		if u32(dst_tid) < m.type_base {
			continue
		}
		td := &dst.types_table.items[u32(dst_tid)]
		td.handler_effect_id = remap_effect_id(td.handler_effect_id, m.effect_base)
		td.close_fn = remap_func_id(td.close_fn, m.func_map)
	}
	m.node_base = dst.node_count
	for i := u32(1); int(i) < len(src.globals); i += 1 {
		glb := src.globals[i]
		if i < s.bind_defs.count && s.bind_defs.items[i].is_imported {
			target, ok := find_linked_origin_global(mods, topo, maps, s.bind_defs.items[i])
			if !ok {
				return false
			}
			m.global_map[i] = target
			continue
		}
		gflags := glb.flags
		if !is_root {
			gflags -= {.Is_Exported}
		}
		gty := remap_type_via(m.type_remap, glb.type_id)
		ginit := remap_core_id(glb.init, m.node_base)
		ng, g_ok := core_ir.add_global(dst, glb.name, gty, ginit, gflags, glb.span)
		if !g_ok {
			return false
		}
		m.global_map[i] = ng
	}
	return true
}

@(private = "file")
push_remapped_core_list :: proc(
	dst: ^core_ir.Core_Builder,
	src_extra: []u32,
	start: u32,
	count: u32,
	node_base: u32,
	scratch: mem.Allocator,
) -> (u32, bool) {
	if count == 0 {
		return dst.extra.count, true
	}
	buf, ok := alloc_zero_slice(scratch, u32, count)
	if !ok {
		return 0, false
	}
	for i := u32(0); i < count; i += 1 {
		buf[i] = u32(remap_core_id(base.Core_Id(src_extra[start + i]), node_base))
	}
	return core_ir.push_extra(dst, buf)
}

@(private = "file")
push_counted_core_list :: proc(
	dst: ^core_ir.Core_Builder,
	src_extra: []u32,
	start: u32,
	node_base: u32,
	scratch: mem.Allocator,
) -> (u32, bool) {
	cnt := src_extra[start]
	buf, ok := alloc_zero_slice(scratch, u32, cnt + 1)
	if !ok {
		return 0, false
	}
	buf[0] = cnt
	for i := u32(0); i < cnt; i += 1 {
		buf[1 + i] = u32(remap_core_id(base.Core_Id(src_extra[start + 1 + i]), node_base))
	}
	return core_ir.push_extra(dst, buf)
}

@(private = "file")
remap_node_leaf_prim :: proc(
	dst: ^core_ir.Core_Builder,
	src: ^core_ir.Core_Module,
	m: ^Link_Mod_Maps,
	op: core_ir.Core_Op,
	d: core_ir.Core_Node_Data,
	scratch: mem.Allocator,
) -> (core_ir.Core_Node_Data, bool) {
	nd := d
	switch op {
	case .Const_Unit, .Const_Bool, .Option_None, .Continue_Loop:
		return nd, true
	case .Const_Int:
		nd.a += m.int_base
		return nd, true
	case .Const_Float:
		nd.a += m.float_base
		return nd, true
	case .Const_String, .Const_Bytes:
		nd.a += m.str_base
		return nd, true
	case .Local_Get:
		nd.a = u32(remap_local_id(core_ir.Local_Id(d.a), m.local_map))
		return nd, true
	case .Local_Set, .Let_Bind:
		nd.a = u32(remap_local_id(core_ir.Local_Id(d.a), m.local_map))
		nd.b = u32(remap_core_id(base.Core_Id(d.b), m.node_base))
		return nd, true
	case .Global_Ref:
		nd.a = u32(remap_global_id(core_ir.Global_Id(d.a), m.global_map))
		return nd, true
	case .Fn_Ref:
		nd.a = u32(remap_func_id(base.Func_Id(d.a), m.func_map))
		return nd, true
	case .Unary_Op:
		nd.b = u32(remap_core_id(base.Core_Id(d.b), m.node_base))
		return nd, true
	case .Binary_Op:
		es, ok := push_remapped_core_list(dst, src.extra, d.a, 2, m.node_base, scratch)
		nd.a = es
		return nd, ok
	case .String_Concat:
		es, ok := push_remapped_core_list(dst, src.extra, d.a, d.b, m.node_base, scratch)
		nd.a = es
		return nd, ok
	case .String_Format, .Show_Value, .Print_Val, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag:
		nd.a = u32(remap_core_id(base.Core_Id(d.a), m.node_base))
		return nd, true
	case .Eq_Value, .Compare_Value:
		nd.a = u32(remap_core_id(base.Core_Id(d.a), m.node_base))
		nd.b = u32(remap_core_id(base.Core_Id(d.b), m.node_base))
		return nd, true
	case .Invalid, .Record_New, .Record_Get, .Record_Update, .Record_Extend, .Record_Restrict,
		.Tuple_New, .Tuple_Get, .Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set,
		.Option_Some,
		.Option_Is_Some, .Option_Unwrap, .List_New, .List_Get, .List_Set, .List_Len,
		.List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_New, .Map_Get, .Map_Set, .Map_Op,
		.String_Op, .Bytes_Op, .Ref_New, .Ref_Get, .Ref_Set, .Range_New, .Seq, .If_Branch,
		.Switch_Tag, .Switch_Int, .Switch_Str, .Loop_While, .Loop_For_Range, .Loop_For_Each,
		.Loop_Infinite, .Break_Loop, .Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally,
		.Drop_Affine, .Defect_Trap, .Closure_New, .Call_Direct, .Call_Indirect, .Call_Extern,
		.Dict_Make, .Dict_Call, .Handler_New, .Handle_Scope, .Perform_Service, .Perform_Fail,
		.Perform_Control, .Resume_Cont, .Async_Prim, .Assert_Cond, .Assert_Eq:
		unreachable()
	}
	unreachable()
}

@(private = "file")
remap_record_update_extra :: proc(
	dst: ^core_ir.Core_Builder,
	src: ^core_ir.Core_Module,
	m: ^Link_Mod_Maps,
	d: core_ir.Core_Node_Data,
	scratch: mem.Allocator,
) -> (u32, bool) {
	total := 1 + d.b * 3
	buf, b_ok := alloc_zero_slice(scratch, u32, total)
	if !b_ok {
		return 0, false
	}
	buf[0] = u32(remap_core_id(base.Core_Id(src.extra[d.a]), m.node_base))
	for k := u32(0); k < d.b; k += 1 {
		off := 1 + k * 3
		buf[off] = src.extra[d.a + off]
		buf[off + 1] = src.extra[d.a + off + 1]
		buf[off + 2] = u32(remap_core_id(base.Core_Id(src.extra[d.a + off + 2]), m.node_base))
	}
	return core_ir.push_extra(dst, buf)
}

@(private = "file")
remap_map_new_extra :: proc(
	dst: ^core_ir.Core_Builder,
	src: ^core_ir.Core_Module,
	m: ^Link_Mod_Maps,
	d: core_ir.Core_Node_Data,
	scratch: mem.Allocator,
) -> (u32, bool) {
	total := 1 + d.b * 2
	buf, b_ok := alloc_zero_slice(scratch, u32, total)
	if !b_ok {
		return 0, false
	}
	buf[0] = u32(remap_func_id(base.Func_Id(src.extra[d.a]), m.func_map))
	for k := u32(0); k < d.b * 2; k += 1 {
		buf[1 + k] = u32(remap_core_id(base.Core_Id(src.extra[d.a + 1 + k]), m.node_base))
	}
	return core_ir.push_extra(dst, buf)
}

@(private = "file")
remap_node_agg :: proc(
	dst: ^core_ir.Core_Builder,
	src: ^core_ir.Core_Module,
	m: ^Link_Mod_Maps,
	op: core_ir.Core_Op,
	d: core_ir.Core_Node_Data,
	scratch: mem.Allocator,
) -> (core_ir.Core_Node_Data, bool) {
	nd := d
	switch op {
	case .Record_New, .Tuple_New, .List_New:
		es, ok := push_remapped_core_list(dst, src.extra, d.a, d.b, m.node_base, scratch)
		nd.a = es
		return nd, ok
	case .Record_Get, .Variant_Field:
		pair := [2]u32{
			u32(remap_core_id(base.Core_Id(src.extra[d.a]), m.node_base)),
			src.extra[d.a + 1],
		}
		es, ok := core_ir.push_extra(dst, pair[:])
		nd.a = es
		return nd, ok
	case .Record_Update:
		es, ok := remap_record_update_extra(dst, src, m, d, scratch)
		nd.a = es
		return nd, ok
	case .Record_Extend, .Range_New, .Variant_Field_Set:
		es, ok := push_remapped_core_list(dst, src.extra, d.a, 2, m.node_base, scratch)
		nd.a = es
		return nd, ok
	case .Record_Restrict, .Tuple_Get, .Variant_Tag, .Option_Some, .Option_Is_Some,
		.Option_Unwrap, .List_Len, .Ref_New, .Ref_Get:
		nd.a = u32(remap_core_id(base.Core_Id(d.a), m.node_base))
		return nd, true
	case .Variant_New, .List_Op, .Vector_Op, .Map_Op, .String_Op, .Bytes_Op:
		es, ok := push_counted_core_list(dst, src.extra, d.a, m.node_base, scratch)
		nd.a = es
		return nd, ok
	case .List_Get, .List_Concat, .Map_Get, .Ref_Set:
		nd.a = u32(remap_core_id(base.Core_Id(d.a), m.node_base))
		nd.b = u32(remap_core_id(base.Core_Id(d.b), m.node_base))
		return nd, true
	case .List_Set, .List_Slice, .Map_Set:
		es, ok := push_remapped_core_list(dst, src.extra, d.a, 3, m.node_base, scratch)
		nd.a = es
		return nd, ok
	case .Map_New:
		es, ok := remap_map_new_extra(dst, src, m, d, scratch)
		nd.a = es
		return nd, ok
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Option_None,
		.Seq, .Let_Bind, .If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str, .Loop_While,
		.Loop_For_Range, .Loop_For_Each, .Loop_Infinite, .Break_Loop, .Continue_Loop,
		.Return_Val, .Labeled_Block, .Labeled_Break, .Try_Finally, .Drop_Affine, .Defect_Trap,
		.Closure_New, .Call_Direct, .Call_Indirect, .Call_Extern, .Dict_Make, .Dict_Call,
		.Handler_New, .Handle_Scope, .Perform_Service, .Perform_Fail, .Perform_Control,
		.Resume_Cont, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag, .Async_Prim, .Print_Val,
		.Assert_Cond, .Assert_Eq:
		unreachable()
	}
	unreachable()
}

@(private = "file")
remap_switch_extra :: proc(
	dst: ^core_ir.Core_Builder,
	src: ^core_ir.Core_Module,
	m: ^Link_Mod_Maps,
	op: core_ir.Core_Op,
	d: core_ir.Core_Node_Data,
	scratch: mem.Allocator,
) -> (u32, bool) {
	stride: u32 = 3 if op == .Switch_Str else 2
	total := 2 + d.b * stride
	buf, b_ok := alloc_zero_slice(scratch, u32, total)
	if !b_ok {
		return 0, false
	}
	buf[0] = u32(remap_core_id(base.Core_Id(src.extra[d.a]), m.node_base))
	buf[1] = u32(remap_core_id(base.Core_Id(src.extra[d.a + 1]), m.node_base))
	for k := u32(0); k < d.b; k += 1 {
		off := 2 + k * stride
		if op == .Switch_Int {
			buf[off] = src.extra[d.a + off] + m.int_base
			buf[off + 1] = u32(remap_core_id(base.Core_Id(src.extra[d.a + off + 1]), m.node_base))
		} else if op == .Switch_Str {
			buf[off] = src.extra[d.a + off] + m.str_base
			buf[off + 1] = src.extra[d.a + off + 1]
			buf[off + 2] = u32(remap_core_id(base.Core_Id(src.extra[d.a + off + 2]), m.node_base))
		} else {
			buf[off] = src.extra[d.a + off]
			buf[off + 1] = u32(remap_core_id(base.Core_Id(src.extra[d.a + off + 1]), m.node_base))
		}
	}
	return core_ir.push_extra(dst, buf)
}

@(private = "file")
remap_loop_for_extra :: proc(
	dst: ^core_ir.Core_Builder,
	src: ^core_ir.Core_Module,
	m: ^Link_Mod_Maps,
	d: core_ir.Core_Node_Data,
	is_range: bool,
) -> (u32, bool) {
	if is_range {
		arr := [4]u32{
			u32(remap_local_id(core_ir.Local_Id(src.extra[d.a]), m.local_map)),
			u32(remap_core_id(base.Core_Id(src.extra[d.a + 1]), m.node_base)),
			u32(remap_core_id(base.Core_Id(src.extra[d.a + 2]), m.node_base)),
			u32(remap_core_id(base.Core_Id(src.extra[d.a + 3]), m.node_base)),
		}
		return core_ir.push_extra(dst, arr[:])
	}
	arr := [3]u32{
		u32(remap_local_id(core_ir.Local_Id(src.extra[d.a]), m.local_map)),
		u32(remap_core_id(base.Core_Id(src.extra[d.a + 1]), m.node_base)),
		u32(remap_core_id(base.Core_Id(src.extra[d.a + 2]), m.node_base)),
	}
	return core_ir.push_extra(dst, arr[:])
}

@(private = "file")
remap_node_ctrl :: proc(
	dst: ^core_ir.Core_Builder,
	src: ^core_ir.Core_Module,
	m: ^Link_Mod_Maps,
	op: core_ir.Core_Op,
	d: core_ir.Core_Node_Data,
	scratch: mem.Allocator,
) -> (core_ir.Core_Node_Data, bool) {
	nd := d
	switch op {
	case .Seq:
		es, ok := push_remapped_core_list(dst, src.extra, d.a, d.b, m.node_base, scratch)
		nd.a = es
		return nd, ok
	case .If_Branch, .Assert_Eq:
		es, ok := push_remapped_core_list(dst, src.extra, d.a, 3, m.node_base, scratch)
		nd.a = es
		return nd, ok
	case .Switch_Tag, .Switch_Int, .Switch_Str:
		es, ok := remap_switch_extra(dst, src, m, op, d, scratch)
		nd.a = es
		return nd, ok
	case .Loop_While, .Try_Finally, .Assert_Cond:
		nd.a = u32(remap_core_id(base.Core_Id(d.a), m.node_base))
		nd.b = u32(remap_core_id(base.Core_Id(d.b), m.node_base))
		return nd, true
	case .Loop_For_Range, .Loop_For_Each:
		es, ok := remap_loop_for_extra(dst, src, m, d, op == .Loop_For_Range)
		nd.a = es
		return nd, ok
	case .Loop_Infinite, .Break_Loop, .Return_Val:
		nd.a = u32(remap_core_id(base.Core_Id(d.a), m.node_base))
		return nd, true
	case .Labeled_Block, .Labeled_Break, .Defect_Trap:
		nd.b = u32(remap_core_id(base.Core_Id(d.b), m.node_base))
		return nd, true
	case .Drop_Affine:
		arr := [2]u32{
			u32(remap_local_id(core_ir.Local_Id(src.extra[d.a]), m.local_map)),
			u32(remap_local_id(core_ir.Local_Id(src.extra[d.a + 1]), m.local_map)),
		}
		es, ok := core_ir.push_extra(dst, arr[:])
		nd.a = es
		nd.b = u32(remap_func_id(base.Func_Id(d.b), m.func_map))
		return nd, ok
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New,
		.Record_Get, .Record_Update, .Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get,
		.Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_None,
		.Option_Some,
		.Option_Is_Some, .Option_Unwrap, .List_New, .List_Get, .List_Set, .List_Len,
		.List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_New, .Map_Get, .Map_Set, .Map_Op,
		.String_Op, .Bytes_Op, .Ref_New, .Ref_Get, .Ref_Set, .Range_New, .Let_Bind,
		.Continue_Loop, .Closure_New, .Call_Direct, .Call_Indirect, .Call_Extern, .Dict_Make,
		.Dict_Call, .Handler_New, .Handle_Scope, .Perform_Service, .Perform_Fail,
		.Perform_Control, .Resume_Cont, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag,
		.Async_Prim, .Print_Val:
		unreachable()
	}
	unreachable()
}

@(private = "file")
remap_call_extern :: proc(
	dst: ^core_ir.Core_Builder,
	src: ^core_ir.Core_Module,
	m: ^Link_Mod_Maps,
	d: core_ir.Core_Node_Data,
	op: ^core_ir.Core_Op,
	flags: ^core_ir.Core_Flags,
	eff: ^core_ir.Effect_Flags,
	abi: ^core_ir.Abi_Mode,
	scratch: mem.Allocator,
) -> (core_ir.Core_Node_Data, bool) {
	nd := d
	ac := src.extra[d.a]
	if d.b > 0 && int(d.b) < len(m.ext_to_fn) && m.ext_to_fn[d.b] != base.INVALID_FUNC {
		target_id := m.ext_to_fn[d.b]
		target_fn := dst.funcs.items[u32(target_id)]
		if .Is_Extern in target_fn.flags && target_fn.extern_idx > 0 {
			es, ok := push_counted_core_list(dst, src.extra, d.a, m.node_base, scratch)
			nd.a = es
			nd.b = target_fn.extern_idx
			return nd, ok
		}
		buf, b_ok := alloc_zero_slice(scratch, u32, ac + 2)
		if !b_ok {
			return nd, false
		}
		pc := u32(target_fn.params_len)
		cc := u32(target_fn.cap_params_len)
		pass_cc: u32 = cc if (cc > 0 && ac == pc + cc) else 0
		buf[0] = ac - pass_cc
		buf[1] = pass_cc
		for k := u32(0); k < ac; k += 1 {
			buf[2 + k] = u32(remap_core_id(base.Core_Id(src.extra[d.a + 1 + k]), m.node_base))
		}
		es, ok := core_ir.push_extra(dst, buf)
		op^ = .Call_Direct
		flags^ -= {.Is_Extern}
		eff^ |= target_fn.effect_flags
		if abi^ == .Pure {
			abi^ = target_fn.abi_mode
		}
		nd.a = es
		nd.b = u32(target_id)
		return nd, ok
	}
	es, ok := push_counted_core_list(dst, src.extra, d.a, m.node_base, scratch)
	nd.a = es
	if d.b > 0 && int(d.b) < len(m.ext_map) {
		nd.b = u32(m.ext_map[d.b])
	}
	return nd, ok
}

@(private = "file")
remap_handle_scope_extra :: proc(
	dst: ^core_ir.Core_Builder,
	src: ^core_ir.Core_Module,
	m: ^Link_Mod_Maps,
	d: core_ir.Core_Node_Data,
	scratch: mem.Allocator,
) -> (u32, bool) {
	bc := src.extra[d.a + 1]
	total := 3 + bc * 2
	buf, b_ok := alloc_zero_slice(scratch, u32, total)
	if !b_ok {
		return 0, false
	}
	buf[0] = u32(remap_core_id(base.Core_Id(src.extra[d.a]), m.node_base))
	buf[1] = bc
	for k := u32(0); k < bc; k += 1 {
		off := 2 + k * 2
		buf[off] = u32(remap_local_id(core_ir.Local_Id(src.extra[d.a + off]), m.local_map))
		buf[off + 1] = u32(remap_core_id(base.Core_Id(src.extra[d.a + off + 1]), m.node_base))
	}
	ret_off := 2 + bc * 2
	buf[ret_off] = u32(remap_func_id(base.Func_Id(src.extra[d.a + ret_off]), m.func_map))
	return core_ir.push_extra(dst, buf)
}

@(private = "file")
remap_two_hdr_core_list :: proc(
	dst: ^core_ir.Core_Builder,
	src_extra: []u32,
	start: u32,
	h0: u32,
	h1: u32,
	count: u32,
	node_base: u32,
	scratch: mem.Allocator,
) -> (u32, bool) {
	buf, ok := alloc_zero_slice(scratch, u32, count + 2)
	if !ok {
		return 0, false
	}
	buf[0] = h0
	buf[1] = h1
	for k := u32(0); k < count; k += 1 {
		buf[2 + k] = u32(remap_core_id(base.Core_Id(src_extra[start + 2 + k]), node_base))
	}
	return core_ir.push_extra(dst, buf)
}

@(private = "file")
remap_node_calls :: proc(
	dst: ^core_ir.Core_Builder,
	src: ^core_ir.Core_Module,
	m: ^Link_Mod_Maps,
	op: ^core_ir.Core_Op,
	d: core_ir.Core_Node_Data,
	flags: ^core_ir.Core_Flags,
	eff: ^core_ir.Effect_Flags,
	abi: ^core_ir.Abi_Mode,
	scratch: mem.Allocator,
) -> (core_ir.Core_Node_Data, bool) {
	nd := d
	switch op^ {
	case .Closure_New:
		cnt := src.extra[d.a + 1]
		es, ok := remap_two_hdr_core_list(
			dst, src.extra, d.a, src.extra[d.a], cnt, cnt, m.node_base, scratch,
		)
		nd.a = es
		nd.b = u32(remap_func_id(base.Func_Id(d.b), m.func_map))
		return nd, ok
	case .Call_Direct:
		ac := src.extra[d.a]
		cc := src.extra[d.a + 1]
		es, ok := remap_two_hdr_core_list(
			dst, src.extra, d.a, ac, cc, ac + cc, m.node_base, scratch,
		)
		nd.a = es
		nd.b = u32(remap_func_id(base.Func_Id(d.b), m.func_map))
		return nd, ok
	case .Call_Indirect, .Dict_Call:
		callee := u32(remap_core_id(base.Core_Id(src.extra[d.a]), m.node_base))
		h1 := src.extra[d.a + 1]
		cnt := (d.b + h1) if op^ == .Call_Indirect else h1
		es, ok := remap_two_hdr_core_list(dst, src.extra, d.a, callee, h1, cnt, m.node_base, scratch)
		nd.a = es
		return nd, ok
	case .Call_Extern:
		return remap_call_extern(dst, src, m, d, op, flags, eff, abi, scratch)
	case .Dict_Make:
		buf, b_ok := alloc_zero_slice(scratch, u32, d.b)
		if !b_ok {
			return nd, false
		}
		for k := u32(0); k < d.b; k += 1 {
			buf[k] = u32(remap_func_id(base.Func_Id(src.extra[d.a + k]), m.func_map))
		}
		es, ok := core_ir.push_extra(dst, buf)
		nd.a = es
		return nd, ok
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New,
		.Record_Get, .Record_Update, .Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get,
		.Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_None,
		.Option_Some,
		.Option_Is_Some, .Option_Unwrap, .List_New, .List_Get, .List_Set, .List_Len,
		.List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_New, .Map_Get, .Map_Set, .Map_Op,
		.String_Op, .Bytes_Op, .Ref_New, .Ref_Get, .Ref_Set, .Range_New, .Seq, .Let_Bind,
		.If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str, .Loop_While, .Loop_For_Range,
		.Loop_For_Each, .Loop_Infinite, .Break_Loop, .Continue_Loop, .Return_Val,
		.Labeled_Block, .Labeled_Break, .Try_Finally, .Drop_Affine, .Defect_Trap, .Handler_New,
		.Handle_Scope, .Perform_Service, .Perform_Fail, .Perform_Control, .Resume_Cont,
		.Error_Wrap, .Error_Unwrap, .Error_Match_Tag, .Async_Prim, .Print_Val, .Assert_Cond,
		.Assert_Eq:
		unreachable()
	}
	unreachable()
}

@(private = "file")
remap_node_effects :: proc(
	dst: ^core_ir.Core_Builder,
	src: ^core_ir.Core_Module,
	m: ^Link_Mod_Maps,
	op: core_ir.Core_Op,
	d: core_ir.Core_Node_Data,
	scratch: mem.Allocator,
) -> (core_ir.Core_Node_Data, bool) {
	nd := d
	switch op {
	case .Handler_New:
		es, ok := push_counted_core_list(dst, src.extra, d.a, m.node_base, scratch)
		nd.a = es
		nd.b = u32(remap_handler_id(base.Handler_Id(d.b), m.handler_base))
		return nd, ok
	case .Handle_Scope:
		es, ok := remap_handle_scope_extra(dst, src, m, d, scratch)
		nd.a = es
		return nd, ok
	case .Perform_Service, .Perform_Control:
		cap_l := u32(remap_local_id(core_ir.Local_Id(src.extra[d.a]), m.local_map))
		ac := src.extra[d.a + 1]
		es, ok := remap_two_hdr_core_list(dst, src.extra, d.a, cap_l, ac, ac, m.node_base, scratch)
		nd.a = es
		return nd, ok
	case .Perform_Fail:
		nd.a = u32(remap_core_id(base.Core_Id(d.a), m.node_base))
		nd.b = u32(remap_type_via(m.type_remap, base.Type_Id(d.b)))
		return nd, true
	case .Resume_Cont:
		nd.a = u32(remap_local_id(core_ir.Local_Id(d.a), m.local_map))
		nd.b = u32(remap_core_id(base.Core_Id(d.b), m.node_base))
		return nd, true
	case .Async_Prim:
		es, ok := push_counted_core_list(dst, src.extra, d.a, m.node_base, scratch)
		nd.a = es
		return nd, ok
	case .Invalid, .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String,
		.Const_Bytes, .Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op,
		.String_Concat, .String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Record_New,
		.Record_Get, .Record_Update, .Record_Extend, .Record_Restrict, .Tuple_New, .Tuple_Get,
		.Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set, .Option_None,
		.Option_Some,
		.Option_Is_Some, .Option_Unwrap, .List_New, .List_Get, .List_Set, .List_Len,
		.List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_New, .Map_Get, .Map_Set, .Map_Op,
		.String_Op, .Bytes_Op, .Ref_New, .Ref_Get, .Ref_Set, .Range_New, .Seq, .Let_Bind,
		.If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str, .Loop_While, .Loop_For_Range,
		.Loop_For_Each, .Loop_Infinite, .Break_Loop, .Continue_Loop, .Return_Val,
		.Labeled_Block, .Labeled_Break, .Try_Finally, .Drop_Affine, .Defect_Trap, .Closure_New,
		.Call_Direct, .Call_Indirect, .Call_Extern, .Dict_Make, .Dict_Call, .Error_Wrap,
		.Error_Unwrap, .Error_Match_Tag, .Print_Val, .Assert_Cond, .Assert_Eq:
		unreachable()
	}
	unreachable()
}

@(private = "file")
link_finish_fn_bodies_and_exports :: proc(
	dst: ^core_ir.Core_Builder,
	lm: ^Loaded_Module,
	m: ^Link_Mod_Maps,
	is_root: bool,
) -> bool {
	src := &lm.core_mod
	s := &lm.sema_ctx
	for i := u32(1); int(i) < len(src.funcs); i += 1 {
		if fd, fok := find_fn_def_for_core_fn(s, base.Func_Id(i)); fok && fd.is_imported {
			continue
		}
		fn := src.funcs[i]
		nfn := m.func_map[i]
		if fn.body != base.INVALID_CORE {
			core_ir.set_func_body(dst, nfn, remap_core_id(fn.body, m.node_base))
		}
		if fn.source_fn_id != base.INVALID_FUNC {
			core_ir.set_func_source(dst, nfn, remap_func_id(fn.source_fn_id, m.func_map))
		}
	}
	if !is_root {
		return true
	}
	for td in src.tests {
		if !core_ir.add_test(dst, td.name, remap_func_id(td.fn_id, m.func_map), td.span) {
			return false
		}
	}
	for ex in src.exports {
		nex := ex
		nex.func_id = remap_func_id(ex.func_id, m.func_map)
		nex.global_id = remap_global_id(ex.global_id, m.global_map)
		nex.type_id = remap_type_via(m.type_remap, ex.type_id)
		if !core_ir.add_export(dst, nex) {
			return false
		}
	}
	return true
}

@(private = "file")
link_copy_nodes_and_bodies :: proc(
	dst: ^core_ir.Core_Builder,
	lm: ^Loaded_Module,
	m: ^Link_Mod_Maps,
	is_root: bool,
	scratch: mem.Allocator,
) -> bool {
	src := &lm.core_mod
	for i := u32(1); int(i) < len(src.ops); i += 1 {
		op := src.ops[i]
		d := src.data[i]
		flags := src.flags[i]
		eff := src.eff_flags[i]
		abi := src.abi_modes[i]
		ty := remap_type_via(m.type_remap, src.types[i])
		nd: core_ir.Core_Node_Data
		ok := false
		switch op {
		case .Const_Unit, .Const_Bool, .Const_Int, .Const_Float, .Const_String, .Const_Bytes,
			.Local_Get, .Local_Set, .Global_Ref, .Fn_Ref, .Unary_Op, .Binary_Op, .String_Concat,
			.String_Format, .Show_Value, .Eq_Value, .Compare_Value, .Option_None, .Let_Bind,
			.Continue_Loop, .Error_Wrap, .Error_Unwrap, .Error_Match_Tag, .Print_Val:
			nd, ok = remap_node_leaf_prim(dst, src, m, op, d, scratch)
		case .Record_New, .Record_Get, .Record_Update, .Record_Extend, .Record_Restrict,
			.Tuple_New, .Tuple_Get, .Variant_New, .Variant_Tag, .Variant_Field, .Variant_Field_Set,
		.Option_Some,
			.Option_Is_Some, .Option_Unwrap, .List_New, .List_Get, .List_Set, .List_Len,
			.List_Concat, .List_Slice, .List_Op, .Vector_Op, .Map_New, .Map_Get, .Map_Set,
			.Map_Op, .String_Op, .Bytes_Op, .Ref_New, .Ref_Get, .Ref_Set, .Range_New:
			nd, ok = remap_node_agg(dst, src, m, op, d, scratch)
		case .Seq, .If_Branch, .Switch_Tag, .Switch_Int, .Switch_Str, .Loop_While,
			.Loop_For_Range, .Loop_For_Each, .Loop_Infinite, .Break_Loop, .Return_Val,
			.Labeled_Block, .Labeled_Break, .Try_Finally, .Drop_Affine, .Defect_Trap,
			.Assert_Cond, .Assert_Eq:
			nd, ok = remap_node_ctrl(dst, src, m, op, d, scratch)
		case .Closure_New, .Call_Direct, .Call_Indirect, .Call_Extern, .Dict_Make, .Dict_Call:
			nd, ok = remap_node_calls(dst, src, m, &op, d, &flags, &eff, &abi, scratch)
		case .Handler_New, .Handle_Scope, .Perform_Service, .Perform_Fail, .Perform_Control,
			.Resume_Cont, .Async_Prim:
			nd, ok = remap_node_effects(dst, src, m, op, d, scratch)
		case .Invalid:
			return false
		}
		if !ok {
			return false
		}
		nid, e_ok := core_ir.emit_node(dst, op, ty, nd, flags, eff, abi, src.spans[i])
		if !e_ok {
			return false
		}
		dst.origins[u32(nid)] = src.origins[i]
	}
	return link_finish_fn_bodies_and_exports(dst, lm, m, is_root)
}

@(private = "file")
link_core_modules :: proc(
	sess: ^Compile_Session,
	mods: []Loaded_Module,
	topo: []u32,
	out_builder: ^core_ir.Core_Builder,
) -> (u32, bool) {
	comp := sess.lifetimes.compilation
	scratch := sess.lifetimes.pass_scratch
	root_mod := &mods[topo[len(topo) - 1]]
	if !core_ir.builder_init(
		out_builder, comp, &sess.interner, root_mod.module_id, root_mod.module_name, nil,
	) {
		return 0, false
	}
	maps, m_ok := alloc_zero_slice(scratch, Link_Mod_Maps, u32(len(topo)))
	if !m_ok {
		return 0, false
	}
	for ti := u32(0); int(ti) < len(topo); ti += 1 {
		src := &mods[topo[ti]].core_mod
		ok0, ok1, ok2, ok3, ok4, ok5: bool
		maps[ti].func_map, ok0 = alloc_zero_slice(scratch, base.Func_Id, u32(len(src.funcs)))
		maps[ti].global_map, ok1 = alloc_zero_slice(scratch, core_ir.Global_Id, u32(len(src.globals)))
		maps[ti].local_map, ok2 = alloc_zero_slice(scratch, core_ir.Local_Id, u32(len(src.locals)))
		maps[ti].ext_map, ok3 = alloc_zero_slice(scratch, core_ir.Extern_Id, u32(len(src.externs)))
		maps[ti].ext_to_fn, ok4 = alloc_zero_slice(scratch, base.Func_Id, u32(len(src.externs)))
		maps[ti].type_remap, ok5 = alloc_zero_slice(
			scratch, base.Type_Id, u32(len(src.types_table)),
		)
		if !(ok0 && ok1 && ok2 && ok3 && ok4 && ok5) {
			return 0, false
		}
	}
	for ti := u32(0); int(ti) < len(topo); ti += 1 {
		lm := &mods[topo[ti]]
		is_root := int(ti) == len(topo) - 1
		if !link_copy_pools(out_builder, &lm.core_mod, &maps[ti]) {
			return 0, false
		}
		if !link_copy_types(out_builder, lm, &maps[ti], scratch) {
			return 0, false
		}
		if !link_copy_effects(out_builder, &lm.core_mod, &maps[ti], scratch) {
			return 0, false
		}
		if !link_reserve_funcs_and_externs(out_builder, mods, topo, maps, ti, is_root, scratch) {
			return 0, false
		}
		if !link_copy_handlers_and_globals(out_builder, mods, topo, maps, ti, is_root, scratch) {
			return 0, false
		}
		if !link_copy_nodes_and_bodies(out_builder, lm, &maps[ti], is_root, scratch) {
			return 0, false
		}
	}
	return maps[len(topo) - 1].func_start, true
}

@(private = "file")
find_unit_type_in_builder :: proc(b: ^core_ir.Core_Builder) -> base.Type_Id {
	for i := u32(1); i < b.types_table.count; i += 1 {
		if b.types_table.items[i].kind == .Unit {
			return base.Type_Id(i)
		}
	}
	return base.Type_Id(1)
}

@(private = "file")
has_exported_entry_name :: proc(
	b: ^core_ir.Core_Builder,
	intr: ^base.String_Interner,
) -> bool {
	s_exp, has_exp := base.find_string(intr, "__exp_main")
	s_main, has_main := base.find_string(intr, "main")
	for i := u32(0); i < b.exports.count; i += 1 {
		ex := b.exports.items[i]
		if ex.kind != .Func {
			continue
		}
		if (has_exp && ex.name == s_exp) || (has_main && ex.name == s_main) {
			return true
		}
	}
	return false
}

@(private = "file")
find_builder_root_fn :: proc(
	b: ^core_ir.Core_Builder,
	root_start: u32,
	intr: ^base.String_Interner,
	name: string,
) -> (base.Func_Id, bool) {
	sym, ok := base.find_string(intr, name)
	if !ok {
		return base.INVALID_FUNC, false
	}
	start := root_start if root_start > 0 else 1
	for i := start; i < b.funcs.count; i += 1 {
		if b.funcs.items[i].name == sym {
			return b.funcs.items[i].id, true
		}
	}
	return base.INVALID_FUNC, false
}

@(private = "file")
synthesize_tests_entry :: proc(
	b: ^core_ir.Core_Builder,
	intr: ^base.String_Interner,
	scratch: mem.Allocator,
) -> bool {
	unit_ty := find_unit_type_in_builder(b)
	calls, c_ok := alloc_zero_slice(scratch, base.Core_Id, b.tests.count)
	if !c_ok {
		return false
	}
	eff: core_ir.Effect_Flags
	for i := u32(0); i < b.tests.count; i += 1 {
		tfn := b.funcs.items[u32(b.tests.items[i].fn_id)]
		eff |= tfn.effect_flags
		cid, ok := core_ir.emit_call_direct(
			b, tfn.id, nil, nil, unit_ty, {}, tfn.effect_flags, tfn.abi_mode, tfn.span,
		)
		if !ok {
			return false
		}
		calls[i] = cid
	}
	abi := core_ir.compute_abi_mode(eff)
	body := calls[0]
	if b.tests.count > 1 {
		seq_id, s_ok := core_ir.emit_seq(b, calls, unit_ty)
		if !s_ok {
			return false
		}
		body = seq_id
	}
	ename, _ := base.intern_string(intr, "__exp_main")
	efn, r_ok := core_ir.reserve_func(b, ename, unit_ty, eff, abi, {.Is_Exported})
	if !r_ok {
		return false
	}
	core_ir.begin_func_locals(b, efn)
	core_ir.set_func_body(b, efn, body)
	return core_ir.add_export(b, core_ir.Core_Export_Desc{
		name    = ename,
		kind    = .Func,
		func_id = efn,
	})
}

@(private = "file")
prepare_js_entry_point :: proc(
	b: ^core_ir.Core_Builder,
	root_start: u32,
	intr: ^base.String_Interner,
	scratch: mem.Allocator,
) -> (bool, bool, bool) {
	if has_exported_entry_name(b, intr) {
		return true, false, true
	}
	if fn_id, ok := find_builder_root_fn(b, root_start, intr, "main"); ok {
		b.funcs.items[u32(fn_id)].flags += {.Is_Exported}
		mname, _ := base.intern_string(intr, "main")
		e_ok := core_ir.add_export(b, core_ir.Core_Export_Desc{
			name = mname, kind = .Func, func_id = fn_id,
		})
		return true, true, e_ok
	}
	if fn_id, ok := find_builder_root_fn(b, root_start, intr, "__module_main"); ok {
		b.funcs.items[u32(fn_id)].flags += {.Is_Exported}
		ename, _ := base.intern_string(intr, "__exp_main")
		e_ok := core_ir.add_export(b, core_ir.Core_Export_Desc{
			name = ename, kind = .Func, func_id = fn_id,
		})
		return true, true, e_ok
	}
	if b.tests.count > 0 {
		s_ok := synthesize_tests_entry(b, intr, scratch)
		return false, true, s_ok
	}
	return false, false, true
}

@(private = "file")
emit_js_outputs :: proc(
	sess: ^Compile_Session,
	res: ^Compile_Result,
	mods: []Loaded_Module,
	topo: []u32,
	opts: Compile_Options,
	has_named_entry: bool,
) -> bool {
	comp := sess.lifetimes.compilation
	js_name := opts.js_file_name
	if len(js_name) == 0 {
		stem := os.stem(res.root_path)
		if len(stem) == 0 {
			stem = "out"
		}
		js_name = fmt_concat2(comp, stem, ".mjs")
	}
	extra_srcs: []js_backend.Source_File_Info
	if opts.emit_source_map && len(topo) > 1 {
		if arr, ok := alloc_zero_slice(
			sess.lifetimes.pass_scratch, js_backend.Source_File_Info, u32(len(topo)),
		); ok {
			for idx, i in topo {
				m := &mods[idx]
				arr[i] = js_backend.Source_File_Info{
					module_id   = m.module_id,
					source_name = m.display_path,
					source      = m.source,
				}
			}
			extra_srcs = arr
		}
	}
	use_vclock := opts.virtual_clock || (len(res.core_mod.tests) > 0 && !has_named_entry)
	js_opts := js_backend.Emit_Options{
		source_name     = os.base(res.root_path),
		js_file_name    = js_name,
		emit_source_map = opts.emit_source_map,
		emit_dts        = opts.emit_dts,
		virtual_clock   = use_vclock,
		include_tests   = opts.include_tests,
		extra_sources   = extra_srcs,
	}
	js_buf, map_buf, dts_buf: base.Byte_Builder
	base.builder_init(&js_buf, comp)
	base.builder_init(&map_buf, comp)
	base.builder_init(&dts_buf, comp)
	emit_res := js_backend.emit_js_module_ex(
		&res.core_mod, res.root_source, js_opts,
		&js_buf, &map_buf, &dts_buf, &res.counters, sess.lifetimes.pass_scratch,
	)
	base.lifetimes_reset_scratch(&sess.lifetimes, false)
	if !emit_res.ok {
		return false
	}
	res.js_bytes = base.get_bytes(&js_buf)
	res.map_bytes = base.get_bytes(&map_buf)
	res.dts_bytes = base.get_bytes(&dts_buf)
	res.runtime_helpers = emit_res.runtime_helpers
	res.runtime_bytes = emit_res.runtime_bytes
	return true
}

@(private = "file")
emit_c_outputs :: proc(
	sess: ^Compile_Session,
	res: ^Compile_Result,
	opts: Compile_Options,
) -> bool {
	comp := sess.lifetimes.compilation
	c_name := opts.c_file_name
	if len(c_name) == 0 {
		stem := os.stem(res.root_path)
		if len(stem) == 0 {
			stem = "out"
		}
		c_name = fmt_concat2(comp, stem, ".c")
	}
	c_opts := c_backend.Emit_Options{
		source_name   = os.base(res.root_path),
		c_file_name   = c_name,
		include_tests = opts.include_tests,
	}
	c_buf: base.Byte_Builder
	base.builder_init(&c_buf, comp)
	emit_res := c_backend.emit_c_module(
		&res.core_mod, c_opts, &c_buf, &res.counters, sess.lifetimes.pass_scratch,
	)
	base.lifetimes_reset_scratch(&sess.lifetimes, false)
	if !emit_res.ok {
		return false
	}
	res.c_bytes = base.get_bytes(&c_buf)
	res.runtime_helpers = emit_res.runtime_helpers
	res.runtime_bytes = emit_res.runtime_bytes
	return true
}

@(private = "file")
emit_target_outputs :: proc(
	sess: ^Compile_Session,
	res: ^Compile_Result,
	mods: []Loaded_Module,
	topo: []u32,
	root: ^Loaded_Module,
	opts: Compile_Options,
	has_named_entry: bool,
) -> bool {
	if opts.emit_js && !emit_js_outputs(sess, res, mods, topo, opts, has_named_entry) {
		_ = base.push_diag(&root.diags, base.Diagnostic{
			code     = .E0028_Max_Capacity_Exceeded,
			severity = .Error,
			message  = "JavaScript code emission failed",
		})
		return false
	}
	if opts.emit_c && !emit_c_outputs(sess, res, opts) {
		_ = base.push_diag(&root.diags, base.Diagnostic{
			code     = .E0028_Max_Capacity_Exceeded,
			severity = .Error,
			message  = "C code emission failed",
		})
		return false
	}
	return true
}

@(private = "file")
verify_and_finish_builder :: proc(
	sess: ^Compile_Session,
	b: ^core_ir.Core_Builder,
	root: ^Loaded_Module,
) -> (core_ir.Core_Module, bool) {
	saved_cnt := b.counters
	b.counters = nil
	mod := core_ir.builder_finish(b)
	b.counters = saved_cnt
	_ = core_ir.compute_may_touch_sync_fail(&mod, sess.lifetimes.pass_scratch)
	_ = core_ir.compute_uniqueness_flags(&mod, sess.lifetimes.pass_scratch)
	when ODIN_DEBUG || ODIN_TEST {
		vres := core_ir.verify_module(&mod, sess.lifetimes.pass_scratch)
		base.lifetimes_reset_scratch(&sess.lifetimes, false)
		if !vres.ok {
			_ = base.push_diag(&root.diags, base.Diagnostic{
				code     = .E0028_Max_Capacity_Exceeded,
				severity = .Error,
				message  = "linked Core IR verification failed",
			})
			return {}, false
		}
	} else {
		base.lifetimes_reset_scratch(&sess.lifetimes, false)
	}
	return mod, true
}

@(private = "file")
core_func_matches :: proc(a: core_ir.Core_Func, b: core_ir.Core_Func) -> bool {
	return a.name == b.name && a.body == b.body && a.locals_start == b.locals_start &&
		a.span == b.span && a.extern_idx == b.extern_idx
}

@(private = "file")
prune_core_and_adjust_root :: proc(sess: ^Compile_Session, res: ^Compile_Result) {
	scratch := sess.lifetimes.pass_scratch
	old_root := res.root_func_start
	old_funcs: []core_ir.Core_Func
	if old_root > 1 && len(res.core_mod.funcs) > 1 {
		snap, ok := alloc_zero_slice(scratch, core_ir.Core_Func, u32(len(res.core_mod.funcs)))
		if ok {
			copy(snap, res.core_mod.funcs)
			old_funcs = snap
		}
	}
	_ = incremental.prune_unreachable_core(&res.core_mod, scratch)
	if old_root > 1 && len(old_funcs) > 0 {
		new_root := u32(len(res.core_mod.funcs))
		old_i := u32(1)
		for j := u32(1); int(j) < len(res.core_mod.funcs); j += 1 {
			for int(old_i) < len(old_funcs) &&
				!core_func_matches(res.core_mod.funcs[j], old_funcs[old_i]) {
				old_i += 1
			}
			if int(old_i) >= len(old_funcs) {
				break
			}
			if old_i >= old_root {
				new_root = j
				break
			}
			old_i += 1
		}
		res.root_func_start = new_root
	}
	base.lifetimes_reset_scratch(&sess.lifetimes, false)
}

@(private = "file")
attach_diagnostic_edits :: proc(mods: []Loaded_Module, topo: []u32, comp: mem.Allocator) {
	for idx in topo {
		m := &mods[idx]
		if len(m.source) > 0 {
			_ = exp_fmt.collect_foreign_idiom_edits(m.source, &m.diags, comp)
		}
	}
}

@(private = "file")
append_macro_dep_inputs :: proc(
	sess: ^Compile_Session,
	base_inputs: []Build_Input_Hash,
	comp: mem.Allocator,
) -> []Build_Input_Hash {
	if len(sess.macro_deps) == 0 {
		return base_inputs
	}
	total := u32(len(base_inputs) + len(sess.macro_deps))
	out, ok := alloc_zero_slice(comp, Build_Input_Hash, total)
	if !ok {
		return base_inputs
	}
	for b, i in base_inputs {
		out[i] = b
	}
	n := len(base_inputs)
	for dep in sess.macro_deps {
		if fdata, err := os.read_entire_file(dep, sess.lifetimes.pass_scratch); err == nil {
			h := xxhash.XXH3_64(fdata) if len(fdata) > 0 else 0
			out[n] = Build_Input_Hash{abs_path = dep, content_hash = h}
			n += 1
		}
	}
	return out[:n]
}

@(private = "file")
collect_build_inputs :: proc(
	mods: []Loaded_Module,
	topo: []u32,
	comp: mem.Allocator,
) -> []Build_Input_Hash {
	if len(topo) == 0 {
		return nil
	}
	out, ok := alloc_zero_slice(comp, Build_Input_Hash, u32(len(topo)))
	if !ok {
		return nil
	}
	for idx, i in topo {
		m := &mods[idx]
		out[i] = Build_Input_Hash{
			abs_path     = m.abs_path,
			content_hash = m.raw_source_hash,
		}
	}
	return out
}

@(private = "file")
finalize_core_and_js :: proc(
	sess: ^Compile_Session,
	mods: []Loaded_Module,
	topo: []u32,
	res: ^Compile_Result,
	opts: Compile_Options,
) -> bool {
	if !lower_all_modules(sess, mods, topo, &res.counters) {
		return false
	}
	destroy_all_asts(mods)
	root := &mods[topo[len(topo) - 1]]
	merged_builder: core_ir.Core_Builder
	active_builder := &root.core_builder
	res.root_func_start = 1
	need_reverify := false
	if len(topo) > 1 {
		r_start, l_ok := link_core_modules(sess, mods, topo, &merged_builder)
		base.lifetimes_reset_scratch(&sess.lifetimes, false)
		if !l_ok {
			_ = base.push_diag(&root.diags, base.Diagnostic{
				code     = .E0028_Max_Capacity_Exceeded,
				severity = .Error,
				message  = "failed to link imported modules into Core IR",
			})
			return false
		}
		active_builder = &merged_builder
		res.root_func_start = r_start
		need_reverify = true
	}
	has_named_entry := true
	emit_any := opts.emit_js || opts.emit_c
	if emit_any {
		named, modified, p_ok := prepare_js_entry_point(
			active_builder, res.root_func_start, &sess.interner, sess.lifetimes.pass_scratch,
		)
		base.lifetimes_reset_scratch(&sess.lifetimes, false)
		if !p_ok {
			return false
		}
		has_named_entry = named
		if modified {
			need_reverify = true
		}
	}
	if need_reverify {
		mod, ok := verify_and_finish_builder(sess, active_builder, root)
		if !ok {
			return false
		}
		res.core_mod = mod
	} else {
		res.core_mod = root.core_mod
	}
	res.has_core_mod = true
	if emit_any {
		prune_core_and_adjust_root(sess, res)
	}
	return emit_target_outputs(sess, res, mods, topo, root, opts, has_named_entry)
}

compile_file :: proc(
	sess: ^Compile_Session,
	entry_path: string,
	opts: Compile_Options,
) -> Compile_Result {
	assert(sess != nil && sess.initialized)
	res := Compile_Result{root_path = entry_path}
	g, load_ok := load_module_graph(sess, entry_path, opts, &res.counters)
	defer destroy_all_asts(g.mods[:g.mod_count])
	comp := sess.lifetimes.compilation
	if !load_ok || g.topo_count == 0 || has_any_errors(g.mods[:g.mod_count], g.topo[:g.topo_count]) {
		if opts.collect_edits {
			attach_diagnostic_edits(g.mods[:g.mod_count], g.topo[:g.topo_count], comp)
		}
		res.diags, res.error_count = collect_all_diags(g.mods[:g.mod_count], g.topo[:g.topo_count], comp)
		res.mem_stats = snapshot_mem_stats(sess)
		return res
	}
	root := &g.mods[g.topo[g.topo_count - 1]]
	res.root_source = root.source
	res.root_path = root.display_path
	sess.macro_deps = make([dynamic]string, comp)
	if !check_all_modules(sess, &g, opts, &res.counters) {
		if opts.emit_expanded {
			res.expanded_source = root.source
		}
		if opts.collect_edits {
			attach_diagnostic_edits(g.mods[:g.mod_count], g.topo[:g.topo_count], comp)
		}
		res.diags, res.error_count = collect_all_diags(g.mods[:g.mod_count], g.topo[:g.topo_count], comp)
		res.mem_stats = snapshot_mem_stats(sess)
		return res
	}
	mods := g.mods[:g.mod_count]
	topo := g.topo[:g.topo_count]
	res.inputs = collect_build_inputs(mods, topo, comp)
	res.inputs = append_macro_dep_inputs(sess, res.inputs, comp)
	if opts.emit_expanded {
		res.expanded_source = root.source
	}
	if opts.emit_sig {
		res.sig_text = collect_root_signatures(&root.sema_ctx, comp)
		base.lifetimes_reset_scratch(&sess.lifetimes, false)
	}
	if opts.need_core_ir || opts.emit_js || opts.emit_c {
		if !finalize_core_and_js(sess, mods, topo, &res, opts) {
			res.diags, res.error_count = collect_all_diags(mods, topo, comp)
			res.mem_stats = snapshot_mem_stats(sess)
			return res
		}
	}
	if opts.collect_edits {
		attach_diagnostic_edits(mods, topo, comp)
	}
	res.diags, res.error_count = collect_all_diags(mods, topo, comp)
	res.ok = res.error_count == 0
	res.mem_stats = snapshot_mem_stats(sess)
	return res
}
