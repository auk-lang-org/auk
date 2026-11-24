fn f(i: int): int {
  let s = "a" + "{i}"
  let xs = [s, s + "q"]
  xs[i].len()
}
fn main() {
  let x = catch f(7) else 0
  print(x)
}
