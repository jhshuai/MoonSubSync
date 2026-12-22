///|
/// Reconstruct selected reference endpoints from a trusted same-order track.
/// Indices are zero based. Only isolated, independently confirmed errors qualify.
///
/// ```mbt check
/// test {
///   let t : Array[@moonsubsync.Span] = Array::makei(9, i => {
///     start_ms: i * 4000,
///     end_ms: i * 4000 + 1000,
///   })
///   let r = t.copy()
///   r[4] = { ..r[4], end_ms: 17200, }
///   assert_true(@moonsubsync.repair_reference(r, t, [4]) == t)
/// }
/// ```
pub fn repair_reference(
  reference : Array[Span],
  trusted : Array[Span],
  selected : Array[Int32],
  max_change_ms~ : Int32 = 1000,
) -> Array[Span] raise SyncError {
  let before = diagnose_clock(reference, trusted)
  guard !selected.is_empty() && max_change_ms > 0 else {
    raise InvalidTrack("select suspect indices and a positive repair limit")
  }
  let chosen = Array::make(reference.length(), false)
  for i in selected {
    guard i >= 0 && i < reference.length() && !chosen[i] else {
      raise InvalidTrack("duplicate or out-of-range repair index \{i}")
    }
    chosen[i] = true
  }
  let result = reference.copy()
  for i in selected {
    let c = before.checks[i]
    guard c.left is Some(a) &&
      c.right is Some(b) &&
      (c.finding == "start" || c.finding == "end" || c.finding == "both") else {
      raise ReviewRequired(
        "cue \{i+1}: both clocks must confirm an endpoint error",
      )
    }
    for j in (i - 4).max(0)..<(i + 5).min(reference.length()) {
      if j != i && chosen[j] {
        raise ReviewRequired(
          "cue \{i+1}: selected repairs share clock evidence; review separately",
        )
      }
    }
    fn restore(x : Int32, l : Int32, r : Int32) -> Int32 raise SyncError {
      // Weight each prediction by its retained sample count.
      let delta = ((
        l.to_int64() * a.support.to_int64() +
        r.to_int64() * b.support.to_int64()
      ) /
      (a.support + b.support).to_int64()).to_int()
      if delta.abs() > max_change_ms {
        raise ReviewRequired(
          "cue \{i+1}: proposed correction exceeds max_change_ms",
        )
      }
      x - delta
    }
    let old = reference[i]
    result[i] = {
      start_ms: if c.finding == "end" {
        old.start_ms
      } else {
        restore(old.start_ms, a.start_delta_ms, b.start_delta_ms)
      },
      end_ms: if c.finding == "start" {
        old.end_ms
      } else {
        restore(old.end_ms, a.end_delta_ms, b.end_delta_ms)
      },
    }
  }
  let after = diagnose_clock(result, trusted)
  for i, c in after.checks {
    if (chosen[i] || before.checks[i].finding == "consistent") &&
      c.finding != "consistent" {
      raise ReviewRequired("cue \{i+1}: repair failed neighborhood recheck")
    }
  }
  result
}

///|
/// Return the full subtitle and proposed timing track for review before export.
/// The original document remains unchanged.
///
/// ```mbt check
/// test {
///   let d = @moonsubsync.parse_srt("1\n00:00:01,000 --> 00:00:02,000\nHello\n")
///   assert_true(
///     (Some(d.render_repair(d.track(), [0])) catch { _ => None }) is None,
///   )
/// }
/// ```
pub fn Document::render_repair(
  self : Document,
  trusted : Array[Span],
  selected : Array[Int32],
  max_change_ms~ : Int32 = 1000,
) -> (String, Array[Span]) raise SyncError {
  let proposed = repair_reference(
    self.track(),
    trusted,
    selected,
    max_change_ms~,
  )
  (self.rewrite(proposed, true), proposed)
}
