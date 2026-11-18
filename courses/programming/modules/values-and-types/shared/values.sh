# the what-a-value-is lesson's programs, one package each in /home/learner/lab/values-and-types
@include mk.sh
mk /home/learner/lab/values-and-types/book_record <<'RS'
fn main() {
    println!("Title: {}", "Dune");
    println!("Author: {}", Frank Herbert);
    println!("Pages: {}", 412);
    println!("Price: {}", 9.99);
    println!("Shelf: {}", 'H');
    println!("On loan: {}", no);
}
RS
mk /home/learner/lab/values-and-types/type_error <<'RS'
fn main() {
    println!("{}", 12 + 1);
}
RS
