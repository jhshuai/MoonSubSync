///|
/// Enumerate small variable-width paths without a frontier or pair filter.
test "all grouped alternatives respect both occupied ranges in both sweeps" {
  for seed in 0..<70 {
    fn generate(n : Int32, salt : Int32) -> Array[Span] {
      let mut clock = salt * 7
      Array::makei(n, i => {
        let start_ms = clock
        let end_ms = start_ms + 200 + (i * 131 + salt * 31) % 600
        clock = end_ms + (i * 91 + salt * 13) % 520
        { start_ms, end_ms, }
      })
    }
    let t = generate(4 + seed % 2, seed)
    let r = generate(5, seed * 3 % 61)
    let a = align_tracks(r, t, grouped=true).report()
    let mut best = 0
    let mut rival = 0
    fn walk(
      i : Int32,
      j : Int32,
      previous : Int32?,
      score : Int32,
      changed : Bool,
    ) -> Unit {
      best = best.max(score)
      if changed {
        rival = rival.max(score)
      }
      for x = i; x < t.length(); x = x + 1 {
        for y = j; y < r.length(); y = y + 1 {
          for (m, n) in [(1, 1), (1, 2), (2, 1)] {
            if x + m > t.length() || y + n > r.length() {
              continue
            }
            if m == 2 && t[x + 1].start_ms - t[x].end_ms > 400 {
              continue
            }
            if n == 2 && r[y + 1].start_ms - r[y].end_ms > 400 {
              continue
            }
            let d = r[y].start_ms - t[x].start_ms
            let err = (r[y + n - 1].end_ms - t[x + m - 1].end_ms - d).abs()
            if err > 250 {
              continue
            }
            let reward = 1000 - 2 * err - 150 * (m + n - 2)
            let cost = match previous {
              None => 0
              Some(p) => (3 * (p - d).abs()).min(2400)
            }
            let other = !a.anchors.any(q => {
              q.target == x &&
              q.reference == y &&
              q.target_count == m &&
              q.reference_count == n
            })
            walk(x + m, y + n, Some(d), score + reward - cost, changed || other)
          }
        }
      }
    }
    walk(0, 0, None, 0, false)
    assert_eq(a.score, best)
    assert_eq(a.rival_score.unwrap_or(0), rival)
    for k = 1; k < a.anchors.length(); k = k + 1 {
      let p = a.anchors[k - 1]
      assert_true(p.target + p.target_count <= a.anchors[k].target)
      assert_true(p.reference + p.reference_count <= a.anchors[k].reference)
    }
  }
}
