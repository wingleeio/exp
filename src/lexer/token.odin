package lexer

import "exp:base"

Token_Kind :: enum u8 {
	Eof,
	Invalid,

	Kw_Fn,
	Kw_Do,
	Kw_End,
	Kw_If,
	Kw_Then,
	Kw_Else,
	Kw_Match,
	Kw_With,
	Kw_Type,
	Kw_Struct,
	Kw_Enum,
	Kw_Trait,
	Kw_Effect,
	Kw_Handler,
	Kw_Handle,
	Kw_Use,
	Kw_For,
	Kw_In,
	Kw_While,
	Kw_Loop,
	Kw_Break,
	Kw_Continue,
	Kw_Return,
	Kw_Defer,
	Kw_Import,
	Kw_Export,

	Kw_True,
	Kw_False,
	Kw_And,
	Kw_Or,
	Kw_Not,

	Ident_Lower,
	Ident_Upper,
	Wildcard,

	Int_Lit,
	Float_Lit,
	String_Lit,
	Raw_String_Lit,
	String_Start,
	String_Mid,
	String_End,
	Fmt_Spec,

	LParen,
	RParen,
	LBracket,
	RBracket,
	LBrace,
	RBrace,
	Comma,
	Colon,
	Dot,
	Dot_Dot,
	Dot_Dot_Eq,
	Dot_Dot_Dot,
	Arrow,
	Fat_Arrow,
	Eq,
	Eq_Eq,
	Bang_Eq,
	Lt,
	Lt_Eq,
	Gt,
	Gt_Eq,
	Bang,
	Hash,
	Plus,
	Minus,
	Star,
	Slash,
	Percent,
	Plus_Percent,
	Minus_Percent,
	Star_Percent,
	Plus_Plus,
	Pipe,
	Caret,
	Amp,
	Tilde,
	Shl,
	Shr,
	Ushr,
	Sup_One,
}

Token_Flag :: enum u8 {
	Leading_Newline,
	Long_Length,
	Has_Escapes,
	Is_Raw,
	Max_I64_Plus_One,
	Is_Bit_Pattern,
	Is_Zero_Arg_Arrow,
}

Token_Flags :: bit_set[Token_Flag; u8]

Stream_Token :: struct {
	kind:        Token_Kind,
	flags:       Token_Flags,
	len_bytes:   u16,
	start_bytes: u32,
	payload:     u64,
}

#assert(size_of(Stream_Token) == 16)

Trivia_Kind :: enum u8 {
	Line_Comment,
	Doc_Comment,
	Shebang,
	Blank_Line,
}

Trivia_Raw :: struct {
	kind: Trivia_Kind,
	span: base.Byte_Span,
}

Fmt_Align :: enum u8 {
	None,
	Left,
	Center,
	Right,
}

Fmt_Sign :: enum u8 {
	None,
	Plus,
	Minus,
	Space,
}

Fmt_Type :: enum u8 {
	None,
	Lower_Hex,
	Upper_Hex,
	Lower_Bin,
	Upper_Bin,
	Lower_Oct,
	Upper_Oct,
	Lower_Exp,
	Upper_Exp,
	Lower_Fixed,
	Upper_Fixed,
	Lower_General,
	Upper_General,
	Debug,
}

Fmt_Flag :: enum u8 {
	Has_Fill,
	Zero_Pad,
	Alternate,
	Has_Width,
	Has_Precision,
}

Fmt_Flags :: bit_set[Fmt_Flag; u8]

MAX_FMT_WIDTH     :: u16(32767)
MAX_FMT_PRECISION :: u16(32767)

Format_Spec :: struct {
	fill:      rune,
	align:     Fmt_Align,
	sign:      Fmt_Sign,
	kind:      Fmt_Type,
	flags:     Fmt_Flags,
	width:     u16,
	precision: u16,
}

@(rodata)
TOKEN_KIND_NAMES := [Token_Kind]string{
	.Eof            = "eof",
	.Invalid        = "invalid",
	.Kw_Fn          = "fn",
	.Kw_Do          = "do",
	.Kw_End         = "end",
	.Kw_If          = "if",
	.Kw_Then        = "then",
	.Kw_Else        = "else",
	.Kw_Match       = "match",
	.Kw_With        = "with",
	.Kw_Type        = "type",
	.Kw_Struct      = "struct",
	.Kw_Enum        = "enum",
	.Kw_Trait       = "trait",
	.Kw_Effect      = "effect",
	.Kw_Handler     = "handler",
	.Kw_Handle      = "handle",
	.Kw_Use         = "use",
	.Kw_For         = "for",
	.Kw_In          = "in",
	.Kw_While       = "while",
	.Kw_Loop        = "loop",
	.Kw_Break       = "break",
	.Kw_Continue    = "continue",
	.Kw_Return      = "return",
	.Kw_Defer       = "defer",
	.Kw_Import      = "import",
	.Kw_Export      = "export",
	.Kw_True        = "true",
	.Kw_False       = "false",
	.Kw_And         = "and",
	.Kw_Or          = "or",
	.Kw_Not         = "not",
	.Ident_Lower    = "ident_lower",
	.Ident_Upper    = "ident_upper",
	.Wildcard       = "_",
	.Int_Lit        = "int_lit",
	.Float_Lit      = "float_lit",
	.String_Lit     = "string_lit",
	.Raw_String_Lit = "raw_string_lit",
	.String_Start   = "string_start",
	.String_Mid     = "string_mid",
	.String_End     = "string_end",
	.Fmt_Spec       = "fmt_spec",
	.LParen         = "(",
	.RParen         = ")",
	.LBracket       = "[",
	.RBracket       = "]",
	.LBrace         = "{",
	.RBrace         = "}",
	.Comma          = ",",
	.Colon          = ":",
	.Dot            = ".",
	.Dot_Dot        = "..",
	.Dot_Dot_Eq     = "..=",
	.Dot_Dot_Dot    = "...",
	.Arrow          = "->",
	.Fat_Arrow      = "=>",
	.Eq             = "=",
	.Eq_Eq          = "==",
	.Bang_Eq        = "!=",
	.Lt             = "<",
	.Lt_Eq          = "<=",
	.Gt             = ">",
	.Gt_Eq          = ">=",
	.Bang           = "!",
	.Hash           = "#",
	.Plus           = "+",
	.Minus          = "-",
	.Star           = "*",
	.Slash          = "/",
	.Percent        = "%",
	.Plus_Percent   = "+%",
	.Minus_Percent  = "-%",
	.Star_Percent   = "*%",
	.Plus_Plus      = "++",
	.Pipe           = "|",
	.Caret          = "^",
	.Amp            = "&",
	.Tilde          = "~",
	.Shl            = "<<",
	.Shr            = ">>",
	.Ushr           = ">>>",
	.Sup_One        = "¹",
}

is_keyword_token :: proc(kind: Token_Kind) -> bool {
	return kind >= .Kw_Fn && kind <= .Kw_Not
}

is_field_name_token :: proc(kind: Token_Kind) -> bool {
	return kind == .Ident_Lower || is_keyword_token(kind)
}

get_token_kind_name :: proc(kind: Token_Kind) -> string {
	switch kind {
	case .Eof, .Invalid:
		return TOKEN_KIND_NAMES[kind]
	case .Kw_Fn, .Kw_Do, .Kw_End, .Kw_If, .Kw_Then, .Kw_Else, .Kw_Match, .Kw_With, .Kw_Type,
		.Kw_Struct, .Kw_Enum, .Kw_Trait, .Kw_Effect, .Kw_Handler, .Kw_Handle, .Kw_Use, .Kw_For,
		.Kw_In, .Kw_While, .Kw_Loop, .Kw_Break, .Kw_Continue, .Kw_Return, .Kw_Defer, .Kw_Import,
		.Kw_Export, .Kw_True, .Kw_False, .Kw_And, .Kw_Or, .Kw_Not:
		return TOKEN_KIND_NAMES[kind]
	case .Ident_Lower, .Ident_Upper, .Wildcard:
		return TOKEN_KIND_NAMES[kind]
	case .Int_Lit, .Float_Lit, .String_Lit, .Raw_String_Lit, .String_Start, .String_Mid,
		.String_End, .Fmt_Spec:
		return TOKEN_KIND_NAMES[kind]
	case .LParen, .RParen, .LBracket, .RBracket, .LBrace, .RBrace, .Comma, .Colon, .Dot,
		.Dot_Dot, .Dot_Dot_Eq, .Dot_Dot_Dot, .Arrow, .Fat_Arrow, .Eq, .Eq_Eq, .Bang_Eq, .Lt,
		.Lt_Eq, .Gt, .Gt_Eq, .Bang, .Hash, .Plus, .Minus, .Star, .Slash, .Percent,
		.Plus_Percent, .Minus_Percent, .Star_Percent, .Plus_Plus, .Pipe, .Caret, .Amp, .Tilde,
		.Shl, .Shr, .Ushr, .Sup_One:
		return TOKEN_KIND_NAMES[kind]
	}
	unreachable()
}

pack_format_spec :: proc(spec: Format_Spec) -> u64 {
	fill_u32 := u32(spec.fill)
	assert(fill_u32 <= 0x10_ffff)
	assert(spec.width <= MAX_FMT_WIDTH)
	assert(spec.precision <= MAX_FMT_PRECISION)
	flags_u8 := transmute(u8)spec.flags
	assert(flags_u8 <= 0x1f)
	bits := u64(fill_u32)
	bits |= u64(spec.align) << 21
	bits |= u64(spec.sign) << 23
	bits |= u64(spec.kind) << 25
	bits |= u64(flags_u8) << 29
	bits |= u64(spec.width) << 34
	bits |= u64(spec.precision) << 49
	return bits
}

unpack_format_spec :: proc(bits: u64) -> Format_Spec {
	fill_u32 := u32(bits & 0x1f_ffff)
	align_u8 := u8((bits >> 21) & 0x3)
	sign_u8 := u8((bits >> 23) & 0x3)
	kind_u8 := u8((bits >> 25) & 0xf)
	flags_u8 := u8((bits >> 29) & 0x1f)
	width := u16((bits >> 34) & 0x7fff)
	precision := u16((bits >> 49) & 0x7fff)
	assert(fill_u32 <= 0x10_ffff)
	assert(kind_u8 <= u8(Fmt_Type.Debug))
	return Format_Spec{
		fill      = rune(fill_u32),
		align     = Fmt_Align(align_u8),
		sign      = Fmt_Sign(sign_u8),
		kind      = Fmt_Type(kind_u8),
		flags     = transmute(Fmt_Flags)flags_u8,
		width     = width,
		precision = precision,
	}
}

get_token_f64 :: proc(tok: Stream_Token) -> f64 {
	assert(tok.kind == .Float_Lit)
	return transmute(f64)tok.payload
}

get_token_str_id :: proc(tok: Stream_Token) -> base.Str_Id {
	assert(
		tok.kind == .Ident_Lower ||
		tok.kind == .Ident_Upper ||
		tok.kind == .Wildcard ||
		is_keyword_token(tok.kind),
	)
	return base.Str_Id(tok.payload)
}
