fn main() {
  var xs = ["a" + "1", "b" + "2", "c" + "3"]
  for x in xs {
    xs = ["zz" + "z"]
    print(x)
  }
  var ys = ["a" + "1", "b" + "2"]
  for y in ys {
    for i in 0..100 { ys.push("p{i}") }
    print(y)
  }
  print(ys.len())
  var m = {"k": "v" + "w"}
  for (k, v) in m {
    m = {}
    print("{k} {v}")
  }
}
