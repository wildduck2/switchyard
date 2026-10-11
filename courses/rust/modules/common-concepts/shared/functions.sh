# the functions-and-comments lesson's packages in /root/lab/functions: two programs and a library
@include mk.sh
@include lib.sh
mk /root/lab/functions/area <<'RS'
fn main() {
    let width = 7;
    let height = 6;
    println!("The area is {}", area(width, height));
}

fn area(width: u32, height: u32) -> u32 {
    width * height;
}
RS
mk /root/lab/functions/fahrenheit <<'RS'
fn main() {
    for celsius in [-40.0, 0.0, 100.0] {
        println!("{celsius} °C is {} °F", to_fahrenheit(celsius));
    }
}
RS
if [ ! -e /root/lab/functions/rooms/Cargo.toml ]; then
  lib /root/lab/functions/rooms
  cat > /root/lab/functions/rooms/src/lib.rs <<'RS'
#![deny(missing_docs)]

pub fn area(width: u32, height: u32) -> u32 {
    width * height
}

pub fn perimeter(width: u32, height: u32) -> u32 {
    2 * (width + height)
}
RS
fi
