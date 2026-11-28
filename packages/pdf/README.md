# pdf

Reads the text out of a PDF. Pure. Depends on `compress` to inflate FlateDecode streams.

0.1 walks the page tree and the text drawn on each page (`Tj`, `TJ`, `'`, `T*`). It reads a classic cross-reference table and a cross-reference stream, including objects stored in an object stream. Literal and hex strings are WinAnsi. Spaces are inferred from where each run is drawn.

**Effects:** none. **Dependencies:** `compress`.

```auk
let pages = pdf.pages(fs.read_bytes("schedule.pdf")?)?
print("pages {pages.len()}")
print(pages[0])

match pdf.text(fs.read_bytes("schedule.pdf")?) {
  err(e) => print(pdf.message(e))
  ok(s) => print(s)
}
```

## API
Bytes are `[int]` (0–255), as in `fs.read_bytes`.
- `enum PdfErr { Syntax(why: str), Unsupported(why: str) }`.
- `message(e: PdfErr): str`: the `why` string.
- `pages(data: [int]): [str]!PdfErr`: one string per page, in page order. Lines inside a page are separated by `\n`.
- `text(data: [int]): str!PdfErr`: every page, pages separated by a blank line.

## What 0.1 reads
- A classic `xref` table, and a cross-reference stream (`/Type /XRef`) compressed with FlateDecode. PNG predictors 10–15 are undone (`None`, `Sub`, `Up`, `Average`, `Paeth`). `/Index` and `/Prev` are followed, and the newest entry for an object wins. `/Encrypt` is an error.
- Object streams (`/Type /ObjStm`).
- Page trees (`/Type /Pages` and `/Kids`), including a `/Contents` array.
- FlateDecode streams. PDF wraps DEFLATE in zlib (a CMF/FLG header and an Adler-32 trailer). A stream that is raw DEFLATE is inflated instead. `/Length` may be a direct integer or an indirect reference. Any other filter (`ASCII85Decode`, `LZWDecode`, `DCTDecode`, `JPXDecode`, …) is `Unsupported`.
- Text operators: `Tm`, `Td`, `TD`, `Tf`, `Tj`, `TJ`, `'`, `T*`. `TJ` concatenates the strings and ignores the kerning numbers. A showing with no new position is joined onto the previous run.
- Literal strings `(…)` with the usual escapes, and hex strings `<…>`. Bytes are WinAnsi: 0–127 as themselves, 160–255 as Unicode, and 128–159 as the Windows-1252 characters (euro, quotes, dashes). An undefined slot is U+FFFD.

Runs on the same baseline (within about 1.2 units) become one line, sorted left to right. A gap wider than about 1.2 units past the estimated width of the previous run inserts a space.

## Limits in 0.1
- No encryption, no signatures, and no incremental-update logic beyond `/Prev`.
- No ToUnicode or CID fonts. A font that draws glyph ids comes back as those bytes.
- Images are not decoded. A page whose only content is an image yields an empty string; a stream that uses a filter other than FlateDecode is an error.
- The `"` text operator is not read. Form XObjects, marked content, and actual text (`/ActualText`) are skipped.
- Column spacing is inferred. A short token such as `MWF` can land on its own line when the gap is wide. The words are still in the page string.
- The whole file is held in memory.
