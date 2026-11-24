fn main() {
  var items = [["a" + "1"], ["b"]]
  let snap = items
  var g = items[0]
  g.push("x")
  print(snap)
  items[0] = g
  print(items)
  print(snap)
  var m: {str: [str]} = {"k": ["v" + ""]}
  let ms = m
  var h = m.get("k") else []
  h.push("y")
  print(ms)
  m["k"] = h
  print(m)
  print(ms)
}
