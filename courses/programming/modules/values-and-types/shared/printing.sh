# the printing-values lesson's programs, one package each in /home/learner/lab/values-and-types
@include mk.sh
mk /home/learner/lab/values-and-types/receipt <<'RS'
fn main() {
    println!("{} {}", "Item", "Price");
    println!("{} {}", "milk", 1.2);
    println!("{} {}", "bread", 2.5);
    println!("{} {}", "apples", 3.05);
    println!("{} {}", "Total", 6.75);
}
RS
mk /home/learner/lab/values-and-types/shopping_log <<'RS'
fn main() {
    println!("{}", "bread");
    println!("{}", "milk ");
    println!("{}", "");
    println!("{}", " eggs");
}
RS
