# MoonSubSync

Repair a mistimed translation using a reference subtitle track. MoonSubSync
matches **timing patterns**, so the two tracks can use different languages.
It can infer several offsets when an intro or an intermission changes the
timing halfway through a film. For smooth speed changes, try
[`--joint --curve`](#joint-search-with-continuous-drift) or use
[verified anchors](#calibrate-a-continuous-variable-speed-track).

Use it for tracks with similar cue boundaries. A different script with a
similar rhythm can still match. Review the inferred anchors before delivery.

## Browser studio

Download **MoonSubSync-Studio** from a successful [Verify run](https://github.com/jhshuai/MoonSubSync/actions/workflows/ci.yml)
while signed into GitHub, unzip it and open `MoonSubSync.html` in a current
browser with WebAssembly GC and workers enabled. Or build it from the
repository root with matching MoonBit and core:

```sh
moon build --target wasm-gc --release --deny-warn
moon run --deny-warn scripts/studio.mbtx
```

The single file in `_build` includes the solver and [Sintel sample](THIRD_PARTY.md).
Select **Load Sintel** to see 26 cues, two offsets and the cut before cue 13.
Drop a reference and translation onto the two inputs and click **Align tracks**.
Compare the amber original with the corrected track, then **Challenge** a
match to see what happens without it. Adjusting either input or a setting
discards the pending export. **Download** writes the corrected translation
only when the solver and output checks pass. Blocked cases can be reviewed
with the CLI for explicit pins and cuts.

The studio runs joint alignment in a local worker. No subtitle is uploaded.
Use the CLI if local HTML workers are blocked by browser policy.

## Choose a workflow

Use UTF-8 SRT or [WebVTT](#webvtt-files) in any input role.

| What changed | Suggested first step |
|---|---|
| Intro length or several fixed delays | `inspect REF TARGET` |
| One language splits the same lines | Add `--grouped` |
| The exact same cues play at a different constant speed | Add `--same-order-clock` |
| Cuts, changed grouping and gradual drift coexist | Add `--joint --curve` |
| A short passage is missing from one track | Try `--joint --bridge` and inspect the timing ranges |
| A repeated passage or edit produces a tie | Verify a [match or cut](#resolve-a-known-edit) |
| Known corresponding cue pairs on a continuous timeline | [Calibrate with anchors](#calibrate-a-continuous-variable-speed-track) |
| Several translations share a source timeline | [Transfer a guide correction](#reuse-a-correction-for-another-language) |

## Install

Use [MoonBit](https://www.moonbitlang.com/download/) with matching core.
CI uses `moonc 1.0.0-rc3+59b6157b9`. Check your compiler with
`moon version --all`. For the [published library](https://mooncakes.io/docs/jhshuai/moonsubsync),
run these commands in your own MoonBit module.

```sh
moon update
moon add jhshuai/moonsubsync@0.1.1
```

Import `"jhshuai/moonsubsync" @sync` in your package as shown in
[Library](#library). For the CLI and example files, build from source.

```sh
git clone https://github.com/jhshuai/MoonSubSync.git
cd MoonSubSync
moon build --target wasm --deny-warn
moon run cmd/moonsubsync --target wasm -- --version
```

The last command prints `moonsubsync 0.1.1`. Native builds also require
a C compiler. On Windows use an MSVC developer shell for native builds.
The library supports Wasm, Wasm-GC, JavaScript and native.
The file-based CLI supports Wasm and native.

## Try it offline

Run from the repository root. No other Mooncakes packages, model files
or video tools are required.

```sh
moon run cmd/moonsubsync --target wasm -- inspect examples/sintel/reference.srt examples/sintel/delayed.srt
moon run cmd/moonsubsync --target wasm -- align examples/sintel/reference.srt examples/sintel/delayed.srt -o fixed.srt
```

The [Sintel example](THIRD_PARTY.md) uses the official English track as
reference and a deliberately delayed copy of the official Spanish track.
The reference has 26 cues. Of 115 candidate pairs the winning path uses 26.
The score is 23600 and the strongest different pairing scores 20160.

| Target cues (one-based) | Injected delay | Inferred correction | Maximum start residual |
|---|---:|---:|---:|
| 1–12 | +2500 ms | −2500 ms | 0 ms |
| 13–26 | +17500 ms | −17500 ms | 0 ms |

Run `moon run scripts/e2e.mbtx -- wasm` to recreate the input in memory,
verify the byte-for-byte result against `examples/sintel/expected.srt` and
exercise review and overwrite protection. This is a controlled recovery
experiment. It does not measure accuracy on unrelated translations.

## Use your own files

```text
moonsubsync transfer REFERENCE GUIDE COMPANION [-o NEW] --joint [--regroup] [--curve | --adaptive] [--bridge [--max-gaps N]] [--pin T:R | --cut T:R]... [--max-shift-ms N]
moonsubsync inspect REFERENCE TARGET [--grouped | --same-order-clock | --warp --pin T:R... | --joint [--regroup] [--curve | --adaptive] [--bridge [--max-gaps N]] [--pin T:R | --cut T:R]...] [--max-shift-ms N]
moonsubsync align REFERENCE TARGET -o NEW [--grouped | --same-order-clock | --warp --pin T:R... | --joint [--regroup] [--curve | --adaptive] [--bridge [--max-gaps N]] [--pin T:R | --cut T:R]...] [--max-shift-ms N]
```

The executable package is `cmd/moonsubsync` (Wasm or native). All commands
print a JSON report to stdout for valid input. Positions in JSON are
zero-based, segment endpoints inclusive. Add each signed `shift_ms` to the
target. Diagnostics use one-based cue numbers. The default search window is
±300000 ms. Narrowing it excludes possible matches, so choose a limit based
on the actual edit.

* **Exit 0** — a supported plan, and when requested, a newly created output.
* **Exit 1** — invalid input, resource limit, bad arguments or I/O failure.
  Use a fresh output path. The CLI creates a sibling `.moonsubsync.part`
  file exclusively, checks its contents and renames it without replacing
  an existing destination. On interruption a staging file may remain.
  Check its ownership before removing it or choose a different path.
* **Exit 2** — review required. Read `blockers`, `unmatched_target`,
  `rival_anchor` and `segments`. No corrected file is written.

## Library

After installing the dependency or adding this module to your workspace, import
`"jhshuai/moonsubsync" @sync` in your `moon.pkg`. In a raising function:

```moonbit
let reference = @sync.parse_srt(reference_text)
let target = @sync.parse_srt(target_text)
let plan = @sync.align_tracks(reference.track(), target.track())
let report = plan.report()
let output = if report.blockers.is_empty() {
  Some(target.render(@sync.apply_alignment(plan, target.track())))
} else {
  None
}
```

Call `align_tracks` directly on arrays of `Span` to use other subtitle
formats. The plan owns its input times and rejects stale target timings.
Reports are detached copies. See the [public interface](pkg.generated.mbti)
and [algorithm and scenarios](DESIGN.md).

## Boundaries

* Ordered, non-overlapping intervals with positive duration from 0 through
  359999999 ms. At most 10000 cues per track, 4 million in-window pairs and
  60000 retained candidates after exact pruning. Split long or repetitive material into chapters.
* Numbered UTF-8 SRT, strict `HH:MM:SS,mmm --> HH:MM:SS,mmm`, LF or CRLF.
  Preserves BOM, IDs, line breaks, spacing, markup and payload. The CLI
  allows 8 MiB per file, including the final UTF-8 output. Even a
  preview checks the rendered size and re-parses successful corrections. The parser caps text at 8 Mi UTF-16 units and
  200000 split lines. Bare CR, NUL, timing settings, arrows in body text
  and missing cue separators are rejected.
* One-to-one, order-preserving pairing by default. Missing reference-only cues are
  reported. Unpaired target cues block automatic export unless explicitly bridged. No speech
  recognition, overlapping dialogue or video input.

## Different line breaks across languages

If one translation uses two adjacent cues for a single line of dialogue,
run `inspect reference.srt translation.srt --grouped`. Use the same flag
after the output path with `align`. The library equivalent is
`@sync.align_tracks(reference, target, grouped=true)`.

Each report anchor gives the starting indices and `target_count` and
`reference_count`. A grouped anchor consumes two consecutive cues on one
side and one on the other. Their internal pause must be at most 400 ms.
The output preserves both texts, durations and the pause. An anchor counts
once toward segment support. Neither side can use the same cue twice.
The end-to-end test divides the first English Sintel cue into two and still
restores all 26 Spanish cues byte for byte.

## Cuts, split lines and drift together

For an edited chapter, try `inspect reference.srt translation.srt --joint`.
Use `align reference.srt translation.srt -o corrected.srt --joint` after
checking the section clocks and links. In MoonBit use
`@sync.align_joint(reference.track(), target.track())`, `plan.report()`
and `target.render_joint(plan)`. The ordinary modes are unchanged.

The solver considers the cue grouping, cut positions and an independent
clock per section together. Each section needs four matched groups over at
least ten target seconds. Both outer endpoints must fit within 75 ms.
Rates can vary by ±6% from real time. Each target cue is kept, including
both parts of a split. Extra reference passages can fall between sections.
Check `unmatched_reference` before using the result. Near-tied paths and
invalid projected intervals block export.

Joint search accepts up to 10000 cues per track. Use a realistic
`--max-shift-ms` to limit candidate starts. When local bounds force a unique
grouping without bridges, the long-track solver works directly on the
group envelopes. General search uses an explicit stack and eight million
work units for the suffix scan and branching search. The number of groups in one
section is bounded by the tracks and available search work.
A limit error means no optimum was returned. Split within a verified
passage or narrow the window. See [search rules](DESIGN.md).

The [long-track tests](corridor_test.mbt) align 9600 cues against 10000
reference cues including 400 split pairs. A separate 3200-cue repeated
sequence must remain blocked until a verified pin identifies one copy.
These are synthetic checks with known timing, not a throughput claim.

Run `moon run scripts/e2e.mbtx -- wasm` to reproduce a mixed case. It
splits one English cue and stretches the Spanish timestamps by 25/24 and
20/19 on opposite sides of an edit with 2500 and 17500 ms added delays.
The corrected track must match all bytes of the original Spanish subtitles.
Millisecond rounding can make the fitted rate differ slightly from the
injected rate. This is a controlled experiment on real subtitle data.

### When a translation has an extra line

Start with `inspect ref.srt target.srt --joint`. If the reference omits a
line in an otherwise continuous passage, try `--joint --bridge` or
`@sync.align_joint(r, t, bridge=true)`. By default this allows one interior run of
one or two unmatched cues on one side per section. Use
`--joint --bridge --max-gaps 2` or `bridge=true, max_gaps=2` for two
separated omissions. The per-section cap is 1..10000. Each gap needs
two matched groups before another gap. Inspect `gaps` for each run's
section, insertion indices and counts on both tracks. At least two matched
groups must flank **each** side. Both enclosing gaps must be at most
20 seconds. No extrapolation at a section edge is allowed.

Target-only lines retain their text and receive the section clock. Inspect
`interpolated` for their zero-based indices and the possible start and end
ranges in milliseconds. These ranges assume the selected correspondence
and timing tolerance. They cannot confirm a line belongs in the cut.
Reference-only lines appear in `unmatched_reference`. To write a new file
use `align ref.srt target.srt -o out.srt --joint --bridge`.

The mixed Sintel test also removes cue 5 from the reference. Strict joint
mode then requests review. Bridge mode reports target index 4, keeps that
line and restores the original Spanish bytes.

### Resolve a repeated scene

If the same timing pattern occurs several times, inspect `sections` and
`alternate_sections`, including their starts, widths, clocks and costs.
`distinguishing_starts` gives the first differing group starts when there
are any. Verify the words or video at those positions before pinning one.
A pin changes the search space and cannot establish which scene you meant.

```sh
moon run cmd/moonsubsync --target wasm -- inspect ref.srt target.srt --joint --bridge
moon run cmd/moonsubsync --target wasm -- align ref.srt target.srt -o out.srt --joint --bridge --pin 1:1 --pin 13:13
```

CLI pins use **one-based target:reference positions** in file order, never
cue labels. Put them after `--joint` and optional `--bridge`, before the
optional search window. The corresponding library argument is
`pins=[{target: 0, reference: 0}, {target: 12, reference: 12}]`.
JSON and library indices are zero-based. Each pair fixes the start of
a match, including a possible split group. Pins must be unique, in range
and order-preserving. Conflicts return exit 1. A valid constraint with
no feasible alignment, or a remaining near tie, returns exit 2.

The offline demo repeats the edited, split, incomplete reference 700 seconds
later. It exercises refusal without pins, rejection of a malformed pin,
refusal with only one verified start and byte-exact recovery with two.
All transformations run in `scripts/e2e.mbtx` using the [credited
Sintel files](THIRD_PARTY.md).

## Correct a steadily drifting clock

Use this mode only when you know cue *i* in one track corresponds to cue
*i* in the other. Equal counts alone cannot establish that. It fits one
common rate and offset to all starts and ends. It cannot handle edits or
split cues at the same time.

```sh
moon run cmd/moonsubsync --target wasm -- inspect reference.srt slow.srt --same-order-clock
moon run cmd/moonsubsync --target wasm -- align reference.srt slow.srt -o corrected.srt --same-order-clock
```

The equivalent library calls are `@sync.fit_clock(reference.track(), target.track())`,
then `plan.report()` and `target.render_clock(plan)`. For raw spans use
`plan.apply(target.track())`. Clock mode explicitly changes durations.
Ordinary `render` continues to reject duration changes.

* Require equal counts, at least six cues and at least 30 seconds of target
  span. A rate within ±6% must fit both endpoints of every cue to 75 ms.
  If a constant offset also fits, try ordinary alignment instead.
* `rate_ppm` is the multiplier in millionths. `offset_ticks` is a decimal
  string in millionths of a millisecond. `feasible_ppm`, when present, is
  the inclusive rate interval meeting the endpoint tolerance before rounding.
* `worst_cue` and `max_error_ms` describe the largest rounded endpoint error.
  Here `--max-shift-ms` caps the largest absolute correction, reported as
  `max_shift_ms`. An unsafe fit returns exit 2 and writes nothing.

The end-to-end test stretches every Spanish Sintel timestamp by 25/24,
rounds to milliseconds and adds 2500 ms. The inferred multiplier is 960000
ppm. The corrected bytes match the original file. Applying clock mode to
the two-part delay instead produces a review blocker.

## Long tracks

`candidates` counts all compatible pairs. `pruned` counts pairs proven unable
to affect the winning path or the strongest rival, with ties retained.
The 1200-cue synthetic regression in [bounds_wbtest.mbt](bounds_wbtest.mbt)
has 68402 candidates in the default window. The solver keeps 3390 and
recovers both shifts exactly. Highly repetitive material can still exceed
the budget. No automatic window narrowing occurs.

## Development

```sh
moon fmt --check
moon fmt scripts/e2e.mbtx --check
moon info
moon check --deny-warn --target wasm,wasm-gc,js,native
moon test --deny-warn --target wasm,wasm-gc,js,native
moon run --deny-warn scripts/e2e.mbtx -- wasm
moon run --deny-warn scripts/e2e.mbtx -- native
```

Use Node.js for JS and a system C toolchain for native. CI runs these checks
on Linux, macOS and Windows. The library is licensed under
[Apache-2.0](LICENSE). [Fixture credits and sources](THIRD_PARTY.md).

## Calibrate a continuous variable-speed track

For a known continuous passage, verify a few matching **whole cues** by
ear. Pin the first and last target cues plus any interior matches. Both
boundaries of each pair must correspond. Unpinned cues can differ in
count or wording. CLI positions are one-based.

```sh
moon run cmd/moonsubsync --target wasm -- inspect examples/sintel/reference.srt examples/sintel/expected.srt --warp --pin 1:1 --pin 13:13 --pin 26:26
```

For export use `align REF TARGET -o NEW --warp --pin 1:1 ...`. In MoonBit,
`fit_warp(reference, target, pins~)` uses zero-based cue indices.
Inspect `plan.report().knots`, query `plan.project_ms(x)` within the anchor
range, and call `document.render_warp(plan)` for checked output.
Projection is a diagnostic even when export is blocked. The shift limit
applies to the projected target endpoints. A continuous cubic cannot
recover an edit discontinuity. Check the audio between anchors.

The example above is an identity control. Run
`moon run scripts/e2e.mbtx -- wasm` to inject quadratic drift into all
26 Spanish cues, restore three pinned pairs exactly and check that every
non-timing line survives.

## Joint search with continuous drift

Use `inspect REF TARGET --joint --curve` or
`align REF TARGET -o NEW --joint --curve`. Optional flags follow in
order, e.g. `--joint --curve --bridge --pin 1:1 --max-shift-ms 20000`.
In MoonBit call `align_joint(reference, target, curve=true)`.

Each candidate grouping and cut competes with its best supported clock.
An empty `knots` array indicates an affine section. For a curved section,
inspect the ordered knots and their local speeds. The scalar rate and
offset are its initial tangent only. Curves require at least eight
matched groups, one interior control and ten seconds. Noisy control
durations or abrupt speed changes may require reviewing the cut or
using verified pairs. For a bridged curve, the reported ranges are
conservative bounds from neighboring endpoints and the speed limit.

Run `moon run scripts/e2e.mbtx -- wasm` to align the deliberately
split English reference with the Spanish track under quadratic drift.
This example checks all 52 endpoints against the original track with
a 5 ms regression threshold and checks the non-timing lines exactly.
The solver's general fit limit remains 75 ms. The synthetic long-track
tests also exercise 10000 accelerating cues and a separate 1200-cue
sequence with 60 speed ramps, edits and split reference cues.

## Resolve a known edit

When the two best routes have the same group starts but different cuts,
inspect `distinguishing_cuts`. Verify where the new edition changes clock
before supplying a boundary. For example, this starts a new section at
the thirteenth cue on both tracks.

```sh
moon run cmd/moonsubsync --target wasm -- inspect examples/sintel/reference.srt examples/sintel/delayed.srt --joint --cut 13:13
```

`--pin` requires a match. `--cut` also forces a new section at that match.
Repeat either option before the shift limit. The library equivalent is
`align_joint(r, t, cuts=[{target: 12, reference: 12}])`. Positions in the
API and JSON start at zero. A cut includes its own pin, so do not repeat
the pair. Neither track may start at the cut. Each resulting section
still needs four matched groups spanning at least ten target seconds.

## Reuse a correction for another language

When several translations use the same cut and clock, choose a guide
whose timing pattern matches the reference well. A companion may have
different wording, cue lengths, splits and counts. Verify the common
source timeline independently. This command cannot detect a wrong edition.

```sh
moonsubsync transfer reference.srt guide.srt companion.srt --joint --curve
moonsubsync transfer reference.srt guide.srt companion.srt -o fixed.srt --joint --curve
```

The first command previews the result. Review the `guide` and
`transfer.section_by_cue` reports. Each companion cue must lie completely
inside one guide section, from its first matched start through its last
matched end. Interior pauses are included. Uncovered cues, ambiguous
guide fits and invalid output timings block the entire export (exit 2).
The reported maximum shift covers mapped companion endpoints only.

In MoonBit, call `let copy = joint.transfer(companion.track())`, inspect
`copy.report()`, then call `companion.render_transfer(copy)`. Reuse the
same joint plan for additional tracks. The Sintel end-to-end script
uses a delayed Spanish guide to restore the English companion.

## WebVTT files

The CLI detects a `WEBVTT` header with an optional UTF-8 BOM, independent
of the filename. Use `parse_webvtt(text)` for a library input. All correction
modes retain the target format. Transfer retains the companion format.
Choose a matching output extension. For example:

```sh
moonsubsync inspect reference.srt translation.vtt --joint
moonsubsync align reference.srt translation.vtt -o fixed.vtt --joint
```

* Use a one-line header followed by an empty line. Each cue needs text
  and a timing row with `MM:SS.mmm` or `HH:MM:SS.mmm` endpoints. Use
  spaces or tabs around the arrow. Blank lines separate blocks.
* IDs, cue settings, voice tags, line endings, `NOTE` blocks and pre-cue
  `STYLE` and `REGION` blocks survive unchanged. Settings and markup are
  opaque. Short timestamps expand if the correction crosses one hour.
* The same file size, line count and non-overlap limits apply as for SRT.
  Inline timestamp tags, external `X-TIMESTAMP-MAP` directives, overlapping cues, empty cues
  and bare carriage returns are rejected. This adapter covers standalone
  subtitle tracks and does not handle streaming time bases. A literal
  `X-TIMESTAMP-MAP` in a caption, identifier or comment is preserved.

## Realign changed phrasing

Try `inspect REF TARGET --joint --regroup` when a sentence spans three
cues on one track, or when both tracks split it at different words.
This adds 1:3, 3:1 and 2:2 matches to joint search. Place `--regroup`
before `--curve` and `--bridge`. Each internal gap must be at most 400 ms.
Only the outer boundaries are observations. The selected clock maps
each original cue separately. Review `internal_breaks` for the projected
end and following start inside a target group. Pinning an interior cue
prevents that group. The library option is `regroup=true`.

## Adaptive drift

Use `inspect REF TARGET --joint --adaptive` or
`align_joint(r, t, adaptive=true)` when fixed control positions fall on
unrepresentative cue durations. This selects the curve mode automatically.
The CLI accepts one of `--adaptive` and `--curve`. In the library adaptive
takes precedence. Inspect `sections[].knots` and `max_error_ms` before export.
All matched outer boundaries still count toward the 75 ms cap. A bad
endpoint can still force a cut or block the fit. The previous modes retain
their default behavior.

## Investigate a timing discrepancy

For two tracks with known equal cue order, run
`moonsubsync diagnose REFERENCE TARGET` or `diagnose_clock(r,t)`.
Use at least seven pairs. The command prints JSON and never writes a
subtitle. It can explain a failed fit even if no joint path survived.

* `suspects` lists zero-based cue indices. In `checks`, inspect `start`,
  `end` or `both` and the signed reference-minus-prediction errors.
* `changes` marks disagreement between local clocks with one supporting
  side. Several cues can flag the same transition. Review the region
  before choosing a cut.
* `unresolved` lacks agreement or support. The first and last three
  cues are `edges` and cannot receive a two-sided verdict.

Any suspect, change or unresolved interior returns 2. Edge entries alone
do not change the exit status. Inspect both tracks to identify which
one needs editing. Equal counts alone do not establish correspondence.
Run `moon run scripts/e2e.mbtx -- wasm` for a controlled 350 ms error.

## Review individual matches

Read `plan.report().confidence` or the joint CLI JSON in target order.
For example, filter with `jq '.confidence[] | select(.level == "review")'`.
Indices start at zero. A row includes the matching group, its section and
signed endpoint errors in ms (reference minus projection). Internal boundaries
of a split have no observation. A missing reference has an interpolation
range instead. Neighborhood evidence compares the group against independent
clocks fitted on either side, within the same section. Its indices count groups.

| Level | Interpretation, in priority order |
| --- | --- |
| unavailable | No complete path |
| review | A near tie changes this link or moves an endpoint over 75 ms, a group endpoint misses by over 50 ms, or interior neighbors fail to confirm the group |
| inferred | Grouped correspondence or interpolation without the above warnings |
| limited | Direct match within three groups of a section edge |
| supported | Direct match corroborated by both local clocks |

These are diagnostics, not probabilities. Check `blockers` before export.
A locally supported cue cannot clear a global ambiguity. A review flag alone
does not change the existing export policy. For example a 60 ms residual
can deserve inspection within a legal 75 ms fit.

## Review and export from the command line

Check the build with `moonsubsync --version`. The following examples assume
the files are in corresponding order and an editor has verified that cue
9 in the first file needs repair. CLI positions start at one. Report
indices start at zero, including the pairs returned by partition.

```sh
moonsubsync diagnose damaged.srt trusted.srt
moonsubsync repair damaged.srt trusted.srt 9
moonsubsync repair damaged.srt trusted.srt 9 -o corrected.srt
moonsubsync partition corrected.srt trusted.srt
```

Repair without `-o` previews the before and after times. Supply comma-separated
positions for multiple isolated corrections. The CLI caps changes at 1000 ms.
A rejected repair, missing partition or tied partition returns 2. An invalid
position or occupied output returns 1. A tie includes a representative
partition for inspection. No cut is applied automatically.

To return an edited companion from reference time to the original guide,
keep the same guide, reference, pins and clock options in both directions.

```sh
moonsubsync transfer ref.srt guide.srt original.srt -o moved.srt --joint
moonsubsync reverse ref.srt guide.srt moved.srt -o back.srt --joint
moonsubsync accuracy original.srt back.srt --tolerance-ms 0
```

Run `moon run scripts/e2e.mbtx -- wasm` to exercise both workflows using
the included Sintel files. The test creates temporary inputs under `_build`.

## Repair confirmed reference errors

After verifying the second track and its cue order, call
`repair_reference(reference, trusted, [4], max_change_ms=500)` for the fifth cue.
Only flagged endpoints change. Predictions from both sides are weighted by
support and all repairs are rechecked together. Selected cues must be more
than four positions apart. The function returns a new track or fails the
whole batch. Review it before using it as a guide.

## Locate cuts in known pairs

`partition_clock(reference, target)` requires identical cue order. Each
section needs four cues spanning at least ten target seconds. The search
minimizes section count and then the sum of per-section peak errors.
Inspect the rates and any tie before passing verified `cuts` to
`align_joint`. A changing speed can also explain a cut. The search rejects
incomplete paths and stops after 500,000 extensions without returning a
partial result.

## Move a companion back to the guide

Use `plan.reverse_transfer(companion)` for subtitles authored on the
corrected timeline. The returned transfer plan supports the usual
`report`, `apply` and `render_transfer` workflow. Each endpoint must have
one exact source millisecond inside the same guide section. Rounding
can skip or duplicate milliseconds, so even a forward projection can
require manual review on the way back.

## Measure an export against a checked track

Run `moonsubsync accuracy EXPECTED ACTUAL --tolerance-ms 75` on two
tracks with the same cue order. Exit 2 means at least one endpoint exceeds
the inclusive tolerance. The library equivalent is `measure_accuracy`.
Each cue contributes its larger absolute endpoint error to nearest-rank
median and p95. The absolute total includes both endpoints. Each consecutive
failure run reports inclusive zero-based indices and signed errors at
its first worst cue. This checks timings only. Verify correspondence first.

The offline Sintel example inserts one 350 ms error into 26 cues. Its p95
is still zero, while the maximum and failure run reveal the damaged cue.

## Review real translation differences

Run `moon run cmd/moonsubsync --target wasm -- accuracy examples/steel/es.srt examples/steel/de.srt`.
These [Tears of Steel timings](THIRD_PARTY.md) have no injected drift.
Exit 2 identifies cue 9 starting at 42.200 s in German and 43.000 s in
Spanish. Dutch cues 8 and 9 meet at 42.500 s where Spanish leaves a
one-second pause. Neither translation is automatically authoritative.
The offline suite checks refusal of a forced joint export and then
chooses the Spanish onset explicitly, comparing every other byte.

## Challenge one match

`moonsubsync replacement REF TARGET 7 --joint` re-solves the complete
track after forbidding the seventh cue's exact group (both starts and
widths). The library call is `plan.replacement(6)`. This finds a competing
match even when the best two original paths agree at that cue. Original
pins, cuts, speed modes, gap limits and shift window still apply.

Compare cost increase, changed target indices, symmetric cut differences,
signed endpoint movement and maximum displacement over the entire track.
A null replacement means no feasible path within these constraints.
A null link inside a replacement means interpolation. An exhausted search
raises an error. A tied replacement describes just one best alternative.
Replacement blockers describe projection failures. Baseline ambiguity
still returns exit 2. This diagnostic never writes or approves subtitles.
Each call costs a fresh search, so use it selectively.

## Measure scaling

Run `moon run cmd/bench --target wasm --release` or use `--target native`.
A deterministic 1,000 / 5,000 / 10,000 cue track alternates 300 and
1,200 ms offsets every 250 cues. A 1,500 ms window isolates the true
pairs. Each mode runs one warm-up and three measured solves, including
projection and confidence generation. The median excludes report copying.
Adaptive mode can choose affine sections here. This workload measures
the cost of enabling that search on piecewise shifts. See the 4,800-cue
test in `confidence_test.mbt` for curved tracks, splits and missing cues.

Every run requires exact reconstruction, section counts and complete
coverage. A median above 15 seconds fails as a coarse regression guard.
Linux CI records peak RSS for the whole native benchmark process using
GNU time. Compare only runs on similar hosts and compiler versions.
