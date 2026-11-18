# the a-function-that-calls-itself lesson's packages in /home/learner/lab/recursion: a program, and a
# library whose function the checks' tests call
@include mk.sh
@include lib.sh
mk /home/learner/lab/recursion/ground_floor <<'RS'
fn go_down(floor: u32) {
    println!("floor {floor}");
}

fn main() {
    go_down(3);
}
RS
lib /home/learner/lab/recursion/oranges
[ -e /home/learner/lab/recursion/oranges/src/lib.rs ] || cat > /home/learner/lab/recursion/oranges/src/lib.rs <<'RS'
/// How many oranges a square pyramid with this many layers needs. The top layer is 1 orange, and
/// each layer below it is a square one orange wider than the layer above: 1, then 4, then 9.
pub fn oranges(layers: u32) -> u32 {
    todo!()
}
RS
