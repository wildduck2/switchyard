# the running-tests lesson's programs, one package each in /home/learner/lab/testing
@include mk.sh
mk /home/learner/lab/testing/phone_bill <<'RS'
// the first 100 minutes of calls in a month are free; each minute after that costs 5 cents
fn call_cost(minutes: u32) -> u32 {
    if minutes < 100 {
        0
    } else {
        (minutes - 99) * 5
    }
}

// each text costs 2 cents, and texts never cost more than 300 cents in a month
fn text_cost(texts: u32) -> u32 {
    let cost = texts + 2;
    if cost > 300 {
        300
    } else {
        cost
    }
}

// a month's bill: a fixed 500 cents, plus the calls, plus the texts
fn monthly_bill(minutes: u32, texts: u32) -> u32 {
    500 + call_cost(minutes) + text_cost(texts)
}

fn main() {
    println!("this month: {} cents", monthly_bill(160, 400));
}

#[test]
fn the_first_100_minutes_are_free() {
    assert_eq!(call_cost(100), 0);
}

#[test]
fn each_minute_after_100_costs_5_cents() {
    assert_eq!(call_cost(150), 250);
}

#[test]
fn each_text_costs_2_cents() {
    assert_eq!(text_cost(10), 20);
}

#[test]
fn texts_never_cost_more_than_300() {
    assert_eq!(text_cost(500), 300);
}

#[test]
fn a_quiet_month_costs_the_fixed_500() {
    assert_eq!(monthly_bill(0, 0), 500);
}

#[test]
fn a_busy_month_adds_everything() {
    assert_eq!(monthly_bill(160, 400), 1100);
}
RS
mk /home/learner/lab/testing/bus_pass <<'RS'
// a pass is good for 10 rides: how many are left after using some
fn rides_left(used: u32) -> u32 {
    if used >= 10 {
        0
    } else {
        10 - used
    }
}

fn main() {
    println!("after 3 rides: {} left", rides_left(3));
}

#[test]
fn a_new_pass_has_ten_rides() {
    assert_eq!(ride_left(0), 10);
}

#[test]
fn three_rides_leave_seven() {
    assert_eq!(rides_left("3"), 7);
}

#[test]
fn a_used_up_pass_has_none_left() {
    assert_eq!(rides_left(12), 0);
}
RS
