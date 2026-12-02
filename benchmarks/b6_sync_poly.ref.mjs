// Idiomatic hand-written ES2022+ JavaScript reference for B6 sync polymorphism benchmark.
// Exact semantic equivalent of benchmarks/b6_sync_poly.exp (strictly synchronous,
// 0 Promise allocations, 0 microtask ticks).

function scale() {
  return 1.25;
}

function applyTwice(x, f) {
  return f(f(x));
}

function foldPoly(xs, init, f) {
  let acc = init;
  for (let i = 0; i < xs.length; i += 1) {
    acc = f(acc, xs[i]);
  }
  return acc;
}

function mapSumPoly(xs, f) {
  return foldPoly(xs, 0.0, (acc, x) => acc + applyTwice(x, f));
}

export function setup() {
  const seed = [
    1.0, 2.5, 3.25, 4.75, 5.5,
    6.125, 7.375, 8.0, 9.5, 10.25,
    11.5, 12.75, 13.0, 14.25, 15.5,
    16.0, 17.25, 18.5, 19.75, 20.0,
    21.25, 22.5, 23.75, 24.0, 25.5,
  ];
  const s50 = seed.concat(seed);
  const s100 = s50.concat(s50);
  const s200 = s100.concat(s100);
  const s400 = s200.concat(s200);
  const s800 = s400.concat(s400);
  const s1600 = s800.concat(s800);
  const s3200 = s1600.concat(s1600);
  const s6400 = s3200.concat(s3200);
  return s6400.concat(s3200).concat(s400);
}

export function bench(xs) {
  const pureSum = mapSumPoly(xs, (x) => x * 1.5 + 0.5);
  const svcSum = foldPoly(xs, 0.0, (acc, x) => acc + x * scale());
  return pureSum + svcSum;
}
