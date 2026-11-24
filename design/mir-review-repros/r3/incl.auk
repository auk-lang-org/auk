fn main() {
  let m = 9223372036854775807
  var n = 0
  for i in (m - 2)..=m {
    n += 1
    if n > 10 {
      print("runaway loop, last i = {i}")
      return
    }
  }
  print(n)
}
