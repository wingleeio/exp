#+build !wasm32
package exp_fmt

import "base:runtime"
import "core:mem"
import "core:os"
import "core:strings"
import "core:testing"
import "exp:ast"
import "exp:base"
import "exp:lexer"
import "exp:parser"

@(private = "file")
Fmt_Test_Harness :: struct {
	backing:        mem.Allocator,
	out_counting:   base.Counting_Allocator,
	scratch_count:  base.Counting_Allocator,
	out_alloc:      mem.Allocator,
	scratch_alloc:  mem.Allocator,
	trap:           base.Trap_Allocator,
	saved_alloc:    mem.Allocator,
	saved_temp:     mem.Allocator,
}

@(private = "file")
harness_init :: proc(h: ^Fmt_Test_Harness) {
	h^ = {}
	h.backing = runtime.default_allocator()
	base.counting_allocator_init(&h.out_counting, h.backing, true)
	base.counting_allocator_init(&h.scratch_count, h.backing, true)
	h.out_alloc = base.counting_allocator(&h.out_counting)
	h.scratch_alloc = base.counting_allocator(&h.scratch_count)
	h.saved_alloc = context.allocator
	h.saved_temp = context.temp_allocator
	context.allocator = base.trap_allocator(&h.trap)
	context.temp_allocator = base.trap_allocator(&h.trap)
}

@(private = "file")
harness_destroy :: proc(t: ^testing.T, h: ^Fmt_Test_Harness) {
	context.allocator = h.saved_alloc
	context.temp_allocator = h.saved_temp
	testing.expect_value(t, h.trap.attempt_count, u64(0))
	testing.expect_value(t, h.out_counting.live_bytes, u64(0))
	testing.expect_value(t, h.scratch_count.live_bytes, u64(0))
}

@(private = "file")
Parsed_Ast :: struct {
	source:   string,
	mod:      ast.Ast_Module,
	interner: lexer.Local_Interner,
	str_buf:  base.Byte_Builder,
	diags:    base.Diag_List,
	ok:       bool,
}

@(private = "file")
parsed_ast_init :: proc(pa: ^Parsed_Ast, src: string, alloc: mem.Allocator) {
	pa^ = {source = src}
	if err := ast.ast_module_init(&pa.mod, u32(len(src)), true, true); err != nil {
		return
	}
	lexer.local_interner_init(&pa.interner, alloc)
	base.builder_init(&pa.str_buf, alloc)
	base.diag_list_init(&pa.diags, alloc)
	p_ok := parser.parse_module(src, &pa.mod, &pa.interner, &pa.str_buf, &pa.diags, nil, alloc, true)
	pa.ok = p_ok && !base.has_errors(&pa.diags) && ast.ast_verify_post_order(&pa.mod)
}

@(private = "file")
parsed_ast_destroy :: proc(pa: ^Parsed_Ast) {
	base.diag_list_destroy(&pa.diags)
	base.builder_destroy(&pa.str_buf)
	lexer.local_interner_destroy(&pa.interner)
	ast.ast_module_destroy(&pa.mod)
	pa^ = {}
}

@(private = "file")
count_non_blank_trivia :: proc(mod: ^ast.Ast_Module) -> u32 {
	count: u32 = 0
	for tr in ast.ast_get_trivia(mod) {
		if tr.kind != .Blank_Line {
			count += 1
		}
	}
	return count
}

@(private = "file")
get_ast_string_val :: proc(pa: ^Parsed_Ast, id: base.Node_Id) -> string {
	d := ast.ast_get_data(&pa.mod, id)
	if .In_Str_Arena in ast.ast_get_flags(&pa.mod, id) {
		return ast.ast_get_str(&pa.mod, base.make_byte_span(d.a, d.b))
	}
	return pa.source[d.a:d.b]
}

@(private = "file")
get_ast_int_val :: proc(pa: ^Parsed_Ast, id: base.Node_Id) -> i64 {
	d := ast.ast_get_data(&pa.mod, id)
	if .Out_Of_Line_Pool in ast.ast_get_flags(&pa.mod, id) {
		return ast.ast_get_i64(&pa.mod, d.a)
	}
	return i64(i32(d.a))
}

@(private = "file")
ast_syms_equal :: proc(a: ^Parsed_Ast, sa: base.Str_Id, b: ^Parsed_Ast, sb: base.Str_Id) -> bool {
	if sa == base.INVALID_STR && sb == base.INVALID_STR {
		return true
	}
	if sa == base.INVALID_STR || sb == base.INVALID_STR {
		return false
	}
	return lexer.get_interned_slice(&a.interner, sa) == lexer.get_interned_slice(&b.interner, sb)
}

@(private = "file")
ast_slices_equal :: proc(
	a: ^Parsed_Ast,
	sa: []u32,
	b: ^Parsed_Ast,
	sb: []u32,
	depth: u32,
) -> bool {
	if len(sa) != len(sb) {
		return false
	}
	for i := 0; i < len(sa); i += 1 {
		if !ast_nodes_equal(a, base.Node_Id(sa[i]), b, base.Node_Id(sb[i]), depth + 1) {
			return false
		}
	}
	return true
}

@(private = "file")
ast_structured_equal :: proc(
	a: ^Parsed_Ast,
	sa: []u32,
	b: ^Parsed_Ast,
	sb: []u32,
	sym_count: int,
	node_count: int,
	sec_count: int,
	depth: u32,
) -> bool {
	if len(sa) != len(sb) || len(sa) < sym_count + node_count + sec_count {
		return false
	}
	for i := 0; i < sym_count; i += 1 {
		if !ast_syms_equal(a, base.Str_Id(sa[i]), b, base.Str_Id(sb[i])) {
			return false
		}
	}
	for i := sym_count; i < sym_count + node_count; i += 1 {
		if !ast_nodes_equal(a, base.Node_Id(sa[i]), b, base.Node_Id(sb[i]), depth + 1) {
			return false
		}
	}
	hdr_end := sym_count + node_count + sec_count
	for i := sym_count + node_count; i < hdr_end; i += 1 {
		if sa[i] != sb[i] {
			return false
		}
	}
	return ast_slices_equal(a, sa[hdr_end:], b, sb[hdr_end:], depth)
}

@(private = "file")
ast_nodes_equal_decl :: proc(
	a: ^Parsed_Ast,
	na: base.Node_Id,
	b: ^Parsed_Ast,
	nb: base.Node_Id,
	kind: ast.Ast_Kind,
	depth: u32,
) -> bool {
	da := ast.ast_get_data(&a.mod, na)
	db := ast.ast_get_data(&b.mod, nb)
	if kind == .Import_Decl {
		return ast_syms_equal(a, base.Str_Id(da.a), b, base.Str_Id(db.a)) &&
			ast_nodes_equal(a, base.Node_Id(da.b), b, base.Node_Id(db.b), depth + 1)
	}
	if kind == .Field_Decl {
		pa := ast.ast_get_extra_slice(&a.mod, da.b, da.b + 2)
		pb := ast.ast_get_extra_slice(&b.mod, db.b, db.b + 2)
		return ast_syms_equal(a, base.Str_Id(da.a), b, base.Str_Id(db.a)) &&
			ast_slices_equal(a, pa, b, pb, depth)
	}
	sa := ast.ast_get_extra_slice(&a.mod, da.a, da.b)
	sb := ast.ast_get_extra_slice(&b.mod, db.a, db.b)
	if kind == .Attr || kind == .Ctor_Decl || kind == .Macro_Invoke {
		return ast_structured_equal(a, sa, b, sb, 1, 0, 0, depth)
	}
	if kind == .Fn_Decl {
		return ast_structured_equal(a, sa, b, sb, 2, 3, 4, depth)
	}
	if kind == .Fn_Sig {
		return ast_structured_equal(a, sa, b, sb, 1, 2, 3, depth)
	}
	if kind == .Type_Decl {
		return ast_structured_equal(a, sa, b, sb, 1, 1, 2, depth)
	}
	if kind == .Effect_Decl {
		return ast_structured_equal(a, sa, b, sb, 1, 0, 3, depth)
	}
	if kind == .Handler_Decl {
		return ast_structured_equal(a, sa, b, sb, 1, 1, 4, depth)
	}
	if kind == .Handler_Clause {
		return ast_structured_equal(a, sa, b, sb, 3, 2, 0, depth)
	}
	return ast_slices_equal(a, sa, b, sb, depth)
}

@(private = "file")
ast_nodes_equal_leaf_or_pair :: proc(
	a: ^Parsed_Ast,
	na: base.Node_Id,
	b: ^Parsed_Ast,
	nb: base.Node_Id,
	ka: ast.Ast_Kind,
	depth: u32,
) -> bool {
	da := ast.ast_get_data(&a.mod, na)
	db := ast.ast_get_data(&b.mod, nb)
	if ka == .Lit_Bool || ka == .Pat_Lit_Bool {
		return da.a == db.a
	}
	if ka == .Lit_Int || ka == .Pat_Lit_Int {
		return get_ast_int_val(a, na) == get_ast_int_val(b, nb)
	}
	if ka == .Lit_Float || ka == .Pat_Lit_Float {
		fa := transmute(u64)ast.ast_get_f64(&a.mod, da.a)
		fb := transmute(u64)ast.ast_get_f64(&b.mod, db.a)
		return fa == fb
	}
	if ka == .Lit_String || ka == .Pat_Lit_String {
		return get_ast_string_val(a, na) == get_ast_string_val(b, nb)
	}
	if ka == .Unary_Op {
		return da.b == db.b && ast_nodes_equal(a, base.Node_Id(da.a), b, base.Node_Id(db.a), depth + 1)
	}
	if ka == .Binary_Op {
		pa := ast.ast_get_extra_slice(&a.mod, da.b, da.b + 2)
		pb := ast.ast_get_extra_slice(&b.mod, db.b, db.b + 2)
		return da.a == db.a && ast_slices_equal(a, pa, b, pb, depth)
	}
	if ka == .Format_Part {
		spec_eq := (da.a == ast.EXTRA_NONE && db.a == ast.EXTRA_NONE) ||
			(da.a != ast.EXTRA_NONE && db.a != ast.EXTRA_NONE &&
			ast.ast_get_fmt_spec(&a.mod, da.a) == ast.ast_get_fmt_spec(&b.mod, db.a))
		return spec_eq && ast_nodes_equal(a, base.Node_Id(da.b), b, base.Node_Id(db.b), depth + 1)
	}
	pa := ast.ast_get_extra_slice(&a.mod, da.b, da.b + 2)
	pb := ast.ast_get_extra_slice(&b.mod, db.b, db.b + 2)
	return ast_nodes_equal(a, base.Node_Id(da.a), b, base.Node_Id(db.a), depth + 1) &&
		ast_slices_equal(a, pa, b, pb, depth)
}

@(private = "file")
ast_nodes_equal :: proc(
	a: ^Parsed_Ast,
	na: base.Node_Id,
	b: ^Parsed_Ast,
	nb: base.Node_Id,
	depth: u32,
) -> bool {
	if na == base.INVALID_NODE && nb == base.INVALID_NODE {
		return true
	}
	if na == base.INVALID_NODE || nb == base.INVALID_NODE || depth > base.MAX_NESTING_DEPTH {
		return false
	}
	ka := ast.ast_get_kind(&a.mod, na)
	if ka != ast.ast_get_kind(&b.mod, nb) {
		return false
	}
	da := ast.ast_get_data(&a.mod, na)
	db := ast.ast_get_data(&b.mod, nb)
	switch ka {
	case .Invalid, .Error, .Lit_Unit, .Wildcard, .Break_Stmt, .Continue_Stmt, .Pat_Wildcard,
		.Pat_Unit, .Ty_Unit, .Type_Opaque:
		return true
	case .Lit_Bool, .Pat_Lit_Bool, .Lit_Int, .Pat_Lit_Int, .Lit_Float, .Pat_Lit_Float,
		.Lit_String, .Pat_Lit_String, .Unary_Op, .Binary_Op, .Format_Part, .If_Expr, .Match_Arm,
		.For_Expr:
		return ast_nodes_equal_leaf_or_pair(a, na, b, nb, ka, depth)
	case .Ident_Lower, .Ident_Upper, .Field_Accessor, .Pat_Ident, .Ty_Var, .Type_Param:
		return ast_syms_equal(a, base.Str_Id(da.a), b, base.Str_Id(db.a))
	case .Field_Access:
		return ast_syms_equal(a, base.Str_Id(da.b), b, base.Str_Id(db.b)) &&
			ast_nodes_equal(a, base.Node_Id(da.a), b, base.Node_Id(db.a), depth + 1)
	case .Named_Arg, .Record_Field, .Pat_Record_Field, .Ty_Record_Field, .Param, .Ty_Constraint:
		return ast_syms_equal(a, base.Str_Id(da.a), b, base.Str_Id(db.a)) &&
			ast_nodes_equal(a, base.Node_Id(da.b), b, base.Node_Id(db.b), depth + 1)
	case .Return_Stmt, .Defer_Stmt, .Use_Expr, .Record_Spread, .Pat_List_Rest, .Type_Alias,
		.Type_Distinct, .Ty_Effect_Entry, .Paren_Expr, .Loop_Expr:
		return ast_nodes_equal(a, base.Node_Id(da.a), b, base.Node_Id(db.a), depth + 1)
	case .Assign, .Bind_Pattern, .Index_Access, .Map_Entry, .Range_Expr, .While_Expr, .Typed_Expr,
		.Pat_Or, .Value_Clause:
		return ast_nodes_equal(a, base.Node_Id(da.a), b, base.Node_Id(db.a), depth + 1) &&
			ast_nodes_equal(a, base.Node_Id(da.b), b, base.Node_Id(db.b), depth + 1)
	case .Path_Expr:
		sa := ast.ast_get_extra_slice(&a.mod, da.a, da.b)
		sb := ast.ast_get_extra_slice(&b.mod, db.a, db.b)
		if len(sa) != len(sb) {
			return false
		}
		for i := 0; i < len(sa); i += 1 {
			if !ast_syms_equal(a, base.Str_Id(sa[i]), b, base.Str_Id(sb[i])) {
				return false
			}
		}
		return true
	case .Import_Decl, .Attr, .Macro_Invoke, .Fn_Decl, .Type_Decl, .Effect_Decl, .Handler_Decl,
		.Binding_Decl, .Field_Decl, .Ctor_Decl, .Fn_Sig, .Handler_Clause, .Module, .Block,
		.String_Interp,
		.Record_Lit, .Tuple_Lit, .List_Lit, .Map_Lit, .Type_Ability, .Type_Record, .Type_Struct,
		.Type_Variant,
		.Pat_Record, .Pat_Tuple, .Pat_List, .Ty_Tuple, .Ty_Error_Union, .Use_Handle, .Match_Expr,
		.Call, .Lambda, .Do_Block, .Handle_Expr, .Use_Bind, .Pat_Ctor, .Ty_Named, .Ty_Fail_Set,
		.Ty_Record, .Ty_Effect_Row, .Ty_Fn:
		return ast_nodes_equal_decl(a, na, b, nb, ka, depth)
	}
	unreachable()
}

@(private = "file")
verify_conformance_valid_formatted :: proc(
	t: ^testing.T,
	path: string,
	orig: ^Parsed_Ast,
	formatted: string,
	h: ^Fmt_Test_Harness,
) {
	testing.expectf(t, !strings.contains(formatted, "\r"), "CR found in formatted %s", path)
	if len(formatted) > 0 {
		testing.expectf(t, formatted[len(formatted) - 1] == '\n', "missing trailing LF in %s", path)
	}
	re: Parsed_Ast
	parsed_ast_init(&re, formatted, h.scratch_alloc)
	defer parsed_ast_destroy(&re)
	testing.expectf(t, re.ok, "formatted output failed re-parse on %s", path)
	orig_cm := count_non_blank_trivia(&orig.mod)
	re_cm := count_non_blank_trivia(&re.mod)
	testing.expectf(t, re_cm == orig_cm, "comment mismatch %s: %d vs %d", path, orig_cm, re_cm)
	if re.ok {
		eq := ast_nodes_equal(orig, orig.mod.root, &re, re.mod.root, 0)
		testing.expectf(t, eq, "AST mismatch after formatting %s", path)
	}

	formatted2, fmt2_ok := format_source(formatted, h.out_alloc, h.scratch_alloc)
	defer if len(formatted2) > 0 {
		delete(formatted2, h.out_alloc)
	}
	testing.expectf(t, fmt2_ok, "second format_source failed on %s", path)
	testing.expectf(t, formatted2 == formatted, "format_source not idempotent on %s", path)

	foreign_edits := collect_foreign_idiom_edits(orig.source, nil, h.scratch_alloc)
	defer if len(foreign_edits) > 0 {
		delete(foreign_edits, h.scratch_alloc)
	}
	testing.expectf(
		t,
		len(foreign_edits) == 0,
		"unexpected foreign-idiom edit on valid conformance file %s (%d edits)",
		path,
		len(foreign_edits),
	)
	fixed, _, fix_ok := fix_source(orig.source, nil, h.out_alloc, h.scratch_alloc)
	defer if len(fixed) > 0 {
		delete(fixed, h.out_alloc)
	}
	testing.expectf(t, fix_ok, "fix_source failed on valid %s", path)
	testing.expectf(t, fixed == formatted, "fix_source altered valid %s beyond fmt", path)
}

@(private = "file")
verify_conformance_format :: proc(
	t: ^testing.T,
	path: string,
	valid_count: ^int,
	invalid_count: ^int,
) {
	raw, read_err := os.read_entire_file_from_path(path, context.allocator)
	testing.expectf(t, read_err == nil, "failed reading %s", path)
	if read_err != nil {
		return
	}
	defer delete(raw)
	src := string(raw)

	h: Fmt_Test_Harness
	harness_init(&h)
	defer harness_destroy(t, &h)

	orig: Parsed_Ast
	parsed_ast_init(&orig, src, h.scratch_alloc)
	defer parsed_ast_destroy(&orig)

	formatted, fmt_ok := format_source(src, h.out_alloc, h.scratch_alloc)
	defer if len(formatted) > 0 {
		delete(formatted, h.out_alloc)
	}
	if !orig.ok {
		invalid_count^ += 1
		testing.expectf(t, !fmt_ok, "expected format refusal on invalid %s", path)
		testing.expectf(t, len(formatted) == 0, "expected empty output on invalid %s", path)
		return
	}
	valid_count^ += 1
	testing.expectf(t, fmt_ok, "format_source failed on valid %s", path)
	if fmt_ok {
		verify_conformance_valid_formatted(t, path, &orig, formatted, &h)
	}
}

@(private = "file")
run_conformance_dir_fmt :: proc(
	t: ^testing.T,
	dir: string,
	valid_count: ^int,
	invalid_count: ^int,
) {
	infos, err := os.read_directory_by_path(dir, -1, context.allocator)
	testing.expectf(t, err == nil, "failed reading dir %s", dir)
	if err != nil {
		return
	}
	defer os.file_info_slice_delete(infos, context.allocator)
	for info in infos {
		if info.type != .Regular || !strings.has_suffix(info.name, ".exp") {
			continue
		}
		verify_conformance_format(t, info.fullpath, valid_count, invalid_count)
	}
}

@(private = "file")
join_conformance_dir :: proc(rel: string, alloc: mem.Allocator) -> string {
	joined: string
	err1: os.Error
	if len(rel) > 0 {
		parts := [6]string{#directory, "..", "..", "tests", "conformance", rel}
		joined, err1 = os.join_path(parts[:], alloc)
	} else {
		parts := [5]string{#directory, "..", "..", "tests", "conformance"}
		joined, err1 = os.join_path(parts[:], alloc)
	}
	assert(err1 == nil)
	cleaned, err2 := os.clean_path(joined, alloc)
	if err2 == nil {
		delete(joined, alloc)
		return cleaned
	}
	return joined
}

@(test)
test_format_all_conformance_files_idempotent :: proc(t: ^testing.T) {
	alloc := context.allocator
	d0 := join_conformance_dir("", alloc)
	defer delete(d0, alloc)
	d1 := join_conformance_dir("lib", alloc)
	defer delete(d1, alloc)
	d2 := join_conformance_dir("defects", alloc)
	defer delete(d2, alloc)
	d3 := join_conformance_dir("neg", alloc)
	defer delete(d3, alloc)
	valid_count := 0
	invalid_count := 0
	run_conformance_dir_fmt(t, d0, &valid_count, &invalid_count)
	run_conformance_dir_fmt(t, d1, &valid_count, &invalid_count)
	run_conformance_dir_fmt(t, d2, &valid_count, &invalid_count)
	run_conformance_dir_fmt(t, d3, &valid_count, &invalid_count)
	testing.expectf(t, valid_count >= 100, "expected >= 100 valid files, got %d", valid_count)
	testing.expectf(t, invalid_count >= 5, "expected >= 5 invalid files, got %d", invalid_count)
}

@(private = "file")
expect_format_eq :: proc(t: ^testing.T, input: string, expected: string) {
	h: Fmt_Test_Harness
	harness_init(&h)
	defer harness_destroy(t, &h)

	out1, ok1 := format_source(input, h.out_alloc, h.scratch_alloc)
	defer if len(out1) > 0 {
		delete(out1, h.out_alloc)
	}
	testing.expect(t, ok1)
	testing.expect_value(t, out1, expected)

	out2, ok2 := format_source(out1, h.out_alloc, h.scratch_alloc)
	defer if len(out2) > 0 {
		delete(out2, h.out_alloc)
	}
	testing.expect(t, ok2)
	testing.expect_value(t, out2, out1)
}

@(test)
test_format_canonical_layout_and_comments :: proc(t: ^testing.T) {
	src := "#!/usr/bin/env exp\r\n" +
		"-- file header\r\n\r\n\r\n" +
		"import   geo=\"lib/geometry\"\r\n" +
		"import \"lib/colors\"\r\n" +
		"--- Docs for add.\r\n" +
		"export fn add( a:Int , b:Int )->Int\r\n" +
		"\t-- body note\r\n" +
		"\ta+b -- sum\r\n" +
		"end\r\n"
	expected := "#!/usr/bin/env exp\n" +
		"-- file header\n\n" +
		"import geo = \"lib/geometry\"\n" +
		"import \"lib/colors\"\n\n" +
		"--- Docs for add.\n" +
		"export fn add(a: Int, b: Int) -> Int\n" +
		"    -- body note\n" +
		"    a + b -- sum\n" +
		"end\n"
	expect_format_eq(t, src, expected)
}

@(test)
test_format_handler_clauses_canonical_arrow :: proc(t: ^testing.T) {
	src := "effect Store\n" +
		"  get(k:String)->Int\n" +
		"end\n" +
		"handler Mem:Store\n" +
		"  fn get(k) => k.len()\n" +
		"end\n" +
		"fn run()\n" +
		"  a = handle Store.get(\"a\") with Fail.raise(NotFound(_)) => 0\n" +
		"  use handle Store.get(k) => k.len()\n" +
		"  handle Store.get(\"a\") with\n" +
		"    value(x) => [x]\n" +
		"    Store.get(k) => k.len()\n" +
		"    Fail.raise(InvalidId(_) | NotFound(_)) => [0]\n" +
		"  end\n" +
		"end\n"
	expected := "effect Store\n" +
		"    get(k: String) -> Int\n" +
		"end\n\n" +
		"handler Mem: Store\n" +
		"    fn get(k) => k.len()\n" +
		"end\n\n" +
		"fn run()\n" +
		"    a = handle Store.get(\"a\") with fail(NotFound(_)) => 0\n" +
		"    use handle Store.get(k) => k.len()\n" +
		"    handle Store.get(\"a\") with\n" +
		"        value(x) => [x]\n" +
		"        Store.get(k) => k.len()\n" +
		"        fail(InvalidId(_) | NotFound(_)) => [0]\n" +
		"    end\n" +
		"end\n"
	expect_format_eq(t, src, expected)
}

@(test)
test_fix_migrates_legacy_inline_handler_clauses :: proc(t: ^testing.T) {
	src := "fn run()\n" +
		"    handle work() with\n" +
		"        fn Fail.raise(NotFound(_)) 0 end\n" +
		"        fn Logger.info(m) print(m) end\n" +
		"        fn value(x) x + 1 end\n" +
		"    end\n" +
		"end\n"
	expected := "fn run()\n" +
		"    handle work() with\n" +
		"        fail(NotFound(_)) => 0\n" +
		"        Logger.info(m) => print(m)\n" +
		"        value(x) => x + 1\n" +
		"    end\n" +
		"end\n"
	h: Fmt_Test_Harness
	harness_init(&h)
	defer harness_destroy(t, &h)
	fixed, changed, ok := fix_source(src, nil, h.out_alloc, h.scratch_alloc)
	defer if len(fixed) > 0 {
		delete(fixed, h.out_alloc)
	}
	testing.expect(t, ok && changed)
	testing.expect_value(t, fixed, expected)
}

@(test)
test_format_strings_raw_interp_and_negation :: proc(t: ^testing.T) {
	src := "fn demo(x: Int, p: Float)\n" +
		"    s = \"val={p:.2} hex={x:08x}\"\n" +
		"    r = '''\n" +
		"      line1 \\n {raw}\n" +
		"        line2\n" +
		"      '''\n" +
		"    d = - -x\n" +
		"    t = (1,)\n" +
		"    m = [:]\n" +
		"    (s, r, d, t, m)\n" +
		"end\n"
	expected := "fn demo(x: Int, p: Float)\n" +
		"    s = \"val={p:.2} hex={x:08x}\"\n" +
		"    r = '''\n" +
		"        line1 \\n {raw}\n" +
		"          line2\n" +
		"        '''\n" +
		"    d = - -x\n" +
		"    t = (1,)\n" +
		"    m = [:]\n" +
		"    (s, r, d, t, m)\n" +
		"end\n"
	expect_format_eq(t, src, expected)
}

@(test)
test_format_long_line_wrapping_under_100_cols :: proc(t: ^testing.T) {
	src := "export fn computeLongValues(" +
		"firstParameter: Int, secondParameter: Int, thirdParameter: Int, " +
		"fourthParameter: Int, fifthParameter: Int) -> Int\n" +
		"    total = firstParameter + secondParameter + thirdParameter + " +
		"fourthParameter + fifthParameter + firstParameter + secondParameter\n" +
		"    total\n" +
		"end\n"
	h: Fmt_Test_Harness
	harness_init(&h)
	defer harness_destroy(t, &h)

	out1, ok1 := format_source(src, h.out_alloc, h.scratch_alloc)
	defer if len(out1) > 0 {
		delete(out1, h.out_alloc)
	}
	testing.expect(t, ok1)
	pos := 0
	for pos < len(out1) {
		end := pos
		for end < len(out1) && out1[end] != '\n' {
			end += 1
		}
		testing.expectf(t, end - pos <= int(MAX_LINE_COLS), "line exceeds 100 cols: %d", end - pos)
		pos = end + 1
	}
	re: Parsed_Ast
	parsed_ast_init(&re, out1, h.scratch_alloc)
	defer parsed_ast_destroy(&re)
	testing.expect(t, re.ok)

	out2, ok2 := format_source(out1, h.out_alloc, h.scratch_alloc)
	defer if len(out2) > 0 {
		delete(out2, h.out_alloc)
	}
	testing.expect(t, ok2)
	testing.expect_value(t, out2, out1)
}

@(test)
test_format_refuses_invalid_syntax :: proc(t: ^testing.T) {
	h: Fmt_Test_Harness
	harness_init(&h)
	defer harness_destroy(t, &h)

	bad_inputs := [?]string{
		"fn broken(\n",
		"fn missingEnd()\n    1 + 2\n",
		"x = .5\n",
		"x = 1 === 2\n",
		"x = 1 + * 2\n",
		"match x with = 1 end\n",
		"if true then 1 else\n",
		"@@@ ###\n",
	}
	for bad in bad_inputs {
		out, ok := format_source(bad, h.out_alloc, h.scratch_alloc)
		if len(out) > 0 {
			delete(out, h.out_alloc)
		}
		testing.expect(t, !ok)
		testing.expect_value(t, out, "")
	}
}

@(test)
test_apply_text_edits_sorting_and_validation :: proc(t: ^testing.T) {
	h: Fmt_Test_Harness
	harness_init(&h)
	defer harness_destroy(t, &h)

	src := "alpha beta gamma"
	edits := [?]base.Text_Edit{
		{span = base.make_byte_span(11, 16), replacement = "GAMMA"},
		{span = base.make_byte_span(0, 5), replacement = "ALPHA"},
		{span = base.make_byte_span(6, 6), replacement = "_"},
	}
	res, ok := apply_text_edits(src, edits[:], h.out_alloc)
	defer if len(res) > 0 {
		delete(res, h.out_alloc)
	}
	testing.expect(t, ok)
	testing.expect_value(t, res, "ALPHA _beta GAMMA")

	overlap := [?]base.Text_Edit{
		{span = base.make_byte_span(0, 5), replacement = "a"},
		{span = base.make_byte_span(4, 8), replacement = "b"},
	}
	ov_res, ov_ok := apply_text_edits(src, overlap[:], h.out_alloc)
	testing.expect(t, !ov_ok)
	testing.expect_value(t, ov_res, "")

	oob := [?]base.Text_Edit{
		{span = base.make_byte_span(0, 99), replacement = "x"},
	}
	oob_res, oob_ok := apply_text_edits(src, oob[:], h.out_alloc)
	testing.expect(t, !oob_ok)
	testing.expect_value(t, oob_res, "")
}

@(test)
test_fix_foreign_idioms_js_ts_effect_ts :: proc(t: ^testing.T) {
	h: Fmt_Test_Harness
	harness_init(&h)
	defer harness_destroy(t, &h)

	foreign_src := "async function checkUser(id: Int, active: Bool) -> Int\n" +
		"    const ok = id === 1 && active || id !== 0;\n" +
		"    let val: Int = await Effect.succeed(42);\n" +
		"    var note = \"const x = 1 && y === z\";\n" +
		"    -- var comment = console.log(await Effect.fail(1))\n" +
		"    raw = '''\n" +
		"        const insideRaw = await Effect.succeed(9)\n" +
		"        '''\n" +
		"    if not ok then\n" +
		"        Effect.fail(note)\n" +
		"    end\n" +
		"    console.log(raw);\n" +
		"    val\n" +
		"end\n"

	diags: base.Diag_List
	base.diag_list_init(&diags, h.scratch_alloc)
	defer base.diag_list_destroy(&diags)

	edits := collect_foreign_idiom_edits(foreign_src, &diags, h.out_alloc)
	defer if len(edits) > 0 {
		delete(edits, h.out_alloc)
	}
	testing.expect(t, len(edits) >= 10)
	w0010_count := 0
	for d in base.get_diagnostics(&diags) {
		if d.code == .W0010_Foreign_Idiom_Rewrite {
			w0010_count += 1
			testing.expect(t, len(d.edits) > 0)
		}
	}
	testing.expect(t, w0010_count >= 10)

	fixed, changed, ok := fix_source(foreign_src, nil, h.out_alloc, h.scratch_alloc)
	defer if len(fixed) > 0 {
		delete(fixed, h.out_alloc)
	}
	testing.expect(t, ok)
	testing.expect(t, changed)
	re: Parsed_Ast
	parsed_ast_init(&re, fixed, h.scratch_alloc)
	defer parsed_ast_destroy(&re)
	testing.expect(t, re.ok)
	testing.expect(t, strings.contains(fixed, "fn checkUser(id: Int, active: Bool) -> Int"))
	testing.expect(t, strings.contains(fixed, "ok = id == 1 and active or id != 0"))
	testing.expect(t, strings.contains(fixed, "val: Int = 42"))
	testing.expect(t, strings.contains(fixed, "note = \"const x = 1 && y === z\""))
	testing.expect(t, strings.contains(fixed, "const insideRaw = await Effect.succeed(9)"))
	testing.expect(t, strings.contains(fixed, "-- var comment = console.log(await Effect.fail(1))"))
	testing.expect(t, strings.contains(fixed, "fail(note)"))
	testing.expect(t, strings.contains(fixed, "print(raw)"))

	fixed2, changed2, ok2 := fix_source(fixed, nil, h.out_alloc, h.scratch_alloc)
	defer if len(fixed2) > 0 {
		delete(fixed2, h.out_alloc)
	}
	testing.expect(t, ok2)
	testing.expect(t, !changed2)
	testing.expect_value(t, fixed2, fixed)
}

@(test)
test_fix_unused_var_and_precedence_safe_succeed :: proc(t: ^testing.T) {
	h: Fmt_Test_Harness
	harness_init(&h)
	defer harness_destroy(t, &h)

	src := "fn demo(r)\n" +
		"    unusedVal = 42\n" +
		"    { field } = r\n" +
		"    10\n" +
		"end\n"
	u_start := u32(strings.index(src, "unusedVal"))
	f_start := u32(strings.index(src, "field"))

	diags: base.Diag_List
	base.diag_list_init(&diags, h.scratch_alloc)
	defer base.diag_list_destroy(&diags)
	_ = base.push_diag(&diags, base.Diagnostic{
		code     = .E0035_Unused_Variable,
		severity = .Error,
		span     = base.make_byte_span(u_start, u_start + u32(len("unusedVal"))),
		message  = "unused local variable",
	})
	_ = base.push_diag(&diags, base.Diagnostic{
		code     = .E0035_Unused_Variable,
		severity = .Error,
		span     = base.make_byte_span(f_start, f_start + u32(len("field"))),
		message  = "unused local variable",
	})

	edits := collect_foreign_idiom_edits(src, &diags, h.out_alloc)
	defer if len(edits) > 0 {
		delete(edits, h.out_alloc)
	}
	testing.expect_value(t, len(edits), 1)
	testing.expect(t, len(base.get_diagnostics(&diags)[0].edits) == 1)
	testing.expect(t, len(base.get_diagnostics(&diags)[1].edits) == 0)

	fixed, changed, ok := fix_source(src, edits, h.out_alloc, h.scratch_alloc)
	defer if len(fixed) > 0 {
		delete(fixed, h.out_alloc)
	}
	testing.expect(t, ok)
	testing.expect(t, changed)
	testing.expect(t, strings.contains(fixed, "_unusedVal = 42"))
	testing.expect(t, strings.contains(fixed, "{ field } = r"))

	prec_src := "fn calc(a: Bool, b: Bool)\n" +
		"    x = 2 * Effect.succeed(1 + 2)\n" +
		"    y = not Effect.succeed(a || b)\n" +
		"    z = Effect.succeed(Effect.succeed(99))\n" +
		"    u = Effect.succeed()\n" +
		"    s = \"eq={a === b} spec={x:;>4}\"\n" +
		"    (x, y, z, u, s)\n" +
		"end\n"
	prec_fixed, prec_changed, prec_ok := fix_source(prec_src, nil, h.out_alloc, h.scratch_alloc)
	defer if len(prec_fixed) > 0 {
		delete(prec_fixed, h.out_alloc)
	}
	testing.expect(t, prec_ok && prec_changed)
	testing.expect(t, strings.contains(prec_fixed, "x = 2 * (1 + 2)"))
	testing.expect(t, strings.contains(prec_fixed, "y = not (a or b)"))
	testing.expect(t, strings.contains(prec_fixed, "z = 99"))
	testing.expect(t, strings.contains(prec_fixed, "u = ()"))
	testing.expect(t, strings.contains(prec_fixed, "s = \"eq={a == b} spec={x:;>4}\""))
	re_prec: Parsed_Ast
	parsed_ast_init(&re_prec, prec_fixed, h.scratch_alloc)
	defer parsed_ast_destroy(&re_prec)
	testing.expect(t, re_prec.ok)
}

@(test)
test_format_empty_comment_only_and_dangling_comments :: proc(t: ^testing.T) {
	expect_format_eq(t, "", "")
	expect_format_eq(t, "-- standalone comment\n", "-- standalone comment\n")

	dangling_src := "#tail\n" +
		"fn f(x: Int) -> Int -- fn header\n" +
		"    if x > 0 then\n" +
		"        x\n" +
		"        -- before else\n" +
		"    else\n" +
		"        -- inside else\n" +
		"        0\n" +
		"        -- before end\n" +
		"    end\n" +
		"    -- before fn end\n" +
		"end\n" +
		"-- trailing eof comment\n"
	expect_format_eq(t, dangling_src, dangling_src)

	tight_src := "async fn load(a: Bool, b: Bool)\n" +
		"    const (x, y) = await fetchPair()\n" +
		"    a&&b||x===y\n" +
		"end\n"
	h: Fmt_Test_Harness
	harness_init(&h)
	defer harness_destroy(t, &h)
	fixed, changed, ok := fix_source(tight_src, nil, h.out_alloc, h.scratch_alloc)
	defer if len(fixed) > 0 {
		delete(fixed, h.out_alloc)
	}
	testing.expect(t, ok && changed)
	testing.expect(t, strings.contains(fixed, "fn load(a: Bool, b: Bool)"))
	testing.expect(t, strings.contains(fixed, "(x, y) = fetchPair()"))
	testing.expect(t, strings.contains(fixed, "a and b or x == y"))
	re: Parsed_Ast
	parsed_ast_init(&re, fixed, h.scratch_alloc)
	defer parsed_ast_destroy(&re)
	testing.expect(t, re.ok)
}

@(test)
test_fix_valid_exp_no_false_positives_and_failure_injection :: proc(t: ^testing.T) {
	h: Fmt_Test_Harness
	harness_init(&h)
	defer harness_destroy(t, &h)

	valid_src := "#extern(js, global: \"fetch\", async: true)\n" +
		"fn rawFetch(url: String) -> String ! {Async}\n" +
		"end\n\n" +
		"fn usesNames(rec)\n" +
		"    const = 1\n" +
		"    let = 2\n" +
		"    await = 3\n" +
		"    const + let + await + rec.async + rec.await\n" +
		"end\n"
	edits := collect_foreign_idiom_edits(valid_src, nil, h.scratch_alloc)
	testing.expect_value(t, len(edits), 0)

	bad_extra := [?]base.Text_Edit{
		{span = base.make_byte_span(0, 5), replacement = "@@@"},
	}
	bad_out, bad_changed, bad_ok := fix_source(valid_src, bad_extra[:], h.out_alloc, h.scratch_alloc)
	testing.expect(t, !bad_ok && !bad_changed && len(bad_out) == 0)

	sample := "export fn add(a: Int, b: Int) -> Int\n    a + b\nend\n"
	for fail_at := i64(0); fail_at < 24; fail_at += 1 {
		backing := runtime.default_allocator()
		c_out: base.Counting_Allocator
		c_scr: base.Counting_Allocator
		base.counting_allocator_init(&c_out, backing, true, fail_at)
		base.counting_allocator_init(&c_scr, backing, true, fail_at)
		out, ok := format_source(
			sample, base.counting_allocator(&c_out), base.counting_allocator(&c_scr),
		)
		if ok && len(out) > 0 {
			delete(out, base.counting_allocator(&c_out))
		}
		testing.expect_value(t, c_out.live_bytes, u64(0))
		testing.expect_value(t, c_scr.live_bytes, u64(0))
	}
}

@(test)
test_format_and_fix_struct_enum_trait_and_record_alias :: proc(t: ^testing.T) {
	canon := "type Point = { x: Int, y: Int }\n\n" +
		"type RequestOptions = {\n" +
		"    timeoutMs: Int = 5000\n" +
		"    retries: Int = 2\n" +
		"    bearerToken: Option<String>\n" +
		"}\n\n" +
		"struct Metric\n" +
		"    name: String\n" +
		"    value: Float = 0.0\n" +
		"end\n\n" +
		"enum Shape\n" +
		"    Circle(radius: Float)\n" +
		"    Rect(w: Float, h: Float)\n" +
		"end\n\n" +
		"trait Printable\n" +
		"    fn format(self) -> String\n" +
		"end\n"
	expect_format_eq(t, canon, canon)

	legacy := "type Opts\n    timeoutMs: Int = 5000\n    retries: Int = 2\nend\n" +
		"type Color\n    Red\n    Blue\nend\n" +
		"type Showable\n    fn render(self) -> String\nend\n"
	h: Fmt_Test_Harness
	harness_init(&h)
	defer harness_destroy(t, &h)
	fixed, changed, ok := fix_source(legacy, nil, h.out_alloc, h.scratch_alloc)
	defer if len(fixed) > 0 {
		delete(fixed, h.out_alloc)
	}
	testing.expect(t, ok && changed)
	testing.expect(t, strings.contains(fixed, "type Opts = {"))
	testing.expect(t, strings.contains(fixed, "enum Color"))
	testing.expect(t, strings.contains(fixed, "trait Showable"))
	re: Parsed_Ast
	parsed_ast_init(&re, fixed, h.scratch_alloc)
	defer parsed_ast_destroy(&re)
	testing.expect(t, re.ok)
}

@(test)
test_format_macro_attributes_and_invocations :: proc(t: ^testing.T) {
	canon := "import ui = \"exp/ui\"\n\n" +
		"#proto.include!(\"schema/user.proto\")\n\n" +
		"#derive(json.Encode, json.Decode)\n" +
		"export struct User\n" +
		"    #json.rename(\"user_id\")\n" +
		"    id: Int\n" +
		"end\n\n" +
		"export effect Store\n" +
		"    #ui.reactive\n" +
		"    count() -> Int\n" +
		"end\n\n" +
		"#ui.component(shadow: true)\n" +
		"export fn Counter()\n" +
		"    x = #sql.query!(\"SELECT 1\", 42)\n" +
		"    #ui.view!(gap: 8) do x end\n" +
		"end\n"
	expect_format_eq(t, canon, canon)
}

@(test)
test_format_record_calls_and_standalone_do_blocks :: proc(t: ^testing.T) {
	canon := "fn demo(p: Point)\n" +
		"    Point { x, y } = p\n" +
		"    s = ui.spinner {}\n" +
		"    b = Button { label: \"Save\", disabled: false }\n" +
		"    ui.div {\n" +
		"        class: \"flex flex-col gap-4\",\n" +
		"        onClick: do\n" +
		"            save()\n" +
		"            notify()\n" +
		"        end,\n" +
		"        onChange: do |v|\n" +
		"            validate(v)\n" +
		"            set(v)\n" +
		"        end,\n" +
		"        children: => \"Done\",\n" +
		"    }\n" +
		"end\n"
	expect_format_eq(t, canon, canon)
}

@(private = "file")
expect_format_ast_eq :: proc(t: ^testing.T, input: string, expected: string) {
	h: Fmt_Test_Harness
	harness_init(&h)
	defer harness_destroy(t, &h)

	orig: Parsed_Ast
	parsed_ast_init(&orig, input, h.scratch_alloc)
	defer parsed_ast_destroy(&orig)
	testing.expect(t, orig.ok)

	out1, ok1 := format_source(input, h.out_alloc, h.scratch_alloc)
	defer if len(out1) > 0 {
		delete(out1, h.out_alloc)
	}
	testing.expect(t, ok1)
	testing.expect_value(t, out1, expected)

	re: Parsed_Ast
	parsed_ast_init(&re, out1, h.scratch_alloc)
	defer parsed_ast_destroy(&re)
	testing.expect(t, re.ok)
	testing.expect(t, ast_nodes_equal(&orig, orig.mod.root, &re, re.mod.root, 0))
	testing.expect_value(t, count_non_blank_trivia(&re.mod), count_non_blank_trivia(&orig.mod))

	out2, ok2 := format_source(out1, h.out_alloc, h.scratch_alloc)
	defer if len(out2) > 0 {
		delete(out2, h.out_alloc)
	}
	testing.expect(t, ok2)
	testing.expect_value(t, out2, out1)
}

@(test)
test_format_mixed_entry_brace_calls_single_line_and_explicit_fields :: proc(t: ^testing.T) {
	raw := "fn demo(p: Point, x: Int, y: Int, open: Bool, user, name, loading, u)\n" +
		"    Point { x: x, y: y } = p\n" +
		"    q = Point { x: x, y: y }\n" +
		"    r = { x: x, y: y }\n" +
		"    dialog.Trigger {   \"Open dialog\"   }\n" +
		"    ui.text { class: \"font-semibold\",   user.name }\n" +
		"    ui.text { name }\n" +
		"    dialog.Root { open: open, dialog.Trigger { \"Open\" } }\n" +
		"    ui.button { class: \"btn\", onClick: => save(), ui.icon { name: \"check\" }, \"Save\" }\n" +
		"    ui.div { if loading.get() then ui.spinner {} else ProfileCard(u) end }\n" +
		"end\n"
	expected := "fn demo(p: Point, x: Int, y: Int, open: Bool, user, name, loading, u)\n" +
		"    Point { x, y } = p\n" +
		"    q = Point { x: x, y: y }\n" +
		"    r = { x, y }\n" +
		"    dialog.Trigger { \"Open dialog\" }\n" +
		"    ui.text { class: \"font-semibold\", user.name }\n" +
		"    ui.text { name }\n" +
		"    dialog.Root { open: open, dialog.Trigger { \"Open\" } }\n" +
		"    ui.button { class: \"btn\", onClick: => save(), ui.icon { name: \"check\" }, \"Save\" }\n" +
		"    ui.div { if loading.get() then ui.spinner {} else ProfileCard(u) end }\n" +
		"end\n"
	expect_format_ast_eq(t, raw, expected)
}

@(test)
test_format_mixed_entry_brace_calls_multiline_http_and_timed :: proc(t: ^testing.T) {
	raw := "fn page(userId: Int, users)\n" +
		"    timed { label: \"load-profile\", profile = Users.find(userId), enrich(profile) }\n" +
		"    ui.div { for u in users do ProfileCard(u) end }\n" +
		"    http.serve {\n" +
		"        -- listen port\n" +
		"        port: 3000, -- default\n\n" +
		"        -- routes\n" +
		"        http.get(\"/health\") do |_req|\n" +
		"            http.json({ healthy: true })\n" +
		"        end, -- health\n" +
		"        http.get(\"/users\") do |req|\n" +
		"            list = Users.all(req)\n" +
		"            http.json(list)\n" +
		"        end,\n" +
		"        http.mount(projects.httpHandler { default: publicRequest, member: memberRequest })\n" +
		"        -- end routes\n" +
		"    }\n" +
		"end\n"
	expected := "fn page(userId: Int, users)\n" +
		"    timed {\n" +
		"        label: \"load-profile\",\n" +
		"        profile = Users.find(userId)\n" +
		"        enrich(profile)\n" +
		"    }\n" +
		"    ui.div {\n" +
		"        for u in users do\n" +
		"            ProfileCard(u)\n" +
		"        end\n" +
		"    }\n" +
		"    http.serve {\n" +
		"        -- listen port\n" +
		"        port: 3000, -- default\n\n" +
		"        -- routes\n" +
		"        http.get(\"/health\") do |_req| http.json({ healthy: true }) end -- health\n" +
		"        http.get(\"/users\") do |req|\n" +
		"            list = Users.all(req)\n" +
		"            http.json(list)\n" +
		"        end\n" +
		"        http.mount(projects.httpHandler { default: publicRequest, member: memberRequest })\n" +
		"        -- end routes\n" +
		"    }\n" +
		"end\n"
	expect_format_ast_eq(t, raw, expected)
}

@(test)
test_format_mixed_entry_brace_calls_nested_ui_and_edge_cases :: proc(t: ^testing.T) {
	raw := "fn modal(open: Bool, title: String)\n" +
		"    f {\n" +
		"        -- keep dot stmt separate\n" +
		"        \"a\",\n" +
		"        .name,\n" +
		"    }\n" +
		"    dialog.Root {\n" +
		"        open: open,\n" +
		"        onClick: =>\n" +
		"            save()\n" +
		"            notify()\n" +
		"        ,\n" +
		"        dialog.Trigger { \"Open dialog\" },\n" +
		"        dialog.Content {\n" +
		"            dialog.Title { title },\n" +
		"            dialog.Description { \"Are you sure you want to delete this project?\" },\n" +
		"        },\n" +
		"    }\n" +
		"end\n"
	expected := "fn modal(open: Bool, title: String)\n" +
		"    f {\n" +
		"        -- keep dot stmt separate\n" +
		"        \"a\",\n" +
		"        .name\n" +
		"    }\n" +
		"    dialog.Root {\n" +
		"        open: open,\n" +
		"        onClick: =>\n" +
		"            save()\n" +
		"            notify()\n" +
		"        ,\n" +
		"        dialog.Trigger { \"Open dialog\" }\n" +
		"        dialog.Content {\n" +
		"            dialog.Title { title }\n" +
		"            dialog.Description { \"Are you sure you want to delete this project?\" }\n" +
		"        }\n" +
		"    }\n" +
		"end\n"
	expect_format_ast_eq(t, raw, expected)
}
