fn dv(a: i32, b: i32): i32 uses raw = a / b
fn rm(a: i64, b: i64): i64 uses raw = a % b

fn main() uses raw {
  let m = i32(0) - i32(2147483647) - i32(1)
  print(int(dv(m, i32(0) - i32(1))))
  print(int(rm(i64(-9223372036854775807) - i64(1), i64(0) - i64(1))))
}
