///|
test "holdout distinguishes individual endpoints and recovers the original local clock" {
  let t = Array::makei(15, i => cue(i * 4000, 1000))
  let baseline = Array::makei(15, i => cue(600 + i * 4080, 1020))
  let clean = @moonsubsync.diagnose_clock(baseline, t)
  assert_true(clean.edges == [0, 1, 2, 12, 13, 14])
  for
    (a, b, kind) in [
      (0, 75, "consistent"),
      (0, 76, "end"),
      (-200, 0, "start"),
      (250, 250, "both"),
    ] {
    let r = baseline.copy()
    let x = r[7]
    r[7] = { start_ms: x.start_ms + a, end_ms: x.end_ms + b, }
    let report = @moonsubsync.diagnose_clock(r, t)
    assert_eq(report.checks[7].finding, kind)
    guard report.checks[7].left is Some(w) else { fail("missing side") }
    assert_eq(w.rate_ppm, 1020000)
    assert_eq(w.start_delta_ms, a)
    assert_eq(w.end_delta_ms, b)
    if a == 250 {
      guard report.checks[8].left is Some(prev) else { fail("lost consensus") }
      assert_true(prev.excluded == Some(7))
      assert_eq(prev.support, 3)
    }
  }
  assert_true(@moonsubsync.diagnose_clock(baseline, t) == clean)
}

///|
test "persistent offsets are not isolated spikes and malformed pairs are refused" {
  let t = Array::makei(18, i => cue(i * 4000, 1000))
  let r = Array::makei(18, i => {
    cue(i * 4000 + (if i >= 9 { 800 } else { 0 }), 1000)
  })
  let e = @moonsubsync.diagnose_clock(r, t)
  assert_true(e.suspects.is_empty())
  assert_eq(e.checks[9].finding, "clock_change")
  assert_true(
    (Some(@moonsubsync.diagnose_clock(r, t[:16].to_owned())) catch {
      _ => None
    })
    is None,
  )
  let short = t[:6].to_owned()
  assert_true(
    (Some(@moonsubsync.diagnose_clock(short, short)) catch { _ => None })
    is None,
  )
  assert_eq(@moonsubsync.diagnose_clock(t, t).checks.length(), 18)
}
