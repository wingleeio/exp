package ast

import "core:mem"
import "core:unicode/utf8"
import "exp:base"

SWAR_NEWLINE_MASK :: u64(0x0A0A_0A0A_0A0A_0A0A)
SWAR_LO_BITS      :: u64(0x0101_0101_0101_0101)
SWAR_HI_BITS      :: u64(0x8080_8080_8080_8080)

Line_Index :: struct {
	allocator:        mem.Allocator,
	line_starts:      []u32,
	source_len_bytes: u32,
}

@(private = "file")
swar_has_newline :: proc(word: u64) -> bool {
	x := word ~ SWAR_NEWLINE_MASK
	return ((x - SWAR_LO_BITS) & ~x & SWAR_HI_BITS) != 0
}

@(private = "file")
count_newlines_swar :: proc(raw: []byte) -> u32 {
	count: u32 = 0
	total := len(raw)
	pos := 0
	for pos + 8 <= total {
		word: u64
		mem.copy_non_overlapping(&word, &raw[pos], 8)
		if swar_has_newline(word) {
			for k := 0; k < 8; k += 1 {
				if raw[pos + k] == '\n' {
					count += 1
				}
			}
		}
		pos += 8
	}
	for pos < total {
		if raw[pos] == '\n' {
			count += 1
		}
		pos += 1
	}
	return count
}

@(private = "file")
fill_line_starts_swar :: proc(raw: []byte, line_starts: []u32) -> u32 {
	line_starts[0] = 0
	written: u32 = 1
	total := len(raw)
	pos := 0
	for pos + 8 <= total {
		word: u64
		mem.copy_non_overlapping(&word, &raw[pos], 8)
		if swar_has_newline(word) {
			for k := 0; k < 8; k += 1 {
				if raw[pos + k] == '\n' {
					line_starts[written] = u32(pos + k + 1)
					written += 1
				}
			}
		}
		pos += 8
	}
	for pos < total {
		if raw[pos] == '\n' {
			line_starts[written] = u32(pos + 1)
			written += 1
		}
		pos += 1
	}
	return written
}

@(private = "file")
is_ascii_bytes :: proc(bytes: []byte) -> bool {
	total := len(bytes)
	pos := 0
	for pos + 8 <= total {
		word: u64
		mem.copy_non_overlapping(&word, &bytes[pos], 8)
		if (word & SWAR_HI_BITS) != 0 {
			return false
		}
		pos += 8
	}
	for pos < total {
		if bytes[pos] >= 0x80 {
			return false
		}
		pos += 1
	}
	return true
}

line_index_build :: proc(source: string, alloc: mem.Allocator) -> (Line_Index, bool) {
	assert(alloc.procedure != nil)
	source_len_bytes, len_ok := base.int_to_u32(len(source))
	if !len_ok || source_len_bytes == max(u32) {
		return Line_Index{}, false
	}
	raw := transmute([]byte)source
	newline_count := count_newlines_swar(raw)
	line_count, add_ok := base.checked_add_u32(newline_count, 1)
	if !add_ok {
		return Line_Index{}, false
	}
	alloc_bytes, mul_ok := base.checked_mul_u32(line_count, u32(size_of(u32)))
	if !mul_ok {
		return Line_Index{}, false
	}
	raw_buf, err := alloc.procedure(
		alloc.data,
		.Alloc_Non_Zeroed,
		int(alloc_bytes),
		align_of(u32),
		nil,
		0,
	)
	if err != nil {
		return Line_Index{}, false
	}
	line_starts := ([^]u32)(raw_data(raw_buf))[:line_count]
	written := fill_line_starts_swar(raw, line_starts)
	assert(written == line_count)
	return Line_Index{
		allocator        = alloc,
		line_starts      = line_starts,
		source_len_bytes = source_len_bytes,
	}, true
}

line_index_destroy :: proc(idx: ^Line_Index) {
	assert(idx != nil)
	if len(idx.line_starts) > 0 {
		mem.free_with_size(
			raw_data(idx.line_starts),
			len(idx.line_starts) * size_of(u32),
			idx.allocator,
		)
	}
	idx^ = {}
}

line_index_line_count :: proc(idx: ^Line_Index) -> u32 {
	assert(idx != nil)
	return u32(len(idx.line_starts))
}

line_index_resolve :: proc(
	idx: ^Line_Index,
	source: string,
	offset_bytes: u32,
) -> (line: u32, byte_col: u32, utf16_col: u32) {
	assert(idx != nil)
	assert(len(idx.line_starts) >= 1)
	assert(idx.line_starts[0] == 0)
	assert(len(source) == int(idx.source_len_bytes))
	target_bytes := min(offset_bytes, idx.source_len_bytes)
	lo: u32 = 0
	hi := u32(len(idx.line_starts))
	for lo + 1 < hi {
		mid := lo + (hi - lo) / 2
		if idx.line_starts[mid] <= target_bytes {
			lo = mid
		} else {
			hi = mid
		}
	}
	line_start := idx.line_starts[lo]
	assert(line_start <= target_bytes)
	line = lo + 1
	byte_col = (target_bytes - line_start) + 1
	raw := transmute([]byte)source
	if is_ascii_bytes(raw[line_start:target_bytes]) {
		return line, byte_col, byte_col
	}
	utf16_units: u32 = 0
	pos := line_start
	for pos < target_bytes {
		if raw[pos] < 0x80 {
			utf16_units += 1
			pos += 1
			continue
		}
		r, width := utf8.decode_rune_in_string(source[pos:])
		step := u32(width) if width > 0 else u32(1)
		if pos + step > target_bytes {
			break
		}
		pos += step
		if r > 0xffff {
			utf16_units += 2
		} else {
			utf16_units += 1
		}
	}
	return line, byte_col, utf16_units + 1
}
