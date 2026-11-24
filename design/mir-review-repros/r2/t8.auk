struct L { v: int, rest: L?, tags: [str] }
struct B { inner: L }
fn main() {
  var a = L { v: 1, rest: none, tags: ["t"] }
  a.rest = some(a)
  let b = a
  a.rest = some(L { v: 7, rest: none, tags: [] })
  print(b.rest!.v)
  print(a.rest!.v)
  a.rest = some(a)
  print(a.rest!.rest!.v)
  var c = a
  c.v = 99
  print(a.v)
  var bb = B { inner: a }
  let bb2 = bb
  bb.inner.tags[0] = "changed"
  bb.inner.v = 5
  print(bb2.inner.tags)
  print(bb.inner.tags)
  print(bb2.inner.v)
}
