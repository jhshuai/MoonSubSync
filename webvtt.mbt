///|
/// Preserve everything outside the two timing tokens on the source row.
priv struct VttRow {
  short_start : Bool
  short_end : Bool
  separator : String
  tail : String
}

///|
fn vtt_time(ms : Int32, short : Bool) -> String {
  let start = if short && ms < 3600000 { 3 } else { 0 }
  let s = clock(ms)
  s[start:8].to_owned() + "." + s[9:].to_owned()
}

///|
fn vtt_ms(s : StringView, n : Int32) -> Int32 raise SyncError {
  let short = s.length() == 9
  if !short && s.length() != 12 {
    raise InvalidTrack("WebVTT line \{n}: expected [HH:]MM:SS.mmm")
  }
  let mut value = 0
  let mut pair = 0
  for i in 0..<s.length() {
    let pos = if short { i + 3 } else { i }
    let c = s[i].to_int()
    if pos == 2 || pos == 5 || pos == 8 {
      if c != (if pos == 8 { 46 } else { 58 }) || (pos != 2 && pair >= 60) {
        raise InvalidTrack(
          "WebVTT line \{n}: check separators and 00..59 minute/second fields",
        )
      }
      value = value * 60 + pair
      pair = 0
    } else {
      if c < 48 || c > 57 {
        raise InvalidTrack("WebVTT line \{n}: expected ASCII timestamp digits")
      }
      pair = pair * 10 + c - 48
    }
  }
  value * 1000 + pair
}

///|
fn vtt_row(s : StringView, n : Int32) -> (Span, VttRow) raise SyncError {
  fn space(i : Int32) -> Bool {
    i < s.length() && (s[i].to_int() == 32 || s[i].to_int() == 9)
  }
  let mut first = 0
  while first < s.length() && !space(first) {
    first += 1
  }
  let mut j = first
  while space(j) {
    j += 1
  }
  if first == j || j + 3 >= s.length() || s[j:j + 3] != "-->" || !space(j + 3) {
    raise InvalidTrack("WebVTT line \{n}: require whitespace around -->")
  }
  j += 3
  while space(j) {
    j += 1
  }
  let mut end = j
  while end < s.length() && !space(end) {
    end += 1
  }
  if s[end:].contains("-->") {
    raise InvalidTrack("WebVTT line \{n}: unexpected second timing arrow")
  }
  let start_ms = vtt_ms(s[:first], n)
  let end_ms = vtt_ms(s[j:end], n)
  (
    { start_ms, end_ms, },
    {
      short_start: first == 9,
      short_end: end - j == 9,
      separator: s[first:j].to_owned(),
      tail: s[end:].to_owned(),
    },
  )
}

///|
/// Parse non-overlapping WebVTT subtitles and preserve cue settings, text
/// and metadata blocks. Embedded time maps and inline clocks are unsafe.
///
/// ```mbt check
/// test {
///   let source = "WEBVTT\n\n00:01.000 --> 00:02.000 align:start\nHello\n"
///   let doc = @moonsubsync.parse_webvtt(source)
///   assert_eq(doc.render(doc.track()), source)
/// }
/// ```
pub fn parse_webvtt(text : String) -> Document raise SyncError {
  if text.length() > 8388608 || text.contains("\u{0}") || text.has_suffix("\r") {
    raise InvalidTrack(
      "WebVTT: use at most 8 Mi UTF-16 units, LF or CRLF and no NUL",
    )
  }
  let lines = []
  for row in text.split("\n") {
    if lines.length() >= 200000 {
      raise LimitExceeded("WebVTT exceeds 200000 lines")
    }
    let clean = if row.has_suffix("\r") { row[:row.length() - 1] } else { row }
    if clean.contains("\r") {
      raise InvalidTrack(
        "WebVTT line \{lines.length()+1}: bare CR is unsupported",
      )
    }
    lines.push(row.to_owned())
  }
  fn line(i : Int32) -> StringView {
    let row = lines[i]
    if row.has_suffix("\r") {
      row[:row.length() - 1]
    } else {
      row[:]
    }
  }
  let header = line(0)
  let h = if header.has_prefix("\u{feff}") { header[1:] } else { header }
  if lines.length() > 1 &&
    line(1).trim(chars=" \t").has_prefix("X-TIMESTAMP-MAP") {
    raise InvalidTrack("WebVTT line 2: external timestamp maps are unsupported")
  }
  if !(h == "WEBVTT" || h.has_prefix("WEBVTT ") || h.has_prefix("WEBVTT\t")) ||
    h.contains("-->") ||
    lines.length() < 2 ||
    !line(1).is_empty() {
    raise InvalidTrack(
      "WebVTT: expected WEBVTT header followed by an empty line",
    )
  }
  let timings = []
  let positions = []
  let layouts = []
  let mut i = 2
  while i < lines.length() {
    if line(i).is_empty() {
      i += 1
      continue
    }
    let start = i
    while i < lines.length() && !line(i).is_empty() {
      i += 1
    }
    let first = line(start)
    // A cue identifier can mention a metadata key. Only a map directive
    // at a block boundary without a following cue timing is unsafe.
    if first.trim(chars=" \t").has_prefix("X-TIMESTAMP-MAP=") &&
      (start + 1 >= i || !line(start + 1).contains("-->")) {
      raise InvalidTrack(
        "WebVTT line \{start+1}: external timestamp map outside the header",
      )
    }
    let note = first == "NOTE" ||
      first.has_prefix("NOTE ") ||
      first.has_prefix("NOTE\t")
    let metadata = first.trim(chars=" \t") == "STYLE" ||
      first.trim(chars=" \t") == "REGION"
    if note || metadata {
      if metadata && (!timings.is_empty() || start + 1 == i) {
        raise InvalidTrack(
          "WebVTT line \{start+1}: put nonempty STYLE or REGION blocks before the first cue",
        )
      }
      for k = start; k < i; k = k + 1 {
        if line(k).contains("-->") {
          raise InvalidTrack(
            "WebVTT line \{k+1}: arrow in metadata; check blank separators",
          )
        }
      }
      continue
    }
    let at = if first.contains("-->") { start } else { start + 1 }
    if at >= i || at + 1 == i {
      raise InvalidTrack(
        "WebVTT line \{start+1}: missing cue timing or payload",
      )
    }
    let (span, layout) = vtt_row(line(at), at + 1)
    for k = at + 1; k < i; k = k + 1 {
      let row = line(k)
      if row.contains("-->") {
        raise InvalidTrack(
          "WebVTT line \{k+1}: separate cues with a blank line",
        )
      }
      let mut tag = false
      for c in row {
        if tag && c >= '0' && c <= '9' {
          raise InvalidTrack(
            "WebVTT line \{k+1}: inline timestamps need separate synchronization",
          )
        }
        tag = c == '<'
      }
    }
    timings.push(span)
    layouts.push(layout)
    positions.push(at)
  }
  validate(timings, "WebVTT")
  { lines, positions, timings, vtt: Some(layouts), }
}
