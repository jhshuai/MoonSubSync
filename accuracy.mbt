///|
#derive(Eq, ToJson)
pub struct ErrorRun {
  first : Int32
  last : Int32
  worst : Int32
  start_delta_ms : Int32
  end_delta_ms : Int32
}

///|
#derive(Eq, ToJson)
pub struct Accuracy {
  cues : Int32
  tolerance_ms : Int32
  outside : Int32
  median_ms : Int32
  p95_ms : Int32
  maximum_ms : Int32
  total_absolute_ms : Int64
  runs : Array[ErrorRun]
}

///|
/// Measure a rendered track against an independently verified timing track.
/// Deltas at each run's worst cue are actual minus expected.
///
/// ```mbt check
/// test {
///   let x : Array[@moonsubsync.Span] = [{ start_ms: 0, end_ms: 1000, }]
///   assert_eq(@moonsubsync.measure_accuracy(x, x, tolerance_ms=0).outside, 0)
/// }
/// ```
pub fn measure_accuracy(
  expected : Array[Span],
  actual : Array[Span],
  tolerance_ms~ : Int32 = 75,
) -> Accuracy raise SyncError {
  validate(expected, "expected")
  validate(actual, "actual")
  let cues = expected.length()
  if cues != actual.length() || tolerance_ms < 0 {
    raise InvalidTrack(
      "accuracy requires equal cue counts in corresponding order and nonnegative tolerance_ms",
    )
  }
  let peaks = []
  let runs : Array[ErrorRun] = []
  let mut total_absolute_ms = 0L
  let mut outside = 0
  for i, x in actual {
    let a = x.start_ms - expected[i].start_ms
    let b = x.end_ms - expected[i].end_ms
    let peak = a.abs().max(b.abs())
    total_absolute_ms += a.abs().to_int64() + b.abs().to_int64()
    peaks.push(peak)
    if peak <= tolerance_ms {
      continue
    }
    outside += 1
    let row = ErrorRun::{
      first: i,
      last: i,
      worst: i,
      start_delta_ms: a,
      end_delta_ms: b,
    }
    let j = runs.length() - 1
    if j >= 0 && runs[j].last == i - 1 {
      let old = runs[j]
      runs[j] = if peak > peaks[old.worst] {
        { ..row, first: old.first, }
      } else {
        { ..old, last: i, }
      }
    } else {
      runs.push(row)
    }
  }
  peaks.sort()
  {
    cues,
    tolerance_ms,
    outside,
    median_ms: peaks[(cues - 1) / 2],
    p95_ms: peaks[(95 * cues - 1) / 100],
    maximum_ms: peaks[cues - 1],
    total_absolute_ms,
    runs,
  }
}
