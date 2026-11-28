/// splash sessions kept in PostgreSQL: a `splash.Store` that saves each session's state as JSON
/// in a table, so sessions survive restarts and, with `splash.sessions().shared()`, any machine
/// can answer any browser.

/// Is `name` a plain SQL identifier (letters, digits and `_`, not starting with a digit)? Table
/// names go into the SQL text, so nothing else is let through.
fn plain(name: str): bool = name != "" &&
  name.len() <= 63 &&
  !name.chars()[0].is_digit() &&
  name.chars().all(
    c => c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' || c == '_',
  )

/// Creates `table` for sessions if it isn't there: `id text primary key, state jsonb, saved
/// timestamptz`.
pub fn create_table(db: pg.Pool, table: str): ()! uses net, rand {
  if !plain(table) { fail("not a plain table name: {table}") }
  let _ = db.exec(
    "create table if not exists {table} (id text primary key, state jsonb not null, saved timestamptz not null default now())",
    [],
  )?
}

/// A store keeping each session's state in `table` (made by `create_table`), as JSON: pass it to
/// `splash.run_sessions_with`. The state's type must be `Data` (plain structs, enums, lists and
/// maps of them). A state that no longer decodes (its type changed) starts fresh from `init()`.
/// If the database can't be reached, loading fails, and the session answers with a notice and
/// changes nothing until it can.
pub fn store<S: Data>(db: pg.Pool, table: str): splash.Store<S>! uses net, rand {
  if !plain(table) { fail("not a plain table name: {table}") }
  let get = "select state::text from {table} where id = $1"
  let put = "insert into {table} (id, state, saved) values ($1, $2::jsonb, now()) on conflict (id) do update set state = excluded.state, saved = now()"
  splash.Store {
    load: id => {
      let text: str? = db.find(get, [Str(id)])!
      match text {
        some(t) => match json.decode(t) {
          ok(s) => some(s)
          err(e) => {
            eprint("splash_pg: session {id}'s saved state no longer decodes ({e}); it starts fresh")
            none
          }
        }
        none => none
      }
    },
    save: (id, s) => {
      let _ = db.exec(put, [Str(id), Str(json.encode(s))])!
    },
  }
}

/// Deletes the sessions in `table` not saved for `days` days. Returns how many went.
pub fn prune(db: pg.Pool, table: str, days: int): int! uses net, rand {
  if !plain(table) { fail("not a plain table name: {table}") }
  db.exec("delete from {table} where saved < now() - make_interval(days => $1)", [Int(days)])
}

test "table names must be plain" {
  assert plain("splash_sessions") && plain("s2")
  assert !plain("") && !plain("2s") && !plain("a; drop table x") && !plain("a.b") && !plain("é")
}
