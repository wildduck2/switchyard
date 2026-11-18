# the looping lesson's programs, one package each in /home/learner/lab/lists
@include mk.sh
mk /home/learner/lab/lists/receipt <<'RS'
fn main() {
    let items = vec!["bread", "milk", "eggs", "apples"];

    let mut i = 0;
    while i <= items.len() {
        println!("{}. {}", i, items[i]);
        i += 1;
    }
    println!("{} items", items.len());
}
RS
mk /home/learner/lab/lists/price_rise <<'RS'
fn main() {
    // prices in cents; every price goes up by 25 cents
    let prices = [120, 250, 99, 400];

    for mut price in prices {
        price = price + 25;
    }

    println!("{:?}", prices);
}
RS
