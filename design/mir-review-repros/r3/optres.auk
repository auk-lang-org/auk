fn f(x: int?): int! {
  let y = x?
  y + 1
}
fn g(x: int!): int? {
  let y = x?
  some(y + 1)
}
fn main() {
  match f(none) {
    ok(v) => print("ok {v}")
    err(e) => print("err {e}")
  }
  print(g(fail("boom")))
}
