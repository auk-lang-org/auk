/// A PostgreSQL client in plain Auk, speaking the frontend/backend protocol 3.0 over core `net`.
///
/// Queries use the extended protocol: each distinct SQL text is prepared once per connection
/// (cached by text), parameters are sent as text with the types the server inferred, and
/// results are decoded by column type into core `Value` (see `pg.types`). `all`, `get` and
/// `find` decode rows straight into your structs through `from_value`.
///
/// Errors are `PgErr`; a server error carries every field Postgres sends, SQLSTATE included.

/// A column of a result.
pub struct Column {
  name: str,
  /// The type OID (`pg.types.INT4`, ...).
  oid: int,
  /// The table's OID and the column's number in it, when the column comes straight from one
  /// (0 otherwise).
  table: int,
  attnum: int,
}

/// One row: the columns and their values (`Null` for SQL NULL).
pub struct Row { cols: [Column], vals: [Value] }

/// The complete result of one statement: rows, the command tag (`INSERT 0 3`) and the number
/// of rows it affected or returned.
pub struct Rows { cols: [Column], rows: [Row], affected: int, tag: str }

/// An ErrorResponse or NoticeResponse. `code` is the SQLSTATE (`23505` for a unique
/// violation); `fields` has every field by its one-letter protocol code.
pub struct ServerMsg {
  severity: str,
  code: str,
  message: str,
  detail: str?,
  hint: str?,
  /// 1-based character position in the query.
  position: int?,
  where_: str?,
  schema: str?,
  table: str?,
  column: str?,
  constraint: str?,
  fields: {str: str},
}

/// A NOTIFY delivered to a connection that ran LISTEN.
pub struct Notification { pid: int, channel: str, payload: str }

/// Why an operation failed.
pub enum PgErr {
  /// The server refused the statement; the connection is still usable.
  Server(e: ServerMsg),
  /// The connection failed or was closed; it is no longer usable.
  Io(why: str),
  /// The server sent something this client doesn't understand.
  Protocol(why: str),
  /// Authentication failed before the server gave an error.
  Auth(why: str),
  /// A bad connection string or setting.
  Config(why: str),
  /// A parameter couldn't be sent: the wrong number, or a value its type can't take.
  Param(why: str),
  /// A row didn't decode into the type asked for.
  Decode(why: str),
  /// `get` or `one` found no row.
  NoRows,
}

pub fn show(e: PgErr): str = match e {
  Server(m) => show(m)
  Io(w) => "postgres connection: {w}"
  Protocol(w) => "postgres protocol: {w}"
  Auth(w) => "postgres authentication: {w}"
  Config(w) => "postgres config: {w}"
  Param(w) => "postgres parameter: {w}"
  Decode(w) => "postgres decode: {w}"
  NoRows => "postgres: no rows"
}
pub fn show(m: ServerMsg): str {
  var s = "{m.severity} {m.code}: {m.message}"
  match m.detail {
    some(d) => s += " ({d})"
    none => ()
  }
  match m.hint {
    some(h) => s += " hint: {h}"
    none => ()
  }
  s
}

/// The SQLSTATE of a server error, or "" for any other error:
/// `if db.exec(sql, args) is err(e) && pg.code(e) == "23505" { ... }`.
pub fn code(e: PgErr): str = match e {
  Server(m) => m.code
  _ => ""
}

/// An open connection. Functions that use it take it as `var`, so call them on a variable:
/// `var db = pg.connect(url)?` then `db.query(...)`.
pub struct Conn {
  sock: net.Conn,
  cfg: pg.config.Config,
  host: str,
  port: int,
  buf: [int],
  pos: int,
  /// Run-time parameters the server reported (`server_version`, `TimeZone`, ...).
  server: {str: str},
  pid: int,
  secret: [int],
  /// The transaction status from the last ReadyForQuery: 'I' idle, 'T' in a transaction,
  /// 'E' in a failed transaction.
  status: char,
  stmts: {str: Stmt},
  seq: int,
  closing: [str],
  /// Notices (warnings and the like) the server sent, oldest first, at most 100.
  notices: [ServerMsg],
  pending: [Notification],
  broken: bool,
  depth: int,
}

struct Stmt { name: str, params: [int], cols: [Column] }

let MAX_NOTICES = 100

// ---- connecting ----

/// Connects with a `postgres://` URL or a libpq `key=value` string.
pub fn connect(url: str): Conn!PgErr uses net, rand {
  let cfg = pg.config.parse(url) else e => fail(Config("{e}"))
  connect(cfg)
}
/// Connects with a `pg.config.Config`, trying each host in turn.
pub fn connect(cfg: pg.config.Config): Conn!PgErr uses net, rand {
  if cfg.ssl == pg.config.Require || cfg.ssl == pg.config.VerifyFull {
    fail(
      Config("sslmode=require needs TLS, which pg can't negotiate yet; use sslmode=disable or prefer"),
    )
  }
  if cfg.hosts.len() == 0 { fail(Config("no host")) }
  var last: PgErr = Io("no host")
  for (h, p) in cfg.hosts {
    match open(cfg, h, p) {
      ok(c) => return c
      err(Server(m)) => fail(Server(m))
      err(Auth(w)) => fail(Auth(w))
      err(e) => last = e
    }
  }
  fail(last)
}

fn open(cfg: pg.config.Config, host: str, port: int): Conn!PgErr uses net, rand {
  let sock = net.tcp(host, port) else e => fail(Io("{e}"))
  var db = Conn {
    sock,
    cfg,
    host,
    port,
    buf: [],
    pos: 0,
    server: {},
    pid: 0,
    secret: [],
    status: 'I',
    stmts: {},
    seq: 0,
    closing: [],
    notices: [],
    pending: [],
    broken: false,
    depth: 0,
  }
  match handshake(&db) {
    ok(_) => db
    err(e) => {
      db.sock.close()
      fail(e)
    }
  }
}

fn handshake(db: var Conn): ()!PgErr uses net, rand {
  var params = [("user", db.cfg.user), ("database", db.cfg.database), ("client_encoding", "UTF8")]
  if db.cfg.application_name != "" { params.push(("application_name", db.cfg.application_name)) }
  for k, v in db.cfg.params { params.push((k, v)) }
  db.send(pg.wire.startup(params))?
  db.authenticate()?
  loop {
    let (t, b) = db.next()?
    if t == 'K' {
      var r = pg.wire.reader(b)
      db.pid = r.i32() else e => fail(Protocol("{e}"))
      db.secret = r.rest()
    } else if t == 'Z' {
      db.ready(b)
      break
    } else if t == 'E' {
      fail(Server(server_msg(b)?))
    } else {
      fail(Protocol("unexpected message {t} during startup"))
    }
  }
}

fn authenticate(db: var Conn): ()!PgErr uses net, rand {
  var scram: pg.auth.Scram? = none
  loop {
    let (t, b) = db.next()?
    if t == 'E' { fail(Server(server_msg(b)?)) }
    if t != 'R' { fail(Protocol("expected an authentication request, got {t}")) }
    var r = pg.wire.reader(b)
    let kind = r.i32() else e => fail(Protocol("{e}"))
    if kind == 0 { return }
    let pw = db.cfg.password
    if kind == 3 || kind == 5 || kind == 10 {
      if pw == "" { fail(Auth("the server asks for a password and none was given")) }
    }
    if kind == 3 {
      db.send(pg.wire.password(pw))?
    } else if kind == 5 {
      let salt = r.bytes(4) else e => fail(Protocol("{e}"))
      db.send(pg.wire.password(pg.auth.md5_password(db.cfg.user, pw, salt)))?
    } else if kind == 10 {
      var mechs: [str] = []
      loop {
        let m = r.cstring() else e => fail(Protocol("{e}"))
        if m == "" { break }
        mechs.push(m)
      }
      if !mechs.contains("SCRAM-SHA-256") {
        fail(Auth("no supported SASL mechanism in {mechs.join(", ")}"))
      }
      let nonce = encoding.base64(rand.bytes(18))
      let s = pg.auth.scram(pw, nonce)
      db.send(pg.wire.sasl_initial("SCRAM-SHA-256", s.client_first()))?
      scram = some(s)
    } else if kind == 11 {
      var s = scram else fail(Protocol("SASL continue without a SASL start"))
      let data = utf8(r.rest())?
      let fin = s.client_final(data) else e => fail(Auth("{e}"))
      db.send(pg.wire.sasl_response(fin))?
      scram = some(s)
    } else if kind == 12 {
      let s = scram else fail(Protocol("SASL final without a SASL start"))
      s.verify_final(utf8(r.rest())?) else e => fail(Auth("{e}"))
    } else {
      fail(
        Auth("unsupported authentication method {kind} (Kerberos, GSSAPI and SSPI aren't supported)"),
      )
    }
  }
}

/// Ends the session and closes the socket. The connection can't be used afterwards.
pub fn close(db: var Conn) uses net {
  if !db.broken {
    let _ = db.sock.write(pg.wire.terminate())
  }
  db.sock.close()
  db.broken = true
}

/// `pg.Conn(localhost:5432 pid 1234)`.
pub fn show(db: Conn): str = "pg.Conn({db.host}:{db.port} pid {db.pid})"

/// Whether the connection has failed or been closed (and must be replaced).
pub fn is_broken(db: Conn): bool = db.broken

/// Whether a transaction is open (including a failed one waiting for ROLLBACK).
pub fn in_tx(db: Conn): bool = db.status != 'I'

/// A run-time parameter the server reported, such as `server_version`, `TimeZone` or
/// `standard_conforming_strings`.
pub fn param(db: Conn, name: str): str? = db.server.get(name)

/// The server's backend process ID (what `pg_backend_pid()` returns).
pub fn pid(db: Conn): int = db.pid

/// Takes the notices received so far (oldest first) and clears them.
pub fn take_notices(db: var Conn): [ServerMsg] {
  let out = db.notices
  db.notices = []
  out
}

// ---- the socket ----

fn send(db: var Conn, bytes: [int]): ()!PgErr uses net {
  if db.broken { fail(Io("the connection is closed")) }
  db.sock.write(bytes) else e => {
    db.broken = true
    fail(Io("{e}"))
  }
}

/// Reads until at least `need` unread bytes are buffered.
fn fill(db: var Conn, need: int): ()!PgErr uses net {
  if db.buf.len() - db.pos >= need { return }
  if db.broken { fail(Io("the connection is closed")) }
  if db.pos > 0 {
    db.buf = db.buf[db.pos..db.buf.len()]
    db.pos = 0
  }
  while db.buf.len() < need {
    let want = max(65536, min(need - db.buf.len(), 1 << 22))
    let got = db.sock.read(want) else e => {
      db.broken = true
      fail(Io("{e}"))
    }
    if got.len() == 0 {
      db.broken = true
      fail(Io("the server closed the connection"))
    }
    db.buf = if db.buf.len() == 0 { got } else { db.buf + got }
  }
}

/// The next message: its type and body.
fn read_msg(db: var Conn): (char, [int])!PgErr uses net {
  db.fill(5)?
  let t = char(db.buf[db.pos]) else '?'
  let len = pg.wire.length_at(db.buf, db.pos + 1)
  if len < 4 || len > (1 << 30) {
    db.broken = true
    fail(Protocol("bad message length {len}"))
  }
  db.fill(1 + len)?
  let body = db.buf[db.pos + 5..db.pos + 1 + len]
  db.pos += 1 + len
  if db.pos == db.buf.len() {
    db.buf = []
    db.pos = 0
  }
  (t, body)
}

/// The next message that isn't asynchronous: notices, notifications and parameter changes
/// are recorded on the way.
fn next(db: var Conn): (char, [int])!PgErr uses net {
  loop {
    let (t, b) = db.read_msg()?
    if !db.background(t, b)? { break (t, b) }
  }
}

/// Records an asynchronous message (NoticeResponse, NotificationResponse, ParameterStatus);
/// false for any other kind.
fn background(db: var Conn, t: char, b: [int]): bool!PgErr {
  if t == 'N' {
    db.notices.push(server_msg(b)?)
    if db.notices.len() > MAX_NOTICES { db.notices = db.notices.skip(1) }
  } else if t == 'A' {
    db.pending.push(notification(b)?)
  } else if t == 'S' {
    var r = pg.wire.reader(b)
    let k = r.cstring() else e => fail(Protocol("{e}"))
    let v = r.cstring() else e => fail(Protocol("{e}"))
    db.server[k] = v
  } else {
    return false
  }
  true
}

fn ready(db: var Conn, b: [int]) {
  db.status = if b.len() > 0 { char(b[0]) else 'I' } else { 'I' }
}

fn utf8(b: [int]): str!PgErr = str.from_utf8(b) else fail(Protocol("invalid UTF-8 from the server"))

fn server_msg(b: [int]): ServerMsg!PgErr {
  let f = pg.wire.fields(b) else e => fail(Protocol("{e}"))
  ServerMsg {
    severity: f.get("V") else f.get("S") else "ERROR",
    code: f.get("C") else "",
    message: f.get("M") else "",
    detail: f.get("D"),
    hint: f.get("H"),
    position: match f.get("P") {
      some(p) => match int.parse(p) {
        ok(n) => some(n)
        err(_) => none
      }
      none => none
    },
    where_: f.get("W"),
    schema: f.get("s"),
    table: f.get("t"),
    column: f.get("c"),
    constraint: f.get("n"),
    fields: f,
  }
}

fn notification(b: [int]): Notification!PgErr {
  var r = pg.wire.reader(b)
  let pid = r.i32() else e => fail(Protocol("{e}"))
  let channel = r.cstring() else e => fail(Protocol("{e}"))
  let payload = r.cstring() else e => fail(Protocol("{e}"))
  Notification { pid, channel, payload }
}

fn row_description(b: [int]): [Column]!PgErr {
  var r = pg.wire.reader(b)
  let n = r.i16() else e => fail(Protocol("{e}"))
  var cols: [Column] = []
  for _ in 0..n {
    let name = r.cstring() else e => fail(Protocol("{e}"))
    let table = r.i32() else e => fail(Protocol("{e}"))
    let attnum = r.i16() else e => fail(Protocol("{e}"))
    let oid = r.i32() else e => fail(Protocol("{e}"))
    let _ = r.bytes(8) else e => fail(Protocol("{e}"))  // size, typmod, format
    cols.push(Column { name, oid: oid & 0xffffffff, table: table & 0xffffffff, attnum })
  }
  cols
}

fn param_description(b: [int]): [int]!PgErr {
  var r = pg.wire.reader(b)
  let n = r.i16() else e => fail(Protocol("{e}"))
  var out: [int] = []
  for _ in 0..n { out.push((r.i32() else e => fail(Protocol("{e}"))) & 0xffffffff) }
  out
}

fn data_row(cols: [Column], b: [int]): Row!PgErr {
  var r = pg.wire.reader(b)
  let n = r.i16() else e => fail(Protocol("{e}"))
  if n != cols.len() { fail(Protocol("a row with {n} values for {cols.len()} columns")) }
  var vals: [Value] = []
  for i in 0..n {
    let len = r.i32() else e => fail(Protocol("{e}"))
    if len < 0 {
      vals.push(Null)
    } else {
      let text = utf8(r.bytes(len) else e => fail(Protocol("{e}")))?
      vals.push(pg.types.decode(cols[i].oid, text))
    }
  }
  Row { cols, vals }
}

fn tag_of(b: [int]): str {
  var r = pg.wire.reader(b)
  r.cstring() else ""
}

/// The row count at the end of a command tag (`INSERT 0 5`, `UPDATE 3`, `SELECT 10`).
fn affected(tag: str): int {
  let parts = tag.split()
  if parts.len() < 2 { return 0 }
  int.parse(parts[parts.len() - 1]) else 0
}

// ---- prepared statements ----

fn prepare(db: var Conn, sql: str): Stmt!PgErr uses net = db.prepare_with(sql, false)

/// Prepares `sql`: from the cache when it's on, else as the unnamed statement, or (`temp`)
/// as a named one the caller must close (for a pipeline, whose statements all live at once).
fn prepare_with(db: var Conn, sql: str, temp: bool): Stmt!PgErr uses net {
  let cap = db.cfg.statement_cache
  if cap > 0 {
    match db.stmts.get(sql) {
      some(s) => return s
      none => ()
    }
  }
  var name = ""
  if cap > 0 || temp {
    db.seq += 1
    name = "auk_{db.seq}"
  }
  var out: [int] = []
  for old in db.closing { out += pg.wire.close_statement(old) }
  db.closing = []
  out += pg.wire.parse(name, sql) + pg.wire.describe_statement(name) + pg.wire.sync()
  db.send(out)?
  var params: [int] = []
  var cols: [Column] = []
  var first: PgErr? = none
  loop {
    let (t, b) = db.next()?
    if t == 'Z' {
      db.ready(b)
      break
    } else if t == 'E' {
      if first == none { first = some(Server(server_msg(b)?)) }
    } else if t == 't' {
      params = param_description(b)?
    } else if t == 'T' {
      cols = row_description(b)?
    }
    // '1' ParseComplete, 'n' NoData, '3' CloseComplete: nothing to keep
  }
  match first {
    some(e) => fail(e)
    none => ()
  }
  let s = Stmt { name, params, cols }
  if cap > 0 {
    if db.stmts.len() >= cap {
      let oldest = db.stmts.keys()[0]
      match db.stmts.remove(oldest) {
        some(o) => db.closing.push(o.name)
        none => ()
      }
    }
    db.stmts[sql] = s
  }
  s
}

/// Forget a cached statement the server no longer accepts.
fn forget(db: var Conn, sql: str) {
  match db.stmts.remove(sql) {
    some(o) => db.closing.push(o.name)
    none => ()
  }
}

fn bind_args(s: Stmt, args: [Value]): [str?]!PgErr {
  if args.len() != s.params.len() {
    fail(Param("the statement has {s.params.len()} parameters but {args.len()} values were given"))
  }
  var out: [str?] = []
  for i, a in args {
    out.push(
      pg.types.encode(
        a,
        s.params[i],
      ) else e => fail(Param("${i + 1} ({pg.types.name(s.params[i])}): {e}")),
    )
  }
  out
}

/// Whether a server error means the cached statement is stale (the table changed, or the
/// session's statements were discarded).
fn stale(e: PgErr): bool = match e {
  Server(m) => m.code == "0A000" && m.message.contains("cached plan") || m.code == "26000"
  _ => false
}

/// Runs one statement with parameters and collects its result.
fn run(db: var Conn, sql: str, args: [Value]): Rows!PgErr uses net {
  let s = db.prepare(sql)?
  let ps = bind_args(s, args)?
  db.send(pg.wire.bind(s.name, ps) + pg.wire.execute(0) + pg.wire.sync())?
  match db.collect(s.cols) {
    ok(r) => r
    err(e) when stale(e) && s.name != "" => {
      db.forget(sql)
      // inside a transaction the error has already aborted it, so retrying can't help
      if db.status != 'I' { fail(e) }
      let s2 = db.prepare(sql)?
      let ps2 = bind_args(s2, args)?
      db.send(pg.wire.bind(s2.name, ps2) + pg.wire.execute(0) + pg.wire.sync())?
      db.collect(s2.cols)?
    }
    err(e) => fail(e)
  }
}

/// Reads one statement's result up to ReadyForQuery. An error is returned only after
/// ReadyForQuery, so the connection stays in step.
fn collect(db: var Conn, cols: [Column]): Rows!PgErr uses net {
  var rows: [Row] = []
  var tag = ""
  var first: PgErr? = none
  loop {
    let (t, b) = db.next()?
    if t == 'D' {
      if first == none {
        match data_row(cols, b) {
          ok(r) => rows.push(r)
          err(e) => first = some(e)
        }
      }
    } else if t == 'Z' {
      db.ready(b)
      break
    } else if t == 'C' {
      tag = tag_of(b)
    } else if t == 'E' {
      if first == none { first = some(Server(server_msg(b)?)) }
    } else if t == 'G' {
      // the Sync already sent is ignored in copy mode, so another must follow
      db.send(pg.wire.copy_fail("COPY FROM STDIN needs pg.copy_in") + pg.wire.sync())?
    }
    // '2' BindComplete, 'I' EmptyQuery, 's' PortalSuspended, 'H'/'d'/'c' COPY TO output
  }
  match first {
    some(e) => fail(e)
    none => ()
  }
  Rows { cols, rows, affected: affected(tag), tag }
}

// ---- queries ----

/// Runs a statement with parameters `$1`, `$2`, ... and returns its rows:
/// `db.query("select id, name from users where age > $1", [Int(30)])`.
pub fn query(db: var Conn, sql: str, args: [Value]): [Row]!PgErr uses net =
  (db.run(sql, args)?).rows

pub fn query(db: var Conn, sql: str): [Row]!PgErr uses net = (db.run(sql, [])?).rows

/// Runs a statement and returns the number of rows it affected (inserted, updated, deleted,
/// or returned).
pub fn exec(db: var Conn, sql: str, args: [Value]): int!PgErr uses net =
  (db.run(sql, args)?).affected

pub fn exec(db: var Conn, sql: str): int!PgErr uses net = (db.run(sql, [])?).affected

/// The whole result of a statement: rows, columns (even when there are no rows), the command
/// tag and the affected count.
pub fn result(db: var Conn, sql: str, args: [Value]): Rows!PgErr uses net = db.run(sql, args)

/// The first row, or `NoRows`.
pub fn one(db: var Conn, sql: str, args: [Value]): Row!PgErr uses net =
  (db.run(sql, args)?).rows.first() else fail(NoRows)

pub fn one(db: var Conn, sql: str): Row!PgErr uses net = db.one(sql, [])

/// Every row decoded as a `T`: `let users: [User] = db.all("select * from users", [])?`.
/// Columns match struct fields by name; see `decode`.
pub fn all<T: Data>(db: var Conn, sql: str, args: [Value]): [T]!PgErr uses net {
  let rows = (db.run(sql, args)?).rows
  rows.map(r => as_row(r))?
}

pub fn all<T: Data>(db: var Conn, sql: str): [T]!PgErr uses net = db.all(sql, [])

/// The first row decoded as a `T`, or `NoRows`. A one-column result decodes the column
/// itself, so `let n: int = db.get("select count(*) from users", [])?` works.
pub fn get<T: Data>(db: var Conn, sql: str, args: [Value]): T!PgErr uses net {
  let r = (db.run(sql, args)?).rows.first() else fail(NoRows)
  as_row(r)?
}

pub fn get<T: Data>(db: var Conn, sql: str): T!PgErr uses net = db.get(sql, [])

/// Like `get`, but none when there is no row.
pub fn find<T: Data>(db: var Conn, sql: str, args: [Value]): T?!PgErr uses net {
  let r = (db.run(sql, args)?).rows.first() else return none
  let v: T = as_row(r)?
  some(v)
}

pub fn find<T: Data>(db: var Conn, sql: str): T?!PgErr uses net = db.find(sql, [])

/// Runs SQL with the simple protocol: any number of statements separated by `;`, no
/// parameters (migrations, `SET`, DDL). Returns each statement's result in order.
pub fn script(db: var Conn, sql: str): [Rows]!PgErr uses net {
  db.send(pg.wire.query(sql))?
  var out: [Rows] = []
  var cols: [Column] = []
  var rows: [Row] = []
  var first: PgErr? = none
  loop {
    let (t, b) = db.next()?
    if t == 'T' {
      cols = row_description(b)?
      rows = []
    } else if t == 'D' {
      if first == none {
        match data_row(cols, b) {
          ok(r) => rows.push(r)
          err(e) => first = some(e)
        }
      }
    } else if t == 'C' {
      let tag = tag_of(b)
      out.push(Rows { cols, rows, affected: affected(tag), tag })
      cols = []
      rows = []
    } else if t == 'I' {
      out.push(Rows { cols: [], rows: [], affected: 0, tag: "" })
    } else if t == 'E' {
      if first == none { first = some(Server(server_msg(b)?)) }
    } else if t == 'G' {
      db.send(pg.wire.copy_fail("COPY FROM STDIN needs pg.copy_in"))?
    } else if t == 'Z' {
      db.ready(b)
      break
    }
  }
  match first {
    some(e) => fail(e)
    none => out
  }
}

/// Runs several statements in one round trip, as one implicit transaction: if any fails,
/// none of them takes effect (unless a transaction is already open, in which case it is
/// left failed). Returns each statement's result.
pub fn pipeline(db: var Conn, stmts: [(str, [Value])]): [Rows]!PgErr uses net {
  var prepared: [Stmt] = []
  var out: [int] = []
  let temp = db.cfg.statement_cache == 0
  for (sql, args) in stmts {
    let s = db.prepare_with(sql, temp) else e => {
      if temp {
        for p in prepared { db.closing.push(p.name) }
      }
      fail(e)
    }
    out += pg.wire.bind(s.name, bind_args(s, args)?) + pg.wire.execute(0)
    prepared.push(s)
  }
  db.send(out + pg.wire.sync())?
  var results: [Rows] = []
  var rows: [Row] = []
  var first: PgErr? = none
  loop {
    let (t, b) = db.next()?
    let i = results.len()
    if t == 'D' {
      if first == none && i < prepared.len() {
        match data_row(prepared[i].cols, b) {
          ok(r) => rows.push(r)
          err(e) => first = some(e)
        }
      }
    } else if t == 'C' || t == 'I' {
      let tag = if t == 'C' { tag_of(b) } else { "" }
      let cols = if i < prepared.len() { prepared[i].cols } else { [] }
      results.push(Rows { cols, rows, affected: affected(tag), tag })
      rows = []
    } else if t == 'E' {
      if first == none { first = some(Server(server_msg(b)?)) }
    } else if t == 'G' {
      db.send(pg.wire.copy_fail("COPY FROM STDIN needs pg.copy_in") + pg.wire.sync())?
    } else if t == 'Z' {
      db.ready(b)
      break
    }
  }
  if temp {
    for p in prepared { db.closing.push(p.name) }
  }
  match first {
    some(e) => fail(e)
    none => results
  }
}

/// The parameter types and result columns of `sql`, without running it.
pub fn describe(db: var Conn, sql: str): ([int], [Column])!PgErr uses net {
  let s = db.prepare(sql)?
  (s.params, s.cols)
}

// ---- rows ----

/// The value of the column `name` decoded as a `T`: `let id: int = r.col("id")?`. NULL
/// decodes into an optional (`str?`) as none, and into anything else as an error.
pub fn col<T: Data>(r: Row, name: str): T!PgErr {
  let i = r.cols.find_index(c => c.name == name) else fail(Decode("no column {name}"))
  as_value(r.vals[i], r.cols[i].oid, name)?
}

/// The value of a nullable column: none for NULL, else the value decoded as a `T`:
/// `let note: str? = r.opt("note")?`. (`let note: str? = r.col("note")?` would decode as a
/// plain `str` and fail on NULL.)
pub fn opt<T: Data>(r: Row, name: str): T?!PgErr {
  let i = r.cols.find_index(c => c.name == name) else fail(Decode("no column {name}"))
  if r.vals[i] == Null { return none }
  let v: T = as_value(r.vals[i], r.cols[i].oid, name)?
  some(v)
}

/// The value of the `i`-th column (from 0) decoded as a `T`.
pub fn at<T: Data>(r: Row, i: int): T!PgErr {
  if i < 0 || i >= r.vals.len() { fail(Decode("no column {i}: the row has {r.vals.len()}")) }
  as_value(r.vals[i], r.cols[i].oid, r.cols[i].name)?
}

/// The raw value of the column `name`: none when there is no such column, `Null` for SQL NULL.
pub fn value(r: Row, name: str): Value? {
  let i = r.cols.find_index(c => c.name == name) else return none
  some(r.vals[i])
}

/// The row as a `Value.Map` from column name to value (a later column wins a repeated name).
pub fn value(r: Row): Value = Map(fields(r))

fn fields(r: Row): {str: Value} {
  var m: {str: Value} = {}
  for i, c in r.cols { m[c.name] = r.vals[i] }
  m
}

/// The row decoded as a `T`: a struct whose fields are named like the columns, or a single
/// value for a one-column row. When the plain values don't fit, `numeric` is
/// read as a number and dates and times as `datetime`'s `Date`, `Time` and `DateTime`.
pub fn decode<T: Data>(r: Row): T!PgErr = as_row(r)?

fn as_row<T: Data>(r: Row): T!PgErr {
  if r.vals.len() == 1 {
    let single: T!PgErr = as_value(r.vals[0], r.cols[0].oid, r.cols[0].name)
    match single {
      ok(x) => return x
      err(e) => {
        let whole: T! = from_value(value(r))
        return whole else fail(e)
      }
    }
  }
  let first: T! = from_value(Map(fields(r)))
  match first {
    ok(x) => x
    err(e) => {
      var m: {str: Value} = {}
      var changed = false
      for i, c in r.cols {
        match pg.types.alt(c.oid, r.vals[i]) {
          some(v) => {
            m[c.name] = v
            changed = true
          }
          none => m[c.name] = r.vals[i]
        }
      }
      if !changed { fail(Decode("{e}")) }
      from_value(Map(m)) else fail(Decode("{e}"))
    }
  }
}

fn as_value<T: Data>(v: Value, oid: int, name: str): T!PgErr {
  let first: T! = from_value(v)
  match first {
    ok(x) => x
    err(e) => match pg.types.alt(oid, v) {
      some(w) => from_value(w) else fail(Decode("column {name}: {e}"))
      none => fail(Decode("column {name}: {e}"))
    }
  }
}

/// `Row { id: 1, name: "ann" }`.
pub fn show(r: Row): str {
  let parts = r.cols.enum().map((i, c) => "{c.name}: {value_text(r.vals[i])}")
  "Row {{ " + parts.join(", ") + " }}"
}

fn value_text(v: Value): str = match v {
  Null => "NULL"
  Bool(b) => "{b}"
  Int(n) => "{n}"
  Float(f) => "{f}"
  Str(s) => "\"" + s.replace("\\", "\\\\").replace("\"", "\\\"") + "\""
  List(xs) => "[" + xs.map(x => value_text(x)).join(", ") + "]"
  Map(_) => json.str(v)
}

// ---- transactions ----

/// BEGIN. Prefer `tx`, which can't forget to finish.
pub fn begin(db: var Conn): ()!PgErr uses net {
  let _ = db.script("BEGIN")?
}

pub fn commit(db: var Conn): ()!PgErr uses net {
  let _ = db.script("COMMIT")?
}

pub fn rollback(db: var Conn): ()!PgErr uses net {
  let _ = db.script("ROLLBACK")?
}

/// Runs `f` in a transaction: COMMIT when it returns a value, ROLLBACK when it fails. Inside
/// another `tx` it uses a savepoint, so an inner failure undoes only the inner work.
///
/// ```
/// let id: int = db.tx(t => {
///   let id: int = t.get("insert into orders (total) values ($1) returning id", [Int(5)])?
///   t.exec("update stock set n = n - 1 where item = $1", [Int(9)])?
///   id
/// })?
/// ```
pub fn tx<T: Data>(db: var Conn, f: (var Conn) => T!): T! uses net {
  let nested = db.depth > 0 || db.status != 'I'
  let sp = "auk_sp_{db.depth}"
  if nested {
    let _ = db.script("SAVEPOINT {sp}")?
  } else {
    let _ = db.script("BEGIN")?
  }
  db.depth += 1
  let r = f(&db)
  db.depth -= 1
  match r {
    ok(v) => {
      if nested {
        let _ = db.script("RELEASE SAVEPOINT {sp}")?
      } else {
        let done = db.script("COMMIT")?
        // COMMIT of a failed transaction answers ROLLBACK
        if done.len() > 0 && done[0].tag == "ROLLBACK" {
          fail("the transaction was rolled back (an error inside it was handled but left it failed)")
        }
      }
      v
    }
    err(e) => {
      if !db.broken {
        if nested {
          let _ = db.script("ROLLBACK TO SAVEPOINT {sp}; RELEASE SAVEPOINT {sp}")
        } else {
          let _ = db.script("ROLLBACK")
        }
      }
      fail(e)
    }
  }
}

// ---- LISTEN / NOTIFY ----

/// LISTEN on `channel` (the name is quoted, so it is case-sensitive).
pub fn listen(db: var Conn, channel: str): ()!PgErr uses net {
  let _ = db.script("LISTEN " + pg.types.quote_ident(channel))?
}

pub fn unlisten(db: var Conn, channel: str): ()!PgErr uses net {
  let _ = db.script("UNLISTEN " + pg.types.quote_ident(channel))?
}

/// NOTIFY `channel` with `payload` (delivered when the current transaction commits).
pub fn notify(db: var Conn, channel: str, payload: str): ()!PgErr uses net {
  let _ = db.exec("SELECT pg_notify($1, $2)", [Str(channel), Str(payload)])?
}

/// Takes the notifications that arrived while other statements ran, without waiting.
pub fn notifications(db: var Conn): [Notification] {
  let out = db.pending
  db.pending = []
  out
}

/// The next notification, waiting for one if none has arrived yet. Call it on an idle
/// connection (not inside a transaction). To stop waiting, run it in a task and cancel it,
/// then close the connection.
pub fn wait(db: var Conn): Notification!PgErr uses net {
  loop {
    if db.pending.len() > 0 { return db.pending.remove(0) }
    let (t, b) = db.read_msg()?
    if db.background(t, b)? {
      continue
    } else if t == 'E' {
      fail(Server(server_msg(b)?))
    } else {
      db.broken = true
      fail(Protocol("unexpected message {t} while waiting for a notification"))
    }
  }
}

// ---- COPY ----

/// `COPY ... FROM STDIN` with `data` in the statement's format (text by default: tab-separated
/// columns, one row per line, `\N` for NULL). Returns the number of rows copied.
/// `db.copy_in("COPY items (id, name) FROM STDIN", "1\tbolt\n2\tgear\n")`.
pub fn copy_in(db: var Conn, sql: str, data: str): int!PgErr uses net =
  db.copy_in_chunks(sql, [data])

/// `COPY ... FROM STDIN` with the data in pieces (each piece any size, split anywhere).
pub fn copy_in_chunks(db: var Conn, sql: str, chunks: [str]): int!PgErr uses net {
  db.send(pg.wire.query(sql))?
  var started = false
  var first: PgErr? = none
  var tag = ""
  loop {
    let (t, b) = db.next()?
    if t == 'G' {
      started = true
      var out: [int] = []
      for c in chunks {
        let bs = c.bytes()
        var off = 0
        while off < bs.len() {
          let end = min(off + 65536, bs.len())
          out += pg.wire.copy_data(bs[off..end])
          off = end
          if out.len() >= 1 << 20 {
            db.send(out)?
            out = []
          }
        }
      }
      db.send(out + pg.wire.copy_done())?
    } else if t == 'C' {
      tag = tag_of(b)
    } else if t == 'E' {
      if first == none { first = some(Server(server_msg(b)?)) }
    } else if t == 'Z' {
      db.ready(b)
      break
    }
  }
  match first {
    some(e) => fail(e)
    none => ()
  }
  if !started { fail(Param("the statement isn't COPY ... FROM STDIN")) }
  affected(tag)
}

/// Copies rows into `table` (its `columns`, in order) with COPY, much faster than INSERTs for
/// many rows. Values are written as `encode` writes parameters; `Null` is NULL.
pub fn copy_rows(db: var Conn, table: str, columns: [str], rows: [[Value]]): int!PgErr uses net {
  let cols = columns.map(c => pg.types.quote_ident(c)).join(", ")
  var chunks: [str] = []
  var lines: [str] = []
  for row in rows {
    if row.len() != columns.len() {
      fail(Param("a row with {row.len()} values for {columns.len()} columns"))
    }
    var fs: [str] = []
    for v in row {
      let t = pg.types.encode(v, 0) else e => fail(Param("{e}"))
      fs.push(
        match t {
          some(s) => copy_escape(s)
          none => "\\N"
        },
      )
    }
    lines.push(fs.join("\t"))
    if lines.len() >= 1000 {
      chunks.push(lines.join("\n") + "\n")
      lines = []
    }
  }
  if lines.len() > 0 { chunks.push(lines.join("\n") + "\n") }
  db.copy_in_chunks("COPY {quote_table(table)} ({cols}) FROM STDIN", chunks)
}

/// `schema.table` with each part quoted.
fn quote_table(t: str): str = t.split(".").map(p => pg.types.quote_ident(p)).join(".")

fn copy_escape(s: str): str =
  s.replace("\\", "\\\\").replace("\t", "\\t").replace("\n", "\\n").replace("\r", "\\r")

/// `COPY ... TO STDOUT`: everything the statement writes, as text.
pub fn copy_out(db: var Conn, sql: str): str!PgErr uses net {
  db.send(pg.wire.query(sql))?
  var parts: [[int]] = []
  var first: PgErr? = none
  var started = false
  loop {
    let (t, b) = db.next()?
    if t == 'H' {
      started = true
    } else if t == 'd' {
      parts.push(b)
    } else if t == 'E' {
      if first == none { first = some(Server(server_msg(b)?)) }
    } else if t == 'G' {
      db.send(pg.wire.copy_fail("pg.copy_out can't send data"))?
    } else if t == 'Z' {
      db.ready(b)
      break
    }
  }
  match first {
    some(e) => fail(e)
    none => ()
  }
  if !started { fail(Param("the statement isn't COPY ... TO STDOUT")) }
  var all: [int] = []
  for p in parts { all += p }
  utf8(all)?
}

// ---- cancelling ----

/// What `cancel` needs to stop a statement running on a connection, from another task.
pub struct Canceler { host: str, port: int, pid: int, secret: [int] }

pub fn canceler(db: Conn): Canceler =
  Canceler { host: db.host, port: db.port, pid: db.pid, secret: db.secret }

/// Asks the server to cancel whatever the connection is running. The statement then fails
/// with SQLSTATE 57014; if nothing is running, nothing happens.
pub fn cancel(c: Canceler): ()!PgErr uses net {
  var s = net.tcp(c.host, c.port) else e => fail(Io("{e}"))
  let sent = s.write(pg.wire.cancel_request(c.pid, c.secret))
  // the server closes the connection when it's done
  let _ = s.read(16)
  s.close()
  sent else e => fail(Io("{e}"))
}

// ---- pools ----

/// A fixed-size pool of connections that tasks share. Connections are opened when first
/// needed and replaced when they break. Copies of a `Pool` share the same connections.
pub struct Pool { cfg: pg.config.Config, slots: Chan<Conn?>, size: int }

/// A pool of up to `size` connections to `url`. Nothing is opened yet.
pub fn pool(url: str, size: int): Pool!PgErr {
  let cfg = pg.config.parse(url) else e => fail(Config("{e}"))
  pool(cfg, size)
}
pub fn pool(cfg: pg.config.Config, size: int): Pool!PgErr {
  if size < 1 { fail(Config("pool size must be at least 1")) }
  let slots: Chan<Conn?> = chan()
  for _ in 0..size { slots.send(none) }
  Pool { cfg, slots, size }
}

/// Runs `f` with a connection from the pool, waiting for one if all are busy. A transaction
/// `f` leaves open is rolled back; a connection that broke, or whose `f` panicked, is
/// replaced.
pub fn with<T: Data>(p: Pool, f: (var Conn) => T!): T! uses net, rand {
  let slot = p.slots.recv() else fail("the pool is closed")
  var db = match slot {
    some(c) => c
    none => connect(p.cfg) else e => {
      p.slots.send(none)
      fail(e)
    }
  }
  // wrapped, so a panic (the outer error) stays apart from f's own errors
  let r = catch some(f(&db))
  match r {
    ok(wrapped) => {
      let inner = wrapped!
      if !db.broken && db.status != 'I' {
        let _ = db.script("ROLLBACK")
      }
      p.slots.send(if db.broken { none } else { some(db) })
      inner?
    }
    err(e) => {
      db.close()
      p.slots.send(none)
      fail(e)
    }
  }
}

pub fn query(p: Pool, sql: str, args: [Value]): [Row]! uses net, rand =
  p.with(db => db.query(sql, args)?)

pub fn exec(p: Pool, sql: str, args: [Value]): int! uses net, rand =
  p.with(db => db.exec(sql, args)?)

pub fn all<T: Data>(p: Pool, sql: str, args: [Value]): [T]! uses net, rand =
  p.with(db => db.all(sql, args)?)

pub fn get<T: Data>(p: Pool, sql: str, args: [Value]): T! uses net, rand =
  p.with(db => db.get(sql, args)?)

pub fn find<T: Data>(p: Pool, sql: str, args: [Value]): T?! uses net, rand =
  p.with(db => db.find(sql, args)?)

/// Waits for every connection to come back to the pool, closes them all, and closes the pool:
/// `with` fails afterwards.
pub fn close(p: Pool) uses net {
  for _ in 0..p.size {
    match p.slots.recv() {
      some(some(c)) => {
        var db = c
        db.close()
      }
      _ => ()
    }
  }
  p.slots.close()
}

test "affected counts" {
  assert affected("INSERT 0 5") == 5
  assert affected("UPDATE 3") == 3
  assert affected("CREATE TABLE") == 0
  assert affected("") == 0
}
