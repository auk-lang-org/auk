enum E { Bad(int), Worse }
struct S { n: int }
fn show(s: S): str = "same"

fn f(x: int): int!E = if x > 0 { fail(E.Bad(x)) } else { 1 }

fn main() {
  let a = f(1)
  let b = f(2)
  print(a)
  print(b)
  print(a == b)
  print(S { n: 1 } == S { n: 2 })
}
