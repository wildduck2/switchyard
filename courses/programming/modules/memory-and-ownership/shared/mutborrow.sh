# the mutable-borrowing lesson's packages in /home/learner/lab/memory-and-ownership: two programs, and
# a library whose function the checks' tests call
@include mk.sh
@include lib.sh
mk /home/learner/lab/memory-and-ownership/till <<'RS'
fn record_sale(total: u32, amount: u32) {
    total += amount;
}

fn main() {
    let mut total = 0;
    record_sale(total, 250);
    record_sale(total, 399);
    record_sale(total, 120);
    println!("takings: {total} cents");
}
RS
lib /home/learner/lab/memory-and-ownership/discounts
[ -e /home/learner/lab/memory-and-ownership/discounts/src/lib.rs ] || cat > /home/learner/lab/memory-and-ownership/discounts/src/lib.rs <<'RS'
/// Lowers every price in the list by `percent` percent: each price becomes
/// price * (100 - percent) / 100, in whole cents.
pub fn apply_discount(prices: &mut [u32], percent: u32) {
    todo!()
}
RS
mk /home/learner/lab/memory-and-ownership/shop_log <<'RS'
fn main() {
    let mut log = vec![String::from("08:00 shop opened")];
    let first = &log[0];
    log.push(String::from("09:30 first customer"));
    log.push(String::from("12:00 lunch break"));
    println!("first entry: {first}");
    println!("{} entries", log.len());
}
RS
