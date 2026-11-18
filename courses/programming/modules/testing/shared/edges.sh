# the edge-cases lesson's programs, one package each in /home/learner/lab/testing
@include mk.sh
mk /home/learner/lab/testing/letter_grades <<'RS'
// A for 90 to 100, B for 80 to 89, C for 70 to 79, D for 60 to 69, F below 60
fn letter(score: u32) -> char {
    if score >= 90 {
        'A'
    } else if score >= 80 {
        'B'
    } else if score >= 70 {
        'C'
    } else if score >= 60 {
        'D'
    } else {
        'F'
    }
}

fn main() {
    for score in [95, 85, 75, 65, 55] {
        println!("{score} is a {}", letter(score));
    }
}
RS
mk /home/learner/lab/testing/rain_streak <<'RS'
// the most days in a row that it rained; true means it rained that day
fn longest_streak(rainy: &[bool]) -> u32 {
    let mut longest = 0;
    let mut current = 0;
    for day in rainy {
        if *day {
            current += 1;
        } else {
            if current > longest {
                longest = current;
            }
            current = 0;
        }
    }
    longest
}

fn main() {
    let june = [false, true, true, false, true, false, false];
    println!("longest rainy streak in June: {} days", longest_streak(&june));
}

#[test]
fn two_rainy_days_in_the_middle() {
    assert_eq!(longest_streak(&[false, true, true, false, true, false]), 2);
}

#[test]
fn no_rain_means_no_streak() {
    assert_eq!(longest_streak(&[false, false, false]), 0);
}
RS
