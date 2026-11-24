fn main() = for i in 0..3000000 {
  let s = "abcdefghij" + "{i}"
  let xs = [s, s]
  if xs.len() == 0 { print(s) }
}
