fn main() {
  var xs: [str?] = [some("a" + "1"), none, some("b" + "2")]
  for x in xs {
    match x {
      some(s) => {
        xs = []
        xs.push(some("q" + "r"))
        print(s)
      }
      none => print("-")
    }
  }
  var m: {str: str} = {"k": "v" + "1"}
  for (k, v) in m {
    m["k"] = "zz" + "z"
    m = {}
    print(v)
  }
}
