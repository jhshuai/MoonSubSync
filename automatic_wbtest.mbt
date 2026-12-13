///|
test "incremental cubic sweeps match fresh fits across cut phases and outliers" {
  for base in 0..<4 {
    let t = Array::makei(49, i => Span::{
      start_ms: i * 3000,
      end_ms: i * 3000 + 1200,
    })
    fn at(x : Int32) -> Int32 {
      x + (x.to_int64() * x.to_int64() / 6000000L).to_int()
    }
    let r = t.map(x => Span::{ start_ms: at(x.start_ms), end_ms: at(x.end_ms), })
    for noisy in [false, true] {
      if noisy {
        let a = r[22]
        r[22] = { ..a, end_ms: a.end_ms + 100, }
      }
      for reverse in [false, true] {
        let fits = Array::make(50, None)
        scan_curves(r, t, base, reverse, fits)
        for size in 8..<50 {
          let start = if reverse { 49 - size } else { 0 }
          let end = start + size
          let links = Array::makei(size, i => JointLink::{
            target: base + i + start,
            reference: i + start,
            target_count: 1,
            reference_count: 1,
          })
          let expected = automatic_fit(
            None,
            r[start:end].to_owned(),
            t[start:end].to_owned(),
            links,
          )
          let actual = fits[if reverse { start } else { end }]
          assert_true(
            actual.map(x => x.price()) == expected.map(x => x.price()),
          )
        }
      }
    }
  }
}

///|
test "uncertified speed controls and a single malformed held-out endpoint reject a curve" {
  let t = Array::makei(12, i => Span::{
    start_ms: i * 5000,
    end_ms: i * 5000 + 1000,
  })
  let r = t.copy()
  r[1] = { ..r[1], end_ms: 6076, }
  assert_eq(arc_error(r, t, 0, 4, false), 76)
  r[1] = { ..r[1], end_ms: 6075, }
  assert_eq(arc_error(r, t, 0, 4, false), 75)
  r[0] = { ..r[0], end_ms: 1061, }
  assert_eq(arc_error(r, t, 0, 4, false), 76)
  r[0] = t[0]
  assert_eq(arc_error(r, t, 0, 4, false), 75)
}
