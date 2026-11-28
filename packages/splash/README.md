# splash

Live pages in the style of Phoenix LiveView. The server renders a view to HTML, and the page keeps
itself current: new state, other visitors' actions and, under `auk run --live`, saved code all show
up in open tabs within a moment. Buttons, forms, inputs and keys send events to the server, and its
answer updates the page at once. Links move between pages without a reload. There's no flash of a
reloading page, and the page is patched node by node, so focus, half-typed input and the scroll
position all survive updates.

**Effects:** `net` (for `serve`). Depends on `http` (0.1.6 or later), `html`, `url`, `hash` and
`encoding`.

```auk
fn view(): str uses time = "<h1>It is {time.now()} ms</h1>"

fn main(): int! uses net, time {
  await splash.serve(8080, splash.titled("clock"), _ => view())?   // open tabs tick along by themselves
  0
}
```

## Events

Mark elements in your view, and handle what comes back:

```html
<button splash-click="like">❤ 3</button>
<button splash-click="delete" splash-value="42">delete</button>
<form splash-submit="sign"><input name="name"><button>sign</button></form>
<input splash-input="search" placeholder="search…">          <!-- as you type, 250 ms after a pause -->
<input splash-input="q" splash-debounce="500">              <!-- …or after 500 ms -->
<select splash-change="sort"><option>new</option><option>old</option></select>
<input type="checkbox" splash-change="done" value="7">      <!-- "7" when checked, "" when not -->
<input splash-blur="nick">                                  <!-- when it loses focus -->
<input splash-focus="nick">                                 <!-- when it gets focus -->
<input splash-input="q" splash-debounce="blur">             <!-- typed text, sent once it loses focus -->
<input splash-keydown="todo" splash-keys="Enter Escape">    <!-- only these keys (all, without splash-keys) -->
<input splash-keyup="chord" splash-keys="Shift">            <!-- a key coming up -->
<article splash-key="CSC380" splash-drag="course" splash-value="CSC380">CSC 380</article>
<section splash-key="q3" splash-drop="term" splash-value="3"></section>
<div splash-window-keydown="close" splash-keys="Escape"></div> <!-- a key anywhere on the page -->
<ul class="menu" splash-click-away="close">…</ul>           <!-- a click anywhere outside it -->
<ul splash-viewport-bottom="more">…</ul>                     <!-- its end scrolled into view -->
<ul splash-viewport-top="older">…</ul>                       <!-- its start scrolled into view -->
<div splash-window-focus="back" splash-window-blur="away"></div> <!-- the window got or lost focus -->
```

```auk
fn handle(req: http.server.Req): http.Resp {
  match splash.event(req) {
    some(splash.Click("like", _)) => likes.send(Like)
    some(splash.Submit("sign", fields)) => book.send(Sign(fields.get("name") else ""))
    some(splash.Input("search", text)) => query.send(text)
    some(splash.Key("todo", "Enter", text)) => todos.send(Add(text))
    some(splash.Enter("term", course, term)) => hints.send(Show(course, term))
    some(splash.Leave("term", _, _)) => hints.send(Clear)
    some(splash.Drop("term", course, term)) => terms.send(Place(course, term))
    some(splash.Key("close", "Escape", _)) => menu.send(Close)
    some(splash.Bottom("more", _)) => feed.send(NextPage)
    some(splash.Top("older", _)) => chat.send(Older)
    some(splash.Focus("nick", _)) => typing.send(Started)
    some(splash.KeyUp("chord", key, _)) => keys.send(Up(key))
    some(_) => {}
    none => if splash.is_visit(req) { count_a_visit() }
  }
  splash.answer(req, splash.titled("my site"), render())   // the new view goes straight back to the page
}
```

Add `http` to your own `[deps]` too, so you can name `http.server.Req`. A dependency's types aren't
visible to its users. Calls on a response read either way: `splash.flash(resp, "Saved")`, or
`resp.flash("Saved")` (auk 1.0.2 and later, where a dot call also finds functions of your direct
dependencies).

While an event is waiting on the server, the element that sent it (button, form, select) has the
class `splash-loading` and `aria-busy="true"`. Clicks and submits on a busy element are ignored, so
a double click counts once. `BASE_CSS` dims busy elements; style `.splash-loading` for a spinner.

A few more attributes shape when and whether an event is sent:

```html
<button splash-click="delete" splash-confirm="Delete this?">delete</button>  <!-- asks first -->
<button splash-click="save" splash-disable-with="Saving…">save</button>      <!-- says so, disabled, until the answer -->
<form splash-submit="pay"><button splash-disable-with="Paying…">pay</button></form>
<input splash-input="q" splash-throttle="300">     <!-- at once, then at most every 300 ms (the last always goes) -->
<div class="menu" splash-click-away="close" splash-value="main">…</div>
<div splash-window-keydown="shortcut" splash-keys="Escape /"></div>
```

- **`splash-confirm="…"`** asks with the browser's `confirm` before a click, submit (on the form
  or its button) or change is sent. Declined, nothing is sent (and a checkbox flips back).
- **`splash-disable-with="…"`** on a button (or on a button in a submitted form) shows that text and
  disables it until the answer is in, then puts back the label the server sends.
- **`splash-throttle="ms"`** sends the first event at once, then at most one per that many ms while
  they keep coming, and always the last one. `splash-debounce` waits for a pause instead. Throttle
  works on `splash-input`, `splash-keydown`, `splash-window-keydown` and on a hook's `this.send`, for
  scroll or pointer positions.
- **`splash-click-away="name"`** sends `Click(name, splash-value)` when a click lands outside the
  element while it's shown. Hide a closed menu (`hidden`) and it stops listening.
- **`splash-window-keydown="name"`** sends `Key(name, key, splash-value)` for a key pressed anywhere
  on the page: Escape to close, `/` to search. With `splash-keys`, only those keys, and they don't
  also do their usual thing. While a field is being typed in, only Escape gets through.

## On the page, without the server

Tabs, menus and accordions don't need a round trip. These attributes act on a click, in the page:

```html
<button splash-toggle="#help">help</button>                 <!-- show or hide #help -->
<div id="help" hidden>…</div>

<button splash-hide=".panel" splash-show="#billing"
        splash-remove-class="active on .tab" splash-add-class="active">Billing</button>

<button splash-toggle-class="open on #nav">☰</button>
```

- `splash-show`, `splash-hide` and `splash-toggle` set, clear or flip `hidden` on every element a
  selector names (`""` for the element itself).
- `splash-add-class`, `splash-remove-class` and `splash-toggle-class` take classes, and
  `on <selector>` for elements other than the clicked one.
- In one click, hides run first, then shows, then toggles, then class removals, additions and
  toggles. So a tab can hide every panel and then show its own.
- What the page changes this way stays changed. A patch keeps it, and so does the self-check, until
  the next click changes it again. Use it for what only this tab cares about. State the server should
  know goes in an event.
- `BASE_CSS` makes `[hidden]` always hidden, even where your CSS sets `display`.
- An element can have these and `splash-click` too: the page changes first, then the event is sent.

A few more, for dialogs and for your own scripts:

```html
<button splash-show="#dialog" splash-focus-on="#dialog input">rename</button>
<div id="dialog" hidden splash-transition="fade" splash-focus-wrap>…</div>

<button splash-set-attr="aria-expanded=true on #menu-button">…</button>
<button splash-remove-attr="disabled on #send">…</button>
<button splash-dispatch="copy on #code" splash-value="npm i">copy</button>
<p splash-mounted="appeared" splash-removed="gone">…</p>
```

- **`splash-transition="name"`** animates an element as it appears and goes: `name-in` while it's
  shown (by `splash-show` or `splash-toggle`, or added by a patch) and `name-out` while it's hidden
  or removed, for as long as its CSS animation or transition runs. A removed element fades as a copy
  where it was, so the patch doesn't wait. `BASE_CSS` has `fade` and `slide` (and respects
  `prefers-reduced-motion`); write `name-in`/`name-out` for your own.
- **`splash-focus-on="selector"`** moves focus there on a click (`""` for the element itself).
- **`splash-focus-wrap`** keeps Tab and Shift+Tab inside the element while focus is in it (a dialog),
  and takes focus when `splash-show` shows it.
- **`splash-set-attr="name=value on selector"`** and **`splash-remove-attr="name on selector"`** set
  or remove an attribute. Like the class attributes, what they set is the page's until the next
  click changes it.
- **`splash-dispatch="event on selector"`** fires a DOM event (it bubbles, `detail` is the
  element's `splash-value`) for your own scripts.
- **`splash-mounted="event"`** fires a DOM event on the element when it appears (at load or in a
  patch), and **`splash-removed="event"`** just before a patch takes it away.

**Security.** Other sites can't send events on a visitor's behalf. Every event must carry the
`x-splash` header: a cross-site form can't set it, and a cross-site `fetch` with it needs a CORS
preflight that this server never grants. `event` also rejects any `Origin` that isn't this host.
Still escape what users typed before showing it (`escape`).

## Pages

A `Page` is everything about a page apart from its view: its title, CSS, links, scripts and refresh
interval. `answer(req, page, view)` is the answer to every request for a live page.

```auk
let CSS = splash.BASE_CSS + r"""
  body { background: #fdf6e3; }
  .like { font-size: 1.2em; }
  """

let look = splash.titled("my site").with_css(CSS)
splash.answer(req, look, view)
```

The stylesheet is live, like the view. Under `auk run --live`, change a color and save, and open
tabs restyle at their next refresh with no reload. Use a raw string (`r"""…"""`) for CSS, so its
braces aren't read as interpolation. `BASE_CSS` gives readable system type, a centered column,
plain buttons and inputs, field errors, flash messages, light and dark mode, and a "reconnecting…"
badge while the server is away. Pass `""` for no CSS at all.

**What goes over the wire.** A visit gets the whole page, client script included (about 40 KB, 15 KB
gzipped). The page's own requests get only what it needs to patch itself: the title and the view
(`<title>…</title><main id="splash">…</main>`), plus the stylesheet and links when they changed. A
refresh whose page already shows all that gets a bare `204`. So a click on a small page costs a few
hundred bytes, and an idle tab almost nothing.

Two more things keep big pages small:

- **Diffs** (with a hub). The hub remembers the last `KEEP_VIEWS` (64) views it saw sent. When a
  page asks from one of them, the answer is only the tags that changed, as replacements in the text
  the page has, plus a checksum. If they'd be more than half the view, the whole view goes instead.
  A click that changes a number on a 60 KB page sends a few hundred bytes. A page that can't apply a
  diff (it doesn't hold that view's text, or the checksum fails) asks again for the whole view.
- **Compression.** `http`'s server gzips text answers of 1 KB or more for browsers that accept it.

## Moving between pages

Links inside an element with `splash-nav` (or with it themselves) move to their page without a
reload, like LiveView's `live_patch`: the page fetches the new URL's view, patches it in, updates
the title and pushes a history entry, so Back and Forward work too, also without reloads.

```html
<nav splash-nav>
  <a href="/">home</a> <a href="/items?sort=new">new items</a>
  <a href="/logout" splash-nav="off">log out</a>              <!-- a plain link -->
</nav>
```

After a move, focus goes to the new page's `autofocus` element, else its first `<h1>`, else
`#splash`, so a screen reader starts reading the new page. The new page starts at the top (or at
its `#anchor`). Back and Forward put each page back where it was scrolled to.

Links to other sites, links opened in a new tab (a modifier key, `target`, `download`) and anchors
on the same page work as usual. On the server, a move is a visit to the new URL (`is_visit` is true,
and `is_nav` tells it apart), so route on `req.path` and `req.query` as you would anyway. Session
state comes along.

After an event, send the page somewhere else with `redirect`:

```auk
some(splash.Submit("new", fields)) => return splash.redirect(req, "/items/{save(fields)}")
```

The page moves there as if a link had been followed. A plain request (no script) gets a `303`.

**Changing the URL without moving.** `patch(req, resp, to)` keeps the page where it is and only
changes its URL (LiveView's `push_patch`): the view in `resp` is what the page shows, a history
entry is pushed, and later requests go to `to`. So filters, sorting and paging can live in the URL,
to be shared and bookmarked, with the handler reading `req.query` as usual:

```auk
some(splash.Change("sort", by)) => return splash.patch(req, splash.answer(req, look, view(by)), "/items?sort={by}")
```

`patch_replace` replaces the current history entry instead (a search box whose every keystroke
shouldn't be a Back step), and a link inside `splash-nav="replace"` moves without adding one.

## Forms: validation and errors

`splash-validate="name"` on a form sends `Validate(name, fields)` as the user types (250 ms after a
pause, or `splash-debounce`), so the view can show errors before the form is sent. `invalid` and
`error_for` render them:

```auk
fn errors(fs: {str: str}): {str: str} =
  if (fs.get("email") else "").contains("@") { {} } else { {"email": "That's not an email"} }

fn form(errs: {str: str}): str = """
  <form splash-submit="join" splash-validate="join">
    <input name="email"{splash.invalid(errs, "email")}>
    {splash.error_for(errs, "email")}
    <button>join</button>
  </form>
  """
```

`invalid` adds `aria-invalid="true"` (red border in `BASE_CSS`) and points `aria-describedby` at
the message; `error_for` is a `<p class="splash-error">`. Fields being typed in aren't touched by
the patch, so errors come and go around them.

A submitted form is cleared once the server answers, unless the new view marks one of its fields
invalid: then what was typed stays, to be fixed. If the server can't be reached, it stays too.

**Only the fields the user has been at.** A `Validate` carries the names of the fields the user has
typed in or left (`fields[splash.USED]`). `used(fields, "email")` asks about one, and
`shown(errs, fields)` keeps only their errors, so a half-filled form doesn't complain about the
fields below. After a `Submit`, every field counts:

```auk
some(splash.Validate("join", fs)) => errs = splash.shown(errors(fs), fs)
```

**After a restart.** When the server comes back after being unreachable (it restarted, and its
state with it), every `splash-validate` form with something typed in sends it again, so the new
server's view catches up with the page. `splash-recover="name"` on any form does the same for a
form without validation, sending `Validate(name, fields)`.

**Flash messages.** `flash(resp, msg)` shows a short message (a toast, `.splash-flash`) on the page
the response reaches, once:

```auk
let resp = splash.answer(req, look, view)
match splash.event(req) {
  some(splash.Submit("save", _)) => splash.flash(resp, "Saved ✓")
  some(splash.Click("delete", _)) => splash.flash(resp, "error", "That one is still in use")
  _ => resp
}
```

`flash(resp, kind, msg)` gives the message a kind: the toast also has the class
`splash-flash-<kind>`, and `BASE_CSS` colors `success`, `warning` and `error`. An `error` is
announced at once (`role="alert"`).

It works on a `redirect` too: the message shows on the page moved to. Messages appear in a live
region (`#splash-flash`, `role="status"`, `aria-live="polite"`) that's on the page from the start, so
screen readers announce them.

## Uploads

A file field in a `splash-submit` form sends its files with the form. `upload` and `uploads` give
them back with their name, media type and bytes:

```html
<form splash-submit="photo"><input type="file" name="pic" accept="image/*"><button>send</button></form>
```

```auk
some(splash.Submit("photo", fields)) => match splash.upload(fields, "pic") {
  some(f) => photos.send(Save(f.name, f.mime, f.bytes))
  none => {}
}
```

With `multiple`, `uploads(fields, "pic")` gives all of them. The field itself holds the files'
names. Files travel base64-encoded (`http` bodies are text), and a request may have at most 16 MB,
so the files of one form can total about 12 MB. The form is busy while its files are read and sent.

**Limits, checked before sending.** `splash-max-size` on the file field or the form (`"5MB"`,
`"500KB"`, `"2MiB"`, or bytes) and the field's `accept` (`.png`, `image/*`, `text/csv`) are checked
in the page. A file that fails says why on its field (`photo.png is 12.0 MB; the limit is 5.0 MB.`),
and nothing is sent. A request can skip the page, so check again on the server. `oversize(fields,
field, max)` names the files over `max` bytes without decoding them:

```html
<form splash-submit="photo" splash-max-size="5MB">
  <input type="file" name="pic" accept="image/*">
  <progress splash-progress></progress>
  <button splash-disable-with="Uploading…">send</button>
</form>
```

```auk
some(splash.Submit("photo", fields)) => if splash.oversize(fields, "pic", 5_000_000).len() > 0 {
  return splash.flash(splash.answer(req, look, view), "error", "That photo is too big")
}
```

**Progress.** While a form's files upload, the form has `splash-progress="0"` to `"100"`, and every
`<progress splash-progress>` inside it shows the same. Both go back to what the server sends once
the answer is in.

**Large files: sent ahead.** With `splash-upload-url` (on the file field or the form), each file
goes to that URL first, as raw bytes in a request of its own (no base64), and the form's `Submit`
carries what the URL answered for each file instead of the bytes. With `splash-chunk="5MB"` a file
goes in pieces of that size, so it can be larger than a request may be. Your upload handler gets
each piece with `chunk(req)`, appends it, and answers the last one with a reference (an id, a URL)
that `refs(fields, field)` gives back in the `Submit`:

```html
<form splash-submit="video" splash-upload-url="/uploads" splash-chunk="5MB">
  <input type="file" name="clip" accept="video/*">
  <progress splash-progress></progress>
  <button splash-upload-cancel type="button">cancel</button> <button>send</button>
</form>
```

```auk
match splash.chunk(req) {                         // before routing pages
  some(c) => {
    append_file("uploads/{c.id}", c.bytes)       // your own storage, `uses fs`
    return http.server.text(200, if splash.last(c) { c.id } else { "" })
  }
  none => {}
}
// later: some(splash.Submit("video", fs)) => for id in splash.refs(fs, "clip") { … }
```

- A piece carries the upload's id (one per file), the file's name, type and size, and its offset.
  Like events, pieces must come from this site (`x-splash: upload`, and the same `Origin`).
- An upload URL on another site (a presigned URL to object storage) gets one plain `PUT` of the
  file, with no splash headers, and the form carries the URL it ended up at (without its query).
  Redirect your own upload URL to a presigned one to keep the address of the bucket off the page.
- **Cancel.** A `splash-upload-cancel` button in the form stops the upload; nothing is sent.
- **Preview.** `<img splash-preview="clip">` shows the image chosen in the field named `clip`
  before anything is sent (and drops its `hidden`).
- **Drop zones.** `splash-drop-files="clip"` on any element makes files dropped on it go into the
  field named `clip`, as if chosen. While files are dragged over it, it has `splash-dropping`
  (`BASE_CSS` outlines it).

## Parts: components with their own state

A part is a piece of the page with its own state, `update` and `view`. Mark it `splash-part="id"`
(or wrap it with `splash.part(id, html)`), and every event from inside it is named `"id/name"`:
a `splash-click="add"` inside part `cart` arrives as `Click("cart/add", …)`. Parts nest
(`"list/7/like"`).

```auk
struct Shop { cart: Cart, search: Search }

fn update(s: Shop, e: splash.Event): Shop = Shop {
  cart: e.route("cart", s.cart, cart_update),          // cart_update sees Click("add", …)
  search: e.route("search", s.search, search_update),
}

fn view(s: Shop): str =
  splash.part("cart", s.cart, cart_view) + splash.part("search", s.search, search_view)
```

- `route(e, id, s, update)` applies `update` only to events from inside part `id`, with the
  part's id taken off the name. If `update` panics, the part keeps its state and the rest of the
  page goes on.
- `part(id, s, view)` renders a part. If `view` panics, the part shows the error in its place.
- For a list of parts, the id says which: `split(e)` gives `("todo-7", Click("done", ""))`, and
  `within(e, id)` gives the event as part `id` sees it.

## Long lists: more as you scroll

`splash-viewport-bottom="name"` sends `Bottom(name, splash-value)` when the end of the element comes
within 300 px of the window's bottom edge (or of its own, when the element scrolls). It's sent once
per arrival, and again only after the element has grown. So a list that has run out stops asking.

`splash-update="append"` (or `"prepend"`) on the list makes the patch add to it instead of replacing
it. Rows the server sends that the page has are patched where they are. New rows go at the end (or
the start). Rows the server no longer sends stay on the page. So the server only has to send the
next page of rows:

```auk
fn update(f: Feed, splash.Bottom("more", _)): Feed = Feed { from: f.upto, upto: f.upto + 30, ..f }

fn view(f: Feed): str = """
  <ul splash-update="append" splash-viewport-bottom="more">
    {f.posts[f.from..f.upto].map(p => "<li splash-key=\"{p.id}\">{splash.escape(p.text)}</li>").join("")}
  </ul>
  """
```

- Rows need a `splash-key` (or `id`); a row without one can't be added, and the console says so.
- **Deleting a row.** Send `removed("li", key)` among the rows (`<li splash-key="7"
  splash-delete></li>`): the page takes its row with that key away.
- **A limit.** `splash-limit="200"` on the list keeps at most that many rows: the oldest go (from
  the start of an append list, the end of a prepend one).
- **Starting over.** A new value of `splash-reset` on the list (a new search: `splash-reset="{q}"`)
  replaces its rows with the ones sent. A new `splash-key` does the same, replacing the list
  element itself.
- **Scrolling up.** `splash-viewport-top="older"` sends `Top(name, splash-value)` when the start
  of the list comes within 300 px (a chat's history), once per arrival, like `Bottom`. A
  `splash-update="prepend"` list that scrolls keeps the rows in view where they were.
- A reload shows only what the view sends. If a reload should show every row so far, send them all
  on a visit (`is_visit`) and only the new ones after a `Bottom`.
- The test `Browser` keeps the rows a list piled up, as the page does, deletions, limit and reset
  included.

## Hooks: your own script on an element

For things the server can't render (a chart, a map, an editor), attach a script to an element with
`splash-hook="name"`, and tell splash to leave its insides alone with `splash-ignore`:

```html
<div splash-hook="chart" splash-ignore data-points="3,1,4,1,5"></div>
```

```js
// static/hooks.js, loaded with  .with_script(splash.asset("hooks.js", text))
splash.hooks.chart = {
  mounted() { this.chart = drawChart(this.el, this.el.dataset.points); },
  updated() { this.chart.update(this.el.dataset.points); },   // the server changed its attributes
  destroyed() { this.chart.dispose(); },
  // this.send("zoom", 3) sends Js("zoom", "3") to the server (named by its parts, like any event)
};
```

**Talking to the server.** A hook can hear from the server without re-reading attributes, and get
an answer to what it sends:

```js
splash.hooks.chart = {
  mounted() {
    this.handleEvent("points", (json) => this.chart.add(JSON.parse(json)));
  },
  async zoom(level) {
    const range = await this.send("zoom", level);   // the server's hook_reply, or null
    this.chart.setRange(range);
  },
};
```

```auk
some(splash.Js("zoom", level)) => {
  let r = splash.answer(req, look, view)
  return splash.hook_reply(splash.push_event(r, "points", new_points_json()), range_for(level))
}
```

- `push_event(resp, name, payload)` sends `payload` (a string: JSON for anything structured) to
  every hook that called `this.handleEvent(name, fn)`, after the view is patched, and fires
  `splash:<name>` on `window` (its `detail` is the payload) for any other script. Call it more
  than once for several; they arrive in order.
- `hook_reply(resp, value)` answers the request: `await this.send(…)` (or `splash.send(…)`) gives
  `value`, and `null` when the answer has none. A throttled send gives `null` at once.

- `mounted` runs when an element with the hook appears (at load, or when a patch adds it),
  `updated` when the server changes its attributes, and `destroyed` when it goes away. Pass data
  in `data-*` attributes.
- `splash-ignore` keeps the patch out of the element's children (its attributes still follow the
  server). Without it, the patch puts back what the server sent.
- From any script, `splash.send(el, name, value)` sends `Js(name, value)`, and `splash.go(url)`
  moves to another page.
- `Page.with_script(src)` loads a script (`defer`) on the page. Unlike stylesheets, scripts
  aren't live: a changed script reaches open pages at their next reload.

## Push

With a hub, open pages don't wait for their next poll. A Server-Sent Events stream tells them to
fetch the moment something changes: after any event, after `splash.changed(hub)` (for changes no
event caused, such as timers or background jobs), and after each `auk run --live` reload.
Polling drops to a 5 s fallback.

```auk
let hub = splash.hub()
// kids: sup.child("hub", () => splash.run_hub(hub)), and a web child serving with serve_live:
fn handle(req: http.server.Req, hub: splash.Hub): http.server.Reply {
  match splash.stream(req, hub) {                 // the pages' push streams
    some(r) => return r
    none => {}
  }
  http.server.Whole(splash.answer(req, splash.titled("my site").with_hub(hub), render()))
}
// await http.server.serve_live("", 8080, req => handle(req, hub))
```

**Topics.** On a busy site, every event telling every page to fetch is wasted work for pages
showing something else. Give each page the topics its view is about, and the hub tells only them:

```auk
let look = splash.titled("board").with_hub(hub).with_topic("board:{id}")
// an event on this page tells the pages about board:{id}; for changes no event caused:
splash.changed(hub, "board:{id}")
```

- A page with no topics hears every change, as before.
- `changed(hub)` with no topic, and `auk run --live` reloads, still reach every page.
- Topics are live. A page that moves to another board (its view now names `board:7`) reopens its
  stream for the new topic.

**Presence.** The hub also knows who is where: `track(hub, topic, key, meta)` says `key` (a user,
a session) is on `topic`, with `meta` (a name, a color, a cursor; JSON for anything structured),
for the next `PRESENCE_TTL` (30 s). Track someone on each of their requests (a page with a hub
asks at least every 5 s) and they stay; `untrack(hub, topic, key)` says they left.
`present(hub, topic)` lists who's there, as `(key, meta)` by key. Arriving, changing `meta`,
leaving and timing out each tell the topic's pages, so a "who's here" list stays current.
`track(hub, topic, key, meta, ttl)` sets another time.

```auk
splash.track(hub, "board:{id}", sid, name)
let here = splash.present(hub, "board:{id}").map((_, name) => "<li>{splash.escape(name)}</li>")
```

**Several machines.** Behind a load balancer, each machine runs its own hub; link them, and a
change or a presence on one reaches the pages on all:

```auk
let hub = splash.hub().with_relay()
let peers = (env.get("SPLASH_PEERS") else "").split(",")     // the other machines' URLs
// kids: sup.child("hub", () => splash.run_hub(hub)),
//       sup.child("relay", () => splash.run_relay(hub, peers, KEY, NODE, started)),
//       (NODE names this machine; started = time.now() in main, so it grows across restarts)
fn handle(req: http.server.Req, hub: splash.Hub): http.server.Reply {
  match splash.relay_in(req, hub, KEY) {          // the other hubs' messages
    some(r) => return http.server.Whole(r)
    none => {}
  }
  …
}
```

- `run_relay` sends what happens on this hub (`changed`, answered events, `track`, `untrack`) to
  every peer, in batches, as a `POST` to `<peer>?splash=relay` signed with HMAC-SHA256 and `KEY`.
  `relay_in` checks the signature, and its hub applies the messages without sending them on, so
  every machine lists all the others (a full mesh).
- **No replays.** Each batch carries the sending machine's name, its epoch (a number that grows
  each time it starts) and a number counting up from 1, all under the signature. A hub takes a
  batch only if it is newer than the last one it took from that machine, so a captured batch
  can't be sent again, even after a restart (`409`).
- Delivery is best effort: a peer that can't be reached misses those messages (its pages still
  poll), and the relay goes on.
- **Sessions.** A session is a task on the machine that started it. Route each browser to one
  machine (by its `splash-sid` cookie), or keep sessions in a shared store with
  `sessions().shared()`: then any machine can answer any browser (see Keeping state across
  restarts).
- What stays on one machine: the views a hub keeps for diffs (a page that moves machines gets a
  whole view once), and `auk run --live` reloads.

Streams need `http.server.serve_live`, which gives each connection a task of its own. The plain
`serve` answers one connection at a time, so a held-open stream would block everyone else. The hub
keeps idle streams alive with a comment every 15 s, and drops a page's stream once its connection
is gone.

## Sessions: a task per browser

State that belongs to one visitor (a cart, a draft, "your clicks") lives in a task of that
visitor's own, LiveView's model. You write it as three functions: where a session starts, how an
event changes it, and how it looks.

```auk
struct Mine { clicks: int }

fn update(m: Mine, splash.Click("mine", _)): Mine = Mine { clicks: m.clicks + 1 }
fn update(m: Mine, _: splash.Event): Mine = m

fn view(m: Mine): str = "<button splash-click=\"mine\">clicked {m.clicks}</button>"

fn main(): int! uses net, time {
  let mine = splash.sessions()
  let kids = [
    sup.child("sessions", () => splash.run_sessions(mine, () => Mine { clicks: 0 }, update, view, 1000)),
    sup.child("web", () => web(mine)),        // its handler: splash.answer(req, look, splash.ask(mine, req))
  ]
  sup.run(kids, sup.one_for_one(10, 60_000))?
  0
}
```

- **Identity.** The server sets the session cookie (`splash-sid`), `HttpOnly` (no script, so no
  XSS, can read it), `SameSite=Lax`, and `Secure` over https (`X-Forwarded-Proto: https`). On a
  first visit the page sends a random nonce (`crypto.randomUUID()`) with its first request, at
  once, and the answer sets the cookie from it. Until then the visit shows a fresh state.
- **Signed cookies.** With a secret (`titled(…).with_secret(KEY)` and
  `sessions().with_secret(KEY)`, the same key, kept the same across restarts: read it from the
  environment), the session id is an HMAC-SHA256 of the nonce, and the cookie is signed. A forged
  or edited cookie is ignored. Read ids with `session_id(req, KEY)`.
- **`ask(sessions, req)`** sends the request's event to its session and returns that session's view.
  It waits at most `ASK_WAIT` (5 s); if the session is being restarted, it returns a short notice
  and the next refresh asks again.
- **`run_sessions(sessions, init, update, view, max)`** runs every session (run it under `sup`). Each
  session is a task with its own heap. A panic in `update` or `view` starts that one session over
  from `init()`, and other visitors don't notice. Past `max` sessions, the least recently used one
  stops.
- **Backpressure.** Each session may have at most `MAX_QUEUE` (16) requests waiting
  (`.with_queue(n)` for another limit). Past that, `ask` answers `BUSY` at once and drops the
  request, and `answer` turns that into a `429` that the page ignores. A page that floods the server
  can't grow its session's queue without bound, and other sessions aren't held up. A real page never
  comes close: it sends one event per element at a time.
- **With `auk run --live`**, changing the session state's shape (say, adding a field to `Mine`)
  restarts only the session tasks; everything else keeps running.
- **`Mount(url, user)`.** A session's first event, before any the page sends: the URL it started
  on and who is logged in ("" for nobody). Load what the session needs there. An `update` with a
  catch-all arm (`_ => s`) ignores it.
- **One per tab.** `sessions().per_tab()` gives each tab a session of its own, as LiveView does.
  A tab keeps its id across reloads (in `sessionStorage`); a duplicated tab starts as a copy.

### Logging in

With a secret, the cookie can also say who is logged in. `login` names them under a new session
id, so an id planted in the browser before the login is worth nothing after it (no session
fixation); the next request starts a new session, which hears `Mount(url, who)`:

```auk
let KEY = env.get("SPLASH_KEY") else ""        // in main, passed down

some(splash.Submit("login", fs)) => if password_ok(fs) {
  return splash.login(splash.redirect(req, "/"), req, KEY, fs.get("name") else "")
}
some(splash.Click("logout", _)) => return splash.logout(splash.redirect(req, "/"), req, KEY)

// a page for members only:
match splash.require(req, KEY, "/login") {
  some(r) => return r
  none => {}
}
let who = splash.user(req, KEY) else ""
```

### Slow work: jobs and loading states

A slow query or a call to another service shouldn't hold up a session's answers. With
`run_sessions_with`, `update` also gives the jobs to start; each runs in a task of its own, and the
session hears `Done(name, value)` when it's over, or `Failed(name, error)`. `Load` holds the state
in between:

```auk
struct Mine { report: splash.Load }

fn update(m: Mine, splash.Click("report", q)): (Mine, [splash.Job]) =
  (Mine { report: splash.Loading }, [splash.job("report", () => run_report(q))])
fn update(m: Mine, e: splash.Event): (Mine, [splash.Job]) =
  (Mine { report: splash.loaded(m.report, e, "report") }, [])

fn view(m: Mine): str = match m.report {
  splash.Idle => "<button splash-click=\"report\">run</button>"
  splash.Loading => "<p aria-busy=\"true\">working…</p>"
  splash.Ready(r) => "<pre>{splash.escape(r)}</pre>"
  splash.Broken(e) => "<p class=\"splash-error\">{splash.escape(e)}</p>"
}

sup.child("sessions", () => splash.run_sessions_with(mine, init, update, view, 1000, splash.no_store()))
```

A job is `() => str!`; its effects are those of the function it's written in. Give the sessions
the hub (`sessions().with_hub(hub)`) and the page shows a job's result the moment it's in;
without one, at its next refresh.

### Keeping state across restarts

The last argument of `run_sessions_with` is a `Store`: `load(id)` gives a session's saved state
(none: start from `init()`), and `save(id, state)` runs after every event. A restart, or a session
stopped for being least recently used, then picks up where it was:

```auk
let store = splash.Store {
  load: id => match fs.read("state/{id}.json") {
    ok(t) => match json.decode(t) {
      ok(m) => some(m)
      err(_) => none
    }
    err(_) => none
  },
  save: (id, m) => {
    let _ = fs.write("state/{id}.json", json.encode(m))
  },
}
```

Ids are letters, digits and `-` (with `per_tab`, a `/` between the browser and its tab). With a
store, use a secret, so the ids stay the same across restarts.

**Several machines, one store.** `sessions().shared()` makes each session load its state from the
store before every request, so whichever machine a browser reaches answers with the latest
state, and no sticky routing is needed. The `splash_pg` package is such a store, in PostgreSQL:

```auk
let db = pg.pool(env.get("DATABASE_URL") else "", 8)?
splash_pg.create_table(db, "splash_sessions")?
let store: splash.Store<Mine> = splash_pg.store(db, "splash_sessions")?
let mine = splash.sessions().with_secret(KEY).shared()
// kids: sup.child("sessions", () => splash.run_sessions_with(mine, init, update, view, 10_000, store))
```

- Nothing stored, or a state that no longer decodes, is a fresh start from `init()`.
- If the store can't be read, the session answers "One moment…" and changes nothing until it
  can, rather than start over and overwrite what's saved.
- Two events for one session on two machines at the same moment: the last to save wins. A tab
  sends one event at a time, and `per_tab` keeps tabs apart.

## Linked stylesheets and static files

```auk
fn read_static(name: str): str? uses fs = match fs.read("static/{name}") {
  ok(text) => some(text)
  err(_) => none
}

fn handle(req: http.server.Req): http.Resp uses fs {
  match splash.static(req, f => read_static(f)) {     // /static/… files
    some(r) => return r
    none => {}
  }
  let look = splash.titled("my site")
    .with_css(splash.BASE_CSS + MINE)
    .with_link(splash.asset("site.css", read_static("site.css") else ""))   // /static/site.css?v=…
    .with_link("https://cdn.example/lib.css")
  splash.answer(req, look, render())
}
```

- **`static(req, read)`** serves `/static/<name>` using your `read` function, so `splash` itself
  never touches the file system and needs no `fs` effect. Unsafe names (`..`, a leading `/`, an
  empty segment) get 403, missing files 404. `read` gives text (CSS, JS, SVG, JSON, HTML).
- **`static_bytes(req, read)`** is the same for files of any kind, with `read` giving bytes:
  images, fonts, PDFs, audio and video, served with their types. `asset_bytes(name, data)` is the
  versioned URL of one.
- **`asset(name, text)`** is the file's URL with a content hash (`?v=…`). Versioned URLs are cached
  for good. Because you build the page on every request, an edited file gets a new URL, and open
  pages switch to it at their next refresh. That's live CSS from a plain `.css` file, without
  `auk run --live` even noticing.
- **Links are live too:** adding, dropping or re-versioning a link reaches open pages without a
  reload.

## Lists that reorder

When a view changes, the page is patched node by node. Children with a `splash-key` (or an `id`)
are matched by key wherever they moved; the rest are matched by position, looking a few nodes ahead
for one that was inserted or removed. Give list items keys:

```auk
"<ul>{items.map(i => "<li splash-key=\"{i.id}\">{splash.escape(i.name)}</li>").join("")}</ul>"
```

Then inserting at the top moves the existing rows instead of rewriting every one, so an input or
an open `<details>` inside a row stays with its row. A dragged card and the quarter under the
pointer need keys too: the patch moves those nodes instead of recreating them, which is what keeps
the gesture going.

## Dragging

`splash-drag` marks the card. `splash-drop` marks a place it can land (a quarter, a column). The
server hears three events, and nothing in between:

- `Enter(name, value, target)` when the pointer moves into a drop target.
- `Leave(name, value, target)` when it moves out.
- `Drop(name, value, target)` when it goes up over one.

`name` is the drop target's `splash-drop` (scoped by `splash-part`, like every other event).
`value` is the card's `splash-value`, or the `splash-drag` attribute when the card has no
`splash-value`. `target` is the drop target's `splash-value`, or its `splash-drop` attribute when
it has no `splash-value`. A course card `splash-drag="course" splash-value="CSC380"` dropped on
`splash-drop="term" splash-value="4"` is `Drop("term", "CSC380", "4")`.

```auk
some(splash.Enter("term", course, term)) => show(course, term)   // green unlocks, red conflicts
some(splash.Leave("term", _, _)) => clear()
some(splash.Drop("term", course, term)) => commit(course, term)  // the card moves on a drop
```

Crossing from one quarter into the next is a leave and then an enter, sent one at a time, so a
slow answer can't land out of order. A press that doesn't move is a click: confirm, undo and
Shift Downstream stay clicks. `splash-debounce` is the pause for typing; a column boundary is
already a single event.

While the pointer is down the client marks the card with `splash-dragging` and the quarter with
`splash-dragover`, and a copy of the card follows the pointer. That copy sits outside the live
tree, so a patch can't drop it. The original stays where it is, dimmed, until the drop. The patch
keeps those two classes and updates everything else the server sent, including the classes that
paint the unlocks and the conflicts. Keyed nodes the gesture is using are patched in place. The
self-check ignores those two classes, the way a text field keeps what you're typing, so a drag
class can't make the page throw `#splash` away and end the gesture.

Style `.splash-dragging` and `.splash-dragover` for instant feedback. The green and the red belong
in the view the server returns for `Enter` and clears for `Leave`. Layout is that view: inline
SVG with coordinates is enough. A wheel-zoom, or any other local behavior, is a `splash-hook`.

`browser` and `play` take the same three events the page sends:

```auk
let moved = [
  splash.Enter("term", "CSC380", "3"),
  splash.Leave("term", "CSC380", "3"),
  splash.Enter("term", "CSC380", "4"),
  splash.Drop("term", "CSC380", "4"),
]
assert splash.play(init, update, view, moved).contains("CSC380")
let _ = b.send(splash.Drop("term", "CSC380", "4"))
```

## Testing

Test a site without a browser or a server. `browser(handler)` sends your handler the requests a
real page would (with a session cookie, the page's fingerprint and splash's headers) and keeps what
the page would show:

```auk
test "liking" {
  var b = splash.browser(req => handle(req))
  assert b.open("/").contains("❤ 0")
  assert b.send(splash.Click("like", "")).contains("❤ 1")
  assert b.flash == "Thanks!"
  assert b.go("/about").contains("<h1>About")      // as a splash-nav link would
  assert b.title == "About"
  let _ = b.refresh()
  assert b.status == 204                           // nothing changed
}
```

`open`, `go`, `send` and `refresh` each return the view (the inside of `#splash`); `b.view`,
`b.title`, `b.url`, `b.flash`, `b.flash_kind` and `b.status` tell the rest. Redirects are followed,
`patch` changes `b.url`, and the browser keeps the session cookie the server sets, as a real one
does (signed cookies, `login` and `logout` work). `b.pushed` is what the last answer sent hooks
(`[(name, payload)]`), and `b.reply` its `hook_reply`. A `splash-update` list keeps the rows it
piled up.

Tests can also use the page the way a user does, by selector, instead of building events by hand.
The browser finds the element, works out the event the page would send (its name inside parts,
its `splash-value`, a form's fields) and sends it:

```auk
test "ordering" {
  var b = splash.browser(handle)
  let _ = b.open("/")
  let _ = b.click("button", "❤")?                  // the first <button> whose text has ❤
  assert b.text("li[splash-key=7] .likes") == "1"
  let _ = b.fill("input[name=q]", "tea")?          // Input, Change or Validate, as the field has
  let _ = b.submit("form.order", {"note": "thanks"})?
  assert b.has(".splash-error") == false
  let _ = b.press("Escape")                        // splash-window-keydown
  let _ = b.click("a", "About")?                   // a splash-nav link moves
}
```

- Selectors: tags, `#id`, `.class`, `[attr]`, `[attr=value]`, and descendants
  (`"form .row input[name=email]"`).
- `find(sel)` and `find(sel, text)` give the matching `html.Element`s (add `html` to your deps to
  look inside them). `has(sel)` says whether any match, and `text(sel)` gives the first one's text.
- `click(sel)` and `click(sel, text)` click the first match. A `splash-click` on it or around it
  sends `Click`, a `splash-change` checkbox or radio sends `Change`, and a link moves (`go` inside
  `splash-nav`, `open` otherwise). Confirmations are accepted.
- `fill(sel, value)`, `submit(sel, fields)` (the form's own fields, with `fields` over them),
  `press(sel, key)`, `press(key)`, `key_up(sel, key)`, `focus(sel)`, `scroll_to_end(sel)`
  (`Bottom`) and `scroll_to_start(sel)` (`Top`).
- Hooks are JavaScript and don't run, but `hook_send(sel, name, value)` sends what the hook on
  that element would with `this.send` and returns the server's `hook_reply`.

**Hooks in tests.** `with_hook(name, react)` gives the browser a stand-in for a hook, in Auk: after
every answer it runs the hook's lifecycle as the page would (`Mounted(el)` when its element
appears, `Updated(el)` when the server changes its attributes, `Destroyed` when it goes, then
`Pushed(event, payload)` for each `push_event`), and sends the events `react` gives as the hook
would with `this.send` (`Js`, named inside its parts). `b.hook_log` says what happened, in order.
This tests the hook's conversation with the server; its JavaScript needs a real browser.

```auk
fn chart(splash.Mounted(_)): [(str, str)] = [("ready", "")]
fn chart(splash.Pushed("points", p)): [(str, str)] = [("ack", p)]
fn chart(_: splash.HookCall): [(str, str)] = []

test "the chart gets its points" {
  var b = splash.browser(handle).with_hook("chart", chart)
  let _ = b.open("/")
  assert b.hook_log == ["chart mounted", "sent Js(ready, )", "chart got points: [1,2]", "sent Js(ack, [1,2])"]
}
```

A stand-in that keeps answering the server's pushes with more sends is stopped after 8 rounds,
with a line in the log.
- Each returns the new view, or an error when nothing matches or the element sends nothing. Use
  `?` in the test.
`with_session(sid)` gives another visitor, and `with_tab(id)` another tab of the same one. A handler for `serve_live` returns a `Reply`, so test
the function that makes its `http.Resp`.

For a session's three functions, `play(init, update, view, events)` is the view after `events`:

```auk
assert splash.play(() => Mine { clicks: 0 }, update, view, [splash.Click("mine", ""), splash.Click("mine", "")]) ==
  "<button splash-click=\"mine\">clicked 2</button>"
```

`form(e)` is the body a page sends for event `e` (for building requests by hand), and
`attach(fields, field, files)` puts `Upload`s into a `Submit`'s fields.

## Logging

When a page and the server disagree, turn on logging and watch both sides:

```auk
let log = splash.log_level(env.get("SPLASH_LOG") else "")    // "info" or "debug"
let hub = splash.hub().with_log(log)
let mine = splash.sessions().with_log(log)
let look = splash.titled("my site").with_hub(hub).with_log(log)
```

- **Server (stderr):** at `Info`, every visit, move, event and change shown, as in
  `75bbccf2#4 POST / event Submit("sign", {"name": "Ann"}) -> 200 view 1318231027-3710048048`, plus
  pages joining and leaving the hub and sessions starting and stopping. At `Debug`, also every
  refresh (including the empty `204` answers) and every push.
- **Browser (console):** the page logs at the same level. A visitor can change their own page's
  level with `splash.log("debug")` in the console, and it's remembered for that browser. You see
  every request with its number (`#4 -> event {...}`), every answer and what it did (`#4 <- 200 in
  5 ms (412 bytes): view …, 3 change(s)`, or `dropped: a newer answer is on the page`), each push,
  hooks mounting and leaving, and at `Debug` the list of changes the patch made, such as
  `text #splash > p > button[splash-click=like]: "❤ 0" -> "❤ 1"`.
- **Matching the two:** the console's "started" line names the session (`75bbccf2`); that tab's
  request `#4` is `75bbccf2#4` in the server log.

**Self-check.** After every patch, the page compares itself with the server's view, skipping what the
page owns: the insides of `splash-ignore` elements, the rows of `splash-update` lists, the classes
it sets for a moment (`splash-dragging`, `splash-dragover`, `splash-loading`, `splash-dropping`,
a transition's `name-in`/`name-out`), what `splash-show`/`hide`/`toggle`, the class attributes
and `splash-set-attr`/`remove-attr` changed, an image's preview, a `splash-disable-with` button
while it waits, upload progress, and the `tabindex` that lets a heading take focus.
If they differ, which would be a bug in the patcher, it logs a warning naming the first difference
(always, at any level) and replaces the live element with the server's version, so the page doesn't
stay wrong. During a drag that replacement would end the gesture, so the warning is logged and the
tree stays until the pointer is up.

## How it works
- **Refreshes.** Every `every` ms the page fetches its own URL in the background, sending
  `x-splash: poll` and a fingerprint of what it shows (its head and its view). Every request also
  carries the page's nonce (`x-splash-nonce`) and its tab's id (`x-splash-tab`). If nothing changed,
  the server answers `204` with no body; otherwise it sends the title and view (and the head, if
  that changed), and the client patches `#splash` in place.
- **Events.** A click, submit, input, change, blur, key, drag (enter, leave, drop), bottom or script
  event is a form-encoded `POST` to the same URL with `x-splash: event`. The response is patched in
  the same way, without waiting for the next refresh. A form with files is sent with
  `XMLHttpRequest`, for its upload progress.
- **Diffs.** A page keeps the text of its last few views, by fingerprint. A request from one of them
  says so (`x-splash-text: 1`). If the hub still has that view, the answer is `x-splash-diff: 1`,
  with the title in `x-splash-title` and a body of replacements (`check;at,cut,len;…`, then their
  text) in the page's UTF-16 units. The page applies them to the view the request was sent from,
  checks the FNV-1a of the result, and patches as usual.
- **Moves.** A `splash-nav` link pushes the new URL onto the history and fetches it with
  `x-splash: nav`; Back and Forward do the same without pushing. A `redirect` answers an event with
  `x-splash-goto`, and the page moves there. A `patch` is `x-splash-patch` (and
  `x-splash-replace`): the page changes its URL and patches in the view it got.
- **Pushes and replies.** `x-splash-push` holds the pushed events (form-encoded, in order) and
  `x-splash-reply` a hook's answer.
- **Ordering.** Every request is numbered. An answer older than the one already on the page is
  dropped, and so is one to a request sent before the latest event or move, so a slow refresh can't
  undo a click or briefly show the old state.
- **Patching.** The client walks the old and new live element together, changing only the text,
  attributes and nodes that differ. An input being typed in is never replaced, so it keeps its
  focus, cursor and text. A card being dragged, and the quarter it is over, are patched in place.
- **Event fields show the server's state.** A field with `splash-change` or `splash-input` also
  gets its live state set (`selectedIndex`, `checked`, `value`), not just its attributes.
  Browsers stop applying `selected` to an option once the user has picked it, so without this a
  dropdown could stay stuck on an old choice. A dropdown, checkbox or radio always follows the
  server: its choice was sent the moment it was made, and it keeps focus long after. A text field
  is spared only while it's being typed in (focused, in a focused window). Plain form fields, such
  as an unsent draft, are left alone.
- **What the page owns.** Classes and attributes the page sets itself are kept through patches.
  These are a drag's classes, `splash-loading`, `aria-busy`, what `splash-show`, `splash-hide`,
  `splash-toggle` and the class attributes changed, a `splash-disable-with` button (its text and
  `disabled`), and upload progress. The server's own classes on the same elements still patch.
- **Hidden tabs** don't poll; they catch up as soon as they're visible again.
- **Server unreachable** (for example, while it restarts): `<html>` gets the class
  `splash-offline` and polling backs off up to 5 s. `BASE_CSS` shows "reconnecting…". The last
  view stays on screen.

Without a hub that's all polling. With one (see Push), pages also listen on a stream (for their
topics, `?splash=events&topics=…`) and fetch the moment the hub says so, and answers can be diffs.

## API
- **Events.** `enum Event { Click(name, value), Submit(name, fields), Input(name, value), Change(name, value), Validate(name, fields), Blur(name, value), Key(name, key, value), Enter(name, value, target), Leave(name, value, target), Drop(name, value, target), Bottom(name, value), Js(name, value), Top(name, value), Focus(name, value), KeyUp(name, key, value), Mount(url, user), Done(name, value), Failed(name, error) }`: something the user did (see Events, Forms, Dragging, Long lists, Hooks), or, for the last three, something the server made (a session starting, a job ending). `event` never reads those three from a request.
  - `event(req): Event?`: the event a request carries, if any. Events from another origin are `none`.
  - `is_poll(req)`: an open page refreshing itself. `is_nav(req)`: a page moving here. `is_visit(req)`: not a refresh, not an event (a move is a visit). Do a visit's side effects only for visits.
  - `event_name(e)`: the name an event carries.
- **Pages.** `struct Page`, built with `titled(title)` (`BASE_CSS`, no links, scripts or topics, `EVERY` ms) and `.with_css(css)`, `.with_link(href)`, `.with_script(src)`, `.with_every(ms)`, `.with_hub(h)`, `.with_topics(ts)`, `.with_topic(t)`, `.with_log(level)`, `.with_secret(key)`.
  - `answer(req, page, view): http.Resp`: the answer to any request for a live page.
  - `render(page, view): str`: the whole HTML page.
  - `serve(port, page, view: (http.server.Req) => str): ()!`: serves live pages on `port` forever with `answer`. Handle `event(req)` inside `view`. Run it under `sup` to restart it if it crashes.
  - `script(every): str`: just the client, for a page you build yourself (its live element needs `id="splash"`).
  - `BASE_CSS`, `EVERY` (500 ms), `HEADER` (`x-splash`).
- **Moving and messages.** `redirect(req, to)`, `patch(req, resp, to)`, `patch_replace(req, resp, to)`, `flash(resp, msg)`, `flash(resp, kind, msg)`, all `http.Resp` (see Moving between pages, Forms).
- **Hooks.** `push_event(resp, name, payload)`, `hook_reply(resp, value)`.
- **Forms.** `invalid(errors, field): str`, `error_for(errors, field): str`, `used(fields, field): bool`, `shown(errors, fields)`, `USED`. Uploads: `struct Upload { name, mime, bytes }`, `upload(fields, field): Upload?`, `uploads(fields, field): [Upload]`, `oversize(fields, field, max): [str]`; sent ahead: `struct Chunk { id, name, mime, offset, total, bytes }`, `chunk(req): Chunk?`, `last(c)`, `refs(fields, field): [str]`.
- **Lists.** `removed(tag, key): str`.
- **Parts.** `part(id, html)`, `part(id, s, view)`, `route(e, id, s, update)`, `within(e, id): Event?`, `split(e): (str, Event)?`.
- **Push.** `struct Hub`, `hub()`, `.with_relay()`, `run_hub(h): ()!`, `run_relay(h, peers, key, node, epoch): ()!`, `relay_in(req, h, key): http.Resp?`, `RELAY`, `changed(h)`, `changed(h, topic)`, `stream(req, h): http.server.Reply?`, `KEEP_VIEWS` (64). Presence: `track(h, topic, key, meta)`, `track(h, topic, key, meta, ttl)`, `untrack(h, topic, key)`, `present(h, topic): [(str, str)]`, `PRESENCE_TTL` (30 000 ms).
- **Sessions.** `sessions(): Sessions`, `.with_queue(n)`, `.with_secret(key)`, `.per_tab()`, `.with_hub(h)`, `.shared()`, `run_sessions<S>(s, init, update, view, max): ()!`, `run_sessions_with<S>(s, init, update: (S, Event) => (S, [Job]), view, max, store: Store<S>): ()!`, `ask(s, req): str`, `session_id(req): str?`, `session_id(req, key): str?`, `SESSION_COOKIE`, `NONCE`, `TAB`, `ASK_WAIT`, `MAX_QUEUE` (16), `BUSY`. Jobs: `struct Job { name, run }`, `job(name, run)`, `enum Load { Idle, Loading, Ready(value), Broken(error) }`, `loaded(l, e, name)`. Stores: `struct Store<S> { load, save }`, `no_store()`.
- **Logging in.** `login(resp, req, key, who)`, `logout(resp, req, key)`, `user(req, key): str?`, `require(req, key, to): http.Resp?`.
- **Static files.** `static(req, read: (str) => str?): http.Resp?`, `static_bytes(req, read: (str) => [int]?): http.Resp?`, `asset(name, text): str`, `asset_bytes(name, data): str`, `STATIC` (`/static/`).
- **Testing.** `struct Browser`, `browser(handler)`, `.with_session(sid)`, `.with_tab(id)`, `.open(url)`, `.go(url)`, `.send(e)`, `.refresh()`; by selector: `.find(sel)`, `.find(sel, text)`, `.has(sel)`, `.text(sel)`, `.click(sel)`, `.click(sel, text)`, `.fill(sel, value)`, `.submit(sel, fields)`, `.press(sel, key)`, `.press(key)`, `.key_up(sel, key)`, `.focus(sel)`, `.scroll_to_end(sel)`, `.scroll_to_start(sel)`, `.hook_send(sel, name, value)`, `.with_hook(name, react)` with `enum HookCall { Mounted(el), Updated(el), Destroyed, Pushed(event, payload) }`; fields `pushed`, `reply`, `flash_kind`, `hook_log`; `play(init, update, view, events)`; `form(e): str`; `attach(fields, field, files)`.
- **Logging.** `enum Log { Quiet, Info, Debug }`, `log_level(name): Log`, and `with_log(level)` on a `Page`, a `Hub` and `Sessions`.
- `escape(s: str): str`: HTML-escapes `& < > " '`. Put anything a user typed through this.

**From 0.9:** `Event` has six new variants (`Top`, `Focus`, `KeyUp`, `Mount`, `Done`, `Failed`),
so an exhaustive `match` needs arms for them (or `_`). A session now hears `Mount` first: an
`update` that does something for every event should skip it. The server sets the session cookie
(`HttpOnly`) from the page's nonce, instead of the page's script: nothing to change, but no script
can read `splash-sid` any more. The page's first refresh goes at once. The test `Browser` keeps the
rows `splash-update` lists piled up, so a test counting rows after `scroll_to_end` sees them all.
`Sessions` and `Page` have new fields: build them with `sessions()` and `titled`. Needs `http`
0.1.6.

**From 0.8:** `Event` has a new variant, `Bottom`, so an exhaustive `match` on it needs an arm (or
`_`). `Page` has a new field, `topics`: build pages with `titled`, not a struct literal. `BASE_CSS`
now makes `[hidden]` always hidden.

**From 0.6:** `page`, `page_every`, `styled`, `styled_every`, `reply`, `reply_styled` and `respond`
are gone. Use `titled(title)` with `.with_css`/`.with_every`, and `answer`/`render`. `serve` takes a
`Page` instead of a title.

See [`examples/board`](../../examples/board), a multiplayer kanban board with live cursors and
presence, for every feature of `splash` together with `sup` and `auk run --live`, and
[`examples/live-site`](../../examples/live-site) for a smaller seabird log.
