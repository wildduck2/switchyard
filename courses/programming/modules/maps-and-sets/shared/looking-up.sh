# the looking-up-by-key lesson's packages, in /home/learner/lab/maps-and-sets
@include mk.sh
@include lib.sh
mk /home/learner/lab/maps-and-sets/price_check <<'RS'
fn main() {
    let prices = HashMap::from([
        ("bread", 250),
        ("milk", 120),
        ("eggs", 310),
        ("apples", 95),
    ]);
    let list = ["eggs", "tea", "bread"];

    for item in list {
        println!("{item}: {} cents", prices[item]);
    }
}
RS
if [ ! -e /home/learner/lab/maps-and-sets/stock/src/lib.rs ]; then
  lib /home/learner/lab/maps-and-sets/stock
  cat > /home/learner/lab/maps-and-sets/stock/src/lib.rs <<'RS'
use std::collections::HashMap;

// How many of `item` the shop has. An item the shop has never stocked has 0.
pub fn count_of(stock: &HashMap<String, u32>, item: &str) -> u32 {
    todo!("look up {item} in {stock:?}")
}

// Sells one `item`: takes 1 off its count and returns true. When that was the last one,
// the item leaves the map. An item with none in stock is not sold, and the answer is false.
pub fn sell_one(stock: &mut HashMap<String, u32>, item: &str) -> bool {
    todo!("sell one {item} from {stock:?}")
}
RS
fi
