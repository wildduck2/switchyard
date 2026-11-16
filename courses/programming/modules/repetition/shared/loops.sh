# the loop-and-break lesson's programs, one package each in /home/learner/lab/repetition
@include mk.sh
mk /home/learner/lab/repetition/rumour <<'RS'
fn main() {
    // one person starts a rumour, and every hour each person who knows it tells one more person
    let people = 1;
    let hours = 0;

    loop {
        people = people * 2;
        hours = hours + 1;
        if people >= 1000 {
            break;
        }
    }

    println!("After {} hours, {} people know the rumour.", hours, people);
}
RS
mk /home/learner/lab/repetition/savings <<'RS'
fn main() {
    // 1000 in a savings account that adds 10% interest at the end of every year
    let mut balance = 1000;
    let mut year = 0;

    loop {
        balance = balance + balance / 10;
        year += 1;
        println!("year {}: {}", year, balance);
    }

    println!("The money has doubled after {} years.", year);
}
RS
