fn f(m: int): int {
  var n = 0
  for i in (m - 2)..=m {
    n += i
  }
  n
}
fn main() {
  print(f(9223372036854775807))
}
