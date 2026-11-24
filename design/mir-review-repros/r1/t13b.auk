fn main() = for i in 0..2000000 {
  let s = "abcdefghij".repeat(100) + "{i}"
  if s.len() == 0 { print(s) }
}
