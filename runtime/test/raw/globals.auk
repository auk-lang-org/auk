raw struct Header { rc: i64, kind: u32, flags: u32 }
raw struct Str { h: Header, len_bytes: i64, len_chars: i64, is_ascii: bool, data: [u8; ..] }

raw let HEADER_SIZE: usize = raw.size_of<Header>()
raw let TWICE = HEADER_SIZE * 2
raw let SMALL: u8 = 250 + 10
raw assert raw.size_of<Str>() == 40
raw assert raw.offset_of<Str>(.data) == 33
raw assert TWICE == 32

// constant folding wraps as the machine does, and unsigned constants divide, compare and shift
// unsigned
raw let MIN: i64 = -9223372036854775807 - 1
raw let DMIN = MIN / -1
raw let RMIN = MIN % -1
raw let I8D: i8 = -128 / -1
raw let UD: u64 = 0xFFFFFFFFFFFFFFFE / 2
raw let UR: u64 = 0xFFFFFFFFFFFFFFFE % 10
raw let UQ1: u64 = 0xFFFFFFFFFFFFFFFE / 0x8000000000000000
raw let UQ0: u64 = 5 / 0x8000000000000000
raw let USH: u64 = 0x8000000000000000 >> 63
raw let U32D: u32 = 0xFFFFFFFE / 3
raw let U8SH: u8 = 1 << 9
raw let I16W: i16 = 32767 + 1
raw assert DMIN == MIN && RMIN == 0 && I8D == -128
raw assert UD == 9223372036854775807 && UR == 4 && UQ1 == 1 && UQ0 == 0 && USH == 1
raw assert U32D == 1431655764 && U8SH == 2 && I16W == -32768
raw assert UD < 0xFFFFFFFFFFFFFFFE && 0x8000000000000000 > UD

raw var live_objects: i64 = 5
raw var proto: Header = Header { rc: 1, kind: 77 }
raw var ratio: f32 = 0.5
raw thread var depth: i32 = 3
raw var top: raw.Ptr<Header> = raw.null()
export var auk_test_flag: i32 = 9

fn run(): int uses raw {
  live_objects += 1
  depth += 1
  var bad = 0
  if live_objects != 6 { bad += 1 }
  if proto.kind != 77 || proto.rc != 1 { bad += 2 }
  if depth != 4 { bad += 4 }
  if !top.is_null() { bad += 8 }
  top = raw.addr_of(&proto)
  if top.kind != 77 { bad += 16 }
  if SMALL != 4 || TWICE != 32 { bad += 32 }
  if auk_test_flag != 9 || ratio != 0.5 { bad += 64 }
  // the machine agrees with the folded constants
  var big: u64 = 0xFFFFFFFFFFFFFFFE
  var two: u64 = 2
  var ten: u64 = 10
  var top_bit: u64 = 0x8000000000000000
  var sh: u64 = 63
  var b32: u32 = 0xFFFFFFFE
  var three: u32 = 3
  var one8: u8 = 1
  var nine8: u8 = 9
  if big / two != UD || big % ten != UR || big / top_bit != UQ1 || top_bit >> sh != USH { bad += 128 }
  if b32 / three != U32D || one8 << nine8 != U8SH { bad += 256 }
  bad
}

fn main(): int uses raw = run()
