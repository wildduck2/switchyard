# the test-first lesson's programs, one package each in /home/learner/lab/testing
@include mk.sh
mk /home/learner/lab/testing/parking <<'RS'
// the first 30 minutes are free; after that each hour or part of an hour costs 150 cents,
// and a day's parking never costs more than 1000 cents
fn parking_fee(minutes: u32) -> u32 {
    todo!()
}

fn main() {
    for minutes in [20, 45, 200, 900] {
        println!("{minutes} minutes: {} cents", parking_fee(minutes));
    }
}

#[test]
fn the_first_30_minutes_are_free() {
    assert_eq!(parking_fee(0), 0);
    assert_eq!(parking_fee(30), 0);
}

#[test]
fn minute_31_starts_the_first_hour() {
    assert_eq!(parking_fee(31), 150);
}

#[test]
fn a_whole_hour_after_the_free_time_costs_150() {
    assert_eq!(parking_fee(90), 150);
}

#[test]
fn the_next_minute_starts_another_hour() {
    assert_eq!(parking_fee(91), 300);
}

#[test]
fn six_hours_cost_900() {
    assert_eq!(parking_fee(390), 900);
}

#[test]
fn a_day_never_costs_more_than_1000() {
    assert_eq!(parking_fee(600), 1000);
    assert_eq!(parking_fee(1440), 1000);
}
RS
mk /home/learner/lab/testing/postage <<'RS'
// the stamp a letter needs, in cents, from its weight in grams
fn postage(grams: u32) -> Option<u32> {
    todo!()
}

fn main() {
    for grams in [20, 180, 400, 900] {
        println!("{grams} g: {:?}", postage(grams));
    }
}
RS
