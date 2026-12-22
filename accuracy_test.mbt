///|
test "nearest rank and contiguous violations include final run and first tied peak" {
  let t = Array::makei(20, i => cue(i * 4000 + 500, 1000))
  let x = t.copy()
  x[2] = cue(8425, 1000)
  x[3] = cue(12424, 1000)
  x[4] = cue(16400, 1000)
  x[5] = cue(20600, 1000)
  x[19] = cue(76500, 1350)
  let a = @moonsubsync.measure_accuracy(t, x)
  assert_eq(a.median_ms, 0)
  assert_eq(a.p95_ms, 100)
  assert_eq(a.maximum_ms, 350)
  assert_eq(a.outside, 4)
  assert_eq(a.runs.length(), 2)
  assert_eq(a.runs[0].first, 3)
  assert_eq(a.runs[0].last, 5)
  assert_eq(a.runs[0].worst, 4)
  assert_eq(a.runs[0].start_delta_ms, -100)
  assert_eq(a.runs[1].end_delta_ms, 350)
  assert_true(
    @moonsubsync.measure_accuracy(t, x, tolerance_ms=350).runs.is_empty(),
  )
}

///|
test "large totals retain precision and malformed pairs fail before scoring" {
  let t = Array::makei(10, i => cue(i * 2000, 1000))
  let r = Array::makei(10, i => cue(300000000 + i * 2000, 1000))
  assert_true(
    (Some(@moonsubsync.measure_accuracy(t, [r[0]])) catch { _ => None }) is None,
  )
  assert_true(
    (Some(@moonsubsync.measure_accuracy(t, r, tolerance_ms=-1)) catch {
      _ => None
    })
    is None,
  )
  assert_eq(@moonsubsync.measure_accuracy(t, r).total_absolute_ms, 6000000000L)
}
