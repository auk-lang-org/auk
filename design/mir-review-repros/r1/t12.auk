fn main() = for i in 0..3 {
  match i {
    0 => print("zero" + "{i}")
    _ => {
      let s = "x" + "{i}"
      print(s)
    }
  }
}
