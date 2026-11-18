# the methods lesson's programs, one package each in /home/learner/lab/structs
@include mk.sh
mk /home/learner/lab/structs/wallet <<'RS'
// a coin is worth 1 and a note is worth 5
struct Wallet {
    coins: u32,
    notes: u32,
}

impl Wallet {
    fn total(&self) -> u32 {
        coins + notes * 5
    }

    fn add_coin(&self) {
        self.coins += 1;
    }

    fn add_note(&mut self) {
        self.notes += 1;
    }
}

fn main() {
    let wallet = Wallet { coins: 3, notes: 1 };
    wallet.add_coin();
    wallet.add_note();
    wallet.add_note();

    println!("coins: {}, notes: {}", wallet.coins, wallet.notes);
    println!("total: {}", wallet.total);
}
RS
mk /home/learner/lab/structs/thermometer <<'RS'
struct Thermometer {
    readings: Vec<f64>,
}

impl Thermometer {
    // adds one reading, in degrees Celsius, to the end of the list
    fn record(&mut self, celsius: f64) {
        todo!()
    }

    // how many readings there are
    fn count(&self) -> usize {
        self.readings.len()
    }

    // the highest reading; there is always at least one
    fn highest(&self) -> f64 {
        todo!()
    }

    // how many readings are below 0.0
    fn below_freezing(&self) -> u32 {
        todo!()
    }
}

fn main() {
    let mut garden = Thermometer { readings: Vec::new() };
    garden.record(2.5);
    garden.record(-1.0);
    garden.record(4.0);
    garden.record(-3.5);

    println!("readings: {}", garden.count());
    println!("highest: {}", garden.highest());
    println!("below freezing: {}", garden.below_freezing());
}
RS
