///|
/// Exhaust all cuts and reference skips on regular grids. The gaps exclude
/// grouping and the duration is exact, so every feasible run costs 1200.
test "joint optimum and runner-up match exhaustive cut enumeration" {
  for n in 4..<14 {
    for extra in 0..<4 {
      let costs = []
      fn walk(i : Int32, j : Int32, total : Int32) -> Unit {
        if i == n {
          costs.push(total)
          return
        }
        for start = j; start < n + extra; start = start + 1 {
          for len = 4; i + len <= n && start + len <= n + extra; len = len + 1 {
            if (start - i).abs() <= 2 {
              walk(i + len, start + len, total + 1200)
            }
          }
        }
      }
      walk(0, 0, 0)
      costs.sort()
      let r = Array::makei(n + extra, i => Span::{
        start_ms: i * 4000,
        end_ms: i * 4000 + 1000,
      })
      let p = align_joint(r, r[:n].to_owned(), max_shift_ms=8000).report()
      assert_true(p.cost == costs.get(0))
      assert_true(p.alternate_cost == costs.get(1))
    }
  }
}
