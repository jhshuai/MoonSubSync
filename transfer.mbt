///|
/// One entry per additional cue. A missing section means the cue does
/// not fit inside one supported interval or the guide was blocked.
#derive(Eq, ToJson)
pub struct TransferReport {
  section_by_cue : Array[Int32?]
  max_shift_ms : Int32
  blockers : Array[String]
}

///|
pub struct TransferPlan {
  priv original : Array[Span]
  priv corrected : Array[Span]
  priv evidence : TransferReport
}

///|
/// Project another language track authored on the same timeline as the
/// guide. Reject uncovered intervals, even when the nearest clock is affine.
///
/// ```mbt check
/// test {
///   let t : Array[@moonsubsync.Span] = Array::makei(5, i => {
///     start_ms: i * 4000,
///     end_ms: i * 4000 + 1200,
///   })
///   let joint = @moonsubsync.align_joint(t, t)
///   let extra : Array[@moonsubsync.Span] = [{ start_ms: 2000, end_ms: 3900, }]
///   assert_true(joint.transfer(extra).apply(extra) == extra)
/// }
/// ```
pub fn JointPlan::transfer(
  self : JointPlan,
  input : Array[Span],
) -> TransferPlan raise SyncError {
  self.map_companion(input, false)
}

///|
/// Move a reference-timeline companion back to the guide timeline.
/// Require exactly one source millisecond for every endpoint.
///
/// ```mbt check
/// test {
///   let t : Array[@moonsubsync.Span] = Array::makei(5, i => {
///     start_ms: i * 4000,
///     end_ms: i * 4000 + 1000,
///   })
///   assert_true(@moonsubsync.align_joint(t, t).reverse_transfer(t).apply(t) == t)
/// }
/// ```
pub fn JointPlan::reverse_transfer(
  self : JointPlan,
  input : Array[Span],
) -> TransferPlan raise SyncError {
  self.map_companion(input, true)
}

///|
/// Find the left edge of the preimage of y in the closed support interval.
/// A monotone rounded projection can skip a value or repeat it.
fn JointSection::invert(
  self : JointSection,
  y : Int32,
  start : Int32,
  stop : Int32,
) -> Int32? {
  let mut lo = start
  let mut hi = stop
  while lo < hi {
    let mid = (lo + hi) / 2
    if self.project(mid) < y {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  if self.project(lo) != y || (lo < stop && self.project(lo + 1) == y) {
    None
  } else {
    Some(lo)
  }
}

///|
fn JointPlan::map_companion(
  self : JointPlan,
  input : Array[Span],
  reverse : Bool,
) -> TransferPlan raise SyncError {
  validate(input, "companion")
  let support = if reverse { self.corrected } else { self.original }
  let parts = self.evidence.sections
  let blockers = []
  let section_by_cue : Array[Int32?] = Array::make(input.length(), None)
  let corrected = []
  let mut section = 0
  let mut previous = 0
  let mut movement = 0
  if !self.evidence.blockers.is_empty() {
    blockers.push(
      "resolve the guide first: " + self.evidence.blockers.join("; "),
    )
  } else {
    for i, span in input {
      while section < parts.length() {
        let links = parts[section].links
        let last = links[links.length() - 1]
        let end = support[last.target + last.target_count - 1].end_ms
        if end > span.start_ms {
          break
        }
        section += 1
      }
      if section == parts.length() {
        blockers.push("cue \{i+1}: beyond the last guide section")
        continue
      }
      let part = parts[section]
      let last = part.links[part.links.length() - 1]
      let lo = support[part.links[0].target].start_ms
      let hi = support[last.target + last.target_count - 1].end_ms
      if span.start_ms < lo || span.end_ms > hi {
        blockers.push(
          "cue \{i+1}: outside section \{section+1} (\{lo}..\{hi} ms); check the cut and guide coverage",
        )
        continue
      }
      let (start_ms, end_ms) = if reverse {
        let a = self.original[part.links[0].target].start_ms
        let b = self.original[last.target + last.target_count - 1].end_ms
        guard part.invert(span.start_ms, a, b) is Some(x) &&
          part.invert(span.end_ms, a, b) is Some(y) else {
          blockers.push(
            "cue \{i+1}: no unique inverse at millisecond precision; verify both endpoints",
          )
          continue
        }
        (x, y)
      } else {
        (part.project(span.start_ms), part.project(span.end_ms))
      }
      section_by_cue[i] = Some(section)
      let shift = (start_ms - span.start_ms)
        .abs()
        .max((end_ms - span.end_ms).abs())
      movement = movement.max(shift)
      if shift > self.limit {
        blockers.push(
          "cue \{i+1}: companion correction exceeds the guide shift limit",
        )
      }
      if start_ms < previous || end_ms <= start_ms || end_ms > 359999999 {
        blockers.push("cue \{i+1}: invalid interval after companion projection")
      }
      previous = end_ms
      corrected.push(Span::{ start_ms, end_ms, })
    }
  }
  {
    original: input.copy(),
    corrected,
    evidence: { section_by_cue, max_shift_ms: movement, blockers, },
  }
}

///|
/// Return a detached assignment and diagnostics for all cues.
pub fn TransferPlan::report(self : TransferPlan) -> TransferReport {
  let e = self.evidence
  { ..e, section_by_cue: e.section_by_cue.copy(), blockers: e.blockers.copy(), }
}

///|
/// Require the same companion timing track used for review.
pub fn TransferPlan::apply(
  self : TransferPlan,
  input : Array[Span],
) -> Array[Span] raise SyncError {
  if input != self.original {
    raise InvalidTrack("companion timing changed; repeat the transfer")
  }
  if !self.evidence.blockers.is_empty() {
    raise ReviewRequired(self.evidence.blockers.join("; "))
  }
  self.corrected.copy()
}

///|
/// Only replace the companion's timestamps after a complete transfer.
pub fn Document::render_transfer(
  self : Document,
  plan : TransferPlan,
) -> String raise SyncError {
  self.rewrite(plan.apply(self.track()), true)
}
