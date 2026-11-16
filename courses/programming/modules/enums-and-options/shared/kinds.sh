# the one-of-several-kinds lesson's programs, one package each in /home/learner/lab/enums-and-options
@include mk.sh
mk /home/learner/lab/enums-and-options/cup_menu <<'RS'
#[derive(Debug)]
enum Size {
    Small,
    Medium,
}

impl Size {
    fn price_in_cents(&self) -> u32 {
        match self {
            Size::Small => 250,
            Size::Medium => 300,
        }
    }
}

fn main() {
    let order = [Size::Small, Size::Large, Size::Medium];
    let mut total = 0;
    for cup in order {
        let price = cup.price_in_cents();
        println!("{:?}: {} cents", cup, price);
        total += price;
    }
    println!("total: {} cents", total);
}
RS
mk /home/learner/lab/enums-and-options/timetable <<'RS'
#[derive(Debug)]
enum Day {
    Monday,
    Tuesday,
    Wednesday,
    Thursday,
    Friday,
    Saturday,
    Sunday,
}

impl Day {
    // true on Saturday and Sunday, false on the other five days
    fn is_weekend(&self) -> bool {
        todo!()
    }
}

fn main() {
    let week = [
        Day::Monday,
        Day::Tuesday,
        Day::Wednesday,
        Day::Thursday,
        Day::Friday,
        Day::Saturday,
        Day::Sunday,
    ];
    for day in week {
        if day.is_weekend() {
            println!("{:?}: a train every 30 minutes", day);
        } else {
            println!("{:?}: a train every 15 minutes", day);
        }
    }
}
RS
