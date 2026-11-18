# the panic-or-result lesson's packages, one each in /home/learner/lab/errors-as-values
@include mk.sh
@include lib.sh
mk /home/learner/lab/errors-as-values/cinema <<'RS'
// books `wanted` seats for a showing with `free` seats left, and gives back how many stay free
fn book(free: u32, wanted: u32) -> Result<u32, String> {
    if wanted == 0 {
        return Err(String::from("a booking needs at least one seat"));
    }
    if wanted > free {
        return Err(format!("only {free} seats are left"));
    }
    Ok(free - wanted)
}

fn main() {
    // the evening's bookings, in the order they came in
    let bookings = [4, 9, 0, 3, 2];
    let mut free = 10;

    for wanted in bookings {
        free = book(free, wanted).expect("the booking should fit");
        println!("booked {wanted}, {free} free");
    }
    println!("seats still free: {free}");
}
RS
if [ ! -e /home/learner/lab/errors-as-values/bills/src/lib.rs ]; then
  lib /home/learner/lab/errors-as-values/bills
  cat > /home/learner/lab/errors-as-values/bills/src/lib.rs <<'RS'
// splits a restaurant bill of `total_cents` evenly between `people`, rounding each share up to
// a whole cent so that the bill is always covered; `people` is what a waiter typed into the
// till, so it can be any number
pub fn split_bill(total_cents: u32, people: u32) -> u32 {
    if people == 0 {
        panic!("cannot split a bill between 0 people");
    }
    let share = total_cents / people;
    if total_cents % people == 0 {
        share
    } else {
        share + 1
    }
}
RS
fi
