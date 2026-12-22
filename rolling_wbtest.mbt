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

///|
test "endpoint bounds preserve full-domain optima at extreme times and on rollback" {
  for ppm in [939999, 940000, 971111, 1000000, 1059999, 1060000, 1060001] {
    let model = RollingClock::new()
    let r = []
    let t = []
    for i in 0..<40 {
      let x = 200000000 + i * 2700000
      let y = rounded_ms(x.to_int64() * ppm.to_int64()) + i * 37 % 71
      t.push(Span::{ start_ms: x, end_ms: x + 1000, })
      r.push(Span::{ start_ms: y, end_ms: y + 1000, })
      model.observe(t[i], r[i])
      let p = best_rate(r, t, 940000, 1060000)
      let w = intercepts(r, t, p).width()
      let (ok, fit) = model.fit()
      assert_eq(ok, w <= 150000000L)
      if ok {
        guard model.search_range() is Some((lo, hi)) else {
          fail("lost optimum")
        }
        assert_true(lo <= p && p <= hi)
        if fit is Some(f) {
          assert_eq(f.rate, p)
        }
      }
    }
  }
}

///|
test "an exact affine track leaves one integer rate and widening survives rollback" {
  let m = RollingClock::new()
  m.observe({ start_ms: 0, end_ms: 1000, }, { start_ms: 500, end_ms: 1480, })
  let mark = m.mark()
  assert_true(m.search_range() == Some((980000, 980000)))
  m.observe({ start_ms: 300000000, end_ms: 300001000, }, {
    start_ms: 350000000,
    end_ms: 350001000,
  })
  assert_true(m.search_range() is None)
  m.restore(mark)
  assert_true(m.search_range() == Some((980000, 980000)))
}
