fn take(xs: [int]): [int] {
  var ys = xs
  ys.push(0)
  ys
}

fn main() {
  var a = [1, 2]
  a.push(3)
  let f = (n: int) => {
    let b = a
    take(b).len() + n
  }
  print(f(1))
  print(f(2))
  let s = "x" + "y"
  let g = () => {
    let t = s
    t + "!"
  }
  print(g())
  print(g())
  var xs: [() => str] = []
  for i in 0..3 {
    let w = "w{i}"
    xs.push(() => {
      let u = w
      u
    })
  }
  for h in xs { print(h()) }
  for h in xs { print(h()) }
}
