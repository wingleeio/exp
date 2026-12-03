#+build !wasm32
package macro_host

import "base:runtime"
import "core:os"
import "core:strings"
import "core:testing"
import "exp:ast"
import "exp:base"
import "exp:lexer"
import "exp:parser"

@(test)
test_policy_toml_lock_glob_and_integrity :: proc(t: ^testing.T) {
	arena: base.Virtual_Arena
	testing.expect(t, base.virtual_arena_init(&arena, 2 * 1024 * 1024) == nil)
	defer base.virtual_arena_destroy(&arena)
	alloc := base.virtual_arena_allocator(&arena)

	toml_src := `
[target]
backend = "js"
ui = "web"
profile = "release"
[macros]
fuel_limit = 25_000_000
memory_limit_mb = 32
[macros.permissions."exp/proto"]
capabilities = ["read_files"]
read_files = ["schema/**/*.proto"]
[macros.permissions."exp/env"]
capabilities = ["read_env"]
read_env = ["PUBLIC_*"]
`
	pol := default_project_policy("/tmp")
	parse_exp_toml(&pol, toml_src, alloc)
	testing.expect_value(t, pol.target.backend, Target_Backend.Js)
	testing.expect_value(t, pol.target.profile, Target_Profile.Release)
	testing.expect_value(t, pol.fuel_limit, u64(25_000_000))
	testing.expect_value(t, pol.memory_limit_bytes, u32(32 * 1024 * 1024))
	testing.expect_value(t, len(pol.target.cfg), 1)
	testing.expect_value(t, pol.target.cfg[0].val, "web")
	testing.expect(t, glob_match("schema/**/*.proto", "schema/v1/user.proto"))
	testing.expect(t, glob_match("schema/**/*.proto", "schema/user.proto"))
	testing.expect(t, !glob_match("schema/**/*.proto", "other/user.proto"))
	testing.expect_value(
		t, check_read_env_policy(&pol, "exp/env", "PUBLIC_API_URL"), Host_Reply_Status.Ok,
	)
	testing.expect_value(
		t, check_read_env_policy(&pol, "exp/env", "SECRET_KEY"), Host_Reply_Status.Denied,
	)
	fake_wasm := transmute([]u8)string("\x00asm\x01\x00\x00\x00")
	entries := [1]Lock_Entry{{
		module_name = "exp/proto",
		artifact    = "macros/proto.wasm",
		sha256_hex  = sha256_hex(sha256_bytes(fake_wasm), alloc),
		abi_version = 1,
		caps        = {.Read_Files},
	}}
	lb: base.Byte_Builder
	base.builder_init(&lb, alloc)
	format_macro_lock(entries[:], &lb)
	parse_macro_lock(&pol, base.get_builder_string(&lb), alloc)
	ok1, _, _ := verify_artifact_integrity(&pol, "exp/proto", "macros/proto.wasm", fake_wasm, alloc)
	testing.expect(t, ok1)
	tampered := transmute([]u8)string("\x00asm\x01\x00\x00\x01")
	ok2, _, _ := verify_artifact_integrity(&pol, "exp/proto", "macros/proto.wasm", tampered, alloc)
	testing.expect(t, !ok2)
}

@(test)
test_read_file_policy_blocks_traversal_and_symlink_escape :: proc(t: ^testing.T) {
	arena: base.Virtual_Arena
	testing.expect(t, base.virtual_arena_init(&arena, 2 * 1024 * 1024) == nil)
	defer base.virtual_arena_destroy(&arena)
	alloc := base.virtual_arena_allocator(&arena)

	root := "/tmp/exp_macro_sec_test"
	_ = os.make_directory_all(strings.concatenate({root, "/schema"}, alloc))
	ok_file := strings.concatenate({root, "/schema/ok.proto"}, alloc)
	_ = os.write_entire_file(ok_file, transmute([]u8)string("syntax = \"proto3\";"))
	defer {
		_ = os.remove(strings.concatenate({root, "/schema/escape.proto"}, alloc))
		_ = os.remove(ok_file)
		_ = os.remove(strings.concatenate({root, "/schema"}, alloc))
		_ = os.remove(root)
	}
	esc_link := strings.concatenate({root, "/schema/escape.proto"}, alloc)
	_ = os.remove(esc_link)
	_ = os.symlink("/etc/hosts", esc_link)

	pol := default_project_policy(root)
	parse_exp_toml(&pol, `
[macros.permissions."exp/proto"]
capabilities = ["read_files"]
read_files = ["schema/**/*.proto"]
`, alloc)

	p_ok, st_ok := check_read_file_policy(&pol, "exp/proto", "schema/ok.proto", alloc)
	testing.expect_value(t, st_ok, Host_Reply_Status.Ok)
	testing.expect(t, len(p_ok) > 0)

	_, st_abs := check_read_file_policy(&pol, "exp/proto", "/etc/hosts", alloc)
	testing.expect_value(t, st_abs, Host_Reply_Status.Denied)

	_, st_dotdot := check_read_file_policy(&pol, "exp/proto", "schema/../../etc/hosts", alloc)
	testing.expect_value(t, st_dotdot, Host_Reply_Status.Denied)

	_, st_sym := check_read_file_policy(&pol, "exp/proto", "schema/escape.proto", alloc)
	testing.expect_value(t, st_sym, Host_Reply_Status.Denied)

	_, st_unauth := check_read_file_policy(&pol, "exp/ui", "schema/ok.proto", alloc)
	testing.expect_value(t, st_unauth, Host_Reply_Status.Denied)
}

@(test)
test_ast_snapshot_and_abi_request_encode :: proc(t: ^testing.T) {
	arena: base.Virtual_Arena
	testing.expect(t, base.virtual_arena_init(&arena, 2 * 1024 * 1024) == nil)
	defer base.virtual_arena_destroy(&arena)
	alloc := base.virtual_arena_allocator(&arena)

	src := "#derive(json.Encode)\nstruct User\n  #json.rename(\"user_name\")\n" +
		"  name: String\n  age: Int = 0\nend\n"
	ast_mod: ast.Ast_Module
	testing.expect(t, ast.ast_module_init(&ast_mod, u32(len(src)), false) == nil)
	defer ast.ast_module_destroy(&ast_mod)
	interner: lexer.Local_Interner
	lexer.local_interner_init(&interner, alloc)
	defer lexer.local_interner_destroy(&interner)
	str_buf: base.Byte_Builder
	base.builder_init(&str_buf, alloc)
	diags: base.Diag_List
	base.diag_list_init(&diags, alloc)
	testing.expect(t, parser.parse_module(src, &ast_mod, &interner, &str_buf, &diags, nil, alloc))
	testing.expect_value(t, diags.error_count, u32(0))

	mod_data := ast.ast_get_data(&ast_mod, ast_mod.root)
	decls := ast.ast_get_extra_slice(&ast_mod, mod_data.a, mod_data.b)
	testing.expect_value(t, len(decls), 1)
	sb := Ast_Snapshot_Builder{
		mod      = &ast_mod,
		interner = &interner,
		source   = src,
		nodes    = make([dynamic]Wire_Node, alloc),
		children = make([dynamic]u32, alloc),
		mattrs   = make([dynamic]Wire_Member_Attr, alloc),
		alloc    = alloc,
	}
	root_idx := snapshot_ast_subtree(&sb, base.Node_Id(decls[0]))
	testing.expect_value(t, root_idx, u32(0))
	testing.expect_value(t, sb.nodes[0].text, "User")
	testing.expect_value(t, len(sb.mattrs), 1)
	testing.expect_value(t, sb.mattrs[0].attr_name, "json.rename")

	req := Macro_Request{
		abi_version  = MACRO_ABI_VERSION,
		phase        = .Syntax,
		entry_name   = "derive_json_encode",
		nodes        = sb.nodes[:],
		children     = sb.children[:],
		member_attrs = sb.mattrs[:],
	}
	out: base.Byte_Builder
	base.builder_init(&out, alloc)
	encode_macro_request(&req, &out)
	testing.expect(t, len(base.get_bytes(&out)) > 64)
}
