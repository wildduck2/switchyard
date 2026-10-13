# the paths lesson's packages, one each in /home/learner/lab/crates
@include mk.sh
if [ ! -e /home/learner/lab/crates/garden/Cargo.toml ]; then
  mk /home/learner/lab/crates/garden <<'RS'
fn main() {
    for line in garden::harvest() {
        println!("{line}");
    }
}
RS
  cat > /home/learner/lab/crates/garden/src/lib.rs <<'RS'
fn log(message: &str) -> String {
    format!("[garden] {message}")
}

mod plants {
    pub mod vegetables {
        pub fn carrots() -> String {
            crate::log("carrots")
        }

        pub fn beans() -> String {
            super::log("beans")
        }
    }

    pub fn harvest() -> Vec<String> {
        vec![
            crate::vegetables::carrots(),
            vegetables::beans(),
            self::fruit::apples(),
        ]
    }
}

mod fruit {
    pub fn apples() -> String {
        crate::log("apples")
    }
}

pub fn harvest() -> Vec<String> {
    plants::harvest()
}
RS
fi
if [ ! -e /home/learner/lab/crates/ledger/Cargo.toml ]; then
  mk /home/learner/lab/crates/ledger <<'RS'
fn main() {
    println!("{}", ledger::billing::invoice::line(150));
}
RS
  cat > /home/learner/lab/crates/ledger/src/lib.rs <<'RS'
pub mod billing {
    pub fn tax_rate() -> u32 {
        20
    }

    pub mod invoice {
        pub fn total(net: u32) -> u32 {
            net + net * crate::billing::tax_rate() / 100
        }

        pub fn line(net: u32) -> String {
            format!("net {net}, total {}", crate::billing::invoice::total(net))
        }
    }
}
RS
fi
mk /home/learner/lab/crates/clinic <<'RS'
mod clinic {
    pub mod reception {
        pub fn check_in(name: &str) -> String {
            format!("{name} checked in")
        }
    }

    pub mod doctors {
        fn examine(name: &str) -> String {
            format!("{name} examined")
        }

        pub fn see(name: &str) -> String {
            examine(name)
        }
    }

    pub mod billing {
        pub fn charge(name: &str) -> String {
            format!("{name} charged")
        }
    }
}

fn main() {
    println!("{}", clinic::recepton::check_in("ana"));
    println!("{}", clinic::doctors::examine("ana"));
    println!("{}", clinic::billing::charge_patient("ana"));
}
RS
