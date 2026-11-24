fn eat(s: [int]): int = s.len()
fn two(a: [int], n: int): int = a.len() + n

fn main() {
  var x = [1, 2, 3]
  x.push(4)
  let s = "{x} {if true { eat(x) } else { 0 }}"
  print(s)
  var z = [1, 2, 3]
  z.push(5)
  let r = two(z, {
    let y = z
    eat(y)
  })
  print(r)
  var w = [1, 2]
  w.push(3)
  let q = w[0] + {
    let y = w
    eat(y)
  }
  print(q)
  var m = [7, 8]
  m.push(9)
  let k = m.len() + (if true {
    let y = m
    eat(y)
  } else { 0 })
  print(k)
}
