struct P { name: str, xs: [int] }

fn keep(p: P): [P] {
  var out: [P] = []
  out.push(p)
  out
}

fn first(p: P): int = match p {
  P { xs, .. } => {
    let all = keep(p)
    xs[0] + all.len()
  }
}

fn main() {
  print(first(P { name: "a", xs: [41, 2] }))
}
