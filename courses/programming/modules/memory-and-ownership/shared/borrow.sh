# the borrowing lesson's packages in /home/learner/lab/memory-and-ownership: a program, and a library
# whose function the checks' tests call
@include mk.sh
@include lib.sh
mk /home/learner/lab/memory-and-ownership/receipt <<'RS'
fn print_receipt(items: Vec<String>) {
    for item in items {
        println!("- {item}");
    }
}

fn main() {
    let items = vec![String::from("tea"), String::from("bread"), String::from("jam")];
    print_receipt(items);
    println!("{} items paid for", items.len());
}
RS
lib /home/learner/lab/memory-and-ownership/cold_days
[ -e /home/learner/lab/memory-and-ownership/cold_days/src/lib.rs ] || cat > /home/learner/lab/memory-and-ownership/cold_days/src/lib.rs <<'RS'
/// How many of the readings are below `limit`. The readings are only lent to the function.
pub fn count_cold(readings: &[i32], limit: i32) -> usize {
    todo!()
}
RS
