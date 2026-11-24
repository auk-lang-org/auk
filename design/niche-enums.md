# Niche enums: a recursive enum as one pointer

Status: proposal (2026-11-24). Follows the bst profiling in `mir-review.md` (O17, second half).

## Today

An enum value is `{ i32 tag; union of the variants' fields }`, by value. A field whose type
reaches the enum itself is *boxed*: the field holds an `AukObj *` to a cell
`{ AukObj header (32 bytes); T value }` (`progen.box_ty`), and the cell holds a whole enum value.

```
enum Tree { Leaf, Node(l: Tree, v: int, r: Tree) }

Tree value (32 bytes):  tag | l: box* | v | r: box*
box cell (64 bytes):    header(32) | Tree value(32)
```

`Leaf`'s cells share one immortal box (`dk_leaf{k}`, O14). Every visit to a node:

- copies a 32-byte `Tree` out of the child's box cell, and copies the rebuilt one back in;
- passes and returns 32-byte values (in registers since `b2b9f89`, through memory before);
- reads the tag from the copy, then the fields;
- `Leaf` costs a whole 32-byte value plus a pointer to the shared cell.

After the fixes so far, bst's `insert` runs at about 55 instructions per node visited; Rust's
runs at about 15.

## Proposal

For an enum that is **recursive** (some variant has a boxed field) and has **exactly one
fieldless variant**, the value is a single pointer:

- the fieldless variant (`Leaf`) is `NULL`;
- every other variant is a pointer to a heap object
  `{ AukObj header; i32 tag (only if 2+ such variants); fields }`, with the recursive
  fields stored as plain `T` (8 bytes each, no inner box).

```
Tree value (8 bytes):   NULL (Leaf) | node*
node object (56 -> 64 bytes class): header(32) | l: Tree | v | r: Tree
```

`Node(l, v, r)` allocates one object, `match` is a null test (plus a tag load for 2+ boxed
variants), a field read is a load through the pointer, and moving a `Tree` moves 8 bytes. The
object is refcounted and copy-on-write like a box today: the in-place rebuild of a node whose
object is ours alone (`lower.auk`, the `alone`/`emptied` code) writes its fields directly.

This is the representation Rust gets from `Option<Box<Node>>`, and what `Opt` of a pointer
type does in Auk already.

### Expected gain

- bst `insert`: no 32-byte value copies (about 14 instructions per visit), a null test instead
  of a tag compare, one fewer indirection per level (the box cell *is* the node). Estimate:
  about 30-40% fewer instructions in `insert`, so roughly 68 -> 50 ms. Not measured; phase 1
  measures it before the rest is built.
- Memory per node is unchanged (64-byte class) unless the header also shrinks (#2, skipped).
- Linked lists, ASTs and expression trees written as recursive enums get the same benefit.
  Non-recursive enums are unchanged.

### Phase 1 result (2026-11-24)

Two C models of bst's `insert` (200k keys), both with Auk's 32-byte object header, acquire
loads for uniqueness, atomic counts and reuse of unique nodes (`clang -O2`,
`scratchpad/niche/{boxed,niche}.c` in the session that wrote this):

| | instructions | cycles (best of 3) |
|---|---:|---:|
| today's layout (boxed 32-byte values) | 264M | 154M |
| niche layout (node pointer, `Leaf` = NULL) | 164M | 119M |
| Auk today, inserts only (setup subtracted) | 309M | 196M |

The niche layout saves 38% of the instructions but only about 23% of the cycles: the walk is
bound by loading each node. Auk's own code is a further ~25% slower than the C model of the
same layout, from codegen (frames, spills, entry zeroing). As `insert` is about 70% of bst's
time, the niche layout would make bst about 15% faster, at the threshold set above.

## What changes

The enum value's representation is decided in one place (`mir.types` / `mir.layout`), but it
is read in many:

| Area | Files | Change |
|---|---|---|
| Layout | `mir/types.auk`, `mir/layout.auk` | `niche_enum(t)`: the predicate; the value is `ptr`, the node an `Agg` |
| Construct, read | `mir/progen.auk` (`variant_new_pre`, `variant_field`, `variant_tag`, `fld(.., Tag)`) | null / allocate the node; load fields through it |
| Patterns | `mir/lower/pat.auk` | tag tests through `variant_tag` only (no raw `Sel.Tag`) |
| In-place rebuild | `mir/lower.auk` (box reuse, ~4600-4740) | reuse the node object itself when unique |
| Refcounting | `progen.rc_fns`, the new release guard | the value is an object pointer: `auk_release` |
| Derived ops | `derive_eq/cmp/hash/show`, element ops, `tov`/`from_value` | through `variant_field` (mostly unchanged) |
| Copies | `box_copy_body`, deep copies for tasks | copy the node |
| Debugger, live reload | `dbg_tables`, `live.auk` layout keys | a new kind of value; a layout change restarts |
| MIR text | `printer.auk`, `reader.auk` | print/read the node type |

The runtime needs no change: the node is an ordinary `K_OBJ` with a drop function.

## Phases

1. **Measure first.** Write the node-pointer version of bst by hand in the runtime dialect
   (`raw` structs and pointers) and compare instruction counts with today's Auk. Stop here if
   the gain is under ~15%.
2. **Predicate and layout.** `niche_enum`, the value type, the node `Agg`; everything else
   still refuses such enums (`mir.bug`), behind `AUK_NICHE=1`.
3. **Construction, match, fields, refcounting.** Enough for bst, `trees`, and the integration
   tests that use recursive enums.
4. **In-place rebuild, derived ops, copies, show.**
5. **Debugger, live reload, MIR text.** Then on by default, flag removed.

Each phase keeps `./build.sh --check --test` green (stage 2 = stage 3). The compiler itself
uses recursive enums (its AST, types), so stage 2 exercises the new representation heavily.

## Risks

- **Bootstrap.** The compiler is built with itself; a wrong niche layout shows up as a broken
  stage 2. The flag lets stage 1 be built without it.
- **Raw and FFI code** that names an Auk enum's layout: raw structs keep their declared layout,
  and `extern` types are opaque, so neither should be affected; to be checked in phase 2.
- **`any` / value conversion** (`tov`, `from_value`) of a niche enum: through the derived
  helpers, but needs tests.
- **Generic enums** (`List<T>`-like user types): the predicate is per instantiated type, like
  `enum_layout` today.
