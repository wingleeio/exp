#!/usr/bin/env python3
"""Unified fast verification runner for Exp (lint, Odin tests, build, T0/JS/C99 differential, tsc, features.json)."""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from dataclasses import dataclass, field
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
SRC_DIR = REPO_ROOT / "src"
BUILD_DIR = REPO_ROOT / "build"
CONFORMANCE_DIR = REPO_ROOT / "tests" / "conformance"
TS_BOUNDARY_DIR = REPO_ROOT / "tests" / "ts_boundary"
TS_BOUNDARY_EXP = CONFORMANCE_DIR / "p3_interop_nodenext_ts_boundary.exp"
CONCURRENCY_AUDIT_SCRIPT = REPO_ROOT / "tests" / "concurrency_audit" / "run_audit.mjs"
TOOLS_DIR = REPO_ROOT / "tools"
FEATURES_FILE = REPO_ROOT / "features.json"

_DIRECTIVE_RE = re.compile(r"^--\s*([a-zA-Z0-9_-]+)\s*:\s*(.*)$")
C_BACKEND_BUILD_TIMEOUT_S = 30.0
C_BACKEND_EXEC_TIMEOUT_S = 10.0


@dataclass
class ConformanceTest:
    rel_path: str
    abs_path: Path
    features: list[str] = field(default_factory=list)
    phase: int | None = None
    expect_errors: list[str] = field(default_factory=list)
    expect_stdout_lines: list[str] = field(default_factory=list)
    expect_stdout_exact: str | None = None
    expect_return: object = None
    has_expect_return: bool = False
    expect_defect: str | bool | None = None
    assert_js: list[str] = field(default_factory=list)
    assert_js_contains: list[str] = field(default_factory=list)
    assert_js_not_contains: list[str] = field(default_factory=list)
    skip_t0: bool = False
    check_dts: bool = True
    check_c_backend: bool | None = None
    entry: str | bool | None = None


def parse_conformance_header(path: Path) -> ConformanceTest:
    rel_path = str(path.relative_to(REPO_ROOT))
    test = ConformanceTest(rel_path=rel_path, abs_path=path)

    for raw_line in path.read_text(encoding="utf-8").splitlines():
        stripped = raw_line.strip()
        if not stripped:
            continue
        if not stripped.startswith("--"):
            break
        m = _DIRECTIVE_RE.match(stripped)
        if not m:
            continue
        key = m.group(1).lower().replace("_", "-")
        val = m.group(2).strip()
        if key == "feature":
            test.features.extend([x.strip() for x in val.split(",") if x.strip()])
        elif key == "phase":
            if val.isdigit():
                test.phase = int(val)
        elif key == "expect-error":
            test.expect_errors.append(val)
        elif key == "expect-stdout":
            test.expect_stdout_lines.append(val)
        elif key == "expect-stdout-json":
            test.expect_stdout_exact = json.loads(val)
        elif key == "expect-return":
            test.expect_return = json.loads(val)
            test.has_expect_return = True
        elif key == "expect-defect":
            if val.lower() in ("true", "1", "yes", ""):
                test.expect_defect = True
            else:
                test.expect_defect = val
        elif key == "assert-js":
            test.assert_js.extend([x.strip() for x in val.split(",") if x.strip()])
        elif key == "assert-js-contains":
            test.assert_js_contains.append(val)
        elif key == "assert-js-not-contains":
            test.assert_js_not_contains.append(val)
        elif key == "skip-t0":
            test.skip_t0 = val.lower() in ("true", "1", "yes")
        elif key == "check-dts":
            test.check_dts = val.lower() not in ("false", "0", "no")
        elif key == "check-c-backend":
            test.check_c_backend = val.lower() not in ("false", "0", "no")
        elif key == "entry":
            if val.lower() in ("none", "false"):
                test.entry = False
            else:
                test.entry = val

    if test.phase is None:
        for fid in test.features:
            pm = re.match(r"^p(\d+)\.", fid)
            if pm:
                test.phase = int(pm.group(1))
                break
    if test.phase is None:
        pm = re.match(r"^p(\d+)_", path.stem)
        if pm:
            test.phase = int(pm.group(1))

    if test.check_c_backend is None and test.phase == 5:
        test.check_c_backend = True

    return test


def should_run_c_backend(ct: ConformanceTest, force_c_backend: bool, skip_c_backend: bool) -> bool:
    if skip_c_backend:
        return False
    if ct.check_c_backend is False:
        return False
    if ct.check_c_backend is True:
        return True
    if ct.entry is False:
        return False
    if ct.phase == 5:
        return True
    return force_c_backend


def run_lint() -> tuple[bool, float, str]:
    t0 = time.perf_counter()
    proc = subprocess.run(
        [sys.executable, str(TOOLS_DIR / "lint.py")],
        cwd=REPO_ROOT,
        capture_output=True,
        text=True,
    )
    elapsed_ms = (time.perf_counter() - t0) * 1000.0
    output = (proc.stdout + proc.stderr).strip()
    return proc.returncode == 0, elapsed_ms, output


def discover_odin_test_packages(pattern: str | None) -> list[Path]:
    if not SRC_DIR.is_dir():
        return []
    pkgs: list[Path] = []
    for root, dirs, files in os.walk(SRC_DIR):
        dirs.sort()
        if any(f.endswith("_test.odin") for f in files):
            pkg = Path(root)
            rel = str(pkg.relative_to(REPO_ROOT))
            if pattern and not re.search(pattern, rel):
                continue
            pkgs.append(pkg)
    return pkgs


def run_odin_tests(pattern: str | None) -> tuple[bool, int, int, float, list[str]]:
    pkgs = discover_odin_test_packages(pattern)
    if not pkgs:
        return True, 0, 0, 0.0, []

    t0 = time.perf_counter()
    failures: list[str] = []
    passed = 0

    with tempfile.TemporaryDirectory(prefix="exp_odin_tests_") as tmp_dir:
        tmp_path = Path(tmp_dir)

        def run_pkg(pkg: Path) -> tuple[str, bool, str]:
            rel = str(pkg.relative_to(REPO_ROOT))
            safe_name = rel.replace("/", "_").replace("\\", "_")
            out_bin = tmp_path / f"test_{safe_name}"
            proc = subprocess.run(
                [
                    "odin",
                    "test",
                    str(pkg),
                    f"-collection:exp={SRC_DIR}",
                    f"-out:{out_bin}",
                ],
                cwd=REPO_ROOT,
                capture_output=True,
                text=True,
            )
            combined = (proc.stdout + "\n" + proc.stderr).strip()
            return rel, proc.returncode == 0, combined

        max_workers = min(len(pkgs), max(1, os.cpu_count() or 4))
        with ThreadPoolExecutor(max_workers=max_workers) as pool:
            futures = [pool.submit(run_pkg, pkg) for pkg in pkgs]
            for fut in as_completed(futures):
                rel, ok, out = fut.result()
                if ok:
                    passed += 1
                else:
                    failures.append(f"--- odin test {rel} FAILED ---\n{out}")

    elapsed_ms = (time.perf_counter() - t0) * 1000.0
    failures.sort()
    return len(failures) == 0, passed, len(failures), elapsed_ms, failures


def build_compiler() -> tuple[str, Path | None, float, str]:
    main_odin = SRC_DIR / "main.odin"
    if not main_odin.is_file():
        return "skipped", None, 0.0, ""

    BUILD_DIR.mkdir(parents=True, exist_ok=True)
    out_bin = BUILD_DIR / "exp"
    t0 = time.perf_counter()
    proc = subprocess.run(
        [
            "odin",
            "build",
            str(SRC_DIR),
            f"-collection:exp={SRC_DIR}",
            f"-out:{out_bin}",
            "-debug",
        ],
        cwd=REPO_ROOT,
        capture_output=True,
        text=True,
    )
    elapsed_ms = (time.perf_counter() - t0) * 1000.0
    combined = (proc.stdout + "\n" + proc.stderr).strip()
    if proc.returncode != 0:
        return "fail", None, elapsed_ms, combined
    return "pass", out_bin, elapsed_ms, combined


def discover_conformance_tests(phase: int | None, pattern: str | None) -> list[ConformanceTest]:
    if not CONFORMANCE_DIR.is_dir():
        return []
    tests: list[ConformanceTest] = []
    for path in sorted(CONFORMANCE_DIR.rglob("*.exp")):
        ct = parse_conformance_header(path)
        if phase is not None and ct.phase != phase:
            continue
        if pattern:
            haystack = " ".join([ct.rel_path, *ct.features])
            if not re.search(pattern, haystack):
                continue
        tests.append(ct)
    return tests


def find_emitted_artifacts(out_dir: Path, stem: str) -> tuple[Path | None, Path | None]:
    js_path: Path | None = None
    for candidate in (out_dir / f"{stem}.mjs", out_dir / f"{stem}.js"):
        if candidate.is_file():
            js_path = candidate
            break
    if js_path is None:
        mjs_files = sorted(out_dir.glob("*.mjs")) + sorted(out_dir.glob("*.js"))
        if mjs_files:
            js_path = mjs_files[0]

    dts_path: Path | None = None
    for candidate_dts in (out_dir / f"{stem}.d.mts", out_dir / f"{stem}.d.ts"):
        if candidate_dts.is_file():
            dts_path = candidate_dts
            break
    if dts_path is None:
        dts_files = sorted(out_dir.glob("*.d.mts")) + sorted(out_dir.glob("*.d.ts"))
        if dts_files:
            dts_path = dts_files[0]

    return js_path, dts_path


def find_emitted_c_artifact(out_dir: Path, stem: str) -> Path | None:
    candidate = out_dir / f"{stem}.c"
    if candidate.is_file():
        return candidate
    c_files = sorted(out_dir.glob("*.c"))
    if c_files:
        return c_files[0]
    return None


def run_c_backend_one(
    compiler_bin: Path,
    cc_bin: str | None,
    ct: ConformanceTest,
    tmp_root: Path,
) -> dict:
    safe_dir = ct.rel_path.replace("/", "_").replace(".exp", "")
    c_out_dir = tmp_root / f"{safe_dir}_c"
    c_out_dir.mkdir(parents=True, exist_ok=True)

    try:
        build_proc = subprocess.run(
            [
                str(compiler_bin),
                "build",
                "--target=c",
                str(ct.abs_path),
                "--out-dir",
                str(c_out_dir),
            ],
            cwd=REPO_ROOT,
            capture_output=True,
            text=True,
            timeout=C_BACKEND_BUILD_TIMEOUT_S,
        )
    except subprocess.TimeoutExpired:
        return {
            "id": ct.rel_path,
            "ran": False,
            "errors": [f"[c-backend] build --target=c timed out after {C_BACKEND_BUILD_TIMEOUT_S:.0f}s"],
            "stdout": "",
            "stderr": "",
            "returncode": None,
        }

    if build_proc.returncode != 0:
        return {
            "id": ct.rel_path,
            "ran": False,
            "errors": [
                f"[c-backend] build --target=c failed (rc={build_proc.returncode}): "
                f"{(build_proc.stdout + build_proc.stderr).strip()}"
            ],
            "stdout": "",
            "stderr": "",
            "returncode": None,
        }

    c_path = find_emitted_c_artifact(c_out_dir, ct.abs_path.stem)
    if c_path is None:
        return {
            "id": ct.rel_path,
            "ran": False,
            "errors": [f"[c-backend] build --target=c succeeded but emitted no .c file in {c_out_dir}"],
            "stdout": "",
            "stderr": "",
            "returncode": None,
        }

    if cc_bin is None:
        return {
            "id": ct.rel_path,
            "ran": False,
            "errors": ["[c-backend] cc not found in PATH"],
            "stdout": "",
            "stderr": "",
            "returncode": None,
        }

    bin_path = c_out_dir / f"{ct.abs_path.stem}_c_bin"
    try:
        cc_proc = subprocess.run(
            [cc_bin, "-std=c99", "-O1", str(c_path), "-lm", "-o", str(bin_path)],
            cwd=REPO_ROOT,
            capture_output=True,
            text=True,
            timeout=C_BACKEND_BUILD_TIMEOUT_S,
        )
    except subprocess.TimeoutExpired:
        return {
            "id": ct.rel_path,
            "ran": False,
            "errors": [f"[c-backend] cc -std=c99 -O1 timed out after {C_BACKEND_BUILD_TIMEOUT_S:.0f}s"],
            "stdout": "",
            "stderr": "",
            "returncode": None,
        }

    if cc_proc.returncode != 0:
        return {
            "id": ct.rel_path,
            "ran": False,
            "errors": [
                f"[c-backend] cc -std=c99 -O1 failed (rc={cc_proc.returncode}): "
                f"{(cc_proc.stdout + cc_proc.stderr).strip()}"
            ],
            "stdout": "",
            "stderr": "",
            "returncode": None,
        }

    try:
        exec_proc = subprocess.run(
            [str(bin_path)],
            cwd=REPO_ROOT,
            capture_output=True,
            text=True,
            timeout=C_BACKEND_EXEC_TIMEOUT_S,
        )
    except subprocess.TimeoutExpired:
        return {
            "id": ct.rel_path,
            "ran": False,
            "errors": [f"[c-backend] binary timed out after {C_BACKEND_EXEC_TIMEOUT_S:.0f}s"],
            "stdout": "",
            "stderr": "",
            "returncode": None,
        }
    except OSError as exc:
        return {
            "id": ct.rel_path,
            "ran": False,
            "errors": [f"[c-backend] failed to execute binary: {exc}"],
            "stdout": "",
            "stderr": "",
            "returncode": None,
        }

    return {
        "id": ct.rel_path,
        "ran": True,
        "errors": [],
        "stdout": exec_proc.stdout,
        "stderr": exec_proc.stderr,
        "returncode": exec_proc.returncode,
    }


def run_c_backend_batch(
    compiler_bin: Path,
    tests: list[ConformanceTest],
    tmp_root: Path,
    max_workers: int,
) -> tuple[dict[str, dict], float]:
    if not tests:
        return {}, 0.0

    cc_bin = shutil.which("cc")
    t0 = time.perf_counter()
    results: dict[str, dict] = {}
    with ThreadPoolExecutor(max_workers=min(len(tests), max_workers)) as pool:
        for res in pool.map(
            lambda ct: run_c_backend_one(compiler_bin, cc_bin, ct, tmp_root),
            tests,
        ):
            results[res["id"]] = res
    elapsed_ms = (time.perf_counter() - t0) * 1000.0
    return results, elapsed_ms


def run_js_batch(
    runtime: str,
    manifest_entries: list[dict],
    tmp_dir: Path,
) -> tuple[bool, dict[str, dict], float, str]:
    if not manifest_entries:
        return True, {}, 0.0, ""

    manifest_path = tmp_dir / f"manifest_{runtime}.json"
    manifest_path.write_text(json.dumps({"tests": manifest_entries}), encoding="utf-8")

    t0 = time.perf_counter()
    proc = subprocess.run(
        [runtime, str(TOOLS_DIR / "js_runner.mjs"), str(manifest_path)],
        cwd=REPO_ROOT,
        capture_output=True,
        text=True,
    )
    elapsed_ms = (time.perf_counter() - t0) * 1000.0

    if not proc.stdout.strip():
        return False, {}, elapsed_ms, f"{runtime} js_runner failed: {proc.stderr.strip()}"

    try:
        report = json.loads(proc.stdout)
    except json.JSONDecodeError as exc:
        return False, {}, elapsed_ms, f"{runtime} invalid JSON report: {exc}\n{proc.stdout}"

    by_id = {entry["id"]: entry for entry in report.get("results", [])}
    return report.get("failed", 0) == 0, by_id, elapsed_ms, proc.stderr.strip()


def run_batched_tsc(dts_map: dict[Path, str]) -> tuple[bool, dict[str, list[str]], float, str]:
    if not dts_map:
        return True, {}, 0.0, ""
    if shutil.which("tsc") is None:
        return False, {}, 0.0, "tsc not found in PATH (use --skip-tsc to skip)"

    dts_files = [str(p) for p in sorted(dts_map.keys())]
    t0 = time.perf_counter()
    proc = subprocess.run(
        [
            "tsc",
            "--noEmit",
            "--strict",
            "--target",
            "ES2022",
            "--module",
            "ESNext",
            "--moduleResolution",
            "bundler",
            *dts_files,
        ],
        cwd=REPO_ROOT,
        capture_output=True,
        text=True,
    )
    elapsed_ms = (time.perf_counter() - t0) * 1000.0
    combined = (proc.stdout + "\n" + proc.stderr).strip()
    if proc.returncode == 0:
        return True, {}, elapsed_ms, ""

    errors_by_test: dict[str, list[str]] = {}
    unattributed: list[str] = []
    resolved_map = {str(p.resolve()): tid for p, tid in dts_map.items()}

    for line in combined.splitlines():
        matched_test = None
        for dts_abs, tid in resolved_map.items():
            if dts_abs in line or Path(dts_abs).name in line:
                matched_test = tid
                break
        if matched_test is not None:
            errors_by_test.setdefault(matched_test, []).append(line)
        elif line.strip():
            unattributed.append(line)

    if unattributed and not errors_by_test:
        for tid in dts_map.values():
            errors_by_test.setdefault(tid, []).extend(unattributed)

    return False, errors_by_test, elapsed_ms, combined


def should_run_concurrency_audit(phase: int | None, pattern: str | None) -> bool:
    if phase is not None and phase != 3:
        return False
    if not CONCURRENCY_AUDIT_SCRIPT.is_file():
        return False
    if pattern:
        haystack = (
            "tests/concurrency_audit/run_audit.mjs "
            "p3.async.scope_cancellation p3.async.channel p3.async.race "
            "p3.async.timeout p3.async.retry p3.async.semaphore concurrency_audit"
        )
        if not re.search(pattern, haystack):
            return False
    return True


def run_concurrency_audit(
    compiler_bin: Path,
    skip_bun: bool,
) -> tuple[bool, float, list[str], str]:
    t0 = time.perf_counter()
    failures: list[str] = []
    has_bun = not skip_bun and shutil.which("bun") is not None
    mode_tag = "node + bun" if has_bun else "node"

    if shutil.which("node") is None:
        elapsed_ms = (time.perf_counter() - t0) * 1000.0
        return False, elapsed_ms, ["node not found in PATH"], mode_tag

    runners = ["node", "bun"] if has_bun else ["node"]
    for runner in runners:
        proc = subprocess.run(
            [runner, str(CONCURRENCY_AUDIT_SCRIPT), str(compiler_bin)],
            cwd=REPO_ROOT,
            capture_output=True,
            text=True,
            timeout=60,
        )
        if proc.returncode != 0:
            detail = (proc.stdout + "\n" + proc.stderr).strip()
            failures.append(f"[{runner}] concurrency audit failed (rc={proc.returncode}): {detail}")

    elapsed_ms = (time.perf_counter() - t0) * 1000.0
    return len(failures) == 0, elapsed_ms, failures, mode_tag


def should_run_ts_nodenext_boundary(
    phase: int | None,
    pattern: str | None,
    skip_tsc: bool,
) -> bool:
    if skip_tsc:
        return False
    if phase is not None and phase != 3:
        return False
    consumer_ts = TS_BOUNDARY_DIR / "invoice_consumer.ts"
    tsconfig = TS_BOUNDARY_DIR / "tsconfig.json"
    if not (TS_BOUNDARY_EXP.is_file() and consumer_ts.is_file() and tsconfig.is_file()):
        return False
    if pattern:
        haystack = (
            "tests/ts_boundary/invoice_consumer.ts "
            "p3.interop.dts_esm_contract "
            "p3_interop_nodenext_ts_boundary"
        )
        if not re.search(pattern, haystack):
            return False
    return True


def run_ts_nodenext_boundary(
    compiler_bin: Path,
    skip_bun: bool,
) -> tuple[bool, float, list[str], str]:
    t0 = time.perf_counter()
    failures: list[str] = []
    has_bun = not skip_bun and shutil.which("bun") is not None
    mode_tag = "tsc + node + bun" if has_bun else "tsc + node"

    if shutil.which("tsc") is None:
        elapsed_ms = (time.perf_counter() - t0) * 1000.0
        return False, elapsed_ms, ["tsc not found in PATH (use --skip-tsc to skip)"], mode_tag
    if shutil.which("node") is None:
        elapsed_ms = (time.perf_counter() - t0) * 1000.0
        return False, elapsed_ms, ["node not found in PATH"], mode_tag

    with tempfile.TemporaryDirectory(prefix="exp_ts_nodenext_") as tmp_dir_str:
        tmp_dir = Path(tmp_dir_str)
        (tmp_dir / "package.json").write_text('{"type": "module"}\n', encoding="utf-8")

        build_proc = subprocess.run(
            [str(compiler_bin), "build", str(TS_BOUNDARY_EXP), "--out-dir", str(tmp_dir)],
            cwd=REPO_ROOT,
            capture_output=True,
            text=True,
        )
        if build_proc.returncode != 0:
            failures.append(
                f"build failed (rc={build_proc.returncode}): "
                f"{(build_proc.stdout + build_proc.stderr).strip()}"
            )
            elapsed_ms = (time.perf_counter() - t0) * 1000.0
            return False, elapsed_ms, failures, mode_tag

        stem = TS_BOUNDARY_EXP.stem
        mjs_path = tmp_dir / f"{stem}.mjs"
        dmts_path = tmp_dir / f"{stem}.d.mts"
        if not mjs_path.is_file():
            failures.append(f"build did not emit {mjs_path.name}")
        if not dmts_path.is_file():
            failures.append(
                f"build did not emit {dmts_path.name} required for TypeScript NodeNext resolution"
            )

        shutil.copy2(TS_BOUNDARY_DIR / "invoice_consumer.ts", tmp_dir / "invoice_consumer.ts")
        shutil.copy2(TS_BOUNDARY_DIR / "tsconfig.json", tmp_dir / "tsconfig.json")

        tsc_proc = subprocess.run(
            ["tsc", "-p", str(tmp_dir / "tsconfig.json"), "--noEmit", "false"],
            cwd=tmp_dir,
            capture_output=True,
            text=True,
        )
        if tsc_proc.returncode != 0:
            tsc_out = (tsc_proc.stdout + "\n" + tsc_proc.stderr).strip()
            failures.append(f"tsc NodeNext --strict failed (rc={tsc_proc.returncode}):\n{tsc_out}")
            elapsed_ms = (time.perf_counter() - t0) * 1000.0
            return False, elapsed_ms, failures, mode_tag

        compiled_js = tmp_dir / "invoice_consumer.js"
        if not compiled_js.is_file():
            failures.append("tsc succeeded but did not emit invoice_consumer.js")
            elapsed_ms = (time.perf_counter() - t0) * 1000.0
            return False, elapsed_ms, failures, mode_tag

        runtimes = ["node", "bun"] if has_bun else ["node"]
        for rt in runtimes:
            exec_proc = subprocess.run(
                [rt, str(compiled_js)],
                cwd=tmp_dir,
                capture_output=True,
                text=True,
            )
            if exec_proc.returncode != 0:
                rt_out = (exec_proc.stdout + "\n" + exec_proc.stderr).strip()
                failures.append(f"[{rt}] consumer execution failed (rc={exec_proc.returncode}): {rt_out}")
            elif "ts_nodenext_boundary:ok" not in exec_proc.stdout:
                failures.append(
                    f"[{rt}] consumer missing expected marker 'ts_nodenext_boundary:ok' "
                    f"(stdout={exec_proc.stdout!r})"
                )

    elapsed_ms = (time.perf_counter() - t0) * 1000.0
    return len(failures) == 0, elapsed_ms, failures, mode_tag


def run_conformance_suite(
    compiler_bin: Path | None,
    tests: list[ConformanceTest],
    skip_tsc: bool,
    skip_bun: bool,
    force_c_backend: bool = False,
    skip_c_backend: bool = False,
) -> tuple[bool, dict[str, dict], list[str], dict[str, float]]:
    timings: dict[str, float] = {}
    results_by_path: dict[str, dict] = {}
    failure_logs: list[str] = []

    if not tests:
        return True, results_by_path, failure_logs, timings
    if compiler_bin is None:
        return True, results_by_path, failure_logs, timings

    negative_tests = [t for t in tests if t.expect_errors]
    positive_tests = [t for t in tests if not t.expect_errors]

    max_workers = max(1, os.cpu_count() or 4)

    t0 = time.perf_counter()
    if negative_tests:
        def check_negative(ct: ConformanceTest) -> tuple[ConformanceTest, bool, list[str]]:
            proc = subprocess.run(
                [str(compiler_bin), "check", "--json", str(ct.abs_path)],
                cwd=REPO_ROOT,
                capture_output=True,
                text=True,
            )
            combined = proc.stdout + "\n" + proc.stderr
            errs: list[str] = []
            if proc.returncode == 0:
                errs.append(f"expected compile error {ct.expect_errors}, but check succeeded")
            else:
                for expected in ct.expect_errors:
                    if expected not in combined:
                        errs.append(
                            f"missing expected diagnostic '{expected}' in output: {combined.strip()}"
                        )
            return ct, len(errs) == 0, errs

        with ThreadPoolExecutor(max_workers=min(len(negative_tests), max_workers)) as pool:
            for ct, ok, errs in pool.map(check_negative, negative_tests):
                results_by_path[ct.rel_path] = {
                    "status": "pass" if ok else "fail",
                    "features": ct.features,
                    "failures": errs,
                }
                if not ok:
                    failure_logs.append(f"FAIL {ct.rel_path} (negative):\n  " + "\n  ".join(errs))
    timings["negative_ms"] = (time.perf_counter() - t0) * 1000.0

    if not positive_tests:
        all_ok = all(r["status"] == "pass" for r in results_by_path.values())
        return all_ok, results_by_path, failure_logs, timings

    with tempfile.TemporaryDirectory(prefix="exp_conformance_") as tmp_root_str:
        tmp_root = Path(tmp_root_str)
        (tmp_root / "package.json").write_text('{"type": "module"}\n', encoding="utf-8")

        t_compile = time.perf_counter()

        def compile_and_eval(ct: ConformanceTest) -> dict:
            safe_dir = ct.rel_path.replace("/", "_").replace(".exp", "")
            out_dir = tmp_root / safe_dir
            out_dir.mkdir(parents=True, exist_ok=True)

            build_proc = subprocess.run(
                [str(compiler_bin), "build", str(ct.abs_path), "--out-dir", str(out_dir)],
                cwd=REPO_ROOT,
                capture_output=True,
                text=True,
            )
            errs: list[str] = []
            js_path: Path | None = None
            dts_path: Path | None = None

            if build_proc.returncode != 0:
                errs.append(
                    f"build failed (rc={build_proc.returncode}): "
                    f"{(build_proc.stdout + build_proc.stderr).strip()}"
                )
            else:
                js_path, dts_path = find_emitted_artifacts(out_dir, ct.abs_path.stem)
                if js_path is None:
                    errs.append(f"build succeeded but emitted no .mjs/.js file in {out_dir}")

            t0_out: str | None = None
            t0_returncode: int | None = None
            t0_defect = False
            t0_err_text = ""
            if not errs and not ct.skip_t0:
                eval_proc = subprocess.run(
                    [str(compiler_bin), "eval", str(ct.abs_path)],
                    cwd=REPO_ROOT,
                    capture_output=True,
                    text=True,
                )
                t0_out = eval_proc.stdout
                t0_returncode = eval_proc.returncode
                t0_err_text = (eval_proc.stdout + "\n" + eval_proc.stderr).strip()
                if ct.expect_defect:
                    if eval_proc.returncode == 0:
                        errs.append("T0 evaluator exited 0, but test expects a defect")
                    else:
                        t0_defect = True
                        if (
                            isinstance(ct.expect_defect, str)
                            and ct.expect_defect.lower() not in t0_err_text.lower()
                        ):
                            errs.append(
                                f"T0 defect mismatch: expected '{ct.expect_defect}' in '{t0_err_text}'"
                            )
                elif eval_proc.returncode != 0:
                    errs.append(f"T0 evaluator failed (rc={eval_proc.returncode}): {t0_err_text}")

            return {
                "test": ct,
                "errors": errs,
                "js_path": js_path,
                "dts_path": dts_path,
                "t0_stdout": t0_out,
                "t0_returncode": t0_returncode,
                "t0_defect": t0_defect,
            }

        compiled_records: list[dict] = []
        with ThreadPoolExecutor(max_workers=min(len(positive_tests), max_workers)) as pool:
            compiled_records = list(pool.map(compile_and_eval, positive_tests))

        timings["compile_and_t0_ms"] = (time.perf_counter() - t_compile) * 1000.0

        manifest_entries: list[dict] = []
        dts_map: dict[Path, str] = {}

        for rec in compiled_records:
            ct = rec["test"]
            if rec["js_path"] is None:
                continue
            expected_stdout = ct.expect_stdout_exact
            if expected_stdout is None and ct.expect_stdout_lines:
                expected_stdout = "\n".join(ct.expect_stdout_lines) + "\n"

            entry_spec: dict = {
                "id": ct.rel_path,
                "js_path": str(rec["js_path"]),
                "assert_js": ct.assert_js,
                "assert_js_contains": ct.assert_js_contains,
                "assert_js_not_contains": ct.assert_js_not_contains,
            }
            if expected_stdout is not None:
                entry_spec["expected_stdout"] = expected_stdout
            if ct.has_expect_return:
                entry_spec["expected_return"] = ct.expect_return
            if ct.expect_defect is not None:
                entry_spec["expected_defect"] = ct.expect_defect
            if ct.entry is not None:
                entry_spec["entry"] = ct.entry

            manifest_entries.append(entry_spec)
            if ct.check_dts and rec["dts_path"] is not None:
                dts_map[rec["dts_path"]] = ct.rel_path

        node_ok, node_results, node_ms, node_err = run_js_batch("node", manifest_entries, tmp_root)
        timings["node_ms"] = node_ms
        if not node_ok and node_err:
            failure_logs.append(f"node runner error: {node_err}")

        bun_results: dict[str, dict] = {}
        if not skip_bun and shutil.which("bun") is not None:
            bun_ok, bun_results, bun_ms, bun_err = run_js_batch("bun", manifest_entries, tmp_root)
            timings["bun_ms"] = bun_ms
            if not bun_ok and bun_err:
                failure_logs.append(f"bun runner error: {bun_err}")

        tsc_errors_by_test: dict[str, list[str]] = {}
        if not skip_tsc and dts_map:
            tsc_ok, tsc_errors_by_test, tsc_ms, tsc_raw = run_batched_tsc(dts_map)
            timings["tsc_ms"] = tsc_ms
            if not tsc_ok and not tsc_errors_by_test and tsc_raw:
                failure_logs.append(f"tsc --strict failed:\n{tsc_raw}")

        c_backend_tests = [
            rec["test"]
            for rec in compiled_records
            if should_run_c_backend(rec["test"], force_c_backend, skip_c_backend)
        ]
        c_results: dict[str, dict] = {}
        if c_backend_tests:
            c_results, c_backend_ms = run_c_backend_batch(
                compiler_bin,
                c_backend_tests,
                tmp_root,
                max_workers,
            )
            timings["c_backend_ms"] = c_backend_ms

        for rec in compiled_records:
            ct = rec["test"]
            errs = list(rec["errors"])
            tid = ct.rel_path
            expected_stdout = ct.expect_stdout_exact
            if expected_stdout is None and ct.expect_stdout_lines:
                expected_stdout = "\n".join(ct.expect_stdout_lines) + "\n"

            node_res = node_results.get(tid)
            bun_res = bun_results.get(tid) if (not skip_bun and shutil.which("bun") is not None) else None
            if rec["js_path"] is not None:
                if node_res is None:
                    errs.append("node runner did not return a result")
                else:
                    if node_res["status"] != "pass":
                        errs.extend([f"[node] {f}" for f in node_res.get("failures", [])])
                    if not ct.skip_t0 and rec["t0_stdout"] is not None:
                        if node_res.get("stdout", "") != rec["t0_stdout"]:
                            errs.append(
                                f"differential mismatch (T0 vs node): "
                                f"T0={rec['t0_stdout']!r} vs node={node_res.get('stdout', '')!r}"
                            )

                if not skip_bun and shutil.which("bun") is not None:
                    if bun_res is None:
                        errs.append("bun runner did not return a result")
                    else:
                        if bun_res["status"] != "pass":
                            errs.extend([f"[bun] {f}" for f in bun_res.get("failures", [])])
                        if not ct.skip_t0 and rec["t0_stdout"] is not None:
                            if bun_res.get("stdout", "") != rec["t0_stdout"]:
                                errs.append(
                                    f"differential mismatch (T0 vs bun): "
                                    f"T0={rec['t0_stdout']!r} vs bun={bun_res.get('stdout', '')!r}"
                                )

            if tid in c_results:
                c_res = c_results[tid]
                if c_res["errors"]:
                    errs.extend(c_res["errors"])
                elif c_res["ran"]:
                    c_rc = c_res["returncode"]
                    c_stdout = c_res["stdout"]
                    c_stderr = c_res["stderr"]
                    c_err_text = (c_stderr + "\n" + c_stdout).strip()
                    if ct.expect_defect:
                        if c_rc == 0:
                            errs.append("[c-backend] binary exited 0, but test expects a defect")
                        elif c_rc < 0 or c_rc >= 128:
                            errs.append(
                                f"[c-backend] binary terminated abnormally (rc={c_rc}) "
                                f"instead of controlled defect exit: {c_err_text}"
                            )
                        else:
                            if (
                                not ct.skip_t0
                                and rec["t0_returncode"] is not None
                                and rec["t0_returncode"] != 0
                                and c_rc != rec["t0_returncode"]
                            ):
                                errs.append(
                                    f"differential defect exit code mismatch (T0 vs c-backend): "
                                    f"T0 rc={rec['t0_returncode']} vs c-backend rc={c_rc}"
                                )
                            if (
                                isinstance(ct.expect_defect, str)
                                and ct.expect_defect.lower() not in c_err_text.lower()
                            ):
                                errs.append(
                                    f"[c-backend] defect mismatch: expected '{ct.expect_defect}' in '{c_err_text}'"
                                )
                            if expected_stdout is not None and c_stdout != expected_stdout:
                                errs.append(
                                    f"[c-backend] defect stdout mismatch: "
                                    f"expected {expected_stdout!r}, got {c_stdout!r}"
                                )
                            if not ct.skip_t0 and rec["t0_stdout"] is not None and c_stdout != rec["t0_stdout"]:
                                errs.append(
                                    f"differential mismatch (T0 vs c-backend): "
                                    f"T0={rec['t0_stdout']!r} vs c-backend={c_stdout!r}"
                                )
                            if node_res is not None and c_stdout != node_res.get("stdout", ""):
                                errs.append(
                                    f"differential mismatch (node vs c-backend): "
                                    f"node={node_res.get('stdout', '')!r} vs c-backend={c_stdout!r}"
                                )
                            if bun_res is not None and c_stdout != bun_res.get("stdout", ""):
                                errs.append(
                                    f"differential mismatch (bun vs c-backend): "
                                    f"bun={bun_res.get('stdout', '')!r} vs c-backend={c_stdout!r}"
                                )
                    else:
                        if c_rc != 0:
                            errs.append(f"[c-backend] binary exited with rc={c_rc}: {c_err_text}")
                        else:
                            if expected_stdout is not None and c_stdout != expected_stdout:
                                errs.append(
                                    f"[c-backend] stdout mismatch: "
                                    f"expected {expected_stdout!r}, got {c_stdout!r}"
                                )
                            if not ct.skip_t0 and rec["t0_stdout"] is not None and c_stdout != rec["t0_stdout"]:
                                errs.append(
                                    f"differential mismatch (T0 vs c-backend): "
                                    f"T0={rec['t0_stdout']!r} vs c-backend={c_stdout!r}"
                                )
                            if node_res is not None and c_stdout != node_res.get("stdout", ""):
                                errs.append(
                                    f"differential mismatch (node vs c-backend): "
                                    f"node={node_res.get('stdout', '')!r} vs c-backend={c_stdout!r}"
                                )
                            if bun_res is not None and c_stdout != bun_res.get("stdout", ""):
                                errs.append(
                                    f"differential mismatch (bun vs c-backend): "
                                    f"bun={bun_res.get('stdout', '')!r} vs c-backend={c_stdout!r}"
                                )

            if tid in tsc_errors_by_test:
                errs.extend([f"[tsc] {line}" for line in tsc_errors_by_test[tid]])

            ok = len(errs) == 0
            results_by_path[tid] = {
                "status": "pass" if ok else "fail",
                "features": ct.features,
                "failures": errs,
            }
            if not ok:
                failure_logs.append(f"FAIL {tid}:\n  " + "\n  ".join(errs))

    all_ok = all(r["status"] == "pass" for r in results_by_path.values()) and not failure_logs
    return all_ok, results_by_path, failure_logs, timings


def update_features_json(results_by_path: dict[str, dict], partial: bool) -> dict | None:
    with tempfile.TemporaryDirectory(prefix="exp_feat_update_") as tmp_dir:
        res_file = Path(tmp_dir) / "results.json"
        res_file.write_text(
            json.dumps({"partial": partial, "tests": results_by_path}, indent=2),
            encoding="utf-8",
        )
        proc = subprocess.run(
            [
                sys.executable,
                str(TOOLS_DIR / "gen_features.py"),
                "--update-from",
                str(res_file),
            ],
            cwd=REPO_ROOT,
            capture_output=True,
            text=True,
        )
        if proc.returncode != 0:
            print(f"[features] update failed: {proc.stderr.strip()}", file=sys.stderr)
            return None

    if FEATURES_FILE.is_file():
        return json.loads(FEATURES_FILE.read_text(encoding="utf-8"))
    return None


def print_feature_summary(features_doc: dict | None) -> None:
    if not features_doc:
        return
    summary = features_doc["summary"]
    print(
        f"[features] total={summary['total']} passing={summary['passing']} "
        f"failing={summary['failing']} not_started={summary['not_started']} "
        f"excluded={summary['excluded']}"
    )
    for phase, counts in summary["by_phase"].items():
        print(
            f"  Phase {phase}: {counts['passing']}/{counts['total']} passing "
            f"(failing={counts['failing']}, not_started={counts['not_started']})"
        )


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Unified verification runner for Exp")
    parser.add_argument("--phase", type=int, default=None, help="Run conformance tests for phase N")
    parser.add_argument("--filter", type=str, default=None, help="Regex filter on packages and tests")
    parser.add_argument("--skip-tsc", action="store_true", help="Skip batched tsc --strict check")
    parser.add_argument("--skip-bun", action="store_true", help="Skip Bun JS test execution")
    parser.add_argument(
        "--c-backend",
        action="store_true",
        help="Run C99 second-backend 3-way differential verification on all phases",
    )
    parser.add_argument(
        "--skip-c-backend",
        action="store_true",
        help="Skip C99 second-backend verification",
    )
    parser.add_argument("--lint-only", action="store_true", help="Run only tools/lint.py")
    args = parser.parse_args(argv)

    suite_start = time.perf_counter()
    overall_ok = True

    lint_ok, lint_ms, lint_out = run_lint()
    status_str = "PASS" if lint_ok else "FAIL"
    print(f"[lint] {status_str} ({lint_ms:.1f} ms)")
    if lint_out:
        print(lint_out)
    if not lint_ok:
        overall_ok = False

    if args.lint_only:
        total_s = time.perf_counter() - suite_start
        print(f"Total wall time: {total_s:.3f}s")
        return 0 if overall_ok else 1

    odin_ok, odin_passed, odin_failed, odin_ms, odin_logs = run_odin_tests(args.filter)
    if odin_passed + odin_failed == 0:
        print("[odin test] 0 test packages under src/ (skipped)")
    else:
        print(
            f"[odin test] {'PASS' if odin_ok else 'FAIL'} "
            f"({odin_passed} passed, {odin_failed} failed, {odin_ms:.1f} ms)"
        )
        for log in odin_logs:
            print(log)
    if not odin_ok:
        overall_ok = False

    build_status, compiler_bin, build_ms, build_out = build_compiler()
    if build_status == "skipped":
        print("[build] skipped (src/main.odin not present)")
    elif build_status == "pass":
        print(f"[build] PASS build/exp ({build_ms:.1f} ms)")
    else:
        print(f"[build] FAIL ({build_ms:.1f} ms)")
        if build_out:
            print(build_out)
        overall_ok = False

    conf_tests = discover_conformance_tests(args.phase, args.filter)
    conf_results: dict[str, dict] = {}
    if not conf_tests:
        print("[conformance] 0 tests discovered")
    elif compiler_bin is None:
        print(f"[conformance] {len(conf_tests)} tests discovered (skipped: build/exp unavailable)")
    else:
        conf_ok, conf_results, conf_logs, conf_timings = run_conformance_suite(
            compiler_bin,
            conf_tests,
            skip_tsc=args.skip_tsc,
            skip_bun=args.skip_bun,
            force_c_backend=args.c_backend,
            skip_c_backend=args.skip_c_backend,
        )
        passed_n = sum(1 for r in conf_results.values() if r["status"] == "pass")
        failed_n = len(conf_results) - passed_n
        timing_str = ", ".join(f"{k}={v:.1f}ms" for k, v in conf_timings.items())
        print(
            f"[conformance] {'PASS' if conf_ok else 'FAIL'} "
            f"({passed_n} passed, {failed_n} failed; {timing_str})"
        )
        for log in conf_logs:
            print(log)
        if not conf_ok:
            overall_ok = False

    if compiler_bin is not None and should_run_ts_nodenext_boundary(
        args.phase, args.filter, args.skip_tsc
    ):
        ts_ok, ts_ms, ts_errs, ts_mode = run_ts_nodenext_boundary(
            compiler_bin, skip_bun=args.skip_bun
        )
        print(f"[ts-boundary] {'PASS' if ts_ok else 'FAIL'} NodeNext ({ts_mode}, {ts_ms:.1f} ms)")
        for err in ts_errs:
            print(f"  {err}")
        conf_results["tests/ts_boundary/invoice_consumer.ts"] = {
            "status": "pass" if ts_ok else "fail",
            "features": ["p3.interop.dts_esm_contract"],
            "failures": ts_errs,
        }
        if not ts_ok:
            overall_ok = False

    if compiler_bin is not None and should_run_concurrency_audit(args.phase, args.filter):
        ca_ok, ca_ms, ca_errs, ca_mode = run_concurrency_audit(
            compiler_bin, skip_bun=args.skip_bun
        )
        print(
            f"[concurrency-audit] {'PASS' if ca_ok else 'FAIL'} "
            f"({ca_mode}, {ca_ms:.1f} ms)"
        )
        for err in ca_errs:
            print(f"  {err}")
        conf_results["tests/concurrency_audit/run_audit.mjs"] = {
            "status": "pass" if ca_ok else "fail",
            "features": [
                "p3.async.scope_cancellation",
                "p3.async.channel",
                "p3.async.race",
                "p3.async.timeout",
                "p3.async.retry",
                "p3.async.semaphore",
            ],
            "failures": ca_errs,
        }
        if not ca_ok:
            overall_ok = False

    partial = args.phase is not None or args.filter is not None
    features_doc = update_features_json(conf_results, partial=partial)
    print_feature_summary(features_doc)

    total_s = time.perf_counter() - suite_start
    print(f"Total wall time: {total_s:.3f}s")
    return 0 if overall_ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
