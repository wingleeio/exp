package server

import "base:runtime"
import "core:encoding/json"
import "core:mem"
import "core:os"
import "core:strings"
import "exp:base"
import exp_fmt "exp:fmt"
import "exp:incremental"

LSP_REQ_ARENA_RESERVE     :: uint(8 * 1024 * 1024)
LSP_COMP_ARENA_RESERVE    :: uint(32 * 1024 * 1024)
LSP_SCRATCH_ARENA_RESERVE :: uint(16 * 1024 * 1024)
LSP_IO_ARENA_RESERVE      :: uint(16 * 1024 * 1024)
LSP_MACRO_CACHE_RESERVE   :: uint(2 * 1024 * 1024)

Macro_Diag_Callback :: proc(
	user_data: rawptr,
	path: string,
	source: string,
	out_diags: ^base.Diag_List,
	alloc: mem.Allocator,
)

Lsp_Open_Doc :: struct {
	uri:                string,
	path:               string,
	idiom_clean_hash:   u64,
	idiom_clean_valid:  bool,
	macro_cache_hash:   u64,
	macro_cache_valid:  bool,
	macro_cache_arena:  base.Virtual_Arena,
	has_macro_arena:    bool,
	macro_cached_diags: []base.Diagnostic,
}

Lsp_Memory_Stats :: struct {
	ws:                    incremental.Workspace_Memory_Stats,
	req:                   base.Memory_Stats,
	req_comp:              base.Memory_Stats,
	req_scratch:           base.Memory_Stats,
	total_live_bytes:      uint,
	total_committed_bytes: uint,
}

Lsp_Server :: struct {
	persistent_alloc:  mem.Allocator,
	workspace_alloc:   mem.Allocator,
	ws:                incremental.Workspace,
	req_arena:         base.Virtual_Arena,
	req_comp_arena:    base.Virtual_Arena,
	req_scratch_arena: base.Virtual_Arena,
	open_docs:         []Lsp_Open_Doc,
	open_doc_count:    u32,
	macro_diag_cb:     Macro_Diag_Callback,
	macro_diag_ud:     rawptr,
	initialized:       bool,
	shutdown_seen:     bool,
	should_exit:       bool,
	exit_code:         int,
	ready:             bool,
}

lsp_server_init :: proc(
	srv: ^Lsp_Server,
	persistent_alloc: mem.Allocator,
	workspace_alloc: mem.Allocator,
) -> bool {
	assert(srv != nil)
	assert(persistent_alloc.procedure != nil)
	assert(workspace_alloc.procedure != nil)
	srv^ = Lsp_Server{
		persistent_alloc = persistent_alloc,
		workspace_alloc  = workspace_alloc,
	}
	if !incremental.workspace_init(&srv.ws, persistent_alloc, workspace_alloc) {
		srv^ = {}
		return false
	}
	srv.ws.emit_js = false
	srv.ws.emit_source_map = false
	srv.ws.emit_dts = false
	if base.virtual_arena_init(&srv.req_arena, LSP_REQ_ARENA_RESERVE) != nil {
		incremental.workspace_destroy(&srv.ws)
		srv^ = {}
		return false
	}
	if base.virtual_arena_init(&srv.req_comp_arena, LSP_COMP_ARENA_RESERVE) != nil {
		base.virtual_arena_destroy(&srv.req_arena)
		incremental.workspace_destroy(&srv.ws)
		srv^ = {}
		return false
	}
	if base.virtual_arena_init(&srv.req_scratch_arena, LSP_SCRATCH_ARENA_RESERVE) != nil {
		base.virtual_arena_destroy(&srv.req_comp_arena)
		base.virtual_arena_destroy(&srv.req_arena)
		incremental.workspace_destroy(&srv.ws)
		srv^ = {}
		return false
	}
	srv.ready = true
	return true
}

lsp_server_set_macro_callback :: proc(
	srv: ^Lsp_Server,
	cb: Macro_Diag_Callback,
	ud: rawptr,
) {
	assert(srv != nil)
	srv.macro_diag_cb = cb
	srv.macro_diag_ud = ud
	for i := u32(0); i < srv.open_doc_count; i += 1 {
		srv.open_docs[i].macro_cache_valid = false
		srv.open_docs[i].macro_cached_diags = nil
	}
}

lsp_server_destroy :: proc(srv: ^Lsp_Server) {
	assert(srv != nil)
	if !srv.ready {
		return
	}
	for i := u32(0); i < srv.open_doc_count; i += 1 {
		if srv.open_docs[i].has_macro_arena {
			base.virtual_arena_destroy(&srv.open_docs[i].macro_cache_arena)
		}
		srv_free_str(srv.workspace_alloc, srv.open_docs[i].uri)
		srv_free_str(srv.workspace_alloc, srv.open_docs[i].path)
	}
	srv_free_slice(srv.workspace_alloc, srv.open_docs)
	base.virtual_arena_destroy(&srv.req_scratch_arena)
	base.virtual_arena_destroy(&srv.req_comp_arena)
	base.virtual_arena_destroy(&srv.req_arena)
	incremental.workspace_destroy(&srv.ws)
	srv^ = {}
}

lsp_memory_stats :: proc(srv: ^Lsp_Server) -> Lsp_Memory_Stats {
	assert(srv != nil)
	if !srv.ready {
		return {}
	}
	st := Lsp_Memory_Stats{
		ws          = incremental.workspace_memory_stats(&srv.ws),
		req         = base.virtual_arena_stats(&srv.req_arena),
		req_comp    = base.virtual_arena_stats(&srv.req_comp_arena),
		req_scratch = base.virtual_arena_stats(&srv.req_scratch_arena),
	}
	st.total_live_bytes = st.ws.total_live_bytes + st.req.live_bytes +
		st.req_comp.live_bytes + st.req_scratch.live_bytes
	st.total_committed_bytes = st.ws.total_committed_bytes + st.req.committed_bytes +
		st.req_comp.committed_bytes + st.req_scratch.committed_bytes
	return st
}

@(private = "file")
hex_digit_val :: proc(ch: u8) -> (u8, bool) {
	if ch >= '0' && ch <= '9' {
		return ch - '0', true
	}
	if ch >= 'a' && ch <= 'f' {
		return ch - 'a' + 10, true
	}
	if ch >= 'A' && ch <= 'F' {
		return ch - 'A' + 10, true
	}
	return 0, false
}

@(private = "file")
uri_to_workspace_path :: proc(uri: string, buf: []u8) -> string {
	raw := uri
	if strings.has_prefix(raw, "file://") {
		raw = raw[len("file://"):]
	}
	pos := 0
	i := 0
	for i < len(raw) && pos < len(buf) {
		if raw[i] == '%' && i + 2 < len(raw) {
			hi, ok1 := hex_digit_val(raw[i + 1])
			lo, ok2 := hex_digit_val(raw[i + 2])
			if ok1 && ok2 {
				buf[pos] = (hi << 4) | lo
				pos += 1
				i += 3
				continue
			}
		}
		buf[pos] = raw[i]
		pos += 1
		i += 1
	}
	return string(buf[:pos])
}

@(private = "file")
find_open_doc_by_uri :: proc(srv: ^Lsp_Server, uri: string) -> (u32, bool) {
	for i := u32(0); i < srv.open_doc_count; i += 1 {
		if srv.open_docs[i].uri == uri {
			return i, true
		}
	}
	return 0, false
}

@(private = "file")
find_open_doc_uri_by_path :: proc(srv: ^Lsp_Server, path: string) -> (string, bool) {
	for i := u32(0); i < srv.open_doc_count; i += 1 {
		if srv.open_docs[i].path == path {
			return srv.open_docs[i].uri, true
		}
	}
	return "", false
}

@(private = "file")
register_open_doc :: proc(srv: ^Lsp_Server, uri: string, path: string) -> bool {
	if _, exists := find_open_doc_by_uri(srv, uri); exists {
		return true
	}
	if srv.open_doc_count >= incremental.MAX_WORKSPACE_MODULES {
		return false
	}
	if srv.open_doc_count >= u32(len(srv.open_docs)) {
		new_cap := max(u32(8), u32(len(srv.open_docs)) * 2)
		new_cap = min(new_cap, incremental.MAX_WORKSPACE_MODULES)
		fresh, ok := srv_alloc_zero_slice(srv.workspace_alloc, Lsp_Open_Doc, new_cap)
		if !ok {
			return false
		}
		if srv.open_doc_count > 0 {
			copy(fresh[:srv.open_doc_count], srv.open_docs[:srv.open_doc_count])
		}
		srv_free_slice(srv.workspace_alloc, srv.open_docs)
		srv.open_docs = fresh
	}
	c_uri, ok0 := srv_clone_str(srv.workspace_alloc, uri)
	c_path, ok1 := srv_clone_str(srv.workspace_alloc, path)
	if !(ok0 && ok1) {
		srv_free_str(srv.workspace_alloc, c_uri)
		srv_free_str(srv.workspace_alloc, c_path)
		return false
	}
	srv.open_docs[srv.open_doc_count] = Lsp_Open_Doc{uri = c_uri, path = c_path}
	srv.open_doc_count += 1
	return true
}

@(private = "file")
unregister_open_doc :: proc(srv: ^Lsp_Server, uri: string) {
	idx, found := find_open_doc_by_uri(srv, uri)
	if !found {
		return
	}
	if srv.open_docs[idx].has_macro_arena {
		base.virtual_arena_destroy(&srv.open_docs[idx].macro_cache_arena)
	}
	srv_free_str(srv.workspace_alloc, srv.open_docs[idx].uri)
	srv_free_str(srv.workspace_alloc, srv.open_docs[idx].path)
	last := srv.open_doc_count - 1
	if idx < last {
		srv.open_docs[idx] = srv.open_docs[last]
	}
	srv.open_docs[last] = {}
	srv.open_doc_count -= 1
}

@(private = "package")
push_diag_dedup :: proc(list: ^base.Diag_List, dg: base.Diagnostic) {
	existing := base.get_diagnostics(list)
	for i := 0; i < len(existing); i += 1 {
		ex := &list.items[i]
		if ex.span == dg.span && ex.message == dg.message &&
			ex.code == dg.code && ex.macro_code == dg.macro_code {
			if len(ex.edits) == 0 && len(dg.edits) > 0 {
				ex.edits = dg.edits
			}
			return
		}
	}
	_ = base.push_diag(list, dg)
}

@(private = "file")
merge_doc_macro_diags :: proc(
	srv: ^Lsp_Server,
	m: ^incremental.Workspace_Module,
	doc_idx: u32,
	has_doc: bool,
	out_diags: ^base.Diag_List,
	scratch: mem.Allocator,
) {
	if srv.macro_diag_cb == nil {
		return
	}
	if !has_doc {
		tmp: base.Diag_List
		base.diag_list_init(&tmp, scratch)
		srv.macro_diag_cb(srv.macro_diag_ud, m.path, m.source, &tmp, scratch)
		for dg in base.get_diagnostics(&tmp) {
			push_diag_dedup(out_diags, dg)
		}
		return
	}
	doc := &srv.open_docs[doc_idx]
	if !doc.macro_cache_valid || doc.macro_cache_hash != m.content_hash {
		if !doc.has_macro_arena {
			if base.virtual_arena_init(&doc.macro_cache_arena, LSP_MACRO_CACHE_RESERVE) != nil {
				return
			}
			doc.has_macro_arena = true
		} else {
			base.virtual_arena_reset(&doc.macro_cache_arena)
		}
		c_alloc := base.virtual_arena_allocator(&doc.macro_cache_arena)
		cached: base.Diag_List
		base.diag_list_init(&cached, c_alloc)
		srv.macro_diag_cb(srv.macro_diag_ud, m.path, m.source, &cached, c_alloc)
		doc.macro_cached_diags = base.get_diagnostics(&cached)
		doc.macro_cache_hash = m.content_hash
		doc.macro_cache_valid = true
	}
	for dg in doc.macro_cached_diags {
		push_diag_dedup(out_diags, dg)
	}
}

@(private = "file")
lsp_severity_num :: proc(sev: base.Severity) -> u64 {
	switch sev {
	case .Error:
		return 1
	case .Warning:
		return 2
	case .Note:
		return 3
	}
	unreachable()
}

@(private = "file")
build_doc_diags_with_edits :: proc(
	srv: ^Lsp_Server,
	mod_idx: u32,
	out_diags: ^base.Diag_List,
	scratch: mem.Allocator,
) {
	base.diag_list_init(out_diags, scratch)
	if mod_idx >= srv.ws.module_count {
		return
	}
	for dg in incremental.get_module_diagnostics(&srv.ws, mod_idx) {
		_ = base.push_diag(out_diags, dg)
	}
	m := &srv.ws.modules[mod_idx]
	before_cnt := out_diags.count
	doc_idx := u32(0)
	has_doc := false
	for i := u32(0); i < srv.open_doc_count; i += 1 {
		if srv.open_docs[i].path == m.path {
			doc_idx = i
			has_doc = true
			break
		}
	}
	skip_idioms := has_doc && before_cnt == 0 && srv.open_docs[doc_idx].idiom_clean_valid &&
		srv.open_docs[doc_idx].idiom_clean_hash == m.content_hash
	if !skip_idioms {
		_ = exp_fmt.collect_foreign_idiom_edits(m.source, out_diags, scratch)
		if has_doc {
			srv.open_docs[doc_idx].idiom_clean_hash = m.content_hash
			srv.open_docs[doc_idx].idiom_clean_valid = (before_cnt == 0 && out_diags.count == 0)
		}
	}
	merge_doc_macro_diags(srv, m, doc_idx, has_doc, out_diags, scratch)
}

@(private = "file")
push_publish_diagnostics :: proc(
	srv: ^Lsp_Server,
	uri: string,
	mod_idx: u32,
	out_messages: ^Rpc_Message_List,
) {
	scratch := base.virtual_arena_allocator(&srv.req_scratch_arena)
	params_bb, msg_bb: base.Byte_Builder
	base.builder_init(&params_bb, scratch)
	base.builder_init(&msg_bb, scratch)
	_ = base.push_string(&params_bb, "{\"uri\":")
	_ = base.push_json_string(&params_bb, uri)
	_ = base.push_string(&params_bb, ",\"diagnostics\":[")
	if mod_idx < srv.ws.module_count {
		diags: base.Diag_List
		build_doc_diags_with_edits(srv, mod_idx, &diags, scratch)
		src := srv.ws.modules[mod_idx].source
		for dg, i in base.get_diagnostics(&diags) {
			if i > 0 {
				_ = base.push_byte(&params_bb, ',')
			}
			_ = base.push_string(&params_bb, "{\"range\":")
			_ = push_lsp_range(&params_bb, src, dg.span)
			_ = base.push_string(&params_bb, ",\"severity\":")
			_ = base.push_u64(&params_bb, lsp_severity_num(dg.severity))
			_ = base.push_string(&params_bb, ",\"code\":")
			code_str := dg.macro_code if len(dg.macro_code) > 0 else base.get_diag_code_string(dg.code)
			_ = base.push_json_string(&params_bb, code_str)
			_ = base.push_string(&params_bb, ",\"source\":\"exp\",\"message\":")
			_ = base.push_json_string(&params_bb, dg.message)
			_ = base.push_byte(&params_bb, '}')
		}
	}
	_ = base.push_string(&params_bb, "]}")
	if rpc_write_notification(
		&msg_bb, "textDocument/publishDiagnostics", base.get_builder_string(&params_bb),
	) {
		_ = rpc_message_list_push_copy(out_messages, base.get_builder_string(&msg_bb))
	}
}

@(private = "file")
publish_checked_open_docs :: proc(
	srv: ^Lsp_Server,
	primary_uri: string,
	primary_idx: u32,
	out: ^Rpc_Message_List,
) {
	push_publish_diagnostics(srv, primary_uri, primary_idx, out)
	for i := u32(0); i < srv.open_doc_count; i += 1 {
		doc := srv.open_docs[i]
		if doc.uri == primary_uri {
			continue
		}
		if other_idx, found := incremental.find_workspace_module(&srv.ws, doc.path); found {
			if incremental.get_module_was_checked_last_run(&srv.ws, other_idx) {
				push_publish_diagnostics(srv, doc.uri, other_idx, out)
			}
		}
	}
}

@(private = "file")
push_rpc_result_msg :: proc(
	srv: ^Lsp_Server,
	id: Rpc_Id,
	result_json: string,
	out_messages: ^Rpc_Message_List,
) {
	scratch := base.virtual_arena_allocator(&srv.req_scratch_arena)
	bb: base.Byte_Builder
	base.builder_init(&bb, scratch)
	if rpc_write_result(&bb, id, result_json) {
		_ = rpc_message_list_push_copy(out_messages, base.get_builder_string(&bb))
	}
}

@(private = "file")
push_rpc_error_msg :: proc(
	srv: ^Lsp_Server,
	id: Rpc_Id,
	code: i64,
	msg: string,
	out_messages: ^Rpc_Message_List,
) {
	scratch := base.virtual_arena_allocator(&srv.req_scratch_arena)
	bb: base.Byte_Builder
	base.builder_init(&bb, scratch)
	if rpc_write_error(&bb, id, code, msg) {
		_ = rpc_message_list_push_copy(out_messages, base.get_builder_string(&bb))
	}
}

@(private = "file")
handle_lsp_initialize :: proc(srv: ^Lsp_Server, req: Rpc_Request, out: ^Rpc_Message_List) {
	res := `{"capabilities":{"textDocumentSync":{"openClose":true,"change":1},` +
		`"hoverProvider":true,"completionProvider":{"triggerCharacters":["."]},` +
		`"definitionProvider":true,"codeActionProvider":true,` +
		`"documentFormattingProvider":true},` +
		`"serverInfo":{"name":"exp-lsp","version":"` + SERVER_VERSION + `"}}`
	push_rpc_result_msg(srv, req.id, res, out)
}

@(private = "file")
handle_lsp_did_open :: proc(srv: ^Lsp_Server, req: Rpc_Request, out: ^Rpc_Message_List) {
	params, ok_p := req.params.(json.Object)
	if !ok_p {
		return
	}
	td, ok_td := json_obj_obj(params, "textDocument")
	if !ok_td {
		return
	}
	uri, ok_u := json_obj_str(td, "uri")
	text, ok_t := json_obj_str(td, "text")
	if !(ok_u && ok_t) {
		return
	}
	path_buf: [512]u8
	path := uri_to_workspace_path(uri, path_buf[:])
	_ = register_open_doc(srv, uri, path)
	if !incremental.workspace_set_source(&srv.ws, path, text) {
		return
	}
	scratch := base.virtual_arena_allocator(&srv.req_scratch_arena)
	_, _ = incremental.workspace_check_all(&srv.ws, scratch)
	if idx, found := incremental.find_workspace_module(&srv.ws, path); found {
		publish_checked_open_docs(srv, uri, idx, out)
	}
}

@(private = "file")
apply_change_entry :: proc(
	cur_text: string,
	entry: json.Object,
	alloc: mem.Allocator,
) -> (string, bool) {
	new_txt, ok_t := json_obj_str(entry, "text")
	if !ok_t {
		return cur_text, false
	}
	rng, has_rng := json_obj_obj(entry, "range")
	if !has_rng {
		return new_txt, true
	}
	st_obj, ok_s := json_obj_obj(rng, "start")
	en_obj, ok_e := json_obj_obj(rng, "end")
	if !(ok_s && ok_e) {
		return new_txt, true
	}
	sl, ok0 := json_obj_int(st_obj, "line")
	sc, ok1 := json_obj_int(st_obj, "character")
	el, ok2 := json_obj_int(en_obj, "line")
	ec, ok3 := json_obj_int(en_obj, "character")
	if !(ok0 && ok1 && ok2 && ok3) || sl < 0 || sc < 0 || el < 0 || ec < 0 {
		return cur_text, false
	}
	sb := utf16_pos_to_byte_offset(cur_text, u32(sl), u32(sc))
	eb := utf16_pos_to_byte_offset(cur_text, u32(el), u32(ec))
	if sb > eb || int(eb) > len(cur_text) {
		return cur_text, false
	}
	bb: base.Byte_Builder
	base.builder_init(&bb, alloc)
	ok := base.push_string(&bb, cur_text[:sb]) &&
		base.push_string(&bb, new_txt) && base.push_string(&bb, cur_text[eb:])
	return base.get_builder_string(&bb), ok
}

@(private = "file")
handle_lsp_did_change :: proc(srv: ^Lsp_Server, req: Rpc_Request, out: ^Rpc_Message_List) {
	params, ok_p := req.params.(json.Object)
	if !ok_p {
		return
	}
	td, ok_td := json_obj_obj(params, "textDocument")
	changes, ok_c := json_obj_arr(params, "contentChanges")
	if !(ok_td && ok_c) {
		return
	}
	uri, ok_u := json_obj_str(td, "uri")
	if !ok_u {
		return
	}
	path_buf: [512]u8
	path := uri_to_workspace_path(uri, path_buf[:])
	_ = register_open_doc(srv, uri, path)
	cur_text := ""
	if existing_idx, found := incremental.find_workspace_module(&srv.ws, path); found {
		cur_text = srv.ws.modules[existing_idx].source
	}
	req_alloc := base.virtual_arena_allocator(&srv.req_arena)
	for ch_val in changes {
		if ch_obj, is_obj := ch_val.(json.Object); is_obj {
			next_txt, ok_ap := apply_change_entry(cur_text, ch_obj, req_alloc)
			if ok_ap {
				cur_text = next_txt
			}
		}
	}
	if !incremental.workspace_set_source(&srv.ws, path, cur_text) {
		return
	}
	scratch := base.virtual_arena_allocator(&srv.req_scratch_arena)
	_, _ = incremental.workspace_check_all(&srv.ws, scratch)
	if idx, found := incremental.find_workspace_module(&srv.ws, path); found {
		publish_checked_open_docs(srv, uri, idx, out)
	}
}

@(private = "file")
handle_lsp_did_close :: proc(srv: ^Lsp_Server, req: Rpc_Request, out: ^Rpc_Message_List) {
	params, ok_p := req.params.(json.Object)
	if !ok_p {
		return
	}
	td, ok_td := json_obj_obj(params, "textDocument")
	if !ok_td {
		return
	}
	uri, ok_u := json_obj_str(td, "uri")
	if !ok_u {
		return
	}
	unregister_open_doc(srv, uri)
	push_publish_diagnostics(srv, uri, incremental.INVALID_WORKSPACE_MOD, out)
}

@(private = "file")
extract_doc_and_offset :: proc(
	srv: ^Lsp_Server,
	req: Rpc_Request,
) -> (uri: string, mod_idx: u32, offset_bytes: u32, ok: bool) {
	params, ok_p := req.params.(json.Object)
	if !ok_p {
		return "", 0, 0, false
	}
	td, ok_td := json_obj_obj(params, "textDocument")
	pos_obj, ok_pos := json_obj_obj(params, "position")
	if !(ok_td && ok_pos) {
		return "", 0, 0, false
	}
	u, ok_u := json_obj_str(td, "uri")
	ln, ok_l := json_obj_int(pos_obj, "line")
	ch, ok_c := json_obj_int(pos_obj, "character")
	if !(ok_u && ok_l && ok_c) || ln < 0 || ch < 0 {
		return "", 0, 0, false
	}
	path_buf: [512]u8
	path := uri_to_workspace_path(u, path_buf[:])
	idx, found := incremental.find_workspace_module(&srv.ws, path)
	if !found {
		return u, 0, 0, false
	}
	off := utf16_pos_to_byte_offset(srv.ws.modules[idx].source, u32(ln), u32(ch))
	return u, idx, off, true
}

@(private = "file")
handle_lsp_hover :: proc(srv: ^Lsp_Server, req: Rpc_Request, out: ^Rpc_Message_List) {
	_, mod_idx, off, ok := extract_doc_and_offset(srv, req)
	if !ok {
		push_rpc_result_msg(srv, req.id, "null", out)
		return
	}
	comp := base.virtual_arena_allocator(&srv.req_comp_arena)
	scratch := base.virtual_arena_allocator(&srv.req_scratch_arena)
	sig_bb, res_bb: base.Byte_Builder
	base.builder_init(&sig_bb, scratch)
	base.builder_init(&res_bb, scratch)
	sp, found := lsp_query_hover(&srv.ws, mod_idx, off, comp, scratch, &sig_bb)
	if !found || sig_bb.len_bytes == 0 {
		push_rpc_result_msg(srv, req.id, "null", out)
		return
	}
	md_bb: base.Byte_Builder
	base.builder_init(&md_bb, scratch)
	_ = base.push_string(&md_bb, "```exp\n")
	_ = base.push_bytes(&md_bb, base.get_bytes(&sig_bb))
	_ = base.push_string(&md_bb, "\n```")
	_ = base.push_string(&res_bb, "{\"contents\":{\"kind\":\"markdown\",\"value\":")
	_ = base.push_json_string(&res_bb, base.get_builder_string(&md_bb))
	_ = base.push_byte(&res_bb, '}')
	if sp.end_bytes > sp.start_bytes {
		_ = base.push_string(&res_bb, ",\"range\":")
		_ = push_lsp_range(&res_bb, srv.ws.modules[mod_idx].source, sp)
	}
	_ = base.push_byte(&res_bb, '}')
	push_rpc_result_msg(srv, req.id, base.get_builder_string(&res_bb), out)
}

@(private = "file")
handle_lsp_completion :: proc(srv: ^Lsp_Server, req: Rpc_Request, out: ^Rpc_Message_List) {
	_, mod_idx, off, ok := extract_doc_and_offset(srv, req)
	if !ok {
		push_rpc_result_msg(srv, req.id, "{\"isIncomplete\":false,\"items\":[]}", out)
		return
	}
	comp := base.virtual_arena_allocator(&srv.req_comp_arena)
	scratch := base.virtual_arena_allocator(&srv.req_scratch_arena)
	res_bb: base.Byte_Builder
	base.builder_init(&res_bb, scratch)
	if !lsp_query_completion_json(&srv.ws, mod_idx, off, comp, scratch, &res_bb) {
		push_rpc_result_msg(srv, req.id, "{\"isIncomplete\":false,\"items\":[]}", out)
		return
	}
	push_rpc_result_msg(srv, req.id, base.get_builder_string(&res_bb), out)
}

@(private = "file")
resolve_target_uri_and_source :: proc(
	srv: ^Lsp_Server,
	cur_uri: string,
	cur_mod_idx: u32,
	tgt: Lsp_Def_Target,
	uri_bb: ^base.Byte_Builder,
) -> (string, string, base.Byte_Span) {
	cur_mod := &srv.ws.modules[cur_mod_idx]
	if tgt.origin_id == cur_mod.module_id || tgt.origin_id == 0 {
		return cur_uri, cur_mod.source, tgt.span
	}
	for i := u32(0); i < srv.ws.module_count; i += 1 {
		m := &srv.ws.modules[i]
		if m.module_id != tgt.origin_id {
			continue
		}
		target_uri := ""
		if open_uri, found := find_open_doc_uri_by_path(srv, m.path); found {
			target_uri = open_uri
		} else {
			_ = base.push_string(uri_bb, "file://")
			if len(m.path) == 0 || m.path[0] != '/' {
				_ = base.push_byte(uri_bb, '/')
			}
			_ = base.push_string(uri_bb, m.path)
			target_uri = base.get_builder_string(uri_bb)
		}
		sp := tgt.span
		if sp.end_bytes <= sp.start_bytes && len(tgt.sym_name) > 0 {
			if pos := strings.index(m.source, tgt.sym_name); pos >= 0 {
				sp = base.make_byte_span(u32(pos), u32(pos + len(tgt.sym_name)))
			}
		}
		return target_uri, m.source, sp
	}
	return cur_uri, cur_mod.source, tgt.span
}

@(private = "file")
handle_lsp_definition :: proc(srv: ^Lsp_Server, req: Rpc_Request, out: ^Rpc_Message_List) {
	uri, mod_idx, off, ok := extract_doc_and_offset(srv, req)
	if !ok {
		push_rpc_result_msg(srv, req.id, "null", out)
		return
	}
	comp := base.virtual_arena_allocator(&srv.req_comp_arena)
	scratch := base.virtual_arena_allocator(&srv.req_scratch_arena)
	tgt := lsp_query_definition(&srv.ws, mod_idx, off, comp, scratch)
	if !tgt.found {
		push_rpc_result_msg(srv, req.id, "null", out)
		return
	}
	uri_bb, res_bb: base.Byte_Builder
	base.builder_init(&uri_bb, scratch)
	base.builder_init(&res_bb, scratch)
	tgt_uri, tgt_src, tgt_span := resolve_target_uri_and_source(srv, uri, mod_idx, tgt, &uri_bb)
	_ = base.push_string(&res_bb, "{\"uri\":")
	_ = base.push_json_string(&res_bb, tgt_uri)
	_ = base.push_string(&res_bb, ",\"range\":")
	_ = push_lsp_range(&res_bb, tgt_src, tgt_span)
	_ = base.push_byte(&res_bb, '}')
	push_rpc_result_msg(srv, req.id, base.get_builder_string(&res_bb), out)
}

@(private = "file")
push_code_action_entry :: proc(
	bb: ^base.Byte_Builder,
	uri: string,
	source: string,
	title: string,
	edits: []base.Text_Edit,
	first: ^bool,
) {
	if len(edits) == 0 {
		return
	}
	if !first^ {
		_ = base.push_byte(bb, ',')
	}
	first^ = false
	_ = base.push_string(bb, "{\"title\":")
	_ = base.push_json_string(bb, title)
	_ = base.push_string(bb, ",\"kind\":\"quickfix\",\"isPreferred\":true,\"edit\":{\"changes\":{")
	_ = base.push_json_string(bb, uri)
	_ = base.push_string(bb, ":[")
	for ed, i in edits {
		if i > 0 {
			_ = base.push_byte(bb, ',')
		}
		_ = base.push_string(bb, "{\"range\":")
		_ = push_lsp_range(bb, source, ed.span)
		_ = base.push_string(bb, ",\"newText\":")
		_ = base.push_json_string(bb, ed.replacement)
		_ = base.push_byte(bb, '}')
	}
	_ = base.push_string(bb, "]}}}")
}

@(private = "file")
extract_optional_range_bytes :: proc(params: json.Object, source: string) -> (u32, u32, bool) {
	rng, has_rng := json_obj_obj(params, "range")
	if !has_rng {
		return 0, u32(len(source)), false
	}
	st, ok_s := json_obj_obj(rng, "start")
	en, ok_e := json_obj_obj(rng, "end")
	if !(ok_s && ok_e) {
		return 0, u32(len(source)), false
	}
	sl, ok0 := json_obj_int(st, "line")
	sc, ok1 := json_obj_int(st, "character")
	el, ok2 := json_obj_int(en, "line")
	ec, ok3 := json_obj_int(en, "character")
	if !(ok0 && ok1 && ok2 && ok3) || sl < 0 || sc < 0 || el < 0 || ec < 0 {
		return 0, u32(len(source)), false
	}
	return utf16_pos_to_byte_offset(source, u32(sl), u32(sc)),
		utf16_pos_to_byte_offset(source, u32(el), u32(ec)), true
}

@(private = "file")
handle_lsp_code_action :: proc(srv: ^Lsp_Server, req: Rpc_Request, out: ^Rpc_Message_List) {
	params, ok_p := req.params.(json.Object)
	if !ok_p {
		push_rpc_result_msg(srv, req.id, "[]", out)
		return
	}
	td, ok_td := json_obj_obj(params, "textDocument")
	if !ok_td {
		push_rpc_result_msg(srv, req.id, "[]", out)
		return
	}
	uri, ok_u := json_obj_str(td, "uri")
	if !ok_u {
		push_rpc_result_msg(srv, req.id, "[]", out)
		return
	}
	path_buf: [512]u8
	path := uri_to_workspace_path(uri, path_buf[:])
	mod_idx, found := incremental.find_workspace_module(&srv.ws, path)
	if !found {
		push_rpc_result_msg(srv, req.id, "[]", out)
		return
	}
	scratch := base.virtual_arena_allocator(&srv.req_scratch_arena)
	src := srv.ws.modules[mod_idx].source
	req_s, req_e, has_rng := extract_optional_range_bytes(params, src)
	diags: base.Diag_List
	build_doc_diags_with_edits(srv, mod_idx, &diags, scratch)
	res_bb: base.Byte_Builder
	base.builder_init(&res_bb, scratch)
	_ = base.push_byte(&res_bb, '[')
	first := true
	for dg in base.get_diagnostics(&diags) {
		if len(dg.edits) == 0 {
			continue
		}
		if has_rng && (dg.span.end_bytes < req_s || dg.span.start_bytes > req_e) {
			continue
		}
		title := dg.message if len(dg.message) > 0 else "Apply Exp quick fix"
		if dg.code == .E0035_Unused_Variable {
			title = "Prefix unused variable with '_'"
		}
		push_code_action_entry(&res_bb, uri, src, title, dg.edits, &first)
	}
	_ = base.push_byte(&res_bb, ']')
	push_rpc_result_msg(srv, req.id, base.get_builder_string(&res_bb), out)
}

@(private = "file")
handle_lsp_formatting :: proc(srv: ^Lsp_Server, req: Rpc_Request, out: ^Rpc_Message_List) {
	params, ok_p := req.params.(json.Object)
	if !ok_p {
		push_rpc_result_msg(srv, req.id, "[]", out)
		return
	}
	td, ok_td := json_obj_obj(params, "textDocument")
	if !ok_td {
		push_rpc_result_msg(srv, req.id, "[]", out)
		return
	}
	uri, ok_u := json_obj_str(td, "uri")
	if !ok_u {
		push_rpc_result_msg(srv, req.id, "[]", out)
		return
	}
	path_buf: [512]u8
	path := uri_to_workspace_path(uri, path_buf[:])
	mod_idx, found := incremental.find_workspace_module(&srv.ws, path)
	if !found {
		push_rpc_result_msg(srv, req.id, "[]", out)
		return
	}
	comp := base.virtual_arena_allocator(&srv.req_comp_arena)
	scratch := base.virtual_arena_allocator(&srv.req_scratch_arena)
	src := srv.ws.modules[mod_idx].source
	formatted, fmt_ok := exp_fmt.format_source(src, comp, scratch)
	if !fmt_ok || formatted == src {
		push_rpc_result_msg(srv, req.id, "[]", out)
		return
	}
	full_span := base.make_byte_span(0, u32(len(src)))
	res_bb: base.Byte_Builder
	base.builder_init(&res_bb, scratch)
	_ = base.push_string(&res_bb, "[{\"range\":")
	_ = push_lsp_range(&res_bb, src, full_span)
	_ = base.push_string(&res_bb, ",\"newText\":")
	_ = base.push_json_string(&res_bb, formatted)
	_ = base.push_string(&res_bb, "}]")
	push_rpc_result_msg(srv, req.id, base.get_builder_string(&res_bb), out)
}

@(private = "file")
dispatch_lsp_method :: proc(srv: ^Lsp_Server, req: Rpc_Request, out: ^Rpc_Message_List) {
	m := req.method
	if m == "initialize" {
		handle_lsp_initialize(srv, req, out)
	} else if m == "initialized" {
		srv.initialized = true
	} else if m == "textDocument/didOpen" {
		handle_lsp_did_open(srv, req, out)
	} else if m == "textDocument/didChange" {
		handle_lsp_did_change(srv, req, out)
	} else if m == "textDocument/didClose" {
		handle_lsp_did_close(srv, req, out)
	} else if m == "textDocument/hover" {
		handle_lsp_hover(srv, req, out)
	} else if m == "textDocument/completion" {
		handle_lsp_completion(srv, req, out)
	} else if m == "textDocument/definition" {
		handle_lsp_definition(srv, req, out)
	} else if m == "textDocument/codeAction" {
		handle_lsp_code_action(srv, req, out)
	} else if m == "textDocument/formatting" {
		handle_lsp_formatting(srv, req, out)
	} else if m == "shutdown" {
		srv.shutdown_seen = true
		push_rpc_result_msg(srv, req.id, "null", out)
	} else if m == "exit" {
		srv.should_exit = true
		srv.exit_code = 0 if srv.shutdown_seen else 1
	} else if req.has_id {
		push_rpc_error_msg(srv, req.id, RPC_ERR_METHOD_NOT_FOUND, "method not found", out)
	}
}

lsp_handle_message :: proc(
	srv: ^Lsp_Server,
	msg_json: string,
	out_messages: ^Rpc_Message_List,
) -> bool {
	assert(srv != nil && srv.ready)
	assert(out_messages != nil)
	defer {
		base.virtual_arena_reset(&srv.req_scratch_arena)
		base.virtual_arena_reset(&srv.req_comp_arena)
		base.virtual_arena_reset(&srv.req_arena)
		base.virtual_arena_decommit_unused(&srv.req_scratch_arena)
		base.virtual_arena_decommit_unused(&srv.req_comp_arena)
		base.virtual_arena_decommit_unused(&srv.req_arena)
	}
	req_alloc := base.virtual_arena_allocator(&srv.req_arena)
	req, err_code, err_msg := rpc_parse_request(msg_json, req_alloc)
	if err_code != 0 {
		push_rpc_error_msg(srv, req.id, err_code, err_msg, out_messages)
		return false
	}
	dispatch_lsp_method(srv, req, out_messages)
	return true
}

run_lsp_stdio :: proc(macro_cb: Macro_Diag_Callback = nil, macro_ud: rawptr = nil) -> int {
	io_arena: base.Virtual_Arena
	if base.virtual_arena_init(&io_arena, LSP_IO_ARENA_RESERVE) != nil {
		return 1
	}
	defer base.virtual_arena_destroy(&io_arena)

	heap_alloc := runtime.default_allocator()
	srv: Lsp_Server
	if !lsp_server_init(&srv, heap_alloc, heap_alloc) {
		return 1
	}
	defer lsp_server_destroy(&srv)
	if macro_cb != nil {
		lsp_server_set_macro_callback(&srv, macro_cb, macro_ud)
	}

	reader: Stdio_Reader
	stdio_reader_init(&reader, os.stdin)
	io_alloc := base.virtual_arena_allocator(&io_arena)
	for !srv.should_exit {
		base.virtual_arena_reset(&io_arena)
		base.virtual_arena_decommit_unused(&io_arena)
		in_buf: base.Byte_Builder
		base.builder_init(&in_buf, io_alloc, MAX_RPC_FRAME_BYTES)
		framing, got_msg := stdio_read_message(&reader, &in_buf)
		if !got_msg {
			break
		}
		out_msgs: Rpc_Message_List
		rpc_message_list_init(&out_msgs, io_alloc)
		_ = lsp_handle_message(&srv, base.get_builder_string(&in_buf), &out_msgs)
		for reply in rpc_message_list_slice(&out_msgs) {
			if !stdio_write_message(os.stdout, transmute([]u8)reply, framing, io_alloc) {
				return 1
			}
		}
	}
	return srv.exit_code
}
