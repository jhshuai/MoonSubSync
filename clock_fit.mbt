///|
/// One tick is a millionth of a millisecond. Use integers throughout so
/// all backends agree at rounding boundaries, even late in a long film.
priv struct ClockBand {
  low : Int64
  high : Int64
}

///|
fn ClockBand::width(self : ClockBand) -> Int64 {
  self.high - self.low
}

///|
/// Each endpoint votes for an intercept at the proposed rate. Half the
/// spread is the smallest possible worst-case error at that rate.
fn intercepts(
  reference : Array[Span],
  target : Array[Span],
  ppm : Int32,
) -> ClockBand {
  let rate = ppm.to_int64()
  let mut low = reference[0].start_ms.to_int64() * 1000000L -
    target[0].start_ms.to_int64() * rate
  let mut high = low
  for i, t in target {
    let r = reference[i]
    let start = r.start_ms.to_int64() * 1000000L - t.start_ms.to_int64() * rate
    let end = r.end_ms.to_int64() * 1000000L - t.end_ms.to_int64() * rate
    low = low.min(start).min(end)
    high = high.max(start).max(end)
  }
  { low, high, }
}

///|
/// The width is the maximum of affine pairwise differences, hence convex.
/// Return the leftmost integer minimizer including flat minima.
fn best_rate(
  r : Array[Span],
  t : Array[Span],
  lower : Int32,
  upper : Int32,
) -> Int32 {
  let mut lo = lower
  let mut hi = upper
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    if intercepts(r, t, mid).width() <= intercepts(r, t, mid + 1).width() {
      hi = mid
    } else {
      lo = mid + 1
    }
  }
  lo
}

///|
/// An intercept gives every endpoint at most 75ms error iff these
/// intervals overlap. Search independently on each side of the minimum.
fn feasible_rates(
  r : Array[Span],
  t : Array[Span],
  opt : Int32,
) -> (Int32, Int32)? {
  fn fits(rate : Int32) -> Bool {
    intercepts(r, t, rate).width() <= 150000000L
  }
  if !fits(opt) {
    return None
  }
  let mut lo = 940000
  let mut hi = opt
  while lo < hi {
    let mid = (lo + hi) / 2
    if fits(mid) {
      hi = mid
    } else {
      lo = mid + 1
    }
  }
  let lower = lo
  lo = opt
  hi = 1060000
  while lo < hi {
    let mid = (lo + hi + 1) / 2
    if fits(mid) {
      lo = mid
    } else {
      hi = mid - 1
    }
  }
  Some((lower, lo))
}

///|
fn rounded_ms(ticks : Int64) -> Int32 {
  if ticks < 0L {
    -((-ticks + 500000L) / 1000000L).to_int()
  } else {
    ((ticks + 500000L) / 1000000L).to_int()
  }
}

///|
/// rate_ppm is an absolute multiplier in millionths. One million means
/// no speed change. The interval only measures timing fit, not semantics.
#derive(Eq, ToJson)
pub struct ClockReport {
  rate_ppm : Int32
  offset_ticks : Int64
  feasible_ppm : (Int32, Int32)?
  max_error_ms : Int32
  worst_cue : Int32
  max_shift_ms : Int32
  blockers : Array[String]
}

///|
/// Keep scaled durations separate from ordinary translation plans.
pub struct ClockPlan {
  priv input : Array[Span]
  priv projected : Array[Span]
  priv evidence : ClockReport
}

///|
/// Fit one affine clock to two tracks with known one-to-one cue order.
/// Both starts and ends constrain the fit. Never align by ordinal implicitly.
///
/// ```mbt check
/// test {
///   let t : Array[@moonsubsync.Span] = Array::makei(6, i => {
///     start_ms: i * 10000,
///     end_ms: i * 10000 + 1000,
///   })
///   let r : Array[@moonsubsync.Span] = Array::makei(6, i => {
///     start_ms: i * 9600,
///     end_ms: i * 9600 + 960,
///   })
///   let plan = @moonsubsync.fit_clock(r, t)
///   assert_eq(plan.report().rate_ppm, 960000)
///   assert_true(plan.apply(t) == r)
/// }
/// ```
pub fn fit_clock(
  reference : Array[Span],
  target : Array[Span],
  max_shift_ms~ : Int32 = 300000,
) -> ClockPlan raise SyncError {
  validate(reference, "reference")
  validate(target, "target")
  if reference.length() != target.length() {
    raise InvalidTrack(
      "clock fit requires corresponding cues in identical order and equal counts; try grouped alignment",
    )
  }
  if max_shift_ms < 0 || max_shift_ms > 359999999 {
    raise InvalidTrack("max_shift_ms must be in 0..359999999")
  }
  let blockers = []
  if target.length() < 6 ||
    target[target.length() - 1].end_ms - target[0].start_ms < 30000 {
    blockers.push(
      "use at least six corresponding cues over 30 seconds to estimate speed",
    )
  }
  let rate = best_rate(reference, target, 940000, 1060000)
  let band = intercepts(reference, target, rate)
  let offset = band.low + band.width() / 2L
  let feasible = feasible_rates(reference, target, rate)
  match feasible {
    None =>
      blockers.push(
        "no single rate within 6% fits every endpoint to 75 ms; inspect cuts or mismatched cues",
      )
    Some((lo, hi)) =>
      if lo <= 1000000 && hi >= 1000000 {
        blockers.push(
          "a constant shift also fits; inspect in ordinary translation mode",
        )
      }
  }
  if (
      rate == 940000 &&
      intercepts(reference, target, rate - 1).width() < band.width()
    ) ||
    (
      rate == 1060000 &&
      intercepts(reference, target, rate + 1).width() < band.width()
    ) {
    blockers.push("best rate lies outside the supported 6% range")
  }
  let mut error = 0
  let mut worst = 0
  let mut movement = 0
  let mut previous = 0
  let projected = []
  for i, t in target {
    let r = reference[i]
    let start_ms = rounded_ms(t.start_ms.to_int64() * rate.to_int64() + offset)
    let end_ms = rounded_ms(t.end_ms.to_int64() * rate.to_int64() + offset)
    let residual = (start_ms - r.start_ms).abs().max((end_ms - r.end_ms).abs())
    if residual > error {
      error = residual
      worst = i
    }
    movement = movement
      .max((start_ms - t.start_ms).abs())
      .max((end_ms - t.end_ms).abs())
    if start_ms < previous || end_ms > 359999999 || end_ms <= start_ms {
      blockers.push(
        "cue \{i+1}: scaling collapses a span or violates timestamp bounds",
      )
    }
    previous = end_ms
    projected.push(Span::{ start_ms, end_ms, })
  }
  if movement > max_shift_ms {
    blockers.push(
      "maximum correction \{movement} ms exceeds the requested limit",
    )
  }
  let evidence = ClockReport::{
    rate_ppm: rate,
    offset_ticks: offset,
    feasible_ppm: feasible,
    max_error_ms: error,
    worst_cue: worst,
    max_shift_ms: movement,
    blockers,
  }
  { input: target.copy(), projected, evidence, }
}

///|
/// Return a detached diagnostic report, even for blocked corrections.
pub fn ClockPlan::report(self : ClockPlan) -> ClockReport {
  { ..self.evidence, blockers: self.evidence.blockers.copy(), }
}

///|
/// Project both boundaries using the reviewed clock and the original track.
pub fn ClockPlan::apply(
  self : ClockPlan,
  target : Array[Span],
) -> Array[Span] raise SyncError {
  if self.input != target {
    raise InvalidTrack("target timing changed; recompute the clock fit")
  }
  if !self.evidence.blockers.is_empty() {
    raise ReviewRequired(self.evidence.blockers.join("; "))
  }
  self.projected.copy()
}
