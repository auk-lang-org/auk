struct P { name: str, tags: [str] }
fn main() {
  let s = "q" + "{1}"
  var xs = ["a"]
  xs[0] = s + "z"
  var ps = [P { name: "n", tags: ["t"] }]
  ps[0].tags[0] = s + "w"
  print(xs)
  print(ps[0].name)
}
