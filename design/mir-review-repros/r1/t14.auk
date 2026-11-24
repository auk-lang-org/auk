fn go(acc: [int], 0): [int] = acc
fn go(acc: [int], n: int): [int] {
  var a = acc
  a.push(n)
  go(a, n - 1)
}

fn go1(acc: [int], n: int): [int] {
  if n == 0 { return acc }
  var a = acc
  a.push(n)
  go1(a, n - 1)
}

fn main() {
  print(go([], 20000).len())
}
