///|
/// A target cue without a direct match. Ranges are inclusive extremal
/// projections for affine clocks, conservative speed bounds for curves.
#derive(Eq, ToJson)
pub struct Interpolation {
  target : Int32
  start_range_ms : (Int32, Int32)
  end_range_ms : (Int32, Int32)
}

///|
/// At fixed rate p the admissible intercepts are [high-75ms,low+75ms].
/// Adding x*p gives a convex lower and a concave upper projection bound.
/// Optimize on the whole feasible grid, not just at its endpoints.
fn projection_range(
  clock : RollingClock,
  interval : (Int32, Int32),
  x : Int32,
) -> (Int32, Int32) {
  fn extreme(lower : Bool) -> Int32 {
    fn value(p : Int32) -> Int64 {
      let band = clock.band(p)
      let base = x.to_int64() * p.to_int64()
      if lower {
        base + band.high - 75000000L
      } else {
        -(base + band.low + 75000000L)
      }
    }
    let mut lo = interval.0
    let mut hi = interval.1
    while lo < hi {
      let mid = (lo + hi) / 2
      if value(mid) <= value(mid + 1) {
        hi = mid
      } else {
        lo = mid + 1
      }
    }
    rounded_ms(if lower { value(lo) } else { -value(lo) })
  }
  (extreme(true), extreme(false))
}

///|
fn envelope_at(track : Array[Span], first : Int32, count : Int32) -> Span {
  { start_ms: track[first].start_ms, end_ms: track[first + count - 1].end_ms, }
}

///|
fn interpolations(
  parts : Array[JointSection],
  r : Array[Span],
  t : Array[Span],
) -> Array[Interpolation] raise SyncError {
  let estimates = []
  for part in parts {
    let mut cached : (RollingClock, (Int32, Int32))? = None
    let mut next = part.links[0].target
    for index, link in part.links {
      if next < link.target {
        if !part.knots.is_empty() {
          let left = part.links[index - 1]
          let a = r[left.reference + left.reference_count - 1].end_ms
          let b = r[link.reference].start_ms
          let x = t[next - 1].end_ms
          let y = t[link.target].start_ms
          fn bounds(z : Int32) -> (Int32, Int32) {
            let before = (z - x).to_int64()
            let after = (y - z).to_int64()
            let lo = (a - 75 + rounded_ms(before * 940000L)).max(
              b - 75 - rounded_ms(after * 1060000L),
            )
            let hi = (a + 75 + rounded_ms(before * 1060000L)).min(
              b + 75 - rounded_ms(after * 940000L),
            )
            (lo.max(0), hi.min(359999999))
          }
          for i = next; i < link.target; i = i + 1 {
            estimates.push(Interpolation::{
              target: i,
              start_range_ms: bounds(t[i].start_ms),
              end_range_ms: bounds(t[i].end_ms),
            })
          }
          next = link.target + link.target_count
          continue
        }
        let (clock, interval) = match cached {
          Some(data) => data
          None => {
            let refs = part.links.map(a => {
              envelope_at(r, a.reference, a.reference_count)
            })
            let times = part.links.map(a => {
              envelope_at(t, a.target, a.target_count)
            })
            guard feasible_rates(refs, times, part.rate_ppm) is Some(range) else {
              raise ReviewRequired("no consistent clock for interpolation")
            }
            let model = RollingClock::new()
            for k, x in times {
              model.observe(x, refs[k])
            }
            cached = Some((model, range))
            (model, range)
          }
        }
        for i = next; i < link.target; i = i + 1 {
          estimates.push(Interpolation::{
            target: i,
            start_range_ms: projection_range(clock, interval, t[i].start_ms),
            end_range_ms: projection_range(clock, interval, t[i].end_ms),
          })
        }
      }
      next = link.target + link.target_count
    }
  }
  estimates
}

///|
/// An interior omission, distinct from unused passages between edits.
/// Exactly one count is positive. Starts are insertion indices on each axis.
#derive(Eq, ToJson)
pub struct JointGap {
  section : Int32
  target : Int32
  reference : Int32
  target_count : Int32
  reference_count : Int32
}

///|
fn joint_gaps(sections : Array[JointSection]) -> Array[JointGap] {
  let result = []
  for section, part in sections {
    for i in 1..<part.links.length() {
      let left = part.links[i - 1]
      let right = part.links[i]
      let target = left.target + left.target_count
      let reference = left.reference + left.reference_count
      if target != right.target || reference != right.reference {
        result.push({
          section,
          target,
          reference,
          target_count: right.target - target,
          reference_count: right.reference - reference,
        })
      }
    }
  }
  result
}
