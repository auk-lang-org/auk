// Recursive enums with variants without fields (they share one immortal box each): copy-on-write
// through them, equality, rebuilding, and a task's copy; nothing leaks.
enum T { L, E, N(l: T, x: int, r: T) }
struct S { t: T, name: str }

fn ins(t: T, v: int): T = match t {
  L | E => N(L, v, E)
  N(l, x, r) => if v < x { N(ins(l, v), x, r) } else { N(l, x, ins(r, v)) }
}
fn size(t: T): int = match t {
  L | E => 0
  N(l, _, r) => 1 + size(l) + size(r)
}
async fn far(t: T): int = size(ins(t, 99))

fn main() {
  var t = L
  for i in [5, 3, 8, 1, 4, 7, 9] { t = ins(t, i) }
  let u = t
  t = ins(t, 6)
  print("{size(t)} {size(u)} {t == u} {u == u} {L == L} {N(L, 1, E) == N(L, 1, E)} {N(L, 1, E) == N(E, 1, E)}")
  var s = S { t: L, name: "a" }
  s.t = N(L, 2, L)
  print("{size(s.t)} {s.t == N(L, 2, L)}")
  let task = far(t)
  print(await task)
}
