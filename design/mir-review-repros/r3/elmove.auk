fn main() {
  let xs = ["a" + "1", "b" + "2"]
  var out: [str] = []
  for x in xs { out.push(x) }
  print(out)
  print(xs)
  var ys = [["p"], ["q"]]
  var o2: [[str]] = []
  for y in ys { o2.push(y) }
  print(o2)
}
