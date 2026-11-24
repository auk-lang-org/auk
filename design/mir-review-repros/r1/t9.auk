fn f(k: var int, j: var int) {
  var items = ["a" + "1", "b" + "2", "c" + "3"]
  var g = items[k]
  g += "!"
  j += 1
  items[k] = g
  print(items)
}

fn main() {
  var x = 0
  f(&x, &x)
}
