package inspect

import "core:mem"
import "exp:ast"
import "exp:base"
import "exp:sema"

Hover_Entry :: struct {
	name:       string,
	kind:       string,
	signature:  string,
	type_str:   string,
	effects:    []string,
	errors:     []string,
	capability: string,
	doc:        string,
	def_line:   u32,
}

Hover_Key_Kind :: enum u8 {
	Fn_Def,
	Type_Def,
	Ctor_Def,
	Eff_Def,
	Eff_Op,
	Hdl_Def,
	Abil_Def,
	Local_Sym,
	Bind_Def,
	Type_Field,
	Struct_Field,
	Builtin_Name,
	Prelude_Method,
}

Hover_Key :: struct {
	kind: Hover_Key_Kind,
	a:    u32,
	b:    u32,
	text: string,
}

Hover_Table :: struct {
	alloc:       mem.Allocator,
	scratch:     mem.Allocator,
	source:      string,
	ast_mod:     ^ast.Ast_Module,
	s:           ^sema.Sema,
	has_sema:    bool,
	entries:     sema.Dyn_Buf(Hover_Entry),
	keys:        sema.Dyn_Buf(Hover_Key),
	line_starts: []u32,
}

@(private = "file")
Builtin_Doc :: struct {
	name:       string,
	kind:       string,
	signature:  string,
	type_str:   string,
	effects:    string,
	errors:     string,
	capability: string,
	doc:        string,
}

@(rodata)
BUILTIN_DOCS := [?]Builtin_Doc{
	{"print", "fn", "fn print : (a) -> Unit where a: Show", "(a) -> Unit", "", "", "Service",
		"Writes the Show representation of a value followed by a newline."},
	{"show", "fn", "fn show : (a) -> String where a: Show", "(a) -> String", "", "", "Pure",
		"Formats a value implementing Show as a String."},
	{"fail", "fn", "fn fail : (e) -> Never ! {Fail<e>}", "(e) -> Never", "", "Fail<e>",
		"Scoped Control", "Raises a typed expected error tracked in the enclosing Fail<...> row."},
	{"escape", "fn", "fn escape : ((a -> Never) -> a) -> a", "((a -> Never) -> a) -> a", "", "",
		"Scoped Control", "Introduces a lexically scoped early-exit continuation."},
	{"panic", "fn", "fn panic : (String) -> Never", "(String) -> Never", "", "", "Pure",
		"Aborts execution with an unrecoverable defect message."},
	{"assert", "fn", "fn assert : (Bool) -> Unit", "(Bool) -> Unit", "", "", "Pure",
		"Traps with an assertion defect if the condition is false."},
	{"assertEq", "fn", "fn assertEq : (a, a) -> Unit where a: Eq", "(a, a) -> Unit", "", "",
		"Pure", "Traps with an assertion defect if the two values are not equal."},
	{"test", "fn", "fn test : (String, () -> Unit ! {Async}) -> Unit",
		"(String, () -> Unit) -> Unit", "", "", "Service",
		"Registers a named test block executed by exp test."},
	{"Option", "type", "type Option<a> = Some(a) | None", "Option<a>", "", "", "",
		"Optional value representing either Some(value) or None."},
	{"Some", "ctor", "Some : (a) -> Option<a>", "(a) -> Option<a>", "", "", "Pure",
		"Constructs a present Option<a> value."},
	{"None", "ctor", "None : Option<a>", "Option<a>", "", "", "Pure",
		"Constructs an absent Option<a> value."},
	{"Fail", "effect", "effect Fail<e> { raise(err: e) -> Never }", "Effect", "", "",
		"Scoped Control",
		"Built-in expected-error effect with restrictable constructor sets " +
		"and zero-allocation lowering."},
	{"Fail.raise", "effect_op", "Fail.raise : (e) -> Never", "(e) -> Never", "", "Fail<e>",
		"Scoped Control", "Handles expected errors raised by fail(err) in a handle ... with clause."},
	{"Async", "effect", "effect Async", "Effect", "Async", "", "Root Control",
		"Structured concurrency and asynchronous host I/O root effect."},
	{"Async.scope", "method", "Async.scope : ((Scope) -> a ! {Async | e}) -> a ! {Async | e}",
		"((Scope) -> a) -> a", "Async", "", "Root Control",
		"Creates a structured concurrency scope that awaits and cancels child fibers on exit."},
	{"Async.spawn", "method", "Async.spawn : (() -> a ! {Async | e}) -> Fiber<a> ! {Async}",
		"(() -> a) -> Fiber<a>", "Async", "", "Root Control",
		"Spawns a child fiber bound to the enclosing Async.scope."},
	{"Async.all", "method", "Async.all : (List<() -> a ! {Async | e}>) -> List<a> ! {Async | e}",
		"(List<() -> a>) -> List<a>", "Async", "", "Root Control",
		"Runs async tasks concurrently and collects all results, cancelling peers on failure."},
	{"Async.race", "method", "Async.race : (List<() -> a ! {Async | e}>) -> a ! {Async | e}",
		"(List<() -> a>) -> a", "Async", "", "Root Control",
		"Races async tasks and returns the first completion, cancelling all remaining tasks."},
	{"Async.timeout", "method",
		"Async.timeout : (Int, () -> a ! {Async | e}) -> Option<a> ! {Async | e}",
		"(Int, () -> a) -> Option<a>", "Async", "", "Root Control",
		"Runs an async block with a millisecond deadline, cancelling on expiration."},
	{"Async.retry", "method",
		"Async.retry : (attempts: Int, delay: Int, () -> a ! {Async, Fail<e>}) -> a ! {Async, Fail<e>}",
		"(Int, Int, () -> a) -> a", "Async", "", "Root Control",
		"Retries a failing async operation with bounded attempts and delay."},
	{"Async.parallel", "method",
		"Async.parallel : (List<a>, limit: Int, (a) -> b ! {Async | e}) -> List<b> ! {Async | e}",
		"(List<a>, Int, (a) -> b) -> List<b>", "Async", "", "Root Control",
		"Maps items concurrently with bounded parallelism."},
	{"Async.sleep", "method", "Async.sleep : (Int) -> Unit ! {Async}", "(Int) -> Unit", "Async",
		"", "Root Control", "Suspends the current fiber for the given duration in milliseconds."},
	{"Async.now", "method", "Async.now : () -> Int ! {Async}", "() -> Int", "Async", "",
		"Root Control", "Reads the current monotonic clock timestamp in milliseconds."},
	{"Async.yield", "method", "Async.yield : () -> Unit ! {Async}", "() -> Unit", "Async", "",
		"Root Control", "Yields execution cooperatively to the fiber scheduler."},
	{"Channel", "type", "type Channel<a>", "Channel<a>", "", "", "Root Control",
		"Typed asynchronous message-passing channel between fibers."},
	{"Channel.new", "method", "Channel.new : () -> Channel<a>", "() -> Channel<a>", "", "",
		"Root Control", "Creates an unbounded asynchronous Channel<a>."},
	{"Channel.bounded", "method", "Channel.bounded : (Int) -> Channel<a>", "(Int) -> Channel<a>",
		"", "", "Root Control", "Creates a bounded Channel<a> with backpressure capacity."},
	{"Semaphore", "type", "type Semaphore", "Semaphore", "", "", "Root Control",
		"Concurrency semaphore limiting simultaneous fiber permits."},
	{"Semaphore.new", "method", "Semaphore.new : (Int) -> Semaphore", "(Int) -> Semaphore", "", "",
		"Root Control", "Creates a Semaphore with the given number of permits."},
	{"Row", "type", "module Row", "Row", "", "", "",
		"Compile-time structural record row transformation operations."},
	{"Row.map", "method", "Row.map : ({ | r }, (a) -> b) -> { | r2 }",
		"({ | r }, (a) -> b) -> { | r2 }", "", "", "Pure",
		"Maps every field of a structural record at compile time with zero runtime reflection."},
	{"Row.fold", "method", "Row.fold : ({ | r }, acc, (acc, String, a) -> acc) -> acc",
		"({ | r }, acc, (acc, String, a) -> acc) -> acc", "", "", "Pure",
		"Folds over every field of a structural record in canonical label order."},
	{"Ref", "type", "type Ref<a>", "Ref<a>", "", "", "",
		"Mutable heap reference cell holding a value of type a."},
	{"Ref.new", "method", "Ref.new : (a) -> Ref<a>", "(a) -> Ref<a>", "", "", "Pure",
		"Allocates a mutable reference cell initialized with the given value."},
	{"List", "type", "type List<a>", "List<a>", "", "", "",
		"Value-semantic ordered sequence of elements of type a."},
	{"Vector", "type", "type Vector<a>", "Vector<a>", "", "", "",
		"Growable indexed vector of elements of type a."},
	{"Vector.new", "method", "Vector.new : () -> Vector<a>", "() -> Vector<a>", "", "", "Pure",
		"Creates an empty Vector<a>."},
	{"Vector.fromList", "method", "Vector.fromList : (List<a>) -> Vector<a>",
		"(List<a>) -> Vector<a>", "", "", "Pure", "Converts a List<a> into a Vector<a>."},
	{"Map", "type", "type Map<k, v>", "Map<k, v>", "", "", "",
		"Value-semantic associative map from keys k to values v."},
	{"Map.fromList", "method", "Map.fromList : (List<(k, v)>) -> Map<k, v>",
		"(List<(k, v)>) -> Map<k, v>", "", "", "Pure", "Constructs a Map from key-value pairs."},
	{"Bytes", "type", "type Bytes", "Bytes", "", "", "", "Byte buffer value type."},
	{"Bytes.new", "method", "Bytes.new : (Int) -> Bytes", "(Int) -> Bytes", "", "", "Pure",
		"Allocates a zero-initialized Bytes buffer of the given length."},
	{"Float.pi", "field", "Float.pi : Float", "Float", "", "", "Pure",
		"Mathematical constant pi (IEEE-754 double precision)."},
	{"String.fromBytes", "method", "String.fromBytes : (Bytes) -> String", "(Bytes) -> String",
		"", "", "Pure", "Decodes UTF-8 Bytes into a String."},
	{"Int", "type", "type Int", "Int", "", "", "",
		"Signed 64-bit integer with exact trapping overflow semantics."},
	{"Float", "type", "type Float", "Float", "", "", "",
		"IEEE-754 64-bit floating-point number with canonical NaN semantics."},
	{"String", "type", "type String", "String", "", "", "", "Immutable UTF-8 string."},
	{"Bool", "type", "type Bool", "Bool", "", "", "", "Boolean value: true or false."},
	{"Unit", "type", "type Unit", "Unit", "", "", "", "Unit type with sole value ()."},
	{"Never", "type", "type Never", "Never", "", "", "",
		"Uninhabited bottom type for diverging or aborting expressions."},
	{"Range", "type", "type Range", "Range", "", "", "", "Integer range created by a..b or a..=b."},
	{"Fiber", "type", "type Fiber<a>", "Fiber<a>", "", "", "Root Control",
		"Handle to a concurrently executing async fiber producing a."},
	{"Handler", "type", "type Handler<E>", "Handler<E>", "", "", "",
		"First-class capability value implementing effect E."},
	{"Error", "type", "type Error<e>", "Error<e>", "", "", "",
		"Open error union type carrying expected errors."},
	{"Show", "trait", "trait Show { fn show(self) -> String }", "Show", "", "", "",
		"Trait for converting values to human-readable strings."},
	{"Eq", "trait", "trait Eq { fn eq(self, other: Self) -> Bool }", "Eq", "", "", "",
		"Trait for structural equality comparison (==, !=)."},
	{"Ord", "trait", "trait Ord { fn compare(self, other: Self) -> Int }", "Ord", "",
		"", "", "Trait for total ordering comparison (<, <=, >, >=)."},
	{"Add", "trait", "trait Add { fn add(self, other: Self) -> Self }", "Add", "", "",
		"", "Trait for the + addition operator."},
	{"Sub", "trait", "trait Sub { fn sub(self, other: Self) -> Self }", "Sub", "", "",
		"", "Trait for the - subtraction operator."},
	{"Mul", "trait", "trait Mul { fn mul(self, other: Self) -> Self }", "Mul", "", "",
		"", "Trait for the * multiplication operator."},
	{"Div", "trait", "trait Div { fn div(self, other: Self) -> Self }", "Div", "", "",
		"", "Trait for the / division operator."},
	{"Rem", "trait", "trait Rem { fn rem(self, other: Self) -> Self }", "Rem", "", "",
		"", "Trait for the % remainder operator."},
	{"Neg", "trait", "trait Neg { fn neg(self) -> Self }", "Neg", "", "", "",
		"Trait for the unary - negation operator."},
	{"FiberStatus", "enum", "enum FiberStatus { Running | Completed | Cancelled | Failed }",
		"FiberStatus", "", "", "", "Lifecycle status of an Async fiber."},
}

@(private = "file")
Rich_Constraint :: struct {
	var_idx:  u32,
	abil_def: sema.Abil_Def_Id,
}

@(private = "file")
Rich_Fmt :: struct {
	s:           ^sema.Sema,
	out:         ^base.Byte_Builder,
	scratch:     mem.Allocator,
	ty_vars:     sema.Dyn_Buf(u64),
	rec_rows:    sema.Dyn_Buf(u64),
	eff_rows:    sema.Dyn_Buf(u64),
	constraints: sema.Dyn_Buf(Rich_Constraint),
}

@(private = "package")
clone_str :: proc(alloc: mem.Allocator, text: string) -> string {
	if len(text) == 0 {
		return ""
	}
	raw, err := mem.alloc_bytes_non_zeroed(len(text), align_of(byte), alloc)
	if err != nil {
		return ""
	}
	copy(raw, transmute([]byte)text)
	return string(raw)
}

@(private = "package")
build_line_starts :: proc(source: string, alloc: mem.Allocator) -> []u32 {
	lines: u32 = 1
	for i := 0; i < len(source); i += 1 {
		if source[i] == '\n' {
			lines += 1
		}
	}
	arr, err := make([]u32, int(lines), alloc)
	if err != nil {
		return nil
	}
	arr[0] = 0
	idx: u32 = 1
	for i := 0; i < len(source); i += 1 {
		if source[i] == '\n' && idx < lines {
			arr[idx] = u32(i + 1)
			idx += 1
		}
	}
	return arr
}

@(private = "package")
offset_to_line_1based :: proc(line_starts: []u32, offset_bytes: u32) -> u32 {
	if len(line_starts) == 0 {
		return 1
	}
	lo := 0
	hi := len(line_starts)
	for lo + 1 < hi {
		mid := lo + (hi - lo) / 2
		if line_starts[mid] <= offset_bytes {
			lo = mid
		} else {
			hi = mid
		}
	}
	return u32(lo + 1)
}

@(private = "package")
hover_table_init :: proc(
	ht: ^Hover_Table,
	source: string,
	ast_mod: ^ast.Ast_Module,
	s: ^sema.Sema,
	has_sema: bool,
	alloc: mem.Allocator,
	scratch: mem.Allocator,
) {
	ht^ = Hover_Table{
		alloc       = alloc,
		scratch     = scratch,
		source      = source,
		ast_mod     = ast_mod,
		s           = s,
		has_sema    = has_sema,
		line_starts = build_line_starts(source, scratch),
	}
	sema.buf_init(&ht.entries, 32768)
	sema.buf_init(&ht.keys, 32768)
}

@(private = "package")
hover_table_destroy :: proc(ht: ^Hover_Table) {
	if len(ht.line_starts) > 0 {
		delete(ht.line_starts, ht.scratch)
	}
	sema.buf_destroy(&ht.entries, ht.scratch)
	sema.buf_destroy(&ht.keys, ht.scratch)
	ht^ = {}
}

@(private = "file")
rich_fmt_init :: proc(
	f: ^Rich_Fmt,
	s: ^sema.Sema,
	out: ^base.Byte_Builder,
	scratch: mem.Allocator,
) {
	f^ = Rich_Fmt{s = s, out = out, scratch = scratch}
	sema.buf_init(&f.ty_vars, 64)
	sema.buf_init(&f.rec_rows, 32)
	sema.buf_init(&f.eff_rows, 32)
	sema.buf_init(&f.constraints, 64)
}

@(private = "file")
rich_fmt_destroy :: proc(f: ^Rich_Fmt) {
	sema.buf_destroy(&f.ty_vars, f.scratch)
	sema.buf_destroy(&f.rec_rows, f.scratch)
	sema.buf_destroy(&f.eff_rows, f.scratch)
	sema.buf_destroy(&f.constraints, f.scratch)
}

@(private = "file")
rich_intern_var :: proc(f: ^Rich_Fmt, buf: ^sema.Dyn_Buf(u64), key: u64) -> u32 {
	for existing, i in sema.buf_slice(buf) {
		if existing == key {
			return u32(i)
		}
	}
	idx, ok := sema.buf_push(buf, f.scratch, key)
	return idx if ok else 0
}

@(private = "file")
rich_record_var_abils :: proc(f: ^Rich_Fmt, ty: base.Type_Id, var_idx: u32) {
	cur := sema.tp_get_var_abil_head(&f.s.tp, ty)
	for cur != 0 {
		abil := f.s.tp.var_abils.items[cur].abil_def
		dup := false
		for existing in sema.buf_slice(&f.constraints) {
			if existing.var_idx == var_idx && existing.abil_def == abil {
				dup = true
				break
			}
		}
		if !dup {
			_, _ = sema.buf_push(&f.constraints, f.scratch, Rich_Constraint{var_idx, abil})
		}
		cur = f.s.tp.var_abils.items[cur].next
	}
}

@(private = "file")
rich_push_ty_var :: proc(out: ^base.Byte_Builder, idx: u32) -> bool {
	if idx < 26 {
		return base.push_byte(out, byte('a' + idx))
	}
	return base.push_byte(out, 't') && base.push_u64(out, u64(idx - 26))
}

@(private = "file")
rich_push_row_var :: proc(out: ^base.Byte_Builder, prefix: byte, idx: u32) -> bool {
	if idx == 0 {
		return base.push_byte(out, prefix)
	}
	return base.push_byte(out, prefix) && base.push_u64(out, u64(idx))
}

@(private = "package")
fail_set_active_mask :: proc(s: ^sema.Sema, cs_id: sema.Ctor_Set_Id) -> u64 {
	root := sema.resolve_ctor_set_root(&s.tp, cs_id)
	if root == sema.INVALID_CTOR_SET || u32(root) >= s.tp.ctor_sets.count {
		return 0
	}
	cs := s.tp.ctor_sets.items[u32(root)]
	switch cs.kind {
	case .Const, .Var, .Link:
		return cs.lower
	case .Gen, .Rigid:
		return cs.lower if cs.lower != 0 else cs.upper
	}
	unreachable()
}

@(private = "file")
rich_fmt_fail_set :: proc(f: ^Rich_Fmt, ty: base.Type_Id, depth: u32) -> bool {
	s := f.s
	idx := u32(ty)
	err_ty := sema.resolve_type_root(&s.tp, base.Type_Id(s.tp.a.items[idx]))
	cs_id := sema.Ctor_Set_Id(s.tp.b.items[idx])
	mask := fail_set_active_mask(s, cs_id)
	if err_ty == base.INVALID_TYPE {
		return base.push_string(f.out, "Unit")
	}
	e_idx := u32(err_ty)
	if s.tp.kinds.items[e_idx] != .Variant {
		return rich_fmt_type(f, err_ty, depth + 1)
	}
	td := s.type_defs.items[s.tp.a.items[e_idx]]
	ok := base.push_string(f.out, sema.get_sym_text(s, td.name))
	if mask == 0 || td.ctors_len == 0 {
		return ok
	}
	ok = ok && base.push_byte(f.out, '[')
	printed: u32 = 0
	for c := u32(0); c < u32(td.ctors_len); c += 1 {
		cd := s.ctor_defs.items[td.ctors_start + c]
		if cd.tag < 64 && (mask & (u64(1) << u64(cd.tag))) != 0 {
			if printed > 0 {
				ok = ok && base.push_string(f.out, " | ")
			}
			ok = ok && base.push_string(f.out, sema.get_sym_text(s, cd.name))
			printed += 1
		}
	}
	return ok && base.push_byte(f.out, ']')
}

@(private = "file")
rich_fmt_type_args :: proc(f: ^Rich_Fmt, args: []base.Type_Id, depth: u32) -> bool {
	if len(args) == 0 {
		return true
	}
	ok := base.push_byte(f.out, '<')
	for arg, i in args {
		if i > 0 {
			ok = ok && base.push_string(f.out, ", ")
		}
		ok = ok && rich_fmt_type(f, arg, depth + 1)
	}
	return ok && base.push_byte(f.out, '>')
}

@(private = "file")
rich_fmt_record :: proc(f: ^Rich_Fmt, ty: base.Type_Id, depth: u32) -> bool {
	s := f.s
	idx := u32(ty)
	if s.tp.b.items[idx] != 0 {
		td := s.type_defs.items[s.tp.b.items[idx]]
		return base.push_string(f.out, sema.get_sym_text(s, td.name))
	}
	row_id := sema.resolve_row_root(&s.tp, base.Row_Id(s.tp.a.items[idx]))
	entries: sema.Dyn_Buf(sema.Row_Entry)
	sema.buf_init(&entries, 64)
	defer sema.buf_destroy(&entries, f.scratch)
	tail, _, _ := sema.flatten_row(&s.uc, row_id, &entries)
	ok := base.push_byte(f.out, '{')
	es := sema.buf_slice(&entries)
	if len(es) > 0 {
		ok = ok && base.push_byte(f.out, ' ')
		for e, i in es {
			if i > 0 {
				ok = ok && base.push_string(f.out, ", ")
			}
			ok = ok && base.push_string(f.out, sema.get_sym_text(s, e.label_sym))
			ok = ok && base.push_string(f.out, ": ") && rich_fmt_type(f, e.payload, depth + 1)
		}
	}
	tail_rd := s.tp.row_descs.items[u32(tail)]
	if tail_rd.kind == .Var || tail_rd.kind == .Gen || tail_rd.kind == .Rigid {
		t_id := tail_rd.entries_start if tail_rd.kind == .Gen else u32(tail)
		ridx := rich_intern_var(f, &f.rec_rows, (u64(tail_rd.kind) << 32) | u64(t_id))
		ok = ok && base.push_string(f.out, " | ") && rich_push_row_var(f.out, 'r', ridx) &&
			base.push_byte(f.out, ' ')
	} else if len(es) > 0 {
		ok = ok && base.push_byte(f.out, ' ')
	}
	return ok && base.push_byte(f.out, '}')
}

@(private = "file")
row_tail_is_open :: proc(s: ^sema.Sema, tail: base.Row_Id) -> bool {
	if tail == base.INVALID_ROW {
		return false
	}
	rd := s.tp.row_descs.items[u32(tail)]
	return rd.kind == .Var || rd.kind == .Gen || rd.kind == .Rigid
}

@(private = "file")
resolve_active_err_payload :: proc(s: ^sema.Sema, payload: base.Type_Id) -> (base.Type_Id, bool) {
	pt := sema.resolve_type_root(&s.tp, payload)
	if pt == base.INVALID_TYPE {
		return base.INVALID_TYPE, false
	}
	if s.tp.kinds.items[u32(pt)] == .Fail_Set {
		if fail_set_active_mask(s, sema.Ctor_Set_Id(s.tp.b.items[u32(pt)])) == 0 {
			return base.INVALID_TYPE, false
		}
	}
	return pt, true
}

@(private = "file")
rich_fmt_eff_and_err_rows :: proc(
	f: ^Rich_Fmt,
	eff_row: base.Row_Id,
	err_row: base.Row_Id,
	depth: u32,
) -> bool {
	s := f.s
	eff_es, err_es: sema.Dyn_Buf(sema.Row_Entry)
	sema.buf_init(&eff_es, 32)
	sema.buf_init(&err_es, 32)
	defer sema.buf_destroy(&eff_es, f.scratch)
	defer sema.buf_destroy(&err_es, f.scratch)
	eff_tail := sema.ROW_EMPTY_EFF
	if eff_row != base.INVALID_ROW {
		eff_tail, _, _ = sema.flatten_row(&s.uc, eff_row, &eff_es)
	}
	if err_row != base.INVALID_ROW {
		_, _, _ = sema.flatten_row(&s.uc, err_row, &err_es)
	}
	active_errs: u32 = 0
	for e in sema.buf_slice(&err_es) {
		if _, active := resolve_active_err_payload(s, e.payload); active {
			active_errs += 1
		}
	}
	has_tail := row_tail_is_open(s, eff_tail)
	if eff_es.count == 0 && active_errs == 0 && !has_tail {
		return true
	}
	ok := base.push_string(f.out, " ! {")
	printed: u32 = 0
	for e in sema.buf_slice(&eff_es) {
		if printed > 0 {
			ok = ok && base.push_string(f.out, ", ")
		}
		ok = ok && base.push_string(f.out, sema.get_sym_text(s, e.label_sym))
		if sema.resolve_lin_root(&s.tp, e.lin) == sema.LIN_ONE {
			ok = ok && base.push_string(f.out, "\xc2\xb9")
		}
		printed += 1
	}
	for e in sema.buf_slice(&err_es) {
		pt, active := resolve_active_err_payload(s, e.payload)
		if !active {
			continue
		}
		if printed > 0 {
			ok = ok && base.push_string(f.out, ", ")
		}
		ok = ok && base.push_string(f.out, "Fail<") && rich_fmt_type(f, pt, depth + 1) &&
			base.push_byte(f.out, '>')
		printed += 1
	}
	if has_tail {
		tail_rd := s.tp.row_descs.items[u32(eff_tail)]
		t_id := tail_rd.entries_start if tail_rd.kind == .Gen else u32(eff_tail)
		eidx := rich_intern_var(f, &f.eff_rows, (u64(tail_rd.kind) << 32) | u64(t_id))
		if printed > 0 {
			ok = ok && base.push_string(f.out, " | ")
		}
		ok = ok && rich_push_row_var(f.out, 'e', eidx)
	}
	return ok && base.push_byte(f.out, '}')
}

@(private = "file")
rich_fmt_fn :: proc(f: ^Rich_Fmt, ty: base.Type_Id, depth: u32) -> bool {
	s := f.s
	fd := sema.get_fn_desc(&s.tp, ty)
	params := sema.get_fn_params(&s.tp, fd)
	ok := base.push_byte(f.out, '(')
	for p, i in params {
		if i > 0 {
			ok = ok && base.push_string(f.out, ", ")
		}
		ok = ok && rich_fmt_type(f, p, depth + 1)
	}
	ok = ok && base.push_string(f.out, ") -> ") && rich_fmt_type(f, fd.ret_type, depth + 1)
	return ok && rich_fmt_eff_and_err_rows(f, fd.effect_row, fd.error_row, depth + 1)
}

@(private = "file")
rich_fmt_unary :: proc(f: ^Rich_Fmt, prefix: string, inner: base.Type_Id, depth: u32) -> bool {
	return base.push_string(f.out, prefix) && rich_fmt_type(f, inner, depth + 1) &&
		base.push_byte(f.out, '>')
}

@(private = "file")
rich_fmt_compound :: proc(f: ^Rich_Fmt, ty: base.Type_Id, k: sema.Type_Kind, depth: u32) -> bool {
	s := f.s
	idx := u32(ty)
	inner := base.Type_Id(s.tp.a.items[idx])
	switch k {
	case .Fn:
		return rich_fmt_fn(f, ty, depth)
	case .Tuple:
		ok := base.push_byte(f.out, '(')
		for e, i in sema.get_tuple_elems(&s.tp, ty) {
			if i > 0 {
				ok = ok && base.push_string(f.out, ", ")
			}
			ok = ok && rich_fmt_type(f, e, depth + 1)
		}
		return ok && base.push_byte(f.out, ')')
	case .Record:
		return rich_fmt_record(f, ty, depth)
	case .Variant, .Distinct, .Opaque_Extern:
		td := s.type_defs.items[s.tp.a.items[idx]]
		ok := base.push_string(f.out, sema.get_sym_text(s, td.name))
		if k == .Variant {
			ok = ok && rich_fmt_type_args(f, sema.get_nominal_args(&s.tp, ty), depth + 1)
		}
		return ok
	case .Option:
		return rich_fmt_unary(f, "Option<", inner, depth)
	case .List:
		return rich_fmt_unary(f, "List<", inner, depth)
	case .Vector:
		return rich_fmt_unary(f, "Vector<", inner, depth)
	case .Ref:
		return rich_fmt_unary(f, "Ref<", inner, depth)
	case .Fiber:
		return rich_fmt_unary(f, "Fiber<", inner, depth)
	case .Channel:
		return rich_fmt_unary(f, "Channel<", inner, depth)
	case .Map:
		return base.push_string(f.out, "Map<") && rich_fmt_type(f, inner, depth + 1) &&
			base.push_string(f.out, ", ") &&
			rich_fmt_type(f, base.Type_Id(s.tp.b.items[idx]), depth + 1) &&
			base.push_byte(f.out, '>')
	case .Handler:
		ed := s.eff_defs.items[s.tp.a.items[idx]]
		ok := base.push_string(f.out, "Handler<") &&
			base.push_string(f.out, sema.get_sym_text(s, ed.name))
		ok = ok && rich_fmt_type_args(f, sema.get_handler_args(&s.tp, ty), depth + 1)
		return ok && base.push_byte(f.out, '>')
	case .Fail_Set:
		return rich_fmt_fail_set(f, ty, depth)
	case .Error_Union:
		return base.push_string(f.out, "Error")
	case .App:
		return base.push_string(f.out, "Unit")
	case .Invalid, .Prim_Unit, .Prim_Never, .Prim_Bool, .Prim_Int, .Prim_Float, .Prim_String,
		.Prim_Bytes, .Int_Lit_Poly, .Var, .Link, .Gen, .Rigid, .Range, .Semaphore:
		unreachable()
	}
	unreachable()
}

@(private = "file")
rich_fmt_type :: proc(f: ^Rich_Fmt, raw_ty: base.Type_Id, depth: u32) -> bool {
	if raw_ty == base.INVALID_TYPE || depth >= 64 {
		return base.push_string(f.out, "Unit")
	}
	s := f.s
	ty := sema.resolve_type_root(&s.tp, raw_ty)
	idx := u32(ty)
	k := s.tp.kinds.items[idx]
	switch k {
	case .Invalid, .Prim_Unit:
		return base.push_string(f.out, "Unit")
	case .Prim_Never:
		return base.push_string(f.out, "Never")
	case .Prim_Bool:
		return base.push_string(f.out, "Bool")
	case .Prim_Int, .Int_Lit_Poly:
		return base.push_string(f.out, "Int")
	case .Prim_Float:
		return base.push_string(f.out, "Float")
	case .Prim_String:
		return base.push_string(f.out, "String")
	case .Prim_Bytes:
		return base.push_string(f.out, "Bytes")
	case .Range:
		return base.push_string(f.out, "Range")
	case .Semaphore:
		return base.push_string(f.out, "Semaphore")
	case .Var, .Gen, .Rigid:
		key := (u64(k) << 32) | u64(s.tp.a.items[idx] if k == .Gen else idx)
		vidx := rich_intern_var(f, &f.ty_vars, key)
		rich_record_var_abils(f, ty, vidx)
		return rich_push_ty_var(f.out, vidx)
	case .Link:
		return rich_fmt_type(f, base.Type_Id(s.tp.a.items[idx]), depth + 1)
	case .App, .Fn, .Tuple, .Record, .Variant, .Distinct, .Option, .List, .Vector, .Map, .Ref,
		.Handler, .Error_Union, .Fail_Set, .Fiber, .Channel, .Opaque_Extern:
		return rich_fmt_compound(f, ty, k, depth)
	}
	unreachable()
}

@(private = "file")
rich_fmt_where :: proc(f: ^Rich_Fmt) -> bool {
	cs := sema.buf_slice(&f.constraints)
	if len(cs) == 0 {
		return true
	}
	ok := base.push_string(f.out, " where ")
	for c, i in cs {
		if i > 0 {
			ok = ok && base.push_string(f.out, ", ")
		}
		aname := sema.get_sym_text(f.s, f.s.abil_defs.items[u32(c.abil_def)].name)
		ok = ok && rich_push_ty_var(f.out, c.var_idx) && base.push_string(f.out, ": ") &&
			base.push_string(f.out, aname)
	}
	return ok
}

@(private = "package")
format_rich_type :: proc(
	s: ^sema.Sema,
	ty: base.Type_Id,
	out: ^base.Byte_Builder,
	scratch: mem.Allocator,
) -> bool {
	f: Rich_Fmt
	rich_fmt_init(&f, s, out, scratch)
	defer rich_fmt_destroy(&f)
	return rich_fmt_type(&f, ty, 0)
}

@(private = "package")
format_rich_fn_sig :: proc(
	s: ^sema.Sema,
	fn_id: sema.Fn_Def_Id,
	out: ^base.Byte_Builder,
	scratch: mem.Allocator,
) -> bool {
	if u32(fn_id) == 0 || u32(fn_id) >= s.fn_defs.count {
		return false
	}
	fd := s.fn_defs.items[u32(fn_id)]
	f: Rich_Fmt
	rich_fmt_init(&f, s, out, scratch)
	defer rich_fmt_destroy(&f)
	ok := base.push_string(out, "fn ")
	if fd.recv_type_name != base.INVALID_STR {
		ok = ok && base.push_string(out, sema.get_sym_text(s, fd.recv_type_name)) &&
			base.push_byte(out, '.')
	}
	ok = ok && base.push_string(out, sema.get_sym_text(s, fd.name)) &&
		base.push_string(out, " : ") && rich_fmt_type(&f, fd.fn_type, 0)
	return ok && rich_fmt_where(&f)
}

@(private = "package")
format_module_sigs :: proc(s: ^sema.Sema, out: ^base.Byte_Builder, scratch: mem.Allocator) -> bool {
	for i := u32(1); i < s.fn_defs.count; i += 1 {
		fd := s.fn_defs.items[i]
		if fd.is_imported || fd.is_synth_default {
			continue
		}
		if format_rich_fn_sig(s, fd.id, out, scratch) {
			if !base.push_byte(out, '\n') {
				return false
			}
		}
	}
	return true
}

@(private = "file")
extract_eff_names :: proc(ht: ^Hover_Table, eff_es: []sema.Row_Entry) -> []string {
	if len(eff_es) == 0 {
		return nil
	}
	arr, err := make([]string, len(eff_es), ht.scratch)
	if err != nil {
		return nil
	}
	bb: base.Byte_Builder
	base.builder_init(&bb, ht.scratch)
	defer base.builder_destroy(&bb)
	for e, i in eff_es {
		base.reset(&bb)
		_ = base.push_string(&bb, sema.get_sym_text(ht.s, e.label_sym))
		if sema.resolve_lin_root(&ht.s.tp, e.lin) == sema.LIN_ONE {
			_ = base.push_string(&bb, "\xc2\xb9")
		}
		arr[i] = clone_str(ht.scratch, base.get_builder_string(&bb))
	}
	return arr
}

@(private = "file")
extract_err_names :: proc(ht: ^Hover_Table, err_es: []sema.Row_Entry) -> []string {
	active: u32 = 0
	for e in err_es {
		if _, ok := resolve_active_err_payload(ht.s, e.payload); ok {
			active += 1
		}
	}
	if active == 0 {
		return nil
	}
	arr, err := make([]string, int(active), ht.scratch)
	if err != nil {
		return nil
	}
	bb: base.Byte_Builder
	base.builder_init(&bb, ht.scratch)
	defer base.builder_destroy(&bb)
	pos: u32 = 0
	for e in err_es {
		pt, ok := resolve_active_err_payload(ht.s, e.payload)
		if !ok {
			continue
		}
		base.reset(&bb)
		_ = base.push_string(&bb, "Fail<")
		_ = format_rich_type(ht.s, pt, &bb, ht.scratch)
		_ = base.push_byte(&bb, '>')
		arr[pos] = clone_str(ht.scratch, base.get_builder_string(&bb))
		pos += 1
	}
	return arr[:pos]
}

@(private = "file")
extract_row_effs_and_errs :: proc(
	ht: ^Hover_Table,
	eff_row: base.Row_Id,
	err_row: base.Row_Id,
) -> ([]string, []string) {
	s := ht.s
	eff_es, err_es: sema.Dyn_Buf(sema.Row_Entry)
	sema.buf_init(&eff_es, 32)
	sema.buf_init(&err_es, 32)
	defer sema.buf_destroy(&eff_es, ht.scratch)
	defer sema.buf_destroy(&err_es, ht.scratch)
	if eff_row != base.INVALID_ROW {
		_, _, _ = sema.flatten_row(&s.uc, eff_row, &eff_es)
	}
	if err_row != base.INVALID_ROW {
		_, _, _ = sema.flatten_row(&s.uc, err_row, &err_es)
	}
	return extract_eff_names(ht, sema.buf_slice(&eff_es)),
		extract_err_names(ht, sema.buf_slice(&err_es))
}

@(private = "file")
only_spaces_and_single_nl :: proc(src: string, start: u32, end: u32) -> bool {
	if end < start || int(end) > len(src) {
		return false
	}
	nl_cnt: u32 = 0
	for i := start; i < end; i += 1 {
		ch := src[i]
		if ch == '\n' {
			nl_cnt += 1
			if nl_cnt > 1 {
				return false
			}
		} else if ch != ' ' && ch != '\t' && ch != '\r' {
			return false
		}
	}
	return true
}

@(private = "file")
extract_doc_comment :: proc(ht: ^Hover_Table, decl_span: base.Byte_Span) -> string {
	if ht.ast_mod == nil || decl_span.start_bytes == 0 {
		return ""
	}
	trivia := ast.ast_get_trivia(ht.ast_mod)
	if len(trivia) == 0 {
		return ""
	}
	lo := 0
	hi := len(trivia)
	for lo < hi {
		mid := lo + (hi - lo) / 2
		if trivia[mid].span.end_bytes <= decl_span.start_bytes {
			lo = mid + 1
		} else {
			hi = mid
		}
	}
	last_idx := lo - 1
	if last_idx < 0 || trivia[last_idx].kind != .Doc_Comment {
		return ""
	}
	if !only_spaces_and_single_nl(ht.source, trivia[last_idx].span.end_bytes, decl_span.start_bytes) {
		return ""
	}
	first_idx := last_idx
	for first_idx > 0 && trivia[first_idx - 1].kind == .Doc_Comment {
		if !only_spaces_and_single_nl(
			ht.source, trivia[first_idx - 1].span.end_bytes, trivia[first_idx].span.start_bytes,
		) {
			break
		}
		first_idx -= 1
	}
	bb: base.Byte_Builder
	base.builder_init(&bb, ht.scratch)
	defer base.builder_destroy(&bb)
	for i := first_idx; i <= last_idx; i += 1 {
		if i > first_idx {
			_ = base.push_byte(&bb, '\n')
		}
		sp := trivia[i].span
		txt := ht.source[sp.start_bytes:sp.end_bytes]
		if len(txt) >= 3 && txt[:3] == "---" {
			txt = txt[3:]
			if len(txt) > 0 && txt[0] == ' ' {
				txt = txt[1:]
			}
		}
		_ = base.push_string(&bb, txt)
	}
	return clone_str(ht.scratch, base.get_builder_string(&bb))
}

@(private = "file")
find_hover_key :: proc(ht: ^Hover_Table, key: Hover_Key) -> (i32, bool) {
	for k, i in sema.buf_slice(&ht.keys) {
		if k.kind == key.kind && k.a == key.a && k.b == key.b && k.text == key.text {
			return i32(i), true
		}
	}
	return -1, false
}

@(private = "file")
push_hover_entry :: proc(ht: ^Hover_Table, key: Hover_Key, entry: Hover_Entry) -> i32 {
	idx, ok0 := sema.buf_push(&ht.entries, ht.scratch, entry)
	_, ok1 := sema.buf_push(&ht.keys, ht.scratch, key)
	if !(ok0 && ok1) {
		return -1
	}
	return i32(idx)
}

@(private = "file")
compute_fn_capability :: proc(
	fd: sema.Fn_Def,
	effects: []string,
	errors: []string,
) -> string {
	fl := fd.effect_flags
	if .One_Shot in fl || .Multi_Shot in fl || .Abortive in fl {
		return "Scoped Control"
	}
	if .Async in fl {
		return "Root Control"
	}
	if .Service in fl {
		return "Service"
	}
	for e in effects {
		if e == "Async" || e == "Async\xc2\xb9" {
			return "Root Control"
		}
	}
	if len(effects) > 0 {
		return "Service"
	}
	if .Fail in fl || len(errors) > 0 {
		return "Scoped Control"
	}
	return "Pure"
}

@(private = "package")
intern_hover_fn :: proc(ht: ^Hover_Table, fn_id: sema.Fn_Def_Id) -> i32 {
	if !ht.has_sema || u32(fn_id) == 0 || u32(fn_id) >= ht.s.fn_defs.count {
		return -1
	}
	key := Hover_Key{kind = .Fn_Def, a = u32(fn_id)}
	if existing, ok := find_hover_key(ht, key); ok {
		return existing
	}
	s := ht.s
	fd := s.fn_defs.items[u32(fn_id)]
	bb: base.Byte_Builder
	base.builder_init(&bb, ht.scratch)
	defer base.builder_destroy(&bb)
	name_str := sema.get_sym_text(s, fd.name)
	if fd.recv_type_name != base.INVALID_STR {
		_ = base.push_string(&bb, sema.get_sym_text(s, fd.recv_type_name))
		_ = base.push_byte(&bb, '.')
		_ = base.push_string(&bb, name_str)
		name_str = clone_str(ht.scratch, base.get_builder_string(&bb))
	}
	base.reset(&bb)
	_ = format_rich_fn_sig(s, fn_id, &bb, ht.scratch)
	sig_str := clone_str(ht.scratch, base.get_builder_string(&bb))
	base.reset(&bb)
	_ = format_rich_type(s, fd.fn_type, &bb, ht.scratch)
	type_str := clone_str(ht.scratch, base.get_builder_string(&bb))
	eff_r, err_r := sema.ROW_EMPTY_EFF, sema.ROW_EMPTY_ERR
	rfn := sema.resolve_type_root(&s.tp, fd.fn_type)
	if rfn != base.INVALID_TYPE && s.tp.kinds.items[u32(rfn)] == .Fn {
		fdesc := sema.get_fn_desc(&s.tp, rfn)
		eff_r = fdesc.effect_row
		err_r = fdesc.error_row
	}
	effs, errs := extract_row_effs_and_errs(ht, eff_r, err_r)
	cap_str := compute_fn_capability(fd, effs, errs)
	kind_str := "method" if fd.is_method else "fn"
	doc_str := extract_doc_comment(ht, fd.span)
	def_line := offset_to_line_1based(ht.line_starts, fd.span.start_bytes)
	return push_hover_entry(ht, key, Hover_Entry{
		name = name_str, kind = kind_str, signature = sig_str, type_str = type_str,
		effects = effs, errors = errs, capability = cap_str, doc = doc_str, def_line = def_line,
	})
}

@(private = "file")
format_ctor_summary :: proc(
	s: ^sema.Sema,
	cd: sema.Ctor_Def,
	out: ^base.Byte_Builder,
	scratch: mem.Allocator,
) {
	_ = base.push_string(out, sema.get_sym_text(s, cd.name))
	if cd.fields_len > 0 {
		_ = base.push_byte(out, '(')
		for f := u32(0); f < u32(cd.fields_len); f += 1 {
			if f > 0 {
				_ = base.push_string(out, ", ")
			}
			cf := s.field_defs.items[cd.fields_start + f]
			if cd.has_named_fields && cf.name != base.INVALID_STR {
				_ = base.push_string(out, sema.get_sym_text(s, cf.name))
				_ = base.push_string(out, ": ")
			}
			_ = format_rich_type(s, cf.type_id, out, scratch)
		}
		_ = base.push_byte(out, ')')
	}
}

@(private = "file")
format_type_def_sig :: proc(
	s: ^sema.Sema,
	td: sema.Type_Def,
	out: ^base.Byte_Builder,
	scratch: mem.Allocator,
) {
	prefix := "type "
	if td.kind == .Struct {
		prefix = "struct "
	} else if td.kind == .Variant {
		prefix = "enum "
	}
	_ = base.push_string(out, prefix)
	_ = base.push_string(out, sema.get_sym_text(s, td.name))
	if td.tparams_len > 0 {
		_ = base.push_byte(out, '<')
		for i := u32(0); i < u32(td.tparams_len); i += 1 {
			if i > 0 {
				_ = base.push_string(out, ", ")
			}
			_ = base.push_string(out, sema.get_sym_text(s, s.tparam_syms.items[td.tparams_start + i]))
		}
		_ = base.push_byte(out, '>')
	}
	switch td.kind {
	case .Alias:
		_ = base.push_string(out, " = ")
		_ = format_rich_type(s, td.underlying_type, out, scratch)
	case .Distinct:
		_ = base.push_string(out, " = distinct ")
		_ = format_rich_type(s, td.underlying_type, out, scratch)
	case .Record, .Struct:
		_ = base.push_string(out, " = { " if td.kind == .Record else " { ")
		for i := u32(0); i < u32(td.fields_len); i += 1 {
			if i > 0 {
				_ = base.push_string(out, ", ")
			}
			fd := s.field_defs.items[td.fields_start + i]
			_ = base.push_string(out, sema.get_sym_text(s, fd.name))
			_ = base.push_string(out, ": ")
			_ = format_rich_type(s, fd.type_id, out, scratch)
		}
		_ = base.push_string(out, " }")
	case .Variant:
		_ = base.push_string(out, " { ")
		for i := u32(0); i < u32(td.ctors_len); i += 1 {
			if i > 0 {
				_ = base.push_string(out, " | ")
			}
			format_ctor_summary(s, s.ctor_defs.items[td.ctors_start + i], out, scratch)
		}
		_ = base.push_string(out, " }")
	case .Opaque_Extern, .Invalid:
	}
}

@(private = "package")
intern_hover_type :: proc(ht: ^Hover_Table, td_id: sema.Type_Def_Id) -> i32 {
	if !ht.has_sema || u32(td_id) == 0 || u32(td_id) >= ht.s.type_defs.count {
		return -1
	}
	td := ht.s.type_defs.items[u32(td_id)]
	if td.is_builtin {
		return intern_hover_builtin(ht, sema.get_sym_text(ht.s, td.name))
	}
	key := Hover_Key{kind = .Type_Def, a = u32(td_id)}
	if existing, ok := find_hover_key(ht, key); ok {
		return existing
	}
	bb: base.Byte_Builder
	base.builder_init(&bb, ht.scratch)
	defer base.builder_destroy(&bb)
	format_type_def_sig(ht.s, td, &bb, ht.scratch)
	sig_str := clone_str(ht.scratch, base.get_builder_string(&bb))
	name_str := sema.get_sym_text(ht.s, td.name)
	cap_str := "Affine" if td.is_affine else ""
	doc_str := extract_doc_comment(ht, td.span)
	def_line := offset_to_line_1based(ht.line_starts, td.span.start_bytes)
	kind_str := "type"
	if td.kind == .Struct {
		kind_str = "struct"
	} else if td.kind == .Variant {
		kind_str = "enum"
	}
	return push_hover_entry(ht, key, Hover_Entry{
		name = name_str, kind = kind_str, signature = sig_str, type_str = name_str,
		capability = cap_str, doc = doc_str, def_line = def_line,
	})
}

@(private = "package")
intern_hover_ctor :: proc(ht: ^Hover_Table, ctor_id: sema.Ctor_Def_Id) -> i32 {
	if !ht.has_sema || u32(ctor_id) == 0 || u32(ctor_id) >= ht.s.ctor_defs.count {
		return -1
	}
	key := Hover_Key{kind = .Ctor_Def, a = u32(ctor_id)}
	if existing, ok := find_hover_key(ht, key); ok {
		return existing
	}
	s := ht.s
	cd := s.ctor_defs.items[u32(ctor_id)]
	owner := s.type_defs.items[u32(cd.owner_type)]
	cname := sema.get_sym_text(s, cd.name)
	oname := sema.get_sym_text(s, owner.name)
	bb: base.Byte_Builder
	base.builder_init(&bb, ht.scratch)
	defer base.builder_destroy(&bb)
	_ = base.push_string(&bb, cname)
	if cd.fields_len > 0 {
		_ = base.push_byte(&bb, '(')
		for i := u32(0); i < u32(cd.fields_len); i += 1 {
			if i > 0 {
				_ = base.push_string(&bb, ", ")
			}
			cf := s.field_defs.items[cd.fields_start + i]
			if cd.has_named_fields && cf.name != base.INVALID_STR {
				_ = base.push_string(&bb, sema.get_sym_text(s, cf.name))
				_ = base.push_string(&bb, ": ")
			}
			_ = format_rich_type(s, cf.type_id, &bb, ht.scratch)
		}
		_ = base.push_string(&bb, ") -> ")
		_ = base.push_string(&bb, oname)
	} else {
		_ = base.push_string(&bb, " : ")
		_ = base.push_string(&bb, oname)
	}
	sig_str := clone_str(ht.scratch, base.get_builder_string(&bb))
	cap_str := "Affine" if owner.is_affine else "Pure"
	doc_str := extract_doc_comment(ht, cd.span)
	def_line := offset_to_line_1based(ht.line_starts, cd.span.start_bytes) if !owner.is_builtin else 0
	return push_hover_entry(ht, key, Hover_Entry{
		name = cname, kind = "ctor", signature = sig_str, type_str = oname,
		capability = cap_str, doc = doc_str, def_line = def_line,
	})
}

@(private = "file")
effect_cap_class :: proc(s: ^sema.Sema, eff_id: sema.Eff_Def_Id) -> string {
	if eff_id == s.eff_async_id || eff_id == s.eff_spawn_id {
		return "Root Control"
	}
	if eff_id == s.eff_fail_id || eff_id == s.eff_escape_id {
		return "Scoped Control"
	}
	for i := u32(1); i < s.hdl_defs.count; i += 1 {
		hd := s.hdl_defs.items[i]
		if hd.target_eff == eff_id && hd.cap_class == .Scoped_Control {
			return "Scoped Control"
		}
	}
	for b in sema.buf_slice(&s.handle_binds) {
		if b.eff_def == eff_id && b.cap_class == .Scoped_Control {
			return "Scoped Control"
		}
	}
	return "Service"
}

@(private = "package")
intern_hover_eff :: proc(ht: ^Hover_Table, eff_id: sema.Eff_Def_Id) -> i32 {
	if !ht.has_sema || u32(eff_id) == 0 || u32(eff_id) >= ht.s.eff_defs.count {
		return -1
	}
	ed := ht.s.eff_defs.items[u32(eff_id)]
	if ed.is_builtin {
		return intern_hover_builtin(ht, sema.get_sym_text(ht.s, ed.name))
	}
	key := Hover_Key{kind = .Eff_Def, a = u32(eff_id)}
	if existing, ok := find_hover_key(ht, key); ok {
		return existing
	}
	s := ht.s
	ename := sema.get_sym_text(s, ed.name)
	bb: base.Byte_Builder
	base.builder_init(&bb, ht.scratch)
	defer base.builder_destroy(&bb)
	_ = base.push_string(&bb, "effect ")
	_ = base.push_string(&bb, ename)
	if ed.ops_len > 0 {
		_ = base.push_string(&bb, " { ")
		for i := u32(0); i < u32(ed.ops_len); i += 1 {
			if i > 0 {
				_ = base.push_string(&bb, ", ")
			}
			op := s.eff_ops.items[ed.ops_start + i]
			_ = base.push_string(&bb, sema.get_sym_text(s, op.name))
			_ = base.push_string(&bb, "(...)")
		}
		_ = base.push_string(&bb, " }")
	}
	sig_str := clone_str(ht.scratch, base.get_builder_string(&bb))
	eff_arr := make([]string, 1, ht.scratch)
	eff_sl: []string
	if eff_arr != nil {
		eff_arr[0] = ename
		eff_sl = eff_arr
	}
	return push_hover_entry(ht, key, Hover_Entry{
		name = ename, kind = "effect", signature = sig_str, type_str = ename,
		effects = eff_sl, capability = effect_cap_class(s, eff_id),
		doc = extract_doc_comment(ht, ed.span),
		def_line = offset_to_line_1based(ht.line_starts, ed.span.start_bytes),
	})
}

@(private = "package")
intern_hover_eff_op :: proc(ht: ^Hover_Table, eff_id: sema.Eff_Def_Id, op_idx: u32) -> i32 {
	if !ht.has_sema || u32(eff_id) == 0 || u32(eff_id) >= ht.s.eff_defs.count {
		return -1
	}
	ed := ht.s.eff_defs.items[u32(eff_id)]
	if op_idx >= u32(ed.ops_len) {
		return intern_hover_eff(ht, eff_id)
	}
	key := Hover_Key{kind = .Eff_Op, a = u32(eff_id), b = op_idx}
	if existing, ok := find_hover_key(ht, key); ok {
		return existing
	}
	s := ht.s
	op := s.eff_ops.items[ed.ops_start + op_idx]
	ename := sema.get_sym_text(s, ed.name)
	oname := sema.get_sym_text(s, op.name)
	bb: base.Byte_Builder
	base.builder_init(&bb, ht.scratch)
	defer base.builder_destroy(&bb)
	_ = base.push_string(&bb, ename)
	_ = base.push_byte(&bb, '.')
	_ = base.push_string(&bb, oname)
	full_name := clone_str(ht.scratch, base.get_builder_string(&bb))
	base.reset(&bb)
	_ = base.push_byte(&bb, '(')
	for i := u32(0); i < u32(op.params_len); i += 1 {
		if i > 0 {
			_ = base.push_string(&bb, ", ")
		}
		_ = format_rich_type(s, s.eff_op_params.items[op.params_start + i], &bb, ht.scratch)
	}
	_ = base.push_string(&bb, ") -> ")
	_ = format_rich_type(s, op.ret_type, &bb, ht.scratch)
	f: Rich_Fmt
	rich_fmt_init(&f, s, &bb, ht.scratch)
	_ = rich_fmt_eff_and_err_rows(&f, op.effect_row, op.error_row, 0)
	rich_fmt_destroy(&f)
	type_str := clone_str(ht.scratch, base.get_builder_string(&bb))
	base.reset(&bb)
	_ = base.push_string(&bb, full_name)
	_ = base.push_string(&bb, " : ")
	_ = base.push_string(&bb, type_str)
	sig_str := clone_str(ht.scratch, base.get_builder_string(&bb))
	op_effs, op_errs := extract_row_effs_and_errs(ht, op.effect_row, op.error_row)
	effs := prepend_unique_str(ht.scratch, ename, op_effs)
	return push_hover_entry(ht, key, Hover_Entry{
		name = full_name, kind = "effect_op", signature = sig_str, type_str = type_str,
		effects = effs, errors = op_errs, capability = effect_cap_class(s, eff_id),
		doc = extract_doc_comment(ht, ed.span),
		def_line = offset_to_line_1based(ht.line_starts, ed.span.start_bytes),
	})
}

@(private = "file")
prepend_unique_str :: proc(alloc: mem.Allocator, head: string, tail: []string) -> []string {
	for t in tail {
		if t == head {
			return tail
		}
	}
	out, err := make([]string, len(tail) + 1, alloc)
	if err != nil {
		return tail
	}
	out[0] = head
	for t, i in tail {
		out[i + 1] = t
	}
	return out
}

@(private = "package")
intern_hover_hdl :: proc(ht: ^Hover_Table, hdl_id: sema.Hdl_Def_Id) -> i32 {
	if !ht.has_sema || u32(hdl_id) == 0 || u32(hdl_id) >= ht.s.hdl_defs.count {
		return -1
	}
	key := Hover_Key{kind = .Hdl_Def, a = u32(hdl_id)}
	if existing, ok := find_hover_key(ht, key); ok {
		return existing
	}
	s := ht.s
	hd := s.hdl_defs.items[u32(hdl_id)]
	hname := sema.get_sym_text(s, hd.name)
	bb: base.Byte_Builder
	base.builder_init(&bb, ht.scratch)
	defer base.builder_destroy(&bb)
	_ = base.push_string(&bb, "handler ")
	_ = base.push_string(&bb, hname)
	if hd.params_len > 0 {
		_ = base.push_byte(&bb, '(')
		for i := u32(0); i < u32(hd.params_len); i += 1 {
			if i > 0 {
				_ = base.push_string(&bb, ", ")
			}
			lsym := s.fn_param_locals.items[hd.params_start + i]
			loc := s.locals.items[u32(lsym)]
			_ = base.push_string(&bb, sema.get_sym_text(s, loc.name))
			_ = base.push_string(&bb, ": ")
			_ = format_rich_type(s, loc.type_id, &bb, ht.scratch)
		}
		_ = base.push_byte(&bb, ')')
	}
	tname := ""
	if u32(hd.target_eff) > 0 && u32(hd.target_eff) < s.eff_defs.count {
		tname = sema.get_sym_text(s, s.eff_defs.items[u32(hd.target_eff)].name)
		_ = base.push_string(&bb, ": ")
		_ = base.push_string(&bb, tname)
	}
	sig_str := clone_str(ht.scratch, base.get_builder_string(&bb))
	base.reset(&bb)
	_ = base.push_string(&bb, "Handler<")
	_ = base.push_string(&bb, tname if len(tname) > 0 else "Effect")
	_ = base.push_byte(&bb, '>')
	type_str := clone_str(ht.scratch, base.get_builder_string(&bb))
	effs, errs := extract_row_effs_and_errs(ht, hd.req_eff_row, hd.req_err_row)
	cap_str := "Scoped Control" if hd.cap_class == .Scoped_Control else "Service"
	return push_hover_entry(ht, key, Hover_Entry{
		name = hname, kind = "handler", signature = sig_str, type_str = type_str,
		effects = effs, errors = errs, capability = cap_str,
		doc = extract_doc_comment(ht, hd.span),
		def_line = offset_to_line_1based(ht.line_starts, hd.span.start_bytes),
	})
}

@(private = "package")
intern_hover_abil :: proc(ht: ^Hover_Table, abil_id: sema.Abil_Def_Id) -> i32 {
	if !ht.has_sema || u32(abil_id) == 0 || u32(abil_id) >= ht.s.abil_defs.count {
		return -1
	}
	ad := ht.s.abil_defs.items[u32(abil_id)]
	if ad.is_builtin {
		return intern_hover_builtin(ht, sema.get_sym_text(ht.s, ad.name))
	}
	key := Hover_Key{kind = .Abil_Def, a = u32(abil_id)}
	if existing, ok := find_hover_key(ht, key); ok {
		return existing
	}
	s := ht.s
	aname := sema.get_sym_text(s, ad.name)
	bb: base.Byte_Builder
	base.builder_init(&bb, ht.scratch)
	defer base.builder_destroy(&bb)
	_ = base.push_string(&bb, "trait ")
	_ = base.push_string(&bb, aname)
	if ad.methods_len > 0 {
		_ = base.push_string(&bb, " { ")
		for i := u32(0); i < u32(ad.methods_len); i += 1 {
			if i > 0 {
				_ = base.push_string(&bb, "; ")
			}
			md := s.abil_methods.items[ad.methods_start + i]
			_ = base.push_string(&bb, "fn ")
			_ = base.push_string(&bb, sema.get_sym_text(s, md.name))
			_ = base.push_string(&bb, "(self")
			for p := u32(1); p < u32(md.params_len); p += 1 {
				_ = base.push_string(&bb, ", ")
				_ = format_rich_type(s, s.abil_method_ps.items[md.params_start + p], &bb, ht.scratch)
			}
			_ = base.push_string(&bb, ") -> ")
			_ = format_rich_type(s, md.ret_type, &bb, ht.scratch)
		}
		_ = base.push_string(&bb, " }")
	}
	sig_str := clone_str(ht.scratch, base.get_builder_string(&bb))
	return push_hover_entry(ht, key, Hover_Entry{
		name = aname, kind = "trait", signature = sig_str, type_str = aname,
		doc = extract_doc_comment(ht, ad.span),
		def_line = offset_to_line_1based(ht.line_starts, ad.span.start_bytes),
	})
}

@(private = "package")
intern_hover_local :: proc(ht: ^Hover_Table, lsym: sema.Local_Sym) -> i32 {
	if !ht.has_sema || u32(lsym) == 0 || u32(lsym) >= ht.s.locals.count {
		return -1
	}
	key := Hover_Key{kind = .Local_Sym, a = u32(lsym)}
	if existing, ok := find_hover_key(ht, key); ok {
		return existing
	}
	s := ht.s
	loc := s.locals.items[u32(lsym)]
	lname := sema.get_sym_text(s, loc.name)
	bb: base.Byte_Builder
	base.builder_init(&bb, ht.scratch)
	defer base.builder_destroy(&bb)
	_ = format_rich_type(s, loc.type_id, &bb, ht.scratch)
	type_str := clone_str(ht.scratch, base.get_builder_string(&bb))
	base.reset(&bb)
	_ = base.push_string(&bb, lname)
	_ = base.push_string(&bb, " : ")
	_ = base.push_string(&bb, type_str)
	sig_str := clone_str(ht.scratch, base.get_builder_string(&bb))
	cap_str := ""
	if loc.is_affine || sema.type_is_affine(s, loc.type_id) {
		cap_str = "Affine"
	} else if loc.is_scoped_cap || loc.is_escape_exit || loc.is_resume_param {
		cap_str = "Scoped Control"
	}
	kind_str := "param" if loc.is_param else "var"
	return push_hover_entry(ht, key, Hover_Entry{
		name = lname, kind = kind_str, signature = sig_str, type_str = type_str,
		capability = cap_str,
		def_line = offset_to_line_1based(ht.line_starts, loc.span.start_bytes),
	})
}

@(private = "package")
intern_hover_bind :: proc(ht: ^Hover_Table, bd_id: sema.Bind_Def_Id) -> i32 {
	if !ht.has_sema || u32(bd_id) == 0 || u32(bd_id) >= ht.s.bind_defs.count {
		return -1
	}
	key := Hover_Key{kind = .Bind_Def, a = u32(bd_id)}
	if existing, ok := find_hover_key(ht, key); ok {
		return existing
	}
	s := ht.s
	bd := s.bind_defs.items[u32(bd_id)]
	bname := sema.get_sym_text(s, bd.name)
	bb: base.Byte_Builder
	base.builder_init(&bb, ht.scratch)
	defer base.builder_destroy(&bb)
	_ = format_rich_type(s, bd.type_id, &bb, ht.scratch)
	type_str := clone_str(ht.scratch, base.get_builder_string(&bb))
	base.reset(&bb)
	_ = base.push_string(&bb, bname)
	_ = base.push_string(&bb, " : ")
	_ = base.push_string(&bb, type_str)
	sig_str := clone_str(ht.scratch, base.get_builder_string(&bb))
	cap_str := "Affine" if sema.type_is_affine(s, bd.type_id) else ""
	return push_hover_entry(ht, key, Hover_Entry{
		name = bname, kind = "var", signature = sig_str, type_str = type_str,
		capability = cap_str, doc = extract_doc_comment(ht, bd.span),
		def_line = offset_to_line_1based(ht.line_starts, bd.span.start_bytes),
	})
}

@(private = "package")
intern_hover_type_field :: proc(
	ht: ^Hover_Table,
	td_id: sema.Type_Def_Id,
	field_idx: u32,
	def_span: base.Byte_Span,
) -> i32 {
	if !ht.has_sema || u32(td_id) == 0 || u32(td_id) >= ht.s.type_defs.count {
		return -1
	}
	td := ht.s.type_defs.items[u32(td_id)]
	f_start := td.fields_start
	f_len := u32(td.fields_len)
	if f_len == 0 && td.is_single_ctor_rec && td.ctors_len == 1 {
		cd := ht.s.ctor_defs.items[td.ctors_start]
		f_start = cd.fields_start
		f_len = u32(cd.fields_len)
	}
	if field_idx >= f_len {
		return -1
	}
	key := Hover_Key{kind = .Type_Field, a = u32(td_id), b = field_idx}
	if existing, ok := find_hover_key(ht, key); ok {
		return existing
	}
	s := ht.s
	fd := s.field_defs.items[f_start + field_idx]
	fname := sema.get_sym_text(s, fd.name)
	tname := sema.get_sym_text(s, td.name)
	bb: base.Byte_Builder
	base.builder_init(&bb, ht.scratch)
	defer base.builder_destroy(&bb)
	_ = format_rich_type(s, fd.type_id, &bb, ht.scratch)
	type_str := clone_str(ht.scratch, base.get_builder_string(&bb))
	base.reset(&bb)
	_ = base.push_string(&bb, tname)
	_ = base.push_byte(&bb, '.')
	_ = base.push_string(&bb, fname)
	_ = base.push_string(&bb, " : ")
	_ = base.push_string(&bb, type_str)
	sig_str := clone_str(ht.scratch, base.get_builder_string(&bb))
	sp := def_span if def_span.end_bytes > def_span.start_bytes else td.span
	return push_hover_entry(ht, key, Hover_Entry{
		name = fname, kind = "field", signature = sig_str, type_str = type_str,
		doc = extract_doc_comment(ht, sp),
		def_line = offset_to_line_1based(ht.line_starts, sp.start_bytes),
	})
}

@(private = "package")
intern_hover_struct_field :: proc(
	ht: ^Hover_Table,
	name: string,
	field_ty: base.Type_Id,
	def_line: u32,
) -> i32 {
	if len(name) == 0 {
		return -1
	}
	type_str := ""
	if ht.has_sema && field_ty != base.INVALID_TYPE {
		bb: base.Byte_Builder
		base.builder_init(&bb, ht.scratch)
		defer base.builder_destroy(&bb)
		_ = format_rich_type(ht.s, field_ty, &bb, ht.scratch)
		type_str = clone_str(ht.scratch, base.get_builder_string(&bb))
	}
	bb2: base.Byte_Builder
	base.builder_init(&bb2, ht.scratch)
	defer base.builder_destroy(&bb2)
	_ = base.push_string(&bb2, name)
	if len(type_str) > 0 {
		_ = base.push_string(&bb2, " : ")
		_ = base.push_string(&bb2, type_str)
	}
	sig_str := clone_str(ht.scratch, base.get_builder_string(&bb2))
	key := Hover_Key{kind = .Struct_Field, text = sig_str}
	if existing, ok := find_hover_key(ht, key); ok {
		return existing
	}
	return push_hover_entry(ht, key, Hover_Entry{
		name = clone_str(ht.scratch, name), kind = "field", signature = sig_str,
		type_str = type_str, def_line = def_line,
	})
}

@(private = "file")
find_builtin_doc :: proc(name: string) -> (Builtin_Doc, bool) {
	docs := BUILTIN_DOCS
	for d in docs {
		if d.name == name {
			return d, true
		}
	}
	return {}, false
}

@(private = "package")
intern_hover_builtin :: proc(ht: ^Hover_Table, name: string) -> i32 {
	doc, found := find_builtin_doc(name)
	if !found {
		return -1
	}
	key := Hover_Key{kind = .Builtin_Name, text = doc.name}
	if existing, ok := find_hover_key(ht, key); ok {
		return existing
	}
	eff_sl: []string
	if len(doc.effects) > 0 {
		arr, err := make([]string, 1, ht.scratch)
		if err == nil {
			arr[0] = doc.effects
			eff_sl = arr
		}
	}
	err_sl: []string
	if len(doc.errors) > 0 {
		arr, err := make([]string, 1, ht.scratch)
		if err == nil {
			arr[0] = doc.errors
			err_sl = arr
		}
	}
	return push_hover_entry(ht, key, Hover_Entry{
		name = doc.name, kind = doc.kind, signature = doc.signature, type_str = doc.type_str,
		effects = eff_sl, errors = err_sl, capability = doc.capability, doc = doc.doc,
		def_line = 0,
	})
}

@(private = "package")
intern_hover_prelude_method :: proc(
	ht: ^Hover_Table,
	kind: sema.Prelude_Method_Kind,
	method_name: string,
	ret_ty: base.Type_Id,
) -> i32 {
	if kind == .None {
		return -1
	}
	key := Hover_Key{kind = .Prelude_Method, a = u32(kind), b = u32(ret_ty)}
	if existing, ok := find_hover_key(ht, key); ok {
		return existing
	}
	ret_str := "Unit"
	if ht.has_sema && ret_ty != base.INVALID_TYPE {
		bb: base.Byte_Builder
		base.builder_init(&bb, ht.scratch)
		defer base.builder_destroy(&bb)
		_ = format_rich_type(ht.s, ret_ty, &bb, ht.scratch)
		ret_str = clone_str(ht.scratch, base.get_builder_string(&bb))
	}
	bb2: base.Byte_Builder
	base.builder_init(&bb2, ht.scratch)
	defer base.builder_destroy(&bb2)
	_ = base.push_string(&bb2, ".")
	_ = base.push_string(&bb2, method_name)
	_ = base.push_string(&bb2, "(...) -> ")
	_ = base.push_string(&bb2, ret_str)
	sig_str := clone_str(ht.scratch, base.get_builder_string(&bb2))
	is_async := kind == .Chan_Send || kind == .Chan_Receive || kind == .Sem_Hold ||
		kind == .Fiber_Join
	cap_str := "Root Control" if is_async else "Pure"
	eff_sl: []string
	if is_async {
		arr, err := make([]string, 1, ht.scratch)
		if err == nil {
			arr[0] = "Async"
			eff_sl = arr
		}
	}
	return push_hover_entry(ht, key, Hover_Entry{
		name = clone_str(ht.scratch, method_name), kind = "method", signature = sig_str,
		type_str = ret_str, effects = eff_sl, capability = cap_str,
		doc = "Built-in standard library method.",
	})
}

@(private = "file")
write_str_array_json :: proc(out: ^base.Byte_Builder, items: []string) -> bool {
	if !base.push_byte(out, '[') {
		return false
	}
	for s, i in items {
		if i > 0 && !base.push_byte(out, ',') {
			return false
		}
		if !base.push_json_string(out, s) {
			return false
		}
	}
	return base.push_byte(out, ']')
}

@(private = "package")
write_hovers_json :: proc(ht: ^Hover_Table, out: ^base.Byte_Builder) -> bool {
	if !base.push_byte(out, '[') {
		return false
	}
	for h, i in sema.buf_slice(&ht.entries) {
		if i > 0 && !base.push_byte(out, ',') {
			return false
		}
		ok := base.push_string(out, "{\"name\":") && base.push_json_string(out, h.name)
		ok = ok && base.push_string(out, ",\"kind\":") && base.push_json_string(out, h.kind)
		ok = ok && base.push_string(out, ",\"signature\":") &&
			base.push_json_string(out, h.signature)
		ok = ok && base.push_string(out, ",\"type\":") && base.push_json_string(out, h.type_str)
		ok = ok && base.push_string(out, ",\"effects\":") && write_str_array_json(out, h.effects)
		ok = ok && base.push_string(out, ",\"errors\":") && write_str_array_json(out, h.errors)
		ok = ok && base.push_string(out, ",\"capability\":") &&
			base.push_json_string(out, h.capability)
		ok = ok && base.push_string(out, ",\"doc\":") && base.push_json_string(out, h.doc)
		ok = ok && base.push_string(out, ",\"def_line\":") && base.push_u64(out, u64(h.def_line))
		ok = ok && base.push_byte(out, '}')
		if !ok {
			return false
		}
	}
	return base.push_byte(out, ']')
}
