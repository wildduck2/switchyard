# the exam's packages in /home/learner/lab/organizing-code/exam: a program to split into a library and a
# module file, a library to document and tidy, and a program to finish with chrono. Each is written only
# when its package is new
@include mk.sh
@include lib.sh
mk /home/learner/lab/organizing-code/exam/lending_desk <<'RS'
mod fees {
    const DAILY_FEE: u32 = 25;
    const MAX_FEE: u32 = 500;

    pub fn fee(days_late: u32) -> u32 {
        let fee = days_late.saturating_mul(DAILY_FEE);
        if fee > MAX_FEE { MAX_FEE } else { fee }
    }

    pub fn money(cents: u32) -> String {
        format!("{}.{:02}", cents / 100, cents % 100)
    }
}

fn main() {
    for arg in std::env::args().skip(1) {
        match arg.parse::<u32>() {
            Ok(days) => println!("{days} days late: {}", fees::money(fees::fee(days))),
            Err(_) => println!("{arg} is not a number of days"),
        }
    }
}
RS
lib /home/learner/lab/organizing-code/exam/pantry_stock
[ -e /home/learner/lab/organizing-code/exam/pantry_stock/src/lib.rs ] || cat > /home/learner/lab/organizing-code/exam/pantry_stock/src/lib.rs <<'RS'
#![warn(missing_docs)]

pub struct Item {
    pub name: String,
    pub grams: u32,
}

pub fn total_grams(items:&Vec<Item>)->u32{
    let mut sum=0;
    for i in 0..items.len() { sum+=items[i].grams; }
    return sum;
}

pub fn running_low(items: &Vec<Item>, limit: u32) -> Vec<String> {
    let mut low = Vec::new();
    for item in items {
        if item.grams < limit { low.push(item.name.clone()); }
    }
    low
}
RS
mk /home/learner/lab/organizing-code/exam/countdown <<'RS'
fn main() {
    // read two dates, written year-month-day, from the arguments, and print the days from the first
    // to the second
    todo!()
}
RS
