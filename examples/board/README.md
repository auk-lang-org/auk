# board: a multiplayer kanban board, live

A kanban board for a team, in one Auk file and two small static files. Open a board in two
windows (or two browsers): you see each other's cursors, faces of who's here, cards appearing as
they're typed, and the column a card is being dragged over, from the other window, while it
happens. "Doing" holds at most three cards: drag a fourth over it and it turns red, in your window
and the drag shows in everyone else's.

```sh
cd examples/board
raft install                      # html, http, sup and splash
auk run --live src/main.auk      # PORT=9000 for another port
SPLASH_LOG=debug auk run --live src/main.auk   # everything sent and received, here and in the console
auk test src/main.auk            # two people on a board, driven by selector
```

Open <http://localhost:8080/b/launch> in two windows side by side, then:

- **Move your pointer** over the board: the other window shows your cursor with your name.
- **Name yourself** (top right, Enter or click away): your face and cursor take the name.
- **Add a card** in todo; **drag it** to doing. Watch the other window while you drag.
- **Drag a fourth card to doing**: it glows red, and dropping it there says why it can't.
- **Click a card**: edit its title (Enter saves, Escape closes), write notes (saved when you click
  away), attach files (200 KB at most, with a progress bar), delete it (it asks first). A click
  anywhere outside closes it.
- **Type in the filter**. **Press `?`** for the keys and **Escape** to close anything.
- **History** lists every change, oldest first, and loads more as you scroll. **Flow** charts
  the columns over time.
- **Boards ▾** moves to another board; the home page makes new ones (the address is checked as
  you type).

## Every part of splash, and where it is

| Feature | In this example | Where |
|---|---|---|
| Clicks, `splash-value` | open a card, clear done, menu items | `closed_card`, `column`, `top` |
| Forms, validated as you type | the new-board form: `splash-validate`, `invalid`, `error_for` | `home_view`, `check` |
| Submit | add a card, make a board, attach files | `column`, `home_view`, `open_card` |
| Input with `splash-throttle` | the filter | `board_view` |
| Blur | a card's title and notes, your name | `open_card`, `top` |
| Keys (`splash-keydown`, `splash-keys`) | Enter saves a title, Escape closes it; Enter saves your name | `open_card`, `top` |
| Window keys | `?` help, Escape closes the menu, help and the open card | `top`, `mine_update`, `act` |
| Click away | closes the open card and the menu | `open_card`, `mine_view` |
| Drag and drop | cards between columns: `Enter` and `Leave` paint the column (and tell others who's moving what), `Drop` moves it | `column`, `change` |
| Parts | each card is `card-<id>`; `split` routes its events | `closed_card`, `act`, `card_act` |
| Hooks and `this.send` | `cursors` sends your pointer (throttled to 60 ms); `flow` draws the chart | `static/hooks.js` |
| `splash-ignore` | the chart's canvas | `board_view` |
| Push by topic | each board is `board:<slug>`; the home page hears every board | `look` |
| Diffs | automatic with a hub: a cursor move costs a few hundred bytes | |
| Sessions | each browser's menu and help sheet (a task per browser) | `Mine`, `sessions` |
| Uploads | `splash-max-size`, progress, `uploads`, `oversize` on the server | `open_card`, `card_act` |
| Confirm, disable-with | delete a card, clear done, uploading, making a board | `open_card`, `column`, `home_view` |
| Page-side tabs | Cards, History, Flow: `splash-hide`, `splash-show`, class attributes | `tab` |
| Long lists | the history: `splash-viewport-bottom` and `splash-update="append"` | `board_view`, `respond` |
| Keyed lists | cards, columns, faces, cursors, history rows | throughout |
| Moving between pages | `splash-nav` links on the home page; `redirect` from the menu and after making a board | `home_view`, `respond` |
| Flash | made, deleted, attached, "doing is full" | `respond` |
| Static files | `site.css` and `hooks.js`, linked with `asset` so edits go live | `look`, `handle` |
| Logging | `SPLASH_LOG` | `main` |
| Testing | `browser` with selectors (`click`, `fill`, `submit`, `press`, `find`, `text`) and `play` | the tests |

Presence and cursors aren't a splash feature; they're built from it. Every request carries
the browser's session id, `boards` notes when it last heard from each one, and a browser it hasn't
heard from in 12 s drops out.

## How it's built

```
main ── sup.run (one_for_one: up to 10 restarts in 6 s)
          ├── boards    every board, every person, each browser's filter, open card and history depth
          ├── sessions  a task per browser: its menu and help sheet (Mine)
          ├── hub       pushes to the open windows of a board, and remembers views for diffs
          └── web       serves pages, a task per connection; asks boards (a Chan<Hit>) and the session
```

`web` turns each request into an `Act` (`Add`, `Move`, `Hovering`, `Point`, `Retitle`, …), sends
it to `boards` with the browser's id and the time, and renders what comes back. `respond` takes
the time and the static files' text as arguments, so it needs no effects, and the tests call it
directly with a pretend browser.

The menu is the session's, but the boards in it are shared state the session can't see. So the
session's view leaves a mark (`<!--boards-->`) and the page fills it in.

## Things to try while it runs

| Edit | What happens |
|---|---|
| `WIP = 1` | the next drag over doing turns red in every window; the cards already there stay |
| A color in `static/site.css` | every window restyles at its next refresh; Auk doesn't even reload |
| The chart's colors in `static/hooks.js` | new windows draw with them; scripts aren't live, so open ones keep the old script until reloaded |
| The help text in `mine_view` | reloaded; open the help sheet to see it |
| A field on `World` | only `boards` restarts (the boards start over from `start`); sessions and windows carry on |
| A field on `Mine` | only the session tasks restart: menus and help sheets close; the boards don't notice |
