///|
/// Local evidence, independent of the plan-wide export decision. Errors
/// are observed minus projected milliseconds, only for observed endpoints.
/// Neighborhood indices (including excluded) refer to links in this section.
#derive(Eq, ToJson)
pub struct CueConfidence {
  target : Int32
  section : Int32?
  basis : String
  level : String
  link : JointLink?
  start_error_ms : Int32?
  end_error_ms : Int32?
  neighborhood : TimingCheck?
  interpolation : Interpolation?
  alternate_link_changed : Bool?
  alternate_delta_ms : Int32?
}

///|
/// Index both paths on the original track, so a changed grouping never
/// shifts comparisons for the rest of the film. Gaps have no correspondence.
fn link_index(parts : Array[JointSection], n : Int32) -> Array[JointLink?] {
  let index = Array::make(n, None)
  for part in parts {
    for link in part.links {
      for j in 0..<link.target_count {
        index[link.target + j] = Some(link)
      }
    }
  }
  index
}

///|
fn cue_evidence(
  report : JointReport,
  r : Array[Span],
  t : Array[Span],
  fitted : Array[Span],
  limit : Int32,
) -> Array[CueConfidence] {
  let n = t.length()
  let runner = report.alternate_sections
  let other = joint_project(runner, t, limit, [])
  let competing = link_index(runner, n)
  let close = match (report.cost, report.alternate_cost) {
    (Some(a), Some(b)) => b - a <= 100
    _ => false
  }
  let rows = Array::makei(n, target => CueConfidence::{
    target,
    section: None,
    basis: "unmatched",
    level: "unavailable",
    link: None,
    start_error_ms: None,
    end_error_ms: None,
    neighborhood: None,
    interpolation: None,
    alternate_link_changed: None,
    alternate_delta_ms: None,
  })
  for estimate in report.interpolated {
    let i = estimate.target
    rows[i] = { ..rows[i], interpolation: Some(estimate), }
  }
  for s, part in report.sections {
    let refs = part.links.map(g => {
      envelope_at(r, g.reference, g.reference_count)
    })
    let times = part.links.map(g => envelope_at(t, g.target, g.target_count))
    let mut next = part.links[0].target
    for j, g in part.links {
      let check = paired_check(refs, times, j)
      let stop = g.target + g.target_count
      let first = refs[j].start_ms - fitted[g.target].start_ms
      let last = refs[j].end_ms - fitted[stop - 1].end_ms
      for i = next; i < stop; i = i + 1 {
        let gap = i < g.target
        let link = if gap { None } else { Some(g) }
        let basis = if gap {
          "interpolated"
        } else if g.target_count > 1 || g.reference_count > 1 {
          "grouped"
        } else {
          "direct"
        }
        let changed = if other.is_empty() {
          None
        } else {
          Some(competing[i] != link)
        }
        let delta = other
          .get(i)
          .map(p => {
            (p.start_ms - fitted[i].start_ms)
            .abs()
            .max((p.end_ms - fitted[i].end_ms).abs())
          })
        // Do not let a fitted knot's zero training error override conflicting
        // neighbors. A near tie only downgrades cues affected by that tie.
        let conflict = close &&
          (changed == Some(true) || (delta is Some(d) && d > 75))
        let level = if conflict {
          "review"
        } else if gap {
          "inferred"
        } else if first.abs().max(last.abs()) > 50 ||
          (check.finding != "edge" && check.finding != "consistent") {
          "review"
        } else if basis == "grouped" {
          "inferred"
        } else if check.finding == "edge" {
          "limited"
        } else {
          "supported"
        }
        rows[i] = {
          ..rows[i],
          section: Some(s),
          link,
          basis,
          level,
          start_error_ms: if i == g.target {
            Some(first)
          } else {
            None
          },
          end_error_ms: if i == stop - 1 {
            Some(last)
          } else {
            None
          },
          neighborhood: if gap {
            None
          } else {
            Some(check)
          },
          alternate_link_changed: changed,
          alternate_delta_ms: delta,
        }
      }
      next = stop
    }
  }
  rows
}
