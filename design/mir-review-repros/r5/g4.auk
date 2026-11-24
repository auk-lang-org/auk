let BIG: [int] = (0..2000000).map(x => x * 2)
let BAD: int = [1, 2][5]

fn unused(): int = BAD + BIG.len()

fn main() {
  print("hi")
}
