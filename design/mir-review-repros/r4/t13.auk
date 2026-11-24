struct P { name: str, xs: [int] }
fn mk(a: str): P {
  let name = a + "!"
  let xs = [1, 2]
  P { name, xs }
}
fn mk2(a: str): P {
  let name = a + "!"
  let xs = [1, 2]
  P { name: name, xs: xs }
}
fn main() { print(mk("a").name + mk2("b").name) }
