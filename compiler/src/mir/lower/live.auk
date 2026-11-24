/// Last-use analysis for moves (design/ownership-plan.md, sections 1 and 2): a backward
/// liveness pass over one body that finds the reads of a local after which nothing reads it
/// again, on any path. `lower` turns such a read into a move when the value is owned there
/// (`Lower.own`): no retain, and a zero left in the variable.
///
/// A read is a move site only if, besides being dead afterwards, it is the only mention of the
/// local in its statement (inner blocks' mentions count for the statement around them). The
/// owning happens before that statement ends, so the variable can't change between the read
/// and the move; and no earlier read in it is still waiting as a borrowed value (an
/// interpolation's parts, a tuple's elements are read only when the whole is built).
///
/// Conservative where evaluation order isn't plain left to right: a closure or `catch` body,
/// a `match` guard, a struct literal's base, an assignment target. Their names are live and
/// mentioned, and never moved. The root of a `for` loop's iterable is never moved inside the
/// loop, nor the root of a `match` scrutinee inside an arm that binds names (loop elements and
/// pattern bindings may borrow from it). (An `is` binds nothing: its scrutinee may move.)
///
/// Also finds the `match`es whose scrutinee, a local, can be taken apart and its cells reused
/// by an arm (section 6 of the plan): dead after the `match`, and mentioned nowhere else in the
/// statement but in arms that don't reuse it.

pub struct Live {
  t: typed.Tables,
  /// The reads that are last uses (by expression id).
  moves: {int: bool},
  /// Locals never moved.
  pinned: {int: bool},
  /// Locals mentioned later in the current statement.
  mentioned: {int: bool},
  /// How often each local is mentioned in the current statement (all of it).
  counts: {int: int},
  /// Live at the exit of each enclosing loop (`break`).
  brk: [{int: bool}],
  /// Live at the head of each enclosing loop (`continue`).
  cont: [{int: bool}],
  /// Per `match` (by id): which arms may reuse the scrutinee local.
  reuse: {int: [bool]},
}

/// What `analyze` finds in a body.
pub struct Plan {
  /// The reads that are last uses (by expression id).
  moves: {int: bool},
  /// Per `match` (by id): which arms may reuse its scrutinee, a local.
  reuse: {int: [bool]},
}

/// The last-use reads of a function body (`body`: its statements, or one expression).
pub fn analyze(t: typed.Tables, body: [ast.Expr]): Plan {
  var lv = Live { t, moves: {}, pinned: {}, mentioned: {}, counts: {}, brk: [], cont: [], reuse: {} }
  let _ = lv.stmts(body, nothing())
  var out: {int: bool} = {}
  for (id, m) in lv.moves {
    if m { out[id] = true }
  }
  Plan { moves: out, reuse: lv.reuse }
}

/// The local a place expression is rooted at (`t` for `t.a[i]`).
fn root_of(lv: var Live, e: ast.Expr): int? = match e.kind {
  Name(_) => lv.local_of(e)
  Field(x, _) | TupleField(x, _) | Index(x, _) | Slice(x, _, _, _) | Unwrap(x) | Ref(x) => lv.root_of(x)
  _ => none
}

fn local_of(lv: var Live, e: ast.Expr): int? = match lv.t.names.get(e.id) {
  some(Local(l)) => some(l)
  _ => none
}

fn nothing(): {int: bool} {
  let m: {int: bool} = {}
  m
}

fn union(a: {int: bool}, b: {int: bool}): {int: bool} {
  if b.len() == 0 { return a }
  var out = a
  for (k, _) in b { out[k] = true }
  out
}

fn without(a: {int: bool}, ks: [int]): {int: bool} {
  var out = a
  for k in ks { let _ = out.remove(k) }
  out
}

/// Every local read in `e`: live and mentioned, never moved.
fn mention_all(lv: var Live, e: ast.Expr, out: {int: bool}): {int: bool} {
  var all: [ast.Expr] = []
  visit.visit_expr(e, &all)
  var live = out
  for x in all {
    match x.kind {
      Name(_) => match lv.local_of(x) {
        some(l) => {
          live[l] = true
          lv.mentioned[l] = true
          lv.moves[x.id] = false
        }
        none => {}
      }
      _ => {}
    }
  }
  live
}

/// The locals a pattern binds.
fn bound(lv: var Live, p: ast.Pat, out: var [int]) {
  match lv.t.binds.get(p.id) {
    some(l) => out.push(l)
    none => {}
  }
  match p.kind {
    Tuple(ps) | Or(ps) => for q in ps { lv.bound(q, &out) }
    List(h, r, tl) => {
      for q in h { lv.bound(q, &out) }
      match r {
        some(rs) => match rs.pat {
          some(q) => lv.bound(q, &out)
          none => {}
        }
        none => {}
      }
      for q in tl { lv.bound(q, &out) }
    }
    Variant(_, args) => match args {
      some(ps) => for q in ps { lv.bound(q, &out) }
      none => {}
    }
    Struct(_, fs, _) => {
      for f in fs {
        match f.pat {
          some(q) => lv.bound(q, &out)
          none => {}
        }
      }
      // shorthand fields (`P { name, .. }`) bind locals of their own
      match lv.t.struct_pats.get(p.id) {
        some(sp) => for (_, l) in sp.fields {
          match l {
            some(l) => out.push(l)
            none => {}
          }
        }
        none => {}
      }
    }
    Map(es) => for (_, q) in es { lv.bound(q, &out) }
    StrPrefix(_, q) | Some(q) | Ok(q) | Err(q) => lv.bound(q, &out)
    _ => {}
  }
}

fn binds_of(lv: var Live, p: ast.Pat): [int] {
  var out: [int] = []
  lv.bound(p, &out)
  out
}

/// Statements in order; `out` is live after the last. Each starts a fresh statement for
/// `mentioned`; their mentions then count for the enclosing statement.
fn stmts(lv: var Live, ss: [ast.Expr], out: {int: bool}): {int: bool} {
  var live = out
  let outer = lv.mentioned
  var inner: {int: bool} = {}
  let outer_counts = lv.counts
  var i = ss.len() - 1
  while i >= 0 {
    lv.mentioned = {}
    lv.counts = lv.count_mentions(ss[i])
    live = lv.ex(ss[i], live)
    inner = union(inner, lv.mentioned)
    i -= 1
  }
  lv.mentioned = union(outer, inner)
  lv.counts = outer_counts
  live
}

/// How often each local is mentioned in `e` (shorthand struct fields too; not a plain
/// assignment's target).
fn count_mentions(lv: var Live, e: ast.Expr): {int: int} {
  var all: [ast.Expr] = []
  visit.visit_expr(e, &all)
  // a plain assignment's target is a store after its value, not a read waiting in it
  var stores: {int: bool} = {}
  for x in all {
    match x.kind {
      Assign(none, target, _) => if target.kind is ast.ExprKind.Name(_) { stores[target.id] = true }
      _ => {}
    }
  }
  var out: {int: int} = {}
  for x in all {
    match x.kind {
      Name(_) => if !stores.contains(x.id) {
        match lv.local_of(x) {
          some(l) => out[l] = (out.get(l) else 0) + 1
          none => {}
        }
      }
      // a shorthand field (`P { name }`) reads its local
      Struct(_, _, _) => match lv.t.struct_lits.get(x.id) {
        some(sl) => for (_, fv) in sl.fields {
          match fv {
            Local(l, _) => out[l] = (out.get(l) else 0) + 1
            _ => {}
          }
        }
        none => {}
      }
      _ => {}
    }
  }
  out
}

/// Expressions evaluated in order (`xs[0]` first).
fn seq(lv: var Live, xs: [ast.Expr], out: {int: bool}): {int: bool} {
  var live = out
  var i = xs.len() - 1
  while i >= 0 {
    live = lv.ex(xs[i], live)
    i -= 1
  }
  live
}

/// Two alternatives (`a` or `b`) that both continue with `out`.
fn alt(lv: var Live, a: ast.Expr, b: ast.Expr?, out: {int: bool}): {int: bool} {
  let after = lv.mentioned
  let la = lv.ex(a, out)
  let ma = lv.mentioned
  lv.mentioned = after
  let lb = match b {
    some(x) => lv.ex(x, out)
    none => out
  }
  lv.mentioned = union(ma, lv.mentioned)
  union(la, lb)
}

fn block_e(lv: var Live, b: ast.Block, out: {int: bool}): {int: bool} = lv.stmts(b.stmts, out)

/// A loop: `body` flows back to the head, which `cond` (if any) leaves for `out`. Iterates
/// until the live set at the head is stable; the last pass records the moves.
fn loop_(lv: var Live, cond: ast.Expr?, body: ast.Block, kill: [int], out: {int: bool}): {int: bool} {
  let after = lv.mentioned
  var head = out
  var rounds = 0
  loop {
    lv.mentioned = after
    lv.brk.push(out)
    lv.cont.push(head)
    let b_in = without(lv.block_e(body, head), kill)
    let h2 = match cond {
      some(c) => lv.ex(c, union(out, b_in))
      none => b_in
    }
    let _ = lv.brk.pop()
    let _ = lv.cont.pop()
    let next = union(head, h2)
    rounds += 1
    if next.len() == head.len() || rounds > 100 {
      head = next
      break
    }
    head = next
  }
  head
}

/// A read of local `l` (known by `id`): a last use when nothing after it reads it (and it may
/// move: `can`).
fn read(lv: var Live, l: int, id: int, can: bool, out: {int: bool}): {int: bool} {
  let only = (lv.counts.get(l) else 0) <= 1
  let last = can && only && !out.contains(l) && !lv.mentioned.contains(l) && !lv.pinned.contains(l)
  lv.moves[id] = last
  lv.mentioned[l] = true
  var live = out
  live[l] = true
  live
}

/// The id a shorthand field's read (field `k` in source order of struct literal `struct_id`)
/// goes by in `Plan.moves`: negative, never an expression's.
pub fn shorthand_id(struct_id: int, k: int): int = -(struct_id * 4096 + k) - 1

fn ex(lv: var Live, e: ast.Expr, out: {int: bool}): {int: bool} {
  match e.kind {
    Lit(_) | Hole | FieldSel(_) | Uninit => out
    Name(_) => match lv.local_of(e) {
      some(l) => lv.read(l, e.id, true, out)
      none => out
    }
    Measured(x, _) | Field(x, _) | TupleField(x, _) | Unary(_, x) | Unwrap(x) | Try(x) |
      Await(x) | AwaitAny(x) | Assert(x) | Peek(x) | TypeArgs(x, _) | Is(x, _) => lv.ex(x, out)
    // `&x`: changed in place, never moved
    Ref(x) => lv.mention_all(x, out)
    Interp(parts) => {
      var xs: [ast.Expr] = []
      for p in parts {
        match p {
          Expr(x, _) => xs.push(x)
          _ => {}
        }
      }
      lv.seq(xs, out)
    }
    Call(callee, args) => lv.seq([callee] + args, out)
    MethodCall(recv, _, args) => lv.seq([recv] + args, out)
    Pipe(lhs, callee, args) => lv.seq([lhs, callee] + args, out)
    Index(x, i) => lv.seq([x, i], out)
    Slice(x, lo, hi, _) => lv.seq([x, lo, hi], out)
    Range(lo, hi, _) => lv.seq([lo, hi], out)
    Binary(_, l, r) => lv.seq([l, r], out)
    OptChain(x, _, args) => match args {
      some(a) => lv.seq([x] + a, out)
      none => lv.ex(x, out)
    }
    List(xs) | Tuple(xs) => lv.seq(xs, out)
    Map(es) => {
      var xs: [ast.Expr] = []
      for (k, v) in es {
        xs.push(k)
        xs.push(v)
      }
      lv.seq(xs, out)
    }
    Struct(_, fields, base) => {
      var live = match base {
        some(b) => lv.mention_all(b, out)
        none => out
      }
      // the fields in source order; a shorthand one (`Point { x, y }`) reads its local, a read
      // known by `shorthand_id` (it has no expression of its own)
      let sl = lv.t.struct_lits.get(e.id) else {
        var xs: [ast.Expr] = []
        for f in fields {
          match f.value {
            some(v) => xs.push(v)
            none => {}
          }
        }
        return lv.seq(xs, live)
      }
      var k = sl.fields.len() - 1
      while k >= 0 {
        match sl.fields[k].1 {
          Expr(id) => for f in fields {
            match f.value {
              some(v) => if v.id == id { live = lv.ex(v, live) }
              none => {}
            }
          }
          Local(l, cs) => live = lv.read(l, shorthand_id(e.id, k), cs.len() == 0, live)
        }
        k -= 1
      }
      live
    }
    Else(x, arm) => {
      let a = lv.alt(arm.body, none, out)
      lv.ex(x, a)
    }
    // run elsewhere (a closure's code, a `catch`'s frame): what they read stays live
    Closure(_, _) | Catch(_) => lv.mention_all(e, out)
    If(c, th, els) => {
      let thx = ast.Expr { id: th.id, span: th.span, kind: ast.ExprKind.Block(th) }
      let a = lv.alt(thx, els, out)
      lv.ex(c, a)
    }
    Match(scrut, arms) => {
      let after = lv.mentioned
      var live = out
      var ms = after
      let root = lv.root_of(scrut)
      var arm_uses: [int] = []
      for a in arms {
        lv.mentioned = after
        // bindings may borrow from the scrutinee: its root stays put in their arm
        let binds = lv.binds_of(a.pat)
        var pin_here = false
        match root {
          some(r) => if binds.len() > 0 && !lv.pinned.contains(r) {
            lv.pinned[r] = true
            pin_here = true
          }
          none => {}
        }
        var l2 = lv.ex(a.body, out)
        match a.guard {
          some(g) => l2 = lv.mention_all(g, l2)
          none => {}
        }
        if pin_here {
          match root {
            some(r) => { let _ = lv.pinned.remove(r) }
            none => {}
          }
        }
        l2 = without(l2, binds)
        live = union(live, l2)
        ms = union(ms, lv.mentioned)
        var n = 0
        match root {
          some(r) => {
            n = lv.count_mentions(a.body).get(r) else 0
            match a.guard {
              some(g) => n += lv.count_mentions(g).get(r) else 0
              none => {}
            }
          }
          none => {}
        }
        arm_uses.push(n)
      }
      lv.mentioned = ms
      // reuse: the scrutinee is a local, dead after the `match`, and its other mentions in
      // the statement are all in arms (which then don't reuse it)
      match (scrut.kind, root) {
        (Name(_), some(r)) => {
          let in_arms = arm_uses.sum()
          if !out.contains(r) && !lv.pinned.contains(r) && (lv.counts.get(r) else 0) == 1 + in_arms {
            lv.reuse[e.id] = arm_uses.map(n => n == 0)
          } else {
            let _ = lv.reuse.remove(e.id)
          }
        }
        _ => {}
      }
      // a `match` borrows its scrutinee: never a move
      let before = lv.ex(scrut, live)
      if scrut.kind is ast.ExprKind.Name(_) { lv.moves[scrut.id] = false }
      before
    }
    Loop(body) => lv.loop_(none, body, [], out)
    While(c, body) => lv.loop_(some(c), body, [], out)
    For(idx, pat, iter, body) => {
      var kill = lv.binds_of(pat)
      match idx {
        some(p) => kill = kill + lv.binds_of(p)
        none => {}
      }
      // the loop's elements may borrow from its iterable: its root stays put in the body (the
      // loop holds a value of its own, so after the loop it may move)
      let root = lv.root_of(iter)
      var pin_here = false
      match root {
        some(r) => if !lv.pinned.contains(r) {
          lv.pinned[r] = true
          pin_here = true
        }
        none => {}
      }
      let head = lv.loop_(none, body, kill, out)
      if pin_here {
        match root {
          some(r) => { let _ = lv.pinned.remove(r) }
          none => {}
        }
      }
      lv.ex(iter, union(head, out))
    }
    Block(b) => lv.block_e(b, out)
    Let(_, pat, _, value, els) => {
      let after = without(out, lv.binds_of(pat))
      let live = match els {
        some(arm) => lv.alt(arm.body, none, after)
        none => after
      }
      lv.ex(value, live)
    }
    Assign(op, target, value) => match (op, target.kind) {
      (none, Name(_)) => match lv.local_of(target) {
        some(l) => {
          // the store comes after the value (and any move in it)
          let live = lv.ex(value, without(out, [l]))
          lv.mentioned[l] = true
          live
        }
        none => lv.ex(value, out)
      }
      _ => {
        let live = lv.mention_all(target, out)
        lv.ex(value, live)
      }
    }
    Return(v) => match v {
      some(x) => lv.ex(x, nothing())
      none => nothing()
    }
    Break(v) => {
      let target = match lv.brk.last() {
        some(b) => b
        none => nothing()
      }
      match v {
        some(x) => lv.ex(x, target)
        none => target
      }
    }
    Continue => match lv.cont.last() {
      some(c) => c
      none => nothing()
    }
  }
}
