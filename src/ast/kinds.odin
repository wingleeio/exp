package ast

import "exp:base"

AST_SCHEMA_VERSION    :: u32(1)
FORMAT_PRECISION_NONE :: u16(0xFFFF)
EXTRA_NONE            :: max(u32)

Ast_Kind :: enum u8 {
	Invalid,
	Error,
	Module,
	Import_Decl,
	Attr,
	Macro_Invoke,
	Fn_Decl,
	Type_Decl,
	Effect_Decl,
	Handler_Decl,
	Binding_Decl,
	Field_Decl,
	Ctor_Decl,
	Fn_Sig,
	Type_Alias,
	Type_Distinct,
	Type_Ability,
	Type_Record,
	Type_Struct,
	Type_Variant,
	Type_Opaque,
	Lit_Int,
	Lit_Float,
	Lit_Bool,
	Lit_String,
	Lit_Unit,
	String_Interp,
	Format_Part,
	Ident_Lower,
	Ident_Upper,
	Wildcard,
	Field_Accessor,
	Unary_Op,
	Binary_Op,
	Assign,
	Bind_Pattern,
	Field_Access,
	Index_Access,
	Call,
	Named_Arg,
	Record_Lit,
	Record_Field,
	Record_Spread,
	Tuple_Lit,
	List_Lit,
	Map_Lit,
	Map_Entry,
	Range_Expr,
	Block,
	If_Expr,
	Match_Expr,
	Match_Arm,
	For_Expr,
	While_Expr,
	Loop_Expr,
	Break_Stmt,
	Continue_Stmt,
	Return_Stmt,
	Defer_Stmt,
	Use_Bind,
	Use_Expr,
	Use_Handle,
	Lambda,
	Do_Block,
	Handle_Expr,
	Handler_Clause,
	Value_Clause,
	Path_Expr,
	Typed_Expr,
	Paren_Expr,
	Pat_Wildcard,
	Pat_Ident,
	Pat_Lit_Int,
	Pat_Lit_Float,
	Pat_Lit_Bool,
	Pat_Lit_String,
	Pat_Unit,
	Pat_Ctor,
	Pat_Record,
	Pat_Record_Field,
	Pat_Tuple,
	Pat_List,
	Pat_List_Rest,
	Pat_Or,
	Ty_Named,
	Ty_Var,
	Ty_Fn,
	Ty_Tuple,
	Ty_Unit,
	Ty_Record,
	Ty_Record_Field,
	Ty_Effect_Row,
	Ty_Effect_Entry,
	Ty_Fail_Set,
	Ty_Error_Union,
	Ty_Constraint,
	Param,
	Type_Param,
}

Op_Kind :: enum u8 {
	Or,
	And,
	Not,
	Eq,
	Neq,
	Lt,
	Lte,
	Gt,
	Gte,
	Concat,
	Range_Half,
	Range_Closed,
	Bit_Or,
	Bit_Xor,
	Bit_And,
	Shl,
	Shr,
	Ushr,
	Add,
	Sub,
	Add_Wrap,
	Sub_Wrap,
	Mul,
	Div,
	Mod,
	Mul_Wrap,
	Neg,
	Bit_Not,
}

Node_Flag :: enum u8 {
	Exported,
	Out_Of_Line_Pool,
	Has_Else,
	Has_Guard,
	Has_Resume,
	Is_Trailing_Do,
	Is_Inclusive,
	Is_Linear_One,
	Is_Distinct,
	Is_Method,
	Is_Single_Line,
	Is_Negative_Lit,
	Is_Sink,
	Is_Second_Class,
	Is_Radix_Lit,
	In_Str_Arena,
}

Node_Flags :: bit_set[Node_Flag; u16]

// INVARIANT: Is_Sink is only used on .Param; .Field_Decl reuses it to mark 'mut' fields.
FIELD_FLAG_MUT :: Node_Flag.Is_Sink
// INVARIANT: Is_Inclusive is only on .Range_Expr; .Call/.Pat_Ctor reuse it for record calls.
CALL_FLAG_RECORD_CALL :: Node_Flag.Is_Inclusive

Format_Spec :: struct {
	fill:      u8,
	align:     u8,
	sign:      u8,
	kind:      u8,
	width:     u16,
	precision: u16,
}

Trivia_Kind :: enum u8 {
	Line_Comment,
	Doc_Comment,
	Shebang,
	Blank_Line,
}

Trivia_Attach :: enum u8 {
	Leading,
	Trailing,
	Dangling,
}

Trivia_Entry :: struct {
	kind:       Trivia_Kind,
	attach:     Trivia_Attach,
	_pad:       [2]u8,
	owner_node: base.Node_Id,
	span:       base.Byte_Span,
}

Extra_Range :: struct {
	start: u32,
	end:   u32,
}

Hygiene_Kind :: enum u8 {
	Root,
	Def_Site,
	Call_Site,
}

Member_Attr_Entry :: struct {
	owner_node: base.Node_Id,
	attr_node:  base.Node_Id,
}

Node_Provenance :: struct {
	node_id:      base.Node_Id,
	expansion_id: base.Expansion_Id,
	syntax_ctx:   base.Syntax_Ctx_Id,
	mapped_span:  base.Byte_Span,
}

Syntax_Ctx_Entry :: struct {
	parent:       base.Syntax_Ctx_Id,
	expansion_id: base.Expansion_Id,
	def_module:   base.Module_Id,
	kind:         Hygiene_Kind,
	_pad:         [3]u8,
}

Parse_Cache_Key :: struct {
	module_id:        base.Module_Id,
	source_hash:      [16]u8,
	source_len_bytes: u32,
	capture_trivia:   bool,
	compiler_abi:     u32,
}

#assert(size_of(Ast_Kind) == 1)
#assert(size_of(Op_Kind) == 1)
#assert(size_of(Node_Flags) == 2)
#assert(size_of(Format_Spec) == 8)
#assert(size_of(Trivia_Entry) == 16)
#assert(size_of(Extra_Range) == 8)

@(rodata)
AST_KIND_NAMES := [Ast_Kind]string{
	.Invalid          = "Invalid",
	.Error            = "Error",
	.Module           = "Module",
	.Import_Decl      = "Import_Decl",
	.Attr             = "Attr",
	.Macro_Invoke     = "Macro_Invoke",
	.Fn_Decl          = "Fn_Decl",
	.Type_Decl        = "Type_Decl",
	.Effect_Decl      = "Effect_Decl",
	.Handler_Decl     = "Handler_Decl",
	.Binding_Decl     = "Binding_Decl",
	.Field_Decl       = "Field_Decl",
	.Ctor_Decl        = "Ctor_Decl",
	.Fn_Sig           = "Fn_Sig",
	.Type_Alias       = "Type_Alias",
	.Type_Distinct    = "Type_Distinct",
	.Type_Ability     = "Type_Ability",
	.Type_Record      = "Type_Record",
	.Type_Struct      = "Type_Struct",
	.Type_Variant     = "Type_Variant",
	.Type_Opaque      = "Type_Opaque",
	.Lit_Int          = "Lit_Int",
	.Lit_Float        = "Lit_Float",
	.Lit_Bool         = "Lit_Bool",
	.Lit_String       = "Lit_String",
	.Lit_Unit         = "Lit_Unit",
	.String_Interp    = "String_Interp",
	.Format_Part      = "Format_Part",
	.Ident_Lower      = "Ident_Lower",
	.Ident_Upper      = "Ident_Upper",
	.Wildcard         = "Wildcard",
	.Field_Accessor   = "Field_Accessor",
	.Unary_Op         = "Unary_Op",
	.Binary_Op        = "Binary_Op",
	.Assign           = "Assign",
	.Bind_Pattern     = "Bind_Pattern",
	.Field_Access     = "Field_Access",
	.Index_Access     = "Index_Access",
	.Call             = "Call",
	.Named_Arg        = "Named_Arg",
	.Record_Lit       = "Record_Lit",
	.Record_Field     = "Record_Field",
	.Record_Spread    = "Record_Spread",
	.Tuple_Lit        = "Tuple_Lit",
	.List_Lit         = "List_Lit",
	.Map_Lit          = "Map_Lit",
	.Map_Entry        = "Map_Entry",
	.Range_Expr       = "Range_Expr",
	.Block            = "Block",
	.If_Expr          = "If_Expr",
	.Match_Expr       = "Match_Expr",
	.Match_Arm        = "Match_Arm",
	.For_Expr         = "For_Expr",
	.While_Expr       = "While_Expr",
	.Loop_Expr        = "Loop_Expr",
	.Break_Stmt       = "Break_Stmt",
	.Continue_Stmt    = "Continue_Stmt",
	.Return_Stmt      = "Return_Stmt",
	.Defer_Stmt       = "Defer_Stmt",
	.Use_Bind         = "Use_Bind",
	.Use_Expr         = "Use_Expr",
	.Use_Handle       = "Use_Handle",
	.Lambda           = "Lambda",
	.Do_Block         = "Do_Block",
	.Handle_Expr      = "Handle_Expr",
	.Handler_Clause   = "Handler_Clause",
	.Value_Clause     = "Value_Clause",
	.Path_Expr        = "Path_Expr",
	.Typed_Expr       = "Typed_Expr",
	.Paren_Expr       = "Paren_Expr",
	.Pat_Wildcard     = "Pat_Wildcard",
	.Pat_Ident        = "Pat_Ident",
	.Pat_Lit_Int      = "Pat_Lit_Int",
	.Pat_Lit_Float    = "Pat_Lit_Float",
	.Pat_Lit_Bool     = "Pat_Lit_Bool",
	.Pat_Lit_String   = "Pat_Lit_String",
	.Pat_Unit         = "Pat_Unit",
	.Pat_Ctor         = "Pat_Ctor",
	.Pat_Record       = "Pat_Record",
	.Pat_Record_Field = "Pat_Record_Field",
	.Pat_Tuple        = "Pat_Tuple",
	.Pat_List         = "Pat_List",
	.Pat_List_Rest    = "Pat_List_Rest",
	.Pat_Or           = "Pat_Or",
	.Ty_Named         = "Ty_Named",
	.Ty_Var           = "Ty_Var",
	.Ty_Fn            = "Ty_Fn",
	.Ty_Tuple         = "Ty_Tuple",
	.Ty_Unit          = "Ty_Unit",
	.Ty_Record        = "Ty_Record",
	.Ty_Record_Field  = "Ty_Record_Field",
	.Ty_Effect_Row    = "Ty_Effect_Row",
	.Ty_Effect_Entry  = "Ty_Effect_Entry",
	.Ty_Fail_Set      = "Ty_Fail_Set",
	.Ty_Error_Union   = "Ty_Error_Union",
	.Ty_Constraint    = "Ty_Constraint",
	.Param            = "Param",
	.Type_Param       = "Type_Param",
}

@(rodata)
OP_KIND_SYMBOLS := [Op_Kind]string{
	.Or           = "or",
	.And          = "and",
	.Not          = "not",
	.Eq           = "==",
	.Neq          = "!=",
	.Lt           = "<",
	.Lte          = "<=",
	.Gt           = ">",
	.Gte          = ">=",
	.Concat       = "++",
	.Range_Half   = "..",
	.Range_Closed = "..=",
	.Bit_Or       = "|",
	.Bit_Xor      = "^",
	.Bit_And      = "&",
	.Shl          = "<<",
	.Shr          = ">>",
	.Ushr         = ">>>",
	.Add          = "+",
	.Sub          = "-",
	.Add_Wrap     = "+%",
	.Sub_Wrap     = "-%",
	.Mul          = "*",
	.Div          = "/",
	.Mod          = "%",
	.Mul_Wrap     = "*%",
	.Neg          = "-",
	.Bit_Not      = "~",
}

ast_kind_name :: proc(kind: Ast_Kind) -> string {
	switch kind {
	case .Invalid, .Error, .Module, .Import_Decl, .Attr, .Macro_Invoke, .Fn_Decl, .Type_Decl,
		.Effect_Decl, .Handler_Decl, .Binding_Decl, .Field_Decl, .Ctor_Decl, .Fn_Sig, .Type_Alias,
		.Type_Distinct, .Type_Ability, .Type_Record, .Type_Struct, .Type_Variant, .Type_Opaque:
		return AST_KIND_NAMES[kind]
	case .Lit_Int, .Lit_Float, .Lit_Bool, .Lit_String, .Lit_Unit, .String_Interp, .Format_Part,
		.Ident_Lower, .Ident_Upper, .Wildcard, .Field_Accessor, .Unary_Op, .Binary_Op, .Assign,
		.Bind_Pattern, .Field_Access, .Index_Access, .Call, .Named_Arg, .Record_Lit,
		.Record_Field, .Record_Spread, .Tuple_Lit, .List_Lit, .Map_Lit, .Map_Entry, .Range_Expr,
		.Block, .If_Expr, .Match_Expr, .Match_Arm, .For_Expr, .While_Expr, .Loop_Expr,
		.Break_Stmt, .Continue_Stmt, .Return_Stmt, .Defer_Stmt, .Use_Bind, .Use_Expr, .Use_Handle,
		.Lambda, .Do_Block, .Handle_Expr, .Handler_Clause, .Value_Clause, .Path_Expr, .Typed_Expr,
		.Paren_Expr:
		return AST_KIND_NAMES[kind]
	case .Pat_Wildcard, .Pat_Ident, .Pat_Lit_Int, .Pat_Lit_Float, .Pat_Lit_Bool, .Pat_Lit_String,
		.Pat_Unit, .Pat_Ctor, .Pat_Record, .Pat_Record_Field, .Pat_Tuple, .Pat_List,
		.Pat_List_Rest, .Pat_Or:
		return AST_KIND_NAMES[kind]
	case .Ty_Named, .Ty_Var, .Ty_Fn, .Ty_Tuple, .Ty_Unit, .Ty_Record, .Ty_Record_Field,
		.Ty_Effect_Row, .Ty_Effect_Entry, .Ty_Fail_Set, .Ty_Error_Union, .Ty_Constraint, .Param,
		.Type_Param:
		return AST_KIND_NAMES[kind]
	}
	unreachable()
}

op_kind_symbol :: proc(op: Op_Kind) -> string {
	switch op {
	case .Or, .And, .Not, .Eq, .Neq, .Lt, .Lte, .Gt, .Gte, .Concat, .Range_Half, .Range_Closed,
		.Bit_Or, .Bit_Xor, .Bit_And, .Shl, .Shr, .Ushr, .Add, .Sub, .Add_Wrap, .Sub_Wrap, .Mul,
		.Div, .Mod, .Mul_Wrap, .Neg, .Bit_Not:
		return OP_KIND_SYMBOLS[op]
	}
	unreachable()
}

op_kind_is_unary :: proc(op: Op_Kind) -> bool {
	switch op {
	case .Not, .Neg, .Bit_Not:
		return true
	case .Or, .And, .Eq, .Neq, .Lt, .Lte, .Gt, .Gte, .Concat, .Range_Half, .Range_Closed,
		.Bit_Or, .Bit_Xor, .Bit_And, .Shl, .Shr, .Ushr, .Add, .Sub, .Add_Wrap, .Sub_Wrap, .Mul,
		.Div, .Mod, .Mul_Wrap:
		return false
	}
	unreachable()
}

op_kind_is_comparison :: proc(op: Op_Kind) -> bool {
	switch op {
	case .Eq, .Neq, .Lt, .Lte, .Gt, .Gte:
		return true
	case .Or, .And, .Not, .Concat, .Range_Half, .Range_Closed, .Bit_Or, .Bit_Xor, .Bit_And, .Shl,
		.Shr, .Ushr, .Add, .Sub, .Add_Wrap, .Sub_Wrap, .Mul, .Div, .Mod, .Mul_Wrap, .Neg,
		.Bit_Not:
		return false
	}
	unreachable()
}

trivia_kind_name :: proc(kind: Trivia_Kind) -> string {
	switch kind {
	case .Line_Comment:
		return "Line_Comment"
	case .Doc_Comment:
		return "Doc_Comment"
	case .Shebang:
		return "Shebang"
	case .Blank_Line:
		return "Blank_Line"
	}
	unreachable()
}

trivia_attach_name :: proc(attach: Trivia_Attach) -> string {
	switch attach {
	case .Leading:
		return "Leading"
	case .Trailing:
		return "Trailing"
	case .Dangling:
		return "Dangling"
	}
	unreachable()
}
