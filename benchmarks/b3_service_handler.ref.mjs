// Idiomatic hand-written ES2022+ JavaScript reference for B3 service handler benchmark.
// Exact semantic equivalent of benchmarks/b3_service_handler.exp using direct JS calls.

function factor() {
  return 1.000125;
}

function bias() {
  return 0.03125;
}

function step(acc, x) {
  return acc * 0.9999 + x * factor() - bias();
}

export function bench() {
  let acc = 1.0;
  let x = 0.5;
  for (let i = 0; i < 100000; i += 1) {
    acc = step(acc, x);
    x = x + 0.001;
  }
  return acc;
}
