///|
/// Each table entry keeps two distinct histories at an exact end boundary.
/// Suffix costs only depend on the next pair of indices.
priv struct Route {
  cost : Int32
  previous : Route?
  section : StoredSection?
}

///|
priv struct Chain {
  link : JointLink
  prior : Chain?
}

///|
priv enum StoredSection {
  Materialized(JointSection)
  Linked(Chain, SectionFit)
}

///|
fn StoredSection::expand(
  self : StoredSection,
  r : Array[Span],
  t : Array[Span],
) -> JointSection {
  match self {
    Materialized(section) => section
    Linked(last, fit) => {
      let links = []
      let mut node = Some(last)
      while node is Some(item) {
        links.push(item.link)
        node = item.prior
      }
      links.rev_in_place()
      {
        links,
        rate_ppm: fit.rate,
        offset_ticks: fit.offset,
        max_error_ms: fit.error_ms,
        knots: if fit.adaptive {
          adaptive_knots(links, r, t)
        } else if fit.curved {
          section_knots(links, r, t)
        } else {
          []
        },
      }
    }
  }
}

///|
fn Route::trace(
  self : Route,
  r : Array[Span],
  t : Array[Span],
) -> Array[JointSection] {
  let mut at = Some(self)
  let path = []
  while at is Some(p) {
    if p.section is Some(part) {
      path.push(part.expand(r, t))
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
  max_gaps : Int32
  shapes : Array[(Int32, Int32)]
  curve : Bool
  adaptive : Bool
  clock : RollingClock
  grid : PinGrid
  latest : Array[Int32]
  complete : Array[Route]
  prune : Bool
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
priv struct GapState {
  count : Int32
  last : Int32
}

///|
priv enum Step {
  Visit(Int32, Int32, Int32, GapState)
  Accept(JointLink, Span, Span, Int32, GapState)
  Rewind((Int32, Int32))
}

///|
/// Every internal pause must fit, including the last pause in a triple.
fn compact_group(track : Array[Span], start : Int32, count : Int32) -> Span? {
  if start + count > track.length() {
    return None
  }
  for i = start + 1; i < start + count; i = i + 1 {
    if track[i].start_ms - track[i - 1].end_ms > 400 {
      return None
    }
  }
  Some(envelope_at(track, start, count))
}

///|
fn JointSearch::schedule(
  self : JointSearch,
  stack : Array[Step],
  i : Int32,
  j : Int32,
  links : Array[JointLink],
  refs : Array[Span],
  times : Array[Span],
  grouping : Int32,
  gap_at : GapState,
) -> Unit raise SyncError {
  if i >= self.t.length() || j >= self.r.length() || j > self.latest[i] {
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
  if !links.is_empty() {
    let k = links.length() - 1
    if !possible_delta(
        y.start_ms - refs[k].end_ms,
        x.start_ms - times[k].end_ms,
      ) {
      return
    }
  }
  for (m, n) in self.shapes {
    guard self.candidate(i, j, m, n) is Some((r, t)) else { continue }
    let link = JointLink::{
      target: i,
      reference: j,
      target_count: m,
      reference_count: n,
    }
    stack.push(Accept(link, r, t, grouping + (m + n - 2) * 180, gap_at))
  }
}

///|
/// The stack contains no mutable clock snapshots. Each Rewind undoes
/// one accepted link after every descendant has been considered.
fn JointSearch::explore(
  self : JointSearch,
  prefix : Array[Route],
  start : Int32,
  column : Int32,
) -> Unit raise SyncError {
  let stack : Array[Step] = [Visit(start, column, 0, { count: 0, last: 0, })]
  let links = []
  let refs = []
  let times = []
  let paths = []
  let mut chain : Chain? = None
  while stack.pop() is Some(step) {
    match step {
      Visit(i, j, penalty, gap) =>
        self.schedule(stack, i, j, links, refs, times, penalty, gap)
      Rewind(mark) => {
        self.clock.restore(mark)
        ignore(links.pop())
        ignore(refs.pop())
        ignore(times.pop())
        if self.adaptive {
          ignore(paths.pop())
        }
        if chain is Some(item) {
          chain = item.prior
        }
      }
      Accept(link, r, t, penalty, gap_at) => {
        // Even a perfect continuation must pay the base section cost.
        if self.prune &&
          self.complete.length() == 2 &&
          prefix[0].cost + penalty + 1200 > self.complete[1].cost {
          continue
        }
        let mark = self.clock.mark()
        stack.push(Rewind(mark))
        let head = Chain::{ link, prior: chain, }
        chain = Some(head)
        links.push(link)
        refs.push(r)
        times.push(t)
        if self.adaptive {
          self.charge(27)
          paths.push(extend_arcs(refs, times, paths, paths.length(), false))
        }
        self.clock.observe(t, r)
        let after = self.clock.mark()
        self.charge(after.0 - mark.0 + after.1 - mark.1)
        let (possible, affine) = self.clock.fit()
        if !self.curve && !possible {
          continue
        }
        let i = link.target + link.target_count
        let j = link.reference + link.reference_count
        let len = links.length()
        if len >= gap_at.last + 2 &&
          len >= 4 &&
          t.end_ms - times[0].start_ms >= 10000 {
          let chosen = if self.curve &&
            len >= 8 &&
            !(affine is Some(a) && a.price() <= 1400) {
            if self.adaptive {
              self.charge(27)
              adaptive_choice(
                affine,
                refs[0],
                times[0],
                extend_arcs(refs, times, paths, len, true).error_ms,
              )
            } else {
              self.charge(len)
              automatic_fit(affine, refs, times, links)
            }
          } else {
            affine
          }
          if chosen is Some(fit) {
            let dest = self.cell(i, j)
            for p in prefix {
              let cost = p.cost + penalty + fit.price()
              if dest.length() == 2 && dest[1].cost <= cost {
                continue
              }
              let candidate = Route::{
                cost,
                previous: Some(p),
                section: Some(Linked(head, fit)),
              }
              retain(dest, candidate)
              if i == self.t.length() {
                retain(self.complete, candidate)
              }
            }
          }
        }
        if gap_at.count < self.max_gaps && len >= gap_at.last + 2 {
          for (dt, dr) in [(0, 2), (0, 1), (2, 0), (1, 0)] {
            let ti = i + dt
            let ri = j + dr
            if ti + 1 >= self.t.length() ||
              ri + 1 >= self.r.length() ||
              !self.grid.can_skip(i, j, dt, dr) {
              continue
            }
            if self.t[ti].start_ms - t.end_ms > 20000 ||
              self.r[ri].start_ms - r.end_ms > 20000 {
              continue
            }
            stack.push(
              Visit(ti, ri, penalty + 600 + 150 * (dt + dr - 1), {
                count: gap_at.count + 1,
                last: len,
              }),
            )
          }
        }
        stack.push(Visit(i, j, penalty, gap_at))
      }
    }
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
  regroup~ : Bool = false,
  max_gaps~ : Int32 = 1,
  adaptive~ : Bool = false,
  budget~ : Int32 = 8000000,
  prune~ : Bool = true,
) -> Array[Route] raise SyncError {
  if prune && floor_pair(r, t, grid, window) is Some(ties) {
    return ties
  }
  let standard = [(2, 1), (1, 2), (1, 1)]
  let shapes = if regroup {
    [(2, 2), (3, 1), (1, 3), ..standard]
  } else {
    standard
  }
  let search = JointSearch::{
    shapes,
    latest: Array::make(t.length() + 1, r.length()),
    prune,
    complete: [],
    r,
    t,
    window,
    max_gaps: if bridge {
      max_gaps
    } else {
      0
    },
    curve: curve || adaptive,
    adaptive,
    grid,
    clock: RollingClock::new(),
    remaining: budget,
    table: Array::makei(t.length() + 1, _ => Map([])),
  }
  if prune && !bridge {
    search.backward()
    if search.latest[0] < 0 {
      return []
    }
    if search.unique_groups() is Some(groups) &&
      fixed_groups(r, t, groups, grid, curve, adaptive) is Some(routes) {
      return routes
    }
  }
  search.cell(0, 0).push({ cost: 0, previous: None, section: None, })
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
       j <= search.latest[i] &&
       r[j].start_ms <= x.start_ms + window
        j = j + 1 {
      while pos < ends.length() && ends[pos] <= j {
        for path in row[ends[pos]] {
          retain(prefix, path)
        }
        pos += 1
      }
      search.explore(prefix, i, j)
      if prune &&
        search.complete.length() == 2 &&
        search.complete[1].cost == 1200 {
        return search.complete
      }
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
