///|
test "a ten thousand cue reference with four hundred splits retains both cost witnesses" {
  let t = Array::makei(9600, i => cue(i * 4500, 1000))
  let r = []
  for i, x in t {
    if i % 24 == 0 {
      r.push(cue(x.start_ms + 500, 450))
      r.push(cue(x.start_ms + 1050, 450))
    } else {
      r.push(cue(x.start_ms + 500, 1000))
    }
  }
  let plan = @moonsubsync.align_joint(r, t, max_shift_ms=600)
  let report = plan.report()
  assert_true(report.cost == Some(73200))
  assert_true(report.alternate_cost == Some(74400))
  assert_eq(report.sections[0].links.length(), 9600)
  assert_true(plan.apply(t) == shift(t, 500))
}

///|
test "long repeated material exposes two full witnesses and a verified pin selects the later edition" {
  let t = Array::makei(3200, i => cue(i * 4000, 1000))
  let second = shift(t, 15000000)
  let r = t + second
  let ambiguous = @moonsubsync.align_joint(r, t, max_shift_ms=16000000)
  let report = ambiguous.report()
  assert_true(report.cost == Some(1200) && report.alternate_cost == report.cost)
  assert_true(report.distinguishing_starts == [pin(0, 0), pin(0, 3200)])
  assert_true((Some(ambiguous.apply(t)) catch { _ => None }) is None)
  let exact = @moonsubsync.align_joint(r, t, max_shift_ms=16000000, pins=[
    pin(0, 3200),
  ])
  assert_true(exact.apply(t) == second)
}
