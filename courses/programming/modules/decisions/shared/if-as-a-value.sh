# the If as a value lesson's programs, one package each in /home/learner/lab/decisions
@include mk.sh
mk /home/learner/lab/decisions/ticket_price <<'RS'
fn main() {
    let age = 70;
    let mut price = 0;

    if age < 16 {
        price = 5;
    } else if age >= 65 {
        price = 6;
    } else {
        price = 10;
    }

    println!("age {age}: the ticket costs {price}");
}
RS
mk /home/learner/lab/decisions/postage <<'RS'
fn main() {
    let weight_grams = 350;

    let service = "letter";
    let price_cents = 85;

    println!("{weight_grams} g: {service}, {price_cents} cents");
}
RS
