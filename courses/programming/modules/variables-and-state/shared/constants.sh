# the constants lesson's programs, one package each in /home/learner/lab/variables-and-state
@include mk.sh
mk /home/learner/lab/variables-and-state/loan_period <<'RS'
const loan_days = 21;

fn main() {
    let borrowed_on = 3;
    let due_on = borrowed_on + loan_days;
    println!("Borrowed on day {borrowed_on} of the month");
    println!("Due back on day {due_on}");
}
RS
mk /home/learner/lab/variables-and-state/late_fees <<'RS'
fn main() {
    let first_book_days_late = 3;
    let second_book_days_late = 5;
    println!("Late fee: 25 cents a day");
    println!("First book: {} cents", first_book_days_late * 25);
    println!("Second book: {} cents", second_book_days_late * 25);
}
RS
