# the modules-and-privacy lesson's packages, one each in /home/learner/lab/crates
@include mk.sh
if [ ! -e /home/learner/lab/crates/bakery/Cargo.toml ]; then
  mk /home/learner/lab/crates/bakery <<'RS'
fn main() {
    println!("{}", bakery::order("bread"));
    println!("{}", bakery::order("rolls"));
}
RS
  cat > /home/learner/lab/crates/bakery/src/lib.rs <<'RS'
mod kitchen {
    mod oven {
        fn bake(item: &str) -> String {
            format!("baked {item}")
        }
    }

    fn prepare(item: &str) -> String {
        oven::bake(item)
    }
}

pub fn order(item: &str) -> String {
    kitchen::prepare(item)
}
RS
fi
if [ ! -e /home/learner/lab/crates/accounts/Cargo.toml ]; then
  mk /home/learner/lab/crates/accounts <<'RS'
fn main() {
    let mut account = accounts::bank::Account {
        owner: String::from("ana"),
        balance: 0,
    };
    account.deposit(100);
    if let Err(e) = account.withdraw(250) {
        println!("{e}");
        // take it anyway
        account.balance -= 250;
    }
    println!("{}: {}", account.owner, account.balance);
}
RS
  cat > /home/learner/lab/crates/accounts/src/lib.rs <<'RS'
pub mod bank {
    pub struct Account {
        pub owner: String,
        pub balance: i64,
    }

    impl Account {
        pub fn deposit(&mut self, amount: i64) {
            self.balance += amount;
        }

        pub fn withdraw(&mut self, amount: i64) -> Result<(), String> {
            if amount > self.balance {
                return Err(format!(
                    "insufficient funds: balance {}, asked {amount}",
                    self.balance
                ));
            }
            self.balance -= amount;
            Ok(())
        }
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/shop/Cargo.toml ]; then
  mk /home/learner/lab/crates/shop <<'RS'
fn main() {
    println!("{}", shop::receipt::line("tea", 250));
    println!("{}", shop::receipt::line("cake", 400));
    println!("total: {}", shop::checkout::total(&[250, 400]));
}
RS
  cat > /home/learner/lab/crates/shop/src/lib.rs <<'RS'
pub mod checkout {
    pub mod pricing {
        pub fn with_tax(cents: u32) -> u32 {
            cents + cents / 5
        }
    }

    pub fn total(items: &[u32]) -> u32 {
        items.iter().map(|cents| pricing::with_tax(*cents)).sum()
    }
}

pub mod receipt {
    pub fn line(name: &str, cents: u32) -> String {
        let taxed = crate::checkout::pricing::with_tax(cents);
        format!("{name}: {}.{:02}", taxed / 100, taxed % 100)
    }
}
RS
fi
