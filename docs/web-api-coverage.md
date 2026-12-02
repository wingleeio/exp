# Exp Web Platform API Coverage

All browser platform bindings under `stdlib/web/` are generated deterministically from authoritative W3C/WHATWG/Khronos/WICG Web IDL definitions, cross-checked against MDN Browser Compat Data and TypeScript's `lib.dom.d.ts`.

## Authoritative Pinned Sources

| Package | Version | Role |
|---|---|---|
| `@webref/idl` | `3.88.0` | 349 W3C/WHATWG/Khronos/WICG Web IDL specs (1163 interfaces, 99 mixins, 943 dictionaries, 403 enums, 149 typedefs) |
| `webidl2` | `24.5.0` | Authoritative Web IDL AST parser |
| `@mdn/browser-compat-data` | `5.7.6` | Cross-engine compatibility verification (964 tracked interfaces; 635 baseline across Chromium, Firefox, and WebKit) |
| `typescript` | `5.9.3` | `lib.dom.d.ts` cross-check (672 / 1262 interfaces matched) + `.d.ts` import compiler API |

## Regeneration

```bash
node tools/gen_web_bindings.mjs
```

To generate zero-overhead Exp bindings from any third-party npm package's TypeScript `.d.ts` declarations:

```bash
node tools/dts_to_exp.mjs path/to/library.d.ts --module "pkg-name" --out bindings.exp
```

## Zero-Overhead Web IDL to Exp Mapping

| Web IDL Construct | Exp Binding | Emitted JavaScript | Runtime Overhead |
|---|---|---|---|
| `interface HTMLDivElement : HTMLElement` | `#extern(js, type: "HTMLDivElement", extends: HTMLElement)` | Erased (nominal subtyping at compile time) | 0 bytes |
| `attribute DOMString textContent` | `get: "textContent"` + `set: "textContent"` | `el.textContent` / `el.textContent = v` | 0 bytes |
| `readonly attribute unsigned long length` | `get: "length", range: "u32"` | `el.length` (elides `$add64` in `for i in 0..n`) | 0 bytes |
| `Node? firstChild` | `-> Option<Node>` (unboxed) | `(el.firstChild ?? undefined)` | 0 bytes |
| `Node insertBefore(Node n, Node? ref)` | `null_none: true` | `el.insertBefore(n, null)` | 0 bytes |
| `Promise<Response> fetch(...)` | `async: true` -> `Response ! {Async}` | Direct Promise continuation via `$fiber` | 0 wrapper allocs |
| `(DOMString or Node)` | `Union2<String, Node>` (untagged) | Direct JS value pass-through | 0 bytes |
| `constructor(...)` | `new: "URL", raw: true` | `new URL(...)` | 0 bytes |
| Indexed getter/setter | `index_get: true` / `index_set: true` | `arr[i]` / `arr[i] = v` | 0 bytes |

## Module Dependency Graph (Strictly Acyclic)

Total generated: **1200** opaque host types and **12,530** zero-overhead `#extern` declarations across **16** modules (4,980 getters, 2,134 setters, 3,374 methods, 103 static methods, 661 constructors, 1,278 constants).

| Layer | Module | Dependencies | Types | Getters | Setters | Methods | Ctors | Consts |
|---:|---|---|---:|---:|---:|---:|---:|---:|
| 0 | `stdlib/web/collections.exp` | (none) | 22 | 0 | 0 | 0 | 0 | 0 |
| 1 | `stdlib/web/binary.exp` | collections | 56 | 51 | 1 | 117 | 36 | 0 |
| 2 | `stdlib/web/events.exp` | collections | 45 | 199 | 12 | 67 | 69 | 14 |
| 3 | `stdlib/web/cssom.exp` | collections, events | 137 | 449 | 230 | 253 | 91 | 13 |
| 4 | `stdlib/web/dom.exp` | collections, events, cssom | 47 | 432 | 257 | 506 | 18 | 32 |
| 5 | `stdlib/web/html.exp` | collections, binary, events, cssom, dom | 106 | 1147 | 833 | 275 | 81 | 17 |
| 6 | `stdlib/web/svg.exp` | collections, events, cssom, dom | 97 | 518 | 179 | 120 | 1 | 120 |
| 7 | `stdlib/web/mathml.exp` | collections, events, cssom, dom | 2 | 130 | 126 | 3 | 0 | 0 |
| 8 | `stdlib/web/observers.exp` | collections, events, cssom, dom | 32 | 196 | 1 | 56 | 9 | 4 |
| 9 | `stdlib/web/scheduling.exp` | collections, events | 5 | 4 | 1 | 6 | 3 | 0 |
| 10 | `stdlib/web/network.exp` | collections, binary, events, html | 72 | 308 | 95 | 207 | 61 | 12 |
| 11 | `stdlib/web/storage.exp` | collections, binary, events | 21 | 55 | 14 | 102 | 4 | 0 |
| 12 | `stdlib/web/workers.exp` | collections, binary, events, network, storage | 36 | 147 | 45 | 87 | 17 | 0 |
| 13 | `stdlib/web/graphics.exp` | collections, binary, events, cssom, dom, html | 147 | 301 | 115 | 790 | 33 | 1063 |
| 14 | `stdlib/web/audio.exp` | collections, binary, events | 38 | 113 | 36 | 74 | 46 | 0 |
| 15 | `stdlib/web/platform.exp` | collections, binary, events, cssom, dom, html, svg, mathml, observers, scheduling, network, storage, workers, graphics, audio | 337 | 930 | 189 | 814 | 192 | 3 |

## Usage Example

```exp
import dom = "web/dom"
import html = "web/html"

export fn mount(root: dom.Element)
    btn = html.createButton(dom.document(), "button")
    btn.textContent = "Clicked 0 times"
    btn.setAttribute("type", "button")
    root.appendChild(btn)
end
```
