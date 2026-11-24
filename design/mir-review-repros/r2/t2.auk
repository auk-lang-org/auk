fn keep(saved: var [[int]], a: [[int]]): int {
  saved = a
  0
}
fn keepm(saved: var {str: [int]}, a: {str: [int]}): str {
  saved = a
  "x"
}
fn main() {
  var a = [[1, 2], [3]]
  var saved: [[int]] = []
  a[0][keep(&saved, a)] = 99
  print(a)
  print(saved)
  var b = [[1, 2], [3]]
  var saved2: [[int]] = []
  b[0][keep(&saved2, b)] += 50
  print(b)
  print(saved2)
  var m = {"x": [1]}
  var sm: {str: [int]} = {}
  m["x"][0] = {
    sm = m
    5
  }
  print(m)
  print(sm)
}
