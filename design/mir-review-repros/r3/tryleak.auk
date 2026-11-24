enum List { Nil, Cons(h: str, t: List) }
struct P { a: str, b: str }
fn h(ok: bool): str! {
  if ok { return "y" + "z" }
  fail("no")
}
fn take(a: str, b: str): str = a + b
fn t1(s: str): P! = P { a: s + "x", b: h(false)? }
fn t2(s: str): [str]! = [s + "x", h(false)?]
fn t3(s: str): str! = take(s + "x", h(false)?)
fn t4(xs: List): List! = match xs {
  Nil => Nil
  Cons(hd, tl) => Cons(hd + "!", {
    let q = h(false)?
    tl
  })
}
fn t5(s: str): (str, str)! = (s + "x", h(false)?)
fn main() {
  let s = "a" + "b"
  print(t1(s) is err(_))
  print(t2(s) is err(_))
  print(t3(s) is err(_))
  print(t4(Cons(s, Cons(s, Nil))) is err(_))
  print(t5(s) is err(_))
}
