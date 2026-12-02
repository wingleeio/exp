// Idiomatic hand-written ES2022+ JavaScript reference for B1 pure compute benchmark.
// Exact semantic equivalent of benchmarks/b1_pure_compute.exp.

export function area(shape) {
  switch (shape.$tag) {
    case 0:
      return Math.PI * shape.radius * shape.radius;
    case 1:
      return shape.w === shape.h ? shape.w * shape.w : shape.w * shape.h;
  }
}

export function totalArea(shapes) {
  let sum = 0.0;
  for (let i = 0; i < shapes.length; i += 1) {
    sum += area(shapes[i]);
  }
  return sum;
}

function fibIter(n) {
  let a = 0;
  let b = 1;
  for (let i = 0; i < n; i += 1) {
    const next = a + b;
    a = b;
    b = next;
  }
  return a;
}

function fibSum(reps) {
  let acc = 0.0;
  for (let i = 0; i < reps; i += 1) {
    const n = 30 + (i % 16);
    acc += fibIter(n);
  }
  return acc;
}

export function stepParticle(p, dt) {
  return {
    vx: p.vx * 0.9999,
    vy: p.vy * 0.9999 - 9.81 * dt,
    x: p.x + p.vx * dt,
    y: p.y + p.vy * dt,
  };
}

function transformRecords(steps) {
  let p = { vx: 3.5, vy: -1.25, x: 1.0, y: 2.0 };
  let acc = 0.0;
  for (let i = 0; i < steps; i += 1) {
    p = stepParticle(p, 0.016);
    acc = (acc + p.x) - p.y;
  }
  return acc;
}

export function setup() {
  const seed = [
    { $tag: 0, radius: 1.5 },
    { $tag: 1, w: 2.0, h: 2.0 },
    { $tag: 1, w: 3.0, h: 4.5 },
    { $tag: 0, radius: 2.25 },
    { $tag: 1, w: 5.0, h: 1.5 },
    { $tag: 0, radius: 0.75 },
    { $tag: 1, w: 4.0, h: 4.0 },
    { $tag: 1, w: 1.25, h: 6.5 },
    { $tag: 0, radius: 3.5 },
    { $tag: 1, w: 2.5, h: 3.5 },
    { $tag: 0, radius: 1.25 },
    { $tag: 1, w: 3.0, h: 3.0 },
    { $tag: 1, w: 4.25, h: 2.75 },
    { $tag: 0, radius: 2.75 },
    { $tag: 1, w: 6.0, h: 1.25 },
    { $tag: 0, radius: 0.5 },
    { $tag: 1, w: 5.5, h: 5.5 },
    { $tag: 1, w: 2.25, h: 7.0 },
    { $tag: 0, radius: 4.0 },
    { $tag: 1, w: 1.75, h: 3.25 },
    { $tag: 0, radius: 1.85 },
    { $tag: 1, w: 2.8, h: 2.8 },
    { $tag: 1, w: 3.6, h: 4.1 },
    { $tag: 0, radius: 2.1 },
    { $tag: 1, w: 4.5, h: 2.2 },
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

export function bench(shapes) {
  const a = totalArea(shapes);
  const f = fibSum(20000) * 1e-6;
  const r = transformRecords(100000) * 1e-4;
  return a + f + r;
}
