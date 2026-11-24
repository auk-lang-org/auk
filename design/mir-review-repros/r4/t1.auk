fn eat(s: [int]): int = s.len()

fn main() {
  var x = [1, 2, 3]
  x.push(4)
  let t = (x, {
    let y = x
    eat(y)
  })
  print(t)
  var a = "he" + "llo"
  a = a + "!"
  let u = [a, {
    let b = a
    b + "?"
  }]
  print(u)
}
