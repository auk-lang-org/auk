struct P { name: str, xs: [int] }

fn keep(p: P): [P] {
  var out: [P] = []
  out.push(p)
  out
}

fn f(p: P): int = match p {
  P { name, .. } => {
    let all = keep(p)
    print("name={name} n={all.len()}")
    name.len()
  }
}

fn main() {
  let a = P { name: "al" + "ice", xs: [1, 2] }
  print(f(a))
  let b = P { name: "bo" + "b", xs: [3] }
  let r = match b {
    P { name, xs } => {
      let moved = keep(b)
      "{name} {xs} {moved.len()}"
    }
  }
  print(r)
}
