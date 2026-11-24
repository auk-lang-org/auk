fn main() {
  let m = 9223372036854775807
  var n = 0
  for i in (m - 2)..=m {
    n += 1
    if n > 10 { break }
  }
  print(n)
  var k = 0
  for i in 0..=2 { k += 1 }
  print(k)
}
