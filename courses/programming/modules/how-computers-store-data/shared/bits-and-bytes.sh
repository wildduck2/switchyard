# the Bits and bytes lesson's programs, one package each in /home/learner/lab/how-computers-store-data
@include mk.sh
mk /home/learner/lab/how-computers-store-data/largest_number <<'RS'
fn main() {
    // the largest whole number that each number of bits can hold
    let mut patterns: u32 = 1;
    for bits in 1..=8 {
        patterns = patterns * 2;
        let largest = patterns;
        println!("bits: {bits}, largest: {largest}");
    }
}
RS
mk /home/learner/lab/how-computers-store-data/bits_needed <<'RS'
fn main() {
    report(2);
    report(26);
    report(256);
    report(257);
    report(1000);
    report(8_000_000_000);
}

fn report(count: u64) {
    println!("bits for {count} things: {}", bits_needed(count));
}

// the fewest bits that make enough patterns to give each of `count` things its own
fn bits_needed(count: u64) -> u32 {
    todo!()
}
RS
