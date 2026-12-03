package sema

import "core:mem"
import "exp:ast"
import "exp:base"
import "exp:core_ir"
import "exp:lexer"

Type_Def_Kind :: enum u8 {
	Invalid,
	Alias,
	Distinct,
	Record,
	Struct,
	Variant,
	Opaque_Extern,
}

Attr_Meta :: struct {
	name:     base.Str_Id,
	raw_args: base.Str_Id,
}

Field_Def :: struct {
	name:         base.Str_Id,
	sort_prefix:  u64,
	type_id:      base.Type_Id,
	default_node: base.Node_Id,
	has_default:  bool,
	is_opt_auto:  bool,
	is_mut:       bool,
	attrs_start:  u32,
	attrs_len:    u16,
}

Ctor_Def :: struct {
	id:               Ctor_Def_Id,
	owner_type:       Type_Def_Id,
	name:             base.Str_Id,
	tag:              u16,
	fields_start:     u32,
	fields_len:       u16,
	has_named_fields: bool,
	span:             base.Byte_Span,
	attrs_start:      u32,
	attrs_len:        u16,
}

Type_Def :: struct {
	id:                  Type_Def_Id,
	name:                base.Str_Id,
	kind:                Type_Def_Kind,
	ast_node:            base.Node_Id,
	span:                base.Byte_Span,
	origin_module:       base.Module_Id,
	is_exported:         bool,
	is_imported:         bool,
	is_builtin:          bool,
	is_single_ctor_rec:  bool,
	has_mut_fields:      bool,
	is_affine:           bool,
	tparams_start:       u32,
	tparams_len:         u16,
	underlying_type:     base.Type_Id,
	fields_start:        u32,
	fields_len:          u16,
	ctors_start:         u32,
	ctors_len:           u16,
	close_fn:            Fn_Def_Id,
	first_method_fn:     Fn_Def_Id,
	super_type:          Type_Def_Id,
	extern_ts_name:      base.Str_Id,
	core_type_id:        base.Type_Id,
	attrs_start:         u32,
	attrs_len:           u16,
}

Abil_Method_Def :: struct {
	name:         base.Str_Id,
	params_start: u32,
	params_len:   u16,
	ret_type:     base.Type_Id,
}

Abil_Def :: struct {
	id:            Abil_Def_Id,
	name:          base.Str_Id,
	ast_node:      base.Node_Id,
	span:          base.Byte_Span,
	origin_module: base.Module_Id,
	is_exported:   bool,
	is_imported:   bool,
	is_builtin:    bool,
	methods_start: u32,
	methods_len:   u16,
}

Abil_Impl_Def :: struct {
	abil_def:  Abil_Def_Id,
	type_def:  Type_Def_Id,
	method:    base.Str_Id,
	fn_def:    Fn_Def_Id,
	span:      base.Byte_Span,
}

Cap_Class :: enum u8 {
	Service,
	Scoped_Control,
}

Eff_Op_Def :: struct {
	name:         base.Str_Id,
	op_index:     u16,
	params_start: u32,
	params_len:   u16,
	ret_type:     base.Type_Id,
	effect_row:   base.Row_Id,
	error_row:    base.Row_Id,
	attrs_start:  u32,
	attrs_len:    u16,
}

Eff_Def :: struct {
	id:              Eff_Def_Id,
	name:            base.Str_Id,
	ast_node:        base.Node_Id,
	span:            base.Byte_Span,
	origin_module:   base.Module_Id,
	origin_mod_name: base.Str_Id,
	is_exported:     bool,
	is_imported:     bool,
	is_builtin:      bool,
	tparams_start:   u32,
	tparams_len:     u16,
	ops_start:       u32,
	ops_len:         u16,
	core_eff_id:     base.Effect_Id,
	attrs_start:     u32,
	attrs_len:       u16,
}

Hdl_Clause_Def :: struct {
	ast_node:     base.Node_Id,
	op_name:      base.Str_Id,
	op_index:     u16,
	has_resume:   bool,
	resume_local: Local_Sym,
	body_node:    base.Node_Id,
	guard_node:   base.Node_Id,
	params_start: u32,
	params_len:   u16,
	eff_flags:    core_ir.Effect_Flags,
	abi_mode:     core_ir.Abi_Mode,
	eff_row:      base.Row_Id,
	err_row:      base.Row_Id,
	clause_fn:    base.Func_Id,
}

Hdl_Def :: struct {
	id:                Hdl_Def_Id,
	name:              base.Str_Id,
	ast_node:          base.Node_Id,
	span:              base.Byte_Span,
	origin_module:     base.Module_Id,
	target_eff:        Eff_Def_Id,
	target_args_start: u32,
	target_args_len:   u16,
	params_start:      u32,
	params_len:        u16,
	init_start:        u32,
	init_len:          u16,
	init_locals_start: u32,
	init_locals_len:   u16,
	clauses_start:     u32,
	clauses_len:       u16,
	value_clause_node: base.Node_Id,
	value_param_local: Local_Sym,
	has_value_clause:  bool,
	shape:             core_ir.Handler_Shape,
	cap_class:         Cap_Class,
	req_eff_row:       base.Row_Id,
	req_err_row:       base.Row_Id,
	init_eff_row:      base.Row_Id,
	init_err_row:      base.Row_Id,
	val_eff_row:       base.Row_Id,
	val_err_row:       base.Row_Id,
	handler_type:      base.Type_Id,
	body_ret_ty:       base.Type_Id,
	out_ret_ty:        base.Type_Id,
	req_caps_start:    u32,
	req_caps_len:      u16,
	is_exported:       bool,
	is_imported:       bool,
	is_checked:        bool,
	ctor_fn:           Fn_Def_Id,
	core_hdl_id:       base.Handler_Id,
	core_ret_fn:       base.Func_Id,
}

Handle_Bind_Kind :: enum u8 {
	Hdl_Ref,
	Hdl_Call,
	Hdl_Value,
	Inline_Eff,
	Inline_Fail,
}

Handle_Wire_Dep :: struct {
	eff_def:           Eff_Def_Id,
	provider_bind_idx: i32,
}

Inline_Clause_Plan :: struct {
	ast_node:       base.Node_Id,
	eff_def:        Eff_Def_Id,
	op_index:       u16,
	has_resume:     bool,
	resume_local:   Local_Sym,
	body_node:      base.Node_Id,
	guard_node:     base.Node_Id,
	fail_err_td:    Type_Def_Id,
	fail_err_ty:    base.Type_Id,
	fail_tag_mask:  u64,
	fail_catch_all: bool,
	fail_irrefut:   bool,
	fail_pat_node:  base.Node_Id,
	body_eff_row:   base.Row_Id,
	body_err_row:   base.Row_Id,
}

Handle_Bind_Plan :: struct {
	kind:          Handle_Bind_Kind,
	eff_def:       Eff_Def_Id,
	hdl_def:       Hdl_Def_Id,
	ast_node:      base.Node_Id,
	clauses_start: u32,
	clauses_len:   u16,
	shape:         core_ir.Handler_Shape,
	cap_class:     Cap_Class,
	cap_local_sym: Local_Sym,
	eff_type:      base.Type_Id,
	wire_start:    u32,
	wire_len:      u16,
}

Handle_Plan :: struct {
	ast_node:          base.Node_Id,
	binds_start:       u32,
	binds_len:         u16,
	value_clause_node: base.Node_Id,
	value_param_local: Local_Sym,
	has_value_clause:  bool,
	body_ty:           base.Type_Id,
	result_ty:         base.Type_Id,
	scope_shape:       core_ir.Handler_Shape,
	handles_fail:      bool,
	residual_has_fail: bool,
	region_id:         Region_Id,
	body_eff_row:      base.Row_Id,
	body_err_row:      base.Row_Id,
	val_eff_row:       base.Row_Id,
	val_err_row:       base.Row_Id,
}

Escape_Site :: struct {
	call_node:           base.Node_Id,
	exit_local:          Local_Sym,
	region_id:           Region_Id,
	ret_ty:              base.Type_Id,
	captured_in_closure: bool,
}

Closure_Eff_Use :: struct {
	closure_node: base.Node_Id,
	eff_def:      Eff_Def_Id,
	region_id:    Region_Id,
	span:         base.Byte_Span,
}

Closure_Latent_Eff :: struct {
	closure_node: base.Node_Id,
	eff_def:      Eff_Def_Id,
}

Fn_Eff_Cap :: struct {
	eff_def:       Eff_Def_Id,
	eff_type:      base.Type_Id,
	is_control:    bool,
	is_resumable:  bool,
	is_multi_shot: bool,
}

Affine_Move_Site :: struct {
	node:         base.Node_Id,
	local_sym:    Local_Sym,
	is_overwrite: bool,
}

Fn_Attr_Flag :: enum u8 {
	Tail,
	Inline_Blocks,
	Extern,
	Macro,
	Js_Export,
}

Fn_Attr_Flags :: bit_set[Fn_Attr_Flag; u8]

Fn_Def :: struct {
	id:                 Fn_Def_Id,
	name:               base.Str_Id,
	recv_type_name:     base.Str_Id,
	recv_type_def:      Type_Def_Id,
	next_type_method:   Fn_Def_Id,
	ast_node:           base.Node_Id,
	span:               base.Byte_Span,
	origin_module:      base.Module_Id,
	source_order:       u32,
	scc_id:             u32,
	is_exported:        bool,
	is_imported:        bool,
	is_method:          bool,
	is_static_fn:       bool,
	is_synth_default:   bool,
	is_synth_hdl_ctor:  bool,
	synth_hdl_id:       Hdl_Def_Id,
	has_recursive_call: bool,
	has_type_annots:    bool,
	has_eff_annot:      bool,
	has_ret_annot:      bool,
	is_cps:             bool,
	attrs:              Fn_Attr_Flags,
	fn_type:            base.Type_Id,
	body_eff_row:       base.Row_Id,
	body_err_row:       base.Row_Id,
	gen_ty_count:       u32,
	gen_row_count:      u32,
	params_start:          u32,
	params_len:            u16,
	param_esc_start:       u32,
	param_esc_mask:        u64,
	param_field_esc_start: u32,
	param_field_esc_len:   u16,
	abil_params_start:  u32,
	abil_params_len:    u16,
	eff_caps_start:     u32,
	eff_caps_len:       u16,
	effect_flags:       core_ir.Effect_Flags,
	abi_mode:           core_ir.Abi_Mode,
	core_fn_id:         base.Func_Id,
	core_ext_id:        core_ir.Extern_Id,
	ext_meta:           core_ir.Extern_Target_Meta,
	js_export:          core_ir.Js_Export_Meta,
	throws_sema_ty:     base.Type_Id,
	throws_ctor_tag:    i32,
	sig_hash:           [16]u8,
	tpl_hash:           [16]u8,
	has_template:       bool,
}

Bind_Def :: struct {
	id:            Bind_Def_Id,
	name:          base.Str_Id,
	owner_type:    base.Str_Id,
	ast_node:      base.Node_Id,
	span:          base.Byte_Span,
	origin_module: base.Module_Id,
	source_order:  u32,
	is_exported:   bool,
	is_imported:   bool,
	is_deferred:   bool,
	type_id:       base.Type_Id,
	core_glob_id:  core_ir.Global_Id,
	js_export:     core_ir.Js_Export_Meta,
	sig_hash:      [16]u8,
}

Import_Binding :: struct {
	alias:      base.Str_Id,
	path:       string,
	ast_node:   base.Node_Id,
	span:       base.Byte_Span,
	source_mod: ^Sema,
	module_id:  base.Module_Id,
	used:       bool,
}

Imported_Module :: struct {
	path:      string,
	module_id: base.Module_Id,
	sema_ctx:  ^Sema,
}

Imported_Type_Binding :: struct {
	module_id: base.Module_Id,
	name:      base.Str_Id,
	type_def:  Type_Def_Id,
}

Local_Var_Desc :: struct {
	id:               Local_Sym,
	name:             base.Str_Id,
	type_id:          base.Type_Id,
	decl_node:        base.Node_Id,
	span:             base.Byte_Span,
	owner_fn:         Fn_Def_Id,
	owner_hdl:        Hdl_Def_Id,
	owner_closure:    base.Node_Id,
	scope_depth:      u32,
	scoped_region:    Region_Id,
	esc_node:         Esc_Node_Id,
	core_local:       core_ir.Local_Id,
	is_param:         bool,
	is_mutated:       bool,
	mutated_by_do:    bool,
	used:             bool,
	is_refinement:    bool,
	is_scoped_cap:    bool,
	is_resume_param:  bool,
	is_escape_exit:   bool,
	is_affine:        bool,
	is_affine_sink:   bool,
	is_affine_lent:   bool,
	needs_drop_guard: bool,
	is_handler_init:  bool,
}

Node_Res_Kind :: enum u8 {
	None,
	Local,
	Fn,
	Bind,
	Ctor,
	Option_Some,
	Option_None,
	Distinct_Ctor,
	Named_Record_Ctor,
	Prelude_Fn,
	Prelude_Static,
	Prelude_Method,
	Record_Field,
	Tuple_Field,
	Nominal_Field,
	Method_Fn,
	Ability_Method,
	Ufcs_Fn,
	Import_Module,
	Effect_Op,
	Handler_Ctor,
	Type_Ref,
}

Node_Res :: struct {
	id:    u32,
	aux:   u32,
	flags: u16,
	kind:  Node_Res_Kind,
}

NODE_FLAG_TAIL_CALL        :: u16(1 << 0)
NODE_FLAG_INLINED_BLOCK    :: u16(1 << 1)
NODE_FLAG_BOUND_METHOD     :: u16(1 << 2)
NODE_FLAG_OMITTED_REC      :: u16(1 << 3)
NODE_FLAG_CUSTOM_OP        :: u16(1 << 4)
NODE_FLAG_AFFINE_MOVE      :: u16(1 << 5)
NODE_FLAG_AFFINE_OVERWRITE :: u16(1 << 6)
NODE_FLAG_HANDLER_METHOD   :: u16(1 << 7)
NODE_FLAG_ESCAPE_CALL      :: u16(1 << 8)
NODE_FLAG_RESUME_CALL      :: u16(1 << 9)
NODE_FLAG_CTOR_PAT_RECORD  :: u16(1 << 10)
NODE_FLAG_CTOR_RECORD_ARG  :: u16(1 << 11)
NODE_FLAG_EXTERN_VAL       :: u16(1 << 12)
NODE_FLAG_MUT_FIELD_SET    :: u16(1 << 13)

Esc_Edge :: struct {
	src:  Esc_Node_Id,
	next: u32,
}

Esc_Field_Node :: struct {
	owner_esc: Esc_Node_Id,
	field_sym: base.Str_Id,
	field_esc: Esc_Node_Id,
	next:      u32,
}

Param_Field_Esc :: struct {
	param_idx: u16,
	field_sym: base.Str_Id,
}

Outer_Write :: struct {
	closure_node: base.Node_Id,
	esc_node:     Esc_Node_Id,
	target_local: Local_Sym,
	span:         base.Byte_Span,
}

Capture_Entry :: struct {
	closure_node: base.Node_Id,
	local_sym:    Local_Sym,
}

Abil_Check_Task :: struct {
	ty:      base.Type_Id,
	abil:    Abil_Def_Id,
	span:    base.Byte_Span,
	fn_def:  Fn_Def_Id,
}

Fn_Abil_Req :: struct {
	gen_idx:  u32,
	abil_def: Abil_Def_Id,
}

Call_Dict_Site :: struct {
	call_node:  base.Node_Id,
	inst_start: u32,
	inst_len:   u16,
}

Row_Map_Inst :: struct {
	call_node:  base.Node_Id,
	is_fold:    bool,
	rec_type:   base.Type_Id,
	out_type:   base.Type_Id,
	cb_node:    base.Node_Id,
	field_base: u32,
	field_len:  u16,
}

Row_Field_Inst :: struct {
	label_sym: base.Str_Id,
	in_type:   base.Type_Id,
	out_type:  base.Type_Id,
	cb_type:   base.Type_Id,
}

Scope_Entry :: struct {
	name:          base.Str_Id,
	local_sym:     Local_Sym,
	depth:         u32,
	syntax_ctx:    base.Syntax_Ctx_Id,
	is_refinement: bool,
	shadowed_prev: Local_Sym,
}

Scope_Frame :: struct {
	entry_mark:         u32,
	is_fn_boundary:     bool,
	is_lambda:          bool,
	is_do_block:        bool,
	is_handler_clause:  bool,
	is_loop:            bool,
	is_async_scope:     bool,
	closure_node:       base.Node_Id,
	esc_node:           Esc_Node_Id,
	in_defer:           bool,
	region_id:          Region_Id,
	async_scope_region: Region_Id,
	async_scope_err:    base.Row_Id,
	handle_plan_idx:    u32,
	scrutinee_local:    Local_Sym,
	latent_effs_start:  u32,
	latent_effs_len:    u16,
}

Root_Spawn_Check :: struct {
	err_row: base.Row_Id,
	span:    base.Byte_Span,
}

Call_Inst_Eff :: struct {
	call_node: base.Node_Id,
	eff_row:   base.Row_Id,
	err_row:   base.Row_Id,
}

Use_Cb_Type :: struct {
	use_node: base.Node_Id,
	cb_ty:    base.Type_Id,
}

Test_Call_Desc :: struct {
	ast_node:     base.Node_Id,
	name:         base.Str_Id,
	body:         base.Node_Id,
	span:         base.Byte_Span,
	body_eff_row: base.Row_Id,
	body_err_row: base.Row_Id,
}

Decision_Node_Kind :: enum u8 {
	Fail,
	Leaf,
	Switch_Ctor,
	Switch_Bool,
	Switch_Int,
	Switch_Str,
	Switch_Option,
	Switch_List,
	Guard,
}

Decision_Arm :: struct {
	tag:       u32,
	int_val:   i64,
	str_val:   string,
	target:    u32,
}

Decision_Node :: struct {
	kind:        Decision_Node_Kind,
	col_path:    u32,
	col_depth:   u16,
	arm_index:   u16,
	arms_start:  u32,
	arms_len:    u16,
	default_id:  u32,
	guard_node:  base.Node_Id,
	body_node:   base.Node_Id,
}

SYM_INDEX_AMBIG :: u32(0xffffffff)

Sym_Index_Entry :: struct {
	key: base.Str_Id,
	val: u32,
}

Sym_Index :: struct {
	entries: []Sym_Index_Entry,
	count:   u32,
}

sym_index_init :: proc(idx: ^Sym_Index, alloc: mem.Allocator, expected: u32) -> bool {
	cap_n := u32(16)
	need := expected * 2 + 4
	for cap_n < need && cap_n < (1 << 24) {
		cap_n *= 2
	}
	entries, ok := alloc_zero_slice(alloc, Sym_Index_Entry, cap_n)
	if !ok {
		return false
	}
	idx.entries = entries
	idx.count = 0
	return true
}

sym_index_destroy :: proc(idx: ^Sym_Index, alloc: mem.Allocator) {
	free_typed_slice(alloc, idx.entries)
	idx.entries = nil
	idx.count = 0
}

sym_index_insert :: proc(idx: ^Sym_Index, key: base.Str_Id, val: u32, mark_ambig := false) {
	n := u32(len(idx.entries))
	if key == base.INVALID_STR || n == 0 || idx.count + 1 >= n {
		return
	}
	mask := n - 1
	slot := (u32(key) * 2654435761) & mask
	for {
		cur := &idx.entries[slot]
		if cur.key == base.INVALID_STR {
			cur.key = key
			cur.val = val
			idx.count += 1
			return
		}
		if cur.key == key {
			if mark_ambig && cur.val != val {
				cur.val = SYM_INDEX_AMBIG
			}
			return
		}
		slot = (slot + 1) & mask
	}
}

sym_index_find :: proc(idx: ^Sym_Index, key: base.Str_Id) -> (u32, bool) {
	n := u32(len(idx.entries))
	if key == base.INVALID_STR || n == 0 {
		return 0, false
	}
	mask := n - 1
	slot := (u32(key) * 2654435761) & mask
	for {
		cur := idx.entries[slot]
		if cur.key == base.INVALID_STR {
			return 0, false
		}
		if cur.key == key {
			return cur.val, true
		}
		slot = (slot + 1) & mask
	}
}

Sema :: struct {
	ast_mod:          ^ast.Ast_Module,
	source:           string,
	local_interner:   ^lexer.Local_Interner,
	interner:         ^base.String_Interner,
	diags:            ^base.Diag_List,
	counters:         ^base.Work_Counters,
	comp_alloc:       mem.Allocator,
	scratch_alloc:    mem.Allocator,
	module_id:        base.Module_Id,
	module_name:      base.Str_Id,
	provided_imports: []Imported_Module,
	local_str_map:    []base.Str_Id,
	prelude:          Prelude_Syms,
	tp:               Type_Pool,
	uc:               Unify_Ctx,
	type_defs:        Dyn_Buf(Type_Def),
	field_defs:       Dyn_Buf(Field_Def),
	attr_metas:       Dyn_Buf(Attr_Meta),
	ctor_defs:        Dyn_Buf(Ctor_Def),
	tparam_syms:      Dyn_Buf(base.Str_Id),
	abil_defs:        Dyn_Buf(Abil_Def),
	abil_methods:     Dyn_Buf(Abil_Method_Def),
	abil_method_ps:   Dyn_Buf(base.Type_Id),
	abil_impls:       Dyn_Buf(Abil_Impl_Def),
	eff_defs:            Dyn_Buf(Eff_Def),
	eff_ops:             Dyn_Buf(Eff_Op_Def),
	eff_op_params:       Dyn_Buf(base.Type_Id),
	eff_op_param_names:  Dyn_Buf(base.Str_Id),
	hdl_defs:            Dyn_Buf(Hdl_Def),
	hdl_clauses:         Dyn_Buf(Hdl_Clause_Def),
	hdl_target_args:     Dyn_Buf(base.Type_Id),
	hdl_req_caps:        Dyn_Buf(Eff_Def_Id),
	handle_plans:        Dyn_Buf(Handle_Plan),
	handle_binds:        Dyn_Buf(Handle_Bind_Plan),
	handle_wires:        Dyn_Buf(Handle_Wire_Dep),
	inline_clauses:      Dyn_Buf(Inline_Clause_Plan),
	escape_sites:        Dyn_Buf(Escape_Site),
	closure_eff_uses:    Dyn_Buf(Closure_Eff_Use),
	closure_latent_effs: Dyn_Buf(Closure_Latent_Eff),
	fn_eff_caps:         Dyn_Buf(Fn_Eff_Cap),
	affine_moves:        Dyn_Buf(Affine_Move_Site),
	root_spawn_checks:   Dyn_Buf(Root_Spawn_Check),
	call_inst_effs:      Dyn_Buf(Call_Inst_Eff),
	use_cb_types:        Dyn_Buf(Use_Cb_Type),
	ty_fiber_status_def: Type_Def_Id,
	ty_fiber_status:     base.Type_Id,
	ty_abort_signal_def: Type_Def_Id,
	ty_abort_signal:     base.Type_Id,
	ty_union2_def:       Type_Def_Id,
	ty_union3_def:       Type_Def_Id,
	ty_union4_def:       Type_Def_Id,
	eff_fail_id:         Eff_Def_Id,
	eff_async_id:     Eff_Def_Id,
	eff_escape_id:    Eff_Def_Id,
	eff_spawn_id:     Eff_Def_Id,
	fn_defs:          Dyn_Buf(Fn_Def),
	macro_defs:       Dyn_Buf(Macro_Def),
	bind_defs:              Dyn_Buf(Bind_Def),
	imports:                Dyn_Buf(Import_Binding),
	imported_type_bindings: Dyn_Buf(Imported_Type_Binding),
	top_exprs:        Dyn_Buf(base.Node_Id),
	tests:            Dyn_Buf(Test_Call_Desc),
	locals:           Dyn_Buf(Local_Var_Desc),
	fn_param_locals:  Dyn_Buf(Local_Sym),
	fn_abil_reqs:     Dyn_Buf(Fn_Abil_Req),
	call_dict_sites:  Dyn_Buf(Call_Dict_Site),
	call_inst_types:  Dyn_Buf(base.Type_Id),
	node_types:       []base.Type_Id,
	node_res:         []Node_Res,
	node_esc:         []Esc_Node_Id,
	scc_order:        Dyn_Buf(Fn_Def_Id),
	scc_starts:       Dyn_Buf(u32),
	esc_modes:        Dyn_Buf(core_ir.Escape_Mode),
	esc_rev_head:     Dyn_Buf(u32),
	esc_rev_edges:    Dyn_Buf(Esc_Edge),
	esc_field_head:   Dyn_Buf(u32),
	esc_field_owner:  Dyn_Buf(Esc_Node_Id),
	esc_field_sym:    Dyn_Buf(base.Str_Id),
	esc_field_nodes:  Dyn_Buf(Esc_Field_Node),
	fn_param_f_escs:  Dyn_Buf(Param_Field_Esc),
	outer_writes:     Dyn_Buf(Outer_Write),
	captures:         Dyn_Buf(Capture_Entry),
	abil_checks:      Dyn_Buf(Abil_Check_Task),
	row_map_insts:    Dyn_Buf(Row_Map_Inst),
	row_field_insts:  Dyn_Buf(Row_Field_Inst),
	decision_nodes:   Dyn_Buf(Decision_Node),
	decision_arms:    Dyn_Buf(Decision_Arm),
	scopes:           Dyn_Buf(Scope_Entry),
	scope_frames:     Dyn_Buf(Scope_Frame),
	current_level:    u16,
	current_fn:       Fn_Def_Id,
	current_hdl:      Hdl_Def_Id,
	current_ret_ty:   base.Type_Id,
	current_eff_row:  base.Row_Id,
	current_err_row:  base.Row_Id,
	current_region:   Region_Id,
	next_region_id:   u32,
	in_defer_depth:   u32,
	infer_depth:      u32,
	row_map_steps:    u32,
	error_occurred:   bool,
	module_sig_hash:  [16]u8,
	module_tpl_hash:  [16]u8,
	local_type_idx:   Sym_Index,
	local_fn_idx:     Sym_Index,
	local_bind_idx:   Sym_Index,
	ctor_name_idx:    Sym_Index,
	indices_built:       bool,
	has_any_methods:     bool,
	has_any_statics:     bool,
	has_any_affine_type: bool,
	has_any_defer:       bool,
}

@(private = "file")
build_local_str_map :: proc(s: ^Sema) -> bool {
	total := lexer.PERSISTENT_STR_COUNT + s.local_interner.entry_count
	mapped, ok := alloc_zero_slice(s.comp_alloc, base.Str_Id, total)
	if !ok {
		return false
	}
	s.local_str_map = mapped
	for i := u32(1); i < total; i += 1 {
		txt := lexer.get_interned_slice(s.local_interner, base.Str_Id(i))
		gid, gok := base.intern_string(s.interner, txt)
		if !gok {
			return false
		}
		s.local_str_map[i] = gid
	}
	return true
}

@(private = "file")
init_phase2_tables :: proc(s: ^Sema) -> bool {
	buf_init(&s.attr_metas)
	buf_init(&s.eff_op_params)
	buf_init(&s.eff_op_param_names)
	buf_init(&s.hdl_clauses)
	buf_init(&s.hdl_target_args)
	buf_init(&s.hdl_req_caps)
	buf_init(&s.handle_plans)
	buf_init(&s.handle_binds)
	buf_init(&s.handle_wires)
	buf_init(&s.inline_clauses)
	buf_init(&s.escape_sites)
	buf_init(&s.closure_eff_uses)
	buf_init(&s.closure_latent_effs)
	buf_init(&s.fn_eff_caps)
	buf_init(&s.affine_moves)
	buf_init(&s.root_spawn_checks)
	buf_init(&s.call_inst_effs)
	buf_init(&s.use_cb_types)
	c := s.comp_alloc
	_, ok_hp := buf_push(&s.handle_plans, c, Handle_Plan{})
	return ok_hp
}

@(private = "file")
destroy_phase2_tables :: proc(s: ^Sema, c: mem.Allocator) {
	buf_destroy(&s.attr_metas, c)
	buf_destroy(&s.eff_op_params, c)
	buf_destroy(&s.eff_op_param_names, c)
	buf_destroy(&s.hdl_clauses, c)
	buf_destroy(&s.hdl_target_args, c)
	buf_destroy(&s.hdl_req_caps, c)
	buf_destroy(&s.handle_plans, c)
	buf_destroy(&s.handle_binds, c)
	buf_destroy(&s.handle_wires, c)
	buf_destroy(&s.inline_clauses, c)
	buf_destroy(&s.escape_sites, c)
	buf_destroy(&s.closure_eff_uses, c)
	buf_destroy(&s.closure_latent_effs, c)
	buf_destroy(&s.fn_eff_caps, c)
	buf_destroy(&s.affine_moves, c)
	buf_destroy(&s.root_spawn_checks, c)
	buf_destroy(&s.call_inst_effs, c)
	buf_destroy(&s.use_cb_types, c)
}

@(private = "file")
seed_builtin_types :: proc(s: ^Sema) -> bool {
	c := s.comp_alloc
	ps := &s.prelude
	c_start := s.ctor_defs.count
	t_idx, ok_t := buf_push(&s.type_defs, c, Type_Def{
		name          = ps.s_fiber_status,
		kind          = .Variant,
		origin_module = s.module_id,
		is_builtin    = true,
		ctors_start   = c_start,
		ctors_len     = 4,
	})
	if !ok_t {
		return false
	}
	def_id := Type_Def_Id(t_idx)
	s.type_defs.items[t_idx].id = def_id
	ctors := [4]base.Str_Id{ps.s_running, ps.s_completed, ps.s_cancelled, ps.s_failed}
	for cname, tag in ctors {
		ci, ok_c := buf_push(&s.ctor_defs, c, Ctor_Def{
			owner_type = def_id,
			name       = cname,
			tag        = u16(tag),
		})
		if !ok_c {
			return false
		}
		s.ctor_defs.items[ci].id = Ctor_Def_Id(ci)
	}
	vty, ok_v := tp_new_nominal(&s.tp, .Variant, def_id, nil)
	if !ok_v {
		return false
	}
	s.ty_fiber_status_def = def_id
	s.ty_fiber_status = vty
	as_idx, ok_as := buf_push(&s.type_defs, c, Type_Def{
		name           = ps.s_abort_signal,
		kind           = .Opaque_Extern,
		origin_module  = s.module_id,
		is_builtin     = true,
		extern_ts_name = ps.s_abort_signal,
	})
	if !ok_as {
		return false
	}
	as_def := Type_Def_Id(as_idx)
	s.type_defs.items[as_idx].id = as_def
	as_ty, ok_ast := tp_new_nominal(&s.tp, .Opaque_Extern, as_def, nil)
	if !ok_ast {
		return false
	}
	s.ty_abort_signal_def = as_def
	s.ty_abort_signal = as_ty
	return seed_builtin_union_types(s)
}

@(private = "file")
seed_builtin_union_types :: proc(s: ^Sema) -> bool {
	c := s.comp_alloc
	ps := &s.prelude
	syms := [3]base.Str_Id{ps.s_union2, ps.s_union3, ps.s_union4}
	arities := [3]u16{2, 3, 4}
	defs: [3]Type_Def_Id
	for i := 0; i < 3; i += 1 {
		u_idx, ok := buf_push(&s.type_defs, c, Type_Def{
			name           = syms[i],
			kind           = .Opaque_Extern,
			origin_module  = s.module_id,
			is_builtin     = true,
			tparams_len    = arities[i],
			extern_ts_name = syms[i],
		})
		if !ok {
			return false
		}
		defs[i] = Type_Def_Id(u_idx)
		s.type_defs.items[u_idx].id = defs[i]
	}
	s.ty_union2_def = defs[0]
	s.ty_union3_def = defs[1]
	s.ty_union4_def = defs[2]
	return true
}

@(private = "file")
seed_builtin_effects :: proc(s: ^Sema) -> bool {
	c := s.comp_alloc
	ps := &s.prelude
	f_idx, ok0 := buf_push(&s.eff_defs, c, Eff_Def{name = ps.s_fail_eff, is_builtin = true})
	a_idx, ok1 := buf_push(&s.eff_defs, c, Eff_Def{name = ps.s_async_eff, is_builtin = true})
	esc_sym, ok_es := base.intern_string(s.interner, "Escape")
	e_idx, ok2 := buf_push(&s.eff_defs, c, Eff_Def{name = esc_sym, is_builtin = true})
	sp_sym, ok_sp := base.intern_string(s.interner, "Spawn")
	sp_idx, ok3 := buf_push(&s.eff_defs, c, Eff_Def{name = sp_sym, is_builtin = true})
	if !(ok0 && ok1 && ok_es && ok2 && ok_sp && ok3) {
		return false
	}
	s.eff_defs.items[f_idx].id = Eff_Def_Id(f_idx)
	s.eff_defs.items[a_idx].id = Eff_Def_Id(a_idx)
	s.eff_defs.items[e_idx].id = Eff_Def_Id(e_idx)
	s.eff_defs.items[sp_idx].id = Eff_Def_Id(sp_idx)
	s.eff_fail_id = Eff_Def_Id(f_idx)
	s.eff_async_id = Eff_Def_Id(a_idx)
	s.eff_escape_id = Eff_Def_Id(e_idx)
	s.eff_spawn_id = Eff_Def_Id(sp_idx)
	return true
}

@(private = "file")
init_sema_tables :: proc(s: ^Sema) -> bool {
	buf_init(&s.type_defs)
	buf_init(&s.field_defs)
	buf_init(&s.ctor_defs)
	buf_init(&s.tparam_syms)
	buf_init(&s.abil_defs)
	buf_init(&s.abil_methods)
	buf_init(&s.abil_method_ps)
	buf_init(&s.abil_impls)
	buf_init(&s.eff_defs)
	buf_init(&s.eff_ops)
	buf_init(&s.hdl_defs)
	buf_init(&s.fn_defs)
	buf_init(&s.macro_defs)
	buf_init(&s.bind_defs)
	buf_init(&s.imports)
	buf_init(&s.imported_type_bindings)
	buf_init(&s.top_exprs)
	buf_init(&s.tests)
	buf_init(&s.locals)
	buf_init(&s.fn_param_locals)
	buf_init(&s.fn_abil_reqs)
	buf_init(&s.call_dict_sites)
	buf_init(&s.call_inst_types)
	buf_init(&s.scc_order)
	buf_init(&s.scc_starts)
	buf_init(&s.esc_modes)
	buf_init(&s.esc_rev_head)
	buf_init(&s.esc_rev_edges)
	buf_init(&s.esc_field_head)
	buf_init(&s.esc_field_owner)
	buf_init(&s.esc_field_sym)
	buf_init(&s.esc_field_nodes)
	buf_init(&s.fn_param_f_escs)
	buf_init(&s.outer_writes)
	buf_init(&s.captures)
	buf_init(&s.abil_checks)
	buf_init(&s.row_map_insts)
	buf_init(&s.row_field_insts)
	buf_init(&s.decision_nodes, MAX_DECISION_NODES)
	buf_init(&s.decision_arms)
	buf_init(&s.scopes)
	buf_init(&s.scope_frames)
	c := s.comp_alloc
	_, ok0 := buf_push(&s.type_defs, c, Type_Def{})
	_, ok1 := buf_push(&s.ctor_defs, c, Ctor_Def{})
	_, ok2 := buf_push(&s.abil_defs, c, Abil_Def{})
	_, ok3 := buf_push(&s.eff_defs, c, Eff_Def{})
	_, ok4 := buf_push(&s.hdl_defs, c, Hdl_Def{})
	_, ok5 := buf_push(&s.fn_defs, c, Fn_Def{})
	_, ok_m := buf_push(&s.macro_defs, c, Macro_Def{})
	_, ok6 := buf_push(&s.bind_defs, c, Bind_Def{})
	_, ok7 := buf_push(&s.locals, c, Local_Var_Desc{})
	_, ok8 := buf_push(&s.esc_modes, c, core_ir.Escape_Mode.Second_Class)
	_, ok9 := buf_push(&s.esc_rev_head, c, NO_EDGE)
	_, ok9a := buf_push(&s.esc_field_head, c, NO_EDGE)
	_, ok9b := buf_push(&s.esc_field_owner, c, INVALID_ESC_NODE)
	_, ok9c := buf_push(&s.esc_field_sym, c, base.INVALID_STR)
	_, ok10 := buf_push(&s.decision_nodes, c, Decision_Node{kind = .Fail})
	ok11 := init_phase2_tables(s)
	return ok0 && ok1 && ok2 && ok3 && ok4 && ok5 && ok_m && ok6 && ok7 &&
		ok8 && ok9 && ok9a && ok9b && ok9c && ok10 && ok11
}

@(private = "file")
register_builtin_ability :: proc(
	s: ^Sema,
	expected_id: Abil_Def_Id,
	name: base.Str_Id,
	method_name: base.Str_Id,
	param_types: []base.Type_Id,
	ret_ty: base.Type_Id,
) -> bool {
	p_start, p_ok := buf_push_slice(&s.abil_method_ps, s.comp_alloc, param_types)
	if !p_ok {
		return false
	}
	m_start, m_ok := buf_push(&s.abil_methods, s.comp_alloc, Abil_Method_Def{
		name         = method_name,
		params_start = p_start,
		params_len   = u16(len(param_types)),
		ret_type     = ret_ty,
	})
	if !m_ok {
		return false
	}
	idx, a_ok := buf_push(&s.abil_defs, s.comp_alloc, Abil_Def{
		id            = expected_id,
		name          = name,
		is_builtin    = true,
		methods_start = m_start,
		methods_len   = 1,
	})
	assert(!a_ok || Abil_Def_Id(idx) == expected_id)
	return a_ok
}

@(private = "file")
seed_builtin_abilities :: proc(s: ^Sema) -> bool {
	self_gen, g_ok := tp_new_gen(&s.tp, 0)
	if !g_ok {
		return false
	}
	ps := &s.prelude
	p1 := [1]base.Type_Id{self_gen}
	p2 := [2]base.Type_Id{self_gen, self_gen}
	ok := register_builtin_ability(s, ABIL_SHOW, ps.s_show_abil, ps.s_show, p1[:], TY_STRING)
	ok = ok && register_builtin_ability(s, ABIL_EQ, ps.s_eq_abil, ps.s_eq, p2[:], TY_BOOL)
	ok = ok && register_builtin_ability(s, ABIL_ORD, ps.s_ord_abil, ps.s_compare, p2[:], TY_INT)
	ok = ok && register_builtin_ability(s, ABIL_ADD, ps.s_add_abil, ps.s_add, p2[:], self_gen)
	ok = ok && register_builtin_ability(s, ABIL_SUB, ps.s_sub_abil, ps.s_sub, p2[:], self_gen)
	ok = ok && register_builtin_ability(s, ABIL_MUL, ps.s_mul_abil, ps.s_mul, p2[:], self_gen)
	ok = ok && register_builtin_ability(s, ABIL_DIV, ps.s_div_abil, ps.s_div, p2[:], self_gen)
	ok = ok && register_builtin_ability(s, ABIL_REM, ps.s_rem_abil, ps.s_rem, p2[:], self_gen)
	ok = ok && register_builtin_ability(s, ABIL_NEG, ps.s_neg_abil, ps.s_neg, p1[:], self_gen)
	return ok
}

@(private = "file")
presize_sema_pools :: proc(s: ^Sema, nc: u32) {
	if nc < 512 {
		return
	}
	c := s.comp_alloc
	loc_hint := nc / 10 + 64
	tp_hint := nc / 10 + 64
	_ = buf_pre_size(&s.locals, c, loc_hint)
	_ = buf_pre_size(&s.esc_modes, c, loc_hint)
	_ = buf_pre_size(&s.esc_rev_head, c, loc_hint)
	_ = buf_pre_size(&s.tp.kinds, c, tp_hint)
	_ = buf_pre_size(&s.tp.flags, c, tp_hint)
	_ = buf_pre_size(&s.tp.levels, c, tp_hint)
	_ = buf_pre_size(&s.tp.a, c, tp_hint)
	_ = buf_pre_size(&s.tp.b, c, tp_hint)
	_ = buf_pre_size(&s.tp.row_descs, c, nc / 24 + 32)
	_ = buf_pre_size(&s.tp.row_entries, c, nc / 24 + 32)
	_ = buf_pre_size(&s.tp.fn_descs, c, nc / 48 + 32)
	_ = buf_pre_size(&s.fn_defs, c, nc / 48 + 32)
	_ = buf_pre_size(&s.type_defs, c, nc / 96 + 32)
	_ = buf_pre_size(&s.ctor_defs, c, nc / 48 + 32)
	_ = buf_pre_size(&s.field_defs, c, nc / 48 + 32)
}

sema_init :: proc(
	s: ^Sema,
	ast_mod: ^ast.Ast_Module,
	source: string,
	local_interner: ^lexer.Local_Interner,
	interner: ^base.String_Interner,
	diags: ^base.Diag_List,
	counters: ^base.Work_Counters,
	comp_alloc: mem.Allocator,
	scratch_alloc: mem.Allocator,
	module_id: base.Module_Id = base.Module_Id(1),
	module_name: string = "main",
	imports: []Imported_Module = nil,
) -> bool {
	assert(s != nil && ast_mod != nil && local_interner != nil && interner != nil)
	assert(comp_alloc.procedure != nil && scratch_alloc.procedure != nil)
	s^ = Sema{
		ast_mod          = ast_mod,
		source           = source,
		local_interner   = local_interner,
		interner         = interner,
		diags            = diags,
		counters         = counters,
		comp_alloc       = comp_alloc,
		scratch_alloc    = scratch_alloc,
		module_id        = module_id,
		provided_imports = imports,
	}
	mname, m_ok := base.intern_string(interner, module_name)
	if !m_ok || !prelude_syms_init(&s.prelude, interner) {
		return false
	}
	s.module_name = mname
	if !type_pool_init(&s.tp, comp_alloc, interner, counters) {
		return false
	}
	unify_ctx_init(&s.uc, &s.tp, comp_alloc, scratch_alloc)
	if !build_local_str_map(s) || !init_sema_tables(s) || !seed_builtin_abilities(s) ||
	   !seed_builtin_effects(s) || !seed_builtin_types(s) {
		sema_destroy(s)
		return false
	}
	nc := ast.ast_node_count(ast_mod)
	ok0, ok1, ok3: bool
	s.node_types, ok0 = alloc_zero_slice(comp_alloc, base.Type_Id, nc)
	s.node_res, ok1 = alloc_zero_slice(comp_alloc, Node_Res, nc)
	s.node_esc, ok3 = alloc_zero_slice(comp_alloc, Esc_Node_Id, nc)
	if !(ok0 && ok1 && ok3) {
		sema_destroy(s)
		return false
	}
	presize_sema_pools(s, nc)
	return true
}

sema_destroy :: proc(s: ^Sema) {
	assert(s != nil)
	c := s.comp_alloc
	unify_ctx_destroy(&s.uc)
	type_pool_destroy(&s.tp)
	free_typed_slice(c, s.local_str_map)
	free_typed_slice(c, s.node_types)
	free_typed_slice(c, s.node_res)
	free_typed_slice(c, s.node_esc)
	buf_destroy(&s.type_defs, c)
	buf_destroy(&s.field_defs, c)
	buf_destroy(&s.ctor_defs, c)
	buf_destroy(&s.tparam_syms, c)
	buf_destroy(&s.abil_defs, c)
	buf_destroy(&s.abil_methods, c)
	buf_destroy(&s.abil_method_ps, c)
	buf_destroy(&s.abil_impls, c)
	buf_destroy(&s.eff_defs, c)
	buf_destroy(&s.eff_ops, c)
	buf_destroy(&s.hdl_defs, c)
	buf_destroy(&s.fn_defs, c)
	buf_destroy(&s.macro_defs, c)
	buf_destroy(&s.bind_defs, c)
	buf_destroy(&s.imports, c)
	buf_destroy(&s.imported_type_bindings, c)
	buf_destroy(&s.top_exprs, c)
	buf_destroy(&s.tests, c)
	buf_destroy(&s.locals, c)
	buf_destroy(&s.fn_param_locals, c)
	buf_destroy(&s.fn_abil_reqs, c)
	buf_destroy(&s.call_dict_sites, c)
	buf_destroy(&s.call_inst_types, c)
	buf_destroy(&s.scc_order, c)
	buf_destroy(&s.scc_starts, c)
	buf_destroy(&s.esc_modes, c)
	buf_destroy(&s.esc_rev_head, c)
	buf_destroy(&s.esc_rev_edges, c)
	buf_destroy(&s.esc_field_head, c)
	buf_destroy(&s.esc_field_owner, c)
	buf_destroy(&s.esc_field_sym, c)
	buf_destroy(&s.esc_field_nodes, c)
	buf_destroy(&s.fn_param_f_escs, c)
	buf_destroy(&s.outer_writes, c)
	buf_destroy(&s.captures, c)
	buf_destroy(&s.abil_checks, c)
	buf_destroy(&s.row_map_insts, c)
	buf_destroy(&s.row_field_insts, c)
	buf_destroy(&s.decision_nodes, c)
	buf_destroy(&s.decision_arms, c)
	buf_destroy(&s.scopes, c)
	buf_destroy(&s.scope_frames, c)
	sym_index_destroy(&s.local_type_idx, c)
	sym_index_destroy(&s.local_fn_idx, c)
	sym_index_destroy(&s.local_bind_idx, c)
	sym_index_destroy(&s.ctor_name_idx, c)
	destroy_phase2_tables(s, c)
	s^ = {}
}

map_ast_str :: proc(s: ^Sema, ast_str: base.Str_Id) -> base.Str_Id {
	if ast_str == base.INVALID_STR {
		return base.INVALID_STR
	}
	idx := u32(ast_str)
	if int(idx) >= len(s.local_str_map) {
		return base.INVALID_STR
	}
	return s.local_str_map[idx]
}

get_sym_text :: proc(s: ^Sema, sym: base.Str_Id) -> string {
	if sym == base.INVALID_STR {
		return ""
	}
	return base.get_interned_string(s.interner, sym)
}

get_ast_int_val :: proc(s: ^Sema, node: base.Node_Id) -> i64 {
	flags := ast.ast_get_flags(s.ast_mod, node)
	data := ast.ast_get_data(s.ast_mod, node)
	if .Out_Of_Line_Pool in flags {
		return ast.ast_get_i64(s.ast_mod, data.a)
	}
	return i64(i32(data.a))
}

get_ast_float_val :: proc(s: ^Sema, node: base.Node_Id) -> f64 {
	data := ast.ast_get_data(s.ast_mod, node)
	return ast.ast_get_f64(s.ast_mod, data.a)
}

get_ast_string_lit :: proc(s: ^Sema, node: base.Node_Id) -> string {
	flags := ast.ast_get_flags(s.ast_mod, node)
	data := ast.ast_get_data(s.ast_mod, node)
	if .In_Str_Arena in flags {
		return ast.ast_get_str(s.ast_mod, base.make_byte_span(data.a, data.b))
	}
	if int(data.b) <= len(s.source) && data.a <= data.b {
		return s.source[data.a:data.b]
	}
	return ""
}

emit_sema_error :: proc(s: ^Sema, code: base.Diag_Code, span: base.Byte_Span, msg: string) {
	s.error_occurred = true
	if s.diags == nil {
		return
	}
	base.push_diag(s.diags, base.Diagnostic{
		code     = code,
		severity = .Error,
		span     = span,
		message  = msg,
	})
}

emit_sema_warning :: proc(s: ^Sema, code: base.Diag_Code, span: base.Byte_Span, msg: string) {
	if s.diags == nil {
		return
	}
	base.push_diag(s.diags, base.Diagnostic{
		code     = code,
		severity = .Warning,
		span     = span,
		message  = msg,
	})
}

emit_unify_diag :: proc(s: ^Sema, res: Unify_Result, span: base.Byte_Span) {
	switch res.err {
	case .Ok:
		return
	case .Type_Mismatch:
		emit_sema_error(s, .E0038_Type_Mismatch, span, "type mismatch")
	case .Occurs_Check:
		emit_sema_error(s, .E0039_Occurs_Check_Failed, span, "infinite cyclic type")
	case .Missing_Field:
		emit_sema_error(s, .E0041_Missing_Record_Field, span, "missing record field")
	case .Arity_Mismatch:
		emit_sema_error(s, .E0040_Arity_Mismatch, span, "arity mismatch")
	case .Linearity_Conflict:
		emit_sema_error(s, .E0049_Multi_Shot_Affine_Violation, span, "multi-shot linearity conflict")
	case .Effect_Mismatch:
		emit_sema_error(s, .E0046_Unhandled_Effect, span, "effect row mismatch")
	case .Ctor_Set_Conflict:
		emit_sema_error(s, .E0046_Unhandled_Effect, span, "error constructor set conflict")
	case .Unify_Steps_Exceeded:
		emit_sema_error(s, .E0027_Max_Unification_Steps_Exceeded, span, "unification step limit")
	case .Row_Limit_Exceeded, .Capacity_Exceeded:
		emit_sema_error(s, .E0028_Max_Capacity_Exceeded, span, "semantic pool capacity exceeded")
	}
}

new_esc_node :: proc(s: ^Sema, mode: core_ir.Escape_Mode = .Second_Class) -> Esc_Node_Id {
	idx, ok0 := buf_push(&s.esc_modes, s.comp_alloc, mode)
	_, ok1 := buf_push(&s.esc_rev_head, s.comp_alloc, NO_EDGE)
	_, ok2 := buf_push(&s.esc_field_head, s.comp_alloc, NO_EDGE)
	_, ok3 := buf_push(&s.esc_field_owner, s.comp_alloc, INVALID_ESC_NODE)
	_, ok4 := buf_push(&s.esc_field_sym, s.comp_alloc, base.INVALID_STR)
	if !(ok0 && ok1 && ok2 && ok3 && ok4) {
		return INVALID_ESC_NODE
	}
	return Esc_Node_Id(idx)
}

find_field_esc :: proc(s: ^Sema, owner: Esc_Node_Id, field_sym: base.Str_Id) -> Esc_Node_Id {
	if owner == INVALID_ESC_NODE || field_sym == base.INVALID_STR ||
		u32(owner) >= s.esc_field_head.count {
		return INVALID_ESC_NODE
	}
	cur := s.esc_field_head.items[u32(owner)]
	for cur != NO_EDGE {
		n := s.esc_field_nodes.items[cur]
		if n.field_sym == field_sym {
			return n.field_esc
		}
		cur = n.next
	}
	return INVALID_ESC_NODE
}

ensure_field_esc :: proc(s: ^Sema, owner: Esc_Node_Id, field_sym: base.Str_Id) -> Esc_Node_Id {
	if owner == INVALID_ESC_NODE || field_sym == base.INVALID_STR ||
		u32(owner) >= s.esc_modes.count {
		return INVALID_ESC_NODE
	}
	if existing := find_field_esc(s, owner, field_sym); existing != INVALID_ESC_NODE {
		return existing
	}
	fe := new_esc_node(s, s.esc_modes.items[u32(owner)])
	if fe == INVALID_ESC_NODE {
		return INVALID_ESC_NODE
	}
	s.esc_field_owner.items[u32(fe)] = owner
	s.esc_field_sym.items[u32(fe)] = field_sym
	head := s.esc_field_head.items[u32(owner)]
	n_idx, ok := buf_push(&s.esc_field_nodes, s.comp_alloc, Esc_Field_Node{
		owner_esc = owner, field_sym = field_sym, field_esc = fe, next = head,
	})
	if ok {
		s.esc_field_head.items[u32(owner)] = n_idx
	}
	add_esc_flow_edge(s, fe, owner)
	return fe
}

add_esc_flow_edge :: proc(s: ^Sema, from: Esc_Node_Id, to: Esc_Node_Id) {
	if from == INVALID_ESC_NODE || to == INVALID_ESC_NODE || from == to {
		return
	}
	head := s.esc_rev_head.items[u32(to)]
	e_idx, ok := buf_push(&s.esc_rev_edges, s.comp_alloc, Esc_Edge{src = from, next = head})
	if ok {
		s.esc_rev_head.items[u32(to)] = e_idx
	}
}

mark_esc_first_class :: proc(s: ^Sema, node: Esc_Node_Id) {
	if node != INVALID_ESC_NODE {
		s.esc_modes.items[u32(node)] = .First_Class
	}
}
