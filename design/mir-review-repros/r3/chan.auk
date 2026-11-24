fn main() {
  let c: Chan<[str]> = chan()
  for i in 0..6 { c.send(["x{i}"]) }
  c.close()
  var n = 0
  for v in c {
    if v[0] == "x1" { continue }
    if v[0] == "x4" { break }
    n += 1
  }
  print(n)
}
