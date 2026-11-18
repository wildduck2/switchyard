# the If and else lesson's programs, one package each in /home/learner/lab/decisions
@include mk.sh
mk /home/learner/lab/decisions/heating <<'RS'
fn main() {
    let temperature = 21;

    if temperature > 18 {
        println!("heating on");
    }
}
RS
mk /home/learner/lab/decisions/card_payment <<'RS'
fn main() {
    let mut balance = 50;
    let price = 20;

    balance = balance - price;
    println!("paid {price}, balance {balance}");
}
RS
