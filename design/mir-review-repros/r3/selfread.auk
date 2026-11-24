enum Tree { Leaf, Node(l: Tree, v: int, r: Tree) }
fn size(t: Tree): int = match t {
  Leaf => 0
  Node(l, _, r) => 1 + size(l) + size(r)
}
fn f(t: Tree): Tree = match t {
  Leaf => Leaf
  Node(l, x, r) => Node(r, size(t), l)
}
fn main() {
  print(f(Node(Node(Leaf, 1, Leaf), 2, Node(Leaf, 3, Leaf))))
}
