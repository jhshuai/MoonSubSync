///|
/// A search branch adds endpoint votes to two upper envelopes. Log a
/// removed line verbatim and an insertion as None, in mutation order.
priv struct RollingClock {
  high : Array[VoteLine]
  low : Array[VoteLine]
  undo_high : Array[VoteLine?]
  undo_low : Array[VoteLine?]
}

///|
fn RollingClock::new() -> RollingClock {
  { high: [], low: [], undo_high: [], undo_low: [], }
}

///|
fn RollingClock::mark(self : RollingClock) -> (Int32, Int32) {
  (self.undo_high.length(), self.undo_low.length())
}

///|
fn RollingClock::observe(self : RollingClock, t : Span, r : Span) -> Unit {
  fn add(x : Int32, y : Int32) -> Unit {
    let a = x.to_int64()
    let b = y.to_int64() * 1000000L
    add_line(self.high, a, b, journal=Some(self.undo_high))
    add_line(self.low, a, -b, journal=Some(self.undo_low))
  }
  add(t.start_ms, r.start_ms)
  add(t.end_ms, r.end_ms)
}

///|
fn RollingClock::restore(self : RollingClock, mark : (Int32, Int32)) -> Unit {
  fn rollback(
    lines : Array[VoteLine],
    log : Array[VoteLine?],
    size : Int32,
  ) -> Unit {
    while log.length() > size {
      let action = log[log.length() - 1]
      ignore(log.pop())
      match action {
        Some(line) => lines.push(line)
        None => ignore(lines.pop())
      }
    }
  }
  rollback(self.high, self.undo_high, mark.0)
  rollback(self.low, self.undo_low, mark.1)
}

///|
fn RollingClock::band(self : RollingClock, rate : Int32) -> ClockBand {
  let p = rate.to_int64()
  { low: -upper_at(self.low, p), high: upper_at(self.high, -p), }
}

///|
/// Return false only for a permanently infeasible affine prefix.
/// Clipping alone rules out a completed fit but permits extension.
fn RollingClock::fit(self : RollingClock) -> (Bool, SectionFit?) {
  let mut lo = 940000
  let mut hi = 1060000
  while lo < hi {
    let mid = (lo + hi) / 2
    if self.band(mid).width() <= self.band(mid + 1).width() {
      hi = mid
    } else {
      lo = mid + 1
    }
  }
  let v = self.band(lo)
  let width = v.width()
  if width > 150000000L {
    return (false, None)
  }
  if (lo == 940000 && self.band(lo - 1).width() < width) ||
    (lo == 1060000 && self.band(lo + 1).width() < width) {
    return (true, None)
  }
  let offset = v.low + width / 2L
  (
    true,
    Some({
      rate: lo,
      offset,
      error_ms: rounded_ms(v.high - offset),
      adaptive: false,
      curved: false,
    }),
  )
}
