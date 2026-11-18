# the String and &str lesson's packages in /home/learner/lab/text: a program and a library
@include mk.sh
@include lib.sh
mk /home/learner/lab/text/catalog <<'RS'
fn print_card(title: &str, author: &str) {
    println!("{title}, by {author}");
}

fn main() {
    let title: String = "The Left Hand of Darkness";
    let author = String::from("Ursula K. Le Guin");

    print_card(title, author);
    print_card("Kindred", "Octavia E. Butler");
}
RS
if [ ! -e /home/learner/lab/text/loans/Cargo.toml ]; then
  lib /home/learner/lab/text/loans
  cat > /home/learner/lab/text/loans/src/lib.rs <<'RS'
// How long the library lends one kind of item.
pub fn loan_period(kind: &str) -> String {
    todo!()
}
RS
fi
