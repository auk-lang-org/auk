/// A tiny website, built to be edited while it runs:
///
///   auk run --live src/main.auk        then open http://localhost:8080
///
/// It counts each page's visitors, and everyone shares a ❤ button, a guestbook, a note anyone can
/// edit as they type, and an auk of the day. Each browser also has its own ledge board: drag an
/// auk between the pond, the cliff and the sea.
/// Supervised tasks share nothing and talk over channels:
/// - `counter` owns the state everyone shares (a `Stats`);
/// - `sessions` gives each browser a task of its own, holding what only that visitor sees (a `Mine`);
/// - `hub` pushes to open pages: after any click or edit, and after each `auk run --live` reload,
///   every open tab fetches at once (Server-Sent Events);
/// - `web` serves pages, each connection in a task of its own, asking `counter` and the visitor's
///   session for their parts of each page.
/// Pages are `splash` pages: they keep themselves current, so saved edits and other visitors'
/// clicks show up in open tabs without a reload.
/// See README.md for edits to try and what each one does to the running program.

/// What a request did: a visit to its page, a page refreshing itself (`Look`), or an event.
enum Act { Visit, Look, Like, Sign(name: str), Note(text: str), Pick(auk: str) }

/// A message to `counter`, answered on `reply` with what the page should show.
struct Hit { path: str, act: Act, reply: Chan<Shown> }

/// What a page shows.
/// `names`: the guestbook, newest first, each with its number (its key on the page).
struct Shown { visits: int, likes: int, names: [(int, str)], note: str, auk: str }

// ---- the counter: owns the state ----

/// The counter's state. TRY: add a field (`since: int`) and the counter task alone restarts.
struct Stats {
  hits: {str: int},
  total: int,
  likes: int,
  signed: int,
  names: [(int, str)],
  note: str,
  auk: str,
}

fn record(s: var Stats, path: str): int {
  s.hits[path] = (s.hits.get(path) else 0) + 1
  s.total += 1
  s.hits[path]
}

fn apply(s: var Stats, Visit, path: str) { let _ = record(&s, path) }
fn apply(_: var Stats, Look, _: str) {}
fn apply(s: var Stats, Like, _: str) { s.likes += 1 }
fn apply(s: var Stats, Sign(name), _: str) {
  let n = name.trim()
  if n != "" {
    s.signed += 1
    s.names = ([(s.signed, n)] + s.names).take(8)
  }
}
fn apply(s: var Stats, Note(text), _: str) {
  s.note = if text.len() > 200 { text[0..200] } else { text }
}
fn apply(s: var Stats, Pick(auk), _: str) {
  if AUKS.contains(auk) {
    s.auk = auk
  }
}

/// The auks to pick from.
let AUKS = ["razorbill", "puffin", "guillemot", "great auk (gone since 1844)"]

fn counter(hits: Chan<Hit>): ()! {
  var s = Stats { hits: {}, total: 0, likes: 0, signed: 0, names: [], note: "", auk: AUKS[0] }
  for h in hits {
    apply(&s, h.act, h.path)
    let visits = s.hits.get(h.path) else 0
    h.reply.send(Shown { visits, likes: s.likes, names: s.names, note: s.note, auk: s.auk })
  }
}

// ---- sessions: what only one visitor sees ----

/// The auks on the ledge board, and the ledges they can sit. Not `AUKS`: that list is the shared
/// picker, and it includes one that is gone.
let BIRDS = ["puffin", "razorbill", "guillemot"]
let LEDGES = ["pond", "cliff", "sea"]

fn start_places(): {str: str} {
  var p: {str: str} = {}
  p["puffin"] = "pond"
  p["razorbill"] = "cliff"
  p["guillemot"] = "sea"
  p
}

/// A fresh map. Assigning copies, and this writes only the copy.
fn put(places: {str: str}, card: str, col: str): {str: str} {
  var next = places
  next[card] = col
  next
}

/// True when `col` already holds two auks other than the one being dragged.
fn crowded(places: {str: str}, col: str, card: str): bool {
  var n = 0
  for bird in BIRDS {
    if bird != card && (places.get(bird) else "") == col { n += 1 }
  }
  n >= 2
}

/// A razorbill only sits the cliff. A ledge with two other auks is full.
fn can_land(places: {str: str}, card: str, col: str): bool {
  if !BIRDS.contains(card) || !LEDGES.contains(col) { return false }
  if card == "razorbill" && col != "cliff" { return false }
  !crowded(places, col, card)
}

/// One visitor's own state: the click count, where each auk sits, and which ledge a drag is
/// over. TRY: add a field and only the session tasks restart (each visitor's count and board
/// start over); the shared counts stay.
struct Mine { clicks: int, places: {str: str}, over_card: str, over_col: str }

fn mine_start(): Mine = Mine { clicks: 0, places: start_places(), over_card: "", over_col: "" }

/// Drop on a ledge the auk can land on moves it. A red ledge leaves it where it was. Either way
/// the hover is over.
fn settle(m: Mine, card: str, col: str): Mine {
  let places = if can_land(m.places, card, col) { put(m.places, card, col) } else { m.places }
  Mine { places, over_card: "", over_col: "", ..m }
}

fn mine_update(m: Mine, splash.Click("mine", _)): Mine = Mine { clicks: m.clicks + 1, ..m }
fn mine_update(m: Mine, splash.Enter("place", card, col)): Mine = Mine { over_card: card, over_col: col, ..m }
fn mine_update(m: Mine, splash.Leave("place", card, col)): Mine =
  if m.over_card == card && m.over_col == col { Mine { over_card: "", over_col: "", ..m } } else { m }
fn mine_update(m: Mine, splash.Drop("place", card, col)): Mine = settle(m, card, col)
fn mine_update(m: Mine, _: splash.Event): Mine = m

/// `ledge`, or `ledge ok` / `ledge bad` while `col` is the one under the pointer.
fn ledge_class(m: Mine, col: str): str {
  if m.over_col != col || m.over_card == "" { return "ledge" }
  if can_land(m.places, m.over_card, col) { "ledge ok" } else { "ledge bad" }
}

fn bird(id: str): str =
  "<article class=\"auk\" splash-key=\"{id}\" splash-drag=\"auk\" splash-value=\"{id}\">{splash.escape(id)}</article>"

fn birds_in(places: {str: str}, col: str): str =
  BIRDS.filter(b => (places.get(b) else "") == col).map(b => bird(b)).join("")

fn ledge(m: Mine, col: str): str = """
  <section class="{ledge_class(m, col)}" splash-key="{col}" splash-drop="place" splash-value="{col}">
    <h2>{splash.escape(col)}</h2>
    {birds_in(m.places, col)}
  </section>
  """

fn mine_view(m: Mine): str = """
  <p><button splash-click="mine">just for me</button>
  You've clicked it <b>{m.clicks}</b> time(s). Only this browser sees that.</p>
  <p>Drag an auk onto a ledge. It turns green when the auk can land, red when it can't.
  Only a drop moves it, and only this browser sees the board.</p>
  <div class="board">{LEDGES.map(col => ledge(m, col)).join("")}</div>
  """

fn sessions(s: splash.Sessions): ()! =
  splash.run_sessions(s, mine_start, mine_update, mine_view, 1000)

// ---- the web server: stateless ----

/// The site's colors, on top of splash's defaults (the rest is in static/site.css). TRY: change a
/// color and save: open tabs restyle without a reload.
let CSS = splash.BASE_CSS + r"""
  body { background: #fdf6e3; color: #333; }
  @media (prefers-color-scheme: dark) { body { background: #1d2021; color: #ebdbb2; } }
  """

/// A file of `static/`, or none.
fn read_static(name: str): str? uses fs = match fs.read("static/{name}") {
  ok(text) => some(text)
  err(_) => none
}

/// How every page looks: read on each request, so an edit to static/site.css shows up live.
fn look(hub: splash.Hub, log: splash.Log): splash.Page uses fs = splash
  .titled("live-site")
  .with_css(CSS)
  .with_link(splash.asset("site.css", read_static("site.css") else ""))
  .with_hub(hub)
  .with_log(log)

/// The live part of the page. TRY: change the text or the colors and save: open tabs update,
/// the counts stay.
fn view(path: str, s: Shown, mine: str): str = """
  <h1>🦆 Hello from Auk</h1>
  <p>You are visitor <b>{s.visits}</b> of <code>{splash.escape(path)}</code>.</p>
  <p><button class="like" splash-click="like">❤ {s.likes}</button></p>
  {mine}
  <form splash-submit="sign">
    <input name="name" placeholder="your name" autocomplete="off">
    <button>sign the guestbook</button>
  </form>
  <ul>{s.names.map((k, n) => "<li splash-key=\"{k}\">{splash.escape(n)}</li>").join("")}</ul>
  <p>A note anyone can edit (other tabs see it as you type):</p>
  <input class="note" splash-input="note" value="{splash.escape(s.note)}" placeholder="say something" autocomplete="off">
  <blockquote>{splash.escape(s.note)}</blockquote>
  <p>Auk of the day:
    <select splash-change="auk">{AUKS.map(d => option(d, s.auk)).join("")}</select>
  </p>
  <nav splash-nav><a href="/">home</a> · <a href="/pond">pond</a> · <a href="/boom" splash-nav="off">boom</a></nav>
  """

fn option(d: str, chosen: str): str {
  let sel = if d == chosen { " selected" } else { "" }
  "<option{sel}>{splash.escape(d)}</option>"
}

/// What `req` did.
fn act(req: http.server.Req): Act = match splash.event(req) {
  some(splash.Click("like", _)) => Like
  some(splash.Submit("sign", fields)) => Sign(fields.get("name") else "")
  some(splash.Input("note", text)) => Note(text)
  some(splash.Change("auk", d)) => Pick(d)
  some(_) => Look
  none => if splash.is_poll(req) { Look } else { Visit }
}

/// The tasks and channels a request needs.
struct Site { hits: Chan<Hit>, mine: splash.Sessions, hub: splash.Hub, log: splash.Log }

fn handle(req: http.server.Req, site: Site): http.server.Reply uses fs {
  match splash.stream(req, site.hub) {
    some(r) => return r
    none => {}
  }
  match splash.static(req, f => read_static(f)) {
    some(r) => return http.server.Whole(r)
    none => {}
  }
  // TRY: `/boom` crashes this request's task: only its own connection drops, nothing restarts
  if req.path == "/boom" {
    let xs: [int] = []
    let _ = xs[1]
  }
  let reply: Chan<Shown> = chan()
  site.hits.send(Hit { path: req.path, act: act(req), reply })
  let shown = reply.recv() else Shown { visits: 0, likes: 0, names: [], note: "", auk: "" }
  let page = view(req.path, shown, splash.ask(site.mine, req))
  let resp = splash.answer(req, look(site.hub, site.log), page)
  match splash.event(req) {
    some(splash.Submit("sign", fields)) when (fields.get("name") else "").trim() != "" =>
      http.server.Whole(splash.flash(resp, "Thanks for signing!"))
    _ => http.server.Whole(resp)
  }
}

fn web(site: Site, port: int): ()! uses net, fs {
  eprint("listening on http://localhost:{port}")
  await http.server.serve_live("", port, req => handle(req, site))
}

// ---- main: starts the tree ----

fn main(): int! uses net, time, env, fs {
  let port = int.parse(env.get("PORT") else "8080") else 8080
  let hits: Chan<Hit> = chan()
  // SPLASH_LOG=info (or debug): what splash sends and receives, here and in the browser console
  let log = splash.log_level(env.get("SPLASH_LOG") else "")
  let site = Site {
    hits,
    mine: splash.sessions().with_log(log),
    hub: splash.hub().with_log(log),
    log,
  }
  let kids = [
    sup.child("counter", () => counter(site.hits)),
    sup.child("sessions", () => sessions(site.mine)),
    sup.child("hub", () => splash.run_hub(site.hub)),
    sup.child("web", () => web(site, port)),
  ]
  sup.run(kids, sup.one_for_one(10, 6_000))?
  0
}

/// The html of one ledge, from its `splash-value` through the end of that section.
fn ledge_html(html: str, col: str): str {
  let mark = "splash-value=\"{col}\""
  let i = html.find(mark) else return ""
  let rest = html[i + mark.len()..html.len()]
  let j = rest.find("</section>") else return rest
  rest[0..j]
}

test "an auk lands on a green ledge and stays off a red one" {
  let m = mine_start()
  let page = mine_view(m)
  assert page.contains("splash-drag=\"auk\"") && page.contains("splash-drop=\"place\"")
  assert ledge_html(page, "pond").contains("puffin")
  assert ledge_html(page, "cliff").contains("razorbill")
  assert ledge_html(page, "sea").contains("guillemot")

  let over = mine_update(m, splash.Enter("place", "puffin", "sea"))
  assert over.over_card == "puffin" && over.over_col == "sea"
  assert can_land(over.places, "puffin", "sea")
  assert mine_view(over).contains("ledge ok")
  let stale = mine_update(over, splash.Leave("place", "puffin", "pond"))
  assert stale.over_col == "sea"
  let left = mine_update(over, splash.Leave("place", "puffin", "sea"))
  assert left.over_card == "" && (left.places.get("puffin") else "") == "pond"

  let moved = mine_update(m, splash.Drop("place", "puffin", "sea"))
  assert (moved.places.get("puffin") else "") == "sea" && moved.over_card == ""
  assert (m.places.get("puffin") else "") == "pond"
  let moved_page = mine_view(moved)
  assert ledge_html(moved_page, "sea").contains("puffin")
  assert !ledge_html(moved_page, "pond").contains("puffin")

  let no = mine_update(m, splash.Drop("place", "razorbill", "pond"))
  assert (no.places.get("razorbill") else "") == "cliff"
  assert mine_view(mine_update(m, splash.Enter("place", "razorbill", "pond"))).contains("ledge bad")

  let m1 = mine_update(m, splash.Drop("place", "puffin", "cliff"))
  assert !can_land(m1.places, "guillemot", "cliff")
  let crowded = mine_update(m1, splash.Enter("place", "guillemot", "cliff"))
  assert mine_view(crowded).contains("ledge bad")
  let stayed = mine_update(m1, splash.Drop("place", "guillemot", "cliff"))
  assert (stayed.places.get("guillemot") else "") == "sea"
}
