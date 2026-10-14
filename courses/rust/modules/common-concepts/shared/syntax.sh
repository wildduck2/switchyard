# the expressions-and-syntax lesson's programs, one package each in /home/learner/lab/syntax
@include mk.sh
if [ ! -e /home/learner/lab/syntax/dice/Cargo.toml ]; then
  mk /home/learner/lab/syntax/dice <<'RS'
// rolls the middle face of a die with `sides` faces
fn gen(sides: u32) -> u32 {
    sides / 2 + 1
}

fn main() {
    println!("rolled {}", gen(6));
}
RS
  sed -i 's/^edition = "2024"/edition = "2021"/' /home/learner/lab/syntax/dice/Cargo.toml
fi
mk /home/learner/lab/syntax/bits <<'RS'
fn main() {
    let bits: u32 = 3;
    // a mask with the lowest `bits` bits set: 0b111 for 3
    let mask: u32 = 1 << bits - 1;
    println!("mask: {mask:b}");
    // -3 squared
    let square = -3i32.pow(2);
    println!("square: {square}");
}
RS
