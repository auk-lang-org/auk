fn bump(items: var [[int]], k: int) {
  var g = items[k]
  g.push(k)
  items[k] = g
}

fn main() {
  // shadowed index between
  var items: [[int]] = [[1], [2], [3]]
  var k = 0
  var g = items[k]
  g.push(9)
  k = 1
  items[k] = g
  print(items)
  // index uses g
  var it2: [[int]] = [[1], [2], [3]]
  var g2 = it2[0]
  g2.push(1)
  it2[0] = g2
  print(it2)
  // closure capturing items before
  var it3: [[int]] = [[1], [2]]
  let f = () => it3.len()
  var g3 = it3[0]
  g3.push(f())
  it3[0] = g3
  print(it3)
  // map
  var m: {str: [int]} = {"a": [1]}
  var h = m.get("a") else [m.len()]
  h.push(2)
  m["a"] = h
  var h2 = m.get("b") else []
  h2.push(3)
  m["b"] = h2
  print(m)
  var vv: [[int]] = [[0], [1]]
  bump(&vv, 1)
  print(vv)
}
