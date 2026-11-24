struct N { v: int, tags: [str], next: N? }
struct W { n: N, xs: [N] }
fn main() {
  var a = N { v: 1, tags: ["a"], next: some(N { v: 2, tags: ["b"], next: none }) }
  let b = a
  a.v = 10
  a.tags[0] = "z"
  print(b.v)
  print(b.tags)
  var w = W { n: a, xs: [a, b] }
  let w2 = w
  w.xs[1].tags[0] = "Q"
  w.n.tags.push("P")
  w.xs[0].v += 5
  print(w2.xs[1].tags)
  print(w2.n.tags)
  print(w2.xs[0].v)
  print(w.xs[1].tags)
  print(w.n.tags)
  print(w.xs[0].v)
  var t = (["x"], 3)
  let t2 = t
  t.0[0] = "y"
  t.1 += 1
  print(t2)
  print(t)
  var m = {"k": [N { v: 0, tags: [], next: none }]}
  let m2 = m
  m["k"][0].tags.push("hi")
  print(m2["k"][0].tags)
  print(m["k"][0].tags)
}
