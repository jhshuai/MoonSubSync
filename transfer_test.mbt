///|
test "independent companion boundaries follow each clock through silence and exact edges" {
  let t = scene(1000, 5000, 1000) + scene(40000, 5000, 1000)
  let r = scene(2000, 4800, 960) + scene(43000, 5200, 1040)
  let p = @moonsubsync.align_joint(r, t)
  let extra = [
    cue(1000, 5000),
    cue(19000, 3000),
    cue(41000, 10000),
    cue(59000, 2000),
  ]
  let transfer = p.transfer(extra)
  let expected = [
    cue(2000, 4800),
    cue(19280, 2880),
    cue(44040, 10400),
    cue(62760, 2080),
  ]
  assert_true(
    transfer.report().section_by_cue == [Some(0), Some(0), Some(1), Some(1)],
  )
  assert_true(transfer.apply(extra) == expected)
  transfer.apply(extra).clear()
  assert_true((Some(transfer.apply(t)) catch { _ => None }) is None)
  assert_true(transfer.apply(extra) == expected)
}

///|
test "reject gaps, cuts and extrapolation without returning partial cues" {
  let t = scene(1000, 5000, 1000) + scene(40000, 5000, 1000)
  let p = @moonsubsync.align_joint(t, t, cuts=[pin(5, 5)])
  let extra = [
    cue(0, 500),
    cue(1000, 500),
    cue(21000, 5000),
    cue(30000, 100),
    cue(40000, 900),
    cue(61000, 500),
  ]
  let plan = p.transfer(extra)
  let e = plan.report()
  assert_true(e.section_by_cue == [None, Some(0), None, None, Some(1), None])
  assert_eq(e.blockers.length(), 4)
  e.blockers.clear()
  e.section_by_cue.clear()
  assert_true((Some(plan.apply(extra)) catch { _ => None }) is None)
  assert_true(p.transfer(t).apply(t) == t)
  let uncertain = @moonsubsync.align_joint(t + shift(t, 100000), t)
  let bad = uncertain.transfer(t)
  assert_true((Some(bad.apply(t)) catch { _ => None }) is None)
}

///|
test "transfer uses the full cubic and refuses a rounding collapse" {
  let t = Array::makei(20, i => cue(i * 4000, 1000))
  let r = Array::makei(20, i => quadratic_cue(i * 4000, 0, 3200000L))
  let joint = @moonsubsync.align_joint(r, t, curve=true)
  let extra = [cue(34500, 1500), cue(50000, 4000)]
  let result = joint.transfer(extra).apply(extra)
  assert_true((result[1].end_ms - quadratic_time(54000, 3200000L)).abs() < 10)
  let a = scene(0, 5000, 1000)
  let b = scene(0, 4750, 950)
  let narrow = [cue(110, 1)]
  let blocked = @moonsubsync.align_joint(b, a).transfer(narrow)
  assert_true((Some(blocked.apply(narrow)) catch { _ => None }) is None)
}

///|
test "inverse transfer rejects skipped and repeated milliseconds and recovers" {
  let t = scene(0, 5000, 1000)
  for (step, width, y) in [(5200, 1040, 13), (4800, 960, 12)] {
    let guide = @moonsubsync.align_joint(scene(0, step, width), t)
    let bad = [cue(y, 500)]
    let inverse = guide.reverse_transfer(bad)
    assert_true(
      inverse.report().blockers.any(x => x.contains("unique inverse")),
    )
    assert_true((Some(inverse.apply(bad)) catch { _ => None }) is None)
    let clean = [cue(0, width)]
    assert_true(guide.reverse_transfer(clean).apply(clean) == [t[0]])
  }
}

///|
test "reverse companion respects edits and exact nonlinear endpoints" {
  let t = scene(1000, 5000, 1000) + scene(40000, 5000, 1000)
  let r = scene(2000, 5000, 1000) + scene(43000, 5000, 1000)
  let p = @moonsubsync.align_joint(r, t, cuts=[pin(5, 5)])
  assert_true(p.reverse_transfer(r).apply(r) == t)
  assert_false(
    p.reverse_transfer([cue(22000, 22000)]).report().blockers.is_empty(),
  )
  let x = Array::makei(24, i => cue(i * 4000, 1000))
  let y = Array::makei(24, i => quadratic_cue(i * 4000, 0, 4000000L))
  let curve = @moonsubsync.align_joint(y, x, adaptive=true, max_shift_ms=2500)
  assert_false(curve.report().sections[0].knots.is_empty())
  let projected = curve.apply(x)
  assert_true(curve.reverse_transfer(projected).apply(projected) == x)
}
