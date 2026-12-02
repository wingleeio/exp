#!/usr/bin/env python3
"""Deterministic realistic pure-.exp large workspace generator for B8/B11 benchmarks.

Generates a self-contained pure .exp source file with configurable line count
(default: 10,000 LOC) exercising nominal records, nullary & payload variants,
exhaustive pattern matching (including guards), structural records & spreads,
for-range / for-each / while loops, conditionals, and inter-function calls.
"""

from __future__ import annotations

import argparse
from pathlib import Path


def _emit_component(idx: int) -> list[str]:
    """Emit exactly 100 lines of realistic, type-safe pure Exp code."""
    i_f = f"{idx + 1}.0"
    lines = [
        f"export enum Kind_{idx}",
        f"    Idle_{idx}",
        f"    Active_{idx}",
        f"    Paused_{idx}",
        f"    Done_{idx}",
        "end",
        "",
        f"export enum Shape_{idx}",
        f"    Circle_{idx}(radius: Float)",
        f"    Rect_{idx}(w: Float, h: Float)",
        f"    Tri_{idx}(base: Float, height: Float)",
        "end",
        "",
        f"export struct State_{idx}",
        "    x: Float",
        "    y: Float",
        "    vx: Float",
        "    vy: Float",
        "    weight: Float",
        "end",
        "",
        f"export fn kindWeight_{idx}(k: Kind_{idx}) -> Float",
        "    match k with",
        f"        Idle_{idx} then 0.25",
        f"        Active_{idx} then 1.0",
        f"        Paused_{idx} then 0.5",
        f"        Done_{idx} then 0.0",
        "    end",
        "end",
        "",
        f"export fn shapeArea_{idx}(s: Shape_{idx}) -> Float",
        "    match s with",
        f"        Circle_{idx}(r) then Float.pi * r * r",
        f"        Rect_{idx}(w, h) if w == h then w * w",
        f"        Rect_{idx}(w, h) then w * h",
        f"        Tri_{idx}(b, h) then 0.5 * b * h",
        "    end",
        "end",
        "",
        f"export fn totalArea_{idx}(shapes: List<Shape_{idx}>) -> Float",
        "    sum = 0.0",
        "    for s in shapes do",
        f"        sum = sum + shapeArea_{idx}(s)",
        "    end",
        "    sum",
        "end",
        "",
        f"export fn advanceState_{idx}(st: State_{idx}, dt: Float, k: Kind_{idx}) -> State_{idx}",
        f"    w = kindWeight_{idx}(k)",
        "    nx = st.x + st.vx * dt * w",
        "    ny = st.y + st.vy * dt * w",
        f"    nvx = st.vx * 0.995 + {i_f} * 0.001",
        "    nvy = st.vy * 0.995 - 9.81 * dt",
        "    { ...st, x: nx, y: ny, vx: nvx, vy: nvy }",
        "end",
        "",
        f"export fn summarizeRecord_{idx}(r: {{ a: Float, b: Float, c: Float, tag: Int }}) -> {{ score: Float, norm: Float, tag: Int }}",
        "    baseVal = r.a * 1.5 + r.b * 2.25 - r.c * 0.75",
        "    normVal = if baseVal < 0.0 then -baseVal else baseVal end",
        f"    {{ score: baseVal + {i_f}, norm: normVal + 1.0, tag: r.tag }}",
        "end",
        "",
        f"export fn classifyScore_{idx}(x: Float, y: Float) -> Float",
        f"    s1 = Circle_{idx}(radius: x)",
        f"    s2 = Rect_{idx}(w: x, h: y)",
        f"    s3 = Tri_{idx}(base: x + 1.0, height: y + 2.0)",
        f"    s4 = Rect_{idx}(w: y + 1.0, h: y + 1.0)",
        f"    totalArea_{idx}([s1, s2, s3, s4])",
        "end",
        "",
        f"export fn accumulateLoop_{idx}(limit: Int, seed: Float) -> Float",
        "    acc = seed",
        f"    st = State_{idx}(x: 1.0, y: 2.0, vx: 0.5, vy: -0.25, weight: 1.0)",
        "    for step in 0..limit do",
        "        rem = step % 4",
        "        kind = if rem == 0 then",
        f"            Active_{idx}",
        "        else if rem == 1 then",
        f"            Paused_{idx}",
        "        else if rem == 2 then",
        f"            Idle_{idx}",
        "        else",
        f"            Done_{idx}",
        "        end",
        f"        st = advanceState_{idx}(st, 0.016, kind)",
        f"        rec = summarizeRecord_{idx}({{ a: st.x, b: st.y, c: st.vx, tag: step }})",
        "        acc = acc + rec.score * 0.01 + rec.norm * 0.005",
        "    end",
        f"    acc + st.weight + classifyScore_{idx}(st.x, st.y)",
        "end",
        "",
        f"export fn fibScale_{idx}(steps: Float) -> Float",
        "    a = 0.0",
        "    b = 1.0",
        "    n = 0.0",
        "    while n < steps do",
        "        next = a + b",
        "        a = b",
        "        b = next",
        "        n = n + 1.0",
        "    end",
        f"    a + {i_f}",
        "end",
        "",
    ]
    assert len(lines) == 100, f"expected 100 lines per component, got {len(lines)}"
    return lines


def generate_large_workspace(target_file: Path, target_loc: int = 10_000) -> int:
    """Write a deterministic pure .exp file of ~target_loc lines; return exact LOC."""
    if target_loc < 100:
        target_loc = 100
    num_components = (target_loc + 99) // 100
    lines: list[str] = []
    for idx in range(num_components):
        lines.extend(_emit_component(idx))
    content = "\n".join(lines) + "\n"
    target_file.parent.mkdir(parents=True, exist_ok=True)
    target_file.write_text(content, encoding="utf-8")
    return len(lines)


def generate_multi_module_sources(
    num_modules: int = 50,
    loc_per_module: int = 1_000,
    num_dependents: int = 5,
    base_uri_dir: str = "file:///tmp/exp_b9_workspace",
) -> tuple[list[tuple[str, str]], str, int]:
    """Build an in-memory multi-module workspace for B9 incremental LSP benchmarking.

    Returns (modules, mod0_prefix, total_loc) where:
      - modules is a list of (uri, source) pairs; mod_00 defines `benchTarget(x: Int) -> Int`
        and mod_01..mod_{num_dependents} import `mod_00` and call `m0.benchTarget(x)`.
      - mod0_prefix is the stable prefix of mod_00 before `benchTarget`, allowing body-only
        edits to `benchTarget` with an unchanged exported interface hash.
      - total_loc is the exact total line count across all modules.
    """
    comps_per_mod = max(1, (loc_per_module + 99) // 100)
    mod0_lines: list[str] = []
    for c in range(comps_per_mod):
        mod0_lines.extend(_emit_component(c))
    mod0_prefix = "\n".join(mod0_lines)
    mod0_src = mod0_prefix + "\nexport fn benchTarget(x: Int) -> Int\n    x + 1\nend\n"

    modules: list[tuple[str, str]] = []
    total_loc = 0
    for m in range(num_modules):
        uri = f"{base_uri_dir}/mod_{m:03d}.exp"
        if m == 0:
            src = mod0_src
        else:
            mlines: list[str] = []
            if m <= num_dependents:
                mlines.extend(
                    [
                        'import m0 = "mod_000"',
                        "export fn useM0(x: Int) -> Int",
                        "    m0.benchTarget(x) + 1",
                        "end",
                        "",
                    ]
                )
            for c in range(comps_per_mod):
                mlines.extend(_emit_component(m * comps_per_mod + c))
            src = "\n".join(mlines) + "\n"
        total_loc += len(src.splitlines())
        modules.append((uri, src))
    return modules, mod0_prefix, total_loc


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Generate a deterministic large pure .exp benchmark file"
    )
    parser.add_argument("output", type=Path, help="Output .exp file path")
    parser.add_argument(
        "--loc",
        type=int,
        default=10_000,
        help="Target lines of code (rounded up to multiple of 100, default: 10000)",
    )
    args = parser.parse_args(argv)
    actual_loc = generate_large_workspace(args.output, args.loc)
    print(f"Generated {args.output} ({actual_loc} LOC)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
