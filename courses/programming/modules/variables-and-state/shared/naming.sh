# the naming-values lesson's programs, one package each in /home/learner/lab/variables-and-state
@include mk.sh
mk /home/learner/lab/variables-and-state/shopping_list <<'RS'
fn main() {
    println!("Shopping list");
    println!("Apples: {apples}");
    let apples = 6;
    let Eggs = 12;
    println!("Eggs: {Eggs}");
    let lemons = 3;
    println!("Lemons: {lemons}");
    let items = apples + Eggs + lemons;
    println!("Items in the bag: {items}");
}
RS
mk /home/learner/lab/variables-and-state/pancakes <<'RS'
fn main() {
    println!("Pancakes for 4 people");
    println!("Flour: 200 grams");
    println!("Milk: 300 millilitres");
    println!("Eggs: 2");
}
RS
