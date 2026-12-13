///|
fn pin(t : Int32, r : Int32) -> @moonsubsync.CuePin {
  { target: t, reference: r, }
}

///|
test "pin the later occurrence and recompute rather than authorizing a tie" {
  let t = scene(0, 5000, 1500)
  let other = scene(50000, 4800, 1440)
  let r = t + other
  let pending = @moonsubsync.align_joint(r, t)
  let report = pending.report()
  assert_true(report.cost == report.alternate_cost)
  assert_true(report.distinguishing_starts == [pin(0, 0), pin(0, 5)])
  report.alternate_sections[0].links.clear()
  report.blockers.clear()
  assert_eq(pending.report().alternate_sections[0].links.length(), 5)
  assert_true((Some(pending.apply(t)) catch { _ => None }) is None)
  let pins = [pin(4, 9), pin(0, 5)]
  let selected = @moonsubsync.align_joint(r, t, pins~)
  assert_true(selected.report().pins == [pin(0, 5), pin(4, 9)])
  assert_eq(pins[0].target, 4)
  pins.clear()
  assert_eq(selected.report().pins.length(), 2)
  assert_true(selected.apply(t) == other)
  assert_true(
    selected.report() ==
    @moonsubsync.align_joint(r, t, pins=[pin(0, 5), pin(4, 9)]).report(),
  )
}

///|
test "a pin cannot be skipped, interpolated, or consumed inside a split" {
  let t = scene(1000, 5000, 1500)
  let reduced = [..t[:2], ..t[3:]]
  let bridge = @moonsubsync.align_joint(reduced, t, bridge=true, pins=[
    pin(2, 2),
  ])
  assert_true(bridge.report().cost is None)
  let split = [cue(1000, 700), cue(1800, 700), ..t[1:]]
  let ok = @moonsubsync.align_joint(split, t, pins=[pin(0, 0)])
  assert_true(ok.apply(t) == t)
  let conflict = @moonsubsync.align_joint(split, t, pins=[pin(0, 1)])
  assert_true(conflict.report().cost is None)
  let reverse = @moonsubsync.align_joint(t, split, pins=[pin(1, 0)])
  assert_true(reverse.report().cost is None)
  let combined = @moonsubsync.align_joint(t, split, pins=[pin(0, 0)])
  assert_true(combined.apply(split) == split)
}

///|
test "reject repeated, crossing and invalid pins without affecting later fits" {
  let t = scene(0, 5000, 1500)
  for
    bad in [
      [pin(-1, 0)],
      [pin(2, 5)],
      [pin(1, 1), pin(1, 2)],
      [pin(2, 1), pin(1, 2)],
      [pin(1, 1), pin(2, 1)],
    ] {
    assert_true(
      (Some(@moonsubsync.align_joint(t, t, pins=bad)) catch { _ => None })
      is None,
    )
  }
  let beyond = @moonsubsync.align_joint(
    t + shift(t, 50000),
    t,
    pins=[pin(1, 6)],
    max_shift_ms=20000,
  )
  assert_true(beyond.report().cost is None)
  assert_true(@moonsubsync.align_joint(t, t, pins=[pin(2, 2)]).apply(t) == t)
}

///|
test "a verified match cannot unlock unrelated ambiguities" {
  let t = scene(0, 5000, 1500) + scene(40000, 5000, 1500)
  let r = scene(0, 5000, 1500) +
    scene(60000, 4800, 1440) +
    scene(120000, 5200, 1560)
  let partial = @moonsubsync.align_joint(r, t, pins=[pin(0, 0)])
  assert_true(!partial.report().blockers.is_empty())
  let full = @moonsubsync.align_joint(r, t, pins=[pin(0, 0), pin(5, 10)])
  assert_true(full.apply(t) == r[:5].to_owned() + r[10:].to_owned())
}
