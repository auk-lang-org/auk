struct P { a: str, b: [str], c: int, up: P? }
enum E { A(str, [str], int), B }

fn main() {
  let good = to_value(P { a: "x{1}", b: ["y{2}"], c: 3, up: some(P { a: "q", b: [], c: 1, up: none }) })
  let p: P = from_value(good) else e => { print("e {e}")
    return }
  print(p)
  let bad = Value.Map({"a": Value.Str("s{1}"), "b": Value.List([Value.Str("t{2}")]), "c": Value.Str("no"), "up": Value.Null})
  let r: P! = from_value(bad)
  print(r)
  let bad2 = Value.Map({"a": Value.Str("s{1}"), "b": Value.List([Value.Str("t{2}")]), "c": Value.Int(1), "up": Value.Map({"a": Value.Int(1)})})
  let r2: P! = from_value(bad2)
  print(r2)
  let be = Value.Map({"tag": Value.Str("A"), "0": Value.Str("s{1}"), "1": Value.List([Value.Str("t{2}")]), "2": Value.Str("x")})
  let r3: E! = from_value(be)
  print(r3)
  let r4: E! = from_value(to_value(E.A("a{1}", ["b{2}"], 3)))
  print(r4)
}
