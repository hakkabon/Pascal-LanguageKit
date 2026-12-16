# Compact Pascal correctness campaign — 2026-12-16

Reproduce with `swift test --filter PascalCorrectnessCampaignTests` in
Pascal-LanguageKit. This is one observed debug run on macOS 15.8.3, x86_64,
Apple Swift 6.1.2. Times cover the complete kit analysis call (lexing, parsing,
forest/projection and semantics), not the complete native editing loop or only
recovery. Host load is uncontrolled. No timing is a CI threshold or a portable
response-time guarantee.

The source baseline is Pascal `1eaba645f9081404b3e94eef1b97428e210c46ed`
(0.10.13), with `of` added to its existing insertion preferences. Earley is the
public 0.10.9 release at `709125b3d19558e9b6a4e7b02910cce2b54ef80f`.
There is no local engine override. Original reported fixture files are unchanged.

| Fixture / mutation | Edited analysis (s) | Fresh analysis (s) | Restoration (s) | Recovery states |
| --- | ---: | ---: | ---: | ---: |
| DataTypesDemo.record-colon | 0.967 | 1.019 | 0.876 | 502 |
| DataTypesDemo.final-end | 2.318 | 2.539 | 0.818 | 1939 |
| FixedArrayDemo.array-bracket | 0.777 | 0.736 | 0.678 | 259 |
| FixedArrayDemo.header-semicolon | 0.735 | 0.741 | 0.684 | 153 |
| SubroutinesDemoCorrected.parameter-colon | 0.558 | 0.587 | 0.501 | 296 |
| SubroutinesDemoCorrected.call-parenthesis | 1.565 | 1.754 | 0.607 | 1270 |
| ControlFlowDemo.case-of | 1.208 | 1.135 | 0.431 | 790 |
| ControlFlowDemo.for-do | 0.551 | 0.592 | 0.441 | 352 |

All eight edits are rejected as original input and recover within the existing
two-edit/2,000-state policy. Edited/fresh tokens, diagnostics, repair scripts,
declarations, binding targets and semantic tokens agree. Restoring each exact
original clears its diagnostics and restores its binding targets. A separate
three-revision provider trace checks completion and definition equality before,
during and after a missing record-field colon.

Before the preference correction, missing `of` reached 2,000 states with no
repair. Afterward it recovers in 790 states. This is a correctness improvement;
it is not evidence of a general speed improvement. Vocabulary changes can
increase other searches: the missing final `end` case uses 1,939 states, close
to the cap. Earlier observations of that case took roughly 7–8 seconds; this
run took 2.3–2.5 seconds. The variation and remaining multi-second work prevent
an unqualified responsiveness pass, even for this 731-byte fixture in debug builds.

Only eight explicit errors and their restorations are covered here. This is not
random fuzzing, full Pascal conformance, concurrency validation or an avoided-
semantic-computation benchmark. Existing focused suites retain the incomplete
section, source-mapping, declaration-order, typed receiver and editor-action
coverage. The existing product campaign remains available separately.

Source fingerprints for this observation (SHA-256):

- `Sources/PascalLanguage/Resources/Pascal.grammar`: `85e9baf1064d10a9f47bb94243df914097612e06f16150c1e847c0b6871bb339`
- `Sources/PascalLanguage/PascalParser.swift`: `9b231b9c05ba973cc3e27d5e42ad8c3595038167e0de7d6cefbe9f1719dfeaf3`
- `Tests/Pascal-LanguageKitTests/PascalCorrectnessCampaignTests.swift`: `5ac0ac4269587394aab73d2c8d85e36387174fb7a584004202f5166475165b70`

## Optimized follow-up

`swift test -c release --filter PascalCorrectnessCampaignTests` passes the same
eight mutations/restorations and the provider trace. It uses the same source
fingerprints and host. Search-state counts match the debug observations.

| Fixture / mutation | Edited analysis (s) | Fresh analysis (s) | Restoration (s) |
| --- | ---: | ---: | ---: |
| DataTypesDemo.record-colon | 0.249 | 0.492 | 0.545 |
| DataTypesDemo.final-end | 0.544 | 0.594 | 0.217 |
| FixedArrayDemo.array-bracket | 0.217 | 0.220 | 0.203 |
| FixedArrayDemo.header-semicolon | 0.218 | 0.209 | 0.219 |
| SubroutinesDemoCorrected.parameter-colon | 0.156 | 0.157 | 0.149 |
| SubroutinesDemoCorrected.call-parenthesis | 0.360 | 0.405 | 0.162 |
| ControlFlowDemo.case-of | 0.297 | 0.334 | 0.156 |
| ControlFlowDemo.for-do | 0.158 | 0.162 | 0.138 |

The missing-final-`end` analysis is about 0.54 seconds in this optimized run,
with unchanged 1,939-state work. This is substantially below the debug timing,
but remains a visible delay on a 731-byte program. Build configurations are not
interchangeable and host load is uncontrolled; these are observations, not a
universal speed ratio or a latency guarantee. No engine optimization was made
in this increment. The next measured task is reducing recovery work without
changing the quality or correctness of the selected repair.

Final validation: all 119 kit tests pass in the debug suite; the optimized
campaign and provider checks pass separately. All 466 editor tests pass with
the local Pascal candidate and published Earley, including the missing-`of`
repair/ghost/undo/stale-action case. A race-sensitive LaTeX metrics assertion
was corrected to allow a valid cached reconciliation pass while retaining
source, binding and unrelated-read checks. No LaTeX runtime change was made.
