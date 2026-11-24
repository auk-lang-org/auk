fn app(xs: var [str], s: str): [str]
  requires s.len() > 0
  ensures xs.len() == old(xs).len() + 1
  ensures result.len() == old(xs.len() + 1)
{
  xs.push(s + "")
  xs
}

fn first([a, ..rest]: [str]): str
  ensures result == a
{ a }
fn first(_: [str]): str
  ensures result == ""
{ "" }

fn loopy(xs: [str], acc: str): str!
  ensures acc.len() >= 0
{
  if xs.len() == 0 { return acc }
  loopy(xs[1..xs.len()], acc + xs[0])
}

fn main() {
  var v = ["a" + "b"]
  let r = app(&v, "c" + "d")
  print(r)
  print(first(["x" + "y", "z"]))
  print(first([]))
  print(loopy(["a" + "1", "b"], "") else "e")
}
