///|
/// A competing path must introduce at least one non-winning pair. The best
/// path through that pair is the sum of two sweeps minus its own reward.
fn solve(nodes : Array[Anchor], size : Int32) -> (Array[Anchor], Int32, Peak) {
  let forward = sweep(nodes, size, false)
  let mut winner = absent
  for id, entry in forward {
    winner = better(winner, { score: entry.score, id, })
  }
  let mut cursor = winner.id
  let used = Array::make(nodes.length(), false)
  let selected = []
  while cursor >= 0 {
    selected.push(nodes[cursor])
    used[cursor] = true
    cursor = forward[cursor].id
  }
  selected.rev_in_place()
  let backward = sweep(nodes, size, true)
  let mut rival = absent
  for id, a in nodes {
    if !used[id] {
      let score = forward[id].score + backward[id].score - a.reward
      rival = better(rival, { score, id, })
    }
  }
  (selected, winner.score, rival)
}

///|
fn fit(anchors : Array[Anchor], first : Int32, end : Int32) -> Segment {
  let offsets = []
  for i = first; i < end; i = i + 1 {
    offsets.push(anchors[i].shift_ms)
  }
  offsets.sort()
  let n = offsets.length()
  let shift = offsets[(n - 1) / 2]
  let early = shift - offsets[0]
  let late = offsets[n - 1] - shift
  {
    first: anchors[first].target,
    last: anchors[end - 1].target + anchors[end - 1].target_count - 1,
    shift_ms: shift,
    support: n,
    max_residual_ms: if early > late {
      early
    } else {
      late
    },
  }
}

///|
fn split_segments(anchors : Array[Anchor]) -> Array[Segment] {
  let groups = []
  let mut start = 0
  for i = 1; i <= anchors.length(); i = i + 1 {
    if i == anchors.length() ||
      (anchors[i].shift_ms - anchors[i - 1].shift_ms).abs() >= 800 {
      groups.push(fit(anchors, start, i))
      start = i
    }
  }
  groups
}

///|
fn missing(
  size : Int32,
  anchors : Array[Anchor],
  target : Bool,
) -> Array[Int32] {
  let matched = []
  for a in anchors {
    let (start, count) = if target {
      (a.target, a.target_count)
    } else {
      (a.reference, a.reference_count)
    }
    for i in 0..<count {
      matched.push(start + i)
    }
  }
  let gaps = []
  let mut j = 0
  for i in 0..<size {
    if j < matched.length() && matched[j] == i {
      j += 1
    } else {
      gaps.push(i)
    }
  }
  gaps
}

///|
fn project(
  spans : Array[Span],
  groups : Array[Segment],
  blockers : Array[String],
) -> Array[Span] {
  let corrected = spans.copy()
  for segment in groups {
    let at = segment.first + 1
    if segment.support < 3 {
      blockers.push(
        "cue \{at}: fewer than three anchors in segment; check the cut",
      )
    }
    if segment.max_residual_ms > 150 {
      blockers.push(
        "cue \{at}: shift residual exceeds 150 ms; check speed drift",
      )
    }
    for i = segment.first; i <= segment.last; i = i + 1 {
      let start_ms = spans[i].start_ms + segment.shift_ms
      let end_ms = spans[i].end_ms + segment.shift_ms
      corrected[i] = { start_ms, end_ms, }
      if start_ms < 0 ||
        end_ms > 359999999 ||
        (i > 0 && start_ms < corrected[i - 1].end_ms) {
        blockers.push(
          "cue \{i + 1}: correction would leave the timestamp range or overlap a preceding cue",
        )
      }
    }
  }
  corrected
}

///|
/// Infer piecewise translations without comparing text or relying on cue IDs.
/// Enable grouped matching to permit a single cue opposite two adjacent cues.
/// The default search window is five minutes in either direction.
///
/// ```mbt check
/// test {
///   let cues : Array[@moonsubsync.Span] = [
///     { start_ms: 0, end_ms: 900, },
///     { start_ms: 1000, end_ms: 2400, },
///     { start_ms: 3000, end_ms: 5100, },
///   ]
///   let plan = @moonsubsync.align_tracks(cues, cues)
///   assert_eq(plan.report().score, 3000)
///   assert_true(@moonsubsync.apply_alignment(plan, cues) == cues)
/// }
/// ```
pub fn align_tracks(
  reference : Array[Span],
  target : Array[Span],
  max_shift_ms~ : Int32 = 300000,
  grouped~ : Bool = false,
) -> Plan raise SyncError {
  validate(reference, "reference")
  validate(target, "target")
  if max_shift_ms < 0 || max_shift_ms > 359999999 {
    raise InvalidTrack("max_shift_ms must be in 0..359999999")
  }
  let (nodes, candidates) = pairs(reference, target, max_shift_ms, grouped)
  let (anchors, score, rival) = solve(nodes, reference.length())
  let segments = split_segments(anchors)
  let unmatched_target = missing(target.length(), anchors, true)
  let unmatched_reference = missing(reference.length(), anchors, false)
  let blockers = []
  if !unmatched_target.is_empty() {
    blockers.push(
      "target cue \{unmatched_target[0]+1} has no anchor; check the reference cut and search window",
    )
  }
  if rival.id >= 0 && score - rival.score <= 250 {
    blockers.push(
      "ambiguous pairing at target cue \{nodes[rival.id].target + 1}; narrow the window or supply a more specific reference",
    )
  }
  let corrected = project(target, segments, blockers)
  let evidence = {
    score,
    rival_score: if rival.id >= 0 {
      Some(rival.score)
    } else {
      None
    },
    rival_anchor: nodes.get(rival.id),
    candidates,
    pruned: candidates - nodes.length(),
    anchors,
    segments,
    unmatched_target,
    unmatched_reference,
    blockers,
  }
  { original: target.copy(), corrected, evidence, }
}

///|
/// Return a detached copy. Changing its arrays cannot authorize an export.
pub fn Plan::report(self : Plan) -> Report {
  let r = self.evidence
  {
    ..r,
    anchors: r.anchors.copy(),
    segments: r.segments.copy(),
    unmatched_target: r.unmatched_target.copy(),
    unmatched_reference: r.unmatched_reference.copy(),
    blockers: r.blockers.copy(),
  }
}

///|
/// Only the exact input timings used to compute the plan can be corrected.
pub fn apply_alignment(
  plan : Plan,
  target : Array[Span],
) -> Array[Span] raise SyncError {
  if plan.original != target {
    raise InvalidTrack("target timing changed; recompute the alignment")
  }
  if !plan.evidence.blockers.is_empty() {
    raise ReviewRequired(plan.evidence.blockers.join("; "))
  }
  plan.corrected.copy()
}
