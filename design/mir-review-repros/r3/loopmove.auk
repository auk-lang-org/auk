enum List { Nil, Cons(h: str, t: List) }
fn len(xs: List): int = match xs {
  Nil => 0
  Cons(_, t) => 1 + len(t)
}
fn keep(xs: List): List = xs
fn f(xs: List): List = match xs {
  Nil => Nil
  Cons(h, t) => Cons(h, {
    var acc = Nil
    for i in 0..3 { acc = keep(t) }
    acc
  })
}
fn main() {
  let xs = Cons("a", Cons("b", Cons("c", Nil)))
  print(len(f(xs)))
}
