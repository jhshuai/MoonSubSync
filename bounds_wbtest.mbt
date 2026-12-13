///|
/// Run the original path solver on the entire graph, independently of the
/// pruning heuristic. Compare the actual witnesses, not just the score.
test "exact pruning preserves both paths across repeats, cuts and missing rows" {
  let mut reductions = 0
  for seed in 0..<48 {
    let r : Array[Span] = []
    let t : Array[Span] = []
    for i in 0..<48 {
      let x = i * 4000
      let length = 900 + seed * i * 83 % 1100
      let shift = if i < 24 { 2000 } else { 4000 }
      if seed % 4 != 1 || i != 44 {
        r.push({ start_ms: x, end_ms: x + length, })
      }
      if seed % 4 != 2 || i != 47 {
        t.push({
          start_ms: x + shift,
          end_ms: x + shift + length + i * seed % 37,
        })
      }
    }
    let all = []
    for i, a in t {
      for j, b in r {
        let reward = pair_reward(b, a)
        if reward > 0 {
          all.push({
            target: i,
            target_count: 1,
            reference_count: 1,
            reference: j,
            reward,
            shift_ms: b.start_ms - a.start_ms,
          })
        }
      }
    }
    let (path, score, other) = solve(all, r.length())
    let actual = align_tracks(r, t).report()
    assert_eq(actual.candidates, all.length())
    assert_true(actual.anchors == path)
    assert_eq(actual.score, score)
    assert_true(actual.rival_anchor == all.get(other.id))
    if other.id >= 0 {
      assert_true(actual.rival_score == Some(other.score))
    }
    if actual.pruned > 0 {
      reductions += 1
    }
  }
  assert_true(reductions >= 40)
}

///|
test "long translation with an intermission fits the default window" {
  let r = Array::makei(1200, i => {
    let start_ms = i * 3000
    { start_ms, end_ms: start_ms + 600 + i * 137 % 1571, }
  })
  let t = r.map(a => {
    let d = if a.start_ms < 1800000 { 2500 } else { 17500 }
    Span::{ start_ms: a.start_ms + d, end_ms: a.end_ms + d, }
  })
  let plan = align_tracks(r, t)
  let report = plan.report()
  assert_true(report.candidates > 60000)
  assert_true(report.candidates - report.pruned < 60000)
  assert_true(report.segments.map(s => s.shift_ms) == [-2500, -17500])
  assert_true(apply_alignment(plan, t) == r)
}
