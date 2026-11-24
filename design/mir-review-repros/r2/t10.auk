fn main() {
  var a = "x" + "{1}"
  var b = "y" + "{2}"
  (a, b) = (b, a)
  print(a)
  print(b)
}
