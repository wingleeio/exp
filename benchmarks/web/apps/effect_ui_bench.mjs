// Effect UI (effect@4.2.0: effect/ui + effect/ui/html + effect/reactivity) Baseline
// Idiomatic production Effect UI app using:
//   - Html.component with Model / Message (UiSchema.TaggedEnum)
//   - h.lazy row & control-bar memoization (matching effect/ui's official View.d.ts row pattern)
//   - Keyed <tr> reconciliation (Effect UI's O(N log N) LIS reconciler + fast host.clear)
//   - Built-in delegated event handling (zero per-row DOM listeners, direct Message values)
//   - Pre-built immutable static view fragments (reusing Effect UI's immutable ElementBuilders/Nodes)
//   - Effect Reactivity Atom + AtomRegistry + Atom.batch for glitch-free diamond propagation

import * as Effect from "effect/Effect";
import * as Layer from "effect/Layer";
import * as Schema from "effect/Schema";
import * as Atom from "effect/reactivity/Atom";
import * as AtomRegistry from "effect/reactivity/AtomRegistry";
import * as UiSchema from "effect/ui/UiSchema";
import * as View from "effect/ui/View";
import * as BrowserHost from "effect/ui/html/BrowserHost";
import * as Html from "effect/ui/html/Html";

const ADJECTIVES = [
  "pretty", "large", "big", "small", "tall", "short", "long", "handsome",
  "plain", "quaint", "clean", "elegant", "easy", "angry", "crazy", "helpful",
  "mushy", "odd", "unsightly", "adorable", "important", "inexpensive", "cheap", "expensive", "fancy",
];
const COLOURS = ["red", "yellow", "blue", "green", "pink", "brown", "purple", "brown", "white", "black", "orange"];
const NOUNS = ["table", "chair", "house", "bbq", "desk", "car", "pony", "cookie", "sandwich", "burger", "pizza", "mouse", "keyboard"];

let seed = 1234567;
function nextRand(maxVal) {
  seed = (seed * 1664525 + 1013904223) % 2147483647;
  return seed % maxVal;
}

let nextId = 1;
function buildData(count) {
  const out = new Array(count);
  const aLen = ADJECTIVES.length;
  const cLen = COLOURS.length;
  const nLen = NOUNS.length;
  for (let i = 0; i < count; i++) {
    const id = nextId++;
    out[i] = {
      id,
      idStr: String(id),
      label: `${ADJECTIVES[nextRand(aLen)]} ${COLOURS[nextRand(cLen)]} ${NOUNS[nextRand(nLen)]}`,
    };
  }
  return out;
}

const RowSchema = Schema.Struct({
  id: Schema.Number,
  idStr: Schema.String,
  label: Schema.String,
});

const ModelSchema = Schema.Struct({
  rows: Schema.Array(RowSchema),
  selected: Schema.NullOr(Schema.Number),
});

const Message = UiSchema.TaggedEnum({
  Run: {},
  RunLots: {},
  Add: {},
  Update: {},
  Clear: {},
  SwapRows: {},
  Select: { id: Schema.Number },
  Remove: { id: Schema.Number },
});

// Pre-built immutable Effect UI view builders & static nodes (reused across rows/renders)
const tdCol1 = Html.tags.td.class("col-md-1");
const tdCol4 = Html.tags.td.class("col-md-4");
const tdCol6 = View.toNode(Html.tags.td.class("col-md-6"));
const aLbl = Html.tags.a.class("lbl");
const aRemove = Html.tags.a.class("remove");
const spanGlyph = View.toNode(Html.tags.span.class("glyphicon").children("x"));

const runMsg = Message.Run();
const runLotsMsg = Message.RunLots();
const addMsg = Message.Add();
const updateMsg = Message.Update();
const clearMsg = Message.Clear();
const swapRowsMsg = Message.SwapRows();

function renderControls(h) {
  return h.div.children(
    h.button.id("run").on("click", runMsg).children("Create 1,000 rows"),
    h.button.id("runlots").on("click", runLotsMsg).children("Create 10,000 rows"),
    h.button.id("add").on("click", addMsg).children("Append 1,000 rows"),
    h.button.id("update").on("click", updateMsg).children("Update every 10th row"),
    h.button.id("clear").on("click", clearMsg).children("Clear"),
    h.button.id("swaprows").on("click", swapRowsMsg).children("Swap Rows"),
  );
}

function renderRow(h, row, selected) {
  let tr = h.tr.key(row.idStr).attr("data-id", row.idStr);
  if (selected) tr = tr.class("danger");
  return tr.children(
    tdCol1.children(row.idStr),
    tdCol4.children(aLbl.on("click", Message.Select({ id: row.id })).children(row.label)),
    tdCol1.children(aRemove.on("click", Message.Remove({ id: row.id })).children(spanGlyph)),
    tdCol6,
  );
}

const BenchApp = Html.component({
  name: "BenchApp",
  model: ModelSchema,
  message: Message,
}).make({
  init: () => ({ rows: [], selected: null }),
  update: ($, message) => {
    const model = $.model;
    switch (message._tag) {
      case "Run":
        return { rows: buildData(1000), selected: null };
      case "RunLots":
        return { rows: buildData(10000), selected: null };
      case "Add":
        return { rows: model.rows.concat(buildData(1000)), selected: model.selected };
      case "Update": {
        const next = model.rows.slice();
        for (let i = 0, n = next.length; i < n; i += 10) {
          const r = next[i];
          next[i] = { id: r.id, idStr: r.idStr, label: r.label + " !!!" };
        }
        return { rows: next, selected: model.selected };
      }
      case "Clear":
        return { rows: [], selected: null };
      case "SwapRows": {
        const rows = model.rows;
        if (rows.length <= 998) return model;
        const next = rows.slice();
        const tmp = next[1];
        next[1] = next[998];
        next[998] = tmp;
        return { rows: next, selected: model.selected };
      }
      case "Select":
        return model.selected === message.id ? model : { rows: model.rows, selected: message.id };
      case "Remove": {
        const rows = model.rows;
        const id = message.id;
        let idx = -1;
        for (let i = 0, n = rows.length; i < n; i++) {
          if (rows[i].id === id) {
            idx = i;
            break;
          }
        }
        if (idx < 0) return model;
        const next = rows.slice();
        next.splice(idx, 1);
        return { rows: next, selected: model.selected === id ? null : model.selected };
      }
    }
  },
  view: (h, model) => {
    const rows = model.rows;
    const sel = model.selected;
    const n = rows.length;
    const rowNodes = new Array(n);
    for (let i = 0; i < n; i++) {
      const r = rows[i];
      rowNodes[i] = h.lazy(renderRow, r, r.id === sel);
    }
    return h.div.id("main").children(
      h.lazy(renderControls),
      h.table.children(h.tbody.id("tbody").children(rowNodes)),
    );
  },
});

export function mountBench(root) {
  root.innerHTML = "";
  Effect.runFork(Layer.launch(BrowserHost.mount(BenchApp, {}, root, { head: false })));
}

export function runDiamondBench(iters) {
  let total = 0;
  const registry = AtomRegistry.make();
  const src = Atom.make(0).pipe(Atom.keepAlive);
  const left = Atom.make((get) => get(src) * 2 + 1).pipe(Atom.keepAlive);
  const right = Atom.make((get) => get(src) * 3 + 2).pipe(Atom.keepAlive);
  const joined = Atom.make((get) => get(left) + get(right)).pipe(Atom.keepAlive);
  const unsubscribe = registry.subscribe(
    joined,
    (v) => {
      total += v;
    },
    { immediate: true },
  );
  for (let i = 1; i <= iters; i++) {
    Atom.batch(() => {
      registry.set(src, i);
    });
  }
  unsubscribe();
  registry.dispose();
  return total;
}
