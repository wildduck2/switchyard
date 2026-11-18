# the Choosing among many lesson's programs, one package each in /home/learner/lab/decisions
@include mk.sh
mk /home/learner/lab/decisions/grade_order <<'RS'
fn main() {
    let score = 95;

    if score >= 60 {
        println!("{score} points: grade D");
    } else if score >= 70 {
        println!("{score} points: grade C");
    } else if score >= 80 {
        println!("{score} points: grade B");
    } else if score >= 90 {
        println!("{score} points: grade A");
    } else {
        println!("{score} points: grade F");
    }
}
RS
mk /home/learner/lab/decisions/train_fare <<'RS'
fn main() {
    let age = 15;

    if age < 5 {
        println!("age {age}: travels free");
    } else if age < 15 {
        println!("age {age}: child ticket");
    } else if age < 65 {
        println!("age {age}: adult ticket");
    } else {
        println!("age {age}: senior ticket");
    }
}
RS
