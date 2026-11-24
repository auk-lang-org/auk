fn main() {
  var i = 0
  while i < 2000000 {
    let s = "abcdefghij".repeat(100) + "{i}"
    i += 1
  }
}
