# Authoring the compact Pascal language kit

This guide describes the current implementation. The
[architecture verdict](ArchitectureVerdict.md) gives the maintenance assessment;
[historical increments](AuthoringHistory.md) retain earlier experiments and code
budgets. The reusable construction sequence is in Incremental-Parsing's
[language-kit guide](../../Incremental-Parsing/Docs/LanguageKitAuthoringGuide.md).

## The supported authoring surface

Start syntax and lexical changes in
[`Pascal.grammar`](../Sources/PascalLanguage/Resources/Pascal.grammar). Grammar
reads and lowers the definition; Lexer executes its lexical specification;
Earley recognizes the lowered grammar. Keywords, comments, token names and
punctuation have one authored definition. There is no Pascal-owned scanner,
second parser, recovery cache or editor syntax table.

The compact profile covers declarations, routines, arrays, fixed records,
pointers and structured statements. It includes empty routine parameter lists,
`string[N]`, formatted arguments and case default branches. Declaration sections
precede routine declarations and `begin`; inline declarations are invalid in
this profile. Full ISO Pascal conformance and general type checking are outside
this trial.

## Where a change belongs

| File under Sources/PascalLanguage | Responsibility |
| --- | --- |
| Resources/Pascal.grammar | Grammar and lexical definitions, including named semantic roles |
| PascalLanguageKit.swift | Validated compiled artifact and typed public metadata |
| PascalLexer.swift | Typed facade over shared Lexer execution and token identities |
| PascalParser.swift | Native parser/session adapters, analysis snapshot and query wiring |
| PascalRecovery.swift | Pascal explanations and repair preferences projected from engine evidence |
| PascalSyntax.swift | Source-mapped access shared by the two semantic projections |
| PascalDeclarationIndex.swift | Grammar-role declaration and scope projection |
| PascalRecordProjection.swift | Fixed-record identity, aliases and explicit array/pointer receiver policy |
| PascalSemantics.swift | Reference roles, shared semantic index and identity evidence |
| PascalLanguageProvider.swift | Provider results and language-service queries |

There are nine runtime Swift files; the grammar is a separate resource.
Language policy stays visible here. Recognition, incremental chart machinery,
recovery search and coordinate mapping stay in the ecosystem packages. ModEdit
owns source edits, focus, Problems, inspectors and native commands.

## Adding a small feature

1. Add one accepted example and a nearby malformed example.
2. Change the grammar first. The empty-parameter-list extension demonstrates a
   syntax change requiring no runtime Swift implementation.
3. If a binding or type relation is needed, project named grammar roles through
   `PascalSyntax`; do not recognize punctuation patterns again.
4. Exercise the provider query, source ranges, recovery boundary and a real
   consumer command where appropriate. Name unsupported cases explicitly.
5. Compare changed and restored sessions with fresh analysis. Review the runtime
   diff and whether the change introduced another ownership boundary.

Grammar-role names used by projections are part of the authoring contract.
Changing a role intentionally requires updating its projection/tests. Renaming
a lexical terminal should retain grammar-derived behavior; regression tests
exercise renamed section, colon and delimiter terminals.

## Recovery and source safety

Source queries and edits use original UTF-16 ranges. Shared Parser source maps
translate repaired forests; inserted punctuation never supplies an original
identifier or declaration identity.

Ordinary generalized recovery uses a two-edit, 2,000-state limit. Complete
misplaced sections can be retained as grammar-proven islands, with at most eight
sections continued. The source remains invalid and inspection stays partial.
Completion and positive navigation can use this evidence. An unfinished section
stops continuation instead of triggering a scan for a later `begin`.

A missing colon following a completed `variable_names` role can have one linked
insertion if Earley proves the entire variable section after that insertion.
The order error remains. No invented declaration enters semantics before the
source edit; reanalysis after applying it restores ordinary continuation.
Missing types, multiple missing colons and nested record-field colons do not
qualify for this focused policy. No relocation fix is offered.

Unknown-field diagnostics require trustworthy accepted syntax. Recovery and
uncertain record shapes suppress negative claims; positive field navigation
uses explicit grammar/type witnesses. Arrays consume the declared dimensions,
pointers require explicit dereference, and aliases resolve in their declaration
scope.

## Validation

Run `swift test` for the package suite. Repeat the campaign with `-c release`
when assessing optimized-build timings. Focused entry points include:

- `swift test --filter PascalCorrectnessCampaignTests`: eight deterministic
  mutations of the reported datatype, array, subroutine and control-flow
  programs, each followed by restoration and fresh-analysis comparisons.
- `swift test --filter PascalMisplacedColonTests`: local repair linking,
  terminal renaming, source coordinates and conservative exclusions.
- `swift test --filter PascalEmptyParameterListTests`: the small syntax extension.
- `swift test --filter PascalMemberCompletionTests`: receiver-sensitive queries.

The correctness campaign compares tokens, diagnostics, repair scripts,
declarations, binding targets and semantic tokens. It reports edit, fresh and
restoration timings and recovery work. Timings are observations, not portable
pass/fail thresholds. Existing product measurement tooling remains in
`PascalFrontendConformance/PascalProductCampaign.swift`.

ModEdit's automatic-analysis and recovery-window tests cover actual opening,
paste, Problems, ghost placement, correction, completion, undo, stale actions
and save/reopen. The public package graph must resolve without local overrides
before treating a release as adopted.

## Remaining limits

Continuation and completion rebuild native recognition work. Semantic identity
reuse does not mean dependency-based semantic computation was skipped. Ordinary
reference-role classification still includes small token-kind policy; declaration
and receiver structure come from native syntax. There is no general undefined-name,
argument-type/count, assignment-compatibility or index-bounds checking.

Variant fields, `with`, implicit dereference and function-result receivers are
not modeled. A formatter, Pascal compiler/run workflow, Pascal stdio server and
native Pascal iPad adoption remain separate product decisions.

Consider extracting query adapters or artifact compilation only after comparing
two concrete consumers, including revision/cancellation behavior. Moving code
solely to lower this kit's line count would obscure rather than reduce maintenance.
