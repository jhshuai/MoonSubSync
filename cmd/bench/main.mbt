///|
/// Exact clocks switch every 250 cues. A narrow window isolates the
/// temporal model from ambiguity in repeated passages.
fn main {
  for n in [1000, 5000, 10000] {
    let t : Array[@sync.Span] = Array::makei(n, i => {
      let x = i * 5000
      { start_ms: x, end_ms: x + 1000 + i % 17, }
    })
    let r = Array::makei(n, i => {
      let shift = 300 + i / 250 % 2 * 900
      @sync.Span::{
        start_ms: t[i].start_ms + shift,
        end_ms: t[i].end_ms + shift,
      }
    })
    for adaptive in [false, true] {
      let samples = []
      for trial in 0..<4 {
        let start = @env.now()
        let plan = @sync.align_joint(r, t, max_shift_ms=1500, adaptive~)
        let result = plan.apply(t)
        let elapsed = (@env.now() - start).to_int()
        let e = plan.report()
        assert_true(result == r)
        assert_eq(e.sections.length(), n / 250)
        assert_eq(e.confidence.length(), n)
        if trial > 0 {
          samples.push(elapsed)
        }
      }
      samples.sort()
      let mode = if adaptive { "adaptive" } else { "affine" }
      println(
        "cues=\{n} mode=\{mode} sections=\{n/250} median_ms=\{samples[1]} max_error_ms=0",
      )
      if samples[1] > 15000 {
        fail("median solve exceeded 15 s; check runtime and search complexity")
      }
    }
  }
}
