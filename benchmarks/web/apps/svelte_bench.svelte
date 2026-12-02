<script>
  // Svelte 5 Runes Baseline (official js-framework-benchmark parity)
  // Uses shallow $state.raw([]) rows array, per-row $state.raw label & selected fields
  // (O(1) row selection flipping only 2 booleans), and a single delegated tbody onclick.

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

  class Row {
    constructor(id, label) {
      this.id = id;
      this.label = $state.raw(label);
      this.selected = $state.raw(false);
    }
  }

  let rowId = 1;
  function buildData(count) {
    const out = new Array(count);
    const aLen = ADJECTIVES.length;
    const cLen = COLOURS.length;
    const nLen = NOUNS.length;
    for (let i = 0; i < count; i++) {
      out[i] = new Row(
        rowId++,
        `${ADJECTIVES[nextRand(aLen)]} ${COLOURS[nextRand(cLen)]} ${NOUNS[nextRand(nLen)]}`,
      );
    }
    return out;
  }

  let rows = $state.raw([]);
  let selectedRow = null;

  function run() {
    selectedRow = null;
    rows = buildData(1000);
  }
  function runLots() {
    selectedRow = null;
    rows = buildData(10000);
  }
  function add() {
    rows = rows.concat(buildData(1000));
  }
  function update() {
    for (let i = 0, n = rows.length; i < n; i += 10) {
      rows[i].label += " !!!";
    }
  }
  function clear() {
    selectedRow = null;
    rows = [];
  }
  function swapRows() {
    if (rows.length > 998) {
      const next = rows.slice();
      const tmp = next[1];
      next[1] = next[998];
      next[998] = tmp;
      rows = next;
    }
  }
  function selectById(id) {
    if (selectedRow && selectedRow.id === id) return;
    if (selectedRow) selectedRow.selected = false;
    selectedRow = null;
    for (let i = 0, n = rows.length; i < n; i++) {
      const r = rows[i];
      if (r.id === id) {
        r.selected = true;
        selectedRow = r;
        break;
      }
    }
  }
  function removeById(id) {
    for (let i = 0, n = rows.length; i < n; i++) {
      if (rows[i].id === id) {
        if (selectedRow === rows[i]) selectedRow = null;
        const next = rows.slice();
        next.splice(i, 1);
        rows = next;
        break;
      }
    }
  }
  function onTbodyClick(e) {
    const target = e.target;
    if (!(target instanceof Element)) return;
    const actionEl = target.closest("a[data-action]");
    if (!actionEl) return;
    const tr = actionEl.closest("tr");
    if (!tr) return;
    const id = parseInt(tr.dataset.id, 10);
    if (actionEl.dataset.action === "select") {
      selectById(id);
    } else if (actionEl.dataset.action === "remove") {
      removeById(id);
    }
  }
</script>

<div id="main">
  <div>
    <button id="run" onclick={run}>Create 1,000 rows</button>
    <button id="runlots" onclick={runLots}>Create 10,000 rows</button>
    <button id="add" onclick={add}>Append 1,000 rows</button>
    <button id="update" onclick={update}>Update every 10th row</button>
    <button id="clear" onclick={clear}>Clear</button>
    <button id="swaprows" onclick={swapRows}>Swap Rows</button>
  </div>
  <table>
    <tbody id="tbody" onclick={onTbodyClick}>
      {#each rows as row (row.id)}
        <tr data-id={row.id} class={row.selected ? "danger" : ""}>
          <td class="col-md-1">{row.id}</td>
          <td class="col-md-4"><a class="lbl" data-action="select">{row.label}</a></td>
          <td class="col-md-1"><a class="remove" data-action="remove"><span class="glyphicon">x</span></a></td>
          <td class="col-md-6"></td>
        </tr>
      {/each}
    </tbody>
  </table>
</div>
