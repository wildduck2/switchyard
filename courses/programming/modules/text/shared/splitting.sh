# the splitting and trimming lesson's packages in /home/learner/lab/text: a program and a library
@include mk.sh
@include lib.sh
mk /home/learner/lab/text/word_count <<'RS'
fn main() {
    let review = "  A quiet,  slow   book.
  I loved every page of it. ";

    let mut words = 0;
    for word in review.split(' ') {
        words += 1;
        println!("[{word}]");
    }
    println!("{words} words");
}
RS
if [ ! -e /home/learner/lab/text/books/Cargo.toml ]; then
  lib /home/learner/lab/text/books
  cat > /home/learner/lab/text/books/src/lib.rs <<'RS'
// The author in a catalog line such as "Dune; Frank Herbert; 1965": the
// second field without the spaces around it, or "" when there is none.
pub fn author(line: &str) -> &str {
    todo!()
}
RS
fi
