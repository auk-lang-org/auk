fn g(a: int, z: var int, b: int): int {
  z = a + b
  a
}
fn main() {
  var n = 1
  var z = 0
  let r = g(n, &z, {
    n = 5
    1
  })
  print(r)
  print(z)
}
