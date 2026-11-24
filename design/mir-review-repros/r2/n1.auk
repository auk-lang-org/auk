fn keep(saved: var [[int]], a: [[int]]): int {
  saved = a
  0
}
fn reset(a: var [[str]]): int {
  a = [["new"]]
  0
}
fn push(p: var [int], b: int) {
  p.push(b)
}
fn clr(a: var [[int]]): int {
  a = [[7]]
  3
}
fn g(a: int, z: var int, b: int): int {
  z = a + b
  a
}
fn main() {
  // places: indexes run before the containers are read
  var a = [[1, 2], [3]]
  var saved: [[int]] = []
  a[0][keep(&saved, a)] = 99
  a[1][keep(&saved, a)] += 50
  print("{a} {saved}")
  var w = [["x", "y"], ["z"]]
  w[0][reset(&w)] = "w"
  print(w)
  var i = 0
  var y = 5
  var m = [10, 20]
  m[{
    i = 1
    i
  }] = y + {
    y = 6
    0
  }
  print("{m} {i}")
  // `&` arguments: the element after the later arguments
  var b = [[1], [2]]
  push(&b[0], clr(&b))
  var c = [[1], [2]]
  var j = 0
  push(&c[j], {
    j = 1
    c = [[5], [6]]
    9
  })
  var n = 1
  var z = 0
  let r = g(n, &z, {
    n = 5
    1
  })
  print("{b} {c} {r} {z}")
  // operators, indexing, map literals, closures, ranges and slices
  var x = 1
  let e1 = x == {
    x = 2
    2
  }
  var s = "a"
  let e2 = s + {
    s = "zz"
    "b"
  }
  var xs = [1, 2, 3]
  let e3 = xs[{
    xs = [7, 8, 9]
    0
  }]
  var k = "k"
  let e4 = { k: {
    k = "q"
    1
  } }
  print("{e1} {e2} {e3} {e4}")
  let pre = "A" + "{1}"
  var cl = (v: int) => "{pre}{v}"
  let e5 = cl({
    cl = (v: int) => "B{v}"
    1
  })
  var lo = 1
  var rs: [int] = []
  for q in lo..{
    lo = 3
    4
  } {
    rs.push(q)
  }
  var lo2 = 0
  let rl = lo2..{
    lo2 = 2
    3
  }
  var cs = ['a', 'b', 'c', 'd']
  var from = 1
  let sl = cs[from..{
    from = 0
    cs = ['x']
    3
  }]
  var ds = ['a', 'b', 'c', 'd']
  var from2 = 1
  let st = str(ds[from2..{
    from2 = 0
    ds = ['x']
    3
  }])
  print("{e5} {rs} {rl} {sl} {st}")
  // NaN inside tuples, structs, options and enums is unordered, as on its own
  let nan = 0.0 / 0.0
  print("{(nan, 1) < (1.0, 1)} {(nan, 1) <= (1.0, 1)} {(nan, 1) > (1.0, 1)} {(nan, 1) >= (1.0, 1)}")
  print("{(nan, 1) >= (nan, 1)} {(1.0, nan) < (2.0, nan)} {(1.0, 2) < (1.0, 3)} {(2.0, 1) >= (1.0, 9)}")
  print("{((1, nan), 2) > ((1, 0.5), 2)} {((1, 0.5), nan) < ((1, 0.7), nan)} {[(nan, 1)] < [(1.0, 1)]}")
}
