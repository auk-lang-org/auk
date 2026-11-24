/// Postgres values in text format, to and from core `Value`, chosen by type OID. Pure.
///
/// Decoding (`decode`): booleans, integers and floats become `Bool`, `Int` and `Float`; `json`
/// and `jsonb` are parsed; `bytea` becomes a `List` of byte `Int`s; arrays become `List`s;
/// everything else (`numeric`, dates and times, `uuid`, `interval`, ...) stays `Str`, exactly as
/// the server wrote it. `alt` gives the second reading a typed decode falls back to: `numeric` as
/// `Int` or `Float`, and dates and times as the field maps of `datetime.Date`, `Time` and
/// `DateTime`.
///
/// Encoding (`encode`) uses the parameter type the server inferred for each `$n`, so a `List`
/// becomes an array literal, or `\x...` hex for `bytea`, and a `Map` becomes JSON.

// ---- type OIDs ----

pub let BOOL = 16
pub let BYTEA = 17
pub let CHAR = 18
pub let NAME = 19
pub let INT8 = 20
pub let INT2 = 21
pub let INT4 = 23
pub let TEXT = 25
pub let OID = 26
pub let XID = 28
pub let CID = 29
pub let JSON = 114
pub let FLOAT4 = 700
pub let FLOAT8 = 701
pub let UNKNOWN = 705
pub let BPCHAR = 1042
pub let VARCHAR = 1043
pub let DATE = 1082
pub let TIME = 1083
pub let TIMESTAMP = 1114
pub let TIMESTAMPTZ = 1184
pub let INTERVAL = 1186
pub let TIMETZ = 1266
pub let NUMERIC = 1700
pub let UUID = 2950
pub let JSONB = 3802

/// Array type OID -> element type OID, for the built-in types.
let ARRAYS: {int: int} = {
  1000: 16,
  1001: 17,
  1002: 18,
  1003: 19,
  1005: 21,
  1007: 23,
  1009: 25,
  1014: 1042,
  1015: 1043,
  1016: 20,
  1021: 700,
  1022: 701,
  1028: 26,
  1115: 1114,
  1182: 1082,
  1183: 1083,
  1185: 1184,
  1187: 1186,
  1231: 1700,
  1270: 1266,
  2951: 2950,
  199: 114,
  3807: 3802,
  1041: 869,
  651: 650,
  791: 790,
  143: 142,
  1040: 829,
  2211: 2205,
}

/// The element type of an array type, or none for a type that isn't a known array.
pub fn elem(oid: int): int? = ARRAYS.get(oid)

/// The name of a type OID, for messages.
pub fn name(oid: int): str = match oid {
  16 => "bool"
  17 => "bytea"
  20 => "int8"
  21 => "int2"
  23 => "int4"
  25 => "text"
  26 => "oid"
  114 => "json"
  700 => "float4"
  701 => "float8"
  1042 => "bpchar"
  1043 => "varchar"
  1082 => "date"
  1083 => "time"
  1114 => "timestamp"
  1184 => "timestamptz"
  1186 => "interval"
  1700 => "numeric"
  2950 => "uuid"
  3802 => "jsonb"
  _ => match elem(oid) {
    some(e) => name(e) + "[]"
    none => "oid {oid}"
  }
}

fn is_int(oid: int): bool =
  oid == INT2 || oid == INT4 || oid == INT8 || oid == OID || oid == XID || oid == CID

fn is_json(oid: int): bool = oid == JSON || oid == JSONB

// ---- decoding ----

/// The value of a column of type `oid` written as `text`.
pub fn decode(oid: int, text: str): Value {
  if oid == TEXT || oid == VARCHAR || oid == BPCHAR || oid == NAME { return Str(text) }
  if is_int(oid) { return Value.Int(int.parse(text) else return Str(text)) }
  if oid == BOOL { return Bool(text == "t") }
  if oid == FLOAT8 || oid == FLOAT4 { return Value.Float(float.parse(text) else return Str(text)) }
  if is_json(oid) { return json.parse(text) else Str(text) }
  if oid == BYTEA { return bytea(text) else Str(text) }
  match elem(oid) {
    some(e) => parse_array(text, e) else Str(text)
    none => Str(text)
  }
}

/// `\x0a1b` (the hex format, the default since 9.0) or the old escape format, as byte `Int`s.
pub fn bytea(text: str): Value! {
  if text.starts_with("\\x") {
    let bs = encoding.from_hex(text[2..text.len()]) else fail("bad bytea hex")
    return List(bs.map(b => Value.Int(b)))
  }
  // escape format: printable bytes as themselves, \\ for a backslash, \ooo octal otherwise
  let bs = text.bytes()
  var out: [Value] = []
  var i = 0
  while i < bs.len() {
    if bs[i] == 92 {
      if i + 1 < bs.len() && bs[i + 1] == 92 {
        out.push(Int(92))
        i += 2
      } else if i + 3 < bs.len() {
        let o = (bs[i + 1] - 48) * 64 + (bs[i + 2] - 48) * 8 + (bs[i + 3] - 48)
        out.push(Int(o))
        i += 4
      } else {
        fail("bad bytea escape")
      }
    } else {
      out.push(Int(bs[i]))
      i += 1
    }
  }
  List(out)
}

/// An array in Postgres's text format (`{1,2,NULL}`, `{{"a b",c},{d,e}}`, `[0:1]={1,2}`) with
/// elements of type `elem`.
pub fn parse_array(text: str, elem: int): Value! {
  let cs = text.chars()
  var i = 0
  if cs.len() > 0 && cs[0] == '[' {
    // explicit bounds: skip to the '='
    while i < cs.len() && cs[i] != '=' { i += 1 }
    i += 1
  }
  let v = array_at(cs, &i, elem)?
  if i != cs.len() { fail("trailing text after array") }
  v
}

fn array_at(cs: [char], i: var int, elem: int): Value! {
  if i >= cs.len() || cs[i] != '{' { fail("expected {{") }
  i += 1
  var items: [Value] = []
  if i < cs.len() && cs[i] == '}' {
    i += 1
    return List(items)
  }
  loop {
    if i >= cs.len() { fail("unterminated array") }
    let c = cs[i]
    if c == '{' {
      items.push(array_at(cs, &i, elem)?)
    } else if c == '"' {
      i += 1
      var s: [char] = []
      loop {
        if i >= cs.len() { fail("unterminated quoted element") }
        let d = cs[i]
        if d == '\\' && i + 1 < cs.len() {
          s.push(cs[i + 1])
          i += 2
        } else if d == '"' {
          i += 1
          break
        } else {
          s.push(d)
          i += 1
        }
      }
      items.push(decode(elem, str(s)))
    } else {
      var s: [char] = []
      while i < cs.len() && cs[i] != ',' && cs[i] != '}' {
        if cs[i] == '\\' && i + 1 < cs.len() { i += 1 }
        s.push(cs[i])
        i += 1
      }
      let t = str(s).trim()
      items.push(if t == "NULL" { Null } else { decode(elem, t) })
    }
    if i >= cs.len() { fail("unterminated array") }
    if cs[i] == ',' {
      i += 1
    } else if cs[i] == '}' {
      i += 1
      break
    } else {
      fail("unexpected {cs[i]} in array")
    }
  }
  List(items)
}

// ---- the alternative reading, for typed decoding ----

/// What a typed decode tries when `v` (a column of type `oid`) doesn't fit as it is: `numeric`
/// as a number, `date` as `{year, month, day}`, `time` as `{hour, minute, second, ms}`, and
/// `timestamp`/`timestamptz` as `{ms, offset_min}` (the fields of `datetime`'s types). none
/// when there is nothing else to try.
pub fn alt(oid: int, v: Value): Value? {
  match v {
    Str(s) => {
      if oid == NUMERIC { return number(s) }
      if oid == DATE { return date_value(s) }
      if oid == TIME { return time_value(s) }
      if oid == TIMESTAMP || oid == TIMESTAMPTZ { return timestamp_value(s) }
      none
    }
    List(xs) => {
      let e = elem(oid) else return none
      if !(e == NUMERIC || e == DATE || e == TIME || e == TIMESTAMP || e == TIMESTAMPTZ) {
        return none
      }
      some(List(xs.map(x => alt(e, x) else x)))
    }
    _ => none
  }
}

/// A numeric's text as an `Int` when it is integral and fits, else a `Float`.
pub fn number(s: str): Value? {
  if !s.contains('.') && !s.contains('e') && !s.contains('E') {
    match int.parse(s) {
      ok(n) => return some(Value.Int(n))
      err(_) => ()
    }
  }
  let f = float.parse(s) else return none
  some(Value.Float(f))
}

fn digits(s: str): int? = match int.parse(s) {
  ok(n) => some(n)
  err(_) => none
}

/// `2024-03-05` as `{year, month, day}`.
fn date_value(s: str): Value? {
  let (y, m, d) = ymd(s)?
  some(Map({"year": Int(y), "month": Int(m), "day": Int(d)}))
}

fn ymd(s: str): (int, int, int)? {
  let [y, m, d] = s.split("-") else return none
  some((digits(y)?, digits(m)?, digits(d)?))
}

/// `13:04:05.123456` as (hour, minute, second, ms); the fraction is truncated to milliseconds.
fn hms(s: str): (int, int, int, int)? {
  let [h, m, sec] = s.split(":") else return none
  var whole = sec
  var ms = 0
  match sec.find(".") {
    some(dot) => {
      whole = sec[0..dot]
      let frac = (sec[dot + 1..sec.len()] + "000")[0..3]
      ms = digits(frac)?
    }
    none => ()
  }
  some((digits(h)?, digits(m)?, digits(whole)?, ms))
}

fn time_value(s: str): Value? {
  let (h, m, sec, ms) = hms(s)?
  some(Map({"hour": Int(h), "minute": Int(m), "second": Int(sec), "ms": Int(ms)}))
}

/// `2024-03-05 13:04:05.123+05:30` (timestamptz) or without the offset (timestamp, read as UTC)
/// as `{ms, offset_min}`: milliseconds since the Unix epoch, and the offset it was written in.
fn timestamp_value(s: str): Value? {
  let [d, t] = s.split(" ") else return none
  let (y, mo, day) = ymd(d)?
  // the offset starts at the last + or - in the time part
  var cut = t.len()
  var sign = 0
  for i, c in t.chars() {
    if c == '+' || c == '-' {
      cut = i
      sign = if c == '+' { 1 } else { -1 }
    }
  }
  let (h, mi, sec, ms) = hms(t[0..cut])?
  var off = 0
  if sign != 0 {
    let parts = t[cut + 1..t.len()].split(":")
    let oh = digits(parts[0])?
    let om = if parts.len() > 1 { digits(parts[1])? } else { 0 }
    off = sign * (oh * 60 + om)
  }
  let local = ((civil_days(y, mo, day) * 24 + h) * 60 + mi) * 60_000 + sec * 1000 + ms
  some(Map({"ms": Int(local - off * 60_000), "offset_min": Int(off)}))
}

/// Days since 1970-01-01 (proleptic Gregorian; Howard Hinnant's days_from_civil).
fn civil_days(y0: int, m: int, d: int): int {
  let y = if m <= 2 { y0 - 1 } else { y0 }
  let era = if y >= 0 { y } else { y - 399 } / 400
  let yoe = y - era * 400
  let mp = (m + 9) % 12
  let doy = (153 * mp + 2) / 5 + d - 1
  let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
  era * 146097 + doe - 719468
}

// ---- encoding parameters ----

/// The text of `v` as a parameter of type `oid` (0 or 705 when the server couldn't tell), or none
/// for SQL NULL.
pub fn encode(v: Value, oid: int): str?! {
  match v {
    Null => none
    Bool(b) => if is_json(oid) { some(json.str(v)) } else { some(if b { "t" } else { "f" }) }
    Int(n) => some("{n}")
    Float(f) => {
      if is_int(oid) && f == f.floor() && f.abs() < 9.0e18 { return some("{int(f)}") }
      some(float_text(f))
    }
    Str(s) => {
      if s.contains('\u{0}') { fail("a text parameter can't contain a NUL character") }
      some(s)
    }
    List(xs) => {
      if is_json(oid) { return some(json.str(v)) }
      if oid == BYTEA { return some(bytea_hex(xs)?) }
      some(array_literal(xs, elem(oid) else 0)?)
    }
    Map(_) => some(json.str(v))
  }
}

fn float_text(f: float): str {
  if f != f { return "NaN" }
  if f == 1.0 / 0.0 { return "Infinity" }
  if f == -1.0 / 0.0 { return "-Infinity" }
  "{f}"
}

/// A `List` of byte `Int`s as `\x...`.
pub fn bytea_hex(xs: [Value]): str! {
  var bs: [int] = []
  for x in xs {
    match x {
      Int(b) when b >= 0 && b <= 255 => bs.push(b)
      _ => fail("a bytea parameter must be a list of bytes (0..255)")
    }
  }
  "\\x" + encoding.hex(bs)
}

/// An array literal for a `List` whose elements have type `elem`.
pub fn array_literal(xs: [Value], elem: int): str! {
  var parts: [str] = []
  for x in xs {
    parts.push(
      match x {
        Null => "NULL"
        List(ys) when elem != BYTEA && !is_json(elem) => array_literal(ys, elem)?
        _ => {
          let t = encode(x, elem)? else "NULL"
          "\"" + t.replace("\\", "\\\\").replace("\"", "\\\"") + "\""
        }
      },
    )
  }
  "{{" + parts.join(",") + "}}"
}

// ---- quoting, for SQL built as text ----

/// `name` as a quoted identifier: `"my table"`, with `"` doubled.
pub fn quote_ident(name: str): str = "\"" + name.replace("\"", "\"\"") + "\""

/// `s` as a string literal: `'it''s'`, or `E'...'` when it has a backslash.
pub fn quote_literal(s: str): str {
  let body = s.replace("'", "''")
  if s.contains('\\') { " E'" + body.replace("\\", "\\\\") + "'" } else { "'" + body + "'" }
}

test "decode scalars" {
  assert decode(INT4, "42") == Int(42)
  assert decode(INT8, "-9223372036854775808") == Int(-9223372036854775807 - 1)
  assert decode(BOOL, "t") == Bool(true)
  assert decode(BOOL, "f") == Bool(false)
  assert decode(FLOAT8, "1.5") == Float(1.5)
  assert decode(FLOAT8, "Infinity") == Float(1.0 / 0.0)
  assert decode(NUMERIC, "12.30") == Str("12.30")
  assert decode(TEXT, "hi") == Str("hi")
  assert decode(JSONB, r"""{"a": [1, null]}""") == Map({"a": List([Int(1), Null])})
  assert decode(BYTEA, r"\x00ff10") == List([Int(0), Int(255), Int(16)])
  assert decode(BYTEA, r"a\\b\001") == List([Int(97), Int(92), Int(98), Int(1)])
  assert decode(UUID, "a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11") ==
    Str("a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11")
}

test "decode arrays" {
  assert decode(1007, r"{1,2,NULL,4}") == List([Int(1), Int(2), Null, Int(4)])
  assert decode(1009, r"""{a,"b c","q\"uote","NULL",NULL}""") ==
    List([Str("a"), Str("b c"), Str("q\"uote"), Str("NULL"), Null])
  assert decode(1007, r"{{1,2},{3,4}}") == List([List([Int(1), Int(2)]), List([Int(3), Int(4)])])
  assert decode(1007, r"[0:1]={7,8}") == List([Int(7), Int(8)])
  assert decode(1007, r"{}") == List([])
  assert decode(1000, r"{t,f}") == List([Bool(true), Bool(false)])
  assert decode(3807, r"""{"{\"a\": 1}"}""") == List([Map({"a": Int(1)})])
}

test "alt readings" {
  assert alt(NUMERIC, Str("12")) == some(Value.Int(12))
  assert alt(NUMERIC, Str("12.5")) == some(Value.Float(12.5))
  assert alt(DATE, Str("2024-03-05")) ==
    some(Map({"year": Int(2024), "month": Int(3), "day": Int(5)}))
  assert alt(TIME, Str("13:04:05.25")) ==
    some(Map({"hour": Int(13), "minute": Int(4), "second": Int(5), "ms": Int(250)}))
  assert alt(TIMESTAMPTZ, Str("1970-01-02 00:00:01.5+01")) ==
    some(Map({"ms": Int(86_401_500 - 3_600_000), "offset_min": Int(60)}))
  assert alt(TIMESTAMP, Str("2000-01-01 00:00:00")) ==
    some(Map({"ms": Int(946_684_800_000), "offset_min": Int(0)}))
  assert alt(TIMESTAMPTZ, Str("2024-06-01 12:00:00-05:30")) is some(_)
  assert alt(TEXT, Str("x")) == none
}

test "encode parameters" {
  assert encode(Null, INT4)? == none
  assert encode(Int(5), 0)? == some("5")
  assert encode(Bool(true), BOOL)? == some("t")
  assert encode(Float(3.0), INT8)? == some("3")
  assert encode(Float(0.0 / 0.0), FLOAT8)? == some("NaN")
  assert encode(Float(-1.0 / 0.0), FLOAT8)? == some("-Infinity")
  assert encode(List([Int(1), Null, Int(3)]), 1007)? == some(r"""{"1",NULL,"3"}""")
  assert encode(List([Str("a\"b"), Str(r"c\d")]), 1009)? == some(r"""{"a\"b","c\\d"}""")
  assert encode(List([List([Int(1)]), List([Int(2)])]), 1007)? == some(r"""{{"1"},{"2"}}""")
  assert encode(List([Int(0), Int(255)]), BYTEA)? == some(r"\x00ff")
  assert encode(List([Int(1), Int(2)]), JSONB)? == some("[1,2]")
  assert encode(Map({"a": Int(1)}), JSONB)? == some(r"""{"a":1}""")
  assert encode(Str("raw json"), JSONB)? == some("raw json")
  assert encode(List([Str("x")]), BYTEA) is err(_)
}

test "quoting" {
  assert quote_ident("my \"t\"") == "\"my \"\"t\"\"\""
  assert quote_literal("it's") == "'it''s'"
  assert quote_literal(r"a\b") == r" E'a\\b'"
}
