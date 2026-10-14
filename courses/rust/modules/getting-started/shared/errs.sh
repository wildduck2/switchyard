# the reading-compiler-errors lesson's programs, one package each in /home/learner/lab/errs, each made once
mk() {
  if [ -e "/home/learner/lab/errs/$1/Cargo.toml" ]; then cat >/dev/null; return; fi
  mkdir -p /home/learner/lab/errs && (cd /home/learner/lab/errs && cargo new -q "$1") && cat > "/home/learner/lab/errs/$1/src/main.rs"
}
mk mismatch <<'RS'
fn main() {
    let count: i32 = "3";
    println!("{}", count * 2);
}
RS
mk immutable <<'RS'
fn main() {
    let total = 0;
    for n in 1..=4 {
        total += n;
    }
    println!("{total}");
}
RS
mk moved <<'RS'
fn main() {
    let greeting = String::from("hello");
    let shout = greeting;
    println!("{greeting}, {shout}");
}
RS
mk display <<'RS'
fn main() {
    let scores = vec![3, 1, 2];
    println!("{}", scores);
}
RS
mk typo <<'RS'
fn main() {
    let message = "ready";
    println!("{}", mesage);
}
RS
mk warn <<'RS'
fn main() {
    let width = 30;
    let mut height = 50;
    println!("area: {}", 30 * height);
}
RS
mk two <<'RS'
fn main() {
    let count: i32 = "3";
    let ready: bool = 1;
    println!("{count} {ready}");
}
RS
mk multi <<'RS'
fn main() {
    let small: u8 = 256;
    let name = "ferris";
    name.push_str("!");
}
RS
