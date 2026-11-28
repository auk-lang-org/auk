/// Diffs (internal): a new view as replacements in the old one, in the page's UTF-16 units, with a
/// check, as the page applies them.

/// `new` as replacements in `old`, as the page applies them: the first line is the `check` (the
/// FNV-1a of `new`'s UTF-16 units) and then `;at,cut,len` per replacement (`cut` units of `old`
/// at `at` replaced by the next `len` units of the text after the line), all in the page's
/// UTF-16 units. The replacements come from Myers' diff over the views' tags (a token ends at
/// each `>`), so changes far apart are sent apart; past `MAX_EDITS` changed tags, one
/// replacement spans them all.
pub fn diff(old: str, new: str): str {
  let a = tokens(old)
  let b = tokens(new)
  let spans = edits(a, b) else [whole(a, b)]
  var starts: [int] = [0]  // where each token of `old` starts, in UTF-16 units
  for t in a { starts.push(starts[starts.len() - 1] + utf16_len(t)) }
  var head = "{check(new.chars())}"
  var text = ""
  for (a0, a1, b0, b1) in spans {
    let ins = b[b0..b1].join("")
    head += ";{starts[a0]},{starts[a1] - starts[a0]},{utf16_len(ins)}"
    text += ins
  }
  head + "\n" + text
}

/// The most changed tags a diff looks for (past that, the changed stretch goes whole).
pub let MAX_EDITS = 400

/// `s` cut after each `>`.
pub fn tokens(s: str): [str] {
  let cs = s.chars()
  var out: [str] = []
  var from = 0
  for i in 0..cs.len() {
    if cs[i] == '>' {
      out.push(str(cs[from..i + 1]))
      from = i + 1
    }
  }
  if from < cs.len() { out.push(str(cs[from..cs.len()])) }
  out
}

pub fn utf16_len(s: str): int {
  var n = 0
  for c in s.chars() { n += units(c) }
  n
}

/// One replacement covering everything between the common start and the common end.
pub fn whole(a: [str], b: [str]): (int, int, int, int) {
  let n = min(a.len(), b.len())
  var p = 0
  while p < n && a[p] == b[p] { p += 1 }
  var e = 0
  while e < n - p && a[a.len() - 1 - e] == b[b.len() - 1 - e] { e += 1 }
  (p, a.len() - e, p, b.len() - e)
}

/// The stretches where `a` and `b` differ, as `(a0, a1, b0, b1)` (`a[a0..a1]` becomes
/// `b[b0..b1]`), in order; none if there are more than `MAX_EDITS` changed tokens. Myers' O(ND)
/// diff: find the furthest reach on each diagonal for each number of edits, then walk back.
pub fn edits(a: [str], b: [str]): [(int, int, int, int)]? {
  let n = a.len()
  let m = b.len()
  let most = min(n + m, MAX_EDITS)
  let off = most + 1
  var v: [int] = (0..2 * most + 3).map(_ => 0)
  var trace: [[int]] = []
  var found = -1
  for d in 0..most + 1 {
    trace.push(v)
    var k = -d
    while k <= d {
      var x = if k == -d || (k != d && v[off + k - 1] < v[off + k + 1]) {
        v[off + k + 1]
      } else {
        v[off + k - 1] + 1
      }
      var y = x - k
      while x < n && y < m && a[x] == b[y] {
        x += 1
        y += 1
      }
      v[off + k] = x
      if x >= n && y >= m {
        found = d
        break
      }
      k += 2
    }
    if found >= 0 { break }
  }
  if found < 0 { return none }
  // walk back: the runs of equal tokens, last first
  var runs: [(int, int, int)] = []
  var x = n
  var y = m
  var d = found
  while d >= 0 {
    let k = x - y
    if d == 0 {
      if x > 0 { runs.push((0, 0, x)) }
      break
    }
    let w = trace[d]
    let pk = if k == -d || (k != d && w[off + k - 1] < w[off + k + 1]) { k + 1 } else { k - 1 }
    let px = w[off + pk]
    let sx = if pk == k + 1 { px } else { px + 1 }
    if x > sx { runs.push((sx, sx - k, x - sx)) }
    x = px
    y = px - pk
    d -= 1
  }
  var out: [(int, int, int, int)] = []
  var ax = 0
  var by = 0
  var i = runs.len() - 1
  while i >= 0 {
    let (sx, sy, len) = runs[i]
    if sx > ax || sy > by { out.push((ax, sx, by, sy)) }
    ax = sx + len
    by = sy + len
    i -= 1
  }
  if ax < n || by < m { out.push((ax, n, by, m)) }
  some(out)
}

/// How many UTF-16 units `c` takes in the browser.
pub fn units(c: char): int = if int(c) > 0xFFFF { 2 } else { 1 }

/// FNV-1a (32-bit) over the UTF-16 units of `cs`, as the page computes it over its string.
pub fn check(cs: [char]): int {
  var h = 0x811c9dc5
  for c in cs {
    let v = int(c)
    if v > 0xFFFF {
      let u = v - 0x10000
      h = fnv_step(h, 0xD800 + (u >> 10))
      h = fnv_step(h, 0xDC00 + (u & 0x3FF))
    } else {
      h = fnv_step(h, v)
    }
  }
  h
}

pub fn fnv_step(h: int, u: int): int = (h ^ u) * 0x01000193 & 0xffffffff

/// What the page does with a diff: `old` with the replacements applied (ASCII only, so UTF-16
/// units are chars), or "?" if its check fails.
pub fn apply_diff(old: str, d: str): str {
  let nl = d.find("\n") else return "?"
  let parts = d[0..nl].split(";")
  let text = d[nl + 1..d.len()]
  var out = ""
  var pos = 0
  var at_text = 0
  for h in parts[1..parts.len()] {
    let f = h.split(",").map(x => int.parse(x) else 0)
    out += old[pos..f[0]] + text[at_text..at_text + f[2]]
    pos = f[0] + f[1]
    at_text += f[2]
  }
  out += old[pos..old.len()]
  if "{check(out.chars())}" == parts[0] { out } else { "?" }
}

test "diffs: only the changed tags, in the page's UTF-16 units, with a check" {
  let old = "<ul><li>1</li><li>2</li><li>3</li></ul>"
  let new = "<ul><li>1</li><li>two</li><li>3</li></ul>"
  let d = diff(old, new)
  assert d == "{check(new.chars())};18,6,8\ntwo</li>"
  for (x, y) in [
    (old, new),
    (new, old),
    ("abc", "abc"),
    ("", "<p>xyz</p>"),
    ("<p>a</p><p>b</p>", ""),
    (
      "<b>1</b>" + "<i>x</i>".repeat(50) + "<b>2</b>",
      "<b>one</b>" + "<i>x</i>".repeat(50) + "<b>two</b>",
    ),
    ("<a><b><c>", "<c><b><a>"),
    ("<x>".repeat(500), "<y>".repeat(500)),
  ] {
    assert apply_diff(x, diff(x, y)) == y
  }
  // two changes far apart are sent apart
  let far = diff(
    "<b>1</b>" + "<i>x</i>".repeat(50) + "<b>2</b>",
    "<b>one</b>" + "<i>x</i>".repeat(50) + "<b>two</b>",
  )
  assert far.split(";").len() == 3 && far.byte_len() < 60
  // a char past U+FFFF is two units in the page
  assert diff("<p>😀</p><b>x</b>", "<p>😀</p><b>y</b>").contains(";12,5,5\n")
  // FNV-1a over UTF-16 units: the page computes the same
  assert check("".chars()) == 0x811c9dc5
  assert check("a".chars()) == 0xe40c292c
}
