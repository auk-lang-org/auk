// splash's tests, written against its public API as a site would use it (with the internal
// modules where a test looks inside).

fn req(method: str, headers: {str: str}, body: str): http.server.Req =
  http.server.Req { method, target: "/", path: "/", query: "", headers, body }

fn get(headers: {str: str}): http.server.Req = req("GET", headers, "")

fn post(body: str): http.server.Req = req("POST", {"x-splash": "event"}, body)

test "a page wraps the view in the live element and runs the client" {
  let p = splash.render(splash.titled("Home & away"), "<p>hi</p>")
  assert p.contains("<main id=\"splash\"><p>hi</p></main>")
  assert p.contains("<title>Home &amp; away</title>")
  assert p.contains("const splashEvery = 500, splashHash = \"{splash.answer(get({}), splash.titled("Home & away"), "<p>hi</p>").headers["x-splash-hash"]}\", splashPush = false, splashTopics = \"\", splashLog = \"quiet\";")
  assert p.contains("<style id=\"splash-css\">{splash.BASE_CSS}</style>")
  assert p.contains("[splash-click]") && p.contains("[splash-submit]")
  assert p.contains("[splash-drag]") && p.contains("[splash-drop]") && p.contains("splash-dragover")
}

test "with_every sets the interval" {
  assert splash.render(
    splash.titled("t").with_every(2000),
    "",
  ).contains("const splashEvery = 2000,")
}

test "is_poll, is_nav, event and is_visit tell the requests apart" {
  assert splash.is_poll(get({"x-splash": "poll"}))
  assert !splash.is_poll(get({}))
  assert splash.is_visit(get({}))
  assert !splash.is_visit(get({"x-splash": "poll"}))
  assert !splash.is_visit(post("splash-kind=click&splash-event=inc&value="))
  assert splash.is_nav(get({"x-splash": "nav"})) && splash.is_visit(get({"x-splash": "nav"}))
  assert !splash.is_nav(get({}))
}

test "a click" {
  assert splash.event(post("splash-kind=click&splash-event=inc&value=5")) ==
    some(splash.Click("inc", "5"))
  assert splash.event(post("splash-kind=click&splash-event=reset&value=")) ==
    some(splash.Click("reset", ""))
}

test "a submit, with its fields decoded" {
  let e = splash.event(post("name=Ann+Lee&note=a%26b&splash-kind=submit&splash-event=sign"))
  assert e == some(splash.Submit("sign", {"name": "Ann Lee", "note": "a&b"}))
}

test "typing, changes, validation, blur, keys and script events" {
  assert splash.event(post("splash-kind=input&splash-event=search&value=du")) ==
    some(splash.Input("search", "du"))
  assert splash.event(post("splash-kind=change&splash-event=mood&value=")) ==
    some(splash.Change("mood", ""))
  assert splash.event(post("email=a%40b&splash-kind=validate&splash-event=join")) ==
    some(splash.Validate("join", {"email": "a@b"}))
  assert splash.event(post("splash-kind=blur&splash-event=email&value=x")) ==
    some(splash.Blur("email", "x"))
  assert splash.event(post("splash-kind=key&splash-event=todo&value=milk&key=Enter")) ==
    some(splash.Key("todo", "Enter", "milk"))
  assert splash.event(post("splash-kind=js&splash-event=zoom&value=3")) ==
    some(splash.Js("zoom", "3"))
}

test "form is what event reads back, for every kind of event" {
  for e in [
    splash.Click("a b", "x&y"),
    splash.Submit("sign", {"name": "Ann", "value": "v"}),
    splash.Input("q", "ü"),
    splash.Change("c", ""),
    splash.Validate("v", {"email": "a@b"}),
    splash.Blur("b", "1"),
    splash.Key("k", "Escape", "t"),
    splash.Enter("term", "C&S", "3"),
    splash.Leave("a/b", "", "0"),
    splash.Drop("term", "CSC380", "4"),
    splash.Js("j", "{{\"x\": 1}}"),
  ] {
    assert splash.event(post(splash.form(e))) == some(e)
  }
}

test "events from another site are rejected" {
  let body = "splash-kind=click&splash-event=like&value="
  let from = (origin: str) => req(
    "POST",
    {"x-splash": "event", "host": "localhost:8080", "origin": origin},
    body,
  )
  assert splash.event(from("http://localhost:8080")) == some(splash.Click("like", ""))
  assert splash.event(from("https://localhost:8080")) == some(splash.Click("like", ""))
  assert splash.event(from("http://evil.example")) is none
  assert splash.event(from("http://localhost:8080.evil.example")) is none
  assert splash.event(from("null")) is none
  // and a cross-site form can't set the header at all
  assert splash.event(
    req("POST", {"host": "localhost:8080", "origin": "http://localhost:8080"}, body),
  ) is none
}

test "no event: a GET, a plain POST, a POST without a name" {
  assert splash.event(get({"x-splash": "event"})) is none
  assert splash.event(req("POST", {}, "splash-kind=click&splash-event=inc")) is none
  assert splash.event(post("splash-kind=click")) is none
}

test "answer: the page, or 204 for a refresh that would show the same view" {
  let v = "<b>x</b>"
  let p = splash.titled("t")
  let r = splash.answer(get({}), p, v)
  assert r.status == 200 && r.body.contains(v)
  let h = r.headers["x-splash-hash"]
  assert splash.answer(get({"x-splash": "poll", "x-splash-hash": h}), p, v).status == 204
  assert splash.answer(get({"x-splash": "poll", "x-splash-hash": h}), p, "<b>y</b>").status == 200
  assert splash.answer(get({"x-splash": "poll", "x-splash-hash": ""}), p, v).status == 200
  // a move is never a 204, even to a page that looks the same
  assert splash.answer(get({"x-splash": "nav", "x-splash-hash": h}), p, v).status == 200
}

test "splash's own requests get only the title and the view, plus the head when it changed" {
  let p = splash.titled("Shop").with_css("b {{}}").with_link("/a.css")
  let visit = splash.answer(get({}), p, "<b>x</b>")
  assert visit.body.contains("splashEvery") && visit.headers.get("x-splash-head") is none
  let h = visit.headers["x-splash-hash"]
  let ev = splash.answer(
    req("POST", {"x-splash": "event", "x-splash-hash": h}, splash.form(splash.Click("go", ""))),
    p,
    "<b>y</b>",
  )
  assert ev.body == "<title>Shop</title><main id=\"splash\"><b>y</b></main>"
  assert ev.headers["x-splash-head"] == "same"
  let restyled = splash.answer(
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
  let h = splash.answer(get({}), splash.titled("one"), "v").headers["x-splash-hash"]
  let poll = get({"x-splash": "poll", "x-splash-hash": h})
  assert splash.answer(poll, splash.titled("one"), "v").status == 204
  let r = splash.answer(poll, splash.titled("two"), "v")
  assert r.status == 200 && r.body.starts_with("<title>two</title>")
}

test "with_css: your CSS in the head, live; \"\" for none" {
  let p = splash.render(splash.titled("t").with_css("h1 {{ color: red }}"), "<h1>x</h1>")
  assert p.contains("<style id=\"splash-css\">h1 {{ color: red }}</style>")
  assert !p.contains("system-ui")
  assert splash.render(
    splash.titled("t").with_css(""),
    "x",
  ).contains("<style id=\"splash-css\"></style>")
}

test "a CSS change alone is a change (no 204)" {
  let p = splash.titled("t").with_css("a {{}}")
  let h = splash.answer(get({}), p, "<b>x</b>").headers["x-splash-hash"]
  let poll = get({"x-splash": "poll", "x-splash-hash": h})
  assert splash.answer(poll, p, "<b>x</b>").status == 204
  assert splash.answer(poll, p.with_css("b {{}}"), "<b>x</b>").status == 200
}

test "a Page: title, css, links, scripts, interval" {
  let p = splash
    .titled("Shop")
    .with_css("b {{}}")
    .with_link("/static/a.css?v=1")
    .with_link("https://x/b.css")
    .with_script("/static/hooks.js")
    .with_every(900)
  let h = splash.render(p, "<p>v</p>")
  assert h.contains("<link rel=\"stylesheet\" href=\"/static/a.css?v=1\" data-splash><link rel=\"stylesheet\" href=\"https://x/b.css\" data-splash>")
  assert h.contains("<style id=\"splash-css\">b {{}}</style><script src=\"/static/hooks.js\" defer></script>")
  assert h.contains("const splashEvery = 900,")
  assert h.contains("<title>Shop</title>")
  // scripts aren't live: adding one isn't a change to the page
  assert splash.answer(get({}), p, "v").headers["x-splash-hash"] ==
    splash.answer(get({}), p.with_script("/more.js"), "v").headers["x-splash-hash"]
}

test "a changed link is a change (no 204)" {
  let p = splash.titled("t").with_link(splash.asset("a.css", "one"))
  let h = splash.answer(get({}), p, "v").headers["x-splash-hash"]
  let poll = get({"x-splash": "poll", "x-splash-hash": h})
  assert splash.answer(poll, p, "v").status == 204
  assert splash.answer(
    poll,
    splash.titled("t").with_link(splash.asset("a.css", "two")),
    "v",
  ).status ==
    200
}

test "redirect: the page moves for splash's requests, a 303 for others" {
  let r = splash.redirect(post(splash.form(splash.Click("save", ""))), "/items/7")
  assert r.status == 200 && r.headers["x-splash-goto"] == "/items/7"
  let plain = splash.redirect(get({}), "/items/7")
  assert plain.status == 303 && plain.headers["location"] == "/items/7"
}

test "flash rides along with any response" {
  let r = splash.flash(
    splash.answer(post(splash.form(splash.Click("save", ""))), splash.titled("t"), "v"),
    "Saved ✓ & done",
  )
  assert r.headers["x-splash-flash"] == "Saved%20%E2%9C%93%20%26%20done"
  assert r.status == 200 && r.headers.contains("x-splash-hash")
}

test "parts: events named by where they came from" {
  let e = splash.Click("cart/add", "3")
  assert splash.split(e) == some(("cart", splash.Click("add", "3")))
  assert splash.split(splash.Click("add", "")) is none
  assert splash.within(e, "cart") == some(splash.Click("add", "3"))
  assert splash.within(e, "search") is none
  assert splash.within(splash.Submit("list/7/edit", {"t": "x"}), "list") ==
    some(splash.Submit("7/edit", {"t": "x"}))
  assert splash.event_name(splash.Key("a/b", "Enter", "")) == "a/b"
  assert splash.split(splash.Enter("board/term", "CSC380", "3")) ==
    some(("board", splash.Enter("term", "CSC380", "3")))
  assert splash.within(splash.Drop("board/term", "CSC380", "4"), "board") ==
    some(splash.Drop("term", "CSC380", "4"))
  assert splash.within(splash.Leave("board/term", "CSC380", "3"), "search") is none
  assert splash.part("cart", "<b>2</b>") == "<div splash-part=\"cart\"><b>2</b></div>"
}

fn bump(n: int, splash.Click("add", v)): int = n + (int.parse(v) else 1)
fn bump(_: int, splash.Click("boom", _)): int {
  let xs: [int] = []
  xs[1]
}
fn bump(n: int, _: splash.Event): int = n

fn boom_view(_: int): str {
  let xs: [str] = []
  xs[3]
}

struct Two { a: int, b: int }

test "parts: route updates only its own state, and a panic keeps it" {
  let up = (s: Two, e: splash.Event) => Two {
    a: splash.route(e, "a", s.a, bump),
    b: splash.route(e, "b", s.b, bump),
  }
  let s = [
    splash.Click("a/add", "2"),
    splash.Click("b/add", ""),
    splash.Click("a/add", "5"),
    splash.Click("add", "9"),
  ]
    .reduce(Two { a: 0, b: 0 }, up)
  assert (s.a, s.b) == (7, 1)
  assert splash.part("a", 4, n => "n={n}") == "<div splash-part=\"a\">n=4</div>"
  // (panics caught in a task of their own: its memory goes with it)
  let t = panicky_parts()
  assert await t
}

async fn panicky_parts(): bool = splash.route(splash.Click("a/boom", ""), "a", 4, bump) == 4 &&
  splash.part("a", 4, boom_view).contains("splash-error")

test "form errors" {
  let errs = {"email": "That's not an email <address>"}
  assert splash.error_for(errs, "email") ==
    "<p class=\"splash-error\" id=\"email-error\">That&#39;s not an email &lt;address&gt;</p>"
  assert splash.error_for(errs, "name") == ""
  assert splash.invalid(errs, "email") == " aria-invalid=\"true\" aria-describedby=\"email-error\""
  assert splash.invalid(errs, "name") == ""
}

test "uploads: a form's files, decoded" {
  let a = splash.Upload { name: "a.png", mime: "image/png", bytes: [137, 80, 78, 71, 0, 255] }
  let b = splash.Upload { name: "notes, v2.txt", mime: "", bytes: [] }
  let fields = splash.attach({"title": "pics"}, "photo", [a, b])
  assert fields["photo"] == "a.png, notes, v2.txt"
  // through a real request body and back
  let got = splash.event(
    post(splash.form(splash.Submit("up", fields))),
  ) else return fail("no event")
  match got {
    splash.Submit("up", fs) => {
      assert splash.uploads(fs, "photo") == [a, b]
      assert splash.upload(fs, "photo") == some(a)
      assert splash.upload(fs, "other") is none
      assert fs["title"] == "pics"
    }
    _ => fail("not a submit")
  }
  assert splash.uploads({"splash-file:photo:0": "x.png\nimage/png\n***"}, "photo") == []
  assert splash.uploads({"splash-file:photo:0": "no newline"}, "photo") == []
}

fn files(name: str): str? = match name {
  "site.css" => some("body {{}}")
  "js/app.js" => some("go()")
  _ => none
}

fn at(path: str, query: str): http.server.Req =
  http.server.Req { method: "GET", target: path, path, query, headers: {}, body: "" }

test "static files: served, typed, cached when versioned" {
  let r = splash.static(at("/static/site.css", "v=12"), files) else return fail("not served")
  assert r.status == 200 && r.body == "body {{}}"
  assert r.headers["content-type"] == "text/css; charset=utf-8"
  assert r.headers["cache-control"].contains("immutable")
  let j = splash.static(at("/static/js/app.js", ""), files) else return fail("not served")
  assert j.headers["content-type"] == "text/javascript; charset=utf-8"
  assert j.headers["cache-control"] == "no-cache"
}

test "static files: 404, 403, and other paths are not static" {
  assert splash.static(at("/static/nope.css", ""), files)?.status == some(404)
  for bad in [
    "/static/../secret",
    "/static//etc/passwd",
    "/static/a/../../x",
    "/static/",
    "/static/a\\b",
  ] {
    assert splash.static(at(bad, ""), files)?.status == some(403)
  }
  assert splash.static(at("/", ""), files) is none
  assert splash.static(at("/staticfile", ""), files) is none
}

test "asset URLs change with the content" {
  assert splash.asset("a.css", "x").starts_with("/static/a.css?v=")
  assert splash.asset("a.css", "x") == splash.asset("a.css", "x")
  assert splash.asset("a.css", "x") != splash.asset("a.css", "y")
}

test "session ids come from the cookie, and must look like one" {
  let with = (c: str) => req("GET", {"cookie": c}, "")
  assert splash.session_id(with("a=1; splash-sid=0b1e5d2c-77aa-4f0e-9d1c-3f6a2b8e9c10; b=2")) ==
    some("0b1e5d2c-77aa-4f0e-9d1c-3f6a2b8e9c10")
  assert splash.session_id(with("splash-sid=short")) is none
  assert splash.session_id(with("splash-sid=<script>alert(1)</script>")) is none
  assert splash.session_id(with("other=1")) is none
  assert splash.session_id(get({})) is none
}

/// A counter per session, for the session tests.
fn tally_update(n: int, splash.Click("add", _)): int = n + 1
fn tally_update(_: int, splash.Click("boom", _)): int {
  let xs: [int] = []
  xs[1]
}
fn tally_update(n: int, _: splash.Event): int = n

fn tally_view(n: int): str = "n={n}"

async fn tally_sessions(s: splash.Sessions, max: int): ()! =
  splash.run_sessions(s, () => 0, tally_update, tally_view, max)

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
  let s = splash.sessions()
  let t = tally_sessions(s, 10)
  let (a, b) = ("aaaaaaaa-1", "bbbbbbbb-2")
  assert splash.ask(s, as_session(a, ADD)) == "n=1"
  assert splash.ask(s, as_session(a, ADD)) == "n=2"
  assert splash.ask(s, as_session(b, ADD)) == "n=1"
  assert splash.ask(s, as_session(a, "")) == "n=2"
  assert splash.ask(s, get({})) == "n=0"
  assert splash.ask(s, as_session(b, "splash-kind=click&splash-event=boom&value=")) == "n=0"
  assert splash.ask(s, as_session(a, "")) == "n=2"
  s.ch.close()
  await t?
}

test "past max sessions, the least recently used one stops" {
  let s = splash.sessions()
  let t = tally_sessions(s, 2)
  assert splash.ask(s, as_session("first-111", ADD)) == "n=1"
  assert splash.ask(s, as_session("second-22", ADD)) == "n=1"
  assert splash.ask(s, as_session("first-111", ADD)) == "n=2"
  assert splash.ask(s, as_session("third-333", ADD)) == "n=1"
  assert splash.ask(s, as_session("first-111", "")) == "n=2"
  assert splash.ask(s, as_session("second-22", "")) == "n=0"
  s.ch.close()
  await t?
}

fn drag_update(s: str, splash.Enter(n, v, t)): str = s + "enter {n} {v} {t}\n"
fn drag_update(s: str, splash.Leave(n, v, t)): str = s + "leave {n} {v} {t}\n"
fn drag_update(s: str, splash.Drop(n, v, t)): str = s + "drop {n} {v} {t}\n"
fn drag_update(s: str, _: splash.Event): str = s

fn drag_view(s: str): str = s

async fn drag_sessions(s: splash.Sessions): ()! =
  splash.run_sessions(s, () => "", drag_update, drag_view, 4)

test "play and a browser send the same drag sequence" {
  let steps = [
    splash.Enter("term", "CSC380", "3"),
    splash.Leave("term", "CSC380", "3"),
    splash.Enter("term", "CSC380", "4"),
    splash.Drop("term", "CSC380", "4"),
  ]
  let want = "enter term CSC380 3\nleave term CSC380 3\nenter term CSC380 4\ndrop term CSC380 4\n"
  assert splash.play(() => "", drag_update, drag_view, steps) == want
  let s = splash.sessions()
  let t = drag_sessions(s)
  var b = splash.browser(r => splash.answer(r, splash.titled("board"), splash.ask(s, r)))
  let _ = b.open("/")
  for e in steps {
    let _ = b.send(e)
  }
  assert b.view == want
  s.ch.close()
  await t?
}

test "play: a session's functions without a server" {
  assert splash.play(() => 0, tally_update, tally_view, []) == "n=0"
  assert splash.play(() => 0, tally_update, tally_view, [
    splash.Click("add", ""),
    splash.Click("x", ""),
    splash.Click("add", ""),
  ]) ==
    "n=2"
}

/// A little site for the browser tests: a counter per session, a page per path, a redirect and
/// a flash.
fn site(s: splash.Sessions, req: http.server.Req): http.Resp {
  match splash.event(req) {
    some(splash.Click("leave", _)) => return splash.flash(splash.redirect(req, "/bye"), "See you")
    _ => {}
  }
  let r = splash.answer(
    req,
    splash.titled("at {req.path}"),
    "<p>{req.path}</p>{splash.ask(s, req)}",
  )
  if splash.event(req) == some(splash.Click("add", "")) { splash.flash(r, "Added") } else { r }
}

test "a pretend browser: visits, events, refreshes, moves, redirects, flashes" {
  let s = splash.sessions()
  let t = tally_sessions(s, 10)
  var b = splash.browser(r => site(s, r))
  assert b.open("/") == "<p>/</p>n=0"
  assert b.title == "at /" && b.status == 200
  assert b.send(splash.Click("add", "")) == "<p>/</p>n=1"
  assert b.flash == "Added"
  assert b.refresh() == "<p>/</p>n=1" && b.status == 204 && b.flash == ""
  assert b.go("/pond") == "<p>/pond</p>n=1"
  assert b.title == "at /pond" && b.url == "/pond"
  // another visitor has a session of their own
  var other = splash.browser(r => site(s, r)).with_session("someone-else")
  assert other.open("/") == "<p>/</p>n=0"
  assert b.send(splash.Click("leave", "")) == "<p>/bye</p>n=1"
  assert b.url == "/bye" && b.flash == "See you"
  s.ch.close()
  await t?
}

test "push: a hub's stream, and pages that know to listen" {
  let h = splash.hub()
  let r = splash.stream(get({}), h)
  assert r is none
  let s = splash.stream(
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
  assert splash.render(splash.titled("t").with_hub(h), "v").contains("splashPush = true,")
  assert splash.render(splash.titled("t"), "v").contains("splashPush = false,")
}

async fn hub_task(h: splash.Hub): ()! = splash.run_hub(h)

test "the hub tells joined pages, and drops the ones that left" {
  let h = splash.hub()
  let t = hub_task(h)
  let (a, b): (Chan<str>, Chan<str>) = (chan(), chan())
  h.ch.send(splash.hubs.Join(a, []))
  h.ch.send(splash.hubs.Join(b, []))
  splash.changed(h)
  assert a.recv_for(2000) == some("data: change\n\n")
  assert b.recv_for(2000) == some("data: change\n\n")
  b.close()
  splash.changed(h)
  assert a.recv_for(2000) == some("data: change\n\n")
  // an event answered on a page with the hub tells it too
  let _ = splash.answer(
    post("splash-kind=click&splash-event=x&value="),
    splash.titled("t").with_hub(h),
    "v",
  )
  assert a.recv_for(2000) == some("data: change\n\n")
  t.cancel()
  let _ = await any [t]
}

test "topics: pages hear changes about their topics, and pages about nothing hear all" {
  let h = splash.hub()
  let t = hub_task(h)
  let (a, b, all): (Chan<str>, Chan<str>, Chan<str>) = (chan(), chan(), chan())
  h.ch.send(splash.hubs.Join(a, ["board:1"]))
  h.ch.send(splash.hubs.Join(b, ["board:2", "chat"]))
  h.ch.send(splash.hubs.Join(all, []))
  splash.changed(h, "board:1")
  assert a.recv_for(2000) == some("data: change\n\n")
  assert all.recv_for(2000) == some("data: change\n\n")
  assert b.recv_for(100) is none
  splash.changed(h, "chat")
  assert b.recv_for(2000) == some("data: change\n\n")
  assert all.recv_for(2000) == some("data: change\n\n")
  assert a.recv_for(100) is none
  splash.changed(h)
  for c in [a, b, all] { assert c.recv_for(2000) == some("data: change\n\n") }
  // an event on a page about board:2 tells board:2's pages, not board:1's
  let p = splash.titled("t").with_hub(h).with_topic("board:2")
  let r = splash.answer(post(splash.form(splash.Click("x", ""))), p, "v")
  assert r.headers["x-splash-topics"] == "board%3A2"
  assert b.recv_for(2000) == some("data: change\n\n")
  assert all.recv_for(2000) == some("data: change\n\n")
  assert a.recv_for(100) is none
  t.cancel()
  let _ = await any [t]
}

test "topics: a stream names them, and so does the page" {
  assert splash.hubs.topics_of("splash=events&topics=board%253A42%2Cchat") == ["board:42", "chat"]
  assert splash.hubs.topics_of("splash=events") == []
  assert splash.hubs.topics_value(["board:42", "a,b"]) == "board%3A42,a%2Cb"
  assert splash.hubs.topics_of(
    "topics=" + encoding.percent_encode(splash.hubs.topics_value(["board:42", "a,b"])),
  ) ==
    ["board:42", "a,b"]
  let page = splash.render(splash.titled("t").with_hub(splash.hub()).with_topics(["x y"]), "v")
  assert page.contains("splashTopics = \"x%20y\",")
}

test "diffs: a page holding its view's text gets one, once the hub has seen that view" {
  let h = splash.hub()
  let t = hub_task(h)
  let p = splash.titled("t").with_hub(h)
  let rows = (n: int) => (0..40).map(
    i => "<li>row {i}{if i == 20 { " ({n})" } else { "" }}</li>",
  ).join("")
  let first = splash.answer(get({"x-splash": "poll", "x-splash-hash": ""}), p, rows(1))
  assert first.status == 200 && first.headers.get("x-splash-diff") is none
  let h1 = first.headers["x-splash-hash"]
  let ask = (headers: {str: str}) => splash.answer(get(headers), p, rows(2))
  // without x-splash-text the page can't apply one
  assert ask({"x-splash": "poll", "x-splash-hash": h1}).headers.get("x-splash-diff") is none
  let r = ask({"x-splash": "poll", "x-splash-hash": h1, "x-splash-text": "1"})
  assert r.headers.get("x-splash-diff") == some("1") && r.headers["x-splash-title"] == "t"
  assert splash.diff.apply_diff(rows(1), r.body) == rows(2)
  assert r.body.len() < 40
  // a view the hub never saw: the whole view
  let other = ask({"x-splash": "poll", "x-splash-hash": "1-2", "x-splash-text": "1"})
  assert other.headers.get("x-splash-diff") is none && other.body.contains("<main id=\"splash\">")
  t.cancel()
  let _ = await any [t]
}

async fn slow_sessions(s: splash.Sessions, gate: Chan<int>): ()! = splash.run_sessions(
  s,
  () => 0,
  (n, e) => match e {
    splash.Mount(_, _) => n
    _ => {
      if e == splash.Click("wait", "") { let _ = gate.recv() }
      n + 1
    }
  },
  n => "n={n}",
  10,
)

test "a session with too many requests waiting answers BUSY, and answer makes that a 429" {
  let gate: Chan<int> = chan()
  let s = splash.sessions().with_queue(1)
  let t = slow_sessions(s, gate)
  // a request held at the gate fills the queue, so the next one is turned away
  let one: Chan<str> = chan()
  s.ch.send(
    splash.runner.Ask(splash.runner.Route {
      sid: "flood-123",
      event: some(splash.Click("wait", "")),
      reply: some(one),
      url: "/",
      user: "",
    }),
  )
  assert splash.ask(s, as_session("flood-123", ADD)) == splash.BUSY
  assert splash.answer(get({}), splash.titled("t"), splash.BUSY).status == 429
  // another session isn't held up
  assert splash.ask(s, as_session("calm-4567", ADD)) == "n=1"
  gate.send(1)
  assert one.recv_for(2000) == some("n=1")
  assert splash.ask(s, as_session("flood-123", ADD)) == "n=2"
  s.ch.close()
  await t?
}

test "the end of a list in view: Bottom, through a form and back" {
  assert splash.event(post(splash.form(splash.Bottom("feed/more", "page-3")))) ==
    some(splash.Bottom("feed/more", "page-3"))
  assert splash.within(splash.Bottom("feed/more", ""), "feed") == some(splash.Bottom("more", ""))
}

/// A page with a bit of everything, for the browser query tests.
fn shop_view(n: int, q: str, typed: str): str = [
  "<h1>Shop</h1>",
  "<nav splash-nav><a href=\"/about\">About</a> <a href=\"/out\" splash-nav=\"off\">Out</a></nav>",
  "<ul class=\"items\" splash-viewport-bottom=\"more\" splash-value=\"p2\">",
  "<li splash-part=\"item-1\"><span class=\"name\">Tea</span> <button splash-click=\"like\" splash-value=\"1\">❤ {n}</button></li>",
  "<li splash-part=\"item-2\"><span class=\"name\">Cake</span> <button splash-click=\"like\" splash-value=\"2\" splash-confirm=\"Sure?\">❤</button></li>",
  "</ul>",
  "<input name=\"q\" splash-input=\"search\" value=\"{splash.escape(q)}\">",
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
  "<p class=\"typed\">{splash.escape(typed)}</p>",
].join("\n")

fn shop_handler(req: http.server.Req): http.Resp {
  let typed = match splash.event(req) {
    some(e) => "{e}"
    none => ""
  }
  let n = if typed.contains("like") { 1 } else { 0 }
  splash.answer(
    req,
    splash.titled("shop"),
    if req.path == "/about" { "<h1>About</h1>" } else { shop_view(n, "tea", typed) },
  )
}

test "a browser finds elements by selector and text" {
  var b = splash.browser(shop_handler)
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
  var b = splash.browser(shop_handler)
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
  assert splash.log_level("debug") == splash.Debug
  assert splash.log_level(" Info ") == splash.Info
  assert splash.log_level("") == splash.Quiet
  assert splash.log_level("loud") == splash.Quiet
  assert splash.render(
    splash.titled("t").with_log(splash.Debug),
    "v",
  ).contains("splashLog = \"debug\";")
  assert splash.render(splash.titled("t"), "v").contains("splashLog = \"quiet\";")
  assert splash.hub().with_log(splash.Info).log == splash.Info
  assert splash.sessions().with_log(splash.Debug).log == splash.Debug
}

test "escape" {
  assert splash.escape("<a href=\"x\">Tom & Jerry's</a>") ==
    "&lt;a href=&quot;x&quot;&gt;Tom &amp; Jerry&#39;s&lt;/a&gt;"
  assert splash.escape("plain") == "plain"
}

test "new events: focus, key up and the start of a list, through a form and back" {
  for e in [
    splash.Focus("f", "x"),
    splash.KeyUp("k", "Enter", "t"),
    splash.Top("chat/older", "p1"),
  ] {
    assert splash.event(post(splash.form(e))) == some(e)
  }
  // events only the server makes can't come from a page
  for e in [splash.Mount("/", "ann"), splash.Done("report", "ok"), splash.Failed("report", "no")] {
    assert splash.event(post(splash.form(e))) is none
  }
  assert splash.within(splash.Top("chat/older", ""), "chat") == some(splash.Top("older", ""))
}

test "push_event, hook_reply, patch and flash kinds ride along with a response" {
  let a = splash.answer(post(splash.form(splash.Js("zoom", "3"))), splash.titled("t"), "v")
  let pushed = splash.push_event(splash.push_event(a, "points", "[1,2]"), "note", "a&b")
  let r = splash.flash(splash.hook_reply(pushed, "ok 3"), "error", "Nope")
  assert url.parse_query(r.headers["x-splash-push"]) == [("points", "[1,2]"), ("note", "a&b")]
  assert r.headers["x-splash-reply"] == "ok%203"
  assert r.headers["x-splash-flash"] == "Nope" && r.headers["x-splash-flash-kind"] == "error"
  let p = splash.patch(post(splash.form(splash.Click("sort", ""))), r, "/?sort=new")
  assert p.headers["x-splash-patch"] == "/?sort=new" && p.headers.get("x-splash-replace") is none
  assert splash.patch_replace(
    post(splash.form(splash.Click("q", ""))),
    r,
    "/?q=a",
  ).headers["x-splash-replace"] ==
    "1"
  assert splash.patch(get({}), r, "/?sort=new").status == 303
}

fn hooked(req: http.server.Req): http.Resp {
  let base = splash.answer(
    req,
    splash.titled("t"),
    "<div splash-part=\"c\"><div splash-hook=\"chart\"></div></div>",
  )
  match splash.event(req) {
    some(splash.Js("c/zoom", v)) => splash.flash(
      splash.patch(
        req,
        splash.hook_reply(splash.push_event(base, "points", "[{v}]"), "zoomed {v}"),
        "/?zoom={v}",
      ),
      "success",
      "Zoomed",
    )
    _ => base
  }
}

test "a browser sees pushes, replies, patched URLs and flash kinds" {
  var b = splash.browser(hooked)
  let _ = b.open("/")
  assert b.hook_send("[splash-hook=chart]", "zoom", "2")? == "zoomed 2"
  assert b.pushed == [("points", "[2]")]
  assert b.url == "/?zoom=2" && b.flash == "Zoomed" && b.flash_kind == "success"
  let _ = b.refresh()
  assert b.pushed == [] && b.reply == ""
  assert b.hook_send("h1", "x", "") is err(_)
}

test "session cookies: set by the server, HttpOnly, from the page's nonce" {
  let nonce = "0b1e5d2c-77aa-4f0e-9d1c-3f6a2b8e9c10"
  let first = splash.answer(get({"x-splash": "poll", splash.NONCE: nonce}), splash.titled("t"), "v")
  assert first.headers["set-cookie"] == "splash-sid={nonce}; Path=/; HttpOnly; SameSite=Lax"
  // a request that has the cookie gets none; a plain visit (no nonce) gets none
  let again = get({"x-splash": "poll", splash.NONCE: nonce, "cookie": "splash-sid={nonce}"})
  assert splash.answer(again, splash.titled("t"), "v").headers.get("set-cookie") is none
  assert splash.answer(get({}), splash.titled("t"), "v").headers.get("set-cookie") is none
  assert splash.session_id(get({splash.NONCE: nonce})) == some(nonce)
  // over https it's Secure
  let https = get({"x-splash": "poll", splash.NONCE: nonce, "x-forwarded-proto": "https"})
  assert splash.answer(https, splash.titled("t"), "v").headers["set-cookie"].ends_with("; Secure")
}

let KEY = "a test key that is long enough"

fn cookie_in(r: http.Resp): str = r.headers["set-cookie"].split(";").first() else ""

test "signed cookies: ids from the nonce, no forgery, login and logout under new ids" {
  let nonce = "0b1e5d2c-77aa-4f0e-9d1c-3f6a2b8e9c10"
  let p = splash.titled("t").with_secret(KEY)
  let r = splash.answer(get({"x-splash": "poll", splash.NONCE: nonce}), p, "v")
  let c = cookie_in(r)
  let with = (cookie: str) => get({"cookie": cookie})
  let id = splash.session_id(with(c), KEY) else return fail("no id")
  assert id != nonce && id.len() == 32
  assert splash.session_id(get({splash.NONCE: nonce}), KEY) == some(id)
  assert splash.user(with(c), KEY) is none
  // an unsigned or tampered cookie is worth nothing
  assert splash.session_id(with("splash-sid={nonce}"), KEY) is none
  assert splash.session_id(with(c.replace("||", "|ann|")), KEY) is none
  assert splash.session_id(with(c + "0"), KEY) is none
  assert splash.session_id(with(c), "another key") is none
  // logging in: a new id, naming the user
  let lr = splash.login(
    splash.redirect(post(splash.form(splash.Submit("login", {}))), "/"),
    with(c),
    KEY,
    "ann & co",
  )
  let lc = cookie_in(lr)
  assert splash.user(with(lc), KEY) == some("ann & co")
  assert splash.session_id(with(lc), KEY) != some(id)
  assert lr.headers["set-cookie"].contains("HttpOnly")
  assert splash.require(with(lc), KEY, "/login") is none
  assert splash.require(with(c), KEY, "/login")?.status == some(303)
  // logging out: another new id, nobody
  let oc = cookie_in(splash.logout(splash.redirect(get({}), "/"), with(lc), KEY))
  assert splash.user(with(oc), KEY) is none
  assert splash.session_id(with(oc), KEY) != splash.session_id(with(lc), KEY)
}

/// A session that remembers how it started and counts clicks; "slow" starts a job.
struct Seen { mount: str, n: int, report: splash.Load }

fn seen_update(s: Seen, splash.Mount(u, who)): (Seen, [splash.Job]) =
  (Seen { mount: "{u} as {who}", ..s }, [])
fn seen_update(s: Seen, splash.Click("add", _)): (Seen, [splash.Job]) =
  (Seen { n: s.n + 1, ..s }, [])
fn seen_update(s: Seen, splash.Click("slow", v)): (Seen, [splash.Job]) = (
  Seen { report: splash.Loading, ..s },
  [splash.job("report", () => if v == "fail" { fail("no report") } else { "report {v}" })],
)
fn seen_update(s: Seen, e: splash.Event): (Seen, [splash.Job]) =
  (Seen { report: splash.loaded(s.report, e, "report"), ..s }, [])

fn seen_view(s: Seen): str = "{s.mount}|{s.n}|{s.report}"

fn seen_init(): Seen = Seen { mount: "", n: 0, report: splash.Idle }

async fn seen_sessions(s: splash.Sessions, store: splash.Store<Seen>): ()! =
  splash.run_sessions_with(s, seen_init, seen_update, seen_view, 10, store)

/// Asks until the view has `want` (a job's result arrives a moment later).
fn ask_until(s: splash.Sessions, req: http.server.Req, want: str): str {
  var v = ""
  for _ in 0..100 {
    v = splash.ask(s, req)
    if v.contains(want) { return v }
    let pause: Chan<int> = chan()
    let _ = pause.recv_for(20)
  }
  v
}

test "sessions: Mount first, jobs with loading states, and who's logged in" {
  let s = splash.sessions().with_secret(KEY)
  let t = seen_sessions(s, splash.no_store())
  let nonce = "0b1e5d2c-77aa-4f0e-9d1c-3f6a2b8e9c10"
  let lc = cookie_in(
    splash.login(splash.redirect(get({}), "/"), get({splash.NONCE: nonce}), KEY, "ann"),
  )
  let as_ann = (body: str) => req("POST", {"cookie": lc, "x-splash": "event"}, body)
  assert splash.ask(s, as_ann(splash.form(splash.Click("add", "")))) == "/ as ann|1|Idle"
  assert splash.ask(s, as_ann(splash.form(splash.Click("slow", "q3")))) == "/ as ann|1|Loading"
  assert ask_until(s, req("GET", {"cookie": lc}, ""), "Ready") == "/ as ann|1|Ready(\"report q3\")"
  let _ = splash.ask(s, as_ann(splash.form(splash.Click("slow", "fail"))))
  assert ask_until(s, req("GET", {"cookie": lc}, ""), "Broken").contains("Broken(")
  s.ch.close()
  await t?
}

test "sessions per tab: two tabs, two states" {
  let s = splash.sessions().per_tab()
  let t = tally_sessions(s, 10)
  let in_tab = (tab: str, body: str) => req(
    "POST",
    {"cookie": "splash-sid=browser-111", splash.TAB: tab, "x-splash": "event"},
    body,
  )
  assert splash.ask(s, in_tab("tab-aaaaaaaa", ADD)) == "n=1"
  assert splash.ask(s, in_tab("tab-aaaaaaaa", ADD)) == "n=2"
  assert splash.ask(s, in_tab("tab-bbbbbbbb", ADD)) == "n=1"
  // no tab yet (a first visit): a fresh state
  assert splash.ask(s, as_session("browser-111", "")) == "n=0"
  s.ch.close()
  await t?
}

async fn stored_sessions(s: splash.Sessions, saved: Chan<(str, int)>, have: {str: int}): ()! = splash.run_sessions_with(
  s,
  () => 0,
  (n, e) => (tally_update(n, e), []),
  tally_view,
  1,
  splash.Store { load: id => have.get(id), save: (id, n) => saved.send((id, n)) },
)

test "a store: a session starts from what was saved, and saves after each event" {
  let s = splash.sessions()
  let saved: Chan<(str, int)> = chan()
  let t = stored_sessions(s, saved, {"kept-1234": 41})
  assert splash.ask(s, as_session("kept-1234", ADD)) == "n=42"
  var latest = ("", 0)
  loop {
    let got = saved.recv_for(500) else break
    latest = got
  }
  assert latest == ("kept-1234", 42)
  assert splash.ask(s, as_session("fresh-123", ADD)) == "n=1"
  s.ch.close()
  await t?
}

test "presence: tracked, changed, untracked and timed out, with the topic's pages told" {
  let h = splash.hub()
  let t = hub_task(h)
  let page: Chan<str> = chan()
  h.ch.send(splash.hubs.Join(page, ["board:1"]))
  splash.track(h, "board:1", "ann", "{{\"color\": \"red\"}}")
  splash.track(h, "board:1", "bo", "blue")
  splash.track(h, "board:2", "cy", "")
  assert page.recv_for(2000) == some("data: change\n\n")
  assert splash.present(h, "board:1") == [("ann", "{{\"color\": \"red\"}}"), ("bo", "blue")]
  splash.untrack(h, "board:1", "bo")
  assert splash.present(h, "board:1").map((k, _) => k) == ["ann"]
  splash.track(h, "board:1", "dee", "", 250)
  assert splash.present(h, "board:1").len() == 2
  var left = splash.present(h, "board:1").len()
  for _ in 0..40 {
    left = splash.present(h, "board:1").len()
    if left == 1 { break }
    let pause: Chan<int> = chan()
    let _ = pause.recv_for(50)
  }
  assert left == 1
  t.cancel()
  let _ = await any [t]
}

fn images(name: str): [int]? = if name == "logo.png" {
  some([137, 80, 78, 71, 0, 255])
} else {
  none
}

test "static files of any kind: bytes, typed" {
  let r = splash.static_bytes(at("/static/logo.png", "v=1"), images) else return fail("not served")
  assert r.status == 200 && r.headers["content-type"] == "image/png"
  assert http.body_bytes(r) == [137, 80, 78, 71, 0, 255]
  assert r.headers["cache-control"].contains("immutable")
  assert splash.static_bytes(at("/static/x.woff2", ""), images)?.status == some(404)
  assert splash.static_bytes(at("/static/../x", ""), images)?.status == some(403)
  assert splash.static_bytes(at("/", ""), images) is none
  assert splash.asset_bytes("logo.png", [1, 2]) != splash.asset_bytes("logo.png", [1, 3])
}

test "upload pieces and the references a form carries" {
  let headers = {
    "x-splash": "upload",
    "host": "localhost",
    "x-splash-upload-id": "up-12345678",
    "x-splash-upload-name": "my%20cat.png",
    "x-splash-upload-mime": "image/png",
    "x-splash-upload-offset": "4",
    "x-splash-upload-total": "6",
  }
  let c = splash.chunk(
    http.server.request("PUT", "/up", headers, "hi"),
  ) else return fail("no chunk")
  assert c.name == "my cat.png" && c.offset == 4 && c.bytes == [104, 105] && splash.last(c)
  assert !splash.last(splash.Chunk { offset: 0, ..c })
  var forged = headers
  forged["origin"] = "http://evil.example"
  assert splash.chunk(http.server.request("PUT", "/up", forged, "hi")) is none
  assert splash.chunk(http.server.request("PUT", "/up", {"host": "localhost"}, "hi")) is none
  let fs = {"pic": "a.png, b.png", "splash-ref:pic:1": "id-2", "splash-ref:pic:0": "id-1"}
  assert splash.refs(fs, "pic") == ["id-1", "id-2"] && splash.refs(fs, "other") == []
}

test "used fields: errors only where the user has been, all of them after a submit" {
  let errs = {"email": "needs an @", "name": "needed"}
  let typing = {"email": "x", "name": "", splash.USED: "email"}
  assert splash.used(typing, "email") && !splash.used(typing, "name")
  assert splash.shown(errs, typing) == {"email": "needs an @"}
  assert splash.shown(errs, {"email": "x"}) == errs
}

fn feed_view(rows: [str], reset: str, gone: str): str = "<h1>Feed</h1><ul id=\"feed\" splash-update=\"append\" splash-limit=\"3\" splash-reset=\"{reset}\">" +
  rows.map(r => "<li splash-key=\"{r}\">{r}</li>").join("") +
  if gone == "" { "" } else { splash.removed("li", gone) } +
  "</ul>"

fn feed_handler(req: http.server.Req): http.Resp {
  let v = match splash.event(req) {
    some(splash.Bottom(_, "2")) => feed_view(["c", "d"], "1", "")
    some(splash.Bottom(_, "3")) => feed_view(["e"], "1", "c")
    some(splash.Click("again", _)) => feed_view(["x"], "2", "")
    _ => feed_view(["a", "b"], "1", "")
  }
  splash.answer(req, splash.titled("feed"), v)
}

test "a browser keeps the rows a growing list piled up, less deleted ones, up to its limit" {
  var b = splash.browser(feed_handler)
  let _ = b.open("/")
  let keys = (b: splash.Browser) => b.find("li").map(e => html.text(e))
  assert keys(b) == ["a", "b"]
  let _ = b.send(splash.Bottom("more", "2"))
  assert keys(b) == ["b", "c", "d"]
  let _ = b.send(splash.Bottom("more", "3"))
  assert keys(b) == ["b", "d", "e"]
  assert b.text("h1") == "Feed"
  let _ = b.send(splash.Click("again", ""))
  assert keys(b) == ["x"]
}

test "relay: lines between hubs, and only signed ones are taken" {
  for m in [
    splash.hubs.Changed(none),
    splash.hubs.Changed(some("board:1 a&b")),
    splash.hubs.Track("t", "ann lee", "{{\"c\": 1}}", 12),
    splash.hubs.Untrack("t", "ann"),
  ] {
    assert splash.hubs.relay_encode(splash.hubs.relay_decode(splash.hubs.relay_encode(some(m)))) ==
      splash.hubs.relay_encode(some(m))
  }
  assert splash.hubs.relay_encode(some(splash.hubs.Track("t", "k", "m", 3))) == "track t k m 3"
  assert splash.hubs.relay_decode("nonsense") is none &&
    splash.hubs.relay_decode("track a b") is none
}

/// A relay request from node `node` in `epoch`, batch `seq`, signed with `key`.
fn relayed(node: str, epoch: int, seq: int, key: str, body: str): http.server.Req {
  let st = splash.hubs.Stamp { node, epoch, seq }
  http.server.request(
    "POST",
    "/?splash=relay",
    {
      splash.RELAY: splash.cookie.mac(key, splash.hubs.signed(st, body)),
      "x-splash-relay-node": node,
      "x-splash-relay-epoch": "{epoch}",
      "x-splash-relay-seq": "{seq}",
    },
    body,
  )
}

test "relay: signed batches only, each taken once, and a restart starts a new epoch" {
  let h = splash.hub()
  let t = hub_task(h)
  let body = "change board%3A1"
  let status = (r: http.server.Req) => splash.relay_in(r, h, KEY)?.status
  assert status(relayed("web-2", 100, 1, KEY, body)) == some(204)
  // the same batch again (a replay), or an older one: refused
  assert status(relayed("web-2", 100, 1, KEY, body)) == some(409)
  assert status(relayed("web-2", 100, 2, KEY, body)) == some(204)
  assert status(relayed("web-2", 99, 7, KEY, body)) == some(409)
  // web-2 restarted: a new epoch counts from 1 again; the old epoch is over
  assert status(relayed("web-2", 200, 1, KEY, body)) == some(204)
  assert status(relayed("web-2", 100, 3, KEY, body)) == some(409)
  // another node has numbers of its own
  assert status(relayed("web-3", 5, 1, KEY, body)) == some(204)
  // a bad signature, another key, a stamp changed after signing, no stamp
  assert status(relayed("web-2", 200, 2, "another key", body)) == some(403)
  var moved = relayed("web-2", 200, 2, KEY, body)
  moved.headers["x-splash-relay-seq"] = "3"
  assert status(moved) == some(403)
  assert status(http.server.request("POST", "/?splash=relay", {splash.RELAY: "x"}, body)) ==
    some(403)
  assert splash.relay_in(relayed("web-2", 200, 2, KEY, body), h, "")?.status == some(403)
  assert splash.relay_in(get({}), h, KEY) is none
  t.cancel()
  let _ = await any [t]
}

async fn relay_task(h: splash.Hub, peers: [str]): ()! uses net =
  splash.run_relay(h, peers, KEY, "web-1", 1)

async fn relay_server(s: http.server.Server, h: splash.Hub): ()! uses net = await http.server.serve_live(
  s,
  req => http.server.Whole(splash.relay_in(req, h, KEY) else http.server.not_found()),
)

test "relay: a change and presence on one machine reach the other's pages" {
  let (a, b) = (splash.hub().with_relay(), splash.hub().with_relay())
  let ta = hub_task(a)
  let tb = hub_task(b)
  var s = http.server.listen("127.0.0.1", 0)?
  let port = s.port()
  let server = relay_server(s, b)
  let relay = relay_task(a, ["http://127.0.0.1:{port}/"])
  let page: Chan<str> = chan()
  b.ch.send(splash.hubs.Join(page, ["board:1"]))
  splash.changed(a, "board:1")
  assert page.recv_for(5000) == some("data: change\n\n")
  splash.track(a, "board:1", "ann", "red")
  var here: [(str, str)] = []
  for _ in 0..100 {
    here = splash.present(b, "board:1")
    if here.len() > 0 { break }
    let pause: Chan<int> = chan()
    let _ = pause.recv_for(20)
  }
  assert here == [("ann", "red")]
  // and what b only heard from a, b doesn't send back
  assert b.out.recv_for(300) is none
  for t in [relay, server] { t.cancel() }
  for t in [ta, tb] { t.cancel() }
  s.close()
}

fn chart_page(req: http.server.Req): http.Resp {
  let e = splash.event(req)
  let hook = match e {
    some(splash.Click("hide", _)) => ""
    some(splash.Js("c/ack", _)) => "<div splash-hook=\"chart\" data-n=\"1\"></div>"
    some(splash.Js("c/ready", _)) => "<div splash-hook=\"chart\" data-n=\"1\"></div>"
    _ => "<div splash-hook=\"chart\" data-n=\"0\"></div>"
  }
  let said = match e {
    some(x) => splash.escape("{x}")
    none => ""
  }
  let r = splash.answer(
    req,
    splash.titled("t"),
    "<div splash-part=\"c\">{hook}</div><p class=\"last\">{said}</p>",
  )
  match e {
    some(splash.Js("c/ready", _)) => splash.push_event(r, "points", "[1,2]")
    _ => r
  }
}

fn chart_stand_in(splash.Mounted(_)): [(str, str)] = [("ready", "")]
fn chart_stand_in(splash.Pushed("points", p)): [(str, str)] = [("ack", p)]
fn chart_stand_in(_: splash.HookCall): [(str, str)] = []

test "hook stand-ins: mounted, pushed to, updated and destroyed, sending as the hook would" {
  var b = splash.browser(chart_page).with_hook("chart", chart_stand_in)
  let _ = b.open("/")
  // mounted -> ready -> the server pushes points -> the hook acks them
  assert b.text(".last") == "Js(\"c/ack\", \"[1,2]\")"
  assert b.hook_log == [
    "chart mounted",
    "sent Js(c/ready, )",
    "chart updated",
    "chart got points: [1,2]",
    "sent Js(c/ack, [1,2])",
  ]
  let _ = b.send(splash.Click("hide", ""))
  assert b.hook_log.last() == some("chart destroyed")
  // a hook without a stand-in still has its lifecycle logged
  var plain = splash.browser(chart_page)
  let _ = plain.open("/")
  assert plain.hook_log == ["chart mounted"]
}

fn echo_page(req: http.server.Req): http.Resp {
  let r = splash.answer(req, splash.titled("t"), "<div splash-hook=\"loop\"></div>")
  if splash.event(req) is some(_) { splash.push_event(r, "again", "x") } else { r }
}

test "hook stand-ins that keep sending are stopped" {
  var b = splash.browser(echo_page).with_hook("loop", c => match c {
    splash.Mounted(_) => [("go", "")]
    splash.Pushed(_, _) => [("go", "")]
    _ => []
  })
  let _ = b.open("/")
  assert b.hook_log.contains("stopped: hooks kept sending (8 rounds)")
}

/// A store shared by two "machines": a task holding the states, asked over a channel.
enum Kv { Get(id: str, reply: Chan<int?>), Put(id: str, n: int), Fail(on: bool) }

async fn kv_task(c: Chan<Kv>) {
  var have: {str: int} = {}
  var failing = false
  for m in c {
    match m {
      Get(id, reply) => if failing { reply.close() } else { reply.send(have.get(id)) }
      Put(id, n) => have[id] = n
      Fail(on) => failing = on
    }
  }
}

fn store_down(): int?! = fail("the store is down")

fn kv_store(c: Chan<Kv>): splash.Store<int> = splash.Store {
  load: id => {
    let reply: Chan<int?> = chan()
    c.send(Get(id, reply))
    match reply.recv() {
      some(got) => got
      none => store_down()!
    }
  },
  save: (id, n) => c.send(Put(id, n)),
}

async fn shared_sessions(s: splash.Sessions, c: Chan<Kv>): ()! = splash.run_sessions_with(
  s,
  () => 0,
  (n, e) => (tally_update(n, e), []),
  tally_view,
  10,
  kv_store(c),
)

test "shared sessions: any machine answers with the latest state; a store that's down changes nothing" {
  let c: Chan<Kv> = chan()
  let k = kv_task(c)
  let (a, b) = (splash.sessions().shared(), splash.sessions().shared())
  let ta = shared_sessions(a, c)
  let tb = shared_sessions(b, c)
  assert splash.ask(a, as_session("roamer-12", ADD)) == "n=1"
  assert splash.ask(b, as_session("roamer-12", ADD)) == "n=2"
  assert splash.ask(a, as_session("roamer-12", ADD)) == "n=3"
  assert splash.ask(b, as_session("roamer-12", "")) == "n=3"
  c.send(Fail(true))
  assert splash.ask(a, as_session("roamer-12", ADD)).contains("One moment")
  c.send(Fail(false))
  assert splash.ask(b, as_session("roamer-12", "")) == "n=3"
  for s in [a, b] { s.ch.close() }
  await ta?
  await tb?
  c.close()
  let _ = await any [k]
}
