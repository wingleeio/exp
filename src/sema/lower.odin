package sema

import "core:mem"
import "core:strconv"
import "exp:ast"
import "exp:base"
import "exp:core_ir"

Pending_Closure_Kind :: enum u8 {
	Ast_Closure,
	Field_Accessor,
	Bound_Method,
	Prelude_Fn_Ref,
	Global_Thunk,
	Test_Body,
	Top_Main,
	Use_Cont,
	Hdl_Clause,
	Hdl_Value_Clause,
	Inline_Eff_Clause,
	Inline_Eff_Group,
	Inline_Fail_Clause,
	Inline_Fail_Group,
	Inline_Value_Clause,
	Cps_Body_Lift,
	Escape_Abort_Clause,
	Agg_Drop_Fn,
	Async_Spec_Fn,
	Async_Wrap_Call,
}

Active_Dict_Param :: struct {
	gen_idx:  u32,
	abil_def: Abil_Def_Id,
	local_id: core_ir.Local_Id,
}

Active_Eff_Cap :: struct {
	eff_def: Eff_Def_Id,
	cap_loc: core_ir.Local_Id,
	shape:   core_ir.Handler_Shape,
}

Active_Escape_Route :: struct {
	exit_local:  Local_Sym,
	is_abortive: bool,
	label_id:    u32,
	cap_loc:     core_ir.Local_Id,
}

Agg_Drop_Entry :: struct {
	core_ty: base.Type_Id,
	drop_fn: base.Func_Id,
}

Inst_Variant_Entry :: struct {
	td_id:      u32,
	args_start: u32,
	args_len:   u16,
	core_ty:    base.Type_Id,
}

Pending_Closure :: struct {
	kind:           Pending_Closure_Kind,
	core_fn:        base.Func_Id,
	ast_node:       base.Node_Id,
	fn_type:        base.Type_Id,
	recv_type:      base.Type_Id,
	caps_start:     u32,
	caps_len:       u16,
	dicts_start:    u32,
	dicts_len:      u16,
	eff_caps_start:    u32,
	eff_caps_len:      u16,
	latent_effs_start: u32,
	latent_effs_len:   u16,
	aux_id:            u32,
	aux_sym:        base.Str_Id,
	stmts_idx:      u32,
	stmts_end:      u32,
	use_node:       base.Node_Id,
	hdl_id:         Hdl_Def_Id,
	clause_idx:     u32,
	plan_idx:       u32,
	is_use_handle:  bool,
	is_multi_shot:  bool,
	body_ty:        base.Type_Id,
}

Lower_Ctx :: struct {
	s:                 ^Sema,
	b:                 ^core_ir.Core_Builder,
	scratch:           mem.Allocator,
	cty_unit:          base.Type_Id,
	cty_never:         base.Type_Id,
	cty_bool:          base.Type_Id,
	cty_int:           base.Type_Id,
	cty_float:         base.Type_Id,
	cty_string:        base.Type_Id,
	cty_bytes:         base.Type_Id,
	cty_range:         base.Type_Id,
	cty_poly:          base.Type_Id,
	cty_error_union:   base.Type_Id,
	sema_to_core_type: Dyn_Buf(base.Type_Id),
	type_def_to_core:  []base.Type_Id,
	eff_def_to_core:   []base.Effect_Id,
	hdl_def_to_core:   []base.Handler_Id,
	eff_is_control:    []bool,
	eff_is_multi:      []bool,
	eff_escape_core:   base.Effect_Id,
	fn_def_to_core:     []base.Func_Id,
	spec_async_fn:      []base.Func_Id,
	spec_async_fail_fn: []base.Func_Id,
	fn_def_to_ext:      []core_ir.Extern_Id,
	bind_def_to_core:   []core_ir.Global_Id,
	cur_core_fn:        base.Func_Id,
	cur_fn_is_cps:      bool,
	cur_spec_async:     bool,
	cur_spec_fail:      bool,
	cur_fn_eff_flags:   core_ir.Effect_Flags,
	local_map:         []core_ir.Local_Id,
	boxed_ref:         []bool,
	affine_guards:     []core_ir.Local_Id,
	touched_locals:    Dyn_Buf(u32),
	tail_barrier:      u32,
	synth_idx:         u32,
	next_label_id:     u32,
	pending:           Dyn_Buf(Pending_Closure),
	pending_caps:      Dyn_Buf(Local_Sym),
	pending_dicts:     Dyn_Buf(Fn_Abil_Req),
	pending_eff_caps:    Dyn_Buf(Eff_Def_Id),
	pending_latent_effs: Dyn_Buf(Eff_Def_Id),
	cur_dict_params:     Dyn_Buf(Active_Dict_Param),
	active_caps:       Dyn_Buf(Active_Eff_Cap),
	escape_routes:     Dyn_Buf(Active_Escape_Route),
	agg_drop_fns:      Dyn_Buf(Agg_Drop_Entry),
	inst_variants:      Dyn_Buf(Inst_Variant_Entry),
	inst_variant_args:  Dyn_Buf(base.Type_Id),
	call_inst_eff_idx:  Sym_Index,
	call_dict_site_idx: Sym_Index,
	cur_tparam_syms:    []base.Str_Id,
	depth:              u32,
	failed:             bool,
}

lc_set_local :: proc(lc: ^Lower_Ctx, idx: u32, cloc: core_ir.Local_Id) {
	if lc.local_map[idx] == core_ir.INVALID_LOCAL && !lc.boxed_ref[idx] &&
		lc.affine_guards[idx] == core_ir.INVALID_LOCAL {
		_, _ = buf_push(&lc.touched_locals, lc.scratch, idx)
	}
	lc.local_map[idx] = cloc
}

lc_set_boxed :: proc(lc: ^Lower_Ctx, idx: u32) {
	if lc.local_map[idx] == core_ir.INVALID_LOCAL && !lc.boxed_ref[idx] &&
		lc.affine_guards[idx] == core_ir.INVALID_LOCAL {
		_, _ = buf_push(&lc.touched_locals, lc.scratch, idx)
	}
	lc.boxed_ref[idx] = true
}

lc_set_guard :: proc(lc: ^Lower_Ctx, idx: u32, gloc: core_ir.Local_Id) {
	if lc.local_map[idx] == core_ir.INVALID_LOCAL && !lc.boxed_ref[idx] &&
		lc.affine_guards[idx] == core_ir.INVALID_LOCAL {
		_, _ = buf_push(&lc.touched_locals, lc.scratch, idx)
	}
	lc.affine_guards[idx] = gloc
}

lc_reset_locals :: proc(lc: ^Lower_Ctx) {
	for idx in buf_slice(&lc.touched_locals) {
		lc.local_map[idx] = core_ir.INVALID_LOCAL
		lc.boxed_ref[idx] = false
		lc.affine_guards[idx] = core_ir.INVALID_LOCAL
	}
	buf_clear(&lc.touched_locals)
}

make_synth_sym :: proc(lc: ^Lower_Ctx, prefix: string) -> base.Str_Id {
	buf: [64]u8
	pos := 0
	for i := 0; i < len(prefix) && pos < 40; i += 1 {
		buf[pos] = prefix[i]
		pos += 1
	}
	num_txt, _ := strconv.write_uint(buf[pos:], u64(lc.synth_idx), 10)
	lc.synth_idx += 1
	full := string(buf[:pos + len(num_txt)])
	sym, _ := base.intern_string(lc.s.interner, full)
	return sym
}

@(private = "file")
init_core_prims :: proc(lc: ^Lower_Ctx) -> bool {
	b := lc.b
	ok0, ok1, ok2, ok3, ok4, ok5, ok6, ok7: bool
	lc.cty_unit, ok0 = core_ir.add_prim_type(b, .Unit, lc.s.prelude.s_unit)
	lc.cty_never, ok1 = core_ir.add_prim_type(b, .Never, lc.s.prelude.s_never)
	lc.cty_bool, ok2 = core_ir.add_prim_type(b, .Bool, lc.s.prelude.s_bool)
	lc.cty_int, ok3 = core_ir.add_prim_type(b, .Int, lc.s.prelude.s_int)
	lc.cty_float, ok4 = core_ir.add_prim_type(b, .Float, lc.s.prelude.s_float)
	lc.cty_string, ok5 = core_ir.add_prim_type(b, .String, lc.s.prelude.s_string)
	lc.cty_bytes, ok6 = core_ir.add_prim_type(b, .Bytes, lc.s.prelude.s_bytes)
	lc.cty_poly, ok7 = core_ir.add_prim_type(b, .Poly_Var)
	ok_eu: bool
	lc.cty_error_union, ok_eu = core_ir.add_prim_type(b, .Error_Union)
	rng_fields := [2]core_ir.Core_Type_Field{
		{name = make_synth_sym(lc, "start"), type_id = lc.cty_int},
		{name = make_synth_sym(lc, "end"), type_id = lc.cty_int},
	}
	fs, fl, ok8 := core_ir.add_type_fields(b, rng_fields[:])
	rty, ok9 := core_ir.add_type(b, core_ir.Core_Type_Desc{
		kind = .Record, name = lc.s.prelude.s_range, fields_start = fs, fields_len = fl,
	})
	lc.cty_range = rty
	return ok0 && ok1 && ok2 && ok3 && ok4 && ok5 && ok6 && ok7 && ok_eu && ok8 && ok9
}

lower_type :: proc(lc: ^Lower_Ctx, raw_ty: base.Type_Id, depth: u32 = 0) -> base.Type_Id {
	if raw_ty == base.INVALID_TYPE || depth >= MAX_TYPE_DEPTH {
		return lc.cty_poly
	}
	s := lc.s
	ty := resolve_type_root(&s.tp, raw_ty)
	idx := u32(ty)
	if idx >= s.tp.kinds.count {
		return lc.cty_poly
	}
	for lc.sema_to_core_type.count <= idx {
		if _, ok := buf_push(&lc.sema_to_core_type, lc.scratch, base.INVALID_TYPE); !ok {
			return lc.cty_poly
		}
	}
	if cached := lc.sema_to_core_type.items[idx]; cached != base.INVALID_TYPE {
		return cached
	}
	k := s.tp.kinds.items[idx]
	res := lower_type_uncached(lc, ty, k, depth)
	if res == base.INVALID_TYPE {
		res = lc.cty_poly
	}
	lc.sema_to_core_type.items[idx] = res
	return res
}

@(private = "file")
lower_fn_type_abi :: proc(
	lc: ^Lower_Ctx,
	fd: Fn_Type_Desc,
) -> (core_ir.Abi_Mode, core_ir.Effect_Flags) {
	s := lc.s
	fl: core_ir.Effect_Flags = {}
	es: Dyn_Buf(Row_Entry)
	buf_init(&es, u32(MAX_ROW_LEN))
	defer buf_destroy(&es, lc.scratch)
	_, _, _ = flatten_row(&s.uc, fd.effect_row, &es)
	for e in buf_slice(&es) {
		if eid, ok := find_eff_def(s, e.label_sym); ok {
			if eid == s.eff_async_id {
				fl += {.Async}
			} else if int(u32(eid)) < len(lc.eff_is_multi) && lc.eff_is_multi[u32(eid)] {
				fl += {.Multi_Shot}
			} else if int(u32(eid)) < len(lc.eff_is_control) && lc.eff_is_control[u32(eid)] {
				fl += {.One_Shot}
			}
		}
	}
	if row_has_fail_flag(s, fd.error_row) {
		fl += {.Fail}
	}
	return core_ir.compute_abi_mode(fl), fl
}

@(private = "file")
lower_type_uncached :: proc(
	lc: ^Lower_Ctx,
	ty: base.Type_Id,
	k: Type_Kind,
	depth: u32,
) -> base.Type_Id {
	s := lc.s
	idx := u32(ty)
	switch k {
	case .Invalid, .Prim_Unit:
		return lc.cty_unit
	case .Prim_Never:
		return lc.cty_never
	case .Prim_Bool:
		return lc.cty_bool
	case .Prim_Int, .Int_Lit_Poly:
		return lc.cty_int
	case .Prim_Float:
		return lc.cty_float
	case .Prim_String:
		return lc.cty_string
	case .Prim_Bytes:
		return lc.cty_bytes
	case .Range:
		return lc.cty_range
	case .Var, .Link, .Gen, .Rigid:
		return lower_poly_type(lc, idx, k)
	case .Option:
		el := lower_type(lc, base.Type_Id(s.tp.a.items[idx]), depth + 1)
		t, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{kind = .Option, elem_type = el})
		return t
	case .List:
		el := lower_type(lc, base.Type_Id(s.tp.a.items[idx]), depth + 1)
		t, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{kind = .List, elem_type = el})
		return t
	case .Vector:
		el := lower_type(lc, base.Type_Id(s.tp.a.items[idx]), depth + 1)
		t, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{kind = .Vector, elem_type = el})
		return t
	case .Ref:
		el := lower_type(lc, base.Type_Id(s.tp.a.items[idx]), depth + 1)
		t, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{kind = .Ref, elem_type = el})
		return t
	case .Map:
		kt := lower_type(lc, base.Type_Id(s.tp.a.items[idx]), depth + 1)
		vt := lower_type(lc, base.Type_Id(s.tp.b.items[idx]), depth + 1)
		t, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{
			kind = .Map, elem_type = kt, value_type = vt,
		})
		return t
	case .Distinct, .App:
		td_id := s.tp.a.items[idx]
		if int(td_id) < len(lc.type_def_to_core) && lc.type_def_to_core[td_id] != base.INVALID_TYPE {
			return lc.type_def_to_core[td_id]
		}
		return lc.cty_poly
	case .Opaque_Extern:
		return lower_opaque_extern_type(lc, ty, depth)
	case .Variant:
		return lower_variant_type(lc, ty, depth)
	case .Tuple, .Record, .Fn, .Handler, .Error_Union, .Fail_Set, .Fiber, .Channel, .Semaphore:
		return lower_compound_type(lc, ty, k, depth)
	}
	unreachable()
}

@(private = "file")
lower_poly_type :: proc(lc: ^Lower_Ctx, idx: u32, k: Type_Kind) -> base.Type_Id {
	if k == .Gen {
		return lower_poly_var_index(lc, u16(lc.s.tp.a.items[idx]))
	}
	if k == .Rigid {
		rsym := base.Str_Id(lc.s.tp.a.items[idx])
		for sym, pi in lc.cur_tparam_syms {
			if sym == rsym {
				return lower_poly_var_index(lc, u16(pi))
			}
		}
	}
	return lc.cty_poly
}

@(private = "package")
core_type_kind :: proc(lc: ^Lower_Ctx, ty: base.Type_Id) -> core_ir.Core_Type_Kind {
	if u32(ty) == 0 || u32(ty) >= lc.b.types_table.count {
		return .Unit
	}
	return lc.b.types_table.items[u32(ty)].kind
}

@(private = "file")
lower_poly_var_index :: proc(lc: ^Lower_Ctx, idx: u16) -> base.Type_Id {
	if idx == 0 {
		return lc.cty_poly
	}
	t, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{kind = .Poly_Var, poly_var_index = idx})
	return t
}

@(private = "file")
lower_opaque_extern_type :: proc(lc: ^Lower_Ctx, ty: base.Type_Id, depth: u32) -> base.Type_Id {
	s := lc.s
	td_id := s.tp.a.items[u32(ty)]
	if int(td_id) >= len(lc.type_def_to_core) || lc.type_def_to_core[td_id] == base.INVALID_TYPE {
		return lc.cty_poly
	}
	args := get_nominal_args(&s.tp, ty)
	td := s.type_defs.items[td_id]
	if len(args) == 0 || td.tparams_len == 0 {
		return lc.type_def_to_core[td_id]
	}
	is_identity_poly := len(args) == int(td.tparams_len)
	cargs: Dyn_Buf(base.Type_Id)
	buf_init(&cargs, u32(len(args)))
	defer buf_destroy(&cargs, lc.scratch)
	for a, ai in args {
		ct := lower_type(lc, a, depth + 1)
		_, _ = buf_push(&cargs, lc.scratch, ct)
		ctd := lc.b.types_table.items[u32(ct)]
		if ctd.kind != .Poly_Var || ctd.poly_var_index != u16(ai) {
			is_identity_poly = false
		}
	}
	if is_identity_poly {
		return lc.type_def_to_core[td_id]
	}
	csl := buf_slice(&cargs)
	for entry in buf_slice(&lc.inst_variants) {
		if entry.td_id != td_id || int(entry.args_len) != len(csl) {
			continue
		}
		match := true
		for j := 0; j < len(csl); j += 1 {
			if lc.inst_variant_args.items[entry.args_start + u32(j)] != csl[j] {
				match = false
				break
			}
		}
		if match {
			return entry.core_ty
		}
	}
	cfn := lc.fn_def_to_core[u32(td.close_fn)] if td.close_fn != INVALID_FN_DEF else base.INVALID_FUNC
	gstart, glen, _ := core_ir.add_type_id_list(lc.b, csl)
	tid, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{
		kind               = .Opaque_Extern,
		name               = td.name,
		extern_ts_name     = td.extern_ts_name,
		is_host_handle     = true,
		is_affine          = td.is_affine,
		close_fn           = cfn,
		generic_base       = lc.type_def_to_core[td_id],
		generic_args_start = gstart,
		generic_args_len   = glen,
	})
	astart := lc.inst_variant_args.count
	for ct in csl {
		_, _ = buf_push(&lc.inst_variant_args, lc.scratch, ct)
	}
	_, _ = buf_push(&lc.inst_variants, lc.scratch, Inst_Variant_Entry{
		td_id = td_id, args_start = astart, args_len = u16(len(csl)), core_ty = tid,
	})
	return tid
}

@(private = "file")
lower_variant_type :: proc(lc: ^Lower_Ctx, ty: base.Type_Id, depth: u32) -> base.Type_Id {
	s := lc.s
	td_id := s.tp.a.items[u32(ty)]
	if int(td_id) >= len(lc.type_def_to_core) || lc.type_def_to_core[td_id] == base.INVALID_TYPE {
		return lc.cty_poly
	}
	args := get_nominal_args(&s.tp, ty)
	td := s.type_defs.items[td_id]
	if len(args) == 0 || td.tparams_len == 0 {
		return lc.type_def_to_core[td_id]
	}
	is_identity_poly := len(args) == int(td.tparams_len)
	cargs: Dyn_Buf(base.Type_Id)
	buf_init(&cargs, u32(len(args)))
	defer buf_destroy(&cargs, lc.scratch)
	for a, ai in args {
		ct := lower_type(lc, a, depth + 1)
		_, _ = buf_push(&cargs, lc.scratch, ct)
		ctd := lc.b.types_table.items[u32(ct)]
		if ctd.kind != .Poly_Var || ctd.poly_var_index != u16(ai) {
			is_identity_poly = false
		}
	}
	if is_identity_poly {
		return lc.type_def_to_core[td_id]
	}
	csl := buf_slice(&cargs)
	for entry in buf_slice(&lc.inst_variants) {
		if entry.td_id != td_id || int(entry.args_len) != len(csl) {
			continue
		}
		match := true
		for j := 0; j < len(csl); j += 1 {
			if lc.inst_variant_args.items[entry.args_start + u32(j)] != csl[j] {
				match = false
				break
			}
		}
		if match {
			return entry.core_ty
		}
	}
	cfn := lc.fn_def_to_core[u32(td.close_fn)] if td.close_fn != INVALID_FN_DEF else base.INVALID_FUNC
	gstart, glen, _ := core_ir.add_type_id_list(lc.b, csl)
	tid, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{
		kind               = .Variant,
		name               = td.name,
		is_affine          = td.is_affine,
		has_mut_fields     = td.has_mut_fields,
		close_fn           = cfn,
		generic_base       = lc.type_def_to_core[td_id],
		generic_args_start = gstart,
		generic_args_len   = glen,
	})
	astart := lc.inst_variant_args.count
	for ct in csl {
		_, _ = buf_push(&lc.inst_variant_args, lc.scratch, ct)
	}
	_, _ = buf_push(&lc.inst_variants, lc.scratch, Inst_Variant_Entry{
		td_id = td_id, args_start = astart, args_len = u16(len(csl)), core_ty = tid,
	})
	populate_core_variant_ctors(lc, tid, td, args, depth + 1)
	return tid
}

@(private = "file")
lower_compound_type :: proc(
	lc: ^Lower_Ctx,
	ty: base.Type_Id,
	k: Type_Kind,
	depth: u32,
) -> base.Type_Id {
	s := lc.s
	idx := u32(ty)
	switch k {
	case .Tuple:
		elems := get_tuple_elems(&s.tp, ty)
		fs: Dyn_Buf(core_ir.Core_Type_Field)
		buf_init(&fs, 32)
		defer buf_destroy(&fs, lc.scratch)
		for e, i in elems {
			ct := lower_type(lc, e, depth + 1)
			_, _ = buf_push(&fs, lc.scratch, core_ir.Core_Type_Field{type_id = ct, occ_index = u16(i)})
		}
		start, fl, _ := core_ir.add_type_fields(lc.b, buf_slice(&fs))
		t, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{
			kind = .Tuple, fields_start = start, fields_len = fl,
		})
		return t
	case .Record:
		return lower_record_type(lc, ty, depth)
	case .Fn:
		fd := get_fn_desc(&s.tp, ty)
		ps: Dyn_Buf(base.Type_Id)
		buf_init(&ps, 32)
		defer buf_destroy(&ps, lc.scratch)
		for p in get_fn_params(&s.tp, fd) {
			_, _ = buf_push(&ps, lc.scratch, lower_type(lc, p, depth + 1))
		}
		p_start, p_len, _ := core_ir.add_type_id_list(lc.b, buf_slice(&ps))
		ret := lower_type(lc, fd.ret_type, depth + 1)
		fn_abi, fn_effs := lower_fn_type_abi(lc, fd)
		t, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{
			kind = .Fn, fn_params_start = p_start, fn_params_len = p_len, fn_ret = ret,
			fn_effects = fn_effs, fn_abi_mode = fn_abi,
		})
		return t
	case .Fiber:
		el := lower_type(lc, base.Type_Id(s.tp.a.items[idx]), depth + 1)
		t, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{kind = .Fiber, elem_type = el})
		return t
	case .Channel:
		el := lower_type(lc, base.Type_Id(s.tp.a.items[idx]), depth + 1)
		t, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{kind = .Channel, elem_type = el})
		return t
	case .Semaphore:
		t, _ := core_ir.add_prim_type(lc.b, .Semaphore, s.prelude.s_semaphore)
		return t
	case .Handler:
		eid := s.tp.a.items[idx]
		ceff := lc.eff_def_to_core[eid] if int(eid) < len(lc.eff_def_to_core) else base.INVALID_EFFECT
		t, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{kind = .Handler, handler_effect_id = ceff})
		return t
	case .Error_Union:
		return lc.cty_error_union
	case .Fail_Set:
		return lower_type(lc, base.Type_Id(s.tp.a.items[idx]), depth + 1)
	case .Invalid, .Prim_Unit, .Prim_Never, .Prim_Bool, .Prim_Int, .Prim_Float, .Prim_String,
		.Prim_Bytes, .Int_Lit_Poly, .Var, .Link, .Gen, .Rigid, .App, .Variant, .Distinct,
		.Option, .List, .Vector, .Map, .Ref, .Range, .Opaque_Extern:
		unreachable()
	}
	unreachable()
}

@(private = "file")
lower_record_type :: proc(lc: ^Lower_Ctx, ty: base.Type_Id, depth: u32) -> base.Type_Id {
	s := lc.s
	idx := u32(ty)
	if td_id := s.tp.b.items[idx]; td_id != 0 {
		td := s.type_defs.items[td_id]
		if td.tparams_len == 0 && int(td_id) < len(lc.type_def_to_core) &&
			lc.type_def_to_core[td_id] != base.INVALID_TYPE {
			return lc.type_def_to_core[td_id]
		}
	}
	row_id := resolve_row_root(&s.tp, base.Row_Id(s.tp.a.items[idx]))
	entries: Dyn_Buf(Row_Entry)
	buf_init(&entries, 64)
	defer buf_destroy(&entries, lc.scratch)
	_, _, _ = flatten_row(&s.uc, row_id, &entries)
	fs: Dyn_Buf(core_ir.Core_Type_Field)
	buf_init(&fs, 64)
	defer buf_destroy(&fs, lc.scratch)
	for e in buf_slice(&entries) {
		ct := lower_type(lc, e.payload, depth + 1)
		_, _ = buf_push(&fs, lc.scratch, core_ir.Core_Type_Field{
			name = e.label_sym, type_id = ct, occ_index = e.occ_index,
		})
	}
	start, fl, _ := core_ir.add_type_fields(lc.b, buf_slice(&fs))
	tname := base.INVALID_STR
	if s.tp.b.items[idx] != 0 {
		rtd := s.type_defs.items[s.tp.b.items[idx]]
		if rtd.tparams_len == 0 {
			tname = rtd.name
		}
	}
	t, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{
		kind = .Record, name = tname, fields_start = start, fields_len = fl,
	})
	return t
}

@(private = "file")
reserve_nominal_types :: proc(lc: ^Lower_Ctx) {
	s := lc.s
	for i := u32(1); i < s.type_defs.count; i += 1 {
		td := s.type_defs.items[i]
		switch td.kind {
		case .Variant, .Struct:
			tid, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{
				kind             = .Variant,
				name             = td.name,
				is_affine        = td.is_affine,
				has_mut_fields   = td.has_mut_fields,
				generic_args_len = td.tparams_len,
			})
			lc.type_def_to_core[i] = tid
		case .Record:
			tid, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{
				kind = .Record, name = td.name, generic_args_len = td.tparams_len,
			})
			lc.type_def_to_core[i] = tid
		case .Opaque_Extern:
			tid, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{
				kind             = .Opaque_Extern,
				name             = td.name,
				extern_ts_name   = td.extern_ts_name,
				is_host_handle   = true,
				is_affine        = td.is_affine,
				generic_args_len = td.tparams_len,
			})
			lc.type_def_to_core[i] = tid
		case .Distinct:
			tid, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{
				kind = .Int, name = td.name, is_erased_distinct = true, is_affine = td.is_affine,
			})
			lc.type_def_to_core[i] = tid
		case .Invalid, .Alias:
		}
	}
	dist_done := make([]bool, s.type_defs.count, lc.scratch)
	defer delete(dist_done, lc.scratch)
	for i := u32(1); i < s.type_defs.count; i += 1 {
		td := s.type_defs.items[i]
		if td.kind == .Distinct {
			populate_distinct_type_def(lc, i, dist_done, 0)
		} else if td.kind == .Alias {
			lc.type_def_to_core[i] = lower_type(lc, td.underlying_type)
		} else if td.kind == .Record {
			populate_core_record_type_def(lc, i, td)
		} else if td.kind == .Variant || td.kind == .Struct {
			populate_core_variant_type_def(lc, i, td)
		}
	}
}

@(private = "file")
populate_distinct_type_def :: proc(lc: ^Lower_Ctx, idx: u32, done: []bool, depth: u32) {
	if idx == 0 || int(idx) >= len(done) || done[idx] || depth >= 32 {
		return
	}
	done[idx] = true
	td := lc.s.type_defs.items[idx]
	if td.kind != .Distinct {
		return
	}
	ut := resolve_type_root(&lc.s.tp, td.underlying_type)
	if ut != base.INVALID_TYPE && lc.s.tp.kinds.items[u32(ut)] == .Distinct {
		populate_distinct_type_def(lc, lc.s.tp.a.items[u32(ut)], done, depth + 1)
	}
	under := lower_type(lc, td.underlying_type)
	udesc := lc.b.types_table.items[u32(under)]
	udesc.name = td.name
	udesc.underlying_type = under
	udesc.is_erased_distinct = true
	udesc.is_affine = td.is_affine || udesc.is_affine
	lc.b.types_table.items[u32(lc.type_def_to_core[idx])] = udesc
}

sort_field_def_indices :: proc(lc: ^Lower_Ctx, td: Type_Def, out: ^Dyn_Buf(u32)) {
	s := lc.s
	buf_clear(out)
	for f := u32(0); f < u32(td.fields_len); f += 1 {
		_, _ = buf_push(out, lc.scratch, f)
	}
	sl := buf_slice(out)
	for i := 1; i < len(sl); i += 1 {
		key := sl[i]
		kf := s.field_defs.items[td.fields_start + key]
		j := i - 1
		for j >= 0 {
			jf := s.field_defs.items[td.fields_start + sl[j]]
			cmp := compare_label_syms(s.interner, jf.name, jf.sort_prefix, kf.name, kf.sort_prefix)
			if cmp <= 0 {
				break
			}
			sl[j + 1] = sl[j]
			j -= 1
		}
		sl[j + 1] = key
	}
}

@(private = "file")
populate_core_record_type_def :: proc(lc: ^Lower_Ctx, idx: u32, td: Type_Def) {
	s := lc.s
	prev_tp := lc.cur_tparam_syms
	if td.tparams_len > 0 && td.tparams_start + u32(td.tparams_len) <= s.tparam_syms.count {
		lc.cur_tparam_syms = s.tparam_syms.items[td.tparams_start:td.tparams_start + u32(td.tparams_len)]
	}
	defer lc.cur_tparam_syms = prev_tp
	order: Dyn_Buf(u32)
	buf_init(&order, u32(td.fields_len))
	defer buf_destroy(&order, lc.scratch)
	sort_field_def_indices(lc, td, &order)
	fs: Dyn_Buf(core_ir.Core_Type_Field)
	buf_init(&fs, 64)
	defer buf_destroy(&fs, lc.scratch)
	for f in buf_slice(&order) {
		fd := s.field_defs.items[td.fields_start + f]
		_, _ = buf_push(&fs, lc.scratch, core_ir.Core_Type_Field{
			name = fd.name, type_id = lower_type(lc, fd.type_id),
		})
	}
	start, fl, _ := core_ir.add_type_fields(lc.b, buf_slice(&fs))
	tid := u32(lc.type_def_to_core[idx])
	lc.b.types_table.items[tid].fields_start = start
	lc.b.types_table.items[tid].fields_len = fl
}

@(private = "file")
populate_core_variant_ctors :: proc(
	lc: ^Lower_Ctx,
	core_tid: base.Type_Id,
	td: Type_Def,
	subst_args: []base.Type_Id,
	depth: u32,
) {
	s := lc.s
	ctors: Dyn_Buf(core_ir.Core_Ctor_Desc)
	buf_init(&ctors, 32)
	defer buf_destroy(&ctors, lc.scratch)
	fs: Dyn_Buf(core_ir.Core_Type_Field)
	buf_init(&fs, 32)
	defer buf_destroy(&fs, lc.scratch)
	for c := u32(0); c < u32(td.ctors_len); c += 1 {
		cd := s.ctor_defs.items[td.ctors_start + c]
		buf_clear(&fs)
		for f := u32(0); f < u32(cd.fields_len); f += 1 {
			fd := s.field_defs.items[cd.fields_start + f]
			fty := subst_gen_args(s, fd.type_id, subst_args) if len(subst_args) > 0 else fd.type_id
			_, _ = buf_push(&fs, lc.scratch, core_ir.Core_Type_Field{
				name = fd.name, type_id = lower_type(lc, fty, depth), is_mut = fd.is_mut,
			})
		}
		fstart, flen, _ := core_ir.add_type_fields(lc.b, buf_slice(&fs))
		_, _ = buf_push(&ctors, lc.scratch, core_ir.Core_Ctor_Desc{
			name = cd.name, tag = cd.tag, fields_start = fstart, fields_len = flen,
			has_named_fields = cd.has_named_fields,
		})
	}
	cstart, clen, _ := core_ir.add_type_ctors(lc.b, buf_slice(&ctors))
	lc.b.types_table.items[u32(core_tid)].ctors_start = cstart
	lc.b.types_table.items[u32(core_tid)].ctors_len = clen
}

@(private = "file")
populate_core_variant_type_def :: proc(lc: ^Lower_Ctx, idx: u32, td: Type_Def) {
	s := lc.s
	prev_tp := lc.cur_tparam_syms
	if td.tparams_len > 0 && td.tparams_start + u32(td.tparams_len) <= s.tparam_syms.count {
		lc.cur_tparam_syms = s.tparam_syms.items[td.tparams_start:td.tparams_start + u32(td.tparams_len)]
	}
	defer lc.cur_tparam_syms = prev_tp
	populate_core_variant_ctors(lc, lc.type_def_to_core[idx], td, nil, 0)
}

@(private = "file")
register_extern_fn_stub :: proc(
	lc: ^Lower_Ctx,
	fn_idx: u32,
	fd: Fn_Def,
	cfn: base.Func_Id,
	ptys: ^Dyn_Buf(base.Type_Id),
	ret_ty: base.Type_Id,
) {
	s := lc.s
	val_cnt := ptys.count
	if fd.is_imported && !(.Extern in fd.attrs) {
		for _ in 0 ..< u32(fd.abil_params_len) {
			_, _ = buf_push(ptys, lc.scratch, lc.cty_poly)
		}
		for ci := u32(0); ci < u32(fd.eff_caps_len); ci += 1 {
			eid := s.fn_eff_caps.items[fd.eff_caps_start + ci].eff_def
			hty, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{
				kind = .Handler, handler_effect_id = lc.eff_def_to_core[u32(eid)],
			})
			_, _ = buf_push(ptys, lc.scratch, hty)
		}
	}
	meta := fd.ext_meta
	if js_meta, is_js := meta.(core_ir.Js_Extern_Meta); is_js {
		if fd.throws_sema_ty != base.INVALID_TYPE {
			js_meta.throws_fail_ty = lower_type(lc, fd.throws_sema_ty)
			js_meta.throws_ctor_tag = fd.throws_ctor_tag
		}
		meta = js_meta
	}
	ext_id, _ := core_ir.add_extern(
		lc.b, fd.name, buf_slice(ptys), ret_ty, fd.effect_flags, fd.abi_mode, meta, fd.span,
	)
	lc.fn_def_to_ext[fn_idx] = ext_id
	core_ir.set_func_extern(lc.b, cfn, ext_id)
	core_ir.begin_func_locals(lc.b, cfn)
	for pi := u32(0); pi < val_cnt; pi += 1 {
		_, _ = core_ir.add_func_param(lc.b, cfn, core_ir.Core_Local{type_id = ptys.items[pi]})
	}
	for pi := val_cnt; pi < ptys.count; pi += 1 {
		_, _ = core_ir.add_func_cap_param(
			lc.b, cfn, core_ir.Core_Local{type_id = ptys.items[pi], is_cap = true},
		)
	}
}

@(private = "file")
reserve_all_funcs_and_globals :: proc(lc: ^Lower_Ctx) {
	s := lc.s
	ptys: Dyn_Buf(base.Type_Id)
	buf_init(&ptys, 32)
	defer buf_destroy(&ptys, lc.scratch)
	for i := u32(1); i < s.fn_defs.count; i += 1 {
		fd := s.fn_defs.items[i]
		if .Macro in fd.attrs {
			continue
		}
		ret_ty := lc.cty_unit
		buf_clear(&ptys)
		if fd.fn_type != base.INVALID_TYPE {
			ft := resolve_type_root(&s.tp, fd.fn_type)
			if s.tp.kinds.items[u32(ft)] == .Fn {
				fdesc := get_fn_desc(&s.tp, ft)
				ret_ty = lower_type(lc, fdesc.ret_type)
				for p in get_fn_params(&s.tp, fdesc) {
					_, _ = buf_push(&ptys, lc.scratch, lower_type(lc, p))
				}
			}
		}
		flags: core_ir.Core_Flags
		if fd.is_exported {
			flags += {.Is_Exported}
		}
		if fd.is_method {
			flags += {.Is_Method}
		}
		cfn, _ := core_ir.reserve_func(
			lc.b, fd.name, ret_ty, fd.effect_flags, fd.abi_mode, flags, fd.span,
		)
		lc.fn_def_to_core[i] = cfn
		s.fn_defs.items[i].core_fn_id = cfn
		if fd.is_imported || (.Extern in fd.attrs) || (.Macro in fd.attrs) {
			register_extern_fn_stub(lc, i, fd, cfn, &ptys, ret_ty)
		}
	}
	for i := u32(1); i < s.bind_defs.count; i += 1 {
		bd := s.bind_defs.items[i]
		gty := lower_type(lc, bd.type_id)
		gflags: core_ir.Core_Flags = {.Is_Exported} if bd.is_exported else {}
		gid, _ := core_ir.add_global(lc.b, bd.name, gty, base.INVALID_CORE, gflags, bd.span)
		lc.bind_def_to_core[i] = gid
	}
	bind_type_close_fns(lc)
}

@(private = "file")
bind_type_close_fns :: proc(lc: ^Lower_Ctx) {
	s := lc.s
	for i := u32(1); i < s.type_defs.count; i += 1 {
		td := s.type_defs.items[i]
		if td.close_fn != INVALID_FN_DEF && lc.type_def_to_core[i] != base.INVALID_TYPE {
			ctid := u32(lc.type_def_to_core[i])
			lc.b.types_table.items[ctid].close_fn = lc.fn_def_to_core[u32(td.close_fn)]
		}
	}
	for iv in buf_slice(&lc.inst_variants) {
		td := s.type_defs.items[iv.td_id]
		if td.close_fn != INVALID_FN_DEF {
			lc.b.types_table.items[u32(iv.core_ty)].close_fn = lc.fn_def_to_core[u32(td.close_fn)]
		}
	}
}

try_lower_simple_const :: proc(lc: ^Lower_Ctx, node: base.Node_Id) -> (base.Core_Id, bool) {
	s := lc.s
	k := ast.ast_get_kind(s.ast_mod, node)
	sp := ast.ast_get_span(s.ast_mod, node)
	switch k {
	case .Lit_Unit:
		id, _ := core_ir.emit_const_unit(lc.b, lc.cty_unit, sp)
		return id, true
	case .Lit_Bool:
		v := ast.ast_get_data(s.ast_mod, node).a != 0
		id, _ := core_ir.emit_const_bool(lc.b, lc.cty_bool, v, sp)
		return id, true
	case .Lit_Int:
		ty := lower_type(lc, s.node_types[u32(node)])
		val := get_ast_int_val(s, node)
		if core_type_kind(lc, ty) == .Float {
			id, _ := core_ir.emit_const_float(lc.b, lc.cty_float, f64(val), sp)
			return id, true
		}
		id, _ := core_ir.emit_const_int(lc.b, lc.cty_int, val, sp)
		return id, true
	case .Lit_Float:
		id, _ := core_ir.emit_const_float(lc.b, lc.cty_float, get_ast_float_val(s, node), sp)
		return id, true
	case .Lit_String:
		id, _ := core_ir.emit_const_string(lc.b, lc.cty_string, get_ast_string_lit(s, node), sp)
		return id, true
	case .Invalid, .Error, .Module, .Import_Decl, .Attr, .Macro_Invoke, .Fn_Decl, .Type_Decl,
		.Effect_Decl, .Handler_Decl, .Binding_Decl, .Field_Decl, .Ctor_Decl, .Fn_Sig, .Type_Alias,
		.Type_Distinct, .Type_Ability, .Type_Record, .Type_Struct, .Type_Variant, .Type_Opaque,
		.String_Interp,
		.Format_Part, .Ident_Lower, .Ident_Upper, .Wildcard, .Field_Accessor, .Unary_Op,
		.Binary_Op, .Assign, .Bind_Pattern, .Field_Access, .Index_Access, .Call, .Named_Arg,
		.Record_Lit, .Record_Field,
		.Record_Spread, .Tuple_Lit, .List_Lit, .Map_Lit, .Map_Entry, .Range_Expr, .Block,
		.If_Expr, .Match_Expr, .Match_Arm, .For_Expr, .While_Expr, .Loop_Expr, .Break_Stmt,
		.Continue_Stmt, .Return_Stmt, .Defer_Stmt, .Use_Bind, .Use_Expr, .Use_Handle, .Lambda,
		.Do_Block, .Handle_Expr, .Handler_Clause, .Value_Clause, .Path_Expr, .Typed_Expr,
		.Paren_Expr, .Pat_Wildcard, .Pat_Ident, .Pat_Lit_Int, .Pat_Lit_Float, .Pat_Lit_Bool,
		.Pat_Lit_String, .Pat_Unit, .Pat_Ctor, .Pat_Record, .Pat_Record_Field, .Pat_Tuple,
		.Pat_List, .Pat_List_Rest, .Pat_Or, .Ty_Named, .Ty_Var, .Ty_Fn, .Ty_Tuple, .Ty_Unit,
		.Ty_Record, .Ty_Record_Field, .Ty_Effect_Row, .Ty_Effect_Entry, .Ty_Fail_Set,
		.Ty_Error_Union, .Ty_Constraint, .Param, .Type_Param:
		return base.INVALID_CORE, false
	}
	unreachable()
}

@(private = "file")
lower_all_globals :: proc(lc: ^Lower_Ctx) {
	s := lc.s
	for i := u32(1); i < s.bind_defs.count; i += 1 {
		bd := s.bind_defs.items[i]
		if bd.is_imported || bd.ast_node == base.INVALID_NODE {
			continue
		}
		d := ast.ast_get_data(s.ast_mod, bd.ast_node)
		ex := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
		if len(ex) < 3 {
			continue
		}
		init_node := base.Node_Id(ex[2])
		gid := u32(lc.bind_def_to_core[i])
		if cid, simple := try_lower_simple_const(lc, init_node); simple {
			lc.b.globals.items[gid].init = cid
			continue
		}
		gty := lc.b.globals.items[gid].type_id
		tname := make_synth_sym(lc, "__init_glob_")
		tfn, _ := core_ir.reserve_func(lc.b, tname, gty, {}, .Pure, {}, bd.span)
		_, _ = buf_push(&lc.pending, lc.scratch, Pending_Closure{
			kind = .Global_Thunk, core_fn = tfn, ast_node = init_node,
		})
		call_id, _ := core_ir.emit_call_direct(lc.b, tfn, nil, nil, gty, {}, {}, .Pure, bd.span)
		lc.b.globals.items[gid].init = call_id
	}
}

@(private = "file")
add_fn_dict_cap_params :: proc(lc: ^Lower_Ctx, cfn: base.Func_Id, fd: Fn_Def) {
	s := lc.s
	buf_clear(&lc.cur_dict_params)
	for d_i := u32(0); d_i < u32(fd.abil_params_len); d_i += 1 {
		req := s.fn_abil_reqs.items[fd.abil_params_start + d_i]
		dloc, _ := core_ir.add_func_cap_param(lc.b, cfn, core_ir.Core_Local{
			name = make_synth_sym(lc, "__dict_"), type_id = lc.cty_poly, ownership = .Lent,
		})
		_, _ = buf_push(&lc.cur_dict_params, lc.scratch, Active_Dict_Param{
			gen_idx = req.gen_idx, abil_def = req.abil_def, local_id = dloc,
		})
	}
}

@(private = "file")
mark_fn_no_uip_if_clean :: proc(lc: ^Lower_Ctx, cfn: base.Func_Id, start_op: u32) {
	end_op := lc.b.node_count
	for i := start_op; i < end_op; i += 1 {
		op := lc.b.ops[i]
		if op == .Record_Update || op == .List_Set ||
			(op == .List_Op && core_ir.List_Prim_Kind(lc.b.data[i].b) == .Push) {
			return
		}
	}
	lc.b.funcs.items[u32(cfn)].no_uip_ops = true
}

@(private = "file")
lower_single_local_fn :: proc(
	lc: ^Lower_Ctx,
	fn_id: Fn_Def_Id,
	cfn: base.Func_Id,
	spec_async: bool,
	spec_fail: bool,
) {
	s := lc.s
	fd := s.fn_defs.items[u32(fn_id)]
	start_op := lc.b.node_count
	lc.cur_core_fn = cfn
	fn_desc := lc.b.funcs.items[u32(cfn)]
	lc.cur_fn_is_cps = fn_desc.abi_mode == .Cps || fn_desc.abi_mode == .Async_Cps
	lc.cur_fn_eff_flags = fn_desc.effect_flags
	lc.cur_spec_async = spec_async
	lc.cur_spec_fail = spec_fail
	lc.tail_barrier = 0
	buf_clear(&lc.cur_dict_params)
	buf_clear(&lc.active_caps)
	buf_clear(&lc.escape_routes)
	lc_reset_locals(lc)
	core_ir.begin_func_locals(lc.b, cfn)
	box_stmts: Dyn_Buf(base.Core_Id)
	buf_init(&box_stmts)
	defer buf_destroy(&box_stmts, lc.scratch)
	for p := u32(0); p < u32(fd.params_len); p += 1 {
		lsym := s.fn_param_locals.items[fd.params_start + p]
		loc := s.locals.items[u32(lsym)]
		pty := lower_type(lc, loc.type_id)
		esc := core_ir.Escape_Mode.Second_Class
		if loc.esc_node != INVALID_ESC_NODE {
			esc = s.esc_modes.items[u32(loc.esc_node)]
		}
		is_aff := type_is_affine(s, loc.type_id)
		own := core_ir.Ownership_Mode.Sink if (is_aff && !loc.is_affine_lent) else .Lent
		cloc, _ := core_ir.add_func_param(lc.b, cfn, core_ir.Core_Local{
			name = loc.name, type_id = pty, ownership = own, escape = esc,
			is_affine = is_aff, is_mutated = loc.is_mutated,
		})
		lc_set_local(lc, u32(lsym), cloc)
	}
	add_fn_dict_cap_params(lc, cfn, fd)
	add_fn_eff_cap_params(lc, cfn, fd)
	d := ast.ast_get_data(s.ast_mod, fd.ast_node)
	ex := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	body_node := base.Node_Id(ex[4])
	for p := u32(0); p < u32(fd.params_len); p += 1 {
		lsym := s.fn_param_locals.items[fd.params_start + p]
		if s.locals.items[u32(lsym)].mutated_by_do {
			box_param_in_ref(lc, lsym, &box_stmts)
		}
	}
	init_fn_sink_param_guards(lc, fd, &box_stmts)
	body_core := lower_block(lc, body_node)
	body_core = wrap_fn_sink_param_drops(lc, fd, body_core)
	if box_stmts.count > 0 {
		_, _ = buf_push(&box_stmts, lc.scratch, body_core)
		rty := lc.b.types[u32(body_core)]
		body_core, _ = core_ir.emit_seq(lc.b, buf_slice(&box_stmts), rty, fd.span)
	}
	core_ir.set_func_body(lc.b, cfn, body_core)
	mark_fn_no_uip_if_clean(lc, cfn, start_op)
}

@(private = "file")
lower_synth_default_fn :: proc(lc: ^Lower_Ctx, fd: Fn_Def, cfn: base.Func_Id) {
	start_op := lc.b.node_count
	lc.cur_core_fn = cfn
	lc.cur_fn_is_cps = false
	lc.cur_fn_eff_flags = {}
	lc.cur_spec_async = false
	lc.cur_spec_fail = false
	lc.tail_barrier = 0
	buf_clear(&lc.cur_dict_params)
	buf_clear(&lc.active_caps)
	buf_clear(&lc.escape_routes)
	lc_reset_locals(lc)
	core_ir.begin_func_locals(lc.b, cfn)
	body := lower_expr(lc, fd.ast_node)
	core_ir.set_func_body(lc.b, cfn, body)
	mark_fn_no_uip_if_clean(lc, cfn, start_op)
}

@(private = "file")
lower_all_local_fns :: proc(lc: ^Lower_Ctx) {
	s := lc.s
	for i := u32(1); i < s.fn_defs.count; i += 1 {
		fd := s.fn_defs.items[i]
		if fd.is_imported || (.Extern in fd.attrs) || (.Macro in fd.attrs) {
			continue
		}
		if fd.is_synth_hdl_ctor {
			lower_synth_hdl_ctor_fn(lc, fd, lc.fn_def_to_core[i])
			continue
		}
		if fd.ast_node == base.INVALID_NODE {
			continue
		}
		if fd.is_synth_default {
			lower_synth_default_fn(lc, fd, lc.fn_def_to_core[i])
			continue
		}
		lower_single_local_fn(lc, Fn_Def_Id(i), lc.fn_def_to_core[i], false, false)
	}
}

@(private = "file")
box_param_in_ref :: proc(lc: ^Lower_Ctx, lsym: Local_Sym, stmts: ^Dyn_Buf(base.Core_Id)) {
	loc := lc.s.locals.items[u32(lsym)]
	orig_cloc := lc.local_map[u32(lsym)]
	elem_ty := lower_type(lc, loc.type_id)
	ref_ty, _ := core_ir.add_type(lc.b, core_ir.Core_Type_Desc{kind = .Ref, elem_type = elem_ty})
	ref_loc, _ := core_ir.add_func_local(lc.b, lc.cur_core_fn, core_ir.Core_Local{
		name = make_synth_sym(lc, "__ref_"), type_id = ref_ty,
	})
	get_id, _ := core_ir.emit_local_get(lc.b, orig_cloc, elem_ty, loc.span)
	rnew, _ := core_ir.emit_node(
		lc.b, .Ref_New, ref_ty, core_ir.Core_Node_Data{a = u32(get_id)}, {}, {}, .Pure, loc.span,
	)
	bind, _ := core_ir.emit_let_bind(lc.b, ref_loc, rnew, lc.cty_unit, loc.span)
	_, _ = buf_push(stmts, lc.scratch, bind)
	lc_set_local(lc, u32(lsym), ref_loc)
	lc_set_boxed(lc, u32(lsym))
}

@(private = "file")
enqueue_tests_and_main :: proc(lc: ^Lower_Ctx) {
	s := lc.s
	for t in buf_slice(&s.tests) {
		has_async := row_has_effect_sym(s, t.body_eff_row, s.prelude.s_async_eff)
		eff: core_ir.Effect_Flags = {.Async} if has_async else {}
		abi := core_ir.compute_abi_mode(eff)
		tfn, _ := core_ir.reserve_func(lc.b, t.name, lc.cty_unit, eff, abi, {}, t.span)
		_, _ = buf_push(&lc.pending, lc.scratch, Pending_Closure{
			kind = .Test_Body, core_fn = tfn, ast_node = t.body,
		})
		_ = core_ir.add_test(lc.b, t.name, tfn, t.span)
	}
	has_non_test_top := false
	for expr in buf_slice(&s.top_exprs) {
		r := s.node_res[u32(expr)]
		if r.kind != .Prelude_Fn || Prelude_Fn_Kind(r.id) != .Test {
			has_non_test_top = true
			break
		}
	}
	if has_non_test_top {
		mname, _ := base.intern_string(s.interner, "__module_main")
		mfn, _ := core_ir.reserve_func(lc.b, mname, lc.cty_unit)
		_, _ = buf_push(&lc.pending, lc.scratch, Pending_Closure{kind = .Top_Main, core_fn = mfn})
	}
}

@(private = "file")
drain_pending_closures :: proc(lc: ^Lower_Ctx) {
	cursor: u32 = 0
	for cursor < lc.pending.count {
		pc := lc.pending.items[cursor]
		cursor += 1
		if pc.kind == .Async_Spec_Fn {
			fn_desc := lc.b.funcs.items[u32(pc.core_fn)]
			lower_single_local_fn(
				lc, Fn_Def_Id(pc.aux_id), pc.core_fn, true, .Fail in fn_desc.effect_flags,
			)
			continue
		}
		lc.cur_core_fn = pc.core_fn
		fn_desc := lc.b.funcs.items[u32(pc.core_fn)]
		lc.cur_fn_is_cps = fn_desc.abi_mode == .Cps || fn_desc.abi_mode == .Async_Cps
		lc.cur_fn_eff_flags = fn_desc.effect_flags
		lc.cur_spec_async = false
		lc.cur_spec_fail = false
		lc.tail_barrier = 0
		buf_clear(&lc.cur_dict_params)
		buf_clear(&lc.active_caps)
		buf_clear(&lc.escape_routes)
		lc_reset_locals(lc)
		core_ir.begin_func_locals(lc.b, pc.core_fn)
		switch pc.kind {
		case .Ast_Closure:
			lower_pending_ast_closure(lc, pc)
		case .Field_Accessor:
			lower_pending_field_accessor(lc, pc)
		case .Bound_Method:
			lower_pending_bound_method(lc, pc)
		case .Prelude_Fn_Ref:
			lower_pending_prelude_fn_ref(lc, pc)
		case .Global_Thunk:
			body := lower_expr(lc, pc.ast_node)
			core_ir.set_func_body(lc.b, pc.core_fn, body)
		case .Test_Body:
			body := lower_test_body_closure(lc, pc.ast_node)
			core_ir.set_func_body(lc.b, pc.core_fn, body)
		case .Top_Main:
			lower_pending_top_main(lc, pc.core_fn)
		case .Use_Cont:
			lower_pending_use_cont(lc, pc)
		case .Hdl_Clause:
			lower_pending_hdl_clause(lc, pc)
		case .Hdl_Value_Clause:
			lower_pending_hdl_value_clause(lc, pc)
		case .Inline_Eff_Clause:
			lower_pending_inline_eff_clause(lc, pc)
		case .Inline_Eff_Group:
			lower_pending_inline_eff_group(lc, pc)
		case .Inline_Fail_Clause:
			lower_pending_inline_fail_clause(lc, pc)
		case .Inline_Fail_Group:
			lower_pending_inline_fail_group(lc, pc)
		case .Inline_Value_Clause:
			lower_pending_inline_value_clause(lc, pc)
		case .Cps_Body_Lift:
			lower_pending_cps_body_lift(lc, pc)
		case .Escape_Abort_Clause:
			lower_pending_escape_abort_clause(lc, pc)
		case .Agg_Drop_Fn:
			lower_pending_agg_drop_fn(lc, pc)
		case .Async_Wrap_Call:
			lower_pending_async_wrap_call(lc, pc)
		case .Async_Spec_Fn:
			unreachable()
		}
	}
}

@(private = "file")
populate_exports :: proc(lc: ^Lower_Ctx) {
	s := lc.s
	for i := u32(1); i < s.fn_defs.count; i += 1 {
		fd := s.fn_defs.items[i]
		if !fd.is_imported && fd.is_exported && !(.Macro in fd.attrs) {
			_ = core_ir.add_export(lc.b, core_ir.Core_Export_Desc{
				name = fd.name, kind = .Func, func_id = lc.fn_def_to_core[i],
				js_export = fd.js_export, span = fd.span,
			})
		}
	}
	for i := u32(1); i < s.bind_defs.count; i += 1 {
		bd := s.bind_defs.items[i]
		if !bd.is_imported && bd.is_exported {
			_ = core_ir.add_export(lc.b, core_ir.Core_Export_Desc{
				name = bd.name, kind = .Global, global_id = lc.bind_def_to_core[i],
				js_export = bd.js_export, span = bd.span,
			})
		}
	}
	for i := u32(1); i < s.type_defs.count; i += 1 {
		td := s.type_defs.items[i]
		if !td.is_imported && td.is_exported && lc.type_def_to_core[i] != base.INVALID_TYPE {
			_ = core_ir.add_export(lc.b, core_ir.Core_Export_Desc{
				name = td.name, kind = .Type, type_id = lc.type_def_to_core[i], span = td.span,
			})
		}
	}
}

@(private = "file")
init_lower_ctx_bufs :: proc(lc: ^Lower_Ctx, s: ^Sema, scratch_alloc: mem.Allocator) -> bool {
	buf_init(&lc.pending)
	buf_init(&lc.pending_caps)
	buf_init(&lc.pending_dicts)
	buf_init(&lc.pending_eff_caps)
	buf_init(&lc.pending_latent_effs)
	buf_init(&lc.cur_dict_params)
	buf_init(&lc.active_caps)
	buf_init(&lc.escape_routes)
	buf_init(&lc.agg_drop_fns)
	buf_init(&lc.touched_locals)
	buf_init(&lc.sema_to_core_type, max(u32(64), s.tp.kinds.count * 2 + 64))
	_, ok0 := buf_reserve(&lc.sema_to_core_type, scratch_alloc, s.tp.kinds.count)
	if ok0 {
		mem.zero_slice(buf_slice(&lc.sema_to_core_type))
	}
	ok1, ok2, ok3, ok4, ok5, ok6: bool
	ok7, ok8, ok9, ok10, ok11, ok12, ok13: bool
	lc.type_def_to_core, ok1 = alloc_zero_slice(scratch_alloc, base.Type_Id, s.type_defs.count)
	lc.fn_def_to_core, ok2 = alloc_zero_slice(scratch_alloc, base.Func_Id, s.fn_defs.count)
	lc.spec_async_fn, ok12 = alloc_zero_slice(scratch_alloc, base.Func_Id, s.fn_defs.count)
	lc.spec_async_fail_fn, ok13 = alloc_zero_slice(scratch_alloc, base.Func_Id, s.fn_defs.count)
	lc.fn_def_to_ext, ok3 = alloc_zero_slice(scratch_alloc, core_ir.Extern_Id, s.fn_defs.count)
	lc.bind_def_to_core, ok4 = alloc_zero_slice(scratch_alloc, core_ir.Global_Id, s.bind_defs.count)
	lc.local_map, ok5 = alloc_zero_slice(scratch_alloc, core_ir.Local_Id, s.locals.count)
	lc.boxed_ref, ok6 = alloc_zero_slice(scratch_alloc, bool, s.locals.count)
	lc.affine_guards, ok7 = alloc_zero_slice(scratch_alloc, core_ir.Local_Id, s.locals.count)
	n_eff := max(u32(1), s.eff_defs.count)
	lc.eff_def_to_core, ok8 = alloc_zero_slice(scratch_alloc, base.Effect_Id, n_eff)
	lc.eff_is_control, ok9 = alloc_zero_slice(scratch_alloc, bool, n_eff)
	lc.eff_is_multi, ok10 = alloc_zero_slice(scratch_alloc, bool, n_eff)
	n_hdl := max(u32(1), s.hdl_defs.count)
	lc.hdl_def_to_core, ok11 = alloc_zero_slice(scratch_alloc, base.Handler_Id, n_hdl)
	if s.call_inst_effs.count > 0 &&
		sym_index_init(&lc.call_inst_eff_idx, scratch_alloc, s.call_inst_effs.count) {
		for site, si in buf_slice(&s.call_inst_effs) {
			sym_index_insert(&lc.call_inst_eff_idx, base.Str_Id(site.call_node), u32(si) + 1)
		}
	}
	if s.call_dict_sites.count > 0 &&
		sym_index_init(&lc.call_dict_site_idx, scratch_alloc, s.call_dict_sites.count) {
		for site, si in buf_slice(&s.call_dict_sites) {
			sym_index_insert(&lc.call_dict_site_idx, base.Str_Id(site.call_node), u32(si) + 1)
		}
	}
	return ok0 && ok1 && ok2 && ok3 && ok4 && ok5 && ok6 && ok7 && ok8 && ok9 && ok10 && ok11 &&
		ok12 && ok13
}

@(private = "file")
destroy_lower_ctx_bufs :: proc(lc: ^Lower_Ctx, scratch_alloc: mem.Allocator) {
	buf_destroy(&lc.sema_to_core_type, scratch_alloc)
	free_typed_slice(scratch_alloc, lc.type_def_to_core)
	free_typed_slice(scratch_alloc, lc.fn_def_to_core)
	free_typed_slice(scratch_alloc, lc.spec_async_fn)
	free_typed_slice(scratch_alloc, lc.spec_async_fail_fn)
	free_typed_slice(scratch_alloc, lc.fn_def_to_ext)
	free_typed_slice(scratch_alloc, lc.bind_def_to_core)
	free_typed_slice(scratch_alloc, lc.local_map)
	free_typed_slice(scratch_alloc, lc.boxed_ref)
	free_typed_slice(scratch_alloc, lc.affine_guards)
	free_typed_slice(scratch_alloc, lc.eff_def_to_core)
	free_typed_slice(scratch_alloc, lc.eff_is_control)
	free_typed_slice(scratch_alloc, lc.eff_is_multi)
	free_typed_slice(scratch_alloc, lc.hdl_def_to_core)
	sym_index_destroy(&lc.call_inst_eff_idx, scratch_alloc)
	sym_index_destroy(&lc.call_dict_site_idx, scratch_alloc)
	buf_destroy(&lc.pending, scratch_alloc)
	buf_destroy(&lc.pending_caps, scratch_alloc)
	buf_destroy(&lc.pending_dicts, scratch_alloc)
	buf_destroy(&lc.pending_eff_caps, scratch_alloc)
	buf_destroy(&lc.pending_latent_effs, scratch_alloc)
	buf_destroy(&lc.cur_dict_params, scratch_alloc)
	buf_destroy(&lc.active_caps, scratch_alloc)
	buf_destroy(&lc.escape_routes, scratch_alloc)
	buf_destroy(&lc.agg_drop_fns, scratch_alloc)
	buf_destroy(&lc.inst_variants, scratch_alloc)
	buf_destroy(&lc.inst_variant_args, scratch_alloc)
	buf_destroy(&lc.touched_locals, scratch_alloc)
}

lower_to_core_ir :: proc(
	s: ^Sema,
	b: ^core_ir.Core_Builder,
	scratch_alloc: mem.Allocator,
	run_analyses := true,
) -> (core_ir.Core_Module, core_ir.Verify_Result, bool) {
	assert(s != nil && b != nil)
	assert(scratch_alloc.procedure != nil)
	lc := Lower_Ctx{s = s, b = b, scratch = scratch_alloc}
	ok_bufs := init_lower_ctx_bufs(&lc, s, scratch_alloc)
	defer destroy_lower_ctx_bufs(&lc, scratch_alloc)
	if !ok_bufs || !init_core_prims(&lc) {
		return {}, core_ir.Verify_Result{ok = false, reason = .Scratch_Alloc_Failed}, false
	}
	ast_n := ast.ast_node_count(s.ast_mod)
	node_hint := max(u32(64), (ast_n * 2) / 3 + 64)
	extra_hint := max(u32(128), (ast_n * 2) / 3 + 64)
	local_hint := max(u32(32), s.locals.count + 64)
	fn_hint := max(u32(16), s.fn_defs.count + 16)
	type_hint := max(u32(32), s.type_defs.count + s.tp.kinds.count / 4 + 32)
	_ = core_ir.builder_pre_size(b, node_hint, extra_hint, local_hint, fn_hint, type_hint)
	reserve_all_effects(&lc)
	reserve_nominal_types(&lc)
	populate_all_effects(&lc)
	reserve_all_funcs_and_globals(&lc)
	reserve_all_handlers(&lc)
	lower_all_globals(&lc)
	lower_all_local_fns(&lc)
	enqueue_tests_and_main(&lc)
	drain_pending_closures(&lc)
	populate_exports(&lc)
	mod := core_ir.builder_finish(b)
	if run_analyses {
		_ = core_ir.compute_may_touch_sync_fail(&mod, scratch_alloc)
		_ = core_ir.compute_uniqueness_flags(&mod, scratch_alloc)
	}
	when ODIN_DEBUG || ODIN_TEST {
		vres := core_ir.verify_module(&mod, scratch_alloc)
		return mod, vres, vres.ok
	} else {
		return mod, core_ir.Verify_Result{ok = true}, true
	}
}
