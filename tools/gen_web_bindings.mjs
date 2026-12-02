#!/usr/bin/env node
// Authoritative Web IDL -> Exp zero-overhead binding generator.
// Consumes pinned @webref/idl, @mdn/browser-compat-data, and TypeScript lib.dom.d.ts
// from web/toolchain/node_modules to generate stdlib/web/*.exp, coverage-manifest.json,
// and docs/web-api-coverage.md.

import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, "..");
const TOOLCHAIN = path.join(REPO_ROOT, "web", "toolchain", "node_modules");
const OUT_DIR = path.join(REPO_ROOT, "stdlib", "web");
const DOC_PATH = path.join(REPO_ROOT, "docs", "web-api-coverage.md");

const { default: webrefIdl } = await import(
  path.join(TOOLCHAIN, "@webref", "idl", "index.js")
);

function readPkgVersion(pkgName) {
  const p = path.join(TOOLCHAIN, ...pkgName.split("/"), "package.json");
  return JSON.parse(fs.readFileSync(p, "utf8")).version;
}

const VERSIONS = {
  webrefIdl: readPkgVersion("@webref/idl"),
  webidl2: readPkgVersion("webidl2"),
  mdnBcd: readPkgVersion("@mdn/browser-compat-data"),
  typescript: readPkgVersion("typescript"),
};

const EXP_KEYWORDS = new Set([
  "fn", "do", "end", "if", "then", "else", "match", "with", "type", "struct",
  "enum", "trait", "effect", "handler", "handle", "use", "for", "in", "while",
  "loop", "break", "continue", "return", "defer", "import", "export", "true",
  "false", "and", "or", "not", "self", "mut", "distinct", "where", "test",
]);

const EXP_BUILTINS = new Set([
  "Int", "Float", "Bool", "String", "Bytes", "Unit", "Never", "Option", "List",
  "Vector", "Map", "Ref", "Range", "Fiber", "Channel", "Semaphore", "Result",
  "Union2", "Union3", "Union4", "Fail", "Async", "Show", "Eq", "Ord", "Add",
  "Sub", "Mul", "Div", "Rem", "Neg",
]);

// Web IDL interfaces whose name matches an Exp builtin get a clean non-colliding Exp alias
// while preserving the exact JS/TypeScript runtime type name via `#extern(js, type: "...")`.
const WEBIDL_TYPE_RENAMES = new Map([["Range", "DOMRange"]]);
function renameIface(name) {
  return WEBIDL_TYPE_RENAMES.get(name) || name;
}

// Strictly acyclic module layers (0 .. 15).
const LAYERS = [
  { name: "collections", deps: [] },
  { name: "binary", deps: ["collections"] },
  { name: "events", deps: ["collections"] },
  { name: "cssom", deps: ["collections", "events"] },
  { name: "dom", deps: ["collections", "events", "cssom"] },
  { name: "html", deps: ["collections", "binary", "events", "cssom", "dom"] },
  { name: "svg", deps: ["collections", "events", "cssom", "dom"] },
  { name: "mathml", deps: ["collections", "events", "cssom", "dom"] },
  { name: "observers", deps: ["collections", "events", "cssom", "dom"] },
  { name: "scheduling", deps: ["collections", "events"] },
  { name: "network", deps: ["collections", "binary", "events", "html"] },
  { name: "storage", deps: ["collections", "binary", "events"] },
  { name: "workers", deps: ["collections", "binary", "events", "network", "storage"] },
  { name: "graphics", deps: ["collections", "binary", "events", "cssom", "dom", "html"] },
  { name: "audio", deps: ["collections", "binary", "events"] },
  {
    name: "platform",
    deps: [
      "collections", "binary", "events", "cssom", "dom", "html",
      "svg", "mathml", "observers", "scheduling", "network", "storage",
      "workers", "graphics", "audio",
    ],
  },
];

const LAYER_INDEX = new Map(LAYERS.map((l, idx) => [l.name, idx]));

// Manual core types already declared in collections/binary so WebRef never re-declares them.
const PREDECLARED_CORE_TYPES = new Map([
  ["JsAny", "collections"],
  ["JsObject", "collections"],
  ["JsError", "collections"],
  ["DOMException", "collections"],
  ["MutArray", "collections"],
  ["MutMap", "collections"],
  ["MutSet", "collections"],
  ["WeakMap", "collections"],
  ["WeakSet", "collections"],
  ["WeakRef", "collections"],
  ["FinalizationRegistry", "collections"],
  ["Promise", "collections"],
  ["Date", "collections"],
  ["RegExp", "collections"],
  ["Console", "collections"],
  ["IntlDateTimeFormat", "collections"],
  ["IntlNumberFormat", "collections"],
  ["IntlCollator", "collections"],
  ["IntlPluralRules", "collections"],
  ["IntlRelativeTimeFormat", "collections"],
  ["IntlListFormat", "collections"],
  ["IntlSegmenter", "collections"],
  ["ArrayBuffer", "binary"],
  ["SharedArrayBuffer", "binary"],
  ["ArrayBufferView", "binary"],
  ["DataView", "binary"],
  ["Int8Array", "binary"],
  ["Uint8Array", "binary"],
  ["Uint8ClampedArray", "binary"],
  ["Int16Array", "binary"],
  ["Uint16Array", "binary"],
  ["Int32Array", "binary"],
  ["Uint32Array", "binary"],
  ["Float16Array", "binary"],
  ["Float32Array", "binary"],
  ["Float64Array", "binary"],
  ["BigInt64Array", "binary"],
  ["BigUint64Array", "binary"],
]);

// Map interfaces to their architectural module based on interface name & WebRef spec name.
function classifyInterface(ifaceName, specName) {
  if (PREDECLARED_CORE_TYPES.has(ifaceName)) {
    return PREDECLARED_CORE_TYPES.get(ifaceName);
  }
  if (ifaceName === "DOMException") return "collections";

  // Binary, streams, compression, encoding, File/Blob, WebAssembly
  if (
    /^(Blob|File|FileList|FileReader|FileReaderSync|TextEncoder|TextDecoder|TextEncoderStream|TextDecoderStream|ReadableStream|WritableStream|TransformStream|ByteLengthQueuingStrategy|CountQueuingStrategy|CompressionStream|DecompressionStream|ReadableByteStream|WebAssembly)/.test(
      ifaceName
    ) ||
    ["streams", "encoding", "compression", "FileAPI", "wasm-js-api"].includes(specName)
  ) {
    return "binary";
  }

  // Events & AbortController/AbortSignal & Drag/Clipboard/Touch/Pointer/Keyboard/Input events
  if (
    [
      "EventTarget", "Event", "CustomEvent", "AbortSignal", "AbortController",
      "UIEvent", "FocusEvent", "MouseEvent", "PointerEvent", "Touch", "TouchList",
      "TouchEvent", "WheelEvent", "InputEvent", "KeyboardEvent", "CompositionEvent",
      "ClipboardEvent", "DragEvent", "DataTransfer", "DataTransferItem",
      "DataTransferItemList", "SubmitEvent", "FormDataEvent", "HashChangeEvent",
      "PopStateEvent", "PageTransitionEvent", "StorageEvent", "MessageEvent",
      "ErrorEvent", "PromiseRejectionEvent", "ProgressEvent", "CloseEvent",
      "TransitionEvent", "AnimationEvent", "SecurityPolicyViolationEvent",
      "BeforeUnloadEvent", "ToggleEvent", "CommandEvent", "NavigateEvent",
      "DeviceMotionEvent", "DeviceOrientationEvent", "TrackEvent",
    ].includes(ifaceName) ||
    ["uievents", "pointerevents", "touch-events", "input-events", "css-transitions", "css-animations"].includes(
      specName
    )
  ) {
    return "events";
  }

  // CSSOM, Geometry, CSS Typed OM, Font Loading, Web Animations, View Transitions
  if (
    /^(DOMRect|DOMPoint|DOMMatrix|DOMQuad|StyleSheet|CSS|MediaList|MediaQueryList|Screen$|VisualViewport|FontFace|StylePropertyMap|Animation|KeyframeEffect|DocumentTimeline|ViewTransition|Highlight|ScrollTimeline|ViewTimeline|CaretPosition)/.test(
      ifaceName
    ) ||
    [
      "cssom", "cssom-view", "css-typed-om", "geometry", "css-font-loading",
      "web-animations", "web-animations-2", "css-view-transitions",
      "css-custom-highlight-api", "scroll-animations", "css-animations-2",
      "css-transitions-2", "css-nesting", "css-conditional", "css-cascade",
      "css-contain", "css-counter-styles", "css-masking", "css-paint-api",
      "css-properties-values-api", "css-regions", "css-viewport", "mediaqueries",
    ].includes(specName)
  ) {
    return "cssom";
  }

  // Core DOM, Shadow DOM, Range, Selection, TreeWalker, CustomElementRegistry, ElementInternals, XPath, DOMParser
  if (
    [
      "Node", "DocumentFragment", "ShadowRoot", "Document", "XMLDocument",
      "DocumentType", "CharacterData", "Text", "Comment", "CDATASection",
      "ProcessingInstruction", "Attr", "Element", "NodeList", "HTMLCollection",
      "HTMLAllCollection", "HTMLFormControlsCollection", "HTMLOptionsCollection",
      "RadioNodeList", "NamedNodeMap", "DOMTokenList", "DOMStringMap",
      "AbstractRange", "StaticRange", "DOMRange", "Selection", "NodeIterator",
      "TreeWalker", "DOMParser", "XMLSerializer", "XPathResult",
      "XPathExpression", "XPathEvaluator", "DOMImplementation",
      "CustomElementRegistry", "ElementInternals", "MutationEvent",
      "Sanitizer", "TrustedHTML", "TrustedScript", "TrustedScriptURL",
      "TrustedTypePolicy", "TrustedTypePolicyFactory",
    ].includes(ifaceName) ||
    ["dom", "selection-api", "DOM-Parsing", "trusted-types", "sanitizer-api"].includes(specName)
  ) {
    return "dom";
  }

  // SVG
  if (/^SVG/.test(ifaceName) || specName.startsWith("svg") || specName === "SVG") {
    return "svg";
  }

  // MathML
  if (/^MathML/.test(ifaceName) || specName.startsWith("mathml")) {
    return "mathml";
  }

  // Observers & Performance timeline
  if (
    /^(MutationObserver|MutationRecord|ResizeObserver|IntersectionObserver|Performance|ReportingObserver|Report$|ReportBody|LayoutShift|LargestContentfulPaint|TaskAttributionTiming)/.test(
      ifaceName
    ) ||
    [
      "resize-observer", "intersection-observer", "performance-timeline",
      "hr-time", "user-timing", "navigation-timing", "resource-timing",
      "paint-timing", "event-timing", "longtasks", "long-animation-frames",
      "layout-instability", "largest-contentful-paint", "reporting",
      "element-timing", "server-timing",
    ].includes(specName)
  ) {
    return "observers";
  }

  // Scheduling & Idle callbacks
  if (
    /^(IdleDeadline|Scheduler|TaskController|TaskSignal|TaskPriorityChangeEvent)/.test(ifaceName) ||
    ["scheduling-apis", "requestidlecallback"].includes(specName)
  ) {
    return "scheduling";
  }

  // HTML elements, FormData, ValidityState, Window, Location, History, Navigator
  if (
    /^HTML/.test(ifaceName) ||
    [
      "ValidityState", "FormData", "Window", "Location", "History", "Navigator",
      "BarProp", "External", "Plugin", "PluginArray", "MimeType", "MimeTypeArray",
      "TimeRanges", "TextTrack", "TextTrackList", "TextTrackCue", "TextTrackCueList",
      "VTTCue", "VTTRegion", "AudioTrack", "AudioTrackList", "VideoTrack",
      "VideoTrackList", "MediaError", "CustomStateSet", "UserActivation",
    ].includes(ifaceName)
  ) {
    return "html";
  }

  // Networking, Fetch, URL, WebSocket, WebTransport, EventSource, XHR, WebRTC
  if (
    /^(URL|Headers|Request|Response|WebSocket|WebTransport|EventSource|XMLHttpRequest|RTC|MediaStream|MediaDevices|MediaDeviceInfo|InputDeviceInfo|OverconstrainedError|NetworkInformation)/.test(
      ifaceName
    ) ||
    [
      "fetch", "url", "urlpattern", "websockets", "webtransport", "xhr",
      "webrtc", "webrtc-encoded-transform", "webrtc-stats", "mediacapture-streams",
      "beacon", "netinfo", "background-fetch",
    ].includes(specName)
  ) {
    return "network";
  }

  // Storage: WebStorage, IndexedDB, Cache API, File System / OPFS, Cookie Store, Web Locks
  if (
    /^(Storage$|StorageManager|IDB|Cache$|CacheStorage|FileSystem|CookieStore|CookieChangeEvent|Lock$|LockManager)/.test(
      ifaceName
    ) ||
    ["IndexedDB", "storage", "fs", "file-system-access", "cookie-store", "web-locks"].includes(
      specName
    )
  ) {
    return "storage";
  }

  // Workers, Service Workers, MessageChannel, BroadcastChannel, Worklets
  if (
    /^(Worker|SharedWorker|DedicatedWorker|ServiceWorker|Client$|Clients|WindowClient|MessageChannel|MessagePort|BroadcastChannel|Worklet|AudioWorklet$|PaintWorklet|NavigationPreloadManager|ExtendableEvent|FetchEvent|ExtendableMessageEvent|SyncManager|PeriodicSyncManager)/.test(
      ifaceName
    ) ||
    ["service-workers", "worklets", "background-sync", "periodic-background-sync"].includes(specName)
  ) {
    return "workers";
  }

  // Graphics & Media: Canvas 2D, OffscreenCanvas, WebGL, WebGPU, WebCodecs, MediaRecorder, MSE
  if (
    /^(Canvas|OffscreenCanvas|ImageBitmap|ImageData|Path2D|TextMetrics|WebGL|ANGLE|EXT_|OES_|WEBGL_|KHR_|OVR_|GPU|VideoFrame|AudioData|EncodedVideo|EncodedAudio|VideoDecoder|VideoEncoder|AudioDecoder|AudioEncoder|ImageDecoder|ImageTrack|MediaRecorder|BlobEvent|MediaSource|ManagedMediaSource|SourceBuffer|MediaCapabilities|PictureInPicture|DocumentPictureInPicture)/.test(
      ifaceName
    ) ||
    [
      "webgl1", "webgl2", "webgpu", "webcodecs", "mediastream-recording",
      "media-source", "media-capabilities", "picture-in-picture",
    ].includes(specName)
  ) {
    return "graphics";
  }

  // Web Audio
  if (
    /^(Audio|BaseAudio|OfflineAudio|GainNode|OscillatorNode|BiquadFilter|IIRFilter|AnalyserNode|DynamicsCompressor|DelayNode|ConvolverNode|PannerNode|StereoPanner|WaveShaper|ChannelSplitter|ChannelMerger|ConstantSource|MediaElementAudio|MediaStreamAudio|PeriodicWave|ScriptProcessor)/.test(
      ifaceName
    ) ||
    specName === "webaudio"
  ) {
    return "audio";
  }

  // Everything else: WebCrypto, Clipboard, WebAuthn, Permissions, Notifications, Geolocation,
  // Sensors, WakeLock, WebXR, Gamepad, MIDI, USB, Bluetooth, HID, Serial, Speech, Navigation, etc.
  return "platform";
}

function escapeIdent(name) {
  if (!name || typeof name !== "string") return "arg";
  let clean = name.replace(/[^A-Za-z0-9_]/g, "_");
  if (/^[0-9]/.test(clean)) clean = "_" + clean;
  if (/^[A-Z]/.test(clean)) clean = clean[0].toLowerCase() + clean.slice(1);
  if (EXP_KEYWORDS.has(clean)) clean = clean + "_";
  return clean;
}

function escapeMethodName(name) {
  if (!name || typeof name !== "string") return "call_";
  let clean = name.replace(/[^A-Za-z0-9_]/g, "_");
  if (/^[0-9]/.test(clean)) clean = "_" + clean;
  // Method names after `.` can be any lowercase ident OR keyword (is_field_name_token),
  // OR uppercase ident (const names). Only guard against empty/invalid chars.
  return clean;
}

function escapeTopFnName(name) {
  let clean = escapeIdent(name);
  if (EXP_BUILTINS.has(clean)) clean = clean + "_";
  return clean;
}

function isValidTypeName(name) {
  return typeof name === "string" && /^[A-Z][A-Za-z0-9_]*$/.test(name) && !EXP_BUILTINS.has(name);
}

// Parse all WebRef specs and merge partials/mixins/typedefs/enums/callbacks.
const parsedSpecs = await webrefIdl.parseAll();
const bcd = JSON.parse(
  fs.readFileSync(path.join(TOOLCHAIN, "@mdn", "browser-compat-data", "data.json"), "utf8")
);
const libDomText = fs.readFileSync(
  path.join(TOOLCHAIN, "typescript", "lib", "lib.dom.d.ts"),
  "utf8"
);
const libDomInterfaces = new Set(
  [...libDomText.matchAll(/^interface ([A-Z][A-Za-z0-9_]+)/gm)].map((m) => m[1])
);

const interfaces = new Map(); // name -> { name, inheritance, members, specs, isMixin }
const mixins = new Map();     // name -> { name, members, specs }
const includesList = [];      // { target, includes }
const typedefs = new Map();   // name -> idlType
const enums = new Set();      // name
const dictionaries = new Map(); // name -> { name, inheritance, members, spec }
const callbacks = new Map();  // name -> { name, idlType, arguments }
const namespaces = new Map(); // name -> { name, members, specs }

for (const [specName, ast] of Object.entries(parsedSpecs)) {
  for (const def of ast) {
    if (def.type === "interface") {
      const expIfaceName = renameIface(def.name);
      if (!isValidTypeName(expIfaceName)) continue;
      const legacyNsAttr = (def.extAttrs || []).find((ea) => ea.name === "LegacyNamespace");
      const legacyNs =
        legacyNsAttr && legacyNsAttr.rhs && typeof legacyNsAttr.rhs.value === "string"
          ? legacyNsAttr.rhs.value
          : null;
      const qualifiedJsName = legacyNs ? `${legacyNs}.${def.name}` : def.name;
      let entry = interfaces.get(expIfaceName);
      if (!entry) {
        entry = {
          name: expIfaceName,
          jsName: qualifiedJsName,
          inheritance: def.inheritance ? renameIface(def.inheritance) : null,
          members: [],
          specs: new Set(),
          primarySpec: def.partial ? null : specName,
        };
        interfaces.set(expIfaceName, entry);
      }
      entry.specs.add(specName);
      if (legacyNs) {
        entry.jsName = qualifiedJsName;
      }
      if (!def.partial) {
        if (!entry.primarySpec) entry.primarySpec = specName;
        if (def.inheritance) entry.inheritance = renameIface(def.inheritance);
      }
      if (def.members) entry.members.push(...def.members);
    } else if (def.type === "interface mixin") {
      let entry = mixins.get(def.name);
      if (!entry) {
        entry = { name: def.name, members: [], specs: new Set() };
        mixins.set(def.name, entry);
      }
      entry.specs.add(specName);
      if (def.members) entry.members.push(...def.members);
    } else if (def.type === "includes") {
      includesList.push({ target: def.target, includes: def.includes });
    } else if (def.type === "typedef") {
      typedefs.set(def.name, def.idlType);
    } else if (def.type === "enum") {
      enums.add(def.name);
    } else if (def.type === "dictionary") {
      let entry = dictionaries.get(def.name);
      if (!entry) {
        entry = { name: def.name, inheritance: def.inheritance || null, members: [], spec: specName };
        dictionaries.set(def.name, entry);
      }
      if (!def.partial && def.inheritance) entry.inheritance = def.inheritance;
      if (def.members) entry.members.push(...def.members);
    } else if (def.type === "callback") {
      callbacks.set(def.name, { name: def.name, idlType: def.idlType, arguments: def.arguments || [] });
    } else if (def.type === "callback interface") {
      // e.g. EventListener, NodeFilter, XPathNSResolver
      callbacks.set(def.name, { name: def.name, isCallbackIface: true, members: def.members || [] });
    } else if (def.type === "namespace") {
      let entry = namespaces.get(def.name);
      if (!entry) {
        entry = { name: def.name, members: [], specs: new Set(), primarySpec: specName };
        namespaces.set(def.name, entry);
      }
      entry.specs.add(specName);
      if (!def.partial) entry.primarySpec = specName;
      if (def.members) entry.members.push(...def.members);
    }
  }
}

// Flatten all `includes` mixins onto target interfaces.
for (const inc of includesList) {
  const target = interfaces.get(renameIface(inc.target));
  const mixin = mixins.get(inc.includes);
  if (target && mixin) {
    target.members.push(...mixin.members);
  }
}

// Assign each WebRef interface to its layer, ensuring parent is ALWAYS in <= child's layer.
const ifaceLayer = new Map();
for (const [name, entry] of interfaces) {
  if (PREDECLARED_CORE_TYPES.has(name)) {
    ifaceLayer.set(name, PREDECLARED_CORE_TYPES.get(name));
    continue;
  }
  ifaceLayer.set(name, classifyInterface(name, entry.primarySpec || [...entry.specs][0] || ""));
}

// Enforce inheritance DAG invariant: layer(child) >= layer(parent).
// Promote children up (or pull core ancestors down if needed) until fixed point.
for (let iter = 0; iter < 16; iter++) {
  let changed = false;
  for (const [name, entry] of interfaces) {
    if (PREDECLARED_CORE_TYPES.has(name)) continue;
    const parent = entry.inheritance;
    if (!parent || !ifaceLayer.has(parent)) continue;
    const cl = LAYER_INDEX.get(ifaceLayer.get(name));
    const pl = LAYER_INDEX.get(ifaceLayer.get(parent));
    const childDeps = LAYERS[cl].deps;
    const parentMod = ifaceLayer.get(parent);
    if (parentMod !== ifaceLayer.get(name) && !childDeps.includes(parentMod)) {
      // Child's layer cannot import parent's layer directly -> place child in platform
      // or promote parent/child cleanly.
      if (pl > cl) {
        ifaceLayer.set(name, parentMod);
        changed = true;
      } else {
        // Parent is in a sibling layer not in child's deps -> move child to platform
        ifaceLayer.set(name, "platform");
        changed = true;
      }
    }
  }
  if (!changed) break;
}

function canImportLayer(fromLayerName, targetLayerName) {
  if (fromLayerName === targetLayerName) return true;
  const idx = LAYER_INDEX.get(fromLayerName);
  return LAYERS[idx].deps.includes(targetLayerName);
}

function qualifyType(typeName, currentLayer) {
  if (typeName === "AbortSignal") return "AbortSignal";
  const mappedName = renameIface(typeName);
  const home = ifaceLayer.get(mappedName) || PREDECLARED_CORE_TYPES.get(mappedName);
  if (!home) return null;
  if (home === currentLayer) return mappedName;
  if (canImportLayer(currentLayer, home)) return `${home}.${mappedName}`;
  // Walk inheritance chain to nearest ancestor visible in currentLayer!
  let cur = interfaces.get(mappedName)?.inheritance || null;
  for (let steps = 0; steps < 16 && cur; steps++) {
    const ch = ifaceLayer.get(cur) || PREDECLARED_CORE_TYPES.get(cur);
    if (ch === currentLayer) return cur;
    if (ch && canImportLayer(currentLayer, ch)) return `${ch}.${cur}`;
    cur = interfaces.get(cur)?.inheritance || null;
  }
  return currentLayer === "collections" ? "JsObject" : "collections.JsObject";
}

function anyType(currentLayer) {
  return currentLayer === "collections" ? "JsAny" : "collections.JsAny";
}

function objType(currentLayer) {
  return currentLayer === "collections" ? "JsObject" : "collections.JsObject";
}

function mutArrayType(elemTy, currentLayer) {
  const base = currentLayer === "collections" ? "MutArray" : "collections.MutArray";
  return `${base}<${elemTy}>`;
}

// Convert Web IDL type AST into { expType, intRange, isPromise, innerPromiseType, nullable }
function mapIdlType(idlType, currentLayer, depth = 0) {
  if (!idlType || depth > 8) {
    return { expType: anyType(currentLayer), intRange: null, isPromise: false, nullable: false };
  }

  const nullable = Boolean(idlType.nullable);

  // Union type: map up to 4 distinct Exp arms using Union2..Union4, else JsAny.
  if (idlType.union && Array.isArray(idlType.idlType)) {
    const arms = [];
    const seen = new Set();
    for (const sub of idlType.idlType) {
      const m = mapIdlType(sub, currentLayer, depth + 1);
      if (m.isPromise) continue;
      let t = m.expType;
      if (t === anyType(currentLayer)) {
        return { expType: anyType(currentLayer), intRange: null, isPromise: false, nullable };
      }
      if (!seen.has(t)) {
        seen.add(t);
        arms.push(t);
      }
    }
    let expType = anyType(currentLayer);
    if (arms.length === 1) expType = arms[0];
    else if (arms.length >= 2 && arms.length <= 4) {
      expType = `Union${arms.length}<${arms.join(", ")}>`;
    }
    return { expType, intRange: null, isPromise: false, nullable };
  }

  // Generic container types: Promise<T>, sequence<T>, FrozenArray<T>, ObservableArray<T>, record<K, V>
  if (idlType.generic) {
    const g = idlType.generic;
    const args = Array.isArray(idlType.idlType) ? idlType.idlType : [idlType.idlType];
    if (g === "Promise") {
      const inner = mapIdlType(args[0], currentLayer, depth + 1);
      const ret = inner.nullable && inner.expType !== "Unit" && !inner.expType.startsWith("Option<")
        ? `Option<${inner.expType}>`
        : inner.expType;
      return {
        expType: ret,
        intRange: inner.intRange,
        isPromise: true,
        nullable: false,
      };
    }
    if (g === "sequence" || g === "FrozenArray" || g === "ObservableArray") {
      const elem = mapIdlType(args[0], currentLayer, depth + 1);
      const elemTy = elem.nullable && elem.expType !== "Unit" && !elem.expType.startsWith("Option<")
        ? `Option<${elem.expType}>`
        : elem.expType;
      return { expType: mutArrayType(elemTy, currentLayer), intRange: null, isPromise: false, nullable };
    }
    if (g === "record") {
      return { expType: objType(currentLayer), intRange: null, isPromise: false, nullable };
    }
    return { expType: anyType(currentLayer), intRange: null, isPromise: false, nullable };
  }

  const raw = idlType.idlType;
  if (typeof raw !== "string") {
    return { expType: anyType(currentLayer), intRange: null, isPromise: false, nullable };
  }

  // Primitive Web IDL types
  switch (raw) {
    case "undefined":
    case "void":
      return { expType: "Unit", intRange: null, isPromise: false, nullable: false };
    case "boolean":
      return { expType: "Bool", intRange: null, isPromise: false, nullable };
    case "DOMString":
    case "USVString":
    case "ByteString":
    case "CSSOMString":
      return { expType: "String", intRange: null, isPromise: false, nullable };
    case "unsigned long":
    case "unsigned short":
    case "octet":
      return { expType: "Int", intRange: "u32", isPromise: false, nullable };
    case "long":
    case "short":
    case "byte":
      return { expType: "Int", intRange: "i32", isPromise: false, nullable };
    case "long long":
    case "unsigned long long":
      return { expType: "Int", intRange: null, isPromise: false, nullable };
    case "float":
    case "double":
    case "unrestricted float":
    case "unrestricted double":
      return { expType: "Float", intRange: null, isPromise: false, nullable };
    case "bigint":
      return { expType: anyType(currentLayer), intRange: null, isPromise: false, nullable };
    case "any":
      return { expType: anyType(currentLayer), intRange: null, isPromise: false, nullable: false };
    case "object":
      return { expType: objType(currentLayer), intRange: null, isPromise: false, nullable };
    case "symbol":
      return { expType: anyType(currentLayer), intRange: null, isPromise: false, nullable };
  }

  // Typedef resolution
  if (typedefs.has(raw)) {
    const resolved = mapIdlType(typedefs.get(raw), currentLayer, depth + 1);
    return { ...resolved, nullable: nullable || resolved.nullable };
  }

  // Enum -> String (zero-overhead JS string union)
  if (enums.has(raw)) {
    return { expType: "String", intRange: null, isPromise: false, nullable };
  }

  // Dictionary -> JsObject (zero-overhead plain JS object / typed helper)
  if (dictionaries.has(raw)) {
    return { expType: objType(currentLayer), intRange: null, isPromise: false, nullable };
  }

  // Callback -> typed Exp function type!
  if (callbacks.has(raw)) {
    const cb = callbacks.get(raw);
    if (cb.isCallbackIface) {
      if (raw === "EventListener") {
        const evTy = qualifyType("Event", currentLayer) || anyType(currentLayer);
        return { expType: `(${evTy}) -> Unit`, intRange: null, isPromise: false, nullable };
      }
      return { expType: anyType(currentLayer), intRange: null, isPromise: false, nullable };
    }
    const paramTys = (cb.arguments || [])
      .filter((a) => !a.variadic)
      .slice(0, 4)
      .map((a) => {
        const m = mapIdlType(a.idlType, currentLayer, depth + 1);
        return m.expType === "Unit" ? anyType(currentLayer) : m.expType;
      });
    const ret = mapIdlType(cb.idlType, currentLayer, depth + 1);
    const retTy = ret.isPromise ? anyType(currentLayer) : ret.expType;
    return { expType: `(${paramTys.join(", ")}) -> ${retTy}`, intRange: null, isPromise: false, nullable };
  }

  // Known interface or predeclared core type
  const q = qualifyType(raw, currentLayer);
  if (q) {
    return { expType: q, intRange: null, isPromise: false, nullable };
  }

  return { expType: anyType(currentLayer), intRange: null, isPromise: false, nullable };
}

function wrapOption(ty) {
  if (ty === "Unit" || ty.startsWith("Option<")) return ty;
  return `Option<${ty}>`;
}

// Hand-crafted foundational JS containers & helpers in stdlib/web/collections.exp
function buildCollectionsPreamble() {
  return `-- Auto-generated by tools/gen_web_bindings.mjs (do not edit manually)
-- Sources: @webref/idl ${VERSIONS.webrefIdl}, @mdn/browser-compat-data ${VERSIONS.mdnBcd}, TypeScript ${VERSIONS.typescript}
-- Layer 0: Zero-overhead JS core host types, mutable containers, and DOMException

#extern(js, type: "unknown")
export type JsAny

#extern(js, type: "object", extends: JsAny)
export type JsObject

#extern(js, type: "Error", extends: JsObject)
export type JsError

#extern(js, type: "DOMException", extends: JsError)
export type DOMException

export enum DOMExceptionErr
    AbortError(String)
    ConstraintError(String)
    DataCloneError(String)
    DataError(String)
    HierarchyRequestError(String)
    InvalidAccessError(String)
    InvalidCharacterError(String)
    InvalidModificationError(String)
    InvalidStateError(String)
    NetworkError(String)
    NotAllowedError(String)
    NotFoundError(String)
    NotReadableError(String)
    NotSupportedError(String)
    QuotaExceededError(String)
    SecurityError(String)
    SyntaxError(String)
    TimeoutError(String)
    TransactionInactiveError(String)
    TypeError(String)
    RangeError(String)
    Other(String)
end

#extern(js, type: "Array", extends: JsObject)
export type MutArray<t>

#extern(js, type: "Map", extends: JsObject)
export type MutMap<k, v>

#extern(js, type: "Set", extends: JsObject)
export type MutSet<t>

#extern(js, type: "WeakMap", extends: JsObject)
export type WeakMap<k, v>

#extern(js, type: "WeakSet", extends: JsObject)
export type WeakSet<t>

#extern(js, type: "WeakRef", extends: JsObject)
export type WeakRef<t>

#extern(js, type: "FinalizationRegistry", extends: JsObject)
export type FinalizationRegistry

#extern(js, type: "Promise", extends: JsObject)
export type Promise<t>

#extern(js, type: "Date", extends: JsObject)
export type Date

#extern(js, type: "RegExp", extends: JsObject)
export type RegExp

#extern(js, type: "Console", extends: JsObject)
export type Console

#extern(js, type: "Intl.DateTimeFormat", extends: JsObject)
export type IntlDateTimeFormat

#extern(js, type: "Intl.NumberFormat", extends: JsObject)
export type IntlNumberFormat

#extern(js, type: "Intl.Collator", extends: JsObject)
export type IntlCollator

#extern(js, type: "Intl.PluralRules", extends: JsObject)
export type IntlPluralRules

#extern(js, type: "Intl.RelativeTimeFormat", extends: JsObject)
export type IntlRelativeTimeFormat

#extern(js, type: "Intl.ListFormat", extends: JsObject)
export type IntlListFormat

#extern(js, type: "Intl.Segmenter", extends: JsObject)
export type IntlSegmenter

-- JsError & DOMException members
#extern(js, get: "name", raw: true)
export fn JsError.name(self) -> String
end

#extern(js, get: "message", raw: true)
export fn JsError.message(self) -> String
end

#extern(js, get: "stack", raw: true)
export fn JsError.stack(self) -> Option<String>
end

#extern(js, new: "DOMException", raw: true)
export fn newDOMException(message: String, name: String) -> DOMException
end

#extern(js, get: "code", raw: true, range: "u32")
export fn DOMException.code(self) -> Int
end

-- MutArray<t>: zero-overhead native JS Array<T>
#extern(js, new: "Array", raw: true)
export fn newMutArray<t>() -> MutArray<t>
end

#extern(js, new: "Array", raw: true)
export fn newMutArraySized<t>(len: Int) -> MutArray<t>
end

#extern(js, get: "length", raw: true, range: "u32")
export fn MutArray.length<t>(self) -> Int
end

#extern(js, set: "length", raw: true)
export fn MutArray.setLength<t>(self, len: Int)
end

#extern(js, index_get: true, raw: true)
export fn MutArray.at<t>(self, index: Int) -> t
end

#extern(js, index_set: true, raw: true)
export fn MutArray.put<t>(self, index: Int, value: t)
end

#extern(js, method: "push", raw: true, range: "u32")
export fn MutArray.push<t>(self, value: t) -> Int
end

#extern(js, method: "pop", raw: true)
export fn MutArray.pop<t>(self) -> Option<t>
end

#extern(js, method: "shift", raw: true)
export fn MutArray.shift<t>(self) -> Option<t>
end

#extern(js, method: "unshift", raw: true, range: "u32")
export fn MutArray.unshift<t>(self, value: t) -> Int
end

#extern(js, method: "indexOf", raw: true, range: "i32")
export fn MutArray.indexOf<t>(self, value: t) -> Int
end

#extern(js, method: "includes", raw: true)
export fn MutArray.includes<t>(self, value: t) -> Bool
end

#extern(js, method: "slice", raw: true)
export fn MutArray.slice<t>(self, start: Int, end_: Int) -> MutArray<t>
end

#extern(js, method: "splice", raw: true)
export fn MutArray.splice<t>(self, start: Int, deleteCount: Int) -> MutArray<t>
end

#extern(js, method: "splice", raw: true)
export fn MutArray.spliceInsert<t>(self, start: Int, deleteCount: Int, item: t) -> MutArray<t>
end

#extern(js, method: "reverse", raw: true)
export fn MutArray.reverse<t>(self) -> MutArray<t>
end

#extern(js, method: "fill", raw: true)
export fn MutArray.fill<t>(self, value: t) -> MutArray<t>
end

#extern(js, method: "join", raw: true)
export fn MutArray.join<t>(self, sep: String) -> String
end

#extern(js, method: "sort", raw: true)
export fn MutArray.sortBy<t>(self, cmp: (t, t) -> Int) -> MutArray<t>
end

-- MutMap<k, v>: zero-overhead native JS Map<K, V>
#extern(js, new: "Map", raw: true)
export fn newMutMap<k, v>() -> MutMap<k, v>
end

#extern(js, get: "size", raw: true, range: "u32")
export fn MutMap.size<k, v>(self) -> Int
end

#extern(js, method: "get", raw: true)
export fn MutMap.get<k, v>(self, key: k) -> Option<v>
end

#extern(js, method: "set", raw: true)
export fn MutMap.set<k, v>(self, key: k, value: v) -> MutMap<k, v>
end

#extern(js, method: "has", raw: true)
export fn MutMap.has<k, v>(self, key: k) -> Bool
end

#extern(js, method: "delete", raw: true)
export fn MutMap.delete<k, v>(self, key: k) -> Bool
end

#extern(js, method: "clear", raw: true)
export fn MutMap.clear<k, v>(self)
end

#extern(js, method: "forEach", raw: true)
export fn MutMap.forEach<k, v>(self, cb: (v, k) -> Unit)
end

-- MutSet<t>: zero-overhead native JS Set<T>
#extern(js, new: "Set", raw: true)
export fn newMutSet<t>() -> MutSet<t>
end

#extern(js, get: "size", raw: true, range: "u32")
export fn MutSet.size<t>(self) -> Int
end

#extern(js, method: "add", raw: true)
export fn MutSet.add<t>(self, value: t) -> MutSet<t>
end

#extern(js, method: "has", raw: true)
export fn MutSet.has<t>(self, value: t) -> Bool
end

#extern(js, method: "delete", raw: true)
export fn MutSet.delete<t>(self, value: t) -> Bool
end

#extern(js, method: "clear", raw: true)
export fn MutSet.clear<t>(self)
end

#extern(js, method: "forEach", raw: true)
export fn MutSet.forEach<t>(self, cb: (t) -> Unit)
end

-- WeakMap, WeakSet, WeakRef
#extern(js, new: "WeakMap", raw: true)
export fn newWeakMap<k, v>() -> WeakMap<k, v>
end

#extern(js, method: "get", raw: true)
export fn WeakMap.get<k, v>(self, key: k) -> Option<v>
end

#extern(js, method: "set", raw: true)
export fn WeakMap.set<k, v>(self, key: k, value: v) -> WeakMap<k, v>
end

#extern(js, method: "has", raw: true)
export fn WeakMap.has<k, v>(self, key: k) -> Bool
end

#extern(js, method: "delete", raw: true)
export fn WeakMap.delete<k, v>(self, key: k) -> Bool
end

#extern(js, new: "WeakSet", raw: true)
export fn newWeakSet<t>() -> WeakSet<t>
end

#extern(js, method: "add", raw: true)
export fn WeakSet.add<t>(self, value: t) -> WeakSet<t>
end

#extern(js, method: "has", raw: true)
export fn WeakSet.has<t>(self, value: t) -> Bool
end

#extern(js, method: "delete", raw: true)
export fn WeakSet.delete<t>(self, value: t) -> Bool
end

#extern(js, new: "WeakRef", raw: true)
export fn newWeakRef<t>(target: t) -> WeakRef<t>
end

#extern(js, method: "deref", raw: true)
export fn WeakRef.deref<t>(self) -> Option<t>
end

-- Date, RegExp, JSON, Object, Console, Intl
#extern(js, new: "Date", raw: true)
export fn newDate() -> Date
end

#extern(js, global: "Date.now", raw: true)
export fn dateNow() -> Float
end

#extern(js, method: "getTime", raw: true)
export fn Date.getTime(self) -> Float
end

#extern(js, method: "toISOString", raw: true)
export fn Date.toISOString(self) -> String
end

#extern(js, new: "RegExp", raw: true)
export fn newRegExp(pattern: String, flags: String) -> RegExp
end

#extern(js, method: "test", raw: true)
export fn RegExp.test(self, text: String) -> Bool
end

#extern(js, global: "JSON.stringify", raw: true)
export fn jsonStringify<a>(value: a) -> String
end

#extern(js, global: "JSON.parse", raw: true, throws: DOMExceptionErr)
export fn jsonParse(text: String) -> JsAny ! {Fail<DOMExceptionErr>}
end

#extern(js, global: "JSON.parse", raw: true)
export fn jsonParseUnchecked(text: String) -> JsAny
end

#extern(js, new: "Object", raw: true)
export fn newJsObject() -> JsObject
end

#extern(js, index_get: true, raw: true)
export fn JsObject.getProp(self, key: String) -> JsAny
end

#extern(js, index_set: true, raw: true)
export fn JsObject.setProp<a>(self, key: String, value: a)
end

#extern(js, global: "Object.keys", raw: true)
export fn objectKeys(obj: JsObject) -> MutArray<String>
end

#extern(js, global: "Object.assign", raw: true)
export fn objectAssign(target: JsObject, src: JsObject) -> JsObject
end

#extern(js, global: "Object.create", raw: true, null_none: true)
export fn objectCreate(proto: Option<JsObject>) -> JsObject
end

#extern(js, global: "structuredClone", raw: true)
export fn structuredClone<a>(value: a) -> a
end

#extern(js, global: "encodeURIComponent", raw: true)
export fn encodeURIComponent(s: String) -> String
end

#extern(js, global: "decodeURIComponent", raw: true)
export fn decodeURIComponent(s: String) -> String
end

#extern(js, val: "console", raw: true)
export fn console() -> Console
end

#extern(js, method: "log", raw: true)
export fn Console.log<a>(self, value: a)
end

#extern(js, method: "warn", raw: true)
export fn Console.warn<a>(self, value: a)
end

#extern(js, method: "error", raw: true)
export fn Console.error<a>(self, value: a)
end

#extern(js, method: "time", raw: true)
export fn Console.time(self, label: String)
end

#extern(js, method: "timeEnd", raw: true)
export fn Console.timeEnd(self, label: String)
end

-- Intl APIs
#extern(js, new: "Intl.DateTimeFormat", raw: true)
export fn newDateTimeFormat(locale: String, options: JsObject) -> IntlDateTimeFormat
end

#extern(js, method: "format", raw: true)
export fn IntlDateTimeFormat.format(self, date: Date) -> String
end

#extern(js, new: "Intl.NumberFormat", raw: true)
export fn newNumberFormat(locale: String, options: JsObject) -> IntlNumberFormat
end

#extern(js, method: "format", raw: true)
export fn IntlNumberFormat.format(self, value: Float) -> String
end

#extern(js, new: "Intl.Collator", raw: true)
export fn newCollator(locale: String) -> IntlCollator
end

#extern(js, method: "compare", raw: true, range: "i32")
export fn IntlCollator.compare(self, a: String, b: String) -> Int
end

#extern(js, new: "Intl.PluralRules", raw: true)
export fn newPluralRules(locale: String) -> IntlPluralRules
end

#extern(js, method: "select", raw: true)
export fn IntlPluralRules.select(self, n: Float) -> String
end

#extern(js, new: "Intl.RelativeTimeFormat", raw: true)
export fn newRelativeTimeFormat(locale: String) -> IntlRelativeTimeFormat
end

#extern(js, method: "format", raw: true)
export fn IntlRelativeTimeFormat.format(self, value: Float, unit: String) -> String
end

#extern(js, new: "Intl.ListFormat", raw: true)
export fn newListFormat(locale: String) -> IntlListFormat
end

#extern(js, method: "format", raw: true)
export fn IntlListFormat.format(self, items: MutArray<String>) -> String
end

#extern(js, new: "Intl.Segmenter", raw: true)
export fn newSegmenter(locale: String) -> IntlSegmenter
end

#extern(js, identity: true, raw: true)
export fn asJsAny<a>(v: a) -> JsAny
end

#extern(js, global: "String", raw: true)
export fn jsString<a>(v: a) -> String
end

#extern(js, global: "Number", raw: true)
export fn jsNumber<a>(v: a) -> Float
end

#extern(js, global: "Boolean", raw: true)
export fn jsBool<a>(v: a) -> Bool
end
`;
}

// Foundational Binary / TypedArray / WebAssembly declarations in stdlib/web/binary.exp
function buildBinaryPreamble() {
  const typedArrays = [
    ["Int8Array", "Int", "i32"],
    ["Uint8Array", "Int", "u32"],
    ["Uint8ClampedArray", "Int", "u32"],
    ["Int16Array", "Int", "i32"],
    ["Uint16Array", "Int", "u32"],
    ["Int32Array", "Int", "i32"],
    ["Uint32Array", "Int", "u32"],
    ["Float16Array", "Float", null],
    ["Float32Array", "Float", null],
    ["Float64Array", "Float", null],
    ["BigInt64Array", "collections.JsAny", null],
    ["BigUint64Array", "collections.JsAny", null],
  ];
  let out = `
-- ArrayBuffer, SharedArrayBuffer, DataView, and TypedArrays
#extern(js, type: "ArrayBuffer", extends: collections.JsObject)
export type ArrayBuffer

#extern(js, type: "SharedArrayBuffer", extends: collections.JsObject)
export type SharedArrayBuffer

#extern(js, type: "ArrayBufferView", extends: collections.JsObject)
export type ArrayBufferView

#extern(js, type: "DataView", extends: ArrayBufferView)
export type DataView

#extern(js, new: "ArrayBuffer", raw: true)
export fn newArrayBuffer(byteLength: Int) -> ArrayBuffer
end

#extern(js, get: "byteLength", raw: true, range: "u32")
export fn ArrayBuffer.byteLength(self) -> Int
end

#extern(js, method: "slice", raw: true)
export fn ArrayBuffer.slice(self, begin: Int, end_: Int) -> ArrayBuffer
end

#extern(js, new: "SharedArrayBuffer", raw: true)
export fn newSharedArrayBuffer(byteLength: Int) -> SharedArrayBuffer
end

#extern(js, get: "byteLength", raw: true, range: "u32")
export fn SharedArrayBuffer.byteLength(self) -> Int
end

#extern(js, get: "buffer", raw: true)
export fn ArrayBufferView.buffer(self) -> ArrayBuffer
end

#extern(js, get: "byteOffset", raw: true, range: "u32")
export fn ArrayBufferView.byteOffset(self) -> Int
end

#extern(js, get: "byteLength", raw: true, range: "u32")
export fn ArrayBufferView.byteLength(self) -> Int
end

#extern(js, new: "DataView", raw: true)
export fn newDataView(buffer: ArrayBuffer) -> DataView
end

#extern(js, method: "getUint8", raw: true, range: "u32")
export fn DataView.getUint8(self, byteOffset: Int) -> Int
end

#extern(js, method: "setUint8", raw: true)
export fn DataView.setUint8(self, byteOffset: Int, value: Int)
end

#extern(js, method: "getInt32", raw: true, range: "i32")
export fn DataView.getInt32(self, byteOffset: Int, littleEndian: Bool) -> Int
end

#extern(js, method: "setInt32", raw: true)
export fn DataView.setInt32(self, byteOffset: Int, value: Int, littleEndian: Bool)
end

#extern(js, method: "getFloat32", raw: true)
export fn DataView.getFloat32(self, byteOffset: Int, littleEndian: Bool) -> Float
end

#extern(js, method: "setFloat32", raw: true)
export fn DataView.setFloat32(self, byteOffset: Int, value: Float, littleEndian: Bool)
end

#extern(js, method: "getFloat64", raw: true)
export fn DataView.getFloat64(self, byteOffset: Int, littleEndian: Bool) -> Float
end

#extern(js, method: "setFloat64", raw: true)
export fn DataView.setFloat64(self, byteOffset: Int, value: Float, littleEndian: Bool)
end
`;

  for (const [name, elemTy, rng] of typedArrays) {
    const rngAttr = rng ? `, range: "${rng}"` : "";
    out += `
#extern(js, type: "${name}", extends: ArrayBufferView)
export type ${name}

#extern(js, new: "${name}", raw: true)
export fn new${name}(length: Int) -> ${name}
end

#extern(js, new: "${name}", raw: true)
export fn new${name}FromBuffer(buffer: ArrayBuffer) -> ${name}
end

#extern(js, new: "${name}", raw: true)
export fn new${name}FromArray(values: collections.MutArray<${elemTy}>) -> ${name}
end

#extern(js, get: "length", raw: true, range: "u32")
export fn ${name}.length(self) -> Int
end

#extern(js, index_get: true, raw: true${rngAttr})
export fn ${name}.at(self, index: Int) -> ${elemTy}
end

#extern(js, index_set: true, raw: true)
export fn ${name}.put(self, index: Int, value: ${elemTy})
end

#extern(js, method: "subarray", raw: true)
export fn ${name}.subarray(self, begin: Int, end_: Int) -> ${name}
end

#extern(js, method: "set", raw: true)
export fn ${name}.copyFrom(self, src: ${name}, offset: Int)
end

#extern(js, method: "fill", raw: true)
export fn ${name}.fill(self, value: ${elemTy}) -> ${name}
end
`;
  }
  return out;
}

// High-ergonomics module-specific globals and zero-overhead element/platform helpers.
function buildModuleExtras(layerName) {
  switch (layerName) {
    case "cssom":
      return `
-- CSS namespace helpers
#extern(js, global: "CSS.supports", raw: true)
export fn cssSupports(conditionText: String) -> Bool
end

#extern(js, global: "CSS.supports", raw: true)
export fn cssSupportsProp(property: String, value: String) -> Bool
end

#extern(js, global: "CSS.escape", raw: true)
export fn cssEscape(ident: String) -> String
end

#extern(js, global: "CSS.px", raw: true)
export fn cssPx(value: Float) -> CSSUnitValue
end

#extern(js, global: "CSS.percent", raw: true)
export fn cssPercent(value: Float) -> CSSUnitValue
end

#extern(js, global: "CSS.rem", raw: true)
export fn cssRem(value: Float) -> CSSUnitValue
end
`;
    case "dom":
      return `
-- Document & CustomElementRegistry globals and fast DOM helpers
#extern(js, val: "document", raw: true)
export fn document() -> Document
end

#extern(js, val: "customElements", raw: true)
export fn customElements() -> CustomElementRegistry
end

#extern(js, method: "cloneNode", raw: true)
export fn Node.cloneDeep(self, deep: Bool) -> Node
end

#extern(js, get: "adoptedStyleSheets", raw: true)
export fn Document.adoptedStyleSheetsArr(self) -> collections.MutArray<cssom.CSSStyleSheet>
end

#extern(js, set: "adoptedStyleSheets", raw: true)
export fn Document.setAdoptedStyleSheetsArr(self, sheets: collections.MutArray<cssom.CSSStyleSheet>)
end

#extern(js, get: "adoptedStyleSheets", raw: true)
export fn ShadowRoot.adoptedStyleSheetsArr(self) -> collections.MutArray<cssom.CSSStyleSheet>
end

#extern(js, set: "adoptedStyleSheets", raw: true)
export fn ShadowRoot.setAdoptedStyleSheetsArr(self, sheets: collections.MutArray<cssom.CSSStyleSheet>)
end

#extern(js, instanceof: "Element", raw: true)
export fn isElement(node: Node) -> Bool
end

#extern(js, instanceof: "Text", raw: true)
export fn isText(node: Node) -> Bool
end

#extern(js, instanceof: "Comment", raw: true)
export fn isComment(node: Node) -> Bool
end

#extern(js, instanceof: "DocumentFragment", raw: true)
export fn isDocumentFragment(node: Node) -> Bool
end

#extern(js, method: "getAttribute", raw: true)
export fn Element.attr(self, name: String) -> Option<String>
end
`;
    case "html":
      return `
-- Window, Location, History, Navigator globals & typed HTML element helpers
#extern(js, val: "window", raw: true)
export fn window() -> Window
end

#extern(js, val: "location", raw: true)
export fn location() -> Location
end

#extern(js, val: "history", raw: true)
export fn history() -> History
end

#extern(js, val: "navigator", raw: true)
export fn navigator() -> Navigator
end

#extern(js, val: "document.body", raw: true)
export fn documentBody() -> HTMLElement
end

#extern(js, val: "document.head", raw: true)
export fn documentHead() -> HTMLHeadElement
end

#extern(js, val: "document.documentElement", raw: true)
export fn documentElement() -> HTMLHtmlElement
end

#extern(js, val: "document.activeElement", raw: true)
export fn activeElement() -> Option<dom.Element>
end

#extern(js, global: "getComputedStyle", raw: true)
export fn getComputedStyle(elt: dom.Element) -> cssom.CSSStyleDeclaration
end

#extern(js, global: "matchMedia", raw: true)
export fn matchMedia(query: String) -> cssom.MediaQueryList
end

#extern(js, method: "createElement", raw: true)
export fn createHTMLElement(doc: dom.Document, tag: String) -> HTMLElement
end

#extern(js, method: "createElement", raw: true)
export fn createDiv(doc: dom.Document, tag: String) -> HTMLDivElement
end

#extern(js, method: "createElement", raw: true)
export fn createTemplate(doc: dom.Document, tag: String) -> HTMLTemplateElement
end

#extern(js, method: "createElement", raw: true)
export fn createCanvas(doc: dom.Document, tag: String) -> HTMLCanvasElement
end

#extern(js, method: "createElement", raw: true)
export fn createInput(doc: dom.Document, tag: String) -> HTMLInputElement
end

#extern(js, method: "createElement", raw: true)
export fn createButton(doc: dom.Document, tag: String) -> HTMLButtonElement
end

#extern(js, method: "createElement", raw: true)
export fn createDialog(doc: dom.Document, tag: String) -> HTMLDialogElement
end

#extern(js, instanceof: "HTMLElement", raw: true)
export fn isHTMLElement(node: dom.Node) -> Bool
end

#extern(js, instanceof: "HTMLInputElement", raw: true)
export fn isHTMLInputElement(node: dom.Node) -> Bool
end

#extern(js, instanceof: "HTMLButtonElement", raw: true)
export fn isHTMLButtonElement(node: dom.Node) -> Bool
end

#extern(js, instanceof: "HTMLCanvasElement", raw: true)
export fn isHTMLCanvasElement(node: dom.Node) -> Bool
end

#extern(js, instanceof: "HTMLDialogElement", raw: true)
export fn isHTMLDialogElement(node: dom.Node) -> Bool
end

#extern(js, instanceof: "HTMLTemplateElement", raw: true)
export fn isHTMLTemplateElement(node: dom.Node) -> Bool
end

#extern(js, identity: true, raw: true)
export fn nodeAsHTMLElement(node: dom.Node) -> HTMLElement
end

#extern(js, identity: true, raw: true)
export fn nodeAsInput(node: dom.Node) -> HTMLInputElement
end

#extern(js, identity: true, raw: true)
export fn nodeAsCanvas(node: dom.Node) -> HTMLCanvasElement
end

#extern(js, identity: true, raw: true)
export fn nodeAsDialog(node: dom.Node) -> HTMLDialogElement
end

#extern(js, identity: true, raw: true)
export fn nodeAsTemplate(node: dom.Node) -> HTMLTemplateElement
end

#extern(js, identity: true, raw: true)
export fn targetAsElement(target: events.EventTarget) -> dom.Element
end

#extern(js, identity: true, raw: true)
export fn targetAsHTMLElement(target: events.EventTarget) -> HTMLElement
end

#extern(js, identity: true, raw: true)
export fn targetAsInput(target: events.EventTarget) -> HTMLInputElement
end

#extern(js, method: "getElementById", raw: true)
export fn documentElementById(doc: dom.Document, id: String) -> Option<HTMLElement>
end
`;
    case "svg":
      return `
-- SVG namespace helpers
#extern(js, method: "createElementNS", raw: true)
export fn createSVGElement(doc: dom.Document, ns: String, tag: String) -> SVGElement
end

#extern(js, method: "createElementNS", raw: true)
export fn createSVGSVGElement(doc: dom.Document, ns: String, tag: String) -> SVGSVGElement
end

#extern(js, method: "createElementNS", raw: true)
export fn createSVGPathElement(doc: dom.Document, ns: String, tag: String) -> SVGPathElement
end
`;
    case "mathml":
      return `
-- MathML namespace helpers
#extern(js, method: "createElementNS", raw: true)
export fn createMathMLElement(doc: dom.Document, ns: String, tag: String) -> MathMLElement
end
`;
    case "observers":
      return `
-- Performance global
#extern(js, val: "performance", raw: true)
export fn performance() -> Performance
end
`;
    case "scheduling":
      return `
-- Native browser scheduling, animation frames, timers, and microtasks
#extern(js, global: "requestAnimationFrame", raw: true, range: "u32")
export fn requestAnimationFrame(cb: (Float) -> Unit) -> Int
end

#extern(js, global: "cancelAnimationFrame", raw: true)
export fn cancelAnimationFrame(id: Int)
end

#extern(js, global: "requestIdleCallback", raw: true, range: "u32")
export fn requestIdleCallback(cb: (IdleDeadline) -> Unit) -> Int
end

#extern(js, global: "cancelIdleCallback", raw: true)
export fn cancelIdleCallback(id: Int)
end

#extern(js, global: "queueMicrotask", raw: true)
export fn queueMicrotask(cb: () -> Unit)
end

#extern(js, global: "setTimeout", raw: true, range: "u32")
export fn setTimeout(cb: () -> Unit, delayMs: Int) -> Int
end

#extern(js, global: "clearTimeout", raw: true)
export fn clearTimeout(id: Int)
end

#extern(js, global: "setInterval", raw: true, range: "u32")
export fn setInterval(cb: () -> Unit, delayMs: Int) -> Int
end

#extern(js, global: "clearInterval", raw: true)
export fn clearInterval(id: Int)
end

#extern(js, val: "scheduler", raw: true)
export fn scheduler() -> Scheduler
end

#extern(js, global: "atob", raw: true)
export fn atob(encoded: String) -> String
end

#extern(js, global: "btoa", raw: true)
export fn btoa(data: String) -> String
end
`;
    case "network":
      return `
-- Fetch API globals (zero-overhead native Promise -> Exp Async bridge)
#extern(js, global: "fetch", raw: true, async: true)
export fn fetch(url: String) -> Response ! {Async}
end

#extern(js, global: "fetch", raw: true, async: true)
export fn fetchInit(url: String, init: collections.JsObject) -> Response ! {Async}
end

#extern(js, global: "fetch", raw: true, async: true, throws: collections.DOMExceptionErr)
export fn fetchChecked(url: String, init: collections.JsObject) -> Response ! {Async, Fail<collections.DOMExceptionErr>}
end

-- WebAssembly Web API streaming helpers (compileStreaming / instantiateStreaming)
#extern(js, global: "WebAssembly.compileStreaming", raw: true, async: true)
export fn wasmCompileStreaming(source: Response) -> binary.Module ! {Async}
end

#extern(js, global: "WebAssembly.instantiateStreaming", raw: true, async: true)
export fn wasmInstantiateStreaming(source: Response) -> binary.WebAssemblyInstantiatedSource ! {Async}
end

#extern(js, global: "WebAssembly.instantiateStreaming", raw: true, async: true)
export fn wasmInstantiateStreamingWith(source: Response, imports: collections.JsObject) -> binary.WebAssemblyInstantiatedSource ! {Async}
end
`;
    case "storage":
      return `
-- Storage, IndexedDB, CacheStorage, CookieStore globals
#extern(js, val: "localStorage", raw: true)
export fn localStorage() -> Storage
end

#extern(js, val: "sessionStorage", raw: true)
export fn sessionStorage() -> Storage
end

#extern(js, val: "indexedDB", raw: true)
export fn indexedDB() -> IDBFactory
end

#extern(js, val: "caches", raw: true)
export fn caches() -> CacheStorage
end

#extern(js, val: "cookieStore", raw: true)
export fn cookieStore() -> CookieStore
end
`;
    case "graphics":
      return `
-- Canvas context getters with zero-overhead direct JS call
#extern(js, method: "getContext", raw: true)
export fn getContext2D(canvas: html.HTMLCanvasElement, kind: String) -> Option<CanvasRenderingContext2D>
end

#extern(js, method: "getContext", raw: true)
export fn getContextWebGL2(canvas: html.HTMLCanvasElement, kind: String) -> Option<WebGL2RenderingContext>
end

#extern(js, method: "getContext", raw: true)
export fn getContextWebGPU(canvas: html.HTMLCanvasElement, kind: String) -> Option<GPUCanvasContext>
end

#extern(js, global: "createImageBitmap", raw: true, async: true)
export fn createImageBitmap(image: collections.JsAny) -> ImageBitmap ! {Async}
end
`;
    case "binary":
      return `
-- WebAssembly typed descriptors, instantiated source, and namespace helpers
export type MemoryDescriptor = {
    initial: Int
    maximum: Option<Int>
    shared: Option<Bool>
}

#extern(js, new: "WebAssembly.Memory", raw: true)
export fn newMemoryWith(descriptor: MemoryDescriptor) -> Memory
end

#extern(js, type: "WebAssembly.WebAssemblyInstantiatedSource", extends: collections.JsObject)
export type WebAssemblyInstantiatedSource

#extern(js, get: "module", raw: true)
export fn WebAssemblyInstantiatedSource.module(self) -> Module
end

#extern(js, get: "instance", raw: true)
export fn WebAssemblyInstantiatedSource.instance(self) -> Instance
end

#extern(js, get: "exports", raw: true)
export fn Instance.exportsAs<t>(self) -> t
end

#extern(js, global: "WebAssembly.validate", raw: true)
export fn wasmValidate(bytes: Union2<ArrayBuffer, ArrayBufferView>) -> Bool
end

#extern(js, global: "WebAssembly.compile", raw: true, async: true)
export fn wasmCompile(bytes: Union2<ArrayBuffer, ArrayBufferView>) -> Module ! {Async}
end

#extern(js, global: "WebAssembly.instantiate", raw: true, async: true)
export fn wasmInstantiate(bytes: Union2<ArrayBuffer, ArrayBufferView>) -> WebAssemblyInstantiatedSource ! {Async}
end

#extern(js, global: "WebAssembly.instantiate", raw: true, async: true)
export fn wasmInstantiateWith(bytes: Union2<ArrayBuffer, ArrayBufferView>, imports: collections.JsObject) -> WebAssemblyInstantiatedSource ! {Async}
end

#extern(js, global: "WebAssembly.instantiate", raw: true, async: true)
export fn wasmInstantiateModule(moduleObject: Module) -> Instance ! {Async}
end

#extern(js, global: "WebAssembly.instantiate", raw: true, async: true)
export fn wasmInstantiateModuleWith(moduleObject: Module, imports: collections.JsObject) -> Instance ! {Async}
end

#extern(js, val: "WebAssembly.JSTag", raw: true)
export fn wasmJSTag() -> Tag
end
`;
    case "platform":
      return `
-- WebCrypto global
#extern(js, val: "crypto", raw: true)
export fn crypto() -> Crypto
end
`;
    default:
      return "";
  }
}

// Topological sort interfaces within each layer so `extends: Parent` always precedes child.
function topoSortInterfaces(names) {
  const nameSet = new Set(names);
  const visited = new Set();
  const result = [];
  function visit(n) {
    if (visited.has(n)) return;
    visited.add(n);
    const entry = interfaces.get(n);
    if (entry && entry.inheritance && nameSet.has(entry.inheritance)) {
      visit(entry.inheritance);
    }
    result.push(n);
  }
  for (const n of [...names].sort()) visit(n);
  return result;
}

const unsupportedByCategory = new Map();
function recordUnsupported(category, detail) {
  let list = unsupportedByCategory.get(category);
  if (!list) {
    list = [];
    unsupportedByCategory.set(category, list);
  }
  list.push(detail);
}

// Emit all members of one WebRef interface cleanly, with overload disambiguation,
// getter/setter pairs, constructors, indexers, constants, and zero duplicate names.
function emitInterfaceMembers(entry, currentLayer, stats, topFnNames) {
  const lines = [];
  const ifaceName = entry.name;
  const jsIfaceName = entry.jsName || entry.name;
  const usedMethodNames = new Set();
  const usedStaticNames = new Set();
  let hasIndexGet = false;
  let hasIndexSet = false;
  let hasStringifier = false;

  // Track operations by name so overloaded methods emit cleanly without duplicates.
  const opsByName = new Map();
  const staticOpsByName = new Map();
  const ctors = [];
  const attrs = new Map(); // attrName -> { readonly, idlType }
  const consts = new Map(); // constName -> { idlType }
  let indexGetter = null;
  let indexSetter = null;

  const isJsIdent = (s) => typeof s === "string" && /^[A-Za-z_$][A-Za-z0-9_$]*$/.test(s);

  for (const m of entry.members) {
    if (m.type === "attribute") {
      if (!isJsIdent(m.name)) {
        recordUnsupported("non_ident_attribute", `${ifaceName}.${m.name}`);
        continue;
      }
      if (m.special === "static") {
        recordUnsupported("static_attribute", `${ifaceName}.${m.name}`);
        continue;
      }
      if (!attrs.has(m.name)) {
        attrs.set(m.name, { readonly: Boolean(m.readonly), idlType: m.idlType });
      } else if (!m.readonly) {
        attrs.get(m.name).readonly = false;
      }
    } else if (m.type === "const") {
      if (isJsIdent(m.name) && !consts.has(m.name)) {
        consts.set(m.name, { idlType: m.idlType });
      }
    } else if (m.type === "constructor") {
      ctors.push(m);
    } else if (m.type === "iterable" || m.type === "maplike" || m.type === "setlike" || m.type === "async_iterable") {
      recordUnsupported(m.type, ifaceName);
    } else if (m.type === "operation") {
      if (m.special === "getter" && !m.name && m.arguments?.length === 1) {
        if (!indexGetter) indexGetter = m;
        continue;
      }
      if (m.special === "setter" && !m.name && m.arguments?.length === 2) {
        if (!indexSetter) indexSetter = m;
        continue;
      }
      if (m.special === "deleter" && !m.name) {
        recordUnsupported("anonymous_deleter", ifaceName);
        continue;
      }
      if (m.special === "stringifier" && !m.name) {
        hasStringifier = true;
        continue;
      }
      if (!isJsIdent(m.name)) continue;
      if (m.special === "static") {
        if (!staticOpsByName.has(m.name)) staticOpsByName.set(m.name, []);
        staticOpsByName.get(m.name).push(m);
      } else {
        if (!opsByName.has(m.name)) opsByName.set(m.name, []);
        opsByName.get(m.name).push(m);
      }
    }
  }

  // Constructors -> top-level `export fn new<IfaceName>(...) -> <IfaceName>`
  if (ctors.length > 0) {
    // Sort by required arg count ascending, pick minimal & maximal arity if distinct.
    const sorted = [...ctors].sort((a, b) => {
      const ra = (a.arguments || []).filter((x) => !x.optional && !x.variadic).length;
      const rb = (b.arguments || []).filter((x) => !x.optional && !x.variadic).length;
      return ra - rb || (a.arguments?.length || 0) - (b.arguments?.length || 0);
    });
    const emitCtor = (ctor, fnName, includeOptional) => {
      if (topFnNames.has(fnName)) return;
      const args = (ctor.arguments || []).filter((a) => !a.variadic && (includeOptional || !a.optional));
      const pNames = new Set();
      const params = [];
      let hasReqNullable = false;
      let hasOptArg = false;
      for (const a of args) {
        let pn = escapeIdent(a.name);
        while (pNames.has(pn)) pn += "_";
        pNames.add(pn);
        const mapped = mapIdlType(a.idlType, currentLayer);
        let ty = mapped.expType === "Unit" ? anyType(currentLayer) : mapped.expType;
        if (a.optional) {
          ty = wrapOption(ty);
          hasOptArg = true;
        } else if (mapped.nullable) {
          ty = wrapOption(ty);
          hasReqNullable = true;
        }
        params.push(`${pn}: ${ty}`);
      }
      const attrsStr = [
        `new: "${jsIfaceName}"`,
        `raw: true`,
        ...(hasReqNullable && !hasOptArg ? [`null_none: true`] : []),
        ...(includeOptional && hasOptArg ? [`omit_undefined: true`] : []),
      ].join(", ");
      topFnNames.add(fnName);
      lines.push(`#extern(js, ${attrsStr})`);
      lines.push(`export fn ${fnName}(${params.join(", ")}) -> ${ifaceName}`);
      lines.push(`end`);
      stats.constructors += 1;
    };
    const primary = sorted[0];
    const reqCount = (primary.arguments || []).filter((x) => !x.optional && !x.variadic).length;
    const totalCount = (primary.arguments || []).filter((x) => !x.variadic).length;
    emitCtor(primary, `new${ifaceName}`, false);
    if (totalCount > reqCount) {
      emitCtor(primary, `new${ifaceName}Opt`, true);
    } else if (sorted.length > 1) {
      const alt = sorted[sorted.length - 1];
      if ((alt.arguments || []).length !== (primary.arguments || []).length) {
        emitCtor(alt, `new${ifaceName}Opt`, true);
      }
    }
  }

  // Constants -> static `export fn Iface.CONST() -> T` (emits raw `Iface.CONST`)
  for (const [cName, cInfo] of consts) {
    const mName = escapeMethodName(cName);
    if (usedStaticNames.has(mName) || usedMethodNames.has(mName)) continue;
    const mapped = mapIdlType(cInfo.idlType, currentLayer);
    if (mapped.expType === "Unit" || mapped.isPromise) continue;
    const rng = mapped.intRange ? `, range: "${mapped.intRange}"` : "";
    usedStaticNames.add(mName);
    lines.push(`#extern(js, val: "${jsIfaceName}.${cName}", raw: true${rng})`);
    lines.push(`export fn ${ifaceName}.${mName}() -> ${mapped.expType}`);
    lines.push(`end`);
    stats.constants += 1;
  }
  if (hasStringifier && !usedMethodNames.has("toString") && !opsByName.has("toString")) {
    usedMethodNames.add("toString");
    lines.push(`#extern(js, method: "toString", raw: true)`);
    lines.push(`export fn ${ifaceName}.toString(self) -> String`);
    lines.push(`end`);
    stats.methods += 1;
  }

  // Attributes -> getter `export fn Iface.prop(self) -> T` + setter `export fn Iface.setProp(self, v: T)`
  for (const [aName, aInfo] of attrs) {
    const mName = escapeMethodName(aName);
    if (usedMethodNames.has(mName)) continue;
    const mapped = mapIdlType(aInfo.idlType, currentLayer);
    if (mapped.isPromise) continue;
    const retTy = mapped.nullable ? wrapOption(mapped.expType) : mapped.expType;
    if (retTy === "Unit") continue;
    const rng = !mapped.nullable && mapped.intRange ? `, range: "${mapped.intRange}"` : "";
    usedMethodNames.add(mName);
    lines.push(`#extern(js, get: "${aName}", raw: true${rng})`);
    lines.push(`export fn ${ifaceName}.${mName}(self) -> ${retTy}`);
    lines.push(`end`);
    stats.attributes += 1;

    if (!aInfo.readonly) {
      const cap = aName[0].toUpperCase() + aName.slice(1);
      let setterName = `set${cap}`;
      if (usedMethodNames.has(setterName) || opsByName.has(setterName)) {
        setterName = `set_${aName}`;
      }
      while (usedMethodNames.has(setterName) || opsByName.has(setterName)) {
        setterName += "_";
      }
      usedMethodNames.add(setterName);
      // For nullable string setters (e.g. textContent, nodeValue, ariaLabel, role),
      // accept String directly for zero-ceremony `el.textContent = "hi"` ergonomics.
      const isNullableStrSetter = mapped.nullable && mapped.expType === "String";
      const setterValTy = isNullableStrSetter ? "String" : retTy;
      const setNull = mapped.nullable && !isNullableStrSetter ? `, null_none: true` : "";
      lines.push(`#extern(js, set: "${aName}", raw: true${setNull})`);
      lines.push(`export fn ${ifaceName}.${setterName}(self, value: ${setterValTy})`);
      lines.push(`end`);
      stats.setters += 1;
    }
  }

  // Unnamed indexed getter / setter (`list[i]`, `list[i] = v`)
  if (indexGetter && !hasIndexGet) {
    const idxArg = mapIdlType(indexGetter.arguments[0].idlType, currentLayer);
    const retMap = mapIdlType(indexGetter.idlType, currentLayer);
    if (!retMap.isPromise && retMap.expType !== "Unit") {
      const idxTy = idxArg.expType === "Unit" ? "Int" : idxArg.expType;
      const retTy = retMap.nullable ? wrapOption(retMap.expType) : retMap.expType;
      let mName = "indexGet";
      while (usedMethodNames.has(mName)) mName += "_";
      usedMethodNames.add(mName);
      hasIndexGet = true;
      const rng = !retMap.nullable && retMap.intRange ? `, range: "${retMap.intRange}"` : "";
      lines.push(`#extern(js, index_get: true, raw: true${rng})`);
      lines.push(`export fn ${ifaceName}.${mName}(self, index: ${idxTy}) -> ${retTy}`);
      lines.push(`end`);
      stats.methods += 1;
    }
  }
  if (indexSetter && !hasIndexSet) {
    const idxArg = mapIdlType(indexSetter.arguments[0].idlType, currentLayer);
    const valArg = mapIdlType(indexSetter.arguments[1].idlType, currentLayer);
    const idxTy = idxArg.expType === "Unit" ? "Int" : idxArg.expType;
    const valTy = valArg.expType === "Unit" ? anyType(currentLayer) : valArg.expType;
    let mName = "indexSet";
    while (usedMethodNames.has(mName)) mName += "_";
    usedMethodNames.add(mName);
    hasIndexSet = true;
    lines.push(`#extern(js, index_set: true, raw: true)`);
    lines.push(`export fn ${ifaceName}.${mName}(self, index: ${idxTy}, value: ${valTy})`);
    lines.push(`end`);
    stats.methods += 1;
  }

  // Instance operations
  const emitOp = (op, mName, includeOptional, asVariadic = false) => {
    if (usedMethodNames.has(mName)) return;
    const allArgs = op.arguments || [];
    const chosenArgs = includeOptional
      ? allArgs
      : allArgs.filter((a) => !a.optional);
    const pNames = new Set(["self"]);
    const params = ["self"];
    let hasNullableArg = false;
    let hasOptArg = false;
    let isVariadicOp = false;
    for (let idx = 0; idx < chosenArgs.length; idx++) {
      const a = chosenArgs[idx];
      let pn = escapeIdent(a.name);
      while (pNames.has(pn)) pn += "_";
      pNames.add(pn);
      const m = mapIdlType(a.idlType, currentLayer);
      let ty = m.expType === "Unit" ? anyType(currentLayer) : m.expType;
      const isCallbackParam = ty.includes(" -> ");
      if (asVariadic && a.variadic && idx === chosenArgs.length - 1) {
        ty = `List<${ty}>`;
        isVariadicOp = true;
      } else if (a.optional && !a.variadic) {
        ty = wrapOption(ty);
        hasOptArg = true;
      } else if (m.nullable && !isCallbackParam && !a.variadic) {
        ty = wrapOption(ty);
        hasNullableArg = true;
      }
      params.push(`${pn}: ${ty}`);
    }
    const ret = mapIdlType(op.idlType, currentLayer);
    const retTy = ret.nullable && !ret.isPromise ? wrapOption(ret.expType) : ret.expType;
    const attrParts = [`method: "${op.name}"`, `raw: true`];
    if (ret.isPromise) attrParts.push(`async: true`);
    if (isVariadicOp) attrParts.push(`variadic: true`);
    if (hasNullableArg && !hasOptArg) attrParts.push(`null_none: true`);
    if (hasOptArg) attrParts.push(`omit_undefined: true`);
    if (!ret.nullable && !ret.isPromise && ret.intRange) attrParts.push(`range: "${ret.intRange}"`);
    const effPart = ret.isPromise ? ` ! {Async}` : ``;
    const fmtRet = ret.isPromise && retTy.includes(" -> ") ? `(${retTy})` : retTy;
    const retPart = retTy === "Unit" && !ret.isPromise ? `` : ` -> ${fmtRet}`;
    usedMethodNames.add(mName);
    lines.push(`#extern(js, ${attrParts.join(", ")})`);
    lines.push(`export fn ${ifaceName}.${mName}(${params.join(", ")})${retPart}${effPart}`);
    lines.push(`end`);
    stats.methods += 1;
  };

  for (const [opName, overloads] of opsByName) {
    const mName = escapeMethodName(opName);
    if (usedMethodNames.has(mName)) continue;
    const sorted = [...overloads].sort((a, b) => {
      const ra = (a.arguments || []).filter((x) => !x.optional && !x.variadic).length;
      const rb = (b.arguments || []).filter((x) => !x.optional && !x.variadic).length;
      return ra - rb || (a.arguments?.length || 0) - (b.arguments?.length || 0);
    });
    const primary = sorted[0];
    const primaryArgs = primary.arguments || [];
    const nonVar = primaryArgs.filter((x) => !x.variadic);
    const reqCnt = nonVar.filter((x) => !x.optional).length;
    emitOp(primary, mName, false, false);
    const varOp = sorted.find((o) => {
      const as = o.arguments || [];
      return as.length > 0 && as[as.length - 1].variadic;
    });
    if (varOp) {
      let manyName = `${mName}Many`;
      while (usedMethodNames.has(manyName) || opsByName.has(manyName)) manyName += "_";
      emitOp(varOp, manyName, false, true);
    }
    if (nonVar.length > reqCnt) {
      let optName = `${mName}Opt`;
      while (usedMethodNames.has(optName) || opsByName.has(optName)) optName += "_";
      emitOp(primary, optName, true, false);
    } else if (sorted.length > 1) {
      const widest = sorted[sorted.length - 1];
      if ((widest.arguments || []).length !== primaryArgs.length) {
        let optName = `${mName}Opt`;
        while (usedMethodNames.has(optName) || opsByName.has(optName)) optName += "_";
        emitOp(widest, optName, true, false);
      }
    }
  }

  // Static operations -> `export fn Iface.staticOp(...)` with `#extern(js, global: "Iface.op", raw: true)`
  for (const [opName, overloads] of staticOpsByName) {
    const mName = escapeMethodName(opName);
    if (usedMethodNames.has(mName) || usedStaticNames.has(mName)) continue;
    const primary = overloads[0];
    const args = (primary.arguments || []).filter((a) => !a.variadic && !a.optional);
    const pNames = new Set();
    const params = [];
    let hasNullableArg = false;
    for (const a of args) {
      let pn = escapeIdent(a.name);
      while (pNames.has(pn)) pn += "_";
      pNames.add(pn);
      const m = mapIdlType(a.idlType, currentLayer);
      let ty = m.expType === "Unit" ? anyType(currentLayer) : m.expType;
      if (m.nullable) {
        ty = wrapOption(ty);
        hasNullableArg = true;
      }
      params.push(`${pn}: ${ty}`);
    }
    const ret = mapIdlType(primary.idlType, currentLayer);
    const retTy = ret.nullable && !ret.isPromise ? wrapOption(ret.expType) : ret.expType;
    const attrParts = [`global: "${jsIfaceName}.${opName}"`, `raw: true`];
    if (ret.isPromise) attrParts.push(`async: true`);
    if (hasNullableArg) attrParts.push(`null_none: true`);
    if (!ret.nullable && !ret.isPromise && ret.intRange) attrParts.push(`range: "${ret.intRange}"`);
    const effPart = ret.isPromise ? ` ! {Async}` : ``;
    const fmtRet = ret.isPromise && retTy.includes(" -> ") ? `(${retTy})` : retTy;
    const retPart = retTy === "Unit" && !ret.isPromise ? `` : ` -> ${fmtRet}`;
    usedStaticNames.add(mName);
    lines.push(`#extern(js, ${attrParts.join(", ")})`);
    lines.push(`export fn ${ifaceName}.${mName}(${params.join(", ")})${retPart}${effPart}`);
    lines.push(`end`);
    stats.staticMethods += 1;
  }

  return lines;
}

// Group WebRef interfaces by layer
const layerInterfaces = new Map(LAYERS.map((l) => [l.name, []]));
for (const [name] of interfaces) {
  if (PREDECLARED_CORE_TYPES.has(name)) continue;
  const layer = ifaceLayer.get(name);
  layerInterfaces.get(layer).push(name);
}

fs.mkdirSync(OUT_DIR, { recursive: true });

const manifestModules = [];
let totalInterfaces = PREDECLARED_CORE_TYPES.size;
let totalAttributes = 0;
let totalSetters = 0;
let totalMethods = 0;
let totalStaticMethods = 0;
let totalConstructors = 0;
let totalConstants = 0;

for (const layer of LAYERS) {
  const layerName = layer.name;
  const outLines = [];
  const topFnNames = new Set();
  const stats = {
    interfaces: 0,
    attributes: 0,
    setters: 0,
    methods: 0,
    staticMethods: 0,
    constructors: 0,
    constants: 0,
  };

  if (layerName === "collections") {
    outLines.push(buildCollectionsPreamble());
    stats.interfaces += [...PREDECLARED_CORE_TYPES.values()].filter((v) => v === "collections").length;
  } else {
    outLines.push(`-- Auto-generated by tools/gen_web_bindings.mjs (do not edit manually)`);
    outLines.push(
      `-- Sources: @webref/idl ${VERSIONS.webrefIdl}, @mdn/browser-compat-data ${VERSIONS.mdnBcd}, TypeScript ${VERSIONS.typescript}`
    );
    outLines.push(`-- Layer ${LAYER_INDEX.get(layerName)}: stdlib/web/${layerName}.exp`);
    outLines.push(``);
    for (const dep of layer.deps) {
      outLines.push(`import ${dep} = "./${dep}"`);
    }
    if (layerName === "binary") {
      outLines.push(buildBinaryPreamble());
      stats.interfaces += [...PREDECLARED_CORE_TYPES.values()].filter((v) => v === "binary").length;
    }
  }

  const sortedIfaces = topoSortInterfaces(layerInterfaces.get(layerName));
  stats.interfaces += sortedIfaces.length;

  // Phase 1: emit all opaque type declarations in topological inheritance order
  // so mutual references between interfaces in the same module always resolve!
  outLines.push(``);
  outLines.push(`-- Web IDL opaque host types (${sortedIfaces.length} interfaces)`);
  for (const name of sortedIfaces) {
    const entry = interfaces.get(name);
    let extendsClause = "";
    if (entry.inheritance) {
      const parentQ = qualifyType(entry.inheritance, layerName);
      if (parentQ && parentQ !== name) {
        extendsClause = `, extends: ${parentQ}`;
      }
    } else if (layerName !== "collections") {
      extendsClause = `, extends: collections.JsObject`;
    } else {
      extendsClause = `, extends: JsObject`;
    }
    outLines.push(`#extern(js, type: "${entry.jsName || name}"${extendsClause})`);
    outLines.push(`export type ${name}`);
  }

  // Phase 2: emit all interface members
  for (const name of sortedIfaces) {
    const entry = interfaces.get(name);
    const memberLines = emitInterfaceMembers(entry, layerName, stats, topFnNames);
    if (memberLines.length > 0) {
      outLines.push(``);
      outLines.push(`-- ${name}`);
      outLines.push(...memberLines);
    }
  }

  // Phase 3: module-specific ergonomic globals & helpers
  const extras = buildModuleExtras(layerName);
  if (extras) {
    outLines.push(extras);
  }

  const filePath = path.join(OUT_DIR, `${layerName}.exp`);
  const text = outLines.join("\n").replace(/\n{3,}/g, "\n\n") + "\n";
  fs.writeFileSync(filePath, text, "utf8");

  totalInterfaces += sortedIfaces.length;
  totalAttributes += stats.attributes;
  totalSetters += stats.setters;
  totalMethods += stats.methods;
  totalStaticMethods += stats.staticMethods;
  totalConstructors += stats.constructors;
  totalConstants += stats.constants;

  manifestModules.push({
    module: `stdlib/web/${layerName}.exp`,
    layer: LAYER_INDEX.get(layerName),
    deps: layer.deps,
    bytes: Buffer.byteLength(text, "utf8"),
    lines: text.split("\n").length,
    ...stats,
    sampleInterfaces: sortedIfaces.slice(0, 12),
  });
}

// Compute MDN Browser Compat Data & lib.dom.d.ts coverage stats across generated interfaces
let bcdTracked = 0;
let bcdAllThree = 0;
let bcdChrome = 0;
let bcdFirefox = 0;
let bcdSafari = 0;
let libDomMatched = 0;

function isSupported(entry) {
  if (!entry) return false;
  const first = Array.isArray(entry) ? entry[0] : entry;
  return Boolean(first && first.version_added && first.version_added !== false);
}

for (const name of interfaces.keys()) {
  if (libDomInterfaces.has(name)) libDomMatched += 1;
  const bcdEntry = bcd.api?.[name]?.__compat?.support;
  if (bcdEntry) {
    bcdTracked += 1;
    const c = isSupported(bcdEntry.chrome);
    const f = isSupported(bcdEntry.firefox);
    const s = isSupported(bcdEntry.safari);
    if (c) bcdChrome += 1;
    if (f) bcdFirefox += 1;
    if (s) bcdSafari += 1;
    if (c && f && s) bcdAllThree += 1;
  }
}

const manifest = {
  generator: "tools/gen_web_bindings.mjs",
  sources: {
    "@webref/idl": VERSIONS.webrefIdl,
    webidl2: VERSIONS.webidl2,
    "@mdn/browser-compat-data": VERSIONS.mdnBcd,
    typescript: VERSIONS.typescript,
  },
  corpus: {
    webrefSpecs: Object.keys(parsedSpecs).length,
    webrefInterfaces: interfaces.size,
    predeclaredJsCoreTypes: PREDECLARED_CORE_TYPES.size,
    webrefMixinsFlattened: mixins.size,
    webrefIncludesApplied: includesList.length,
    webrefDictionariesResolved: dictionaries.size,
    webrefEnumsResolved: enums.size,
    webrefTypedefsResolved: typedefs.size,
    webrefCallbacksResolved: callbacks.size,
    webrefNamespaces: namespaces.size,
  },
  generated: {
    modules: manifestModules.length,
    totalOpaqueTypes: totalInterfaces,
    totalAttributes,
    totalSetters,
    totalMethods,
    totalStaticMethods,
    totalConstructors,
    totalConstants,
    totalExternDeclarations:
      totalAttributes + totalSetters + totalMethods + totalStaticMethods + totalConstructors + totalConstants,
  },
  crossChecks: {
    mdnBcdTotalApiEntries: Object.keys(bcd.api || {}).length,
    mdnBcdMatchedInterfaces: bcdTracked,
    mdnBcdSupportedAllThreeEngines: bcdAllThree,
    mdnBcdChrome: bcdChrome,
    mdnBcdFirefox: bcdFirefox,
    mdnBcdSafari: bcdSafari,
    libDomDtsInterfaces: libDomInterfaces.size,
    libDomDtsMatchedInWebRef: libDomMatched,
  },
  unsupported: [...unsupportedByCategory.entries()].map(([category, items]) => ({
    category,
    count: items.length,
    samples: items.slice(0, 12),
  })),
  modules: manifestModules,
};

fs.writeFileSync(
  path.join(OUT_DIR, "coverage-manifest.json"),
  JSON.stringify(manifest, null, 2) + "\n",
  "utf8"
);

// Generate docs/web-api-coverage.md
const docMd = `# Exp Web Platform API Coverage

All browser platform bindings under \`stdlib/web/\` are generated deterministically from authoritative W3C/WHATWG/Khronos/WICG Web IDL definitions, cross-checked against MDN Browser Compat Data and TypeScript's \`lib.dom.d.ts\`.

## Authoritative Pinned Sources

| Package | Version | Role |
|---|---|---|
| \`@webref/idl\` | \`${VERSIONS.webrefIdl}\` | ${manifest.corpus.webrefSpecs} W3C/WHATWG/Khronos/WICG Web IDL specs (${manifest.corpus.webrefInterfaces} interfaces, ${manifest.corpus.webrefMixinsFlattened} mixins, ${manifest.corpus.webrefDictionariesResolved} dictionaries, ${manifest.corpus.webrefEnumsResolved} enums, ${manifest.corpus.webrefTypedefsResolved} typedefs) |
| \`webidl2\` | \`${VERSIONS.webidl2}\` | Authoritative Web IDL AST parser |
| \`@mdn/browser-compat-data\` | \`${VERSIONS.mdnBcd}\` | Cross-engine compatibility verification (${bcdTracked} tracked interfaces; ${bcdAllThree} baseline across Chromium, Firefox, and WebKit) |
| \`typescript\` | \`${VERSIONS.typescript}\` | \`lib.dom.d.ts\` cross-check (${libDomMatched} / ${libDomInterfaces.size} interfaces matched) + \`.d.ts\` import compiler API |

## Regeneration

\`\`\`bash
node tools/gen_web_bindings.mjs
\`\`\`

To generate zero-overhead Exp bindings from any third-party npm package's TypeScript \`.d.ts\` declarations:

\`\`\`bash
node tools/dts_to_exp.mjs path/to/library.d.ts --module "pkg-name" --out bindings.exp
\`\`\`

## Zero-Overhead Web IDL to Exp Mapping

| Web IDL Construct | Exp Binding | Emitted JavaScript | Runtime Overhead |
|---|---|---|---|
| \`interface HTMLDivElement : HTMLElement\` | \`#extern(js, type: "HTMLDivElement", extends: HTMLElement)\` | Erased (nominal subtyping at compile time) | 0 bytes |
| \`attribute DOMString textContent\` | \`get: "textContent"\` + \`set: "textContent"\` | \`el.textContent\` / \`el.textContent = v\` | 0 bytes |
| \`readonly attribute unsigned long length\` | \`get: "length", range: "u32"\` | \`el.length\` (elides \`$add64\` in \`for i in 0..n\`) | 0 bytes |
| \`Node? firstChild\` | \`-> Option<Node>\` (unboxed) | \`(el.firstChild ?? undefined)\` | 0 bytes |
| \`Node insertBefore(Node n, Node? ref)\` | \`null_none: true\` | \`el.insertBefore(n, null)\` | 0 bytes |
| \`Promise<Response> fetch(...)\` | \`async: true\` -> \`Response ! {Async}\` | Direct Promise continuation via \`$fiber\` | 0 wrapper allocs |
| \`(DOMString or Node)\` | \`Union2<String, Node>\` (untagged) | Direct JS value pass-through | 0 bytes |
| \`constructor(...)\` | \`new: "URL", raw: true\` | \`new URL(...)\` | 0 bytes |
| Indexed getter/setter | \`index_get: true\` / \`index_set: true\` | \`arr[i]\` / \`arr[i] = v\` | 0 bytes |

## Module Dependency Graph (Strictly Acyclic)

Total generated: **${manifest.generated.totalOpaqueTypes}** opaque host types and **${manifest.generated.totalExternDeclarations.toLocaleString()}** zero-overhead \`#extern\` declarations across **${manifest.generated.modules}** modules (${totalAttributes.toLocaleString()} getters, ${totalSetters.toLocaleString()} setters, ${totalMethods.toLocaleString()} methods, ${totalStaticMethods.toLocaleString()} static methods, ${totalConstructors.toLocaleString()} constructors, ${totalConstants.toLocaleString()} constants).

| Layer | Module | Dependencies | Types | Getters | Setters | Methods | Ctors | Consts |
|---:|---|---|---:|---:|---:|---:|---:|---:|
${manifestModules
  .map(
    (m) =>
      `| ${m.layer} | \`${m.module}\` | ${m.deps.length ? m.deps.join(", ") : "(none)"} | ${m.interfaces} | ${m.attributes} | ${m.setters} | ${m.methods + m.staticMethods} | ${m.constructors} | ${m.constants} |`
  )
  .join("\n")}

## Usage Example

\`\`\`exp
import dom = "web/dom"
import html = "web/html"

export fn mount(root: dom.Element)
    btn = html.createButton(dom.document(), "button")
    btn.textContent = "Clicked 0 times"
    btn.setAttribute("type", "button")
    root.appendChild(btn)
end
\`\`\`
`;

fs.writeFileSync(DOC_PATH, docMd, "utf8");

console.log(
  `Generated ${manifestModules.length} modules in stdlib/web/: ` +
    `${manifest.generated.totalOpaqueTypes} opaque types, ` +
    `${manifest.generated.totalExternDeclarations} #extern declarations ` +
    `(MDN BCD tracked=${bcdTracked}, 3-engine=${bcdAllThree}, lib.dom=${libDomMatched})`
);
