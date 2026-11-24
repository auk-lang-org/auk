fn main() {
  var m: {[{str: int}]: int} = {}
  m[[{"a": 1}]] = 1
  print(m.len())
  let xs = [[{"a": 1}], [{"a": 1}]]
  print(xs.unique().len())
}
