# the invariants-and-privacy lesson's programs, one package each in /home/learner/lab/records
@include mk.sh
mk /home/learner/lab/records/percent <<'RS'
mod percent {
    pub struct Percent {
        pub value: u8,
    }
}

use percent::Percent;

fn main() {
    let ok = Percent { value: 40 };
    println!("ok: {}%", ok.value);
    let bad = Percent { value: 150 };
    println!("bad: {}%", bad.value);
}
RS
mk /home/learner/lab/records/account <<'RS'
mod account {
    pub struct Account {
        owner: String,
        balance: u64,
    }

    impl Account {
        pub fn open(owner: &str) -> Account {
            Account {
                owner: String::from(owner),
                balance: 0,
            }
        }

        pub fn deposit(&mut self, amount: u64) {
            self.balance += amount;
        }
    }
}

use account::Account;

fn main() {
    let mut acct = Account::open("ada");
    acct.deposit(50);
    acct.deposit(25);
    println!("{} has {}", acct.owner(), acct.balance());
}
RS
mk /home/learner/lab/records/notes <<'RS'
struct Note<'a> {
    title: &'a str,
}

fn main() {
    let mut notes = Vec::new();
    for n in 1..=3 {
        let title = format!("note {n}");
        notes.push(Note { title: &title });
    }
    for note in &notes {
        println!("{}", note.title);
    }
}
RS
