enum Tree { Leaf, Node(Tree, (str, int), Tree), Fun((int) => int, str) }
enum T2 { L, N(T2, (str, int), T2) }
struct User { name: str, boss: User?, tags: [str] }
struct A { b: B?, s: str }
struct B { a: A?, t: str }
struct W { u: User }

fn mk(n: int): T2 = if n == 0 { T2.L } else { T2.N(mk(n - 1), ("x{n}", n), mk(n - 1)) }

fn sum(t: Tree): int = match t {
  Leaf => 0
  Node(l, (s, n), r) => sum(l) + n + s.len() + sum(r)
  Fun(f, s) => f(s.len())
}

fn main() {
  let s = "cap{1}"
  let t = Tree.Node(Tree.Leaf, ("y", 1), Tree.Fun(x => x + s.len(), "abc"))
  print(sum(t))
  var u = User { name: "a{2}", boss: some(User { name: "b{3}", boss: none, tags: ["t{4}"] }), tags: [] }
  var u2 = u
  u2.boss = some(User { name: "c{5}", boss: u.boss, tags: [] })
  u2.name = "n"
  print(u.boss!.name)
  print(u2.boss!.boss!.name)
  var w = W { u: u2 }
  w.u.name = "w"
  print(u2.name)
  let a = A { b: some(B { a: some(A { b: none, s: "q{1}" }), t: "r{2}" }), s: "z{3}" }
  print(a.b!.a!.s)
  print(mk(2) == mk(2))
  var m: {T2: int} = {}
  m[mk(2)] = 1
  m[mk(2)] = 2
  print(m.len())
  print(mk(1))
}
