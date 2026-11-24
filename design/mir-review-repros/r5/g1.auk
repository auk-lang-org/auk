let A: str = "a" + b_of()
let B: str = "b" + a_of()

fn a_of(): str = A
fn b_of(): str = B

fn main() {
  print(A)
  print(B)
}
