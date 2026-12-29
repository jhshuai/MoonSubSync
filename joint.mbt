///|
/// One monotone correspondence. Indices start at zero. Counts include
/// all pieces of a split cue, but only its two outer timestamps are fitted.
#derive(Eq, ToJson)
pub struct JointLink {
  target : Int32
  reference : Int32
  target_count : Int32
  reference_count : Int32
}

///|
/// Empty knots mean an affine clock. Otherwise use the knots for projection.
/// The rate and offset describe the initial tangent in ppm and microticks.
#derive(Eq, ToJson)
pub struct JointSection {
  knots : Array[Knot]
  links : Array[JointLink]
  rate_ppm : Int32
  offset_ticks : Int64
  max_error_ms : Int32
}

///|
/// Projected gap between consecutive pieces inside one target group.
/// The left cue is indexed from zero. A zero gap is allowed.
#derive(Eq, ToJson)
pub struct ProjectedBreak {
  left_target : Int32
  end_ms : Int32
  next_start_ms : Int32
}

///|
#derive(Eq, ToJson)
pub struct JointReport {
  cost : Int32?
  alternate_cost : Int32?
  alternate_sections : Array[JointSection]
  pins : Array[CuePin]
  cuts : Array[CuePin]
  distinguishing_cuts : Array[CuePin]
  distinguishing_starts : Array[CuePin]
  sections : Array[JointSection]
  unmatched_reference : Array[Int32]
  internal_breaks : Array[ProjectedBreak]
  gaps : Array[JointGap]
  confidence : Array[CueConfidence]
  interpolated : Array[Interpolation]
  blockers : Array[String]
}

///|
struct JointPlan {
  reference : Array[Span]
  bridge : Bool
  max_gaps : Int32
  regroup : Bool
  curve : Bool
  adaptive : Bool
  original : Array[Span]
  corrected : Array[Span]
  evidence : JointReport
  limit : Int32
}

///|
fn copy_sections(parts : Array[JointSection]) -> Array[JointSection] {
  parts.map(part => JointSection::{
    ..part,
    knots: part.knots.copy(),
    links: part.links.copy(),
  })
}

///|
/// Read diagnostic evidence without exposing the mutable plan storage.
pub fn JointPlan::report(self : JointPlan) -> JointReport {
  let e = self.evidence
  {
    ..e,
    sections: copy_sections(e.sections),
    alternate_sections: copy_sections(e.alternate_sections),
    pins: e.pins.copy(),
    cuts: e.cuts.copy(),
    distinguishing_cuts: e.distinguishing_cuts.copy(),
    distinguishing_starts: e.distinguishing_starts.copy(),
    unmatched_reference: e.unmatched_reference.copy(),
    internal_breaks: e.internal_breaks.copy(),
    gaps: e.gaps.copy(),
    confidence: e.confidence.copy(),
    interpolated: e.interpolated.copy(),
    blockers: e.blockers.copy(),
  }
}

///|
/// Reject changed timing tracks and unresolved alternatives before export.
pub fn JointPlan::apply(
  self : JointPlan,
  input : Array[Span],
) -> Array[Span] raise SyncError {
  if input != self.original {
    raise InvalidTrack("target timing changed; recompute the joint fit")
  }
  if !self.evidence.blockers.is_empty() {
    raise ReviewRequired(self.evidence.blockers.join("; "))
  }
  self.corrected.copy()
}

///|
/// Rewrite every target cue in its original position, including the
/// internal boundary of a split pair. Never concatenate translated text.
pub fn Document::render_joint(
  self : Document,
  plan : JointPlan,
) -> String raise SyncError {
  self.rewrite(plan.apply(self.track()), true)
}

///|
fn JointSection::project(self : JointSection, x : Int32) -> Int32 {
  if self.knots.is_empty() {
    rounded_ms(x.to_int64() * self.rate_ppm.to_int64() + self.offset_ticks)
  } else {
    cubic_at(self.knots, x)
  }
}

///|
fn joint_project(
  parts : Array[JointSection],
  input : Array[Span],
  limit : Int32,
  blockers : Array[String],
) -> Array[Span] {
  let output = []
  let mut previous = 0
  for part in parts {
    let last = part.links[part.links.length() - 1]
    for i = part.links[0].target; i < last.target + last.target_count; i = i + 1 {
      let t = input[i]
      let start_ms = part.project(t.start_ms)
      let end_ms = part.project(t.end_ms)
      if start_ms < previous || end_ms <= start_ms || end_ms > 359999999 {
        blockers.push(
          "cue \{i+1}: invalid interval after scaling or overlap across an edit",
        )
      }
      if (start_ms - t.start_ms).abs() > limit ||
        (end_ms - t.end_ms).abs() > limit {
        blockers.push("cue \{i+1}: joint correction exceeds max_shift_ms")
      }
      output.push(Span::{ start_ms, end_ms, })
      previous = end_ms
    }
  }
  output
}

///|
/// Fit a chapter of edited material with unknown cue splits and per-section
/// clock rates. Each cuts~ pair forces a new section at that group start.
/// With bridge=true, max_gaps~ limits separate interior omissions per section.
/// Use adaptive=true for residual-driven knot placement instead of fixed spacing.
/// Enable regroup~ for 1:3, 3:1 and 2:2 outer-envelope matching.
/// Call report() to inspect cuts and competing explanations.
///
/// ```mbt check
/// test {
///   let track : Array[@moonsubsync.Span] = Array::makei(5, i => {
///     start_ms: i * 4000,
///     end_ms: i * 4000 + 1200,
///   })
///   let plan = @moonsubsync.align_joint(track, track)
///   assert_true(plan.apply(track) == track)
/// }
/// ```
pub fn align_joint(
  reference : Array[Span],
  target : Array[Span],
  max_shift_ms~ : Int32 = 300000,
  bridge~ : Bool = false,
  max_gaps~ : Int32 = 1,
  regroup~ : Bool = false,
  curve~ : Bool = false,
  adaptive~ : Bool = false,
  pins~ : Array[CuePin] = [],
  cuts~ : Array[CuePin] = [],
) -> JointPlan raise SyncError {
  validate(reference, "reference")
  validate(target, "target")
  if max_shift_ms < 0 || max_shift_ms > 359999999 {
    raise InvalidTrack("max_shift_ms must be in 0..359999999")
  }
  if max_gaps < 1 || max_gaps > 10000 || (!bridge && max_gaps != 1) {
    raise InvalidTrack("max_gaps must be in 1..10000 and requires bridge mode")
  }
  let grid = pin_grid(pins, reference.length(), target.length(), cuts~)
  let routes = search_joint(
    reference,
    target,
    max_shift_ms,
    bridge,
    grid,
    curve,
    adaptive~,
    regroup~,
    max_gaps~,
  )
  let alternate_sections = if routes.length() > 1 {
    routes[1].trace(reference, target)
  } else {
    []
  }
  let sections = if routes.is_empty() {
    []
  } else {
    routes[0].trace(reference, target)
  }
  let distinguishing_starts = differing_starts(sections, alternate_sections)
  let blockers = []
  if routes.is_empty() && !cuts.is_empty() {
    blockers.push(
      "no complete fit respects the cuts; verify group starts and allow four groups over ten seconds per section",
    )
  } else if routes.is_empty() && !pins.is_empty() {
    blockers.push(
      "no complete fit respects the supplied pins; check the positions and shift window",
    )
  } else if routes.is_empty() {
    blockers.push(
      "no complete joint fit; check cue order, short sections and unmatched target lines",
    )
  } else if routes.length() > 1 && routes[1].cost - routes[0].cost <= 100 {
    blockers.push(
      if distinguishing_starts.is_empty() {
        "ambiguous joint fit; inspect distinguishing_cuts and supply a verified cut"
      } else {
        "ambiguous joint fit; compare alternate_sections and pin a verified corresponding group start"
      },
    )
  }
  let used = Array::make(reference.length(), false)
  for part in sections {
    for a in part.links {
      for i in 0..<a.reference_count {
        used[a.reference + i] = true
      }
    }
  }
  let unmatched_reference = []
  for i, seen in used {
    if !seen {
      unmatched_reference.push(i)
    }
  }
  let corrected = joint_project(sections, target, max_shift_ms, blockers)
  let internal_breaks = []
  for section in sections {
    for link in section.links {
      for offset in 1..<link.target_count {
        let left_target = link.target + offset - 1
        internal_breaks.push(ProjectedBreak::{
          left_target,
          end_ms: corrected[left_target].end_ms,
          next_start_ms: corrected[left_target + 1].start_ms,
        })
      }
    }
  }
  let evidence = JointReport::{
    confidence: [],
    internal_breaks,
    pins: grid.sorted.filter(p => !grid.breaks[p.target]),
    cuts: grid.sorted.filter(p => grid.breaks[p.target]),
    distinguishing_cuts: differing_cuts(sections, alternate_sections),
    alternate_sections,
    distinguishing_starts,
    sections,
    unmatched_reference,
    gaps: joint_gaps(sections),
    interpolated: interpolations(sections, reference, target),
    blockers,
    cost: routes.get(0).map(p => p.cost),
    alternate_cost: routes.get(1).map(p => p.cost),
  }
  let evidence = {
    ..evidence,
    confidence: cue_evidence(
      evidence, reference, target, corrected, max_shift_ms,
    ),
  }
  {
    reference: reference.copy(),
    bridge,
    max_gaps,
    regroup,
    curve,
    adaptive,
    original: target.copy(),
    corrected,
    evidence,
    limit: max_shift_ms,
  }
}
