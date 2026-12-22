///|
/// Integer upper envelope of lines with strictly increasing slopes.
/// Each line owns [first, next.first) on the integer query axis.
priv struct VoteLine {
  slope : Int64
  bias : Int64
  first : Int64
}

///|
fn add_line(
  lines : Array[VoteLine],
  slope : Int64,
  bias : Int64,
  journal~ : Array[VoteLine?]? = None,
) -> Unit {
  let mut first = -1000000000000000L
  while lines.length() > 0 {
    let last = lines[lines.length() - 1]
    let d = slope - last.slope
    let a = last.bias - bias
    // Touching target cues can vote twice at the same timestamp.
    if d == 0L {
      if a >= 0L {
        return
      }
      if journal is Some(log) {
        log.push(Some(last))
      }
      ignore(lines.pop())
      continue
    }
    // Ceil division. Integer division truncates toward zero.
    let cross = if a > 0L { (a + d - 1L) / d } else { a / d }
    if cross > last.first {
      first = cross
      break
    }
    if journal is Some(log) {
      log.push(Some(last))
    }
    ignore(lines.pop())
  }
  if journal is Some(log) {
    log.push(None)
  }
  lines.push({ slope, bias, first, })
}

///|
fn upper_at(lines : Array[VoteLine], p : Int64) -> Int64 {
  let mut lo = 0
  let mut hi = lines.length()
  while lo + 1 < hi {
    let mid = (lo + hi) / 2
    if lines[mid].first <= p {
      lo = mid
    } else {
      hi = mid
    }
  }
  lines[lo].bias + p * lines[lo].slope
}

///|
priv struct SectionFit {
  adaptive : Bool
  curved : Bool
  rate : Int32
  offset : Int64
  error_ms : Int32
}

///|
/// Negate both axes on the backward pass. This preserves the rate and
/// spread and reverses the sign of the fitted intercept.
fn scan_diagonal(
  r : Array[Span],
  t : Array[Span],
  reverse : Bool,
) -> Array[SectionFit?] {
  let high = []
  let low = []
  let sign = if reverse { -1L } else { 1L }
  fn observe(x : Int32, y : Int32) -> Unit {
    let a = sign * x.to_int64()
    let b = sign * y.to_int64() * 1000000L
    add_line(high, a, b)
    add_line(low, a, -b)
  }
  fn band(rate : Int32) -> ClockBand {
    let p = rate.to_int64()
    let a = -upper_at(low, p)
    let b = upper_at(high, -p)
    if reverse {
      { low: -b, high: -a, }
    } else {
      { low: a, high: b, }
    }
  }
  let n = t.length()
  let out : Array[SectionFit?] = Array::make(n + 1, None)
  for k in 0..<n {
    let i = if reverse { n - 1 - k } else { k }
    if reverse {
      observe(t[i].end_ms, r[i].end_ms)
      observe(t[i].start_ms, r[i].start_ms)
    } else {
      observe(t[i].start_ms, r[i].start_ms)
      observe(t[i].end_ms, r[i].end_ms)
    }
    let start = if reverse { i } else { 0 }
    let end = if reverse { n } else { i + 1 }
    if k < 3 || t[end - 1].end_ms - t[start].start_ms < 10000 {
      continue
    }
    let mut lo = 940000
    let mut hi = 1060000
    while lo < hi {
      let mid = (lo + hi) / 2
      if band(mid).width() <= band(mid + 1).width() {
        hi = mid
      } else {
        lo = mid + 1
      }
    }
    let votes = band(lo)
    if votes.width() > 150000000L {
      break
    }
    if (lo == 940000 && band(lo - 1).width() < votes.width()) ||
      (lo == 1060000 && band(lo + 1).width() < votes.width()) {
      continue
    }
    let offset = votes.low + votes.width() / 2L
    out[if reverse { i } else { i + 1 }] = Some({
      adaptive: false,
      curved: false,
      rate: lo,
      offset,
      error_ms: rounded_ms(votes.high - offset),
    })
  }
  out
}

///|
fn diagonal_edge(
  r : Array[Span],
  t : Array[Span],
  groups : Array[JointLink],
  parent : Route,
  start : Int32,
  end : Int32,
  fit : SectionFit,
) -> Route {
  let links = groups[start:end].to_owned()
  let mut penalty = 0
  for link in links {
    penalty += (link.target_count + link.reference_count - 2) * 180
  }
  let section = JointSection::{
    links,
    knots: if fit.adaptive {
      adaptive_knots(links, r, t)
    } else if fit.curved {
      section_knots(links, r, t)
    } else {
      []
    },
    rate_ppm: fit.rate,
    offset_ticks: fit.offset,
    max_error_ms: fit.error_ms,
  }
  {
    previous: Some(parent),
    section: Some(Materialized(section)),
    cost: parent.cost + fit.price() + penalty,
  }
}

///|
/// A unique relaxed correspondence fixes every grouping penalty. Split
/// only at user cuts, skipped reference passages or impossible deltas,
/// then rank all admissible whole blocks and their best alternative cuts.
fn fixed_groups(
  r : Array[Span],
  t : Array[Span],
  groups : Array[JointLink],
  grid : PinGrid,
  curve : Bool,
  adaptive : Bool,
) -> Array[Route]? {
  let n = groups.length()
  let refs = groups.map(g => envelope_at(r, g.reference, g.reference_count))
  let times = groups.map(g => envelope_at(t, g.target, g.target_count))
  let ends = []
  for i in 1..<n {
    let before = groups[i - 1]
    let next = groups[i]
    if grid.breaks[next.target] ||
      before.reference + before.reference_count != next.reference ||
      !possible_delta(
        refs[i].start_ms - refs[i - 1].end_ms,
        times[i].start_ms - times[i - 1].end_ms,
      ) {
      ends.push(i)
    }
  }
  ends.push(n)
  let root = Route::{ cost: 0, previous: None, section: None, }
  let mut winner = root
  let mut other : Route? = None
  let mut start = 0
  for end in ends {
    let a = refs[start:end].to_owned()
    let b = times[start:end].to_owned()
    let left = scan_diagonal(a, b, false)
    if adaptive {
      adaptive_scan(a, b, false, left)
    } else if curve {
      scan_curves(a, b, start, false, left, groups=Some(groups))
    }
    guard left[end - start] is Some(whole) else { return None }
    let right = scan_diagonal(a, b, true)
    if adaptive {
      adaptive_scan(a, b, true, right)
    } else if curve {
      scan_curves(a, b, start, true, right, groups=Some(groups))
    }
    let mut split = None
    let mut best = 3401
    for k in 4..<(end - start - 3) {
      if left[k] is Some(l) && right[k] is Some(h) {
        let cost = l.price() + h.price()
        if cost < best {
          best = cost
          split = Some((start + k, l, h))
        }
      }
    }
    // A three-way route would cost at least 3600. When no two-way
    // split exists, clipped subfits could still allow three sections.
    if split is None && end - start >= 12 {
      return None
    }
    other = other.map(p => diagonal_edge(r, t, groups, p, start, end, whole))
    if split is Some((k, l, h)) {
      let candidate = diagonal_edge(
        r,
        t,
        groups,
        diagonal_edge(r, t, groups, winner, start, k, l),
        k,
        end,
        h,
      )
      if other is None || (other is Some(p) && candidate.cost < p.cost) {
        other = Some(candidate)
      }
    }
    winner = diagonal_edge(r, t, groups, winner, start, end, whole)
    start = end
  }
  match other {
    None => Some([winner])
    Some(p) => Some([winner, p])
  }
}
