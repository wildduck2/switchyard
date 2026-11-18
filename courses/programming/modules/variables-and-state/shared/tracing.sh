# the tracing-a-program lesson's programs, one package each in /home/learner/lab/variables-and-state
@include mk.sh
mk /home/learner/lab/variables-and-state/shift_swap <<'RS'
fn main() {
    let mut monday = "Amara";
    let mut tuesday = "Jonas";
    println!("Before: Monday {monday}, Tuesday {tuesday}");
    // Amara and Jonas swap their shifts
    monday = tuesday;
    tuesday = monday;
    println!("After: Monday {monday}, Tuesday {tuesday}");
}
RS
mk /home/learner/lab/variables-and-state/receipt_total <<'RS'
fn main() {
    let mut total = 0;
    total += 3; // bread
    total += 2; // milk
    let receipt_total = total;
    total += 4; // cheese
    println!("Bread, milk, cheese");
    println!("Total: {receipt_total}");
}
RS
