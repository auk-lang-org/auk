/// Growing lists in the test browser (internal): the rows a `splash-update` list piles up, as the
/// page's patch keeps them, and views written back as HTML.

/// The view a page shows after patching `old` with `new`: `new`, except that each
/// `splash-update="append"` (or `"prepend"`) list keeps its rows, as the page's patch does.
pub fn grown(old: str, new: str): str {
  if old == "" || !new.contains("splash-update") { return new }
  let a = html.parse("<main id=\"splash\">" + old + "</main>") else return new
  let b = html.parse("<main id=\"splash\">" + new + "</main>") else return new
  var lists: {str: html.Element} = {}
  var n = 0
  collect_lists(a, &lists, &n)
  if lists.len() == 0 { return new }
  var m = 0
  let merged = merge_lists(b, lists, &m)
  merged.children.map(c => outer(c)).join("")
}

pub fn grows(e: html.Element): str? = match html.attr(e, "splash-update") {
  some("append") => some("append")
  some("prepend") => some("prepend")
  _ => none
}

pub fn list_key(e: html.Element, n: int): str =
  html.attr(e, "splash-key") else html.attr(e, "id") else "#{n}"

pub fn collect_lists(e: html.Element, out: var {str: html.Element}, n: var int) {
  for c in html.elements(e) {
    if grows(c) is some(_) {
      out[list_key(c, n)] = c
      n += 1
    } else {
      collect_lists(c, &out, &n)
    }
  }
}

pub fn row_key(n: html.Node): str? = match n {
  Elem(e) => match html.attr(e, "splash-key") {
    some(k) => some(k)
    none => html.attr(e, "id")
  }
  Text(_) => none
}

pub fn merge_lists(e: html.Element, lists: {str: html.Element}, n: var int): html.Element {
  var kids: [html.Node] = []
  for c in e.children {
    match c {
      Elem(x) => match grows(x) {
        some(mode) => {
          let k = list_key(x, n)
          n += 1
          let old = lists.get(k)
          let fresh = match old {
            some(o) => html.attr(o, "splash-reset") == html.attr(x, "splash-reset")
            none => false
          }
          kids.push(
            Elem(
              if fresh {
                html.Element { children: merge_rows(lists[k].children, x, mode), ..x }
              } else {
                x
              },
            ),
          )
        }
        none => kids.push(Elem(merge_lists(x, lists, &n)))
      }
      Text(_) => kids.push(c)
    }
  }
  html.Element { children: kids, ..e }
}

/// A list's rows after the server sent `list`'s: rows it sends that the page has are replaced
/// where they are, `splash-delete` rows take theirs away, new ones go at the end (or the start),
/// and `splash-limit` trims the other end.
pub fn merge_rows(had: [html.Node], list: html.Element, mode: str): [html.Node] {
  var rows = had
  var fresh: [html.Node] = []
  for n in list.children {
    let k = row_key(n) else continue
    let del = match n {
      Elem(x) => html.attr(x, "splash-delete") is some(_)
      Text(_) => false
    }
    let at = rows.find_index(r => row_key(r) == some(k))
    match at {
      some(i) => if del { let _ = rows.remove(i) } else { rows[i] = n }
      none => if !del { fresh.push(n) }
    }
  }
  rows = if mode == "append" { rows + fresh } else { fresh + rows }
  let limit = int.parse(html.attr(list, "splash-limit") else "") else return rows
  var keyed = rows.filter(r => row_key(r) is some(_)).len()
  while keyed > limit {
    let i = if mode == "append" {
      rows.find_index(r => row_key(r) is some(_)) else 0
    } else {
      var j = rows.len() - 1
      while j > 0 && row_key(rows[j]) is none { j -= 1 }
      j
    }
    let _ = rows.remove(i)
    keyed -= 1
  }
  rows
}

/// A node as HTML again.
pub fn outer(n: html.Node): str = match n {
  Text(t) => t.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
  Elem(e) => {
    var out = "<" + e.name
    for k, v in e.attrs {
      out += if v == "" { " {k}" } else { " {k}=\"{splash.escape(v)}\"" }
    }
    out += ">"
    if VOID.contains(e.name) { return out }
    if e.name == "script" || e.name == "style" {
      for c in e.children {
        match c {
          Text(t) => out += t
          Elem(_) => {}
        }
      }
    } else {
      for c in e.children { out += outer(c) }
    }
    out + "</" + e.name + ">"
  }
}

pub let VOID = [
  "area",
  "base",
  "br",
  "col",
  "embed",
  "hr",
  "img",
  "input",
  "link",
  "meta",
  "source",
  "track",
  "wbr",
]
