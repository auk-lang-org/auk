enum Color { Red, Crimson, Blue, Rgb(int) }

fn eq(a: Color, b: Color): bool = match (a, b) {
  (Red, Crimson) | (Crimson, Red) => true
  (Rgb(x), Rgb(y)) => x / 10 == y / 10
  _ => a.tag() == b.tag()
}

fn tag(c: Color): int = match c {
  Red => 0
  Crimson => 1
  Blue => 2
  Rgb(_) => 3
}

fn main() {
  let c = Color.Crimson
  print(c == Color.Red)
  print(Color.Red == c)
  let d = Color.Rgb(11)
  print(d == Color.Rgb(12))
  print(eq(c, Color.Red))
  print([Color.Crimson].contains(Color.Red))
}
