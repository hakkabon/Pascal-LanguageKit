# Missing-final-end recovery responsiveness — 2026-12-16

This follow-up uses the unchanged 731-byte `DataTypesDemo.pas` fixture and the
existing `PascalCorrectnessCampaignTests` mutation/restoration and provider
checks. The campaign prefixes an emoji comment before analysis. No grammar,
Pascal recovery preference, state budget or source-mapping policy changed.

Environment: macOS 15.8.3, x86_64, Apple Swift 6.1.2, optimized (`-c release`).
The public baseline is Earley 0.10.9 (`709125b`) with Pascal 0.10.14 (`6d831c0`).
The candidate is Earley 0.10.10; Pascal uses its public implementation unchanged.

## Retained changes

- Native chart items cache the hash of their immutable production and carry it
  forward when advancing the dot. Full structural equality remains authoritative;
  the cached process-local hash is not a persisted identity.
- Recovery obtains an accepted result or a failed-original chart in one native
  pass. That chart supplies the existing matching-prefix reuse across repair
  candidates, avoiding a second recognition of the identical original input.

The breadth-first enumeration, minimum edit cost, tie order, state budget,
resumption, source maps and final BSR/SPPF construction are unchanged. Candidate
count remains 1,939: this reduces work per search, not the budget accounting.
No language-specific fast path, new runtime file or public API was added. The
retained runtime diff is 29 net Swift lines in three existing Earley files.
Pascal and ModEdit gain no runtime implementation code.

## Observations

The baseline is one unchanged campaign invocation. Three candidate repeats use
`swift test -c release --skip-build --filter PascalCorrectnessCampaignTests`
without concurrent compilation/test jobs. Each also passes the other seven
mutations/restorations and the provider trace. Durations cover the full kit
analysis call, not just search or the complete editor keystroke/rendering loop.
Host load and process hash seeds are uncontrolled; this is a local observation,
not a portable SLA or statistical benchmark.

| Run | Edited analysis (s) | Fresh analysis (s) | Restoration (s) | States |
| --- | ---: | ---: | ---: | ---: |
| Unchanged baseline | 0.583 | 0.656 | 0.246 | 1939 |
| Candidate 1 | 0.419 | 0.482 | 0.215 | 1939 |
| Candidate 2 | 0.478 | 0.544 | 0.226 | 1939 |
| Candidate 3 | 0.440 | 0.496 | 0.221 | 1939 |
| Candidate median | 0.440 | 0.496 | 0.221 | 1939 |

The edited-analysis median is about 24% below the baseline observation. This is
an improvement, but roughly 0.44 seconds remains noticeable, and the state count
is still close to the 2,000-state cap. This increment does not establish a
response-time bound or solve larger malformed-input recovery.

## Correctness evidence

`EarleyRecoveryEquivalenceTests` compares exact scripts, budgets and rejection
against a search that uses full parses for every candidate. Coverage includes
two-edit paths, nullable/ambiguous grammars and regex/range/list terminals.
Additional checks compare captured chart states/expectations and accepted
forests against ordinary parsing, and verify direct/advanced item hash laws.
All 89 Earley tests pass. The Pascal campaign continues to compare tokens,
diagnostics, repair scripts, binding targets and provider results with fresh
analysis and checks restoration of the original source.

The only development override needed in ModEdit is Earley. Pascal 0.10.14 is
public. The engine candidate is unpublished; standalone adoption requires its
release, with no new Parser, Pascal or Language-Tooling API release.

Final integration validation passes all 89 Earley, 119 Pascal and 466 ModEdit
tests. The engine's six new test functions include parameterized cases; counts
refer to test functions, not individual argument combinations. No wall-clock
threshold was added to the regression suite.

Candidate source SHA-256 fingerprints:

- `Sources/Earley-Parser/EarleyItem/ParseStateItem.swift`: `47594db48e3907fb7ca9366b1a105bfadb4ef438dfc19fc76cc7d8fac82988ce`
- `Sources/Earley-Parser/EarleyParserParse.swift`: `2ded71b14ddf7246076a9deddb0c2c256dc668eb97adb4a21b3fa0664de3e5c0`
- `Sources/Earley-Parser/EarleyParserRecovery.swift`: `3952978440b9f65132bc89cd1a88906557cc57c2a937e746cc63919314f7173b`

The normal ModEdit app build and resource verification also pass. ModEdit
remains uncommitted and unpushed; only the Earley working copy is overridden.
