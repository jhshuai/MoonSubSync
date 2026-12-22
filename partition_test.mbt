///|
test "partition returns reusable edits without swallowing a short final scene" {
  let t = Array::makei(14, i => cue(i * 4000, 1000))
  let r = Array::makei(14, i => {
    cue(i * 4000 + (if i < 5 { 0 } else if i < 10 { 800 } else { 1600 }), 1000)
  })
  let p = @moonsubsync.partition_clock(r, t)
  assert_false(p.tied)
  assert_true(p.cuts == [pin(5, 5), pin(10, 10)])
  assert_true(p.errors_ms == [0, 0, 0])
  assert_true(@moonsubsync.align_joint(r, t, cuts=p.cuts).apply(t) == r)
  let short = r.copy()
  short[13] = cue(55000, 1000)
  assert_true(
    (Some(@moonsubsync.partition_clock(short, t)) catch { _ => None }) is None,
  )
  assert_true(p == @moonsubsync.partition_clock(r, t))
}

///|
test "partition preserves ambiguity for a shared pivot" {
  let t = Array::makei(9, i => cue(i * 5000, 10))
  let r = Array::makei(9, i => cue(i * 5000 + (i - 4).max(0) * 200, 10))
  let p = @moonsubsync.partition_clock(r, t)
  assert_eq(p.cuts.length(), 1)
  assert_true(p.tied)
}
