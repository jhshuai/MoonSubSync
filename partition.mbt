///|
#derive(Eq, ToJson)
pub struct ClockPartition {
  cuts : Array[CuePin]
  rates_ppm : Array[Int32]
  errors_ms : Array[Int32]
  tied : Bool
}

///|
/// Find the fewest same-order affine sections, then minimize summed peak errors.
/// A tied partition needs manual confirmation before reusing its cuts.
///
/// ```mbt check
/// test {
///   let t : Array[@moonsubsync.Span] = Array::makei(10, i => {
///     start_ms: i * 4000,
///     end_ms: i * 4000 + 1000,
///   })
///   assert_true(@moonsubsync.partition_clock(t, t).cuts.is_empty())
/// }
/// ```
pub fn partition_clock(
  r : Array[Span],
  t : Array[Span],
) -> ClockPartition raise SyncError {
  validate(r, "reference")
  validate(t, "target")
  let n = t.length()
  guard n == r.length() && n >= 4 else {
    raise InvalidTrack(
      "partition requires at least four pairs in identical order",
    )
  }
  let count = Array::make(n + 1, n + 1)
  let loss = Array::make(n + 1, 0)
  let previous = Array::make(n + 1, 0)
  let fits : Array[SectionFit?] = Array::make(n + 1, None)
  let tied = Array::make(n + 1, false)
  count[0] = 0
  let mut work = 0
  for i in 0..<(n - 3) {
    if count[i] > n {
      continue
    }
    let clock = RollingClock::new()
    for j in i..<n {
      work += 1
      if work > 500000 {
        raise LimitExceeded(
          "partition exceeds 500000 extensions; split at a verified scene boundary",
        )
      }
      clock.observe(t[j], r[j])
      if j - i < 3 || t[j].end_ms - t[i].start_ms < 10000 {
        continue
      }
      let (possible, fit) = clock.fit()
      if !possible {
        break
      }
      guard fit is Some(model) else { continue }
      let k = j + 1
      let c = count[i] + 1
      let e = loss[i] + model.error_ms
      if c < count[k] || (c == count[k] && e < loss[k]) {
        count[k] = c
        loss[k] = e
        previous[k] = i
        fits[k] = Some(model)
        tied[k] = tied[i]
      } else if c == count[k] && e == loss[k] {
        tied[k] = true
      }
    }
    if count[n] == 1 {
      break
    }
  }
  let cuts = []
  let rates_ppm = []
  let errors_ms = []
  let mut at = n
  while at > 0 {
    guard fits[at] is Some(model) else {
      raise ReviewRequired(
        "no complete partition; inspect cue order, outliers and short scenes",
      )
    }
    rates_ppm.push(model.rate)
    errors_ms.push(model.error_ms)
    at = previous[at]
    if at > 0 {
      cuts.push(CuePin::{ target: at, reference: at, })
    }
  }
  cuts.rev_in_place()
  rates_ppm.rev_in_place()
  errors_ms.rev_in_place()
  { cuts, rates_ppm, errors_ms, tied: tied[n], }
}
