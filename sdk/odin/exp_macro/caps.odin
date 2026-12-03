package exp_macro

when ODIN_ARCH == .wasm32 {
	foreign import exp_host "exp_macro_abi_v1"

	@(default_calling_convention = "c")
	foreign exp_host {
		host_query_sema :: proc(req_ptr: u32, req_len: u32, out_ptr: u32, out_cap: u32) -> i32 ---
		host_read_file :: proc(path_ptr: u32, path_len: u32, out_ptr: u32, out_cap: u32) -> i32 ---
		host_read_env :: proc(name_ptr: u32, name_len: u32, out_ptr: u32, out_cap: u32) -> i32 ---
		host_parse_fragment :: proc(
			kind: u32,
			src_ptr: u32,
			src_len: u32,
			out_ptr: u32,
			out_cap: u32,
		) -> i32 ---
	}
}

@(private = "package")
host_call_sema :: proc(ctx: ^Context, req: []u8) -> (Host_Status, []u8) {
	when ODIN_ARCH == .wasm32 {
		cap_sz := u32(4096)
		for attempt := 0; attempt < 2; attempt += 1 {
			buf := make([]u8, int(cap_sz), ctx.arena)
			rc := host_query_sema(
				u32(uintptr(raw_data(req))),
				u32(len(req)),
				u32(uintptr(raw_data(buf))),
				cap_sz,
			)
			if rc > 0 {
				return Host_Status(buf[0]), buf[1:rc]
			}
			if rc < -1 {
				cap_sz = u32(-rc)
				continue
			}
			return .Not_Found, nil
		}
		return .Not_Found, nil
	} else {
		if ctx.mock_host != nil && ctx.mock_host.query_sema != nil {
			return ctx.mock_host.query_sema(ctx.mock_host.user_data, req, ctx.arena)
		}
		return .Not_Found, nil
	}
}

read_workspace_file :: proc(ctx: ^Context, rel_path: string) -> ([]u8, Host_Status) {
	when ODIN_ARCH == .wasm32 {
		raw := transmute([]u8)rel_path
		cap_sz := u32(8192)
		for attempt := 0; attempt < 2; attempt += 1 {
			buf := make([]u8, int(cap_sz), ctx.arena)
			rc := host_read_file(
				u32(uintptr(raw_data(raw))),
				u32(len(raw)),
				u32(uintptr(raw_data(buf))),
				cap_sz,
			)
			if rc > 0 {
				return buf[1:rc], Host_Status(buf[0])
			}
			if rc < -1 {
				cap_sz = u32(-rc)
				continue
			}
			return nil, .Denied
		}
		return nil, .Denied
	} else {
		if ctx.mock_host != nil && ctx.mock_host.read_file != nil {
			st, data := ctx.mock_host.read_file(ctx.mock_host.user_data, rel_path, ctx.arena)
			return data, st
		}
		return nil, .Denied
	}
}

read_env_var :: proc(ctx: ^Context, name: string) -> (string, Host_Status) {
	when ODIN_ARCH == .wasm32 {
		raw := transmute([]u8)name
		cap_sz := u32(1024)
		for attempt := 0; attempt < 2; attempt += 1 {
			buf := make([]u8, int(cap_sz), ctx.arena)
			rc := host_read_env(
				u32(uintptr(raw_data(raw))),
				u32(len(raw)),
				u32(uintptr(raw_data(buf))),
				cap_sz,
			)
			if rc > 0 {
				return string(buf[1:rc]), Host_Status(buf[0])
			}
			if rc < -1 {
				cap_sz = u32(-rc)
				continue
			}
			return "", .Denied
		}
		return "", .Denied
	} else {
		if ctx.mock_host != nil && ctx.mock_host.read_env != nil {
			st, val := ctx.mock_host.read_env(ctx.mock_host.user_data, name, ctx.arena)
			return val, st
		}
		return "", .Denied
	}
}

host_parse_checked :: proc(ctx: ^Context, kind: u32, src: string) -> (Host_Status, string) {
	when ODIN_ARCH == .wasm32 {
		raw := transmute([]u8)src
		cap_sz := u32(len(raw) + 256)
		for attempt := 0; attempt < 2; attempt += 1 {
			buf := make([]u8, int(cap_sz), ctx.arena)
			rc := host_parse_fragment(
				kind,
				u32(uintptr(raw_data(raw))),
				u32(len(raw)),
				u32(uintptr(raw_data(buf))),
				cap_sz,
			)
			if rc > 0 {
				return Host_Status(buf[0]), string(buf[1:rc])
			}
			if rc < -1 {
				cap_sz = u32(-rc)
				continue
			}
			return .Parse_Error, "fragment parse failed"
		}
		return .Parse_Error, "fragment parse failed"
	} else {
		if ctx.mock_host != nil && ctx.mock_host.parse_fragment != nil {
			return ctx.mock_host.parse_fragment(ctx.mock_host.user_data, kind, src, ctx.arena)
		}
		return .Ok, src
	}
}

cap_read_file :: proc(ctx: ^Context, rel_path: string) -> (string, bool) {
	data, st := read_workspace_file(ctx, rel_path)
	if st != .Ok {
		return "", false
	}
	return string(data), true
}

cap_read_file_bytes :: proc(ctx: ^Context, rel_path: string) -> ([]u8, Host_Status) {
	return read_workspace_file(ctx, rel_path)
}

cap_read_env :: proc(ctx: ^Context, name: string) -> (string, bool) {
	val, st := read_env_var(ctx, name)
	if st != .Ok {
		return "", false
	}
	return val, true
}
