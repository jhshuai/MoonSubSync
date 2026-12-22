///|
/// Signed discrepancies are observed reference times minus predicted
/// reference times. A positive value means later than the local clock.
#derive(Eq, ToJson)
pub struct ClockWitness {
  rate_ppm : Int32
  support : Int32
  excluded : Int32?
  max_error_ms : Int32
  start_delta_ms : Int32
  end_delta_ms : Int32
}

///|
#derive(Eq, ToJson)
pub struct TimingCheck {
  cue : Int32
  finding : String
  left : ClockWitness?
  right : ClockWitness?
}

///|
#derive(Eq, ToJson)
pub struct TimingDiagnosis {
  checks : Array[TimingCheck]
  suspects : Array[Int32]
  changes : Array[Int32]
  unresolved : Array[Int32]
  edges : Array[Int32]
}

///|
/// Try all observations first, then each possible single omission.
/// Retain the largest consensus, breaking ties by maximum training error.
fn side_clock(
  r : Array[Span],
  t : Array[Span],
  at : Int32,
  lo : Int32,
  hi : Int32,
) -> ClockWitness? {
  if hi - lo < 3 {
    return None
  }
  let mut best : ClockWitness? = None
  for omit = lo - 1; omit < hi; omit = omit + 1 {
    if omit >= lo && hi - lo == 3 {
      break
    }
    let model = RollingClock::new()
    for j = lo; j < hi; j = j + 1 {
      if j != omit {
        model.observe(t[j], r[j])
      }
    }
    guard model.fit().1 is Some(fit) else { continue }
    if best is Some(old) && old.max_error_ms <= fit.error_ms {
      continue
    }
    fn residual(x : Int32, y : Int32) -> Int32 {
      y - rounded_ms(x.to_int64() * fit.rate.to_int64() + fit.offset)
    }
    best = Some({
      rate_ppm: fit.rate,
      support: hi - lo - (if omit < lo { 0 } else { 1 }),
      excluded: if omit < lo {
        None
      } else {
        Some(omit)
      },
      max_error_ms: fit.error_ms,
      start_delta_ms: residual(t[at].start_ms, r[at].start_ms),
      end_delta_ms: residual(t[at].end_ms, r[at].end_ms),
    })
    if omit < lo {
      break
    }
  }
  best
}

///|
fn supported_by(w : ClockWitness) -> Bool {
  w.start_delta_ms.abs() <= 75 && w.end_delta_ms.abs() <= 75
}

///|
fn paired_check(r : Array[Span], t : Array[Span], i : Int32) -> TimingCheck {
  let left = side_clock(r, t, i, (i - 4).max(0), i)
  let right = side_clock(r, t, i, i + 1, (i + 5).min(t.length()))
  let finding = if i < 3 || i + 3 >= t.length() {
    "edge"
  } else if left is Some(a) && right is Some(b) {
    let close = (a.start_delta_ms - b.start_delta_ms).abs() <= 75 &&
      (a.end_delta_ms - b.end_delta_ms).abs() <= 75
    fn suspect(x : Int32, y : Int32) -> Bool {
      (x > 75 && y > 75) || (x < -75 && y < -75)
    }
    if supported_by(a) && supported_by(b) {
      "consistent"
    } else if !close && (supported_by(a) || supported_by(b)) {
      "clock_change"
    } else if close {
      let start = suspect(a.start_delta_ms, b.start_delta_ms)
      let end = suspect(a.end_delta_ms, b.end_delta_ms)
      if start && end {
        "both"
      } else if start {
        "start"
      } else if end {
        "end"
      } else {
        "uncertain"
      }
    } else {
      "uncertain"
    }
  } else {
    "uncertain"
  }
  { cue: i, finding, left, right, }
}

///|
/// Diagnose two tracks known to have identical cue order. Never deletes
/// a suspect or modifies timestamps. Both sides exclude the tested cue.
///
/// ```mbt check
/// test {
///   let t : Array[@moonsubsync.Span] = Array::makei(9, i => {
///     start_ms: i * 4000,
///     end_ms: i * 4000 + 1000,
///   })
///   let r = t.copy()
///   r[4] = { ..r[4], end_ms: 17200, }
///   assert_true(@moonsubsync.diagnose_clock(r, t).suspects == [4])
/// }
/// ```
pub fn diagnose_clock(
  reference : Array[Span],
  target : Array[Span],
) -> TimingDiagnosis raise SyncError {
  validate(reference, "reference")
  validate(target, "target")
  if reference.length() != target.length() || target.length() < 7 {
    raise InvalidTrack(
      "diagnose requires at least seven corresponding cues in identical order; check splits first",
    )
  }
  let checks = []
  let suspects = []
  let changes = []
  let unresolved = []
  let edges = []
  for i in 0..<target.length() {
    let check = paired_check(reference, target, i)
    checks.push(check)
    match check.finding {
      "consistent" => ()
      "edge" => edges.push(i)
      "clock_change" => changes.push(i)
      "uncertain" => unresolved.push(i)
      _ => suspects.push(i)
    }
  }
  { checks, suspects, changes, unresolved, edges, }
}
