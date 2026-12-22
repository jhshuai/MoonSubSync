///|
test "adaptive controls avoid a bad duration without discarding the observation" {
  let t = Array::makei(24, i => cue(i * 4000, 1000))
  let r = Array::makei(24, i => quadratic_cue(i * 4000, 0, 4000000L))
  r[8] = { ..r[8], end_ms: r[8].end_ms + 60, }
  let fixed = @moonsubsync.align_joint(r, t, curve=true, max_shift_ms=2500)
  assert_true(fixed.report().sections.length() != 1)
  let plan = @moonsubsync.align_joint(r, t, adaptive=true, max_shift_ms=2500)
  let e = plan.report()
  assert_eq(e.sections.length(), 1)
  assert_true(e.sections[0].max_error_ms >= 50)
  assert_false(e.sections[0].knots.any(k => k.target_ms == 32000))
  assert_eq(e.sections[0].links.length(), 24)
  assert_true(largest_difference(plan.apply(t), r) <= 75)
  assert_true(
    e ==
    @moonsubsync.align_joint(r, t, adaptive=true, max_shift_ms=2500).report(),
  )
}

///|
test "adaptive timing works across a split and never changes an exact affine fit" {
  let t = Array::makei(24, i => cue(i * 4000, 1000))
  let r = Array::makei(24, i => quadratic_cue(i * 4000, 0, 4000000L))
  let split = [cue(0, 400), cue(500, 500), ..t[1:]]
  let plan = @moonsubsync.align_joint(
    r,
    split,
    adaptive=true,
    bridge=true,
    max_shift_ms=2500,
  )
  assert_eq(plan.report().sections.length(), 1)
  assert_eq(plan.apply(split).length(), 25)
  assert_true(
    @moonsubsync.align_joint(t, t, adaptive=true).report() ==
    @moonsubsync.align_joint(t, t).report(),
  )
}
