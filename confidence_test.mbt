///|
test "independent clocks support interior matches and stop at cuts" {
  let t = Array::makei(18, i => cue(1000 + i * 4000, 1000))
  let p = @moonsubsync.align_joint(t, t, cuts=[pin(9, 9)])
  let rows = p.report().confidence
  assert_eq(rows.length(), 18)
  for i, row in rows {
    assert_eq(row.target, i)
    assert_true(row.section == Some(i / 9))
    assert_eq(row.basis, "direct")
    assert_eq(
      row.level,
      if i % 9 >= 3 && i % 9 <= 5 {
        "supported"
      } else {
        "limited"
      },
    )
    assert_true(row.start_error_ms == Some(0) && row.end_error_ms == Some(0))
  }
  rows.clear()
  assert_eq(p.report().confidence.length(), 18)
  assert_true(p.apply(t) == t)
}

///|
test "competing reference identity and time displacement resolve after a pin" {
  let t = scene(0, 5000, 1500)
  let r = t + scene(40000, 5000, 1500)
  let plan = @moonsubsync.align_joint(r, t)
  for row in plan.report().confidence {
    assert_eq(row.level, "review")
    assert_true(row.alternate_link_changed == Some(true))
    assert_true(row.alternate_delta_ms == Some(40000))
  }
  assert_true((Some(plan.apply(t)) catch { _ => None }) is None)
  let fixed = @moonsubsync.align_joint(r, t, pins=[pin(0, 0)])
  assert_eq(fixed.report().confidence[0].level, "limited")
  assert_true(fixed.apply(t) == t)
}

///|
test "internal breaks and missing cues never get invented observations" {
  let t = scene(1000, 5000, 1500)
  let split = [cue(1000, 600), cue(1700, 800), ..t[1:]]
  let rows = @moonsubsync.align_joint(t, split).report().confidence
  assert_eq(rows[0].basis, "grouped")
  assert_eq(rows[1].level, "inferred")
  assert_true(rows[0].end_error_ms is None && rows[1].start_error_ms is None)
  assert_true(rows[0].link == rows[1].link)
  let r = [..t[:2], ..t[3:]]
  let failed = @moonsubsync.align_joint(r, t).report()
  assert_eq(failed.confidence.length(), 5)
  assert_true(failed.confidence.all(x => x.level == "unavailable"))
  let plan = @moonsubsync.align_joint(r, t, bridge=true)
  let gap = plan.report().confidence[2]
  assert_eq(gap.basis, "interpolated")
  assert_true(gap.link is None && gap.neighborhood is None)
  assert_true(gap.start_error_ms is None && gap.end_error_ms is None)
  guard gap.interpolation is Some(bounds) else { fail("missing bounds") }
  let (lo, hi) = bounds.start_range_ms
  let x = plan.apply(t)[2].start_ms
  assert_true(lo <= x && x <= hi)
}

///|
test "adaptive fit preserves residuals even when its output is exportable" {
  let t = Array::makei(24, i => cue(i * 4000, 1000))
  let r = Array::makei(24, i => quadratic_cue(i * 4000, 0, 4000000L))
  r[8] = { ..r[8], end_ms: r[8].end_ms + 60, }
  let p = @moonsubsync.align_joint(r, t, adaptive=true, max_shift_ms=2500)
  let row = p.report().confidence[8]
  assert_eq(row.level, "review")
  assert_true(row.end_error_ms == Some(r[8].end_ms - p.apply(t)[8].end_ms))
}

///|
test "4800 confidence rows survive changing curvature, triple splits and omissions" {
  let target : Array[@moonsubsync.Span] = []
  let reference : Array[@moonsubsync.Span] = []
  let truth : Array[@moonsubsync.Span] = []
  for k in 0..<200 {
    let sign = if k % 2 == 0 { 1 } else { -1 }
    let base = 5000 + k * 99000
    fn tick(x : Int32) -> Int32 {
      base +
      x +
      sign * ((x.to_int64() * x.to_int64() + 2000000L) / 4000000L).to_int()
    }
    for i in 0..<24 {
      let x = i * 4000 + (k * 17 + i * 43) % 173
      let width = 1200 + (k + i * 17) % 195
      let y = tick(x)
      let end = tick(x + width)
      target.push({ start_ms: base + x, end_ms: base + x + width, })
      truth.push({ start_ms: y, end_ms: end, })
      if i == 3 {
        reference.push({ start_ms: y, end_ms: y + 400, })
        reference.push({ start_ms: y + 500, end_ms: y + 780, })
        reference.push({ start_ms: y + 870, end_ms: end, })
      } else if i != 11 && i != 17 {
        reference.push({ start_ms: y, end_ms: end, })
      }
    }
  }
  let plan = @moonsubsync.align_joint(
    reference,
    target,
    adaptive=true,
    regroup=true,
    bridge=true,
    max_gaps=2,
    max_shift_ms=2600,
  )
  let report = plan.report()
  assert_eq(report.confidence.length(), 4800)
  assert_eq(
    report.confidence.filter(x => x.basis == "interpolated").length(),
    400,
  )
  assert_eq(report.confidence.filter(x => x.basis == "grouped").length(), 200)
  assert_eq(report.sections.length(), 200)
  assert_eq(report.interpolated.length(), 400)
  assert_eq(report.gaps.length(), 400)
  for part in report.sections {
    assert_eq(part.links[3].reference_count, 3)
    assert_true(!part.knots.is_empty())
  }
  let actual = plan.apply(target)
  let mut worst = 0
  for i, p in actual {
    let row = report.confidence[i]
    assert_eq(row.target, i)
    assert_true(row.section == Some(i / 24))
    let expected = match i % 24 {
      3 => "grouped"
      11 | 17 => "interpolated"
      _ => "direct"
    }
    assert_eq(row.basis, expected)
    worst = worst
      .max((truth[i].start_ms - p.start_ms).abs())
      .max((truth[i].end_ms - p.end_ms).abs())
  }
  assert_eq(actual.length(), 4800)
  assert_true(worst <= 5)
}
