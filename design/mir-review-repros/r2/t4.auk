fn reset(a: var [[str]]): int {
  a = [["new"]]
  0
}
fn main() {
  var a = [["x", "y"], ["z"]]
  a[0][reset(&a)] = "w"
  print(a)
}
