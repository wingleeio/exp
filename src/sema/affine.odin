package sema

import "exp:ast"
import "exp:base"

type_is_affine :: proc(s: ^Sema, raw_ty: base.Type_Id, depth: u32 = 0) -> bool {
	if raw_ty == base.INVALID_TYPE || depth >= MAX_TYPE_DEPTH {
		return false
	}
	ty := resolve_type_root(&s.tp, raw_ty)
	idx := u32(ty)
	switch s.tp.kinds.items[idx] {
	case .Variant, .Distinct, .Opaque_Extern:
		td_id := Type_Def_Id(s.tp.a.items[idx])
		if u32(td_id) < s.type_defs.count {
			if s.type_defs.items[u32(td_id)].is_affine {
				return true
			}
			cur := s.type_defs.items[u32(td_id)].super_type
			for step := u32(0); step < 32 && cur != INVALID_TYPE_DEF; step += 1 {
				if u32(cur) >= s.type_defs.count {
					break
				}
				if s.type_defs.items[u32(cur)].is_affine {
					return true
				}
				cur = s.type_defs.items[u32(cur)].super_type
			}
		}
		for a in get_nominal_args(&s.tp, ty) {
			if type_is_affine(s, a, depth + 1) {
				return true
			}
		}
		return false
	case .Record:
		nd := Type_Def_Id(s.tp.b.items[idx])
		if nd != INVALID_TYPE_DEF && u32(nd) < s.type_defs.count && s.type_defs.items[u32(nd)].is_affine {
			return true
		}
		row := resolve_row_root(&s.tp, base.Row_Id(s.tp.a.items[idx]))
		if row != base.INVALID_ROW {
			rd := s.tp.row_descs.items[u32(row)]
			if rd.kind == .Closed || rd.kind == .Open {
				for e in get_row_entries(&s.tp, row) {
					if type_is_affine(s, e.payload, depth + 1) {
						return true
					}
				}
			}
		}
		return false
	case .Tuple:
		for e in get_tuple_elems(&s.tp, ty) {
			if type_is_affine(s, e, depth + 1) {
				return true
			}
		}
		return false
	case .Option, .List, .Vector:
		return type_is_affine(s, base.Type_Id(s.tp.a.items[idx]), depth + 1)
	case .Map:
		return type_is_affine(s, base.Type_Id(s.tp.a.items[idx]), depth + 1) ||
			type_is_affine(s, base.Type_Id(s.tp.b.items[idx]), depth + 1)
	case .Invalid, .Prim_Unit, .Prim_Never, .Prim_Bool, .Prim_Int, .Prim_Float, .Prim_String,
		.Prim_Bytes, .Int_Lit_Poly, .Var, .Link, .Gen, .Rigid, .App, .Fn, .Ref, .Range,
		.Handler, .Error_Union, .Fail_Set, .Fiber, .Channel, .Semaphore:
		return false
	}
	unreachable()
}

is_close_fn_def :: proc(s: ^Sema, fn_id: Fn_Def_Id) -> bool {
	if fn_id == INVALID_FN_DEF || u32(fn_id) >= s.fn_defs.count {
		return false
	}
	fd := s.fn_defs.items[u32(fn_id)]
	if !fd.is_method || fd.name != s.prelude.s_close || fd.recv_type_def == INVALID_TYPE_DEF {
		return false
	}
	return s.type_defs.items[u32(fd.recv_type_def)].close_fn == fn_id
}

is_fn_param_sink :: proc(s: ^Sema, fn_id: Fn_Def_Id, p_idx: u32) -> bool {
	if fn_id == INVALID_FN_DEF || u32(fn_id) >= s.fn_defs.count {
		return false
	}
	if is_close_fn_def(s, fn_id) && p_idx == 0 {
		return true
	}
	fd := s.fn_defs.items[u32(fn_id)]
	if fd.is_imported || p_idx >= u32(fd.params_len) {
		return false
	}
	if fd.params_start + p_idx >= s.fn_param_locals.count {
		return false
	}
	lsym := s.fn_param_locals.items[fd.params_start + p_idx]
	loc := s.locals.items[u32(lsym)]
	return type_is_affine(s, loc.type_id) && !loc.is_affine_lent
}

@(private = "file")
mark_local_param_sink :: proc(s: ^Sema, expr: base.Node_Id, changed: ^bool) {
	if expr == base.INVALID_NODE {
		return
	}
	cur := expr
	for step := 0; step < 16 && ast.ast_get_kind(s.ast_mod, cur) == .Paren_Expr; step += 1 {
		cur = base.Node_Id(ast.ast_get_data(s.ast_mod, cur).a)
	}
	if ast.ast_get_kind(s.ast_mod, cur) != .Ident_Lower {
		return
	}
	res := s.node_res[u32(cur)]
	if res.kind != .Local {
		return
	}
	loc := &s.locals.items[res.id]
	if loc.is_param && loc.is_affine_lent && type_is_affine(s, loc.type_id) {
		loc.is_affine_lent = false
		changed^ = true
	}
}

@(private = "file")
scan_param_sinks_call :: proc(s: ^Sema, node: base.Node_Id, changed: ^bool, depth: u32) {
	d := ast.ast_get_data(s.ast_mod, node)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	if len(items) == 0 {
		return
	}
	callee := base.Node_Id(items[0])
	args := items[1:]
	res := s.node_res[u32(node)]
	if res.kind == .Fn || res.kind == .Method_Fn || res.kind == .Ufcs_Fn {
		fn_id := Fn_Def_Id(res.id)
		off: u32 = 0
		if res.kind == .Method_Fn || res.kind == .Ufcs_Fn {
			recv := base.Node_Id(ast.ast_get_data(s.ast_mod, callee).a)
			if is_fn_param_sink(s, fn_id, 0) {
				mark_local_param_sink(s, recv, changed)
			}
			scan_param_sinks_walk(s, recv, false, changed, depth + 1)
			off = 1
		}
		for raw, idx in args {
			an := base.Node_Id(raw)
			if is_fn_param_sink(s, fn_id, off + u32(idx)) {
				mark_local_param_sink(s, an, changed)
			}
			scan_param_sinks_walk(s, an, false, changed, depth + 1)
		}
		return
	}
	scan_param_sinks_walk(s, callee, false, changed, depth + 1)
	is_sink_all := res.kind == .Ctor || res.kind == .Option_Some || res.kind == .Named_Record_Ctor ||
		res.kind == .None
	for raw in args {
		an := base.Node_Id(raw)
		val := an
		if ast.ast_get_kind(s.ast_mod, an) == .Named_Arg {
			val = base.Node_Id(ast.ast_get_data(s.ast_mod, an).b)
		}
		if is_sink_all {
			mark_local_param_sink(s, val, changed)
		}
		scan_param_sinks_walk(s, val, false, changed, depth + 1)
	}
}

@(private = "file")
scan_param_sinks_compound :: proc(
	s: ^Sema,
	node: base.Node_Id,
	k: ast.Ast_Kind,
	in_tail: bool,
	changed: ^bool,
	depth: u32,
) {
	d := ast.ast_get_data(s.ast_mod, node)
	if k == .Tuple_Lit || k == .List_Lit {
		for raw in ast.ast_get_extra_slice(s.ast_mod, d.a, d.b) {
			mark_local_param_sink(s, base.Node_Id(raw), changed)
			scan_param_sinks_walk(s, base.Node_Id(raw), false, changed, depth + 1)
		}
		return
	}
	if k == .Record_Lit {
		for raw in ast.ast_get_extra_slice(s.ast_mod, d.a, d.b) {
			it := base.Node_Id(raw)
			if ast.ast_get_kind(s.ast_mod, it) == .Record_Field {
				v := base.Node_Id(ast.ast_get_data(s.ast_mod, it).b)
				mark_local_param_sink(s, v, changed)
				scan_param_sinks_walk(s, v, false, changed, depth + 1)
			} else if ast.ast_get_kind(s.ast_mod, it) == .Record_Spread {
				v := base.Node_Id(ast.ast_get_data(s.ast_mod, it).a)
				mark_local_param_sink(s, v, changed)
				scan_param_sinks_walk(s, v, false, changed, depth + 1)
			}
		}
		return
	}
	if k == .If_Expr {
		pair := ast.ast_get_extra_slice(s.ast_mod, d.b, d.b + 2)
		scan_param_sinks_walk(s, base.Node_Id(d.a), false, changed, depth + 1)
		scan_param_sinks_walk(s, base.Node_Id(pair[0]), in_tail, changed, depth + 1)
		scan_param_sinks_walk(s, base.Node_Id(pair[1]), in_tail, changed, depth + 1)
		return
	}
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	if len(items) > 0 {
		scan_param_sinks_walk(s, base.Node_Id(items[0]), false, changed, depth + 1)
		for raw in items[1:] {
			ad := ast.ast_get_data(s.ast_mod, base.Node_Id(raw))
			ap := ast.ast_get_extra_slice(s.ast_mod, ad.b, ad.b + 2)
			scan_param_sinks_walk(s, base.Node_Id(ap[0]), false, changed, depth + 1)
			scan_param_sinks_walk(s, base.Node_Id(ap[1]), in_tail, changed, depth + 1)
		}
	}
}

@(private = "file")
scan_param_sinks_walk :: proc(
	s: ^Sema,
	node: base.Node_Id,
	in_tail: bool,
	changed: ^bool,
	depth: u32,
) {
	if node == base.INVALID_NODE || depth >= base.MAX_NESTING_DEPTH {
		return
	}
	k := ast.ast_get_kind(s.ast_mod, node)
	d := ast.ast_get_data(s.ast_mod, node)
	if in_tail && k == .Ident_Lower {
		mark_local_param_sink(s, node, changed)
		return
	}
	switch k {
	case .Block:
		stmts := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
		for raw, idx in stmts {
			tail_here := in_tail && idx == len(stmts) - 1
			scan_param_sinks_walk(s, base.Node_Id(raw), tail_here, changed, depth + 1)
		}
	case .Return_Stmt:
		mark_local_param_sink(s, base.Node_Id(d.a), changed)
		scan_param_sinks_walk(s, base.Node_Id(d.a), false, changed, depth + 1)
	case .Assign, .Bind_Pattern:
		mark_local_param_sink(s, base.Node_Id(d.b), changed)
		scan_param_sinks_walk(s, base.Node_Id(d.b), false, changed, depth + 1)
	case .Call:
		scan_param_sinks_call(s, node, changed, depth)
	case .Tuple_Lit, .List_Lit, .Record_Lit, .If_Expr, .Match_Expr:
		scan_param_sinks_compound(s, node, k, in_tail, changed, depth)
	case .Invalid, .Error, .Module, .Import_Decl, .Attr, .Macro_Invoke, .Fn_Decl, .Type_Decl,
		.Effect_Decl, .Handler_Decl, .Binding_Decl, .Field_Decl, .Ctor_Decl, .Fn_Sig, .Type_Alias,
		.Type_Distinct, .Type_Ability, .Type_Record, .Type_Struct, .Type_Variant, .Type_Opaque,
		.Lit_Int,
		.Lit_Float, .Lit_Bool, .Lit_String, .Lit_Unit, .String_Interp, .Format_Part, .Ident_Lower,
		.Ident_Upper, .Wildcard, .Field_Accessor, .Unary_Op, .Binary_Op, .Field_Access,
		.Index_Access, .Named_Arg, .Record_Field, .Record_Spread, .Map_Lit, .Map_Entry,
		.Range_Expr, .Match_Arm, .For_Expr, .While_Expr, .Loop_Expr, .Break_Stmt, .Continue_Stmt,
		.Defer_Stmt, .Use_Bind, .Use_Expr, .Use_Handle, .Lambda, .Do_Block, .Handle_Expr,
		.Handler_Clause, .Value_Clause, .Path_Expr, .Typed_Expr, .Paren_Expr, .Pat_Wildcard,
		.Pat_Ident, .Pat_Lit_Int, .Pat_Lit_Float, .Pat_Lit_Bool, .Pat_Lit_String, .Pat_Unit,
		.Pat_Ctor, .Pat_Record, .Pat_Record_Field, .Pat_Tuple, .Pat_List, .Pat_List_Rest,
		.Pat_Or, .Ty_Named, .Ty_Var, .Ty_Fn, .Ty_Tuple, .Ty_Unit, .Ty_Record, .Ty_Record_Field,
		.Ty_Effect_Row, .Ty_Effect_Entry, .Ty_Fail_Set, .Ty_Error_Union, .Ty_Constraint, .Param,
		.Type_Param:
		children: [64]base.Node_Id
		sp: u32 = 0
		push_ast_children_for_scan(s.ast_mod, node, children[:], &sp)
		for i := u32(0); i < sp; i += 1 {
			scan_param_sinks_walk(s, children[i], false, changed, depth + 1)
		}
	}
}

@(private = "file")
infer_affine_param_modes :: proc(s: ^Sema) {
	any_affine_param := false
	for i := u32(1); i < s.fn_defs.count; i += 1 {
		fd := s.fn_defs.items[i]
		if fd.is_imported || .Extern in fd.attrs || .Macro in fd.attrs {
			continue
		}
		for pi := u32(0); pi < u32(fd.params_len); pi += 1 {
			if fd.params_start + pi >= s.fn_param_locals.count {
				break
			}
			lsym := s.fn_param_locals.items[fd.params_start + pi]
			loc := &s.locals.items[u32(lsym)]
			if type_is_affine(s, loc.type_id) {
				loc.is_affine_lent = !(is_close_fn_def(s, fd.id) && pi == 0)
				any_affine_param = true
			}
		}
	}
	if !any_affine_param {
		return
	}
	max_rounds := max(u32(8), s.fn_defs.count + 2)
	for round := u32(0); round < max_rounds; round += 1 {
		changed := false
		for i := u32(1); i < s.fn_defs.count; i += 1 {
			fd := s.fn_defs.items[i]
			if fd.is_imported || .Extern in fd.attrs || .Macro in fd.attrs ||
				fd.ast_node == base.INVALID_NODE {
				continue
			}
			if is_close_fn_def(s, fd.id) {
				continue
			}
			d := ast.ast_get_data(s.ast_mod, fd.ast_node)
			ex := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
			scan_param_sinks_walk(s, base.Node_Id(ex[4]), true, &changed, 0)
		}
		if !changed {
			break
		}
	}
}

@(private = "file")
Affine_State :: enum u8 {
	Inactive,
	Owned,
	Moved,
	Maybe_Moved,
}

@(private = "file")
Affine_Ctx :: struct {
	s:                  ^Sema,
	states:             []Affine_State,
	def_loop:           []u32,
	def_clos:           []u32,
	def_block:          []u32,
	touched:            Dyn_Buf(u32),
	cur_fn:             Fn_Def_Id,
	loop_depth:         u32,
	clos_depth:         u32,
	block_depth:        u32,
	defer_depth:        u32,
	active_handles:     [64]u32,
	active_handles_len: u32,
}

@(private = "file")
count_live_affines :: proc(ctx: ^Affine_Ctx) -> u32 {
	cnt: u32 = 0
	for idx in buf_slice(&ctx.touched) {
		st := ctx.states[idx]
		if st == .Owned || st == .Maybe_Moved {
			cnt += 1
		}
	}
	return cnt
}

@(private = "file")
enforce_linear_effect :: proc(ctx: ^Affine_Ctx, eff_id: Eff_Def_Id, span: base.Byte_Span) {
	s := ctx.s
	if eff_id == INVALID_EFF_DEF || eff_id == s.eff_fail_id || eff_id == s.eff_async_id {
		return
	}
	if count_live_affines(ctx) == 0 && ctx.defer_depth == 0 {
		return
	}
	esym := s.eff_defs.items[u32(eff_id)].name
	for hi := int(ctx.active_handles_len) - 1; hi >= 0; hi -= 1 {
		hp := s.handle_plans.items[ctx.active_handles[hi]]
		for bi := u32(0); bi < u32(hp.binds_len); bi += 1 {
			bp := s.handle_binds.items[hp.binds_start + bi]
			if bp.eff_def == eff_id {
				if bp.shape == .Multi_Shot_Control {
					emit_sema_error(
						s, .E0049_Multi_Shot_Affine_Violation, span,
						"effect with live affine resource or defer cannot be handled multi-shot",
					)
				}
				constrain_row_eff_linear(s, hp.body_eff_row, esym, span)
				return
			}
		}
	}
	if ctx.cur_fn != INVALID_FN_DEF {
		fd := s.fn_defs.items[u32(ctx.cur_fn)]
		constrain_row_eff_linear(s, fd.body_eff_row, esym, span)
	}
}

@(private = "file")
constrain_row_eff_linear :: proc(
	s: ^Sema,
	row: base.Row_Id,
	esym: base.Str_Id,
	span: base.Byte_Span,
) {
	if row == base.INVALID_ROW {
		return
	}
	es: Dyn_Buf(Row_Entry)
	buf_init(&es, u32(MAX_ROW_LEN))
	defer buf_destroy(&es, s.scratch_alloc)
	_, _, _ = flatten_row(&s.uc, row, &es)
	for e in buf_slice(&es) {
		if e.label_sym == esym {
			if unify_lin(&s.tp, e.lin, LIN_ONE) != .Ok {
				emit_sema_error(
					s, .E0049_Multi_Shot_Affine_Violation, span,
					"multi-shot linearity conflict with live affine resource or defer",
				)
			}
			return
		}
	}
}

@(private = "file")
affine_activate_local :: proc(ctx: ^Affine_Ctx, lsym: Local_Sym) {
	if lsym == INVALID_LOCAL || int(lsym) >= len(ctx.states) {
		return
	}
	loc := ctx.s.locals.items[u32(lsym)]
	if !type_is_affine(ctx.s, loc.type_id) {
		return
	}
	if ctx.states[u32(lsym)] == .Inactive {
		_, _ = buf_push(&ctx.touched, ctx.s.scratch_alloc, u32(lsym))
	}
	ctx.states[u32(lsym)] = .Owned
	ctx.def_loop[u32(lsym)] = ctx.loop_depth
	ctx.def_clos[u32(lsym)] = ctx.clos_depth
	ctx.def_block[u32(lsym)] = ctx.block_depth
}

@(private = "file")
affine_activate_pat :: proc(ctx: ^Affine_Ctx, pat: base.Node_Id) {
	if pat == base.INVALID_NODE {
		return
	}
	s := ctx.s
	k := ast.ast_get_kind(s.ast_mod, pat)
	d := ast.ast_get_data(s.ast_mod, pat)
	if k == .Pat_Ident && s.node_res[u32(pat)].kind == .Local {
		affine_activate_local(ctx, Local_Sym(s.node_res[u32(pat)].id))
		return
	}
	if k == .Pat_Or {
		affine_activate_pat(ctx, base.Node_Id(d.a))
		return
	}
	if k == .Pat_Record_Field {
		affine_activate_pat(ctx, base.Node_Id(d.b))
		return
	}
	if k == .Pat_Tuple || k == .Pat_List || k == .Pat_Record || k == .Pat_Ctor {
		items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
		start := 1 if k == .Pat_Ctor else 0
		for i := start; i < len(items); i += 1 {
			affine_activate_pat(ctx, base.Node_Id(items[i]))
		}
	}
}

@(private = "file")
affine_use_ident :: proc(ctx: ^Affine_Ctx, expr: base.Node_Id, is_move: bool) {
	s := ctx.s
	if expr == base.INVALID_NODE {
		return
	}
	cur := expr
	for step := 0; step < 16 && ast.ast_get_kind(s.ast_mod, cur) == .Paren_Expr; step += 1 {
		cur = base.Node_Id(ast.ast_get_data(s.ast_mod, cur).a)
	}
	if ast.ast_get_kind(s.ast_mod, cur) != .Ident_Lower {
		return
	}
	res := s.node_res[u32(cur)]
	if res.kind != .Local || int(res.id) >= len(ctx.states) {
		return
	}
	loc := &s.locals.items[res.id]
	if !type_is_affine(s, loc.type_id) {
		return
	}
	st := ctx.states[res.id]
	sp := ast.ast_get_span(s.ast_mod, cur)
	if st == .Moved || st == .Maybe_Moved {
		emit_sema_error(
			s, .E0050_Affine_Value_Used_Twice, sp,
			"affine resource used after being moved or closed",
		)
		return
	}
	if !is_move {
		return
	}
	if loc.is_param && loc.is_affine_lent {
		emit_sema_error(
			s, .E0050_Affine_Value_Used_Twice, sp,
			"cannot move lent affine parameter",
		)
		return
	}
	if ctx.loop_depth > ctx.def_loop[res.id] || ctx.clos_depth > ctx.def_clos[res.id] {
		emit_sema_error(
			s, .E0050_Affine_Value_Used_Twice, sp,
			"cannot move outer affine resource inside loop or callback",
		)
		return
	}
	ctx.states[res.id] = .Moved
	loc.needs_drop_guard = true
	s.node_res[u32(cur)].flags |= NODE_FLAG_AFFINE_MOVE
}

@(private = "file")
affine_walk_call :: proc(ctx: ^Affine_Ctx, node: base.Node_Id, depth: u32) {
	s := ctx.s
	d := ast.ast_get_data(s.ast_mod, node)
	sp := ast.ast_get_span(s.ast_mod, node)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	if len(items) == 0 {
		return
	}
	callee := base.Node_Id(items[0])
	args := items[1:]
	res := s.node_res[u32(node)]
	if res.kind == .Effect_Op {
		for raw in args {
			affine_walk_expr(ctx, base.Node_Id(raw), false, depth + 1)
		}
		enforce_linear_effect(ctx, Eff_Def_Id(res.id), sp)
		return
	}
	if res.kind == .Fn || res.kind == .Method_Fn || res.kind == .Ufcs_Fn {
		fn_id := Fn_Def_Id(res.id)
		off: u32 = 0
		if res.kind == .Method_Fn || res.kind == .Ufcs_Fn {
			recv := base.Node_Id(ast.ast_get_data(s.ast_mod, callee).a)
			affine_walk_expr(ctx, recv, is_fn_param_sink(s, fn_id, 0), depth + 1)
			off = 1
		}
		for raw, idx in args {
			affine_walk_expr(ctx, base.Node_Id(raw), is_fn_param_sink(s, fn_id, off + u32(idx)), depth + 1)
		}
		fd := s.fn_defs.items[u32(fn_id)]
		for ci := u32(0); ci < u32(fd.eff_caps_len); ci += 1 {
			enforce_linear_effect(ctx, s.fn_eff_caps.items[fd.eff_caps_start + ci].eff_def, sp)
		}
		return
	}
	affine_walk_expr(ctx, callee, false, depth + 1)
	move_args := res.kind == .Ctor || res.kind == .Option_Some || res.kind == .Named_Record_Ctor
	for raw in args {
		an := base.Node_Id(raw)
		val := an
		if ast.ast_get_kind(s.ast_mod, an) == .Named_Arg {
			val = base.Node_Id(ast.ast_get_data(s.ast_mod, an).b)
		}
		affine_walk_expr(ctx, val, move_args, depth + 1)
	}
}

@(private = "file")
affine_restore_touched :: proc(ctx: ^Affine_Ctx, base_len: u32, save: []Affine_State) {
	for k := base_len; k < ctx.touched.count; k += 1 {
		ctx.states[ctx.touched.items[k]] = .Inactive
	}
	ctx.touched.count = base_len
	for k := u32(0); k < base_len; k += 1 {
		ctx.states[ctx.touched.items[k]] = save[k]
	}
}

@(private = "file")
affine_merge_branches :: proc(
	ctx: ^Affine_Ctx,
	base_len: u32,
	base_st: []Affine_State,
	a_st: []Affine_State,
	a_div: bool,
	b_st: []Affine_State,
	b_div: bool,
) {
	for k := u32(0); k < base_len; k += 1 {
		i := ctx.touched.items[k]
		if a_div && !b_div {
			ctx.states[i] = b_st[k]
		} else if !a_div && b_div {
			ctx.states[i] = a_st[k]
		} else if a_div && b_div {
			ctx.states[i] = base_st[k]
		} else if a_st[k] == b_st[k] {
			ctx.states[i] = a_st[k]
		} else if a_st[k] != .Inactive || b_st[k] != .Inactive {
			ctx.states[i] = .Maybe_Moved
			ctx.s.locals.items[i].needs_drop_guard = true
		}
	}
}

@(private = "file")
affine_walk_if :: proc(ctx: ^Affine_Ctx, node: base.Node_Id, is_move: bool, depth: u32) {
	s := ctx.s
	d := ast.ast_get_data(s.ast_mod, node)
	flags := ast.ast_get_flags(s.ast_mod, node)
	pair := ast.ast_get_extra_slice(s.ast_mod, d.b, d.b + 2)
	affine_walk_expr(ctx, base.Node_Id(d.a), false, depth + 1)
	tb := base.Node_Id(pair[0])
	eb := base.Node_Id(pair[1])
	has_else := (.Has_Else in flags) && eb != base.INVALID_NODE
	base_len := ctx.touched.count
	if base_len == 0 {
		affine_walk_expr(ctx, tb, is_move, depth + 1)
		affine_restore_touched(ctx, 0, nil)
		if has_else {
			affine_walk_expr(ctx, eb, is_move, depth + 1)
			affine_restore_touched(ctx, 0, nil)
		}
		return
	}
	save, _ := alloc_zero_slice(s.scratch_alloc, Affine_State, base_len)
	then_st, _ := alloc_zero_slice(s.scratch_alloc, Affine_State, base_len)
	else_st, _ := alloc_zero_slice(s.scratch_alloc, Affine_State, base_len)
	defer {
		free_typed_slice(s.scratch_alloc, save)
		free_typed_slice(s.scratch_alloc, then_st)
		free_typed_slice(s.scratch_alloc, else_st)
	}
	for k := u32(0); k < base_len; k += 1 {
		save[k] = ctx.states[ctx.touched.items[k]]
	}
	affine_walk_expr(ctx, tb, is_move, depth + 1)
	for k := u32(0); k < base_len; k += 1 {
		then_st[k] = ctx.states[ctx.touched.items[k]]
	}
	affine_restore_touched(ctx, base_len, save)
	if has_else {
		affine_walk_expr(ctx, eb, is_move, depth + 1)
	}
	for k := u32(0); k < base_len; k += 1 {
		else_st[k] = ctx.states[ctx.touched.items[k]]
	}
	affine_restore_touched(ctx, base_len, save)
	t_div := resolve_type_root(&s.tp, s.node_types[u32(tb)]) == TY_NEVER
	e_div := has_else && resolve_type_root(&s.tp, s.node_types[u32(eb)]) == TY_NEVER
	affine_merge_branches(ctx, base_len, save, then_st, t_div, else_st, e_div)
}

@(private = "file")
affine_walk_match :: proc(ctx: ^Affine_Ctx, node: base.Node_Id, is_move: bool, depth: u32) {
	s := ctx.s
	d := ast.ast_get_data(s.ast_mod, node)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	if len(items) == 0 {
		return
	}
	affine_walk_expr(ctx, base.Node_Id(items[0]), false, depth + 1)
	base_len := ctx.touched.count
	if base_len == 0 {
		for raw in items[1:] {
			ad := ast.ast_get_data(s.ast_mod, base.Node_Id(raw))
			ap := ast.ast_get_extra_slice(s.ast_mod, ad.b, ad.b + 2)
			affine_walk_expr(ctx, base.Node_Id(ap[0]), false, depth + 1)
			affine_walk_expr(ctx, base.Node_Id(ap[1]), is_move, depth + 1)
			affine_restore_touched(ctx, 0, nil)
		}
		return
	}
	save, _ := alloc_zero_slice(s.scratch_alloc, Affine_State, base_len)
	acc, _ := alloc_zero_slice(s.scratch_alloc, Affine_State, base_len)
	cur_st, _ := alloc_zero_slice(s.scratch_alloc, Affine_State, base_len)
	defer {
		free_typed_slice(s.scratch_alloc, save)
		free_typed_slice(s.scratch_alloc, acc)
		free_typed_slice(s.scratch_alloc, cur_st)
	}
	for k := u32(0); k < base_len; k += 1 {
		save[k] = ctx.states[ctx.touched.items[k]]
	}
	have_live := false
	for raw in items[1:] {
		ad := ast.ast_get_data(s.ast_mod, base.Node_Id(raw))
		ap := ast.ast_get_extra_slice(s.ast_mod, ad.b, ad.b + 2)
		affine_restore_touched(ctx, base_len, save)
		affine_walk_expr(ctx, base.Node_Id(ap[0]), false, depth + 1)
		body := base.Node_Id(ap[1])
		affine_walk_expr(ctx, body, is_move, depth + 1)
		if resolve_type_root(&s.tp, s.node_types[u32(body)]) == TY_NEVER {
			continue
		}
		for k := u32(0); k < base_len; k += 1 {
			cur_st[k] = ctx.states[ctx.touched.items[k]]
		}
		if !have_live {
			copy(acc, cur_st)
			have_live = true
		} else {
			affine_merge_branches(ctx, base_len, save, acc, false, cur_st, false)
			for k := u32(0); k < base_len; k += 1 {
				acc[k] = ctx.states[ctx.touched.items[k]]
			}
		}
	}
	affine_restore_touched(ctx, base_len, acc if have_live else save)
}

@(private = "file")
affine_walk_use_rest :: proc(
	ctx: ^Affine_Ctx,
	st: base.Node_Id,
	k: ast.Ast_Kind,
	rest: []u32,
	is_move: bool,
	depth: u32,
) {
	s := ctx.s
	sd := ast.ast_get_data(s.ast_mod, st)
	if k == .Use_Bind {
		items := ast.ast_get_extra_slice(s.ast_mod, sd.a, sd.b)
		if len(items) > 0 {
			affine_walk_expr(ctx, base.Node_Id(items[0]), false, depth + 1)
		}
		is_esc := s.node_res[u32(st)].kind == .Prelude_Fn &&
			Prelude_Fn_Kind(s.node_res[u32(st)].id) == .Escape
		if !is_esc {
			ctx.clos_depth += 1
		}
		for raw_p in items[1:] {
			affine_activate_pat(ctx, base.Node_Id(raw_p))
		}
		affine_walk_stmts(ctx, rest, is_move, depth + 1)
		if !is_esc {
			ctx.clos_depth -= 1
		}
		return
	}
	affine_walk_expr(ctx, base.Node_Id(sd.a), false, depth + 1)
	ctx.clos_depth += 1
	affine_walk_stmts(ctx, rest, is_move, depth + 1)
	ctx.clos_depth -= 1
}

@(private = "file")
affine_walk_stmts :: proc(ctx: ^Affine_Ctx, stmts: []u32, is_move: bool, depth: u32) {
	s := ctx.s
	for raw, idx in stmts {
		st := base.Node_Id(raw)
		k := ast.ast_get_kind(s.ast_mod, st)
		if k == .Defer_Stmt {
			affine_walk_expr(ctx, base.Node_Id(ast.ast_get_data(s.ast_mod, st).a), false, depth + 1)
			ctx.defer_depth += 1
			continue
		}
		if k == .Use_Handle {
			plan_idx := s.node_res[u32(st)].id
			pushed := false
			if plan_idx != 0 && ctx.active_handles_len < 64 {
				ctx.active_handles[ctx.active_handles_len] = plan_idx
				ctx.active_handles_len += 1
				pushed = true
			}
			affine_walk_stmts(ctx, stmts[idx + 1:], is_move, depth + 1)
			if pushed {
				ctx.active_handles_len -= 1
			}
			uhd := ast.ast_get_data(s.ast_mod, st)
			affine_walk_handle_items(ctx, ast.ast_get_extra_slice(s.ast_mod, uhd.a, uhd.b), depth + 1)
			break
		}
		if k == .Use_Bind || k == .Use_Expr {
			affine_walk_use_rest(ctx, st, k, stmts[idx + 1:], is_move, depth)
			break
		}
		affine_walk_expr(ctx, st, is_move && idx == len(stmts) - 1, depth + 1)
	}
}

@(private = "file")
affine_walk_block :: proc(ctx: ^Affine_Ctx, node: base.Node_Id, is_move: bool, depth: u32) {
	s := ctx.s
	d := ast.ast_get_data(s.ast_mod, node)
	stmts := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	saved_def := ctx.defer_depth
	ctx.block_depth += 1
	my_blk := ctx.block_depth
	affine_walk_stmts(ctx, stmts, is_move, depth)
	for i := 0; i < len(ctx.states); i += 1 {
		if ctx.def_block[i] == my_blk {
			ctx.states[i] = .Inactive
		}
	}
	ctx.block_depth -= 1
	ctx.defer_depth = saved_def
}

@(private = "file")
affine_walk_assign :: proc(ctx: ^Affine_Ctx, node: base.Node_Id, depth: u32) {
	s := ctx.s
	d := ast.ast_get_data(s.ast_mod, node)
	affine_walk_expr(ctx, base.Node_Id(d.b), true, depth + 1)
	res := s.node_res[u32(node)]
	if res.kind != .Local {
		if res.kind == .Nominal_Field && (res.flags & NODE_FLAG_MUT_FIELD_SET) != 0 &&
		   type_is_affine(s, s.node_types[u32(d.a)]) {
			emit_sema_error(
				s, .E0018_Invalid_Assignment_Target, ast.ast_get_span(s.ast_mod, node),
				"cannot assign affine value to a 'mut' struct field",
			)
		}
		affine_walk_expr(ctx, base.Node_Id(d.a), false, depth + 1)
		return
	}
	lsym := Local_Sym(res.id)
	if res.aux == 0 {
		affine_activate_local(ctx, lsym)
		return
	}
	if int(lsym) < len(ctx.states) && type_is_affine(s, s.locals.items[u32(lsym)].type_id) {
		if ctx.states[u32(lsym)] == .Owned || ctx.states[u32(lsym)] == .Maybe_Moved {
			s.node_res[u32(node)].flags |= NODE_FLAG_AFFINE_OVERWRITE
			s.locals.items[u32(lsym)].needs_drop_guard = true
		}
		ctx.states[u32(lsym)] = .Owned
	}
}

@(private = "file")
affine_walk_handle_items :: proc(ctx: ^Affine_Ctx, items: []u32, depth: u32) {
	s := ctx.s
	for raw in items {
		it := base.Node_Id(raw)
		ik := ast.ast_get_kind(s.ast_mod, it)
		if ik == .Handler_Clause {
			cd := ast.ast_get_data(s.ast_mod, it)
			cex := ast.ast_get_extra_slice(s.ast_mod, cd.a, cd.b)
			if len(cex) >= 5 {
				ctx.clos_depth += 1
				if base.Node_Id(cex[4]) != base.INVALID_NODE {
					affine_walk_expr(ctx, base.Node_Id(cex[4]), false, depth)
				}
				affine_walk_expr(ctx, base.Node_Id(cex[3]), false, depth)
				ctx.clos_depth -= 1
			}
		} else if ik == .Value_Clause {
			ctx.clos_depth += 1
			affine_walk_expr(ctx, base.Node_Id(ast.ast_get_data(s.ast_mod, it).a), false, depth)
			ctx.clos_depth -= 1
		} else {
			affine_walk_expr(ctx, it, false, depth)
		}
	}
}

@(private = "file")
affine_walk_handle :: proc(ctx: ^Affine_Ctx, node: base.Node_Id, is_move: bool, depth: u32) {
	s := ctx.s
	d := ast.ast_get_data(s.ast_mod, node)
	items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
	if len(items) == 0 {
		return
	}
	plan_idx := s.node_res[u32(node)].id
	pushed := false
	if plan_idx != 0 && ctx.active_handles_len < 64 {
		ctx.active_handles[ctx.active_handles_len] = plan_idx
		ctx.active_handles_len += 1
		pushed = true
	}
	affine_walk_expr(ctx, base.Node_Id(items[0]), is_move, depth + 1)
	if pushed {
		ctx.active_handles_len -= 1
	}
	affine_walk_handle_items(ctx, items[1:], depth + 1)
}

@(private = "file")
affine_walk_loop_or_lit :: proc(ctx: ^Affine_Ctx, node: base.Node_Id, k: ast.Ast_Kind, depth: u32) {
	s := ctx.s
	d := ast.ast_get_data(s.ast_mod, node)
	if k == .For_Expr {
		pair := ast.ast_get_extra_slice(s.ast_mod, d.b, d.b + 2)
		affine_walk_expr(ctx, base.Node_Id(pair[0]), false, depth + 1)
		ctx.loop_depth += 1
		affine_walk_expr(ctx, base.Node_Id(pair[1]), false, depth + 1)
		ctx.loop_depth -= 1
		return
	}
	if k == .While_Expr {
		affine_walk_expr(ctx, base.Node_Id(d.a), false, depth + 1)
		ctx.loop_depth += 1
		affine_walk_expr(ctx, base.Node_Id(d.b), false, depth + 1)
		ctx.loop_depth -= 1
		return
	}
	if k == .Loop_Expr {
		ctx.loop_depth += 1
		affine_walk_expr(ctx, base.Node_Id(d.a), false, depth + 1)
		ctx.loop_depth -= 1
		return
	}
	if k == .Lambda || k == .Do_Block {
		items := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
		if len(items) > 0 {
			ctx.clos_depth += 1
			affine_walk_expr(ctx, base.Node_Id(items[0]), false, depth + 1)
			ctx.clos_depth -= 1
		}
		return
	}
	if k == .Tuple_Lit || k == .List_Lit {
		for raw in ast.ast_get_extra_slice(s.ast_mod, d.a, d.b) {
			affine_walk_expr(ctx, base.Node_Id(raw), true, depth + 1)
		}
		return
	}
	for raw in ast.ast_get_extra_slice(s.ast_mod, d.a, d.b) {
		it := base.Node_Id(raw)
		if ast.ast_get_kind(s.ast_mod, it) == .Record_Field {
			affine_walk_expr(ctx, base.Node_Id(ast.ast_get_data(s.ast_mod, it).b), true, depth + 1)
		} else if ast.ast_get_kind(s.ast_mod, it) == .Record_Spread {
			affine_walk_expr(ctx, base.Node_Id(ast.ast_get_data(s.ast_mod, it).a), true, depth + 1)
		}
	}
}

@(private = "file")
affine_walk_expr :: proc(ctx: ^Affine_Ctx, node: base.Node_Id, is_move: bool, depth: u32) {
	if node == base.INVALID_NODE || depth >= base.MAX_NESTING_DEPTH {
		return
	}
	s := ctx.s
	k := ast.ast_get_kind(s.ast_mod, node)
	d := ast.ast_get_data(s.ast_mod, node)
	switch k {
	case .Ident_Lower:
		affine_use_ident(ctx, node, is_move)
	case .Paren_Expr:
		affine_walk_expr(ctx, base.Node_Id(d.a), is_move, depth + 1)
	case .Block:
		affine_walk_block(ctx, node, is_move, depth)
	case .Assign:
		affine_walk_assign(ctx, node, depth)
	case .Bind_Pattern:
		affine_walk_expr(ctx, base.Node_Id(d.b), true, depth + 1)
		affine_activate_pat(ctx, base.Node_Id(d.a))
	case .Return_Stmt:
		affine_walk_expr(ctx, base.Node_Id(d.a), true, depth + 1)
	case .Call:
		affine_walk_call(ctx, node, depth)
	case .If_Expr:
		affine_walk_if(ctx, node, is_move, depth)
	case .Match_Expr:
		affine_walk_match(ctx, node, is_move, depth)
	case .Handle_Expr:
		affine_walk_handle(ctx, node, is_move, depth)
	case .For_Expr, .While_Expr, .Loop_Expr, .Lambda, .Do_Block, .Tuple_Lit, .List_Lit, .Record_Lit:
		affine_walk_loop_or_lit(ctx, node, k, depth)
	case .Invalid, .Error, .Module, .Import_Decl, .Attr, .Macro_Invoke, .Fn_Decl, .Type_Decl,
		.Effect_Decl, .Handler_Decl, .Binding_Decl, .Field_Decl, .Ctor_Decl, .Fn_Sig, .Type_Alias,
		.Type_Distinct, .Type_Ability, .Type_Record, .Type_Struct, .Type_Variant, .Type_Opaque,
		.Lit_Int,
		.Lit_Float, .Lit_Bool, .Lit_String, .Lit_Unit, .String_Interp, .Format_Part, .Ident_Upper,
		.Wildcard, .Field_Accessor, .Unary_Op, .Binary_Op, .Field_Access, .Index_Access,
		.Named_Arg, .Record_Field, .Record_Spread, .Map_Lit, .Map_Entry, .Range_Expr,
		.Match_Arm, .Break_Stmt, .Continue_Stmt, .Defer_Stmt, .Use_Bind, .Use_Expr, .Use_Handle,
		.Handler_Clause, .Value_Clause, .Path_Expr, .Typed_Expr, .Pat_Wildcard, .Pat_Ident,
		.Pat_Lit_Int, .Pat_Lit_Float, .Pat_Lit_Bool, .Pat_Lit_String, .Pat_Unit, .Pat_Ctor,
		.Pat_Record, .Pat_Record_Field, .Pat_Tuple, .Pat_List, .Pat_List_Rest, .Pat_Or,
		.Ty_Named, .Ty_Var, .Ty_Fn, .Ty_Tuple, .Ty_Unit, .Ty_Record, .Ty_Record_Field,
		.Ty_Effect_Row, .Ty_Effect_Entry, .Ty_Fail_Set, .Ty_Error_Union, .Ty_Constraint, .Param,
		.Type_Param:
		children: [64]base.Node_Id
		sp: u32 = 0
		push_ast_children_for_scan(s.ast_mod, node, children[:], &sp)
		for i := u32(0); i < sp; i += 1 {
			affine_walk_expr(ctx, children[i], false, depth + 1)
		}
	}
}

@(private = "file")
check_affine_closure_captures :: proc(s: ^Sema) {
	for c in buf_slice(&s.captures) {
		loc := s.locals.items[u32(c.local_sym)]
		if !type_is_affine(s, loc.type_id) {
			continue
		}
		clos_esc := s.node_esc[u32(c.closure_node)]
		if clos_esc != INVALID_ESC_NODE && s.esc_modes.items[u32(clos_esc)] == .First_Class {
			emit_sema_error(
				s, .E0050_Affine_Value_Used_Twice, ast.ast_get_span(s.ast_mod, c.closure_node),
				"escaping closure cannot capture affine resource",
			)
		}
	}
}

@(private = "file")
module_needs_affine_pass :: proc(s: ^Sema) -> bool {
	return s.has_any_affine_type || s.has_any_defer
}

@(private = "file")
check_affine_mut_fields :: proc(s: ^Sema) {
	for i := u32(1); i < s.type_defs.count; i += 1 {
		td := s.type_defs.items[i]
		if td.is_imported || !td.has_mut_fields || td.ctors_len != 1 {
			continue
		}
		cd := s.ctor_defs.items[td.ctors_start]
		for f := u32(0); f < u32(cd.fields_len); f += 1 {
			cf := s.field_defs.items[cd.fields_start + f]
			if cf.is_mut && type_is_affine(s, cf.type_id) {
				emit_sema_error(
					s, .E0018_Invalid_Assignment_Target, td.span,
					"affine type cannot be stored in a 'mut' struct field",
				)
			}
		}
	}
}

check_affine_and_defer :: proc(s: ^Sema) {
	if !module_needs_affine_pass(s) {
		return
	}
	check_affine_mut_fields(s)
	infer_affine_param_modes(s)
	check_affine_closure_captures(s)
	n := max(u32(1), s.locals.count)
	states, ok0 := alloc_zero_slice(s.scratch_alloc, Affine_State, n)
	def_loop, ok1 := alloc_zero_slice(s.scratch_alloc, u32, n)
	def_clos, ok2 := alloc_zero_slice(s.scratch_alloc, u32, n)
	def_blk, ok3 := alloc_zero_slice(s.scratch_alloc, u32, n)
	ctx := Affine_Ctx{
		s = s, states = states, def_loop = def_loop, def_clos = def_clos, def_block = def_blk,
	}
	buf_init(&ctx.touched)
	defer {
		buf_destroy(&ctx.touched, s.scratch_alloc)
		free_typed_slice(s.scratch_alloc, states)
		free_typed_slice(s.scratch_alloc, def_loop)
		free_typed_slice(s.scratch_alloc, def_clos)
		free_typed_slice(s.scratch_alloc, def_blk)
	}
	if !ok0 || !ok1 || !ok2 || !ok3 {
		return
	}
	for i := u32(1); i < s.fn_defs.count; i += 1 {
		fd := s.fn_defs.items[i]
		if fd.is_imported || .Extern in fd.attrs || .Macro in fd.attrs ||
			fd.ast_node == base.INVALID_NODE {
			continue
		}
		affine_restore_touched(&ctx, 0, nil)
		ctx.cur_fn = fd.id
		ctx.loop_depth, ctx.clos_depth, ctx.block_depth, ctx.defer_depth = 0, 0, 0, 0
		ctx.active_handles_len = 0
		for pi := u32(0); pi < u32(fd.params_len); pi += 1 {
			if fd.params_start + pi < s.fn_param_locals.count {
				lsym := s.fn_param_locals.items[fd.params_start + pi]
				if !is_close_fn_def(s, fd.id) || pi != 0 {
					affine_activate_local(&ctx, lsym)
				}
			}
		}
		d := ast.ast_get_data(s.ast_mod, fd.ast_node)
		ex := ast.ast_get_extra_slice(s.ast_mod, d.a, d.b)
		affine_walk_expr(&ctx, base.Node_Id(ex[4]), true, 0)
	}
}
