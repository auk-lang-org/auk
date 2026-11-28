/// Live pages, LiveView-style: the server renders a view to HTML, and the page keeps itself
/// current. Its script re-fetches the view in the background and patches it in place when it
/// changed, so new state, other visitors' actions and (under `auk run --live`) saved code all
/// show up in open tabs within a moment: no reload, no flash, focus, typing and scroll intact.
/// Buttons, forms and inputs send events (`splash-click`, `splash-submit`, `splash-input`,
/// `splash-change`, `splash-validate`, `splash-blur`, `splash-keydown`) that the server handles,
/// and the answer patches the page at once; the element has the class `splash-loading` until it
/// does. A drag is `splash-drag` on the card and `splash-drop` on the target: entering a target
/// sends `Enter`, leaving it sends `Leave`, and releasing sends `Drop` with both values. A copy
/// of the card follows the pointer. The patch keeps the dragged node and the current target, so
/// the gesture survives the answer.
/// `splash-nav` links move between pages without a reload; `splash-part` scopes events to a
/// component; `splash-hook` attaches your own script to an element. `splash-confirm`,
/// `splash-disable-with`, `splash-throttle`, `splash-click-away` and `splash-window-keydown` shape
/// when events go; `splash-show`, `splash-hide`, `splash-toggle` and the class attributes change
/// the page with no trip to the server; `splash-viewport-bottom` and `splash-update="append"` grow
/// a long list as it scrolls.
///
/// Events can't be forged by other sites: each one must carry the `x-splash` header, which a
/// cross-site form can't set and a cross-site `fetch` can't send without a CORS preflight this
/// server never grants; `event` also rejects any `Origin` that isn't this host.
///
/// Pages poll (`every` ms). With a `Hub` (`with_hub`, served by `http.server.serve_live`) they also
/// listen on a Server-Sent Events stream: every event, `changed(hub)` and `auk run --live`
/// reload tells open pages (those about the same topics, `with_topics`) to fetch at once, and
/// polling slows to a fallback. With a hub, answers are diffs against the view the page has.

/// The header splash's own requests carry: `poll` (a refresh), `event` or `nav` (a move to
/// another page).
pub let HEADER = "x-splash"

/// How often an open page asks for a fresh view, by default (ms).
pub let EVERY = 500

/// The default stylesheet of `titled`: readable type, a centered column, plain buttons and
/// inputs, light and dark, field errors, flash messages, and a "reconnecting…" badge while the
/// server is away. Build on it with `.with_css(splash.BASE_CSS + mine)`, or replace it.
pub let BASE_CSS = r"""
  :root { color-scheme: light dark; }
  body { margin: 0; font: 18px/1.5 system-ui, sans-serif; }
  #splash { max-width: 42rem; margin: 0 auto; padding: 2rem 1rem; }
  button, input, select, textarea { font: inherit; }
  button { padding: .3em .9em; border: 1px solid #8886; border-radius: .5em; background: #8881; cursor: pointer; }
  button:hover { background: #8883; }
  input, select, textarea { padding: .3em .5em; border: 1px solid #8886; border-radius: .5em; }
  a { color: inherit; }
  [splash-drag] { cursor: grab; touch-action: none; user-select: none; -webkit-user-select: none; }
  .splash-dragging { cursor: grabbing; opacity: .4; }
  .splash-ghost { cursor: grabbing; opacity: 1; box-shadow: 0 8px 20px #0005; user-select: none; -webkit-user-select: none; }
  html.splash-noselect, html.splash-noselect * { user-select: none !important; -webkit-user-select: none !important; }
  [hidden] { display: none !important; }
  [aria-invalid="true"] { border-color: #d33; }
  .splash-error { color: #d33; font-size: .85em; margin: .2em 0; }
  .splash-loading { opacity: .6; cursor: progress; }
  .splash-flash { position: fixed; left: 50%; top: 1rem; transform: translateX(-50%); padding: .4em 1em; border-radius: .6em; background: #333; color: #fff; box-shadow: 0 2px 8px #0004; }
  .splash-offline body::after { content: "reconnecting…"; position: fixed; right: 1rem; bottom: 1rem; padding: .3em .9em; border-radius: 1em; background: #333; color: #fff; font-size: .8em; }
  """

/// Something the user did on a page. Inside an element with `splash-part="id"`, `name` is
/// `"id/name"` (parts nest: `"list/7/like"`); `split`, `within` and `route` take it apart.
/// - `Click(name, value)`: an element with `splash-click="name"` (and `splash-value="..."`,
///   or "") was clicked.
/// - `Submit(name, fields)`: a form with `splash-submit="name"` was submitted, with its fields
///   (and its files: `upload`).
/// - `Input(name, value)`: the user typed in a field with `splash-input="name"`; sent once
///   typing pauses for 250 ms (`splash-debounce="ms"` to change it), with the field's text.
/// - `Change(name, value)`: a field with `splash-change="name"` changed (a select, a checkbox:
///   its value when checked, "" when not).
/// - `Validate(name, fields)`: the user is filling in a form with `splash-validate="name"`; sent
///   as typing pauses, with its fields, so the view can show errors before the form is sent.
/// - `Blur(name, value)`: a field with `splash-blur="name"` lost focus, with its value.
/// - `Key(name, key, value)`: a key went down in an element with `splash-keydown="name"`
///   (only the keys in `splash-keys="Enter Escape"`, if it has one), with the key's name and
///   the field's value.
/// - `Enter(name, value, target)`: a drag that started on `splash-drag` entered an element
///   with `splash-drop="name"`. `value` is the dragged element's `splash-value` (or its
///   `splash-drag` attribute, when it has no `splash-value`). `target` is the drop element's
///   `splash-value` (or its `splash-drop` attribute). One event per entry, not per move.
/// - `Leave(name, value, target)`: that drag left the drop element. The same fields as `Enter`.
/// - `Drop(name, value, target)`: the pointer went up over that drop element. The same fields.
///   A press that never moves is a click, and sends none of these.
/// - `Bottom(name, value)`: the end of an element with `splash-viewport-bottom="name"` came into
///   view (scrolled to within 300 px of it): time to send the next rows. Sent once per arrival:
///   it comes again only after the element has grown.
/// - `Js(name, value)`: your own script sent it, with `splash.send(el, name, value)`.
pub enum Event {
  Click(name: str, value: str),
  Submit(name: str, fields: {str: str}),
  Input(name: str, value: str),
  Change(name: str, value: str),
  Validate(name: str, fields: {str: str}),
  Blur(name: str, value: str),
  Key(name: str, key: str, value: str),
  Enter(name: str, value: str, target: str),
  Leave(name: str, value: str, target: str),
  Drop(name: str, value: str, target: str),
  Bottom(name: str, value: str),
  Js(name: str, value: str),
}

/// Is `req` an open page asking for a fresh view? Don't count it as a visit, and don't do a
/// visit's side effects for it.
pub fn is_poll(req: http.server.Req): bool = req.headers.get(HEADER) == some("poll")

/// Is `req` a page moving to this URL without a reload (a `splash-nav` link, back or forward, a
/// `redirect`)? It's a visit too.
pub fn is_nav(req: http.server.Req): bool = req.headers.get(HEADER) == some("nav")

/// The event `req` carries, if it is one (handle it, then answer with the new view).
pub fn event(req: http.server.Req): Event? {
  if req.method != "POST" || req.headers.get(HEADER) != some("event") || !same_origin(req) {
    return none
  }
  var fields: {str: str} = {}
  for (k, v) in url.parse_query(req.body) { fields[k] = v }
  let name = fields.remove("splash-event") else return none
  let value = fields.get("value") else ""
  match fields.remove("splash-kind") {
    some("submit") => Submit(name, fields)
    some("validate") => Validate(name, fields)
    some("input") => Input(name, value)
    some("change") => Change(name, value)
    some("blur") => Blur(name, value)
    some("key") => Key(name, fields.get("key") else "", value)
    some("enter") => Enter(name, value, fields.get("target") else "")
    some("leave") => Leave(name, value, fields.get("target") else "")
    some("drop") => Drop(name, value, fields.get("target") else "")
    some("bottom") => Bottom(name, value)
    some("js") => Js(name, value)
    _ => Click(name, value)
  }
}

/// Did `req` come from a page of this site? Browsers send `Origin` on every POST; a request
/// without one (not from a browser) has no page to have been tricked.
fn same_origin(req: http.server.Req): bool {
  let o = req.headers.get("origin") else return true
  let host = req.headers.get("host") else return false
  o == "http://{host}" || o == "https://{host}"
}

/// Is `req` a visit: not a refresh, not an event? (Moving here with `splash-nav` is a visit.)
pub fn is_visit(req: http.server.Req): bool = !is_poll(req) && event(req) is none

/// The name an event carries (`"cart/add"` inside `splash-part="cart"`).
pub fn event_name(e: Event): str = match e {
  Click(n, _) => n
  Submit(n, _) => n
  Input(n, _) => n
  Change(n, _) => n
  Validate(n, _) => n
  Blur(n, _) => n
  Key(n, _, _) => n
  Enter(n, _, _) => n
  Leave(n, _, _) => n
  Drop(n, _, _) => n
  Bottom(n, _) => n
  Js(n, _) => n
}

/// The same event, named `n`.
fn renamed(e: Event, n: str): Event = match e {
  Click(_, v) => Click(n, v)
  Submit(_, fs) => Submit(n, fs)
  Input(_, v) => Input(n, v)
  Change(_, v) => Change(n, v)
  Validate(_, fs) => Validate(n, fs)
  Blur(_, v) => Blur(n, v)
  Key(_, k, v) => Key(n, k, v)
  Enter(_, v, t) => Enter(n, v, t)
  Leave(_, v, t) => Leave(n, v, t)
  Drop(_, v, t) => Drop(n, v, t)
  Bottom(_, v) => Bottom(n, v)
  Js(_, v) => Js(n, v)
}

// ---- parts: components with their own state, update and view ----

/// `html` as part `id` of the page: events from inside it are named `"id/name"`. (Any element
/// can be a part: give it `splash-part="id"` yourself, say on an `<li>`.) Ids can't hold `/`.
pub fn part(id: str, inner: str): str =
  "<div splash-part=\"" + escape(id) + "\">" + inner + "</div>"

/// Part `id` showing state `s` with `view`. If `view` panics, the part shows the error and the
/// rest of the page is unharmed.
pub fn part<S>(id: str, s: S, view: (S) => str): str = part(id, catch view(s) else e => problem(e))

/// The part an event came from, and the event as that part sees it (its name without the
/// part's id): `Click("cart/add", "3")` is `some(("cart", Click("add", "3")))`. None outside any
/// part. For a list of parts, the id says which one: `"todo-7"`.
pub fn split(e: Event): (str, Event)? {
  let n = event_name(e)
  let i = n.find("/")?
  some((n[0..i], renamed(e, n[i + 1..n.len()])))
}

/// The event as part `id` sees it, if it came from inside that part.
pub fn within(e: Event, id: str): Event? {
  let (p, inner) = split(e)?
  if p == id { some(inner) } else { none }
}

/// Part `id`'s next state: `update(s, inner)` if `e` came from inside it, else `s` as it is. If
/// `update` panics, the part keeps `s` (with a line on stderr) and the rest of the page goes on.
pub fn route<S>(e: Event, id: str, s: S, update: (S, Event) => S): S {
  let inner = within(e, id) else return s
  catch update(s, inner) else x => {
    eprint("splash: part {id}'s update panicked ({x}); it keeps its state")
    s
  }
}

// ---- pages ----

/// How a page looks, apart from its view: its title, its stylesheet (in `<head>`), the
/// stylesheets and scripts it links, and how often it refreshes. Build one with `titled` and the
/// `with_*` functions: `splash.titled("my site").with_css(CSS).with_link(splash.asset("site.css", text))`.
pub struct Page {
  title: str,
  css: str,
  links: [str],
  scripts: [str],
  every: int,
  hub: Hub?,
  topics: [str],
  log: Log,
}

/// A page titled `title`, styled with `BASE_CSS`, linking nothing, refreshing every `EVERY` ms.
pub fn titled(title: str): Page = Page {
  title,
  css: BASE_CSS,
  links: [],
  scripts: [],
  every: EVERY,
  hub: none,
  topics: [],
  log: Quiet,
}

/// The same page with the stylesheet `css` instead (`BASE_CSS + mine` to build on the defaults,
/// "" for none). It is live: change it, and open pages restyle at their next refresh.
pub fn with_css(p: Page, css: str): Page = Page { css, ..p }

/// The same page, also linking the stylesheet at `href` (`<link rel="stylesheet">`, after the
/// others). Links are live too: add, drop or re-version one, and open pages follow.
pub fn with_link(p: Page, href: str): Page = Page { links: p.links + [href], ..p }

/// The same page, also loading the script at `src` (`<script defer>`): where your hooks live
/// (`splash.hooks.chart = {...}`). Scripts load once, with the page; a changed list reaches
/// open pages at their next reload, not live.
pub fn with_script(p: Page, src: str): Page = Page { scripts: p.scripts + [src], ..p }

/// The same page, refreshing every `every` ms.
pub fn with_every(p: Page, every: int): Page = Page { every, ..p }

/// The same page, pushed to by `hub`: open pages listen on its stream (answer it with `stream`),
/// and answering an event tells them all to fetch at once.
pub fn with_hub(p: Page, hub: Hub): Page = Page { hub: some(hub), ..p }

/// The same page, about `topics` (with a hub): it hears `changed(hub, topic)` only for these, and
/// its events tell only these (`["board:42"]`). A page with no topics hears every change. Topics
/// are live: a view about another board names another topic, and the page's stream follows.
pub fn with_topics(p: Page, topics: [str]): Page = Page { topics, ..p }

/// The same page, also about `topic`.
pub fn with_topic(p: Page, topic: str): Page = Page { topics: p.topics + [topic], ..p }

/// The same page, logging at `level`: on the server (stderr) every answer it makes, and in the
/// browser's console everything the page sends and receives (a visitor can raise their own
/// page's level with `splash.log("debug")` in the console).
pub fn with_log(p: Page, level: Log): Page = Page { log: level, ..p }

/// The answer to any request for a live page `p` showing `view`. A visit gets the whole page.
/// splash's own requests (refreshes, events, moves) get only what the page needs to patch
/// itself: the title and the view, plus the stylesheets if they changed. A refresh whose page
/// already shows all that gets a bare 204 (an idle tab costs a few bytes per poll).
pub fn answer(req: http.server.Req, p: Page, view: str): http.Resp {
  let ev = event(req)
  if view == BUSY {
    say(p.log, Info, "{seq(req)} {req.method} {req.path} {what(ev, "")} -> 429 busy")
    return http.Resp { status: 429, headers: {"retry-after": "1"}, body: "" }
  }
  if ev is some(_) {
    match p.hub {
      some(hub) => if p.topics.len() == 0 {
        changed(hub)
      } else {
        for t in p.topics { changed(hub, t) }
      }
      none => {}
    }
  }
  let h = fingerprint(p, view)
  let had = req.headers.get("x-splash-hash") else ""
  let kind = req.headers.get(HEADER) else ""
  if kind == "poll" && had == h {
    if says(p.log, Debug) {
      say(
        p.log,
        Debug,
        "{seq(req)} {req.method} {req.path} {what(ev, kind)} -> 204 unchanged ({h})",
      )
    }
    return http.Resp { status: 204, headers: {"x-splash-hash": h}, body: "" }
  }
  if says(p.log, Info) {
    let changed = if had == "" {
      ""
    } else if had == h {
      ", same as the page has"
    } else {
      ", page had {had}"
    }
    say(p.log, Info, "{seq(req)} {req.method} {req.path} {what(ev, kind)} -> 200 view {h}{changed}")
  }
  var headers = {"content-type": "text/html; charset=utf-8", "x-splash-hash": h}
  let body = if kind == "" {
    page(p, view, h)
  } else {
    let head = head_of(had) != head_of(h)
    if !head { headers["x-splash-head"] = "same" }
    match diffed(req, p, view, had, head) {
      some(d) => {
        headers["x-splash-diff"] = "1"
        headers["x-splash-title"] = encoding.percent_encode(p.title)
        say(
          p.log,
          Debug,
          "{seq(req)} sent a diff of {d.byte_len()} bytes for a view of {view.byte_len()}",
        )
        d
      }
      none => fragment(p, view, head)
    }
  }
  match p.hub {
    some(hub) => {
      headers["x-splash-topics"] = topics_value(p.topics)
      if kind != "" { keep(hub, view_of(h), view) }
    }
    none => {}
  }
  http.Resp { status: 200, headers, body }
}

// ---- diffs: an answer that sends only what changed ----

/// The answer's body as a diff against the view the page shows, if the page can apply one (it
/// says `x-splash-text: 1` when it holds its view's text), the hub still remembers that view,
/// and the diff is less than half the view. `at,cut,check` on the first line, then the text that
/// replaces `cut` UTF-16 units at `at` (the page's units), `check` the FNV-1a of the result.
fn diffed(req: http.server.Req, p: Page, view: str, had: str, head: bool): str? {
  if head || req.headers.get("x-splash-text") != some("1") { return none }
  let hub = p.hub?
  let base = view_of(had)
  if base == "" { return none }
  let old = recall(hub, base)?
  let d = diff(old, view)
  if d.byte_len() * 2 > view.byte_len() { none } else { some(d) }
}

/// The view half of a fingerprint.
fn view_of(h: str): str = match h.find("-") {
  some(i) => h[i + 1..h.len()]
  none => ""
}

/// `new` as replacements in `old`, as the page applies them: the first line is the `check` (the
/// FNV-1a of `new`'s UTF-16 units) and then `;at,cut,len` per replacement (`cut` units of `old`
/// at `at` replaced by the next `len` units of the text after the line), all in the page's
/// UTF-16 units. The replacements come from Myers' diff over the views' tags (a token ends at
/// each `>`), so changes far apart are sent apart; past `MAX_EDITS` changed tags, one
/// replacement spans them all.
fn diff(old: str, new: str): str {
  let a = tokens(old)
  let b = tokens(new)
  let spans = edits(a, b) else [whole(a, b)]
  var starts: [int] = [0]  // where each token of `old` starts, in UTF-16 units
  for t in a { starts.push(starts[starts.len() - 1] + utf16_len(t)) }
  var head = "{check(new.chars())}"
  var text = ""
  for (a0, a1, b0, b1) in spans {
    let ins = b[b0..b1].join("")
    head += ";{starts[a0]},{starts[a1] - starts[a0]},{utf16_len(ins)}"
    text += ins
  }
  head + "\n" + text
}

/// The most changed tags a diff looks for (past that, the changed stretch goes whole).
let MAX_EDITS = 400

/// `s` cut after each `>`.
fn tokens(s: str): [str] {
  let cs = s.chars()
  var out: [str] = []
  var from = 0
  for i in 0..cs.len() {
    if cs[i] == '>' {
      out.push(str(cs[from..i + 1]))
      from = i + 1
    }
  }
  if from < cs.len() { out.push(str(cs[from..cs.len()])) }
  out
}

fn utf16_len(s: str): int {
  var n = 0
  for c in s.chars() { n += units(c) }
  n
}

/// One replacement covering everything between the common start and the common end.
fn whole(a: [str], b: [str]): (int, int, int, int) {
  let n = min(a.len(), b.len())
  var p = 0
  while p < n && a[p] == b[p] { p += 1 }
  var e = 0
  while e < n - p && a[a.len() - 1 - e] == b[b.len() - 1 - e] { e += 1 }
  (p, a.len() - e, p, b.len() - e)
}

/// The stretches where `a` and `b` differ, as `(a0, a1, b0, b1)` (`a[a0..a1]` becomes
/// `b[b0..b1]`), in order; none if there are more than `MAX_EDITS` changed tokens. Myers' O(ND)
/// diff: find the furthest reach on each diagonal for each number of edits, then walk back.
fn edits(a: [str], b: [str]): [(int, int, int, int)]? {
  let n = a.len()
  let m = b.len()
  let most = min(n + m, MAX_EDITS)
  let off = most + 1
  var v: [int] = (0..2 * most + 3).map(_ => 0)
  var trace: [[int]] = []
  var found = -1
  for d in 0..most + 1 {
    trace.push(v)
    var k = -d
    while k <= d {
      var x = if k == -d || (k != d && v[off + k - 1] < v[off + k + 1]) {
        v[off + k + 1]
      } else {
        v[off + k - 1] + 1
      }
      var y = x - k
      while x < n && y < m && a[x] == b[y] {
        x += 1
        y += 1
      }
      v[off + k] = x
      if x >= n && y >= m {
        found = d
        break
      }
      k += 2
    }
    if found >= 0 { break }
  }
  if found < 0 { return none }
  // walk back: the runs of equal tokens, last first
  var runs: [(int, int, int)] = []
  var x = n
  var y = m
  var d = found
  while d >= 0 {
    let k = x - y
    if d == 0 {
      if x > 0 { runs.push((0, 0, x)) }
      break
    }
    let w = trace[d]
    let pk = if k == -d || (k != d && w[off + k - 1] < w[off + k + 1]) { k + 1 } else { k - 1 }
    let px = w[off + pk]
    let sx = if pk == k + 1 { px } else { px + 1 }
    if x > sx { runs.push((sx, sx - k, x - sx)) }
    x = px
    y = px - pk
    d -= 1
  }
  var out: [(int, int, int, int)] = []
  var ax = 0
  var by = 0
  var i = runs.len() - 1
  while i >= 0 {
    let (sx, sy, len) = runs[i]
    if sx > ax || sy > by { out.push((ax, sx, by, sy)) }
    ax = sx + len
    by = sy + len
    i -= 1
  }
  if ax < n || by < m { out.push((ax, n, by, m)) }
  some(out)
}

/// How many UTF-16 units `c` takes in the browser.
fn units(c: char): int = if int(c) > 0xFFFF { 2 } else { 1 }

/// FNV-1a (32-bit) over the UTF-16 units of `cs`, as the page computes it over its string.
fn check(cs: [char]): int {
  var h = 0x811c9dc5
  for c in cs {
    let v = int(c)
    if v > 0xFFFF {
      let u = v - 0x10000
      h = fnv_step(h, 0xD800 + (u >> 10))
      h = fnv_step(h, 0xDC00 + (u & 0x3FF))
    } else {
      h = fnv_step(h, v)
    }
  }
  h
}

fn fnv_step(h: int, u: int): int = (h ^ u) * 0x01000193 & 0xffffffff

/// What a request is, for logs.
fn what(ev: Event?, kind: str): str = match ev {
  some(e) => "event {e}"
  none => match kind {
    "poll" => "refresh"
    "nav" => "move"
    _ => "visit"
  }
}

/// The whole HTML of page `p` showing `view`.
pub fn render(p: Page, view: str): str = page(p, view, fingerprint(p, view))

/// The whole HTML of page `p` showing `view`, whose fingerprint is `h`. (Built by appending:
/// the view and the client are long.)
fn page(p: Page, view: str, h: str): str {
  var out = "<!doctype html>\n<html>\n<head>\n<meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width\"><title>"
  out += escape(p.title)
  out += "</title>\n"
  out += links(p)
  out += "<style id=\"splash-css\">"
  out += p.css
  out += "</style>"
  for s in p.scripts {
    out += "<script src=\""
    out += escape(s)
    out += "\" defer></script>"
  }
  out += "\n</head>\n<body>\n<main id=\"splash\">"
  out += view
  out += "</main>\n"
  out += boot(p.every, h, p.hub is some(_), topics_value(p.topics), p.log)
  out += "\n</body>\n</html>\n"
  out
}

/// What one of splash's own requests gets: the title, the stylesheets (when `head`) and the view.
fn fragment(p: Page, view: str, head: bool): str {
  var out = "<title>"
  out += escape(p.title)
  out += "</title>"
  if head {
    out += links(p)
    out += "<style id=\"splash-css\">"
    out += p.css
    out += "</style>"
  }
  out += "<main id=\"splash\">"
  out += view
  out += "</main>"
  out
}

fn links(p: Page): str =
  p.links.map(l => "<link rel=\"stylesheet\" href=\"{escape(l)}\" data-splash>").join("")

/// Serves the live page `p` on `port` (every interface) forever: `view(req)` renders each one
/// (its HTML; handle `event(req)` in it).
pub async fn serve(port: int, p: Page, view: (http.server.Req) => str): ()! uses net {
  await http.server.serve("", port, req => answer(req, p, view(req)))
}

/// Send the page to `to` (a path on this site): after an event, the page moves there without a
/// reload, as a `splash-nav` link would (and Back returns). A plain request gets a 303 redirect.
pub fn redirect(req: http.server.Req, to: str): http.Resp = if req.headers.get(HEADER) is some(_) {
  http.Resp { status: 200, headers: {"x-splash-goto": to}, body: "" }
} else {
  http.Resp { status: 303, headers: {"location": to}, body: "" }
}

/// The same response, also showing `msg` to the user for a few seconds (a toast, styled by
/// `.splash-flash`): "Saved ✓" after an event. Shown once, by the page the response reaches.
pub fn flash(r: http.Resp, msg: str): http.Resp {
  var headers = r.headers
  headers["x-splash-flash"] = encoding.percent_encode(msg)
  http.Resp { headers, ..r }
}

// ---- form errors ----

/// The error message for `field` from `errors` (field name to message), as a
/// `<p class="splash-error">`, or "" if it has none. Put it after the field.
pub fn error_for(errors: {str: str}, field: str): str = match errors.get(field) {
  some(m) => "<p class=\"splash-error\" id=\"{escape(field)}-error\">{escape(m)}</p>"
  none => ""
}

/// The attributes marking `field` invalid if `errors` has a message for it (else ""): put them
/// in the field's tag, `<input name="email"{splash.invalid(errs, "email")}>`. A submitted form
/// that comes back with an invalid field keeps what was typed; otherwise it is cleared.
pub fn invalid(errors: {str: str}, field: str): str = if errors.contains(field) {
  " aria-invalid=\"true\" aria-describedby=\"{escape(field)}-error\""
} else {
  ""
}

// ---- uploads ----

/// A file sent with a form (`<input type="file" name="photo">` in a `splash-submit` form): its
/// name, its media type ("" if the browser didn't know), and its bytes.
pub struct Upload { name: str, mime: str, bytes: [int] }

/// The files a submitted form sent in `field` (several with `multiple`). The field itself holds
/// their names (joined with ", "). Files travel base64-encoded in the request, so a request's
/// limit (`http.wire.MAX_BODY`, 16 MB) allows about 12 MB of files.
pub fn uploads(fields: {str: str}, field: str): [Upload] {
  let prefix = "{FILE}{field}:"
  var out: [Upload] = []
  for k, v in fields {
    if k.starts_with(prefix) {
      match decode_upload(v) {
        some(u) => out.push(u)
        none => {}
      }
    }
  }
  out
}

/// The first file a submitted form sent in `field`, if any.
pub fn upload(fields: {str: str}, field: str): Upload? = uploads(fields, field).first()

/// `fields` with `files` in `field`, as a page sends them (for tests: `Submit("photo",
/// splash.attach({}, "photo", [up]))`).
pub fn attach(fields: {str: str}, field: str, files: [Upload]): {str: str} {
  var out = fields
  out[field] = files.map(f => f.name).join(", ")
  for i, f in files {
    out["{FILE}{field}:{i}"] = f.name + "\n" + f.mime + "\n" + encoding.base64(f.bytes)
  }
  out
}

/// The names of the files a submitted form sent in `field` that are over `max` bytes, without
/// decoding them: the page checks `splash-max-size` before sending, but a request can skip the
/// page, so check again here.
pub fn oversize(fields: {str: str}, field: str, max: int): [str] {
  let prefix = "{FILE}{field}:"
  var out: [str] = []
  for k, v in fields {
    if k.starts_with(prefix) {
      let lines = v.split("\n")
      if lines.len() >= 3 && encoded_size(lines[2]) > max { out.push(lines[0]) }
    }
  }
  out
}

/// How many bytes base64 text `b` holds.
fn encoded_size(b: str): int {
  let n = b.byte_len()
  let pad = if b.ends_with("==") { 2 } else if b.ends_with("=") { 1 } else { 0 }
  n / 4 * 3 - pad
}

let FILE = "splash-file:"

fn decode_upload(v: str): Upload? {
  let i = v.find("\n")?
  let rest = v[i + 1..v.len()]
  let j = rest.find("\n")?
  let bytes = encoding.from_base64(rest[j + 1..rest.len()]) else return none
  some(Upload { name: v[0..i], mime: rest[0..j], bytes })
}

// ---- logging ----

/// How much splash reports. `Info`: one line per event, per change shown, per page joining or
/// leaving, per session started or stopped. `Debug`: every message too (each refresh, each push).
/// Lines carry the browser's request number (`#13`), the same on both sides.
pub enum Log { Quiet, Info, Debug }

/// A level from its name: "debug", "info", anything else `Quiet` (`env.get("SPLASH_LOG")`).
pub fn log_level(s: str): Log = match s.trim().lower() {
  "debug" => Debug
  "info" => Info
  _ => Quiet
}

fn rank(Quiet): int = 0
fn rank(Info): int = 1
fn rank(Debug): int = 2

fn name(Quiet): str = "quiet"
fn name(Info): str = "info"
fn name(Debug): str = "debug"

/// Write `msg` (on stderr) if `level` is at least `min`.
fn say(level: Log, min: Log, msg: str) {
  if says(level, min) {
    eprint("splash {msg}")
  }
}

/// Would `say(level, min, ...)` write? Asked first where building the message costs something.
fn says(level: Log, min: Log): bool = rank(level) >= rank(min)

/// Which browser and which of its requests ("b20fe175#13", as in that browser's console), for logs.
fn seq(req: http.server.Req): str =
  short_id(session_id(req) else "") + "#" + (req.headers.get("x-splash-seq") else "-")

/// A session id, shortened for logs.
fn short_id(sid: str): str = if sid.len() > 8 { sid[0..8] } else { sid }

// ---- push: a hub that tells open pages to fetch now ----

/// The way to a site's hub: make one with `hub()`, run it with `run_hub` (as a `sup` child), answer
/// pages' streams with `stream`, and attach it to pages with `with_hub`.
pub struct Hub { ch: Chan<Tell>, log: Log }

enum Tell {
  Join(out: Chan<str>, topics: [str]),
  Changed(topic: str?),
  Keep(key: str, view: str),
  Recall(key: str, reply: Chan<str?>),
}

/// An open page's stream, and the topics it listens to (none: all).
struct Listener { out: Chan<str>, topics: [str] }

/// How many recent views a hub remembers, to send pages diffs against them.
pub let KEEP_VIEWS = 64

pub fn hub(): Hub = Hub { ch: chan(), log: Quiet }

/// The same hub, logging at `level` (pages joining and leaving, pushes, reloads).
pub fn with_log(h: Hub, level: Log): Hub = Hub { log: level, ..h }

/// Something changed that no event caused (a timer, a background job): tell open pages to fetch.
pub fn changed(h: Hub) = h.ch.send(Changed(none))

/// Something about `topic` changed: tell the pages about it (`with_topics`) to fetch, and the
/// pages about nothing in particular. Other pages stay idle.
pub fn changed(h: Hub, topic: str) = h.ch.send(Changed(some(topic)))

/// Remember `view` (whose hash is `key`) as one an open page shows.
fn keep(h: Hub, key: str, view: str) = h.ch.send(Keep(key, view))

/// The view whose hash is `key`, if the hub still has it (none too if the hub doesn't answer).
fn recall(h: Hub, key: str): str? {
  let reply: Chan<str?> = chan()
  h.ch.send(Recall(key, reply))
  let got = reply.recv_for(200)?
  got
}

/// The topics of a stream's query (`topics=a,b`, each percent-encoded).
fn topics_of(query: str): [str] {
  for (k, v) in url.parse_query(query) {
    if k == "topics" && v != "" {
      return v.split(",").map(t => encoding.percent_decode(t) else t)
    }
  }
  []
}

/// Topics as a page sends them back: each percent-encoded, joined with ",".
fn topics_value(ts: [str]): str = ts.map(t => encoding.percent_encode(t)).join(",")

/// Runs the hub forever (run it as a `sup` child). It tells every open page to fetch when told
/// (`changed`, or an answered event) and after each `auk run --live` reload, and keeps idle
/// streams alive (a comment every 15 s), dropping those whose page has gone.
pub fn run_hub(h: Hub): ()! {
  var pages: [Listener] = []
  var kept: {str: str} = {}
  var order: [str] = []
  var seen = reloads()
  var idle = 0
  loop {
    match h.ch.recv_for(250) {
      some(Join(out, topics)) => {
        pages.push(Listener { out, topics })
        let about = if topics.len() == 0 { "" } else { " about {topics.join(", ")}" }
        say(h.log, Info, "hub: a page joined{about} ({pages.len()} open)")
      }
      some(Changed(topic)) => pages = tell(h.log, pages, "change", topic)
      some(Keep(key, view)) => if !kept.contains(key) {
        kept[key] = view
        order.push(key)
        while order.len() > KEEP_VIEWS {
          let old = order.remove(0)
          let _ = kept.remove(old)
        }
      }
      some(Recall(key, reply)) => {
        let _ = catch reply.send(kept.get(key))
      }
      none => {
        idle += 1
        if reloads() != seen {
          seen = reloads()
          say(h.log, Info, "hub: code reloaded")
          pages = tell(h.log, pages, "reload", none)
        } else if idle >= 60 {
          idle = 0
          pages = tell(h.log, pages, "", none)
        }
      }
    }
  }
}

/// Does a page listening to `topics` hear a change about `topic` (none: everything)?
fn hears(topics: [str], topic: str?): bool = match topic {
  none => true
  some(t) => topics.len() == 0 || topics.contains(t)
}

/// Send `what` to the pages that hear `topic` ("": a keepalive); the ones whose stream has closed
/// (the page went away) drop out.
fn tell(log: Log, pages: [Listener], what: str, topic: str?): [Listener] {
  let msg = if what == "" { ": still here\n\n" } else { "data: {what}\n\n" }
  var left: [Listener] = []
  var told = 0
  var gone = 0
  for l in pages {
    if !hears(l.topics, topic) {
      left.push(l)
    } else if catch l.out.send(msg) is ok(_) {
      left.push(l)
      told += 1
    } else {
      gone += 1
    }
  }
  if what != "" && says(log, Debug) {
    let about = match topic {
      some(t) => " about {t}"
      none => ""
    }
    say(log, Debug, "hub: pushed \"{what}\"{about} to {told} page(s)")
  }
  if gone > 0 {
    say(log, Info, "hub: {gone} page(s) left ({left.len()} open)")
  }
  left
}

/// The answer to a page's push stream (`?splash=events`), or none for any other request.
pub fn stream(req: http.server.Req, h: Hub): http.server.Reply? {
  if !req.query.split("&").contains("splash=events") { return none }
  let out: Chan<str> = chan()
  h.ch.send(Join(out, topics_of(req.query)))
  some(
    http.server.Stream(
      200,
      {"content-type": "text/event-stream", "cache-control": "no-cache"},
      out,
    ),
  )
}

// ---- sessions: a task per browser ----

/// The cookie naming a browser's session: a random UUID the page's script sets on its first
/// load (secure randomness from the browser, so splash needs no `rand` effect).
pub let SESSION_COOKIE = "splash-sid"

/// How long `ask` waits for a session's answer (ms).
pub let ASK_WAIT = 5000

/// How many requests one session may have waiting, by default. Past that, `ask` answers `BUSY`
/// at once and drops the request, so a page that floods the server can't grow its queue.
pub let MAX_QUEUE = 16

/// What `ask` answers when the session's queue is full. `answer` turns it into a `429` with
/// `Retry-After: 1`, which the page ignores (its next refresh catches up).
pub let BUSY = "<!-- splash: busy -->"

/// A request on its way to its session: its event (none: just show), and where to answer.
struct Route { sid: str, event: Event?, reply: Chan<str> }

/// What the sessions' task hears: a request, or a session saying it answered one.
enum Msg { Ask(r: Route), Done(sid: str) }

/// The way to a site's sessions: make one with `sessions()`, run them with `run_sessions` (as a
/// `sup` child) and ask them with `ask` (in the web handler).
pub struct Sessions { ch: Chan<Msg>, log: Log, queue: int }

pub fn sessions(): Sessions = Sessions { ch: chan(), log: Quiet, queue: MAX_QUEUE }

/// The same sessions, logging at `level` (sessions started and stopped, each event per session).
pub fn with_log(s: Sessions, level: Log): Sessions = Sessions { log: level, ..s }

/// The same sessions, letting each one have at most `n` requests waiting (`MAX_QUEUE` by default).
pub fn with_queue(s: Sessions, n: int): Sessions = Sessions { queue: max(n, 1), ..s }

/// This request's session id, from its cookie (none on a first visit, or if it looks wrong).
pub fn session_id(req: http.server.Req): str? {
  let cookies = req.headers.get("cookie") else return none
  for part in cookies.split(";") {
    let kv = part.trim()
    if kv.starts_with(SESSION_COOKIE + "=") {
      let id = kv[SESSION_COOKIE.len() + 1..kv.len()]
      let ok = id.len() >= 8 &&
        id.len() <= 64 &&
        id.chars().all(c => c.is_alpha() || c.is_digit() || c == '-')
      return if ok { some(id) } else { none }
    }
  }
  none
}

/// The view (HTML) of this request's session, after applying its event if it has one. A first
/// visit (no session yet) gets the view of a fresh state; its page starts a session right away.
/// If the session doesn't answer within `ASK_WAIT` ms (its task is being restarted), a short
/// notice instead: the page's next refresh asks again.
pub fn ask(s: Sessions, req: http.server.Req): str {
  let reply: Chan<str> = chan()
  let sid = session_id(req) else ""
  let ev = event(req)
  match ev {
    some(e) => if says(s.log, Info) { say(s.log, Info, "{seq(req)} session: event {e}") }
    none => if says(s.log, Debug) { say(s.log, Debug, "{seq(req)} session: view") }
  }
  s.ch.send(Ask(Route { sid, event: ev, reply }))
  reply.recv_for(ASK_WAIT) else {
    say(s.log, Info, "{seq(req)} session: no answer in {ASK_WAIT} ms")
    "<p class=\"splash-error\">One moment…</p>"
  }
}

/// Runs a site's sessions until `s` is closed (run it as a `sup` child). Each browser session
/// gets a task of its own, holding a state that starts as `init()`; each event of that session is
/// applied with `update`, and `view` renders it. Sessions share nothing: a panic in `update` or
/// `view` starts that one session over from `init()` (with a line on stderr), and the others
/// don't notice. At most `max` sessions live at once: past that, the least recently used stops.
/// A session with `queue` requests already waiting gets `BUSY` for the next ones.
pub fn run_sessions<S>(
  s: Sessions,
  init: () => S,
  update: (S, Event) => S,
  view: (S) => str,
  max: int,
): ()! {
  var chans: {str: Chan<Route>} = {}
  var tasks: {str: Task<()>} = {}
  var recent: [str] = []
  var waiting: {str: int} = {}
  for m in s.ch {
    let r = match m {
      Done(sid) => {
        match waiting.get(sid) {
          some(n) => if n <= 1 {
            let _ = waiting.remove(sid)
          } else {
            waiting[sid] = n - 1
          }
          none => {}
        }
        continue
      }
      Ask(r) => r
    }
    if r.sid == "" {
      r.reply.send(catch view(init()) else e => problem(e))
      continue
    }
    if !chans.contains(r.sid) {
      while recent.len() > 0 && recent.len() >= max {
        let old = recent.remove(0)
        stop(&chans, &tasks, old)
        let _ = waiting.remove(old)
        say(
          s.log,
          Info,
          "sessions: stopped {short_id(old)}, the least recently used ({chans.len()} live)",
        )
      }
      let c: Chan<Route> = chan()
      chans[r.sid] = c
      tasks[r.sid] = session(c, s.ch, init, update, view)
      say(s.log, Info, "sessions: started {short_id(r.sid)} ({chans.len()} live)")
    }
    let n = waiting.get(r.sid) else 0
    if n >= s.queue {
      say(s.log, Info, "sessions: {short_id(r.sid)} has {n} requests waiting; answering busy")
      r.reply.send(BUSY)
      continue
    }
    waiting[r.sid] = n + 1
    recent = recent.filter(x => x != r.sid) + [r.sid]
    chans[r.sid].send(r)
  }
  for id in recent {
    stop(&chans, &tasks, id)
  }
}

/// Close session `id`'s channel and wait for its task to finish.
fn stop(chans: var {str: Chan<Route>}, tasks: var {str: Task<()>}, id: str) {
  match chans.remove(id) {
    some(c) => c.close()
    none => {}
  }
  match tasks.remove(id) {
    some(t) => {
      let _ = await any [t]
    }
    none => {}
  }
}

async fn session<S>(
  asks: Chan<Route>,
  done: Chan<Msg>,
  init: () => S,
  update: (S, Event) => S,
  view: (S) => str,
) {
  var state = init()
  for a in asks {
    match a.event {
      some(e) => match catch update(state, e) {
        ok(next) => state = next
        err(x) => {
          eprint("splash: a session's update panicked ({x}); it starts over")
          state = init()
        }
      }
      none => {}
    }
    a.reply.send(catch view(state) else e => problem(e))
    let _ = catch done.send(Done(a.sid))
  }
}

fn problem(e: Err): str = "<p class=\"splash-error\">{escape("{e}")}</p>"

// ---- static files ----

/// Where `static` serves files, and `asset` links them.
pub let STATIC = "/static/"

/// The answer to a request for a static file (`/static/<name>`), or none for any other request:
/// `read(name)` gives the file's text (none: 404). splash reads nothing itself (it has no `fs`
/// effect), so you pass the reading in: `splash.static(req, f => read_static(f))`, with
/// `fn read_static(name: str): str? uses fs` reading `static/{name}` (none if it can't).
/// Names with `..`, a leading `/`, a `\\` or an empty segment are refused (403). Text files
/// only (`http` bodies are text): CSS, JS, SVG, JSON, HTML, plain text. A request with `?v=`
/// (from `asset`) may be cached for good; any other must be checked again each time.
pub fn static(req: http.server.Req, read: (str) => str?): http.Resp? {
  if !req.path.starts_with(STATIC) { return none }
  let name = req.path[STATIC.len()..req.path.len()]
  if !safe_name(name) {
    return some(http.Resp {
      status: 403,
      headers: {"content-type": "text/plain"},
      body: "forbidden",
    })
  }
  let text = read(name) else return some(http.Resp {
    status: 404,
    headers: {"content-type": "text/plain"},
    body: "not found",
  })
  let cache = if req.query.contains("v=") {
    "public, max-age=31536000, immutable"
  } else {
    "no-cache"
  }
  some(http.Resp {
    status: 200,
    headers: {"content-type": content_type(name), "cache-control": cache},
    body: text,
  })
}

/// The URL of static file `name` whose text is `text`, versioned by its content
/// (`/static/site.css?v=…`): link it on every render, and an edited file gets a new URL, so
/// open pages fetch it again (live), while an unchanged one stays cached.
pub fn asset(name: str, text: str): str = "{STATIC}{name}?v={short_hash(text)}"

fn safe_name(name: str): bool = name != "" &&
  !name.starts_with("/") &&
  !name.contains("\\") &&
  !name.split("/").any(s => s == "" || s == "." || s == "..")

fn content_type(name: str): str {
  let ext = (name.split(".").last() else "").lower()
  match ext {
    "css" => "text/css; charset=utf-8"
    "js" => "text/javascript; charset=utf-8"
    "mjs" => "text/javascript; charset=utf-8"
    "json" => "application/json"
    "svg" => "image/svg+xml"
    "html" => "text/html; charset=utf-8"
    "txt" => "text/plain; charset=utf-8"
    _ => "application/octet-stream"
  }
}

fn short_hash(s: str): str = "{hash.fnv1a64(s.bytes()) & 0xffffffff}"

// ---- testing without a browser ----

/// A pretend browser for tests: it sends `handler` the requests a real page would (with a
/// session cookie, the page's fingerprint and splash's headers) and keeps what the page would
/// show. `let b = splash.browser(handle)`, then `b.open("/")`, `b.send(Click("like", ""))`,
/// `b.go("/about")`, `b.refresh()`; each returns the view, and `b.view`, `b.title`, `b.url`,
/// `b.flash` and `b.status` tell the rest. A `redirect` is followed.
pub struct Browser {
  handler: (http.server.Req) => http.Resp,
  url: str,
  sid: str,
  hash: str,
  view: str,
  title: str,
  flash: str,
  status: int,
}

/// A browser on `handler`, with a session of its own (`with_session` for another one).
pub fn browser(handler: (http.server.Req) => http.Resp): Browser = Browser {
  handler,
  url: "/",
  sid: "test-browser-1",
  hash: "",
  view: "",
  title: "",
  flash: "",
  status: 0,
}

/// The same browser, as session `sid` (8 to 64 letters, digits or `-`): two browsers with
/// different sessions are two visitors.
pub fn with_session(b: Browser, sid: str): Browser = Browser { sid, ..b }

/// Visit `url` (typed in, or reloaded): the whole page. Returns the view.
pub fn open(b: var Browser, url: str): str {
  b.url = url
  b.hash = ""
  fetch(&b, "GET", "", "")
}

/// Move to `url` as a `splash-nav` link does. Returns the view.
pub fn go(b: var Browser, url: str): str {
  b.url = url
  fetch(&b, "GET", "nav", "")
}

/// Refresh as an open page does every `every` ms. Returns the view (the same one after a 204).
pub fn refresh(b: var Browser): str = fetch(&b, "GET", "poll", "")

/// Send event `e`, as clicking, typing or submitting would. Returns the new view.
pub fn send(b: var Browser, e: Event): str = fetch(&b, "POST", "event", form(e))

fn fetch(b: var Browser, method: str, kind: str, body: str): str {
  var headers = {"host": "localhost", "cookie": "{SESSION_COOKIE}={b.sid}"}
  if kind != "" {
    headers[HEADER] = kind
    headers["x-splash-hash"] = b.hash
  }
  if body != "" { headers["content-type"] = "application/x-www-form-urlencoded" }
  let handler = b.handler
  let r = handler(http.server.request(method, b.url, headers, body))
  b.status = r.status
  b.flash = match r.headers.get("x-splash-flash") {
    some(f) => encoding.percent_decode(f) else f
    none => ""
  }
  // a redirect's flash shows on the page moved to, as it does in a browser
  let said = b.flash
  match r.headers.get("x-splash-goto") {
    some(to) => {
      let v = go(&b, to)
      if b.flash == "" { b.flash = said }
      return v
    }
    none => {}
  }
  match r.headers.get("location") {
    some(to) => {
      let v = open(&b, to)
      if b.flash == "" { b.flash = said }
      return v
    }
    none => {}
  }
  if r.status == 204 || r.status == 429 { return b.view }
  b.hash = r.headers.get("x-splash-hash") else ""
  b.view = live_part(r.body)
  b.title = between(r.body, "<title>", "</title>") else b.title
  b.view
}

/// The live part (`#splash`) of a page or a fragment.
fn live_part(doc: str): str {
  let open = "<main id=\"splash\">"
  let i = doc.find(open) else return doc
  let rest = doc[i + open.len()..doc.len()]
  let pieces = rest.split("</main>")
  pieces.take(pieces.len() - 1).join("</main>")
}

fn between(s: str, a: str, b: str): str? {
  let i = s.find(a)?
  let rest = s[i + a.len()..s.len()]
  let j = rest.find(b)?
  some(rest[0..j])
}

/// The body a page sends for event `e` (form-encoded): `event` reads it back.
pub fn form(e: Event): str = url.build_query(pairs(e))

fn pairs(e: Event): [(str, str)] = match e {
  Click(n, v) => kind("click", n) + [("value", v)]
  Submit(n, fs) => fs.entries() + kind("submit", n)
  Input(n, v) => kind("input", n) + [("value", v)]
  Change(n, v) => kind("change", n) + [("value", v)]
  Validate(n, fs) => fs.entries() + kind("validate", n)
  Blur(n, v) => kind("blur", n) + [("value", v)]
  Key(n, k, v) => kind("key", n) + [("key", k), ("value", v)]
  Enter(n, v, t) => kind("enter", n) + [("value", v), ("target", t)]
  Leave(n, v, t) => kind("leave", n) + [("value", v), ("target", t)]
  Drop(n, v, t) => kind("drop", n) + [("value", v), ("target", t)]
  Bottom(n, v) => kind("bottom", n) + [("value", v)]
  Js(n, v) => kind("js", n) + [("value", v)]
}

fn kind(k: str, n: str): [(str, str)] = [("splash-kind", k), ("splash-event", n)]

/// The view after `events`, starting from `init()`: a session's three functions tested without
/// a server. `play(init, update, view, [Click("add", ""), Click("add", "")])`.
pub fn play<S>(init: () => S, update: (S, Event) => S, view: (S) => str, events: [Event]): str =
  view(events.reduce(init(), (s, e) => update(s, e)))

// ---- reading and using the page a test browser shows ----

/// One step of a selector: `tag#id.class[attr][attr=value]`, any part left out.
struct Simple { tag: str, id: str, classes: [str], attrs: [(str, str?)] }

/// An element of the view, and the elements it is inside (outermost first).
struct Spot { el: html.Element, up: [html.Element] }

/// `sel` as steps, outermost first: `"form .row input[name=email]"`. Steps are matched as
/// descendants, as in CSS; no other combinators or pseudo-classes.
fn selector(sel: str): [Simple] = sel.split().map(simple)

fn simple(s: str): Simple {
  let cs = s.chars()
  var tag = ""
  var id = ""
  var classes: [str] = []
  var attrs: [(str, str?)] = []
  var i = 0
  let word = (from: int) => {
    var j = from
    while j < cs.len() && cs[j] != '#' && cs[j] != '.' && cs[j] != '[' { j += 1 }
    j
  }
  let start = word(0)
  tag = str(cs[0..start]).lower()
  i = start
  while i < cs.len() {
    if cs[i] == '#' {
      let j = word(i + 1)
      id = str(cs[i + 1..j])
      i = j
    } else if cs[i] == '.' {
      let j = word(i + 1)
      classes.push(str(cs[i + 1..j]))
      i = j
    } else {
      var j = i + 1
      while j < cs.len() && cs[j] != ']' { j += 1 }
      let inner = str(cs[i + 1..j])
      match inner.find("=") {
        some(k) => {
          var v = inner[k + 1..inner.len()]
          if v.len() >= 2 &&
            (v.starts_with("\"") && v.ends_with("\"") || v.starts_with("'") && v.ends_with("'")) {
            v = v[1..v.len() - 1]
          }
          attrs.push((inner[0..k].lower(), some(v)))
        }
        none => attrs.push((inner.lower(), none))
      }
      i = j + 1
    }
  }
  Simple { tag, id, classes, attrs }
}

fn fits(e: html.Element, s: Simple): bool {
  if s.tag != "" && s.tag != "*" && e.name != s.tag { return false }
  if s.id != "" && html.attr(e, "id") != some(s.id) { return false }
  if !s.classes.all(c => html.has_class(e, c)) { return false }
  s.attrs.all((k, v) => match v {
    none => html.attr(e, k) is some(_)
    some(want) => html.attr(e, k) == some(want)
  })
}

/// Does the spot's element match the whole selector (its last step on the element, the others on
/// the elements it is inside, in order)?
fn fits_all(spot: Spot, steps: [Simple]): bool {
  let last = steps.last() else return false
  if !fits(spot.el, last) { return false }
  var k = steps.len() - 2
  var i = spot.up.len() - 1
  while k >= 0 && i >= 0 {
    if fits(spot.up[i], steps[k]) { k -= 1 }
    i -= 1
  }
  k < 0
}

fn walk(e: html.Element, up: [html.Element], out: var [Spot]) {
  let inside = up + [e]
  for c in html.elements(e) {
    out.push(Spot { el: c, up: inside })
    walk(c, inside, &out)
  }
}

/// Every element of the view, in document order.
fn spots(b: Browser): [Spot] {
  let root = html.parse("<main id=\"splash\">" + b.view + "</main>") else return []
  var out: [Spot] = []
  walk(root, [], &out)
  out
}

/// The view's elements matching `sel`, and holding `text` (any text, for "").
fn found(b: Browser, sel: str, text: str): [Spot] {
  let steps = selector(sel)
  spots(b).filter(s => fits_all(s, steps) && (text == "" || html.text(s.el).contains(text)))
}

/// The elements of the view matching `sel` (CSS-like: tags, `#id`, `.class`, `[attr]`,
/// `[attr=value]`, and descendants: `"form .row input[name=email]"`).
pub fn find(b: Browser, sel: str): [html.Element] = found(b, sel, "").map(s => s.el)

/// The elements of the view matching `sel` whose text contains `text`.
pub fn find(b: Browser, sel: str, text: str): [html.Element] = found(b, sel, text).map(s => s.el)

/// Does the view have an element matching `sel`?
pub fn has(b: Browser, sel: str): bool = found(b, sel, "").len() > 0

/// The text of the first element matching `sel`, trimmed ("" if there's none).
pub fn text(b: Browser, sel: str): str = match found(b, sel, "").first() {
  some(s) => html.text(s.el).trim()
  none => ""
}

/// The innermost of `spot`'s element and the elements it's inside that has attribute `a`, with
/// the elements that one is inside.
fn closest(spot: Spot, a: str): Spot? {
  if html.attr(spot.el, a) is some(_) { return some(spot) }
  var i = spot.up.len() - 1
  while i >= 0 {
    if html.attr(spot.up[i], a) is some(_) {
      return some(Spot { el: spot.up[i], up: spot.up.take(i) })
    }
    i -= 1
  }
  none
}

/// `name` as the page names an event from `spot`: inside parts, `"part/name"`.
fn scoped_name(spot: Spot, name: str): str {
  var ids: [str] = []
  for e in spot.up + [spot.el] {
    match html.attr(e, "splash-part") {
      some(id) => ids.push(id)
      none => {}
    }
  }
  (ids + [name]).join("/")
}

fn one(b: Browser, sel: str, text: str): Spot! {
  let all = found(b, sel, text)
  let what = if text == "" { "`{sel}`" } else { "`{sel}` with \"{text}\"" }
  all.first() else fail("no element matches {what} in the view")
}

/// Click the first element matching `sel`, as a user would: a `splash-click` (on it, or around
/// it) sends `Click`, a checkbox or radio with `splash-change` sends `Change`, a link inside
/// `splash-nav` moves. Confirmations (`splash-confirm`) are accepted. Returns the new view.
pub fn click(b: var Browser, sel: str): str! = click_spot(&b, one(b, sel, "")?)

/// Click the first element matching `sel` whose text contains `text`:
/// `b.click("button", "like")`.
pub fn click(b: var Browser, sel: str, text: str): str! = click_spot(&b, one(b, sel, text)?)

fn click_spot(b: var Browser, spot: Spot): str! {
  match closest(spot, "splash-click") {
    some(c) => {
      let name = html.attr(c.el, "splash-click") else ""
      return send(&b, Click(scoped_name(c, name), html.attr(c.el, "splash-value") else ""))
    }
    none => {}
  }
  let kind = html.attr(spot.el, "type") else ""
  match html.attr(spot.el, "splash-change") {
    some(name) => if kind == "checkbox" || kind == "radio" {
      let on = html.attr(spot.el, "checked") is some(_)
      let v = if on && kind == "checkbox" { "" } else { html.attr(spot.el, "value") else "on" }
      return send(&b, Change(scoped_name(spot, name), v))
    }
    none => {}
  }
  match closest(spot, "href") {
    some(a) => if a.el.name == "a" {
      let navs = (a.up + [a.el]).filter(e => html.attr(e, "splash-nav") is some(_))
      match navs.last() {
        some(n) => if html.attr(n, "splash-nav") != some("off") {
          return go(&b, html.attr(a.el, "href") else "/")
        }
        none => {}
      }
      return open(&b, html.attr(a.el, "href") else "/")
    }
    none => {}
  }
  fail("clicking <{spot.el.name}> sends nothing: it has no splash-click, isn't a splash-change checkbox and isn't a link")
}

/// Type `value` into the field matching `sel`: `Input` for `splash-input`, `Change` for
/// `splash-change`, and `Validate` (with the form's other fields) inside a `splash-validate`
/// form. Returns the new view.
pub fn fill(b: var Browser, sel: str, value: str): str! {
  let spot = one(b, sel, "")?
  match html.attr(spot.el, "splash-input") {
    some(name) => return send(&b, Input(scoped_name(spot, name), value))
    none => {}
  }
  match html.attr(spot.el, "splash-change") {
    some(name) => return send(&b, Change(scoped_name(spot, name), value))
    none => {}
  }
  match closest(spot, "splash-validate") {
    some(f) => {
      var fs = fields_of(f.el)
      match html.attr(spot.el, "name") {
        some(n) => fs[n] = value
        none => {}
      }
      return send(&b, Validate(scoped_name(f, html.attr(f.el, "splash-validate") else ""), fs))
    }
    none => {}
  }
  fail("typing in `{sel}` sends nothing: it has no splash-input or splash-change and isn't in a splash-validate form")
}

/// Submit the form matching `sel` (or the form around it), with the fields its view shows and
/// `fields` over them: `b.submit("form", {"name": "Ann"})`. Returns the new view.
pub fn submit(b: var Browser, sel: str, fields: {str: str}): str! {
  let spot = one(b, sel, "")?
  let f = closest(spot, "splash-submit") else return fail("`{sel}` isn't (in) a splash-submit form")
  var fs = fields_of(f.el)
  for k, v in fields { fs[k] = v }
  send(&b, Submit(scoped_name(f, html.attr(f.el, "splash-submit") else ""), fs))
}

/// Press `key` in the element matching `sel` (`splash-keydown`, and its `splash-keys`).
pub fn press(b: var Browser, sel: str, key: str): str! {
  let spot = one(b, sel, "")?
  let k = closest(spot, "splash-keydown") else return fail("`{sel}` has no splash-keydown")
  if !keys_allow(k.el, key) { return fail("`{sel}` doesn't listen for {key} (splash-keys)") }
  let v = html.attr(spot.el, "value") else ""
  send(&b, Key(scoped_name(k, html.attr(k.el, "splash-keydown") else ""), key, v))
}

/// Press `key` with nothing focused: every `splash-window-keydown` that listens for it hears it.
pub fn press(b: var Browser, key: str): str {
  let listeners = found(b, "[splash-window-keydown]", "").filter(s => keys_allow(s.el, key))
  for s in listeners {
    let name = html.attr(s.el, "splash-window-keydown") else ""
    let _ = send(&b, Key(scoped_name(s, name), key, html.attr(s.el, "splash-value") else ""))
  }
  b.view
}

/// Scroll to the end of the element matching `sel` (a `splash-viewport-bottom`): `Bottom`.
pub fn scroll_to_end(b: var Browser, sel: str): str! {
  let spot = one(b, sel, "")?
  let e = closest(
    spot,
    "splash-viewport-bottom",
  ) else return fail("`{sel}` has no splash-viewport-bottom")
  let name = html.attr(e.el, "splash-viewport-bottom") else ""
  send(&b, Bottom(scoped_name(e, name), html.attr(e.el, "splash-value") else ""))
}

fn keys_allow(e: html.Element, key: str): bool = match html.attr(e, "splash-keys") {
  some(ks) => ks.split().contains(key)
  none => true
}

/// A form's fields as its view sets them: named inputs (checked boxes only; not buttons or
/// files), textareas, and selects (the `selected` option, else the first).
fn fields_of(f: html.Element): {str: str} {
  var out: {str: str} = {}
  var all: [Spot] = []
  walk(f, [], &all)
  for s in all {
    let e = s.el
    let name = html.attr(e, "name") else continue
    if e.name == "input" {
      let kind = (html.attr(e, "type") else "text").lower()
      if kind == "submit" ||
        kind == "button" ||
        kind == "file" ||
        kind == "image" ||
        kind == "reset" {
        continue
      }
      if (kind == "checkbox" || kind == "radio") && html.attr(e, "checked") is none { continue }
      out[name] = html.attr(
        e,
        "value",
      ) else if kind == "checkbox" || kind == "radio" { "on" } else { "" }
    } else if e.name == "textarea" {
      out[name] = html.text(e)
    } else if e.name == "select" {
      let opts = html.descendants(e, "option")
      let pick = opts.find(o => html.attr(o, "selected") is some(_)) else opts.first() else continue
      out[name] = html.attr(pick, "value") else html.text(pick)
    }
  }
  out
}

// ---- the client ----

/// The page's script on its own, for a page built by hand: the live part must be the element
/// with `id="splash"`.
pub fn script(every: int): str = boot(every, "", false, "", Quiet)

/// `s` as HTML text: `&`, `<`, `>`, `"` and `'` escaped. Put anything a user typed through this.
pub fn escape(s: str): str {
  // most text has none of these, and looking is far cheaper than replacing
  var out = s
  if out.contains("&") { out = out.replace("&", "&amp;") }
  if out.contains("<") { out = out.replace("<", "&lt;") }
  if out.contains(">") { out = out.replace(">", "&gt;") }
  if out.contains("\"") { out = out.replace("\"", "&quot;") }
  if out.contains("'") { out = out.replace("'", "&#39;") }
  out
}

/// What a page reports to say what it shows: its head (title, stylesheet, links), then its view.
fn fingerprint(p: Page, view: str): str =
  "{short_hash(p.title + "\n" + p.css + "\n" + p.links.join("\n"))}-{short_hash(view)}"

/// The head half of a fingerprint.
fn head_of(h: str): str = h.split("-").first() else ""

fn boot(every: int, h: str, push: bool, topics: str, log: Log): str = "<script>const splashEvery = {every}, splashHash = \"{h}\", splashPush = {push}, splashTopics = \"{topics}\", splashLog = \"{name(log)}\";</script>" +
  CLIENT

/// `js` without its comment lines (`// …` on a line of their own) and its indentation, so pages
/// don't carry the client's notes. (No line of the client is inside a multi-line string.)
fn slim(js: str): str =
  js.lines().map(l => l.trim_start()).filter(l => l != "" && !l.starts_with("//")).join("\n")

/// The client. Polls with `setTimeout` (paused while the tab is hidden, backing off to 5 s while
/// the server is unreachable, when `<html>` gets the class `splash-offline`); sends events as
/// form-encoded POSTs; moves between pages with `history.pushState`; patches `#splash` node by
/// node (`morph`), so an input being typed in keeps its focus, cursor and text, and a drag keeps
/// its card and its current target; runs hooks. Sent without its comment lines and indentation.
let CLIENT = slim(r"""
  <script>
  (() => {
    // ---- logging: `splash.log("debug" | "info" | "quiet")` in the console (remembered) ----
    const levels = { quiet: 0, info: 1, debug: 2 };
    const stored = () => { try { return localStorage.getItem("splash-log"); } catch (e) { return null; } };
    let level = levels[stored() || splashLog] ?? 0;
    const say = (min, ...args) => { if (level >= min) console.log("[splash]", ...args); };
    const warn = (...args) => console.warn("[splash]", ...args);
    // hooks may be defined before this script runs (a script in <head>) or after (`with_script`)
    const hooks = (self.splash && self.splash.hooks) || {};
    self.splash = {
      hooks,
      log(l) {
        try { localStorage.setItem("splash-log", l); } catch (e) {}
        level = levels[l] ?? 0;
        console.info("[splash] log level:", l, "(levels: quiet, info, debug)");
      },
      // an event from your own script: Js(name, value) on the server, scoped to el's parts
      // (paced by the element's splash-throttle, if it has one)
      send(el, name, value) {
        const go = () => send("event", params("js", scoped(el, name), value == null ? "" : String(value)));
        if (el && el.hasAttribute && el.hasAttribute("splash-throttle")) later(el, go); else go();
      },
      // move to another page of this site without a reload
      go(url) { go(url); },
    };
    const ATTRS = ["splash-click", "splash-change", "splash-input", "splash-submit", "splash-validate", "splash-blur", "splash-keydown", "splash-window-keydown", "splash-click-away", "splash-viewport-bottom", "splash-drag", "splash-drop", "splash-hook", "splash-show", "splash-hide", "splash-toggle", "splash-toggle-class", "splash-add-class", "splash-remove-class"];
    // a short readable path to an element, for logs: #splash > ul > li[splash-key=3]
    const where = (n) => {
      const parts = [];
      for (let e = n.nodeType === 1 ? n : n.parentElement; e && e.id !== "splash"; e = e.parentElement) {
        const k = e.getAttribute("splash-key"), p = e.getAttribute("splash-part"), ev = ATTRS.find((x) => e.hasAttribute(x));
        parts.unshift(e.tagName.toLowerCase() + (e.id ? "#" + e.id : "") + (p !== null ? `[splash-part=${p}]` : "") + (k !== null ? `[splash-key=${k}]` : "") + (ev ? `[${ev}=${e.getAttribute(ev)}]` : ""));
      }
      return ["#splash", ...parts].join(" > ") + (n.nodeType === 3 ? " (text)" : "");
    };
    const decode = (body) => body ? Object.fromEntries(new URLSearchParams(body)) : undefined;
    // an event's name inside parts: "cart/add" for splash-click="add" inside splash-part="cart"
    const scoped = (el, name) => {
      const ids = [];
      for (let p = el && el.closest("[splash-part]"); p; p = p.parentElement && p.parentElement.closest("[splash-part]")) ids.unshift(p.getAttribute("splash-part"));
      return [...ids, name].join("/");
    };

    // with push, polling is only a fallback (in case the stream is down)
    // (a browser without EventSource keeps polling at the normal rate)
    const push = splashPush && !!self.EventSource;
    const every = push ? Math.max(splashEvery, 5000) : splashEvery;
    let hash = splashHash, delay = every, timer, sent = 0, shown = 0, lastEvent = 0, offline = false;
    const root = document.documentElement;
    let changes = null;  // what the current patch changed (for logs)
    const note = (what) => { if (changes) changes.push(what); };
    const same = (x, y) => x.nodeType === y.nodeType && x.nodeName === y.nodeName;
    const key = (n) => n.nodeType === 1 ? n.getAttribute("splash-key") ?? (n.id || null) : null;
    // ---- what the page owns, so a patch leaves it be. Classes the client sets for a moment
    // (a drag, a request in flight) are its own: the server's classes (a green unlock, a red
    // conflict) still patch around them. An element can also be owned for a while: classes and
    // `hidden` set by splash-show/hide/toggle and the class attributes, `disabled` and the text of
    // a splash-disable-with button, upload progress, the tabindex that lets a heading take focus.
    // The self-check skips the same things, so it never throws #splash away over them.
    const CLIENT_CLASS = (c) => c === "splash-dragging" || c === "splash-dragover" || c === "splash-loading";
    const owned = new WeakMap();  // el -> { add: Set, remove: Set, attrs: Map(name -> value or null), hold }
    const own = (el) => { let o = owned.get(el); if (!o) owned.set(el, o = { add: new Set(), remove: new Set(), attrs: new Map(), hold: false }); return o; };
    const words = (s) => (s || "").split(/\s+/).filter(Boolean);
    // the class an element should have, given the server's: theirs, less what the page took off,
    // plus what it put on, plus its passing classes
    const classFor = (el, server) => {
      const o = owned.get(el), out = words(server).filter((c) => !CLIENT_CLASS(c) && !(o && o.remove.has(c)));
      if (o) for (const c of o.add) if (!out.includes(c)) out.push(c);
      for (const c of words(el.getAttribute("class"))) if (CLIENT_CLASS(c) && !out.includes(c)) out.push(c);
      return out.join(" ");
    };
    const sameClass = (x, y) => words(x).sort().join(" ") === words(y).sort().join(" ");
    const ownsAttr = (el, name) => { const o = owned.get(el); return !!(o && o.attrs.has(name)); };
    const held = (el) => { const o = owned.get(el); return !!(o && o.hold); };
    const setOwned = (el, name, value) => {
      own(el).attrs.set(name, value);
      if (value === null) el.removeAttribute(name); else el.setAttribute(name, value);
    };
    const release = (el, name) => { const o = owned.get(el); if (o) o.attrs.delete(name); };
    let gesture = null; // { id, el, x, y, armed, over } while a pointer is down on splash-drag
    const pinning = (n) => !!(gesture && gesture.armed && (n === gesture.el || n === gesture.over));
    const morph = (a, b) => {
      if (!same(a, b)) {
        if (pinning(a)) { warn(`kept ${where(a)} through the patch: a drag is holding it`); return; }
        note(`replaced ${where(a)}`); a.replaceWith(b.cloneNode(true)); return;
      }
      if (a.nodeType === 3 || a.nodeType === 8) {
        if (a.nodeValue !== b.nodeValue) { note(`text ${where(a)}: ${JSON.stringify(a.nodeValue)} -> ${JSON.stringify(b.nodeValue)}`); a.nodeValue = b.nodeValue; }
        return;
      }
      if (a.nodeType !== 1) return;
      for (const { name } of [...a.attributes]) if (!b.hasAttribute(name) && name !== "class" && !ownsAttr(a, name)) { note(`removed ${name} on ${where(a)}`); a.removeAttribute(name); }
      for (const { name, value } of [...b.attributes]) {
        if (name !== "class" && !ownsAttr(a, name) && a.getAttribute(name) !== value) { note(`set ${name}=${JSON.stringify(value)} on ${where(a)}`); a.setAttribute(name, value); }
      }
      const cls = classFor(a, b.getAttribute("class"));
      if ((a.getAttribute("class") || "") !== cls) { note(`set class=${JSON.stringify(cls)} on ${where(a)}`); if (cls) a.setAttribute("class", cls); else a.removeAttribute("class"); }
      // what's inside belongs to a script (a chart, an editor), or to the page for now (a button
      // showing its splash-disable-with text): leave it alone
      if (a.hasAttribute("splash-ignore") || held(a)) return;
      // a list the server adds to: rows it sends that the page has are patched where they are,
      // new ones go at the end (or the start); rows it no longer sends stay
      const grow = a.getAttribute("splash-update");
      if (grow === "append" || grow === "prepend") {
        const have = new Map();
        for (const c of a.childNodes) { const k = key(c); if (k !== null) have.set(k, c); }
        const fresh = [];
        for (const n of b.childNodes) {
          const k = key(n);
          if (k !== null && have.has(k)) morph(have.get(k), n);
          else if (k !== null) fresh.push(n.cloneNode(true));
          else if (n.nodeType === 1) warn(`${where(a)} has splash-update="${grow}": give its rows a splash-key (or id), or they can't be added`);
        }
        const first = a.firstChild;
        for (const c of fresh) { if (grow === "append") a.appendChild(c); else a.insertBefore(c, first); note(`added ${where(c)}`); }
        return;
      }
      // children: keyed ones (`splash-key`, or `id`) are matched by key, wherever they moved;
      // the rest by position, looking a few nodes ahead for one inserted or removed, so the
      // nodes after it (a field being typed in) stay themselves
      const keyed = new Map();
      for (const c of a.childNodes) { const k = key(c); if (k !== null) keyed.set(k, c); }
      const news = [...b.childNodes];
      let i = 0;
      for (let j = 0; j < news.length; j++) {
        const n = news[j], k = key(n);
        let cur = a.childNodes[i] || null, match = null;
        if (k !== null) { match = keyed.get(k) || null; keyed.delete(k); }
        else if (cur && key(cur) === null) {
          if (same(cur, n)) match = cur;
          else if (!news.slice(j + 1, j + 4).some((x) => key(x) === null && same(x, cur))) {
            // not an insertion: were nodes removed before one like n?
            const gone = [cur];
            for (let s = cur.nextSibling, t = 0; s && t < 3; s = s.nextSibling, t++) {
              if (key(s) === null && same(s, n)) { match = s; break; }
              gone.push(s);
            }
            if (match) { for (const g of gone) { note(`removed ${where(g)}`); g.remove(); } cur = match; }
            else match = cur;  // morph replaces it
          }
        }
        if (match) { if (match !== cur) { note(`moved ${where(match)}`); a.insertBefore(match, cur); } morph(match, n); }
        else { const c = n.cloneNode(true); a.insertBefore(c, cur); note(`added ${where(c)}`); }
        i++;
      }
      while (a.childNodes.length > i) {
        if (pinning(a.lastChild)) { warn(`kept ${where(a.lastChild)} through the patch: a drag is holding it`); break; }
        note(`removed ${where(a.lastChild)}`); a.lastChild.remove();
      }
      // a field the server owns (an event field) shows the server's state: browsers display a
      // field's current state, which stops following its attributes once touched (an option the
      // user picked ignores `selected` from then on). Spared: only a text field being typed in
      // (focused, in a focused window). A choice (select, checkbox, radio) was sent the moment it
      // was made, and keeps focus long after, so it always follows the server.
      const choice = a.tagName === "SELECT" || a.type === "checkbox" || a.type === "radio";
      const typing = !choice && a === document.activeElement && document.hasFocus();
      if ((a.hasAttribute("splash-change") || a.hasAttribute("splash-input")) && !typing) {
        if (a.tagName === "SELECT") {
          if (a.selectedIndex !== b.selectedIndex) { note(`synced ${where(a)}: option ${a.selectedIndex} -> ${b.selectedIndex}`); a.selectedIndex = b.selectedIndex; }
        } else if (a.type === "checkbox" || a.type === "radio") {
          if (a.checked !== b.hasAttribute("checked")) { note(`synced ${where(a)}: checked ${a.checked} -> ${!a.checked}`); a.checked = b.hasAttribute("checked"); }
        } else if (a.tagName === "TEXTAREA") {
          if (a.value !== b.textContent) { note(`synced ${where(a)}: value`); a.value = b.textContent; }
        } else if ("value" in a) {
          const v = b.getAttribute("value") ?? "";
          if (a.value !== v) { note(`synced ${where(a)}: ${JSON.stringify(a.value)} -> ${JSON.stringify(v)}`); a.value = v; }
        }
      } else if (a.hasAttribute("splash-change") || a.hasAttribute("splash-input")) {
        say(2, `kept ${where(a)} as is: it's being typed in`);
      }
    };
    // the first place two trees differ (null: none), for the self-check
    const differ = (a, b) => {
      if (!same(a, b)) return `${where(a)}: <${a.nodeName}> where the server has <${b.nodeName}>`;
      if ((a.nodeType === 3 || a.nodeType === 8) && a.nodeValue !== b.nodeValue) return `${where(a)}: ${JSON.stringify(a.nodeValue)} where the server has ${JSON.stringify(b.nodeValue)}`;
      if (a.nodeType === 1) {
        if (!sameClass(a.getAttribute("class"), classFor(a, b.getAttribute("class")))) return `${where(a)}: class=${JSON.stringify(a.getAttribute("class"))} where the server has ${JSON.stringify(b.getAttribute("class"))}`;
        for (const { name, value } of [...b.attributes]) {
          if (name !== "class" && !ownsAttr(a, name) && a.getAttribute(name) !== value) return `${where(a)}: ${name}=${JSON.stringify(a.getAttribute(name))} where the server has ${JSON.stringify(value)}`;
        }
        for (const { name } of [...a.attributes]) if (name !== "class" && !b.hasAttribute(name) && !ownsAttr(a, name)) return `${where(a)}: extra attribute ${name}`;
        if (a.hasAttribute("splash-ignore") || held(a)) return null;
        const grow = a.getAttribute("splash-update");
        if (grow === "append" || grow === "prepend") return null;
        if (a.childNodes.length !== b.childNodes.length) return `${where(a)}: ${a.childNodes.length} children where the server has ${b.childNodes.length}`;
        for (let i = 0; i < a.childNodes.length; i++) { const d = differ(a.childNodes[i], b.childNodes[i]); if (d) return d; }
      }
      return null;
    };

    // ---- hooks: splash.hooks.name = { mounted() {}, updated() {}, destroyed() {} } ----
    // `this.el` is the element, `this.send(name, value)` sends Js(name, value). `updated` runs
    // when the server changed the element's attributes (pass data in data-* attributes).
    const live = new Map();
    const attrs = (el) => [...el.attributes].map((x) => x.name + "=" + x.value).join("\n");
    const call = (h, fn) => { try { if (typeof h.ctx[fn] === "function") h.ctx[fn](); } catch (e) { warn(`hook ${h.name}: ${fn} failed:`, e); } };
    const runHooks = () => {
      const top = document.getElementById("splash");
      const els = top ? [...top.querySelectorAll("[splash-hook]")] : [];
      const now = new Set(els);
      for (const [el, h] of live) if (!now.has(el) || el.getAttribute("splash-hook") !== h.name) { live.delete(el); say(1, `hook ${h.name}: destroyed`); call(h, "destroyed"); }
      for (const el of els) {
        const name = el.getAttribute("splash-hook"), h = live.get(el);
        if (!h) {
          const def = hooks[name];
          if (!def) { warn(`no hook named ${JSON.stringify(name)} (define splash.hooks[${JSON.stringify(name)}] = { mounted() {...} })`); continue; }
          const ctx = Object.assign(Object.create(def), { el, send: (n, v) => self.splash.send(el, n, v) });
          const fresh = { ctx, name, attrs: attrs(el) };
          live.set(el, fresh);
          say(1, `hook ${name}: mounted on ${where(el)}`);
          call(fresh, "mounted");
        } else if (h.attrs !== attrs(el)) {
          h.attrs = attrs(el);
          say(2, `hook ${name}: updated`);
          call(h, "updated");
        }
      }
    };

    // ---- flash: a message the server sent with an answer ----
    // shown in a live region that's on the page from the start, so screen readers announce it
    let region = null;
    const toast = (msg) => {
      say(1, "flash:", msg);
      if (region && !region.isConnected) region = null;
      makeRegion();
      const t = document.createElement("div");
      t.className = "splash-flash";
      t.textContent = msg;
      region.appendChild(t);
      setTimeout(() => t.remove(), 4000);
    };
    // the region must exist before the message for it to be announced
    const makeRegion = () => { if (!region) { region = document.createElement("div"); region.id = "splash-flash"; region.setAttribute("role", "status"); region.setAttribute("aria-live", "polite"); document.body.appendChild(region); } };

    // ---- splash-disable-with: the button says so, and can't be pressed, until the answer is in ----
    const disable = (el) => {
      const els = el.tagName === "FORM" ? [...el.querySelectorAll("[splash-disable-with]")] : el.hasAttribute("splash-disable-with") ? [el] : [];
      const undo = [];
      for (const b of els) {
        const o = own(b);
        if (o.hold) continue;
        const was = { html: b.innerHTML, disabled: b.hasAttribute("disabled") };
        o.hold = true;
        setOwned(b, "disabled", "");
        b.textContent = b.getAttribute("splash-disable-with");
        undo.push(() => {
          if (!o.hold) return;
          o.hold = false;
          b.innerHTML = was.html;
          release(b, "disabled");
          if (!was.disabled) b.removeAttribute("disabled");
        });
      }
      return () => { for (const u of undo) u(); };
    };

    // a page's own check before it sends: `splash-confirm="Delete it?"`
    const confirmed = (el) => !el || !el.hasAttribute("splash-confirm") || confirm(el.getAttribute("splash-confirm"));

    // the FNV-1a of a string's UTF-16 units, as the server computes it for a diff
    const fnv = (s) => { let h = 0x811c9dc5; for (let i = 0; i < s.length; i++) h = Math.imul(h ^ s.charCodeAt(i), 0x01000193) >>> 0; return h; };
    // the texts of the views this page showed lately, as the server sent them, by hash: a diff
    // applies to the view its request was sent from (a full page load's text isn't known)
    const texts = new Map();
    const remember = (h, text) => {
      if (text === null || !h) return;
      texts.delete(h);
      texts.set(h, text);
      while (texts.size > 8) texts.delete(texts.keys().next().value);
    };
    const MAIN = '<main id="splash">', END = "</" + "main>";
    // (the head, when sent, comes first, and its stylesheet ends at the first </style>)
    const viewOf = (text, head) => {
      const from = head ? text.indexOf("</style>") : 0, i = text.indexOf(MAIN, from < 0 ? 0 : from);
      return i < 0 || !text.endsWith(END) ? null : text.slice(i + MAIN.length, text.length - END.length);
    };

    // XMLHttpRequest, for a body whose upload progress matters, as a fetch-like answer
    const upload = (url, opts, onProgress) => new Promise((resolve, reject) => {
      const x = new XMLHttpRequest();
      x.open(opts.method, url);
      for (const k in opts.headers) x.setRequestHeader(k, opts.headers[k]);
      x.upload.onprogress = (e) => { if (e.lengthComputable) onProgress(e.loaded / e.total); };
      x.onload = () => resolve({ ok: x.status >= 200 && x.status < 300, status: x.status, headers: { get: (k) => x.getResponseHeader(k) }, text: async () => x.responseText });
      x.onerror = () => reject(new Error("network error"));
      x.send(opts.body);
    });

    // `el`: the element that sent an event, marked `splash-loading` until the answer is in;
    // `after(ok)`: runs once the answer is in (and patched), or the request failed;
    // `opts.undo`: gives back what the page took for the request (a disabled button), just before
    // the answer is patched in; `opts.progress(fraction)`: the upload's progress
    const send = async (kind, body, el, after, opts = {}) => {
      const my = ++sent, t0 = performance.now();
      if (kind !== "poll") lastEvent = my;
      const base = hash, headers = { "x-splash": kind, "x-splash-hash": hash, "x-splash-seq": String(my) };
      if (texts.has(base)) headers["x-splash-text"] = "1";
      if (body) headers["content-type"] = "application/x-www-form-urlencoded";
      say(kind === "poll" ? 2 : 1, `#${my} -> ${kind} ${kind === "nav" ? location.pathname + location.search : ""}`, ...(body && body.length < 4096 ? [decode(body)] : body ? [`(${body.length} bytes)`] : []), `(page shows ${hash || "nothing yet"})`);
      if (el) { el.classList.add("splash-loading"); el.setAttribute("aria-busy", "true"); own(el).attrs.set("aria-busy", "true"); }
      const undo = () => { if (opts.undo) { opts.undo(); opts.undo = null; } };
      let ok = false;
      try {
        const how = { method: body ? "POST" : "GET", headers, body };
        const r = opts.progress ? await upload(location.href, how, opts.progress) : await fetch(location.href, how);
        ok = r.ok;
        if (offline) { offline = false; say(1, "server reachable again"); }
        root.classList.remove("splash-offline");
        delay = every;
        const ms = Math.round(performance.now() - t0);
        const flash = r.headers.get("x-splash-flash");
        if (flash) toast(decodeURIComponent(flash));
        const to = r.headers.get("x-splash-goto");
        if (to) { say(1, `#${my} <- ${r.status} in ${ms} ms: go to ${to}`); go(to); return; }
        if (r.status === 429) { say(1, `#${my} <- 429 in ${ms} ms: the server is busy with this page's earlier requests; dropped`); return; }
        // a later request's answer is already on the page, or this one was sent before the
        // latest event and shows the state from before it
        if (my < shown || my < lastEvent) {
          say(1, `#${my} <- ${r.status} in ${ms} ms: dropped, ` + (my < shown ? `a newer answer (#${shown}) is on the page` : `sent before event #${lastEvent}, so it shows the state from before it`));
          return;
        }
        shown = my;
        if (r.status === 204) { say(2, `#${my} <- 204 in ${ms} ms: unchanged`); return; }
        const topicsNow = r.headers.get("x-splash-topics");
        if (topicsNow !== null && topicsNow !== topics) { topics = topicsNow; say(1, "topics now:", topics || "(all)"); listen(); }
        let text = await r.text();
        let view;
        if (r.headers.get("x-splash-diff")) {
          // a diff against the view this request was sent from: "check;at,cut,len;..." and a
          // newline, then the replacements' text, one after another
          const nl = text.indexOf("\n"), [check, ...hunks] = text.slice(0, nl).split(";");
          const old = texts.get(base);
          view = null;
          if (old !== undefined) {
            const parts = [];
            let pos = 0, from = nl + 1;
            for (const h of hunks) {
              const [at, cut, len] = h.split(",").map(Number);
              parts.push(old.slice(pos, at), text.slice(from, from + len));
              pos = at + cut; from += len;
            }
            parts.push(old.slice(pos));
            view = parts.join("");
          }
          if (view === null || fnv(view) !== Number(check)) {
            warn(`#${my}: a diff didn't apply to view ${base}; asking for the whole view`);
            texts.delete(base); hash = ""; now(); return;
          }
          say(2, `#${my}: a diff of ${text.length} chars made a view of ${view.length}`);
          text = "<title>" + (r.headers.get("x-splash-title") ? decodeURIComponent(r.headers.get("x-splash-title")).replace(/&/g, "&amp;").replace(/</g, "&lt;") : document.title) + "</title>" + MAIN + view + END;
        } else view = viewOf(text, r.headers.get("x-splash-head") !== "same");
        const doc = new DOMParser().parseFromString(text, "text/html");
        if (doc.title && doc.title !== document.title) document.title = doc.title;
        const now_ = document.getElementById("splash"), next = doc.getElementById("splash");
        const newHash = r.headers.get("x-splash-hash") || "";
        undo();
        if (now_ && next) {
          changes = [];
          morph(now_, next);
          const done = changes; changes = null;
          if (done.length) say(1, `#${my} <- ${r.status} in ${ms} ms (${text.length} bytes): view ${newHash}, ${done.length} change(s)`, level >= 2 ? done : "");
          else say(2, `#${my} <- ${r.status} in ${ms} ms: view ${newHash}, nothing to change`);
          // self-check: the page must now match the server's view; if not, say where, and heal
          // by taking the server's version whole
          const live = document.getElementById("splash"), d = differ(live, next);
          if (d) {
            if (gesture && gesture.armed) {
              warn(`#${my}: after patching, the page doesn't match the server's view: ${d}. A drag is in progress, so the tree stays. (Please report this: it's a splash bug.)`);
            } else {
              warn(`#${my}: after patching, the page doesn't match the server's view: ${d}. Replacing it whole. (Please report this: it's a splash bug.)`);
              live.replaceWith(document.importNode(next, true));
            }
          }
          hash = newHash;
          remember(newHash, view);
          runHooks();
          bottoms();
        }
        // the head: sent only when it changed
        if (r.headers.get("x-splash-head") !== "same") {
          // linked stylesheets: follow the new page's list (an edited asset has a new ?v=)
          const hrefs = (d) => [...d.querySelectorAll("link[data-splash]")].map((l) => l.getAttribute("href"));
          if (hrefs(document).join("\n") !== hrefs(doc).join("\n")) {
            say(1, "stylesheets now:", hrefs(doc));
            const css = document.getElementById("splash-css");
            for (const l of document.querySelectorAll("link[data-splash]")) l.remove();
            for (const l of doc.querySelectorAll("link[data-splash]")) document.head.insertBefore(l.cloneNode(true), css);
          }
          const cs = document.getElementById("splash-css"), ns = doc.getElementById("splash-css");
          if (ns && !cs) document.head.appendChild(ns.cloneNode(true));
          else if (cs && !ns) cs.remove();
          else if (cs && ns && cs.textContent !== ns.textContent) { say(1, "stylesheet (CSS) changed"); cs.textContent = ns.textContent; }
        }
      } catch (e) {
        root.classList.add("splash-offline");
        delay = Math.min(delay * 2, 5000);
        if (!offline) { offline = true; say(1, `#${my}: server unreachable (${e.message || e}); retrying every ${delay / 1000} s or less`); }
        else say(2, `#${my}: still unreachable; next try in ${delay} ms`);
      } finally {
        undo();
        if (el) { el.classList.remove("splash-loading"); release(el, "aria-busy"); el.removeAttribute("aria-busy"); }
        if (after) after(ok);
      }
    };
    const params = (kind, name, value, more) => new URLSearchParams({ "splash-kind": kind, "splash-event": name, value, ...more }).toString();
    const busy = (el) => el.classList.contains("splash-loading");
    // a form's fields; with `files`, its files too, base64 (field "splash-file:<name>:<i>")
    const b64 = async (file) => {
      const u8 = new Uint8Array(await file.arrayBuffer());
      let s = "";
      for (let i = 0; i < u8.length; i += 0x8000) s += String.fromCharCode.apply(null, u8.subarray(i, i + 0x8000));
      return btoa(s);
    };
    const fields = async (f, kind, name, files) => {
      const p = new URLSearchParams(), names = {};
      for (const [k, v] of new FormData(f)) {
        if (typeof v === "string") { p.append(k, v); continue; }
        if (!v.name && !v.size) continue;  // a file field left empty
        const list = names[k] = names[k] || [];
        if (files) p.append(`splash-file:${k}:${list.length}`, `${v.name}\n${v.type}\n${await b64(v)}`);
        list.push(v.name);
      }
      for (const k in names) p.set(k, names[k].join(", "));
      p.set("splash-kind", kind);
      p.set("splash-event", name);
      return p.toString();
    };
    const poll = async () => {
      if (!document.hidden) await send("poll");
      timer = setTimeout(poll, delay);
    };
    const now = () => { clearTimeout(timer); poll(); };
    document.addEventListener("visibilitychange", () => { if (!document.hidden) { say(2, "tab visible again: refreshing"); now(); } });
    // push: the server says something changed; fetch now (EventSource reconnects by itself). The
    // stream names the page's topics, and is opened again when the view names others.
    let es = null, topics = splashTopics;
    function listen() {
      if (!push) return;
      if (es) es.close();
      es = new EventSource(location.pathname + "?splash=events" + (topics ? "&topics=" + encodeURIComponent(topics) : ""));
      es.onopen = () => say(2, "push stream open" + (topics ? " for " + topics : ""));
      es.onerror = () => say(2, "push stream interrupted (the browser reconnects by itself)");
      es.onmessage = (e) => { say(1, `push <- ${e.data}`); if (!document.hidden) now(); };
    }
    listen();

    // ---- moving between pages: splash-nav links, back and forward, the server's redirects ----
    // Each history entry remembers its scroll position, and Back puts it back. A move puts focus
    // on the new page's `autofocus` element, else its first heading, else #splash, so a screen
    // reader starts reading the new page.
    if ("scrollRestoration" in history) history.scrollRestoration = "manual";
    let saving = 0;
    const saveScroll = () => {
      saving = 0;
      try { history.replaceState({ ...(history.state || {}), splashScroll: [scrollX, scrollY] }, ""); } catch (e) {}
    };
    addEventListener("scroll", () => { if (!saving) saving = setTimeout(saveScroll, 200); }, { passive: true });
    const focusPage = () => {
      const top = document.getElementById("splash");
      if (!top) return;
      const t = top.querySelector("[autofocus]") || top.querySelector("h1") || top;
      if (t.tabIndex < 0 && !t.hasAttribute("tabindex")) setOwned(t, "tabindex", "-1");
      t.focus({ preventScroll: true });
    };
    const go = (url, back) => {
      const u = new URL(url, location.href);
      if (u.origin !== location.origin) { location.assign(u.href); return; }
      if (!back) { clearTimeout(saving); saveScroll(); history.pushState({}, "", u.href); }
      send("nav").then(() => {
        if (back) {
          const at = history.state && history.state.splashScroll;
          if (at) scrollTo(at[0], at[1]);
          return;
        }
        const target = u.hash && document.getElementById(decodeURIComponent(u.hash.slice(1)));
        if (target) target.scrollIntoView(); else scrollTo(0, 0);
        focusPage();
      });
    };
    addEventListener("popstate", () => { say(1, "back/forward to", location.pathname + location.search); go(location.href, true); });

    // ---- dragging. Pointer moves stay here. The server hears a column when the pointer
    // enters it, when it leaves, and when the card is dropped: one round trip at a time.
    let dragQ = [], dragBusy = false, swallowClick = false;
    const courseOf = (el) => el.getAttribute("splash-value") ?? el.getAttribute("splash-drag") ?? "";
    const targetOf = (el) => el.getAttribute("splash-value") ?? el.getAttribute("splash-drop") ?? "";
    const pumpDrag = () => {
      if (dragBusy || !dragQ.length) return;
      const item = dragQ[0];
      if (!item.zone.isConnected || !item.el.isConnected) { dragQ.shift(); pumpDrag(); return; }
      dragBusy = true;
      dragQ.shift();
      const name = item.zone.getAttribute("splash-drop") || item.name;
      send("event", params(item.kind, scoped(item.zone, name), courseOf(item.el), { target: targetOf(item.zone) }), null, () => { dragBusy = false; pumpDrag(); });
    };
    const enqueueDrag = (kind, el, zone) => {
      const name = zone.getAttribute("splash-drop") || "";
      const target = targetOf(zone);
      const last = dragQ[dragQ.length - 1];
      if (last && last.kind === "enter" && kind === "leave" && last.name === name && last.target === target) { dragQ.pop(); return; }
      if (last && last.kind === "leave" && kind === "enter" && last.name === name && last.target === target) { dragQ.pop(); return; }
      dragQ.push({ kind, el, zone, name, target });
      pumpDrag();
    };
    // an event target can be a text node; closest only exists on elements
    const elOf = (t) => { const n = t && t.nodeType === 1 ? t : t && t.parentElement; return n && n.closest ? n : null; };
    // rectangles, not elementFromPoint: the lifted card sits under the cursor, and pointer
    // capture makes some browsers report that card as the only hit
    const zoneAt = (x, y) => {
      let found = null;
      for (const zone of document.querySelectorAll("[splash-drop]")) {
        if ((zone.getAttribute("splash-drop") || "") === "") continue;
        const r = zone.getBoundingClientRect();
        if (x >= r.left && x <= r.right && y >= r.top && y <= r.bottom) found = zone;
      }
      return found;
    };
    const lift = (el, x, y) => {
      const r = el.getBoundingClientRect();
      const ghost = el.cloneNode(true);
      ghost.removeAttribute("splash-key");
      ghost.classList.remove("splash-dragging");
      ghost.classList.add("splash-ghost");
      const dx = x - r.left, dy = y - r.top;
      ghost.style.cssText = `position:fixed;left:${r.left}px;top:${r.top}px;width:${r.width}px;height:${r.height}px;margin:0;pointer-events:none;z-index:40;box-sizing:border-box;`;
      document.body.appendChild(ghost);
      gesture.ghost = ghost;
      gesture.dx = dx;
      gesture.dy = dy;
    };
    const placeGhost = (x, y) => {
      const g = gesture && gesture.ghost;
      if (!g) return;
      g.style.left = (x - gesture.dx) + "px";
      g.style.top = (y - gesture.dy) + "px";
    };
    const syncDrag = (x, y) => {
      if (!gesture || !gesture.armed) return;
      placeGhost(x, y);
      const zone = zoneAt(x, y);
      if (zone === gesture.over) return;
      if (gesture.over) { gesture.over.classList.remove("splash-dragover"); enqueueDrag("leave", gesture.el, gesture.over); }
      gesture.over = zone;
      if (zone) { zone.classList.add("splash-dragover"); enqueueDrag("enter", gesture.el, zone); }
    };
    const endDrag = (e, commit) => {
      if (!gesture || e.pointerId !== gesture.id) return;
      const g = gesture;
      if (g.armed) syncDrag(e.clientX, e.clientY);
      if (g.armed && commit && g.over) enqueueDrag("drop", g.el, g.over);
      else if (g.armed && g.over) { g.over.classList.remove("splash-dragover"); enqueueDrag("leave", g.el, g.over); }
      g.el.classList.remove("splash-dragging");
      if (g.over) g.over.classList.remove("splash-dragover");
      if (g.ghost) g.ghost.remove();
      try { if (g.el.hasPointerCapture && g.el.hasPointerCapture(e.pointerId)) g.el.releasePointerCapture(e.pointerId); } catch (err) {}
      if (g.armed) { swallowClick = true; setTimeout(() => { swallowClick = false; }, 400); }
      gesture = null;
      noselect(false);
      clearSelect();
    };
    const clearSelect = () => {
      const sel = window.getSelection && window.getSelection();
      if (sel && !sel.isCollapsed && sel.removeAllRanges) sel.removeAllRanges();
    };
    const noselect = (on) => document.documentElement.classList.toggle("splash-noselect", on);
    document.addEventListener("selectstart", (e) => {
      const hit = elOf(e.target);
      if (gesture || (hit && hit.closest("[splash-drag]"))) e.preventDefault();
    });
    document.addEventListener("selectionchange", () => { if (gesture) clearSelect(); });
    document.addEventListener("dragstart", (e) => {
      const el = elOf(e.target);
      if (el && el.closest("[splash-drag]")) e.preventDefault();
    });
    document.addEventListener("pointerdown", (e) => {
      if (e.button !== 0 || gesture) return;
      const hit = elOf(e.target);
      const el = hit && hit.closest("[splash-drag]");
      if (!el || (el.getAttribute("splash-drag") || "") === "" && el.getAttribute("splash-value") === null) return;
      const control = hit.closest("input, textarea, select, button, a");
      if (control && control !== el) return;
      gesture = { id: e.pointerId, el, x: e.clientX, y: e.clientY, armed: false, over: null, ghost: null, dx: 0, dy: 0 };
      noselect(true);
      clearSelect();
    });
    document.addEventListener("pointermove", (e) => {
      if (!gesture || e.pointerId !== gesture.id) return;
      if (e.cancelable) e.preventDefault();
      clearSelect();
      if (!gesture.armed) {
        if (Math.hypot(e.clientX - gesture.x, e.clientY - gesture.y) < 5) return;
        gesture.armed = true;
        // captured only now: captured from the press, a click inside the card (a splash-click
        // on its title) would be retargeted to the card itself
        try { if (gesture.el.setPointerCapture) gesture.el.setPointerCapture(e.pointerId); } catch (err) {}
        gesture.el.classList.add("splash-dragging");
        lift(gesture.el, e.clientX, e.clientY);
      }
      syncDrag(e.clientX, e.clientY);
    }, { passive: false });
    document.addEventListener("pointerup", (e) => endDrag(e, true));
    document.addEventListener("pointercancel", (e) => endDrag(e, false));
    document.addEventListener("click", (e) => {
      if (!swallowClick) return;
      swallowClick = false;
      e.preventDefault();
      e.stopPropagation();
    }, true);

    // ---- changes the page makes by itself, with no trip to the server: tabs, menus, accordions.
    // `splash-show`, `splash-hide` and `splash-toggle` set, clear or flip `hidden` on the elements
    // a selector names ("" for the element itself). `splash-add-class`, `splash-remove-class`
    // and `splash-toggle-class` take classes, and "on <selector>" for elements other than
    // itself: "active on .tab". Hides run first, then shows, then the rest. What the page
    // changed this way is its own: patches keep it.
    const LOCAL = "[splash-show], [splash-hide], [splash-toggle], [splash-add-class], [splash-remove-class], [splash-toggle-class]";
    const pick = (el, sel) => sel ? [...document.querySelectorAll(sel)] : [el];
    const hide = (t, on) => setOwned(t, "hidden", on ? "" : null);
    const classOp = (el, spec, op) => {
      const m = spec.match(/^(.*?)(?:\s+on\s+(.+))?$/), cls = words(m[1]);
      for (const t of pick(el, m[2] && m[2].trim())) {
        const o = own(t);
        for (const c of cls) {
          const on = op === "add" || (op === "toggle" && !t.classList.contains(c));
          if (on) { o.add.add(c); o.remove.delete(c); t.classList.add(c); }
          else { o.remove.add(c); o.add.delete(c); t.classList.remove(c); }
        }
      }
    };
    const local = (el) => {
      say(2, `on the page: ${where(el)}`);
      if (el.hasAttribute("splash-hide")) for (const t of pick(el, el.getAttribute("splash-hide"))) hide(t, true);
      if (el.hasAttribute("splash-show")) for (const t of pick(el, el.getAttribute("splash-show"))) hide(t, false);
      if (el.hasAttribute("splash-toggle")) for (const t of pick(el, el.getAttribute("splash-toggle"))) hide(t, !t.hasAttribute("hidden"));
      if (el.hasAttribute("splash-remove-class")) classOp(el, el.getAttribute("splash-remove-class"), "remove");
      if (el.hasAttribute("splash-add-class")) classOp(el, el.getAttribute("splash-add-class"), "add");
      if (el.hasAttribute("splash-toggle-class")) classOp(el, el.getAttribute("splash-toggle-class"), "toggle");
    };

    // `splash-click-away="name"`: a click anywhere outside the element (while it's shown) sends
    // Click(name, its splash-value): closing a menu or a dialog
    document.addEventListener("click", (e) => {
      for (const el of document.querySelectorAll("#splash [splash-click-away]")) {
        if (el.contains(e.target) || !el.getClientRects().length || busy(el)) continue;
        send("event", params("click", scoped(el, el.getAttribute("splash-click-away")), el.getAttribute("splash-value") || ""), el);
      }
    }, true);

    document.addEventListener("click", (e) => {
      const loc = e.target.closest(LOCAL);
      if (loc && loc.closest("#splash")) local(loc);
      const el = e.target.closest("[splash-click]");
      if (el) {
        e.preventDefault();
        if (busy(el)) { say(1, `click on ${where(el)} ignored: still waiting on the last one`); return; }
        if (!confirmed(el)) { say(1, `click on ${where(el)}: not confirmed`); return; }
        send("event", params("click", scoped(el, el.getAttribute("splash-click")), el.getAttribute("splash-value") || ""), el, null, { undo: disable(el) });
        return;
      }
      if (loc) { if (loc.tagName === "A" || loc.closest("a[href]") === loc) e.preventDefault(); return; }
      // a link inside (or with) splash-nav, to this site, opened plainly, moves without a reload
      const a = e.target.closest("a[href]"), scope = a && a.closest("[splash-nav]");
      if (!scope || scope.getAttribute("splash-nav") === "off") return;
      if (e.defaultPrevented || e.button !== 0 || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
      if ((a.target && a.target !== "_self") || a.hasAttribute("download")) return;
      const u = new URL(a.href, location.href);
      if (u.origin !== location.origin) return;
      if (u.pathname === location.pathname && u.search === location.search && u.hash) return;  // an anchor on this page
      e.preventDefault();
      go(u.href);
    });
    // ---- files: checked before they're sent, and their upload's progress shown ----
    // `splash-max-size="5MB"` (on the file field or the form; B, KB, MB, GB, or KiB, MiB, GiB)
    // and the field's `accept` are checked in the page; a file that fails says why on its field
    // and nothing is sent. While a form's files upload, the form has `splash-progress` (0 to
    // 100) and every `<progress splash-progress>` in it shows the same.
    const SIZES = { b: 1, kb: 1e3, mb: 1e6, gb: 1e9, kib: 1024, mib: 1024 ** 2, gib: 1024 ** 3 };
    const sizeOf = (s) => { const m = /^\s*([\d.]+)\s*([a-z]*)\s*$/i.exec(s || ""); return m ? +m[1] * (SIZES[(m[2] || "b").toLowerCase()] || 1) : Infinity; };
    const nice = (n) => n >= 1e9 ? (n / 1e9).toFixed(1) + " GB" : n >= 1e6 ? (n / 1e6).toFixed(1) + " MB" : n >= 1e3 ? Math.round(n / 1e3) + " KB" : n + " bytes";
    const accepts = (accept, file) => !accept || accept.split(",").map((a) => a.trim().toLowerCase()).filter(Boolean).some((a) =>
      a.startsWith(".") ? file.name.toLowerCase().endsWith(a) : a.endsWith("/*") ? file.type.toLowerCase().startsWith(a.slice(0, -1)) : file.type.toLowerCase() === a);
    const fileProblem = (f) => {
      for (const input of f.querySelectorAll('input[type="file"]')) {
        const max = sizeOf(input.getAttribute("splash-max-size") ?? f.getAttribute("splash-max-size"));
        for (const file of input.files || []) {
          let why = "";
          if (file.size > max) why = `${file.name} is ${nice(file.size)}; the limit is ${nice(max)}.`;
          else if (!accepts(input.getAttribute("accept"), file)) why = `${file.name} isn't a kind of file this takes (${input.getAttribute("accept")}).`;
          if (why) { input.setCustomValidity(why); input.reportValidity(); return why; }
        }
        input.setCustomValidity("");
      }
      return "";
    };
    document.addEventListener("change", (e) => { if (e.target.type === "file" && e.target.setCustomValidity) e.target.setCustomValidity(""); }, true);
    const showProgress = (f) => (x) => {
      const pct = String(Math.round(x * 100));
      setOwned(f, "splash-progress", pct);
      for (const p of f.querySelectorAll("progress[splash-progress]")) { setOwned(p, "value", pct); setOwned(p, "max", "100"); }
    };
    const endProgress = (f) => {
      release(f, "splash-progress");
      for (const p of f.querySelectorAll("progress[splash-progress]")) { release(p, "value"); release(p, "max"); }
    };

    document.addEventListener("submit", async (e) => {
      const f = e.target.closest("[splash-submit]");
      if (!f) return;
      e.preventDefault();
      if (busy(f)) { say(1, `submit of ${where(f)} ignored: still waiting on the last one`); return; }
      if (!confirmed(f) || !confirmed(e.submitter)) { say(1, `submit of ${where(f)}: not confirmed`); return; }
      const problem = fileProblem(f);
      if (problem) { say(1, `submit of ${where(f)}: not sent: ${problem}`); return; }
      clearTimeout(typing.get(f));  // a validation still waiting is moot
      const undoDisable = disable(f);
      f.classList.add("splash-loading");  // busy while its files are read, too
      let body;
      try { body = await fields(f, "submit", scoped(f, f.getAttribute("splash-submit")), true); }
      catch (err) { f.classList.remove("splash-loading"); undoDisable(); warn(`submit of ${where(f)}: couldn't read its files:`, err); return; }
      const files = [...f.querySelectorAll('input[type="file"]')].some((i) => i.files && i.files.length);
      // cleared once the server took it: an answer marking a field invalid keeps what was typed
      send("event", body, f, (ok) => { if (files) endProgress(f); if (ok && !f.querySelector('[aria-invalid="true"]')) f.reset(); },
        { undo: () => { undoDisable(); if (files) endProgress(f); }, progress: files ? showProgress(f) : null });
    });
    // `splash-debounce="ms"`: send once the typing pauses that long (250 ms by default).
    // `splash-throttle="ms"`: send at once, then at most once per that many ms while it goes on
    // (the last one always goes): for a stream of events, like a hook sending scroll or pointer
    // positions with `this.send`.
    const typing = new WeakMap(), paced = new WeakMap();
    const later = (el, fn) => {
      const t = el.getAttribute("splash-throttle");
      if (t !== null) {
        const ms = +t || 250, now = performance.now();
        let p = paced.get(el);
        if (!p) paced.set(el, p = { last: -Infinity, timer: 0, fn: null });
        if (!p.timer && now - p.last >= ms) { p.last = now; fn(); return; }
        p.fn = fn;
        if (!p.timer) p.timer = setTimeout(() => { p.timer = 0; p.last = performance.now(); const f = p.fn; p.fn = null; if (f) f(); }, Math.max(0, ms - (now - p.last)));
        return;
      }
      clearTimeout(typing.get(el));
      typing.set(el, setTimeout(fn, +(el.getAttribute("splash-debounce") || 250)));
    };
    document.addEventListener("input", (e) => {
      const el = e.target.closest("[splash-input]");
      if (el) later(el, () => send("event", params("input", scoped(el, el.getAttribute("splash-input")), el.value)));
      const f = e.target.closest("form[splash-validate]");
      if (f) later(f, async () => send("event", await fields(f, "validate", scoped(f, f.getAttribute("splash-validate")), false)));
    });
    document.addEventListener("change", (e) => {
      const el = e.target.closest("[splash-change]");
      if (!el) return;
      const choice = el.type === "checkbox" || el.type === "radio";
      if (!confirmed(el)) { if (el.type === "checkbox") el.checked = !el.checked; say(1, `change of ${where(el)}: not confirmed`); return; }
      const v = choice ? (el.checked ? el.value || "on" : "") : el.value;
      send("event", params("change", scoped(el, el.getAttribute("splash-change")), v), el);
    });
    document.addEventListener("focusout", (e) => {
      const el = e.target.closest && e.target.closest("[splash-blur]");
      if (el && el.contains(e.target) && (el === e.target || !el.contains(e.relatedTarget))) {
        send("event", params("blur", scoped(el, el.getAttribute("splash-blur")), e.target.value ?? ""));
      }
    });
    document.addEventListener("keydown", (e) => {
      const el = e.target.closest && e.target.closest("[splash-keydown]");
      if (!el) return;
      const only = el.getAttribute("splash-keys");
      if (only && !only.split(/\s+/).includes(e.key)) return;
      if (only && e.key === "Enter") e.preventDefault();  // it's handled: don't also submit a form
      const go = () => send("event", params("key", scoped(el, el.getAttribute("splash-keydown")), e.target.value ?? "", { key: e.key }));
      if (el.hasAttribute("splash-throttle")) later(el, go); else go();
    });
    // `splash-window-keydown="name"`: a key anywhere on the page sends Key(name, key, its
    // splash-value), for shortcuts (Escape to close, "/" to search). Only `splash-keys` when it
    // has them (and those don't do their usual thing). While a field is being typed in, only
    // Escape gets through.
    document.addEventListener("keydown", (e) => {
      const t = e.target, typingIn = t && t.closest && t.closest("input, textarea, select, [contenteditable]");
      for (const el of document.querySelectorAll("#splash [splash-window-keydown]")) {
        const only = el.getAttribute("splash-keys");
        if (only && !only.split(/\s+/).includes(e.key)) continue;
        if (typingIn && e.key !== "Escape") continue;
        if (only) e.preventDefault();
        const go = () => send("event", params("key", scoped(el, el.getAttribute("splash-window-keydown")), el.getAttribute("splash-value") || "", { key: e.key }));
        if (el.hasAttribute("splash-throttle")) later(el, go); else go();
      }
    });

    // ---- splash-viewport-bottom="name": the end of the element came into view (within 300 px,
    // of the window, or of the element itself when it scrolls): Bottom(name, its splash-value).
    // Once per arrival: it asks again only after the element has grown.
    const asked = new WeakMap(), asking = new WeakSet();
    const atBottom = (el) => {
      if (!el.getClientRects().length) return false;
      const scrolls = el.scrollHeight > el.clientHeight + 1 && /(auto|scroll)/.test(getComputedStyle(el).overflowY);
      return scrolls ? el.scrollTop + el.clientHeight >= el.scrollHeight - 300 : el.getBoundingClientRect().bottom <= innerHeight + 300;
    };
    function bottoms() {
      for (const el of document.querySelectorAll("#splash [splash-viewport-bottom]")) {
        if (asking.has(el) || asked.get(el) === el.scrollHeight || !atBottom(el)) continue;
        asked.set(el, el.scrollHeight);
        asking.add(el);
        say(1, `${where(el)}: its end is in view`);
        send("event", params("bottom", scoped(el, el.getAttribute("splash-viewport-bottom")), el.getAttribute("splash-value") || ""), null, () => { asking.delete(el); bottoms(); });
      }
    }
    let looking = 0;
    const lookSoon = () => { if (!looking) looking = requestAnimationFrame(() => { looking = 0; bottoms(); }); };
    document.addEventListener("scroll", lookSoon, { capture: true, passive: true });
    addEventListener("resize", lookSoon);

    // a session of its own: a random id in a cookie; without one yet, ask for this session's
    // view right away (the page shows a fresh one)
    let first = delay;
    if (!/(^|;\s*)splash-sid=/.test(document.cookie)) {
      const id = self.crypto && crypto.randomUUID ? crypto.randomUUID()
        : Array.from({ length: 4 }, () => Math.random().toString(36).slice(2)).join("-");
      document.cookie = "splash-sid=" + id + "; path=/; SameSite=Lax";
      say(1, "new session", id.slice(0, 8));
      hash = "";
      first = 0;
    }
    const sid = (document.cookie.match(/(?:^|;\s*)splash-sid=([^;]*)/) || [])[1] || "";
    say(1, `started: session ${sid.slice(0, 8)} (server logs say ${sid.slice(0, 8)}#n for this tab's request #n), log level ${Object.keys(levels)[level]}, ${push ? "push + polling every " + every / 1000 + " s" : "polling every " + every + " ms"}, view ${splashHash}`);
    timer = setTimeout(poll, first);
    // hooks mount once the page's own scripts (`with_script`, deferred) have run
    const ready = () => { makeRegion(); runHooks(); bottoms(); };
    if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", ready);
    else ready();
  })();
  </script>
  """)

// ---- tests ----

fn req(method: str, headers: {str: str}, body: str): http.server.Req =
  http.server.Req { method, target: "/", path: "/", query: "", headers, body }

fn get(headers: {str: str}): http.server.Req = req("GET", headers, "")

fn post(body: str): http.server.Req = req("POST", {"x-splash": "event"}, body)

test "a page wraps the view in the live element and runs the client" {
  let p = render(titled("Home & away"), "<p>hi</p>")
  assert p.contains("<main id=\"splash\"><p>hi</p></main>")
  assert p.contains("<title>Home &amp; away</title>")
  assert p.contains("const splashEvery = 500, splashHash = \"{fingerprint(titled("Home & away"), "<p>hi</p>")}\", splashPush = false, splashTopics = \"\", splashLog = \"quiet\";")
  assert p.contains("<style id=\"splash-css\">{BASE_CSS}</style>")
  assert p.contains("[splash-click]") && p.contains("[splash-submit]")
  assert p.contains("[splash-drag]") && p.contains("[splash-drop]") && p.contains("splash-dragover")
}

test "with_every sets the interval" {
  assert render(titled("t").with_every(2000), "").contains("const splashEvery = 2000,")
}

test "is_poll, is_nav, event and is_visit tell the requests apart" {
  assert is_poll(get({"x-splash": "poll"}))
  assert !is_poll(get({}))
  assert is_visit(get({}))
  assert !is_visit(get({"x-splash": "poll"}))
  assert !is_visit(post("splash-kind=click&splash-event=inc&value="))
  assert is_nav(get({"x-splash": "nav"})) && is_visit(get({"x-splash": "nav"}))
  assert !is_nav(get({}))
}

test "a click" {
  assert event(post("splash-kind=click&splash-event=inc&value=5")) == some(Click("inc", "5"))
  assert event(post("splash-kind=click&splash-event=reset&value=")) == some(Click("reset", ""))
}

test "a submit, with its fields decoded" {
  let e = event(post("name=Ann+Lee&note=a%26b&splash-kind=submit&splash-event=sign"))
  assert e == some(Submit("sign", {"name": "Ann Lee", "note": "a&b"}))
}

test "typing, changes, validation, blur, keys and script events" {
  assert event(post("splash-kind=input&splash-event=search&value=du")) ==
    some(Input("search", "du"))
  assert event(post("splash-kind=change&splash-event=mood&value=")) == some(Change("mood", ""))
  assert event(post("email=a%40b&splash-kind=validate&splash-event=join")) ==
    some(Validate("join", {"email": "a@b"}))
  assert event(post("splash-kind=blur&splash-event=email&value=x")) == some(Blur("email", "x"))
  assert event(post("splash-kind=key&splash-event=todo&value=milk&key=Enter")) ==
    some(Key("todo", "Enter", "milk"))
  assert event(post("splash-kind=js&splash-event=zoom&value=3")) == some(Js("zoom", "3"))
}

test "form is what event reads back, for every kind of event" {
  for e in [
    Click("a b", "x&y"),
    Submit("sign", {"name": "Ann", "value": "v"}),
    Input("q", "ü"),
    Change("c", ""),
    Validate("v", {"email": "a@b"}),
    Blur("b", "1"),
    Key("k", "Escape", "t"),
    Enter("term", "C&S", "3"),
    Leave("a/b", "", "0"),
    Drop("term", "CSC380", "4"),
    Js("j", "{{\"x\": 1}}"),
  ] {
    assert event(post(form(e))) == some(e)
  }
}

test "events from another site are rejected" {
  let body = "splash-kind=click&splash-event=like&value="
  let from = (origin: str) => req(
    "POST",
    {"x-splash": "event", "host": "localhost:8080", "origin": origin},
    body,
  )
  assert event(from("http://localhost:8080")) == some(Click("like", ""))
  assert event(from("https://localhost:8080")) == some(Click("like", ""))
  assert event(from("http://evil.example")) is none
  assert event(from("http://localhost:8080.evil.example")) is none
  assert event(from("null")) is none
  // and a cross-site form can't set the header at all
  assert event(
    req("POST", {"host": "localhost:8080", "origin": "http://localhost:8080"}, body),
  ) is none
}

test "no event: a GET, a plain POST, a POST without a name" {
  assert event(get({"x-splash": "event"})) is none
  assert event(req("POST", {}, "splash-kind=click&splash-event=inc")) is none
  assert event(post("splash-kind=click")) is none
}

test "answer: the page, or 204 for a refresh that would show the same view" {
  let v = "<b>x</b>"
  let p = titled("t")
  let r = answer(get({}), p, v)
  assert r.status == 200 && r.body.contains(v)
  let h = r.headers["x-splash-hash"]
  assert answer(get({"x-splash": "poll", "x-splash-hash": h}), p, v).status == 204
  assert answer(get({"x-splash": "poll", "x-splash-hash": h}), p, "<b>y</b>").status == 200
  assert answer(get({"x-splash": "poll", "x-splash-hash": ""}), p, v).status == 200
  // a move is never a 204, even to a page that looks the same
  assert answer(get({"x-splash": "nav", "x-splash-hash": h}), p, v).status == 200
}

test "splash's own requests get only the title and the view, plus the head when it changed" {
  let p = titled("Shop").with_css("b {{}}").with_link("/a.css")
  let visit = answer(get({}), p, "<b>x</b>")
  assert visit.body.contains("splashEvery") && visit.headers.get("x-splash-head") is none
  let h = visit.headers["x-splash-hash"]
  let ev = answer(
    req("POST", {"x-splash": "event", "x-splash-hash": h}, form(Click("go", ""))),
    p,
    "<b>y</b>",
  )
  assert ev.body == "<title>Shop</title><main id=\"splash\"><b>y</b></main>"
  assert ev.headers["x-splash-head"] == "same"
  let restyled = answer(
    get({"x-splash": "poll", "x-splash-hash": h}),
    p.with_css("i {{}}"),
    "<b>x</b>",
  )
  assert restyled.status == 200 && restyled.headers.get("x-splash-head") is none
  assert restyled.body ==
    "<title>Shop</title><link rel=\"stylesheet\" href=\"/a.css\" data-splash><style id=\"splash-css\">i {{}}</style><main id=\"splash\"><b>x</b></main>"
  assert visit.body.len() > 5 * ev.body.len() + 5000
}

test "a new title alone is a change (no 204)" {
  let h = answer(get({}), titled("one"), "v").headers["x-splash-hash"]
  let poll = get({"x-splash": "poll", "x-splash-hash": h})
  assert answer(poll, titled("one"), "v").status == 204
  let r = answer(poll, titled("two"), "v")
  assert r.status == 200 && r.body.starts_with("<title>two</title>")
}

test "with_css: your CSS in the head, live; \"\" for none" {
  let p = render(titled("t").with_css("h1 {{ color: red }}"), "<h1>x</h1>")
  assert p.contains("<style id=\"splash-css\">h1 {{ color: red }}</style>")
  assert !p.contains("system-ui")
  assert render(titled("t").with_css(""), "x").contains("<style id=\"splash-css\"></style>")
}

test "a CSS change alone is a change (no 204)" {
  let p = titled("t").with_css("a {{}}")
  let h = answer(get({}), p, "<b>x</b>").headers["x-splash-hash"]
  let poll = get({"x-splash": "poll", "x-splash-hash": h})
  assert answer(poll, p, "<b>x</b>").status == 204
  assert answer(poll, p.with_css("b {{}}"), "<b>x</b>").status == 200
}

test "a Page: title, css, links, scripts, interval" {
  let p = titled("Shop")
    .with_css("b {{}}")
    .with_link("/static/a.css?v=1")
    .with_link("https://x/b.css")
    .with_script("/static/hooks.js")
    .with_every(900)
  let h = render(p, "<p>v</p>")
  assert h.contains("<link rel=\"stylesheet\" href=\"/static/a.css?v=1\" data-splash><link rel=\"stylesheet\" href=\"https://x/b.css\" data-splash>")
  assert h.contains("<style id=\"splash-css\">b {{}}</style><script src=\"/static/hooks.js\" defer></script>")
  assert h.contains("const splashEvery = 900,")
  assert h.contains("<title>Shop</title>")
  // scripts aren't live: adding one isn't a change to the page
  assert fingerprint(p, "v") == fingerprint(p.with_script("/more.js"), "v")
}

test "a changed link is a change (no 204)" {
  let p = titled("t").with_link(asset("a.css", "one"))
  let h = answer(get({}), p, "v").headers["x-splash-hash"]
  let poll = get({"x-splash": "poll", "x-splash-hash": h})
  assert answer(poll, p, "v").status == 204
  assert answer(poll, titled("t").with_link(asset("a.css", "two")), "v").status == 200
}

test "redirect: the page moves for splash's requests, a 303 for others" {
  let r = redirect(post(form(Click("save", ""))), "/items/7")
  assert r.status == 200 && r.headers["x-splash-goto"] == "/items/7"
  let plain = redirect(get({}), "/items/7")
  assert plain.status == 303 && plain.headers["location"] == "/items/7"
}

test "flash rides along with any response" {
  let r = answer(post(form(Click("save", ""))), titled("t"), "v").flash("Saved ✓ & done")
  assert r.headers["x-splash-flash"] == "Saved%20%E2%9C%93%20%26%20done"
  assert r.status == 200 && r.headers.contains("x-splash-hash")
}

test "parts: events named by where they came from" {
  let e = Click("cart/add", "3")
  assert split(e) == some(("cart", Click("add", "3")))
  assert split(Click("add", "")) is none
  assert within(e, "cart") == some(Click("add", "3"))
  assert within(e, "search") is none
  assert within(Submit("list/7/edit", {"t": "x"}), "list") == some(Submit("7/edit", {"t": "x"}))
  assert event_name(Key("a/b", "Enter", "")) == "a/b"
  assert split(Enter("board/term", "CSC380", "3")) == some(("board", Enter("term", "CSC380", "3")))
  assert within(Drop("board/term", "CSC380", "4"), "board") == some(Drop("term", "CSC380", "4"))
  assert within(Leave("board/term", "CSC380", "3"), "search") is none
  assert part("cart", "<b>2</b>") == "<div splash-part=\"cart\"><b>2</b></div>"
}

fn bump(n: int, Click("add", v)): int = n + (int.parse(v) else 1)
fn bump(_: int, Click("boom", _)): int {
  let xs: [int] = []
  xs[1]
}
fn bump(n: int, _: Event): int = n

fn boom_view(_: int): str {
  let xs: [str] = []
  xs[3]
}

struct Two { a: int, b: int }

test "parts: route updates only its own state, and a panic keeps it" {
  let up = (s: Two, e: Event) => Two { a: route(e, "a", s.a, bump), b: route(e, "b", s.b, bump) }
  let s = [Click("a/add", "2"), Click("b/add", ""), Click("a/add", "5"), Click("add", "9")]
    .reduce(Two { a: 0, b: 0 }, up)
  assert (s.a, s.b) == (7, 1)
  assert part("a", 4, n => "n={n}") == "<div splash-part=\"a\">n=4</div>"
  // (panics caught in a task of their own: its memory goes with it)
  let t = panicky_parts()
  assert await t
}

async fn panicky_parts(): bool =
  route(Click("a/boom", ""), "a", 4, bump) == 4 && part("a", 4, boom_view).contains("splash-error")

test "form errors" {
  let errs = {"email": "That's not an email <address>"}
  assert error_for(errs, "email") ==
    "<p class=\"splash-error\" id=\"email-error\">That&#39;s not an email &lt;address&gt;</p>"
  assert error_for(errs, "name") == ""
  assert invalid(errs, "email") == " aria-invalid=\"true\" aria-describedby=\"email-error\""
  assert invalid(errs, "name") == ""
}

test "uploads: a form's files, decoded" {
  let a = Upload { name: "a.png", mime: "image/png", bytes: [137, 80, 78, 71, 0, 255] }
  let b = Upload { name: "notes, v2.txt", mime: "", bytes: [] }
  let fields = attach({"title": "pics"}, "photo", [a, b])
  assert fields["photo"] == "a.png, notes, v2.txt"
  // through a real request body and back
  let got = event(post(form(Submit("up", fields)))) else return fail("no event")
  match got {
    Submit("up", fs) => {
      assert uploads(fs, "photo") == [a, b]
      assert upload(fs, "photo") == some(a)
      assert upload(fs, "other") is none
      assert fs["title"] == "pics"
    }
    _ => fail("not a submit")
  }
  assert uploads({"splash-file:photo:0": "x.png\nimage/png\n***"}, "photo") == []
  assert uploads({"splash-file:photo:0": "no newline"}, "photo") == []
}

fn files(name: str): str? = match name {
  "site.css" => some("body {{}}")
  "js/app.js" => some("go()")
  _ => none
}

fn at(path: str, query: str): http.server.Req =
  http.server.Req { method: "GET", target: path, path, query, headers: {}, body: "" }

test "static files: served, typed, cached when versioned" {
  let r = static(at("/static/site.css", "v=12"), files) else return fail("not served")
  assert r.status == 200 && r.body == "body {{}}"
  assert r.headers["content-type"] == "text/css; charset=utf-8"
  assert r.headers["cache-control"].contains("immutable")
  let j = static(at("/static/js/app.js", ""), files) else return fail("not served")
  assert j.headers["content-type"] == "text/javascript; charset=utf-8"
  assert j.headers["cache-control"] == "no-cache"
}

test "static files: 404, 403, and other paths are not static" {
  assert static(at("/static/nope.css", ""), files)?.status == some(404)
  for bad in [
    "/static/../secret",
    "/static//etc/passwd",
    "/static/a/../../x",
    "/static/",
    "/static/a\\b",
  ] {
    assert static(at(bad, ""), files)?.status == some(403)
  }
  assert static(at("/", ""), files) is none
  assert static(at("/staticfile", ""), files) is none
}

test "asset URLs change with the content" {
  assert asset("a.css", "x").starts_with("/static/a.css?v=")
  assert asset("a.css", "x") == asset("a.css", "x")
  assert asset("a.css", "x") != asset("a.css", "y")
}

test "session ids come from the cookie, and must look like one" {
  let with = (c: str) => req("GET", {"cookie": c}, "")
  assert session_id(with("a=1; splash-sid=0b1e5d2c-77aa-4f0e-9d1c-3f6a2b8e9c10; b=2")) ==
    some("0b1e5d2c-77aa-4f0e-9d1c-3f6a2b8e9c10")
  assert session_id(with("splash-sid=short")) is none
  assert session_id(with("splash-sid=<script>alert(1)</script>")) is none
  assert session_id(with("other=1")) is none
  assert session_id(get({})) is none
}

/// A counter per session, for the session tests.
fn tally_update(n: int, Click("add", _)): int = n + 1
fn tally_update(_: int, Click("boom", _)): int {
  let xs: [int] = []
  xs[1]
}
fn tally_update(n: int, _: Event): int = n

fn tally_view(n: int): str = "n={n}"

async fn tally_sessions(s: Sessions, max: int): ()! =
  run_sessions(s, () => 0, tally_update, tally_view, max)

fn as_session(sid: str, body: str): http.server.Req {
  let headers = if body == "" {
    {"cookie": "splash-sid={sid}"}
  } else {
    {"cookie": "splash-sid={sid}", "x-splash": "event"}
  }
  req(if body == "" { "GET" } else { "POST" }, headers, body)
}

let ADD = "splash-kind=click&splash-event=add&value="

test "each session has its own state; a panic resets only that one" {
  let s = sessions()
  let t = tally_sessions(s, 10)
  let (a, b) = ("aaaaaaaa-1", "bbbbbbbb-2")
  assert ask(s, as_session(a, ADD)) == "n=1"
  assert ask(s, as_session(a, ADD)) == "n=2"
  assert ask(s, as_session(b, ADD)) == "n=1"
  assert ask(s, as_session(a, "")) == "n=2"
  assert ask(s, get({})) == "n=0"
  assert ask(s, as_session(b, "splash-kind=click&splash-event=boom&value=")) == "n=0"
  assert ask(s, as_session(a, "")) == "n=2"
  s.ch.close()
  await t?
}

test "past max sessions, the least recently used one stops" {
  let s = sessions()
  let t = tally_sessions(s, 2)
  assert ask(s, as_session("first-111", ADD)) == "n=1"
  assert ask(s, as_session("second-22", ADD)) == "n=1"
  assert ask(s, as_session("first-111", ADD)) == "n=2"
  assert ask(s, as_session("third-333", ADD)) == "n=1"
  assert ask(s, as_session("first-111", "")) == "n=2"
  assert ask(s, as_session("second-22", "")) == "n=0"
  s.ch.close()
  await t?
}

fn drag_update(s: str, Enter(n, v, t)): str = s + "enter {n} {v} {t}\n"
fn drag_update(s: str, Leave(n, v, t)): str = s + "leave {n} {v} {t}\n"
fn drag_update(s: str, Drop(n, v, t)): str = s + "drop {n} {v} {t}\n"
fn drag_update(s: str, _: Event): str = s

fn drag_view(s: str): str = s

async fn drag_sessions(s: Sessions): ()! = run_sessions(s, () => "", drag_update, drag_view, 4)

test "play and a browser send the same drag sequence" {
  let steps = [
    Enter("term", "CSC380", "3"),
    Leave("term", "CSC380", "3"),
    Enter("term", "CSC380", "4"),
    Drop("term", "CSC380", "4"),
  ]
  let want = "enter term CSC380 3\nleave term CSC380 3\nenter term CSC380 4\ndrop term CSC380 4\n"
  assert play(() => "", drag_update, drag_view, steps) == want
  let s = sessions()
  let t = drag_sessions(s)
  var b = browser(r => answer(r, titled("board"), ask(s, r)))
  let _ = b.open("/")
  for e in steps {
    let _ = b.send(e)
  }
  assert b.view == want
  s.ch.close()
  await t?
}

test "play: a session's functions without a server" {
  assert play(() => 0, tally_update, tally_view, []) == "n=0"
  assert play(() => 0, tally_update, tally_view, [
    Click("add", ""),
    Click("x", ""),
    Click("add", ""),
  ]) ==
    "n=2"
}

/// A little site for the browser tests: a counter per session, a page per path, a redirect and
/// a flash.
fn site(s: Sessions, req: http.server.Req): http.Resp {
  match event(req) {
    some(Click("leave", _)) => return redirect(req, "/bye").flash("See you")
    _ => {}
  }
  let r = answer(req, titled("at {req.path}"), "<p>{req.path}</p>{ask(s, req)}")
  if event(req) == some(Click("add", "")) { r.flash("Added") } else { r }
}

test "a pretend browser: visits, events, refreshes, moves, redirects, flashes" {
  let s = sessions()
  let t = tally_sessions(s, 10)
  var b = browser(r => site(s, r))
  assert b.open("/") == "<p>/</p>n=0"
  assert b.title == "at /" && b.status == 200
  assert b.send(Click("add", "")) == "<p>/</p>n=1"
  assert b.flash == "Added"
  assert b.refresh() == "<p>/</p>n=1" && b.status == 204 && b.flash == ""
  assert b.go("/pond") == "<p>/pond</p>n=1"
  assert b.title == "at /pond" && b.url == "/pond"
  // another visitor has a session of their own
  var other = browser(r => site(s, r)).with_session("someone-else")
  assert other.open("/") == "<p>/</p>n=0"
  assert b.send(Click("leave", "")) == "<p>/bye</p>n=1"
  assert b.url == "/bye" && b.flash == "See you"
  s.ch.close()
  await t?
}

test "push: a hub's stream, and pages that know to listen" {
  let h = hub()
  let r = stream(get({}), h)
  assert r is none
  let s = stream(
    http.server.Req {
      method: "GET",
      target: "/?splash=events",
      path: "/",
      query: "splash=events",
      headers: {},
      body: "",
    },
    h,
  )
  match s {
    some(http.server.Stream(200, headers, _)) =>
      assert headers["content-type"] == "text/event-stream"
    _ => fail("no stream")
  }
  assert render(titled("t").with_hub(h), "v").contains("splashPush = true,")
  assert render(titled("t"), "v").contains("splashPush = false,")
}

async fn hub_task(h: Hub): ()! = run_hub(h)

test "the hub tells joined pages, and drops the ones that left" {
  let h = hub()
  let t = hub_task(h)
  let (a, b): (Chan<str>, Chan<str>) = (chan(), chan())
  h.ch.send(Join(a, []))
  h.ch.send(Join(b, []))
  changed(h)
  assert a.recv_for(2000) == some("data: change\n\n")
  assert b.recv_for(2000) == some("data: change\n\n")
  b.close()
  changed(h)
  assert a.recv_for(2000) == some("data: change\n\n")
  // an event answered on a page with the hub tells it too
  let _ = answer(post("splash-kind=click&splash-event=x&value="), titled("t").with_hub(h), "v")
  assert a.recv_for(2000) == some("data: change\n\n")
  t.cancel()
  let _ = await any [t]
}

test "topics: pages hear changes about their topics, and pages about nothing hear all" {
  let h = hub()
  let t = hub_task(h)
  let (a, b, all): (Chan<str>, Chan<str>, Chan<str>) = (chan(), chan(), chan())
  h.ch.send(Join(a, ["board:1"]))
  h.ch.send(Join(b, ["board:2", "chat"]))
  h.ch.send(Join(all, []))
  changed(h, "board:1")
  assert a.recv_for(2000) == some("data: change\n\n")
  assert all.recv_for(2000) == some("data: change\n\n")
  assert b.recv_for(100) is none
  changed(h, "chat")
  assert b.recv_for(2000) == some("data: change\n\n")
  assert all.recv_for(2000) == some("data: change\n\n")
  assert a.recv_for(100) is none
  changed(h)
  for c in [a, b, all] { assert c.recv_for(2000) == some("data: change\n\n") }
  // an event on a page about board:2 tells board:2's pages, not board:1's
  let p = titled("t").with_hub(h).with_topic("board:2")
  let r = answer(post(form(Click("x", ""))), p, "v")
  assert r.headers["x-splash-topics"] == "board%3A2"
  assert b.recv_for(2000) == some("data: change\n\n")
  assert all.recv_for(2000) == some("data: change\n\n")
  assert a.recv_for(100) is none
  t.cancel()
  let _ = await any [t]
}

test "topics: a stream names them, and so does the page" {
  assert topics_of("splash=events&topics=board%253A42%2Cchat") == ["board:42", "chat"]
  assert topics_of("splash=events") == []
  assert topics_value(["board:42", "a,b"]) == "board%3A42,a%2Cb"
  assert topics_of("topics=" + encoding.percent_encode(topics_value(["board:42", "a,b"]))) ==
    ["board:42", "a,b"]
  let page = render(titled("t").with_hub(hub()).with_topics(["x y"]), "v")
  assert page.contains("splashTopics = \"x%20y\",")
}

/// What the page does with a diff: `old` with the replacements applied (ASCII only, so UTF-16
/// units are chars), or "?" if its check fails.
fn apply_diff(old: str, d: str): str {
  let nl = d.find("\n") else return "?"
  let parts = d[0..nl].split(";")
  let text = d[nl + 1..d.len()]
  var out = ""
  var pos = 0
  var at_text = 0
  for h in parts[1..parts.len()] {
    let f = h.split(",").map(x => int.parse(x) else 0)
    out += old[pos..f[0]] + text[at_text..at_text + f[2]]
    pos = f[0] + f[1]
    at_text += f[2]
  }
  out += old[pos..old.len()]
  if "{check(out.chars())}" == parts[0] { out } else { "?" }
}

test "diffs: only the changed tags, in the page's UTF-16 units, with a check" {
  let old = "<ul><li>1</li><li>2</li><li>3</li></ul>"
  let new = "<ul><li>1</li><li>two</li><li>3</li></ul>"
  let d = diff(old, new)
  assert d == "{check(new.chars())};18,6,8\ntwo</li>"
  for (x, y) in [
    (old, new),
    (new, old),
    ("abc", "abc"),
    ("", "<p>xyz</p>"),
    ("<p>a</p><p>b</p>", ""),
    (
      "<b>1</b>" + "<i>x</i>".repeat(50) + "<b>2</b>",
      "<b>one</b>" + "<i>x</i>".repeat(50) + "<b>two</b>",
    ),
    ("<a><b><c>", "<c><b><a>"),
    ("<x>".repeat(500), "<y>".repeat(500)),
  ] {
    assert apply_diff(x, diff(x, y)) == y
  }
  // two changes far apart are sent apart
  let far = diff(
    "<b>1</b>" + "<i>x</i>".repeat(50) + "<b>2</b>",
    "<b>one</b>" + "<i>x</i>".repeat(50) + "<b>two</b>",
  )
  assert far.split(";").len() == 3 && far.byte_len() < 60
  // a char past U+FFFF is two units in the page
  assert diff("<p>😀</p><b>x</b>", "<p>😀</p><b>y</b>").contains(";12,5,5\n")
  // FNV-1a over UTF-16 units: the page computes the same
  assert check("".chars()) == 0x811c9dc5
  assert check("a".chars()) == 0xe40c292c
}

test "diffs: a page holding its view's text gets one, once the hub has seen that view" {
  let h = hub()
  let t = hub_task(h)
  let p = titled("t").with_hub(h)
  let rows = (n: int) => (0..40).map(
    i => "<li>row {i}{if i == 20 { " ({n})" } else { "" }}</li>",
  ).join("")
  let first = answer(get({"x-splash": "poll", "x-splash-hash": ""}), p, rows(1))
  assert first.status == 200 && first.headers.get("x-splash-diff") is none
  let h1 = first.headers["x-splash-hash"]
  let ask = (headers: {str: str}) => answer(get(headers), p, rows(2))
  // without x-splash-text the page can't apply one
  assert ask({"x-splash": "poll", "x-splash-hash": h1}).headers.get("x-splash-diff") is none
  let r = ask({"x-splash": "poll", "x-splash-hash": h1, "x-splash-text": "1"})
  assert r.headers.get("x-splash-diff") == some("1") && r.headers["x-splash-title"] == "t"
  assert apply_diff(rows(1), r.body) == rows(2)
  assert r.body.len() < 40
  // a view the hub never saw: the whole view
  let other = ask({"x-splash": "poll", "x-splash-hash": "1-2", "x-splash-text": "1"})
  assert other.headers.get("x-splash-diff") is none && other.body.contains("<main id=\"splash\">")
  t.cancel()
  let _ = await any [t]
}

async fn slow_sessions(s: Sessions, gate: Chan<int>): ()! = run_sessions(
  s,
  () => 0,
  (n, e) => {
    if e == Click("wait", "") { let _ = gate.recv() }
    n + 1
  },
  n => "n={n}",
  10,
)

test "a session with too many requests waiting answers BUSY, and answer makes that a 429" {
  let gate: Chan<int> = chan()
  let s = sessions().with_queue(1)
  let t = slow_sessions(s, gate)
  // a request held at the gate fills the queue, so the next one is turned away
  let one: Chan<str> = chan()
  s.ch.send(Ask(Route { sid: "flood-123", event: some(Click("wait", "")), reply: one }))
  assert ask(s, as_session("flood-123", ADD)) == BUSY
  assert answer(get({}), titled("t"), BUSY).status == 429
  // another session isn't held up
  assert ask(s, as_session("calm-4567", ADD)) == "n=1"
  gate.send(1)
  assert one.recv_for(2000) == some("n=1")
  assert ask(s, as_session("flood-123", ADD)) == "n=2"
  s.ch.close()
  await t?
}

test "uploads: oversize names the files over a limit, without decoding them" {
  let big = Upload { name: "big.bin", mime: "", bytes: (0..100).map(i => i) }
  let small = Upload { name: "small.txt", mime: "text/plain", bytes: [104, 105] }
  let fs = attach({}, "f", [big, small])
  assert oversize(fs, "f", 50) == ["big.bin"]
  assert oversize(fs, "f", 100) == []
  assert oversize(fs, "f", 1) == ["big.bin", "small.txt"] ||
    oversize(fs, "f", 1) == ["small.txt", "big.bin"]
  assert encoded_size(encoding.base64([1])) == 1 && encoded_size(encoding.base64([1, 2])) == 2
  assert encoded_size(encoding.base64([1, 2, 3])) == 3
}

test "the end of a list in view: Bottom, through a form and back" {
  assert event(post(form(Bottom("feed/more", "page-3")))) == some(Bottom("feed/more", "page-3"))
  assert within(Bottom("feed/more", ""), "feed") == some(Bottom("more", ""))
}

/// A page with a bit of everything, for the browser query tests.
fn shop_view(n: int, q: str, typed: str): str = [
  "<h1>Shop</h1>",
  "<nav splash-nav><a href=\"/about\">About</a> <a href=\"/out\" splash-nav=\"off\">Out</a></nav>",
  "<ul class=\"items\" splash-viewport-bottom=\"more\" splash-value=\"p2\">",
  "<li splash-part=\"item-1\"><span class=\"name\">Tea</span> <button splash-click=\"like\" splash-value=\"1\">❤ {n}</button></li>",
  "<li splash-part=\"item-2\"><span class=\"name\">Cake</span> <button splash-click=\"like\" splash-value=\"2\" splash-confirm=\"Sure?\">❤</button></li>",
  "</ul>",
  "<input name=\"q\" splash-input=\"search\" value=\"{escape(q)}\">",
  "<input type=\"checkbox\" splash-change=\"vegan\" value=\"yes\">",
  "<form splash-submit=\"order\" splash-validate=\"check\">",
  "<input name=\"who\" value=\"Ann\"><input type=\"hidden\" name=\"id\" value=\"7\">",
  "<input type=\"checkbox\" name=\"gift\" checked><input type=\"checkbox\" name=\"wrap\">",
  "<select name=\"size\"><option value=\"s\">S</option><option value=\"m\" selected>M</option></select>",
  "<textarea name=\"note\">hi</textarea>",
  "<input name=\"email\" splash-keydown=\"enter\" splash-keys=\"Enter\">",
  "<button>Order</button>",
  "</form>",
  "<div splash-window-keydown=\"close\" splash-keys=\"Escape\" splash-value=\"menu\"></div>",
  "<p class=\"typed\">{escape(typed)}</p>",
].join("\n")

fn shop_handler(req: http.server.Req): http.Resp {
  let typed = match event(req) {
    some(e) => "{e}"
    none => ""
  }
  let n = if typed.contains("like") { 1 } else { 0 }
  answer(
    req,
    titled("shop"),
    if req.path == "/about" { "<h1>About</h1>" } else { shop_view(n, "tea", typed) },
  )
}

test "a browser finds elements by selector and text" {
  var b = browser(shop_handler)
  let _ = b.open("/")
  assert b.find("li").len() == 2
  assert b.find("ul.items li span.name").len() == 2
  assert b.find("li", "Cake").len() == 1
  assert b.find("button[splash-value=2]").len() == 1
  assert b.find("button[splash-value='2']").len() == 1
  assert b.find("form input[name=who]").len() == 1
  assert b.find("nav button").len() == 0
  assert b.has("h1") && !b.has("h2")
  assert b.text("li span.name") == "Tea"
  assert b.text("h3") == ""
}

test "a browser clicks, types, submits, presses and scrolls as a page would" {
  var b = browser(shop_handler)
  let _ = b.open("/")
  assert (b.click("button", "❤")?).contains("❤ 1")
  assert b.text(".typed") == "Click(\"item-1/like\", \"1\")"
  // the li itself has no splash-click (its button does)
  assert b.click("li", "Cake") is err(_)
  let _ = b.click("li[splash-part=item-2] button")?
  assert b.text(".typed") == "Click(\"item-2/like\", \"2\")"
  let _ = b.click("input[type=checkbox][splash-change]")?
  assert b.text(".typed") == "Change(\"vegan\", \"yes\")"
  let _ = b.fill("input[name=q]", "cake")?
  assert b.text(".typed") == "Input(\"search\", \"cake\")"
  let _ = b.fill("input[name=who]", "Bo")?
  assert b.text(".typed").starts_with("Validate(\"check\", ")
  assert b.text(".typed").contains("\"who\": \"Bo\"")
  let _ = b.submit("form", {"note": "thanks"})?
  let sent = b.text(".typed")
  assert sent.starts_with("Submit(\"order\", ")
  for want in [
    "\"who\": \"Ann\"",
    "\"id\": \"7\"",
    "\"gift\": \"on\"",
    "\"size\": \"m\"",
    "\"note\": \"thanks\"",
  ] {
    assert sent.contains(want)
  }
  assert !sent.contains("wrap")
  let _ = b.press("input[name=email]", "Enter")?
  assert b.text(".typed") == "Key(\"enter\", \"Enter\", \"\")"
  assert b.press("input[name=email]", "a") is err(_)
  let _ = b.press("Escape")
  assert b.text(".typed") == "Key(\"close\", \"Escape\", \"menu\")"
  let _ = b.scroll_to_end("ul li")?
  assert b.text(".typed") == "Bottom(\"more\", \"p2\")"
  assert b.click("h1") is err(_)
  assert b.click("h2") is err(_)
  assert b.click("a", "About")? == "<h1>About</h1>" && b.url == "/about"
}

test "log levels: by name, and handed to the page's script" {
  assert log_level("debug") == Debug
  assert log_level(" Info ") == Info
  assert log_level("") == Quiet
  assert log_level("loud") == Quiet
  assert render(titled("t").with_log(Debug), "v").contains("splashLog = \"debug\";")
  assert render(titled("t"), "v").contains("splashLog = \"quiet\";")
  assert hub().with_log(Info).log == Info
  assert sessions().with_log(Debug).log == Debug
}

test "escape" {
  assert escape("<a href=\"x\">Tom & Jerry's</a>") ==
    "&lt;a href=&quot;x&quot;&gt;Tom &amp; Jerry&#39;s&lt;/a&gt;"
  assert escape("plain") == "plain"
}
