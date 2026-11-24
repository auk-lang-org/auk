fn count(): int = 2000000
fn main() = for i in 0..count() {
  let s = "abcdefghij".repeat(100) + "{i}"
  if s.len() == 0 { print(s) }
}
