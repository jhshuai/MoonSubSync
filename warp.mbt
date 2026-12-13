///|
/// One time correspondence and the shared derivative at that point.
#derive(Eq, ToJson)
pub struct Knot {
  target_ms : Int32
  reference_ms : Int32
  rate_ppm : Int32
}

///|
#derive(Eq, ToJson)
pub struct WarpReport {
  knots : Array[Knot]
  pins : Array[CuePin]
  max_shift_ms : Int32
  blockers : Array[String]
}

///|
pub struct WarpPlan {
  priv original : Array[Span]
  priv corrected : Array[Span]
  priv evidence : WarpReport
}

///|
fn make_curve(
  xs : Array[Int32],
  ys : Array[Int32],
) -> Array[Knot] raise SyncError {
  let speeds = []
  for i in 1..<xs.length() {
    let dx = (xs[i] - xs[i - 1]).to_int64()
    let dy = (ys[i] - ys[i - 1]).to_int64() * 1000000L
    if dx <= 0L || dy < 940000L * dx || dy > 1060000L * dx {
      raise InvalidTrack(
        "warp interval \{i}: check pin order or split at a rate change beyond 6%",
      )
    }
    speeds.push((dy + dx / 2L) / dx)
  }
  let knots : Array[Knot] = []
  for i, x in xs {
    let a = speeds[(i - 1).max(0)]
    let b = speeds[i.min(speeds.length() - 1)]
    let rate = (2L * a * b + (a + b) / 2L) / (a + b)
    if i > 0 {
      let dx = (x - xs[i - 1]).to_int64()
      let inner = (ys[i] - ys[i - 1]).to_int64() * 3000000L -
        dx * (rate + knots[i - 1].rate_ppm.to_int64())
      if inner < 940000L * dx || inner > 1060000L * dx {
        raise InvalidTrack(
          "warp interval \{i}: cubic speed cannot be certified within 6%; check the neighboring anchors",
        )
      }
    }
    knots.push(Knot::{
      target_ms: x,
      reference_ms: ys[i],
      rate_ppm: rate.to_int(),
    })
  }
  knots
}

///|
/// de Casteljau interpolation in thirds of a microtick. Split the
/// nonnegative difference before multiplication to bound Int64 products.
fn cubic_at(knots : Array[Knot], x : Int32) -> Int32 {
  let mut lo = 0
  let mut hi = knots.length() - 1
  while lo + 1 < hi {
    let mid = (lo + hi) / 2
    if knots[mid].target_ms <= x {
      lo = mid
    } else {
      hi = mid
    }
  }
  ((cubic_units(knots[lo], knots[hi], x) + 1500000L) / 3000000L).to_int()
}

///|
fn cubic_units(a : Knot, b : Knot, x : Int32) -> Int64 {
  let width = (b.target_ms - a.target_ms).to_int64()
  let elapsed = (x - a.target_ms).to_int64()
  fn mix(u : Int64, v : Int64) -> Int64 {
    let d = v - u
    u + d / width * elapsed + (d % width * elapsed + width / 2L) / width
  }
  let p = a.reference_ms.to_int64() * 3000000L
  let q = p + a.rate_ppm.to_int64() * width
  let s = b.reference_ms.to_int64() * 3000000L
  let r = s - b.rate_ppm.to_int64() * width
  let mid = mix(q, r)
  mix(mix(mix(p, q), mid), mix(mid, mix(r, s)))
}

///|
/// Pin the first and last target cues and any verified interior cues.
/// Both endpoints of each pair are exact. Other text and grouping remain
/// untouched. This models one continuous clock without any extrapolation.
pub fn fit_warp(
  reference : Array[Span],
  target : Array[Span],
  pins~ : Array[CuePin],
  max_shift_ms~ : Int32 = 300000,
) -> WarpPlan raise SyncError {
  validate(reference, "reference")
  validate(target, "target")
  if max_shift_ms < 0 || max_shift_ms > 359999999 {
    raise InvalidTrack("max_shift_ms must be in 0..359999999")
  }
  let sorted = pin_grid(pins, reference.length(), target.length()).sorted
  if sorted.length() < 2 ||
    sorted[0].target != 0 ||
    sorted[sorted.length() - 1].target != target.length() - 1 {
    raise InvalidTrack(
      "warp requires distinct pins on the first and last target cues",
    )
  }
  let xs = []
  let ys = []
  for p in sorted {
    let a = target[p.target]
    let b = reference[p.reference]
    if xs.is_empty() ||
      xs[xs.length() - 1] != a.start_ms ||
      ys[ys.length() - 1] != b.start_ms {
      xs.push(a.start_ms)
      ys.push(b.start_ms)
    }
    xs.push(a.end_ms)
    ys.push(b.end_ms)
  }
  let knots = make_curve(xs, ys)
  let out = []
  let blockers = []
  let mut previous = 0
  let mut movement = 0
  for i, x in target {
    let start_ms = cubic_at(knots, x.start_ms)
    let end_ms = cubic_at(knots, x.end_ms)
    if start_ms < previous || end_ms <= start_ms {
      blockers.push("cue \{i+1}: warp collapses or overlaps after rounding")
    }
    previous = end_ms
    movement = movement
      .max((start_ms - x.start_ms).abs())
      .max((end_ms - x.end_ms).abs())
    out.push(Span::{ start_ms, end_ms, })
  }
  if movement > max_shift_ms {
    blockers.push(
      "warp moves an endpoint by \{movement} ms beyond the configured shift limit of \{max_shift_ms} ms",
    )
  }
  {
    original: target.copy(),
    corrected: out,
    evidence: { knots, pins: sorted, max_shift_ms: movement, blockers, },
  }
}

///|
pub fn WarpPlan::report(self : WarpPlan) -> WarpReport {
  {
    ..self.evidence,
    knots: self.evidence.knots.copy(),
    pins: self.evidence.pins.copy(),
    blockers: self.evidence.blockers.copy(),
  }
}

///|
/// Evaluate inside the pinned interval, including both exact endpoints.
pub fn WarpPlan::project_ms(
  self : WarpPlan,
  x : Int32,
) -> Int32 raise SyncError {
  let knots = self.evidence.knots
  if x < knots[0].target_ms || x > knots[knots.length() - 1].target_ms {
    raise InvalidTrack(
      "timestamp outside warp anchors; extrapolation is disabled",
    )
  }
  cubic_at(knots, x)
}

///|
pub fn WarpPlan::apply(
  self : WarpPlan,
  input : Array[Span],
) -> Array[Span] raise SyncError {
  if input != self.original {
    raise InvalidTrack("target timing changed; recompute the warp")
  }
  if !self.evidence.blockers.is_empty() {
    raise ReviewRequired(self.evidence.blockers.join("; "))
  }
  self.corrected.copy()
}

///|
pub fn Document::render_warp(
  self : Document,
  plan : WarpPlan,
) -> String raise SyncError {
  self.rewrite(plan.apply(self.track()), true)
}
