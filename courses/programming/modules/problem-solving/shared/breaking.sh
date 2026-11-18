# the breaking-it-down lesson's packages, in /home/learner/lab/problem-solving
@include mk.sh
@include lib.sh
mk /home/learner/lab/problem-solving/receipt <<'RS'
// A till receipt, built from three small pieces.
struct Item {
    name: String,
    price: u32, // pence for one
    quantity: u32,
    three_for_two: bool,
}

// Pence as pounds for the receipt: 1405 is "£14.05" and 5 is "£0.05".
fn pounds(pence: u32) -> String {
    todo!("{pence} pence as pounds")
}

// What one line costs: the price times the quantity, except that on three for
// two, every third one is free.
fn line_total(item: &Item) -> u32 {
    todo!("the line total for {} {}", item.quantity, item.name)
}

// What the whole basket costs: all its lines added up.
fn basket_total(basket: &[Item]) -> u32 {
    todo!("the total of {} lines", basket.len())
}

fn main() {
    let basket = vec![
        Item { name: String::from("bread"), price: 145, quantity: 1, three_for_two: false },
        Item { name: String::from("eggs"), price: 32, quantity: 6, three_for_two: false },
        Item { name: String::from("yoghurt"), price: 65, quantity: 4, three_for_two: true },
        Item { name: String::from("apples"), price: 40, quantity: 5, three_for_two: false },
        Item { name: String::from("soup"), price: 120, quantity: 3, three_for_two: true },
    ];
    for item in &basket {
        println!("{:<8} {} x {:>6} {:>8}", item.name, item.quantity, pounds(item.price), pounds(line_total(item)));
    }
    println!("{:<8} {:>19}", "TOTAL", pounds(basket_total(&basket)));
}
RS
if [ ! -e /home/learner/lab/problem-solving/password_check/src/lib.rs ]; then
  lib /home/learner/lab/problem-solving/password_check
  cat > /home/learner/lab/problem-solving/password_check/src/lib.rs <<'RS'
// The sign-up page's rule: "A strong password has at least 12 characters, with
// at least one lowercase letter a to z, one capital letter A to Z and one digit
// 0 to 9."

// Whether `password` follows the whole rule.
pub fn is_strong(password: &str) -> bool {
    todo!("check {password:?}")
}
RS
fi
