/// Connection settings, and parsing them from a URL
/// (`postgres://user:pass@host:5432/db?sslmode=disable`) or from libpq's `key=value` form
/// (`host=localhost user=ann dbname=app`). Pure.

/// Whether to use TLS. `Prefer` (the default, as in libpq) tries TLS and falls back to plain
/// TCP when the server has none; `Require` and `VerifyFull` fail instead. The certificate is
/// always verified against the system's trust store when TLS is used.
pub enum SslMode { Disable, Prefer, Require, VerifyFull }

/// Everything `pg.connect` needs.
pub struct Config {
  /// Tried in order until one accepts the connection.
  hosts: [(str, int)],
  user: str,
  password: str,
  /// Defaults to `user`.
  database: str,
  ssl: SslMode,
  application_name: str,
  /// More startup parameters sent to the server, such as `options`, `search_path` or
  /// `statement_timeout`.
  params: {str: str},
  /// How many prepared statements a connection keeps (by SQL text). 0 turns the cache off,
  /// which is what a transaction-mode pgbouncer needs.
  statement_cache: int,
}

/// The defaults: `localhost:5432`, user and database `postgres`, `sslmode=prefer`.
pub fn defaults(): Config = Config {
  hosts: [("localhost", 5432)],
  user: "postgres",
  password: "",
  database: "",
  ssl: Prefer,
  application_name: "",
  params: {},
  statement_cache: 256,
}

/// A config from a `postgres://` / `postgresql://` URL or a `key=value` string. Unknown keys
/// become startup parameters, so `?search_path=app&statement_timeout=5s` works.
pub fn parse(s: str): Config! {
  let t = s.trim()
  if t.starts_with("postgres://") || t.starts_with("postgresql://") {
    parse_url(t)
  } else {
    parse_kv(t)
  }
}

fn parse_url(s: str): Config! {
  let rest0 = s.strip_prefix("postgresql://") else s.strip_prefix("postgres://") else s
  var c = defaults()
  var pairs: [(str, str)] = []
  // split off ?query
  var rest = rest0
  match rest0.find("?") {
    some(q) => {
      rest = rest0[0..q]
      for kv in rest0[q + 1..rest0.len()].split("&") {
        if kv == "" { continue }
        match kv.find("=") {
          some(e) => pairs.push((pct(kv[0..e])?, pct(kv[e + 1..kv.len()])?))
          none => pairs.push((pct(kv)?, ""))
        }
      }
    }
    none => ()
  }
  // /database
  var auth_host = rest
  match rest.find("/") {
    some(sl) => {
      auth_host = rest[0..sl]
      let db = rest[sl + 1..rest.len()]
      if db != "" { c.database = pct(db)? }
    }
    none => ()
  }
  // user:password@ (the last @, since a password may contain one)
  var hosts = auth_host
  var at: int? = none
  for i, ch in auth_host.chars() {
    if ch == '@' { at = some(i) }
  }
  match at {
    some(a) => {
      let cred = auth_host[0..a]
      hosts = auth_host[a + 1..auth_host.len()]
      match cred.find(":") {
        some(colon) => {
          c.user = pct(cred[0..colon])?
          c.password = pct(cred[colon + 1..cred.len()])?
        }
        none => c.user = pct(cred)?
      }
    }
    none => ()
  }
  if hosts != "" { c.hosts = hosts.split(",").map(h => host_port(h))? }
  for (k, v) in pairs { set(&c, k, v)? }
  if c.database == "" { c.database = c.user }
  c
}

fn pct(s: str): str! = encoding.percent_decode(s) else fail("bad percent-encoding in {s}")

/// `host`, `host:port`, `[::1]` or `[::1]:port`.
fn host_port(h: str): (str, int)! {
  if h.starts_with("[") {
    let close = h.find("]") else fail("unclosed [ in host {h}")
    let host = h[1..close]
    let after = h[close + 1..h.len()]
    if after == "" { return (host, 5432) }
    let p = after.strip_prefix(":") else fail("bad host {h}")
    return (host, port(p)?)
  }
  match h.find(":") {
    some(c) => (if c == 0 { "localhost" } else { h[0..c] }, port(h[c + 1..h.len()])?)
    none => (if h == "" { "localhost" } else { h }, 5432)
  }
}

fn port(p: str): int! {
  let n = int.parse(p) else fail("bad port {p}")
  if n < 1 || n > 65535 { fail("bad port {p}") }
  n
}

fn parse_kv(s: str): Config! {
  var c = defaults()
  let cs = s.chars()
  var i = 0
  var host = ""
  var ports = ""
  while i < cs.len() {
    while i < cs.len() && cs[i].is_space() { i += 1 }
    if i >= cs.len() { break }
    var key: [char] = []
    while i < cs.len() && cs[i] != '=' && !cs[i].is_space() {
      key.push(cs[i])
      i += 1
    }
    while i < cs.len() && cs[i].is_space() { i += 1 }
    if i >= cs.len() || cs[i] != '=' { fail("expected = after {str(key)}") }
    i += 1
    while i < cs.len() && cs[i].is_space() { i += 1 }
    var val: [char] = []
    if i < cs.len() && cs[i] == '\'' {
      i += 1
      loop {
        if i >= cs.len() { fail("unterminated quoted value for {str(key)}") }
        if cs[i] == '\\' && i + 1 < cs.len() {
          val.push(cs[i + 1])
          i += 2
        } else if cs[i] == '\'' {
          i += 1
          break
        } else {
          val.push(cs[i])
          i += 1
        }
      }
    } else {
      while i < cs.len() && !cs[i].is_space() {
        if cs[i] == '\\' && i + 1 < cs.len() { i += 1 }
        val.push(cs[i])
        i += 1
      }
    }
    let k = str(key)
    let v = str(val)
    if k == "host" || k == "hostaddr" {
      host = v
    } else if k == "port" {
      ports = v
    } else {
      set(&c, k, v)?
    }
  }
  if host != "" || ports != "" {
    let hs = if host == "" { ["localhost"] } else { host.split(",") }
    let ps = if ports == "" { [] } else { ports.split(",") }
    var out: [(str, int)] = []
    for j, h in hs {
      let p = if ps.len() == 0 {
        5432
      } else if ps.len() == 1 {
        port(ps[0])?
      } else {
        port(ps.get(j) else fail("{hs.len()} hosts but {ps.len()} ports"))?
      }
      out.push((h, p))
    }
    c.hosts = out
  }
  if c.database == "" { c.database = c.user }
  c
}

/// One setting from a URL query or a key=value string.
fn set(c: var Config, k: str, v: str): ()! {
  if k == "user" {
    c.user = v
  } else if k == "password" {
    c.password = v
  } else if k == "dbname" {
    c.database = v
  } else if k == "sslmode" {
    c.ssl = ssl_mode(v)?
  } else if k == "application_name" {
    c.application_name = v
  } else if k == "statement_cache_capacity" {
    c.statement_cache = int.parse(v) else fail("bad statement_cache_capacity {v}")
  } else if k == "host" {
    c.hosts = v.split(",").map(h => host_port(h))?
  } else if k == "port" {
    let p = port(v)?
    c.hosts = c.hosts.map(h => (h.0, p))
  } else if k == "connect_timeout" ||
    k == "sslrootcert" ||
    k == "sslcert" ||
    k == "sslkey" ||
    k == "target_session_attrs" ||
    k == "sslnegotiation" ||
    k == "channel_binding" ||
    k == "gssencmode" {
    // accepted for compatibility with libpq strings; not used
  } else {
    c.params[k] = v
  }
}

fn ssl_mode("disable"): SslMode! = Disable
fn ssl_mode("allow"): SslMode! = Prefer
fn ssl_mode("prefer"): SslMode! = Prefer
fn ssl_mode("require"): SslMode! = Require
fn ssl_mode("verify-ca"): SslMode! = VerifyFull
fn ssl_mode("verify-full"): SslMode! = VerifyFull
fn ssl_mode(m: str): SslMode! = fail("unknown sslmode {m}")

test "url" {
  let c = parse("postgres://ann:p%40ss@db.example.com:6543/shop?sslmode=disable&application_name=api&search_path=app")?
  assert c.hosts == [("db.example.com", 6543)]
  assert c.user == "ann"
  assert c.password == "p@ss"
  assert c.database == "shop"
  assert c.ssl == Disable
  assert c.application_name == "api"
  assert c.params == {"search_path": "app"}
}

test "url defaults and odd hosts" {
  let c = parse("postgresql://bob@/")?
  assert c.hosts == [("localhost", 5432)]
  assert c.database == "bob"
  let d = parse("postgres://u:a@b@[::1]:7000,h2/x")?
  assert d.password == "a@b"
  assert d.hosts == [("::1", 7000), ("h2", 5432)]
  assert parse("postgres://h:99999/x") is err(_)
  assert parse("postgres://h/x?sslmode=sometimes") is err(_)
}

test "key value" {
  let c = parse("host=10.0.0.5 port=5433 user=ann password='it\\'s a secret' dbname=shop sslmode=require options='-c statement_timeout=5000'")?
  assert c.hosts == [("10.0.0.5", 5433)]
  assert c.password == "it's a secret"
  assert c.database == "shop"
  assert c.ssl == Require
  assert c.params == {"options": "-c statement_timeout=5000"}
  let d = parse("user=bob")?
  assert d.hosts == [("localhost", 5432)]
  assert d.database == "bob"
}
