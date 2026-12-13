///|
fn clock_track(
  step : Int32,
  duration : Int32,
  offset : Int32,
) -> Array[@moonsubsync.Span] {
  Array::makei(7, i => cue(offset + i * step, duration))
}

///|
test "clock fit rescales durations exactly in both directions and at the limits" {
  let t = clock_track(10000, 1000, 0)
  for step in [9400, 9600, 10100, 10400, 10600] {
    let r = clock_track(step, step / 10, 120)
    let plan = @moonsubsync.fit_clock(r, t)
    let report = plan.report()
    assert_eq(report.rate_ppm, step * 100)
    assert_eq(report.max_error_ms, 0)
    assert_true(plan.apply(t) == r)
    let exact = @moonsubsync.fit_clock(r, t, max_shift_ms=report.max_shift_ms)
    assert_true(exact.apply(t) == r)
    let limited = @moonsubsync.fit_clock(
      r,
      t,
      max_shift_ms=report.max_shift_ms - 1,
    )
    assert_true(!limited.report().blockers.is_empty())
  }
}

///|
test "clock mode is explicit and refuses weak, inconsistent or shifted-only evidence" {
  let t = clock_track(10000, 1000, 0)
  let outlier = clock_track(9600, 960, 2000)
  outlier[3] = cue(outlier[3].start_ms, 1250)
  for
    r in [
      outlier,
      shift(t, 1000),
      clock_track(9300, 930, 0),
      clock_track(10601, 1060, 0),
    ] {
    let plan = @moonsubsync.fit_clock(r, t)
    let detached = plan.report()
    assert_true(!detached.blockers.is_empty())
    detached.blockers.clear()
    assert_true((Some(plan.apply(t)) catch { _ => None }) is None)
  }
  assert_true(
    (Some(@moonsubsync.fit_clock(t, sample())) catch { _ => None }) is None,
  )
  let short = @moonsubsync.fit_clock(
    clock_track(3840, 960, 0),
    clock_track(4000, 1000, 0),
  )
  assert_true(!short.report().blockers.is_empty())
  let few = [cue(0, 1000), cue(50000, 1000)]
  let weak = @moonsubsync.fit_clock([cue(0, 960), cue(48000, 960)], few)
  assert_true(!weak.report().blockers.is_empty())
}

///|
test "an end timestamp alone can disprove the clock and stale input cannot be reused" {
  let t = clock_track(10000, 1000, 0)
  let r = clock_track(9600, 960, 0)
  let plan = @moonsubsync.fit_clock(r, t)
  let changed = t.copy()
  changed[3] = cue(30000, 1550)
  assert_true((Some(plan.apply(changed)) catch { _ => None }) is None)
  assert_true(@moonsubsync.fit_clock(r, changed).report().feasible_ppm is None)
  assert_true(plan.apply(t) == r)
}

///|
test "late-film timestamps keep integer precision, including negative intercepts" {
  let t = clock_track(10000, 1000, 350000000)
  let r = clock_track(10400, 1040, 349999900)
  let plan = @moonsubsync.fit_clock(r, t)
  assert_eq(plan.report().offset_ticks, -14000100000000L)
  assert_true(plan.apply(t) == r)
}

///|
test "best fit must not project the first cue to a negative start" {
  let r = clock_track(9600, 960, 0)
  r[0] = cue(0, 900)
  for i = 1; i < 7; i = i + 1 {
    r[i] = cue(i * 9600 - 60, 960)
  }
  let plan = @moonsubsync.fit_clock(r, clock_track(10000, 1000, 0))
  assert_true(plan.report().blockers.any(s => s.contains("bounds")))
}

///|
test "rescaling SRT needs a matching reviewed plan and preserves layout" {
  let rows = []
  for i in 0..<6 {
    rows.push(
      "\{i+1}\r\n00:00:\{i}0,000 --> 00:00:\{i}1,000\r\n字幕 \{i}\r\n",
    )
  }
  let text = "\u{feff}" + rows.join("\r\n")
  let doc = @moonsubsync.parse_srt(text)
  let r = Array::makei(6, i => cue(i * 9600, 960))
  let clock = @moonsubsync.fit_clock(r, doc.track())
  assert_true((Some(doc.render(r)) catch { _ => None }) is None)
  let rendered = doc.render_clock(clock)
  assert_true(
    rendered.has_prefix(
      "\u{feff}1\r\n00:00:00,000 --> 00:00:00,960\r\n字幕 0\r\n",
    ),
  )
  let changed = @moonsubsync.parse_srt(rendered)
  assert_true(changed.track() == r)
  assert_true((Some(changed.render_clock(clock)) catch { _ => None }) is None)
  assert_eq(doc.render(doc.track()), text)
}
