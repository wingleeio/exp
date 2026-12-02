#!/usr/bin/env python3
"""Style and invariant linter for Exp's Odin compiler codebase."""

from __future__ import annotations

import bisect
import os
import re
import sys
from dataclasses import dataclass
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
STYLE_DOC = REPO_ROOT / "EXP_STYLE.md"

MAX_PROC_LINES = 70
MAX_LINE_COLS = 100

_CODE_INTEREST_RE = re.compile(r'//|/\*|"|`|\'')
_BLOCK_COMMENT_RE = re.compile(r'/\*|\*/')
_STRING_END_RE = re.compile(r'\\.|"|\n')
_CHAR_END_RE = re.compile(r"\\.|'|\n")

_WAIVER_RE = re.compile(r"^// WAIVER\(([A-Za-z0-9.]+)\): (\S.*)$")
_ANNOTATION_RE = re.compile(r"^// (INVARIANT|SAFETY): (\S.*)$")
_FORBIDDEN_ANNOTATION_TODO_RE = re.compile(r"\b(?:TODO|FIXME)\b", re.IGNORECASE)
_PROC_DECL_RE = re.compile(
    r"\b([A-Za-z_][A-Za-z0-9_]*)\s*::\s*(?:#[A-Za-z_][A-Za-z0-9_]*\s+)*proc\b"
)
_BARE_CASE_RE = re.compile(r"\bcase\s*:")
_FORBIDDEN_LOOKUP_CALL_RE = re.compile(
    r"\b(make\s*\(|new\s*\(|append\s*\(|alloc\s*\()|(?<![.\w])(os\.|fmt\.print\w*)"
)
_TEST_TIME_RE = re.compile(r"\btime\.(now|sleep|tick_now)\b")
_TYPE_BRACE_PREFIX_RE = re.compile(r"\b(struct|union|enum|bit_field)\s*$")
_STOP_KEYWORD_RE = re.compile(r"^(package|import|foreign)\b")


@dataclass(frozen=True)
class Comment:
    line: int
    col: int
    kind: str
    text: str


@dataclass(frozen=True)
class ProcSpan:
    name: str
    decl_line: int
    open_idx: int
    close_idx: int
    end_line: int


@dataclass(frozen=True)
class Diagnostic:
    path: str
    line: int
    rule: str
    message: str


def load_valid_rules(style_path: Path = STYLE_DOC) -> set[str]:
    rules: set[str] = set()
    if not style_path.is_file():
        return rules
    section: int | None = None
    in_fence = False
    for raw_line in style_path.read_text(encoding="utf-8").splitlines():
        stripped = raw_line.strip()
        if stripped.startswith("```"):
            in_fence = not in_fence
            continue
        if in_fence:
            continue
        sec_m = re.match(r"^##\s+(\d+)\.\s+", raw_line)
        if sec_m:
            section = int(sec_m.group(1))
            continue
        budget_m = re.match(r"^\|\s*(B\d+)\s*\|", raw_line)
        if budget_m:
            rules.add(budget_m.group(1))
            continue
        if section is not None:
            item_m = re.match(r"^(\d+)\.\s+", raw_line)
            if item_m:
                rules.add(f"{section}.{item_m.group(1)}")
    return rules


def build_line_starts(src: str) -> list[int]:
    starts = [0]
    pos = src.find("\n")
    while pos != -1:
        starts.append(pos + 1)
        pos = src.find("\n", pos + 1)
    return starts


def offset_to_line_col(line_starts: list[int], offset: int) -> tuple[int, int]:
    idx = bisect.bisect_right(line_starts, offset) - 1
    return idx + 1, offset - line_starts[idx] + 1


def blank_preserving_newlines(text: str) -> str:
    if "\n" not in text:
        return " " * len(text)
    return "\n".join(" " * len(part) for part in text.split("\n"))


def scan_odin(src: str, line_starts: list[int]) -> tuple[str, list[Comment]]:
    code_parts: list[str] = []
    comments: list[Comment] = []
    pos = 0
    length = len(src)

    while pos < length:
        m = _CODE_INTEREST_RE.search(src, pos)
        if m is None:
            code_parts.append(src[pos:])
            break

        start = m.start()
        if start > pos:
            code_parts.append(src[pos:start])

        tok = m.group(0)
        if tok == "//":
            end = src.find("\n", start + 2)
            if end == -1:
                end = length
            text = src[start:end]
            line, col = offset_to_line_col(line_starts, start)
            comments.append(Comment(line=line, col=col, kind="line", text=text))
            code_parts.append(" " * (end - start))
            pos = end
        elif tok == "/*":
            depth = 1
            cur = start + 2
            while depth > 0 and cur < length:
                bm = _BLOCK_COMMENT_RE.search(src, cur)
                if bm is None:
                    cur = length
                    break
                if bm.group(0) == "/*":
                    depth += 1
                else:
                    depth -= 1
                cur = bm.end()
            text = src[start:cur]
            line, col = offset_to_line_col(line_starts, start)
            comments.append(Comment(line=line, col=col, kind="block", text=text))
            code_parts.append(blank_preserving_newlines(text))
            pos = cur
        elif tok == '"':
            cur = start + 1
            while cur < length:
                sm = _STRING_END_RE.search(src, cur)
                if sm is None:
                    cur = length
                    break
                matched = sm.group(0)
                cur = sm.end()
                if matched == '"' or matched == "\n":
                    break
            code_parts.append(blank_preserving_newlines(src[start:cur]))
            pos = cur
        elif tok == "`":
            end = src.find("`", start + 1)
            cur = length if end == -1 else end + 1
            code_parts.append(blank_preserving_newlines(src[start:cur]))
            pos = cur
        else:
            cur = start + 1
            while cur < length:
                cm = _CHAR_END_RE.search(src, cur)
                if cm is None:
                    cur = length
                    break
                matched = cm.group(0)
                cur = cm.end()
                if matched == "'" or matched == "\n":
                    break
            code_parts.append(blank_preserving_newlines(src[start:cur]))
            pos = cur

    return "".join(code_parts), comments


def find_matching_brace(code: str, open_idx: int) -> int:
    depth = 1
    i = open_idx + 1
    length = len(code)
    while i < length and depth > 0:
        ch = code[i]
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                return i
        i += 1
    return -1


def extract_procs(code: str, line_starts: list[int]) -> list[ProcSpan]:
    procs: list[ProcSpan] = []
    length = len(code)

    for m in _PROC_DECL_RE.finditer(code):
        if "#type" in m.group(0):
            continue
        name = m.group(1)
        decl_offset = m.end() - 4
        decl_line, _ = offset_to_line_col(line_starts, decl_offset)

        i = m.end()
        while i < length and code[i] in " \t\r\n":
            i += 1
        if i >= length or code[i] != "(":
            continue

        paren_depth = 1
        i += 1
        while i < length and paren_depth > 0:
            ch = code[i]
            if ch == "(":
                paren_depth += 1
            elif ch == ")":
                paren_depth -= 1
            i += 1
        if paren_depth != 0:
            continue

        bracket_depth = 0
        open_idx = -1
        while i < length:
            ch = code[i]
            if ch == "(":
                paren_depth += 1
            elif ch == ")":
                if paren_depth > 0:
                    paren_depth -= 1
            elif ch == "[":
                bracket_depth += 1
            elif ch == "]":
                if bracket_depth > 0:
                    bracket_depth -= 1
            elif paren_depth == 0 and bracket_depth == 0:
                if ch == "{":
                    prefix = code[max(0, i - 32) : i]
                    if _TYPE_BRACE_PREFIX_RE.search(prefix):
                        skip_end = find_matching_brace(code, i)
                        if skip_end == -1:
                            break
                        i = skip_end + 1
                        continue
                    open_idx = i
                    break
                if ch == ";":
                    break
                if code[i : i + 3] == "---":
                    break
                if code[i : i + 2] in ("::", ":=", "@("):
                    break
                if ch.isalpha() and (i == 0 or not code[i - 1].isalnum()):
                    if _STOP_KEYWORD_RE.match(code[i : i + 10]):
                        break
            i += 1

        if open_idx == -1:
            continue

        close_idx = find_matching_brace(code, open_idx)
        if close_idx == -1:
            continue

        end_line, _ = offset_to_line_col(line_starts, close_idx)
        procs.append(
            ProcSpan(
                name=name,
                decl_line=decl_line,
                open_idx=open_idx,
                close_idx=close_idx,
                end_line=end_line,
            )
        )

    return procs


def format_rel_path(path: Path) -> str:
    try:
        return str(path.resolve().relative_to(REPO_ROOT))
    except ValueError:
        return str(path)


def lint_file(path: Path, valid_rules: set[str]) -> list[Diagnostic]:
    diagnostics: list[Diagnostic] = []
    rel = format_rel_path(path)
    src = path.read_text(encoding="utf-8")
    line_starts = build_line_starts(src)
    code, comments = scan_odin(src, line_starts)

    waivers_by_line: dict[int, set[str]] = {}
    annotation_lines: set[int] = set()
    for comment in comments:
        if comment.kind == "block":
            diagnostics.append(
                Diagnostic(
                    rel,
                    comment.line,
                    "17.5",
                    "block comments are forbidden; only '// WAIVER(<rule>): ...', "
                    "'// INVARIANT: ...', or '// SAFETY: ...' is allowed",
                )
            )
            continue

        text = comment.text.rstrip()
        wm = _WAIVER_RE.match(text)
        if wm is not None:
            rule = wm.group(1)
            if valid_rules and rule not in valid_rules:
                diagnostics.append(
                    Diagnostic(
                        rel,
                        comment.line,
                        "17.5",
                        f"waiver cites unknown EXP_STYLE.md rule '{rule}'",
                    )
                )
                continue

            waivers_by_line.setdefault(comment.line, set()).add(rule)
            annotation_lines.add(comment.line)
            continue

        am = _ANNOTATION_RE.match(text)
        if am is not None:
            if _FORBIDDEN_ANNOTATION_TODO_RE.search(am.group(2)):
                diagnostics.append(
                    Diagnostic(
                        rel,
                        comment.line,
                        "17.5",
                        f"TODO/FIXME markers are forbidden in '{am.group(1)}' comments",
                    )
                )
                continue
            annotation_lines.add(comment.line)
            continue

        diagnostics.append(
            Diagnostic(
                rel,
                comment.line,
                "17.5",
                "comments are forbidden except well-formed '// WAIVER(<rule>): <reason>', "
                "'// INVARIANT: <statement>', or '// SAFETY: <statement>'",
            )
        )

    code_lines = code.splitlines()

    def is_waived(line: int, rule: str, extra_lines: tuple[int, ...] = ()) -> bool:
        for candidate in (line, *extra_lines):
            if rule in waivers_by_line.get(candidate, ()):
                return True
            prev = candidate - 1
            while prev >= 1 and prev in annotation_lines:
                if rule in waivers_by_line.get(prev, ()):
                    return True
                if prev - 1 < len(code_lines) and code_lines[prev - 1].strip() != "":
                    break
                prev -= 1
        return False

    for lineno, raw_line in enumerate(src.splitlines(), start=1):
        if len(raw_line) > MAX_LINE_COLS and not is_waived(lineno, "B18"):
            diagnostics.append(
                Diagnostic(
                    rel,
                    lineno,
                    "B18",
                    f"line length {len(raw_line)} exceeds {MAX_LINE_COLS} columns",
                )
            )

    procs = extract_procs(code, line_starts)
    for proc in procs:
        line_count = proc.end_line - proc.decl_line + 1
        if line_count > MAX_PROC_LINES and not is_waived(proc.decl_line, "B17"):
            diagnostics.append(
                Diagnostic(
                    rel,
                    proc.decl_line,
                    "B17",
                    f"proc '{proc.name}' body is {line_count} lines (limit {MAX_PROC_LINES})",
                )
            )

        if proc.name.startswith(("find_", "get_")):
            body = code[proc.open_idx : proc.close_idx + 1]
            for cm in _FORBIDDEN_LOOKUP_CALL_RE.finditer(body):
                call_line, _ = offset_to_line_col(line_starts, proc.open_idx + cm.start())
                if not is_waived(
                    call_line,
                    "8.1",
                    extra_lines=(proc.decl_line, proc.decl_line - 1),
                ):
                    token = (cm.group(1) or cm.group(2)).strip()
                    diagnostics.append(
                        Diagnostic(
                            rel,
                            call_line,
                            "8.1",
                            f"proc '{proc.name}' performs forbidden allocating/IO call '{token}'",
                        )
                    )

    for cm in _BARE_CASE_RE.finditer(code):
        lineno, _ = offset_to_line_col(line_starts, cm.start())
        if not is_waived(lineno, "8.4"):
            diagnostics.append(
                Diagnostic(
                    rel,
                    lineno,
                    "8.4",
                    "bare 'case:' default branch in switch; enumerate all states or add waiver",
                )
            )

    if path.name.endswith("_test.odin"):
        for tm in _TEST_TIME_RE.finditer(code):
            lineno, _ = offset_to_line_col(line_starts, tm.start())
            if not is_waived(lineno, "18.2"):
                diagnostics.append(
                    Diagnostic(
                        rel,
                        lineno,
                        "18.2",
                        f"deterministic test must not call '{tm.group(0)}'",
                    )
                )

    return diagnostics


def collect_odin_files(targets: list[Path]) -> list[Path]:
    files: list[Path] = []
    for target in targets:
        if not target.exists():
            continue
        if target.is_file():
            if target.suffix == ".odin":
                files.append(target)
        else:
            for root, dirs, filenames in os.walk(target):
                dirs.sort()
                for fname in sorted(filenames):
                    if fname.endswith(".odin"):
                        files.append(Path(root) / fname)
    return files


def main(argv: list[str] | None = None) -> int:
    args = sys.argv[1:] if argv is None else argv
    targets = [Path(a) for a in args] if args else [REPO_ROOT / "src"]
    valid_rules = load_valid_rules()
    files = collect_odin_files(targets)

    all_diags: list[Diagnostic] = []
    for path in files:
        all_diags.extend(lint_file(path, valid_rules))

    all_diags.sort(key=lambda d: (d.path, d.line, d.rule, d.message))
    for diag in all_diags:
        print(f"{diag.path}:{diag.line}: [{diag.rule}] {diag.message}")

    return 1 if all_diags else 0


if __name__ == "__main__":
    raise SystemExit(main())
