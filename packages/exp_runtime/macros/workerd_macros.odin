package workerd_macros

import "core:mem"
import "core:strings"
import m "exp_sdk:exp_macro"

@(export, link_name = "workerd_env")
entry_workerd_env :: proc "contextless" (req_ptr, req_len, out_len_ptr: u32) -> u32 {
	return m.wasm_dispatch_entry(req_ptr, req_len, out_len_ptr, handle_workerd_env)
}

Binding_Kind :: enum u8 {
	Unknown,
	KV,
	R2,
	D1,
	Durable_Object,
	Queue,
	Service,
	Hyperdrive,
	Var,
	AI,
	Analytics_Engine,
	Rate_Limiter,
}

Wrangler_Binding :: struct {
	name:    string,
	kind:    Binding_Kind,
	section: string,
}

@(private = "file")
expected_type_hint :: proc(kind: Binding_Kind) -> string {
	switch kind {
	case .KV:
		return "cf.KV (KVNamespace)"
	case .R2:
		return "cf.R2 (R2Bucket)"
	case .D1:
		return "cf.D1 (D1Database)"
	case .Durable_Object:
		return "cf.DurableObjectNamespace (cf.DO)"
	case .Queue:
		return "cf.Queue<T>"
	case .Service:
		return "cf.Fetcher (ServiceBinding)"
	case .Hyperdrive:
		return "cf.Hyperdrive"
	case .Var:
		return "String"
	case .AI:
		return "cf.Ai"
	case .Analytics_Engine:
		return "cf.AnalyticsEngine"
	case .Rate_Limiter:
		return "cf.RateLimiter"
	case .Unknown:
		return "unknown"
	}
	return "unknown"
}

@(private = "file")
classify_exp_field_type :: proc(raw_type: string) -> Binding_Kind {
	s := strings.trim_space(raw_type)
	if len(s) == 0 {
		return .Unknown
	}
	// Unwrap Option<T> so optional env vars/bindings validate against T
	if strings.has_prefix(s, "Option<") && strings.has_suffix(s, ">") {
		s = strings.trim_space(s[len("Option<") : len(s) - 1])
	}
	// Strip generic arguments (e.g., cf.Queue<Job> -> cf.Queue)
	if lt := strings.index_byte(s, '<'); lt >= 0 {
		s = strings.trim_space(s[:lt])
	}
	// Strip module qualifier prefix (e.g., cf.KV -> KV, workerd.D1Database -> D1Database)
	if dot := strings.last_index_byte(s, '.'); dot >= 0 && dot + 1 < len(s) {
		s = strings.trim_space(s[dot + 1:])
	}
	switch s {
	case "KV", "KVNamespace":
		return .KV
	case "R2", "R2Bucket":
		return .R2
	case "D1", "D1Database":
		return .D1
	case "DO", "DurableObjectNamespace":
		return .Durable_Object
	case "Queue":
		return .Queue
	case "Fetcher", "ServiceBinding":
		return .Service
	case "Hyperdrive":
		return .Hyperdrive
	case "String":
		return .Var
	case "Ai":
		return .AI
	case "AnalyticsEngine":
		return .Analytics_Engine
	case "RateLimiter":
		return .Rate_Limiter
	}
	return .Unknown
}

@(private = "file")
extract_wrangler_arg :: proc(raw: string) -> (path: string, explicit: bool) {
	// Supports `#workerd.env(wrangler: "./wrangler.jsonc")` or `#workerd.env("./wrangler.toml")`
	s := raw
	if idx := strings.index(s, "wrangler"); idx >= 0 {
		s = s[idx + len("wrangler"):]
	}
	q1 := strings.index_byte(s, '"')
	if q1 < 0 || q1 + 1 >= len(s) {
		return "wrangler.jsonc", false
	}
	rest := s[q1 + 1:]
	q2 := strings.index_byte(rest, '"')
	if q2 < 0 {
		return "wrangler.jsonc", false
	}
	p := strings.trim_space(rest[:q2])
	if len(p) == 0 {
		return "wrangler.jsonc", false
	}
	return p, true
}

@(private = "file")
strip_dot_slash :: proc(p: string) -> string {
	s := p
	for strings.has_prefix(s, "./") {
		s = s[2:]
	}
	return s
}

// ============================================================================
// JSONC Comment Stripper & Recursive-Descent JSON Parser (Wasm32-safe)
// ============================================================================

@(private = "file")
strip_jsonc_comments :: proc(src: string, alloc := context.allocator) -> string {
	out := make([dynamic]u8, 0, len(src), alloc)
	i := 0
	n := len(src)
	in_str := false
	for i < n {
		c := src[i]
		if in_str {
			append(&out, c)
			if c == '\\' && i + 1 < n {
				i += 1
				append(&out, src[i])
			} else if c == '"' {
				in_str = false
			}
			i += 1
			continue
		}
		if c == '"' {
			in_str = true
			append(&out, c)
			i += 1
			continue
		}
		if c == '/' && i + 1 < n && src[i + 1] == '/' {
			i += 2
			for i < n && src[i] != '\n' {
				i += 1
			}
			continue
		}
		if c == '/' && i + 1 < n && src[i + 1] == '*' {
			i += 2
			for i + 1 < n && !(src[i] == '*' && src[i + 1] == '/') {
				if src[i] == '\n' {
					append(&out, '\n')
				}
				i += 1
			}
			if i + 1 < n {
				i += 2
			}
			continue
		}
		append(&out, c)
		i += 1
	}
	return string(out[:])
}

Json_Kind :: enum u8 {
	Null,
	Bool,
	Number,
	String,
	Array,
	Object,
}

Json_KV :: struct {
	key: string,
	val: ^Json_Val,
}

Json_Val :: struct {
	kind:  Json_Kind,
	str:   string,
	elems: []^Json_Val,
	props: []Json_KV,
}

Json_Parser :: struct {
	src:   string,
	pos:   int,
	alloc: mem.Allocator,
}

@(private = "file")
jp_skip_ws :: proc(p: ^Json_Parser) {
	for p.pos < len(p.src) {
		c := p.src[p.pos]
		if c == ' ' || c == '\t' || c == '\n' || c == '\r' {
			p.pos += 1
		} else {
			break
		}
	}
}

@(private = "file")
jp_parse_string :: proc(p: ^Json_Parser) -> (string, bool) {
	jp_skip_ws(p)
	if p.pos >= len(p.src) || p.src[p.pos] != '"' {
		return "", false
	}
	p.pos += 1
	buf := make([dynamic]u8, 0, 32, p.alloc)
	for p.pos < len(p.src) {
		c := p.src[p.pos]
		p.pos += 1
		if c == '"' {
			return string(buf[:]), true
		}
		if c == '\\' && p.pos < len(p.src) {
			esc := p.src[p.pos]
			p.pos += 1
			switch esc {
			case '"', '\\', '/':
				append(&buf, esc)
			case 'n':
				append(&buf, '\n')
			case 'r':
				append(&buf, '\r')
			case 't':
				append(&buf, '\t')
			case:
				append(&buf, esc)
			}
		} else {
			append(&buf, c)
		}
	}
	return "", false
}

@(private = "file")
jp_parse_value :: proc(p: ^Json_Parser, depth: int) -> (^Json_Val, bool) {
	if depth > 48 {
		return nil, false
	}
	jp_skip_ws(p)
	if p.pos >= len(p.src) {
		return nil, false
	}
	c := p.src[p.pos]
	if c == '"' {
		s, ok := jp_parse_string(p)
		if !ok {
			return nil, false
		}
		v := new(Json_Val, p.alloc)
		v.kind = .String
		v.str = s
		return v, true
	}
	if c == '{' {
		return jp_parse_object(p, depth + 1)
	}
	if c == '[' {
		return jp_parse_array(p, depth + 1)
	}
	if strings.has_prefix(p.src[p.pos:], "true") {
		p.pos += 4
		v := new(Json_Val, p.alloc)
		v.kind = .Bool
		return v, true
	}
	if strings.has_prefix(p.src[p.pos:], "false") {
		p.pos += 5
		v := new(Json_Val, p.alloc)
		v.kind = .Bool
		return v, true
	}
	if strings.has_prefix(p.src[p.pos:], "null") {
		p.pos += 4
		v := new(Json_Val, p.alloc)
		v.kind = .Null
		return v, true
	}
	// Number
	start := p.pos
	if c == '-' {
		p.pos += 1
	}
	for p.pos < len(p.src) {
		ch := p.src[p.pos]
		if (ch >= '0' && ch <= '9') || ch == '.' || ch == 'e' || ch == 'E' || ch == '+' || ch == '-' {
			p.pos += 1
		} else {
			break
		}
	}
	if p.pos == start {
		return nil, false
	}
	v := new(Json_Val, p.alloc)
	v.kind = .Number
	v.str = p.src[start:p.pos]
	return v, true
}

@(private = "file")
jp_parse_array :: proc(p: ^Json_Parser, depth: int) -> (^Json_Val, bool) {
	p.pos += 1 // consume '['
	elems := make([dynamic]^Json_Val, p.alloc)
	for {
		jp_skip_ws(p)
		if p.pos >= len(p.src) {
			return nil, false
		}
		if p.src[p.pos] == ']' {
			p.pos += 1
			break
		}
		el, ok := jp_parse_value(p, depth)
		if !ok {
			return nil, false
		}
		append(&elems, el)
		jp_skip_ws(p)
		if p.pos < len(p.src) && p.src[p.pos] == ',' {
			p.pos += 1
			continue
		}
		if p.pos < len(p.src) && p.src[p.pos] == ']' {
			p.pos += 1
			break
		}
		return nil, false
	}
	v := new(Json_Val, p.alloc)
	v.kind = .Array
	v.elems = elems[:]
	return v, true
}

@(private = "file")
jp_parse_object :: proc(p: ^Json_Parser, depth: int) -> (^Json_Val, bool) {
	p.pos += 1 // consume '{'
	props := make([dynamic]Json_KV, p.alloc)
	for {
		jp_skip_ws(p)
		if p.pos >= len(p.src) {
			return nil, false
		}
		if p.src[p.pos] == '}' {
			p.pos += 1
			break
		}
		k, kok := jp_parse_string(p)
		if !kok {
			return nil, false
		}
		jp_skip_ws(p)
		if p.pos >= len(p.src) || p.src[p.pos] != ':' {
			return nil, false
		}
		p.pos += 1
		val, vok := jp_parse_value(p, depth)
		if !vok {
			return nil, false
		}
		append(&props, Json_KV{key = k, val = val})
		jp_skip_ws(p)
		if p.pos < len(p.src) && p.src[p.pos] == ',' {
			p.pos += 1
			continue
		}
		if p.pos < len(p.src) && p.src[p.pos] == '}' {
			p.pos += 1
			break
		}
		return nil, false
	}
	v := new(Json_Val, p.alloc)
	v.kind = .Object
	v.props = props[:]
	return v, true
}

@(private = "file")
json_obj_get :: proc(obj: ^Json_Val, key: string) -> (^Json_Val, bool) {
	if obj == nil || obj.kind != .Object {
		return nil, false
	}
	for kv in obj.props {
		if kv.key == key {
			return kv.val, true
		}
	}
	return nil, false
}

@(private = "file")
json_obj_str :: proc(obj: ^Json_Val, key: string) -> (string, bool) {
	v, ok := json_obj_get(obj, key)
	if !ok || v == nil || v.kind != .String || len(v.str) == 0 {
		return "", false
	}
	return v.str, true
}

@(private = "file")
collect_json_array_bindings :: proc(
	root: ^Json_Val,
	arr_key: string,
	field_key: string,
	kind: Binding_Kind,
	section: string,
	out: ^[dynamic]Wrangler_Binding,
) {
	arr, ok := json_obj_get(root, arr_key)
	if !ok || arr == nil || arr.kind != .Array {
		return
	}
	for el in arr.elems {
		if name, nok := json_obj_str(el, field_key); nok {
			append(out, Wrangler_Binding{name = name, kind = kind, section = section})
		}
	}
}

@(private = "file")
parse_wrangler_jsonc :: proc(
	src: string,
	out: ^[dynamic]Wrangler_Binding,
	alloc := context.allocator,
) -> bool {
	cleaned := strip_jsonc_comments(src, alloc)
	p := Json_Parser{src = cleaned, pos = 0, alloc = alloc}
	root, ok := jp_parse_value(&p, 0)
	if !ok || root == nil || root.kind != .Object {
		return false
	}
	collect_json_array_bindings(root, "kv_namespaces", "binding", .KV, "kv_namespaces", out)
	collect_json_array_bindings(root, "r2_buckets", "binding", .R2, "r2_buckets", out)
	collect_json_array_bindings(root, "d1_databases", "binding", .D1, "d1_databases", out)
	collect_json_array_bindings(root, "services", "binding", .Service, "services", out)
	collect_json_array_bindings(root, "hyperdrive", "binding", .Hyperdrive, "hyperdrive", out)
	collect_json_array_bindings(
		root, "analytics_engine_datasets", "binding", .Analytics_Engine, "analytics_engine_datasets", out,
	)
	collect_json_array_bindings(root, "ratelimits", "name", .Rate_Limiter, "ratelimits", out)

	if dos, ok_do := json_obj_get(root, "durable_objects"); ok_do && dos != nil && dos.kind == .Object {
		collect_json_array_bindings(
			dos, "bindings", "name", .Durable_Object, "durable_objects.bindings", out,
		)
	}
	if qs, ok_q := json_obj_get(root, "queues"); ok_q && qs != nil && qs.kind == .Object {
		collect_json_array_bindings(qs, "producers", "binding", .Queue, "queues.producers", out)
	}
	if vars, ok_v := json_obj_get(root, "vars"); ok_v && vars != nil && vars.kind == .Object {
		for kv in vars.props {
			append(out, Wrangler_Binding{name = kv.key, kind = .Var, section = "vars"})
		}
	}
	if ai, ok_ai := json_obj_get(root, "ai"); ok_ai && ai != nil && ai.kind == .Object {
		if bname, bok := json_obj_str(ai, "binding"); bok {
			append(out, Wrangler_Binding{name = bname, kind = .AI, section = "ai"})
		}
	}
	if uns, ok_u := json_obj_get(root, "unsafe"); ok_u && uns != nil && uns.kind == .Object {
		if arr, ok_a := json_obj_get(uns, "bindings"); ok_a && arr != nil && arr.kind == .Array {
			for el in arr.elems {
				btype, _ := json_obj_str(el, "type")
				bname, nok := json_obj_str(el, "name")
				if nok && btype == "ratelimit" {
					append(out, Wrangler_Binding{name = bname, kind = .Rate_Limiter, section = "unsafe.bindings"})
				}
			}
		}
	}
	return true
}

// ============================================================================
// Wrangler TOML Parser
// ============================================================================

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
toml_unquote :: proc(raw: string) -> string {
	s := strings.trim_space(raw)
	if len(s) >= 2 && ((s[0] == '"' && s[len(s) - 1] == '"') || (s[0] == '\'' && s[len(s) - 1] == '\'')) {
		return s[1 : len(s) - 1]
	}
	return s
}

@(private = "file")
parse_wrangler_toml :: proc(src: string, out: ^[dynamic]Wrangler_Binding) {
	section := ""
	unsafe_type := ""
	unsafe_name := ""
	rest := src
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
		if strings.has_prefix(clean, "[[") && strings.has_suffix(clean, "]]") {
			if section == "unsafe.bindings" && unsafe_type == "ratelimit" && len(unsafe_name) > 0 {
				append(out, Wrangler_Binding{name = unsafe_name, kind = .Rate_Limiter, section = "unsafe.bindings"})
			}
			unsafe_type = ""
			unsafe_name = ""
			section = strings.trim_space(clean[2 : len(clean) - 2])
			continue
		}
		if clean[0] == '[' && clean[len(clean) - 1] == ']' {
			if section == "unsafe.bindings" && unsafe_type == "ratelimit" && len(unsafe_name) > 0 {
				append(out, Wrangler_Binding{name = unsafe_name, kind = .Rate_Limiter, section = "unsafe.bindings"})
			}
			unsafe_type = ""
			unsafe_name = ""
			section = strings.trim_space(clean[1 : len(clean) - 1])
			continue
		}
		eq := strings.index_byte(clean, '=')
		if eq < 0 {
			continue
		}
		key := strings.trim_space(clean[:eq])
		val := toml_unquote(clean[eq + 1:])
		if len(key) == 0 {
			continue
		}
		switch section {
		case "kv_namespaces":
			if key == "binding" && len(val) > 0 {
				append(out, Wrangler_Binding{name = val, kind = .KV, section = "kv_namespaces"})
			}
		case "r2_buckets":
			if key == "binding" && len(val) > 0 {
				append(out, Wrangler_Binding{name = val, kind = .R2, section = "r2_buckets"})
			}
		case "d1_databases":
			if key == "binding" && len(val) > 0 {
				append(out, Wrangler_Binding{name = val, kind = .D1, section = "d1_databases"})
			}
		case "durable_objects.bindings":
			if key == "name" && len(val) > 0 {
				append(out, Wrangler_Binding{name = val, kind = .Durable_Object, section = "durable_objects.bindings"})
			}
		case "queues.producers":
			if key == "binding" && len(val) > 0 {
				append(out, Wrangler_Binding{name = val, kind = .Queue, section = "queues.producers"})
			}
		case "services":
			if key == "binding" && len(val) > 0 {
				append(out, Wrangler_Binding{name = val, kind = .Service, section = "services"})
			}
		case "hyperdrive":
			if key == "binding" && len(val) > 0 {
				append(out, Wrangler_Binding{name = val, kind = .Hyperdrive, section = "hyperdrive"})
			}
		case "analytics_engine_datasets":
			if key == "binding" && len(val) > 0 {
				append(out, Wrangler_Binding{name = val, kind = .Analytics_Engine, section = "analytics_engine_datasets"})
			}
		case "ratelimits":
			if key == "name" && len(val) > 0 {
				append(out, Wrangler_Binding{name = val, kind = .Rate_Limiter, section = "ratelimits"})
			}
		case "vars":
			append(out, Wrangler_Binding{name = toml_unquote(key), kind = .Var, section = "vars"})
		case "ai":
			if key == "binding" && len(val) > 0 {
				append(out, Wrangler_Binding{name = val, kind = .AI, section = "ai"})
			}
		case "unsafe.bindings":
			if key == "type" {
				unsafe_type = val
			} else if key == "name" {
				unsafe_name = val
			}
		}
	}
	if section == "unsafe.bindings" && unsafe_type == "ratelimit" && len(unsafe_name) > 0 {
		append(out, Wrangler_Binding{name = unsafe_name, kind = .Rate_Limiter, section = "unsafe.bindings"})
	}
}

// ============================================================================
// Validation & Exact-Span Diagnostics
// ============================================================================

@(private = "file")
format_available_bindings :: proc(ctx: ^m.Context, bindings: []Wrangler_Binding) -> string {
	if len(bindings) == 0 {
		return "(none declared)"
	}
	cb: m.Code_Builder
	m.code_builder_init(&cb, ctx, 128)
	for b, i in bindings {
		if i > 0 {
			m.cb_str(&cb, ", ")
		}
		m.cb_str(&cb, b.name)
	}
	return m.cb_string(&cb)
}

@(private = "file")
edit_distance_small :: proc(a: string, b: string) -> int {
	if len(a) > 32 || len(b) > 32 {
		return 99
	}
	prev: [33]int
	curr: [33]int
	for j := 0; j <= len(b); j += 1 {
		prev[j] = j
	}
	for i := 1; i <= len(a); i += 1 {
		curr[0] = i
		ca := a[i - 1]
		if ca >= 'A' && ca <= 'Z' {
			ca += ('a' - 'A')
		}
		for j := 1; j <= len(b); j += 1 {
			cb := b[j - 1]
			if cb >= 'A' && cb <= 'Z' {
				cb += ('a' - 'A')
			}
			cost := 0 if ca == cb else 1
			del := prev[j] + 1
			ins := curr[j - 1] + 1
			sub := prev[j - 1] + cost
			best := del
			if ins < best {
				best = ins
			}
			if sub < best {
				best = sub
			}
			curr[j] = best
		}
		for j := 0; j <= len(b); j += 1 {
			prev[j] = curr[j]
		}
	}
	return prev[len(b)]
}

@(private = "file")
find_closest_binding :: proc(name: string, bindings: []Wrangler_Binding) -> (string, bool) {
	best_name := ""
	best_dist := 3
	for b in bindings {
		d := edit_distance_small(name, b.name)
		if d < best_dist {
			best_dist = d
			best_name = b.name
		}
	}
	return best_name, len(best_name) > 0
}

@(private = "file")
find_binding :: proc(bindings: []Wrangler_Binding, name: string) -> (Wrangler_Binding, bool) {
	for b in bindings {
		if b.name == name {
			return b, true
		}
	}
	return {}, false
}

@(private = "file")
extract_quoted_str :: proc(raw: string) -> string {
	q1 := strings.index_byte(raw, '"')
	if q1 < 0 || q1 + 1 >= len(raw) {
		return ""
	}
	rest := raw[q1 + 1:]
	q2 := strings.index_byte(rest, '"')
	if q2 < 0 {
		return ""
	}
	return rest[:q2]
}

@(private = "file")
field_binding_name :: proc(f: m.Field_View) -> (binding_name: string, explicit_attr: bool) {
	for ma in f.member_attrs {
		if ma.attr_name == "binding" || strings.has_suffix(ma.attr_name, ".binding") {
			b := extract_quoted_str(ma.args_src)
			if len(b) > 0 {
				return b, true
			}
		}
	}
	return f.name, false
}

@(private = "file")
looks_like_jsonc :: proc(path: string, content: string) -> bool {
	if strings.has_suffix(path, ".jsonc") || strings.has_suffix(path, ".json") {
		return true
	}
	if strings.has_suffix(path, ".toml") {
		return false
	}
	cleaned := strings.trim_space(strip_jsonc_comments(content))
	return len(cleaned) > 0 && cleaned[0] == '{'
}

@(private = "file")
handle_workerd_env :: proc(ctx: ^m.Context) {
	sv, ok := m.ast_struct_decl(ctx, ctx.target_node)
	if !ok {
		m.emit_error(
			ctx, "workerd/not-struct", ctx.call_span,
			"#workerd.env can only be applied to a struct declaration",
		)
		return
	}
	if ctx.phase != .Semantic_Validate {
		return
	}

	raw_path, explicit := extract_wrangler_arg(ctx.invoke_args_src)
	rel_path := strip_dot_slash(raw_path)

	data, st := m.cap_read_file_bytes(ctx, rel_path)
	if st == .Not_Found && !explicit && rel_path == "wrangler.jsonc" {
		alt_data, alt_st := m.cap_read_file_bytes(ctx, "wrangler.toml")
		if alt_st == .Ok {
			rel_path = "wrangler.toml"
			data = alt_data
			st = alt_st
		}
	}

	if st == .Denied {
		cb: m.Code_Builder
		m.code_builder_init(&cb, ctx, 256)
		m.cb_str(&cb, "cannot read '")
		m.cb_str(&cb, rel_path)
		m.cb_str(&cb, "' (read_files denied by exp.toml); enable [macros.permissions.\"exp/runtime/workerd\"] with capabilities = [\"read_files\"] and read_files = [\"")
		m.cb_str(&cb, rel_path)
		m.cb_str(&cb, "\"] to validate Cloudflare bindings at compile time")
		m.emit_warning(ctx, "workerd/permission-required", ctx.call_span, m.cb_string(&cb))
		return
	}
	if st != .Ok {
		cb: m.Code_Builder
		m.code_builder_init(&cb, ctx, 128)
		m.cb_str(&cb, "wrangler config file not found: '")
		m.cb_str(&cb, rel_path)
		m.cb_byte(&cb, '\'')
		m.emit_error(ctx, "workerd/wrangler-not-found", ctx.call_span, m.cb_string(&cb))
		return
	}

	content := string(data)
	bindings := make([dynamic]Wrangler_Binding, ctx.arena)
	if looks_like_jsonc(rel_path, content) {
		if !parse_wrangler_jsonc(content, &bindings, ctx.arena) {
			cb: m.Code_Builder
			m.code_builder_init(&cb, ctx, 128)
			m.cb_str(&cb, "failed to parse JSONC in '")
			m.cb_str(&cb, rel_path)
			m.cb_byte(&cb, '\'')
			m.emit_error(ctx, "workerd/wrangler-parse-error", ctx.call_span, m.cb_string(&cb))
			return
		}
	} else {
		parse_wrangler_toml(content, &bindings)
	}

	ti, has_ti := m.sema_type_info(ctx, sv.name)
	avail_str := format_available_bindings(ctx, bindings[:])

	for f, fi in sv.fields {
		type_src := strings.trim_space(m.ast_node_source(ctx, f.type_ref))
		if len(type_src) == 0 {
			type_src = m.ast_type_name(ctx, f.type_ref)
		}
		sema_type_name := ""
		if has_ti && fi < len(ti.fields) && ti.fields[fi].name == f.name {
			sema_type_name = ti.fields[fi].type_name
		}
		field_kind := classify_exp_field_type(type_src)
		if field_kind == .Unknown && len(sema_type_name) > 0 {
			field_kind = classify_exp_field_type(sema_type_name)
		}

		bname, has_explicit_binding := field_binding_name(f)
		declared, found := find_binding(bindings[:], bname)
		if !found {
			cb: m.Code_Builder
			m.code_builder_init(&cb, ctx, 224)
			m.cb_str(&cb, "field '")
			m.cb_str(&cb, f.name)
			if has_explicit_binding && bname != f.name {
				m.cb_str(&cb, "' (binding '")
				m.cb_str(&cb, bname)
				m.cb_str(&cb, "'")
			}
			if len(type_src) > 0 {
				m.cb_str(&cb, ": ")
				m.cb_str(&cb, type_src)
			}
			if has_explicit_binding && bname != f.name {
				m.cb_byte(&cb, ')')
			} else {
				m.cb_byte(&cb, '\'')
			}
			m.cb_str(&cb, " is not declared in '")
			m.cb_str(&cb, rel_path)
			m.cb_str(&cb, "' (available bindings: ")
			m.cb_str(&cb, avail_str)
			m.cb_byte(&cb, ')')
			if suggestion, has_sug := find_closest_binding(bname, bindings[:]); has_sug {
				m.cb_str(&cb, "; did you mean '")
				m.cb_str(&cb, suggestion)
				m.cb_str(&cb, "'?")
				if !has_explicit_binding && len(suggestion) > 0 && suggestion[0] >= 'a' && suggestion[0] <= 'z' {
					name_span := m.Span{start = f.span.start, end = f.span.start + u32(len(f.name))}
					m.emit_error(
						ctx, "workerd/unknown-binding", f.span, m.cb_string(&cb),
						m.Text_Edit{span = name_span, replacement = suggestion},
					)
				} else {
					m.emit_error(ctx, "workerd/unknown-binding", f.span, m.cb_string(&cb))
				}
			} else {
				m.emit_error(ctx, "workerd/unknown-binding", f.span, m.cb_string(&cb))
			}
			continue
		}

		if field_kind != declared.kind {
			cb: m.Code_Builder
			m.code_builder_init(&cb, ctx, 192)
			m.cb_str(&cb, "field '")
			m.cb_str(&cb, bname)
			if len(type_src) > 0 {
				m.cb_str(&cb, ": ")
				m.cb_str(&cb, type_src)
			}
			m.cb_str(&cb, "' is declared as '")
			m.cb_str(&cb, declared.section)
			m.cb_str(&cb, "' in '")
			m.cb_str(&cb, rel_path)
			m.cb_str(&cb, "', expected ")
			m.cb_str(&cb, expected_type_hint(declared.kind))
			m.emit_error(ctx, "workerd/binding-kind-mismatch", f.span, m.cb_string(&cb))
		}
	}
}
