/// The sessions' insides (internal): a task per session, the loop that routes requests to them,
/// and jobs.

/// A request on its way to its session: its event (none: just show), where to answer (none: a
/// job's result, which nobody waits for), and where and as whom the session would start.
pub struct Route { sid: str, event: splash.Event?, reply: Chan<str>?, url: str, user: str }

/// What the sessions' task hears: a request, or a session saying it answered one.
pub enum Msg { Ask(r: Route), Done(sid: str) }

/// Close session `id`'s channel and wait for its task to finish.
pub fn stop(chans: var {str: Chan<Route>}, tasks: var {str: Task<()>}, id: str) {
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

pub async fn session<S>(
  id: str,
  asks: Chan<Route>,
  done: Chan<Msg>,
  init: () => S,
  update: (S, splash.Event) => (S, [splash.Job]),
  view: (S) => str,
  store: splash.Store<S>,
  hub: splash.Hub?,
  shared: bool,
  url: str,
  who: str,
) {
  let load = store.load
  let save = store.save
  // `fresh`: the state is what the store has (or the store has none): only then may it be saved
  var fresh = true
  var state = match catch load(id) {
    ok(some(st)) => st
    ok(none) => init()
    err(x) => {
      eprint("splash: a session's store failed to load ({x})")
      fresh = false
      init()
    }
  }
  var jobs: [Task<()>] = []
  var first = some(splash.Mount(url, who))
  loop {
    let (ev, a) = match first {
      some(m) => (some(m), none)
      none => match asks.recv() {
        some(r) => (r.event, some(r))
        none => break
      }
    }
    first = none
    // shared: what another machine saved since comes first
    if shared || !fresh {
      match catch load(id) {
        ok(some(st)) => {
          state = st
          fresh = true
        }
        // the store is the truth: nothing there (or nothing that decodes) is a fresh start
        ok(none) => {
          if shared { state = init() }
          fresh = true
        }
        err(x) => {
          eprint("splash: a session's store failed to load ({x}); this request changes nothing")
          fresh = false
        }
      }
    }
    if !fresh {
      match a {
        some(r) => match r.reply {
          some(c) => {
            c.send("<p class=\"splash-error\">One moment…</p>")
            let _ = catch done.send(Done(r.sid))
          }
          none => {}
        }
        none => {}
      }
      continue
    }
    match ev {
      some(e) => match catch update(state, e) {
        ok((next, more)) => {
          state = next
          jobs = jobs.filter(t => !t.done())
          for j in more {
            jobs.push(work(j, id, asks, hub))
          }
          match catch save(id, state) {
            ok(_) => {}
            err(x) => eprint("splash: a session's store failed to save ({x})")
          }
        }
        err(x) => {
          eprint("splash: a session's update panicked ({x}); it starts over")
          state = init()
        }
      }
      none => {}
    }
    match a {
      some(r) => match r.reply {
        some(c) => {
          c.send(catch view(state) else e => problem(e))
          let _ = catch done.send(Done(r.sid))
        }
        none => {}
      }
      none => {}
    }
  }
  for t in jobs { t.cancel() }
}

/// Runs job `j`, then hands its result to session `id` (and tells the hub, if there is one).
pub async fn work(j: splash.Job, id: str, asks: Chan<Route>, hub: splash.Hub?) {
  let run = j.run
  let e = match catch run() {
    ok(v) => splash.Done(j.name, v)
    err(x) => splash.Failed(j.name, "{x}")
  }
  let _ = catch asks.send(Route { sid: id, event: some(e), reply: none, url: "", user: "" })
  match hub {
    some(h) => splash.changed(h)
    none => {}
  }
}

pub fn problem(e: Err): str = "<p class=\"splash-error\">{splash.escape("{e}")}</p>"

/// The sessions' loop (`splash.run_sessions_with`).
pub fn run<S>(
  s: splash.Sessions,
  init: () => S,
  update: (S, splash.Event) => (S, [splash.Job]),
  view: (S) => str,
  max: int,
  store: splash.Store<S>,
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
      match r.reply {
        some(c) => c.send(catch view(init()) else e => problem(e))
        none => {}
      }
      continue
    }
    if !chans.contains(r.sid) {
      while recent.len() > 0 && recent.len() >= max {
        let old = recent.remove(0)
        stop(&chans, &tasks, old)
        let _ = waiting.remove(old)
        splash.logs.say(
          s.log,
          splash.Info,
          "sessions: stopped {splash.logs.short_id(old)}, the least recently used ({chans.len()} live)",
        )
      }
      let c: Chan<Route> = chan()
      chans[r.sid] = c
      tasks[r.sid] = session(
        r.sid,
        c,
        s.ch,
        init,
        update,
        view,
        store,
        s.hub,
        s.shared,
        r.url,
        r.user,
      )
      splash.logs.say(
        s.log,
        splash.Info,
        "sessions: started {splash.logs.short_id(r.sid)} ({chans.len()} live)",
      )
    }
    let n = waiting.get(r.sid) else 0
    if n >= s.queue {
      splash.logs.say(
        s.log,
        splash.Info,
        "sessions: {splash.logs.short_id(r.sid)} has {n} requests waiting; answering busy",
      )
      match r.reply {
        some(c) => c.send(splash.BUSY)
        none => {}
      }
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
