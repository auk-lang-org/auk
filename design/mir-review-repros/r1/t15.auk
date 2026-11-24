struct P { a: str, b: str }
enum E { V(a: str, b: str), W }

fn take(a: str, b: str): str {
  let r = a
  r + b
}

fn lit(n: int): [str] {
  let s = "a" + "{n}"
  let xs = [s, if n > 0 { return [] } else { "y" }]
  xs
}
fn tup(n: int): int {
  let s = "a" + "{n}"
  let t = (s, if n > 0 { return 0 } else { "y" })
  t.0.len()
}
fn st(n: int): int {
  let s = "a" + "{n}"
  let p = P { a: s, b: if n > 0 { return 0 } else { "y" } }
  p.a.len()
}
fn vr(n: int): int {
  let s = "a" + "{n}"
  let p = V(s, if n > 0 { return 0 } else { "y" })
  if p is W { 1 } else { 2 }
}
fn cl(n: int): int {
  let s = "a" + "{n}"
  let r = take(s, if n > 0 { return 0 } else { "y" })
  r.len()
}
fn clo(n: int): int {
  let f = (a: str, b: str) => a.len() + b.len()
  let s = "a" + "{n}"
  f(s, if n > 0 { return 0 } else { "y" })
}
fn psh(n: int): int {
  var xs: [str] = []
  let s = "a" + "{n}"
  xs.push(if n > 0 { s } else { "y" })
  for i in 0..3 {
    let t = "q" + "{i}"
    xs.push(t + if i == 1 { continue } else { "y" })
  }
  xs.len()
}
fn asg(n: int): int {
  var xs = ["a"]
  let s = "a" + "{n}"
  var m: {str: str} = {}
  m[s] = if n > 0 { return 0 } else { "y" }
  xs.len()
}
fn main() {
  print(lit(1))
  print(tup(1))
  print(st(1))
  print(vr(1))
  print(cl(1))
  print(clo(1))
  print(psh(1))
  print(asg(1))
}
