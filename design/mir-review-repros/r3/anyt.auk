async fn after(ms: int, label: str): [str] uses time {
  time.sleep(ms)
  [label + "!"]
}
async fn boom(ms: int): [str] uses time {
  time.sleep(ms)
  if ms > 0 { let z = [1][ms] }
  ["x"]
}
async fn res(ms: int): [str]! uses time {
  time.sleep(ms)
  fail("r" + "e")
}
fn main() uses time {
  var ts: [Task<[str]>] = [after(200, "slow"), after(20, "fast")]
  let (i, r) = await any ts
  print("{i}: {r}")
  ts[0].cancel()
  let (j, r2) = await any [boom(10), after(300, "z")]
  print("{j}: {r2}")
  let (k, r3) = await any [res(10), res(300)]
  print("{k}: {r3}")
  let (m, r4) = await any [after(10, "a")]
  print("{m}: {r4}")
}
