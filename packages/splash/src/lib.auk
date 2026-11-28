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
/// a long list as it scrolls. The server can push events to hooks (`push_event`), answer them
/// (`hook_reply`) and change the URL without a move (`patch`). Sessions (a task per browser or
/// per tab) sit behind a server-set `HttpOnly` cookie, signed with `with_secret`, which can say
/// who is logged in (`login`); they run slow work as jobs and can keep state in a `Store`.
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
  .splash-flash-success { background: #1f7a3a; }
  .splash-flash-warning { background: #9a6700; }
  .splash-flash-error { background: #b42318; }
  .splash-dropping { outline: 2px dashed #3b82f6; outline-offset: 4px; }
  .fade-in { animation: splash-fade .2s ease-out; }
  .fade-out { animation: splash-fade .2s ease-in reverse forwards; }
  .slide-in { animation: splash-slide .2s ease-out; }
  .slide-out { animation: splash-slide .2s ease-in reverse forwards; }
  @keyframes splash-fade { from { opacity: 0; } to { opacity: 1; } }
  @keyframes splash-slide { from { opacity: 0; transform: translateY(-.5rem); } to { opacity: 1; transform: none; } }
  @media (prefers-reduced-motion: reduce) { .fade-in, .fade-out, .slide-in, .slide-out { animation-duration: 1ms; } }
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
/// - `Top(name, value)`: the start of an element with `splash-viewport-top="name"` came into view
///   (within 300 px): time to send the rows before (a chat's history). Once per arrival, like
///   `Bottom`.
/// - `Focus(name, value)`: a field with `splash-focus="name"` got focus (with its value), or the
///   window did, for `splash-window-focus="name"` (with its `splash-value`).
/// - `KeyUp(name, key, value)`: a key came up in an element with `splash-keyup="name"` (and
///   `splash-keys`, as for `Key`).
/// - `Js(name, value)`: your own script sent it, with `splash.send(el, name, value)`.
/// - `Mount(url, user)`: made by the server, never sent by a page. A session hears it first, when
///   it starts: the URL it started on, and who is logged in (`login`; "" for nobody).
/// - `Done(name, value)` and `Failed(name, error)`: made by the server. A `job` named `name` that
///   an `update` started finished with `value`, or failed.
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
  Top(name: str, value: str),
  Focus(name: str, value: str),
  KeyUp(name: str, key: str, value: str),
  Mount(url: str, user: str),
  Done(name: str, value: str),
  Failed(name: str, error: str),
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
    some("top") => Top(name, value)
    some("focus") => Focus(name, value)
    some("keyup") => KeyUp(name, fields.get("key") else "", value)
    // made by the server only: a page can't claim them
    some("mount") => return none
    some("done") => return none
    some("failed") => return none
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
  Top(n, _) => n
  Focus(n, _) => n
  KeyUp(n, _, _) => n
  Mount(u, _) => u
  Done(n, _) => n
  Failed(n, _) => n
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
  Top(_, v) => Top(n, v)
  Focus(_, v) => Focus(n, v)
  KeyUp(_, k, v) => KeyUp(n, k, v)
  Mount(_, u) => Mount(n, u)
  Done(_, v) => Done(n, v)
  Failed(_, x) => Failed(n, x)
}

// ---- parts: components with their own state, update and view ----

/// `html` as part `id` of the page: events from inside it are named `"id/name"`. (Any element
/// can be a part: give it `splash-part="id"` yourself, say on an `<li>`.) Ids can't hold `/`.
pub fn part(id: str, inner: str): str =
  "<div splash-part=\"" + escape(id) + "\">" + inner + "</div>"

/// Part `id` showing state `s` with `view`. If `view` panics, the part shows the error and the
/// rest of the page is unharmed.
pub fn part<S>(id: str, s: S, view: (S) => str): str =
  part(id, catch view(s) else e => splash.runner.problem(e))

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
  secret: str,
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
  secret: "",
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

/// The same page, signing its session cookies with `key` (keep it secret, and the same across
/// restarts: read it from the environment). Without a key the cookie holds the bare session id;
/// with one it is signed, so it can't be forged, and it can say who is logged in (`login`). Give
/// `Sessions` the same key (`sessions().with_secret(key)`).
pub fn with_secret(p: Page, key: str): Page = Page { secret: key, ..p }

/// The answer to any request for a live page `p` showing `view`. A visit gets the whole page.
/// splash's own requests (refreshes, events, moves) get only what the page needs to patch
/// itself: the title and the view, plus the stylesheets if they changed. A refresh whose page
/// already shows all that gets a bare 204 (an idle tab costs a few bytes per poll).
pub fn answer(req: http.server.Req, p: Page, view: str): http.Resp =
  with_session_cookie(req, p.secret, answer_view(req, p, view))

fn answer_view(req: http.server.Req, p: Page, view: str): http.Resp {
  let ev = event(req)
  if view == BUSY {
    splash.logs.say(p.log, Info, "{seq(req)} {req.method} {req.path} {what(ev, "")} -> 429 busy")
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
    if splash.logs.says(p.log, Debug) {
      splash.logs.say(
        p.log,
        Debug,
        "{seq(req)} {req.method} {req.path} {what(ev, kind)} -> 204 unchanged ({h})",
      )
    }
    return http.Resp { status: 204, headers: {"x-splash-hash": h}, body: "" }
  }
  if splash.logs.says(p.log, Info) {
    let changed = if had == "" {
      ""
    } else if had == h {
      ", same as the page has"
    } else {
      ", page had {had}"
    }
    splash.logs.say(
      p.log,
      Info,
      "{seq(req)} {req.method} {req.path} {what(ev, kind)} -> 200 view {h}{changed}",
    )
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
        splash.logs.say(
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
      headers["x-splash-topics"] = splash.hubs.topics_value(p.topics)
      if kind != "" { splash.hubs.keep(hub, view_of(h), view) }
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
  let old = splash.hubs.recall(hub, base)?
  let d = splash.diff.diff(old, view)
  if d.byte_len() * 2 > view.byte_len() { none } else { some(d) }
}

/// The view half of a fingerprint.
fn view_of(h: str): str = match h.find("-") {
  some(i) => h[i + 1..h.len()]
  none => ""
}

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
  out += boot(p.every, h, p.hub is some(_), splash.hubs.topics_value(p.topics), p.log)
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
pub fn flash(r: http.Resp, msg: str): http.Resp =
  with_header(r, "x-splash-flash", encoding.percent_encode(msg))

/// The same response, showing `msg` as a flash of kind `kind` ("info", "success", "warning",
/// "error", or your own): the toast also has the class `splash-flash-<kind>`, and `BASE_CSS`
/// colors the four. An "error" is announced at once (`role="alert"`).
pub fn flash(r: http.Resp, kind: str, msg: str): http.Resp =
  with_header(flash(r, msg), "x-splash-flash-kind", encoding.percent_encode(kind))

/// The same response, also sending `payload` to the page's hooks as event `name`: each hook
/// that called `this.handleEvent(name, fn)` gets `fn(payload)`, and the page fires a DOM event
/// `splash:<name>` on `window` with the payload as its `detail`. Send JSON in `payload` for
/// anything structured (new points for a chart). Pushes go in order; call it more than once.
pub fn push_event(r: http.Resp, name: str, payload: str): http.Resp {
  let item = encoding.percent_encode(name) + "=" + encoding.percent_encode(payload)
  let all = match r.headers.get("x-splash-push") {
    some(had) => had + "&" + item
    none => item
  }
  with_header(r, "x-splash-push", all)
}

/// The same response, answering the hook that sent this event: in the page,
/// `await this.send(name, value)` gives `value` (it gives `null` when the answer has none).
pub fn hook_reply(r: http.Resp, value: str): http.Resp =
  with_header(r, "x-splash-reply", encoding.percent_encode(value))

/// The same response, also changing the page's URL to `to` (a path on this site, usually the
/// same path with a new query: `?sort=new&page=3`) without moving: the view in this response is
/// what the page shows, and a history entry is pushed, so the URL can be shared and Back
/// returns. The page's later requests go to `to`. A plain request (no script) gets a 303.
pub fn patch(req: http.server.Req, r: http.Resp, to: str): http.Resp = if req.headers.get(
  HEADER,
) is some(_) {
  with_header(r, "x-splash-patch", to)
} else {
  http.Resp { status: 303, headers: {"location": to}, body: "" }
}

/// `patch`, replacing the current history entry instead of pushing one (for a search box
/// whose every keystroke shouldn't be a Back step).
pub fn patch_replace(req: http.server.Req, r: http.Resp, to: str): http.Resp = if req.headers.get(
  HEADER,
) is some(_) {
  with_header(with_header(r, "x-splash-patch", to), "x-splash-replace", "1")
} else {
  http.Resp { status: 303, headers: {"location": to}, body: "" }
}

fn with_header(r: http.Resp, k: str, v: str): http.Resp {
  var headers = r.headers
  headers[k] = v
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

/// The field a page adds to a `Validate`'s fields: the names of the fields the user has been
/// at so far (typed in, or left), joined with ",".
pub let USED = "splash-used"

/// Has the user been at `field` yet (typed in it, or left it)? Always true for a `Submit` (and
/// for fields without the page's note): once the form is sent, every error counts.
pub fn used(fields: {str: str}, field: str): bool = match fields.get(USED) {
  some(u) => u.split(",").contains(field)
  none => true
}

/// The errors worth showing yet: those of the fields the user has been at (`used`). Validate
/// everything, and show `shown(errs, fields)`, so a half-filled form doesn't shout about the
/// fields further down.
pub fn shown(errors: {str: str}, fields: {str: str}): {str: str} {
  var out: {str: str} = {}
  for k, v in errors {
    if used(fields, k) { out[k] = v }
  }
  out
}

// ---- rows of a growing list ----

/// A row that takes the row keyed `key` off a `splash-update` list (append or prepend): send it
/// among the rows, and the page removes its row with that key (`<li splash-key="7"
/// splash-delete></li>`). `tag` is the rows' tag.
pub fn removed(tag: str, key: str): str =
  "<{tag} splash-key=\"{escape(key)}\" splash-delete></{tag}>"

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

let REF = "splash-ref:"

/// What the upload URL answered for each file of `field` (with `splash-upload-url`, the page
/// sends the files there first, and the form carries these instead of the bytes): your own
/// references, an id or a URL.
pub fn refs(fields: {str: str}, field: str): [str] {
  let prefix = "{REF}{field}:"
  var out: [(int, str)] = []
  for k, v in fields {
    if k.starts_with(prefix) { out.push((int.parse(k[prefix.len()..k.len()]) else 0, v)) }
  }
  out.sort().map((_, v) => v)
}

/// A piece of a file the page sends to a `splash-upload-url`, before the form: the upload's id
/// (one per file), the file's name, type and size, where this piece starts, and its bytes. A
/// file goes in one piece, or in pieces of `splash-chunk` bytes ("5MB") for files larger than a
/// request may be. Append each piece; when `last(c)`, answer with your reference to the whole
/// file (an id, a URL), which the form's `Submit` carries (`refs`). Answer the other pieces
/// with anything (a 204).
pub struct Chunk { id: str, name: str, mime: str, offset: int, total: int, bytes: [int] }

/// The upload piece `req` carries, if it is one (same site only, like events).
pub fn chunk(req: http.server.Req): Chunk? {
  if req.headers.get(HEADER) != some("upload") || !same_origin(req) { return none }
  let id = req.headers.get("x-splash-upload-id")?
  if !splash.cookie.valid_id(id) { return none }
  let h = (k: str) => encoding.percent_decode(req.headers.get(k) else "") else ""
  some(Chunk {
    id,
    name: h("x-splash-upload-name"),
    mime: h("x-splash-upload-mime"),
    offset: int.parse(req.headers.get("x-splash-upload-offset") else "0") else 0,
    total: int.parse(req.headers.get("x-splash-upload-total") else "0") else 0,
    bytes: http.server.body_bytes(req),
  })
}

/// Is `c` a file's last piece?
pub fn last(c: Chunk): bool = c.offset + c.bytes.len() >= c.total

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

/// Which browser and which of its requests ("b20fe175#13", as in that browser's console), for logs.
fn seq(req: http.server.Req): str = splash.logs.short_id(
  (splash.cookie.cookie_raw(req) else req.headers.get(NONCE) else "").split("|").first() else "",
) +
  "#" +
  (req.headers.get("x-splash-seq") else "-")

// ---- push: a hub that tells open pages to fetch now ----

/// The way to a site's hub: make one with `hub()`, run it with `run_hub` (as a `sup` child), answer
/// pages' streams with `stream`, and attach it to pages with `with_hub`.
pub struct Hub { ch: Chan<splash.hubs.Tell>, log: Log, relay: bool, out: Chan<str> }

/// How long someone stays present after their last `track` (ms), by default.
pub let PRESENCE_TTL = 30000

/// How many recent views a hub remembers, to send pages diffs against them.
pub let KEEP_VIEWS = 64

pub fn hub(): Hub = Hub { ch: chan(), log: Quiet, relay: false, out: chan() }

/// The same hub, one of several on different machines: it hands what happens here (changes,
/// presence) to `run_relay`, which sends it to the other hubs, and takes theirs from `relay_in`.
/// Pages on every machine then hear every change, and `present` lists everyone.
pub fn with_relay(h: Hub): Hub = Hub { relay: true, ..h }

/// The same hub, logging at `level` (pages joining and leaving, pushes, reloads).
pub fn with_log(h: Hub, level: Log): Hub = Hub { log: level, ..h }

/// Something changed that no event caused (a timer, a background job): tell open pages to fetch.
pub fn changed(h: Hub) = h.ch.send(splash.hubs.Changed(none))

/// Something about `topic` changed: tell the pages about it (`with_topics`) to fetch, and the
/// pages about nothing in particular. Other pages stay idle.
pub fn changed(h: Hub, topic: str) = h.ch.send(splash.hubs.Changed(some(topic)))

/// `key` (a user, a session) is present on `topic`, with `meta` (a name, a color, where their
/// cursor is; JSON for anything structured), for the next `PRESENCE_TTL` ms: track them on each
/// of their requests (a page with a hub asks at least every 5 s) and they stay. Joining,
/// changing `meta`, leaving (`untrack`) and timing out each tell the topic's pages.
pub fn track(h: Hub, topic: str, key: str, meta: str) =
  h.ch.send(splash.hubs.Track(topic, key, meta, PRESENCE_TTL / 250))

/// `track`, staying present for `ttl` ms.
pub fn track(h: Hub, topic: str, key: str, meta: str, ttl: int) =
  h.ch.send(splash.hubs.Track(topic, key, meta, max(ttl / 250, 1)))

/// `key` has left `topic`.
pub fn untrack(h: Hub, topic: str, key: str) = h.ch.send(splash.hubs.Untrack(topic, key))

/// Who is present on `topic`, with their meta, by key ([] if the hub doesn't answer).
pub fn present(h: Hub, topic: str): [(str, str)] {
  let reply: Chan<[(str, str)]> = chan()
  h.ch.send(splash.hubs.Present(topic, reply))
  reply.recv_for(200) else []
}

/// Runs the hub forever (run it as a `sup` child). It tells every open page to fetch when told
/// (`changed`, or an answered event) and after each `auk run --live` reload, and keeps idle
/// streams alive (a comment every 15 s), dropping those whose page has gone.
pub fn run_hub(h: Hub): ()! = splash.hubs.run(h)

/// The answer to a page's push stream (`?splash=events`), or none for any other request.
pub fn stream(req: http.server.Req, h: Hub): http.server.Reply? {
  if !req.query.split("&").contains("splash=events") { return none }
  let out: Chan<str> = chan()
  h.ch.send(splash.hubs.Join(out, splash.hubs.topics_of(req.query)))
  some(
    http.server.Stream(
      200,
      {"content-type": "text/event-stream", "cache-control": "no-cache"},
      out,
    ),
  )
}

// ---- relay: hubs on several machines ----

/// The header carrying a relay message's signature.
pub let RELAY = "x-splash-relay"

/// Sends what this hub hands it (`with_relay`) to the other hubs, at `peers` (their sites' URLs:
/// `"http://10.0.0.2:8080/"`), signed with `key` (the same on every machine, kept secret). Run it
/// as a `sup` child next to `run_hub`. Every machine lists all the others. Messages go in batches
/// as they come; a peer that can't be reached misses them (pages there still poll), and the
/// relay goes on.
///
/// `node` names this machine (`"web-1"`), and `epoch` must grow each time it starts (its start
/// time in ms: `time.now()` in `main`). Each batch carries both and a number counting up from 1,
/// all under the signature, and a hub takes only batches newer than the last one it took from
/// that node: a captured batch can't be sent again, even after a restart.
pub fn run_relay(h: Hub, peers: [str], key: str, node: str, epoch: int): ()! uses net {
  if !h.relay { fail("run_relay needs a hub made with .with_relay()") }
  if node == "" || node.contains("\n") || node.contains("\r") {
    fail("bad relay node name: {node}")
  }
  var seq = 0
  loop {
    let first = h.out.recv() else return
    var lines = [first]
    while lines.len() < 500 {
      let more = h.out.recv_for(20) else break
      lines.push(more)
    }
    let body = lines.join("\n")
    seq += 1
    let stamp = splash.hubs.Stamp { node, epoch, seq }
    let sig = splash.cookie.mac(key, splash.hubs.signed(stamp, body))
    let sent = await peers.map(p => splash.hubs.relay_to(p, body, sig, stamp))
    for i, r in sent {
      match r {
        ok(status) => if status != 204 {
          splash.logs.say(h.log, Info, "relay: {peers[i]} answered {status}")
        }
        err(e) => splash.logs.say(h.log, Info, "relay: couldn't reach {peers[i]} ({e})")
      }
    }
    splash.logs.say(h.log, Debug, "relay: sent {lines.len()} message(s) to {peers.len()} peer(s)")
  }
}

/// The answer to another hub's relay request (`?splash=relay`), or none for any other request:
/// checks its signature with `key` and hands its messages to `h`. Answer it before routing
/// pages: `match splash.relay_in(req, hub, KEY) { some(r) => return http.server.Whole(r) … }`.
pub fn relay_in(req: http.server.Req, h: Hub, key: str): http.Resp? {
  if !req.query.split("&").contains("splash=relay") { return none }
  let sig = req.headers.get(RELAY) else ""
  let stamp = splash.hubs.stamp_of(req.headers)
  let good = match stamp {
    some(st) => req.method == "POST" &&
      key != "" &&
      splash.cookie.same_text(sig, splash.cookie.mac(key, splash.hubs.signed(st, req.body)))
    none => false
  }
  if !good {
    splash.logs.say(h.log, Info, "relay: refused a request with a bad signature")
    return some(http.server.text(403, "forbidden"))
  }
  let st = stamp else return some(http.server.text(403, "forbidden"))
  let reply: Chan<bool> = chan()
  h.ch.send(splash.hubs.Admit(st, reply))
  if reply.recv_for(1000) != some(true) {
    splash.logs.say(
      h.log,
      Info,
      "relay: refused batch {st.seq} of {st.node} (epoch {st.epoch}): not newer than the last",
    )
    return some(http.server.text(409, "already seen"))
  }
  for line in req.body.split("\n") {
    if line != "" { h.ch.send(splash.hubs.Peer(line)) }
  }
  some(http.Resp { status: 204, headers: {}, body: "" })
}

// ---- sessions: a task per browser ----

/// The cookie naming a browser's session. The server sets it (`HttpOnly`, so no script on the
/// page can read it, `SameSite=Lax`, and `Secure` over https): on a page's first request the
/// page sends a random nonce (`crypto.randomUUID()`, secure randomness from the browser, so
/// splash needs no `rand` effect), and the answer sets the cookie. With a secret
/// (`with_secret`) the id is derived from the nonce with HMAC-SHA256, and the cookie is signed.
pub let SESSION_COOKIE = "splash-sid"

/// The header a page sends its nonce in, until it has a session cookie.
pub let NONCE = "x-splash-nonce"

/// The header a page sends its tab's id in (for `per_tab` sessions).
pub let TAB = "x-splash-tab"

/// How long `ask` waits for a session's answer (ms).
pub let ASK_WAIT = 5000

/// How many requests one session may have waiting, by default. Past that, `ask` answers `BUSY`
/// at once and drops the request, so a page that floods the server can't grow its queue.
pub let MAX_QUEUE = 16

/// What `ask` answers when the session's queue is full. `answer` turns it into a `429` with
/// `Retry-After: 1`, which the page ignores (its next refresh catches up).
pub let BUSY = "<!-- splash: busy -->"

/// The way to a site's sessions: make one with `sessions()`, run them with `run_sessions` (as a
/// `sup` child) and ask them with `ask` (in the web handler).
pub struct Sessions {
  ch: Chan<splash.runner.Msg>,
  log: Log,
  queue: int,
  secret: str,
  tabs: bool,
  hub: Hub?,
  shared: bool,
}

pub fn sessions(): Sessions = Sessions {
  ch: chan(),
  log: Quiet,
  queue: MAX_QUEUE,
  secret: "",
  tabs: false,
  hub: none,
  shared: false,
}

/// The same sessions, logging at `level` (sessions started and stopped, each event per session).
pub fn with_log(s: Sessions, level: Log): Sessions = Sessions { log: level, ..s }

/// The same sessions, letting each one have at most `n` requests waiting (`MAX_QUEUE` by default).
pub fn with_queue(s: Sessions, n: int): Sessions = Sessions { queue: max(n, 1), ..s }

/// The same sessions, reading signed cookies with `key`: the same key as the page's
/// (`Page.with_secret`). Sessions then hear who is logged in (`Mount(url, user)`).
pub fn with_secret(s: Sessions, key: str): Sessions = Sessions { secret: key, ..s }

/// The same sessions, one per tab instead of one per browser, as LiveView has it: two tabs on
/// the same page have states of their own. A tab keeps its id across reloads (the page keeps
/// it in `sessionStorage`). A first visit can't send it, so it shows a fresh state for a moment
/// and the page asks for its tab's view at once.
pub fn per_tab(s: Sessions): Sessions = Sessions { tabs: true, ..s }

/// The same sessions, kept in a store that several machines share (`run_sessions_with`'s
/// `store`, such as `splash_pg.store`): before each request a session loads its state from the
/// store, so a browser can be answered by any machine, without sticky routing. Events on two
/// machines for the same session at the same moment: the last to save wins. If the store can't
/// be read, the session answers with a notice and changes nothing, rather than start over.
pub fn shared(s: Sessions): Sessions = Sessions { shared: true, ..s }

/// The same sessions, telling `hub` when a job finishes, so the page shows its result at once
/// (without a hub, the next refresh shows it).
pub fn with_hub(s: Sessions, hub: Hub): Sessions = Sessions { hub: some(hub), ..s }

/// `r`, also setting the session cookie if the request has none (or a bad one) and its page
/// sent a nonce.
fn with_session_cookie(req: http.server.Req, key: str, r: http.Resp): http.Resp {
  if splash.cookie.cookie_of(req, key) is some(_) || r.headers.contains("set-cookie") { return r }
  let id = splash.cookie.nonce_id(req, key) else return r
  with_header(
    r,
    "set-cookie",
    splash.cookie.cookie_line(req, splash.cookie.cookie_value(key, id, "")),
  )
}

/// This request's session id: from its cookie, else (on a page's first request) from its nonce.
/// None on a plain first visit, or if they look wrong. For an unsigned cookie; with a secret,
/// use `session_id(req, key)`.
pub fn session_id(req: http.server.Req): str? = session_id(req, "")

/// This request's session id, checking the cookie's signature with `key`.
pub fn session_id(req: http.server.Req, key: str): str? = match splash.cookie.cookie_of(req, key) {
  some(c) => some(c.id)
  none => splash.cookie.nonce_id(req, key)
}

/// Who is logged in on this request's browser (`login`), if anyone. Needs the page's key.
pub fn user(req: http.server.Req, key: str): str? {
  if key == "" { return none }
  let c = splash.cookie.cookie_of(req, key)?
  if c.user == "" { none } else { some(c.user) }
}

/// The same response, logging `who` in: it sets a signed cookie naming them, under a new session
/// id (so an id planted before the login is worth nothing after it: no session fixation). The
/// browser's next request starts a new session, which hears `Mount(url, who)`. Usually after the
/// login form's `Submit`: `splash.login(splash.redirect(req, "/"), req, KEY, name)`.
pub fn login(r: http.Resp, req: http.server.Req, key: str, who: str): http.Resp {
  let old = session_id(req, key) else req.headers.get(NONCE) else ""
  let id = splash.cookie.mac(key, "login:" + old + "|" + who)
  with_header(
    r,
    "set-cookie",
    splash.cookie.cookie_line(req, splash.cookie.cookie_value(key, id, who)),
  )
}

/// The same response, logging out: a new session id, and nobody logged in.
pub fn logout(r: http.Resp, req: http.server.Req, key: str): http.Resp {
  let old = session_id(req, key) else req.headers.get(NONCE) else ""
  let id = splash.cookie.mac(key, "logout:" + old)
  with_header(
    r,
    "set-cookie",
    splash.cookie.cookie_line(req, splash.cookie.cookie_value(key, id, "")),
  )
}

/// For a page that needs a login: none if someone is logged in, else a `redirect` to `to` (the
/// login page): return it when there is one.
pub fn require(req: http.server.Req, key: str, to: str): http.Resp? = if user(req, key) is some(_) {
  none
} else {
  some(redirect(req, to))
}

/// The id `ask` uses for this request: the browser's session, and its tab with `per_tab`.
fn route_id(s: Sessions, req: http.server.Req): str {
  let sid = session_id(req, s.secret) else return ""
  if !s.tabs { return sid }
  let tab = req.headers.get(TAB) else return ""
  if splash.cookie.valid_id(tab) { sid + "/" + tab } else { "" }
}

/// The view (HTML) of this request's session, after applying its event if it has one. A first
/// visit (no session yet) gets the view of a fresh state; its page starts a session right away.
/// If the session doesn't answer within `ASK_WAIT` ms (its task is being restarted), a short
/// notice instead: the page's next refresh asks again.
pub fn ask(s: Sessions, req: http.server.Req): str {
  let reply: Chan<str> = chan()
  let sid = route_id(s, req)
  let ev = event(req)
  match ev {
    some(e) => if splash.logs.says(s.log, Info) {
      splash.logs.say(s.log, Info, "{seq(req)} session: event {e}")
    }
    none => if splash.logs.says(s.log, Debug) {
      splash.logs.say(s.log, Debug, "{seq(req)} session: view")
    }
  }
  let who = user(req, s.secret) else ""
  s.ch.send(
    splash.runner.Ask(splash.runner.Route {
      sid,
      event: ev,
      reply: some(reply),
      url: req.target,
      user: who,
    }),
  )
  reply.recv_for(ASK_WAIT) else {
    splash.logs.say(s.log, Info, "{seq(req)} session: no answer in {ASK_WAIT} ms")
    "<p class=\"splash-error\">One moment…</p>"
  }
}

/// Work an `update` starts that takes a while (a slow query, a call to another service): it runs
/// in a task of its own while the session goes on answering, and when it's over the session
/// hears `Done(name, value)`, or `Failed(name, error)` if it failed or panicked. Show a loading
/// state meanwhile (`Load`).
pub struct Job { name: str, run: () => str! }

/// A job named `name` that runs `run`.
pub fn job(name: str, run: () => str!): Job = Job { name, run }

/// Where sessions keep their state between runs, so a restart (or a stopped least-recently-used
/// session) doesn't lose it: `load(id)` (none: start from `init()`) and `save(id, state)` after
/// every event. Ids are safe as file names (letters, digits, `-`, and `/` between a browser and
/// its tab with `per_tab`).
pub struct Store<S> { load: (str) => S?, save: (str, S) => () }

/// A store that keeps nothing.
pub fn no_store<S>(): Store<S> = Store { load: _ => none, save: (_, _) => {} }

/// A loading state for a job's result: `Idle`, then `Loading` when the job starts, then
/// `Ready(value)` or `Failed(error)`. `loaded(l, e, name)` moves it along.
pub enum Load { Idle, Loading, Ready(value: str), Broken(error: str) }

/// `l` after event `e`: `Ready` or `Broken` when `e` is the end of the job named `name`, else as
/// it was. `report: splash.loaded(s.report, e, "report")` in an `update`.
pub fn loaded(l: Load, e: Event, name: str): Load = match e {
  Done(n, v) => if n == name { Ready(v) } else { l }
  Failed(n, x) => if n == name { Broken(x) } else { l }
  _ => l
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
): ()! = run_sessions_with(s, init, (st, e) => (update(st, e), []), view, max, no_store())

/// `run_sessions` with jobs and a store: `update` also gives the jobs to start (`[]` for none),
/// and `store` keeps each session's state (`no_store()` for none).
pub fn run_sessions_with<S>(
  s: Sessions,
  init: () => S,
  update: (S, Event) => (S, [Job]),
  view: (S) => str,
  max: int,
  store: Store<S>,
): ()! = splash.runner.run(s, init, update, view, max, store)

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

/// `static` for files of any kind: images, fonts, PDFs, as well as text. `read(name)` gives the
/// file's bytes (none: 404): `splash.static_bytes(req, f => fs.read_bytes("static/{f}") ...)`.
pub fn static_bytes(req: http.server.Req, read: (str) => [int]?): http.Resp? {
  if !req.path.starts_with(STATIC) { return none }
  let name = req.path[STATIC.len()..req.path.len()]
  if !safe_name(name) { return some(http.server.text(403, "forbidden")) }
  let data = read(name) else return some(http.server.text(404, "not found"))
  let r = http.server.bytes(200, content_type(name), data)
  some(with_header(r, "cache-control", cache_for(req)))
}

fn cache_for(req: http.server.Req): str = if req.query.contains("v=") {
  "public, max-age=31536000, immutable"
} else {
  "no-cache"
}

/// The URL of a static file `name` whose bytes are `data` (an image, a font), versioned by its
/// content, as `asset` does for text.
pub fn asset_bytes(name: str, data: [int]): str =
  "{STATIC}{name}?v={hash.fnv1a64(data) & 0xffffffff}"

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
    "xml" => "application/xml"
    "map" => "application/json"
    "webmanifest" => "application/manifest+json"
    "png" => "image/png"
    "jpg" => "image/jpeg"
    "jpeg" => "image/jpeg"
    "gif" => "image/gif"
    "webp" => "image/webp"
    "avif" => "image/avif"
    "ico" => "image/x-icon"
    "woff" => "font/woff"
    "woff2" => "font/woff2"
    "ttf" => "font/ttf"
    "otf" => "font/otf"
    "pdf" => "application/pdf"
    "wasm" => "application/wasm"
    "mp3" => "audio/mpeg"
    "ogg" => "audio/ogg"
    "wav" => "audio/wav"
    "mp4" => "video/mp4"
    "webm" => "video/webm"
    "zip" => "application/zip"
    _ => "application/octet-stream"
  }
}

fn short_hash(s: str): str = "{hash.fnv1a64(s.bytes()) & 0xffffffff}"

// ---- testing without a browser ----

/// A pretend browser for tests: it sends `handler` the requests a real page would (with a
/// session cookie, the page's fingerprint and splash's headers) and keeps what the page would
/// show. `let b = splash.browser(handle)`, then `b.open("/")`, `b.send(Click("like", ""))`,
/// `b.go("/about")`, `b.refresh()`; each returns the view, and `b.view`, `b.title`, `b.url`,
/// `b.flash` and `b.status` tell the rest. A `redirect` is followed. It keeps the session
/// cookie the server sets, as a browser does, and the rows a `splash-update` list piled up.
/// `b.pushed` holds what the last answer pushed (`push_event`) to hooks, and `b.reply` a `hook_reply`. Hooks
/// themselves are JavaScript, so they don't run: send what they would with `hook_send`.
pub struct Browser {
  handler: (http.server.Req) => http.Resp,
  url: str,
  sid: str,
  cookie: str,
  tab: str,
  hash: str,
  view: str,
  title: str,
  flash: str,
  flash_kind: str,
  status: int,
  pushed: [(str, str)],
  reply: str,
  hooks: {str: (HookCall) => [(str, str)]},
  mounted: {str: str},
  hook_log: [str],
  depth: int,
}

/// What happens to a hook in a test browser: its element appeared, the server changed its
/// attributes, it went away, or the server pushed it an event (`push_event`).
pub enum HookCall {
  Mounted(el: html.Element),
  Updated(el: html.Element),
  Destroyed,
  Pushed(event: str, payload: str),
}

/// A browser on `handler`, with a session of its own (`with_session` for another one).
pub fn browser(handler: (http.server.Req) => http.Resp): Browser = Browser {
  handler,
  url: "/",
  sid: "test-browser-1",
  cookie: "test-browser-1",
  tab: "test-tab-1",
  hash: "",
  view: "",
  title: "",
  flash: "",
  flash_kind: "",
  status: 0,
  pushed: [],
  reply: "",
  hooks: {},
  mounted: {},
  hook_log: [],
  depth: 0,
}

/// The same browser, as session `sid` (8 to 64 letters, digits or `-`): two browsers with
/// different sessions are two visitors.
pub fn with_session(b: Browser, sid: str): Browser = Browser { sid, cookie: sid, ..b }

/// The same browser, with a stand-in for hook `name`: an Auk function that hears what the
/// JavaScript hook would (`Mounted(el)`, `Updated(el)`, `Destroyed`, `Pushed(event, payload)`)
/// and gives the events it would send with `this.send(name, value)`, which the browser sends
/// (as `Js`, named inside the element's parts). It tests the hook's conversation with the
/// server, not the hook's JavaScript (that needs a real browser).
pub fn with_hook(b: Browser, name: str, react: (HookCall) => [(str, str)]): Browser {
  var hooks = b.hooks
  hooks[name] = react
  Browser { hooks, ..b }
}

/// The same browser in another tab (for `per_tab` sessions): `tab` is its id (8 to 64 letters,
/// digits or `-`).
pub fn with_tab(b: Browser, tab: str): Browser = Browser { tab, ..b }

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
  var headers = {"host": "localhost", "cookie": "{SESSION_COOKIE}={b.cookie}"}
  if kind != "" {
    headers[HEADER] = kind
    headers["x-splash-hash"] = b.hash
    headers[NONCE] = b.sid
    headers[TAB] = b.tab
  }
  if body != "" { headers["content-type"] = "application/x-www-form-urlencoded" }
  let handler = b.handler
  let r = handler(http.server.request(method, b.url, headers, body))
  b.status = r.status
  match r.headers.get("set-cookie") {
    some(c) => if c.starts_with(SESSION_COOKIE + "=") {
      b.cookie = c[SESSION_COOKIE.len() + 1..c.len()].split(";").first() else ""
    }
    none => {}
  }
  let dec = (v: str) => encoding.percent_decode(v) else v
  b.flash = match r.headers.get("x-splash-flash") {
    some(f) => dec(f)
    none => ""
  }
  b.flash_kind = match r.headers.get("x-splash-flash-kind") {
    some(k) => dec(k)
    none => if b.flash == "" { "" } else { "info" }
  }
  b.reply = match r.headers.get("x-splash-reply") {
    some(v) => dec(v)
    none => ""
  }
  b.pushed = match r.headers.get("x-splash-push") {
    some(p) => url.parse_query(p)
    none => []
  }
  match r.headers.get("x-splash-patch") {
    some(to) => b.url = to
    none => {}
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
  if r.status == 204 || r.status == 429 {
    splash.stand_in.run_hooks(&b)
    return b.view
  }
  b.hash = r.headers.get("x-splash-hash") else ""
  b.view = splash.growing.grown(b.view, live_part(r.body))
  b.title = between(r.body, "<title>", "</title>") else b.title
  splash.stand_in.run_hooks(&b)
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
  Top(n, v) => kind("top", n) + [("value", v)]
  Focus(n, v) => kind("focus", n) + [("value", v)]
  KeyUp(n, k, v) => kind("keyup", n) + [("key", k), ("value", v)]
  Mount(u, user) => kind("mount", u) + [("value", user)]
  Done(n, v) => kind("done", n) + [("value", v)]
  Failed(n, x) => kind("failed", n) + [("value", x)]
}

fn kind(k: str, n: str): [(str, str)] = [("splash-kind", k), ("splash-event", n)]

/// The view after `events`, starting from `init()`: a session's three functions tested without
/// a server. `play(init, update, view, [Click("add", ""), Click("add", "")])`.
pub fn play<S>(init: () => S, update: (S, Event) => S, view: (S) => str, events: [Event]): str =
  view(events.reduce(init(), (s, e) => update(s, e)))

// ---- reading and using the page a test browser shows ----

/// Every element of the view, in document order.
fn spots(b: Browser): [splash.select.Spot] = splash.select.spots_of(b.view)

/// The view's elements matching `sel`, and holding `text` (any text, for "").
fn found(b: Browser, sel: str, text: str): [splash.select.Spot] {
  let steps = splash.select.selector(sel)
  spots(b).filter(
    s => splash.select.fits_all(s, steps) && (text == "" || html.text(s.el).contains(text)),
  )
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

fn one(b: Browser, sel: str, text: str): splash.select.Spot! {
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

fn click_spot(b: var Browser, spot: splash.select.Spot): str! {
  match splash.select.closest(spot, "splash-click") {
    some(c) => {
      let name = html.attr(c.el, "splash-click") else ""
      return send(
        &b,
        Click(splash.select.scoped_name(c, name), html.attr(c.el, "splash-value") else ""),
      )
    }
    none => {}
  }
  let kind = html.attr(spot.el, "type") else ""
  match html.attr(spot.el, "splash-change") {
    some(name) => if kind == "checkbox" || kind == "radio" {
      let on = html.attr(spot.el, "checked") is some(_)
      let v = if on && kind == "checkbox" { "" } else { html.attr(spot.el, "value") else "on" }
      return send(&b, Change(splash.select.scoped_name(spot, name), v))
    }
    none => {}
  }
  match splash.select.closest(spot, "href") {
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
    some(name) => return send(&b, Input(splash.select.scoped_name(spot, name), value))
    none => {}
  }
  match html.attr(spot.el, "splash-change") {
    some(name) => return send(&b, Change(splash.select.scoped_name(spot, name), value))
    none => {}
  }
  match splash.select.closest(spot, "splash-validate") {
    some(f) => {
      var fs = splash.select.fields_of(f.el)
      match html.attr(spot.el, "name") {
        some(n) => fs[n] = value
        none => {}
      }
      return send(
        &b,
        Validate(splash.select.scoped_name(f, html.attr(f.el, "splash-validate") else ""), fs),
      )
    }
    none => {}
  }
  fail("typing in `{sel}` sends nothing: it has no splash-input or splash-change and isn't in a splash-validate form")
}

/// Submit the form matching `sel` (or the form around it), with the fields its view shows and
/// `fields` over them: `b.submit("form", {"name": "Ann"})`. Returns the new view.
pub fn submit(b: var Browser, sel: str, fields: {str: str}): str! {
  let spot = one(b, sel, "")?
  let f = splash.select.closest(
    spot,
    "splash-submit",
  ) else return fail("`{sel}` isn't (in) a splash-submit form")
  var fs = splash.select.fields_of(f.el)
  for k, v in fields { fs[k] = v }
  send(&b, Submit(splash.select.scoped_name(f, html.attr(f.el, "splash-submit") else ""), fs))
}

/// Press `key` in the element matching `sel` (`splash-keydown`, and its `splash-keys`).
pub fn press(b: var Browser, sel: str, key: str): str! {
  let spot = one(b, sel, "")?
  let k = splash.select.closest(
    spot,
    "splash-keydown",
  ) else return fail("`{sel}` has no splash-keydown")
  if !splash.select.keys_allow(k.el, key) {
    return fail("`{sel}` doesn't listen for {key} (splash-keys)")
  }
  let v = html.attr(spot.el, "value") else ""
  send(&b, Key(splash.select.scoped_name(k, html.attr(k.el, "splash-keydown") else ""), key, v))
}

/// Press `key` with nothing focused: every `splash-window-keydown` that listens for it hears it.
pub fn press(b: var Browser, key: str): str {
  let listeners = found(b, "[splash-window-keydown]", "").filter(
    s => splash.select.keys_allow(s.el, key),
  )
  for s in listeners {
    let name = html.attr(s.el, "splash-window-keydown") else ""
    let _ = send(
      &b,
      Key(splash.select.scoped_name(s, name), key, html.attr(s.el, "splash-value") else ""),
    )
  }
  b.view
}

/// Scroll to the end of the element matching `sel` (a `splash-viewport-bottom`): `Bottom`.
pub fn scroll_to_end(b: var Browser, sel: str): str! {
  let spot = one(b, sel, "")?
  let e = splash.select.closest(
    spot,
    "splash-viewport-bottom",
  ) else return fail("`{sel}` has no splash-viewport-bottom")
  let name = html.attr(e.el, "splash-viewport-bottom") else ""
  send(&b, Bottom(splash.select.scoped_name(e, name), html.attr(e.el, "splash-value") else ""))
}

/// Scroll to the start of the element matching `sel` (a `splash-viewport-top`): `Top`.
pub fn scroll_to_start(b: var Browser, sel: str): str! {
  let spot = one(b, sel, "")?
  let e = splash.select.closest(
    spot,
    "splash-viewport-top",
  ) else return fail("`{sel}` has no splash-viewport-top")
  let name = html.attr(e.el, "splash-viewport-top") else ""
  send(&b, Top(splash.select.scoped_name(e, name), html.attr(e.el, "splash-value") else ""))
}

/// Focus the field matching `sel` (`splash-focus`): `Focus` with its value.
pub fn focus(b: var Browser, sel: str): str! {
  let spot = one(b, sel, "")?
  let f = splash.select.closest(
    spot,
    "splash-focus",
  ) else return fail("`{sel}` has no splash-focus")
  let name = html.attr(f.el, "splash-focus") else ""
  send(&b, Focus(splash.select.scoped_name(f, name), html.attr(spot.el, "value") else ""))
}

/// Let `key` up in the element matching `sel` (`splash-keyup`, and its `splash-keys`).
pub fn key_up(b: var Browser, sel: str, key: str): str! {
  let spot = one(b, sel, "")?
  let k = splash.select.closest(
    spot,
    "splash-keyup",
  ) else return fail("`{sel}` has no splash-keyup")
  if !splash.select.keys_allow(k.el, key) {
    return fail("`{sel}` doesn't listen for {key} (splash-keys)")
  }
  let v = html.attr(spot.el, "value") else ""
  send(&b, KeyUp(splash.select.scoped_name(k, html.attr(k.el, "splash-keyup") else ""), key, v))
}

/// Send what the hook on the element matching `sel` would with `this.send(name, value)`
/// (`Js`, named inside its parts). Returns the server's `hook_reply` ("" for none); the new view
/// is in `b.view`, and anything pushed in `b.pushed`.
pub fn hook_send(b: var Browser, sel: str, name: str, value: str): str! {
  let spot = one(b, sel, "")?
  let h = splash.select.closest(spot, "splash-hook") else return fail("`{sel}` has no splash-hook")
  let _ = send(&b, Js(splash.select.scoped_name(h, name), value))
  b.reply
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

fn boot(every: int, h: str, push: bool, topics: str, log: Log): str = "<script>const splashEvery = {every}, splashHash = \"{h}\", splashPush = {push}, splashTopics = \"{topics}\", splashLog = \"{splash.logs.name(log)}\";</script>" +
  splash.client.CLIENT

// ---- tests that look at what only this module sees (the rest are in tests.auk) ----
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
