package server

import "core:encoding/json"
import "core:mem"
import "core:os"
import "core:strings"
import "core:unicode/utf8"
import "exp:base"

SERVER_VERSION            :: "0.1.0"
MAX_RPC_FRAME_BYTES       :: u32(16 * 1024 * 1024)
MAX_RPC_HEADER_LINES      :: u32(64)
MAX_RPC_HEADER_LINE_BYTES :: u32(4096)
MAX_OUT_MESSAGES          :: u32(4096)

RPC_ERR_PARSE            :: i64(-32700)
RPC_ERR_INVALID_REQUEST  :: i64(-32600)
RPC_ERR_METHOD_NOT_FOUND :: i64(-32601)
RPC_ERR_INVALID_PARAMS   :: i64(-32602)
RPC_ERR_INTERNAL         :: i64(-32603)

Rpc_Framing :: enum u8 {
	Content_Length,
	Newline,
}

Rpc_Id_Kind :: enum u8 {
	None,
	Int,
	String,
	Null,
}

Rpc_Id :: struct {
	kind:    Rpc_Id_Kind,
	int_val: i64,
	str_val: string,
}

Rpc_Request :: struct {
	id:         Rpc_Id,
	has_id:     bool,
	method:     string,
	params:     json.Value,
	has_params: bool,
}

Rpc_Message_List :: struct {
	allocator: mem.Allocator,
	items:     []string,
	count:     u32,
}

Stdio_Reader :: struct {
	file:  ^os.File,
	buf:   [8192]u8,
	start: int,
	end:   int,
	eof:   bool,
}

@(rodata)
DIAG_EXPLANATIONS := [base.Diag_Code]string{
	.E0001_Invalid_Character              = "Unexpected character encountered while lexing source.",
	.E0002_Unterminated_String            = "String literal is missing its closing double quote.",
	.E0003_Unterminated_Raw_String        = "Raw string literal is missing its closing delimiter.",
	.E0004_Invalid_Escape_Sequence        = "Unrecognized escape sequence inside a string literal.",
	.E0005_Invalid_Unicode_Escape         = "Unicode escape must be a valid hex scalar value.",
	.E0006_Invalid_Number_Literal         = "Numeric literal has malformed digits or suffix.",
	.E0007_Integer_Literal_Overflow       = "Integer literal exceeds signed 64-bit integer range.",
	.E0008_Invalid_Float_Literal          = "Floating-point literal has malformed syntax.",
	.E0009_Invalid_Format_Spec            = "String interpolation format specifier is invalid.",
	.E0010_Invalid_Utf8_Sequence          = "Source file contains an invalid UTF-8 byte sequence.",
	.E0011_Unexpected_Token               = "Parser encountered a token that cannot appear here.",
	.E0012_Expected_Expression            = "An expression was expected at this position.",
	.E0013_Expected_Pattern               = "A match or binding pattern was expected here.",
	.E0014_Expected_Type                  = "A type expression was expected at this position.",
	.E0015_Expected_Identifier            = "An identifier was expected at this position.",
	.E0016_Expected_End_Keyword           = "Block or declaration is missing its closing 'end'.",
	.E0017_Expected_Closing_Delimiter     = "Missing closing delimiter ')', ']', or '}'.",
	.E0018_Invalid_Assignment_Target      = "Left-hand side of assignment is not assignable.",
	.E0019_Invalid_Attribute              = "Attribute syntax or arguments are not valid here.",
	.E0020_Invalid_Import_Declaration     = "Import path is malformed, missing, or cyclic.",
	.E0021_Invalid_Top_Level_Item         = "Declaration or statement is not valid at top level.",
	.E0022_Missing_Handler_Target         = "Handler declaration requires a target effect name.",
	.E0023_Max_Source_Size_Exceeded       = "Input source file exceeds the compiler size budget.",
	.E0024_Max_Tokens_Exceeded            = "Token count exceeds the compiler token budget.",
	.E0025_Max_Ast_Nodes_Exceeded         = "AST node count exceeds the compiler node budget.",
	.E0026_Max_Nesting_Depth_Exceeded     = "Nesting or import depth exceeds the compiler limit.",
	.E0027_Max_Unification_Steps_Exceeded = "Type unification exceeded the step budget.",
	.E0028_Max_Capacity_Exceeded          = "Internal compiler table or memory capacity exceeded.",
	.E0029_Unresolved_Name                = "Referenced variable or function is not in scope.",
	.E0030_Unresolved_Type                = "Referenced type name is not defined in scope.",
	.E0031_Unresolved_Effect              = "Referenced effect name is not defined in scope.",
	.E0032_Ambiguous_Constructor          = "Constructor name matches multiple variant types.",
	.E0033_Duplicate_Definition           = "Identifier is already defined in the same scope.",
	.E0034_Variable_Shadowing             = "Binding illegally shadows an existing local binding.",
	.E0035_Unused_Variable                = "Local variable was declared but never referenced.",
	.E0036_Reassign_Top_Level_Binding     = "Top-level module bindings are immutable.",
	.E0037_Refutable_Assignment_Pattern   = "Let/assignment pattern must be irrefutable.",
	.E0038_Type_Mismatch                  = "Inferred expression type does not match expected type.",
	.E0039_Occurs_Check_Failed            = "Unification would create an infinite recursive type.",
	.E0040_Arity_Mismatch                 = "Call or constructor argument count does not match.",
	.E0041_Missing_Record_Field           = "Record value is missing one or more required fields.",
	.E0042_Duplicate_Record_Field         = "Record type or literal repeats a field name.",
	.E0043_Non_Exhaustive_Match           = "Match expression does not cover all possible cases.",
	.E0044_Or_Pattern_Binder_Mismatch     = "Branches of an or-pattern bind different names/types.",
	.E0045_Constant_Overflow              = "Constant expression overflows signed 64-bit integer.",
	.E0046_Unhandled_Effect               = "Performed effect is not handled or declared on fn.",
	.E0047_Escaped_Scoped_Capability      = "Scoped capability or handler cannot escape its scope.",
	.E0048_Closure_Assigns_Outer_Local    = "First-class closure cannot mutate outer local var.",
	.E0049_Multi_Shot_Affine_Violation    = "Affine resource cannot be used across multi-shot ops.",
	.E0050_Affine_Value_Used_Twice        = "Affine value can be consumed at most once.",
	.E0051_Handler_Dependency_Cycle       = "Effect handler declarations have a dependency cycle.",
	.E0052_Return_In_Lambda_Or_Block      = "'return' cannot be used directly inside this closure.",
	.E0053_Break_Or_Continue_Outside_Loop = "'break' or 'continue' used outside an enclosing loop.",
	.E0054_Async_In_Defer                 = "Async operation is not permitted inside a defer block.",
	.E0055_Invalid_Extern_Declaration     = "Extern declaration attribute or signature is invalid.",
	.E0056_Ability_Orphan_Instance        = "Trait impl must be in the type or trait's module.",
	.E0057_Ability_Overlapping_Instance   = "Conflicting trait implementations for the same type.",
	.E0058_Missing_Ability_Instance       = "Type does not implement the required trait.",
	.E0059_Tail_Call_Proof_Failed         = "Function marked #tail contains a non-tail call.",
	.E0060_Inline_Blocks_Proof_Failed     = "Function marked #inline_blocks captures a block arg.",
	.E0070_Macro_Called_As_Value          = "Macro declaration cannot be called as a runtime value.",
	.E0071_Macro_Fuel_Exceeded            = "Compile-time macro exceeded its instruction fuel limit.",
	.E0072_Macro_Expansion_Depth_Exceeded = "Nested macro expansion exceeded maximum depth limit.",
	.E0073_Macro_Expansion_Limit_Exceeded = "Module exceeded maximum macro expansion count.",
	.E0074_Macro_Output_Too_Large         = "Macro emitted more AST nodes than allowed.",
	.E0075_Macro_Semantic_Cycle           = "Cyclic semantic macro dependency or self-retrigger.",
	.E0076_Macro_Capability_Denied        = "Macro requested host capability not granted in exp.toml.",
	.E0077_Macro_Trap                     = "Compile-time macro trapped during execution.",
	.E0078_Macro_Diagnostic               = "Compile-time macro reported a domain error.",
	.E0079_Macro_Invalid_Target           = "Macro attribute applied to unsupported target kind.",
	.E0080_Macro_Artifact_Integrity       = "Macro artifact missing or SHA-256 lock mismatch.",
	.W0001_Unused_Handler                 = "Handler binding is installed but never invoked.",
	.W0002_Unused_Import                  = "Imported module is not referenced in this file.",
	.W0003_Unreachable_Pattern_Arm        = "Match arm is shadowed by earlier patterns.",
	.W0004_Unreachable_Code               = "Code after diverging expression will never execute.",
	.W0005_Redundant_Type_Annotation      = "Type annotation duplicates an already known type.",
	.W0006_Unused_Function                = "Private function is never called in this module.",
	.W0007_Unused_Type                    = "Private type declaration is never referenced.",
	.W0008_Unused_Effect_Handler_Clause   = "Handler clause does not match any active operation.",
	.W0009_Deprecated_Construct           = "Construct is deprecated and may be removed.",
	.W0010_Foreign_Idiom_Rewrite          = "Foreign language idiom detected; use idiomatic Exp.",
	.W0011_Macro_Warning                  = "Compile-time macro reported a domain warning.",
}

find_diag_code_by_string :: proc(raw: string) -> (base.Diag_Code, bool) {
	if len(raw) != 5 {
		return .E0001_Invalid_Character, false
	}
	upper: [5]u8
	for i := 0; i < 5; i += 1 {
		ch := raw[i]
		if ch >= 'a' && ch <= 'z' {
			upper[i] = ch - 32
		} else {
			upper[i] = ch
		}
	}
	target := string(upper[:])
	for code in base.Diag_Code {
		if base.DIAG_CODE_STRINGS[code] == target {
			return code, true
		}
	}
	return .E0001_Invalid_Character, false
}

get_diag_explanation :: proc(code: base.Diag_Code) -> string {
	return DIAG_EXPLANATIONS[code]
}

@(private = "package")
srv_alloc_zero_slice :: proc(
	alloc: mem.Allocator,
	$T: typeid,
	count: u32,
) -> ([]T, bool) {
	assert(alloc.procedure != nil)
	if count == 0 {
		return nil, true
	}
	bytes, ok := base.checked_mul_u32(count, u32(size_of(T)))
	if !ok {
		return nil, false
	}
	raw, err := alloc.procedure(alloc.data, .Alloc, int(bytes), align_of(T), nil, 0)
	if err != nil {
		return nil, false
	}
	return ([^]T)(raw_data(raw))[:count], true
}

@(private = "package")
srv_free_slice :: proc(alloc: mem.Allocator, s: []$T) {
	if len(s) > 0 && alloc.procedure != nil {
		mem.free_with_size(raw_data(s), len(s) * size_of(T), alloc)
	}
}

@(private = "package")
srv_clone_str :: proc(alloc: mem.Allocator, text: string) -> (string, bool) {
	if len(text) == 0 {
		return "", true
	}
	n, ok_n := base.int_to_u32(len(text))
	if !ok_n {
		return "", false
	}
	buf, ok := srv_alloc_zero_slice(alloc, u8, n)
	if !ok {
		return "", false
	}
	copy(buf, text)
	return string(buf), true
}

@(private = "package")
srv_free_str :: proc(alloc: mem.Allocator, text: string) {
	if len(text) > 0 && alloc.procedure != nil {
		raw := transmute([]u8)text
		mem.free_with_size(raw_data(raw), len(raw), alloc)
	}
}

rpc_message_list_init :: proc(list: ^Rpc_Message_List, alloc: mem.Allocator) {
	assert(list != nil)
	assert(alloc.procedure != nil)
	list^ = Rpc_Message_List{allocator = alloc}
}

rpc_message_list_reset :: proc(list: ^Rpc_Message_List) {
	assert(list != nil)
	for i := u32(0); i < list.count; i += 1 {
		srv_free_str(list.allocator, list.items[i])
	}
	list.count = 0
}

rpc_message_list_destroy :: proc(list: ^Rpc_Message_List) {
	assert(list != nil)
	rpc_message_list_reset(list)
	srv_free_slice(list.allocator, list.items)
	list^ = {}
}

rpc_message_list_slice :: proc(list: ^Rpc_Message_List) -> []string {
	assert(list != nil)
	return list.items[:list.count]
}

rpc_message_list_push_copy :: proc(list: ^Rpc_Message_List, msg: string) -> bool {
	assert(list != nil)
	if list.count >= MAX_OUT_MESSAGES {
		return false
	}
	if list.count >= u32(len(list.items)) {
		new_cap := max(u32(8), u32(len(list.items)) * 2)
		new_cap = min(new_cap, MAX_OUT_MESSAGES)
		fresh, ok := srv_alloc_zero_slice(list.allocator, string, new_cap)
		if !ok {
			return false
		}
		if list.count > 0 {
			copy(fresh[:list.count], list.items[:list.count])
		}
		srv_free_slice(list.allocator, list.items)
		list.items = fresh
	}
	cloned, c_ok := srv_clone_str(list.allocator, msg)
	if !c_ok {
		return false
	}
	list.items[list.count] = cloned
	list.count += 1
	return true
}

stdio_reader_init :: proc(r: ^Stdio_Reader, file: ^os.File) {
	assert(r != nil)
	r^ = Stdio_Reader{file = file}
}

@(private = "file")
stdio_read_byte :: proc(r: ^Stdio_Reader) -> (u8, bool) {
	if r.start < r.end {
		b := r.buf[r.start]
		r.start += 1
		return b, true
	}
	if r.eof || r.file == nil {
		return 0, false
	}
	// INVARIANT: Blocking OS read on stdin guarantees zero wakeups when idle (B13).
	n, err := os.read(r.file, r.buf[:])
	if n <= 0 || (err != nil && n == 0) {
		r.eof = true
		return 0, false
	}
	r.start = 1
	r.end = n
	return r.buf[0], true
}

@(private = "file")
stdio_read_header_line :: proc(
	r: ^Stdio_Reader,
	first_opt: u8,
	has_first: bool,
	buf: []u8,
) -> (string, bool) {
	pos := 0
	if has_first {
		if first_opt == '\n' {
			return "", true
		}
		if pos < len(buf) {
			buf[pos] = first_opt
			pos += 1
		}
	}
	for steps := u32(0); steps < MAX_RPC_HEADER_LINE_BYTES; steps += 1 {
		ch, ok := stdio_read_byte(r)
		if !ok {
			if pos == 0 {
				return "", false
			}
			break
		}
		if ch == '\n' {
			break
		}
		if pos >= len(buf) {
			return "", false
		}
		buf[pos] = ch
		pos += 1
	}
	if pos > 0 && buf[pos - 1] == '\r' {
		pos -= 1
	}
	return string(buf[:pos]), true
}

@(private = "file")
parse_content_length_header :: proc(line: string) -> (u32, bool) {
	colon := -1
	for i := 0; i < len(line); i += 1 {
		if line[i] == ':' {
			colon = i
			break
		}
	}
	if colon != 14 {
		return 0, false
	}
	expected := "content-length"
	for i := 0; i < 14; i += 1 {
		ch := line[i]
		if ch >= 'A' && ch <= 'Z' {
			ch += 32
		}
		if ch != expected[i] {
			return 0, false
		}
	}
	val_str := strings.trim_space(line[colon + 1:])
	if len(val_str) == 0 || len(val_str) > 10 {
		return 0, false
	}
	total: u64 = 0
	for i := 0; i < len(val_str); i += 1 {
		ch := val_str[i]
		if ch < '0' || ch > '9' {
			return 0, false
		}
		total = total * 10 + u64(ch - '0')
		if total > u64(MAX_RPC_FRAME_BYTES) {
			return 0, false
		}
	}
	return u32(total), true
}

@(private = "file")
stdio_read_exact :: proc(r: ^Stdio_Reader, out: ^base.Byte_Builder, count_bytes: u32) -> bool {
	if count_bytes > MAX_RPC_FRAME_BYTES {
		return false
	}
	if !base.pre_size(out, count_bytes) {
		return false
	}
	rem := count_bytes
	for rem > 0 {
		if r.start < r.end {
			avail := u32(r.end - r.start)
			take := min(rem, avail)
			if !base.push_bytes(out, r.buf[r.start : r.start + int(take)]) {
				return false
			}
			r.start += int(take)
			rem -= take
			continue
		}
		if r.eof || r.file == nil {
			return false
		}
		n, _ := os.read(r.file, r.buf[:])
		if n <= 0 {
			r.eof = true
			return false
		}
		r.start = 0
		r.end = n
	}
	return true
}

@(private = "file")
stdio_read_newline_body :: proc(r: ^Stdio_Reader, first: u8, out: ^base.Byte_Builder) -> bool {
	if !base.push_byte(out, first) {
		return false
	}
	for count := u32(1); count < MAX_RPC_FRAME_BYTES; count += 1 {
		ch, ok := stdio_read_byte(r)
		if !ok {
			break
		}
		if ch == '\n' {
			break
		}
		if !base.push_byte(out, ch) {
			return false
		}
	}
	if out.len_bytes > 0 && out.data[out.len_bytes - 1] == '\r' {
		out.len_bytes -= 1
	}
	return out.len_bytes > 0
}

stdio_read_message :: proc(r: ^Stdio_Reader, out: ^base.Byte_Builder) -> (Rpc_Framing, bool) {
	assert(r != nil && out != nil)
	base.reset(out)
	first: u8 = 0
	found := false
	for skip := u32(0); skip < 4096; skip += 1 {
		ch, ok := stdio_read_byte(r)
		if !ok {
			return .Content_Length, false
		}
		if ch == '\r' || ch == '\n' || ch == ' ' || ch == '\t' {
			continue
		}
		first = ch
		found = true
		break
	}
	if !found {
		return .Content_Length, false
	}
	if first == '{' || first == '[' {
		return .Newline, stdio_read_newline_body(r, first, out)
	}
	hdr_buf: [MAX_RPC_HEADER_LINE_BYTES]u8
	content_len: u32 = 0
	has_len := false
	for line_idx := u32(0); line_idx < MAX_RPC_HEADER_LINES; line_idx += 1 {
		line, ok := stdio_read_header_line(r, first, line_idx == 0, hdr_buf[:])
		if !ok {
			return .Content_Length, false
		}
		if len(line) == 0 {
			break
		}
		if clen, is_cl := parse_content_length_header(line); is_cl {
			content_len = clen
			has_len = true
		}
	}
	if !has_len || content_len == 0 || content_len > MAX_RPC_FRAME_BYTES {
		return .Content_Length, false
	}
	return .Content_Length, stdio_read_exact(r, out, content_len)
}

rpc_frame_content_length :: proc(payload: []u8, out: ^base.Byte_Builder) -> bool {
	assert(out != nil)
	ok := base.push_string(out, "Content-Length: ")
	ok = ok && base.push_u64(out, u64(len(payload)))
	ok = ok && base.push_string(out, "\r\n\r\n")
	ok = ok && base.push_bytes(out, payload)
	return ok
}

@(private = "file")
write_all_file :: proc(file: ^os.File, data: []u8) -> bool {
	if file == nil {
		return false
	}
	pos := 0
	for pos < len(data) {
		n, err := os.write(file, data[pos:])
		if err != nil || n <= 0 {
			return false
		}
		pos += n
	}
	return true
}

stdio_write_message :: proc(
	file: ^os.File,
	payload: []u8,
	framing: Rpc_Framing,
	scratch: mem.Allocator,
) -> bool {
	assert(scratch.procedure != nil)
	bb: base.Byte_Builder
	base.builder_init(&bb, scratch)
	defer base.builder_destroy(&bb)
	ok := false
	switch framing {
	case .Content_Length:
		ok = rpc_frame_content_length(payload, &bb)
	case .Newline:
		ok = base.push_bytes(&bb, payload) && base.push_byte(&bb, '\n')
	}
	if !ok {
		return false
	}
	if !write_all_file(file, base.get_bytes(&bb)) {
		return false
	}
	_ = os.flush(file)
	return true
}

@(private = "file")
parse_rpc_id_value :: proc(val: json.Value) -> (Rpc_Id, bool) {
	if val == nil {
		return Rpc_Id{kind = .Null}, true
	}
	switch v in val {
	case json.Null:
		return Rpc_Id{kind = .Null}, true
	case json.Integer:
		return Rpc_Id{kind = .Int, int_val = v}, true
	case json.Float:
		return Rpc_Id{kind = .Int, int_val = i64(v)}, true
	case json.String:
		return Rpc_Id{kind = .String, str_val = v}, true
	case json.Boolean, json.Array, json.Object:
		return {}, false
	}
	return {}, false
}

rpc_parse_request :: proc(
	raw_json: string,
	req_alloc: mem.Allocator,
) -> (Rpc_Request, i64, string) {
	assert(req_alloc.procedure != nil)
	val, err := json.parse_string(raw_json, .JSON, true, req_alloc)
	if err != nil {
		return {}, RPC_ERR_PARSE, "invalid JSON payload"
	}
	obj, is_obj := val.(json.Object)
	if !is_obj {
		return {}, RPC_ERR_INVALID_REQUEST, "JSON-RPC message must be an object"
	}
	req: Rpc_Request
	if id_val, has_id := obj["id"]; has_id {
		parsed_id, id_ok := parse_rpc_id_value(id_val)
		if !id_ok {
			return {}, RPC_ERR_INVALID_REQUEST, "invalid JSON-RPC id"
		}
		req.id = parsed_id
		req.has_id = true
	}
	method_val, has_method := obj["method"]
	if !has_method {
		return req, RPC_ERR_INVALID_REQUEST, "missing JSON-RPC method"
	}
	method_str, is_str := method_val.(json.String)
	if !is_str || len(method_str) == 0 {
		return req, RPC_ERR_INVALID_REQUEST, "JSON-RPC method must be a non-empty string"
	}
	req.method = method_str
	if params_val, has_p := obj["params"]; has_p {
		req.params = params_val
		req.has_params = true
	}
	return req, 0, ""
}

json_obj_str :: proc(obj: json.Object, key: string) -> (string, bool) {
	val, exists := obj[key]
	if !exists {
		return "", false
	}
	s, ok := val.(json.String)
	return s, ok
}

json_obj_int :: proc(obj: json.Object, key: string) -> (i64, bool) {
	val, exists := obj[key]
	if !exists {
		return 0, false
	}
	if iv, ok := val.(json.Integer); ok {
		return iv, true
	}
	if fv, ok := val.(json.Float); ok {
		return i64(fv), true
	}
	return 0, false
}

json_obj_bool :: proc(obj: json.Object, key: string) -> (bool, bool) {
	val, exists := obj[key]
	if !exists {
		return false, false
	}
	b, ok := val.(json.Boolean)
	return b, ok
}

json_obj_obj :: proc(obj: json.Object, key: string) -> (json.Object, bool) {
	val, exists := obj[key]
	if !exists {
		return nil, false
	}
	sub, ok := val.(json.Object)
	return sub, ok
}

json_obj_arr :: proc(obj: json.Object, key: string) -> (json.Array, bool) {
	val, exists := obj[key]
	if !exists {
		return nil, false
	}
	arr, ok := val.(json.Array)
	return arr, ok
}

rpc_push_id :: proc(bb: ^base.Byte_Builder, id: Rpc_Id) -> bool {
	switch id.kind {
	case .Int:
		return base.push_i64(bb, id.int_val)
	case .String:
		return base.push_json_string(bb, id.str_val)
	case .None, .Null:
		return base.push_string(bb, "null")
	}
	unreachable()
}

rpc_write_result :: proc(out: ^base.Byte_Builder, id: Rpc_Id, result_json: string) -> bool {
	ok := base.push_string(out, "{\"jsonrpc\":\"2.0\",\"id\":")
	ok = ok && rpc_push_id(out, id)
	ok = ok && base.push_string(out, ",\"result\":")
	ok = ok && base.push_string(out, result_json)
	return ok && base.push_byte(out, '}')
}

rpc_write_error :: proc(
	out: ^base.Byte_Builder,
	id: Rpc_Id,
	code: i64,
	message: string,
) -> bool {
	ok := base.push_string(out, "{\"jsonrpc\":\"2.0\",\"id\":")
	ok = ok && rpc_push_id(out, id)
	ok = ok && base.push_string(out, ",\"error\":{\"code\":")
	ok = ok && base.push_i64(out, code)
	ok = ok && base.push_string(out, ",\"message\":")
	ok = ok && base.push_json_string(out, message)
	return ok && base.push_string(out, "}}")
}

rpc_write_notification :: proc(
	out: ^base.Byte_Builder,
	method: string,
	params_json: string,
) -> bool {
	ok := base.push_string(out, "{\"jsonrpc\":\"2.0\",\"method\":")
	ok = ok && base.push_json_string(out, method)
	ok = ok && base.push_string(out, ",\"params\":")
	ok = ok && base.push_string(out, params_json)
	return ok && base.push_byte(out, '}')
}

utf16_pos_to_byte_offset :: proc(source: string, line_zero: u32, char_utf16: u32) -> u32 {
	src_len, ok := base.int_to_u32(len(source))
	if !ok || src_len == 0 {
		return 0
	}
	pos: u32 = 0
	cur_line: u32 = 0
	for pos < src_len && cur_line < line_zero {
		if source[pos] == '\n' {
			cur_line += 1
		}
		pos += 1
	}
	if cur_line < line_zero {
		return src_len
	}
	cur_u16: u32 = 0
	for pos < src_len && cur_u16 < char_utf16 {
		ch := source[pos]
		if ch == '\n' || ch == '\r' {
			break
		}
		if ch < 0x80 {
			pos += 1
			cur_u16 += 1
			continue
		}
		r, width := utf8.decode_rune_in_string(source[pos:])
		step := u32(width) if width > 0 else u32(1)
		u16_w := u32(2) if r > 0xffff else u32(1)
		if cur_u16 + u16_w > char_utf16 {
			break
		}
		pos = min(pos + step, src_len)
		cur_u16 += u16_w
	}
	return pos
}

push_lsp_position :: proc(bb: ^base.Byte_Builder, source: string, offset_bytes: u32) -> bool {
	line, _, utf16_col := base.compute_line_col_utf16(source, offset_bytes)
	ok := base.push_string(bb, "{\"line\":")
	ok = ok && base.push_u64(bb, u64(line - 1))
	ok = ok && base.push_string(bb, ",\"character\":")
	ok = ok && base.push_u64(bb, u64(utf16_col - 1))
	return ok && base.push_byte(bb, '}')
}

push_lsp_range :: proc(bb: ^base.Byte_Builder, source: string, span: base.Byte_Span) -> bool {
	ok := base.push_string(bb, "{\"start\":")
	ok = ok && push_lsp_position(bb, source, span.start_bytes)
	ok = ok && base.push_string(bb, ",\"end\":")
	ok = ok && push_lsp_position(bb, source, span.end_bytes)
	return ok && base.push_byte(bb, '}')
}
