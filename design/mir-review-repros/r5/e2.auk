enum E { Bad(int), Worse }
fn show(e: E): str = "oops"

fn f(x: int): int!E = if x > 1 { fail(E.Worse) } else if x > 0 { fail(E.Bad(x)) } else { 1 }

fn main() {
  let a = f(1)
  let b = f(2)
  print(a == b)
  print(E.Bad(1) == E.Worse)
}
