export interface DiagnosticDoc {
  code: string;
  name: string;
  severity: "error" | "warning";
  category:
    | "Lexical"
    | "Syntax"
    | "Limits"
    | "Resolution"
    | "Type"
    | "Effect & Linearity"
    | "Traits & Proofs"
    | "Warnings";
  summary: string;
}

export const DIAGNOSTIC_CATALOG: DiagnosticDoc[] = [
  { code: "E0001", name: "InvalidCharacter", severity: "error", category: "Lexical", summary: "Unexpected character outside strings or comments." },
  { code: "E0002", name: "UnterminatedString", severity: "error", category: "Lexical", summary: "Double-quoted string literal reaches end of line or file without closing quote." },
  { code: "E0003", name: "UnterminatedRawString", severity: "error", category: "Lexical", summary: "Multi-line raw string ('''...''') is missing its closing delimiter." },
  { code: "E0004", name: "InvalidEscapeSequence", severity: "error", category: "Lexical", summary: "Unknown escape sequence inside a string literal." },
  { code: "E0005", name: "InvalidUnicodeEscape", severity: "error", category: "Lexical", summary: "Malformed \\u{...} scalar escape (must be 1 to 6 hex digits and a valid Unicode scalar)." },
  { code: "E0006", name: "InvalidNumberLiteral", severity: "error", category: "Lexical", summary: "Invalid digit or underscore placement in a numeric literal." },
  { code: "E0007", name: "IntegerLiteralOverflow", severity: "error", category: "Lexical", summary: "Decimal integer literal exceeds signed 64-bit Int range." },
  { code: "E0008", name: "InvalidFloatLiteral", severity: "error", category: "Lexical", summary: "Malformed float literal (.5 and 5. are disallowed so method calls parse unambiguously)." },
  { code: "E0009", name: "InvalidFormatSpec", severity: "error", category: "Lexical", summary: "Invalid compile-time format specifier in string interpolation ({val:spec})." },
  { code: "E0010", name: "InvalidUtf8Sequence", severity: "error", category: "Lexical", summary: "Source file contains invalid UTF-8 byte sequences." },
  { code: "E0011", name: "UnexpectedToken", severity: "error", category: "Syntax", summary: "Token does not match the expected grammatical construct." },
  { code: "E0012", name: "ExpectedExpression", severity: "error", category: "Syntax", summary: "Expected an expression in this position." },
  { code: "E0013", name: "ExpectedPattern", severity: "error", category: "Syntax", summary: "Expected a valid pattern in match arm, binding, or loop binder." },
  { code: "E0014", name: "ExpectedType", severity: "error", category: "Syntax", summary: "Expected a type expression after ':' or '->'." },
  { code: "E0015", name: "ExpectedIdentifier", severity: "error", category: "Syntax", summary: "Expected an identifier name." },
  { code: "E0016", name: "ExpectedEndKeyword", severity: "error", category: "Syntax", summary: "Block or declaration is missing its closing 'end' keyword." },
  { code: "E0017", name: "ExpectedClosingDelimiter", severity: "error", category: "Syntax", summary: "Unclosed '(', '[', or '{' delimiter." },
  { code: "E0018", name: "InvalidAssignmentTarget", severity: "error", category: "Syntax", summary: "Left-hand side of '=' is not a valid local, field, index, or irrefutable pattern." },
  { code: "E0019", name: "InvalidAttribute", severity: "error", category: "Syntax", summary: "Unknown or malformed declaration attribute (#tail, #inline_blocks, #extern)." },
  { code: "E0020", name: "InvalidImportDeclaration", severity: "error", category: "Syntax", summary: "Malformed static module import directive." },
  { code: "E0021", name: "InvalidTopLevelItem", severity: "error", category: "Syntax", summary: "Declaration or statement is not allowed at module top level." },
  { code: "E0022", name: "MissingHandlerTarget", severity: "error", category: "Syntax", summary: "Handler declaration must specify ': EffectName'." },
  { code: "E0023", name: "MaxSourceSizeExceeded", severity: "error", category: "Limits", summary: "Input source file exceeds the compiler's bounded memory limit." },
  { code: "E0024", name: "MaxTokensExceeded", severity: "error", category: "Limits", summary: "Token buffer reached configured capacity bound." },
  { code: "E0025", name: "MaxAstNodesExceeded", severity: "error", category: "Limits", summary: "AST pool reached configured capacity bound." },
  { code: "E0026", name: "MaxNestingDepthExceeded", severity: "error", category: "Limits", summary: "Expression or type nesting exceeded explicit stack depth limit." },
  { code: "E0027", name: "MaxUnificationStepsExceeded", severity: "error", category: "Limits", summary: "Type or row unification exceeded deterministic step budget." },
  { code: "E0028", name: "MaxCapacityExceeded", severity: "error", category: "Limits", summary: "Internal compiler arena or table capacity limit reached." },
  { code: "E0029", name: "UnresolvedName", severity: "error", category: "Resolution", summary: "Value, function, or module identifier not found in lexical scope." },
  { code: "E0030", name: "UnresolvedType", severity: "error", category: "Resolution", summary: "Type or trait name is not in scope." },
  { code: "E0031", name: "UnresolvedEffect", severity: "error", category: "Resolution", summary: "Effect name is not declared or imported." },
  { code: "E0032", name: "AmbiguousConstructor", severity: "error", category: "Resolution", summary: "Bare constructor matches multiple variant types; qualify as Type.Ctor." },
  { code: "E0033", name: "DuplicateDefinition", severity: "error", category: "Resolution", summary: "Symbol is already declared in the same scope." },
  { code: "E0034", name: "VariableShadowing", severity: "error", category: "Resolution", summary: "Local shadowing is forbidden in Exp (assign without re-declaring, or rename)." },
  { code: "E0035", name: "UnusedVariable", severity: "error", category: "Resolution", summary: "Declared local variable is never read (prefix with '_' or assign to '_')." },
  { code: "E0036", name: "ReassignTopLevelBinding", severity: "error", category: "Resolution", summary: "Top-level bindings are pure immutable constants and cannot be reassigned." },
  { code: "E0037", name: "RefutableAssignmentPattern", severity: "error", category: "Type", summary: "Refutable pattern (e.g., Some(x)) cannot appear on '='; use 'match'." },
  { code: "E0038", name: "TypeMismatch", severity: "error", category: "Type", summary: "Inferred expression type cannot unify with the expected type." },
  { code: "E0039", name: "OccursCheckFailed", severity: "error", category: "Type", summary: "Unification would construct an infinite recursive type." },
  { code: "E0040", name: "ArityMismatch", severity: "error", category: "Type", summary: "Function or constructor called with the wrong number of arguments." },
  { code: "E0041", name: "MissingRecordField", severity: "error", category: "Type", summary: "Record lacks a field required by the expected structural row type." },
  { code: "E0042", name: "DuplicateRecordField", severity: "error", category: "Type", summary: "Record literal or type declares the same field name twice." },
  { code: "E0043", name: "NonExhaustiveMatch", severity: "error", category: "Type", summary: "Maranget exhaustiveness check found unhandled constructor or value cases." },
  { code: "E0044", name: "OrPatternBinderMismatch", severity: "error", category: "Type", summary: "Branches of an or-pattern (A | B) must bind identical variable names and types." },
  { code: "E0045", name: "ConstantOverflow", severity: "error", category: "Type", summary: "Compile-time 64-bit integer constant folding overflowed; use wrapping +% / -% / *%." },
  { code: "E0046", name: "UnhandledEffect", severity: "error", category: "Effect & Linearity", summary: "Effect performed by body is not handled or declared in the function's effect row." },
  { code: "E0047", name: "EscapedScopedCapability", severity: "error", category: "Effect & Linearity", summary: "Second-class scoped-control capability cannot be captured by an escaping closure." },
  { code: "E0048", name: "ClosureAssignsOuterLocal", severity: "error", category: "Effect & Linearity", summary: "First-class escaping closure cannot reassign an enclosing local; use Ref<T> or mut struct fields." },
  { code: "E0049", name: "MultiShotAffineViolation", severity: "error", category: "Effect & Linearity", summary: "Multi-shot handler cannot handle an E1 computation with a live affine resource." },
  { code: "E0050", name: "AffineValueUsedTwice", severity: "error", category: "Effect & Linearity", summary: "Affine resource value was moved more than once." },
  { code: "E0051", name: "HandlerDependencyCycle", severity: "error", category: "Effect & Linearity", summary: "Cyclic dependency detected among handlers in 'handle ... with'." },
  { code: "E0052", name: "ReturnInLambdaOrBlock", severity: "error", category: "Effect & Linearity", summary: "'return' is disallowed inside lambdas and 'do' blocks; use 'escape' for non-local exit." },
  { code: "E0053", name: "BreakOrContinueOutsideLoop", severity: "error", category: "Effect & Linearity", summary: "'break' or 'continue' used outside an enclosing loop or across a closure boundary." },
  { code: "E0054", name: "AsyncInDefer", severity: "error", category: "Effect & Linearity", summary: "Deferred cleanup cannot suspend with Async." },
  { code: "E0055", name: "InvalidExternDeclaration", severity: "error", category: "Traits & Proofs", summary: "Malformed #extern target contract or mismatched async/throws effect row." },
  { code: "E0056", name: "TraitOrphanInstance", severity: "error", category: "Traits & Proofs", summary: "Trait method must be defined in the module defining either the trait or the type." },
  { code: "E0057", name: "TraitOverlappingInstance", severity: "error", category: "Traits & Proofs", summary: "Conflicting coherent trait implementation for the same nominal type." },
  { code: "E0058", name: "MissingTraitInstance", severity: "error", category: "Traits & Proofs", summary: "Type does not satisfy the required trait constraint (e.g., Show, Eq, Ord)." },
  { code: "E0059", name: "TailCallProofFailed", severity: "error", category: "Traits & Proofs", summary: "#tail function contains a non-tail call (or active defer/affine close breaks tail position)." },
  { code: "E0060", name: "InlineBlocksProofFailed", severity: "error", category: "Traits & Proofs", summary: "#inline_blocks function contains a combinator call that could allocate a closure." },
  { code: "W0001", name: "UnusedHandler", severity: "warning", category: "Warnings", summary: "Installed handler covers an effect never performed by the handled expression." },
  { code: "W0002", name: "UnusedImport", severity: "warning", category: "Warnings", summary: "Imported module or symbol is never referenced in this file." },
  { code: "W0003", name: "UnreachablePatternArm", severity: "warning", category: "Warnings", summary: "Match or handler arm is subsumed by earlier patterns and can never execute." },
  { code: "W0004", name: "UnreachableCode", severity: "warning", category: "Warnings", summary: "Statements follow a diverging expression (return, break, continue, fail, or panic)." },
  { code: "W0005", name: "RedundantTypeAnnotation", severity: "warning", category: "Warnings", summary: "Explicit type annotation duplicates the exact type inferred by the compiler." },
  { code: "W0006", name: "UnusedFunction", severity: "warning", category: "Warnings", summary: "Private function is never called anywhere in the module." },
  { code: "W0007", name: "UnusedType", severity: "warning", category: "Warnings", summary: "Private type, struct, or enum declaration is never referenced." },
  { code: "W0008", name: "UnusedEffectHandlerClause", severity: "warning", category: "Warnings", summary: "Handler clause handles an operation or error constructor never raised in scope." },
  { code: "W0009", name: "DeprecatedConstruct", severity: "warning", category: "Warnings", summary: "Legacy syntax construct that has a canonical modern form via exp fix." },
  { code: "W0010", name: "ForeignIdiomRewrite", severity: "warning", category: "Warnings", summary: "Foreign JS, TS, or Effect-TS idiom detected with a machine-applicable exp fix edit." },
];
