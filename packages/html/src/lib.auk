/// HTML into an element tree. Pure: no effects.
///
/// This is a browser-style reader for the pages a catalog actually publishes, not a
/// validator. Tag and attribute names are matched without case. `<script>` and `<style>`
/// keep their text raw, so a head script is not parsed as markup. The named entities a
/// page uses (`&nbsp;`, `&rsquo;`, `&mdash;`, and the Latin-1 set) are decoded. Void tags
/// (`br`, `meta`, `img`, …) need no end tag. A missing end tag closes at the next tag
/// that ends an ancestor, instead of failing the document.

/// An element. `name` and attribute names are lowercase. Attribute values are decoded
/// text, in document order.
pub struct Element { name: str, attrs: {str: str}, children: [Node] }

/// A piece of an element's content.
pub enum Node { Elem(e: Element), Text(s: str) }

/// Why `parse` failed. Positions are 1-based and count chars.
pub enum HtmlErr {
  TooDeep(line: int, col: int),
}

/// The deepest nesting `parse` accepts.
imprint MAX_DEPTH = 512

/// A one-line description of a parse error.
pub fn message(e: HtmlErr): str
fn message(TooDeep(l, k)): str = "{l}:{k}: nested deeper than {MAX_DEPTH}"

// ---- querying ----

/// The value of attribute `k`, if present. `k` is matched lowercase.
pub fn attr(e: Element, k: str): str? = e.attrs.get(k.lower())

/// Whether `class` lists `name` as one whole class.
pub fn has_class(e: Element, name: str): bool {
  let c = attr(e, "class") else return false
  c.split().contains(name)
}

/// The child elements, in order.
pub fn elements(e: Element): [Element] {
  var out: [Element] = []
  for n in e.children {
    match n {
      Elem(c) => out.push(c)
      Text(_) => {}
    }
  }
  out
}

/// The first child element named `name`.
pub fn child(e: Element, name: str): Element? {
  let want = name.lower()
  for n in e.children {
    match n {
      Elem(c) when c.name == want => return some(c)
      _ => {}
    }
  }
  none
}

/// Every child element named `name`, in order.
pub fn all(e: Element, name: str): [Element] {
  let want = name.lower()
  var out: [Element] = []
  for n in e.children {
    match n {
      Elem(c) when c.name == want => out.push(c)
      _ => {}
    }
  }
  out
}

/// Every element named `name` below `e` (not `e` itself), in document order.
pub fn descendants(e: Element, name: str): [Element] {
  var out: [Element] = []
  collect(e, name.lower(), &out)
  out
}

fn collect(e: Element, name: str, out: var [Element]) {
  for n in e.children {
    match n {
      Elem(c) => {
        if c.name == name { out.push(c) }
        collect(c, name, &out)
      }
      Text(_) => {}
    }
  }
}

/// The element with this `id`, searching `e` and everything inside it.
pub fn by_id(e: Element, id: str): Element? {
  if attr(e, "id") == some(id) { return some(e) }
  for n in e.children {
    match n {
      Elem(c) => match by_id(c, id) {
        some(f) => return some(f)
        none => {}
      }
      Text(_) => {}
    }
  }
  none
}

/// `e` itself, if it has the class, then every element inside it that has the class.
pub fn classed(e: Element, name: str): [Element] {
  var out: [Element] = []
  walk_class(e, name, &out)
  out
}

fn walk_class(e: Element, name: str, out: var [Element]) {
  if has_class(e, name) { out.push(e) }
  for n in e.children {
    match n {
      Elem(c) => walk_class(c, name, &out)
      Text(_) => {}
    }
  }
}

/// All the text inside `e`, nested elements included, in document order.
pub fn text(e: Element): str {
  var out = ""
  add_text(e, &out)
  out
}

fn add_text(e: Element, out: var str) {
  for n in e.children {
    match n {
      Elem(c) => add_text(c, &out)
      Text(s) => out += s
    }
  }
}

// ---- entities ----

let LATIN1 = "nbsp iexcl cent pound curren yen brvbar sect uml copy ordf laquo not shy reg macr deg plusmn sup2 sup3 acute micro para middot cedil sup1 ordm raquo frac14 frac12 frac34 iquest Agrave Aacute Acirc Atilde Auml Aring AElig Ccedil Egrave Eacute Ecirc Euml Igrave Iacute Icirc Iuml ETH Ntilde Ograve Oacute Ocirc Otilde Ouml times Oslash Ugrave Uacute Ucirc Uuml Yacute THORN szlig agrave aacute acirc atilde auml aring aelig ccedil egrave eacute ecirc euml igrave iacute icirc iuml eth ntilde ograve oacute ocirc otilde ouml divide oslash ugrave uacute ucirc uuml yacute thorn yuml".split()

let LATIN1_AT: {str: int} = latin1_at()

fn latin1_at(): {str: int} {
  var m: {str: int} = {}
  for k, n in LATIN1 {
    if m.get(n) == none { m[n] = k }
  }
  m
}

let ENTITIES = {
  "amp": "&",
  "lt": "<",
  "gt": ">",
  "quot": "\"",
  "apos": "'",
  "ndash": "–",
  "mdash": "—",
  "lsquo": "‘",
  "rsquo": "’",
  "sbquo": "‚",
  "ldquo": "“",
  "rdquo": "”",
  "bdquo": "„",
  "dagger": "†",
  "Dagger": "‡",
  "bull": "•",
  "hellip": "…",
  "permil": "‰",
  "prime": "′",
  "Prime": "″",
  "lsaquo": "‹",
  "rsaquo": "›",
  "euro": "€",
  "trade": "™",
  "larr": "←",
  "uarr": "↑",
  "rarr": "→",
  "darr": "↓",
  "harr": "↔",
  "ensp": "\u{2002}",
  "emsp": "\u{2003}",
  "thinsp": "\u{2009}",
  "zwnj": "\u{200c}",
  "zwj": "\u{200d}",
  "OElig": "Œ",
  "oelig": "œ",
  "Scaron": "Š",
  "scaron": "š",
  "Yuml": "Ÿ",
  "fnof": "ƒ",
  "circ": "ˆ",
  "tilde": "˜",
  "minus": "−",
  "infin": "∞",
  "ne": "≠",
  "le": "≤",
  "ge": "≥",
  "asymp": "≈",
}

fn decode_name(name: str): str? {
  if name.starts_with("#") {
    let v = if name.starts_with("#x") || name.starts_with("#X") {
      hex_val(name[2..name.len()])?
    } else {
      int.parse(name[1..name.len()]) else { return none }
    }
    let cp = if v == 0 || v > 0x10ffff || (v >= 0xd800 && v <= 0xdfff) { 0xfffd } else { v }
    return some(str([char(cp) else '\u{fffd}']))
  }
  match LATIN1_AT.get(name) {
    some(k) => some(str([char(0xa0 + k)!]))
    none => ENTITIES.get(name)
  }
}

fn hex_val(h: str): int? {
  if h == "" { return none }
  var n = 0
  for c in h.chars() {
    let d = if c.is_digit() {
      int(c) - int('0')
    } else if c >= 'a' && c <= 'f' {
      int(c) - int('a') + 10
    } else if c >= 'A' && c <= 'F' {
      int(c) - int('A') + 10
    } else {
      return none
    }
    n = n * 16 + d
  }
  some(n)
}

/// Decode `&name;`, `&#123;` and `&#x7B;` in text. An unknown `&` is left as written.
pub fn decode(s: str): str {
  if !s.contains("&") { return s }
  let cs = s.chars()
  let n = cs.len()
  var out = ""
  var a = 0
  var i = 0
  while i < n {
    if cs[i] == '&' {
      var j = i + 1
      if j < n && cs[j] == '#' { j += 1 }
      if j < n && (cs[j] == 'x' || cs[j] == 'X') && cs[i + 1] == '#' { j += 1 }
      let st = j
      while j < n && j - i < 32 && cs[j] != ';' && cs[j] != '&' && cs[j] != ' ' { j += 1 }
      if j > st && j < n && cs[j] == ';' {
        match decode_name(str(cs[i + 1..j])) {
          some(r) => {
            if i > a { out += str(cs[a..i]) }
            out += r
            i = j + 1
            a = i
            continue
          }
          none => {}
        }
      }
    }
    i += 1
  }
  if a == 0 { return s }
  if n > a { out += str(cs[a..n]) }
  out
}

// ---- parser ----

struct P { cs: [char], i: int, line: int, col: int }

fn at(p: P): char? = if p.i < p.cs.len() { some(p.cs[p.i]) } else { none }

fn bump(p: var P) {
  if p.i >= p.cs.len() { return }
  if p.cs[p.i] == '\n' {
    p.line += 1
    p.col = 1
  } else {
    p.col += 1
  }
  p.i += 1
}

fn starts(p: P, s: str): bool {
  let cs = s.chars()
  if p.i + cs.len() > p.cs.len() { return false }
  var k = 0
  while k < cs.len() {
    if p.cs[p.i + k] != cs[k] { return false }
    k += 1
  }
  true
}

fn skip_until(p: var P, end: str) {
  let n = end.len()
  while p.i < p.cs.len() && !starts(p, end) { bump(&p) }
  var k = 0
  while k < n && p.i < p.cs.len() {
    bump(&p)
    k += 1
  }
}

fn is_void(name: str): bool = match name {
  "area" | "base" | "br" | "col" | "embed" | "hr" | "img" | "input" | "link" | "meta" | "param" | "source" | "track" | "wbr" => true
  _ => false
}

fn raw_element(name: str): bool = name == "script" || name == "style"

/// Start tags that end an open `p`, as in HTML.
fn closes_p(name: str): bool = match name {
  "address" | "article" | "aside" | "blockquote" | "div" | "dl" | "fieldset" | "footer" | "form" | "h1" | "h2" | "h3" | "h4" | "h5" | "h6" | "header" | "hr" | "main" | "nav" | "ol" | "p" | "pre" | "section" | "table" | "ul" | "li" => true
  _ => false
}

fn add_child(stack: var [Element], node: Node) {
  let top = stack.pop() else return
  var el = top
  el.children.push(node)
  stack.push(el)
}

fn close_top(stack: var [Element]) {
  if stack.len() < 2 { return }
  let el = stack.pop() else return
  add_child(&stack, Elem(el))
}

fn close_named(stack: var [Element], name: str) {
  var found = false
  var i = stack.len() - 1
  while i > 0 {
    if stack[i].name == name {
      found = true
      break
    }
    i -= 1
  }
  if !found { return }
  while stack.len() > i + 1 { close_top(&stack) }
  close_top(&stack)
}

struct Tag { name: str, attrs: {str: str}, close: bool }

fn skip_ws(p: var P) {
  while true {
    match at(p) {
      some(c) when c == ' ' || c == '\n' || c == '\t' || c == '\r' => bump(&p)
      _ => break
    }
  }
}

fn read_name(p: var P): str {
  var s = ""
  while true {
    match at(p) {
      some(c) when c != ' ' &&
        c != '\n' &&
        c != '\t' &&
        c != '\r' &&
        c != '>' &&
        c != '/' &&
        c != '=' => {
        s += str([c]).lower()
        bump(&p)
      }
      _ => break
    }
  }
  s
}

fn read_attr_value(p: var P): str {
  match at(p) {
    some(q) when q == '"' || q == '\'' => {
      bump(&p)
      var s = ""
      while true {
        match at(p) {
          none => break
          some(c) when c == q => {
            bump(&p)
            break
          }
          some(c) => {
            s += str([c])
            bump(&p)
          }
        }
      }
      decode(s)
    }
    _ => {
      var s = ""
      while true {
        match at(p) {
          some(c) when c != ' ' && c != '\n' && c != '\t' && c != '\r' && c != '>' && c != '/' => {
            s += str([c])
            bump(&p)
          }
          _ => break
        }
      }
      decode(s)
    }
  }
}

fn read_tag(p: var P): Tag!HtmlErr {
  var name = read_name(&p)
  var attrs: {str: str} = {}
  var close = false
  while true {
    skip_ws(&p)
    match at(p) {
      none => break
      some('>') => {
        bump(&p)
        break
      }
      some('/') => {
        bump(&p)
        close = true
        skip_ws(&p)
        if at(p) == some('>') { bump(&p) }
        break
      }
      _ => {
        let key = read_name(&p)
        if key == "" {
          bump(&p)
          continue
        }
        skip_ws(&p)
        let value = if at(p) == some('=') {
          bump(&p)
          skip_ws(&p)
          read_attr_value(&p)
        } else {
          ""
        }
        if attrs.get(key) == none { attrs[key] = value }
      }
    }
  }
  if name == "" { name = "unknown" }
  Tag { name: name, attrs: attrs, close: close }
}

fn read_raw(p: var P, name: str): str {
  let end = "</" + name
  var s = ""
  while p.i < p.cs.len() {
    if starts(p, end) {
      let save_i = p.i
      let save_line = p.line
      let save_col = p.col
      var k = 0
      while k < end.len() {
        bump(&p)
        k += 1
      }
      skip_ws(&p)
      if at(p) == some('>') {
        bump(&p)
        return s
      }
      p.i = save_i
      p.line = save_line
      p.col = save_col
    }
    s += str([p.cs[p.i]])
    bump(&p)
  }
  s
}

fn tag_starts(p: P): bool {
  if at(p) != some('<') { return false }
  if p.i + 1 >= p.cs.len() { return false }
  let c = p.cs[p.i + 1]
  c.is_alpha() || c == '/' || c == '!' || c == '?'
}

/// Parse an HTML document or fragment. A single top-level element is returned as that
/// element (`html` for a whole document). Several top-level nodes come back under an
/// element named `fragment`.
pub fn parse(s: str): Element!HtmlErr {
  var p = P { cs: s.chars(), i: 0, line: 1, col: 1 }
  if at(p) == some('\u{FEFF}') { bump(&p) }
  var stack: [Element] = [Element { name: "fragment", attrs: {}, children: [] }]
  while p.i < p.cs.len() {
    if tag_starts(p) {
      bump(&p)
      match at(p) {
        some('!') => {
          if starts(p, "!--") {
            skip_until(&p, "-->")
          } else if starts(p, "![CDATA[") {
            bump(&p)
            var k = 0
            while k < 8 {
              bump(&p)
              k += 1
            }
            var raw = ""
            while p.i < p.cs.len() && !starts(p, "]]>") {
              raw += str([p.cs[p.i]])
              bump(&p)
            }
            skip_until(&p, "]]>")
            if raw != "" { add_child(&stack, Text(raw)) }
          } else {
            skip_until(&p, ">")
          }
        }
        some('?') => skip_until(&p, ">")
        some('/') => {
          bump(&p)
          let name = read_name(&p)
          skip_until(&p, ">")
          close_named(&stack, name)
        }
        _ => {
          if stack.len() >= MAX_DEPTH { fail(TooDeep(p.line, p.col)) }
          let tag = read_tag(&p)?
          if closes_p(tag.name) { close_named(&stack, "p") }
          if raw_element(tag.name) && !tag.close {
            let raw = read_raw(&p, tag.name)
            var el = Element { name: tag.name, attrs: tag.attrs, children: [] }
            if raw != "" { el.children.push(Text(raw)) }
            add_child(&stack, Elem(el))
          } else if tag.close || is_void(tag.name) {
            add_child(&stack, Elem(Element { name: tag.name, attrs: tag.attrs, children: [] }))
          } else {
            stack.push(Element { name: tag.name, attrs: tag.attrs, children: [] })
          }
        }
      }
    } else {
      var s = ""
      while p.i < p.cs.len() && !tag_starts(p) {
        s += str([p.cs[p.i]])
        bump(&p)
      }
      let decoded = decode(s)
      if decoded != "" { add_child(&stack, Text(decoded)) }
    }
  }
  while stack.len() > 1 { close_top(&stack) }
  let root = stack.pop() else fail(TooDeep(1, 1))
  unwrap(root)
}

fn unwrap(root: Element): Element {
  var els: [Element] = []
  for n in root.children {
    match n {
      Elem(e) => els.push(e)
      Text(s) => if s.trim() != "" { return root }
    }
  }
  if els.len() == 1 { els[0] } else { root }
}

// ---- tests ----

test "entities" {
  assert decode("&amp; &lt; &gt; &quot; &apos;") == "& < > \" '"
  assert decode("today&rsquo;s&nbsp;work") == "today\u{2019}s\u{00A0}work"
  assert decode("&mdash;&ndash;&bull;") == "\u{2014}\u{2013}\u{2022}"
  assert decode("&#65;&#x42;") == "AB"
  assert decode("AT&T") == "AT&T"
}

test "void tags and attributes" {
  let doc = parse(r"<div id='Main' class='a b'><br><img src=x.png alt='a &amp; b'></div>")?
  assert doc.name == "div"
  assert attr(doc, "id") == some("Main")
  assert has_class(doc, "a") && has_class(doc, "b")
  assert child(doc, "br") != none
  let img = child(doc, "img") else fail("no img")
  assert attr(img, "alt") == some("a & b")
  assert attr(img, "src") == some("x.png")
}

test "script is raw text" {
  let doc = parse(r"<html><head><script>if (a && b) { keep }</script></head><body><p>ok</p></body></html>")?
  assert doc.name == "html"
  let script = descendants(doc, "script")[0]
  assert text(script).contains("&&")
  assert text(script).contains(r"{ keep }")
  assert text(child(doc, "body") else fail("no body")).trim() == "ok"
}

test "catalog main fragment" {
  let page = "<!DOCTYPE html><html><head><script>window.NREUM||(NREUM={{}});</script></head><body><div id=\"main\"><h1><span>CSC380</span> Distributed Systems</h1><div class=\"sc_credits\"><div class=\"credits\">3 credits</div></div><div class=\"sc_prereqs\">need <a class=\"sc-courselink\" href=\"/CSC260\">CSC260</a> or CSC280</div><p>today&rsquo;s&nbsp;lab</p></div></body></html>"
  let doc = parse(page)?
  let main = by_id(doc, "main") else fail("no main")
  let heading = text(child(main, "h1") else fail("no h1"))
  assert heading.contains("CSC380")
  assert heading.contains("Distributed Systems")
  let credits = descendants(main, "div").filter(d => has_class(d, "credits"))
  assert text(credits[0]).contains("3")
  let links = classed(main, "sc-courselink")
  assert links.len() == 1
  assert text(links[0]) == "CSC260"
  assert attr(links[0], "href") == some("/CSC260")
  assert text(child(main, "p") else fail("no p")).contains("\u{2019}")
  assert text(child(main, "p") else fail("no p")).contains("\u{00A0}")
}

test "unclosed paragraph and a comment" {
  let doc = parse(r"<div><!-- hidden --><p>one<p>two</div>")?
  assert all(doc, "p").len() == 2
  assert text(doc).contains("one")
  assert text(doc).contains("two")
  assert !text(doc).contains("hidden")
}

test "fragment of two roots" {
  let doc = parse(r"<span>a</span><span>b</span>")?
  assert doc.name == "fragment"
  assert all(doc, "span").len() == 2
}

test "classed and descendants" {
  let doc = parse(r"<section class='course'><div class='course'><b>CSC</b></div></section>")?
  assert classed(doc, "course").len() == 2
  assert descendants(doc, "b").len() == 1
  assert text(doc) == "CSC"
}

test "numeric and unknown entities" {
  assert decode("&#160;&#x2014;&nope;") == "\u{00A0}\u{2014}&nope;"
}
