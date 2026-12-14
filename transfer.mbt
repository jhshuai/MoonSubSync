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
  validate(input, "companion")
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
        let end = self.original[last.target + last.target_count - 1].end_ms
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
      let lo = self.original[part.links[0].target].start_ms
      let hi = self.original[last.target + last.target_count - 1].end_ms
      if span.start_ms < lo || span.end_ms > hi {
        blockers.push(
          "cue \{i+1}: outside section \{section+1} (\{lo}..\{hi} ms); check the cut and guide coverage",
        )
        continue
      }
      section_by_cue[i] = Some(section)
      let start_ms = part.project(span.start_ms)
      let end_ms = part.project(span.end_ms)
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
