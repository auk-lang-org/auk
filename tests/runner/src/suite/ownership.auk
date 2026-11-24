/// Ownership at a value's last use (design/ownership-plan.md): loops that take a value out of a
/// list or map, change it and put it back change it in place. Each program runs under
/// `AUK_STATS`, which prints the copy-on-write copies at exit, and the leak check.

pub fn tests(): [t.Test] uses env, fs, ffi, time = [
  t.test("take_and_put_back_changes_in_place", take_and_put_back_changes_in_place),
  t.test("take_and_put_back_falls_back_when_unsafe", take_and_put_back_falls_back_when_unsafe),
  t.test("a_caught_panic_leaves_a_var_parameter_valid", a_caught_panic_leaves_a_var_parameter_valid),
  t.test("a_local_moves_at_its_last_use", a_local_moves_at_its_last_use),
  t.test("moves_keep_every_result", moves_keep_every_result),
  t.test("a_consumed_parameter_is_passed_owned", a_consumed_parameter_is_passed_owned),
  t.test("closures_own_their_arguments", closures_own_their_arguments),
  t.test("calls_through_any_own_their_arguments", calls_through_any_own_their_arguments),
  t.test("a_caught_panic_releases_what_it_left", a_caught_panic_releases_what_it_left),
]

fn scratch(name: str): str uses env, fs, ffi = t.scratch("ownership/{name}")

/// `auk run` of `src` with the copy count on: (stdout, copies).
fn run_counted(name: str, src: str, leak_check: bool): (str, int) uses env, fs, ffi, time {
  let d = scratch(name)
  let f = paths.join(d, "main.auk")
  t.write(f, src)
  var c = t.auk().args(["run", f]).setenv("AUK_STATS", "1")
  c = if leak_check { c.setenv("AUK_LEAK_CHECK", "1") } else { c.unsetenv("AUK_LEAK_CHECK") }
  let o = c.output()
  t.check(o.success(), o.describe())
  var copies = -1
  for l in o.stderr.lines() {
    if l.starts_with("auk: ") && l.ends_with(" copy-on-write copies") {
      copies = int.parse(l.split(" ")[1]) else -1
    }
  }
  t.check(copies >= 0, "no copy count in stderr:\n{o.stderr}")
  (o.stdout, copies)
}

/// `var xs = m.get(k) else d`, `xs[i]`, on locals and `var` parameters: no copies however many
/// times the loop runs.
fn take_and_put_back_changes_in_place() uses env, fs, ffi, time {
  let (out, copies) = run_counted("in_place", r"""
      fn add(m: var {str: [int]}, k: str, v: int) {
        var xs = m.get(k) else []
        xs.push(v)
        m[k] = xs
      }
      fn add_at(chans: var [[int]], c: int, v: int) {
        var ch = chans[c]
        ch.push(v)
        chans[c] = ch
      }
      fn main() {
        var m: {int: [int]} = {}
        for i in 0..2000 {
          let k = i % 4
          var xs = m.get(k) else []
          xs.push(i)
          m[k] = xs
        }
        print(m[0].len() + m[3].len())
        var s: {str: [int]} = {}
        for i in 0..2000 { add(&s, "k{i % 3}", i) }
        print(s["k0"].len() + s["k1"].len() + s["k2"].len())
        var chans: [[int]] = [[], []]
        for i in 0..2000 { add_at(&chans, i % 2, i) }
        print(chans[0].len() + chans[1].len())
        var q: {int: [int]} = {}
        var a = q.get(5) else [7]
        a.push(8)
        q[5] = a
        print(q)
      }
      """, true)
  t.eq(out, "1000\n2000\n2000\n" + r"{5: [7, 8]}" + "\n", "")
  t.eq("{copies}", "0", "copy-on-write copies")
}

/// A read of the container in between, or another `var` parameter that may be the same
/// variable (as the container, or as a variable of the index): the element is copied as
/// before, and the results are the same.
fn take_and_put_back_falls_back_when_unsafe() uses env, fs, ffi, time {
  let (out, copies) = run_counted("unsafe", r"""
      fn two(a: var {int: [int]}, b: var {int: [int]}) {
        var xs = a.get(0) else []
        let bl = b.get(0) else [-1]
        xs.push(bl.len())
        a[0] = xs
      }
      fn at(k: var int, j: var int) {
        var items = ["a" + "1", "b" + "2", "c" + "3"]
        var g = items[k]
        g += "!"
        j += 1
        items[k] = g
        print(items)
      }
      fn main() {
        var x = 0
        at(&x, &x)
        var r: {int: [int]} = {1: [1]}
        var b = r.get(1) else []
        b.push(r[1].len())
        r[1] = b
        print(r)
        var al: {int: [int]} = {0: [1, 2]}
        two(&al, &al)
        print(al)
      }
      """, true)
  t.eq(out, r"""["a1", "a1!", "c3"]""" + "\n" + r"{1: [1, 1]}" + "\n" + r"{0: [1, 2, 2]}" + "\n", "")
  t.eq("{copies}", "3", "copy-on-write copies")
}

/// A panic between the take and the put, caught by the caller: its variable holds a valid value
/// (unspecified: here the empty list the take left), which it can go on changing; and the
/// unwinding releases what `boom` held (leak check on).
fn a_caught_panic_leaves_a_var_parameter_valid() uses env, fs, ffi, time {
  let (out, _) = run_counted("panic", r"""
      fn boom(m: var {int: [int]}, k: int) {
        var xs = m.get(k) else []
        xs.push(99)
        if xs.len() > 1 {
          let z: [int] = []
          print(z[3])
        }
        m[k] = xs
      }
      fn main() {
        var p: {int: [int]} = {0: [1]}
        let res = catch boom(&p, 0)
        print(res is err(_))
        p[0].push(5)
        print(p[0].len() <= 3)
      }
      """, true)
  t.eq(out, "true\ntrue\n", "")
}

/// `var w = v; w.push(i); v = w`: `v` is dead after the copy, so it moves into `w` and the
/// push is in place.
fn a_local_moves_at_its_last_use() uses env, fs, ffi, time {
  let (out, copies) = run_counted("last_use", r"""
      fn main() {
        var v: [int] = []
        for i in 0..2000 {
          var w = v
          w.push(i)
          v = w
        }
        var s = ""
        for i in 0..2000 {
          var t = s
          t += "x"
          s = t
        }
        var kept: [[int]] = []
        var u: [int] = []
        for i in 0..3 {
          var w = u
          w.push(i)
          kept.push(u)
          u = w
        }
        print("{v.len()} {s.len()} {kept} {u}")
      }
      """, true)
  t.eq(out, "2000 2000 [[], [0], [0, 1]] [0, 1, 2]\n", "")
  // 3 in the last loop (`u` is still read after `w` takes it, so each push copies) and 1 for
  // the first append to the literal `""` (immortal)
  t.eq("{copies}", "4", "copy-on-write copies")
}

/// tests/fixtures/moves.auk (loops, branches, matches, closures, `catch`, shadowing, tail
/// calls), owned_params.auk (direct calls, function values, recursion, clauses) and reuse.auk
/// (arms that reuse a matched value's boxes, shared or not) and leaves.auk (shared boxes of variants
/// without fields): the same output with and without
/// moves, and nothing leaks.
fn moves_keep_every_result() uses env, fs, ffi, time {
  for name in ["moves", "owned_params", "reuse", "leaves"] {
    let f = t.abs("tests/fixtures/{name}.auk")
    let a = t.auk().args(["run", f]).setenv("AUK_LEAK_CHECK", "1").output()
    t.check(a.success(), a.describe())
    let b = t.auk().args(["run", f]).setenv("AUK_LEAK_CHECK", "1").setenv("AUK_NO_MOVES", "1").output()
    t.check(b.success(), b.describe())
    t.eq(a.stdout, b.stdout, "{name}: with moves vs AUK_NO_MOVES=1")
  }
}

/// tests/fixtures/unwind.auk: a panic carried to a `catch` releases what the frames it leaves
/// owned (landing pads) and what the runtime held for them; nothing leaks, run or built, with
/// moves or without.
fn a_caught_panic_releases_what_it_left() uses env, fs, ffi, time {
  let f = t.abs("tests/fixtures/unwind.auk")
  let want = "23000\n10\n"
  let a = t.auk().args(["run", f]).setenv("AUK_LEAK_CHECK", "1").output()
  t.check(a.success(), a.describe())
  t.eq(a.stdout, want, "auk run")
  let b = t.auk().args(["run", f]).setenv("AUK_LEAK_CHECK", "1").setenv("AUK_NO_MOVES", "1").output()
  t.check(b.success(), b.describe())
  t.eq(b.stdout, want, "auk run, AUK_NO_MOVES=1")
  let exe = paths.join(scratch("unwind"), "unwind")
  let c = t.auk().args(["build", f, "-o", exe]).output()
  t.check(c.success(), c.describe())
  let r = cmd.new(exe).setenv("AUK_LEAK_CHECK", "1").output()
  t.check(r.success(), r.describe())
  t.eq(r.stdout, want, "built")
}

/// `v = add(v, i)` where `add` copies its parameter into a variable and pushes: `v` is dead
/// after the call, so it moves into `add`, which owns it, and the push is in place. The same
/// with a header (`requires`) and in a second clause.
fn a_consumed_parameter_is_passed_owned() uses env, fs, ffi, time {
  let (out, copies) = run_counted("owned_param", r"""
      fn add(xs: [int], x: int): [int] {
        var ys = xs
        ys.push(x)
        ys
      }
      pub fn hdr(xs: [int], x: int): [int]
        requires x >= 0
      fn hdr(xs: [int], x: int): [int] {
        var ys = xs
        ys.push(x)
        ys
      }
      fn two(xs: [int], 0): [int] = xs
      fn two(zs: [int], x: int): [int] {
        var ys = zs
        ys.push(x)
        ys
      }
      fn main() {
        var v: [int] = []
        for i in 0..2000 { v = add(v, i) }
        let kept = v
        let w = add(kept, -1)
        var h: [int] = []
        for i in 0..2000 { h = hdr(h, i) }
        var c: [int] = []
        for i in 1..2001 { c = two(c, i) }
        print("{v.len()} {w.len()} {kept.len()} {h.len()} {c.len()}")
      }
      """, true)
  // one copy: `kept` is still read after it's passed
  t.eq(out, "2000 2001 2000 2000 2000\n", "")
  t.eq("{copies}", "1", "copy-on-write copies")
}

/// A closure owns its arguments: `reduce`'s accumulator and a value threaded through a lambda
/// move in and out of it, so the pushes and appends are in place.
fn closures_own_their_arguments() uses env, fs, ffi, time {
  let (out, copies) = run_counted("closures", r"""
      fn main() {
        let out = (0..2000).reduce([], (acc, x) => {
          var a = acc
          a.push(x)
          a
        })
        let f = (s: str, n: int) => {
          var t = s
          t += "{n}"
          t
        }
        var s = ""
        for i in 0..2000 { s = f(s, i % 10) }
        let names = ["a", "b"].map(w => w + "!")
        print("{out.len()} {s.len()} {names}")
      }
      """, true)
  t.eq(out, "2000 2000 " + r"""["a!", "b!"]""" + "\n", "")
  // the first append to the literal `""` (immortal)
  t.eq("{copies}", "1", "copy-on-write copies")
}

/// A call through `any S` owns its arguments after the receiver, as a closure call does: a list
/// threaded through a method that consumes it is pushed in place; one that only reads it gets
/// it released after the call.
fn calls_through_any_own_their_arguments() uses env, fs, ffi, time {
  let (out, copies) = run_counted("any", r"""
      shape Grow { fn grow(self, xs: [int], x: int): [int] }
      struct Pusher { k: int }
      struct Keeper { k: int }
      fn grow(p: Pusher, xs: [int], x: int): [int] {
        var ys = xs
        ys.push(x * p.k)
        ys
      }
      fn grow(k: Keeper, xs: [int], x: int): [int] = [xs.len() + k.k]
      fn main() {
        let gs: [any Grow] = [Pusher { k: 1 }, Keeper { k: 100 }]
        var v: [int] = []
        for i in 0..2000 { v = gs[0].grow(v, i) }
        let kept = v
        let w = gs[0].grow(kept, -1)
        let z = gs[1].grow(kept, 5)
        print("{v.len()} {w.len()} {kept.len()} {z}")
      }
      """, true)
  t.eq(out, "2000 2001 2000 [2100]\n", "")
  // one: `kept` is still read after it's passed
  t.eq("{copies}", "1", "copy-on-write copies")
}
