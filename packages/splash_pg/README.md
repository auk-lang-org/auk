# splash_pg

`splash` sessions kept in PostgreSQL: a `splash.Store` that saves each session's state as JSON
in a table. Sessions then survive restarts, and with `splash.sessions().shared()`, any machine
behind a load balancer can answer any browser, with no sticky routing.

**Effects:** `net`, `rand` (from `pg`). **Dependencies:** `splash`, `pg`, `json`, `http`.

```auk
struct Cart { items: [str] }    // a session's state: any `Data`

fn main(): int! uses net, rand, time, env {
  let db = pg.pool(env.get("DATABASE_URL") else "", 8)?
  splash_pg.create_table(db, "splash_sessions")?
  let store: splash.Store<Cart> = splash_pg.store(db, "splash_sessions")?
  let mine = splash.sessions().with_secret(env.get("SPLASH_KEY") else "").shared()
  let kids = [
    sup.child("sessions", () => splash.run_sessions_with(mine, init, update, view, 10_000, store)),
    sup.child("web", () => web(mine)),
  ]
  sup.run(kids, sup.one_for_one(10, 60_000))?
  0
}
```

- `create_table(db, table): ()!` makes the table if it isn't there: `id text primary key, state
  jsonb not null, saved timestamptz not null`.
- `store<S: Data>(db, table): splash.Store<S>!`: `load` reads a session's row and decodes it;
  `save` upserts it after each event. A row that no longer decodes as `S` (its type changed) is a
  fresh start. If the database can't be reached, `load` fails, and splash answers that request
  with a notice and changes nothing.
- `prune(db, table, days): int!` deletes the sessions not saved for `days` days, and returns how
  many went. Run it now and then (a timer task).
- Table names must be plain identifiers (letters, digits, `_`); anything else is an error.

Use a secret (`with_secret`) with a store: the session ids then stay the same across restarts.
The live tests run with `PG_TEST_URL=postgres://postgres@localhost/test auk test`.
