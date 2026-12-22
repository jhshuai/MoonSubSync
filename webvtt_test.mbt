///|
test "mixed endings, IDs, settings and preamble survive exact WebVTT editing" {
  let source = "\u{feff}WEBVTT Film\r\n\r\nSTYLE\n::cue { color: lime }\n\nREGION\r\nid:top\r\n\r\nNOTE editor\nkeep\tthis\n\nline α\r\n00:01.200\t -->  00:00:02.250 region:top align:start  \r\n<v Pat>多行\n<b>text</b>\n\nNOTE next\n\n00:05.000 --> 00:07.000\nEnd"
  let doc = @moonsubsync.parse_webvtt(source)
  assert_eq(doc.render(doc.track()), source)
  assert_true(doc.track() == [cue(1200, 1050), cue(5000, 2000)])
  let next = shift(doc.track(), 250)
  let expected = source
    .replace(old="00:01.200", new="00:01.450")
    .replace(old="00:00:02.250", new="00:00:02.500")
    .replace(old="00:05.000 --> 00:07.000", new="00:05.250 --> 00:07.250")
  assert_eq(doc.render(next), expected)
  assert_true(@moonsubsync.parse_webvtt(expected).track() == next)
  assert_eq(doc.render(doc.track()), source)
}

///|
test "short WebVTT times grow independently across an hour and stay in range" {
  let source = "WEBVTT\n\n59:57.000 --> 59:59.000 position:30%\nA\n"
  let doc = @moonsubsync.parse_webvtt(source)
  let moved = doc.render([cue(3599000, 2000)])
  assert_eq(moved, "WEBVTT\n\n59:59.000 --> 01:00:01.000 position:30%\nA\n")
  let last = [cue(359997999, 2000)]
  assert_true(@moonsubsync.parse_webvtt(doc.render(last)).track() == last)
  let long = "WEBVTT\n\n00:00:01.000 --> 00:00:02.000\nx"
  let clean = @moonsubsync.parse_webvtt(long)
  for k in 0..<100 {
    let spans = [cue(k * 3600000 + 1234, 1000)]
    let rendered = clean.render(spans)
    let again = @moonsubsync.parse_webvtt(rendered)
    assert_true(again.track() == spans)
    assert_eq(again.render(spans), rendered)
  }
}

///|
test "unsafe secondary clocks, incomplete cues and malformed fields cannot disappear" {
  let ok = "00:01.000 --> 00:02.000\ntext"
  for
    body in [
      "",
      "NOTE only",
      "STYLE\n" + ok,
      "id\n" + ok + "\n" + ok,
      ok + "\n\nREGION\nid:x",
      ok + "\n<00:01.200>word",
      "00:01.000-->00:02.000\nx",
      "01:00.000 --> 01:01.000 -->\nx",
      "00:60.000 --> 01:02.000\nx",
      "00:01.00z --> 00:02.000\nx",
      "00:01.000 --> 00:02.000",
      "00:01.000 --> 00:02.000\nx\n\n" + ok,
      "00:01,000 --> 00:02.000\nx",
    ] {
    assert_true(
      (Some(@moonsubsync.parse_webvtt("WEBVTT\n\n" + body)) catch { _ => None })
      is None,
    )
  }
  for
    bad in [
      "",
      "WEBVTT" + ok,
      "WEBVTT\nX-TIMESTAMP-MAP=LOCAL:00:00:00.000,MPEGTS:0\n\n" + ok,
      "WEBVTT\n\n" + ok + "\r",
      "WEBVTT\n\n" + ok + "\u{0}",
    ] {
    assert_true(
      (Some(@moonsubsync.parse_webvtt(bad)) catch { _ => None }) is None,
    )
  }
  let doc = @moonsubsync.parse_webvtt("WEBVTT\n\n" + ok)
  assert_eq(doc.render(doc.track()), "WEBVTT\n\n" + ok)
}

///|
test "timestamp map text stays opaque outside a header or directive" {
  let body = "X-TIMESTAMP-MAP\n00:01.000 --> 00:02.000\nX-TIMESTAMP-MAP=LOCAL:00:00:00.000,MPEGTS:0\n"
  let prefix = "WEBVTT X-TIMESTAMP-MAP\n\nNOTE X-TIMESTAMP-MAP\nX-TIMESTAMP-MAP=example\n\n"
  let text = prefix + body
  let doc = @moonsubsync.parse_webvtt(text)
  assert_eq(doc.render(doc.track()), text)
  for
    header in [
      "WEBVTT\nX-TIMESTAMP-MAP=LOCAL:00:00:00.000,MPEGTS:0\n\n", "WEBVTT\n\nX-TIMESTAMP-MAP=example\n\n",
    ] {
    assert_true(
      (Some(@moonsubsync.parse_webvtt(header + body)) catch { _ => None })
      is None,
    )
  }
  let moved = doc.render([cue(2000, 1000)])
  assert_eq(
    moved,
    text.replace(old="00:01.000 --> 00:02.000", new="00:02.000 --> 00:03.000"),
  )
  assert_true(@moonsubsync.parse_webvtt(moved).track() == [cue(2000, 1000)])
}
