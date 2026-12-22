///|
test "triple splits and changed two-part phrasing share one clock and keep internal pauses" {
  let t = [
    cue(0, 3000),
    cue(5000, 800),
    cue(6000, 800),
    cue(7000, 1000),
    cue(10000, 800),
    cue(11000, 2000),
    cue(15000, 3000),
    cue(20000, 3000),
    cue(25000, 3000),
  ]
  let r = [
    cue(1000, 800),
    cue(1900, 800),
    cue(2800, 1080),
    cue(5800, 2880),
    cue(10600, 1850),
    cue(12550, 930),
    cue(15400, 2880),
    cue(20200, 2880),
    cue(25000, 2880),
  ]
  assert_true(@moonsubsync.align_joint(r, t).report().cost is None)
  let plan = @moonsubsync.align_joint(r, t, regroup=true)
  let e = plan.report()
  assert_true(e.cost == Some(2280))
  assert_true(
    e.sections[0].links.map(l => (l.target_count, l.reference_count)) ==
    [(1, 3), (3, 1), (2, 2), (1, 1), (1, 1), (1, 1)],
  )
  let expected = t.map(x => {
    cue(1000 + x.start_ms * 96 / 100, (x.end_ms - x.start_ms) * 96 / 100)
  })
  assert_true(plan.apply(t) == expected)
  assert_true(
    e.internal_breaks.map(b => (b.left_target, b.end_ms, b.next_start_ms)) ==
    [(1, 6568, 6760), (2, 7528, 7720), (4, 11368, 11560)],
  )
  e.internal_breaks.clear()
  assert_eq(plan.report().internal_breaks.length(), 3)
  for pair in [pin(0, 2), pin(3, 3), pin(5, 5)] {
    assert_true(
      @moonsubsync.align_joint(r, t, regroup=true, pins=[pair]).report().cost
      is None,
    )
  }
}

///|
test "all pauses of a three-cue group obey the inclusive join limit" {
  let t = scene(0, 5000, 3000)
  for gap in [400, 401, 399] {
    let r = [cue(0, 600), cue(1000, 600), cue(1600 + gap, 1400 - gap), ..t[1:]]
    let p = @moonsubsync.align_joint(r, t, regroup=true, max_shift_ms=0)
    if gap <= 400 {
      assert_true(p.apply(t) == t)
      assert_true(p.report().unmatched_reference.is_empty())
    } else {
      assert_true(p.report().cost is None)
    }
  }
}
