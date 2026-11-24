struct P { a: int, b: str }
enum Sh { Dot, Circle(float), Named(str, int) }
imprint T: (int, str) = (1, "a")
imprint M: {int: str} = {1: "one", 2: "two"}
imprint L: [(int, int)] = [(1, 2), (3, 4)]
imprint S: [Sh] = [Sh.Dot, Sh.Circle(2.5), Sh.Named("n", 3)]
imprint C: char = 'é'
imprint O: [int?] = [none, some(3)]
imprint R: [P?] = [none, some(P { a: 1, b: "x" })]
imprint F: [float] = [-0.0, 1.5]

fn main() {
  print(T)
  print(M)
  print(L)
  print(S)
  print(C)
  print(O)
  print(R)
  print(F)
  test2()
}
struct Q { name: str, kids: [Q], up: Q? }
enum E2 { A(int), B(x: int, y: str) }
imprint QQ: Q = Q { name: "r", kids: [Q { name: "k", kids: [], up: none }], up: some(Q { name: "u", kids: [], up: none }) }
imprint EE: [E2] = [E2.A(1), E2.B(2, "z")]
fn test2() {
  print(QQ)
  print(EE)
}
