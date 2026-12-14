///|
/// Each table entry keeps two distinct histories at an exact end boundary.
/// Suffix costs only depend on the next pair of indices.
priv struct Route {
  cost : Int32
  previous : Route?
  section : JointSection?
}

///|
fn Route::trace(self : Route) -> Array[JointSection] {
  let mut at = Some(self)
  let path = []
  while at is Some(p) {
    if p.section is Some(part) {
      path.push(part)
    }
    at = p.previous
  }
  path.rev_in_place()
  path
}

///|
fn retain(routes : Array[Route], item : Route) -> Unit {
  if routes.is_empty() {
    routes.push(item)
  } else if item.cost < routes[0].cost {
    let second = routes[0]
    routes[0] = item
    if routes.length() == 1 {
      routes.push(second)
    } else {
      routes[1] = second
    }
  } else if routes.length() == 1 {
    routes.push(item)
  } else if item.cost < routes[1].cost {
    routes[1] = item
  }
}

///|
priv struct JointSearch {
  r : Array[Span]
  t : Array[Span]
  window : Int32
  bridge : Bool
  curve : Bool
  grid : PinGrid
  required : Array[Int32]
  table : Array[Map[Int32, Array[Route]]]
  mut remaining : Int32
}

///|
fn JointSearch::charge(
  self : JointSearch,
  work : Int32,
) -> Unit raise SyncError {
  self.remaining -= work
  if self.remaining < 0 {
    raise LimitExceeded(
      "joint search work budget exhausted; split at a known cut or narrow max_shift_ms",
    )
  }
}

///|
fn JointSearch::cell(self : JointSearch, i : Int32, j : Int32) -> Array[Route] {
  let row = self.table[i]
  if row.get(j) is Some(found) {
    return found
  }
  let cell = []
  row[j] = cell
  cell
}

///|
/// Both endpoints may deviate by 75 ms. Their difference must fit the
/// permitted speed range to within 150 ms. Use Int64 before multiplying.
fn possible_delta(r : Int32, t : Int32) -> Bool {
  let scaled = r.to_int64() * 1000000L
  scaled >= t.to_int64() * 940000L - 150000000L &&
  scaled <= t.to_int64() * 1060000L + 150000000L
}

///|
fn JointSearch::explore(
  self : JointSearch,
  prefix : Array[Route],
  i : Int32,
  j : Int32,
  links : Array[JointLink],
  refs : Array[Span],
  times : Array[Span],
  grouping : Int32,
  gap_at : Int32,
) -> Unit raise SyncError {
  if i >= self.t.length() ||
    j >= self.r.length() ||
    self.r.length() - j < self.required[i] {
    return
  }
  if (!links.is_empty() && self.grid.breaks[i]) ||
    self.grid.rows[i] != self.grid.columns[j] {
    return
  }
  self.charge(1)
  let x = self.t[i]
  let y = self.r[j]
  if (x.start_ms - y.start_ms).abs() > self.window {
    return
  }
  if !links.is_empty() &&
    !possible_delta(
      y.start_ms - refs[0].start_ms,
      x.start_ms - times[0].start_ms,
    ) {
    return
  }
  if self.curve && !links.is_empty() {
    let k = links.length() - 1
    if !possible_delta(
        y.start_ms - refs[k].end_ms,
        x.start_ms - times[k].end_ms,
      ) {
      return
    }
  }
  for (m, n) in [(1, 1), (1, 2), (2, 1)] {
    let r = if n == 1 {
      y
    } else {
      match joined(self.r, j) {
        None => continue
        Some(a) => a
      }
    }
    let t = if m == 1 {
      x
    } else {
      match joined(self.t, i) {
        None => continue
        Some(a) => a
      }
    }
    if !self.grid.permits(i, j, m, n) {
      continue
    }
    if !possible_delta(r.end_ms - r.start_ms, t.end_ms - t.start_ms) {
      continue
    }
    if links.length() >= 256 {
      raise LimitExceeded(
        "branching section exceeds 256 groups; supply --cut at a verified group start",
      )
    }
    refs.push(r)
    times.push(t)
    links.push(JointLink::{
      target: i,
      reference: j,
      target_count: m,
      reference_count: n,
    })
    let penalty = grouping + (m + n - 2) * 180
    self.charge(links.length())
    let rate = best_rate(refs, times, 940000, 1060000)
    let votes = intercepts(refs, times, rate)
    // A failed affine prefix may still extend to a supported curve.
    if self.curve || votes.width() <= 150000000L {
      if (gap_at < 0 || links.length() >= gap_at + 2) &&
        links.length() >= 4 &&
        t.end_ms - times[0].start_ms >= 10000 {
        let clipped = (
            rate == 940000 &&
            intercepts(refs, times, rate - 1).width() < votes.width()
          ) ||
          (
            rate == 1060000 &&
            intercepts(refs, times, rate + 1).width() < votes.width()
          )
        let affine = if !clipped && votes.width() <= 150000000L {
          let offset = votes.low + votes.width() / 2L
          Some(SectionFit::{
            rate,
            offset,
            error_ms: rounded_ms(votes.high - offset),
            curved: false,
          })
        } else {
          None
        }
        let chosen = if self.curve {
          self.charge(links.length())
          automatic_fit(affine, refs, times, links)
        } else {
          affine
        }
        if chosen is Some(fit) {
          let dest = self.cell(i + m, j + n)
          for p in prefix {
            let cost = p.cost + penalty + fit.price()
            if dest.length() == 2 && dest[1].cost <= cost {
              continue
            }
            let section = JointSection::{
              links: links.copy(),
              rate_ppm: fit.rate,
              offset_ticks: fit.offset,
              max_error_ms: fit.error_ms,
              knots: if fit.curved {
                section_knots(links, self.r, self.t)
              } else {
                []
              },
            }
            retain(dest, { cost, previous: Some(p), section: Some(section), })
          }
        }
      }
      self.explore(prefix, i + m, j + n, links, refs, times, penalty, gap_at)
      // Skip only at a matched boundary. Require two links on both sides
      // of the hole and never bridge across separate fitted sections.
      if self.bridge && gap_at < 0 && links.length() >= 2 {
        for (dt, dr) in [(1, 0), (2, 0), (0, 1), (0, 2)] {
          let ti = i + m + dt
          let ri = j + n + dr
          if ti + 1 >= self.t.length() || ri + 1 >= self.r.length() {
            continue
          }
          if !self.grid.can_skip(i + m, j + n, dt, dr) {
            continue
          }
          if self.t[ti].start_ms - t.end_ms > 20000 ||
            self.r[ri].start_ms - r.end_ms > 20000 {
            continue
          }
          self.explore(
            prefix,
            ti,
            ri,
            links,
            refs,
            times,
            penalty + 600 + 150 * (dt + dr - 1),
            links.length(),
          )
        }
      }
    }
    ignore(links.pop())
    ignore(refs.pop())
    ignore(times.pop())
  }
}

///|
/// A reference-only passage may be skipped before each new section. Do not
/// propagate the same history via multiple skip paths: scan exact cells once.
fn search_joint(
  r : Array[Span],
  t : Array[Span],
  window : Int32,
  bridge : Bool,
  grid : PinGrid,
  curve : Bool,
) -> Array[Route] raise SyncError {
  if !bridge && forced_diagonal(r, t, window, grid, curve) is Some(routes) {
    return routes
  }
  // Lower bound on reference consumption. Even an ideal suffix must
  // spend one reference per target group, except when bridging is allowed.
  let required = Array::make(t.length() + 1, 0)
  if !bridge {
    for i = t.length() - 1; i >= 0; i = i - 1 {
      required[i] = 1 + required[i + 1]
      if joined(t, i) is Some(_) {
        required[i] = required[i].min(1 + required[i + 2])
      }
    }
  }
  let search = JointSearch::{
    required,
    r,
    t,
    window,
    bridge,
    curve,
    grid,
    remaining: 8000000,
    table: Array::makei(t.length() + 1, _ => Map([])),
  }
  search.cell(0, 0).push({ cost: 0, previous: None, section: None, })
  let links = []
  let refs = []
  let times = []
  let mut first = 0
  for i, x in t {
    let row = search.table[i]
    if row.is_empty() {
      continue
    }
    let ends = row.keys().collect()
    ends.sort()
    while first < r.length() && r[first].start_ms < x.start_ms - window {
      first += 1
    }
    let mut pos = 0
    let prefix = []
    for j = first.max(ends[0])
        j < r.length() &&
       r.length() - j >= required[i] &&
       r[j].start_ms <= x.start_ms + window
        j = j + 1 {
      while pos < ends.length() && ends[pos] <= j {
        for path in row[ends[pos]] {
          retain(prefix, path)
        }
        pos += 1
      }
      search.explore(prefix, i, j, links, refs, times, 0, -1)
    }
    row.clear()
  }
  let result = []
  let ends = search.table[t.length()].keys().collect()
  ends.sort()
  for j in ends {
    for path in search.table[t.length()][j] {
      retain(result, path)
    }
  }
  result
}
