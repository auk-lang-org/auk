fn g(a: str): [str] {
  var xs = [a + "1", a + "2"]
  for x in xs { print(x) }
  xs
}
fn h(a: str): [str] {
  let o = [a + "1"]
  if o is [] { print("e") }
  o
}
fn k(a: str): [str] {
  let o = [a + "1"]
  o
}
fn main() {
  print(g("q"))
  print(h("z"))
  print(k("z"))
}
