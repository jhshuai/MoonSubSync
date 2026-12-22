///|
test "bounded repairs are atomic and independent of selection order" {
  let t = Array::makei(20, i => cue(i * 4000, 1000))
  let r = Array::makei(20, i => cue(300 + i * 4080, 1020))
  let bad = r.copy()
  bad[4] = { ..bad[4], end_ms: bad[4].end_ms + 350, }
  bad[14] = cue(r[14].start_ms - 200, 1020)
  let frozen = bad.copy()
  for indices in [[], [0], [4, 4], [4, 20], [4, 7], [-1]] {
    assert_true(
      (Some(@moonsubsync.repair_reference(bad, t, indices)) catch { _ => None })
      is None,
    )
  }
  assert_true(
    (Some(@moonsubsync.repair_reference(bad, t, [14, 4], max_change_ms=349)) catch {
      _ => None
    })
    is None,
  )
  for indices in [[4, 14], [14, 4]] {
    assert_true(
      @moonsubsync.repair_reference(bad, t, indices, max_change_ms=350) == r,
    )
  }
  assert_true(bad == frozen)
}
