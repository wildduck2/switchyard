# the text-and-characters lesson's programs, one package each in /home/learner/lab/values-and-types
@include mk.sh
mk /home/learner/lab/values-and-types/library_card <<'RS'
fn main() {
    println!("{}", 'Dune');
    println!("Shelf: {}", "H");
    println!("Note: "Return by Friday"");
    println!("Scanned to: C:\Books\Fiction");
}
RS
mk /home/learner/lab/values-and-types/parcel_label <<'RS'
fn main() {
    println!("To: Sam Lee");
    println!("12 Harbour Road");
    println!("Contents: \"glass\"");
}
RS
