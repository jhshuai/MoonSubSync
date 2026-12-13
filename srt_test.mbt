///|
test "exact text round-trip for mixed endings, blank lines, duplicate IDs and markup" {
  let input = "\u{feff}007\r\n00:00:00,000 --> 00:00:00,120\r\n<i>字幕🎬</i>\nLine 2\r\n\r\n\n007\n99:59:59,998 --> 99:59:59,999\nLast"
  let doc = @moonsubsync.parse_srt(input)
  assert_eq(doc.render(doc.track()), input)
  let copy = doc.track()
  copy[0] = cue(123, 120)
  let output = doc.render(copy)
  assert_true(
    output.contains(
      "00:00:00,123 --> 00:00:00,243\r\n<i>字幕🎬</i>\nLine 2",
    ),
  )
  assert_true(@moonsubsync.parse_srt(output).track() == copy)
  assert_eq(doc.render(doc.track()), input)
}

///|
test "malformed timing and unsupported data yield errors without poisoning the next parse" {
  let ok = "1\n00:00:00,000 --> 00:00:01,200\nText\n"
  for
    bad in [
      "",
      "23",
      "WEBVTT\n",
      ok + "\n2\n",
      "1\n00:00:00,000 --> 00:00:01,000 X1:35\nText",
      "1\n00:00:00,000 --> 00:00:01,000\n\n",
      "1\n00:6x:00,000 --> 00:00:01,000\nText",
      "1\n00:60:00,000 --> 00:00:01,000\nText",
      "1\n00:00:00,000 --> 00:00:01.000\nText",
      "1\n00:00:00,000 --> 00:00:00,000\nText",
      ok + "2\n00:00:02,000 --> 00:00:03,000\nLost separator",
      ok + "\u{0}",
      ok + "\r",
      ok + "\n" + ok,
    ] {
    assert_true((Some(@moonsubsync.parse_srt(bad)) catch { _ => None }) is None)
    let doc = @moonsubsync.parse_srt(ok)
    assert_eq(doc.render(doc.track()), ok)
  }
  let caption = @moonsubsync.parse_srt(ok + "2\n")
  assert_eq(caption.render(caption.track()), ok + "2\n")
}

///|
test "reject partial render, changed duration and impossible output ranges" {
  let doc = @moonsubsync.parse_srt("1\n00:00:01,000 --> 00:00:02,000\ntext\n")
  for bad in [[], [cue(100, 999)], [cue(-1, 1000)], [cue(359999500, 1000)]] {
    assert_true((Some(doc.render(bad)) catch { _ => None }) is None)
  }
}

///|
test "join at 800 ms, block overlaps induced by adjacent segments" {
  let r = [
    cue(0, 800),
    cue(2000, 1200),
    cue(5000, 1800),
    cue(6800, 2400),
    cue(10000, 3000),
    cue(14000, 3600),
  ]
  let t = [
    cue(0, 800),
    cue(2000, 1200),
    cue(5000, 1810),
    cue(7600, 2400),
    cue(10800, 3000),
    cue(14800, 3600),
  ]
  let plan = @moonsubsync.align_tracks(r, t)
  assert_eq(plan.report().segments.length(), 2)
  assert_true(plan.report().blockers.any(msg => msg.contains("overlap")))
  assert_true(
    (Some(@moonsubsync.apply_alignment(plan, t)) catch { _ => None }) is None,
  )
}

///|
test "large signed offsets and the inclusive duration tolerance" {
  let r = [cue(0, 500), cue(1500, 1200), cue(3100, 1900)]
  let t = shift(r, 359994999)
  for (a, b) in [(r, t), (t, r)] {
    let plan = @moonsubsync.align_tracks(a, b, max_shift_ms=359999999)
    assert_true(@moonsubsync.apply_alignment(plan, b) == a)
  }
  for delta in [250, 251] {
    let one = @moonsubsync.align_tracks([cue(0, 500)], [cue(0, 500 + delta)]).report()
    assert_eq(one.candidates, if delta == 250 { 1 } else { 0 })
  }
}
