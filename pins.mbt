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
  rows : Array[Int32]
  columns : Array[Int32]
  sorted : Array[CuePin]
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
) -> PinGrid raise SyncError {
  if pins.length() > r.min(t) {
    raise InvalidTrack("too many pins for the available cue positions")
  }
  let sorted = pins.copy()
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
        "pins must be unique and strictly increasing on both tracks",
      )
    }
  }
  {
    rows: labels(t, sorted.map(p => p.target)),
    columns: labels(r, sorted.map(p => p.reference)),
    sorted,
  }
}

///|
/// A pinned row or column may begin a joined group, never be swallowed
/// by the second half of the previous match.
fn PinGrid::permits(
  self : PinGrid,
  i : Int32,
  j : Int32,
  m : Int32,
  n : Int32,
) -> Bool {
  self.rows[i] == self.columns[j] &&
  (m == 1 || self.rows[i + 1] % 2 == 0) &&
  (n == 1 || self.columns[j + 1] % 2 == 0)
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
