# the indexing lesson's programs, one package each in /home/learner/lab/lists
@include mk.sh
mk /home/learner/lab/lists/lockers <<'RS'
fn main() {
    // what is in each locker, by locker number
    let lockers = vec!["coat", "bag", "umbrella", "helmet"];
    // the lockers people asked to open today
    let asked = [3, 1, 7, 0];

    for number in asked {
        println!("locker {}: {}", number, lockers[number]);
    }
}
RS
mk /home/learner/lab/lists/last_orders <<'RS'
fn main() {
    // the order numbers taken each day, in the order they came in
    let monday = vec![12, 30, 7];
    let tuesday: Vec<u32> = Vec::new();
    let wednesday = vec![25];

    println!("Monday: last order {}", monday[monday.len() - 1]);
    println!("Tuesday: last order {}", tuesday[tuesday.len() - 1]);
    println!("Wednesday: last order {}", wednesday[wednesday.len() - 1]);
}
RS
