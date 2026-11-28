# html

Parses HTML into an element tree. Tag and attribute names are matched without case. `<script>` and `<style>` keep their text raw, so a head script is not parsed as markup. Named entities (`&nbsp;`, `&rsquo;`, `&mdash;`, and the Latin-1 set) are decoded. Void tags need no end tag. A missing end tag closes at the next tag that ends an ancestor, instead of failing the document.

A catalog page can be parsed whole. `by_id` finds `<div id="main">`, so the caller does not have to cut that fragment out first.

**Effects:** none. **Dependencies:** none.

```auk
let doc = html.parse(fs.read("csc380.html")?)?
let main = html.by_id(doc, "main") else fail("no #main")
print(html.text(html.child(main, "h1") else fail("no heading")))
for a in html.classed(main, "sc-courselink") {
  print("{html.text(a)} {html.attr(a, "href") else ""}")
}
```

## The tree
- `struct Element { name: str, attrs: {str: str}, children: [Node] }`. `name` and attribute names are lowercase. The first attribute of a repeated name wins. A valueless attribute is `""`.
- `enum Node { Elem(e: Element), Text(s: str) }`. Comments, `<!DOCTYPE>`, processing instructions and other `<!…>` declarations are dropped. CDATA becomes `Text`.
- `parse` returns the single top-level element when the document has one (the `html` element of a whole page). Several top-level nodes come back under an element named `fragment`. Whitespace-only text around that single element is dropped; other text is kept.

## What's parsed
- A UTF-8 BOM is skipped. `<` starts a tag only when the next character is a letter, `/`, `!` or `?`, so `a < b` stays text.
- Entities in text and attribute values: `&name;`, `&#123;` and `&#x7B;`. The Latin-1 names (`nbsp` through `yuml`) and a small named set (`amp`, `lt`, `gt`, `quot`, `apos`, dashes, quotes, `bull`, arrows, and a few more) are decoded. An unknown `&` is left as written (`AT&T`, `&nope;`). A numeric reference of 0, a surrogate, or a value past U+10FFFF becomes U+FFFD. `<script>` and `<style>` are not decoded.
- Void tags: `area`, `base`, `br`, `col`, `embed`, `hr`, `img`, `input`, `link`, `meta`, `param`, `source`, `track`, `wbr`, plus any tag written `/>`.
- An open `p` is closed by the next `address`, `article`, `aside`, `blockquote`, `div`, `dl`, `fieldset`, `footer`, `form`, heading, `header`, `hr`, `main`, `nav`, `ol`, `p`, `pre`, `section`, `table`, `ul` or `li`.
- An end tag pops through to the matching open tag. An end tag with no match is ignored.

## API
- `enum HtmlErr { TooDeep(line: int, col: int) }`. Positions are 1-based and count chars. Nesting deeper than `MAX_DEPTH` (512) is the only parse error.
- `message(e: HtmlErr): str`.
- `parse(s: str): Element!HtmlErr`.
- `decode(s: str): str`: the entity decoder `parse` uses on text and attributes.
- Querying. Names are matched lowercase.
  - `attr(e, k): str?`
  - `has_class(e, name): bool`: `name` is one whole class in `class`.
  - `elements(e): [Element]`: the child elements.
  - `child(e, name): Element?`: the first child element with that name.
  - `all(e, name): [Element]`: the child elements with that name.
  - `descendants(e, name): [Element]`: every element with that name below `e`, not `e` itself.
  - `by_id(e, id): Element?`: `e` if it has that `id`, otherwise the first match inside it.
  - `classed(e, name): [Element]`: `e` if it has the class, then every element inside it that has the class.
  - `text(e): str`: all the text inside `e`, nested elements included.

## Limits in 0.1
This is a reader for published pages, not an HTML5 tree builder. It does not reconstruct optional tags beyond the `p` list above, does not foster table elements, and does not decode entities inside `<script>` or `<style>`.
