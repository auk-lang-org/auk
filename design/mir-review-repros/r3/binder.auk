enum E { A(s: str), B }
fn r(n: int): E! = if n > 0 { A("ok") } else if n == 0 { B } else { fail("boom") }
fn plain(n: int): str {
  let x = r(n) else e => { return "plain err: {e}" }
  "plain ok"
}
fn refut(n: int): str {
  let A(s) = r(n) else e => { return "refut err: {e}" }
  s
}
fn main() {
  print(plain(-1))
  print(refut(-1))
  print(refut(0))
}
