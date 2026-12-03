#+build !wasm32
package wasm_vm

import "base:runtime"
import "core:os"
import "core:testing"
import "exp:base"

@(private = "file")
test_host_echo :: proc(
	inst: ^Instance,
	user_data: rawptr,
	args: []u64,
	results: []u64,
) -> Trap_Kind {
	ptr := u32(args[0])
	n := u32(args[1])
	slice, ok := mem_read_slice(&inst.memory, ptr, n)
	if !ok {
		return .Memory_OOB
	}
	acc: u32 = 0
	for b in slice {
		acc += u32(b)
	}
	if user_data != nil {
		calls := (^u32)(user_data)
		calls^ += 1
	}
	results[0] = u64(acc)
	return .None
}

@(test)
test_wasm_vm_arithmetic_loop_memory_and_traps :: proc(t: ^testing.T) {
	backing := runtime.default_allocator()
	c_alloc: base.Counting_Allocator
	base.counting_allocator_init(&c_alloc, backing, true)
	alloc := base.counting_allocator(&c_alloc)

	add_loop_wasm := [?]u8{
		0x00, 0x61, 0x73, 0x6D, 0x01, 0x00, 0x00, 0x00,
		0x01, 0x09, 0x02,
		0x60, 0x01, 0x7F, 0x01, 0x7F,
		0x60, 0x00, 0x00,
		0x03, 0x03, 0x02, 0x00, 0x01,
		0x05, 0x03, 0x01, 0x00, 0x01,
		0x07, 0x13, 0x02,
		0x05, 's', 'u', 'm', '_', 'n', 0x00, 0x00,
		0x07, 's', 'p', 'i', 'n', '_', 'f', 'v', 0x00, 0x01,
		0x0A, 0x2B, 0x02,
		0x21, 0x01, 0x01, 0x7F,
		0x02, 0x40, 0x03, 0x40,
		0x20, 0x00, 0x45, 0x0D, 0x01,
		0x20, 0x01, 0x20, 0x00, 0x6A, 0x21, 0x01,
		0x20, 0x00, 0x41, 0x01, 0x6B, 0x21, 0x00,
		0x0C, 0x00, 0x0B, 0x0B, 0x20, 0x01, 0x0B,
		0x07, 0x00, 0x03, 0x40, 0x0C, 0x00, 0x0B, 0x0B,
	}

	mod: Module
	trap := wasm_module_decode(&mod, add_loop_wasm[:], alloc, alloc)
	testing.expect_value(t, trap, Trap_Kind.None)
	defer wasm_module_destroy(&mod)

	inst: Instance
	cfg := Vm_Config{fuel_limit = 500, memory_limit_bytes = 2 * WASM_PAGE_BYTES}
	trap = wasm_instance_init(&inst, &mod, nil, nil, cfg, alloc)
	testing.expect_value(t, trap, Trap_Kind.None)
	defer wasm_instance_destroy(&inst)

	args := [1]u64{10}
	res: [1]u64
	trap = wasm_call_export(&inst, "sum_n", args[:], res[:])
	testing.expect_value(t, trap, Trap_Kind.None)
	testing.expect_value(t, res[0], u64(55))

	testing.expect_value(t, wasm_instance_reset(&inst, true), Trap_Kind.None)
	trap = wasm_call_export(&inst, "spin_fv", nil, nil)
	testing.expect_value(t, trap, Trap_Kind.Fuel_Exceeded)

	bad_wasm := [4]u8{0x00, 0x61, 0x73, 0x6D}
	bad_mod: Module
	bad_trap := wasm_module_decode(&bad_mod, bad_wasm[:], alloc, alloc)
	testing.expect_value(t, bad_trap, Trap_Kind.Invalid_Module)
}

@(test)
test_wasm_vm_host_import_and_memory_bounds :: proc(t: ^testing.T) {
	backing := runtime.default_allocator()
	c_alloc: base.Counting_Allocator
	base.counting_allocator_init(&c_alloc, backing, true)
	alloc := base.counting_allocator(&c_alloc)

	wasm := [?]u8{
		0x00, 0x61, 0x73, 0x6D, 0x01, 0x00, 0x00, 0x00,
		0x01, 0x0C, 0x02,
		0x60, 0x02, 0x7F, 0x7F, 0x01, 0x7F,
		0x60, 0x01, 0x7F, 0x01, 0x7F,
		0x02, 0x0C, 0x01, 0x03, 'e', 'n', 'v', 0x04, 'e', 'c', 'h', 'o', 0x00, 0x00,
		0x03, 0x03, 0x02, 0x00, 0x01,
		0x05, 0x03, 0x01, 0x00, 0x01,
		0x07, 0x0E, 0x02,
		0x03, 'r', 'u', 'n', 0x00, 0x01,
		0x04, 'l', 'o', 'a', 'd', 0x00, 0x02,
		0x0A, 0x12, 0x02,
		0x08, 0x00, 0x20, 0x00, 0x20, 0x01, 0x10, 0x00, 0x0B,
		0x07, 0x00, 0x20, 0x00, 0x28, 0x02, 0x00, 0x0B,
		0x0B, 0x0A, 0x01, 0x00, 0x41, 0x10, 0x0B, 0x04, 'A', 'B', 'C', 'D',
	}

	mod: Module
	testing.expect_value(t, wasm_module_decode(&mod, wasm[:], alloc, alloc), Trap_Kind.None)
	defer wasm_module_destroy(&mod)

	calls: u32 = 0
	imps := [1]Host_Import{{mod_name = "env", name = "echo", fn = test_host_echo}}
	inst: Instance
	testing.expect_value(
		t, wasm_instance_init(&inst, &mod, imps[:], &calls, DEFAULT_VM_CONFIG, alloc),
		Trap_Kind.None,
	)
	defer wasm_instance_destroy(&inst)

	args := [2]u64{16, 4}
	res: [1]u64
	testing.expect_value(t, wasm_call_export(&inst, "run", args[:], res[:]), Trap_Kind.None)
	testing.expect_value(t, res[0], u64('A' + 'B' + 'C' + 'D'))
	testing.expect_value(t, calls, u32(1))

	oob := [1]u64{65536}
	testing.expect_value(t, wasm_call_export(&inst, "load", oob[:], res[:]), Trap_Kind.Memory_OOB)
	_ = os.exists
}
