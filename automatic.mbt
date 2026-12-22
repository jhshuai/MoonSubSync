///|
/// Local speed evidence comes from a group's outer duration. Do not use
/// the internal split boundary, which need not have a counterpart.
fn measured_knot(r : Span, t : Span, finish : Bool) -> Knot {
  let dx = (t.end_ms - t.start_ms).to_int64()
  let dy = (r.end_ms - r.start_ms).to_int64()
  let rate = (dy * 1000000L + dx / 2L) / dx
  {
    target_ms: if finish {
      t.end_ms
    } else {
      t.start_ms
    },
    reference_ms: if finish {
      r.end_ms
    } else {
      r.start_ms
    },
    rate_ppm: if rate < 940000L || rate > 1060000L {
      0
    } else {
      rate.to_int()
    },
  }
}

///|
/// Evaluate one interval covering groups [lo,hi). An internal right
/// boundary belongs to the next group. 76 denotes an inadmissible arc.
fn arc_error(
  r : Array[Span],
  t : Array[Span],
  lo : Int32,
  hi : Int32,
  finish : Bool,
) -> Int32 {
  let j = if finish { hi - 1 } else { hi }
  let a = measured_knot(r[lo], t[lo], false)
  let b = measured_knot(r[j], t[j], finish)
  let dx = (b.target_ms - a.target_ms).to_int64()
  let center = (b.reference_ms - a.reference_ms).to_int64() * 3000000L -
    dx * (a.rate_ppm + b.rate_ppm).to_int64()
  if a.rate_ppm == 0 ||
    b.rate_ppm == 0 ||
    center < dx * 940000L ||
    center > dx * 1060000L {
    return 76
  }
  let mut worst = 0L
  for i = lo; i < hi; i = i + 1 {
    let x = t[i]
    let y = r[i]
    let start = cubic_units(a, b, x.start_ms) - y.start_ms.to_int64() * 3000000L
    let end = cubic_units(a, b, x.end_ms) - y.end_ms.to_int64() * 3000000L
    worst = worst.max(start.abs()).max(end.abs())
    if worst > 225000000L {
      return 76
    }
  }
  ((worst + 1500000L) / 3000000L).to_int()
}

///|
fn SectionFit::price(self : SectionFit) -> Int32 {
  1200 + 4 * self.error_ms + (if self.curved { 200 } else { 0 })
}

///|
fn prefer_curve(
  affine : SectionFit?,
  r : Span,
  t : Span,
  error : Int32,
) -> SectionFit? {
  if error > 75 {
    return affine
  }
  let first = measured_knot(r, t, false)
  let fit = SectionFit::{
    rate: first.rate_ppm,
    offset: first.reference_ms.to_int64() * 1000000L -
    first.target_ms.to_int64() * first.rate_ppm.to_int64(),
    error_ms: error,
    adaptive: false,
    curved: true,
  }
  if affine is Some(other) && other.price() <= fit.price() {
    affine
  } else {
    Some(fit)
  }
}

///|
/// Endpoints and every fourth absolute target position away from
/// either edge are controls. Held-out groups must also pass the error cap.
fn automatic_fit(
  affine : SectionFit?,
  r : Array[Span],
  t : Array[Span],
  links : Array[JointLink],
) -> SectionFit? {
  let n = t.length()
  if n < 8 || (affine is Some(fit) && fit.price() <= 1400) {
    return affine
  }
  let mut at = 0
  let mut worst = 0
  for i in 2..<(n - 1) {
    if links[i].target % 4 == 0 {
      worst = worst.max(arc_error(r, t, at, i, false))
      if worst > 75 {
        return affine
      }
      at = i
    }
  }
  if at == 0 {
    return affine
  }
  prefer_curve(affine, r[0], t[0], worst.max(arc_error(r, t, at, n, true)))
}

///|
fn section_knots(
  links : Array[JointLink],
  r : Array[Span],
  t : Array[Span],
) -> Array[Knot] {
  let out = []
  for i, a in links {
    let finish = i == links.length() - 1
    if i == 0 ||
      finish ||
      (i >= 2 && i <= links.length() - 2 && a.target % 4 == 0) {
      out.push(
        measured_knot(
          envelope_at(r, a.reference, a.reference_count),
          envelope_at(t, a.target, a.target_count),
          finish,
        ),
      )
    }
  }
  out
}

///|
/// Each interior arc becomes permanent when the moving edge is two
/// groups beyond its knot. Only one short boundary arc changes per step.
/// Reverse traversal still evaluates the original, forward polynomial.
fn scan_curves(
  r : Array[Span],
  t : Array[Span],
  base : Int32,
  reverse : Bool,
  fits : Array[SectionFit?],
  groups~ : Array[JointLink]? = None,
) -> Unit {
  let n = t.length()
  let mut fixed = 0
  let mut at = if reverse { n } else { 0 }
  for size in 4..<(n + 1) {
    let i = if reverse { n - size + 2 } else { size - 2 }
    let position = match groups {
      Some(links) => links[base + i].target
      None => base + i
    }
    if position % 4 == 0 {
      let err = if reverse {
        arc_error(r, t, i, at, at == n)
      } else {
        arc_error(r, t, at, i, false)
      }
      fixed = fixed.max(err)
      if fixed > 75 {
        break
      }
      at = i
    }
    if size < 8 || at == 0 || at == n {
      continue
    }
    let start = if reverse { n - size } else { 0 }
    let end = if reverse { n } else { size }
    if t[end - 1].end_ms - t[start].start_ms < 10000 {
      continue
    }
    let index = if reverse { start } else { end }
    if fits[index] is Some(fit) && fit.price() <= 1400 {
      continue
    }
    let err = if reverse {
      arc_error(r, t, start, at, false)
    } else {
      arc_error(r, t, at, end, true)
    }
    fits[index] = prefer_curve(fits[index], r[start], t[start], fixed.max(err))
  }
}
