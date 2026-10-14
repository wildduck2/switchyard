# the vectors lesson's packages, one each in /home/learner/lab/crates
@include mk.sh
@include lib.sh
mk /home/learner/lab/crates/grades <<'RS'
fn main() {
    let mut scores = vec![72, 88];
    scores.push(95);
    let wanted = [0, 2, 7];
    for i in wanted {
        let score = scores[i];
        println!("score {i}: {score}");
    }
}
RS
mk /home/learner/lab/crates/queue <<'RS'
fn main() {
    let mut queue = vec![String::from("ana"), String::from("bo")];
    let next = &queue[0];
    queue.push(String::from("cy"));
    println!("next up: {next}");
    println!("{} waiting", queue.len());
}
RS
if [ ! -e /home/learner/lab/crates/sheet/src/lib.rs ]; then
  lib /home/learner/lab/crates/sheet
  cat > /home/learner/lab/crates/sheet/src/lib.rs <<'RS'
/// One cell of a spreadsheet row.
#[derive(Debug)]
pub enum Cell {
    Int(i64),
    Float(f64),
    Text(String),
}

/// The sum of the row's numbers, ints and floats; text cells add nothing.
pub fn total(row: &[Cell]) -> f64 {
    todo!("add up the numbers in {row:?}")
}

/// The row's text cells, in order.
pub fn texts(row: &[Cell]) -> Vec<&str> {
    todo!("collect the text in {row:?}")
}
RS
fi
