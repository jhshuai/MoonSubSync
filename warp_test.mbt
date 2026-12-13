///|
test "verified sparse pairs preserve anchors and curve through unpinned cues" {
  let t = [cue(0, 1000), cue(3000, 1000), cue(6000, 1500), cue(11000, 1000)]
  let r = [cue(1000, 980), cue(11980, 1020)]
  let pins : Array[@moonsubsync.CuePin] = [
    { target: 3, reference: 1, },
    { target: 0, reference: 0, },
  ]
  let plan = @moonsubsync.fit_warp(r, t, pins~)
  let report = plan.report()
  assert_eq(report.knots.length(), 4)
  for k in report.knots {
    assert_eq(plan.project_ms(k.target_ms), k.reference_ms)
  }
  let mut prev = 0
  for x in 0..<12001 {
    let y = plan.project_ms(x)
    assert_true(y >= prev)
    prev = y
  }
  // Harmonic derivatives at 1000 and 11000 give a midpoint 25ms
  // below the straight line joining the two inner pins.
  assert_eq(plan.project_ms(6000), 6955)
  let out = plan.apply(t)
  assert_true(out[0] == r[0] && out[3] == r[1])
  report.knots.clear()
  pins.clear()
  assert_eq(plan.project_ms(6000), 6955)
  assert_true((Some(plan.project_ms(-1)) catch { _ => None }) is None)
  assert_true((Some(plan.project_ms(12001)) catch { _ => None }) is None)
  assert_true((Some(plan.apply(r)) catch { _ => None }) is None)
  assert_true(plan.apply(t) == out)
}

///|
test "warp refuses missing anchors excessive speed and contradictory touching times" {
  let t = [cue(0, 1000), cue(1000, 1000)]
  let pins : Array[@moonsubsync.CuePin] = [
    { target: 0, reference: 0, },
    { target: 1, reference: 1, },
  ]
  assert_true(
    (Some(@moonsubsync.fit_warp(t, t, pins=[])) catch { _ => None }) is None,
  )
  for
    r in [
      [cue(0, 1000), cue(1001, 1000)],
      [cue(0, 1061), cue(1061, 1000)],
      [cue(0, 940), cue(940, 1060)],
    ] {
    assert_true(
      (Some(@moonsubsync.fit_warp(r, t, pins~)) catch { _ => None }) is None,
    )
  }
  let r = [cue(1500, 1000), cue(2500, 1000)]
  let blocked = @moonsubsync.fit_warp(r, t, pins~, max_shift_ms=1499)
  blocked.report().blockers.clear()
  assert_true((Some(blocked.apply(t)) catch { _ => None }) is None)
  let ok = @moonsubsync.fit_warp(r, t, pins~, max_shift_ms=1500)
  assert_eq(ok.report().knots.length(), 3)
  assert_true(ok.apply(t) == r)
}

///|
test "long interval arithmetic and collapsed milliseconds" {
  let t = [cue(0, 1000), cue(200000000, 5000), cue(359998999, 1000)]
  let pins : Array[@moonsubsync.CuePin] = [
    { target: 0, reference: 0, },
    { target: 2, reference: 2, },
  ]
  let plan = @moonsubsync.fit_warp(t, t, pins~)
  for x in [0, 1, 123456789, 310000000, 359999999] {
    assert_eq(plan.project_ms(x), x)
  }
  let small = [cue(0, 100), cue(110, 1), cue(200, 100)]
  let r = [cue(0, 95), cue(190, 95)]
  let blocked = @moonsubsync.fit_warp(r, small, pins=[
    pins[0],
    { target: 2, reference: 1, },
  ])
  assert_true((Some(blocked.apply(small)) catch { _ => None }) is None)
}
