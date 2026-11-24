enum In { A(s: str), B(s: str) }
enum Out { Foo(i: In), Bar(s: str) }

fn name(o: Out): str = match o {
  Foo((A(x) | B(x))) | Bar(x) => x
}


fn main() {
  print(name(Foo(A("a" + "1"))))
  print(name(Foo(B("b" + "2"))))
  print(name(Bar("c" + "3")))
}
