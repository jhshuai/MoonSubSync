///|
fn cue(start : Int32, length : Int32) -> @moonsubsync.Span {
  { start_ms: start, end_ms: start + length, }
}

///|
fn sample() -> Array[@moonsubsync.Span] {
  [cue(1000, 800), cue(3400, 1400), cue(7000, 1900)]
}

///|
fn shift(
  track : Array[@moonsubsync.Span],
  d : Int32,
) -> Array[@moonsubsync.Span] {
  track.map(s => cue(s.start_ms + d, s.end_ms - s.start_ms))
}

///|
test "recover signed offsets at the exact search boundary and preserve source" {
  let r = sample()
  for d in [-1000, -1, 0, 1, 15000] {
    let input = shift(r, d)
    let plan = @moonsubsync.align_tracks(r, input, max_shift_ms=d.abs())
    assert_true(@moonsubsync.apply_alignment(plan, input) == r)
    assert_true(input == shift(r, d))
    assert_eq(plan.report().segments[0].shift_ms, -d)
    assert_true(
      plan.report() ==
      @moonsubsync.align_tracks(r, input, max_shift_ms=d.abs()).report(),
    )
  }
}

///|
test "an edit pays one cut and applies a robust translation on each side" {
  let r = sample() + shift(sample(), 30000)
  let t = shift(sample(), 2500) + shift(sample(), 47500)
  let plan = @moonsubsync.align_tracks(r, t)
  let report = plan.report()
  assert_eq(report.score, 3600)
  assert_true(report.segments.map(s => s.shift_ms) == [-2500, -17500])
  assert_true(@moonsubsync.apply_alignment(plan, t) == r)
}

///|
test "repeated passage produces an equal rival and refuses correction until narrowed" {
  let t = sample()
  let r = t + shift(t, 20000)
  let plan = @moonsubsync.align_tracks(r, t)
  let report = plan.report()
  assert_true(report.rival_score == Some(report.score))
  report.blockers.clear()
  assert_true(
    (Some(@moonsubsync.apply_alignment(plan, t)) catch { _ => None }) is None,
  )
  let fixed = @moonsubsync.align_tracks(r, t, max_shift_ms=500)
  assert_true(fixed.report().unmatched_reference == [3, 4, 5])
  assert_true(@moonsubsync.apply_alignment(fixed, t) == t)
}

///|
test "unmatched translation and insufficient anchors block export" {
  let r = sample()
  let t = r + [cue(10000, 5000)]
  let plan = @moonsubsync.align_tracks(r, t)
  assert_true(plan.report().unmatched_target == [3])
  assert_true(
    (Some(@moonsubsync.apply_alignment(plan, t)) catch { _ => None }) is None,
  )
  let few = [r[0], r[1]]
  assert_true(
    (Some(@moonsubsync.apply_alignment(@moonsubsync.align_tracks(r, few), few)) catch {
      _ => None
    })
    is None,
  )
  let none = @moonsubsync.align_tracks(r, shift(r, 90000), max_shift_ms=1).report()
  assert_eq(none.score, 0)
  assert_true(none.anchors.is_empty() && !none.blockers.is_empty())
}

///|
test "stale plans and mutation of returned values cannot affect later calls" {
  let r = sample()
  let t = shift(r, 500)
  let plan = @moonsubsync.align_tracks(r, t)
  @moonsubsync.apply_alignment(plan, t).clear()
  assert_true(@moonsubsync.apply_alignment(plan, t) == r)
  t.clear()
  assert_true(
    (Some(@moonsubsync.apply_alignment(plan, t)) catch { _ => None }) is None,
  )
}

///|
test "median tolerates small jitter but rejects cumulative drift" {
  let r = sample()
  let t = [cue(1500, 800), cue(3920, 1400), cue(7490, 1900)]
  let plan = @moonsubsync.align_tracks(r, t)
  assert_eq(plan.report().segments[0].max_residual_ms, 20)
  assert_true(@moonsubsync.apply_alignment(plan, t) == shift(t, -500))
  let drift = [cue(1000, 800), cue(3600, 1400), cue(7400, 1900)]
  let unstable = @moonsubsync.align_tracks(r, drift)
  assert_true(
    (Some(@moonsubsync.apply_alignment(unstable, drift)) catch { _ => None })
    is None,
  )
}

///|
test "input validation, resource exhaustion and recovery" {
  let r = sample()
  for
    bad in [
      [],
      [cue(-1, 5)],
      [cue(0, 0)],
      [cue(8, 5), cue(12, 10)],
      [cue(359999999, 1)],
    ] {
    assert_true(
      (Some(@moonsubsync.align_tracks(r, bad)) catch { _ => None }) is None,
    )
  }
  assert_true(
    (Some(@moonsubsync.align_tracks(r, r, max_shift_ms=-1)) catch { _ => None })
    is None,
  )
  let dense = Array::makei(250, i => cue(i, 1))
  let incompatible = Array::makei(250, i => cue(i * 1000, 1))
  assert_true(
    (Some(@moonsubsync.align_tracks(incompatible, dense)) catch { _ => None })
    is None,
  )
  let plan = @moonsubsync.align_tracks(dense, dense, max_shift_ms=0)
  assert_true(@moonsubsync.apply_alignment(plan, dense) == dense)
}
