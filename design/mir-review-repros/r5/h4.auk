fn main() {
  var m: {{str: int}: int} = {}
  m[{"a": 1}] = 1
  m[{"a": 1}] = 2
  print(m.len())
  print([{"a": 1}, {"a": 1}].unique().len())
}
