///|
/// Retain every line including CR suffixes and the final empty line.
pub struct Document {
  priv lines : Array[String]
  priv positions : Array[Int32]
  priv timings : Array[Span]
  priv vtt : Array[VttRow]?
}

///|
fn number(s : StringView, line : Int32) -> Int32 raise SyncError {
  let mut n = 0
  for c in s {
    if c < '0' || c > '9' {
      raise InvalidSrt("line \{line}: expected ASCII timestamp digits")
    }
    n = n * 10 + c.to_int() - 48
  }
  n
}

///|
fn timestamp(s : StringView, line : Int32) -> Int32 raise SyncError {
  if s[2:3] != ":" || s[5:6] != ":" || s[8:9] != "," {
    raise InvalidSrt("line \{line}: expected HH:MM:SS,mmm")
  }
  let h = number(s[:2], line)
  let m = number(s[3:5], line)
  let sec = number(s[6:8], line)
  let ms = number(s[9:], line)
  if m > 59 || sec > 59 {
    raise InvalidSrt("line \{line}: minutes and seconds must be 00..59")
  }
  ((h * 60 + m) * 60 + sec) * 1000 + ms
}

///|
fn pad(n : Int32, width : Int32) -> String {
  let s = n.to_string()
  "000"[:width - s.length()].to_owned() + s
}

///|
fn clock(ms : Int32) -> String {
  pad(ms / 3600000, 2) +
  ":" +
  pad(ms / 60000 % 60, 2) +
  ":" +
  pad(ms / 1000 % 60, 2) +
  "," +
  pad(ms % 1000, 3)
}

///|
/// Strict numbered SRT. Extra timing fields could carry positioning
/// information, so reject them rather than serializing a truncated line.
///
/// ```mbt check
/// test {
///   let text = "1\n00:00:00,001 --> 00:00:01,100\nHello\n"
///   let doc = @moonsubsync.parse_srt(text)
///   assert_eq(doc.render(doc.track()), text)
/// }
/// ```
pub fn parse_srt(text : String) -> Document raise SyncError {
  if text.length() > 8388608 || text.contains("\u{0}") {
    raise InvalidSrt("expected at most 8 Mi UTF-16 units and no NUL")
  }
  let lines = []
  let positions = []
  let timings = []
  let mut expect_time = false
  let mut in_body = false
  let mut payload = false
  for raw in text.split("\n") {
    let n = lines.length() + 1
    if n > 200000 {
      raise LimitExceeded("SRT exceeds 200000 lines")
    }
    lines.push(raw.to_owned())
    let a = if n == 1 && raw.has_prefix("\u{feff}") { raw[1:] } else { raw }
    let s = if a.has_suffix("\r") { a[:a.length() - 1] } else { a }
    if s.contains("\r") {
      raise InvalidSrt("line \{n}: expected LF or CRLF")
    }
    if expect_time {
      if s.length() != 29 || s[12:17] != " --> " {
        raise InvalidSrt(
          "line \{n}: require HH:MM:SS,mmm --> HH:MM:SS,mmm without settings",
        )
      }
      timings.push({
        start_ms: timestamp(s[:12], n),
        end_ms: timestamp(s[17:], n),
      })
      positions.push(n - 1)
      expect_time = false
      in_body = true
      payload = false
    } else if s.trim().is_empty() {
      if in_body && !payload {
        raise InvalidSrt("line \{n}: empty subtitle text")
      }
      in_body = false
    } else if in_body {
      if s.contains("-->") {
        raise InvalidSrt(
          "line \{n}: unexpected arrow; check for a missing blank separator",
        )
      }
      payload = true
    } else {
      for c in s {
        if c < '0' || c > '9' {
          raise InvalidSrt("line \{n}: expected a numeric SRT cue ID")
        }
      }
      expect_time = true
    }
  }
  if text.has_suffix("\r") || expect_time || (in_body && !payload) {
    raise InvalidSrt("incomplete last cue or bare carriage return")
  }
  validate(timings, "SRT")
  { lines, positions, timings, vtt: None, }
}

///|
/// Copy the input track. Array indices, not cue labels, identify positions.
pub fn Document::track(self : Document) -> Array[Span] {
  self.timings.copy()
}

///|
/// Replace only timestamps. Reject insertion, removal and duration changes.
pub fn Document::render(
  self : Document,
  corrected : Array[Span],
) -> String raise SyncError {
  self.rewrite(corrected, false)
}

///|
/// A validated affine clock may scale durations. Text and cue IDs stay intact.
pub fn Document::render_clock(
  self : Document,
  plan : ClockPlan,
) -> String raise SyncError {
  self.rewrite(plan.apply(self.timings), true)
}

///|
fn Document::rewrite(
  self : Document,
  corrected : Array[Span],
  scaled : Bool,
) -> String raise SyncError {
  if corrected.length() != self.timings.length() {
    raise InvalidTrack("render needs exactly one span per original cue")
  }
  validate(corrected, "output")
  let output = self.lines.copy()
  for i, span in corrected {
    let old = self.timings[i]
    if !scaled && span.end_ms - span.start_ms != old.end_ms - old.start_ms {
      raise InvalidTrack("cue \{i + 1}: correction must preserve duration")
    }
    let row = self.positions[i]
    let suffix = if output[row].has_suffix("\r") { "\r" } else { "" }
    output[row] = match self.vtt {
      None => clock(span.start_ms) + " --> " + clock(span.end_ms) + suffix
      Some(layouts) => {
        let layout = layouts[i]
        vtt_time(span.start_ms, layout.short_start) +
        layout.separator +
        vtt_time(span.end_ms, layout.short_end) +
        layout.tail +
        suffix
      }
    }
  }
  let text = output.join("\n")
  if text.length() > 8388608 {
    raise LimitExceeded(
      "rendered subtitle exceeds 8 Mi UTF-16 units after timestamp expansion",
    )
  }
  let roundtrip = if self.vtt is Some(_) {
    parse_webvtt(text)
  } else {
    parse_srt(text)
  }
  if roundtrip.timings != corrected || roundtrip.positions != self.positions {
    raise InvalidTrack(
      "rendered timestamps or cue positions differ from the plan",
    )
  }
  text
}
