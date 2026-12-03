package driver

import "core:mem"
import "core:os"
import "core:strings"
import "exp:ast"
import "exp:base"
import "exp:lexer"
import "exp:macro_host"
import "exp:parser"
import "exp:sema"

@(private = "package")
Macro_Catalog_Entry :: struct {
	alias:        string,
	name:         string,
	qual_name:    string,
	def:          sema.Macro_Def,
	decl_mod_dir: string,
	decl_mod_rel: string,
	wasm_abs:     string,
	wasm_rel:     string,
	mod_idx:      u32,
	has_loaded:   bool,
}

@(private = "file")
Macro_Edit :: struct {
	start:          u32,
	end:            u32,
	replacement:    string,
	call_span:      base.Byte_Span,
	hygiene:        macro_host.Hygiene_Mode,
	def_idents:     []string,
	call_idents:    []string,
	def_module_id:  base.Module_Id,
}

@(private = "file")
Macro_Append :: struct {
	source:        string,
	call_span:     base.Byte_Span,
	hygiene:       macro_host.Hygiene_Mode,
	def_idents:    []string,
	call_idents:   []string,
	def_module_id: base.Module_Id,
}

@(private = "file")
Macro_Run_State :: struct {
	sess:           ^Compile_Session,
	graph:          ^Module_Graph,
	mod_idx:        u32,
	mods:           []Loaded_Module,
	m:              ^Loaded_Module,
	opts:           Compile_Options,
	counters:       ^base.Work_Counters,
	catalog:        [dynamic]Macro_Catalog_Entry,
	target_cfg:     macro_host.Target_Config,
	target_cfg_h:   u64,
	expansions:     u32,
	emitted_nodes:  u32,
	next_exp_id:    u32,
	handled_keys:   [dynamic]u64,
	extra_imports:  [dynamic]string,
}

@(private = "file")
macro_sema_query_adapter :: proc(
	user_data: rawptr,
	req_bytes: []u8,
	out_buf: ^base.Byte_Builder,
) -> macro_host.Host_Reply_Status {
	s := (^sema.Sema)(user_data)
	return macro_host.Host_Reply_Status(sema.handle_macro_sema_query(s, req_bytes, out_buf))
}

@(private = "file")
locate_project_root_with_toml :: proc(start_abs: string, alloc: mem.Allocator) -> string {
	cur := os.dir(start_abs)
	if len(cur) == 0 {
		cur = "."
	}
	for step := 0; step < 12; step += 1 {
		cand := strings.concatenate({cur, "/exp.toml"}, alloc)
		lock := strings.concatenate({cur, "/exp.macros.lock"}, alloc)
		if os.exists(cand) || os.exists(lock) {
			return cur
		}
		parent := os.dir(cur)
		if len(parent) == 0 || parent == cur {
			break
		}
		cur = parent
	}
	return os.dir(start_abs)
}

@(private = "file")
merge_target_config :: proc(
	base_cfg: macro_host.Target_Config,
	opts: Compile_Options,
	alloc: mem.Allocator,
) -> macro_host.Target_Config {
	out := macro_host.Target_Config{
		backend = .C if opts.target == .C else .Js,
		profile = base_cfg.profile,
	}
	merged := make([dynamic]macro_host.Config_KV, alloc)
	for kv in base_cfg.cfg {
		append(&merged, kv)
	}
	if opts.emit_js && opts.target != .C {
		has_emit_js := false
		for &e in merged {
			if e.key == "emit_js" {
				e.val = "true"
				has_emit_js = true
				break
			}
		}
		if !has_emit_js {
			append(&merged, macro_host.Config_KV{key = "emit_js", val = "true"})
		}
	}
	for kv in opts.cfg_entries {
		found := false
		for &e in merged {
			if e.key == kv.key {
				e.val = kv.val
				found = true
				break
			}
		}
		if !found {
			append(&merged, kv)
		}
	}
	out.cfg = merged[:]
	return out
}

@(private = "file")
ensure_session_macro_host :: proc(
	sess: ^Compile_Session,
	m: ^Loaded_Module,
	opts: Compile_Options,
	counters: ^base.Work_Counters,
) -> macro_host.Target_Config {
	persist_alloc := sess.lifetimes.persistent
	comp := sess.lifetimes.compilation
	root := locate_project_root_with_toml(m.abs_path, comp)
	pol := macro_host.default_project_policy(root)
	toml_p := strings.concatenate({root, "/exp.toml"}, comp)
	if raw, err := os.read_entire_file(toml_p, comp); err == nil {
		macro_host.parse_exp_toml(&pol, string(raw), comp)
	}
	lock_p := strings.concatenate({root, "/exp.macros.lock"}, comp)
	if raw, err := os.read_entire_file(lock_p, comp); err == nil {
		macro_host.parse_macro_lock(&pol, string(raw), comp)
	}
	if opts.safe_mode {
		pol.safe_mode = true
	}
	if !sess.has_macro_host {
		macro_host.macro_host_init(
			&sess.macro_engine, pol, counters, persist_alloc, sess.lifetimes.pass_scratch,
		)
		macro_host.macro_cache_init(&sess.macro_cache, persist_alloc)
		sess.has_macro_host = true
	} else {
		sess.macro_engine.policy = pol
		sess.macro_engine.counters = counters
	}
	return merge_target_config(pol.target, opts, comp)
}

@(private = "file")
resolve_macro_wasm_path :: proc(
	decl_dir: string,
	pkg_path: string,
	alloc: mem.Allocator,
) -> string {
	if len(pkg_path) == 0 {
		return ""
	}
	if strings.has_suffix(pkg_path, ".wasm") {
		return strings.concatenate({decl_dir, "/", pkg_path}, alloc)
	}
	base_n := os.base(strings.trim_right(pkg_path, "/"))
	cand := strings.concatenate({decl_dir, "/", pkg_path, "/", base_n, ".wasm"}, alloc)
	if os.exists(cand) {
		return cand
	}
	return strings.concatenate({decl_dir, "/", pkg_path, ".wasm"}, alloc)
}

@(private = "file")
catalog_has_validate_macro :: proc(
	st: ^Macro_Run_State,
	wasm_abs: string,
	entry: base.Str_Id,
) -> bool {
	for ce in st.catalog {
		if ce.def.kind == .Validate_Module && ce.wasm_abs == wasm_abs &&
			ce.def.entry_name == entry {
			return true
		}
	}
	return false
}

@(private = "file")
Transitive_Queue_Item :: struct {
	idx:      u32,
	raw_path: string,
}

@(private = "file")
append_transitive_validate_macros :: proc(st: ^Macro_Run_State) {
	n := len(st.mods)
	if n == 0 {
		return
	}
	scratch := st.sess.lifetimes.pass_scratch
	comp := st.sess.lifetimes.compilation
	visited := make([]bool, n, scratch)
	queue := make([dynamic]Transitive_Queue_Item, 0, n, scratch)
	for e in st.m.imports {
		if e.target_idx != INVALID_MOD_IDX && int(e.target_idx) < n && !visited[e.target_idx] {
			visited[e.target_idx] = true
			append(&queue, Transitive_Queue_Item{idx = e.target_idx, raw_path = e.raw_path})
		}
	}
	head := 0
	for head < len(queue) {
		item := queue[head]
		head += 1
		dep := &st.mods[item.idx]
		if dep.has_sema && dep.sema_ctx.macro_defs.count > 1 {
			decl_dir := os.dir(dep.abs_path)
			alias := base.get_interned_string(&st.sess.interner, dep.module_name)
			for i := u32(1); i < dep.sema_ctx.macro_defs.count; i += 1 {
				md := dep.sema_ctx.macro_defs.items[i]
				if !md.is_exported || md.is_imported || md.kind != .Validate_Module {
					continue
				}
				pkg := base.get_interned_string(&st.sess.interner, md.package_path)
				wasm_abs := resolve_macro_wasm_path(decl_dir, pkg, comp)
				if catalog_has_validate_macro(st, wasm_abs, md.entry_name) {
					continue
				}
				mname := base.get_interned_string(&st.sess.interner, md.name)
				qual := strings.concatenate({alias, ".", mname}, comp)
				append(&st.catalog, Macro_Catalog_Entry{
					alias        = alias,
					name         = mname,
					qual_name    = qual,
					def          = md,
					decl_mod_dir = decl_dir,
					decl_mod_rel = item.raw_path,
					wasm_abs     = wasm_abs,
					wasm_rel     = pkg,
				})
			}
		}
		for ie in dep.imports {
			if ie.target_idx != INVALID_MOD_IDX && int(ie.target_idx) < n &&
				!visited[ie.target_idx] {
				visited[ie.target_idx] = true
				append(&queue, Transitive_Queue_Item{idx = ie.target_idx, raw_path = ie.raw_path})
			}
		}
	}
}

@(private = "file")
build_macro_catalog :: proc(
	st: ^Macro_Run_State,
) -> bool {
	comp := st.sess.lifetimes.compilation
	for e in st.m.imports {
		if e.target_idx == INVALID_MOD_IDX || !st.mods[e.target_idx].has_sema {
			continue
		}
		dep := &st.mods[e.target_idx]
		if dep.sema_ctx.macro_defs.count <= 1 {
			continue
		}
		alias := e.alias_name
		if len(alias) == 0 {
			alias = base.get_interned_string(&st.sess.interner, dep.module_name)
		}
		decl_dir := os.dir(dep.abs_path)
		for i := u32(1); i < dep.sema_ctx.macro_defs.count; i += 1 {
			md := dep.sema_ctx.macro_defs.items[i]
			if !md.is_exported || md.is_imported || md.kind == .Inert {
				continue
			}
			mname := base.get_interned_string(&st.sess.interner, md.name)
			pkg := base.get_interned_string(&st.sess.interner, md.package_path)
			qual := strings.concatenate({alias, ".", mname}, comp)
			wasm_abs := resolve_macro_wasm_path(decl_dir, pkg, comp)
			append(&st.catalog, Macro_Catalog_Entry{
				alias        = alias,
				name         = mname,
				qual_name    = qual,
				def          = md,
				decl_mod_dir = decl_dir,
				decl_mod_rel = e.raw_path,
				wasm_abs     = wasm_abs,
				wasm_rel     = pkg,
			})
		}
	}
	append_transitive_validate_macros(st)
	return len(st.catalog) > 0
}

@(private = "file")
is_reserved_builtin_attr :: proc(name: string) -> bool {
	return name == "tail" || name == "inline_blocks" || name == "extern" ||
		name == "derive" || name == "macro"
}

@(private = "file")
lookup_catalog_entry :: proc(
	st: ^Macro_Run_State,
	attr_name: string,
	phase: sema.Macro_Phase_Flag,
	kind: sema.Macro_Kind,
	call_span: base.Byte_Span,
) -> (^Macro_Catalog_Entry, bool) {
	if strings.index_byte(attr_name, '.') >= 0 {
		for &ce in st.catalog {
			if ce.def.kind == kind && phase in ce.def.phases && ce.qual_name == attr_name {
				return &ce, true
			}
		}
		return nil, false
	}
	if is_reserved_builtin_attr(attr_name) {
		return nil, false
	}
	hit: ^Macro_Catalog_Entry = nil
	hit_count := 0
	for &ce in st.catalog {
		if ce.def.kind == kind && ce.name == attr_name {
			hit = &ce
			hit_count += 1
		}
	}
	if hit_count > 1 {
		emit_macro_diag(
			st.m, .E0032_Ambiguous_Constructor, .Error, call_span,
			"ambiguous bare macro attribute; qualify as alias.name",
		)
		return nil, false
	}
	if hit_count == 1 && phase in hit.def.phases {
		return hit, true
	}
	return nil, false
}

@(private = "file")
emit_macro_diag :: proc(
	m: ^Loaded_Module,
	code: base.Diag_Code,
	sev: base.Severity,
	span: base.Byte_Span,
	msg: string,
	macro_code: string = "",
	edits: []base.Text_Edit = nil,
) {
	_ = base.push_diag(&m.diags, base.Diagnostic{
		code       = code,
		severity   = sev,
		span       = span,
		message    = msg,
		macro_code = macro_code,
		edits      = edits,
	})
}

@(private = "file")
record_macro_dep_file :: proc(sess: ^Compile_Session, abs_path: string) {
	if len(abs_path) == 0 {
		return
	}
	for existing in sess.macro_deps {
		if existing == abs_path {
			return
		}
	}
	append(&sess.macro_deps, strings.clone(abs_path, sess.lifetimes.compilation))
}

@(private = "file")
ensure_entry_wasm_loaded :: proc(
	st: ^Macro_Run_State,
	ce: ^Macro_Catalog_Entry,
	call_span: base.Byte_Span,
) -> bool {
	if ce.has_loaded {
		return true
	}
	if len(ce.wasm_abs) == 0 || !os.exists(ce.wasm_abs) {
		emit_macro_diag(
			st.m, .E0077_Macro_Trap, .Error, call_span,
			"macro .wasm artifact not found; run 'exp macro build'",
		)
		return false
	}
	comp := st.sess.lifetimes.compilation
	wasm_bytes, rerr := os.read_entire_file(ce.wasm_abs, comp)
	if rerr != nil {
		emit_macro_diag(st.m, .E0077_Macro_Trap, .Error, call_span, "failed to read macro .wasm")
		return false
	}
	if st.counters != nil {
		st.counters.macro_wasm_bytes_loaded += u64(len(wasm_bytes))
	}
	record_macro_dep_file(st.sess, ce.wasm_abs)
	mid, ok, int_fail, lerr := macro_host.macro_host_load_bytes(
		&st.sess.macro_engine, ce.decl_mod_rel, ce.wasm_rel, wasm_bytes,
	)
	if !ok {
		code := base.Diag_Code.E0080_Macro_Artifact_Integrity if int_fail else .E0077_Macro_Trap
		emit_macro_diag(st.m, code, .Error, call_span, lerr)
		return false
	}
	ce.mod_idx = mid
	ce.has_loaded = true
	return true
}

@(private = "file")
forward_response_diags :: proc(
	st: ^Macro_Run_State,
	resp: ^macro_host.Macro_Response,
	call_span: base.Byte_Span,
) {
	comp := st.sess.lifetimes.compilation
	for wd in resp.diagnostics {
		sp := base.make_byte_span(wd.span_start, wd.span_end)
		if sp.start_bytes == 0 && sp.end_bytes == 0 ||
			int(sp.end_bytes) > len(st.m.source) || sp.start_bytes > sp.end_bytes {
			sp = call_span
		}
		edits: []base.Text_Edit
		if len(wd.fixes) > 0 {
			edits = make([]base.Text_Edit, len(wd.fixes), comp)
			for f, i in wd.fixes {
				f_sp := base.make_byte_span(f.span_start, f.span_end)
				if int(f_sp.end_bytes) <= len(st.m.source) && f_sp.start_bytes <= f_sp.end_bytes {
					edits[i] = base.Text_Edit{span = f_sp, replacement = f.replacement}
				}
			}
		}
		code := base.Diag_Code.E0078_Macro_Diagnostic
		sev := base.Severity.Error
		if wd.severity == 1 {
			code = .W0011_Macro_Warning
			sev = .Warning
		} else if wd.severity == 2 {
			code = .W0011_Macro_Warning
			sev = .Note
		}
		emit_macro_diag(st.m, code, sev, sp, wd.msg, wd.code, edits)
	}
}

@(private = "file")
slice_node_source :: proc(m: ^Loaded_Module, nid: base.Node_Id) -> string {
	if nid == base.INVALID_NODE {
		return ""
	}
	sp := ast.ast_get_span(&m.ast_mod, nid)
	if int(sp.end_bytes) <= len(m.source) && sp.start_bytes <= sp.end_bytes {
		return m.source[sp.start_bytes:sp.end_bytes]
	}
	return ""
}

@(private = "file")
build_macro_request :: proc(
	st: ^Macro_Run_State,
	ce: ^Macro_Catalog_Entry,
	phase: macro_host.Macro_Phase,
	target_node: base.Node_Id,
	invoke_node: base.Node_Id,
	call_span: base.Byte_Span,
) -> (macro_host.Macro_Request, u64) {
	scratch := st.sess.lifetimes.pass_scratch
	sb := macro_host.Ast_Snapshot_Builder{
		mod      = &st.m.ast_mod,
		interner = &st.m.local_intr,
		source   = st.m.source,
		nodes    = make([dynamic]macro_host.Wire_Node, scratch),
		children = make([dynamic]u32, scratch),
		mattrs   = make([dynamic]macro_host.Wire_Member_Attr, scratch),
		alloc    = scratch,
	}
	tidx := macro_host.snapshot_ast_subtree(&sb, target_node)
	iidx := tidx if invoke_node == target_node else macro_host.snapshot_ast_subtree(&sb, invoke_node)
	tsrc := slice_node_source(st.m, target_node)
	isrc := "" if invoke_node == target_node else slice_node_source(st.m, invoke_node)
	entry_str := base.get_interned_string(&st.sess.interner, ce.def.entry_name)
	ast_h := macro_host.hash_wire_ast_span_insensitive(
		sb.nodes[:], sb.children[:], sb.mattrs[:], isrc,
	)
	req := macro_host.Macro_Request{
		abi_version        = macro_host.MACRO_ABI_VERSION,
		phase              = phase,
		entry_name         = entry_str,
		macro_module_path  = ce.decl_mod_rel,
		target_module_path = st.m.display_path,
		call_span_start    = call_span.start_bytes,
		call_span_end      = call_span.end_bytes,
		target             = st.target_cfg,
		invoke_args_src    = isrc,
		target_source      = tsrc,
		invoke_node_idx    = iidx,
		target_node_idx    = tidx,
		nodes              = sb.nodes[:],
		children           = sb.children[:],
		member_attrs       = sb.mattrs[:],
	}
	return req, ast_h
}

@(private = "file")
record_macro_read_deps :: proc(sess: ^Compile_Session, rfs: []macro_host.Read_File_Dep) {
	root := sess.macro_engine.policy.workspace_root
	for rf in rfs {
		dep_path := rf.rel_path
		if len(root) > 0 && !strings.has_prefix(rf.rel_path, "/") {
			dep_path = strings.concatenate({root, "/", rf.rel_path}, sess.lifetimes.compilation)
		}
		record_macro_dep_file(sess, dep_path)
	}
}

@(private = "file")
invoke_catalog_macro :: proc(
	st: ^Macro_Run_State,
	ce: ^Macro_Catalog_Entry,
	phase: macro_host.Macro_Phase,
	target_node: base.Node_Id,
	invoke_node: base.Node_Id,
	call_span: base.Byte_Span,
	use_sema: bool,
) -> (macro_host.Macro_Response, bool) {
	if st.expansions >= base.MAX_MACRO_EXPANSIONS_PER_MODULE {
		emit_macro_diag(
			st.m, .E0073_Macro_Expansion_Limit_Exceeded, .Error, call_span,
			"module macro expansion limit exceeded",
		)
		return {}, false
	}
	if !ensure_entry_wasm_loaded(st, ce, call_span) {
		return {}, false
	}
	st.expansions += 1
	req, ast_h := build_macro_request(st, ce, phase, target_node, invoke_node, call_span)
	lm := st.sess.macro_engine.modules[ce.mod_idx]
	if !use_sema {
		ckey := macro_host.make_macro_cache_key(
			phase, lm.sha256, req.entry_name, st.target_cfg_h, ast_h, 0, 0,
		)
		if cached, _, hit := macro_host.macro_cache_lookup(
			&st.sess.macro_cache, ckey, st.counters,
		); hit {
			forward_response_diags(st, &cached, call_span)
			return cached, true
		}
	}
	sfn: macro_host.Sema_Query_Fn = macro_sema_query_adapter if use_sema else nil
	sud: rawptr = &st.m.sema_ctx if use_sema else nil
	comp := st.sess.lifetimes.compilation
	out := macro_host.macro_host_invoke(&st.sess.macro_engine, ce.mod_idx, &req, sfn, sud, comp)
	if !out.ok {
		code := base.Diag_Code.E0077_Macro_Trap
		if out.trap == .Fuel_Exceeded {
			code = .E0071_Macro_Fuel_Exceeded
		} else if out.cap_denied {
			code = .E0076_Macro_Capability_Denied
		}
		emit_macro_diag(st.m, code, .Error, call_span, out.error_msg)
		return {}, false
	}
	if out.cap_denied {
		emit_macro_diag(
			st.m, .E0076_Macro_Capability_Denied, .Error, call_span,
			"macro capability denied by exp.toml policy",
		)
	}
	forward_response_diags(st, &out.response, call_span)
	record_macro_read_deps(st.sess, out.read_files)
	if !use_sema && out.cap_inputs_hash == 0 {
		ckey := macro_host.make_macro_cache_key(
			phase, lm.sha256, req.entry_name, st.target_cfg_h, ast_h, 0, 0,
		)
		macro_host.macro_cache_store(&st.sess.macro_cache, ckey, &out.response, out.read_files)
	}
	return out.response, true
}

@(private = "file")
get_decl_attrs :: proc(m: ^Loaded_Module, decl: base.Node_Id) -> []u32 {
	k := ast.ast_get_kind(&m.ast_mod, decl)
	if k != .Fn_Decl && k != .Type_Decl && k != .Effect_Decl && k != .Handler_Decl {
		return nil
	}
	d := ast.ast_get_data(&m.ast_mod, decl)
	ex := ast.ast_get_extra_slice(&m.ast_mod, d.a, d.b)
	if k == .Fn_Decl && len(ex) >= 9 {
		cnt := ex[5]
		if 9 + cnt <= u32(len(ex)) {
			return ex[9 : 9 + cnt]
		}
	} else if k == .Type_Decl && len(ex) >= 4 {
		cnt := ex[2]
		if 4 + cnt <= u32(len(ex)) {
			return ex[4 : 4 + cnt]
		}
	} else if k == .Effect_Decl && len(ex) >= 4 {
		cnt := ex[1]
		if 4 + cnt <= u32(len(ex)) {
			return ex[4 : 4 + cnt]
		}
	} else if k == .Handler_Decl && len(ex) >= 6 {
		cnt := ex[2]
		if 6 + cnt <= u32(len(ex)) {
			return ex[6 : 6 + cnt]
		}
	}
	return nil
}

@(private = "file")
attr_name_text :: proc(m: ^Loaded_Module, attr_node: base.Node_Id) -> string {
	d := ast.ast_get_data(&m.ast_mod, attr_node)
	ex := ast.ast_get_extra_slice(&m.ast_mod, d.a, d.b)
	if len(ex) == 0 {
		return ""
	}
	return lexer.get_interned_slice(&m.local_intr, base.Str_Id(ex[0]))
}

@(private = "file")
derive_arg_name :: proc(m: ^Loaded_Module, arg_node: base.Node_Id) -> string {
	sp := ast.ast_get_span(&m.ast_mod, arg_node)
	if int(sp.end_bytes) <= len(m.source) && sp.start_bytes <= sp.end_bytes {
		txt := strings.trim_space(m.source[sp.start_bytes:sp.end_bytes])
		if lp := strings.index_byte(txt, '('); lp >= 0 {
			return strings.trim_space(txt[:lp])
		}
		return txt
	}
	return ""
}

@(private = "file")
is_handled_key :: proc(st: ^Macro_Run_State, key: u64) -> bool {
	for k in st.handled_keys {
		if k == key {
			return true
		}
	}
	return false
}

@(private = "file")
record_handled_key :: proc(st: ^Macro_Run_State, key: u64) {
	append(&st.handled_keys, key)
}

@(private = "file")
make_handled_key :: proc(
	phase: macro_host.Macro_Phase,
	decl_sig: string,
	macro_qual: string,
) -> u64 {
	h := u64(phase) + 17
	h = macro_host.fnv64_str(h, decl_sig)
	h = macro_host.fnv64_str(h, "::")
	h = macro_host.fnv64_str(h, macro_qual)
	return h
}

@(private = "file")
decl_identity_str :: proc(m: ^Loaded_Module, decl: base.Node_Id) -> string {
	k := ast.ast_get_kind(&m.ast_mod, decl)
	if k == .Fn_Decl || k == .Type_Decl || k == .Effect_Decl || k == .Handler_Decl {
		d := ast.ast_get_data(&m.ast_mod, decl)
		ex := ast.ast_get_extra_slice(&m.ast_mod, d.a, d.b)
		if len(ex) > 0 {
			return lexer.get_interned_slice(&m.local_intr, base.Str_Id(ex[0]))
		}
	}
	sp := ast.ast_get_span(&m.ast_mod, decl)
	if int(sp.end_bytes) <= len(m.source) {
		return m.source[sp.start_bytes:sp.end_bytes]
	}
	return ""
}

@(private = "file")
collect_response_edits :: proc(
	st: ^Macro_Run_State,
	ce: ^Macro_Catalog_Entry,
	target_node: base.Node_Id,
	call_span: base.Byte_Span,
	resp: ^macro_host.Macro_Response,
	edits: ^[dynamic]Macro_Edit,
	appends: ^[dynamic]Macro_Append,
) -> bool {
	changed := false
	tspan := ast.ast_get_span(&st.m.ast_mod, target_node)
	if resp.action == .Replace_Target {
		append(edits, Macro_Edit{
			start         = tspan.start_bytes,
			end           = tspan.end_bytes,
			replacement   = resp.replacement_src,
			call_span     = call_span,
			hygiene       = resp.hygiene,
			def_idents    = resp.def_site_idents,
			call_idents   = resp.call_site_idents,
			def_module_id = ce.def.origin_module,
		})
		changed = true
	} else if resp.action == .Remove_Target {
		append(edits, Macro_Edit{
			start         = tspan.start_bytes,
			end           = tspan.end_bytes,
			replacement   = "",
			call_span     = call_span,
			hygiene       = resp.hygiene,
			def_module_id = ce.def.origin_module,
		})
		changed = true
	}
	for ad in resp.appended_decls {
		if len(ad.source) > 0 {
			append(appends, Macro_Append{
				source        = ad.source,
				call_span     = call_span,
				hygiene       = ad.hygiene,
				def_idents    = ad.def_site_idents,
				call_idents   = ad.call_site_idents,
				def_module_id = ce.def.origin_module,
			})
			changed = true
		}
	}
	for imp in resp.hygienic_imports {
		if strings.index_byte(imp, '=') > 0 {
			dup := false
			for ex in st.extra_imports {
				if ex == imp {
					dup = true
					break
				}
			}
			if !dup {
				append(&st.extra_imports, imp)
				changed = true
			}
		}
	}
	return changed
}

@(private = "file")
scan_expr_macro_invokes :: proc(
	st: ^Macro_Run_State,
	edits: ^[dynamic]Macro_Edit,
	appends: ^[dynamic]Macro_Append,
) -> bool {
	changed := false
	ncnt := ast.ast_node_count(&st.m.ast_mod)
	for i := u32(1); i < ncnt; i += 1 {
		nid := base.Node_Id(i)
		if ast.ast_get_kind(&st.m.ast_mod, nid) != .Macro_Invoke {
			continue
		}
		d := ast.ast_get_data(&st.m.ast_mod, nid)
		ex := ast.ast_get_extra_slice(&st.m.ast_mod, d.a, d.b)
		if len(ex) == 0 {
			continue
		}
		mname := lexer.get_interned_slice(&st.m.local_intr, base.Str_Id(ex[0]))
		sp := ast.ast_get_span(&st.m.ast_mod, nid)
		ce, ok := lookup_catalog_entry(st, mname, .Syntax, .Expr, sp)
		if !ok {
			ce, ok = lookup_catalog_entry(st, mname, .Syntax, .Item, sp)
		}
		if !ok {
			continue
		}
		resp, rok := invoke_catalog_macro(st, ce, .Syntax, nid, nid, sp, false)
		if rok && collect_response_edits(st, ce, nid, sp, &resp, edits, appends) {
			changed = true
		}
	}
	return changed
}

@(private = "file")
run_decl_phase_macros :: proc(
	st: ^Macro_Run_State,
	phase: macro_host.Macro_Phase,
	pflag: sema.Macro_Phase_Flag,
	use_sema: bool,
	edits: ^[dynamic]Macro_Edit,
	appends: ^[dynamic]Macro_Append,
) -> bool {
	changed := false
	rd := ast.ast_get_data(&st.m.ast_mod, st.m.ast_mod.root)
	items := ast.ast_get_extra_slice(&st.m.ast_mod, rd.a, rd.b)
	for raw in items {
		decl := base.Node_Id(raw)
		attrs := get_decl_attrs(st.m, decl)
		decl_id := decl_identity_str(st.m, decl)
		replaced_this_decl := false
		for raw_a in attrs {
			if replaced_this_decl {
				break
			}
			an := base.Node_Id(raw_a)
			aname := attr_name_text(st.m, an)
			aspan := ast.ast_get_span(&st.m.ast_mod, an)
			if aname == "derive" && phase == .Syntax {
				ad := ast.ast_get_data(&st.m.ast_mod, an)
				aex := ast.ast_get_extra_slice(&st.m.ast_mod, ad.a, ad.b)
				for raw_arg in aex[1:] {
					dname := derive_arg_name(st.m, base.Node_Id(raw_arg))
					ce, ok := lookup_catalog_entry(st, dname, .Syntax, .Derive, aspan)
					if !ok {
						continue
					}
					hkey := make_handled_key(phase, decl_id, ce.qual_name)
					if is_handled_key(st, hkey) {
						continue
					}
					record_handled_key(st, hkey)
					resp, rok := invoke_catalog_macro(st, ce, .Syntax, decl, an, aspan, false)
					if rok && collect_response_edits(st, ce, decl, aspan, &resp, edits, appends) {
						changed = true
					}
				}
				continue
			}
			ce, ok := lookup_catalog_entry(st, aname, pflag, .Attribute, aspan)
			if !ok {
				continue
			}
			hkey := make_handled_key(phase, decl_id, ce.qual_name)
			if phase != .Semantic_Transform && is_handled_key(st, hkey) {
				continue
			}
			if phase != .Semantic_Transform {
				record_handled_key(st, hkey)
			}
			resp, rok := invoke_catalog_macro(st, ce, phase, decl, an, aspan, use_sema)
			if rok && collect_response_edits(st, ce, decl, aspan, &resp, edits, appends) {
				changed = true
				if resp.action != .Keep {
					replaced_this_decl = true
				}
			}
		}
	}
	return changed
}

@(private = "file")
tag_hygiene_nodes :: proc(
	st: ^Macro_Run_State,
	range_start: u32,
	range_end: u32,
	call_span: base.Byte_Span,
	def_idents: []string,
	def_mod: base.Module_Id,
) {
	if len(def_idents) == 0 {
		return
	}
	st.next_exp_id += 1
	exp_id := base.Expansion_Id(st.next_exp_id)
	def_ctx, ok := ast.ast_push_syntax_ctx(&st.m.ast_mod, ast.Syntax_Ctx_Entry{
		parent       = base.SYNTAX_CTX_ROOT,
		expansion_id = exp_id,
		def_module   = def_mod,
		kind         = .Def_Site,
	})
	if !ok {
		return
	}
	ncnt := ast.ast_node_count(&st.m.ast_mod)
	for i := u32(1); i < ncnt; i += 1 {
		nid := base.Node_Id(i)
		sp := ast.ast_get_span(&st.m.ast_mod, nid)
		if sp.start_bytes < range_start || sp.end_bytes > range_end {
			continue
		}
		k := ast.ast_get_kind(&st.m.ast_mod, nid)
		if k != .Ident_Lower && k != .Pat_Ident && k != .Param {
			continue
		}
		d := ast.ast_get_data(&st.m.ast_mod, nid)
		txt := lexer.get_interned_slice(&st.m.local_intr, base.Str_Id(d.a))
		for di in def_idents {
			if txt == di {
				_ = ast.ast_push_provenance(&st.m.ast_mod, ast.Node_Provenance{
					node_id      = nid,
					expansion_id = exp_id,
					syntax_ctx   = def_ctx,
					mapped_span  = call_span,
				})
				break
			}
		}
	}
}

@(private = "file")
Placed_Hygiene_Tag :: struct {
	start:      u32,
	end:        u32,
	call_span:  base.Byte_Span,
	def_idents: []string,
	def_mod:    base.Module_Id,
}

@(private = "file")
push_pending_hygienic_imports :: proc(st: ^Macro_Run_State, sb: ^base.Byte_Builder) {
	if len(st.extra_imports) == 0 {
		return
	}
	src := st.m.source
	for imp in st.extra_imports {
		eq := strings.index_byte(imp, '=')
		if eq <= 0 || eq + 1 >= len(imp) {
			continue
		}
		al := imp[:eq]
		mp := imp[eq + 1:]
		needle := strings.concatenate({"import ", al, " = \""}, st.sess.lifetimes.pass_scratch)
		if strings.contains(src, needle) {
			continue
		}
		_ = base.push_string(sb, "import ")
		_ = base.push_string(sb, al)
		_ = base.push_string(sb, " = \"")
		_ = base.push_string(sb, mp)
		_ = base.push_string(sb, "\"\n")
	}
	clear(&st.extra_imports)
}

@(private = "file")
compose_edited_source :: proc(
	st: ^Macro_Run_State,
	edits: []Macro_Edit,
	appends: []Macro_Append,
	tags: ^[dynamic]Placed_Hygiene_Tag,
) -> string {
	comp := st.sess.lifetimes.compilation
	scratch := st.sess.lifetimes.pass_scratch
	sorted := make([]Macro_Edit, len(edits), scratch)
	copy(sorted, edits)
	for i := 1; i < len(sorted); i += 1 {
		cur := sorted[i]
		j := i - 1
		for j >= 0 && sorted[j].start > cur.start {
			sorted[j + 1] = sorted[j]
			j -= 1
		}
		sorted[j + 1] = cur
	}
	sb: base.Byte_Builder
	base.builder_init(&sb, comp)
	src := st.m.source
	cursor: u32 = 0
	if len(src) >= 2 && src[0] == '#' && src[1] == '!' {
		if nl := strings.index_byte(src, '\n'); nl >= 0 {
			cursor = u32(nl + 1)
			_ = base.push_string(&sb, src[:cursor])
		}
	}
	push_pending_hygienic_imports(st, &sb)
	for e in sorted {
		if e.start < cursor || int(e.end) > len(src) {
			continue
		}
		_ = base.push_string(&sb, src[cursor:e.start])
		rstart := sb.len_bytes
		_ = base.push_string(&sb, e.replacement)
		rend := sb.len_bytes
		append(tags, Placed_Hygiene_Tag{rstart, rend, e.call_span, e.def_idents, e.def_module_id})
		cursor = e.end
	}
	if int(cursor) < len(src) {
		_ = base.push_string(&sb, src[cursor:])
	}
	for ap in appends {
		_ = base.push_string(&sb, "\n\n")
		rstart := sb.len_bytes
		_ = base.push_string(&sb, ap.source)
		rend := sb.len_bytes
		append(tags, Placed_Hygiene_Tag{rstart, rend, ap.call_span, ap.def_idents, ap.def_module_id})
	}
	_ = base.push_byte(&sb, '\n')
	return base.get_builder_string(&sb)
}

@(private = "file")
apply_edits_and_reparse :: proc(
	st: ^Macro_Run_State,
	edits: []Macro_Edit,
	appends: []Macro_Append,
) -> bool {
	comp := st.sess.lifetimes.compilation
	scratch := st.sess.lifetimes.pass_scratch
	tags := make([dynamic]Placed_Hygiene_Tag, scratch)
	new_src := compose_edited_source(st, edits, appends, &tags)
	if st.m.has_ast {
		ast.ast_module_destroy(&st.m.ast_mod)
		st.m.has_ast = false
	}
	lexer.local_interner_destroy(&st.m.local_intr)
	lexer.local_interner_init(&st.m.local_intr, comp)
	base.builder_init(&st.m.str_buf, comp)
	st.m.source = new_src
	if ast.ast_module_init(&st.m.ast_mod, u32(len(new_src)), false) != nil {
		return false
	}
	st.m.has_ast = true
	ok := parser.parse_module(
		new_src, &st.m.ast_mod, &st.m.local_intr, &st.m.str_buf,
		&st.m.diags, st.counters, scratch,
	)
	if !ok || base.has_errors(&st.m.diags) {
		return false
	}
	ncnt := ast.ast_node_count(&st.m.ast_mod)
	if st.counters != nil {
		st.counters.macro_ast_nodes_emitted += u64(ncnt)
	}
	if ncnt > base.MAX_MACRO_EMITTED_NODES {
		emit_macro_diag(
			st.m, .E0074_Macro_Output_Too_Large, .Error, {},
			"macro expansion exceeded maximum emitted AST node limit",
		)
		return false
	}
	for tg in tags {
		tag_hygiene_nodes(st, tg.start, tg.end, tg.call_span, tg.def_idents, tg.def_mod)
	}
	return true
}

@(private = "file")
reinit_and_check_sema :: proc(
	st: ^Macro_Run_State,
	imps: []sema.Imported_Module,
	mod_name_str: string,
) -> bool {
	comp := st.sess.lifetimes.compilation
	active_imps := imps
	if st.graph != nil {
		if fresh, ok := load_macro_generated_imports(
			st.sess, st.graph, st.mod_idx, st.opts, st.counters,
		); ok {
			active_imps = fresh
		} else {
			return false
		}
	}
	init_ok := sema.sema_init(
		&st.m.sema_ctx, &st.m.ast_mod, st.m.source, &st.m.local_intr, &st.sess.interner,
		&st.m.diags, st.counters, comp, st.sess.lifetimes.pass_scratch,
		st.m.module_id, mod_name_str, active_imps,
	)
	if !init_ok {
		return false
	}
	st.m.has_sema = true
	_ = sema.check_module(&st.m.sema_ctx, false)
	base.lifetimes_reset_scratch(&st.sess.lifetimes, false)
	return !base.has_errors(&st.m.diags)
}

@(private = "package")
module_has_imported_macros :: proc(mods: []Loaded_Module, m: ^Loaded_Module) -> bool {
	for e in m.imports {
		if e.target_idx != INVALID_MOD_IDX && mods[e.target_idx].has_sema &&
			mods[e.target_idx].sema_ctx.macro_defs.count > 1 {
			return true
		}
	}
	n := len(mods)
	if n == 0 || len(m.imports) == 0 {
		return false
	}
	visited: [256]bool
	queue: [256]u32
	tail := 0
	for e in m.imports {
		if e.target_idx != INVALID_MOD_IDX && int(e.target_idx) < n &&
			int(e.target_idx) < len(visited) && !visited[e.target_idx] && tail < len(queue) {
			visited[e.target_idx] = true
			queue[tail] = e.target_idx
			tail += 1
		}
	}
	head := 0
	for head < tail {
		idx := queue[head]
		head += 1
		dep := &mods[idx]
		if dep.has_sema && dep.sema_ctx.macro_defs.count > 1 {
			for i := u32(1); i < dep.sema_ctx.macro_defs.count; i += 1 {
				md := dep.sema_ctx.macro_defs.items[i]
				if md.is_exported && !md.is_imported && md.kind == .Validate_Module {
					return true
				}
			}
		}
		for ie in dep.imports {
			if ie.target_idx != INVALID_MOD_IDX && int(ie.target_idx) < n &&
				int(ie.target_idx) < len(visited) && !visited[ie.target_idx] && tail < len(queue) {
				visited[ie.target_idx] = true
				queue[tail] = ie.target_idx
				tail += 1
			}
		}
	}
	return false
}

@(private = "package")
run_module_macro_pipeline :: proc(
	sess: ^Compile_Session,
	graph: ^Module_Graph,
	mod_idx: u32,
	imps: []sema.Imported_Module,
	mod_name_str: string,
	opts: Compile_Options,
	counters: ^base.Work_Counters,
) -> bool {
	comp := sess.lifetimes.compilation
	scratch := sess.lifetimes.pass_scratch
	m := &graph.mods[mod_idx]
	st := Macro_Run_State{
		sess          = sess,
		graph         = graph,
		mod_idx       = mod_idx,
		mods          = graph.mods[:graph.mod_count],
		m             = m,
		opts          = opts,
		counters      = counters,
		catalog       = make([dynamic]Macro_Catalog_Entry, comp),
		handled_keys  = make([dynamic]u64, comp),
		extra_imports = make([dynamic]string, comp),
	}
	if !build_macro_catalog(&st) {
		return reinit_and_check_sema(&st, imps, mod_name_str)
	}
	st.target_cfg = ensure_session_macro_host(sess, m, opts, counters)
	defer sess.macro_engine.counters = nil
	st.target_cfg_h = macro_host.hash_target_config(&st.target_cfg, scratch)

	for depth := u32(0); depth <= base.MAX_MACRO_EXPANSION_DEPTH; depth += 1 {
		edits := make([dynamic]Macro_Edit, scratch)
		appends := make([dynamic]Macro_Append, scratch)
		c1 := run_decl_phase_macros(&st, .Syntax, .Syntax, false, &edits, &appends)
		c2 := scan_expr_macro_invokes(&st, &edits, &appends)
		if !c1 && !c2 {
			break
		}
		if depth == base.MAX_MACRO_EXPANSION_DEPTH {
			emit_macro_diag(
				m, .E0072_Macro_Expansion_Depth_Exceeded, .Error, {},
				"macro expansion depth limit exceeded",
			)
			return false
		}
		if !apply_edits_and_reparse(&st, edits[:], appends[:]) {
			return false
		}
		base.lifetimes_reset_scratch(&sess.lifetimes, false)
	}
	if !reinit_and_check_sema(&st, imps, mod_name_str) {
		return false
	}
	return run_phase2_and_phase3(&st, imps, mod_name_str)
}

@(private = "file")
run_validate_module_macros :: proc(st: ^Macro_Run_State) {
	root := st.m.ast_mod.root
	if root == base.INVALID_NODE {
		return
	}
	root_span := ast.ast_get_span(&st.m.ast_mod, root)
	for &ce in st.catalog {
		if ce.def.kind != .Validate_Module || !(.Semantic_Validate in ce.def.phases) {
			continue
		}
		_, _ = invoke_catalog_macro(
			st, &ce, .Semantic_Validate, root, root, root_span, true,
		)
	}
}

@(private = "file")
run_phase2_and_phase3 :: proc(
	st: ^Macro_Run_State,
	imps: []sema.Imported_Module,
	mod_name_str: string,
) -> bool {
	scratch := st.sess.lifetimes.pass_scratch
	seen_hashes := make([dynamic]u64, st.sess.lifetimes.compilation)
	append(&seen_hashes, macro_host.fnv64_str(0, st.m.source))
	for round := u32(0); round <= base.MAX_MACRO_SEMANTIC_ROUNDS; round += 1 {
		edits := make([dynamic]Macro_Edit, scratch)
		appends := make([dynamic]Macro_Append, scratch)
		changed := run_decl_phase_macros(
			st, .Semantic_Transform, .Semantic_Transform, true, &edits, &appends,
		)
		if !changed {
			break
		}
		if round == base.MAX_MACRO_SEMANTIC_ROUNDS {
			emit_macro_diag(
				st.m, .E0075_Macro_Semantic_Cycle, .Error, {},
				"semantic macro expansion did not converge within round limit",
			)
			return false
		}
		if !apply_edits_and_reparse(st, edits[:], appends[:]) {
			return false
		}
		h := macro_host.fnv64_str(0, st.m.source)
		for prev in seen_hashes {
			if prev == h {
				emit_macro_diag(
					st.m, .E0075_Macro_Semantic_Cycle, .Error, {},
					"semantic macro cycle detected",
				)
				return false
			}
		}
		append(&seen_hashes, h)
		if st.counters != nil {
			st.counters.macro_rechecks += 1
		}
		if !reinit_and_check_sema(st, imps, mod_name_str) {
			return false
		}
	}
	val_edits := make([dynamic]Macro_Edit, scratch)
	val_appends := make([dynamic]Macro_Append, scratch)
	_ = run_decl_phase_macros(
		st, .Semantic_Validate, .Semantic_Validate, true, &val_edits, &val_appends,
	)
	run_validate_module_macros(st)
	if base.has_errors(&st.m.diags) {
		return false
	}
	sp_edits := make([dynamic]Macro_Edit, scratch)
	sp_appends := make([dynamic]Macro_Append, scratch)
	if run_decl_phase_macros(st, .Specialize, .Specialize, true, &sp_edits, &sp_appends) {
		if !apply_edits_and_reparse(st, sp_edits[:], sp_appends[:]) {
			return false
		}
		if st.counters != nil {
			st.counters.macro_rechecks += 1
		}
		if !reinit_and_check_sema(st, imps, mod_name_str) {
			return false
		}
	}
	return !base.has_errors(&st.m.diags)
}
