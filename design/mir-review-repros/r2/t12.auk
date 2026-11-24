struct F { x: float }
fn main() {
  let z = 0.0
  let a = z / z
  print(a == a)
  print(a != a)
  print((a, 1) == (a, 1))
  print((a, 1) != (a, 1))
  print(F { x: a } == F { x: a })
  print([a] == [a])
  print((a, 1) < (1.0, 1))
  print((a, 1) > (1.0, 1))
  print((a, 1) >= (1.0, 1))
  print(some(a) == some(a))
}
