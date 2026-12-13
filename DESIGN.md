# MoonSubSync design

## First complete workflow

* A translator has a time-correct reference and a delayed translation of
  the same cut. Run `inspect`, check the single offset and anchors, then
  `align` into a new SRT. The payload, durations and layout stay intact.
* An editor inserts an intro and an intermission. Compare both tracks,
  inspect the change in offset between successive groups of anchors and
  export the corrected translation. A boundary is between cues, not an
  assertion about the exact frame of an edit.
* A course author has two identical repeated demonstrations in the reference.
  Inspect the competing matches, use the reference from the right lesson
  or narrow the allowed shift, then rerun. Never export an unresolved tie.

## Contract

The portable library accepts ordered, non-overlapping half-open millisecond
intervals. `align_tracks(reference, target)` returns a read-only plan with
an inspectable report. `parse_srt` and `Document::render` adapt UTF-8 SRT.
`apply_alignment` checks the original timing track and refuses unsafe plans.
The CLI accepts two local files on Wasm or native. The library also targets
JS and Wasm-GC. No video decoding, transcription, translation, frame-rate
inference or arbitrary markup conversion.

Use duration-compatible pairs and strict order in both tracks. Score similar
durations positively and penalize changes in offset up to a fixed edit cost.
Solve the sparse longest path, reconstruct the winning pairs and score the
strongest path containing a different pair. Group anchors at large jumps,
fit robust median shifts, and validate every output interval. Preserve
unmatched data. Missing target anchors, weak segments, ambiguity, excessive
residuals or unsafe boundaries block export. Invalid inputs and resource
limits produce explicit errors.

## Objective and exact solver

For each target cue i and reference cue j let d be reference start minus
target start. Keep pairs within the requested shift window whose absolute
duration difference e is at most 250 ms. The reward is 1000 − 2e. Both
indices must increase strictly. Skipping a cue earns nothing. For a path
ending at pair v, compute

```text
F(v) = reward(v) + max(0, max over u preceding v of
                       F(u) - min(2400, 3 * abs(d(v) - d(u))))
```

The same recurrence on reversed indices yields B. The first match is free
of shift penalties. A jump of at least 800 ms costs 2400, so a new segment
needs several good anchors to justify a change. These constants are
heuristics. Exactness refers only to optimization over the retained pairs.

Each sweep queries a Fenwick prefix over reference positions strictly before
the current one. All queries for one target cue finish before their updates.
For every covered reference range store three maxima:

* F(u) − 2400 over the entire range,
* F(u) + 3d(u) for d(u) ≤ d(v), then subtract 3d(v),
* F(u) − 3d(u) for d(u) ≥ d(v), then add 3d(v).

The latter two are prefix and reversed prefix queries on a coordinate-
compressed shift axis. With R reference cues and K candidates, the sweeps
cost O(K log(R+1) log(K+1) + R) time and O(K log(R+1) + R) space.
Candidate generation additionally inspects every pair in the time window.
No pair is silently pruned to meet a budget. Equal scores prefer lower
candidate indices (target order then reference order), restarting at zero.

## Evidence and application

Trace parent pointers from the best end. For every pair outside the winning
path compute F(v) + B(v) − reward(v). Its prefix and suffix can be combined
because both indices increase strictly. The largest value is the strongest
path introducing a different pair. A strict subset of the winning pairs
does not count as a rival. The score gap is not a probability. A gap of
250 or less blocks export. The report retains a witness pair.

Split the winning path at each saturated transition. Translate each segment
by its lower median start offset, minimizing the sum of absolute deviations
for that group. This fit is separate from path scoring. Reject fewer than
three anchors, a maximum start deviation over 150 ms, any unpaired target,
or an invalid projected track. The solver never interpolates across
unsupported cues. A high score cannot prove the spoken words correspond.

The exhaustive oracle enumerates every strictly increasing sequence for
192 small cases, including negative prefixes. It checks the optimum, the
rival score and the reconstructed path independently of both Fenwick axes.

## Reproduction and roadmap

First demonstrate a known two-part delay on public Sintel timings, compare
against the unmodified target and check ties and omissions against small
exhaustive cases. All verification must run without a private service.
Later explore split and joined cues, bounded affine drift, and external
speech activity tracks. Each needs independent reference data and regression
checks before it can participate in automatic correction.
