# pg

A PostgreSQL client in plain Auk: no C library, no driver to install. It speaks the wire protocol (3.0) over core `net`, authenticates with SCRAM-SHA-256, MD5 or a cleartext password, prepares and caches statements, decodes rows straight into your structs, and has transactions with savepoints, pipelining, COPY, LISTEN/NOTIFY, query cancellation and a connection pool.

**Effects:** `net`, and `rand` (the SCRAM nonce). **Dependencies:** `encoding`, `hash`, `json` (all pure).

```auk
struct User { id: int, name: str, email: str?, tags: [str] }

fn main(): ()! uses net, rand {
  var db = pg.connect("postgres://app:secret@localhost:5432/app")?

  let id: int = db.get("insert into users (name, tags) values ($1, $2) returning id", [Str("ann"), List([Str("admin")])])?
  let users: [User] = db.all("select id, name, email, tags from users where id >= $1 order by id", [Int(id)])?
  let n: int = db.get("select count(*) from users")?
  let maybe: User? = db.find("select * from users where name = $1", [Str("nobody")])?

  for r in db.query("select name, email from users")? {
    let name: str = r.col("name")?
    let email: str? = r.opt("email")?
    print("{name} <{email else "-"}>")
  }

  db.tx(t => {
    t.exec("update accounts set balance = balance - $1 where id = $2", [Int(10), Int(1)])?
    t.exec("update accounts set balance = balance + $1 where id = $2", [Int(10), Int(2)])?
  })?

  match db.exec("insert into users (name) values ($1)", [Str("ann")]) {
    err(e) when pg.code(e) == "23505" => print("taken")   // unique_violation
    err(e) => fail(e)
    ok(_) => ()
  }
  db.close()
}
```

## Connecting
- `connect(url: str): Conn!PgErr uses net, rand` takes a URL, `postgres://user:pass@host:port/db?sslmode=disable&application_name=api`, or libpq's `key=value` form, `host=localhost user=app dbname=app password='a b'`. Percent-encode special characters in a URL password. Several hosts (`h1:5432,h2:5433`) are tried in order. Query keys that aren't connection settings (`search_path`, `statement_timeout`, `options`, ...) are sent to the server as startup parameters. `statement_cache_capacity=N` sets the size of the statement cache (default 256); `0` turns it off, which a transaction-mode pgbouncer needs. libpq-only keys such as `connect_timeout` and `sslrootcert` are accepted and ignored.
- `connect(cfg: pg.config.Config)`: the same from a struct. `pg.config.parse(s)` and `pg.config.defaults()` build one. The defaults are `localhost:5432`, user `postgres`, and the database named after the user.
- `close(var db)`, `is_broken(db)`, `in_tx(db)`, `pid(db)`, `param(db, "server_version"): str?` (any run-time parameter the server reports), `take_notices(var db): [ServerMsg]` (the last 100 notices, such as `RAISE NOTICE` output).

A `Conn` is used through `var` functions, so keep it in a variable: `var db = pg.connect(..)?`, then `db.query(..)`. Don't use one connection from two tasks; use a `Pool`.

## Queries
Parameters are `$1`, `$2`, ... and the values are core `Value`s: `[Int(1), Str("x"), Null]`. Each value is sent as text, encoded for the type the server inferred for its `$n`:

| `Value` | becomes |
|---|---|
| `Null` | SQL NULL |
| `Bool`, `Int`, `Float` | the number or boolean (`NaN` and `±Infinity` included; a whole `Float` given for an integer parameter is sent as an integer) |
| `Str(s)` | the text as it is, so dates, times, UUIDs, numerics, intervals and raw JSON are passed as text: `Str("2024-01-01T00:00:00Z")` |
| `List(xs)` | an array literal (nested lists for multi-dimensional arrays), or `\x..` hex for a `bytea` parameter (a list of byte `Int`s), or JSON for a `json`/`jsonb` parameter |
| `Map(m)` | JSON. `to_value(x)` of any struct works for a `jsonb` column |

| function | returns |
|---|---|
| `query(var db, sql, args): [Row]!PgErr` | the rows |
| `exec(var db, sql, args): int!PgErr` | rows affected (or returned) |
| `get<T>(var db, sql, args): T!PgErr` | the first row decoded as `T`; `NoRows` if there is none |
| `find<T>(var db, sql, args): T?!PgErr` | the same, but none when there is no row |
| `all<T>(var db, sql, args): [T]!PgErr` | every row decoded as `T` |
| `one(var db, sql, args): Row!PgErr` | the first row; `NoRows` if there is none |
| `result(var db, sql, args): Rows!PgErr` | `Rows { cols, rows, affected, tag }`: the columns even when there are no rows, and the command tag |
| `script(var db, sql): [Rows]!PgErr` | several `;`-separated statements without parameters (migrations, DDL, `SET`), one result each |
| `pipeline(var db, [(sql, args)]): [Rows]!PgErr` | several statements in one round trip, as one implicit transaction: if one fails, none of them takes effect |
| `describe(var db, sql): ([int], [Column])!PgErr` | the inferred parameter type OIDs and the result columns, without running the statement |

`query`, `exec`, `get`, `find`, `all` and `one` also come without `args`. The type `T` comes from the annotation: `let n: int = db.get(..)?`. A one-column result decodes the column itself (`int`, `str`, `[int]`, ...); anything wider decodes as a struct whose field names match the column names. Use `as` in SQL to rename a column.

Every statement is prepared once per connection and cached by its SQL text, so a repeated query costs one round trip. When a table changes under a cached statement ("cached plan must not change result type"), or after `DEALLOCATE ALL`, the statement is prepared again and run again automatically, as long as no transaction is open.

## Rows and types
`Row { cols: [Column], vals: [Value] }`, where `Column { name, oid, table, attnum }`.
- `r.col<T>(name): T!PgErr`, `r.at<T>(i): T!PgErr`: a column decoded as `T`.
- `r.opt<T>(name): T?!PgErr`: a nullable column, none for NULL. Write `let note: str? = r.opt("note")?`. With `col`, the `str?` annotation makes `T` a plain `str`, so a NULL is an error.
- `r.value(name): Value?`, `r.value(): Value` (a `Map` of the whole row), `r.decode<T>(): T!PgErr`. A row prints as `Row { id: 1, name: "ann" }`.

Columns decode by type: `bool`, the integer types, `oid` and the float types become `Bool`, `Int` and `Float`. `json` and `jsonb` are parsed. `bytea` becomes a `List` of byte `Int`s. Arrays of any built-in type become `List`s, and NULL becomes `Null`. Everything else (`numeric`, `date`, `timestamp[tz]`, `time`, `interval`, `uuid`, `inet`, ...) is a `Str`, exactly as the server wrote it, so nothing is lost. When a typed decode doesn't fit, a second reading is tried:
- `numeric` becomes an `Int` when it is whole and fits, otherwise a `Float`. So `price: float` and `total: int` fields work, and `price: str` keeps the exact decimal.
- `date`, `time` and `timestamp`/`timestamptz` become the fields of `datetime.Date`, `datetime.Time` and `datetime.DateTime` (`{ms, offset_min}`), so fields of those types (or your own structs with the same fields) work. A `timestamp` without a time zone is read as UTC. A `timestamptz` arrives in the session's `TimeZone`; `ms` is always the true instant.

`pg.types` has the OID constants (`pg.types.INT4`, `TEXT`, `JSONB`, ...), `decode`/`encode` for one value, `quote_ident(name)` and `quote_literal(s)` for SQL you build as text, and the array and `bytea` codecs.

## Errors
`enum PgErr { Server(e: ServerMsg), Io(why), Protocol(why), Auth(why), Config(why), Param(why), Decode(why), NoRows }`. Errors print readably: `ERROR 23505: duplicate key value violates unique constraint "users_name_key" (Key (name)=(ann) already exists.)`.
- `Server`: the server rejected the statement, and the connection is still fine. `ServerMsg` has `severity`, `code` (SQLSTATE), `message`, and as optionals `detail`, `hint`, `position`, `where_`, `schema`, `table`, `column` and `constraint`. `fields` has all of them by protocol letter. `pg.code(e)` is the SQLSTATE, or `""` when the error didn't come from the server.
- `Io`: the connection is gone (`is_broken` is now true), so make a new one. A `Pool` does this for you.
- `Param`: the wrong number of arguments, or a value that doesn't fit its parameter. Nothing was sent.
- `Decode`: a row didn't fit the type you asked for; the message names the column.

## Transactions
- `tx<T>(var db, f: (var Conn) => T!): T!` runs `f` between `BEGIN` and `COMMIT`. If `f` fails, it rolls back and returns the error. Inside another `tx` (or after a manual `begin`) it uses a savepoint, so an inner failure undoes only the inner work. If a statement failed inside `f` and `f` handled the error but still returned a value, the server has already aborted the transaction, and `tx` reports that rather than claiming a commit.
- `begin`, `commit` and `rollback` are there for manual control. For isolation levels, run `db.script("set transaction isolation level serializable")?` first thing inside `tx`.

## Bulk data: COPY
- `copy_in(var db, "COPY t (a, b) FROM STDIN", data: str): int!PgErr` sends data in the statement's format (text by default: tab-separated, one row per line, `\N` for NULL) and returns the row count. `copy_in_chunks` takes `[str]` for data that comes in pieces.
- `copy_rows(var db, table, columns, rows: [[Value]]): int!PgErr` encodes the values for you (as for parameters) and copies them in. It is much faster than INSERTs for many rows. `table` may be `schema.table`.
- `copy_out(var db, "COPY (select ...) TO STDOUT WITH (FORMAT csv, HEADER)"): str!PgErr` returns everything the statement writes.

## LISTEN / NOTIFY
`listen(var db, channel)`, `unlisten`, `notify(var db, channel, payload)`. Notifications that arrive while other statements run are kept, and `notifications(var db): [Notification]` takes them without waiting. `wait(var db): Notification!PgErr` blocks until one arrives. `Notification { pid, channel, payload }`. Channel names are quoted, so they are case-sensitive.

## Cancelling
`db.canceler(): Canceler` is a value that can be handed to another task, and `cancel(c)` asks the server to stop whatever that connection is running. The statement then fails with SQLSTATE `57014`. For a plain time limit, `?statement_timeout=5s` in the URL is simpler.

## Pool
```auk
let p = pg.pool("postgres://app@localhost/app", 10)?      // nothing opened yet
let n: int = p.get("select count(*) from users", [])?
let done = await (0..100).map(i => work(p, i))             // tasks share the pool
let id: int = p.with(db => {                               // several statements on one connection
  db.tx(t => t.get("insert into t default values returning id")?)?
})?
p.close()
```
- `pool(url, size): Pool!PgErr`, or `pool(cfg, size)`. Connections open when first needed. A copy of a `Pool` (for example in another task) shares the same connections.
- `with<T>(p, f: (var Conn) => T!): T! uses net, rand` lends a connection, waiting when all are busy. A transaction `f` left open is rolled back. A connection that broke, or whose `f` panicked, is closed and replaced next time.
- `query`, `exec`, `get`, `all` and `find` on a `Pool` run one statement on a pooled connection.
- `close(p)` waits until every connection is back, closes them, and closes the pool.

## Not supported
- **TLS.** Postgres negotiates TLS in the middle of a connection, after an `SSLRequest`, and core `net` can't yet upgrade a TCP connection that is already open. So `sslmode=prefer` (the default) connects without TLS, and `sslmode=require`/`verify-full` fail with a `Config` error. Use it on a trusted network or through a tunnel for now.
- Unix-domain sockets (connect to `localhost` over TCP), Kerberos/GSSAPI/SSPI, SCRAM channel binding (`-PLUS`), and SASLprep normalization of non-ASCII passwords (ASCII passwords and most UTF-8 ones work).
- Binary-format results, and streaming rows through a cursor: a query's rows are read into memory. For huge results, use `COPY ... TO STDOUT` or `DECLARE` and `FETCH` in a transaction.
- Timeouts on the client side. Use `statement_timeout`, or run the work in a task and cancel it.

## Testing
`auk test src/lib.auk` runs the pure tests: the wire format, MD5, SCRAM (RFC 7677's exchange), PBKDF2, the type codecs and config parsing. Set `PG_TEST_URL=postgres://postgres@localhost/test` to also run the tests against a live server (a database the tests may create and drop tables in).
