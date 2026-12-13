///|
fn scene(base : Int32, step : Int32, width : Int32) -> Array[@moonsubsync.Span] {
  Array::makei(5, i => cue(base + i * step, width))
}

///|
test "two local clocks, a deleted scene and opposite grouping directions" {
  let t1 = scene(1000, 5000, 1500)
  let t2 = scene(60000, 5000, 1500)
  let r1 = scene(3000, 4800, 1440)
  let r2 = scene(70000, 5200, 1560)
  let r = [cue(3000, 600), cue(3700, 740), ..r1[1:], cue(35000, 9000), ..r2]
  let t = [..t1, ..t2[:4], cue(80000, 600), cue(80700, 800)]
  let plan = @moonsubsync.align_joint(r, t)
  let report = plan.report()
  assert_true(report.sections.map(p => p.rate_ppm) == [960000, 1040000])
  assert_true(report.unmatched_reference == [6])
  assert_true(report.cost == Some(2760))
  assert_eq(report.sections[0].links[0].reference_count, 2)
  assert_eq(report.sections[1].links[4].target_count, 2)
  let expected = [..r1, ..r2[:4], cue(90800, 624), cue(91528, 832)]
  assert_true(plan.apply(t) == expected)
  report.sections[0].links.clear()
  assert_eq(plan.report().sections[0].links.length(), 5)
  assert_true((Some(plan.apply(expected)) catch { _ => None }) is None)
  assert_true(plan.apply(t) == expected)
}

///|
test "near duplicates block, even if one route has lower residual" {
  let t = scene(0, 5000, 1500)
  let other = scene(40000, 5000, 1500)
  other[2] = cue(50020, 1500)
  let p = @moonsubsync.align_joint(t + other, t)
  let e = p.report()
  assert_true(e.cost == Some(1200))
  assert_true(e.alternate_cost == Some(1240))
  e.blockers.clear()
  assert_true((Some(p.apply(t)) catch { _ => None }) is None)
  let fixed = @moonsubsync.align_joint(t + other, t, max_shift_ms=100)
  assert_true(fixed.apply(t) == t)
}

///|
test "joint limits and no fit never return a partial output" {
  let t = scene(0, 5000, 1500)
  let too_many = Array::makei(241, i => cue(i * 2000, 1500))
  assert_true(
    (Some(@moonsubsync.align_joint(t, too_many)) catch { _ => None }) is None,
  )
  let partial = @moonsubsync.align_joint(t, t + [cue(30000, 9000)])
  assert_true(partial.report().cost is None)
  assert_true(
    (Some(partial.apply(t + [cue(30000, 9000)])) catch { _ => None }) is None,
  )
  let short = scene(0, 2000, 1000)
  assert_true(@moonsubsync.align_joint(short, short).report().cost is None)
  assert_true(@moonsubsync.align_joint(t, t).apply(t) == t)
}

///|
test "adjacent sections with crossing projected edges require review" {
  let t = scene(0, 5000, 1500) + scene(50000, 5000, 1500)
  let first = scene(0, 5000, 1500)
  first[4] = cue(20000, 1440)
  let r = first + scene(21440, 5000, 1500)
  let plan = @moonsubsync.align_joint(r, t)
  assert_eq(plan.report().sections.length(), 2)
  assert_true(plan.report().blockers.any(s => s.contains("overlap")))
}
