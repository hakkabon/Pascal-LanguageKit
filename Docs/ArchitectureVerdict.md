# Pascal architectural trial: bounded verdict

The compact Pascal profile demonstrates a maintainable route from an authored
grammar to useful editor services. The architectural gates pass within the
scope below. Responsiveness on malformed programs remains a condition,
not a solved property of the platform.

## Evidence and scope

| Gate | Evidence | Assessment |
| --- | --- | --- |
| One syntax/lexical definition | Grammar reader, Lexer and native Earley session; terminal-renaming and grammar-dialect tests | Pass |
| Small syntax extension | Empty formal/call parameter lists changed grammar, with no runtime Swift implementation | Pass for the collaborative exercise |
| Typed navigation | Fixed records, scoped aliases, explicit array/pointer selectors and receiver-only completion | Pass for the modeled shapes |
| Broken-document safety | Mapped recovery, complete declaration islands, conservative unfinished sections and linked colon repair | Pass for the tested cases |
| Real editor use | Automatic open/paste analysis, Problems, completion, navigation, repair/undo/stale actions and save/reopen | Pass for the desktop workflow |
| Edited/fresh meaning | Deterministic mutations of real reported programs, restoration, semantic/query regressions | See the correctness campaign and recorded measurements |
| Maintenance | Nine runtime Swift files, grammar-role projections, small editor adapter, no parallel syntax parser | Acceptable for this compact profile |
| General responsiveness | Missing final block terminators can require nearly the full 2,000-state search budget | Outstanding product limitation |

The trial is not a full ISO Pascal implementation, general type checker,
compiler, or an architectural guarantee for C/C++.

## What the closing campaign changed

The eight-case campaign mutates the datatype, fixed-array, corrected-subroutine
and control-flow programs, then restores their original source. It checks
edited/fresh tokens, diagnostics, repair scripts, declarations, binding targets
and semantic tokens. Separate provider checks cover completion and definition
through a broken and restored record declaration. Timings are recorded apart
from correctness assertions.

The campaign found that `of` was absent from Pascal's insertion preferences,
although the grammar expected it in a broken case statement. Adding the authored
keyword to the existing preference list enables that one-edit repair. The
native search, source mapping, grammar and editor implementation are unchanged.
The two-edit/2,000-state limits remain unchanged. Expanding the vocabulary can
increase search work for other errors, so the campaign checks the whole matrix.

See the [measurement record](Measurements/PascalCorrectnessCampaign.md) for
observations and reproducibility limits. State limits bound candidates, not
wall-clock latency. No typing-latency or semantic-computation-reuse claim follows
from this campaign.

## Maintenance assessment

The runtime remains 1,814 physical Swift lines in nine files, including comments
and public value types. The closing runtime change adds one keyword to an
existing preference expression; it creates no runtime file, cache, scanner,
syntax walker or abstraction layer. Line count is a review aid, not the verdict.

The author guide now describes current ownership and supported behavior;
[historical increments](AuthoringHistory.md) retain the earlier evidence.
No additional substrate extraction is justified by this campaign. Provider
query adaptation and artifact compilation are candidates for a later comparison
with PL/0 or another real consumer, including revision and cancellation
semantics. Moving language policy elsewhere solely to shrink the kit would hide
its maintenance cost.

The highest remaining structural risks are grammar-role coupling, ordinary
reference-role classification, partial-syntax ambiguity, and whole-prefix query
work. Those boundaries are explicit. New features should extend the existing
projection rather than introduce a token-pattern recognizer.

## Author review and next decision

The independent exercise began with the author's grammar edit; completion of
call rules and regression coverage was collaborative. This establishes locality
and reuse, but does not measure fully unaided authoring time. A human judgement
about the current guide and code remains part of the maintenance decision; an
agent cannot substitute a test count for that judgement.

For the compact profile, proceed with ordinary use and targeted fixes. The next
engineering priority should be recovery work on malformed programs,
using the measured missing-final-`end` case: about 0.54 seconds and 1,939 states
in the optimized run of a 731-byte fixture. Preserve deterministic repair quality
and keep any engine optimization in the shared parser ecosystem. Define an
acceptable document size and response target before claiming product readiness.

Further Pascal syntax, variants/with, broad semantic diagnostics, a compiler,
Pascal LSP transport and iPad adoption are optional follow-on projects. They are
not reasons to keep this bounded architectural trial expanding indefinitely.

## Final validation and release state

All 119 kit tests and 466 editor tests pass; the optimized campaign and provider
trace pass separately. Earley 0.10.9 is public and used without an override.
ModEdit adopts Pascal 0.10.13 publicly; the newly found missing-`of` fix is the
local Pascal 0.10.14 candidate and requires publication before standalone
consumers can adopt it. No shared engine or tooling release is needed for that
preference change. ModEdit remains uncommitted and unpushed.
The normal app build and packaged-resource verification also pass with the
Pascal candidate explicitly reported as the only local override.

## Recovery responsiveness follow-up

The [shared-engine follow-up](Measurements/RecoveryResponsiveness.md) reduces
this fixture's measured optimized edited-analysis median from about 0.58 to
0.44 seconds, with the same selected repair and 1,939-state search. Earley caches
immutable production hashing and reuses the failed-original chart inside
recovery. No Pascal runtime code or new public API is required. The remaining
latency and near-cap work still qualify product-readiness claims.

Pascal 0.10.14 is now published and adopted in ModEdit. The responsiveness work
is the local Earley 0.10.10 candidate; only that engine needs publication before
standalone consumers can use the optimization. The earlier closing measurements
above describe their original release state.
