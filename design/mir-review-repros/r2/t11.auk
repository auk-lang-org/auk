shape Bag { fn add(self, s: str): [str]
  fn tag(self, xs: [str], n: int): str }
struct A { items: [str] }
struct B { name: str }
fn add(a: A, s: str): [str] {
  var r = a.items
  r.push(s)
  r
}
fn tag(a: A, xs: [str], n: int): str = "{xs.len()}{n}"
fn add(b: B, s: str): [str] = [b.name]
fn tag(b: B, xs: [str], n: int): str = xs[0]
fn main() {
  let pre = "p" + "{1}"
  let bs: [any Bag] = [A { items: [pre] }, B { name: pre + "b" }]
  var list = [pre + "x", pre + "y"]
  for b in bs {
    print(b.add(pre + "z"))
    print(b.add(list[0]))
    print(b.tag(list, 3))
    print(b.tag([pre], list.len()))
  }
  let f = (s: str, xs: [str]) => xs.len() + s.len()
  print(f(list[1], list))
  print(f(pre + "q", [pre]))
}
