/// Tests against a running server. They run only when `PG_TEST_URL` names a database the
/// tests may create tables in (`PG_TEST_URL=postgres://postgres@localhost/test auk test`),
/// and pass trivially otherwise.

struct Item { id: int, name: str, price: float, tags: [str], note: str? }

struct Stamp { d: Date, ts: DateTime, tz: DateTime, t: Time }
struct Date { year: int, month: int, day: int }
struct Time { hour: int, minute: int, second: int, ms: int }
struct DateTime { ms: int, offset_min: int }

/// Cancels `c`'s statement once another connection sees it running.
async fn cancel_when_active(url: str, c: pg.Canceler): ()! uses net, rand {
  var watch = pg.connect(url)?
  loop {
    let n: int = watch.get(
      "select count(*) from pg_stat_activity where pid = $1 and state = 'active'",
      [Int(c.pid)],
    )?
    if n > 0 { break }
  }
  watch.close()
  c.cancel()?
}

test "live: scalars round trip" {
  let url = env.get("PG_TEST_URL") else return
  var db = pg.connect(url)?
  let r = db.one(
    "select $1::int2 a, $2::int4 b, $3::int8 c, $4::float8 d, $5::bool e, $6::text f, $7::numeric g, $8::bytea h, $9::uuid i, $10::jsonb j, $11::json k, $12::text l",
    [
      Int(-3),
      Int(70000),
      Int(9_000_000_000),
      Float(2.5),
      Bool(true),
      Str("héllo ✓"),
      Str("12345.678901234567890"),
      List([Int(0), Int(1), Int(255)]),
      Str("a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11"),
      Map({"x": List([Int(1), Null, Str("s")])}),
      Bool(false),
      Null,
    ],
  )?
  assert r.vals == [
    Int(-3),
    Int(70000),
    Int(9_000_000_000),
    Float(2.5),
    Bool(true),
    Str("héllo ✓"),
    Str("12345.678901234567890"),
    List([Int(0), Int(1), Int(255)]),
    Str("a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11"),
    Map({"x": List([Int(1), Null, Str("s")])}),
    Bool(false),
    Null,
  ]
  let f: float = r.col("g")?
  assert f > 12345.6 && f < 12345.7
  let exact: str = r.col("g")?
  assert exact == "12345.678901234567890"
  let l: str? = r.opt("l")?
  assert l == none
  let f2: str? = r.opt("f")?
  assert f2 == some("héllo ✓")
  let plain: int!pg.PgErr = r.col("l")
  assert plain is err(_)  // NULL into a plain int is an error
  let specials = db.one("select 'NaN'::float8, 'Infinity'::float8, $1::float8", [
    Float(-1.0 / 0.0),
  ])?
  assert specials.vals[1] == Float(1.0 / 0.0)
  assert specials.vals[2] == Float(-1.0 / 0.0)
  db.close()
}

test "live: arrays" {
  let url = env.get("PG_TEST_URL") else return
  var db = pg.connect(url)?
  let r = db.one(
    "select $1::int[] a, $2::text[] b, $3::int[] c, array[[1,2],[3,4]] d, $4::bytea[] e, $5::jsonb[] f",
    [
      List([Int(1), Null, Int(3)]),
      List([Str("a,b"), Str("q\"x"), Str("NULL"), Str(""), Str("back\\slash"), Str("{{br}}")]),
      List([]),
      List([List([Int(7)]), List([Int(8), Int(9)])]),
      List([Map({"a": Int(1)})]),
    ],
  )?
  assert r.vals[0] == List([Int(1), Null, Int(3)])
  assert r.vals[1] ==
    List([Str("a,b"), Str("q\"x"), Str("NULL"), Str(""), Str("back\\slash"), Str("{{br}}")])
  assert r.vals[2] == List([])
  assert r.vals[3] == List([List([Int(1), Int(2)]), List([Int(3), Int(4)])])
  assert r.vals[4] == List([List([Int(7)]), List([Int(8), Int(9)])])
  assert r.vals[5] == List([Map({"a": Int(1)})])
  let ids: [int] = db.get("select array_agg(g) from generate_series(1, 4) g")?
  assert ids == [1, 2, 3, 4]
  let any: int = db.get("select count(*) from generate_series(1, 10) g where g = any($1)", [
    List([Int(2), Int(5), Int(50)]),
  ])?
  assert any == 2
  db.close()
}

test "live: dates and times" {
  let url = env.get("PG_TEST_URL") else return
  var db = pg.connect(url)?
  let _ = db.script("set timezone = 'UTC'")?
  let s: Stamp = db.get("select date '2024-02-29' d, timestamp '2024-02-29 13:14:15.678' ts, timestamptz '2024-02-29 13:14:15+05:30' tz, time '01:02:03.5' t")?
  assert s.d == Date { year: 2024, month: 2, day: 29 }
  assert s.ts == DateTime { ms: 1_709_212_455_678, offset_min: 0 }
  assert s.tz == DateTime { ms: 1_709_192_655_000, offset_min: 0 }
  assert s.t == Time { hour: 1, minute: 2, second: 3, ms: 500 }
  let text: str = db.get("select date '2024-02-29'")?
  assert text == "2024-02-29"
  let iv: str = db.get("select interval '1 day 2 hours'")?
  assert iv == "1 day 02:00:00"
  // timestamps go in as text
  let back: str = db.get("select ($1::timestamptz)::text", [Str("2024-01-01T00:00:00Z")])?
  assert back == "2024-01-01 00:00:00+00"
  db.close()
}

test "live: query, exec, get, find, all" {
  let url = env.get("PG_TEST_URL") else return
  var db = pg.connect(url)?
  let _ = db.script("drop table if exists pg_items; create table pg_items (id serial primary key, name text not null unique, price numeric(8,2) not null, tags text[] not null default '{{}}', note text)")?
  assert db.exec("insert into pg_items (name, price, tags) values ($1, $2, $3), ($4, $5, $6)", [
    Str("bolt"),
    Float(0.25),
    List([Str("metal")]),
    Str("gear"),
    Int(12),
    List([]),
  ])? ==
    2
  let id: int = db.get(
    "insert into pg_items (name, price, note) values ($1, $2, $3) returning id",
    [Str("belt"), Float(30.5), Str("leather")],
  )?
  assert id == 3
  let items: [Item] = db.all("select * from pg_items order by id")?
  assert items.map(i => i.name) == ["bolt", "gear", "belt"]
  assert items[0].price == 0.25
  assert items[0].tags == ["metal"]
  assert items[2].note == some("leather")
  let gear: Item = db.get("select * from pg_items where name = $1", [Str("gear")])?
  assert gear.price == 12.0
  let missing: Item? = db.find("select * from pg_items where name = $1", [Str("nope")])?
  assert missing == none
  let gone: Item!pg.PgErr = db.get("select * from pg_items where id = -1")
  assert gone is err(NoRows)
  let name: str = db.get("select name from pg_items where id = $1", [Int(2)])?
  assert name == "gear"
  let rows = db.query("select id, name from pg_items where price > $1 order by id", [Float(1.0)])?
  assert rows.len() == 2
  let n: str = rows[0].col("name")?
  assert n == "gear"
  let first: int = rows[1].at(0)?
  assert first == 3
  assert rows[0].value("name") == some(Value.Str("gear"))
  let res = db.result("update pg_items set price = price * 2 where price < $1", [Int(20)])?
  assert res.affected == 2
  assert res.tag == "UPDATE 2"
  let empty = db.result("select id, name from pg_items where false", [])?
  assert empty.cols.map(c => c.name) == ["id", "name"]
  assert empty.rows.len() == 0
  let (params, cols) = db.describe("select name from pg_items where id = $1 and price > $2")?
  assert params == [pg.types.INT4, pg.types.NUMERIC]
  assert cols[0].oid == pg.types.TEXT
  let _ = db.script("drop table pg_items")?
  db.close()
}

test "live: errors keep the connection usable" {
  let url = env.get("PG_TEST_URL") else return
  var db = pg.connect(url)?
  match db.query("select * from no_such_table") {
    err(Server(m)) => {
      assert m.code == "42P01"
      assert m.position == some(15)
      assert m.severity == "ERROR"
    }
    other => fail("expected a server error, got {other}")
  }
  match db.query("select $1::int", [Int(1), Int(2)]) {
    err(Param(why)) => assert why.contains("1 parameters but 2")
    other => fail("expected a parameter error, got {other}")
  }
  match db.query("select $1::int", [Str("abc")]) {
    err(e) => assert pg.code(e) == "22P02"
    ok(_) => fail("expected invalid input")
  }
  match db.exec("select 1/0") {
    err(e) => assert "{e}".contains("division by zero")
    ok(_) => fail("expected division by zero")
  }
  let one: int = db.get("select 1")?
  assert one == 1
  assert !db.is_broken()
  assert !db.in_tx()
  db.close()
  assert db.is_broken()
  assert db.query("select 1") is err(Io(_))
  assert pg.connect("postgres://127.0.0.1:1/x") is err(Io(_))
  assert pg.connect("postgres://h/x?sslmode=require") is err(Config(_))
}

test "live: transactions and savepoints" {
  let url = env.get("PG_TEST_URL") else return
  var db = pg.connect(url)?
  let _ = db.script("drop table if exists pg_tx; create table pg_tx (n int primary key)")?
  let v: int = db.tx(t => {
    t.exec("insert into pg_tx values (1)")?
    assert t.in_tx()
    5
  })?
  assert v == 5
  assert !db.in_tx()
  let failed: int! = db.tx(t => {
    t.exec("insert into pg_tx values (2)")?
    fail("changed my mind")
  })
  assert failed is err(_)
  // nested: the inner failure is undone, the outer work is kept
  let _: int = db.tx(
    t => {
      t.exec("insert into pg_tx values (3)")?
      let inner: int! = t.tx(
        u => {
          u.exec("insert into pg_tx values (4)")?
          u.exec("insert into pg_tx values (3)")?  // duplicate: fails
          0
        },
      )
      assert inner is err(_)
      t.exec("insert into pg_tx values (5)")?
      0
    },
  )?
  let ns: [int] = db.all("select n from pg_tx order by n")?
  assert ns == [1, 3, 5]
  // manual
  db.begin()?
  db.exec("insert into pg_tx values (6)")?
  db.rollback()?
  let c: int = db.get("select count(*) from pg_tx where n = 6")?
  assert c == 0
  let _ = db.script("drop table pg_tx")?
  db.close()
}

test "live: script and pipeline" {
  let url = env.get("PG_TEST_URL") else return
  var db = pg.connect(url)?
  let rs = db.script("drop table if exists pg_p; create table pg_p (n int unique); insert into pg_p values (1), (2); select n from pg_p order by n")?
  assert rs.len() == 4
  assert rs[2].affected == 2
  assert rs[3].rows.map(r => r.vals[0]) == [Int(1), Int(2)]
  let out = db.pipeline([
    ("insert into pg_p values ($1)", [Int(3)]),
    ("select count(*) from pg_p", []),
    ("update pg_p set n = n + $1 where n > $2", [Int(10), Int(1)]),
  ])?
  assert out.len() == 3
  assert out[0].affected == 1
  assert out[1].rows[0].vals[0] == Int(3)
  assert out[2].affected == 2
  // atomic: the second statement fails, so the first is undone
  let bad = db.pipeline([
    ("insert into pg_p values ($1)", [Int(100)]),
    ("insert into pg_p values ($1)", [Int(1)]),
  ])
  assert bad is err(_)
  let c: int = db.get("select count(*) from pg_p where n = 100")?
  assert c == 0
  let _ = db.script("drop table pg_p")?
  db.close()
}

test "live: copy" {
  let url = env.get("PG_TEST_URL") else return
  var db = pg.connect(url)?
  let _ = db.script("drop table if exists pg_copy; create table pg_copy (id int, name text, tags text[])")?
  assert db.copy_in("COPY pg_copy (id, name) FROM STDIN", "1\tone\n2\t\\N\n")? == 2
  assert db.copy_rows("pg_copy", ["id", "name", "tags"], [
    [Int(3), Str("tab\there"), List([Str("x"), Str("y z")])],
    [Int(4), Str("new\nline\\"), Null],
  ])? ==
    2
  let names: [str?] = db.all("select name from pg_copy order by id")?
  assert names == [some("one"), none, some("tab\there"), some("new\nline\\")]
  let tags: [str] = db.get("select tags from pg_copy where id = 3")?
  assert tags == ["x", "y z"]
  let out = db.copy_out("COPY (select id, name from pg_copy where id <= 2 order by id) TO STDOUT")?
  assert out == "1\tone\n2\t\\N\n"
  let csv = db.copy_out("COPY (select 1 a, 'x,y' b) TO STDOUT WITH (FORMAT csv, HEADER)")?
  assert csv == "a,b\n1,\"x,y\"\n"
  assert db.copy_in("COPY pg_copy (id) FROM STDIN", "not a number\n") is err(_)
  assert db.copy_in("select 1", "") is err(_)
  // COPY FROM STDIN through query fails cleanly, and the connection stays in step
  assert db.query("COPY pg_copy (id) FROM STDIN") is err(_)
  assert db.pipeline([("COPY pg_copy (id) FROM STDIN", [])]) is err(_)
  assert db.script("COPY pg_copy (id) FROM STDIN") is err(_)
  let n: int = db.get("select count(*) from pg_copy")?
  assert n == 4
  let _ = db.script("drop table pg_copy")?
  db.close()
}

test "live: listen and notify" {
  let url = env.get("PG_TEST_URL") else return
  var a = pg.connect(url)?
  var b = pg.connect(url)?
  a.listen("Jobs")?
  b.notify("Jobs", "first")?
  b.notify("Jobs", "second")?
  let n1 = a.wait()?
  assert n1.channel == "Jobs"
  assert n1.payload == "first"
  assert n1.pid == b.pid()
  // the second arrives with the next statement's reply
  let _: int = a.get("select 1")?
  assert a.notifications().map(n => n.payload) == ["second"]
  a.unlisten("Jobs")?
  a.close()
  b.close()
}

test "live: notices" {
  let url = env.get("PG_TEST_URL") else return
  var db = pg.connect(url)?
  let _ = db.script("do $$ begin raise notice 'hello %', 42; end $$")?
  let ns = db.take_notices()
  assert ns.len() == 1
  assert ns[0].message == "hello 42"
  assert ns[0].severity == "NOTICE"
  assert db.take_notices() == []
  db.close()
}

test "live: cancel" {
  let url = env.get("PG_TEST_URL") else return
  var db = pg.connect(url)?
  let t = cancel_when_active(url, db.canceler())
  let r = db.exec("select pg_sleep(10)")
  await t?
  match r {
    err(e) => assert pg.code(e) == "57014"
    ok(_) => fail("expected the statement to be cancelled")
  }
  let one: int = db.get("select 1")?
  assert one == 1
  db.close()
}

test "live: stale cached statements are prepared again" {
  let url = env.get("PG_TEST_URL") else return
  var db = pg.connect(url)?
  let _ = db.script("drop table if exists pg_stale; create table pg_stale (a int); insert into pg_stale values (1)")?
  assert db.query("select * from pg_stale")?[0].vals == [Int(1)]
  let _ = db.script("alter table pg_stale add column b int default 2")?
  assert db.query("select * from pg_stale")?[0].vals == [Int(1), Int(2)]
  let _ = db.script("deallocate all")?
  assert db.query("select * from pg_stale")?[0].vals == [Int(1), Int(2)]
  let _ = db.script("drop table pg_stale")?
  db.close()
}

test "live: statement cache limit and no cache" {
  let url = env.get("PG_TEST_URL") else return
  var db = pg.connect(
    url + if url.contains("?") { "&" } else { "?" } + "statement_cache_capacity=3",
  )?
  for i in 0..10 {
    let n: int = db.get("select {i} + $1::int", [Int(1)])?
    assert n == i + 1
  }
  let held: int = db.get("select count(*) from pg_prepared_statements")?
  assert held <= 4
  db.close()
  var nc = pg.connect(
    url + if url.contains("?") { "&" } else { "?" } + "statement_cache_capacity=0",
  )?
  for i in 0..3 {
    let n: int = nc.get("select $1::int * 2", [Int(i)])?
    assert n == i * 2
  }
  let none_held: int = nc.get("select count(*) from pg_prepared_statements")?
  assert none_held == 0
  let out = nc.pipeline([("select $1::int", [Int(1)]), ("select $1::text", [Str("two")])])?
  assert out[0].rows[0].vals == [Int(1)]
  assert out[1].rows[0].vals == [Str("two")]
  nc.close()
}

test "live: large results and values" {
  let url = env.get("PG_TEST_URL") else return
  var db = pg.connect(url)?
  let rows = db.query("select g, md5(g::text) from generate_series(1, 20000) g")?
  assert rows.len() == 20000
  assert rows[19999].vals[0] == Int(20000)
  let big = "x".repeat(3_000_000)
  let len: int = db.get("select length($1::text)", [Str(big)])?
  assert len == 3_000_000
  let back: str = db.get("select repeat('é', 1000000)")?
  assert back.len() == 1_000_000
  db.close()
}

test "live: pool" {
  let url = env.get("PG_TEST_URL") else return
  let p = pg.pool(url, 3)?
  let _ = p.exec("drop table if exists pg_pool", [])?
  let _ = p.exec("create table pg_pool (n int)", [])?
  let tasks = (0..12).map(i => pool_insert(p, i))
  let done = await tasks
  for d in done { d? }
  let n: int = p.get("select count(*) from pg_pool", [])?
  assert n == 12
  let pids: int = p.get(
    "select count(distinct pid) from pg_stat_activity where datname = current_database() and application_name = ''",
    [],
  )?
  assert pids >= 1
  // an error inside `with` leaves the pool usable; an open transaction is rolled back
  let bad: int! = p.with(db => {
    db.begin()?
    db.exec("insert into pg_pool values (99)")?
    fail("oops")
  })
  assert bad is err(_)
  let none99: int = p.get("select count(*) from pg_pool where n = 99", [])?
  assert none99 == 0
  let _ = p.exec("drop table pg_pool", [])?
  p.close()
}

async fn pool_insert(p: pg.Pool, i: int): ()! uses net, rand {
  let _ = p.exec("insert into pg_pool values ($1)", [Int(i)])?
}

test "live: hosts are tried in order" {
  let url = env.get("PG_TEST_URL") else return
  let good = url.strip_prefix("postgres://") else return
  // a closed port first, then the real server
  var db = pg.connect("postgres://" + good.replace("@", "@127.0.0.1:1,"))?
  let one: int = db.get("select 1")?
  assert one == 1
  db.close()
}
