/// Hook stand-ins for the test browser (internal): a hook's lifecycle after each answer, as the page
/// runs it, for `splash.Browser.with_hook`.

/// The hooks of the view, as the page tells them apart: by name and `id` (or `splash-key`, or
/// their order among hooks of that name).
pub fn hook_spots(b: splash.Browser): [(str, splash.select.Spot)] {
  var count: {str: int} = {}
  var out: [(str, splash.select.Spot)] = []
  for spot in splash.select.spots_of(b.view) {
    let name = html.attr(spot.el, "splash-hook") else continue
    let n = count.get(name) else 0
    count[name] = n + 1
    let who = html.attr(spot.el, "id") else html.attr(spot.el, "splash-key") else "#{n}"
    out.push(("{name} {who}", spot))
  }
  out
}

pub fn attrs_text(e: html.Element): str {
  var out = ""
  for k, v in e.attrs { out += k + "=" + v + "\n" }
  out
}

/// Runs the hooks' lifecycle after an answer, as the page does after patching: `splash.Destroyed` for
/// those gone, `splash.Mounted` for new ones, `splash.Updated` for those whose attributes changed, then the
/// answer's pushes; then sends what the stand-ins asked to. Each step goes in `b.hook_log`.
pub fn run_hooks(b: var splash.Browser) {
  let now = hook_spots(b)
  var sends: [(splash.select.Spot?, str, str)] = []
  let gone = b.mounted.keys().filter(k => !now.any((x, _) => x == k))
  for k in gone {
    let name = k.split(" ").first() else k
    b.hook_log.push("{name} destroyed")
    let _ = b.mounted.remove(k)
    match b.hooks.get(name) {
      some(react) => for (n, v) in react(splash.Destroyed) { sends.push((none, n, v)) }
      none => {}
    }
  }
  for (k, spot) in now {
    let name = html.attr(spot.el, "splash-hook") else ""
    let text = attrs_text(spot.el)
    let call = match b.mounted.get(k) {
      none => some(splash.Mounted(spot.el))
      some(was) => if was != text { some(splash.Updated(spot.el)) } else { none }
    }
    b.mounted[k] = text
    match call {
      some(c) => {
        b.hook_log.push(if c is splash.Mounted(_) { "{name} mounted" } else { "{name} updated" })
        match b.hooks.get(name) {
          some(react) => for (n, v) in react(c) { sends.push((some(spot), n, v)) }
          none => {}
        }
      }
      none => {}
    }
  }
  for (ev, payload) in b.pushed {
    for (_, spot) in now {
      let name = html.attr(spot.el, "splash-hook") else ""
      match b.hooks.get(name) {
        some(react) => {
          b.hook_log.push("{name} got {ev}: {payload}")
          for (n, v) in react(splash.Pushed(ev, payload)) { sends.push((some(spot), n, v)) }
        }
        none => {}
      }
    }
  }
  if sends.len() == 0 { return }
  if b.depth >= 8 {
    b.hook_log.push("stopped: hooks kept sending (8 rounds)")
    return
  }
  b.depth += 1
  for (spot, n, v) in sends {
    let name = match spot {
      some(sp) => splash.select.scoped_name(sp, n)
      none => n
    }
    b.hook_log.push("sent Js({name}, {v})")
    let _ = splash.send(&b, splash.Js(name, v))
  }
  b.depth -= 1
}
