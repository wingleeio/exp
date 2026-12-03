package ast

import "core:mem"
import "exp:base"

when ODIN_ARCH == .wasm32 {
	MAX_AST_NODES_PER_FILE  :: u32(16384)
	MAX_EXTRA_U32_PER_FILE  :: u32(32768)
	MAX_INT_POOL_PER_FILE   :: u32(4096)
	MAX_FLOAT_POOL_PER_FILE :: u32(4096)
	MAX_FMT_SPECS_PER_FILE  :: u32(2048)
	MAX_STR_ARENA_BYTES     :: u32(131072)
	MAX_TRIVIA_PER_FILE     :: u32(4096)
} else {
	MAX_AST_NODES_PER_FILE  :: u32(4 * 1024 * 1024)
	MAX_EXTRA_U32_PER_FILE  :: u32(8 * 1024 * 1024)
	MAX_INT_POOL_PER_FILE   :: u32(2 * 1024 * 1024)
	MAX_FLOAT_POOL_PER_FILE :: u32(2 * 1024 * 1024)
	MAX_FMT_SPECS_PER_FILE  :: u32(256 * 1024)
	MAX_STR_ARENA_BYTES     :: u32(16 * 1024 * 1024)
	MAX_TRIVIA_PER_FILE     :: u32(1024 * 1024)
}

Ast_Data :: struct {
	a: u32,
	b: u32,
}

#assert(size_of(Ast_Data) == 8)

Ast_Pool_Limits :: struct {
	max_nodes:           u32,
	max_extra:           u32,
	max_int_pool:        u32,
	max_float_pool:      u32,
	max_str_arena_bytes: u32,
	max_fmt_specs:       u32,
	max_trivia:          u32,
}

DEFAULT_AST_POOL_LIMITS :: Ast_Pool_Limits{
	max_nodes           = MAX_AST_NODES_PER_FILE,
	max_extra           = MAX_EXTRA_U32_PER_FILE,
	max_int_pool        = MAX_INT_POOL_PER_FILE,
	max_float_pool      = MAX_FLOAT_POOL_PER_FILE,
	max_str_arena_bytes = MAX_STR_ARENA_BYTES,
	max_fmt_specs       = MAX_FMT_SPECS_PER_FILE,
	max_trivia          = MAX_TRIVIA_PER_FILE,
}

Ast_Module :: struct {
	kinds:      Reserved_Array(Ast_Kind),
	flags:      Reserved_Array(Node_Flags),
	data:       Reserved_Array(Ast_Data),
	spans:      Reserved_Array(base.Byte_Span),
	extra:      Reserved_Array(u32),
	int_pool:   Reserved_Array(i64),
	float_pool: Reserved_Array(f64),
	str_arena:  Reserved_Array(u8),
	fmt_specs:       Reserved_Array(Format_Spec),
	trivia:          Reserved_Array(Trivia_Entry),
	member_attrs:    Reserved_Array(Member_Attr_Entry),
	node_provenance: Reserved_Array(Node_Provenance),
	syntax_ctxs:     Reserved_Array(Syntax_Ctx_Entry),
	root:            base.Node_Id,
}

ast_get_extra_slice :: proc {
	ast_get_extra_slice_range,
	ast_get_extra_slice_bounds,
}

@(private = "file")
ast_assert_parallel_invariants :: proc(mod: ^Ast_Module) {
	when ODIN_DEBUG || ODIN_TEST {
		assert(mod != nil)
		node_count := mod.kinds.len_count
		assert(node_count >= 1)
		assert(mod.flags.len_count == node_count)
		assert(mod.data.len_count == node_count)
		assert(mod.spans.len_count == node_count)
		assert(mod.kinds.data != nil)
		assert(mod.kinds.data[0] == .Invalid)
	}
}

@(private = "file")
ast_init_node_pools :: proc(
	mod: ^Ast_Module,
	max_nodes: u32,
	nodes_hint: u32,
	poison_uninit: bool,
) -> mem.Allocator_Error {
	if err := reserved_init(&mod.kinds, max_nodes, nodes_hint, poison_uninit); err != nil {
		return err
	}
	if err := reserved_init(&mod.flags, max_nodes, nodes_hint, poison_uninit); err != nil {
		return err
	}
	if err := reserved_init(&mod.data, max_nodes, nodes_hint, poison_uninit); err != nil {
		return err
	}
	if err := reserved_init(&mod.spans, max_nodes, nodes_hint, poison_uninit); err != nil {
		return err
	}
	return nil
}

@(private = "file")
ast_init_aux_pools :: proc(
	mod: ^Ast_Module,
	source_len_bytes: u32,
	capture_trivia: bool,
	limits: Ast_Pool_Limits,
	poison_uninit: bool,
) -> mem.Allocator_Error {
	extra_hint := min(max(u32(16), source_len_bytes / 6), limits.max_extra)
	if err := reserved_init(&mod.extra, limits.max_extra, extra_hint, poison_uninit); err != nil {
		return err
	}
	if err := reserved_init(&mod.int_pool, limits.max_int_pool, 0, poison_uninit); err != nil {
		return err
	}
	if err := reserved_init(&mod.float_pool, limits.max_float_pool, 0, poison_uninit); err != nil {
		return err
	}
	str_err := reserved_init(&mod.str_arena, limits.max_str_arena_bytes, 0, poison_uninit)
	if str_err != nil {
		return str_err
	}
	if err := reserved_init(&mod.fmt_specs, limits.max_fmt_specs, 0, poison_uninit); err != nil {
		return err
	}
	trivia_max := limits.max_trivia if capture_trivia else u32(0)
	trivia_hint := min(max(u32(16), source_len_bytes / 64), trivia_max) if capture_trivia else 0
	return reserved_init(&mod.trivia, trivia_max, trivia_hint, poison_uninit)
}

ast_module_init_with_limits :: proc(
	mod: ^Ast_Module,
	source_len_bytes: u32,
	capture_trivia: bool,
	limits: Ast_Pool_Limits,
	poison_uninit := false,
) -> mem.Allocator_Error {
	assert(mod != nil)
	mod^ = {}
	if limits.max_nodes == 0 {
		return .Invalid_Argument
	}
	nodes_hint := min(max(u32(16), source_len_bytes / 8), limits.max_nodes)
	if err := ast_init_node_pools(mod, limits.max_nodes, nodes_hint, poison_uninit); err != nil {
		ast_module_destroy(mod)
		return err
	}
	aux_err := ast_init_aux_pools(mod, source_len_bytes, capture_trivia, limits, poison_uninit)
	if aux_err != nil {
		ast_module_destroy(mod)
		return aux_err
	}
	k_idx, k_ok := reserved_push(&mod.kinds, Ast_Kind.Invalid)
	f_idx, f_ok := reserved_push(&mod.flags, Node_Flags{})
	d_idx, d_ok := reserved_push(&mod.data, Ast_Data{})
	s_idx, s_ok := reserved_push(&mod.spans, base.Byte_Span{})
	if !(k_ok && f_ok && d_ok && s_ok) {
		ast_module_destroy(mod)
		return .Out_Of_Memory
	}
	assert(k_idx == 0 && f_idx == 0 && d_idx == 0 && s_idx == 0)
	mod.root = base.INVALID_NODE
	return nil
}

ast_module_init :: proc(
	mod: ^Ast_Module,
	source_len_bytes: u32,
	capture_trivia := false,
	poison_uninit := false,
) -> mem.Allocator_Error {
	return ast_module_init_with_limits(
		mod,
		source_len_bytes,
		capture_trivia,
		DEFAULT_AST_POOL_LIMITS,
		poison_uninit,
	)
}

ast_module_destroy :: proc(mod: ^Ast_Module) {
	assert(mod != nil)
	reserved_destroy(&mod.syntax_ctxs)
	reserved_destroy(&mod.node_provenance)
	reserved_destroy(&mod.member_attrs)
	reserved_destroy(&mod.trivia)
	reserved_destroy(&mod.fmt_specs)
	reserved_destroy(&mod.str_arena)
	reserved_destroy(&mod.float_pool)
	reserved_destroy(&mod.int_pool)
	reserved_destroy(&mod.extra)
	reserved_destroy(&mod.spans)
	reserved_destroy(&mod.data)
	reserved_destroy(&mod.flags)
	reserved_destroy(&mod.kinds)
	mod.root = base.INVALID_NODE
}

ast_push_node :: proc(
	mod: ^Ast_Module,
	kind: Ast_Kind,
	flags: Node_Flags,
	data: Ast_Data,
	span: base.Byte_Span,
) -> (base.Node_Id, bool) {
	ast_assert_parallel_invariants(mod)
	assert(kind != .Invalid)
	assert(span.start_bytes <= span.end_bytes)
	if !reserved_ensure_capacity(&mod.kinds, 1) ||
	   !reserved_ensure_capacity(&mod.flags, 1) ||
	   !reserved_ensure_capacity(&mod.data, 1) ||
	   !reserved_ensure_capacity(&mod.spans, 1) {
		return base.INVALID_NODE, false
	}
	k_idx, k_ok := reserved_push(&mod.kinds, kind)
	f_idx, f_ok := reserved_push(&mod.flags, flags)
	d_idx, d_ok := reserved_push(&mod.data, data)
	s_idx, s_ok := reserved_push(&mod.spans, span)
	assert(k_ok && f_ok && d_ok && s_ok)
	assert(k_idx == f_idx && k_idx == d_idx && k_idx == s_idx)
	assert(k_idx >= 1)
	return base.Node_Id(k_idx), true
}

ast_push_node_checked :: proc(
	mod: ^Ast_Module,
	kind: Ast_Kind,
	flags: Node_Flags,
	data: Ast_Data,
	span: base.Byte_Span,
	child_ids: []base.Node_Id,
) -> (base.Node_Id, bool) {
	ast_assert_parallel_invariants(mod)
	next_id := mod.kinds.len_count
	for child in child_ids {
		if child != base.INVALID_NODE {
			assert(u32(child) < next_id)
		}
	}
	id, ok := ast_push_node(mod, kind, flags, data, span)
	if ok {
		assert(u32(id) == next_id)
	}
	return id, ok
}

ast_push_extra :: proc(mod: ^Ast_Module, value: u32) -> (u32, bool) {
	assert(mod != nil)
	return reserved_push(&mod.extra, value)
}

ast_push_extra_slice :: proc(mod: ^Ast_Module, values: []u32) -> (Extra_Range, bool) {
	assert(mod != nil)
	count, count_ok := base.int_to_u32(len(values))
	if !count_ok {
		return Extra_Range{}, false
	}
	start, ok := reserved_push_slice(&mod.extra, values)
	if !ok {
		return Extra_Range{}, false
	}
	return Extra_Range{start = start, end = start + count}, true
}

ast_push_i64 :: proc(mod: ^Ast_Module, value: i64) -> (u32, bool) {
	assert(mod != nil)
	return reserved_push(&mod.int_pool, value)
}

ast_push_f64 :: proc(mod: ^Ast_Module, value: f64) -> (u32, bool) {
	assert(mod != nil)
	return reserved_push(&mod.float_pool, base.canonicalize_f64(value))
}

ast_push_str_bytes :: proc(mod: ^Ast_Module, bytes: []u8) -> (base.Byte_Span, bool) {
	assert(mod != nil)
	count, count_ok := base.int_to_u32(len(bytes))
	if !count_ok {
		return base.Byte_Span{}, false
	}
	start, ok := reserved_push_slice(&mod.str_arena, bytes)
	if !ok {
		return base.Byte_Span{}, false
	}
	return base.make_byte_span(start, start + count), true
}

ast_push_fmt_spec :: proc(mod: ^Ast_Module, spec: Format_Spec) -> (u32, bool) {
	assert(mod != nil)
	return reserved_push(&mod.fmt_specs, spec)
}

ast_push_trivia :: proc(mod: ^Ast_Module, entry: Trivia_Entry) -> (u32, bool) {
	assert(mod != nil)
	assert(entry.span.start_bytes <= entry.span.end_bytes)
	return reserved_push(&mod.trivia, entry)
}

ast_node_count :: proc(mod: ^Ast_Module) -> u32 {
	ast_assert_parallel_invariants(mod)
	return mod.kinds.len_count
}

ast_get_kind :: proc(mod: ^Ast_Module, id: base.Node_Id) -> Ast_Kind {
	ast_assert_parallel_invariants(mod)
	return reserved_get(&mod.kinds, u32(id))
}

ast_get_flags :: proc(mod: ^Ast_Module, id: base.Node_Id) -> Node_Flags {
	ast_assert_parallel_invariants(mod)
	return reserved_get(&mod.flags, u32(id))
}

ast_get_data :: proc(mod: ^Ast_Module, id: base.Node_Id) -> Ast_Data {
	ast_assert_parallel_invariants(mod)
	return reserved_get(&mod.data, u32(id))
}

ast_get_span :: proc(mod: ^Ast_Module, id: base.Node_Id) -> base.Byte_Span {
	ast_assert_parallel_invariants(mod)
	return reserved_get(&mod.spans, u32(id))
}

ast_get_extra_slice_range :: proc(mod: ^Ast_Module, range: Extra_Range) -> []u32 {
	assert(mod != nil)
	return reserved_subslice(&mod.extra, range.start, range.end)
}

ast_get_extra_slice_bounds :: proc(mod: ^Ast_Module, start: u32, end: u32) -> []u32 {
	assert(mod != nil)
	return reserved_subslice(&mod.extra, start, end)
}

ast_get_str :: proc(mod: ^Ast_Module, span: base.Byte_Span) -> string {
	assert(mod != nil)
	return string(reserved_subslice(&mod.str_arena, span.start_bytes, span.end_bytes))
}

ast_get_i64 :: proc(mod: ^Ast_Module, index: u32) -> i64 {
	assert(mod != nil)
	return reserved_get(&mod.int_pool, index)
}

ast_get_f64 :: proc(mod: ^Ast_Module, index: u32) -> f64 {
	assert(mod != nil)
	return reserved_get(&mod.float_pool, index)
}

ast_get_fmt_spec :: proc(mod: ^Ast_Module, index: u32) -> Format_Spec {
	assert(mod != nil)
	return reserved_get(&mod.fmt_specs, index)
}

ast_get_trivia :: proc(mod: ^Ast_Module) -> []Trivia_Entry {
	assert(mod != nil)
	return reserved_slice(&mod.trivia)
}

@(private = "file")
memory_stats_add :: proc(dst: ^base.Memory_Stats, src: base.Memory_Stats) {
	dst.live_bytes += src.live_bytes
	dst.reserved_bytes += src.reserved_bytes
	dst.committed_bytes += src.committed_bytes
	dst.unused_retained_bytes += src.unused_retained_bytes
	dst.reclaimable_bytes += src.reclaimable_bytes
}

ast_memory_stats :: proc(mod: ^Ast_Module) -> base.Memory_Stats {
	assert(mod != nil)
	total: base.Memory_Stats
	memory_stats_add(&total, reserved_stats(&mod.kinds))
	memory_stats_add(&total, reserved_stats(&mod.flags))
	memory_stats_add(&total, reserved_stats(&mod.data))
	memory_stats_add(&total, reserved_stats(&mod.spans))
	memory_stats_add(&total, reserved_stats(&mod.extra))
	memory_stats_add(&total, reserved_stats(&mod.int_pool))
	memory_stats_add(&total, reserved_stats(&mod.float_pool))
	memory_stats_add(&total, reserved_stats(&mod.str_arena))
	memory_stats_add(&total, reserved_stats(&mod.fmt_specs))
	memory_stats_add(&total, reserved_stats(&mod.trivia))
	return total
}

@(private = "file")
Node_Verify_Shape :: enum u8 {
	Leaf,
	Int_Lit,
	Float_Lit,
	String_Lit,
	Unary_Op_Node,
	Child_A,
	Child_B,
	Format_Part_Node,
	Child_AB,
	Extra_Nodes,
	Extra_Syms,
	Extra_Sym_Then_Nodes,
	Binary_Pair,
	Child_A_Extra_Pair,
	Field_Decl_Pair,
	Fn_Decl_Layout,
	Fn_Sig_Layout,
	Type_Decl_Layout,
	Effect_Decl_Layout,
	Handler_Decl_Layout,
	Handler_Clause_Layout,
}

@(private = "file")
ast_kind_verify_shape :: proc(kind: Ast_Kind) -> Node_Verify_Shape {
	switch kind {
	case .Invalid, .Error, .Lit_Bool, .Lit_Unit, .Ident_Lower, .Ident_Upper, .Wildcard,
		.Field_Accessor, .Break_Stmt, .Continue_Stmt, .Pat_Wildcard, .Pat_Ident, .Pat_Lit_Bool,
		.Pat_Unit, .Ty_Var, .Ty_Unit, .Type_Param, .Type_Opaque:
		return .Leaf
	case .Lit_Int, .Pat_Lit_Int:
		return .Int_Lit
	case .Lit_Float, .Pat_Lit_Float:
		return .Float_Lit
	case .Lit_String, .Pat_Lit_String:
		return .String_Lit
	case .Unary_Op:
		return .Unary_Op_Node
	case .Field_Access, .Return_Stmt, .Defer_Stmt, .Use_Expr, .Record_Spread, .Pat_List_Rest,
		.Type_Alias, .Type_Distinct, .Ty_Effect_Entry, .Paren_Expr, .Loop_Expr:
		return .Child_A
	case .Import_Decl, .Named_Arg, .Record_Field, .Pat_Record_Field, .Ty_Record_Field, .Param,
		.Ty_Constraint:
		return .Child_B
	case .Format_Part:
		return .Format_Part_Node
	case .Assign, .Bind_Pattern, .Index_Access, .Map_Entry, .Range_Expr, .While_Expr, .Typed_Expr,
		.Pat_Or, .Value_Clause:
		return .Child_AB
	case .Module, .Block, .String_Interp, .Record_Lit, .Tuple_Lit, .List_Lit, .Map_Lit,
		.Type_Ability, .Type_Record, .Type_Struct, .Type_Variant, .Pat_Record, .Pat_Tuple,
		.Pat_List, .Ty_Tuple, .Ty_Error_Union, .Use_Handle, .Match_Expr, .Call, .Lambda,
		.Do_Block, .Handle_Expr, .Use_Bind, .Pat_Ctor, .Ty_Named, .Ty_Fail_Set, .Ty_Record,
		.Ty_Effect_Row, .Ty_Fn, .Binding_Decl:
		return .Extra_Nodes
	case .Path_Expr:
		return .Extra_Syms
	case .Attr, .Ctor_Decl, .Macro_Invoke:
		return .Extra_Sym_Then_Nodes
	case .Binary_Op:
		return .Binary_Pair
	case .If_Expr, .Match_Arm, .For_Expr:
		return .Child_A_Extra_Pair
	case .Field_Decl:
		return .Field_Decl_Pair
	case .Fn_Decl:
		return .Fn_Decl_Layout
	case .Fn_Sig:
		return .Fn_Sig_Layout
	case .Type_Decl:
		return .Type_Decl_Layout
	case .Effect_Decl:
		return .Effect_Decl_Layout
	case .Handler_Decl:
		return .Handler_Decl_Layout
	case .Handler_Clause:
		return .Handler_Clause_Layout
	}
	unreachable()
}

@(private = "file")
ast_verify_child_id :: proc(child: base.Node_Id, parent_idx: u32) -> bool {
	return child == base.INVALID_NODE || u32(child) < parent_idx
}

@(private = "file")
ast_verify_extra_nodes :: proc(
	mod: ^Ast_Module,
	start: u32,
	end: u32,
	parent_idx: u32,
) -> bool {
	if start > end || end > mod.extra.len_count {
		return false
	}
	for i := start; i < end; i += 1 {
		if !ast_verify_child_id(base.Node_Id(mod.extra.data[i]), parent_idx) {
			return false
		}
	}
	return true
}

@(private = "file")
ast_verify_structured_decl :: proc(
	mod: ^Ast_Module,
	start: u32,
	end: u32,
	sym_count: u32,
	fixed_node_count: u32,
	section_count: u32,
	parent_idx: u32,
) -> bool {
	if start > end || end > mod.extra.len_count {
		return false
	}
	header_len := sym_count + fixed_node_count + section_count
	total_len := end - start
	if total_len < header_len {
		return false
	}
	fixed_start := start + sym_count
	if !ast_verify_extra_nodes(mod, fixed_start, fixed_start + fixed_node_count, parent_idx) {
		return false
	}
	if section_count > 0 {
		counts_start := fixed_start + fixed_node_count
		expected_tail: u32 = 0
		for i := u32(0); i < section_count; i += 1 {
			next_tail, ok := base.checked_add_u32(expected_tail, mod.extra.data[counts_start + i])
			if !ok {
				return false
			}
			expected_tail = next_tail
		}
		if expected_tail != total_len - header_len {
			return false
		}
	}
	return ast_verify_extra_nodes(mod, start + header_len, end, parent_idx)
}

@(private = "file")
ast_verify_node :: proc(mod: ^Ast_Module, idx: u32) -> bool {
	kind := mod.kinds.data[idx]
	if kind == .Invalid {
		return false
	}
	span := mod.spans.data[idx]
	if span.start_bytes > span.end_bytes {
		return false
	}
	flags := mod.flags.data[idx]
	data := mod.data.data[idx]
	switch ast_kind_verify_shape(kind) {
	case .Leaf:
		return true
	case .Int_Lit:
		return !(.Out_Of_Line_Pool in flags) || data.a < mod.int_pool.len_count
	case .Float_Lit:
		return data.a < mod.float_pool.len_count
	case .String_Lit:
		return !(.In_Str_Arena in flags) || (data.a <= data.b && data.b <= mod.str_arena.len_count)
	case .Unary_Op_Node:
		return data.b < u32(len(Op_Kind)) && ast_verify_child_id(base.Node_Id(data.a), idx)
	case .Child_A:
		return ast_verify_child_id(base.Node_Id(data.a), idx)
	case .Child_B:
		return ast_verify_child_id(base.Node_Id(data.b), idx)
	case .Format_Part_Node:
		spec_ok := data.a == EXTRA_NONE || data.a < mod.fmt_specs.len_count
		return spec_ok && ast_verify_child_id(base.Node_Id(data.b), idx)
	case .Child_AB:
		return ast_verify_child_id(base.Node_Id(data.a), idx) &&
			ast_verify_child_id(base.Node_Id(data.b), idx)
	case .Extra_Nodes:
		return ast_verify_extra_nodes(mod, data.a, data.b, idx)
	case .Extra_Syms:
		return data.a <= data.b && data.b <= mod.extra.len_count
	case .Extra_Sym_Then_Nodes:
		return ast_verify_structured_decl(mod, data.a, data.b, 1, 0, 0, idx)
	case .Binary_Pair:
		end, ok := base.checked_add_u32(data.b, 2)
		return ok && data.a < u32(len(Op_Kind)) && ast_verify_extra_nodes(mod, data.b, end, idx)
	case .Child_A_Extra_Pair:
		end, ok := base.checked_add_u32(data.b, 2)
		return ok && ast_verify_child_id(base.Node_Id(data.a), idx) &&
			ast_verify_extra_nodes(mod, data.b, end, idx)
	case .Field_Decl_Pair:
		end, ok := base.checked_add_u32(data.b, 2)
		return ok && ast_verify_extra_nodes(mod, data.b, end, idx)
	case .Fn_Decl_Layout:
		return ast_verify_structured_decl(mod, data.a, data.b, 2, 3, 4, idx)
	case .Fn_Sig_Layout:
		return ast_verify_structured_decl(mod, data.a, data.b, 1, 2, 3, idx)
	case .Type_Decl_Layout:
		return ast_verify_structured_decl(mod, data.a, data.b, 1, 1, 2, idx)
	case .Effect_Decl_Layout:
		return ast_verify_structured_decl(mod, data.a, data.b, 1, 0, 3, idx)
	case .Handler_Decl_Layout:
		return ast_verify_structured_decl(mod, data.a, data.b, 1, 1, 4, idx)
	case .Handler_Clause_Layout:
		return ast_verify_structured_decl(mod, data.a, data.b, 3, 2, 0, idx)
	}
	unreachable()
}

ast_verify_post_order :: proc(mod: ^Ast_Module) -> bool {
	if mod == nil {
		return false
	}
	node_count := mod.kinds.len_count
	if node_count < 1 || mod.kinds.data == nil {
		return false
	}
	if mod.flags.len_count != node_count ||
	   mod.data.len_count != node_count ||
	   mod.spans.len_count != node_count {
		return false
	}
	if mod.kinds.data[0] != .Invalid {
		return false
	}
	if mod.root != base.INVALID_NODE && u32(mod.root) >= node_count {
		return false
	}
	for idx := u32(1); idx < node_count; idx += 1 {
		if !ast_verify_node(mod, idx) {
			return false
		}
	}
	return true
}

@(private = "file")
MAX_COLD_MACRO_ENTRIES :: u32(65536)

ast_push_member_attr :: proc(
	mod: ^Ast_Module,
	owner_node: base.Node_Id,
	attr_node: base.Node_Id,
) -> bool {
	assert(mod != nil)
	if owner_node == base.INVALID_NODE || attr_node == base.INVALID_NODE {
		return false
	}
	if mod.member_attrs.max_count == 0 {
		if reserved_init(&mod.member_attrs, MAX_COLD_MACRO_ENTRIES, 16, false) != nil {
			return false
		}
	}
	_, ok := reserved_push(&mod.member_attrs, Member_Attr_Entry{
		owner_node = owner_node,
		attr_node  = attr_node,
	})
	return ok
}

ast_get_member_attrs :: proc(mod: ^Ast_Module) -> []Member_Attr_Entry {
	assert(mod != nil)
	if mod.member_attrs.len_count == 0 {
		return nil
	}
	return reserved_slice(&mod.member_attrs)
}

ast_push_provenance :: proc(mod: ^Ast_Module, prov: Node_Provenance) -> bool {
	assert(mod != nil)
	if mod.node_provenance.max_count == 0 {
		if reserved_init(&mod.node_provenance, MAX_COLD_MACRO_ENTRIES, 32, false) != nil {
			return false
		}
	}
	_, ok := reserved_push(&mod.node_provenance, prov)
	return ok
}

ast_find_provenance :: proc(
	mod: ^Ast_Module,
	node_id: base.Node_Id,
) -> (Node_Provenance, bool) {
	assert(mod != nil)
	if mod.node_provenance.len_count == 0 || node_id == base.INVALID_NODE {
		return Node_Provenance{}, false
	}
	entries := reserved_slice(&mod.node_provenance)
	for i := len(entries) - 1; i >= 0; i -= 1 {
		if entries[i].node_id == node_id {
			return entries[i], true
		}
	}
	return Node_Provenance{}, false
}

ast_push_syntax_ctx :: proc(
	mod: ^Ast_Module,
	entry: Syntax_Ctx_Entry,
) -> (base.Syntax_Ctx_Id, bool) {
	assert(mod != nil)
	if mod.syntax_ctxs.max_count == 0 {
		if reserved_init(&mod.syntax_ctxs, MAX_COLD_MACRO_ENTRIES, 16, false) != nil {
			return base.SYNTAX_CTX_ROOT, false
		}
		_, root_ok := reserved_push(&mod.syntax_ctxs, Syntax_Ctx_Entry{kind = .Root})
		if !root_ok {
			return base.SYNTAX_CTX_ROOT, false
		}
	}
	idx, ok := reserved_push(&mod.syntax_ctxs, entry)
	if !ok {
		return base.SYNTAX_CTX_ROOT, false
	}
	return base.Syntax_Ctx_Id(idx), true
}

ast_get_syntax_ctx :: proc(
	mod: ^Ast_Module,
	id: base.Syntax_Ctx_Id,
) -> (Syntax_Ctx_Entry, bool) {
	assert(mod != nil)
	if id == base.SYNTAX_CTX_ROOT || u32(id) >= mod.syntax_ctxs.len_count {
		return Syntax_Ctx_Entry{kind = .Root}, false
	}
	return mod.syntax_ctxs.data[u32(id)], true
}
