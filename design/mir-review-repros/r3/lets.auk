enum E { A(s: str, t: [str]), B }
fn mk(n: int): E = if n > 0 { A("a" + "b", ["c" + "d"]) } else { B }
fn o(n: int): (str, [str])? = if n > 0 { some(("p" + "q", ["r" + "s"])) } else { none }
fn r(n: int): E! = if n > 0 { mk(1) } else { fail("x" + "y") }
fn f1(n: int): str {
  let A(s, t) = mk(n) else { return "none" }
  s + t[0]
}
fn f2(n: int): str {
  let (s, t) = o(n) else { return "none" }
  s + t[0]
}
fn f3(n: int, m: int): str {
  let A(s, t) = r(n) else { return "fallback" }
  s
}
fn f4(n: int): str {
  let A(s, _) = r(n) else e => { return "err {e}" }
  s
}
fn f5(): str {
  let p = ("u" + "v", ["w" + "x"])
  let (a, b) = p
  a + b[0] + p.0
}
fn f6(): str {
  let x = mk(1)
  let A(s, t) = x else { return "no" }
  s + str(x)
}
fn main() {
  print(f1(1))
  print(f1(0))
  print(f2(1))
  print(f2(0))
  print(f3(1, 0))
  print(f3(0, 0))
  print(f4(0))
  print(f4(1))
  print(f5())
  print(f6())
}
