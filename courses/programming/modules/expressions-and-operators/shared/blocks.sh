# the expressions-and-statements lesson's task packages, in /home/learner/lab/expressions-and-operators
@include mk.sh
mk /home/learner/lab/expressions-and-operators/cake_price <<'RS'
fn main() {
    // what a cake costs to bake, in cents: the ingredients and the oven
    let cake = {
        let ingredients = 4 * 120 + 350;
        let oven = 45 * 2;
        ingredients + oven;
    };
    println!("the cake costs {cake} cents");
}
RS
mk /home/learner/lab/expressions-and-operators/pancakes <<'RS'
fn main() {
    // flour for pancakes: 125 g for each person, plus a tenth extra for spills
    let people = 6;
    let flour_per_person = 125;
    let needed = people * flour_per_person;
    let spare = needed / 10;
    let flour = needed + spare;
    println!("flour: {flour} g");
}
RS
