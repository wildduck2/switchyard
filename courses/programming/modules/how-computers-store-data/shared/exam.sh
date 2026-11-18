# the exam's practical programs, one package each in /home/learner/lab/how-computers-store-data/exam
@include mk.sh
mk /home/learner/lab/how-computers-store-data/exam/hex_digits <<'RS'
fn main() {
    show('0');
    show('7');
    show('9');
    show('a');
    show('f');
    show('A');
    show('C');
    show('F');
    println!("FF is {}", hex_value('F') * 16 + hex_value('F'));
    println!("3e is {}", hex_value('3') * 16 + hex_value('e'));
}

fn show(digit: char) {
    println!("{digit} is worth {}", hex_value(digit));
}

// the value of one hexadecimal digit: 0 to 9, then a to f or A to F for 10 to 15
fn hex_value(digit: char) -> u32 {
    todo!()
}
RS
mk /home/learner/lab/how-computers-store-data/exam/weather <<'RS'
fn main() {
    // the coldest night this week, in whole degrees
    let lowest: u8 = -12;
    println!("lowest: {lowest} degrees");

    // visitors to the weather station: 25 a day for a week
    let mut visitors: i8 = 0;
    for _ in 1..=7 {
        visitors = visitors + 25;
    }
    println!("visitors: {visitors}");

    // rain on Monday and Tuesday in mm, against the 0.3 mm the gauge shows
    let rain = 0.1 + 0.2;
    if rain == 0.3 {
        println!("rain matches the gauge");
    } else {
        println!("rain does not match the gauge");
    }
}
RS
mk /home/learner/lab/how-computers-store-data/exam/from_bytes <<'RS'
fn main() {
    show(0xE8, 0x03, 0x00, 0x00);
    show(0xEA, 0x07, 0x00, 0x00);
    show(0x78, 0x56, 0x34, 0x12);
    show(0xFF, 0xFF, 0xFF, 0xFF);
}

fn show(b0: u32, b1: u32, b2: u32, b3: u32) {
    let number = from_bytes(b0, b1, b2, b3);
    println!("{b0:02X} {b1:02X} {b2:02X} {b3:02X} is {number} = {number:#010X}");
}

// the u32 whose bytes memory holds as b0 b1 b2 b3, lowest first
fn from_bytes(b0: u32, b1: u32, b2: u32, b3: u32) -> u32 {
    todo!()
}
RS
