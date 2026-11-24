enum List { Nil, Cons(h: str, t: List) }
fn len(xs: List): int = match xs {
  Nil => 0
  Cons(_, t) => 1 + len(t)
}
fn twice(g: () => List): List {
  let _ = g()
  g()
}
fn f(xs: List): List = match xs {
  Nil => Nil
  Cons(h, t) => Cons(h, twice(() => t))
}
fn main() {
  let xs = Cons("a", Cons("b", Cons("c", Nil)))
  print(len(f(xs)))
  print(len(xs))
}
