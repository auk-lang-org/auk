fn main() {
  var m: {str: [str]} = {}
  for i in 0..5 { m["k{i}"] = ["v{i}"] }
  var out: [[str]] = []
  for k, v in m {
    if k == "k1" { continue }
    out.push(v)
    m[k + "x"] = v
    if k == "k3" { break }
  }
  print(out.len())
  for (k, v) in m {
    out.push(v)
    if k == "k2" { return }
  }
}
