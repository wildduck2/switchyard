# the exam's practical packages, one library each in /home/learner/lab/problem-solving/exam
@include lib.sh
if [ ! -e /home/learner/lab/problem-solving/exam/cinema/src/lib.rs ]; then
  lib /home/learner/lab/problem-solving/exam/cinema
  cat > /home/learner/lab/problem-solving/exam/cinema/src/lib.rs <<'RS'
// The cinema's price board: "Adults £9.00. Children under 12 £4.50. Over-65s
// £6.00. Tuesdays: every ticket £5.00, and children still pay half."

// The price in pence of one ticket for someone aged `age`, on a Tuesday or not.
pub fn ticket_price(age: u32, tuesday: bool) -> u32 {
    todo!("a ticket at {age}, Tuesday: {tuesday}")
}

// The price in pence of tickets for everyone in a group, one age each.
pub fn group_price(ages: &[u32], tuesday: bool) -> u32 {
    todo!("{} tickets, Tuesday: {tuesday}", ages.len())
}
RS
fi
if [ ! -e /home/learner/lab/problem-solving/exam/sensor_log/src/lib.rs ]; then
  lib /home/learner/lab/problem-solving/exam/sensor_log
  cat > /home/learner/lab/problem-solving/exam/sensor_log/src/lib.rs <<'RS'
// A greenhouse sensor sends its hourly temperatures as one line of text, with
// a comma between readings: "12,13,,15,err,14". A reading that is missing or
// is not a whole number is skipped, and spaces around a reading are fine.
// The report gives the average of the good readings in whole degrees, as
// integer division gives it, and how many there were: "average 13 from 4
// readings", "average 15 from 1 reading", or "no good readings".
pub fn report(line: &str) -> String {
    todo!("the report for {line:?}")
}
RS
fi
if [ ! -e /home/learner/lab/problem-solving/exam/scoreboard/src/lib.rs ]; then
  lib /home/learner/lab/problem-solving/exam/scoreboard
  cat > /home/learner/lab/problem-solving/exam/scoreboard/src/lib.rs <<'RS'
// The second-highest score in `scores`: the highest score below the top one.
// Equal scores count once, so [7, 7, 5] has 5 as its second highest. None
// when there are fewer than two different scores.
//
// The quiz night's scoreboard says the runner-up of [12, 30, 25, 30, 8, 19]
// scored 12. They scored 25.
pub fn second_highest(scores: &[u32]) -> Option<u32> {
    let mut highest = 0;
    let mut second = 0;
    for score in scores {
        if *score > highest {
            second = highest;
            highest = *score;
        }
    }
    if second == 0 { None } else { Some(second) }
}
RS
fi
