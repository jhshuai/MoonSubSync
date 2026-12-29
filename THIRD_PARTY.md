# Sources and licenses

## Sintel

© copyright Blender Foundation | [durian.blender.org](https://durian.blender.org/)

The [Durian Open Movie Project](https://durian.blender.org/download/)
publishes its data under [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/).
See the [project attribution terms](https://durian.blender.org/sharing/).
The following files retain that license.

* [English](https://durian.blender.org/wp-content/content/subtitles/sintel_en.srt)
  is stored unchanged as `examples/sintel/reference.srt`.
  SHA-256 `4ed7e1f1bc5ff69fe33606960e4c048ba6766237bf33b132fef76e1a92cb64b2`.
* [Spanish](https://durian.blender.org/wp-content/content/subtitles/sintel_es.srt)
  is stored unchanged as `examples/sintel/expected.srt`.
  SHA-256 `02672e534f02321121ea2b8cc7fdac634112b6689021d1f8ed01ed26adc0e639`.
* `examples/sintel/delayed.srt` modifies only the Spanish timestamps.
  The first 12 cues move 2500 ms later and the following 14 move 17500 ms
  later. The independent generator in `scripts/e2e.mbtx` verifies this
  transformation on every run. To generate a missing fixture use
  `moon run scripts/e2e.mbtx -- --make-fixture`.

## Implementation and workflow

* [MoonBit core](https://github.com/moonbitlang/core) is used under
  Apache-2.0. The Apache license text was sourced from
  [MoonPlanWatch](https://github.com/jhshuai/moonplanwatch/blob/main/LICENSE).
* The bounded file-reading pattern and CI setup were adapted from
  [BatchContour](https://github.com/cosettese/batchcontour) (Apache-2.0).
  The CLI here decodes strict UTF-8 with BOM preservation, refuses existing
  outputs and runs the subtitle alignment workflow.
* [ffsubsync](https://github.com/smacke/ffsubsync) and
  [alass](https://github.com/kaegi/alass) informed the use cases. No code,
  test cases or scoring parameters were imported from either project.
* The small synthetic tracks and exhaustive search oracle are local tests.
  The optimized solver uses prefix-maximum Fenwick trees and a
  problem-specific capped transition cost.

## Mixed-edit tests

The runnable joint tests in `scripts/e2e.mbtx` also derive temporary fixtures
from the two CC BY 3.0 tracks credited above. They split the first English
cue, remove English cue 5 (also cue 9 in the two-gap test) and repeat the edited reference
700 seconds later in the ambiguity test. Spanish timestamps use factors
25/24 and 20/19, rounded to milliseconds, followed by delays of 2500 and
17500 ms. These are controlled edits, not separately sourced translations.
The synthetic chapter fixtures and exhaustive cost and timing checks are
local tests.

The warp exercise in the same script uses the credited Spanish track
with an artificial delay of 2500 + round(t² / 50000000) milliseconds
for each original timestamp t in milliseconds. The analytic and boundary
fixtures for cubic interpolation are local tests.
The automatic curve test combines that delay with the split English
reference described above. Long-track ramps, repeated passages and
timing perturbations in the MoonBit tests are generated locally.
The companion test applies the existing two-delay fixture generator to
the same credited English subtitle and compares the restoration to it.

## WebVTT

The timing grammar and block layout follow a subset of the
[W3C WebVTT specification](https://www.w3.org/TR/webvtt1/).
No specification text, implementation code or test vectors were copied.
The WebVTT unit fixtures are local. The end-to-end script converts the
credited Spanish tracks to temporary WebVTT with a header, a comment,
CRLF, alternate arrow spacing and a cue alignment setting.

The regrouping exercise divides the same first English Sintel cue into three parts with two synthetic labels. All changes are temporary.

The diagnostic fixture extends the ninth Spanish Sintel cue by 350 ms in a temporary copy.

## Tears of Steel

© Blender Foundation / Blender Institute, [Tears of Steel](https://mango.blender.org/about/),
[CC BY 3.0](https://creativecommons.org/licenses/by/3.0/). Timing fixtures
in `examples/steel` retain the 76 start/end pairs per file from the
[official subtitle downloads](https://mango.blender.org/download/).
Dialogue is replaced with language and sequence labels. Numbering and
newlines are normalized. Upstream SHA-256 values:

* [Spanish](https://download.blender.org/demo/movies/ToS/subtitles/TOS-es.srt) `b1936989cf42eda28988ec9120a80b7303562ea6429e49441160ba688da39a5c`
* [German](https://download.blender.org/demo/movies/ToS/subtitles/TOS-de.srt) `666685daa9064a5a59144e47bddd2d570bbdda199df6e4e39f3273e479ab1f4b`
* [Dutch](https://download.blender.org/demo/movies/ToS/subtitles/TOS-nl.srt) `1146fe8a924306d680d9b7c82cf652e56e9f1ed28c81142fa477daee04b45b58`
