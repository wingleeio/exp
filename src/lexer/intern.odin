package lexer

import "core:mem"
import "exp:base"

MAX_LOCAL_SYMS_PER_MODULE :: u32(262_144)

SYM_KW_FN       :: base.Str_Id(1)
SYM_KW_DO       :: base.Str_Id(2)
SYM_KW_END      :: base.Str_Id(3)
SYM_KW_IF       :: base.Str_Id(4)
SYM_KW_THEN     :: base.Str_Id(5)
SYM_KW_ELSE     :: base.Str_Id(6)
SYM_KW_MATCH    :: base.Str_Id(7)
SYM_KW_WITH     :: base.Str_Id(8)
SYM_KW_TYPE     :: base.Str_Id(9)
SYM_KW_STRUCT   :: base.Str_Id(10)
SYM_KW_ENUM     :: base.Str_Id(11)
SYM_KW_TRAIT    :: base.Str_Id(12)
SYM_KW_EFFECT   :: base.Str_Id(13)
SYM_KW_HANDLER  :: base.Str_Id(14)
SYM_KW_HANDLE   :: base.Str_Id(15)
SYM_KW_USE      :: base.Str_Id(16)
SYM_KW_FOR      :: base.Str_Id(17)
SYM_KW_IN       :: base.Str_Id(18)
SYM_KW_WHILE    :: base.Str_Id(19)
SYM_KW_LOOP     :: base.Str_Id(20)
SYM_KW_BREAK    :: base.Str_Id(21)
SYM_KW_CONTINUE :: base.Str_Id(22)
SYM_KW_RETURN   :: base.Str_Id(23)
SYM_KW_DEFER    :: base.Str_Id(24)
SYM_KW_IMPORT   :: base.Str_Id(25)
SYM_KW_EXPORT   :: base.Str_Id(26)
SYM_KW_TRUE     :: base.Str_Id(27)
SYM_KW_FALSE    :: base.Str_Id(28)
SYM_KW_AND      :: base.Str_Id(29)
SYM_KW_OR       :: base.Str_Id(30)
SYM_KW_NOT      :: base.Str_Id(31)
SYM_VALUE       :: base.Str_Id(32)
SYM_DISTINCT    :: base.Str_Id(33)
SYM_SELF        :: base.Str_Id(34)
SYM_WHERE       :: base.Str_Id(35)
SYM_WILDCARD    :: base.Str_Id(36)
SYM_FAIL        :: base.Str_Id(37)
SYM_FAIL_EFF    :: base.Str_Id(38)
SYM_RAISE       :: base.Str_Id(39)

PERSISTENT_STR_COUNT :: u32(40)
FIRST_LOCAL_STR_ID   :: base.Str_Id(PERSISTENT_STR_COUNT)

@(rodata)
PERSISTENT_STRINGS := [PERSISTENT_STR_COUNT]string{
	0  = "",
	1  = "fn",
	2  = "do",
	3  = "end",
	4  = "if",
	5  = "then",
	6  = "else",
	7  = "match",
	8  = "with",
	9  = "type",
	10 = "struct",
	11 = "enum",
	12 = "trait",
	13 = "effect",
	14 = "handler",
	15 = "handle",
	16 = "use",
	17 = "for",
	18 = "in",
	19 = "while",
	20 = "loop",
	21 = "break",
	22 = "continue",
	23 = "return",
	24 = "defer",
	25 = "import",
	26 = "export",
	27 = "true",
	28 = "false",
	29 = "and",
	30 = "or",
	31 = "not",
	32 = "value",
	33 = "distinct",
	34 = "self",
	35 = "where",
	36 = "_",
	37 = "fail",
	38 = "Fail",
	39 = "raise",
}

Local_Intern_Entry :: struct {
	ptr:       [^]byte,
	len_bytes: u32,
	hash:      u32,
}

#assert(size_of(Local_Intern_Entry) == size_of(rawptr) + 8)

Local_Interner :: struct {
	allocator:       mem.Allocator,
	entries:         []Local_Intern_Entry,
	entry_count:     u32,
	max_entry_count: u32,
	slots:           []base.Str_Id,
}

fold_hash_u32 :: proc(hash: u64) -> u32 {
	return u32(hash ~ (hash >> 32))
}

hash_bytes_fnv1a_32 :: proc(text: string) -> u32 {
	hash := base.FNV1A_OFFSET_BASIS_64
	raw := transmute([]byte)text
	for b in raw {
		hash ~= u64(b)
		hash *= base.FNV1A_PRIME_64
	}
	return fold_hash_u32(hash)
}

@(private = "file")
lookup_keyword_len2_to_4 :: proc(text: string) -> (Token_Kind, base.Str_Id, bool) {
	if len(text) == 2 {
		if text == "fn" {
			return .Kw_Fn, SYM_KW_FN, true
		}
		if text == "do" {
			return .Kw_Do, SYM_KW_DO, true
		}
		if text == "if" {
			return .Kw_If, SYM_KW_IF, true
		}
		if text == "in" {
			return .Kw_In, SYM_KW_IN, true
		}
		if text == "or" {
			return .Kw_Or, SYM_KW_OR, true
		}
		return .Invalid, base.INVALID_STR, false
	}
	if len(text) == 3 {
		if text == "end" {
			return .Kw_End, SYM_KW_END, true
		}
		if text == "use" {
			return .Kw_Use, SYM_KW_USE, true
		}
		if text == "for" {
			return .Kw_For, SYM_KW_FOR, true
		}
		if text == "and" {
			return .Kw_And, SYM_KW_AND, true
		}
		if text == "not" {
			return .Kw_Not, SYM_KW_NOT, true
		}
		return .Invalid, base.INVALID_STR, false
	}
	if text == "then" {
		return .Kw_Then, SYM_KW_THEN, true
	}
	if text == "else" {
		return .Kw_Else, SYM_KW_ELSE, true
	}
	if text == "with" {
		return .Kw_With, SYM_KW_WITH, true
	}
	if text == "type" {
		return .Kw_Type, SYM_KW_TYPE, true
	}
	if text == "enum" {
		return .Kw_Enum, SYM_KW_ENUM, true
	}
	if text == "loop" {
		return .Kw_Loop, SYM_KW_LOOP, true
	}
	if text == "true" {
		return .Kw_True, SYM_KW_TRUE, true
	}
	return .Invalid, base.INVALID_STR, false
}

@(private = "file")
lookup_keyword_len5_to_8 :: proc(text: string) -> (Token_Kind, base.Str_Id, bool) {
	if len(text) == 5 {
		if text == "match" {
			return .Kw_Match, SYM_KW_MATCH, true
		}
		if text == "while" {
			return .Kw_While, SYM_KW_WHILE, true
		}
		if text == "break" {
			return .Kw_Break, SYM_KW_BREAK, true
		}
		if text == "defer" {
			return .Kw_Defer, SYM_KW_DEFER, true
		}
		if text == "false" {
			return .Kw_False, SYM_KW_FALSE, true
		}
		if text == "trait" {
			return .Kw_Trait, SYM_KW_TRAIT, true
		}
		return .Invalid, base.INVALID_STR, false
	}
	if len(text) == 6 {
		if text == "struct" {
			return .Kw_Struct, SYM_KW_STRUCT, true
		}
		if text == "effect" {
			return .Kw_Effect, SYM_KW_EFFECT, true
		}
		if text == "handle" {
			return .Kw_Handle, SYM_KW_HANDLE, true
		}
		if text == "return" {
			return .Kw_Return, SYM_KW_RETURN, true
		}
		if text == "import" {
			return .Kw_Import, SYM_KW_IMPORT, true
		}
		if text == "export" {
			return .Kw_Export, SYM_KW_EXPORT, true
		}
		return .Invalid, base.INVALID_STR, false
	}
	if len(text) == 7 {
		if text == "handler" {
			return .Kw_Handler, SYM_KW_HANDLER, true
		}
		return .Invalid, base.INVALID_STR, false
	}
	if text == "continue" {
		return .Kw_Continue, SYM_KW_CONTINUE, true
	}
	return .Invalid, base.INVALID_STR, false
}

lookup_keyword :: proc(text: string) -> (Token_Kind, base.Str_Id, bool) {
	n := len(text)
	if n < 2 || n > 8 {
		return .Invalid, base.INVALID_STR, false
	}
	if n <= 4 {
		return lookup_keyword_len2_to_4(text)
	}
	return lookup_keyword_len5_to_8(text)
}

find_contextual_word :: proc(text: string) -> (base.Str_Id, bool) {
	n := len(text)
	if n == 1 && text[0] == '_' {
		return SYM_WILDCARD, true
	}
	if n == 4 {
		if text == "self" {
			return SYM_SELF, true
		}
		if text == "fail" {
			return SYM_FAIL, true
		}
		if text == "Fail" {
			return SYM_FAIL_EFF, true
		}
	}
	if n == 5 {
		if text == "value" {
			return SYM_VALUE, true
		}
		if text == "where" {
			return SYM_WHERE, true
		}
		if text == "raise" {
			return SYM_RAISE, true
		}
	}
	if n == 8 && text == "distinct" {
		return SYM_DISTINCT, true
	}
	return base.INVALID_STR, false
}

find_persistent_str :: proc(text: string) -> (base.Str_Id, bool) {
	if _, kw_id, is_kw := lookup_keyword(text); is_kw {
		return kw_id, true
	}
	return find_contextual_word(text)
}

local_interner_init :: proc(
	it: ^Local_Interner,
	allocator: mem.Allocator,
	max_entry_count: u32 = MAX_LOCAL_SYMS_PER_MODULE,
) {
	assert(it != nil)
	assert(allocator.procedure != nil)
	it^ = Local_Interner{
		allocator       = allocator,
		max_entry_count = max_entry_count,
	}
}

local_interner_destroy :: proc(it: ^Local_Interner) {
	assert(it != nil)
	if len(it.entries) > 0 {
		mem.free_with_size(
			raw_data(it.entries),
			len(it.entries) * size_of(Local_Intern_Entry),
			it.allocator,
		)
	}
	if len(it.slots) > 0 {
		mem.free_with_size(
			raw_data(it.slots),
			len(it.slots) * size_of(base.Str_Id),
			it.allocator,
		)
	}
	it^ = {}
}

get_interned_slice :: proc(it: ^Local_Interner, id: base.Str_Id) -> string {
	index := u32(id)
	assert(index > 0)
	if index < PERSISTENT_STR_COUNT {
		return PERSISTENT_STRINGS[index]
	}
	assert(it != nil)
	local_idx := index - PERSISTENT_STR_COUNT
	assert(local_idx < it.entry_count)
	entry := it.entries[local_idx]
	if entry.len_bytes == 0 {
		return ""
	}
	assert(entry.ptr != nil)
	return string(entry.ptr[:entry.len_bytes])
}

@(private = "file")
find_local_hashed :: proc(it: ^Local_Interner, text: string, hash: u32) -> (base.Str_Id, bool) {
	if it.entry_count == 0 || len(it.slots) == 0 {
		return base.INVALID_STR, false
	}
	slot_count := u32(len(it.slots))
	assert(slot_count > 0 && (slot_count & (slot_count - 1)) == 0)
	mask := slot_count - 1
	slot_idx := hash & mask
	for step := u32(0); step < slot_count; step += 1 {
		candidate := it.slots[slot_idx]
		if candidate == base.INVALID_STR {
			return base.INVALID_STR, false
		}
		local_idx := u32(candidate) - PERSISTENT_STR_COUNT
		assert(local_idx < it.entry_count)
		entry := it.entries[local_idx]
		if entry.hash == hash && int(entry.len_bytes) == len(text) {
			existing := "" if entry.len_bytes == 0 else string(entry.ptr[:entry.len_bytes])
			if existing == text {
				return candidate, true
			}
		}
		slot_idx = (slot_idx + 1) & mask
	}
	return base.INVALID_STR, false
}

find_interned_slice :: proc(it: ^Local_Interner, text: string) -> (base.Str_Id, bool) {
	assert(it != nil)
	if persistent_id, found := find_persistent_str(text); found {
		return persistent_id, true
	}
	hash := hash_bytes_fnv1a_32(text)
	return find_local_hashed(it, text, hash)
}

@(private = "file")
local_interner_grow_entries :: proc(it: ^Local_Interner, needed_count: u32) -> bool {
	if needed_count > it.max_entry_count {
		return false
	}
	if needed_count <= u32(len(it.entries)) {
		return true
	}
	new_cap := max(u32(128), u32(len(it.entries)))
	if new_cap > it.max_entry_count {
		new_cap = it.max_entry_count
	}
	for new_cap < needed_count {
		if new_cap > it.max_entry_count / 2 {
			new_cap = it.max_entry_count
			break
		}
		new_cap *= 2
	}
	new_bytes, mul_ok := base.checked_mul_u32(new_cap, u32(size_of(Local_Intern_Entry)))
	if !mul_ok {
		return false
	}
	raw_buf: []byte
	err: mem.Allocator_Error
	if len(it.entries) == 0 {
		raw_buf, err = it.allocator.procedure(
			it.allocator.data,
			.Alloc_Non_Zeroed,
			int(new_bytes),
			align_of(Local_Intern_Entry),
			nil,
			0,
		)
	} else {
		raw_buf, err = it.allocator.procedure(
			it.allocator.data,
			.Resize_Non_Zeroed,
			int(new_bytes),
			align_of(Local_Intern_Entry),
			raw_data(it.entries),
			len(it.entries) * size_of(Local_Intern_Entry),
		)
	}
	if err != nil {
		return false
	}
	it.entries = ([^]Local_Intern_Entry)(raw_data(raw_buf))[:new_cap]
	return true
}

@(private = "file")
local_insert_slot_unchecked :: proc(slots: []base.Str_Id, hash: u32, id: base.Str_Id) {
	slot_count := u32(len(slots))
	assert(slot_count > 0 && (slot_count & (slot_count - 1)) == 0)
	mask := slot_count - 1
	slot_idx := hash & mask
	for step := u32(0); step < slot_count; step += 1 {
		if slots[slot_idx] == base.INVALID_STR {
			slots[slot_idx] = id
			return
		}
		slot_idx = (slot_idx + 1) & mask
	}
	unreachable()
}

@(private = "file")
local_interner_grow_slots :: proc(it: ^Local_Interner, needed_count: u32) -> bool {
	if len(it.slots) > 0 && u64(needed_count) * 2 <= u64(len(it.slots)) {
		return true
	}
	new_slot_count := max(u32(256), u32(len(it.slots)))
	for u64(needed_count) * 2 > u64(new_slot_count) {
		if new_slot_count > max(u32) / 2 {
			return false
		}
		new_slot_count *= 2
	}
	new_bytes, mul_ok := base.checked_mul_u32(new_slot_count, u32(size_of(base.Str_Id)))
	if !mul_ok {
		return false
	}
	raw_buf, err := it.allocator.procedure(
		it.allocator.data,
		.Alloc,
		int(new_bytes),
		align_of(base.Str_Id),
		nil,
		0,
	)
	if err != nil {
		return false
	}
	new_slots := ([^]base.Str_Id)(raw_data(raw_buf))[:new_slot_count]
	for idx := u32(0); idx < it.entry_count; idx += 1 {
		id := base.Str_Id(PERSISTENT_STR_COUNT + idx)
		local_insert_slot_unchecked(new_slots, it.entries[idx].hash, id)
	}
	if len(it.slots) > 0 {
		mem.free_with_size(
			raw_data(it.slots),
			len(it.slots) * size_of(base.Str_Id),
			it.allocator,
		)
	}
	it.slots = new_slots
	return true
}

intern_slice_local_only :: proc(
	it: ^Local_Interner,
	src: string,
	start: u32,
	length: u32,
	hash: u32,
) -> (base.Str_Id, bool) {
	assert(it != nil)
	end_bytes, add_ok := base.checked_add_u32(start, length)
	assert(add_ok && int(end_bytes) <= len(src))
	text := src[start:end_bytes]
	if existing_id, found := find_local_hashed(it, text, hash); found {
		return existing_id, true
	}
	if it.entry_count >= it.max_entry_count {
		return base.INVALID_STR, false
	}
	raw_id, id_ok := base.checked_add_u32(PERSISTENT_STR_COUNT, it.entry_count)
	if !id_ok {
		return base.INVALID_STR, false
	}
	new_count := it.entry_count + 1
	if !local_interner_grow_entries(it, new_count) {
		return base.INVALID_STR, false
	}
	if !local_interner_grow_slots(it, new_count) {
		return base.INVALID_STR, false
	}
	entry_ptr: [^]byte = raw_data(text) if length > 0 else nil
	it.entries[it.entry_count] = Local_Intern_Entry{
		ptr       = entry_ptr,
		len_bytes = length,
		hash      = hash,
	}
	new_id := base.Str_Id(raw_id)
	local_insert_slot_unchecked(it.slots, hash, new_id)
	it.entry_count = new_count
	return new_id, true
}

intern_slice_hashed :: proc(
	it: ^Local_Interner,
	src: string,
	start: u32,
	length: u32,
	hash: u32,
) -> (base.Str_Id, bool) {
	assert(it != nil)
	end_bytes, add_ok := base.checked_add_u32(start, length)
	assert(add_ok && int(end_bytes) <= len(src))
	text := src[start:end_bytes]
	if persistent_id, found := find_persistent_str(text); found {
		return persistent_id, true
	}
	return intern_slice_local_only(it, src, start, length, hash)
}

intern_slice :: proc(
	it: ^Local_Interner,
	src: string,
	start: u32,
	length: u32,
) -> (base.Str_Id, bool) {
	assert(it != nil)
	end_bytes, add_ok := base.checked_add_u32(start, length)
	assert(add_ok && int(end_bytes) <= len(src))
	text := src[start:end_bytes]
	hash := hash_bytes_fnv1a_32(text)
	return intern_slice_hashed(it, src, start, length, hash)
}
