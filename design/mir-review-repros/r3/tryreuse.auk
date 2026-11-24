enum Tree { Leaf, Node(l: Tree, v: int, r: Tree) }
fn h(ok: bool): int! {
  if ok { return 1 }
  fail("no")
}
fn t6(t: Tree, ok: bool): Tree! {
  let r = match t {
    Leaf => Leaf
    Node(l, x, r) => Node(r, x, {
      let q = h(ok)?
      l
    })
  }
  r
}
fn main() {
  let t = Node(Node(Leaf, 1, Leaf), 2, Node(Leaf, 3, Leaf))
  print(t6(t, true))
  print(t6(Node(Node(Leaf, 1, Leaf), 2, Node(Leaf, 3, Leaf)), false) is err(_))
}
