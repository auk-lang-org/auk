// A panic carried to a `catch` releases what the functions it leaves own (their landing
// pads), and what the runtime holds while it calls user code (a sort's copy and scratch): run
// with AUK_LEAK_CHECK=1, nothing is left. Through a user `cmp` called by the runtime's sort, a
// nested `catch`, a closure, a loop that was filling a list, and tasks.
struct Item { name: str, n: int }
fn cmp(a: Item, b: Item): int {
  if a.n == 3 { let _ = [a.name][7] }
  a.n - b.n
}
fn inner(xs: [str]): int {
  let joined = xs.join(",") + "!"
  let r = catch {
    let local = joined + "?"
    let _ = [local][9]
    1
  }
  match r {
    ok(v) => v
    err(_) => joined.len()
  }
}
fn apply(f: (int) => int, x: int): int {
  let s = "x" + "{x}"
  f(x) + s.len()
}
async fn work(n: int): int {
  let s = "task" + "{n}"
  let r = catch { [s][5].len() }
  match r {
    ok(v) => v
    err(_) => s.len()
  }
}
fn main() {
  var t = 0
  for i in 0..200 {
    let items = [Item { name: "a" + "1", n: 5 }, Item { name: "b" + "2", n: 3 }, Item { name: "c" + "3", n: 1 }]
    match catch items.sort() {
      ok(s) => t += s.len()
      err(_) => t += 100
    }
    t += inner(["p" + "q", "r" + "s"])
    let pre = "w" + "{i}"
    match catch apply(x => [pre][x].len(), 4) {
      ok(v) => t += v
      err(_) => t += 1
    }
    var acc: [str] = []
    match catch {
      for k in 0..10 {
        acc.push("k{k}")
        if k == 7 { let _ = acc[50] }
      }
      0
    } {
      ok(v) => t += v
      err(_) => t += acc.len()
    }
  }
  print(t)
  let tasks = [work(1), work(2)]
  print(await tasks[0] + await tasks[1])
}
