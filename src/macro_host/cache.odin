package macro_host

import "core:mem"
import "core:slice"
import "core:strings"
import "exp:base"

Macro_Cache_Key :: struct {
	abi_version:  u32,
	phase:        Macro_Phase,
	wasm_sha256:  [32]u8,
	entry_hash:   u64,
	target_cfg_h: u64,
	input_ast_h:  u64,
	sema_deps_h:  u64,
	cap_inputs_h: u64,
}

Macro_Cache_Entry :: struct {
	key:        Macro_Cache_Key,
	response:   Macro_Response,
	read_files: []Read_File_Dep,
}

Macro_Cache :: struct {
	alloc:   mem.Allocator,
	entries: [dynamic]Macro_Cache_Entry,
}

macro_cache_init :: proc(c: ^Macro_Cache, alloc: mem.Allocator) {
	assert(c != nil)
	c^ = Macro_Cache{
		alloc   = alloc,
		entries = make([dynamic]Macro_Cache_Entry, alloc),
	}
}

macro_cache_destroy :: proc(c: ^Macro_Cache) {
	assert(c != nil)
	delete(c.entries)
	c^ = {}
}

hash_target_config :: proc(cfg: ^Target_Config, scratch: mem.Allocator) -> u64 {
	h := u64(14695981039346656037)
	b := [2]u8{u8(cfg.backend), u8(cfg.profile)}
	h = fnv64_update(h, b[:])
	if len(cfg.cfg) == 0 {
		return h
	}
	idxs := make([]int, len(cfg.cfg), scratch)
	defer delete(idxs, scratch)
	for i := 0; i < len(cfg.cfg); i += 1 {
		idxs[i] = i
	}
	for i := 1; i < len(idxs); i += 1 {
		cur := idxs[i]
		j := i - 1
		for j >= 0 && cfg.cfg[idxs[j]].key > cfg.cfg[cur].key {
			idxs[j + 1] = idxs[j]
			j -= 1
		}
		idxs[j + 1] = cur
	}
	for idx in idxs {
		kv := cfg.cfg[idx]
		h = fnv64_str(h, kv.key)
		sep := [1]u8{'='}
		h = fnv64_update(h, sep[:])
		h = fnv64_str(h, kv.val)
		nl := [1]u8{0}
		h = fnv64_update(h, nl[:])
	}
	return h
}

hash_wire_ast_span_insensitive :: proc(
	nodes: []Wire_Node,
	children: []u32,
	mattrs: []Wire_Member_Attr,
	invoke_args_src: string,
) -> u64 {
	h := u64(14695981039346656037)
	h = fnv64_str(h, invoke_args_src)
	for n in nodes {
		hdr := [7]u8{
			n.kind,
			u8(n.flags), u8(n.flags >> 8),
			u8(n.aux_u32), u8(n.aux_u32 >> 8), u8(n.aux_u32 >> 16), u8(n.aux_u32 >> 24),
		}
		h = fnv64_update(h, hdr[:])
		h = fnv64_str(h, n.text)
		iv := transmute([8]u8)n.int_val
		fv := transmute([8]u8)n.float_val
		h = fnv64_update(h, iv[:])
		h = fnv64_update(h, fv[:])
		cl := [4]u8{
			u8(n.child_len), u8(n.child_len >> 8), u8(n.child_len >> 16), u8(n.child_len >> 24),
		}
		h = fnv64_update(h, cl[:])
	}
	for ch in children {
		cb := [4]u8{u8(ch), u8(ch >> 8), u8(ch >> 16), u8(ch >> 24)}
		h = fnv64_update(h, cb[:])
	}
	for ma in mattrs {
		h = fnv64_str(h, ma.attr_name)
		h = fnv64_str(h, ma.args_src)
	}
	return h
}

make_macro_cache_key :: proc(
	phase: Macro_Phase,
	wasm_sha256: [32]u8,
	entry_name: string,
	target_cfg_h: u64,
	input_ast_h: u64,
	sema_deps_h: u64,
	cap_inputs_h: u64,
) -> Macro_Cache_Key {
	return Macro_Cache_Key{
		abi_version  = MACRO_ABI_VERSION,
		phase        = phase,
		wasm_sha256  = wasm_sha256,
		entry_hash   = fnv64_str(0, entry_name),
		target_cfg_h = target_cfg_h,
		input_ast_h  = input_ast_h,
		sema_deps_h  = sema_deps_h,
		cap_inputs_h = cap_inputs_h,
	}
}

macro_cache_lookup :: proc(
	c: ^Macro_Cache,
	key: Macro_Cache_Key,
	counters: ^base.Work_Counters,
) -> (Macro_Response, []Read_File_Dep, bool) {
	if c == nil {
		return {}, nil, false
	}
	for entry in c.entries {
		if entry.key == key {
			if counters != nil {
				counters.macro_cache_hits += 1
			}
			return entry.response, entry.read_files, true
		}
	}
	return {}, nil, false
}

@(private = "file")
clone_str_slice :: proc(src: []string, alloc: mem.Allocator) -> []string {
	if len(src) == 0 {
		return nil
	}
	out := make([]string, len(src), alloc)
	for s, i in src {
		out[i], _ = strings.clone(s, alloc)
	}
	return out
}

@(private = "file")
clone_macro_response :: proc(src: ^Macro_Response, alloc: mem.Allocator) -> Macro_Response {
	dst := Macro_Response{
		action           = src.action,
		hygiene          = src.hygiene,
		def_site_idents  = clone_str_slice(src.def_site_idents, alloc),
		call_site_idents = clone_str_slice(src.call_site_idents, alloc),
		hygienic_imports = clone_str_slice(src.hygienic_imports, alloc),
	}
	dst.replacement_src, _ = strings.clone(src.replacement_src, alloc)
	if len(src.appended_decls) > 0 {
		decls := make([]Wire_Emitted_Decl, len(src.appended_decls), alloc)
		for d, i in src.appended_decls {
			ds, _ := strings.clone(d.source, alloc)
			decls[i] = Wire_Emitted_Decl{
				source           = ds,
				hygiene          = d.hygiene,
				def_site_idents  = clone_str_slice(d.def_site_idents, alloc),
				call_site_idents = clone_str_slice(d.call_site_idents, alloc),
			}
		}
		dst.appended_decls = decls
	}
	if len(src.diagnostics) > 0 {
		diags := make([]Wire_Diag, len(src.diagnostics), alloc)
		for d, i in src.diagnostics {
			dc, _ := strings.clone(d.code, alloc)
			dm, _ := strings.clone(d.msg, alloc)
			fixes: []Wire_Text_Edit
			if len(d.fixes) > 0 {
				fixes = make([]Wire_Text_Edit, len(d.fixes), alloc)
				for f, j in d.fixes {
					fr, _ := strings.clone(f.replacement, alloc)
					fixes[j] = Wire_Text_Edit{
						span_start  = f.span_start,
						span_end    = f.span_end,
						replacement = fr,
					}
				}
			}
			diags[i] = Wire_Diag{
				severity   = d.severity,
				code       = dc,
				span_start = d.span_start,
				span_end   = d.span_end,
				msg        = dm,
				fixes      = fixes,
			}
		}
		dst.diagnostics = diags
	}
	return dst
}

macro_cache_store :: proc(
	c: ^Macro_Cache,
	key: Macro_Cache_Key,
	resp: ^Macro_Response,
	read_files: []Read_File_Dep,
) {
	if c == nil || resp == nil {
		return
	}
	if len(c.entries) >= 4096 {
		clear(&c.entries)
	}
	rf_copy := slice.clone(read_files, c.alloc)
	append(&c.entries, Macro_Cache_Entry{
		key        = key,
		response   = clone_macro_response(resp, c.alloc),
		read_files = rf_copy,
	})
}
