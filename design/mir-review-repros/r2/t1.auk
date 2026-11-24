fn main() {
  var x = 1
  let b = x == {
    x = 2
    2
  }
  print(b)
  var y = 1
  let c = y + {
    y = 10
    1
  }
  print(c)
  var s = "a"
  let t = s + {
    s = "zz"
    "b"
  }
  print(t)
  var xs = [1, 2, 3]
  let e = xs[{
    xs = [7, 8, 9]
    0
  }]
  print(e)
  var w = "abc"
  w += w
  print(w)
  var l = [1, 2]
  l += l
  print(l)
  var k = "k"
  let m = { k: {
    k = "q"
    1
  } }
  print(m)
}
