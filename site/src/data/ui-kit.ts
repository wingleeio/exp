export type UiKitCategory =
  | "Controls"
  | "Overlays"
  | "Menus & Selection"
  | "Disclosure & Layout"
  | "Forms & Inputs"
  | "Pickers & Media"
  | "Data & IDE";

export interface UiKitPrimitive {
  id: string;
  importPath: string;
  category: UiKitCategory;
  scope?: string;
  parts: string[];
  agentActions: string[];
  summary: string;
  badge?: {
    label: string;
    tone: "pure" | "effect" | "warning";
  };
}

export const UI_KIT_CATEGORIES: UiKitCategory[] = [
  "Controls",
  "Overlays",
  "Menus & Selection",
  "Disclosure & Layout",
  "Forms & Inputs",
  "Pickers & Media",
  "Data & IDE",
];

// Complete, 100% verified 58-primitive catalog mirrored from packages/exp_ui/kit/llms.txt
export const UI_KIT_PRIMITIVES: UiKitPrimitive[] = [
  // ============================================================================
  // Controls (10)
  // ============================================================================
  {
    id: "button",
    importPath: "exp/ui/kit/button",
    category: "Controls",
    parts: ["Root"],
    agentActions: ["press"],
    summary:
      "Accessible button with disabled, loading (aria-busy, data-loading), focusableWhenDisabled, and Space/Enter activation.",
  },
  {
    id: "toggle",
    importPath: "exp/ui/kit/toggle",
    category: "Controls",
    scope: "ToggleGroupScope",
    parts: ["Root", "ToggleGroup"],
    agentActions: ["toggle", "setPressed(pressed)"],
    summary:
      "Stateful aria-pressed / data-pressed toggle button with Single or Multiple ToggleGroup powered by RovingFocus.",
  },
  {
    id: "checkbox",
    importPath: "exp/ui/kit/checkbox",
    category: "Controls",
    scope: "CheckboxGroupScope",
    parts: ["Root", "Indicator", "CheckboxGroup"],
    agentActions: ["toggle", "setChecked(state)", "selectAll", "clear", "setValues(...)"],
    summary:
      "Tri-state checkbox (Unchecked | Checked | Indeterminate -> aria-checked=mixed), group select-all, and FieldScope/FormScope wiring.",
  },
  {
    id: "switch",
    importPath: "exp/ui/kit/switch",
    category: "Controls",
    parts: ["Root", "Thumb"],
    agentActions: ["toggle", "setChecked(checked)"],
    summary:
      "Binary role='switch' control with aria-checked, Space/Enter keyboard toggle, and automatic FieldScope/FormScope wiring.",
  },
  {
    id: "radio",
    importPath: "exp/ui/kit/radio",
    category: "Controls",
    scope: "RadioGroupScope",
    parts: ["Group", "Item", "Indicator"],
    agentActions: ["setValue(value)"],
    summary:
      "WAI-ARIA radiogroup and radio items with RovingFocus follow-focus selection and FieldScope/FormScope binding.",
  },
  {
    id: "segmented_control",
    importPath: "exp/ui/kit/segmented_control",
    category: "Controls",
    scope: "SegmentedScope",
    parts: ["Root", "Item", "Indicator"],
    agentActions: ["setValue(value)"],
    summary:
      "Single-select segmented bar with animated indicator slot and single-tab-stop RovingFocus navigation.",
  },
  {
    id: "slider",
    importPath: "exp/ui/kit/slider",
    category: "Controls",
    scope: "SliderScope",
    parts: ["Root", "Track", "Range", "Thumb"],
    agentActions: ["setValue(value, thumbIndex?)"],
    summary:
      "Single and multi-thumb range slider (role='slider') with min/max/step/largeStep and Arrow, PageUp/Down, Home/End keys.",
  },
  {
    id: "rating",
    importPath: "exp/ui/kit/rating",
    category: "Controls",
    scope: "RatingScope",
    parts: ["Root", "Item"],
    agentActions: ["setValue(value)", "clear"],
    summary:
      "Star/step rating selector supporting half-step precision, clearable resets, and Arrow/Home/End keyboard control.",
  },
  {
    id: "label",
    importPath: "exp/ui/kit/label",
    category: "Controls",
    parts: ["Root"],
    agentActions: [],
    summary:
      "Passive semantic <label for='...'> primitive providing deterministic accessible control association.",
  },
  {
    id: "separator",
    importPath: "exp/ui/kit/separator",
    category: "Controls",
    parts: ["Root"],
    agentActions: [],
    summary:
      "Semantic divider emitting role='separator' with aria-orientation (horizontal | vertical) or role='none' when decorative.",
  },

  // ============================================================================
  // Overlays (9)
  // ============================================================================
  {
    id: "dialog",
    importPath: "exp/ui/kit/dialog",
    category: "Overlays",
    scope: "DialogScope",
    parts: ["Root", "Trigger", "DetachedTrigger", "Backdrop", "Content", "Title", "Description", "Close"],
    agentActions: ["open", "close"],
    badge: { label: "openAsync", tone: "effect" },
    summary:
      "Modal/non-modal dialog with FocusScope Tab trap, DismissController, PresenceMachine, and openAsync() auto-closing on Async.onCancel.",
  },
  {
    id: "alert_dialog",
    importPath: "exp/ui/kit/alert_dialog",
    category: "Overlays",
    scope: "AlertDialogScope",
    parts: ["Root", "Trigger", "Backdrop", "Content", "Title", "Description", "Action", "Cancel"],
    agentActions: ["open", "cancel", "confirm"],
    badge: { label: "confirmAsync", tone: "effect" },
    summary:
      "Interruptive role='alertdialog' modal that blocks outside-click dismissal and places safe initial focus on Cancel.",
  },
  {
    id: "confirm",
    importPath: "exp/ui/kit/confirm",
    category: "Overlays",
    parts: ["Host"],
    agentActions: [],
    badge: { label: "Async", tone: "effect" },
    summary:
      "Imperative confirm(opts) -> ConfirmResult ! {Async} service backed by alert_dialog + OverlayManager with scope-cancel auto-dismiss.",
  },
  {
    id: "drawer",
    importPath: "exp/ui/kit/drawer",
    category: "Overlays",
    scope: "DrawerScope",
    parts: ["Root", "Trigger", "Backdrop", "Content", "Handle", "Title", "Description", "Close"],
    agentActions: ["open", "close", "snapTo(snapPoint)"],
    summary:
      "Edge sheet (Bottom | Top | Left | Right) with snap points, velocity swipe dismissal via DragState, FocusScope, and PresenceMachine.",
  },
  {
    id: "popover",
    importPath: "exp/ui/kit/popover",
    category: "Overlays",
    scope: "PopoverScope",
    parts: ["Root", "Trigger", "DetachedTrigger", "Anchor", "Content", "Arrow", "Title", "Description", "Close"],
    agentActions: ["open", "close"],
    summary:
      "Anchored floating overlay powered by solvePosition, adaptive Presentation.Auto -> Sheet fallback, and capture-safe DismissController.",
  },
  {
    id: "tooltip",
    importPath: "exp/ui/kit/tooltip",
    category: "Overlays",
    scope: "TooltipScope",
    parts: ["Group", "Root", "Trigger", "Content", "Arrow"],
    agentActions: ["open", "close"],
    summary:
      "Accessible role='tooltip' with TimerHost open/close delays, TooltipGroupScope warm-skip coordination, and Escape dismissal.",
  },
  {
    id: "hover_card",
    importPath: "exp/ui/kit/hover_card",
    category: "Overlays",
    scope: "HoverCardScope",
    parts: ["Root", "Trigger", "Content", "Arrow"],
    agentActions: ["open", "close"],
    summary:
      "Timed hover preview card backed by TimerHost, solvePosition placement, and DismissController without stealing focus.",
  },
  {
    id: "toast",
    importPath: "exp/ui/kit/toast",
    category: "Overlays",
    parts: ["Viewport"],
    agentActions: [],
    summary:
      "Accessible notification queue (Info | Success | Warning | Error) with TimerHost auto-dismiss and Polite/Assertive AnnouncerHost cues.",
  },
  {
    id: "overlays",
    importPath: "exp/ui/kit/overlays",
    category: "Overlays",
    scope: "OverlayStackScope",
    parts: ["OverlayHost", "renderOverlayHost"],
    agentActions: [],
    summary:
      "Central OverlayManager host rendering stacked imperative overlays and active toast viewport using ordinary EXP for loops.",
  },

  // ============================================================================
  // Menus & Selection (8)
  // ============================================================================
  {
    id: "menu",
    importPath: "exp/ui/kit/menu",
    category: "Menus & Selection",
    scope: "MenuScope",
    parts: ["Root", "Trigger", "ContextTrigger", "Content", "Group", "GroupLabel", "Item", "CheckboxItem", "RadioGroup", "RadioItem", "Separator", "Sub", "SubTrigger", "SubContent"],
    agentActions: ["open", "close", "activateItem(value)"],
    summary:
      "Dropdown and context menus with nested MenuSubScope submenus, checkbox/radio items, Arrow navigation, and TypeaheadBuffer.",
  },
  {
    id: "menubar",
    importPath: "exp/ui/kit/menubar",
    category: "Menus & Selection",
    scope: "MenubarScope",
    parts: ["Root", "Menu", "Trigger", "Content", "Item"],
    agentActions: ["openMenu(id)", "close"],
    summary:
      "Desktop application role='menubar' with horizontal ArrowLeft/Right menu switching and vertical navigation inside open menus.",
  },
  {
    id: "trigger_menu",
    importPath: "exp/ui/kit/trigger_menu",
    category: "Menus & Selection",
    scope: "TriggerMenuScope",
    parts: ["Root", "Input", "Content", "Item", "Empty"],
    agentActions: ["selectSuggestion(value)", "close"],
    summary:
      "Inline @mention and /command caret trigger detector with fuzzy filtering and deterministic TriggerInsertion replacement.",
  },
  {
    id: "select",
    importPath: "exp/ui/kit/select",
    category: "Menus & Selection",
    scope: "SelectScope",
    parts: ["Root", "Trigger", "Value", "Content", "Group", "GroupLabel", "Item", "ItemIndicator"],
    agentActions: ["open", "close", "setValue(value)", "clear"],
    summary:
      "Single/multi select with TypeaheadBuffer, solvePosition + Auto -> Sheet fallback, disabled skipping, and FieldScope wiring.",
  },
  {
    id: "combobox",
    importPath: "exp/ui/kit/combobox",
    category: "Menus & Selection",
    scope: "ComboboxScope",
    parts: ["Root", "Input", "Trigger", "Clear", "Content", "Group", "GroupLabel", "Item", "Empty"],
    agentActions: ["setQuery(query)", "select(value)", "clear", "open", "close"],
    summary:
      "Searchable single/multi select integrating textMatch ranking, AsyncOptionsState<T> loading, and FieldScope wiring.",
  },
  {
    id: "autocomplete",
    importPath: "exp/ui/kit/autocomplete",
    category: "Menus & Selection",
    scope: "AutocompleteScope",
    parts: ["Root", "Input", "Content", "Item", "Empty"],
    agentActions: ["setValue(value)", "selectSuggestion(value)"],
    summary:
      "Free-form text input paired with ranked textMatch suggestions and inline completion without forcing closed-set selection.",
  },
  {
    id: "listbox",
    importPath: "exp/ui/kit/listbox",
    category: "Menus & Selection",
    scope: "ListboxScope",
    parts: ["Root", "Group", "GroupLabel", "Option"],
    agentActions: ["select(value)", "toggle(value)", "clear"],
    summary:
      "Standalone role='listbox' built directly on SelectionModel (single, multi, Shift-range) and TypeaheadBuffer.",
  },
  {
    id: "command",
    importPath: "exp/ui/kit/command",
    category: "Menus & Selection",
    scope: "CommandScope",
    parts: ["Root", "Input", "List", "Page", "Group", "Item", "Empty"],
    agentActions: ["setQuery(query)", "runCommand(id)", "pushPage(page)", "popPage"],
    summary:
      "Command palette with textMatch scoring, nested pushPage/popPage navigation stack, and keyboard execution.",
  },

  // ============================================================================
  // Disclosure & Layout (9)
  // ============================================================================
  {
    id: "accordion",
    importPath: "exp/ui/kit/accordion",
    category: "Disclosure & Layout",
    scope: "AccordionScope",
    parts: ["Root", "Item", "Header", "Trigger", "Content"],
    agentActions: ["toggle(value)", "expand(value)", "collapse(value)"],
    summary:
      "Single or multiple collapsible sections with PresenceMachine transitions and Arrow/Home/End trigger navigation.",
  },
  {
    id: "collapsible",
    importPath: "exp/ui/kit/collapsible",
    category: "Disclosure & Layout",
    scope: "CollapsibleScope",
    parts: ["Root", "Trigger", "Content"],
    agentActions: ["toggle", "open", "close"],
    summary:
      "Single disclosure panel coordinating aria-expanded, aria-controls, and PresenceMachine enter/exit phases.",
  },
  {
    id: "tabs",
    importPath: "exp/ui/kit/tabs",
    category: "Disclosure & Layout",
    scope: "TabsScope",
    parts: ["Root", "List", "Trigger", "Indicator", "Content"],
    agentActions: ["setValue(value)"],
    summary:
      "WAI-ARIA tablist/tab/tabpanel supporting horizontal/vertical RovingFocus and Automatic or Manual activation.",
  },
  {
    id: "navigation_menu",
    importPath: "exp/ui/kit/navigation_menu",
    category: "Disclosure & Layout",
    scope: "NavMenuScope",
    parts: ["Root", "List", "Item", "Trigger", "Content", "Link", "Viewport", "Indicator"],
    agentActions: ["openItem(id)", "close"],
    summary:
      "Site navigation bar with timed hover/focus content panels, shared Viewport geometry, and Escape dismissal.",
  },
  {
    id: "toolbar",
    importPath: "exp/ui/kit/toolbar",
    category: "Disclosure & Layout",
    scope: "ToolbarScope",
    parts: ["Root", "Button", "Link", "Separator", "Group"],
    agentActions: ["focusNext", "focusPrev", "focusFirst", "focusLast", "press"],
    summary:
      "Accessible role='toolbar' with single-tab-stop RovingFocus spanning toolbar buttons, links, and grouped controls.",
  },
  {
    id: "resizable",
    importPath: "exp/ui/kit/resizable",
    category: "Disclosure & Layout",
    scope: "ResizableScope",
    parts: ["Group", "Panel", "Handle"],
    agentActions: ["resize(panelId, size)", "collapse(panelId)", "expand(panelId)"],
    summary:
      "Multi-pane split layout with min/max constraints, collapsible panes, and role='separator' drag + keyboard resizing.",
  },
  {
    id: "scroll_area",
    importPath: "exp/ui/kit/scroll_area",
    category: "Disclosure & Layout",
    scope: "ScrollAreaScope",
    parts: ["Root", "Viewport", "Scrollbar", "Thumb", "Corner"],
    agentActions: ["scrollToTop", "scrollToBottom"],
    summary:
      "Portable scroll offset, viewport/content geometry, thumb ratio calculations, and programmatic scroll-to helpers.",
  },
  {
    id: "pagination",
    importPath: "exp/ui/kit/pagination",
    category: "Disclosure & Layout",
    scope: "PaginationScope",
    parts: ["Root", "Prev", "Next", "Item", "Ellipsis"],
    agentActions: ["goToPage(page)", "next", "prev"],
    summary:
      "Constant-width ellipsis range math (computePageRange), aria-current='page', and first/last/prev/next clamping.",
  },
  {
    id: "carousel",
    importPath: "exp/ui/kit/carousel",
    category: "Disclosure & Layout",
    scope: "CarouselScope",
    parts: ["Root", "Viewport", "Slide", "Prev", "Next", "Dots", "Dot"],
    agentActions: ["next", "prev", "goTo(index)"],
    summary:
      "Loop/clamp slide carousel with aria-roledescription='carousel', RTL arrows, and TimerHost autoPlay pausing on prefersReducedMotion().",
  },

  // ============================================================================
  // Forms & Inputs (9)
  // ============================================================================
  {
    id: "form",
    importPath: "exp/ui/kit/form",
    category: "Forms & Inputs",
    scope: "FormScope",
    parts: ["Root", "Submit"],
    agentActions: ["setField(name, value)", "submit", "reset", "press"],
    summary:
      "Reactive values/errors/submitting/dirty/touched signals, validate hook (binds directly to exp/schema), submitWith, and markSensitiveField.",
  },
  {
    id: "field",
    importPath: "exp/ui/kit/field",
    category: "Forms & Inputs",
    scope: "FieldScope",
    parts: ["Root", "Label", "Description", "Error"],
    agentActions: [],
    summary:
      "Auto-wires deterministic controlId/labelId/descId/errorId, aria-labelledby, aria-describedby, aria-invalid, and enclosing FormScope.",
  },
  {
    id: "input",
    importPath: "exp/ui/kit/input",
    category: "Forms & Inputs",
    parts: ["Root"],
    agentActions: ["setValue(value)", "clear"],
    summary:
      "Single-line text input with clearable Escape handling, FieldScope/FormScope wiring, and auto-sensitive redaction when type='password'.",
  },
  {
    id: "textarea",
    importPath: "exp/ui/kit/textarea",
    category: "Forms & Inputs",
    parts: ["Root"],
    agentActions: ["setValue(value)", "clear"],
    summary:
      "Multiline aria-multiline='true' input with computeRows auto-grow, optional Enter/ModEnter submitShortcut, and sensitive: Bool.",
  },
  {
    id: "number_input",
    importPath: "exp/ui/kit/number_input",
    category: "Forms & Inputs",
    scope: "NumberInputScope",
    parts: ["Root", "Input", "Increment", "Decrement", "Scrubber"],
    agentActions: ["setValue(value)", "increment", "decrement"],
    summary:
      "Spinbutton input with min/max/step/largeStep/smallStep, Arrow/Shift/Alt/Page/Home/End stepping, clamp-on-blur, and Scrubber.",
  },
  {
    id: "password_input",
    importPath: "exp/ui/kit/password_input",
    category: "Forms & Inputs",
    scope: "PasswordScope",
    parts: ["Root", "Input", "Toggle", "StrengthMeter"],
    agentActions: ["setValue(value)", "toggleVisibility"],
    badge: { label: "[REDACTED]", tone: "warning" },
    summary:
      "ALWAYS sensitive: true (hardcoded). Visibility toggle & strength meter with strict [REDACTED] masking across snapshots, traces, and forms.",
  },
  {
    id: "otp_input",
    importPath: "exp/ui/kit/otp_input",
    category: "Forms & Inputs",
    scope: "OtpScope",
    parts: ["Root", "Group", "Slot", "Separator"],
    agentActions: ["setCode(code)", "clear"],
    badge: { label: "Sensitive default", tone: "warning" },
    summary:
      "N-slot verification code input (sensitive: true by default) with auto-advance, Backspace rewind, full-code paste, and onComplete.",
  },
  {
    id: "file_input",
    importPath: "exp/ui/kit/file_input",
    category: "Forms & Inputs",
    scope: "FileInputScope",
    parts: ["Root", "Dropzone", "Trigger", "List", "Item", "ItemRemove"],
    agentActions: ["addFiles(files...)", "removeFile(fileId)", "clear"],
    summary:
      "Dropzone & file queue validating maxFiles, maxSizeBytes, and acceptTypes (MIME/wildcard/.ext) with RovingFocus file list.",
  },
  {
    id: "token_input",
    importPath: "exp/ui/kit/token_input",
    category: "Forms & Inputs",
    scope: "TokenInputScope",
    parts: ["Root", "Token", "TokenRemove", "Input"],
    agentActions: ["addToken(label, kind?)", "removeToken(id)", "setInput(text)", "clear"],
    summary:
      "Editable text + removable chip tokens with duplicate guard, two-step Backspace deletion, and ArrowLeft/Right token navigation.",
  },

  // ============================================================================
  // Pickers & Media (10)
  // ============================================================================
  {
    id: "date_input",
    importPath: "exp/ui/kit/date_input",
    category: "Pickers & Media",
    scope: "DateInputScope",
    parts: ["Root", "Segment"],
    agentActions: ["setDate(isoDate)"],
    summary:
      "Pure Gregorian math (Ymd | Mdy | Dmy) locale-ordered spinbutton segments with ArrowUp/Down clamping and numeric entry.",
  },
  {
    id: "time_input",
    importPath: "exp/ui/kit/time_input",
    category: "Pickers & Media",
    scope: "TimeInputScope",
    parts: ["Root", "Segment"],
    agentActions: ["setTime(time)"],
    summary:
      "12h/24h ClockTime segmented spinbutton with optional seconds, AM/PM keyboard toggle (a/p), and ArrowUp/Down wrap.",
  },
  {
    id: "calendar",
    importPath: "exp/ui/kit/calendar",
    category: "Pickers & Media",
    scope: "CalendarScope",
    parts: ["Root", "Header", "PrevButton", "NextButton", "Heading", "Grid", "Cell"],
    agentActions: ["selectDate(isoDate)", "nextMonth", "prevMonth"],
    summary:
      "6x7 Gregorian grid supporting Single, Multiple, and Range modes, Arrow/PageUp/Down/Home/End navigation, and min/max/disabled dates.",
  },
  {
    id: "date_picker",
    importPath: "exp/ui/kit/date_picker",
    category: "Pickers & Media",
    scope: "DatePickerScope",
    parts: ["Root", "Input", "Trigger", "Content", "Clear"],
    agentActions: ["open", "close", "setDate(isoDate)", "clear"],
    summary:
      "Composes date_input + calendar + adaptive overlay (Presentation.Auto -> Sheet), PresenceMachine, and Single/Range FieldScope wiring.",
  },
  {
    id: "color_picker",
    importPath: "exp/ui/kit/color_picker",
    category: "Pickers & Media",
    scope: "ColorPickerScope",
    parts: ["Root", "Area", "AreaThumb", "HueSlider", "AlphaSlider", "Input", "Swatch"],
    agentActions: ["setHex(hex)", "setHsva(h, s, v, a?)"],
    summary:
      "2D saturation/value area (drag + Shift 10x keyboard step), hue/alpha sliders, pure RGBA/HSVA/HSL/Hex math, and preset swatches.",
  },
  {
    id: "avatar",
    importPath: "exp/ui/kit/avatar",
    category: "Pickers & Media",
    scope: "AvatarScope",
    parts: ["Root", "Image", "Fallback"],
    agentActions: [],
    summary:
      "Loading-aware avatar (Idle | Loading | Loaded | Error) with TimerHost delayMs to eliminate fallback flicker on fast loads.",
  },
  {
    id: "image",
    importPath: "exp/ui/kit/image",
    category: "Pickers & Media",
    scope: "ImageScope",
    parts: ["Root", "Fallback"],
    agentActions: [],
    badge: { label: "A11y strict", tone: "pure" },
    summary:
      "Load-status image with retry()/reset() and explicit alt or decorative: true contract (never fabricates fake alt text).",
  },
  {
    id: "image_cropper",
    importPath: "exp/ui/kit/image_cropper",
    category: "Pickers & Media",
    scope: "CropperScope",
    parts: ["Root", "Canvas", "Selection", "Handle"],
    agentActions: ["setCrop(x, y, width, height)", "setZoom(zoom)", "reset"],
    summary:
      "8-handle clamped crop selection with optional aspectRatio lock, pan/zoom bounds, and Arrow + Shift (10px) keyboard nudge.",
  },
  {
    id: "progress",
    importPath: "exp/ui/kit/progress",
    category: "Pickers & Media",
    scope: "ProgressScope",
    parts: ["Root", "Track", "Indicator"],
    agentActions: [],
    badge: { label: "A11y strict", tone: "pure" },
    summary:
      "Read-only role='progressbar' taking value: Option<Float>; strictly omits aria-valuenow while indeterminate (None).",
  },
  {
    id: "meter",
    importPath: "exp/ui/kit/meter",
    category: "Pickers & Media",
    scope: "MeterScope",
    parts: ["Root", "Track", "Indicator"],
    agentActions: [],
    summary:
      "Read-only role='meter' implementing exact HTML <meter> optimum-zone classification (Optimal | Suboptimal | EvenLessOptimal).",
  },

  // ============================================================================
  // Data & IDE (3)
  // ============================================================================
  {
    id: "tree",
    importPath: "exp/ui/kit/tree",
    category: "Data & IDE",
    scope: "TreeScope",
    parts: ["Root", "Item", "Branch", "BranchTrigger", "BranchContent"],
    agentActions: ["expand(id)", "collapse(id)", "select(id)"],
    summary:
      "Full WAI-ARIA TreeView with flattenVisibleTree, ArrowRight expand/descend, ArrowLeft collapse/parent, TypeaheadBuffer, and multi-select.",
  },
  {
    id: "timeline",
    importPath: "exp/ui/kit/timeline",
    category: "Data & IDE",
    scope: "TimelineScope",
    parts: ["Root", "Item", "Dot", "Connector", "Content"],
    agentActions: ["focusItem(id)"],
    summary:
      "Ordered activity/changelog/order feed with Complete/Current/Upcoming states, aria-current='step', and RovingFocus navigation.",
  },
  {
    id: "waterfall",
    importPath: "exp/ui/kit/waterfall",
    category: "Data & IDE",
    scope: "WaterfallScope",
    parts: ["Root", "Axis", "Row", "Bar", "Detail"],
    agentActions: ["expand(spanId)", "collapse(spanId)", "selectSpan(spanId)"],
    summary:
      "Request/trace span waterfall on shared [minStartMs, maxEndMs] axis with expandable child spans, tree keyboard nav, and time-range zoom.",
  },
];
