# the summing, searching and folding lesson's packages in /home/learner/lab/functions-as-values: two
# libraries whose functions the checks' tests call
@include lib.sh
lib /home/learner/lab/functions-as-values/gradebook
[ -e /home/learner/lab/functions-as-values/gradebook/src/lib.rs ] || cat > /home/learner/lab/functions-as-values/gradebook/src/lib.rs <<'RS'
// How many marks are 50 or more.
pub fn passed(marks: &[u32]) -> usize {
    todo!()
}

// Whether every mark is 50 or more. With no marks, no one failed, so it is true.
pub fn everyone_passed(marks: &[u32]) -> bool {
    todo!()
}

// The first mark below 50, or None when no mark is below 50.
pub fn first_fail(marks: &[u32]) -> Option<u32> {
    todo!()
}

// The highest mark, or None when there are no marks.
pub fn best(marks: &[u32]) -> Option<u32> {
    todo!()
}
RS
lib /home/learner/lab/functions-as-values/thermometer
[ -e /home/learner/lab/functions-as-values/thermometer/src/lib.rs ] || cat > /home/learner/lab/functions-as-values/thermometer/src/lib.rs <<'RS'
// The warmest of the readings. There is always at least one reading.
pub fn warmest(temps: &[f64]) -> f64 {
    todo!()
}

// How far apart the warmest and the coldest readings are. There is always at least one reading.
pub fn spread(temps: &[f64]) -> f64 {
    todo!()
}
RS
