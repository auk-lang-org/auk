struct P { q: Q, n: int }
struct Q { p: P?, m: int, s: [int] }

fn bump(p: var P) {
  p.q.m += 1
  p.q.s.push(9)
}

fn main() {
  var a = P { q: Q { p: none, m: 1, s: [1] }, n: 0 }
  var b = a
  b.q.m = 7
  b.q.s.push(2)
  print((a.q.m, a.q.s, b.q.m, b.q.s))
  var c = P { q: a.q, n: 3 }
  bump(&c)
  print((a.q.m, a.q.s, c.q.m, c.q.s))
  var xs = [a, b]
  xs[0].q.m = 100
  print((a.q.m, xs[0].q.m))
  let qs = [a.q, a.q]
  var d = P { q: qs[0], n: 1 }
  d.q.s.push(5)
  print((qs[0].s, d.q.s))
  var e = P { q: Q { p: some(a), m: 0, s: [] }, n: 1 }
  var f = e
  f.q.p = none
  print(e.q.p != none)
}
