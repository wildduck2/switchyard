# orders_log FILE: writes the exam's order log to FILE, 100,000 lines of CUSTOMER PRODUCT QUANTITY
# PRICE from a xorshift sequence, the same every time
orders_log() {
  python3 - "$1" <<'PY'
import sys

x = 0x2545F4914F6CDD1D
M = (1 << 64) - 1
with open(sys.argv[1], "w") as f:
    for _ in range(100000):
        x ^= (x << 13) & M
        x ^= x >> 7
        x ^= (x << 17) & M
        f.write("%d sku-%04d %d %d\n" % (100000 + x % 10000 * 7, (x >> 16) % 1000, 1 + (x >> 32) % 9, 50 + (x >> 40) % 5000))
PY
}
# orders DIR: makes DIR the exam's order report, src/main.rs and orders.log, unless it has a Cargo.toml
orders() {
  [ -e "$1/Cargo.toml" ] && return
  mkdir -p "$1/src"
  printf '[package]\nname = "exam_orders"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > "$1/Cargo.toml"
  orders_log "$1/orders.log"
  cat > "$1/src/main.rs" <<'RS'
//! Orders: each customer's orders and spending, from a shop's order log, and how many different
//! products were sold.

use std::collections::HashMap;
use std::env;
use std::error::Error;
use std::fs::File;
use std::io::{BufRead, BufReader};

/// One customer's totals.
#[derive(Default)]
struct Totals {
    orders: u64,
    cents: u64,
}

/// One line of the log: the customer, the product, the quantity and the unit price in cents.
fn parse(line: &str, n: usize) -> Result<(u64, String, u64, u64), String> {
    let fields: Vec<&str> = line.split(' ').collect();
    let customer = fields.first().ok_or(format!("line {n}: no customer"))?;
    let product = fields.get(1).ok_or(format!("line {n}: no product"))?;
    let quantity = fields.get(2).ok_or(format!("line {n}: no quantity"))?;
    let price = fields.get(3).ok_or(format!("line {n}: no price"))?;
    let customer = customer
        .parse()
        .map_err(|e| format!("line {n}: bad customer: {e}"))?;
    let quantity = quantity
        .parse()
        .map_err(|e| format!("line {n}: bad quantity: {e}"))?;
    let price = price
        .parse()
        .map_err(|e| format!("line {n}: bad price: {e}"))?;
    Ok((customer, product.to_string(), quantity, price))
}

fn main() -> Result<(), Box<dyn Error>> {
    let file = env::args().nth(1).ok_or("usage: exam_orders FILE")?;
    let reader = BufReader::new(File::open(file)?);
    let mut totals: HashMap<u64, Totals> = HashMap::new();
    let mut products: Vec<String> = Vec::new();
    for (i, line) in reader.lines().enumerate() {
        let (customer, product, quantity, price) = parse(&line?, i + 1)?;
        let t = totals.entry(customer).or_default();
        t.orders += 1;
        t.cents += quantity * price;
        if !products.contains(&product) {
            products.push(product);
        }
    }
    let mut customers: Vec<(u64, Totals)> = totals.into_iter().collect();
    customers.sort_by_key(|&(customer, _)| customer);
    println!("{} customers, {} products", customers.len(), products.len());
    for (customer, t) in customers {
        println!("{customer} {} {}.{:02}", t.orders, t.cents / 100, t.cents % 100);
    }
    Ok(())
}
RS
}
# orders_bin: builds ~/lab/exam_orders for release into /var/tmp, writes a fresh orders.log in
# /var/tmp/exam-orders, the current directory after it, and sets b to the binary. Prints why and
# returns 1 when it can't
orders_bin() {
  cd /home/learner/lab/exam_orders 2>/dev/null || { echo "there is no ~/lab/exam_orders"; return 1; }
  cargo build --offline -q --release --target-dir /var/tmp/exam-orders-target 2>/dev/null || { echo "cargo build --release fails"; return 1; }
  mkdir -p /var/tmp/exam-orders && cd /var/tmp/exam-orders && orders_log orders.log || return 1
  b=/var/tmp/exam-orders-target/release/exam_orders
}
# pixels DIR: makes DIR the exam's image kernels, a library, a program and the luma crate, unless it
# has a Cargo.toml
pixels() {
  [ -e "$1/Cargo.toml" ] && return
  mkdir -p "$1/src" "$1/luma/src"
  printf '[package]\nname = "exam_pixels"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\nluma = { path = "luma" }\n' > "$1/Cargo.toml"
  printf '[package]\nname = "luma"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\n' > "$1/luma/Cargo.toml"
  cat > "$1/luma/src/lib.rs" <<'RS'
//! Luma: how bright a pixel looks.

/// A pixel's brightness from 0 to 255. Video levels run from 16, black, to 235, white: `weight`
/// stretches them to the full range.
pub fn weight(p: u8) -> u64 {
    let p = p.clamp(16, 235) - 16;
    u64::from(p) * 255 / 219
}
RS
  cat > "$1/src/lib.rs" <<'RS'
//! Pixels: a lookup table applied to an image, and the image's total brightness.

/// Replaces each pixel with its entry in `table`, a lookup table of 256 levels.
///
/// # Panics
///
/// If `table` has fewer than 256 entries.
#[inline(never)]
#[unsafe(no_mangle)]
pub fn apply_table(pixels: &mut [u8], table: &[u8]) {
    for i in 0..pixels.len() {
        pixels[i] = table[pixels[i] as usize];
    }
}

/// The pixels' total brightness, each pixel weighted by [`luma::weight`].
#[inline(never)]
#[unsafe(no_mangle)]
pub fn total_luma(pixels: &[u8]) -> u64 {
    pixels.iter().map(|&p| luma::weight(p)).sum()
}
RS
  cat > "$1/src/main.rs" <<'RS'
use exam_pixels::{apply_table, total_luma};

fn main() {
    let mut pixels: Vec<u8> = (0..65536u32).map(|i| (i * 7 % 256) as u8).collect();
    let table: Vec<u8> = (0..=255u8).map(|v| 255 - v).collect();
    apply_table(&mut pixels, &table);
    println!("pixel 1000: {}", pixels[1000]);
    println!("total luma: {}", total_luma(&pixels));
}
RS
}
# stamp DIR: makes DIR the exam's timestamp printer, with clap and chrono, unless it has a Cargo.toml
stamp() {
  [ -e "$1/Cargo.toml" ] && return
  mkdir -p "$1/src"
  printf '[package]\nname = "exam_stamp"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\nchrono = "0.4.45"\nclap = { version = "4.6.7", features = ["derive"] }\n' > "$1/Cargo.toml"
  cat > "$1/src/main.rs" <<'RS'
//! Stamp: Unix timestamps as dates, each with the seconds since the one before.

use chrono::DateTime;
use clap::Parser;

/// Prints Unix timestamps as dates, each with the seconds since the one before.
#[derive(Parser)]
#[command(version)]
struct Args {
    /// How to print each date, in strftime's format
    #[arg(short, long, default_value = "%Y-%m-%d %H:%M:%S")]
    format: String,
    /// The timestamps, in seconds since 1970-01-01 00:00:00 UTC
    #[arg(required = true, allow_negative_numbers = true)]
    stamps: Vec<i64>,
}

fn main() {
    let args = Args::parse();
    let mut previous = None;
    for stamp in args.stamps {
        let date = DateTime::from_timestamp(stamp, 0).expect("the timestamp is out of range");
        match previous {
            Some(p) => println!("{} ({:+} s)", date.format(&args.format), stamp - p),
            None => println!("{}", date.format(&args.format)),
        }
        previous = Some(stamp);
    }
}
RS
}
# stamp_probe: copies ~/lab/exam_stamp, without its target, to /var/tmp/exam-stamp-probe, and goes
# there with a new, empty target directory in T
stamp_probe() {
  [ -f /home/learner/lab/exam_stamp/Cargo.toml ] || { echo "there is no ~/lab/exam_stamp/Cargo.toml"; return 1; }
  T=/var/tmp/exam-stamp-target
  rm -rf /var/tmp/exam-stamp-probe $T && mkdir -p /var/tmp/exam-stamp-probe
  rsync -a --exclude target --exclude .git /home/learner/lab/exam_stamp/ /var/tmp/exam-stamp-probe/
  cd /var/tmp/exam-stamp-probe
}
