enum Tree { Leaf, Node(l: Tree, v: int, r: Tree) }
fn swap(t: Tree): Tree = match t {
  Node(l, x, r) => Node(r, x, l)
  _ => t
}
fn main() {
  let t = Node(Node(Leaf, 1, Leaf), 2, Leaf)
  print(swap(t))
}
