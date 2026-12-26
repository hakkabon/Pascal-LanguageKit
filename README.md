# Pascal LanguageKit

An external language kit used to validate the Incremental Parsing platform with
a language developed independently of PL/0.

**Changing this kit? Start with the [authoring guide and maintenance review](Docs/Authoring.md).**
It maps language changes to files and links the generic language-kit roadmap.
The [architecture verdict](Docs/ArchitectureVerdict.md) records the current
correctness, reuse and maintenance assessment.

The current grammar is a compact but substantial Pascal core. It includes
constants and types, arrays, records, sets, files and pointers, variables,
procedures and functions, structured statements, designators, sets and
expressions. It is intentionally not presented as complete ISO 7185 Pascal.

The profile also recognizes `string[N]` short-string types and formatted actual
arguments (`value:width[:precision]`), plus optional `else` default branches
in case statements. `string` is an authored type keyword;
length bounds and formatting argument types are not semantically checked yet.
Declaration sections precede routine declarations. See the
[reported regression examples](Examples/Regression/README.md) for complete
programs and a corrected declaration-order example.


## Single-source pipeline

`Sources/PascalLanguage/Resources/Pascal.grammar` is compiled through
`Grammar.compile(source:)`, sharing notation parsing, diagnostics and EBNF lowering
with PL/0. Grammar's `tokenNameGrammar()` owns token-name production projection
and runtime conversion; Pascal retains its own token-usage checks and artifact
identity. The existing `PascalProductionDefinition` and
`PascalGrammarSymbolDefinition` names alias the shared values, preserving their
Codable shape. One immutable configuration supplies both public views and parsers.
Its ordered `LexicalSpecification` is executed by `GrammarDrivenLexer`, and the
lowered productions are consumed by the ecosystem Earley parser. The kit does
not contain another grammar reader, scanner, regular-expression table, or
restart-and-converge implementation.

Pascal keywords use the shared readable form:

```text
keyword PROGRAM = insensitive("program");
token IDENTIFIER = /[A-Za-z_][A-Za-z0-9_]*/;
symbol ASSIGN = ":=";
trivia BRACE_COMMENT = blockComment("{", "}");
```

The artifact validates its start symbol, every production terminal, duplicate
rules, and unused significant lexical rules during package initialization.

The provider adopts `Language-Tooling` directly. Its semantic trial projects
program, constant, type, variable, parameter, procedure, and function declarations
from named grammar roles and mapped native syntax. Routine scopes support nested declarations, outer-name capture,
case-insensitive shadowing, and scope-local duplicate diagnostics. The shared
tooling index now drives symbol-aware completion, definition, references, hover, and semantic
tokens, while stable lexer identities publish incremental binding reuse.
Its tokens, source ranges, diagnostics, and recovery projection now use the
canonical Incremental-Parsing and Parser contracts; the kit does not define a
second consumer-facing diagnostic or range model.

## Products

- `PascalLanguage`: compiled artifact, lossless lexer, incremental tokenizer,
  generalized parser, document session and unified language provider.
- `PascalConformance`: accepted, rejected and mutation fixtures.
- `PascalFrontendConformance`: portable observation reports and the Phase 19
  product campaign.

## Current limitations

- Accepted edits resume Earley-Parser's native live chart using stable Pascal
  token identities. Diagnostic and generalized-recovery searches deliberately
  use a clean fallback when the live recognizer cannot accept the input.
- Syntax recovery performs a deterministic, bounded minimum-edit search through
  the shared `Parser` facility. Successful repairs are reparsed by Earley and
  therefore retain a real BSR/SPPF plus portable insert/delete evidence. The
  trial does not yet project that forest into a Pascal-specific typed CST.
- The semantic projection supports file and nested routine scopes with value
  and `var` parameters. Enumeration members, bindings inside
  higher-order parameter signatures, predefined environments, declaration-order
  validation, type checking, formatting, compilation, execution, and rename UI
  remain future Pascal-owned work. Fixed record fields support definition,
  references, hover and semantic tokens through the shared index; aliases,
  inline/nested records and record-typed parameters are included. Variant arms,
  `with` bindings are excluded. Array indexing and explicit
  pointer dereferencing now carry the receiver shape through field chains;
  index types/bounds, allocation and pointer safety are not checked.
  Field bindings can use successfully recovered forests through shared Parser
  source mapping. Unrecoverable/lexical failures still clear them. Unresolved
  names are not diagnosed yet.
- The grammar is a practical core and still requires conformance work before it
  can claim a specific Pascal standard.

Run the validation suite with:

```sh
swift test
```

## Scoped tooling trial

`PascalConformanceCorpus.scopedTooling` is an accepted program with a global
`count`, an `Outer(value)` procedure that declares its own `count`, a nested
`Inner(delta)` procedure that captures the local `count`, and a sibling
procedure that uses the global `count`. It is included in the common corpus
and the v4 product campaign.

Use `PascalProviderSession` to analyze the example, then request completion,
definition, references, hover, or semantic tokens through the same
`LanguageToolingSession` interface used by other kits. Inside `Inner`, both
parameters and the local `count` are visible. At the main program body, routine
locals and parameters are absent from completion.

The semantic projection derives declaration and scope boundaries from grammar
roles; syntax recognition, repair search, completed-fragment extraction and
native chart reuse stay in Earley. It
also tolerates incomplete routine bodies and a missing heading semicolon.
Queries and shadowing use the shared `ToolingSemanticIndex`. No editor or
parser infrastructure is introduced into the kit.

The binding model is recomputed on each analysis. Reuse metrics describe retained
symbol and binding identities, not avoided semantic computation. An unchanged
reference whose declaration or role changes is counted as rebuilt. Tests compare
edited bindings and semantic tokens with fresh analysis, including shadowing
edits and UTF-16 range relocation.

Run only the new tooling checks with `swift test --filter PascalScopeTests`, or
run `swift test` for the conformance corpus and measured campaign as well.

## Editor adoption and grammar maintenance trial

ModEdit's Pascal adapter uses this provider directly for highlighting,
completion, navigation and repair application. Concrete literal repairs carry
the grammar's spelling, required keyword spacing and a diagnostic link. Hosts
apply ordinary source replacements, including zero-width insertions; they do
not maintain Pascal terminal-name tables. Recovery ranges come from the
engine's original-source diagnostics, rather than indexing an already-mutated
recovery token stream.

`PascalAuthoringTrialTests` checks repair replay with UTF-16 offsets, renamed
terminals and changed keyword spelling. Empty parameter lists are now part of
the bundled profile, in both procedure/function declarations and calls.
`PascalEmptyParameterListTests` covers legacy bare forms, higher-order signatures,
malformed lists, recovery and incremental/fresh binding agreement. The extension
reuses the existing lexer, parser and semantic implementation without runtime
Swift changes. It adds syntax support, not argument-count or type checking.

## Record-field maintenance trial

`PascalRecordProjection` reads rule boundaries from Earley's existing portable
forest. It maps declaration types to record identities, follows scoped type
aliases with a cycle guard, and binds explicit field selectors by receiver type.
Two records may share a field name without sharing a symbol. The existing
`ToolingSemanticIndex` implements definition, references and hover unchanged.
No grammar productions, lexical rules or token-walking declaration logic were
added for this feature. This projection depends on stable semantic rule names
such as `record_section` and `component_selector`; renaming those roles requires
updating the projection. Syntax punctuation is not restated as parser code.

This remains a bounded navigation model, not a Pascal type checker. Repaired
forest extents belong to the repaired token stream and are translated by the
shared Parser source map; only surviving original tokens supply identities. Alias cycles, ambiguous or duplicate field names,
and unsupported selectors return no field target. The semantic projection is
recomputed on analysis; retained binding identities are not computational reuse.

### Navigation while recovering

Earley supplies `ParseRecoverySourceMap` with a recovered forest. The projection
maps every declaration name, field selector and type annotation back to its
original token before querying semantics. Inserted punctuation can shape the
parse but cannot invent a symbol. Mapped declaration envelopes also bound the
existing tolerant declaration walk, so a missing record `end` does not swallow
subsequent variables. No repaired-token scanner or second declaration parser is
added. Repairs, diagnostics and navigation share the same original coordinates.

The existing two-edit/2,000-state recovery budget is unchanged. Navigation is
available only where that search produces usable, unambiguous syntax with real
names and known receiver bindings. Lexical errors, budget exhaustion and
unsupported type/selector forms still yield no field target; previous targets
are never retained as a fallback. Recovered bindings describe the chosen repair,
not a guarantee of the author's intended program.

## Grammar-driven ordinary scopes

The Step 2 candidate removes the ordinary declaration token walk. The authored
grammar names program/routine introductions, value-parameter names and routine
parameter names. Declarations, duplicate checks, nested scope parentage and
closed routine boundaries are projected from these roles. Record and ordinary
projections share `PascalSyntax` for forest traversal and original-source mapping.

When bounded recovery cannot complete a document, Earley's `availableSyntax`
returns requested completed grammar islands up to the first error or EOF. A
real routine introduction can retain a provisional scope through EOF. Partial
optional signatures need an enclosing completed parameter-list witness before
their end is trusted; otherwise nested signature names stay hidden. This uses
one extra clean native prefix pass on rejected syntax, not a second recognizer.
Lexer errors bound ordinary evidence to the recognized source prefix. Partial islands preserve ordinary
scopes but do not authorize record navigation after unrecoverable syntax.

The grammar's semantic role names are now an explicit authoring contract. A
terminal-renaming trial verifies that changing declaration and block terminal
names needs no Swift scope update. Recognition of the language profile is
unchanged by factoring the eleven role rules. The implementation uses the new
additive API in Earley-Parser 0.10.4; its minimum is declared in Package.swift.

## Typed-access navigation trial

The existing record projection also follows `items[i].Value`, `node^.Value`,
multidimensional/nested arrays and mixed chains such as `pointers[i]^.Next^.Value`
or `pointerToArray^[i].Value`. Named targets stay lazy, so forward and recursive
record pointers do not require eager type expansion. Alias lookup still uses the
type annotation's declaration scope, with cycle detection.

`index_selector`, `field_selector` and `dereference_selector` are grammar roles;
there is no source-text selector parser. Each index expression consumes one
array dimension; grouped `[i,j]` and successive `[i][j]` selectors use the same
transition. A wrong selector kind, too many/few indices before a field, unknown
receiver or alias cycle produces no field target. This is navigation policy,
not index-expression checking, bounds checking, nil analysis or execution.
Variant arms and `with` binding remain separate work.


### Receiver-aware member completion

The existing provider completion API now suggests only the record fields of an
explicit receiver: `item.`, `items[i].`, `node^.`, and mixed selector chains.
Partial names such as `node^.Va` use the same policy. Aliases and parameter types
resolve in their declaration scope. Invalid or unresolved receivers return no
member candidates; ordinary lexical completion remains available elsewhere.

The query consumes native Earley prefix fragments and shares the field-navigation
projection. It performs a fresh prefix recognition when completion is requested;
it does not claim incremental completion work or a complete Pascal type checker.
Earlier syntax errors can prevent a trustworthy receiver witness.


### Narrow semantic diagnostic trial

On clean, unambiguous syntax, an explicit unknown field such as `item.Missing`
on a known fixed record produces a source-ranged error. This reuses field
navigation's alias, array and pointer policy. Recovery, duplicate declarations,
variant records and unknown receiver types suppress the check. No spelling guess
is applied automatically. Select the unknown name and invoke member completion
to choose an actual field. See [the maintenance guide](Docs/AuthoringHistory.md#step-5-a-bounded-semantic-diagnostic)
for the deliberately conservative limits and measured code budget.


### Read-only native syntax inspection

After analyzing source, `PascalProviderSession.inspectSyntax()` returns Parser's
shared `ParseSyntaxInspection` when a native forest is available. It uses the
same accepted/recovered/fragment analysis as diagnostics and bindings, rather
than another parse. Projection is lazy and cached until the next analysis.
Coverage distinguishes complete, recovered and partial syntax; original UTF-16
ranges and real token spellings use the parser-owned source map. Grammar's
generated-rule metadata hides lowering helpers without label heuristics. Empty grammar
productions are distinct from missing recovery tokens. The API is available in
Pascal 0.10.7 with Parser 0.12.3, through normal public package dependencies.

Semantic models retain their shared navigation index; see
[semantic query ownership](Docs/SemanticQueries.md).

Lexical reuse evidence is projected by Lexer's
`RestartAndConvergeMetrics.incrementalEvidence`. Prefix/suffix counts, generated
tokens and full/incremental strategy labels therefore have one shared owner.
The kit retains its existing public evidence accessors.

Typed parser input delegates to Lexer's `TypedTokenStream`. The kit retains
its EOF and invalid-token policies and terminal naming; Lexer validates UTF-16
spans and projects parser source ranges. No language-specific parser recognizes
source text inside this adapter.

Token-name consolidation requires Grammar **0.9.3**. Until publication, candidate
validation uses an ignored SwiftPM edit of Grammar; public manifests keep GitHub
dependencies. ModEdit is unchanged.
