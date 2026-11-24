fn g(a: int, z: var int, b: int): int {
  z = a + b
  a
}
fn h(p: var [int], b: int) {
  p.push(b)
}
fn setv(p: var str, b: int) {
  p = "set{b}"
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
  var a = [[1], [2]]
  h(&a[0], {
    a = [[7]]
    3
  })
  print(a)
  var ss = ["p", "q"]
  setv(&ss[1], {
    ss = ["only"]
    3
  })
  print(ss)
}
