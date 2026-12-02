#+build !wasm32
package lexer

import "base:runtime"
import "core:mem"
import "core:testing"
import "exp:base"

Test_Harness :: struct {
	backing_alloc:  mem.Allocator,
	counting:       base.Counting_Allocator,
	explicit_alloc: mem.Allocator,
	trap:           base.Trap_Allocator,
	saved_alloc:    mem.Allocator,
	saved_temp:     mem.Allocator,
	interner:       Local_Interner,
	str_buf:        base.Byte_Builder,
	diags:          base.Diag_List,
	counters:       base.Work_Counters,
	lx:             Lexer,
}

harness_init :: proc(
	h: ^Test_Harness,
	source: string,
	capture_trivia := false,
	poison_uninit := true,
) {
	h^ = {}
	h.backing_alloc = runtime.default_allocator()
	base.counting_allocator_init(&h.counting, h.backing_alloc, poison_uninit)
	h.explicit_alloc = base.counting_allocator(&h.counting)
	h.saved_alloc = context.allocator
	h.saved_temp = context.temp_allocator
	context.allocator = base.trap_allocator(&h.trap)
	context.temp_allocator = base.trap_allocator(&h.trap)
	local_interner_init(&h.interner, h.explicit_alloc)
	base.builder_init(&h.str_buf, h.explicit_alloc)
	base.diag_list_init(&h.diags, h.explicit_alloc)
	lexer_init(
		&h.lx,
		source,
		&h.interner,
		&h.str_buf,
		&h.diags,
		&h.counters,
		h.explicit_alloc,
		capture_trivia,
	)
}

harness_destroy :: proc(t: ^testing.T, h: ^Test_Harness) {
	lexer_destroy(&h.lx)
	base.diag_list_destroy(&h.diags)
	base.builder_destroy(&h.str_buf)
	local_interner_destroy(&h.interner)
	context.allocator = h.saved_alloc
	context.temp_allocator = h.saved_temp
	testing.expect_value(t, h.trap.attempt_count, u64(0))
	testing.expect_value(t, h.counting.live_bytes, u64(0))
}

@(test)
test_token_layout_and_names :: proc(t: ^testing.T) {
	testing.expect_value(t, size_of(Stream_Token), 16)
	testing.expect_value(t, size_of(Local_Intern_Entry), 16)
	for k in Token_Kind {
		name := get_token_kind_name(k)
		testing.expect(t, len(name) > 0)
	}
	testing.expect(t, is_keyword_token(.Kw_Fn))
	testing.expect(t, is_keyword_token(.Kw_Export))
	testing.expect(t, is_keyword_token(.Kw_True))
	testing.expect(t, is_keyword_token(.Kw_Not))
	testing.expect(t, !is_keyword_token(.Ident_Lower))
	testing.expect(t, !is_keyword_token(.Ident_Upper))
	testing.expect(t, !is_keyword_token(.Wildcard))
	testing.expect(t, !is_keyword_token(.Eof))
	testing.expect(t, is_field_name_token(.Ident_Lower))
	testing.expect(t, is_field_name_token(.Kw_Type))
	testing.expect(t, is_field_name_token(.Kw_Struct))
	testing.expect(t, is_field_name_token(.Kw_Enum))
	testing.expect(t, is_field_name_token(.Kw_Trait))
	testing.expect(t, is_field_name_token(.Kw_End))
	testing.expect(t, !is_field_name_token(.Ident_Upper))
}

@(test)
test_all_keywords_and_identifiers :: proc(t: ^testing.T) {
	src := "fn do end if then else match with type struct enum trait effect handler handle use " +
		"for in while loop break continue return defer import export " +
		"true false and or not " +
		"value distinct self where _ _tmp fooBar FooBar"
	expected := [?]Token_Kind{
		.Kw_Fn, .Kw_Do, .Kw_End, .Kw_If, .Kw_Then, .Kw_Else, .Kw_Match, .Kw_With,
		.Kw_Type, .Kw_Struct, .Kw_Enum, .Kw_Trait, .Kw_Effect, .Kw_Handler, .Kw_Handle, .Kw_Use,
		.Kw_For, .Kw_In, .Kw_While, .Kw_Loop, .Kw_Break, .Kw_Continue,
		.Kw_Return, .Kw_Defer, .Kw_Import, .Kw_Export,
		.Kw_True, .Kw_False, .Kw_And, .Kw_Or, .Kw_Not,
		.Ident_Lower, .Ident_Lower, .Ident_Lower, .Ident_Lower,
		.Wildcard, .Ident_Lower, .Ident_Lower, .Ident_Upper,
	}
	h: Test_Harness
	harness_init(&h, src)
	defer harness_destroy(t, &h)
	for want, idx in expected {
		tok := lexer_next(&h.lx)
		testing.expect_value(t, tok.kind, want)
		id := get_token_str_id(tok)
		testing.expect_value(t, get_interned_slice(&h.interner, id), lexer_get_token_text(&h.lx, tok))
		if idx == 31 {
			testing.expect_value(t, id, SYM_VALUE)
		} else if idx == 32 {
			testing.expect_value(t, id, SYM_DISTINCT)
		} else if idx == 33 {
			testing.expect_value(t, id, SYM_SELF)
		} else if idx == 34 {
			testing.expect_value(t, id, SYM_WHERE)
		} else if idx == 35 {
			testing.expect_value(t, id, SYM_WILDCARD)
		}
	}
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Eof)
	testing.expect_value(t, h.counters.tokens_lexed, u64(len(expected)))
	testing.expect(t, !base.has_errors(&h.diags))
}

@(test)
test_local_interner_zero_copy_and_no_probe_allocs :: proc(t: ^testing.T) {
	src := "alpha beta alpha gamma beta value distinct self"
	h: Test_Harness
	harness_init(&h, src)
	defer harness_destroy(t, &h)

	id_a1, ok1 := intern_slice(&h.interner, src, 0, 5)
	testing.expect(t, ok1)
	id_b1, ok2 := intern_slice(&h.interner, src, 6, 4)
	testing.expect(t, ok2)
	id_g1, ok3 := intern_slice(&h.interner, src, 17, 5)
	testing.expect(t, ok3)
	testing.expect(t, id_a1 != id_b1 && id_b1 != id_g1)

	allocs_before := h.counting.total_alloc_count
	id_a2, ok4 := intern_slice(&h.interner, src, 11, 5)
	testing.expect(t, ok4)
	testing.expect_value(t, id_a2, id_a1)
	id_b2, ok5 := intern_slice(&h.interner, src, 23, 4)
	testing.expect(t, ok5)
	testing.expect_value(t, id_b2, id_b1)
	id_v, ok6 := intern_slice(&h.interner, src, 28, 5)
	testing.expect(t, ok6)
	testing.expect_value(t, id_v, SYM_VALUE)
	found_a, fa := find_interned_slice(&h.interner, "alpha")
	testing.expect(t, fa)
	testing.expect_value(t, found_a, id_a1)
	_, fm := find_interned_slice(&h.interner, "missing")
	testing.expect(t, !fm)
	testing.expect_value(t, h.counting.total_alloc_count, allocs_before)

	sliced := get_interned_slice(&h.interner, id_a1)
	testing.expect_value(t, sliced, "alpha")
	src_start := uintptr(raw_data(src))
	src_end := src_start + uintptr(len(src))
	slice_ptr := uintptr(raw_data(sliced))
	testing.expect(t, slice_ptr >= src_start && slice_ptr < src_end)
}

@(test)
test_all_operators_and_sup_one :: proc(t: ^testing.T) {
	src := "( ) [ ] { } , : . .. ..= ... -> => = == != < <= > >= ! # " +
		"+ - * / % +% -% *% ++ | ^ & ~ << >> >>> ¹"
	expected := [?]Token_Kind{
		.LParen, .RParen, .LBracket, .RBracket, .LBrace, .RBrace,
		.Comma, .Colon, .Dot, .Dot_Dot, .Dot_Dot_Eq, .Dot_Dot_Dot,
		.Arrow, .Fat_Arrow, .Eq, .Eq_Eq, .Bang_Eq, .Lt, .Lt_Eq, .Gt, .Gt_Eq,
		.Bang, .Hash, .Plus, .Minus, .Star, .Slash, .Percent,
		.Plus_Percent, .Minus_Percent, .Star_Percent, .Plus_Plus,
		.Pipe, .Caret, .Amp, .Tilde, .Shl, .Shr, .Ushr, .Sup_One,
	}
	h: Test_Harness
	harness_init(&h, src)
	defer harness_destroy(t, &h)
	for want in expected {
		tok := lexer_next(&h.lx)
		testing.expect_value(t, tok.kind, want)
	}
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Eof)
	testing.expect(t, !base.has_errors(&h.diags))
}

@(test)
test_integer_literals_and_boundaries :: proc(t: ^testing.T) {
	src := "0 42 1_000_000 9223372036854775807 9223372036854775808 " +
		"0xff 0xFFFF_FFFF_FFFF_FFFF 0b1010_0101 0o755 0o1777777777777777777777"
	h: Test_Harness
	harness_init(&h, src)
	defer harness_destroy(t, &h)

	t0 := lexer_next(&h.lx)
	testing.expect_value(t, t0.kind, Token_Kind.Int_Lit)
	testing.expect_value(t, t0.payload, u64(0))

	t1 := lexer_next(&h.lx)
	testing.expect_value(t, t1.payload, u64(42))

	t2 := lexer_next(&h.lx)
	testing.expect_value(t, t2.payload, u64(1_000_000))

	t_max := lexer_next(&h.lx)
	testing.expect_value(t, t_max.payload, u64(9223372036854775807))
	testing.expect(t, !(.Max_I64_Plus_One in t_max.flags))

	t_plus1 := lexer_next(&h.lx)
	testing.expect_value(t, t_plus1.payload, u64(0x8000_0000_0000_0000))
	testing.expect(t, .Max_I64_Plus_One in t_plus1.flags)

	t_hex := lexer_next(&h.lx)
	testing.expect_value(t, t_hex.payload, u64(0xff))
	testing.expect(t, .Is_Bit_Pattern in t_hex.flags)

	t_hex_max := lexer_next(&h.lx)
	testing.expect_value(t, t_hex_max.payload, max(u64))
	testing.expect(t, .Is_Bit_Pattern in t_hex_max.flags)

	t_bin := lexer_next(&h.lx)
	testing.expect_value(t, t_bin.payload, u64(0b1010_0101))
	testing.expect(t, .Is_Bit_Pattern in t_bin.flags)

	t_oct := lexer_next(&h.lx)
	testing.expect_value(t, t_oct.payload, u64(0o755))
	testing.expect(t, .Is_Bit_Pattern in t_oct.flags)

	t_oct_max := lexer_next(&h.lx)
	testing.expect_value(t, t_oct_max.payload, max(u64))
	testing.expect(t, .Is_Bit_Pattern in t_oct_max.flags)

	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Eof)
	testing.expect(t, !base.has_errors(&h.diags))
}

@(test)
test_integer_errors_and_overflows :: proc(t: ^testing.T) {
	src := "9223372036854775809 0x1_0000_0000_0000_0000 0o2000000000000000000000 " +
		"0x 0b 0o 0x_1 1__2 1_ 0b102 0o78 0x1g 123abc"
	h: Test_Harness
	harness_init(&h, src)
	defer harness_destroy(t, &h)
	count := 0
	for lexer_next(&h.lx).kind != .Eof {
		count += 1
	}
	testing.expect_value(t, count, 13)
	diags := base.get_diagnostics(&h.diags)
	testing.expect_value(t, len(diags), 13)
	testing.expect_value(t, diags[0].code, base.Diag_Code.E0007_Integer_Literal_Overflow)
	testing.expect_value(t, diags[1].code, base.Diag_Code.E0007_Integer_Literal_Overflow)
	testing.expect_value(t, diags[2].code, base.Diag_Code.E0007_Integer_Literal_Overflow)
	for i := 3; i < 13; i += 1 {
		testing.expect_value(t, diags[i].code, base.Diag_Code.E0006_Invalid_Number_Literal)
	}
}

@(test)
test_float_literals_and_dot_disambiguation :: proc(t: ^testing.T) {
	src := "1.5 2.0e-3 6e23 1_000.25_5e+1 5.abs() .5 0..10 0..=10 5."
	h: Test_Harness
	harness_init(&h, src)
	defer harness_destroy(t, &h)

	f0 := lexer_next(&h.lx)
	testing.expect_value(t, f0.kind, Token_Kind.Float_Lit)
	testing.expect_value(t, get_token_f64(f0), f64(1.5))

	f1 := lexer_next(&h.lx)
	testing.expect_value(t, f1.kind, Token_Kind.Float_Lit)
	testing.expect_value(t, get_token_f64(f1), f64(2.0e-3))

	f2 := lexer_next(&h.lx)
	testing.expect_value(t, f2.kind, Token_Kind.Float_Lit)
	testing.expect_value(t, get_token_f64(f2), f64(6e23))

	f3 := lexer_next(&h.lx)
	testing.expect_value(t, f3.kind, Token_Kind.Float_Lit)
	testing.expect_value(t, get_token_f64(f3), f64(10002.55))

	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Int_Lit)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Dot)
	t_abs := lexer_next(&h.lx)
	testing.expect_value(t, t_abs.kind, Token_Kind.Ident_Lower)
	testing.expect_value(t, lexer_get_token_text(&h.lx, t_abs), "abs")
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.LParen)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.RParen)

	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Dot)
	t_five := lexer_next(&h.lx)
	testing.expect_value(t, t_five.kind, Token_Kind.Int_Lit)
	testing.expect_value(t, t_five.payload, u64(5))

	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Int_Lit)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Dot_Dot)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Int_Lit)

	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Int_Lit)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Dot_Dot_Eq)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Int_Lit)

	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Int_Lit)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Dot)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Eof)
	testing.expect(t, !base.has_errors(&h.diags))
}

@(test)
test_float_errors :: proc(t: ^testing.T) {
	src := "1.5e 1.5e+ 1_.5 1.5_ 1.5_e2 1.5e_2 1.5e2_ 1.5abc"
	h: Test_Harness
	harness_init(&h, src)
	defer harness_destroy(t, &h)
	count := 0
	for lexer_next(&h.lx).kind != .Eof {
		count += 1
	}
	testing.expect_value(t, count, 8)
	diags := base.get_diagnostics(&h.diags)
	testing.expect_value(t, len(diags), 8)
	for d in diags {
		testing.expect_value(t, d.code, base.Diag_Code.E0008_Invalid_Float_Literal)
	}
}

@(test)
test_string_escapes_and_unicode :: proc(t: ^testing.T) {
	hp: Test_Harness
	harness_init(&hp, `"plain"`)
	defer harness_destroy(t, &hp)
	t_plain := lexer_next(&hp.lx)
	testing.expect_value(t, t_plain.kind, Token_Kind.String_Lit)
	testing.expect(t, !(.Has_Escapes in t_plain.flags))
	testing.expect_value(t, lexer_get_decoded_string(&hp.lx, t_plain), "plain")
	testing.expect_value(t, hp.str_buf.len_bytes, u32(0))
	testing.expect(t, !base.has_errors(&hp.diags))

	he: Test_Harness
	harness_init(&he, `"a\nb\tc\rd\0\\e\"f\{g\}h\$i\u{1F600}\u{41}"`)
	defer harness_destroy(t, &he)
	t_esc := lexer_next(&he.lx)
	testing.expect_value(t, t_esc.kind, Token_Kind.String_Lit)
	testing.expect(t, .Has_Escapes in t_esc.flags)
	want := "a\nb\tc\rd\x00\\e\"f{g}h$i\U0001F600A"
	testing.expect_value(t, lexer_get_decoded_string(&he.lx, t_esc), want)
	testing.expect(t, !base.has_errors(&he.diags))
}

@(test)
test_string_escape_errors :: proc(t: ^testing.T) {
	src := `"\q" "\u1234" "\u{}" "\u{1234567}" "\u{110000}" "\u{D800}" "\u{DFFF}" "\u{12G4}"`
	h: Test_Harness
	harness_init(&h, src)
	defer harness_destroy(t, &h)
	for lexer_next(&h.lx).kind != .Eof {
	}
	diags := base.get_diagnostics(&h.diags)
	testing.expect_value(t, len(diags), 8)
	testing.expect_value(t, diags[0].code, base.Diag_Code.E0004_Invalid_Escape_Sequence)
	for i := 1; i < 8; i += 1 {
		testing.expect_value(t, diags[i].code, base.Diag_Code.E0005_Invalid_Unicode_Escape)
	}
}

@(test)
test_string_interpolation_and_format_specs :: proc(t: ^testing.T) {
	src := `"hi {name}! {price:.2} {n:08x} {s:>10} {v:?} {x:*^12}"`
	h: Test_Harness
	harness_init(&h, src)
	defer harness_destroy(t, &h)

	t0 := lexer_next(&h.lx)
	testing.expect_value(t, t0.kind, Token_Kind.String_Start)
	testing.expect_value(t, lexer_get_decoded_string(&h.lx, t0), "hi ")
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Ident_Lower)

	t1 := lexer_next(&h.lx)
	testing.expect_value(t, t1.kind, Token_Kind.String_Mid)
	testing.expect_value(t, lexer_get_decoded_string(&h.lx, t1), "! ")
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Ident_Lower)
	f_prec := lexer_next(&h.lx)
	testing.expect_value(t, f_prec.kind, Token_Kind.Fmt_Spec)
	testing.expect_value(t, lexer_get_token_text(&h.lx, f_prec), ":.2")
	sp_prec := unpack_format_spec(f_prec.payload)
	testing.expect(t, .Has_Precision in sp_prec.flags)
	testing.expect_value(t, sp_prec.precision, u16(2))

	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.String_Mid)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Ident_Lower)
	f_hex := lexer_next(&h.lx)
	testing.expect_value(t, f_hex.kind, Token_Kind.Fmt_Spec)
	sp_hex := unpack_format_spec(f_hex.payload)
	testing.expect(t, .Zero_Pad in sp_hex.flags && .Has_Width in sp_hex.flags)
	testing.expect_value(t, sp_hex.width, u16(8))
	testing.expect_value(t, sp_hex.kind, Fmt_Type.Lower_Hex)

	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.String_Mid)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Ident_Lower)
	f_align := lexer_next(&h.lx)
	sp_align := unpack_format_spec(f_align.payload)
	testing.expect_value(t, sp_align.align, Fmt_Align.Right)
	testing.expect_value(t, sp_align.width, u16(10))

	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.String_Mid)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Ident_Lower)
	f_dbg := lexer_next(&h.lx)
	testing.expect_value(t, unpack_format_spec(f_dbg.payload).kind, Fmt_Type.Debug)

	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.String_Mid)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Ident_Lower)
	f_fill := lexer_next(&h.lx)
	sp_fill := unpack_format_spec(f_fill.payload)
	testing.expect(t, .Has_Fill in sp_fill.flags)
	testing.expect_value(t, sp_fill.fill, rune('*'))
	testing.expect_value(t, sp_fill.align, Fmt_Align.Center)
	testing.expect_value(t, sp_fill.width, u16(12))

	t_end := lexer_next(&h.lx)
	testing.expect_value(t, t_end.kind, Token_Kind.String_End)
	testing.expect_value(t, lexer_get_decoded_string(&h.lx, t_end), "")
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Eof)
	testing.expect(t, !base.has_errors(&h.diags))
}

@(test)
test_interp_nested_delims_and_unmatched_rparen :: proc(t: ^testing.T) {
	src := `"{ { a: 1 }.a }" "{ f(k: 2) }" "{ [:] }" "{ ) }" "{ ] }" "a{"b{c}"}"`
	expected := [?]Token_Kind{
		.String_Start, .LBrace, .Ident_Lower, .Colon, .Int_Lit, .RBrace, .Dot, .Ident_Lower,
		.String_End,
		.String_Start, .Ident_Lower, .LParen, .Ident_Lower, .Colon, .Int_Lit, .RParen,
		.String_End,
		.String_Start, .LBracket, .Colon, .RBracket, .String_End,
		.String_Start, .RParen, .String_End,
		.String_Start, .RBracket, .String_End,
		.String_Start, .String_Start, .Ident_Lower, .String_End, .String_End,
	}
	h: Test_Harness
	harness_init(&h, src)
	defer harness_destroy(t, &h)
	for want in expected {
		tok := lexer_next(&h.lx)
		testing.expect_value(t, tok.kind, want)
	}
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Eof)
	testing.expect_value(t, h.lx.interp_depth, u32(0))
	testing.expect(t, !base.has_errors(&h.diags))
}

@(test)
test_interp_invalid_format_specs_and_unterminated :: proc(t: ^testing.T) {
	src := `"{x:.}" "{x:z}" "{x:10z}" "{x:99999}" "{x:.2"`
	h: Test_Harness
	harness_init(&h, src)
	defer harness_destroy(t, &h)
	for lexer_next(&h.lx).kind != .Eof {
	}
	diags := base.get_diagnostics(&h.diags)
	testing.expect(t, len(diags) >= 5)
	testing.expect_value(t, diags[0].code, base.Diag_Code.E0009_Invalid_Format_Spec)
	testing.expect_value(t, diags[1].code, base.Diag_Code.E0009_Invalid_Format_Spec)
	testing.expect_value(t, diags[2].code, base.Diag_Code.E0009_Invalid_Format_Spec)
	testing.expect_value(t, diags[3].code, base.Diag_Code.E0009_Invalid_Format_Spec)
	testing.expect_value(t, diags[4].code, base.Diag_Code.E0009_Invalid_Format_Spec)
}

@(test)
test_literal_lbrace_rules :: proc(t: ^testing.T) {
	src := "\"\\{x}\" \"{}\" \"{\\\"a\\\": 1}\" \"{\n}\" " +
		"\"\\d{3}\" \"\\d{2,5}\" \"\\d{2,}\" \"{1 + 2}\""
	h: Test_Harness
	harness_init(&h, src)
	defer harness_destroy(t, &h)

	s0 := lexer_next(&h.lx)
	testing.expect_value(t, s0.kind, Token_Kind.String_Lit)
	testing.expect_value(t, lexer_get_decoded_string(&h.lx, s0), "{x}")

	s1 := lexer_next(&h.lx)
	testing.expect_value(t, s1.kind, Token_Kind.String_Lit)
	testing.expect_value(t, lexer_get_decoded_string(&h.lx, s1), "{}")

	s2 := lexer_next(&h.lx)
	testing.expect_value(t, s2.kind, Token_Kind.String_Lit)
	testing.expect_value(t, lexer_get_decoded_string(&h.lx, s2), `{"a": 1}`)

	s3 := lexer_next(&h.lx)
	testing.expect_value(t, s3.kind, Token_Kind.String_Lit)
	testing.expect_value(t, lexer_get_decoded_string(&h.lx, s3), "{\n}")

	s4 := lexer_next(&h.lx)
	testing.expect_value(t, s4.kind, Token_Kind.String_Lit)

	s5 := lexer_next(&h.lx)
	testing.expect_value(t, s5.kind, Token_Kind.String_Lit)

	s6 := lexer_next(&h.lx)
	testing.expect_value(t, s6.kind, Token_Kind.String_Lit)

	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.String_Start)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Int_Lit)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Plus)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Int_Lit)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.String_End)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Eof)
}

@(test)
test_regex_counts_without_invalid_escapes :: proc(t: ^testing.T) {
	src := `"[0-9]{3}" "[a-z]{2,5}" "[0-9]{2,}" "{3:05}"`
	h: Test_Harness
	harness_init(&h, src)
	defer harness_destroy(t, &h)

	s0 := lexer_next(&h.lx)
	testing.expect_value(t, s0.kind, Token_Kind.String_Lit)
	testing.expect_value(t, lexer_get_decoded_string(&h.lx, s0), "[0-9]{3}")

	s1 := lexer_next(&h.lx)
	testing.expect_value(t, s1.kind, Token_Kind.String_Lit)
	testing.expect_value(t, lexer_get_decoded_string(&h.lx, s1), "[a-z]{2,5}")

	s2 := lexer_next(&h.lx)
	testing.expect_value(t, s2.kind, Token_Kind.String_Lit)
	testing.expect_value(t, lexer_get_decoded_string(&h.lx, s2), "[0-9]{2,}")

	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.String_Start)
	t_num := lexer_next(&h.lx)
	testing.expect_value(t, t_num.kind, Token_Kind.Int_Lit)
	testing.expect_value(t, t_num.payload, u64(3))
	t_fmt := lexer_next(&h.lx)
	testing.expect_value(t, t_fmt.kind, Token_Kind.Fmt_Spec)
	testing.expect_value(t, lexer_get_token_text(&h.lx, t_fmt), ":05")
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.String_End)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Eof)
	testing.expect(t, !base.has_errors(&h.diags))
}

@(test)
test_raw_multiline_dedent_strings :: proc(t: ^testing.T) {
	src := "'''single\\n{x}'''\n" +
		"'''\n    line 1\n      indented\n\n    line 4\n    '''\n" +
		"'''\n    '''\n" +
		"'''\r\n  crlf1\r\n  crlf2\r\n  '''"
	h: Test_Harness
	harness_init(&h, src)
	defer harness_destroy(t, &h)

	r0 := lexer_next(&h.lx)
	testing.expect_value(t, r0.kind, Token_Kind.Raw_String_Lit)
	testing.expect(t, .Is_Raw in r0.flags)
	testing.expect_value(t, lexer_get_decoded_string(&h.lx, r0), `single\n{x}`)

	r1 := lexer_next(&h.lx)
	testing.expect_value(t, r1.kind, Token_Kind.Raw_String_Lit)
	testing.expect_value(
		t,
		lexer_get_decoded_string(&h.lx, r1),
		"line 1\n  indented\n\nline 4",
	)

	r2 := lexer_next(&h.lx)
	testing.expect_value(t, r2.kind, Token_Kind.Raw_String_Lit)
	testing.expect_value(t, lexer_get_decoded_string(&h.lx, r2), "")

	r3 := lexer_next(&h.lx)
	testing.expect_value(t, r3.kind, Token_Kind.Raw_String_Lit)
	testing.expect_value(t, lexer_get_decoded_string(&h.lx, r3), "crlf1\ncrlf2")

	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Eof)
	testing.expect(t, !base.has_errors(&h.diags))
}

@(test)
test_shebang_comments_trivia_and_leading_newline :: proc(t: ^testing.T) {
	src := "#!/usr/bin/env exp\n--- doc line\n-- normal comment\n\nfn a -- trailing\n  b\r\n  c"
	h: Test_Harness
	harness_init(&h, src, true)
	defer harness_destroy(t, &h)

	t_fn := lexer_next(&h.lx)
	testing.expect_value(t, t_fn.kind, Token_Kind.Kw_Fn)
	testing.expect(t, .Leading_Newline in t_fn.flags)

	t_a := lexer_next(&h.lx)
	testing.expect_value(t, t_a.kind, Token_Kind.Ident_Lower)
	testing.expect(t, !(.Leading_Newline in t_a.flags))

	t_b := lexer_next(&h.lx)
	testing.expect_value(t, t_b.kind, Token_Kind.Ident_Lower)
	testing.expect(t, .Leading_Newline in t_b.flags)

	t_c := lexer_next(&h.lx)
	testing.expect_value(t, t_c.kind, Token_Kind.Ident_Lower)
	testing.expect(t, .Leading_Newline in t_c.flags)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Eof)

	trivia := lexer_get_trivia(&h.lx)
	testing.expect_value(t, len(trivia), 5)
	testing.expect_value(t, trivia[0].kind, Trivia_Kind.Shebang)
	testing.expect_value(
		t,
		src[trivia[0].span.start_bytes:trivia[0].span.end_bytes],
		"#!/usr/bin/env exp",
	)
	testing.expect_value(t, trivia[1].kind, Trivia_Kind.Doc_Comment)
	testing.expect_value(
		t,
		src[trivia[1].span.start_bytes:trivia[1].span.end_bytes],
		"--- doc line",
	)
	testing.expect_value(t, trivia[2].kind, Trivia_Kind.Line_Comment)
	testing.expect_value(t, trivia[3].kind, Trivia_Kind.Blank_Line)
	testing.expect_value(t, trivia[4].kind, Trivia_Kind.Line_Comment)

	h_no: Test_Harness
	harness_init(&h_no, src, false)
	defer harness_destroy(t, &h_no)
	for lexer_next(&h_no.lx).kind != .Eof {
	}
	testing.expect_value(t, len(lexer_get_trivia(&h_no.lx)), 0)
	testing.expect_value(t, len(h_no.lx.trivia), 0)
}

@(test)
test_split_head_gt_generics :: proc(t: ^testing.T) {
	src := "List<List<Option<Int>>> xs: List<Int>= []"
	h: Test_Harness
	harness_init(&h, src)
	defer harness_destroy(t, &h)

	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Ident_Upper)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Lt)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Ident_Upper)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Lt)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Ident_Upper)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Lt)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Ident_Upper)

	testing.expect_value(t, lexer_peek(&h.lx, 0).kind, Token_Kind.Ushr)
	g1, ok1 := lexer_split_head_gt(&h.lx)
	testing.expect(t, ok1)
	testing.expect_value(t, g1.kind, Token_Kind.Gt)
	testing.expect_value(t, lexer_get_token_text(&h.lx, g1), ">")

	testing.expect_value(t, lexer_peek(&h.lx, 0).kind, Token_Kind.Shr)
	g2, ok2 := lexer_split_head_gt(&h.lx)
	testing.expect(t, ok2)
	testing.expect_value(t, g2.kind, Token_Kind.Gt)
	testing.expect_value(t, g2.start_bytes, g1.start_bytes + 1)

	testing.expect_value(t, lexer_peek(&h.lx, 0).kind, Token_Kind.Gt)
	g3, ok3 := lexer_split_head_gt(&h.lx)
	testing.expect(t, ok3)
	testing.expect_value(t, g3.kind, Token_Kind.Gt)
	testing.expect_value(t, g3.start_bytes, g2.start_bytes + 1)

	_, not_gt := lexer_split_head_gt(&h.lx)
	testing.expect(t, !not_gt)

	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Ident_Lower)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Colon)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Ident_Upper)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Lt)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Ident_Upper)

	testing.expect_value(t, lexer_peek(&h.lx, 0).kind, Token_Kind.Gt_Eq)
	g4, ok4 := lexer_split_head_gt(&h.lx)
	testing.expect(t, ok4)
	testing.expect_value(t, g4.kind, Token_Kind.Gt)
	testing.expect_value(t, lexer_get_token_text(&h.lx, g4), ">")

	t_eq := lexer_next(&h.lx)
	testing.expect_value(t, t_eq.kind, Token_Kind.Eq)
	testing.expect_value(t, lexer_get_token_text(&h.lx, t_eq), "=")
	testing.expect_value(t, t_eq.start_bytes, g4.start_bytes + 1)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.LBracket)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.RBracket)
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Eof)
}

@(test)
test_ring_streaming_over_2000_tokens_and_lookahead :: proc(t: ^testing.T) {
	backing := runtime.default_allocator()
	src_builder: base.Byte_Builder
	base.builder_init(&src_builder, backing)
	defer base.builder_destroy(&src_builder)

	total_tokens := u32(2500)
	for i := u32(0); i < total_tokens; i += 1 {
		if i > 0 {
			testing.expect(t, base.push_byte(&src_builder, ' '))
		}
		if i % 2 == 0 {
			testing.expect(t, base.push_u64(&src_builder, u64(i)))
		} else {
			testing.expect(t, base.push_byte(&src_builder, '+'))
		}
	}
	src := base.get_builder_string(&src_builder)

	h: Test_Harness
	harness_init(&h, src)
	defer harness_destroy(t, &h)

	for i := u32(0); i < total_tokens; i += 1 {
		if i + 100 < total_tokens {
			pk := lexer_peek(&h.lx, 100)
			if (i + 100) % 2 == 0 {
				testing.expect_value(t, pk.kind, Token_Kind.Int_Lit)
				testing.expect_value(t, pk.payload, u64(i + 100))
			} else {
				testing.expect_value(t, pk.kind, Token_Kind.Plus)
			}
		}
		tok := lexer_next(&h.lx)
		if i % 2 == 0 {
			testing.expect_value(t, tok.kind, Token_Kind.Int_Lit)
			testing.expect_value(t, tok.payload, u64(i))
		} else {
			testing.expect_value(t, tok.kind, Token_Kind.Plus)
		}
	}
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Eof)
	testing.expect_value(t, h.counters.tokens_lexed, u64(total_tokens))
	testing.expect_value(t, len(h.lx.spill), 0)
	testing.expect(t, !base.has_errors(&h.diags))
}

@(test)
test_lookahead_spill_buffer_and_recovery :: proc(t: ^testing.T) {
	backing := runtime.default_allocator()
	src_builder: base.Byte_Builder
	base.builder_init(&src_builder, backing)
	defer base.builder_destroy(&src_builder)

	total_tokens := u32(2000)
	for i := u32(0); i < total_tokens; i += 1 {
		if i > 0 {
			testing.expect(t, base.push_byte(&src_builder, ' '))
		}
		testing.expect(t, base.push_u64(&src_builder, u64(i)))
	}
	src := base.get_builder_string(&src_builder)

	h: Test_Harness
	harness_init(&h, src)
	defer harness_destroy(t, &h)

	for i := u32(0); i < 300; i += 1 {
		tok := lexer_next(&h.lx)
		testing.expect_value(t, tok.payload, u64(i))
	}
	pk600 := lexer_peek(&h.lx, 600)
	testing.expect_value(t, pk600.kind, Token_Kind.Int_Lit)
	testing.expect_value(t, pk600.payload, u64(900))
	testing.expect(t, len(h.lx.spill) >= 1024)

	pk1200 := lexer_peek(&h.lx, 1200)
	testing.expect_value(t, pk1200.kind, Token_Kind.Int_Lit)
	testing.expect_value(t, pk1200.payload, u64(1500))
	testing.expect(t, len(h.lx.spill) >= 2048)

	for i := u32(300); i < total_tokens; i += 1 {
		tok := lexer_next(&h.lx)
		testing.expect_value(t, tok.kind, Token_Kind.Int_Lit)
		testing.expect_value(t, tok.payload, u64(i))
	}
	testing.expect_value(t, lexer_next(&h.lx).kind, Token_Kind.Eof)
	testing.expect_value(t, h.lx.spill_count, u32(0))
	testing.expect_value(t, h.counters.tokens_lexed, u64(total_tokens))
	testing.expect(t, !base.has_errors(&h.diags))
}

@(test)
test_long_token_length_and_utf8_and_depth_guards :: proc(t: ^testing.T) {
	backing := runtime.default_allocator()
	src_builder: base.Byte_Builder
	base.builder_init(&src_builder, backing)
	defer base.builder_destroy(&src_builder)

	testing.expect(t, base.push_byte(&src_builder, '"'))
	for i := 0; i < 70_000; i += 1 {
		testing.expect(t, base.push_byte(&src_builder, 'a'))
	}
	testing.expect(t, base.push_byte(&src_builder, '"'))
	src := base.get_builder_string(&src_builder)

	h: Test_Harness
	harness_init(&h, src)
	defer harness_destroy(t, &h)

	tok := lexer_next(&h.lx)
	testing.expect_value(t, tok.kind, Token_Kind.String_Lit)
	testing.expect(t, .Long_Length in tok.flags)
	testing.expect_value(t, lexer_get_token_len_bytes(&h.lx, tok), u32(70_002))
	testing.expect_value(t, len(lexer_get_token_text(&h.lx, tok)), 70_002)
	testing.expect_value(t, len(lexer_get_decoded_string(&h.lx, tok)), 70_000)
	testing.expect(t, !base.has_errors(&h.diags))

	bad_bytes := [?]byte{0xff, ' ', 0xc2, 0xb9, ' ', '@'}
	bad_utf8 := string(bad_bytes[:])
	h2: Test_Harness
	harness_init(&h2, bad_utf8)
	defer harness_destroy(t, &h2)
	testing.expect_value(t, lexer_next(&h2.lx).kind, Token_Kind.Invalid)
	testing.expect_value(t, lexer_next(&h2.lx).kind, Token_Kind.Sup_One)
	testing.expect_value(t, lexer_next(&h2.lx).kind, Token_Kind.Invalid)
	testing.expect_value(t, lexer_next(&h2.lx).kind, Token_Kind.Eof)
	diags := base.get_diagnostics(&h2.diags)
	testing.expect_value(t, len(diags), 2)
	testing.expect_value(t, diags[0].code, base.Diag_Code.E0010_Invalid_Utf8_Sequence)
	testing.expect_value(t, diags[1].code, base.Diag_Code.E0001_Invalid_Character)
}

@(test)
test_interp_max_depth_and_unterminated_raw_string :: proc(t: ^testing.T) {
	backing := runtime.default_allocator()
	src_builder: base.Byte_Builder
	base.builder_init(&src_builder, backing)
	defer base.builder_destroy(&src_builder)

	for i := u32(0); i <= MAX_INTERP_DEPTH; i += 1 {
		testing.expect(t, base.push_string(&src_builder, `"{`))
	}
	testing.expect(t, base.push_byte(&src_builder, 'x'))
	for i := u32(0); i <= MAX_INTERP_DEPTH; i += 1 {
		testing.expect(t, base.push_string(&src_builder, `}"`))
	}
	src := base.get_builder_string(&src_builder)

	h: Test_Harness
	harness_init(&h, src)
	defer harness_destroy(t, &h)
	for lexer_next(&h.lx).kind != .Eof {
	}
	testing.expect(t, base.has_errors(&h.diags))
	found_depth := false
	for d in base.get_diagnostics(&h.diags) {
		if d.code == .E0026_Max_Nesting_Depth_Exceeded {
			found_depth = true
		}
	}
	testing.expect(t, found_depth)

	h_raw: Test_Harness
	harness_init(&h_raw, "'''unterminated raw")
	defer harness_destroy(t, &h_raw)
	testing.expect_value(t, lexer_next(&h_raw.lx).kind, Token_Kind.Raw_String_Lit)
	testing.expect_value(t, lexer_next(&h_raw.lx).kind, Token_Kind.Eof)
	raw_diags := base.get_diagnostics(&h_raw.diags)
	testing.expect_value(t, len(raw_diags), 1)
	testing.expect_value(
		t,
		raw_diags[0].code,
		base.Diag_Code.E0003_Unterminated_Raw_String,
	)
}
