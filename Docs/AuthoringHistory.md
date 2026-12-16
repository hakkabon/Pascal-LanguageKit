# Historical Pascal authoring increments

These notes record implementation steps and measurements at their original
versions. Start with the [current author guide](Authoring.md) for today's
supported profile and file ownership. The [architecture verdict](ArchitectureVerdict.md)
records the trial's current conclusions and remaining conditions.

# Authoring and maintaining the Pascal kit

Start here when changing Pascal. The supported language is a compact core, not
a claim of ISO/Free Pascal completeness. Its grammar and lexical rules have one
owner: [Pascal.grammar](../Sources/PascalLanguage/Resources/Pascal.grammar).

The reusable roadmap is in the sibling Incremental-Parsing checkout:
[language-kit authoring guide](../../Incremental-Parsing/Docs/LanguageKitAuthoringGuide.md).
That link is for the coordinated workspace. In an isolated checkout, use
`Incremental-Parsing/Docs/LanguageKitAuthoringGuide.md` in that project's source.
This guide is the worked Pascal file map and review, rather than a second copy
of the generic roadmap.

## Read in this order

1. Read the grammar and [conformance examples](../Sources/PascalConformance).
   They define the profile and examples an author can actually try.
2. Read [PascalLanguageProvider.swift](../Sources/PascalLanguage/PascalLanguageProvider.swift)
   for the services visible to editors and tools. The provider translates shared
   contracts; it does not recognize Pascal syntax.
3. For a binding change, read [PascalSemantics.swift](../Sources/PascalLanguage/PascalSemantics.swift),
   then the grammar-role declaration index or record projection relevant to the change.
4. Read the kit/lexer/parser adapters only when changing the artifact or runtime
   boundary. Ordinary grammar edits should not require scanner or parser work.

## What to edit

| Change | Primary files | Validation |
| --- | --- | --- |
| Add a keyword, literal, comment form or production | `Resources/Pascal.grammar`, conformance examples | Accepted/rejected corpus, lexical losslessness, incremental/fresh comparison |
| Change an existing syntactic form while keeping its semantic role | Grammar, a dialect test in `PascalAuthoringTrialTests` or `PascalRecordNavigationTests` | Recognition and existing binding queries still agree; no punctuation recognizer is added |
| Add a declaration/scope rule | Semantic roles in `Pascal.grammar`, `PascalDeclarationIndex.swift`, scope tests | Shadowing, duplicates, routine boundaries and incomplete-document visibility |
| Add a receiver/type/field rule | `PascalRecordProjection.swift`, semantic tests | Real-source definition/reference targets, aliases, ambiguity and unresolved cases |
| Change repair preference or literal spelling policy | `pascalRecoveryCandidates` in `PascalParser.swift`, `PascalRecovery.swift` | Repairs link to diagnostics and apply to original source; terminal identity/spelling comes from the grammar |
| Change token classification | The single `providerTokens` path in `PascalLanguageProvider.swift` | Editor tokens and encoded semantic tokens agree, including multiline/Unicode input |
| Change the public token representation | `PascalLexer.swift` and the callers of that public API | Treat as an intentional compatibility change; scanner/restart logic remains in Lexer |
| Change engine selection or native parser lifecycle | `PascalParser.swift` | Live, recovered, rejected and reset behavior; source mapping and reuse evidence |

Empty declaration/call parameter lists are now supported by the bundled grammar,
without runtime Swift changes. The record-section separator remains an isolated
dialect test that preserves field navigation without a Swift syntax branch.
Semantic projections do depend on role names such as `record_section`, `variable`
and `component_selector`. Renaming a semantic role requires a reviewed projection
update. New lexical categories may require classification policy too; the kit
does not promise every language extension is grammar-only.

Editing the bundled grammar resource requires rebuilding the kit and relaunching
its host. This guide does not claim live Pascal grammar hot reload in ModEdit.
Grammar-mode experiments can validate syntax/examples independently; changing a
semantic role still needs the corresponding language projection and tests.

## Ownership audit and code budget

These counts are physical runtime Swift lines including comments and public
value types. Tests, grammar, documentation and metadata are reported separately.
The baseline is published Pascal-LanguageKit 0.10.1 (`30e54c4`).

| Runtime file | Before | After | Responsibility and review finding |
| --- | ---: | ---: | --- |
| `PascalLanguageKit.swift` | 194 | 194 | Grammar loading/validation, artifact DTOs and identity; mostly adapter work with strict validation/compatibility requirements |
| `PascalLexer.swift` | 195 | 172 | Public typed token/element values and one projection into shared Lexer; full and incremental paths now use the same facade |
| `PascalParser.swift` | 309 | 311 | Engine adapter, lifecycle, parse contracts and Pascal repair preference; one lowered grammar now configures live and recovery paths |
| `PascalLanguageProvider.swift` | 269 | 216 | Descriptor, queries and token classification; the duplicate semantic-token classifier is removed |
| `PascalSemantics.swift` | 184 | 184 | Binding/reference model and projection into shared `ToolingSemanticIndex` |
| `PascalDeclarationIndex.swift` | 201 | 201 | Tolerant ordinary scopes/declarations; still the main syntax/semantics maintenance risk |
| `PascalRecordProjection.swift` | 186 | 186 | Forest-driven record/type/member policy using original-source identities |
| `PascalRecovery.swift` | 66 | 66 | Grammar-derived concrete repair text, spacing and diagnostic links |
| **Total** | **1,604** | **1,530** | **74 net lines removed; no new shared runtime code** |

The eight-file runtime is still not grammar-only. Four pipeline/API files total
893 lines after consolidation; those mix public compatibility values, validation,
engine lifecycle and language policy. Calling them all Pascal semantics or all
boilerplate would be misleading. Moving them to a new package without reducing
concepts would not settle the maintenance question.

This increment removes three concrete sources of drift:

- Cold lexing constructs a fresh `PascalIncrementalTokenizer`, so both entry
  points use Lexer's `GrammarLanguageTokenizer` and the same typed projection.
  Pascal no longer maintains its own separate full-scan projection path.
- Editor tokens and semantic tokens share one classification path. Existing
  `Language-Tooling` 0.10.7 handles LSP encoding, multiline splitting and UTF-16
  widths. The package minimum now accurately names that already-public API.
- The lowered engine grammar is built once per `PascalParser`, then supplied to
  both the live session and the recovery recognizer. No parser state/recovery
  algorithm is reimplemented in the kit.

The old semantic-token path dropped multiline comments because the basic encoder
accepts single-line tokens. The shared provider encoder fixes that while retaining
the provider's declaration and field classifications. This is a small observable
correction, not just a file reorganization.

## Remaining consolidation opportunities

| Candidate | Evidence and proposed boundary | Condition before implementation |
| --- | --- | --- |
| Ordinary scope/declaration structure | The 201-line walk still interprets Pascal tokens. Step 2 should derive structure from grammar-owned syntax and mapped recovery, reducing this walk while preserving incomplete-document behavior | Preserve the existing scoped and recovered examples; do not add a parallel declaration parser |
| Semantic-query adapter | Pascal and PL/0 both translate offsets, semantic-index results and document URIs for definition/hover/references. A small Language-Tooling adapter may be useful | Compare both real providers, their cancellation/revision behavior and error semantics; migrate both in a measured change before claiming reuse |
| Compiled artifact boundary | Pascal's validated portable DTOs are converted back to engine Grammar types. Pascal/PL0/YAML/AsciiDoc all use Grammar's reader/lowering, but their validation and public APIs differ | Inventory callers and identity compatibility; prototype the smallest Grammar-owned validated compilation result with two consumers. Do not move all 194 Pascal lines wholesale |
| Public lexical wrappers | Typed values and projections preserve Pascal's published token API. Lexer already owns execution, restart and convergence | Change only with a demonstrated simpler author API and an explicit compatibility migration; no second scanner, macro layer or new generic framework is needed now |

These are proposals, not implemented shared facilities. No generic token/parser
package changes, new repo or public Pascal API removals are part of Step 1.
Stable artifact fingerprints, grammar productions and semantic behavior are
preserved, apart from the documented multiline semantic-token correction.

## Recovery and editing invariants to keep visible

- Source edits and query ranges use original-source UTF-16 coordinates.
- A recovered forest uses repaired token indices. Translate through shared
  `Parser.ParseRecoverySourceMap`; synthetic tokens have anchors but no original
  identifier identity.
- Recovery has the existing two-edit/2,000-state bound. Lexical failure, rejected
  recovery, ambiguity or an unsupported receiver shape may make navigation
  unavailable; keep old targets cleared.
- Mapped declaration bounds stop a missing record END from swallowing later
  variables. They do not make the ordinary scope walk a complete Pascal model.
- Semantic reuse measurements count retained identities. Analysis is still
  recomputed; this is not a claim of avoided semantic computation.

## Validate a change and make the next decision

Run `swift test` in this package. For a targeted edit, the authoring, scope and
record test suites are named for the behavior they cover. Review source targets
and diagnostics after break/repair edits, not only successful recognition.

For editor integration, the example is ModEdit's
`Examples/PascalTrial/Records.pas`; its `PascalEditorTrialTests` include the existing
Go to Definition command with a visible syntax problem. A temporary SwiftPM
editable dependency can validate a candidate. Remove that override after testing;
normal consumer builds keep public dependency requirements. Publication is a
separate reviewed action, not an automatic consequence of passing tests.

Step 1 passes the bounded consolidation gate: 74 runtime lines are removed,
classification and lexical ownership are clearer, and no new framework is
introduced. The larger maintenance verdict is still open. Step 2 must address
ordinary scope/declaration structure before more record/type cases are added.

Validation for this consolidation: all **38 kit tests** pass using public
dependencies. Two focused tests cover multiline CRLF/Unicode semantic tokens and
a single custom grammar across clean/recovered/rejected requests. The existing
**5 ModEdit Pascal trial tests** also pass against this candidate, including the
syntax-error navigation cases. The temporary consumer override is removed and
its public lock remains unchanged. The Step 1 changes were not published separately; Pascal 0.10.2 bundles this
compatible consolidation with the grammar-driven scope migration below.

## Step 2: ordinary declarations and scopes

This section supersedes the ordinary-token-walk risk recorded in the Step 1
snapshot above. The 201-line recognizer is replaced by a 128-line grammar-role
projection. `PascalSyntax` (60 lines) is shared by ordinary and record projections;
its cost is included in the runtime total. Records shrink from 186 to 138 lines
as duplicate mapped-forest access is removed. The Step 2 total is 1,476 runtime
lines, compared with Step 1's 1,530. Grammar roles add eleven resource lines.

The eleven named roles cover program/routine introductions, constant/type/
variable names, value/higher-order parameter names, and excluded field/enum/
program-file names. All are in the authored grammar; none is a keyword scanner. They
factor existing productions without adding accepted language constructs. Other
existing roles identify constants, types, variables and complete routine bodies.
A test renames declaration/block keyword terminals while keeping navigation and
scope structure, proving the projection has no parallel terminal-driven parser.

Unfinished programs use completed source islands from native Earley recognition.
They retain real declaration names and provisional routine scopes through EOF;
a completed body provides the exact close boundary, including mapped recovery.
Partial optional signatures can have shorter completed alternatives. An enclosing
completed parameter list is required to trust a higher-order signature's end;
otherwise later provisional names are conservatively hidden. Names inside nested
signatures never become outer routine parameters.

This is a scope projection, not a complete semantic/type checker. Ordinary
reference role classification remains a small language policy over token kinds
and the shared lexical index. Lexical errors retain only grammar-recognized prefix declarations. Rejected syntax
uses an additional clean native prefix pass after the existing bounded recovery
attempt; that is not incremental semantic computation or an unlimited repair
search. Completed islands do not authorize record navigation on an unrecoverable
document. Source maps and public DTOs remain the shared boundary.

Shared runtime change: Earley adds 15 net lines to expose selected completed
SPPF roots through the same recognizer/extractor used for ordinary parsing. No
new Parser or Language-Tooling runtime API, framework or repository is added.
Step 2's net runtime change across Pascal and Earley is -39 lines. The remaining
ordinary scope implementation is visibly language policy, rather than syntax
recognition moved into another kit file.

Step 2 validation: **49 Pascal tests** pass, including retained scoped/recovered
behavior and new terminal-renaming, incomplete-heading, nested-routine,
higher-order-signature, repaired-scope-close and duplicate-ordering cases.
The native Earley suite passes **70 tests**, and the staged ModEdit integration
passes **430 tests**. Native completed-rule extraction shares the recognizer and
SPPF expansion; it introduces no copied tokenization or parsing algorithm.
Pascal **0.10.2** requires published Earley **0.10.4** and Language-Tooling
**0.10.7**. Temporary consumer overrides are removed during standalone release
verification; normal consumers use those public dependency requirements.

## Step 3: typed access through arrays and pointers

The existing record projection now has array element/dimension and lazy pointer
shapes. `index_selector`, `field_selector` and `dereference_selector` name the
three existing grammar alternatives. No syntax form, scanner, parser engine,
public semantic DTO, shared runtime API or new file is needed for the feature.
All source positions still pass through `PascalSyntax` and shared parser mapping.

| Runtime budget | Before (0.10.2) | After |
| --- | ---: | ---: |
| `PascalRecordProjection.swift` | 138 | 172 |
| Whole Pascal runtime | 1,476 | 1,510 |
| Shared runtime changes | 0 | 0 |
| ModEdit production changes | 0 | 0 |

The **34 net Swift lines** include comments. The grammar resource grows from
188 to 189 lines by factoring selector roles, preserving the accepted profile.
Tests, documentation and the consumer example are separate from runtime counts.
The declaration/scope projection and all public token/artifact contracts remain
unchanged. This fits the bounded type-shape model; a general type checker is not
introduced or hidden in another package.

Each index expression consumes one array dimension. Grouped `[i,j]`, successive
`[i][j]` and nested arrays share that transition. A caret consumes exactly one
pointer layer. Named targets remain references to declaration-site annotations,
so aliases preserve lexical scope and recursive record pointers are expanded
only as explicit selectors request. Pure alias cycles stop at the existing cycle
guard. Invalid selector kinds or insufficient/excessive indexing do not guess a
field, even if an equally named ordinary variable exists.

The tests cover provider definition/hover/references/classification, mixed
field/array/pointer chains, parameters, forward/recursive pointers, type
shadowing, invalid arity/kinds, source-mapped recovery, terminal renaming and
incremental/fresh rebinding after type and Unicode edits. The consumer example
is ModEdit's `Examples/PascalTrial/TypedAccess.pas`.

Limits: index types/values/bounds, initialization, nil safety and pointer runtime
validity are not checked. Navigation follows the authored receiver type. There
is no implicit dereference or member completion; variants, `with`, function-result
receivers and full Pascal type semantics remain separate work. Step 4 should
reuse this receiver-shape policy for completion rather than building a second
resolver over source text.

Step 3 validation: **55 kit tests** and **431 editor tests** pass with the staged
Pascal candidate, including the existing Go to Definition command. The new kit
matrix adds six test functions (156 physical lines) and the consumer test/example
are tracked separately from the 34-line runtime addition. Normal standalone
adoption uses Pascal 0.10.3; no shared API release is needed. Consumer override
removal and public-dependency verification accompany the release.


## Step 4: reuse receiver policy for completion

`PascalRecordProjection` now also emits member candidates keyed by an authored
dot. A completed native `variable` fragment supplies the receiver even when its
next field selector is unfinished. `PascalParser` requests the same declaration
and type roles from Earley's prefix recognition; `PascalLanguageProvider` detects
the caret context and returns fields through the existing tooling API. No new
grammar rules, shared framework, runtime files or editor production branches are
needed. Unknown receivers return no members rather than global suggestions.

The addition is 54 runtime Swift lines including comments (1,510 → 1,564).
This is an on-demand prefix parse, not a claim of incremental completion reuse.
The supported type shapes and exclusions are identical to field navigation.


## Step 5: a bounded semantic diagnostic

The first new semantic check is an unknown explicit field on a known fixed
record: `item.Missing`. It shares the existing receiver/type resolver, including
aliases, arrays and explicit pointers. Only the first missing selector in a
chain is reported, once, at the real identifier's source range. It creates no
guessed replacement or automatic recovery action. The host's ordinary member
completion can be used to replace a selected misspelling.

Negative evidence has stronger requirements than navigation: the document must
have an accepted, unambiguous native forest, no duplicate ordinary declarations,
and no repairs. Variant-bearing receiver records are excluded because their
unprojected arms may contain the requested name. Unsupported or unknown receiver
types stay silent. These gates intentionally allow false negatives; this trial
is not a full type checker or a promise of semantic diagnostics during recovery.

The addition is 15 runtime Swift lines including comments: 1,564 → 1,579.
`PascalRecordProjection` owns the check; `PascalSemantics` merges its issues into
the existing diagnostic stream. There are no grammar changes, shared API changes,
new runtime files or editor production branches. The next decision should be
based on an independent language-author review before adding more type rules.


## Empty routine parameter lists: independent authoring trial

The bundled grammar retains the reviewed `formal_parameter_list_content` helper,
whose empty alternative allows `procedure Tick()` and `function Answer(): integer`.
The procedure-call and function-designator rules now make their argument list
optional inside parentheses. `actual_parameter_list` itself remains nonempty,
so stray commas and formal-list semicolons are still syntax errors.

Old declarations and bare calls remain supported. Existing grammar role names
continue to drive scopes, routine bindings and completion; no scanner, parser
adapter or semantic implementation changes are required. PascalLanguage runtime
Swift remains **1,579 lines**. The grammar gains one named helper production;
the call sites use existing EBNF optionality. This extends the compact profile
without introducing argument-count or type checking.

Permanent coverage is in `PascalEmptyParameterListTests` and the bundled-provider
query test in `PascalAuthoringTrialTests`. The shared conformance corpus adds
empty/legacy/higher-order examples and malformed-list examples. Its recovery
check now distinguishes lexical errors by lexer diagnostics, not corpus array
positions. Tests cover original UTF-16 navigation targets, no invented parameter
symbols, repair replay and incremental/fresh agreement while the final formal
or actual parameter is removed, a call becomes unfinished, and source relocates.

Run `swift test --filter PascalEmptyParameterListTests`,
`swift test --filter PascalAuthoringTrialTests`, then `swift test` in this package.
ModEdit continues using its published dependency until a candidate is explicitly
adopted or released; this increment does not change its source or pins.


Validation: all 78 Pascal package tests pass, including the shared conformance
reports/campaign and permanent empty-list regressions. Accepted/rejected corpus
sizes are now 10/6. The previous isolated-dialect test has been replaced by a
bundled-provider test. No runtime Swift implementation files or dependency
manifests changed. This extension is released as Pascal-LanguageKit 0.10.6.


## Read-only syntax consumer trial

A native CST/forest inspector now reuses Parser's optional inspection contract.
The kit adds only `inspectSyntax()` and its per-analysis cache in the existing
provider. There is no Pascal-specific concrete-tree model or forest traversal:
Parser owns the bounded projection and original/repaired token mapping. The
method forwards the existing native forest, real lexer token spellings and
Grammar's generated-rule metadata; it does not infer internal rules from names.

The addition is **26 runtime Swift lines including comments**, taking the kit
from 1,579 to 1,605 lines with no new runtime files. Parser and the editor own
their shared projection and presentation work separately. Inspection does not
start a second parse and is cached per revision, not claimed as incremental
projection computation. Four permanent kit tests cover clean, repaired and
partial syntax, empty extents/UTF-16 positions, token text, cache invalidation
and incremental/fresh agreement. All 82 kit tests pass.

The additive API is available in Pascal 0.10.7 and requires published Parser
0.12.3. Standalone builds use normal public dependencies without local overrides.


Standalone release verification: all 82 tests pass with published Parser 0.12.3
and no editable package overrides.


## Ordinary completion follows the grammar

The provider asks Earley's `expectedTerminals(after:)` query about the token
prefix before the word being replaced. Keywords are selected from the authored
lexical definitions only when the grammar admits their terminal. Scoped symbols
are included only when `IDENTIFIER` is admitted. Receiver-aware member queries
continue to use their existing grammar-derived record projection.

For example, `array[1..2] ` offers `of`, a completed `if` condition offers `then`,
and a completed `while` condition offers `do`. Comments and string interiors
are not code completion sites. Earlier invalid syntax yields no ordinary
suggestions: this query does not repair the prefix or pretend its earlier
boundary is the caret. Text after the caret does not constrain suggestions.
The editor still handles word-prefix filtering and replacement/undo.

This is grammar reachability plus the existing visibility index, not type-aware
or arity-aware completion. Where the grammar accepts an identifier it can still
offer a visible symbol of the wrong semantic category. The query recognizes a
prefix on demand using the existing native engine without building a forest or
changing the live analysis chart; it does not claim incremental query reuse.

Maintenance budget: 27 net runtime Swift lines added across the existing
provider and parser/session adapter (1,605 -> 1,632 lines, same nine files).
The reusable Earley query adds 26 net lines in its existing recognition file.
No keyword-transition table, alternate recognizer or new parser cache is added.
`PascalGrammarCompletionTests` checks grammar boundaries, cursor movement,
partial words, lexical exclusions and edited/fresh equivalence; existing member
completion tests remain permanent regression coverage.

Validation: 73 Earley tests, 87 Pascal tests and 460 ModEdit tests pass against
the local candidates, including the unchanged editor Complete command.
This candidate requires Earley-Parser 0.10.5 (new shared query API) and is
intended for Pascal-LanguageKit 0.10.8. Until publication, local testing uses a
SwiftPM edit of Earley-Parser rather than accepting 0.10.4 without the API.


## Reported programs: strings, formatted arguments and failure locations

The reported data/array programs exposed missing `string[50]` and formatted
actual-argument syntax. The grammar adds a `STRING` keyword and short-string
production, retains bare/pointer-to-string type identifiers, and makes width
and precision optional parts of an expression argument. Removing the old
`expression | variable | identifier` alternatives also removes redundant
ambiguity: variables and identifiers already derive through expressions.

No language-specific scanning or recovery algorithm was added. Pascal's
runtime grows by eight lines (1,632 -> 1,640), projecting native expected token
kinds into readable provider expectations. Shared Earley owns both the first
failure's source location and native-prefix reuse within repair search.
The retained original and corrected programs, measurements and test commands
are in [Examples/Regression](../Examples/Regression/README.md).

Validation: 75 Earley, 90 Pascal and 461 editor tests pass with the reported-program fixes.


## Case default branches

`ControlFlowDemo.pas` exposed a missing optional `else` branch, not a failure
of labelled arms or comma-separated labels. `case_statement` now ends with
`[ SEMICOLON ] [ ELSE statement_sequence ] END`. Existing statement machinery
handles the default body; no runtime Swift code changes are required.
The exact source is retained in `Examples/Regression`. Tests cover the original,
nested cases, semicolons, malformed arms and the appearance of `else` in
completion directly from the changed grammar. This adds a common Pascal dialect
extension without claiming complete case syntax for every dialect.

Validation: all 94 Pascal and 461 editor tests pass, including clean acceptance of ControlFlowDemo with no repair search.


## Focused declaration-order diagnostics

The parser asks Earley's `parseBoundary(stream:rules:)` for the first failure,
expected terminals, and selected completed/active named-rule spans. The shared
query projects native chart evidence without building a tree or repairing the
source. Pascal's explanation policy lives beside its existing recovery
projection in `PascalRecovery.swift`; it does not reconstruct scopes by scanning
tokens or implement another declaration-order parser.

A rejected section keyword is diagnosed only at a completed declaration-part
boundary or a recognized statement-block boundary. The innermost declaration
part and the section ending there determine whether the message should explain
a repeated section, a section placed after later declarations/routines, or a
declaration inside a statement block. Section terminal names come from the
compiled grammar roles, so lexical terminal renaming continues to work. A
custom grammar that accepts another order remains authoritative.

Confirmed ordering mistakes produce a source-ranged error and zero repair
search states. They supply no guessed relocation edit. Completed original
syntax fragments remain available, with partial-parse status. Unfinished
headers, missing separators, record fields and formal parameters retain normal
recovery when the boundary evidence does not establish an ordering error.
This is a conservative focused diagnosis, not general statement recovery past
the misplaced block.

The addition is 73 runtime Swift lines (1,640 -> 1,713) in the two existing
parser/recovery files; the kit still has nine runtime files. The reusable rule
boundary query belongs to Earley. Tests cover placement, nesting, duplicate
sections, inline declarations, unfinished declarations, terminal renaming,
grammar-order changes and correction followed by fresh/incremental comparison.
The candidate requires Earley-Parser 0.10.6 and is intended for Pascal-LanguageKit
0.10.10; neither candidate is published by this increment.

Validation: 77 Earley, 100 Pascal and 462 editor tests pass, as does the normal app build with explicitly reported local overrides.


## Continue analysis past misplaced declaration sections

The next increment retains the order error while continuing through complete
misplaced `const`, `type` or `var` sections. `PascalDeclarationContinuation`
chooses the section's existing grammar role and delegates recognition and
resumption to Earley. There is no scan for a later `begin`, secondary grammar,
text relocation, or replacement lexer.

The engine proves the complete section boundary, recognizes through a private
skip view, and returns original-coordinate forest fragments. The diagnosed
section's real declarations are retained alongside completed bodies beyond it.
Scope and binding projection reuse the existing declaration index. A late
variable can therefore remain navigable in its actual enclosing routine;
nested declarations do not leak into an earlier routine or the outer scope.

The original source remains invalid: accepted/recovered are both false, no
relocation quick fix is offered, and the inspector is explicitly partial. Complete diagnosed
islands now also support grammar-context completion and positive record-member
navigation. Queries reuse immutable evidence retained by the analysis snapshot;
there is no second grammar, token scanner or mutable completion cache.
Only complete islands before the caret enter the query view. Queries inside an
island remain conservative, and an unresolved earlier syntax error still stops
recognition. Member completion uses the existing receiver/type policy, including
array and pointer selectors. Unknown-field diagnostics remain disabled for this
invalid view; correcting the order restores normal diagnostics. Recognized
islands support authoring services, not compilation.

At most eight sections are continued. An unfinished section stops continuation
without guessing its end. Another declaration-order failure gets its own
diagnostic; the first other syntax error is reported at its original range with
native expectations. Correction clears the errors and returns to normal parsing.
There is still no minimum-edit repair search on this path.

Runtime budget: 51 net Swift lines added across the existing parser/recovery
files (1,713 -> 1,764; still nine runtime files). The generic island recognizer,
forest coordinate projection and skip mapping stay in Earley. Tests exercise
post-error bindings, nested owners, multiple sections, incomplete declarations,
original UTF-16 ranges, partial inspection, edited/fresh equivalence and the
island work limit. The initial continuation shipped in Earley-Parser 0.10.7 and
Pascal-LanguageKit 0.10.11.


Continuation charts and fragments are recomputed for each analysis; this does
not claim incremental continuation reuse across edits. Existing lexical and
binding reuse remain separate. Final validation passes 81 Earley, 107 Pascal
and 463 editor tests.

The normal ModEdit app build also passes with both local candidates explicitly reported. Public editor dependency pins are unchanged pending publication.

The follow-up service candidate requires Earley-Parser 0.10.8 and
Pascal-LanguageKit 0.10.12. The engine owns the shared expectation query over
proven islands; Pascal only selects snapshot evidence and enables its existing
positive record projection. No new runtime files or editor recognition rules
are introduced. Continuation queries still rebuild a prefix chart on demand.

Service follow-up runtime budget: 26 net Swift lines (1,764 -> 1,790),
across the same nine runtime files.

Service follow-up validation: 82 Earley and 113 Pascal tests pass.

## Missing colon in a misplaced variable section

A complete variable-name list followed by a missing colon can now have its own
focused diagnostic and linked `:` insertion alongside the declaration-order
error. Earley proves the one insertion against the same authored section rule;
Pascal selects the `variable_names` role and the literal colon definition.
Renaming the terminal does not change the policy, and a grammar that omits the
colon does not receive an invented repair.

Both accepted and recovered remain false. The repair link refers only to the
colon diagnostic, not the order issue. A rejected snapshot may therefore offer
a locally proven repair without implying whole-document recovery. Before the
user applies it, no synthetic variable declaration enters semantics or the
continuation islands. After application, normal analysis proves the complete
section, restores the existing continuation services and retains its order
error. Reordering the section then returns to normal accepted analysis.

A missing type, missing separator, two missing colons, or a nested record-field
colon does not qualify. An unfinished later declaration prevents proof of the
whole section. The policy never guesses where a body begins and never offers a
source relocation. Recovery search states remain zero: this is one directed
native proof, not a generalized repair search or a claim of chart reuse.

The candidate requires Earley-Parser 0.10.9 and is intended for
Pascal-LanguageKit 0.10.13. It adds 24 net runtime Swift lines in the two existing
parser/recovery files (1,790 -> 1,814; nine files), with the generic 57-line net
proof facility in Earley. See `PascalMisplacedColonTests` for linked edits,
UTF-16 ranges, terminal renaming, grammar authority and edited/fresh checks.

Validation: all 83 Earley, 117 Pascal and 466 editor tests pass. The editor
window regression covers ghost placement, linked Problems, apply/undo, stale
rejection, continued navigation and correction of the remaining order error.
