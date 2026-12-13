///|
test "forward and backward hulls agree with refitting every noisy prefix" {
  let t = Array::makei(65, i => Span::{
    start_ms: 321000000 + i * 4200,
    end_ms: 321001000 + i * 4200,
  })
  let r = Array::makei(65, i => Span::{
    start_ms: 320000000 + i * 4116 + i * 17 % 23,
    end_ms: 320000980 + i * 4116 + i * 7 % 31,
  })
  for reverse in [true, false] {
    let fits = scan_diagonal(r, t, reverse)
    for n in 4..<66 {
      let start = if reverse { 65 - n } else { 0 }
      let a = r[start:start + n].to_owned()
      let b = t[start:start + n].to_owned()
      let p = best_rate(a, b, 940000, 1060000)
      let v = intercepts(a, b, p)
      guard fits[if reverse { start } else { n }] is Some(fit) else {
        fail("missing diagonal fit")
      }
      assert_eq(fit.rate, p)
      assert_eq(fit.offset, v.low + v.width() / 2L)
      assert_eq(fit.error_ms, rounded_ms(v.high - fit.offset))
    }
  }
}
