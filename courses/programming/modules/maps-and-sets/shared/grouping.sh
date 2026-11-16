# the grouping-with-a-map lesson's packages, in /home/learner/lab/maps-and-sets
@include mk.sh
@include lib.sh
mk /home/learner/lab/maps-and-sets/class_lists <<'RS'
use std::collections::HashMap;

fn main() {
    // each student and their class
    let students = [("Ana", "1A"), ("Dev", "1B"), ("Bo", "1A"), ("Eli", "1B"), ("Cy", "1A")];

    let mut by_class: HashMap<&str, Vec<&str>> = HashMap::new();
    for (name, class) in students {
        by_class.insert(class, vec![name]);
    }

    for class in ["1A", "1B", "1C"] {
        match by_class.get(class) {
            Some(names) => println!("{class}: {names:?}"),
            None => println!("{class}: nobody"),
        }
    }
}
RS
if [ ! -e /home/learner/lab/maps-and-sets/cafe/src/lib.rs ]; then
  lib /home/learner/lab/maps-and-sets/cafe
  cat > /home/learner/lab/maps-and-sets/cafe/src/lib.rs <<'RS'
use std::collections::HashMap;

// The dishes each table ordered, in the order they were ordered. Each pair in `orders` is
// (table number, dish). A table that ordered nothing is not in the map.
pub fn dishes_by_table(orders: &[(u32, &str)]) -> HashMap<u32, Vec<String>> {
    todo!("group {orders:?} by table")
}

// What each table owes, in cents: the sum of the prices of the dishes it ordered. A dish
// that is not on the price list costs 0, so a table that ordered only such dishes owes 0.
pub fn bill_by_table(orders: &[(u32, &str)], prices: &HashMap<String, u32>) -> HashMap<u32, u32> {
    todo!("add up {orders:?} with {prices:?}")
}
RS
fi
