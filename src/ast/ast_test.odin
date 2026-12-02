#+build !wasm32
package ast

import "core:mem"
import "core:testing"
import "exp:base"

@(test)
test_reserved_array_commit_growth_decommit_and_cap :: proc(t: ^testing.T) {
	page := uint(mem.PAGE_SIZE)
	arr: Reserved_Array(u32)
	err := reserved_init(&arr, 4096, 16)
	testing.expect_value(t, err, mem.Allocator_Error.None)
	defer reserved_destroy(&arr)

	initial_ptr := arr.data
	stats := reserved_stats(&arr)
	testing.expect_value(t, stats.live_bytes, uint(0))
	testing.expect_value(t, stats.committed_bytes, page)
	testing.expect(t, stats.reserved_bytes >= 4096 * size_of(u32))

	for i := u32(0); i < 2500; i += 1 {
		idx, ok := reserved_push(&arr, i * 3 + 7)
		testing.expect(t, ok)
		testing.expect_value(t, idx, i)
	}
	testing.expect_value(t, arr.data, initial_ptr)
	stats = reserved_stats(&arr)
	testing.expect_value(t, stats.live_bytes, uint(2500 * size_of(u32)))
	testing.expect(t, stats.committed_bytes >= stats.live_bytes)
	testing.expect_value(t, reserved_get(&arr, 2499), u32(2499 * 3 + 7))
	testing.expect_value(t, len(reserved_slice(&arr)), 2500)

	zero_start, zero_sl, zero_ok := reserved_reserve_slice(&arr, 0)
	testing.expect(t, zero_ok && zero_start == 2500 && len(zero_sl) == 0)

	rem := u32(4096 - 2500)
	_, _, over_ok := reserved_reserve_slice(&arr, rem + 1)
	testing.expect(t, !over_ok && arr.len_count == 2500)

	rem_start, rem_sl, rem_ok := reserved_reserve_slice(&arr, rem)
	testing.expect(t, rem_ok && rem_start == 2500 && len(rem_sl) == int(rem))
	rem_sl[len(rem_sl) - 1] = 0xDEAD_BEEF
	testing.expect_value(t, arr.data, initial_ptr)
	testing.expect_value(t, reserved_get(&arr, 4095), u32(0xDEAD_BEEF))

	_, full_ok := reserved_push(&arr, 1)
	testing.expect(t, !full_ok && arr.len_count == 4096)

	reserved_reset_and_decommit(&arr)
	stats = reserved_stats(&arr)
	testing.expect(t, arr.len_count == 0 && stats.committed_bytes == 0)
	testing.expect(t, stats.reserved_bytes >= 4096 * size_of(u32))

	idx_again, ok_again := reserved_push(&arr, 99)
	testing.expect(t, ok_again && idx_again == 0 && arr.data == initial_ptr)
	testing.expect_value(t, reserved_get(&arr, 0), u32(99))
}

@(test)
test_reserved_array_zero_cap_and_poison_fill :: proc(t: ^testing.T) {
	empty_arr: Reserved_Array(u32)
	testing.expect_value(t, reserved_init(&empty_arr, 0, 0), mem.Allocator_Error.None)
	empty_stats := reserved_stats(&empty_arr)
	testing.expect(t, empty_stats.reserved_bytes == 0 && empty_stats.committed_bytes == 0)
	_, empty_push_ok := reserved_push(&empty_arr, 1)
	testing.expect(t, !empty_push_ok && len(reserved_slice(&empty_arr)) == 0)
	reserved_destroy(&empty_arr)

	arr: Reserved_Array(u64)
	testing.expect_value(t, reserved_init(&arr, 2048, 8, true), mem.Allocator_Error.None)
	defer reserved_destroy(&arr)

	for b in ([^]byte)(arr.data)[:arr.committed_bytes] {
		testing.expect_value(t, b, RESERVED_POISON_BYTE)
	}
	start, sl, ok := reserved_reserve_slice(&arr, 4)
	testing.expect(t, ok && start == 0)
	expected_poison_u64 := u64(0xAAAA_AAAA_AAAA_AAAA)
	for v in sl {
		testing.expect_value(t, v, expected_poison_u64)
	}
	for i in 0 ..< 4 {
		sl[i] = u64(i + 100)
	}
	reserved_truncate(&arr, 2)
	testing.expect_value(t, arr.len_count, u32(2))
	for b in ([^]byte)(arr.data)[2 * size_of(u64) : 4 * size_of(u64)] {
		testing.expect_value(t, b, RESERVED_POISON_BYTE)
	}

	old_committed := arr.committed_bytes
	page_elems := u32(old_committed / size_of(u64))
	_, big_sl, big_ok := reserved_reserve_slice(&arr, page_elems)
	testing.expect(t, big_ok && arr.committed_bytes > old_committed)
	testing.expect_value(t, big_sl[len(big_sl) - 1], expected_poison_u64)
	for i in 0 ..< len(big_sl) {
		big_sl[i] = u64(i)
	}
	reserved_poison_unused(&arr)
	live_end := uint(arr.len_count) * size_of(u64)
	for b in ([^]byte)(arr.data)[live_end:arr.committed_bytes] {
		testing.expect_value(t, b, RESERVED_POISON_BYTE)
	}
	reserved_reset_and_decommit(&arr)
	_, re_ok := reserved_push(&arr, 777)
	testing.expect(t, re_ok && reserved_get(&arr, 0) == 777)
	for b in ([^]byte)(arr.data)[size_of(u64) : 2 * size_of(u64)] {
		testing.expect_value(t, b, RESERVED_POISON_BYTE)
	}
}

@(test)
test_struct_sizes_and_enum_tables :: proc(t: ^testing.T) {
	testing.expect_value(t, size_of(Format_Spec), 8)
	testing.expect_value(t, size_of(Ast_Data), 8)
	testing.expect_value(t, size_of(Ast_Kind), 1)
	testing.expect_value(t, size_of(Op_Kind), 1)
	testing.expect_value(t, size_of(Node_Flags), 2)
	testing.expect_value(t, size_of(Trivia_Entry), 16)
	testing.expect_value(t, size_of(Extra_Range), 8)
	testing.expect_value(t, FORMAT_PRECISION_NONE, u16(0xFFFF))

	seen_kinds: [len(Ast_Kind)]string
	kind_count := 0
	for kind in Ast_Kind {
		name := ast_kind_name(kind)
		testing.expect(t, len(name) > 0)
		for prev in seen_kinds[:kind_count] {
			testing.expect(t, prev != name)
		}
		seen_kinds[kind_count] = name
		kind_count += 1
	}
	testing.expect_value(t, kind_count, len(Ast_Kind))

	unary_count := 0
	cmp_count := 0
	for op in Op_Kind {
		testing.expect(t, len(op_kind_symbol(op)) > 0)
		if op_kind_is_unary(op) {
			unary_count += 1
		}
		if op_kind_is_comparison(op) {
			cmp_count += 1
		}
	}
	testing.expect_value(t, unary_count, 3)
	testing.expect_value(t, cmp_count, 6)
	for tk in Trivia_Kind {
		testing.expect(t, len(trivia_kind_name(tk)) > 0)
	}
	for ta in Trivia_Attach {
		testing.expect(t, len(trivia_attach_name(ta)) > 0)
	}
}

@(private = "file")
build_sample_ast_under_trap :: proc(mod: ^Ast_Module) -> (bool, base.Node_Id, base.Byte_Span) {
	n_inline, ok1 := ast_push_node(
		mod, .Lit_Int, {}, Ast_Data{a = transmute(u32)i32(-42)}, base.make_byte_span(0, 3),
	)
	i64_idx, ok2 := ast_push_i64(mod, min(i64))
	n_big, ok3 := ast_push_node(
		mod,
		.Lit_Int,
		{.Out_Of_Line_Pool, .Is_Negative_Lit},
		Ast_Data{a = i64_idx},
		base.make_byte_span(4, 24),
	)
	f64_idx, ok4 := ast_push_f64(mod, transmute(f64)u64(0x7ff0_0000_0000_0001))
	n_float, ok5 := ast_push_node(
		mod, .Lit_Float, {.Out_Of_Line_Pool}, Ast_Data{a = f64_idx}, base.make_byte_span(25, 29),
	)
	str_span, ok6 := ast_push_str_bytes(mod, transmute([]u8)string("hello\nworld"))
	n_str, ok7 := ast_push_node(
		mod,
		.Lit_String,
		{.In_Str_Arena},
		Ast_Data{a = str_span.start_bytes, b = str_span.end_bytes},
		base.make_byte_span(30, 44),
	)
	fmt_idx, ok8 := ast_push_fmt_spec(mod, Format_Spec{
		fill = '0', align = '>', sign = '+', kind = 'x', width = 8,
		precision = FORMAT_PRECISION_NONE,
	})
	n_fmt, ok9 := ast_push_node_checked(
		mod,
		.Format_Part,
		{},
		Ast_Data{a = fmt_idx, b = u32(n_inline)},
		base.make_byte_span(45, 52),
		{n_inline},
	)
	e0, ok10 := ast_push_extra(mod, u32(n_inline))
	e1, ok11 := ast_push_extra(mod, u32(n_big))
	n_bin, ok12 := ast_push_node_checked(
		mod,
		.Binary_Op,
		{},
		Ast_Data{a = u32(Op_Kind.Add), b = e0},
		base.make_byte_span(0, 24),
		{n_inline, n_big},
	)
	items, ok13 := ast_push_extra_slice(mod, {u32(n_bin), u32(n_float), u32(n_str), u32(n_fmt)})
	n_mod, ok14 := ast_push_node_checked(
		mod,
		.Module,
		{},
		Ast_Data{a = items.start, b = items.end},
		base.make_byte_span(0, 52),
		{n_bin, n_float, n_str, n_fmt},
	)
	mod.root = n_mod
	all_ok := ok1 && ok2 && ok3 && ok4 && ok5 && ok6 && ok7 && ok8 && ok9 &&
		ok10 && ok11 && e1 == e0 + 1 && ok12 && ok13 && ok14
	return all_ok, n_bin, str_span
}

@(test)
test_ast_module_under_trap_allocator :: proc(t: ^testing.T) {
	trap: base.Trap_Allocator
	saved_alloc := context.allocator
	context.allocator = base.trap_allocator(&trap)

	mod: Ast_Module
	init_err := ast_module_init(&mod, 4096, false, true)
	sentinel_kind := ast_get_kind(&mod, base.INVALID_NODE)
	trivia_empty_stats := reserved_stats(&mod.trivia)
	_, trivia_pushed := ast_push_trivia(&mod, Trivia_Entry{
		kind = .Line_Comment,
		span = base.make_byte_span(0, 4),
	})
	built_ok, n_bin, str_span := build_sample_ast_under_trap(&mod)
	verified := ast_verify_post_order(&mod)
	got_i64 := ast_get_i64(&mod, 0)
	got_f64_bits := transmute(u64)ast_get_f64(&mod, 0)
	got_str_ok := ast_get_str(&mod, str_span) == "hello\nworld"
	got_fmt := ast_get_fmt_spec(&mod, 0)
	got_bin_kind := ast_get_kind(&mod, n_bin)
	got_big_flags := ast_get_flags(&mod, base.Node_Id(2))
	got_mod_data := ast_get_data(&mod, mod.root)
	got_mod_span := ast_get_span(&mod, mod.root)
	got_items_len := len(ast_get_extra_slice(&mod, got_mod_data.a, got_mod_data.b))
	got_stats := ast_memory_stats(&mod)
	got_nodes := ast_node_count(&mod)

	ast_module_destroy(&mod)
	context.allocator = saved_alloc

	testing.expect_value(t, trap.attempt_count, u64(0))
	testing.expect_value(t, init_err, mem.Allocator_Error.None)
	testing.expect(t, built_ok && verified && !trivia_pushed)
	testing.expect_value(t, sentinel_kind, Ast_Kind.Invalid)
	testing.expect(t, trivia_empty_stats.reserved_bytes == 0)
	testing.expect(t, trivia_empty_stats.committed_bytes == 0)
	testing.expect_value(t, got_i64, min(i64))
	testing.expect_value(t, got_f64_bits, base.CANONICAL_NAN_BITS)
	testing.expect(t, got_str_ok)
	testing.expect(t, got_fmt.width == 8 && got_fmt.precision == FORMAT_PRECISION_NONE)
	testing.expect_value(t, got_bin_kind, Ast_Kind.Binary_Op)
	testing.expect(t, .Out_Of_Line_Pool in got_big_flags)
	testing.expect_value(t, got_mod_span, base.make_byte_span(0, 52))
	testing.expect_value(t, got_items_len, 4)
	testing.expect_value(t, got_nodes, u32(8))
	testing.expect(t, got_stats.live_bytes > 0 && got_stats.committed_bytes >= got_stats.live_bytes)
	testing.expect(t, got_stats.reserved_bytes >= got_stats.committed_bytes)
}

@(test)
test_ast_module_trivia_and_structured_decls :: proc(t: ^testing.T) {
	mod: Ast_Module
	err := ast_module_init(&mod, 256, true)
	testing.expect_value(t, err, mem.Allocator_Error.None)
	defer ast_module_destroy(&mod)

	t0, tok0 := ast_push_trivia(&mod, Trivia_Entry{
		kind = .Shebang, attach = .Leading, owner_node = base.Node_Id(1),
		span = base.make_byte_span(0, 14),
	})
	t1, tok1 := ast_push_trivia(&mod, Trivia_Entry{
		kind = .Doc_Comment, attach = .Leading, owner_node = base.Node_Id(1),
		span = base.make_byte_span(15, 30),
	})
	testing.expect(t, tok0 && tok1 && t0 == 0 && t1 == 1 && len(ast_get_trivia(&mod)) == 2)

	n_param, ok1 := ast_push_node(&mod, .Param, {}, Ast_Data{a = 10}, base.make_byte_span(0, 1))
	n_body, ok2 := ast_push_node(&mod, .Block, {}, Ast_Data{}, base.make_byte_span(2, 5))
	fn_ex, ok3 := ast_push_extra_slice(&mod, {1, 0, 0, 0, u32(n_body), 0, 0, 1, 0, u32(n_param)})
	n_fn, ok4 := ast_push_node_checked(
		&mod, .Fn_Decl, {.Exported}, Ast_Data{a = fn_ex.start, b = fn_ex.end},
		base.make_byte_span(0, 10), {n_param, n_body},
	)
	cl_ex, ok5 := ast_push_extra_slice(&mod, {2, 3, 4, u32(n_body), u32(base.INVALID_NODE)})
	n_cl, ok6 := ast_push_node_checked(
		&mod, .Handler_Clause, {.Has_Resume}, Ast_Data{a = cl_ex.start, b = cl_ex.end},
		base.make_byte_span(11, 20), {n_body},
	)
	sig_ex, ok7 := ast_push_extra_slice(&mod, {5, 0, 0, 0, 1, 0, u32(n_param)})
	n_sig, ok8 := ast_push_node_checked(
		&mod, .Fn_Sig, {}, Ast_Data{a = sig_ex.start, b = sig_ex.end},
		base.make_byte_span(21, 30), {n_param},
	)
	eff_ex, ok9 := ast_push_extra_slice(&mod, {6, 0, 0, 1, u32(n_sig)})
	n_eff, ok10 := ast_push_node_checked(
		&mod, .Effect_Decl, {}, Ast_Data{a = eff_ex.start, b = eff_ex.end},
		base.make_byte_span(21, 35), {n_sig},
	)
	testing.expect(t, ok1 && ok2 && ok3 && ok4 && ok5 && ok6 && ok7 && ok8 && ok9 && ok10)
	testing.expect(t, n_fn != base.INVALID_NODE && n_cl != base.INVALID_NODE)
	testing.expect(t, n_sig != base.INVALID_NODE && n_eff != base.INVALID_NODE)
	testing.expect(t, ast_verify_post_order(&mod))
}

@(test)
test_ast_module_capacity_exhaustion :: proc(t: ^testing.T) {
	bad_mod: Ast_Module
	bad_err := ast_module_init_with_limits(&bad_mod, 64, false, Ast_Pool_Limits{})
	testing.expect_value(t, bad_err, mem.Allocator_Error.Invalid_Argument)

	limits := Ast_Pool_Limits{
		max_nodes           = 2,
		max_extra           = 1,
		max_int_pool        = 1,
		max_float_pool      = 1,
		max_str_arena_bytes = 4,
		max_fmt_specs       = 1,
		max_trivia          = 1,
	}
	mod: Ast_Module
	err := ast_module_init_with_limits(&mod, 64, true, limits)
	testing.expect_value(t, err, mem.Allocator_Error.None)
	defer ast_module_destroy(&mod)

	_, n_ok1 := ast_push_node(&mod, .Lit_Unit, {}, {}, base.make_byte_span(0, 2))
	_, n_ok2 := ast_push_node(&mod, .Lit_Unit, {}, {}, base.make_byte_span(2, 4))
	testing.expect(t, n_ok1 && !n_ok2 && ast_node_count(&mod) == 2)
	testing.expect(t, mod.flags.len_count == 2 && mod.data.len_count == 2)
	testing.expect_value(t, mod.spans.len_count, u32(2))

	_, e_ok1 := ast_push_extra(&mod, 1)
	_, e_ok2 := ast_push_extra(&mod, 2)
	_, i_ok1 := ast_push_i64(&mod, 1)
	_, i_ok2 := ast_push_i64(&mod, 2)
	_, f_ok1 := ast_push_f64(&mod, 1.5)
	_, f_ok2 := ast_push_f64(&mod, 2.5)
	_, s_ok1 := ast_push_str_bytes(&mod, transmute([]u8)string("abcd"))
	_, s_ok2 := ast_push_str_bytes(&mod, transmute([]u8)string("e"))
	_, sp_ok1 := ast_push_fmt_spec(&mod, Format_Spec{})
	_, sp_ok2 := ast_push_fmt_spec(&mod, Format_Spec{})
	_, tr_ok1 := ast_push_trivia(&mod, Trivia_Entry{span = base.make_byte_span(0, 1)})
	_, tr_ok2 := ast_push_trivia(&mod, Trivia_Entry{span = base.make_byte_span(1, 2)})
	testing.expect(t, e_ok1 && !e_ok2 && i_ok1 && !i_ok2 && f_ok1 && !f_ok2)
	testing.expect(t, s_ok1 && !s_ok2 && sp_ok1 && !sp_ok2 && tr_ok1 && !tr_ok2)
}

@(test)
test_ast_verify_post_order_rejects_corruptions :: proc(t: ^testing.T) {
	mod: Ast_Module
	err := ast_module_init(&mod, 256, false)
	testing.expect_value(t, err, mem.Allocator_Error.None)
	defer ast_module_destroy(&mod)

	n1, ok1 := ast_push_node(&mod, .Lit_Int, {}, Ast_Data{a = 1}, base.make_byte_span(0, 1))
	n2, ok2 := ast_push_node(
		&mod, .Unary_Op, {}, Ast_Data{a = u32(n1), b = u32(Op_Kind.Neg)},
		base.make_byte_span(0, 2),
	)
	r_ex, ok3 := ast_push_extra_slice(&mod, {u32(n2)})
	n3, ok4 := ast_push_node(
		&mod, .Block, {}, Ast_Data{a = r_ex.start, b = r_ex.end}, base.make_byte_span(0, 2),
	)
	mod.root = n3
	testing.expect(t, ok1 && ok2 && ok3 && ok4 && ast_verify_post_order(&mod))

	mod.data.data[u32(n2)].a = u32(n2)
	testing.expect(t, !ast_verify_post_order(&mod))
	mod.data.data[u32(n2)].a = u32(n3)
	testing.expect(t, !ast_verify_post_order(&mod))
	mod.data.data[u32(n2)].a = u32(n1)
	testing.expect(t, ast_verify_post_order(&mod))

	mod.extra.data[r_ex.start] = u32(n3)
	testing.expect(t, !ast_verify_post_order(&mod))
	mod.extra.data[r_ex.start] = u32(n2)
	testing.expect(t, ast_verify_post_order(&mod))

	mod.flags.data[u32(n1)] = {.Out_Of_Line_Pool}
	testing.expect(t, !ast_verify_post_order(&mod))
	mod.flags.data[u32(n1)] = {}
	testing.expect(t, ast_verify_post_order(&mod))

	mod.root = base.Node_Id(99)
	testing.expect(t, !ast_verify_post_order(&mod))
	mod.root = n3
	testing.expect(t, ast_verify_post_order(&mod))
}

@(test)
test_line_index_ascii_utf8_surrogates_and_alloc :: proc(t: ^testing.T) {
	counter: base.Counting_Allocator
	base.counting_allocator_init(&counter, context.allocator, true, -1)
	alloc := base.counting_allocator(&counter)

	empty_idx, empty_ok := line_index_build("", alloc)
	testing.expect(t, empty_ok)
	l, bc, uc := line_index_resolve(&empty_idx, "", 0)
	testing.expect(t, l == 1 && bc == 1 && uc == 1)
	line_index_destroy(&empty_idx)
	testing.expect_value(t, counter.live_bytes, u64(0))

	src := "abcdefghijklmno\n\x0bline2_ascii_long_text\né中\U0001F600x\nabcdefghijé\U0001F600\n"
	idx, ok := line_index_build(src, alloc)
	testing.expect(t, ok && line_index_line_count(&idx) == 5)

	trap: base.Trap_Allocator
	saved_alloc := context.allocator
	context.allocator = base.trap_allocator(&trap)

	all_match := true
	for off := u32(0); off <= u32(len(src)) + 5; off += 1 {
		rl, rbc, ruc := line_index_resolve(&idx, src, off)
		el, ebc, euc := base.compute_line_col_utf16(src, off)
		if rl != el || rbc != ebc || ruc != euc {
			all_match = false
			break
		}
	}
	line3_start := u32(len("abcdefghijklmno\n\x0bline2_ascii_long_text\n"))
	l_e, bc_e, uc_e := line_index_resolve(&idx, src, line3_start + 2)
	l_zh, bc_zh, uc_zh := line_index_resolve(&idx, src, line3_start + 5)
	l_em, bc_em, uc_em := line_index_resolve(&idx, src, line3_start + 9)
	l_x, bc_x, uc_x := line_index_resolve(&idx, src, line3_start + 10)
	context.allocator = saved_alloc

	testing.expect(t, trap.attempt_count == 0 && all_match)
	testing.expect(t, l_e == 3 && bc_e == 3 && uc_e == 2)
	testing.expect(t, l_zh == 3 && bc_zh == 6 && uc_zh == 3)
	testing.expect(t, l_em == 3 && bc_em == 10 && uc_em == 5)
	testing.expect(t, l_x == 3 && bc_x == 11 && uc_x == 6)

	line_index_destroy(&idx)
	testing.expect_value(t, counter.live_bytes, u64(0))

	fail_counter: base.Counting_Allocator
	base.counting_allocator_init(&fail_counter, context.allocator, true, 0)
	_, fail_ok := line_index_build(src, base.counting_allocator(&fail_counter))
	testing.expect(t, !fail_ok && fail_counter.live_bytes == 0)
}

@(test)
test_edge_cases_reclaimable_empty_str_and_crlf_invalid_utf8 :: proc(t: ^testing.T) {
	arr: Reserved_Array(u64)
	testing.expect_value(t, reserved_init(&arr, 4096, 1024), mem.Allocator_Error.None)
	defer reserved_destroy(&arr)
	_, _, r_ok := reserved_reserve_slice(&arr, 1024)
	testing.expect(t, r_ok)
	reserved_truncate(&arr, 1)
	st := reserved_stats(&arr)
	testing.expect(t, st.reclaimable_bytes >= uint(mem.PAGE_SIZE))
	testing.expect(t, st.unused_retained_bytes == st.committed_bytes - size_of(u64))

	mod: Ast_Module
	testing.expect_value(t, ast_module_init(&mod, 0, false), mem.Allocator_Error.None)
	defer ast_module_destroy(&mod)
	empty_span, empty_str_ok := ast_push_str_bytes(&mod, nil)
	testing.expect(t, empty_str_ok && ast_get_str(&mod, empty_span) == "")
	cond, ok1 := ast_push_node(&mod, .Lit_Bool, {}, Ast_Data{a = 1}, base.make_byte_span(0, 4))
	then_b, ok2 := ast_push_node(&mod, .Block, {}, Ast_Data{}, base.make_byte_span(5, 8))
	if_ex, ok3 := ast_push_extra_slice(&mod, {u32(then_b), u32(base.INVALID_NODE)})
	n_if, ok4 := ast_push_node_checked(
		&mod, .If_Expr, {}, Ast_Data{a = u32(cond), b = if_ex.start},
		base.make_byte_span(0, 8), {cond, then_b, base.INVALID_NODE},
	)
	ty_body, ok5 := ast_push_node(&mod, .Type_Record, {}, Ast_Data{}, base.make_byte_span(9, 12))
	ty_ex, ok6 := ast_push_extra_slice(&mod, {7, u32(ty_body), 0, 0})
	n_ty, ok7 := ast_push_node_checked(
		&mod, .Type_Decl, {}, Ast_Data{a = ty_ex.start, b = ty_ex.end},
		base.make_byte_span(9, 12), {ty_body},
	)
	h_ex, ok8 := ast_push_extra_slice(&mod, {8, u32(ty_body), 0, 0, 0, 0})
	n_h, ok9 := ast_push_node_checked(
		&mod, .Handler_Decl, {}, Ast_Data{a = h_ex.start, b = h_ex.end},
		base.make_byte_span(13, 20), {ty_body},
	)
	testing.expect(t, ok1 && ok2 && ok3 && ok4 && ok5 && ok6 && ok7 && ok8 && ok9)
	testing.expect(t, n_if != base.INVALID_NODE && n_ty != base.INVALID_NODE)
	testing.expect(t, n_h != base.INVALID_NODE && ast_verify_post_order(&mod))
	mod.extra.data[ty_ex.start + 2] = 5
	testing.expect(t, !ast_verify_post_order(&mod))

	counter: base.Counting_Allocator
	base.counting_allocator_init(&counter, context.allocator, true, -1)
	raw_bytes := [?]byte{'a', '\r', '\n', 0xff, 0xc3, '\n', 'b', 'c'}
	bad_src := string(raw_bytes[:])
	idx, idx_ok := line_index_build(bad_src, base.counting_allocator(&counter))
	testing.expect(t, idx_ok && line_index_line_count(&idx) == 3)
	for off := u32(0); off <= u32(len(bad_src)) + 2; off += 1 {
		rl, rbc, ruc := line_index_resolve(&idx, bad_src, off)
		el, ebc, euc := base.compute_line_col_utf16(bad_src, off)
		testing.expect(t, rl == el && rbc == ebc && ruc == euc)
	}
	line_index_destroy(&idx)
	testing.expect_value(t, counter.live_bytes, u64(0))
}
