///|
test "interpolation bounds agree with all feasible rate and intercept extremes" {
  let t = Array::makei(5, i => Span::{
    start_ms: i * 5000,
    end_ms: i * 5000 + 800,
  })
  let r = Array::makei(5, i => Span::{
    start_ms: i * 5100 + 400 + i % 3 * 13,
    end_ms: i * 5100 + 1200 + i % 2 * 19,
  })
  let clock = RollingClock::new()
  for i, x in t {
    clock.observe(x, r[i])
  }
  let rate = best_rate(r, t, 940000, 1060000)
  guard feasible_rates(r, t, rate) is Some(bounds) else {
    fail("no calibration interval")
  }
  for x in [7100, 11450, 18200] {
    let mut low = 1000000000000L
    let mut high = -1000000000000L
    for p = bounds.0; p <= bounds.1; p = p + 1 {
      let votes = intercepts(r, t, p)
      let base = x.to_int64() * p.to_int64()
      low = low.min(base + votes.high - 75000000L)
      high = high.max(base + votes.low + 75000000L)
    }
    assert_true(
      projection_range(clock, bounds, x) == (rounded_ms(low), rounded_ms(high)),
    )
  }
}
