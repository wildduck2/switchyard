# the modules-in-files lesson's packages in /home/learner/lab/organizing-code: a program with a module to
# move into its own file, and one whose module file is in the wrong folder. The extra files are written
# only with a new package, so pressing Prepare again never puts back a file the learner moved
@include mk.sh
mk /home/learner/lab/organizing-code/departures <<'RS'
mod times {
    pub fn minutes(hours: u32, mins: u32) -> u32 {
        hours * 60 + mins
    }

    pub fn clock(total: u32) -> String {
        format!("{:02}:{:02}", total / 60, total % 60)
    }
}

fn main() {
    let departs = times::minutes(8, 45);
    let journey = 95;
    println!("departs {}", times::clock(departs));
    println!("arrives {}", times::clock(departs + journey));
}
RS
if [ ! -e /home/learner/lab/organizing-code/shop/Cargo.toml ]; then
  mk /home/learner/lab/organizing-code/shop <<'RS'
mod prices;

fn main() {
    let basket = [250, 120, 310];
    let total = prices::total(&basket);
    println!("total {}", prices::money(total));
    println!("with the member discount {}", prices::money(prices::discounts::member(total)));
}
RS
  cat > /home/learner/lab/organizing-code/shop/src/prices.rs <<'RS'
pub mod discounts;

pub fn total(items: &[u32]) -> u32 {
    let mut sum = 0;
    for item in items {
        sum += item;
    }
    sum
}

pub fn money(cents: u32) -> String {
    format!("{}.{:02}", cents / 100, cents % 100)
}
RS
  cat > /home/learner/lab/organizing-code/shop/src/discounts.rs <<'RS'
/// The price after the member discount, 10 percent off.
pub fn member(cents: u32) -> u32 {
    cents - cents / 10
}
RS
fi
