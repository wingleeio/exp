package js_backend

import "core:mem"
import "core:unicode/utf8"
import "exp:base"

@(private = "file")
BASE64_VLQ_CHARS :: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

Source_Map_Writer :: struct {
	enabled:          bool,
	is_pure_ascii:    bool,
	source:           string,
	source_name:      string,
	js_file_name:     string,
	line_starts:      []u32,
	last_line_hint:   u32,
	last_src_off:     u32,
	last_src_line:    u32,
	last_src_col:     u32,
	has_last_src:     bool,
	mappings:         base.Byte_Builder,
	gen_line:         u32,
	gen_col:          u32,
	prev_gen_col:     i64,
	prev_src_idx:     i64,
	prev_src_line:    i64,
	prev_src_col:     i64,
	line_has_segment: bool,
	failed:           bool,
}

@(private = "file")
build_source_line_starts :: proc(
	source: string,
	scratch: mem.Allocator,
) -> ([]u32, bool, bool) {
	raw := transmute([]byte)source
	line_count: u32 = 1
	non_ascii: byte = 0
	for ch in raw {
		non_ascii |= ch
		if ch == '\n' {
			next_count, ok := base.checked_add_u32(line_count, 1)
			if !ok {
				return nil, false, false
			}
			line_count = next_count
		}
	}
	bytes, mul_ok := base.checked_mul_u32(line_count, u32(size_of(u32)))
	if !mul_ok {
		return nil, false, false
	}
	buf, err := scratch.procedure(
		scratch.data,
		.Alloc_Non_Zeroed,
		int(bytes),
		align_of(u32),
		nil,
		0,
	)
	if err != nil {
		return nil, false, false
	}
	starts := ([^]u32)(raw_data(buf))[:line_count]
	starts[0] = 0
	idx: u32 = 1
	for ch, i in raw {
		if ch == '\n' {
			starts[idx] = u32(i + 1)
			idx += 1
		}
	}
	assert(idx == line_count)
	return starts, (non_ascii & 0x80) == 0, true
}

@(private = "package")
sm_init :: proc(
	sm: ^Source_Map_Writer,
	enabled: bool,
	source: string,
	source_name: string,
	js_file_name: string,
	scratch: mem.Allocator,
) -> bool {
	assert(sm != nil)
	sm^ = Source_Map_Writer{
		enabled      = enabled,
		source       = source,
		source_name  = source_name,
		js_file_name = js_file_name,
	}
	if !enabled {
		return true
	}
	starts, pure_ascii, ok := build_source_line_starts(source, scratch)
	if !ok {
		return false
	}
	sm.line_starts = starts
	sm.is_pure_ascii = pure_ascii
	base.builder_init(&sm.mappings, scratch)
	pre_bytes := max(u32(256), u32((u64(len(source)) * 2) / 3))
	if !base.pre_size(&sm.mappings, pre_bytes) {
		return false
	}
	return true
}

@(private = "package")
encode_vlq_into :: proc(out: ^base.Byte_Builder, value: i64) -> bool {
	assert(out != nil)
	vlq: u64
	if value < 0 {
		abs_val := u64(-(value + 1)) + 1
		vlq = (abs_val << 1) | 1
	} else {
		vlq = u64(value) << 1
	}
	chars := BASE64_VLQ_CHARS
	if vlq < 32 {
		return base.push_byte(out, chars[vlq])
	}
	for step := u32(0); step < 16; step += 1 {
		digit := vlq & 0x1f
		vlq >>= 5
		if vlq > 0 {
			digit |= 0x20
		}
		if !base.push_byte(out, chars[digit]) {
			return false
		}
		if vlq == 0 {
			return true
		}
	}
	return false
}

@(private = "package")
find_line_for_offset :: proc(sm: ^Source_Map_Writer, offset_bytes: u32) -> u32 {
	starts := sm.line_starts
	n := u32(len(starts))
	assert(n > 0)
	hint := sm.last_line_hint
	if hint < n && offset_bytes >= starts[hint] {
		if hint + 1 == n || offset_bytes < starts[hint + 1] {
			return hint
		}
		next_hint := hint + 1
		if offset_bytes >= starts[next_hint] &&
			(next_hint + 1 == n || offset_bytes < starts[next_hint + 1]) {
			sm.last_line_hint = next_hint
			return next_hint
		}
	}
	lo: u32 = 0
	hi: u32 = n - 1
	for lo < hi {
		mid := lo + (hi - lo + 1) / 2
		if starts[mid] <= offset_bytes {
			lo = mid
		} else {
			hi = mid - 1
		}
	}
	sm.last_line_hint = lo
	return lo
}

@(private = "file")
compute_utf16_col_on_line :: proc(source: string, line_start: u32, target: u32) -> u32 {
	assert(line_start <= target)
	assert(int(target) <= len(source))
	col: u32 = 0
	pos := line_start
	for pos < target {
		ch := source[pos]
		if ch < 0x80 {
			col += 1
			pos += 1
			continue
		}
		r, width := utf8.decode_rune_in_string(source[pos:])
		step := u32(width) if width > 0 else u32(1)
		if pos + step > target {
			break
		}
		pos += step
		col += 2 if r > 0xffff else 1
	}
	return col
}

@(private = "package")
sm_advance_byte :: proc(sm: ^Source_Map_Writer, ch: byte) {
	if !sm.enabled || sm.failed {
		return
	}
	if ch == '\n' {
		sm.gen_line += 1
		sm.gen_col = 0
		sm.prev_gen_col = 0
		sm.line_has_segment = false
		if !base.push_byte(&sm.mappings, ';') {
			sm.failed = true
		}
		return
	}
	sm.gen_col += 1
}

@(private = "package")
sm_advance_string :: proc(sm: ^Source_Map_Writer, text: string) {
	if !sm.enabled || sm.failed || len(text) == 0 {
		return
	}
	raw := transmute([]byte)text
	n := len(raw)
	pos := 0
	for pos < n {
		ch := raw[pos]
		if ch != '\n' && ch < 0x80 {
			pos += 1
			continue
		}
		break
	}
	sm.gen_col += u32(pos)
	for pos < n {
		ch := raw[pos]
		if ch == '\n' {
			sm_advance_byte(sm, '\n')
			pos += 1
			continue
		}
		if ch < 0x80 {
			sm.gen_col += 1
			pos += 1
			continue
		}
		r, width := utf8.decode_rune_in_string(text[pos:])
		step := width if width > 0 else 1
		pos += step
		sm.gen_col += 2 if r > 0xffff else 1
	}
}

@(private = "file")
encode_vlq_buf :: proc(buf: []byte, pos: ^u32, value: i64) {
	vlq: u64
	if value < 0 {
		abs_val := u64(-(value + 1)) + 1
		vlq = (abs_val << 1) | 1
	} else {
		vlq = u64(value) << 1
	}
	chars := BASE64_VLQ_CHARS
	if vlq < 32 {
		buf[pos^] = chars[vlq]
		pos^ += 1
		return
	}
	for step := u32(0); step < 16; step += 1 {
		digit := vlq & 0x1f
		vlq >>= 5
		if vlq > 0 {
			digit |= 0x20
		}
		buf[pos^] = chars[digit]
		pos^ += 1
		if vlq == 0 {
			return
		}
	}
}

@(private = "package")
sm_record_span :: proc(sm: ^Source_Map_Writer, span: base.Byte_Span) {
	if !sm.enabled || sm.failed {
		return
	}
	if span.start_bytes == 0 && span.end_bytes == 0 {
		return
	}
	src_len, ok := base.int_to_u32(len(sm.source))
	target := min(span.start_bytes, src_len) if ok else span.start_bytes
	src_line: u32
	src_col: u32
	if sm.has_last_src && target == sm.last_src_off {
		src_line = sm.last_src_line
		src_col = sm.last_src_col
	} else {
		src_line = find_line_for_offset(sm, target)
		if sm.is_pure_ascii {
			src_col = target - sm.line_starts[src_line]
		} else if sm.has_last_src && src_line == sm.last_src_line && target >= sm.last_src_off {
			src_col = sm.last_src_col + compute_utf16_col_on_line(sm.source, sm.last_src_off, target)
		} else {
			src_col = compute_utf16_col_on_line(sm.source, sm.line_starts[src_line], target)
		}
		sm.last_src_off = target
		sm.last_src_line = src_line
		sm.last_src_col = src_col
		sm.has_last_src = true
	}
	gen_col_i := i64(sm.gen_col)
	src_line_i := i64(src_line)
	src_col_i := i64(src_col)
	if sm.line_has_segment && gen_col_i == sm.prev_gen_col &&
		src_line_i == sm.prev_src_line && src_col_i == sm.prev_src_col {
		return
	}
	buf: [64]byte
	pos: u32 = 0
	if sm.line_has_segment {
		buf[0] = ','
		pos = 1
	}
	encode_vlq_buf(buf[:], &pos, gen_col_i - sm.prev_gen_col)
	encode_vlq_buf(buf[:], &pos, -sm.prev_src_idx)
	encode_vlq_buf(buf[:], &pos, src_line_i - sm.prev_src_line)
	encode_vlq_buf(buf[:], &pos, src_col_i - sm.prev_src_col)
	if !base.push_bytes(&sm.mappings, buf[:pos]) {
		sm.failed = true
		return
	}
	sm.prev_gen_col = gen_col_i
	sm.prev_src_idx = 0
	sm.prev_src_line = src_line_i
	sm.prev_src_col = src_col_i
	sm.line_has_segment = true
}

@(private = "package")
sm_finish :: proc(sm: ^Source_Map_Writer, map_out: ^base.Byte_Builder) -> bool {
	if !sm.enabled || map_out == nil {
		return true
	}
	if sm.failed {
		return false
	}
	_ = base.pre_size(map_out, sm.mappings.len_bytes + 256)
	ok := base.push_string(map_out, "{\"version\":3,\"file\":")
	ok = ok && base.push_json_string(map_out, sm.js_file_name)
	ok = ok && base.push_string(map_out, ",\"sources\":[")
	ok = ok && base.push_json_string(map_out, sm.source_name)
	ok = ok && base.push_string(map_out, "],\"names\":[],\"mappings\":\"")
	ok = ok && base.push_string(map_out, base.get_builder_string(&sm.mappings))
	ok = ok && base.push_string(map_out, "\"}\n")
	return ok
}

@(private = "package")
sm_destroy :: proc(sm: ^Source_Map_Writer, scratch: mem.Allocator) {
	if !sm.enabled {
		return
	}
	base.builder_destroy(&sm.mappings)
	if len(sm.line_starts) > 0 && scratch.procedure != nil {
		mem.free_with_size(
			raw_data(sm.line_starts),
			len(sm.line_starts) * size_of(u32),
			scratch,
		)
	}
	sm^ = {}
}
