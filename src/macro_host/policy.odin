package macro_host

import "core:crypto/sha2"
import "core:mem"
import "core:os"
import "core:strconv"
import "core:strings"
import "exp:base"

Capability_Flag :: enum u8 {
	Read_Files,
	Read_Env,
}

Capability_Set :: bit_set[Capability_Flag; u8]

Package_Permissions :: struct {
	module_name:      string,
	caps:             Capability_Set,
	read_files_globs: []string,
	read_env_globs:   []string,
}

Lock_Entry :: struct {
	module_name: string,
	artifact:    string,
	sha256_hex:  string,
	abi_version: u32,
	caps:        Capability_Set,
}

Project_Policy :: struct {
	target:                 Target_Config,
	fuel_limit:             u64,
	memory_limit_bytes:     u32,
	allow_local_odin_build: bool,
	safe_mode:              bool,
	workspace_root:         string,
	permissions:            []Package_Permissions,
	lock_entries:           []Lock_Entry,
}

default_project_policy :: proc(workspace_root: string = "") -> Project_Policy {
	return Project_Policy{
		target                 = Target_Config{backend = .Js, profile = .Debug},
		fuel_limit             = base.DEFAULT_MACRO_FUEL,
		memory_limit_bytes     = base.DEFAULT_MACRO_MEMORY_BYTES,
		allow_local_odin_build = true,
		safe_mode              = false,
		workspace_root         = workspace_root,
	}
}

sha256_bytes :: proc(data: []u8) -> [32]u8 {
	ctx: sha2.Context_256
	sha2.init_256(&ctx)
	sha2.update(&ctx, data)
	digest: [32]u8
	sha2.final(&ctx, digest[:])
	return digest
}

sha256_hex :: proc(digest: [32]u8, alloc: mem.Allocator) -> string {
	hex := "0123456789abcdef"
	buf, err := make([]u8, 64, alloc)
	if err != nil {
		return ""
	}
	for b, i in digest {
		buf[i * 2] = hex[b >> 4]
		buf[i * 2 + 1] = hex[b & 0x0F]
	}
	return string(buf)
}

fnv64_update :: proc(h: u64, data: []u8) -> u64 {
	acc := h if h != 0 else u64(14695981039346656037)
	for b in data {
		acc ~= u64(b)
		acc *= 1099511628211
	}
	return acc
}

fnv64_str :: proc(h: u64, s: string) -> u64 {
	return fnv64_update(h, transmute([]u8)s)
}

@(private = "file")
toml_strip_comment :: proc(line: string) -> string {
	in_str := false
	for i := 0; i < len(line); i += 1 {
		c := line[i]
		if c == '"' && (i == 0 || line[i - 1] != '\\') {
			in_str = !in_str
		} else if c == '#' && !in_str {
			return strings.trim_space(line[:i])
		}
	}
	return strings.trim_space(line)
}

@(private = "file")
toml_unquote :: proc(raw: string, alloc: mem.Allocator) -> string {
	s := strings.trim_space(raw)
	if len(s) >= 2 && s[0] == '"' && s[len(s) - 1] == '"' {
		s = s[1 : len(s) - 1]
	}
	res, _ := strings.clone(s, alloc)
	return res
}

@(private = "file")
toml_parse_str_array :: proc(raw: string, alloc: mem.Allocator) -> []string {
	s := strings.trim_space(raw)
	if len(s) < 2 || s[0] != '[' || s[len(s) - 1] != ']' {
		return nil
	}
	inner := strings.trim_space(s[1 : len(s) - 1])
	if len(inner) == 0 {
		return nil
	}
	out := make([dynamic]string, alloc)
	i := 0
	for i < len(inner) {
		for i < len(inner) && (inner[i] == ' ' || inner[i] == '\t' || inner[i] == ',') {
			i += 1
		}
		if i >= len(inner) {
			break
		}
		if inner[i] == '"' {
			start := i + 1
			i += 1
			for i < len(inner) && inner[i] != '"' {
				i += 1
			}
			item, _ := strings.clone(inner[start:i], alloc)
			append(&out, item)
			if i < len(inner) {
				i += 1
			}
		} else {
			start := i
			for i < len(inner) && inner[i] != ',' {
				i += 1
			}
			append(&out, toml_unquote(inner[start:i], alloc))
		}
	}
	return out[:]
}

@(private = "file")
parse_cap_set :: proc(items: []string) -> Capability_Set {
	cs: Capability_Set
	for item in items {
		if item == "read_files" {
			cs += {.Read_Files}
		} else if item == "read_env" {
			cs += {.Read_Env}
		}
	}
	return cs
}

@(private = "file")
parse_u64_underscores :: proc(raw: string) -> (u64, bool) {
	buf: [64]u8
	n := 0
	for i := 0; i < len(raw) && n < len(buf); i += 1 {
		c := raw[i]
		if c == '_' || c == ' ' || c == '\t' {
			continue
		}
		buf[n] = c
		n += 1
	}
	return strconv.parse_u64(string(buf[:n]))
}

@(private = "file")
apply_exp_toml_kv :: proc(
	pol: ^Project_Policy,
	section: string,
	perm_idx: int,
	perms: ^[dynamic]Package_Permissions,
	cfgs: ^[dynamic]Config_KV,
	key: string,
	val: string,
	alloc: mem.Allocator,
) {
	if section == "target" {
		v := toml_unquote(val, alloc)
		if key == "backend" {
			pol.target.backend = .C if v == "c" else .Js
		} else if key == "profile" {
			pol.target.profile = .Release if v == "release" else .Debug
		} else {
			k, _ := strings.clone(key, alloc)
			append(cfgs, Config_KV{key = k, val = v})
		}
		return
	}
	if section == "macros" {
		if key == "fuel_limit" {
			if n, ok := parse_u64_underscores(val); ok && n > 0 {
				pol.fuel_limit = min(n, base.MAX_MACRO_FUEL)
			}
		} else if key == "memory_limit_mb" {
			if n, ok := parse_u64_underscores(val); ok && n > 0 {
				bytes := u32(min(n * 1024 * 1024, u64(base.MAX_MACRO_MEMORY_BYTES)))
				pol.memory_limit_bytes = max(bytes, u32(65536))
			}
		} else if key == "allow_local_odin_build" {
			pol.allow_local_odin_build = (strings.trim_space(val) == "true")
		}
		return
	}
	if perm_idx >= 0 && perm_idx < len(perms) {
		p := &perms[perm_idx]
		if key == "capabilities" {
			p.caps = parse_cap_set(toml_parse_str_array(val, alloc))
		} else if key == "read_files" {
			p.read_files_globs = toml_parse_str_array(val, alloc)
		} else if key == "read_env" {
			p.read_env_globs = toml_parse_str_array(val, alloc)
		}
	}
}

parse_exp_toml :: proc(
	pol: ^Project_Policy,
	text: string,
	alloc: mem.Allocator,
) {
	assert(pol != nil)
	perms := make([dynamic]Package_Permissions, alloc)
	cfgs := make([dynamic]Config_KV, alloc)
	section := ""
	perm_idx := -1
	rest := text
	for len(rest) > 0 {
		line: string
		if nl := strings.index_byte(rest, '\n'); nl >= 0 {
			line = rest[:nl]
			rest = rest[nl + 1:]
		} else {
			line = rest
			rest = ""
		}
		clean := toml_strip_comment(line)
		if len(clean) == 0 {
			continue
		}
		if clean[0] == '[' && clean[len(clean) - 1] == ']' {
			hdr := strings.trim_space(clean[1 : len(clean) - 1])
			perm_idx = -1
			if strings.has_prefix(hdr, "macros.permissions.") {
				mod_raw := hdr[len("macros.permissions."):]
				mod_name := toml_unquote(mod_raw, alloc)
				section = "perm"
				perm_idx = len(perms)
				append(&perms, Package_Permissions{module_name = mod_name})
			} else {
				section = hdr
			}
			continue
		}
		eq := strings.index_byte(clean, '=')
		if eq < 0 {
			continue
		}
		key := strings.trim_space(clean[:eq])
		val := strings.trim_space(clean[eq + 1:])
		apply_exp_toml_kv(pol, section, perm_idx, &perms, &cfgs, key, val, alloc)
	}
	pol.permissions = perms[:]
	pol.target.cfg = cfgs[:]
}

parse_macro_lock :: proc(
	pol: ^Project_Policy,
	text: string,
	alloc: mem.Allocator,
) {
	assert(pol != nil)
	entries := make([dynamic]Lock_Entry, alloc)
	cur := -1
	rest := text
	for len(rest) > 0 {
		line: string
		if nl := strings.index_byte(rest, '\n'); nl >= 0 {
			line = rest[:nl]
			rest = rest[nl + 1:]
		} else {
			line = rest
			rest = ""
		}
		clean := toml_strip_comment(line)
		if len(clean) == 0 {
			continue
		}
		if clean == "[[macro_package]]" {
			cur = len(entries)
			append(&entries, Lock_Entry{abi_version = MACRO_ABI_VERSION})
			continue
		}
		if cur < 0 {
			continue
		}
		eq := strings.index_byte(clean, '=')
		if eq < 0 {
			continue
		}
		key := strings.trim_space(clean[:eq])
		val := strings.trim_space(clean[eq + 1:])
		e := &entries[cur]
		if key == "module" {
			e.module_name = toml_unquote(val, alloc)
		} else if key == "artifact" {
			e.artifact = toml_unquote(val, alloc)
		} else if key == "sha256" {
			e.sha256_hex = toml_unquote(val, alloc)
		} else if key == "abi_version" {
			if n, ok := parse_u64_underscores(val); ok {
				e.abi_version = u32(n)
			}
		} else if key == "capabilities" {
			e.caps = parse_cap_set(toml_parse_str_array(val, alloc))
		}
	}
	pol.lock_entries = entries[:]
}

format_macro_lock :: proc(entries: []Lock_Entry, out: ^base.Byte_Builder) {
	num_buf: [32]u8
	for e in entries {
		base.push_string(out, "[[macro_package]]\nmodule = \"")
		base.push_string(out, e.module_name)
		base.push_string(out, "\"\nartifact = \"")
		base.push_string(out, e.artifact)
		base.push_string(out, "\"\nsha256 = \"")
		base.push_string(out, e.sha256_hex)
		base.push_string(out, "\"\nabi_version = ")
		base.push_string(out, format_u32_buf(e.abi_version, num_buf[:]))
		base.push_string(out, "\ncapabilities = [")
		first := true
		if .Read_Files in e.caps {
			base.push_string(out, "\"read_files\"")
			first = false
		}
		if .Read_Env in e.caps {
			if !first {
				base.push_string(out, ", ")
			}
			base.push_string(out, "\"read_env\"")
		}
		base.push_string(out, "]\n\n")
	}
}

glob_match :: proc(pattern: string, text: string) -> bool {
	return glob_match_rec(pattern, text, 0, 0)
}

@(private = "file")
glob_match_rec :: proc(p: string, t: string, pi: int, ti: int) -> bool {
	i := pi
	j := ti
	for i < len(p) {
		if i + 1 < len(p) && p[i] == '*' && p[i + 1] == '*' {
			ni := i + 2
			if ni < len(p) && p[ni] == '/' {
				ni += 1
			}
			for k := j; k <= len(t); k += 1 {
				if glob_match_rec(p, t, ni, k) {
					return true
				}
			}
			return false
		}
		if p[i] == '*' {
			for k := j; k <= len(t); k += 1 {
				if k > j && t[k - 1] == '/' {
					break
				}
				if glob_match_rec(p, t, i + 1, k) {
					return true
				}
			}
			return false
		}
		if j >= len(t) {
			return false
		}
		if p[i] == '?' && t[j] != '/' {
			i += 1
			j += 1
		} else if p[i] == t[j] {
			i += 1
			j += 1
		} else {
			return false
		}
	}
	return j == len(t)
}

verify_artifact_integrity :: proc(
	pol: ^Project_Policy,
	module_name: string,
	artifact_rel: string,
	wasm_bytes: []u8,
	scratch: mem.Allocator,
) -> (bool, [32]u8, string) {
	digest := sha256_bytes(wasm_bytes)
	if pol == nil || len(pol.lock_entries) == 0 {
		return true, digest, ""
	}
	actual := sha256_hex(digest, scratch)
	for entry in pol.lock_entries {
		if entry.module_name == module_name ||
			(len(artifact_rel) > 0 && entry.artifact == artifact_rel) {
			if entry.sha256_hex != actual {
				return false, digest, "macro artifact SHA-256 mismatch against exp.macros.lock"
			}
			return true, digest, ""
		}
	}
	return true, digest, ""
}

@(private = "file")
lookup_pkg_perms :: proc(pol: ^Project_Policy, module_name: string) -> (Package_Permissions, bool) {
	if pol == nil {
		return {}, false
	}
	for p in pol.permissions {
		if p.module_name == module_name {
			return p, true
		}
	}
	return {}, false
}

@(private = "file")
rel_path_is_clean :: proc(rel: string) -> bool {
	if len(rel) == 0 || rel[0] == '/' || rel[0] == '\\' {
		return false
	}
	if len(rel) >= 2 && rel[1] == ':' {
		return false
	}
	for i := 0; i < len(rel); i += 1 {
		if rel[i] == 0 || rel[i] == '\\' {
			return false
		}
	}
	i := 0
	for i < len(rel) {
		start := i
		for i < len(rel) && rel[i] != '/' {
			i += 1
		}
		seg := rel[start:i]
		if seg == ".." || seg == "." || len(seg) == 0 {
			return false
		}
		if i < len(rel) {
			i += 1
		}
	}
	return true
}

@(private = "file")
strip_leading_dot_slash :: proc(p: string) -> string {
	res := p
	for strings.has_prefix(res, "./") {
		res = res[2:]
	}
	return res
}

check_read_file_policy :: proc(
	pol: ^Project_Policy,
	module_name: string,
	rel_path: string,
	alloc: mem.Allocator,
) -> (string, Host_Reply_Status) {
	if pol == nil || pol.safe_mode || len(pol.workspace_root) == 0 {
		return "", .Denied
	}
	clean_rel := strip_leading_dot_slash(rel_path)
	if !rel_path_is_clean(clean_rel) {
		return "", .Denied
	}
	perms, ok := lookup_pkg_perms(pol, module_name)
	if !ok || !(.Read_Files in perms.caps) {
		return "", .Denied
	}
	matched := false
	for g in perms.read_files_globs {
		if glob_match(strip_leading_dot_slash(g), clean_rel) {
			matched = true
			break
		}
	}
	if !matched {
		return "", .Denied
	}
	when ODIN_ARCH == .wasm32 {
		return "", .Denied
	} else {
		root_abs, rerr := os.get_absolute_path(pol.workspace_root, alloc)
		if rerr != nil {
			return "", .Denied
		}
		joined := strings.concatenate({root_abs, "/", clean_rel}, alloc)
		file_abs, ferr := os.get_absolute_path(joined, alloc)
		if ferr != nil {
			return "", .Not_Found
		}
		root_prefix := strings.concatenate({root_abs, "/"}, alloc)
		if !strings.has_prefix(file_abs, root_prefix) {
			return "", .Denied
		}
		return file_abs, .Ok
	}
}

check_read_env_policy :: proc(
	pol: ^Project_Policy,
	module_name: string,
	var_name: string,
) -> Host_Reply_Status {
	if pol == nil || pol.safe_mode || len(var_name) == 0 {
		return .Denied
	}
	perms, ok := lookup_pkg_perms(pol, module_name)
	if !ok || !(.Read_Env in perms.caps) {
		return .Denied
	}
	for g in perms.read_env_globs {
		if glob_match(g, var_name) {
			return .Ok
		}
	}
	return .Denied
}
