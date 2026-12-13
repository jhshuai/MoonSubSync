///|
fn quadratic_time(x : Int32, divisor : Int64) -> Int32 {
  x + ((x.to_int64() * x.to_int64() + divisor / 2L) / divisor).to_int()
}

///|
fn quadratic_cue(
  start : Int32,
  base : Int32,
  divisor : Int64,
) -> @moonsubsync.Span {
  let a = quadratic_time(start, divisor)
  cue(base + a, quadratic_time(start + 1000, divisor) - a)
}

///|
fn largest_difference(
  a : Array[@moonsubsync.Span],
  b : Array[@moonsubsync.Span],
) -> Int32 {
  let mut worst = 0
  for i, x in a {
    worst = worst
      .max((x.start_ms - b[i].start_ms).abs())
      .max((x.end_ms - b[i].end_ms).abs())
  }
  worst
}

///|
test "ten thousand continuously accelerating cues avoid spurious edits" {
  let t = Array::makei(10000, i => cue(i * 4000, 1000))
  let r = Array::makei(10000, i => quadratic_cue(i * 4000, 0, 8000000000L))
  let plan = @moonsubsync.align_joint(r, t, curve=true)
  let e = plan.report()
  assert_eq(e.sections.length(), 1)
  assert_eq(e.sections[0].knots.length(), 2501)
  assert_eq(e.alternate_sections.length(), 2)
  assert_true(largest_difference(plan.apply(t), r) <= 5)
  e.sections[0].knots.clear()
  assert_eq(plan.report().sections[0].knots.length(), 2501)
}

///|
test "sparse search handles repeated cuts with split reference groups and curved drift" {
  let t = Array::makei(1200, i => cue(i * 4000, 1000))
  let r = []
  let expected = []
  for i in 0..<1200 {
    let base = i / 20 * 80000 + i / 20 % 2 * 800
    let x = quadratic_cue(i % 20 * 4000, base, 3200000L)
    expected.push(x)
    if i % 20 == 0 {
      r.push(cue(base, 450))
      r.push(cue(base + 550, 450))
    } else {
      r.push(x)
    }
  }
  let plan = @moonsubsync.align_joint(r, t, curve=true, max_shift_ms=3000)
  let report = plan.report()
  assert_eq(report.sections.length(), 60)
  for part in report.sections {
    assert_true(!part.knots.is_empty())
    assert_eq(part.links[0].reference_count, 2)
  }
  assert_true(largest_difference(plan.apply(t), expected) <= 10)
}

///|
test "a curved bridge encloses the omitted reference and preserves target splits" {
  let t = []
  for i in 0..<20 {
    if i == 9 {
      t.push(cue(36000, 400))
      t.push(cue(36500, 500))
    } else {
      t.push(cue(i * 4000, 1000))
    }
  }
  let full = Array::makei(20, i => quadratic_cue(i * 4000, 0, 3200000L))
  let r = [..full[:6], ..full[7:]]
  let plan = @moonsubsync.align_joint(
    r,
    t,
    curve=true,
    bridge=true,
    max_shift_ms=3000,
  )
  let e = plan.report()
  assert_eq(e.sections.length(), 1)
  assert_true(!e.sections[0].knots.is_empty())
  assert_eq(e.interpolated.length(), 1)
  let gap = e.interpolated[0]
  assert_eq(gap.target, 6)
  let output = plan.apply(t)
  assert_eq(output.length(), 21)
  for point in [output[6], full[6]] {
    assert_true(
      gap.start_range_ms.0 <= point.start_ms &&
      gap.start_range_ms.1 >= point.start_ms,
    )
    assert_true(
      gap.end_range_ms.0 <= point.end_ms && gap.end_range_ms.1 >= point.end_ms,
    )
  }
  assert_true(
    (output[10].start_ms - quadratic_time(36500, 3200000L)).abs() <= 10,
  )
}

///|
test "duplicate nonlinear passages need pins and affine input remains affine" {
  let t = Array::makei(16, i => cue(i * 4000, 1000))
  let r = Array::makei(16, i => quadratic_cue(i * 4000, 0, 3200000L))
  let other = Array::makei(16, i => quadratic_cue(i * 4000, 90000, 3200000L))
  let ambiguous = @moonsubsync.align_joint(r + other, t, curve=true)
  assert_true((Some(ambiguous.apply(t)) catch { _ => None }) is None)
  let fixed = @moonsubsync.align_joint(r + other, t, curve=true, pins=[
    { target: 0, reference: 0, },
  ])
  assert_true(largest_difference(fixed.apply(t), r) <= 10)
  assert_true(
    @moonsubsync.align_joint(t, t, curve=true).report() ==
    @moonsubsync.align_joint(t, t).report(),
  )
}
