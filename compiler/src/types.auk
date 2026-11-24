/// Types, type definitions and the inference engine (src/types.rs): unification with snapshots.
///
/// A `Ty` is a plain tree. Nominal types (structs, enums and the opaque runtime types `Err` and
/// `net.Conn`) are `Named(DefId, args)`, indexing `Defs.types`. Type parameters (explicit
/// `<A: Show>` or implicit shape names used as types, `fn top(xs: [Ord])`) are `Param(ParamId)`
/// into `Defs.params`. During checking, unknown types are inference variables `Var(n)` owned by
/// an `Infer`; the checker resolves every type it records, so the typed program (typed.rs) never
/// contains a `Var`.
///
/// Rust's `DefId`, `ShapeId`, `ParamId` and `ModId` are `int`s here, and a unit of measure
/// (`Units`) is its canonical list `[(str, int)]` (units.auk). `walk` with a closure that
/// collects becomes `any_ty` (every use in Rust asks "is there a node that ...").

pub enum Ty {
  Int,
  Float,
  Bool,
  Char,
  Str,
  /// The type of `return`, `break`, `continue`, `fail(..)`, a panic or a loop without `break`:
  /// it converts to every type.
  Never,
  List(t: Ty),
  Map(k: Ty, v: Ty),
  /// `(A, B)`; the empty tuple is `()`, the unit type.
  Tuple(ts: [Ty]),
  /// `T?`
  Opt(t: Ty),
  /// `T!` (the error is the core `Err` type) or `T!E` (a user error enum).
  Res(t: Ty, e: Ty),
  /// A struct, enum or opaque runtime type, with its type arguments.
  Named(d: int, args: [Ty]),
  /// A type parameter of the enclosing generic function or type.
  Param(p: int),
  /// `any S`: a value of any type that fits shape `S`, dispatched through a vtable.
  Any(s: int),
  /// The type of a closure: `(A, B) => R`.
  Fn(ps: [Ty], r: Ty),
  /// The value of an un-awaited `async fn` call: a running task that yields `T`.
  Task(t: Ty),
  /// `float<m/s>`, `int<px>`: `Int` or `Float` with a non-empty unit of measure. Checked
  /// only: `erase_units` turns it back into the plain number type before codegen.
  Measured(t: Ty, u: [(str, int)]),
  /// `var T`: a `var` parameter of a function type (only there, as a parameter of `Fn`): the
  /// closure gets the caller's variable by reference.
  Mut(t: Ty),
  /// An inference variable (only during checking).
  Var(v: int),
  /// The type of an expression that already produced a diagnostic; it unifies with anything so
  /// one mistake doesn't cascade.
  Error,
  // ---- the runtime's dialect (docs/lowlevel.md), only in the runtime package ----
  /// A fixed-width number: `i8` ... `u64`, `isize`, `usize` (wrapping arithmetic), `f32`.
  Fixed(k: Fx),
  /// `raw.Ptr<T>`: an address, not reference counted, may be null.
  Ptr(t: Ty),
  /// `raw.Fn<(A) => R>`: a C function pointer.
  CFn(ps: [Ty], r: Ty),
  /// `[T; N]`: a C array (`n` is -1 for a flexible array member `[T; ..]`).
  Array(t: Ty, n: int),
}

/// The fixed-width number types of the runtime's dialect.
pub enum Fx { I8, I16, I32, I64, U8, U16, U32, U64, Isize, Usize, F32 }

/// Every fixed-width type by name.
pub let FIXED: [(str, Fx)] = [
  ("i8", Fx.I8),
  ("i16", Fx.I16),
  ("i32", Fx.I32),
  ("i64", Fx.I64),
  ("u8", Fx.U8),
  ("u16", Fx.U16),
  ("u32", Fx.U32),
  ("u64", Fx.U64),
  ("isize", Fx.Isize),
  ("usize", Fx.Usize),
  ("f32", Fx.F32),
]

pub fn fx_name(k: Fx): str = match k {
  I8 => "i8"
  I16 => "i16"
  I32 => "i32"
  I64 => "i64"
  U8 => "u8"
  U16 => "u16"
  U32 => "u32"
  U64 => "u64"
  Isize => "isize"
  Usize => "usize"
  F32 => "f32"
}

pub fn fx_of(name: str): Fx? = match FIXED.find(p => p.0 == name) {
  some(p) => some(p.1)
  none => none
}

/// The width in bits.
pub fn fx_bits(k: Fx): int = match k {
  I8 | U8 => 8
  I16 | U16 => 16
  I32 | U32 | F32 => 32
  _ => 64
}

pub fn fx_signed(k: Fx): bool = match k {
  I8 | I16 | I32 | I64 | Isize => true
  _ => false
}

/// A fixed-width integer type?
pub fn is_fixed_int(t: Ty): bool = match t {
  Fixed(k) => k != Fx.F32
  _ => false
}

/// A scalar of the runtime's dialect (compared and copied as one machine value)?
pub fn is_raw_scalar(t: Ty): bool = match t {
  Fixed(_) | Ptr(_) | CFn(_, _) => true
  _ => false
}

pub fn unit(): Ty = Ty.Tuple([])

pub fn is_unit(t: Ty): bool = match t {
  Tuple(ts) => ts.len() == 0
  _ => false
}

pub fn list(t: Ty): Ty = Ty.List(t)

pub fn opt(t: Ty): Ty = Ty.Opt(t)

pub fn res(t: Ty, e: Ty): Ty = Ty.Res(t, e)

pub fn map(k: Ty, v: Ty): Ty = Ty.Map(k, v)

pub fn func(ps: [Ty], r: Ty): Ty = Ty.Fn(ps, r)

/// `base` with unit `u` (just `base` when `u` is dimensionless).
pub fn measured(base: Ty, u: [(str, int)]): Ty {
  let b = match base {
    Measured(b, _) => b
    b => b
  }
  if units.is_none(u) { b } else { Ty.Measured(b, u) }
}

/// The unit of a number type (dimensionless for anything without one).
pub fn units_of(t: Ty): [(str, int)] = match t {
  Measured(_, u) => u
  _ => []
}

/// The type without its unit at the top (`float<m>` -> `float`).
pub fn base(t: Ty): Ty = match t {
  Measured(b, _) => b
  t => t
}

/// Every unit of measure removed, deeply (`[float<m>]` -> `[float]`).
pub fn erase_units(t: Ty): Ty = map_ty(t, x => match x {
  Measured(b, _) => b
  x => x
})

pub fn has_units(t: Ty): bool = any_ty(t, x => x is Ty.Measured(_, _))

/// Does the type mention a type parameter?
pub fn has_params(t: Ty): bool = any_ty(t, x => x is Ty.Param(_))

pub fn has_vars(t: Ty): bool = any_ty(t, x => x is Ty.Var(_))

pub fn has_error(t: Ty): bool = any_ty(t, x => x is Ty.Error)

/// Is `pred` true of this type or any type inside it? (Rust's `walk` with a flag.)
pub fn any_ty(t: Ty, pred: (Ty) => bool): bool {
  if pred(t) { return true }
  // `children(t)` without building the list (the checker asks this of every type it records)
  match t {
    List(x) | Opt(x) | Task(x) | Measured(x, _) | Mut(x) | Ptr(x) | Array(x, _) => any_ty(x, pred)
    Map(a, b) | Res(a, b) => any_ty(a, pred) || any_ty(b, pred)
    Tuple(ts) | Named(_, ts) => any_all(ts, pred)
    Fn(ps, r) | CFn(ps, r) => any_all(ps, pred) || any_ty(r, pred)
    _ => false
  }
}

fn any_all(ts: [Ty], pred: (Ty) => bool): bool {
  for x in ts {
    if any_ty(x, pred) { return true }
  }
  false
}

pub fn children(t: Ty): [Ty] = match t {
  List(x) | Opt(x) | Task(x) | Measured(x, _) | Mut(x) | Ptr(x) | Array(x, _) => [x]
  Map(a, b) | Res(a, b) => [a, b]
  Tuple(ts) | Named(_, ts) => ts
  Fn(ps, r) | CFn(ps, r) => ps + [r]
  _ => []
}

/// Rebuild the type bottom-up through `f` (applied to every node after its children).
pub fn map_ty(t: Ty, f: (Ty) => Ty): Ty {
  let t2 = match t {
    List(x) => Ty.List(map_ty(x, f))
    Opt(x) => Ty.Opt(map_ty(x, f))
    Task(x) => Ty.Task(map_ty(x, f))
    Mut(x) => Ty.Mut(map_ty(x, f))
    Measured(x, u) => Ty.Measured(map_ty(x, f), u)
    Map(a, b) => Ty.Map(map_ty(a, f), map_ty(b, f))
    Res(a, b) => Ty.Res(map_ty(a, f), map_ty(b, f))
    Tuple(ts) => Ty.Tuple(ts.map(x => map_ty(x, f)))
    Named(d, ts) => Ty.Named(d, ts.map(x => map_ty(x, f)))
    Fn(ps, r) => Ty.Fn(ps.map(x => map_ty(x, f)), map_ty(r, f))
    Ptr(x) => Ty.Ptr(map_ty(x, f))
    Array(x, n) => Ty.Array(map_ty(x, f), n)
    CFn(ps, r) => Ty.CFn(ps.map(x => map_ty(x, f)), map_ty(r, f))
    t => t
  }
  f(t2)
}

/// Replace type parameters per `s`.
pub fn subst(t: Ty, s: {int: Ty}): Ty {
  if s.len() == 0 { return t }
  map_ty(t, x => match x {
    Param(p) => s.get(p) else Ty.Param(p)
    x => x
  })
}

/// A struct, enum or opaque type definition.
pub struct TypeDef {
  name: str,
  module: int,
  public: bool,
  doc: str?,
  /// Type parameters (`struct Set<T>`).
  params: [int],
  kind: TypeDefKind,
  span: diag.Span,
  node: int,
}

pub enum TypeDefKind {
  Struct(fields: [FieldDef]),
  Enum(variants: [VariantDef]),
  /// A runtime type declared with `extern type` in the prelude (`Err` is `AukErr *`,
  /// `net.Conn` is `AukConn *`).
  Opaque(c_type: str),
}

pub struct FieldDef {
  name: str,
  ty: Ty,
  /// Readable from other modules: the struct is `pub` and the field's type mentions no
  /// private type of the struct's module.
  public: bool,
  span: diag.Span,
}

pub struct VariantDef {
  name: str,
  /// Field names (`Circle(r: float)`) are optional (`Wrap(int)`).
  fields: [(str?, Ty)],
  span: diag.Span,
  node: int,
}

/// `shape Area { fn area(self): float }`. `self_param` stands for the fitting type (`Self`).
pub struct ShapeDef {
  name: str,
  module: int,
  public: bool,
  self_param: int,
  methods: [ShapeMethod],
  /// One of the built-in shapes, whose automatic instances the compiler derives.
  builtin: Builtin?,
  span: diag.Span,
}

pub struct ShapeMethod {
  name: str,
  /// Every parameter, `self` included (as `Param(self_param)`).
  params: [Ty],
  ret: Ty,
}

pub enum Builtin { Show, Ord, Eq, Data, Hash }

pub struct TypeParam {
  name: str,
  bounds: [int],
  /// An implicit parameter created for a shape name used as a type (`fn f(x: Show)`).
  implicit: bool,
}

/// Every definition, indexed by `DefId`, `ShapeId` and `ParamId`.
pub struct Defs {
  types: [TypeDef],
  shapes: [ShapeDef],
  params: [TypeParam],
  /// `raw struct` (1) and `raw union` (2) definitions, by id (docs/lowlevel.md).
  raw: {int: int},
}

pub fn new_defs(): Defs = Defs { types: [], shapes: [], params: [], raw: {} }

/// Is `d` a `raw struct` or `raw union`?
pub fn is_raw_def(defs: Defs, d: int): bool = defs.raw.contains(d)

pub fn is_union(defs: Defs, d: int): bool = defs.raw.get(d) == some(2)

pub fn fields(defs: Defs, d: int): [FieldDef] = match defs.types[d].kind {
  Struct(fields) => fields
  _ => []
}

pub fn variants(defs: Defs, d: int): [VariantDef] = match defs.types[d].kind {
  Enum(variants) => variants
  _ => []
}

pub fn is_enum(defs: Defs, d: int): bool = defs.types[d].kind is TypeDefKind.Enum(_)

pub fn is_struct(defs: Defs, d: int): bool = defs.types[d].kind is TypeDefKind.Struct(_)

/// The substitution from a type definition's parameters to `args`.
pub fn subst_of(defs: Defs, d: int, args: [Ty]): {int: Ty} {
  var s: {int: Ty} = {}
  for (p, a) in defs.types[d].params.zip(args) { s[p] = a }
  s
}

/// Source-like rendering: `[int]`, `{str: Todo}`, `Resp!`, `any Show`, `(int) => str`.
pub fn show(defs: Defs, t: Ty): str {
  var out: [str] = []
  fmt(defs, t, &out)
  out.join("")
}

fn fmt(defs: Defs, t: Ty, out: var [str]) {
  match t {
    Int => out.push("int")
    Float => out.push("float")
    Bool => out.push("bool")
    Char => out.push("char")
    Str => out.push("str")
    Never => out.push("never")
    List(x) => {
      out.push("[")
      fmt(defs, x, &out)
      out.push("]")
    }
    Map(k, v) => {
      out.push("{{")
      fmt(defs, k, &out)
      out.push(": ")
      fmt(defs, v, &out)
      out.push("}}")
    }
    Tuple(ts) => {
      out.push("(")
      for i, x in ts {
        if i > 0 { out.push(", ") }
        fmt(defs, x, &out)
      }
      out.push(")")
    }
    Opt(x) => {
      fmt_inner(defs, x, &out)
      out.push("?")
    }
    Res(x, e) => {
      fmt_inner(defs, x, &out)
      out.push("!")
      if !is_err(defs, e) { fmt(defs, e, &out) }
    }
    Named(d, args) => {
      out.push(defs.types[d].name)
      if args.len() > 0 {
        out.push("<")
        for i, x in args {
          if i > 0 { out.push(", ") }
          fmt(defs, x, &out)
        }
        out.push(">")
      }
    }
    Param(p) => out.push(defs.params[p].name)
    Any(s) => out.push("any {defs.shapes[s].name}")
    Fn(ps, r) => {
      out.push("(")
      for i, x in ps {
        if i > 0 { out.push(", ") }
        fmt(defs, x, &out)
      }
      out.push(") => ")
      fmt(defs, r, &out)
    }
    Task(x) => {
      out.push("Task<")
      fmt(defs, x, &out)
      out.push(">")
    }
    Measured(x, u) => {
      fmt(defs, x, &out)
      out.push("<{units.text(u)}>")
    }
    Mut(x) => {
      out.push("var ")
      fmt(defs, x, &out)
    }
    Var(_) => out.push("_")
    Error => out.push("{{error}}")
    Fixed(k) => out.push(fx_name(k))
    Ptr(x) => {
      out.push("raw.Ptr<")
      fmt(defs, x, &out)
      out.push(">")
    }
    CFn(ps, r) => {
      out.push("raw.Fn<")
      fmt(defs, Ty.Fn(ps, r), &out)
      out.push(">")
    }
    Array(x, n) => {
      out.push("[")
      fmt(defs, x, &out)
      out.push(if n < 0 { "; ..]" } else { "; {n}]" })
    }
  }
}

/// `T?` and `T!` bind tighter than `=>` but a closure type inside needs parentheses.
fn fmt_inner(defs: Defs, t: Ty, out: var [str]) {
  if t is Ty.Fn(_, _) {
    out.push("(")
    fmt(defs, t, &out)
    out.push(")")
  } else {
    fmt(defs, t, &out)
  }
}

/// Is `t` the core `Err` type?
pub fn is_err(defs: Defs, t: Ty): bool = match t {
  Named(d, _) => defs.types[d].name == "Err" && defs.types[d].kind is TypeDefKind.Opaque(_)
  _ => false
}

/// Inference variables with a trail, so a tentative unification can be undone.
pub struct Infer { vars: [Ty?], trail: [int] }

pub fn new_infer(): Infer = Infer { vars: [], trail: [] }

pub fn fresh(inf: var Infer): Ty {
  inf.vars.push(none)
  Ty.Var(inf.vars.len() - 1)
}

pub fn snapshot(inf: Infer): int = inf.trail.len()

pub fn rollback(inf: var Infer, snap: int) {
  while inf.trail.len() > snap {
    let v = inf.trail.pop() else 0
    inf.vars[v] = none
  }
}

/// Follow bound variables at the top only.
pub fn shallow(inf: Infer, t: Ty): Ty {
  var t2 = t
  loop {
    match t2 {
      Var(v) => match inf.vars[v] {
        some(b) => t2 = b
        none => return t2
      }
      _ => return t2
    }
  }
}

/// Substitute every bound variable, deeply.
pub fn resolve(inf: Infer, t: Ty): Ty {
  // most types have no variable: keep them as they are instead of rebuilding them
  if !has_vars(t) { return t }
  map_ty(t, x => match x {
    Var(v) => match inf.vars[v] {
      some(b) => resolve(inf, b)
      none => Ty.Var(v)
    }
    x => x
  })
}

fn bind(inf: var Infer, v: int, t: Ty) {
  inf.vars[v] = t
  inf.trail.push(v)
}

fn occurs(inf: Infer, v: int, t: Ty): bool = any_ty(resolve(inf, t), x => x == Ty.Var(v))

/// Make `a` and `b` equal. `Never` and `Error` are compatible with anything (and bind
/// nothing). On failure some variables may already be bound: callers that want an
/// all-or-nothing attempt use `try_unify`.
pub fn unify(inf: var Infer, a: Ty, b: Ty): bool {
  let a2 = shallow(inf, a)
  let b2 = shallow(inf, b)
  match (a2, b2) {
    (Error, _) | (_, Error) | (Never, _) | (_, Never) => true
    (Var(x), Var(y)) when x == y => true
    // `var T` is only a function type's parameter: no type variable stands for it
    (Var(_), Mut(_)) | (Mut(_), Var(_)) => false
    (Var(x), t) | (t, Var(x)) => {
      if occurs(inf, x, t) { return false }
      bind(&inf, x, t)
      true
    }
    (List(x), List(y)) | (Opt(x), Opt(y)) | (Task(x), Task(y)) | (Mut(x), Mut(y)) | (Ptr(x), Ptr(y)) =>
      unify(&inf, x, y)
    (Array(x, n), Array(y, k)) => n == k && unify(&inf, x, y)
    (CFn(p1, r1), CFn(p2, r2)) =>
      p1.len() == p2.len() && unify_all(&inf, p1, p2) && unify(&inf, r1, r2)
    (Measured(x, u), Measured(y, v)) => u == v && unify(&inf, x, y)
    (Map(a1, b1), Map(a2, b2)) | (Res(a1, b1), Res(a2, b2)) =>
      unify(&inf, a1, a2) && unify(&inf, b1, b2)
    (Tuple(xs), Tuple(ys)) => xs.len() == ys.len() && unify_all(&inf, xs, ys)
    (Named(d1, xs), Named(d2, ys)) => d1 == d2 && xs.len() == ys.len() && unify_all(&inf, xs, ys)
    (Fn(p1, r1), Fn(p2, r2)) =>
      p1.len() == p2.len() && unify_all(&inf, p1, p2) && unify(&inf, r1, r2)
    // the runtime's dialect: `int` is `i64` (each keeps its arithmetic: `int` checks overflow,
    // `i64` wraps); only the runtime package can name `i64`
    (Int, Fixed(Fx.I64)) | (Fixed(Fx.I64), Int) => true
    (x, y) => x == y
  }
}

/// `xs.iter().zip(ys).all(|(x, y)| self.unify(x, y))`: stops at the first failure.
fn unify_all(inf: var Infer, xs: [Ty], ys: [Ty]): bool {
  for i, x in xs {
    if !unify(&inf, x, ys[i]) { return false }
  }
  true
}

/// Unify, or leave every variable as it was.
pub fn try_unify(inf: var Infer, a: Ty, b: Ty): bool {
  let snap = snapshot(inf)
  if unify(&inf, a, b) {
    true
  } else {
    rollback(&inf, snap)
    false
  }
}

/// Could `a` and `b` unify? Binds nothing.
pub fn can_unify(inf: var Infer, a: Ty, b: Ty): bool {
  let snap = snapshot(inf)
  let ok = unify(&inf, a, b)
  rollback(&inf, snap)
  ok
}

test "unify and rollback" {
  var inf = new_infer()
  let a = fresh(&inf)
  let b = fresh(&inf)
  assert unify(&inf, list(a), list(Ty.Int))
  assert resolve(inf, a) == Ty.Int
  let snap = snapshot(inf)
  assert unify(&inf, b, Ty.Str)
  rollback(&inf, snap)
  assert resolve(inf, b) == b
  assert !try_unify(&inf, Ty.Tuple([b, Ty.Int]), Ty.Tuple([Ty.Str, Ty.Bool]))
  // a failed try_unify binds nothing
  assert resolve(inf, b) == b
  // occurs check
  assert !unify(&inf, b, list(b))
  assert unify(&inf, Ty.Never, Ty.Str)
}

test "show types" {
  let d = new_defs()
  assert show(d, map(Ty.Str, list(opt(Ty.Int)))) == "{{str: [int?]}}"
  assert show(d, func([Ty.Int], Ty.Bool)) == "(int) => bool"
  assert show(d, unit()) == "()"
  assert show(d, Ty.Measured(Ty.Float, [("m", 1), ("s", -2)])) == "float<m/s^2>"
}

/// Rust's derived `Ord` on `Ty` (variant order, then fields left to right), for the ordered
/// sets and maps of types (`types_used`). Also makes `Ty` fit `Ord`.
pub fn cmp(a: Ty, b: Ty): int {
  let ra = rank(a)
  let rb = rank(b)
  if ra != rb { return if ra < rb { -1 } else { 1 } }
  match (a, b) {
    (List(x), List(y)) | (Opt(x), Opt(y)) | (Task(x), Task(y)) | (Mut(x), Mut(y)) | (Ptr(x), Ptr(y)) => cmp(x, y)
    (Fixed(x), Fixed(y)) => cmp_int(fx_rank(x), fx_rank(y))
    (Array(x, n), Array(y, k)) => {
      let c = cmp(x, y)
      if c != 0 { c } else { cmp_int(n, k) }
    }
    (CFn(p1, r1), CFn(p2, r2)) => {
      let c = cmp_all(p1, p2)
      if c != 0 { c } else { cmp(r1, r2) }
    }
    (Map(a1, b1), Map(a2, b2)) | (Res(a1, b1), Res(a2, b2)) => {
      let c = cmp(a1, a2)
      if c != 0 { c } else { cmp(b1, b2) }
    }
    (Tuple(xs), Tuple(ys)) => cmp_all(xs, ys)
    (Named(d1, xs), Named(d2, ys)) => if d1 != d2 { cmp_int(d1, d2) } else { cmp_all(xs, ys) }
    (Param(x), Param(y)) | (Any(x), Any(y)) | (Var(x), Var(y)) => cmp_int(x, y)
    (Fn(p1, r1), Fn(p2, r2)) => {
      let c = cmp_all(p1, p2)
      if c != 0 { c } else { cmp(r1, r2) }
    }
    (Measured(x, u), Measured(y, v)) => {
      let c = cmp(x, y)
      if c != 0 { return c }
      for i, p in u {
        if i >= v.len() { return 1 }
        let q = v[i]
        if p.0 != q.0 { return if p.0 < q.0 { -1 } else { 1 } }
        if p.1 != q.1 { return cmp_int(p.1, q.1) }
      }
      if u.len() < v.len() { -1 } else { 0 }
    }
    _ => 0
  }
}

fn cmp_int(a: int, b: int): int = if a < b { -1 } else if a > b { 1 } else { 0 }

fn cmp_all(xs: [Ty], ys: [Ty]): int {
  for i, x in xs {
    if i >= ys.len() { return 1 }
    let c = cmp(x, ys[i])
    if c != 0 { return c }
  }
  if xs.len() < ys.len() { -1 } else { 0 }
}

fn rank(t: Ty): int = match t {
  Int => 0
  Float => 1
  Bool => 2
  Char => 3
  Str => 4
  Never => 5
  List(_) => 6
  Map(_, _) => 7
  Tuple(_) => 8
  Opt(_) => 9
  Res(_, _) => 10
  Named(_, _) => 11
  Param(_) => 12
  Any(_) => 13
  Fn(_, _) => 14
  Task(_) => 15
  Measured(_, _) => 16
  Mut(_) => 17
  Var(_) => 18
  Error => 19
  Fixed(_) => 20
  Ptr(_) => 21
  CFn(_, _) => 22
  Array(_, _) => 23
}

fn fx_rank(k: Fx): int = FIXED.find_index(p => p.1 == k) else 0
