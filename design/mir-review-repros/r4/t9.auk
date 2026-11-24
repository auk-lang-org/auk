enum T { Leaf, Node(l: T, v: str, r: T) }

fn swap(t: T): T = match t {
  Node(l, v, r) => Node(r, v, l)
  _ => t
}
fn dupl(t: T): T = match t {
  Node(l, v, r) => Node(l, v + "!", l)
  _ => t
}
fn rot(t: T): T = match t {
  Node(l, v, r) => Node(swap(r), v, swap(l))
  _ => t
}
fn nest(t: T): T = match t {
  Node(l, v, r) => Node(Node(l, v, Leaf), v, r)
  _ => t
}
fn show(t: T): str = match t {
  Leaf => "."
  Node(l, v, r) => "({show(l)} {v} {show(r)})"
}
fn mk(): T = Node(Node(Leaf, "a" + "", Leaf), "b" + "", Node(Leaf, "c" + "", Node(Leaf, "d" + "", Leaf)))

fn main() {
  print(show(swap(mk())))
  print(show(dupl(mk())))
  print(show(rot(mk())))
  print(show(nest(mk())))
  let t = mk()
  let u = swap(t)
  print(show(t))
  print(show(u))
  let w = dupl(u)
  print(show(u))
  print(show(w))
}
