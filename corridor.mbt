///|
/// Locate the first start after an inclusive upper bound.
fn right_edge(r : Array[Span], limit : Int32) -> Int32 {
  let mut a = 0
  let mut b = r.length()
  while a < b {
    let k = (a + b) / 2
    if r[k].start_ms <= limit {
      a = k + 1
    } else {
      b = k
    }
  }
  a
}

///|
/// Necessary local conditions for a group. Reference skips are permitted
/// anywhere in this relaxation, so lack of a suffix is a proof of failure.
fn JointSearch::candidate(
  self : JointSearch,
  i : Int32,
  j : Int32,
  m : Int32,
  n : Int32,
) -> (Span, Span)? {
  if i + m > self.t.length() || j + n > self.latest[i + m] {
    return None
  }
  guard compact_group(self.r, j, n) is Some(r) else { return None }
  guard compact_group(self.t, i, m) is Some(t) else { return None }
  if !self.grid.permits(i, j, m, n) ||
    !possible_delta(r.end_ms - r.start_ms, t.end_ms - t.start_ms) {
    return None
  }
  Some((r, t))
}

///|
/// latest[i] is the largest remaining reference cursor from which a
/// relaxed match of the entire target suffix is possible. Any earlier
/// cursor may skip forward to this start. A negative value means failure.
fn JointSearch::backward(self : JointSearch) -> Unit raise SyncError {
  let n = self.t.length()
  for i = n - 1; i >= 0; i = i - 1 {
    let x = self.t[i].start_ms
    let mut ceiling = -1
    for (m, k) in self.shapes {
      if i + m <= n {
        ceiling = ceiling.max(self.latest[i + m] - k)
      }
    }
    let mut j = ceiling.min(right_edge(self.r, x + self.window) - 1)
    self.latest[i] = -1
    while j >= 0 && self.r[j].start_ms >= x - self.window {
      self.charge(1)
      if self.grid.rows[i] == self.grid.columns[j] {
        for (m, k) in self.shapes {
          if self.candidate(i, j, m, k) is Some(_) {
            self.latest[i] = j
            break
          }
        }
      }
      if self.latest[i] >= 0 {
        break
      }
      j -= 1
    }
  }
}

///|
/// At every reachable cursor, a single feasible next group in the
/// relaxation forces that group in every true solution. Stop the proof
/// at the first fork. Never choose one branch heuristically.
fn JointSearch::unique_groups(
  self : JointSearch,
) -> Array[JointLink]? raise SyncError {
  let mut i = 0
  let mut first = 0
  let groups = []
  while i < self.t.length() {
    let x = self.t[i].start_ms
    first = first.max(right_edge(self.r, x - self.window - 1))
    let mut only : JointLink? = None
    for j = self.latest[i]; j >= first; j = j - 1 {
      self.charge(1)
      for (m, n) in self.shapes {
        if self.candidate(i, j, m, n) is Some(_) {
          if only is Some(_) {
            return None
          }
          only = Some({
            target: i,
            reference: j,
            target_count: m,
            reference_count: n,
          })
        }
      }
    }
    guard only is Some(group) else { return None }
    groups.push(group)
    first = group.reference + group.reference_count
    i += group.target_count
  }
  Some(groups)
}

///|
/// Two distinct cost-1200 routes prove the optimum and runner-up.
/// Only an uninterrupted 1:1 affine section can attain this bound.
/// Scan starts in final-reference order and stop the probe on budget
/// exhaustion so an unexamined earlier tie can never be bypassed.
fn floor_pair(
  r : Array[Span],
  t : Array[Span],
  grid : PinGrid,
  window : Int32,
) -> Array[Route]? {
  let n = t.length()
  let last = n - 1
  if n < 4 ||
    r.length() <= n ||
    t[last].end_ms - t[0].start_ms < 10000 ||
    grid.excluded is Some(_) ||
    !grid.sorted.is_empty() {
    return None
  }
  let mut remaining = 8 * n
  let found = []
  let groups = Array::makei(n, i => JointLink::{
    target: i,
    reference: i,
    target_count: 1,
    reference_count: 1,
  })
  let root = Route::{ cost: 0, previous: None, section: None, }
  let first = right_edge(r, t[0].start_ms - window - 1)
  let end = right_edge(r, t[0].start_ms + window).min(r.length() - last)
  for j = first; j < end; j = j + 1 {
    if (r[j + last].start_ms - t[last].start_ms).abs() > window ||
      !possible_delta(
        r[j + last].end_ms - r[j].start_ms,
        t[last].end_ms - t[0].start_ms,
      ) {
      continue
    }
    if remaining < n {
      return None
    }
    remaining -= n
    let slice = r[j:j + n].to_owned()
    let p = best_rate(slice, t, 940000, 1060000)
    let v = intercepts(slice, t, p)
    let offset = v.low + v.width() / 2L
    if rounded_ms(v.high - offset) != 0 ||
      (p == 940000 && intercepts(slice, t, p - 1).width() < v.width()) ||
      (p == 1060000 && intercepts(slice, t, p + 1).width() < v.width()) {
      continue
    }
    let mut valid = true
    for i, x in t {
      if (x.start_ms - slice[i].start_ms).abs() > window {
        valid = false
        break
      }
    }
    if valid {
      let links = groups.map(g => JointLink::{ ..g, reference: g.target + j, })
      let fit = SectionFit::{
        rate: p,
        offset,
        error_ms: 0,
        adaptive: false,
        curved: false,
      }
      found.push(diagonal_edge(r, t, links, root, 0, n, fit))
      if found.length() == 2 {
        return Some(found)
      }
    }
  }
  None
}
