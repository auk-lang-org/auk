/// Selectors for the test browser (internal): finding elements of a view by a CSS-like selector, and
/// what the page would name and send for them.

/// One step of a selector: `tag#id.class[attr][attr=value]`, any part left out.
pub struct Simple { tag: str, id: str, classes: [str], attrs: [(str, str?)] }

/// An element of the view, and the elements it is inside (outermost first).
pub struct Spot { el: html.Element, up: [html.Element] }

/// `sel` as steps, outermost first: `"form .row input[name=email]"`. Steps are matched as
/// descendants, as in CSS; no other combinators or pseudo-classes.
pub fn selector(sel: str): [Simple] = sel.split().map(simple)

pub fn simple(s: str): Simple {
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

pub fn fits(e: html.Element, s: Simple): bool {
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
pub fn fits_all(spot: Spot, steps: [Simple]): bool {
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

pub fn walk(e: html.Element, up: [html.Element], out: var [Spot]) {
  let inside = up + [e]
  for c in html.elements(e) {
    out.push(Spot { el: c, up: inside })
    walk(c, inside, &out)
  }
}

/// The innermost of `spot`'s element and the elements it's inside that has attribute `a`, with
/// the elements that one is inside.
pub fn closest(spot: Spot, a: str): Spot? {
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
pub fn scoped_name(spot: Spot, name: str): str {
  var ids: [str] = []
  for e in spot.up + [spot.el] {
    match html.attr(e, "splash-part") {
      some(id) => ids.push(id)
      none => {}
    }
  }
  (ids + [name]).join("/")
}

pub fn keys_allow(e: html.Element, key: str): bool = match html.attr(e, "splash-keys") {
  some(ks) => ks.split().contains(key)
  none => true
}

/// A form's fields as its view sets them: named inputs (checked boxes only; not buttons or
/// files), textareas, and selects (the `selected` option, else the first).
pub fn fields_of(f: html.Element): {str: str} {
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

/// Every element of a view, in document order.
pub fn spots_of(view: str): [Spot] {
  let root = html.parse("<main id=\"splash\">" + view + "</main>") else return []
  var out: [Spot] = []
  walk(root, [], &out)
  out
}
