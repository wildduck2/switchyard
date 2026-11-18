# the Decisions inside decisions lesson's programs, one package each in /home/learner/lab/decisions
@include mk.sh
mk /home/learner/lab/decisions/cinema <<'RS'
fn main() {
    let age = 10;
    let with_adult = true;

    if age >= 12 {
        println!("Come in.");
    } else {
        println!("Sorry, this film is for 12 and over.");
    }
}
RS
mk /home/learner/lab/decisions/cash_machine <<'RS'
fn main() {
    let pin_correct = true;
    let amount = 60;
    let balance = 200;

    if pin_correct {
        if amount <= balance {
            if amount <= 500 {
                println!("Take your {amount}.");
            } else {
                println!("That is over the daily limit of 500.");
            }
        } else {
            println!("Not enough money in the account.");
        }
    } else {
        println!("Wrong PIN.");
    }
}
RS
