#+build !wasm32
package base

import "core:mem"
import "core:testing"

@(test)
test_handle_sentinels_and_spans :: proc(t: ^testing.T) {
	testing.expect_value(t, Node_Id{}, INVALID_NODE)
	testing.expect_value(t, Type_Id{}, INVALID_TYPE)
	testing.expect_value(t, Row_Id{}, INVALID_ROW)
	testing.expect_value(t, Sym_Id{}, INVALID_SYM)
	testing.expect_value(t, Module_Id{}, INVALID_MODULE)
	testing.expect_value(t, Core_Id{}, INVALID_CORE)
	testing.expect_value(t, Span_Id{}, INVALID_SPAN)
	testing.expect_value(t, Str_Id{}, INVALID_STR)
	testing.expect_value(t, Diag_Id{}, INVALID_DIAG)
	testing.expect_value(t, Func_Id{}, INVALID_FUNC)
	testing.expect_value(t, Handler_Id{}, INVALID_HANDLER)
	testing.expect_value(t, Effect_Id{}, INVALID_EFFECT)
	testing.expect_value(t, Token_Id{}, INVALID_TOKEN)
	testing.expect_value(t, Var_Id{}, INVALID_VAR)

	left := make_byte_span(4, 10)
	right := make_byte_span(8, 20)
	testing.expect_value(t, get_span_len_bytes(left), u32(6))
	merged := span_merge(left, right)
	testing.expect_value(t, merged.start_bytes, u32(4))
	testing.expect_value(t, merged.end_bytes, u32(20))
}

@(test)
test_pool_cursor_boundaries :: proc(t: ^testing.T) {
	cursor, init_ok := pool_cursor_init(10)
	testing.expect(t, init_ok)

	idx0, ok0 := reserve_slots(&cursor, 0)
	testing.expect(t, ok0)
	testing.expect_value(t, idx0, u32(0))
	testing.expect_value(t, cursor.used_count, u32(0))

	idx1, ok1 := reserve_slots(&cursor, 4)
	testing.expect(t, ok1)
	testing.expect_value(t, idx1, u32(0))
	testing.expect_value(t, cursor.used_count, u32(4))

	_, ok_over := reserve_slots(&cursor, 7)
	testing.expect(t, !ok_over)
	testing.expect_value(t, cursor.used_count, u32(4))

	idx2, ok2 := reserve_slots(&cursor, 6)
	testing.expect(t, ok2)
	testing.expect_value(t, idx2, u32(4))
	testing.expect_value(t, cursor.used_count, u32(10))

	idx3, ok3 := reserve_slots(&cursor, 0)
	testing.expect(t, ok3)
	testing.expect_value(t, idx3, u32(10))

	_, ok_past := reserve_slots(&cursor, 1)
	testing.expect(t, !ok_past)
	testing.expect_value(t, cursor.used_count, u32(10))

	overflow_cursor := Pool_Cursor{used_count = max(u32) - 5, capacity_count = max(u32)}
	_, ok_wrap := reserve_slots(&overflow_cursor, 10)
	testing.expect(t, !ok_wrap)
	testing.expect_value(t, overflow_cursor.used_count, max(u32) - 5)

	_, ok_max := reserve_slots(&overflow_cursor, max(u32))
	testing.expect(t, !ok_max)
	testing.expect_value(t, overflow_cursor.used_count, max(u32) - 5)

	_, bad_zero := pool_cursor_init(0, true)
	testing.expect(t, !bad_zero)
	sentinel_cursor, ok_sent := pool_cursor_init(4, true)
	testing.expect(t, ok_sent)
	first_valid, ok_first := reserve_slots(&sentinel_cursor, 3)
	testing.expect(t, ok_first)
	testing.expect_value(t, first_valid, u32(1))
	testing.expect_value(t, sentinel_cursor.used_count, u32(4))
}

@(test)
test_checked_u32_and_conversions :: proc(t: ^testing.T) {
	v, ok := checked_add_u32(max(u32) - 1, 1)
	testing.expect(t, ok)
	testing.expect_value(t, v, max(u32))
	_, ok = checked_add_u32(max(u32), 1)
	testing.expect(t, !ok)

	v, ok = checked_sub_u32(10, 10)
	testing.expect(t, ok)
	testing.expect_value(t, v, u32(0))
	_, ok = checked_sub_u32(9, 10)
	testing.expect(t, !ok)

	v, ok = checked_mul_u32(0, max(u32))
	testing.expect(t, ok)
	testing.expect_value(t, v, u32(0))
	v, ok = checked_mul_u32(65535, 65535)
	testing.expect(t, ok)
	testing.expect_value(t, v, u32(4294836225))
	_, ok = checked_mul_u32(65536, 65536)
	testing.expect(t, !ok)

	v, ok = i64_to_u32(0)
	testing.expect(t, ok)
	testing.expect_value(t, v, u32(0))
	v, ok = i64_to_u32(i64(max(u32)))
	testing.expect(t, ok)
	testing.expect_value(t, v, max(u32))
	_, ok = i64_to_u32(-1)
	testing.expect(t, !ok)
	_, ok = i64_to_u32(i64(max(u32)) + 1)
	testing.expect(t, !ok)

	_, ok = int_to_u32(-1)
	testing.expect(t, !ok)
	v, ok = int_to_u32(12345)
	testing.expect(t, ok)
	testing.expect_value(t, v, u32(12345))
}

@(test)
test_checked_i64_add_sub_neg :: proc(t: ^testing.T) {
	v, ok := checked_add_i64(max(i64), 0)
	testing.expect(t, ok)
	testing.expect_value(t, v, max(i64))
	_, ok = checked_add_i64(max(i64), 1)
	testing.expect(t, !ok)
	_, ok = checked_add_i64(min(i64), -1)
	testing.expect(t, !ok)
	v, ok = checked_add_i64(0, min(i64))
	testing.expect(t, ok)
	testing.expect_value(t, v, min(i64))
	_, ok = checked_add_i64(-1, min(i64))
	testing.expect(t, !ok)
	v, ok = checked_add_i64(min(i64), max(i64))
	testing.expect(t, ok)
	testing.expect_value(t, v, i64(-1))

	_, ok = checked_sub_i64(min(i64), 1)
	testing.expect(t, !ok)
	_, ok = checked_sub_i64(0, min(i64))
	testing.expect(t, !ok)
	v, ok = checked_sub_i64(-1, min(i64))
	testing.expect(t, ok)
	testing.expect_value(t, v, max(i64))
	v, ok = checked_sub_i64(-1, max(i64))
	testing.expect(t, ok)
	testing.expect_value(t, v, min(i64))
	_, ok = checked_sub_i64(-2, max(i64))
	testing.expect(t, !ok)
	_, ok = checked_sub_i64(max(i64), -1)
	testing.expect(t, !ok)

	_, ok = checked_neg_i64(min(i64))
	testing.expect(t, !ok)
	v, ok = checked_neg_i64(max(i64))
	testing.expect(t, ok)
	testing.expect_value(t, v, -max(i64))
}

@(test)
test_checked_i64_mul_div_rem_wrap_and_nan :: proc(t: ^testing.T) {
	v, ok := checked_mul_i64(min(i64), 1)
	testing.expect(t, ok)
	testing.expect_value(t, v, min(i64))
	_, ok = checked_mul_i64(min(i64), -1)
	testing.expect(t, !ok)
	_, ok = checked_mul_i64(-1, min(i64))
	testing.expect(t, !ok)
	v, ok = checked_mul_i64(2, min(i64) / 2)
	testing.expect(t, ok)
	testing.expect_value(t, v, min(i64))
	_, ok = checked_mul_i64(2, min(i64) / 2 - 1)
	testing.expect(t, !ok)
	v, ok = checked_mul_i64(-3037000499, -3037000499)
	testing.expect(t, ok)
	testing.expect_value(t, v, i64(9223372030926249001))
	_, ok = checked_mul_i64(-3037000500, -3037000500)
	testing.expect(t, !ok)

	_, ok = checked_div_i64(10, 0)
	testing.expect(t, !ok)
	_, ok = checked_div_i64(min(i64), -1)
	testing.expect(t, !ok)
	v, ok = checked_div_i64(-7, 2)
	testing.expect(t, ok)
	testing.expect_value(t, v, i64(-3))

	_, ok = checked_rem_i64(10, 0)
	testing.expect(t, !ok)
	_, ok = checked_rem_i64(min(i64), -1)
	testing.expect(t, !ok)
	v, ok = checked_rem_i64(-7, 2)
	testing.expect(t, ok)
	testing.expect_value(t, v, i64(-1))

	testing.expect_value(t, wrapping_add_i64(max(i64), 1), min(i64))
	testing.expect_value(t, wrapping_sub_i64(min(i64), 1), max(i64))
	testing.expect_value(t, wrapping_mul_i64(min(i64), -1), min(i64))

	snan := transmute(f64)u64(0x7ff0_0000_0000_0001)
	neg_nan := transmute(f64)u64(0xfff8_0000_dead_beef)
	pos_inf := transmute(f64)u64(0x7ff0_0000_0000_0000)
	neg_inf := transmute(f64)u64(0xfff0_0000_0000_0000)
	neg_zero := transmute(f64)u64(0x8000_0000_0000_0000)

	testing.expect_value(t, transmute(u64)canonicalize_f64(snan), CANONICAL_NAN_BITS)
	testing.expect_value(t, transmute(u64)canonicalize_f64(neg_nan), CANONICAL_NAN_BITS)
	testing.expect_value(t, transmute(u64)canonicalize_f64(pos_inf), u64(0x7ff0_0000_0000_0000))
	testing.expect_value(t, transmute(u64)canonicalize_f64(neg_inf), u64(0xfff0_0000_0000_0000))
	testing.expect_value(t, transmute(u64)canonicalize_f64(neg_zero), u64(0x8000_0000_0000_0000))
}

@(test)
test_counting_allocator_tracking_and_poison :: proc(t: ^testing.T) {
	arena: Virtual_Arena
	err := virtual_arena_init(&arena, uint(4 * mem.PAGE_SIZE))
	testing.expect_value(t, err, mem.Allocator_Error.None)
	defer virtual_arena_destroy(&arena)

	counter: Counting_Allocator
	counting_allocator_init(&counter, virtual_arena_allocator(&arena), true, -1)
	alloc := counting_allocator(&counter)

	raw, alloc_err := alloc.procedure(alloc.data, .Alloc_Non_Zeroed, 32, 8, nil, 0)
	testing.expect_value(t, alloc_err, mem.Allocator_Error.None)
	testing.expect_value(t, counter.live_bytes, u64(32))
	testing.expect_value(t, counter.peak_bytes, u64(32))
	testing.expect_value(t, counter.total_alloc_count, u64(1))
	for b in raw {
		testing.expect_value(t, b, POISON_UNINIT_BYTE)
	}
	mem.set(raw_data(raw), 0x42, len(raw))

	grown, grow_err := alloc.procedure(
		alloc.data,
		.Resize_Non_Zeroed,
		64,
		8,
		raw_data(raw),
		len(raw),
	)
	testing.expect_value(t, grow_err, mem.Allocator_Error.None)
	testing.expect_value(t, counter.live_bytes, u64(64))
	testing.expect_value(t, counter.peak_bytes, u64(64))
	for i in 0 ..< 32 {
		testing.expect_value(t, grown[i], byte(0x42))
	}
	for i in 32 ..< 64 {
		testing.expect_value(t, grown[i], POISON_UNINIT_BYTE)
	}

	_, free_err := alloc.procedure(alloc.data, .Free, 0, 8, raw_data(grown), len(grown))
	testing.expect_value(t, free_err, mem.Allocator_Error.None)
	testing.expect_value(t, counter.live_bytes, u64(0))
	testing.expect_value(t, counter.peak_bytes, u64(64))
	testing.expect_value(t, counter.total_free_count, u64(1))
	for b in grown {
		testing.expect_value(t, b, POISON_FREED_BYTE)
	}
}

@(test)
test_counting_allocator_failure_injection :: proc(t: ^testing.T) {
	succeeded := false
	for fail_step := i64(0); fail_step < 40; fail_step += 1 {
		counter: Counting_Allocator
		counting_allocator_init(&counter, context.allocator, true, fail_step)
		alloc := counting_allocator(&counter)

		builder: Byte_Builder
		builder_init(&builder, alloc, 4096)
		interner: String_Interner
		interner_init(&interner, alloc, 4096, 128)
		diags: Diag_List
		diag_list_init(&diags, alloc, 64)

		ok := push_string(&builder, "hello ")
		ok = ok && push_i64(&builder, -123456)
		ok = ok && push_json_escaped(&builder, "\n\"world\"")
		if ok {
			_, i1 := intern_string(&interner, "alpha")
			_, i2 := intern_string(&interner, "beta")
			ok = i1 && i2
		}
		if ok {
			ok = push_diag(&diags, Diagnostic{
				code     = .E0038_Type_Mismatch,
				severity = .Error,
				span     = make_byte_span(0, 5),
				message  = "mismatch",
			})
		}

		diag_list_destroy(&diags)
		interner_destroy(&interner)
		builder_destroy(&builder)
		testing.expect_value(t, counter.live_bytes, u64(0))

		if ok {
			succeeded = true
			break
		}
	}
	testing.expect(t, succeeded)
}

@(test)
test_virtual_arena_lifecycle_and_decommit :: proc(t: ^testing.T) {
	page := uint(mem.PAGE_SIZE)
	arena: Virtual_Arena
	err := virtual_arena_init(&arena, 4 * page)
	testing.expect_value(t, err, mem.Allocator_Error.None)
	defer virtual_arena_destroy(&arena)

	stats := virtual_arena_stats(&arena)
	testing.expect_value(t, stats.live_bytes, uint(0))
	testing.expect_value(t, stats.committed_bytes, uint(0))
	testing.expect_value(t, stats.reserved_bytes, 4 * page)
	testing.expect_value(t, stats.reclaimable_bytes, uint(0))

	alloc := virtual_arena_allocator(&arena)
	s1, err1 := make([]byte, 100, alloc)
	testing.expect_value(t, err1, mem.Allocator_Error.None)
	mem.set(raw_data(s1), 0xAB, len(s1))
	stats = virtual_arena_stats(&arena)
	testing.expect_value(t, stats.live_bytes, uint(100))
	testing.expect_value(t, stats.committed_bytes, page)
	testing.expect_value(t, stats.unused_retained_bytes, page - 100)
	testing.expect_value(t, stats.reclaimable_bytes, uint(0))

	s2, err2 := make([]byte, int(2 * page), alloc)
	testing.expect_value(t, err2, mem.Allocator_Error.None)
	mem.set(raw_data(s2), 0xCD, len(s2))
	stats = virtual_arena_stats(&arena)
	testing.expect_value(t, stats.committed_bytes, 3 * page)

	virtual_arena_reset(&arena)
	stats = virtual_arena_stats(&arena)
	testing.expect_value(t, stats.live_bytes, uint(0))
	testing.expect_value(t, stats.reclaimable_bytes, 3 * page)

	s3, err3 := make([]byte, 64, alloc)
	testing.expect_value(t, err3, mem.Allocator_Error.None)
	for b in s3 {
		testing.expect_value(t, b, byte(0))
	}
	virtual_arena_decommit_unused(&arena)
	stats = virtual_arena_stats(&arena)
	testing.expect_value(t, stats.committed_bytes, page)
	testing.expect_value(t, stats.reclaimable_bytes, uint(0))

	virtual_arena_reset(&arena)
	virtual_arena_decommit_unused(&arena)
	stats = virtual_arena_stats(&arena)
	testing.expect_value(t, stats.committed_bytes, uint(0))
	testing.expect_value(t, stats.reserved_bytes, 4 * page)

	s4, err4 := make([]byte, int(page), alloc)
	testing.expect_value(t, err4, mem.Allocator_Error.None)
	s4[0] = 77
	testing.expect_value(t, s4[0], byte(77))

	_, err_oom := make([]byte, int(4 * page), alloc)
	testing.expect_value(t, err_oom, mem.Allocator_Error.Out_Of_Memory)
}

@(test)
test_lifetimes_and_trap_allocator :: proc(t: ^testing.T) {
	page := uint(mem.PAGE_SIZE)
	lifetimes: Lifetime_Allocators
	err := lifetimes_init(&lifetimes, 4 * page, 4 * page, 4 * page, 4 * page)
	testing.expect_value(t, err, mem.Allocator_Error.None)
	defer lifetimes_destroy(&lifetimes)

	trap: Trap_Allocator
	saved_alloc := context.allocator
	context.allocator = trap_allocator(&trap)

	interner: String_Interner
	interner_init(&interner, lifetimes.persistent)
	id1, ok1 := intern_string(&interner, "effect_name")
	id2, ok2 := find_string(&interner, "effect_name")
	found_str := get_string(&interner, id1)

	builder: Byte_Builder
	builder_init(&builder, lifetimes.compilation)
	b_ok := pre_size(&builder, 128)
	b_ok = b_ok && push_string(&builder, "val=")
	b_ok = b_ok && push_i64(&builder, 42)
	b_ok = b_ok && push_byte(&builder, ',')
	b_ok = b_ok && push_f64(&builder, 3.5)
	built_len := len(get_string(&builder))

	diags: Diag_List
	diag_list_init(&diags, lifetimes.compilation)
	d_ok := push_diag(&diags, Diagnostic{
		code     = .E0046_Unhandled_Effect,
		severity = .Error,
		span     = make_byte_span(0, 4),
		message  = "unhandled",
	})
	diag_has_err := has_errors(&diags)

	scratch_buf, scratch_err := make([]byte, 512, lifetimes.pass_scratch)
	_ = scratch_buf
	lifetimes_reset_scratch(&lifetimes, true)
	lifetimes_reset_compilation(&lifetimes, true)

	context.allocator = saved_alloc

	testing.expect_value(t, trap.attempt_count, u64(0))
	testing.expect(t, ok1 && ok2)
	testing.expect_value(t, id1, id2)
	testing.expect_value(t, found_str, "effect_name")
	testing.expect(t, b_ok)
	testing.expect(t, built_len > 0)
	testing.expect(t, d_ok && diag_has_err)
	testing.expect_value(t, scratch_err, mem.Allocator_Error.None)
	comp_stats := virtual_arena_stats(&lifetimes.compilation_arena)
	scratch_stats := virtual_arena_stats(&lifetimes.pass_scratch_arena)
	persist_stats := virtual_arena_stats(&lifetimes.persistent_arena)
	testing.expect_value(t, comp_stats.committed_bytes, uint(0))
	testing.expect_value(t, scratch_stats.committed_bytes, uint(0))
	testing.expect(t, persist_stats.live_bytes > 0)
}

@(test)
test_virtual_arena_resize_and_counting_free_all :: proc(t: ^testing.T) {
	page := uint(mem.PAGE_SIZE)
	arena: Virtual_Arena
	err := virtual_arena_init(&arena, 4 * page, true)
	testing.expect_value(t, err, mem.Allocator_Error.None)
	defer virtual_arena_destroy(&arena)

	counter: Counting_Allocator
	counting_allocator_init(&counter, virtual_arena_allocator(&arena), true, 0)
	alloc := counting_allocator(&counter)
	_, fail_err := alloc.procedure(alloc.data, .Alloc, 16, 8, nil, 0)
	testing.expect_value(t, fail_err, mem.Allocator_Error.Out_Of_Memory)
	testing.expect_value(t, counter.total_alloc_count, u64(0))

	counter.fail_after_count = -1
	b1, e1 := alloc.procedure(alloc.data, .Alloc, 16, 8, nil, 0)
	testing.expect_value(t, e1, mem.Allocator_Error.None)
	b1[0] = 0x55
	b1[15] = 0x66

	b2, e2 := alloc.procedure(alloc.data, .Resize, 64, 8, raw_data(b1), len(b1))
	testing.expect_value(t, e2, mem.Allocator_Error.None)
	testing.expect_value(t, raw_data(b2), raw_data(b1))
	testing.expect_value(t, b2[0], byte(0x55))
	testing.expect_value(t, b2[15], byte(0x66))
	testing.expect_value(t, b2[63], byte(0))

	b3, e3 := alloc.procedure(alloc.data, .Resize, 32, 8, raw_data(b2), len(b2))
	testing.expect_value(t, e3, mem.Allocator_Error.None)
	testing.expect_value(t, raw_data(b3), raw_data(b2))
	testing.expect_value(t, arena.used_bytes, uint(32))

	blocker, eb := alloc.procedure(alloc.data, .Alloc, 16, 8, nil, 0)
	testing.expect_value(t, eb, mem.Allocator_Error.None)
	_ = blocker
	b4, e4 := alloc.procedure(alloc.data, .Resize, 128, 8, raw_data(b3), len(b3))
	testing.expect_value(t, e4, mem.Allocator_Error.None)
	testing.expect(t, raw_data(b4) != raw_data(b3))
	testing.expect_value(t, b4[0], byte(0x55))
	testing.expect_value(t, b4[15], byte(0x66))
	testing.expect_value(t, b4[127], byte(0))

	_, fa_err := alloc.procedure(alloc.data, .Free_All, 0, 0, nil, 0)
	testing.expect_value(t, fa_err, mem.Allocator_Error.None)
	testing.expect_value(t, counter.live_bytes, u64(0))
	testing.expect_value(t, arena.used_bytes, uint(0))
}

@(test)
test_string_interner_dedup_rehash_and_limits :: proc(t: ^testing.T) {
	counter: Counting_Allocator
	counting_allocator_init(&counter, context.allocator, true, -1)
	alloc := counting_allocator(&counter)

	interner: String_Interner
	interner_init(&interner, alloc, 4096, 300)

	_, miss := find_string(&interner, "absent")
	testing.expect(t, !miss)

	empty_id, ok_empty := intern_string(&interner, "")
	testing.expect(t, ok_empty)
	testing.expect(t, empty_id != INVALID_STR)
	testing.expect_value(t, get_string(&interner, empty_id), "")

	a1, ok_a1 := intern_string(&interner, "alpha")
	a2, ok_a2 := intern_string(&interner, "alpha")
	testing.expect(t, ok_a1 && ok_a2)
	testing.expect_value(t, a1, a2)

	ids: [200]Str_Id
	scratch_builder: Byte_Builder
	builder_init(&scratch_builder, alloc, 64)
	for i in 0 ..< 200 {
		reset(&scratch_builder)
		testing.expect(t, push_string(&scratch_builder, "sym_"))
		testing.expect(t, push_i64(&scratch_builder, i64(i)))
		id, ok := intern_string(&interner, get_string(&scratch_builder))
		testing.expect(t, ok)
		ids[i] = id
	}
	for i in 0 ..< 200 {
		reset(&scratch_builder)
		testing.expect(t, push_string(&scratch_builder, "sym_"))
		testing.expect(t, push_i64(&scratch_builder, i64(i)))
		found_id, found := find_string(&interner, get_string(&scratch_builder))
		testing.expect(t, found)
		testing.expect_value(t, found_id, ids[i])
		testing.expect_value(t, get_string(&interner, found_id), get_string(&scratch_builder))
	}

	builder_destroy(&scratch_builder)
	interner_destroy(&interner)
	testing.expect_value(t, counter.live_bytes, u64(0))

	capped: String_Interner
	interner_init(&capped, alloc, 8, 2)
	id_x, ok_x := intern_string(&capped, "abcd")
	testing.expect(t, ok_x)
	_, ok_bytes_full := intern_string(&capped, "12345")
	testing.expect(t, !ok_bytes_full)
	_, ok_y := intern_string(&capped, "efgh")
	testing.expect(t, ok_y)
	_, ok_count_full := intern_string(&capped, "")
	testing.expect(t, !ok_count_full)
	id_x_again, ok_x_again := intern_string(&capped, "abcd")
	testing.expect(t, ok_x_again)
	testing.expect_value(t, id_x_again, id_x)
	interner_destroy(&capped)
	testing.expect_value(t, counter.live_bytes, u64(0))
}

@(test)
test_byte_builder_primitives_json_and_limits :: proc(t: ^testing.T) {
	counter: Counting_Allocator
	counting_allocator_init(&counter, context.allocator, true, -1)
	alloc := counting_allocator(&counter)

	b: Byte_Builder
	builder_init(&b, alloc, 128)
	testing.expect(t, pre_size(&b, 32))
	testing.expect(t, push_i64(&b, min(i64)))
	testing.expect(t, push_byte(&b, '|'))
	testing.expect(t, push_u64(&b, max(u64)))
	testing.expect(t, push_byte(&b, '|'))
	testing.expect(t, push_f64(&b, 1.5))
	testing.expect_value(
		t,
		get_string(&b),
		"-9223372036854775808|18446744073709551615|1.5",
	)

	reset(&b)
	testing.expect_value(t, len(get_bytes(&b)), 0)
	testing.expect(t, push_json_escaped(&b, "a\"b\\c\n\t\r\b\f\x00\x1f"))
	testing.expect_value(t, get_string(&b), "a\\\"b\\\\c\\n\\t\\r\\b\\f\\u0000\\u001f")

	reset(&b)
	testing.expect(t, push_f64(&b, transmute(f64)u64(0x7ff0_0000_0000_0001)))
	testing.expect(t, push_byte(&b, ','))
	testing.expect(t, push_f64(&b, transmute(f64)u64(0x7ff0_0000_0000_0000)))
	testing.expect(t, push_byte(&b, ','))
	testing.expect(t, push_f64(&b, transmute(f64)u64(0xfff0_0000_0000_0000)))
	testing.expect(t, push_byte(&b, ','))
	testing.expect(t, push_f64(&b, transmute(f64)u64(0x8000_0000_0000_0000)))
	testing.expect_value(t, get_string(&b), "NaN,+Inf,-Inf,-0")

	reset(&b)
	testing.expect(t, push_string(&b, "ok"))
	testing.expect(t, !pre_size(&b, 129))
	long_bytes: [130]byte
	testing.expect(t, !push_bytes(&b, long_bytes[:]))
	testing.expect_value(t, get_string(&b), "ok")
	builder_destroy(&b)
	testing.expect_value(t, counter.live_bytes, u64(0))
}

@(test)
test_diag_codes_and_utf16_columns :: proc(t: ^testing.T) {
	seen: [len(Diag_Code)]string
	count := 0
	for code in Diag_Code {
		s := get_diag_code_string(code)
		testing.expect_value(t, len(s), 5)
		testing.expect(t, s[0] == 'E' || s[0] == 'W')
		for prev in seen[:count] {
			testing.expect(t, prev != s)
		}
		seen[count] = s
		count += 1
	}
	testing.expect_value(t, count, len(Diag_Code))
	testing.expect_value(t, get_diag_code_string(.E0001_Invalid_Character), "E0001")
	testing.expect_value(t, get_diag_code_string(.E0060_Inline_Blocks_Proof_Failed), "E0060")
	testing.expect_value(t, get_diag_code_string(.E0070_Macro_Called_As_Value), "E0070")
	testing.expect_value(t, get_diag_code_string(.E0080_Macro_Artifact_Integrity), "E0080")
	testing.expect_value(t, get_diag_code_string(.W0001_Unused_Handler), "W0001")
	testing.expect_value(t, get_diag_code_string(.W0011_Macro_Warning), "W0011")

	l, bc, uc := compute_line_col_utf16("", 0)
	testing.expect(t, l == 1 && bc == 1 && uc == 1)

	src := "é中😀x\nab"
	l, bc, uc = compute_line_col_utf16(src, 2)
	testing.expect(t, l == 1 && bc == 3 && uc == 2)
	l, bc, uc = compute_line_col_utf16(src, 5)
	testing.expect(t, l == 1 && bc == 6 && uc == 3)
	l, bc, uc = compute_line_col_utf16(src, 9)
	testing.expect(t, l == 1 && bc == 10 && uc == 5)
	l, bc, uc = compute_line_col_utf16(src, 11)
	testing.expect(t, l == 2 && bc == 1 && uc == 1)
	l, bc, uc = compute_line_col_utf16(src, 999)
	testing.expect(t, l == 2 && bc == 3 && uc == 3)
}

@(test)
test_diag_list_json_and_work_counters :: proc(t: ^testing.T) {
	counter: Counting_Allocator
	counting_allocator_init(&counter, context.allocator, true, -1)
	alloc := counting_allocator(&counter)

	list: Diag_List
	diag_list_init(&list, alloc, 2)
	testing.expect(t, !has_errors(&list))
	testing.expect(t, push_diag(&list, Diagnostic{
		code     = .W0001_Unused_Handler,
		severity = .Warning,
		span     = make_byte_span(0, 1),
		message  = "unused",
	}))
	testing.expect(t, !has_errors(&list))
	edits := [1]Text_Edit{{span = make_byte_span(2, 6), replacement = "fixed"}}
	err_diag := Diagnostic{
		code     = .E0046_Unhandled_Effect,
		severity = .Error,
		span     = make_byte_span(2, 6),
		message  = "bad \"effect\"",
		edits    = edits[:],
	}
	testing.expect(t, push_diag(&list, err_diag))
	testing.expect(t, has_errors(&list))
	testing.expect(t, !push_diag(&list, err_diag))
	testing.expect(t, list.truncated)
	testing.expect_value(t, len(get_diagnostics(&list)), 2)

	b: Byte_Builder
	builder_init(&b, alloc, 512)
	testing.expect(t, format_diag_json(&b, err_diag, "a\n😀x", "main.exp"))
	expected := `{"code":"E0046","severity":"error","file":"main.exp","span":` +
		`{"start_bytes":2,"end_bytes":6,"start_line":2,"start_col":1,"start_utf16_col":1,` +
		`"end_line":2,"end_col":5,"end_utf16_col":3},"message":"bad \"effect\"",` +
		`"edits":[{"start_bytes":2,"end_bytes":6,"replacement":"fixed"}]}`
	testing.expect_value(t, get_string(&b), expected)

	tiny: Byte_Builder
	builder_init(&tiny, alloc, 20)
	testing.expect(t, push_string(&tiny, "pre:"))
	testing.expect(t, !format_diag_json(&tiny, err_diag, "a\n😀x", "main.exp"))
	testing.expect_value(t, get_string(&tiny), "pre:")

	builder_destroy(&tiny)
	builder_destroy(&b)
	diag_list_destroy(&list)
	testing.expect_value(t, counter.live_bytes, u64(0))

	wc: Work_Counters
	testing.expect(t, work_counters_is_zero(&wc))
	wc.tokens_lexed = 10
	wc.emitted_js_bytes = 256
	testing.expect(t, !work_counters_is_zero(&wc))
	other := Work_Counters{tokens_lexed = 5, scc_passes = 2}
	work_counters_add(&wc, other)
	testing.expect_value(t, wc.tokens_lexed, u64(15))
	testing.expect_value(t, wc.scc_passes, u64(2))
	work_counters_reset(&wc)
	testing.expect(t, work_counters_is_zero(&wc))
}
