import { mount } from "svelte";
import BenchApp from "./svelte_bench.svelte";
import { runSvelteDiamond } from "./svelte_diamond.svelte.js";

export function mountBench(root) {
  root.innerHTML = "";
  mount(BenchApp, { target: root });
}

export function runDiamondBench(iters) {
  return runSvelteDiamond(iters);
}
