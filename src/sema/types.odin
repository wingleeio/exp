package sema

import "core:mem"
import "exp:base"
import "exp:core_ir"

LIN_OPEN  :: Lin_Id(0)
LIN_MULTI :: Lin_Id(1)
LIN_ONE   :: Lin_Id(2)

ROW_EMPTY_REC :: base.Row_Id(1)
ROW_EMPTY_EFF :: base.Row_Id(2)
ROW_EMPTY_ERR :: base.Row_Id(3)

TY_UNIT   :: base.Type_Id(1)
TY_NEVER  :: base.Type_Id(2)
TY_BOOL   :: base.Type_Id(3)
TY_INT    :: base.Type_Id(4)
TY_FLOAT  :: base.Type_Id(5)
TY_STRING :: base.Type_Id(6)
TY_BYTES  :: base.Type_Id(7)
TY_RANGE  :: base.Type_Id(8)

LEVEL_FROZEN :: u16(0xFFFF)

Type_Kind :: enum u8 {
	Invalid,
	Prim_Unit,
	Prim_Never,
	Prim_Bool,
	Prim_Int,
	Prim_Float,
	Prim_String,
	Prim_Bytes,
	Int_Lit_Poly,
	Var,
	Link,
	Gen,
	Rigid,
	App,
	Fn,
	Tuple,
	Record,
	Variant,
	Distinct,
	Option,
	List,
	Vector,
	Map,
	Ref,
	Range,
	Handler,
	Error_Union,
	Fail_Set,
	Fiber,
	Channel,
	Semaphore,
	Opaque_Extern,
}

Type_Flag :: enum u8 {
	Val_Kind,
	Is_Affine_Known,
	Is_Affine_Val,
	Is_Named_Record,
}

Type_Flags :: bit_set[Type_Flag; u8]

Fn_Flag :: enum u8 {
	Is_First_Class,
	Has_Latent_Caps,
}

Fn_Flags :: bit_set[Fn_Flag; u8]

Fn_Type_Desc :: struct {
	params_start: u32,
	param_count:  u16,
	flags:        Fn_Flags,
	escape_mode:  core_ir.Escape_Mode,
	ret_type:     base.Type_Id,
	effect_row:   base.Row_Id,
	error_row:    base.Row_Id,
	region_id:    Region_Id,
}

Row_Kind :: enum u8 {
	Closed,
	Open,
	Var,
	Link,
	Gen,
	Rigid,
}

Row_Domain :: enum u8 {
	Record,
	Effect,
	Error,
}

Row_Entry_Flag :: enum u8 {
	Row_Mapped,
	Has_Default,
}

Row_Entry_Flags :: bit_set[Row_Entry_Flag; u8]

Row_Flag :: enum u8 {
	Has_Async,
	Has_Control,
	Is_Finalized_Interned,
}

Row_Flags :: bit_set[Row_Flag; u8]

Row_Entry :: struct {
	label_sym:   base.Str_Id,
	payload:     base.Type_Id,
	sort_prefix: u64,
	lin:         Lin_Id,
	occ_index:   u16,
	flags:       Row_Entry_Flags,
	_pad:        u8,
}

Row_Desc :: struct {
	entries_start: u32,
	tail:          base.Row_Id,
	tail_lin:      Lin_Id,
	entry_len:     u16,
	level:         u16,
	kind:          Row_Kind,
	domain:        Row_Domain,
	flags:         Row_Flags,
	_pad:          u8,
}

Ctor_Set_Kind :: enum u8 {
	Const,
	Var,
	Link,
	Gen,
	Rigid,
}

Ctor_Edge_Kind :: enum u8 {
	Sub,
	Diff,
}

Ctor_Set_Desc :: struct {
	lower:       u64,
	upper:       u64,
	edge_head:   u32,
	rev_head:    u32,
	extra_index: u32,
	level:       u16,
	word_count:  u16,
	kind:        Ctor_Set_Kind,
	_pad:        [3]u8,
}

Ctor_Edge :: struct {
	src:      Ctor_Set_Id,
	dst:      Ctor_Set_Id,
	next_out: u32,
	next_in:  u32,
	sub_mask: u64,
	kind:     Ctor_Edge_Kind,
	_pad:     [7]u8,
}

Lin_Kind :: enum u8 {
	Open,
	Multi,
	One,
	Var,
	Link,
	Gen,
	Rigid,
}

Lin_Desc :: struct {
	kind:      Lin_Kind,
	_pad:      u8,
	level:     u16,
	target_id: u32,
}

Var_Abil_Node :: struct {
	abil_def: Abil_Def_Id,
	next:     u32,
}

Type_Pool :: struct {
	alloc:        mem.Allocator,
	interner:     ^base.String_Interner,
	counters:     ^base.Work_Counters,
	kinds:        Dyn_Buf(Type_Kind),
	flags:        Dyn_Buf(Type_Flags),
	levels:       Dyn_Buf(u16),
	a:            Dyn_Buf(u32),
	b:            Dyn_Buf(u32),
	fn_descs:     Dyn_Buf(Fn_Type_Desc),
	type_args:    Dyn_Buf(base.Type_Id),
	var_abils:    Dyn_Buf(Var_Abil_Node),
	row_descs:    Dyn_Buf(Row_Desc),
	row_entries:  Dyn_Buf(Row_Entry),
	ctor_sets:    Dyn_Buf(Ctor_Set_Desc),
	ctor_edges:   Dyn_Buf(Ctor_Edge),
	lins:         Dyn_Buf(Lin_Desc),
	int_lit_vars: Dyn_Buf(base.Type_Id),
}

type_pool_init :: proc(
	tp: ^Type_Pool,
	alloc: mem.Allocator,
	interner: ^base.String_Interner,
	counters: ^base.Work_Counters,
) -> bool {
	assert(tp != nil)
	assert(alloc.procedure != nil)
	assert(interner != nil)
	tp^ = Type_Pool{alloc = alloc, interner = interner, counters = counters}
	buf_init(&tp.kinds)
	buf_init(&tp.flags)
	buf_init(&tp.levels)
	buf_init(&tp.a)
	buf_init(&tp.b)
	buf_init(&tp.fn_descs)
	buf_init(&tp.type_args)
	buf_init(&tp.var_abils)
	buf_init(&tp.row_descs)
	buf_init(&tp.row_entries)
	buf_init(&tp.ctor_sets)
	buf_init(&tp.ctor_edges)
	buf_init(&tp.lins)
	buf_init(&tp.int_lit_vars)
	return type_pool_seed_builtins(tp)
}

@(private = "file")
type_pool_seed_builtins :: proc(tp: ^Type_Pool) -> bool {
	_, ok0 := tp_push_raw(tp, .Invalid, {}, LEVEL_FROZEN, 0, 0)
	t1, ok1 := tp_push_raw(tp, .Prim_Unit, {.Val_Kind}, LEVEL_FROZEN, 0, 0)
	t2, ok2 := tp_push_raw(tp, .Prim_Never, {.Val_Kind}, LEVEL_FROZEN, 0, 0)
	t3, ok3 := tp_push_raw(tp, .Prim_Bool, {.Val_Kind}, LEVEL_FROZEN, 0, 0)
	t4, ok4 := tp_push_raw(tp, .Prim_Int, {.Val_Kind}, LEVEL_FROZEN, 0, 0)
	t5, ok5 := tp_push_raw(tp, .Prim_Float, {.Val_Kind}, LEVEL_FROZEN, 0, 0)
	t6, ok6 := tp_push_raw(tp, .Prim_String, {.Val_Kind}, LEVEL_FROZEN, 0, 0)
	t7, ok7 := tp_push_raw(tp, .Prim_Bytes, {.Val_Kind}, LEVEL_FROZEN, 0, 0)
	t8, ok8 := tp_push_raw(tp, .Range, {.Val_Kind}, LEVEL_FROZEN, 0, 0)
	if !(ok0 && ok1 && ok2 && ok3 && ok4 && ok5 && ok6 && ok7 && ok8) {
		return false
	}
	assert(t1 == TY_UNIT && t2 == TY_NEVER && t3 == TY_BOOL && t4 == TY_INT)
	assert(t5 == TY_FLOAT && t6 == TY_STRING && t7 == TY_BYTES && t8 == TY_RANGE)
	_, ok_va := buf_push(&tp.var_abils, tp.alloc, Var_Abil_Node{})
	_, ok_fn := buf_push(&tp.fn_descs, tp.alloc, Fn_Type_Desc{})
	_, ok_r0 := buf_push(&tp.row_descs, tp.alloc, Row_Desc{})
	r1, ok_r1 := buf_push(&tp.row_descs, tp.alloc, Row_Desc{kind = .Closed, domain = .Record})
	r2, ok_r2 := buf_push(&tp.row_descs, tp.alloc, Row_Desc{kind = .Closed, domain = .Effect})
	r3, ok_r3 := buf_push(&tp.row_descs, tp.alloc, Row_Desc{kind = .Closed, domain = .Error})
	_, ok_cs := buf_push(&tp.ctor_sets, tp.alloc, Ctor_Set_Desc{})
	l0, ok_l0 := buf_push(&tp.lins, tp.alloc, Lin_Desc{kind = .Open, level = LEVEL_FROZEN})
	l1, ok_l1 := buf_push(&tp.lins, tp.alloc, Lin_Desc{kind = .Multi, level = LEVEL_FROZEN})
	l2, ok_l2 := buf_push(&tp.lins, tp.alloc, Lin_Desc{kind = .One, level = LEVEL_FROZEN})
	if !(ok_va && ok_fn && ok_r0 && ok_r1 && ok_r2 && ok_r3 && ok_cs && ok_l0 && ok_l1 && ok_l2) {
		return false
	}
	assert(base.Row_Id(r1) == ROW_EMPTY_REC && base.Row_Id(r2) == ROW_EMPTY_EFF)
	assert(base.Row_Id(r3) == ROW_EMPTY_ERR)
	assert(Lin_Id(l0) == LIN_OPEN && Lin_Id(l1) == LIN_MULTI && Lin_Id(l2) == LIN_ONE)
	return true
}

type_pool_destroy :: proc(tp: ^Type_Pool) {
	assert(tp != nil)
	alloc := tp.alloc
	buf_destroy(&tp.kinds, alloc)
	buf_destroy(&tp.flags, alloc)
	buf_destroy(&tp.levels, alloc)
	buf_destroy(&tp.a, alloc)
	buf_destroy(&tp.b, alloc)
	buf_destroy(&tp.fn_descs, alloc)
	buf_destroy(&tp.type_args, alloc)
	buf_destroy(&tp.var_abils, alloc)
	buf_destroy(&tp.row_descs, alloc)
	buf_destroy(&tp.row_entries, alloc)
	buf_destroy(&tp.ctor_sets, alloc)
	buf_destroy(&tp.ctor_edges, alloc)
	buf_destroy(&tp.lins, alloc)
	buf_destroy(&tp.int_lit_vars, alloc)
	tp^ = {}
}

tp_push_raw :: proc(
	tp: ^Type_Pool,
	kind: Type_Kind,
	flags: Type_Flags,
	level: u16,
	a: u32,
	b: u32,
) -> (base.Type_Id, bool) {
	idx, ok0 := buf_push(&tp.kinds, tp.alloc, kind)
	_, ok1 := buf_push(&tp.flags, tp.alloc, flags)
	_, ok2 := buf_push(&tp.levels, tp.alloc, level)
	_, ok3 := buf_push(&tp.a, tp.alloc, a)
	_, ok4 := buf_push(&tp.b, tp.alloc, b)
	if !(ok0 && ok1 && ok2 && ok3 && ok4) {
		return base.INVALID_TYPE, false
	}
	return base.Type_Id(idx), true
}

tp_new_var :: proc(tp: ^Type_Pool, level: u16, val_kind := false) -> (base.Type_Id, bool) {
	if tp.counters != nil {
		tp.counters.type_vars_created += 1
	}
	fl := Type_Flags{.Val_Kind} if val_kind else Type_Flags{}
	return tp_push_raw(tp, .Var, fl, level, 0, 0)
}

tp_new_int_lit_poly :: proc(tp: ^Type_Pool, level: u16) -> (base.Type_Id, bool) {
	if tp.counters != nil {
		tp.counters.type_vars_created += 1
	}
	id, ok := tp_push_raw(tp, .Int_Lit_Poly, {.Val_Kind}, level, 0, 0)
	if !ok {
		return base.INVALID_TYPE, false
	}
	_, _ = buf_push(&tp.int_lit_vars, tp.alloc, id)
	return id, true
}

tp_new_gen :: proc(tp: ^Type_Pool, gen_idx: u32, abil_head: u32 = 0) -> (base.Type_Id, bool) {
	return tp_push_raw(tp, .Gen, {}, LEVEL_FROZEN, gen_idx, abil_head)
}

tp_new_rigid :: proc(
	tp: ^Type_Pool,
	sym: base.Str_Id,
	level: u16,
	abil_head: u32 = 0,
) -> (base.Type_Id, bool) {
	return tp_push_raw(tp, .Rigid, {}, level, u32(sym), abil_head)
}

tp_add_var_ability :: proc(tp: ^Type_Pool, ty: base.Type_Id, abil: Abil_Def_Id) -> bool {
	root := resolve_type_root(tp, ty)
	idx := u32(root)
	k := tp.kinds.items[idx]
	assert(k == .Var || k == .Gen || k == .Rigid || k == .Int_Lit_Poly)
	cur := tp.a.items[idx] if k == .Var || k == .Int_Lit_Poly else tp.b.items[idx]
	for cur != 0 {
		node := tp.var_abils.items[cur]
		if node.abil_def == abil {
			return true
		}
		cur = node.next
	}
	head := tp.a.items[idx] if k == .Var || k == .Int_Lit_Poly else tp.b.items[idx]
	new_idx, ok := buf_push(&tp.var_abils, tp.alloc, Var_Abil_Node{abil_def = abil, next = head})
	if !ok {
		return false
	}
	if k == .Var || k == .Int_Lit_Poly {
		tp.a.items[idx] = new_idx
	} else {
		tp.b.items[idx] = new_idx
	}
	return true
}

tp_get_var_abil_head :: proc(tp: ^Type_Pool, ty: base.Type_Id) -> u32 {
	idx := u32(ty)
	k := tp.kinds.items[idx]
	if k == .Var || k == .Int_Lit_Poly {
		return tp.a.items[idx]
	}
	if k == .Gen || k == .Rigid {
		return tp.b.items[idx]
	}
	return 0
}

tp_new_option :: proc(tp: ^Type_Pool, elem: base.Type_Id) -> (base.Type_Id, bool) {
	return tp_push_raw(tp, .Option, {.Val_Kind}, LEVEL_FROZEN, u32(elem), 0)
}

tp_new_list :: proc(tp: ^Type_Pool, elem: base.Type_Id) -> (base.Type_Id, bool) {
	return tp_push_raw(tp, .List, {.Val_Kind}, LEVEL_FROZEN, u32(elem), 0)
}

tp_new_vector :: proc(tp: ^Type_Pool, elem: base.Type_Id) -> (base.Type_Id, bool) {
	return tp_push_raw(tp, .Vector, {.Val_Kind}, LEVEL_FROZEN, u32(elem), 0)
}

tp_new_map :: proc(
	tp: ^Type_Pool,
	key_ty: base.Type_Id,
	val_ty: base.Type_Id,
) -> (base.Type_Id, bool) {
	return tp_push_raw(tp, .Map, {.Val_Kind}, LEVEL_FROZEN, u32(key_ty), u32(val_ty))
}

tp_new_ref :: proc(tp: ^Type_Pool, elem: base.Type_Id) -> (base.Type_Id, bool) {
	return tp_push_raw(tp, .Ref, {.Val_Kind}, LEVEL_FROZEN, u32(elem), 0)
}

tp_new_fiber :: proc(tp: ^Type_Pool, elem: base.Type_Id) -> (base.Type_Id, bool) {
	return tp_push_raw(tp, .Fiber, {.Val_Kind}, LEVEL_FROZEN, u32(elem), 0)
}

tp_new_channel :: proc(tp: ^Type_Pool, elem: base.Type_Id) -> (base.Type_Id, bool) {
	return tp_push_raw(tp, .Channel, {.Val_Kind}, LEVEL_FROZEN, u32(elem), 0)
}

tp_new_semaphore :: proc(tp: ^Type_Pool) -> (base.Type_Id, bool) {
	return tp_push_raw(tp, .Semaphore, {.Val_Kind}, LEVEL_FROZEN, 0, 0)
}

tp_new_tuple :: proc(tp: ^Type_Pool, elems: []base.Type_Id) -> (base.Type_Id, bool) {
	start, ok := buf_push_slice(&tp.type_args, tp.alloc, elems)
	if !ok {
		return base.INVALID_TYPE, false
	}
	return tp_push_raw(tp, .Tuple, {.Val_Kind}, LEVEL_FROZEN, start, u32(len(elems)))
}

tp_new_record :: proc(
	tp: ^Type_Pool,
	row: base.Row_Id,
	named_def: Type_Def_Id = INVALID_TYPE_DEF,
) -> (base.Type_Id, bool) {
	fl := Type_Flags{.Val_Kind}
	if named_def != INVALID_TYPE_DEF {
		fl += {.Is_Named_Record}
	}
	return tp_push_raw(tp, .Record, fl, LEVEL_FROZEN, u32(row), u32(named_def))
}

tp_new_nominal :: proc(
	tp: ^Type_Pool,
	kind: Type_Kind,
	def_id: Type_Def_Id,
	args: []base.Type_Id,
) -> (base.Type_Id, bool) {
	assert(kind == .Variant || kind == .Distinct || kind == .Opaque_Extern || kind == .App)
	if len(args) == 0 {
		return tp_push_raw(tp, kind, {.Val_Kind}, LEVEL_FROZEN, u32(def_id), 0)
	}
	start, ok := buf_push_slice(&tp.type_args, tp.alloc, args)
	if !ok {
		return base.INVALID_TYPE, false
	}
	packed := (start << 8) | u32(len(args) & 0xFF)
	return tp_push_raw(tp, kind, {.Val_Kind}, LEVEL_FROZEN, u32(def_id), packed)
}

get_nominal_args :: proc(tp: ^Type_Pool, ty: base.Type_Id) -> []base.Type_Id {
	packed := tp.b.items[u32(ty)]
	cnt := packed & 0xFF
	if cnt == 0 {
		return nil
	}
	start := packed >> 8
	return tp.type_args.items[start:start + cnt]
}

tp_new_fn :: proc(
	tp: ^Type_Pool,
	params: []base.Type_Id,
	ret_type: base.Type_Id,
	effect_row: base.Row_Id = ROW_EMPTY_EFF,
	error_row: base.Row_Id = ROW_EMPTY_ERR,
	escape_mode: core_ir.Escape_Mode = .Second_Class,
	region_id: Region_Id = Region_Id(0),
) -> (base.Type_Id, bool) {
	p_start, p_ok := buf_push_slice(&tp.type_args, tp.alloc, params)
	if !p_ok || len(params) > int(max(u16)) {
		return base.INVALID_TYPE, false
	}
	desc := Fn_Type_Desc{
		params_start = p_start,
		param_count  = u16(len(params)),
		escape_mode  = escape_mode,
		ret_type     = ret_type,
		effect_row   = effect_row,
		error_row    = error_row,
		region_id    = region_id,
	}
	d_idx, d_ok := buf_push(&tp.fn_descs, tp.alloc, desc)
	if !d_ok {
		return base.INVALID_TYPE, false
	}
	return tp_push_raw(tp, .Fn, {}, LEVEL_FROZEN, d_idx, 0)
}

tp_new_handler :: proc(
	tp: ^Type_Pool,
	eff_def: Eff_Def_Id,
	args: []base.Type_Id = nil,
) -> (base.Type_Id, bool) {
	if len(args) == 0 {
		return tp_push_raw(tp, .Handler, {.Val_Kind}, LEVEL_FROZEN, u32(eff_def), 0)
	}
	start, ok := buf_push_slice(&tp.type_args, tp.alloc, args)
	if !ok {
		return base.INVALID_TYPE, false
	}
	packed := (start << 8) | u32(len(args) & 0xFF)
	return tp_push_raw(tp, .Handler, {.Val_Kind}, LEVEL_FROZEN, u32(eff_def), packed)
}

get_handler_args :: proc(tp: ^Type_Pool, ty: base.Type_Id) -> []base.Type_Id {
	return get_nominal_args(tp, ty)
}

tp_new_fail_set :: proc(
	tp: ^Type_Pool,
	err_ty: base.Type_Id,
	ctor_set: Ctor_Set_Id,
) -> (base.Type_Id, bool) {
	return tp_push_raw(tp, .Fail_Set, {}, LEVEL_FROZEN, u32(err_ty), u32(ctor_set))
}

tp_new_error_union :: proc(tp: ^Type_Pool, err_row: base.Row_Id) -> (base.Type_Id, bool) {
	return tp_push_raw(tp, .Error_Union, {.Val_Kind}, LEVEL_FROZEN, u32(err_row), 0)
}

tp_new_row_var :: proc(
	tp: ^Type_Pool,
	domain: Row_Domain,
	level: u16,
	tail_lin: Lin_Id = LIN_OPEN,
) -> (base.Row_Id, bool) {
	idx, ok := buf_push(&tp.row_descs, tp.alloc, Row_Desc{
		kind     = .Var,
		domain   = domain,
		level    = level,
		tail_lin = tail_lin,
	})
	return base.Row_Id(idx), ok
}

tp_new_row_gen :: proc(
	tp: ^Type_Pool,
	domain: Row_Domain,
	gen_idx: u32,
	tail_lin: Lin_Id = LIN_OPEN,
) -> (base.Row_Id, bool) {
	idx, ok := buf_push(&tp.row_descs, tp.alloc, Row_Desc{
		entries_start = gen_idx,
		kind          = .Gen,
		domain        = domain,
		level         = LEVEL_FROZEN,
		tail_lin      = tail_lin,
	})
	return base.Row_Id(idx), ok
}

tp_new_row_rigid :: proc(
	tp: ^Type_Pool,
	domain: Row_Domain,
	sym: base.Str_Id,
	level: u16,
	tail_lin: Lin_Id = LIN_OPEN,
) -> (base.Row_Id, bool) {
	idx, ok := buf_push(&tp.row_descs, tp.alloc, Row_Desc{
		entries_start = u32(sym),
		kind          = .Rigid,
		domain        = domain,
		level         = level,
		tail_lin      = tail_lin,
	})
	return base.Row_Id(idx), ok
}

sort_row_entries :: proc(interner: ^base.String_Interner, entries: []Row_Entry) {
	for i := 1; i < len(entries); i += 1 {
		key := entries[i]
		j := i - 1
		for j >= 0 {
			cmp := compare_label_syms(
				interner, entries[j].label_sym, entries[j].sort_prefix,
				key.label_sym, key.sort_prefix,
			)
			if cmp < 0 || (cmp == 0 && entries[j].occ_index <= key.occ_index) {
				break
			}
			entries[j + 1] = entries[j]
			j -= 1
		}
		entries[j + 1] = key
	}
}

tp_new_row :: proc(
	tp: ^Type_Pool,
	domain: Row_Domain,
	entries: []Row_Entry,
	tail: base.Row_Id,
	level: u16 = LEVEL_FROZEN,
) -> (base.Row_Id, bool) {
	if len(entries) > int(MAX_ROW_LEN) {
		return base.INVALID_ROW, false
	}
	if len(entries) == 0 && tail == base.INVALID_ROW {
		switch domain {
		case .Record:
			return ROW_EMPTY_REC, true
		case .Effect:
			return ROW_EMPTY_EFF, true
		case .Error:
			return ROW_EMPTY_ERR, true
		}
	}
	if len(entries) == 0 && tail != base.INVALID_ROW {
		return tail, true
	}
	start, ok := buf_push_slice(&tp.row_entries, tp.alloc, entries)
	if !ok {
		return base.INVALID_ROW, false
	}
	sort_row_entries(tp.interner, tp.row_entries.items[start:start + u32(len(entries))])
	r_kind: Row_Kind = .Closed if tail == base.INVALID_ROW else .Open
	idx, r_ok := buf_push(&tp.row_descs, tp.alloc, Row_Desc{
		entries_start = start,
		tail          = tail,
		entry_len     = u16(len(entries)),
		level         = level,
		kind          = r_kind,
		domain        = domain,
	})
	return base.Row_Id(idx), r_ok
}

tp_new_ctor_set_const :: proc(tp: ^Type_Pool, mask: u64) -> (Ctor_Set_Id, bool) {
	idx, ok := buf_push(&tp.ctor_sets, tp.alloc, Ctor_Set_Desc{
		lower      = mask,
		upper      = mask,
		edge_head  = NO_EDGE,
		rev_head   = NO_EDGE,
		level      = LEVEL_FROZEN,
		word_count = 1,
		kind       = .Const,
	})
	return Ctor_Set_Id(idx), ok
}

tp_new_ctor_set_var :: proc(tp: ^Type_Pool, level: u16, full_mask: u64) -> (Ctor_Set_Id, bool) {
	idx, ok := buf_push(&tp.ctor_sets, tp.alloc, Ctor_Set_Desc{
		lower      = 0,
		upper      = full_mask,
		edge_head  = NO_EDGE,
		rev_head   = NO_EDGE,
		level      = level,
		word_count = 1,
		kind       = .Var,
	})
	return Ctor_Set_Id(idx), ok
}

tp_new_lin_var :: proc(tp: ^Type_Pool, level: u16) -> (Lin_Id, bool) {
	idx, ok := buf_push(&tp.lins, tp.alloc, Lin_Desc{kind = .Var, level = level})
	return Lin_Id(idx), ok
}

get_row_entries :: proc(tp: ^Type_Pool, row: base.Row_Id) -> []Row_Entry {
	rd := tp.row_descs.items[u32(row)]
	if rd.entry_len == 0 {
		return nil
	}
	return tp.row_entries.items[rd.entries_start:rd.entries_start + u32(rd.entry_len)]
}

get_fn_desc :: proc(tp: ^Type_Pool, ty: base.Type_Id) -> Fn_Type_Desc {
	assert(tp.kinds.items[u32(ty)] == .Fn)
	return tp.fn_descs.items[tp.a.items[u32(ty)]]
}

get_fn_params :: proc(tp: ^Type_Pool, desc: Fn_Type_Desc) -> []base.Type_Id {
	if desc.param_count == 0 {
		return nil
	}
	return tp.type_args.items[desc.params_start:desc.params_start + u32(desc.param_count)]
}

get_tuple_elems :: proc(tp: ^Type_Pool, ty: base.Type_Id) -> []base.Type_Id {
	assert(tp.kinds.items[u32(ty)] == .Tuple)
	start := tp.a.items[u32(ty)]
	cnt := tp.b.items[u32(ty)]
	if cnt == 0 {
		return nil
	}
	return tp.type_args.items[start:start + cnt]
}

make_row_entry :: proc(
	interner: ^base.String_Interner,
	label: base.Str_Id,
	payload: base.Type_Id,
	occ: u16 = 0,
	lin: Lin_Id = LIN_OPEN,
	flags: Row_Entry_Flags = {},
) -> Row_Entry {
	prefix := compute_sort_prefix(base.get_interned_string(interner, label))
	return Row_Entry{
		label_sym   = label,
		payload     = payload,
		sort_prefix = prefix,
		lin         = lin,
		occ_index   = occ,
		flags       = flags,
	}
}
