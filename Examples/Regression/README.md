# Reported Pascal examples

The four reported original programs are retained unchanged as regression input.
`SubroutinesDemoCorrected.pas` moves only the outer `var X, Y` block before the
routine declarations, matching this kit's supported declaration order. The
original must still be rejected at its `var` on line 25, not reported at EOF.

`FixedArrayDemo` requires formatted actual arguments (`value:width[:precision]`).
`DataTypesDemo` also requires the short-string type `string[50]`. Negative array
bounds were already supported. These additions belong to `Pascal.grammar`;
there is no example-specific lexer, parser or editor workaround.

Run `swift test --filter PascalReportedExamplesTests`. The suite requires both
original data/array programs and the corrected subroutine program to be accepted
without repair search. It verifies that the original subroutine program has a
source-mapped declaration-order error and no guessed repair. Compact positive
examples are also in the shared conformance corpus.

`ControlFlowDemo` exercises a `case` with an `else` default branch. The grammar
now reuses `statement_sequence` for that branch, allowing multiple statements
and a trailing semicolon. Case statements without defaults remain supported.
`PascalCaseStatementTests` verifies the exact file, nested cases, comma-separated
labels, semicolon placement, invalid syntax and grammar-derived `else`
completion. Run `swift test --filter PascalCaseStatementTests` for those checks.

## Measurements

Debug wall-clock analysis measurements on the development machine:

| Program | Before | After, example rerun | Result |
| --- | ---: | ---: | --- |
| DataTypesDemo | 20.35 s | 2.54 s | Clean acceptance, no recovery search |
| FixedArrayDemo | 44.95 s | 2.21 s | Clean acceptance, no recovery search |
| SubroutinesDemo | 35.79 s | 2.36 s | Error at the misplaced `var` |
| SubroutinesDemoCorrected | — | 1.30 s | Clean acceptance, no recovery search |

These are diagnostic measurements, not latency guarantees or a controlled
benchmark. They include grammar loading and semantic analysis; the rerun
coincided with an editor build. In the full Pascal run, the same examples took
about 0.85–1.28 s. Correctness tests assert acceptance, source locations and
recovery work, not machine-dependent time limits.

The shared Earley recovery search now reuses original native chart columns only
through each candidate's exactly unchanged, valid token prefix. Candidate
ordering, edit costs and the 2,000-state Pascal search bound remain unchanged.
`reusedRecognitionColumns` provides engine-level evidence of this search-local
reuse. The accepted repair's forest is built normally once; no repaired chart
is reused by another candidate.

Validation: 75 Earley tests, 90 Pascal tests and 461 ModEdit tests pass.
The fixes are part of the unpublished Earley-Parser 0.10.5 /
Pascal-LanguageKit 0.10.8 candidates, currently tested through local SwiftPM edits.


The declaration-order development candidate now explains the original
SubroutinesDemo error at `var` and skips repair search entirely (zero search
states). The timing table above records the preceding general-recovery release.
Use `swift test --filter PascalDeclarationOrderTests` for the focused work-bound
and false-positive regression checks. Original source files remain unchanged.


The continuation candidate also retains the misplaced declaration as a real
grammar island and recognizes the following body. The original SubroutinesDemo
remains invalid, with its order error visible, but its main-body uses of X/Y
can resolve to their actual declarations. No source edit is applied. See
`PascalDeclarationContinuationTests` for nested scope, partial inspection,
subsequent-error and bounded-work checks.

The service follow-up also checks grammar-context completion and record-member
navigation after complete misplaced sections. Tests cover direct, array and
pointer receivers, unknown receivers, queries inside sections, and restoration
of ordinary field diagnostics after correcting declaration order. The invalid
source keeps its order diagnostic and is never silently accepted.
