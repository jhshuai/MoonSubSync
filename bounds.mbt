///|
/// Shared admissibility test. Differences and times fit in Int32 after validation.
fn pair_reward(r : Span, t : Span) -> Int32 {
  let delta = (r.end_ms - r.start_ms - (t.end_ms - t.start_ms)).abs()
  if delta <= 250 {
    1000 - 2 * delta
  } else {
    0
  }
}

///|
fn transition(a : Int32, b : Int32) -> Int32 {
  let delta = (a - b).abs()
  if delta >= 800 {
    2400
  } else {
    3 * delta
  }
}

///|
/// A feasible increasing path built from same-index matches. It need not
/// be optimal, or even cover either track. Use its score only as a bound.
priv struct Baseline {
  prefix : Array[Int32]
  suffix : Array[Int32]
  count : Array[Int32]
}

///|
fn baseline(r : Array[Span], t : Array[Span], window : Int32) -> Baseline {
  let size = r.length().min(t.length())
  let prefix = Array::make(size + 1, 0)
  let suffix = Array::make(size + 1, 0)
  let count = Array::make(size + 1, 0)
  let mut previous = None
  for i in 0..<size {
    prefix[i + 1] = prefix[i]
    count[i + 1] = count[i]
    let d = r[i].start_ms - t[i].start_ms
    let reward = pair_reward(r[i], t[i])
    if d.abs() <= window && reward > 0 {
      let cost = match previous {
        None => 0
        Some(p) => transition(p, d)
      }
      prefix[i + 1] += reward - cost
      count[i + 1] += 1
      previous = Some(d)
    }
  }
  previous = None
  for i = size - 1; i >= 0; i = i - 1 {
    suffix[i] = suffix[i + 1]
    if count[i + 1] != count[i] {
      let d = r[i].start_ms - t[i].start_ms
      let cost = match previous {
        None => 0
        Some(p) => transition(p, d)
      }
      suffix[i] += pair_reward(r[i], t[i]) - cost
      previous = Some(d)
    }
  }
  { prefix, suffix, count, }
}

///|
/// If a new pair conflicts with the diagonal path, at least one of the
/// two paths must contain a pair outside any proposed winner. The lower
/// score therefore bounds both the optimum and its strongest rival.
fn Baseline::certificate(
  self : Baseline,
  i : Int32,
  j : Int32,
  reward : Int32,
) -> Int32 {
  let size = self.count.length() - 1
  let lo = i.min(j)
  let hi = (i.max(j) + 1).min(size)
  if i == j || self.count[lo] == self.count[hi] {
    return 0
  }
  // A prefix and a suffix can be attached independently, each at a
  // cost of at most 2400. Drop either side if its guarantee is negative.
  let alternative = reward +
    (self.prefix[lo] - 2400).max(0) +
    (self.suffix[hi] - 2400).max(0)
  self.prefix[size].min(alternative).max(0)
}

///|
/// No strictly increasing path through (i,j) can earn more than this,
/// even with free transitions and perfect matches on either side.
fn ceiling(i : Int32, j : Int32, t : Int32, r : Int32, reward : Int32) -> Int32 {
  reward + 1000 * (i.min(j) + (t - i - 1).min(r - j - 1))
}

///|
/// Combine adjacent spans only for matching. Their gap is part of the
/// observed envelope and stays unmodified in the output document.
fn joined(track : Array[Span], at : Int32) -> Span? {
  let next = at + 1
  if next >= track.length() || track[next].start_ms - track[at].end_ms > 400 {
    None
  } else {
    Some({ start_ms: track[at].start_ms, end_ms: track[next].end_ms, })
  }
}

///|
/// Scan once to establish a witness, then again to materialize just the
/// pairs that could affect either reported optimum. Both scans use the
/// same admissibility predicate. Strict inequality preserves all ties.
fn pairs(
  reference : Array[Span],
  target : Array[Span],
  window : Int32,
  grouped : Bool,
) -> (Array[Anchor], Int32) raise SyncError {
  let base = baseline(reference, target, window)
  let nodes = []
  let variants = if grouped { 3 } else { 1 }
  let mut floor = 0
  let mut candidates = 0
  for pass in 0..<2 {
    let mut left = 0
    let mut work = 0
    for i, cue in target {
      while left < reference.length() &&
            reference[left].start_ms < cue.start_ms - window {
        left += 1
      }
      for j = left; j < reference.length(); j = j + 1 {
        let other = reference[j]
        let shift = other.start_ms - cue.start_ms
        if shift > window {
          break
        }
        work += 1
        if work > 4000000 {
          raise LimitExceeded(
            "time window covers more than 4000000 pairs; narrow max_shift_ms or split chapters",
          )
        }
        for kind in 0..<variants {
          let reward = match kind {
            0 => pair_reward(other, cue)
            1 =>
              match joined(reference, j) {
                None => continue
                Some(b) => pair_reward(b, cue) - 150
              }
            _ =>
              match joined(target, i) {
                None => continue
                Some(b) => pair_reward(other, b) - 150
              }
          }
          if reward <= 0 {
            continue
          }
          let target_count = if kind == 2 { 2 } else { 1 }
          let reference_count = if kind == 1 { 2 } else { 1 }
          if pass == 0 {
            candidates += 1
            // The certificate only needs ordinary pairs as witnesses.
            if kind == 0 {
              floor = floor.max(base.certificate(i, j, reward))
            }
          } else if ceiling(
              i,
              j,
              target.length() + 1 - target_count,
              reference.length() + 1 - reference_count,
              reward,
            ) >=
            floor {
            if nodes.length() >= 60000 {
              raise LimitExceeded(
                "more than 60000 candidates remain after exact pruning; narrow max_shift_ms or split chapters",
              )
            }
            nodes.push({
              target: i,
              reference: j,
              target_count,
              reference_count,
              shift_ms: shift,
              reward,
            })
          }
        }
      }
    }
  }
  (nodes, candidates)
}
