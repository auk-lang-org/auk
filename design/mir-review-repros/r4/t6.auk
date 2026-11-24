fn f(m: {str: str}): int = match m {
  {"a": x} => x.len() + x.len() + x.len()
  _ => 0
}
fn main() {
  print(f({"a": "hello"}))
}
