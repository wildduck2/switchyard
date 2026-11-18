# the queues lesson's packages, in /home/learner/lab/data-structures
@include mk.sh
@include lib.sh
mk /home/learner/lab/data-structures/till <<'RS'
fn main() {
    let mut line = Vec::new();
    for customer in ["Ana", "Bo", "Cy"] {
        line.push(customer);
        println!("{customer} joins the line");
    }

    if let Some(customer) = line.pop() {
        println!("serving {customer}");
    }
    line.push("Dee");
    println!("Dee joins the line");

    while let Some(customer) = line.pop() {
        println!("serving {customer}");
    }
}
RS
if [ ! -e /home/learner/lab/data-structures/round_robin/src/lib.rs ]; then
  lib /home/learner/lab/data-structures/round_robin
  cat > /home/learner/lab/data-structures/round_robin/src/lib.rs <<'RS'
// Each job is a name and the minutes of work it needs, at least 1. The jobs take turns in the
// order given: a job works for up to `slice` minutes, and if it still has work left it goes to
// the back of the queue. Gives each job's name and the minute it finished, in the order they
// finish, with the clock starting at 0.
pub fn finishing_order(jobs: &[(&str, u32)], slice: u32) -> Vec<(String, u32)> {
    todo!("share the processor among {jobs:?}, {slice} minutes at a time")
}
RS
fi
