package base

import "core:mem"
import "core:strconv"

HEX_DIGITS_LOWER :: "0123456789abcdef"

Byte_Builder :: struct {
	allocator:          mem.Allocator,
	data:               []byte,
	len_bytes:          u32,
	max_capacity_bytes: u32,
}

builder_init :: proc(
	builder: ^Byte_Builder,
	allocator: mem.Allocator,
	max_capacity_bytes: u32 = MAX_EMIT_BYTES,
) {
	assert(builder != nil)
	assert(allocator.procedure != nil)
	builder^ = Byte_Builder{
		allocator          = allocator,
		max_capacity_bytes = max_capacity_bytes,
	}
}

builder_destroy :: proc(builder: ^Byte_Builder) {
	assert(builder != nil)
	if len(builder.data) > 0 {
		mem.free_with_size(raw_data(builder.data), len(builder.data), builder.allocator)
	}
	builder^ = {}
}

@(private = "file")
builder_alloc_capacity :: proc(builder: ^Byte_Builder, target_capacity_bytes: u32) -> bool {
	assert(builder != nil)
	assert(target_capacity_bytes <= builder.max_capacity_bytes)
	assert(builder.len_bytes <= u32(len(builder.data)))
	if target_capacity_bytes <= u32(len(builder.data)) {
		return true
	}
	if len(builder.data) == 0 {
		fresh, err := builder.allocator.procedure(
			builder.allocator.data,
			.Alloc_Non_Zeroed,
			int(target_capacity_bytes),
			align_of(byte),
			nil,
			0,
		)
		if err != nil {
			return false
		}
		builder.data = fresh[:target_capacity_bytes]
		return true
	}
	resized, err := builder.allocator.procedure(
		builder.allocator.data,
		.Resize_Non_Zeroed,
		int(target_capacity_bytes),
		align_of(byte),
		raw_data(builder.data),
		len(builder.data),
	)
	if err != nil {
		return false
	}
	builder.data = resized[:target_capacity_bytes]
	return true
}

@(private = "file")
builder_ensure_capacity :: proc(builder: ^Byte_Builder, extra_bytes: u32) -> bool {
	assert(builder != nil)
	assert(builder.len_bytes <= u32(len(builder.data)))
	needed_bytes, add_ok := checked_add_u32(builder.len_bytes, extra_bytes)
	if !add_ok || needed_bytes > builder.max_capacity_bytes {
		return false
	}
	if needed_bytes <= u32(len(builder.data)) {
		return true
	}
	new_cap_bytes := max(u32(64), u32(len(builder.data)))
	if new_cap_bytes > builder.max_capacity_bytes {
		new_cap_bytes = builder.max_capacity_bytes
	}
	for new_cap_bytes < needed_bytes {
		if new_cap_bytes > builder.max_capacity_bytes / 2 {
			new_cap_bytes = builder.max_capacity_bytes
			break
		}
		new_cap_bytes *= 2
	}
	assert(new_cap_bytes >= needed_bytes)
	assert(new_cap_bytes <= builder.max_capacity_bytes)
	return builder_alloc_capacity(builder, new_cap_bytes)
}

pre_size :: proc(builder: ^Byte_Builder, min_capacity_bytes: u32) -> bool {
	assert(builder != nil)
	assert(builder.len_bytes <= u32(len(builder.data)))
	if min_capacity_bytes > builder.max_capacity_bytes {
		return false
	}
	return builder_alloc_capacity(builder, min_capacity_bytes)
}

push_byte :: proc(builder: ^Byte_Builder, value: byte) -> bool {
	assert(builder != nil)
	if !builder_ensure_capacity(builder, 1) {
		return false
	}
	builder.data[builder.len_bytes] = value
	builder.len_bytes += 1
	return true
}

push_bytes :: proc(builder: ^Byte_Builder, bytes: []byte) -> bool {
	assert(builder != nil)
	count_bytes, count_ok := int_to_u32(len(bytes))
	if !count_ok {
		return false
	}
	if count_bytes == 0 {
		return true
	}
	if !builder_ensure_capacity(builder, count_bytes) {
		return false
	}
	dst := builder.data[builder.len_bytes : builder.len_bytes + count_bytes]
	copy(dst, bytes)
	builder.len_bytes += count_bytes
	return true
}

push_string :: proc(builder: ^Byte_Builder, text: string) -> bool {
	return push_bytes(builder, transmute([]byte)text)
}

push_i64 :: proc(builder: ^Byte_Builder, value: i64) -> bool {
	buf: [32]byte
	text, ok := strconv.write_int(buf[:], value, 10)
	assert(ok)
	return push_string(builder, text)
}

push_u64 :: proc(builder: ^Byte_Builder, value: u64) -> bool {
	buf: [32]byte
	text, ok := strconv.write_uint(buf[:], value, 10)
	assert(ok)
	return push_string(builder, text)
}

push_f64 :: proc(builder: ^Byte_Builder, value: f64) -> bool {
	buf: [64]byte
	canonical := canonicalize_f64(value)
	text, ok := strconv.write_float(buf[:], canonical, 'g', -1, 64, {})
	assert(ok)
	return push_string(builder, text)
}

@(private = "file")
json_escaped_len_bytes :: proc(text: string) -> (u32, bool) {
	total_bytes: u32 = 0
	raw := transmute([]byte)text
	for ch in raw {
		add_bytes: u32 = 1
		switch ch {
		case '"', '\\', '\b', '\f', '\n', '\r', '\t':
			add_bytes = 2
		case 0x00 ..= 0x07, 0x0b, 0x0e ..= 0x1f:
			add_bytes = 6
		}
		next_total, ok := checked_add_u32(total_bytes, add_bytes)
		if !ok {
			return 0, false
		}
		total_bytes = next_total
	}
	return total_bytes, true
}

@(private = "file")
write_json_escaped_unchecked :: proc(builder: ^Byte_Builder, text: string) {
	raw := transmute([]byte)text
	hex := HEX_DIGITS_LOWER
	pos := builder.len_bytes
	for ch in raw {
		if ch >= 0x20 && ch != '"' && ch != '\\' {
			builder.data[pos] = ch
			pos += 1
			continue
		}
		if ch == '"' || ch == '\\' {
			builder.data[pos] = '\\'
			builder.data[pos + 1] = ch
			pos += 2
		} else if ch == '\b' {
			builder.data[pos] = '\\'
			builder.data[pos + 1] = 'b'
			pos += 2
		} else if ch == '\f' {
			builder.data[pos] = '\\'
			builder.data[pos + 1] = 'f'
			pos += 2
		} else if ch == '\n' {
			builder.data[pos] = '\\'
			builder.data[pos + 1] = 'n'
			pos += 2
		} else if ch == '\r' {
			builder.data[pos] = '\\'
			builder.data[pos + 1] = 'r'
			pos += 2
		} else if ch == '\t' {
			builder.data[pos] = '\\'
			builder.data[pos + 1] = 't'
			pos += 2
		} else {
			builder.data[pos] = '\\'
			builder.data[pos + 1] = 'u'
			builder.data[pos + 2] = '0'
			builder.data[pos + 3] = '0'
			builder.data[pos + 4] = hex[(ch >> 4) & 0x0f]
			builder.data[pos + 5] = hex[ch & 0x0f]
			pos += 6
		}
	}
	builder.len_bytes = pos
}

push_json_escaped :: proc(builder: ^Byte_Builder, text: string) -> bool {
	assert(builder != nil)
	needed_bytes, len_ok := json_escaped_len_bytes(text)
	if !len_ok {
		return false
	}
	if needed_bytes == 0 {
		return true
	}
	if !builder_ensure_capacity(builder, needed_bytes) {
		return false
	}
	expected_end := builder.len_bytes + needed_bytes
	write_json_escaped_unchecked(builder, text)
	assert(builder.len_bytes == expected_end)
	return true
}

push_json_string :: proc(builder: ^Byte_Builder, text: string) -> bool {
	assert(builder != nil)
	escaped_bytes, len_ok := json_escaped_len_bytes(text)
	if !len_ok {
		return false
	}
	total_bytes, add_ok := checked_add_u32(escaped_bytes, 2)
	if !add_ok {
		return false
	}
	if !builder_ensure_capacity(builder, total_bytes) {
		return false
	}
	expected_end := builder.len_bytes + total_bytes
	builder.data[builder.len_bytes] = '"'
	builder.len_bytes += 1
	write_json_escaped_unchecked(builder, text)
	builder.data[builder.len_bytes] = '"'
	builder.len_bytes += 1
	assert(builder.len_bytes == expected_end)
	return true
}

get_bytes :: proc(builder: ^Byte_Builder) -> []byte {
	assert(builder != nil)
	assert(builder.len_bytes <= u32(len(builder.data)))
	return builder.data[:builder.len_bytes]
}

get_builder_string :: proc(builder: ^Byte_Builder) -> string {
	return string(get_bytes(builder))
}

reset :: proc(builder: ^Byte_Builder) {
	assert(builder != nil)
	builder.len_bytes = 0
}
