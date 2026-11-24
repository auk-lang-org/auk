fn setv(p: var str, b: int) {
  p = "set{b}"
}
fn main() {
  var ss = ["p", "q"]
  setv(&ss[1], {
    ss = ["only"]
    3
  })
  print(ss)
}
