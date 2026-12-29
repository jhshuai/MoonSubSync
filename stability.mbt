///|
/// Evidence for the best complete path avoiding one exact correspondence.
/// Millisecond deltas are alternative minus baseline. All indices are zero-based.
#derive(Eq, ToJson)
pub struct Replacement {
  cost_increase : Int32
  tied : Bool
  link : JointLink?
  start_delta_ms : Int32
  end_delta_ms : Int32
  max_displacement_ms : Int32
  changed_targets : Array[Int32]
  changed_cuts : Array[CuePin]
  blockers : Array[String]
}

///|
/// Re-solve with the selected cue's entire match forbidden. None means
/// infeasible under the original options. Budget exhaustion raises an error.
///
/// ```mbt check
/// test {
///   let t : Array[@moonsubsync.Span] = Array::makei(5, i => {
///     start_ms: i * 4000,
///     end_ms: i * 4000 + 1000,
///   })
///   assert_true(@moonsubsync.align_joint(t, t).replacement(2) is None)
/// }
/// ```
pub fn JointPlan::replacement(
  self : JointPlan,
  target : Int32,
) -> Replacement? raise SyncError {
  let e = self.evidence
  let r = self.reference
  let t = self.original
  guard target >= 0 && target < t.length() else {
    raise InvalidTrack("replacement index outside target")
  }
  guard e.cost is Some(cost) && e.confidence[target].link is Some(excluded) else {
    raise ReviewRequired(
      "select a matched cue in a complete path; gaps have no link to exclude",
    )
  }
  let base = pin_grid(e.pins, r.length(), t.length(), cuts=e.cuts)
  let paths = search_joint(
    r,
    t,
    self.limit,
    self.bridge,
    { ..base, excluded: Some(excluded), },
    self.curve,
    adaptive=self.adaptive,
    regroup=self.regroup,
    max_gaps=self.max_gaps,
  )
  guard paths.get(0) is Some(best) else { return None }
  let sections = best.trace(r, t)
  let blockers = []
  let alt = joint_project(sections, t, self.limit, blockers)
  let links = link_index(sections, t.length())
  let changed_targets = []
  let mut max_displacement_ms = 0
  for i, span in alt {
    if links[i] != e.confidence[i].link {
      changed_targets.push(i)
    }
    let old = self.corrected[i]
    max_displacement_ms = max_displacement_ms
      .max((span.start_ms - old.start_ms).abs())
      .max((span.end_ms - old.end_ms).abs())
  }
  Some({
    cost_increase: best.cost - cost,
    tied: paths.length() > 1 && paths[1].cost == best.cost,
    link: links[target],
    start_delta_ms: alt[target].start_ms - self.corrected[target].start_ms,
    end_delta_ms: alt[target].end_ms - self.corrected[target].end_ms,
    max_displacement_ms,
    changed_targets,
    changed_cuts: cut_changes(e.sections, sections, t.length()),
    blockers,
  })
}

///|
/// At the same target boundary a changed reference removes one cut and adds another.
fn cut_changes(
  before : Array[JointSection],
  after : Array[JointSection],
  n : Int32,
) -> Array[CuePin] {
  fn positions(parts : Array[JointSection]) -> Array[Int32] {
    let xs = Array::make(n, -1)
    for i in 1..<parts.length() {
      let g = parts[i].links[0]
      xs[g.target] = g.reference
    }
    xs
  }
  let a = positions(before)
  let b = positions(after)
  let changes = []
  for i in 1..<n {
    if a[i] != b[i] {
      if a[i] >= 0 {
        changes.push(CuePin::{ target: i, reference: a[i], })
      }
      if b[i] >= 0 {
        changes.push(CuePin::{ target: i, reference: b[i], })
      }
    }
  }
  changes
}
