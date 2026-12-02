#!/usr/bin/env python3
"""Adversarial and type-directed differential fuzzer for the Exp compiler.

Modes:
  --mode adversarial   Generate malformed, truncated, deeply nested, invalid UTF-8,
                       extreme literal, pathological match, huge record, and mutated
                       corpus inputs. Assert zero crashes, zero hangs, and valid JSON
                       diagnostics from `exp check --json` (and `exp fmt` if available).
  --mode differential  Generate well-typed random `.exp` programs exercising Int64,
                       Float, String interpolation/specs, Bool short-circuit, loops,
                       ADT match with guards & or-patterns, records/lists/maps,
                       Service handlers, dependency-wired `handle ... with`, `Fail<E>`
                       constructor subtraction, `defer` + affine LIFO cleanup, `escape`,
                       one-shot & multi-shot continuations, and `Async.scope`/`Async.all`.
                       Assert byte-for-byte identical stdout & exit behavior across
                       T0 (`exp eval`), Node, and Bun.
  --mode both          Run both adversarial and differential fuzzing.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import random
import re
import shutil
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, field
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_COMPILER = REPO_ROOT / "build" / "exp"
CONFORMANCE_DIR = REPO_ROOT / "tests" / "conformance"
JS_RUNNER = REPO_ROOT / "tools" / "js_runner.mjs"
DEFAULT_REPRO_DIR = Path("/tmp/exp_fuzz_repro")

_DIAG_CODE_RE = re.compile(r"^[EW]\d{4,}$")
_CRASH_STDERR_MARKERS = (
    "AddressSanitizer",
    "UndefinedBehaviorSanitizer",
    "LeakSanitizer",
    "Assertion Failure",
    "Segmentation fault",
    "SIGSEGV",
    "SIGABRT",
    "SIGBUS",
    "runtime error:",
    "Index out of bounds",
    "Bounds check error",
    ".odin(",
)


# ---------------------------------------------------------------------------
# Helpers: crash detection, fmt probing, repro saving, delta minimization
# ---------------------------------------------------------------------------


def detect_crash(returncode: int, stderr: str) -> str | None:
    if returncode < 0:
        return f"killed by signal {-returncode}"
    if returncode in (134, 136, 137, 139):
        return f"fatal exit code {returncode} (signal {returncode - 128})"
    for marker in _CRASH_STDERR_MARKERS:
        if marker in stderr:
            snippet = stderr.strip().splitlines()[0] if stderr.strip() else marker
            return f"crash/sanitizer marker '{marker}' in stderr: {snippet[:180]}"
    return None


def probe_fmt_available(compiler: Path, timeout: float) -> bool:
    try:
        proc = subprocess.run(
            [str(compiler), "--help"],
            capture_output=True,
            text=True,
            timeout=timeout,
        )
        help_text = proc.stdout + "\n" + proc.stderr
        if re.search(r"^\s*fmt\b", help_text, re.MULTILINE):
            return True
    except (OSError, subprocess.SubprocessError):
        return False

    with tempfile.TemporaryDirectory(prefix="exp_fuzz_probe_") as td:
        sample = Path(td) / "probe.exp"
        sample.write_text("export fn main()\n    print(\"ok\")\nend\n", encoding="utf-8")
        try:
            proc = subprocess.run(
                [str(compiler), "fmt", str(sample)],
                capture_output=True,
                text=True,
                timeout=timeout,
            )
            combined = (proc.stdout + "\n" + proc.stderr).lower()
            if "unknown command" in combined or "usage: exp" in combined:
                return False
            return proc.returncode == 0
        except (OSError, subprocess.SubprocessError):
            return False


def load_conformance_corpus() -> list[tuple[str, bytes]]:
    if not CONFORMANCE_DIR.is_dir():
        return []
    corpus: list[tuple[str, bytes]] = []
    for path in sorted(CONFORMANCE_DIR.glob("*.exp")):
        try:
            corpus.append((path.name, path.read_bytes()))
        except OSError:
            continue
    return corpus


def save_reproducer(
    repro_dir: Path,
    prefix: str,
    orig_bytes: bytes,
    min_bytes: bytes,
    metadata: dict,
    repro_cmd_template: str | None = None,
) -> tuple[Path, Path]:
    repro_dir.mkdir(parents=True, exist_ok=True)
    digest = hashlib.sha256(orig_bytes).hexdigest()[:8]
    stem = f"{prefix}_{digest}"
    min_path = repro_dir / f"{stem}_min.exp"
    orig_path = repro_dir / f"{stem}_orig.exp"
    meta_path = repro_dir / f"{stem}_meta.json"
    min_path.write_bytes(min_bytes)
    orig_path.write_bytes(orig_bytes)
    metadata = dict(metadata)
    metadata["min_repro_path"] = str(min_path)
    metadata["orig_repro_path"] = str(orig_path)
    if repro_cmd_template is not None:
        metadata["repro_command"] = repro_cmd_template.format(path=min_path)
    meta_path.write_text(json.dumps(metadata, indent=2) + "\n", encoding="utf-8")
    return min_path, meta_path


# ---------------------------------------------------------------------------
# Adversarial Fuzzer
# ---------------------------------------------------------------------------


def _adv_deep_parens(rng: random.Random, _corpus: list[tuple[str, bytes]]) -> bytes:
    depth = rng.randint(180, 900)
    kind = rng.choice(["parens", "brackets", "braces", "unbalanced"])
    if kind == "parens":
        expr = "(" * depth + "1" + ")" * depth
    elif kind == "brackets":
        expr = "[" * depth + "1" + "]" * depth
    elif kind == "braces":
        expr = "{ a: " * depth + "1" + " }" * depth
    else:
        expr = "(" * depth + "1" + ")" * max(0, depth - rng.randint(1, 20))
    return f"fn main()\n    x = {expr}\n    print(x)\nend\n".encode("utf-8")


def _adv_deep_if(rng: random.Random, _corpus: list[tuple[str, bytes]]) -> bytes:
    depth = rng.randint(120, 450)
    variant = rng.choice(["nested_if", "bare_if_chain", "elif_chain"])
    if variant == "nested_if":
        body = "if true then " * depth + "1" + " else 0 end" * depth
        return f"fn main()\n    x = {body}\n    print(x)\nend\n".encode("utf-8")
    if variant == "bare_if_chain":
        body = "if " * depth + "true then 1 end"
        return f"fn main()\n    {body}\nend\n".encode("utf-8")
    arms = ["if x == 0 then 0"] + [f"else if x == {i} then {i}" for i in range(1, depth)]
    body = "\n    ".join(arms) + "\n    else -1 end"
    return f"fn pick(x: Int) -> Int\n    {body}\nend\n".encode("utf-8")


def _adv_deep_generic_type(rng: random.Random, _corpus: list[tuple[str, bytes]]) -> bytes:
    depth = rng.randint(120, 500)
    style = rng.choice(["list", "option", "map"])
    if style == "list":
        ty = "List<" * depth + "Int" + ">" * depth
    elif style == "option":
        ty = "Option<" * depth + "String" + ">" * depth
    else:
        ty = "Map<String, " * depth + "Int" + ">" * depth
    return f"fn deepType(x: {ty}) -> Int\n    _ = x\n    0\nend\n".encode("utf-8")


def _adv_invalid_utf8(rng: random.Random, _corpus: list[tuple[str, bytes]]) -> bytes:
    bad_chunks = [
        b"\x80",
        b"\xbf",
        b"\xc0\xaf",
        b"\xc1\xbf",
        b"\xe0\x80\xaf",
        b"\xe2\x82",
        b"\xed\xa0\x80",
        b"\xed\xbf\xbf",
        b"\xf0\x9f\x98",
        b"\xf4\x90\x80\x80",
        b"\xfe\xff",
        b"\xff\xff\xff",
        b"\x00",
    ]
    chosen = [rng.choice(bad_chunks) for _ in range(rng.randint(4, 12))]
    parts = [
        b"fn main()\n",
        b'    s = "prefix',
        chosen[0],
        b"mid",
        chosen[1],
        b'"\n',
        b"    -- comment ",
        chosen[2],
        b"\n    ",
        b"".join(chosen[3:]),
        b"\nend\n",
    ]
    return b"".join(parts)


def _adv_extreme_literals(rng: random.Random, _corpus: list[tuple[str, bytes]]) -> bytes:
    int_cases = [
        "9223372036854775808",
        "-9223372036854775809",
        "9999999999999999999999999999999999999999999999",
        "18446744073709551616",
        "0x1_0000_0000_0000_0000",
        "0x",
        "0xGGGG",
        "0b",
        "0b10201",
        "0b" + "1" * 100,
        "0o",
        "0o789",
        "1___2___3",
    ]
    float_cases = [
        "1e999999",
        "1e-999999",
        "1.7976931348623159e308",
        ".5",
        "5.",
        "1.2.3.4",
        "1e+",
        "1e-",
        "0.0e+9999999",
    ]
    lines = ["fn main()"]
    picks = rng.sample(int_cases, k=min(6, len(int_cases))) + rng.sample(
        float_cases, k=min(5, len(float_cases))
    )
    for idx, lit in enumerate(picks):
        lines.append(f"    v{idx} = {lit}")
    lines.append("end\n")
    return "\n".join(lines).encode("utf-8")


def _adv_unclosed_interpolation(rng: random.Random, _corpus: list[tuple[str, bytes]]) -> bytes:
    templates = [
        'fn main()\n    s = "hello {x\nend\n',
        'fn main()\n    s = "nested {1 + {2 + {3"\nend\n',
        'fn main()\n    s = "spec {x:08x\nend\n',
        'fn main()\n    s = "quote {"inner {x"\nend\n',
        'fn main()\n    s = "uni \\u{1F60"\n    t = "bad \\u{}"\n    u = "bad {1:zzzz}"\nend\n',
        "fn main()\n    r = '''unclosed raw string {x} \\n\nend\n",
        'fn main()\n    s = "deep ' + "{1 + " * rng.randint(20, 120) + '"\nend\n',
    ]
    return rng.choice(templates).encode("utf-8")


def _adv_unmatched_interp_delims(rng: random.Random, _corpus: list[tuple[str, bytes]]) -> bytes:
    snippets = [
        '"{ ) }"',
        '"{ ] }"',
        '"{ } }"',
        '"{ ( }"',
        '"{ [ }"',
        '"{ ) ( ] [ }"',
        '"{ end }"',
        '"{ if then }"',
        '"{ match with }"',
        '"a { 1 + ) } b"',
        '"a { (1 + 2] } b"',
        '"a { fn x() ) } b"',
    ]
    chosen = rng.sample(snippets, k=rng.randint(3, 7))
    lines = ["fn main()"]
    for i, s in enumerate(chosen):
        lines.append(f"    s{i} = {s}")
    lines.append("end\n")
    return "\n".join(lines).encode("utf-8")


def _adv_pathological_match(rng: random.Random, _corpus: list[tuple[str, bytes]]) -> bytes:
    variant = rng.choice(["if_if_guard", "huge_or_pat", "deep_ctor_pat", "mismatched_or"])
    if variant == "if_if_guard":
        n = rng.randint(15, 80)
        guard = " ".join(["if x"] * n)
        return (
            f"fn f(x: Int) -> Int\n"
            f"    match x with\n"
            f"        x {guard} then 1\n"
            f"        _ then 0\n"
            f"    end\n"
            f"end\n"
        ).encode("utf-8")
    if variant == "huge_or_pat":
        n = rng.randint(60, 220)
        ors = " | ".join(str(i) for i in range(n))
        return (
            f"fn f(x: Int) -> Int\n"
            f"    match x with\n"
            f"        {ors} then 1\n"
            f"        _ then 0\n"
            f"    end\n"
            f"end\n"
        ).encode("utf-8")
    if variant == "deep_ctor_pat":
        d = rng.randint(80, 320)
        pat = "Some(" * d + "x" + ")" * d
        return (
            f"fn f(v)\n"
            f"    match v with\n"
            f"        {pat} then x\n"
            f"        _ then 0\n"
            f"    end\n"
            f"end\n"
        ).encode("utf-8")
    return (
        "type T\n    A(Int)\n    B(Int, Int)\nend\n"
        "fn f(t: T) -> Int\n"
        "    match t with\n"
        "        A(x) | B(x, y) if x if y then x\n"
        "        _ then 0\n"
        "    end\n"
        "end\n"
    ).encode("utf-8")


def _adv_huge_record(rng: random.Random, _corpus: list[tuple[str, bytes]]) -> bytes:
    n = rng.randint(250, 700)
    variant = rng.choice(["wide_valid", "dup_fields", "kw_and_spread", "malformed_wide"])
    if variant == "wide_valid":
        fields = ", ".join(f"f{i}: {i}" for i in range(n))
        return f"fn main()\n    r = {{ {fields} }}\n    print(r.f0)\nend\n".encode("utf-8")
    if variant == "dup_fields":
        fields = ", ".join(f"f{i % 5}: {i}" for i in range(n))
        return f"fn main()\n    r = {{ {fields} }}\n    print(r.f0)\nend\n".encode("utf-8")
    if variant == "kw_and_spread":
        fields = ", ".join(
            f"{rng.choice(['fn', 'end', 'if', 'match', 'in', 'with', 'do', 'type'])}: {i}"
            for i in range(min(n, 80))
        )
        return f"fn main()\n    r = {{ ...missing, {fields} }}\nend\n".encode("utf-8")
    fields = ", ".join(f"f{i}: " + ("{" if i % 7 == 0 else str(i)) for i in range(min(n, 200)))
    return f"fn main()\n    r = {{ {fields} }}\nend\n".encode("utf-8")


def _adv_truncated_corpus(rng: random.Random, corpus: list[tuple[str, bytes]]) -> bytes:
    if not corpus:
        return b"fn main(\n    x = 1 +"
    _name, data = rng.choice(corpus)
    if not data:
        return b""
    cut = rng.randint(0, max(0, len(data) - 1))
    return data[:cut]


def _adv_mutated_corpus(rng: random.Random, corpus: list[tuple[str, bytes]]) -> bytes:
    if not corpus:
        base = bytearray(b"export fn main()\n    print(\"hi\")\nend\n")
    else:
        _name, raw = rng.choice(corpus)
        base = bytearray(raw)
    if not base:
        return b"\xff\x00"

    splice_tokens = [
        b" end ",
        b" then ",
        b" with ",
        b" handle ",
        b" if ",
        b" match ",
        b" defer ",
        b" use ",
        b" => ",
        b" ( ",
        b" ) ",
        b" { ",
        b" } ",
        b' "{ ) }" ',
        b" ''' ",
        b"\x00",
        b"\xff\xfe",
        b"\xed\xa0\x80",
        b" Fail<T[A | B]> ",
        b" #extern(",
    ]
    n_ops = rng.randint(2, 14)
    for _ in range(n_ops):
        if not base:
            base.extend(rng.choice(splice_tokens))
            continue
        op = rng.choice(["flip", "overwrite", "delete", "insert_tok", "dup_slice"])
        pos = rng.randint(0, len(base) - 1)
        if op == "flip":
            base[pos] ^= 1 << rng.randint(0, 7)
        elif op == "overwrite":
            base[pos] = rng.randint(0, 255)
        elif op == "delete":
            end = min(len(base), pos + rng.randint(1, min(32, len(base))))
            del base[pos:end]
        elif op == "insert_tok":
            tok = rng.choice(splice_tokens)
            base[pos:pos] = tok
        else:
            end = min(len(base), pos + rng.randint(1, min(24, len(base))))
            chunk = bytes(base[pos:end])
            ins = rng.randint(0, len(base))
            base[ins:ins] = chunk
    return bytes(base)


def _adv_token_soup(rng: random.Random, _corpus: list[tuple[str, bytes]]) -> bytes:
    tokens = [
        "fn", "do", "end", "if", "then", "else", "match", "with", "type", "effect",
        "handler", "handle", "use", "for", "in", "while", "loop", "break", "continue",
        "return", "defer", "import", "export", "true", "false", "and", "or", "not",
        "(", ")", "[", "]", "{", "}", "|", "=>", "->", "!", ":", ",", ".", "..", "..=",
        "+", "-", "*", "/", "%", "+%", "-%", "*%", "==", "!=", "<", "<=", ">", ">=",
        "<<", ">>", ">>>", "&", "^", "~", "++", "#tail", "#extern", "foo", "Bar",
        "0", "42", "3.14", '""', '"{x}"', '"{ ) }"', "\n",
    ]
    n = rng.randint(25, 160)
    return (" ".join(rng.choice(tokens) for _ in range(n)) + "\n").encode("utf-8")


def _adv_messy_valid_fmt(rng: random.Random, corpus: list[tuple[str, bytes]]) -> bytes:
    """Produce syntactically valid but unformatted Exp source to stress `exp fmt` idempotence."""
    if corpus and rng.random() < 0.7:
        _name, raw = rng.choice(corpus)
        text = raw.decode("utf-8", errors="replace")
        # Introduce messy indentation and blank lines while keeping syntax valid.
        lines = text.splitlines()
        out_lines: list[str] = []
        for ln in lines:
            stripped = ln.strip()
            if not stripped:
                continue
            indent = " " * rng.choice([0, 1, 2, 7])
            out_lines.append(indent + stripped)
            if rng.random() < 0.25:
                out_lines.append("")
                out_lines.append("")
        return ("\n".join(out_lines) + "\n").encode("utf-8")

    a = rng.randint(1, 50)
    b = rng.randint(1, 50)
    return (
        f"export type Box\nBox(x:Int,y:Int)\nend\n\n\n"
        f"export fn calc(u:Int,v:Int)->Int\n"
        f"  b=Box(u+{a},v*{b})\n"
        f"  if b.x>b.y then b.x-b.y else b.y+b.x end\n"
        f"end\n"
    ).encode("utf-8")


ADVERSARIAL_GENERATORS = [
    ("deep_parens", _adv_deep_parens),
    ("deep_if", _adv_deep_if),
    ("deep_generic_type", _adv_deep_generic_type),
    ("invalid_utf8", _adv_invalid_utf8),
    ("extreme_literals", _adv_extreme_literals),
    ("unclosed_interpolation", _adv_unclosed_interpolation),
    ("unmatched_interp_delims", _adv_unmatched_interp_delims),
    ("pathological_match", _adv_pathological_match),
    ("huge_record", _adv_huge_record),
    ("truncated_corpus", _adv_truncated_corpus),
    ("mutated_corpus", _adv_mutated_corpus),
    ("token_soup", _adv_token_soup),
    ("messy_valid_fmt", _adv_messy_valid_fmt),
]


@dataclass
class AdversarialFailure:
    case_idx: int
    category: str
    kind: str
    detail: str
    command: list[str]
    returncode: int | None = None
    stdout: str = ""
    stderr: str = ""


def eval_adversarial_payload(
    compiler: Path,
    payload: bytes,
    timeout: float,
    fmt_available: bool,
    work_dir: Path,
    case_idx: int,
    category: str,
) -> AdversarialFailure | None:
    target = work_dir / f"adv_{case_idx:04d}_{category}.exp"
    target.write_bytes(payload)

    cmd = [str(compiler), "check", "--json", str(target)]
    try:
        proc = subprocess.run(cmd, capture_output=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        return AdversarialFailure(
            case_idx=case_idx,
            category=category,
            kind="hang",
            detail=f"check --json timed out after {timeout:.1f}s",
            command=cmd,
        )

    stdout_str = proc.stdout.decode("utf-8", errors="replace")
    stderr_str = proc.stderr.decode("utf-8", errors="replace")

    crash = detect_crash(proc.returncode, stderr_str)
    if crash is not None:
        return AdversarialFailure(
            case_idx=case_idx,
            category=category,
            kind="crash",
            detail=crash,
            command=cmd,
            returncode=proc.returncode,
            stdout=stdout_str[:400],
            stderr=stderr_str[:400],
        )

    try:
        diags = json.loads(stdout_str)
    except json.JSONDecodeError as exc:
        return AdversarialFailure(
            case_idx=case_idx,
            category=category,
            kind="invalid_json",
            detail=f"check --json produced invalid JSON: {exc}",
            command=cmd,
            returncode=proc.returncode,
            stdout=stdout_str[:400],
            stderr=stderr_str[:400],
        )

    if not isinstance(diags, list):
        return AdversarialFailure(
            case_idx=case_idx,
            category=category,
            kind="invalid_json_schema",
            detail=f"expected JSON array, got {type(diags).__name__}",
            command=cmd,
            returncode=proc.returncode,
            stdout=stdout_str[:400],
            stderr=stderr_str[:400],
        )

    for idx, diag in enumerate(diags):
        if not isinstance(diag, dict):
            return AdversarialFailure(
                case_idx=case_idx,
                category=category,
                kind="invalid_json_schema",
                detail=f"diagnostic[{idx}] is not an object",
                command=cmd,
                returncode=proc.returncode,
                stdout=stdout_str[:400],
            )
        code = diag.get("code")
        severity = diag.get("severity")
        message = diag.get("message")
        if not isinstance(code, str) or not _DIAG_CODE_RE.match(code):
            return AdversarialFailure(
                case_idx=case_idx,
                category=category,
                kind="invalid_diag_code",
                detail=f"diagnostic[{idx}] has invalid code {code!r}",
                command=cmd,
                returncode=proc.returncode,
                stdout=stdout_str[:400],
            )
        if not isinstance(severity, str) or not isinstance(message, str) or not message:
            return AdversarialFailure(
                case_idx=case_idx,
                category=category,
                kind="invalid_json_schema",
                detail=f"diagnostic[{idx}] missing severity/message",
                command=cmd,
                returncode=proc.returncode,
                stdout=stdout_str[:400],
            )

    if proc.returncode != 0 and len(diags) == 0:
        return AdversarialFailure(
            case_idx=case_idx,
            category=category,
            kind="missing_diagnostic",
            detail=f"check --json exited {proc.returncode} with empty diagnostic array []",
            command=cmd,
            returncode=proc.returncode,
            stdout=stdout_str[:400],
            stderr=stderr_str[:400],
        )

    if fmt_available:
        fmt_target = work_dir / f"adv_fmt_{case_idx:04d}_{category}.exp"
        fmt_target.write_bytes(payload)
        fmt_cmd = [str(compiler), "fmt", str(fmt_target)]
        try:
            fproc = subprocess.run(fmt_cmd, capture_output=True, timeout=timeout)
        except subprocess.TimeoutExpired:
            return AdversarialFailure(
                case_idx=case_idx,
                category=category,
                kind="fmt_hang",
                detail=f"exp fmt timed out after {timeout:.1f}s",
                command=fmt_cmd,
            )
        ferr = fproc.stderr.decode("utf-8", errors="replace")
        fout = fproc.stdout.decode("utf-8", errors="replace")
        fcrash = detect_crash(fproc.returncode, ferr)
        if fcrash is not None:
            return AdversarialFailure(
                case_idx=case_idx,
                category=category,
                kind="fmt_crash",
                detail=fcrash,
                command=fmt_cmd,
                returncode=fproc.returncode,
                stdout=fout[:400],
                stderr=ferr[:400],
            )

        has_syntax_err = any(
            isinstance(d, dict) and isinstance(d.get("code"), str) and d["code"] < "E0030"
            for d in diags
        )

        if fproc.returncode == 0:
            # Valid input formatted: assert strict idempotence `fmt(fmt(x)) == fmt(x)`
            # and `fmt --check` acceptance on the formatted output.
            idem_target = work_dir / f"adv_fmt_idem_{case_idx:04d}_{category}.exp"
            idem_target.write_bytes(fproc.stdout)
            idem_cmd = [str(compiler), "fmt", str(idem_target)]
            try:
                fproc2 = subprocess.run(idem_cmd, capture_output=True, timeout=timeout)
            except subprocess.TimeoutExpired:
                return AdversarialFailure(
                    case_idx=case_idx,
                    category=category,
                    kind="fmt_hang",
                    detail=f"exp fmt (2nd pass) timed out after {timeout:.1f}s",
                    command=idem_cmd,
                )
            ferr2 = fproc2.stderr.decode("utf-8", errors="replace")
            fout2 = fproc2.stdout.decode("utf-8", errors="replace")
            fcrash2 = detect_crash(fproc2.returncode, ferr2)
            if fcrash2 is not None:
                return AdversarialFailure(
                    case_idx=case_idx,
                    category=category,
                    kind="fmt_crash",
                    detail=f"2nd pass: {fcrash2}",
                    command=idem_cmd,
                    returncode=fproc2.returncode,
                    stdout=fout2[:400],
                    stderr=ferr2[:400],
                )
            if fproc2.returncode != 0 or fproc2.stdout != fproc.stdout:
                return AdversarialFailure(
                    case_idx=case_idx,
                    category=category,
                    kind="fmt_not_idempotent",
                    detail=f"exp fmt is not idempotent (rc2={fproc2.returncode}, len1={len(fproc.stdout)}, len2={len(fproc2.stdout)})",
                    command=idem_cmd,
                    returncode=fproc2.returncode,
                    stdout=fout2[:400],
                    stderr=ferr2[:400],
                )
            chk_cmd = [str(compiler), "fmt", "--check", str(idem_target)]
            try:
                cproc = subprocess.run(chk_cmd, capture_output=True, timeout=timeout)
            except subprocess.TimeoutExpired:
                return AdversarialFailure(
                    case_idx=case_idx,
                    category=category,
                    kind="fmt_hang",
                    detail=f"exp fmt --check timed out after {timeout:.1f}s",
                    command=chk_cmd,
                )
            cerr = cproc.stderr.decode("utf-8", errors="replace")
            ccrash = detect_crash(cproc.returncode, cerr)
            if ccrash is not None:
                return AdversarialFailure(
                    case_idx=case_idx,
                    category=category,
                    kind="fmt_crash",
                    detail=f"fmt --check: {ccrash}",
                    command=chk_cmd,
                    returncode=cproc.returncode,
                    stderr=cerr[:400],
                )
            if cproc.returncode != 0:
                return AdversarialFailure(
                    case_idx=case_idx,
                    category=category,
                    kind="fmt_check_failed",
                    detail=f"exp fmt --check rejected already-formatted output (rc={cproc.returncode})",
                    command=chk_cmd,
                    returncode=cproc.returncode,
                    stderr=cerr[:400],
                )
        elif has_syntax_err:
            # Verify `exp fmt --write` never crashes and never rewrites invalid syntax in place.
            write_cmd = [str(compiler), "fmt", "--write", str(fmt_target)]
            try:
                wproc = subprocess.run(write_cmd, capture_output=True, timeout=timeout)
            except subprocess.TimeoutExpired:
                return AdversarialFailure(
                    case_idx=case_idx,
                    category=category,
                    kind="fmt_hang",
                    detail=f"exp fmt --write timed out after {timeout:.1f}s",
                    command=write_cmd,
                )
            werr = wproc.stderr.decode("utf-8", errors="replace")
            wcrash = detect_crash(wproc.returncode, werr)
            if wcrash is not None:
                return AdversarialFailure(
                    case_idx=case_idx,
                    category=category,
                    kind="fmt_crash",
                    detail=f"fmt --write: {wcrash}",
                    command=write_cmd,
                    returncode=wproc.returncode,
                    stderr=werr[:400],
                )
            if fmt_target.read_bytes() != payload:
                return AdversarialFailure(
                    case_idx=case_idx,
                    category=category,
                    kind="fmt_rewrote_invalid",
                    detail="exp fmt --write rewrote syntactically invalid input",
                    command=write_cmd,
                    returncode=wproc.returncode,
                    stderr=werr[:400],
                )

    return None


def minimize_adversarial(
    compiler: Path,
    payload: bytes,
    orig_fail: AdversarialFailure,
    timeout: float,
    fmt_available: bool,
    max_seconds: float = 12.0,
) -> bytes:
    deadline = time.monotonic() + max_seconds
    best = payload

    with tempfile.TemporaryDirectory(prefix="exp_fuzz_min_adv_") as td:
        work_dir = Path(td)

        def reproduces(candidate: bytes) -> bool:
            if time.monotonic() > deadline:
                return False
            res = eval_adversarial_payload(
                compiler,
                candidate,
                timeout=min(timeout, 3.0),
                fmt_available=fmt_available,
                work_dir=work_dir,
                case_idx=orig_fail.case_idx,
                category="min",
            )
            return res is not None and res.kind == orig_fail.kind

        # Line-level ddmin first
        lines = best.splitlines(keepends=True)
        if len(lines) > 1:
            n = 2
            while len(lines) >= 2 and time.monotonic() < deadline:
                chunk_size = max(1, len(lines) // n)
                reduced = False
                for i in range(0, len(lines), chunk_size):
                    cand_lines = lines[:i] + lines[i + chunk_size :]
                    if cand_lines and reproduces(b"".join(cand_lines)):
                        lines = cand_lines
                        n = max(2, n - 1)
                        reduced = True
                        break
                if not reduced:
                    if n >= len(lines):
                        break
                    n = min(len(lines), n * 2)
            best = b"".join(lines)

        # Byte-level ddmin
        n = 2
        while len(best) >= 2 and time.monotonic() < deadline:
            chunk_size = max(1, len(best) // n)
            reduced = False
            for i in range(0, len(best), chunk_size):
                cand = best[:i] + best[i + chunk_size :]
                if cand and reproduces(cand):
                    best = cand
                    n = max(2, n - 1)
                    reduced = True
                    break
            if not reduced:
                if n >= len(best):
                    break
                n = min(len(best), n * 2)

    return best


def run_adversarial_fuzz(
    compiler: Path,
    seed: int,
    cases: int,
    timeout: float,
    repro_dir: Path,
    jobs: int,
) -> tuple[bool, float, dict[str, int]]:
    t0 = time.perf_counter()
    corpus = load_conformance_corpus()
    fmt_available = probe_fmt_available(compiler, timeout)
    cat_counts: dict[str, int] = {}

    generated: list[tuple[int, str, bytes]] = []
    for i in range(cases):
        case_rng = random.Random(seed * 1_000_003 + i * 97 + 17)
        if i < len(ADVERSARIAL_GENERATORS):
            cat, gen_fn = ADVERSARIAL_GENERATORS[i]
        else:
            cat, gen_fn = case_rng.choice(ADVERSARIAL_GENERATORS)
        payload = gen_fn(case_rng, corpus)
        cat_counts[cat] = cat_counts.get(cat, 0) + 1
        generated.append((i, cat, payload))

    with tempfile.TemporaryDirectory(prefix="exp_fuzz_adv_") as td:
        work_dir = Path(td)

        def run_one(item: tuple[int, str, bytes]) -> tuple[int, str, bytes, AdversarialFailure | None]:
            idx, cat, payload = item
            fail = eval_adversarial_payload(
                compiler,
                payload,
                timeout=timeout,
                fmt_available=fmt_available,
                work_dir=work_dir,
                case_idx=idx,
                category=cat,
            )
            return idx, cat, payload, fail

        failures: list[tuple[int, str, bytes, AdversarialFailure]] = []
        with ThreadPoolExecutor(max_workers=max(1, min(jobs, cases))) as pool:
            for idx, cat, payload, fail in pool.map(run_one, generated):
                if fail is not None:
                    failures.append((idx, cat, payload, fail))

    elapsed = time.perf_counter() - t0
    if not failures:
        fmt_note = "check+fmt" if fmt_available else "check"
        print(
            f"[adversarial] PASS {cases}/{cases} cases ({fmt_note}, seed={seed}, {elapsed:.2f}s) "
            f"categories={len(cat_counts)}"
        )
        return True, elapsed, cat_counts

    failures.sort(key=lambda x: x[0])
    idx, cat, orig_payload, fail = failures[0]
    min_payload = minimize_adversarial(compiler, orig_payload, fail, timeout, fmt_available)
    min_path, meta_path = save_reproducer(
        repro_dir=repro_dir,
        prefix=f"adv_seed{seed}_case{idx}_{cat}",
        orig_bytes=orig_payload,
        min_bytes=min_payload,
        metadata={
            "mode": "adversarial",
            "seed": seed,
            "case_idx": idx,
            "category": cat,
            "failure_kind": fail.kind,
            "detail": fail.detail,
            "returncode": fail.returncode,
            "stdout": fail.stdout,
            "stderr": fail.stderr,
            "orig_bytes_len": len(orig_payload),
            "min_bytes_len": len(min_payload),
        },
        repro_cmd_template=f"{compiler} check --json {{path}}",
    )
    print(
        f"[adversarial] FAIL ({len(failures)}/{cases} failed, seed={seed}, case={idx}, cat={cat})\n"
        f"  reason:     {fail.kind}: {fail.detail}\n"
        f"  reproducer: {min_path} ({len(orig_payload)}B -> {len(min_payload)}B)\n"
        f"  metadata:   {meta_path}\n"
        f"  command:    {compiler} check --json {min_path}",
        file=sys.stderr,
    )
    return False, elapsed, cat_counts


# ---------------------------------------------------------------------------
# Type-Directed Differential Fuzzer
# ---------------------------------------------------------------------------


@dataclass
class TypedExpr:
    code: str
    ty: str
    max_abs: int = 0


class DiffProgramGenerator:
    """Deterministic type-directed generator producing valid, rich `.exp` programs."""

    def __init__(self, rng: random.Random, case_id: int) -> None:
        self.rng = rng
        self.case_id = case_id
        self._id_counter = 0
        self.decls: list[str] = []
        self.main_lines: list[str] = []

    def fresh(self, prefix: str) -> str:
        self._id_counter += 1
        return f"{prefix}{self._id_counter}"

    def _safe_int_expr(self, depth: int, env_ints: list[tuple[str, int]]) -> TypedExpr:
        if depth <= 0 or (self.rng.random() < 0.3 and depth < 2):
            if env_ints and self.rng.random() < 0.55:
                name, bound = self.rng.choice(env_ints)
                return TypedExpr(name, "Int", bound)
            val = self.rng.randint(-120, 120)
            return TypedExpr(f"({val})" if val < 0 else str(val), "Int", abs(val))

        op = self.rng.choice(["+", "-", "*", "/", "%", "neg", "bit", "if"])
        if op == "neg":
            sub = self._safe_int_expr(depth - 1, env_ints)
            return TypedExpr(f"(-({sub.code}))", "Int", sub.max_abs)
        if op == "if":
            cond = self._bool_expr(max(0, depth - 2), env_ints)
            t_br = self._safe_int_expr(depth - 1, env_ints)
            f_br = self._safe_int_expr(depth - 1, env_ints)
            return TypedExpr(
                f"(if {cond} then {t_br.code} else {f_br.code} end)",
                "Int",
                max(t_br.max_abs, f_br.max_abs),
            )
        if op == "bit":
            a = self._safe_int_expr(depth - 1, env_ints)
            b = self._safe_int_expr(depth - 1, env_ints)
            bop = self.rng.choice(["|", "^", "&", "<<", ">>", ">>>", "~"])
            if bop == "~":
                return TypedExpr(f"((~({a.code})) & 65535)", "Int", 65535)
            if bop in ("<<", ">>", ">>>"):
                sh = self.rng.randint(0, 6)
                if bop == "<<":
                    return TypedExpr(f"((({a.code}) & 1023) << {sh})", "Int", 1023 << sh)
                return TypedExpr(f"((({a.code}) & 65535) {bop} {sh})", "Int", 65535)
            return TypedExpr(f"((({a.code}) & 4095) {bop} (({b.code}) & 4095))", "Int", 4095)

        a = self._safe_int_expr(depth - 1, env_ints)
        b = self._safe_int_expr(depth - 1, env_ints)
        if op in ("/", "%"):
            sign = "-" if self.rng.random() < 0.35 else ""
            denom = f"({sign}((({b.code}) & 15) + 2))"
            bound = a.max_abs if op == "/" else 17
            return TypedExpr(f"(({a.code}) {op} {denom})", "Int", bound)
        if op == "*":
            if a.max_abs * b.max_abs <= 10_000_000_000:
                return TypedExpr(f"(({a.code}) * ({b.code}))", "Int", a.max_abs * b.max_abs)
            return TypedExpr(f"((({a.code}) & 255) * (({b.code}) & 255))", "Int", 255 * 255)
        if a.max_abs + b.max_abs <= 1_000_000_000_000:
            return TypedExpr(f"(({a.code}) {op} ({b.code}))", "Int", a.max_abs + b.max_abs)
        return TypedExpr(f"((({a.code}) & 65535) {op} (({b.code}) & 65535))", "Int", 131070)

    def _bool_expr(self, depth: int, env_ints: list[tuple[str, int]]) -> str:
        if depth <= 0:
            a = self._safe_int_expr(1, env_ints)
            b = self._safe_int_expr(1, env_ints)
            cmp_op = self.rng.choice(["==", "!=", "<", "<=", ">", ">="])
            return f"(({a.code}) {cmp_op} ({b.code}))"
        choice = self.rng.choice(["and", "or", "not", "cmp"])
        if choice == "not":
            return f"(not ({self._bool_expr(depth - 1, env_ints)}))"
        if choice in ("and", "or"):
            lhs = self._bool_expr(depth - 1, env_ints)
            rhs = self._bool_expr(depth - 1, env_ints)
            return f"(({lhs}) {choice} ({rhs}))"
        a = self._safe_int_expr(depth, env_ints)
        b = self._safe_int_expr(depth, env_ints)
        cmp_op = self.rng.choice(["==", "!=", "<", "<=", ">", ">="])
        return f"(({a.code}) {cmp_op} ({b.code}))"

    _FLOAT_MIDPOINTS = (
        "-12.345",
        "-3.5",
        "-2.5",
        "-1.5",
        "-1.005",
        "-0.625",
        "-0.5",
        "-0.125",
        "-0.005",
        "0.005",
        "0.015",
        "0.025",
        "0.035",
        "0.0625",
        "0.125",
        "0.375",
        "0.5",
        "0.625",
        "0.875",
        "1.005",
        "1.235",
        "1.255",
        "1.5",
        "2.345",
        "2.5",
        "3.145",
        "3.5",
        "4.5",
        "12.345",
    )

    def _float_expr(self, depth: int, allow_div: bool = True) -> str:
        literals = [
            "-6.5", "-3.0", "-2.5", "-1.5", "-0.625", "-0.5", "-0.125",
            "0.005", "0.125", "0.375", "0.5", "0.625", "1.005", "1.255",
            "1.5", "2.0", "2.5", "3.5", "4.5", "8.0",
        ]
        if depth <= 0:
            return self.rng.choice(literals)
        ops = ["+", "-", "*", "/"] if allow_div else ["+", "-", "*"]
        op = self.rng.choice(ops)
        lhs = self._float_expr(depth - 1, allow_div=False)
        if op == "/":
            rhs = self.rng.choice(["2.0", "4.0", "8.0", "10.0", "3.0", "7.0", "-3.0", "-8.0"])
            return f"(({lhs}) / ({rhs}))"
        rhs = self._float_expr(depth - 1, allow_div=False)
        return f"(({lhs}) {op} ({rhs}))"

    # -- Section 1: 64-bit Int, Float, String interpolation & format specs, Bool short-circuit
    def add_primitives_section(self) -> None:
        fn_name = self.fresh("primWork")
        p1, p2 = self.rng.randint(-80, 80), self.rng.randint(-80, 80)
        env = [("a", 100), ("b", 100)]
        e1 = self._safe_int_expr(3, env)
        e2 = self._safe_int_expr(3, env)

        # > 2^53 safe transitions and 64-bit wrapping arithmetic + shifts
        d1 = self.rng.randint(1, 50)
        d2 = self.rng.randint(1, 50)
        big_base = self.rng.choice(["9007199254740991", "9007199254740992", "-9007199254740991"])
        w_a = self.rng.choice(
            ["9223372036854775807", "-9223372036854775808", "0x7fff_ffff_ffff_ffff", "0x1234_5678_9abc_def0"]
        )
        w_b = self.rng.choice(["1", "-1", "7", "0x00ff_00ff_00ff_00ff", "3037000499"])
        w_op1 = self.rng.choice(["+%", "-%", "*%"])
        w_op2 = self.rng.choice(["+%", "-%", "*%"])
        sh_l = self.rng.randint(1, 61)
        sh_r = self.rng.randint(1, 62)

        flt1 = self._float_expr(1, allow_div=True)
        flt2 = self._float_expr(2, allow_div=True)
        f_mid = self.rng.choice(self._FLOAT_MIDPOINTS)
        f_mid_num = self.rng.choice(["1.0", "3.0", "5.0", "7.0", "-3.0", "-5.0", "11.0", "13.0"])
        f_mid_den = self.rng.choice(["2.0", "4.0", "8.0", "16.0"])
        hex_val = self.rng.randint(1, 65535)
        word = self.rng.choice(["exp", "fuzz", "ok", "hi", "core"])

        b_init1 = self.rng.choice(["true", "false"])
        b_init2 = self.rng.choice(["true", "false"])
        b_expr = self._bool_expr(2, env)

        self.decls.append(
            f"""fn {fn_name}_bump(counter: Ref<Int>, step: Int, out: Bool) -> Bool
    counter.set(counter.get() + step)
    out
end

fn {fn_name}(a: Int, b: Int) -> String
    i1 = {e1.code}
    i2 = {e2.code}
    big = ({big_base} + {d1}) - {d2}
    wrap1 = ({w_a} {w_op1} {w_b}) {w_op2} (a +% {d1})
    bits = ((1 << {sh_l}) ^ ((-1) >>> {sh_r})) | ((~b) & 255)
    f1 = {flt1}
    f2 = {flt2}
    fm = {f_mid}
    fm2 = ({f_mid_num}) / ({f_mid_den})
    hits = Ref.new(0)
    sc1 = ({b_init1}) and {fn_name}_bump(hits, 10, true)
    sc2 = ({b_init2}) or {fn_name}_bump(hits, 100, false)
    sc3 = (not ({b_expr})) or {fn_name}_bump(hits, 1, true)
    tag = "{word}"
    hv = {hex_val}
    "prim:{{i1}}|{{i2}}|{{big}}|{{wrap1}}|{{bits}}|{{f1:.2}}|{{f2:.4}}|{{fm:.0}},{{fm:.1}},{{fm:.2}},{{fm:.3}},{{fm:.2e}},{{fm2:.2}}|{{sc1}},{{sc2}},{{sc3}}:{{hits.get()}}|{{hv:08x}}|{{tag:>6}}|{{tag:?}}|{{}}"
end"""
        )
        self.main_lines.append(f"    print({fn_name}({p1}, {p2}))")

    # -- Section 2: Nested if/else, for/while/break/continue, early return
    def add_loops_section(self) -> None:
        fn_name = self.fresh("loopWork")
        limit = self.rng.randint(6, 16)
        skip_mod = self.rng.randint(2, 5)
        break_at = self.rng.randint(4, limit)
        w_lim = self.rng.randint(5, 14)
        early_at = self.rng.randint(15, 40)

        self.decls.append(
            f"""fn {fn_name}_early(n: Int) -> Int
    acc = 0
    for k in 0..=n do
        if k % {skip_mod} == 0 then
            continue
        end
        acc = acc + k
        if acc >= {early_at} then
            return acc
        end
    end
    acc
end

fn {fn_name}() -> String
    sum1 = 0
    for i in 0..{limit} do
        if i % {skip_mod} == 0 then
            continue
        end
        if i >= {break_at} then
            break
        end
        delta = if i % 2 == 0 then
            i * 3
        else if i % 3 == 0 then
            i * 2 + 1
        else
            i - 1
        end
        sum1 = sum1 + delta
    end

    j = 0
    sum2 = 0
    while j < {w_lim} do
        j = j + 1
        if j == 2 then
            continue
        end
        if j > {w_lim - 2} then
            break
        end
        sum2 = sum2 + j * j
    end

    e1 = {fn_name}_early({limit})
    e2 = {fn_name}_early(3)
    "loop:{{sum1}}|{{sum2}}|{{e1}}|{{e2}}"
end"""
        )
        self.main_lines.append(f"    print({fn_name}())")

    # -- Section 3: Generated 3-5 constructor ADT + match with guards & or-patterns
    def add_adt_match_section(self) -> None:
        ty_name = self.fresh("Node")
        fn_name = self.fresh("evalNode")
        n_ctors = self.rng.randint(3, 5)
        # Always include 2 Int-carrying ctors for or-pattern, 1 2-arg Int ctor for guard,
        # plus optional nullary and (Int, String) ctors.
        c0 = f"{ty_name}A"
        c1 = f"{ty_name}B"
        c2 = f"{ty_name}Pair"
        c3 = f"{ty_name}Empty"
        c4 = f"{ty_name}Tag"

        ctor_defs = [f"    {c0}(Int)", f"    {c1}(Int)", f"    {c2}(Int, Int)"]
        samples = [
            f"{c0}({self.rng.randint(-20, 40)})",
            f"{c1}({self.rng.randint(-20, 40)})",
            f"{c2}({self.rng.randint(1, 20)}, {self.rng.randint(1, 20)})",
            f"{c2}({self.rng.randint(1, 20)}, {self.rng.randint(1, 20)})",
        ]
        arms = [
            f"        {c0}(v) | {c1}(v) if v > 10 then \"hi:{{v * 2}}\"",
            f"        {c0}(v) | {c1}(v) then \"lo:{{v + 1}}\"",
            f"        {c2}(x, y) if x > y then \"gt:{{x - y}}\"",
            f"        {c2}(x, y) if x == y then \"eq:{{x}}\"",
            f"        {c2}(x, y) then \"lt:{{y - x}}\"",
        ]
        if n_ctors >= 4:
            ctor_defs.append(f"    {c3}")
            samples.append(c3)
            arms.append(f"        {c3} then \"empty\"")
        if n_ctors >= 5:
            ctor_defs.append(f"    {c4}(String, Int)")
            samples.append(f'{c4}("k{self.case_id}", {self.rng.randint(1, 9)})')
            arms.append(f"        {c4}(s, n) then \"tag:{{s}}={{n}}\"")

        self.rng.shuffle(samples)
        ctor_block = "\n".join(ctor_defs)
        arms_block = "\n".join(arms)
        list_lit = ", ".join(samples)

        self.decls.append(
            f"""type {ty_name}
{ctor_block}
end

fn {fn_name}_one(item: {ty_name}) -> String
    match item with
{arms_block}
    end
end

fn {fn_name}() -> String
    items = [{list_lit}]
    out = items.map(x => {fn_name}_one(x)).join(",")
    "adt:{{out}}"
end"""
        )
        self.main_lines.append(f"    print({fn_name}())")

    # -- Section 4: Records with spreads & in-place/aliased updates, Lists, Maps
    def add_collections_section(self) -> None:
        fn_name = self.fresh("collWork")
        v_a = self.rng.randint(1, 50)
        v_b = self.rng.randint(1, 50)
        v_c = self.rng.randint(1, 50)
        v_new = self.rng.randint(60, 120)
        v_sp = self.rng.randint(121, 199)
        xs = [self.rng.randint(-15, 30) for _ in range(5)]
        idx_mut = self.rng.randint(0, 4)
        val_mut = self.rng.randint(100, 150)

        self.decls.append(
            f"""fn {fn_name}() -> String
    r = {{ z: {v_a}, a: {v_b}, m: "init" }}
    rSpread = {{ ...r, z: {v_sp} }}
    rAlias = r
    r.z = {v_new}
    r.a = r.a + {v_c}
    uRec = {{ k: 1, v: 2 }}
    uRec.k = uRec.k + 10

    xs = [{", ".join(str(x) for x in xs)}]
    xsAlias = xs
    xs[{idx_mut}] = {val_mut}
    mapped = xs.map(x => x + 1).filter(x => x > 0)
    folded = mapped.fold(0, (acc, x) => acc + x)

    m0 = ["c": {v_c}, "a": {v_a}, "b": {v_b}]
    m1 = m0.set("d", {v_new}).delete("b")
    pairs = []
    for (k, v) in m1 do
        pairs = pairs ++ ["{{k}}={{v}}"]
    end
    gotA = match m1.get("a") with
        Some(n) then n
        None then -1
    end
    gotB = match m1.get("b") with
        Some(n) then n
        None then -1
    end
    pj = pairs.join(",")
    "coll:{{r.z}},{{r.a}},{{rSpread.z}},{{rAlias.z}},{{uRec.k}}|{{xs[{idx_mut}]}},{{xsAlias[{idx_mut}]}},{{folded}}|{{m0.len()}},{{gotA}},{{gotB}}:{{pj}}"
end"""
        )
        self.main_lines.append(f"    print({fn_name}())")

    # -- Section 5: Algebraic effects: Service handlers & dependency-wired handle ... with
    def add_service_di_section(self) -> None:
        tag = self.fresh("Svc")
        eff_store = f"{tag}Store"
        eff_log = f"{tag}Log"
        eff_app = f"{tag}App"
        h_store = f"{tag}MemStore"
        h_log = f"{tag}RecLog"
        h_app = f"{tag}LiveApp"
        fn_name = self.fresh("runDi")
        k1 = self.rng.randint(1, 20)
        k2 = self.rng.randint(21, 40)
        mult = self.rng.randint(2, 5)

        handlers = [h_app, h_store, f"{h_log}(entries)"]
        self.rng.shuffle(handlers)
        handler_list = ", ".join(handlers)
        use_order = list(handlers)
        self.rng.shuffle(use_order)
        use_list = ", ".join(use_order)

        self.decls.append(
            f"""effect {eff_store}
    load(k: Int) -> Int
    save(k: Int, v: Int) -> Unit
end

effect {eff_log}
    note(msg: String) -> Unit
end

effect {eff_app}
    compute(k: Int) -> Int
end

handler {h_store}: {eff_store}
    tbl = Ref.new([:])
    fn load(k)
        match tbl.get().get("k{{k}}") with
            Some(v) then v
            None then k * {mult}
        end
    end
    fn save(k, v)
        tbl.set(tbl.get().set("k{{k}}", v))
    end
end

handler {h_log}(out: Ref<List<String>>): {eff_log}
    fn note(msg)
        out.set(out.get() ++ [msg])
    end
end

handler {h_app}: {eff_app}
    fn compute(k)
        cur = {eff_store}.load(k)
        nxt = cur + 7
        {eff_store}.save(k, nxt)
        {eff_log}.note("c:{{k}}->{{nxt}}")
        nxt
    end
end

fn {fn_name}_use(entries: Ref<List<String>>) -> Int
    use handle {use_list}
    a = {eff_app}.compute({k1})
    b = {eff_app}.compute({k1})
    a + b
end

fn {fn_name}() -> String
    entries = Ref.new([])
    res1 = handle
        x = {eff_app}.compute({k1})
        y = {eff_app}.compute({k2})
        z = {eff_app}.compute({k1})
        x + y + z
    with
        {handler_list}
    end
    e2 = Ref.new([])
    res2 = {fn_name}_use(e2)
    direct = {h_store}
    direct.save(5, 99)
    dv = direct.load(5)
    j1 = entries.get().join(",")
    j2 = e2.get().join(",")
    "di:{{res1}}|{{res2}}|{{dv}}|{{j1}}|{{j2}}"
end"""
        )
        self.main_lines.append(f"    print({fn_name}())")

    # -- Section 6: Fail<E> constructor raises & constructor-level subtraction
    def add_fail_subtraction_section(self) -> None:
        err_ty = self.fresh("Fault")
        e0 = f"{err_ty}Bad"
        e1 = f"{err_ty}Miss"
        e2 = f"{err_ty}Denied"
        fn_name = self.fresh("failWork")
        codes = [0, 1, 2, 3, 4]
        self.rng.shuffle(codes)
        bonus = self.rng.randint(10, 50)

        self.decls.append(
            f"""type {err_ty}
    {e0}(Int)
    {e1}(Int)
    {e2}(String)
end

fn {fn_name}_step(c: Int) -> String ! {{Fail<{err_ty}[{e0} | {e1} | {e2}]>}}
    if c == 1 then fail({e0}(c + {bonus})) end
    if c == 2 then fail({e1}(c * 3)) end
    if c == 3 then fail({e2}("no")) end
    "ok:{{c}}"
end

fn {fn_name}_strip(c: Int) -> String ! {{Fail<{err_ty}[{e2}]>}}
    handle {fn_name}_step(c) with
        fn Fail.raise({e0}(n) | {e1}(n)) "sub:{{n}}" end
    end
end

fn {fn_name}_all(c: Int) -> String
    handle {fn_name}_strip(c) with
        fn Fail.raise({e2}(why)) "den:{{why}}" end
    end
end

fn {fn_name}() -> String
    outs = [{", ".join(f"{fn_name}_all({c})" for c in codes)}]
    j = outs.join("|")
    "fail:{{j}}"
end"""
        )
        self.main_lines.append(f"    print({fn_name}())")

    # -- Section 7: defer LIFO cleanup + affine resource + escape
    def add_defer_escape_section(self) -> None:
        res_ty = self.fresh("Lease")
        err_ty = self.fresh("AbortErr")
        err_ctor = f"{err_ty}Boom"
        fn_name = self.fresh("cleanWork")
        target_prod = self.rng.choice([6, 8, 9, 12, 15, 20])
        break_i = self.rng.randint(1, 3)

        self.decls.append(
            f"""type {res_ty}
    {res_ty}(tag: String, log: Ref<List<String>>)
end

fn {res_ty}.close(r: {res_ty})
    r.log.set(r.log.get() ++ ["close:{{r.tag}}"])
end

type {err_ty}
    {err_ctor}
end

fn {fn_name}_log(log: Ref<List<String>>, s: String)
    log.set(log.get() ++ [s])
end

fn {fn_name}_ret(log: Ref<List<String>>, early: Bool) -> Int
    defer {fn_name}_log(log, "d1")
    r1 = {res_ty}("r1", log)
    _ = r1.tag
    if early then
        defer {fn_name}_log(log, "d2")
        return 7
    end
    r2 = {res_ty}("r2", log)
    _ = r2.tag
    9
end

fn {fn_name}_fail(log: Ref<List<String>>) -> String ! {{Fail<{err_ty}[{err_ctor}]>}}
    defer {fn_name}_log(log, "fd1")
    r = {res_ty}("fr", log)
    _ = r.tag
    defer {fn_name}_log(log, "fd2")
    fail({err_ctor})
end

fn {fn_name}_esc(log: Ref<List<String>>) -> String
    escape do |exit|
        defer {fn_name}_log(log, "ed1")
        for r in 1..=5 do
            defer {fn_name}_log(log, "er:{{r}}")
            for c in 1..=5 do
                if r * c == {target_prod} then
                    exit("{{r}}x{{c}}")
                end
            end
            if r == {break_i} then
                break
            end
        end
        "miss"
    end
end

fn {fn_name}() -> String
    l1 = Ref.new([])
    v1 = {fn_name}_ret(l1, true)
    v2 = {fn_name}_ret(l1, false)
    l2 = Ref.new([])
    fv = handle {fn_name}_fail(l2) with
        fn Fail.raise({err_ctor}) "caught" end
    end
    l3 = Ref.new([])
    ev = {fn_name}_esc(l3)
    j1 = l1.get().join(",")
    j2 = l2.get().join(",")
    j3 = l3.get().join(",")
    "clean:{{v1}},{{v2}}:{{j1}}|{{fv}}:{{j2}}|{{ev}}:{{j3}}"
end"""
        )
        self.main_lines.append(f"    print({fn_name}())")

    # -- Section 8: One-shot & multi-shot continuations (with resume)
    def add_continuations_section(self) -> None:
        tag = self.fresh("Ctrl")
        eff_yield = f"{tag}Ask"
        eff_choose = f"{tag}Choose"
        fn_name = self.fresh("contWork")
        v_a = self.rng.randint(2, 9)
        v_b = self.rng.randint(10, 25)
        v_c = self.rng.randint(1, 5)
        mul = self.rng.randint(2, 4)

        self.decls.append(
            f"""effect {eff_yield}
    ask(n: Int) -> Int
end

effect {eff_choose}
    pick() -> Bool
end

fn {fn_name}_oneshot(log: Ref<List<String>>) -> Int
    handle
        x = {eff_yield}.ask({v_a})
        y = {eff_yield}.ask({v_b})
        x + y
    with
        fn value(v) v * {mul} end
        fn {eff_yield}.ask(n) with resume
            log.set(log.get() ++ ["pre:{{n}}"])
            r = resume(n + {v_c})
            log.set(log.get() ++ ["post:{{n}}"])
            r + 1
        end
    end
end

fn {fn_name}_multishot() -> List<String>
    handle
        st = {{ sum: {v_c} }}
        xs = [1, 2]
        if {eff_choose}.pick() then
            st.sum = st.sum + {v_a}
            xs[0] = 10
        else
            st.sum = st.sum + {v_b}
            xs[0] = 20
        end
        if {eff_choose}.pick() then
            st.sum = st.sum + 1
        else
            st.sum = st.sum + 2
        end
        "{{st.sum}}:{{xs[0]}}"
    with
        fn value(s) [s] end
        fn {eff_choose}.pick() with resume
            resume(true) ++ resume(false)
        end
    end
end

fn {fn_name}() -> String
    log = Ref.new([])
    osv = {fn_name}_oneshot(log)
    ms = {fn_name}_multishot()
    jl = log.get().join(",")
    jm = ms.join(",")
    "cont:{{osv}}:{{jl}}|{{jm}}"
end"""
        )
        self.main_lines.append(f"    print({fn_name}())")

    # -- Section 9: Async.scope, Async.all (list & record), Async.retry
    def add_async_section(self) -> None:
        fn_name = self.fresh("asyncWork")
        err_ty = self.fresh("NetErr")
        err_ctor = f"{err_ty}Flaky"
        a1 = self.rng.randint(1, 30)
        a2 = self.rng.randint(1, 30)
        a3 = self.rng.randint(1, 30)
        y1 = self.rng.randint(0, 2)
        y2 = self.rng.randint(0, 2)
        fail_times = self.rng.randint(1, 2)

        self.decls.append(
            f"""type {err_ty}
    {err_ctor}
end

fn {fn_name}_yieldVal(v: Int, steps: Int) -> Int ! {{Async}}
    for _ in 0..steps do
        Async.yield()
    end
    v
end

fn {fn_name}_flaky(tries: Ref<Int>, val: Int) -> Int ! {{Async, Fail<{err_ty}[{err_ctor}]>}}
    Async.yield()
    n = tries.get() + 1
    tries.set(n)
    if n <= {fail_times} then
        fail({err_ctor})
    end
    val + n
end

fn {fn_name}() -> String ! {{Async}}
    xs = Async.scope do
        Async.all([
            => {fn_name}_yieldVal({a1}, {y1}),
            => {fn_name}_yieldVal({a2}, {y2}),
            => {fn_name}_yieldVal({a3}, 1),
        ])
    end
    tries = Ref.new(0)
    recRes = handle
        Async.scope do
            Async.all({{
                left: => {fn_name}_yieldVal({a1} * 2, 1),
                retried: => Async.retry(attempts: 4) do {fn_name}_flaky(tries, {a2}) end,
                label: =>
                    Async.yield()
                    "ok:{self.case_id}"
            }})
        end
    with
        fn Fail.raise({err_ctor}) {{ left: -1, retried: -1, label: "err" }} end
    end
    "async:{{xs[0]}},{{xs[1]}},{{xs[2]}}|{{recRes.left}},{{recRes.retried}},{{recRes.label}}:t={{tries.get()}}"
end"""
        )
        self.main_lines.append(f"    print({fn_name}())")

    def build_program(self, sections: list[str]) -> str:
        dispatch = {
            "primitives": self.add_primitives_section,
            "loops": self.add_loops_section,
            "adt_match": self.add_adt_match_section,
            "collections": self.add_collections_section,
            "service_di": self.add_service_di_section,
            "fail_sub": self.add_fail_subtraction_section,
            "defer_escape": self.add_defer_escape_section,
            "continuations": self.add_continuations_section,
            "async": self.add_async_section,
        }
        for sec in sections:
            dispatch[sec]()

        body = "\n".join(self.main_lines) if self.main_lines else '    print("empty")'
        return "\n\n".join(self.decls) + f"\n\nexport fn main()\n{body}\nend\n"


ALL_DIFF_SECTIONS = [
    "primitives",
    "loops",
    "adt_match",
    "collections",
    "service_di",
    "fail_sub",
    "defer_escape",
    "continuations",
    "async",
]


def choose_diff_sections(rng: random.Random, case_idx: int) -> list[str]:
    if case_idx == 0:
        return list(ALL_DIFF_SECTIONS)
    if case_idx <= len(ALL_DIFF_SECTIONS):
        primary = ALL_DIFF_SECTIONS[case_idx - 1]
        others = [s for s in ALL_DIFF_SECTIONS if s != primary]
        extra = rng.sample(others, k=rng.randint(2, 4))
        chosen = [primary] + extra
        rng.shuffle(chosen)
        return chosen
    k = rng.randint(4, len(ALL_DIFF_SECTIONS))
    chosen = rng.sample(ALL_DIFF_SECTIONS, k=k)
    rng.shuffle(chosen)
    return chosen


@dataclass
class DiffCaseOutcome:
    case_idx: int
    source: str
    sections: list[str]
    js_path: Path | None = None
    compile_error: str | None = None
    t0_rc: int | None = None
    t0_stdout: str = ""
    t0_stderr: str = ""
    t0_error: str | None = None


@dataclass
class DiffFailure:
    case_idx: int
    kind: str
    detail: str
    source: str
    sections: list[str]
    t0_stdout: str = ""
    node_stdout: str = ""
    bun_stdout: str = ""


def compile_and_eval_t0(
    compiler: Path,
    case_idx: int,
    source: str,
    sections: list[str],
    work_dir: Path,
    timeout: float,
) -> DiffCaseOutcome:
    case_dir = work_dir / f"diff_{case_idx:04d}"
    case_dir.mkdir(parents=True, exist_ok=True)
    src_path = case_dir / f"diff_{case_idx:04d}.exp"
    out_dir = case_dir / "out"
    out_dir.mkdir(parents=True, exist_ok=True)
    src_path.write_text(source, encoding="utf-8")

    outcome = DiffCaseOutcome(case_idx=case_idx, source=source, sections=sections)

    build_cmd = [str(compiler), "build", str(src_path), "--out-dir", str(out_dir)]
    try:
        bproc = subprocess.run(build_cmd, capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        outcome.compile_error = f"build timed out after {timeout:.1f}s"
        return outcome

    crash = detect_crash(bproc.returncode, bproc.stderr)
    if crash is not None:
        outcome.compile_error = f"build crashed: {crash}"
        return outcome
    if bproc.returncode != 0:
        outcome.compile_error = (
            f"build failed (rc={bproc.returncode}): {(bproc.stdout + bproc.stderr).strip()[:500]}"
        )
        return outcome

    js_cand = out_dir / f"diff_{case_idx:04d}.mjs"
    if not js_cand.is_file():
        mjs = sorted(out_dir.glob("*.mjs")) + sorted(out_dir.glob("*.js"))
        if not mjs:
            outcome.compile_error = "build succeeded but emitted no .mjs/.js file"
            return outcome
        js_cand = mjs[0]
    outcome.js_path = js_cand

    eval_cmd = [str(compiler), "eval", str(src_path)]
    try:
        eproc = subprocess.run(eval_cmd, capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        outcome.t0_error = f"T0 eval timed out after {timeout:.1f}s"
        return outcome

    outcome.t0_rc = eproc.returncode
    outcome.t0_stdout = eproc.stdout
    outcome.t0_stderr = eproc.stderr
    t0_crash = detect_crash(eproc.returncode, eproc.stderr)
    if t0_crash is not None:
        outcome.t0_error = f"T0 eval crashed: {t0_crash}"
    return outcome


def run_js_runner_batch(
    runtime: str,
    entries: list[dict],
    work_dir: Path,
    timeout: float,
    chunk_size: int = 25,
) -> tuple[bool, dict[str, dict], str]:
    if not entries:
        return True, {}, ""
    by_id: dict[str, dict] = {}
    stderr_parts: list[str] = []
    # Chunk manifests so each js_runner.mjs JSON report stays well below Linux's 64 KB
    # pipe buffer limit (avoids Node stdout truncation on process.exit()).
    for chunk_idx in range(0, len(entries), chunk_size):
        chunk = entries[chunk_idx : chunk_idx + chunk_size]
        manifest_path = work_dir / f"manifest_{runtime}_{chunk_idx}.json"
        manifest_path.write_text(json.dumps({"tests": chunk}), encoding="utf-8")
        try:
            proc = subprocess.run(
                [runtime, str(JS_RUNNER), str(manifest_path)],
                cwd=REPO_ROOT,
                capture_output=True,
                text=True,
                timeout=max(timeout, len(chunk) * 2.0),
            )
        except subprocess.TimeoutExpired:
            return False, {}, f"{runtime} batch runner timed out (chunk {chunk_idx})"

        if not proc.stdout.strip():
            return False, {}, f"{runtime} batch runner produced no JSON output: {proc.stderr.strip()}"
        try:
            report = json.loads(proc.stdout)
        except json.JSONDecodeError as exc:
            return False, {}, f"{runtime} invalid JSON report: {exc}\n{proc.stdout[:300]}"
        for r in report.get("results", []):
            by_id[r["id"]] = r
        if proc.stderr.strip():
            stderr_parts.append(proc.stderr.strip())
    return True, by_id, "\n".join(stderr_parts)


def check_single_diff(
    compiler: Path,
    source: str,
    timeout: float,
    use_bun: bool,
) -> DiffFailure | None:
    with tempfile.TemporaryDirectory(prefix="exp_fuzz_single_") as td:
        work_dir = Path(td)
        (work_dir / "package.json").write_text('{"type": "module"}\n', encoding="utf-8")
        out = compile_and_eval_t0(compiler, 0, source, [], work_dir, timeout)
        if out.compile_error is not None:
            return DiffFailure(0, "compile_error", out.compile_error, source, [])
        if out.t0_error is not None:
            return DiffFailure(0, "t0_error", out.t0_error, source, [])
        assert out.js_path is not None

        entries = [{"id": "c0", "js_path": str(out.js_path)}]
        nok, nres, nerr = run_js_runner_batch("node", entries, work_dir, timeout)
        if not nok or "c0" not in nres:
            return DiffFailure(0, "node_runner_error", nerr or "missing result", source, [])
        nr = nres["c0"]

        t0_ok = out.t0_rc == 0
        node_ok = nr.get("thrown") is None
        if t0_ok != node_ok:
            return DiffFailure(
                0,
                "exit_mismatch_node",
                f"T0 rc={out.t0_rc} vs Node thrown={nr.get('thrown')!r}",
                source,
                [],
                t0_stdout=out.t0_stdout,
                node_stdout=nr.get("stdout", ""),
            )
        if not t0_ok:
            return DiffFailure(
                0,
                "unexpected_defect",
                f"T0 rc={out.t0_rc} stderr={out.t0_stderr[:200]}",
                source,
                [],
                t0_stdout=out.t0_stdout,
                node_stdout=nr.get("stdout", ""),
            )
        if out.t0_stdout != nr.get("stdout", ""):
            return DiffFailure(
                0,
                "stdout_mismatch_node",
                "T0 stdout != Node stdout",
                source,
                [],
                t0_stdout=out.t0_stdout,
                node_stdout=nr.get("stdout", ""),
            )

        if use_bun:
            bok, bres, berr = run_js_runner_batch("bun", entries, work_dir, timeout)
            if not bok or "c0" not in bres:
                return DiffFailure(0, "bun_runner_error", berr or "missing result", source, [])
            br = bres["c0"]
            bun_ok = br.get("thrown") is None
            if t0_ok != bun_ok:
                return DiffFailure(
                    0,
                    "exit_mismatch_bun",
                    f"T0 rc={out.t0_rc} vs Bun thrown={br.get('thrown')!r}",
                    source,
                    [],
                    t0_stdout=out.t0_stdout,
                    node_stdout=nr.get("stdout", ""),
                    bun_stdout=br.get("stdout", ""),
                )
            if out.t0_stdout != br.get("stdout", ""):
                return DiffFailure(
                    0,
                    "stdout_mismatch_bun",
                    "T0 stdout != Bun stdout",
                    source,
                    [],
                    t0_stdout=out.t0_stdout,
                    node_stdout=nr.get("stdout", ""),
                    bun_stdout=br.get("stdout", ""),
                )
    return None


def _split_top_level_blocks(source: str) -> list[str]:
    """Split a `.exp` file into top-level declaration blocks (blank-line / decl-aware)."""
    blocks: list[str] = []
    cur: list[str] = []
    for line in source.splitlines(keepends=True):
        if line.strip() == "" and cur and cur[-1].strip() == "end":
            blocks.append("".join(cur))
            cur = []
        else:
            cur.append(line)
    if cur:
        blocks.append("".join(cur))
    return blocks


def minimize_differential(
    compiler: Path,
    fail: DiffFailure,
    timeout: float,
    use_bun: bool,
    max_seconds: float = 20.0,
) -> str:
    deadline = time.monotonic() + max_seconds
    best = fail.source

    def still_fails(candidate: str) -> bool:
        if time.monotonic() > deadline:
            return False
        res = check_single_diff(compiler, candidate, min(timeout, 4.0), use_bun)
        return res is not None and res.kind == fail.kind

    # Step 1: Delta-minimize statements inside `export fn main()`
    m = re.search(r"(export fn main\(\)\n)([\s\S]*?)(\nend\s*)$", best)
    if m:
        prefix = best[: m.start()]
        head, body, tail = m.group(1), m.group(2), m.group(3)
        stmts = [ln for ln in body.splitlines() if ln.strip()]
        if len(stmts) > 1:
            n = 2
            while len(stmts) >= 2 and time.monotonic() < deadline:
                chunk = max(1, len(stmts) // n)
                reduced = False
                for i in range(0, len(stmts), chunk):
                    cand_stmts = stmts[:i] + stmts[i + chunk :]
                    if not cand_stmts:
                        continue
                    cand_src = prefix + head + "\n".join(cand_stmts) + tail
                    if still_fails(cand_src):
                        stmts = cand_stmts
                        best = cand_src
                        n = max(2, n - 1)
                        reduced = True
                        break
                if not reduced:
                    if n >= len(stmts):
                        break
                    n = min(len(stmts), n * 2)

    # Step 2: Remove unused top-level declaration blocks
    blocks = _split_top_level_blocks(best)
    if len(blocks) > 1:
        changed = True
        while changed and len(blocks) > 1 and time.monotonic() < deadline:
            changed = False
            for idx in range(len(blocks) - 1):
                cand_blocks = blocks[:idx] + blocks[idx + 1 :]
                cand_src = "\n".join(b.strip("\n") for b in cand_blocks) + "\n"
                if still_fails(cand_src):
                    blocks = cand_blocks
                    best = cand_src
                    changed = True
                    break

    # Step 3: Line-level ddmin on the remaining small program
    lines = best.splitlines(keepends=True)
    if len(lines) > 4:
        n = 2
        while len(lines) > 4 and time.monotonic() < deadline:
            chunk = max(1, len(lines) // n)
            reduced = False
            for i in range(0, len(lines), chunk):
                cand_lines = lines[:i] + lines[i + chunk :]
                if cand_lines and still_fails("".join(cand_lines)):
                    lines = cand_lines
                    best = "".join(lines)
                    n = max(2, n - 1)
                    reduced = True
                    break
            if not reduced:
                if n >= len(lines):
                    break
                n = min(len(lines), n * 2)

    return best


def run_differential_fuzz(
    compiler: Path,
    seed: int,
    cases: int,
    timeout: float,
    repro_dir: Path,
    use_bun: bool,
    jobs: int,
) -> tuple[bool, float, dict[str, int]]:
    t0 = time.perf_counter()
    sec_counts: dict[str, int] = {}

    programs: list[tuple[int, str, list[str]]] = []
    for i in range(cases):
        case_rng = random.Random(seed * 2_000_003 + i * 131 + 31)
        sections = choose_diff_sections(case_rng, i)
        for s in sections:
            sec_counts[s] = sec_counts.get(s, 0) + 1
        gen = DiffProgramGenerator(case_rng, i)
        src = gen.build_program(sections)
        programs.append((i, src, sections))

    failures: list[DiffFailure] = []

    with tempfile.TemporaryDirectory(prefix="exp_fuzz_diff_") as td:
        work_dir = Path(td)
        (work_dir / "package.json").write_text('{"type": "module"}\n', encoding="utf-8")

        def run_compile_t0(item: tuple[int, str, list[str]]) -> DiffCaseOutcome:
            idx, src, secs = item
            return compile_and_eval_t0(compiler, idx, src, secs, work_dir, timeout)

        with ThreadPoolExecutor(max_workers=max(1, min(jobs, cases))) as pool:
            outcomes = list(pool.map(run_compile_t0, programs))

        manifest_entries: list[dict] = []
        for out in outcomes:
            if out.compile_error is not None:
                failures.append(
                    DiffFailure(out.case_idx, "compile_error", out.compile_error, out.source, out.sections)
                )
            elif out.t0_error is not None:
                failures.append(
                    DiffFailure(out.case_idx, "t0_error", out.t0_error, out.source, out.sections)
                )
            elif out.js_path is not None:
                manifest_entries.append({"id": f"case_{out.case_idx}", "js_path": str(out.js_path)})

        node_ok, node_res, node_err = run_js_runner_batch("node", manifest_entries, work_dir, timeout)
        if not node_ok:
            print(f"[differential] FAIL: node batch runner failed: {node_err}", file=sys.stderr)
            return False, time.perf_counter() - t0, sec_counts

        bun_res: dict[str, dict] = {}
        if use_bun:
            bun_ok, bun_res, bun_err = run_js_runner_batch("bun", manifest_entries, work_dir, timeout)
            if not bun_ok:
                print(f"[differential] FAIL: bun batch runner failed: {bun_err}", file=sys.stderr)
                return False, time.perf_counter() - t0, sec_counts

        for out in outcomes:
            if out.compile_error is not None or out.t0_error is not None or out.js_path is None:
                continue
            tid = f"case_{out.case_idx}"
            nr = node_res.get(tid)
            if nr is None:
                failures.append(
                    DiffFailure(out.case_idx, "node_missing", "node returned no result", out.source, out.sections)
                )
                continue

            t0_normal = out.t0_rc == 0
            node_normal = nr.get("thrown") is None
            node_out = nr.get("stdout", "")

            if t0_normal != node_normal:
                failures.append(
                    DiffFailure(
                        out.case_idx,
                        "exit_mismatch_node",
                        f"T0 rc={out.t0_rc} vs Node thrown={nr.get('thrown')!r}",
                        out.source,
                        out.sections,
                        t0_stdout=out.t0_stdout,
                        node_stdout=node_out,
                    )
                )
                continue

            if not t0_normal:
                failures.append(
                    DiffFailure(
                        out.case_idx,
                        "unexpected_defect",
                        f"both T0 and Node trapped/defected (T0 rc={out.t0_rc}, stderr={out.t0_stderr[:200]})",
                        out.source,
                        out.sections,
                        t0_stdout=out.t0_stdout,
                        node_stdout=node_out,
                    )
                )
                continue

            if out.t0_stdout != node_out:
                failures.append(
                    DiffFailure(
                        out.case_idx,
                        "stdout_mismatch_node",
                        "byte-for-byte stdout mismatch between T0 and Node",
                        out.source,
                        out.sections,
                        t0_stdout=out.t0_stdout,
                        node_stdout=node_out,
                    )
                )
                continue

            if use_bun:
                br = bun_res.get(tid)
                if br is None:
                    failures.append(
                        DiffFailure(out.case_idx, "bun_missing", "bun returned no result", out.source, out.sections)
                    )
                    continue
                bun_normal = br.get("thrown") is None
                bun_out = br.get("stdout", "")
                if t0_normal != bun_normal:
                    failures.append(
                        DiffFailure(
                            out.case_idx,
                            "exit_mismatch_bun",
                            f"T0 rc={out.t0_rc} vs Bun thrown={br.get('thrown')!r}",
                            out.source,
                            out.sections,
                            t0_stdout=out.t0_stdout,
                            node_stdout=node_out,
                            bun_stdout=bun_out,
                        )
                    )
                    continue
                if out.t0_stdout != bun_out:
                    failures.append(
                        DiffFailure(
                            out.case_idx,
                            "stdout_mismatch_bun",
                            "byte-for-byte stdout mismatch between T0 and Bun",
                            out.source,
                            out.sections,
                            t0_stdout=out.t0_stdout,
                            node_stdout=node_out,
                            bun_stdout=bun_out,
                        )
                    )
                    continue

    elapsed = time.perf_counter() - t0
    if not failures:
        engines = "T0+node+bun" if use_bun else "T0+node"
        print(
            f"[differential] PASS {cases}/{cases} cases ({engines}, seed={seed}, {elapsed:.2f}s) "
            f"features={len(sec_counts)}/{len(ALL_DIFF_SECTIONS)}"
        )
        return True, elapsed, sec_counts

    failures.sort(key=lambda f: f.case_idx)
    first = failures[0]
    min_src = minimize_differential(compiler, first, timeout, use_bun)
    min_path, meta_path = save_reproducer(
        repro_dir=repro_dir,
        prefix=f"diff_seed{seed}_case{first.case_idx}",
        orig_bytes=first.source.encode("utf-8"),
        min_bytes=min_src.encode("utf-8"),
        metadata={
            "mode": "differential",
            "seed": seed,
            "case_idx": first.case_idx,
            "sections": first.sections,
            "failure_kind": first.kind,
            "detail": first.detail,
            "t0_stdout": first.t0_stdout,
            "node_stdout": first.node_stdout,
            "bun_stdout": first.bun_stdout,
            "orig_lines": len(first.source.splitlines()),
            "min_lines": len(min_src.splitlines()),
        },
        repro_cmd_template=f"{compiler} eval {{path}}",
    )
    print(
        f"[differential] FAIL ({len(failures)}/{cases} failed, seed={seed}, case={first.case_idx})\n"
        f"  reason:     {first.kind}: {first.detail}\n"
        f"  sections:   {', '.join(first.sections)}\n"
        f"  reproducer: {min_path} ({len(first.source.splitlines())} lines -> {len(min_src.splitlines())} lines)\n"
        f"  metadata:   {meta_path}\n"
        f"  t0_stdout:   {first.t0_stdout[:240]!r}\n"
        f"  node_stdout: {first.node_stdout[:240]!r}\n"
        f"  bun_stdout:  {first.bun_stdout[:240]!r}\n"
        f"  repro_cmd:   {compiler} eval {min_path}",
        file=sys.stderr,
    )
    return False, elapsed, sec_counts


# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Adversarial and type-directed differential fuzzer for Exp"
    )
    parser.add_argument(
        "--mode",
        choices=["adversarial", "differential", "both"],
        default="both",
        help="Fuzzer mode to execute (default: both)",
    )
    parser.add_argument(
        "--seed",
        type=int,
        default=42,
        help="Deterministic PRNG seed (default: 42)",
    )
    parser.add_argument(
        "--cases",
        type=int,
        default=30,
        help="Number of fuzz cases per mode (default: 30)",
    )
    parser.add_argument(
        "--timeout",
        type=float,
        default=10.0,
        help="Per-case timeout in seconds (default: 10.0)",
    )
    parser.add_argument(
        "--compiler",
        type=Path,
        default=DEFAULT_COMPILER,
        help=f"Path to exp compiler binary (default: {DEFAULT_COMPILER})",
    )
    parser.add_argument(
        "--repro-dir",
        type=Path,
        default=DEFAULT_REPRO_DIR,
        help=f"Directory to save minimized reproducers (default: {DEFAULT_REPRO_DIR})",
    )
    parser.add_argument(
        "--skip-bun",
        action="store_true",
        help="Skip Bun execution in differential mode",
    )
    parser.add_argument(
        "--jobs",
        type=int,
        default=min(8, os.cpu_count() or 4),
        help="Worker threads for parallel checking/compilation",
    )
    args = parser.parse_args(argv)

    if not args.compiler.is_file():
        print(f"error: compiler binary not found: {args.compiler}", file=sys.stderr)
        return 2
    if args.cases <= 0:
        print("error: --cases must be > 0", file=sys.stderr)
        return 2

    use_bun = (not args.skip_bun) and (shutil.which("bun") is not None)
    if args.mode in ("differential", "both"):
        if shutil.which("node") is None:
            print("error: node not found in PATH", file=sys.stderr)
            return 2
        if not args.skip_bun and not use_bun:
            print("warning: bun not found in PATH; running T0 vs node only", file=sys.stderr)

    overall_ok = True
    if args.mode in ("adversarial", "both"):
        adv_ok, _, _ = run_adversarial_fuzz(
            compiler=args.compiler,
            seed=args.seed,
            cases=args.cases,
            timeout=args.timeout,
            repro_dir=args.repro_dir,
            jobs=args.jobs,
        )
        if not adv_ok:
            overall_ok = False

    if args.mode in ("differential", "both"):
        diff_ok, _, _ = run_differential_fuzz(
            compiler=args.compiler,
            seed=args.seed,
            cases=args.cases,
            timeout=args.timeout,
            repro_dir=args.repro_dir,
            use_bun=use_bun,
            jobs=args.jobs,
        )
        if not diff_ok:
            overall_ok = False

    return 0 if overall_ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
