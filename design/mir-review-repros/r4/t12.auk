struct P { name: str, xs: [int] }
enum E { A(s: str, n: [int]), B }

fn f(p: P): str = match p {
  P { name: n, .. } => n
}
fn g(e: E): [int] {
  match e {
    A(s, n) => {
      if s.len() > 2 { return n }
      n + [0]
    }
    B => []
  }
}
fn h(e: E): str {
  let r = match e {
    A(s, _) => s
    B => ""
  }
  r + "!"
}

fn main() {
  print(f(P { name: "x" + "yz", xs: [1] }))
  print(g(A("abc" + "", [1, 2])))
  print(g(A("a" + "", [1, 2])))
  print(h(A("q" + "r", [])))
  let e = A("w" + "w", [9])
  let s = match e {
    A(s, _) => s
    B => ""
  }
  print(s)
}
