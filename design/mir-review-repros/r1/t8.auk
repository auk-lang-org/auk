fn one(xs: [int], n: int): [int] {
  var v = xs
  v.push(n)
  v
}

pub fn hdr(xs: [int], n: int): [int]
  requires n >= 0
fn hdr(xs: [int], n: int): [int] {
  var v = xs
  v.push(n)
  v
}

fn two(xs: [int], 0): [int] = xs
fn two(ys: [int], n: int): [int] {
  var v = ys
  v.push(n)
  v
}

fn main() {
  var a = [1, 2, 3]
  for i in 0..100000 { a = one(a, i) }
  var b = [1, 2, 3]
  for i in 0..100000 { b = hdr(b, i) }
  var c = [1, 2, 3]
  for i in 1..100000 { c = two(c, i) }
  print(a.len() + b.len() + c.len())
}
