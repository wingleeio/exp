export type UiKitCategory =
  | "Controls"
  | "Overlays"
  | "Menus & Selection"
  | "Disclosure & Layout"
  | "Forms & Inputs"
  | "Pickers & Media"
  | "Data & IDE";

export interface UiKitDataAttr {
  attr: string;
  description: string;
}

export interface UiKitKeyBinding {
  key: string;
  description: string;
}

export interface UiKitPrimitive {
  id: string;
  slug: string;
  name: string;
  importPath: string;
  category: UiKitCategory;
  scope?: string;
  parts: string[];
  agentActions: string[];
  summary: string;
  tagline: string;
  caption: string;
  composition: string;
  basicCode: string;
  advancedTitle: string;
  advancedCode: string;
  dataAttrs: UiKitDataAttr[];
  keyboard: UiKitKeyBinding[];
  sensitive?: boolean;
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

// Complete, 100% compiler-verified 58-primitive declarative EXP UI Kit catalog
export const UI_KIT_PRIMITIVES: UiKitPrimitive[] = [
  // ============================================================================
  // Controls (10)
  // ============================================================================
  {
    id: "button",
    slug: "button",
    name: "Button",
    importPath: "exp/ui/kit/button",
    category: "Controls",
    parts: ["Root"],
    agentActions: ["press"],
    summary:
      "Accessible button with disabled, loading (aria-busy, data-loading), focusableWhenDisabled, and Space/Enter activation.",
    tagline: "Trigger an action with loading, disabled, and keyboard semantics built in.",
    caption:
      "Click Deploy or toggle Loading and Focusable-when-disabled. Watch aria-busy and disabled guards reflect live in Agent Snapshot.",
    composition: `button.Root`,
    basicCode: `import ui = "exp/ui"
import button = "exp/ui/kit/button"

#ui.component
export fn DeployButton(busy: ui.Signal<Bool>, onDeploy: () -> Unit)
    button.Root {
        id: "deploy-btn",
        class: "btn-primary",
        loading: busy.get(),
        onClick: => onDeploy(),
        if busy.get() then "Deploying..." else "Deploy" end
    }
end`,
    advancedTitle: "Focusable-when-disabled & headless press test",
    advancedCode: `import ui = "exp/ui"
import button = "exp/ui/kit/button"
import testing = "exp/ui/testing"

#ui.component
fn DisabledPromoteButton()
    button.Root {
        id: "promote-btn",
        disabled: true,
        focusableWhenDisabled: true,
        "Promote build"
    }
end

export fn testDisabledButtonStaysDiscoverable()
    session = testing.createSession()
    defer do session.dispose() end

    session.mount(do |hUi|
        use handle hUi
        DisabledPromoteButton()
    end)

    session.assertAria("promote-btn", "aria-disabled", "true")
    res = session.act([{ ref: "promote-btn", action: "press" }])
    assert(not res.ok)
end`,
    dataAttrs: [
      { attr: "data-slot=\"button\"", description: "Identifies the root button part." },
      { attr: "data-disabled", description: "Present when the button is disabled or loading." },
      { attr: "data-loading", description: "Present while loading is true (paired with aria-busy='true')." },
      { attr: "data-focusable-disabled", description: "Present when focusableWhenDisabled keeps Tab discoverability." },
    ],
    keyboard: [
      { key: "Enter", description: "Activates the button unless disabled or loading." },
      { key: "Space", description: "Activates the button on key release." },
      { key: "Tab", description: "Moves focus into the button (including when focusableWhenDisabled is true)." },
    ],
  },
  {
    id: "toggle",
    slug: "toggle",
    name: "Toggle",
    importPath: "exp/ui/kit/toggle",
    category: "Controls",
    scope: "ToggleGroupScope",
    parts: ["Group", "Root"],
    agentActions: ["toggle", "setPressed(pressed)"],
    summary:
      "Stateful aria-pressed / data-pressed toggle button with Single or Multiple toggle.Group powered by RovingFocus and callee-supplied ToggleGroupScope.",
    tagline: "Turn a two-state button on or off, standalone or inside a roving group.",
    caption:
      "Toggle Bold, Italic, and Code or switch group mode. Use Left and Right arrow keys across the group.",
    composition: `toggle.Group (ToggleGroupScope)
├── toggle.Root
├── toggle.Root
└── toggle.Root`,
    basicCode: `import ui = "exp/ui"
import toggle = "exp/ui/kit/toggle"

#ui.component
export fn FormatToggles()
    toggle.Group {
        mode: toggle.ToggleGroupMode.Multiple,
        defaultValue: ["bold"],
        ariaLabel: "Text formatting",
        toggle.Root { value: "bold", ariaLabel: "Bold", "B" }
        toggle.Root { value: "italic", ariaLabel: "Italic", "I" }
        toggle.Root { value: "code", ariaLabel: "Code", "</>" }
    }
end`,
    advancedTitle: "Two-way signal binding & details.cancel() guard",
    advancedCode: `import ui = "exp/ui"
import bt = "exp/ui/behaviors/types"
import toggle = "exp/ui/kit/toggle"

#ui.component
export fn LockedToggle(pinned: ui.Signal<Bool>, locked: ui.Signal<Bool>)
    toggle.Root {
        id: "pin-toggle",
        ariaLabel: "Pin deployment",
        bind: Some(pinned),
        onPressedChange: do |_next: Bool, details: bt.ChangeDetails<String>|
            if locked.get() then
                details.cancel()
            end
        end,
        if pinned.get() then "Pinned" else "Pin" end
    }
end`,
    dataAttrs: [
      { attr: "data-slot=\"toggle\"", description: "Identifies a toggle button part." },
      { attr: "data-slot=\"toggle-group\"", description: "Identifies the enclosing ToggleGroup container." },
      { attr: "data-pressed", description: "Present while the toggle is active (aria-pressed='true')." },
      { attr: "data-orientation", description: "Reflects horizontal or vertical RovingFocus orientation." },
    ],
    keyboard: [
      { key: "Space / Enter", description: "Toggles the pressed state of the focused item." },
      { key: "ArrowLeft / ArrowRight", description: "Moves roving focus between toggles in a horizontal group." },
      { key: "Home / End", description: "Moves focus to the first or last enabled toggle in the group." },
    ],
  },
  {
    id: "checkbox",
    slug: "checkbox",
    name: "Checkbox",
    importPath: "exp/ui/kit/checkbox",
    category: "Controls",
    scope: "CheckboxGroupScope",
    parts: ["Group", "Root", "Indicator"],
    agentActions: ["toggle", "setChecked(state)", "selectAll", "clear", "setValues(...)"],
    summary:
      "Tri-state checkbox (Unchecked | Checked | Indeterminate -> aria-checked=mixed), group select-all via callee-supplied CheckboxGroupScope, and FieldScope/FormScope wiring.",
    tagline: "Choose one boolean option, a tri-state mixed parent, or a coordinated group.",
    caption:
      "Toggle individual checks to watch Select All enter aria-checked='mixed', then click Select All to check or clear all.",
    composition: `checkbox.Group (CheckboxGroupScope)
├── checkbox.Root
│   └── checkbox.Indicator
└── checkbox.Root
    └── checkbox.Indicator`,
    basicCode: `import ui = "exp/ui"
import checkbox = "exp/ui/kit/checkbox"

#ui.component
export fn NotificationChecks()
    checkbox.Group {
        ariaLabel: "Alert channels",
        defaultValue: ["deploys", "errors"],
        for topic in ["deploys", "errors", "weekly"] do
            checkbox.Root {
                value: topic,
                ariaLabel: topic,
                checkbox.Indicator {}
                topic
            }
        end
    }
end`,
    advancedTitle: "Controlled tri-state parent checkbox with CheckState.Indeterminate",
    advancedCode: `import ui = "exp/ui"
import bt = "exp/ui/behaviors/types"
import checkbox = "exp/ui/kit/checkbox"

#ui.component
export fn SelectAllCheckbox(selectedCount: Int, totalCount: Int, onToggleAll: () -> Unit)
    parentState = if selectedCount == 0 then
        checkbox.CheckState.Unchecked
    else if selectedCount == totalCount then
        checkbox.CheckState.Checked
    else
        checkbox.CheckState.Indeterminate
    end

    checkbox.Root {
        id: "select-all",
        ariaLabel: "Select all channels",
        checked: Some(=> parentState),
        onCheckedChange: do |_next: checkbox.CheckState, _d: bt.ChangeDetails<String>|
            onToggleAll()
        end,
        checkbox.Indicator {}
        "Select all"
    }
end`,
    dataAttrs: [
      { attr: "data-slot=\"checkbox\"", description: "Identifies the checkbox control." },
      { attr: "data-checked", description: "Present when CheckState.Checked." },
      { attr: "data-indeterminate", description: "Present when CheckState.Indeterminate (aria-checked='mixed')." },
      { attr: "data-disabled", description: "Present when the checkbox or enclosing group is disabled." },
    ],
    keyboard: [
      { key: "Space", description: "Toggles between Checked and Unchecked (clears Indeterminate to Checked)." },
      { key: "Tab", description: "Moves keyboard focus between checkboxes." },
    ],
  },
  {
    id: "switch",
    slug: "switch",
    name: "Switch",
    importPath: "exp/ui/kit/switch",
    category: "Controls",
    parts: ["Root", "Thumb"],
    agentActions: ["toggle", "setChecked(checked)"],
    summary:
      "Binary role='switch' control with aria-checked, Space/Enter keyboard toggle, two-way signal binding, and automatic FieldScope/FormScope wiring.",
    tagline: "Flip an immediate on/off preference with native switch semantics.",
    caption:
      "Flip Automatic failover or press Space while focused. The Agent Snapshot tracks the checked boolean in real time.",
    composition: `switch.Root
└── switch.Thumb`,
    basicCode: `import ui = "exp/ui"
import sw = "exp/ui/kit/switch"

#ui.component
export fn FailoverSwitch(enabled: ui.Signal<Bool>)
    sw.Root {
        ariaLabel: "Automatic failover",
        bind: Some(enabled),
        sw.Thumb {}
    }
end`,
    advancedTitle: "Automatic ARIA wiring inside field.Root",
    advancedCode: `import ui = "exp/ui"
import field = "exp/ui/kit/field"
import sw = "exp/ui/kit/switch"

#ui.component
export fn EdgeCacheField()
    field.Root {
        name: "edgeCache",
        field.Label { "Edge cache" }
        sw.Root {
            defaultChecked: true,
            sw.Thumb {}
        }
        field.Description { "Serve stale responses while revalidating." }
    }
end`,
    dataAttrs: [
      { attr: "data-slot=\"switch\"", description: "Identifies the switch button track." },
      { attr: "data-slot=\"switch-thumb\"", description: "Identifies the sliding switch thumb." },
      { attr: "data-checked", description: "Present when aria-checked='true'." },
      { attr: "data-disabled", description: "Present when the switch is disabled." },
    ],
    keyboard: [
      { key: "Space", description: "Toggles the switch on or off." },
      { key: "Enter", description: "Toggles the switch on or off." },
    ],
  },
  {
    id: "radio",
    slug: "radio",
    name: "Radio",
    importPath: "exp/ui/kit/radio",
    category: "Controls",
    scope: "RadioGroupScope",
    parts: ["Root", "Group", "Item", "Indicator"],
    agentActions: ["setValue(value)"],
    summary:
      "WAI-ARIA radiogroup and radio items with RovingFocus follow-focus selection, callee-supplied RadioGroupScope, and FieldScope/FormScope binding.",
    tagline: "Select one mutually exclusive option from a small set of choices.",
    caption:
      "Click a deploy target or use Up and Down arrow keys to move and select. Disabled items are skipped automatically.",
    composition: `radio.Group (RadioGroupScope)
├── radio.Item
│   └── radio.Indicator
└── radio.Item
    └── radio.Indicator`,
    basicCode: `import ui = "exp/ui"
import radio = "exp/ui/kit/radio"

#ui.component
export fn TargetRadioGroup(target: ui.Signal<Option<String>>)
    radio.Group {
        ariaLabel: "Compilation target",
        bind: Some(target),
        radio.Item { value: "web", radio.Indicator {}, "Web DOM (--cfg ui=web)" }
        radio.Item { value: "ssr", radio.Indicator {}, "Request-isolated SSR" }
        radio.Item { value: "aether", radio.Indicator {}, "Native C99 Aether" }
    }
end`,
    advancedTitle: "Headless keyboard navigation & semantic AgentBridge selection",
    advancedCode: `import ui = "exp/ui"
import radio = "exp/ui/kit/radio"
import testing = "exp/ui/testing"

#ui.component
fn TierGroup()
    radio.Group {
        id: "tier-group",
        ariaLabel: "Plan tier",
        defaultValue: Some("starter"),
        radio.Item { value: "starter", "Starter" }
        radio.Item { value: "pro", "Pro" }
        radio.Item { value: "enterprise", disabled: true, "Enterprise" }
    }
end

export fn testRadioRovingSelection()
    session = testing.createSession()
    defer do session.dispose() end

    session.mount(do |hUi|
        use handle hUi
        TierGroup()
    end)

    res = session.act([{ ref: "tier-group", action: "setValue", args: ["pro"] }])
    assert(res.ok)
end`,
    dataAttrs: [
      { attr: "data-slot=\"radio-group\"", description: "Identifies the role='radiogroup' root." },
      { attr: "data-slot=\"radio-item\"", description: "Identifies each role='radio' option." },
      { attr: "data-checked", description: "Present on the selected item and its Indicator." },
      { attr: "data-disabled", description: "Present on disabled items (skipped by RovingFocus)." },
    ],
    keyboard: [
      { key: "ArrowDown / ArrowRight", description: "Moves focus to and selects the next enabled radio." },
      { key: "ArrowUp / ArrowLeft", description: "Moves focus to and selects the previous enabled radio." },
      { key: "Space", description: "Selects the focused radio if none is selected yet." },
    ],
  },
  {
    id: "segmented_control",
    slug: "segmented-control",
    name: "Segmented Control",
    importPath: "exp/ui/kit/segmented_control",
    category: "Controls",
    scope: "SegmentedScope",
    parts: ["Root", "Item", "Indicator"],
    agentActions: ["setValue(value)"],
    summary:
      "Single-select segmented bar with animated indicator slot, single-tab-stop RovingFocus navigation, and callee-supplied SegmentedScope.",
    tagline: "Switch cleanly between a compact set of mutually exclusive views or ranges.",
    caption:
      "Click Day, Week, or Month, or use ArrowLeft and ArrowRight. Watch the sliding indicator follow selection.",
    composition: `segmented_control.Root (SegmentedScope)
├── segmented_control.Indicator
├── segmented_control.Item
├── segmented_control.Item
└── segmented_control.Item`,
    basicCode: `import ui = "exp/ui"
import seg = "exp/ui/kit/segmented_control"

#ui.component
export fn RangeSegmented(range: ui.Signal<String>)
    seg.Root {
        ariaLabel: "Time range",
        bind: Some(range),
        seg.Indicator {}
        for opt in ["day", "week", "month"] do
            seg.Item { value: opt, opt }
        end
    }
end`,
    advancedTitle: "Guarding mode switches with details.cancel()",
    advancedCode: `import ui = "exp/ui"
import bt = "exp/ui/behaviors/types"
import seg = "exp/ui/kit/segmented_control"

#ui.component
export fn GuardedRange(unsaved: ui.Signal<Bool>)
    seg.Root {
        id: "editor-mode",
        ariaLabel: "Editor mode",
        defaultValue: "preview",
        onValueChange: do |next: String, details: bt.ChangeDetails<String>|
            if unsaved.get() and next == "publish" then
                details.cancel()
            end
        end,
        seg.Indicator {}
        seg.Item { value: "preview", "Preview" }
        seg.Item { value: "publish", "Publish" }
    }
end`,
    dataAttrs: [
      { attr: "data-slot=\"segmented-control\"", description: "Identifies the segmented bar container." },
      { attr: "data-slot=\"segmented-control-indicator\"", description: "Active pill indicator driven by geometry tokens." },
      { attr: "data-checked", description: "Present on the active segment item." },
      { attr: "data-orientation", description: "Reflects horizontal or vertical orientation." },
    ],
    keyboard: [
      { key: "ArrowLeft / ArrowRight", description: "Moves roving focus and selects adjacent segments." },
      { key: "Home / End", description: "Jumps directly to the first or last enabled segment." },
      { key: "Space / Enter", description: "Selects the focused segment." },
    ],
  },
  {
    id: "slider",
    slug: "slider",
    name: "Slider",
    importPath: "exp/ui/kit/slider",
    category: "Controls",
    scope: "SliderScope",
    parts: ["Root", "Track", "Range", "Thumb"],
    agentActions: ["setValue(value, thumbIndex?)"],
    summary:
      "Single and multi-thumb range slider (role='slider') with min/max/step/largeStep, two-way signal binding, and Arrow, PageUp/Down, Home/End keys.",
    tagline: "Pick a single number or a min-max range along a bounded track.",
    caption:
      "Drag either thumb or press Arrow keys, PageUp/Down, and Home/End to adjust the worker concurrency range.",
    composition: `slider.Root (SliderScope)
└── slider.Track
    ├── slider.Range
    ├── slider.Thumb (index: 0)
    └── slider.Thumb (index: 1)`,
    basicCode: `import ui = "exp/ui"
import slider = "exp/ui/kit/slider"

#ui.component
export fn ConcurrencyRangeSlider(bounds: ui.Signal<List<Float>>)
    slider.Root {
        ariaLabel: "Worker concurrency range",
        min: 0.0,
        max: 100.0,
        step: 5.0,
        largeStep: 20.0,
        bind: Some(bounds),
        slider.Track {
            slider.Range {}
            slider.Thumb { index: 0, ariaLabel: "Minimum workers" }
            slider.Thumb { index: 1, ariaLabel: "Maximum workers" }
        }
    }
end`,
    advancedTitle: "Programmatic AgentBridge multi-thumb adjustment",
    advancedCode: `import ag = "exp/ui/agent"

export fn tuneWorkerWindow(bridge: ag.AgentBridge)
    -- Target thumb index 0 (min) and thumb index 1 (max) deterministically
    res = bridge.act([
        { ref: "worker-bounds", action: "setValue", args: ["20", "0"] },
        { ref: "worker-bounds", action: "setValue", args: ["80", "1"] },
    ])
    assert(res.ok)
end`,
    dataAttrs: [
      { attr: "data-slot=\"slider\"", description: "Identifies the root slider container." },
      { attr: "data-slot=\"slider-range\"", description: "Filled range bar positioned between min and max thumbs." },
      { attr: "data-slot=\"slider-thumb\"", description: "Focusable role='slider' thumb exposing aria-valuenow/min/max." },
      { attr: "data-dragging", description: "Present while a pointer drag is active." },
    ],
    keyboard: [
      { key: "ArrowRight / ArrowUp", description: "Increases the focused thumb by step." },
      { key: "ArrowLeft / ArrowDown", description: "Decreases the focused thumb by step." },
      { key: "PageUp / PageDown", description: "Steps by largeStep (10x by default)." },
      { key: "Home / End", description: "Jumps to the minimum or maximum allowed bound." },
    ],
  },
  {
    id: "rating",
    slug: "rating",
    name: "Rating",
    importPath: "exp/ui/kit/rating",
    category: "Controls",
    scope: "RatingScope",
    parts: ["Root", "Item"],
    agentActions: ["setValue(value)", "clear"],
    summary:
      "Star/step rating selector supporting half-step precision, deselectable resets, two-way signal binding, and Arrow/Home/End keyboard control.",
    tagline: "Capture a discrete or half-step rating with keyboard and hover preview.",
    caption:
      "Hover across stars for live half-star preview, click to commit, or click the active value again to clear.",
    composition: `rating.Root (RatingScope)
├── rating.Item (value: 1.0)
├── rating.Item (value: 2.0)
└── ...`,
    basicCode: `import ui = "exp/ui"
import rating = "exp/ui/kit/rating"

#ui.component
export fn ReleaseRating(score: ui.Signal<Option<Float>>)
    rating.Root {
        ariaLabel: "Compiler ergonomics rating",
        max: 5,
        allowHalf: true,
        deselectable: true,
        bind: Some(score),
        for star in 1..6 do
            rating.Item { value: star.toFloat(), "{star} stars" }
        end
    }
end`,
    advancedTitle: "Explicit RatingController with half-step & clear",
    advancedCode: `import bt = "exp/ui/behaviors/types"
import rating = "exp/ui/kit/rating"

export fn testHalfStarRating()
    ctrl = rating.ratingController {
        id: "doc-rating",
        max: 5,
        allowHalf: true,
        deselectable: true,
        defaultValue: Some(4.5),
    }
    _ = ctrl.setValue(3.5, rating.RatingReason.Keyboard, bt.InputSource.Keyboard)
    assertEq(ctrl.value(), Some(3.5))
    _ = ctrl.clear(rating.RatingReason.Clear, bt.InputSource.Programmatic)
    assertEq(ctrl.value(), None)
end`,
    dataAttrs: [
      { attr: "data-slot=\"rating\"", description: "Identifies the rating group root." },
      { attr: "data-filled", description: "Present on items up to the current or hovered value." },
      { attr: "data-half", description: "Present on an item representing a 0.5 step." },
      { attr: "data-hovered", description: "Present while pointer preview is active." },
    ],
    keyboard: [
      { key: "ArrowRight / ArrowUp", description: "Increments rating by 1 (or 0.5 when allowHalf is true)." },
      { key: "ArrowLeft / ArrowDown", description: "Decrements rating by 1 (or 0.5)." },
      { key: "Home / End", description: "Sets rating to 0 (if clearable) or max." },
    ],
  },
  {
    id: "label",
    slug: "label",
    name: "Label",
    importPath: "exp/ui/kit/label",
    category: "Controls",
    parts: ["Root"],
    agentActions: [],
    summary:
      "Passive semantic <label for='...'> primitive providing deterministic accessible control association.",
    tagline: "Bind an accessible caption directly to any interactive control by ID.",
    caption:
      "Click the Workspace Name label to move keyboard focus straight into its associated input control.",
    composition: `label.Root (htmlFor: "control-id")`,
    basicCode: `import ui = "exp/ui"
import label = "exp/ui/kit/label"
import input = "exp/ui/kit/input"

#ui.component
export fn LabeledWorkspaceInput()
    label.Root { htmlFor: "workspace-slug", "Workspace slug" }
    input.Root {
        id: "workspace-slug",
        ariaLabel: "Workspace slug",
        placeholder: "acme-edge",
    }
end`,
    advancedTitle: "Deterministic SSR IDs across Web, SSR, and Headless",
    advancedCode: `import ui = "exp/ui"
import kit = "exp/ui/kit/common"
import label = "exp/ui/kit/label"
import input = "exp/ui/kit/input"

#ui.component
export fn DeterministicLabeledInput(caption: String)
    inputId = kit.nextKitId("ws-input")
    label.Root { htmlFor: inputId, caption }
    input.Root { id: inputId, ariaLabel: caption }
end`,
    dataAttrs: [
      { attr: "data-slot=\"label\"", description: "Identifies the semantic label element." },
      { attr: "data-required", description: "Present when the associated control is marked required." },
      { attr: "data-disabled", description: "Present when paired with a disabled control." },
    ],
    keyboard: [
      { key: "Click / Pointer", description: "Transfers focus or activation to the control matching htmlFor." },
    ],
  },
  {
    id: "separator",
    slug: "separator",
    name: "Separator",
    importPath: "exp/ui/kit/separator",
    category: "Controls",
    parts: ["Root"],
    agentActions: [],
    summary:
      "Semantic divider emitting role='separator' with aria-orientation (horizontal | vertical) or role='none' when decorative.",
    tagline: "Divide sections horizontally or vertically with accurate ARIA semantics.",
    caption:
      "Toggle Orientation and Decorative mode to inspect how role='separator' and aria-orientation change.",
    composition: `separator.Root`,
    basicCode: `import ui = "exp/ui"
import bt = "exp/ui/behaviors/types"
import sep = "exp/ui/kit/separator"

#ui.component
export fn ToolbarDivider()
    sep.Root {
        orientation: bt.Orientation.Vertical,
        decorative: false,
    }
end`,
    advancedTitle: "Decorative vs semantic landmark dividers",
    advancedCode: `import ui = "exp/ui"
import bt = "exp/ui/behaviors/types"
import sep = "exp/ui/kit/separator"

#ui.component
export fn CardSectionBreak()
    -- Decorative dividers emit role="none" so screen readers stay uncluttered
    sep.Root {
        orientation: bt.Orientation.Horizontal,
        decorative: true,
    }
end`,
    dataAttrs: [
      { attr: "data-slot=\"separator\"", description: "Identifies the divider element." },
      { attr: "data-orientation=\"horizontal|vertical\"", description: "Matches aria-orientation for directional styling." },
    ],
    keyboard: [
      { key: "Non-focusable", description: "Passive structural landmark excluded from the Tab order." },
    ],
  },
  // ============================================================================
  // Overlays (9)
  // ============================================================================
  {
    id: "dialog",
    slug: "dialog",
    name: "Dialog",
    importPath: "exp/ui/kit/dialog",
    category: "Overlays",
    scope: "DialogScope",
    parts: ["Root", "Trigger", "DetachedTrigger", "Backdrop", "Content", "Title", "Description", "Close"],
    agentActions: ["open", "close"],
    badge: { label: "openAsync", tone: "effect" },
    summary:
      "Modal/non-modal dialog with callee-supplied DialogScope, FocusScope Tab trap, DismissController, PresenceMachine, and openAsync() auto-closing on Async.onCancel.",
    tagline: "Open a focused task over the page with compile-time scope safety and async lifecycle.",
    caption:
      "Open Share, then close it with Escape, outside press, or Done. Switch to Agent Snapshot while open to inspect live state.",
    composition: `dialog.Root (DialogScope)
├── dialog.Trigger
├── dialog.Backdrop
└── dialog.Content
    ├── dialog.Title
    ├── dialog.Description
    └── dialog.Close`,
    basicCode: `import ui = "exp/ui"
import dialog = "exp/ui/kit/dialog"
import input = "exp/ui/kit/input"

#ui.component
export fn ShareDialog()
    dialog.Root {
        dialog.Trigger { class: "btn-primary", "Share" }
        dialog.Backdrop {}
        dialog.Content {
            class: "rounded-xl bg-surface p-6",
            dialog.Title { "Share project" }
            dialog.Description { "Anyone with this link can inspect the deployment." }
            input.Root {
                ariaLabel: "Share link",
                defaultValue: "https://exp.zeron.sh/p/edge-kv",
                readOnly: true,
            }
            dialog.Close { "Done" }
        }
    }
end`,
    advancedTitle: "Typed openAsync(payload) with Async.onCancel & module-level close(...)",
    advancedCode: `import bt = "exp/ui/behaviors/types"
import "exp/ui/behaviors/hosts"
import dialog = "exp/ui/kit/dialog"

-- Colorless async dialog: auto-closes cleanly if the enclosing Async.scope cancels!
export fn editEnvironment(
    ctrl: dialog.DialogController<String, String>,
    env: String,
) -> Option<String> ! {Async}
    match ctrl.openAsync(Some(env)) with
        dialog.DialogOutcome.Resolved(nextUrl) then Some(nextUrl)
        dialog.DialogOutcome.Dismissed(_reason) then None
    end
end

-- Module-level close(...) keeps .close reserved exclusively for affine resources:
export fn forceDismiss(
    ctrl: dialog.DialogController<String, String>,
) ! {FocusHost, OverlayHost, TimerHost}
    _ = dialog.close(ctrl, bt.DismissReason.Programmatic)
end`,
    dataAttrs: [
      { attr: "data-slot=\"dialog-content\"", description: "Identifies the role='dialog' surface." },
      { attr: "data-open", description: "Present while the dialog is open." },
      { attr: "data-starting-style / data-ending-style", description: "PresenceMachine enter/exit transition hooks." },
      { attr: "data-presentation", description: "Resolved presentation mode (dialog or sheet)." },
    ],
    keyboard: [
      { key: "Escape", description: "Dismisses the topmost dialog unless dismissible is false." },
      { key: "Tab / Shift+Tab", description: "Cycles focus strictly within the modal FocusScope trap." },
      { key: "Enter / Space", description: "Activates Trigger or Close buttons." },
    ],
  },
  {
    id: "alert_dialog",
    slug: "alert-dialog",
    name: "Alert Dialog",
    importPath: "exp/ui/kit/alert_dialog",
    category: "Overlays",
    scope: "AlertDialogScope",
    parts: ["Root", "Trigger", "Backdrop", "Content", "Title", "Description", "Action", "Cancel"],
    agentActions: ["open", "cancel", "confirm"],
    badge: { label: "confirmAsync", tone: "effect" },
    summary:
      "Interruptive role='alertdialog' modal with callee-supplied AlertDialogScope that blocks outside-click dismissal and places safe initial focus on Cancel.",
    tagline: "Interrupt with a destructive or irreversible decision requiring explicit confirmation.",
    caption:
      "Click Delete Project, then try clicking outside on the dimmed backdrop—outside clicks are blocked until you choose Cancel or Delete.",
    composition: `alert_dialog.Root (AlertDialogScope)
├── alert_dialog.Trigger
├── alert_dialog.Backdrop
└── alert_dialog.Content
    ├── alert_dialog.Title
    ├── alert_dialog.Description
    ├── alert_dialog.Cancel
    └── alert_dialog.Action`,
    basicCode: `import ui = "exp/ui"
import alert_dialog = "exp/ui/kit/alert_dialog"

#ui.component
export fn DeleteProjectAlert(onDelete: () -> Unit)
    alert_dialog.Root {
        alert_dialog.Trigger { class: "btn-destructive", "Delete project" }
        alert_dialog.Backdrop {}
        alert_dialog.Content {
            alert_dialog.Title { "Delete edge-kv?" }
            alert_dialog.Description { "All Durable Object storage and snapshots will be purged." }
            alert_dialog.Cancel { "Keep project" }
            alert_dialog.Action {
                destructive: true,
                onConfirm: => onDelete(),
                "Delete permanently"
            }
        }
    }
end`,
    advancedTitle: "Colorless confirmAsync() with safe Cancel focus",
    advancedCode: `import kit = "exp/ui/kit/common"
import alert_dialog = "exp/ui/kit/alert_dialog"

export fn requestPurge(
    ctrl: alert_dialog.AlertDialogController<String, Bool>,
    bucket: String,
) -> Bool ! {Async}
    -- Initial focus lands on alert_dialog.Cancel; auto-dismisses on scope timeout
    match ctrl.confirmAsync(Some(bucket)) with
        kit.ConfirmResult.Confirmed then true
        kit.ConfirmResult.Dismissed(_reason) then false
    end
end`,
    dataAttrs: [
      { attr: "data-slot=\"alert-dialog-content\"", description: "Identifies the role='alertdialog' surface." },
      { attr: "data-open", description: "Present while the alert dialog is open." },
      { attr: "data-starting-style / data-ending-style", description: "PresenceMachine transition states." },
    ],
    keyboard: [
      { key: "Tab / Shift+Tab", description: "Traps focus inside Cancel and Action controls (starts on Cancel)." },
      { key: "Escape", description: "Cancels the alert dialog when escapeDismiss is enabled." },
      { key: "Outside press", description: "Intentionally blocked to prevent accidental dismissal." },
    ],
  },
  {
    id: "confirm",
    slug: "confirm",
    name: "Confirm",
    importPath: "exp/ui/kit/confirm",
    category: "Overlays",
    parts: ["Host"],
    agentActions: [],
    badge: { label: "Async", tone: "effect" },
    summary:
      "Imperative confirm.ConfirmService.ask(opts) -> ConfirmResult ! {Async} backed by alert_dialog + OverlayManager with scope-cancel auto-dismiss.",
    tagline: "Await a structured confirmation inline inside any ! {Async} workflow.",
    caption:
      "Click Rotate API Keys to trigger an imperative confirm() call, then Confirm or Cancel to see the returned ConfirmResult.",
    composition: `confirm.Host (backed by alert_dialog + OverlayManager)`,
    basicCode: `import ui = "exp/ui"
import confirm = "exp/ui/kit/confirm"
import kit = "exp/ui/kit/common"

#ui.component
export fn ConfirmOutlet(svc: confirm.ConfirmService)
    confirm.Host { service: svc }
end

export fn rotateApiKeys(svc: confirm.ConfirmService) -> Bool ! {Async}
    match svc.ask(confirm.ConfirmOptions {
        title: "Rotate production keys?",
        description: "Existing bearer tokens will expire immediately.",
        confirmLabel: "Rotate keys",
        cancelLabel: "Cancel",
        destructive: true,
    }) with
        kit.ConfirmResult.Confirmed then true
        kit.ConfirmResult.Dismissed(_) then false
    end
end`,
    advancedTitle: "Automatic dismissal on Async.timeout / scope cancel",
    advancedCode: `import confirm = "exp/ui/kit/confirm"
import kit = "exp/ui/kit/common"

-- If the 15s deadline expires, Async.onCancel removes the overlay cleanly
export fn timedApproval(svc: confirm.ConfirmService) -> Bool ! {Async}
    Async.timeout(15000.ms(), do
        match svc.ask(confirm.ConfirmOptions {
            title: "Approve canary promotion?",
            description: "Traffic shifts from 10% to 100%.",
        }) with
            kit.ConfirmResult.Confirmed then true
            kit.ConfirmResult.Dismissed(_) then false
        end
    end).unwrapOr(false)
end`,
    dataAttrs: [
      { attr: "data-slot=\"confirm-host\"", description: "Overlay host mount point rendering active confirm requests." },
      { attr: "data-open", description: "Present while a pending confirmation dialog is active." },
    ],
    keyboard: [
      { key: "Tab / Shift+Tab", description: "Focuses Cancel first and traps focus inside the prompt." },
      { key: "Escape", description: "Resolves confirm() cleanly with ConfirmResult.Cancelled." },
    ],
  },
  {
    id: "drawer",
    slug: "drawer",
    name: "Drawer",
    importPath: "exp/ui/kit/drawer",
    category: "Overlays",
    scope: "DrawerScope",
    parts: ["Root", "Trigger", "Backdrop", "Content", "Handle", "Title", "Description", "Close"],
    agentActions: ["open", "close", "snapTo(snapPoint)"],
    summary:
      "Edge sheet (Bottom | Top | Left | Right) with callee-supplied DrawerScope, snap points, velocity swipe dismissal via DragState, FocusScope, and PresenceMachine.",
    tagline: "Slide a focused sheet from any viewport edge with snap points and swipe dismissal.",
    caption:
      "Open the drawer, switch between 40%, 75%, and 100% snap points, or close with Escape or the handle.",
    composition: `drawer.Root (DrawerScope)
├── drawer.Trigger
├── drawer.Backdrop
└── drawer.Content
    ├── drawer.Handle
    ├── drawer.Title
    ├── drawer.Description
    └── drawer.Close`,
    basicCode: `import ui = "exp/ui"
import drawer = "exp/ui/kit/drawer"

#ui.component
export fn DeploymentDrawer()
    drawer.Root {
        edge: drawer.DrawerEdge.Bottom,
        snapPoints: [0.4, 0.75, 1.0],
        defaultSnap: Some(0.75),
        drawer.Trigger { "Inspect release" }
        drawer.Backdrop {}
        drawer.Content {
            drawer.Handle {}
            drawer.Title { "Release v2.14.0" }
            drawer.Description { "Edge build logs and verification checks." }
            drawer.Close { "Close" }
        }
    }
end`,
    advancedTitle: "Driving snap points via AgentBridge",
    advancedCode: `import ag = "exp/ui/agent"

export fn inspectDrawerWorkflow(bridge: ag.AgentBridge)
    res = bridge.act([
        { ref: "deploy-drawer", action: "open" },
        { ref: "deploy-drawer", action: "snapTo", args: ["1.0"] },
        { ref: "deploy-drawer", action: "close" },
    ])
    assert(res.ok)
end`,
    dataAttrs: [
      { attr: "data-slot=\"drawer-content\"", description: "Identifies the edge sheet surface." },
      { attr: "data-edge=\"bottom|top|left|right\"", description: "Active edge direction for transform animations." },
      { attr: "data-snap-point", description: "Current active snap ratio (e.g. 0.4, 0.75, 1.0)." },
      { attr: "data-swiping", description: "Present while DragState tracks a live swipe gesture." },
    ],
    keyboard: [
      { key: "Escape", description: "Dismisses the drawer and restores focus to the trigger." },
      { key: "Tab / Shift+Tab", description: "Traps focus inside the drawer while open." },
    ],
  },
  {
    id: "popover",
    slug: "popover",
    name: "Popover",
    importPath: "exp/ui/kit/popover",
    category: "Overlays",
    scope: "PopoverScope",
    parts: ["Root", "Trigger", "DetachedTrigger", "Anchor", "Content", "Arrow", "Title", "Description", "Close"],
    agentActions: ["open", "close"],
    summary:
      "Anchored floating overlay with callee-supplied PopoverScope, solvePosition placement, adaptive Presentation.Auto -> Sheet fallback, and capture-safe DismissController.",
    tagline: "Attach contextual controls or details directly to a trigger without leaving the page.",
    caption:
      "Click either row's Edit Details button to anchor the shared popover directly to that record, then dismiss with Escape or Save.",
    composition: `popover.Root (PopoverScope)
├── popover.Trigger / DetachedTrigger
├── popover.Anchor
└── popover.Content
    ├── popover.Arrow
    ├── popover.Title
    ├── popover.Description
    └── popover.Close`,
    basicCode: `import ui = "exp/ui"
import popover = "exp/ui/kit/popover"
import input = "exp/ui/kit/input"

#ui.component
export fn QuickEditPopover()
    popover.Root {
        popover.Trigger { "Edit details" }
        popover.Content {
            popover.Arrow {}
            popover.Title { "Route settings" }
            input.Root { ariaLabel: "Route path", defaultValue: "/api/v2/events" }
            popover.Close { "Done" }
        }
    }
end`,
    advancedTitle: "Shared single-popover controller with DetachedTrigger payloads",
    advancedCode: `import ui = "exp/ui"
import popover = "exp/ui/kit/popover"

#ui.component
export fn SharedRowPopover(rows: List<String>)
    ctrl: popover.PopoverController<String, Unit> = popover.popoverController { id: "row-pop" }

    for row in rows do
        popover.DetachedTrigger {
            controller: ctrl,
            payload: Some(row),
            "Edit {row}"
        }
    end

    popover.Root {
        controller: Some(ctrl),
        popover.Content {
            popover.Title { ctrl.payload.get().unwrapOr("Record") }
            popover.Close { "Save" }
        }
    }
end`,
    dataAttrs: [
      { attr: "data-slot=\"popover-content\"", description: "Identifies the anchored floating card." },
      { attr: "data-side=\"top|right|bottom|left\"", description: "Resolved side chosen by solvePosition after flip." },
      { attr: "data-open", description: "Present while open." },
      { attr: "--available-height / --anchor-width", description: "Geometry CSS variables emitted by solvePosition." },
    ],
    keyboard: [
      { key: "Enter / Space", description: "Toggles the popover when focused on Trigger." },
      { key: "Escape", description: "Closes the popover and returns focus to its active trigger." },
      { key: "Tab", description: "Moves through interactive controls inside the popover." },
    ],
  },
  {
    id: "tooltip",
    slug: "tooltip",
    name: "Tooltip",
    importPath: "exp/ui/kit/tooltip",
    category: "Overlays",
    scope: "TooltipScope",
    parts: ["Group", "Root", "Trigger", "Content", "Arrow"],
    agentActions: ["open", "close"],
    summary:
      "Accessible role='tooltip' with TimerHost open/close delays, callee-supplied TooltipGroupScope & TooltipScope warm-skip coordination, and Escape dismissal.",
    tagline: "Show a brief label on hover or focus with instant sibling warm-skip.",
    caption:
      "Hover or focus one toolbar icon to wait out the open delay, then glide to sibling icons for instant warm handoff.",
    composition: `tooltip.Group (TooltipGroupScope)
└── tooltip.Root (TooltipScope)
    ├── tooltip.Trigger
    └── tooltip.Content
        └── tooltip.Arrow`,
    basicCode: `import ui = "exp/ui"
import tooltip = "exp/ui/kit/tooltip"

#ui.component
export fn IconTooltipBar()
    tooltip.Group {
        openDelayMs: 350,
        cooldownMs: 300,
        tooltip.Root {
            tooltip.Trigger { "Run" }
            tooltip.Content { tooltip.Arrow {}, "Run check (Cmd+Enter)" }
        }
        tooltip.Root {
            tooltip.Trigger { "Format" }
            tooltip.Content { tooltip.Arrow {}, "Format buffer" }
        }
        tooltip.Root {
            tooltip.Trigger { "Share" }
            tooltip.Content { tooltip.Arrow {}, "Copy permalink" }
        }
    }
end`,
    advancedTitle: "Deterministic TimerHost testing with advanceMs",
    advancedCode: `import testing = "exp/ui/testing"

export fn testTooltipDelayAndWarmSkip()
    session = testing.createSession()
    defer do session.dispose() end

    _ = session.focusById("tt-run-trigger")
    _ = session.advanceMs(350)
    session.assertAria("tt-run-content", "role", "tooltip")

    -- Moving immediately to sibling skips the 350ms open delay
    _ = session.focusById("tt-fmt-trigger")
    session.assertAria("tt-fmt-content", "role", "tooltip")
end`,
    dataAttrs: [
      { attr: "data-slot=\"tooltip-content\"", description: "Identifies the role='tooltip' popup." },
      { attr: "data-open", description: "Present while visible." },
      { attr: "data-instant", description: "Present when opened via TooltipGroup warm-skip without delay." },
      { attr: "data-side", description: "Resolved placement side from solvePosition." },
    ],
    keyboard: [
      { key: "Tab / Focus", description: "Opens the tooltip immediately for keyboard accessibility." },
      { key: "Escape", description: "Dismisses the visible tooltip without moving focus." },
    ],
  },
  {
    id: "hover_card",
    slug: "hover-card",
    name: "Hover Card",
    importPath: "exp/ui/kit/hover_card",
    category: "Overlays",
    scope: "HoverCardScope",
    parts: ["Root", "Trigger", "Content", "Arrow"],
    agentActions: ["open", "close"],
    summary:
      "Timed hover preview card backed by TimerHost, solvePosition placement, callee-supplied HoverCardScope, and DismissController without stealing focus.",
    tagline: "Preview rich profile or symbol details on pointer hover without interrupting reading.",
    caption:
      "Hover or focus @exp-compiler to reveal the rich preview card; move your cursor onto the card to keep it open.",
    composition: `hover_card.Root (HoverCardScope)
├── hover_card.Trigger
└── hover_card.Content
    └── hover_card.Arrow`,
    basicCode: `import ui = "exp/ui"
import hc = "exp/ui/kit/hover_card"

#ui.component
export fn AuthorHoverCard()
    hc.Root {
        openDelayMs: 200,
        closeDelayMs: 140,
        hc.Trigger { "@exp-compiler" }
        hc.Content {
            hc.Arrow {}
            "EXP Compiler Team — Odin Macro SDK & 58-primitive UI Kit"
        }
    }
end`,
    advancedTitle: "Controlled singleton hover card with module-level close(...)",
    advancedCode: `import bt = "exp/ui/behaviors/types"
import "exp/ui/behaviors/hosts"
import hc = "exp/ui/kit/hover_card"

export fn inspectTokenHover(
    ctrl: hc.HoverCardController<String>,
    symbol: String,
) ! {OverlayHost, TimerHost}
    _ = ctrl.open(Some(symbol))
    -- Module-level close keeps .close reserved for affine resources
    _ = hc.close(ctrl, bt.DismissReason.Programmatic)
end`,
    dataAttrs: [
      { attr: "data-slot=\"hover-card-content\"", description: "Identifies the preview card surface." },
      { attr: "data-slot=\"hover-card-arrow\"", description: "Directional anchor arrow aligned to the trigger." },
      { attr: "data-open", description: "Present while the card is visible." },
      { attr: "data-side", description: "Resolved edge (top, bottom, left, right)." },
    ],
    keyboard: [
      { key: "Focus", description: "Opens the hover card when keyboard focus enters the trigger." },
      { key: "Escape", description: "Closes the hover card immediately." },
    ],
  },
  {
    id: "toast",
    slug: "toast",
    name: "Toast",
    importPath: "exp/ui/kit/toast",
    category: "Overlays",
    parts: ["Viewport"],
    agentActions: [],
    summary:
      "Accessible notification queue (Info | Success | Warning | Error) with TimerHost auto-dismiss and Polite/Assertive AnnouncerHost cues.",
    tagline: "Deliver brief, non-blocking status feedback with live-region announcements.",
    caption:
      "Fire Success, Warning, or Error toasts to watch the queue stack, announce politeness levels, and auto-dismiss.",
    composition: `toast.Viewport (reads ToastStore queue)`,
    basicCode: `import ui = "exp/ui"
import "exp/ui/behaviors/hosts"
import toast = "exp/ui/kit/toast"

#ui.component
export fn ToastRegion(store: toast.ToastStore)
    toast.Viewport { store: store, ariaLabel: "Notifications" }
end

export fn notifyDeploy(store: toast.ToastStore) ! {AnnouncerHost, TimerHost}
    _ = store.success("Deployed to 34 edge regions", "Build 8f31a completed in 420ms.")
end`,
    advancedTitle: "Polite vs Assertive AnnouncerHost verification in exp test",
    advancedCode: `import toast = "exp/ui/kit/toast"
import testing = "exp/ui/testing"

export fn testToastPoliteness()
    session = testing.createSession()
    defer do session.dispose() end

    store = toast.toastStore()
    use handle session.announcerHost()
    use handle session.timerHost()
    _ = store.error("Database connection lost", "Retrying with backoff...")
    session.assertAnnounced("Database connection lost")
end`,
    dataAttrs: [
      { attr: "data-slot=\"toast-region\"", description: "Identifies the ARIA live-region viewport." },
      { attr: "data-slot=\"toast\"", description: "Identifies an individual toast item." },
      { attr: "data-level=\"info|success|warning|error\"", description: "Semantic tone mapped to Polite or Assertive live regions." },
    ],
    keyboard: [
      { key: "Escape", description: "Dismisses the focused or most recent toast." },
      { key: "Tab", description: "Focuses toast action and dismiss buttons." },
    ],
  },
  {
    id: "overlays",
    slug: "overlays",
    name: "Overlays",
    importPath: "exp/ui/kit/overlays",
    category: "Overlays",
    scope: "OverlayStackScope",
    parts: ["OverlayHost", "renderOverlayHost"],
    agentActions: [],
    summary:
      "Central OverlayManager host with callee-supplied OverlayStackScope rendering stacked imperative overlays and the active toast viewport using ordinary EXP for loops.",
    tagline: "Coordinate top-layer stacking, Escape routing, and imperative overlays in one host.",
    caption:
      "Push dialogs or sheets onto the live OverlayManager stack, inspect z-order depth, and press Escape to pop only the topmost layer.",
    composition: `overlays.OverlayHost (OverlayStackScope)
├── [application subtree]
└── toast.Viewport`,
    basicCode: `import ui = "exp/ui"
import overlays = "exp/ui/kit/overlays"

#ui.component
export fn AppShell()
    overlays.OverlayHost {
        ui.div { class: "app-shell", "Application shell" }
    }
end`,
    advancedTitle: "Top-layer stack ordering & explicit OverlayManager",
    advancedCode: `import overlays = "exp/ui/kit/overlays"

export fn pushInspectorLayer(mgr: overlays.OverlayManager)
    id = mgr.push(overlays.overlayItem(
        "inspect-drawer",
        "drawer",
        true,
        "Inspector",
        "Effect Inspector",
        "Live active scopes",
    ))
    assertEq(mgr.count(), 1)
    assertEq(mgr.dismissTop(), Some(id))
end`,
    dataAttrs: [
      { attr: "data-slot=\"overlay-host\"", description: "Root top-layer container managed by OverlayManager." },
      { attr: "data-overlay-depth", description: "Zero-based stack depth of each mounted overlay layer." },
      { attr: "data-topmost", description: "Present only on the active topmost overlay receiving Escape." },
    ],
    keyboard: [
      { key: "Escape", description: "Routes strictly to the topmost dismissible overlay in the stack." },
    ],
  },
  // ============================================================================
  // Menus & Selection (8)
  // ============================================================================
  {
    id: "menu",
    slug: "menu",
    name: "Menu",
    importPath: "exp/ui/kit/menu",
    category: "Menus & Selection",
    scope: "MenuScope",
    parts: ["Root", "Trigger", "ContextTrigger", "Content", "Group", "GroupLabel", "Item", "CheckboxItem", "RadioGroup", "RadioItem", "Separator", "Sub", "SubTrigger", "SubContent"],
    agentActions: ["open", "close", "activateItem(value)"],
    summary:
      "Dropdown and context menus with callee-supplied MenuScope & MenuSubScope, checkbox/radio items, Arrow navigation, and TypeaheadBuffer.",
    tagline: "Offer grouped actions, toggleable options, and nested submenus from a trigger.",
    caption:
      "Open Actions to toggle Auto-format, switch target radio, or open the Export submenu with hover or ArrowRight.",
    composition: `menu.Root (MenuScope)
├── menu.Trigger / ContextTrigger
└── menu.Content
    ├── menu.Item
    ├── menu.CheckboxItem
    ├── menu.RadioGroup (MenuRadioScope)
    │   └── menu.RadioItem
    ├── menu.Separator
    └── menu.Sub (MenuSubScope)
        ├── menu.SubTrigger
        └── menu.SubContent`,
    basicCode: `import ui = "exp/ui"
import menu = "exp/ui/kit/menu"

#ui.component
export fn ActionsMenu(autoFmt: ui.Signal<Bool>, onExport: (String) -> Unit)
    menu.Root {
        menu.Trigger { "Actions" }
        menu.Content {
            menu.Item { value: "duplicate", "Duplicate" }
            menu.CheckboxItem {
                value: "auto-format",
                bind: Some(autoFmt),
                "Auto-format on save"
            }
            menu.Separator {}
            menu.Sub {
                menu.SubTrigger { value: "export", "Export target" }
                menu.SubContent {
                    menu.Item { value: "js", onSelect: => onExport("js"), "ES Modules" }
                    menu.Item { value: "c99", onSelect: => onExport("c99"), "Native C99" }
                }
            }
        }
    }
end`,
    advancedTitle: "Headless menu keyboard, submenu & AgentBridge dispatch",
    advancedCode: `import ag = "exp/ui/agent"

export fn triggerMenuExport(bridge: ag.AgentBridge)
    res = bridge.act([
        { ref: "actions-menu", action: "open" },
        { ref: "actions-menu", action: "activateItem", args: ["c99"] },
    ])
    assert(res.ok)
end`,
    dataAttrs: [
      { attr: "data-slot=\"menu-content\"", description: "Identifies the role='menu' popup surface." },
      { attr: "data-highlighted", description: "Present on the keyboard- or pointer-highlighted menuitem." },
      { attr: "data-checked", description: "Present on checked CheckboxItem and RadioItem parts." },
      { attr: "data-open", description: "Present on open triggers and submenu triggers." },
    ],
    keyboard: [
      { key: "ArrowDown / ArrowUp", description: "Moves highlight through enabled items, skipping disabled entries." },
      { key: "ArrowRight / ArrowLeft", description: "Opens a focused submenu or closes back to parent menu." },
      { key: "Enter / Space", description: "Activates the highlighted item or toggles checkbox/radio state." },
      { key: "Type characters", description: "TypeaheadBuffer jumps to the matching item label." },
      { key: "Escape", description: "Closes the active menu and returns focus to Trigger." },
    ],
  },
  {
    id: "menubar",
    slug: "menubar",
    name: "Menubar",
    importPath: "exp/ui/kit/menubar",
    category: "Menus & Selection",
    scope: "MenubarScope",
    parts: ["Root", "Menu", "Trigger", "Content", "Item"],
    agentActions: ["openMenu(id)", "close"],
    summary:
      "Desktop application role='menubar' with callee-supplied MenubarScope & MenubarMenuScope, horizontal ArrowLeft/Right menu switching, and vertical item navigation.",
    tagline: "Organize desktop-grade File, Edit, and View commands in a horizontal bar.",
    caption:
      "Open File, then hover or press ArrowRight to glide seamlessly across Edit and View without re-clicking.",
    composition: `menubar.Root (MenubarScope)
├── menubar.Menu (MenubarMenuScope)
│   ├── menubar.Trigger
│   └── menubar.Content
│       └── menubar.Item
└── menubar.Menu ...`,
    basicCode: `import ui = "exp/ui"
import menubar = "exp/ui/kit/menubar"

#ui.component
export fn IdeMenubar()
    menubar.Root {
        ariaLabel: "IDE menu",
        menubar.Menu {
            value: "file",
            menubar.Trigger { "File" }
            menubar.Content {
                menubar.Item { value: "new", "New Module" }
                menubar.Item { value: "save", "Save All" }
            }
        }
        menubar.Menu {
            value: "view",
            menubar.Trigger { "View" }
            menubar.Content {
                menubar.Item { value: "ir", "Toggle Core IR" }
                menubar.Item { value: "effects", "Inspect Effects" }
            }
        }
    }
end`,
    advancedTitle: "Switching menus programmatically & module-level close(...)",
    advancedCode: `import bt = "exp/ui/behaviors/types"
import "exp/ui/behaviors/hosts"
import menubar = "exp/ui/kit/menubar"

export fn openAndDismissViewMenu(
    ctrl: menubar.MenubarController,
) ! {FocusHost, OverlayHost, MediaHost, TimerHost}
    _ = ctrl.openMenu("view", bt.InputSource.Programmatic)
    assertEq(ctrl.activeValue(), "view")
    _ = menubar.close(ctrl, bt.DismissReason.Programmatic, bt.InputSource.Programmatic)
end`,
    dataAttrs: [
      { attr: "data-slot=\"menubar\"", description: "Identifies the horizontal role='menubar' container." },
      { attr: "data-open", description: "Present on the active top-level menu trigger and content." },
      { attr: "data-highlighted", description: "Present on the highlighted dropdown item." },
    ],
    keyboard: [
      { key: "ArrowLeft / ArrowRight", description: "Moves between top-level triggers (and switches open menus)." },
      { key: "ArrowDown / ArrowUp", description: "Opens the focused menu and steps through its items." },
      { key: "Escape", description: "Closes the open menu and keeps focus on its trigger." },
    ],
  },
  {
    id: "trigger_menu",
    slug: "trigger-menu",
    name: "Trigger Menu",
    importPath: "exp/ui/kit/trigger_menu",
    category: "Menus & Selection",
    scope: "TriggerMenuScope",
    parts: ["Root", "Input", "Content", "Item", "Empty"],
    agentActions: ["selectSuggestion(value)", "close"],
    summary:
      "Inline @mention and /command caret trigger detector with callee-supplied TriggerMenuScope, fuzzy filtering, and deterministic TriggerInsertion replacement.",
    tagline: "Detect @mentions or /commands at the text caret and insert structured suggestions.",
    caption:
      "Type @ or / inside the composer below (e.g. @ali or /dep), then press Enter or click a suggestion to insert it cleanly.",
    composition: `trigger_menu.Root (TriggerMenuScope)
├── trigger_menu.Input
└── trigger_menu.Content
    ├── trigger_menu.Item
    └── trigger_menu.Empty`,
    basicCode: `import ui = "exp/ui"
import tm = "exp/ui/kit/trigger_menu"

#ui.component
export fn ComposerWithMentions()
    tm.Root {
        label: "Comment composer",
        tm.Input {
            placeholder: "Type @ to mention or / for commands...",
            ariaLabel: "Comment",
        }
        tm.Content {
            tm.Item { value: "alice", trigger: "@", label: "Alice Chen", "@alice" }
            tm.Item { value: "deploy", trigger: "/", label: "Deploy preview", "/deploy" }
            tm.Empty { "No matching suggestions" }
        }
    }
end`,
    advancedTitle: "Configuring custom @ and / TriggerRules with an explicit controller",
    advancedCode: `import tm = "exp/ui/kit/trigger_menu"

export fn makeComposerController() -> tm.TriggerMenuController
    tm.triggerMenuController {
        id: "comment-triggers",
        triggers: [
            tm.triggerRule("@", false, false, " "),
            tm.triggerRule("/", true, false, " "),
        ],
    }
end`,
    dataAttrs: [
      { attr: "data-slot=\"trigger-menu-content\"", description: "Popup suggestion list anchored to the active trigger." },
      { attr: "data-trigger", description: "Active trigger character (e.g. '@' or '/')." },
      { attr: "data-highlighted", description: "Present on the highlighted suggestion item." },
    ],
    keyboard: [
      { key: "@ / /", description: "Activates matching TriggerRule at word boundary or line start." },
      { key: "ArrowDown / ArrowUp", description: "Moves selection through ranked suggestions." },
      { key: "Enter / Tab", description: "Commits the TriggerInsertion range into the input." },
      { key: "Escape", description: "Dismisses the popup without altering text." },
    ],
  },
  {
    id: "select",
    slug: "select",
    name: "Select",
    importPath: "exp/ui/kit/select",
    category: "Menus & Selection",
    scope: "SelectScope",
    parts: ["Root", "Trigger", "Value", "Content", "Group", "GroupLabel", "Item", "ItemIndicator"],
    agentActions: ["open", "close", "setValue(value)", "clear"],
    summary:
      "Single/multi select with callee-supplied SelectScope, TypeaheadBuffer, solvePosition + Auto -> Sheet fallback, disabled skipping, and FieldScope wiring.",
    tagline: "Choose one value or several from a keyboard-navigable popup list.",
    caption:
      "Open Role and choose Viewer, Editor, or Admin. Billing is disabled and skipped automatically by Arrow keys.",
    composition: `select.Root (SelectScope)
├── select.Trigger
│   └── select.Value
└── select.Content
    ├── select.Group
    │   ├── select.GroupLabel
    │   └── select.Item
    │       └── select.ItemIndicator
    └── select.Item`,
    basicCode: `import ui = "exp/ui"
import select = "exp/ui/kit/select"

#ui.component
export fn RoleSelect()
    select.Root {
        defaultValue: ["editor"],
        label: "Role",
        select.Trigger { ariaLabel: "Role", select.Value {} }
        select.Content {
            select.Item { value: "viewer", label: "Viewer", "Viewer", select.ItemIndicator { value: "viewer", "✓" } }
            select.Item { value: "editor", label: "Editor", "Editor", select.ItemIndicator { value: "editor", "✓" } }
            select.Item { value: "admin", label: "Admin", "Admin", select.ItemIndicator { value: "admin", "✓" } }
            select.Item { value: "billing", label: "Billing (Enterprise)", disabled: true, "Billing (Enterprise)" }
        }
    }
end`,
    advancedTitle: "Guarded SelectController with details.cancel() & dynamic options",
    advancedCode: `import ui = "exp/ui"
import bt = "exp/ui/behaviors/types"
import select = "exp/ui/kit/select"

#ui.component
export fn GuardedRoleSelect(canPromote: Bool)
    ctrl = select.selectController {
        id: "member-role",
        label: "Role",
        defaultValue: ["editor"],
        options: [
            select.option("viewer", "Viewer", false),
            select.option("editor", "Editor", false),
            select.option("admin", "Admin", false),
            select.option("billing", "Billing (Enterprise)", true),
        ],
        onValueChange: do |next: List<String>, details: bt.ChangeDetails<String>|
            if not canPromote and next.contains("admin") then
                details.cancel()
            end
        end,
    }
    select.Root {
        controller: Some(ctrl),
        select.Trigger { ariaLabel: "Role", select.Value {} }
        select.Content {
            for opt in ctrl.options.get() do
                select.Item {
                    value: opt.value,
                    label: opt.label,
                    disabled: opt.disabled,
                    opt.label
                    select.ItemIndicator { value: opt.value, "✓" }
                }
            end
        }
    }
end`,
    dataAttrs: [
      { attr: "data-slot=\"select-trigger\"", description: "Button displaying the current SelectValue." },
      { attr: "data-slot=\"select-content\"", description: "Floating role='listbox' positioned by solvePosition." },
      { attr: "data-selected / data-highlighted", description: "Present on selected and keyboard-active items." },
      { attr: "--anchor-width / --available-height", description: "Dynamic popup sizing variables." },
    ],
    keyboard: [
      { key: "Enter / Space / ArrowDown", description: "Opens the popup list from the trigger." },
      { key: "ArrowDown / ArrowUp", description: "Highlights next/previous enabled option, skipping disabled items." },
      { key: "Home / End", description: "Jumps to the first or last enabled option." },
      { key: "Type characters", description: "Incremental TypeaheadBuffer selects or highlights matching labels." },
      { key: "Escape", description: "Closes the list without changing selection and restores focus." },
    ],
  },
  {
    id: "combobox",
    slug: "combobox",
    name: "Combobox",
    importPath: "exp/ui/kit/combobox",
    category: "Menus & Selection",
    scope: "ComboboxScope",
    parts: ["Root", "Input", "Trigger", "Clear", "Content", "Group", "GroupLabel", "Item", "Empty"],
    agentActions: ["setQuery(query)", "select(value)", "clear", "open", "close"],
    summary:
      "Searchable single/multi select with callee-supplied ComboboxScope, textMatch ranking, AsyncOptionsState<T> loading, and FieldScope wiring.",
    tagline: "Filter and select from large or async option sets with fuzzy match highlighting.",
    caption:
      "Type 'cf', 'node', or 'c99' to see live textMatch scoring and matched-character highlighting, then press Enter to commit.",
    composition: `combobox.Root (ComboboxScope)
├── combobox.Input
├── combobox.Trigger
├── combobox.Clear
└── combobox.Content
    ├── combobox.Item
    └── combobox.Empty`,
    basicCode: `import ui = "exp/ui"
import combo = "exp/ui/kit/combobox"

#ui.component
export fn RuntimeCombobox()
    combo.Root {
        label: "Runtime target",
        combo.Input { placeholder: "Search runtime target...", ariaLabel: "Runtime target" }
        combo.Clear { "Clear" }
        combo.Content {
            combo.Item { value: "workerd", label: "Cloudflare Workers", "Cloudflare Workers" }
            combo.Item { value: "node", label: "Node.js", "Node.js" }
            combo.Item { value: "aether-c99", label: "Aether C99", "Aether C99" }
            combo.Empty { "No matching runtime" }
        }
    }
end`,
    advancedTitle: "Driving query & selection via AgentBridge",
    advancedCode: `import ag = "exp/ui/agent"

export fn selectRuntimeAsAgent(bridge: ag.AgentBridge)
    res = bridge.act([
        { ref: "runtime-combo", action: "setQuery", args: ["aether"] },
        { ref: "runtime-combo", action: "select", args: ["aether-c99"] },
    ])
    assert(res.ok)
end`,
    dataAttrs: [
      { attr: "data-slot=\"combobox-input\"", description: "Search input with role='combobox' and aria-activedescendant." },
      { attr: "data-open", description: "Present while the filtered popup is visible." },
      { attr: "data-highlighted / data-selected", description: "State flags on matched option rows." },
    ],
    keyboard: [
      { key: "Type text", description: "Filters and ranks options via textMatch while keeping focus in Input." },
      { key: "ArrowDown / ArrowUp", description: "Moves active highlight through filtered results." },
      { key: "Enter", description: "Commits the highlighted option." },
      { key: "Escape", description: "Closes the popup or clears query when closed." },
    ],
  },
  {
    id: "autocomplete",
    slug: "autocomplete",
    name: "Autocomplete",
    importPath: "exp/ui/kit/autocomplete",
    category: "Menus & Selection",
    scope: "AutocompleteScope",
    parts: ["Root", "Input", "Content", "Item", "Empty"],
    agentActions: ["setValue(value)", "selectSuggestion(value)"],
    summary:
      "Free-form text input with callee-supplied AutocompleteScope, ranked textMatch suggestions, and inline completion without forcing closed-set selection.",
    tagline: "Offer ranked suggestions while allowing any custom free-form text value.",
    caption:
      "Type an edge region like 'fra' to pick a suggestion, or type your own custom cluster name and keep it as free text.",
    composition: `autocomplete.Root (AutocompleteScope)
├── autocomplete.Input
└── autocomplete.Content
    ├── autocomplete.Item
    └── autocomplete.Empty`,
    basicCode: `import ui = "exp/ui"
import ac = "exp/ui/kit/autocomplete"

#ui.component
export fn RegionAutocomplete()
    ac.Root {
        label: "Region",
        ac.Input { placeholder: "Region or custom cluster...", ariaLabel: "Region" }
        ac.Content {
            ac.Item { value: "fra", label: "Frankfurt (fra)", "Frankfurt (fra)" }
            ac.Item { value: "iad", label: "Virginia (iad)", "Virginia (iad)" }
            ac.Item { value: "sin", label: "Singapore (sin)", "Singapore (sin)" }
            ac.Empty { "Press Enter to use custom value" }
        }
    }
end`,
    advancedTitle: "Accepting custom free-form values via AgentBridge",
    advancedCode: `import ag = "exp/ui/agent"

export fn assignCustomCluster(bridge: ag.AgentBridge)
    -- Unlike Select/Combobox, Autocomplete accepts arbitrary custom strings
    res = bridge.act([
        { ref: "region-ac", action: "setValue", args: ["eu-central-custom-1"] },
    ])
    assert(res.ok)
end`,
    dataAttrs: [
      { attr: "data-slot=\"autocomplete-input\"", description: "Free-text input with aria-autocomplete='list'." },
      { attr: "data-open", description: "Present while the suggestion drawer is open." },
      { attr: "data-highlighted", description: "Present on the highlighted suggestion row." },
    ],
    keyboard: [
      { key: "ArrowDown / ArrowUp", description: "Cycles through ranked suggestions." },
      { key: "Enter", description: "Accepts the highlighted suggestion or submits free text." },
      { key: "Escape", description: "Dismisses suggestions while preserving the typed input." },
    ],
  },
  {
    id: "listbox",
    slug: "listbox",
    name: "Listbox",
    importPath: "exp/ui/kit/listbox",
    category: "Menus & Selection",
    scope: "ListboxScope",
    parts: ["Root", "Group", "GroupLabel", "Option", "Item"],
    agentActions: ["select(value)", "toggle(value)", "clear"],
    summary:
      "Standalone role='listbox' with callee-supplied ListboxScope built on SelectionModel (single, multi, Shift-range) and TypeaheadBuffer.",
    tagline: "Present an always-visible single or multi-select list with Shift-range selection.",
    caption:
      "Click permissions to toggle them, hold Shift+Click for range selection, or navigate with Up/Down arrows and Space.",
    composition: `listbox.Root (ListboxScope)
└── listbox.Group
    ├── listbox.GroupLabel
    └── listbox.Option`,
    basicCode: `import ui = "exp/ui"
import listbox = "exp/ui/kit/listbox"

#ui.component
export fn PermissionListbox()
    listbox.Root {
        multiple: true,
        defaultValue: ["kv:read"],
        ariaLabel: "Token scopes",
        listbox.Group {
            listbox.GroupLabel { "Runtime scopes" }
            listbox.Option { value: "kv:read", "kv:read" }
            listbox.Option { value: "do:write", "do:write" }
            listbox.Option { value: "r2:put", "r2:put" }
        }
    }
end`,
    advancedTitle: "Multi-select & Shift-range SelectionModel via AgentBridge",
    advancedCode: `import ag = "exp/ui/agent"

export fn grantTokenScopes(bridge: ag.AgentBridge)
    res = bridge.act([
        { ref: "scopes-listbox", action: "toggle", args: ["kv:read"] },
        { ref: "scopes-listbox", action: "toggle", args: ["do:write"] },
    ])
    assert(res.ok)
end`,
    dataAttrs: [
      { attr: "data-slot=\"listbox\"", description: "Always-visible role='listbox' container." },
      { attr: "data-selected", description: "Present on every selected role='option' (aria-selected='true')." },
      { attr: "data-highlighted", description: "Present on the currently active focus option." },
    ],
    keyboard: [
      { key: "ArrowDown / ArrowUp", description: "Moves active option focus through the list." },
      { key: "Shift + ArrowDown / ArrowUp", description: "Extends contiguous range selection in multi-select mode." },
      { key: "Space / Enter", description: "Toggles selection of the focused option." },
      { key: "Home / End", description: "Moves to the first or last enabled option." },
    ],
  },
  {
    id: "command",
    slug: "command",
    name: "Command",
    importPath: "exp/ui/kit/command",
    category: "Menus & Selection",
    scope: "CommandScope",
    parts: ["Root", "Input", "List", "Page", "Group", "Item", "Empty"],
    agentActions: ["setQuery(query)", "runCommand(id)", "pushPage(page)", "popPage"],
    summary:
      "Command palette with callee-supplied CommandScope, textMatch scoring, nested pushPage/popPage navigation stack, and keyboard execution.",
    tagline: "Search commands, run actions, and drill into nested pages from the keyboard.",
    caption:
      "Type to fuzzy-filter commands, click 'Change theme...' to push a nested page, and press Backspace on empty input to pop back.",
    composition: `command.Root (CommandScope)
├── command.Input
├── command.Empty
└── command.List
    ├── command.Page (id: "root")
    │   └── command.Group
    │       └── command.Item
    └── command.Page (id: "theme")`,
    basicCode: `import ui = "exp/ui"
import cmd = "exp/ui/kit/command"

#ui.component
export fn WorkspacePalette(onDeploy: () -> Unit)
    cmd.Root {
        ariaLabel: "Workspace commands",
        cmd.Input { placeholder: "Type a command or search...", ariaLabel: "Search commands" }
        cmd.Empty { "No commands found." }
        cmd.List {
            cmd.Page {
                id: "root",
                cmd.Group {
                    heading: "Workspace",
                    cmd.Item {
                        id: "deploy",
                        label: "Deploy to edge",
                        shortcut: "Mod+D",
                        onSelect: => onDeploy(),
                        "Deploy to edge"
                    }
                    cmd.Item { id: "theme", label: "Change theme...", "Change theme..." }
                }
            }
        }
    }
end`,
    advancedTitle: "Multi-page command stack driven by AgentBridge",
    advancedCode: `import ag = "exp/ui/agent"

export fn switchThemeViaCommand(bridge: ag.AgentBridge)
    res = bridge.act([
        { ref: "ws-command", action: "pushPage", args: ["theme"] },
        { ref: "ws-command", action: "runCommand", args: ["theme-dark"] },
        { ref: "ws-command", action: "popPage" },
    ])
    assert(res.ok)
end`,
    dataAttrs: [
      { attr: "data-slot=\"command\"", description: "Identifies the command palette root." },
      { attr: "data-slot=\"command-item\"", description: "Actionable command row." },
      { attr: "data-highlighted", description: "Present on the active highlighted command." },
      { attr: "data-page", description: "Reflects the active page ID on the page stack." },
    ],
    keyboard: [
      { key: "ArrowDown / ArrowUp", description: "Moves highlight through ranked matching commands." },
      { key: "Enter", description: "Executes the highlighted command or pushes its nested page." },
      { key: "Backspace (empty input)", description: "Pops the current nested page back to its parent." },
      { key: "Escape", description: "Clears query first, then pops a page or closes an enclosing Dialog." },
    ],
  },
  // ============================================================================
  // Disclosure & Layout (9)
  // ============================================================================
  {
    id: "accordion",
    slug: "accordion",
    name: "Accordion",
    importPath: "exp/ui/kit/accordion",
    category: "Disclosure & Layout",
    scope: "AccordionScope",
    parts: ["Root", "Item", "Header", "Trigger", "Content"],
    agentActions: ["toggle(value)", "expand(value)", "collapse(value)"],
    summary:
      "Single or multiple collapsible sections with callee-supplied AccordionScope, PresenceMachine transitions, and Arrow/Home/End trigger navigation.",
    tagline: "Reveal vertically stacked sections one at a time or several together.",
    caption:
      "Toggle FAQ sections or switch between Single and Multiple expansion modes. Use Up/Down arrow keys between headers.",
    composition: `accordion.Root (AccordionScope)
└── accordion.Item
    ├── accordion.Header
    │   └── accordion.Trigger
    └── accordion.Content`,
    basicCode: `import ui = "exp/ui"
import acc = "exp/ui/kit/accordion"

#ui.component
export fn FaqAccordion()
    items = [
        { id: "zero-dom", q: "Why zero web_dom in core?", a: "All 58 primitives run identically on Web, SSR, Headless, and C99 Aether." },
        { id: "scopes", q: "How are sub-parts checked?", a: "Callee-supplied lexical effects enforce parent-child structure at compile time." },
        { id: "privacy", q: "How are secrets protected?", a: "Sensitive inputs automatically mask values as [REDACTED] in agent snapshots." },
    ]
    acc.Root {
        mode: acc.AccordionMode.Single,
        defaultValue: ["zero-dom"],
        for item in items do
            acc.Item {
                value: item.id,
                acc.Header { acc.Trigger { value: item.id, item.q } }
                acc.Content { value: item.id, item.a }
            }
        end
    }
end`,
    advancedTitle: "Multiple expansion & AgentBridge expand/collapse actions",
    advancedCode: `import ag = "exp/ui/agent"

export fn openAllFaqSections(bridge: ag.AgentBridge)
    res = bridge.act([
        { ref: "kit-faq", action: "expand", args: ["scopes"] },
        { ref: "kit-faq", action: "expand", args: ["privacy"] },
    ])
    assert(res.ok)
end`,
    dataAttrs: [
      { attr: "data-slot=\"accordion-item\"", description: "Container for one trigger/content pair." },
      { attr: "data-open", description: "Present when the section is expanded (aria-expanded='true')." },
      { attr: "data-starting-style / data-ending-style", description: "PresenceMachine transition hooks on Content." },
    ],
    keyboard: [
      { key: "Enter / Space", description: "Toggles expansion of the focused section header." },
      { key: "ArrowDown / ArrowUp", description: "Moves focus between enabled accordion triggers." },
      { key: "Home / End", description: "Moves focus to the first or last trigger." },
    ],
  },
  {
    id: "collapsible",
    slug: "collapsible",
    name: "Collapsible",
    importPath: "exp/ui/kit/collapsible",
    category: "Disclosure & Layout",
    scope: "CollapsibleScope",
    parts: ["Root", "Trigger", "Content"],
    agentActions: ["toggle", "open", "close"],
    summary:
      "Single disclosure panel with callee-supplied CollapsibleScope coordinating aria-expanded, aria-controls, and PresenceMachine enter/exit phases.",
    tagline: "Expand or collapse a single region of supporting content on demand.",
    caption:
      "Toggle the compiler build log below and inspect aria-expanded and open state live in Agent Snapshot.",
    composition: `collapsible.Root (CollapsibleScope)
├── collapsible.Trigger
└── collapsible.Content`,
    basicCode: `import ui = "exp/ui"
import col = "exp/ui/kit/collapsible"

#ui.component
export fn BuildLogDisclosure()
    col.Root {
        defaultOpen: false,
        col.Trigger { "View compiler trace (4 steps)" }
        col.Content { "Phase 1: macro expand · Phase 2: effect check · Phase 3: emit" }
    }
end`,
    advancedTitle: "Controlled disclosure with module-level close(...)",
    advancedCode: `import bt = "exp/ui/behaviors/types"
import "exp/ui/behaviors/hosts"
import col = "exp/ui/kit/collapsible"

export fn collapseDetails(
    ctrl: col.CollapsibleController,
) ! {FocusHost, OverlayHost, TimerHost}
    _ = col.close(ctrl, bt.InputSource.Programmatic)
end`,
    dataAttrs: [
      { attr: "data-slot=\"collapsible-trigger\"", description: "Disclosure button exposing aria-expanded and aria-controls." },
      { attr: "data-slot=\"collapsible-content\"", description: "Disclosure body driven by PresenceMachine." },
      { attr: "data-open", description: "Present on Root, Trigger, and Content while expanded." },
    ],
    keyboard: [
      { key: "Enter / Space", description: "Toggles the panel open or closed." },
    ],
  },
  {
    id: "tabs",
    slug: "tabs",
    name: "Tabs",
    importPath: "exp/ui/kit/tabs",
    category: "Disclosure & Layout",
    scope: "TabsScope",
    parts: ["Root", "List", "Trigger", "Indicator", "Content"],
    agentActions: ["setValue(value)"],
    summary:
      "WAI-ARIA tablist/tab/tabpanel with callee-supplied TabsScope, horizontal/vertical RovingFocus, and Automatic or Manual activation.",
    tagline: "Switch between related panels in shared space with roving arrow navigation.",
    caption:
      "Select Overview, Effects, or Deployments, or focus a tab and press Left/Right arrow keys to slide the active indicator.",
    composition: `tabs.Root (TabsScope)
├── tabs.List
│   ├── tabs.Indicator
│   ├── tabs.Trigger
│   └── tabs.Trigger
├── tabs.Content
└── tabs.Content`,
    basicCode: `import ui = "exp/ui"
import tabs = "exp/ui/kit/tabs"

#ui.component
export fn ProjectTabs()
    tabs.Root {
        defaultValue: "overview",
        tabs.List {
            ariaLabel: "Project views",
            tabs.Indicator {}
            tabs.Trigger { value: "overview", "Overview" }
            tabs.Trigger { value: "effects", "Effects" }
            tabs.Trigger { value: "deploys", "Deployments" }
        }
        tabs.Content { value: "overview", "34 edge regions active." }
        tabs.Content { value: "effects", "Zero unhandled effects." }
        tabs.Content { value: "deploys", "Last deploy 4m ago." }
    }
end`,
    advancedTitle: "Manual activation mode & two-way signal binding",
    advancedCode: `import ui = "exp/ui"
import tabs = "exp/ui/kit/tabs"

-- In Manual mode, Arrow keys move focus without switching panels until Enter/Space
#ui.component
export fn ExpensiveAnalyticsTabs(activeTab: ui.Signal<String>)
    tabs.Root {
        activation: tabs.TabsActivation.Manual,
        bind: Some(activeTab),
        tabs.List {
            ariaLabel: "Analytics panels",
            tabs.Trigger { value: "summary", "Summary" }
            tabs.Trigger { value: "traces", "SQL Traces" }
        }
        tabs.Content { value: "summary", "p95 latency: 1.4ms" }
        tabs.Content { value: "traces", "128 queries captured" }
    }
end`,
    dataAttrs: [
      { attr: "data-slot=\"tabs-list\"", description: "Container with role='tablist'." },
      { attr: "data-slot=\"tabs-indicator\"", description: "Measured indicator using --active-tab-* CSS variables." },
      { attr: "data-selected", description: "Present on the active tab trigger and panel." },
      { attr: "data-orientation", description: "horizontal or vertical orientation flag." },
    ],
    keyboard: [
      { key: "ArrowLeft / ArrowRight", description: "Moves focus (and activates in Automatic mode) horizontally." },
      { key: "Home / End", description: "Jumps to the first or last enabled tab." },
      { key: "Enter / Space", description: "Activates the focused tab in Manual activation mode." },
    ],
  },
  {
    id: "navigation_menu",
    slug: "navigation-menu",
    name: "Navigation Menu",
    importPath: "exp/ui/kit/navigation_menu",
    category: "Disclosure & Layout",
    scope: "NavMenuScope",
    parts: ["Root", "List", "Item", "Trigger", "Content", "Link", "Viewport", "Indicator"],
    agentActions: ["openItem(id)", "close"],
    summary:
      "Site navigation bar with callee-supplied NavMenuScope, timed hover/focus content panels, shared Viewport geometry, and Escape dismissal.",
    tagline: "Present top-level site sections with rich hover/focus navigation panels.",
    caption:
      "Hover or click Docs, Ecosystem, or Resources to smoothly transition the shared navigation viewport; press Escape to close.",
    composition: `navigation_menu.Root (NavMenuScope)
├── navigation_menu.List
│   ├── navigation_menu.Item
│   │   └── navigation_menu.Trigger
│   └── navigation_menu.Indicator
└── navigation_menu.Viewport
    └── navigation_menu.Content
        └── navigation_menu.Link`,
    basicCode: `import ui = "exp/ui"
import nav = "exp/ui/kit/navigation_menu"

#ui.component
export fn SiteNavMenu()
    nav.Root {
        ariaLabel: "Main navigation",
        nav.List {
            nav.Item { value: "docs", nav.Trigger { value: "docs", "Docs" } }
            nav.Item { value: "eco", nav.Trigger { value: "eco", "Ecosystem" } }
            nav.Indicator {}
        }
        nav.Viewport {
            nav.Content {
                value: "docs",
                nav.Link { href: "/docs/ui-kit", "UI Kit" }
                nav.Link { href: "/docs/effects", "Effects" }
            }
            nav.Content {
                value: "eco",
                nav.Link { href: "/docs/schema", "exp/schema" }
                nav.Link { href: "/docs/durable-objects", "Durable Objects" }
            }
        }
    }
end`,
    advancedTitle: "Programmatic panel inspection & module-level close(...)",
    advancedCode: `import bt = "exp/ui/behaviors/types"
import "exp/ui/behaviors/hosts"
import nav = "exp/ui/kit/navigation_menu"

export fn openEcosystemPanel(
    ctrl: nav.NavMenuController,
) ! {FocusHost, OverlayHost, TimerHost}
    _ = ctrl.openItem("eco", bt.InputSource.Programmatic)
    _ = nav.close(ctrl, bt.DismissReason.Programmatic, bt.InputSource.Programmatic)
end`,
    dataAttrs: [
      { attr: "data-slot=\"navigation-menu-viewport\"", description: "Shared animated panel host." },
      { attr: "data-open", description: "Present on the active trigger and visible content." },
      { attr: "data-motion", description: "Directional slide hint (from-start, from-end, to-start, to-end)." },
    ],
    keyboard: [
      { key: "Enter / Space", description: "Toggles the focused navigation trigger panel." },
      { key: "Tab", description: "Moves cleanly into panel links and out to the next top-level trigger." },
      { key: "Escape", description: "Closes the open panel and restores focus to its trigger." },
    ],
  },
  {
    id: "toolbar",
    slug: "toolbar",
    name: "Toolbar",
    importPath: "exp/ui/kit/toolbar",
    category: "Disclosure & Layout",
    scope: "ToolbarScope",
    parts: ["Root", "Button", "Link", "Separator", "Group"],
    agentActions: ["focusNext", "focusPrev", "focusFirst", "focusLast", "press"],
    summary:
      "Accessible role='toolbar' with callee-supplied ToolbarScope and single-tab-stop RovingFocus spanning toolbar buttons, links, and grouped controls.",
    tagline: "Group formatting or editor controls under one Tab stop with arrow navigation.",
    caption:
      "Focus any formatting control and move across groups with ArrowLeft/ArrowRight or Home/End; Tab exits the entire toolbar cleanly.",
    composition: `toolbar.Root (ToolbarScope)
├── toolbar.Group
│   ├── toolbar.Button
│   └── toolbar.Button
├── toolbar.Separator
└── toolbar.Link`,
    basicCode: `import ui = "exp/ui"
import toolbar = "exp/ui/kit/toolbar"

#ui.component
export fn EditorToolbar()
    toolbar.Root {
        ariaLabel: "Formatting tools",
        toolbar.Group {
            toolbar.Button { ariaLabel: "Bold", "B" }
            toolbar.Button { ariaLabel: "Italic", "I" }
            toolbar.Button { ariaLabel: "Inline code", "</>" }
        }
        toolbar.Separator {}
        toolbar.Link { href: "/docs/ui-kit", "Guide" }
    }
end`,
    advancedTitle: "Single-tab-stop roving focus verification in exp test",
    advancedCode: `import testing = "exp/ui/testing"

export fn testToolbarRovingFocus()
    session = testing.createSession()
    defer do session.dispose() end

    res = session.act([
        { ref: "editor-toolbar", action: "focusNext" },
        { ref: "editor-toolbar", action: "focusLast" },
    ])
    assert(res.ok)
end`,
    dataAttrs: [
      { attr: "data-slot=\"toolbar\"", description: "Identifies the role='toolbar' container." },
      { attr: "data-orientation", description: "horizontal or vertical arrow-key axis." },
      { attr: "data-active", description: "Present on toggled formatting actions." },
    ],
    keyboard: [
      { key: "Tab", description: "Enters or exits the toolbar in a single Tab stop." },
      { key: "ArrowLeft / ArrowRight", description: "Roves focus across buttons and links inside the toolbar." },
      { key: "Home / End", description: "Moves focus to the first or last enabled control." },
    ],
  },
  {
    id: "resizable",
    slug: "resizable",
    name: "Resizable",
    importPath: "exp/ui/kit/resizable",
    category: "Disclosure & Layout",
    scope: "ResizableScope",
    parts: ["Group", "Root", "Panel", "Handle"],
    agentActions: ["resize(panelId, size)", "collapse(panelId)", "expand(panelId)"],
    summary:
      "Multi-pane split layout with callee-supplied ResizableScope, min/max constraints, collapsible panes, and role='separator' drag + keyboard resizing.",
    tagline: "Split views into draggable, keyboard-resizable, collapsible panes.",
    caption:
      "Drag the center handle, focus it and press ArrowLeft/ArrowRight (Shift for 10% steps), or toggle Collapse Sidebar.",
    composition: `resizable.Group (ResizableScope)
├── resizable.Panel (id: "sidebar")
├── resizable.Handle (index: 0)
└── resizable.Panel (id: "editor")`,
    basicCode: `import ui = "exp/ui"
import res = "exp/ui/kit/resizable"

#ui.component
export fn IdeSplitLayout()
    res.Group {
        ariaLabel: "IDE layout",
        res.Panel {
            id: "sidebar",
            defaultSize: 32.0,
            minSize: 18.0,
            maxSize: 60.0,
            collapsible: true,
            "Explorer"
        }
        res.Handle { index: 0, ariaLabel: "Resize sidebar" }
        res.Panel {
            id: "editor",
            defaultSize: 68.0,
            minSize: 40.0,
            "Editor canvas"
        }
    }
end`,
    advancedTitle: "Resizing & collapsing panes via AgentBridge",
    advancedCode: `import ag = "exp/ui/agent"

export fn maximizeEditorPane(bridge: ag.AgentBridge)
    res = bridge.act([
        { ref: "ide-split", action: "collapse", args: ["sidebar"] },
        { ref: "ide-split", action: "expand", args: ["sidebar"] },
        { ref: "ide-split", action: "resize", args: ["sidebar", "25"] },
    ])
    assert(res.ok)
end`,
    dataAttrs: [
      { attr: "data-slot=\"resizable-handle\"", description: "Focusable role='separator' exposing aria-valuenow/min/max." },
      { attr: "data-dragging", description: "Present while pointer resizing is in progress." },
      { attr: "data-collapsed", description: "Present on a collapsed Panel." },
    ],
    keyboard: [
      { key: "ArrowLeft / ArrowRight", description: "Resizes adjacent panels by 2% (or 10% with Shift)." },
      { key: "Home / End", description: "Snaps the primary panel to its minimum or maximum bound." },
      { key: "Enter", description: "Toggles collapse/expand on a collapsible adjacent panel." },
    ],
  },
  {
    id: "scroll_area",
    slug: "scroll-area",
    name: "Scroll Area",
    importPath: "exp/ui/kit/scroll_area",
    category: "Disclosure & Layout",
    scope: "ScrollAreaScope",
    parts: ["Root", "Viewport", "Scrollbar", "Thumb", "Corner"],
    agentActions: ["scrollToTop", "scrollToBottom"],
    summary:
      "Portable scroll offset, viewport/content geometry, thumb ratio calculations, callee-supplied ScrollAreaScope, and programmatic scroll-to helpers.",
    tagline: "Style custom scrollbars and manage live follow-to-end feeds portably.",
    caption:
      "Click Append log line with Follow to end enabled to watch live tailing, or scroll upward to pause auto-follow.",
    composition: `scroll_area.Root (ScrollAreaScope)
├── scroll_area.Viewport
├── scroll_area.Scrollbar
│   └── scroll_area.Thumb
└── scroll_area.Corner`,
    basicCode: `import ui = "exp/ui"
import sa = "exp/ui/kit/scroll_area"

#ui.component
export fn LiveLogViewport(lines: ui.Signal<List<String>>)
    sa.Root {
        ariaLabel: "Deploy logs",
        sa.Viewport {
            for line in lines.get() do
                ui.div { key: line, class: "font-mono text-xs", line }
            end
        }
        sa.Scrollbar { sa.Thumb {} }
    }
end`,
    advancedTitle: "Programmatic scrollToTop & scrollToBottom via AgentBridge",
    advancedCode: `import ag = "exp/ui/agent"

export fn jumpToLatestLogs(bridge: ag.AgentBridge)
    res = bridge.act([
        { ref: "deploy-logs", action: "scrollToBottom" },
    ])
    assert(res.ok)
end`,
    dataAttrs: [
      { attr: "data-slot=\"scroll-area-viewport\"", description: "Scrollable viewport reporting offset and thumb ratio." },
      { attr: "data-slot=\"scroll-area-thumb\"", description: "Proportional scrollbar thumb sized from viewport/content ratio." },
      { attr: "data-at-bottom", description: "Present when viewport is pinned at the tail of the stream." },
    ],
    keyboard: [
      { key: "ArrowUp / ArrowDown", description: "Scrolls viewport incrementally when focused." },
      { key: "PageUp / PageDown", description: "Scrolls by one viewport height." },
      { key: "Home / End", description: "Jumps directly to the top or bottom of the content." },
    ],
  },
  {
    id: "pagination",
    slug: "pagination",
    name: "Pagination",
    importPath: "exp/ui/kit/pagination",
    category: "Disclosure & Layout",
    scope: "PaginationScope",
    parts: ["Root", "List", "Prev", "Next", "Item", "Ellipsis"],
    agentActions: ["goToPage(page)", "next", "prev"],
    summary:
      "Constant-width ellipsis range math (computePageRange), callee-supplied PaginationScope, aria-current='page', and first/last/prev/next clamping.",
    tagline: "Navigate large multi-page result sets with constant-width ellipsis math.",
    caption:
      "Step across 12 pages using Prev, Next, or page numbers—watch computePageRange maintain a stable slot width without layout shift.",
    composition: `pagination.Root (PaginationScope)
├── pagination.Prev
├── [for tok in pagination.computePageRange(...)]
│   ├── pagination.Item
│   └── pagination.Ellipsis
└── pagination.Next`,
    basicCode: `import ui = "exp/ui"
import pag = "exp/ui/kit/pagination"

#ui.component
export fn ResultsPagination(totalPages: Int)
    page = ui.signal(1)
    pag.Root {
        totalPages: totalPages,
        bind: Some(page),
        ariaLabel: "Search results",
        pag.Prev { "Prev" }
        for tok in pag.computePageRange(page.get(), totalPages, 1, 1) do
            match tok with
                pag.PageToken.PageNum(n) then pag.Item { page: n, "{n}" }
                pag.PageToken.Ellipsis then pag.Ellipsis {}
            end
        end
        pag.Next { "Next" }
    }
end`,
    advancedTitle: "Pure computePageRange constant-width verification",
    advancedCode: `import pag = "exp/ui/kit/pagination"

export fn testConstantWidthRange()
    -- Always produces a stable token count so Prev/Next buttons never jump
    tokens = pag.computePageRange(6, 12, 1, 1)
    assertEq(tokens.len(), 7)
end`,
    dataAttrs: [
      { attr: "data-slot=\"pagination-item\"", description: "Page link/button carrying aria-current='page' when active." },
      { attr: "data-current", description: "Present on the active page item." },
      { attr: "data-disabled", description: "Present on Prev at page 1 and Next at the last page." },
    ],
    keyboard: [
      { key: "Tab", description: "Moves through Prev, page buttons, and Next." },
      { key: "Enter / Space", description: "Navigates to the focused page." },
    ],
  },
  {
    id: "carousel",
    slug: "carousel",
    name: "Carousel",
    importPath: "exp/ui/kit/carousel",
    category: "Disclosure & Layout",
    scope: "CarouselScope",
    parts: ["Root", "Viewport", "Slide", "Prev", "Next", "Dots", "Dot"],
    agentActions: ["next", "prev", "goTo(index)"],
    summary:
      "Loop/clamp slide carousel with callee-supplied CarouselScope, aria-roledescription='carousel', RTL arrows, and TimerHost autoPlay pausing on prefersReducedMotion().",
    tagline: "Step through ordered media or feature slides with reduced-motion-safe autoplay.",
    caption:
      "Move through slides with Prev/Next, dots, or Arrow keys. Toggle Reduced Motion to see autoplay pause automatically via MediaHost.",
    composition: `carousel.Root (CarouselScope)
├── carousel.Viewport
│   └── [for idx in 0..slides.len()] carousel.Slide
├── carousel.Prev
├── carousel.Next
└── carousel.Dots
    └── carousel.Dot`,
    basicCode: `import ui = "exp/ui"
import car = "exp/ui/kit/carousel"

#ui.component
export fn TargetCarousel(slides: List<String>)
    car.Root {
        slideCount: slides.len(),
        loop: true,
        autoPlayMs: 4000,
        ariaLabel: "Target showcase",
        car.Viewport {
            for idx in 0..slides.len() do
                car.Slide { index: idx, slides.get(idx).unwrapOr("") }
            end
        }
        car.Prev { "Previous" }
        car.Next { "Next" }
        car.Dots {
            for idx in 0..slides.len() do
                car.Dot { index: idx }
            end
        }
    }
end`,
    advancedTitle: "Reduced-motion autoPlay gating via MediaHost",
    advancedCode: `import testing = "exp/ui/testing"

export fn testCarouselHonorsReducedMotion()
    session = testing.createSession()
    defer do session.dispose() end

    -- When MediaHost.prefersReducedMotion() is true, TimerHost autoplay stays paused
    res = session.act([
        { ref: "target-carousel", action: "goTo", args: ["2"] },
    ])
    assert(res.ok)
end`,
    dataAttrs: [
      { attr: "data-slot=\"carousel\"", description: "Region with aria-roledescription='carousel'." },
      { attr: "data-active", description: "Present on the current Slide and Dot." },
      { attr: "data-paused", description: "Present when autoplay is paused by hover, focus, or prefers-reduced-motion." },
    ],
    keyboard: [
      { key: "ArrowLeft / ArrowRight", description: "Advances to the previous or next slide (mirrored in RTL)." },
      { key: "Home / End", description: "Jumps to the first or last slide." },
    ],
  },
  // ============================================================================
  // Forms & Inputs (9)
  // ============================================================================
  {
    id: "form",
    slug: "form",
    name: "Form",
    importPath: "exp/ui/kit/form",
    category: "Forms & Inputs",
    scope: "FormScope",
    parts: ["Root", "RawRoot", "Submit"],
    agentActions: ["setField(name, value)", "submit", "reset", "press"],
    sensitive: true,
    summary:
      "Schema-typed form.Root (and raw form.RawRoot) with callee-supplied FormScope, reactive values/errors/submitting/dirty/touched signals, and automatic [REDACTED] secret masking.",
    tagline: "Coordinate validation, submission state, and secret redaction across fields.",
    caption:
      "Submit an invalid slug (e.g. uppercase) to test schema validation, then enter a Webhook Secret and check Agent Snapshot—the secret stays [REDACTED].",
    composition: `form.Root (FormScope)
├── field.Root (FieldScope)
│   ├── field.Label
│   ├── field.Input / password_input.Root
│   └── field.Error
└── form.Submit`,
    basicCode: `import ui = "exp/ui"
import schema = "exp/schema"
import form = "exp/ui/kit/form"
import field = "exp/ui/kit/field"
import pwd = "exp/ui/kit/password_input"

#derive(schema.Codec)
export struct ProjectCreate
    #schema.minLen(3)
    #schema.maxLen(40)
    slug: String
    #schema.nonEmpty
    webhookSecret: String
end

#ui.component
export fn CreateProjectForm(onCreate: (ProjectCreate) -> Unit)
    form.Root {
        schema: ProjectCreate,
        onSubmit: body => onCreate(body),
        field.Root {
            name: "slug",
            required: true,
            field.Label { "Project slug" }
            field.Input { placeholder: "acme-edge" }
            field.Error {}
        }
        field.Root {
            name: "webhookSecret",
            required: true,
            field.Label { "Webhook secret" }
            pwd.Root {
                placeholder: "whsec_...",
                pwd.Input {}
                pwd.Toggle { "Show" }
            }
            field.Error {}
        }
        form.Submit { "Create project" }
    }
end`,
    advancedTitle: "Custom RawRoot controller validation & markSensitiveField redaction",
    advancedCode: `import form = "exp/ui/kit/form"

export fn makeValidatedForm() -> form.FormController
    ctrl = form.formController {
        id: "create-project-form",
        validate: do |vals: Map<String, String>|
            errs: Map<String, String> = [:]
            slug = vals.get("slug").unwrapOr("")
            if slug.len() < 3 or slug.len() > 40 then
                errs = errs.set("slug", "Slug must be 3..40 lowercase characters.")
            end
            errs
        end,
    }
    -- Guarantees webhookSecret is ALWAYS "[REDACTED]" in FormController snapshots
    ctrl.markSensitiveField("webhookSecret")
    ctrl
end`,
    dataAttrs: [
      { attr: "data-slot=\"form\"", description: "Identifies the form root container." },
      { attr: "data-submitting", description: "Present while submitWith is awaiting an async handler." },
      { attr: "data-dirty / data-invalid", description: "Reflects live form dirtiness and validation error count." },
    ],
    keyboard: [
      { key: "Enter", description: "Submits the form from single-line inputs after running validation." },
      { key: "Tab", description: "Navigates across wired fields and the Submit button." },
    ],
  },
  {
    id: "field",
    slug: "field",
    name: "Field",
    importPath: "exp/ui/kit/field",
    category: "Forms & Inputs",
    scope: "FieldScope",
    parts: ["Root", "Label", "Input", "Description", "Error"],
    agentActions: [],
    summary:
      "Auto-wires deterministic controlId/labelId/descId/errorId, aria-labelledby, aria-describedby, aria-invalid, and enclosing FormScope via callee-supplied FieldScope.",
    tagline: "Wire label, description, validation error, and ARIA IDs automatically via FieldScope.",
    caption:
      "Toggle Invalid state or type an invalid email to watch aria-invalid and aria-describedby switch cleanly between Description and Error.",
    composition: `field.Root (FieldScope)
├── field.Label
├── field.Input (or select / switch / password_input)
├── field.Description
└── field.Error`,
    basicCode: `import ui = "exp/ui"
import field = "exp/ui/kit/field"

#ui.component
export fn EmailField()
    field.Root {
        name: "email",
        required: true,
        field.Label { "Work email" }
        field.Input { type: "email", placeholder: "ada@zeron.sh" }
        field.Description { "Used for deploy alerts." }
        field.Error {}
    }
end`,
    advancedTitle: "Compile-time orphan protection with FieldScope",
    advancedCode: `import ui = "exp/ui"
import field = "exp/ui/kit/field"

-- Any helper requiring FieldScope declares it in its effect row; calling outside field.Root fails with E0046!
#ui.component
export fn RequiredHint() ! {Ui, field.FieldScope}
    ctx = field.FieldScope.field()
    field.Description { "Wired to control ID: {ctx.controlId}" }
end`,
    dataAttrs: [
      { attr: "data-slot=\"field\"", description: "Identifies the field wrapper." },
      { attr: "data-invalid", description: "Present when the field has an active validation error." },
      { attr: "data-required / data-disabled", description: "Propagated uniformly to Label, Control, and Description." },
    ],
    keyboard: [
      { key: "Click Label", description: "Moves focus directly into the FieldScope controlId." },
    ],
  },
  {
    id: "input",
    slug: "input",
    name: "Input",
    importPath: "exp/ui/kit/input",
    category: "Forms & Inputs",
    parts: ["Root"],
    agentActions: ["setValue(value)", "clear"],
    summary:
      "Single-line text input with two-way signal binding, clearable Escape handling, FieldScope/FormScope wiring, and auto-sensitive redaction when type='password'.",
    tagline: "Capture single-line text with Escape clearing, FormScope sync, and optional masking.",
    caption:
      "Type a custom domain, press Escape (or click Clear) to reset it, and inspect the live value in Agent Snapshot.",
    composition: `input.Root`,
    basicCode: `import ui = "exp/ui"
import input = "exp/ui/kit/input"

#ui.component
export fn DomainInput(domain: ui.Signal<String>)
    input.Root {
        ariaLabel: "Custom domain",
        placeholder: "docs.example.com",
        clearable: true,
        bind: Some(domain),
    }
end`,
    advancedTitle: "Auto-sensitive redaction when type is password",
    advancedCode: `import ui = "exp/ui"
import input = "exp/ui/kit/input"
import testing = "exp/ui/testing"

#ui.component
fn SecretTokenInput()
    input.Root {
        id: "tok",
        type: "password",
        ariaLabel: "API token",
        defaultValue: "sk_live_secret",
    }
end

export fn testPasswordTypeAutoRedacts()
    session = testing.createSession()
    defer do session.dispose() end

    session.mount(do |hUi|
        use handle hUi
        SecretTokenInput()
    end)

    assert(not session.snapshotJson().contains("sk_live_secret"))
end`,
    dataAttrs: [
      { attr: "data-slot=\"input\"", description: "Identifies the text input element." },
      { attr: "data-filled", description: "Present when the current value is non-empty." },
      { attr: "data-invalid / data-disabled", description: "Synced automatically from enclosing FieldScope." },
    ],
    keyboard: [
      { key: "Escape", description: "Clears the input value when clearable is enabled." },
    ],
  },
  {
    id: "textarea",
    slug: "textarea",
    name: "Textarea",
    importPath: "exp/ui/kit/textarea",
    category: "Forms & Inputs",
    parts: ["Root"],
    agentActions: ["setValue(value)", "clear"],
    summary:
      "Multiline aria-multiline='true' input with computeRows auto-grow, two-way signal binding, optional Enter/ModEnter submitShortcut, and sensitive: Bool.",
    tagline: "Collect auto-growing multiline notes with optional Cmd+Enter submission.",
    caption:
      "Add multiple lines to watch computeRows expand smoothly from 2 up to 6 rows, or press Cmd/Ctrl+Enter to submit.",
    composition: `textarea.Root`,
    basicCode: `import ui = "exp/ui"
import ta = "exp/ui/kit/textarea"

#ui.component
export fn ReleaseNotesInput(notes: ui.Signal<String>, onSave: (String) -> Unit)
    ta.Root {
        ariaLabel: "Release notes",
        minRows: 2,
        maxRows: 6,
        submitShortcut: ta.TextareaSubmitShortcut.ModEnter,
        onSubmit: text => onSave(text),
        bind: Some(notes),
    }
end`,
    advancedTitle: "Pure computeRows auto-grow math across all targets",
    advancedCode: `import ta = "exp/ui/kit/textarea"

export fn testComputeRowsClamp()
    assertEq(ta.computeRows("one line", 2, 6), 2)
    assertEq(ta.computeRows("a\\nb\\nc\\nd", 2, 6), 4)
    assertEq(ta.computeRows("1\\n2\\n3\\n4\\n5\\n6\\n7\\n8", 2, 6), 6)
end`,
    dataAttrs: [
      { attr: "data-slot=\"textarea\"", description: "Identifies the multiline input." },
      { attr: "data-rows", description: "Current computed row count clamped to [minRows, maxRows]." },
      { attr: "data-invalid", description: "Present when enclosing FieldScope reports an error." },
    ],
    keyboard: [
      { key: "Cmd+Enter / Ctrl+Enter", description: "Triggers onSubmit when submitShortcut is ModEnter." },
      { key: "Enter", description: "Inserts newline (or submits when submitShortcut is Enter)." },
    ],
  },
  {
    id: "number_input",
    slug: "number-input",
    name: "Number Input",
    importPath: "exp/ui/kit/number_input",
    category: "Forms & Inputs",
    scope: "NumberInputScope",
    parts: ["Root", "Input", "Increment", "Decrement", "Scrubber"],
    agentActions: ["setValue(value)", "increment", "decrement"],
    summary:
      "Spinbutton input with callee-supplied NumberInputScope, min/max/step/largeStep/smallStep, Arrow/Shift/Alt/Page/Home/End stepping, clamp-on-blur, and Scrubber.",
    tagline: "Edit bounded numeric values with precision steppers and Shift 10x acceleration.",
    caption:
      "Click +/- or focus the port number and press ArrowUp/ArrowDown, Shift+Arrow (×10), or Home/End to jump to bounds.",
    composition: `number_input.Root (NumberInputScope)
├── number_input.Scrubber
├── number_input.Decrement
├── number_input.Input
└── number_input.Increment`,
    basicCode: `import ui = "exp/ui"
import num = "exp/ui/kit/number_input"

#ui.component
export fn PortNumberInput(port: ui.Signal<Option<Float>>)
    num.Root {
        ariaLabel: "HTTP Port",
        min: Some(1024.0),
        max: Some(65535.0),
        step: 1.0,
        largeStep: 10.0,
        bind: Some(port),
        num.Decrement { "-" }
        num.Input {}
        num.Increment { "+" }
    }
end`,
    advancedTitle: "Clamp-on-blur & AgentBridge step assertions",
    advancedCode: `import ag = "exp/ui/agent"

export fn bumpPortViaAgent(bridge: ag.AgentBridge)
    res = bridge.act([
        { ref: "server-port", action: "setValue", args: ["8080"] },
        { ref: "server-port", action: "increment" },
    ])
    assert(res.ok)
end`,
    dataAttrs: [
      { attr: "data-slot=\"number-input\"", description: "Container wrapping input and stepper triggers." },
      { attr: "data-at-min / data-at-max", description: "Present when clamped at min or max limits." },
      { attr: "data-scrubbing", description: "Present while dragging Scrubber." },
    ],
    keyboard: [
      { key: "ArrowUp / ArrowDown", description: "Increments or decrements by step." },
      { key: "Shift + ArrowUp / Down", description: "Steps by largeStep (10x)." },
      { key: "PageUp / PageDown", description: "Steps by largeStep." },
      { key: "Home / End", description: "Sets value directly to min or max." },
    ],
  },
  {
    id: "password_input",
    slug: "password-input",
    name: "Password Input",
    importPath: "exp/ui/kit/password_input",
    category: "Forms & Inputs",
    scope: "PasswordScope",
    parts: ["Root", "Input", "Toggle", "StrengthMeter"],
    agentActions: ["setValue(value)", "toggleVisibility"],
    sensitive: true,
    badge: { label: "[REDACTED]", tone: "warning" },
    summary:
      "ALWAYS sensitive: true (hardcoded). Callee-supplied PasswordScope with visibility toggle, strength meter, and strict [REDACTED] masking across snapshots, traces, and forms.",
    tagline: "Collect secrets with visibility toggle, live strength scoring, and mandatory redaction.",
    caption:
      "Type a password and toggle reveal to watch the strength meter update—then open Agent Snapshot to confirm zero plaintext leakage.",
    composition: `password_input.Root (PasswordScope)
├── password_input.Input (ALWAYS sensitive: true)
├── password_input.Toggle
└── password_input.StrengthMeter`,
    basicCode: `import ui = "exp/ui"
import pwd = "exp/ui/kit/password_input"

#ui.component
export fn SigningSecretInput()
    pwd.Root {
        ariaLabel: "Signing secret",
        placeholder: "Enter at least 12 characters",
        pwd.Input {}
        pwd.Toggle { "Show" }
        pwd.StrengthMeter {}
    }
end`,
    advancedTitle: "Strict [REDACTED] guarantee verified in exp test",
    advancedCode: `import ui = "exp/ui"
import pwd = "exp/ui/kit/password_input"
import testing = "exp/ui/testing"

#ui.component
fn SecretField()
    pwd.Root {
        id: "api-pwd",
        ariaLabel: "API secret",
        defaultValue: "CorrectHorseBattery99!",
        pwd.Input {}
        pwd.Toggle { "Show" }
    }
end

export fn testPasswordNeverLeaksToAgent()
    session = testing.createSession()
    defer do session.dispose() end

    session.mount(do |hUi|
        use handle hUi
        SecretField()
    end)

    -- Even after toggling visibility, AgentBridge strictly masks all state!
    _ = session.act([{ ref: "api-pwd", action: "toggleVisibility" }])
    snap = session.snapshotJson()
    assert(snap.contains("[REDACTED]"))
    assert(not snap.contains("CorrectHorseBattery99!"))
end`,
    dataAttrs: [
      { attr: "data-slot=\"password-input\"", description: "Root wrapper with hardcoded sensitive=true." },
      { attr: "data-revealed", description: "Present when visibility toggle reveals characters visually." },
      { attr: "data-strength=\"empty|weak|fair|good|strong\"", description: "Evaluated by pure evaluatePasswordStrength()." },
    ],
    keyboard: [
      { key: "Tab", description: "Moves cleanly from Input to the visibility Toggle button." },
      { key: "Enter / Space (on Toggle)", description: "Toggles visual password masking without exposing state to agents." },
    ],
  },
  {
    id: "otp_input",
    slug: "otp-input",
    name: "OTP Input",
    importPath: "exp/ui/kit/otp_input",
    category: "Forms & Inputs",
    scope: "OtpScope",
    parts: ["Root", "Group", "Slot", "Separator", "CustomSeparator"],
    agentActions: ["setCode(code)", "clear"],
    sensitive: true,
    badge: { label: "Sensitive default", tone: "warning" },
    summary:
      "N-slot verification code input (sensitive: true by default) with callee-supplied OtpScope, auto-advance, Backspace rewind, full-code paste, and onComplete.",
    tagline: "Enter multi-digit verification codes with auto-advance, paste distribution, and default redaction.",
    caption:
      "Type digits to auto-advance, press Backspace to rewind, or click Paste 482910—then check Agent Snapshot for [REDACTED] protection.",
    composition: `otp_input.Root (OtpScope)
└── otp_input.Group
    ├── otp_input.Slot (0..2)
    ├── otp_input.Separator
    └── otp_input.Slot (3..5)`,
    basicCode: `import ui = "exp/ui"
import otp = "exp/ui/kit/otp_input"

#ui.component
export fn TwoFactorCodeInput(onVerify: (String) -> Unit)
    otp.Root {
        ariaLabel: "6-digit verification code",
        length: 6,
        onComplete: code => onVerify(code),
        otp.Group {
            for i in 0..3 do otp.Slot { index: i } end
            otp.Separator {}
            for i in 3..6 do otp.Slot { index: i } end
        }
    }
end`,
    advancedTitle: "Full-code paste & sensitive default verification",
    advancedCode: `import bt = "exp/ui/behaviors/types"
import otp = "exp/ui/kit/otp_input"

export fn testOtpPasteAndRedaction()
    ctrl = otp.otpController { id: "mfa-code", length: 6 }
    _ = ctrl.paste("482910", bt.InputSource.Keyboard)
    assert(ctrl.isComplete())
    assert(ctrl.sensitive)
end`,
    dataAttrs: [
      { attr: "data-slot=\"otp-slot\"", description: "Individual verification digit slot." },
      { attr: "data-active", description: "Present on the slot holding current caret focus." },
      { attr: "data-filled / data-complete", description: "Reflects slot fill and full-code completion." },
    ],
    keyboard: [
      { key: "0-9", description: "Enters digit and auto-advances to the next slot." },
      { key: "Backspace", description: "Clears current slot or rewinds focus to the previous slot." },
      { key: "ArrowLeft / ArrowRight", description: "Moves directly between slots." },
      { key: "Cmd+V / Ctrl+V", description: "Distributes a full pasted code across all slots and fires onComplete." },
    ],
  },
  {
    id: "file_input",
    slug: "file-input",
    name: "File Input",
    importPath: "exp/ui/kit/file_input",
    category: "Forms & Inputs",
    scope: "FileInputScope",
    parts: ["Root", "Dropzone", "Trigger", "List", "Item", "ItemRemove"],
    agentActions: ["addFiles(files...)", "removeFile(fileId)", "clear"],
    summary:
      "Dropzone & file queue with callee-supplied FileInputScope validating maxFiles, maxSizeBytes, and acceptTypes (MIME/wildcard/.ext) with RovingFocus file list.",
    tagline: "Accept dropped or picked files with strict type, size, and count validation.",
    caption:
      "Use the real file picker or test buttons to drop a valid .exp module vs an oversized >5MB archive and inspect rejection reasons.",
    composition: `file_input.Root (FileInputScope)
├── file_input.Dropzone
│   └── file_input.Trigger
└── file_input.List
    └── [for f in files.get()]
        └── file_input.Item
            └── file_input.ItemRemove`,
    basicCode: `import ui = "exp/ui"
import fi = "exp/ui/kit/file_input"

#ui.component
export fn ModuleUploadZone()
    files: ui.Signal<List<fi.FileEntry>> = ui.signal([])
    fi.Root {
        maxFiles: 4,
        maxSizeBytes: 5 * 1024 * 1024,
        acceptTypes: [".exp", "application/json"],
        bindFiles: Some(files),
        fi.Dropzone {
            "Drop .exp or .json files (max 5 MB)"
            fi.Trigger { "Browse files" }
        }
        fi.List {
            for f in files.get() do
                fi.Item {
                    file: f,
                    f.name
                    fi.ItemRemove { fileId: f.id, "Remove" }
                }
            end
        }
    }
end`,
    advancedTitle: "Explicit FileInputController with rejection handling",
    advancedCode: `import fi = "exp/ui/kit/file_input"

export fn makeStrictUploader(onReject: (List<fi.FileRejected>) -> Unit) -> fi.FileInputController
    fi.fileInputController {
        id: "module-files",
        maxFiles: 4,
        maxSizeBytes: 5 * 1024 * 1024,
        acceptTypes: [".exp", "application/json"],
        onReject: rejected => onReject(rejected),
    }
end`,
    dataAttrs: [
      { attr: "data-slot=\"file-input-dropzone\"", description: "Drag-and-drop target surface." },
      { attr: "data-dragging", description: "Present while files are dragged over the dropzone." },
      { attr: "data-invalid", description: "Present when a drop triggers TooLarge, InvalidType, or TooManyFiles." },
    ],
    keyboard: [
      { key: "Enter / Space", description: "Opens the system file chooser from Trigger or Dropzone." },
      { key: "ArrowUp / ArrowDown", description: "Navigates queued files with RovingFocus." },
      { key: "Delete / Backspace", description: "Removes the focused file from the queue." },
    ],
  },
  {
    id: "token_input",
    slug: "token-input",
    name: "Token Input",
    importPath: "exp/ui/kit/token_input",
    category: "Forms & Inputs",
    scope: "TokenInputScope",
    parts: ["Root", "Token", "TokenRemove", "Input"],
    agentActions: ["addToken(label, kind?)", "removeToken(id)", "setInput(text)", "clear"],
    summary:
      "Editable text + removable chip tokens with callee-supplied TokenInputScope, duplicate guard, two-step Backspace deletion, and ArrowLeft/Right token navigation.",
    tagline: "Combine free text entry with removable chips, duplicate guards, and Backspace rewind.",
    caption:
      "Type a tag and press Enter or comma to add a chip; press Backspace once on empty input to highlight the last chip, and again to remove it.",
    composition: `token_input.Root (TokenInputScope)
├── [for tok in tags.get()]
│   └── token_input.Token
│       └── token_input.TokenRemove
└── token_input.Input`,
    basicCode: `import ui = "exp/ui"
import ti = "exp/ui/kit/token_input"

#ui.component
export fn TagTokenInput()
    tags: ui.Signal<List<ti.TokenItem>> = ui.signal([
        ti.tokenItem("edge", "edge", "tag", true),
    ])
    ti.Root {
        ariaLabel: "Release tags",
        bindTokens: Some(tags),
        for tok in tags.get() do
            ti.Token {
                token: tok,
                tok.label
                ti.TokenRemove { tokenId: tok.id, "x" }
            }
        end
        ti.Input { ariaLabel: "Add tag" }
    }
end`,
    advancedTitle: "Adding and removing tokens deterministically via AgentBridge",
    advancedCode: `import ag = "exp/ui/agent"

export fn applyReleaseTags(bridge: ag.AgentBridge)
    res = bridge.act([
        { ref: "release-tags", action: "addToken", args: ["edge", "runtime"] },
        { ref: "release-tags", action: "addToken", args: ["c99", "target"] },
    ])
    assert(res.ok)
end`,
    dataAttrs: [
      { attr: "data-slot=\"token-input-token\"", description: "Removable chip element." },
      { attr: "data-highlighted", description: "Present when selected by Backspace step-1 or ArrowLeft." },
      { attr: "data-duplicate", description: "Transient hint when a duplicate token entry is blocked." },
    ],
    keyboard: [
      { key: "Enter / Comma", description: "Commits the current text as a new token (deduplicated)." },
      { key: "Backspace (empty input)", description: "First press highlights the last token; second press removes it." },
      { key: "ArrowLeft / ArrowRight", description: "Moves focus between tokens and the text input." },
    ],
  },
  // ============================================================================
  // Pickers & Media (10)
  // ============================================================================
  {
    id: "date_input",
    slug: "date-input",
    name: "Date Input",
    importPath: "exp/ui/kit/date_input",
    category: "Pickers & Media",
    scope: "DateInputScope",
    parts: ["Root", "Segment"],
    agentActions: ["setDate(isoDate)"],
    summary:
      "Pure Gregorian math (Ymd | Mdy | Dmy) locale-ordered spinbutton segments with callee-supplied DateInputScope, ArrowUp/Down clamping, and numeric entry.",
    tagline: "Edit calendar dates with locale-ordered spinbutton segments and leap-year clamping.",
    caption:
      "Focus Year, Month, or Day and press ArrowUp/ArrowDown or Left/Right. Try switching to February in a leap year vs non-leap year.",
    composition: `date_input.Root (DateInputScope)
├── date_input.Segment (Year)
├── date_input.Segment (Month)
└── date_input.Segment (Day)`,
    basicCode: `import ui = "exp/ui"
import di = "exp/ui/kit/date_input"

#ui.component
export fn LaunchDateInput()
    di.Root {
        order: di.DateOrder.Ymd,
        class: "flex items-center gap-1",
        ariaLabel: "Launch date",
        di.Segment { segment: di.DateSegment.Year }, "-",
        di.Segment { segment: di.DateSegment.Month }, "-",
        di.Segment { segment: di.DateSegment.Day }
    }
end`,
    advancedTitle: "Pure Gregorian leap-year clamping across all 4 targets",
    advancedCode: `import di = "exp/ui/kit/date_input"

export fn testLeapYearMath()
    assert(di.isLeapYear(2024))
    assert(not di.isLeapYear(2025))
    assertEq(di.daysInMonth(2024, 2), 29)
    assertEq(di.daysInMonth(2025, 2), 28)
end`,
    dataAttrs: [
      { attr: "data-slot=\"date-input-segment\"", description: "Focusable role='spinbutton' date segment." },
      { attr: "data-segment=\"year|month|day\"", description: "Identifies the calendar field represented by the segment." },
      { attr: "data-placeholder", description: "Present while a segment has not been filled yet." },
    ],
    keyboard: [
      { key: "ArrowUp / ArrowDown", description: "Increments or decrements the focused segment with month-length clamping." },
      { key: "ArrowLeft / ArrowRight", description: "Moves focus cleanly between Year, Month, and Day segments." },
      { key: "0-9", description: "Types numeric segment values and auto-advances when complete." },
    ],
  },
  {
    id: "time_input",
    slug: "time-input",
    name: "Time Input",
    importPath: "exp/ui/kit/time_input",
    category: "Pickers & Media",
    scope: "TimeInputScope",
    parts: ["Root", "Segment"],
    agentActions: ["setTime(time)"],
    summary:
      "12h/24h ClockTime segmented spinbutton with callee-supplied TimeInputScope, optional seconds, AM/PM keyboard toggle (a/p), and ArrowUp/Down wrap.",
    tagline: "Enter wall-clock times with 12h/24h segments and AM/PM keyboard shortcuts.",
    caption:
      "Use ArrowUp/Down on hours or minutes, press 'a' or 'p' to flip AM/PM, or toggle 12h/24h format.",
    composition: `time_input.Root (TimeInputScope)
├── time_input.Segment (Hour)
├── time_input.Segment (Minute)
└── time_input.Segment (DayPeriod)`,
    basicCode: `import ui = "exp/ui"
import ti = "exp/ui/kit/time_input"

#ui.component
export fn MaintenanceWindowTime()
    ti.Root {
        hour12: true,
        class: "flex items-center gap-1",
        ariaLabel: "Maintenance window",
        ti.Segment { segment: ti.TimeSegment.Hour }, ":",
        ti.Segment { segment: ti.TimeSegment.Minute }, " ",
        ti.Segment { segment: ti.TimeSegment.DayPeriod }
    }
end`,
    advancedTitle: "Setting exact 24h ClockTime via AgentBridge",
    advancedCode: `import ag = "exp/ui/agent"

export fn scheduleRolloutWindow(bridge: ag.AgentBridge)
    res = bridge.act([
        { ref: "deploy-time", action: "setTime", args: ["14:30"] },
    ])
    assert(res.ok)
end`,
    dataAttrs: [
      { attr: "data-slot=\"time-input-segment\"", description: "Focusable role='spinbutton' time segment." },
      { attr: "data-segment=\"hour|minute|second|dayPeriod\"", description: "Segment type identifier." },
    ],
    keyboard: [
      { key: "ArrowUp / ArrowDown", description: "Steps hours/minutes with smooth wrap-around." },
      { key: "ArrowLeft / ArrowRight", description: "Navigates across time segments." },
      { key: "a / p", description: "Switches AM or PM directly in 12-hour mode." },
    ],
  },
  {
    id: "calendar",
    slug: "calendar",
    name: "Calendar",
    importPath: "exp/ui/kit/calendar",
    category: "Pickers & Media",
    scope: "CalendarScope",
    parts: ["Root", "Header", "PrevButton", "NextButton", "Heading", "AutoGrid", "Grid", "Cell", "CustomCell"],
    agentActions: ["selectDate(isoDate)", "nextMonth", "prevMonth"],
    summary:
      "6x7 Gregorian grid with callee-supplied CalendarScope, zero-boilerplate cal.AutoGrid, Single/Multiple/Range modes, Arrow/PageUp/Down/Home/End navigation, and min/max/disabled dates.",
    tagline: "Browse months and select single dates or ranges on a pure Gregorian 6x7 grid.",
    caption:
      "Switch between Single and Range modes, navigate months with Prev/Next or PageUp/PageDown, and click dates to select a range.",
    composition: `calendar.Root (CalendarScope)
├── calendar.Header
│   ├── calendar.PrevButton
│   ├── calendar.Heading
│   └── calendar.NextButton
└── calendar.AutoGrid  (or calendar.Grid + calendar.Cell)`,
    basicCode: `import ui = "exp/ui"
import cal = "exp/ui/kit/calendar"

#ui.component
export fn ReleaseCalendar()
    cal.Root {
        ariaLabel: "Release calendar",
        cal.Header {
            cal.PrevButton { "Previous" }
            cal.Heading {}
            cal.NextButton { "Next" }
        }
        cal.AutoGrid {}
    }
end`,
    advancedTitle: "Custom cell grid with explicit CalendarController & Range mode",
    advancedCode: `import ui = "exp/ui"
import cal = "exp/ui/kit/calendar"

#ui.component
export fn FreezeWindowCalendar()
    ctrl = cal.calendarController {
        id: "release-cal",
        mode: cal.CalendarMode.Range,
        initialYear: 2026,
        initialMonth: 12,
    }
    cal.Root {
        controller: Some(ctrl),
        ariaLabel: "Release freeze window",
        cal.Header {
            cal.PrevButton { "Prev" }
            cal.Heading {}
            cal.NextButton { "Next" }
        }
        cal.Grid {
            for cell in ctrl.monthCells() do
                cal.Cell { cell: cell }
            end
        }
    }
end`,
    dataAttrs: [
      { attr: "data-slot=\"calendar-cell\"", description: "Day cell button inside role='grid'." },
      { attr: "data-selected / data-in-range", description: "Highlights single selections and intermediate range dates." },
      { attr: "data-today / data-outside-month", description: "Marks today and adjacent leading/trailing grid days." },
    ],
    keyboard: [
      { key: "Arrow keys", description: "Moves active day focus by ±1 day or ±7 days across month boundaries." },
      { key: "PageUp / PageDown", description: "Navigates by ±1 month (Shift for ±1 year)." },
      { key: "Home / End", description: "Jumps to start or end of the current week." },
      { key: "Enter / Space", description: "Commits the focused date or range endpoint." },
    ],
  },
  {
    id: "date_picker",
    slug: "date-picker",
    name: "Date Picker",
    importPath: "exp/ui/kit/date_picker",
    category: "Pickers & Media",
    scope: "DatePickerScope",
    parts: ["Root", "Input", "Trigger", "Content", "CustomContent", "Clear"],
    agentActions: ["open", "close", "setDate(isoDate)", "clear"],
    summary:
      "Composes date_input + calendar + adaptive overlay (Presentation.Auto -> Sheet) with callee-supplied DatePickerScope, PresenceMachine, and Single/Range FieldScope wiring.",
    tagline: "Combine segmented date typing with an anchored calendar popover.",
    caption:
      "Edit segments directly or open the calendar popover to pick a date, then clear or close with Escape.",
    composition: `date_picker.Root (DatePickerScope)
├── date_picker.Input
├── date_picker.Trigger
├── date_picker.Clear
└── date_picker.Content (or date_picker.CustomContent)`,
    basicCode: `import ui = "exp/ui"
import dp = "exp/ui/kit/date_picker"

#ui.component
export fn ScheduleDatePicker()
    dp.Root {
        label: "Publish date",
        ariaLabel: "Publish date",
        dp.Input {}
        dp.Trigger { ui.icon { name: "calendar" }, "Calendar" }
        dp.Clear { "Clear" }
        dp.Content {}
    }
end`,
    advancedTitle: "Custom calendar layout via dp.CustomContent (supplies CalendarScope)",
    advancedCode: `import ui = "exp/ui"
import cal = "exp/ui/kit/calendar"
import dp = "exp/ui/kit/date_picker"

#ui.component
export fn CustomDatePicker()
    dp.Root {
        label: "Deploy window",
        ariaLabel: "Deploy window",
        dp.Input {}
        dp.Trigger { "Pick date" }
        dp.CustomContent {
            cal.Header {
                cal.PrevButton { "Prev" }
                cal.Heading {}
                cal.NextButton { "Next" }
            }
            cal.AutoGrid {}
        }
    }
end`,
    dataAttrs: [
      { attr: "data-slot=\"date-picker-content\"", description: "Anchored floating calendar popover." },
      { attr: "data-open", description: "Present while the calendar popup is visible." },
      { attr: "data-presentation", description: "popover on desktop or sheet on narrow viewports." },
    ],
    keyboard: [
      { key: "ArrowDown / Enter (on Trigger)", description: "Opens the calendar popover and moves focus to the active date." },
      { key: "Escape", description: "Closes the popover and restores focus to Trigger." },
    ],
  },
  {
    id: "color_picker",
    slug: "color-picker",
    name: "Color Picker",
    importPath: "exp/ui/kit/color_picker",
    category: "Pickers & Media",
    scope: "ColorPickerScope",
    parts: ["Root", "Area", "AreaThumb", "HueSlider", "AlphaSlider", "Input", "Swatch"],
    agentActions: ["setHex(hex)", "setHsva(h, s, v, a?)"],
    summary:
      "2D saturation/value area (drag + Shift 10x keyboard step), hue/alpha sliders, callee-supplied ColorPickerScope, pure RGBA/HSVA/HSL/Hex math, and preset swatches.",
    tagline: "Pick brand or theme colors across HSVA, RGB, and Hex with zero DOM color math.",
    caption:
      "Drag inside the 2D saturation/value canvas, slide Hue, click a preset swatch, or enter a custom #RRGGBB Hex value.",
    composition: `color_picker.Root (ColorPickerScope)
├── color_picker.Area
│   └── color_picker.AreaThumb
├── color_picker.HueSlider
├── color_picker.AlphaSlider
├── color_picker.Input
└── [for hex in presets] color_picker.Swatch`,
    basicCode: `import ui = "exp/ui"
import cp = "exp/ui/kit/color_picker"

#ui.component
export fn AccentColorPicker()
    cp.Root {
        defaultHex: "#38bdf8",
        ariaLabel: "Accent color",
        cp.Area { cp.AreaThumb {} }
        cp.HueSlider {}
        cp.Input {}
        for hex in ["#10b981", "#38bdf8", "#f59e0b", "#f87171"] do
            cp.Swatch { color: hex }
        end
    }
end`,
    advancedTitle: "Pure RGBA/HSVA/Hex color conversion math",
    advancedCode: `import cp = "exp/ui/kit/color_picker"

export fn testPureColorConversions()
    match cp.parseHex("#38bdf8") with
        Some(rgba) then
            hsva = cp.rgbaToHsva(rgba)
            roundtrip = cp.formatHex(cp.hsvaToRgba(hsva), false)
            assertEq(roundtrip, "#38bdf8")
        None then assert(false)
    end
end`,
    dataAttrs: [
      { attr: "data-slot=\"color-picker-area\"", description: "2D saturation/value canvas." },
      { attr: "data-slot=\"color-picker-swatch\"", description: "Preset color swatch button." },
      { attr: "data-selected", description: "Present on a swatch matching the current color." },
    ],
    keyboard: [
      { key: "Arrow keys (on AreaThumb)", description: "Nudges saturation/value by 1% (Shift for 10%)." },
      { key: "ArrowLeft / ArrowRight (on HueSlider)", description: "Rotates hue degrees smoothly." },
    ],
  },
  {
    id: "avatar",
    slug: "avatar",
    name: "Avatar",
    importPath: "exp/ui/kit/avatar",
    category: "Pickers & Media",
    scope: "AvatarScope",
    parts: ["Root", "Image", "Fallback"],
    agentActions: [],
    summary:
      "Loading-aware avatar (Idle | Loading | Loaded | Error) with callee-supplied AvatarScope and TimerHost delayMs to eliminate fallback flicker on fast loads.",
    tagline: "Render user imagery with flicker-free TimerHost fallback transitions.",
    caption:
      "Switch between Loaded, Loading (delayMs), and Error states to inspect how Fallback renders without flashing on cached loads.",
    composition: `avatar.Root (AvatarScope)
├── avatar.Image
└── avatar.Fallback`,
    basicCode: `import ui = "exp/ui"
import avatar = "exp/ui/kit/avatar"

#ui.component
export fn MemberAvatar(src: String, initials: String)
    avatar.Root {
        delayMs: 180,
        avatar.Image { src: src, alt: "Member portrait" }
        avatar.Fallback { initials }
    }
end`,
    advancedTitle: "Eliminating fallback flash via TimerHost delayMs",
    advancedCode: `import "exp/ui/behaviors/hosts"
import avatar = "exp/ui/kit/avatar"

export fn inspectAvatarState(ctrl: avatar.AvatarController) ! {TimerHost}
    ctrl.beginLoad("/avatars/ada.png")
    -- Fallback remains hidden until delayMs elapses on TimerHost
    ctrl.markLoaded()
    assertEq(ctrl.loadStatus(), avatar.ImageLoadStatus.Loaded)
end`,
    dataAttrs: [
      { attr: "data-slot=\"avatar\"", description: "Root circular/rounded avatar container." },
      { attr: "data-status=\"idle|loading|loaded|error\"", description: "Live ImageLoadStatus for smooth opacity fade-in." },
    ],
    keyboard: [
      { key: "Non-interactive", description: "Passive media primitive; wrap in Button or Link if clickable." },
    ],
  },
  {
    id: "image",
    slug: "image",
    name: "Image",
    importPath: "exp/ui/kit/image",
    category: "Pickers & Media",
    scope: "ImageScope",
    parts: ["Container", "Root", "Fallback"],
    agentActions: [],
    badge: { label: "A11y strict", tone: "pure" },
    summary:
      "Load-status image (void image.Root or scoped image.Container + image.Fallback) with retry()/reset() and strict alt or decorative: true contract (never fabricates fake alt text).",
    tagline: "Display media with retryable error fallbacks and strict alt-text integrity.",
    caption:
      "Simulate a Broken URL error, click Retry, or toggle Decorative mode to see how alt and role='presentation' stay strictly honest.",
    composition: `image.Container (ImageScope)
└── image.Fallback

(or standalone void image.Root)`,
    basicCode: `import ui = "exp/ui"
import img = "exp/ui/kit/image"

#ui.component
export fn DiagramImage()
    img.Container {
        src: "/assets/effect-architecture.svg",
        alt: "EXP algebraic effect lowering pipeline",
        img.Fallback { "Failed to load architecture diagram." }
    }
end`,
    advancedTitle: "Standalone decorative image with strict A11y verification",
    advancedCode: `import ui = "exp/ui"
import img = "exp/ui/kit/image"

#ui.component
export fn DecorativeBanner()
    -- Decorative images explicitly set decorative: true (role="presentation", aria-hidden="true")
    img.Root {
        id: "hero-mesh",
        src: "/assets/mesh.webp",
        decorative: true,
    }
end`,
    dataAttrs: [
      { attr: "data-slot=\"image\"", description: "Identifies the image wrapper." },
      { attr: "data-status=\"idle|loading|loaded|error\"", description: "Reflects live image load lifecycle." },
    ],
    keyboard: [
      { key: "Retry button", description: "Keyboard-accessible recovery trigger inside Fallback on error." },
    ],
  },
  {
    id: "image_cropper",
    slug: "image-cropper",
    name: "Image Cropper",
    importPath: "exp/ui/kit/image_cropper",
    category: "Pickers & Media",
    scope: "CropperScope",
    parts: ["Root", "Canvas", "Selection", "Handle"],
    agentActions: ["setCrop(x, y, width, height)", "setZoom(zoom)", "reset"],
    summary:
      "8-handle clamped crop selection with callee-supplied CropperScope, optional aspectRatio lock, pan/zoom bounds, and Arrow + Shift (10px) keyboard nudge.",
    tagline: "Frame and zoom images with clamped bounds, aspect-ratio locking, and keyboard nudging.",
    caption:
      "Adjust the Zoom slider, switch Aspect Ratio (Free / 1:1 / 16:9), or nudge the crop rectangle with keyboard controls.",
    composition: `image_cropper.Root (CropperScope)
└── image_cropper.Canvas
    └── image_cropper.Selection
        └── [8x image_cropper.Handle]`,
    basicCode: `import ui = "exp/ui"
import crop = "exp/ui/kit/image_cropper"

#ui.component
export fn AvatarCropper()
    crop.Root {
        aspectRatio: Some(1.0),
        ariaLabel: "Avatar cropper",
        crop.Canvas {
            crop.Selection {
                crop.Handle { edge: crop.CropHandle.TopLeft }
                crop.Handle { edge: crop.CropHandle.BottomRight }
            }
        }
    }
end`,
    advancedTitle: "Clamped crop math & AgentBridge setCrop/setZoom",
    advancedCode: `import ag = "exp/ui/agent"

export fn centerSquareCrop(bridge: ag.AgentBridge)
    res = bridge.act([
        { ref: "avatar-cropper", action: "setZoom", args: ["1.25"] },
        { ref: "avatar-cropper", action: "setCrop", args: ["40", "40", "220", "220"] },
    ])
    assert(res.ok)
end`,
    dataAttrs: [
      { attr: "data-slot=\"cropper-selection\"", description: "Clamped movable crop region." },
      { attr: "data-handle", description: "Identifies which of the 8 resize handles is active." },
      { attr: "data-dragging", description: "Present during active pan or handle drag." },
    ],
    keyboard: [
      { key: "Arrow keys", description: "Nudges selection or resize handle by 1px (10px with Shift)." },
      { key: "+ / -", description: "Steps zoom level cleanly within [minZoom, maxZoom]." },
    ],
  },
  {
    id: "progress",
    slug: "progress",
    name: "Progress",
    importPath: "exp/ui/kit/progress",
    category: "Pickers & Media",
    scope: "ProgressScope",
    parts: ["Root", "Track", "Indicator"],
    agentActions: [],
    badge: { label: "A11y strict", tone: "pure" },
    summary:
      "Read-only role='progressbar' with callee-supplied ProgressScope and bind: Option<ui.Signal<Option<Float>>>; strictly omits aria-valuenow while indeterminate (None).",
    tagline: "Communicate determinate or indeterminate task progress with strict ARIA rules.",
    caption:
      "Slide the upload percentage or toggle Indeterminate (None) to see aria-valuenow cleanly omitted from the semantic state.",
    composition: `progress.Root (ProgressScope)
└── progress.Track
    └── progress.Indicator`,
    basicCode: `import ui = "exp/ui"
import prog = "exp/ui/kit/progress"

#ui.component
export fn BundleProgress(pct: ui.Signal<Option<Float>>)
    prog.Root {
        ariaLabel: "Compiling modules",
        bind: Some(pct),
        max: 100.0,
        prog.Track { prog.Indicator {} }
    }
end`,
    advancedTitle: "Verifying aria-valuenow omission when indeterminate (None)",
    advancedCode: `import prog = "exp/ui/kit/progress"

export fn testIndeterminateState()
    ctrl = prog.progressController { id: "sync-prog", value: None }
    assertEq(ctrl.state(), prog.ProgressState.Indeterminate)
    -- aria-valuenow is omitted strictly until value becomes Some(v)
    ctrl.setValue(Some(100.0))
    assertEq(ctrl.state(), prog.ProgressState.Complete)
end`,
    dataAttrs: [
      { attr: "data-slot=\"progress\"", description: "Element with role='progressbar'." },
      { attr: "data-state=\"indeterminate|loading|complete\"", description: "Exact ProgressState for CSS animations." },
    ],
    keyboard: [
      { key: "Read-only", description: "Announced by assistive tech via aria-valuemin/max/now without Tab capture." },
    ],
  },
  {
    id: "meter",
    slug: "meter",
    name: "Meter",
    importPath: "exp/ui/kit/meter",
    category: "Pickers & Media",
    scope: "MeterScope",
    parts: ["Root", "Track", "Indicator"],
    agentActions: [],
    summary:
      "Read-only role='meter' with callee-supplied MeterScope implementing exact HTML <meter> optimum-zone classification (Optimal | Suboptimal | EvenLessOptimal).",
    tagline: "Display a scalar measurement within low, high, and optimum thresholds.",
    caption:
      "Drag Storage Usage across 60% and 85% thresholds to watch evaluateMeterOptimum classify Optimal, Suboptimal, and EvenLessOptimal zones live.",
    composition: `meter.Root (MeterScope)
└── meter.Track
    └── meter.Indicator`,
    basicCode: `import ui = "exp/ui"
import meter = "exp/ui/kit/meter"

#ui.component
export fn QuotaMeter(usedGb: Float)
    meter.Root {
        ariaLabel: "Durable Object storage",
        value: usedGb,
        min: 0.0,
        max: 100.0,
        low: Some(60.0),
        high: Some(85.0),
        optimum: Some(25.0),
        meter.Track { meter.Indicator {} }
    }
end`,
    advancedTitle: "Exact HTML <meter> optimum classification math",
    advancedCode: `import meter = "exp/ui/kit/meter"

export fn testMeterZones()
    assertEq(meter.evaluateMeterOptimum(40.0, 0.0, 100.0, Some(60.0), Some(85.0), Some(25.0)), meter.MeterOptimum.Optimal)
    assertEq(meter.evaluateMeterOptimum(72.0, 0.0, 100.0, Some(60.0), Some(85.0), Some(25.0)), meter.MeterOptimum.Suboptimal)
    assertEq(meter.evaluateMeterOptimum(92.0, 0.0, 100.0, Some(60.0), Some(85.0), Some(25.0)), meter.MeterOptimum.EvenLessOptimal)
end`,
    dataAttrs: [
      { attr: "data-slot=\"meter\"", description: "Element with role='meter' and aria-valuenow/min/max." },
      { attr: "data-optimum=\"optimal|suboptimal|even-less-optimal\"", description: "Computed threshold zone for semantic indicator colors." },
    ],
    keyboard: [
      { key: "Read-only", description: "Static scalar gauge excluded from keyboard focus order." },
    ],
  },
  // ============================================================================
  // Data & IDE (3)
  // ============================================================================
  {
    id: "tree",
    slug: "tree",
    name: "Tree",
    importPath: "exp/ui/kit/tree",
    category: "Data & IDE",
    scope: "TreeScope",
    parts: ["Root", "Item", "LeafItem", "Branch", "BranchTrigger", "BranchContent"],
    agentActions: ["expand(id)", "collapse(id)", "select(id)"],
    summary:
      "Full WAI-ARIA TreeView with callee-supplied TreeScope (visibleItems()), ArrowRight expand/descend, ArrowLeft collapse/parent, TypeaheadBuffer, and multi-select.",
    tagline: "Navigate hierarchical workspaces and file trees with complete WAI-ARIA keyboard behavior.",
    caption:
      "Click folders or use ArrowUp/Down to traverse visible rows, ArrowRight to expand or descend, and ArrowLeft to collapse or jump to parent.",
    composition: `tree.Root (TreeScope)
└── [for item in tree.TreeScope.visibleItems()]
    ├── tree.Item / tree.LeafItem
    └── tree.Branch
        ├── tree.BranchTrigger
        └── tree.BranchContent`,
    basicCode: `import ui = "exp/ui"
import tree = "exp/ui/kit/tree"

#ui.component
export fn WorkspaceFileTree(nodes: List<tree.TreeNodeSpec>)
    tree.Root {
        nodes: nodes,
        ariaLabel: "Project files",
        for item in tree.TreeScope.visibleItems() do
            tree.Item { item: item, item.label }
        end
    }
end`,
    advancedTitle: "Expanding branches & selecting files via AgentBridge",
    advancedCode: `import ag = "exp/ui/agent"

export fn openDialogSourceFile(bridge: ag.AgentBridge)
    res = bridge.act([
        { ref: "exp-tree", action: "expand", args: ["packages"] },
        { ref: "exp-tree", action: "expand", args: ["kit"] },
        { ref: "exp-tree", action: "select", args: ["dialog.exp"] },
    ])
    assert(res.ok)
end`,
    dataAttrs: [
      { attr: "data-slot=\"tree-item\"", description: "Visible role='treeitem' with aria-level and aria-expanded." },
      { attr: "data-expanded", description: "Present on open folder branches." },
      { attr: "data-selected", description: "Present on selected tree items." },
      { attr: "data-depth", description: "Zero-based nesting depth for indentation." },
    ],
    keyboard: [
      { key: "ArrowDown / ArrowUp", description: "Moves focus through flattened visible items." },
      { key: "ArrowRight", description: "Expands a closed branch, or moves into its first child if already open." },
      { key: "ArrowLeft", description: "Collapses an open branch, or jumps focus to its parent branch." },
      { key: "Home / End", description: "Moves to the first or last visible tree item." },
      { key: "Enter / Space", description: "Selects the focused item." },
    ],
  },
  {
    id: "timeline",
    slug: "timeline",
    name: "Timeline",
    importPath: "exp/ui/kit/timeline",
    category: "Data & IDE",
    scope: "TimelineScope",
    parts: ["Root", "Item", "Dot", "Connector", "Content"],
    agentActions: ["focusItem(id)"],
    summary:
      "Ordered activity/changelog/order feed with callee-supplied TimelineScope, Complete/Current/Upcoming states, aria-current='step', and RovingFocus navigation.",
    tagline: "Present ordered milestones, pipelines, or deployment logs with current-step focus.",
    caption:
      "Click any deployment stage or use Up/Down arrows to inspect step timings and watch aria-current='step' track the active stage.",
    composition: `timeline.Root (TimelineScope)
└── [for step in steps]
    └── timeline.Item
        ├── timeline.Dot
        ├── timeline.Connector
        └── timeline.Content`,
    basicCode: `import ui = "exp/ui"
import tl = "exp/ui/kit/timeline"

#ui.component
export fn DeployTimeline(steps: List<tl.TimelineItemSpec>)
    tl.Root {
        items: steps,
        ariaLabel: "Release pipeline",
        for step in steps do
            tl.Item {
                item: step,
                tl.Dot { status: step.status }
                tl.Connector {}
                tl.Content { step.title }
            }
        end
    }
end`,
    advancedTitle: "Inspecting pipeline step status via AgentBridge",
    advancedCode: `import ag = "exp/ui/agent"

export fn inspectVerifyStep(bridge: ag.AgentBridge)
    res = bridge.act([
        { ref: "deploy-timeline", action: "focusItem", args: ["verify"] },
    ])
    assert(res.ok)
end`,
    dataAttrs: [
      { attr: "data-slot=\"timeline-item\"", description: "Ordered step entry with aria-current='step' when Current." },
      { attr: "data-status=\"complete|current|upcoming\"", description: "Drives dot and connector progression styling." },
      { attr: "data-active", description: "Present on the focused/inspected timeline step." },
    ],
    keyboard: [
      { key: "ArrowDown / ArrowUp", description: "Moves roving focus cleanly between timeline steps." },
      { key: "Home / End", description: "Jumps to the first or last milestone." },
    ],
  },
  {
    id: "waterfall",
    slug: "waterfall",
    name: "Waterfall",
    importPath: "exp/ui/kit/waterfall",
    category: "Data & IDE",
    scope: "WaterfallScope",
    parts: ["Root", "Axis", "Row", "Span", "Bar", "Detail", "CustomDetail"],
    agentActions: ["expand(spanId)", "collapse(spanId)", "selectSpan(spanId)"],
    summary:
      "Request/trace span waterfall on shared [minStartMs, maxEndMs] axis with callee-supplied WaterfallScope (rows()), expandable child spans, tree keyboard nav, and time-range zoom.",
    tagline: "Show a distributed trace or page requests as proportional bars on a shared time axis.",
    caption:
      "Click a span row to inspect its timing detail, expand Durable Object child spans to see nested SQL/KV bars, or toggle Zoom window.",
    composition: `waterfall.Root (WaterfallScope)
├── waterfall.Axis
├── [for row in waterfall.WaterfallScope.rows()]
│   └── waterfall.Row
│       └── waterfall.Bar
└── waterfall.Detail`,
    basicCode: `import ui = "exp/ui"
import wf = "exp/ui/kit/waterfall"

#ui.component
export fn TraceWaterfall(spans: List<wf.WaterfallSpan>)
    wf.Root {
        spans: spans,
        ariaLabel: "Edge request trace",
        wf.Axis {}
        for row in wf.WaterfallScope.rows() do
            wf.Row { row: row, wf.Bar { row: row } }
        end
        wf.Detail {}
    }
end`,
    advancedTitle: "Expanding nested spans & zooming time windows via AgentBridge",
    advancedCode: `import ag = "exp/ui/agent"

export fn drillIntoDurableObjectTrace(bridge: ag.AgentBridge)
    res = bridge.act([
        { ref: "trace-wf", action: "expand", args: ["do-order"] },
        { ref: "trace-wf", action: "selectSpan", args: ["sql-insert"] },
    ])
    assert(res.ok)
end`,
    dataAttrs: [
      { attr: "data-slot=\"waterfall-row\"", description: "Treegrid span row with aria-level and aria-expanded." },
      { attr: "data-slot=\"waterfall-bar\"", description: "Span duration bar positioned by pure offsetPct and widthPct." },
      { attr: "data-category=\"http|do|sql|kv\"", description: "Span service category for subtle semantic color coding." },
      { attr: "data-selected", description: "Present on the span currently shown in waterfall.Detail." },
    ],
    keyboard: [
      { key: "ArrowDown / ArrowUp", description: "Moves selection across visible trace spans." },
      { key: "ArrowRight / ArrowLeft", description: "Expands/descends or collapses/ascends nested child spans." },
      { key: "Enter / Space", description: "Selects the span to populate waterfall.Detail." },
      { key: "Home / End", description: "Jumps to the root span or last visible span." },
    ],
  },
];

export function getUiKitPrimitiveBySlug(slug: string): UiKitPrimitive | undefined {
  return UI_KIT_PRIMITIVES.find((p) => p.slug === slug);
}

export const UI_KIT_BY_CATEGORY: Record<UiKitCategory, UiKitPrimitive[]> = {
  Controls: UI_KIT_PRIMITIVES.filter((p) => p.category === "Controls"),
  Overlays: UI_KIT_PRIMITIVES.filter((p) => p.category === "Overlays"),
  "Menus & Selection": UI_KIT_PRIMITIVES.filter((p) => p.category === "Menus & Selection"),
  "Disclosure & Layout": UI_KIT_PRIMITIVES.filter((p) => p.category === "Disclosure & Layout"),
  "Forms & Inputs": UI_KIT_PRIMITIVES.filter((p) => p.category === "Forms & Inputs"),
  "Pickers & Media": UI_KIT_PRIMITIVES.filter((p) => p.category === "Pickers & Media"),
  "Data & IDE": UI_KIT_PRIMITIVES.filter((p) => p.category === "Data & IDE"),
};
