fn f(xs: var [str], acc: str, n: int): str {
  if n == 0 { return acc }
  xs.push(acc)
  f(&xs, acc + "{n}", n - 1)
}

fn g(acc: str, n: int): str = if n == 0 { acc } else {
  let t = acc
  g(t + acc, n - 1)
}

fn k(a: [str], b: [str], n: int): [str] = if n == 0 { a + b } else { k(b, a + ["x"], n - 1) }

fn main() {
  var xs: [str] = []
  print(f(&xs, "s" + "", 3))
  print(xs)
  print(g("a" + "b", 3))
  print(k(["1" + ""], ["2" + ""], 3))
}
