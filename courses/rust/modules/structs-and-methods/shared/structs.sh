# the defining-structs lesson's programs, one package each in /home/learner/lab/records
@include mk.sh
mk /home/learner/lab/records/account <<'RS'
struct Account {
    owner: String,
    email: String,
    balance: i64,
    open: bool,
}

fn open_account(owner: String, email: String) -> Account {
    Account {
        owner: owner,
        email: email,
        balance: 0,
        open: true,
    }
}

fn close(account: Account) -> Account {
    Account {
        owner: account.owner,
        email: account.email,
        balance: account.balance,
        open: false,
    }
}

fn main() {
    let a = open_account(String::from("ada"), String::from("ada@example.com"));
    println!("{} <{}>: {}, open {}", a.owner, a.email, a.balance, a.open);
    let a = close(a);
    println!("{} <{}>: {}, open {}", a.owner, a.email, a.balance, a.open);
}
RS
mk /home/learner/lab/records/profile <<'RS'
struct Profile {
    name: String,
    city: String,
    age: u32,
    verified: bool,
}

fn main() {
    let first = Profile {
        name: String::from("Ada"),
        city: String::from("London"),
        age: 36,
        verified: true,
    };
    let second = Profile { age: 41, ..first };

    println!(
        "{} from {}, {}, {}",
        first.name, first.city, first.age, first.verified
    );
    println!(
        "{} from {}, {}, {}",
        second.name, second.city, second.age, second.verified
    );
}
RS
mk /home/learner/lab/records/units <<'RS'
struct Meters(f64);
struct Feet(f64);

fn to_feet(m: Meters) -> Feet {
    todo!()
}

fn main() {
    for m in [100.0, 1.0, 8848.86] {
        let Feet(ft) = to_feet(Meters(m));
        println!("{m} m = {ft:.1} ft");
    }
}
RS
