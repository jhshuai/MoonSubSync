///|
test "a correspondence alone cannot resolve a tie between two cut locations" {
  let t = Array::makei(11, i => cue(5000 * i, 1000))
  let r = Array::makei(11, i => {
    cue(5000 * i + (if i < 5 { 0 } else if i == 5 { 145 } else { 290 }), 1000)
  })
  let early = @moonsubsync.align_joint(r, t, cuts=[pin(6, 6)])
  assert_true(early.report().blockers.any(s => s.contains("invalid interval")))
  let r = shift(r, 1000)
  let p = @moonsubsync.align_joint(r, t, pins=[pin(5, 5)])
  let e = p.report()
  assert_true(e.cost is Some(_) && e.cost == e.alternate_cost)
  assert_true(e.distinguishing_starts.is_empty())
  assert_eq(e.distinguishing_cuts.length(), 2)
  assert_true((Some(p.apply(t)) catch { _ => None }) is None)
  for cut in e.distinguishing_cuts {
    let plan = @moonsubsync.align_joint(r, t, cuts=[cut])
    assert_eq(plan.report().sections[1].links[0].target, cut.target)
    assert_eq(plan.apply(t).length(), 11)
  }
}

///|
test "verified cuts partition branching search without losing global reference indices" {
  let t = Array::makei(270, i => cue(i * 4000, 1000))
  let r = [cue(0, 450), cue(550, 450), ..t[1:]]
  let plan = @moonsubsync.align_joint(
    r,
    t,
    max_shift_ms=10,
    cuts=[pin(180, 181), pin(90, 91)],
    pins=[pin(50, 51)],
  )
  let e = plan.report()
  assert_true(e.cuts == [pin(90, 91), pin(180, 181)])
  assert_true(e.pins == [pin(50, 51)])
  assert_true(e.sections.map(x => x.links.length()) == [90, 90, 90])
  assert_true(e.cost == Some(3780) && e.alternate_cost == Some(4980))
  e.cuts.clear()
  assert_eq(plan.report().cuts.length(), 2)
  assert_true(plan.apply(t) == t)
}

///|
test "a cut cannot be skipped by a bridge or relaxed on short tracks" {
  let t = Array::makei(12, i => cue(i * 4000, 1000))
  for
    bad in [
      [pin(0, 0)],
      [pin(2, 0)],
      [pin(12, 12)],
      [pin(4, 5), pin(6, 3)],
      [pin(4, 4), pin(4, 4)],
    ] {
    assert_true(
      (Some(@moonsubsync.align_joint(t, t, cuts=bad)) catch { _ => None })
      is None,
    )
  }
  assert_true(
    (Some(@moonsubsync.align_joint(t, t, cuts=[pin(5, 5)], pins=[pin(5, 5)])) catch {
      _ => None
    })
    is None,
  )
  let short = @moonsubsync.align_joint(
    t,
    t,
    cuts=[pin(2, 2)],
    curve=true,
    bridge=true,
  )
  assert_true(short.report().cost is None)
  let reduced = [..t[:5], ..t[6:]]
  let gap = @moonsubsync.align_joint(
    reduced,
    t,
    cuts=[pin(5, 5)],
    bridge=true,
    max_shift_ms=0,
  )
  assert_true(gap.report().cost is None)
  let ok = @moonsubsync.align_joint(t, t, cuts=[pin(6, 6)], curve=true)
  assert_eq(ok.report().sections.length(), 2)
  assert_true(ok.apply(t) == t)
}
