/// A seabird log for three colonies, built to be edited while it runs:
///
///   auk run --live src/main.auk        then open http://localhost:8080
///
/// Everyone shares the log: post a sighting on Skomer and every tab showing Skomer has it at once,
/// while tabs on Farne or Lunga stay idle (splash topics). Each colony page has tabs that switch
/// in the page with no trip to the server, a field guide that opens and closes the same way, a
/// filter that sends as you type (throttled), a log of past years that loads more as you scroll,
/// and a CSV import with a size limit and a progress bar. Each browser has its own menu and its
/// own list of species seen.
/// Supervised tasks share nothing and talk over channels:
/// - `colonies` owns the shared log, and each visitor's filter and how far down the log they are;
/// - `sessions` gives each browser a task of its own, holding its menu and its species list;
/// - `hub` pushes to open pages, by topic, and remembers recent views so answers can be diffs;
/// - `web` serves pages, each connection in a task of its own.
/// See README.md for edits to try and what each one does to the running program.

/// The colonies, each a page at /c/<name>.
let COLONIES = ["skomer", "farne", "lunga"]

/// The birds a sighting can be of.
let BIRDS = ["puffin", "razorbill", "guillemot", "fulmar", "kittiwake", "shag"]

/// How many rows of the old log a page gets at a time.
let PAGE = 25

/// How far back the old log goes (rows).
let ARCHIVE = 300

// ---- the shared log ----

/// One sighting: where, what, how many, who saw it, and the browser that posted it (only that
/// browser may delete it).
struct Sighting { id: int, colony: str, bird: str, count: int, who: str, note: str, sid: str }

/// What a visitor has set: their filter, and how many old-log rows each colony page has shown.
struct Prefs { filter: str, upto: {str: int} }

/// What a request did.
/// - `Look(fresh)`: show the page; `fresh` for a visit or a move (the old log starts over).
/// - `Post`, `Remove`, `Import`: change the log. `More`: the old log scrolled to its end.
/// - `Filter`: the visitor typed in the filter.
enum Act {
  Look(fresh: bool),
  Post(bird: str, count: int, who: str, note: str),
  Remove(id: int),
  Import(rows: [(str, int, str)], who: str),
  More,
  Filter(text: str),
}

/// A message to `colonies`, answered on `reply`.
struct Hit { colony: str, sid: str, act: Act, reply: Chan<Shown> }

/// What a page shows. `recent`: the colony's sightings that match the filter, newest first.
/// `totals`: sightings per colony (for the home page). `upto`: old-log rows shown so far.
struct Shown { recent: [Sighting], totals: {str: int}, upto: int, filter: str }

/// The shared state. TRY: add a field (`since: int`, and `since: 0` in `colonies`) and only the
/// `colonies` task restarts; the sessions, the hub and open pages carry on.
struct Log { sightings: [Sighting], next: int, prefs: {str: Prefs} }

fn seed(): [Sighting] = [
  Sighting {
    id: 3,
    colony: "skomer",
    bird: "puffin",
    count: 40,
    who: "Ann",
    note: "on the cliff top",
    sid: "",
  },
  Sighting {
    id: 2,
    colony: "farne",
    bird: "shag",
    count: 3,
    who: "Bo",
    note: "drying wings",
    sid: "",
  },
  Sighting { id: 1, colony: "lunga", bird: "razorbill", count: 12, who: "Cy", note: "", sid: "" },
]

fn prefs_of(l: Log, sid: str): Prefs = l.prefs.get(sid) else Prefs { filter: "", upto: {} }

fn set_prefs(l: var Log, sid: str, p: Prefs) {
  if sid == "" { return }
  // one entry per browser; a crowd of browsers starts the map over rather than grow it forever
  if l.prefs.len() > 5000 && !l.prefs.contains(sid) { l.prefs = {} }
  l.prefs[sid] = p
}

fn with_upto(p: Prefs, colony: str, n: int): Prefs {
  var upto = p.upto
  upto[colony] = min(n, ARCHIVE)
  Prefs { upto, ..p }
}

fn add(l: var Log, h: Hit, bird: str, count: int, who: str, note: str) {
  if !BIRDS.contains(bird) || count < 1 { return }
  let name = if who.trim() == "" { "someone" } else { who.trim() }
  l.next += 1
  let s = Sighting {
    id: l.next,
    colony: h.colony,
    bird,
    count,
    who: name,
    note: note.trim(),
    sid: h.sid,
  }
  l.sightings = ([s] + l.sightings).take(500)
}

fn apply(l: var Log, h: Hit) {
  let p = prefs_of(l, h.sid)
  match h.act {
    Look(fresh) => if fresh { set_prefs(&l, h.sid, with_upto(p, h.colony, PAGE)) }
    Post(bird, count, who, note) => add(&l, h, bird, count, who, note)
    Remove(id) => l.sightings = l.sightings.filter(s => !(s.id == id && s.sid == h.sid))
    Import(rows, who) => for (bird, count, note) in rows { add(&l, h, bird, count, who, note) }
    More => set_prefs(&l, h.sid, with_upto(p, h.colony, (p.upto.get(h.colony) else PAGE) + PAGE))
    Filter(text) => set_prefs(&l, h.sid, Prefs { filter: text.trim().lower(), ..p })
  }
}

fn matches(s: Sighting, filter: str): bool = filter == "" ||
  s.bird.contains(filter) ||
  s.note.lower().contains(filter) ||
  s.who.lower().contains(filter)

fn shown(l: Log, h: Hit): Shown {
  let p = prefs_of(l, h.sid)
  var totals: {str: int} = {}
  for s in l.sightings { totals[s.colony] = (totals.get(s.colony) else 0) + 1 }
  let recent = l.sightings.filter(s => s.colony == h.colony && matches(s, p.filter)).take(30)
  Shown { recent, totals, upto: p.upto.get(h.colony) else PAGE, filter: p.filter }
}

fn colonies(hits: Chan<Hit>): ()! {
  var l = Log { sightings: seed(), next: 3, prefs: {} }
  for h in hits {
    apply(&l, h)
    h.reply.send(shown(l, h))
  }
}

/// Row `i` of a colony's old log: made up, the same every time, so it needs no storage.
fn archived(colony: str, i: int): str {
  let k = hash.fnv1a64("{colony}{i}".bytes()) & 0xffffff
  let bird = BIRDS[k % BIRDS.len()]
  let count = 1 + k / 7 % 60
  let year = 2025 - i / 100
  "<li splash-key=\"a{i}\"><span class=\"when\">{year}, #{100 - i % 100}</span> {count} {bird}</li>"
}

// ---- reading a CSV import ----

/// The rows of an import: `bird,count,note` per line (the note may be left off). Lines that aren't
/// a known bird and a positive count are skipped; a header line is one of those.
fn parse_import(text: str): [(str, int, str)] {
  var out: [(str, int, str)] = []
  for line in text.lines() {
    let cells = line.split(",")
    if cells.len() < 2 { continue }
    let bird = cells[0].trim().lower()
    let count = int.parse(cells[1].trim()) else continue
    let note = cells[2..cells.len()].join(",").trim()
    if BIRDS.contains(bird) && count > 0 { out.push((bird, count, note)) }
  }
  out
}

// ---- sessions: what only one visitor sees ----

/// One visitor's own state: is their menu open, and the species they've ticked.
/// TRY: add a field and only the session tasks restart (menus close, lists empty); the log stays.
struct Mine { open: bool, seen: [str] }

fn mine_start(): Mine = Mine { open: false, seen: [] }

fn mine_update(m: Mine, splash.Click("menu", _)): Mine = Mine { open: !m.open, ..m }
fn mine_update(m: Mine, splash.Click("menu-close", _)): Mine = Mine { open: false, ..m }
fn mine_update(m: Mine, splash.Key("menu-close", _, _)): Mine = Mine { open: false, ..m }
fn mine_update(m: Mine, splash.Click("go", _)): Mine = Mine { open: false, ..m }
fn mine_update(m: Mine, splash.Change("seen-" + bird, v)): Mine {
  let rest = m.seen.filter(b => b != bird)
  Mine { seen: if v == "" || !BIRDS.contains(bird) { rest } else { rest + [bird] }, ..m }
}
fn mine_update(m: Mine, _: splash.Event): Mine = m

/// The menu: closed, a button; open, the colonies too. Only an open menu listens for clicks
/// elsewhere (`splash-click-away`) and for Escape (`splash-window-keydown`).
fn menu(m: Mine): str {
  if !m.open {
    return "<div class=\"menu\"><button splash-click=\"menu\" aria-expanded=\"false\">Colonies ▾</button></div>"
  }
  let items = (["/"] + COLONIES.map(c => "/c/{c}")).map(path => {
    let label = if path == "/" { "all colonies" } else { title(path[3..path.len()]) }
    "<li><button splash-click=\"go\" splash-value=\"{path}\">{label}</button></li>"
  })
  """
  <div class="menu" splash-click-away="menu-close">
    <button splash-click="menu" aria-expanded="true">Colonies ▴</button>
    <ul>{items.join("")}</ul>
    <div splash-window-keydown="menu-close" splash-keys="Escape"></div>
  </div>
  """
}

fn tick(m: Mine, bird: str): str {
  let on = if m.seen.contains(bird) { " checked" } else { "" }
  "<label><input type=\"checkbox\" splash-change=\"seen-{bird}\" value=\"yes\"{on}> {bird}</label>"
}

fn mine_view(m: Mine): str = """
  <header>{menu(m)}</header>
  <aside class="mine">
    <b>Your list</b> ({m.seen.len()} of {BIRDS.len()}, only this browser sees it)
    <div class="ticks">{BIRDS.map(b => tick(m, b)).join("")}</div>
  </aside>
  """

fn sessions(s: splash.Sessions): ()! =
  splash.run_sessions(s, mine_start, mine_update, mine_view, 1000)

// ---- pages ----

fn title(c: str): str = if c == "" { c } else { "{c[0].upper()}{c[1..c.len()]}" }

/// The colony at `path` (`/c/skomer`), if it is one.
fn colony_of(path: str): str? {
  let c = path.strip_prefix("/c/")?
  if COLONIES.contains(c) { some(c) } else { none }
}

/// The post form's errors: field to message.
fn check(fields: {str: str}): {str: str} {
  var errs: {str: str} = {}
  match int.parse((fields.get("count") else "").trim()) {
    ok(n) => if n < 1 || n > 10000 { errs["count"] = "Between 1 and 10,000, please" }
    err(_) => errs["count"] = "A number, please"
  }
  if !BIRDS.contains(fields.get("bird") else "") { errs["bird"] = "Pick a bird" }
  errs
}

fn sighting(s: Sighting, sid: str): str {
  let note = if s.note == "" { "" } else { " — {splash.escape(s.note)}" }
  let delete = if s.sid != "" && s.sid == sid {
    " <button class=\"small\" splash-click=\"delete\" splash-value=\"{s.id}\" splash-confirm=\"Delete this sighting?\">delete</button>"
  } else {
    ""
  }
  "<li splash-key=\"s{s.id}\"><b>{s.count} {s.bird}</b>{note} <span class=\"who\">({splash.escape(s.who)})</span>{delete}</li>"
}

fn option(b: str, chosen: str): str {
  let sel = if b == chosen { " selected" } else { "" }
  "<option{sel}>{b}</option>"
}

/// The guide's entries: a button that shows or hides its text, in the page.
fn guide(bird: str, text: str): str = """
  <div class="entry">
    <button class="link" splash-toggle="#guide-{bird}" splash-toggle-class="open">{bird}</button>
    <p id="guide-{bird}" hidden>{text}</p>
  </div>
  """

fn tab(id: str, label: str, first: bool): str {
  let cls = if first { "tab current" } else { "tab" }
  "<button class=\"{cls}\" splash-hide=\".panel\" splash-show=\"#{id}\" splash-remove-class=\"current on .tab\" splash-add-class=\"current\">{label}</button>"
}

/// A colony's page. `rows` is the stretch of the old log this answer sends: all of it on a visit,
/// just the newest page after that (the list is `splash-update="append"`, so the page keeps the
/// rest). TRY: change the text, or a guide entry, and save: open tabs update, the log stays.
fn colony_view(
  c: str,
  s: Shown,
  mine: str,
  sid: str,
  rows: (int, int),
  errs: {str: str},
  draft: {str: str},
): str {
  let (from, upto) = rows
  let recent = if s.recent.len() == 0 {
    "<p class=\"quiet\">Nothing yet{if s.filter == "" { "" } else { " matching that" }}.</p>"
  } else {
    "<ul class=\"recent\">{s.recent.map(x => sighting(x, sid)).join("")}</ul>"
  }
  let more = if upto >= ARCHIVE { "<p class=\"quiet\">That's the whole log.</p>" } else { "" }
  """
  {mine}
  <h1>{title(c)}</h1>
  <nav class="tabs">{tab("now", "Just now", true)}{tab("log", "Old log", false)}{tab("guide", "Field guide", false)}</nav>

  <section id="now" class="panel">
    <form splash-submit="post" splash-validate="post" autocomplete="off">
      <select name="bird"{splash.invalid(errs, "bird")}><option value="">bird…</option>{BIRDS.map(b => option(b, draft.get("bird") else "")).join("")}</select>
      <input name="count" inputmode="numeric" placeholder="how many" size="8"{splash.invalid(errs, "count")}>
      <input name="who" placeholder="your name" size="10">
      <input name="note" placeholder="note">
      <button splash-disable-with="Posting…">post</button>
      {splash.error_for(errs, "bird")}{splash.error_for(errs, "count")}
    </form>
    <input class="filter" splash-input="filter" splash-throttle="300" value="{splash.escape(s.filter)}" placeholder="filter: a bird, a name, a word">
    {recent}
    <details>
      <summary>Import a CSV</summary>
      <form splash-submit="import" splash-max-size="20KB">
        <p class="quiet">Lines of <code>bird,count,note</code>, 20 KB at most.</p>
        <input type="file" name="file" accept=".csv,.txt">
        <input name="who" placeholder="your name" size="10">
        <progress splash-progress max="100" value="0"></progress>
        <button splash-disable-with="Importing…">import</button>
      </form>
    </details>
  </section>

  <section id="log" class="panel" hidden>
    <p class="quiet">Counts from past years. Scroll: more load as you reach the end.</p>
    <ol class="old" splash-key="log-{c}" splash-update="append" splash-viewport-bottom="more">{(from..upto).map(i => archived(c, i)).join("")}</ol>
    {more}
  </section>

  <section id="guide" class="panel" hidden>
    {guide("puffin", "Small, upright, a bill striped red, yellow and grey in summer. Nests in burrows.")}
    {guide("razorbill", "Black and white, a thick blunt bill with a white line. Nests on ledges.")}
    {guide("guillemot", "Brown-black above, a thin pointed bill. Stands shoulder to shoulder on ledges.")}
    {guide("fulmar", "Gull-like but stiff-winged, a tube on its bill. Spits oil at visitors.")}
    {guide("kittiwake", "A small gull with black legs and wingtips 'dipped in ink'. Calls its name.")}
    {guide("shag", "Dark, glossy green, a crest in spring. Holds its wings out to dry.")}
  </section>
  """
}

/// The home page: every colony, with how many sightings it has.
fn home_view(s: Shown, mine: str): str = """
  {mine}
  <h1>🐧 Seabird log</h1>
  <p>Three colonies. Post what you see; everyone watching that colony sees it at once.</p>
  <ul class="colonies" splash-nav>{COLONIES.map(c => "<li><a href=\"/c/{c}\">{title(c)}</a> <span class=\"quiet\">{s.totals.get(c) else 0} sighting(s)</span></li>").join("")}</ul>
  <p class="quiet"><a href="/boom">/boom</a> crashes its request, and only its own connection.</p>
  """

/// The site's colors, on top of splash's defaults (the rest is in static/site.css). TRY: change a
/// color and save: open tabs restyle without a reload.
let CSS = splash.BASE_CSS + r"""
  body { background: #f4f7f6; color: #233; }
  @media (prefers-color-scheme: dark) { body { background: #172021; color: #dde6e4; } }
  """

/// How every page looks. Each colony page is about its own topic, so a post on Skomer wakes only
/// the tabs showing Skomer (and the home page, which is about every colony: no topic).
fn look(hub: splash.Hub, log: splash.Log, site_css: str, colony: str?): splash.Page {
  let p = splash
    .titled(
      match colony {
        some(c) => "{title(c)} · seabird log"
        none => "seabird log"
      },
    )
    .with_css(CSS)
    .with_link(splash.asset("site.css", site_css))
    .with_hub(hub)
    .with_log(log)
  match colony {
    some(c) => p.with_topic("colony:{c}")
    none => p
  }
}

/// What `req` did, on colony `c`.
fn act(req: http.server.Req): Act = match splash.event(req) {
  some(splash.Submit("post", fs)) => if check(fs).len() > 0 {
    Look(false)
  } else {
    Post(
      fs.get("bird") else "",
      int.parse((fs.get("count") else "").trim()) else 0,
      fs.get("who") else "",
      fs.get("note") else "",
    )
  }
  some(splash.Click("delete", id)) => Remove(int.parse(id) else 0)
  some(splash.Submit("import", fs)) => if splash.oversize(fs, "file", 20_000).len() > 0 {
    Look(false)
  } else {
    Import(imported(fs), fs.get("who") else "")
  }
  some(splash.Bottom("more", _)) => More
  some(splash.Input("filter", text)) => Filter(text)
  some(_) => Look(false)
  none => Look(splash.is_visit(req))
}

fn imported(fs: {str: str}): [(str, int, str)] = match splash.upload(fs, "file") {
  some(f) => parse_import(str.from_utf8(f.bytes) else "")
  none => []
}

/// The tasks and channels a request needs.
struct Site { hits: Chan<Hit>, mine: splash.Sessions, hub: splash.Hub, log: splash.Log }

/// The answer to a page request (`static/site.css`'s text passed in, so this needs no `fs`).
fn respond(req: http.server.Req, site: Site, site_css: str): http.Resp {
  let ev = splash.event(req)
  let mine = splash.ask(site.mine, req)
  match ev {
    some(splash.Click("go", to)) => if to == "/" || colony_of(to) is some(_) {
      return splash.redirect(req, to)
    }
    _ => {}
  }
  let colony = colony_of(req.path)
  if colony is none && req.path != "/" {
    return http.server.html(404, "<h1>No such page</h1><p><a href=\"/\">home</a></p>")
  }
  let c = colony else ""
  let sid = splash.session_id(req) else ""
  let reply: Chan<Shown> = chan()
  site.hits.send(Hit { colony: c, sid, act: act(req), reply })
  let s = reply.recv() else Shown { recent: [], totals: {}, upto: PAGE, filter: "" }
  let (errs, draft) = match ev {
    some(splash.Validate("post", fs)) => (check(fs), fs)
    some(splash.Submit("post", fs)) => (check(fs), fs)
    _ => ({}, {})
  }
  // a visit (or a move) sends the whole old log so far; anything else only the newest page
  let from = if splash.is_visit(req) { 0 } else { max(0, s.upto - PAGE) }
  let view = match colony {
    some(c) => colony_view(c, s, mine, sid, (from, s.upto), errs, draft)
    none => home_view(s, mine)
  }
  let resp = splash.answer(req, look(site.hub, site.log, site_css, colony), view)
  match ev {
    some(splash.Submit("post", fs)) when errs.len() == 0 =>
      splash.flash(resp, "Logged: {fs.get("count") else ""} {fs.get("bird") else ""}")
    some(splash.Click("delete", _)) => splash.flash(resp, "Deleted")
    some(splash.Submit("import", fs)) => if splash.oversize(fs, "file", 20_000).len() > 0 {
      splash.flash(resp, "That file is over 20 KB")
    } else {
      splash.flash(resp, "Imported {imported(fs).len()} sighting(s)")
    }
    _ => resp
  }
}

/// A file of `static/`, or none.
fn read_static(name: str): str? uses fs = match fs.read("static/{name}") {
  ok(text) => some(text)
  err(_) => none
}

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
  http.server.Whole(respond(req, site, read_static("site.css") else ""))
}

fn web(site: Site, port: int): ()! uses net, fs {
  eprint("listening on http://localhost:{port}")
  await http.server.serve_live("", port, req => handle(req, site))
}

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
    sup.child("colonies", () => colonies(site.hits)),
    sup.child("sessions", () => sessions(site.mine)),
    sup.child("hub", () => splash.run_hub(site.hub)),
    sup.child("web", () => web(site, port)),
  ]
  sup.run(kids, sup.one_for_one(10, 6_000))?
  0
}

// ---- tests ----

test "a CSV import keeps the rows that name a bird and a count" {
  let rows = parse_import("bird,count,note\npuffin, 12, on the cliff, by the hut\nshag,x\nowl,3\nfulmar,2")
  assert rows == [("puffin", 12, "on the cliff, by the hut"), ("fulmar", 2, "")]
}

test "the post form wants a bird and a sensible count" {
  assert check({"bird": "puffin", "count": "3"}) == {}
  assert check({"bird": "owl", "count": "0"}).len() == 2
  assert check({"bird": "shag", "count": "lots"}) == {"count": "A number, please"}
}

test "the old log is the same every time, and pages through" {
  assert archived("skomer", 7) == archived("skomer", 7)
  assert archived("skomer", 7).starts_with("<li splash-key=\"a7\">")
}

async fn colonies_task(hits: Chan<Hit>): ()! = colonies(hits)
async fn sessions_task(s: splash.Sessions): ()! = sessions(s)

test "a visitor posts, filters, scrolls and opens the menu, as a page would" {
  let hits: Chan<Hit> = chan()
  let site = Site { hits, mine: splash.sessions(), hub: splash.hub(), log: splash.Quiet }
  let a = colonies_task(hits)
  let b = sessions_task(site.mine)
  var me = splash.browser(req => respond(req, site, ""))
  let _ = me.open("/c/skomer")
  assert me.text("h1") == "Skomer"
  assert me.find("ol.old li").len() == PAGE
  // a bad count is caught as you type, and on submit
  let _ = me.fill("form[splash-submit=post] input[name=count]", "lots")?
  assert me.find(".splash-error", "A number, please").len() == 1
  let _ = me.submit("form[splash-submit=post]", {"bird": "puffin", "count": "7", "who": "Dee"})?
  assert me.flash == "Logged: 7 puffin"
  assert me.find("ul.recent li", "7 puffin").len() == 1
  // only the poster gets a delete button
  var you = splash.browser(req => respond(req, site, "")).with_session("someone-else")
  let _ = you.open("/c/skomer")
  assert you.find("ul.recent li", "7 puffin").len() == 1 && !you.has("button[splash-click=delete]")
  let _ = me.click("ul.recent li button", "delete")?
  assert me.find("ul.recent li", "7 puffin").len() == 0
  // the filter, and the old log's next page
  let _ = me.fill("input.filter", "PUFF")?
  assert me.find("ul.recent li").all(e => html.text(e).contains("puffin"))
  let _ = me.scroll_to_end("ol.old")?
  // (the page keeps the rows it had, and adds the next page after them)
  let rows = me.find("ol.old li")
  assert rows.len() == 2 * PAGE && html.attr(rows[PAGE], "splash-key") == some("a{PAGE}")
  // the menu: open, Escape closes it, a colony button moves there
  let _ = me.click("button", "Colonies")?
  assert me.has(".menu[splash-click-away]")
  let _ = me.press("Escape")
  assert !me.has(".menu ul")
  let _ = me.click("button", "Colonies")?
  let _ = me.click(".menu button", "Lunga")?
  assert me.url == "/c/lunga" && me.text("h1") == "Lunga" && !me.has(".menu ul")
  // your list is yours
  let _ = me.click("input[splash-change=seen-shag]")?
  assert me.text("aside.mine").contains("(1 of 6")
  hits.close()
  b.cancel()
  let _ = await any [a]
  let _ = await any [b]
}
