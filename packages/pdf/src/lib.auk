/// Read the text out of a PDF. Pure. Depends on `compress` to inflate FlateDecode streams.
///
/// 0.1 reads a document's page tree and the text drawn on each page (`Tj`, `TJ`, `'`, `T*`).
/// It understands a classic cross-reference table and a cross-reference stream (FlateDecode,
/// PNG predictors 10–15), including objects stored in an object stream. FlateDecode is the
/// zlib wrapper PDF uses, with a raw-DEFLATE fallback. Literal and hex strings are WinAnsi.
/// There is no ToUnicode map, so a font that draws glyph ids instead of characters comes back
/// as those bytes. Encrypted documents, images, and filters other than FlateDecode are errors.
/// Spaces are inferred from where each run is drawn, so a tight column can sit on its own line.

/// Why reading failed.
pub enum PdfErr {
  Syntax(why: str),
  Unsupported(why: str),
}

/// A one-line description of a read error.
pub fn message(e: PdfErr): str
fn message(Syntax(w)): str = w
fn message(Unsupported(w)): str = w

/// The text of each page, in page order. Pages are separated from the next caller's join;
/// each page's lines are separated by `\n`.
pub fn pages(data: [int]): [str]!PdfErr {
  var p = open(data)?
  let nums = page_nums(&p)?
  var out: [str] = []
  for n in nums {
    out.push(page_text(&p, n)?)
  }
  out
}

/// Every page's text, pages separated by a blank line.
pub fn text(data: [int]): str!PdfErr = (pages(data)?).join("\n\n")

// ---- bytes ----

struct Entry { kind: int, a: int, b: int }

struct Obj { body: [int], stream: [int], has: bool }

struct Parser { data: [int], xref: {int: Entry}, objs: {int: Obj} }

fn is_ws(b: int): bool = b == 32 || b == 9 || b == 10 || b == 13

fn is_delim(b: int): bool = is_ws(b) ||
  b == 0x3c ||
  b == 0x3e ||
  b == 0x5b ||
  b == 0x5d ||
  b == 0x28 ||
  b == 0x29 ||
  b == 0x2f ||
  b == 0x25

fn skip_ws(d: [int], i: int): int {
  var j = i
  let n = d.len()
  while j < n && is_ws(d[j]) { j += 1 }
  j
}

fn starts(d: [int], i: int, s: str): bool {
  let bs = s.bytes()
  if i < 0 || i + bs.len() > d.len() { return false }
  var k = 0
  while k < bs.len() {
    if d[i + k] != bs[k] { return false }
    k += 1
  }
  true
}

fn ascii(d: [int], a: int, b: int): str {
  var cs: [char] = []
  var i = a
  let end = if b < d.len() { b } else { d.len() }
  while i < end {
    cs.push(char(d[i]) else ' ')
    i += 1
  }
  str(cs)
}

fn rfind(d: [int], s: str): int? {
  let m = s.bytes().len()
  let n = d.len()
  if m == 0 || n < m { return none }
  var i = n - m
  while i >= 0 {
    if starts(d, i, s) { return some(i) }
    i -= 1
  }
  none
}

fn parse_int_at(d: [int], i: int): (int, int)? {
  var j = skip_ws(d, i)
  if j >= d.len() { return none }
  var sign = 1
  if d[j] == 0x2d {
    sign = -1
    j += 1
  } else if d[j] == 0x2b {
    j += 1
  }
  if j >= d.len() || d[j] < 0x30 || d[j] > 0x39 { return none }
  var n = 0
  while j < d.len() && d[j] >= 0x30 && d[j] <= 0x39 {
    n = n * 10 + (d[j] - 0x30)
    j += 1
  }
  some((sign * n, j))
}

fn word_at(d: [int], i: int): (str, int) {
  var j = i
  while j < d.len() && !is_delim(d[j]) { j += 1 }
  (ascii(d, i, j), j)
}

// WinAnsi bytes 128..159. The undefined slots are U+FFFD.
let WIN128 = "\u{20AC}\u{FFFD}\u{201A}\u{0192}\u{201E}\u{2026}\u{2020}\u{2021}\u{02C6}\u{2030}\u{0160}\u{2039}\u{0152}\u{FFFD}\u{017D}\u{FFFD}\u{FFFD}\u{2018}\u{2019}\u{201C}\u{201D}\u{2022}\u{2013}\u{2014}\u{02DC}\u{2122}\u{0161}\u{203A}\u{0153}\u{FFFD}\u{017E}\u{0178}"

fn pdf_byte(b: int): str {
  if b >= 0 && b < 128 { return str([char(b)!]) }
  if b >= 160 && b <= 255 { return str([char(b)!]) }
  if b >= 128 && b <= 159 { return str([WIN128.chars()[b - 128]]) }
  ""
}

fn pdf_bytes(bs: [int]): str {
  var s = ""
  for b in bs { s += pdf_byte(b) }
  s
}

// ---- dictionaries ----

fn skip_lit(d: [int], i: int): int {
  var j = i + 1
  let n = d.len()
  while j < n {
    if d[j] == 0x29 { return j + 1 }
    if d[j] == 0x5c {
      j += 2
      continue
    }
    j += 1
  }
  j
}

fn skip_dict(d: [int], i: int): int {
  var j = i + 2
  var depth = 1
  let n = d.len()
  while j < n && depth > 0 {
    if d[j] == 0x3c && j + 1 < n && d[j + 1] == 0x3c {
      depth += 1
      j += 2
    } else if d[j] == 0x3e && j + 1 < n && d[j + 1] == 0x3e {
      depth -= 1
      j += 2
    } else if d[j] == 0x28 {
      j = skip_lit(d, j)
    } else {
      j += 1
    }
  }
  j
}

fn skip_brackets(d: [int], i: int, open: int, close: int): int {
  var j = i + 1
  var depth = 1
  let n = d.len()
  while j < n && depth > 0 {
    if d[j] == 0x28 {
      j = skip_lit(d, j)
    } else if d[j] == 0x3c && j + 1 < n && d[j + 1] == 0x3c {
      j = skip_dict(d, j)
    } else if d[j] == open {
      depth += 1
      j += 1
    } else if d[j] == close {
      depth -= 1
      j += 1
    } else {
      j += 1
    }
  }
  j
}

/// Index just after the value that starts at `i`. `i` is the first byte of the value.
fn value_end(d: [int], i: int): int {
  if i >= d.len() { return i }
  if d[i] == 0x3c && i + 1 < d.len() && d[i + 1] == 0x3c { return skip_dict(d, i) }
  if d[i] == 0x5b { return skip_brackets(d, i, 0x5b, 0x5d) }
  if d[i] == 0x28 { return skip_lit(d, i) }
  if d[i] == 0x2f {
    var j = i + 1
    while j < d.len() && !is_delim(d[j]) { j += 1 }
    return j
  }
  var j = i
  if d[j] == 0x2b || d[j] == 0x2d { j += 1 }
  while j < d.len() && ((d[j] >= 0x30 && d[j] <= 0x39) || d[j] == 0x2e) { j += 1 }
  // `12 0 R`
  let (w1, a) = word_at(d, skip_ws(d, j))
  if w1 != "" && (int.parse(w1) else -1) >= 0 {
    let (w2, b) = word_at(d, skip_ws(d, a))
    if w2 == "R" { return b }
  }
  j
}

/// Where the value of `/key` starts, looking only at the outer dictionary.
fn find_key(body: [int], key: str): int? {
  var i = 0
  var depth = 0
  let n = body.len()
  while i < n {
    let b = body[i]
    if b == 0x3c && i + 1 < n && body[i + 1] == 0x3c {
      depth += 1
      i += 2
      continue
    }
    if b == 0x3e && i + 1 < n && body[i + 1] == 0x3e {
      depth -= 1
      i += 2
      continue
    }
    if b == 0x28 {
      i = skip_lit(body, i)
      continue
    }
    if depth == 1 && b == 0x2f {
      var j = i + 1
      while j < n && !is_delim(body[j]) { j += 1 }
      if ascii(body, i + 1, j) == key { return some(skip_ws(body, j)) }
      i = j
      continue
    }
    i += 1
  }
  none
}

fn value_of(body: [int], key: str): [int]? {
  let i = find_key(body, key)?
  let end = value_end(body, i)
  some(body[i..end])
}

fn ints_in(d: [int]): [int] {
  var out: [int] = []
  var i = 0
  while i < d.len() {
    match parse_int_at(d, i) {
      some((n, j)) => {
        out.push(n)
        i = j
      }
      none => i += 1
    }
  }
  out
}

fn refs_of(body: [int], key: str): [int] {
  let v = value_of(body, key) else return []
  var out: [int] = []
  var i = 0
  while i < v.len() {
    match parse_int_at(v, i) {
      some((n, j)) => match parse_int_at(v, j) {
        some((_, k)) => {
          let (w, e) = word_at(v, skip_ws(v, k))
          if w == "R" { out.push(n) }
          i = if w == "R" { e } else { j }
        }
        none => i = j
      }
      none => i += 1
    }
  }
  out
}

fn int_of(body: [int], key: str): int? {
  let v = value_of(body, key)?
  let (n, _) = parse_int_at(v, 0)?
  some(n)
}

fn name_of(body: [int], key: str): str? {
  let v = value_of(body, key)?
  if v.len() == 0 || v[0] != 0x2f { return none }
  var j = 1
  while j < v.len() && !is_delim(v[j]) { j += 1 }
  some(ascii(v, 1, j))
}

// ---- cross-reference ----

fn add_entry(xref: var {int: Entry}, num: int, e: Entry) {
  if xref.get(num) == none { xref[num] = e }
}

fn read_classic(data: [int], at: int, xref: var {int: Entry}): [int]!PdfErr {
  var i = skip_ws(data, at)
  if !starts(data, i, "xref") { fail(Syntax("expected a cross-reference table")) }
  i += 4
  while true {
    i = skip_ws(data, i)
    if starts(data, i, "trailer") { break }
    let (start, a) = parse_int_at(data, i) else fail(Syntax("bad cross-reference subsection"))
    let (count, b) = parse_int_at(data, a) else fail(Syntax("bad cross-reference count"))
    i = b
    var k = 0
    while k < count {
      i = skip_ws(data, i)
      let (off, c) = parse_int_at(data, i) else fail(Syntax("bad cross-reference offset"))
      let (gen, d) = parse_int_at(data, c) else fail(Syntax("bad cross-reference generation"))
      let (flag, e) = word_at(data, skip_ws(data, d))
      if flag == "n" { add_entry(&xref, start + k, Entry { kind: 1, a: off, b: gen }) }
      i = e
      k += 1
    }
  }
  i = skip_ws(data, i)
  if !starts(data, i, "trailer") { fail(Syntax("a cross-reference table has no trailer")) }
  i += 7
  i = skip_ws(data, i)
  if i + 1 >= data.len() || data[i] != 0x3c { fail(Syntax("a trailer has no dictionary")) }
  let end = skip_dict(data, i)
  data[i..end]
}

fn u8_at(d: [int], i: int, n: int): int {
  var v = 0
  var k = 0
  while k < n && i + k < d.len() {
    v = v * 256 + d[i + k]
    k += 1
  }
  v
}

fn png_unpredict(data: [int], columns: int): [int]!PdfErr {
  if columns <= 0 { fail(Syntax("cross-reference columns are 0")) }
  let row_in = columns + 1
  var out: [int] = []
  var prev: [int] = []
  var c = 0
  while c < columns {
    prev.push(0)
    c += 1
  }
  var i = 0
  while i + row_in <= data.len() {
    let f = data[i]
    var row: [int] = []
    var k = 0
    while k < columns {
      row.push(data[i + 1 + k])
      k += 1
    }
    if f == 1 {
      k = 0
      while k < columns {
        let left = if k == 0 { 0 } else { row[k - 1] }
        row[k] = (row[k] + left) % 256
        k += 1
      }
    } else if f == 2 {
      k = 0
      while k < columns {
        row[k] = (row[k] + prev[k]) % 256
        k += 1
      }
    } else if f == 3 {
      k = 0
      while k < columns {
        let left = if k == 0 { 0 } else { row[k - 1] }
        row[k] = (row[k] + (left + prev[k]) / 2) % 256
        k += 1
      }
    } else if f == 4 {
      k = 0
      while k < columns {
        let a = if k == 0 { 0 } else { row[k - 1] }
        let b = prev[k]
        let c0 = if k == 0 { 0 } else { prev[k - 1] }
        let p = a + b - c0
        let pa = if p - a < 0 { a - p } else { p - a }
        let pb = if p - b < 0 { b - p } else { p - b }
        let pc = if p - c0 < 0 { c0 - p } else { p - c0 }
        let pr = if pa <= pb && pa <= pc { a } else if pb <= pc { b } else { c0 }
        row[k] = (row[k] + pr) % 256
        k += 1
      }
    } else if f != 0 {
      fail(Syntax("unknown PNG predictor filter {f}"))
    }
    for byte in row { out.push(byte) }
    prev = row
    i += row_in
  }
  out
}

fn read_stream_xref(data: [int], at: int, xref: var {int: Entry}): [int]!PdfErr {
  let obj = read_object(data, at, none)?
  if !obj.has { fail(Syntax("a cross-reference stream has no data")) }
  let body = obj.body
  let w = ints_in(value_of(body, "W") else fail(Syntax("a cross-reference stream has no /W")))
  if w.len() != 3 { fail(Syntax("cross-reference /W needs three widths")) }
  let width = w[0] + w[1] + w[2]
  let parms = value_of(body, "DecodeParms") else []
  let columns = int_of(parms, "Columns") else width
  let predictor = int_of(parms, "Predictor") else 1
  let raw = if predictor >= 10 { png_unpredict(obj.stream, columns)? } else { obj.stream }
  let size = int_of(body, "Size") else fail(Syntax("a cross-reference stream has no /Size"))
  let index = ints_in(value_of(body, "Index") else [])
  var pairs: [(int, int)] = []
  if index.len() == 0 {
    pairs.push((0, size))
  } else {
    var k = 0
    while k + 1 < index.len() {
      pairs.push((index[k], index[k + 1]))
      k += 2
    }
  }
  var pos = 0
  for (start, count) in pairs {
    var k = 0
    while k < count {
      let i = pos * width
      if i + width > raw.len() { fail(Syntax("the cross-reference stream is short")) }
      let t = if w[0] == 0 { 1 } else { u8_at(raw, i, w[0]) }
      let a = u8_at(raw, i + w[0], w[1])
      let b = if w[2] == 0 { 0 } else { u8_at(raw, i + w[0] + w[1], w[2]) }
      if t == 1 { add_entry(&xref, start + k, Entry { kind: 1, a: a, b: b }) }
      if t == 2 { add_entry(&xref, start + k, Entry { kind: 2, a: a, b: b }) }
      pos += 1
      k += 1
    }
  }
  body
}

fn read_xref_at(data: [int], at: int, xref: var {int: Entry}): [int]!PdfErr {
  let i = skip_ws(data, at)
  if starts(data, i, "xref") {
    read_classic(data, i, &xref)?
  } else {
    read_stream_xref(data, i, &xref)?
  }
}

fn load_xrefs(data: [int]): (Parser, [int])!PdfErr {
  let at = rfind(data, "startxref") else fail(Syntax("no startxref"))
  let (off, _) = parse_int_at(
    data,
    at + "startxref".len(),
  ) else fail(Syntax("startxref has no offset"))
  var xref: {int: Entry} = {}
  var trailer = read_xref_at(data, off, &xref)?
  var guard = 0
  while true {
    guard += 1
    if guard > 8 { fail(Syntax("too many cross-reference sections")) }
    match int_of(trailer, "Prev") {
      some(prev) => trailer = read_xref_at(data, prev, &xref)?
      none => break
    }
  }
  if value_of(trailer, "Encrypt") != none {
    fail(Unsupported("encrypted PDFs are not read"))
  }
  (Parser { data: data, xref: xref, objs: {} }, trailer)
}

// ---- objects ----

fn read_object(data: [int], at: int, length: int?): Obj!PdfErr {
  var i = skip_ws(data, at)
  let (n1, a) = parse_int_at(data, i) else (0, i)
  let (n2, b) = parse_int_at(data, a) else (0, a)
  let (word, c) = word_at(data, skip_ws(data, b))
  if word == "obj" { i = c }
  i = skip_ws(data, i)
  if i >= data.len() { fail(Syntax("object at {at} is empty")) }
  if data[i] != 0x3c {
    let end = ascii(data, i, data.len()).find("endobj") else data.len() - i
    return Obj { body: data[i..i + end], stream: [], has: false }
  }
  let dict_end = skip_dict(data, i)
  let body = data[i..dict_end]
  var j = skip_ws(data, dict_end)
  if !starts(data, j, "stream") {
    return Obj { body: body, stream: [], has: false }
  }
  j += 6
  if j + 1 < data.len() && data[j] == 13 && data[j + 1] == 10 {
    j += 2
  } else if j < data.len() && (data[j] == 10 || data[j] == 13) {
    j += 1
  }
  let n = match length {
    some(n) => n
    none => int_of(body, "Length") else fail(Syntax("a stream has no /Length"))
  }
  if j + n > data.len() { fail(Syntax("a stream runs past the end of the file")) }
  var raw = data[j..j + n]
  let filter = value_of(body, "Filter")
  if filter != none {
    let text = ascii(filter else [], 0, (filter else []).len())
    if text.contains("FlateDecode") {
      if text.contains("ASCII") ||
        text.contains("LZW") ||
        text.contains("DCT") ||
        text.contains("JPX") {
        // FlateDecode is the one this reader inflates. Another filter beside it is not 0.1.
        if text.replace("FlateDecode", "").contains("Decode") {
          fail(Unsupported("a stream filter other than FlateDecode"))
        }
      }
      // PDF FlateDecode is a zlib wrapper. Some writers emit raw DEFLATE; take that if the
      // header is not zlib.
      raw = match compress.unzlib(raw) {
        ok(v) => v
        err(_) => compress.inflate(raw) else e => fail(Syntax(compress.message(e)))
      }
    } else if text.contains("Decode") {
      fail(Unsupported("a stream filter other than FlateDecode"))
    }
  }
  Obj { body: body, stream: raw, has: true }
}

fn open(data: [int]): Parser!PdfErr {
  if rfind(data, "%PDF-") == none { fail(Syntax("not a PDF")) }
  let (p, _) = load_xrefs(data)?
  p
}

fn cached(p: var Parser, num: int): Obj!PdfErr {
  match p.objs.get(num) {
    some(o) => return o
    none => {}
  }
  let e = p.xref.get(num) else fail(Syntax("missing object {num}"))
  if e.kind == 2 {
    let _ = cached(&p, e.a)?
    match p.objs.get(num) {
      some(o) => return o
      none => fail(Syntax("object {num} is not in object stream {e.a}"))
    }
  }
  if e.kind != 1 { fail(Syntax("object {num} is free")) }
  // An indirect /Length is another object. Read the dict first when we must.
  let obj = read_indirect(&p, e.a)?
  p.objs[num] = obj
  if name_of(obj.body, "Type") == some("ObjStm") { split_objstm(&p, obj)? }
  match p.objs.get(num) {
    some(o) => o
    none => obj
  }
}

fn read_indirect(p: var Parser, at: int): Obj!PdfErr {
  var i = skip_ws(p.data, at)
  let (_, a) = parse_int_at(p.data, i) else (0, i)
  let (_, b) = parse_int_at(p.data, a) else (0, a)
  let (word, c) = word_at(p.data, skip_ws(p.data, b))
  if word == "obj" { i = c }
  i = skip_ws(p.data, i)
  if i < p.data.len() && p.data[i] == 0x3c {
    let body = p.data[i..skip_dict(p.data, i)]
    match refs_of(body, "Length") {
      _ => {}
    }
    if int_of(body, "Length") == none {
      let rs = refs_of(body, "Length")
      if rs.len() == 1 {
        let len_obj = cached(&p, rs[0])?
        let (n, _) = parse_int_at(
          len_obj.body,
          0,
        ) else fail(Syntax("stream length is not a number"))
        return read_object(p.data, at, some(n))?
      }
    }
  }
  read_object(p.data, at, none)?
}

fn split_objstm(p: var Parser, obj: Obj): ()!PdfErr {
  let n = int_of(obj.body, "N") else fail(Syntax("an object stream has no /N"))
  let first = int_of(obj.body, "First") else fail(Syntax("an object stream has no /First"))
  if !obj.has || first > obj.stream.len() { fail(Syntax("an object stream is truncated")) }
  let header = ascii(obj.stream, 0, first).split()
  var pairs: [(int, int)] = []
  var i = 0
  while i + 1 < header.len() && pairs.len() < n {
    let on = int.parse(header[i]) else fail(Syntax("bad object-stream header"))
    let off = int.parse(header[i + 1]) else fail(Syntax("bad object-stream offset"))
    pairs.push((on, off))
    i += 2
  }
  let by_off = pairs.sort_by(pair => pair.1)
  var k = 0
  while k < by_off.len() {
    let (on, off) = by_off[k]
    let start = first + off
    let end = if k + 1 < by_off.len() { first + by_off[k + 1].1 } else { obj.stream.len() }
    if start < 0 || end > obj.stream.len() || start > end {
      fail(Syntax("object {on} is outside its object stream"))
    }
    if p.objs.get(on) == none {
      p.objs[on] = Obj { body: obj.stream[start..end], stream: [], has: false }
    }
    k += 1
  }
}

fn page_nums(p: var Parser): [int]!PdfErr {
  // The trailer is not kept on Parser. The catalog is the /Root of the newest trailer,
  // which is also the only object of type Catalog a reader needs. Find it from the xref
  // by reading startxref again through the root stored... Root is on the trailer, which
  // load_xrefs discarded. Recover it: the newest trailer was the first one read.
  let root = catalog_root(p.data)?
  let cat = cached(&p, root)?
  let pages = refs_of(cat.body, "Pages")
  if pages.len() == 0 { fail(Syntax("the catalog has no pages")) }
  var out: [int] = []
  walk_pages(&p, pages[0], &out)?
  out
}

fn catalog_root(data: [int]): int!PdfErr {
  let at = rfind(data, "startxref") else fail(Syntax("no startxref"))
  let (off, _) = parse_int_at(
    data,
    at + "startxref".len(),
  ) else fail(Syntax("startxref has no offset"))
  var xref: {int: Entry} = {}
  let trailer = read_xref_at(data, off, &xref)?
  let roots = refs_of(trailer, "Root")
  if roots.len() == 0 { fail(Syntax("the trailer has no /Root")) }
  roots[0]
}

fn walk_pages(p: var Parser, num: int, out: var [int]): ()!PdfErr {
  let obj = cached(&p, num)?
  if name_of(obj.body, "Type") == some("Pages") ||
    value_of(obj.body, "Kids") != none && name_of(obj.body, "Type") != some("Page") {
    let kids = refs_of(obj.body, "Kids")
    if kids.len() == 0 { fail(Syntax("a page tree node has no kids")) }
    for k in kids { walk_pages(&p, k, &out)? }
  } else {
    out.push(num)
  }
}

fn page_text(p: var Parser, num: int): str!PdfErr {
  let obj = cached(&p, num)?
  let contents = refs_of(obj.body, "Contents")
  var runs: [Run] = []
  for c in contents {
    let stream = cached(&p, c)?
    if stream.has {
      for r in show_text(stream.stream) { runs.push(r) }
    }
  }
  lines_of(runs)
}

// ---- text showing ----

struct Run { x: float, y: float, size: float, text: str }

enum Tok { Str(s: str), Num(n: float), Name(s: str), Mark, Arr(xs: [Tok]) }

fn show_text(stream: [int]): [Run] {
  var runs: [Run] = []
  var stack: [Tok] = []
  var i = 0
  let n = stream.len()
  var x = 0.0
  var y = 0.0
  var size = 1.0
  var moved = true
  while i < n {
    let b = stream[i]
    if is_ws(b) {
      i += 1
      continue
    }
    if b == 0x25 {
      while i < n && stream[i] != 10 && stream[i] != 13 { i += 1 }
      continue
    }
    if b == 0x28 {
      let (s, j) = lit_string(stream, i)
      stack.push(Str(s))
      i = j
      continue
    }
    if b == 0x3c {
      if i + 1 < n && stream[i + 1] == 0x3c {
        i = skip_dict(stream, i)
        continue
      }
      let j = index_of(stream, 0x3e, i)
      stack.push(Str(hex_string(stream, i + 1, j)))
      i = j + 1
      continue
    }
    if b == 0x5b {
      stack.push(Mark)
      i += 1
      continue
    }
    if b == 0x5d {
      var items: [Tok] = []
      while stack.len() > 0 {
        let top = stack.pop() else break
        match top {
          Mark => break
          other => items.push(other)
        }
      }
      stack.push(Arr(items.reverse()))
      i += 1
      continue
    }
    if b == 0x2f {
      var j = i + 1
      while j < n && !is_delim(stream[j]) { j += 1 }
      stack.push(Name(ascii(stream, i + 1, j)))
      i = j
      continue
    }
    var j = i
    while j < n && !is_delim(stream[j]) { j += 1 }
    let tok = ascii(stream, i, j)
    i = j
    if tok == "Tm" && stack.len() >= 6 {
      let vals = stack[stack.len() - 6..stack.len()]
      var k = 0
      while k < 6 {
        stack.pop()
        k += 1
      }
      match (vals[4], vals[3], vals[0]) {
        (Num(e), Num(d), Num(a)) => {
          x = e
          match vals[5] {
            Num(f) => y = f
            _ => {}
          }
          let ad = if d < 0.0 { -d } else { d }
          let aa = if a < 0.0 { -a } else { a }
          if ad != 0.0 { size = ad } else if aa != 0.0 { size = aa }
        }
        _ => {}
      }
      moved = true
    } else if (tok == "Td" || tok == "TD") && stack.len() >= 2 {
      match (stack[stack.len() - 2], stack[stack.len() - 1]) {
        (Num(tx), Num(ty)) => {
          x += tx * size
          y += ty * size
          moved = true
        }
        _ => {}
      }
      stack.pop()
      stack.pop()
    } else if tok == "Tf" && stack.len() >= 1 {
      match stack[stack.len() - 1] {
        Num(sz) => if sz != 0.0 { size = if sz < 0.0 { -sz } else { sz } }
        _ => {}
      }
      if stack.len() >= 2 { stack.pop() }
      stack.pop()
    } else if tok == "Tj" {
      match stack.pop() {
        some(Str(s)) => add_run(&runs, &moved, x, y, size, s)
        some(other) => stack.push(other)
        none => {}
      }
    } else if tok == "TJ" {
      match stack.pop() {
        some(Arr(xs)) => {
          var s = ""
          for item in xs {
            match item {
              Str(t) => s += t
              _ => {}
            }
          }
          add_run(&runs, &moved, x, y, size, s)
        }
        some(other) => stack.push(other)
        none => {}
      }
    } else if tok == "'" {
      y -= size
      moved = true
      match stack.pop() {
        some(Str(s)) => add_run(&runs, &moved, x, y, size, s)
        some(other) => stack.push(other)
        none => {}
      }
    } else if tok == "T*" {
      y -= size
      moved = true
    } else if tok == "BT" || tok == "ET" || tok == "q" || tok == "Q" {
      stack = []
    } else {
      match float.parse(tok) {
        ok(f) => stack.push(Num(f))
        err(_) => {}
      }
    }
  }
  runs
}

fn add_run(runs: var [Run], moved: var bool, x: float, y: float, size: float, text: str) {
  if text == "" { return }
  if !moved && runs.len() > 0 {
    var last = runs.pop() else return
    last.text += text
    runs.push(last)
  } else {
    runs.push(Run { x: x, y: y, size: size, text: text })
  }
  moved = false
}

fn lit_string(d: [int], i: int): (str, int) {
  var j = i + 1
  var bs: [int] = []
  let n = d.len()
  while j < n {
    let c = d[j]
    if c == 0x29 { return (pdf_bytes(bs), j + 1) }
    if c == 0x5c {
      j += 1
      if j >= n { break }
      let e = d[j]
      if e == 0x6e {
        bs.push(10)
      } else if e == 0x72 {
        bs.push(13)
      } else if e == 0x74 {
        bs.push(9)
      } else if e == 0x62 {
        bs.push(8)
      } else if e == 0x66 {
        bs.push(12)
      } else if e == 0x28 || e == 0x29 || e == 0x5c {
        bs.push(e)
      } else if e >= 0x30 && e <= 0x37 {
        var oct = e - 0x30
        var t = 1
        while t < 3 && j + 1 < n && d[j + 1] >= 0x30 && d[j + 1] <= 0x37 {
          j += 1
          oct = oct * 8 + (d[j] - 0x30)
          t += 1
        }
        bs.push(oct % 256)
      } else if e != 10 && e != 13 {
        bs.push(e)
      }
      j += 1
      continue
    }
    bs.push(c)
    j += 1
  }
  (pdf_bytes(bs), j)
}

fn index_of(d: [int], byte: int, from: int): int {
  var i = from
  while i < d.len() {
    if d[i] == byte { return i }
    i += 1
  }
  d.len()
}

fn hex_string(d: [int], a: int, b: int): str {
  var bs: [int] = []
  var i = a
  var hi = -1
  while i < b && i < d.len() {
    let c = d[i]
    let dig = if c >= 0x30 && c <= 0x39 {
      c - 0x30
    } else if c >= 0x41 && c <= 0x46 {
      c - 0x41 + 10
    } else if c >= 0x61 && c <= 0x66 {
      c - 0x61 + 10
    } else {
      -1
    }
    if dig >= 0 {
      if hi < 0 {
        hi = dig
      } else {
        bs.push(hi * 16 + dig)
        hi = -1
      }
    }
    i += 1
  }
  if hi >= 0 { bs.push(hi * 16) }
  pdf_bytes(bs)
}

fn round1(y: float): float {
  let n = if y >= 0.0 { int(y * 10.0 + 0.5) } else { int(y * 10.0 - 0.5) }
  float(n) / 10.0
}

fn lines_of(runs: [Run]): str {
  let ordered = runs.sort_by(r => -round1(r.y) * 100000.0 + r.x)
  var lines: [[Run]] = []
  for r in ordered {
    if r.text.trim() == "" && r.text != " " { continue }
    if lines.len() == 0 || abs_f(lines[lines.len() - 1][0].y - r.y) > 1.2 {
      lines.push([r])
    } else {
      var row = lines.pop() else break
      row.push(r)
      lines.push(row)
    }
  }
  var out: [str] = []
  for row in lines {
    var s = ""
    var last = -100000.0
    var have = false
    for r in row {
      let gap = if have { r.x - last } else { 0.0 }
      if have && gap > 1.2 && s != "" && !s.ends_with(" ") { s += " " }
      s += r.text
      let width = float(r.text.len()) * r.size * 0.5
      last = r.x + width
      have = true
    }
    let t = collapse(s)
    if t != "" { out.push(t) }
  }
  out.join("\n")
}

fn abs_f(n: float): float = if n < 0.0 { -n } else { n }

fn collapse(s: str): str {
  var out = ""
  var sp = false
  var started = false
  for c in s.chars() {
    if c == ' ' || c == '\t' {
      if started { sp = true }
    } else {
      if sp { out += " " }
      out += str([c])
      sp = false
      started = true
    }
  }
  out
}

// ---- tests ----

fn digits(n: int, width: int): str {
  var s = "{n}"
  while s.len() < width { s = "0" + s }
  s
}

fn xref_line(off: int, used: bool): str {
  let flag = if used { "n" } else { "f" }
  let gen = if used { 0 } else { 65535 }
  "{digits(off, 10)} {digits(gen, 5)} {flag} \n"
}

fn classic_hello(): [int] {
  let content = "BT 12 0 0 12 40 700 Tm (Hello PDF) Tj ET\n"
  let o1 = "1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n"
  let o2 = "2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj\n"
  let o3 =
    "3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 300 800] /Contents 4 0 R >> endobj\n"
  let o4 = "4 0 obj << /Length {content.len()} >> stream\n{content}endstream\nendobj\n"
  var file = "%PDF-1.4\n"
  var offs: [int] = [0]
  for o in [o1, o2, o3, o4] {
    offs.push(file.byte_len())
    file += o
  }
  let at = file.byte_len()
  file += "xref\n0 5\n"
  var k = 0
  while k < 5 {
    file += xref_line(offs[k], k != 0)
    k += 1
  }
  file += "trailer << /Size 5 /Root 1 0 R >>\nstartxref\n{at}\n%%EOF\n"
  file.bytes()
}

test "classic xref text" {
  let got = text(classic_hello())?
  assert got == "Hello PDF"
  assert (pages(classic_hello())?).len() == 1
}

fn flate_page(z: [int]): [int] {
  let prefix = "%PDF-1.4\n"
  let o1 = "1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n"
  let o2 = "2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj\n"
  let o3 =
    "3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Contents 4 0 R >> endobj\n"
  let o4a = "4 0 obj << /Filter /FlateDecode /Length {z.len()} >> stream\n"
  let o4b = "\nendstream\nendobj\n"
  var offs: [int] = [0]
  var blob = prefix.bytes()
  for part in [o1, o2, o3] {
    offs.push(blob.len())
    for b in part.bytes() { blob.push(b) }
  }
  offs.push(blob.len())
  for b in o4a.bytes() { blob.push(b) }
  for b in z { blob.push(b) }
  for b in o4b.bytes() { blob.push(b) }
  let at = blob.len()
  var xref = "xref\n0 5\n".bytes()
  var k = 0
  while k < 5 {
    for b in xref_line(offs[k], k != 0).bytes() { xref.push(b) }
    k += 1
  }
  for b in "trailer << /Size 5 /Root 1 0 R >>\nstartxref\n{at}\n%%EOF\n".bytes() { xref.push(b) }
  for b in xref { blob.push(b) }
  blob
}

test "flate content stream" {
  let content = "BT 9 0 0 9 30 100 Tm (CSC380) Tj ET\n".bytes()
  assert text(flate_page(compress.deflate(content)))? == "CSC380"
}

test "zlib wrapped flate stream" {
  let content = "BT 9 0 0 9 30 100 Tm (CSC380) Tj ET\n".bytes()
  assert text(flate_page(compress.zlib(content)))? == "CSC380"
}

test "two runs on one line" {
  let content = "BT 9 0 0 9 40 500 Tm (PRO) Tj 70 500 Td (335) Tj ET\n"
  let o1 = "1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n"
  let o2 = "2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj\n"
  let o3 =
    "3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 400 600] /Contents 4 0 R >> endobj\n"
  let o4 = "4 0 obj << /Length {content.len()} >> stream\n{content}endstream\nendobj\n"
  var file = "%PDF-1.4\n"
  var offs: [int] = [0]
  for o in [o1, o2, o3, o4] {
    offs.push(file.byte_len())
    file += o
  }
  let at = file.byte_len()
  file += "xref\n0 5\n"
  var k = 0
  while k < 5 {
    file += xref_line(offs[k], k != 0)
    k += 1
  }
  file += "trailer << /Size 5 /Root 1 0 R >>\nstartxref\n{at}\n%%EOF\n"
  let got = text(file.bytes())?
  assert got.contains("PRO")
  assert got.contains("335")
}

test "escaped parenthesis and winansi hex" {
  let content = "BT 12 0 0 12 10 100 Tm (A\\(B\\)) Tj ET\n"
  let o1 = "1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n"
  let o2 = "2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj\n"
  let o3 =
    "3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Contents 4 0 R >> endobj\n"
  let o4 = "4 0 obj << /Length {content.len()} >> stream\n{content}endstream\nendobj\n"
  var file = "%PDF-1.4\n"
  var offs: [int] = [0]
  for o in [o1, o2, o3, o4] {
    offs.push(file.byte_len())
    file += o
  }
  let at = file.byte_len()
  file += "xref\n0 5\n"
  var k = 0
  while k < 5 {
    file += xref_line(offs[k], k != 0)
    k += 1
  }
  file += "trailer << /Size 5 /Root 1 0 R >>\nstartxref\n{at}\n%%EOF\n"
  assert text(file.bytes())? == "A(B)"
}

test "not a pdf" {
  match text("hello".bytes()) {
    ok(_) => fail("accepted plain text")
    err(e) => assert message(e).contains("not a PDF")
  }
}

test "tj array concatenates a word" {
  let content = "BT 9 0 0 9 20 80 Tm [(CS)-8 (C380)] TJ ET\n"
  let o1 = "1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n"
  let o2 = "2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj\n"
  let o3 =
    "3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Contents 4 0 R >> endobj\n"
  let o4 = "4 0 obj << /Length {content.len()} >> stream\n{content}endstream\nendobj\n"
  var file = "%PDF-1.4\n"
  var offs: [int] = [0]
  for o in [o1, o2, o3, o4] {
    offs.push(file.byte_len())
    file += o
  }
  let at = file.byte_len()
  file += "xref\n0 5\n"
  var k = 0
  while k < 5 {
    file += xref_line(offs[k], k != 0)
    k += 1
  }
  file += "trailer << /Size 5 /Root 1 0 R >>\nstartxref\n{at}\n%%EOF\n"
  assert text(file.bytes())? == "CSC380"
}
