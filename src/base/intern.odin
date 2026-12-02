package base

import "core:mem"

FNV1A_OFFSET_BASIS_64 :: u64(14695981039346656037)
FNV1A_PRIME_64        :: u64(1099511628211)

Intern_Entry :: struct {
	offset_bytes: u32,
	len_bytes:    u32,
	hash:         u64,
}

String_Interner :: struct {
	allocator:       mem.Allocator,
	bytes:           []byte,
	bytes_used:      u32,
	max_bytes:       u32,
	entries:         []Intern_Entry,
	entry_count:     u32,
	max_entry_count: u32,
	slots:           []Str_Id,
}

get_string :: proc {
	get_builder_string,
	get_interned_string,
}

hash_fnv1a_64 :: proc(text: string) -> u64 {
	hash := FNV1A_OFFSET_BASIS_64
	raw := transmute([]byte)text
	for b in raw {
		hash ~= u64(b)
		hash *= FNV1A_PRIME_64
	}
	return hash
}

interner_init :: proc(
	interner: ^String_Interner,
	allocator: mem.Allocator,
	max_bytes: u32 = MAX_STRING_INTERN_BYTES,
	max_entry_count: u32 = MAX_STRING_INTERN_COUNT,
) {
	assert(interner != nil)
	assert(allocator.procedure != nil)
	interner^ = String_Interner{
		allocator       = allocator,
		max_bytes       = max_bytes,
		max_entry_count = max_entry_count,
	}
}

interner_destroy :: proc(interner: ^String_Interner) {
	assert(interner != nil)
	if len(interner.bytes) > 0 {
		mem.free_with_size(raw_data(interner.bytes), len(interner.bytes), interner.allocator)
	}
	if len(interner.entries) > 0 {
		mem.free_with_size(
			raw_data(interner.entries),
			len(interner.entries) * size_of(Intern_Entry),
			interner.allocator,
		)
	}
	if len(interner.slots) > 0 {
		mem.free_with_size(
			raw_data(interner.slots),
			len(interner.slots) * size_of(Str_Id),
			interner.allocator,
		)
	}
	interner^ = {}
}

get_interned_string :: proc(interner: ^String_Interner, id: Str_Id) -> string {
	assert(interner != nil)
	index := u32(id)
	assert(index > 0 && index <= interner.entry_count)
	entry := interner.entries[index]
	end_bytes := entry.offset_bytes + entry.len_bytes
	assert(end_bytes <= interner.bytes_used)
	return string(interner.bytes[entry.offset_bytes:end_bytes])
}

@(private = "file")
find_string_hashed :: proc(interner: ^String_Interner, text: string, hash: u64) -> (Str_Id, bool) {
	if interner.entry_count == 0 || len(interner.slots) == 0 {
		return INVALID_STR, false
	}
	slot_count := u32(len(interner.slots))
	assert(slot_count > 0 && (slot_count & (slot_count - 1)) == 0)
	mask := slot_count - 1
	slot_index := u32(hash & u64(mask))
	for step := u32(0); step < slot_count; step += 1 {
		candidate := interner.slots[slot_index]
		if candidate == INVALID_STR {
			return INVALID_STR, false
		}
		entry := interner.entries[u32(candidate)]
		if entry.hash == hash && int(entry.len_bytes) == len(text) {
			end_bytes := entry.offset_bytes + entry.len_bytes
			existing := string(interner.bytes[entry.offset_bytes:end_bytes])
			if existing == text {
				return candidate, true
			}
		}
		slot_index = (slot_index + 1) & mask
	}
	return INVALID_STR, false
}

find_string :: proc(interner: ^String_Interner, text: string) -> (Str_Id, bool) {
	assert(interner != nil)
	if interner.entry_count == 0 || len(interner.slots) == 0 {
		return INVALID_STR, false
	}
	return find_string_hashed(interner, text, hash_fnv1a_64(text))
}

@(private = "file")
interner_grow_bytes :: proc(interner: ^String_Interner, needed_bytes: u32) -> bool {
	if needed_bytes <= u32(len(interner.bytes)) {
		return true
	}
	if needed_bytes > interner.max_bytes {
		return false
	}
	new_cap_bytes := max(u32(256), u32(len(interner.bytes)))
	if new_cap_bytes > interner.max_bytes {
		new_cap_bytes = interner.max_bytes
	}
	for new_cap_bytes < needed_bytes {
		if new_cap_bytes > interner.max_bytes / 2 {
			new_cap_bytes = interner.max_bytes
			break
		}
		new_cap_bytes *= 2
	}
	if len(interner.bytes) == 0 {
		fresh, err := interner.allocator.procedure(
			interner.allocator.data,
			.Alloc_Non_Zeroed,
			int(new_cap_bytes),
			align_of(byte),
			nil,
			0,
		)
		if err != nil {
			return false
		}
		interner.bytes = fresh[:new_cap_bytes]
		return true
	}
	resized, err := interner.allocator.procedure(
		interner.allocator.data,
		.Resize_Non_Zeroed,
		int(new_cap_bytes),
		align_of(byte),
		raw_data(interner.bytes),
		len(interner.bytes),
	)
	if err != nil {
		return false
	}
	interner.bytes = resized[:new_cap_bytes]
	return true
}

@(private = "file")
interner_grow_entries :: proc(interner: ^String_Interner, needed_entry_count: u32) -> bool {
	if needed_entry_count > interner.max_entry_count {
		return false
	}
	needed_slots, add_ok := checked_add_u32(needed_entry_count, 1)
	if !add_ok {
		return false
	}
	if needed_slots <= u32(len(interner.entries)) {
		return true
	}
	max_slots, max_ok := checked_add_u32(interner.max_entry_count, 1)
	if !max_ok {
		return false
	}
	new_cap := max(u32(64), u32(len(interner.entries)))
	if new_cap > max_slots {
		new_cap = max_slots
	}
	for new_cap < needed_slots {
		if new_cap > max_slots / 2 {
			new_cap = max_slots
			break
		}
		new_cap *= 2
	}
	new_bytes, mul_ok := checked_mul_u32(new_cap, u32(size_of(Intern_Entry)))
	if !mul_ok {
		return false
	}
	was_empty := len(interner.entries) == 0
	raw_buf: []byte
	err: mem.Allocator_Error
	if was_empty {
		raw_buf, err = interner.allocator.procedure(
			interner.allocator.data,
			.Alloc_Non_Zeroed,
			int(new_bytes),
			align_of(Intern_Entry),
			nil,
			0,
		)
	} else {
		raw_buf, err = interner.allocator.procedure(
			interner.allocator.data,
			.Resize_Non_Zeroed,
			int(new_bytes),
			align_of(Intern_Entry),
			raw_data(interner.entries),
			len(interner.entries) * size_of(Intern_Entry),
		)
	}
	if err != nil {
		return false
	}
	interner.entries = ([^]Intern_Entry)(raw_data(raw_buf))[:new_cap]
	if was_empty {
		interner.entries[0] = {}
	}
	return true
}

@(private = "file")
interner_insert_slot_unchecked :: proc(slots: []Str_Id, hash: u64, id: Str_Id) {
	slot_count := u32(len(slots))
	assert(slot_count > 0 && (slot_count & (slot_count - 1)) == 0)
	mask := slot_count - 1
	slot_index := u32(hash & u64(mask))
	for step := u32(0); step < slot_count; step += 1 {
		if slots[slot_index] == INVALID_STR {
			slots[slot_index] = id
			return
		}
		slot_index = (slot_index + 1) & mask
	}
	unreachable()
}

@(private = "file")
interner_grow_slots :: proc(interner: ^String_Interner, needed_entry_count: u32) -> bool {
	if len(interner.slots) > 0 && u64(needed_entry_count) * 10 <= u64(len(interner.slots)) * 7 {
		return true
	}
	new_slot_count := max(u32(64), u32(len(interner.slots)))
	for u64(needed_entry_count) * 10 > u64(new_slot_count) * 7 {
		if new_slot_count > max(u32) / 2 {
			return false
		}
		new_slot_count *= 2
	}
	new_bytes, mul_ok := checked_mul_u32(new_slot_count, u32(size_of(Str_Id)))
	if !mul_ok {
		return false
	}
	raw_buf, err := interner.allocator.procedure(
		interner.allocator.data,
		.Alloc,
		int(new_bytes),
		align_of(Str_Id),
		nil,
		0,
	)
	if err != nil {
		return false
	}
	new_slots := ([^]Str_Id)(raw_data(raw_buf))[:new_slot_count]
	for idx := u32(1); idx <= interner.entry_count; idx += 1 {
		interner_insert_slot_unchecked(new_slots, interner.entries[idx].hash, Str_Id(idx))
	}
	if len(interner.slots) > 0 {
		mem.free_with_size(
			raw_data(interner.slots),
			len(interner.slots) * size_of(Str_Id),
			interner.allocator,
		)
	}
	interner.slots = new_slots
	return true
}

intern_string :: proc(interner: ^String_Interner, text: string) -> (Str_Id, bool) {
	assert(interner != nil)
	hash := hash_fnv1a_64(text)
	if existing, found := find_string_hashed(interner, text, hash); found {
		return existing, true
	}
	text_len_bytes, len_ok := int_to_u32(len(text))
	if !len_ok {
		return INVALID_STR, false
	}
	new_bytes_used, add_ok := checked_add_u32(interner.bytes_used, text_len_bytes)
	if !add_ok || new_bytes_used > interner.max_bytes {
		return INVALID_STR, false
	}
	if interner.entry_count >= interner.max_entry_count {
		return INVALID_STR, false
	}
	new_entry_count := interner.entry_count + 1
	if !interner_grow_bytes(interner, new_bytes_used) {
		return INVALID_STR, false
	}
	if !interner_grow_entries(interner, new_entry_count) {
		return INVALID_STR, false
	}
	if !interner_grow_slots(interner, new_entry_count) {
		return INVALID_STR, false
	}
	offset_bytes := interner.bytes_used
	if text_len_bytes > 0 {
		copy(interner.bytes[offset_bytes:new_bytes_used], transmute([]byte)text)
	}
	interner.entries[new_entry_count] = Intern_Entry{
		offset_bytes = offset_bytes,
		len_bytes    = text_len_bytes,
		hash         = hash,
	}
	new_id := Str_Id(new_entry_count)
	interner_insert_slot_unchecked(interner.slots, hash, new_id)
	interner.bytes_used = new_bytes_used
	interner.entry_count = new_entry_count
	return new_id, true
}
