///|
/// A vertex is the start of a matched group. The final vertex is
/// instead its last end. At least one group separates control starts.
priv struct ArcPath {
  error_ms : Int32
  previous : Int32
}

///|
/// Minimax path to a new vertex. Visit longer intervals first to make
/// ties reproducible. An error of 76 marks an unreachable vertex.
fn extend_arcs(
  r : Array[Span],
  t : Array[Span],
  paths : Array[ArcPath],
  end : Int32,
  finish : Bool,
) -> ArcPath {
  if end == 0 {
    return { error_ms: 0, previous: -1, }
  }
  let mut best = 76
  let mut previous = -1
  for start = (end - 7).max(0); start <= end - 2; start = start + 1 {
    if paths[start].error_ms >= best {
      continue
    }
    let error = paths[start].error_ms.max(arc_error(r, t, start, end, finish))
    if error < best {
      best = error
      previous = start
    }
  }
  { error_ms: best, previous, }
}

///|
fn adaptive_choice(
  affine : SectionFit?,
  r : Span,
  t : Span,
  error : Int32,
) -> SectionFit? {
  match prefer_curve(affine, r, t, error) {
    Some(f) if f.curved => Some({ ..f, adaptive: true, })
    other => other
  }
}

///|
/// Prefix and suffix passes use the same directed edges. The backward
/// pass changes traversal order only, never the direction of time.
fn adaptive_scan(
  r : Array[Span],
  t : Array[Span],
  reverse : Bool,
  fits : Array[SectionFit?],
) -> Unit {
  let n = t.length()
  let paths = []
  let suffix = Array::make(n + 1, 76)
  suffix[n] = 0
  for k in 0..<n {
    let start = if reverse { n - 1 - k } else { 0 }
    let end = if reverse { n } else { k + 1 }
    if reverse {
      for j = start + 2; j <= (start + 7).min(n); j = j + 1 {
        if suffix[j] >= suffix[start] {
          continue
        }
        let err = arc_error(r, t, start, j, j == n)
        suffix[start] = suffix[start].min(err.max(suffix[j]))
      }
    } else {
      paths.push(extend_arcs(r, t, paths, k, false))
    }
    if k < 7 || t[end - 1].end_ms - t[start].start_ms < 10000 {
      continue
    }
    let index = if reverse { start } else { end }
    let err = if reverse {
      suffix[start]
    } else {
      extend_arcs(r, t, paths, end, true).error_ms
    }
    fits[index] = adaptive_choice(fits[index], r[start], t[start], err)
  }
}

///|
/// Reconstruct only retained sections using their grouped envelopes.
fn adaptive_knots(
  links : Array[JointLink],
  reference : Array[Span],
  target : Array[Span],
) -> Array[Knot] {
  let r = links.map(g => envelope_at(reference, g.reference, g.reference_count))
  let t = links.map(g => envelope_at(target, g.target, g.target_count))
  let paths = []
  let n = t.length()
  for i in 0..<n {
    paths.push(extend_arcs(r, t, paths, i, false))
  }
  let result = [measured_knot(r[n - 1], t[n - 1], true)]
  let mut at = extend_arcs(r, t, paths, n, true).previous
  while at >= 0 {
    result.push(measured_knot(r[at], t[at], false))
    at = paths[at].previous
  }
  result.rev_in_place()
  result
}
