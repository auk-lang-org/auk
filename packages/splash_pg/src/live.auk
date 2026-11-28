/// Tests against a running server. They run only when `PG_TEST_URL` names a database the tests
/// may create tables in (`PG_TEST_URL=postgres://postgres@localhost/test auk test`), and pass
/// trivially otherwise.

struct Cart { items: [str], total: int }

fn cart_update(c: Cart, splash.Click("add", v)): (Cart, [splash.Job]) =
  (Cart { items: c.items + [v], total: c.total + 1 }, [])
fn cart_update(c: Cart, _: splash.Event): (Cart, [splash.Job]) = (c, [])

fn cart_view(c: Cart): str = "{c.total}: {c.items.join(",")}"

async fn machine(s: splash.Sessions, store: splash.Store<Cart>): ()! =
  splash.run_sessions_with(s, () => Cart { items: [], total: 0 }, cart_update, cart_view, 10, store)

fn add(v: str): http.server.Req = http.server.request(
  "POST",
  "/",
  {"cookie": "splash-sid=cart-browser-1", "x-splash": "event"},
  splash.form(splash.Click("add", v)),
)

test "live: two machines share a session through the table" {
  let url = env.get("PG_TEST_URL") else return
  let db = pg.pool(url, 4)?
  let _ = db.exec("drop table if exists splash_test_sessions", [])?
  splash_pg.create_table(db, "splash_test_sessions")?
  let st: splash.Store<Cart> = splash_pg.store(db, "splash_test_sessions")?
  let (a, b) = (splash.sessions().shared(), splash.sessions().shared())
  let ta = machine(a, st)
  let tb = machine(b, st)
  assert splash.ask(a, add("tea")) == "1: tea"
  assert splash.ask(b, add("cake")) == "2: tea,cake"
  assert splash.ask(a, add("jam")) == "3: tea,cake,jam"
  let saved: str = db.get("select state::text from splash_test_sessions where id = $1", [
    Str("cart-browser-1"),
  ])?
  assert saved.contains("\"jam\"")
  // a state that no longer decodes starts fresh
  let _ = db.exec("update splash_test_sessions set state = '{{\"nope\": 1}}'", [])?
  assert splash.ask(b, add("new")) == "1: new"
  assert splash_pg.prune(db, "splash_test_sessions", 0)? == 1
  for s in [a, b] { s.ch.close() }
  await ta?
  await tb?
  let _ = db.exec("drop table splash_test_sessions", [])?
  let bad: splash.Store<Cart>! = splash_pg.store(db, "x; drop")
  assert bad is err(_)
}
