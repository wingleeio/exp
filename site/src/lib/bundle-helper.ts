import type { PrecompiledCodeBundle } from "../components/ExpPlaygroundCard";
import { compileExpBuildTime } from "./exp-compile";
import { renderExpCodeHtml } from "./highlight-targets";

export function buildPrecompiledBundle(code: string, includeCoreIr = false): PrecompiledCodeBundle {
  const inspected = compileExpBuildTime(code);
  const offsetsAreBytes =
    inspected.sourceEngine === "native-inspect" || inspected.sourceEngine === "wasm";
  return {
    source: inspected.source,
    expHtml: renderExpCodeHtml(inspected.source, inspected.tokens, [], offsetsAreBytes),
    js: inspected.js,
    dts: inspected.dts,
    c: inspected.c,
    sig: inspected.sig,
    coreIr: includeCoreIr ? inspected.core_ir : "",
    hovers: inspected.hovers,
    t0: inspected.t0,
    stats: inspected.stats,
    hasMain: /\bfn\s+main\s*\(/.test(inspected.source),
  };
}
