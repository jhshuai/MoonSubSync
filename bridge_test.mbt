///|
test "unmatched target cue is explicit, bounded and recoverable" {
  let t = scene(1000, 5000, 1500)
  let full = scene(3000, 4800, 1440)
  let r = [..full[:2], ..full[3:]]
  assert_true(@moonsubsync.align_joint(r, t).report().cost is None)
  let plan = @moonsubsync.align_joint(r, t, bridge=true)
  let e = plan.report()
  assert_eq(e.interpolated.length(), 1)
  assert_eq(e.interpolated[0].target, 2)
  assert_true(e.interpolated[0].start_range_ms == (12525, 12675))
  assert_true(e.interpolated[0].end_range_ms == (13965, 14115))
  assert_true(e.cost == Some(1800))
  e.interpolated.clear()
  assert_eq(plan.report().interpolated.length(), 1)
  assert_true(plan.apply(t) == full)
}

///|
test "skip reference annotations or retain two target-only cues" {
  let full = Array::makei(6, i => cue(1000 + 3000 * i, 1000))
  let few = [..full[:2], ..full[4:]]
  let a = @moonsubsync.align_joint(full, few, bridge=true)
  assert_true(a.report().unmatched_reference == [2, 3])
  assert_true(a.report().interpolated.is_empty())
  assert_true(a.apply(few) == few)
  let b = @moonsubsync.align_joint(few, full, bridge=true)
  assert_true(b.report().interpolated.map(v => v.target) == [2, 3])
  assert_true(b.apply(full) == full)
}

///|
test "do not extrapolate, cross a cut, or fill a long unsupported hole" {
  let t = scene(0, 5000, 1000)
  let short = t[:4].to_owned()
  let divided = [t[0], t[1], cue(30000, 1000), cue(35000, 1000)]
  for
    (r, x) in [
      (short, t),
      (divided, t),
      (divided, [..divided[:2], cue(11000, 1000), ..divided[2:]]),
      (
        short,
        [
          ..short[:2],
          cue(6200, 500),
          cue(7000, 600),
          cue(8500, 500),
          ..short[2:],
        ],
      ),
    ] {
    let p = @moonsubsync.align_joint(r, x, bridge=true)
    assert_true(!p.report().blockers.is_empty())
    assert_true((Some(p.apply(x)) catch { _ => None }) is None)
  }
  assert_true(@moonsubsync.align_joint(t, t, bridge=true).apply(t) == t)
}
