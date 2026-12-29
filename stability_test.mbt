///|
test "replacement across repeated scenes measures displacement without clearing the original tie" {
  let t = scene(0, 5000, 1500)
  let r = t + scene(40000, 5000, 1500)
  let p = @moonsubsync.align_joint(r, t)
  let before = p.report()
  let fixed = @moonsubsync.align_joint(r, t, pins=[pin(0, 0)])
  r.clear()
  guard p.replacement(2) is Some(x) else { fail("lost repeat") }
  assert_eq(x.cost_increase, 0)
  assert_true(x.changed_targets == [0, 1, 2, 3, 4])
  assert_eq(x.max_displacement_ms, 40000)
  assert_eq(x.start_delta_ms.abs(), 40000)
  assert_true(x.changed_cuts.is_empty())
  assert_true(fixed.replacement(0) is None)
  assert_true((Some(p.replacement(5)) catch { _ => None }) is None)
  assert_true(p.replacement(2) == Some(x))
  assert_true(p.report() == before)
  assert_true((Some(p.apply(t)) catch { _ => None }) is None)
}

///|
test "costly repeat and missing link are distinguishable" {
  let t = scene(1000, 5000, 1500)
  let second = scene(41000, 5000, 1500)
  second[2] = cue(51020, 1500)
  let p = @moonsubsync.align_joint(t + second, t)
  guard p.replacement(2) is Some(x) else { fail("expected second scene") }
  assert_true(x.link is Some(g) && g.reference == 7)
  assert_eq(x.cost_increase, 40)
  assert_eq(x.max_displacement_ms, 40010)
  let q = @moonsubsync.align_joint([..t[:2], ..t[3:]], t, bridge=true)
  assert_true((Some(q.replacement(2)) catch { _ => None }) is None)
  assert_true(q.apply(t) == t)
}

///|
test "a shared winner and runner-up link can still have a third explanation" {
  let t = scene(0, 5000, 1500) + scene(120000, 5000, 1500)
  let costly = scene(40000, 5000, 1500)
  costly[2] = cue(50040, 1500)
  let r = scene(0, 5000, 1500) +
    costly +
    scene(120000, 5000, 1500) +
    scene(160000, 5000, 1500)
  let p = @moonsubsync.align_joint(r, t, max_shift_ms=45000)
  assert_true(p.report().confidence[2].alternate_link_changed == Some(false))
  guard p.replacement(2) is Some(x) else { fail("missing third explanation") }
  assert_eq(x.cost_increase, 80)
  assert_true(x.tied)
  assert_true(x.changed_targets.contains(2))
  assert_true(x.link is Some(link) && link.reference == 7)
}
