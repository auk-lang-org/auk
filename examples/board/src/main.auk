/// A multiplayer kanban board, live:
///
///   auk run --live src/main.auk        then open http://localhost:8080 in two windows
///
/// Everyone on a board sees the same cards, each other's cursors, who's here, and where someone
/// is dragging a card, as it happens. Built with `splash`; it uses every part of it:
/// - events of every kind: clicks, forms (validated as you type), inputs, changes, blur, keys,
///   window keys, a click away, drag and drop, the end of a list scrolling into view, and
///   events from your own script;
/// - parts (each card is one), hooks (live cursors, a cumulative flow chart), `splash-ignore`;
/// - push by topic (each board is one), diffs, sessions (a task per browser), presence;
/// - uploads with limits and progress, confirm, disable-with, throttle, tabs that switch in the
///   page, an append-only history, `splash-nav` links, redirects, flash messages, linked
///   stylesheets and scripts from `static/`, logging; and tests that drive it by selector.
/// Supervised tasks share nothing and talk over channels:
/// - `boards` owns every board, the people (a name and a color per browser), and each browser's
///   view of things (its filter, its open card, how far down the history it is);
/// - `sessions` gives each browser a task of its own: its menu and its help sheet;
/// - `hub` pushes to open pages, by board, and remembers recent views so answers can be diffs;
/// - `web` serves pages, each connection in a task of its own.
/// See README.md for a tour and for edits to try while it runs.

/// The columns, in order.
let COLS = ["todo", "doing", "done"]

/// The most cards "doing" may hold. TRY: make it 1 and save: dragging a second card there turns
/// the column red at once, in every open window.
let WIP = 3

/// The colors people get, in turn.
let COLORS = ["#ff6b6b", "#4ecdc4", "#ffd166", "#a78bfa", "#06d6a0", "#f78c6b", "#60a5fa"]

/// How long a cursor stays without moving, and how long a browser counts as here (ms).
let CURSOR_MS = 4000
let HERE_MS = 12000

/// History rows a page gets at a time.
let PAGE = 20

// ---- the shared state ----

/// A card. `files`: attachments, by name and size (the bytes aren't kept: this is a demo).
struct Card { id: int, title: str, notes: str, col: str, files: [(str, int)] }

/// Where someone's pointer is over a board, in thousandths of its width and height, and when.
struct Cursor { x: int, y: int, at: int }

/// The card someone is dragging and the column it's over.
struct Hover { card: int, col: str }

/// A board. `log`: what happened, oldest first, by entry number. `flow`: the column counts after
/// each change, for the chart. `cursors`, `hover`, `seen`: by browser.
struct Board {
  slug: str,
  title: str,
  cards: [Card],
  log: [(int, str)],
  flow: [(int, int, int)],
  cursors: {str: Cursor},
  hover: {str: Hover},
  seen: {str: int},
}

/// A browser, as others see it.
struct Person { name: str, color: str }

/// What a browser has set for itself: its filter, the card it has open (0: none), and how many
/// history rows it has been sent.
struct Prefs { filter: str, open: int, upto: int }

/// Everything `boards` owns. TRY: add a field (`since: int`, and `since: 0` in `start`) and
/// save: only the `boards` task restarts; sessions and open pages carry on.
struct World {
  boards: {str: Board},
  order: [str],
  people: {str: Person},
  prefs: {str: Prefs},
  next: int,
}

/// What a request did.
enum Act {
  Look(fresh: bool),
  Create(slug: str, title: str),
  Add(title: str),
  Open(id: int),
  Close,
  Retitle(id: int, title: str, done: bool),
  Notes(id: int, text: str),
  Hovering(id: int, col: str),
  Unhover(id: int, col: str),
  Move(id: int, col: str),
  Delete(id: int),
  ClearDone,
  Attach(id: int, files: [(str, int)]),
  Filter(text: str),
  More,
  Point(x: int, y: int),
  Name(name: str),
}

/// A message to `boards`: what browser `sid` did on board `board` ("" for the home page) at
/// `now`, and where to answer.
struct Hit { board: str, sid: str, act: Act, now: int, reply: Chan<Shown> }

/// What a page shows: the board (none on the home page), every board's slug, title and card
/// count, the people, who's here, and this browser's own settings and identity.
struct Shown {
  board: Board?,
  boards: [(str, str, int)],
  people: {str: Person},
  here: [str],
  prefs: Prefs,
  me: Person,
}

fn card(id: int, title: str, col: str): Card = Card { id, title, notes: "", col, files: [] }

fn blank(slug: str, title: str): Board =
  Board { slug, title, cards: [], log: [], flow: [], cursors: {}, hover: {}, seen: {} }

fn start(): World {
  var launch = blank("launch", "Launch day")
  launch.cards = [
    card(1, "Write the announcement", "doing"),
    card(2, "Record the demo", "todo"),
    card(3, "Fix the signup bug", "doing"),
    card(4, "Order cake", "done"),
    card(5, "Update the docs", "todo"),
  ]
  launch.log = [(1, "The board was made")]
  launch.flow = [(2, 2, 1)]
  var home = blank("home", "Around the house")
  home.cards = [card(6, "Fix the gate", "todo"), card(7, "Clean the gutters", "todo")]
  home.log = [(2, "The board was made")]
  home.flow = [(2, 0, 0)]
  World {
    boards: {"launch": launch, "home": home},
    order: ["launch", "home"],
    people: {},
    prefs: {},
    next: 7,
  }
}

fn count(b: Board, col: str): int = b.cards.filter(c => c.col == col).len()

/// Can card `id` go to column `col`? "doing" holds at most `WIP` cards (one already there can stay).
fn can_move(b: Board, id: int, col: str): bool {
  if !COLS.contains(col) { return false }
  let c = b.cards.find(c => c.id == id) else return false
  col != "doing" || c.col == "doing" || count(b, "doing") < WIP
}

fn person(w: var World, sid: str): Person {
  match w.people.get(sid) {
    some(p) => return p
    none => {}
  }
  let n = w.people.len()
  let p = Person { name: "Auk {n + 1}", color: COLORS[n % COLORS.len()] }
  if sid != "" { w.people[sid] = p }
  p
}

fn title_of(b: Board, id: int): str = match b.cards.find(c => c.id == id) {
  some(c) => "“{c.title}”"
  none => "a card"
}

/// Board `b` after `h`'s act; `who` did it. Returns the line for the log ("": nothing to log).
fn change(b: var Board, h: Hit, who: str, next: var int): str {
  match h.act {
    Add(title) => {
      let t = title.trim()
      if t == "" { return "" }
      next += 1
      b.cards = b.cards + [card(next, if t.len() > 80 { t[0..80] } else { t }, "todo")]
      "{who} added “{t}”"
    }
    Retitle(id, title, _) => {
      let t = title.trim()
      let old = b.cards.find(c => c.id == id) else return ""
      if t == "" || t == old.title { return "" }
      b.cards = b.cards.map(c => if c.id == id { Card { title: t, ..c } } else { c })
      "{who} renamed “{old.title}” to “{t}”"
    }
    Notes(id, text) => {
      let old = b.cards.find(c => c.id == id) else return ""
      if old.notes == text { return "" }
      b.cards = b.cards.map(c => if c.id == id { Card { notes: text, ..c } } else { c })
      "{who} edited the notes of “{old.title}”"
    }
    Move(id, col) => {
      let _ = b.hover.remove(h.sid)
      let old = b.cards.find(c => c.id == id) else return ""
      if old.col == col || !can_move(b, id, col) { return "" }
      b.cards = b.cards.filter(c => c.id != id) + [Card { col, ..old }]
      "{who} moved “{old.title}” to {col}"
    }
    Delete(id) => {
      let t = title_of(b, id)
      b.cards = b.cards.filter(c => c.id != id)
      "{who} deleted {t}"
    }
    ClearDone => {
      let n = count(b, "done")
      if n == 0 { return "" }
      b.cards = b.cards.filter(c => c.col != "done")
      "{who} cleared {n} done card(s)"
    }
    Attach(id, files) => {
      if files.len() == 0 { return "" }
      b.cards = b.cards.map(c => if c.id == id { Card { files: c.files + files, ..c } } else { c })
      "{who} attached {files.map((n, _) => n).join(", ")} to {title_of(b, id)}"
    }
    Hovering(id, col) => {
      b.hover[h.sid] = Hover { card: id, col }
      ""
    }
    Unhover(id, col) => {
      if b.hover.get(h.sid) == some(Hover { card: id, col }) { let _ = b.hover.remove(h.sid) }
      ""
    }
    Point(x, y) => {
      b.cursors[h.sid] = Cursor { x, y, at: h.now }
      ""
    }
    _ => ""
  }
}

fn apply(w: var World, h: Hit) {
  let me = person(&w, h.sid)
  var p = w.prefs.get(h.sid) else Prefs { filter: "", open: 0, upto: PAGE }
  match h.act {
    Look(fresh) => if fresh { p = Prefs { open: 0, upto: PAGE, ..p } }
    Open(id) => p = Prefs { open: id, ..p }
    Retitle(_, _, done) => if done { p = Prefs { open: 0, ..p } }
    Close => p = Prefs { open: 0, ..p }
    Filter(text) => p = Prefs { filter: text.trim().lower(), ..p }
    More => p = Prefs { upto: p.upto + PAGE, ..p }
    Name(name) => {
      let n = name.trim()
      if n != "" && n.len() <= 24 { w.people[h.sid] = Person { name: n, ..me } }
    }
    Create(slug, title) => if !w.boards.contains(slug) {
      var b = blank(slug, title)
      w.next += 1
      b.log = [(w.next, "{me.name} made the board")]
      b.flow = [(0, 0, 0)]
      w.boards[slug] = b
      w.order.push(slug)
    }
    _ => {}
  }
  if h.sid != "" {
    if w.prefs.len() > 5000 && !w.prefs.contains(h.sid) { w.prefs = {} }
    w.prefs[h.sid] = p
  }
  var b = w.boards.get(h.board) else return
  if h.sid != "" { b.seen[h.sid] = h.now }
  var next = w.next
  let line = change(&b, h, me.name, &next)
  w.next = next
  if line != "" {
    w.next += 1
    b.log = (b.log + [(w.next, line)]).take_last(500)
    b.flow = (b.flow + [(count(b, "todo"), count(b, "doing"), count(b, "done"))]).take_last(60)
  }
  // forget cursors and drags of browsers that have gone quiet
  for sid, c in b.cursors {
    if h.now - c.at > CURSOR_MS { let _ = b.cursors.remove(sid) }
  }
  for sid, at in b.seen {
    if h.now - at > HERE_MS {
      let _ = b.seen.remove(sid)
      let _ = b.hover.remove(sid)
    }
  }
  w.boards[h.board] = b
}

fn take_last<T>(xs: [T], n: int): [T] = if xs.len() <= n { xs } else { xs[xs.len() - n..xs.len()] }

fn shown(w: var World, h: Hit): Shown {
  let board = w.boards.get(h.board)
  let here = match board {
    some(b) => b.seen.keys().filter(s => h.now - (b.seen.get(s) else 0) <= HERE_MS)
    none => []
  }
  Shown {
    board,
    boards: w.order.map(s => {
      let b = w.boards[s]
      (s, b.title, b.cards.len())
    }),
    people: w.people,
    here,
    prefs: w.prefs.get(h.sid) else Prefs { filter: "", open: 0, upto: PAGE },
    me: person(&w, h.sid),
  }
}

fn boards(hits: Chan<Hit>): ()! {
  var w = start()
  for h in hits {
    apply(&w, h)
    h.reply.send(shown(&w, h))
  }
}

// ---- sessions: what only one browser sees ----

/// One browser's own state: is its boards menu open, is its help sheet showing.
/// TRY: add a field and save: the sessions restart (menus close); the boards don't notice.
struct Mine { menu: bool, help: bool }

fn mine_start(): Mine = Mine { menu: false, help: false }

fn mine_update(m: Mine, splash.Click("menu", _)): Mine = Mine { menu: !m.menu, ..m }
fn mine_update(m: Mine, splash.Click("menu-close", _)): Mine = Mine { menu: false, ..m }
fn mine_update(m: Mine, splash.Click("go", _)): Mine = Mine { menu: false, ..m }
fn mine_update(m: Mine, splash.Click("help", _)): Mine = Mine { help: !m.help, ..m }
fn mine_update(m: Mine, splash.Key("keys", "?", _)): Mine = Mine { help: !m.help, ..m }
fn mine_update(_: Mine, splash.Key("keys", "Escape", _)): Mine = Mine { menu: false, help: false }
fn mine_update(m: Mine, _: splash.Event): Mine = m

/// Where the boards go in the menu: the session doesn't know them, so its view leaves this mark
/// and the page fills it in.
let BOARDS_MARK = "<!--boards-->"

fn mine_view(m: Mine): str {
  let menu = if m.menu {
    """
    <div class="menu" splash-click-away="menu-close">
      <button class="ghost" splash-click="menu" aria-expanded="true">Boards ▴</button>
      <ul>{BOARDS_MARK}</ul>
    </div>
    """
  } else {
    "<div class=\"menu\"><button class=\"ghost\" splash-click=\"menu\" aria-expanded=\"false\">Boards ▾</button></div>"
  }
  let help = if m.help {
    """
    <div class="help" role="dialog" aria-label="Keys">
      <h2>Keys</h2>
      <p><kbd>?</kbd> this sheet · <kbd>Esc</kbd> close anything · <kbd>Enter</kbd> save a title</p>
      <p>Drag a card to move it. A column turns green if it can take it, red if it's full.</p>
      <button splash-click="help">Got it</button>
    </div>
    """
  } else {
    ""
  }
  menu + help
}

fn sessions(s: splash.Sessions): ()! =
  splash.run_sessions(s, mine_start, mine_update, mine_view, 1000)

// ---- views ----

fn esc(s: str): str = splash.escape(s)

fn visible(c: Card, filter: str): bool =
  filter == "" || c.title.lower().contains(filter) || c.notes.lower().contains(filter)

/// A card, closed: a title to click, and a handle to drag. Each card is a part, so its events
/// arrive as "card-7/open", "card-7/title" and so on.
fn closed_card(c: Card, s: Shown): str {
  let others = match s.board {
    some(b) => b.hover.keys().filter(sid => b.hover[sid].card == c.id)
    none => []
  }
  let dragged = if others.len() > 0 {
    let who = others.map(
      sid => esc((s.people.get(sid) else Person { name: "?", color: "#888" }).name),
    )
    "<span class=\"tag\">{who.join(", ")} is moving this</span>"
  } else {
    ""
  }
  let clip = if c.files.len() > 0 { " <span class=\"clip\">📎{c.files.len()}</span>" } else { "" }
  """
  <article class="card" splash-key="c{c.id}" splash-part="card-{c.id}" splash-drag="card" splash-value="{c.id}">
    <span class="title" role="button" tabindex="0" splash-click="open">{esc(c.title)}</span>{clip}
    {dragged}
  </article>
  """
}

/// A card, open: its title (Enter or leaving the field saves it, Escape closes), its notes
/// (saved when you leave them), its files, and a delete that asks first. A click anywhere
/// outside closes it.
fn open_card(c: Card): str {
  let files = c.files.map(
    (n, size) => "<li>{esc(n)} <span class=\"quiet\">{size_text(size)}</span></li>",
  ).join("")
  """
  <article class="card open" splash-key="c{c.id}" splash-part="card-{c.id}" splash-click-away="close">
    <input class="title-edit" value="{esc(c.title)}" splash-keydown="title" splash-keys="Enter Escape" splash-blur="title" aria-label="title" autofocus>
    <textarea splash-blur="notes" placeholder="notes (saved when you click away)" rows="3">{esc(c.notes)}</textarea>
    <ul class="files">{files}</ul>
    <form splash-submit="attach" splash-max-size="200KB">
      <input type="file" name="file" multiple>
      <progress splash-progress max="100" value="0"></progress>
      <button splash-disable-with="Uploading…">attach</button>
    </form>
    <div class="row">
      <button class="ghost" splash-click="close">close</button>
      <button class="danger" splash-click="delete" splash-confirm="Delete “{esc(c.title)}”?">delete</button>
    </div>
  </article>
  """
}

fn size_text(n: int): str = if n >= 1000 { "{n / 1000} KB" } else { "{n} B" }

/// A column: a drop target. While this browser drags a card over it, it says whether the card
/// can land (`ok` or `full`); others dragging over it show up by name.
fn column(b: Board, s: Shown, col: str, sid: str): str {
  let mine = b.hover.get(sid)
  let state = match mine {
    some(h) => if h.col != col { "" } else if can_move(b, h.card, col) { " ok" } else { " full" }
    none => ""
  }
  let cards = b.cards.filter(c => c.col == col && visible(c, s.prefs.filter))
  let items = cards.map(c => if c.id == s.prefs.open { open_card(c) } else { closed_card(c, s) })
  let limit = if col == "doing" { " / {WIP}" } else { "" }
  let tools = if col == "todo" {
    """
    <form class="add" splash-submit="add" autocomplete="off">
      <input name="title" placeholder="a new card…" aria-label="new card"><button>add</button>
    </form>
    """
  } else if col == "done" && count(b, "done") > 0 {
    "<button class=\"ghost small\" splash-click=\"clear-done\" splash-confirm=\"Clear every done card?\" splash-disable-with=\"Clearing…\">clear</button>"
  } else {
    ""
  }
  """
  <section class="col{state}" splash-key="col-{col}" splash-drop="col" splash-value="{col}">
    <h2>{col} <span class="quiet">{count(b, col)}{limit}</span></h2>
    {tools}
    {items.join("")}
  </section>
  """
}

/// The others' cursors, where they are on the board.
fn cursors(b: Board, s: Shown, sid: str, now: int): str = b.cursors
  .keys()
  .filter(o => o != sid && now - b.cursors[o].at <= CURSOR_MS)
  .map(o => {
    let c = b.cursors[o]
    let p = s.people.get(o) else Person { name: "?", color: "#888" }
    "<div class=\"cursor\" splash-key=\"cur-{o}\" style=\"left:{c.x / 10}.{c.x % 10}%;top:{c.y / 10}.{c.y % 10}%;--who:{p.color}\"><span>{esc(p.name)}</span></div>"
  })
  .join("")

fn presence(s: Shown): str = s.here
  .map(sid => {
    let p = s.people.get(sid) else Person { name: "?", color: "#888" }
    "<span class=\"face\" splash-key=\"here-{sid}\" style=\"--who:{p.color}\" title=\"{esc(p.name)}\">{esc(p.name[0..1])}</span>"
  })
  .join("")

fn tab(id: str, label: str, first: bool): str {
  let cls = if first { "tab current" } else { "tab" }
  "<button class=\"{cls}\" splash-hide=\".panel\" splash-show=\"#{id}\" splash-remove-class=\"current on .tab\" splash-add-class=\"current\">{label}</button>"
}

/// The top of every page: the boards menu and help (the session's), your name, who's here.
fn top(s: Shown, mine: str): str {
  let list = s.boards
    .map(
      (slug, title, _) => "<li><button splash-click=\"go\" splash-value=\"/b/{slug}\">{esc(title)}</button></li>",
    )
    .join("")
  let menu = mine.replace(
    BOARDS_MARK,
    "<li><button splash-click=\"go\" splash-value=\"/\">all boards</button></li>" + list,
  )
  """
  <header class="top">
    {menu}
    <div class="here">{presence(s)}</div>
    <label class="me" style="--who:{s.me.color}">you are
      <input value="{esc(s.me.name)}" splash-blur="name" splash-keydown="name" splash-keys="Enter" size="10" aria-label="your name">
    </label>
    <button class="ghost" splash-click="help" aria-label="keys">?</button>
    <div splash-window-keydown="keys" splash-keys="Escape ?"></div>
  </header>
  """
}

/// A board's page. `rows`: the stretch of the history this answer sends (all of it so far on a
/// visit, the newest page after that; the list keeps the rest).
fn board_view(b: Board, s: Shown, mine: str, sid: str, now: int, rows: (int, int)): str {
  let (from, upto) = rows
  let hist = b.log.take(upto).drop_first(from)
  let flow = b.flow.map((t, d, n) => "{t},{d},{n}").join(";")
  let more = if upto >= b.log.len() {
    "<p class=\"quiet\">That's everything so far.</p>"
  } else {
    ""
  }
  """
  {top(s, mine)}
  <h1>{esc(b.title)}</h1>
  <nav class="tabs">{tab("cards", "Cards", true)}{tab("history", "History", false)}{tab("flow", "Flow", false)}</nav>

  <div id="cards" class="panel">
    <input class="filter" splash-input="filter" splash-throttle="250" value="{esc(s.prefs.filter)}" placeholder="filter cards…" aria-label="filter">
    <div class="board" splash-hook="cursors" splash-throttle="60">
      {COLS.map(c => column(b, s, c, sid)).join("")}
      {cursors(b, s, sid, now)}
    </div>
  </div>

  <div id="history" class="panel" hidden>
    <ol class="log" splash-key="log-{b.slug}" splash-update="append" splash-viewport-bottom="more">{hist.map((n, line) => "<li splash-key=\"h{n}\">{esc(line)}</li>").join("")}</ol>
    {more}
  </div>

  <div id="flow" class="panel" hidden>
    <p class="quiet">Cards in each column after every change: todo, doing, done.</p>
    <canvas splash-hook="flow" splash-ignore data-flow="{flow}" width="640" height="220"></canvas>
  </div>
  """
}

fn drop_first<T>(xs: [T], n: int): [T] = if n >= xs.len() { [] } else { xs[n..xs.len()] }

/// The home page: every board, and a form for a new one, checked as you type.
fn home_view(s: Shown, mine: str, errs: {str: str}, draft: {str: str}): str {
  let list = s.boards
    .map(
      (slug, title, n) => "<li splash-key=\"b-{slug}\"><a href=\"/b/{slug}\">{esc(title)}</a> <span class=\"quiet\">{n} card(s)</span></li>",
    )
    .join("")
  """
  {top(s, mine)}
  <h1>Boards</h1>
  <ul class="boards" splash-nav>{list}</ul>
  <form class="new" splash-submit="create" splash-validate="create" autocomplete="off">
    <input name="title" placeholder="title" value="{esc(draft.get("title") else "")}"{splash.invalid(errs, "title")}>
    <input name="slug" placeholder="address: letters, digits, -" value="{esc(draft.get("slug") else "")}"{splash.invalid(errs, "slug")}>
    <button splash-disable-with="Making…">make a board</button>
    {splash.error_for(errs, "title")}{splash.error_for(errs, "slug")}
  </form>
  """
}

/// The new-board form's errors, field to message. `taken`: the slugs in use.
fn check(fields: {str: str}, taken: [str]): {str: str} {
  var errs: {str: str} = {}
  let title = (fields.get("title") else "").trim()
  let slug = (fields.get("slug") else "").trim()
  if title == "" { errs["title"] = "Give it a title" }
  if slug.len() < 3 || slug.len() > 20 {
    errs["slug"] = "3 to 20 characters"
  } else if !slug.chars().all(c => c >= 'a' && c <= 'z' || c.is_digit() || c == '-') {
    errs["slug"] = "Lowercase letters, digits and - only"
  } else if taken.contains(slug) {
    errs["slug"] = "That one's taken"
  }
  errs
}

// ---- requests ----

/// The board at `path` (`/b/launch`), if it looks like one.
fn board_of(path: str): str? = path.strip_prefix("/b/")

/// The card a part's id names (`card-7` is 7).
fn card_id(part: str): int? {
  let n = part.strip_prefix("card-")?
  match int.parse(n) {
    ok(i) => some(i)
    err(_) => none
  }
}

/// What `req` did. Events from inside a card come split off its part.
fn act(req: http.server.Req, taken: [str]): Act {
  let e = splash.event(req) else return Look(splash.is_visit(req))
  match splash.split(e) {
    some((part, inner)) => {
      let id = card_id(part) else return Look(false)
      return card_act(id, inner, req)
    }
    none => {}
  }
  match e {
    splash.Submit("create", fs) => if check(fs, taken).len() == 0 {
      Create((fs.get("slug") else "").trim(), (fs.get("title") else "").trim())
    } else {
      Look(false)
    }
    splash.Submit("add", fs) => Add(fs.get("title") else "")
    splash.Click("clear-done", _) => ClearDone
    splash.Enter("col", id, col) => Hovering(int.parse(id) else 0, col)
    splash.Leave("col", id, col) => Unhover(int.parse(id) else 0, col)
    splash.Drop("col", id, col) => Move(int.parse(id) else 0, col)
    splash.Input("filter", text) => Filter(text)
    splash.Bottom("more", _) => More
    splash.Js("cursor", xy) => match xy.split(",").map(n => int.parse(n) else -1) {
      [x, y] => if x >= 0 && x <= 1000 && y >= 0 && y <= 1000 { Point(x, y) } else { Look(false) }
      _ => Look(false)
    }
    splash.Blur("name", v) => Name(v)
    splash.Key("name", "Enter", v) => Name(v)
    splash.Key("keys", "Escape", _) => Close
    _ => Look(false)
  }
}

fn card_act(id: int, e: splash.Event, req: http.server.Req): Act = match e {
  splash.Click("open", _) => Open(id)
  splash.Click("close", _) => Close
  splash.Key("title", "Escape", _) => Close
  splash.Key("title", "Enter", v) => Retitle(id, v, true)
  splash.Blur("title", v) => Retitle(id, v, false)
  splash.Blur("notes", v) => Notes(id, v)
  splash.Click("delete", _) => Delete(id)
  splash.Submit("attach", fs) => if splash.oversize(fs, "file", 200_000).len() > 0 {
    Look(false)
  } else {
    Attach(id, splash.uploads(fs, "file").map(f => (f.name, f.bytes.len())))
  }
  _ => Look(false)
}

/// The tasks and channels a request needs.
struct Site { hits: Chan<Hit>, mine: splash.Sessions, hub: splash.Hub, log: splash.Log }

/// The static files a page links, by name, with their text (passed in, so `respond` needs no `fs`).
struct Assets { css: str, js: str }

/// How a page looks: each board is its own topic, so a change on one wakes only the windows
/// showing it (and the home page, which is about every board).
fn look(site: Site, a: Assets, board: Board?): splash.Page {
  let p = splash
    .titled(
      match board {
        some(b) => "{b.title} · board"
        none => "boards"
      },
    )
    .with_css(splash.BASE_CSS)
    .with_link(splash.asset("site.css", a.css))
    .with_script(splash.asset("hooks.js", a.js))
    .with_hub(site.hub)
    .with_log(site.log)
  match board {
    some(b) => p.with_topic("board:{b.slug}")
    none => p
  }
}

/// A board's slugs, asked of `boards` (for the new-board form's check).
fn ask(site: Site, board: str, sid: str, a: Act, now: int): Shown {
  let reply: Chan<Shown> = chan()
  site.hits.send(Hit { board, sid, act: a, now, reply })
  reply.recv() else Shown {
    board: none,
    boards: [],
    people: {},
    here: [],
    prefs: Prefs { filter: "", open: 0, upto: PAGE },
    me: Person { name: "?", color: "#888" },
  }
}

/// The answer to a page request at time `now`.
fn respond(req: http.server.Req, site: Site, a: Assets, now: int): http.Resp {
  let ev = splash.event(req)
  let mine = splash.ask(site.mine, req)
  match ev {
    some(splash.Click("go", to)) => if to == "/" || to.starts_with("/b/") {
      return splash.redirect(req, to)
    }
    _ => {}
  }
  let sid = splash.session_id(req) else ""
  let slug = board_of(req.path) else ""
  if slug == "" && req.path != "/" {
    return http.server.html(404, "<h1>No such page</h1><p><a href=\"/\">boards</a></p>")
  }
  let taken = ask(site, "", sid, Look(false), now).boards.map((s, _, _) => s)
  let doing = act(req, taken)
  let s = ask(site, slug, sid, doing, now)
  if slug != "" && s.board is none {
    return http.server.html(
      404,
      "<h1>No board at /b/{esc(slug)}</h1><p><a href=\"/\">boards</a></p>",
    )
  }
  match doing {
    Create(new, title) => return splash.flash(splash.redirect(req, "/b/{new}"), "Made “{title}”")
    _ => {}
  }
  let (errs, draft) = match ev {
    some(splash.Validate("create", fs)) => (check(fs, taken), fs)
    some(splash.Submit("create", fs)) => (check(fs, taken), fs)
    _ => ({}, {})
  }
  let view = match s.board {
    some(b) => {
      let from = if splash.is_visit(req) { 0 } else { max(0, s.prefs.upto - PAGE) }
      board_view(b, s, mine, sid, now, (from, s.prefs.upto))
    }
    none => home_view(s, mine, errs, draft)
  }
  let resp = splash.answer(req, look(site, a, s.board), view)
  match doing {
    Delete(_) => splash.flash(resp, "Deleted")
    Attach(_, files) => splash.flash(resp, "Attached {files.len()} file(s)")
    _ => match ev {
      some(splash.Submit("attach", _)) => splash.flash(resp, "Files are 200 KB at most")
      some(splash.Drop("col", id, col)) => match s.board {
        some(b) => if (b.cards.find(
          c => "{c.id}" == id,
        ) else Card { id: 0, title: "", notes: "", col: "", files: [] }).col !=
          col {
          splash.flash(resp, "“{col}” is full ({WIP} at most)")
        } else {
          resp
        }
        none => resp
      }
      _ => resp
    }
  }
}

/// A file of `static/`, or none.
fn read_static(name: str): str? uses fs = match fs.read("static/{name}") {
  ok(text) => some(text)
  err(_) => none
}

fn handle(req: http.server.Req, site: Site): http.server.Reply uses fs, time {
  match splash.stream(req, site.hub) {
    some(r) => return r
    none => {}
  }
  match splash.static(req, f => read_static(f)) {
    some(r) => return http.server.Whole(r)
    none => {}
  }
  let a = Assets { css: read_static("site.css") else "", js: read_static("hooks.js") else "" }
  http.server.Whole(respond(req, site, a, time.now()))
}

fn web(site: Site, port: int): ()! uses net, fs, time {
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
    sup.child("boards", () => boards(site.hits)),
    sup.child("sessions", () => sessions(site.mine)),
    sup.child("hub", () => splash.run_hub(site.hub)),
    sup.child("web", () => web(site, port)),
  ]
  sup.run(kids, sup.one_for_one(10, 6_000))?
  0
}

// ---- tests ----

test "doing holds at most WIP cards" {
  let w = start()
  let b = w.boards["launch"]
  assert count(b, "doing") == 2
  assert can_move(b, 2, "doing")
  var full = b
  full.cards = full.cards.map(c => Card { col: "doing", ..c })
  assert !can_move(Board { cards: full.cards.take(3) + [card(9, "x", "todo")], ..b }, 9, "doing")
  assert can_move(b, 1, "done") && !can_move(b, 1, "nowhere")
}

test "the new-board form" {
  assert check({"title": "Trip", "slug": "trip-2026"}, ["launch"]) == {}
  assert check({"title": "", "slug": "launch"}, ["launch"]) ==
    {"title": "Give it a title", "slug": "That one's taken"}
  assert check({"title": "x", "slug": "Big Trip"}, []) ==
    {"slug": "Lowercase letters, digits and - only"}
}

test "the session: menu and help, closed by Escape" {
  let opened = splash.play(mine_start, mine_update, mine_view, [
    splash.Click("menu", ""),
    splash.Key("keys", "?", ""),
  ])
  assert opened.contains("splash-click-away=\"menu-close\"") && opened.contains("role=\"dialog\"")
  let closed = splash.play(mine_start, mine_update, mine_view, [
    splash.Click("menu", ""),
    splash.Key("keys", "?", ""),
    splash.Key("keys", "Escape", ""),
  ])
  assert !closed.contains("splash-click-away") && !closed.contains("dialog")
}

async fn boards_task(hits: Chan<Hit>): ()! = boards(hits)
async fn sessions_task(s: splash.Sessions): ()! = sessions(s)

fn site_for_tests(): (Site, Task<()!>, Task<()!>) {
  let hits: Chan<Hit> = chan()
  let site = Site { hits, mine: splash.sessions(), hub: splash.hub(), log: splash.Quiet }
  (site, boards_task(hits), sessions_task(site.mine))
}

test "two people on a board, driven by selector" {
  let (site, a, b) = site_for_tests()
  let assets = Assets { css: "", js: "" }
  var ann = splash.browser(req => respond(req, site, assets, 1000)).with_session("ann-00001")
  var bo = splash.browser(req => respond(req, site, assets, 1000)).with_session("bo-000002")
  // make a board: checked as you type, then a redirect there
  let _ = ann.open("/")
  let _ = ann.fill("form.new input[name=slug]", "Trip!")?
  assert ann.find(".splash-error", "Lowercase").len() == 1
  let _ = ann.submit("form.new", {"title": "Trip", "slug": "trip"})?
  assert ann.url == "/b/trip" && ann.flash == "Made “Trip”" && ann.text("h1") == "Trip"
  // a name, a card, a title edit inside the card's part
  let _ = ann.press("label.me input", "Enter")?
  let _ = ann.send(splash.Blur("name", "Ann"))
  let _ = ann.submit("form.add", {"title": "Pack"})?
  assert ann.find("section[splash-value=todo] .card", "Pack").len() == 1
  let _ = ann.click(".card .title", "Pack")?
  assert ann.has(".card.open textarea")
  let id = html.attr(ann.find(".card.open")[0], "splash-part") else ""
  let _ = ann.send(splash.Key("{id}/title", "Enter", "Pack the tent"))
  assert ann.text("section[splash-value=todo] .card .title") == "Pack the tent"
  // Bo sees it, and sees Ann dragging it over "doing"
  let _ = bo.open("/b/trip")
  assert bo.text(".card .title") == "Pack the tent"
  let n = id.strip_prefix("card-") else ""
  let _ = ann.send(splash.Enter("col", n, "doing"))
  assert ann.has("section.col.ok[splash-value=doing]")
  let _ = bo.refresh()
  assert bo.text(".card .tag") == "Ann is moving this"
  let _ = ann.send(splash.Drop("col", n, "doing"))
  assert ann.find("section[splash-value=doing] .card", "Pack the tent").len() == 1
  // the history has it all
  let _ = ann.go("/b/trip")
  let log = ann.find("ol.log li").map(e => html.text(e))
  assert log.contains("Ann moved “Pack the tent” to doing") && log.contains("Auk 1 made the board")  // (before she named herself)
  // delete (the page asks first; a test browser says yes)
  let _ = ann.click(".card .title", "Pack the tent")?
  let _ = ann.click(".card.open button.danger")?
  assert ann.flash == "Deleted" && !ann.has(".card")
  // the menu: open, a board in it moves there
  let _ = ann.click("button", "Boards")?
  let _ = ann.click(".menu button", "Launch day")?
  assert ann.url == "/b/launch" && !ann.has(".menu ul")
  site.hits.close()
  b.cancel()
  let _ = await any [a]
  let _ = await any [b]
}

test "the doing column refuses a fourth card, and says so" {
  let (site, a, b) = site_for_tests()
  var me = splash.browser(req => respond(req, site, Assets { css: "", js: "" }, 1000))
  let _ = me.open("/b/launch")
  let _ = me.send(splash.Drop("col", "2", "doing"))
  assert me.find("section[splash-value=doing] .card").len() == 3
  let _ = me.send(splash.Enter("col", "5", "doing"))
  assert me.has("section.col.full[splash-value=doing]")
  let _ = me.send(splash.Drop("col", "5", "doing"))
  assert me.flash == "“doing” is full (3 at most)"
  assert me.find("section[splash-value=todo] .card", "Update the docs").len() == 1
  site.hits.close()
  b.cancel()
  let _ = await any [a]
  let _ = await any [b]
}
