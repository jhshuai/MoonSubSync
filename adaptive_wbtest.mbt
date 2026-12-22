///|
test "both directional scans match exhaustive control choices including the last end" {
  let t = Array::makei(16, i => Span::{
    start_ms: i * 5000,
    end_ms: i * 5000 + 1000,
  })
  fn tick(x : Int32) -> Int32 {
    x + (x.to_int64() * x.to_int64() / 3500000L).to_int()
  }
  let r = t.map(x => Span::{
    start_ms: tick(x.start_ms),
    end_ms: tick(x.end_ms),
  })
  fn enumerate(i : Int32, end : Int32) -> Int32 {
    if i == end {
      return 0
    }
    let mut best = 76
    for j = i + 2; j <= end.min(i + 7); j = j + 1 {
      best = best.min(arc_error(r, t, i, j, j == end).max(enumerate(j, end)))
    }
    best
  }
  for reverse in [true, false] {
    let fits = Array::make(17, None)
    adaptive_scan(r, t, reverse, fits)
    for size in 8..<17 {
      let i = if reverse { 16 - size } else { 0 }
      let expected = enumerate(i, i + size)
      assert_eq(
        fits[if reverse { i } else { size }].map(f => f.error_ms).unwrap_or(76),
        expected,
      )
    }
  }
}
