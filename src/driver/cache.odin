package driver

import "core:hash/xxhash"
import "core:mem"
import "core:os"
import "core:strings"
import "exp:base"

BUILD_CACHE_FILE_NAME :: ".exp-build-cache"
BUILD_CACHE_MAGIC     :: "exp-cache-v2"

@(private = "file")
push_u64_hex16 :: proc(bb: ^base.Byte_Builder, val: u64) -> bool {
	hex := base.HEX_DIGITS_LOWER
	buf: [16]u8
	for i := 0; i < 16; i += 1 {
		shift := uint((15 - i) * 4)
		buf[i] = hex[(val >> shift) & 0x0f]
	}
	return base.push_bytes(bb, buf[:])
}

@(private = "file")
parse_u64_hex16 :: proc(s: string) -> (u64, bool) {
	if len(s) != 16 {
		return 0, false
	}
	out: u64 = 0
	for i := 0; i < 16; i += 1 {
		ch := s[i]
		nib: u64 = 0
		if ch >= '0' && ch <= '9' {
			nib = u64(ch - '0')
		} else if ch >= 'a' && ch <= 'f' {
			nib = u64(ch - 'a' + 10)
		} else if ch >= 'A' && ch <= 'F' {
			nib = u64(ch - 'A' + 10)
		} else {
			return 0, false
		}
		out = (out << 4) | nib
	}
	return out, true
}

@(private = "file")
next_cache_line :: proc(text: string, pos: ^int) -> (string, bool) {
	if pos^ >= len(text) {
		return "", false
	}
	start := pos^
	for pos^ < len(text) && text[pos^] != '\n' {
		pos^ += 1
	}
	end := pos^
	if pos^ < len(text) && text[pos^] == '\n' {
		pos^ += 1
	}
	if end > start && text[end - 1] == '\r' {
		end -= 1
	}
	return text[start:end], true
}

@(private = "file")
join_out_file :: proc(dir: string, name: string, alloc: mem.Allocator) -> (string, bool) {
	parts := [2]string{dir, name}
	p, err := os.join_path(parts[:], alloc)
	return p, err == nil
}

@(private = "file")
outputs_all_exist :: proc(
	out_dir: string,
	js_name: string,
	map_name: string,
	dts_name: string,
	dmts_name: string,
	alloc: mem.Allocator,
) -> bool {
	p0, ok0 := join_out_file(out_dir, js_name, alloc)
	p1, ok1 := join_out_file(out_dir, map_name, alloc)
	p2, ok2 := join_out_file(out_dir, dts_name, alloc)
	p3, ok3 := join_out_file(out_dir, dmts_name, alloc)
	if !(ok0 && ok1 && ok2 && ok3) {
		return false
	}
	return os.is_file(p0) && os.is_file(p1) && os.is_file(p2) && os.is_file(p3)
}

@(private = "file")
verify_cache_header :: proc(
	text: string,
	pos: ^int,
	stem: string,
	abs_entry: string,
	virtual_clock: bool,
	cfg_hash: u64,
) -> bool {
	l0, ok0 := next_cache_line(text, pos)
	l1, ok1 := next_cache_line(text, pos)
	l2, ok2 := next_cache_line(text, pos)
	l3, ok3 := next_cache_line(text, pos)
	l4, ok4 := next_cache_line(text, pos)
	l5, ok5 := next_cache_line(text, pos)
	if !(ok0 && ok1 && ok2 && ok3 && ok4 && ok5) {
		return false
	}
	if l0 != BUILD_CACHE_MAGIC {
		return false
	}
	if !strings.has_prefix(l1, "version=") || l1[len("version="):] != EXP_VERSION {
		return false
	}
	if !strings.has_prefix(l2, "stem=") || l2[len("stem="):] != stem {
		return false
	}
	want_vc := "vclock=1" if virtual_clock else "vclock=0"
	if l3 != want_vc {
		return false
	}
	if !strings.has_prefix(l4, "entry=") || l4[len("entry="):] != abs_entry {
		return false
	}
	if !strings.has_prefix(l5, "cfg=") {
		return false
	}
	got_cfg, ok_cfg := parse_u64_hex16(l5[len("cfg="):])
	return ok_cfg && got_cfg == cfg_hash
}

@(private = "package")
build_cache_is_hit :: proc(
	sess: ^Compile_Session,
	out_dir: string,
	stem: string,
	js_name: string,
	map_name: string,
	dts_name: string,
	dmts_name: string,
	entry_path: string,
	virtual_clock: bool,
	cfg_hash: u64 = 0,
) -> bool {
	comp := sess.lifetimes.compilation
	if !outputs_all_exist(out_dir, js_name, map_name, dts_name, dmts_name, comp) {
		return false
	}
	cache_path, ok_cp := join_out_file(out_dir, BUILD_CACHE_FILE_NAME, comp)
	if !ok_cp || !os.is_file(cache_path) {
		return false
	}
	raw, r_err := os.read_entire_file(cache_path, comp)
	if r_err != nil || len(raw) == 0 {
		return false
	}
	abs_entry, ok_ae := resolve_abs_path(entry_path, comp)
	if !ok_ae {
		return false
	}
	text := string(raw)
	pos := 0
	if !verify_cache_header(text, &pos, stem, abs_entry, virtual_clock, cfg_hash) {
		return false
	}
	checked: u32 = 0
	for checked < MAX_IMPORT_MODULES {
		line, got := next_cache_line(text, &pos)
		if !got {
			break
		}
		if len(line) == 0 {
			continue
		}
		if len(line) < 18 || line[16] != ' ' {
			return false
		}
		want_hash, ok_h := parse_u64_hex16(line[:16])
		if !ok_h {
			return false
		}
		file_path := line[17:]
		base.lifetimes_reset_scratch(&sess.lifetimes, false)
		fdata, f_err := os.read_entire_file(file_path, sess.lifetimes.pass_scratch)
		if f_err != nil {
			return false
		}
		fh := xxhash.XXH3_64(fdata) if len(fdata) > 0 else 0
		if fh != want_hash {
			return false
		}
		checked += 1
	}
	base.lifetimes_reset_scratch(&sess.lifetimes, false)
	return checked > 0
}

@(private = "package")
build_cache_write :: proc(
	out_dir: string,
	stem: string,
	entry_path: string,
	virtual_clock: bool,
	inputs: []Build_Input_Hash,
	scratch: mem.Allocator,
	cfg_hash: u64 = 0,
) -> bool {
	if len(inputs) == 0 {
		return false
	}
	abs_entry, ok_ae := resolve_abs_path(entry_path, scratch)
	if !ok_ae {
		return false
	}
	cache_path, ok_cp := join_out_file(out_dir, BUILD_CACHE_FILE_NAME, scratch)
	if !ok_cp {
		return false
	}
	bb: base.Byte_Builder
	base.builder_init(&bb, scratch)
	ok := base.push_string(&bb, BUILD_CACHE_MAGIC) && base.push_byte(&bb, '\n')
	ok = ok && base.push_string(&bb, "version=") && base.push_string(&bb, EXP_VERSION) &&
		base.push_byte(&bb, '\n')
	ok = ok && base.push_string(&bb, "stem=") && base.push_string(&bb, stem) &&
		base.push_byte(&bb, '\n')
	ok = ok && base.push_string(&bb, "vclock=1\n" if virtual_clock else "vclock=0\n")
	ok = ok && base.push_string(&bb, "entry=") && base.push_string(&bb, abs_entry) &&
		base.push_byte(&bb, '\n')
	ok = ok && base.push_string(&bb, "cfg=") && push_u64_hex16(&bb, cfg_hash) &&
		base.push_byte(&bb, '\n')
	for inp in inputs {
		ok = ok && push_u64_hex16(&bb, inp.content_hash) && base.push_byte(&bb, ' ') &&
			base.push_string(&bb, inp.abs_path) && base.push_byte(&bb, '\n')
	}
	if !ok {
		return false
	}
	return os.write_entire_file(cache_path, base.get_bytes(&bb)) == nil
}
