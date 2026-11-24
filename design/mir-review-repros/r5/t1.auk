enum Tree { Leaf, Node(l: Tree, v: str, r: Tree), F(f: (int) => int) }
struct U { name: str, boss: U?, t: Tree }

fn mk(n: int): Tree = if n == 0 { Tree.Leaf } else { Tree.Node(mk(n - 1), "v{n}", mk(n - 1)) }

fn total(t: Tree): int = match t {
  Leaf => 0
  Node(l, v, r) => total(l) + v.len() + total(r)
  F(f) => f(1)
}

async fn work(t: Tree, u: U, xs: [Tree?]): int {
  var n = total(t) + u.name.len() + total(u.t)
  for x in xs {
    match x {
      some(y) => n += total(y)
      none => {}
    }
  }
  n
}

fn main() {
  let s = "cap{3}"
  let t = Tree.Node(mk(3), "x", Tree.F(x => x + s.len()))
  let u = U { name: "n{1}", boss: some(U { name: "b", boss: none, t: mk(1) }), t: mk(2) }
  let r = await work(t, u, [some(mk(2)), none, some(t)])
  print(r)
  let rs = await [1, 2, 3].map(i => work(mk(i), u, []))
  print(rs)
}
