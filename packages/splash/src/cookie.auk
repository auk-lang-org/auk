/// Session cookies (internal): ids, nonces and HMAC-signed cookie values.

/// Does `id` look like a session id (or a nonce, or a tab's id)?
pub fn valid_id(id: str): bool =
  id.len() >= 8 && id.len() <= 64 && id.chars().all(c => c.is_alpha() || c.is_digit() || c == '-')

/// What a signed cookie says: the session's id and who is logged in ("" for nobody).
pub struct Cookie { id: str, user: str }

/// HMAC-SHA256 of `msg` with `key`, as 32 hex digits.
pub fn mac(key: str, msg: str): str =
  encoding.hex(hash.hmac_sha256(key.bytes(), msg.bytes()))[0..32]

/// `a == b`, taking as long whichever character differs (for comparing signatures).
pub fn same_text(a: str, b: str): bool {
  let x = a.bytes()
  let y = b.bytes()
  if x.len() != y.len() { return false }
  var d = 0
  for i in 0..x.len() { d = d | (x[i] ^ y[i]) }
  d == 0
}

/// The raw value of the session cookie.
pub fn cookie_raw(req: http.server.Req): str? {
  let cookies = req.headers.get("cookie")?
  for part in cookies.split(";") {
    let kv = part.trim()
    if kv.starts_with(splash.SESSION_COOKIE + "=") {
      return some(kv[splash.SESSION_COOKIE.len() + 1..kv.len()])
    }
  }
  none
}

/// The request's session cookie, if it's good: a bare id without a key, else `id|user|sig`
/// with a signature that checks.
pub fn cookie_of(req: http.server.Req, key: str): Cookie? {
  let v = cookie_raw(req)?
  if key == "" { return if valid_id(v) { some(Cookie { id: v, user: "" }) } else { none } }
  let parts = v.split("|")
  if parts.len() != 3 || !valid_id(parts[0]) { return none }
  if !same_text(parts[2], mac(key, "cookie:" + parts[0] + "|" + parts[1])) { return none }
  some(Cookie { id: parts[0], user: encoding.percent_decode(parts[1]) else "" })
}

/// The session id a page's nonce makes (the nonce itself without a key).
pub fn nonce_id(req: http.server.Req, key: str): str? {
  let n = req.headers.get(splash.NONCE)?
  if !valid_id(n) { return none }
  some(if key == "" { n } else { mac(key, "sid:" + n) })
}

pub fn cookie_value(key: str, id: str, user: str): str {
  if key == "" { return id }
  let u = encoding.percent_encode(user)
  id + "|" + u + "|" + mac(key, "cookie:" + id + "|" + u)
}

pub fn cookie_line(req: http.server.Req, value: str): str {
  let https = req.headers.get("x-forwarded-proto") == some("https") ||
    (req.headers.get("origin") else "").starts_with("https://")
  "{splash.SESSION_COOKIE}={value}; Path=/; HttpOnly; SameSite=Lax" +
    if https { "; Secure" } else { "" }
}
