fn mk(s: str, ok: bool): str! {
  if ok { return s + "!" }
  fail("bad " + s)
}
fn all(xs: [str!]): [str]! {
  let ys = xs?
  ys
}
fn allo(xs: [str?]): [str]? {
  let ys = xs?
  some(ys)
}
fn main() {
  let a = [mk("a", true), mk("b", true)]
  print(all(a))
  print(a.len())
  print(all([mk("a", true), mk("b", false), mk("c", true)]))
  print(allo([some("x" + "y"), some("z" + "w")]))
  print(allo([some("x" + "y"), none]))
  let b = [some("x" + "y")]
  print(allo(b))
  print(b)
}
