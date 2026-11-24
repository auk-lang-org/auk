fn grow(xs: [int], v: int): [int]
  ensures result.len() == xs.len() + 1
  ensures old(xs.len()) + 1 == result.len()
{
  var ys = xs
  ys.push(v)
  ys
}

fn wrap(s: str): str
  ensures result.len() > s.len()
{ s + "!" }

fn main() {
  var a = [1, 2]
  a.push(3)
  let b = grow(a, 4)
  print(b)
  let c = grow(b, 5)
  print(c)
  var s = "a" + "b"
  s = wrap(s)
  print(s)
}
