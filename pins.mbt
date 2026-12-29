///|
/// A verified correspondence between two group starts, indexed from zero.
#derive(Eq, ToJson)
pub(all) struct CuePin {
  target : Int32
  reference : Int32
}

///|
/// Odd positions designate pins. Even positions label the open rectangles
/// between them. Matching indices must carry identical labels on both axes.
priv struct PinGrid {
  excluded : JointLink?
  rows : Array[Int32]
  columns : Array[Int32]
  sorted : Array[CuePin]
  breaks : Array[Bool]
}

///|
fn labels(length : Int32, positions : Array[Int32]) -> Array[Int32] {
  let mut seen = 0
  Array::makei(length, i => {
    if seen < positions.length() && positions[seen] == i {
      seen += 1
      2 * seen - 1
    } else {
      2 * seen
    }
  })
}

///|
fn pin_grid(
  pins : Array[CuePin],
  r : Int32,
  t : Int32,
  cuts~ : Array[CuePin] = [],
) -> PinGrid raise SyncError {
  if pins.length() + cuts.length() > r.min(t) {
    raise InvalidTrack("too many pins for the available cue positions")
  }
  let breaks = Array::make(t, false)
  for cut in cuts {
    if cut.target <= 0 ||
      cut.target >= t ||
      cut.reference <= 0 ||
      cut.reference >= r {
      raise InvalidTrack(
        "cut must start inside both tracks after the first cue",
      )
    }
    breaks[cut.target] = true
  }
  let sorted = pins + cuts
  sorted.sort_by_key(p => p.target)
  for i, p in sorted {
    if p.target < 0 || p.target >= t || p.reference < 0 || p.reference >= r {
      raise InvalidTrack(
        "pin outside track; use cue positions, not SRT identifiers",
      )
    }
    if i > 0 &&
      (
        sorted[i - 1].target == p.target ||
        sorted[i - 1].reference >= p.reference
      ) {
      raise InvalidTrack(
        "pins and cuts must be unique and strictly increasing on both tracks",
      )
    }
  }
  {
    excluded: None,
    breaks,
    rows: labels(t, sorted.map(p => p.target)),
    columns: labels(r, sorted.map(p => p.reference)),
    sorted,
  }
}

///|
/// A pinned row or column may begin a joined group, never be swallowed
/// as an interior cue of another group.
fn PinGrid::permits(
  self : PinGrid,
  i : Int32,
  j : Int32,
  m : Int32,
  n : Int32,
) -> Bool {
  if self.excluded is Some(g) &&
    g.target == i &&
    g.reference == j &&
    g.target_count == m &&
    g.reference_count == n {
    return false
  }
  if self.rows[i] != self.columns[j] {
    return false
  }
  for k in 1..<m {
    if self.rows[i + k] % 2 == 1 {
      return false
    }
  }
  for k in 1..<n {
    if self.columns[j + k] % 2 == 1 {
      return false
    }
  }
  true
}

///|
/// No bridge may move past a verified correspondence.
fn PinGrid::can_skip(
  self : PinGrid,
  i : Int32,
  j : Int32,
  dt : Int32,
  dr : Int32,
) -> Bool {
  for x in 0..<dt {
    if self.rows[i + x] % 2 == 1 {
      return false
    }
  }
  for y in 0..<dr {
    if self.columns[j + y] % 2 == 1 {
      return false
    }
  }
  true
}

///|
/// Identify the earliest group start that distinguishes the hypotheses.
/// If both routes only disagree on cuts, no cue pin can separate them.
fn differing_starts(
  a : Array[JointSection],
  b : Array[JointSection],
) -> Array[CuePin] {
  let options = []
  if b.is_empty() {
    return options
  }
  fn starts(parts : Array[JointSection]) -> Array[CuePin] {
    let result = []
    for part in parts {
      for link in part.links {
        result.push(CuePin::{ target: link.target, reference: link.reference, })
      }
    }
    result
  }
  let left = starts(a)
  let right = starts(b)
  let mut i = 0
  while i < left.length() && i < right.length() && left[i] == right[i] {
    i += 1
  }
  if i < left.length() &&
    (i == right.length() || left[i].target <= right[i].target) {
    options.push(left[i])
  }
  if i < right.length() &&
    (i == left.length() || right[i].target <= left[i].target) {
    options.push(right[i])
  }
  options
}

///|
/// Find the first boundary present in just one hypothesis and identify
/// its group start. Shared boundaries cannot resolve a cut-only tie.
fn differing_cuts(
  a : Array[JointSection],
  b : Array[JointSection],
) -> Array[CuePin] {
  if a.is_empty() || b.is_empty() {
    return []
  }
  let options = []
  fn first_unique(
    left : Array[JointSection],
    right : Array[JointSection],
  ) -> Unit {
    let mut j = 1
    for i in 1..<left.length() {
      let p = left[i].links[0]
      while j < right.length() && right[j].links[0].target < p.target {
        j += 1
      }
      if j == right.length() ||
        p.target != right[j].links[0].target ||
        p.reference != right[j].links[0].reference {
        options.push(CuePin::{ target: p.target, reference: p.reference, })
        return
      }
    }
  }
  first_unique(a, b)
  first_unique(b, a)
  options
}
