fn loop1(xs: [str], acc: str, n: int): str = if n == 0 { acc } else {
  let s = xs[0] + "x"
  loop1(xs, acc + s, n - 1)
}

fn swap(a: str, b: str, n: int): str = if n == 0 { a + b } else { swap(b, a, n - 1) }

fn pat([x, ..rest]: [str], acc: str): str = pat(rest, acc + x)
fn pat(_: [str], acc: str): str = acc

fn early(xs: [str], n: int): str {
  let t = xs[0] + "!"
  if n > 3 { return t }
  for x in xs {
    let y = x + t
    if y.len() > 100 { return y }
  }
  early(xs, n + 1)
}

fn main() {
  print(loop1(["a", "b"], "", 3))
  print(swap("a" + "1", "b" + "2", 3))
  print(pat(["a" + "", "b" + "", "c"], ""))
  print(early(["q" + "w"], 0))
}
