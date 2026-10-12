# the functions-and-comments lesson's packages in /home/learner/lab/functions: two programs and a library
@include mk.sh
@include lib.sh
mk /home/learner/lab/functions/area <<'RS'
fn main() {
    let width = 7;
    let height = 6;
    println!("The area is {}", area(width, height));
}

fn area(width: u32, height: u32) -> u32 {
    width * height;
}
RS
mk /home/learner/lab/functions/fahrenheit <<'RS'
fn main() {
    for celsius in [-40.0, 0.0, 100.0] {
        println!("{celsius} °C is {} °F", to_fahrenheit(celsius));
    }
}
RS
if [ ! -e /home/learner/lab/functions/rooms/Cargo.toml ]; then
  lib /home/learner/lab/functions/rooms
  cat > /home/learner/lab/functions/rooms/src/lib.rs <<'RS'
#![deny(missing_docs)]

pub fn area(width: u32, height: u32) -> u32 {
    width * height
}

pub fn perimeter(width: u32, height: u32) -> u32 {
    2 * (width + height)
}
RS
fi
