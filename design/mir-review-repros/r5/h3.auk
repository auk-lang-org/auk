fn main() {
  var m: {float: int} = {}
  m[0.0] = 1
  m[-0.0] = 2
  print(m.len())
  var t: {(float, int): int} = {}
  t[(0.0, 1)] = 1
  t[(-0.0, 1)] = 2
  print(t.len())
  print([0.0, -0.0].unique().len())
  print([(0.0, 1), (-0.0, 1)].unique().len())
  let a: float? = some(0.0)
  let b: float? = some(-0.0)
  print(a == b)
}
