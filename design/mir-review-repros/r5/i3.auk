struct P { q: Q, n: int }
struct Q { p: P?, m: int, s: [int] }
imprint X: P = P { q: Q { p: some(P { q: Q { p: none, m: 5, s: [1] }, n: 2 }), m: 1, s: [1, 2] }, n: 0 }
let Y: P = P { q: Q { p: none, m: 1, s: [3] }, n: 0 }

fn main() {
  var a = X
  a.q.m = 9
  a.q.s.push(7)
  print(X.q.m)
  print(X.q.s)
  print(a.q.m)
  var b = Y
  b.q.m = 4
  print(Y.q.m)
  print(b.q.m)
}
