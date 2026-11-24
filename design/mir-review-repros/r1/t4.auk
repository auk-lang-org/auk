fn mk(n: int): [str] = (0..n).map(i => "s{i}")

fn f(xs: [str], n: int): str {
  if n > 5 { return "done" }
  for x in mk(n + 2) {
    let y = x + "!"
    if y.len() > 0 { return f(xs + [y], n + 1) }
  }
  "end"
}

fn g(m: {str: [str]}, n: int): int {
  for k, v in m {
    for s in v + ["z" + k] {
      if n > 2 { return n }
      if s.len() > 0 { return g(m, n + 1) }
    }
  }
  0
}

fn h(xs: [str], n: int): int {
  var i = 0
  while i < 10 {
    let t = xs[0] + "{i}"
    match t {
      "a0" when n < 3 => return h(xs + [t], n + 1)
      _ => {}
    }
    i += 1
    if n > 3 { break }
  }
  n
}

fn main() {
  print(f(["a"], 0))
  print(g({"a": ["b" + "c"]}, 0))
  print(h(["a"], 0))
}
