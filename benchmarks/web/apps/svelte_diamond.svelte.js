import { flushSync } from "svelte";

export function runSvelteDiamond(iters) {
  let total = 0;
  const cleanup = $effect.root(() => {
    let src = $state.raw(0);
    const left = $derived(src * 2 + 1);
    const right = $derived(src * 3 + 2);
    const joined = $derived(left + right);
    $effect.pre(() => {
      total += joined;
    });
    flushSync();
    for (let i = 1; i <= iters; i++) {
      src = i;
      flushSync();
    }
  });
  cleanup();
  return total;
}
