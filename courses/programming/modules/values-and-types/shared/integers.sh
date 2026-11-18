# the whole-numbers lesson's programs, one package each in /home/learner/lab/values-and-types
@include mk.sh
mk /home/learner/lab/values-and-types/city_facts <<'RS'
fn main() {
    println!("Seats on a bus: {}", 52_u8);
    println!("Coldest night: {}", -21_u8);
    println!("Trains a day: {}", 310_u8);
    println!("People in the city: {}", 3_500_000_u16);
    println!("People on Earth: {}", 8_100_000_000_i32);
}
RS
mk /home/learner/lab/values-and-types/limits <<'RS'
fn main() {
    println!("A u16 holds up to {}", 65536);
    println!("An i8 holds down to {}", -127);
    println!("A u32 holds up to {}", 4294967295);
}
RS
