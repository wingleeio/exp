package base

import "core:mem"
import "core:unicode/utf8"

Severity :: enum u8 {
	Error,
	Warning,
	Note,
}

Diag_Code :: enum u16 {
	E0001_Invalid_Character,
	E0002_Unterminated_String,
	E0003_Unterminated_Raw_String,
	E0004_Invalid_Escape_Sequence,
	E0005_Invalid_Unicode_Escape,
	E0006_Invalid_Number_Literal,
	E0007_Integer_Literal_Overflow,
	E0008_Invalid_Float_Literal,
	E0009_Invalid_Format_Spec,
	E0010_Invalid_Utf8_Sequence,
	E0011_Unexpected_Token,
	E0012_Expected_Expression,
	E0013_Expected_Pattern,
	E0014_Expected_Type,
	E0015_Expected_Identifier,
	E0016_Expected_End_Keyword,
	E0017_Expected_Closing_Delimiter,
	E0018_Invalid_Assignment_Target,
	E0019_Invalid_Attribute,
	E0020_Invalid_Import_Declaration,
	E0021_Invalid_Top_Level_Item,
	E0022_Missing_Handler_Target,
	E0023_Max_Source_Size_Exceeded,
	E0024_Max_Tokens_Exceeded,
	E0025_Max_Ast_Nodes_Exceeded,
	E0026_Max_Nesting_Depth_Exceeded,
	E0027_Max_Unification_Steps_Exceeded,
	E0028_Max_Capacity_Exceeded,
	E0029_Unresolved_Name,
	E0030_Unresolved_Type,
	E0031_Unresolved_Effect,
	E0032_Ambiguous_Constructor,
	E0033_Duplicate_Definition,
	E0034_Variable_Shadowing,
	E0035_Unused_Variable,
	E0036_Reassign_Top_Level_Binding,
	E0037_Refutable_Assignment_Pattern,
	E0038_Type_Mismatch,
	E0039_Occurs_Check_Failed,
	E0040_Arity_Mismatch,
	E0041_Missing_Record_Field,
	E0042_Duplicate_Record_Field,
	E0043_Non_Exhaustive_Match,
	E0044_Or_Pattern_Binder_Mismatch,
	E0045_Constant_Overflow,
	E0046_Unhandled_Effect,
	E0047_Escaped_Scoped_Capability,
	E0048_Closure_Assigns_Outer_Local,
	E0049_Multi_Shot_Affine_Violation,
	E0050_Affine_Value_Used_Twice,
	E0051_Handler_Dependency_Cycle,
	E0052_Return_In_Lambda_Or_Block,
	E0053_Break_Or_Continue_Outside_Loop,
	E0054_Async_In_Defer,
	E0055_Invalid_Extern_Declaration,
	E0056_Ability_Orphan_Instance,
	E0057_Ability_Overlapping_Instance,
	E0058_Missing_Ability_Instance,
	E0059_Tail_Call_Proof_Failed,
	E0060_Inline_Blocks_Proof_Failed,
	E0070_Macro_Called_As_Value,
	E0071_Macro_Fuel_Exceeded,
	E0072_Macro_Expansion_Depth_Exceeded,
	E0073_Macro_Expansion_Limit_Exceeded,
	E0074_Macro_Output_Too_Large,
	E0075_Macro_Semantic_Cycle,
	E0076_Macro_Capability_Denied,
	E0077_Macro_Trap,
	E0078_Macro_Diagnostic,
	E0079_Macro_Invalid_Target,
	E0080_Macro_Artifact_Integrity,
	W0001_Unused_Handler,
	W0002_Unused_Import,
	W0003_Unreachable_Pattern_Arm,
	W0004_Unreachable_Code,
	W0005_Redundant_Type_Annotation,
	W0006_Unused_Function,
	W0007_Unused_Type,
	W0008_Unused_Effect_Handler_Clause,
	W0009_Deprecated_Construct,
	W0010_Foreign_Idiom_Rewrite,
	W0011_Macro_Warning,
}

@(rodata)
DIAG_CODE_STRINGS := [Diag_Code]string{
	.E0001_Invalid_Character              = "E0001",
	.E0002_Unterminated_String            = "E0002",
	.E0003_Unterminated_Raw_String        = "E0003",
	.E0004_Invalid_Escape_Sequence        = "E0004",
	.E0005_Invalid_Unicode_Escape         = "E0005",
	.E0006_Invalid_Number_Literal         = "E0006",
	.E0007_Integer_Literal_Overflow       = "E0007",
	.E0008_Invalid_Float_Literal          = "E0008",
	.E0009_Invalid_Format_Spec            = "E0009",
	.E0010_Invalid_Utf8_Sequence          = "E0010",
	.E0011_Unexpected_Token               = "E0011",
	.E0012_Expected_Expression            = "E0012",
	.E0013_Expected_Pattern               = "E0013",
	.E0014_Expected_Type                  = "E0014",
	.E0015_Expected_Identifier            = "E0015",
	.E0016_Expected_End_Keyword           = "E0016",
	.E0017_Expected_Closing_Delimiter     = "E0017",
	.E0018_Invalid_Assignment_Target      = "E0018",
	.E0019_Invalid_Attribute              = "E0019",
	.E0020_Invalid_Import_Declaration     = "E0020",
	.E0021_Invalid_Top_Level_Item         = "E0021",
	.E0022_Missing_Handler_Target         = "E0022",
	.E0023_Max_Source_Size_Exceeded       = "E0023",
	.E0024_Max_Tokens_Exceeded            = "E0024",
	.E0025_Max_Ast_Nodes_Exceeded         = "E0025",
	.E0026_Max_Nesting_Depth_Exceeded     = "E0026",
	.E0027_Max_Unification_Steps_Exceeded = "E0027",
	.E0028_Max_Capacity_Exceeded          = "E0028",
	.E0029_Unresolved_Name                = "E0029",
	.E0030_Unresolved_Type                = "E0030",
	.E0031_Unresolved_Effect              = "E0031",
	.E0032_Ambiguous_Constructor          = "E0032",
	.E0033_Duplicate_Definition           = "E0033",
	.E0034_Variable_Shadowing             = "E0034",
	.E0035_Unused_Variable                = "E0035",
	.E0036_Reassign_Top_Level_Binding     = "E0036",
	.E0037_Refutable_Assignment_Pattern   = "E0037",
	.E0038_Type_Mismatch                  = "E0038",
	.E0039_Occurs_Check_Failed            = "E0039",
	.E0040_Arity_Mismatch                 = "E0040",
	.E0041_Missing_Record_Field           = "E0041",
	.E0042_Duplicate_Record_Field         = "E0042",
	.E0043_Non_Exhaustive_Match           = "E0043",
	.E0044_Or_Pattern_Binder_Mismatch     = "E0044",
	.E0045_Constant_Overflow              = "E0045",
	.E0046_Unhandled_Effect               = "E0046",
	.E0047_Escaped_Scoped_Capability      = "E0047",
	.E0048_Closure_Assigns_Outer_Local    = "E0048",
	.E0049_Multi_Shot_Affine_Violation    = "E0049",
	.E0050_Affine_Value_Used_Twice        = "E0050",
	.E0051_Handler_Dependency_Cycle       = "E0051",
	.E0052_Return_In_Lambda_Or_Block      = "E0052",
	.E0053_Break_Or_Continue_Outside_Loop = "E0053",
	.E0054_Async_In_Defer                 = "E0054",
	.E0055_Invalid_Extern_Declaration     = "E0055",
	.E0056_Ability_Orphan_Instance        = "E0056",
	.E0057_Ability_Overlapping_Instance   = "E0057",
	.E0058_Missing_Ability_Instance       = "E0058",
	.E0059_Tail_Call_Proof_Failed         = "E0059",
	.E0060_Inline_Blocks_Proof_Failed     = "E0060",
	.E0070_Macro_Called_As_Value          = "E0070",
	.E0071_Macro_Fuel_Exceeded            = "E0071",
	.E0072_Macro_Expansion_Depth_Exceeded = "E0072",
	.E0073_Macro_Expansion_Limit_Exceeded = "E0073",
	.E0074_Macro_Output_Too_Large         = "E0074",
	.E0075_Macro_Semantic_Cycle           = "E0075",
	.E0076_Macro_Capability_Denied        = "E0076",
	.E0077_Macro_Trap                     = "E0077",
	.E0078_Macro_Diagnostic               = "E0078",
	.E0079_Macro_Invalid_Target           = "E0079",
	.E0080_Macro_Artifact_Integrity       = "E0080",
	.W0001_Unused_Handler                 = "W0001",
	.W0002_Unused_Import                  = "W0002",
	.W0003_Unreachable_Pattern_Arm        = "W0003",
	.W0004_Unreachable_Code               = "W0004",
	.W0005_Redundant_Type_Annotation      = "W0005",
	.W0006_Unused_Function                = "W0006",
	.W0007_Unused_Type                    = "W0007",
	.W0008_Unused_Effect_Handler_Clause   = "W0008",
	.W0009_Deprecated_Construct           = "W0009",
	.W0010_Foreign_Idiom_Rewrite          = "W0010",
	.W0011_Macro_Warning                  = "W0011",
}

Text_Edit :: struct {
	span:        Byte_Span,
	replacement: string,
}

Diagnostic :: struct {
	code:       Diag_Code,
	severity:   Severity,
	span:       Byte_Span,
	message:    string,
	macro_code: string,
	edits:      []Text_Edit,
}

Diag_List :: struct {
	allocator:   mem.Allocator,
	items:       []Diagnostic,
	count:       u32,
	max_count:   u32,
	error_count: u32,
	truncated:   bool,
}

get_diag_code_string :: proc(code: Diag_Code) -> string {
	switch code {
	case .E0001_Invalid_Character, .E0002_Unterminated_String, .E0003_Unterminated_Raw_String,
		.E0004_Invalid_Escape_Sequence, .E0005_Invalid_Unicode_Escape,
		.E0006_Invalid_Number_Literal, .E0007_Integer_Literal_Overflow,
		.E0008_Invalid_Float_Literal, .E0009_Invalid_Format_Spec, .E0010_Invalid_Utf8_Sequence,
		.E0011_Unexpected_Token, .E0012_Expected_Expression, .E0013_Expected_Pattern,
		.E0014_Expected_Type, .E0015_Expected_Identifier, .E0016_Expected_End_Keyword,
		.E0017_Expected_Closing_Delimiter, .E0018_Invalid_Assignment_Target,
		.E0019_Invalid_Attribute, .E0020_Invalid_Import_Declaration,
		.E0021_Invalid_Top_Level_Item, .E0022_Missing_Handler_Target,
		.E0023_Max_Source_Size_Exceeded, .E0024_Max_Tokens_Exceeded,
		.E0025_Max_Ast_Nodes_Exceeded, .E0026_Max_Nesting_Depth_Exceeded,
		.E0027_Max_Unification_Steps_Exceeded, .E0028_Max_Capacity_Exceeded,
		.E0029_Unresolved_Name, .E0030_Unresolved_Type, .E0031_Unresolved_Effect,
		.E0032_Ambiguous_Constructor, .E0033_Duplicate_Definition, .E0034_Variable_Shadowing,
		.E0035_Unused_Variable, .E0036_Reassign_Top_Level_Binding,
		.E0037_Refutable_Assignment_Pattern, .E0038_Type_Mismatch, .E0039_Occurs_Check_Failed,
		.E0040_Arity_Mismatch, .E0041_Missing_Record_Field, .E0042_Duplicate_Record_Field,
		.E0043_Non_Exhaustive_Match, .E0044_Or_Pattern_Binder_Mismatch,
		.E0045_Constant_Overflow, .E0046_Unhandled_Effect, .E0047_Escaped_Scoped_Capability,
		.E0048_Closure_Assigns_Outer_Local, .E0049_Multi_Shot_Affine_Violation,
		.E0050_Affine_Value_Used_Twice, .E0051_Handler_Dependency_Cycle,
		.E0052_Return_In_Lambda_Or_Block, .E0053_Break_Or_Continue_Outside_Loop,
		.E0054_Async_In_Defer, .E0055_Invalid_Extern_Declaration,
		.E0056_Ability_Orphan_Instance, .E0057_Ability_Overlapping_Instance,
		.E0058_Missing_Ability_Instance, .E0059_Tail_Call_Proof_Failed,
		.E0060_Inline_Blocks_Proof_Failed, .E0070_Macro_Called_As_Value,
		.E0071_Macro_Fuel_Exceeded, .E0072_Macro_Expansion_Depth_Exceeded,
		.E0073_Macro_Expansion_Limit_Exceeded, .E0074_Macro_Output_Too_Large,
		.E0075_Macro_Semantic_Cycle, .E0076_Macro_Capability_Denied, .E0077_Macro_Trap,
		.E0078_Macro_Diagnostic, .E0079_Macro_Invalid_Target, .E0080_Macro_Artifact_Integrity:
		code_str := DIAG_CODE_STRINGS[code]
		assert(len(code_str) == 5)
		return code_str
	case .W0001_Unused_Handler, .W0002_Unused_Import, .W0003_Unreachable_Pattern_Arm,
		.W0004_Unreachable_Code, .W0005_Redundant_Type_Annotation, .W0006_Unused_Function,
		.W0007_Unused_Type, .W0008_Unused_Effect_Handler_Clause, .W0009_Deprecated_Construct,
		.W0010_Foreign_Idiom_Rewrite, .W0011_Macro_Warning:
		code_str := DIAG_CODE_STRINGS[code]
		assert(len(code_str) == 5)
		return code_str
	}
	unreachable()
}

get_severity_string :: proc(severity: Severity) -> string {
	switch severity {
	case .Error:
		return "error"
	case .Warning:
		return "warning"
	case .Note:
		return "note"
	}
	unreachable()
}

diag_list_init :: proc(
	list: ^Diag_List,
	allocator: mem.Allocator,
	max_count: u32 = MAX_DIAGNOSTICS,
) {
	assert(list != nil)
	assert(allocator.procedure != nil)
	list^ = Diag_List{
		allocator = allocator,
		max_count = max_count,
	}
}

diag_list_destroy :: proc(list: ^Diag_List) {
	assert(list != nil)
	if len(list.items) > 0 {
		mem.free_with_size(
			raw_data(list.items),
			len(list.items) * size_of(Diagnostic),
			list.allocator,
		)
	}
	list^ = {}
}

diag_list_reset :: proc(list: ^Diag_List) {
	assert(list != nil)
	list.count = 0
	list.error_count = 0
	list.truncated = false
}

get_diagnostics :: proc(list: ^Diag_List) -> []Diagnostic {
	assert(list != nil)
	assert(list.count <= u32(len(list.items)))
	return list.items[:list.count]
}

@(private = "file")
diag_list_grow :: proc(list: ^Diag_List) -> bool {
	if list.count < u32(len(list.items)) {
		return true
	}
	new_cap := max(u32(16), u32(len(list.items)))
	if new_cap > list.max_count {
		new_cap = list.max_count
	}
	if new_cap <= list.count {
		if new_cap > list.max_count / 2 {
			new_cap = list.max_count
		} else {
			new_cap *= 2
		}
	}
	if new_cap <= list.count {
		return false
	}
	new_bytes, mul_ok := checked_mul_u32(new_cap, u32(size_of(Diagnostic)))
	if !mul_ok {
		return false
	}
	raw_buf: []byte
	err: mem.Allocator_Error
	if len(list.items) == 0 {
		raw_buf, err = list.allocator.procedure(
			list.allocator.data,
			.Alloc_Non_Zeroed,
			int(new_bytes),
			align_of(Diagnostic),
			nil,
			0,
		)
	} else {
		raw_buf, err = list.allocator.procedure(
			list.allocator.data,
			.Resize_Non_Zeroed,
			int(new_bytes),
			align_of(Diagnostic),
			raw_data(list.items),
			len(list.items) * size_of(Diagnostic),
		)
	}
	if err != nil {
		return false
	}
	list.items = ([^]Diagnostic)(raw_data(raw_buf))[:new_cap]
	return true
}

push_diag :: proc(list: ^Diag_List, diag: Diagnostic) -> bool {
	assert(list != nil)
	assert(diag.span.start_bytes <= diag.span.end_bytes)
	if list.count >= list.max_count {
		list.truncated = true
		if diag.severity == .Error {
			list.error_count += 1
		}
		return false
	}
	if !diag_list_grow(list) {
		list.truncated = true
		if diag.severity == .Error {
			list.error_count += 1
		}
		return false
	}
	list.items[list.count] = diag
	list.count += 1
	if diag.severity == .Error {
		list.error_count += 1
	}
	return true
}

has_errors :: proc(list: ^Diag_List) -> bool {
	assert(list != nil)
	return list.error_count > 0
}

compute_line_col_utf16 :: proc(source: string, offset_bytes: u32) -> (u32, u32, u32) {
	source_len_bytes, ok := int_to_u32(len(source))
	target_bytes := min(offset_bytes, source_len_bytes) if ok else offset_bytes
	line: u32 = 1
	byte_col: u32 = 1
	utf16_col: u32 = 1
	pos: u32 = 0
	for pos < target_bytes {
		ch := source[pos]
		if ch == '\n' {
			line += 1
			byte_col = 1
			utf16_col = 1
			pos += 1
			continue
		}
		if ch < 0x80 {
			byte_col += 1
			utf16_col += 1
			pos += 1
			continue
		}
		r, width := utf8.decode_rune_in_string(source[pos:])
		step := u32(width) if width > 0 else u32(1)
		if pos + step > target_bytes {
			byte_col += target_bytes - pos
			break
		}
		pos += step
		byte_col += step
		if r > 0xffff {
			utf16_col += 2
		} else {
			utf16_col += 1
		}
	}
	return line, byte_col, utf16_col
}

@(private = "file")
format_span_json :: proc(builder: ^Byte_Builder, span: Byte_Span, source: string) -> bool {
	start_line, start_col, start_utf16 := compute_line_col_utf16(source, span.start_bytes)
	end_line, end_col, end_utf16 := compute_line_col_utf16(source, span.end_bytes)
	ok := push_string(builder, "{\"start_bytes\":")
	ok = ok && push_u64(builder, u64(span.start_bytes))
	ok = ok && push_string(builder, ",\"end_bytes\":")
	ok = ok && push_u64(builder, u64(span.end_bytes))
	ok = ok && push_string(builder, ",\"start_line\":")
	ok = ok && push_u64(builder, u64(start_line))
	ok = ok && push_string(builder, ",\"start_col\":")
	ok = ok && push_u64(builder, u64(start_col))
	ok = ok && push_string(builder, ",\"start_utf16_col\":")
	ok = ok && push_u64(builder, u64(start_utf16))
	ok = ok && push_string(builder, ",\"end_line\":")
	ok = ok && push_u64(builder, u64(end_line))
	ok = ok && push_string(builder, ",\"end_col\":")
	ok = ok && push_u64(builder, u64(end_col))
	ok = ok && push_string(builder, ",\"end_utf16_col\":")
	ok = ok && push_u64(builder, u64(end_utf16))
	ok = ok && push_byte(builder, '}')
	return ok
}

@(private = "file")
format_edits_json :: proc(builder: ^Byte_Builder, edits: []Text_Edit) -> bool {
	if !push_byte(builder, '[') {
		return false
	}
	for edit, idx in edits {
		assert(edit.span.start_bytes <= edit.span.end_bytes)
		if idx > 0 && !push_byte(builder, ',') {
			return false
		}
		ok := push_string(builder, "{\"start_bytes\":")
		ok = ok && push_u64(builder, u64(edit.span.start_bytes))
		ok = ok && push_string(builder, ",\"end_bytes\":")
		ok = ok && push_u64(builder, u64(edit.span.end_bytes))
		ok = ok && push_string(builder, ",\"replacement\":")
		ok = ok && push_json_string(builder, edit.replacement)
		ok = ok && push_byte(builder, '}')
		if !ok {
			return false
		}
	}
	return push_byte(builder, ']')
}

format_diag_json :: proc(
	builder: ^Byte_Builder,
	diag: Diagnostic,
	source: string,
	file_path := "",
) -> bool {
	assert(builder != nil)
	assert(diag.span.start_bytes <= diag.span.end_bytes)
	saved_len_bytes := builder.len_bytes
	ok := push_string(builder, "{\"code\":")
	ok = ok && push_json_string(builder, get_diag_code_string(diag.code))
	ok = ok && push_string(builder, ",\"severity\":")
	ok = ok && push_json_string(builder, get_severity_string(diag.severity))
	ok = ok && push_string(builder, ",\"file\":")
	ok = ok && push_json_string(builder, file_path)
	ok = ok && push_string(builder, ",\"span\":")
	ok = ok && format_span_json(builder, diag.span, source)
	ok = ok && push_string(builder, ",\"message\":")
	ok = ok && push_json_string(builder, diag.message)
	if len(diag.macro_code) > 0 {
		ok = ok && push_string(builder, ",\"macro_code\":")
		ok = ok && push_json_string(builder, diag.macro_code)
	}
	ok = ok && push_string(builder, ",\"edits\":")
	ok = ok && format_edits_json(builder, diag.edits)
	ok = ok && push_byte(builder, '}')
	if !ok {
		builder.len_bytes = saved_len_bytes
		return false
	}
	return true
}
