#!/usr/bin/env python3
"""Generate and update features.json from LANGUAGE.md, SCOPE.md, and EXP_STYLE.md."""

from __future__ import annotations

import argparse
import json
import re
import sys
from dataclasses import dataclass
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
LANGUAGE_DOC = REPO_ROOT / "LANGUAGE.md"
SCOPE_DOC = REPO_ROOT / "SCOPE.md"
STYLE_DOC = REPO_ROOT / "EXP_STYLE.md"
DEFAULT_OUTPUT = REPO_ROOT / "features.json"


@dataclass(frozen=True)
class FeatureSpec:
    id: str
    phase: int
    area: str
    title: str
    spec_ref: str
    required_checks: tuple[str, ...]
    tests: tuple[str, ...]
    language_headings: tuple[str, ...] = ()
    budget_refs: tuple[str, ...] = ()


def parse_language_headings(path: Path) -> tuple[list[tuple[int, str]], list[tuple[int, str]]]:
    sections: list[tuple[int, str]] = []
    subsections: list[tuple[int, str]] = []
    current_sec: int | None = None
    in_fence = False
    for line in path.read_text(encoding="utf-8").splitlines():
        if line.strip().startswith("```"):
            in_fence = not in_fence
            continue
        if in_fence:
            continue
        sm = re.match(r"^##\s+(\d+)\.\s+(.+?)\s*$", line)
        if sm:
            current_sec = int(sm.group(1))
            sections.append((current_sec, sm.group(2)))
            continue
        subm = re.match(r"^###\s+(.+?)\s*$", line)
        if subm and current_sec is not None:
            subsections.append((current_sec, subm.group(1)))
    return sections, subsections


def parse_style_budgets(path: Path) -> set[str]:
    budgets: set[str] = set()
    for line in path.read_text(encoding="utf-8").splitlines():
        m = re.match(r"^\|\s*(B\d+)\s*\|", line)
        if m:
            budgets.add(m.group(1))
    return budgets


def parse_scope_phases(path: Path) -> list[int]:
    phases: list[int] = []
    in_build_order = False
    for line in path.read_text(encoding="utf-8").splitlines():
        if line.startswith("## Build order"):
            in_build_order = True
            continue
        if in_build_order and line.startswith("## "):
            break
        if in_build_order:
            m = re.match(r"^(\d+)\.\s+\*\*", line)
            if m:
                phases.append(int(m.group(1)))
    return phases


def build_feature_catalog() -> list[FeatureSpec]:
    return [
        # --- Phase 1: Core language, inference, oracle & zero-overhead pure JS ---
        FeatureSpec(
            id="p1.lex.keywords",
            phase=1,
            area="lexical",
            title="Reserved keywords (26), literal/operator words, contextual words, and keywords in record field positions",
            spec_ref="LANGUAGE.md §1",
            required_checks=("differential_t0_js", "negative", "dts_strict", "emitted_js"),
            tests=("tests/conformance/p1_lex_keywords.exp",),
            language_headings=(
                "Keywords (26, reserved)",
                "Literal and operator words (reserved)",
                "Contextual words",
                "Library and effect names (not keywords)",
            ),
        ),
        FeatureSpec(
            id="p1.lex.identifiers_case",
            phase=1,
            area="lexical",
            title="Lexical capitalization separating type and value namespaces, capitalized top-level fn, and symbol-free pattern parsing",
            spec_ref="LANGUAGE.md §1",
            required_checks=("differential_t0_js", "negative", "dts_strict"),
            tests=("tests/conformance/p1_lex_identifiers_case.exp",),
            language_headings=("Identifiers and lexical capitalization",),
        ),
        FeatureSpec(
            id="p1.lex.comments_shebang",
            phase=1,
            area="lexical",
            title="Line comments (--), declaration doc comments (---), and byte-0 shebang (#!)",
            spec_ref="LANGUAGE.md §1",
            required_checks=("differential_t0_js", "emitted_js"),
            tests=("tests/conformance/p1_lex_comments_shebang.exp",),
            language_headings=("Comments and shebang",),
        ),
        FeatureSpec(
            id="p1.lex.int_float_literals",
            phase=1,
            area="lexical",
            title="Decimal/hex/binary/octal integer literals with underscores, 64-bit bounds, float syntax, and Int/Float literal polymorphism",
            spec_ref="LANGUAGE.md §1",
            required_checks=("differential_t0_js", "negative", "emitted_js"),
            tests=("tests/conformance/p1_lex_int_float_literals.exp",),
            language_headings=("Literals",),
        ),
        FeatureSpec(
            id="p1.lex.strings_interpolation",
            phase=1,
            area="lexical",
            title="String escapes, Unicode escapes, Show interpolation, compile-time format specs, literal brace heuristics, and dedented raw strings",
            spec_ref="LANGUAGE.md §1",
            required_checks=("differential_t0_js", "negative", "emitted_js"),
            tests=("tests/conformance/p1_lex_strings_interpolation.exp",),
            language_headings=("Literals",),
        ),
        FeatureSpec(
            id="p1.lex.attributes",
            phase=1,
            area="lexical",
            title="Declaration attributes (#tail, #inline_blocks, #extern) parsing and compile-time guarantee verification",
            spec_ref="LANGUAGE.md §1",
            required_checks=("differential_t0_js", "negative", "emitted_js"),
            tests=("tests/conformance/p1_lex_attributes.exp",),
            language_headings=("Attributes",),
        ),
        FeatureSpec(
            id="p1.lex.operators_precedence",
            phase=1,
            area="lexical",
            title="Full operator precedence and associativity (bitwise tighter than comparison, non-associative comparisons, wrapping ops, shifts, ranges)",
            spec_ref="LANGUAGE.md §1",
            required_checks=("differential_t0_js", "negative", "emitted_js"),
            tests=("tests/conformance/p1_lex_operators_precedence.exp",),
            language_headings=("Operators (loosest to tightest)",),
        ),
        FeatureSpec(
            id="p1.lex.newline_rule",
            phase=1,
            area="lexical",
            title="Free-form newline expression termination and continuation tokens (leading dot chaining, binary operators, delimiters)",
            spec_ref="LANGUAGE.md §1",
            required_checks=("differential_t0_js", "negative"),
            tests=("tests/conformance/p1_lex_newline_rule.exp",),
            language_headings=("Newline rule",),
        ),
        FeatureSpec(
            id="p1.parse.full_grammar",
            phase=1,
            area="parser",
            title="Flat index-addressed parser covering all LANGUAGE.md §12 EBNF productions with explicit bounded stack",
            spec_ref="LANGUAGE.md §12",
            required_checks=("differential_t0_js", "negative"),
            tests=("tests/conformance/p1_parse_full_grammar.exp",),
        ),
        FeatureSpec(
            id="p1.val.bindings_assign",
            phase=1,
            area="values",
            title="Implicit declare-or-assign (x = expr), no shadowing, unused variable errors, _ discard, pure top-level constants, optional annotations",
            spec_ref="LANGUAGE.md §2",
            required_checks=("differential_t0_js", "negative", "dts_strict", "emitted_js"),
            tests=("tests/conformance/p1_val_bindings_assign.exp",),
        ),
        FeatureSpec(
            id="p1.val.mutable_value_semantics",
            phase=1,
            area="values",
            title="Field and index update value semantics (user.age = 37, scores[i] = 10) with uniqueness-based in-place lowering",
            spec_ref="LANGUAGE.md §2, EXP_STYLE.md 12.4",
            required_checks=("differential_t0_js", "emitted_js"),
            tests=("tests/conformance/p1_val_mutable_value_semantics.exp",),
        ),
        FeatureSpec(
            id="p1.val.pattern_bindings_refinement",
            phase=1,
            area="values",
            title="Irrefutable pattern bindings on =, rejection of refutable = patterns, and match scrutinee variable refinement",
            spec_ref="LANGUAGE.md §2",
            required_checks=("differential_t0_js", "negative"),
            tests=("tests/conformance/p1_val_pattern_bindings_refinement.exp",),
            language_headings=("Pattern bindings and refinement",),
        ),
        FeatureSpec(
            id="p1.fn.declarations_generalization",
            phase=1,
            area="functions",
            title="fn declarations, implicit block return, early return (disallowed in lambdas/do), rank-1 SCC generalization, monomorphic locals",
            spec_ref="LANGUAGE.md §3",
            required_checks=("differential_t0_js", "negative", "dts_strict", "emitted_js"),
            tests=("tests/conformance/p1_fn_declarations_generalization.exp",),
        ),
        FeatureSpec(
            id="p1.fn.proper_tail_calls",
            phase=1,
            area="functions",
            title="Guaranteed proper tail calls (self and mutual) and #tail verification when defer/close prevents tail position",
            spec_ref="LANGUAGE.md §3",
            required_checks=("differential_t0_js", "negative", "emitted_js"),
            tests=("tests/conformance/p1_fn_proper_tail_calls.exp",),
        ),
        FeatureSpec(
            id="p1.fn.lambdas_do_blocks",
            phase=1,
            area="functions",
            title="Single-expression lambdas, zero-arg thunks, field accessors (.name), standalone & trailing do |x| ... end blocks, record calls, and function references",
            spec_ref="LANGUAGE.md §3",
            required_checks=("differential_t0_js", "emitted_js"),
            tests=("tests/conformance/p1_fn_lambdas_do_blocks.exp",),
            language_headings=("Lambdas, standalone `do` blocks, and record calls",),
        ),
        FeatureSpec(
            id="p1.fn.use_desugaring",
            phase=1,
            area="functions",
            title="Callback flattening via use expr and use a, b = expr desugaring to trailing do blocks",
            spec_ref="LANGUAGE.md §3",
            required_checks=("differential_t0_js", "emitted_js"),
            tests=("tests/conformance/p1_fn_use_desugaring.exp",),
            language_headings=("Flattening callbacks with `use`",),
        ),
        FeatureSpec(
            id="p1.fn.escape_modes",
            phase=1,
            area="functions",
            title="Inferred second-class blocks vs first-class closures (enclosing local mutation allowed in blocks, rejected in escaping closures)",
            spec_ref="LANGUAGE.md §3",
            required_checks=("differential_t0_js", "negative", "emitted_js"),
            tests=("tests/conformance/p1_fn_escape_modes.exp",),
            language_headings=("Escape modes (inferred)",),
        ),
        FeatureSpec(
            id="p1.fn.method_resolution",
            phase=1,
            area="functions",
            title="Four-step method resolution (record field, nominal method, trait method, lexical UCS), static T.f, and bound method references",
            spec_ref="LANGUAGE.md §3",
            required_checks=("differential_t0_js", "negative", "dts_strict"),
            tests=("tests/conformance/p1_fn_method_resolution.exp",),
            language_headings=("Method resolution",),
        ),
        FeatureSpec(
            id="p1.ctrl.if_expressions",
            phase=1,
            area="control_flow",
            title="if/then/else/end expressions, else if chains with single closing end, and omitted else yielding Unit",
            spec_ref="LANGUAGE.md §4",
            required_checks=("differential_t0_js", "negative", "emitted_js"),
            tests=("tests/conformance/p1_ctrl_if_expressions.exp",),
        ),
        FeatureSpec(
            id="p1.ctrl.match_maranget",
            phase=1,
            area="control_flow",
            title="match/with/end with constructors, literals, records, tuples, list cons, or-patterns, guards, wildcards, and Maranget exhaustiveness",
            spec_ref="LANGUAGE.md §4",
            required_checks=("differential_t0_js", "negative", "emitted_js"),
            tests=("tests/conformance/p1_ctrl_match_maranget.exp",),
        ),
        FeatureSpec(
            id="p1.ctrl.loops_native",
            phase=1,
            area="control_flow",
            title="Structured for/while/loop/break/continue lowering to native JS loops, irrefutable loop pattern vars, and loop-boundary rejection",
            spec_ref="LANGUAGE.md §4, EXP_STYLE.md 12.1",
            required_checks=("differential_t0_js", "negative", "emitted_js"),
            tests=("tests/conformance/p1_ctrl_loops_native.exp",),
            language_headings=("Loops and early exit",),
        ),
        FeatureSpec(
            id="p1.ctrl.combinator_inlining",
            phase=1,
            area="control_flow",
            title="Literal-block inlining for each/map/filter/fold with #inline_blocks proof and zero closure allocation",
            spec_ref="LANGUAGE.md §4, EXP_STYLE.md 12.1",
            required_checks=("differential_t0_js", "negative", "emitted_js"),
            tests=("tests/conformance/p1_ctrl_combinator_inlining.exp",),
        ),
        FeatureSpec(
            id="p1.type.primitives_int_float",
            phase=1,
            area="types",
            title="Primitives Unit, Never, Bool, 64-bit signed Int (trapping + wrapping ops), IEEE-754 Float (canonical NaN, -0.0), UTF-8 String, Bytes",
            spec_ref="LANGUAGE.md §5",
            required_checks=("differential_t0_js", "negative", "dts_strict", "emitted_js"),
            tests=("tests/conformance/p1_type_primitives_int_float.exp",),
            language_headings=("Primitives",),
        ),
        FeatureSpec(
            id="p1.type.records_row_poly",
            phase=1,
            area="types",
            title="Structural records with scoped-label row polymorphism ({ name: a | r }) and canonical field ordering",
            spec_ref="LANGUAGE.md §5",
            required_checks=("differential_t0_js", "negative", "dts_strict", "emitted_js"),
            tests=("tests/conformance/p1_type_records_row_poly.exp",),
            language_headings=("Records",),
        ),
        FeatureSpec(
            id="p1.type.named_records_defaults",
            phase=1,
            area="types",
            title="Named structural record aliases, default field values, automatic Option<T> = None defaults, and trailing named arguments",
            spec_ref="LANGUAGE.md §5",
            required_checks=("differential_t0_js", "negative", "dts_strict", "emitted_js"),
            tests=("tests/conformance/p1_type_named_records_defaults.exp",),
            language_headings=("Records",),
        ),
        FeatureSpec(
            id="p1.type.variants_nominal_records",
            phase=1,
            area="types",
            title="Nominal struct records, enum sum types, and scoped constructor resolution (Type.Ctor vs bare unique/expected/local)",
            spec_ref="LANGUAGE.md §5",
            required_checks=("differential_t0_js", "negative", "dts_strict", "emitted_js"),
            tests=(
                "tests/conformance/p1_type_variants_nominal_records.exp",
                "tests/conformance/p1_type_struct_enum_trait.exp",
            ),
            language_headings=("Structs and enums",),
        ),
        FeatureSpec(
            id="p1.type.tuples_collections",
            phase=1,
            area="types",
            title="Tuples (.0/.1), List<T>, Vector<T>, deterministic sorted Map<K, V>, and indexing contract (xs[i] defect vs xs.get(i) Option)",
            spec_ref="LANGUAGE.md §5",
            required_checks=("differential_t0_js", "negative", "dts_strict", "emitted_js"),
            tests=("tests/conformance/p1_type_tuples_collections.exp",),
            language_headings=("Tuples, lists, vectors and maps",),
        ),
        FeatureSpec(
            id="p1.type.distinct",
            phase=1,
            area="types",
            title="Zero-cost runtime-erased distinct types (UserId(5), .value(), pattern unwrap, preserved numeric arithmetic without implicit coercion)",
            spec_ref="LANGUAGE.md §5, EXP_STYLE.md 12.5",
            required_checks=("differential_t0_js", "negative", "dts_strict", "emitted_js"),
            tests=("tests/conformance/p1_type_distinct.exp",),
            language_headings=("Distinct types",),
        ),
        FeatureSpec(
            id="p1.type.abilities",
            phase=1,
            area="types",
            title="Single-parameter coherent traits (orphan/no-overlap rules), structural Show/Eq/Ord derivation + overrides, split arithmetic traits",
            spec_ref="LANGUAGE.md §5",
            required_checks=("differential_t0_js", "negative", "dts_strict"),
            tests=("tests/conformance/p1_type_abilities.exp",),
            language_headings=("Traits",),
        ),
        FeatureSpec(
            id="p1.type.row_mapping",
            phase=1,
            area="types",
            title="Decidable first-order Rose-style row mapping (Row.map, Row.fold) over records at each field's concrete type",
            spec_ref="LANGUAGE.md §9",
            required_checks=("differential_t0_js", "negative", "dts_strict", "emitted_js"),
            tests=("tests/conformance/p1_type_row_mapping.exp",),
        ),
        FeatureSpec(
            id="p1.mod.import_export",
            phase=1,
            area="modules",
            title="Static import/export directives, default alias derivation, pure top-level bindings, qualified access, and prelude shadowing",
            spec_ref="LANGUAGE.md §10",
            required_checks=("differential_t0_js", "negative", "dts_strict", "emitted_js"),
            tests=("tests/conformance/p1_mod_import_export.exp",),
        ),
        FeatureSpec(
            id="p1.core.ir_verifier",
            phase=1,
            area="core_ir",
            title="Verified typed Core IR checking symbol binding, types, capability slots, tail calls, uniqueness, and linearity invariants",
            spec_ref="EXP_STYLE.md 11.1-11.4",
            required_checks=("unit_odin", "differential_t0_js"),
            tests=("tests/conformance/p1_core_ir_verifier.exp",),
        ),
        FeatureSpec(
            id="p1.oracle.t0_differential",
            phase=1,
            area="oracle",
            title="T0 definitional reference evaluator matching JS backend on values, stdout traces, and defects",
            spec_ref="EXP_STYLE.md 11.6, 15.1",
            required_checks=("differential_t0_js",),
            tests=("tests/conformance/p1_oracle_t0_differential.exp",),
        ),
        FeatureSpec(
            id="p1.js.tier0_zero_runtime",
            phase=1,
            area="js_lowering",
            title="Tier 0 pure module lowering: 0 runtime bytes imported/inlined (B2) and near-handwritten pure JS speed (B1)",
            spec_ref="EXP_STYLE.md 12.1 (B1, B2)",
            required_checks=("differential_t0_js", "emitted_js", "benchmark"),
            tests=("tests/conformance/p1_js_tier0_zero_runtime.exp",),
            budget_refs=("B1", "B2"),
        ),
        FeatureSpec(
            id="p1.js.monomorphic_shapes",
            phase=1,
            area="js_lowering",
            title="Monomorphic JS object shapes: canonical field order, compact integer variant tags, erased distinct, no eval/with/Proxy/delete",
            spec_ref="EXP_STYLE.md 12.5",
            required_checks=("differential_t0_js", "emitted_js"),
            tests=("tests/conformance/p1_js_monomorphic_shapes.exp",),
        ),
        FeatureSpec(
            id="p1.js.int64_semantics",
            phase=1,
            area="js_lowering",
            title="Exact 64-bit signed Int semantics in JS (safe fast paths + range-checked BigInt fallback, overflow trapping at 2^53 and 2^63 bounds)",
            spec_ref="EXP_STYLE.md 12.7",
            required_checks=("differential_t0_js", "emitted_js"),
            tests=("tests/conformance/p1_js_int64_semantics.exp",),
        ),
        FeatureSpec(
            id="p1.js.sourcemaps_dts",
            phase=1,
            area="js_lowering",
            title="Valid ES2022+ ESM output with accurate Source Map v3 and strict TypeScript .d.ts passing tsc --noEmit --strict",
            spec_ref="EXP_STYLE.md 12.6",
            required_checks=("dts_strict", "emitted_js"),
            tests=("tests/conformance/p1_js_sourcemaps_dts.exp",),
        ),
        # --- Phase 2: Algebraic effects, compile-time wiring, typed errors & cleanup ---
        FeatureSpec(
            id="p2.eff.declarations_bidirectional",
            phase=2,
            area="effects",
            title="Effect declarations including bidirectional effect annotations on operations (op() -> T ! {Fail<...>})",
            spec_ref="LANGUAGE.md §6",
            required_checks=("differential_t0_js", "negative", "dts_strict"),
            tests=("tests/conformance/p2_eff_declarations_bidirectional.exp",),
            language_headings=("Effect declarations",),
        ),
        FeatureSpec(
            id="p2.eff.lexical_tunneling",
            phase=2,
            area="effects",
            title="Lexical capability passing, opaque row-variable tunneling preventing accidental interception, latent callee effects, zero params for pure fn",
            spec_ref="LANGUAGE.md §6",
            required_checks=("differential_t0_js", "negative", "emitted_js"),
            tests=("tests/conformance/p2_eff_lexical_tunneling.exp",),
            language_headings=("Lexical capability passing and tunneling",),
        ),
        FeatureSpec(
            id="p2.eff.service_handlers",
            phase=2,
            area="effects",
            title="Tail-resumptive service handlers, handler init statements/locals, and first-class handler values with multiple instances",
            spec_ref="LANGUAGE.md §6",
            required_checks=("differential_t0_js", "dts_strict", "emitted_js"),
            tests=("tests/conformance/p2_eff_service_handlers.exp",),
            language_headings=("Handlers, initialization and first-class services",),
        ),
        FeatureSpec(
            id="p2.eff.capability_classes",
            phase=2,
            area="effects",
            title="Static capability classification (Service, Root control, Scoped control) rejecting escaping capture of scoped control capabilities",
            spec_ref="LANGUAGE.md §6, EXP_STYLE.md 10.3",
            required_checks=("differential_t0_js", "negative"),
            tests=("tests/conformance/p2_eff_capability_classes.exp",),
        ),
        FeatureSpec(
            id="p2.eff.dependency_wiring",
            phase=2,
            area="effects",
            title="Compile-time dependency-wired handle ... with H1, H2 and use handle ... (Effect-TS Context/Layer parity), cycles error, unused warn, ordering",
            spec_ref="LANGUAGE.md §6, SCOPE.md",
            required_checks=("differential_t0_js", "negative", "emitted_js"),
            tests=("tests/conformance/p2_eff_dependency_wiring.exp",),
            language_headings=("Dependency-wired composition",),
        ),
        FeatureSpec(
            id="p2.eff.unhandled_rejected",
            phase=2,
            area="effects",
            title="Compile-time rejection of unhandled effects at entry points and sound effect-row checking",
            spec_ref="EXP_STYLE.md 10.6",
            required_checks=("negative",),
            tests=("tests/conformance/p2_eff_unhandled_rejected.exp",),
        ),
        FeatureSpec(
            id="p2.eff.escape_effect",
            phase=2,
            area="effects",
            title="Prelude escape do |exit| ... end structured non-local exit with a value across nested loops and callbacks",
            spec_ref="LANGUAGE.md §4, EXP_STYLE.md 12.1",
            required_checks=("differential_t0_js", "negative", "emitted_js"),
            tests=("tests/conformance/p2_eff_escape_effect.exp",),
        ),
        FeatureSpec(
            id="p2.err.restrictable_fail",
            phase=2,
            area="typed_errors",
            title="Restrictable typed error sets Fail<T[A | B]>, multi-type error rows, and exhaustiveness relative to restricted constructor sets",
            spec_ref="LANGUAGE.md §6, SCOPE.md",
            required_checks=("differential_t0_js", "negative", "dts_strict", "emitted_js"),
            tests=("tests/conformance/p2_err_restrictable_fail.exp",),
            language_headings=("Restrictable typed errors vs defects",),
        ),
        FeatureSpec(
            id="p2.err.constructor_subtraction",
            phase=2,
            area="typed_errors",
            title="Constructor-level subtraction when handling Fail.raise patterns, full elimination of handled types, forwarding of unhandled constructors",
            spec_ref="LANGUAGE.md §6",
            required_checks=("differential_t0_js", "negative", "emitted_js"),
            tests=("tests/conformance/p2_err_constructor_subtraction.exp",),
        ),
        FeatureSpec(
            id="p2.err.catch_all_polymorphic",
            phase=2,
            area="typed_errors",
            title="Catch-all handler receiving Error<U> and re-raising exact polymorphic error union U via fail(e)",
            spec_ref="LANGUAGE.md §6",
            required_checks=("differential_t0_js", "negative", "emitted_js"),
            tests=("tests/conformance/p2_err_catch_all_polymorphic.exp",),
        ),
        FeatureSpec(
            id="p2.err.defects_separation",
            phase=2,
            area="typed_errors",
            title="Strict separation of defects (panic, assert, assertEq, overflow, OOB, missing key, unwrap) from Fail<E>; supervisor boundary trapping",
            spec_ref="LANGUAGE.md §6, EXP_STYLE.md 10.4",
            required_checks=("differential_t0_js", "negative"),
            tests=("tests/conformance/p2_err_defects_separation.exp",),
        ),
        FeatureSpec(
            id="p2.lin.affine_resources",
            phase=2,
            area="linearity",
            title="Affine resource classification (fn T.close / native handles & containers), lent vs sink SCC inference, rejecting use-after-move/double-close",
            spec_ref="LANGUAGE.md §7, SCOPE.md",
            required_checks=("differential_t0_js", "negative", "emitted_js"),
            tests=("tests/conformance/p2_lin_affine_resources.exp",),
        ),
        FeatureSpec(
            id="p2.lin.defer_lifo_cleanup",
            phase=2,
            area="linearity",
            title="defer and affine close strict LIFO cleanup across normal exit, return, break, continue, Fail, escape, cancel, defects; Async forbidden in defer",
            spec_ref="LANGUAGE.md §7, EXP_STYLE.md 12.3",
            required_checks=("differential_t0_js", "negative", "emitted_js"),
            tests=("tests/conformance/p2_lin_defer_lifo_cleanup.exp",),
        ),
        FeatureSpec(
            id="p2.lin.multishot_safety",
            phase=2,
            area="linearity",
            title="Inferred E¹ linearity qualifier across live affine resources rejecting multi-shot handlers at compile time",
            spec_ref="LANGUAGE.md §7, EXP_STYLE.md 10.6",
            required_checks=("differential_t0_js", "negative"),
            tests=("tests/conformance/p2_lin_multishot_safety.exp",),
        ),
        FeatureSpec(
            id="p2.ctrl.oneshot_resume",
            phase=2,
            area="control_handlers",
            title="Non-tail one-shot with resume control handlers and fn value(x) return transformation clauses",
            spec_ref="LANGUAGE.md §6",
            required_checks=("differential_t0_js", "emitted_js"),
            tests=("tests/conformance/p2_ctrl_oneshot_resume.exp",),
        ),
        FeatureSpec(
            id="p2.ctrl.multishot_resume",
            phase=2,
            area="control_handlers",
            title="Multi-shot with resume control handlers (deep continuations resumed multiple times with isolated state)",
            spec_ref="LANGUAGE.md §6",
            required_checks=("differential_t0_js", "emitted_js"),
            tests=("tests/conformance/p2_ctrl_multishot_resume.exp",),
        ),
        FeatureSpec(
            id="p2.js.tier1_service_inline",
            phase=2,
            area="js_lowering",
            title="Tier 1 static handler specialization/devirtualization to direct calls and flat monomorphic records (B3, 0 allocs, no service container)",
            spec_ref="EXP_STYLE.md 12.1-12.2 (B3)",
            required_checks=("differential_t0_js", "emitted_js", "benchmark"),
            tests=("tests/conformance/p2_js_tier1_service_inline.exp",),
            budget_refs=("B3",),
        ),
        FeatureSpec(
            id="p2.js.tier3_zero_error_alloc",
            phase=2,
            area="js_lowering",
            title="Tier 3 synchronous Fail<E> lowering to monomorphic tagged-result/local flow with 0 new Error() allocations (B4)",
            spec_ref="EXP_STYLE.md 12.1 (B4)",
            required_checks=("differential_t0_js", "emitted_js", "benchmark"),
            tests=("tests/conformance/p2_js_tier3_zero_error_alloc.exp",),
            budget_refs=("B4",),
        ),
        FeatureSpec(
            id="p2.js.try_finally_cleanup",
            phase=2,
            area="js_lowering",
            title="Deterministic lexical try/finally lowering for defer and affine closes without FinalizationRegistry or GC timing",
            spec_ref="EXP_STYLE.md 12.3",
            required_checks=("differential_t0_js", "emitted_js"),
            tests=("tests/conformance/p2_js_try_finally_cleanup.exp",),
        ),
        FeatureSpec(
            id="p2.js.tier5_isolated_continuations",
            phase=2,
            area="js_lowering",
            title="Tier 5 continuation machinery emitted strictly for functions reachable under non-tail handlers; full runtime <= 8KB min / <= 3KB gz (B7)",
            spec_ref="EXP_STYLE.md 12.1 (B7)",
            required_checks=("differential_t0_js", "emitted_js", "benchmark"),
            tests=("tests/conformance/p2_js_tier5_isolated_continuations.exp",),
            budget_refs=("B7",),
        ),
        # --- Phase 3: Colorless async, structured concurrency & JS/TS interop ---
        FeatureSpec(
            id="p3.async.colorless_inference",
            phase=3,
            area="concurrency",
            title="Colorless Async effect inference without async/await syntax, including native await inside for/while/loop bodies",
            spec_ref="LANGUAGE.md §8, §4",
            required_checks=("differential_t0_js", "emitted_js"),
            tests=("tests/conformance/p3_async_colorless_inference.exp",),
        ),
        FeatureSpec(
            id="p3.async.tier4_sync_specialization",
            phase=3,
            area="js_lowering",
            title="Tier 4 sync/async specialization: synchronous instantiations emit plain sync JS with 0 Promise allocs and 0 microtasks (B6)",
            spec_ref="EXP_STYLE.md 12.1 (B6)",
            required_checks=("differential_t0_js", "emitted_js", "benchmark"),
            tests=("tests/conformance/p3_async_tier4_sync_specialization.exp",),
            budget_refs=("B6",),
        ),
        FeatureSpec(
            id="p3.async.scope_cancellation",
            phase=3,
            area="concurrency",
            title="Async.scope with lexical Spawn<E>, merged error rows, fail-fast sibling cancellation, infallible join, root Spawn check, and LIFO cleanup",
            spec_ref="LANGUAGE.md §8, SCOPE.md",
            required_checks=("differential_t0_js", "negative", "emitted_js"),
            tests=("tests/conformance/p3_async_scope_cancellation.exp",),
        ),
        FeatureSpec(
            id="p3.async.all_list_record",
            phase=3,
            area="concurrency",
            title="Async.all over lists and row-mapped records preserving per-field concrete types and exact error rows",
            spec_ref="LANGUAGE.md §8, §9",
            required_checks=("differential_t0_js", "dts_strict", "emitted_js"),
            tests=("tests/conformance/p3_async_all_list_record.exp",),
        ),
        FeatureSpec(
            id="p3.async.race",
            phase=3,
            area="concurrency",
            title="Async.race returning first completion, cancelling losing fibers deterministically, and propagating exact error rows",
            spec_ref="LANGUAGE.md §8, SCOPE.md",
            required_checks=("differential_t0_js", "emitted_js"),
            tests=("tests/conformance/p3_async_race.exp",),
        ),
        FeatureSpec(
            id="p3.async.timeout",
            phase=3,
            area="concurrency",
            title="Async.timeout(duration, thunk) -> Option<T> cancelling timed-out work cleanly",
            spec_ref="LANGUAGE.md §8, SCOPE.md",
            required_checks=("differential_t0_js", "emitted_js"),
            tests=("tests/conformance/p3_async_timeout.exp",),
        ),
        FeatureSpec(
            id="p3.async.retry",
            phase=3,
            area="concurrency",
            title="Async.retry error-polymorphic retry combinator preserving exact union Fail<U>",
            spec_ref="LANGUAGE.md §8, SCOPE.md",
            required_checks=("differential_t0_js", "emitted_js"),
            tests=("tests/conformance/p3_async_retry.exp",),
        ),
        FeatureSpec(
            id="p3.async.parallel_limit",
            phase=3,
            area="concurrency",
            title="Async.parallel(items, limit: n) bounded concurrency preserving output order and fail-fast cancellation",
            spec_ref="LANGUAGE.md §8, SCOPE.md",
            required_checks=("differential_t0_js", "emitted_js"),
            tests=("tests/conformance/p3_async_parallel_limit.exp",),
        ),
        FeatureSpec(
            id="p3.async.semaphore",
            phase=3,
            area="concurrency",
            title="Semaphore.new(n) and gate.hold do ... end with guaranteed permit release across failure and cancellation",
            spec_ref="LANGUAGE.md §8, SCOPE.md",
            required_checks=("differential_t0_js", "emitted_js"),
            tests=("tests/conformance/p3_async_semaphore.exp",),
        ),
        FeatureSpec(
            id="p3.async.channel",
            phase=3,
            area="concurrency",
            title="Unbounded and bounded Channel with send, receive, close, each, and for x in ch iteration",
            spec_ref="LANGUAGE.md §8, §4, SCOPE.md",
            required_checks=("differential_t0_js", "emitted_js"),
            tests=("tests/conformance/p3_async_channel.exp",),
        ),
        FeatureSpec(
            id="p3.async.primitives",
            phase=3,
            area="concurrency",
            title="Async.sleep, Async.now, Async.yield, duration helpers (500.ms()), fiber.cancel(), and fiber.status()",
            spec_ref="LANGUAGE.md §8",
            required_checks=("differential_t0_js", "emitted_js"),
            tests=("tests/conformance/p3_async_primitives.exp",),
        ),
        FeatureSpec(
            id="p3.async.virtual_clock",
            phase=3,
            area="concurrency",
            title="Deterministic virtual clock in exp test advancing instantaneously to timer deadlines (Effect-TS TestClock parity)",
            spec_ref="LANGUAGE.md §8, SCOPE.md",
            required_checks=("differential_t0_js",),
            tests=("tests/conformance/p3_async_virtual_clock.exp",),
        ),
        FeatureSpec(
            id="p3.interop.extern_module_global",
            phase=3,
            area="js_interop",
            title="#extern(js, module/global/method) typed foreign bindings for browser, Node, Bun, and Deno host APIs",
            spec_ref="LANGUAGE.md §11, SCOPE.md",
            required_checks=("negative", "dts_strict", "emitted_js"),
            tests=("tests/conformance/p3_interop_extern_module_global.exp",),
        ),
        FeatureSpec(
            id="p3.interop.extern_promise_throws",
            phase=3,
            area="js_interop",
            title="#extern async: true Promise-to-Async bridging and throws: E exception-to-Fail<E> boundary mapping vs untyped defects",
            spec_ref="LANGUAGE.md §11, EXP_STYLE.md 12.8",
            required_checks=("negative", "dts_strict", "emitted_js"),
            tests=("tests/conformance/p3_interop_extern_promise_throws.exp",),
        ),
        FeatureSpec(
            id="p3.interop.dts_esm_contract",
            phase=3,
            area="js_interop",
            title="Exported Exp types/records/variants/functions emit tree-shakeable ES2022+ ESM and strict .d.ts verified by tsc --strict",
            spec_ref="LANGUAGE.md §11, EXP_STYLE.md 12.6",
            required_checks=("dts_strict", "emitted_js"),
            tests=("tests/conformance/p3_interop_dts_esm_contract.exp",),
        ),
        FeatureSpec(
            id="p6.macros.compile_time",
            phase=6,
            area="macros",
            title="Odin-powered sandboxed Wasm32 compile-time macros (#macro, phased syntax/validate/specialize expansion, hygienic imports, lockfile integrity, span-insensitive caching)",
            spec_ref="LANGUAGE.md §1, SCOPE.md Phase 6",
            required_checks=("differential_t0_js", "differential_t0_backend2"),
            tests=("tests/conformance/p3_macro_json_derive.exp",),
            language_headings=("Attributes and compile-time macros",),
        ),
        FeatureSpec(
            id="p7.ui.multi_target_framework",
            phase=7,
            area="exp_ui",
            title="External EXP UI multi-target framework (packages/exp_ui) with Signals in Services (#ui.store), Phase 2B a11y validation, Web DOM / SSR / Native C99 Aether / Headless AI debug targets",
            spec_ref="SCOPE.md Phase 7",
            required_checks=("differential_t0_js", "differential_t0_backend2"),
            tests=("tests/conformance/p3_ui_store_and_reactive.exp",),
        ),
        # --- Phase 4: Toolchain, agent workflow, incremental compiler & Effect-TS parity ---
        FeatureSpec(
            id="p4.cli.check_json_diagnostics",
            phase=4,
            area="toolchain",
            title="exp check --json with stable never-reused codes (E0001...), byte and UTF-16 spans, and structured machine-applicable edits",
            spec_ref="EXP_STYLE.md 13.1, SCOPE.md",
            required_checks=("negative", "cli"),
            tests=("tests/conformance/p4_cli_check_json_diagnostics.exp",),
        ),
        FeatureSpec(
            id="p4.cli.fix_semantics_preserving",
            phase=4,
            area="toolchain",
            title="exp fix applying machine edits (including JS/TS/Effect-TS foreign-idiom rewrites) while preserving program output",
            spec_ref="EXP_STYLE.md 13.2, SCOPE.md",
            required_checks=("differential_t0_js", "cli"),
            tests=("tests/conformance/p4_cli_fix_semantics_preserving.exp",),
        ),
        FeatureSpec(
            id="p4.cli.sig_roundtrip",
            phase=4,
            area="toolchain",
            title="exp sig emitting inferred signatures that parse and typecheck identically as explicit .exp annotations",
            spec_ref="EXP_STYLE.md 10.5, 13.3",
            required_checks=("cli",),
            tests=("tests/conformance/p4_cli_sig_roundtrip.exp",),
        ),
        FeatureSpec(
            id="p4.cli.diff_authority",
            phase=4,
            area="toolchain",
            title="exp diff reporting public signature, error-set, and effect/authority changes between revisions",
            spec_ref="EXP_STYLE.md 13.5",
            required_checks=("cli",),
            tests=("tests/conformance/p4_cli_diff_authority.exp",),
        ),
        FeatureSpec(
            id="p4.cli.fmt_canonical",
            phase=4,
            area="toolchain",
            title="exp fmt single canonical layout with zero options, idempotence, and refusal to rewrite syntactically invalid source",
            spec_ref="EXP_STYLE.md 13.4",
            required_checks=("cli", "negative"),
            tests=("tests/conformance/p4_cli_fmt_canonical.exp",),
        ),
        FeatureSpec(
            id="p4.cli.test_runner",
            phase=4,
            area="toolchain",
            title="exp test executing test(...) do ... end blocks with deterministic virtual clock and swappable test handlers",
            spec_ref="LANGUAGE.md §8, SCOPE.md",
            required_checks=("differential_t0_js", "cli"),
            tests=("tests/conformance/p4_cli_test_runner.exp",),
        ),
        FeatureSpec(
            id="p4.cli.explain_build",
            phase=4,
            area="toolchain",
            title="exp explain <code> diagnostic documentation and exp build multi-module output pipeline on shared compiler session",
            spec_ref="EXP_STYLE.md 13.3",
            required_checks=("cli", "dts_strict", "emitted_js"),
            tests=("tests/conformance/p4_cli_explain_build.exp",),
        ),
        FeatureSpec(
            id="p4.cli.lsp_server",
            phase=4,
            area="toolchain",
            title="exp lsp running on the shared compiler session (diagnostics, hover, completion, definition, fixes) meeting B12/B13",
            spec_ref="EXP_STYLE.md 13.3 (B12, B13)",
            required_checks=("cli", "benchmark"),
            tests=("tests/conformance/p4_cli_lsp_server.exp",),
            budget_refs=("B12", "B13"),
        ),
        FeatureSpec(
            id="p4.cli.mcp_server",
            phase=4,
            area="toolchain",
            title="exp mcp agent server running on the shared compiler session meeting B12/B13",
            spec_ref="EXP_STYLE.md 13.3 (B12, B13)",
            required_checks=("cli", "benchmark"),
            tests=("tests/conformance/p4_cli_mcp_server.exp",),
            budget_refs=("B12", "B13"),
        ),
        FeatureSpec(
            id="p4.inc.interface_hash_cutoff",
            phase=4,
            area="incremental",
            title="Per-declaration interface hashes with early cutoff; identical work counters at N and 10N modules on body-only edit (B9)",
            spec_ref="EXP_STYLE.md 3.3-3.4 (B9)",
            required_checks=("unit_odin", "benchmark"),
            tests=("tests/conformance/p4_inc_interface_hash_cutoff.exp",),
            budget_refs=("B9",),
        ),
        FeatureSpec(
            id="p4.inc.noop_rebuild",
            phase=4,
            area="incremental",
            title="No-op rebuild executes 0 lex/parse/infer/codegen work counters in <= 2 ms (B10)",
            spec_ref="EXP_STYLE.md 3.2 (B10)",
            required_checks=("unit_odin", "benchmark"),
            tests=("tests/conformance/p4_inc_noop_rebuild.exp",),
            budget_refs=("B10",),
        ),
        FeatureSpec(
            id="p4.inc.reachability_dce",
            phase=4,
            area="incremental",
            title="Reachability pruning: unused stdlib/prelude declarations, dead handlers, and unreached helpers are never inferred or emitted",
            spec_ref="EXP_STYLE.md 3.5, 3.9",
            required_checks=("emitted_js", "unit_odin"),
            tests=("tests/conformance/p4_inc_reachability_dce.exp",),
        ),
        FeatureSpec(
            id="p4.inc.memory_bounds_limits",
            phase=4,
            area="incremental",
            title="Four-class explicit arenas, zero implicit hot-path allocations, bounded recursion/unification exhaustion diagnostics, and B11/B12 budgets",
            spec_ref="EXP_STYLE.md §4, §5, §7 (B11, B12)",
            required_checks=("unit_odin", "negative", "benchmark"),
            tests=("tests/conformance/p4_inc_memory_bounds_limits.exp",),
            budget_refs=("B11", "B12"),
        ),
        FeatureSpec(
            id="p4.verify.differential_fuzzer",
            phase=4,
            area="verification",
            title="Type-directed random well-typed effectful program fuzzer comparing T0 vs JS on pinned V8 (Node) and JSC (Bun)",
            spec_ref="EXP_STYLE.md §18",
            required_checks=("differential_t0_js",),
            tests=("tests/conformance/p4_verify_differential_fuzzer.exp",),
        ),
        FeatureSpec(
            id="p4.verify.adversarial_fuzzer",
            phase=4,
            area="verification",
            title="Adversarial malformed-input fuzzing of lexer, parser, checker, formatter, and emitter asserting structured diagnostics and zero crashes",
            spec_ref="EXP_STYLE.md 7.2, 8.6, §18",
            required_checks=("negative", "unit_odin"),
            tests=("tests/conformance/p4_verify_adversarial_fuzzer.exp",),
        ),
        FeatureSpec(
            id="p4.parity.effect_ts_benchmarks",
            phase=4,
            area="effect_ts_parity",
            title="End-to-end Effect-TS parity workloads (DI layers, typed errors, structured concurrency, scopes, retry/timeout) meeting B5, B8, B14",
            spec_ref="SCOPE.md, EXP_STYLE.md §2 (B5, B8, B14)",
            required_checks=("differential_t0_js", "dts_strict", "emitted_js", "benchmark"),
            tests=("tests/conformance/p4_parity_effect_ts_benchmarks.exp",),
            budget_refs=("B5", "B8", "B14"),
        ),
        # --- Phase 5: Interchangeable backend proof ---
        FeatureSpec(
            id="p5.backend.interface_contract",
            phase=5,
            area="second_backend",
            title="Second backend (target confirmed by owner) consuming unchanged verified Core IR through the explicit backend interface",
            spec_ref="SCOPE.md Phase 5, EXP_STYLE.md 11.3, §15",
            required_checks=("differential_t0_backend2",),
            tests=("tests/conformance/p5_backend_interface_contract.exp",),
        ),
        FeatureSpec(
            id="p5.backend.zero_js_leakage",
            phase=5,
            area="second_backend",
            title="Proof that frontend and Core IR contain zero JavaScript-specific quirks or target leakage",
            spec_ref="SCOPE.md Phase 5, EXP_STYLE.md 11.5, 15.5",
            required_checks=("unit_odin", "differential_t0_backend2"),
            tests=("tests/conformance/p5_backend_zero_js_leakage.exp",),
        ),
        FeatureSpec(
            id="p5.backend.differential_parity",
            phase=5,
            area="second_backend",
            title="Three-way differential parity across T0, JavaScript backend, and second backend (values, stdout, errors, LIFO cleanup, defects)",
            spec_ref="SCOPE.md Phase 5, EXP_STYLE.md 11.6, 15.1",
            required_checks=("differential_t0_js", "differential_t0_backend2"),
            tests=("tests/conformance/p5_backend_differential_parity.exp",),
        ),
        FeatureSpec(
            id="p5.backend.effects_cleanup_lowering",
            phase=5,
            area="second_backend",
            title="Second backend lowering for algebraic effects, Fail<E>, affine/defer LIFO cleanup, and exact 64-bit trapping Int semantics",
            spec_ref="SCOPE.md Phase 5, EXP_STYLE.md 15.1-15.2",
            required_checks=("differential_t0_backend2",),
            tests=("tests/conformance/p5_backend_effects_cleanup_lowering.exp",),
        ),
    ]


def validate_spec_coverage(catalog: list[FeatureSpec]) -> None:
    sections, subsections = parse_language_headings(LANGUAGE_DOC)
    budgets = parse_style_budgets(STYLE_DOC)
    phases = parse_scope_phases(SCOPE_DOC)

    seen_ids: set[str] = set()
    for feat in catalog:
        if feat.id in seen_ids:
            raise ValueError(f"Duplicate feature id: {feat.id}")
        seen_ids.add(feat.id)

    covered_sections: set[int] = set()
    covered_subsections: set[str] = set()
    covered_budgets: set[str] = set()
    covered_phases: set[int] = set()

    for feat in catalog:
        covered_phases.add(feat.phase)
        covered_subsections.update(feat.language_headings)
        covered_budgets.update(feat.budget_refs)
        for m in re.finditer(r"§(\d+)", feat.spec_ref):
            if "LANGUAGE.md" in feat.spec_ref:
                covered_sections.add(int(m.group(1)))

    missing_sections = [s for s, _ in sections if s not in covered_sections]
    if missing_sections:
        raise ValueError(f"LANGUAGE.md sections missing from feature catalog: {missing_sections}")

    missing_subsections = [
        f"§{sec} {title}"
        for sec, title in subsections
        if title not in covered_subsections
    ]
    if missing_subsections:
        raise ValueError(
            f"LANGUAGE.md subsections missing from feature catalog: {missing_subsections}"
        )

    required_js_budgets = {f"B{i}" for i in range(1, 8)}
    missing_budgets = sorted((required_js_budgets & budgets) - covered_budgets)
    if missing_budgets:
        raise ValueError(f"EXP_STYLE.md lowering budgets missing from catalog: {missing_budgets}")

    missing_phases = [p for p in phases if p not in covered_phases]
    if missing_phases:
        raise ValueError(f"SCOPE.md phases missing from feature catalog: {missing_phases}")


def compute_summary(features: list[dict]) -> dict:
    def empty_counts() -> dict[str, int]:
        return {
            "total": 0,
            "passing": 0,
            "failing": 0,
            "not_started": 0,
            "excluded": 0,
        }

    status_key = {
        "passing": "passing",
        "failing": "failing",
        "not started": "not_started",
        "excluded": "excluded",
    }

    overall = empty_counts()
    by_phase: dict[str, dict[str, int]] = {}

    for feat in features:
        phase_str = str(feat["phase"])
        if phase_str not in by_phase:
            by_phase[phase_str] = empty_counts()
        key = status_key.get(feat["status"], "not_started")
        overall["total"] += 1
        overall[key] += 1
        by_phase[phase_str]["total"] += 1
        by_phase[phase_str][key] += 1

    ordered_by_phase = {k: by_phase[k] for k in sorted(by_phase, key=int)}
    return {
        **overall,
        "by_phase": ordered_by_phase,
    }


def apply_results(
    features: list[dict],
    results_data: dict,
    existing_statuses: dict[str, str],
) -> None:
    partial = bool(results_data.get("partial", False))
    test_map: dict[str, dict] = results_data.get("tests", {})

    tagged_by_feature: dict[str, list[str]] = {}
    for test_path, info in test_map.items():
        for fid in info.get("features", []):
            tagged_by_feature.setdefault(fid, []).append(test_path)

    for feat in features:
        fid = feat["id"]
        prev_status = existing_statuses.get(fid, "not started")
        if prev_status == "excluded":
            feat["status"] = "excluded"
            continue

        declared_tests = list(feat["tests"])
        extra_tests = [t for t in sorted(tagged_by_feature.get(fid, [])) if t not in declared_tests]
        all_tests = declared_tests + extra_tests

        ran_statuses = [test_map[t]["status"] for t in all_tests if t in test_map]
        if any(s != "pass" for s in ran_statuses):
            feat["status"] = "failing"
            continue

        declared_exist = bool(declared_tests) and all((REPO_ROOT / t).is_file() for t in declared_tests)
        declared_all_passed = declared_exist and all(
            t in test_map and test_map[t]["status"] == "pass" for t in declared_tests
        )

        if declared_all_passed:
            feat["status"] = "passing"
        elif not declared_tests and ran_statuses and all(s == "pass" for s in ran_statuses):
            feat["status"] = "passing"
        elif partial and not ran_statuses:
            feat["status"] = prev_status
        else:
            feat["status"] = "not started"


def generate_document(
    results_path: Path | None = None,
    existing_path: Path | None = None,
) -> dict:
    catalog = build_feature_catalog()
    validate_spec_coverage(catalog)

    existing_statuses: dict[str, str] = {}
    if existing_path and existing_path.is_file():
        try:
            old_data = json.loads(existing_path.read_text(encoding="utf-8"))
            for item in old_data.get("features", []):
                if "id" in item and "status" in item:
                    existing_statuses[item["id"]] = item["status"]
        except json.JSONDecodeError:
            pass

    sorted_catalog = sorted(catalog, key=lambda f: (f.phase, f.id))
    features = [
        {
            "id": f.id,
            "phase": f.phase,
            "area": f.area,
            "title": f.title,
            "spec_ref": f.spec_ref,
            "required_checks": list(f.required_checks),
            "tests": list(f.tests),
            "status": "not started",
        }
        for f in sorted_catalog
    ]

    if results_path is not None:
        results_data = json.loads(results_path.read_text(encoding="utf-8"))
        apply_results(features, results_data, existing_statuses)

    return {
        "generated_by": "tools/gen_features.py",
        "summary": compute_summary(features),
        "features": features,
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Generate or update Exp features.json")
    parser.add_argument(
        "--output",
        type=Path,
        default=DEFAULT_OUTPUT,
        help="Path to write features.json (default: repo root features.json)",
    )
    parser.add_argument(
        "--update-from",
        type=Path,
        default=None,
        help="Path to test results JSON to compute feature pass/fail status",
    )
    parser.add_argument(
        "--check",
        action="store_true",
        help="Verify existing features.json matches regenerated catalog without writing",
    )
    args = parser.parse_args(argv)

    doc = generate_document(
        results_path=args.update_from,
        existing_path=args.output if args.update_from is not None else None,
    )
    serialized = json.dumps(doc, indent=2, ensure_ascii=False) + "\n"

    if args.check:
        if not args.output.is_file() or args.output.read_text(encoding="utf-8") != serialized:
            print(f"{args.output}: out of date; run python3 tools/gen_features.py", file=sys.stderr)
            return 1
        return 0

    args.output.write_text(serialized, encoding="utf-8")
    summary = doc["summary"]
    print(
        f"Wrote {args.output}: {summary['total']} features "
        f"(passing={summary['passing']}, failing={summary['failing']}, "
        f"not_started={summary['not_started']}, excluded={summary['excluded']})"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
