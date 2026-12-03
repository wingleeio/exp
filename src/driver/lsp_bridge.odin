package driver

import "core:mem"
import "exp:base"

Lsp_Macro_Bridge :: struct {
	sess:      Compile_Session,
	safe_mode: bool,
	ready:     bool,
}

lsp_macro_bridge_init :: proc(bridge: ^Lsp_Macro_Bridge, safe_mode := false) -> bool {
	assert(bridge != nil)
	bridge^ = Lsp_Macro_Bridge{safe_mode = safe_mode}
	if !session_init(&bridge.sess) {
		bridge^ = {}
		return false
	}
	bridge.ready = true
	return true
}

lsp_macro_bridge_destroy :: proc(bridge: ^Lsp_Macro_Bridge) {
	assert(bridge != nil)
	if !bridge.ready {
		return
	}
	session_destroy(&bridge.sess)
	bridge^ = {}
}

@(private = "file")
is_macro_diagnostic :: proc(dg: base.Diagnostic) -> bool {
	if len(dg.macro_code) > 0 {
		return true
	}
	#partial switch dg.code {
	case .E0070_Macro_Called_As_Value, .E0071_Macro_Fuel_Exceeded,
		.E0072_Macro_Expansion_Depth_Exceeded, .E0073_Macro_Expansion_Limit_Exceeded,
		.E0074_Macro_Output_Too_Large, .E0075_Macro_Semantic_Cycle,
		.E0076_Macro_Capability_Denied, .E0077_Macro_Trap, .E0078_Macro_Diagnostic,
		.E0079_Macro_Invalid_Target, .E0080_Macro_Artifact_Integrity, .W0011_Macro_Warning:
		return true
	}
	return false
}

@(private = "file")
clone_diag_into :: proc(dg: base.Diagnostic, alloc: mem.Allocator) -> (base.Diagnostic, bool) {
	msg, ok0 := clone_str_in(alloc, dg.message)
	mcode, ok1 := clone_str_in(alloc, dg.macro_code)
	if !(ok0 && ok1) {
		return {}, false
	}
	edits: []base.Text_Edit
	if len(dg.edits) > 0 {
		arr, ok_e := alloc_zero_slice(alloc, base.Text_Edit, u32(len(dg.edits)))
		if !ok_e {
			return {}, false
		}
		for ed, i in dg.edits {
			rep, ok_r := clone_str_in(alloc, ed.replacement)
			if !ok_r {
				return {}, false
			}
			arr[i] = base.Text_Edit{span = ed.span, replacement = rep}
		}
		edits = arr
	}
	return base.Diagnostic{
		code       = dg.code,
		severity   = dg.severity,
		span       = dg.span,
		message    = msg,
		macro_code = mcode,
		edits      = edits,
	}, true
}

collect_lsp_macro_diagnostics :: proc(
	user_data: rawptr,
	path: string,
	source: string,
	out_diags: ^base.Diag_List,
	alloc: mem.Allocator,
) {
	if user_data == nil || out_diags == nil || len(source) == 0 {
		return
	}
	bridge := (^Lsp_Macro_Bridge)(user_data)
	if !bridge.ready || !bridge.sess.initialized {
		return
	}
	defer session_reset_compilation(&bridge.sess, false)
	entry_path := path if len(path) > 0 else "<memory>.exp"
	comp := bridge.sess.lifetimes.compilation
	abs_entry, _ := resolve_abs_path(entry_path, comp)
	opts := Compile_Options{
		safe_mode           = bridge.safe_mode,
		override_abs_path   = abs_entry,
		override_source     = source,
		has_source_override = true,
	}
	res := compile_file(&bridge.sess, entry_path, opts)
	for md in res.diags {
		if md.file_path != entry_path && md.file_path != res.root_path {
			continue
		}
		if !is_macro_diagnostic(md.diag) {
			continue
		}
		if cloned, ok := clone_diag_into(md.diag, alloc); ok {
			_ = base.push_diag(out_diags, cloned)
		}
	}
}
