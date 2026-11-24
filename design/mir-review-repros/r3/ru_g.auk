enum L { Nil, Cons(h: str, t: L) }
fn len(x: L): int = match x {
  Nil => 0
  Cons(_, t) => 1 + len(t)
}
fn e5(x: L, ok: bool): L = match x {
  Nil => Nil
  Cons(h, t) => {
    let y = Cons(h + "p", {
      let _ = [1][if ok { 0 } else { 5 }]
      t
    })
    y
  }
}
fn mk(n: int): L = if n == 0 { Nil } else { Cons("s{n}", mk(n - 1)) }
fn main() {
  let a = mk(3)
  let c2 = catch { len(e5(a, false)) } else -1
  print(c2)
  print(len(a))
}
