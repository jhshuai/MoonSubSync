///|
test "pruned routes agree with unrestricted enumeration for grouping, noise, skips and ties" {
  for seed in 0..<48 {
    let r = []
    let t = []
    let mut cut = None
    for i in 0..<12 {
      let x = i * 4500
      let y = x + 500 + (if i >= 6 && seed % 3 == 0 { 850 } else { 0 })
      if i == 6 {
        if seed % 5 == 0 {
          r.push(Span::{ start_ms: y - 1800, end_ms: y - 1400, })
        }
        cut = Some(CuePin::{ target: t.length(), reference: r.length(), })
      }
      if i == seed % 5 && seed % 2 == 1 {
        t.push(Span::{ start_ms: x, end_ms: x + 400, })
        t.push(Span::{ start_ms: x + 600, end_ms: x + 1400, })
      } else {
        t.push(Span::{ start_ms: x, end_ms: x + 1400, })
      }
      let noise = (seed * 7 + i * 13) % 23
      if i == 7 + seed % 3 {
        r.push(Span::{ start_ms: y, end_ms: y + 500, })
        r.push(Span::{ start_ms: y + 650, end_ms: y + 1400 + noise, })
      } else {
        r.push(Span::{ start_ms: y, end_ms: y + 1400 + noise, })
      }
    }
    let cuts = if seed % 4 == 0 && cut is Some(c) { [c] } else { [] }
    let grid = pin_grid([], r.length(), t.length(), cuts~)
    let window = if seed % 2 == 0 { 8000 } else { 1500 }
    let curve = seed % 3 != 0
    for bridge in [false, true] {
      let fast = search_joint(
        r,
        t,
        window,
        bridge,
        grid,
        curve,
        regroup=true,
        max_gaps=2,
      )
      let all = search_joint(
        r,
        t,
        window,
        bridge,
        grid,
        curve,
        regroup=true,
        max_gaps=2,
        prune=false,
      )
      assert_true(fast.map(p => p.cost) == all.map(p => p.cost))
      if !fast.is_empty() {
        assert_true(fast[0].trace(r, t) == all[0].trace(r, t))
      }
    }
  }
}

///|
test "curved group scans use original target positions across an internal split" {
  let r = []
  let t = []
  for i in 0..<24 {
    let x = i * 4000
    fn clock(z : Int32) -> Int32 {
      z + (z.to_int64() * z.to_int64() / 4000000L).to_int()
    }
    if i == 2 {
      t.push(Span::{ start_ms: x, end_ms: x + 400, })
      t.push(Span::{ start_ms: x + 500, end_ms: x + 1000, })
    } else {
      t.push(Span::{ start_ms: x, end_ms: x + 1000, })
    }
    r.push(Span::{ start_ms: clock(x), end_ms: clock(x + 1000), })
  }
  let grid = pin_grid([], r.length(), t.length())
  let fast = search_joint(r, t, 2400, false, grid, true)
  let slow = search_joint(r, t, 2400, false, grid, true, prune=false)
  assert_eq(fast.length(), 2)
  assert_true(!fast[0].trace(r, t)[0].knots.is_empty())
  for i in 0..<2 {
    assert_eq(fast[i].cost, slow[i].cost)
    assert_true(fast[i].trace(r, t) == slow[i].trace(r, t))
  }
}

///|
test "a repeated passage with a bad interior endpoint must not trigger a floor tie" {
  let a = Array::makei(12, i => Span::{
    start_ms: i * 4000,
    end_ms: i * 4000 + 1000,
  })
  let b = a.map(x => Span::{
    start_ms: x.start_ms + 60000,
    end_ms: x.end_ms + 60000,
  })
  let grid = pin_grid([], 24, 12)
  assert_true(floor_pair(a + b, a, grid, 60000) is Some(_))
  assert_true(floor_pair(a + b, a, grid, 59999) is None)
  b[6] = { ..b[6], end_ms: b[6].end_ms + 60, }
  let r = a + b
  assert_true(floor_pair(r, a, grid, 60000) is None)
  let fast = search_joint(r, a, 60000, false, grid, false)
  let all = search_joint(r, a, 60000, false, grid, false, prune=false)
  assert_eq(fast[0].cost, 1200)
  assert_true(fast[1].cost > 1200)
  assert_true(fast.map(x => x.cost) == all.map(x => x.cost))
}

///|
test "one compulsory skip between unique groups keeps the cheaper split across blocks" {
  let t = Array::makei(20, i => Span::{
    start_ms: i * 4000,
    end_ms: i * 4000 + 1000,
  })
  let r = [..t[:10], Span::{ start_ms: 38000, end_ms: 39000, }, ..t[10:]]
  let grid = pin_grid([], 21, 20)
  let fast = search_joint(r, t, 0, false, grid, true)
  let all = search_joint(r, t, 0, false, grid, true, prune=false)
  assert_true(fast.map(p => p.cost) == [2400, 3600])
  assert_true(fast.map(p => p.cost) == all.map(p => p.cost))
  assert_true(fast[0].trace(r, t) == all[0].trace(r, t))
}
