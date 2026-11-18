# the reusing-a-name lesson's programs, one package each in /home/learner/lab/variables-and-state
@include mk.sh
mk /home/learner/lab/variables-and-state/password_length <<'RS'
fn main() {
    let mut password = "tulip-garden-42";
    password = password.len();
    println!("Your password is {password} characters long");
}
RS
mk /home/learner/lab/variables-and-state/train_fare <<'RS'
fn main() {
    let mut fare = 40;
    println!("Base fare: {fare}");
    fare += 12;
    println!("With a seat reservation: {fare}");
    fare -= 8;
    println!("With a rail card: {fare}");
}
RS
