# the option-instead-of-null lesson's programs, one package each in /home/learner/lab/enums-and-options
@include mk.sh
mk /home/learner/lab/enums-and-options/coldest <<'RS'
// the lowest reading, or None when there are no readings
fn coldest(readings: &[f64]) -> Option<f64> {
    todo!()
}

fn report(day: &str, readings: &[f64]) {
    match coldest(readings) {
        Some(degrees) => println!("{}: coldest {} degrees", day, degrees),
        None => println!("{}: no readings", day),
    }
}

fn main() {
    let monday = vec![3.0, -2.5, 1.0, -1.0];
    let tuesday: Vec<f64> = Vec::new();
    let wednesday = vec![4.5];
    let thursday = vec![-0.5, -6.0, -3.25];
    report("Monday", &monday);
    report("Tuesday", &tuesday);
    report("Wednesday", &wednesday);
    report("Thursday", &thursday);
}
RS
mk /home/learner/lab/enums-and-options/phone_book <<'RS'
fn extension(phone_book: &[(&str, u32)], name: &str) -> Option<u32> {
    for position in 0..phone_book.len() {
        if phone_book[position].0 == name {
            return Some(phone_book[position].1);
        }
    }
    None
}

fn main() {
    let phone_book = [("Ana", 214), ("Ben", 230), ("Chen", 251)];
    for name in ["Chen", "Dara", "Ana"] {
        let number = extension(&phone_book, name);
        println!("call {} on extension {}", name, number);
    }
}
RS
