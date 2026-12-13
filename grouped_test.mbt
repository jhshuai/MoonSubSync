///|
test "grouped matching works in both directions and preserves a 400ms pause" {
  let single = sample()
  let split = [single[0], single[1], cue(7000, 600), cue(8000, 900)]
  let late = shift(split, 2100)
  assert_true(
    !@moonsubsync.align_tracks(single, late).report().blockers.is_empty(),
  )
  let plan = @moonsubsync.align_tracks(single, late, grouped=true)
  assert_true(@moonsubsync.apply_alignment(plan, late) == split)
  let report = plan.report()
  assert_eq(report.score, 2850)
  assert_eq(report.anchors[2].target_count, 2)
  assert_eq(report.segments[0].last, 3)
  assert_eq(report.segments[0].support, 3)
  assert_true(report.unmatched_target.is_empty())
  let inverse = @moonsubsync.align_tracks(
    split,
    shift(single, 500),
    grouped=true,
  )
  assert_eq(inverse.report().anchors[2].reference_count, 2)
  assert_true(inverse.report().unmatched_reference.is_empty())
  assert_true(
    @moonsubsync.apply_alignment(inverse, shift(single, 500)) == single,
  )
}

///|
test "long gaps stay unpaired and repeated grouped passages require review" {
  let r = sample()
  let gap = [r[0], r[1], cue(7000, 599), cue(8000, 900)]
  let bad = @moonsubsync.align_tracks(r, gap, grouped=true)
  assert_true(bad.report().unmatched_target == [2, 3])
  let t = [r[0], r[1], cue(7000, 600), cue(8000, 900)]
  let repeated = @moonsubsync.align_tracks(r + shift(r, 25000), t, grouped=true)
  let a = repeated.report()
  assert_true(a.rival_score == Some(a.score))
  assert_true(!a.blockers.is_empty())
  let unique = @moonsubsync.align_tracks(r, t, grouped=true)
  assert_true(@moonsubsync.apply_alignment(unique, t) == t)
}

///|
test "mixed split and join with a continuous translation" {
  let r = [
    cue(500, 800),
    cue(2300, 550),
    cue(2950, 600),
    cue(4500, 1500),
    cue(8000, 2100),
  ]
  let t = [
    cue(500, 800),
    cue(2300, 1250),
    cue(4500, 600),
    cue(5200, 800),
    cue(8000, 2100),
  ]
  let late = shift(t, 1400)
  let plan = @moonsubsync.align_tracks(r, late, grouped=true)
  assert_true(
    plan.report().anchors.map(a => (a.reference_count, a.target_count)) ==
    [(1, 1), (2, 1), (1, 2), (1, 1)],
  )
  assert_true(@moonsubsync.apply_alignment(plan, late) == t)
}
