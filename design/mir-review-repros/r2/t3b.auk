fn h(p: var [int], b: int) {
  p.push(b)
}
fn main() {
  var a = [[1], [2]]
  h(&a[0], {
    a = [[7]]
    3
  })
  print(a)
}
