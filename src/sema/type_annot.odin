package sema

import "exp:ast"
import "exp:base"

Ty_Param_Binding :: struct {
	name:       base.Str_Id,
	type_id:    base.Type_Id,
	row_id:     base.Row_Id,
	err_row_id: base.Row_Id,
	row_domain: Row_Domain,
	is_row:     bool,
}

Ty_Env :: struct {
	bindings:       []Ty_Param_Binding,
	dyn_binds:      ^Dyn_Buf(Ty_Param_Binding),
	level:          u16,
	use_var:        bool,
	use_rigid_rows: bool,
	self_ty:        base.Type_Id,
}

find_ty_env_binding :: proc(env: ^Ty_Env, name: base.Str_Id) -> (Ty_Param_Binding, bool) {
	if env == nil {
		return Ty_Param_Binding{}, false
	}
	sl := buf_slice(env.dyn_binds) if env.dyn_binds != nil else env.bindings
	for b in sl {
		if b.name == name {
			return b, true
		}
	}
	return Ty_Param_Binding{}, false
}

@(private = "file")
bind_implicit_row_var :: proc(
	s: ^Sema,
	env: ^Ty_Env,
	sym: base.Str_Id,
	domain: Row_Domain,
) -> (base.Row_Id, base.Row_Id) {
	if b, ok := find_ty_env_binding(env, sym); ok && b.is_row {
		if domain == .Effect && b.row_domain == .Effect {
			return b.row_id, b.err_row_id
		}
		if domain == .Error {
			if b.row_domain == .Error {
				return b.row_id, b.row_id
			}
			if b.row_domain == .Effect && b.err_row_id != base.INVALID_ROW {
				return b.err_row_id, b.err_row_id
			}
		}
		if domain == .Record && b.row_domain == .Record {
			return b.row_id, base.INVALID_ROW
		}
	}
	lvl := env.level if env != nil else s.current_level
	use_rigid := env != nil && env.use_rigid_rows
	row_id: base.Row_Id
	err_id := base.INVALID_ROW
	if use_rigid {
		row_id, _ = tp_new_row_rigid(&s.tp, domain, sym, lvl)
		if domain == .Effect {
			err_id, _ = tp_new_row_rigid(&s.tp, .Error, sym, lvl)
		}
	} else {
		row_id, _ = tp_new_row_var(&s.tp, domain, lvl)
		if domain == .Effect {
			err_id, _ = tp_new_row_var(&s.tp, .Error, lvl)
		}
	}
	if env != nil && env.dyn_binds != nil {
		_, _ = buf_push(env.dyn_binds, s.scratch_alloc, Ty_Param_Binding{
			name       = sym,
			row_id     = row_id,
			err_row_id = err_id,
			row_domain = domain,
			is_row     = true,
		})
	}
	return row_id, err_id
}

resolve_eff_head_node :: proc(
	s: ^Sema,
	h: base.Node_Id,
) -> (Eff_Def_Id, base.Str_Id, bool) {
	if ast.ast_get_kind(s.ast_mod, h) == .Path_Expr {
		hd := ast.ast_get_data(s.ast_mod, h)
		segs := ast.ast_get_extra_slice(s.ast_mod, hd.a, hd.b)
		if len(segs) == 2 {
			m_sym := map_ast_str(s, base.Str_Id(segs[0]))
			e_sym := map_ast_str(s, base.Str_Id(segs[1]))
			if imp, found := find_import_by_alias(s, m_sym); found {
				if eid, ok := find_imported_eff(s, imp.module_id, e_sym); ok {
					return eid, e_sym, true
				}
			}
			return INVALID_EFF_DEF, e_sym, false
		}
	}
	nsym := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, h).a))
	eid, ok := find_eff_def(s, nsym)
	return eid, nsym, ok
}

@(private = "file")
resolve_builtin_named_type :: proc(
	s: ^Sema,
	name: base.Str_Id,
	args: []base.Type_Id,
	span: base.Byte_Span,
) -> (base.Type_Id, bool) {
	ps := &s.prelude
	if name == ps.s_unit {
		return TY_UNIT, true
	}
	if name == ps.s_never {
		return TY_NEVER, true
	}
	if name == ps.s_bool {
		return TY_BOOL, true
	}
	if name == ps.s_int {
		return TY_INT, true
	}
	if name == ps.s_float {
		return TY_FLOAT, true
	}
	if name == ps.s_string {
		return TY_STRING, true
	}
	if name == ps.s_bytes {
		return TY_BYTES, true
	}
	if name == ps.s_range {
		return TY_RANGE, true
	}
	if name == ps.s_semaphore {
		t, _ := tp_new_semaphore(&s.tp)
		return t, true
	}
	return resolve_builtin_generic_type(s, name, args, span)
}

get_type_full_ctor_mask :: proc(s: ^Sema, raw_ty: base.Type_Id) -> u64 {
	if raw_ty == base.INVALID_TYPE {
		return 1
	}
	ty := resolve_type_root(&s.tp, raw_ty)
	if s.tp.kinds.items[u32(ty)] == .Variant {
		td := s.type_defs.items[s.tp.a.items[u32(ty)]]
		if td.ctors_len == 0 {
			return 1
		}
		if td.ctors_len >= 64 {
			return max(u64)
		}
		return (u64(1) << u64(td.ctors_len)) - 1
	}
	return 1
}

get_error_type_label :: proc(s: ^Sema, raw_ty: base.Type_Id) -> base.Str_Id {
	if raw_ty == base.INVALID_TYPE {
		return s.prelude.s_fail_eff
	}
	ty := resolve_type_root(&s.tp, raw_ty)
	idx := u32(ty)
	k := s.tp.kinds.items[idx]
	if k == .Variant || k == .Distinct || k == .Opaque_Extern {
		return s.type_defs.items[s.tp.a.items[idx]].name
	}
	if k == .Record && s.tp.b.items[idx] != 0 {
		return s.type_defs.items[s.tp.b.items[idx]].name
	}
	return s.prelude.s_fail_eff
}

@(private = "file")
lower_handler_type_arg :: proc(
	s: ^Sema,
	arg_node: base.Node_Id,
	env: ^Ty_Env,
	depth: u32,
	span: base.Byte_Span,
) -> base.Type_Id {
	if ast.ast_get_kind(s.ast_mod, arg_node) != .Ty_Named {
		emit_sema_error(s, .E0031_Unresolved_Effect, span, "expected effect name in Handler<...>")
		return base.INVALID_TYPE
	}
	nd := ast.ast_get_data(s.ast_mod, arg_node)
	nitems := ast.ast_get_extra_slice(s.ast_mod, nd.a, nd.b)
	if len(nitems) == 0 {
		return base.INVALID_TYPE
	}
	h := base.Node_Id(nitems[0])
	eff_id, _, ok := resolve_eff_head_node(s, h)
	if !ok {
		emit_sema_error(s, .E0031_Unresolved_Effect, span, "unresolved effect in Handler<...>")
		return base.INVALID_TYPE
	}
	eargs: Dyn_Buf(base.Type_Id)
	buf_init(&eargs, 16)
	defer buf_destroy(&eargs, s.scratch_alloc)
	for i := 1; i < len(nitems); i += 1 {
		at := lower_type_node(s, base.Node_Id(nitems[i]), env, depth + 1)
		_, _ = buf_push(&eargs, s.scratch_alloc, at)
	}
	t, _ := tp_new_handler(&s.tp, eff_id, buf_slice(&eargs))
	return t
}

@(private = "file")
lower_error_union_type_arg :: proc(
	s: ^Sema,
	items: []u32,
	env: ^Ty_Env,
) -> base.Type_Id {
	err_r: base.Row_Id
	if len(items) >= 2 && ast.ast_get_kind(s.ast_mod, base.Node_Id(items[1])) == .Ty_Var {
		vn := base.Node_Id(items[1])
		sym := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, vn).a))
		err_r, _ = bind_implicit_row_var(s, env, sym, .Error)
	} else {
		lvl := env.level if env != nil else s.current_level
		err_r, _ = tp_new_row_var(&s.tp, .Error, lvl)
	}
	t, _ := tp_new_error_union(&s.tp, err_r)
	return t
}

@(private = "file")
lower_ty_fail_set :: proc(
	s: ^Sema,
	node: base.Node_Id,
	env: ^Ty_Env,
	depth: u32,
) -> base.Type_Id {
	data := ast.ast_get_data(s.ast_mod, node)
	span := ast.ast_get_span(s.ast_mod, node)
	items := ast.ast_get_extra_slice(s.ast_mod, data.a, data.b)
	if len(items) == 0 {
		return base.INVALID_TYPE
	}
	base_ty := lower_type_node(s, base.Node_Id(items[0]), env, depth + 1)
	rbase := resolve_type_root(&s.tp, base_ty)
	mask: u64 = 0
	if rbase != base.INVALID_TYPE && s.tp.kinds.items[u32(rbase)] == .Variant {
		td := s.type_defs.items[s.tp.a.items[u32(rbase)]]
		for i := 1; i < len(items); i += 1 {
			cn := base.Node_Id(items[i])
			csym := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, cn).a))
			found := false
			for c := u32(0); c < u32(td.ctors_len); c += 1 {
				cd := s.ctor_defs.items[td.ctors_start + c]
				if cd.name == csym {
					if cd.tag < 64 {
						mask |= (u64(1) << u64(cd.tag))
					}
					found = true
					break
				}
			}
			if !found {
				emit_sema_error(s, .E0029_Unresolved_Name, span, "unknown error constructor")
			}
		}
	}
	if mask == 0 {
		mask = get_type_full_ctor_mask(s, base_ty)
	}
	cs, _ := tp_new_ctor_set_const(&s.tp, mask)
	t, _ := tp_new_fail_set(&s.tp, base_ty, cs)
	return t
}

@(private = "file")
resolve_builtin_generic_type :: proc(
	s: ^Sema,
	name: base.Str_Id,
	args: []base.Type_Id,
	span: base.Byte_Span,
) -> (base.Type_Id, bool) {
	ps := &s.prelude
	if name == ps.s_option || name == ps.s_list || name == ps.s_vector || name == ps.s_ref ||
	   name == ps.s_fiber || name == ps.s_channel {
		if len(args) != 1 {
			emit_sema_error(s, .E0040_Arity_Mismatch, span, "expected 1 type argument")
			return base.INVALID_TYPE, true
		}
		if name == ps.s_option {
			t, _ := tp_new_option(&s.tp, args[0])
			return t, true
		}
		if name == ps.s_list {
			t, _ := tp_new_list(&s.tp, args[0])
			return t, true
		}
		if name == ps.s_vector {
			t, _ := tp_new_vector(&s.tp, args[0])
			return t, true
		}
		if name == ps.s_ref {
			t, _ := tp_new_ref(&s.tp, args[0])
			return t, true
		}
		if name == ps.s_fiber {
			t, _ := tp_new_fiber(&s.tp, args[0])
			return t, true
		}
		t, _ := tp_new_channel(&s.tp, args[0])
		return t, true
	}
	if name == ps.s_map {
		if len(args) != 2 {
			emit_sema_error(s, .E0040_Arity_Mismatch, span, "Map expects 2 type arguments")
			return base.INVALID_TYPE, true
		}
		t, _ := tp_new_map(&s.tp, args[0], args[1])
		return t, true
	}
	if name == ps.s_handler {
		t, _ := tp_new_handler(&s.tp, INVALID_EFF_DEF)
		return t, true
	}
	if name == ps.s_error {
		r, _ := tp_new_row_var(&s.tp, .Error, s.current_level)
		t, _ := tp_new_error_union(&s.tp, r)
		return t, true
	}
	return base.INVALID_TYPE, false
}

instantiate_type_def :: proc(
	s: ^Sema,
	def_id: Type_Def_Id,
	args: []base.Type_Id,
	span: base.Byte_Span,
) -> base.Type_Id {
	td := s.type_defs.items[u32(def_id)]
	if len(args) != int(td.tparams_len) {
		emit_sema_error(s, .E0040_Arity_Mismatch, span, "wrong number of type arguments")
		return base.INVALID_TYPE
	}
	switch td.kind {
	case .Invalid:
		return base.INVALID_TYPE
	case .Alias:
		if td.underlying_type == base.INVALID_TYPE {
			return base.INVALID_TYPE
		}
		if len(args) == 0 {
			return td.underlying_type
		}
		return subst_gen_args(s, td.underlying_type, args)
	case .Distinct:
		t, _ := tp_new_nominal(&s.tp, .Distinct, def_id, args)
		return t
	case .Variant, .Struct:
		t, _ := tp_new_nominal(&s.tp, .Variant, def_id, args)
		return t
	case .Opaque_Extern:
		t, _ := tp_new_nominal(&s.tp, .Opaque_Extern, def_id, args)
		return t
	case .Record:
		return build_named_record_type(s, def_id, args)
	}
	unreachable()
}

build_named_record_type :: proc(
	s: ^Sema,
	def_id: Type_Def_Id,
	args: []base.Type_Id,
) -> base.Type_Id {
	td := s.type_defs.items[u32(def_id)]
	entries: Dyn_Buf(Row_Entry)
	buf_init(&entries, u32(MAX_ROW_LEN))
	defer buf_destroy(&entries, s.scratch_alloc)
	for i := u32(0); i < u32(td.fields_len); i += 1 {
		fd := s.field_defs.items[td.fields_start + i]
		fty := fd.type_id
		if len(args) > 0 && fty != base.INVALID_TYPE {
			fty = subst_gen_args(s, fty, args)
		}
		fl := Row_Entry_Flags{.Has_Default} if (fd.has_default || fd.is_opt_auto) else {}
		re := make_row_entry(s.interner, fd.name, fty, 0, LIN_OPEN, fl)
		_, _ = buf_push(&entries, s.scratch_alloc, re)
	}
	row, _ := tp_new_row(&s.tp, .Record, buf_slice(&entries), base.INVALID_ROW)
	rec, _ := tp_new_record(&s.tp, row, def_id)
	return rec
}

subst_gen_args :: proc(s: ^Sema, ty: base.Type_Id, args: []base.Type_Id) -> base.Type_Id {
	buf_clear(&s.uc.inst_ty_vars)
	buf_clear(&s.uc.inst_row_vars)
	for a in args {
		_, _ = buf_push(&s.uc.inst_ty_vars, s.uc.state_alloc, a)
	}
	return inst_type_rec(&s.uc, ty, s.current_level, 0)
}

@(private = "file")
resolve_qualified_type_def :: proc(
	s: ^Sema,
	mod_alias: base.Str_Id,
	type_name: base.Str_Id,
	span: base.Byte_Span,
) -> (Type_Def_Id, bool) {
	imp, found := find_import_by_alias(s, mod_alias)
	if !found {
		emit_sema_error(s, .E0030_Unresolved_Type, span, "unresolved module in type path")
		return INVALID_TYPE_DEF, false
	}
	if td_id, ok := find_imported_type(s, imp.module_id, type_name); ok {
		return td_id, true
	}
	for i := u32(1); i < s.type_defs.count; i += 1 {
		td := s.type_defs.items[i]
		if td.origin_module == imp.module_id && td.name == type_name {
			return td.id, true
		}
	}
	emit_sema_error(s, .E0030_Unresolved_Type, span, "unresolved imported type")
	return INVALID_TYPE_DEF, false
}

@(private = "file")
lower_ty_named :: proc(
	s: ^Sema,
	node: base.Node_Id,
	env: ^Ty_Env,
	depth: u32,
) -> base.Type_Id {
	data := ast.ast_get_data(s.ast_mod, node)
	span := ast.ast_get_span(s.ast_mod, node)
	items := ast.ast_get_extra_slice(s.ast_mod, data.a, data.b)
	if len(items) == 0 {
		return base.INVALID_TYPE
	}
	head := base.Node_Id(items[0])
	head_kind := ast.ast_get_kind(s.ast_mod, head)
	if head_kind == .Ident_Upper {
		hsym := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, head).a))
		if hsym == s.prelude.s_handler {
			if len(items) != 2 {
				emit_sema_error(s, .E0040_Arity_Mismatch, span, "Handler expects 1 effect arg")
				return base.INVALID_TYPE
			}
			return lower_handler_type_arg(s, base.Node_Id(items[1]), env, depth, span)
		}
		if hsym == s.prelude.s_error {
			return lower_error_union_type_arg(s, items, env)
		}
	}
	arg_buf: Dyn_Buf(base.Type_Id)
	buf_init(&arg_buf, 32)
	defer buf_destroy(&arg_buf, s.scratch_alloc)
	for i := 1; i < len(items); i += 1 {
		arg_ty := lower_type_node(s, base.Node_Id(items[i]), env, depth + 1)
		_, _ = buf_push(&arg_buf, s.scratch_alloc, arg_ty)
	}
	if head_kind == .Path_Expr {
		hd := ast.ast_get_data(s.ast_mod, head)
		segs := ast.ast_get_extra_slice(s.ast_mod, hd.a, hd.b)
		if len(segs) == 2 {
			m_sym := map_ast_str(s, base.Str_Id(segs[0]))
			t_sym := map_ast_str(s, base.Str_Id(segs[1]))
			if def_id, ok := resolve_qualified_type_def(s, m_sym, t_sym, span); ok {
				return instantiate_type_def(s, def_id, buf_slice(&arg_buf), span)
			}
			return base.INVALID_TYPE
		}
	}
	name_sym := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, head).a))
	if def_id, ok := find_local_type_def(s, name_sym); ok {
		return instantiate_type_def(s, def_id, buf_slice(&arg_buf), span)
	}
	if bty, is_builtin := resolve_builtin_named_type(s, name_sym, buf_slice(&arg_buf), span);
	   is_builtin {
		return bty
	}
	emit_sema_error(s, .E0030_Unresolved_Type, span, "unresolved type name")
	return base.INVALID_TYPE
}

@(private = "file")
lower_ty_record :: proc(
	s: ^Sema,
	node: base.Node_Id,
	env: ^Ty_Env,
	depth: u32,
) -> base.Type_Id {
	data := ast.ast_get_data(s.ast_mod, node)
	items := ast.ast_get_extra_slice(s.ast_mod, data.a, data.b)
	if len(items) == 0 {
		t, _ := tp_new_record(&s.tp, ROW_EMPTY_REC)
		return t
	}
	tail_node := base.Node_Id(items[0])
	tail_row := base.INVALID_ROW
	if tail_node != base.INVALID_NODE {
		sym := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, tail_node).a))
		tail_row, _ = bind_implicit_row_var(s, env, sym, .Record)
	}
	entries: Dyn_Buf(Row_Entry)
	buf_init(&entries, u32(MAX_ROW_LEN))
	defer buf_destroy(&entries, s.scratch_alloc)
	for i := 1; i < len(items); i += 1 {
		fn_node := base.Node_Id(items[i])
		fd := ast.ast_get_data(s.ast_mod, fn_node)
		label := map_ast_str(s, base.Str_Id(fd.a))
		ty_node := base.Node_Id(fd.b)
		fl := Row_Entry_Flags{}
		if ast.ast_get_kind(s.ast_mod, fn_node) == .Field_Decl {
			pair := ast.ast_get_extra_slice(s.ast_mod, fd.b, fd.b + 2)
			ty_node = base.Node_Id(pair[0])
			if base.Node_Id(pair[1]) != base.INVALID_NODE {
				fl += {.Has_Default}
			}
		}
		fty := lower_type_node(s, ty_node, env, depth + 1)
		re := make_row_entry(s.interner, label, fty, 0, LIN_OPEN, fl)
		_, _ = buf_push(&entries, s.scratch_alloc, re)
	}
	row, _ := tp_new_row(&s.tp, .Record, buf_slice(&entries), tail_row)
	rec, _ := tp_new_record(&s.tp, row)
	return rec
}

@(private = "file")
lower_fail_entry_member :: proc(
	s: ^Sema,
	member: base.Node_Id,
	env: ^Ty_Env,
	depth: u32,
	lin: Lin_Id,
	err_entries: ^Dyn_Buf(Row_Entry),
	tail_err: ^base.Row_Id,
) {
	mk := ast.ast_get_kind(s.ast_mod, member)
	if mk == .Ty_Error_Union {
		md := ast.ast_get_data(s.ast_mod, member)
		for raw in ast.ast_get_extra_slice(s.ast_mod, md.a, md.b) {
			lower_fail_entry_member(
				s, base.Node_Id(raw), env, depth + 1, lin, err_entries, tail_err,
			)
		}
		return
	}
	if mk == .Ty_Var {
		sym := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, member).a))
		tail_err^, _ = bind_implicit_row_var(s, env, sym, .Error)
		return
	}
	if mk == .Ty_Fail_Set {
		fs := lower_ty_fail_set(s, member, env, depth + 1)
		if fs == base.INVALID_TYPE {
			return
		}
		err_ty := base.Type_Id(s.tp.a.items[u32(fs)])
		lbl := get_error_type_label(s, err_ty)
		_, _ = buf_push(err_entries, s.scratch_alloc, make_row_entry(s.interner, lbl, fs, 0, lin))
		return
	}
	err_ty := lower_type_node(s, member, env, depth + 1)
	if err_ty == base.INVALID_TYPE {
		return
	}
	mask := get_type_full_ctor_mask(s, err_ty)
	cs, _ := tp_new_ctor_set_const(&s.tp, mask)
	fs, _ := tp_new_fail_set(&s.tp, err_ty, cs)
	lbl := get_error_type_label(s, err_ty)
	_, _ = buf_push(err_entries, s.scratch_alloc, make_row_entry(s.interner, lbl, fs, 0, lin))
}

@(private = "file")
lower_effect_row_entry :: proc(
	s: ^Sema,
	entry: base.Node_Id,
	env: ^Ty_Env,
	depth: u32,
	eff_entries: ^Dyn_Buf(Row_Entry),
	err_entries: ^Dyn_Buf(Row_Entry),
	tail_err: ^base.Row_Id,
) {
	e_flags := ast.ast_get_flags(s.ast_mod, entry)
	lin := LIN_ONE if .Is_Linear_One in e_flags else LIN_OPEN
	eff_ty_node := base.Node_Id(ast.ast_get_data(s.ast_mod, entry).a)
	if ast.ast_get_kind(s.ast_mod, eff_ty_node) != .Ty_Named {
		return
	}
	nd := ast.ast_get_data(s.ast_mod, eff_ty_node)
	nitems := ast.ast_get_extra_slice(s.ast_mod, nd.a, nd.b)
	if len(nitems) == 0 {
		return
	}
	h := base.Node_Id(nitems[0])
	if ast.ast_get_kind(s.ast_mod, h) != .Path_Expr {
		nsym := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, h).a))
		if nsym == s.prelude.s_fail_eff {
			for j := 1; j < len(nitems); j += 1 {
				lower_fail_entry_member(
					s, base.Node_Id(nitems[j]), env, depth + 1, lin, err_entries, tail_err,
				)
			}
			return
		}
	}
	eff_id, nsym, ok := resolve_eff_head_node(s, h)
	if !ok {
		emit_sema_error(
			s, .E0031_Unresolved_Effect, ast.ast_get_span(s.ast_mod, eff_ty_node),
			"unresolved effect in effect row",
		)
		return
	}
	eargs: Dyn_Buf(base.Type_Id)
	buf_init(&eargs, 8)
	defer buf_destroy(&eargs, s.scratch_alloc)
	for j := 1; j < len(nitems); j += 1 {
		at := lower_type_node(s, base.Node_Id(nitems[j]), env, depth + 1)
		_, _ = buf_push(&eargs, s.scratch_alloc, at)
	}
	hty, _ := tp_new_handler(&s.tp, eff_id, buf_slice(&eargs))
	_, _ = buf_push(eff_entries, s.scratch_alloc, make_row_entry(s.interner, nsym, hty, 0, lin))
}

lower_effect_row_node :: proc(
	s: ^Sema,
	node: base.Node_Id,
	env: ^Ty_Env,
	depth: u32,
) -> (base.Row_Id, base.Row_Id) {
	if node == base.INVALID_NODE || depth >= MAX_TYPE_DEPTH {
		return ROW_EMPTY_EFF, ROW_EMPTY_ERR
	}
	data := ast.ast_get_data(s.ast_mod, node)
	items := ast.ast_get_extra_slice(s.ast_mod, data.a, data.b)
	if len(items) == 0 {
		return ROW_EMPTY_EFF, ROW_EMPTY_ERR
	}
	eff_entries, err_entries: Dyn_Buf(Row_Entry)
	buf_init(&eff_entries, u32(MAX_ROW_LEN))
	buf_init(&err_entries, u32(MAX_ROW_LEN))
	defer {
		buf_destroy(&eff_entries, s.scratch_alloc)
		buf_destroy(&err_entries, s.scratch_alloc)
	}
	tail_eff := base.INVALID_ROW
	tail_err := base.INVALID_ROW
	tail_node := base.Node_Id(items[0])
	if tail_node != base.INVALID_NODE {
		sym := map_ast_str(s, base.Str_Id(ast.ast_get_data(s.ast_mod, tail_node).a))
		tail_eff, tail_err = bind_implicit_row_var(s, env, sym, .Effect)
	}
	for i := 1; i < len(items); i += 1 {
		lower_effect_row_entry(
			s, base.Node_Id(items[i]), env, depth, &eff_entries, &err_entries, &tail_err,
		)
	}
	eff_r, _ := tp_new_row(&s.tp, .Effect, buf_slice(&eff_entries), tail_eff)
	err_r, _ := tp_new_row(&s.tp, .Error, buf_slice(&err_entries), tail_err)
	return eff_r, err_r
}

@(private = "file")
lower_ty_fn :: proc(
	s: ^Sema,
	node: base.Node_Id,
	env: ^Ty_Env,
	depth: u32,
) -> base.Type_Id {
	data := ast.ast_get_data(s.ast_mod, node)
	items := ast.ast_get_extra_slice(s.ast_mod, data.a, data.b)
	if len(items) < 2 {
		return base.INVALID_TYPE
	}
	local_binds: Dyn_Buf(Ty_Param_Binding)
	local_env: Ty_Env
	use_env := env
	if env == nil || env.dyn_binds == nil {
		buf_init(&local_binds, 16)
		if env != nil {
			local_env = env^
			for b in env.bindings {
				_, _ = buf_push(&local_binds, s.scratch_alloc, b)
			}
		} else {
			local_env = Ty_Env{level = s.current_level}
		}
		local_env.dyn_binds = &local_binds
		use_env = &local_env
	}
	defer if env == nil || env.dyn_binds == nil {
		buf_destroy(&local_binds, s.scratch_alloc)
	}
	params: Dyn_Buf(base.Type_Id)
	buf_init(&params, 64)
	defer buf_destroy(&params, s.scratch_alloc)
	for i := 2; i < len(items); i += 1 {
		pt := lower_type_node(s, base.Node_Id(items[i]), use_env, depth + 1)
		_, _ = buf_push(&params, s.scratch_alloc, pt)
	}
	ret_ty := lower_type_node(s, base.Node_Id(items[0]), use_env, depth + 1)
	eff_r, err_r := lower_effect_row_node(s, base.Node_Id(items[1]), use_env, depth + 1)
	fn_ty, _ := tp_new_fn(&s.tp, buf_slice(&params), ret_ty, eff_r, err_r)
	return fn_ty
}

@(private = "file")
lower_ty_tuple :: proc(s: ^Sema, node: base.Node_Id, env: ^Ty_Env, depth: u32) -> base.Type_Id {
	data := ast.ast_get_data(s.ast_mod, node)
	items := ast.ast_get_extra_slice(s.ast_mod, data.a, data.b)
	elems: Dyn_Buf(base.Type_Id)
	buf_init(&elems, 64)
	defer buf_destroy(&elems, s.scratch_alloc)
	for raw in items {
		et := lower_type_node(s, base.Node_Id(raw), env, depth + 1)
		_, _ = buf_push(&elems, s.scratch_alloc, et)
	}
	t, _ := tp_new_tuple(&s.tp, buf_slice(&elems))
	return t
}

lower_type_node :: proc(
	s: ^Sema,
	node: base.Node_Id,
	env: ^Ty_Env,
	depth: u32 = 0,
) -> base.Type_Id {
	if node == base.INVALID_NODE {
		return base.INVALID_TYPE
	}
	if depth >= MAX_TYPE_DEPTH {
		emit_sema_error(
			s, .E0026_Max_Nesting_Depth_Exceeded, ast.ast_get_span(s.ast_mod, node),
			"type nesting depth exceeded",
		)
		return base.INVALID_TYPE
	}
	kind := ast.ast_get_kind(s.ast_mod, node)
	data := ast.ast_get_data(s.ast_mod, node)
	switch kind {
	case .Ty_Unit:
		return TY_UNIT
	case .Ty_Var:
		sym := map_ast_str(s, base.Str_Id(data.a))
		if b, ok := find_ty_env_binding(env, sym); ok && !b.is_row {
			return b.type_id
		}
		v, _ := tp_new_var(&s.tp, env.level if env != nil else s.current_level)
		return v
	case .Ty_Named:
		return lower_ty_named(s, node, env, depth)
	case .Ty_Record:
		return lower_ty_record(s, node, env, depth)
	case .Ty_Fn:
		return lower_ty_fn(s, node, env, depth)
	case .Ty_Tuple:
		return lower_ty_tuple(s, node, env, depth)
	case .Ty_Fail_Set:
		return lower_ty_fail_set(s, node, env, depth)
	case .Ty_Error_Union:
		r, _ := tp_new_row_var(&s.tp, .Error, s.current_level)
		t, _ := tp_new_error_union(&s.tp, r)
		return t
	case .Error, .Invalid, .Module, .Import_Decl, .Attr, .Macro_Invoke, .Fn_Decl, .Type_Decl,
		.Effect_Decl, .Handler_Decl, .Binding_Decl, .Field_Decl, .Ctor_Decl, .Fn_Sig, .Type_Alias,
		.Type_Distinct, .Type_Ability, .Type_Record, .Type_Struct, .Type_Variant, .Type_Opaque,
		.Lit_Int,
		.Lit_Float, .Lit_Bool, .Lit_String, .Lit_Unit, .String_Interp, .Format_Part, .Ident_Lower,
		.Ident_Upper, .Wildcard, .Field_Accessor, .Unary_Op, .Binary_Op, .Assign, .Bind_Pattern,
		.Field_Access, .Index_Access, .Call, .Named_Arg, .Record_Lit, .Record_Field,
		.Record_Spread, .Tuple_Lit, .List_Lit, .Map_Lit, .Map_Entry, .Range_Expr, .Block,
		.If_Expr, .Match_Expr, .Match_Arm, .For_Expr, .While_Expr, .Loop_Expr, .Break_Stmt,
		.Continue_Stmt, .Return_Stmt, .Defer_Stmt, .Use_Bind, .Use_Expr, .Use_Handle, .Lambda,
		.Do_Block, .Handle_Expr, .Handler_Clause, .Value_Clause, .Path_Expr, .Typed_Expr,
		.Paren_Expr, .Pat_Wildcard, .Pat_Ident, .Pat_Lit_Int, .Pat_Lit_Float, .Pat_Lit_Bool,
		.Pat_Lit_String, .Pat_Unit, .Pat_Ctor, .Pat_Record, .Pat_Record_Field, .Pat_Tuple,
		.Pat_List, .Pat_List_Rest, .Pat_Or, .Ty_Record_Field, .Ty_Effect_Row, .Ty_Effect_Entry,
		.Ty_Constraint, .Param, .Type_Param:
		return base.INVALID_TYPE
	}
	unreachable()
}

clone_type_from_sema :: proc(
	dst: ^Sema,
	src: ^Sema,
	src_ty: base.Type_Id,
	type_id_map: []Type_Def_Id,
	depth: u32 = 0,
) -> base.Type_Id {
	if src_ty == base.INVALID_TYPE || depth >= MAX_TYPE_DEPTH {
		return base.INVALID_TYPE
	}
	rt := resolve_type_root(&src.tp, src_ty)
	idx := u32(rt)
	k := src.tp.kinds.items[idx]
	switch k {
	case .Invalid:
		return base.INVALID_TYPE
	case .Prim_Unit:
		return TY_UNIT
	case .Prim_Never:
		return TY_NEVER
	case .Prim_Bool:
		return TY_BOOL
	case .Prim_Int, .Int_Lit_Poly:
		return TY_INT
	case .Prim_Float:
		return TY_FLOAT
	case .Prim_String:
		return TY_STRING
	case .Prim_Bytes:
		return TY_BYTES
	case .Range:
		return TY_RANGE
	case .Semaphore:
		t, _ := tp_new_semaphore(&dst.tp)
		return t
	case .Gen:
		t, _ := tp_new_gen(&dst.tp, src.tp.a.items[idx])
		return t
	case .Var, .Rigid, .Link:
		t, _ := tp_new_var(&dst.tp, dst.current_level)
		return t
	case .Option, .List, .Vector, .Ref, .Fiber, .Channel:
		e := clone_type_from_sema(dst, src, base.Type_Id(src.tp.a.items[idx]), type_id_map, depth + 1)
		return clone_unary_in_dst(dst, k, e)
	case .Map:
		tk := clone_type_from_sema(dst, src, base.Type_Id(src.tp.a.items[idx]), type_id_map, depth + 1)
		tv := clone_type_from_sema(dst, src, base.Type_Id(src.tp.b.items[idx]), type_id_map, depth + 1)
		t, _ := tp_new_map(&dst.tp, tk, tv)
		return t
	case .Tuple, .Record, .Variant, .Distinct, .Opaque_Extern, .App, .Fn, .Handler,
		.Error_Union, .Fail_Set:
		return clone_compound_from_sema(dst, src, rt, k, type_id_map, depth)
	}
	unreachable()
}

@(private = "file")
clone_unary_in_dst :: proc(dst: ^Sema, k: Type_Kind, elem: base.Type_Id) -> base.Type_Id {
	t: base.Type_Id
	switch k {
	case .Option:
		t, _ = tp_new_option(&dst.tp, elem)
	case .List:
		t, _ = tp_new_list(&dst.tp, elem)
	case .Vector:
		t, _ = tp_new_vector(&dst.tp, elem)
	case .Ref:
		t, _ = tp_new_ref(&dst.tp, elem)
	case .Fiber:
		t, _ = tp_new_fiber(&dst.tp, elem)
	case .Channel:
		t, _ = tp_new_channel(&dst.tp, elem)
	case .Invalid, .Prim_Unit, .Prim_Never, .Prim_Bool, .Prim_Int, .Prim_Float, .Prim_String,
		.Prim_Bytes, .Int_Lit_Poly, .Var, .Link, .Gen, .Rigid, .App, .Fn, .Tuple, .Record,
		.Variant, .Distinct, .Map, .Range, .Handler, .Error_Union, .Fail_Set, .Semaphore,
		.Opaque_Extern:
		return base.INVALID_TYPE
	}
	return t
}

@(private = "package")
clone_row_from_sema :: proc(
	dst: ^Sema,
	src: ^Sema,
	src_row: base.Row_Id,
	type_id_map: []Type_Def_Id,
	depth: u32,
) -> base.Row_Id {
	if src_row == base.INVALID_ROW || depth >= MAX_TYPE_DEPTH {
		return base.INVALID_ROW
	}
	rr := resolve_row_root(&src.tp, src_row)
	rd := src.tp.row_descs.items[u32(rr)]
	if rd.kind == .Gen {
		r, _ := tp_new_row_gen(&dst.tp, rd.domain, rd.entries_start, rd.tail_lin)
		return r
	}
	if rd.kind == .Var || rd.kind == .Rigid {
		r, _ := tp_new_row_var(&dst.tp, rd.domain, dst.current_level, rd.tail_lin)
		return r
	}
	entries: Dyn_Buf(Row_Entry)
	buf_init(&entries, u32(MAX_ROW_LEN))
	defer buf_destroy(&entries, dst.scratch_alloc)
	for e in get_row_entries(&src.tp, rr) {
		pe := clone_type_from_sema(dst, src, e.payload, type_id_map, depth + 1)
		re := make_row_entry(dst.interner, e.label_sym, pe, e.occ_index, e.lin, e.flags)
		_, _ = buf_push(&entries, dst.scratch_alloc, re)
	}
	tail := base.INVALID_ROW
	if rd.kind == .Open {
		tail = clone_row_from_sema(dst, src, rd.tail, type_id_map, depth + 1)
	}
	r, _ := tp_new_row(&dst.tp, rd.domain, buf_slice(&entries), tail)
	return r
}

@(private = "file")
clone_fn_from_sema :: proc(
	dst: ^Sema,
	src: ^Sema,
	rt: base.Type_Id,
	type_id_map: []Type_Def_Id,
	depth: u32,
) -> base.Type_Id {
	fd := get_fn_desc(&src.tp, rt)
	tmp: Dyn_Buf(base.Type_Id)
	buf_init(&tmp, 64)
	defer buf_destroy(&tmp, dst.scratch_alloc)
	for p in get_fn_params(&src.tp, fd) {
		cp := clone_type_from_sema(dst, src, p, type_id_map, depth + 1)
		_, _ = buf_push(&tmp, dst.scratch_alloc, cp)
	}
	ret := clone_type_from_sema(dst, src, fd.ret_type, type_id_map, depth + 1)
	eff := clone_row_from_sema(dst, src, fd.effect_row, type_id_map, depth + 1)
	err := clone_row_from_sema(dst, src, fd.error_row, type_id_map, depth + 1)
	t, _ := tp_new_fn(&dst.tp, buf_slice(&tmp), ret, eff, err, fd.escape_mode)
	return t
}

@(private = "file")
clone_handler_from_sema :: proc(
	dst: ^Sema,
	src: ^Sema,
	rt: base.Type_Id,
	depth: u32,
	type_id_map: []Type_Def_Id,
) -> base.Type_Id {
	src_eff := Eff_Def_Id(src.tp.a.items[u32(rt)])
	dst_eff := INVALID_EFF_DEF
	if u32(src_eff) > 0 && u32(src_eff) < src.eff_defs.count {
		se := src.eff_defs.items[u32(src_eff)]
		orig := se.origin_module if (se.is_imported || se.is_builtin) else src.module_id
		if found_e, ok := find_existing_eff_for_import(dst, orig, se.name); ok {
			dst_eff = found_e
		} else if found_e, ok := find_eff_def(dst, se.name); ok {
			dst_eff = found_e
		}
	}
	tmp: Dyn_Buf(base.Type_Id)
	buf_init(&tmp, 16)
	defer buf_destroy(&tmp, dst.scratch_alloc)
	for a in get_handler_args(&src.tp, rt) {
		ca := clone_type_from_sema(dst, src, a, type_id_map, depth + 1)
		_, _ = buf_push(&tmp, dst.scratch_alloc, ca)
	}
	t, _ := tp_new_handler(&dst.tp, dst_eff, buf_slice(&tmp))
	return t
}

@(private = "file")
clone_compound_from_sema :: proc(
	dst: ^Sema,
	src: ^Sema,
	rt: base.Type_Id,
	k: Type_Kind,
	type_id_map: []Type_Def_Id,
	depth: u32,
) -> base.Type_Id {
	idx := u32(rt)
	switch k {
	case .Tuple:
		tmp: Dyn_Buf(base.Type_Id)
		buf_init(&tmp, 64)
		defer buf_destroy(&tmp, dst.scratch_alloc)
		for e in get_tuple_elems(&src.tp, rt) {
			ce := clone_type_from_sema(dst, src, e, type_id_map, depth + 1)
			_, _ = buf_push(&tmp, dst.scratch_alloc, ce)
		}
		t, _ := tp_new_tuple(&dst.tp, buf_slice(&tmp))
		return t
	case .Record:
		r := clone_row_from_sema(dst, src, base.Row_Id(src.tp.a.items[idx]), type_id_map, depth + 1)
		nd := Type_Def_Id(src.tp.b.items[idx])
		mapped := type_id_map[u32(nd)] if int(u32(nd)) < len(type_id_map) else INVALID_TYPE_DEF
		t, _ := tp_new_record(&dst.tp, r, mapped)
		return t
	case .Variant, .Distinct, .Opaque_Extern, .App:
		old_def := src.tp.a.items[idx]
		mapped := type_id_map[old_def] if int(old_def) < len(type_id_map) else INVALID_TYPE_DEF
		tmp: Dyn_Buf(base.Type_Id)
		buf_init(&tmp, 32)
		defer buf_destroy(&tmp, dst.scratch_alloc)
		for a in get_nominal_args(&src.tp, rt) {
			ca := clone_type_from_sema(dst, src, a, type_id_map, depth + 1)
			_, _ = buf_push(&tmp, dst.scratch_alloc, ca)
		}
		t, _ := tp_new_nominal(&dst.tp, k, mapped, buf_slice(&tmp))
		return t
	case .Fn:
		return clone_fn_from_sema(dst, src, rt, type_id_map, depth)
	case .Handler:
		return clone_handler_from_sema(dst, src, rt, depth, type_id_map)
	case .Error_Union:
		r := clone_row_from_sema(dst, src, base.Row_Id(src.tp.a.items[idx]), type_id_map, depth + 1)
		t, _ := tp_new_error_union(&dst.tp, r)
		return t
	case .Fail_Set:
		et := clone_type_from_sema(dst, src, base.Type_Id(src.tp.a.items[idx]), type_id_map, depth + 1)
		src_cs := resolve_ctor_set_root(&src.tp, Ctor_Set_Id(src.tp.b.items[idx]))
		mask := src.tp.ctor_sets.items[u32(src_cs)].lower
		cs, _ := tp_new_ctor_set_const(&dst.tp, mask)
		t, _ := tp_new_fail_set(&dst.tp, et, cs)
		return t
	case .Invalid, .Prim_Unit, .Prim_Never, .Prim_Bool, .Prim_Int, .Prim_Float, .Prim_String,
		.Prim_Bytes, .Int_Lit_Poly, .Var, .Link, .Gen, .Rigid, .Option, .List, .Vector, .Map,
		.Ref, .Range, .Fiber, .Channel, .Semaphore:
		return base.INVALID_TYPE
	}
	unreachable()
}
