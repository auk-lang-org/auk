/// The frontend/backend protocol, version 3.0: building the messages a client sends, and
/// reading the fields of the ones it receives. Pure; bytes are `[int]`.

// ---- building ----

fn i32_bytes(n: int): [int] = [(n >> 24) & 0xff, (n >> 16) & 0xff, (n >> 8) & 0xff, n & 0xff]
fn i16_bytes(n: int): [int] = [(n >> 8) & 0xff, n & 0xff]

/// A C string: the text's UTF-8 bytes and a NUL.
fn cstr(s: str): [int] = s.bytes() + [0]

/// A typed message: the type byte, the length (counting itself) and the body.
fn msg(kind: char, body: [int]): [int] = [int(kind)] + i32_bytes(body.len() + 4) + body

/// The startup message for protocol 3.0 with these parameters (`user` is required).
pub fn startup(params: [(str, str)]): [int] {
  var body = i32_bytes(196608)
  for (k, v) in params { body += cstr(k) + cstr(v) }
  body.push(0)
  i32_bytes(body.len() + 4) + body
}

/// SSLRequest: asks the server whether it will speak TLS on this connection.
pub fn ssl_request(): [int] = i32_bytes(8) + i32_bytes(80877103)

/// CancelRequest for the backend `pid` with its secret key.
pub fn cancel_request(pid: int, secret: [int]): [int] =
  i32_bytes(12 + secret.len()) + i32_bytes(80877102) + i32_bytes(pid) + secret

pub fn password(p: str): [int] = msg('p', cstr(p))

pub fn sasl_initial(mechanism: str, data: str): [int] {
  let d = data.bytes()
  msg('p', cstr(mechanism) + i32_bytes(d.len()) + d)
}

pub fn sasl_response(data: str): [int] = msg('p', data.bytes())

/// A simple query (one or more statements, no parameters).
pub fn query(sql: str): [int] = msg('Q', cstr(sql))

/// Parse: prepares `sql` as the statement `name` ("" is the unnamed one), letting the server
/// infer every parameter's type.
pub fn parse(name: str, sql: str): [int] = msg('P', cstr(name) + cstr(sql) + i16_bytes(0))

/// Describe a prepared statement: ParameterDescription, then RowDescription or NoData.
pub fn describe_statement(name: str): [int] = msg('D', [int('S')] + cstr(name))

/// Bind the statement `stmt` to the unnamed portal with text parameters (none is NULL) and
/// text results.
pub fn bind(stmt: str, params: [str?]): [int] {
  var body = cstr("") + cstr(stmt) + i16_bytes(0) + i16_bytes(params.len())
  for p in params {
    match p {
      some(s) => {
        let b = s.bytes()
        body += i32_bytes(b.len()) + b
      }
      none => body += i32_bytes(-1 & 0xffffffff)
    }
  }
  msg('B', body + i16_bytes(0))
}

/// Execute the unnamed portal, returning at most `max_rows` rows (0: all).
pub fn execute(max_rows: int): [int] = msg('E', cstr("") + i32_bytes(max_rows))

pub fn sync(): [int] = msg('S', [])

pub fn close_statement(name: str): [int] = msg('C', [int('S')] + cstr(name))

pub fn terminate(): [int] = msg('X', [])

pub fn copy_data(data: [int]): [int] = msg('d', data)
pub fn copy_done(): [int] = msg('c', [])
pub fn copy_fail(why: str): [int] = msg('f', cstr(why))

// ---- reading ----

/// A cursor over a message body.
pub struct Reader { b: [int], i: int }

pub fn reader(b: [int]): Reader = Reader { b, i: 0 }

pub fn left(r: Reader): int = r.b.len() - r.i

pub fn u8(r: var Reader): int! {
  if r.i >= r.b.len() { fail("message too short") }
  r.i += 1
  r.b[r.i - 1]
}

pub fn i16(r: var Reader): int! {
  if r.i + 2 > r.b.len() { fail("message too short") }
  let n = (r.b[r.i] << 8) | r.b[r.i + 1]
  r.i += 2
  if n >= 0x8000 { n - 0x10000 } else { n }
}

pub fn i32(r: var Reader): int! {
  if r.i + 4 > r.b.len() { fail("message too short") }
  let n = (r.b[r.i] << 24) | (r.b[r.i + 1] << 16) | (r.b[r.i + 2] << 8) | r.b[r.i + 3]
  r.i += 4
  if n >= 0x80000000 { n - 0x100000000 } else { n }
}

/// The next `n` bytes.
pub fn bytes(r: var Reader, n: int): [int]! {
  if n < 0 || r.i + n > r.b.len() { fail("message too short") }
  r.i += n
  r.b[r.i - n..r.i]
}

/// Everything that's left.
pub fn rest(r: var Reader): [int] {
  let out = r.b[r.i..r.b.len()]
  r.i = r.b.len()
  out
}

/// A NUL-terminated string.
pub fn cstring(r: var Reader): str! {
  var j = r.i
  while j < r.b.len() && r.b[j] != 0 { j += 1 }
  if j >= r.b.len() { fail("unterminated string in message") }
  let s = str.from_utf8(r.b[r.i..j])?
  r.i = j + 1
  s
}

/// The big-endian 32-bit length at `at` in `b`.
pub fn length_at(b: [int], at: int): int =
  (b[at] << 24) | (b[at + 1] << 16) | (b[at + 2] << 8) | b[at + 3]

/// The fields of an ErrorResponse or NoticeResponse, keyed by their one-letter codes.
pub fn fields(body: [int]): {str: str}! {
  var r = reader(body)
  var out: {str: str} = {}
  loop {
    let code = r.u8()?
    if code == 0 { break }
    let v = r.cstring()?
    out[str([char(code) else '?'])] = v
  }
  out
}

test "startup and query bytes" {
  let s = startup([("user", "a")])
  assert s == [0, 0, 0, 16, 0, 3, 0, 0] + "user".bytes() + [0, 97, 0, 0]
  assert query("x") == [81, 0, 0, 0, 6, 120, 0]
  assert ssl_request() == [0, 0, 0, 8, 4, 210, 22, 47]
  assert bind("s1", [some("5"), none]) ==
    [66, 0, 0, 0, 23, 0, 115, 49, 0, 0, 0, 0, 2, 0, 0, 0, 1, 53, 255, 255, 255, 255, 0, 0]
}

test "reader" {
  var r = reader([0, 0, 0, 5, 255, 254, 104, 105, 0, 1])
  assert r.i32()? == 5
  assert r.i16()? == -2
  assert r.cstring()? == "hi"
  assert r.u8()? == 1
  assert r.u8() is err(_)
  assert fields([83, 69, 82, 82, 79, 82, 0, 67, 52, 50, 0, 0])? == {"S": "ERROR", "C": "42"}
}
