enum List { Nil, Cons(h: str, t: List) }
fn len(xs: List): int = match xs {
  Nil => 0
  Cons(_, t) => 1 + len(t)
}
fn f(xs: List): List = match xs {
  Nil => Nil
  Cons(h, t) => Cons(h, [1, 2, 3].map(_ => t)[2])
}
fn main() {
  let xs = Cons("a", Cons("b", Cons("c", Nil)))
  print(len(f(xs)))
}
