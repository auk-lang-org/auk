enum E { A(s: str, n: int), B(s: str), C }

fn f(e: E): str = match e {
  A(s, _) | B(s) when s.len() > 2 => s + "!"
  A(s, _) | B(s) => s
  C => ""
}

fn g(es: [E]): int {
  var n = 0
  for e in es {
    match e {
      A(s, _) | B(s) => {
        if s.len() == 2 { continue }
        if s.len() > 3 { return n }
        n += s.len()
      }
      C => break
    }
  }
  n
}

fn h(B(s): E, t: str): str = h(C, s + t)
fn h(A(s, _): E, t: str): str = h(B(s), t)
fn h(C: E, t: str): str = t

fn main() {
  let x = "ab" + "c"
  print(f(A(x, 1)))
  print(f(B("a" + "b")))
  print(f(C))
  print(g([A("a" + "", 1), B("bb" + ""), B("ccc" + ""), A("dddd" + "", 1), C]))
  print(g([A("a" + "", 1), C, B("q" + "")]))
  print(h(B("x" + "y"), "z"))
}
