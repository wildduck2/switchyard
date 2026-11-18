# the Integer sizes and negative numbers lesson's programs, one package each in /home/learner/lab/how-computers-store-data
@include mk.sh
mk /home/learner/lab/how-computers-store-data/scoreboard <<'RS'
fn main() {
    // a game score: 30 points a round, and penalties can take it below zero
    let mut score: i8 = 0;
    for round in 1..=5 {
        score = score + 30;
        println!("after round {round}: {score}");
    }
}
RS
mk /home/learner/lab/how-computers-store-data/signed_bits <<'RS'
fn main() {
    show(0b0000_0101);
    show(0b0111_1111);
    show(0b1000_0000);
    show(0b1111_1011);
    show(0b1111_1111);
}

fn show(bits: u8) {
    println!("{bits:08b} means {}", signed_value(bits));
}

// what these 8 bits mean in two's complement, where the top bit is worth -128 instead of 128
fn signed_value(bits: u8) -> i16 {
    todo!()
}
RS
mk /home/learner/lab/how-computers-store-data/negate <<'RS'
fn main() {
    show(0b0000_0101);
    show(0b0000_0001);
    show(0b0110_0100);
    show(0b0000_0000);
    show(0b1000_0000);
}

fn show(bits: u8) {
    println!("{bits:08b} negated is {:08b}", negate(bits));
}

// the bits of minus this number in two's complement: flip every bit, then add one
fn negate(bits: u8) -> u8 {
    todo!()
}
RS
