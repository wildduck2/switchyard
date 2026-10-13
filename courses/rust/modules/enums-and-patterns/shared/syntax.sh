# the pattern-syntax lesson's programs, one package each in /home/learner/lab/variants
@include mk.sh
mk /home/learner/lab/variants/calc <<'RS'
fn run(args: &[&str]) -> String {
    if args.is_empty() {
        return String::from("usage: add A B | neg A");
    }
    if args[0] == "add" && args.len() == 3 {
        let a: i64 = args[1].parse().unwrap_or(0);
        let b: i64 = args[2].parse().unwrap_or(0);
        return format!("{}", a + b);
    }
    if args[0] == "neg" && args.len() == 2 {
        let a: i64 = args[1].parse().unwrap_or(0);
        return format!("{}", -a);
    }
    format!("unknown: {}", args[0])
}

fn main() {
    println!("{}", run(&["add", "2", "40"]));
    println!("{}", run(&["neg", "7"]));
    println!("{}", run(&[]));
    println!("{}", run(&["mul", "2", "3"]));
    println!("{}", run(&["add", "1"]));
}
RS
mk /home/learner/lab/variants/thermo <<'RS'
fn label(reading: Option<i32>) -> String {
    match reading {
        Some(t) if t < 0 => format!("{t}: freezing"),
        Some(t) if t < 15 => format!("{t}: cold"),
        Some(t) if t < 25 => format!("{t}: mild"),
        Some(t) if t >= 25 => format!("{t}: hot"),
        None => String::from("no reading"),
    }
}

fn main() {
    for reading in [Some(-5), Some(3), Some(20), Some(31), None] {
        println!("{}", label(reading));
    }
}
RS
mk /home/learner/lab/variants/orders <<'RS'
struct Order {
    customer: String,
    items: Vec<String>,
    paid: bool,
}

fn main() {
    let orders = vec![
        Order {
            customer: String::from("ada"),
            items: vec![String::from("tea")],
            paid: true,
        },
        Order {
            customer: String::from("grace"),
            items: vec![String::from("cake"), String::from("milk")],
            paid: false,
        },
    ];
    for order in orders {
        match order {
            Order {
                customer,
                paid: true,
                ..
            } => println!("{customer}: paid"),
            Order {
                customer, items, ..
            } => println!("{customer}: {} items unpaid", items.len()),
        }
    }
    println!("{} orders", orders.len());
}
RS
