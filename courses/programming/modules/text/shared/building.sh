# the building text lesson's packages in /home/learner/lab/text: a program and a library
@include mk.sh
@include lib.sh
mk /home/learner/lab/text/progress <<'RS'
fn main() {
    let done = 3;
    let total = 8;
    let bar = String::from("[");

    for _ in 0..done {
        bar.push("#");
    }
    for _ in done..total {
        bar.push('.');
    }
    bar.push(']');

    println!("{bar} {done} of {total}");
}
RS
if [ ! -e /home/learner/lab/text/price_tags/Cargo.toml ]; then
  lib /home/learner/lab/text/price_tags
  cat > /home/learner/lab/text/price_tags/src/lib.rs <<'RS'
// The tag for an item that costs `cents` cents: "bread: 2.50" for bread at 250.
pub fn price_tag(item: &str, cents: u32) -> String {
    todo!()
}
RS
fi
