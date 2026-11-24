fn h(p: var [int], b: int) {
  p.push(b)
}
fn clr(a: var [[int]]): int {
  a = [[7]]
  3
}
fn main() {
  var a = [[1], [2]]
  h(&a[0], clr(&a))
  print(a)
}
