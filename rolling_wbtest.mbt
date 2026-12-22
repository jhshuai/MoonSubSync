///|
test "rollback hulls match exhaustive endpoint scans after touching starts and sibling branches" {
  let clock = RollingClock::new()
  let marks = []
  let r = []
  let t = []
  for i in 0..<100 {
    let x = 310000000 + i * 3000
    let y = 300000000 + i * 2940
    marks.push(clock.mark())
    t.push(Span::{ start_ms: x, end_ms: x + 3000, })
    r.push(Span::{ start_ms: y + i % 15, end_ms: y + 2930, })
    clock.observe(t[i], r[i])
  }
  for i = 99; i >= 0; i = i - 1 {
    clock.restore(marks[i])
    r[i] = Span::{ start_ms: r[i].start_ms, end_ms: r[i].end_ms + 47, }
    clock.observe(t[i], r[i])
    let rate = best_rate(r, t, 940000, 1060000)
    let (ok, chosen) = clock.fit()
    assert_true(ok)
    guard chosen is Some(fit) else { fail("missing fit") }
    assert_eq(rate, fit.rate)
    for p in [939999, rate, 1000000, 1060001] {
      let v = clock.band(p)
      let expected = intercepts(r, t, p)
      assert_eq(v.low, expected.low)
      assert_eq(v.high, expected.high)
    }
    clock.restore(marks[i])
    ignore(t.pop())
    ignore(r.pop())
  }
  assert_true(clock.high.is_empty() && clock.low.is_empty())
}

///|
test "separate a clipped optimum from an infeasible prefix" {
  let clock = RollingClock::new()
  let t = Span::{ start_ms: 0, end_ms: 1000, }
  clock.observe(t, { start_ms: 0, end_ms: 1061, })
  let (ok, fit) = clock.fit()
  assert_true(ok && fit is None)
  clock.observe({ start_ms: 2000, end_ms: 3000, }, {
    start_ms: 4000,
    end_ms: 5000,
  })
  assert_false(clock.fit().0)
}
