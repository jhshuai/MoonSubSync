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
JS and Wasm-GC. No video decoding, transcription, translation, media frame-rate
metadata extraction or arbitrary markup conversion.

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
Only provably irrelevant pairs can be removed. Equal scores prefer lower
candidate indices (target order then reference order), restarting at zero.

## Keeping long tracks within budget

Before building the two-dimensional index, scan the admissible pairs twice.
Build a feasible path D of compatible same-index pairs with prefix and suffix
scores. For each off-diagonal pair (i,j) conflicting with D, form another
path using only D before min(i,j) and after max(i,j). Charge at most 2400
for each join, omitting a side whose contribution would be negative.
Since the two paths conflict, every winner excludes some pair in at least
one of them. Their lesser guaranteed score is therefore a lower bound on
both the winner and the best different pairing. Take the largest such bound,
or zero when there is no certificate.

A path through (i,j) scores at most its reward plus 1000 times the sum of
min(i,j) and min(T−i−1,R−j−1). Only discard strictly smaller upper bounds.
This preserves ties and candidate order. Poor diagonal agreement can make
the certificate ineffective. The 60000 retained-pair limit still applies.
The full-graph differential test compares winning anchors and rival witnesses
on 48 tracks, including repeated durations, cuts and unequal lengths.

## Split and joined cues

In grouped mode, the search adds 1:2 and 2:1 spans. The duration of the
two-cue side includes its gap (at most 400 ms). The joined span must pass
the same duration test and pays 150 points to prefer simpler explanations.
No text is concatenated. The two target cues, when present, move together.

The sweep sorts query and publication events separately. A state is
available only when its entire target range ends before or exactly at the
next range's start. The reference index records the trailing boundary and
queries the leading one. Mirroring the boundaries enforces the same rules
for the backward sweep. The pruning bound deducts the extra consumed cue
from the available suffix. The original one-to-one witnesses remain
feasible. A second exhaustive oracle checks the best and rival scores
on 70 small variable-width cases.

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

## Same-order clock fit

Given corresponding endpoint pairs (t,r) in milliseconds, each possible
integer rate p in [940000,1060000] yields intercept votes
v = 1000000r − pt. The minimax intercept is the midpoint of the extreme
votes. Use the lower middle tick when that midpoint is fractional. The
spread max(v) − min(v) is a maximum of affine differences and is convex.
Binary search the leftmost minimizing rate using adjacent spread values.
Two further binary searches find the inclusive rate interval for which
the spread is at most 150000000 ticks, equivalent to a common intercept
with endpoint errors at most 75 ms. A fit improving immediately outside
the allowed range is blocked, as is any fit compatible with unit rate.

All products use signed 64-bit integers. The timestamp cap and rate range
keep even the sum of two vote magnitudes below 10^15 ticks. Round projected
times to nearest milliseconds with ties away from zero, then check positive
lengths, ordering, timestamp bounds and the requested correction limit.
Time is O(N log 120001), with O(N) storage for the plan. Three small
fixtures also search all 120001 rates independently in the test suite.

## Joint chapter search

The joint mode searches entire explanations, without first committing to
a pairing under a translation-only or equal-count model. From a reachable
target boundary, try every ordered reference start. Enumerate 1:1, 1:2
and 2:1 extensions, using the same 400 ms internal gap limit as grouped
mode. Each link start must be inside the requested shift window. In affine mode prune
a timing prefix if the duration or relative start displacement is impossible
at any supported rate, or the smallest intercept spread already exceeds
150 ms. Adding observations cannot restore feasibility.

For every run of at least four links spanning ten target seconds, optimize
the minimax clock on all outer endpoints. Do not terminate a section at a
rate clipped by the ±6% boundary. Its cost is 1200 plus 180 per joined
pair and four times the maximum endpoint residual rounded to milliseconds.
These are heuristic units, with lower cost preferred. Each completed run
is an edge to its exact target and reference end boundaries.

Keep the two cheapest histories at each cell. The prefix scan over reference
ends accounts for skipped reference material without creating duplicate
skip paths. For a given next start all feasible suffixes have identical
incremental costs regardless of history. Consequently two histories suffice
for the two best complete paths. A margin of 100 or less requires review.
Final timestamp bounds, shift limit and cross-cut order are checked after
ranking. An unsafe winner never silently falls back to another fit.

The search is exhaustive within these rules and may branch exponentially.
Store exact end cells only for reachable boundaries. In each row, sweep
these ends in sorted order up to each start inside the shift window.
Include ends before the window since a cut may skip reference material.
Discard the row after expansion. An explicit stack schedules each
start, its alternatives and a final rewind in depth-first order.
Retained histories share immutable link prefixes. Only the two selected
routes materialize complete groups and cubic knots. The search has a
budget of eight million work units. Exhaustion
returns a limit error without publishing an incomplete optimum. Tests
compare both costs with exhaustive cut enumeration on small regular grids.

### Pruning and forced groups

Without bridges, relax the search by allowing free reference skips
anywhere and ignoring cross-group clock consistency. Let L[i] be the
latest reference start of any such suffix at target index i. Set L[n]
to the reference length. Scan backwards for the largest j with an
allowed group (m,k) satisfying j+k <= L[i+m]. Check the window, pins,
internal gaps and duration. An impossible suffix has L[i] = -1.
Since any earlier reference cursor can skip to j, the latest start alone
suffices. A true correspondence must survive this relaxation.

Walk forward and count feasible continuations until a fork. If there is
exactly one choice throughout, fix all groups and split at required cuts,
unused reference passages and impossible inter-group deltas. The total
grouping cost is identical for every partition. The cost comparisons
below exclude that constant. Keep original target indices for curve
controls and restore every interior timestamp during projection.

In each block, scan prefixes and suffixes with integer envelopes
of intercept votes and negated votes. Increasing endpoint times let us
remove dominated lines at the tail. Binary search for the active line at
each trial ppm gives O(n log n log 120001) time and O(n) space.
Reversing both coordinates allows the same scan on suffixes.

In affine mode each admissible whole block costs at most 1500. Any admissible two-way
split costs 2400–3000, below the 3600 minimum for three sections. Thus
the runner-up replaces exactly one block with its cheapest split. Fall
back to general search when a whole block fails or clipping could hide
a three-way alternative. Tests compare both scans to direct minimax fits
and exercise 10000 cues plus a separate 1200-cue split/merge workload.

Two full paths provide an upper bound on the runner-up cost. A partial
section already owes its prefix cost, grouping and gap penalties and
at least 1200 points. Prune only above the upper bound, keeping ties.
Two distinct cost-1200 witnesses prove ambiguity globally. Before the
full search, try at most eight whole-track affine fits in start order
on unpinned tracks. Only a single 1:1 section can attain that floor.
If the probe fails, run the normal solver. The probe and fixed-group
sweeps are separate from the branching budget. Differential tests
compare both costs with the optimizations disabled.

## Constrained gaps and timing uncertainty

The optional bridge search adds a skip of one or two cues in exactly one
track between consecutive matches. It costs 600 or 750 points respectively.
The default is one event per section. Each requires two adjacent matched
groups required on each side and a maximum bracket of 20000 ms in both
tracks. Skipped cues do not vote on rate or intercept. Competing skip
locations participate in the same two-history ranking as cuts and joins.
Each branch carries its gap count and the link index of the last skip.
Ending a section resets both. For repeated omissions, build the fitted
section's paired envelopes and feasible rate interval once and reuse
them for every target-only endpoint.

For each target-only endpoint x and feasible rate p, the possible intercepts
in ticks are [max(v)−75000000, min(v)+75000000]. Adding xp yields a convex
lower function and a concave upper function. Integer binary searches find
the smallest and largest projections over the entire feasible rate range.
The reported extremes are rounded to milliseconds. Each endpoint range is
marginal, so independent choices at the two extremes need not come from the
same clock. Export always uses the single fitted section clock. A white-box
test enumerates every feasible rate to check the bounds.

## Constraining competing paths

A pin fixes the starting indices of one correspondence. Sort a private
copy by target index and reject duplicates or reversals on either axis.
For each track, mark positions between pins with twice the number of pins
already passed, and pin number k (one-based) with 2k−1. Equal labels then
identify compatible open rectangles or the exact pinned point. Joining
two cues cannot consume a pin at the second position. A skip inside a
section cannot pass a pin. Since every target position must be covered,
the reference prefix scan cannot bypass a required pair either.

Recompute both cheapest histories under these constraints. Expose both
traces and their earliest differing starts as review evidence. If histories
differ only in the cut layout there may be no distinguishing starts.
A suggested position is not a recommendation to accept that hypothesis.
No constraint disables rate, timing, margin or export checks.

## Reproduction and roadmap

First demonstrate a known two-part delay on public Sintel timings, compare
against the unmodified target and check ties and omissions against small
exhaustive cases. All verification must run without a private service.
Later explore nonlinear speed changes and external
speech activity tracks. Each needs independent reference data and regression
checks before it can participate in automatic correction.

## Anchored nonlinear time mapping

Interpolate ordered corresponding times with a cubic Hermite segment per
interval. A shared tangent in integer ppm is the rounded harmonic mean
of adjacent rounded secants, using the nearest one at either extreme.
Coalesce shared times only when both coordinates agree. Check each exact
secant and the three derivative Bézier controls (left tangent, three
times the secant minus both tangents, right tangent) against 0.94–1.06.
The derivative is a convex combination of these controls. The certificate
is sufficient and conservative, so some valid curves can be rejected.

Evaluate with de Casteljau subdivision in units of 1/3000000 ms. Split
each control difference into quotient and remainder before multiplying
by elapsed time. The remainder product stays below 360000000² and
each interpolation rounds to the nearest internal unit. Convert to
integer milliseconds at the end and check every projected interval.
Complexity is O(p log p + n log p) for p pins and n cues. No times are
inferred outside the outer anchors.

## Selecting a curve during joint search

With curve search enabled a failed affine prefix can still extend.
Keep the start, duration and inter-group gap tests derived from the
speed bounds and the two endpoint errors. The backward pass uses the same shape set as forward enumeration.

Use the first start, the last end and internal starts whose zero-based
target index is divisible by four. Interior controls require at least
two groups on the left and two including themselves on the right.
Require eight groups and at least one interior control. Each tangent is
the corresponding ratio of outer group durations rounded to ppm. The
same derivative certificate as anchored mode applies. Every matched
start and end, including those held out of the control set, must fit
within 75 ms before conversion to millisecond timestamps. Grouping
changes which controls exist and how their speeds are measured.

Charge 200 additional points per curved section and break model ties
in favor of affine. This heuristic prefers a curve only when the
affine clock fails or the improvement exceeds 50 rounded milliseconds.
Rank distinct groupings, gaps and cuts after model selection. The
runner-up does not count a second model for the same correspondence.
For missing cues, intersect the forward and backward speed cones from
the adjacent matched endpoints with 75 ms slack. These bounds need
not be tight for the selected cubic.

For forced groups, scan prefixes and suffixes with the same controls.
When an interior knot enters the scan, freeze the completed interval.
Only the boundary interval changes on the next extension. Each such
interval spans a bounded number of groups, giving linear extra work.
A whole block costs at most 1700 and a split at most 3400, preserving
the two-section bound. Compare incremental scores with direct fits for
both directions, all four index phases and perturbed endpoints.

## Required edit boundaries

Merge verified cuts into the sorted correspondence grid. A break flag on
a target row permits only a fresh search from the paired start. The grid
prevents joins, bridges and skipped reference material from consuming
that match. The fixed grouping solver includes each break in its block
boundaries. Both solvers retain global indices, section costs and the
second-best route. Projection safety checks still run across boundaries.
For each competing path, scan the other path's sorted section starts to
report the first nonshared interior boundary in linear time.

## Companion tracks

Sweep ordered companion spans and the winning guide sections together.
Advance past a section when its last guide end is at or before the next
start. Require containment of both endpoints in the remaining section.
The first and last guide boundaries delimit support, including the full
extent of a split pair. Never extend a model into a gap between edits.
Use the same clock projection and shift limit as the guide. Check integer
rounding and cross-section order before export. Assignment is linear in
cues plus sections, with a binary knot lookup per curved projection.
Keep this API separate from applying a plan to its original input, whose
exact timing equality check remains mandatory.

## WebVTT timing adapter

Use the same ordered spans and projection checks as SRT. Split on
empty lines, distinguish metadata from cue blocks and record the row
of each timing pair. Preserve each endpoint's original precision and
hour field independently, the exact separator and the trailing settings.
Retain all remaining lines verbatim. Reject secondary timing domains
before matching, since shifting only the cue envelope would leave stale
internal timestamps. The SRT parser keeps its own strict grammar.

## Reversible clock fitting

During branching search, ordered target endpoints add lines to paired
integer envelopes. Equal-time votes from touching cues keep the dominant
intercept independently on each side. A journal records removed lines
and new insertions. Restoring both journal lengths on backtracking
reinstates the previous breakpoints exactly. Each trial rate requires
two binary searches, independent of the number of discarded votes.
The work budget charges envelope mutations, attempted extensions and
groups visited by the optional nonlinear fit. Direct endpoint scans
remain the test oracle for clipped and unclipped fits.

## Extended grouping

Each candidate consumes at most four cues in total. The extension costs
180 per additional cue on either side. Two independently matched pairs
therefore win over an equally accurate 2:2 envelope. A group cannot hide
a pinned start or cut on either axis. The suffix bound considers triples
when enabled, so a valid 3:1 suffix cannot be pruned by a pair-only bound.
No reference interior boundary is copied onto a translated cue.

## Adaptive knot placement

Within each proposed section the vertices are matched group starts and
the final group end. Each arc covers 2–7 groups, checks the existing
derivative certificate and measures both boundaries of every group.
Eight groups are required, guaranteeing an interior control. Minimize
the largest rounded arc error by taking the minimum over predecessors
of the larger of their path error and the new arc error. At equal cost
prefer the longer incoming arc. Keep the usual affine preference and
curve penalty. A prefix ending on a cue end requires a separate terminal
arc from the one used to continue to the next start.

Branching search pushes and pops one prefix score per extension. Each
scan examines at most 27 group intervals per vertex and direction.
Fixed correspondences evaluate all prefixes and suffixes in linear
additional time. Reconstruct the winning and competing controls with
the same forward recurrence. This optimum is over the specified control
graph, not arbitrary splines.

## Independent local timing checks

Exclude the cue under review. On each side fit the nearest four groups,
or three near the edge. Try the complete window first. If it fails,
try each single omission and retain the three-point consensus with the
smallest maximum endpoint error, breaking ties by earliest omission.
Every witness uses the supported integer clock and the 75 ms tolerance.
Keep the rate, support, omitted index and both signed prediction errors.

An isolated endpoint requires both predictions to be within 75 ms of
one another on both boundaries and to miss that endpoint by more than
75 ms in the same direction. When the clocks disagree and exactly one
explains the cue, report a possible regime change. Other disagreements
remain unresolved. No observation is removed from the alignment. The
fixed neighborhood bounds total diagnostic work linearly in cue count.

## Cue evidence

Index the two retained routes by original target position. Compare the full
group identity (both starts and both widths) separately from the maximum
absolute endpoint displacement in milliseconds. Both comparisons are absent
without a runner-up. A gap on both paths has unchanged identity, though its
projected time can differ. A margin of at most 100 cost units activates the
local ambiguity warning. More expensive alternatives remain visible. This
compares only the two retained solutions and cannot establish uniqueness.

Each matched envelope is withheld once from its neighborhood check. All
pieces share that check and the larger outer error for classification.
Only the first and last pieces carry the corresponding observed errors.
The 50 ms warning leaves 25 ms of headroom under the fitting tolerance.
Local affine disagreement can reflect acceleration as well as bad timing.
The pass uses linear storage and bounded neighbor windows, with two endpoint
projections per alternate cue. It never feeds the diagnosis back into fitting.

## Bounding a rolling clock

The earliest and latest votes remain on the upper envelope. Their
intercept difference lower-bounds the full spread. Evaluate the nearest
allowed integer secant rate once and intersect the search domain with
the interval where that difference is no larger than the trial spread
or 150 million ticks, whichever is smaller. Any discarded rate is worse
than a known candidate or infeasible. Empty intervals cannot recover by
adding observations. An exact 0.98 clock leaves one rate out of 120,001.
This counts candidates and makes no wall-clock performance claim.
