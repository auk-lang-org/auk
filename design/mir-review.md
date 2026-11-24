# MIR lowering and code generation review: bugs and optimizations

On 2026-11-20, five parallel reviewers went through the typed-program → MIR lowering and the generated helpers. Every area has been reviewed:

| Area | Reproducers |
|---|---|
| `mir/lower.auk` 1–1800 (scopes, cleanup, hold/reown, bind_name, clauses, tail calls, stmt) | `r1/` |
| `mir/lower.auk` 1800–3650 (coerce, calls, extern, show, vtables, compare, places) | `r2/` |
| `mir/lower.auk` 3651–5357 (try, if, reuse_arms, for, let_binds, assert, await) | `r3/` |
| `mir/lower/` (pat, live, ffi, lowlevel) | `r4/` |
| `mir/progen.auk`, `build.auk`, `layout.auk`, `types.auk`, `mir.auk` | `r5/` |

**Status labels** (the state when the review found the problem):
- **CONFIRMED:** a reproducer was run.
- **CONFIRMED in MIR:** the problem shows in the MIR that `auk ir` prints.
- **PLAUSIBLE:** the code reads that way, but no program was run.
- **Seen in code:** read in the source; small enough that no reproducer was needed.
- **Design change:** a larger change to layout, not a local fix.

**Locations** are file and line numbers as of commit `81f6023`, before the fixes. The fixes moved much of `lower.auk`, so look them up in that commit.

**Reproducers** are in `design/mir-review-repros/r<N>/` (sources only; built binaries, `.ir` dumps and logs were left out). B10's `r1/t13*.auk` read standard input; feed them about 300k lines, for example `yes x | head -300000`.

Several bugs come from the move and box-reuse work: B3, B4, B5 and B11 gave correct results with `AUK_NO_MOVES=1`.

## Fix status (2026-11-20)

All 17 bugs are fixed, along with O1 and O2. Every bug has a regression test, listed in the summary table and in each entry. The fixes are uncommitted in the working tree. Branch `fixes-combined` holds the same changes, branched from `81f6023`, so it is one commit (`986278c`, the pg package) behind `main`. A re-review of the fixes found more problems, and a second round fixed those too.
- **Round 1:** B1–B17, O1 and O2 (reachability-driven emission).
- **Round 2 fixed regressions that round 1 introduced:**
  - NaN tuple comparison breaking a user `cmp`.
  - A closure retained on every call when given a `&` argument.
  - Too many loops checking for cancellation on every pass.
  - `auk build` refusing holes in `test` blocks.
  - Constant getters growing the binary by about 23 KB.
  - Maps used as keys becoming quadratic.
- **Round 2 also fixed gaps round 1 missed:**
  - Stored inclusive ranges.
  - B16 through `any S` and map lookups.
  - Evaluation order in tuple-target assignment, user-operator `+=` and `assert` (test `assignments_and_asserts_read_in_order`).
  - `raw let` constant folding: `MIN / -1`, and unsigned `/`, `%` and `>>` (`runtime/test/raw/globals.auk`).
- **Behavior changes:**
  - `let P = x else e =>` on a refutable `T!` is now error E0254 (B8).
  - Constants nothing reachable reads no longer run, and constants start in first-use order (B9, B14).
  - Holes in unreachable dependency code no longer block `auk build` (O2).
  - Operands are now strictly left to right, which needed a change in `packages/graphics/src/font.auk` (B6).
- **Verification:** `./build.sh --check --test` on the merged result passes. Stage 2 and stage 3 are bit-identical, the runtime unit tests pass 72/72, and the integration tests pass 416/416.

## Follow-up (2026-11-24)

The items left open on 2026-11-20, done on branch `mir-review-fixes`:
- **User `hash`:** core has a `Hash` shape (`fn hash(self): int`), never automatic. Next to a user `eq` it is used for map keys and `unique()`; `hash_of(x)` hashes any `Eq` value, for writing one from the fields `eq` looks at. Test `user_hash_next_to_user_eq`.
- **NaN inside lists:** `<` and the rest on lists holding floats are computed in generated code (`pcmp_expr`), so a NaN that decides them makes them false; sorting still uses `auk_arr_cmp` (NaN last). Test `nan_inside_lists_is_unordered`.
- **Cancellation check:** `short_call` trusts a runtime function only from a list of ones that copy, retain and release (`copies_only`); any other is short only when no argument brings user code, and a user's C function never is.
- **`old` anywhere in `ensures`:** `collect_olds` walks the whole expression (`visit`), so `old(e)` in an `if`, block, `match` or closure is taken at entry; it was read after the call. Test `old_inside_nested_ensures`.
- **A caught panic leaked what it unwound:** the lowering marks, at each point, what its scopes own (`mir.Stmt.Cleanup`); codegen makes calls there `invoke`s with landing pads that release it (a chain per cleanup, sharing the enclosing scopes' part); functions are no longer `nounwind` and have unwind tables. The runtime carries a panic to its `catch` by `_Unwind_ForcedUnwind`, and runtime code calling user code (sort) registers what it holds (`auk__hold`). Fallback: a frame without unwind information, or a stack overflow, jumps straight back and leaks as before. `AUK_NO_UNWIND=1` turns it off. Cost: perf suite unchanged (within ±3%); the compiler's `__text` +16%, small programs +50 KB. Linux links `libgcc_s.so.1` for the unwinder (not yet run on Linux). Test `a_caught_panic_releases_what_it_left` (`tests/fixtures/unwind.auk`).

**Optimizations done (2026-11-24):** O3–O16, and O17's field order. Measured: `trees` (tests/perf) 1.80 s → 1.19 s from O14; the rest of the perf suite unchanged within noise (the machine's load was 8–11).
- **O3/O12:** owned values move into lists and maps (`auk_arr_push_own`, new `auk_arr_set_own` and `auk_map_set_own`).
- **O4:** a `for` over an immutable local iterates without a reference of its own.
- **O5/O7:** a `for` iterable is pinned only in the loop; an `is` scrutinee not at all.
- **O6:** shorthand struct fields move (`shorthand_id`).
- **O8:** a map pattern's (and an `err` payload's) entry is found once.
- **O9:** a self tail call passing a parameter on unchanged skips its retain/release.
- **O10:** `stable_root` allows `let` locals in functions with self tail calls (parameters still not); a closure's `return` no longer counts as the function's tail call.
- **O11:** an owned tuple assigned to a tuple of targets moves its fields.
- **O13:** list and map show and list cmp call the runtime directly.
- **O14:** a variant without fields shares one immortal box per variant (made outside task heaps).
- **O15:** copy helpers get real bodies only if the program starts a task or makes a channel (panic stubs otherwise; `auk run --live` and `auk dive` keep them all).
- **O16:** derived `eq` skips a boxed field whose two boxes are the same, when `eq` on it is reflexive (no float, no user `eq` inside).
- **O17 (part):** Auk structs lay out their fields by alignment (`{bool, int, bool}`: 24 → 16 bytes); `raw struct`s, tuples and enum payloads keep declaration order.

**Still open:**
- Types with a user `eq` but no user `hash` still hash to a constant, so maps keyed by them are O(n) per lookup. Writing `fn hash(x: K): int` (with `hash_of`) fixes it.
- O17's niches (`str?` as a nullable pointer, 16 → 8 bytes): a representation change for `T?` throughout lowering, codegen and the runtime's `abi.Opt*` types; not done.
- Catch cleanup on Linux links `libgcc_s.so.1` but hasn't been run there.

## Summary

Tests named without a file are in `tests/runner/src/suite/run.auk`.

| # | Bug | Effect | Found as | Fixed | Test |
|---|---|---|---|---|---|
| B1 | Nested place assignment points into the container before evaluating the index | segfault, broken copy-on-write | CONFIRMED | yes | `places_and_operands_read_in_order` |
| B2 | `&a[i]` argument goes stale when a later argument changes `a` | dangling write, hang, leak | CONFIRMED | yes | `places_and_operands_read_in_order` |
| B3 | Shorthand struct-pattern bindings read the scrutinee after it was moved | wrong output, panic | CONFIRMED | yes | `tests/fixtures/moves.auk` (`shorthand`) |
| B4 | `reuse_arm` moves a binding read inside a loop | wrong output | CONFIRMED | yes | `tests/fixtures/reuse.auk` (`again`) |
| B5 | `move_out` misses two `var` parameters that are the same variable | wrong output | CONFIRMED | yes | `ownership.auk` (`take_and_put_back_falls_back_when_unsafe`) |
| B6 | A local operand is read after a later operand changes it | wrong values | CONFIRMED | yes | `places_and_operands_read_in_order` |
| B7 | Hashing ignores a user-defined `eq` | map keys and `unique()` wrong | CONFIRMED | yes | `hashes_agree_with_eq` |
| B8 | `let Pat = x else e =>` never binds `e` | wrong value | CONFIRMED | yes (now E0254) | `check.auk` (`else_binder_on_refutable_result`) |
| B9 | A top-level `let` that reads itself while being initialized | segfault, wrong value | CONFIRMED | yes | `constants_reading_themselves_panic` |
| B10 | `fn main() = while …` doesn't release per-iteration locals under `auk build` | memory grows unbounded | CONFIRMED | yes | `expression_main_loop_releases_each_iteration` |
| B11 | `reuse_arm` leaks when an argument leaves early | leak | CONFIRMED | yes | `tests/fixtures/reuse.auk` (`early`) |
| B12 | Maps as map keys pass the checker, then panic | runtime panic | CONFIRMED | yes | `hashes_agree_with_eq` |
| B13 | `a..=MAX` never stops | runaway loop | CONFIRMED | yes | `inclusive_ranges_end_at_the_largest_int` |
| B14 | An unused constant can panic at startup | spurious panic | CONFIRMED | yes | `unused_constants_never_run` |
| B15 | NaN inside tuples and structs compares as ordered | edge-case wrong result | CONFIRMED | yes | `places_and_operands_read_in_order` |
| B16 | `short_body` misses user `eq`/`cmp`/`show` | late cancellation | PLAUSIBLE | yes | `loops_reaching_user_eq_check_for_cancel` |
| B17 | Signed `MIN / -1` on fixed-width integers | undefined behavior (raw code only) | PLAUSIBLE | yes | `runtime/test/raw/arith.auk` |

| # | Optimization | Found as | Done |
|---|---|---|---|
| O1 | Parameter moves fail with a header line or a second clause, which makes accumulator code O(n²) | CONFIRMED | yes; test `ownership.auk` (`a_consumed_parameter_is_passed_owned`) |
| O2 | Every non-generic function and constant is emitted, reachable or not | CONFIRMED | yes; test `unused_constants_never_run` |
| O3 | Owned values stored into containers are retained, then released | CONFIRMED in MIR | no |
| O4 | `for` retains a list that can't change | CONFIRMED in MIR | no |
| O5 | A `for` iterable is pinned for the whole function | CONFIRMED in MIR | no |
| O6 | Shorthand struct-literal fields are never moved | CONFIRMED in MIR | no |
| O7 | A local tested with `is` is never moved | CONFIRMED in MIR | no |
| O8 | Borrowed map-pattern bindings redo the hash lookup on each use | CONFIRMED in MIR | no |
| O9 | A self tail call retains and releases a parameter it passes back unchanged | CONFIRMED in MIR | no |
| O10 | `stable_root` and `any_return_tail` are too conservative | PLAUSIBLE | no |
| O11 | Tuple destructuring assignment does an extra retain and release per element | CONFIRMED in MIR | no |
| O12 | `from_value` for lists retains and releases each element once too often | Seen in code | no |
| O13 | One show wrapper per list or map type | CONFIRMED in MIR | no |
| O14 | Variants without fields still get a heap box | PLAUSIBLE | no |
| O15 | Copy helpers are emitted in programs without tasks | PLAUSIBLE | no |
| O16 | Derived `eq` on boxes doesn't check for the same box | PLAUSIBLE | no |
| O17 | Layout keeps declaration order and uses no niches | Design change | no |

---

## Bugs

Each entry describes the problem as found. **Proposed fix** is what the review suggested; **Fixed** says how it ended and where it is tested.

### B1. Nested place assignment points into the container before it evaluates the index
- **Location:** `compiler/src/mir/lower.auk`, `place` Index at 3316–3320 and 3329, and `assign_to` at 3400–3410.
- **Status:** CONFIRMED; segfault, and broken copy-on-write.
- **Problem:** `a[i][j] = v` makes `a` unique and points into it, and only then evaluates `j`.
  - If `j` reassigns `a`, the write lands in freed memory. `a[0][reset(&a)] = "w"` (`r2/t4.auk`) segfaults (exit 139).
  - If `j` copies `a`, the copy shares the element being written. `a[0][keep(&saved, a)] = 99` (`r2/t2.auk`) leaves `saved == [[99, 2], [3]]`; it should still be `[[1, 2], [3]]`. `b[0][keep(&saved2, b)] += 50` does the same through `place`.
- **Proposed fix:** evaluate index expressions that aren't pure into temporaries before calling `lw.place(x)`.
- **Fixed:** indexes on a place's path are evaluated first and settled against the rest. Test `places_and_operands_read_in_order`.

### B2. A `&` argument's place goes stale when a later argument changes its container
- **Location:** `compiler/src/mir/lower.auk:2331–2334`, with `place()` at 3315–3334.
- **Status:** CONFIRMED; dangling write, hang, leak.
- **Problem:** `call` turns `&a[i]` into a raw element pointer right away (`auk_arr_make_unique` + `auk_arr_at` into a `bdecl`). If a later argument reassigns or grows `a`, that buffer is freed or moved, and the callee writes through a dangling pointer. The checker accepts all of these:
  - `h(&a[0], clr(&a))` (`r2/t3d.auk`) hangs at run time. The MIR shows `v7 = auk_arr_at(v5,…); v8 = clr(&v5); h(&*v7, v8)`.
  - `h(&a[0], { a = [[7]] \n 3 })` (`r2/t3b.auk`) also hangs.
  - `setv(&ss[1], { ss = ["only"] \n 3 })` (`r2/t3c.auk`) leaks one object.
- **Proposed fix:** evaluate the `&` places after any later argument that isn't `pure_read`, or have the checker reject this aliasing.
- **Fixed:** the element pointer is taken after the later arguments run. Test `places_and_operands_read_in_order`.

### B3. Shorthand struct-pattern bindings don't pin the scrutinee, so they read it after it was moved
- **Location:** `compiler/src/mir/lower/live.auk:131–163` (`bound`).
- **Status:** CONFIRMED; wrong output or panic. Correct with `AUK_NO_MOVES=1`.
- **Problem:** the `Struct` case recurses into `f.pat` only when it is `some`. It never looks at shorthand fields (`P { name, .. }`), whose locals are in `t.struct_pats[p.id].fields[k].1`. (`pat.auk:pat_locals` does check that table.)
  - So `binds_of` comes back empty, and the scrutinee isn't pinned for that arm (`live.auk:376–384`). The arm can move the scrutinee.
  - Meanwhile `match_` (`lower.auk:4069/4083`) still binds the shorthand name as a borrowed place (`pat.auk:286–288`). After the move, the name reads a zeroed variable.
- **Reproducer** (`r4/t14.auk`):
  ```
  struct P { name: str, xs: [int] }
  fn keep(p: P): [P] { var out: [P] = []
    out.push(p)
    out }
  fn first(p: P): int = match p {
    P { xs, .. } => {
      let all = keep(p)
      xs[0] + all.len()
    }
  }
  // first(P { name: "a", xs: [41, 2] })
  ```
  - `auk run` panics with "index 0 out of range for length 0". It should print 42.
  - `r4/t11.auk` shows the same with a `str` field: it prints `name=` instead of `name=alice`.
- **Proposed fix:** in `bound`, also add the shorthand locals from `lv.t.struct_pats.get(p.id)`, as `pat_locals` does. This also makes the `For` and `Let` kill sets complete; today they miss these locals, which is only over-conservative.
- **Fixed:** test `shorthand` in `tests/fixtures/moves.auk`.

### B4. `reuse_arm` moves a binding out of its box even when the read runs more than once
- **Location:** `compiler/src/mir/lower.auk:4197–4214`
- **Status:** CONFIRMED; wrong output. Correct with `AUK_NO_MOVES=1`.
- **Problem:** `reuse_arm` decides a binding can be moved by counting how often its name appears in the new fields (`n != 1`). That counts source text, not how often the read runs. If the single mention is inside a `for` or `while` in an argument, the first pass moves the value out and zeroes the box, so later passes read `Nil`/`Leaf`. Closures are not affected; only loops in the same frame are.
- **Reproducer** (`r3/loopmove.auk`):
  ```
  Cons(h, t) => Cons(h, { var acc = Nil
                          for i in 0..3 { acc = keep(t) }
                          acc })
  ```
  `len(f(3-element list))` prints 1; it should print 3.
- **Proposed fix:** don't move when the mention is inside a loop, or use the last-use analysis in `live.auk` instead of counting names.
- **Fixed:** test `again` in `tests/fixtures/reuse.auk`.

### B5. `move_out` misses two `var` parameters that are the same variable
- **Location:** `compiler/src/mir/lower.auk:1733`
- **Status:** CONFIRMED; wrong output.
- **Problem:** the check that an index's variables don't change before the element is put back compares names only. If the index is a `var` parameter, and the code in between changes another `var` parameter that was passed the same variable, the check misses it. The element is taken from the old index and stored at the new one, and a hole (a zero) stays in the list.
- **Reproducer** (`r1/t9.auk`):
  ```
  fn f(k: var int, j: var int) { var items = ["a"+"1","b"+"2","c"+"3"]; var g = items[k]; g += "!"; j += 1; items[k] = g; print(items) }
  main: var x = 0; f(&x, &x)
  ```
  It prints `["", "a1!", "c3"]`; it should print `["a1", "a1!", "c3"]`.
- **Also likely:** the `var g = m.get(k) else d` form uses the same check (not run).
- **Proposed fix:** when an index name is a `var` parameter, count any change to any `var` parameter in between (assignment or `&`) as changing it.
- **Fixed:** the element is copied, as before the move work, when a `var` parameter may alias. Test `take_and_put_back_falls_back_when_unsafe` in `tests/runner/src/suite/ownership.auk`.

### B6. A plain local operand is read after a later operand changes it
- **Status:** CONFIRMED except the last item; wrong values.
- **Problem:** commit 81f6023 ("read an operand before later ones that change its variable") added `settle` to list and tuple literals and to call arguments without `&`. These places still read the local only when it's used, after later operands have run:
  - **`binary`** (`lower.auk:3012`, `3020`):
    - `x == { x = 2 \n 2 }` gives true; it should be false.
    - `y + { y = 10 \n 1 }` gives 11; it should be 2.
    - `s + { s = "zz" \n "b" }` gives "zzb"; it should be "ab".
  - **`index`** (`lower.auk:3243`): `xs[{ xs = [7, 8, 9] \n 0 }]` gives 7; it should be 1.
  - **Map literal** (`lower.auk:2156–2159`), which has no `settle` at all: `{ k: { k = "q" \n 1 } }` gives `{"q": 1}`; it should be `{"k": 1}`.
  - **Call with a `&` argument** (`lower.auk:2346`, `2370`): the `any_ref` path skips `settle`. `g(n, &z, { n = 5 \n 1 })` returns 5 and sets z to 6; it should return 1 and set z to 2 (`r2/t3a.auk`).
  - **Closure callee** (`lower.auk:2313`): the comment says it is evaluated before its arguments, but it is read at call time. `cl({ cl = other \n 1 })` calls the new closure and prints "B1" instead of "A11" (`r2/t9.auk`).
  - **Range** (`lower.auk:1948–1952`): `lo` is copied into `i` only after `hi` runs. With `a = 1`, `for i in a..{ a = 3 \n 4 }` prints only 3 (`r2/t9.auk`).
  - **Not run at review time:** slice (1901–1903) and the `str(cs[a..b])` fast path (2297–2299) have the same pattern.
- **Reproducers:** `r2/t1.auk` covers `binary`, `index` and the map literal; the other cases name their files above.
- **Proposed fix:**
  - `settle(lv, [r])` in `binary` and `compare`.
  - Settle `x` against `[i]` in `index`.
  - Settle map keys and values against what comes after them.
  - Settle the callee against the arguments.
  - Copy `lo` before evaluating `hi`.
- **Fixed:** all of the above, including slices and the `str(cs[a..b])` fast path. Test `places_and_operands_read_in_order`.

### B7. Hashing ignores a user-defined `eq`, so map keys and `unique()` break
- **Location:** `compiler/src/mir/progen.auk:1895` (`hash_fn`), `:1936` (`derive_hash`) and `ops()` at `:1287`.
- **Status:** CONFIRMED; wrong output.
- **Problem:** `eq_fn` uses the user's `eq` (through `user_impl(Eq, t)`), but `hash_fn` always derives a hash over every field. Values the user's `eq` calls equal can therefore hash differently. Any key that contains such a type is affected too, such as `[K]` or a struct with a `K` field.
- **Reproducer** (`r5/h1.auk`): `struct K { name: str, junk: int }` with `fn eq(a: K, b: K) = a.name == b.name`.
  - 50 inserts of `K{name:"x", junk:i}` into a map give `m.len() == 50`; it should be 1.
  - `[K{"a",1}, K{"a",2}].unique().len()` gives 2; it should be 1.
- **Proposed fix:** when `t` or any part of it has a user `Eq` impl, return a hash that agrees with it (for example a constant 0) instead of deriving one.
- **Fixed:** with a constant hash, so maps keyed by such types were O(n) per lookup; a user `hash` hook followed on 2026-11-24 ("Follow-up"). Test `hashes_agree_with_eq`.

### B8. `let Pat = x else e => …` never binds `e` when the pattern is refutable
- **Location:** `compiler/src/mir/lower.auk:4618–4650`
- **Status:** CONFIRMED; wrong value.
- **Problem:** the `UnwrapRefutable` path never handles `info.binder`. It always releases the error and never calls `bind_err`. The checker accepts the binder (`check_ops.auk` ~1740, `else_binder`), so `e` is a zero error.
- **Reproducer** (`r3/binder.auk`): `let A(s) = r(n) else e => { return "refut err: {e}" }`, with `r` failing with "boom".
  - It prints `refut err: ` with nothing after it.
  - The irrefutable form `let x = r(n) else e =>` prints `boom`, as expected.
- **Proposed fix:** call `bind_err` when `!okv`. The checker must also decide what `e` means when the value was ok but the pattern didn't match; rejecting a binder there is simplest.
- **Fixed:** by rejecting it. A binder on a refutable pattern over `T!` is now error E0254, because when the value is ok but isn't an `A` there is no error for `e`. Test `else_binder_on_refutable_result` in `tests/runner/src/suite/check.auk`.

### B9. Reading a top-level `let` while it is still being initialized gives a zero value or crashes
- **Location:** `compiler/src/mir/progen.auk:535–556` (`const_getter`).
- **Status:** CONFIRMED; segfault in one case, wrong value in the other.
- **Problem:** when the constant's state is 1 (being computed), the getter just returns the global, which still holds a zero value. A cycle is only detected in imprint-evaluation mode.
- **Reproducers:**
  - `r5/g3.auk`: a `(int) => int` constant whose initializer reads itself segfaults (exit 139).
  - `r5/g1.auk`: two `str` constants that depend on each other print A="ab", B="b" with no error. Following the definitions, B should be "ba".
- **Proposed fix:** panic with "constant X depends on itself" when the state is 1, in every mode.
- **Fixed:** test `constants_reading_themselves_panic`. Constants now also start in first-use order (see "Behavior changes").

### B10. `fn main() = while/loop {…}` doesn't release each iteration's locals under `auk build`
- **Location:** `compiler/src/mir/lower.auk:369`, with 1207.
- **Status:** CONFIRMED; memory grows without bound in release builds.
- **Problem:** `pop` treats any scope that ends at index `exit_scope` as the end of `main`. When `main` has an expression body, the `while`/`loop` body's scope sits at that index. So each iteration's locals are released only when `auk_exit_fast == 0`: `auk ir --release` shows `if (auk_exit_fast == 0) auk_release(v6);` inside the loop.
- **Reproducers:**
  - `r1/t13.auk`: `fn main() uses env = while env.read_line() != none { let s = "abcdefghij".repeat(100) + "{1}" ... }`. Built with `auk build` and fed 300k lines, it peaks at 431 MB.
  - `r1/t13e.auk`: the same body inside a block-bodied `main` peaks at 6 MB.
- `AUK_LEAK_CHECK` can't catch this, because it runs with `auk_exit_fast == 0`.
- `for` loops were not affected in testing.
- **Proposed fix:** set `exit_scope` only for block bodies (or wrap an expression body in its own block scope), or clear it after the first matching pop.
- **Fixed:** only what `main`'s own body block holds is left to the process's exit. Test `expression_main_loop_releases_each_iteration`.

### B11. `reuse_arm` leaks when an argument leaves early
- **Location:** `compiler/src/mir/lower.auk:4216–4230`
- **Status:** CONFIRMED; leak. Clean with `AUK_NO_MOVES=1`.
- **Problem:** each new field value is stored with `lw.decl(ft, o)`, owned but not registered for cleanup. Contents moved out of boxes are held only in those values. A `?`, `return`, `break`, `continue` or caught panic inside a later argument skips releasing them.
- **Reproducer** (`r3/tryreuse.auk`): `let r = match t { Node(l, x, r) => Node(r, x, { let q = h(ok)?; l }) }`. `AUK_LEAK_CHECK=1` reports "leak: 2 runtime object(s)" and exits 102.
- **Proposed fix:** register each value for cleanup until `variant_new_pre` consumes it, or turn reuse off when any argument can leave early.
- **Fixed:** test `early` in `tests/fixtures/reuse.auk`.

### B12. Maps used as map keys pass the type checker, then panic at runtime
- **Location:** `compiler/src/mir/progen.auk:1898` (`hash_fn` returns none for `Map`) and `ops()` at `:1287`, which leaves the hash slot null.
- **Status:** CONFIRMED; runtime panic.
- **Problem:** the docs say `Eq` gives you map keys, and `can(Eq)` accepts maps, but no hash function is generated for a map.
- **Reproducers:**
  - `r5/h4.auk`: `{{str: int}: int}` panics with `auk_map_new: key type needs hash and eq`.
  - `r5/h2.auk`: `{[{str:int}]: int}` and `[[{..}],[{..}]].unique()` panic with `element type has no hash`.
- **Proposed fix:** `derive_hash` already uses 0 for a map *field*. The ops table should do the same: a constant-hash function whenever `eq_fn` exists.
- **Fixed:** maps now get a real hash rather than a constant (round 2: a constant hash made maps used as keys quadratic). Test `hashes_agree_with_eq`.

### B13. An inclusive range ending at the largest int never stops
- **Location:** `compiler/src/mir/lower.auk:4320–4339`, and `counted_open` at 4448–4484.
- **Status:** CONFIRMED; runaway loop.
- **Problem:** `for i in a..=b` steps with `i + 1` and tests `i <= end`. When `end` is the largest int, `i` wraps to a negative number and the test stays true. Both loop forms do this, the blocked one and the plain one.
- **Reproducers:**
  - `r3/incl.auk`: `for i in (m-2)..=m` with `m = 9223372036854775807` reaches `i = -9223372036854775801`.
  - `r3/incl3.auk`: the blocked form runs 11+ times instead of 3.
- **Proposed fix:** test `i == end` before stepping, or stop when the step would wrap.
- **Fixed:** in both loop forms and for a stored range (`let r = a..=b`, round 2). Test `inclusive_ranges_end_at_the_largest_int`.

### B14. An unused constant can panic the program at startup
- **Location:** `compiler/src/mir/build.auk:68–80`; the cause is O2.
- **Status:** CONFIRMED.
- **Problem:** every constant is computed at startup, whether or not the program reads it.
- **Reproducer** (`r5/g4.auk`): a never-read `let BAD = [1,2][5]` panics the program at startup.
- **Proposed fix:** emit and initialize only what is reachable (O2).
- **Fixed:** by O2. Test `unused_constants_never_run`.

### B15. NaN compares inconsistently once it is inside a tuple or struct
- **Location:** `compiler/src/mir/lower.auk:3061–3068` (`rel`).
- **Status:** CONFIRMED; edge case.
- **Problem:** `rel` maps `<`, `>` and `>=` onto a three-way `cmp`, which can't express "unordered". So `(nan, 1) > (1.0, 1)` and `>=` are true, while `nan > 1.0` is false (`r2/t12.auk`). Equality is fine.
- **Fixed:** NaN inside a tuple is unordered, as on its own. Round 2 fixed a regression where a user `cmp` returning a negative int other than -1 broke the ordering. NaN inside lists followed on 2026-11-24 ("Follow-up"). Test `places_and_operands_read_in_order`.

### B16. `short_body` misses user code that operators and interpolation run
- **Location:** `compiler/src/mir/lower.auk:4505–4517`
- **Status:** PLAUSIBLE.
- **Problem:** only `Call`, `MethodCall`, `Pipe` and `OptChain` count as calls. But `==`/`!=` can reach a user `eq`, `<`/`>` a user `cmp`, and `"{x}"` a user `show`. So `for x in xs { if x == y { n += 1 } }` is treated as short and checks for cancellation only once every 1024 iterations. A slow `eq` delays cancellation.
- **Proposed fix:** treat a `Binary` comparison or an `Interp` on a type with a user-defined shape function as a call.
- **Fixed:** including through `any S` and map lookups (round 2). Loops that compare only with derived equality, or call only runtime functions that never compare, still run in blocks. Test `loops_reaching_user_eq_check_for_cancel`.

### B17. Signed `/` and `%` on fixed-width integers can hit undefined behavior
- **Location:** `compiler/src/mir/lower/lowlevel.auk:53–58`
- **Status:** PLAUSIBLE. Only the runtime's `uses raw` code can reach it, because user code can't name `i32`/`i64`.
- **Problem:** only division by zero is guarded. `MIN / -1` and `MIN % -1` go to LLVM `sdiv`/`srem`, where they are undefined behavior. That contradicts the comment saying integers wrap.
- **Proposed fix:** guard a `-1` divisor, giving `MIN` for `/` and 0 for `%`.
- **Fixed:** test in `runtime/test/raw/arith.auk`. Round 2 made `raw let` constant folding agree (`runtime/test/raw/globals.auk`).

---

## Optimizations

### O1. Parameter moves never happen with a header line or in a second or later clause, which makes accumulator code O(n²)
- **Location:** `compiler/src/mir/lower.auk:469` (`sole_local`). `reuse_arms` (`:4131`) fails the same way.
- **Status:** CONFIRMED. **Done**; test `a_consumed_parameter_is_passed_owned` in `tests/runner/src/suite/ownership.auk`.
- **Problem:** `sole_local` scans every local in `lw.f.locals`, including ones whose scope has ended. Header parameters (bound at :795) and earlier clauses' parameters (:1201) are bound to the same variable, so the check always fails. Meanwhile `param_modes` still makes these parameters owned: callers move them in, the body retains them, and each `push` copies the list.
- **Evidence:**
  - `r1/t14.auk`: `fn go(acc: [int], 0) = acc` plus `fn go(acc, n) { var a = acc; a.push(n); go(a, n-1) }` makes 20,000 copy-on-write copies for n=20000. The same logic in a single clause (`go1`) makes none.
  - `r1/t8.auk`: a function with a header plus one clause (`hdr`) and one with a second clause (`two`) together make 199,999 copies. The plain version (`one`) makes none.
  - The MIR shows `auk_retain(v2); v6 = v2; auk_arr_push(&v6, …)`.
- **Proposed fix:** check only the locals currently in scope, for example by saving and restoring `lw.f.locals` around each clause and after the header's `requires`.

### O2. Every non-generic function and constant is emitted, reachable or not
- **Location:** `compiler/src/mir/build.auk:68–80`, which emits all of `tp.instances`. `check_shapes.monomorphize` makes an instance of every non-generic function and constant.
- **Status:** CONFIRMED. **Done**; emission is now driven by reachability. Test `unused_constants_never_run`.
- **Problem:** hello-world's MIR has about 38 functions, including core's audio `play`, `beep`, `present_rect` and `next_event`. Its `dk_init` builds `play`'s error string and runs `dk_const1_pi()`. Besides the cost in size and startup time, this causes B14.
- **Proposed fix:** drive emission from the roots (main, tests, exports) through the existing `inst_fn` queue.

### O3. Owned values stored into containers are retained, then released
- **Status:** CONFIRMED in MIR (`r2/t5.auk`, `r2/t6.auk`).
- **Problem:**
  - **List literal** (`lower.auk:2138–2142`): each owned element goes through `auk_arr_push`, which retains it, and is then released. For a list of structs, the `dk_rcN_release(v10)` after the push also costs one retain and one release per counted field.
  - **Map literal** (`lower.auk:2160`), **`m[k] = v`** (3406) and **`xs[i] = v`** (3413) do the same through `auk_map_set` and `auk_arr_set`.
- **Proposed fix:**
  - List literals: use `auk_arr_push_own`, which already exists and which `call_extern` uses.
  - The other three: add `_own` variants of `auk_map_set` and `auk_arr_set` to the runtime.

### O4. A `for` over a list that can't change still retains and releases it
- **Location:** `compiler/src/mir/lower.auk:4342–4348`
- **Status:** CONFIRMED in MIR (`r3/forret.auk`).
- **Problem:** `for x in xs` over an immutable parameter or local always emits `auk_retain(v1) … auk_release(v3)`, because `hold` → `own` retains anything borrowed. That retain only guards against the body changing the list.
- **Proposed fix:** when `stable_root(iter)` holds (as `match_` already checks), or a `Scan` of the body shows `xs` is never changed, use the list's own pointer. Hot nested loops gain the most.

### O5. A `for` loop's iterable is pinned for the whole function, not just during the loop
- **Location:** `compiler/src/mir/lower/live.auk:56`
- **Status:** CONFIRMED in MIR (`r4/t15.auk`).
- **Problem:** `for x in xs {..}; xs` retains `xs` at the return instead of moving it. The loop already holds its own retained copy of the iterable (`r4/t10.auk`), so moving the value after the loop is safe. Returning or passing on a list right after iterating it is a common pattern.
- **Proposed fix:** pin only while the loop runs, as `Match` pins only during the arm.

### O6. Shorthand struct-literal fields are never moved
- **Location:** `compiler/src/mir/lower/live.auk:213–218` and `336–346`.
- **Status:** CONFIRMED in MIR (`r4/t13.auk`).
- **Problem:** `P { name, xs }` emits two `auk_retain`s at construction and two `auk_release`s at the end of the scope, while the explicit form `P { name: name, xs: xs }` moves both. The pass matches shorthand fields to locals by name across all of the function's locals, which is imprecise and blocks the move.
- **Proposed fix:** use the checker's resolved local for each shorthand field, and treat it like a `Name`. This is closely related to B3.

### O7. A local tested with `is` is never moved anywhere in the function
- **Location:** `compiler/src/mir/lower/live.auk:53–58`
- **Status:** CONFIRMED in MIR (`r4/t15.auk`).
- **Problem:** the root of every `Is` is pinned for the whole function, but `is` can't bind names (error E0263), so nothing borrows from it. With `let o = [..]; if o is [] {..}; o`, the function retains `o` and later releases it, where the same function without the `is` moves it.
- **Proposed fix:** drop the `Is` pin.

### O8. Borrowed map-pattern bindings redo the hash lookup on every use
- **Location:** `compiler/src/mir/lower/pat.auk:313`, with `bind_local`'s borrow path (`pat.auk:407`).
- **Status:** CONFIRMED in MIR (`r4/t6.auk`).
- **Problem:** a borrowed binding is the place `*(T*)auk_map_find(m, key)`, and the whole expression is substituted at every use. `{"a": x} => x.len()+x.len()+x.len()` emits four `auk_map_find` calls: the test plus three uses.
- **Also likely:** `err(..)` payload bindings behave the same way through `auk_err_payload` (`pat.auk:339`); not tested.
- **Proposed fix:** store the found pointer once in a temporary, and borrow `*tmp`.

### O9. A self tail call retains and releases a parameter it passes back unchanged
- **Location:** `compiler/src/mir/lower.auk:1544–1559` (`tail_call`).
- **Status:** CONFIRMED in MIR (`r1/t1.auk`).
- **Problem:** `early(xs, n + 1)` produces `auk_retain(v2); v23 = v2; … auk_release(v2); v2 = v23;` on every iteration. The move doesn't apply because `xs` is also a `for` root, which the last-use analysis pins (see O5).
- **Proposed fix:** when argument k is just a read of parameter k, skip both the retain and the release. That saves one pair per iteration in any tail-recursive function that passes a parameter through.

### O10. `stable_root` and `any_return_tail` are too conservative
- **Status:** PLAUSIBLE; not measured.
- **Problem:**
  - **`stable_root`** (`lower.auk:4048`) turns off borrowed `match` bindings for the whole function whenever it has a self tail call. That includes `let` locals the call never reassigns. Parameters may be safe too, since `tail_call` computes all new arguments before releasing or reassigning them. As a result, tree walks with an accumulator pay a retain and release for every binding.
  - **`any_return_tail`** (`lower.auk:1464`) also looks at `return`s inside closure bodies. A `return f(..)` in a lambda therefore turns on tail mode for the outer function. That costs an extra retain and release of every parameter at entry, and switches `stable_root` off.

### O11. A tuple destructuring assignment does an extra retain and release per element
- **Location:** `compiler/src/mir/lower.auk:3390–3394` (`assign_to` Tuple).
- **Status:** CONFIRMED in MIR (`r2/t10.auk`).
- **Problem:** each element of an owned tuple temporary is retained again, then the whole tuple is released. `(a, b) = (b, a)` on strings emits 4 retains and 4 releases where 2 of each would do.
- **Proposed fix:** move the fields out when `v.owned`.

### O12. `from_value` for lists retains and releases each element once too often
- **Location:** `compiler/src/mir/progen.auk:2265–2269`
- **Status:** Seen in code.
- **Problem:** it calls `auk_arr_push` and then releases its own temporary.
- **Proposed fix:** use `auk_arr_push_own`.

### O13. One show wrapper per list or map type (and cmp per list type)
- **Location:** `compiler/src/mir/progen.auk:1409` (`derive_show`) and `:1838` (`derive_cmp` on `List`).
- **Status:** CONFIRMED in MIR; `r5/i2.auk` produced six identical copies.
- **Problem:** the generated helper's whole body is `return auk_arr_show(v)` or `auk_map_show(v)`.
- **Proposed fix:** have `show_fn` return `FRef.Rt("auk_arr_show")` or `FRef.Rt("auk_map_show")` directly, as `eq_fn` already does for lists.

### O14. Recursive enums allocate a box even for variants without fields
- **Location:** `compiler/src/mir/progen.auk:817` (`box_new`).
- **Status:** PLAUSIBLE; seen in MIR (`r5/d1.auk`, `dk_f21_mk`), not measured.
- **Problem:** `box_new` always calls `auk_obj_alloc`, so `T.N(T.L, x, T.L)` allocates two boxes just to hold `L`.
- **Proposed fix:** share one immortal box per variant without fields.

### O15. Copy helpers are emitted even in programs that never use tasks
- **Location:** `box_ty` and `ops()` in `compiler/src/mir/progen.auk`.
- **Status:** PLAUSIBLE size win; in the MIR of `r5/d1.auk`, 17 of 106 functions were copy helpers.
- **Problem:** `box_ty` always builds `DkBox*_copy`, which pulls in a tree of `dk_copy*` functions, and `ops()` always emits `_copy`. The alloc calls and ops tables reference them, so they can't be dead-stripped.
- **Proposed fix:** emit copy helpers only when the program uses tasks.

### O16. Derived `eq` on boxed fields doesn't check for the same box first
- **Status:** PLAUSIBLE.
- **Problem:** copy-on-write sharing makes identical boxes common, so a same-pointer check would make equality on shared trees O(1).
- **Caveat:** NaN would then compare equal to itself, so skip the check for types that contain floats.

### O17. Layout keeps declaration order and uses no niches
- **Location:** `compiler/src/mir/layout.auk:204` (`struct_of`) and `compiler/src/mir/types.auk`.
- **Status:** Design change.
- **Problem:**
  - `struct {bool, int, bool}` takes 24 bytes; reordered, it would take 16.
  - `str?` is `{bool, ptr}` (16 bytes); using null for "none" would make it 8.
- **Effect:** reducing these would cut memory use widely.

---

## Checked and found sound

**`lower.auk` 1–1800:**
- **Early exits** (`return`/`break`/`continue`/`fail`) partway through literals, calls, closures, structs, variants and map stores.
- **Tail calls** from inside `for`, `while` and `match`, and with swapped or `var` parameters.
- **Other paths:**
  - or-patterns with guards
  - the `ensures`, `old` and `result` wrappers
  - `move_out` with a shared container or a shadowed index
- **Cosmetic:** release code is still emitted after `goto dk_tail` and after returns. It never runs, and LLVM drops it.

**`lower.auk` 1800–3650:**
- **Copy-on-write** through struct, list, map and tuple paths, and through boxed recursive fields.
- **`s += s` and `l += l`.**
- **Argument ownership** in `any S` vtable calls and closure calls, with no leaks.
- **`f(x, x)`:** the last-use analysis refuses to move a local that is mentioned twice in one statement.
- **`show_of` and `compare`** use the borrowing wrapper (`inst_fn`). That is correct; at most it misses a move.

**`lower.auk` 3651–5357:**
- **`reuse_arm`:**
  - The refcount check on each box happens before it is reused.
  - A shared box gets a fresh box.
  - Swapped fields move into each other correctly.
  - Reading the scrutinee inside the arm is handled.
  - Variant sizes match.
- **`?` early return:** the list form doesn't leak, and neither does `?` inside struct, list, tuple or call arguments.
- **`for` loops:** `break`/`continue`, changing the collection inside map and channel loops, and moving elements.
- **let-else** on Option, Result and enums.
- **`await any`:** the ok, panic, `T!` and single-task cases.
- **Not checked:** `collect_olds` doesn't look inside blocks, if, match or closures; this was not tested.

**`mir/lower/` (pat, live, ffi, lowlevel):**
- **Last-use analysis in loops:** a read reached again, `continue`/`break`, `while` conditions, and the fixpoint.
- **Closures** capture by value. A move inside a closure doesn't zero the captured copy across calls.
- **Contracts:** `ensures` and `old()` with owned parameters.
- **Borrowed reads still pending in the same statement** are copied first by `settle`.
- **Other cases:**
  - mutating the iterable inside a `for`
  - reuse arms that swap, duplicate or nest fields
  - returning a borrowed binding
- **Nested or-patterns** don't parse, so the `bind_or` path for them is unreachable.
- **FFI:**
  - Integer narrowing and widening are correct.
  - Out-params only accept `var str?`, which starts as NULL.
  - String temporaries live through the call.

**Generated helpers and layout (progen, build, layout, types):**
- **Refcounting and leaks:** drop, retain and copy for recursive enums, tuples inside enums, closures in enums, and mutually recursive structs.
- **Copy-on-write** of boxed fields, including through lists and constants.
- **Tasks and conversions:**
  - deep copy across a task boundary
  - `from_value` cleanup on errors
  - imprints
- **Floats:** -0.0 and 0.0 hash the same, and `eq` agrees.
- **Comparing against a variant without fields:** a user `eq` is respected.
- **C ABI classification** looks right on both architectures.
