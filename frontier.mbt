///|
/// An invalid entry has no predecessor. Negative transformed values are valid.
priv struct Peak {
  score : Int32
  id : Int32
}

///|
let absent : Peak = { score: 0, id: -1, }

///|
fn better(a : Peak, b : Peak) -> Peak {
  if a.id < 0 ||
    (b.id >= 0 && (b.score > a.score || (b.score == a.score && b.id < a.id))) {
    b
  } else {
    a
  }
}

///|
fn translate(p : Peak, amount : Int32) -> Peak {
  { score: p.score + amount, id: p.id, }
}

///|
/// Prefix maxima on one-based indices. Each update only improves a cell.
fn insert_peak(tree : Array[Peak], position : Int32, entry : Peak) -> Unit {
  for k = position; k < tree.length(); k = k + (k & -k) {
    tree[k] = better(tree[k], entry)
  }
}

///|
fn prefix_peak(tree : Array[Peak], position : Int32) -> Peak {
  let mut best = absent
  for k = position; k > 0; k = k - (k & -k) {
    best = better(best, tree[k])
  }
  best
}

///|
fn bound(xs : Array[Int32], v : Int32, upper : Bool) -> Int32 {
  let mut lo = 0
  let mut hi = xs.length()
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    if xs[mid] < v || (upper && xs[mid] == v) {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  lo
}

///|
/// One reference range stores a compressed shift axis and both directions
/// of the piecewise linear transition. The third branch pays a fixed cut.
priv struct Envelope {
  shifts : Array[Int32]
  lower : Array[Peak]
  upper : Array[Peak]
  mut best : Peak
}

///|
fn Envelope::new(values : Array[Int32]) -> Envelope {
  values.sort()
  let shifts = []
  for i, x in values {
    if i == 0 || values[i - 1] != x {
      shifts.push(x)
    }
  }
  let n = shifts.length() + 1
  {
    shifts,
    lower: Array::make(n, absent),
    upper: Array::make(n, absent),
    best: absent,
  }
}

///|
fn Envelope::add(self : Envelope, d : Int32, p : Peak) -> Unit {
  let pos = bound(self.shifts, d, false)
  insert_peak(self.lower, pos + 1, translate(p, 3 * d))
  insert_peak(self.upper, self.shifts.length() - pos, translate(p, -3 * d))
  self.best = better(self.best, p)
}

///|
/// max_p score[p] - min(2400, 3*abs(d-shift[p]))
fn Envelope::query(self : Envelope, d : Int32) -> Peak {
  let le = bound(self.shifts, d, true)
  let ge = self.shifts.length() - bound(self.shifts, d, false)
  let left = translate(prefix_peak(self.lower, le), -3 * d)
  let right = translate(prefix_peak(self.upper, ge), 3 * d)
  better(translate(self.best, -2400), better(left, right))
}

///|
fn rank(a : Anchor, size : Int32, backwards : Bool) -> Int32 {
  if backwards {
    size - a.reference
  } else {
    a.reference + a.reference_count
  }
}

///|
/// Outer Fenwick tree over reference position. Register only offsets that
/// can actually reach each cell, avoiding a dense reference x time grid.
fn make_frontier(
  nodes : Array[Anchor],
  size : Int32,
  backwards : Bool,
) -> Array[Envelope] {
  let axes : Array[Array[Int32]] = Array::makei(size + 1, _ => [])
  for a in nodes {
    for k = rank(a, size, backwards); k <= size; k = k + (k & -k) {
      axes[k].push(a.shift_ms)
    }
  }
  axes.map(x => Envelope::new(x))
}

///|
/// Query at the leading boundary and publish at the trailing boundary.
/// A two-cue observation cannot be reused as a predecessor halfway through.
/// Mirroring both axes computes suffix scores with identical constraints.
fn sweep(nodes : Array[Anchor], size : Int32, backwards : Bool) -> Array[Peak] {
  let tree = make_frontier(nodes, size, backwards)
  let n = nodes.length()
  let paths = Array::make(n, absent)
  let order = Array::makei(n, i => i)
  let publish = order.copy()
  fn begin(a : Anchor) -> Int32 {
    if backwards {
      -a.target - a.target_count
    } else {
      a.target
    }
  }
  fn finish(a : Anchor) -> Int32 {
    if backwards {
      -a.target
    } else {
      a.target + a.target_count
    }
  }
  order.sort_by_key(id => begin(nodes[id]))
  publish.sort_by_key(id => finish(nodes[id]))
  let mut ready = 0
  for current in order {
    let a = nodes[current]
    while ready < n && finish(nodes[publish[ready]]) <= begin(a) {
      let id = publish[ready]
      let p = nodes[id]
      for k = rank(p, size, backwards); k <= size; k = k + (k & -k) {
        tree[k].add(p.shift_ms, { score: paths[id].score, id, })
      }
      ready += 1
    }
    let before = if backwards {
      size - a.reference - a.reference_count
    } else {
      a.reference
    }
    let mut prev = absent
    for k = before; k > 0; k = k - (k & -k) {
      prev = better(prev, tree[k].query(a.shift_ms))
    }
    if prev.id < 0 || prev.score <= 0 {
      prev = absent
    }
    paths[current] = translate(prev, a.reward)
  }
  paths
}
