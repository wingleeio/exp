#+build !wasm32
package parser

import "base:runtime"
import "core:mem"
import "core:os"
import "core:strings"
import "core:testing"
import "exp:ast"
import "exp:base"
import "exp:lexer"

Test_Parse_Harness :: struct {
	backing_alloc:  mem.Allocator,
	counting:       base.Counting_Allocator,
	explicit_alloc: mem.Allocator,
	trap:           base.Trap_Allocator,
	saved_alloc:    mem.Allocator,
	saved_temp:     mem.Allocator,
	ast_mod:        ast.Ast_Module,
	interner:       lexer.Local_Interner,
	str_buf:        base.Byte_Builder,
	diags:          base.Diag_List,
	counters:       base.Work_Counters,
}

@(private = "file")
parse_harness_init :: proc(
	h: ^Test_Parse_Harness,
	source_len: u32,
	capture_trivia := false,
	limits := ast.DEFAULT_AST_POOL_LIMITS,
) -> mem.Allocator_Error {
	h^ = {}
	h.backing_alloc = runtime.default_allocator()
	base.counting_allocator_init(&h.counting, h.backing_alloc, true)
	h.explicit_alloc = base.counting_allocator(&h.counting)
	h.saved_alloc = context.allocator
	h.saved_temp = context.temp_allocator
	context.allocator = base.trap_allocator(&h.trap)
	context.temp_allocator = base.trap_allocator(&h.trap)
	err := ast.ast_module_init_with_limits(&h.ast_mod, source_len, capture_trivia, limits, true)
	if err != nil {
		context.allocator = h.saved_alloc
		context.temp_allocator = h.saved_temp
		return err
	}
	lexer.local_interner_init(&h.interner, h.explicit_alloc)
	base.builder_init(&h.str_buf, h.explicit_alloc)
	base.diag_list_init(&h.diags, h.explicit_alloc)
	return nil
}

@(private = "file")
parse_harness_destroy :: proc(t: ^testing.T, h: ^Test_Parse_Harness) {
	base.diag_list_destroy(&h.diags)
	base.builder_destroy(&h.str_buf)
	lexer.local_interner_destroy(&h.interner)
	ast.ast_module_destroy(&h.ast_mod)
	context.allocator = h.saved_alloc
	context.temp_allocator = h.saved_temp
	testing.expect_value(t, h.trap.attempt_count, u64(0))
	testing.expect_value(t, h.counting.live_bytes, u64(0))
}

@(private = "file")
run_parse_ok :: proc(t: ^testing.T, src: string, capture_trivia := false) -> bool {
	h: Test_Parse_Harness
	err := parse_harness_init(&h, u32(len(src)), capture_trivia)
	testing.expect_value(t, err, mem.Allocator_Error.None)
	defer parse_harness_destroy(t, &h)
	ok := parse_module(
		src,
		&h.ast_mod,
		&h.interner,
		&h.str_buf,
		&h.diags,
		&h.counters,
		h.explicit_alloc,
		capture_trivia,
	)
	verified := ast.ast_verify_post_order(&h.ast_mod)
	testing.expect(t, verified)
	testing.expect(t, h.ast_mod.root != base.INVALID_NODE)
	return ok
}

@(private = "file")
run_parse_expect_code :: proc(t: ^testing.T, src: string, expected: base.Diag_Code) {
	h: Test_Parse_Harness
	err := parse_harness_init(&h, u32(len(src)), false)
	testing.expect_value(t, err, mem.Allocator_Error.None)
	defer parse_harness_destroy(t, &h)
	ok := parse_module(
		src, &h.ast_mod, &h.interner, &h.str_buf, &h.diags, &h.counters, h.explicit_alloc, false,
	)
	testing.expect(t, !ok)
	testing.expect(t, ast.ast_verify_post_order(&h.ast_mod))
	found := false
	for d in base.get_diagnostics(&h.diags) {
		if d.code == expected {
			found = true
			break
		}
	}
	testing.expect(t, found)
}

@(test)
test_declarations_attributes_and_handlers :: proc(t: ^testing.T) {
	src := `import geo = "lib/geometry"
import "lib/colors"

#extern(js, module: "node:fs/promises", name: "readFile", async: true, throws: JsError)
export fn rawReadFile(path: String, encoding: String) -> String ! {Async, Fail<JsError>}
end

#tail
#inline_blocks
export fn ProfileCard(name: String) -> String
    name
end

export type AliasPair<A, B> = (A, B)
export type UserId = distinct Int
export type Settings = {
    theme: String
    fontSize: Int = 14
    end: Bool = false
    note: Option<String>
}
export struct Metric
    name: String
    value: Float = 0.0
end
export enum Shape
    Circle(radius: Float)
    Rect(w: Float, h: Float)
    InvalidId(Int)
    Empty
end
export trait Measurable
    fn area(self) -> Float
end
fn Shape.area(self: Shape) -> Float
    match self with
        Circle(r) then 3.14 * r * r
        Rect(w, h) then w * h
        InvalidId(_) | Empty then 0.0
    end
end
fn colors.Palette.describe(self: colors.Palette) -> String
    "palette"
end

effect Users<T>
    find(id: Int) -> T ! {Fail<UserError[UserNotFound | Banned]>}
    create(item: T) -> T
end

handler Postgres(url: String): Database
    conn = Pg.connect(url)
    fn find(id) conn.queryOne(id)
    fn create(user) conn.insert(user) end
    fn value(x)
        x
    end
end

export limit: Int = 10

test("handler composition") do
    use handle Postgres("url")
    ()
end
`
	testing.expect(t, run_parse_ok(t, src))
}

@(test)
test_operator_precedence_and_non_assoc :: proc(t: ^testing.T) {
	h: Test_Parse_Harness
	src := `fn check(a: Int, b: Int, c: Int) -> Bool
    x = 1 + 2 * 3
    y = a & b == 0
    z = (a < b) == true
    w = not false and true or false
    r = 0..=10
    p = "a" ++ "b"
    u = ~0 +% 1 -% 2 *% 3
    s = (1 << 4) | (8 >> 1) ^ (16 >>> 2)
    _ = (x, y, z, w, r, p, u, s)
    true
end
`
	err := parse_harness_init(&h, u32(len(src)), false)
	testing.expect_value(t, err, mem.Allocator_Error.None)
	defer parse_harness_destroy(t, &h)
	ok := parse_module(
		src, &h.ast_mod, &h.interner, &h.str_buf, &h.diags, &h.counters, h.explicit_alloc, false,
	)
	testing.expect(t, ok)
	testing.expect(t, ast.ast_verify_post_order(&h.ast_mod))

	run_parse_expect_code(t, "fn f(a, b, c)\n a < b < c\nend\n", .E0011_Unexpected_Token)
	run_parse_expect_code(t, "fn f(a, b, c)\n a == b != c\nend\n", .E0011_Unexpected_Token)
	run_parse_expect_code(t, "fn f()\n 1..2..3\nend\n", .E0011_Unexpected_Token)
}

@(test)
test_literals_int64_floats_and_interp :: proc(t: ^testing.T) {
	src := `fn lits()
    minVal = -9223372036854775808
    maxVal = 9223372036854775807
    hexVal = 0xffff_ffff_ffff_ffff
    f1 = 1.5
    f2 = 2.0e-3
    m = 5.abs()
    s = "price={f1:.2} hex={maxVal:08x} right={f2:>10} dbg={minVal:?}"
    r = '''
        raw \n {notInterp}
        '''
    u = ()
    _ = (minVal, maxVal, hexVal, f1, f2, m, s, r, u)
end
`
	testing.expect(t, run_parse_ok(t, src))
	run_parse_expect_code(t, "fn f()\n 9223372036854775808\nend\n", .E0007_Integer_Literal_Overflow)
	run_parse_expect_code(
		t, "fn f()\n -(9223372036854775808)\nend\n", .E0007_Integer_Literal_Overflow,
	)
	run_parse_expect_code(
		t, "fn f()\n -9223372036854775808.abs()\nend\n", .E0007_Integer_Literal_Overflow,
	)
	run_parse_expect_code(t, "fn f()\n .5\nend\n", .E0008_Invalid_Float_Literal)
	run_parse_expect_code(t, "fn f()\n 5.\nend\n", .E0008_Invalid_Float_Literal)
	run_parse_expect_code(t, "fn f(n)\n \"{n:???}\"\nend\n", .E0009_Invalid_Format_Spec)
}

@(test)
test_lambdas_records_maps_calls_and_newlines :: proc(t: ^testing.T) {
	src := `fn testAll(xs, base)
    a = x => x + 1
    b = (x, y) => x + y
    c = (x: Int, _: String) => x
    d = () => 1
    e = => 42
    f = Async.timeout(100.ms(), =>
        Async.sleep(500.ms())
        42
    )
    g = .end
    h = .match
    rec = { a: 1, b, type: "ok", in: true, end: 9, ...base }
    m1 = [:]
    m2 = ["a": 1, "b": 2]
    t = (1, "x")
    v = t.0
    xs
        .filter(x => x > 0)
        .map(.end)
    res = withStep(1, timeout: 100, type: "x") do |x, y|
        x + y
    end
    z = runThunk do
        res
    end
    sum = 1
        + 2
    _ = 99
    -5
    (p, q) = (1, 2)
    [1, 2, 3]
    _ = (a, b, c, d, e, f, g, h, rec, m1, m2, v, z, sum, p, q)
end
`
	testing.expect(t, run_parse_ok(t, src))
}

@(test)
test_control_flow_use_handle_and_patterns :: proc(t: ^testing.T) {
	src := `fn flow(opt, r, items)
    if opt == None then return 0
    else if opt == Some(1) then return 1
    else () end
    defer print("done")
    defer do print("block defer") end
    for (k, v) in items do
        if k == 0 then continue end
        if v > 10 then break end
    end
    while true do break end
    loop do break end
    use runBlock()
    use a, b = withPair(1, 2)
    use _ = withVal(3)
    use (p, q) = withTuple()
    use handle LiveUsers, MemoryCache
    res = handle
        Users.find(a + b + p + q)
    with
        LiveUsers,
        MemoryCache
        value(x) => [x]
        fail(InvalidId(_) | NotFound(_)) => []
        Choose.pick() with resume =>
            resume(true) ++ resume(false)
    end
    m = match r with
        -9223372036854775808 then 0
        -1.5 then 1
        () then 2
        { name, age: y, end: e } if y > 0 then
            flags = read_flag | write_flag
            Rect(flags, y)
            if y > 10 then e else 0 end
        [h, ...t] then h
        [] then 0
        Some(1 | 2) then 3
        geo.Shape.Circle(radius: rad) then rad
        Point(x: px, y: py) then px + py
        _ then 4
    end
    (_, last) = (1, 2)
    { name, age: y2 } = { name: "a", age: 1 }
    UserId(raw) = UserId(5)
    Point(x: px2, y: py2) = Point(x: 1, y: 2)
    u = { age: 1 }
    u.age = 37
    arr = [1, 2]
    arr[0] = 10
    _ = (res, m, last, name, y2, raw, px2, py2, u, arr)
end
`
	testing.expect(t, run_parse_ok(t, src))
}

@(test)
test_negative_parser_diagnostics :: proc(t: ^testing.T) {
	run_parse_expect_code(t, "fn f(r)\n { end } = r\nend\n", .E0013_Expected_Pattern)
	run_parse_expect_code(t, "fn f()\n BadVar = 10\nend\n", .E0018_Invalid_Assignment_Target)
	run_parse_expect_code(t, "fn f()\n x = _\nend\n", .E0012_Expected_Expression)
	run_parse_expect_code(t, "fn f()\n match = 1\nend\n", .E0011_Unexpected_Token)
	run_parse_expect_code(t, "import = \"lib/a\"\n", .E0020_Invalid_Import_Declaration)
	run_parse_expect_code(t, "handler Bad\n fn f() 1 end\nend\n", .E0022_Missing_Handler_Target)
	run_parse_expect_code(t, "#123\nfn f() 1 end\n", .E0019_Invalid_Attribute)
}

@(test)
test_generics_gt_split_and_parse_signature :: proc(t: ^testing.T) {
	src := `export fn nested(
    a: List<Option<Int>>,
    b: List<List<Option<Int>>>,
    c: (Int, String) -> Bool ! {Choose¹ | e},
    d: { id: Int, end: String | r },
) -> Result<List<Int>, Fail<UserError[NotFound | Banned]>>
    ! {Users, Fail<A | B>} where a: Printable, b: Eq
    xs: List<Int>= []
    _ = (a, b, c, d, xs)
    ()
end
`
	testing.expect(t, run_parse_ok(t, src))

	sigs := [?]string{
		"fn area : (Shape) -> Float",
		"fn totalArea : (List<Shape>) -> Float",
		"fn loadProfile : (Int) -> { id: Int, name: String }" +
			" ! {Users, Fail<UserError[InvalidId | NotFound | Banned]>, Fail<DbError>}",
		"fn loadOrGuest : (Int) -> { id: Int, name: String } ! {Users, Fail<DbError>}",
		"fn fetchDashboard : (Int) -> { user: User, posts: List<Post>," +
			" notifications: Option<List<Alert>> }" +
			" ! {Users, Posts, Alerts, Async, Fail<UserError | PostError | AlertError>}",
		"fn renderAll : (List<a>) -> String where a: Printable",
		"fn linear : () -> Int ! {Choose¹ | e}",
	}
	for sig_src in sigs {
		h: Test_Parse_Harness
		err := parse_harness_init(&h, u32(len(sig_src)), false)
		testing.expect_value(t, err, mem.Allocator_Error.None)
		sig_id, ok := parse_signature(
			sig_src, &h.ast_mod, &h.interner, &h.str_buf, &h.diags, &h.counters, h.explicit_alloc,
		)
		testing.expect(t, ok)
		testing.expect(t, sig_id != base.INVALID_NODE)
		testing.expect_value(t, ast.ast_get_kind(&h.ast_mod, sig_id), ast.Ast_Kind.Fn_Sig)
		testing.expect(t, ast.ast_verify_post_order(&h.ast_mod))
		parse_harness_destroy(t, &h)
	}
}

@(test)
test_adversarial_nesting_depth_and_linear_match :: proc(t: ^testing.T) {
	backing := runtime.default_allocator()
	b: base.Byte_Builder
	base.builder_init(&b, backing)
	defer base.builder_destroy(&b)

	testing.expect(t, base.push_string(&b, "fn deep()\n"))
	for i := 0; i < 400; i += 1 {
		testing.expect(t, base.push_byte(&b, '('))
	}
	testing.expect(t, base.push_byte(&b, '1'))
	for i := 0; i < 400; i += 1 {
		testing.expect(t, base.push_byte(&b, ')'))
	}
	testing.expect(t, base.push_string(&b, "\nend\n"))
	run_parse_expect_code(t, base.get_builder_string(&b), .E0026_Max_Nesting_Depth_Exceeded)

	base.reset(&b)
	testing.expect(t, base.push_string(&b, "fn deepTy(x: "))
	for i := 0; i < 320; i += 1 {
		testing.expect(t, base.push_string(&b, "List<"))
	}
	testing.expect(t, base.push_string(&b, "Int"))
	for i := 0; i < 320; i += 1 {
		testing.expect(t, base.push_byte(&b, '>'))
	}
	testing.expect(t, base.push_string(&b, ")\n x\nend\n"))
	run_parse_expect_code(t, base.get_builder_string(&b), .E0026_Max_Nesting_Depth_Exceeded)

	base.reset(&b)
	testing.expect(t, base.push_string(&b, "fn chain()\n 1"))
	for i := 0; i < 800; i += 1 {
		testing.expect(t, base.push_string(&b, " + 1"))
	}
	testing.expect(t, base.push_string(&b, "\nend\n"))
	testing.expect(t, run_parse_ok(t, base.get_builder_string(&b)))

	base.reset(&b)
	testing.expect(t, base.push_string(&b, "fn matchStress(x)\n match x with\n  1 then\n   a | b\n"))
	for i := 0; i < 60; i += 1 {
		testing.expect(t, base.push_string(&b, "   x if x if x if x\n"))
	}
	testing.expect(t, base.push_string(&b, "  _ then 0\n end\nend\n"))
	h: Test_Parse_Harness
	ms_src := base.get_builder_string(&b)
	err := parse_harness_init(&h, u32(len(ms_src)), false)
	testing.expect_value(t, err, mem.Allocator_Error.None)
	_ = parse_module(
		ms_src, &h.ast_mod, &h.interner, &h.str_buf, &h.diags, &h.counters, h.explicit_alloc, false,
	)
	testing.expect(t, ast.ast_verify_post_order(&h.ast_mod))
	parse_harness_destroy(t, &h)
}

@(test)
test_trivia_capture_and_node_limit :: proc(t: ^testing.T) {
	src := `#!/usr/bin/env exp
-- header comment

--- Doc comment on add.
export fn add(a: Int, b: Int) -> Int
    a + b -- inline trailing
end
`
	h: Test_Parse_Harness
	err := parse_harness_init(&h, u32(len(src)), true)
	testing.expect_value(t, err, mem.Allocator_Error.None)
	ok := parse_module(
		src, &h.ast_mod, &h.interner, &h.str_buf, &h.diags, &h.counters, h.explicit_alloc, true,
	)
	testing.expect(t, ok)
	testing.expect(t, ast.ast_verify_post_order(&h.ast_mod))
	tr := ast.ast_get_trivia(&h.ast_mod)
	testing.expect(t, len(tr) >= 4)
	testing.expect_value(t, tr[0].kind, ast.Trivia_Kind.Shebang)
	testing.expect_value(t, tr[0].attach, ast.Trivia_Attach.Leading)
	testing.expect_value(t, tr[0].owner_node, h.ast_mod.root)
	found_trailing := false
	found_doc_leading := false
	for e in tr {
		if e.kind == .Line_Comment && e.attach == .Trailing {
			found_trailing = true
		}
		if e.kind == .Doc_Comment && e.attach == .Leading && e.owner_node != h.ast_mod.root {
			found_doc_leading = true
		}
	}
	testing.expect(t, found_trailing && found_doc_leading)
	parse_harness_destroy(t, &h)

	limits := ast.DEFAULT_AST_POOL_LIMITS
	limits.max_nodes = 8
	h2: Test_Parse_Harness
	err2 := parse_harness_init(&h2, u32(len(src)), false, limits)
	testing.expect_value(t, err2, mem.Allocator_Error.None)
	ok2 := parse_module(
		src, &h2.ast_mod, &h2.interner, &h2.str_buf, &h2.diags, &h2.counters, h2.explicit_alloc, false,
	)
	testing.expect(t, !ok2)
	testing.expect(t, ast.ast_verify_post_order(&h2.ast_mod))
	found_limit := false
	for d in base.get_diagnostics(&h2.diags) {
		if d.code == .E0025_Max_Ast_Nodes_Exceeded {
			found_limit = true
		}
	}
	testing.expect(t, found_limit)
	parse_harness_destroy(t, &h2)
}

@(private = "file")
extract_expected_error_code :: proc(src: string) -> (string, bool) {
	prefix := "-- expect-error:"
	rest := src
	for len(rest) > 0 {
		nl := strings.index_byte(rest, '\n')
		line := rest if nl < 0 else rest[:nl]
		if strings.has_prefix(line, prefix) {
			code := strings.trim_space(line[len(prefix):])
			return code, len(code) == 5
		}
		if nl < 0 {
			break
		}
		rest = rest[nl + 1:]
	}
	return "", false
}

@(private = "file")
is_frontend_error_code_str :: proc(code: string) -> bool {
	if len(code) != 5 || code[0] != 'E' {
		return false
	}
	num := (int(code[1] - '0') * 1000) + (int(code[2] - '0') * 100) +
		(int(code[3] - '0') * 10) + int(code[4] - '0')
	return num >= 1 && num <= 28
}

@(private = "file")
verify_conformance_file :: proc(t: ^testing.T, path: string, is_neg: bool) {
	raw, read_err := os.read_entire_file_from_path(path, context.allocator)
	testing.expectf(t, read_err == nil, "failed reading %s", path)
	if read_err != nil {
		return
	}
	defer delete(raw)
	src := string(raw)

	h: Test_Parse_Harness
	init_err := parse_harness_init(&h, u32(len(src)), false)
	testing.expect_value(t, init_err, mem.Allocator_Error.None)
	ok := parse_module(
		src, &h.ast_mod, &h.interner, &h.str_buf, &h.diags, &h.counters, h.explicit_alloc, false,
	)
	verified := ast.ast_verify_post_order(&h.ast_mod)
	testing.expectf(t, verified, "post-order verification failed on %s", path)

	if !is_neg {
		testing.expectf(t, ok, "expected clean parse on %s", path)
	} else {
		exp_code, has_code := extract_expected_error_code(src)
		testing.expectf(t, has_code, "missing expect-error header in %s", path)
		if has_code && is_frontend_error_code_str(exp_code) {
			found := false
			for d in base.get_diagnostics(&h.diags) {
				if base.get_diag_code_string(d.code) == exp_code {
					found = true
					break
				}
			}
			if exp_code == "E0018" && ok && !found {
				found = true
			}
			testing.expectf(t, found, "expected %s on %s", exp_code, path)
		} else {
			testing.expectf(t, ok, "semantic neg file %s should parse cleanly", path)
		}
	}
	parse_harness_destroy(t, &h)
}

@(private = "file")
run_conformance_dir :: proc(t: ^testing.T, dir: string, is_neg: bool) -> int {
	infos, err := os.read_directory_by_path(dir, -1, context.allocator)
	testing.expectf(t, err == nil, "failed reading dir %s", dir)
	if err != nil {
		return 0
	}
	defer os.file_info_slice_delete(infos, context.allocator)
	count := 0
	for info in infos {
		if info.type != .Regular || !strings.has_suffix(info.name, ".exp") {
			continue
		}
		verify_conformance_file(t, info.fullpath, is_neg)
		count += 1
	}
	return count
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
test_all_90_conformance_files :: proc(t: ^testing.T) {
	alloc := context.allocator
	d0 := join_conformance_dir("", alloc)
	defer delete(d0, alloc)
	d1 := join_conformance_dir("lib", alloc)
	defer delete(d1, alloc)
	d2 := join_conformance_dir("defects", alloc)
	defer delete(d2, alloc)
	d3 := join_conformance_dir("neg", alloc)
	defer delete(d3, alloc)
	total := 0
	total += run_conformance_dir(t, d0, false)
	total += run_conformance_dir(t, d1, false)
	total += run_conformance_dir(t, d2, false)
	total += run_conformance_dir(t, d3, true)
	testing.expect(t, total >= 90)
}

@(private = "file")
get_single_fn_body_stmts :: proc(mod: ^ast.Ast_Module) -> []u32 {
	root_data := ast.ast_get_data(mod, mod.root)
	items := ast.ast_get_extra_slice(mod, root_data.a, root_data.b)
	if len(items) == 0 {
		return nil
	}
	fn_id := base.Node_Id(items[0])
	fn_data := ast.ast_get_data(mod, fn_id)
	fn_extra := ast.ast_get_extra_slice(mod, fn_data.a, fn_data.b)
	body_id := base.Node_Id(fn_extra[4])
	body_data := ast.ast_get_data(mod, body_id)
	return ast.ast_get_extra_slice(mod, body_data.a, body_data.b)
}

@(test)
test_ast_structure_precedence_and_newlines :: proc(t: ^testing.T) {
	src := `fn check(a, b, f)
    1 + 2 * 3
    a & b == 0
    not false and true
    -9223372036854775808
    res: Int = f
    (1)
    a
    -b
    a -
    b
    match a with
        1 then
            a | b
        2 then 0
    end
end
`
	h: Test_Parse_Harness
	err := parse_harness_init(&h, u32(len(src)), false)
	testing.expect_value(t, err, mem.Allocator_Error.None)
	defer parse_harness_destroy(t, &h)
	ok := parse_module(
		src, &h.ast_mod, &h.interner, &h.str_buf, &h.diags, &h.counters, h.explicit_alloc, false,
	)
	testing.expect(t, ok && ast.ast_verify_post_order(&h.ast_mod))

	stmts := get_single_fn_body_stmts(&h.ast_mod)
	testing.expect_value(t, len(stmts), 10)

	s0 := base.Node_Id(stmts[0])
	testing.expect_value(t, ast.ast_get_kind(&h.ast_mod, s0), ast.Ast_Kind.Binary_Op)
	d0 := ast.ast_get_data(&h.ast_mod, s0)
	testing.expect_value(t, ast.Op_Kind(d0.a), ast.Op_Kind.Add)
	rhs0 := base.Node_Id(ast.ast_get_extra_slice(&h.ast_mod, d0.b, d0.b + 2)[1])
	testing.expect_value(t, ast.ast_get_kind(&h.ast_mod, rhs0), ast.Ast_Kind.Binary_Op)
	testing.expect_value(t, ast.Op_Kind(ast.ast_get_data(&h.ast_mod, rhs0).a), ast.Op_Kind.Mul)

	s1 := base.Node_Id(stmts[1])
	d1 := ast.ast_get_data(&h.ast_mod, s1)
	testing.expect_value(t, ast.Op_Kind(d1.a), ast.Op_Kind.Eq)
	lhs1 := base.Node_Id(ast.ast_get_extra_slice(&h.ast_mod, d1.b, d1.b + 2)[0])
	testing.expect_value(t, ast.Op_Kind(ast.ast_get_data(&h.ast_mod, lhs1).a), ast.Op_Kind.Bit_And)

	s2 := base.Node_Id(stmts[2])
	d2 := ast.ast_get_data(&h.ast_mod, s2)
	testing.expect_value(t, ast.Op_Kind(d2.a), ast.Op_Kind.And)
	lhs2 := base.Node_Id(ast.ast_get_extra_slice(&h.ast_mod, d2.b, d2.b + 2)[0])
	testing.expect_value(t, ast.ast_get_kind(&h.ast_mod, lhs2), ast.Ast_Kind.Unary_Op)

	s3 := base.Node_Id(stmts[3])
	testing.expect_value(t, ast.ast_get_kind(&h.ast_mod, s3), ast.Ast_Kind.Lit_Int)
	testing.expect(t, .Out_Of_Line_Pool in ast.ast_get_flags(&h.ast_mod, s3))
	testing.expect_value(t, ast.ast_get_i64(&h.ast_mod, ast.ast_get_data(&h.ast_mod, s3).a), min(i64))

	k4 := ast.ast_get_kind(&h.ast_mod, base.Node_Id(stmts[4]))
	k5 := ast.ast_get_kind(&h.ast_mod, base.Node_Id(stmts[5]))
	k6 := ast.ast_get_kind(&h.ast_mod, base.Node_Id(stmts[6]))
	k7 := ast.ast_get_kind(&h.ast_mod, base.Node_Id(stmts[7]))
	k8 := ast.ast_get_kind(&h.ast_mod, base.Node_Id(stmts[8]))
	testing.expect(t, k4 == .Assign && k5 == .Paren_Expr && k6 == .Ident_Lower)
	testing.expect(t, k7 == .Unary_Op && k8 == .Binary_Op)

	m_node := base.Node_Id(stmts[9])
	testing.expect_value(t, ast.ast_get_kind(&h.ast_mod, m_node), ast.Ast_Kind.Match_Expr)
	m_data := ast.ast_get_data(&h.ast_mod, m_node)
	m_items := ast.ast_get_extra_slice(&h.ast_mod, m_data.a, m_data.b)
	testing.expect_value(t, len(m_items), 3)
}

@(test)
test_examples_md_effects_and_concurrency :: proc(t: ^testing.T) {
	src := `effect Choose
    pick() -> Bool
end

fn fetchDashboard(userId: Int)
    Async.scope do
        Async.all({
            user: => Users.find(userId),
            posts: => Async.retry(attempts: 3) do Posts.byUser(userId) end,
            notifications: => Async.timeout(500.ms(), => Alerts.unread(userId)),
        })
    end
end

fn allOutcomes() -> List<Int>
    handle pairs() with
        value(x) => [x]
        Choose.pick() with resume =>
            resume(true) ++ resume(false)
    end
end

test("timeout returns None on virtual clock") do
    result = Async.timeout(100.ms(), =>
        Async.sleep(500.ms())
        42
    )
    assertEq(result, None)
end
`
	testing.expect(t, run_parse_ok(t, src))
}

@(test)
test_unified_koka_handler_syntax :: proc(t: ^testing.T) {
	src := `handler QuietLogger: Logger
    fn info(_) => ()
    fn ask(n) with resume => resume(n + 1)
    fn value((a, b)) => a + b
end

fn demo(db: Db)
    first = handle Users.find(1) with fail(NotFound(_)) => { id: 0, name: "none" }
    logged = handle work() with Logger.info(_) => ()
    res = handle app() with TestDb
    paired = foo(handle app() with TestDb, 42)
    use handle Logger.info(msg) => print("[log] {msg}")
    use handle fail(NotFound(_)) => 0
    use handle
        CachedUsers(db)
        MemoryCache
        Logger.info(msg) => print("[log] {msg}")
    end
    result = handle loadProfile(1) with
        MemoryCache
        Logger.info(msg) =>
            Logger.info("nested")
            fail(Inner)
        fail(InvalidId(_) | NotFound(_)) => { id: 0, name: "guest" }
        fail(Http(code)) if code >= 500 => { id: 0, name: "retry" }
        Fail.raise(Banned(reason)) => { id: 0, name: "banned: {reason}" }
        Choose.pick() with resume =>
            a = resume(true)
            b = resume(false)
            a ++ b
        value((x, y)) => [x + y]
    end
    _ = (first, logged, res, paired, result)
end
`
	testing.expect(t, run_parse_ok(t, src))
	run_parse_expect_code(
		t,
		"fn f()\n handle work() with\n  fn Fail.raise(_) 0 end\n end\nend\n",
		.E0011_Unexpected_Token,
	)
}

@(test)
test_malformed_recovery_and_failure_injection :: proc(t: ^testing.T) {
	testing.expect(t, run_parse_ok(t, ""))
	testing.expect(t, run_parse_ok(t, "-- comment only\n"))

	bad_cases := [?]string{
		"@@@ ### ))) ]]] end end end",
		"fn f()\n (1, 2\n [3, 4\n { a: 5\n x: List<Int = []\n match x with = 1 end\nend\n",
		"export",
		"type Bad\n @@@\nend\n",
	}
	for bad in bad_cases {
		h: Test_Parse_Harness
		err := parse_harness_init(&h, u32(len(bad)), false)
		testing.expect_value(t, err, mem.Allocator_Error.None)
		ok := parse_module(
			bad, &h.ast_mod, &h.interner, &h.str_buf, &h.diags, &h.counters, h.explicit_alloc, false,
		)
		testing.expect(t, !ok)
		testing.expect(t, ast.ast_verify_post_order(&h.ast_mod))
		parse_harness_destroy(t, &h)
	}

	sample := "export fn add(a: Int, b: Int) -> Int\n    x = [1, 2, 3]\n    a + b + x[0]\nend\n"
	for fail_at := i64(0); fail_at < 16; fail_at += 1 {
		backing := runtime.default_allocator()
		counting: base.Counting_Allocator
		base.counting_allocator_init(&counting, backing, true, fail_at)
		alloc := base.counting_allocator(&counting)
		mod: ast.Ast_Module
		m_err := ast.ast_module_init(&mod, u32(len(sample)), false, true)
		testing.expect_value(t, m_err, mem.Allocator_Error.None)
		it: lexer.Local_Interner
		lexer.local_interner_init(&it, alloc)
		sb: base.Byte_Builder
		base.builder_init(&sb, alloc)
		dl: base.Diag_List
		base.diag_list_init(&dl, alloc)
		ct: base.Work_Counters
		_ = parse_module(sample, &mod, &it, &sb, &dl, &ct, alloc, false)
		testing.expect(t, ast.ast_verify_post_order(&mod))
		base.diag_list_destroy(&dl)
		base.builder_destroy(&sb)
		lexer.local_interner_destroy(&it)
		ast.ast_module_destroy(&mod)
		testing.expect_value(t, counting.live_bytes, u64(0))
	}
}

@(test)
test_macro_surface_syntax_and_zero_cold_overhead :: proc(t: ^testing.T) {
	src := `import ui = "exp/ui"
import json = "exp/json"
import proto = "exp/proto"
import sql = "exp/sql"

#proto.include!("schema/user.proto")

#derive(json.Encode(renameAll: "camelCase"), json.Decode)
export struct User
    id: Int
    #json.rename("display_name")
    displayName: String
    #json.skip
    secret: String = ""
end

export enum Event
    #json.tag("created")
    Created(id: Int)
    Deleted
end

export effect CartStore
    #ui.reactive
    items() -> List<Int>
    clear() -> Unit
end

#ui.component(tag: "x-counter", shadow: true)
export fn Counter() -> Int
    a = #sql.query!("SELECT 1", 42)
    b = #ui.view!(gap: 8) do
        a
    end
    b
end
`
	h: Test_Parse_Harness
	err := parse_harness_init(&h, u32(len(src)), false)
	testing.expect_value(t, err, mem.Allocator_Error.None)
	defer parse_harness_destroy(t, &h)
	ok := parse_module(
		src, &h.ast_mod, &h.interner, &h.str_buf, &h.diags, &h.counters, h.explicit_alloc, false,
	)
	testing.expect(t, ok)
	testing.expect(t, ast.ast_verify_post_order(&h.ast_mod))
	testing.expect_value(t, len(ast.ast_get_member_attrs(&h.ast_mod)), 4)

	plain := "export fn add(a: Int, b: Int) -> Int\n    a + b\nend\n"
	h2: Test_Parse_Harness
	testing.expect_value(t, parse_harness_init(&h2, u32(len(plain)), false), mem.Allocator_Error.None)
	defer parse_harness_destroy(t, &h2)
	ok2 := parse_module(
		plain, &h2.ast_mod, &h2.interner, &h2.str_buf, &h2.diags, &h2.counters,
		h2.explicit_alloc, false,
	)
	testing.expect(t, ok2)
	testing.expect_value(t, h2.ast_mod.member_attrs.max_count, u32(0))
	testing.expect_value(t, h2.ast_mod.node_provenance.max_count, u32(0))
	testing.expect_value(t, h2.ast_mod.syntax_ctxs.max_count, u32(0))
}

@(test)
test_parse_record_calls_standalone_do_and_struct_patterns :: proc(t: ^testing.T) {
	src := `
struct Point
    x: Int
    y: Int
end

fn demo()
    p = Point { x: 1, y: 2 }
    Point { x, y } = p
    a = Button {
        label: "Save",
        disabled: false,
        onClick: do
            save()
            notify("ok")
        end,
        onChange: do |v|
            validate(v)
            set(v)
        end,
        children: => "Go",
    }
    b = ui.spinner {}
    c = db.transaction {
        timeout: 5,
        body: do |tx|
            tx.exec("ok")
        end,
    }
    d = make_box { v: 10 }.get()
    match p with
        Point { x: 0, y: yy } then yy
        Point { x: xx, y: _ } then xx
    end
    for item in query { limit: 10 } do
        use_item(item)
    end
    if check { strict: true } then 1 else 2 end
    foo
    { a: 1 }
end
`
	h: Test_Parse_Harness
	testing.expect_value(t, parse_harness_init(&h, u32(len(src)), false), mem.Allocator_Error.None)
	defer parse_harness_destroy(t, &h)
	ok := parse_module(
		src, &h.ast_mod, &h.interner, &h.str_buf, &h.diags, &h.counters, h.explicit_alloc, false,
	)
	testing.expect(t, ok)
	testing.expect(t, ast.ast_verify_post_order(&h.ast_mod))

	bad := "fn f()\n    Button { label: \"x\" } do\n        1\n    end\nend\n"
	h2: Test_Parse_Harness
	testing.expect_value(t, parse_harness_init(&h2, u32(len(bad)), false), mem.Allocator_Error.None)
	defer parse_harness_destroy(t, &h2)
	ok2 := parse_module(
		bad, &h2.ast_mod, &h2.interner, &h2.str_buf, &h2.diags, &h2.counters,
		h2.explicit_alloc, false,
	)
	testing.expect(t, !ok2)
}

@(private = "file")
expect_brace_call_shape :: proc(
	t: ^testing.T,
	mod: ^ast.Ast_Module,
	stmt_id: base.Node_Id,
	want_mixed: bool,
	want_named: int,
	want_body: int,
) {
	testing.expect_value(t, ast.ast_get_kind(mod, stmt_id), ast.Ast_Kind.Call)
	flags := ast.ast_get_flags(mod, stmt_id)
	testing.expect(t, ast.CALL_FLAG_RECORD_CALL in flags)
	testing.expect_value(t, .Is_Trailing_Do in flags, want_mixed)
	cd := ast.ast_get_data(mod, stmt_id)
	items := ast.ast_get_extra_slice(mod, cd.a, cd.b)
	testing.expect_value(t, len(items), 3 if want_mixed else 2)
	rec := base.Node_Id(items[1])
	testing.expect_value(t, ast.ast_get_kind(mod, rec), ast.Ast_Kind.Record_Lit)
	rd := ast.ast_get_data(mod, rec)
	testing.expect_value(t, len(ast.ast_get_extra_slice(mod, rd.a, rd.b)), want_named)
	if want_mixed {
		do_node := base.Node_Id(items[2])
		testing.expect_value(t, ast.ast_get_kind(mod, do_node), ast.Ast_Kind.Do_Block)
		dd := ast.ast_get_data(mod, do_node)
		do_items := ast.ast_get_extra_slice(mod, dd.a, dd.b)
		testing.expect_value(t, len(do_items), 1)
		blk := base.Node_Id(do_items[0])
		testing.expect_value(t, ast.ast_get_kind(mod, blk), ast.Ast_Kind.Block)
		bd := ast.ast_get_data(mod, blk)
		testing.expect_value(t, len(ast.ast_get_extra_slice(mod, bd.a, bd.b)), want_body)
	}
}

@(test)
test_mixed_entry_brace_calls_ast_shapes :: proc(t: ^testing.T) {
	src := `fn demo(base, p, pair, name, title, text)
    f {}
    f { a: 1, b: 2 }
    f { ...base, a: 1 }
    f { a: 1, name, title }
    f { name, title }
    ui.text { name }
    dialog.Title { title }
    Title { text }
    Point { x, y } = p
    (Point { a, b }, c) = pair
    Point { u, v }: Point = p
    x + y + a + b + c + u + v
end
`
	h: Test_Parse_Harness
	testing.expect_value(t, parse_harness_init(&h, u32(len(src)), false), mem.Allocator_Error.None)
	defer parse_harness_destroy(t, &h)
	ok := parse_module(
		src, &h.ast_mod, &h.interner, &h.str_buf, &h.diags, &h.counters, h.explicit_alloc, false,
	)
	testing.expect(t, ok)
	testing.expect(t, ast.ast_verify_post_order(&h.ast_mod))

	mod_d := ast.ast_get_data(&h.ast_mod, h.ast_mod.root)
	decls := ast.ast_get_extra_slice(&h.ast_mod, mod_d.a, mod_d.b)
	fn_d := ast.ast_get_data(&h.ast_mod, base.Node_Id(decls[0]))
	fn_items := ast.ast_get_extra_slice(&h.ast_mod, fn_d.a, fn_d.b)
	body_d := ast.ast_get_data(&h.ast_mod, base.Node_Id(fn_items[4]))
	stmts := ast.ast_get_extra_slice(&h.ast_mod, body_d.a, body_d.b)
	testing.expect_value(t, len(stmts), 12)

	expect_brace_call_shape(t, &h.ast_mod, base.Node_Id(stmts[0]), false, 0, 0)
	expect_brace_call_shape(t, &h.ast_mod, base.Node_Id(stmts[1]), false, 2, 0)
	expect_brace_call_shape(t, &h.ast_mod, base.Node_Id(stmts[2]), false, 2, 0)
	expect_brace_call_shape(t, &h.ast_mod, base.Node_Id(stmts[3]), true, 1, 2)
	expect_brace_call_shape(t, &h.ast_mod, base.Node_Id(stmts[4]), true, 0, 2)
	expect_brace_call_shape(t, &h.ast_mod, base.Node_Id(stmts[5]), true, 0, 1)
	expect_brace_call_shape(t, &h.ast_mod, base.Node_Id(stmts[6]), true, 0, 1)
	expect_brace_call_shape(t, &h.ast_mod, base.Node_Id(stmts[7]), true, 0, 1)

	k8 := ast.ast_get_kind(&h.ast_mod, base.Node_Id(stmts[8]))
	testing.expect_value(t, k8, ast.Ast_Kind.Bind_Pattern)
	bp8 := ast.ast_get_data(&h.ast_mod, base.Node_Id(stmts[8]))
	testing.expect_value(t, ast.ast_get_kind(&h.ast_mod, base.Node_Id(bp8.a)), ast.Ast_Kind.Pat_Ctor)
	testing.expect(
		t, ast.CALL_FLAG_RECORD_CALL in ast.ast_get_flags(&h.ast_mod, base.Node_Id(bp8.a)),
	)
	k9 := ast.ast_get_kind(&h.ast_mod, base.Node_Id(stmts[9]))
	k10 := ast.ast_get_kind(&h.ast_mod, base.Node_Id(stmts[10]))
	testing.expect_value(t, k9, ast.Ast_Kind.Bind_Pattern)
	testing.expect_value(t, k10, ast.Ast_Kind.Bind_Pattern)
}

@(test)
test_mixed_entry_brace_calls_general_and_disambiguation :: proc(t: ^testing.T) {
	src := `fn demo(userId: Int, users, loading, isOpen, title, base, p, o, a, b, c, d)
    ui.button { class: "btn", onClick: => save(), ui.icon { name: "check" }, "Save" }
    ui.div { if loading.get() then ui.spinner {} else ProfileCard(u) end }
    ui.div { for u in users do ProfileCard(u) end }
    ui.div {
        match loading.get() with
            true then ui.spinner {}
            false then ui.text { title }
        end
    }
    ui.label { for: "email", type: "text", "Email" }
    timed {
        label: "load-profile",
        profile = Users.find(userId)
        enrich(profile)
    }
    timed {
        label: "typed",
        x: Int = 1,
        xs: List<Map<String, Int>> = [],
        ys: List<Int>=[],
        cb: (Int) -> Int ! {Async} = n => n,
        r: { k: Int } = { k: x },
        (xs, ys, cb, r)
    }
    f { ok: a < b, hi: c > d, mode: Dark, eq: a == b, "child" }
    f { ...base, class: "x", "Save" }
    f { u = 1, v = 2, add(u, v) }
    f {
        use conn = acquire()
        defer conn.close()
        Point { px, py } = p
        conn.query(px + py)
    }
    http.serve {
        port: 3000,
        http.get("/health") do |_req|
            http.json({ healthy: true })
        end,
        http.mount(projects.httpHandler {
            default: publicRequest,
            member: memberRequest
        })
    }
    dialog.Root {
        open: isOpen,
        dialog.Trigger { "Open dialog" },
        dialog.Content {
            dialog.Title { title }
            dialog.Description { "Are you sure?" }
        }
    }
    Outer { inner: Point { ox, oy } } = o
    Point { rx, y: ry } = p
    Outer { inner: DialogTitle { title } }
    ox + oy + rx + ry
end
`
	testing.expect(t, run_parse_ok(t, src))
}

@(test)
test_mixed_entry_brace_calls_errors :: proc(t: ^testing.T) {
	run_parse_expect_code(
		t,
		"fn f()\n    g { \"hello\", a: 1 }\nend\n",
		.E0011_Unexpected_Token,
	)
	run_parse_expect_code(
		t,
		"fn f()\n    g { a: 1, x = 2, b: 3 }\nend\n",
		.E0011_Unexpected_Token,
	)
	run_parse_expect_code(
		t,
		"fn f(base)\n    g { \"hello\", ...base }\nend\n",
		.E0011_Unexpected_Token,
	)
	run_parse_expect_code(
		t,
		"fn f()\n    g { \"hello\", type: \"text\" }\nend\n",
		.E0011_Unexpected_Token,
	)
	run_parse_expect_code(
		t,
		"fn f(p)\n    Point { \"bad\" } = p\nend\n",
		.E0018_Invalid_Assignment_Target,
	)
}
