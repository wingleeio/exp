// Idiomatic hand-written ES2022+ JavaScript tagged-result reference for B4.
// Exact semantic equivalent of benchmarks/b4_sync_fail.exp with zero Error allocations.

function validateStep(x) {
  if (x === 0.0) {
    return { ok: false, tag: 0, value: 0.0 };
  }
  if (x < 0.0) {
    return { ok: false, tag: 1, value: x };
  }
  if (x > 1000.0) {
    return { ok: false, tag: 2, value: x };
  }
  return { ok: true, value: x * 1.5 + 1.0 };
}

function recoverSoft(x) {
  const r = validateStep(x);
  if (!r.ok) {
    if (r.tag === 0) return { ok: true, value: 1.0 };
    if (r.tag === 1) return { ok: true, value: -r.value * 0.5 };
    return r;
  }
  return r;
}

export function setup() {
  const seed = [
    4.0,
    0.0,
    12.5,
    -6.0,
    25.0,
    1200.0,
    8.5,
    -3.5,
    0.0,
    42.0,
    19.25,
    1500.0,
    7.0,
    -11.0,
    33.5,
    16.0,
    0.0,
    21.75,
    2050.0,
    5.25,
    -8.0,
    14.0,
    29.5,
    11.0,
    9.75,
  ];
  const s50 = seed.concat(seed);
  const s100 = s50.concat(s50);
  const s200 = s100.concat(s100);
  const s400 = s200.concat(s200);
  const s800 = s400.concat(s400);
  const s1600 = s800.concat(s800);
  const s3200 = s1600.concat(s1600);
  const s6400 = s3200.concat(s3200);
  const s12800 = s6400.concat(s6400);
  const s25600 = s12800.concat(s12800);
  const s51200 = s25600.concat(s25600);
  return s51200
    .concat(s25600)
    .concat(s12800)
    .concat(s6400)
    .concat(s3200)
    .concat(s800);
}

export function bench(inputs) {
  let sum = 0.0;
  for (let i = 0; i < inputs.length; i += 1) {
    const r = recoverSoft(inputs[i]);
    const v = r.ok ? r.value : r.value * 0.01;
    sum = sum + v;
  }
  return sum;
}
