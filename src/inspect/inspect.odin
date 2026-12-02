package inspect

import "core:mem"
import "exp:ast"
import "exp:base"
import "exp:c_backend"
import "exp:core_ir"
import exp_fmt "exp:fmt"
import "exp:incremental"
import "exp:js_backend"
import "exp:lexer"
import "exp:parser"
import "exp:sema"
import "exp:t0"

Inspect_Options :: struct {
	virtual_clock: bool,
	run_t0:        bool,
	emit_c:        bool,
	emit_core_ir:  bool,
}

@(private = "file")
T0_Summary :: struct {
	ran:    bool,
	ok:     bool,
	stdout: string,
	defect: string,
	error:  string,
}

@(private = "file")
Emit_Artifacts :: struct {
	ok:              bool,
	js_buf:          base.Byte_Builder,
	dts_buf:         base.Byte_Builder,
	c_buf:           base.Byte_Builder,
	ir_buf:          base.Byte_Builder,
	runtime_bytes:   u32,
	runtime_helpers: u32,
	t0_res:          T0_Summary,
}

@(private = "file")
find_unit_type_in_builder :: proc(b: ^core_ir.Core_Builder) -> base.Type_Id {
	for i := u32(1); i < b.types_table.count; i += 1 {
		if b.types_table.items[i].kind == .Unit {
			return base.Type_Id(i)
		}
	}
	return base.Type_Id(1)
}

@(private = "file")
has_exported_entry :: proc(b: ^core_ir.Core_Builder, intr: ^base.String_Interner) -> bool {
	s_exp, has_exp := base.find_string(intr, "__exp_main")
	s_main, has_main := base.find_string(intr, "main")
	for i := u32(0); i < b.exports.count; i += 1 {
		ex := b.exports.items[i]
		if ex.kind != .Func {
			continue
		}
		if (has_exp && ex.name == s_exp) || (has_main && ex.name == s_main) {
			return true
		}
	}
	return false
}

@(private = "file")
find_builder_fn :: proc(
	b: ^core_ir.Core_Builder,
	intr: ^base.String_Interner,
	name: string,
) -> (base.Func_Id, bool) {
	sym, ok := base.find_string(intr, name)
	if !ok {
		return base.INVALID_FUNC, false
	}
	for i := u32(1); i < b.funcs.count; i += 1 {
		if b.funcs.items[i].name == sym {
			return b.funcs.items[i].id, true
		}
	}
	return base.INVALID_FUNC, false
}

@(private = "file")
synthesize_tests_entry :: proc(
	b: ^core_ir.Core_Builder,
	intr: ^base.String_Interner,
	scratch: mem.Allocator,
) -> bool {
	unit_ty := find_unit_type_in_builder(b)
	calls, err := make([]base.Core_Id, int(b.tests.count), scratch)
	if err != nil {
		return false
	}
	eff: core_ir.Effect_Flags
	for i := u32(0); i < b.tests.count; i += 1 {
		tfn := b.funcs.items[u32(b.tests.items[i].fn_id)]
		eff |= tfn.effect_flags
		cid, ok := core_ir.emit_call_direct(
			b, tfn.id, nil, nil, unit_ty, {}, tfn.effect_flags, tfn.abi_mode, tfn.span,
		)
		if !ok {
			return false
		}
		calls[i] = cid
	}
	abi := core_ir.compute_abi_mode(eff)
	body := calls[0]
	if b.tests.count > 1 {
		seq_id, s_ok := core_ir.emit_seq(b, calls, unit_ty)
		if !s_ok {
			return false
		}
		body = seq_id
	}
	ename, _ := base.intern_string(intr, "__exp_main")
	efn, r_ok := core_ir.reserve_func(b, ename, unit_ty, eff, abi, {.Is_Exported})
	if !r_ok {
		return false
	}
	core_ir.begin_func_locals(b, efn)
	core_ir.set_func_body(b, efn, body)
	return core_ir.add_export(b, core_ir.Core_Export_Desc{
		name = ename, kind = .Func, func_id = efn,
	})
}

@(private = "file")
prepare_inspect_entry :: proc(
	b: ^core_ir.Core_Builder,
	intr: ^base.String_Interner,
	scratch: mem.Allocator,
) -> (has_named: bool, modified: bool, ok: bool) {
	if has_exported_entry(b, intr) {
		return true, false, true
	}
	if fn_id, found := find_builder_fn(b, intr, "main"); found {
		mfn := &b.funcs.items[u32(fn_id)]
		if mfn.params_len == 0 && mfn.cap_params_len == 0 {
			mfn.flags += {.Is_Exported}
			mname, _ := base.intern_string(intr, "main")
			e_ok := core_ir.add_export(b, core_ir.Core_Export_Desc{
				name = mname, kind = .Func, func_id = fn_id,
			})
			return true, true, e_ok
		}
	}
	if fn_id, found := find_builder_fn(b, intr, "__module_main"); found {
		b.funcs.items[u32(fn_id)].flags += {.Is_Exported}
		ename, _ := base.intern_string(intr, "__exp_main")
		e_ok := core_ir.add_export(b, core_ir.Core_Export_Desc{
			name = ename, kind = .Func, func_id = fn_id,
		})
		return true, true, e_ok
	}
	if b.tests.count > 0 {
		s_ok := synthesize_tests_entry(b, intr, scratch)
		return false, true, s_ok
	}
	return false, false, true
}

@(private = "file")
find_core_entry_fn :: proc(mod: ^core_ir.Core_Module) -> (base.Func_Id, bool) {
	if mod.interner == nil {
		return base.INVALID_FUNC, false
	}
	names := [3]string{"__exp_main", "main", "__module_main"}
	for name in names {
		if sym, ok := base.find_string(mod.interner, name); ok {
			if fn_id, fok := core_ir.find_func_by_name(mod, sym); fok {
				fn := mod.funcs[u32(fn_id)]
				if fn.params_len == 0 && fn.cap_params_len == 0 {
					return fn_id, true
				}
			}
		}
	}
	return base.INVALID_FUNC, false
}

@(private = "file")
format_t0_outcome :: proc(
	mod: ^core_ir.Core_Module,
	t_res: t0.T0_Result,
	stdout_str: string,
	scratch: mem.Allocator,
) -> T0_Summary {
	sum := T0_Summary{ran = true, stdout = stdout_str}
	switch t_res.outcome {
	case .Ok:
		sum.ok = true
	case .Defect:
		bb: base.Byte_Builder
		base.builder_init(&bb, scratch)
		_ = base.push_string(&bb, "DEFECT(")
		_ = base.push_string(&bb, core_ir.DEFECT_KIND_NAMES[t_res.defect_kind])
		_ = base.push_string(&bb, "): ")
		_ = base.push_string(&bb, t_res.defect_msg)
		sum.defect = clone_str(scratch, base.get_builder_string(&bb))
	case .Fuel_Exhausted:
		sum.defect = "DEFECT(fuel_exhausted): evaluation fuel exhausted"
	case .Stack_Overflow:
		sum.defect = "DEFECT(stack_overflow): evaluation stack overflow"
	case .Fail:
		bb: base.Byte_Builder
		base.builder_init(&bb, scratch)
		_ = t0.write_val_show(mod, t_res.error_val, &bb)
		sum.error = clone_str(scratch, base.get_builder_string(&bb))
	}
	return sum
}

@(private = "file")
run_inspect_t0 :: proc(mod: ^core_ir.Core_Module, scratch: mem.Allocator) -> T0_Summary {
	cfg := t0.DEFAULT_T0_CONFIG
	when ODIN_ARCH == .wasm32 {
		cfg.max_steps = 1_000_000
	}
	out_buf: base.Byte_Builder
	base.builder_init(&out_buf, scratch)
	if entry_fn, ok := find_core_entry_fn(mod); ok {
		t_res := t0.t0_eval_module(mod, entry_fn, scratch, &out_buf, scratch, cfg)
		return format_t0_outcome(mod, t_res, base.get_builder_string(&out_buf), scratch)
	}
	if len(mod.tests) > 0 {
		for td in mod.tests {
			t_res := t0.t0_eval_module(mod, td.fn_id, scratch, &out_buf, scratch, cfg)
			if t_res.outcome != .Ok {
				return format_t0_outcome(mod, t_res, base.get_builder_string(&out_buf), scratch)
			}
		}
		return T0_Summary{ran = true, ok = true, stdout = base.get_builder_string(&out_buf)}
	}
	return T0_Summary{ran = false}
}

@(private = "file")
emit_optional_inspect_outputs :: proc(
	cmod: ^core_ir.Core_Module,
	opts: Inspect_Options,
	scratch: mem.Allocator,
	art: ^Emit_Artifacts,
) {
	if opts.emit_c {
		c_opts := c_backend.Emit_Options{
			source_name = "playground.exp", c_file_name = "playground.c",
		}
		c_res := c_backend.emit_c_module(cmod, c_opts, &art.c_buf, nil, scratch)
		if !c_res.ok {
			base.reset(&art.c_buf)
		}
	}
	if opts.emit_core_ir {
		if !core_ir.print_core_module(cmod, &art.ir_buf) {
			base.reset(&art.ir_buf)
		}
	}
	if opts.run_t0 {
		art.t0_res = run_inspect_t0(cmod, scratch)
	}
}

@(private = "file")
lower_and_emit :: proc(
	s: ^sema.Sema,
	source: string,
	opts: Inspect_Options,
	intr: ^base.String_Interner,
	counters: ^base.Work_Counters,
	alloc: mem.Allocator,
	scratch: mem.Allocator,
	art: ^Emit_Artifacts,
) {
	core_b: core_ir.Core_Builder
	if !core_ir.builder_init(&core_b, alloc, intr, base.Module_Id(1), s.module_name, counters) {
		return
	}
	defer core_ir.builder_destroy(&core_b)
	cmod, vres, l_ok := sema.lower_to_core_ir(s, &core_b, scratch)
	if !l_ok || !vres.ok {
		return
	}
	has_named, modified, p_ok := prepare_inspect_entry(&core_b, intr, scratch)
	if !p_ok {
		return
	}
	if modified {
		saved_cnt := core_b.counters
		core_b.counters = nil
		cmod = core_ir.builder_finish(&core_b)
		core_b.counters = saved_cnt
		_ = core_ir.compute_uniqueness_flags(&cmod, scratch)
		v2 := core_ir.verify_module(&cmod, scratch)
		if !v2.ok {
			return
		}
	}
	if len(cmod.exports) > 0 || len(cmod.tests) > 0 {
		_ = incremental.prune_unreachable_core(&cmod, scratch)
	}
	use_vclock := opts.virtual_clock || (len(cmod.tests) > 0 && !has_named)
	js_opts := js_backend.Emit_Options{
		source_name     = "playground.exp",
		js_file_name    = "playground.mjs",
		emit_source_map = false,
		emit_dts        = true,
		virtual_clock   = use_vclock,
		include_tests   = false,
	}
	js_res := js_backend.emit_js_module_ex(
		&cmod, source, js_opts, &art.js_buf, nil, &art.dts_buf, counters, scratch,
	)
	if !js_res.ok {
		return
	}
	art.ok = true
	art.runtime_bytes = js_res.runtime_bytes
	art.runtime_helpers = js_res.runtime_helpers
	emit_optional_inspect_outputs(&cmod, opts, scratch, art)
}

@(private = "file")
write_edits_json :: proc(out: ^base.Byte_Builder, edits: []base.Text_Edit) -> bool {
	ok := base.push_byte(out, '[')
	for ed, i in edits {
		if i > 0 {
			ok = ok && base.push_byte(out, ',')
		}
		ok = ok && base.push_string(out, "{\"start_bytes\":") &&
			base.push_u64(out, u64(ed.span.start_bytes)) &&
			base.push_string(out, ",\"end_bytes\":") &&
			base.push_u64(out, u64(ed.span.end_bytes)) &&
			base.push_string(out, ",\"replacement\":") &&
			base.push_json_string(out, ed.replacement) && base.push_byte(out, '}')
	}
	return ok && base.push_byte(out, ']')
}

@(private = "file")
write_diags_json :: proc(
	out: ^base.Byte_Builder,
	source: string,
	diags: []base.Diagnostic,
) -> bool {
	if !base.push_byte(out, '[') {
		return false
	}
	for dg, i in diags {
		if i > 0 && !base.push_byte(out, ',') {
			return false
		}
		line, col, utf16_col := base.compute_line_col_utf16(source, dg.span.start_bytes)
		ok := base.push_string(out, "{\"code\":") &&
			base.push_json_string(out, base.get_diag_code_string(dg.code)) &&
			base.push_string(out, ",\"severity\":") &&
			base.push_json_string(out, base.get_severity_string(dg.severity)) &&
			base.push_string(out, ",\"line\":") && base.push_u64(out, u64(line)) &&
			base.push_string(out, ",\"col\":") && base.push_u64(out, u64(col)) &&
			base.push_string(out, ",\"utf16_col\":") && base.push_u64(out, u64(utf16_col)) &&
			base.push_string(out, ",\"start_bytes\":") &&
			base.push_u64(out, u64(dg.span.start_bytes)) &&
			base.push_string(out, ",\"end_bytes\":") &&
			base.push_u64(out, u64(dg.span.end_bytes)) &&
			base.push_string(out, ",\"message\":") && base.push_json_string(out, dg.message) &&
			base.push_string(out, ",\"edits\":") && write_edits_json(out, dg.edits) &&
			base.push_byte(out, '}')
		if !ok {
			return false
		}
	}
	return base.push_byte(out, ']')
}

@(private = "file")
write_t0_json :: proc(out: ^base.Byte_Builder, t0_res: T0_Summary) -> bool {
	if !t0_res.ran {
		return base.push_string(out, "null")
	}
	ok := base.push_string(out, "{\"ok\":") &&
		base.push_string(out, "true" if t0_res.ok else "false") &&
		base.push_string(out, ",\"stdout\":") && base.push_json_string(out, t0_res.stdout)
	if len(t0_res.defect) > 0 {
		ok = ok && base.push_string(out, ",\"defect\":") &&
			base.push_json_string(out, t0_res.defect)
	}
	if len(t0_res.error) > 0 {
		ok = ok && base.push_string(out, ",\"error\":") &&
			base.push_json_string(out, t0_res.error)
	}
	return ok && base.push_byte(out, '}')
}

@(private = "file")
write_inspect_json :: proc(
	out: ^base.Byte_Builder,
	source: string,
	overall_ok: bool,
	tokens: []Emit_Token,
	ht: ^Hover_Table,
	diags: []base.Diagnostic,
	sig_str: string,
	art: ^Emit_Artifacts,
	counters: base.Work_Counters,
) -> bool {
	ok := base.push_string(out, "{\"ok\":") &&
		base.push_string(out, "true" if overall_ok else "false") &&
		base.push_string(out, ",\"tokens\":") && write_tokens_json(tokens, out) &&
		base.push_string(out, ",\"hovers\":") && write_hovers_json(ht, out) &&
		base.push_string(out, ",\"diagnostics\":") && write_diags_json(out, source, diags) &&
		base.push_string(out, ",\"sig\":") && base.push_json_string(out, sig_str) &&
		base.push_string(out, ",\"js\":") &&
		base.push_json_string(out, base.get_builder_string(&art.js_buf)) &&
		base.push_string(out, ",\"dts\":") &&
		base.push_json_string(out, base.get_builder_string(&art.dts_buf)) &&
		base.push_string(out, ",\"c\":") &&
		base.push_json_string(out, base.get_builder_string(&art.c_buf)) &&
		base.push_string(out, ",\"core_ir\":") &&
		base.push_json_string(out, base.get_builder_string(&art.ir_buf)) &&
		base.push_string(out, ",\"t0\":") && write_t0_json(out, art.t0_res) &&
		base.push_string(out, ",\"stats\":{\"js_bytes\":") &&
		base.push_u64(out, u64(art.js_buf.len_bytes)) &&
		base.push_string(out, ",\"runtime_bytes\":") &&
		base.push_u64(out, u64(art.runtime_bytes)) &&
		base.push_string(out, ",\"runtime_helpers\":") &&
		base.push_u64(out, u64(art.runtime_helpers)) &&
		base.push_string(out, ",\"tokens_lexed\":") &&
		base.push_u64(out, counters.tokens_lexed) &&
		base.push_string(out, ",\"ast_nodes\":") &&
		base.push_u64(out, counters.ast_nodes_allocated) &&
		base.push_string(out, "}}")
	return ok
}

@(private = "file")
init_inspect_art :: proc(art: ^Emit_Artifacts, alloc: mem.Allocator) {
	base.builder_init(&art.js_buf, alloc)
	base.builder_init(&art.dts_buf, alloc)
	base.builder_init(&art.c_buf, alloc)
	base.builder_init(&art.ir_buf, alloc)
}

@(private = "file")
destroy_inspect_art :: proc(art: ^Emit_Artifacts) {
	base.builder_destroy(&art.js_buf)
	base.builder_destroy(&art.dts_buf)
	base.builder_destroy(&art.c_buf)
	base.builder_destroy(&art.ir_buf)
}

@(private = "file")
Inspect_Frontend :: struct {
	diags:      base.Diag_List,
	counters:   base.Work_Counters,
	ast_mod:    ast.Ast_Module,
	has_ast:    bool,
	local_intr: lexer.Local_Interner,
	str_buf:    base.Byte_Builder,
	interner:   base.String_Interner,
	s:          sema.Sema,
	has_sema:   bool,
}

@(private = "file")
run_inspect_frontend :: proc(
	fe: ^Inspect_Frontend,
	source: string,
	alloc: mem.Allocator,
	scratch_alloc: mem.Allocator,
) {
	base.diag_list_init(&fe.diags, alloc)
	lexer.local_interner_init(&fe.local_intr, alloc)
	base.builder_init(&fe.str_buf, alloc)
	base.interner_init(&fe.interner, alloc)
	src_len, len_ok := base.int_to_u32(len(source))
	if !len_ok || src_len > base.MAX_SOURCE_BYTES {
		_ = base.push_diag(&fe.diags, base.Diagnostic{
			code = .E0023_Max_Source_Size_Exceeded, severity = .Error,
			message = "source exceeds maximum supported size",
		})
		return
	}
	if ast.ast_module_init(&fe.ast_mod, src_len, true, false) != nil {
		return
	}
	fe.has_ast = true
	_ = parser.parse_module(
		source, &fe.ast_mod, &fe.local_intr, &fe.str_buf, &fe.diags, &fe.counters,
		scratch_alloc, true,
	)
	if !base.has_errors(&fe.diags) && fe.ast_mod.root != base.INVALID_NODE {
		if sema.sema_init(
			&fe.s, &fe.ast_mod, source, &fe.local_intr, &fe.interner, &fe.diags, &fe.counters,
			alloc, scratch_alloc, base.Module_Id(1), "playground", nil,
		) {
			fe.has_sema = true
			_ = sema.check_module(&fe.s)
		}
	}
}

@(private = "file")
destroy_inspect_frontend :: proc(fe: ^Inspect_Frontend) {
	if fe.has_sema {
		sema.sema_destroy(&fe.s)
	}
	base.interner_destroy(&fe.interner)
	base.builder_destroy(&fe.str_buf)
	lexer.local_interner_destroy(&fe.local_intr)
	if fe.has_ast {
		ast.ast_module_destroy(&fe.ast_mod)
	}
	base.diag_list_destroy(&fe.diags)
}

inspect_source_json :: proc(
	source: string,
	opts: Inspect_Options,
	out: ^base.Byte_Builder,
	alloc: mem.Allocator,
	scratch_alloc: mem.Allocator,
) -> bool {
	assert(out != nil)
	assert(alloc.procedure != nil)
	assert(scratch_alloc.procedure != nil)
	fe: Inspect_Frontend
	run_inspect_frontend(&fe, source, alloc, scratch_alloc)
	defer destroy_inspect_frontend(&fe)
	foreign_edits := exp_fmt.collect_foreign_idiom_edits(source, &fe.diags, alloc)
	defer if len(foreign_edits) > 0 {
		delete(foreign_edits, alloc)
	}
	ht: Hover_Table
	ast_ptr := &fe.ast_mod if fe.has_ast else nil
	sema_ptr := &fe.s if fe.has_sema else nil
	hover_table_init(&ht, source, ast_ptr, sema_ptr, fe.has_sema, alloc, scratch_alloc)
	defer hover_table_destroy(&ht)
	tokens := build_semantic_tokens(source, ast_ptr, sema_ptr, fe.has_sema, &ht, scratch_alloc)
	sig_buf: base.Byte_Builder
	base.builder_init(&sig_buf, alloc)
	defer base.builder_destroy(&sig_buf)
	if fe.has_sema {
		_ = format_module_sigs(&fe.s, &sig_buf, scratch_alloc)
	}
	art: Emit_Artifacts
	init_inspect_art(&art, alloc)
	defer destroy_inspect_art(&art)
	if fe.has_sema && !base.has_errors(&fe.diags) {
		lower_and_emit(
			&fe.s, source, opts, &fe.interner, &fe.counters, alloc, scratch_alloc, &art,
		)
	}
	overall_ok := !base.has_errors(&fe.diags) && art.ok
	return write_inspect_json(
		out, source, overall_ok, tokens, &ht, base.get_diagnostics(&fe.diags),
		base.get_builder_string(&sig_buf), &art, fe.counters,
	)
}

format_source_json :: proc(
	source: string,
	out: ^base.Byte_Builder,
	alloc: mem.Allocator,
	scratch_alloc: mem.Allocator,
) -> bool {
	assert(out != nil)
	assert(alloc.procedure != nil)
	assert(scratch_alloc.procedure != nil)
	formatted, ok := exp_fmt.format_source(source, alloc, scratch_alloc)
	defer if len(formatted) > 0 {
		delete(formatted, alloc)
	}
	return base.push_string(out, "{\"ok\":") &&
		base.push_string(out, "true" if ok else "false") &&
		base.push_string(out, ",\"formatted\":") &&
		base.push_json_string(out, formatted if ok else "") &&
		base.push_byte(out, '}')
}

@(private = "file")
collect_unused_var_edits :: proc(
	source: string,
	alloc: mem.Allocator,
	scratch: mem.Allocator,
) -> []base.Text_Edit {
	src_len, len_ok := base.int_to_u32(len(source))
	if !len_ok || src_len > base.MAX_SOURCE_BYTES {
		return nil
	}
	ast_mod: ast.Ast_Module
	if ast.ast_module_init(&ast_mod, src_len, false, false) != nil {
		return nil
	}
	defer ast.ast_module_destroy(&ast_mod)
	local_intr: lexer.Local_Interner
	lexer.local_interner_init(&local_intr, alloc)
	defer lexer.local_interner_destroy(&local_intr)
	str_buf: base.Byte_Builder
	base.builder_init(&str_buf, alloc)
	defer base.builder_destroy(&str_buf)
	interner: base.String_Interner
	base.interner_init(&interner, alloc)
	defer base.interner_destroy(&interner)
	diags: base.Diag_List
	base.diag_list_init(&diags, alloc)
	defer base.diag_list_destroy(&diags)
	if !parser.parse_module(
		source, &ast_mod, &local_intr, &str_buf, &diags, nil, scratch, false,
	) || base.has_errors(&diags) {
		return nil
	}
	s: sema.Sema
	if !sema.sema_init(
		&s, &ast_mod, source, &local_intr, &interner, &diags, nil,
		alloc, scratch, base.Module_Id(1), "fix_mod", nil,
	) {
		return nil
	}
	defer sema.sema_destroy(&s)
	_ = sema.check_module(&s)
	if diags.count == 0 {
		return nil
	}
	_ = exp_fmt.collect_foreign_idiom_edits(source, &diags, scratch)
	total: u32 = 0
	for dg in base.get_diagnostics(&diags) {
		if dg.code == .E0035_Unused_Variable {
			total += u32(len(dg.edits))
		}
	}
	if total == 0 {
		return nil
	}
	edits, err := make([]base.Text_Edit, int(total), scratch)
	if err != nil {
		return nil
	}
	pos: u32 = 0
	for dg in base.get_diagnostics(&diags) {
		if dg.code != .E0035_Unused_Variable {
			continue
		}
		for ed in dg.edits {
			edits[pos] = ed
			pos += 1
		}
	}
	return edits[:pos]
}

fix_source_json :: proc(
	source: string,
	out: ^base.Byte_Builder,
	alloc: mem.Allocator,
	scratch_alloc: mem.Allocator,
) -> bool {
	assert(out != nil)
	assert(alloc.procedure != nil)
	assert(scratch_alloc.procedure != nil)
	extra1 := collect_unused_var_edits(source, alloc, scratch_alloc)
	pass1, ch1, ok1 := exp_fmt.fix_source(source, extra1, alloc, scratch_alloc)
	defer if len(pass1) > 0 {
		delete(pass1, alloc)
	}
	if !ok1 {
		return base.push_string(out, "{\"ok\":false,\"changed\":false,\"fixed\":\"\"}")
	}
	pass2 := ""
	defer if len(pass2) > 0 {
		delete(pass2, alloc)
	}
	final_src := pass1
	if ch1 {
		extra2 := collect_unused_var_edits(pass1, alloc, scratch_alloc)
		if len(extra2) > 0 {
			p2, _, ok2 := exp_fmt.fix_source(pass1, extra2, alloc, scratch_alloc)
			if ok2 {
				pass2 = p2
				final_src = pass2
			} else if len(p2) > 0 {
				delete(p2, alloc)
			}
		}
	}
	changed := final_src != source
	return base.push_string(out, "{\"ok\":true,\"changed\":") &&
		base.push_string(out, "true" if changed else "false") &&
		base.push_string(out, ",\"fixed\":") &&
		base.push_json_string(out, final_src) &&
		base.push_byte(out, '}')
}
