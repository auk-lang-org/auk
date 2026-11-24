/// Password authentication: the MD5 scheme (`md5` + hex of md5(md5(password + user) + salt)) and
/// SCRAM-SHA-256 (RFC 5802 / RFC 7677, without channel binding). Pure: the SCRAM client nonce is
/// passed in, so a test can replay the RFC exchange.

// ---- MD5 (RFC 1321), only for the md5 password scheme ----

let MASK = 0xffffffff

let S = [
  7,
  12,
  17,
  22,
  7,
  12,
  17,
  22,
  7,
  12,
  17,
  22,
  7,
  12,
  17,
  22,
  5,
  9,
  14,
  20,
  5,
  9,
  14,
  20,
  5,
  9,
  14,
  20,
  5,
  9,
  14,
  20,
  4,
  11,
  16,
  23,
  4,
  11,
  16,
  23,
  4,
  11,
  16,
  23,
  4,
  11,
  16,
  23,
  6,
  10,
  15,
  21,
  6,
  10,
  15,
  21,
  6,
  10,
  15,
  21,
  6,
  10,
  15,
  21,
]

// floor(abs(sin(i + 1)) * 2^32)
imprint K = (0..64).map(i => int(float(i + 1).sin().abs() * 4294967296.0))

fn rotl(x: int, c: int): int = ((x << c) | (x >> (32 - c))) & MASK

/// The 16-byte MD5 digest of `data`.
pub fn md5(data: [int]): [int] {
  let n = data.len()
  var msg = data + [0x80]
  while msg.len() % 64 != 56 { msg.push(0) }
  let bits = n * 8
  for i in 0..8 { msg.push((bits >> (8 * i)) & 0xff) }
  var a0 = 0x67452301
  var b0 = 0xefcdab89
  var c0 = 0x98badcfe
  var d0 = 0x10325476
  var m = [0].repeat(16)
  var off = 0
  while off < msg.len() {
    for i in 0..16 {
      let j = off + 4 * i
      m[i] = msg[j] | (msg[j + 1] << 8) | (msg[j + 2] << 16) | (msg[j + 3] << 24)
    }
    var a = a0
    var b = b0
    var c = c0
    var d = d0
    for i in 0..64 {
      var f = 0
      var g = 0
      if i < 16 {
        f = (b & c) | (b ^ MASK) & d
        g = i
      } else if i < 32 {
        f = (d & b) | (d ^ MASK) & c
        g = (5 * i + 1) % 16
      } else if i < 48 {
        f = b ^ c ^ d
        g = (3 * i + 5) % 16
      } else {
        f = c ^ (b | (d ^ MASK))
        g = (7 * i) % 16
      }
      let t = (a + f + K[i] + m[g]) & MASK
      a = d
      d = c
      c = b
      b = (b + rotl(t, S[i])) & MASK
    }
    a0 = (a0 + a) & MASK
    b0 = (b0 + b) & MASK
    c0 = (c0 + c) & MASK
    d0 = (d0 + d) & MASK
    off += 64
  }
  var out: [int] = []
  for w in [a0, b0, c0, d0] {
    for i in 0..4 { out.push((w >> (8 * i)) & 0xff) }
  }
  out
}

/// The md5 hex digest of a string's UTF-8 bytes.
pub fn md5_hex(s: str): str = encoding.hex(md5(s.bytes()))

/// The reply to an AuthenticationMD5Password request with the 4-byte `salt`.
pub fn md5_password(user: str, password: str, salt: [int]): str {
  let inner = md5_hex(password + user)
  "md5" + encoding.hex(md5(inner.bytes() + salt))
}

// ---- SCRAM-SHA-256 ----

/// A SCRAM exchange in progress, from the client's first message to checking the server's
/// signature.
pub struct Scram {
  password: str,
  nonce: str,
  first_bare: str,
  auth_message: str,
  server_signature: [int],
}

/// Starts an exchange with the client nonce `nonce` (printable ASCII without `,`). The client's
/// first message is `client_first(s)`.
pub fn scram(password: str, nonce: str): Scram {
  Scram {
    password,
    nonce,
    first_bare: "n=,r={nonce}",
    auth_message: "",
    server_signature: [],
  }
}

/// The client-first-message: no channel binding (`n,,`), and an empty user name, since the
/// server takes the user from the startup message.
pub fn client_first(s: Scram): str = "n,," + s.first_bare

/// Answers the server-first-message: the client-final-message (with the proof), or why the
/// server's message is unacceptable.
pub fn client_final(s: var Scram, server_first: str): str! {
  var attrs: {str: str} = {}
  for part in server_first.split(",") {
    if part.len() >= 2 && part[1] == '=' { attrs[part[0..1]] = part[2..part.len()] }
  }
  let r = attrs.get("r") else fail("SCRAM: no nonce from the server")
  let salt64 = attrs.get("s") else fail("SCRAM: no salt from the server")
  let iters = int.parse(
    attrs.get("i") else fail("SCRAM: no iteration count"),
  ) else fail("SCRAM: bad iteration count")
  if !r.starts_with(s.nonce) || r.len() <= s.nonce.len() {
    fail("SCRAM: the server's nonce doesn't extend ours")
  }
  if iters < 1 { fail("SCRAM: bad iteration count {iters}") }
  let salt = encoding.from_base64(salt64) else fail("SCRAM: bad salt")
  let salted = pbkdf2(s.password.bytes(), salt, iters)
  let client_key = hash.hmac_sha256(salted, "Client Key".bytes())
  let stored_key = hash.sha256(client_key)
  let without_proof = "c=biws,r={r}"
  s.auth_message = s.first_bare + "," + server_first + "," + without_proof
  let sig = hash.hmac_sha256(stored_key, s.auth_message.bytes())
  let proof = client_key.zip(sig).map((a, b) => a ^ b)
  let server_key = hash.hmac_sha256(salted, "Server Key".bytes())
  s.server_signature = hash.hmac_sha256(server_key, s.auth_message.bytes())
  without_proof + ",p=" + encoding.base64(proof)
}

/// Checks the server-final-message's signature.
pub fn verify_final(s: Scram, server_final: str): ()! {
  if server_final.starts_with("e=") {
    fail("SCRAM: server error: {server_final[2..server_final.len()]}")
  }
  let v = server_final.strip_prefix("v=") else fail("SCRAM: unexpected final message")
  let v = v.split(",")[0]
  let sig = encoding.from_base64(v) else fail("SCRAM: bad server signature")
  if !hash.equal(sig, s.server_signature) { fail("SCRAM: the server's signature doesn't match") }
}

/// PBKDF2-HMAC-SHA-256 for one 32-byte block (Hi() in RFC 5802). The keyed inner and outer
/// hash states are computed once, so each iteration costs two compressions per hash.
fn pbkdf2(password: [int], salt: [int], iters: int): [int] {
  let key = if password.len() > 64 { hash.sha256(password) } else { password }
  var block = key
  while block.len() < 64 { block.push(0) }
  var inner = hash.new_sha256()
  inner.update(block.map(b => b ^ 0x36))
  var outer = hash.new_sha256()
  outer.update(block.map(b => b ^ 0x5c))
  let mac = (msg: [int]) => {
    var i = inner
    i.update(msg)
    var o = outer
    o.update(i.finish())
    o.finish()
  }
  var u = mac(salt + [0, 0, 0, 1])
  var out = u
  for _ in 1..iters {
    u = mac(u)
    for j in 0..32 { out[j] = out[j] ^ u[j] }
  }
  out
}

test "md5 vectors" {
  assert encoding.hex(md5([])) == "d41d8cd98f00b204e9800998ecf8427e"
  assert md5_hex("abc") == "900150983cd24fb0d6963f7d28e17f72"
  assert md5_hex("The quick brown fox jumps over the lazy dog") ==
    "9e107d9d372bb6826bd81d3542a419d6"
  assert md5_hex("12345678901234567890123456789012345678901234567890123456789012345678901234567890") ==
    "57edf4a22be3c955ac49da2e2107b67a"
}

test "md5 password" {
  // SELECT 'md5' || md5(md5('secret' || 'ann') || 'abcd')
  assert md5_password("ann", "secret", "abcd".bytes()) ==
    "md5" + md5_hex(md5_hex("secretann") + "abcd")
}

test "pbkdf2 matches RFC 7914 vector" {
  // PBKDF2-HMAC-SHA256("passwd", "salt", 1): first 32 bytes
  assert encoding.hex(pbkdf2("passwd".bytes(), "salt".bytes(), 1)) ==
    "55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc"
  // RFC 7914 §11: PBKDF2-HMAC-SHA256("Password", "NaCl", 80000)
  assert encoding.hex(pbkdf2("Password".bytes(), "NaCl".bytes(), 80000)) ==
    "4ddcd8f60b98be21830cee5ef22701f9641a4418d04c0414aeff08876b34ab56"
}

test "scram RFC 7677 exchange" {
  // RFC 7677 §3 (user "user", password "pencil"), with our empty n= in place of n=user
  var s = scram("pencil", "rOprNGfwEbeRWgbNEkqO")
  s.first_bare = "n=user,r=rOprNGfwEbeRWgbNEkqO"
  let server_first =
    "r=rOprNGfwEbeRWgbNEkqO%hvYDpWUa2RaTCAfuxFIlj)hNlF$k0,s=W22ZaJ0SNY7soEsUEjb6gQ==,i=4096"
  let fin = s.client_final(server_first)?
  assert fin ==
    "c=biws,r=rOprNGfwEbeRWgbNEkqO%hvYDpWUa2RaTCAfuxFIlj)hNlF$k0,p=dHzbZapWIk4jUhN+Ute9ytag9zjfMHgsqmmiz7AndVQ="
  s.verify_final("v=6rriTRBi23WpRR/wtup+mMhUZUn/dB5nLTJRsjl95G4=")?
  assert s.verify_final("v=AAAA") is err(_)
}
