/// Recovery points for `catch` and task threads (was runtime/c/catch.c, ported line by line;
/// the module isn't `catch`, a keyword, so that stack.auk can call it by path).
///
/// A thread keeps a stack of recovery points (setjmp buffers); a panic (rc.auk auk__panic) on a
/// thread with one records its message here and goes back to the innermost one instead of
/// ending the process. It gets there by a forced unwind (the platform unwinder: libunwind,
/// libgcc_s): the landing pads of the generated functions it leaves release what they own
/// (`mir.Stmt.Cleanup`), and at the recovery point's frame the stop function jumps to it. If
/// the unwind can't get there (a frame without unwind information) it jumps straight back,
/// and what the aborted code owned leaks (bounded per panic), as before. Either way `var`
/// state it was changing stays half-changed. A stack overflow always jumps straight back (its
/// handler runs on the alternate signal stack).
///
/// This is the runtime's only use of setjmp/longjmp; keep it that way (docs/lowlevel.md,
/// section 7). C's `sigsetjmp(jb, 0)`/`siglongjmp` are `raw.setjmp`/`raw.longjmp` here: libc's
/// `_setjmp`/`_longjmp`, which don't save or restore the signal mask either.
///
/// stack.auk's stack-overflow handler reaches the same frames through `auk__catch_active`,
/// `auk__catch_top_addr` and `auk__catch_throw_overflow`.

// the rest of the runtime (C, or another module's `export fn`, which such an `extern fn` resolves to)
extern fn auk__sb_put_cstr(b: raw.Ptr<abi.StrBuf>, s: raw.Ptr<u8>) = "void auk__sb_put_cstr(void *, const char *)"
extern fn auk__err_sb(b: raw.Ptr<abi.StrBuf>): raw.Ptr<abi.Err> = "void *auk__err_sb(void *)"
// libc
extern fn strlen(s: raw.Ptr<u8>): usize = "size_t strlen(const char *)"
// the unwinder (C's <unwind.h>)
extern fn forced_unwind(e: raw.Ptr<()>, stop: raw.Fn<(i32, i32, u64, raw.Ptr<()>, raw.Ptr<()>, raw.Ptr<()>) => i32>, param: raw.Ptr<()>): i32 =
  "int _Unwind_ForcedUnwind(void *, void *, void *)"
extern fn unwind_cfa(ctx: raw.Ptr<()>): usize = "uintptr_t _Unwind_GetCFA(void *)"

/// <unwind.h>'s _UA_END_OF_STACK and _URC_NO_REASON.
raw let UA_END_OF_STACK: i32 = 16
raw let URC_NO_REASON: i32 = 0

/// The `_Unwind_Exception` of the panic being carried (32 bytes, 16-aligned: `exc`); its
/// class is "AUK\0PNC\0", and it has no cleanup function (nothing catches it but the stop
/// function).
raw thread var exc_buf: [u64; 6] = [0, 0, 0, 0, 0, 0]

raw struct CatchFrame {
  jb: raw.JmpBuf,
  prev: raw.Ptr<CatchFrame>,
}

raw thread var top: raw.Ptr<CatchFrame> = raw.null()
/// The panic being carried to a recovery point (malloc'd; taken by auk__catch_take).
raw thread var caught_msg: raw.Ptr<u8> = raw.null()
raw thread var caught_loc: raw.Ptr<u8> = raw.null()
/// The panic being carried is a stack overflow (its strings are made by auk__catch_take).
raw thread var caught_overflow: bool = false

export fn auk__catch_run(f: raw.Fn<(raw.Ptr<()>, raw.Ptr<()>) => ()>, env: raw.Ptr<()>, out: raw.Ptr<()>): i32 uses raw {
  // uninitialized, as C's `CatchFrame fr` (setjmp fills jb)
  var fr: CatchFrame
  fr.prev = top
  run_at(raw.addr_of(&fr), f, env, out)
}

/// auk__catch_run's body after the frame is made. It calls raw.setjmp, so the compiler makes
/// it `optnone noinline` (its locals hold their last values after the jump back); the frame
/// itself is in the caller's memory, as in C. Split from auk__catch_run so that only this part
/// is unoptimized.
fn run_at(fr: raw.Ptr<CatchFrame>, f: raw.Fn<(raw.Ptr<()>, raw.Ptr<()>) => ()>, env: raw.Ptr<()>, out: raw.Ptr<()>): i32 uses raw {
  // _setjmp: no signal-mask syscall per catch (C's sigsetjmp savemask 0)
  if !raw.setjmp(raw.field_addr(fr, .jb)) {
    top = fr
    f(env, out)
    top = fr.prev
    return 0
  }
  top = fr.prev
  forget_holds(fr)
  1
}

pub export fn auk__catch_active(): i32 uses raw = if top.is_null() { 0 } else { 1 }

/// Where the innermost recovery point lives (0: none).
pub export fn auk__catch_top_addr(): usize uses raw = usize(top.int())

fn copy_bytes(p: raw.Ptr<u8>, n: usize): raw.Ptr<u8> uses raw, ffi {
  let s: raw.Ptr<u8> = raw.cast(rc.auk__xmalloc(n + 1))
  raw.copy(s, p, n)
  s.at(n) = 0
  s
}

/// What runtime code holds while it calls user code that may panic (an element's `cmp`, `eq`,
/// `hash` or `show`): the object (released) or memory (freed), and the address of a local of the
/// frame that holds it. Runtime code has no landing pads; a panic carried past that frame lets
/// these go instead. At most `HOLDS`; more aren't held (they leak on a panic).
raw let HOLDS: i64 = 16
raw thread var hold_p: [usize; 16] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
raw thread var hold_at: [usize; 16] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
raw thread var hold_free: [u8; 16] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
raw thread var hold_n: i64 = 0

/// Hold `p` (an object to release, or with `free` memory to free) for the frame with the local
/// at `at`, until `auk__unhold`.
pub export fn auk__hold(p: raw.Ptr<()>, free: bool, at: raw.Ptr<()>) uses raw {
  let k = hold_n
  hold_n += 1
  if k >= HOLDS { return }
  raw.cast<usize>(raw.addr_of(&hold_p)).at(k) = usize(p.int())
  raw.cast<usize>(raw.addr_of(&hold_at)).at(k) = usize(at.int())
  raw.cast<u8>(raw.addr_of(&hold_free)).at(k) = if free { 1 } else { 0 }
}

/// Stop holding the last `n` (its frame is done with them).
pub export fn auk__unhold(n: i64) uses raw { hold_n -= n }

/// Let go of what the frames below the recovery point `fr` hold.
fn drop_holds(fr: raw.Ptr<CatchFrame>) uses raw, ffi {
  while hold_n > 0 {
    let k = hold_n - 1
    if k < HOLDS {
      let at = raw.cast<usize>(raw.addr_of(&hold_at)).at(k)
      if i64(at) > fr.int() { return }
      let p: raw.Ptr<()> = raw.from_int(i64(raw.cast<usize>(raw.addr_of(&hold_p)).at(k)))
      if raw.cast<u8>(raw.addr_of(&hold_free)).at(k) != 0 { raw.free(p) } else { rc.release(p) }
    }
    hold_n = k
  }
}

/// Forget (leak) what the frames below the recovery point `fr` hold: after a jump that
/// couldn't let them go (a stack overflow's, from the signal handler).
fn forget_holds(fr: raw.Ptr<CatchFrame>) uses raw {
  while hold_n > 0 {
    let k = hold_n - 1
    if k < HOLDS && i64(raw.cast<usize>(raw.addr_of(&hold_at)).at(k)) > fr.int() { return }
    hold_n = k
  }
}

/// Go back to the innermost recovery point with this panic, unwinding the frames in between.
pub export fn auk__catch_throw(loc: raw.Ptr<u8>, msg: raw.Ptr<u8>, n: usize): never uses raw, ffi {
  raw.free(caught_msg)
  raw.free(caught_loc)
  caught_msg = copy_bytes(msg, n)
  caught_loc = copy_bytes(loc, strlen(loc))
  drop_holds(top)
  let base = raw.addr_of(&exc_buf).int()
  let e: raw.Ptr<u64> = raw.from_int((base + 15) & -16)
  e.at(0) = 0x00434E50004B5541 // "AUK\0PNC\0", little-endian
  e.at(1) = 0
  e.at(2) = 0
  e.at(3) = 0
  // returns only if the unwind fails (no unwind information on the way)
  let _ = forced_unwind(raw.cast(e), raw.fn_of(unwind_stop), raw.cast(top))
  raw.longjmp(raw.field_addr(top, .jb))
}

/// The forced unwind's stop function, asked before each frame: frames below the recovery point
/// (whose `CatchFrame` is in `auk__catch_run`'s frame, at `param`) unwind, running their
/// landing pads; at the recovery point's frame (or the stack's end) it jumps to it.
fn unwind_stop(version: i32, actions: i32, class: u64, e: raw.Ptr<()>, ctx: raw.Ptr<()>, param: raw.Ptr<()>): i32 uses raw, ffi {
  let fr: raw.Ptr<CatchFrame> = raw.cast(param)
  if (actions & UA_END_OF_STACK) != 0 || i64(unwind_cfa(ctx)) > fr.int() {
    raw.longjmp(raw.field_addr(fr, .jb))
  }
  URC_NO_REASON
}

pub export fn auk__catch_throw_overflow(): never uses raw {
  caught_overflow = true
  raw.longjmp(raw.field_addr(top, .jb))
}

export fn auk__catch_take(msg: raw.Ptr<raw.Ptr<u8>>, loc: raw.Ptr<raw.Ptr<u8>>) uses raw, ffi {
  if caught_overflow {
    caught_overflow = false
    raw.free(caught_msg)
    raw.free(caught_loc)
    let l = stack.auk__stack_overflow_loc()
    caught_msg = copy_bytes("stack overflow", 14)
    caught_loc = copy_bytes(l, strlen(l))
  }
  msg.store(caught_msg)
  loc.store(caught_loc)
  caught_msg = raw.null()
  caught_loc = raw.null()
}

/// Run f(env, out) under a recovery point: NULL if it finished, the panic (malloc'd; free it
/// with auk__panic_free) if one jumped back. The tracer's and the debugger's per-thread state
/// is put back as it was here.
pub export fn auk__catch_call(f: raw.Fn<(raw.Ptr<()>, raw.Ptr<()>) => ()>, env: raw.Ptr<()>, out: raw.Ptr<()>): raw.Ptr<abi.Panic> uses raw, ffi {
  var tdepth: i64 = 0
  var tmute: i32 = 0
  var dtop: raw.Ptr<()> = raw.null()
  var ddepth: i64 = 0
  trace.auk__trace_save(raw.addr_of(&tdepth), raw.addr_of(&tmute))
  dbg.auk__dbg_save(raw.addr_of(&dtop), raw.addr_of(&ddepth))
  if auk__catch_run(f, env, out) == 0 {
    return raw.null()
  }
  trace.auk__trace_restore(tdepth, tmute)
  dbg.auk__dbg_restore(dtop, ddepth)
  let p: raw.Ptr<abi.Panic> = raw.cast(rc.auk__xmalloc(raw.size_of<abi.Panic>()))
  auk__catch_take(raw.field_addr(p, .msg), raw.field_addr(p, .loc))
  if p.msg.is_null() {
    p.msg = copy_bytes("panic", 5)
    p.loc = copy_bytes("<unknown>", 9)
  }
  p
}

pub export fn auk__panic_free(p: raw.Ptr<abi.Panic>) uses raw {
  raw.free(p.msg)
  raw.free(p.loc)
  raw.free(p)
}

/// The Err a recovered panic becomes: "panic: <msg> at <loc>".
pub export fn auk__panic_err(p: raw.Ptr<abi.Panic>): raw.Ptr<abi.Err> uses raw, ffi {
  var b = abi.StrBuf {}
  let bp = raw.addr_of(&b)
  auk__sb_put_cstr(bp, "panic: ")
  auk__sb_put_cstr(bp, p.msg)
  auk__sb_put_cstr(bp, " at ")
  auk__sb_put_cstr(bp, p.loc)
  auk__err_sb(bp)
}

/// `catch e`: run the thunk (it writes e's value to out); NULL when it finished, else the panic
/// as a new (owned) Err and out untouched.
export fn auk_catch(f: raw.Fn<(raw.Ptr<()>, raw.Ptr<()>) => ()>, env: raw.Ptr<()>, out: raw.Ptr<()>): raw.Ptr<abi.Err> uses raw, ffi {
  let p = auk__catch_call(f, env, out)
  if p.is_null() {
    return raw.null()
  }
  if task.auk__task_cancelled() {
    // a cancelled task must end: pass the panic on to the next recovery point out (the task's
    // own, at the latest)
    auk__catch_throw(p.loc, p.msg, strlen(p.msg))
    raw.unreachable()
  }
  let e = auk__panic_err(p)
  auk__panic_free(p)
  e
}
