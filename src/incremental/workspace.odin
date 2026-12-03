package incremental

import "core:hash/xxhash"
import "core:mem"
import "exp:ast"
import "exp:base"
import "exp:core_ir"
import "exp:js_backend"
import "exp:lexer"
import "exp:parser"
import "exp:sema"

MAX_WORKSPACE_MODULES           :: u32(4096)
INVALID_WORKSPACE_MOD           :: u32(max(u32))
MODULE_SLAB_RESERVE_BYTES       :: uint(16 * 1024 * 1024)
SOURCE_ARENA_RESERVE_BYTES      :: uint(8 * 1024 * 1024)
DIAG_ARENA_RESERVE_BYTES        :: uint(2 * 1024 * 1024)
COMPILATION_ARENA_RESERVE_BYTES :: uint(64 * 1024 * 1024)
PASS_SCRATCH_RESERVE_BYTES      :: uint(32 * 1024 * 1024)
GRAPH_ARENA_RESERVE_BYTES       :: uint(4 * 1024 * 1024)

Decl_Sig_Entry :: struct {
	name:           string,
	sig_text:       string,
	sig_hash:       u64,
	template_hash:  u64,
	is_exported:    bool,
	effect_summary: string,
	error_summary:  string,
}

Module_Cache_Key :: struct {
	content_hash:  u64,
	deps_sig_hash: u64,
}

Module_Workspace_Slab :: struct {
	arena:           base.Virtual_Arena,
	initialized:     bool,
	export_sema:     sema.Sema,
	has_export_sema: bool,
	exports:         []Decl_Sig_Entry,
	export_sig_hash: u64,
	export_tpl_hash: u64,
	import_paths:    []string,
	js_bytes:        []u8,
	map_bytes:       []u8,
	dts_bytes:       []u8,
}

Workspace_Dep_Edge :: struct {
	target_idx: u32,
	raw_path:   string,
}

Workspace_Module :: struct {
	module_id:         base.Module_Id,
	path:              string,
	module_name:       base.Str_Id,
	source_arena:      base.Virtual_Arena,
	has_source_arena:  bool,
	source:            string,
	content_hash:      u64,
	source_dirty:      bool,
	cache_key:         Module_Cache_Key,
	slab:              ^Module_Workspace_Slab,
	has_valid_slab:    bool,
	export_sig_hash:   u64,
	diag_arena:        base.Virtual_Arena,
	has_diag_arena:    bool,
	diags:             base.Diag_List,
	has_diags:         bool,
	last_check_failed: bool,
	last_checked_gen:  u64,
	dep_start:         u32,
	dep_len:           u32,
	rev_dep_start:     u32,
	rev_dep_len:       u32,
}

Workspace_Memory_Stats :: struct {
	slabs:                 base.Memory_Stats,
	sources:               base.Memory_Stats,
	diagnostics:           base.Memory_Stats,
	compilation:           base.Memory_Stats,
	pass_scratch:          base.Memory_Stats,
	graph:                 base.Memory_Stats,
	total_live_bytes:      uint,
	total_committed_bytes: uint,
}

Workspace :: struct {
	persistent_alloc:   mem.Allocator,
	workspace_alloc:    mem.Allocator,
	interner:           base.String_Interner,
	compilation_arena:  base.Virtual_Arena,
	pass_scratch_arena: base.Virtual_Arena,
	graph_arena:        base.Virtual_Arena,
	modules:            []Workspace_Module,
	module_count:       u32,
	dep_edges:          []Workspace_Dep_Edge,
	rev_dep_edges:      []u32,
	total_counters:     base.Work_Counters,
	last_counters:      base.Work_Counters,
	check_gen:          u64,
	graph_dirty:        bool,
	emit_js:            bool,
	emit_source_map:    bool,
	emit_dts:           bool,
	initialized:        bool,
}

@(private = "file")
module_slab_create :: proc(alloc: mem.Allocator) -> (^Module_Workspace_Slab, bool) {
	raw, err := mem.alloc(size_of(Module_Workspace_Slab), align_of(Module_Workspace_Slab), alloc)
	if err != nil || raw == nil {
		return nil, false
	}
	slab := (^Module_Workspace_Slab)(raw)
	slab^ = {}
	if base.virtual_arena_init(&slab.arena, MODULE_SLAB_RESERVE_BYTES) != nil {
		_ = mem.free_with_size(raw, size_of(Module_Workspace_Slab), alloc)
		return nil, false
	}
	slab.initialized = true
	return slab, true
}

@(private = "file")
module_slab_destroy :: proc(alloc: mem.Allocator, slab: ^Module_Workspace_Slab) {
	if slab == nil {
		return
	}
	if slab.initialized {
		base.virtual_arena_destroy(&slab.arena)
	}
	slab^ = {}
	_ = mem.free_with_size(slab, size_of(Module_Workspace_Slab), alloc)
}

workspace_init :: proc(
	ws: ^Workspace,
	persistent_alloc: mem.Allocator,
	workspace_alloc: mem.Allocator,
) -> bool {
	assert(ws != nil)
	assert(persistent_alloc.procedure != nil)
	assert(workspace_alloc.procedure != nil)
	ws^ = Workspace{
		persistent_alloc = persistent_alloc,
		workspace_alloc  = workspace_alloc,
		graph_dirty      = true,
		emit_js          = true,
		emit_source_map  = true,
		emit_dts         = true,
	}
	base.interner_init(&ws.interner, persistent_alloc)
	if base.virtual_arena_init(&ws.compilation_arena, COMPILATION_ARENA_RESERVE_BYTES) != nil {
		base.interner_destroy(&ws.interner)
		ws^ = {}
		return false
	}
	if base.virtual_arena_init(&ws.pass_scratch_arena, PASS_SCRATCH_RESERVE_BYTES) != nil {
		base.virtual_arena_destroy(&ws.compilation_arena)
		base.interner_destroy(&ws.interner)
		ws^ = {}
		return false
	}
	if base.virtual_arena_init(&ws.graph_arena, GRAPH_ARENA_RESERVE_BYTES) != nil {
		base.virtual_arena_destroy(&ws.pass_scratch_arena)
		base.virtual_arena_destroy(&ws.compilation_arena)
		base.interner_destroy(&ws.interner)
		ws^ = {}
		return false
	}
	ws.initialized = true
	return true
}

workspace_destroy :: proc(ws: ^Workspace) {
	assert(ws != nil)
	if !ws.initialized {
		return
	}
	for i := u32(0); i < ws.module_count; i += 1 {
		m := &ws.modules[i]
		module_slab_destroy(ws.workspace_alloc, m.slab)
		m.slab = nil
		if m.has_source_arena {
			base.virtual_arena_destroy(&m.source_arena)
		}
		if m.has_diag_arena {
			base.virtual_arena_destroy(&m.diag_arena)
		}
		inc_free_str(ws.workspace_alloc, m.path)
	}
	inc_free_slice(ws.workspace_alloc, ws.modules)
	base.virtual_arena_destroy(&ws.graph_arena)
	base.virtual_arena_destroy(&ws.pass_scratch_arena)
	base.virtual_arena_destroy(&ws.compilation_arena)
	base.interner_destroy(&ws.interner)
	ws^ = {}
}

@(private = "file")
normalize_path_into :: proc(raw: string, out_buf: []u8) -> (string, bool) {
	segs: [64]string
	seg_count: u32 = 0
	is_abs := len(raw) > 0 && (raw[0] == '/' || raw[0] == '\\')
	i := 0
	for i < len(raw) {
		for i < len(raw) && (raw[i] == '/' || raw[i] == '\\') {
			i += 1
		}
		start := i
		for i < len(raw) && raw[i] != '/' && raw[i] != '\\' {
			i += 1
		}
		if i == start {
			break
		}
		part := raw[start:i]
		if part == "." {
			continue
		}
		if part == ".." {
			if seg_count > 0 && segs[seg_count - 1] != ".." {
				seg_count -= 1
			} else if !is_abs && seg_count < 64 {
				segs[seg_count] = part
				seg_count += 1
			}
			continue
		}
		if seg_count >= 64 {
			return "", false
		}
		segs[seg_count] = part
		seg_count += 1
	}
	pos := 0
	if is_abs {
		if pos >= len(out_buf) {
			return "", false
		}
		out_buf[pos] = '/'
		pos += 1
	}
	for s_idx := u32(0); s_idx < seg_count; s_idx += 1 {
		if s_idx > 0 {
			if pos >= len(out_buf) {
				return "", false
			}
			out_buf[pos] = '/'
			pos += 1
		}
		seg := segs[s_idx]
		if pos + len(seg) > len(out_buf) {
			return "", false
		}
		copy(out_buf[pos:pos + len(seg)], seg)
		pos += len(seg)
	}
	return string(out_buf[:pos]), true
}

@(private = "file")
extract_stem :: proc(path: string) -> string {
	start := 0
	for i := 0; i < len(path); i += 1 {
		if path[i] == '/' || path[i] == '\\' {
			start = i + 1
		}
	}
	seg := path[start:]
	if len(seg) > 4 && seg[len(seg) - 4:] == ".exp" {
		seg = seg[:len(seg) - 4]
	}
	return seg if len(seg) > 0 else "main"
}

@(private = "file")
extract_dir :: proc(path: string) -> string {
	last := -1
	for i := 0; i < len(path); i += 1 {
		if path[i] == '/' || path[i] == '\\' {
			last = i
		}
	}
	if last < 0 {
		return ""
	}
	return path[:last]
}

find_workspace_module :: proc(ws: ^Workspace, path: string) -> (u32, bool) {
	assert(ws != nil)
	buf: [512]u8
	norm, ok := normalize_path_into(path, buf[:])
	target := norm if ok else path
	for i := u32(0); i < ws.module_count; i += 1 {
		if ws.modules[i].path == target {
			return i, true
		}
	}
	return INVALID_WORKSPACE_MOD, false
}

get_module_exports :: proc(ws: ^Workspace, mod_idx: u32) -> []Decl_Sig_Entry {
	assert(ws != nil)
	if mod_idx >= ws.module_count || !ws.modules[mod_idx].has_valid_slab {
		return nil
	}
	return ws.modules[mod_idx].slab.exports
}

get_module_js :: proc(ws: ^Workspace, mod_idx: u32) -> []u8 {
	assert(ws != nil)
	if mod_idx >= ws.module_count || !ws.modules[mod_idx].has_valid_slab {
		return nil
	}
	return ws.modules[mod_idx].slab.js_bytes
}

get_module_source_map :: proc(ws: ^Workspace, mod_idx: u32) -> []u8 {
	assert(ws != nil)
	if mod_idx >= ws.module_count || !ws.modules[mod_idx].has_valid_slab {
		return nil
	}
	return ws.modules[mod_idx].slab.map_bytes
}

get_module_dts :: proc(ws: ^Workspace, mod_idx: u32) -> []u8 {
	assert(ws != nil)
	if mod_idx >= ws.module_count || !ws.modules[mod_idx].has_valid_slab {
		return nil
	}
	return ws.modules[mod_idx].slab.dts_bytes
}

get_module_diagnostics :: proc(ws: ^Workspace, mod_idx: u32) -> []base.Diagnostic {
	assert(ws != nil)
	if mod_idx >= ws.module_count || !ws.modules[mod_idx].has_diags {
		return nil
	}
	return base.get_diagnostics(&ws.modules[mod_idx].diags)
}

get_module_cache_key :: proc(ws: ^Workspace, mod_idx: u32) -> Module_Cache_Key {
	assert(ws != nil)
	if mod_idx >= ws.module_count {
		return {}
	}
	return ws.modules[mod_idx].cache_key
}

get_module_export_hash :: proc(ws: ^Workspace, mod_idx: u32) -> u64 {
	assert(ws != nil)
	if mod_idx >= ws.module_count || !ws.modules[mod_idx].has_valid_slab {
		return 0
	}
	return ws.modules[mod_idx].export_sig_hash
}

get_module_was_checked_last_run :: proc(ws: ^Workspace, mod_idx: u32) -> bool {
	assert(ws != nil)
	if mod_idx >= ws.module_count || ws.check_gen == 0 {
		return false
	}
	return ws.modules[mod_idx].last_checked_gen == ws.check_gen
}

@(private = "file")
mem_stats_accum :: proc(dst: ^base.Memory_Stats, src: base.Memory_Stats) {
	dst.live_bytes += src.live_bytes
	dst.reserved_bytes += src.reserved_bytes
	dst.committed_bytes += src.committed_bytes
	dst.unused_retained_bytes += src.unused_retained_bytes
	dst.reclaimable_bytes += src.reclaimable_bytes
}

workspace_memory_stats :: proc(ws: ^Workspace) -> Workspace_Memory_Stats {
	assert(ws != nil)
	out: Workspace_Memory_Stats
	if !ws.initialized {
		return out
	}
	for i := u32(0); i < ws.module_count; i += 1 {
		m := &ws.modules[i]
		if m.slab != nil && m.slab.initialized {
			mem_stats_accum(&out.slabs, base.virtual_arena_stats(&m.slab.arena))
		}
		if m.has_source_arena {
			mem_stats_accum(&out.sources, base.virtual_arena_stats(&m.source_arena))
		}
		if m.has_diag_arena {
			mem_stats_accum(&out.diagnostics, base.virtual_arena_stats(&m.diag_arena))
		}
	}
	out.compilation = base.virtual_arena_stats(&ws.compilation_arena)
	out.pass_scratch = base.virtual_arena_stats(&ws.pass_scratch_arena)
	out.graph = base.virtual_arena_stats(&ws.graph_arena)
	out.total_live_bytes = out.slabs.live_bytes + out.sources.live_bytes +
		out.diagnostics.live_bytes + out.compilation.live_bytes +
		out.pass_scratch.live_bytes + out.graph.live_bytes
	out.total_committed_bytes = out.slabs.committed_bytes + out.sources.committed_bytes +
		out.diagnostics.committed_bytes + out.compilation.committed_bytes +
		out.pass_scratch.committed_bytes + out.graph.committed_bytes
	return out
}

@(private = "file")
workspace_grow_modules :: proc(ws: ^Workspace, needed: u32) -> bool {
	if needed > MAX_WORKSPACE_MODULES {
		return false
	}
	if needed <= u32(len(ws.modules)) {
		return true
	}
	new_cap := max(u32(16), u32(len(ws.modules)))
	for new_cap < needed {
		if new_cap > MAX_WORKSPACE_MODULES / 2 {
			new_cap = MAX_WORKSPACE_MODULES
			break
		}
		new_cap *= 2
	}
	fresh, ok := inc_alloc_zero_slice(ws.workspace_alloc, Workspace_Module, new_cap)
	if !ok {
		return false
	}
	if ws.module_count > 0 {
		copy(fresh[:ws.module_count], ws.modules[:ws.module_count])
	}
	inc_free_slice(ws.workspace_alloc, ws.modules)
	ws.modules = fresh
	return true
}

@(private = "file")
module_store_source :: proc(m: ^Workspace_Module, source: string, content_hash: u64) -> bool {
	if !m.has_source_arena {
		reserve := max(SOURCE_ARENA_RESERVE_BYTES, uint(len(source)) * 2 + 4096)
		if base.virtual_arena_init(&m.source_arena, reserve) != nil {
			return false
		}
		m.has_source_arena = true
	} else if uint(len(source)) + 64 > m.source_arena.reserved_bytes {
		base.virtual_arena_destroy(&m.source_arena)
		reserve := max(SOURCE_ARENA_RESERVE_BYTES, uint(len(source)) * 2 + 4096)
		if base.virtual_arena_init(&m.source_arena, reserve) != nil {
			m.has_source_arena = false
			return false
		}
	}
	base.virtual_arena_reset(&m.source_arena)
	s_alloc := base.virtual_arena_allocator(&m.source_arena)
	cloned, ok := inc_clone_str(s_alloc, source)
	if !ok {
		return false
	}
	base.virtual_arena_decommit_unused(&m.source_arena)
	m.source = cloned
	m.content_hash = content_hash
	m.source_dirty = true
	return true
}

workspace_set_source :: proc(ws: ^Workspace, path: string, source: string) -> bool {
	assert(ws != nil && ws.initialized)
	buf: [512]u8
	norm, ok_n := normalize_path_into(path, buf[:])
	if !ok_n || len(norm) == 0 {
		return false
	}
	new_hash := xxhash.XXH3_64(transmute([]u8)source) if len(source) > 0 else u64(0)
	if idx, found := find_workspace_module(ws, norm); found {
		m := &ws.modules[idx]
		if m.content_hash == new_hash && m.source == source {
			return true
		}
		return module_store_source(m, source, new_hash)
	}
	if !workspace_grow_modules(ws, ws.module_count + 1) {
		return false
	}
	cloned_path, ok_p := inc_clone_str(ws.workspace_alloc, norm)
	if !ok_p {
		return false
	}
	stem := extract_stem(norm)
	mname, ok_s := base.intern_string(&ws.interner, stem)
	if !ok_s {
		inc_free_str(ws.workspace_alloc, cloned_path)
		return false
	}
	idx := ws.module_count
	m := &ws.modules[idx]
	m^ = Workspace_Module{
		module_id   = base.Module_Id(idx + 1),
		path        = cloned_path,
		module_name = mname,
	}
	if !module_store_source(m, source, new_hash) {
		inc_free_str(ws.workspace_alloc, cloned_path)
		m^ = {}
		return false
	}
	ws.module_count += 1
	ws.graph_dirty = true
	return true
}

workspace_update_file :: proc(ws: ^Workspace, path: string, source: string) -> bool {
	return workspace_set_source(ws, path, source)
}

@(private = "file")
scan_import_line :: proc(line: string) -> (string, bool) {
	i := 0
	for i < len(line) && (line[i] == ' ' || line[i] == '\t' || line[i] == '\r') {
		i += 1
	}
	if i + 7 > len(line) || line[i:i + 6] != "import" {
		return "", false
	}
	if line[i + 6] != ' ' && line[i + 6] != '\t' {
		return "", false
	}
	i += 6
	for i < len(line) && (line[i] == ' ' || line[i] == '\t') {
		i += 1
	}
	if i < len(line) && line[i] != '"' {
		for i < len(line) && line[i] != '=' && line[i] != '"' && line[i] != '\n' {
			i += 1
		}
		if i >= len(line) || line[i] != '=' {
			return "", false
		}
		i += 1
		for i < len(line) && (line[i] == ' ' || line[i] == '\t') {
			i += 1
		}
	}
	if i >= len(line) || line[i] != '"' {
		return "", false
	}
	start := i + 1
	end := start
	for end < len(line) && line[end] != '"' && line[end] != '\n' {
		if line[end] == '\\' && end + 1 < len(line) {
			end += 2
			continue
		}
		end += 1
	}
	if end >= len(line) || line[end] != '"' || end == start {
		return "", false
	}
	return line[start:end], true
}

@(private = "file")
scan_source_imports :: proc(
	source: string,
	out: ^sema.Dyn_Buf(string),
	scratch: mem.Allocator,
) {
	sema.buf_clear(out)
	in_triple := false
	pos := 0
	for pos < len(source) {
		line_start := pos
		for pos < len(source) && source[pos] != '\n' {
			pos += 1
		}
		line := source[line_start:pos]
		if pos < len(source) && source[pos] == '\n' {
			pos += 1
		}
		if !in_triple {
			if raw_imp, ok := scan_import_line(line); ok {
				_, _ = sema.buf_push(out, scratch, raw_imp)
			}
		}
		k := 0
		for k < len(line) {
			if !in_triple && k + 1 < len(line) && line[k] == '-' && line[k + 1] == '-' {
				break
			}
			if k + 2 < len(line) && line[k] == '"' && line[k + 1] == '"' && line[k + 2] == '"' {
				in_triple = !in_triple
				k += 3
				continue
			}
			k += 1
		}
	}
}

@(private = "file")
ws_has_prefix :: proc(s: string, p: string) -> bool {
	return len(s) >= len(p) && s[:len(p)] == p
}

@(private = "file")
ws_has_suffix :: proc(s: string, p: string) -> bool {
	return len(s) >= len(p) && s[len(s) - len(p):] == p
}

@(private = "file")
ws_contains_slash :: proc(s: string) -> bool {
	for i := 0; i < len(s); i += 1 {
		if s[i] == '/' {
			return true
		}
	}
	return false
}

@(private = "file")
ws_trim_slashes :: proc(s: string, left: bool, right: bool) -> string {
	lo := 0
	hi := len(s)
	if left {
		for lo < hi && s[lo] == '/' {
			lo += 1
		}
	}
	if right {
		for hi > lo && s[hi - 1] == '/' {
			hi -= 1
		}
	}
	return s[lo:hi]
}

@(private = "file")
ws_concat_into :: proc(buf: []u8, a: string, b: string, c: string = "") -> (string, bool) {
	total := len(a) + len(b) + len(c)
	if total > len(buf) {
		return "", false
	}
	pos := 0
	copy(buf[pos:pos + len(a)], a)
	pos += len(a)
	copy(buf[pos:pos + len(b)], b)
	pos += len(b)
	if len(c) > 0 {
		copy(buf[pos:pos + len(c)], c)
		pos += len(c)
	}
	return string(buf[:pos]), true
}

@(private = "file")
lookup_ws_rel_in_ancestors :: proc(
	ws: ^Workspace,
	importer_path: string,
	rel_cands: []string,
) -> (u32, bool) {
	buf: [512]u8
	cur := extract_dir(importer_path)
	for step := 0; step < 12; step += 1 {
		for rel in rel_cands {
			if len(cur) > 0 {
				if joined, ok := ws_concat_into(buf[:], cur, "/", rel); ok {
					if idx, fok := find_workspace_module(ws, joined); fok {
						return idx, true
					}
				}
			} else if idx, fok := find_workspace_module(ws, rel); fok {
				return idx, true
			}
		}
		if len(cur) == 0 {
			break
		}
		parent := extract_dir(cur)
		if parent == cur {
			break
		}
		cur = parent
	}
	for rel in rel_cands {
		if idx, fok := find_workspace_module(ws, rel); fok {
			return idx, true
		}
	}
	return INVALID_WORKSPACE_MOD, false
}

@(private = "file")
build_ws_pair_cands :: proc(
	prefix: string,
	body: string,
	first_sfx: string,
	second_sfx: string,
	b0: []u8,
	b1: []u8,
	cands: ^[2]string,
) -> int {
	n := 0
	if s, ok := ws_concat_into(b0, prefix, body, first_sfx); ok {
		cands[n] = s
		n += 1
	}
	if s, ok := ws_concat_into(b1, prefix, body, second_sfx); ok {
		cands[n] = s
		n += 1
	}
	return n
}

@(private = "file")
build_ws_pkg_cands :: proc(
	raw_import: string,
	b0: []u8,
	b1: []u8,
	cands: ^[2]string,
) -> int {
	if ws_has_prefix(raw_import, "web/") || ws_has_prefix(raw_import, "stdlib/") ||
		ws_has_prefix(raw_import, "std/") {
		rel := raw_import
		if ws_has_prefix(raw_import, "stdlib/") {
			rel = raw_import[len("stdlib/"):]
		} else if ws_has_prefix(raw_import, "std/") {
			rel = raw_import[len("std/"):]
		}
		rel = ws_trim_slashes(rel, false, true)
		if len(rel) == 0 {
			return 0
		}
		if ws_has_suffix(rel, ".exp") {
			if s, ok := ws_concat_into(b0, "stdlib/", rel); ok {
				cands[0] = s
				return 1
			}
			return 0
		}
		return build_ws_pair_cands("stdlib/", rel, ".exp", "/mod.exp", b0, b1, cands)
	}
	if ws_has_prefix(raw_import, "exp/") {
		pkg := ws_trim_slashes(raw_import[len("exp/"):], true, true)
		if len(pkg) == 0 {
			return 0
		}
		if ws_has_suffix(pkg, ".exp") {
			if s, ok := ws_concat_into(b0, "packages/exp_", pkg); ok {
				cands[0] = s
				return 1
			}
			return 0
		}
		s1 := ".exp" if ws_contains_slash(pkg) else "/mod.exp"
		s2 := "/mod.exp" if ws_contains_slash(pkg) else ".exp"
		return build_ws_pair_cands("packages/exp_", pkg, s1, s2, b0, b1, cands)
	}
	if ws_has_prefix(raw_import, "packages/") {
		pkg := ws_trim_slashes(raw_import, false, true)
		after := pkg[len("packages/"):]
		if len(after) == 0 {
			return 0
		}
		if ws_has_suffix(pkg, ".exp") {
			cands[0] = pkg
			return 1
		}
		s1 := ".exp" if ws_contains_slash(after) else "/mod.exp"
		s2 := "/mod.exp" if ws_contains_slash(after) else ".exp"
		return build_ws_pair_cands("", pkg, s1, s2, b0, b1, cands)
	}
	return 0
}

@(private = "file")
resolve_import_target :: proc(ws: ^Workspace, importer_path: string, raw_import: string) -> u32 {
	buf1, buf2: [512]u8
	has_ext := ws_has_suffix(raw_import, ".exp")
	cand := raw_import
	if !has_ext {
		if c, ok := ws_concat_into(buf1[:], raw_import, ".exp"); ok {
			cand = c
		}
	}
	is_rel := ws_has_prefix(cand, "./") || ws_has_prefix(cand, "../")
	if is_rel {
		dir := extract_dir(importer_path)
		if len(dir) > 0 {
			if joined, ok := ws_concat_into(buf2[:], dir, "/", cand); ok {
				if idx, fok := find_workspace_module(ws, joined); fok {
					return idx
				}
			}
		}
	}
	if idx, ok := find_workspace_module(ws, cand); ok {
		return idx
	}
	if !is_rel {
		dir := extract_dir(importer_path)
		if len(dir) > 0 {
			if joined, ok := ws_concat_into(buf2[:], dir, "/", cand); ok {
				if idx, fok := find_workspace_module(ws, joined); fok {
					return idx
				}
			}
		}
		b0, b1: [512]u8
		cands: [2]string
		ncands := build_ws_pkg_cands(raw_import, b0[:], b1[:], &cands)
		if ncands > 0 {
			if idx, ok := lookup_ws_rel_in_ancestors(ws, importer_path, cands[:ncands]); ok {
				return idx
			}
		}
	}
	if idx, ok := find_workspace_module(ws, raw_import); ok {
		return idx
	}
	return INVALID_WORKSPACE_MOD
}

@(private = "file")
module_imports_changed :: proc(ws: ^Workspace, mod_idx: u32, scratch: mem.Allocator) -> bool {
	m := &ws.modules[mod_idx]
	if !m.has_valid_slab {
		return true
	}
	scanned: sema.Dyn_Buf(string)
	sema.buf_init(&scanned, 256)
	defer sema.buf_destroy(&scanned, scratch)
	scan_source_imports(m.source, &scanned, scratch)
	if int(scanned.count) != len(m.slab.import_paths) {
		return true
	}
	for raw, i in sema.buf_slice(&scanned) {
		if raw != m.slab.import_paths[i] {
			return true
		}
	}
	return false
}

@(private = "file")
rebuild_workspace_graph :: proc(ws: ^Workspace, scratch: mem.Allocator) -> bool {
	n := ws.module_count
	base.virtual_arena_reset(&ws.graph_arena)
	g_alloc := base.virtual_arena_allocator(&ws.graph_arena)
	scanned: sema.Dyn_Buf(string)
	sema.buf_init(&scanned, 256)
	defer sema.buf_destroy(&scanned, scratch)
	all_deps: sema.Dyn_Buf(Workspace_Dep_Edge)
	sema.buf_init(&all_deps, MAX_WORKSPACE_MODULES * 8)
	defer sema.buf_destroy(&all_deps, scratch)
	rev_counts, ok_rc := inc_alloc_zero_slice(scratch, u32, n)
	defer inc_free_slice(scratch, rev_counts)
	if !ok_rc {
		return false
	}
	for i := u32(0); i < n; i += 1 {
		m := &ws.modules[i]
		m.dep_start = all_deps.count
		m.dep_len = 0
		if !m.source_dirty && m.has_valid_slab {
			for raw in m.slab.import_paths {
				tgt := resolve_import_target(ws, m.path, raw)
				c_raw, ok_r := inc_clone_str(g_alloc, raw)
				if !ok_r {
					return false
				}
				_, _ = sema.buf_push(&all_deps, scratch, Workspace_Dep_Edge{
					target_idx = tgt, raw_path = c_raw,
				})
				if tgt != INVALID_WORKSPACE_MOD && tgt != i {
					rev_counts[tgt] += 1
				}
			}
		} else {
			scan_source_imports(m.source, &scanned, scratch)
			for raw in sema.buf_slice(&scanned) {
				tgt := resolve_import_target(ws, m.path, raw)
				c_raw, ok_r := inc_clone_str(g_alloc, raw)
				if !ok_r {
					return false
				}
				_, _ = sema.buf_push(&all_deps, scratch, Workspace_Dep_Edge{
					target_idx = tgt, raw_path = c_raw,
				})
				if tgt != INVALID_WORKSPACE_MOD && tgt != i {
					rev_counts[tgt] += 1
				}
			}
		}
		m.dep_len = all_deps.count - m.dep_start
	}
	return finish_workspace_graph(ws, sema.buf_slice(&all_deps), rev_counts, g_alloc, scratch)
}

@(private = "file")
finish_workspace_graph :: proc(
	ws: ^Workspace,
	all_deps: []Workspace_Dep_Edge,
	rev_counts: []u32,
	g_alloc: mem.Allocator,
	scratch: mem.Allocator,
) -> bool {
	n := ws.module_count
	dep_out, ok_d := inc_alloc_zero_slice(g_alloc, Workspace_Dep_Edge, u32(len(all_deps)))
	if !ok_d {
		return false
	}
	if len(all_deps) > 0 {
		copy(dep_out, all_deps)
	}
	ws.dep_edges = dep_out
	rev_total: u32 = 0
	for i := u32(0); i < n; i += 1 {
		ws.modules[i].rev_dep_start = rev_total
		ws.modules[i].rev_dep_len = rev_counts[i]
		next_tot, ok_a := base.checked_add_u32(rev_total, rev_counts[i])
		if !ok_a {
			return false
		}
		rev_total = next_tot
	}
	rev_out, ok_r := inc_alloc_zero_slice(g_alloc, u32, rev_total)
	if !ok_r {
		return false
	}
	cursors, ok_c := inc_alloc_zero_slice(scratch, u32, n)
	defer inc_free_slice(scratch, cursors)
	if !ok_c {
		return false
	}
	for i := u32(0); i < n; i += 1 {
		cursors[i] = ws.modules[i].rev_dep_start
	}
	for i := u32(0); i < n; i += 1 {
		m := ws.modules[i]
		for e in ws.dep_edges[m.dep_start:m.dep_start + m.dep_len] {
			if e.target_idx != INVALID_WORKSPACE_MOD && e.target_idx != i {
				rev_out[cursors[e.target_idx]] = i
				cursors[e.target_idx] += 1
			}
		}
	}
	ws.rev_dep_edges = rev_out
	base.virtual_arena_decommit_unused(&ws.graph_arena)
	ws.graph_dirty = false
	return true
}

@(private = "file")
compute_deps_sig_hash :: proc(ws: ^Workspace, mod_idx: u32) -> u64 {
	m := ws.modules[mod_idx]
	if m.dep_len == 0 {
		return 0
	}
	edges := ws.dep_edges[m.dep_start:m.dep_start + m.dep_len]
	buf: [1024]u8
	pos := 0
	acc: u64 = 0x9e37_79b9_7f4a_7c15
	for e in edges {
		has_valid := u8(0)
		dep_hash := u64(0)
		if e.target_idx != INVALID_WORKSPACE_MOD && e.target_idx < ws.module_count {
			dep := ws.modules[e.target_idx]
			if dep.has_valid_slab {
				has_valid = 1
				dep_hash = dep.export_sig_hash
			}
		}
		need := 1 + 8 + len(e.raw_path) + 1
		if pos + need > len(buf) {
			if pos > 0 {
				acc = xxhash.XXH3_64(buf[:pos], acc)
				pos = 0
			}
		}
		if need <= len(buf) {
			buf[pos] = has_valid
			pos += 1
			hb := transmute([8]u8)dep_hash
			copy(buf[pos:pos + 8], hb[:])
			pos += 8
			copy(buf[pos:pos + len(e.raw_path)], e.raw_path)
			pos += len(e.raw_path)
			buf[pos] = 0
			pos += 1
		} else if len(e.raw_path) > 0 {
			acc = xxhash.XXH3_64(transmute([]u8)e.raw_path, acc ~ dep_hash)
		}
	}
	if pos > 0 {
		acc = xxhash.XXH3_64(buf[:pos], acc)
	}
	return acc
}

@(private = "file")
topo_sort_workspace :: proc(
	ws: ^Workspace,
	topo_out: []u32,
	in_cycle: []bool,
	scratch: mem.Allocator,
) -> (u32, bool) {
	n := ws.module_count
	indeg, ok0 := inc_alloc_zero_slice(scratch, u32, n)
	ready, ok1 := inc_alloc_zero_slice(scratch, u32, n)
	defer inc_free_slice(scratch, indeg)
	defer inc_free_slice(scratch, ready)
	if !(ok0 && ok1) {
		return 0, false
	}
	for i := u32(0); i < n; i += 1 {
		m := ws.modules[i]
		for e in ws.dep_edges[m.dep_start:m.dep_start + m.dep_len] {
			if e.target_idx != INVALID_WORKSPACE_MOD && e.target_idx != i {
				indeg[i] += 1
			}
		}
	}
	r_len: u32 = 0
	for i := u32(0); i < n; i += 1 {
		if indeg[i] == 0 {
			ready[r_len] = i
			r_len += 1
		}
	}
	topo_n: u32 = 0
	for r_len > 0 {
		best_pos: u32 = 0
		for k := u32(1); k < r_len; k += 1 {
			if ws.modules[ready[k]].path < ws.modules[ready[best_pos]].path {
				best_pos = k
			}
		}
		cur := ready[best_pos]
		ready[best_pos] = ready[r_len - 1]
		r_len -= 1
		topo_out[topo_n] = cur
		topo_n += 1
		m := ws.modules[cur]
		for dep_of in ws.rev_dep_edges[m.rev_dep_start:m.rev_dep_start + m.rev_dep_len] {
			assert(indeg[dep_of] > 0)
			indeg[dep_of] -= 1
			if indeg[dep_of] == 0 {
				ready[r_len] = dep_of
				r_len += 1
			}
		}
	}
	for i := u32(0); i < n; i += 1 {
		in_cycle[i] = indeg[i] > 0
	}
	return topo_n, true
}

@(private = "file")
normalize_exported_lin :: proc(src_tp: ^sema.Type_Pool, raw_lin: sema.Lin_Id) -> sema.Lin_Id {
	if u32(raw_lin) >= src_tp.lins.count {
		return sema.LIN_OPEN
	}
	root := sema.resolve_lin_root(src_tp, raw_lin)
	if u32(root) >= src_tp.lins.count {
		return sema.LIN_OPEN
	}
	switch src_tp.lins.items[u32(root)].kind {
	case .One:
		return sema.LIN_ONE
	case .Multi:
		return sema.LIN_MULTI
	case .Open, .Var, .Link, .Gen, .Rigid:
		return sema.LIN_OPEN
	}
	unreachable()
}

@(private = "file")
clone_export_field_range :: proc(
	dst: ^sema.Sema,
	src: ^sema.Sema,
	start: u32,
	count: u16,
	type_map: []sema.Type_Def_Id,
) -> (u32, bool) {
	dst_start := dst.field_defs.count
	for f := u32(0); f < u32(count); f += 1 {
		sf := src.field_defs.items[start + f]
		nf := sf
		nf.default_node = base.INVALID_NODE
		nf.type_id = sema.clone_type_from_sema(dst, src, sf.type_id, type_map)
		fa_start, fa_ok := sema.clone_attr_metas(dst, src, sf.attrs_start, sf.attrs_len)
		if !fa_ok {
			return 0, false
		}
		nf.attrs_start = fa_start
		nf.attrs_len = sf.attrs_len
		if _, ok := sema.buf_push(&dst.field_defs, dst.comp_alloc, nf); !ok {
			return 0, false
		}
	}
	return dst_start, true
}

@(private = "file")
clone_export_sema_types :: proc(
	dst: ^sema.Sema,
	src: ^sema.Sema,
	type_map: []sema.Type_Def_Id,
) -> bool {
	c := dst.comp_alloc
	_, ok_t0 := sema.buf_push(&dst.type_defs, c, sema.Type_Def{})
	_, ok_c0 := sema.buf_push(&dst.ctor_defs, c, sema.Ctor_Def{})
	if !(ok_t0 && ok_c0) {
		return false
	}
	for i := u32(1); i < src.type_defs.count; i += 1 {
		st := src.type_defs.items[i]
		idx, ok := sema.buf_push(&dst.type_defs, c, sema.Type_Def{
			id = sema.Type_Def_Id(i), name = st.name, kind = st.kind, span = st.span,
			origin_module = st.origin_module, is_exported = st.is_exported,
			is_imported = st.is_imported, is_builtin = st.is_builtin,
			is_single_ctor_rec = st.is_single_ctor_rec, has_mut_fields = st.has_mut_fields,
			is_affine = st.is_affine,
			tparams_len = st.tparams_len, extern_ts_name = st.extern_ts_name,
		})
		if !ok {
			return false
		}
		type_map[i] = sema.Type_Def_Id(idx)
	}
	for i := u32(1); i < src.type_defs.count; i += 1 {
		st := src.type_defs.items[i]
		dt := &dst.type_defs.items[i]
		if st.super_type != sema.INVALID_TYPE_DEF && int(u32(st.super_type)) < len(type_map) {
			dt.super_type = type_map[u32(st.super_type)]
		}
		dt.underlying_type = sema.clone_type_from_sema(dst, src, st.underlying_type, type_map)
		ta_start, ta_ok := sema.clone_attr_metas(dst, src, st.attrs_start, st.attrs_len)
		if !ta_ok {
			return false
		}
		dt.attrs_start = ta_start
		dt.attrs_len = st.attrs_len
		fstart, fok := clone_export_field_range(dst, src, st.fields_start, st.fields_len, type_map)
		if !fok {
			return false
		}
		dt.fields_start = fstart
		dt.fields_len = st.fields_len
		dt.ctors_start = dst.ctor_defs.count
		for ci := u32(0); ci < u32(st.ctors_len); ci += 1 {
			sc := src.ctor_defs.items[st.ctors_start + ci]
			cf_start, cf_ok := clone_export_field_range(
				dst, src, sc.fields_start, sc.fields_len, type_map,
			)
			if !cf_ok {
				return false
			}
			c_idx, ok := sema.buf_push(&dst.ctor_defs, c, sema.Ctor_Def{
				owner_type = sema.Type_Def_Id(i), name = sc.name, tag = sc.tag,
				fields_start = cf_start, fields_len = sc.fields_len,
				has_named_fields = sc.has_named_fields, span = sc.span,
			})
			if !ok {
				return false
			}
			dst.ctor_defs.items[c_idx].id = sema.Ctor_Def_Id(c_idx)
		}
		dt.ctors_len = st.ctors_len
	}
	return true
}

@(private = "file")
clone_export_sema_abils :: proc(
	dst: ^sema.Sema,
	src: ^sema.Sema,
	type_map: []sema.Type_Def_Id,
) -> bool {
	c := dst.comp_alloc
	if _, ok := sema.buf_push(&dst.abil_defs, c, sema.Abil_Def{}); !ok {
		return false
	}
	for i := u32(1); i < src.abil_defs.count; i += 1 {
		sa := src.abil_defs.items[i]
		if !sa.is_exported || sa.is_builtin || sa.is_imported {
			continue
		}
		m_start := dst.abil_methods.count
		for m := u32(0); m < u32(sa.methods_len); m += 1 {
			sm := src.abil_methods.items[sa.methods_start + m]
			ps_start := dst.abil_method_ps.count
			for p := u32(0); p < u32(sm.params_len); p += 1 {
				pt := sema.clone_type_from_sema(
					dst, src, src.abil_method_ps.items[sm.params_start + p], type_map,
				)
				if _, ok := sema.buf_push(&dst.abil_method_ps, c, pt); !ok {
					return false
				}
			}
			rt := sema.clone_type_from_sema(dst, src, sm.ret_type, type_map)
			if _, ok := sema.buf_push(&dst.abil_methods, c, sema.Abil_Method_Def{
				name = sm.name, params_start = ps_start, params_len = sm.params_len, ret_type = rt,
			}); !ok {
				return false
			}
		}
		a_idx, ok := sema.buf_push(&dst.abil_defs, c, sema.Abil_Def{
			name = sa.name, origin_module = sa.origin_module, is_exported = true,
			methods_start = m_start, methods_len = sa.methods_len,
		})
		if !ok {
			return false
		}
		dst.abil_defs.items[a_idx].id = sema.Abil_Def_Id(a_idx)
	}
	return true
}

@(private = "file")
mark_export_super_ancestors :: proc(src: ^sema.Sema, scratch: mem.Allocator) -> []bool {
	used, ok := inc_alloc_zero_slice(scratch, bool, src.type_defs.count)
	if !ok {
		return nil
	}
	for i := u32(1); i < src.type_defs.count; i += 1 {
		st := src.type_defs.items[i]
		if (!st.is_exported || st.is_imported) &&
		   !(st.is_builtin && st.super_type != sema.INVALID_TYPE_DEF) {
			continue
		}
		cur := st.super_type
		for step := u32(0); step < 32 && cur != sema.INVALID_TYPE_DEF; step += 1 {
			if u32(cur) >= src.type_defs.count || used[u32(cur)] {
				break
			}
			used[u32(cur)] = true
			cur = src.type_defs.items[u32(cur)].super_type
		}
	}
	return used
}

@(private = "file")
clone_export_sema_decls :: proc(
	dst: ^sema.Sema,
	src: ^sema.Sema,
	type_map: []sema.Type_Def_Id,
) -> bool {
	if !clone_export_sema_abils(dst, src, type_map) {
		return false
	}
	c := dst.comp_alloc
	_, ok_f0 := sema.buf_push(&dst.fn_defs, c, sema.Fn_Def{})
	_, ok_b0 := sema.buf_push(&dst.bind_defs, c, sema.Bind_Def{})
	if !(ok_f0 && ok_b0) {
		return false
	}
	anc_used := mark_export_super_ancestors(src, dst.scratch_alloc)
	defer inc_free_slice(dst.scratch_alloc, anc_used)
	for i := u32(1); i < src.fn_defs.count; i += 1 {
		sf := src.fn_defs.items[i]
		is_direct := sf.is_exported && !sf.is_imported
		is_anc := int(u32(sf.recv_type_def)) < len(anc_used) && anc_used[u32(sf.recv_type_def)]
		is_trans_ext := sf.is_imported && sf.is_method && (.Extern in sf.attrs) && is_anc
		if !is_direct && !is_trans_ext {
			continue
		}
		cty := sema.clone_type_from_sema(dst, src, sf.fn_type, type_map)
		throws_ty := sema.clone_type_from_sema(dst, src, sf.throws_sema_ty, type_map)
		rdef := sema.INVALID_TYPE_DEF
		if u32(sf.recv_type_def) < src.type_defs.count {
			rdef = type_map[u32(sf.recv_type_def)]
		}
		f_idx, ok := sema.buf_push(&dst.fn_defs, c, sema.Fn_Def{
			name = sf.name, recv_type_name = sf.recv_type_name, recv_type_def = rdef,
			origin_module = sf.origin_module, is_exported = is_direct, is_imported = sf.is_imported,
			is_method = sf.is_method, is_static_fn = sf.is_static_fn,
			is_synth_default = sf.is_synth_default, attrs = sf.attrs, ext_meta = sf.ext_meta,
			throws_sema_ty = throws_ty, throws_ctor_tag = sf.throws_ctor_tag, fn_type = cty,
			params_len = sf.params_len,
		})
		if !ok {
			return false
		}
		dst.fn_defs.items[f_idx].id = sema.Fn_Def_Id(f_idx)
		if sf.is_method && rdef != sema.INVALID_TYPE_DEF &&
		   sf.recv_type_def != sema.INVALID_TYPE_DEF &&
		   src.type_defs.items[u32(sf.recv_type_def)].close_fn == sf.id {
			dst.type_defs.items[u32(rdef)].close_fn = sema.Fn_Def_Id(f_idx)
		}
	}
	for i := u32(1); i < src.bind_defs.count; i += 1 {
		sb := src.bind_defs.items[i]
		if !sb.is_exported || sb.is_imported {
			continue
		}
		bty := sema.clone_type_from_sema(dst, src, sb.type_id, type_map)
		b_idx, ok := sema.buf_push(&dst.bind_defs, c, sema.Bind_Def{
			name = sb.name, owner_type = sb.owner_type, origin_module = sb.origin_module,
			is_exported = true, type_id = bty,
		})
		if !ok {
			return false
		}
		dst.bind_defs.items[b_idx].id = sema.Bind_Def_Id(b_idx)
	}
	return true
}

@(private = "file")
build_export_sema_in_slab :: proc(
	slab: ^Module_Workspace_Slab,
	src: ^sema.Sema,
	interner: ^base.String_Interner,
	scratch: mem.Allocator,
) -> bool {
	slab_alloc := base.virtual_arena_allocator(&slab.arena)
	dst := &slab.export_sema
	dst^ = sema.Sema{
		interner      = interner,
		comp_alloc    = slab_alloc,
		scratch_alloc = scratch,
		module_id     = src.module_id,
		module_name   = src.module_name,
	}
	if !sema.type_pool_init(&dst.tp, slab_alloc, interner, nil) {
		return false
	}
	sema.buf_init(&dst.type_defs)
	sema.buf_init(&dst.field_defs)
	sema.buf_init(&dst.attr_metas)
	sema.buf_init(&dst.ctor_defs)
	sema.buf_init(&dst.abil_defs)
	sema.buf_init(&dst.abil_methods)
	sema.buf_init(&dst.abil_method_ps)
	sema.buf_init(&dst.eff_defs)
	sema.buf_init(&dst.fn_defs)
	sema.buf_init(&dst.bind_defs)
	_, ok_e0 := sema.buf_push(&dst.eff_defs, slab_alloc, sema.Eff_Def{})
	if !ok_e0 {
		return false
	}
	for i := u32(1); i < src.eff_defs.count; i += 1 {
		se := src.eff_defs.items[i]
		if _, ok := sema.buf_push(&dst.eff_defs, slab_alloc, sema.Eff_Def{
			id = sema.Eff_Def_Id(i), name = se.name, origin_module = se.origin_module,
			is_exported = se.is_exported, is_imported = se.is_imported, is_builtin = se.is_builtin,
		}); !ok {
			return false
		}
	}
	type_map, ok_tm := inc_alloc_zero_slice(scratch, sema.Type_Def_Id, src.type_defs.count)
	defer inc_free_slice(scratch, type_map)
	if !ok_tm {
		return false
	}
	if !clone_export_sema_types(dst, src, type_map) || !clone_export_sema_decls(dst, src, type_map) {
		return false
	}
	for i := u32(0); i < dst.tp.row_entries.count; i += 1 {
		dst.tp.row_entries.items[i].lin = normalize_exported_lin(
			&src.tp, dst.tp.row_entries.items[i].lin,
		)
	}
	for i := u32(0); i < dst.tp.row_descs.count; i += 1 {
		dst.tp.row_descs.items[i].tail_lin = normalize_exported_lin(
			&src.tp, dst.tp.row_descs.items[i].tail_lin,
		)
	}
	dst.comp_alloc = {}
	dst.tp.alloc = {}
	dst.scratch_alloc = {}
	slab.has_export_sema = true
	return true
}

@(private = "file")
store_module_diags :: proc(m: ^Workspace_Module, src_diags: ^base.Diag_List) {
	if src_diags == nil || src_diags.count == 0 {
		if m.has_diag_arena {
			base.virtual_arena_reset(&m.diag_arena)
			base.virtual_arena_decommit_unused(&m.diag_arena)
		}
		m.diags = {}
		m.has_diags = false
		return
	}
	if !m.has_diag_arena {
		if base.virtual_arena_init(&m.diag_arena, DIAG_ARENA_RESERVE_BYTES) != nil {
			return
		}
		m.has_diag_arena = true
	}
	base.virtual_arena_reset(&m.diag_arena)
	d_alloc := base.virtual_arena_allocator(&m.diag_arena)
	base.diag_list_init(&m.diags, d_alloc)
	for dg in base.get_diagnostics(src_diags) {
		msg, _ := inc_clone_str(d_alloc, dg.message)
		_ = base.push_diag(&m.diags, base.Diagnostic{
			code     = dg.code,
			severity = dg.severity,
			span     = dg.span,
			message  = msg,
		})
	}
	m.diags.allocator = {}
	base.virtual_arena_decommit_unused(&m.diag_arena)
	m.has_diags = true
}

@(private = "file")
record_cycle_diag :: proc(m: ^Workspace_Module) {
	if !m.has_diag_arena {
		if base.virtual_arena_init(&m.diag_arena, DIAG_ARENA_RESERVE_BYTES) != nil {
			return
		}
		m.has_diag_arena = true
	}
	base.virtual_arena_reset(&m.diag_arena)
	d_alloc := base.virtual_arena_allocator(&m.diag_arena)
	base.diag_list_init(&m.diags, d_alloc)
	_ = base.push_diag(&m.diags, base.Diagnostic{
		code     = .E0020_Invalid_Import_Declaration,
		severity = .Error,
		message  = "import cycle detected in workspace",
	})
	m.diags.allocator = {}
	base.virtual_arena_decommit_unused(&m.diag_arena)
	m.has_diags = true
	m.last_check_failed = true
}

@(private = "file")
populate_slab_exports_and_hashes :: proc(
	slab: ^Module_Workspace_Slab,
	s: ^sema.Sema,
	comp_alloc: mem.Allocator,
	scratch: mem.Allocator,
) -> bool {
	slab_alloc := base.virtual_arena_allocator(&slab.arena)
	snaps, ok_sn := extract_sema_export_snaps(s, comp_alloc, scratch)
	if !ok_sn {
		return false
	}
	n, ok_n := base.int_to_u32(len(snaps))
	if !ok_n {
		return false
	}
	entries, ok_e := inc_alloc_zero_slice(slab_alloc, Decl_Sig_Entry, n)
	if !ok_e {
		return false
	}
	sig_bb, tpl_bb: base.Byte_Builder
	base.builder_init(&sig_bb, scratch)
	base.builder_init(&tpl_bb, scratch)
	defer base.builder_destroy(&sig_bb)
	defer base.builder_destroy(&tpl_bb)
	for sn, i in snaps {
		nm, ok0 := inc_clone_str(slab_alloc, sn.entry.name)
		st, ok1 := inc_clone_str(slab_alloc, sn.entry.sig_text)
		ef, ok2 := inc_clone_str(slab_alloc, sn.entry.effect_summary)
		er, ok3 := inc_clone_str(slab_alloc, sn.entry.error_summary)
		if !(ok0 && ok1 && ok2 && ok3) {
			return false
		}
		entries[i] = Decl_Sig_Entry{
			name           = nm,
			sig_text       = st,
			sig_hash       = sn.entry.sig_hash,
			template_hash  = sn.entry.template_hash,
			is_exported    = true,
			effect_summary = ef,
			error_summary  = er,
		}
		_ = base.push_string(&sig_bb, nm)
		_ = base.push_byte(&sig_bb, 0)
		sh := transmute([8]u8)sn.entry.sig_hash
		th := transmute([8]u8)sn.entry.template_hash
		_ = base.push_bytes(&sig_bb, sh[:])
		_ = base.push_bytes(&sig_bb, th[:])
		if sn.entry.template_hash != 0 {
			_ = base.push_string(&tpl_bb, nm)
			_ = base.push_bytes(&tpl_bb, th[:])
		}
	}
	slab.exports = entries
	slab.export_sig_hash = xxhash.XXH3_64(base.get_bytes(&sig_bb)) if sig_bb.len_bytes > 0 else 0
	slab.export_tpl_hash = xxhash.XXH3_64(base.get_bytes(&tpl_bb)) if tpl_bb.len_bytes > 0 else 0
	return true
}

@(private = "file")
populate_slab_imports :: proc(
	slab: ^Module_Workspace_Slab,
	ast_mod: ^ast.Ast_Module,
	source: string,
) -> bool {
	if ast_mod.root == base.INVALID_NODE {
		return true
	}
	rd := ast.ast_get_data(ast_mod, ast_mod.root)
	items := ast.ast_get_extra_slice(ast_mod, rd.a, rd.b)
	cnt: u32 = 0
	for raw in items {
		if ast.ast_get_kind(ast_mod, base.Node_Id(raw)) == .Import_Decl {
			cnt += 1
		}
	}
	if cnt == 0 {
		return true
	}
	slab_alloc := base.virtual_arena_allocator(&slab.arena)
	paths, ok := inc_alloc_zero_slice(slab_alloc, string, cnt)
	if !ok {
		return false
	}
	pos: u32 = 0
	for raw in items {
		nid := base.Node_Id(raw)
		if ast.ast_get_kind(ast_mod, nid) != .Import_Decl {
			continue
		}
		str_node := base.Node_Id(ast.ast_get_data(ast_mod, nid).b)
		if str_node == base.INVALID_NODE || ast.ast_get_kind(ast_mod, str_node) != .Lit_String {
			continue
		}
		sd := ast.ast_get_data(ast_mod, str_node)
		sf := ast.ast_get_flags(ast_mod, str_node)
		raw_txt := ""
		if .In_Str_Arena in sf {
			raw_txt = ast.ast_get_str(ast_mod, base.make_byte_span(sd.a, sd.b))
		} else if int(sd.b) <= len(source) && sd.a <= sd.b {
			raw_txt = source[sd.a:sd.b]
		}
		if len(raw_txt) == 0 {
			continue
		}
		cloned, cok := inc_clone_str(slab_alloc, raw_txt)
		if !cok {
			return false
		}
		paths[pos] = cloned
		pos += 1
	}
	slab.import_paths = paths[:pos]
	return true
}

@(private = "file")
copy_bytes_into_slab :: proc(slab: ^Module_Workspace_Slab, data: []u8) -> ([]u8, bool) {
	if len(data) == 0 {
		return nil, true
	}
	n, ok_n := base.int_to_u32(len(data))
	if !ok_n {
		return nil, false
	}
	slab_alloc := base.virtual_arena_allocator(&slab.arena)
	dst, ok := inc_alloc_zero_slice(slab_alloc, u8, n)
	if !ok {
		return nil, false
	}
	copy(dst, data)
	return dst, true
}

@(private = "file")
lower_and_emit_into_slab :: proc(
	ws: ^Workspace,
	m: ^Workspace_Module,
	s: ^sema.Sema,
	slab: ^Module_Workspace_Slab,
	comp_alloc: mem.Allocator,
	pass_scratch: mem.Allocator,
	counters: ^base.Work_Counters,
) -> bool {
	cb: core_ir.Core_Builder
	if !core_ir.builder_init(
		&cb, comp_alloc, &ws.interner, m.module_id, m.module_name, counters,
	) {
		return false
	}
	base.virtual_arena_reset(&ws.pass_scratch_arena)
	core_mod, vres, ok_l := sema.lower_to_core_ir(s, &cb, pass_scratch)
	if !ok_l || !vres.ok {
		return false
	}
	base.virtual_arena_reset(&ws.pass_scratch_arena)
	_ = prune_unreachable_core(&core_mod, pass_scratch)
	base.virtual_arena_reset(&ws.pass_scratch_arena)
	js_bb, map_bb, dts_bb: base.Byte_Builder
	base.builder_init(&js_bb, comp_alloc)
	base.builder_init(&map_bb, comp_alloc)
	base.builder_init(&dts_bb, comp_alloc)
	opts := js_backend.Emit_Options{
		source_name     = m.path,
		js_file_name    = m.path,
		emit_source_map = ws.emit_source_map,
		emit_dts        = ws.emit_dts,
	}
	em_res := js_backend.emit_js_module_ex(
		&core_mod, m.source, opts, &js_bb, &map_bb, &dts_bb, counters, pass_scratch,
	)
	if !em_res.ok {
		return false
	}
	ok0, ok1, ok2: bool
	slab.js_bytes, ok0 = copy_bytes_into_slab(slab, base.get_bytes(&js_bb))
	if ws.emit_source_map {
		slab.map_bytes, ok1 = copy_bytes_into_slab(slab, base.get_bytes(&map_bb))
	} else {
		ok1 = true
	}
	if ws.emit_dts {
		slab.dts_bytes, ok2 = copy_bytes_into_slab(slab, base.get_bytes(&dts_bb))
	} else {
		ok2 = true
	}
	return ok0 && ok1 && ok2
}

@(private = "file")
build_sema_imports_for_module :: proc(
	ws: ^Workspace,
	mod_idx: u32,
	comp_alloc: mem.Allocator,
) -> ([]sema.Imported_Module, bool) {
	m := ws.modules[mod_idx]
	if m.dep_len == 0 {
		return nil, true
	}
	edges := ws.dep_edges[m.dep_start:m.dep_start + m.dep_len]
	imps, ok := inc_alloc_zero_slice(comp_alloc, sema.Imported_Module, m.dep_len)
	if !ok {
		return nil, false
	}
	pos: u32 = 0
	for e in edges {
		if e.target_idx == INVALID_WORKSPACE_MOD || e.target_idx >= ws.module_count {
			continue
		}
		dep := &ws.modules[e.target_idx]
		if !dep.has_valid_slab || !dep.slab.has_export_sema {
			continue
		}
		imps[pos] = sema.Imported_Module{
			path      = e.raw_path,
			module_id = dep.module_id,
			sema_ctx  = &dep.slab.export_sema,
		}
		pos += 1
	}
	return imps[:pos], true
}

@(private = "file")
run_module_frontend_and_emit :: proc(
	ws: ^Workspace,
	mod_idx: u32,
	cand: ^Module_Workspace_Slab,
	diags: ^base.Diag_List,
	comp: mem.Allocator,
	pass_scratch: mem.Allocator,
	counters: ^base.Work_Counters,
) -> bool {
	m := &ws.modules[mod_idx]
	ast_mod: ast.Ast_Module
	src_len, ok_l := base.int_to_u32(len(m.source))
	if !ok_l || ast.ast_module_init(&ast_mod, src_len, false, false) != nil {
		return false
	}
	defer ast.ast_module_destroy(&ast_mod)
	local_intr: lexer.Local_Interner
	lexer.local_interner_init(&local_intr, comp)
	str_buf: base.Byte_Builder
	base.builder_init(&str_buf, comp)
	parse_ok := parser.parse_module(
		m.source, &ast_mod, &local_intr, &str_buf, diags, counters, pass_scratch, false,
	)
	base.virtual_arena_reset(&ws.pass_scratch_arena)
	if !parse_ok {
		return false
	}
	imps, ok_imp := build_sema_imports_for_module(ws, mod_idx, comp)
	if !ok_imp {
		return false
	}
	s: sema.Sema
	mod_name_str := base.get_interned_string(&ws.interner, m.module_name)
	if !sema.sema_init(
		&s, &ast_mod, m.source, &local_intr, &ws.interner, diags, counters,
		comp, pass_scratch, m.module_id, mod_name_str, imps,
	) {
		return false
	}
	if !sema.check_module(&s, false) {
		return false
	}
	ok_slab := populate_slab_exports_and_hashes(cand, &s, comp, pass_scratch)
	ok_slab = ok_slab && populate_slab_imports(cand, &ast_mod, m.source)
	ok_slab = ok_slab && build_export_sema_in_slab(cand, &s, &ws.interner, pass_scratch)
	if !ws.emit_js && !ws.emit_source_map && !ws.emit_dts {
		return ok_slab
	}
	return ok_slab && lower_and_emit_into_slab(ws, m, &s, cand, comp, pass_scratch, counters)
}

@(private = "file")
compile_module_atomic :: proc(
	ws: ^Workspace,
	mod_idx: u32,
	deps_hash: u64,
	counters: ^base.Work_Counters,
) -> bool {
	m := &ws.modules[mod_idx]
	base.virtual_arena_reset(&ws.compilation_arena)
	base.virtual_arena_reset(&ws.pass_scratch_arena)
	defer {
		base.virtual_arena_reset(&ws.pass_scratch_arena)
		base.virtual_arena_reset(&ws.compilation_arena)
		if ws.pass_scratch_arena.committed_bytes > 4 * 1024 * 1024 {
			base.virtual_arena_decommit_unused(&ws.pass_scratch_arena)
		}
		if ws.compilation_arena.committed_bytes > 4 * 1024 * 1024 {
			base.virtual_arena_decommit_unused(&ws.compilation_arena)
		}
	}
	comp := base.virtual_arena_allocator(&ws.compilation_arena)
	pass_scratch := base.virtual_arena_allocator(&ws.pass_scratch_arena)
	cand, ok_cand := module_slab_create(ws.workspace_alloc)
	if !ok_cand {
		m.last_check_failed = true
		return false
	}
	committed := false
	defer if !committed {
		module_slab_destroy(ws.workspace_alloc, cand)
	}
	diags: base.Diag_List
	base.diag_list_init(&diags, comp)
	if !run_module_frontend_and_emit(ws, mod_idx, cand, &diags, comp, pass_scratch, counters) {
		store_module_diags(m, &diags)
		m.last_check_failed = true
		m.last_checked_gen = ws.check_gen
		return false
	}
	base.virtual_arena_decommit_unused(&cand.arena)
	old_slab := m.slab
	m.slab = cand
	committed = true
	module_slab_destroy(ws.workspace_alloc, old_slab)
	m.has_valid_slab = true
	m.export_sig_hash = cand.export_sig_hash
	m.cache_key = Module_Cache_Key{content_hash = m.content_hash, deps_sig_hash = deps_hash}
	m.source_dirty = false
	m.last_check_failed = false
	m.last_checked_gen = ws.check_gen
	store_module_diags(m, &diags)
	return true
}

@(private = "file")
workspace_all_up_to_date :: proc(ws: ^Workspace) -> bool {
	if ws.graph_dirty {
		return false
	}
	for i := u32(0); i < ws.module_count; i += 1 {
		m := ws.modules[i]
		if !m.has_valid_slab || m.source_dirty || m.last_check_failed {
			return false
		}
		if m.cache_key.content_hash != m.content_hash {
			return false
		}
		if m.cache_key.deps_sig_hash != compute_deps_sig_hash(ws, i) {
			return false
		}
	}
	return true
}

workspace_check_all :: proc(
	ws: ^Workspace,
	scratch_alloc: mem.Allocator,
) -> (ok: bool, counters: base.Work_Counters) {
	assert(ws != nil && ws.initialized)
	assert(scratch_alloc.procedure != nil)
	ws.check_gen += 1
	if ws.module_count == 0 || workspace_all_up_to_date(ws) {
		ws.last_counters = {}
		return true, {}
	}
	if !ws.graph_dirty {
		for i := u32(0); i < ws.module_count; i += 1 {
			if ws.modules[i].source_dirty && module_imports_changed(ws, i, scratch_alloc) {
				ws.graph_dirty = true
				break
			}
		}
	}
	if ws.graph_dirty {
		if !rebuild_workspace_graph(ws, scratch_alloc) {
			ws.last_counters = {}
			return false, {}
		}
	}
	n := ws.module_count
	topo, ok_t := inc_alloc_zero_slice(scratch_alloc, u32, n)
	in_cycle, ok_c := inc_alloc_zero_slice(scratch_alloc, bool, n)
	defer inc_free_slice(scratch_alloc, topo)
	defer inc_free_slice(scratch_alloc, in_cycle)
	if !(ok_t && ok_c) {
		ws.last_counters = {}
		return false, {}
	}
	topo_n, ok_s := topo_sort_workspace(ws, topo, in_cycle, scratch_alloc)
	if !ok_s {
		ws.last_counters = {}
		return false, {}
	}
	all_ok := true
	for i := u32(0); i < n; i += 1 {
		if in_cycle[i] {
			record_cycle_diag(&ws.modules[i])
			all_ok = false
		}
	}
	for ti := u32(0); ti < topo_n; ti += 1 {
		idx := topo[ti]
		m := &ws.modules[idx]
		deps_hash := compute_deps_sig_hash(ws, idx)
		needs_check := !m.has_valid_slab || m.last_check_failed || m.source_dirty ||
			m.cache_key.content_hash != m.content_hash ||
			m.cache_key.deps_sig_hash != deps_hash
		if !needs_check {
			continue
		}
		if !compile_module_atomic(ws, idx, deps_hash, &counters) {
			all_ok = false
		}
	}
	base.virtual_arena_reset(&ws.pass_scratch_arena)
	base.virtual_arena_reset(&ws.compilation_arena)
	base.virtual_arena_decommit_unused(&ws.pass_scratch_arena)
	base.virtual_arena_decommit_unused(&ws.compilation_arena)
	ws.last_counters = counters
	base.work_counters_add(&ws.total_counters, counters)
	return all_ok, counters
}
