# the scope lesson's programs, one package each in /home/learner/lab/functions
@include mk.sh
mk /home/learner/lab/functions/heatwave <<'RS'
fn main() {
    for temperature in (26..=34).step_by(4) {
        if temperature > 30 {
            let advice = "stay in the shade";
        } else {
            let advice = "go for a walk";
        }
        println!("{} degrees: {}", temperature, advice);
    }
}
RS
mk /home/learner/lab/functions/payslip <<'RS'
fn main() {
    let hourly_rate = 15;
    println!("Week 1: {}", weekly_pay(38));
    println!("Week 2: {}", weekly_pay(40));
    println!("Rate: {} an hour", hourly_rate);
}

/// What a week of work pays, at the hourly rate.
fn weekly_pay(hours: u32) -> u32 {
    hours * hourly_rate
}
RS
