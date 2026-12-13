///|
/// Milliseconds, inclusive start and exclusive end.
#derive(Eq, ToJson)
pub(all) struct Span {
  start_ms : Int32
  end_ms : Int32
}

///|
/// Zero-based positions in the original arrays. Add shift_ms to target time.
#derive(Eq, ToJson)
pub struct Anchor {
  target : Int32
  reference : Int32
  target_count : Int32
  reference_count : Int32
  shift_ms : Int32
  reward : Int32
}

///|
/// First and last are inclusive target indices.
#derive(Eq, ToJson)
pub struct Segment {
  first : Int32
  last : Int32
  shift_ms : Int32
  support : Int32
  max_residual_ms : Int32
}

///|
#derive(Eq, ToJson)
pub struct Report {
  score : Int32
  rival_score : Int32?
  rival_anchor : Anchor?
  candidates : Int32
  pruned : Int32
  anchors : Array[Anchor]
  segments : Array[Segment]
  unmatched_target : Array[Int32]
  unmatched_reference : Array[Int32]
  blockers : Array[String]
}

///|
/// Plan internals do not share mutable arrays with report consumers.
pub struct Plan {
  priv original : Array[Span]
  priv corrected : Array[Span]
  priv evidence : Report
}

///|
#derive(Debug)
pub suberror SyncError {
  InvalidTrack(String)
  InvalidSrt(String)
  LimitExceeded(String)
  ReviewRequired(String)
}

///|
pub impl Show for SyncError with fn output(self, logger) {
  match self {
    InvalidTrack(s) | InvalidSrt(s) | LimitExceeded(s) | ReviewRequired(s) =>
      logger.write_string(s)
  }
}

///|
fn validate(track : Array[Span], label : String) -> Unit raise SyncError {
  if track.is_empty() {
    raise InvalidTrack("\{label}: empty track")
  }
  if track.length() > 10000 {
    raise LimitExceeded("\{label}: split into chapters of at most 10000 cues")
  }
  let mut end = 0
  for i, cue in track {
    if cue.start_ms < end ||
      cue.start_ms >= cue.end_ms ||
      cue.end_ms > 359999999 {
      raise InvalidTrack(
        "\{label} cue \{i + 1}: use ordered, non-overlapping, positive spans within 00:00:00,000..99:59:59,999",
      )
    }
    end = cue.end_ms
  }
}
