# the Binary and hexadecimal lesson's programs, one package each in /home/learner/lab/how-computers-store-data
@include mk.sh
mk /home/learner/lab/how-computers-store-data/palette <<'RS'
fn main() {
    // web colours: two hexadecimal digits for red, two for green, two for blue
    describe(0xFF8800);
    describe(0x336699);
    describe(0x00CC44);
}

fn describe(colour: u32) {
    let red = colour / 0x10000;
    let green = colour / 100 % 100;
    let blue = colour % 0x100;
    println!("#{colour:06X} is red {red}, green {green}, blue {blue}");
}
RS
mk /home/learner/lab/how-computers-store-data/powers_table <<'RS'
fn main() {
    // the powers of two from 1 to 1024
    let mut number: u32 = 1;
    while number <= 1024 {
        println!("{number}");
        number = number * 2;
    }
}
RS
