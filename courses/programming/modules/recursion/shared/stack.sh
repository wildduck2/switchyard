# the recursion-on-the-call-stack lesson's programs, one package each in /home/learner/lab/recursion
@include mk.sh
mk /home/learner/lab/recursion/round_trip <<'RS'
fn visit(floor: u32, top: u32) {
    if floor == top {
        println!("top floor {floor}, doors open");
    } else {
        println!("going up from floor {floor}");
        visit(floor + 1, top);
    }
}

fn main() {
    visit(1, 4);
}
RS
mk /home/learner/lab/recursion/folding_trace <<'RS'
fn layers(folds: u32) -> u32 {
    println!("layers({folds}) starts");
    let answer = if folds == 0 { 1 } else { 2 * layers(folds - 1) };
    println!("layers({folds}) returns {answer}");
    answer
}

fn main() {
    println!("3 folds make {} layers", layers(3));
}
RS
