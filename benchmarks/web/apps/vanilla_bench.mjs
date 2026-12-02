// Optimized Vanilla JS Baseline (unhandicapped, idiomatic best-practice DOM manipulation)
// Uses <template> cloning with pre-populated Text nodes (zero per-row createTextNode/appendChild),
// direct firstChild/nextSibling traversal, Text.data updates, single delegated click on tbody,
// and O(1) row selection & swap.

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

let rowProto = null;
function getRowProto() {
  if (!rowProto) {
    const tpl = document.createElement("template");
    tpl.innerHTML =
      '<tr><td class="col-md-1"> </td><td class="col-md-4"><a class="lbl"> </a></td><td class="col-md-1"><a class="remove"><span class="glyphicon">x</span></a></td><td class="col-md-6"></td></tr>';
    rowProto = document.importNode(tpl.content.firstChild, true);
  }
  return rowProto;
}

export function mountBench(root) {
  let nextId = 1;
  let rows = [];
  let selectedTr = null;
  const proto = getRowProto();

  root.innerHTML = "";
  const container = document.createElement("div");
  container.id = "main";
  const bar = document.createElement("div");

  function mkBtn(id, txt, fn) {
    const b = document.createElement("button");
    b.id = id;
    b.textContent = txt;
    b.addEventListener("click", fn);
    bar.appendChild(b);
  }

  function appendBatch(count) {
    const frag = document.createDocumentFragment();
    const aLen = ADJECTIVES.length;
    const cLen = COLOURS.length;
    const nLen = NOUNS.length;
    const start = rows.length;
    rows.length = start + count;
    for (let i = 0; i < count; i++) {
      const id = nextId++;
      const idStr = "" + id;
      const label = `${ADJECTIVES[nextRand(aLen)]} ${COLOURS[nextRand(cLen)]} ${NOUNS[nextRand(nLen)]}`;
      const tr = proto.cloneNode(true);
      tr.setAttribute("data-id", idStr);
      const td1 = tr.firstChild;
      td1.firstChild.data = idStr;
      const txt = td1.nextSibling.firstChild.firstChild;
      txt.data = label;
      rows[start + i] = { id, label, tr, txt };
      frag.appendChild(tr);
    }
    tbody.appendChild(frag);
  }

  function clearRows() {
    if (rows.length > 0) {
      tbody.textContent = "";
      rows = [];
    }
    selectedTr = null;
  }

  mkBtn("run", "Create 1,000 rows", () => {
    clearRows();
    appendBatch(1000);
  });

  mkBtn("runlots", "Create 10,000 rows", () => {
    clearRows();
    appendBatch(10000);
  });

  mkBtn("add", "Append 1,000 rows", () => {
    appendBatch(1000);
  });

  mkBtn("update", "Update every 10th row", () => {
    for (let i = 0, n = rows.length; i < n; i += 10) {
      const r = rows[i];
      r.label += " !!!";
      r.txt.data = r.label;
    }
  });

  mkBtn("clear", "Clear", () => {
    clearRows();
  });

  mkBtn("swaprows", "Swap Rows", () => {
    if (rows.length > 998) {
      const a = rows[1];
      const b = rows[998];
      const bNext = b.tr.nextSibling;
      tbody.insertBefore(b.tr, a.tr);
      tbody.insertBefore(a.tr, bNext);
      rows[1] = b;
      rows[998] = a;
    }
  });

  container.appendChild(bar);
  const table = document.createElement("table");
  const tbody = document.createElement("tbody");
  tbody.id = "tbody";
  table.appendChild(tbody);
  container.appendChild(table);
  root.appendChild(container);

  tbody.addEventListener("click", (e) => {
    const target = e.target;
    if (!(target instanceof Element)) return;
    const a = target.closest("a");
    if (!a) return;
    const tr = a.parentNode.parentNode;
    if (a.className === "lbl") {
      if (selectedTr !== tr) {
        if (selectedTr) selectedTr.className = "";
        tr.className = "danger";
        selectedTr = tr;
      }
    } else if (a.className === "remove") {
      if (selectedTr === tr) selectedTr = null;
      tbody.removeChild(tr);
      for (let i = 0, n = rows.length; i < n; i++) {
        if (rows[i].tr === tr) {
          rows.splice(i, 1);
          break;
        }
      }
    }
  });
}

export function runDiamondBench(iters) {
  let total = 0;
  let src = 0;
  const compute = () => {
    const left = src * 2 + 1;
    const right = src * 3 + 2;
    const joined = left + right;
    total += joined;
  };
  compute();
  for (let i = 1; i <= iters; i++) {
    src = i;
    compute();
  }
  return total;
}
