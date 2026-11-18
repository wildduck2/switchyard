# the true-and-false lesson's programs, one package each in /home/learner/lab/values-and-types
@include mk.sh
mk /home/learner/lab/values-and-types/questions <<'RS'
fn main() {
    println!("Is 18 at least 16? {}", 18 => 16);
    println!("Is the shelf letter H? {}", 'H' = 'H');
    println!("Is the book on loan? {}", False);
    println!("Is 'q' a capital letter? {}", 'q'.is_uppercase);
}
RS
mk /home/learner/lab/values-and-types/book_checks <<'RS'
fn main() {
    println!("Does \"Dune\" start with \"D\"? {}", true);
    println!("Is 412 more than 500? {}", true);
    println!("Is '7' a digit? {}", false);
    println!("Does \"notes.pdf\" end with \".txt\"? {}", true);
    println!("Is \"\" empty? {}", true);
}
RS
