#+build !wasm32
package sema

import "base:runtime"
import "core:mem"
import "core:os"
import "core:strings"
import "core:testing"
import "exp:ast"
import "exp:base"
import "exp:core_ir"
import "exp:lexer"
import "exp:parser"

@(private = "file")
Sema_Test_Env :: struct {
	backing:        mem.Allocator,
	comp_count:     base.Counting_Allocator,
	comp_alloc:     mem.Allocator,
	scratch_arena:  base.Virtual_Arena,
	scratch_alloc:  mem.Allocator,
	ast_mod:        ast.Ast_Module,
	local_interner: lexer.Local_Interner,
	str_buf:        base.Byte_Builder,
	interner:       base.String_Interner,
	diags:          base.Diag_List,
	counters:       base.Work_Counters,
	sema_ctx:       Sema,
	core_builder:   core_ir.Core_Builder,
	has_sema:       bool,
	has_builder:    bool,
}

@(private = "file")
env_init :: proc(
	e: ^Sema_Test_Env,
	src: string,
	shared_interner: ^base.String_Interner = nil,
) -> bool {
	e^ = Sema_Test_Env{backing = runtime.default_allocator()}
	base.counting_allocator_init(&e.comp_count, e.backing, false)
	e.comp_alloc = base.counting_allocator(&e.comp_count)
	if base.virtual_arena_init(&e.scratch_arena, 16 * 1024 * 1024) != nil {
		return false
	}
	e.scratch_alloc = base.virtual_arena_allocator(&e.scratch_arena)
	if ast.ast_module_init(&e.ast_mod, u32(len(src)), false, true) != nil {
		base.virtual_arena_destroy(&e.scratch_arena)
		return false
	}
	lexer.local_interner_init(&e.local_interner, e.comp_alloc)
	base.builder_init(&e.str_buf, e.comp_alloc)
	if shared_interner == nil {
		base.interner_init(&e.interner, e.comp_alloc)
	}
	base.diag_list_init(&e.diags, e.comp_alloc)
	return true
}

@(private = "file")
env_destroy :: proc(
	t: ^testing.T,
	e: ^Sema_Test_Env,
	check_zero_leaks := true,
	owns_interner := true,
) {
	if e.has_builder {
		core_ir.builder_destroy(&e.core_builder)
	}
	if e.has_sema {
		sema_destroy(&e.sema_ctx)
	}
	base.diag_list_destroy(&e.diags)
	if owns_interner {
		base.interner_destroy(&e.interner)
	}
	base.builder_destroy(&e.str_buf)
	lexer.local_interner_destroy(&e.local_interner)
	ast.ast_module_destroy(&e.ast_mod)
	base.virtual_arena_destroy(&e.scratch_arena)
	if check_zero_leaks {
		testing.expect_value(t, e.comp_count.live_bytes, u64(0))
	}
}

@(private = "file")
run_check_and_lower :: proc(
	e: ^Sema_Test_Env,
	src: string,
	mod_id: base.Module_Id = base.Module_Id(1),
	mod_name: string = "test",
	imports: []Imported_Module = nil,
	shared_interner: ^base.String_Interner = nil,
	do_lower := true,
) -> (bool, bool, core_ir.Core_Module, core_ir.Verify_Result) {
	trap: base.Trap_Allocator
	old_alloc := context.allocator
	context.allocator = base.trap_allocator(&trap)
	defer context.allocator = old_alloc

	parse_ok := parser.parse_module(
		src, &e.ast_mod, &e.local_interner, &e.str_buf, &e.diags, &e.counters, e.scratch_alloc, false,
	)
	if !parse_ok {
		return false, false, {}, {}
	}
	intr := shared_interner if shared_interner != nil else &e.interner
	if !sema_init(
		&e.sema_ctx, &e.ast_mod, src, &e.local_interner, intr, &e.diags, &e.counters,
		e.comp_alloc, e.scratch_alloc, mod_id, mod_name, imports,
	) {
		return true, false, {}, {}
	}
	e.has_sema = true
	check_ok := check_module(&e.sema_ctx)
	if !check_ok || !do_lower {
		return true, check_ok, {}, {}
	}
	_ = core_ir.builder_init(
		&e.core_builder, e.comp_alloc, intr, mod_id, e.sema_ctx.module_name, &e.counters,
	)
	e.has_builder = true
	base.virtual_arena_reset(&e.scratch_arena)
	mod, vres, _ := lower_to_core_ir(&e.sema_ctx, &e.core_builder, e.scratch_alloc)
	return true, check_ok, mod, vres
}

@(private = "file")
has_diag_code :: proc(diags: ^base.Diag_List, code: base.Diag_Code) -> bool {
	for d in base.get_diagnostics(diags) {
		if d.code == code {
			return true
		}
	}
	return false
}

@(private = "file")
expect_error_code :: proc(t: ^testing.T, src: string, code: base.Diag_Code, label: string) {
	e: Sema_Test_Env
	testing.expect(t, env_init(&e, src))
	defer env_destroy(t, &e)
	_, check_ok, _, _ := run_check_and_lower(&e, src, base.Module_Id(1), label, nil, nil, false)
	testing.expectf(t, !check_ok, "%s: expected failure with %v", label, code)
	testing.expectf(t, has_diag_code(&e.diags, code), "%s: missing expected %v", label, code)
}

@(private = "file")
expect_ok_and_verified :: proc(t: ^testing.T, src: string, label: string) {
	e: Sema_Test_Env
	testing.expect(t, env_init(&e, src))
	defer env_destroy(t, &e)
	p_ok, c_ok, _, vres := run_check_and_lower(&e, src, base.Module_Id(1), label)
	testing.expectf(t, p_ok, "%s: parse failed", label)
	testing.expectf(t, c_ok, "%s: sema failed", label)
	testing.expectf(t, vres.ok, "%s: core_ir verify failed: %v", label, vres.reason)
}

@(test)
test_hm_generalization_and_int_lit_poly :: proc(t: ^testing.T) {
	src := `fn id(x) x end
fn addF(x: Float) -> Float
    x + 1
end
fn main()
    a = id(42)
    b = id("hi")
    c = addF(2.5)
    assertEq(a, 42)
    assertEq(b, "hi")
    assert(c > 3.0)
end
`
	expect_ok_and_verified(t, src, "hm_poly")
	expect_error_code(t, "fn selfApply(f) f(f) end\n", .E0039_Occurs_Check_Failed, "occurs")
	expect_error_code(t, "fn bad() -> Int \"str\" end\n", .E0038_Type_Mismatch, "mismatch")
}

@(test)
test_rows_defaults_distinct_and_nominal :: proc(t: ^testing.T) {
	src := `type UserId = distinct Int
struct Point
    x: Float
    y: Float
end
type Settings = {
    theme: String = "light"
    retries: Int = 3
    tag: Option<String>
}
fn getX(r) r.x end
fn desc(url: String, opts: Settings) -> String
    "{url}:{opts.theme}:{opts.retries}"
end
fn main()
    id = UserId(5)
    assertEq(id.value(), 5)
    p = Point(x: 1.0, y: 2.0)
    p.x = 9.0
    p2 = { ...p, y: 4.0 }
    assert(p2.x == 9.0)
    r1 = { b: 2, a: 1 }
    r2 = { a: 1, b: 2 }
    assertEq(r1, r2)
    s = Settings(theme: "dark")
    assertEq(s.retries, 3)
    assertEq(desc("u"), "u:light:3")
    assertEq(getX({ x: 7, y: 8 }), 7)
end
`
	expect_ok_and_verified(t, src, "rows_defaults_distinct")
	expect_error_code(
		t, "type UserId = distinct Int\nfn f(id: UserId) id + 1 end\n",
		.E0038_Type_Mismatch, "distinct_no_coerce",
	)
}

@(test)
test_abilities_maranget_escape_and_attrs :: proc(t: ^testing.T) {
	src := `trait Printable
    fn format(self) -> String
end
struct Metric
    v: Int
end
fn Metric.format(m: Metric) -> String "{m.v}" end
fn renderAll(xs) xs.map(x => x.format()).join(",") end

#tail
fn sumDown(n: Int, acc: Int) -> Int
    if n <= 0 then acc else sumDown(n - 1, acc + n) end
end

#inline_blocks
fn doubled(xs: List<Int>) -> List<Int>
    xs.map(x => x * 2)
end

fn main()
    assertEq(renderAll([Metric(v: 1)]), "1")
    assertEq(sumDown(5, 0), 15)
    assertEq(doubled([1, 2]), [2, 4])
end
`
	expect_ok_and_verified(t, src, "abilities_attrs")
	expect_error_code(
		t, "#tail\nfn bad(n: Int) -> Int\n    if n == 0 then 1 else n * bad(n - 1) end\nend\n",
		.E0059_Tail_Call_Proof_Failed, "tail_fail",
	)
	expect_error_code(
		t, "#inline_blocks\nfn bad(xs: List<Int>, f: (Int) -> Int)\n    xs.map(f)\nend\n",
		.E0060_Inline_Blocks_Proof_Failed, "inline_fail",
	)
	maranget_src := `enum C
    R
    G
    B
end
fn f(c: C)
    match c with
        R then 1
        G then 2
    end
end
`
	expect_error_code(t, maranget_src, .E0043_Non_Exhaustive_Match, "maranget")
}

@(private = "file")
verify_sig_roundtrip :: proc(t: ^testing.T, s: ^Sema, fn_id: Fn_Def_Id) {
	backing := runtime.default_allocator()
	sb: base.Byte_Builder
	base.builder_init(&sb, backing)
	defer base.builder_destroy(&sb)
	testing.expect(t, format_fn_signature(s, fn_id, &sb))
	sig_txt := base.get_builder_string(&sb)
	mod: ast.Ast_Module
	init_err := ast.ast_module_init(&mod, u32(len(sig_txt)), false, true)
	testing.expect_value(t, init_err, mem.Allocator_Error.None)
	defer ast.ast_module_destroy(&mod)
	it: lexer.Local_Interner
	lexer.local_interner_init(&it, backing)
	defer lexer.local_interner_destroy(&it)
	psb: base.Byte_Builder
	base.builder_init(&psb, backing)
	defer base.builder_destroy(&psb)
	dl: base.Diag_List
	base.diag_list_init(&dl, backing)
	defer base.diag_list_destroy(&dl)
	ct: base.Work_Counters
	sig_node, ok := parser.parse_signature(sig_txt, &mod, &it, &psb, &dl, &ct, backing)
	testing.expectf(t, ok && sig_node != base.INVALID_NODE, "sig round-trip failed: %s", sig_txt)
}

@(test)
test_sig_roundtrip_and_early_cutoff :: proc(t: ^testing.T) {
	v1 := `trait Printable
    fn format(self) -> String
end
export fn add(a: Int, b: Int) -> Int
    a + b
end
export fn renderAll(xs)
    xs.map(x => x.format()).join(", ")
end
`
	v2_body_edit := `trait Printable
    fn format(self) -> String
end
export fn add(a: Int, b: Int) -> Int
    tmp = a + b
    tmp
end
export fn renderAll(xs)
    xs.map(x => x.format()).join(" | ")
end
`
	v3_sig_edit := `trait Printable
    fn format(self) -> String
end
export fn add(a: Float, b: Float) -> Float
    a + b
end
export fn renderAll(xs)
    xs.map(x => x.format()).join(", ")
end
`
	e1, e2, e3: Sema_Test_Env
	testing.expect(t, env_init(&e1, v1))
	testing.expect(t, env_init(&e2, v2_body_edit))
	testing.expect(t, env_init(&e3, v3_sig_edit))
	defer env_destroy(t, &e1)
	defer env_destroy(t, &e2)
	defer env_destroy(t, &e3)
	_, ok1, _, _ := run_check_and_lower(&e1, v1, base.Module_Id(1), "m")
	_, ok2, _, _ := run_check_and_lower(&e2, v2_body_edit, base.Module_Id(1), "m")
	_, ok3, _, _ := run_check_and_lower(&e3, v3_sig_edit, base.Module_Id(1), "m")
	testing.expect(t, ok1 && ok2 && ok3)
	testing.expect_value(t, e1.sema_ctx.module_sig_hash, e2.sema_ctx.module_sig_hash)
	testing.expect(t, e1.sema_ctx.module_sig_hash != e3.sema_ctx.module_sig_hash)
	for i := u32(1); i < e1.sema_ctx.fn_defs.count; i += 1 {
		fd := e1.sema_ctx.fn_defs.items[i]
		if !fd.is_synth_default && !fd.is_synth_hdl_ctor {
			verify_sig_roundtrip(t, &e1.sema_ctx, Fn_Def_Id(i))
		}
	}
}

@(test)
test_core_ir_flags_uip_inlined_tail_and_exports :: proc(t: ^testing.T) {
	src := `export type Id = distinct Int
export fn mutateLocal() -> Int
    u = { age: 36, name: "Ada" }
    u.age = 37
    xs = [1, 2, 3]
    xs[0] = 10
    ys = xs.map(x => x * 2)
    u.age + ys[0]
end
#tail
export fn loopDown(n: Int, acc: Int) -> Int
    if n <= 0 then acc else loopDown(n - 1, acc + n) end
end
`
	e: Sema_Test_Env
	testing.expect(t, env_init(&e, src))
	defer env_destroy(t, &e)
	p_ok, c_ok, mod, vres := run_check_and_lower(&e, src, base.Module_Id(1), "flags_mod")
	testing.expect(t, p_ok && c_ok && vres.ok)
	found_uip_rec, found_uip_list := false, false
	found_inlined, found_tail, found_clos := false, false, false
	for i := 1; i < len(mod.ops); i += 1 {
		op := mod.ops[i]
		fl := mod.flags[i]
		if op == .Record_Update && .Unique_In_Place in fl {
			found_uip_rec = true
		}
		if op == .List_Set && .Unique_In_Place in fl {
			found_uip_list = true
		}
		if op == .Loop_For_Each && .Is_Inlined_Block in fl {
			found_inlined = true
		}
		if op == .Call_Direct && .Is_Tail_Call in fl {
			found_tail = true
		}
		if op == .Closure_New {
			found_clos = true
		}
	}
	testing.expect(t, found_uip_rec)
	testing.expect(t, found_uip_list)
	testing.expect(t, found_inlined)
	testing.expect(t, found_tail)
	testing.expect(t, !found_clos)
	testing.expect(t, len(mod.exports) == 3)
}

@(private = "file")
parse_expected_diag_code :: proc(src: string) -> (base.Diag_Code, bool) {
	lines := src
	for line in strings.split_lines_iterator(&lines) {
		trimmed := strings.trim_space(line)
		prefix := "-- expect-error:"
		if strings.has_prefix(trimmed, prefix) {
			code_str := strings.trim_space(trimmed[len(prefix):])
			for code in base.Diag_Code {
				if base.get_diag_code_string(code) == code_str {
					return code, true
				}
			}
		}
	}
	return .E0001_Invalid_Character, false
}

@(private = "file")
read_conformance_file :: proc(t: ^testing.T, rel_path: string, alloc: mem.Allocator) -> string {
	parts := [6]string{#directory, "..", "..", "tests", "conformance", rel_path}
	joined, j_err := os.join_path(parts[:], alloc)
	testing.expectf(t, j_err == nil, "failed to join %s", rel_path)
	if j_err != nil {
		return ""
	}
	defer delete(joined, alloc)
	cleaned, c_err := os.clean_path(joined, alloc)
	defer if c_err == nil {
		delete(cleaned, alloc)
	}
	full_path := cleaned if c_err == nil else joined
	bytes, err := os.read_entire_file(full_path, alloc)
	testing.expectf(t, err == nil, "failed to read %s", rel_path)
	return string(bytes)
}

@(private = "file")
check_conformance_positive_list :: proc(
	t: ^testing.T,
	files: []string,
	imports: []Imported_Module,
	shared_intr: ^base.String_Interner,
	io_alloc: mem.Allocator,
) {
	for rel in files {
		src := read_conformance_file(t, rel, io_alloc)
		defer delete(src, io_alloc)
		e: Sema_Test_Env
		testing.expect(t, env_init(&e, src, shared_intr))
		p_ok, c_ok, _, vres := run_check_and_lower(
			&e, src, base.Module_Id(10), rel, imports, shared_intr, true,
		)
		if !p_ok || !c_ok || !vres.ok {
			for dg in base.get_diagnostics(&e.diags) {
				testing.expectf(
					t, false, "%s diag %s: %s (span %d..%d)", rel,
					base.get_diag_code_string(dg.code), dg.message, dg.span.start_bytes, dg.span.end_bytes,
				)
			}
			testing.expectf(
				t, p_ok && c_ok && vres.ok, "%s failed: parse=%v sema=%v verify=%v (%v)",
				rel, p_ok, c_ok, vres.ok, vres.reason,
			)
		} else {
			for i := u32(1); i < e.sema_ctx.fn_defs.count; i += 1 {
				fd := e.sema_ctx.fn_defs.items[i]
				if !fd.is_imported && fd.is_exported && !fd.is_synth_default && !fd.is_synth_hdl_ctor {
					verify_sig_roundtrip(t, &e.sema_ctx, fd.id)
				}
			}
		}
		env_destroy(t, &e, true, false)
	}
}

@(private = "file")
check_conformance_negative_list :: proc(
	t: ^testing.T,
	files: []string,
	imports: []Imported_Module,
	shared_intr: ^base.String_Interner,
	io_alloc: mem.Allocator,
) {
	for rel in files {
		src := read_conformance_file(t, rel, io_alloc)
		defer delete(src, io_alloc)
		expected_code, has_exp := parse_expected_diag_code(src)
		testing.expectf(t, has_exp, "%s missing -- expect-error header", rel)
		e: Sema_Test_Env
		testing.expect(t, env_init(&e, src, shared_intr))
		p_ok, c_ok, _, _ := run_check_and_lower(
			&e, src, base.Module_Id(20), rel, imports, shared_intr, false,
		)
		testing.expectf(t, !(p_ok && c_ok), "%s unexpectedly passed", rel)
		if !has_diag_code(&e.diags, expected_code) {
			exp_s := base.get_diag_code_string(expected_code)
			for dg in base.get_diagnostics(&e.diags) {
				testing.expectf(
					t, false, "%s got diag %s (%s) instead of %s",
					rel, base.get_diag_code_string(dg.code), dg.message, exp_s,
				)
			}
			testing.expectf(t, false, "%s missing expected diag %s", rel, exp_s)
		}
		env_destroy(t, &e, true, false)
	}
}

@(private = "file", rodata)
POS_CONFORMANCE_FILES := [?]string{
	"p1_core_ir_verifier.exp", "p1_ctrl_combinator_inlining.exp",
	"p1_ctrl_if_expressions.exp", "p1_ctrl_loops_native.exp", "p1_ctrl_match_maranget.exp",
	"p1_fn_declarations_generalization.exp", "p1_fn_escape_modes.exp",
	"p1_fn_lambdas_do_blocks.exp", "p1_fn_method_resolution.exp",
	"p1_fn_proper_tail_calls.exp", "p1_fn_use_desugaring.exp", "p1_js_int64_semantics.exp",
	"p1_js_monomorphic_shapes.exp", "p1_js_sourcemaps_dts.exp",
	"p1_js_tier0_zero_runtime.exp", "p1_lex_attributes.exp", "p1_lex_comments_shebang.exp",
	"p1_lex_identifiers_case.exp", "p1_lex_int_float_literals.exp", "p1_lex_keywords.exp",
	"p1_lex_newline_rule.exp", "p1_lex_operators_precedence.exp", "p1_lex_shebang.exp",
	"p1_lex_strings_interpolation.exp", "p1_mod_import_export.exp",
	"p1_oracle_t0_differential.exp", "p1_parse_full_grammar.exp", "p1_type_abilities.exp",
	"p1_type_distinct.exp", "p1_type_named_records_defaults.exp",
	"p1_type_primitives_int_float.exp", "p1_type_records_row_poly.exp",
	"p1_type_row_mapping.exp", "p1_type_tuples_collections.exp",
	"p1_type_variants_nominal_records.exp", "p1_val_bindings_assign.exp",
	"p1_val_mutable_value_semantics.exp", "p1_val_pattern_bindings_refinement.exp",
	"defects/p1_defect_assert_eq_fail.exp", "defects/p1_defect_assert_fail.exp",
	"defects/p1_defect_int_add_overflow.exp", "defects/p1_defect_int_div_min_neg1.exp",
	"defects/p1_defect_int_div_zero.exp", "defects/p1_defect_int_mul_overflow.exp",
	"defects/p1_defect_int_neg_overflow.exp", "defects/p1_defect_int_rem_zero.exp",
	"defects/p1_defect_int_sub_overflow.exp", "defects/p1_defect_list_neg_index.exp",
	"defects/p1_defect_list_oob.exp", "defects/p1_defect_map_missing_key.exp",
	"defects/p1_defect_panic.exp",
}

@(private = "file", rodata)
NEG_CONFORMANCE_FILES := [?]string{
	"neg/p1_neg_ability_missing.exp", "neg/p1_neg_ability_orphan.exp",
	"neg/p1_neg_ability_overlap.exp", "neg/p1_neg_ambiguous_ctor.exp",
	"neg/p1_neg_break_outside_loop.exp", "neg/p1_neg_chained_comparison.exp",
	"neg/p1_neg_continue_across_do.exp", "neg/p1_neg_distinct_no_coerce.exp",
	"neg/p1_neg_escape_mut_local.exp", "neg/p1_neg_float_leading_dot.exp",
	"neg/p1_neg_float_trailing_dot.exp", "neg/p1_neg_if_branch_mismatch.exp",
	"neg/p1_neg_import_invalid.exp", "neg/p1_neg_inline_blocks_failed.exp",
	"neg/p1_neg_int_overflow_literal.exp", "neg/p1_neg_invalid_format_spec.exp",
	"neg/p1_neg_keyword_as_var.exp", "neg/p1_neg_keyword_shorthand_pat.exp",
	"neg/p1_neg_method_unresolved.exp", "neg/p1_neg_missing_record_field.exp",
	"neg/p1_neg_named_record_missing_req.exp", "neg/p1_neg_newline_call_split.exp",
	"neg/p1_neg_non_exhaustive_match.exp", "neg/p1_neg_occurs_check.exp",
	"neg/p1_neg_or_pattern_binders.exp", "neg/p1_neg_reassign_toplevel.exp",
	"neg/p1_neg_refutable_assign.exp", "neg/p1_neg_return_in_do.exp",
	"neg/p1_neg_return_in_lambda.exp", "neg/p1_neg_row_map_non_record.exp",
	"neg/p1_neg_shadowing.exp", "neg/p1_neg_syntax_missing_end.exp",
	"neg/p1_neg_tail_attr_failed.exp", "neg/p1_neg_tuple_index_oob.exp",
	"neg/p1_neg_type_mismatch.exp", "neg/p1_neg_unused_var.exp",
	"neg/p1_neg_upper_local_var.exp",
}

@(test)
test_conformance_phase1_all_90_files :: proc(t: ^testing.T) {
	io_alloc := runtime.default_allocator()
	shared_intr: base.String_Interner
	base.interner_init(&shared_intr, io_alloc)
	defer base.interner_destroy(&shared_intr)

	colors_src := read_conformance_file(t, "lib/colors.exp", io_alloc)
	defer delete(colors_src, io_alloc)
	geom_src := read_conformance_file(t, "lib/geometry.exp", io_alloc)
	defer delete(geom_src, io_alloc)

	e_colors, e_geom: Sema_Test_Env
	testing.expect(t, env_init(&e_colors, colors_src, &shared_intr))
	defer env_destroy(t, &e_colors, true, false)
	testing.expect(t, env_init(&e_geom, geom_src, &shared_intr))
	defer env_destroy(t, &e_geom, true, false)

	p0, c0, _, v0 := run_check_and_lower(
		&e_colors, colors_src, base.Module_Id(2), "lib/colors", nil, &shared_intr, true,
	)
	testing.expectf(t, p0 && c0 && v0.ok, "lib/colors failed: %v %v %v", p0, c0, v0.reason)
	p1, c1, _, v1 := run_check_and_lower(
		&e_geom, geom_src, base.Module_Id(3), "lib/geometry", nil, &shared_intr, true,
	)
	testing.expectf(t, p1 && c1 && v1.ok, "lib/geometry failed: %v %v %v", p1, c1, v1.reason)

	imports := [?]Imported_Module{
		{path = "lib/colors", module_id = base.Module_Id(2), sema_ctx = &e_colors.sema_ctx},
		{path = "lib/geometry", module_id = base.Module_Id(3), sema_ctx = &e_geom.sema_ctx},
	}
	pos := POS_CONFORMANCE_FILES
	neg := NEG_CONFORMANCE_FILES
	check_conformance_positive_list(t, pos[:], imports[:], &shared_intr, io_alloc)
	check_conformance_negative_list(t, neg[:], imports[:], &shared_intr, io_alloc)
}

@(test)
test_lowering_fmt_spec_and_sorted_records :: proc(t: ^testing.T) {
	src := `export type Opts = {
    timeoutMs: Int = 5000
    retries: Int = 2
    bearerToken: Option<String>
}
export fn main()
    p = 19.5
    n = 255
    s = "hi"
    _ = "{p:.2}|{n:08x}|{s:>10}|{s:<6}|{n:?}"
    o1: Opts = { retries: 3 }
    o2 = Opts(timeoutMs: 100)
    assertEq(o1.timeoutMs, 5000)
    assertEq(o2.retries, 2)
end
`
	e: Sema_Test_Env
	testing.expect(t, env_init(&e, src))
	defer env_destroy(t, &e)
	p_ok, c_ok, mod, vres := run_check_and_lower(&e, src, base.Module_Id(1), "fmt_rec")
	testing.expect(t, p_ok && c_ok && vres.ok)
	specs_seen: [5]bool
	rec_checked := false
	for i := 1; i < len(mod.ops); i += 1 {
		if mod.ops[i] == .String_Format {
			sp := base.get_interned_string(mod.interner, base.Str_Id(mod.data[i].b))
			if sp == ".2" {
				specs_seen[0] = true
			} else if sp == "08x" {
				specs_seen[1] = true
			} else if sp == ">10" {
				specs_seen[2] = true
			} else if sp == "<6" {
				specs_seen[3] = true
			} else if sp == "?" {
				specs_seen[4] = true
			}
		}
		if mod.ops[i] == .Record_New {
			td := mod.types_table[u32(mod.types[i])]
			testing.expect_value(t, td.fields_len, u16(3))
			f0 := base.get_interned_string(mod.interner, mod.fields_table[td.fields_start + 0].name)
			f1 := base.get_interned_string(mod.interner, mod.fields_table[td.fields_start + 1].name)
			f2 := base.get_interned_string(mod.interner, mod.fields_table[td.fields_start + 2].name)
			testing.expect_value(t, f0, "bearerToken")
			testing.expect_value(t, f1, "retries")
			testing.expect_value(t, f2, "timeoutMs")
			v0 := mod.ops[mod.extra[mod.data[i].a + 0]]
			testing.expect_value(t, v0, core_ir.Core_Op.Option_None)
			rec_checked = true
		}
	}
	for seen in specs_seen {
		testing.expect(t, seen)
	}
	testing.expect(t, rec_checked)
}

@(test)
test_lowering_dict_passing_list_rest_abs_safe_get :: proc(t: ^testing.T) {
	src := `export trait Showable
    fn render(self) -> String
end
export struct Box
    v: Int
end
fn Box.render(self: Box) -> String "{self.v}" end
export fn inner<a>(x: a) -> String where a: Showable
    x.render()
end
export fn outer<a>(x: a) -> String where a: Showable
    inner(x)
end
export fn headTail(xs: List<Int>) -> Int
    match xs with
        [] then 0
        [h, ...rest] then h + rest.len()
    end
end
export fn main()
    _ = outer(Box(v: 7))
    _ = headTail([1, 2, 3])
    _ = (-5).abs()
    _ = (-2.5).abs()
    xs = [10, 20]
    _ = xs.get(9)
    _ = match Some(1) with Some(1 | 2) then 1 _ then 0 end
end
`
	e: Sema_Test_Env
	testing.expect(t, env_init(&e, src))
	defer env_destroy(t, &e)
	p_ok, c_ok, mod, vres := run_check_and_lower(&e, src, base.Module_Id(1), "dict_rest_abs")
	testing.expect(t, p_ok && c_ok && vres.ok)
	has_pop_dict, has_dict_call, has_slice_bind := false, false, false
	has_abs_neg, has_safe_get, has_elided_unw := false, false, false
	for i := 1; i < len(mod.ops); i += 1 {
		op := mod.ops[i]
		d := mod.data[i]
		if op == .Dict_Make && d.b == 1 {
			has_pop_dict = true
		}
		if op == .Dict_Call && mod.ops[mod.extra[d.a]] == .Local_Get {
			has_dict_call = true
		}
		if op == .Let_Bind && mod.ops[d.b] == .List_Slice {
			has_slice_bind = true
		}
		if op == .Unary_Op && core_ir.Core_Unary_Op(d.a) == .Neg_Int {
			has_abs_neg = true
		}
		if op == .List_Get && .Is_Elided_Check in mod.flags[i] {
			has_safe_get = true
		}
		if op == .Option_Unwrap && .Is_Elided_Check in mod.flags[i] {
			has_elided_unw = true
		}
	}
	testing.expect(t, has_pop_dict && has_dict_call && has_slice_bind)
	testing.expect(t, has_abs_neg && has_safe_get && has_elided_unw)
}

@(test)
test_many_locals_inline_with_resume_verifies :: proc(t: ^testing.T) {
	src := `export effect Ask
    ask(n: Int) -> Int
end
export fn compute(base: Int) -> Int
    a01 = base + 1
    a02 = a01 + 1
    a03 = a02 + 1
    a04 = a03 + 1
    a05 = a04 + 1
    a06 = a05 + 1
    a07 = a06 + 1
    a08 = a07 + 1
    a09 = a08 + 1
    a10 = a09 + 1
    a11 = a10 + 1
    a12 = a11 + 1
    a13 = a12 + 1
    a14 = a13 + 1
    a15 = a14 + 1
    a16 = a15 + 1
    a17 = a16 + 1
    a18 = a17 + 1
    a19 = a18 + 1
    a20 = a19 + 1
    a21 = a20 + 1
    a22 = a21 + 1
    a23 = a22 + 1
    a24 = a23 + 1
    a25 = a24 + 1
    a26 = a25 + 1
    a27 = a26 + 1
    a28 = a27 + 1
    a29 = a28 + 1
    a30 = a29 + 1
    a31 = a30 + 1
    a32 = a31 + 1
    handle
        Ask.ask(a32)
    with
        Ask.ask(n) with resume =>
            s1 = a01 + a02 + a03 + a04 + a05 + a06 + a07 + a08 + a09 + a10
            s2 = a11 + a12 + a13 + a14 + a15 + a16 + a17 + a18 + a19 + a20
            s3 = a21 + a22 + a23 + a24 + a25 + a26 + a27 + a28 + a29 + a30
            resume(n + s1 + s2 + s3 + a31 + a32)
    end
end
`
	e: Sema_Test_Env
	testing.expect(t, env_init(&e, src))
	defer env_destroy(t, &e)
	p_ok, c_ok, _, vres := run_check_and_lower(&e, src, base.Module_Id(1), "many_locals_resume")
	testing.expect(t, p_ok && c_ok && vres.ok)
}

@(test)
test_macro_decl_registration_and_runtime_call_rejection :: proc(t: ^testing.T) {
	decl_src := `
#macro(
    package: "./macros/ui",
    entry: "ui_component",
    kind: "attribute",
    targets: ["fn"],
    phases: ["syntax", "semantic", "specialize"],
)
export fn component(shadow: Bool)
end

#macro(kind: "inert", targets: ["effect_op"])
export fn reactive()
end

export fn helper(x: Int) -> Int
    x + 1
end
`
	e: Sema_Test_Env
	testing.expect(t, env_init(&e, decl_src))
	defer env_destroy(t, &e)
	p_ok, c_ok, core_mod, vres := run_check_and_lower(&e, decl_src, base.Module_Id(1), "macro_mod")
	testing.expect(t, p_ok && c_ok && vres.ok)
	testing.expect_value(t, e.sema_ctx.macro_defs.count, u32(3))
	testing.expect_value(t, e.sema_ctx.macro_defs.items[1].kind, Macro_Kind.Attribute)
	testing.expect(t, .Semantic_Transform in e.sema_ctx.macro_defs.items[1].phases)
	testing.expect(t, .Specialize in e.sema_ctx.macro_defs.items[1].phases)
	testing.expect_value(t, e.sema_ctx.macro_defs.items[2].kind, Macro_Kind.Inert)
	testing.expect_value(t, len(core_mod.funcs), 2)

	bad_call := `
#macro(package: "./m", entry: "x", kind: "attribute")
export fn myMacro(flag: Bool)
end
fn main()
    _ = myMacro(true)
end
`
	expect_error_code(t, bad_call, .E0070_Macro_Called_As_Value, "macro_runtime_call")

	bad_body := `
#macro(package: "./m", entry: "x", kind: "attribute")
export fn badMacro() -> Int
    42
end
`
	expect_error_code(t, bad_body, .E0019_Invalid_Attribute, "macro_nonempty_body")
}

@(test)
test_record_calls_generic_named_record_and_field_escape :: proc(t: ^testing.T) {
	good := `
struct Point
    x: Int
    y: Int
end

type BoxProps<c> = {
    label: String = ""
    children: () -> c
}

fn renderBox<c>(props: BoxProps<c>) -> c
    props.children()
end

type TxOpts = {
    timeout: Int = 5000
    setup: () -> ()
    onDone: () -> ()
}

fn runTx(opts: TxOpts) -> () -> ()
    opts.setup()
    opts.onDone
end

fn main() -> Int
    p = Point { x: 10, y: 20 }
    Point { x, y } = p
    count = 0
    saved = runTx {
        setup: do
            count = count + x
            count = count + y
        end,
        onDone: => (),
    }
    saved()
    renderBox {
        label: "sum",
        children: do
            count + 12
        end,
    }
end
`
	e: Sema_Test_Env
	testing.expect(t, env_init(&e, good))
	defer env_destroy(t, &e)
	p_ok, c_ok, _, vres := run_check_and_lower(&e, good, base.Module_Id(1), "rec_call_ok")
	testing.expect(t, p_ok && c_ok && vres.ok)
}

@(test)
test_record_field_escape_rejection :: proc(t: ^testing.T) {
	bad_outer_write := `
type BtnProps = {
    label: String
    onClick: () -> ()
}
fn registerBtn(props: BtnProps) -> Ref<() -> ()>
    Ref.new(props.onClick)
end
fn main()
    count = 0
    _ = registerBtn {
        label: "Inc",
        onClick: do
            count = count + 1
        end,
    }
end
`
	expect_error_code(t, bad_outer_write, .E0048_Closure_Assigns_Outer_Local, "rec_esc_outer_write")

	bad_scoped_cap := `
type BtnProps = {
    onClick: () -> ()
}
fn registerBtn(props: BtnProps) -> Ref<() -> ()>
    Ref.new(props.onClick)
end
fn main() -> Int
    escape do |exit|
        _ = registerBtn {
            onClick: do
                exit(1)
            end,
        }
        0
    end
end
`
	expect_error_code(t, bad_scoped_cap, .E0047_Escaped_Scoped_Capability, "rec_esc_scoped_cap")
}

@(test)
test_transitive_effect_import_order_independence :: proc(t: ^testing.T) {
	io_alloc := runtime.default_allocator()
	intr: base.String_Interner
	base.interner_init(&intr, io_alloc)
	defer base.interner_destroy(&intr)

	plat_src := "export effect Clock\n    now() -> Int\nend\n"
	cf_src := "import p = \"./platform\"\n" +
		"export handler WorkerdClock: Clock\n" +
		"    fn now()\n        42\n    end\n" +
		"end\n" +
		"export fn workerdClock() -> Handler<Clock>\n" +
		"    WorkerdClock\n" +
		"end\n"
	app_cf_first := "import cf = \"./workerd\"\n" +
		"import p = \"./platform\"\n" +
		"export fn run() -> Int\n" +
		"    use handle cf.workerdClock()\n" +
		"    Clock.now()\n" +
		"end\n"
	app_plat_first := "import p = \"./platform\"\n" +
		"import cf = \"./workerd\"\n" +
		"export fn run() -> Int\n" +
		"    use handle cf.workerdClock()\n" +
		"    Clock.now()\n" +
		"end\n"

	e_plat, e_cf, e_a, e_b: Sema_Test_Env
	testing.expect(t, env_init(&e_plat, plat_src, &intr))
	defer env_destroy(t, &e_plat, true, false)
	p0, c0, _, v0 := run_check_and_lower(
		&e_plat, plat_src, base.Module_Id(2), "platform", nil, &intr, true,
	)
	testing.expect(t, p0 && c0 && v0.ok)

	imp_p := [?]Imported_Module{
		{path = "./platform", module_id = base.Module_Id(2), sema_ctx = &e_plat.sema_ctx},
	}
	testing.expect(t, env_init(&e_cf, cf_src, &intr))
	defer env_destroy(t, &e_cf, true, false)
	p1, c1, _, v1 := run_check_and_lower(
		&e_cf, cf_src, base.Module_Id(3), "workerd", imp_p[:], &intr, true,
	)
	testing.expect(t, p1 && c1 && v1.ok)

	imp_both := [?]Imported_Module{
		{path = "./workerd", module_id = base.Module_Id(3), sema_ctx = &e_cf.sema_ctx},
		{path = "./platform", module_id = base.Module_Id(2), sema_ctx = &e_plat.sema_ctx},
	}
	testing.expect(t, env_init(&e_a, app_cf_first, &intr))
	defer env_destroy(t, &e_a, true, false)
	pa, ca, _, va := run_check_and_lower(
		&e_a, app_cf_first, base.Module_Id(4), "app_a", imp_both[:], &intr, true,
	)
	testing.expect(t, pa && ca && va.ok)

	testing.expect(t, env_init(&e_b, app_plat_first, &intr))
	defer env_destroy(t, &e_b, true, false)
	pb, cb, _, vb := run_check_and_lower(
		&e_b, app_plat_first, base.Module_Id(5), "app_b", imp_both[:], &intr, true,
	)
	testing.expect(t, pb && cb && vb.ok)
}

@(test)
test_qualified_lookup_deduplicated_opaque_extern :: proc(t: ^testing.T) {
	io_alloc := runtime.default_allocator()
	intr: base.String_Interner
	base.interner_init(&intr, io_alloc)
	defer base.interner_destroy(&intr)

	mod_a_src := "#extern(js, type: \"DurableObjectStub\")\n" +
		"export type SharedOpaque\n" +
		"#extern(js, method: \"ping\", raw: true)\n" +
		"export fn SharedOpaque.ping(self) -> String\nend\n"
	mod_b_src := "#extern(js, type: \"DurableObjectStub\")\n" +
		"export type SharedOpaque\n" +
		"export fn idB(x: SharedOpaque) -> SharedOpaque\n    x\nend\n"
	app_src := "import a = \"./mod_a\"\n" +
		"import b = \"./mod_b\"\n" +
		"export fn bridge(x: a.SharedOpaque) -> b.SharedOpaque\n" +
		"    _ = x.ping()\n" +
		"    b.idB(x)\n" +
		"end\n" +
		"export fn back(y: b.SharedOpaque) -> a.SharedOpaque\n" +
		"    y\n" +
		"end\n"

	ea, eb, eapp: Sema_Test_Env
	testing.expect(t, env_init(&ea, mod_a_src, &intr))
	defer env_destroy(t, &ea, true, false)
	pa, ca, _, va := run_check_and_lower(
		&ea, mod_a_src, base.Module_Id(2), "mod_a", nil, &intr, true,
	)
	testing.expect(t, pa && ca && va.ok)

	testing.expect(t, env_init(&eb, mod_b_src, &intr))
	defer env_destroy(t, &eb, true, false)
	pb, cb, _, vb := run_check_and_lower(
		&eb, mod_b_src, base.Module_Id(3), "mod_b", nil, &intr, true,
	)
	testing.expect(t, pb && cb && vb.ok)

	imps := [?]Imported_Module{
		{path = "./mod_a", module_id = base.Module_Id(2), sema_ctx = &ea.sema_ctx},
		{path = "./mod_b", module_id = base.Module_Id(3), sema_ctx = &eb.sema_ctx},
	}
	testing.expect(t, env_init(&eapp, app_src, &intr))
	defer env_destroy(t, &eapp, true, false)
	papp, capp, _, vapp := run_check_and_lower(
		&eapp, app_src, base.Module_Id(4), "app", imps[:], &intr, true,
	)
	testing.expect(t, papp && capp && vapp.ok)
	sym, _ := base.intern_string(&intr, "SharedOpaque")
	td_a, ok_a := find_imported_type(&eapp.sema_ctx, base.Module_Id(2), sym)
	td_b, ok_b := find_imported_type(&eapp.sema_ctx, base.Module_Id(3), sym)
	testing.expect(t, ok_a && ok_b && td_a == td_b)
}

@(test)
test_fix1_implicit_row_sharing :: proc(t: ^testing.T) {
	good := `
effect Ui
    emit(s: String) -> ()
end
effect Scope
    current() -> String
end
type ServeOpts = {
    handler: (Int) -> Int ! {Async | e}
}
export fn root(label: String, children: () -> () ! {Ui, Scope | e}) -> () ! {Ui | e}
    handle
        children()
    with
        Scope.current() => label
    end
end
export fn serve(opts: { handler: (Int) -> Int ! {Async | e} }) -> Int ! {Async | e}
    opts.handler(1)
end
export fn explicitRow<e>(f: () -> Int ! {Ui | e}) -> Int ! {Ui | e}
    f()
end
export fn explicitErr<e>(f: () -> Int ! {Fail<e>}) -> Int ! {Fail<e>}
    f()
end
export fn run() -> () ! {Ui}
    root("a", do
        Ui.emit(Scope.current())
    end)
end
`
	e: Sema_Test_Env
	testing.expect(t, env_init(&e, good))
	defer env_destroy(t, &e)
	p_ok, c_ok, _, vres := run_check_and_lower(&e, good, base.Module_Id(1), "fix1_ok")
	testing.expect(t, p_ok && c_ok && vres.ok)
}

@(test)
test_fix1_open_row_soundness_negatives :: proc(t: ^testing.T) {
	bad_leak := `
effect Ui
    emit(s: String) -> ()
end
export fn bad(children: () -> () ! {Ui | e}) -> () ! {Ui}
    children()
end
`
	expect_error_code(t, bad_leak, .E0046_Unhandled_Effect, "fix1_bad_leak")

	bad_extra := `
effect Ui
    emit(s: String) -> ()
end
effect Secret
    boom() -> ()
end
export fn bad(children: () -> () ! {Ui | e}) -> () ! {Ui | e}
    children()
    Secret.boom()
end
`
	expect_error_code(t, bad_extra, .E0046_Unhandled_Effect, "fix1_bad_extra")

	bad_mismatch := `
effect Ui
    emit(s: String) -> ()
end
export fn bad(a: () -> () ! {Ui | e1}, b: () -> () ! {Ui | e2}) -> () ! {Ui | e1}
    b()
end
`
	expect_error_code(t, bad_mismatch, .E0046_Unhandled_Effect, "fix1_bad_mismatch")

	bad_err_leak := `
export fn bad(f: () -> Int ! {Fail<e>}) -> Int
    f()
end
`
	expect_error_code(t, bad_err_leak, .E0046_Unhandled_Effect, "fix1_bad_err_leak")
}

@(test)
test_fix2_closure_residual_handler_capture :: proc(t: ^testing.T) {
	src := `
effect Sessions
    who(tok: String) -> String
end
effect ProjectRepo
    count() -> Int
end
effect Auth
    user() -> String
end
effect Projects
    total() -> Int
end
handler SessionAuth(tok: String): Auth
    fn user()
        Sessions.who(tok)
    end
end
handler LiveProjects: Projects
    fn total()
        ProjectRepo.count()
    end
end
fn runCb(f: () -> Int ! e) -> Int ! e
    f()
end
export fn handleReq(tok: String) -> Int ! {Sessions, ProjectRepo}
    runCb(do
        use handle SessionAuth(tok), LiveProjects
        _ = Auth.user()
        Projects.total()
    end)
end
`
	e: Sema_Test_Env
	testing.expect(t, env_init(&e, src))
	defer env_destroy(t, &e)
	p_ok, c_ok, mod, vres := run_check_and_lower(&e, src, base.Module_Id(1), "fix2_cap")
	testing.expect(t, p_ok && c_ok && vres.ok)
	sess_sym, _ := base.intern_string(&e.interner, "Sessions")
	repo_sym, _ := base.intern_string(&e.interner, "ProjectRepo")
	sess_id, _ := find_eff_def(&e.sema_ctx, sess_sym)
	repo_id, _ := find_eff_def(&e.sema_ctx, repo_sym)
	saw_sess, saw_repo := false, false
	for u in buf_slice(&e.sema_ctx.closure_eff_uses) {
		if u.eff_def == sess_id {
			saw_sess = true
		}
		if u.eff_def == repo_id {
			saw_repo = true
		}
	}
	testing.expect(t, saw_sess && saw_repo)
	found_clos_with_caps := false
	for i := 1; i < len(mod.ops); i += 1 {
		if mod.ops[i] == .Closure_New {
			ex := mod.data[i].a
			cnt := mod.extra[ex + 1]
			if cnt >= 3 {
				found_clos_with_caps = true
			}
		}
	}
	testing.expect(t, found_clos_with_caps)
}

@(test)
test_fix3_canonical_cross_module_eff_order :: proc(t: ^testing.T) {
	io_alloc := runtime.default_allocator()
	intr: base.String_Interner
	base.interner_init(&intr, io_alloc)
	defer base.interner_destroy(&intr)

	m_a_src := "export effect Zeta\n    z() -> Int\nend\n"
	m_b_src := "export effect Alpha\n    a() -> Int\nend\n"
	m_c_src := "import b = \"./b\"\nimport a = \"./a\"\n" +
		"export fn both() -> Int ! {Zeta, Alpha}\n    Zeta.z() + Alpha.a()\nend\n"
	m_d_src := "import a = \"./a\"\nimport b = \"./b\"\n" +
		"export fn both() -> Int ! {Alpha, Zeta}\n    Alpha.a() + Zeta.z()\nend\n"

	ea, eb, ec, ed: Sema_Test_Env
	testing.expect(t, env_init(&ea, m_a_src, &intr))
	defer env_destroy(t, &ea, true, false)
	pa, ca, _, va := run_check_and_lower(&ea, m_a_src, base.Module_Id(2), "mod_z", nil, &intr, true)
	testing.expect(t, pa && ca && va.ok)
	testing.expect(t, env_init(&eb, m_b_src, &intr))
	defer env_destroy(t, &eb, true, false)
	pb, cb, _, vb := run_check_and_lower(&eb, m_b_src, base.Module_Id(3), "mod_a", nil, &intr, true)
	testing.expect(t, pb && cb && vb.ok)

	imps := [?]Imported_Module{
		{path = "./a", module_id = base.Module_Id(2), sema_ctx = &ea.sema_ctx},
		{path = "./b", module_id = base.Module_Id(3), sema_ctx = &eb.sema_ctx},
	}
	testing.expect(t, env_init(&ec, m_c_src, &intr))
	defer env_destroy(t, &ec, true, false)
	pc, cc, _, vc := run_check_and_lower(&ec, m_c_src, base.Module_Id(4), "c", imps[:], &intr, true)
	testing.expect(t, pc && cc && vc.ok)
	testing.expect(t, env_init(&ed, m_d_src, &intr))
	defer env_destroy(t, &ed, true, false)
	pd, cd, _, vd := run_check_and_lower(&ed, m_d_src, base.Module_Id(5), "d", imps[:], &intr, true)
	testing.expect(t, pd && cd && vd.ok)

	both_sym, _ := base.intern_string(&intr, "both")
	fc, ok_fc := find_local_fn_def(&ec.sema_ctx, both_sym)
	fd, ok_fd := find_local_fn_def(&ed.sema_ctx, both_sym)
	testing.expect(t, ok_fc && ok_fd)
	fdc := ec.sema_ctx.fn_defs.items[u32(fc)]
	fdd := ed.sema_ctx.fn_defs.items[u32(fd)]
	testing.expect_value(t, fdc.eff_caps_len, u16(2))
	testing.expect_value(t, fdd.eff_caps_len, u16(2))
	c_e0 := ec.sema_ctx.fn_eff_caps.items[fdc.eff_caps_start].eff_def
	d_e0 := ed.sema_ctx.fn_eff_caps.items[fdd.eff_caps_start].eff_def
	c0 := ec.sema_ctx.eff_defs.items[u32(c_e0)].name
	d0 := ed.sema_ctx.eff_defs.items[u32(d_e0)].name
	testing.expect_value(t, get_sym_text(&ec.sema_ctx, c0), "Alpha")
	testing.expect_value(t, get_sym_text(&ed.sema_ctx, d0), "Alpha")
}

@(test)
test_fix3_latent_caps_nested_isolation_and_diag :: proc(t: ^testing.T) {
	nested := `
effect Ui
    emit(s: String) -> ()
end
effect Scope
    tag() -> String
end
export fn root(label: String, children: () -> () ! {Ui, Scope | e}) -> () ! {Ui | e}
    handle
        children()
    with
        Scope.tag() => label
    end
end
export fn app() -> () ! {Ui}
    root("outer", do
        Ui.emit(Scope.tag())
        root("inner", do
            Ui.emit(Scope.tag())
        end)
    end)
    use root("use_outer")
    use root("use_inner")
    Ui.emit(Scope.tag())
end
`
	en: Sema_Test_Env
	testing.expect(t, env_init(&en, nested))
	defer env_destroy(t, &en)
	pn, cn, mod, vn := run_check_and_lower(&en, nested, base.Module_Id(1), "fix3_nested")
	testing.expect(t, pn && cn && vn.ok)
	saw_indirect_with_2_caps := false
	saw_zero_env_latent_clos := false
	for i := 1; i < len(mod.ops); i += 1 {
		if mod.ops[i] == .Call_Indirect && mod.extra[mod.data[i].a + 1] == 2 {
			saw_indirect_with_2_caps = true
		}
		if mod.ops[i] == .Closure_New {
			envc := mod.extra[mod.data[i].a + 1]
			cfn := mod.funcs[mod.data[i].b]
			if envc == 0 && cfn.cap_params_len == 2 {
				saw_zero_env_latent_clos = true
			}
		}
	}
	testing.expect(t, saw_indirect_with_2_caps && saw_zero_env_latent_clos)
}

@(test)
test_fix3_effect_mismatch_diag :: proc(t: ^testing.T) {
	bad_diag := `
effect Ui
    emit(s: String) -> ()
end
effect Secret
    boom() -> ()
end
fn takeUi(f: () -> () ! {Ui}) -> () ! {Ui}
    f()
end
export fn bad() -> () ! {Ui}
    takeUi(do Secret.boom() end)
end
`
	ebad: Sema_Test_Env
	testing.expect(t, env_init(&ebad, bad_diag))
	defer env_destroy(t, &ebad)
	_, cbad, _, _ := run_check_and_lower(
		&ebad, bad_diag, base.Module_Id(1), "fix3_diag", nil, nil, false,
	)
	testing.expect(t, !cbad)
	saw_eff_msg := false
	for dg in base.get_diagnostics(&ebad.diags) {
		if dg.code == .E0046_Unhandled_Effect && strings.contains(dg.message, "effect") {
			saw_eff_msg = true
		}
	}
	testing.expect(t, saw_eff_msg)
}

@(test)
test_fix4_bidirectional_op_effects_lowering :: proc(t: ^testing.T) {
	src := `
enum AppErr
    Denied
end
effect Auth
    user() -> String
end
effect Projects
    create(name: String) -> String ! {Auth, Async, Fail<AppErr>}
end
handler LiveProjects: Projects
    fn create(name)
        u = Auth.user()
        "{u}:{name}"
    end
end
export fn runNamed() -> String ! {Auth, Async, Fail<AppErr>}
    use handle LiveProjects
    Projects.create("demo")
end
export fn runInline() -> String ! {Auth, Async, Fail<AppErr>}
    handle
        Projects.create("inline")
    with
        Projects.create(name) => "{Auth.user()}:{name}"
    end
end
`
	e: Sema_Test_Env
	testing.expect(t, env_init(&e, src))
	defer env_destroy(t, &e)
	p_ok, c_ok, mod, vres := run_check_and_lower(&e, src, base.Module_Id(1), "fix4_bidir")
	testing.expect(t, p_ok && c_ok && vres.ok)
	perf_2_args := 0
	for i := 1; i < len(mod.ops); i += 1 {
		if mod.ops[i] == .Perform_Service {
			ex := mod.data[i].a
			argc := mod.extra[ex + 1]
			if argc == 2 {
				perf_2_args += 1
			}
		}
	}
	testing.expect(t, perf_2_args >= 2)
	clause_2_params := 0
	for h in mod.handlers {
		for ci := u32(0); ci < u32(h.clauses_len); ci += 1 {
			cl := mod.handler_clauses[h.clauses_start + ci]
			fn_d := mod.funcs[u32(cl.clause_fn)]
			if fn_d.params_len == 2 {
				clause_2_params += 1
			}
		}
	}
	testing.expect(t, clause_2_params >= 2)
}

@(private = "file")
verify_fix5_ir :: proc(
	t: ^testing.T,
	s_api: ^Sema,
	mod_api: ^core_ir.Core_Module,
	mod_app: ^core_ir.Core_Module,
) {
	found_hdl_export := false
	for ex in mod_api.exports {
		if ex.kind == .Func && get_sym_text(s_api, ex.name) == "$hdl_LiveAuth" {
			f := mod_api.funcs[u32(ex.func_id)]
			testing.expect_value(t, f.params_len, u16(1))
			testing.expect_value(t, f.cap_params_len, u16(1))
			found_hdl_export = true
		}
	}
	testing.expect(t, found_hdl_export)
	found_ext_hdl_call, found_use_perf := false, false
	for i := 1; i < len(mod_app.ops); i += 1 {
		if mod_app.ops[i] == .Call_Extern && mod_app.extra[mod_app.data[i].a] == 2 {
			found_ext_hdl_call = true
		}
		if mod_app.ops[i] == .Perform_Service && mod_app.extra[mod_app.data[i].a + 1] == 2 {
			found_use_perf = true
		}
	}
	testing.expect(t, found_ext_hdl_call && found_use_perf)
}

@(test)
test_fix5_use_effect_op_and_cross_module_handler :: proc(t: ^testing.T) {
	io_alloc := runtime.default_allocator()
	intr: base.String_Interner
	base.interner_init(&intr, io_alloc)
	defer base.interner_destroy(&intr)

	api_src := `
export effect Store
    get() -> Int
end
export effect Auth
    who() -> Int
end
export effect Runner
    logs(id: String, cb: (String) -> () ! {Async | e}) -> () ! {Async | e}
end
export handler LiveAuth(prefix: Int): Auth
    fn who()
        prefix + Store.get()
    end
end
`
	app_src := `
import api = "./api"
export fn runUseOp() -> () ! {Runner, Async}
    use line = Runner.logs("job1")
    _ = line
    ()
end
export fn runQualUseOp() -> () ! {Runner, Async}
    use line = api.Runner.logs("job2")
    _ = line
    ()
end
export fn runCrossModHandler() -> Int ! {Store}
    use handle api.LiveAuth(10)
    Auth.who()
end
export fn runFirstClassHandler() -> Handler<Auth> ! {Store}
    api.LiveAuth(5)
end
`
	e_api, e_app: Sema_Test_Env
	testing.expect(t, env_init(&e_api, api_src, &intr))
	defer env_destroy(t, &e_api, true, false)
	p1, c1, mod_api, v1 := run_check_and_lower(
		&e_api, api_src, base.Module_Id(2), "api", nil, &intr, true,
	)
	testing.expect(t, p1 && c1 && v1.ok)

	imps := [?]Imported_Module{
		{path = "./api", module_id = base.Module_Id(2), sema_ctx = &e_api.sema_ctx},
	}
	testing.expect(t, env_init(&e_app, app_src, &intr))
	defer env_destroy(t, &e_app, true, false)
	p2, c2, mod_app, v2 := run_check_and_lower(
		&e_app, app_src, base.Module_Id(3), "app", imps[:], &intr, true,
	)
	testing.expect(t, p2 && c2 && v2.ok)
	verify_fix5_ir(t, &e_api.sema_ctx, &mod_api, &mod_app)
}

@(private = "file")
test_mq_wr_str :: proc(b: ^base.Byte_Builder, s: string) {
	v := u32(len(s))
	hdr := [4]u8{u8(v), u8(v >> 8), u8(v >> 16), u8(v >> 24)}
	_ = base.push_bytes(b, hdr[:])
	if len(s) > 0 {
		_ = base.push_string(b, s)
	}
}

@(private = "file")
test_mq_rd_u32 :: proc(buf: []u8, pos: ^u32) -> u32 {
	v := u32(buf[pos^]) | (u32(buf[pos^ + 1]) << 8) |
		(u32(buf[pos^ + 2]) << 16) | (u32(buf[pos^ + 3]) << 24)
	pos^ += 4
	return v
}

@(private = "file")
test_mq_rd_str :: proc(buf: []u8, pos: ^u32) -> string {
	n := test_mq_rd_u32(buf, pos)
	s := string(buf[pos^ : pos^ + n])
	pos^ += n
	return s
}

@(private = "file")
verify_fix6_queries :: proc(t: ^testing.T, s_app: ^Sema, io_alloc: mem.Allocator) {
	req, out, req2, out2: base.Byte_Builder
	base.builder_init(&req, io_alloc)
	base.builder_init(&out, io_alloc)
	base.builder_init(&req2, io_alloc)
	base.builder_init(&out2, io_alloc)
	defer {
		base.builder_destroy(&req)
		base.builder_destroy(&out)
		base.builder_destroy(&req2)
		base.builder_destroy(&out2)
	}
	_ = base.push_byte(&req, 3)
	test_mq_wr_str(&req, "defs.ApiErr")
	q1 := transmute([]u8)base.get_builder_string(&req)
	testing.expect_value(t, handle_macro_sema_query(s_app, q1, &out), u8(0))
	b := transmute([]u8)base.get_builder_string(&out)
	pos: u32 = 0
	testing.expect_value(t, test_mq_rd_str(b, &pos), "ApiErr")
	testing.expect_value(t, test_mq_rd_str(b, &pos), "enum")
	_ = test_mq_rd_str(b, &pos)
	testing.expect_value(t, test_mq_rd_u32(b, &pos), u32(0))
	testing.expect_value(t, test_mq_rd_u32(b, &pos), u32(0))
	testing.expect_value(t, test_mq_rd_u32(b, &pos), u32(2))
	testing.expect_value(t, test_mq_rd_str(b, &pos), "NotFound")
	testing.expect_value(t, test_mq_rd_u32(b, &pos), u32(0))
	pos += 1
	testing.expect_value(t, test_mq_rd_u32(b, &pos), u32(1))
	testing.expect_value(t, test_mq_rd_str(b, &pos), "httpStatus")
	testing.expect_value(t, test_mq_rd_str(b, &pos), "404")
	testing.expect_value(t, test_mq_rd_u32(b, &pos), u32(1))
	testing.expect_value(t, test_mq_rd_str(b, &pos), "id")
	testing.expect_value(t, test_mq_rd_str(b, &pos), "String")
	pos += 1
	testing.expect_value(t, test_mq_rd_u32(b, &pos), u32(0))
	testing.expect_value(t, test_mq_rd_str(b, &pos), "Forbidden")
	testing.expect_value(t, test_mq_rd_u32(b, &pos), u32(1))
	pos += 1
	testing.expect_value(t, test_mq_rd_u32(b, &pos), u32(1))
	testing.expect_value(t, test_mq_rd_str(b, &pos), "httpStatus")
	testing.expect_value(t, test_mq_rd_str(b, &pos), "403")
	testing.expect_value(t, test_mq_rd_u32(b, &pos), u32(0))

	_ = base.push_byte(&req2, 4)
	test_mq_wr_str(&req2, "defs.Users")
	q2 := transmute([]u8)base.get_builder_string(&req2)
	testing.expect_value(t, handle_macro_sema_query(s_app, q2, &out2), u8(0))
	eb := transmute([]u8)base.get_builder_string(&out2)
	epos: u32 = 0
	testing.expect_value(t, test_mq_rd_str(eb, &epos), "Users")
	testing.expect_value(t, test_mq_rd_u32(eb, &epos), u32(1))
	testing.expect_value(t, test_mq_rd_str(eb, &epos), "api")
	testing.expect(t, strings.contains(test_mq_rd_str(eb, &epos), "/v1"))
	testing.expect_value(t, test_mq_rd_u32(eb, &epos), u32(1))
	testing.expect_value(t, test_mq_rd_str(eb, &epos), "get")
	testing.expect_value(t, test_mq_rd_str(eb, &epos), "Int")
	erow := test_mq_rd_str(eb, &epos)
	testing.expect(t, strings.contains(erow, "Async") && strings.contains(erow, "ApiErr"))
	testing.expect_value(t, test_mq_rd_u32(eb, &epos), u32(1))
	testing.expect_value(t, test_mq_rd_str(eb, &epos), "route")
	testing.expect(t, strings.contains(test_mq_rd_str(eb, &epos), "GET"))
	testing.expect_value(t, test_mq_rd_u32(eb, &epos), u32(1))
	testing.expect_value(t, test_mq_rd_str(eb, &epos), "id")
	testing.expect_value(t, test_mq_rd_str(eb, &epos), "String")
}

@(test)
test_fix6_macro_sema_queries_ctors_and_effect_info :: proc(t: ^testing.T) {
	io_alloc := runtime.default_allocator()
	intr: base.String_Interner
	base.interner_init(&intr, io_alloc)
	defer base.interner_destroy(&intr)

	defs_src := `
#macro(kind: "inert", targets: ["ctor"])
export fn httpStatus(code: Int)
end
#macro(kind: "inert", targets: ["effect"])
export fn api(prefix: String)
end
#macro(kind: "inert", targets: ["effect_op"])
export fn route(method: String, path: String)
end
export enum ApiErr
    #httpStatus(404)
    NotFound(id: String)
    #httpStatus(403)
    Forbidden
end
#api(prefix: "/v1")
export effect Users
    #route(method: "GET", path: "/{id}")
    get(id: String) -> Int ! {Async, Fail<ApiErr>}
end
`
	app_src := "import defs = \"./defs\"\nexport fn ok() -> Int\n    1\nend\n"
	e_defs, e_app: Sema_Test_Env
	testing.expect(t, env_init(&e_defs, defs_src, &intr))
	defer env_destroy(t, &e_defs, true, false)
	p1, c1, _, v1 := run_check_and_lower(
		&e_defs, defs_src, base.Module_Id(2), "defs", nil, &intr, true,
	)
	testing.expect(t, p1 && c1 && v1.ok)

	imps := [?]Imported_Module{
		{path = "./defs", module_id = base.Module_Id(2), sema_ctx = &e_defs.sema_ctx},
	}
	testing.expect(t, env_init(&e_app, app_src, &intr))
	defer env_destroy(t, &e_app, true, false)
	p2, c2, _, v2 := run_check_and_lower(
		&e_app, app_src, base.Module_Id(3), "app", imps[:], &intr, true,
	)
	testing.expect(t, p2 && c2 && v2.ok)
	verify_fix6_queries(t, &e_app.sema_ctx, io_alloc)
}
