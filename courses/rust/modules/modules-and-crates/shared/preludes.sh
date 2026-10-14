# the preludes-and-name-resolution lesson's packages, one each in /home/learner/lab/crates
@include mk.sh
if [ ! -e /home/learner/lab/crates/convert/Cargo.toml ]; then
  mk /home/learner/lab/crates/convert <<'RS'
fn main() {
    let sizes = [12_i64, 300, -4];
    for size in sizes {
        match u8::try_from(size) {
            Ok(byte) => println!("{size} fits in a byte: {byte}"),
            Err(_) => println!("{size} does not fit in a byte"),
        }
    }
    let total: i64 = sizes.iter().sum();
    let small: Result<u16, _> = total.try_into();
    println!("total {total} as u16: {small:?}");
}
RS
  sed -i 's/^edition = "2024"/edition = "2018"/' /home/learner/lab/crates/convert/Cargo.toml
fi
if [ ! -e /home/learner/lab/crates/lengths/Cargo.toml ]; then
  mk /home/learner/lab/crates/lengths <<'RS'
#[derive(Debug)]
struct Meters(f64);

fn main() {
    let raw = [1.5, 2.0, 4.0];
    let lengths: Vec<Meters> = raw.into_iter().map(|value| Meters(value)).collect();
    let total: f64 = lengths.iter().map(|m| m.0).sum();
    println!("total {total} m");
    let mut slots: Vec<Option<Meters>> = lengths.into_iter().map(|m| Some(m)).collect();
    slots[1] = None;
    println!("{slots:?}");
}
RS
fi
if [ ! -e /home/learner/lab/crates/thermo/Cargo.toml ]; then
  mk /home/learner/lab/crates/thermo <<'RS'
use std::fmt;

struct Celsius(f64);

impl Debug for Celsius {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "{:.1} C", self.0)
    }
}

fn main() {
    let readings = [Celsius(21.46), Celsius(-3.0)];
    println!("{readings:?}");
}
RS
fi
