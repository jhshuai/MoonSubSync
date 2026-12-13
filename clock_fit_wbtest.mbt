///|
test "minimax rate and feasibility endpoints match full enumeration of all 120001 rates" {
  for rate in [946013, 1000000, 1048576] {
    let t = Array::makei(6, i => Span::{
      start_ms: 100000 * i,
      end_ms: 100000 * i + 2000,
    })
    let r = Array::makei(6, i => {
      let start_ms = rate * i / 10 + 1000 + i % 3 * 8
      Span::{ start_ms, end_ms: start_ms + rate / 500, }
    })
    let mut minimum = 999999999999L
    let mut optimum = 0
    let mut first = 0
    let mut last = 0
    for d = 940000; d <= 1060000; d = d + 1 {
      // Independent full scan. Use end coordinates as well as starts.
      let mut a = 999999999999L
      let mut b = -999999999999L
      for k in 0..<6 {
        let u = 1000000L * r[k].start_ms.to_int64() -
          d.to_int64() * t[k].start_ms.to_int64()
        let v = 1000000L * r[k].end_ms.to_int64() -
          d.to_int64() * t[k].end_ms.to_int64()
        a = a.min(u.min(v))
        b = b.max(u.max(v))
      }
      if b - a < minimum {
        minimum = b - a
        optimum = d
      }
      if b - a <= 150000000L {
        if first == 0 {
          first = d
        }
        last = d
      }
    }
    let report = fit_clock(r, t).report()
    assert_eq(report.rate_ppm, optimum)
    assert_true(report.feasible_ppm == Some((first, last)))
  }
}

///|
test "round tied milliseconds symmetrically" {
  assert_eq(rounded_ms(500000L), 1)
  assert_eq(rounded_ms(-500000L), -1)
  assert_eq(rounded_ms(-499999L), 0)
}
