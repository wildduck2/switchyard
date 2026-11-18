# the maps-in-order lesson's packages, in /home/learner/lab/maps-and-sets
@include mk.sh
@include lib.sh
mk /home/learner/lab/maps-and-sets/score_chart <<'RS'
use std::collections::HashMap;

fn main() {
    // the class's test scores, out of 10
    let scores = [7, 9, 4, 7, 10, 6, 9, 7, 4, 8];

    let mut counts = HashMap::new();
    for score in scores {
        *counts.entry(score).or_insert(0) += 1;
    }

    for (score, count) in &counts {
        println!("{score}: {count}");
    }
}
RS
if [ ! -e /home/learner/lab/maps-and-sets/sales/src/lib.rs ]; then
  lib /home/learner/lab/maps-and-sets/sales
  cat > /home/learner/lab/maps-and-sets/sales/src/lib.rs <<'RS'
// Each sale is (product, how many were sold). The report has one line per product, in
// alphabetical order, with the total sold, such as "apples: 7", and each line ends with a
// line break. No sales give an empty report.
pub fn sales_report(sales: &[(&str, u32)]) -> String {
    todo!("report on {sales:?}")
}
RS
fi
