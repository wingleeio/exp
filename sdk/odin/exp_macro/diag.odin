package exp_macro

import "core:strings"

emit_error :: proc(
	ctx: ^Context,
	code: string,
	span: Span,
	msg: string,
	fixes: ..Text_Edit,
) {
	emit_diag(ctx, .Error, code, span, msg, fixes)
}

emit_warning :: proc(
	ctx: ^Context,
	code: string,
	span: Span,
	msg: string,
	fixes: ..Text_Edit,
) {
	emit_diag(ctx, .Warning, code, span, msg, fixes)
}

emit_note :: proc(ctx: ^Context, span: Span, msg: string) {
	emit_diag(ctx, .Note, "", span, msg, nil)
}

@(private = "file")
emit_diag :: proc(
	ctx: ^Context,
	sev: Diag_Severity,
	code: string,
	span: Span,
	msg: string,
	fixes: []Text_Edit,
) {
	sp := span
	if sp.start == 0 && sp.end == 0 {
		sp = ctx.call_span
	}
	copied_fixes: []Text_Edit
	if len(fixes) > 0 {
		copied_fixes = make([]Text_Edit, len(fixes), ctx.arena)
		for f, i in fixes {
			rep, _ := strings.clone(f.replacement, ctx.arena)
			copied_fixes[i] = Text_Edit{span = f.span, replacement = rep}
		}
	}
	ccode, _ := strings.clone(code, ctx.arena)
	cmsg, _ := strings.clone(msg, ctx.arena)
	append(&ctx.diagnostics, Diagnostic{
		severity = sev,
		code     = ccode,
		span     = sp,
		msg      = cmsg,
		fixes    = copied_fixes,
	})
}

target_cfg :: proc(ctx: ^Context, key: string, default_val: string = "") -> string {
	for kv in ctx.target.cfg {
		if kv.key == key {
			return kv.val
		}
	}
	return default_val
}

target_cfg_bool :: proc(ctx: ^Context, key: string, default_val: bool = false) -> bool {
	for kv in ctx.target.cfg {
		if kv.key == key {
			return kv.val == "true" || kv.val == "1" || kv.val == "yes"
		}
	}
	return default_val
}

target_is_js :: proc(ctx: ^Context) -> bool {
	return ctx.target.backend == .Js
}

target_emit_js :: proc(ctx: ^Context) -> bool {
	return ctx.target.backend == .Js && target_cfg_bool(ctx, "emit_js", false)
}

target_is_c :: proc(ctx: ^Context) -> bool {
	return ctx.target.backend == .C
}

target_is_release :: proc(ctx: ^Context) -> bool {
	return ctx.target.profile == .Release
}
