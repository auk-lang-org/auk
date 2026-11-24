fn keep(a: str, b: str): str = a + b

fn lit(s: str, n: int): [str] {
  let xs = [s + "x", if n > 0 { return [] } else { "y" }]
  xs
}

fn call(s: str, n: int): str {
  let r = keep(s + "x", if n > 0 { return "e" } else { "y" })
  r
}

fn strct(s: str, n: int): (str, str) {
  let r = (s + "x", if n > 0 { return ("", "") } else { "y" })
  r
}

fn tryy(s: str, n: int): str! {
  let r = keep(s + "x", if n > 0 { fail("bad") } else { "y" })
  r
}

fn main() {
  print(lit("a", 1))
  print(call("a", 1))
  print(strct("a", 1))
  print(tryy("a", 1) else "err")
  var out: [str] = []
  for i in 0..3 {
    out.push(keep("a" + "{i}", if i == 1 { continue } else { "z" }))
  }
  print(out)
}
