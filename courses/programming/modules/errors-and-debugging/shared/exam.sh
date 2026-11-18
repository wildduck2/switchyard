# the exam's programs, one package each in /home/learner/lab/errors-and-debugging/exam
@include mk.sh
mk /home/learner/lab/errors-and-debugging/exam/fuel <<'RS'
// litres of fuel used per 100 km, rounded down
fn per_100_km(litres: u32, km: u32) -> u32 {
    litres * 100 / km;
}

fn main() {
    let total_km = 0;
    let tank = 50;
    for trip in 1..=3 {
        let km = trip * 120;
        let litres = 8 + trip * 2;
        total_km = total_km + km;
        println!("trip {}: {} litres per 100 km", trip, per_100_km(litres, km));
    }
    println!("driven: {} km", total_km);
}
RS
mk /home/learner/lab/errors-and-debugging/exam/game <<'RS'
fn level_bonus(level: u8) -> u8 {
    level * 30
}

fn main() {
    let mut score: u8 = 0;
    for level in 1..=5 {
        score = score + level_bonus(level);
        println!("level {}: {} points", level, score);
    }
}
RS
mk /home/learner/lab/errors-and-debugging/exam/leaps <<'RS'
fn is_leap_year(year: u32) -> bool {
    (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
}

fn main() {
    let mut count = 0;
    for year in 2000..2024 {
        if is_leap_year(year) {
            count = count + 1;
        }
    }
    println!("leap years from 2000 to 2024: {}", count);
}
RS
