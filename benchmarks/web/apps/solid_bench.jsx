// SolidJS 1.9.20 Baseline (compiled with real babel-preset-solid, unhandicapped)
// Uses official js-framework-benchmark keyed SolidJS pattern: <For>, createSelector, per-row label signal.

import { createSignal, createMemo, createRenderEffect, createSelector, createRoot, batch, For } from "solid-js";
import { render } from "solid-js/web";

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

let rowId = 1;
function buildData(count) {
  const data = new Array(count);
  for (let i = 0; i < count; i++) {
    const [label, setLabel] = createSignal(
      `${ADJECTIVES[nextRand(ADJECTIVES.length)]} ${COLOURS[nextRand(COLOURS.length)]} ${NOUNS[nextRand(NOUNS.length)]}`
    );
    data[i] = { id: rowId++, label, setLabel };
  }
  return data;
}

export function mountBench(root) {
  root.innerHTML = "";
  const App = () => {
    const [data, setData] = createSignal([]);
    const [selected, setSelected] = createSignal(null);
    const isSelected = createSelector(selected);

    const run = () => setData(buildData(1000));
    const runLots = () => setData(buildData(10000));
    const add = () => setData((d) => [...d, ...buildData(1000)]);
    const update = () => batch(() => {
      const d = data();
      for (let i = 0; i < d.length; i += 10) {
        d[i].setLabel((l) => l + " !!!");
      }
    });
    const clear = () => { setData([]); setSelected(null); };
    const swapRows = () => {
      const d = data().slice();
      if (d.length > 998) {
        const tmp = d[1];
        d[1] = d[998];
        d[998] = tmp;
        setData(d);
      }
    };
    const remove = (id) => setData((d) => {
      const idx = d.findIndex((r) => r.id === id);
      return idx >= 0 ? [...d.slice(0, idx), ...d.slice(idx + 1)] : d;
    });

    return (
      <div id="main">
        <div>
          <button id="run" onClick={run}>Create 1,000 rows</button>
          <button id="runlots" onClick={runLots}>Create 10,000 rows</button>
          <button id="add" onClick={add}>Append 1,000 rows</button>
          <button id="update" onClick={update}>Update every 10th row</button>
          <button id="clear" onClick={clear}>Clear</button>
          <button id="swaprows" onClick={swapRows}>Swap Rows</button>
        </div>
        <table>
          <tbody id="tbody">
            <For each={data()}>
              {(row) => (
                <tr data-id={row.id} class={isSelected(row.id) ? "danger" : ""}>
                  <td class="col-md-1">{row.id}</td>
                  <td class="col-md-4"><a class="lbl" onClick={[setSelected, row.id]}>{row.label()}</a></td>
                  <td class="col-md-1"><a class="remove" onClick={[remove, row.id]}><span class="glyphicon">x</span></a></td>
                  <td class="col-md-6"></td>
                </tr>
              )}
            </For>
          </tbody>
        </table>
      </div>
    );
  };
  render(App, root);
}

export function runDiamondBench(iters) {
  let total = 0;
  let setSrc;
  let dispose;
  createRoot((d) => {
    dispose = d;
    const [src, _setSrc] = createSignal(0);
    setSrc = _setSrc;
    const left = createMemo(() => src() * 2 + 1);
    const right = createMemo(() => src() * 3 + 2);
    const joined = createMemo(() => left() + right());
    createRenderEffect(() => {
      total += joined();
    });
  });
  for (let i = 1; i <= iters; i++) {
    setSrc(i);
  }
  dispose();
  return total;
}
