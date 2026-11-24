struct K { name: str, junk: int }

fn eq(a: K, b: K): bool = a.name == b.name

fn main() {
  var m: {K: int} = {}
  for i in 0..50 {
    m[K { name: "x", junk: i }] = i
  }
  print(m.len())
  print(K { name: "x", junk: 1 } == K { name: "x", junk: 2 })
  let ks = [K { name: "a", junk: 1 }, K { name: "a", junk: 2 }]
  print(ks.unique().len())
}
