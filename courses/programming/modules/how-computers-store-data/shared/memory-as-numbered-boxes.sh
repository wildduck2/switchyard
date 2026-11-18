# the Memory as numbered boxes lesson's programs, one package each in /home/learner/lab/how-computers-store-data
@include mk.sh
mk /home/learner/lab/how-computers-store-data/sensor_log <<'RS'
// a weather sensor keeps one reading a minute for two years
const READINGS: usize = 1_051_200;

fn main() {
    // each reading is a whole number of degrees, from -40 to 50
    let bytes = READINGS * size_of::<i64>();
    println!("{READINGS} readings take {bytes} bytes");
}
RS
mk /home/learner/lab/how-computers-store-data/byte_order <<'RS'
fn main() {
    show(1000);
    show(2026);
    show(0x12345678);
    show(4_000_000_000);
}

fn show(number: u32) {
    println!(
        "{number} is stored as {:02X} {:02X} {:02X} {:02X}",
        byte_at(number, 0),
        byte_at(number, 1),
        byte_at(number, 2),
        byte_at(number, 3)
    );
}

// the byte at `index` of a u32 as memory holds it, lowest first: 0 is the lowest byte, 3 the highest
fn byte_at(number: u32, index: u32) -> u32 {
    todo!()
}
RS
