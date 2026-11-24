fn f(s: str, ok: bool): int {
  let t = s + "x"
  let xs = [t, t + "y"]
  let _ = [1][if ok { 0 } else { 5 }]
  xs.len()
}
fn main() {
  let c = catch { f("a", false) } else -1
  print(c)
}
