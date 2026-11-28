# live-site: a seabird log, live

A shared log of seabird sightings on three colonies (Skomer, Farne and Lunga), built with
[`splash`](../../packages/splash) and meant to be edited while it runs. Post a puffin on Skomer and
every tab showing Skomer has it at once, while tabs on Farne and Lunga don't even wake up.

```sh
cd examples/live-site
raft install                      # hash, html, http, sup and splash
auk run --live src/main.auk      # PORT=9000 to pick another port
SPLASH_LOG=debug auk run --live src/main.auk   # log everything sent and received (also in the browser console)
auk test src/main.auk            # the site driven by a pretend browser
```

Open <http://localhost:8080>, then two tabs on Skomer and one on Farne.

## What's on a colony page

| You do | What splash does | Where |
|---|---|---|
| Post a sighting | `splash-submit`, checked as you type (`splash-validate`), the button says "Posting…" until the answer (`splash-disable-with`), and a flash says it's logged | `colony_view`, `check` |
| Watch another tab | only tabs on the same colony fetch: each colony page is about its own topic (`with_topic("colony:skomer")`); the home page has no topic, so it hears every colony | `look` |
| Type in the filter | sends at once, then at most every 300 ms while you type (`splash-throttle`); your filter is yours | `Filter`, `Prefs` |
| Delete your sighting | asks first (`splash-confirm`); only the browser that posted it gets the button | `sighting` |
| Switch tabs, open a guide entry | no trip to the server: `splash-hide`/`splash-show` and the class attributes, `splash-toggle`; a refresh keeps the tab you chose | `tab`, `guide` |
| Scroll the old log | its end coming into view sends `Bottom`; the server sends only the next 25 rows and the list keeps the rest (`splash-update="append"`) | `archived`, `respond` |
| Import a CSV | `.csv`/`.txt` up to 20 KB, checked in the page before anything is sent, with a progress bar; checked again on the server (`oversize`) | `parse_import`, `act` |
| Open the Colonies menu | per visitor (a session); while open, a click elsewhere (`splash-click-away`) or Escape (`splash-window-keydown`) closes it; a colony in it moves there (`redirect`), and focus lands on the new page's heading | `menu`, `mine_update` |
| Tick a species | your own list, in your session | `tick` |

Answers from a page on the hub are diffs against what it shows, so a new sighting costs a few
hundred bytes, and pages are gzipped.

Try a CSV like this:

```
bird,count,note
puffin,5,by the hut
fulmar,2
```

## How it's built

```
main ── sup.run (one_for_one: up to 10 restarts in 6 s)
          ├── colonies  owns the shared log (struct Log), and each browser's filter and old-log depth (Prefs)
          ├── sessions  a task per browser (splash.run_sessions), each holding a Mine: the menu, the species list
          ├── hub       pushes to open pages by topic (Server-Sent Events) and remembers recent views for diffs
          └── web       serves pages, a task per connection; asks colonies (over a Chan<Hit>) and the visitor's session
```

Tasks share nothing. For each request, `web` sends a `Hit` saying what it did (an `Act`: a `Look`,
a `Post`, a `Remove`, an `Import`, `More` rows of the old log, or a `Filter`) with the colony and
the browser's session id, and `colonies` answers with what the page should show. The old log needs
no storage: `archived` makes row `i` of a colony the same way every time.

`respond` builds the answer from a request without touching the file system, so the test drives
the whole site with `splash.browser` and selectors: it fills in the form, submits it, deletes, filters,
scrolls the old log, opens the menu, presses Escape and moves to Lunga.

## Things to try

Edit `src/main.auk` with the site open and save, and watch the page (and the terminal).

| Edit | What happens | What survives |
|---|---|---|
| Change the text in `home_view` or `colony_view` | `[live] reloaded in … ms`; open tabs show it at once | everything: the log, menus, your filter |
| Change a field guide entry (`guide(…)`) | reloaded; open tabs show it, and an entry you opened stays open | everything |
| Change a color in `CSS` | reloaded; open tabs restyle without a reload | everything, including whatever you were typing |
| Edit `static/site.css` | no Auk reload at all: the page links `site.css?v=<content hash>`, the next refresh sees a new hash, and the open page swaps the link | everything |
| Change `PAGE` to 10 | reloaded; the old log grows 10 rows at a time from the next scroll | everything |
| Make a type error (`fn title(c: str): str = 5`) | the error is printed and nothing is reloaded | everything: the old code keeps serving |
| Visit `/boom` | the request panics; only its own connection drops (each connection is a task) | everything; nothing restarts |
| Add a field to `Log` (`since: int`, and `since: 0` in `colonies`) | `` `Log` changed shape: stopped 1 task(s) that use it ``; `sup` restarts `colonies` on the new code | the sessions, the hub, open pages; the log starts over from the seed |
| Add a field to `Mine` (`since: int`, and `since: 0` in `mine_start`) | `` `Mine` changed shape and `main`'s side of the program uses it: restarting the program `` | nothing: `main` hands `mine_start` to the sessions, so the whole program starts again |
| Stop the program (or crash `main`) | `[live] the program exited …; waiting for a change` | the next save starts it again |

## Why each edit does what it does

- **Function bodies** are swapped in place. Every call to a user function goes through a table
  that a reload repoints, so the next call runs the new code. Data in memory is untouched.
- **A type's shape** can't change under data that already has the old shape. Each task has its
  own heap, so only the tasks that can hold the type have to go. `auk run --live` works out which
  ones those are from the compiled code, stops them, and lets their supervisor start them fresh.
- **`main`'s own types**, and types `main`'s side of the program reaches, would mean changing data
  on the main thread, so the program restarts instead.
