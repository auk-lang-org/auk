fn main() uses env {
  while env.read_line() != none {
    let s = "abcdefghij".repeat(100) + "{1}"
    if s.len() == 0 { print(s) }
  }
}
