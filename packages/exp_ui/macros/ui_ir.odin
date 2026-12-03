package ui_macros

import "core:strings"
import m "exp_sdk:exp_macro"

Ui_Node_Kind :: enum u8 {
	Element,
	Text,
	If_Branch,
	Match_Branch,
	For_Loop,
	Comp_Call,
	Raw_Stmt,
}

Ui_Prop :: struct {
	present:     bool,
	ref:         m.Node_Ref,
	raw_src:     string,
	static_val:  string,
	is_static:   bool,
	is_reactive: bool,
	erased_mask: u64,
}

Style_Entry :: struct {
	field_name:  string,
	css_name:    string,
	prop:        Ui_Prop,
	is_string:   bool,
	is_css_vars: bool,
}

Match_Arm_IR :: struct {
	pat_src:   string,
	guard_src: string,
	nodes:     []^Ui_Node,
}

Delegated_Click :: struct {
	ec_idx:      int,
	handler_ref: m.Node_Ref,
	raw_src:     string,
	node_path:   string,
	src_loc:     string,
}

Selector_Bind :: struct {
	present:    bool,
	local_name: string,
	read_src:   string,
	key_src:    string,
	sel_var:    string,
}

Ui_Node :: struct {
	kind:          Ui_Node_Kind,
	ast_ref:       m.Node_Ref,
	src_loc:       string,
	debug_path:    string,
	tag:           string,
	html_tag:      string,
	is_void:       bool,
	id_prop:       Ui_Prop,
	class_prop:    Ui_Prop,
	key_prop:      Ui_Prop,
	role_prop:     Ui_Prop,
	aria_prop:     Ui_Prop,
	testid_prop:   Ui_Prop,
	dataid_prop:   Ui_Prop,
	href_prop:     Ui_Prop,
	src_prop:      Ui_Prop,
	alt_prop:      Ui_Prop,
	type_prop:     Ui_Prop,
	value_prop:    Ui_Prop,
	ph_prop:       Ui_Prop,
	disabled_prop: Ui_Prop,
	onclick_prop:  Ui_Prop,
	oninput_prop:  Ui_Prop,
	style_prop:    Ui_Prop,
	styles:        []Style_Entry,
	decorative:    bool,
	ec_idx:        int,
	children:      []^Ui_Node,
	text_src:      string,
	text_static:   string,
	text_is_stat:  bool,
	text_reactive: bool,
	erased_mask:   u64,
	cond_ref:      m.Node_Ref,
	cond_src:      string,
	cond_reactive: bool,
	then_nodes:    []^Ui_Node,
	else_nodes:    []^Ui_Node,
	match_scrut:   string,
	match_rx:      bool,
	match_arms:    []Match_Arm_IR,
	item_name:     string,
	item_type:     string,
	iter_ref:      m.Node_Ref,
	iter_src:      string,
	iter_reactive: bool,
	loop_stmts:    []string,
	row_node:      ^Ui_Node,
	key_expr:      string,
	has_key:       bool,
	selector:      Selector_Bind,
	del_clicks:    []Delegated_Click,
	raw_src:       string,
}

Local_Signal :: struct {
	name:      string,
	init_src:  string,
	lhs_ref:   m.Node_Ref,
	erased:    bool,
	src_loc:   string,
	bit_index: int,
}

Service_Hoist :: struct {
	call_src: string,
	var_name: string,
}

Ui_Comp_IR :: struct {
	fv:             m.Fn_Decl_View,
	local_sigs:     [dynamic]Local_Signal,
	service_hoists: [dynamic]Service_Hoist,
	setup_stmts:    [dynamic]string,
	roots:          []^Ui_Node,
	uses_reactive:  bool,
	uses_reconcile: bool,
	uses_ui_effect: bool,
	uses_style_fmt: bool,
	path_counter:   u32,
}

ui_tag_info :: proc(tag: string) -> (html_tag: string, is_void: bool, ok: bool) {
	if tag == "div" || tag == "span" || tag == "button" || tag == "a" ||
		tag == "table" || tag == "tbody" || tag == "thead" || tag == "tfoot" ||
		tag == "tr" || tag == "td" || tag == "th" ||
		tag == "h1" || tag == "h2" || tag == "h3" || tag == "h4" || tag == "h5" || tag == "h6" ||
		tag == "p" || tag == "ul" || tag == "ol" || tag == "li" ||
		tag == "section" || tag == "article" || tag == "aside" || tag == "main" ||
		tag == "header" || tag == "footer" || tag == "nav" ||
		tag == "form" || tag == "label" ||
		tag == "code" || tag == "pre" || tag == "strong" || tag == "em" ||
		tag == "small" || tag == "blockquote" || tag == "figure" || tag == "figcaption" {
		return tag, false, true
	}
	if tag == "mainEl" {
		return "main", false, true
	}
	if tag == "vstack" || tag == "hstack" {
		return "div", false, true
	}
	if tag == "text" {
		return "span", false, true
	}
	if tag == "icon" || tag == "spinner" {
		return "span", true, true
	}
	if tag == "image" {
		return "img", true, true
	}
	if tag == "input" {
		return "input", true, true
	}
	if tag == "divider" || tag == "hr" {
		return "hr", true, true
	}
	if tag == "br" {
		return "br", true, true
	}
	return "", false, false
}

match_ui_call :: proc(
	ctx: ^m.Context,
	ref: m.Node_Ref,
) -> (tag: string, html_tag: string, is_void: bool, rec_ref: m.Node_Ref, do_ref: m.Node_Ref, ok: bool) {
	if !m.ast_valid(ctx, ref) || m.ast_kind(ctx, ref) != .Call {
		return "", "", false, m.INVALID_NODE_REF, m.INVALID_NODE_REF, false
	}
	ch := m.ast_children(ctx, ref)
	if len(ch) < 2 {
		return "", "", false, m.INVALID_NODE_REF, m.INVALID_NODE_REF, false
	}
	callee := ch[0]
	if m.ast_kind(ctx, callee) != .Field_Access {
		return "", "", false, m.INVALID_NODE_REF, m.INVALID_NODE_REF, false
	}
	cch := m.ast_children(ctx, callee)
	if len(cch) < 1 || m.ast_kind(ctx, cch[0]) != .Ident_Lower {
		return "", "", false, m.INVALID_NODE_REF, m.INVALID_NODE_REF, false
	}
	t := m.ast_text(ctx, callee)
	ht, iv, tok := ui_tag_info(t)
	if !tok {
		return "", "", false, m.INVALID_NODE_REF, m.INVALID_NODE_REF, false
	}
	arg := ch[1]
	if m.ast_kind(ctx, arg) != .Record_Lit {
		return "", "", false, m.INVALID_NODE_REF, m.INVALID_NODE_REF, false
	}
	dr := m.INVALID_NODE_REF
	if len(ch) >= 3 && m.ast_kind(ctx, ch[2]) == .Do_Block {
		dr = ch[2]
	}
	return t, ht, iv, arg, dr, true
}

match_emit_text_call :: proc(ctx: ^m.Context, ref: m.Node_Ref) -> (arg_ref: m.Node_Ref, ok: bool) {
	if !m.ast_valid(ctx, ref) || m.ast_kind(ctx, ref) != .Call {
		return m.INVALID_NODE_REF, false
	}
	ch := m.ast_children(ctx, ref)
	if len(ch) != 2 || m.ast_kind(ctx, ch[0]) != .Field_Access {
		return m.INVALID_NODE_REF, false
	}
	mname := m.ast_text(ctx, ch[0])
	if mname == "__emitText" || mname == "emitText" || mname == "textNode" {
		return ch[1], true
	}
	return m.INVALID_NODE_REF, false
}

find_record_field :: proc(ctx: ^m.Context, rec: m.Node_Ref, fname: string) -> (m.Node_Ref, bool) {
	for fc in m.ast_children(ctx, rec) {
		if m.ast_kind(ctx, fc) == .Record_Field && m.ast_text(ctx, fc) == fname {
			fch := m.ast_children(ctx, fc)
			if len(fch) >= 1 {
				return fch[0], true
			}
		}
	}
	return m.INVALID_NODE_REF, false
}

unwrap_callback_body :: proc(ctx: ^m.Context, ref: m.Node_Ref) -> (m.Node_Ref, bool) {
	if !m.ast_valid(ctx, ref) {
		return m.INVALID_NODE_REF, false
	}
	k := m.ast_kind(ctx, ref)
	if k == .Lambda || k == .Do_Block {
		ch := m.ast_children(ctx, ref)
		if len(ch) >= 1 {
			return ch[0], true
		}
	}
	return ref, false
}

// Phase 2B read-only validation: accessibility checks, unkeyed reactive loops, invalid children types,
// and provable UI Kit A11y invariants (a11y-dialog-title, missing-select-label, nested-interactive,
// a11y-missing-alt on ui.image & image.Root, a11y-unlabelled-control).
Kit_Alias_Kind :: enum u8 {
	None,
	Ui,
	Dialog,
	Alert_Dialog,
	Drawer,
	Select,
	Field,
	Toggle,
	Button,
	Input,
	Textarea,
	Form,
	Checkbox,
	Switch,
	Combobox,
	Slider,
	Tabs,
	Accordion,
	Menu,
	Date_Input,
	Number_Input,
	Password_Input,
	Otp_Input,
	Time_Input,
	Rating,
	Radio,
	Popover,
	Collapsible,
	Image,
}

Kit_Alias_Entry :: struct {
	alias: string,
	kind:  Kit_Alias_Kind,
}

Kit_Val_State :: struct {
	aliases:           [dynamic]Kit_Alias_Entry,
	has_import_map:    bool,
	in_component:      bool,
	in_field:          bool,
	in_labelled_field: bool,
	interactive_outer: string,
}

classify_kit_import_path :: proc(path: string) -> Kit_Alias_Kind {
	if path == "exp/ui" {
		return .Ui
	}
	if strings.has_suffix(path, "/alert_dialog") || path == "exp/ui/kit/alert_dialog" {
		return .Alert_Dialog
	}
	if strings.has_suffix(path, "/dialog") || path == "exp/ui/kit/dialog" {
		return .Dialog
	}
	if strings.has_suffix(path, "/drawer") || path == "exp/ui/kit/drawer" {
		return .Drawer
	}
	if strings.has_suffix(path, "/select") || path == "exp/ui/kit/select" {
		return .Select
	}
	if strings.has_suffix(path, "/field") || path == "exp/ui/kit/field" {
		return .Field
	}
	if strings.has_suffix(path, "/toggle") || path == "exp/ui/kit/toggle" {
		return .Toggle
	}
	if strings.has_suffix(path, "/button") || path == "exp/ui/kit/button" {
		return .Button
	}
	if strings.has_suffix(path, "/date_input") || path == "exp/ui/kit/date_input" {
		return .Date_Input
	}
	if strings.has_suffix(path, "/number_input") || path == "exp/ui/kit/number_input" {
		return .Number_Input
	}
	if strings.has_suffix(path, "/password_input") || path == "exp/ui/kit/password_input" {
		return .Password_Input
	}
	if strings.has_suffix(path, "/otp_input") || path == "exp/ui/kit/otp_input" {
		return .Otp_Input
	}
	if strings.has_suffix(path, "/time_input") || path == "exp/ui/kit/time_input" {
		return .Time_Input
	}
	if strings.has_suffix(path, "/input") || path == "exp/ui/kit/input" {
		return .Input
	}
	if strings.has_suffix(path, "/textarea") || path == "exp/ui/kit/textarea" {
		return .Textarea
	}
	if strings.has_suffix(path, "/form") || path == "exp/ui/kit/form" {
		return .Form
	}
	if strings.has_suffix(path, "/checkbox") || path == "exp/ui/kit/checkbox" {
		return .Checkbox
	}
	if strings.has_suffix(path, "/switch") || path == "exp/ui/kit/switch" {
		return .Switch
	}
	if strings.has_suffix(path, "/combobox") || path == "exp/ui/kit/combobox" {
		return .Combobox
	}
	if strings.has_suffix(path, "/slider") || path == "exp/ui/kit/slider" {
		return .Slider
	}
	if strings.has_suffix(path, "/tabs") || path == "exp/ui/kit/tabs" {
		return .Tabs
	}
	if strings.has_suffix(path, "/accordion") || path == "exp/ui/kit/accordion" {
		return .Accordion
	}
	if strings.has_suffix(path, "/menu") || path == "exp/ui/kit/menu" {
		return .Menu
	}
	if strings.has_suffix(path, "/rating") || path == "exp/ui/kit/rating" {
		return .Rating
	}
	if strings.has_suffix(path, "/radio") || path == "exp/ui/kit/radio" {
		return .Radio
	}
	if strings.has_suffix(path, "/popover") || path == "exp/ui/kit/popover" {
		return .Popover
	}
	if strings.has_suffix(path, "/collapsible") || path == "exp/ui/kit/collapsible" {
		return .Collapsible
	}
	if strings.has_suffix(path, "/image") || path == "exp/ui/kit/image" {
		return .Image
	}
	return .None
}

resolve_kit_alias :: proc(st: ^Kit_Val_State, alias: string) -> Kit_Alias_Kind {
	if st != nil && st.has_import_map {
		for e in st.aliases {
			if e.alias == alias {
				return e.kind
			}
		}
		return .None
	}
	if alias == "ui" { return .Ui }
	if alias == "dialog" || alias == "dlg" { return .Dialog }
	if alias == "alert_dialog" || alias == "alertDialog" { return .Alert_Dialog }
	if alias == "drawer" || alias == "dr" { return .Drawer }
	if alias == "select" || alias == "sel" { return .Select }
	if alias == "field" || alias == "fld" { return .Field }
	if alias == "toggle" || alias == "tog" { return .Toggle }
	if alias == "button" || alias == "btn" { return .Button }
	if alias == "input" || alias == "inp" { return .Input }
	if alias == "textarea" || alias == "ta" { return .Textarea }
	if alias == "form" { return .Form }
	if alias == "checkbox" || alias == "cb" { return .Checkbox }
	if alias == "switch" || alias == "sw" { return .Switch }
	if alias == "combobox" { return .Combobox }
	if alias == "slider" { return .Slider }
	if alias == "tabs" { return .Tabs }
	if alias == "accordion" { return .Accordion }
	if alias == "menu" { return .Menu }
	if alias == "date_input" || alias == "dateInput" { return .Date_Input }
	if alias == "number_input" || alias == "numberInput" { return .Number_Input }
	if alias == "password_input" || alias == "passwordInput" { return .Password_Input }
	if alias == "otp_input" || alias == "otpInput" { return .Otp_Input }
	if alias == "time_input" || alias == "timeInput" { return .Time_Input }
	if alias == "rating" { return .Rating }
	if alias == "radio" { return .Radio }
	if alias == "popover" { return .Popover }
	if alias == "collapsible" { return .Collapsible }
	if alias == "image" { return .Image }
	return .None
}

match_mod_record_call :: proc(
	ctx: ^m.Context,
	ref: m.Node_Ref,
) -> (alias: string, member: string, rec_ref: m.Node_Ref, do_ref: m.Node_Ref, ok: bool) {
	if !m.ast_valid(ctx, ref) || m.ast_kind(ctx, ref) != .Call {
		return "", "", m.INVALID_NODE_REF, m.INVALID_NODE_REF, false
	}
	ch := m.ast_children(ctx, ref)
	if len(ch) < 2 {
		return "", "", m.INVALID_NODE_REF, m.INVALID_NODE_REF, false
	}
	callee := ch[0]
	if m.ast_kind(ctx, callee) != .Field_Access {
		return "", "", m.INVALID_NODE_REF, m.INVALID_NODE_REF, false
	}
	cch := m.ast_children(ctx, callee)
	if len(cch) < 1 || m.ast_kind(ctx, cch[0]) != .Ident_Lower {
		return "", "", m.INVALID_NODE_REF, m.INVALID_NODE_REF, false
	}
	arg := ch[1]
	if m.ast_kind(ctx, arg) != .Record_Lit {
		return "", "", m.INVALID_NODE_REF, m.INVALID_NODE_REF, false
	}
	dr := m.INVALID_NODE_REF
	if len(ch) >= 3 && m.ast_kind(ctx, ch[2]) == .Do_Block {
		dr = ch[2]
	}
	return m.ast_text(ctx, cch[0]), m.ast_text(ctx, callee), arg, dr, true
}

has_non_empty_aria_label :: proc(ctx: ^m.Context, rec: m.Node_Ref) -> bool {
	if ar, ok := find_record_field(ctx, rec, "ariaLabel"); ok {
		if m.ast_kind(ctx, ar) != .Lit_String || len(strings.trim_space(m.ast_text(ctx, ar))) > 0 {
			return true
		}
	}
	if al, ok := find_record_field(ctx, rec, "ariaLabelledBy"); ok {
		if m.ast_kind(ctx, al) != .Lit_String || len(strings.trim_space(m.ast_text(ctx, al))) > 0 {
			return true
		}
	}
	return false
}

subtree_has_title_for_kind :: proc(
	ctx: ^m.Context,
	st: ^Kit_Val_State,
	target_kind: Kit_Alias_Kind,
	ref: m.Node_Ref,
) -> bool {
	if !m.ast_valid(ctx, ref) {
		return false
	}
	if alias, member, _, _, ok := match_mod_record_call(ctx, ref); ok {
		ak := resolve_kit_alias(st, alias)
		if ak == target_kind && member == "Title" {
			return true
		}
		if ak == target_kind && member == "Content" {
			return false
		}
	}
	for c in m.ast_children(ctx, ref) {
		if subtree_has_title_for_kind(ctx, st, target_kind, c) {
			return true
		}
	}
	return false
}

subtree_has_field_label :: proc(ctx: ^m.Context, st: ^Kit_Val_State, ref: m.Node_Ref) -> bool {
	if !m.ast_valid(ctx, ref) {
		return false
	}
	if alias, member, _, _, ok := match_mod_record_call(ctx, ref); ok {
		ak := resolve_kit_alias(st, alias)
		if ak == .Field && member == "Label" {
			return true
		}
		if ak == .Field && member == "Root" {
			return false
		}
	}
	for c in m.ast_children(ctx, ref) {
		if subtree_has_field_label(ctx, st, c) {
			return true
		}
	}
	return false
}

subtree_has_labelled_part :: proc(
	ctx: ^m.Context,
	st: ^Kit_Val_State,
	target_kind: Kit_Alias_Kind,
	part_name: string,
	ref: m.Node_Ref,
) -> bool {
	if !m.ast_valid(ctx, ref) {
		return false
	}
	if alias, member, rec, _, ok := match_mod_record_call(ctx, ref); ok {
		ak := resolve_kit_alias(st, alias)
		if ak == target_kind && member == part_name && has_non_empty_aria_label(ctx, rec) {
			return true
		}
	}
	for c in m.ast_children(ctx, ref) {
		if subtree_has_labelled_part(ctx, st, target_kind, part_name, c) {
			return true
		}
	}
	return false
}

interactive_control_name :: proc(kind: Kit_Alias_Kind, member: string) -> (name: string, is_interactive: bool) {
	switch kind {
	case .Ui:
		if member == "button" || member == "a" || member == "input" {
			return member, true
		}
	case .Button:
		if member == "Root" { return "button.Root", true }
	case .Checkbox:
		if member == "Root" { return "checkbox.Root", true }
	case .Switch:
		if member == "Root" { return "switch.Root", true }
	case .Toggle:
		if member == "Root" { return "toggle.Root", true }
	case .Input:
		if member == "Root" { return "input.Root", true }
	case .Textarea:
		if member == "Root" { return "textarea.Root", true }
	case .Select:
		if member == "Item" { return "select.Item", true }
		if member == "Trigger" { return "select.Trigger", true }
	case .Combobox:
		if member == "Input" { return "combobox.Input", true }
		if member == "Trigger" { return "combobox.Trigger", true }
		if member == "Item" { return "combobox.Item", true }
		if member == "Clear" { return "combobox.Clear", true }
	case .Slider:
		if member == "Thumb" { return "slider.Thumb", true }
	case .Tabs:
		if member == "Trigger" { return "tabs.Trigger", true }
	case .Accordion:
		if member == "Trigger" { return "accordion.Trigger", true }
	case .Menu:
		if member == "Trigger" { return "menu.Trigger", true }
		if member == "Item" { return "menu.Item", true }
		if member == "CheckboxItem" { return "menu.CheckboxItem", true }
		if member == "RadioItem" { return "menu.RadioItem", true }
		if member == "SubTrigger" { return "menu.SubTrigger", true }
	case .Dialog:
		if member == "Trigger" || member == "DetachedTrigger" || member == "Close" {
			return "dialog.Trigger", true
		}
	case .Alert_Dialog:
		if member == "Trigger" || member == "Action" || member == "Cancel" {
			return "alert_dialog.Trigger", true
		}
	case .Drawer:
		if member == "Trigger" || member == "Close" {
			return "drawer.Trigger", true
		}
	case .Popover:
		if member == "Trigger" || member == "Close" {
			return "popover.Trigger", true
		}
	case .Collapsible:
		if member == "Trigger" { return "collapsible.Trigger", true }
	case .Form:
		if member == "Submit" { return "form.Submit", true }
	case .Date_Input:
		if member == "Segment" { return "date_input.Segment", true }
	case .Time_Input:
		if member == "Segment" { return "time_input.Segment", true }
	case .Number_Input:
		if member == "Input" || member == "Increment" || member == "Decrement" {
			return "number_input.Input", true
		}
	case .Password_Input:
		if member == "Input" || member == "Toggle" {
			return "password_input.Input", true
		}
	case .Otp_Input:
		if member == "Slot" { return "otp_input.Slot", true }
	case .Rating:
		if member == "Item" { return "rating.Item", true }
	case .Radio:
		if member == "Item" { return "radio.Item", true }
	case .None, .Field, .Image:
	}
	return "", false
}

is_form_input_root :: proc(kind: Kit_Alias_Kind, member: string) -> bool {
	if member != "Root" {
		return false
	}
	#partial switch kind {
	case .Input, .Textarea, .Select, .Date_Input, .Number_Input, .Password_Input, .Otp_Input, .Combobox:
		return true
	}
	return false
}

validate_kit_subtree :: proc(ctx: ^m.Context, st: ^Kit_Val_State, ref: m.Node_Ref) {
	if !m.ast_valid(ctx, ref) {
		return
	}
	if alias, member, rec, do_ref, ok := match_mod_record_call(ctx, ref); ok {
		ak := resolve_kit_alias(st, alias)
		sp := m.ast_span(ctx, ref)
		rec_sp := m.ast_span(ctx, rec)

		// Rule 1: ui/a11y-dialog-title on dialog.Content, alert_dialog.Content, drawer.Content
		if (ak == .Dialog || ak == .Alert_Dialog || ak == .Drawer) && member == "Content" {
			has_lbl := has_non_empty_aria_label(ctx, rec)
			has_title := false
			if m.ast_valid(ctx, do_ref) {
				has_title = subtree_has_title_for_kind(ctx, st, ak, do_ref)
			}
			if !has_title {
				if ch_ref, cok := find_record_field(ctx, rec, "children"); cok {
					has_title = subtree_has_title_for_kind(ctx, st, ak, ch_ref)
				}
			}
			if !has_lbl && !has_title {
				msg := strings.concatenate(
					{alias, ".Content requires either a ", alias, ".Title child or a non-empty 'ariaLabel' prop for accessibility"},
					ctx.arena,
				)
				m.emit_error(ctx, "ui/a11y-dialog-title", sp, msg)
			}
		}

		// Rule 2: ui/missing-select-label
		if ak == .Select && member == "Trigger" {
			if !st.in_field && !has_non_empty_aria_label(ctx, rec) {
				m.emit_error(
					ctx, "ui/missing-select-label", sp,
					"select.Trigger requires either an enclosing field.Root or a non-empty 'ariaLabel' prop for accessibility",
				)
			}
		}

		// Rule 3: ui/a11y-missing-alt on image.Root
		if ak == .Image && member == "Root" {
			has_alt := false
			if alt_ref, aok := find_record_field(ctx, rec, "alt"); aok {
				if m.ast_kind(ctx, alt_ref) != .Lit_String || len(m.ast_text(ctx, alt_ref)) > 0 {
					has_alt = true
				}
			}
			is_dec := false
			if dec_ref, dok := find_record_field(ctx, rec, "decorative"); dok {
				if m.ast_kind(ctx, dec_ref) == .Lit_Bool && m.ast_get(ctx, dec_ref).int_val != 0 {
					is_dec = true
				}
			}
			if !has_alt && !is_dec {
				ins := rec_sp.end if m.ast_valid(ctx, do_ref) else (rec_sp.end - 1 if rec_sp.end > rec_sp.start else sp.end)
				rep := ", alt: \"\""
				if m.ast_valid(ctx, do_ref) && len(m.ast_children(ctx, rec)) == 0 {
					rep = " alt: \"\", "
				}
				fixes := [1]m.Text_Edit{{span = {start = ins, end = ins}, replacement = rep}}
				m.emit_error(
					ctx, "ui/a11y-missing-alt", sp,
					"'image.Root' requires non-empty 'alt' text or 'decorative: true'",
					..fixes[:],
				)
			}
		}

		// Rule 4: ui/a11y-unlabelled-control on form input primitives inside #ui.component
		if st.in_component && is_form_input_root(ak, member) {
			has_lbl := st.in_labelled_field || has_non_empty_aria_label(ctx, rec)
			if !has_lbl && ak == .Select {
				if m.ast_valid(ctx, do_ref) && subtree_has_labelled_part(ctx, st, .Select, "Trigger", do_ref) {
					has_lbl = true
				} else if ch_ref, cok := find_record_field(ctx, rec, "children"); cok &&
					subtree_has_labelled_part(ctx, st, .Select, "Trigger", ch_ref) {
					has_lbl = true
				}
			}
			if !has_lbl && ak == .Combobox {
				if m.ast_valid(ctx, do_ref) && subtree_has_labelled_part(ctx, st, .Combobox, "Input", do_ref) {
					has_lbl = true
				} else if ch_ref, cok := find_record_field(ctx, rec, "children"); cok &&
					subtree_has_labelled_part(ctx, st, .Combobox, "Input", ch_ref) {
					has_lbl = true
				}
			}
			if !has_lbl {
				msg := strings.concatenate(
					{"'", alias, ".Root' requires an enclosing field.Root with field.Label, or an explicit 'ariaLabel'/'ariaLabelledBy' prop for accessibility"},
					ctx.arena,
				)
				m.emit_error(ctx, "ui/a11y-unlabelled-control", sp, msg)
			}
		}

		// Rule 5: ui/nested-interactive
		ctrl_name, is_inter := interactive_control_name(ak, member)
		if is_inter && len(st.interactive_outer) > 0 {
			msg := strings.concatenate(
				{"interactive element '", ctrl_name, "' cannot be nested inside interactive control '", st.interactive_outer, "'"},
				ctx.arena,
			)
			m.emit_error(ctx, "ui/nested-interactive", sp, msg)
		}

		// Descend into record fields and trailing mixed-entry do_block with updated lexical context
		is_field_root := (ak == .Field && member == "Root")
		field_has_lbl := false
		if is_field_root {
			if m.ast_valid(ctx, do_ref) {
				field_has_lbl = subtree_has_field_label(ctx, st, do_ref)
			}
			if !field_has_lbl {
				if ch_ref, cok := find_record_field(ctx, rec, "children"); cok {
					field_has_lbl = subtree_has_field_label(ctx, st, ch_ref)
				}
			}
		}
		next_in_field := st.in_field || is_field_root
		next_in_lbl_field := st.in_labelled_field || (is_field_root && field_has_lbl)
		next_outer := st.interactive_outer
		if is_inter {
			next_outer = ctrl_name
		}
		for fc in m.ast_children(ctx, rec) {
			if m.ast_kind(ctx, fc) == .Record_Field && m.ast_text(ctx, fc) == "children" {
				saved_field := st.in_field
				saved_lbl := st.in_labelled_field
				saved_outer := st.interactive_outer
				st.in_field = next_in_field
				st.in_labelled_field = next_in_lbl_field
				st.interactive_outer = next_outer
				validate_kit_subtree(ctx, st, fc)
				st.in_field = saved_field
				st.in_labelled_field = saved_lbl
				st.interactive_outer = saved_outer
			} else {
				validate_kit_subtree(ctx, st, fc)
			}
		}
		if m.ast_valid(ctx, do_ref) {
			saved_field := st.in_field
			saved_lbl := st.in_labelled_field
			saved_outer := st.interactive_outer
			st.in_field = next_in_field
			st.in_labelled_field = next_in_lbl_field
			st.interactive_outer = next_outer
			validate_kit_subtree(ctx, st, do_ref)
			st.in_field = saved_field
			st.in_labelled_field = saved_lbl
			st.interactive_outer = saved_outer
		}
		return
	}
	for c in m.ast_children(ctx, ref) {
		validate_kit_subtree(ctx, st, c)
	}
}

fn_has_ui_component_attr :: proc(ctx: ^m.Context, fn_ref: m.Node_Ref) -> bool {
	fv, ok := m.ast_fn_decl(ctx, fn_ref)
	if !ok {
		return false
	}
	for attr in fv.attrs {
		src := m.ast_node_source(ctx, attr)
		if strings.contains(src, "component") {
			return true
		}
	}
	return false
}

validate_module_kit_a11y :: proc(ctx: ^m.Context, mod_ref: m.Node_Ref) {
	if !m.ast_valid(ctx, mod_ref) {
		return
	}
	st := Kit_Val_State{
		aliases        = make([dynamic]Kit_Alias_Entry, ctx.arena),
		has_import_map = true,
	}
	for child in m.ast_children(ctx, mod_ref) {
		if m.ast_kind(ctx, child) == .Import_Decl {
			alias := m.ast_text(ctx, child)
			ich := m.ast_children(ctx, child)
			if len(alias) > 0 && len(ich) >= 1 && m.ast_kind(ctx, ich[0]) == .Lit_String {
				path := m.ast_text(ctx, ich[0])
				kind := classify_kit_import_path(path)
				if kind != .None {
					append(&st.aliases, Kit_Alias_Entry{alias = alias, kind = kind})
				}
			}
		}
	}
	if len(st.aliases) == 0 {
		return
	}
	for child in m.ast_children(ctx, mod_ref) {
		k := m.ast_kind(ctx, child)
		if k == .Import_Decl {
			continue
		}
		// Skip #ui.component functions here because validate_component already validates them
		if k == .Fn_Decl && fn_has_ui_component_attr(ctx, child) {
			continue
		}
		validate_kit_subtree(ctx, &st, child)
	}
}

validate_component :: proc(ctx: ^m.Context, fv: m.Fn_Decl_View) {
	if !m.ast_valid(ctx, fv.body) {
		return
	}
	validate_subtree(ctx, fv.body)
	kit_st := Kit_Val_State{in_component = true}
	validate_kit_subtree(ctx, &kit_st, fv.body)
}

validate_subtree :: proc(ctx: ^m.Context, ref: m.Node_Ref) {
	if !m.ast_valid(ctx, ref) {
		return
	}
	k := m.ast_kind(ctx, ref)
	if tag, _, _, rec, do_ref, ok := match_ui_call(ctx, ref); ok {
		validate_ui_element(ctx, ref, tag, rec, do_ref)
	}
	if k == .For_Expr {
		validate_for_loop(ctx, ref)
	}
	for c in m.ast_children(ctx, ref) {
		validate_subtree(ctx, c)
	}
}

validate_ui_element :: proc(
	ctx: ^m.Context,
	call_ref: m.Node_Ref,
	tag: string,
	rec: m.Node_Ref,
	do_ref: m.Node_Ref,
) {
	sp := m.ast_span(ctx, call_ref)
	rec_sp := m.ast_span(ctx, rec)
	if tag == "image" {
		has_alt := false
		if alt_ref, ok := find_record_field(ctx, rec, "alt"); ok {
			if m.ast_kind(ctx, alt_ref) != .Lit_String || len(m.ast_text(ctx, alt_ref)) > 0 {
				has_alt = true
			}
		}
		is_dec := false
		if dec_ref, ok := find_record_field(ctx, rec, "decorative"); ok {
			if m.ast_kind(ctx, dec_ref) == .Lit_Bool && m.ast_get(ctx, dec_ref).int_val != 0 {
				is_dec = true
			}
		}
		if !has_alt && !is_dec {
			ins := rec_sp.end - 1 if rec_sp.end > rec_sp.start else sp.end
			fixes := [1]m.Text_Edit{{span = {start = ins, end = ins}, replacement = ", alt: \"\""}}
			m.emit_error(
				ctx, "ui/a11y-missing-alt", sp,
				"'ui.image' requires non-empty 'alt' text or 'decorative: true'",
				..fixes[:],
			)
		}
	}
	if tag == "button" {
		has_aria := has_non_empty_aria_label(ctx, rec)
		if !has_aria {
			ch_node := do_ref
			if !m.ast_valid(ctx, ch_node) {
				if cr, cok := find_record_field(ctx, rec, "children"); cok {
					ch_node = cr
				}
			}
			if m.ast_valid(ctx, ch_node) && is_icon_only_children(ctx, ch_node) {
				ins: u32
				rep: string
				if m.ast_valid(ctx, do_ref) {
					ins = rec_sp.end
					if len(m.ast_children(ctx, rec)) > 0 {
						rep = ", ariaLabel: \"action\""
					} else {
						rep = " ariaLabel: \"action\", "
					}
				} else {
					ins = rec_sp.end - 1 if rec_sp.end > rec_sp.start else sp.end
					rep = ", ariaLabel: \"action\""
				}
				fixes := [1]m.Text_Edit{{
					span        = {start = ins, end = ins},
					replacement = rep,
				}}
				m.emit_error(
					ctx, "ui/a11y-icon-button-label", sp,
					"icon-only 'ui.button' requires 'ariaLabel' for accessibility",
					..fixes[:],
				)
			}
		}
	}
	if ch_ref, ok := find_record_field(ctx, rec, "children"); ok {
		if body, is_cb := unwrap_callback_body(ctx, ch_ref); is_cb {
			if tv, tok := m.sema_node_type(ctx, body); tok {
				if len(tv.name) > 0 && tv.name != "Unit" && tv.name != "String" &&
					!strings.has_prefix(tv.name, "'") && tv.name != "Never" {
					m.emit_error(
						ctx, "ui/invalid-children-type", m.ast_span(ctx, body),
						"'children' callback must return Unit or String",
					)
				}
			}
		}
	}
}

is_accessible_text_stmt :: proc(ctx: ^m.Context, ref: m.Node_Ref) -> bool {
	if !m.ast_valid(ctx, ref) {
		return false
	}
	if arg, is_txt := match_emit_text_call(ctx, ref); is_txt {
		if m.ast_kind(ctx, arg) == .Lit_String {
			return len(strings.trim_space(m.ast_text(ctx, arg))) > 0
		}
		return true
	}
	k := m.ast_kind(ctx, ref)
	if k == .Lit_String {
		return len(strings.trim_space(m.ast_text(ctx, ref))) > 0
	}
	if k == .String_Interp {
		return true
	}
	return false
}

is_icon_only_children :: proc(ctx: ^m.Context, ch_ref: m.Node_Ref) -> bool {
	body, is_cb := unwrap_callback_body(ctx, ch_ref)
	if !is_cb || !m.ast_valid(ctx, body) {
		return false
	}
	if is_accessible_text_stmt(ctx, body) {
		return false
	}
	if m.ast_kind(ctx, body) == .Lit_String && len(strings.trim_space(m.ast_text(ctx, body))) == 0 {
		return true
	}
	if arg, is_txt := match_emit_text_call(ctx, body); is_txt {
		return m.ast_kind(ctx, arg) == .Lit_String && len(strings.trim_space(m.ast_text(ctx, arg))) == 0
	}
	if tag, _, _, _, _, ok := match_ui_call(ctx, body); ok && tag == "icon" {
		return true
	}
	if m.ast_kind(ctx, body) == .Block {
		stmts := m.ast_children(ctx, body)
		if len(stmts) == 0 {
			return false
		}
		has_icon := false
		for s in stmts {
			if is_accessible_text_stmt(ctx, s) {
				return false
			}
			if tag, _, _, _, _, ok := match_ui_call(ctx, s); ok && tag == "icon" {
				has_icon = true
				continue
			}
			if arg, is_txt := match_emit_text_call(ctx, s); is_txt {
				if m.ast_kind(ctx, arg) == .Lit_String && len(strings.trim_space(m.ast_text(ctx, arg))) == 0 {
					continue
				}
				return false
			}
			return false
		}
		return has_icon
	}
	return false
}

validate_for_loop :: proc(ctx: ^m.Context, for_ref: m.Node_Ref) {
	ch := m.ast_children(ctx, for_ref)
	if len(ch) < 3 {
		return
	}
	iter_src := m.ast_node_source(ctx, ch[1])
	if !strings.contains(iter_src, ".get()") {
		return
	}
	body := ch[2]
	if m.ast_kind(ctx, body) != .Block {
		return
	}
	stmts := m.ast_children(ctx, body)
	for s in stmts {
		if _, _, _, rec, _, ok := match_ui_call(ctx, s); ok {
			if _, has_k := find_record_field(ctx, rec, "key"); !has_k {
				m.emit_warning(
					ctx, "ui/unkeyed-reactive-loop", m.ast_span(ctx, for_ref),
					"reactive 'for' loop renders elements without 'key:'; add 'key:' for O(N log N) keyed reconciliation",
				)
			}
			return
		}
	}
}

// Local ui.signal(...) detection and escape analysis proof
match_local_signal_decl :: proc(
	ctx: ^m.Context,
	stmt: m.Node_Ref,
) -> (name: string, init_src: string, lhs_ref: m.Node_Ref, ok: bool) {
	if !m.ast_valid(ctx, stmt) || m.ast_kind(ctx, stmt) != .Assign {
		return "", "", m.INVALID_NODE_REF, false
	}
	ch := m.ast_children(ctx, stmt)
	if len(ch) < 2 || m.ast_kind(ctx, ch[0]) != .Ident_Lower {
		return "", "", m.INVALID_NODE_REF, false
	}
	rhs := ch[1]
	if m.ast_kind(ctx, rhs) != .Call {
		return "", "", m.INVALID_NODE_REF, false
	}
	rch := m.ast_children(ctx, rhs)
	if len(rch) != 2 || m.ast_kind(ctx, rch[0]) != .Field_Access {
		return "", "", m.INVALID_NODE_REF, false
	}
	if m.ast_text(ctx, rch[0]) != "signal" {
		return "", "", m.INVALID_NODE_REF, false
	}
	return m.ast_text(ctx, ch[0]), m.ast_node_source(ctx, rch[1]), ch[0], true
}

sig_escapes_in_ast :: proc(ctx: ^m.Context, ref: m.Node_Ref, sig_name: string, parent_kind: m.Ast_Kind, parent_field: string) -> bool {
	if !m.ast_valid(ctx, ref) {
		return false
	}
	k := m.ast_kind(ctx, ref)
	if k == .Ident_Lower && m.ast_text(ctx, ref) == sig_name {
		if parent_kind == .Field_Access &&
			(parent_field == "get" || parent_field == "peek" ||
				parent_field == "set" || parent_field == "setForce" ||
				parent_field == "update" || parent_field == "updateForce") {
			return false
		}
		return true
	}
	if k == .Assign {
		ch := m.ast_children(ctx, ref)
		if len(ch) >= 2 && m.ast_kind(ctx, ch[0]) == .Ident_Lower && m.ast_text(ctx, ch[0]) == sig_name {
			return sig_escapes_in_ast(ctx, ch[1], sig_name, k, "")
		}
	}
	pf := m.ast_text(ctx, ref) if k == .Field_Access else ""
	for c in m.ast_children(ctx, ref) {
		if sig_escapes_in_ast(ctx, c, sig_name, k, pf) {
			return true
		}
	}
	return false
}

find_local_sig_idx :: proc(ir: ^Ui_Comp_IR, name: string) -> int {
	for ls, i in ir.local_sigs {
		if ls.name == name {
			return i
		}
	}
	return -1
}

scan_expr_reactivity :: proc(
	ctx: ^m.Context,
	ir: ^Ui_Comp_IR,
	ref: m.Node_Ref,
	reactive: ^bool,
	erased_mask: ^u64,
	selector_local: string,
) {
	if !m.ast_valid(ctx, ref) {
		return
	}
	k := m.ast_kind(ctx, ref)
	if k == .Ident_Lower && len(selector_local) > 0 && m.ast_text(ctx, ref) == selector_local {
		return
	}
	if k == .Call {
		ch := m.ast_children(ctx, ref)
		if len(ch) >= 1 {
			callee := ch[0]
			ck := m.ast_kind(ctx, callee)
			if ck == .Field_Access {
				mname := m.ast_text(ctx, callee)
				fch := m.ast_children(ctx, callee)
				if mname == "get" && len(fch) >= 1 {
					recv := fch[0]
					if m.ast_kind(ctx, recv) == .Ident_Lower {
						idx := find_local_sig_idx(ir, m.ast_text(ctx, recv))
						if idx >= 0 && ir.local_sigs[idx].erased {
							if idx < 64 {
								erased_mask^ |= (u64(1) << u64(idx))
							}
							return
						}
					}
					reactive^ = true
					maybe_register_service_hoist(ctx, ir, recv)
				}
			} else if ck == .Ident_Lower {
				fn_n := m.ast_text(ctx, callee)
				if sv, sok := m.sema_fn_signature(ctx, fn_n); sok && len(sv.effects) > 0 {
					for ef in sv.effects {
						if ef != "Ui" {
							reactive^ = true
							break
						}
					}
				}
			}
		}
	}
	for c in m.ast_children(ctx, ref) {
		scan_expr_reactivity(ctx, ir, c, reactive, erased_mask, selector_local)
	}
}

maybe_register_service_hoist :: proc(ctx: ^m.Context, ir: ^Ui_Comp_IR, recv: m.Node_Ref) {
	if !m.ast_valid(ctx, recv) || m.ast_kind(ctx, recv) != .Call {
		return
	}
	ch := m.ast_children(ctx, recv)
	if len(ch) != 1 || m.ast_kind(ctx, ch[0]) != .Field_Access {
		return
	}
	fch := m.ast_children(ctx, ch[0])
	if len(fch) != 1 || m.ast_kind(ctx, fch[0]) != .Ident_Upper {
		return
	}
	csrc := m.ast_node_source(ctx, recv)
	if len(csrc) == 0 {
		return
	}
	for sh in ir.service_hoists {
		if sh.call_src == csrc {
			return
		}
	}
	vname := m.ident_hygienic(ctx, "svc")
	append(&ir.service_hoists, Service_Hoist{call_src = csrc, var_name = vname})
}

apply_service_hoists :: proc(ir: ^Ui_Comp_IR, src: string, alloc := context.allocator) -> string {
	out := src
	for sh in ir.service_hoists {
		if strings.contains(out, sh.call_src) {
			rep, _ := strings.replace_all(out, sh.call_src, sh.var_name, alloc)
			out = rep
		}
	}
	return out
}

analyze_component :: proc(ctx: ^m.Context, fv: m.Fn_Decl_View) -> (Ui_Comp_IR, bool) {
	ir := Ui_Comp_IR{
		fv             = fv,
		local_sigs     = make([dynamic]Local_Signal, ctx.arena),
		service_hoists = make([dynamic]Service_Hoist, ctx.arena),
		setup_stmts    = make([dynamic]string, ctx.arena),
	}
	if !m.ast_valid(ctx, fv.body) {
		return ir, false
	}
	stmts := m.ast_children(ctx, fv.body) if m.ast_kind(ctx, fv.body) == .Block else nil
	if len(stmts) == 0 {
		return ir, false
	}
	roots := make([dynamic]^Ui_Node, ctx.arena)
	for stmt in stmts {
		if sname, sinit, slhs, is_sig := match_local_signal_decl(ctx, stmt); is_sig {
			esc_ast := sig_escapes_in_ast(ctx, fv.body, sname, .Block, "")
			erased := !esc_ast
			if lv, lok := m.sema_local_info(ctx, slhs); lok {
				if lv.escape_mode == .Global_Heap && esc_ast {
					erased = false
				}
			}
			append(&ir.local_sigs, Local_Signal{
				name      = sname,
				init_src  = sinit,
				lhs_ref   = slhs,
				erased    = erased,
				src_loc   = node_src_loc(ctx, stmt),
				bit_index = len(ir.local_sigs),
			})
			if !erased {
				ir.uses_reactive = true
			}
			continue
		}
		if nd, is_ui := parse_ui_stmt(ctx, &ir, stmt, fv.name, "", nil); is_ui {
			append(&roots, nd)
		} else {
			append(&ir.setup_stmts, fold_style_merges_in_subtree_src(ctx, stmt))
		}
	}
	if len(roots) == 0 {
		return ir, false
	}
	ir.roots = roots[:]
	return ir, true
}

parse_prop :: proc(
	ctx: ^m.Context,
	ir: ^Ui_Comp_IR,
	rec: m.Node_Ref,
	fname: string,
	sel_local: string,
) -> Ui_Prop {
	val, ok := find_record_field(ctx, rec, fname)
	if !ok {
		return {}
	}
	p := Ui_Prop{
		present = true,
		ref     = val,
		raw_src = m.ast_node_source(ctx, val),
	}
	if m.ast_kind(ctx, val) == .Lit_String {
		p.is_static = true
		p.static_val = m.ast_text(ctx, val)
		return p
	}
	if m.ast_kind(ctx, val) == .Lit_Bool {
		p.is_static = true
		p.static_val = "true" if m.ast_get(ctx, val).int_val != 0 else "false"
		return p
	}
	if fname == "class" {
		fr := try_fold_style_merge_call(ctx, val)
		if fr.matched {
			if fr.all_static {
				p.is_static = true
				p.static_val = fr.static_val
				p.raw_src = fr.rewritten_src
				return p
			}
			if fr.changed {
				p.raw_src = fr.rewritten_src
			}
		} else if s_val, is_stat := ui_extract_static_class_str(ctx, val); is_stat {
			p.is_static = true
			p.static_val = s_val
			p.raw_src = ui_quote_str(ctx, s_val)
			return p
		} else {
			p.raw_src = fold_style_merges_in_subtree_src(ctx, val)
		}
	}
	scan_expr_reactivity(ctx, ir, val, &p.is_reactive, &p.erased_mask, sel_local)
	if p.is_reactive {
		ir.uses_reactive = true
		ir.uses_reconcile = true
	}
	return p
}

next_debug_path :: proc(ctx: ^m.Context, ir: ^Ui_Comp_IR, parent_path: string, tag: string) -> string {
	idx := ir.path_counter
	ir.path_counter += 1
	idx_s := fmt_u32_str(idx, ctx.arena)
	return strings.concatenate({parent_path, "/", tag, "#", idx_s}, ctx.arena)
}

camel_to_kebab :: proc(s: string, alloc := context.allocator) -> string {
	out := make([dynamic]u8, 0, len(s) + 4, alloc)
	for i := 0; i < len(s); i += 1 {
		c := s[i]
		if c >= 'A' && c <= 'Z' {
			if i > 0 {
				append(&out, '-')
			}
			append(&out, c + ('a' - 'A'))
		} else {
			append(&out, c)
		}
	}
	return string(out[:])
}

is_style_string_type_name :: proc(name: string) -> bool {
	switch name {
	case "String", "Color", "Length", "Shadow", "FontFamily", "FontSize",
		"FontWeight", "Motion", "Breakpoint", "Radius", "Spacing":
		return true
	}
	return false
}

parse_style_props :: proc(
	ctx: ^m.Context,
	ir: ^Ui_Comp_IR,
	rec: m.Node_Ref,
	sel_local: string,
) -> (Ui_Prop, []Style_Entry) {
	sref, ok := find_record_field(ctx, rec, "style")
	if !ok || !m.ast_valid(ctx, sref) {
		return {}, nil
	}
	sp := Ui_Prop{
		present = true,
		ref     = sref,
		raw_src = m.ast_node_source(ctx, sref),
	}
	scan_expr_reactivity(ctx, ir, sref, &sp.is_reactive, &sp.erased_mask, sel_local)
	if sp.is_reactive {
		ir.uses_reactive = true
		ir.uses_ui_effect = true
	}
	if m.ast_kind(ctx, sref) != .Record_Lit {
		ir.uses_style_fmt = true
		ir.uses_ui_effect = true
		return sp, nil
	}
	out := make([dynamic]Style_Entry, ctx.arena)
	for fc in m.ast_children(ctx, sref) {
		if m.ast_kind(ctx, fc) != .Record_Field {
			continue
		}
		fch := m.ast_children(ctx, fc)
		if len(fch) < 1 {
			continue
		}
		val := fch[0]
		fname := m.ast_text(ctx, fc)
		is_cv := fname == "cssVars"
		css_name := "cssVars" if is_cv else camel_to_kebab(fname, ctx.arena)
		p := Ui_Prop{
			present = true,
			ref     = val,
			raw_src = m.ast_node_source(ctx, val),
		}
		vk := m.ast_kind(ctx, val)
		is_str := false
		if vk == .Lit_String {
			p.is_static = true
			p.static_val = m.ast_text(ctx, val)
			is_str = true
		} else if vk == .Lit_Int || vk == .Lit_Float {
			p.is_static = true
			p.static_val = p.raw_src
			is_str = false
		} else {
			if is_cv {
				is_str = true
			} else if tv, tok := m.sema_node_type(ctx, val); tok {
				is_str = tv.is_string || is_style_string_type_name(tv.name)
			}
			scan_expr_reactivity(ctx, ir, val, &p.is_reactive, &p.erased_mask, sel_local)
			if p.is_reactive {
				ir.uses_reactive = true
				ir.uses_ui_effect = true
			}
		}
		append(&out, Style_Entry{
			field_name  = fname,
			css_name    = css_name,
			prop        = p,
			is_string   = is_str,
			is_css_vars = is_cv,
		})
	}
	return sp, out[:]
}

parse_ui_stmt :: proc(
	ctx: ^m.Context,
	ir: ^Ui_Comp_IR,
	ref: m.Node_Ref,
	parent_path: string,
	sel_local: string,
	del_clicks: ^[dynamic]Delegated_Click,
) -> (^Ui_Node, bool) {
	if !m.ast_valid(ctx, ref) {
		return nil, false
	}
	if txt_arg, is_txt := match_emit_text_call(ctx, ref); is_txt {
		return make_text_node(ctx, ir, txt_arg, parent_path, sel_local), true
	}
	if tag, ht, iv, rec, do_ref, ok := match_ui_call(ctx, ref); ok {
		return parse_ui_element(ctx, ir, ref, tag, ht, iv, rec, do_ref, parent_path, sel_local, del_clicks), true
	}
	k := m.ast_kind(ctx, ref)
	if k == .If_Expr {
		return parse_ui_if(ctx, ir, ref, parent_path, sel_local, del_clicks), true
	}
	if k == .Match_Expr {
		return parse_ui_match(ctx, ir, ref, parent_path, sel_local, del_clicks), true
	}
	if k == .For_Expr {
		return parse_ui_for(ctx, ir, ref, parent_path), true
	}
	if k == .Call {
		nd := new(Ui_Node, ctx.arena)
		nd^ = Ui_Node{
			kind       = .Comp_Call,
			ast_ref    = ref,
			src_loc    = node_src_loc(ctx, ref),
			debug_path = next_debug_path(ctx, ir, parent_path, "comp"),
			raw_src    = fold_style_merges_in_subtree_src(ctx, ref),
		}
		return nd, true
	}
	return nil, false
}

prepend_stack_class :: proc(ctx: ^m.Context, p: ^Ui_Prop, base_cls: string) {
	if !p.present {
		p.present = true
		p.is_static = true
		p.static_val = base_cls
		p.raw_src = strings.concatenate({"\"", base_cls, "\""}, ctx.arena)
		return
	}
	if p.is_static {
		if len(p.static_val) == 0 {
			p.static_val = base_cls
		} else {
			p.static_val = strings.concatenate({base_cls, " ", p.static_val}, ctx.arena)
		}
		return
	}
	p.raw_src = strings.concatenate({"\"", base_cls, " \" ++ (", p.raw_src, ")"}, ctx.arena)
}

parse_ui_element :: proc(
	ctx: ^m.Context,
	ir: ^Ui_Comp_IR,
	call_ref: m.Node_Ref,
	tag: string,
	html_tag: string,
	is_void: bool,
	rec: m.Node_Ref,
	do_ref: m.Node_Ref,
	parent_path: string,
	sel_local: string,
	del_clicks: ^[dynamic]Delegated_Click,
) -> ^Ui_Node {
	nd := new(Ui_Node, ctx.arena)
	nd.kind = .Element
	nd.ast_ref = call_ref
	nd.src_loc = node_src_loc(ctx, call_ref)
	nd.debug_path = next_debug_path(ctx, ir, parent_path, tag)
	nd.tag = tag
	nd.html_tag = html_tag
	nd.is_void = is_void && html_tag != "span"
	nd.ec_idx = -1
	nd.id_prop = parse_prop(ctx, ir, rec, "id", sel_local)
	nd.class_prop = parse_prop(ctx, ir, rec, "class", sel_local)
	if tag == "vstack" {
		prepend_stack_class(ctx, &nd.class_prop, "flex flex-col")
	} else if tag == "hstack" {
		prepend_stack_class(ctx, &nd.class_prop, "flex flex-row")
	}
	nd.key_prop = parse_prop(ctx, ir, rec, "key", sel_local)
	nd.role_prop = parse_prop(ctx, ir, rec, "role", sel_local)
	nd.aria_prop = parse_prop(ctx, ir, rec, "ariaLabel", sel_local)
	nd.testid_prop = parse_prop(ctx, ir, rec, "testId", sel_local)
	nd.dataid_prop = parse_prop(ctx, ir, rec, "dataId", sel_local)
	nd.href_prop = parse_prop(ctx, ir, rec, "href", sel_local)
	nd.src_prop = parse_prop(ctx, ir, rec, "src", sel_local)
	nd.alt_prop = parse_prop(ctx, ir, rec, "alt", sel_local)
	nd.type_prop = parse_prop(ctx, ir, rec, "type", sel_local)
	nd.value_prop = parse_prop(ctx, ir, rec, "value", sel_local)
	nd.ph_prop = parse_prop(ctx, ir, rec, "placeholder", sel_local)
	nd.disabled_prop = parse_prop(ctx, ir, rec, "disabled", sel_local)
	nd.onclick_prop = parse_prop(ctx, ir, rec, "onClick", sel_local)
	nd.oninput_prop = parse_prop(ctx, ir, rec, "onInput", sel_local)
	nd.style_prop, nd.styles = parse_style_props(ctx, ir, rec, sel_local)
	if dec_ref, dok := find_record_field(ctx, rec, "decorative"); dok {
		nd.decorative = m.ast_kind(ctx, dec_ref) == .Lit_Bool && m.ast_get(ctx, dec_ref).int_val != 0
	}
	if nd.onclick_prop.present && del_clicks != nil {
		nd.ec_idx = len(del_clicks^)
		append(del_clicks, Delegated_Click{
			ec_idx      = nd.ec_idx,
			handler_ref = nd.onclick_prop.ref,
			raw_src     = nd.onclick_prop.raw_src,
			node_path   = nd.debug_path,
			src_loc     = nd.src_loc,
		})
	}
	if tag == "icon" {
		if nref, nok := find_record_field(ctx, rec, "name"); nok {
			tnd := new(Ui_Node, ctx.arena)
			tnd.kind = .Text
			tnd.ast_ref = nref
			tnd.src_loc = node_src_loc(ctx, nref)
			tnd.debug_path = next_debug_path(ctx, ir, nd.debug_path, "text")
			if m.ast_kind(ctx, nref) == .Lit_String {
				tnd.text_is_stat = true
				tnd.text_static = m.ast_text(ctx, nref)
				tnd.text_src = m.ast_node_source(ctx, nref)
			} else {
				tnd.text_src = m.ast_node_source(ctx, nref)
			}
			kids := make([]^Ui_Node, 1, ctx.arena)
			kids[0] = tnd
			nd.children = kids
		}
		return nd
	}
	if m.ast_valid(ctx, do_ref) {
		nd.children = parse_children_field(ctx, ir, do_ref, nd.debug_path, sel_local, del_clicks)
	} else if ch_ref, cok := find_record_field(ctx, rec, "children"); cok {
		nd.children = parse_children_field(ctx, ir, ch_ref, nd.debug_path, sel_local, del_clicks)
	}
	return nd
}

parse_children_field :: proc(
	ctx: ^m.Context,
	ir: ^Ui_Comp_IR,
	ch_ref: m.Node_Ref,
	parent_path: string,
	sel_local: string,
	del_clicks: ^[dynamic]Delegated_Click,
) -> []^Ui_Node {
	body, is_cb := unwrap_callback_body(ctx, ch_ref)
	if !is_cb || !m.ast_valid(ctx, body) {
		return nil
	}
	out := make([dynamic]^Ui_Node, ctx.arena)
	if m.ast_kind(ctx, body) == .Block {
		for s in m.ast_children(ctx, body) {
			if m.ast_kind(ctx, s) == .Lit_Unit {
				continue
			}
			if txt_arg, is_txt := match_emit_text_call(ctx, s); is_txt {
				append(&out, make_text_node(ctx, ir, txt_arg, parent_path, sel_local))
			} else if tv, tok := m.sema_node_type(ctx, s); tok && (tv.is_string || tv.name == "String") {
				append(&out, make_text_node(ctx, ir, s, parent_path, sel_local))
			} else if nd, ok := parse_ui_stmt(ctx, ir, s, parent_path, sel_local, del_clicks); ok {
				append(&out, nd)
			} else {
				append(&out, make_text_or_raw_node(ctx, ir, s, parent_path, sel_local))
			}
		}
		return out[:]
	}
	if m.ast_kind(ctx, body) == .Lit_Unit {
		return nil
	}
	if txt_arg, is_txt := match_emit_text_call(ctx, body); is_txt {
		append(&out, make_text_node(ctx, ir, txt_arg, parent_path, sel_local))
		return out[:]
	}
	if tv, tok := m.sema_node_type(ctx, body); tok && (tv.is_string || tv.name == "String") {
		append(&out, make_text_node(ctx, ir, body, parent_path, sel_local))
		return out[:]
	}
	if nd, ok := parse_ui_stmt(ctx, ir, body, parent_path, sel_local, del_clicks); ok {
		append(&out, nd)
		return out[:]
	}
	append(&out, make_text_node(ctx, ir, body, parent_path, sel_local))
	return out[:]
}

make_text_or_raw_node :: proc(
	ctx: ^m.Context,
	ir: ^Ui_Comp_IR,
	ref: m.Node_Ref,
	parent_path: string,
	sel_local: string,
) -> ^Ui_Node {
	k := m.ast_kind(ctx, ref)
	if k == .Lit_String || k == .String_Interp {
		return make_text_node(ctx, ir, ref, parent_path, sel_local)
	}
	nd := new(Ui_Node, ctx.arena)
	nd.kind = .Raw_Stmt
	nd.ast_ref = ref
	nd.src_loc = node_src_loc(ctx, ref)
	nd.raw_src = fold_style_merges_in_subtree_src(ctx, ref)
	return nd
}

make_text_node :: proc(
	ctx: ^m.Context,
	ir: ^Ui_Comp_IR,
	ref: m.Node_Ref,
	parent_path: string,
	sel_local: string,
) -> ^Ui_Node {
	nd := new(Ui_Node, ctx.arena)
	nd.kind = .Text
	nd.ast_ref = ref
	nd.src_loc = node_src_loc(ctx, ref)
	nd.debug_path = next_debug_path(ctx, ir, parent_path, "text")
	if m.ast_kind(ctx, ref) == .Lit_String {
		nd.text_is_stat = true
		nd.text_static = m.ast_text(ctx, ref)
		nd.text_src = m.ast_node_source(ctx, ref)
		return nd
	}
	nd.text_src = m.ast_node_source(ctx, ref)
	scan_expr_reactivity(ctx, ir, ref, &nd.text_reactive, &nd.erased_mask, sel_local)
	if nd.text_reactive {
		ir.uses_reactive = true
		ir.uses_reconcile = true
	}
	return nd
}

parse_ui_if :: proc(
	ctx: ^m.Context,
	ir: ^Ui_Comp_IR,
	ref: m.Node_Ref,
	parent_path: string,
	sel_local: string,
	del_clicks: ^[dynamic]Delegated_Click,
) -> ^Ui_Node {
	nd := new(Ui_Node, ctx.arena)
	nd.kind = .If_Branch
	nd.ast_ref = ref
	nd.src_loc = node_src_loc(ctx, ref)
	nd.debug_path = next_debug_path(ctx, ir, parent_path, "if")
	ch := m.ast_children(ctx, ref)
	if len(ch) >= 2 {
		nd.cond_ref = ch[0]
		nd.cond_src = m.ast_node_source(ctx, ch[0])
		scan_expr_reactivity(ctx, ir, ch[0], &nd.cond_reactive, &nd.erased_mask, sel_local)
		if nd.cond_reactive {
			ir.uses_reactive = true
			ir.uses_reconcile = true
		}
		nd.then_nodes = parse_branch_nodes(ctx, ir, ch[1], nd.debug_path, sel_local, del_clicks)
		if len(ch) >= 3 && m.ast_valid(ctx, ch[2]) {
			nd.else_nodes = parse_branch_nodes(ctx, ir, ch[2], nd.debug_path, sel_local, del_clicks)
		}
	}
	return nd
}

parse_ui_match :: proc(
	ctx: ^m.Context,
	ir: ^Ui_Comp_IR,
	ref: m.Node_Ref,
	parent_path: string,
	sel_local: string,
	del_clicks: ^[dynamic]Delegated_Click,
) -> ^Ui_Node {
	nd := new(Ui_Node, ctx.arena)
	nd.kind = .Match_Branch
	nd.ast_ref = ref
	nd.src_loc = node_src_loc(ctx, ref)
	nd.debug_path = next_debug_path(ctx, ir, parent_path, "match")
	ch := m.ast_children(ctx, ref)
	if len(ch) >= 1 {
		nd.match_scrut = m.ast_node_source(ctx, ch[0])
		scan_expr_reactivity(ctx, ir, ch[0], &nd.match_rx, &nd.erased_mask, sel_local)
		if nd.match_rx {
			ir.uses_reactive = true
			ir.uses_reconcile = true
			ir.uses_ui_effect = true
		}
		arms := make([dynamic]Match_Arm_IR, ctx.arena)
		for i := 1; i < len(ch); i += 1 {
			arm := ch[i]
			if !m.ast_valid(ctx, arm) || m.ast_kind(ctx, arm) != .Match_Arm {
				continue
			}
			ach := m.ast_children(ctx, arm)
			if len(ach) < 3 {
				continue
			}
			gsrc := ""
			if m.ast_valid(ctx, ach[1]) {
				gsrc = m.ast_node_source(ctx, ach[1])
				scan_expr_reactivity(ctx, ir, ach[1], &nd.match_rx, &nd.erased_mask, sel_local)
			}
			anodes := parse_branch_nodes(ctx, ir, ach[2], nd.debug_path, sel_local, del_clicks)
			append(&arms, Match_Arm_IR{
				pat_src   = m.ast_node_source(ctx, ach[0]),
				guard_src = gsrc,
				nodes     = anodes,
			})
		}
		nd.match_arms = arms[:]
	}
	return nd
}

parse_branch_nodes :: proc(
	ctx: ^m.Context,
	ir: ^Ui_Comp_IR,
	ref: m.Node_Ref,
	parent_path: string,
	sel_local: string,
	del_clicks: ^[dynamic]Delegated_Click,
) -> []^Ui_Node {
	out := make([dynamic]^Ui_Node, ctx.arena)
	if m.ast_kind(ctx, ref) == .Block {
		for s in m.ast_children(ctx, ref) {
			if m.ast_kind(ctx, s) == .Lit_Unit {
				continue
			}
			if nd, ok := parse_ui_stmt(ctx, ir, s, parent_path, sel_local, del_clicks); ok {
				append(&out, nd)
			} else if m.ast_kind(ctx, s) == .Lit_String || m.ast_kind(ctx, s) == .String_Interp {
				append(&out, make_text_node(ctx, ir, s, parent_path, sel_local))
			}
		}
	} else if nd, ok := parse_ui_stmt(ctx, ir, ref, parent_path, sel_local, del_clicks); ok {
		append(&out, nd)
	} else if m.ast_kind(ctx, ref) == .Lit_String || m.ast_kind(ctx, ref) == .String_Interp {
		append(&out, make_text_node(ctx, ir, ref, parent_path, sel_local))
	}
	return out[:]
}

detect_selector_assign :: proc(
	ctx: ^m.Context,
	ir: ^Ui_Comp_IR,
	stmt: m.Node_Ref,
	item_name: string,
) -> (Selector_Bind, bool) {
	if !m.ast_valid(ctx, stmt) || m.ast_kind(ctx, stmt) != .Assign {
		return {}, false
	}
	ch := m.ast_children(ctx, stmt)
	if len(ch) < 2 || m.ast_kind(ctx, ch[0]) != .Ident_Lower {
		return {}, false
	}
	rhs := ch[1]
	if m.ast_kind(ctx, rhs) != .Binary_Op || m.ast_get(ctx, rhs).aux_u32 != 3 {
		return {}, false
	}
	bch := m.ast_children(ctx, rhs)
	if len(bch) < 2 {
		return {}, false
	}
	l_src := m.ast_node_source(ctx, bch[0])
	r_src := m.ast_node_source(ctx, bch[1])
	l_has_item := expr_mentions_ident(l_src, item_name)
	r_has_item := expr_mentions_ident(r_src, item_name)
	if l_has_item == r_has_item {
		return {}, false
	}
	read_ref := bch[0] if !l_has_item else bch[1]
	key_src := r_src if !l_has_item else l_src
	rx := false
	em: u64 = 0
	scan_expr_reactivity(ctx, ir, read_ref, &rx, &em, "")
	if !rx {
		return {}, false
	}
	read_src := apply_service_hoists(ir, m.ast_node_source(ctx, read_ref), ctx.arena)
	return Selector_Bind{
		present    = true,
		local_name = m.ast_text(ctx, ch[0]),
		read_src   = read_src,
		key_src    = key_src,
		sel_var    = m.ident_hygienic(ctx, "sel"),
	}, true
}

expr_mentions_ident :: proc(src: string, ident: string) -> bool {
	if len(ident) == 0 || len(src) < len(ident) {
		return false
	}
	for i := 0; i + len(ident) <= len(src); i += 1 {
		if src[i : i + len(ident)] == ident {
			prev_ok := i == 0 || (!is_ident_char(src[i - 1]) && src[i - 1] != '.')
			next_ok := i + len(ident) == len(src) || !is_ident_char(src[i + len(ident)])
			if prev_ok && next_ok {
				return true
			}
		}
	}
	return false
}

unwrap_key_expr :: proc(ctx: ^m.Context, key_ref: m.Node_Ref, raw_src: string) -> string {
	if !m.ast_valid(ctx, key_ref) {
		return raw_src
	}
	if m.ast_kind(ctx, key_ref) == .String_Interp {
		ch := m.ast_children(ctx, key_ref)
		fmt_cnt := 0
		fmt_expr: m.Node_Ref = m.INVALID_NODE_REF
		non_empty_lit := false
		for c in ch {
			ck := m.ast_kind(ctx, c)
			if ck == .Lit_String {
				if len(m.ast_text(ctx, c)) > 0 {
					non_empty_lit = true
				}
			} else if ck == .Format_Part {
				fmt_cnt += 1
				fch := m.ast_children(ctx, c)
				if len(fch) >= 1 && !strings.contains(m.ast_text(ctx, c), ":") {
					fmt_expr = fch[0]
				}
			}
		}
		if fmt_cnt == 1 && !non_empty_lit && m.ast_valid(ctx, fmt_expr) {
			return m.ast_node_source(ctx, fmt_expr)
		}
	}
	return raw_src
}

parse_ui_for :: proc(
	ctx: ^m.Context,
	ir: ^Ui_Comp_IR,
	ref: m.Node_Ref,
	parent_path: string,
) -> ^Ui_Node {
	nd := new(Ui_Node, ctx.arena)
	nd.kind = .For_Loop
	nd.ast_ref = ref
	nd.src_loc = node_src_loc(ctx, ref)
	nd.debug_path = next_debug_path(ctx, ir, parent_path, "for")
	ch := m.ast_children(ctx, ref)
	if len(ch) < 3 {
		return nd
	}
	nd.item_name = m.ast_text(ctx, ch[0])
	if len(nd.item_name) == 0 {
		nd.item_name = m.ast_node_source(ctx, ch[0])
	}
	if lv, lok := m.sema_local_info(ctx, ch[0]); lok && len(lv.type_name) > 0 &&
		!strings.has_prefix(lv.type_name, "'") {
		nd.item_type = lv.type_name
	} else if tv, tok := m.sema_node_type(ctx, ch[1]); tok {
		if strings.has_prefix(tv.name, "List<") && strings.has_suffix(tv.name, ">") {
			nd.item_type = tv.name[5 : len(tv.name) - 1]
		} else if strings.has_prefix(tv.name, "Vector<") && strings.has_suffix(tv.name, ">") {
			nd.item_type = tv.name[7 : len(tv.name) - 1]
		}
	}
	nd.iter_ref = ch[1]
	nd.iter_src = m.ast_node_source(ctx, ch[1])
	scan_expr_reactivity(ctx, ir, ch[1], &nd.iter_reactive, &nd.erased_mask, "")
	if nd.iter_reactive {
		ir.uses_reactive = true
		ir.uses_reconcile = true
	}
	body := ch[2]
	stmts := m.ast_children(ctx, body) if m.ast_kind(ctx, body) == .Block else nil
	loop_stmts := make([dynamic]string, ctx.arena)
	del_clicks := make([dynamic]Delegated_Click, ctx.arena)
	sel_local := ""
	for s in stmts {
		if sb, sok := detect_selector_assign(ctx, ir, s, nd.item_name); sok && !nd.selector.present {
			nd.selector = sb
			sel_local = sb.local_name
			ir.uses_reactive = true
			ir.uses_reconcile = true
			continue
		}
		if tag, ht, iv, rec, do_ref, ok := match_ui_call(ctx, s); ok {
			nd.row_node = parse_ui_element(
				ctx, ir, s, tag, ht, iv, rec, do_ref, nd.debug_path, sel_local, &del_clicks,
			)
			if nd.row_node.key_prop.present {
				nd.has_key = true
				nd.key_expr = unwrap_key_expr(ctx, nd.row_node.key_prop.ref, nd.row_node.key_prop.raw_src)
			}
		} else if txt_arg, is_txt := match_emit_text_call(ctx, s); is_txt && nd.row_node == nil {
			nd.row_node = make_text_node(ctx, ir, txt_arg, nd.debug_path, sel_local)
		} else if m.ast_kind(ctx, s) == .Call && nd.row_node == nil {
			cnd := new(Ui_Node, ctx.arena)
			cnd^ = Ui_Node{
				kind       = .Comp_Call,
				ast_ref    = s,
				src_loc    = node_src_loc(ctx, s),
				debug_path = next_debug_path(ctx, ir, nd.debug_path, "comp"),
				raw_src    = fold_style_merges_in_subtree_src(ctx, s),
			}
			nd.row_node = cnd
		} else {
			append(&loop_stmts, fold_style_merges_in_subtree_src(ctx, s))
		}
	}
	nd.loop_stmts = loop_stmts[:]
	nd.del_clicks = del_clicks[:]
	return nd
}
