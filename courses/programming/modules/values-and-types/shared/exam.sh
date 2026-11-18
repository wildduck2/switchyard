# the values-and-types exam's programs, one package each in /home/learner/lab/values-and-types/exam
@include mk.sh
mk /home/learner/lab/values-and-types/exam/weather_report <<'RS'
fn main() {
    println!("Weather for {}", Harbour Town);
    println!("Temperature: {} C", 18,5);
    println!("Visibility: {} m", 12_000_u8);
    println!("Lowest tonight: {} C", -4_u8);
    println!("Rain expected: {}", Yes);
}
RS
mk /home/learner/lab/values-and-types/exam/price_board <<'RS'
fn main() {
    println!("{} {} {}", "Code", "Item", "Price");
    println!("{} {} {}", 7, "Bread", 2.4);
    println!("{} {} {}", 42, "Croissant", 1.15);
    println!("{} {} {}", 120, "Cake slice", 3.5);
}
RS
mk /home/learner/lab/values-and-types/exam/library_answers <<'RS'
fn main() {
    println!("Is the shelf letter 'K' a capital? {}", false);
    println!("Does \"Middlemarch\" contain \"march\"? {}", false);
    println!("Is a loan of 21 days longer than 14? {}", false);
    println!("Is the call number \"823.8\" the same text as \"823.80\"? {}", true);
    println!("Does \"Emma\" end with \"ma\"? {}", true);
}
RS
