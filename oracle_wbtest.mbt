///|
/// Independent search over all increasing pair sequences, including
/// prefixes with negative total gain. No use of the optimized frontier.
fn enumerate(
  r : Array[Span],
  t : Array[Span],
  chosen : Array[Anchor],
  limit : Int32,
) -> (Int32, Int32?) {
  let mut optimum = 0
  let mut alternate = 0
  fn visit(
    i : Int32,
    j : Int32,
    prev : Int32?,
    total : Int32,
    different : Bool,
  ) -> Unit {
    if total > optimum {
      optimum = total
    }
    if different && total > alternate {
      alternate = total
    }
    for x = i; x < t.length(); x = x + 1 {
      for y = j; y < r.length(); y = y + 1 {
        let d = r[y].start_ms - t[x].start_ms
        let err = (r[y].end_ms - t[x].end_ms - d).abs()
        if d.abs() > limit || err > 250 {
          continue
        }
        let penalty = match prev {
          None => 0
          Some(p) => if (p - d).abs() < 800 { (p - d).abs() * 3 } else { 2400 }
        }
        let new_pair = !chosen.any(a => a.target == x && a.reference == y)
        visit(
          x + 1,
          y + 1,
          Some(d),
          total + 1000 - err * 2 - penalty,
          different || new_pair,
        )
      }
    }
  }
  visit(0, 0, None, 0, false)
  (optimum, if alternate == 0 { None } else { Some(alternate) })
}

///|
test "bidirectional sparse optimum and competing pairing agree with exhaustive search" {
  for seed in 0..<192 {
    let r = Array::makei(3 + seed % 3, i => {
      let start_ms = i * 1500 + i * seed * 7 % 701
      { start_ms, end_ms: start_ms + 300 + (i * 53 + seed * 47) % 450, }
    })
    let t = Array::makei(3 + seed / 3 % 3, i => {
      let start_ms = i * 1450 + (i * seed * 13 + seed) % 601
      { start_ms, end_ms: start_ms + 300 + (seed * 19 + i * 127) % 450, }
    })
    let limit = [0, 700, 1600, 8000][seed % 4]
    let result = align_tracks(r, t, max_shift_ms=limit).report()
    let (best, rival) = enumerate(r, t, result.anchors, limit)
    assert_eq(result.score, best)
    assert_true(result.rival_score == rival)
    let mut sum = 0
    for i, a in result.anchors {
      sum += a.reward
      if i > 0 {
        let p = result.anchors[i - 1]
        assert_true(p.target < a.target && p.reference < a.reference)
        let diff = (p.shift_ms - a.shift_ms).abs()
        sum -= if diff < 800 { 3 * diff } else { 2400 }
      }
    }
    assert_eq(sum, best)
  }
}
