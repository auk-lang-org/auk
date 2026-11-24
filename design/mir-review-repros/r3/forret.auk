fn sum(xs: [str]): int {
  var n = 0
  for x in xs { n += x.len() }
  n + xs.len()
}
fn main() { print(sum(["a", "bb"])) }
